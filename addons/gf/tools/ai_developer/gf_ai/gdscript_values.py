"""Structural value selections in a single GDScript expression. Never evaluate project code."""

from __future__ import annotations

from dataclasses import dataclass, field, replace

from .dependencies import SourceToken
from .gdscript_scopes import (
	ARRAY_CALLBACKS, NO_ELEMENT, ArrayCallback, Scope, _argument_vector, _callable_operand, _dispatch_sites,
	callback_operand, integer_literal, parentheses, punct, receiver_bounds, string_expression, ungroup,
)

Span = tuple[int, int]
Key = tuple[str, int | str]


@dataclass(frozen=True)
class _Mapped:
	"""A return expression evaluated with the item at one particular map position."""

	body: Span
	bindings: tuple[tuple[int, Slot], ...]


Slot = Span | _Mapped


def _span(slot: Slot) -> Span:
	return slot.body if isinstance(slot, _Mapped) else slot


@dataclass
class Selection:
	"""One receiver value drawn from complete operand ranges, excluding any conditions and keys."""

	span: Span
	sources: list[Slot]
	uncertainty: str = ""
	parameter: bool = False
	guaranteed: int = 0
	callback: Span | None = None
	mapped_span: Span | None = None
	return_span: Span | None = None


@dataclass
class _Frame:
	opening: int
	start: int
	items: list[Span] = field(default_factory=list)
	arms: list[Span] = field(default_factory=list)
	key_end: dict[int, int] = field(default_factory=dict)
	pluses: list[int] = field(default_factory=list)
	condition: bool = False
	item: int = 0

	def finish_sum(self, end: int, sums: dict[Span, list[Span]]) -> None:
		if self.pluses:
			starts = [self.start, *(p + 1 for p in self.pluses)]
			sums[self.start, end] = list(zip(starts, [*self.pluses, end], strict=True))
			self.pluses.clear()

	def finish(self, end: int, results: list[Selection], sums: dict[Span, list[Span]]) -> None:
		self.finish_sum(end, sums)
		if self.arms and not self.condition and self.start < end:
			self.arms.append((self.start, end))
			results.append(Selection((self.arms[0][0], end), self.arms, "conditional_receiver"))
		self.start = end + 1
		self.arms = []
		self.condition = False


def _structure(tokens: list[SourceToken]) -> tuple[dict[int, _Frame], list[Selection], dict[Span, list[Span]]]:
	"""Split at the current delimiter depth. A statement boundary also ends the final else arm."""
	frames = [_Frame(-1, 0)]
	closed: dict[int, _Frame] = {}
	choices: list[Selection] = []
	sums: dict[Span, list[Span]] = {}
	for i, token in enumerate(tokens):
		frame = frames[-1]
		word = token.value
		if token.kind == "identifier":
			if word == "if" and i > frame.start and not frame.condition:
				frame.finish_sum(i, sums)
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
		if word == "+" and i > frame.start and not frame.condition:
			frame.pluses.append(i)
		elif word in ("(", "[", "{"):
			frames.append(_Frame(i, i + 1, item=i + 1))
		elif word in (")", "]", "}", ","):
			frame.finish(i, choices, sums)
			if frame.item < i:
				frame.items.append((frame.item, i))
			frame.item = i + 1
			if word != "," and len(frames) > 1:
				closed[frame.opening] = frames.pop()
		elif word in (":", "=") and not frame.condition:
			if word == "=" and (punct(tokens, i + 1, "=") or punct(tokens, i - 1, "=")):
				continue
			frame.finish(i, choices, sums)
			if punct(tokens, frame.opening, "{"):
				frame.key_end.setdefault(frame.item, i)
	frames[0].finish(len(tokens), choices, sums)
	return closed, choices, sums


def _key(tokens: list[SourceToken], groups: dict[int, int], scope: Scope, span: Span) -> Key | None:
	start, end = ungroup(tokens, groups, *span)
	if start >= end:
		return None
	if (number := integer_literal(tokens, start, end)) is not None:
		return "int", number
	if start + 1 == end and tokens[start].kind == "identifier" and tokens[start].value in ("true", "false", "null"):
		return "constant", tokens[start].value
	atom = string_expression(tokens, groups, start, scope.resolve)
	if atom is not None and atom[1] == end:
		return ("path" if atom[0].kind == "node_path" else "string"), atom[0].value
	return None


