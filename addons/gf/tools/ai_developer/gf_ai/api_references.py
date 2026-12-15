"""Resolve direct GF references once per script for package and module checks."""

from __future__ import annotations

import posixpath
import re
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from . import dependencies
from .dependencies import SourceToken
from .paths import is_reserved_framework_resource_path, read_bounded_text, resolve_project_path, resource_path_identity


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


def _members(record: dict[str, Any], classes: dict[str, Any]) -> Iterator[dict[str, Any]]:
	"""Resolve the closest declaration before checking visibility or static access."""
	seen: set[str] = set()
	parents: set[str] = set()
	while record:
		for member in record["members"]:
			if member["name"] not in seen:
				seen.add(member["name"])
				yield member
		parent = record.get("extends")
		if not isinstance(parent, str) or parent in parents:
			break
		parents.add(parent)
		record = classes.get(parent, {})


def public_symbols(index: dict[str, Any]) -> dict[str, str]:
	"""Index only visible declarations that can be referenced through an owner."""
	names: dict[str, str] = {}
	for section in ("classes", "autoloads"):
		for owner, record in index.get(section, {}).items():
			if record.get("visibility") != "public":
				continue
			names[owner] = "owner"
			for member in _members(record, index.get("classes", {})):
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


def _logical_lines(text: str, tokens: list[SourceToken]) -> Iterator[tuple[int, list[SourceToken]]]:
	"""Keep an entire suite header and its inline body together, including semicolons."""
	lines = text.split("\n")
	start = depth = 0
	for i, token in enumerate(tokens):
		if i and not depth and token.line != tokens[i - 1].line:
			if not lines[tokens[i - 1].line - 1].rstrip().endswith("\\"):
				line = lines[tokens[start].line - 1]
				yield len(line) - len(line.lstrip(" \t")), tokens[start:i]
				start = i
		if token.kind == "punctuation":
			if token.value in ("(", "[", "{"):
				depth += 1
			elif token.value in (")", "]", "}"):
				depth = max(0, depth - 1)
	if start < len(tokens):
		line = lines[tokens[start].line - 1]
		yield len(line) - len(line.lstrip(" \t")), tokens[start:]


def _statements(text: str) -> Iterator[tuple[int, list[SourceToken], bool]]:
	"""Give inline suites a child scope and match arms their own pattern bindings."""
	blocks: list[tuple[int, bool]] = []
	for indent, line in _logical_lines(text, dependencies.lex_gdscript(text)):
		while blocks and blocks[-1][0] >= indent:
			blocks.pop()
		pattern = bool(blocks and blocks[-1][1])
		first = line[0].value if line[0].kind == "identifier" else ""
		header = pattern or first in ("if", "elif", "else", "while", "for", "match", "class")
		start = 0
		level = 2 * indent
		for n in _level(line, 0):
			if line[n].kind == "identifier" and line[n].value == "func":
				header = True
			if header and _punct(line, n, ":"):
				blocks.append((indent, first == "match" and not pattern))
				yield level, line[start:n + 1], pattern
				level += 1
				start = n + 1
				header = False
			elif _punct(line, n, ";"):
				if n > start:
					yield level, line[start:n], False
				start = n + 1
		if start < len(line):
			yield level, line[start:], False


def _level(tokens: list[SourceToken], start: int) -> Iterator[int]:
	"""Yield positions on one nesting level through the end of a parameter list or expression."""
	depth = 0
	for i in range(start, len(tokens)):
		token = tokens[i]
		if token.kind == "punctuation":
			if token.value in (")", "]", "}"):
				if not depth:
					return
				depth -= 1
			elif token.value in ("(", "[", "{"):
				depth += 1
		if not depth:
			yield i


def _bindings(tokens: list[SourceToken], groups: dict[int, int], pattern: bool) -> tuple[set[int], set[str], set[int]]:
	"""Keep parameter bindings out of type annotations, defaults and enclosing expressions."""
	declarations: set[int] = set()
	pending: set[str] = set()
	shadowed: set[int] = set()
	for i, token in enumerate(tokens):
		if token.kind != "identifier":
			continue
		if i and tokens[i - 1].kind == "identifier" and tokens[i - 1].value in (
			"var", "const", "class", "class_name", "func", "for", "signal", "enum",
		):
			declarations.add(i)
			if tokens[i - 1].value == "for" or (pattern and tokens[i - 1].value == "var"):
				pending.add(token.value)
		if pattern and token.value == "when":
			shadowed.update(n for n in range(i + 1, len(tokens)) if tokens[n].value in pending)
			break
		if token.value not in ("func", "signal"):
			continue
		left = i + 1 if _punct(tokens, i + 1, "(") else i + 2
		if left not in groups:
			continue
		params = {
			n for n in _level(tokens, left + 1)
			if tokens[n].kind == "identifier" and (n == left + 1 or _punct(tokens, n - 1, ","))
		}
		shadowed.update(params)
		if token.value == "signal":
			continue
		names = {tokens[n].value for n in params}
		colon = next((n for n in _level(tokens, groups[left] + 1) if _punct(tokens, n, ":")), None)
		if colon is None:
			continue
		if colon + 1 == len(tokens):
			pending.update(names)
			continue
		end = colon + 1
		for n in _level(tokens, colon + 1):
			if _punct(tokens, n, ","):
				break
			end = n + 1
		shadowed.update(n for n in range(colon + 1, end) if tokens[n].value in names)
	return declarations, pending, shadowed


