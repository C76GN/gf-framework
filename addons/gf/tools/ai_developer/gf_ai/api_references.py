"""Resolve direct GF references once per script for package and module checks."""

from __future__ import annotations

import posixpath
import re
from collections.abc import Callable, Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .dependencies import SourceToken
from .gdscript_scopes import NODE, NODE_TYPES, Binding, LocalClass, bindings, parentheses, punct, statements
from .paths import is_reserved_framework_resource_path, read_bounded_text, resolve_project_path, resource_path_identity
from .uid_map import UIDMap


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


def _constructor(tokens: list[SourceToken], groups: dict[int, int], start: int, end: int) -> bool:
	return (
		0 <= start < end - 4 and punct(tokens, start + 1, ".") and tokens[start + 2].value == "new"
		and groups.get(start + 3) == end - 1
	)


def _node_receiver(
	tokens: list[SourceToken], groups: dict[int, int], method: int, resolve: Callable[[str], Binding],
) -> Binding:
	"""Only use type evidence for the immediate receiver, never a same-named field."""
	end = method - 1
	start = end - 1
	while punct(tokens, start, ")") and start in groups and _grouping(tokens, groups[start]):
		left = groups[start]
		if not (left + 2 == start or _constructor(tokens, groups, left + 1, start)):
			return ""
		end, start = start, start - 1
	if punct(tokens, start, ")"):
		left = groups.get(start, -1)
		start = left - 3
		if not _constructor(tokens, groups, start, end):
			return ""
	if start < 0 or tokens[start].kind != "identifier" or punct(tokens, start - 1, "."):
		return ""
	return resolve(tokens[start].value)


def _resource_path(source: str, literal: str, method: str) -> str:
	"""Runtime loads start at the project root. The compiler resolves preload and extends from the script."""
	path = literal.replace("\\", "/")
	if path.startswith("res://"):
		path = path[6:]
	elif "://" in path or path.startswith("/"):
		return ""
	elif method in ("preload", "extends"):
		path = posixpath.join(posixpath.dirname(source.removeprefix("res://")), path)
	normalized = posixpath.normpath(path)
	if normalized == ".." or normalized.startswith(("../", "/")):
		return ""
	return "res://" + normalized


def _autoload_names(project: Path, source: str | None, index: dict[str, Any], uids: UIDMap) -> set[str]:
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
		elif target.startswith("uid://") and uids.resolve(target) == "res://" + path:
			configured.add(name)
	return configured


