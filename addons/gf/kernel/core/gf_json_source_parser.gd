# 有界 JSON 数字和结构解析。对话制作工具可同时采集 JSON Pointer 源位置。
extends RefCounted


# --- 枚举 ---

## 制作工具立即报错。运行时可保留末值，或在验证完整文档后拒绝首次重名。
## [br]
## @api framework_internal
enum DuplicatePolicy {
	REJECT,
	KEEP_LAST,
	DEFER,
}


# --- 常量 ---

## 连续普通码点达到此长度后批量查找边界，转义密集时避免反复调用正则。
## [br]
## @api private
const _STRING_RUN: int = 64


# --- 私有变量 ---

## 制作工具请求时记录每个键和值的位置，运行时仅保留失败位置。
## [br]
## @api private
var _capture_spans: bool = true

## 本次解析的重复成员处理策略。
## [br]
## @api private
var _duplicate_policy: DuplicatePolicy = DuplicatePolicy.REJECT

## 每次解析独立使用的普通字符串边界匹配器，首次遇到长片段时编译。
## [br]
## @api private
var _boundary: RegEx

## 本次解析暂存的第一处重复键位置。
## [br]
## @api private
var _first_duplicate: Dictionary = {}

## 将已通过词法校验的小数或指数交给当前文档的数值策略。
## [br]
## @api private
var _decode_float: Callable

## 当前值的已转义路径段。无来源映射时，只在错误处生成完整 Pointer。
## [br]
## @api private
var _tokens: PackedStringArray = []

## 当前 strict JSON 文本输入。
## [br]
## @api private
## [br]
var _text: String = ""

## 当前输入的 String 长度缓存。
## [br]
## @api private
## [br]
var _text_length: int = 0

## 解析游标的当前位置。
## [br]
## @api private
## [br]
var _index: int = 0

## 解析游标当前所在的行号，初始为 1。
## [br]
## @api private
## [br]
var _line: int = 1

## 解析游标当前所在的列号，初始为 1。
## [br]
## @api private
## [br]
var _column: int = 1

## 标记上一个 codepoint 是否为 CR，用于识别 CRLF 行尾。
## [br]
## @api private
## [br]
var _previous_was_cr: bool = false

## 本次解析接受的最大容器深度。
## [br]
## @api private
## [br]
var _max_depth: int = 1

## 本次解析接受的最大节点数量。
## [br]
## @api private
## [br]
var _max_nodes: int = 1

## 单个 JSON 字符串接受的最大 UTF-8 字节数。
## [br]
## @api private
## [br]
var _max_string_bytes: int = 1

## 本次解析已经预留的节点数量。
## [br]
## @api private
## [br]
var _node_count: int = 0

## 本次解析已读取字符串及对象键的 UTF-8 字节数。
## [br]
## @api private
## [br]
var _string_byte_count: int = 0

## JSON Pointer 到值 token 来源片段的映射。
## [br]
## @api private
## [br]
var _value_spans: Dictionary = {}

## JSON Pointer 到对象 member 名称来源片段的映射。
## [br]
## @api private
## [br]
var _key_spans: Dictionary = {}

## 本次解析记录的首个错误信息。
## [br]
## @api private
## [br]
var _error: Dictionary = {}


# --- 框架内部方法 ---

## 返回普通字符串片段的开区间终点，遇到引号、转义、控制字符或代理码位时停止。
## [br]
## @api framework_internal
## [br]
## @param text: 原始 JSON 文本。
## [br]
## @param start: 待扫描的首个码点。
## [br]
## @param stop: 本次允许扫描的开区间终点。
## [br]
## @param boundary: 当前解析独占的匹配器。
## [br]
## @return: 特殊字符下标或 stop。
static func _plain_run_end(
	text: String,
	start: int,
	stop: int,
	boundary: RegEx
) -> int:
	var index: int = start
	while index < stop:
		if index - start == _STRING_RUN:
			if not boundary.is_valid():
				var _compiled: Error = boundary.compile(r'["\\\x00-\x1f\x{d800}-\x{dfff}]')
			var found: RegExMatch = boundary.search(
				text,
				index,
				stop
			)
			return stop if found == null else found.get_start()
		var code: int = text.unicode_at(index)
		if (
			code == 34
			or code == 92
			or code < 32
			or (
				code >= 0xd800
				and code <= 0xdfff
			)
		):
			break
		index += 1
	return index


