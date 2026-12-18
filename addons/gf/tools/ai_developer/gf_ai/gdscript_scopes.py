"""Lexical scopes for direct GDScript references, including inline function bodies."""

from __future__ import annotations

from collections.abc import Callable, Iterator
from dataclasses import dataclass, field, replace
from functools import cached_property
from graphlib import CycleError, TopologicalSorter
from pathlib import Path
from typing import Literal, TypeVar

from . import dependencies
from .dependencies import SourceToken


@dataclass(eq=False)
class LocalClass:
	"""Names visible throughout one class, including before their declaration."""

	members: dict[str, Binding] = field(default_factory=dict)
	node: bool = False
	types: dict[str, LocalClass] = field(default_factory=dict)
	constants: set[str] = field(default_factory=set)
	unused_inputs: dict[str, set[int]] = field(default_factory=dict)
	getters: dict[str, _Getter] = field(default_factory=dict)
	setters: dict[str, _Setter] = field(default_factory=dict)
	base: LocalClass | str | None = ""
	declared_only: bool = False

	@cached_property
	def self_value(self) -> LocalClass:
		"""Keep this receiver distinct from its class, annotations and other instances."""
		return LocalClass(base=self)

	@cached_property
	def declared_instance(self) -> LocalClass:
		"""An annotation preserves the inheritance chain without proving exact dispatch."""
		return LocalClass(base=self, declared_only=True)

	def lineage(self) -> Iterator[LocalClass | str]:
		"""End at the first external script. Invalid cyclic declarations cannot trap the scanner."""
		current: LocalClass | str | None = self
		seen: set[LocalClass] = set()
		while isinstance(current, LocalClass) and current not in seen:
			yield current
			seen.add(current)
			current = current.base
		if isinstance(current, str) and current:
			yield current

	def declaring_class(self, name: str) -> LocalClass | str:
		"""A nearer project declaration always shadows the framework base."""
		for current in self.lineage():
			if isinstance(current, str) or name in current.members:
				return current
		return ""


@dataclass(frozen=True)
class ParameterDefault:
	"""A GF origin that applies only if the caller omits the argument."""

	origin: str


_FrozenArgument = tuple[SourceToken, ...]


@dataclass(frozen=True)
class CapturedMethod:
	"""A local Callable retains its receiver and outer-to-inner argument operations at capture."""

	name: str
	receiver: LocalClass | str
	operations: tuple[tuple[_FrozenArgument, ...] | int | Literal["callv"] | None, ...] = ()


@dataclass(frozen=True)
class CapturedCallback:
	"""A single return expression with its original parameter identities and lexical captures."""

	tokens: tuple[SourceToken, ...]


@dataclass(eq=False)
class CapturedContainer:
	"""A local literal can be read until a write or an opaque consumer invalidates its contents."""

	tokens: tuple[SourceToken, ...]
	known: bool = True


# Only immutable string constants retain their token. A string-valued variable can change between calls.
Binding = str | LocalClass | SourceToken | ParameterDefault | CapturedMethod | CapturedCallback | CapturedContainer | None
NODE = LocalClass(node=True)
# Sorted Godot 4.7 ClassDB Node hierarchy, including built-in editor nodes. Verified in the engine suite.
NODE_TYPES = frozenset(Path(__file__).with_name("native_nodes.txt").read_text(encoding="utf-8").splitlines())


@dataclass
class _Setter:
	parameter: str
	body: list[Statement]
	lookup: Callable[[list[SourceToken], Scope], Binding]

	def writes(self, context: Scope, value: Binding) -> Iterator[tuple[str | None, Binding]]:
		"""Keep lexical shadows and self aliases even when a complex setter's effects are uncertain."""
		context.locals[self.parameter] = value
		blocks = [context]
		seen: set[str | None] = set()
		for stmt in self.body:
			while len(blocks) > 1 and blocks[-1].level > stmt.level:
				blocks.pop()
			if stmt.level > self.body[0].level and stmt.level > blocks[-1].level:
				blocks.append(Scope(context.owner, level=stmt.level, parent=blocks[-1]))
			scope, line = blocks[-1], stmt.tokens
			equal = assignment_position(line)
			if line[0].value in ("var", "const") and len(line) > 1:
				scope.locals[line[1].value] = self.lookup(line[equal + 1:], scope) if equal > 0 else ""
				continue
			if equal > 0:
				target = assignment_target(line[:equal], scope, self.lookup)
				expression = line[equal + 1:]
			elif write := property_write(line, parentheses(line), scope, self.lookup):
				target, expression = write
			else:
				continue
			if target == "":
				continue
			if target and equal == 1 and scope.has_local(target):
				scope.assign(target, self.lookup(line[equal + 1:], scope), explicit=False)
				continue
			if target not in seen:
				seen.add(target)
				stored = self.lookup(expression, scope) if len(self.body) == 1 else None
				yield target, stored or None


@dataclass
class _Getter:
	declaration: Scope
	tokens: list[SourceToken]
	lookup: Callable[[list[SourceToken], Scope], Binding]
	possible: list[list[SourceToken]]

	def read(self, scope: Scope) -> Binding:
		# Share results only within this single read. Cycles and long chains stay unresolved.
		cache = scope.getter_cache if scope.getter_cache is not None else {}
		key = id(self)
		if key in cache:
			return cache[key]
		if len(cache) >= 32:
			return None
		cache[key] = None
		# The getter sees current instance writes, never the caller's local shadows.
		context = scope.accessor_scope(self.declaration.owner)
		context.getter_cache = cache
		value = self.lookup(self.tokens, context)
		if value == "":
			# Unmodelled control flow or a helper can obscure a source. A getter by
			# itself supplies no such evidence (e.g. return state.players or 42).
			for expression in self.possible:
				candidate = self.lookup(expression, context)
				if candidate is None or isinstance(candidate, ParameterDefault) or (isinstance(candidate, str) and candidate):
					value = None
					break
		cache[key] = value
		return value


@dataclass(eq=False)
class Scope:
	"""Class declarations stay fixed. Each method tracks its own writes, separate from local shadows."""

	owner: LocalClass
	level: int = 0
	parent: Scope | None = None
	function_body: bool = False
	accessor_body: bool = False
	ends_in_jump: bool = False
	method: str = ""
	locals: dict[str, Binding] = field(default_factory=dict)
	writes: dict[str, Binding] = field(default_factory=dict)
	rebound: set[str] = field(default_factory=set)
	getter_cache: dict[int, Binding] | None = None
	match_subject: Binding = ""
	match_items: list[SourceToken] = field(default_factory=list)
	types: dict[str, LocalClass] = field(default_factory=dict)

	@property
	def class_body(self) -> bool:
		return self.parent is None or self.parent.owner is not self.owner

	def declaration(self, name: str) -> LocalClass | None:
		"""Search each lexical class and its bases before trying the enclosing class."""
		scope: Scope | None = self
		while scope is not None:
			if scope.class_body:
				owner = scope.owner.declaring_class(name)
				if isinstance(owner, LocalClass):
					return owner
			scope = scope.parent
		return None

	def _blocks(self) -> Iterator[Scope]:
		scope: Scope | None = self
		while scope is not None and not scope.class_body:
			yield scope
			scope = scope.parent

	def accessor_scope(self, owner: LocalClass) -> Scope:
		"""Accessors see instance writes and their own parameters, never caller locals."""
		parent = self
		while not parent.class_body:
			assert parent.parent is not None
			parent = parent.parent
		context = Scope(owner, parent=parent if parent.owner is owner else Scope(owner))
		for block in reversed(list(self._blocks())):
			context.writes.update(block.writes)
		return context

	def member(self, name: str, declaration: LocalClass) -> Binding:
		for scope in self._blocks():
			if name in scope.writes:
				return scope.writes[name]
		if name in declaration.getters and not self.class_body:
			return declaration.getters[name].read(self)
		return declaration.members[name]

	def resolve(self, name: str) -> Binding:
		if name == "self":
			return self.owner.self_value
		for scope in self._blocks():
			if name in scope.locals:
				return scope.locals[name]
		owner = self.declaration(name)
		if owner is not None:
			return self.member(name, owner)
		return NODE if name in NODE_TYPES else name

	def declared_type(
		self, tokens: list[SourceToken], index: int, instance: Callable[[Binding], LocalClass | None],
	) -> LocalClass | None:
		if punct(tokens, index + 1, ":") and index + 2 < len(tokens) and tokens[index + 2].kind == "identifier":
			return instance(self.resolve(tokens[index + 2].value))
		return None

	def has_local(self, name: str) -> bool:
		return any(name in scope.locals for scope in self._blocks())

	def _local_write_scope(self, name: str) -> Scope | None:
		"""Materialize a captured local only on its first write in the innermost lambda."""
		capture: Scope | None = None
		for scope in self._blocks():
			if name in scope.locals:
				if capture is None:
					return scope
				capture.locals[name] = scope.locals[name]
				if name in scope.types:
					capture.types[name] = scope.types[name]
				return capture
			if scope.function_body and capture is None:
				capture = scope
		return None

	def assign(self, name: str | None, value: Binding, *, explicit: bool, setters: frozenset[str] = frozenset()) -> bool:
		"""Apply a write, reporting whether it reached a dynamic field of this instance."""
		if name is None:
			return True
		if self.class_body:
			return False
		local = None if explicit else self._local_write_scope(name)
		if local is not None:
			if local is not self:
				self.rebound.add(name)
				if name in local.types:
					self.types[name] = local.types[name]
			self.locals[name] = local.types.get(name, "") if value == "" else value
			return False
		owner = self.owner.declaring_class(name)
		if not isinstance(owner, LocalClass):
			return False
		dynamic = False
		if name in owner.setters:
			if name in setters or len(setters) >= 32:
				self.writes[name] = None
				return False
			storage: Binding = None
			for target, stored in owner.setters[name].writes(self.accessor_scope(owner), value):
				if target == name:
					storage = stored
				else:
					dynamic |= self.assign(target, stored, explicit=True, setters=setters | {name})
			value = storage
		# An explicit getter determines the read. Its dependencies see the writes above.
		if name not in owner.getters:
			self.writes[name] = owner.types.get(name, "") if value == "" else value
		return dynamic

	def merge_into_parent(self) -> None:
		"""Join the final state of a possibly skipped suite, one lexical boundary at a time."""
		parent = self.parent
		if parent is None or parent.class_body or self.class_body or self.accessor_body or self.ends_in_jump:
			return
		# Lambdas copy captured locals but still share their instance with the enclosing method.
		if not self.function_body:
			for name in self.rebound:
				parent.assign(name, join_bindings(parent.resolve(name), self.locals[name]), explicit=False)
		for name, value in self.writes.items():
			owner = self.owner.declaring_class(name)
			if isinstance(owner, LocalClass):
				parent.writes[name] = join_bindings(parent.member(name, owner), value)


