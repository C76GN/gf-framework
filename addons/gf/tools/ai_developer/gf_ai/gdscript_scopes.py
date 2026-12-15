"""Lexical scopes for direct GDScript references, including inline function bodies."""

from __future__ import annotations

from collections.abc import Iterator
from dataclasses import dataclass, field

from . import dependencies
from .dependencies import SourceToken


@dataclass(eq=False)
class LocalClass:
	"""Names visible throughout one class, including before their declaration."""

	members: dict[str, Binding] = field(default_factory=dict)
	node: bool = False


Binding = str | LocalClass | None
NODE = LocalClass(node=True)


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


def statements(text: str) -> Iterator[tuple[Statement, LocalClass]]:
	"""Collect class declarations first. A function or property body ends the class-level scan."""
	root = LocalClass()
	classes = [(0, root)]
	blocks: list[tuple[int, bool]] = []
	result: list[tuple[Statement, LocalClass]] = []
	aliases: list[tuple[LocalClass, str, str]] = []
	lines = text.split("\n")
	for indent, line in _logical_lines(lines, dependencies.lex_gdscript(text)):
		while blocks and blocks[-1][0] >= indent:
			blocks.pop()
		pattern = bool(blocks and blocks[-1][1])
		blocks.append((indent, not pattern and line[0].value == "match"))
		for stmt in _split(2 * indent, line, pattern, lines):
			while classes[-1][0] > stmt.level:
				classes.pop()
			if result and (child := result[-1][0].child) and stmt.level > result[-1][0].level:
				classes.append((stmt.level, child))
			level, owner = classes[-1]
			result.append((stmt, owner))
			if level != stmt.level:
				continue
			tokens = stmt.tokens
			for n in _level(tokens, 0):
				if tokens[n].kind != "identifier" or n + 1 >= len(tokens):
					continue
				kind, name = tokens[n].value, tokens[n + 1].value
				if kind == "extends":
					owner.node = name == "Node"
				if kind == "enum":
					owner.members.update((tokens[i].value, "") for i in _enum_keys(tokens))
				if kind not in ("var", "const", "func", "class", "class_name", "signal", "enum"):
					continue
				if tokens[n + 1].kind == "identifier":
					owner.members[name] = ""
					if kind == "class":
						stmt.child = LocalClass(node=(
							n + 3 < len(tokens) and tokens[n + 2].value == "extends" and tokens[n + 3].value == "Node"
						))
						owner.members[name] = stmt.child
					elif kind == "class_name":
						continue
					elif kind in ("var", "const") and punct(tokens, len(tokens) - 2, "=") and tokens[-1].kind == "identifier":
						aliases.append((owner, name, tokens[-1].value))
				break
	for owner, name, source in aliases:
		owner.members[name] = owner.members.get(source, source)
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