## 允许作为值起点的容器、字符串、数字和关键字。分隔符与文档末尾不消耗节点预算。
## [br]
## @api framework_internal
## [br]
## @param code: 当前码点或文档结束标记。
## [br]
## @return: 是否可能开始一个 JSON 值。
static func _is_value_start(code: int) -> bool:
	match code:
		123, 91, 34, 45, 116, 102, 110:
			return true
	return code >= 48 and code <= 57


## 解析严格 JSON，按需记录键和值的源码位置。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @param text: 待解析的 UTF-8 JSON 文本。
## [br]
## @param limits: 已由调用方校验的深度、节点与字符串字节预算。
## [br]
## @schema limits: Dictionary，包含 max_depth、max_nodes、max_string_bytes 及可选 capture_spans。
## [br]
## @return: 严格 JSON 值、来源位置与稳定错误字段组成的解析报告。
## [br]
## @schema return: Dictionary 含 ok、value、value_spans、key_spans、node_count、string_byte_count、error_kind、error、pointer、span 和 metadata。延迟检查时若 first_duplicate 非空，value 只用于检查根类型。
## [br]
## @param decode_float: 将一个合法浮点 token 转为含 ok 和 value 的结果。
## [br]
## @param duplicate_policy: 重复成员的处理策略，默认立即报错。
func parse_text(
	text: String,
	limits: Dictionary,
	decode_float: Callable,
	duplicate_policy: DuplicatePolicy = DuplicatePolicy.REJECT
) -> Dictionary:
	_decode_float = decode_float
	_text = text
	_text_length = text.length()
	_index = 0
	_line = 1
	_column = 1
	_previous_was_cr = false
	_capture_spans = limits.get("capture_spans", true)
	_duplicate_policy = duplicate_policy
	_boundary = RegEx.new()
	_first_duplicate = {}
	_max_depth = _read_positive_limit(limits, "max_depth")
	_max_nodes = _read_positive_limit(limits, "max_nodes")
	_max_string_bytes = _read_positive_limit(limits, "max_string_bytes")
	_node_count = 0
	_string_byte_count = 0
	_value_spans.clear()
	_key_spans.clear()
	_error.clear()

	_skip_whitespace()
	_tokens.clear()
	var value: Variant = _parse_document()
	if _has_error():
		return _make_failure_result()
	_skip_whitespace()
	if _index != _text_length:
		_set_error(
			&"invalid_json",
			"Strict JSON contains trailing content after the root value.",
			"",
			_make_current_span()
		)
		return _make_failure_result()
	return {
		"ok": true,
		"value": value,
		"value_spans": _value_spans.duplicate(true),
		"key_spans": _key_spans.duplicate(true),
		"node_count": _node_count,
		"string_byte_count": _string_byte_count,
		"error_kind": &"",
		"error": "",
		"pointer": "",
		"span": {},
		"metadata": {},
		"first_duplicate": _first_duplicate,
	}


# --- 私有/辅助方法 ---