def join_bindings(before: Binding, after: Binding) -> Binding:
	"""Keep project provenance even when control flow loses the exact instance."""
	if before == after:
		return before
	# A nonlocal base, a catalog symbol or an unresolved value can still lead to a GF call.
	# Project objects may also expose GF fields. Preserve those names for a later read.
	merged = LocalClass()
	for branch in (before, after):
		if branch == "":
			continue
		if not isinstance(branch, LocalClass):
			return None
		for base in branch.lineage():
			if isinstance(base, str) or base.base is None:
				return None
			merged.node |= base.node
			for member, value in base.members.items():
				if value != "" and not isinstance(value, SourceToken):
					merged.members[member] = None
				else:
					merged.members.setdefault(member, "")
	return merged


@dataclass
class Statement:
	level: int
	tokens: list[SourceToken]
	pattern: bool = False
	child: LocalClass | None = None
	method: str | None = None  # None for a block, empty for an anonymous function.
	callback_call: list[SourceToken] | None = None
	in_loop: bool = False


def punct(tokens: list[SourceToken], i: int, value: str) -> bool:
	return 0 <= i < len(tokens) and tokens[i].kind == "punctuation" and tokens[i].value == value


def _logical_lines(lines: list[str], tokens: list[SourceToken]) -> Iterator[tuple[int, list[SourceToken]]]:
	"""Keep an entire suite header and its inline body together, including semicolons."""
	start = depth = 0
	for i, token in enumerate(tokens):
		if i and not depth and token.line_break:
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


def parentheses(tokens: list[SourceToken]) -> dict[int, int]:
	"""Match calls and groups once, including nested optional arguments."""
	stack: list[int] = []
	groups: dict[int, int] = {}
	for i, token in enumerate(tokens):
		if punct(tokens, i, "("):
			stack.append(i)
		elif punct(tokens, i, ")") and stack:
			left = stack.pop()
			groups[left] = i
			groups[i] = left
	return groups


def grouping(tokens: list[SourceToken], left: int) -> bool:
	"""Only the lexer decides whether a left parenthesis continues a preceding value."""
	return not tokens[left].call_open


def ungroup(
	tokens: list[SourceToken], groups: dict[int, int], start: int, end: int,
) -> tuple[int, int]:
	"""Strip only parentheses enclosing the complete expression within [start, end)."""
	while punct(tokens, start, "(") and groups.get(start) == end - 1:
		start += 1
		end -= 1
	return start, end


def literal_token(tokens: list[SourceToken], start: int) -> tuple[SourceToken, int] | None:
	"""Return a string atom and the next position. Raw strings include a separate r token."""
	if start + 1 < len(tokens) and tokens[start + 1].raw and tokens[start].value == "r":
		start += 1
	if start < len(tokens) and tokens[start].kind == "string":
		return tokens[start], start + 1
	return None


def receiver_bounds(tokens: list[SourceToken], groups: dict[int, int], start: int, end: int) -> tuple[int, int]:
	"""Include grouping parentheses but never absorb a function call."""
	while start:
		if groups.get(start - 1) == end and grouping(tokens, start - 1):
			start -= 1
			end += 1
		elif tokens[start - 1].kind == "identifier" and tokens[start - 1].value == "await":
			# Awaiting an ordinary, already resolved value preserves its identity.
			start -= 1
		else:
			break
	return start, end


@dataclass(frozen=True)
class NodePath:
	"""Dictionary identity preserves dots and subnames. Only navigation ignores current-node segments."""

	absolute: bool
	names: tuple[str, ...]
	subnames: tuple[str, ...]

	@classmethod
	def parse(cls, value: str) -> NodePath | None:
		if "::" in value:
			return None
		path, *subs = value.removesuffix(":").split(":")
		return cls(path.startswith("/"), tuple(filter(None, path.split("/"))), tuple(subs))

	@property
	def text(self) -> str:
		path = ("/" if self.absolute else "") + "/".join(self.names)
		return ":".join((path, *self.subnames))

	@property
	def navigation(self) -> tuple[str, ...]:
		return tuple(part for part in self.names if part != ".")

	@property
	def current(self) -> bool:
		return not self.absolute and bool(self.text) and not self.navigation


def _path_token(literal: SourceToken) -> SourceToken | None:
	path = NodePath.parse(literal.value)
	return replace(literal, kind="node_path", value=path.text) if path is not None else None


def string_expression(
	tokens: list[SourceToken], groups: dict[int, int], start: int, resolve: Callable[[str], Binding],
	*, allow_constants: bool = True, allow_node_path: bool = True, allow_sigils: bool = True,
) -> tuple[SourceToken, int] | None:
	"""Read one static string expression and its exact end without evaluating project code."""
	left = start
	wrappers: list[int] = []
	while left < len(tokens):
		if punct(tokens, left, "("):
			wrappers.append(left)
			left += 1
		elif (
			tokens[left].kind == "identifier" and tokens[left].value in ("NodePath", "String", "StringName")
			and (allow_node_path or tokens[left].value != "NodePath") and punct(tokens, left + 1, "(")
		):
			wrappers.append(left + 1)
			left += 2
		else:
			break
	path_literal = allow_sigils and allow_node_path and punct(tokens, left, "^")
	if path_literal or (allow_sigils and punct(tokens, left, "&")):
		left += 1
	atom = literal_token(tokens, left)
	if atom is not None:
		literal, end = atom
	elif allow_constants and left < len(tokens) and tokens[left].kind == "identifier":
		constant = resolve(tokens[left].value)
		end = left + 1
		if isinstance(constant, LocalClass):
			# An owner can be grouped before a qualified constant, e.g. ((self).PATH).
			while wrappers and groups.get(wrappers[-1]) == end and grouping(tokens, wrappers[-1]):
				wrappers.pop()
				end += 1
			if not punct(tokens, end, ".") or end + 1 >= len(tokens) or tokens[end + 1].kind != "identifier":
				return None
			member = tokens[end + 1].value
			owner = constant.declaring_class(member)
			if not isinstance(owner, LocalClass) or member not in owner.constants:
				return None
			constant = owner.members[member]
			end += 2
		if not isinstance(constant, SourceToken):
			return None
		literal = constant
	else:
		return None
	if path_literal:
		literal = _path_token(literal)
		if literal is None:
			return None
	for opening in reversed(wrappers):
		close = groups.get(opening)
		if close == end + 1 and punct(tokens, end, ",") and not grouping(tokens, opening):
			end += 1
		if close != end:
			return None
		if not grouping(tokens, opening):
			if tokens[opening - 1].value == "NodePath":
				literal = _path_token(literal)
				if literal is None:
					return None
			elif literal.kind == "node_path":
				literal = replace(literal, kind="string")
		end += 1
	if not allow_node_path and literal.kind == "node_path":
		return None
	return literal, end


def constant_type(tokens: list[SourceToken], name: int) -> str:
	"""An explicit type can convert a string constant to a NodePath or back."""
	if punct(tokens, name + 1, ":") and name + 2 < len(tokens) and tokens[name + 2].kind == "identifier":
		return tokens[name + 2].value
	return ""


def string_constant(
	tokens: list[SourceToken], groups: dict[int, int], start: int, scope: Scope, declared: str,
) -> SourceToken | None:
	"""Retain a literal only if it accounts for the entire initializer."""
	atom = string_expression(tokens, groups, start, scope.resolve)
	if not atom or atom[1] != len(tokens):
		return None
	literal = atom[0]
	if declared == "NodePath":
		return _path_token(literal)
	if declared in ("String", "StringName"):
		return replace(literal, kind="string")
	return literal


def _block_pattern(blocks: list[tuple[int, bool]], indent: int, first: SourceToken) -> bool:
	"""Track match patterns separately for each indentation context."""
	while blocks and blocks[-1][0] >= indent:
		blocks.pop()
	pattern = bool(blocks and blocks[-1][1])
	blocks.append((indent, not pattern and first.value == "match"))
	return pattern


@dataclass
class _Lambda:
	"""An argument lambda re-enables significant newlines inside its enclosing expression."""

	depth: int
	parent_level: int
	blocks: list[tuple[int, bool]] = field(default_factory=list)


def _split(
	level: int, line: list[SourceToken], pattern: bool, lines: list[str], *, callbacks: bool,
) -> Iterator[Statement]:
	"""Keep physical blocks inside lambdas, and finish inline bodies at their own delimiter."""
	start = depth = 0
	header = -1
	method: str | None = None
	suites = _inline_returns(line) if callbacks else {}
	callback_call = None
	lambdas: list[_Lambda] = []
	for n, token in enumerate(line):
		at_body = bool(lambdas and depth == lambdas[-1].depth)
		if at_body and token.line_break:
			if start < n:
				yield Statement(level, line[start:n])
			start = n
			body = lambdas[-1]
			source = lines[token.line - 1]
			indent = len(source) - len(source.lstrip(" \t"))
			pattern = _block_pattern(body.blocks, indent, token)
			# Leave the intermediate level available for an inline suite after a colon.
			level = body.parent_level + 2 * len(body.blocks)
		if token.kind == "identifier" and token.value == "func":
			header = depth
			callback_call = suites.get(n)
			method = line[n + 1].value if n + 1 < len(line) and line[n + 1].kind == "identifier" else ""
		elif n == start and (pattern or (token.kind == "identifier" and token.value in (
			"if", "elif", "else", "while", "for", "match", "class", "set", "get",
		))):
			header = depth
		if token.kind != "punctuation":
			continue
		value = token.value
		if at_body and (value in (")", "]", "}") or (value == "," and not pattern)):
			if start < n:
				yield Statement(level, line[start:n])
			start = n
			while lambdas and lambdas[-1].depth == depth:
				level = lambdas.pop().parent_level
		if value in ("(", "[", "{"):
			depth += 1
		elif value in (")", "]", "}"):
			depth = max(0, depth - 1)
		elif value == ":" and header == depth:
			# The first colon in "for item: Type in values:" belongs to the binding.
			if n == start + 2 and line[start].value == "for" and line[start + 1].kind == "identifier":
				continue
			yield Statement(level, line[start:n + 1], pattern, method=method, callback_call=callback_call)
			callback_call = None
			# A local function at the current delimiter uses the existing indentation stack.
			if method is not None and depth and not at_body:
				lambdas.append(_Lambda(depth, level))
			level += 1
			start, header, pattern, method = n + 1, -1, False, None
		elif value == ";" and depth == (lambdas[-1].depth if lambdas else 0):
			if start < n:
				yield Statement(level, line[start:n])
			start = n + 1
	if start < len(line):
		yield Statement(level, line[start:])


