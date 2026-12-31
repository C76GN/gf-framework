#!/usr/bin/env python3
"""在既定预算内发现测试声明，为维护检查规划提供只读清单。

发现过程不执行测试、不写缓存，也不决定省略任何检查。
"""

from __future__ import annotations

import ast
import codecs
import hashlib
import json
import math
import os
import re
import stat
import time
import unicodedata
from dataclasses import dataclass
from dataclasses import replace
from pathlib import Path
from typing import Any
from typing import Callable

from gf_package_paths import portable_path_component_is_valid


INVENTORY_SCHEMA_VERSION = 1
DISCOVERY_CONTRACT_VERSION = 5
TEST_ROOT_PARTS = ("tests", "gf_core")
TEST_ROOT_LABEL = "tests/gf_core"
FILE_ATTRIBUTE_REPARSE_POINT = 0x0400
READ_CHUNK_BYTES = 1024 * 1024
_GDSCRIPT_METHOD_PATTERN = re.compile(
	r"^(?P<indent>[\t ]*)(?P<static>static[\t ]+)?func[\t ]+(?P<name>\w+)[\t ]*\(",
	re.UNICODE,
)
_GDSCRIPT_CLASS_PATTERN = re.compile(
	r"^(?P<indent>[\t ]*)class[\t ]+(?P<name>[A-Za-z_]\w*)"
	r"(?:[\t ]+extends[\t ]+(?P<base>[A-Za-z_]\w*))?[\t ]*:",
	re.UNICODE,
)
_GDSCRIPT_EXTENDS_PATTERN = re.compile(
	r"^(?P<indent>[\t ]*)extends[\t ]+(?P<base>[A-Za-z_]\w*)",
	re.UNICODE,
)
_GDSCRIPT_PATH_EXTENDS_PATTERN = re.compile(
	r'''^(?P<indent>[\t ]*)extends[\t ]+["'](?P<base>res://[^"']+)["']''',
	re.UNICODE,
)
_GUT_TEST_SCRIPT_PATH = "res://addons/gut/test.gd"
# Fast-path only. GUT resolves actual scripts, aliases and method inheritance at runtime.
_GUT_PRELOAD = re.compile(
	r"""^const\s+(\w+)\s*:?=\s*preload\s*\(\s*["']res://addons/gut/test\.gd["']\s*\)\s*(?:#.*)?$"""
)
_INLINE_PATH_BASE = re.compile(r"""^class\s+(\w+)\s+extends\s+["'](res://[^"']+)["']\s*:""")
_GDSCRIPT_SIMPLE_ESCAPES = frozenset({
	"a",
	"b",
	"f",
	"n",
	"r",
	"t",
	"v",
	'"',
	"'",
	"\\",
})
_HEXADECIMAL_DIGITS = frozenset("0123456789abcdefABCDEF")


class TestInventoryError(RuntimeError):
	"""无法可靠构建测试清单时的错误基类。"""


class TestInventoryInputError(TestInventoryError):
	"""测试清单根目录或源码条目不满足读取约束。"""


class TestInventoryLimitError(TestInventoryError):
	"""测试清单输入超出已声明的硬上限。"""


class TestInventoryDriftError(TestInventoryError):
	"""输入在采集测试清单期间发生变化。"""


class TestInventoryDeadlineError(TestInventoryError):
	"""观察性的测试清单采集耗尽了单调时钟预算。"""


@dataclass(frozen=True)
class InventoryLimits:
	"""单次测试清单采集允许使用的硬上限。"""

	max_entries: int = 4096
	max_source_files: int = 2048
	max_source_file_bytes: int = 1024 * 1024
	max_total_source_bytes: int = 32 * 1024 * 1024
	max_path_bytes: int = 1024
	max_total_path_bytes: int = 512 * 1024
	max_directory_depth: int = 32
	max_test_methods: int = 50_000
	max_method_name_bytes: int = 512


DEFAULT_LIMITS = InventoryLimits()


@dataclass
class _BudgetState:
	entry_count: int = 0
	source_file_count: int = 0
	total_source_bytes: int = 0
	total_path_bytes: int = 0
	test_method_count: int = 0


@dataclass(frozen=True)
class _FileSnapshot:
	device: int
	inode: int
	mode: int
	size: int
	mtime_ns: int
	ctime_ns: int
	change_time_ns: int | None


@dataclass(frozen=True)
class _CapturedSource:
	path: Path
	logical_path: str
	snapshot: _FileSnapshot
	record: dict[str, Any]