## 使用显式容器栈。每次循环读取一个值、一个成员或一个结束分隔符。
## [br]
## @api private
func _parse_document() -> Variant:
	var frames: Array[Dictionary] = []
	var value: Variant
	var read_value: bool = true
	while not _has_error():
		if read_value:
			_skip_whitespace()
			var pointer: String = _current_pointer()
			var start: Vector3i = Vector3i(
				_index,
				_line,
				_column
			)
			var codepoint: int = _peek()
			if not _is_value_start(codepoint):
				_set_error(
					&"invalid_json",
					"Strict JSON expected a value.",
					pointer,
					_make_current_span()
				)
				break
			if not _reserve_node(
				pointer,
				_line,
				_column
			):
				break
			if codepoint == 91 or codepoint == 123:
				if frames.size() >= _max_depth:
					_set_budget_error(
						"max_depth",
						"JSON nesting exceeds max_depth.",
						pointer,
						_make_current_span()
					)
					break
				var contents: Variant = []
				if codepoint == 123:
					contents = {}
				frames.append(
					{
						"contents": contents,
						"object": codepoint == 123,
						"start": start,
						"count": 0,
						"key": "",
					}
				)
				var _opened: int = _advance()
				_skip_whitespace()
				if _peek() != (125 if codepoint == 123 else 93):
					read_value = _begin_member(frames[-1])
					continue
			else:
				value = _read_scalar(pointer, codepoint)
				if _has_error():
					break
				_finish_value(start)
				read_value = false
				continue

		elif frames.is_empty():
			return value
		else:
			var parent: Dictionary = frames.back()
			if _first_duplicate.is_empty():
				if parent.object:
					parent.contents[parent.key] = value
				else:
					var items: Array = parent.contents
					items.append(value)
			var completed: int = parent.count
			parent.count = completed + 1
			var _resized: int = _tokens.resize(_tokens.size() - 1)
			_skip_whitespace()
			if _peek() != (125 if parent.object else 93):
				if _peek() != 44:
					_set_error(
						&"invalid_json",
						"Strict JSON expected a comma between members or elements.",
						_current_pointer(),
						_make_current_span()
					)
					break
				var _comma: int = _advance()
				_skip_whitespace()
				if _peek() == (125 if parent.object else 93):
					_set_error(
						&"invalid_json",
						"Strict JSON does not allow a trailing comma.",
						_current_pointer(),
						_make_current_span()
					)
					break
				read_value = _begin_member(parent)
				continue

		var closed: Dictionary = frames.pop_back()
		var _closing: int = _advance()
		value = closed.contents
		var start_position: Vector3i = closed.start
		_finish_value(start_position)
		read_value = false
	return null


## 准备一个数组元素或对象成员，并保留键和值各自的来源位置。
## [br]
## @api private
func _begin_member(frame: Dictionary) -> bool:
	if not frame.object:
		var _index_added: bool = _tokens.append(str(frame.count))
		return true
	if _peek() != 34:
		_set_error(
			&"invalid_json",
			"Strict JSON object expected a quoted member name.",
			_current_pointer(),
			_make_current_span()
		)
		return false
	var start: Vector3i = Vector3i(
		_index,
		_line,
		_column
	)
	if not _reserve_node(
		_current_pointer(),
		_line,
		_column
	):
		return false
	var key: String = _parse_string(_current_pointer())
	if _has_error():
		return false
	frame.key = key
	var _added: bool = _tokens.append(key.replace("~", "~0").replace("/", "~1"))
	var pointer: String = _current_pointer()
	var object: Dictionary = frame.contents
	var duplicate: bool = (
		_duplicate_policy != DuplicatePolicy.KEEP_LAST
		and _first_duplicate.is_empty()
		and object.has(key)
	)
	var key_span: Dictionary
	if _capture_spans or duplicate:
		key_span = _make_span(
			start.x,
			start.y,
			start.z,
			_index,
			_line,
			_column
		)
	if duplicate:
		if _duplicate_policy == DuplicatePolicy.DEFER:
			_first_duplicate = { "pointer": "/" + "/".join(_tokens), "span": key_span }
		else:
			_set_error(
				&"duplicate_field",
				"Strict JSON object member names must be unique.",
				pointer,
				key_span,
				{
					"related_source_spans": [_key_spans.get(pointer, {}), key_span.duplicate(true)],
					"member_index": frame.count,
				}
			)
			return false
	if _capture_spans:
		_key_spans[pointer] = key_span
	_skip_whitespace()
	if _peek() != 58:
		_set_error(
			&"invalid_json",
			"Strict JSON object member name must be followed by a colon.",
			pointer,
			_make_current_span()
		)
		return false
	var _colon: int = _advance()
	return true