@dataclass
class _Container:
	"""Ordered operand spans. A missing key column denotes an Array, including keys() and values()."""

	items: list[Slot]
	keys: list[tuple[Key | None, Slot]] | None = None
	ordered: bool = True

	@property
	def array(self) -> bool:
		return self.keys is None

	def iterated(self) -> list[Slot]:
		return self.items if self.keys is None else [span for _, span in self.keys]

	def select(self, key: Key | None, default: Span | None = None) -> tuple[list[Slot], bool]:
		if self.keys is None:
			if not self.ordered or key is None:
				return self.items, True
			if key[0] == "int" and isinstance(key[1], int) and -len(self.items) <= key[1] < len(self.items):
				return [self.items[key[1]]], False
			return [], False
		selected: list[Slot] = []
		uncertain = key is None
		for (item_key, _), value in zip(self.keys, self.items, strict=True):
			if key is not None and item_key == key:
				default = None
			if key is None or item_key is None or item_key == key:
				selected.append(value)
				uncertain |= item_key is None
		if default is not None:
			selected.append(default)
		return selected, uncertain or len(selected) > 1


def _literal(tokens: list[SourceToken], groups: dict[int, int], scope: Scope, frame: _Frame) -> _Container:
	if punct(tokens, frame.opening, "["):
		return _Container(frame.items)
	items: list[Span] = []
	keys: list[tuple[Key | None, Span]] = []
	for left, right in frame.items:
		sep = frame.key_end.get(left)
		if sep is None:
			continue
		# In {Gf = value} the key is a string. Keep the position without resolving an identifier.
		if punct(tokens, sep, "=") and sep == left + 1:
			keys.append((("string", tokens[left].value), (sep, sep)))
		else:
			keys.append((_key(tokens, groups, scope, (left, sep)), (left, sep)))
		items.append((sep + 1, right))
	known = {key for key, _ in keys if key is not None}
	# Two computed keys may collapse into one entry and change all subsequent positions.
	return _Container(items, keys, len(keys) < 2 or len(known) == len(keys))


@dataclass(frozen=True)
class _Callback:
	parameters: dict[int, str | int | Span]
	body: Span
	identity: str | int | Span | None
	returned: frozenset[int]
	vectors: dict[Slot, tuple[Span, ...]]

	def argument(self, source: str | int | Span, item: Slot) -> Slot:
		"""A forwarded Callable.callv selects a column of each visited argument vector."""
		if isinstance(source, int):
			return self.vectors[item][source]
		return item if source == "item" else source


def _operand(tokens: list[SourceToken], groups: dict[int, int], span: Span) -> Span:
	# Grouping, awaiting an ordinary value and upcasting a Node do not reorder map slots.
	left, right = ungroup(tokens, groups, *span)
	while left < right:
		if tokens[left].value == "await":
			left, right = ungroup(tokens, groups, left + 1, right)
		elif right >= left + 3 and tokens[right - 2].value == "as" and tokens[right - 1].value in ("Node", "Object", "Variant"):
			left, right = ungroup(tokens, groups, left, right - 2)
		else:
			break
	return left, right


def _operands(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, span: Span, *, follow_callbacks: bool = False,
) -> list[Span]:
	"""Follow definite native selections and both conditional arms, without running nested callbacks."""
	left, right = _operand(tokens, groups, span)
	if right <= left + 1:
		return [(left, right)]
	expr = tokens[left:right]
	# Reuse the selection graph for nested return values. A probe may follow
	# the whole graph but must not launch another probe for each child.
	if not follow_callbacks and any(t.value in ARRAY_CALLBACKS for t in expr):
		return [(left, right)]
	choices, _ = selections(expr, parentheses(expr), scope, probing=True)
	links: dict[Span, list[Span]] = {}
	for choice in choices:
		if choice.uncertainty == "dynamic_index":
			continue
		start, stop = choice.span
		links[left + start, left + stop] = [_operand(tokens, groups, (left + a, left + b)) for a, b in choice.sources]
	pending = [(left, right)]
	leaves: list[Span] = []
	expanded: set[Span] = set()
	while pending:
		item = pending.pop()
		if item in links:
			if item in expanded:
				# A fold may feed its previous result back to its own accumulator.
				continue
			expanded.add(item)
			pending.extend(links[item])
		else:
			leaves.append(item)
	return leaves