def _parentheses(tokens: list[SourceToken]) -> dict[int, int]:
	"""Match calls and groups once, including nested optional arguments."""
	stack: list[int] = []
	groups: dict[int, int] = {}
	for i, token in enumerate(tokens):
		if _punct(tokens, i, "("):
			stack.append(i)
		elif _punct(tokens, i, ")") and stack:
			groups[stack.pop()] = i
	return groups


def _grouping(tokens: list[SourceToken], left: int) -> bool:
	return left == 0 or tokens[left - 1].kind != "identifier" or tokens[left - 1].value in (
		"return", "if", "elif", "while", "in", "not", "and", "or", "await",
	)


def _receiver(tokens: list[SourceToken], groups: dict[int, int], start: int, end: int) -> tuple[int, int]:
	"""Include grouping parentheses but never absorb a function call."""
	while groups.get(start - 1) == end and _grouping(tokens, start - 1):
		start -= 1
		end += 1
	return start, end


def _resource_path(source: str, literal: str) -> str:
	"""Normalize a script literal relative to its declaring file, without opening arbitrary paths."""
	path = literal.replace("\\", "/")
	if path.startswith("res://"):
		path = path[6:]
	elif "://" in path or path.startswith("/"):
		return ""
	else:
		path = posixpath.join(posixpath.dirname(source.removeprefix("res://")), path)
	normalized = posixpath.normpath(path)
	if normalized == ".." or normalized.startswith(("../", "/")):
		return ""
	return "res://" + normalized


def _installed_uid(project: Path, path: str) -> str:
	"""Accept a script UID only with its regular, project-local owner and sidecar."""
	try:
		script = resolve_project_path(project, path, must_exist=True)
		if not script.is_file():
			return ""
		sidecar = resolve_project_path(project, path + ".uid", must_exist=True)
		uid = read_bounded_text(sidecar, 128).strip()
		return uid if re.fullmatch(r"uid://[a-z0-9]+", uid) else ""
	except (OSError, ValueError):
		return ""


def _autoload_names(project: Path, source: str | None, index: dict[str, Any]) -> set[str]:
	if source is None:
		try:
			source = read_bounded_text(resolve_project_path(project, "project.godot"), 16 * 1024 * 1024)
		except (OSError, ValueError):
			return set()
	match = re.search(r"(?ms)^\[autoload\]\s*$(.*?)(?=^\[|\Z)", source)
	if not match:
		return set()
	configured: set[str] = set()
	for name, record in index.get("autoloads", {}).items():
		bindings = re.findall(rf'(?m)^{re.escape(name)}[ \t]*=[ \t]*"\*([^"\r\n]+)"[ \t]*\r?$', match[1])
		if len(bindings) != 1:
			continue
		target = bindings[0]
		path = record["path"]
		if target == "res://" + path:
			configured.add(name)
		elif target.startswith("uid://") and target == _installed_uid(project, path):
			configured.add(name)
	return configured