def _entries(tokens: list[SourceToken], left: int) -> Iterator[int]:
	for n in _level(tokens, left + 1):
		if tokens[n].kind == "identifier" and (n == left + 1 or punct(tokens, n - 1, ",")):
			yield n


def _enum_keys(tokens: list[SourceToken]) -> Iterator[int]:
	if tokens[0].value == "enum" and punct(tokens, 1, "{"):
		yield from _entries(tokens, 1)


_Field = tuple[LocalClass, str]


def _postfix_pairs(tokens: list[SourceToken]) -> dict[int, int]:
	openings: list[int] = []
	pairs: dict[int, int] = {}
	for i, token in enumerate(tokens):
		if token.kind == "punctuation":
			if token.value in ("(", "[", "{"):
				openings.append(i)
			elif token.value in (")", "]", "}") and openings:
				pairs[i] = openings.pop()
	return pairs


def _receiver_start(tokens: list[SourceToken], pairs: dict[int, int], end: int) -> int:
	"""Walk one postfix chain backwards, skipping grouped operands, arguments and subscripts."""
	start = end
	while start:
		start -= 1
		if start in pairs:
			start = pairs[start]
			if tokens[start].call_open or tokens[start].subscript_open:
				continue
		if punct(tokens, start - 1, "$") or punct(tokens, start - 1, "%"):
			start -= 1
		if not punct(tokens, start - 1, "."):
			break
		start -= 1
	return start


NODE_RESOURCE_LOOKUP = "get_node_and_resource"
NODE_LOOKUPS = frozenset({"get_node", "get_node_or_null", NODE_RESOURCE_LOOKUP})


@dataclass(frozen=True)
class ArrayCallback:
	"""Index of the Callable, origins of its parameters and shape of the native result."""

	argument: int
	parameters: tuple[str, ...]
	result: str = "scalar"
	visits: str = "all"


ARRAY_CALLBACKS = {
	"any": ArrayCallback(0, ("item",), visits="first"),
	"all": ArrayCallback(0, ("item",), visits="first"),
	"find_custom": ArrayCallback(0, ("item",), visits="first"),
	"rfind_custom": ArrayCallback(0, ("item",), visits="first"),
	"filter": ArrayCallback(0, ("item",), "filter"),
	"map": ArrayCallback(0, ("item",), "map"),
	"reduce": ArrayCallback(0, ("accumulator", "item"), "fold"),
	"sort_custom": ArrayCallback(0, ("item", "item"), visits="comparison"),
	"bsearch_custom": ArrayCallback(1, ("item", "key"), visits="comparison"),
}

# The result carries no element. The Callable may still receive one or more elements.
NO_ELEMENT = frozenset("""
	append append_array assign bsearch clear count erase fill find
	get_typed_builtin get_typed_class_name get_typed_script get_typed_key_builtin get_typed_key_class_name
	get_typed_key_script get_typed_value_builtin get_typed_value_class_name get_typed_value_script has has_all
	hash insert is_empty is_read_only is_same_typed is_same_typed_key is_same_typed_value is_typed is_typed_key
	is_typed_value make_read_only merge recursive_equal remove_at resize reverse rfind set shuffle size sort
""".split()) | {name for name, rule in ARRAY_CALLBACKS.items() if rule.result == "scalar"}


# One argument can be separated from its neighbour by an entire bind/call chain.
# Keep spans in source coordinates so nested calls can be rendered inside out.
_Arguments = tuple[tuple[int, int], ...]


def argument_spans(tokens: list[SourceToken], left: int, end: int) -> _Arguments:
	items = []
	for i in _level(tokens, left):
		if i >= end:
			break
		if punct(tokens, i, ","):
			items.append((left, i))
			left = i + 1
	if left < end:
		items.append((left, end))
	return tuple(items)


def integer_literal(tokens: list[SourceToken], start: int, end: int) -> int | None:
	"""The same bounded integer literal is valid for a collection key or an argument count."""
	negative = punct(tokens, start, "-")
	number = start + int(negative or punct(tokens, start, "+"))
	if number + 1 == end and tokens[number].kind == "integer":
		text = tokens[number].value.replace("_", "").lower()
		if punct(tokens, start, "+") and text.startswith(("0x", "0b")):
			return None
		if len(text) <= 66:
			value = int(text, 0 if text.startswith(("0x", "0b")) else 10)
			value = -value if negative else value
			if -(1 << 63) <= value < (1 << 63):
				return value
	return None


def _argument_vector(
	tokens: list[SourceToken], groups: dict[int, int], args: _Arguments,
) -> _Arguments | None:
	"""A vector dispatch unpacks exactly one complete Array expression."""
	if len(args) != 1:
		return None
	left, end = ungroup(tokens, groups, *args[0])
	while end >= left + 3 and tokens[end - 2].value == "as" and tokens[end - 1].value in ("Array", "Variant"):
		left, end = ungroup(tokens, groups, left, end - 2)
	if not punct(tokens, left, "[") or groups.get(left) != end - 1:
		return None
	return argument_spans(tokens, left + 1, end - 1)


@dataclass(frozen=True)
class _Invocation:
	"""One immediate invocation before any receiver or policy decisions."""

	start: int
	target: tuple[int, int]
	opening: int
	stop: int
	inputs: tuple[tuple[int, int], ...]
	discarded: _Arguments
	arguments: _Arguments | None
	dispatch: bool
	unknown: bool


_Dispatch = Callable[[list[SourceToken]], str | CapturedMethod]


def _constructor_open(tokens: list[SourceToken], groups: dict[int, int], left: int, end: int) -> int | None:
	"""Find a complete Callable(...) or Callable.create(...) receiver."""
	if left >= end or tokens[left].value != "Callable":
		return None
	opening = left + 1
	if punct(tokens, opening, ".") and opening + 1 < end and tokens[opening + 1].value == "create":
		opening += 2
	return opening if punct(tokens, opening, "(") and groups.get(opening) == end - 1 else None


_T = TypeVar("_T")


def _apply_arguments(
	args: tuple[_T, ...] | None, operation: tuple[_T, ...] | int | None, discarded: list[_T],
) -> tuple[_T, ...] | None:
	"""Each bind appends to the current vector. Unbind removes from that same vector."""
	if args is None or operation is None:
		return None
	if isinstance(operation, tuple):
		return args + operation
	if not 0 <= operation <= len(args):
		return None
	if operation:
		discarded.extend(args[-operation:])
		return args[:-operation]
	return args


def _callable_operand(
	tokens: list[SourceToken], pairs: dict[int, int], groups: dict[int, int], left: int, end: int,
) -> tuple[int, int, list[tuple[int, int, _Arguments | int | None]]]:
	"""Unwrap the same casts, copies and ordered argument transforms for captures and calls."""
	operations: list[tuple[int, int, _Arguments | int | None]] = []
	left, end = ungroup(tokens, groups, left, end)
	while left < end:
		if end >= left + 3 and tokens[end - 2].value == "as" and tokens[end - 1].value == "Callable":
			left, end = ungroup(tokens, groups, left, end - 2)
			continue
		if _constructor_open(tokens, groups, left, end) == left + 1:
			operands = argument_spans(tokens, left + 2, end - 1)
			if len(operands) == 1:
				left, end = ungroup(tokens, groups, *operands[0])
				continue
		bound = pairs.get(end - 1, -1)
		if bound < left + 3 or not punct(tokens, bound - 2, ".") or tokens[bound - 1].value not in ("bind", "bindv", "unbind"):
			break
		operands = argument_spans(tokens, bound + 1, end - 1)
		method = tokens[bound - 1].value
		operation: _Arguments | int | None
		if method == "unbind":
			operation = integer_literal(tokens, *ungroup(tokens, groups, *operands[0])) if len(operands) == 1 else None
		else:
			operation = _argument_vector(tokens, groups, operands) if method == "bindv" else operands
		operations.append((bound + 1, end - 1, operation))
		left, end = ungroup(tokens, groups, left, bound - 2)
	return left, end, operations


@dataclass(frozen=True)
class CapturedName(SourceToken):
	binding: Binding = ""


def _capture_names(tokens: list[SourceToken], start: int, scope: Scope) -> list[SourceToken]:
	frozen = []
	for i in range(start, len(tokens)):
		token = tokens[i]
		if (
			token.kind == "identifier" and not isinstance(token, CapturedName)
			and not punct(tokens, i - 1, ".") and scope.has_local(token.value)
		):
			token = CapturedName(token.kind, token.value, token.line, binding=scope.resolve(token.value))
		frozen.append(token)
	return frozen


def _capture_callback(tokens: list[SourceToken], start: int, scope: Scope) -> CapturedCallback:
	frozen = _capture_names(tokens, start, scope)
	if frozen[0].kind == "inline_lambda":
		line = frozen[0].line
		frozen = [SourceToken("punctuation", "(", line), *frozen, SourceToken("punctuation", ")", line)]
	return CapturedCallback(tuple(frozen))


def local_container(tokens: list[SourceToken], start: int, scope: Scope) -> CapturedContainer | None:
	"""Share a literal's source spans, never expand calls that constructed its elements."""
	if start >= len(tokens) or tokens[start].value not in ("[", "{") or tokens[-1].value not in ("]", "}"):
		return None
	if _postfix_pairs(tokens).get(len(tokens) - 1) != start or any(
		tokens[i].call_open and tokens[i - 1].value not in ("bind", "bindv", "unbind", "Callable")
		for i in range(start + 1, len(tokens))
	):
		return None
	return CapturedContainer(tuple(_capture_names(tokens, start, scope)))