@dataclass(frozen=True)
class _AdvisoryDeadline:
	deadline_seconds: float | None
	monotonic: Callable[[], float]

	def check(self) -> None:
		if self.deadline_seconds is None:
			return
		try:
			now_value = self.monotonic()
		except Exception as exc:
			raise TestInventoryInputError(
				"test_inventory.advisory_clock_failed"
			) from exc
		if (
			type(now_value) not in (int, float)
			or not math.isfinite(float(now_value))
			or float(now_value) < 0.0
		):
			raise TestInventoryInputError(
				"test_inventory.advisory_clock_invalid"
			)
		if float(now_value) >= self.deadline_seconds:
			raise TestInventoryDeadlineError(
				"test_inventory.advisory_deadline_exceeded"
			)


def collect_test_inventory(
	repository_root: Path,
	*,
	limits: InventoryLimits = DEFAULT_LIMITS,
	deadline_seconds: float | None = None,
	monotonic: Callable[[], float] = time.monotonic,
) -> dict[str, Any]:
	"""在 tests/gf_core 内取得稳定的测试声明清单。

	只有普通 .gd 和 .py 提供源码字节，但根目录下的所有条目都计入路径及数量预算，并接受链接、
	重解析点、特殊文件类型与跨平台路径冲突检查。

	capture_complete 表示在同一稳定视图上完成了有界清单采集和保守的声明扫描。编译和执行测试另有步骤。
	deadline_seconds 是可注入单调时钟域中的可选绝对截止值，到期时抛出 TestInventoryDeadlineError，
	不返回证据。
	"""
	_validate_limits(limits)
	deadline = _make_advisory_deadline(deadline_seconds, monotonic)
	deadline.check()
	fixed_root_snapshots: list[tuple[Path, str, _FileSnapshot]] = []
	root = _validate_repository_root(
		repository_root,
		directory_snapshots=fixed_root_snapshots,
		deadline=deadline,
	)
	test_root = root.joinpath(*TEST_ROOT_PARTS)
	_validate_fixed_test_root(
		root,
		test_root,
		directory_snapshots=fixed_root_snapshots,
		deadline=deadline,
	)

	state = _BudgetState()
	portable_paths: dict[str, str] = {}
	directory_snapshots: list[tuple[Path, str, _FileSnapshot]] = []
	captured_sources: list[_CapturedSource] = []
	_walk_test_tree(
		test_root,
		root=root,
		depth=0,
		limits=limits,
		state=state,
		portable_paths=portable_paths,
		directory_snapshots=directory_snapshots,
		captured_sources=captured_sources,
		deadline=deadline,
	)

	# 枚举后复核所有已发现对象的身份，避免文件被替换、删除或原地修改时得到混合时刻的证据。
	for path, logical_path, expected in fixed_root_snapshots:
		deadline.check()
		_validate_unchanged_directory_identity(path, logical_path, expected)
	for path, logical_path, expected in directory_snapshots:
		deadline.check()
		_validate_unchanged_path(path, logical_path, expected, expect_directory=True)
	verification_state = _BudgetState()
	for source in captured_sources:
		deadline.check()
		verified_data, verified_snapshot = _read_stable_source(
			source.path,
			source.logical_path,
			source.snapshot,
			limits=limits,
			state=verification_state,
			deadline=deadline,
		)
		if (
			verified_snapshot != source.snapshot
			or hashlib.sha256(verified_data).hexdigest()
			!= source.record["content_sha256"]
		):
			raise TestInventoryDriftError(
				f"test_inventory.source_changed_after_capture:{source.logical_path}"
			)
	# 核对源码可能持续到父目录已被替换，返回前还需再验证一次从根到测试文件的完整目录链。
	for path, logical_path, expected in fixed_root_snapshots:
		deadline.check()
		_validate_unchanged_directory_identity(path, logical_path, expected)
	for path, logical_path, expected in directory_snapshots:
		deadline.check()
		_validate_unchanged_path(path, logical_path, expected, expect_directory=True)

	files = sorted(
		(source.record for source in captured_sources),
		key=lambda record: _portable_sort_key(str(record["path"])),
	)
	test_manifest = [
		{"path": record["path"], "tests": record["tests"]}
		for record in files
	]
	source_manifest = [
		{
			"path": record["path"],
			"language": record["language"],
			"size_bytes": record["size_bytes"],
			"content_sha256": record["content_sha256"],
		}
		for record in files
	]
	source_manifest_sha256 = _stable_digest(
		"gf-validation-test-source-manifest-v1",
		source_manifest,
	)
	test_list_sha256 = _stable_digest(
		"gf-validation-test-list-v1",
		test_manifest,
	)
	result: dict[str, Any] = {
		"schema_version": INVENTORY_SCHEMA_VERSION,
		"discovery_contract_version": DISCOVERY_CONTRACT_VERSION,
		"root": TEST_ROOT_LABEL,
		"capture_complete": True,
		"entry_count": state.entry_count,
		"file_count": len(files),
		"method_count": state.test_method_count,
		"source_bytes": state.total_source_bytes,
		"source_manifest_sha256": source_manifest_sha256,
		"test_list_sha256": test_list_sha256,
		"files": files,
	}
	result["inventory_sha256"] = _stable_digest(
		"gf-validation-test-inventory-v1",
		result,
	)
	deadline.check()
	return result