def _callback(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, rule: ArrayCallback, args: list[Span], probing: bool,
	operands: dict[int, int], possible: list[_Container],
) -> _Callback | None:
	if rule.argument >= len(args):
		return None
	span = args[rule.argument]
	start, stop, inputs = callback_operand(tokens, operands, operands, rule, span)
	if start >= stop or tokens[start].kind != "inline_lambda":
		return None
	vectors = {}
	if inputs is None and rule.parameters == ("item",) and any(tokens[i].value == "callv" for i in range(stop, span[1])):
		width = None
		for view in possible:
			for item in view.items:
				if isinstance(item, _Mapped):
					return None
				vector = _argument_vector(tokens, operands, (item,))
				if vector is None or (width is not None and len(vector) != width):
					return None
				width = len(vector)
				vectors[item] = vector
		start, stop, inputs = callback_operand(tokens, operands, operands, rule, span, vector_size=width)
	if inputs is None:
		return None
	body = next(n + 1 for n in range(start, stop) if tokens[n].value == "return")
	names = [t.parameter_binding for t in tokens[start:body] if t.kind == "parameter"]
	if len(names) != len(inputs):
		return None
	params = dict(zip(names, inputs, strict=True))
	identity = None
	returned: frozenset[int] = frozenset()
	if rule.result in ("map", "fold"):
		leaves = _operands(tokens, groups, scope, (body, stop), follow_callbacks=not probing)
		if leaves and all(b == a + 1 and tokens[a].parameter_binding in params for a, b in leaves):
			roles = {params[tokens[a].parameter_binding] for a, _ in leaves}
			if len(roles) == 1:
				identity = roles.pop()
				returned = frozenset(a for a, _ in leaves)
	return _Callback(params, (body, stop), identity, returned, vectors)


def _may_be_null(tokens: list[SourceToken], groups: dict[int, int], scope: Scope, span: Span) -> bool:
	"""A nullable reduce seed can select the first item even when an argument was supplied."""
	for left, right in _operands(tokens, groups, scope, span):
		key = _key(tokens, groups, scope, (left, right))
		if key:
			if key == ("constant", "null"):
				return True
			continue
		if right == left + 1 and tokens[left].kind == "identifier":
			name = tokens[left].value
			if name == "self" or scope.resolve(name) == name:
				continue
		return True
	return False


