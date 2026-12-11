#!/usr/bin/env python3
"""按 GF 公开 API 统计文档提及位置，可选纳入项目提供的用例。"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from generated_output_transaction import compare_generated_tree
from generated_output_transaction import lexical_absolute_path
from generated_output_transaction import owned_generated_files, replace_generated_trees
from generated_output_transaction import validate_controlled_path
from gdscript_api_parser import ApiClass
from gdscript_api_parser import ApiMember
from gdscript_api_parser import flatten_api_classes
from gdscript_api_parser import full_api_class_name
from gdscript_api_parser import top_level_class_name
from generate_api_reference import collect_api_classes
from generate_api_reference import module_label
from generate_api_reference import module_slug


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_OUTPUT_ROOT = lexical_absolute_path(ROOT / "ai_analysis/api_coverage")
DEFAULT_MAX_INPUT_FILES = 10_000
DEFAULT_MAX_INPUT_ENTRIES = 100_000
DEFAULT_MAX_TOTAL_BYTES = 64 * 1024 * 1024
DEFAULT_MAX_FILE_BYTES = 8 * 1024 * 1024
IDENTIFIER_PATTERN = re.compile(r"[A-Za-z_]\w*")
MEMBER_GROUPS = {
	"signals": "signals",
	"enums": "enums",
	"constants": "constants",
	"properties": "properties",
	"methods": "methods",
}


class CoverageInputError(RuntimeError):
	"""覆盖证据扫描不安全或未能完整采集输入。"""


@dataclass
class CoverageReadBudget:
	"""所有覆盖证据文件共用的计数器，分别限制目录项数、文件数和实际读取字节。"""
	max_files: int = DEFAULT_MAX_INPUT_FILES
	max_entries: int = DEFAULT_MAX_INPUT_ENTRIES
	max_total_bytes: int = DEFAULT_MAX_TOTAL_BYTES
	max_file_bytes: int = DEFAULT_MAX_FILE_BYTES
	files_read: int = 0
	entries_scanned: int = 0
	total_bytes: int = 0

	def observe_entry(self) -> None:
		if self.entries_scanned + 1 > self.max_entries:
			raise CoverageInputError(
				f"Coverage input exceeds directory-entry budget ({self.max_entries})"
			)
		self.entries_scanned += 1

	def consume(self, display_path: str, byte_count: int) -> None:
		if byte_count > self.max_file_bytes:
			raise CoverageInputError(
				f"Coverage input exceeds per-file byte budget ({self.max_file_bytes}): {display_path}"
			)
		if self.files_read + 1 > self.max_files:
			raise CoverageInputError(
				f"Coverage input exceeds file-count budget ({self.max_files})"
			)
		if self.total_bytes + byte_count > self.max_total_bytes:
			raise CoverageInputError(
				f"Coverage input exceeds total byte budget ({self.max_total_bytes})"
			)
		self.files_read += 1
		self.total_bytes += byte_count


def main(argv: list[str] | None = None) -> int:
	"""读取 API 目录及允许的示例来源，生成或核对公开 API 的文档提及矩阵。"""
	parser = argparse.ArgumentParser(description="Generate GF API coverage planning matrix.")
	parser.add_argument("--source", default="addons/gf", help="GDScript source root.")
	parser.add_argument("--docs", default="docs/zh", help="Guide documentation root.")
	parser.add_argument("--tests", default="tests/gf_core", help="GUT test root.")
	parser.add_argument(
		"--examples",
		action="append",
		default=[],
		help="Explicit external or project-owned example root. Optional; can be passed multiple times.",
	)
	parser.add_argument("--output", default="ai_analysis/api_coverage", help="Output directory.")
	parser.add_argument("--check", action="store_true", help="Fail if existing outputs are stale.")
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
	docs_root = (ROOT / args.docs).resolve()
	tests_root = (ROOT / args.tests).resolve()
	output_root = lexical_absolute_path(ROOT / args.output)
	example_roots = dedupe_roots([(ROOT / item).resolve() for item in args.examples])
	output_root_errors = validate_generated_output_root(output_root, args.allow_unsafe_output_root)
	if output_root_errors:
		for error in output_root_errors:
			print(error, file=sys.stderr)
		return 2

	if not source_root.exists():
		print(f"source root not found: {source_root}", file=sys.stderr)
		return 2
	if not docs_root.exists():
		print(f"docs root not found: {docs_root}", file=sys.stderr)
		return 2
	if not tests_root.exists():
		print(f"tests root not found: {tests_root}", file=sys.stderr)
		return 2

	try:
		api_classes = collect_api_classes(source_root)
		matrix = build_matrix(api_classes, docs_root, tests_root, example_roots)
	except (CoverageInputError, OSError, UnicodeError, ValueError) as error:
		print(f"API coverage generation failed: {error}", file=sys.stderr)
		return 2
	desired = render_outputs(matrix)

	if args.check:
		return check_outputs(output_root, desired)

	try:
		write_outputs(output_root, desired)
	except (ValueError, OSError) as error:
		print(f"Could not publish generated output: {error}", file=sys.stderr)
		return 2
	print_summary(matrix, output_root)
	return 0


def build_matrix(
	api_classes: list[ApiClass],
	docs_root: Path,
	tests_root: Path,
	example_roots: list[Path],
) -> dict[str, Any]:
	all_classes = flatten_api_classes(api_classes)
	budget = CoverageReadBudget()
	guide_docs = collect_text_files(
		docs_root,
		{ ".md" },
		exclude=lambda path: is_reference_api_path(docs_root, path) or is_changelog_page(path),
		budget=budget,
	)
	tests = collect_text_files(
		tests_root,
		{ ".gd", ".tscn", ".tres", ".res", ".json", ".md" },
		budget=budget,
	)
	examples = []
	existing_example_roots = dedupe_roots(example_roots)
	for index, root in enumerate(existing_example_roots):
		if not root.is_dir():
			raise CoverageInputError(f"Example input must be an existing directory: {display_root_label(root, index)}")
		examples.extend(collect_text_files(
			root,
			{ ".gd", ".tscn", ".tres", ".res", ".json", ".md" },
			exclude=lambda path, example_root=root: is_generated_example_path(example_root, path),
			budget=budget,
			display_prefix=display_root_label(root, index),
		))

	class_entries: list[dict[str, Any]] = []
	for api_class in sorted(all_classes, key=lambda item: full_api_class_name(item)):
		class_entries.append(build_class_entry(api_class, guide_docs, tests, examples))

	modules: dict[str, dict[str, Any]] = {}
	for entry in class_entries:
		module = entry["module"]
		stats = modules.setdefault(module, {
			"label": module_label(module),
			"class_count": 0,
			"member_count": 0,
			"guide_class_count": 0,
			"test_class_count": 0,
			"example_class_count": 0,
			"guide_member_count": 0,
			"test_member_count": 0,
			"example_member_count": 0,
		})
		stats["class_count"] += 1
		stats["member_count"] += entry["member_count"]
		stats["guide_class_count"] += 1 if entry["guide_docs"] else 0
		stats["test_class_count"] += 1 if entry["tests"] else 0
		stats["example_class_count"] += 1 if entry["examples"] else 0
		stats["guide_member_count"] += entry["guide_member_count"]
		stats["test_member_count"] += entry["test_member_count"]
		stats["example_member_count"] += entry["example_member_count"]

	member_count = sum(entry["member_count"] for entry in class_entries)
	return {
		"evidence_model": "identifier_occurrence",
		"input_complete": True,
		"input_entry_count": budget.entries_scanned,
		"input_file_count": budget.files_read,
		"input_bytes": budget.total_bytes,
		"source_root": "addons/gf",
		"guide_docs_root": relative_to_root(docs_root),
		"tests_root": relative_to_root(tests_root),
		"example_roots": [display_root_label(path, index) for index, path in enumerate(existing_example_roots)],
		"class_count": len(class_entries),
		"member_count": member_count,
		"guide_class_count": sum(1 for entry in class_entries if entry["guide_docs"]),
		"test_class_count": sum(1 for entry in class_entries if entry["tests"]),
		"example_class_count": sum(1 for entry in class_entries if entry["examples"]),
		"guide_member_count": sum(entry["guide_member_count"] for entry in class_entries),
		"test_member_count": sum(entry["test_member_count"] for entry in class_entries),
		"example_member_count": sum(entry["example_member_count"] for entry in class_entries),
		"modules": modules,
		"classes": class_entries,
	}


def build_class_entry(
	api_class: ApiClass,
	guide_docs: list[dict[str, str]],
	tests: list[dict[str, str]],
	examples: list[dict[str, str]],
) -> dict[str, Any]:
	class_terms = api_class_terms(api_class)
	guide_hits = find_class_hits(guide_docs, class_terms)
	test_hits = find_class_hits(tests, class_terms)
	example_hits = find_class_hits(examples, class_terms)
	members = []
	for member in api_class_members(api_class):
		member_entry = build_member_entry(api_class, member, guide_docs, tests, examples)
		members.append(member_entry)

	return {
		"name": full_api_class_name(api_class),
		"top_level": top_level_class_name(api_class),
		"module": api_class.module,
		"module_label": module_label(api_class.module),
		"path": api_class.path,
		"reference_page": f"docs/zh/reference/api/classes/{top_level_class_name(api_class)}.md",
		"guide_docs": guide_hits,
		"tests": test_hits,
		"examples": example_hits,
		"member_count": len(members),
		"guide_member_count": sum(1 for member in members if member["guide_docs"]),
		"test_member_count": sum(1 for member in members if member["tests"]),
		"example_member_count": sum(1 for member in members if member["examples"]),
		"members": members,
	}


def build_member_entry(
	api_class: ApiClass,
	member: ApiMember,
	guide_docs: list[dict[str, str]],
	tests: list[dict[str, str]],
	examples: list[dict[str, str]],
) -> dict[str, Any]:
	class_terms = api_class_terms(api_class)
	member_terms = [member.name, member.signature]
	return {
		"kind": member.kind,
		"name": member.name,
		"signature": member.signature,
		"guide_docs": find_member_hits(guide_docs, class_terms, member_terms),
		"tests": find_member_hits(tests, class_terms, member_terms),
		"examples": find_member_hits(examples, class_terms, member_terms),
	}


def api_class_terms(api_class: ApiClass) -> list[str]:
	terms = [full_api_class_name(api_class), top_level_class_name(api_class)]
	if api_class.name not in terms:
		terms.append(api_class.name)
	return dedupe_non_empty(terms)


def find_class_hits(files: list[dict[str, Any]], terms: list[str]) -> list[str]:
	hits: list[str] = []
	for item in files:
		if any(record_mentions_term(item, term) for term in terms):
			hits.append(item["path"])
	return hits


def find_member_hits(
	files: list[dict[str, Any]],
	class_terms: list[str],
	member_terms: list[str],
) -> list[str]:
	hits: list[str] = []
	for item in files:
		if not any(record_mentions_term(item, term) for term in class_terms):
			continue
		if any(record_mentions_term(item, term) for term in member_terms):
			hits.append(item["path"])
	return hits


def record_mentions_term(record: dict[str, Any], term: str) -> bool:
	if not term:
		return False
	if IDENTIFIER_PATTERN.fullmatch(term) is not None:
		return term in record["identifiers"]
	return term in record["text"]


def make_text_record(display_path: str, text: str) -> dict[str, Any]:
	return {
		"path": display_path,
		"text": text,
		"identifiers": frozenset(IDENTIFIER_PATTERN.findall(text)),
	}


def collect_text_files(
	root: Path,
	suffixes: set[str],
	exclude: Any | None = None,
	budget: CoverageReadBudget | None = None,
	display_prefix: str = "",
) -> list[dict[str, Any]]:
	result: list[dict[str, Any]] = []
	read_budget = budget if budget is not None else CoverageReadBudget()
	if not root.exists():
		return result
	for path in root.rglob("*"):
		read_budget.observe_entry()
		if path.is_symlink() or _path_is_junction(path):
			raise CoverageInputError(
				f"Coverage input must not contain links or junctions: {coverage_display_path(root, path, display_prefix)}"
			)
		if not path.is_file() or path.suffix.lower() not in suffixes:
			continue
		if exclude != None and exclude(path):
			continue
		display_path = coverage_display_path(root, path, display_prefix)
		try:
			with path.open("rb") as stream:
				payload = stream.read(read_budget.max_file_bytes + 1)
		except OSError as error:
			raise CoverageInputError(f"Cannot read coverage input {display_path}: {error}") from error
		read_budget.consume(display_path, len(payload))
		try:
			text = payload.decode("utf-8")
		except UnicodeDecodeError as error:
			raise CoverageInputError(f"Coverage input is not UTF-8: {display_path}") from error
		result.append(make_text_record(display_path, text))
	result.sort(key=lambda item: item["path"])
	return result


def coverage_display_path(root: Path, path: Path, display_prefix: str) -> str:
	relative = path.relative_to(root).as_posix()
	if display_prefix:
		return f"{display_prefix.rstrip('/')}/{relative}"
	return relative_to_root(path)


def display_root_label(path: Path, index: int) -> str:
	try:
		return path.resolve().relative_to(ROOT).as_posix()
	except ValueError:
		return f"examples/{index}"


def dedupe_roots(paths: list[Path]) -> list[Path]:
	result: list[Path] = []
	identities: set[str] = set()
	for path in paths:
		resolved = path.resolve()
		identity = os.path.normcase(str(resolved))
		if identity in identities:
			continue
		identities.add(identity)
		result.append(resolved)
	return result


def _path_is_junction(path: Path) -> bool:
	is_junction = getattr(path, "is_junction", None)
	return bool(callable(is_junction) and is_junction())


def is_generated_example_path(example_root: Path, path: Path) -> bool:
	try:
		relative_path = path.relative_to(example_root)
	except ValueError:
		return False
	parts = relative_path.parts
	if parts and parts[0] == "ai_analysis":
		return True
	if len(parts) >= 2 and parts[0] == "addons" and parts[1] == "gf":
		return True
	if any(part in { ".git", ".godot", ".import" } for part in parts):
		return True
	if path.suffix == ".import":
		return True
	return False


def render_outputs(matrix: dict[str, Any]) -> dict[str, str]:
	outputs = {
		"api_coverage.json": json.dumps(matrix, ensure_ascii=False, indent=2) + "\n",
		"index.md": render_index(matrix),
	}
	for module in sorted(matrix["modules"], key=module_sort_key):
		classes = [entry for entry in matrix["classes"] if entry["module"] == module]
		outputs[f"modules/{module_slug(module)}.md"] = render_module(module, matrix["modules"][module], classes)
	return outputs


def render_index(matrix: dict[str, Any]) -> str:
	lines = [
		"# GF API Coverage Matrix",
		"",
		"本报告用于核对公开 API 的指南、测试及显式指定的外部或项目自有示例中的引用。它是维护清单，不是正式用户文档。",
		"",
		"## Summary",
		"",
		"| Item | Count |",
		"|---|---:|",
		f"| Public classes | {matrix['class_count']} |",
		f"| Public members | {matrix['member_count']} |",
		f"| Classes mentioned in guide docs | {matrix['guide_class_count']} |",
		f"| Classes mentioned in tests | {matrix['test_class_count']} |",
		f"| Classes mentioned in examples | {matrix['example_class_count']} |",
		f"| Members mentioned in guide docs | {matrix['guide_member_count']} |",
		f"| Members mentioned in tests | {matrix['test_member_count']} |",
		f"| Members mentioned in examples | {matrix['example_member_count']} |",
		"",
		"## Reading The Matrix",
		"",
		"- API Reference 覆盖由 `tools/generate_api_reference.py --check` 负责，本报告不重复判定。",
		"- Guide docs 证据表示非 Reference 正文中出现了完整类标识符，或同一文件同时出现完整类与成员标识符。",
		"- Test / example 证据表示测试或示例文件中出现了对应完整标识符；这是排查入口，不等同于行为断言。",
		"- 输入预算与 UTF-8 解码采用失败关闭；`input_complete: true` 才表示本次扫描完整。",
		"- `--examples <path>` 仅用于显式指定的外部或项目自有目录；未指定时 examples 统计为 0，属于预期状态。GF 仓库不维护独立示例项目。",
		"",
		"## Modules",
		"",
		"| Module | Classes | Members | Guide Classes | Test Classes | Example Classes | Page |",
		"|---|---:|---:|---:|---:|---:|---|",
	]
	for module in sorted(matrix["modules"], key=module_sort_key):
		stats = matrix["modules"][module]
		page = f"modules/{module_slug(module)}.md"
		lines.append(
			f"| {stats['label']} | {stats['class_count']} | {stats['member_count']} "
			f"| {stats['guide_class_count']} | {stats['test_class_count']} "
			f"| {stats['example_class_count']} | [{page}]({page}) |"
		)

	missing_tests = [entry for entry in matrix["classes"] if not entry["tests"]]
	if missing_tests:
		lines.extend(["", "## Classes Without Test Mentions", ""])
		for entry in missing_tests[:80]:
			lines.append(f"- `{entry['name']}` | {entry['module']} | {entry['path']}")
		if len(missing_tests) > 80:
			lines.append(f"- ... {len(missing_tests) - 80} more")

	return "\n".join(lines) + "\n"


def render_module(module: str, stats: dict[str, Any], classes: list[dict[str, Any]]) -> str:
	lines = [
		f"# {stats['label']} API Coverage",
		"",
		"| Class | Members | Guide | Tests | Examples | Reference |",
		"|---|---:|---:|---:|---:|---|",
	]
	for entry in sorted(classes, key=lambda item: item["name"]):
		lines.append(
			f"| `{entry['name']}` | {entry['member_count']} "
			f"| {coverage_cell(len(entry['guide_docs']), entry['guide_member_count'], entry['member_count'])} "
			f"| {coverage_cell(len(entry['tests']), entry['test_member_count'], entry['member_count'])} "
			f"| {coverage_cell(len(entry['examples']), entry['example_member_count'], entry['member_count'])} "
			f"| `{entry['reference_page']}` |"
		)
	return "\n".join(lines) + "\n"


def coverage_cell(file_count: int, member_hits: int, member_count: int) -> str:
	if member_count == 0:
		return str(file_count)
	return f"{file_count} files / {member_hits} members"


def write_outputs(output_root: Path, desired: dict[str, str]) -> None:
	custom = output_root != DEFAULT_OUTPUT_ROOT
	if custom:
		desired = owned_generated_files(desired, "api-coverage")
	replace_generated_trees([(output_root, desired)], custom_roots=(output_root,) if custom else ())


def check_outputs(output_root: Path, desired: dict[str, str]) -> int:
	if output_root != DEFAULT_OUTPUT_ROOT:
		desired = owned_generated_files(desired, "api-coverage")
	mismatches = compare_generated_tree(output_root, desired)

	if not mismatches:
		print("API coverage matrix is current.")
		return 0
	print("API coverage matrix is stale:")
	for mismatch in mismatches:
		print(f"- {mismatch}")
	return 1


def print_summary(matrix: dict[str, Any], output_root: Path) -> None:
	print(
		"generated API coverage matrix: "
		f"{matrix['class_count']} classes, {matrix['member_count']} members"
	)
	print(
		"guide/test/example classes: "
		f"{matrix['guide_class_count']}/{matrix['test_class_count']}/{matrix['example_class_count']}"
	)
	print(f"output: {output_root}")


def api_class_members(api_class: ApiClass) -> list[ApiMember]:
	members: list[ApiMember] = []
	members.extend(api_class.signals)
	members.extend(api_class.enums)
	members.extend(api_class.constants)
	members.extend(api_class.properties)
	members.extend(api_class.methods)
	return members


def is_reference_api_path(docs_root: Path, path: Path) -> bool:
	return path.relative_to(docs_root).as_posix().startswith("reference/api/")


def is_changelog_page(path: Path) -> bool:
	return "changelog" in path.name.lower() or "更新日志" in path.name


def module_sort_key(module: str) -> tuple[int, str]:
	if module == "kernel":
		return (0, module)
	if module == "standard":
		return (1, module)
	return (2, module)


def dedupe_non_empty(values: list[str]) -> list[str]:
	result: list[str] = []
	for value in values:
		if value and value not in result:
			result.append(value)
	return result


def relative_to_root(path: Path) -> str:
	try:
		return path.resolve().relative_to(ROOT).as_posix()
	except ValueError:
		return f"external/{path.name}"


def validate_generated_output_root(root: Path, allow_unsafe: bool) -> list[str]:
	controlled_root = lexical_absolute_path(root)
	if not allow_unsafe and controlled_root != DEFAULT_OUTPUT_ROOT:
		return [
			"API coverage output root is not the standard generated directory: "
			f"{controlled_root}. Expected {DEFAULT_OUTPUT_ROOT}; pass "
			"--allow-unsafe-output-root only for an intentional temporary output root."
		]
	containment_root = controlled_root.parent if allow_unsafe else ROOT
	try:
		validate_controlled_path(controlled_root, containment_root)
	except ValueError as error:
		return [f"API coverage output root is unsafe: {error}"]
	return []


if __name__ == "__main__":
	raise SystemExit(main())