class Resolver:
	"""Cache catalog and UID lookups per scan. Lexical bindings live for one input file."""

	def __init__(self, project: Path, source: str | None, index: dict[str, Any]) -> None:
		self.project = project
		self.names = public_symbols(index)
		self.autoloads = index.get("autoloads", {})
		self.configured = _autoload_names(project, source, index)
		self.paths = {
			"res://" + record["path"]: name for section in ("classes", "autoloads")
			for name, record in index.get(section, {}).items()
		}
		self.owners = {resource_path_identity(path): owner for path, owner in self.paths.items()}
		self._uids: dict[str, str] | None = None

	def _uid_owner(self, uid: str) -> str:
		"""Index installed scripts lazily once per scan. Duplicate UIDs remain unresolved."""
		if self._uids is None:
			self._uids = {}
			for path, owner in self.paths.items():
				key = _installed_uid(self.project, path.removeprefix("res://"))
				if key:
					self._uids[key] = owner if key not in self._uids else ""
		return self._uids.get(uid, "")

	def references(self, text: str, source_path: str) -> Iterator[Reference]:
		# A binding is a GF owner, "" for a local name, or None after a conditional change.
		scopes: list[tuple[int, dict[str, str | None]]] = [(-1, {})]
		pending: set[str] = set()
		for indent, tokens, pattern in _statements(text):
			while scopes[-1][0] > indent:
				scopes.pop()
			if scopes[-1][0] < indent:
				scopes.append((indent, dict.fromkeys(pending, "")))
			groups = _parentheses(tokens)
			declarations, pending, shadowed = _bindings(tokens, groups, pattern)
			assignment = next((n for n in range(len(tokens)) if _punct(tokens, n, "=")), -1)
			reassignment = not declarations and assignment == 1 and tokens[0].kind == "identifier" and not _punct(tokens, 2, "=")
			alias: str | None = ""
			for i, token in enumerate(tokens):
				if token.kind == "string":
					if token.value in self.names or GF_NAME.fullmatch(token.value):
						yield Reference(token.line, token.value, "string_literal")
					continue
				if i in declarations or i in shadowed or (i == 0 and reassignment):
					continue
				if token.kind != "identifier" and not _punct(tokens, i, "$"):
					continue
				name = token.value
				qualified = _punct(tokens, i - 1, ".")
				if qualified and name not in _LOOKUPS:
					continue
				owner = next((scope[name] for _, scope in reversed(scopes) if name in scope), name)
				if owner is None:
					yield Reference(token.line, name, "ambiguous_alias")
					if assignment >= 0 and i == assignment + 1:
						alias = None
					continue
				if not owner:
					continue
				start, end = i, i + 1
				loader = owner == "ResourceLoader"
				if loader:
					start, end = _receiver(tokens, groups, start, end)
				method = end + 1 if loader and _punct(tokens, end, ".") else i
				target = None
				if method < len(tokens) and (loader or owner == name):
					target = self._lookup(tokens, method, groups, source_path, loader)
				if target is None:
					if qualified:
						continue
					if owner not in self.names and not loader:
						if GF_NAME.fullmatch(owner):
							yield Reference(token.line, owner, "unindexed_identifier")
						continue
				else:
					owner, end, reason = target
					if reason:
						yield Reference(token.line, owner, reason)
						continue
					if qualified and i >= 2 and tokens[i - 2].value == "self":
						start -= 2
				start, end = _receiver(tokens, groups, start, end)
				if assignment >= 0 and start == assignment + 1 and end == len(tokens):
					alias = owner
				if owner != "ResourceLoader":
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

	def _lookup(
		self, tokens: list[SourceToken], i: int, groups: dict[int, int], source_path: str, loader: bool,
	) -> tuple[str, int, str] | None:
		"""Return the resolved receiver, first token after it and any uncertainty."""
		shorthand = _punct(tokens, i, "$")
		method = tokens[i].value
		if loader and method not in ("load", "load_threaded_request", "load_threaded_get"):
			return None
		if not loader and method in ("load_threaded_request", "load_threaded_get"):
			return None
		inheritance = method == "extends"
		if not (shorthand or inheritance) and (method not in _RECEIVERS or not _punct(tokens, i + 1, "(")):
			return None
		start = i + (1 if shorthand or inheritance else 2)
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
		resource = method in _LOADS or inheritance
		uid = resource and path.startswith("uid://")
		resolved = _resource_path(source_path, path) if resource and not uid else ""
		end = start + 1
		if node_path and _punct(tokens, end, ")"):
			end += 1
		if not (shorthand or inheritance):
			close = groups.get(i + 1)
			if close is not None and method in _LOADS and _punct(tokens, end, ","):
				end = close
			if not _punct(tokens, end, ")"):
				if uid or is_reserved_framework_resource_path(resolved) or any(
					path.startswith("/root/" + name) for name in self.autoloads
				):
					return method, end, "dynamic_path"
				return None
			end += 1
		if uid:
			owner = self._uid_owner(path)
			return (owner, end, "") if owner else (method, end, "unresolved_resource_uid")
		if resource:
			if not is_reserved_framework_resource_path(resolved):
				if not resolved and "addons/gf/" in path:
					return method, end, "unresolved_framework_path"
				return None
			owner = self.owners.get(resource_path_identity(resolved))
			return (owner, end, "") if owner else (method, end, "unresolved_framework_path")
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