def _callback_flow(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, method: str,
	args: list[Span], callback: _Callback | None, view: _Container,
) -> tuple[dict[str, list[Slot]], list[Slot], str]:
	"""Bind native input roles and distinguish possible visits from unconditional ones."""
	rule = ARRAY_CALLBACKS[method]
	items = view.items
	origins = {"item": items}
	visits = rule.visits if view.ordered else "unknown"
	result: list[Slot] = []
	if method in ("find_custom", "rfind_custom") and view.ordered:
		start = _key(tokens, groups, scope, args[1]) if len(args) > 1 else None
		if start and start[0] == "int":
			offset = int(start[1])
			if method == "rfind_custom":
				# A reverse start outside either bound resets to the last item.
				if -len(items) <= offset < len(items):
					origins["item"] = items[:(offset if offset >= 0 else len(items) + offset) + 1]
			else:
				origins["item"] = items[offset:] if offset >= 0 else []
		elif len(args) > 1:
			visits = "unknown"
		if method == "rfind_custom":
			origins["item"] = origins["item"][::-1]
	elif method == "sort_custom" and len(items) < 2:
		origins["item"] = []
	elif method == "bsearch_custom":
		before = ("constant", "true") if len(args) < 3 else _key(tokens, groups, scope, args[2])
		origins["key"] = [args[0]] if items and args else []
		if before == ("constant", "false"):
			origins["key"], origins["item"] = items, origins["key"]
		elif before != ("constant", "true"):
			origins["item"] = origins["key"] = items + origins["key"]
	elif rule.result == "fold":
		explicit = len(args) > 1 and _key(tokens, groups, scope, args[1]) != ("constant", "null")
		seed = [args[1]] if explicit else (items[:1] if view.ordered else items)
		steps = items if explicit or not view.ordered else items[1:]
		origins["item"] = steps
		origins["accumulator"] = list(seed) if steps else []
		result = seed
		if steps and not callback:
			result = seed + steps
		elif steps and callback and callback.identity != "accumulator":
			# After the first call the return value feeds the next accumulator.
			if callback.identity == "item":
				result = steps[-1:] if view.ordered else steps
				previous = steps[:-1] if view.ordered else steps
			else:
				result = [callback.identity or callback.body]
				previous = result if len(steps) > 1 else []
			origins["accumulator"].extend(previous)
		if explicit and steps and _may_be_null(tokens, groups, scope, args[1]):
			# The null branch starts at the second item and may bypass the callback entirely.
			visits = "unknown"
			first = items[:1] if view.ordered else items
			if len(items) > 1:
				origins["accumulator"].extend(first)
			if len(items) == 1 or not callback or callback.identity == "accumulator":
				result = result + first
		if not view.ordered and steps:
			result = list(dict.fromkeys(seed + result))
	return origins, result, visits


def _vector_items(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, operands: dict[int, int], span: Span,
) -> list[Span]:
	items = []
	for part in _operands(tokens, groups, scope, span):
		items.extend(_argument_vector(tokens, operands, (part,)) or ())
	return items


def _uncertain_inputs(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, operands: dict[int, int], span: Span,
) -> list[Span] | None:
	"""A lost bindv/unbind mapping can still have reachable receiver candidates."""
	start, stop, layers = _callable_operand(tokens, operands, operands, *span)
	if start >= stop or tokens[start].kind != "inline_lambda":
		return None
	inputs: list[Span] = []
	for left, right, op in layers:
		if isinstance(op, tuple):
			inputs.extend(op)
		elif op is None and tokens[left - 2].value == "bindv":
			inputs.extend(_vector_items(tokens, groups, scope, operands, (left, right)))
	return inputs


def _callback_selections(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, method: str, args: list[Span],
	callback: _Callback | None, possible: list[_Container], reason: str, forwarded: set[int], member: int,
	operands: dict[int, int],
) -> tuple[list[Selection], list[Slot]]:
	"""Link each parameter read to its operands. Opaque callables keep just the reachable evidence."""
	rule = ARRAY_CALLBACKS[method]
	sources: dict[str, list[Slot]] = {role: [] for role in rule.parameters}
	folded: list[Slot] = []
	for view in possible:
		origins, result, visits = _callback_flow(tokens, groups, scope, method, args, callback, view)
		for role, spans in origins.items():
			sources[role].extend(spans)
		folded.extend(result)
	if not callback:
		inputs = [item for spans in sources.values() for item in spans]
		if inputs and rule.argument < len(args) and operands:
			span = args[rule.argument]
			start, stop, _ = callback_operand(tokens, operands, operands, rule, span)
			if start < stop and tokens[start].kind == "inline_lambda":
				if any(tokens[i].value == "callv" for i in range(stop, span[1])):
					inputs = [part for item in inputs for part in _vector_items(tokens, groups, scope, operands, _span(item))]
				inputs.extend(_uncertain_inputs(tokens, groups, scope, operands, span) or [])
		opaque = Selection((member, member + 1), inputs, "dynamic_index")
		if rule.argument < len(args) and rule.parameters == ("item",):
			opaque.callback = args[rule.argument]
			if len(possible) == 1 and not reason:
				opaque.guaranteed = {"all": len(inputs), "first": 1}.get(visits, 0)
		return [opaque] if inputs else [], folded
	params = callback.parameters
	bindings: list[Selection] = []
	for pos in range(*callback.body):
		param = tokens[pos]
		if pos in callback.returned or param.kind != "parameter" or param.parameter_binding not in params:
			continue
		source = params[param.parameter_binding]
		if isinstance(source, int):
			inputs = [callback.argument(source, item) for item in sources["item"]]
		else:
			inputs = sources[source] if isinstance(source, str) else ([source] if any(sources.values()) else [])
		if not inputs:
			continue
		uncertain = "dynamic_index" if pos in forwarded or visits == "unknown" else reason
		guaranteed = 0
		if not uncertain and len(possible) == 1:
			# Predicates can short-circuit. Comparators need not see every element.
			guaranteed = {"all": len(inputs), "first": 1}.get(visits, 0)
		bindings.append(Selection((pos, pos + 1), inputs, uncertain, parameter=True, guaranteed=guaranteed))
	return bindings, folded