def _make_advisory_deadline(
	deadline_seconds: float | None,
	monotonic: Callable[[], float],
) -> _AdvisoryDeadline:
	if not callable(monotonic):
		raise TypeError("monotonic must be callable")
	if deadline_seconds is None:
		return _AdvisoryDeadline(None, monotonic)
	if (
		type(deadline_seconds) not in (int, float)
		or not math.isfinite(float(deadline_seconds))
		or float(deadline_seconds) < 0.0
	):
		raise ValueError("deadline_seconds must be a finite non-negative number")
	return _AdvisoryDeadline(float(deadline_seconds), monotonic)


def _validate_limits(limits: InventoryLimits) -> None:
	if not isinstance(limits, InventoryLimits):
		raise TypeError("limits must be an InventoryLimits value")
	for field_name in InventoryLimits.__dataclass_fields__:
		value = getattr(limits, field_name)
		default_value = getattr(DEFAULT_LIMITS, field_name)
		if isinstance(value, bool) or not isinstance(value, int) or value <= 0:
			raise ValueError(f"{field_name} must be a positive integer")
		if value > default_value:
			raise ValueError(
				f"{field_name} cannot exceed the module hard limit of {default_value}"
			)


def _validate_repository_root(
	repository_root: Path,
	*,
	directory_snapshots: list[tuple[Path, str, _FileSnapshot]],
	deadline: _AdvisoryDeadline,
) -> Path:
	try:
		raw_root = os.fspath(repository_root)
	except TypeError as exc:
		raise TypeError("repository_root must be path-like") from exc
	if not isinstance(raw_root, str):
		raise TypeError("repository_root must be a text path")
	if not raw_root or "\0" in raw_root:
		raise TestInventoryInputError("test_inventory.repository_root_invalid")
	root = Path(raw_root)
	if not root.is_absolute() or ".." in root.parts:
		raise TestInventoryInputError("test_inventory.repository_root_not_absolute")
	if os.name == "nt":
		normalized = raw_root.replace("/", "\\")
		if normalized.startswith(("\\\\", "\\?\\", "\\.\\")):
			raise TestInventoryInputError("test_inventory.repository_root_unsupported")

	current = Path(root.anchor)
	for component in root.parts[1:]:
		deadline.check()
		current /= component
		snapshot = _snapshot_path(
			current,
			"repository root",
			expect_directory=True,
		)
		directory_snapshots.append((current, "repository root", snapshot))
	deadline.check()
	return root


def _validate_fixed_test_root(
	root: Path,
	test_root: Path,
	*,
	directory_snapshots: list[tuple[Path, str, _FileSnapshot]],
	deadline: _AdvisoryDeadline,
) -> None:
	current = root
	for part in TEST_ROOT_PARTS:
		deadline.check()
		_validate_path_segment(part)
		current /= part
		logical_path = current.relative_to(root).as_posix()
		snapshot = _snapshot_path(
			current,
			logical_path,
			expect_directory=True,
		)
		directory_snapshots.append((current, logical_path, snapshot))
	if current != test_root:
		raise AssertionError("fixed test root construction drifted")