## 需要完整来源映射时生成当前位置的 JSON Pointer。
## [br]
## @api private
func _current_pointer() -> String:
	return "/" + "/".join(_tokens) if _capture_spans and not _tokens.is_empty() else ""


## 记录完整值的起止位置。
## [br]
## @api private
func _finish_value(start: Vector3i) -> void:
	if _capture_spans:
		_value_spans[_current_pointer()] = _make_span(
			start.x,
			start.y,
			start.z,
			_index,
			_line,
			_column
		)


## 标量沿用共同的字符串、数字及关键字词法规则。
## [br]
## @api private
func _read_scalar(pointer: String, codepoint: int) -> Variant:
	var value: Variant
	match codepoint:
		34:
			value = _parse_string(
				pointer,
				_first_duplicate.is_empty()
			)
		116:
			value = _parse_keyword(
				"true",
				true,
				pointer
			)
		102:
			value = _parse_keyword(
				"false",
				false,
				pointer
			)
		110:
			value = _parse_keyword(
				"null",
				null,
				pointer
			)
		_:
			value = _parse_number(pointer)
	return value


## 整段读取普通码点。重名后仍校验每个值和字节预算，仅保留构造后续错误路径所需的键。
## [br]
## @api private
func _parse_string(pointer: String, retain: bool = true) -> String:
	var start: Vector3i = Vector3i(
		_index,
		_line,
		_column
	)
	var fragments: PackedStringArray = PackedStringArray()
	var byte_count: int = 0
	var _opening_quote: int = _advance()
	while _index < _text_length and not _has_error():
		var end: int = _plain_run_end(
			_text,
			_index,
			_text_length,
			_boundary
		)
		var run: String = _text.substr(
			_index,
			end - _index
		)
		_column += end - _index
		_index = end
		var codepoint: int = _peek()
		if codepoint < 0:
			break
		if not retain:
			byte_count += run.to_utf8_buffer().size()
		elif (
			not run.is_empty()
			and (
				codepoint != 34
				or not fragments.is_empty()
			)
		):
			var _kept: bool = fragments.append(run)
		if codepoint == 34:
			var _closing_quote: int = _advance()
			var result: String = ""
			if retain:
				result = run if fragments.is_empty() else "".join(fragments)
				byte_count = result.to_utf8_buffer().size()
			if byte_count > _max_string_bytes:
				_set_budget_error(
					"max_string_bytes",
					"JSON string exceeds max_string_bytes.",
					pointer,
					_make_span(
						start.x,
						start.y,
						start.z,
						_index,
						_line,
						_column
					)
				)
				return ""
			_string_byte_count += byte_count
			return result
		if codepoint == 92:
			var _escape_prefix: int = _advance()
			var escaped: int = _parse_escape(pointer)
			if escaped < 0:
				break
			if retain:
				var _appended: bool = fragments.append(String.chr(escaped))
			else:
				byte_count += String.chr(escaped).to_utf8_buffer().size()
			continue
		if codepoint < 32:
			_set_error(
				&"invalid_json",
				"Strict JSON strings cannot contain raw control characters.",
				pointer,
				_make_current_span()
			)
		else:
			_set_error(
				&"invalid_unicode_escape",
				"Strict JSON strings cannot contain an unpaired surrogate.",
				pointer,
				_make_current_span()
			)
	if not _has_error():
		_set_error(
			&"invalid_json",
			"Strict JSON string is not terminated.",
			pointer,
			_make_span(
				start.x,
				start.y,
				start.z,
				_index,
				_line,
				_column
			)
		)
	return ""


