"""Lexical scopes for direct GDScript references, including inline function bodies."""

from __future__ import annotations

from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from graphlib import CycleError, TopologicalSorter
from pathlib import Path

from . import dependencies
from .dependencies import SourceToken


@dataclass(eq=False)
class LocalClass:
	"""Names visible throughout one class, including before their declaration."""

	members: dict[str, Binding] = field(default_factory=dict)
	node: bool = False
	typed_fields: set[str] = field(default_factory=set)


# Only immutable string constants retain their token. A string-valued variable can change between calls.
Binding = str | LocalClass | SourceToken | None
NODE = LocalClass(node=True)
# Sorted Godot 4.7 ClassDB Node hierarchy, including built-in editor nodes. Verified in the engine suite.
NODE_TYPES = frozenset(Path(__file__).with_name("native_nodes.txt").read_text(encoding="utf-8").splitlines())


@dataclass(eq=False)
class Scope:
	"""Class declarations stay fixed. Each method tracks its own writes, separate from local shadows."""

	owner: LocalClass
	level: int = 0
	parent: Scope | None = None
	locals: dict[str, Binding] = field(default_factory=dict)
	writes: dict[str, Binding] = field(default_factory=dict)

	@property
	def class_body(self) -> bool:
		return self.parent is None or self.parent.owner is not self.owner

	def member(self, name: str) -> Binding:
		scope = self
		while scope.parent is not None and scope.owner is scope.parent.owner:
			if name in scope.writes:
				return scope.writes[name]
			scope = scope.parent
		return self.owner.members.get(name, "")

	def resolve(self, name: str) -> Binding:
		if name == "self":
			return self.owner
		scope: Scope | None = self
		while scope is not None:
			if name in scope.locals:
				return scope.locals[name]
			if scope.class_body and name in scope.owner.members:
				return self.member(name) if scope.owner is self.owner else scope.owner.members[name]
			scope = scope.parent
		return NODE if name in NODE_TYPES else name

	def declared_type(self, tokens: list[SourceToken], index: int) -> LocalClass | None:
		if punct(tokens, index + 1, ":") and index + 2 < len(tokens) and tokens[index + 2].kind == "identifier":
			kind = self.resolve(tokens[index + 2].value)
			if isinstance(kind, LocalClass):
				return kind
		return None

	def assign(self, name: str, value: Binding, *, explicit: bool) -> None:
		if self.class_body:
			return
		scope = self
		if not explicit:
			while scope.parent is not None and not scope.class_body and name not in scope.locals:
				scope = scope.parent
		if explicit or scope.class_body:
			if name not in self.owner.members:
				return
			scope = self
			if value == "" and name in self.owner.typed_fields:
				value = self.owner.members[name]
			while scope.parent is not None and not scope.parent.class_body and name not in scope.writes:
				scope = scope.parent
			outer, here = scope.writes, self.writes
			outer.setdefault(name, self.owner.members[name])
		else:
			outer, here = scope.locals, self.locals
		# A nested block may never execute. Only its own reads can rely on the write.
		if outer is not here and outer[name] != value:
			outer[name] = None
		here[name] = value


@dataclass
class Statement:
	level: int
	tokens: list[SourceToken]
	pattern: bool = False
	child: LocalClass | None = None


def punct(tokens: list[SourceToken], i: int, value: str) -> bool:
	return 0 <= i < len(tokens) and tokens[i].kind == "punctuation" and tokens[i].value == value


def _logical_lines(lines: list[str], tokens: list[SourceToken]) -> Iterator[tuple[int, list[SourceToken]]]:
	"""Keep an entire suite header and its inline body together, including semicolons."""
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
	return left == 0 or tokens[left - 1].kind != "identifier" or tokens[left - 1].value in (
		"return", "if", "elif", "while", "in", "not", "and", "or", "await",
	)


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


def string_constant(tokens: list[SourceToken], groups: dict[int, int], start: int) -> SourceToken | None:
	"""Retain a literal only if it accounts for the entire initializer."""
	start, end = ungroup(tokens, groups, start, len(tokens))
	if punct(tokens, start, "&") or punct(tokens, start, "^"):
		start += 1
	atom = literal_token(tokens, start)
	return atom[0] if atom and atom[1] == end else None


def self_prefix(tokens: list[SourceToken], groups: dict[int, int], field: int) -> int | None:
	"""Locate an explicit self receiver, excluding calls such as proxy(self).field."""
	if field < 2 or not punct(tokens, field - 1, "."):
		return None
	first = groups.get(field - 2, field - 2)
	if punct(tokens, first - 1, ".") or (first != field - 2 and not grouping(tokens, first)):
		return None
	start, end = ungroup(tokens, groups, first, field - 1)
	if start + 1 == end and tokens[start].kind == "identifier" and tokens[start].value == "self":
		return first
	return None


