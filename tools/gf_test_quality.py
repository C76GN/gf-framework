#!/usr/bin/env python3
"""Block inert test bodies and literal success assertions in repository tests."""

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
from collections.abc import Mapping
from pathlib import Path
from typing import NamedTuple

from gf_validation_test_inventory import collect_test_inventory, python_test_declarations, scan_gdscript_declarations


ROOT = Path(__file__).resolve().parents[1]
_ASSERT_CALL = re.compile(r"(?<![\w.])(?:self\.)?assert_(true|false)\s*\(")
_SPACE = re.compile(r"\s*")


def _literal_success(code: str, call: re.Match[str]) -> bool:
	"""Accept only a complete boolean literal, with any number of balanced groups."""
	pos = _SPACE.match(code, call.end()).end()
	groups = 0
	while code.startswith("(", pos):
		groups += 1
		pos = _SPACE.match(code, pos + 1).end()
	literal = call.group(1)
	if not code.startswith(literal, pos):
		return False
	pos = _SPACE.match(code, pos + len(literal)).end()
	for _ in range(groups):
		if not code.startswith(")", pos):
			return False
		pos = _SPACE.match(code, pos + 1).end()
	return code.startswith((",", ")"), pos)


class Finding(NamedTuple):
	"""A location is for diagnostics only. Moving a line within a function keeps its identity."""

	function: str
	rule: str
	line: int


def _pass_only(lines: list[str], start: int, end: int) -> bool:
	"""Inspect the suite after the parameter list, including a same-line body."""
	header = lines[start].expandtabs()
	indent = len(header) - len(header.lstrip())
	depth = 0
	opened = False
	seen_pass = False
	in_body = False
	for index in range(start, end):
		line = lines[index].expandtabs()
		if not in_body:
			# Defaults can contain constructors, type hints and dictionary colons.
			for pos, char in enumerate(line):
				if char == "(":
					opened = True
					depth += 1
				elif char == ")":
					depth -= 1
				elif char == ":" and opened and depth == 0:
					in_body = True
					line = line[pos + 1:]
					break
			if not in_body:
				continue
		elif line.strip() and len(line) - len(line.lstrip()) <= indent:
			break
		for statement in line.split(";"):
			token = statement.strip()
			if token == "pass":
				seen_pass = True
			elif token:
				return False
	return seen_pass


def gdscript_findings(source: str, path: str) -> list[Finding]:
	"""Use statically visible suites. The post-run hook checks real GUT collections."""
	scan = scan_gdscript_declarations(source, path)
	lines = scan.code.split("\n")
	result = []
	function = "<script>"
	starts = list(scan.methods)
	matches = (call for call in _ASSERT_CALL.finditer(scan.code) if _literal_success(scan.code, call))
	match = next(matches, None)
	offset = 0
	for number, text in enumerate(lines, 1):
		function = scan.methods.get(number, function)
		offset += len(text) + 1
		while match is not None and match.start() < offset:
			for owner in scan.owners.get(function, [function]):
				result.append(Finding(owner, "literal-success", number))
			match = next(matches, None)
	for number, following in zip(starts, starts[1:] + [len(lines) + 1]):
		name = scan.methods[number]
		if name in scan.owners and _pass_only(lines, number - 1, following - 1):
			for owner in scan.owners[name]:
				result.append(Finding(owner, "empty-test", number))
	return result


class _Assertions(ast.NodeVisitor):
	def __init__(self, tree: ast.AST) -> None:
		self.tests = python_test_declarations(tree)
		self.scope: list[str] = []
		self.findings: list[Finding] = []

	def visit_Module(self, node: ast.Module) -> None:
		# A second class binding hides even methods with a different name.
		suites = {name.split(".", 1)[0] for name in self.tests.values() if "." in name}
		seen: set[str] = set()
		for statement in node.body:
			if isinstance(statement, ast.ClassDef):
				if statement.name in seen and statement.name in suites:
					self.findings.append(Finding(statement.name, "shadowed-test-class", statement.lineno))
				seen.add(statement.name)
			self.visit(statement)

	def _in_scope(self, node: ast.ClassDef | ast.FunctionDef | ast.AsyncFunctionDef) -> None:
		self.scope.append(node.name)
		self.generic_visit(node)
		self.scope.pop()

	visit_ClassDef = _in_scope

	def visit_FunctionDef(self, node: ast.FunctionDef | ast.AsyncFunctionDef) -> None:
		body = node.body[int(ast.get_docstring(node) is not None):]
		if node in self.tests and all(isinstance(statement, ast.Pass) for statement in body):
			self.findings.append(Finding(self.tests[node], "empty-test", node.lineno))
		self._in_scope(node)

	visit_AsyncFunctionDef = visit_FunctionDef

	def visit_Assert(self, node: ast.Assert) -> None:
		if isinstance(node.test, ast.Constant) and node.test.value is True:
			self.findings.append(Finding(".".join(self.scope), "literal-success", node.lineno))

	def visit_Call(self, node: ast.Call) -> None:
		func = node.func
		if (isinstance(func, ast.Attribute) and isinstance(func.value, ast.Name)
				and func.value.id == "self" and func.attr in ("assertTrue", "assertFalse")):
			expr = node.args[0] if node.args else next(
				(key.value for key in node.keywords if key.arg == "expr"), None
			)
			if isinstance(expr, ast.Constant) and expr.value is (func.attr == "assertTrue"):
				self.findings.append(Finding(".".join(self.scope), "literal-success", node.lineno))
		self.generic_visit(node)


def findings(source: str, path: str) -> list[Finding]:
	"""Use the repository GDScript lexer and the Python parser, never import tests."""
	if path.endswith(".gd"):
		return gdscript_findings(source, path)
	tree = ast.parse(source, path)
	visitor = _Assertions(tree)
	visitor.visit(tree)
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


def comparison_ref(environment: Mapping[str, str]) -> str | None:
	"""Only PRs can inherit debt. Delivery jobs inspect the entire checkout."""
	if environment.get("GITHUB_EVENT_NAME") == "pull_request":
		event = json.loads(Path(environment["GITHUB_EVENT_PATH"]).read_text(encoding="utf-8"))
		sha = event["pull_request"]["base"]["sha"]
		if not re.fullmatch(r"[0-9a-f]{40}", sha):
			raise ValueError("Missing pull request base SHA")
		return sha
	return None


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
		if not Path(path).name.startswith("test" if path.endswith(".py") else "test_"):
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
	base = None if args.all else (args.base or comparison_ref(os.environ))
	if base and base.startswith("-"):
		parser.error("Expected a Git revision")
	return audit(ROOT, base)


if __name__ == "__main__":
	sys.exit(main())
