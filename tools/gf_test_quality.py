#!/usr/bin/env python3
"""Block new inert test bodies and literal success assertions in repository tests."""

from __future__ import annotations

import argparse
import ast
import hashlib
import json
import os
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path
from typing import NamedTuple

from gf_validation_test_inventory import collect_test_inventory, mask_gdscript_non_code


ROOT = Path(__file__).resolve().parents[1]
_GD_SITE = re.compile(
	r"(?m)^[ \t]*(?:static[ \t]+)?func[ \t]+(?P<name>\w+)[ \t]*\("
	r"|(?<![\w.])(?:self\.)?(?P<call>assert_true\s*\(\s*true|assert_false\s*\(\s*false)\s*(?=[,)])"
)
_EMPTY_GD_TEST = re.compile(
	r"(?m)^func[ \t]+(?P<name>test_\w+)\([^:\n]*\)[ \t]*(?:->[ \t]*void[ \t]*)?:"
	r"[ \t]*\n(?:[ \t]*\n)*[ \t]+pass[ \t]*(?:\n(?:[ \t]*\n)*(?=\S|\Z)|\Z)"
)


class Finding(NamedTuple):
	"""A location is for diagnostics only. Moving a line within a function keeps its identity."""

	function: str
	rule: str
	line: int


def gdscript_findings(source: str, path: str) -> list[Finding]:
	"""Ignore comments and literals, including multi-line embedded test programs."""
	code = mask_gdscript_non_code(source, path)
	function = "<script>"
	result = []
	for match in _GD_SITE.finditer(code):
		if match["name"]:
			function = match["name"]
		else:
			result.append(Finding(function, "literal-success", code.count("\n", 0, match.start()) + 1))
	for match in _EMPTY_GD_TEST.finditer(code):
		result.append(Finding(match["name"], "empty-test", code.count("\n", 0, match.start()) + 1))
	return result


class _Assertions(ast.NodeVisitor):
	def __init__(self) -> None:
		self.scope: list[str] = []
		self.findings: list[Finding] = []

	def _in_scope(self, node: ast.ClassDef | ast.FunctionDef | ast.AsyncFunctionDef) -> None:
		self.scope.append(node.name)
		self.generic_visit(node)
		self.scope.pop()

	visit_ClassDef = _in_scope

	def visit_FunctionDef(self, node: ast.FunctionDef | ast.AsyncFunctionDef) -> None:
		body = node.body[int(ast.get_docstring(node) is not None):]
		if node.name.startswith("test_") and all(isinstance(statement, ast.Pass) for statement in body):
			self.findings.append(Finding(".".join([*self.scope, node.name]), "empty-test", node.lineno))
		self._in_scope(node)

	visit_AsyncFunctionDef = visit_FunctionDef

	def visit_Assert(self, node: ast.Assert) -> None:
		if isinstance(node.test, ast.Constant) and node.test.value is True:
			self.findings.append(Finding(".".join(self.scope), "literal-success", node.lineno))

	def visit_Call(self, node: ast.Call) -> None:
		func = node.func
		if (isinstance(func, ast.Attribute) and isinstance(func.value, ast.Name)
				and func.value.id == "self" and func.attr in ("assertTrue", "assertFalse")
				and node.args and isinstance(node.args[0], ast.Constant)
				and node.args[0].value is (func.attr == "assertTrue")):
			self.findings.append(Finding(".".join(self.scope), "literal-success", node.lineno))
		self.generic_visit(node)


def findings(source: str, path: str) -> list[Finding]:
	"""Use the repository GDScript lexer and the Python parser, never import tests."""
	if path.endswith(".gd"):
		return gdscript_findings(source, path)
	visitor = _Assertions()
	visitor.visit(ast.parse(source, path))
	return visitor.findings


def new_findings(current: list[Finding], previous: list[Finding]) -> list[Finding]:
	"""One old occurrence can only explain one equivalent finding in the same function."""
	debt = Counter(item[:2] for item in previous)
	added = []
	for item in current:
		if debt[item[:2]]:
			debt[item[:2]] -= 1
		else:
			added.append(item)
	return added


def comparison_ref() -> str:
	"""CI checks the complete pull request. Local runs check edits against HEAD."""
	if os.environ.get("GITHUB_EVENT_NAME") == "pull_request":
		event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
		sha = event["pull_request"]["base"]["sha"]
		if not re.fullmatch(r"[0-9a-f]{40}", sha):
			raise ValueError("Missing pull request base SHA")
		return sha
	return "HEAD"


def audit(root: Path, base: str | None) -> int:
	"""Check real declarations including duplicate IDs, then reject new high-confidence findings."""
	inventory = collect_test_inventory(root)
	paths = set()
	if base is not None:
		tree = subprocess.check_output(["git", "ls-tree", "-rz", "--name-only", base, "--", "tests/gf_core"], cwd=root)
		paths = set(tree.decode("utf-8").split("\0"))
	failed = False
	for record in inventory["files"]:
		path = record["path"]
		if not Path(path).name.startswith("test_"):
			continue
		data = (root / path).read_bytes()
		if hashlib.sha256(data).hexdigest() != record["content_sha256"]:
			raise RuntimeError(f"Test changed during inspection: {path}")
		current = findings(data.decode("utf-8"), path)
		if not current:
			continue
		previous = []
		if path in paths:
			old = subprocess.check_output(["git", "show", f"{base}:{path}"], cwd=root)
			previous = findings(old.decode("utf-8"), path)
		for item in new_findings(current, previous):
			print(f"{path}:{item.line}: {item.function}: {item.rule}. Check an observable outcome or report a skip.")
			failed = True
	return int(failed)


def main() -> int:
	parser = argparse.ArgumentParser(description=__doc__)
	group = parser.add_mutually_exclusive_group()
	group.add_argument("--base", help="Compare against an explicit Git commit, for example origin/develop.")
	group.add_argument("--all", action="store_true", help="Include inherited debt and run without Git.")
	args = parser.parse_args()
	base = None if args.all else (args.base or comparison_ref())
	if base and base.startswith("-"):
		parser.error("Expected a Git revision")
	return audit(ROOT, base)


if __name__ == "__main__":
	sys.exit(main())
