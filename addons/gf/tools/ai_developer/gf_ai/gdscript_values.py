"""Structural value selections in a single GDScript expression. Never evaluate project code."""

from __future__ import annotations

from collections.abc import Iterator
from dataclasses import dataclass, field

from .dependencies import SourceToken
from .gdscript_scopes import Scope, parentheses, punct, receiver_bounds, string_expression, ungroup

Span = tuple[int, int]
Key = tuple[str, int | str]


@dataclass
class Selection:
	"""One receiver value drawn from complete operand ranges, excluding any conditions and keys."""

	span: Span
	sources: list[Span]
	uncertainty: str = ""


@dataclass
class _Frame:
	opening: int
	start: int
	items: list[Span] = field(default_factory=list)
	arms: list[Span] = field(default_factory=list)
	key_end: dict[int, int] = field(default_factory=dict)
	condition: bool = False
	item: int = 0

	def finish(self, end: int, results: list[Selection]) -> None:
		if self.arms and not self.condition and self.start < end:
			self.arms.append((self.start, end))
			results.append(Selection((self.arms[0][0], end), self.arms, "conditional_receiver"))
		self.start = end + 1
		self.arms = []
		self.condition = False


def _structure(tokens: list[SourceToken]) -> tuple[dict[int, _Frame], list[Selection]]:
	"""Split at the current delimiter depth. A statement boundary also ends the final else arm."""
	frames = [_Frame(-1, 0)]
	closed: dict[int, _Frame] = {}
	choices: list[Selection] = []
	for i, token in enumerate(tokens):
		frame = frames[-1]
		word = token.value
		if token.kind == "identifier":
			if word == "if" and i > frame.start and not frame.condition:
				frame.arms.append((frame.start, i))
				frame.condition = True
			elif word == "else" and frame.condition:
				frame.condition = False
				frame.start = i + 1
			elif word in ("return", "match", "when", "elif", "while", "if") and i == frame.start:
				frame.start = i + 1
			continue
		if token.kind != "punctuation":
			continue
		if word in ("(", "[", "{"):
			frames.append(_Frame(i, i + 1, item=i + 1))
		elif word in (")", "]", "}", ","):
			frame.finish(i, choices)
			if frame.item < i:
				frame.items.append((frame.item, i))
			frame.item = i + 1
			if word != "," and len(frames) > 1:
				closed[frame.opening] = frames.pop()
		elif word in (":", "=") and not frame.condition:
			if word == "=" and (punct(tokens, i + 1, "=") or punct(tokens, i - 1, "=")):
				continue
			frame.finish(i, choices)
			if punct(tokens, frame.opening, "{"):
				frame.key_end.setdefault(frame.item, i)
	frames[0].finish(len(tokens), choices)
	return closed, choices


def array_items(tokens: list[SourceToken]) -> list[Span]:
	"""Share the same item boundaries for literal iteration, match and immediate indexing."""
	start, end = ungroup(tokens, parentheses(tokens), 0, len(tokens))
	if not punct(tokens, start, "["):
		return []
	frame = _structure(tokens)[0].get(start)
	return frame.items if frame and frame.item == end else []


def _key(tokens: list[SourceToken], groups: dict[int, int], scope: Scope, span: Span) -> Key | None:
	start, end = ungroup(tokens, groups, *span)
	if start >= end:
		return None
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
				return "int", value
		return None
	if start + 1 == end and tokens[start].kind == "identifier" and tokens[start].value in ("true", "false", "null"):
		return "constant", tokens[start].value
	atom = string_expression(tokens, groups, start, scope.resolve, allow_constants=False)
	if atom is not None and atom[1] == end:
		kind = "path" if punct(tokens, start, "^") or (tokens[start].kind == "identifier" and tokens[start].value == "NodePath") else "string"
		return kind, atom[0].value
	return None