## 解码一个 JSON 转义，失败返回负一；Unicode 高代理必须紧随低代理并合成码点，孤立代理和非法转义立即记录错误。
## [br]
## @api private
func _parse_escape(pointer: String) -> int:
	var escape_codepoint: int = _peek()
	if escape_codepoint < 0:
		_set_error(
			&"invalid_json",
			"Strict JSON string ends after an escape prefix.",
			pointer,
			_make_current_span()
		)
		return -1
	var _escaped_codepoint: int = _advance()
	match escape_codepoint:
		34, 47, 92:
			return escape_codepoint
		98:
			return 8
		102:
			return 12
		110:
			return 10
		114:
			return 13
		116:
			return 9
		117:
			var first_codepoint: int = _read_hex_quad(pointer)
			if _has_error():
				return -1
			if first_codepoint >= 0xD800 and first_codepoint <= 0xDBFF:
				if _peek() != 92 or _peek(1) != 117:
					_set_error(
						&"invalid_unicode_escape",
						"A high surrogate must be followed by a low surrogate escape.",
						pointer,
						_make_current_span()
					)
					return -1
				var _low_escape_prefix: int = _advance()
				var _low_escape_marker: int = _advance()
				var low_codepoint: int = _read_hex_quad(pointer)
				if _has_error():
					return -1
				if low_codepoint < 0xDC00 or low_codepoint > 0xDFFF:
					_set_error(
						&"invalid_unicode_escape",
						"A high surrogate must be followed by a low surrogate escape.",
						pointer,
						_make_current_span()
					)
					return -1
				var scalar_value: int = 0x10000 + ((first_codepoint - 0xD800) << 10) + (low_codepoint - 0xDC00)
				return scalar_value
			elif first_codepoint >= 0xDC00 and first_codepoint <= 0xDFFF:
				_set_error(
					&"invalid_unicode_escape",
					"A low surrogate cannot appear without a preceding high surrogate.",
					pointer,
					_make_current_span()
				)
			else:
				return first_codepoint
		_:
			_set_error(
				&"invalid_json",
				"Strict JSON string contains an unsupported escape sequence.",
				pointer,
				_make_current_span()
			)
	return -1


## 从当前位置读取四个十六进制数字并组合为整数；遇到非十六进制字符时设置 Unicode 错误。
## [br]
## @api private
## [br]
func _read_hex_quad(pointer: String) -> int:
	var result: int = 0
	for _offset: int in range(4):
		var codepoint: int = _peek()
		var digit: int = _hex_digit_value(codepoint)
		if digit < 0:
			_set_error(
				&"invalid_unicode_escape",
				"Unicode escapes must contain exactly four hexadecimal digits.",
				pointer,
				_make_current_span()
			)
			return 0
		result = (result << 4) | digit
		var _hex_codepoint: int = _advance()
	return result


## 先验证 JSON 数字语法，再分别按有符号 64 位整数或有限浮点路径转换；越界、非有限及不受支持的非零下溢都返回错误空值。
## [br]
## @api private
func _parse_number(pointer: String) -> Variant:
	var start_index: int = _index
	var start_line: int = _line
	var start_column: int = _column
	if _peek() == 45:
		var _minus_codepoint: int = _advance()
	if _peek() == 48:
		var _zero_codepoint: int = _advance()
		if _is_digit(_peek()):
			_set_error(
				&"invalid_json",
				"Strict JSON numbers cannot contain a leading zero.",
				pointer,
				_make_current_span()
			)
			return null
	elif _peek() >= 49 and _peek() <= 57:
		_advance_digits()
	else:
		_set_error(
			&"invalid_json",
			"Strict JSON number is missing its integer component.",
			pointer,
			_make_current_span()
		)
		return null
	var has_fraction_or_exponent: bool = false
	if _peek() == 46:
		has_fraction_or_exponent = true
		var _decimal_point: int = _advance()
		if not _is_digit(_peek()):
			_set_error(
				&"invalid_json",
				"Strict JSON fraction must contain at least one digit.",
				pointer,
				_make_current_span()
			)
			return null
		_advance_digits()
	if _peek() == 69 or _peek() == 101:
		has_fraction_or_exponent = true
		var _exponent_marker: int = _advance()
		if _peek() == 43 or _peek() == 45:
			var _exponent_sign: int = _advance()
		if not _is_digit(_peek()):
			_set_error(
				&"invalid_json",
				"Strict JSON exponent must contain at least one digit.",
				pointer,
				_make_current_span()
			)
			return null
		_advance_digits()
	var token: String = _text.substr(
		start_index,
		_index - start_index
	)
	if not has_fraction_or_exponent:
		if not _is_supported_int64_token(token):
			_set_error(
				&"number_out_of_range",
				"JSON integer is outside the supported signed 64-bit domain.",
				pointer,
				_make_span(
					start_index,
					start_line,
					start_column,
					_index,
					_line,
					_column
				)
			)
			return null
		return token.to_int()
	var float_result: Dictionary = _decode_float.call(token)
	if not float_result.ok:
		_set_error(
			&"non_finite_number",
			"JSON number is outside the supported finite float domain.",
			pointer,
			_make_span(
				start_index,
				start_line,
				start_column,
				_index,
				_line,
				_column
			)
		)
		return null
	return float_result.value