def container_reads(tokens: list[SourceToken], scope: Scope) -> list[SourceToken]:
	"""Feed reads back to the ordinary selection rules. Do not assume a mutable alias stays constant."""
	if scope.class_body:
		return tokens
	result: list[SourceToken] = []
	last = 0
	assignment = None
	for i, token in enumerate(tokens[:-1]):
		if token.kind != "identifier":
			continue
		vector = i >= 2 and tokens[i - 1].call_open and tokens[i - 2].value in ("callv", "bindv")
		if not vector and tokens[i + 1].value not in (".", "["):
			continue
		if punct(tokens, i - 1, ".") or not scope.has_local(token.value):
			continue
		binding = token.binding if isinstance(token, CapturedName) else scope.resolve(token.value)
		if not isinstance(binding, CapturedContainer) or not binding.known:
			continue
		if assignment is None:
			assignment = assignment_position(tokens)
		if i < assignment or (
			punct(tokens, i + 1, ".") and punct(tokens, i + 3, "(")
			and tokens[i + 2].value not in ("get", "front", "back", "pick_random", "duplicate", "slice", "values")
		):
			binding.known = False
			continue
		result.extend(tokens[last:i])
		result.extend(replace(t, line=token.line) for t in binding.tokens)
		last = i + 1
	return result + tokens[last:] if last else tokens


def captured_method(
	tokens: list[SourceToken], start: int, scope: Scope, resolve: Callable[[list[SourceToken], Scope], Binding],
) -> CapturedMethod | CapturedCallback | None:
	"""Resolve a complete local Callable, without re-evaluating its receiver or inputs on use."""
	if start < len(tokens) and tokens[start].kind == "inline_lambda":
		return _capture_callback(tokens, start, scope)
	if start >= len(tokens) or tokens[-1].value not in (")", "Callable", "call", "callv"):
		# A bare method or alias is already resolved by the ordinary access walk.
		return None
	pairs = _postfix_pairs(tokens)
	groups = {left: end for end, left in pairs.items()}
	left, end, layers = _callable_operand(tokens, pairs, groups, start, len(tokens))
	if left >= end:
		return None
	if tokens[left].kind == "inline_lambda":
		return _capture_callback(tokens, start, scope)
	if end == left + 1:
		alias = tokens[left].binding if isinstance(tokens[left], CapturedName) else scope.resolve(tokens[left].value)
	elif layers:
		# Resolve only the strictly smaller operand, before freezing its bound inputs.
		alias = resolve(tokens[left:end], scope)
	else:
		alias = None
	if isinstance(alias, CapturedCallback):
		outer = tokens[start:left] + list(alias.tokens) + tokens[end:]
		return _capture_callback(outer, 0, scope)
	constructor = _callable_member(tokens, groups, left, end, scope)
	if constructor:
		first, comma, method = constructor
	elif end >= left + 3 and punct(tokens, end - 2, ".") and tokens[end - 1].value in ("call", "callv"):
		first, comma, method = left, end - 2, tokens[end - 1].value
	else:
		first = comma = left
		method = tokens[end - 1].value
	if first < comma and method not in NODE_LOOKUPS:
		receiver = resolve(tokens[first:comma], scope)
		if method in ("call", "callv") and isinstance(receiver, CapturedCallback):
			line = tokens[left].line
			suffix = [SourceToken("punctuation", ".", line), SourceToken("identifier", method, line)]
			return _capture_callback([*tokens[start:left], *receiver.tokens, *suffix, *tokens[end:]], 0, scope)
		if method in ("call", "callv") and isinstance(receiver, CapturedMethod):
			# Callable.callv unpacks the vector before the wrapped Callable's own binds.
			lookup = receiver if method == "call" else replace(receiver, operations=("callv", *receiver.operations))
		elif isinstance(receiver, (LocalClass, str)) and receiver:
			lookup = CapturedMethod(method, receiver)
		else:
			return None
	elif constructor:
		line = tokens[left].line
		target = [
			SourceToken("punctuation", "(", line), *tokens[first:comma], SourceToken("punctuation", ")", line),
			SourceToken("punctuation", ".", line), SourceToken("identifier", method, line),
		]
		lookup = resolve(target, scope)
	elif method in NODE_LOOKUPS or layers or (end == left + 1 and isinstance(scope.resolve(tokens[left].value), CapturedMethod)):
		lookup = resolve(tokens[left:end], scope)
	else:
		return None
	if not isinstance(lookup, CapturedMethod):
		return None

	def freeze(first: int, last: int) -> _FrozenArgument:
		literal = string_expression(tokens, groups, first, scope.resolve)
		if literal and literal[1] == last:
			return (replace(literal[0], kind="string"),)
		# A later Object.callv may unpack a bound literal vector. Freeze its values
		# now, retaining one opaque slot for each non-constant expression.
		vector = _argument_vector(tokens, groups, ((first, last),))
		line = tokens[first].line
		if vector is None:
			return (SourceToken("opaque", "", line),)
		items = [SourceToken("punctuation", "[", line)]
		for a, b in vector:
			if len(items) > 1:
				items.append(SourceToken("punctuation", ",", line))
			item = string_expression(tokens, groups, a, scope.resolve)
			items.append(replace(item[0], kind="string") if item and item[1] == b else SourceToken("opaque", "", line))
		return (*items, SourceToken("punctuation", "]", line))

	operations = tuple(
		tuple(freeze(*span) for span in operation) if isinstance(operation, tuple) else operation
		for _, _, operation in layers
	)
	return replace(lookup, operations=operations + lookup.operations)


def _invocation(
	tokens: list[SourceToken], pairs: dict[int, int], groups: dict[int, int], opening: int,
	dispatch: Callable[[int, int], str | CapturedMethod], scope: Scope,
) -> _Invocation | None:
	"""Peel one complete Callable operation at a time, from the invocation to its target."""
	def receiver_kind(left: int, end: int) -> str:
		# Check the full target first. Even a key named "call" can hold an Object.
		while left < end:
			base, stop, _ = _callable_operand(tokens, pairs, groups, left, end)
			if base < stop and tokens[base].kind == "inline_lambda":
				return "method"
			if (base, stop) != (left, end) or _constructor_open(tokens, groups, left, end) is not None:
				return "method"
			kind = dispatch(left, end)
			if isinstance(kind, CapturedMethod):
				return "method"
			if kind:
				return kind
			if end < left + 3 or not punct(tokens, end - 2, ".") or tokens[end - 1].value not in ("call", "callv"):
				break
			left, end = ungroup(tokens, groups, left, end - 2)
		return ""

	start = _receiver_start(tokens, pairs, opening)
	left, end = ungroup(tokens, groups, start, opening)
	stop = groups[opening]
	inputs = [(opening + 1, stop)]
	args: _Arguments | None = argument_spans(tokens, opening + 1, stop)
	discarded: list[tuple[int, int]] = []
	dispatched = unknown = False
	while left < end:
		left, end, layers = _callable_operand(tokens, pairs, groups, left, end)
		for first, last, operation in layers:
			inputs.append((first, last))
			args = _apply_arguments(args, operation, discarded)
		if left >= end:
			break
		constructor = _callable_member(tokens, groups, left, end, scope)
		if constructor is not None:
			first, comma, method = constructor
			receiver, stop_at = ungroup(tokens, groups, first, comma)
		elif end >= left + 3 and punct(tokens, end - 2, "."):
			method = tokens[end - 1].value
			receiver, stop_at = ungroup(tokens, groups, left, end - 2)
		else:
			break
		if method not in ("call", "callv") or receiver >= stop_at:
			break
		kind = receiver_kind(receiver, stop_at)
		if kind != "method":
			unknown = kind != "object"
			break
		dispatched = True
		if method == "callv" and args is not None:
			args = _argument_vector(tokens, groups, args)
		left, end = receiver, stop_at
	if left >= end or (tokens[left].kind != "inline_lambda" and _receiver_start(tokens, pairs, end) != left):
		return None
	return _Invocation(start, (left, end), opening, stop, tuple(inputs), tuple(discarded), args, dispatched, unknown)


def _callable_member(
	tokens: list[SourceToken], groups: dict[int, int], left: int, end: int, scope: Scope,
) -> tuple[int, int, str] | None:
	"""A dynamic method remains an Object.call access."""
	opening = _constructor_open(tokens, groups, left, end)
	if opening is None:
		return None
	last = end - 1 - int(punct(tokens, end - 2, ","))
	comma = next((i for i in _level(tokens, opening + 1) if punct(tokens, i, ",")), last)
	if comma + 1 >= last:
		return None
	return opening + 1, comma, _method_name(tokens, groups, scope, comma + 1, last)


def _method_name(tokens: list[SourceToken], groups: dict[int, int], scope: Scope, first: int, last: int) -> str:
	name = string_expression(tokens, groups, first, scope.resolve, allow_node_path=False)
	return name[0].value if name and name[1] == last else ""


def object_member(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope,
	method: str, arguments: _Arguments | None,
) -> tuple[str, _Arguments | None] | None:
	"""Object forwarding consumes a name before unpacking any callv vector."""
	target = None
	while arguments and method in ("call", "callv"):
		name = _method_name(tokens, groups, scope, *arguments[0])
		if not name:
			break
		arguments = arguments[1:]
		if method == "callv":
			arguments = _argument_vector(tokens, groups, arguments)
		method = name
		target = method, arguments
	return target


def _callback_defaults(
	tokens: list[SourceToken], groups: dict[int, int], start: int, supplied: int,
) -> _Arguments | None:
	"""Only missing trailing arguments use defaults, after all bind/unbind operations."""
	close = groups.get(start + 1)
	if close is None:
		return None
	params = argument_spans(tokens, start + 2, close)
	if supplied > len(params):
		return None
	defaults = []
	for first, last in params[supplied:]:
		equal = next((i for i in _level(tokens, first) if i < last and punct(tokens, i, "=")), last)
		if equal + 1 >= last:
			return None
		defaults.append((equal + 1, last))
	return tuple(defaults)


