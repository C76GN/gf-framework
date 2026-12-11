#!/usr/bin/env python3
"""从 GF 的 GDScript 声明生成供维护工具检索的精简 API 索引。"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

from generated_output_transaction import compare_generated_tree
from generated_output_transaction import lexical_absolute_path
from generated_output_transaction import owned_generated_files, replace_generated_trees
from generated_output_transaction import validate_controlled_path
from gdscript_api_parser import ApiDocs
from gdscript_api_parser import ApiClass
from gdscript_api_parser import ApiMember
from gdscript_api_parser import flatten_api_classes
from gdscript_api_parser import full_api_class_name
from gf_api_owners import ApiOwner
from gf_api_owners import OWNER_KIND_AUTOLOAD
from gf_api_owners import OWNER_KIND_CLASS
from gf_api_owners import collect_api_owners


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_OUTPUT_ROOT = lexical_absolute_path(ROOT / "ai_analysis/generated_api")
HTML_COMMENT_PATTERN = re.compile(r"<!--.*?-->", re.DOTALL)
FENCE_START_PATTERN = re.compile(r"^\s*(`{3,}|~{3,})")
REFERENCE_LINK_PATTERN = re.compile(r"\[([^\]\n]+)\]\[[^\]\n]*\]")
REFERENCE_DEFINITION_PATTERN = re.compile(r"^\s{0,3}\[[^\]\n]+\]:\s+\S+")


def main(argv: list[str] | None = None) -> int:
	"""按 CLI 选择生成或核验维护用 API 索引，返回脚本退出码供调用方汇总。"""
	parser = argparse.ArgumentParser(description="Generate GF AI API docs.")
	parser.add_argument("--source", default="addons/gf", help="GDScript source root.")
	parser.add_argument("--output", default="ai_analysis/generated_api", help="Output directory.")
	parser.add_argument("--check", action="store_true", help="Fail if existing generated files are stale.")
	parser.add_argument(
		"--check-or-generate",
		action="store_true",
		help="Check existing generated files, or generate them when the output directory is absent.",
	)
	parser.add_argument("--wiki", default="docs/zh", help="Documentation root used by --check-wiki-coverage.")
	parser.add_argument(
		"--check-wiki-coverage",
		action="store_true",
		help="Fail if public API owners are not mentioned in non-changelog documentation pages.",
	)
	parser.add_argument(
		"--allow-unsafe-output-root",
		action="store_true",
		help=(
			"Replace the entire custom output directory. Use a new or empty directory, "
			"or an unchanged generated tree. Extra files and manual edits stop publication."
		),
	)
	args = parser.parse_args(argv)

	source_root = (ROOT / args.source).resolve()
	output_dir = lexical_absolute_path(ROOT / args.output)
	if not source_root.exists():
		print(f"source root not found: {source_root}", file=sys.stderr)
		return 2
	output_root_errors = validate_generated_output_root(
		output_dir,
		DEFAULT_OUTPUT_ROOT,
		args.allow_unsafe_output_root,
	)
	if output_root_errors:
		for error in output_root_errors:
			print(error, file=sys.stderr)
		return 2

	try:
		api_owners = collect_api(source_root)
		desired = render_outputs(api_owners, source_root)
	except ValueError as error:
		print(f"AI API generation input is invalid: {error}", file=sys.stderr)
		return 2
	coverage_status = 0
	if args.check_wiki_coverage:
		coverage_status = check_wiki_coverage(api_owners, (ROOT / args.wiki).resolve())
	if args.check:
		check_status = check_outputs(output_dir, desired)
		return max(check_status, coverage_status)
	if args.check_or_generate and output_dir.exists():
		check_status = check_outputs(output_dir, desired)
		return max(check_status, coverage_status)
	try:
		write_outputs(output_dir, desired)
	except (ValueError, OSError) as error:
		print(f"Could not publish generated output: {error}", file=sys.stderr)
		return 2
	class_count = sum(1 for owner in api_owners if owner.kind == OWNER_KIND_CLASS)
	autoload_count = sum(1 for owner in api_owners if owner.kind == OWNER_KIND_AUTOLOAD)
	inner_classes = [inner for owner in api_owners for inner in flatten_api_classes(owner.script.inner_classes)]
	method_count = sum(len(owner.script.methods) for owner in api_owners) + sum(len(inner.methods) for inner in inner_classes)
	print(
		f"generated {len(api_owners)} files, {class_count} classes, "
		f"{autoload_count} autoloads, {len(inner_classes)} inner classes, {method_count} public methods"
	)
	print(f"output: {output_dir}")
	if args.check_or_generate:
		print("AI API docs were generated because the output directory was missing.")
	return coverage_status


def collect_api(source_root: Path) -> list[ApiOwner]:
	return collect_api_owners(source_root, ROOT)


def render_outputs(api_owners: list[ApiOwner], source_root: Path) -> dict[str, str]:
	validate_api_owners(api_owners)
	files_payload = [api_owner_to_dict(owner) for owner in api_owners]
	semantic_payload = [semantic_api_owner_to_dict(owner) for owner in api_owners]
	source_digest = hashlib.sha256(
		json.dumps(semantic_payload, ensure_ascii=False, sort_keys=True).encode("utf-8")
	).hexdigest()
	location_digest = hashlib.sha256(
		json.dumps(files_payload, ensure_ascii=False, sort_keys=True).encode("utf-8")
	).hexdigest()
	payload = {
		"schema_version": 4,
		"source_digest": source_digest,
		"location_digest": location_digest,
		"source_root": source_root.relative_to(ROOT).as_posix(),
		"file_count": len(api_owners),
		"owner_count": len(api_owners),
		"class_count": sum(1 for owner in api_owners if owner.kind == OWNER_KIND_CLASS),
		"autoload_count": sum(1 for owner in api_owners if owner.kind == OWNER_KIND_AUTOLOAD),
		"inner_class_count": sum(len(flatten_api_classes(owner.script.inner_classes)) for owner in api_owners),
		"public_method_count": sum(
			len(owner.script.methods) + sum(len(inner.methods) for inner in flatten_api_classes(owner.script.inner_classes))
			for owner in api_owners
		),
		"files": files_payload,
	}
	outputs = {
		"api.json": json.dumps(payload, ensure_ascii=False, indent=2) + "\n",
		"index.md": render_index(api_owners, payload),
	}
	for module in sorted({owner.script.module for owner in api_owners}):
		module_owners = [owner for owner in api_owners if owner.script.module == module]
		outputs[f"modules/{safe_file_name(module)}.md"] = render_module(module, module_owners)
	return outputs


def api_owner_to_dict(owner: ApiOwner) -> dict[str, Any]:
	api_file = owner.script
	return {
		"path": api_file.path,
		"module": api_file.module,
		"class_name": api_file.class_name,
		"owner_kind": owner.kind,
		"owner_name": owner.name,
		"package_id": owner.package_id,
		"extends": api_file.extends,
		"summary": docs_to_ai_lines(api_file.docs),
		"signals": [api_item_to_dict(item) for item in api_file.signals],
		"enums": [api_item_to_dict(item) for item in api_file.enums],
		"constants": [api_item_to_dict(item) for item in api_file.constants],
		"variables": [api_item_to_dict(item) for item in api_file.properties],
		"methods": [api_item_to_dict(item) for item in api_file.methods],
		"inner_classes": [inner_class_to_dict(inner, owner.package_id) for inner in api_file.inner_classes],
	}


def semantic_api_owner_to_dict(owner: ApiOwner) -> dict[str, Any]:
	api_file = owner.script
	return {
		"path": api_file.path,
		"module": api_file.module,
		"class_name": api_file.class_name,
		"owner_kind": owner.kind,
		"owner_name": owner.name,
		"package_id": owner.package_id,
		"extends": api_file.extends,
		"summary": docs_to_ai_lines(api_file.docs),
		"signals": [semantic_api_item_to_dict(item) for item in api_file.signals],
		"enums": [semantic_api_item_to_dict(item) for item in api_file.enums],
		"constants": [semantic_api_item_to_dict(item) for item in api_file.constants],
		"variables": [semantic_api_item_to_dict(item) for item in api_file.properties],
		"methods": [semantic_api_item_to_dict(item) for item in api_file.methods],
		"inner_classes": [inner_class_to_dict(inner, owner.package_id, semantic=True) for inner in api_file.inner_classes],
	}


def inner_class_to_dict(api_class: ApiClass, package_id: str, *, semantic: bool = False) -> dict[str, Any]:
	project_member = semantic_api_item_to_dict if semantic else api_item_to_dict
	name = full_api_class_name(api_class)
	payload = {
		"path": api_class.path,
		"module": api_class.module,
		"class_name": name,
		"owner_kind": "inner_class",
		"owner_name": name,
		"package_id": package_id,
		"extends": api_class.extends,
		"summary": docs_to_ai_lines(api_class.docs),
		"signals": [project_member(item) for item in api_class.signals],
		"enums": [project_member(item) for item in api_class.enums],
		"constants": [project_member(item) for item in api_class.constants],
		"variables": [project_member(item) for item in api_class.properties],
		"methods": [project_member(item) for item in api_class.methods],
		"inner_classes": [inner_class_to_dict(inner, package_id, semantic=semantic) for inner in api_class.inner_classes],
	}
	if not semantic:
		payload["line"] = api_class.line
	return payload


def api_item_to_dict(item: ApiMember) -> dict[str, Any]:
	return {
		"kind": ai_member_kind(item),
		"name": item.name,
		"signature": item.signature,
		"line": item.line,
		"docs": docs_to_ai_lines(item.docs),
		"decorators": item.decorators,
	}


def semantic_api_item_to_dict(item: ApiMember) -> dict[str, Any]:
	return {
		"kind": ai_member_kind(item),
		"name": item.name,
		"signature": item.signature,
		"docs": docs_to_ai_lines(item.docs),
		"decorators": item.decorators,
	}


def ai_member_kind(item: ApiMember) -> str:
	if item.kind == "property":
		return "var"
	if item.kind == "method":
		return "func"
	return item.kind


def validate_api_owners(api_owners: list[ApiOwner]) -> None:
	identities: dict[str, str] = {}
	for owner in api_owners:
		if owner.kind not in (OWNER_KIND_CLASS, OWNER_KIND_AUTOLOAD) or not owner.name:
			raise ValueError(f"AI API file has no explicit owner identity: {owner.script.path}")
		if owner.kind == OWNER_KIND_CLASS:
			if (
				owner.script.class_name != owner.name
				or owner.script.api_owner_kind
				or owner.script.api_owner_name
			):
				raise ValueError(f"AI class owner identity does not match its script: {owner.name}")
		elif (
			owner.script.class_name
			or owner.script.api_owner_kind != OWNER_KIND_AUTOLOAD
			or owner.script.api_owner_name != owner.name
		):
			raise ValueError(f"AI autoload owner identity does not match its script: {owner.name}")
		if not owner.package_id:
			raise ValueError(f"AI API owner has no package identity: {owner.kind}:{owner.name}")
		identity = owner.name.casefold()
		previous = identities.get(identity)
		if previous is not None:
			raise ValueError(
				f"AI API owner identity collision: {previous} and {owner.kind}:{owner.name}"
			)
		identities[identity] = f"{owner.kind}:{owner.name}"


def docs_to_ai_lines(docs: ApiDocs) -> list[str]:
	lines = docs.description[:]
	for tag_name in sorted(docs.tags):
		for value in docs.tags[tag_name]:
			lines.append(f"@{tag_name} {value}".strip())
	return lines


def render_index(api_owners: list[ApiOwner], payload: dict[str, Any]) -> str:
	lines = [
		"# GF AI API Index",
		"",
		f"source_digest: {payload['source_digest']}",
		f"location_digest: {payload['location_digest']}",
		f"source_root: {payload['source_root']}",
		f"file_count: {payload['file_count']}",
		f"owner_count: {payload['owner_count']}",
		f"class_count: {payload['class_count']}",
		f"inner_class_count: {payload['inner_class_count']}",
		f"autoload_count: {payload['autoload_count']}",
		f"public_method_count: {payload['public_method_count']}",
		"",
		"## Modules",
		"",
	]
	for module in sorted({owner.script.module for owner in api_owners}):
		module_owners = [owner for owner in api_owners if owner.script.module == module]
		lines.append(
			f"- {module}: {len(module_owners)} files -> modules/{safe_file_name(module)}.md"
		)
	lines.extend(["", "## API Owners", ""])
	for owner in api_owners:
		item = owner.script
		lines.append(
			f"- {owner.kind}:{owner.name} | {owner.package_id} "
			f"| {item.extends} | {item.module} | {item.path}"
		)
		for inner in flatten_api_classes(item.inner_classes):
			lines.append(
				f"- inner_class:{full_api_class_name(inner)} | {owner.package_id} "
				f"| {inner.extends} | {inner.module} | {inner.path}:{inner.line}"
			)
	return "\n".join(lines) + "\n"


def render_module(module: str, api_owners: list[ApiOwner]) -> str:
	lines = [f"# Module {module}", ""]
	for owner in api_owners:
		api_file = owner.script
		lines.extend([
			f"## {owner.name}",
			f"owner_kind: {owner.kind}",
			f"package_id: {owner.package_id}",
			f"path: {api_file.path}",
			f"extends: {api_file.extends}",
			f"summary: {' '.join(docs_to_ai_lines(api_file.docs))}",
			"",
		])
		append_items(lines, "signals", api_file.signals)
		append_items(lines, "enums", api_file.enums)
		append_items(lines, "constants", api_file.constants)
		append_items(lines, "variables", api_file.properties)
		append_items(lines, "methods", api_file.methods)
		for inner in flatten_api_classes(api_file.inner_classes):
			lines.extend([
				f"## {full_api_class_name(inner)}",
				"owner_kind: inner_class",
				f"package_id: {owner.package_id}",
				f"path: {inner.path}",
				f"line: {inner.line}",
				f"extends: {inner.extends}",
				f"summary: {' '.join(docs_to_ai_lines(inner.docs))}",
				"",
			])
			for title, items in (
				("signals", inner.signals), ("enums", inner.enums),
				("constants", inner.constants), ("variables", inner.properties), ("methods", inner.methods),
			):
				append_items(lines, title, items)
	return "\n".join(lines) + "\n"


def append_items(lines: list[str], title: str, items: list[ApiMember]) -> None:
	lines.append(f"### {title}")
	if not items:
		lines.extend(["- none", ""])
		return
	for item in items:
		docs = " ".join(docs_to_ai_lines(item.docs))
		decorators = " ".join(item.decorators)
		prefix = f"{decorators} " if decorators else ""
		lines.append(f"- line {item.line}: `{prefix}{item.signature}`")
		if docs:
			lines.append(f"  docs: {docs}")
	lines.append("")


def safe_file_name(module: str) -> str:
	return module.replace("/", "__").replace("\\", "__")


def write_outputs(output_dir: Path, desired: dict[str, str]) -> None:
	custom = output_dir != DEFAULT_OUTPUT_ROOT
	if custom:
		desired = owned_generated_files(desired, "ai-api")
	replace_generated_trees([(output_dir, desired)], custom_roots=(output_dir,) if custom else ())


def check_outputs(output_dir: Path, desired: dict[str, str]) -> int:
	if output_dir != DEFAULT_OUTPUT_ROOT:
		desired = owned_generated_files(desired, "ai-api")
	mismatches = compare_generated_tree(output_dir, desired)
	if mismatches:
		print("AI API docs are stale:")
		for mismatch in mismatches:
			print(f"- {mismatch}")
		return 1
	print("AI API docs are current.")
	return 0


def check_wiki_coverage(api_owners: list[ApiOwner], wiki_root: Path) -> int:
	if not wiki_root.exists():
		print(f"documentation root not found: {wiki_root}", file=sys.stderr)
		return 2

	doc_text_parts: list[str] = []
	for path in sorted(wiki_root.rglob("*.md")):
		if is_changelog_page(path) or is_reference_api_page(wiki_root, path):
			continue
		doc_text_parts.append(visible_markdown_text(path.read_text(encoding="utf-8")))
	doc_text = "\n".join(doc_text_parts)

	missing: list[ApiOwner] = []
	checked_count = 0
	for owner in api_owners:
		api_file = owner.script
		checked_count += 1
		if not markdown_mentions_identifier(doc_text, owner.name):
			missing.append(owner)

	if missing:
		print("Documentation coverage is missing public API owner entries:")
		for owner in missing:
			api_file = owner.script
			print(
				f"- {api_file.module} | {owner.kind}:{owner.name} "
				f"| {api_file.path}"
			)
		return 1

	print(f"Documentation coverage is complete: {checked_count} public API owners mentioned outside changelog.")
	return 0


def markdown_mentions_identifier(text: str, identifier: str) -> bool:
	"""判断文档是否提到完整标识符，避免把其他较长名称中的子串计作覆盖。"""
	if not identifier:
		return False
	return re.search(
		rf"(?<![A-Za-z0-9_]){re.escape(identifier)}(?![A-Za-z0-9_])",
		text,
	) is not None


def visible_markdown_text(text: str) -> str:
	"""仅返回渲染成正文或链接标签的 Markdown 文本。"""
	without_comments = HTML_COMMENT_PATTERN.sub("", text)
	visible_lines: list[str] = []
	fence_marker = ""
	for line in without_comments.splitlines():
		if fence_marker:
			stripped = line.lstrip()
			if stripped.startswith(fence_marker) and stripped.strip(fence_marker[0]).strip() == "":
				fence_marker = ""
			continue
		fence_match = FENCE_START_PATTERN.match(line)
		if fence_match is not None:
			fence_marker = fence_match.group(1)
			continue
		if fence_marker or REFERENCE_DEFINITION_PATTERN.match(line):
			continue
		visible_lines.append(line)
	visible_text = "\n".join(visible_lines)
	visible_text = strip_inline_link_targets(visible_text)
	visible_text = REFERENCE_LINK_PATTERN.sub(lambda match: match.group(1), visible_text)
	return re.sub(r"<[^>\n]+>", " ", visible_text)


def strip_inline_link_targets(text: str) -> str:
	result: list[str] = []
	index = 0
	while index < len(text):
		if text[index] == "!" and index + 1 < len(text) and text[index + 1] == "[":
			open_bracket = index + 1
		elif text[index] == "[":
			open_bracket = index
		else:
			result.append(text[index])
			index += 1
			continue
		close_bracket = _find_balanced_markdown_end(text, open_bracket, "[", "]")
		if close_bracket < 0 or close_bracket + 1 >= len(text) or text[close_bracket + 1] != "(":
			result.append(text[index])
			index += 1
			continue
		close_parenthesis = _find_balanced_markdown_end(text, close_bracket + 1, "(", ")")
		if close_parenthesis < 0:
			result.append(text[index])
			index += 1
			continue
		result.append(text[open_bracket + 1:close_bracket])
		index = close_parenthesis + 1
	return "".join(result)


def _find_balanced_markdown_end(text: str, start: int, opener: str, closer: str) -> int:
	depth = 0
	escaped = False
	for index in range(start, len(text)):
		character = text[index]
		if escaped:
			escaped = False
			continue
		if character == "\\":
			escaped = True
			continue
		if character == opener:
			depth += 1
		elif character == closer:
			depth -= 1
			if depth == 0:
				return index
	return -1


def validate_generated_output_root(
	root: Path,
	expected_root: Path,
	allow_unsafe: bool,
) -> list[str]:
	if not allow_unsafe and root != expected_root:
		return [
			f"AI API output root is not the standard generated directory: {root}. "
			f"Expected {expected_root}; pass --allow-unsafe-output-root only for an intentional temporary output root."
		]
	containment_root = root.parent if allow_unsafe else ROOT
	try:
		validate_controlled_path(root, containment_root)
	except ValueError as error:
		return [f"AI API output root is unsafe: {error}"]
	return []


def is_changelog_page(path: Path) -> bool:
	name = path.name.lower()
	return "changelog" in name or "更新日志" in name


def is_reference_api_page(wiki_root: Path, path: Path) -> bool:
	try:
		relative = path.relative_to(wiki_root).as_posix()
	except ValueError:
		return False
	return relative.startswith("reference/api/")


if __name__ == "__main__":
	raise SystemExit(main())
