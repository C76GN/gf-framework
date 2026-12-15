"""Resolve direct GF references once per script for package and module checks."""

from __future__ import annotations

import re
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from . import dependencies
from .dependencies import SourceToken
from .paths import read_bounded_text, resolve_project_path


GF_NAME = re.compile(r"(?:GF[A-Z][A-Za-z0-9_]*|Gf)")
_DYNAMIC = frozenset({"call", "callv", "call_deferred", "get", "set", "get_script"})
_LOOKUPS = frozenset({"get_node", "get_node_or_null"})
_LOADS = frozenset({"load", "preload", "load_threaded_request", "load_threaded_get"})
_RECEIVERS = _LOOKUPS | _LOADS


@dataclass(frozen=True)
class Reference:
	"""A known owner can still have an unresolved member or lookup."""

	line: int
	symbol: str
	uncertainty: str = ""

	@property
	def owner(self) -> str:
		return self.symbol.partition(".")[0]


def public_symbols(index: dict[str, Any]) -> dict[str, str]:
	"""Index only visible declarations that can be referenced through an owner."""
	names: dict[str, str] = {}
	for section in ("classes", "autoloads"):
		for owner, record in index.get(section, {}).items():
			if record.get("visibility") != "public":
				continue
			names[owner] = "owner"
			for member in record["members"]:
				if member.get("visibility") != "public":
					continue
				kind = member["kind"]
				if section == "classes" and kind not in ("enum", "const") and not member.get("static"):
					continue
				name = f"{owner}.{member['name']}"
				names[name] = kind
				if kind == "enum":
					for value in member["values"]:
						names[f"{name}.{value}"] = "enum_value"
	return names


def _punct(tokens: list[SourceToken], i: int, value: str) -> bool:
	return 0 <= i < len(tokens) and tokens[i].kind == "punctuation" and tokens[i].value == value


def _statements(text: str, tokens: list[SourceToken]) -> Iterator[tuple[int, list[SourceToken]]]:
	"""Keep physical line evidence while grouping bracketed and continued expressions."""
	lines = text.split("\n")
	start = depth = 0
	for i, token in enumerate(tokens):
		if i > start and not depth and token.line != tokens[i - 1].line:
			if not lines[tokens[i - 1].line - 1].rstrip().endswith("\\"):
				line = lines[tokens[start].line - 1]
				yield len(line) - len(line.lstrip(" \t")), tokens[start:i]
				start = i
		if token.kind == "punctuation":
			if token.value in ("(", "[", "{"):
				depth += 1
			elif token.value in (")", "]", "}"):
				depth = max(0, depth - 1)
			elif token.value == ";" and not depth:
				if i > start:
					line = lines[tokens[start].line - 1]
					yield len(line) - len(line.lstrip(" \t")), tokens[start:i]
				start = i + 1
	if start < len(tokens):
		line = lines[tokens[start].line - 1]
		yield len(line) - len(line.lstrip(" \t")), tokens[start:]


def _bindings(tokens: list[SourceToken]) -> tuple[set[int], set[str]]:
	"""Separate declaration sites from uses. Parameters bind only inside their block."""
	declarations: set[int] = set()
	parameters: set[str] = set()
	depth = 0
	for i, token in enumerate(tokens):
		if token.kind == "identifier":
			if i and tokens[i - 1].kind == "identifier" and tokens[i - 1].value in (
				"var", "const", "class", "class_name", "func", "for", "signal", "enum",
			):
				declarations.add(i)
				if tokens[i - 1].value == "for":
					parameters.add(token.value)
			elif depth == 1 and (_punct(tokens, i - 1, "(") or _punct(tokens, i - 1, ",")):
				declarations.add(i)
				parameters.add(token.value)
		elif token.kind == "punctuation":
			if depth:
				if token.value in ("(", "[", "{"):
					depth += 1
				elif token.value in (")", "]", "}"):
					depth -= 1
			elif token.value == "(" and any(t.kind == "identifier" and t.value in ("func", "signal") for t in tokens[max(0, i - 2):i]):
				depth = 1
	return declarations, parameters


def _groups(tokens: list[SourceToken]) -> dict[int, int]:
	"""Only grouping parentheses preserve a receiver. A function result does not."""
	stack: list[int] = []
	groups: dict[int, int] = {}
	for i, token in enumerate(tokens):
		if _punct(tokens, i, "("):
			stack.append(i)
		elif _punct(tokens, i, ")") and stack:
			left = stack.pop()
			if left and tokens[left - 1].kind == "identifier" and tokens[left - 1].value not in (
				"return", "if", "elif", "while", "in", "not", "and", "or", "await",
			):
				continue
			groups[left] = i
	return groups


def _autoload_names(project: Path, source: str | None, index: dict[str, Any]) -> set[str]:
	if source is None:
		try:
			source = read_bounded_text(resolve_project_path(project, "project.godot"), 16 * 1024 * 1024)
		except (OSError, ValueError):
			return set()
	match = re.search(r"(?ms)^\[autoload\]\s*$(.*?)(?=^\[|\Z)", source)
	if not match:
		return set()
	return {
		name for name, record in index.get("autoloads", {}).items()
		if re.search(rf'(?m)^{re.escape(name)}\s*=\s*"\*res://{re.escape(record["path"])}"\s*$', match[1])
	}