def _project_return(
	expr: list[SourceToken], arguments: list[SourceToken], evaluated: list[list[SourceToken]] | None, limit: int,
) -> list[SourceToken]:
	"""The ordinary invocation walk has already applied all argument transforms."""
	groups = parentheses(expr)
	body = next((i + 1 for i, t in enumerate(expr) if t.value == "return" and t.kind == "identifier"), 0)
	if not body:
		return []
	params = [t.parameter_binding for t in expr[:body] if t.kind == "parameter"]
	values = [arguments[a:b] for a, b in argument_spans(arguments, 0, len(arguments))]
	defaults = _callback_defaults(expr, groups, 0, len(values))
	if defaults is None or len(params) != len(values) + len(defaults):
		return []
	values.extend(expr[a:b] for a, b in defaults)
	slots = dict(zip(params, values, strict=True))
	# Preserve the return expression for the ordinary member and selection walk.
	result = []
	for token in expr[body:]:
		if token.kind != "parameter" or token.parameter_binding not in slots:
			result.append(token)
			continue
		value = slots[token.parameter_binding]
		if len(value) == 1:
			result.extend(value)
		else:
			result.extend((SourceToken("punctuation", "(", token.line), *value, SourceToken("punctuation", ")", token.line)))
		# Repeated arguments in nested calls must not expand exponentially.
		# Keep the call for uncertain input selection when it outgrows the source.
		if len(result) > limit:
			return []
	if evaluated is not None:
		used = {t.parameter_binding for t in expr[body:] if t.kind == "parameter"}
		evaluated.extend(value for param, value in slots.items() if param not in used)
	return result


def immediate_calls(
	tokens: list[SourceToken], dispatch: _Dispatch, scope: Scope, *, callbacks_only: bool = False,
	evaluated: list[list[SourceToken]] | None = None,
) -> list[SourceToken]:
	"""Emit one ordinary call shape for node, member and collection resolution.

	All spans refer to the original stream, so nested invocations compose. Preserve unknown
	arguments for independent references, including when the argument vector is opaque.
	"""
	pairs = _postfix_pairs(tokens)
	groups = {left: end for end, left in pairs.items()}
	omit: set[int] = set()
	replacements: dict[int, SourceToken | tuple[SourceToken, ...]] = {}

	def render(start: int, end: int) -> list[SourceToken]:
		result: list[SourceToken] = []
		for i in range(start, end):
			if i not in omit:
				item = replacements.get(i, tokens[i])
				result.extend(item if isinstance(item, tuple) else (item,))
		return result

	resolved: dict[tuple[int, int], str | CapturedMethod] = {}

	def receiver(start: int, end: int) -> str | CapturedMethod:
		# Closing delimiters arrive inside out. Resolve against completed inner
		# calls, keeping all replacement spans in the original coordinate system.
		span = start, end
		if span not in resolved:
			resolved[span] = dispatch(render(start, end))
		return resolved[span]

	for opening in groups:
		if not tokens[opening].call_open or not opening:
			continue
		# Plain identifier calls already have the canonical shape.
		if tokens[opening - 1].kind in ("identifier", "inline_lambda") and tokens[opening - 1].value not in ("call", "callv"):
			continue
		call = _invocation(tokens, pairs, groups, opening, receiver, scope)
		if not call:
			continue
		left, end = call.target
		if callbacks_only and tokens[end - 1].value not in ARRAY_CALLBACKS:
			continue
		line = tokens[opening].line
		alias: Binding = ""
		constructor = _callable_member(tokens, groups, left, end, scope)
		inline = tokens[left].kind == "inline_lambda"
		if inline:
			if call.arguments is None:
				# Retain the original operands for conservative source selection.
				continue
		elif constructor:
			first, comma, method = constructor
			if forwarded := object_member(tokens, groups, scope, method, call.arguments):
				method, arguments = forwarded
				call = replace(call, arguments=arguments)
			# Keep the original receiver grouped. Never distribute a method over only
			# the last branch of a conditional expression.
			replacements[left] = SourceToken("punctuation", "(", tokens[left].line)
			omit.update(range(left + 1, first))
			replacements[comma] = SourceToken("punctuation", ")", line)
			if method:
				omit.update(range(comma + 1, end - 2))
				replacements[end - 2] = SourceToken("punctuation", ".", line)
				replacements[end - 1] = SourceToken("identifier", method, line)
			else:
				# Preserve the dynamic name expression itself as a separate argument.
				omit.update(range(end, call.opening + 1))
				replacements[comma] = (
					SourceToken("punctuation", ")", line), SourceToken("punctuation", ".", line),
					SourceToken("identifier", "call", line), SourceToken("punctuation", "(", line, call_open=True),
				)
				replacements[end - 1] = SourceToken("punctuation", ",", line)
		elif member := object_member(tokens, groups, scope, tokens[end - 1].value, call.arguments):
			name, arguments = member
			# Node paths can supply their own evidence. The native lookup still
			# requires a verified Node and rejects project overrides.
			if call.unknown and name not in NODE_LOOKUPS:
				continue
			target = replace(tokens[end - 1], value=name)
			if end == left + 1:
				if scope.declaration(tokens[left].value) is not None:
					continue
				# Implicit Object.call dispatches on this instance, even with a local name shadow.
				replacements[left] = (SourceToken("identifier", "self", line), SourceToken("punctuation", ".", line), target)
			else:
				replacements[end - 1] = target
			call = replace(call, arguments=arguments)
		elif call.unknown:
			continue
		elif call.dispatch:
			dispatched = "call" if call.arguments is not None else "callv"
			alias = receiver(left, end)
			if isinstance(alias, CapturedMethod):
				# Treat a selected method exactly like a local alias. Its receiver and binds
				# belong to the capture site, while other evaluated operands still count.
				if evaluated is not None and end > left + 1:
					evaluated.append(render(left, end))
				binding = CapturedName("identifier", tokens[left].value, line, binding=alias)
				target = SourceToken("identifier", alias.name or "call", line, dispatch=dispatched)
				replacements[left] = (binding, SourceToken("punctuation", ".", line), target)
				omit.discard(left)  # The operand may itself be a projected return.
				omit.update(range(left + 1, end))
			elif tokens[end - 1].kind == "identifier":
				replacements[end - 1] = replace(tokens[end - 1], dispatch=dispatched)
			else:
				continue
		elif tokens[end - 1].kind != "identifier":
			continue
		# Materialize before omitting the bind wrappers that contain these spans.
		arguments: list[SourceToken] = []
		effective: tuple[tuple[int, int] | _FrozenArgument, ...] | None = call.arguments
		dropped: list[tuple[int, int] | _FrozenArgument] = list(call.discarded)
		if isinstance(alias, CapturedMethod):
			for operation in alias.operations:
				if operation != "callv":
					effective = _apply_arguments(effective, operation, dropped)
				elif effective is None or len(effective) != 1:
					effective = None
				elif isinstance(effective[0][0], int):
					effective = _argument_vector(tokens, groups, effective)
				else:
					vector = list(effective[0])
					vector_groups = {a: b for b, a in _postfix_pairs(vector).items()}
					spans = _argument_vector(vector, vector_groups, ((0, len(vector)),))
					effective = tuple(tuple(vector[a:b]) for a, b in spans) if spans is not None else None
			if not alias.name and effective is not None:
				effective = ((SourceToken("opaque", "", line),), *effective)
		if effective is not None:
			# Dropped call-site arguments still execute. Bound expressions were scanned at capture.
			if evaluated is not None:
				evaluated.extend(render(*span) for span in dropped if isinstance(span[0], int))
			for item in effective:
				if arguments:
					arguments.append(SourceToken("punctuation", ",", line))
				if isinstance(item[0], int):
					arguments.extend(render(*item))
				else:
					arguments.extend(replace(t, line=line) for t in item)
		else:
			# Keep opaque inputs visible to the independent reference scan.
			arguments.append(SourceToken("opaque", "", line))
			for first, last in call.inputs:
				if first < last:
					if len(arguments) > 1:
						arguments.append(SourceToken("punctuation", ",", line))
					arguments.extend(render(first, last))
		if isinstance(alias, CapturedMethod) and alias.name in ("call", "callv"):
			spans = argument_spans(arguments, 0, len(arguments))
			arg_groups = {first: last for last, first in _postfix_pairs(arguments).items()}
			if forwarded := object_member(arguments, arg_groups, scope, alias.name, spans):
				name, forwarded_args = forwarded
				replacements[left] = (
					binding, SourceToken("punctuation", ".", line), replace(target, value=name),
				)
				unpacked: list[SourceToken] = []
				if forwarded_args is None:
					unpacked = [SourceToken("opaque", "", line), *arguments]
				else:
					for first, last in forwarded_args:
						if unpacked:
							unpacked.append(SourceToken("punctuation", ",", line))
						unpacked.extend(arguments[first:last])
				arguments = unpacked
		if inline:
			body = _project_return(tokens[left:end], arguments, evaluated, len(tokens))
			if not body:
				continue
			# Keep the entire result grouped for chained accesses.
			omit.update(range(call.start, call.stop))
			replacements[call.stop] = (
				SourceToken("punctuation", "(", line), *(replace(t, line=line) for t in body), tokens[call.stop],
			)
			continue
		omit.update(range(call.start, left))
		omit.update(range(end, call.stop))
		# A dynamic constructor already supplies the opening and method argument.
		if constructor and not method:
			replacements[call.stop] = (*arguments, tokens[call.stop])
		else:
			replacements[call.stop] = (tokens[call.opening], *arguments, tokens[call.stop])
	return render(0, len(tokens))


def node_result_arrays(tokens: list[SourceToken]) -> list[SourceToken]:
	"""Represent the node, resource and remaining path as three slots before resolving selections.

	The original lookup (including its receiver) stays in slot zero so the usual native
	method, shadowing and NodePath checks apply. Neither other slot is the node.
	"""
	if not any(t.kind == "identifier" and t.value == NODE_RESOURCE_LOOKUP for t in tokens):
		return tokens
	pairs = _postfix_pairs(tokens)
	opens: dict[int, int] = {}
	ends: set[int] = set()
	for end, left in pairs.items():
		if not left or tokens[left - 1].value != NODE_RESOURCE_LOOKUP or not punct(tokens, left, "("):
			continue
		if left >= 2 and tokens[left - 2].value == "func":
			continue
		start = _receiver_start(tokens, pairs, left)
		opens[start] = opens.get(start, 0) + 1
		ends.add(end)
	projected: list[SourceToken] = []
	for i, token in enumerate(tokens):
		projected.extend([SourceToken("punctuation", "[", token.line)] * opens.get(i, 0))
		projected.append(token)
		if i in ends:
			other = SourceToken("opaque", "", token.line)
			comma = SourceToken("punctuation", ",", token.line)
			projected.extend((comma, other, comma, other, SourceToken("punctuation", "]", token.line)))
	return projected