def _walk_test_tree(
	directory: Path,
	*,
	root: Path,
	depth: int,
	limits: InventoryLimits,
	state: _BudgetState,
	portable_paths: dict[str, str],
	directory_snapshots: list[tuple[Path, str, _FileSnapshot]],
	captured_sources: list[_CapturedSource],
	deadline: _AdvisoryDeadline,
) -> None:
	deadline.check()
	logical_directory = directory.relative_to(root).as_posix()
	if depth > limits.max_directory_depth:
		raise TestInventoryLimitError("test_inventory.directory_depth_limit")
	directory_before = _snapshot_path(
		directory,
		logical_directory,
		expect_directory=True,
	)
	directory_snapshots.append((directory, logical_directory, directory_before))
	try:
		with os.scandir(directory) as iterator:
			entry_names: list[str] = []
			for entry in iterator:
				deadline.check()
				state.entry_count += 1
				if state.entry_count > limits.max_entries:
					raise TestInventoryLimitError("test_inventory.entry_limit")
				_validate_path_segment(entry.name)
				_consume_path_budget(
					f"{logical_directory}/{entry.name}", limits=limits, state=state,
				)
				entry_names.append(entry.name)
	except OSError as exc:
		raise TestInventoryInputError(
			f"test_inventory.directory_unreadable:{logical_directory}"
		) from exc
	deadline.check()

	for entry_name in sorted(entry_names, key=_portable_sort_key):
		deadline.check()
		_validate_path_segment(entry_name)
		path = directory / entry_name
		logical_path = path.relative_to(root).as_posix()
		portable_key = _portable_key(logical_path)
		previous_path = portable_paths.setdefault(portable_key, logical_path)
		if previous_path != logical_path:
			raise TestInventoryInputError(
				"test_inventory.portable_path_collision:"
				f"{previous_path}:{logical_path}"
			)

		entry_snapshot = _snapshot_path(path, logical_path)
		mode = entry_snapshot.mode
		if stat.S_ISDIR(mode):
			_walk_test_tree(
				path,
				root=root,
				depth=depth + 1,
				limits=limits,
				state=state,
				portable_paths=portable_paths,
				directory_snapshots=directory_snapshots,
				captured_sources=captured_sources,
				deadline=deadline,
			)
			continue
		if not stat.S_ISREG(mode):
			raise TestInventoryInputError(
				f"test_inventory.special_entry_rejected:{logical_path}"
			)
		if path.suffix not in {".gd", ".py"}:
			continue

		state.source_file_count += 1
		if state.source_file_count > limits.max_source_files:
			raise TestInventoryLimitError("test_inventory.source_file_limit")
		data, final_snapshot = _read_stable_source(
			path,
			logical_path,
			entry_snapshot,
			limits=limits,
			state=state,
			deadline=deadline,
		)
		deadline.check()
		try:
			text = data.decode("utf-8", errors="strict")
		except UnicodeDecodeError as exc:
			raise TestInventoryInputError(
				f"test_inventory.source_not_utf8:{logical_path}"
			) from exc
		if data.startswith(codecs.BOM_UTF8):
			raise TestInventoryInputError(
				f"test_inventory.source_has_utf8_bom:{logical_path}"
			)

		if path.suffix == ".gd":
			language = "gdscript"
			tests = discover_gdscript_tests(text, logical_path)
		else:
			language = "python"
			tests = _discover_python_tests(text, logical_path)
		tests = sorted(tests, key=_portable_sort_key)
		if len(set(tests)) != len(tests):
			raise TestInventoryInputError(
				f"test_inventory.duplicate_test_id:{logical_path}"
			)
		for test_name in tests:
			method_bytes = len(test_name.encode("utf-8", errors="strict"))
			if method_bytes > limits.max_method_name_bytes:
				raise TestInventoryLimitError(
					f"test_inventory.method_name_limit:{logical_path}"
				)
		state.test_method_count += len(tests)
		if state.test_method_count > limits.max_test_methods:
			raise TestInventoryLimitError("test_inventory.test_method_limit")
		content_sha256 = hashlib.sha256(data).hexdigest()
		record = {
			"path": logical_path,
			"language": language,
			"size_bytes": len(data),
			"content_sha256": content_sha256,
			"method_count": len(tests),
			"test_list_sha256": _stable_digest(
				"gf-validation-test-file-list-v1",
				tests,
			),
			"tests": tests,
		}
		captured_sources.append(
			_CapturedSource(path, logical_path, final_snapshot, record)
		)

	_validate_unchanged_path(
		directory,
		logical_directory,
		directory_before,
		expect_directory=True,
	)
	deadline.check()


def _consume_path_budget(
	logical_path: str,
	*,
	limits: InventoryLimits,
	state: _BudgetState,
) -> None:
	try:
		path_size = len(logical_path.encode("utf-8", errors="strict"))
	except UnicodeEncodeError as exc:
		raise TestInventoryInputError("test_inventory.path_not_utf8") from exc
	if path_size > limits.max_path_bytes:
		raise TestInventoryLimitError("test_inventory.path_length_limit")
	state.total_path_bytes += path_size
	if state.total_path_bytes > limits.max_total_path_bytes:
		raise TestInventoryLimitError("test_inventory.total_path_limit")