## 判断已通过整数词法分析的 token 是否落在有符号 64 位整数范围内。
## [br]
## @api private
## [br]
func _is_supported_int64_token(token: String) -> bool:
	var negative: bool = token.begins_with("-")
	var digits: String = token.substr(1) if negative else token
	var boundary: String = "9223372036854775808" if negative else "9223372036854775807"
	if digits.length() != boundary.length():
		return digits.length() < boundary.length()
	return digits.casecmp_to(boundary) <= 0


## 匹配当前位置起的 keyword；发现不同字符时设置 invalid_json，否则返回对应 Variant 值。
## [br]
## @api private
## [br]
func _parse_keyword(
	keyword: String,
	value: Variant,
	pointer: String
) -> Variant:
	for offset: int in range(keyword.length()):
		if _peek() != keyword.unicode_at(offset):
			_set_error(
				&"invalid_json",
				"Strict JSON contains an invalid literal.",
				pointer,
				_make_current_span()
			)
			return null
		var _literal_codepoint: int = _advance()
	return value


## 连续消费当前位置的 ASCII 十进制数字。
## [br]
## @api private
## [br]
func _advance_digits() -> void:
	while _is_digit(_peek()):
		var _digit_codepoint: int = _advance()


## 在 max_nodes 预算内递增节点数；超限时用给定位置设置 input_budget_exceeded。
## [br]
## @api private
## [br]
func _reserve_node(
	pointer: String,
	line: int,
	column: int
) -> bool:
	if _node_count >= _max_nodes:
		_set_budget_error(
			"max_nodes",
			"JSON structure exceeds max_nodes.",
			pointer,
			{
				"line": line,
				"column": column,
				"length": 1,
				"end_line": line,
				"end_column": column + 1,
			}
		)
		return false
	_node_count += 1
	return true


## 跳过当前 JSON 语法允许的空白字符。
## [br]
## @api private
## [br]
func _skip_whitespace() -> void:
	while _is_json_whitespace(_peek()):
		var _whitespace_codepoint: int = _advance()


## 读取游标偏移处的 Unicode codepoint；目标索引越界时返回 -1。
## [br]
## @api private
## [br]
func _peek(offset: int = 0) -> int:
	var target_index: int = _index + offset
	if target_index < 0 or target_index >= _text_length:
		return -1
	return _text.unicode_at(target_index)


## 消费一个字符串码点并更新行列；CRLF 视为一次换行，单独 CR 或 LF 也换行，到达输入末尾返回 -1。
## [br]
## @api private
func _advance() -> int:
	if _index >= _text_length:
		return -1
	var codepoint: int = _text.unicode_at(_index)
	_index += 1
	if codepoint == 13:
		_line += 1
		_column = 1
		_previous_was_cr = true
	elif codepoint == 10:
		if not _previous_was_cr:
			_line += 1
		_column = 1
		_previous_was_cr = false
	else:
		_column += 1
		_previous_was_cr = false
	return codepoint