def callback_operand(
	tokens: list[SourceToken], pairs: dict[int, int], groups: dict[int, int], rule: ArrayCallback, span: tuple[int, int],
	*, vector_size: int | None = None,
) -> tuple[int, int, tuple[str | int | tuple[int, int], ...] | None]:
	"""Apply the same argument transforms to native item roles and explicit bound values."""
	left, end, layers = _callable_operand(tokens, pairs, groups, *span)
	args: tuple[str | int | tuple[int, int], ...] | None = rule.parameters
	while True:
		for _, _, operation in layers:
			args = _apply_arguments(args, operation, [])
		if end < left + 3 or not punct(tokens, end - 2, ".") or tokens[end - 1].value not in ("call", "callv"):
			break
		if tokens[end - 1].value == "callv":
			args = tuple(range(vector_size)) if vector_size is not None and args == ("item",) else None
		left, end, layers = _callable_operand(tokens, pairs, groups, left, end - 2)
	if args is not None and left < end and tokens[left].value == "func":
		defaults = _callback_defaults(tokens, groups, left, len(args))
		if defaults is not None:
			args += defaults
	return left, end, args


def _callback_sites(
	tokens: list[SourceToken], groups: dict[int, int],
) -> Iterator[tuple[int, ArrayCallback, tuple[int, int]]]:
	"""A reduce seed or search key lies outside the callback's lexical scope."""
	for method in reversed(range(len(tokens))):
		rule = ARRAY_CALLBACKS.get(tokens[method].value)
		call = method + 1
		if not rule or not punct(tokens, method - 1, ".") or call not in groups or not punct(tokens, call, "("):
			continue
		args = argument_spans(tokens, call + 1, groups[call])
		if rule.argument < len(args):
			yield method, rule, args[rule.argument]


def _dispatch_sites(tokens: list[SourceToken], pairs: dict[int, int]) -> Iterator[tuple[int, int]]:
	for i, token in enumerate(tokens):
		if token.call_open and i >= 3 and tokens[i - 1].value in ("call", "callv") and punct(tokens, i - 2, "."):
			yield _receiver_start(tokens, pairs, i - 2), i - 2


def local_callbacks(
	tokens: list[SourceToken], scope: Scope, resolve: Callable[[list[SourceToken], Scope], Binding],
	*, direct: bool = False, evaluated: list[list[SourceToken]] | None = None,
) -> list[SourceToken]:
	"""Substitute only invoked callback operands, once. Never expand a nested call graph."""
	pairs = _postfix_pairs(tokens)
	groups = {left: end for end, left in pairs.items()}
	result = tokens
	sites = _dispatch_sites(tokens, pairs) if direct else (span for _, _, span in _callback_sites(tokens, groups))
	for span in sorted(sites, reverse=True):
		left, end, _ = _callable_operand(tokens, pairs, groups, *span)
		while end >= left + 3 and punct(tokens, end - 2, ".") and tokens[end - 1].value in ("call", "callv"):
			left, end, _ = _callable_operand(tokens, pairs, groups, left, end - 2)
		if left >= end or tokens[left].kind == "inline_lambda":
			continue
		operand = tokens[left:end]
		alias = resolve(operand, scope)
		if not isinstance(alias, CapturedCallback):
			continue
		if evaluated is not None and len(operand) > 1:
			evaluated.append(operand)
		if result is tokens:
			result = tokens.copy()
		# The positional lookup, dictionary member or native selector is a single
		# operand, just as it is on the right side of a local assignment.
		result[left:end] = [replace(t, line=tokens[left].line) for t in alias.tokens]
	return result


def _inline_returns(tokens: list[SourceToken]) -> dict[int, list[SourceToken]]:
	"""Bind inline returns in place. Keep the native call for bodies split into statements."""
	suites: dict[int, list[SourceToken]] = {}
	if not any(t.value == "func" for t in tokens):
		return suites
	pairs = _postfix_pairs(tokens)
	groups = {left: end for end, left in pairs.items()}
	# Bind inner declarations first. A local alias can supply this same body later.
	operands = [
		(method, *callback_operand(tokens, pairs, groups, rule, span))
		for method, rule, span in _callback_sites(tokens, groups)
	]
	for span in _dispatch_sites(tokens, pairs):
		left, end, _ = _callable_operand(tokens, pairs, groups, *span)
		operands.append((-1, left, end, None))
	assignment = assignment_position(tokens)
	if assignment >= 0:
		left, end, _ = _callable_operand(tokens, pairs, groups, assignment + 1, len(tokens))
		operands.append((-1, left, end, None))
	for method, i, end, inputs in operands:
		if i >= end or tokens[i].value != "func" or not punct(tokens, i + 1, "("):
			continue
		close = groups.get(i + 1, i)
		params = list(_entries(tokens, i + 1))
		colon = next((p for p in range(close + 1, end) if punct(tokens, p, ":")), end)
		returns = [n for n in _level(tokens, colon + 1) if n < end and tokens[n].value == "return"]
		nested = any(t.kind == "identifier" and t.value == "func" for t in tokens[colon + 2:end])
		if (
			(inputs is not None and len(params) != len(inputs))
			or colon + 2 >= end or nested or returns != [colon + 1]
			or any(punct(tokens, n, ";") for n in range(colon + 2, end))
		):
			if method < 0:
				continue
			call = method + 1
			rule = ARRAY_CALLBACKS[tokens[method].value]
			# A suite still needs its original arguments (including a trailing reduce seed).
			# Treat the function as opaque, and let the block splitter handle its own locals.
			start = _receiver_start(tokens, pairs, method + 1)
			suites[i] = tokens[start:i] + [replace(tokens[i], kind="opaque_lambda")] + tokens[end:groups[call] + 1]
			_, after = receiver_bounds(tokens, groups, start, groups[call] + 1)
			access = punct(tokens, after, ".") and after + 1 < len(tokens) and tokens[after + 1].value not in NO_ELEMENT
			if rule.result in ("map", "fold") and (punct(tokens, after, "[") or access):
				for slot in returns:
					tokens[slot] = replace(tokens[slot], kind="mapped_return")
			continue
		names = {tokens[n].value: n for n in params}
		tokens[i] = replace(tokens[i], kind="inline_lambda")
		for n in params:
			tokens[n] = replace(tokens[n], kind="parameter", parameter_binding=n)
		for n in range(colon + 2, end):
			if tokens[n].value in names and tokens[n].kind == "identifier" and not punct(tokens, n - 1, "."):
				tokens[n] = replace(tokens[n], kind="parameter", parameter_binding=names[tokens[n].value])
	return suites


def _field_dependencies(
	scope: Scope, tokens: list[SourceToken], lookup: Callable[[list[SourceToken], Scope], Binding],
) -> Iterator[_Field]:
	"""Follow names through declared namespaces, including classes defined later in the file."""
	pairs = _postfix_pairs(tokens)
	groups = parentheses(tokens)
	for i, token in enumerate(tokens):
		if token.kind != "identifier":
			continue
		name = token.value
		if name in ("load", "preload") and punct(tokens, i + 1, "("):
			continue
		if name in ("get", "get_indexed") and punct(tokens, i + 1, "(") and i + 1 in groups:
			close = groups[i + 1]
			key = property_name(tokens, groups, scope, i, close - int(punct(tokens, close - 1, ",")))
			if key:
				name = key
		if punct(tokens, i - 1, "."):
			# Resolve the same receiver as a field write, including casts and current-node lookups.
			owner = scope.owner.declaring_class(name)
			if not isinstance(owner, LocalClass):
				continue
			start = _receiver_start(tokens, pairs, i - 1)
			if lookup(tokens[start:i - 1], scope) is not scope.owner.self_value:
				continue
		else:
			owner = scope.declaration(name)
		if not isinstance(owner, LocalClass):
			continue
		yield owner, name
		namespace = owner.members.get(name)
		end = i + 1
		while isinstance(namespace, LocalClass):
			while punct(tokens, end, ")"):
				end += 1
			if not punct(tokens, end, ".") or end + 1 >= len(tokens):
				break
			name = tokens[end + 1].value
			declaration = namespace.declaring_class(name)
			if not isinstance(declaration, LocalClass):
				break
			yield declaration, name
			namespace = declaration.members[name]
			end += 2


def index_key(
	tokens: list[SourceToken], groups: dict[int, int], pos: int, scope: Scope,
) -> tuple[str, int] | None:
	atom = string_expression(tokens, groups, pos + 1, scope.resolve, allow_node_path=False)
	if atom is None:
		return None
	key, end = atom
	return (key.value, end + 1) if punct(tokens, end, "]") else None


def property_name(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, method: int, stop: int,
) -> str | None:
	"""Only a complete single property name addresses a known field of the original receiver."""
	indexed = tokens[method].value.endswith("_indexed")
	atom = string_expression(tokens, groups, method + 2, scope.resolve, allow_node_path=indexed)
	if atom is None or atom[1] != stop:
		return None
	name = atom[0].value
	if indexed:
		name = name.removeprefix(":")
		if ":" in name or "/" in name:
			return None
	return name or None


def property_write(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope,
	lookup: Callable[[list[SourceToken], Scope], Binding],
) -> tuple[str | None, list[SourceToken]] | None:
	"""Route Object.set and set_indexed through the same setter and field tracking as self.x = y."""
	close = len(tokens) - 1
	left = groups.get(close)
	if not left or left >= close or tokens[left - 1].value not in ("set", "set_indexed"):
		return None
	if isinstance(scope.owner.declaring_class(tokens[left - 1].value), LocalClass):
		return None
	if left != 1 and (not punct(tokens, left - 2, ".") or lookup(tokens[:left - 2], scope) is not scope.owner.self_value):
		return None
	comma = next((i for i in _level(tokens, left + 1) if punct(tokens, i, ",")), None)
	if comma is None:
		return None
	name = property_name(tokens, groups, scope, left - 1, comma)
	if name and not isinstance(scope.owner.declaring_class(name), LocalClass):
		name = None
	stop = close - int(punct(tokens, close - 1, ","))
	return name, tokens[comma + 1:stop]