def _read_stable_source(
	path: Path,
	logical_path: str,
	before: _FileSnapshot,
	*,
	limits: InventoryLimits,
	state: _BudgetState,
	deadline: _AdvisoryDeadline,
) -> tuple[bytes, _FileSnapshot]:
	deadline.check()
	if before.size < 0 or before.size > limits.max_source_file_bytes:
		raise TestInventoryLimitError(
			f"test_inventory.source_file_size_limit:{logical_path}"
		)
	projected_total = state.total_source_bytes + before.size
	if projected_total > limits.max_total_source_bytes:
		raise TestInventoryLimitError("test_inventory.total_source_size_limit")

	flags = (
		os.O_RDONLY
		| getattr(os, "O_BINARY", 0)
		| getattr(os, "O_CLOEXEC", 0)
		| getattr(os, "O_NOFOLLOW", 0)
	)
	try:
		file_descriptor = os.open(path, flags)
	except OSError as exc:
		raise TestInventoryInputError(
			f"test_inventory.source_open_failed:{logical_path}"
		) from exc
	try:
		deadline.check()
		opened = _snapshot_open_file(file_descriptor)
		if not stat.S_ISREG(opened.mode) or not _same_file_snapshot(
			opened,
			before,
			allow_windows_ctime_difference=True,
		):
			raise TestInventoryDriftError(
				f"test_inventory.source_changed_while_opening:{logical_path}"
			)
		chunks: list[bytes] = []
		remaining_with_growth_probe = before.size + 1
		while remaining_with_growth_probe > 0:
			deadline.check()
			chunk = os.read(
				file_descriptor,
				min(READ_CHUNK_BYTES, remaining_with_growth_probe),
			)
			deadline.check()
			if not chunk:
				break
			chunks.append(chunk)
			remaining_with_growth_probe -= len(chunk)
		data = b"".join(chunks)
		if len(data) != before.size:
			raise TestInventoryDriftError(
				f"test_inventory.source_size_changed:{logical_path}"
			)
		opened_after = _snapshot_open_file(file_descriptor)
		if opened_after != opened:
			raise TestInventoryDriftError(
				f"test_inventory.source_changed_while_reading:{logical_path}"
			)
	finally:
		try:
			os.close(file_descriptor)
		except OSError as exc:
			raise TestInventoryInputError(
				f"test_inventory.source_close_failed:{logical_path}"
			) from exc

	deadline.check()
	path_after = _snapshot_path(path, logical_path, expect_directory=False)
	if not _same_file_snapshot(
		path_after,
		opened_after,
		allow_windows_ctime_difference=True,
	):
		raise TestInventoryDriftError(
			f"test_inventory.source_replaced_while_reading:{logical_path}"
		)
	state.total_source_bytes = projected_total
	return data, opened_after


def _strip_inline_annotations(masked: str, logical_path: str) -> str:
	"""移除声明前的注解（含多行参数），保留原始缩进及物理行数。"""
	out: list[str] = []
	depth = 0
	indent = ""
	for line in masked.split("\n"):
		stripped = line.lstrip(" \t")
		if not depth:
			if not stripped.startswith("@"):
				out.append(line)
				continue
			indent = line[:len(line) - len(stripped)]
		pos = 0
		while pos < len(stripped):
			if not depth:
				if stripped[pos] != "@":
					break
				pos += 1
				while pos < len(stripped) and (stripped[pos].isalnum() or stripped[pos] == "_"):
					pos += 1
				while pos < len(stripped) and stripped[pos] in " \t":
					pos += 1
				if pos == len(stripped) or stripped[pos] != "(":
					continue
			if stripped[pos] == "(":
				depth += 1
			elif stripped[pos] == ")":
				depth -= 1
			pos += 1
			if not depth:
				while pos < len(stripped) and stripped[pos] in " \t":
					pos += 1
		out.append(indent + stripped[pos:])
	if depth:
		raise TestInventoryInputError(f"test_inventory.unclosed_annotation:{logical_path}")
	return "\n".join(out)


@dataclass(frozen=True)
class GDScriptDeclarations:
	"""同一次词法扫描得到的代码、可收集测试及所有具名方法的限定名。"""

	code: str
	tests: list[str]
	methods: dict[int, str]
	# Qualified implementation -> suites that actually inherit or define it.
	owners: dict[str, list[str]]


