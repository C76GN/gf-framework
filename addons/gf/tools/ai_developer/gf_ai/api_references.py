"""Resolve direct GF references once per script for package and module checks."""

from __future__ import annotations

import posixpath
import re
from collections.abc import Callable, Iterator
from copy import copy
from dataclasses import dataclass, field, replace
from functools import cached_property
from itertools import chain
from pathlib import Path
from typing import Any

from .dependencies import SourceToken
from .gdscript_scopes import (
	ARRAY_CALLBACKS, NODE, NODE_LOOKUPS, NODE_TYPES, Binding, CapturedCallback, CapturedContainer, CapturedMethod, CapturedName, LocalClass, NodePath, ParameterDefault, Scope, Statement,
	argument_spans, assignment_position, assignment_target, bindings, captured_method, constant_type, container_reads, grouping, immediate_calls, local_container,
	index_key, join_bindings, local_callbacks, node_result_arrays, object_member, parameter_default, parentheses,
	property_name, property_write, punct, receiver_bounds, statements, string_constant, string_expression, ungroup,
)
from .gdscript_values import Selection, collection_sources, selections
from .paths import is_reserved_framework_resource_path, read_bounded_text, resolve_project_path, resource_path_identity
from .project_settings import string_settings
from .uid_map import UIDMap


GF_NAME = re.compile(r"(?:GF[A-Z][A-Za-z0-9_]*|Gf)")
_DYNAMIC = frozenset({"call", "callv", "call_deferred", "get", "set", "get_indexed", "set_indexed", "get_script"})
_SCENE_TREE = LocalClass(base="SceneTree")
_SCENE_ROOT = LocalClass(node=True, base="Window")
_RUNTIME_LOADS = frozenset({"load", "load_threaded_request", "load_threaded_get"})
_LOADS = _RUNTIME_LOADS | {"preload"}
_RECEIVERS = NODE_LOOKUPS | _LOADS
_PATH_METHODS = _RECEIVERS | {"extends", "$"}


@dataclass(frozen=True)
class Reference:
	"""A known owner can still have an unresolved member or lookup."""

	line: int
	symbol: str
	uncertainty: str = ""
	receiver: str = ""

	@property
	def owner(self) -> str:
		return self.symbol.partition(".")[0]

	@property
	def confirmed_symbol(self) -> str:
		"""Keep the entire proven prefix, including an enum reached through an alias."""
		if not self.uncertainty or self.uncertainty in ("indirect_callable", "unresolved_cast", "conditional_receiver", "dynamic_index"):
			return self.symbol
		return self.receiver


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


@dataclass
class _Access:
	"""A single receiver expression and the first token outside it."""

	start: int
	end: int
	value: Binding
	referenced_owner: str = ""  # A constructor or AutoLoad consumed before the final receiver.
	uncertainty: str = ""
	casts: list[int] = field(default_factory=list)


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


def _autoload_names(
	project: Path, source: str | None, index: dict[str, Any], uids: UIDMap,
) -> tuple[dict[str, Binding], dict[str, Binding]]:
	"""Resolve the installed script to a catalog owner. Only starred entries define global identifiers."""
	if source is None:
		try:
			source = read_bounded_text(resolve_project_path(project, "project.godot"), 16 * 1024 * 1024)
		except (OSError, ValueError):
			return {}, {}
	paths = {resource_path_identity("res://" + record["path"]): owner for owner, record in index.get("autoloads", {}).items()}
	nodes: dict[str, Binding] = {}
	globals_by_name: dict[str, Binding] = {}
	for name, binding in string_settings(source, "autoload").items():
		if binding is None:
			nodes[name] = ""
			globals_by_name[name] = None
			continue
		target = binding.removeprefix("*")
		uid = target.startswith("uid://")
		path = uids.resolve(target) if uid else _resource_path("", target, "autoload")
		owner = paths.get(resource_path_identity(path), "")
		# A project binding shadows the catalog default, including for absolute node paths.
		# Unverified UIDs and unindexed framework paths never prove a local identity.
		if path and not is_reserved_framework_resource_path(path):
			nodes[name] = NODE
		elif owner or uid:
			nodes[name] = owner
		else:
			nodes[name] = None
		if binding.startswith("*"):
			globals_by_name[name] = nodes[name]
	return nodes, globals_by_name


def _opaque_inputs(tokens: list[SourceToken], pairs: dict[int, int], scope: Scope) -> set[tuple[int, int]]:
	"""Only residual calls can lose an argument after known callbacks have been substituted."""
	inputs: set[tuple[int, int]] = set()
	for opening, end in pairs.items():
		if not tokens[opening].call_open or not opening:
			continue
		callee = tokens[opening - 1].value
		if callee in ARRAY_CALLBACKS or callee in (
			"unbind", "Callable", "create", "get", "set", "set_indexed", "get_indexed",
			"print", "typeof", "is_instance_valid", "is_same",
		):
			continue
		if callee in ("bind", "bindv") and (
			end == len(tokens) - 1 or not any(
				t.call_open and (
					(i > end and tokens[i - 1].value in ("call", "callv"))
					or (i < opening < pairs.get(i, i) and tokens[i - 1].value not in ARRAY_CALLBACKS)
				)
				for i, t in enumerate(tokens)
			)
		):
			continue
		unused = scope.owner.unused_inputs.get(callee, ()) if not punct(tokens, opening - 2, ".") else ()
		for index, (left, right) in enumerate(argument_spans(tokens, opening + 1, end)):
			if index in unused:
				continue
			left, right = ungroup(tokens, pairs, left, right)
			if (
				(callee in ("callv", "bindv") or not punct(tokens, opening - 2, "."))
				and callee not in ("Array", "Dictionary")
				and punct(tokens, left, "[") and punct(tokens, right - 1, "]")
			):
				inputs.update(argument_spans(tokens, left + 1, right - 1))
			inputs.add((left, right))
	return inputs