def assignment_position(tokens: list[SourceToken]) -> int:
	"""Exclude comparisons and assignments inside nested calls or literals."""
	for i in _level(tokens, 0):
		if punct(tokens, i, "=") and not punct(tokens, i + 1, "=") and not punct(tokens, i - 1, "="):
			return i
	return -1


def assignment_target(
	tokens: list[SourceToken], scope: Scope, lookup: Callable[[list[SourceToken], Scope], Binding],
) -> str | None:
	"""An empty name is unrelated. None represents a dynamic destination on the proven receiver."""
	if not tokens:
		return ""
	if tokens[-1].kind == "identifier":
		if len(tokens) == 1:
			return tokens[0].value
		if not punct(tokens, len(tokens) - 2, "."):
			return ""
		stop, name = len(tokens) - 2, tokens[-1].value
	elif punct(tokens, len(tokens) - 1, "]"):
		depth = 1
		for stop in range(len(tokens) - 2, 0, -1):
			if punct(tokens, stop, "]"):
				depth += 1
			elif punct(tokens, stop, "["):
				depth -= 1
				if not depth:
					break
		else:
			return ""
		key = index_key(tokens, parentheses(tokens), stop, scope)
		name = key[0] if key and key[1] == len(tokens) else None
	else:
		return ""
	return name if lookup(tokens[:stop], scope) is scope.owner.self_value else ""


def _suite(body: list[tuple[Statement, Scope]], start: int) -> Iterator[Statement]:
	for index in range(start + 1, len(body)):
		stmt = body[index][0]
		if stmt.level <= body[start][0].level:
			break
		yield stmt


def _accessor(
	body: list[tuple[Statement, Scope]], index: int, kind: str, methods: dict[tuple[LocalClass, str], int],
) -> tuple[str, list[Statement]] | None:
	"""Keep setter destinations even when the full body cannot be evaluated."""
	header, scope = body[index]

	def suite(start: int, parameter: str) -> tuple[str, list[Statement]]:
		return parameter, list(_suite(body, start))

	for i in _level(header.tokens, 0):
		if header.tokens[i].value == kind and punct(header.tokens, i + 1, "=") and (
			punct(header.tokens, i - 1, ":") or punct(header.tokens, i - 1, ",")
		):
			if i + 2 < len(header.tokens):
				method = methods.get((scope.owner, header.tokens[i + 2].value))
				if method is not None:
					if kind == "get":
						return suite(method, "")
					params = body[method][0].tokens
					left = next((n for n in range(len(params)) if punct(params, n, "(")), -1)
					if 0 < left < len(params) - 1:
						return suite(method, params[left + 1].value)
			return "", []
	if not punct(header.tokens, len(header.tokens) - 1, ":"):
		return None
	for i in range(index + 1, len(body)):
		stmt, block = body[i]
		if stmt.level <= header.level:
			break
		if block.parent is scope and stmt.tokens[0].value == kind:
			parameter = stmt.tokens[2].value if kind == "set" and len(stmt.tokens) > 3 else ""
			return suite(i, parameter)
	return None


def _getter_sources(
	body: list[Statement], methods: dict[tuple[LocalClass, str], int],
	statements: list[tuple[Statement, Scope]], owner: LocalClass,
) -> Iterator[list[SourceToken]]:
	"""Retain evidence from complex getters and their direct helpers, without executing them."""
	helpers: set[int] = set()
	for stmt in body:
		tokens = stmt.tokens
		if len(body) != 1:
			if tokens[0].value == "return":
				yield tokens[1:]
			elif (equal := assignment_position(tokens)) > 0:
				yield tokens[equal + 1:]
		for i, token in enumerate(tokens):
			if not punct(tokens, i + 1, "(") or punct(tokens, i - 1, ".") and tokens[i - 2].value != "self":
				continue
			method = methods.get((owner, token.value))
			if method is not None:
				helpers.add(method)
	for index in helpers:
		for i in range(index + 1, len(statements)):
			stmt = statements[i][0]
			if stmt.level <= statements[index][0].level:
				break
			if stmt.tokens[0].value == "return":
				yield stmt.tokens[1:]


def _bind_fields(
	fields: dict[_Field, tuple[Scope, list[SourceToken], str | None]],
	lookup: Callable[[list[SourceToken], Scope], Binding],
) -> None:
	"""Order all local classes together so a namespace constant can feed an outer initializer."""
	order: TopologicalSorter[_Field] = TopologicalSorter()
	for key, (scope, tokens, _) in fields.items():
		order.add(key, *(dep for dep in _field_dependencies(scope, tokens, lookup) if dep in fields))
	for owner, name in fields:
		owner.members[name] = None
	try:
		order.prepare()
	except CycleError:
		# A cycle and its dependants stay ambiguous. Independent fields are still resolvable.
		pass
	while order.is_active():
		ready = order.get_ready()
		for owner, name in ready:
			scope, tokens, declared = fields[owner, name]
			literal = string_constant(tokens, parentheses(tokens), 0, scope, declared) if declared is not None else None
			binding = literal or lookup(tokens, scope)
			if declared is None and isinstance(binding, SourceToken):
				binding = ""
			owner.members[name] = owner.types.get(name, "") if binding == "" else binding
		order.done(*ready)


def statements(
	text: str, lookup: Callable[[list[SourceToken], Scope], Binding],
	declared_instance: Callable[[Binding], LocalClass | None], array_method: Callable[[list[SourceToken], Scope], str],
	*, sources: set[str] | None = None,
) -> Iterator[tuple[Statement, Scope]]:
	"""Collect class declarations first. A function or property body ends the class-level scan."""
	scope = Scope(LocalClass())
	blocks: list[tuple[int, bool]] = []
	result: list[tuple[Statement, Scope]] = []
	fields: dict[_Field, tuple[Scope, list[SourceToken], str | None]] = {}
	bases: list[tuple[LocalClass, Scope, list[SourceToken]]] = []
	typed: list[tuple[Scope, list[SourceToken], int]] = []
	properties: list[tuple[int, str]] = []
	lines = text.split("\n")
	tokens = dependencies.lex_gdscript(text)
	# An owner name may be shadowed even in a package-only scan. Only indirect
	# lookups also need receiver types, field values and reassignments.
	track_values = sources is None or any(t.value in NODE_LOOKUPS or t.value == "ResourceLoader" for t in tokens)
	if sources is not None and track_values:
		sources = sources | {":", "="}
	for indent, line in _logical_lines(lines, tokens):
		pattern = _block_pattern(blocks, indent, line[0])
		# Inline Array callback parameters must be bound before splitting their suites.
		# All other receivers need the declarations and current writes available below.
		if sources is None and any(t.value in ARRAY_CALLBACKS for t in line) and any(t.value == "func" for t in line):
			line = immediate_calls(line, lambda target: array_method(target, scope), scope, callbacks_only=True)
		if sources is not None and line[-1].value != ":" and not any(
			t.value in sources or t.value.startswith("GF") for t in line
		):
			continue
		for stmt in _split(2 * indent, line, pattern, lines, callbacks=sources is None):
			while scope.parent is not None and scope.level > stmt.level:
				scope = scope.parent
			if stmt.level > scope.level:
				header = result[-1][0] if result else None
				child = header.child if header else None
				method = header.method if header else None
				scope = Scope(
					child or scope.owner, stmt.level, scope, function_body=method is not None,
					accessor_body=bool(header and header.tokens[0].value in ("set", "get")),
					method=method if method is not None else scope.method,
				)
			result.append((stmt, scope))
			if not scope.class_body:
				continue
			owner = scope.owner
			tokens = stmt.tokens
			for n in _level(tokens, 0):
				if tokens[n].kind != "identifier" or n + 1 >= len(tokens):
					continue
				kind, name = tokens[n].value, tokens[n + 1].value
				if kind == "extends":
					owner.node = name in NODE_TYPES
					bases.append((owner, scope, tokens[n:]))
				if kind == "enum":
					owner.members.update((tokens[i].value, "") for i in _enum_keys(tokens))
				if kind not in ("var", "const", "func", "class", "class_name", "signal", "enum"):
					continue
				if tokens[n + 1].kind == "identifier":
					owner.members[name] = ""
					if kind == "class":
						stmt.child = LocalClass()
						if n + 3 < len(tokens) and tokens[n + 2].value == "extends":
							stmt.child.node = tokens[n + 3].value in NODE_TYPES
							bases.append((stmt.child, scope, tokens[n + 2:-1]))
						owner.members[name] = stmt.child
						owner.constants.add(name)
					elif kind == "class_name":
						owner.members[name] = owner
						continue
					elif kind in ("var", "const"):
						if kind == "var" and not track_values:
							break
						if kind == "var":
							properties.append((len(result) - 1, name))
						if punct(tokens, n + 2, ":"):
							typed.append((scope, tokens, n + 1))
						equal = next((i for i in _level(tokens, n + 2) if punct(tokens, i, "=")), None)
						if equal is not None:
							if kind == "const":
								owner.constants.add(name)
							# The top-level property colon introduces accessors, outside the initializer.
							end = next((i for i in _level(tokens, equal + 1) if punct(tokens, i, ":")), len(tokens))
							declared = constant_type(tokens, n + 1) if kind == "const" else None
							fields[owner, name] = (scope, tokens[equal + 1:end], declared)
				break
	methods = {(scope.owner, stmt.method): i for i, (stmt, scope) in enumerate(result) if stmt.method and scope.class_body}
	# An argument with no lexical read cannot carry its receiver into the result.
	# Only consider the local implementation, never infer the body of an external call.
	if sources is None:
		for (owner, name), index in methods.items():
			header = result[index][0]
			params = sorted(bindings(header, parentheses(header.tokens))[1])
			if params:
				reads = {t.value for stmt in _suite(result, index) for t in stmt.tokens if t.kind == "identifier"}
				owner.unused_inputs[name] = {i for i, p in enumerate(params) if header.tokens[p].value not in reads}
	for index, name in properties:
		owner_scope = result[index][1]
		setter = _accessor(result, index, "set", methods)
		if setter is not None:
			owner_scope.owner.setters[name] = _Setter(*setter, lookup)
		getter = _accessor(result, index, "get", methods)
		if getter is not None:
			line = getter[1][0].tokens if len(getter[1]) == 1 else []
			expression = line[1:] if line and line[0].value == "return" else []
			start, end = ungroup(expression, parentheses(expression), 0, len(expression))
			if assignment_target(expression[start:end], owner_scope, lookup) == name:
				continue
			possible = list(_getter_sources(getter[1], methods, result, owner_scope.owner))
			owner_scope.owner.getters[name] = _Getter(owner_scope, expression, lookup, possible)
			fields[owner_scope.owner, name] = (owner_scope, expression, None)

	deferred = []
	for owner, scope, tokens in bases:
		if any(dep in fields for dep in _field_dependencies(scope, tokens, lookup)):
			deferred.append((owner, scope, tokens))
			continue
		base = lookup(tokens, scope)
		if not isinstance(base, SourceToken):
			owner.base = base
	for scope, tokens, index in typed:
		kind = scope.declared_type(tokens, index, declared_instance)
		if kind is not None:
			name = tokens[index].value
			scope.owner.members[name] = kind
			scope.owner.types[name] = kind
	_bind_fields(fields, lookup)
	# A base expressed through a script constant can become available only after binding fields.
	linked = False
	for owner, scope, tokens in deferred:
		base = lookup(tokens, scope)
		if not isinstance(base, SourceToken):
			owner.base = base
			linked |= isinstance(base, LocalClass)
	if linked:
		_bind_fields(fields, lookup)
	yield from _flow(result)


