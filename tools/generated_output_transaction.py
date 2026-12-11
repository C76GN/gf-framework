#!/usr/bin/env python3
"""分阶段替换一组生成目录，并在发布中断时恢复先前的目录。"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import stat
import tempfile
import unicodedata
from pathlib import Path
from pathlib import PureWindowsPath
from typing import Callable


WINDOWS_RESERVED_NAMES = {
	"CON",
	"PRN",
	"AUX",
	"NUL",
	*(f"COM{index}" for index in range(1, 10)),
	*(f"LPT{index}" for index in range(1, 10)),
}
WINDOWS_INVALID_COMPONENT_PATTERN = re.compile(r'[<>:"|?*]|[\x00-\x1f]')


class GeneratedOutputTransactionError(RuntimeError):
	"""发布失败且回滚未能全部完成，异常保留原始错误、回滚错误及可供恢复的备份路径。"""

	def __init__(
		self,
		original_error: BaseException,
		rollback_errors: list[tuple[Path, BaseException]],
		backup_paths: list[Path],
	) -> None:
		self.original_error = original_error
		self.rollback_errors = rollback_errors
		self.backup_paths = backup_paths
		rollback_summary = "; ".join(
			f"{path}: {error}"
			for path, error in rollback_errors
		)
		backup_summary = ", ".join(str(path) for path in backup_paths) or "<none>"
		super().__init__(
			"Generated output replacement failed and rollback was incomplete. "
			f"Original failure: {original_error}. Rollback failures: {rollback_summary}. "
			f"Retained backups: {backup_summary}"
		)


def lexical_absolute_path(path: Path) -> Path:
	"""按词法形式生成规范绝对路径，保留符号链接本身。"""
	return Path(os.path.abspath(os.fspath(path)))


def validate_controlled_path(path: Path, containment_root: Path) -> Path:
	"""同时校验词法路径与真实路径的归属，拒绝穿过重解析点。"""
	controlled_path = lexical_absolute_path(path)
	controlled_root = lexical_absolute_path(containment_root)
	if not _is_relative_to(controlled_path, controlled_root):
		raise ValueError(
			f"Controlled path escapes its lexical root: {controlled_path} (root: {controlled_root})"
		)

	root_ancestor = _nearest_existing_ancestor(controlled_root)
	path_ancestor = _nearest_existing_ancestor(controlled_path)
	for existing_ancestor in (root_ancestor, path_ancestor):
		if _path_is_link_or_junction(existing_ancestor):
			raise ValueError(
				f"Controlled path must not traverse a symlink or junction: {existing_ancestor}"
			)
	if not _is_relative_to(path_ancestor.resolve(strict=True), root_ancestor.resolve(strict=True)):
		raise ValueError(
			"Controlled path escapes its root through an existing filesystem ancestor: "
			f"{controlled_path} (root: {controlled_root})"
		)

	current = controlled_path
	while True:
		if _path_is_link_or_junction(current):
			raise ValueError(f"Controlled path must not traverse a symlink or junction: {current}")
		if current == current.parent:
			break
		current = current.parent
	return controlled_path


GeneratedContent = str | bytes | None


OWNERSHIP_FILE = ".gf-generated-tree.json"


def _tree_digest(entries: dict[str, str | None]) -> str:
	data = json.dumps(entries, ensure_ascii=True, sort_keys=True, separators=(",", ":"))
	return hashlib.sha256(data.encode("ascii")).hexdigest()


def owned_generated_files(files: dict[str, str], owner: str) -> dict[str, str]:
	"""为自定义输出登记生成器和包含目录结构在内的内容摘要。"""
	_validate_relative_paths(files)
	entries: dict[str, str | None] = {}
	for name, content in files.items():
		entries[name] = hashlib.sha256(content.encode("utf-8")).hexdigest()
		for parent in Path(name).parents:
			if parent != Path("."):
				entries[parent.as_posix()] = None
	if any(name.casefold() == OWNERSHIP_FILE for name in entries):
		raise ValueError("Generated output collides with its ownership record.")
	record = {"generator": owner, "sha256": _tree_digest(entries)}
	return {**files, OWNERSHIP_FILE: json.dumps(record, sort_keys=True) + "\n"}


def _verify_custom_tree(previous: Path, desired: dict[str, GeneratedContent], display_root: Path) -> None:
	"""在替换前确认没有混入未登记目录、文件或人工编辑。"""
	validate_controlled_path(previous, previous.parent)
	if not stat.S_ISDIR(previous.lstat().st_mode):
		raise ValueError(f"Custom output must be a directory: {display_root}")
	if not any(previous.iterdir()):
		return
	expected = json.loads(desired[OWNERSHIP_FILE])
	record_path = previous / OWNERSHIP_FILE
	record = expected
	marked = os.path.lexists(record_path)
	if marked:
		validate_controlled_path(record_path, previous)
		if not record_path.is_file() or record_path.stat().st_size > 1024:
			raise ValueError(f"Invalid generated output ownership record: {display_root}")
		record = json.loads(record_path.read_bytes())
		if not isinstance(record, dict) or record.get("generator") != expected["generator"]:
			raise ValueError(f"Output belongs to another generator: {display_root}")
	entries: dict[str, str | None] = {}
	pending = [previous]
	while pending:
		for path in pending.pop().iterdir():
			if path == record_path:
				continue
			info = path.lstat()
			name = path.relative_to(previous).as_posix()
			if not marked and name not in desired and not any(n.startswith(name + "/") for n in desired):
				raise ValueError(f"Unowned entry in custom output: {display_root / name}. Use a new or empty directory.")
			if _path_is_link_or_junction(path):
				raise ValueError(f"Unmanaged link in generated output: {display_root / name}")
			if stat.S_ISDIR(info.st_mode):
				entries[name] = None
				pending.append(path)
			elif stat.S_ISREG(info.st_mode):
				with path.open("rb") as stream:
					digest = hashlib.sha256()
					for chunk in iter(lambda: stream.read(1024 * 1024), b""):
						digest.update(chunk)
					entries[name] = digest.hexdigest()
			else:
				raise ValueError(f"Unmanaged entry in generated output: {display_root / name}")
	if _tree_digest(entries) != record.get("sha256"):
		raise ValueError(f"Custom output contains unowned or edited content: {display_root}. Use a new or empty directory.")


def replace_generated_trees(
	outputs: list[tuple[Path, dict[str, GeneratedContent]]],
	*,
	custom_roots: tuple[Path, ...] = (),
) -> None:
	"""先暂存全部生成树，再逐个替换目标目录。

	替换中途失败时按相反顺序恢复已替换的目录。恢复成功后，调用方收到最初的异常。

	Args:
	    outputs: 各目标根目录与其内容映射。键为相对路径。值为 None 时创建目录，
	        字节按原样写入，文本使用 UTF-8 编码和 LF 换行。

	Raises:
	    ValueError: 目标根目录重复、路径越界或条目不符合跨平台路径约束。
	    GeneratedOutputTransactionError: 替换失败且回滚未能全部完成。检查 backup_paths 中保留的备份。
	"""
	normalized_outputs = _normalize_outputs(outputs)
	custom_roots = tuple(lexical_absolute_path(root) for root in custom_roots)
	for root, files in normalized_outputs:
		if root in custom_roots and root.exists():
			_verify_custom_tree(root, files, root)
	staging_roots: dict[Path, Path] = {}
	backup_parents: dict[Path, Path] = {}
	installed_roots: dict[Path, tuple[int, int]] = {}
	committed = False
	rollback_complete = False

	try:
		for root, files in normalized_outputs:
			root.parent.mkdir(parents=True, exist_ok=True)
			staging_root = Path(tempfile.mkdtemp(
				prefix=f".{root.name}.staging-",
				dir=root.parent,
			))
			staging_roots[root] = staging_root
			_write_staging_tree(staging_root, files)

		for root, files in normalized_outputs:
			staging_root = staging_roots[root]
			staging_identity = _directory_identity(staging_root)
			if root.exists():
				if not root.is_dir():
					raise RuntimeError(f"Generated output root is not a directory: {root}")
				backup_parent = Path(tempfile.mkdtemp(
					prefix=f".{root.name}.backup-",
					dir=root.parent,
				))
				backup_parents[root] = backup_parent
				os.replace(root, backup_parent / "previous")
				if root in custom_roots:
					_verify_custom_tree(backup_parent / "previous", files, root)
			os.replace(staging_root, root)
			installed_roots[root] = staging_identity
			del staging_roots[root]
		committed = True
	except BaseException as original_error:
		if not committed:
			rollback_errors: list[tuple[Path, BaseException]] = []
			for root, _files in reversed(normalized_outputs):
				backup_parent = backup_parents.get(root)
				previous = backup_parent / "previous" if backup_parent is not None else None
				try:
					if root in installed_roots and os.path.lexists(root):
						if _directory_identity(root) != installed_roots[root]:
							raise RuntimeError(f"Refusing to remove an uncontrolled rollback target: {root}")
						shutil.rmtree(root)
					if previous is not None and previous.exists():
						if os.path.lexists(root):
							raise RuntimeError(f"Rollback destination still exists: {root}")
						os.replace(previous, root)
				except BaseException as rollback_error:
					rollback_errors.append((root, rollback_error))
			if rollback_errors:
				backup_paths = [
					backup_parent / "previous"
					for backup_parent in backup_parents.values()
					if (backup_parent / "previous").exists()
				]
				raise GeneratedOutputTransactionError(
					original_error,
					rollback_errors,
					backup_paths,
				) from original_error
			rollback_complete = True
		raise
	finally:
		for staging_root in staging_roots.values():
			if staging_root.exists():
				shutil.rmtree(staging_root, ignore_errors=True)
		for backup_parent in backup_parents.values():
			if not (committed or rollback_complete) and (backup_parent / "previous").exists():
				continue
			if backup_parent.exists():
				shutil.rmtree(backup_parent, ignore_errors=True)


def _directory_identity(path: Path) -> tuple[int, int]:
	"""仅允许对本次实际安装的暂存目录执行回滚移除。"""
	metadata = path.lstat()
	if not stat.S_ISDIR(metadata.st_mode) or _path_is_link_or_junction(path):
		raise RuntimeError(f"Generated output directory is uncontrolled: {path}")
	return metadata.st_dev, metadata.st_ino


def compare_generated_tree(
	root: Path,
	desired: dict[str, str],
	normalize_expected: Callable[[str], str] | None = None,
) -> list[str]:
	"""将目标目录与预期文件逐项比对，保持磁盘内容不变。"""
	_validate_relative_paths(desired)
	if OWNERSHIP_FILE in desired and os.path.lexists(root):
		try:
			validate_controlled_path(root, root.parent)
			_verify_custom_tree(root, desired, root)
		except (OSError, ValueError) as error:
			return [str(error)]
		if not (root / OWNERSHIP_FILE).exists():
			desired = {name: text for name, text in desired.items() if name != OWNERSHIP_FILE}
	mismatches: list[str] = []
	for relative_path in sorted(desired):
		path = root.joinpath(*relative_path.split("/"))
		if not path.exists():
			mismatches.append(f"missing: {relative_path}")
			continue
		if not path.is_file():
			mismatches.append(f"stale: {relative_path}")
			continue
		expected = desired[relative_path]
		if normalize_expected is not None:
			expected = normalize_expected(expected)
		if path.read_text(encoding="utf-8") != expected:
			mismatches.append(f"stale: {relative_path}")

	existing = {
		path.relative_to(root).as_posix()
		for path in root.rglob("*")
		if path.is_file()
	} if root.exists() else set()
	for extra in sorted(existing - set(desired)):
		mismatches.append(f"extra: {extra}")
	return mismatches


def _normalize_outputs(
	outputs: list[tuple[Path, dict[str, GeneratedContent]]],
) -> list[tuple[Path, dict[str, GeneratedContent]]]:
	normalized: list[tuple[Path, dict[str, GeneratedContent]]] = []
	seen_roots: set[Path] = set()
	for raw_root, files in outputs:
		root = lexical_absolute_path(raw_root)
		if root == root.parent:
			raise ValueError(f"Generated output root must not be a filesystem anchor: {root}")
		validate_controlled_path(root, root.parent)
		if root in seen_roots:
			raise ValueError(f"Duplicate generated output root: {root}")
		if any(other in root.parents or root in other.parents for other in seen_roots):
			raise ValueError(f"Overlapping generated output roots: {root}")
		seen_roots.add(root)
		_validate_relative_paths(files)
		normalized.append((root, files))
	return normalized


def validate_generated_entries(files: dict[str, GeneratedContent]) -> None:
	"""在写入暂存树前校验相对路径的跨平台身份。"""
	_validate_relative_paths(files)


def path_is_link_or_junction(path: Path) -> bool:
	"""判断路径是否为符号链接、目录 junction 或其他重解析点。"""
	return _path_is_link_or_junction(path)


def _validate_relative_paths(files: dict[str, GeneratedContent]) -> None:
	portable_identities: dict[str, str] = {}
	portable_components: dict[str, str] = {}
	for relative_path, content in files.items():
		if not isinstance(relative_path, str) or not isinstance(content, (str, bytes, type(None))):
			raise TypeError(
				"Generated output paths must be strings and contents must be strings, bytes, or None"
			)
		windows_path = PureWindowsPath(relative_path)
		if (
			not relative_path
			or "\\" in relative_path
			or relative_path.startswith("/")
			or windows_path.drive
			or windows_path.root
		):
			raise ValueError(
				f"Generated output path must stay relative to its root: {relative_path!r}"
			)

		components = relative_path.split("/")
		if any(component in {"", ".", ".."} for component in components):
			raise ValueError(
				f"Generated output path contains an unsafe component: {relative_path!r}"
			)
		for component in components:
			if (
				WINDOWS_INVALID_COMPONENT_PATTERN.search(component) is not None
				or component.endswith((" ", "."))
			):
				raise ValueError(
					f"Generated output path is not portable: {relative_path!r}"
				)
			reserved_stem = component.split(".", 1)[0].upper()
			if reserved_stem in WINDOWS_RESERVED_NAMES:
				raise ValueError(
					f"Generated output path uses a reserved name: {relative_path!r}"
				)

		try:
			relative_path.encode("utf-8", errors="strict")
		except UnicodeEncodeError as error:
			raise ValueError(
				f"Generated output path is not valid UTF-8 text: {relative_path!r}"
			) from error

		portable_parts: list[str] = []
		for component in components:
			portable_parts.append(unicodedata.normalize("NFC", component).casefold())
			portable_prefix = "/".join(portable_parts)
			literal_prefix = "/".join(components[:len(portable_parts)])
			previous_prefix = portable_components.get(portable_prefix)
			if previous_prefix is not None and previous_prefix != literal_prefix:
				raise ValueError(
					"Generated output portable path collision: "
					f"{previous_prefix!r} and {literal_prefix!r}"
				)
			portable_components[portable_prefix] = literal_prefix

		portable_identity = "/".join(portable_parts)
		previous = portable_identities.get(portable_identity)
		if previous is not None:
			raise ValueError(
				"Generated output portable path collision: "
				f"{previous!r} and {relative_path!r}"
			)
		portable_identities[portable_identity] = relative_path

	content_by_portable_identity = {
		"/".join(
			unicodedata.normalize("NFC", component).casefold()
			for component in relative_path.split("/")
		): content
		for relative_path, content in files.items()
	}
	for relative_path, content in files.items():
		components = relative_path.split("/")
		for index in range(1, len(components)):
			parent_identity = "/".join(
				unicodedata.normalize("NFC", component).casefold()
				for component in components[:index]
			)
			if (
				parent_identity in content_by_portable_identity
				and content_by_portable_identity[parent_identity] is not None
			):
				raise ValueError(
					"Generated output file cannot also be an ancestor directory: "
					f"{'/'.join(components[:index])!r} for {relative_path!r}"
				)
		if content is None:
			continue


def _write_staging_tree(staging_root: Path, files: dict[str, GeneratedContent]) -> None:
	for relative_path, content in sorted(
		files.items(),
		key=lambda item: (item[0].count("/"), item[0]),
	):
		path = staging_root.joinpath(*relative_path.split("/"))
		if content is None:
			path.mkdir(parents=True, exist_ok=True)
			continue
		path.parent.mkdir(parents=True, exist_ok=True)
		if isinstance(content, bytes):
			path.write_bytes(content)
		else:
			path.write_text(content, encoding="utf-8", newline="\n")


def _nearest_existing_ancestor(path: Path) -> Path:
	current = path
	while True:
		if _path_is_link_or_junction(current) or current.exists():
			return current
		if current == current.parent:
			raise ValueError(f"No existing filesystem ancestor for controlled path: {path}")
		current = current.parent


def _path_is_link_or_junction(path: Path) -> bool:
	if path.is_symlink():
		return True
	is_junction = getattr(path, "is_junction", None)
	if callable(is_junction) and is_junction():
		return True
	try:
		attributes = path.lstat().st_file_attributes
	except (AttributeError, FileNotFoundError, OSError):
		return False
	return bool(attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT)


def _is_relative_to(path: Path, root: Path) -> bool:
	try:
		path.relative_to(root)
	except ValueError:
		return False
	return True