def _transform(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope,
	value: _Container, method: str, args: list[Span], callback: _Callback | None,
) -> _Container | None:
	"""Transform slots without interpreting the elements or running the caller's code."""
	if method in ("duplicate", "duplicate_deep") and len(args) <= 1:
		return value
	if not value.array and not args and method in ("keys", "values"):
		return _Container(value.iterated() if method == "keys" else value.items, ordered=value.ordered)
	if not value.array:
		return None
	if method == "slice" and 1 <= len(args) <= 4:
		# The fourth (deep) argument has no effect on the selected positions.
		bounds = [_key(tokens, groups, scope, span) for span in args[:3]]
		if value.ordered and all(key and key[0] == "int" for key in bounds):
			indices = [int(key[1]) for key in bounds if key]
			if len(indices) < 3 or indices[2]:
				positions = slice(indices[0], None) if len(indices) == 1 else slice(*indices)
				return _Container(value.items[positions])
		return _Container(value.items, ordered=False)
	if method == "filter":
		predicate = _key(tokens, groups, scope, callback.body) if callback else None
		if predicate == ("constant", "true"):
			return value
		if predicate == ("constant", "false"):
			return _Container([])
		return _Container(value.items, ordered=False)
	if method == "map" and len(args) == 1:
		if callback:
			if callback.identity == "item":
				return value
			if isinstance(callback.identity, (int, tuple)):
				return _Container([callback.argument(callback.identity, item) for item in value.items], ordered=value.ordered)
			slots = [
				_Mapped(callback.body, tuple((p, callback.argument(source, item)) for p, source in callback.parameters.items()))
				for item in value.items
			]
			return _Container(slots, ordered=value.ordered)
		return _Container(value.items, ordered=False)
	return None


def _native_call(
	tokens: list[SourceToken], frames: dict[int, _Frame], end: int, array: bool,
) -> tuple[str, int, list[Span]] | None:
	"""Array methods also support immediate Callable dispatch. Dictionary properties read keys."""
	if not punct(tokens, end, ".") or end + 1 >= len(tokens) or tokens[end + 1].kind != "identifier":
		return None
	member = tokens[end + 1]
	if not array and member.dispatch:
		return None
	if not punct(tokens, end + 2, "(") or end + 2 not in frames:
		return None
	call = frames[end + 2]
	return ("" if member.dispatch == "callv" else member.value), call.item, call.items


def _lookup_items(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope,
	frames: dict[int, _Frame], container: _Container, end: int,
) -> tuple[int, list[Slot], bool] | None:
	"""Use the native literal type to interpret the next operation. Never call a project method."""
	array = container.array
	default: Span | None = None
	key: Key | None
	if punct(tokens, end, "[") and end in frames:
		stop = frames[end].item
		key = _key(tokens, groups, scope, (end + 1, stop - 1))
	elif punct(tokens, end, ".") and end + 1 < len(tokens) and tokens[end + 1].kind == "identifier":
		name = tokens[end + 1].value
		native = _native_call(tokens, frames, end, array)
		if native is None:
			if array or (not tokens[end + 1].dispatch and punct(tokens, end + 2, "(")):
				return None
			stop, key = end + 2, ("string", name)
		else:
			name, stop, args = native
			if array and not args and name == "pick_random":
				return stop, container.items, not container.ordered or len(container.items) > 1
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
			elif not array and name == "find_key":
				return stop, container.iterated(), True
			elif name in NO_ELEMENT:
				return None
			else:
				candidates = list(container.items)
				if not array:
					candidates.extend(container.iterated())
				if name == "reduce" and len(args) == 2:
					candidates.append(args[1])
				return stop, candidates, True
	else:
		return None
	items, dynamic = container.select(key, default)
	return stop, items, dynamic