def _select(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, frame: _Frame, key: Key | None,
	default: Span | None,
) -> tuple[list[Span], bool]:
	if punct(tokens, frame.opening, "["):
		if key is None:
			return frame.items, True
		if key[0] == "int" and isinstance(key[1], int) and -len(frame.items) <= key[1] < len(frame.items):
			return [frame.items[key[1]]], False
		return [], False
	selected: list[Span] = []
	uncertain = key is None
	for left, right in frame.items:
		sep = frame.key_end.get(left)
		if sep is None:
			continue
		if punct(tokens, sep, "=") and sep == left + 1:
			item_key: Key | None = ("string", tokens[left].value)
		else:
			item_key = _key(tokens, groups, scope, (left, sep))
		if key is not None and item_key == key:
			default = None
		if key is None or item_key is None or item_key == key:
			selected.append((sep + 1, right))
			uncertain |= item_key is None
	if default is not None:
		selected.append(default)
	return selected, uncertain or len(selected) > 1


def _lookup_items(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope,
	frames: dict[int, _Frame], container: _Frame, end: int,
) -> tuple[int, list[Span], bool] | None:
	"""Use the native literal type to interpret the next operation. Never call a project method."""
	array = punct(tokens, container.opening, "[")
	default: Span | None = None
	key: Key | None
	if punct(tokens, end, "[") and end in frames:
		stop = frames[end].item
		key = _key(tokens, groups, scope, (end + 1, stop - 1))
	elif punct(tokens, end, ".") and end + 1 < len(tokens) and tokens[end + 1].kind == "identifier":
		name = tokens[end + 1].value
		if not punct(tokens, end + 2, "("):
			if array:
				return None
			stop, key = end + 2, ("string", name)
		else:
			call = frames.get(end + 2)
			if call is None:
				return None
			stop, args = call.item, call.items
			if array and not args and name in ("front", "back", "pop_front", "pop_back"):
				key = ("int", 0 if name.endswith("front") else -1)
			elif array and len(args) == 1 and name in ("get", "pop_at"):
				key = _key(tokens, groups, scope, args[0])
				# Array.get() rejects negative positions. Brackets and pop_at wrap them.
				if name == "get" and key and isinstance(key[1], int) and key[1] < 0:
					return None
			elif not array and name in ("get", "get_or_add") and len(args) in (1, 2):
				key = _key(tokens, groups, scope, args[0])
				if len(args) == 2:
					default = args[1]
			else:
				return None
	else:
		return None
	items, dynamic = _select(tokens, groups, scope, container, key, default)
	return stop, items, dynamic


def selections(tokens: list[SourceToken], groups: dict[int, int], scope: Scope) -> Iterator[Selection]:
	"""Close inner values first. A selection can produce a container for the next immediate lookup."""
	if not any(t.subscript_open or t.value in ("else", "[", "{") for t in tokens):
		return
	frames, choices = _structure(tokens)
	closing: dict[int, list[Selection]] = {}
	containers: dict[Span, tuple[list[_Frame], str]] = {}

	def schedule(span: Span, sources: list[Span], reason: str = "") -> Span:
		bounds = receiver_bounds(tokens, groups, *span)
		closing.setdefault(bounds[1], []).append(Selection(bounds, sources, reason))
		return bounds

	for opening, frame in frames.items():
		if not tokens[opening].subscript_open and tokens[opening].value in ("[", "{"):
			containers[schedule((opening, frame.item), [])] = ([frame], "")
	for choice in choices:
		schedule(choice.span, choice.sources, choice.uncertainty)
	for end in range(1, len(tokens) + 1):
		if end not in closing:
			continue
		for choice in sorted(closing.pop(end), key=lambda item: -item.span[0]):
			reason = choice.uncertainty
			if choice.sources:
				yield choice
				possible: list[_Frame] = []
				for source in choice.sources:
					nested, previous = containers.get(source, ([], ""))
					possible.extend(nested)
					if not nested or previous == "dynamic_index":
						reason = "dynamic_index"
					elif not reason:
						reason = previous
				if not possible:
					continue
				containers[choice.span] = possible, reason
			else:
				possible, reason = containers[choice.span]
			selected: list[Span] = []
			stop = end
			for candidate in possible:
				read = _lookup_items(tokens, groups, scope, frames, candidate, end)
				if read is None:
					reason = "dynamic_index"
					continue
				stop, items, dynamic = read
				selected.extend(items)
				if dynamic or not items:
					reason = "dynamic_index"
			if selected:
				schedule((choice.span[0], stop), selected, reason)