class Resolver:
	"""Cache catalog and UID lookups per scan. Lexical bindings live for one input file."""

	def __init__(self, project: Path, source: str | None, index: dict[str, Any]) -> None:
		self._uids = UIDMap(project)
		self._index = index
		self._source_only = False
		self.autoloads = index.get("autoloads", {})
		self.classes = index.get("classes", {})
		self.instances: dict[str, LocalClass] = {}
		self.declared_instances: dict[str, LocalClass] = {}
		self.instance_members: dict[str, set[str]] = {}
		self.configured, self.aliases = _autoload_names(project, source, index, self._uids)
		self.node_names = {name: name for name in self.autoloads}
		for name, owner in self.configured.items():
			if owner is NODE:
				self.node_names.pop(name, None)
			else:
				self.node_names[name] = owner or name
		paths = {
			"res://" + record["path"]: name for section in ("classes", "autoloads")
			for name, record in index.get(section, {}).items()
		}
		self.owners = {resource_path_identity(path): owner for path, owner in paths.items()}

		self._sources = set(self.classes) | self.autoloads.keys() | self.aliases.keys() | _PATH_METHODS | {
			"ResourceLoader", "get_tree", "call", "callv", "Callable", "const", "Gf",
		}

	@cached_property
	def names(self) -> dict[str, str]:
		return public_symbols(self._index)

	@cached_property
	def sources(self) -> Resolver:
		"""Share verified bindings, catalog paths and the UID budget with all module readers."""
		reader = copy(self)
		reader._source_only = True
		reader.names = dict.fromkeys(self.classes.keys() | self.autoloads.keys(), "owner")
		return reader

	@staticmethod
	def _array_method(target: list[SourceToken], scope: Scope) -> str:
		"""Only the native Array forwards a method. Dictionary dot syntax selects a key."""
		if not punct(target, len(target) - 2, "."):
			return ""
		base = target[:-2]
		_, containers = selections(base, parentheses(base), scope, probing=True)
		views, _ = containers.get((0, len(base)), ([], ""))
		return "method" if views and all(view.array for view in views) else ""

	def _dispatch(self, target: list[SourceToken], source_path: str, scope: Scope) -> str | CapturedMethod:
		"""Resolve the entire receiver before interpreting the first argument as a method name."""
		if not self._source_only and self._array_method(target, scope):
			return "method"
		end = len(target)
		name = target[-1].value
		if end == 1 and name in (NODE_LOOKUPS | {"call", "callv", "get_tree"}) and scope.resolve(name) == name:
			return "method"
		for _, access in self._accesses(target, parentheses(target), source_path, scope, set()):
			if not access or access.start or access.uncertainty:
				continue
			value = access.value
			if access.end == end:
				if isinstance(value, CapturedMethod):
					return value
				if isinstance(value, CapturedCallback):
					return "method"
				if isinstance(value, LocalClass) or self._origin(value) or value == "ResourceLoader":
					return "object"
			if access.end == end - 2 and punct(target, access.end, "."):
				if name in ("call", "callv") and (self._origin(value) or isinstance(value, LocalClass)):
					return "method"
				if (name in NODE_LOOKUPS or name == "get_tree") and self._native_node(value):
					return "method"
				if value == "ResourceLoader" and name in _RUNTIME_LOADS:
					return "method"
				if self.names.get(f"{self._origin(value)}.{name}") == "func":
					return "method"
		return ""

	def _method_value(self, operand: list[SourceToken], source_path: str, scope: Scope) -> Binding:
		def resolve(expr: list[SourceToken], owner: Scope) -> Binding:
			return self._initializer(expr, source_path, owner)

		return captured_method(operand, 0, scope, resolve) or resolve(operand, scope)

	def _callback_operands(self, tokens: list[SourceToken], source_path: str, scope: Scope) -> list[SourceToken]:
		"""Bind method-valued callback inputs and the positions returned by native map."""
		edits: dict[int, tuple[int, list[SourceToken]]] = {}
		for edge in selections(tokens, parentheses(tokens), scope)[0]:
			if edge.parameter and edge.return_span and edge.mapped_span and edge.guaranteed == len(edge.sources):
				start, stop = edge.mapped_span
				pos = edge.span[0]
				body = tokens[slice(*edge.return_span)]
				# Never multiply large or nested callback bodies. The ordinary join
				# below still retains possible restricted sources when projection stops.
				if start in edits or len(body) * len(edge.sources) > stop - start:
					continue
				if pos + 2 >= len(tokens) or tokens[pos + 2].value not in ("call", "callv"):
					continue
				methods = [self._method_value(tokens[a:b], source_path, scope) for a, b in edge.sources]
				if not all(isinstance(method, CapturedMethod) for method in methods):
					continue
				items = [SourceToken("punctuation", "[", tokens[start].line)]
				parameter = tokens[pos].parameter_binding
				for method in methods:
					if len(items) > 1:
						items.append(SourceToken("punctuation", ",", tokens[pos].line))
					items.extend(
						CapturedName("identifier", t.value, t.line, binding=method)
						if t.kind == "parameter" and t.parameter_binding == parameter else t for t in body
					)
				items.append(SourceToken("punctuation", "]", tokens[stop - 1].line))
				edits[start] = stop, items
			elif edge.parameter and not edge.uncertainty and len(edge.sources) == 1:
				pos = edge.span[0]
				if pos + 2 >= len(tokens) or tokens[pos + 2].value not in ("call", "callv"):
					continue
				a, b = edge.sources[0]
				method = self._method_value(tokens[a:b], source_path, scope)
				if isinstance(method, CapturedMethod):
					edits[pos] = pos + 1, [CapturedName("identifier", tokens[pos].value, tokens[pos].line, binding=method)]
			elif edge.mapped_span and edge.callback and edge.guaranteed == len(edge.sources):
				a, b = edge.callback
				method = self._method_value(tokens[a:b], source_path, scope)
				if not isinstance(method, CapturedMethod) or method.name not in NODE_LOOKUPS:
					continue
				# Only native lookups have a known return model. Retain one ordinary
				# invocation per input, sharing the captured target rather than its syntax.
				start, stop = edge.mapped_span
				line = tokens[start].line
				items = [SourceToken("punctuation", "[", line)]
				for left, right in edge.sources:
					if len(items) > 1:
						items.append(SourceToken("punctuation", ",", line))
					items.extend(self._invoke(method, tokens[left:right], line))
				items.append(SourceToken("punctuation", "]", line))
				edits[start] = stop, items
		if not edits:
			return tokens
		result: list[SourceToken] = []
		pos = 0
		for start in sorted(edits):
			if start >= pos:
				result.extend(tokens[pos:start])
				pos, replacement = edits[start]
				result.extend(replacement)
		return result + tokens[pos:]

	@staticmethod
	def _invoke(method: CapturedMethod, arguments: list[SourceToken], line: int) -> list[SourceToken]:
		return [
			CapturedName("identifier", "", line, binding=method),
			SourceToken("punctuation", ".", line), SourceToken("identifier", "call", line),
			SourceToken("punctuation", "(", line, call_open=True), *arguments, SourceToken("punctuation", ")", line),
		]

	def _calls(
		self, tokens: list[SourceToken], source_path: str, scope: Scope,
		evaluated: list[list[SourceToken]] | None = None,
	) -> list[SourceToken]:
		if not self._source_only:
			tokens = container_reads(tokens, scope)

		def dispatch(target: list[SourceToken]) -> str | CapturedMethod:
			return self._dispatch(target, source_path, scope)

		def resolve(expr: list[SourceToken], owner: Scope) -> Binding:
			if len(expr) == 1:
				token = expr[0]
				return token.binding if isinstance(token, CapturedName) else owner.resolve(token.value)
			return self._operand_value(expr, source_path, owner)

		# Normalize the outer invocation first. Only then do we know which
		# effective argument is the native callback, including callv and bind.
		projected = False
		if any(t.call_open and i and tokens[i - 1].value in ("call", "callv", ")") for i, t in enumerate(tokens)):
			if not self._source_only:
				tokens = local_callbacks(tokens, scope, resolve, direct=True, evaluated=evaluated)
			original = tokens
			tokens = immediate_calls(tokens, dispatch, scope, evaluated=evaluated)
			projected = any(t.kind == "inline_lambda" for t in original) and not any(t.kind == "inline_lambda" for t in tokens)
		if not self._source_only and any(t.value in ARRAY_CALLBACKS for t in tokens):
			tokens = local_callbacks(tokens, scope, resolve, evaluated=evaluated)
			if any(t.value in ("map", "call", "callv") for t in tokens):
				before = tokens
				tokens = self._callback_operands(tokens, source_path, scope)
				projected |= tokens is not before
		if projected:
			# A selected identity callback can return an immediately invoked local Callable.
			if not self._source_only:
				tokens = local_callbacks(tokens, scope, resolve, direct=True, evaluated=evaluated)
			tokens = immediate_calls(tokens, dispatch, scope, evaluated=evaluated)
		return node_result_arrays(tokens)

	def _callback_calls(
		self, tokens: list[SourceToken], source_path: str, scope: Scope, choices: list[Selection],
	) -> Iterator[list[SourceToken]]:
		"""A native Array can invoke a method directly as well as through a lambda."""
		for choice in choices:
			if not choice.callback:
				continue
			start, end = choice.callback
			operand = tokens[start:end]
			if any(t.kind == "inline_lambda" for t in operand):
				continue
			method = self._method_value(operand, source_path, scope)
			if not isinstance(method, CapturedMethod) or not self._origin(method.receiver):
				continue
			# Use the ordinary Callable path. An unproven visit cannot supply a
			# definite method name, even when the first item is a known literal.
			line = tokens[choice.span[0]].line
			for index, (a, b) in enumerate(choice.sources):
				argument = tokens[a:b] if index < choice.guaranteed else [SourceToken("opaque", "", line)]
				yield self._calls(self._invoke(method, argument, line), source_path, scope)
				if index >= choice.guaranteed:
					break

	def _initializer(self, tokens: list[SourceToken], source_path: str, scope: Scope) -> Binding:
		"""Resolve a complete field initializer or base class with the same rules as a method."""
		tokens = self._calls(tokens, source_path, scope)
		if len(tokens) > 1 and tokens[0].value == "extends" and tokens[1].kind == "identifier":
			tokens = tokens[1:]
		return self._operand_value(tokens, source_path, scope)

	def _operand_value(self, tokens: list[SourceToken], source_path: str, scope: Scope) -> Binding:
		"""Resolve a complete expression without dispatching the enclosing call again."""
		groups = parentheses(tokens)
		for _, access in self._accesses(tokens, groups, source_path, scope, set()):
			if access is None or access.start != 0:
				continue
			if access.uncertainty:
				return None
			if access.end == len(tokens):
				return access.value
		return self._trailing_cast(tokens, groups, 0, scope) or ""

	def _ancestry(self, value: LocalClass) -> Iterator[LocalClass | str]:
		"""Include the catalog bases of a same-file class or a known constructed instance."""
		for base in value.lineage():
			if isinstance(base, LocalClass):
				yield base
				continue
			seen: set[str] = set()
			while base and base not in seen:
				yield base
				seen.add(base)
				base = self.classes.get(base, {}).get("extends")

	def _native_node(self, value: Binding) -> bool:
		if isinstance(value, LocalClass):
			return any(base.node if isinstance(base, LocalClass) else base in NODE_TYPES for base in self._ancestry(value))
		return isinstance(value, str) and value in self.autoloads

	def _origin(self, value: Binding) -> str:
		if isinstance(value, LocalClass):
			return next((base for base in value.lineage() if isinstance(base, str) and base in self.classes), "")
		return value if isinstance(value, str) and value in self.names else ""

	def _declared_instance(self, name: Binding) -> LocalClass | None:
		"""A typed value may dispatch to a subclass even for a static method."""
		if isinstance(name, LocalClass):
			return name.declared_instance
		if not isinstance(name, str) or name not in self.classes:
			return None
		if name not in self.declared_instances:
			self.declared_instances[name] = LocalClass(base=name, declared_only=True)
		return self.declared_instances[name]

	def _trailing_cast(
		self, tokens: list[SourceToken], groups: dict[int, int], start: int, scope: Scope,
	) -> LocalClass | None:
		"""Retain an explicit type even when the operand is an opaque expression."""
		_, end = ungroup(tokens, groups, start, len(tokens))
		if end - start < 3 or tokens[end - 2].kind != "identifier" or tokens[end - 2].value != "as":
			return None
		if tokens[end - 1].kind != "identifier":
			return None
		target = scope.resolve(tokens[end - 1].value)
		return self._declared_instance(target)

	def _cast(self, value: Binding, target: str, scope: Scope) -> Binding:
		"""Keep a proven origin across an upcast. Never infer a GF origin from the cast alone."""
		kind = scope.resolve(target)
		if value is _SCENE_ROOT and target == "Viewport":
			return value
		if kind == value or target in ("Object", "Variant"):
			return value
		if isinstance(value, str):
			if value in self.autoloads and target == "Node":
				return value
			if value in self.classes and target in ("GDScript", "Script", "Resource", "RefCounted"):
				return value
		if isinstance(value, LocalClass):
			for base in self._ancestry(value):
				if base == kind or base == target or (isinstance(base, LocalClass) and base.node and target == "Node"):
					return value
		if not self._origin(value) or (isinstance(value, LocalClass) and value.declared_only):
			return self._declared_instance(kind)
		return None

	def _inherited(self, base: str, member: str) -> bool:
		"""Known instance members are outside static policy. Keep unknown access unresolved."""
		if self._source_only or base not in self.classes:
			return False
		if f"{base}.{member}" in self.names:
			return True
		if base not in self.instance_members:
			self.instance_members[base] = {m["name"] for m in _members(self.classes[base], self.classes)}
		return member not in self.instance_members[base]

	def _read_field(self, access: _Access, scope: Scope, base: LocalClass, name: str, end: int) -> bool:
		"""Only this instance has tracked writes. A mutable field of another instance may have changed."""
		if access.value is scope.owner.self_value:
			access.value = scope.member(name, base)
		elif name in base.constants:
			access.value = base.members[name]
		else:
			initial = base.members[name]
			if initial is None or self._origin(initial):
				access.uncertainty = "ambiguous_alias"
			return False
		access.end = end
		return True

	def _read_property(
		self, tokens: list[SourceToken], groups: dict[int, int], access: _Access, scope: Scope, method: int,
	) -> bool:
		"""Resolve native Object property reads on this instance, independently of local variables."""
		name = tokens[method].value
		if name not in ("get", "get_indexed") or isinstance(scope.owner.declaring_class(name), LocalClass):
			return False
		close = groups.get(method + 1)
		if close is None or not punct(tokens, method + 1, "("):
			return False
		key = property_name(tokens, groups, scope, method, close - int(punct(tokens, close - 1, ",")))
		if key is None:
			access.value, access.end, access.uncertainty = None, close + 1, "dynamic_member"
			return True
		base = scope.owner.declaring_class(key)
		if not isinstance(base, LocalClass):
			return False
		access.value = scope.owner.self_value
		self._read_field(access, scope, base, key, close + 1)
		if access.value is None:
			access.uncertainty = "ambiguous_alias"
		return True

	def _follow(
		self, tokens: list[SourceToken], groups: dict[int, int], access: _Access, scope: Scope,
	) -> None:
		"""Walk only explicit casts, constructors and same-file constants, respecting local overrides."""
		while True:
			access.start, access.end = receiver_bounds(tokens, groups, access.start, access.end)
			end, value = access.end, access.value
			if punct(tokens, end, "[") and isinstance(value, LocalClass):
				key = index_key(tokens, groups, end, scope)
				if key is None:
					if origin := self._origin(value):
						access.value = origin
						access.uncertainty = "dynamic_member"
					return
				base = value.declaring_class(key[0])
				if isinstance(base, LocalClass):
					if not self._read_field(access, scope, base, key[0], key[1]):
						return
					continue
				if isinstance(base, str) and self._inherited(base, key[0]):
					symbol = f"{base}.{key[0]}"
					if value.declared_only:
						access.value, access.uncertainty = symbol, "uncertain_dispatch"
					elif self.names.get(symbol) == "func":
						access.value, access.uncertainty = symbol, "indirect_callable"
					else:
						access.value, access.uncertainty = base, "dynamic_member"
				return
			if punct(tokens, end, "[") and isinstance(value, str) and self.names.get(value) == "owner":
				key = index_key(tokens, groups, end, scope)
				if key is None or self.names.get(f"{value}.{key[0]}") != "enum":
					return
				access.value = f"{value}.{key[0]}"
				access.end = key[1]
				continue
			if end + 1 >= len(tokens) or tokens[end + 1].kind != "identifier":
				return
			member = tokens[end + 1].value
			if tokens[end].kind == "identifier" and tokens[end].value == "as":
				access.casts.append(end)
				cast = self._cast(value, member, scope)
				if cast is None:
					if origin := self._origin(value):
						access.value = origin
						access.uncertainty = "unresolved_cast"
					return
				access.value = cast
				access.end += 2
				continue
			if not punct(tokens, end, "."):
				return
			if value is scope.owner.self_value and self._read_property(tokens, groups, access, scope, end + 1):
				continue
			# Walk each native link separately so every intermediate value can be grouped or aliased.
			empty_call = punct(tokens, end + 2, "(") and groups.get(end + 2) == end + 3
			if value is _SCENE_TREE and (member == "root" or (member == "get_root" and empty_call)):
				access.value = _SCENE_ROOT
				access.end += 2 if member == "root" else 4
				continue
			if member == "get_tree" and empty_call and self._native_node(value):
				if isinstance(value, LocalClass) and isinstance(value.declaring_class(member), LocalClass):
					return
				if isinstance(value, str):
					access.referenced_owner = value
				access.value = _SCENE_TREE
				access.end += 4
				continue
			if member in NODE_LOOKUPS and punct(tokens, end + 2, "(") and self._native_node(value):
				if isinstance(value, LocalClass) and isinstance(value.declaring_class(member), LocalClass):
					return
				path = string_expression(tokens, groups, end + 3, scope.resolve)
				if path is not None:
					atom, stop = path
					if punct(tokens, stop, ","):
						stop += 1
					node_path = NodePath.parse(atom.value)
					if groups.get(end + 2) == stop and node_path is not None and node_path.current:
						access.end = stop + 1
						continue
			# An enum is itself a receiver. Keep consuming grouping and preserve it in bindings.
			if isinstance(value, str) and self.names.get(f"{value}.{member}") == "enum":
				access.value = f"{value}.{member}"
				access.end += 2
				continue
			if member == "new" and end + 2 in groups and punct(tokens, end + 2, "("):
				if isinstance(value, str) and value in self.classes:
					access.referenced_owner = value
					if value not in self.instances:
						self.instances[value] = LocalClass(base=value)
					access.value = self.instances[value]
				elif not isinstance(value, LocalClass):
					return
				access.end = groups[end + 2] + 1
				continue
			if not isinstance(value, LocalClass) or member in NODE_LOOKUPS:
				return
			declaration = value.declaring_class(member)
			if not isinstance(declaration, LocalClass):
				if not declaration or not self._inherited(declaration, member):
					return
				if value.declared_only:
					access.value = f"{declaration}.{member}"
					access.uncertainty = "uncertain_dispatch"
					return
				access.value = declaration
				continue
			if not self._read_field(access, scope, declaration, member, access.end + 2):
				return

	def _access(
		self, tokens: list[SourceToken], groups: dict[int, int], i: int, source_path: str, scope: Scope,
		primary: _Access | None = None,
	) -> _Access:
		name = tokens[i].value
		qualified = punct(tokens, i - 1, ".")
		builtin = name in ("load", "preload") and punct(tokens, i + 1, "(")
		value = name if builtin or qualified else scope.resolve(name)
		if isinstance(tokens[i], CapturedName):
			value = tokens[i].binding
		if not qualified and value == name and name in self.aliases and not scope.has_local(name) and scope.declaration(name) is None:
			alias = self.aliases[name]
			if not alias:
				reason = "autoload_path" if alias is None else "unresolved_resource_uid"
				return _Access(i, i + 1, name, uncertainty=reason)
			value = alias
		# An invoked alias has already applied its captured arguments. Resolve the
		# resulting member on the original receiver, even if its local was reassigned.
		if isinstance(value, CapturedMethod) and punct(tokens, i + 1, ".") and i + 2 < len(tokens) and tokens[i + 2].dispatch:
			value = value.receiver
		access = _Access(i, i + 1, value)
		if isinstance(value, ParameterDefault):
			access.value = value.origin
			self._follow(tokens, groups, access, scope)
			if isinstance(access.value, str):
				access.value = self._member(tokens, groups, scope, tokens[i].line, access.value, access.end).symbol
			access.uncertainty = "overridable_default"
			return access
		if value is None:
			access.uncertainty = "ambiguous_alias"
			return access
		if name == value and not qualified and self._read_property(tokens, groups, access, scope, i):
			self._follow(tokens, groups, access, scope)
			return access
		if (
			name == value == "get_tree" and not qualified and self._native_node(scope.owner)
			and punct(tokens, i + 1, "(") and groups.get(i + 1) == i + 2
		):
			access.value, access.end = _SCENE_TREE, i + 3
		elif name == "super":
			base = scope.owner.base
			access.value = base
			if scope.method and punct(tokens, i + 1, "("):
				owner = base.declaring_class(scope.method) if isinstance(base, LocalClass) else base
				if isinstance(owner, str) and self.names.get(f"{owner}.{scope.method}") == "func":
					access.value = f"{owner}.{scope.method}"
		elif scope.owner.base and value == name and not qualified and not builtin and name not in _RECEIVERS:
			base = scope.owner.declaring_class(name)
			if isinstance(base, str) and base and f"{base}.{name}" in self.names:
				access.value = f"{base}.{name}"
				if self.names[access.value] == "func" and not punct(tokens, i + 1, "("):
					access.uncertainty = "indirect_callable"
					return access
		self._follow(tokens, groups, access, scope)
		if access.uncertainty:
			return access
		value = access.value
		loader = value == "ResourceLoader"
		method = access.end + 1 if loader and punct(tokens, access.end, ".") else i
		if method < len(tokens) and (loader or (value == name and name in _PATH_METHODS)):
			receiver: Binding = scope.owner.self_value
			if qualified and name in NODE_LOOKUPS:
				receiver = primary.value if primary else ""
				if primary:
					access.start = primary.start
			if name in NODE_LOOKUPS and isinstance(receiver, LocalClass) and isinstance(receiver.declaring_class(name), LocalClass):
				access.value = ""
				return access
			if name in NODE_LOOKUPS and not punct(tokens, i + 1, "("):
				access.value = CapturedMethod(name, receiver if self._native_node(receiver) else "")
				return access
			if self._resolve_path(tokens, method, groups, source_path, loader, receiver, scope, access):
				return access
		if isinstance(value, str) and value not in self.names and not loader:
			if GF_NAME.fullmatch(value):
				access.uncertainty = "unindexed_identifier"
			else:
				access.value = ""
		if access.value is None:
			access.uncertainty = "ambiguous_alias"
		return access

	def _resolve_path(
		self, tokens: list[SourceToken], method: int, groups: dict[int, int], source_path: str,
		loader: bool, receiver: Binding, scope: Scope, access: _Access,
	) -> bool:
		if method >= len(tokens):
			return False
		target = self._lookup(tokens, method, groups, source_path, loader, receiver, scope.resolve)
		if target is None:
			return False
		access.value, access.end, access.uncertainty = target
		if not access.uncertainty:
			self._follow(tokens, groups, access, scope)
		return True

	def _selected_receiver(
		self, tokens: list[SourceToken], groups: dict[int, int], choice: Selection,
		values: dict[tuple[int, int], _Access], source_path: str, scope: Scope,
	) -> _Access | None:
		"""Only complete operands contribute a receiver. Conditions, keys and call arguments stay independent."""
		left, right = receiver_bounds(tokens, groups, *choice.span)
		if left == 1 and right == len(tokens) and tokens[0].value == "return":
			# A bare return does not dereference the value. Audit only the operands.
			return None
		# Constructors and bound methods are complete values too. Capture a missing
		# source using the same rules as a local declaration, before selecting it.
		for start, end in choice.sources:
			if (start, end) in values or end <= start:
				continue
			prefix = values.get((start, end - 2))
			if prefix and not prefix.uncertainty and punct(tokens, end - 2, "."):
				owner, member = self._origin(prefix.value), tokens[end - 1].value
				if owner and self.names.get(f"{owner}.{member}") == "func":
					values[start, end] = _Access(start, end, CapturedMethod(member, owner))
					# The resulting invocation carries the member. The evaluated
					# operand still contributes the ordinary owner reference.
					if left == 0 and right == len(tokens):
						prefix.end = end
					continue
			if tokens[end - 1].value in (")", "call", "callv"):
				method = captured_method(tokens[start:end], 0, scope, lambda expr, owner: self._initializer(expr, source_path, owner))
				if method:
					values[start, end] = _Access(start, end, method)
		arms = [values[key] for key in choice.sources if key in values]
		if not arms:
			return None
		if choice.parameter:
			# One callback may read the same element repeatedly with different members.
			arms = [replace(arm, casts=list(arm.casts)) for arm in arms]
		first = arms[0]
		if (
			choice.uncertainty != "dynamic_index" and len(arms) == len(choice.sources)
			and all(not arm.uncertainty and arm.value == first.value for arm in arms)
		):
			first.start, first.end = left, right
			self._follow(tokens, groups, first, scope)
			if first.value == "ResourceLoader" and punct(tokens, first.end, "."):
				self._resolve_path(tokens, first.end + 1, groups, source_path, True, scope.owner.self_value, scope, first)
			return first
		selected = None
		for arm in arms:
			if isinstance(arm.value, CapturedMethod):
				method = arm.value
				origin = self._origin(method.receiver)
				if method.name in NODE_LOOKUPS:
					invocation = self._invoke(method, [], tokens[left].line)
					if right + 2 in groups and punct(tokens, right, ".") and tokens[right + 1].value in ("call", "callv"):
						invocation[1:] = tokens[right:groups[right + 2] + 1]
					elif not method.operations:
						continue
					candidate = self._initializer(invocation, source_path, scope)
					origin = self._origin(candidate) if candidate is not None else method.name
				if origin:
					return _Access(left, right, origin, uncertainty="ambiguous_alias")
				continue
			if not arm.uncertainty:
				if not (origin := self._origin(arm.value)):
					continue
				arm.value, arm.uncertainty = origin, choice.uncertainty or "dynamic_index"
			arm.start, arm.end = left, right
			selected = arm
		return selected

	def _accesses(
		self, tokens: list[SourceToken], groups: dict[int, int], source_path: str, scope: Scope, skip: set[int],
		choices: list[Selection] | None = None,
	) -> Iterator[tuple[SourceToken, _Access | None]]:
		"""Resolve selections before the next postfix operator, using the same casts and lookup chain."""
		closing: dict[int, list[Selection]] = {}
		if choices is None:
			choices = [] if self._source_only else selections(tokens, groups, scope)[0]
		# A reduce seed follows the callback in source but runs before it. Resolve
		# the seed (including its selections) before its readers and their consumers.
		deferred: dict[tuple[int, int], int] = {}
		for choice in choices:
			end = choice.span[1]
			ready = max((deferred.get(s, s[1]) for s in choice.sources), default=0)
			if ready > end:
				deferred[choice.span] = ready
			closing.setdefault(max(end, ready), []).append(choice)
		for end in set(deferred.values()):
			closing[end].sort(key=lambda item: item.span in deferred)
		matched_casts: set[int] = set()
		receivers: dict[int, _Access] = {}
		values: dict[tuple[int, int], _Access] = {}
		results: list[tuple[SourceToken, _Access | None]] = []

		def remember(access: _Access) -> None:
			if closing:
				values[access.start, access.end] = access
			if not access.uncertainty and punct(tokens, access.end, "."):
				receivers[access.end] = access
			matched_casts.update(access.casts)

		def callback_receivers(choice: Selection) -> Iterator[Selection]:
			"""Report proven invocations once per GF origin, even with local neighbours."""
			if not choice.guaranteed or len(choice.sources) < 2:
				yield choice
				return
			seen: set[str] = set()
			for source in choice.sources[:choice.guaranteed]:
				if source in values and not values[source].uncertainty:
					origin = self._origin(values[source].value)
					if origin and origin not in seen:
						seen.add(origin)
						yield replace(choice, sources=[source])
			if not seen:
				yield choice
				return
			seen.add("")  # A known local receiver needs no fallback.
			remaining = [s for s in choice.sources if s in values and (
				values[s].uncertainty or self._origin(values[s].value) not in seen
			)]
			if remaining:
				yield replace(choice, sources=remaining, uncertainty="dynamic_index")

		for i in range(len(tokens) + 1):
			for choice in chain.from_iterable(map(callback_receivers, closing.get(i, ()))):
				projected = self._selected_receiver(tokens, groups, choice, values, source_path, scope)
				if projected:
					remember(projected)
					if choice.parameter or isinstance(projected.value, (CapturedMethod, CapturedCallback)) or projected.uncertainty == "ambiguous_alias":
						results.append((tokens[choice.span[0]], projected))
			if i == len(tokens):
				break
			token = tokens[i]
			if token.kind == "string":
				results.append((token, None))
				continue
			if i in skip:
				continue
			if token.kind != "identifier" and not punct(tokens, i, "$"):
				continue
			if punct(tokens, i - 1, ".") and token.value not in NODE_LOOKUPS:
				continue
			# Only an unconsumed cast can supply a fallback. A proven upcast keeps the actual override.
			if token.value == "as" and i not in matched_casts and punct(tokens, i + 2, ")"):
				left = groups.get(i + 2)
				if left is None or not grouping(tokens, left):
					continue
				access = _Access(left + 1, i, "")
				self._follow(tokens, groups, access, scope)
			else:
				access = self._access(tokens, groups, i, source_path, scope, receivers.get(i - 1))
			remember(access)
			results.append((token, access))
		yield from results

	def references(self, text: str, source_path: str) -> Iterator[Reference]:
		previous: Scope | None = None
		pending: dict[str, Binding] = {}
		match_subject: Binding = ""
		match_items: list[SourceToken] = []

		def lookup(expr: list[SourceToken], owner: Scope) -> Binding:
			return self._initializer(expr, source_path, owner)

		def elements(expr: list[SourceToken], owner: Scope, pattern: list[SourceToken] | None = None) -> dict[int, Binding]:
			bindings: dict[int, Binding] = {}
			for index, (spans, dynamic) in collection_sources(expr, owner, pattern).items():
				items = [lookup(expr[left:right], owner) for left, right in spans]
				if not any(self._origin(item) or item is None for item in items):
					continue
				candidate = None if dynamic else items[0]
				for item in items[1:]:
					candidate = join_bindings(candidate, item)
				bindings[index] = candidate
			return bindings

		def scan(stmt: Statement, scope: Scope) -> Iterator[Reference]:
			nonlocal previous, pending, match_subject, match_items
			if scope.parent is previous:
				scope.match_subject = match_subject
				scope.match_items = match_items
				scope.locals.update(pending)
				scope.types.update((name, value) for name, value in pending.items() if isinstance(value, LocalClass))
			previous = scope
			evaluated: list[list[SourceToken]] = []
			tokens = self._calls(stmt.tokens, source_path, scope, evaluated)
			if tokens is not stmt.tokens:
				stmt = replace(stmt, tokens=tokens)
			groups = parentheses(tokens)
			if call := stmt.callback_call:
				# The suite below still has its own scope. Only add unresolved call inputs here.
				for token, access in self._accesses(call, parentheses(call), source_path, scope, set()):
					if access and access.uncertainty and (origin := self._origin(access.value)):
						yield Reference(token.line, origin, access.uncertainty)
			declarations, params, ignored = bindings(stmt, groups)
			match_subject, match_items = "", []
			pattern_values: dict[int, Binding] = {}
			if not self._source_only and stmt.pattern and scope.match_items:
				stop = next((i for i, token in enumerate(tokens) if token.kind == "identifier" and token.value == "when"), len(tokens) - 1)
				pattern_values = elements(scope.match_items, scope.parent or scope, tokens[:stop])
			if (
				not self._source_only and not stmt.pattern and tokens[0].kind == "identifier"
				and tokens[0].value == "match" and punct(tokens, len(tokens) - 1, ":")
			):
				match_subject = lookup(tokens[1:-1], scope)
				match_items = tokens[1:-1]
			pending = {}
			for i in params:
				binding: Binding = scope.declared_type(tokens, i, self._declared_instance) or ""
				if self._source_only:
					pending[tokens[i].value] = binding
					continue
				if stmt.pattern and i == 1 and tokens[0].value == "var":
					binding = scope.match_subject
				elif i in pattern_values:
					binding = pattern_values[i]
				elif tokens[i - 1].value == "for":
					start = next((j + 1 for j in range(i + 1, len(tokens)) if tokens[j].value == "in"), len(tokens))
					items = elements(tokens[start:-1], scope)
					if items:
						candidate = items[0]
						# Heterogeneous values can still have a known, overridable GF base.
						if candidate is not None or not self._origin(binding):
							binding = candidate
				elif not stmt.pattern:
					default = parameter_default(tokens, groups, i)
					if default:
						value = self._initializer(default, source_path, scope)
						if origin := self._origin(value):
							binding = ParameterDefault(origin)
						elif value is None:
							binding = None
				pending[tokens[i].value] = binding
			read_scope = scope
			if stmt.pattern and pending:
				# A pattern variable is visible in its own guard but never in the next arm.
				read_scope = Scope(scope.owner, parent=scope, locals=pending)
				ignored = {i for i in ignored if tokens[i].value not in pending}
			assignment = assignment_position(tokens)
			target: str | None = ""
			if not declarations and assignment > 0:
				target = assignment_target(tokens[:assignment], scope, lookup)
			alias: Binding = ""
			captured = captured_method(tokens, assignment + 1, scope, lookup) if assignment >= 0 and not scope.class_body else None
			skip = declarations | ignored
			if target:
				skip.update(range(assignment))
			# Indexed writes invalidate a mutable container's precise contents. The
			# assigned receiver is still evidence, even if a later read cannot be resolved.
			indexed_write = not target and assignment > 0 and punct(tokens, assignment - 1, "]")
			choices = [] if self._source_only else selections(tokens, groups, read_scope)[0]
			if choices:
				evaluated.extend(self._callback_calls(tokens, source_path, read_scope, choices))
			# Arguments dropped by unbind still execute. Scan them under the same rules,
			# without letting an operand supply the enclosing assignment's binding.
			for expression in (*evaluated, tokens):
				main = expression is tokens
				pairs = groups if main else parentheses(expression)
				opaque: set[tuple[int, int]] | None = None
				for token, access in self._accesses(
					expression, pairs, source_path, read_scope, skip if main else set(), choices if main else None,
				):
					if access is None:
						if token.value in self.names or GF_NAME.fullmatch(token.value):
							yield Reference(token.line, token.value, "string_literal")
						continue
					owner = access.value
					if main and (pairs or indexed_write) and owner and not access.uncertainty and not self._source_only:
						if opaque is None:
							opaque = _opaque_inputs(expression, pairs, read_scope)
							if indexed_write:
								opaque.add((assignment + 1, len(expression)))
						if (access.start, access.end) in opaque:
							if isinstance(owner, CapturedContainer):
								owner.known = False
							if isinstance(owner, (CapturedContainer, CapturedCallback)):
								frozen = list(owner.tokens)
								for _, item in self._accesses(frozen, parentheses(frozen), source_path, read_scope, set()):
									if item and (origin := self._origin(item.value)):
										yield Reference(token.line, origin, "dynamic_member", origin)
							origin = self._origin(owner.receiver if isinstance(owner, CapturedMethod) else owner)
							if origin and (not isinstance(owner, LocalClass) or origin in self.autoloads):
								yield Reference(token.line, origin, "dynamic_member", origin)
								continue
						elif (access.start, access.end + 2) in opaque and punct(expression, access.end, "."):
							origin = self._origin(owner)
							if origin and self.names.get(f"{origin}.{expression[access.end + 1].value}") == "func":
								yield Reference(token.line, origin, "dynamic_member", origin)
								continue
					if access.referenced_owner:
						yield Reference(token.line, access.referenced_owner)
					if access.uncertainty:
						symbol = owner if isinstance(owner, str) and owner else token.value
						yield Reference(token.line, symbol, access.uncertainty)
						if main and assignment >= 0 and access.start == assignment + 1:
							alias = None
						continue
					if (
						expression[0].kind == "mapped_return" and access.start == 1
						and (access.end == len(expression) or expression[access.end].value == "if")
					):
						if origin := self._origin(owner):
							yield Reference(token.line, origin, "dynamic_index")
							continue
					if main and assignment >= 0 and (access.start, access.end) == (assignment + 1, len(expression)):
						alias = owner
					if (
						main and access.start == assignment + 1 and isinstance(captured, CapturedMethod)
						and isinstance(owner, str) and owner and punct(expression, access.end, ".")
						and access.end + 1 < len(expression) and expression[access.end + 1].value in ("call", "callv")
						and not punct(expression, access.end + 2, "(")
					):
						# Capturing a forwarding member does not yet consume a method name.
						yield Reference(token.line, owner)
						continue
					if isinstance(owner, str) and owner and owner != "ResourceLoader":
						if self._source_only:
							yield Reference(token.line, owner.partition(".")[0])
						else:
							yield self._member(expression, pairs, scope, token.line, owner, access.end)

			if scope.class_body:
				return
			# Only a constant declaration can propagate another constant's string token.
			if isinstance(alias, SourceToken) and not any(tokens[i - 1].value == "const" for i in declarations):
				alias = ""
			if assignment >= 0 and alias == "":
				alias = captured or self._trailing_cast(tokens, groups, assignment + 1, scope) or ""
				if not alias and not self._source_only:
					alias = local_container(tokens, assignment + 1, scope) or ""
			for i in declarations - params:
				name = tokens[i].value
				declared = scope.declared_type(tokens, i, self._declared_instance)
				if declared:
					scope.types[name] = declared
				binding = alias if i < assignment and alias != "" else (declared or "")
				if tokens[i - 1].value == "const" and i < assignment:
					binding = string_constant(tokens, groups, assignment + 1, scope, constant_type(tokens, i)) or binding
				scope.locals[name] = binding
			if assignment < 0 and (write := property_write(tokens, groups, scope, lookup)):
				target, expression = write
				alias = lookup(expression, scope)
			if target != "" and scope.assign(target, alias, explicit=assignment != 1):
				if origin := self._origin(alias):
					yield Reference(tokens[max(assignment, 0)].line, origin, "dynamic_member", origin)

		# Each source occurrence counts once even when its scope has multiple entries.
		seen: dict[int, set[Reference]] = {}
		for stmt, scope in statements(
			text, lookup, self._declared_instance, self._array_method,
			sources=self._sources if self._source_only else None,
		):
			if not stmt.in_loop:
				yield from scan(stmt, scope)
				continue
			prior = seen.get(id(stmt))
			current: set[Reference] = set()
			for reference in scan(stmt, scope):
				if not prior or reference not in prior:
					yield reference
				current.add(reference)
			if current:
				seen.setdefault(id(stmt), set()).update(current)

	def _lookup(
		self, tokens: list[SourceToken], i: int, groups: dict[int, int], source_path: str,
		loader: bool, receiver: Binding, resolve: Callable[[str], Binding],
	) -> tuple[Binding, int, str] | None:
		"""Return the resolved receiver, first token after it and any uncertainty."""
		shorthand = punct(tokens, i, "$")
		method = tokens[i].value
		if loader and method not in _RUNTIME_LOADS:
			return None
		if not loader and method in ("load_threaded_request", "load_threaded_get"):
			return None
		inheritance = method == "extends"
		if not (shorthand or inheritance) and (method not in _RECEIVERS or not punct(tokens, i + 1, "(")):
			return None
		start = i + (1 if shorthand or inheritance else 2)
		literal = string_expression(
			tokens, groups, start, resolve,
			allow_constants=method in _RECEIVERS, allow_sigils=method not in ("preload", "extends"),
		)
		if literal is None:
			return (method, start, "dynamic_path") if method in _RECEIVERS else None
		atom, end = literal
		path = atom.value
		resource = method in _LOADS or inheritance
		uid = resource and path.startswith("uid://")
		resolved = _resource_path(source_path, path, method) if resource and not uid else ""
		# NodePath resolves empty and current-node segments. Parent traversal needs a live tree.
		if not (shorthand or inheritance):
			close = groups.get(i + 1)
			if close is not None and punct(tokens, end, ",") and (method in _LOADS or close == end + 1):
				end = close
			if close != end:
				return method, end, "dynamic_path"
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
		node_path = NodePath.parse(path)
		if node_path is None or not node_path.text:
			return None
		if node_path.current and self._native_node(receiver):
			return receiver, end, ""
		nodes = node_path.navigation
		if not node_path.absolute:
			if receiver is _SCENE_ROOT:
				nodes = ("root", *nodes)
			else:
				# The scene hierarchy is not a static input. Only a traversal above the
				# receiver can turn a relative child name into a root AutoLoad.
				depth = 0
				for part in nodes:
					if part == "..":
						depth -= 1
					else:
						if depth < 0 and part in self.node_names:
							return self.node_names[part], end, "autoload_path"
						depth += 1
				if method in NODE_LOOKUPS and not receiver and nodes and nodes[0] in self.node_names:
					return method, end, "unknown_receiver"
				return None
		if nodes == ("root",) and (shorthand or self._native_node(receiver)):
			return _SCENE_ROOT, end, ""
		autoload = nodes[1] if len(nodes) >= 2 and nodes[0] == "root" else ""
		if ".." in nodes:
			autoload = next((part for part in nodes if part in self.node_names), autoload)
		if self.configured.get(autoload) is NODE and nodes == ("root", autoload):
			return NODE, end, ""
		if autoload in self.node_names:
			if method in NODE_LOOKUPS and not self._native_node(receiver):
				return method, end, "unknown_receiver"
			if self.configured.get(autoload) and nodes == ("root", autoload):
				return self.configured[autoload], end, ""
			return self.node_names[autoload], end, "autoload_path"
		return None

	def _member(
		self, tokens: list[SourceToken], groups: dict[int, int], scope: Scope, line: int, owner: str, pos: int,
	) -> Reference:
		if punct(tokens, pos, "["):
			key = index_key(tokens, groups, pos, scope) if self.names.get(owner) == "enum" else None
			if key is None:
				return Reference(line, owner, "dynamic_member", owner)
			name = f"{owner}.{key[0]}"
			if self.names.get(name) == "enum_value":
				return Reference(line, name)
			return Reference(line, name, "unknown_member", owner)
		if not punct(tokens, pos, "."):
			return Reference(line, owner)
		if pos + 1 >= len(tokens) or tokens[pos + 1].kind != "identifier":
			return Reference(line, owner, "incomplete_member", owner)
		member = tokens[pos + 1].value
		# A callback parameter or nested selection may acquire its identity only
		# after the native operation has delivered the value to its consumer.
		if punct(tokens, pos + 2, "(") and pos + 2 in groups:
			arguments = argument_spans(tokens, pos + 3, groups[pos + 2])
			if target := object_member(tokens, groups, scope, member, arguments):
				member = target[0]
		if member in NODE_LOOKUPS and owner in self.autoloads:
			return Reference(line, owner)
		if member == "new" and owner in self.classes:
			return Reference(line, owner)
		name = f"{owner}.{member}"
		if self.names.get(name) == "enum_value":
			return Reference(line, name)
		if member in ("call", "callv") and not punct(tokens, pos + 2, "("):
			# Referencing a forwarding method does not consume a target name yet.
			return Reference(line, owner)
		if member in _DYNAMIC:
			return Reference(line, name, "dynamic_member", owner)
		if name not in self.names:
			return Reference(line, name, "unknown_member", owner)
		if self.names[name] == "func" and not punct(tokens, pos + 2, "("):
			return Reference(line, name, "indirect_callable")
		return Reference(line, name)