def _split(level: int, line: list[SourceToken], pattern: bool, lines: list[str]) -> Iterator[Statement]:
	"""Close an inline lambda at its own delimiter, including inside argument lists."""
	first = line[0].value if line[0].kind == "identifier" else ""
	header = 0 if pattern or first in ("if", "elif", "else", "while", "for", "match", "class", "set", "get") else -1
	start = depth = 0
	suites: list[int] = []
	for n, token in enumerate(line):
		if (
			suites and depth == suites[-1] and start < n and token.line != line[n - 1].line
			and not lines[line[n - 1].line - 1].rstrip().endswith("\\")
		):
			yield Statement(level + len(suites), line[start:n])
			start = n
		if token.kind == "identifier" and token.value == "func":
			header = depth
		if token.kind != "punctuation":
			continue
		value = token.value
		if value in (")", "]", "}", ",") and depth and suites and depth == suites[-1]:
			if start < n:
				yield Statement(level + len(suites), line[start:n])
			start = n
			while suites and suites[-1] == depth:
				suites.pop()
		if value in ("(", "[", "{"):
			depth += 1
		elif value in (")", "]", "}"):
			depth = max(0, depth - 1)
		elif value == ":" and header == depth:
			yield Statement(level + len(suites), line[start:n + 1], pattern)
			suites.append(depth)
			start, header, pattern = n + 1, -1, False
		elif value == ";" and depth == (suites[-1] if suites else 0):
			if start < n:
				yield Statement(level + len(suites), line[start:n])
			start = n + 1
	if start < len(line):
		yield Statement(level + len(suites), line[start:])


def _entries(tokens: list[SourceToken], left: int) -> Iterator[int]:
	for n in _level(tokens, left + 1):
		if tokens[n].kind == "identifier" and (n == left + 1 or punct(tokens, n - 1, ",")):
			yield n


def _enum_keys(tokens: list[SourceToken]) -> Iterator[int]:
	if tokens[0].value == "enum" and punct(tokens, 1, "{"):
		yield from _entries(tokens, 1)


def _bind_fields(
	scope: Scope, fields: dict[str, tuple[list[SourceToken], bool]],
	lookup: Callable[[list[SourceToken], Scope], Binding],
) -> None:
	"""Resolve dependent initializers once, including receivers of member calls."""
	owner = scope.owner
	order: TopologicalSorter[str] = TopologicalSorter()
	for name, (tokens, _) in fields.items():
		groups = parentheses(tokens)
		required = {
			token.value for i, token in enumerate(tokens)
			if token.kind == "identifier" and token.value in fields
			and (not punct(tokens, i - 1, ".") or self_prefix(tokens, groups, i) is not None)
			and not (token.value in ("load", "preload") and punct(tokens, i + 1, "("))
		}
		order.add(name, *required)
		owner.members[name] = None
	try:
		order.prepare()
	except CycleError:
		# A cycle and its dependants stay ambiguous. Independent fields are still resolvable.
		pass
	while order.is_active():
		ready = order.get_ready()
		for name in ready:
			tokens, constant = fields[name]
			literal = string_constant(tokens, parentheses(tokens), 0) if constant else None
			binding = literal or lookup(tokens, scope)
			owner.members[name] = "" if not constant and isinstance(binding, SourceToken) else binding
		order.done(*ready)


def statements(
	text: str, lookup: Callable[[list[SourceToken], Scope], Binding],
) -> Iterator[tuple[Statement, Scope]]:
	"""Collect class declarations first. A function or property body ends the class-level scan."""
	scope = Scope(LocalClass())
	blocks: list[tuple[int, bool]] = []
	result: list[tuple[Statement, Scope]] = []
	fields: dict[Scope, dict[str, tuple[list[SourceToken], bool]]] = {}
	typed: list[tuple[Scope, list[SourceToken], int]] = []
	lines = text.split("\n")
	for indent, line in _logical_lines(lines, dependencies.lex_gdscript(text)):
		while blocks and blocks[-1][0] >= indent:
			blocks.pop()
		pattern = bool(blocks and blocks[-1][1])
		blocks.append((indent, not pattern and line[0].value == "match"))
		for stmt in _split(2 * indent, line, pattern, lines):
			while scope.parent is not None and scope.level > stmt.level:
				scope = scope.parent
			if stmt.level > scope.level:
				child = result[-1][0].child if result else None
				scope = Scope(child or scope.owner, stmt.level, scope)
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
				if kind == "enum":
					owner.members.update((tokens[i].value, "") for i in _enum_keys(tokens))
				if kind not in ("var", "const", "func", "class", "class_name", "signal", "enum"):
					continue
				if tokens[n + 1].kind == "identifier":
					owner.members[name] = ""
					if kind == "class":
						stmt.child = LocalClass(node=(
							n + 3 < len(tokens) and tokens[n + 2].value == "extends" and tokens[n + 3].value in NODE_TYPES
						))
						owner.members[name] = stmt.child
					elif kind == "class_name":
						continue
					elif kind in ("var", "const"):
						if punct(tokens, n + 2, ":"):
							typed.append((scope, tokens, n + 1))
						equal = next((i for i in _level(tokens, n + 2) if punct(tokens, i, "=")), None)
						if equal is not None:
							fields.setdefault(scope, {})[name] = (tokens[equal + 1:], kind == "const")
				break
	# Resolve declared types after collecting local classes, before any initializer uses the field.
	for scope, tokens, index in typed:
		kind = scope.declared_type(tokens, index)
		if kind is not None:
			name = tokens[index].value
			scope.owner.members[name] = kind
			scope.owner.typed_fields.add(name)
			fields.get(scope, {}).pop(name, None)
	for scope, initializers in fields.items():
		_bind_fields(scope, initializers, lookup)
	yield from result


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