def scan_gdscript_declarations(text: str, logical_path: str) -> GDScriptDeclarations:
	text = text.replace("\r\n", "\n").replace("\r", "\n")
	masked = _strip_inline_annotations(mask_gdscript_non_code(text, logical_path), logical_path)
	methods: dict[int, str] = {}
	top_level_tests: list[str] = []
	class_bases: dict[str, str] = {}
	class_tests: dict[str, list[str]] = {}
	class_stack: list[tuple[int, str]] = []
	lines = zip(text.split("\n"), masked.split("\n"), strict=True)
	for number, (source_line, masked_line) in enumerate(lines, 1):
		if not masked_line.strip():
			continue
		indent_text = masked_line[:len(masked_line) - len(masked_line.lstrip("\t "))]
		indent = len(indent_text.expandtabs(8))
		while class_stack and indent <= class_stack[-1][0]:
			class_stack.pop()
		if masked_line.startswith("const ") and (alias := _GUT_PRELOAD.match(source_line)):
			class_bases[alias[1]] = _GUT_TEST_SCRIPT_PATH
			continue
		if masked_line.startswith("class ") and (path_base := _INLINE_PATH_BASE.match(source_line)):
			class_stack.append((indent, path_base[1]))
			class_bases[path_base[1]] = path_base[2]
			class_tests.setdefault(path_base[1], [])
			continue
		class_match = _GDSCRIPT_CLASS_PATTERN.match(masked_line)
		if class_match is not None:
			class_name = class_match.group("name")
			class_stack.append((indent, class_name))
			if indent == 0:
				class_bases[class_name] = class_match.group("base") or ""
				class_tests.setdefault(class_name, [])
			continue
		extends_match = _GDSCRIPT_EXTENDS_PATTERN.match(masked_line)
		path_extends_match = _GDSCRIPT_PATH_EXTENDS_PATTERN.match(source_line)
		if (
			len(class_stack) == 1
			and class_stack[0][0] == 0
			and indent > class_stack[0][0]
			and (extends_match is not None or path_extends_match is not None)
		):
			base_name = (
				extends_match.group("base")
				if extends_match is not None
				else path_extends_match.group("base")
			)
			class_bases[class_stack[0][1]] = base_name
			continue
		method = _GDSCRIPT_METHOD_PATTERN.match(masked_line)
		if method is None:
			continue
		test_name = method.group("name")
		methods[number] = ".".join([name for _, name in class_stack] + [test_name])
		if not test_name.startswith("test_"):
			continue
		if indent == 0:
			top_level_tests.append(test_name)
		elif len(class_stack) == 1 and class_stack[0][0] == 0:
			class_tests.setdefault(class_stack[0][1], []).append(test_name)

	tests = list(top_level_tests)
	owners = {name: [name] for name in top_level_tests}
	for suite in class_tests:
		if not suite.startswith("Test"):
			continue
		lineage: list[str] = []
		base = suite
		while base in class_bases and base not in lineage:
			lineage.append(base)
			base = class_bases[base]
		if base not in {"GutTest", _GUT_TEST_SCRIPT_PATH}:
			continue
		overridden: set[str] = set()
		for owner in lineage:
			for method in class_tests.get(owner, []):
				if method in overridden:
					continue
				name = f"{suite}.{method}"
				tests.append(name)
				owners.setdefault(f"{owner}.{method}", []).append(name)
			overridden.update(class_tests.get(owner, []))
	for test_name in tests:
		if not all(part.isidentifier() for part in test_name.split(".")):
			raise TestInventoryInputError(
				f"test_inventory.invalid_gdscript_test_name:{logical_path}"
			)
	return GDScriptDeclarations(masked, tests, methods, owners)


def discover_gdscript_tests(text: str, logical_path: str) -> list[str]:
	return scan_gdscript_declarations(text, logical_path).tests


def mask_gdscript_non_code(text: str, logical_path: str) -> str:
	"""以保守的词法规则屏蔽字面量与注释，输入不完整时拒绝继续。

	这里只验证字符串 token 的边界和受支持的转义形态。脚本能否编译由 Godot 解析器判断。
	"""
	if "\0" in text:
		raise TestInventoryInputError(
			f"test_inventory.gdscript_invalid_control_character:{logical_path}"
		)
	masked = list(text)
	index = 0
	state = "code"
	quote = ""
	raw_string = False
	while index < len(text):
		character = text[index]
		if state == "code":
			if character == "#":
				while index < len(text) and text[index] not in "\r\n":
					masked[index] = " "
					index += 1
				continue
			if character in {'"', "'"}:
				quote = character
				raw_string = _is_raw_string_prefix(text, index)
				if text.startswith(character * 3, index):
					state = "triple"
					for offset in range(3):
						masked[index + offset] = " "
					index += 3
				else:
					state = "string"
					masked[index] = " "
					index += 1
				continue
			index += 1
			continue

		if state == "string":
			if character == "\\":
				index = _mask_gdscript_escape(
					text,
					masked,
					index,
					logical_path,
					raw_string=raw_string,
				)
				continue
			if character in "\r\n":
				raise TestInventoryInputError(
					f"test_inventory.gdscript_unescaped_newline:{logical_path}"
				)
			masked[index] = " "
			if character == quote:
				state = "code"
				raw_string = False
			index += 1
			continue

		# 三引号字符串保留其中的换行，以维持字符串外声明锚点的原始行号。
		if character == "\\":
			index = _mask_gdscript_escape(
				text,
				masked,
				index,
				logical_path,
				raw_string=raw_string,
			)
			continue
		if text.startswith(quote * 3, index):
			for offset in range(3):
				masked[index + offset] = " "
			index += 3
			state = "code"
			raw_string = False
			continue
		if character not in "\r\n":
			masked[index] = " "
		index += 1
	if state != "code":
		raise TestInventoryInputError(
			f"test_inventory.gdscript_unterminated_string:{logical_path}"
		)
	return "".join(masked)


def _is_raw_string_prefix(text: str, quote_index: int) -> bool:
	prefix_index = quote_index - 1
	if prefix_index < 0 or text[prefix_index] != "r":
		return False
	if prefix_index == 0:
		return True
	previous = text[prefix_index - 1]
	return not (previous == "_" or previous.isalnum())