def _merged(left: _Container, right: _Container, overwrite: Key | None) -> _Container:
	"""Dictionary.merged keeps the position of an existing key, even when replacing its value."""
	assert left.keys is not None and right.keys is not None
	keys, items = list(left.keys), list(left.items)
	positions = {key: i for i, (key, _) in enumerate(keys)}
	if (
		not left.ordered or not right.ordered or None in positions
		or any(key is None for key, _ in right.keys) or overwrite not in (("constant", "true"), ("constant", "false"))
	):
		return _Container(items + right.items, keys + right.keys, ordered=False)
	for entry, item in zip(right.keys, right.items, strict=True):
		key = entry[0]
		if key not in positions:
			positions[key] = len(items)
			keys.append(entry)
			items.append(item)
		elif overwrite[1] == "true":
			items[positions[key]] = item
	return _Container(items, keys)


def selections(
	tokens: list[SourceToken], groups: dict[int, int], scope: Scope, *, probing: bool = False,
) -> tuple[list[Selection], dict[Span, tuple[list[_Container], str]]]:
	"""Close inner values first. A selection can produce a container for the next immediate lookup."""
	if not any(t.subscript_open or t.kind == "inline_lambda" or t.value in ("else", "[", "{") for t in tokens):
		return [], {}
	frames, choices, sums = _structure(tokens)
	# Passing a callback parameter to an unknown function, including in a literal,
	# leaves the modeled boundary. Calling a member on it is handled separately.
	forwarded: set[int] = set()
	operands: dict[int, int] = {}
	if any(t.kind == "inline_lambda" for t in tokens):
		# bindv accepts whole Array literals. Include the balanced collection
		# delimiters in the same bidirectional map as call parentheses.
		for left, frame in frames.items():
			operands[left] = frame.item - 1
			operands[frame.item - 1] = left
		# Known direct applications have already projected their return. Only
		# the ones with an opaque argument map still carry a lambda receiver.
		for span in _dispatch_sites(tokens, operands):
			opening = span[1] + 2
			if opening not in frames:
				continue
			inputs = _uncertain_inputs(tokens, groups, scope, operands, span)
			if inputs is not None:
				for item in frames[opening].items:
					if tokens[opening - 1].value == "callv":
						inputs.extend(_vector_items(tokens, groups, scope, operands, item))
					else:
						inputs.append(item)
				# A zero-argument call with no captured inputs has no source to project.
				if inputs:
					choices.append(Selection((span[0], frames[opening].item), inputs, "dynamic_index"))
		pending = [arg for i, frame in frames.items() if tokens[i].call_open for arg in frame.items]
		while pending:
			left, right = _operand(tokens, groups, pending.pop())
			if right == left + 1 and tokens[left].kind == "parameter":
				forwarded.add(left)
			elif left in frames and frames[left].item == right and tokens[left].value in ("[", "{"):
				container = _literal(tokens, groups, scope, frames[left])
				pending.extend(container.items)
				if not container.array:
					pending.extend(container.iterated())
	closing: dict[int, list[Selection]] = {}
	results: list[Selection] = []
	containers: dict[Span, tuple[list[_Container], str]] = {}
	merges: dict[int, tuple[int, list[_Container], str, list[Span]]] = {}
	arrays: dict[Span, list[Span]] = {}
	# Aliases of single-position lookups, e.g. {service: [x].front()}.
	aliases: dict[Span, Slot] = {}

	def bind(view: _Container, context: _Mapped) -> _Container:
		# Project a wrapper only when selected. Its members share the same lexical
		# binding, including nested literals. The callback itself still visits every item.
		def member(slot: Slot) -> Slot:
			if isinstance(slot, _Mapped):
				return slot
			slot = aliases.get(slot, slot)
			if isinstance(slot, _Mapped):
				return slot
			left, right = _operand(tokens, groups, slot)
			if right == left + 1:
				for parameter, value in context.bindings:
					if tokens[left].parameter_binding == parameter:
						return value
			return replace(context, body=slot) if slot in containers else slot

		keys = [(key, member(slot)) for key, slot in view.keys] if view.keys is not None else None
		return _Container([member(item) for item in view.items], keys, view.ordered)

	def enqueue(edge: Selection) -> Span:
		edge.span = receiver_bounds(tokens, groups, *edge.span)
		closing.setdefault(edge.span[1], []).append(edge)
		return edge.span

	def schedule(span: Span, sources: list[Slot], reason: str = "") -> Span:
		return enqueue(Selection(span, sources, reason))

	for opening, frame in frames.items():
		if not tokens[opening].subscript_open and tokens[opening].value in ("[", "{"):
			containers[schedule((opening, frame.item), [])] = ([_literal(tokens, groups, scope, frame)], "")
	for choice in choices:
		schedule(choice.span, choice.sources, choice.uncertainty)
	for expression, terms in sums.items():
		arrays[schedule(expression, [])] = terms
	for end in range(1, len(tokens) + 1):
		# The argument can itself be a selection. Resolve it after its final postfix operation.
		if end in merges:
			start, bases, reason, args = merges[end]
			others, other_reason = containers.get(args[0], ([], ""))
			others = [other for other in others if not other.array]
			overwrite = _key(tokens, groups, scope, args[1]) if len(args) == 2 else ("constant", "false")
			if len(bases) == len(others) == 1 and not other_reason:
				merged = _merged(bases[0], others[0], overwrite)
				views = [merged]
				if not merged.ordered:
					reason = "dynamic_index"
			else:
				views, reason = bases + others, "dynamic_index"
			containers[schedule((start, end), [])] = views, reason
		if end not in closing:
			continue
		for choice in sorted(closing.pop(end), key=lambda item: -item.span[0]):
			reason = choice.uncertainty
			if choice.span in arrays:
				# Resolve the whole sum once. Unknown operands can shift positions, but cannot
				# erase the known elements that a subsequent lookup could still return.
				items: list[Slot] = []
				ordered = True
				for term in arrays[choice.span]:
					nested, previous = containers.get(term, ([], ""))
					ordered &= len(nested) == 1 and not previous
					for value in nested:
						ordered &= value.array and value.ordered
						if value.array:
							items.extend(value.items)
				if not items:
					continue
				possible = [_Container(items, ordered=ordered)]
				containers[choice.span] = possible, reason
			elif choice.sources:
				results.append(choice)
				if not choice.parameter and not reason and len(choice.sources) == 1:
					source = choice.sources[0]
					aliases[choice.span] = source if isinstance(source, _Mapped) else aliases.get(source, source)
				possible: list[_Container] = []
				for source in choice.sources:
					nested, previous = containers.get(_span(source), ([], ""))
					if isinstance(source, _Mapped):
						nested = [bind(view, source) for view in nested]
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
			start = choice.span[0]
			# Native typed and untyped constructors copy the first argument's positions.
			if start >= 2 and punct(tokens, start - 1, "(") and start - 1 in frames:
				kind = tokens[start - 2].value
				call = frames[start - 1]
				if (
					kind in ("Array", "Dictionary") and scope.resolve(kind) == kind
					and not punct(tokens, start - 3, ".") and len(call.items) in (1, 4 if kind == "Array" else 7)
					and call.items[0] == choice.span and all((kind == "Array") == frame.array for frame in possible)
				):
					copied = schedule((start - 2, call.item), [])
					containers[copied] = possible, reason
					continue
			# An identity cast can be grouped and followed by another selection, loop or match.
			if end + 1 < len(tokens) and tokens[end].kind == "identifier" and tokens[end].value == "as":
				kind = tokens[end + 1].value
				if kind in ("Array", "Dictionary", "Variant"):
					stop = end + 2
					if stop in frames and punct(tokens, stop, "["):
						stop = frames[stop].item
					matching = [frame for frame in possible if kind == "Variant" or (kind == "Array") == frame.array]
					if matching:
						cast = schedule((choice.span[0], stop), [])
						containers[cast] = matching, reason if len(matching) == len(possible) else "dynamic_index"
					continue
			# Keep the resulting container available to every consumer, including for, match,
			# constructors, nested selections and subsequent transforms.
			array = all(view.array for view in possible)
			native = _native_call(tokens, frames, end, array)
			# A suite has its own lexical statements. Dynamic dispatch can also leave
			# the arguments unknown, even for a known native method.
			if array and punct(tokens, end, ".") and end + 1 < len(tokens):
				suite = (
					native is None and tokens[end + 1].value not in ARRAY_CALLBACKS and punct(tokens, end + 2, "(")
					and any(t.value == "func" for t in tokens[end + 3:])
				)
				opaque = native and not native[0] and tokens[end + 1].value in ARRAY_CALLBACKS
				if suite or opaque:
					results.append(Selection((end + 1, end + 2), [item for v in possible for item in v.items], "dynamic_index"))
			if native is not None:
				method, stop, args = native
				rule = ARRAY_CALLBACKS.get(method) if array else None
				callback = _callback(tokens, groups, scope, rule, args, probing, operands, possible) if rule else None
				if rule:
					bindings, folded = _callback_selections(
						tokens, groups, scope, method, args, callback, possible, reason, forwarded, end + 1, operands,
					)
					for binding in bindings:
						if binding.parameter:
							if rule.result == "map" and callback and len(callback.parameters) == 1:
								binding.mapped_span = (start, stop)
								binding.return_span = callback.body
							enqueue(binding)
						else:
							if rule.result == "map" and binding.callback:
								binding.mapped_span = (start, stop)
							results.append(binding)
					if rule.result == "fold":
						if folded:
							schedule((start, stop), folded, reason if callback or not bindings else "dynamic_index")
						continue
				if method == "merged" and len(args) in (1, 2) and all(not value.array for value in possible):
					merges[stop] = start, possible, reason, args
					continue
				mapped = [_transform(tokens, groups, scope, value, method, args, callback) for value in possible]
				views = [view for view in mapped if view is not None]
				if views:
					next_span = schedule((start, stop), [])
					containers[next_span] = views, reason if len(views) == len(possible) else "dynamic_index"
					continue
			selected: list[Slot] = []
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
	# Receiver analysis uses lexical spans after all positional substitutions.
	for edge in results:
		edge.sources = list(map(_span, edge.sources))
	return results, containers