class Resolver:
	"""Cache catalog and UID lookups per scan. Lexical bindings live for one input file."""

	def __init__(self, project: Path, source: str | None, index: dict[str, Any]) -> None:
		self._uids = UIDMap(project)
		self.names = public_symbols(index)
		self.autoloads = index.get("autoloads", {})
		self.configured = _autoload_names(project, source, index, self._uids)
		paths = {
			"res://" + record["path"]: name for section in ("classes", "autoloads")
			for name, record in index.get(section, {}).items()
		}
		self.owners = {resource_path_identity(path): owner for path, owner in paths.items()}

	def _initializer(self, tokens: list[SourceToken], source_path: str) -> Binding:
		"""Use the same resource classification for forward fields and ordinary expressions."""
		loader = tokens[0].value == "ResourceLoader" and punct(tokens, 1, ".")
		method = 2 if loader else 0
		if method >= len(tokens) or tokens[method].value not in _LOADS:
			return ""
		target = self._lookup(tokens, method, parentheses(tokens), source_path, loader, False)
		if target is None:
			return "" if method + 2 < len(tokens) and tokens[method + 2].kind == "string" else None
		owner, end, reason = target
		if reason:
			return None
		return owner if end == len(tokens) else ""

	def references(self, text: str, source_path: str) -> Iterator[Reference]:
		scopes: list[tuple[int, dict[str, Binding]]] = []
		pending: dict[str, Binding] = {}
		for stmt, current in statements(text, lambda tokens: self._initializer(tokens, source_path)):
			indent, tokens = stmt.level, stmt.tokens
			while scopes and scopes[-1][0] > indent:
				scopes.pop()
			if not scopes or scopes[-1][0] < indent:
				scopes.append((indent, pending if scopes else current.members))

			def resolve(name: str) -> Binding:
				if name == "self":
					return current
				return next((scope[name] for _, scope in reversed(scopes) if name in scope), NODE if name in NODE_TYPES else name)

			def declared_type(i: int) -> Binding:
				if punct(tokens, i + 1, ":") and i + 2 < len(tokens):
					kind = resolve(tokens[i + 2].value)
					if isinstance(kind, LocalClass):
						return kind
				return ""

			groups = parentheses(tokens)
			declarations, params, ignored = bindings(stmt, groups)
			pending = stmt.child.members if stmt.child else {tokens[i].value: declared_type(i) for i in params}
			assignment = next((n for n in range(len(tokens)) if punct(tokens, n, "=")), -1)
			reassignment = not declarations and assignment == 1 and tokens[0].kind == "identifier" and not punct(tokens, 2, "=")
			alias: Binding = ""
			for i, token in enumerate(tokens):
				if token.kind == "string":
					if token.value in self.names or GF_NAME.fullmatch(token.value):
						yield Reference(token.line, token.value, "string_literal")
					continue
				if i in declarations or i in ignored or (i == 0 and reassignment):
					continue
				if token.kind != "identifier" and not punct(tokens, i, "$"):
					continue
				name = token.value
				qualified = punct(tokens, i - 1, ".")
				if qualified and name not in _LOOKUPS:
					continue
				# Bare load() is a language builtin even with a same-named method or parameter.
				builtin = name in ("load", "preload") and punct(tokens, i + 1, "(")
				owner = name if builtin or qualified else resolve(name)
				if isinstance(owner, LocalClass):
					if assignment >= 0 and i == assignment + 1 and (
						i + 1 == len(tokens) or _constructor(tokens, groups, i, len(tokens))
					):
						alias = owner
					continue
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
				method = end + 1 if loader and punct(tokens, end, ".") else i
				target = None
				if method < len(tokens) and (loader or owner == name):
					receiver: Binding = current
					if qualified:
						receiver = _node_receiver(tokens, groups, i, resolve)
					if name in _LOOKUPS and isinstance(receiver, LocalClass) and name in receiver.members:
						continue
					native = isinstance(receiver, LocalClass) and receiver.node
					target = self._lookup(tokens, method, groups, source_path, loader, native)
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
				if i not in params and not stmt.child:
					binding = declared_type(i) or (alias if i < assignment else "")
					if not stmt.field or binding:
						scopes[-1][1][name] = binding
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
		self, tokens: list[SourceToken], i: int, groups: dict[int, int], source_path: str, loader: bool, native: bool,
	) -> tuple[str, int, str] | None:
		"""Return the resolved receiver, first token after it and any uncertainty."""
		shorthand = punct(tokens, i, "$")
		method = tokens[i].value
		if loader and method not in ("load", "load_threaded_request", "load_threaded_get"):
			return None
		if not loader and method in ("load_threaded_request", "load_threaded_get"):
			return None
		inheritance = method == "extends"
		if not (shorthand or inheritance) and (method not in _RECEIVERS or not punct(tokens, i + 1, "(")):
			return None
		start = i + (1 if shorthand or inheritance else 2)
		node_path = (
			method in _LOOKUPS and start < len(tokens) and tokens[start].kind == "identifier"
			and tokens[start].value == "NodePath" and punct(tokens, start + 1, "(")
		)
		if node_path:
			start += 2
		if punct(tokens, start, "^") or (start + 1 < len(tokens) and tokens[start + 1].raw):
			start += 1
		if start >= len(tokens) or tokens[start].kind != "string":
			return None
		path = tokens[start].value
		resource = method in _LOADS or inheritance
		uid = resource and path.startswith("uid://")
		resolved = _resource_path(source_path, path, method) if resource and not uid else ""
		end = start + 1
		if node_path and punct(tokens, end, ")"):
			end += 1
		# NodePath resolves empty and current-node segments. Parent traversal needs a live tree.
		nodes = [] if resource or not path.startswith("/") else [
			part for part in path.partition(":")[0].split("/") if part not in ("", ".")
		]
		autoload = nodes[1] if len(nodes) >= 2 and nodes[0] == "root" else ""
		if ".." in nodes:
			autoload = next((part for part in nodes if part in self.autoloads), autoload)
		if not (shorthand or inheritance):
			close = groups.get(i + 1)
			if close is not None and method in _LOADS and punct(tokens, end, ","):
				end = close
			if not punct(tokens, end, ")"):
				if uid or is_reserved_framework_resource_path(resolved) or autoload in self.autoloads:
					return method, end, "dynamic_path"
				return None
			end += 1
		if uid:
			resolved = self._uids.resolve(path)
			if not resolved:
				return method, end, "unresolved_resource_uid"
		if resource:
			if not is_reserved_framework_resource_path(resolved):
				if not resolved and "addons/gf/" in path:
					return method, end, "unresolved_framework_path"
				return None
			owner = self.owners.get(resource_path_identity(resolved))
			return (owner, end, "") if owner else (method, end, "unresolved_framework_path")
		if autoload in self.autoloads:
			if method in _LOOKUPS and not native:
				return method, end, "unknown_receiver"
			if autoload in self.configured and nodes == ["root", autoload]:
				return autoload, end, ""
			return autoload, end, "autoload_path"
		return None

	def _member(self, tokens: list[SourceToken], line: int, owner: str, pos: int) -> Reference:
		if punct(tokens, pos, "["):
			return Reference(line, owner, "dynamic_member")
		if not punct(tokens, pos, "."):
			return Reference(line, owner)
		if pos + 1 >= len(tokens) or tokens[pos + 1].kind != "identifier":
			return Reference(line, owner, "incomplete_member")
		member = tokens[pos + 1].value
		if member == "new" and owner not in self.autoloads:
			return Reference(line, owner)
		name = f"{owner}.{member}"
		if member in _DYNAMIC:
			return Reference(line, name, "dynamic_member")
		if self.names.get(name) == "enum" and punct(tokens, pos + 2, ".") and pos + 3 < len(tokens):
			name += "." + tokens[pos + 3].value
		if name not in self.names:
			return Reference(line, name, "unknown_member")
		if self.names[name] == "func" and not punct(tokens, pos + 2, "("):
			return Reference(line, name, "indirect_callable")
		return Reference(line, name)