## 将预算失败记录为 input_budget_exceeded，并附上当前节点和字符串字节计数。
## [br]
## @api private
## [br]
func _set_budget_error(
	limit: String,
	message: String,
	pointer: String,
	span: Dictionary
) -> void:
	_set_error(
		&"input_budget_exceeded",
		message,
		pointer,
		span,
		{
			"limit": limit,
			"node_count": _node_count,
			"string_byte_count": _string_byte_count,
		}
	)


## 只在 _error 为空时写入首个错误，并深复制 span 与 metadata。
## [br]
## @api private
## [br]
func _set_error(
	kind: StringName,
	message: String,
	pointer: String,
	span: Dictionary,
	metadata: Dictionary = {}
) -> void:
	if _has_error():
		return
	_error = {
		"error_kind": kind,
		"error": message,
		"pointer": pointer if _capture_spans or _tokens.is_empty() else "/" + "/".join(_tokens),
		"span": span.duplicate(true),
		"metadata": metadata.duplicate(true),
	}


## 组合解析失败报告，保留已收集片段映射、计数和首个错误字段。
## [br]
## @api private
## [br]
func _make_failure_result() -> Dictionary:
	return {
		"ok": false,
		"value": null,
		"value_spans": _value_spans.duplicate(true),
		"key_spans": _key_spans.duplicate(true),
		"node_count": _node_count,
		"string_byte_count": _string_byte_count,
		"error_kind": _error.error_kind,
		"error": _error.error,
		"pointer": _error.pointer,
		"span": _error.span,
		"metadata": _error.metadata,
	}


## 为当前位置构造一个码点宽的诊断范围；即使位于输入末尾也保留该占位宽度。
## [br]
## @api private
func _make_current_span() -> Dictionary:
	return {
		"line": _line,
		"column": _column,
		"length": 1,
		"end_line": _line,
		"end_column": _column + 1,
	}


## 用起止行列构造范围；单行 length 使用字符串索引差，多行 length 置零并依赖显式结束位置。
## [br]
## @api private
func _make_span(
	start_index: int,
	start_line: int,
	start_column: int,
	end_index: int,
	end_line: int,
	end_column: int
) -> Dictionary:
	return {
		"line": start_line,
		"column": start_column,
		"length": maxi(
			end_index - start_index,
			0
		) if start_line == end_line else 0,
		"end_line": end_line,
		"end_column": end_column,
	}


## 读取限制字典中的整数选项，并将缺失或小于 1 的值限制为 1。
## [br]
## @api private
## [br]
func _read_positive_limit(limits: Dictionary, key: String) -> int:
	var limit: Variant = limits.get(key)
	if limit is int:
		var count: int = limit
		return maxi(1, count)
	return 1


## 判断首个错误字典是否已被设置。
## [br]
## @api private
## [br]
func _has_error() -> bool:
	return not _error.is_empty()


## 判断 codepoint 是否为 ASCII 数字 0–9。
## [br]
## @api private
## [br]
func _is_digit(codepoint: int) -> bool:
	return codepoint >= 48 and codepoint <= 57


## 将 ASCII 十六进制数字转换为 0–15；其他 codepoint 返回 -1。
## [br]
## @api private
## [br]
func _hex_digit_value(codepoint: int) -> int:
	if codepoint >= 48 and codepoint <= 57:
		return codepoint - 48
	if codepoint >= 65 and codepoint <= 70:
		return codepoint - 65 + 10
	if codepoint >= 97 and codepoint <= 102:
		return codepoint - 97 + 10
	return -1


## 判断 codepoint 是否为 JSON 空白 HT、LF、CR 或空格。
## [br]
## @api private
## [br]
func _is_json_whitespace(codepoint: int) -> bool:
	return codepoint in [
		9,
		10,
		13,
		32,
	]