def collection_sources(
	tokens: list[SourceToken], scope: Scope, pattern: list[SourceToken] | None,
) -> dict[int, tuple[list[Span], bool]]:
	"""Project loop items or match bindings from the same containers used by immediate lookups."""
	groups = parentheses(tokens)
	_, containers = selections(tokens, groups, scope)
	possible, reason = containers.get((0, len(tokens)), ([], ""))
	dynamic = reason == "dynamic_index"
	if not possible:
		return {}
	if pattern is None:
		items: list[Span] = []
		for frame in possible:
			items.extend(map(_span, frame.iterated()))
			dynamic |= not frame.ordered
		return {0: (items, dynamic)}

	result: dict[int, tuple[list[Span], bool]] = {}
	layout = _structure(pattern)[0].get(0)
	if not layout or layout.item != len(pattern):
		return result
	pattern_groups = parentheses(pattern)
	for index, (left, right) in enumerate(layout.items):
		sep = layout.key_end.get(left)
		start = sep + 1 if sep is not None else left
		if right != start + 2 or pattern[start].value != "var":
			continue
		key: Key | None = ("int", index) if sep is None else _key(pattern, pattern_groups, scope, (left, sep))
		values: list[Span] = []
		unknown = dynamic
		for frame in possible:
			if frame.array != (pattern[0].value == "["):
				continue
			found, uncertain = frame.select(key)
			values.extend(map(_span, found))
			unknown |= uncertain
		result[start + 1] = values, unknown
	return result