def _mask_gdscript_escape(
	text: str,
	masked: list[str],
	index: int,
	logical_path: str,
	*,
	raw_string: bool,
) -> int:
	masked[index] = " "
	next_index = index + 1
	if next_index >= len(text):
		raise TestInventoryInputError(
			f"test_inventory.gdscript_dangling_escape:{logical_path}"
		)
	next_character = text[next_index]
	if next_character == "\r":
		if next_index + 1 < len(text) and text[next_index + 1] == "\n":
			return next_index + 2
		return next_index + 1
	if next_character == "\n":
		return next_index + 1
	masked[next_index] = " "
	if raw_string or next_character in _GDSCRIPT_SIMPLE_ESCAPES:
		return next_index + 1
	if next_character in {"u", "U"}:
		digit_count = 4 if next_character == "u" else 6
		digits_start = next_index + 1
		digits_end = digits_start + digit_count
		digits = text[digits_start:digits_end]
		if (
			len(digits) == digit_count
			and all(digit in _HEXADECIMAL_DIGITS for digit in digits)
		):
			for digit_index in range(digits_start, digits_end):
				masked[digit_index] = " "
			return digits_end
		raise TestInventoryInputError(
			f"test_inventory.gdscript_invalid_escape:{logical_path}"
		)
	raise TestInventoryInputError(
		f"test_inventory.gdscript_invalid_escape:{logical_path}"
	)


def _discover_python_tests(text: str, logical_path: str) -> list[str]:
	try:
		tree = ast.parse(text, filename=logical_path)
	except (SyntaxError, ValueError, TypeError, MemoryError, RecursionError) as exc:
		raise TestInventoryInputError(
			f"test_inventory.python_parse_failed:{logical_path}"
		) from exc
	return list(python_test_declarations(tree).values())


def python_test_declarations(tree: ast.AST) -> dict[ast.AST, str]:
	"""Share test identities without importing project classes or running the loader."""
	tests: dict[ast.AST, str] = {}

	def visit_node(node: ast.AST, owners: tuple[str, ...]) -> None:
		if isinstance(node, ast.ClassDef):
			for statement in node.body:
				visit_node(statement, (*owners, node.name))
			return
		if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
			# unittest discovers method names beginning with test. Module functions
			# retain the repository's test_ convention. Ignore local helpers.
			if node.name.startswith("test" if owners else "test_"):
				tests[node] = ".".join((*owners, node.name))
			return
		if isinstance(node, ast.Lambda):
			return
		for child in ast.iter_child_nodes(node):
			visit_node(child, owners)

	visit_node(tree, ())
	return tests


def _snapshot_path(
	path: Path,
	logical_path: str,
	*,
	expect_directory: bool | None = None,
) -> _FileSnapshot:
	try:
		value = path.lstat()
	except OSError as exc:
		raise TestInventoryInputError(
			f"test_inventory.path_unavailable:{logical_path}"
		) from exc
	if stat.S_ISLNK(value.st_mode) or _has_reparse_attribute(value):
		raise TestInventoryInputError(
			f"test_inventory.link_or_reparse_rejected:{logical_path}"
		)
	if expect_directory is True and not stat.S_ISDIR(value.st_mode):
		raise TestInventoryInputError(
			f"test_inventory.directory_required:{logical_path}"
		)
	if expect_directory is False and not stat.S_ISREG(value.st_mode):
		raise TestInventoryInputError(
			f"test_inventory.regular_file_required:{logical_path}"
		)
	return _snapshot_from_stat(value)


def _snapshot_from_stat(value: os.stat_result) -> _FileSnapshot:
	inode = int(getattr(value, "st_ino", 0))
	device = int(getattr(value, "st_dev", 0))
	if inode <= 0:
		raise TestInventoryInputError("test_inventory.identity_unavailable")
	ctime_ns = int(getattr(value, "st_ctime_ns", round(value.st_ctime * 1_000_000_000)))
	return _FileSnapshot(
		device=device,
		inode=inode,
		mode=int(value.st_mode),
		size=int(value.st_size),
		mtime_ns=int(getattr(value, "st_mtime_ns", round(value.st_mtime * 1_000_000_000))),
		ctime_ns=ctime_ns,
		change_time_ns=ctime_ns if os.name != "nt" else None,
	)


def _snapshot_open_file(file_descriptor: int) -> _FileSnapshot:
	snapshot = _snapshot_from_stat(os.fstat(file_descriptor))
	if os.name != "nt":
		return snapshot
	return replace(
		snapshot,
		change_time_ns=_windows_file_change_time_ns(file_descriptor),
	)