class Resolver:
	"""Immutable catalog for a scan. Lexical bindings live for one input file."""

	def __init__(self, project: Path, source: str | None, index: dict[str, Any]) -> None:
		self.names = public_symbols(index)
		self.autoloads = index.get("autoloads", {})
		self.configured = _autoload_names(project, source, index)
		self.paths = {
			"res://" + record["path"]: name for section in ("classes", "autoloads")
			for name, record in index.get(section, {}).items()
		}

	def references(self, text: str) -> Iterator[Reference]:
		# A binding is a GF owner, "" for a local name, or None after a conditional change.
		scopes: list[tuple[int, dict[str, str | None]]] = [(-1, {})]
		pending: set[str] = set()
		for indent, tokens in _statements(text, dependencies.lex_gdscript(text)):
			while scopes[-1][0] > indent:
				scopes.pop()
			if scopes[-1][0] < indent:
				scopes.append((indent, dict.fromkeys(pending, "")))
			declarations, pending = _bindings(tokens)
			groups = _groups(tokens)
			assignment = next((n for n in range(len(tokens)) if _punct(tokens, n, "=")), -1)
			reassignment = not declarations and assignment == 1 and tokens[0].kind == "identifier" and not _punct(tokens, 2, "=")
			alias: str | None = ""
			for i, token in enumerate(tokens):
				if token.kind == "string":
					if token.value in self.names or GF_NAME.fullmatch(token.value):
						yield Reference(token.line, token.value, "string_literal")
					continue
				if i in declarations or (i == 0 and reassignment):
					continue
				if token.kind != "identifier" and not _punct(tokens, i, "$"):
					continue
				name = token.value
				target = self._lookup(tokens, i)
				if target is None:
					if _punct(tokens, i - 1, "."):
						continue
					owner = next((scope[name] for _, scope in reversed(scopes) if name in scope), name)
					if owner is None:
						yield Reference(token.line, name, "ambiguous_alias")
						if assignment >= 0 and i == assignment + 1:
							alias = None
						continue
					if not owner:
						continue
					if owner not in self.names:
						if GF_NAME.fullmatch(owner):
							yield Reference(token.line, owner, "unindexed_identifier")
						continue
					end = i + 1
				else:
					owner, end, reason = target
					if reason:
						yield Reference(token.line, owner, reason)
						continue
				start = i
				if target and i >= 2 and _punct(tokens, i - 1, ".") and tokens[i - 2].value in ("self", "ResourceLoader"):
					start -= 2
				while groups.get(start - 1) == end:
					start -= 1
					end += 1
				if assignment >= 0 and start == assignment + 1 and end == len(tokens):
					alias = owner
				yield self._member(tokens, token.line, owner, end)

			for i in declarations:
				name = tokens[i].value
				if name not in pending:
					scopes[-1][1][name] = alias if i < assignment else ""
			if reassignment:
				name = tokens[0].value
				for _, scope in reversed(scopes):
					if name in scope:
						# The block may never run. Keep its assignment local and merge at the enclosing scope.
						if scope is not scopes[-1][1] and scope[name] != alias:
							scope[name] = None
						scopes[-1][1][name] = alias
						break

	def _lookup(self, tokens: list[SourceToken], i: int) -> tuple[str, int, str] | None:
		"""Return the resolved receiver, first token after it and any uncertainty."""
		shorthand = _punct(tokens, i, "$")
		method = tokens[i].value
		if not shorthand and (method not in _RECEIVERS or not _punct(tokens, i + 1, "(")):
			return None
		start = i + (1 if shorthand else 2)
		node_path = (
			method in _LOOKUPS and start < len(tokens) and tokens[start].kind == "identifier"
			and tokens[start].value == "NodePath" and _punct(tokens, start + 1, "(")
		)
		if node_path:
			start += 2
		if _punct(tokens, start, "^") or (start + 1 < len(tokens) and tokens[start + 1].raw):
			start += 1
		if start >= len(tokens) or tokens[start].kind != "string":
			return None
		path = tokens[start].value
		end = start + 1
		if node_path and _punct(tokens, end, ")"):
			end += 1
		if not shorthand:
			if not _punct(tokens, end, ")"):
				if path.startswith("res://addons/gf/") or any(path.startswith("/root/" + name) for name in self.autoloads):
					return method, end, "dynamic_path"
				return None
			end += 1
		if method in _LOADS:
			if not path.startswith("res://addons/gf/") or not dependencies.gdscript_string_reference_kind(tokens, start):
				return None
			if path in self.paths:
				return self.paths[path], end, ""
			return method, end, "unresolved_framework_path"
		if path.startswith("/root/"):
			owner = path[6:].partition("/")[0]
			if owner in self.autoloads:
				if owner in self.configured and path == "/root/" + owner:
					return owner, end, ""
				return owner, end, "autoload_path"
		return None

	def _member(self, tokens: list[SourceToken], line: int, owner: str, pos: int) -> Reference:
		if _punct(tokens, pos, "["):
			return Reference(line, owner, "dynamic_member")
		if not _punct(tokens, pos, "."):
			return Reference(line, owner)
		if pos + 1 >= len(tokens) or tokens[pos + 1].kind != "identifier":
			return Reference(line, owner, "incomplete_member")
		member = tokens[pos + 1].value
		if member == "new" and owner not in self.autoloads:
			return Reference(line, owner)
		name = f"{owner}.{member}"
		if member in _DYNAMIC:
			return Reference(line, name, "dynamic_member")
		if self.names.get(name) == "enum" and _punct(tokens, pos + 2, ".") and pos + 3 < len(tokens):
			name += "." + tokens[pos + 3].value
		if name not in self.names:
			return Reference(line, name, "unknown_member")
		if self.names[name] == "func" and not _punct(tokens, pos + 2, "("):
			return Reference(line, name, "indirect_callable")
		return Reference(line, name)