def _iteration_count(header: list[SourceToken]) -> int | None:
	"""Known lengths bound reachable entries. Never expand a large literal range."""
	if header[0].value == "for":
		start = next((i + 1 for i, token in enumerate(header) if token.value == "in"), len(header))
		end = len(header) - 1
		groups = {left: right for right, left in _postfix_pairs(header).items()}
		start, end = ungroup(header, groups, start, end)
		if punct(header, start, "[") and groups.get(start) == end - 1:
			return len(argument_spans(header, start + 1, end - 1))
		if start + 1 == end and header[start].kind == "integer":
			size = header[start].value
			if size.isdecimal() and len(size) <= 19:
				return int(size)
	return None


# A local and an explicit field of the same name need separate origins.
_Writes = dict[tuple[str, bool], Binding]


def _carried(scope: Scope, parent: Scope) -> _Writes:
	"""At a jump, capture the nearest writes that can leave the loop's lexical scope."""
	values: _Writes = {}
	for current in scope._blocks():
		if current is parent:
			break
		for name in current.rebound:
			if parent.has_local(name):
				values.setdefault((name, False), current.locals[name])
		for name, value in current.writes.items():
			values.setdefault((name, True), value)
	return values


def _combine(parent: Scope, paths: list[_Writes]) -> _Writes:
	if len(paths) == 1:
		return paths[0]
	result: _Writes = {}
	for key in set().union(*paths):
		name, member = key
		owner = parent.owner.declaring_class(name) if member else None
		initial = parent.member(name, owner) if isinstance(owner, LocalClass) else parent.resolve(name)
		value = paths[0].get(key, initial)
		for path in paths[1:]:
			value = join_bindings(value, path.get(key, initial))
		result[key] = value
	return result


def _apply_writes(scope: Scope, values: _Writes) -> None:
	for (name, member), value in values.items():
		if member:
			# The original assignment already applied the setter.
			scope.writes[name] = value
		else:
			scope.assign(name, value, explicit=False)


@dataclass
class _Loop:
	start: int
	count: int | None
	header: Statement
	parameters: dict[str, Binding] = field(default_factory=dict)
	jumps: dict[int, _Writes] = field(default_factory=dict)


def _back_edge(body: list[tuple[Statement, Scope]], loop: _Loop) -> Iterator[tuple[Statement, Scope]]:
	"""Propagate through the written bindings, stopping at a stable entry or a known exit."""
	first = body[0][1]
	parent = first.parent
	if parent is None or loop.count == 0 or not (first.rebound or first.writes or loop.jumps):
		return
	# A conditional continue can bypass the last assignment. Keep its state before that overwrite.
	next_paths: list[_Writes] = []
	exits: list[_Writes] = [{}] if loop.count is None else []
	fallthrough = True
	for stmt, scope in body:
		if id(stmt) not in loop.jumps:
			continue
		kind = stmt.tokens[0].value
		if kind == "continue":
			next_paths.append(loop.jumps[id(stmt)])
		else:
			if kind == "break":
				exits.append(loop.jumps[id(stmt)])
			if scope is not first or next_paths:
				loop.count = None
		if scope is first:
			fallthrough = False
			break
	if fallthrough:
		next_paths.append(_carried(first, parent))
	if not next_paths:
		_apply_writes(parent, _combine(parent, exits))
		return
	state = _combine(parent, next_paths)
	# A chain of N aliases can take N back edges. Bound work by the source, not the trip count.
	# Nested loops have their own first pass. Replaying an outer suite never expands them recursively.
	remaining = min(len(state), loop.count - 1) if loop.count is not None else len(state)
	possible_exit = state
	for _ in range(remaining):
		if loop.count is None:
			state = _combine(parent, [{}, state])
		entry = replace(first, locals=loop.parameters.copy(), writes={}, rebound=set(), types={})
		_apply_writes(entry, state)
		# A while condition is part of the next entry. A for iterable is evaluated only once.
		if loop.header.tokens[0].value == "while":
			yield loop.header, entry
		scopes = {first: entry}
		previous = entry
		paths = []
		for stmt, original in body:
			if original not in scopes:
				scopes[original] = replace(
					original, parent=scopes[original.parent], locals={}, writes={}, types={}, rebound=set(),
				)
			current = scopes[original]
			while previous is not current and previous is not current.parent:
				previous.merge_into_parent()
				previous = previous.parent
			yield stmt, current
			previous = current
			if id(stmt) in loop.jumps:
				if stmt.tokens[0].value == "continue":
					paths.append(_carried(current, parent))
				elif stmt.tokens[0].value == "break":
					exits.append(_carried(current, parent))
				if original is first:
					break
		while previous is not entry:
			previous.merge_into_parent()
			previous = previous.parent
		if fallthrough:
			paths.append(_carried(entry, parent))
		if loop.count is None:
			paths.append(state)
		updated = _combine(parent, paths)
		if updated == state:
			break
		state = updated
		if loop.count is not None and loop.count > remaining + 1:
			possible_exit = _combine(parent, [possible_exit, state])
	else:
		# Beyond the propagation bound the exact final phase of a rotating alias is unknown.
		if loop.count is not None and loop.count > remaining + 1:
			exits.append(possible_exit)
	_apply_writes(parent, _combine(parent, [state, *exits]))


def _flow(result: list[tuple[Statement, Scope]]) -> Iterator[tuple[Statement, Scope]]:
	"""Merge suites on exit, including the last loop in a function or file."""
	previous: Scope | None = None
	loops: dict[Scope, _Loop] = {}
	for index in range(len(result) + 1):
		scope = result[index][1] if index < len(result) else None
		while previous is not None and previous is not scope and (scope is None or previous is not scope.parent):
			if previous in loops:
				loop = loops.pop(previous)
				yield from _back_edge(result[loop.start:index], loop)
			else:
				previous.merge_into_parent()
			previous = previous.parent
		if scope is None:
			break
		if index and scope.parent is previous and scope is not previous:
			header = result[index - 1][0].tokens
			if header[0].value in ("for", "while"):
				loops[scope] = _Loop(index, _iteration_count(header), result[index - 1][0])
		stmt = result[index][0]
		stmt.in_loop = bool(loops) or stmt.tokens[0].value == "while"
		yield stmt, scope
		if scope in loops and loops[scope].start == index:
			header = result[index - 1][0].tokens
			if header[0].value == "for":
				name = header[1].value
				loops[scope].parameters[name] = scope.locals.get(name, "")
		if loops and stmt.tokens[0].value in ("break", "continue", "return"):
			for current in scope._blocks():
				if current in loops and current.parent is not None:
					loops[current].jumps[id(stmt)] = _carried(scope, current.parent)
					# The branch belongs to the jump path, not to the following statements.
					scope.ends_in_jump = scope is not current
					break
				if current.function_body:
					break
		previous = scope


def parameter_default(tokens: list[SourceToken], groups: dict[int, int], index: int) -> list[SourceToken]:
	"""Stop at the next parameter, skipping grouped calls and collection literals."""
	start = None
	for i in _level(tokens, index + 1):
		if punct(tokens, i, ","):
			return tokens[start:i] if start is not None else []
		if start is None and punct(tokens, i, "="):
			start = i + 1
	if start is None:
		return []
	# Find the closing parameter delimiter, even when the default ends with a nested call.
	close = min((j for i, j in groups.items() if i < index < j), default=len(tokens))
	return tokens[start:close]


def bindings(stmt: Statement, groups: dict[int, int]) -> tuple[set[int], set[int], set[int]]:
	"""Separate declarations, next-suite parameters and non-expression identifiers."""
	tokens = stmt.tokens
	declarations = set(_enum_keys(tokens))
	pending: set[int] = set()
	ignored: set[int] = set()
	for i, token in enumerate(tokens):
		if token.kind != "identifier":
			continue
		if i and tokens[i - 1].kind == "identifier" and tokens[i - 1].value in (
			"var", "const", "class", "class_name", "func", "for", "signal", "enum",
		):
			declarations.add(i)
			if tokens[i - 1].value == "for" or (stmt.pattern and tokens[i - 1].value == "var"):
				pending.add(i)
		if stmt.pattern and token.value == "when":
			names = {tokens[n].value for n in pending}
			ignored.update(n for n in range(i + 1, len(tokens)) if tokens[n].value in names)
			break
		if punct(tokens, i - 1, "{") or punct(tokens, i - 1, ","):
			if punct(tokens, i + 1, "=") and not punct(tokens, i + 2, "="):
				ignored.add(i)
		if token.value == "enum" and punct(tokens, i + 2, "{"):
			ignored.update(_entries(tokens, i + 2))
		if token.value not in ("func", "signal") and not (i == 0 and token.value == "set" and tokens[-1].value == ":"):
			continue
		left = i + 1 if punct(tokens, i + 1, "(") else i + 2
		if left not in groups:
			continue
		params = set(_entries(tokens, left))
		ignored.update(params)
		if token.value != "signal":
			pending.update(params)
	return declarations, pending, ignored