def _windows_file_change_time_ns(file_descriptor: int) -> int:
	if os.name != "nt":
		raise AssertionError("Windows file change time queried on another platform")
	try:
		import ctypes
		import msvcrt
		from ctypes import wintypes

		class FileBasicInfo(ctypes.Structure):
			_fields_ = [
				("creation_time", ctypes.c_longlong),
				("last_access_time", ctypes.c_longlong),
				("last_write_time", ctypes.c_longlong),
				("change_time", ctypes.c_longlong),
				("file_attributes", wintypes.DWORD),
			]

		kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
		query = kernel32.GetFileInformationByHandleEx
		query.argtypes = [
			wintypes.HANDLE,
			ctypes.c_int,
			ctypes.c_void_p,
			wintypes.DWORD,
		]
		query.restype = wintypes.BOOL
		handle = msvcrt.get_osfhandle(file_descriptor)
		information = FileBasicInfo()
		ctypes.set_last_error(0)
		if not query(
			wintypes.HANDLE(handle),
			0,  # FileBasicInfo
			ctypes.byref(information),
			ctypes.sizeof(information),
		):
			raise OSError(ctypes.get_last_error(), "GetFileInformationByHandleEx")
		change_time = int(information.change_time)
	except (ImportError, AttributeError, OSError, TypeError, ValueError):
		raise TestInventoryInputError(
			"test_inventory.windows_change_time_unavailable"
		) from None
	if change_time <= 0:
		raise TestInventoryInputError(
			"test_inventory.windows_change_time_unavailable"
		)
	# FILE_BASIC_INFO 时间戳是从 1601-01-01 起计的有符号数，单位为 100 纳秒。
	return change_time * 100


def _validate_unchanged_path(
	path: Path,
	logical_path: str,
	expected: _FileSnapshot,
	*,
	expect_directory: bool,
) -> None:
	try:
		actual = _snapshot_path(
			path,
			logical_path,
			expect_directory=expect_directory,
		)
	except TestInventoryInputError as exc:
		raise TestInventoryDriftError(
			f"test_inventory.path_changed:{logical_path}"
		) from exc
	if actual != expected:
		raise TestInventoryDriftError(
			f"test_inventory.path_changed:{logical_path}"
		)


def _validate_unchanged_directory_identity(
	path: Path,
	logical_path: str,
	expected: _FileSnapshot,
) -> None:
	try:
		actual = _snapshot_path(
			path,
			logical_path,
			expect_directory=True,
		)
	except TestInventoryInputError as exc:
		raise TestInventoryDriftError(
			f"test_inventory.path_changed:{logical_path}"
		) from exc
	if (
		actual.device != expected.device
		or actual.inode != expected.inode
		or actual.mode != expected.mode
	):
		raise TestInventoryDriftError(
			f"test_inventory.path_changed:{logical_path}"
		)


def _same_file_snapshot(
	left: _FileSnapshot,
	right: _FileSnapshot,
	*,
	allow_windows_ctime_difference: bool,
) -> bool:
	return (
		left.device == right.device
		and left.inode == right.inode
		and left.mode == right.mode
		and left.size == right.size
		and left.mtime_ns == right.mtime_ns
		and (
			left.ctime_ns == right.ctime_ns
			or (allow_windows_ctime_difference and os.name == "nt")
		)
		and (
			left.change_time_ns == right.change_time_ns
			or (
				allow_windows_ctime_difference
				and os.name == "nt"
				and (
					left.change_time_ns is None
					or right.change_time_ns is None
				)
			)
		)
	)


def _has_reparse_attribute(value: os.stat_result) -> bool:
	return bool(
		int(getattr(value, "st_file_attributes", 0))
		& FILE_ATTRIBUTE_REPARSE_POINT
	)


def _validate_path_segment(segment: str) -> None:
	if not segment or segment in {".", ".."}:
		raise TestInventoryInputError("test_inventory.path_segment_invalid")
	try:
		segment_bytes = segment.encode("utf-8", errors="strict")
	except UnicodeEncodeError as exc:
		raise TestInventoryInputError("test_inventory.path_not_utf8") from exc
	if len(segment_bytes) > 255:
		raise TestInventoryLimitError("test_inventory.path_segment_limit")
	if any(ord(character) < 32 or ord(character) == 127 for character in segment):
		raise TestInventoryInputError("test_inventory.path_control_character")
	if not portable_path_component_is_valid(
		segment,
		allow_manifest_glob_characters=False,
	):
		raise TestInventoryInputError("test_inventory.path_not_portable")


def _portable_key(value: str) -> str:
	return unicodedata.normalize("NFC", value).casefold()


def _portable_sort_key(value: str) -> tuple[str, bytes]:
	return (_portable_key(value), value.encode("utf-8", errors="strict"))


def _stable_digest(domain: str, value: Any) -> str:
	payload = json.dumps(
		value,
		allow_nan=False,
		ensure_ascii=False,
		sort_keys=True,
		separators=(",", ":"),
	).encode("utf-8")
	digest = hashlib.sha256()
	digest.update(domain.encode("ascii"))
	digest.update(b"\0")
	digest.update(payload)
	return digest.hexdigest()
