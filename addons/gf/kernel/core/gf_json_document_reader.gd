## GFJsonDocumentReader: 按调用方声明的根类型与工作预算读取普通 JSON 文档。
##
## 文件在分配读取缓冲前检查字节数。词法扫描在 Godot 创建对象树前限制容器深度、
## 节点数和单字符串长度。每次调用拥有独立状态，可在后台线程同步使用。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFJsonDocumentReader
extends RefCounted


# --- 枚举 ---

## 项目为该文件类型声明的合法顶层容器。
## [br]
## @api public
## [br]
## @since unreleased
enum Root {
	## 只接受对象。
	OBJECT,
	## 只接受数组。
	ARRAY,
	## 接受对象或数组。
	OBJECT_OR_ARRAY,
}


# --- 常量 ---

## 精确整数及源码定位由制作工具和文档入口共用。
## [br]
## @api private
const _SOURCE_PARSER = preload("res://addons/gf/kernel/core/gf_json_source_parser.gd")

## 供无全局类缓存的命令行宿主加载路径规范化工具。
## [br]
## @api private
const _PATH_TOOLS_SCRIPT = preload("res://addons/gf/kernel/core/gf_path_tools.gd")

## 普通 JSON 的默认读取预算，每项均可在本次调用中单独覆盖。
## [br]
## @api private
const _DEFAULT_LIMITS: Dictionary = {
	"max_bytes": 1048576,
	"max_depth": 64,
	"max_nodes": 131072,
	"max_string_chars": 1048576,
}


# --- 公共方法 ---

## 解析已经驻留内存的文本。文件输入应使用 read_file 以在分配前限制读取量。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param text: 普通 JSON 文本。
## [br]
## @param roots: 此文档允许的根容器。
## [br]
## @param options: 本次读取的预算与成员名策略。
## [br]
## @schema options: Dictionary。四项预算均可单独设为正整数。max_bytes 默认 1048576 个 UTF-8 字节。max_depth 默认 64 层，根容器为第 1 层。max_nodes 默认 131072，每个容器、标量值和对象成员名各计一个节点。max_string_chars 默认 1048576，按每个键或字符串解码后的 Unicode 码点数计量。exact_integers、reject_duplicate_members 与 include_content_sha256 均为可选 bool，默认 false。
## [br]
## @return: 读取结果和实际采用的预算，失败时可检查 error_kind 和 error。
## [br]
## @schema return: Dictionary 包含 ok、data、source_path、size_bytes、error_kind、error 及四项 max_* 预算。data 成功为 Dictionary 或 Array，失败为 null。请求 include_content_sha256 时另含同一份完整原文的 content_sha256。预算无效返回 invalid_options，超过上限分别返回 payload_too_large、nesting_too_deep、too_many_nodes 或 string_too_long。语法或非有限数值为 parse_failed；exact_integers 下超出 int64 的整数为 number_out_of_range。
static func parse_text(
	text: String,
	roots: Root,
	options: Dictionary = {}
) -> Dictionary:
	var report: Dictionary = _new_report(
		"",
		roots,
		options
	)
	if report.error_kind != "":
		return report
	report.size_bytes = _text_byte_length(text)
	if report.size_bytes > report.max_bytes:
		return _fail(
			report,
			"payload_too_large",
			"input_size_limit",
			"JSON input exceeds the %d byte limit." % report.max_bytes
		)
	if report.has("content_sha256"):
		report.content_sha256 = text.sha256_text()
	return _parse_text(
		text,
		roots,
		options,
		report
	)


## 在一次文件打开中取得原文、可选摘要与解析结果。文件长度变化或短读返回 read_failed。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param path: 普通文件、res:// 或 user:// 路径。
## [br]
## @param roots: 此文件类型允许的根容器。
## [br]
## @param options: 本次读取的预算、重复成员名与原文摘要策略。
## [br]
## @schema options: Dictionary，与 parse_text 使用相同的 max_bytes、max_depth、max_nodes、max_string_chars、reject_duplicate_members、exact_integers 和 include_content_sha256，默认预算相同。
## [br]
## @return: 带规范化来源路径、实际字节数和错误分类的读取结果。
## [br]
## @schema return: Dictionary，与 parse_text 相同。未取得完整原文时请求的 content_sha256 为空。打开失败为 open_failed，无效 UTF-8 或短读为 read_failed。语法或非有限数值为 parse_failed，根类型不符为 invalid_root_type，严格模式重复键为 duplicate_member，exact_integers 下超出 int64 的整数为 number_out_of_range。
static func read_file(
	path: String,
	roots: Root,
	options: Dictionary = {}
) -> Dictionary:
	var normalized: String = _PATH_TOOLS_SCRIPT.normalize_resource_path(path)
	var report: Dictionary = _new_report(
		normalized,
		roots,
		options
	)
	if report.error_kind != "":
		return report
	var file: FileAccess = FileAccess.open(normalized, FileAccess.READ)
	if file == null:
		return _fail(
			report,
			"open_failed",
			"file_open_failed",
			"Could not open %s (%s)."
			% [normalized, error_string(FileAccess.get_open_error())]
		)
	var declared: int = file.get_length()
	report.size_bytes = declared
	if declared > report.max_bytes:
		file.close()
		return _fail(
			report,
			"payload_too_large",
			"file_size_limit",
			"JSON file exceeds the byte budget."
		)
	var bytes: PackedByteArray = file.get_buffer(declared)
	var read_error: Error = file.get_error()
	var observed: int = file.get_length()
	file.close()
	report.size_bytes = maxi(
		observed,
		bytes.size()
	)
	if observed > report.max_bytes:
		return _fail(
			report,
			"payload_too_large",
			"file_size_limit",
			"JSON file exceeds the byte budget."
		)
	if read_error != OK and read_error != ERR_FILE_EOF:
		return _fail(
			report,
			"read_failed",
			"file_read_failed",
			error_string(read_error)
		)
	if declared != observed or declared != bytes.size():
		return _fail(
			report,
			"read_failed",
			"file_changed",
			"JSON file length changed while reading."
		)
	if report.has("content_sha256"):
		report.content_sha256 = _content_sha256(bytes)
	if bytes.has(0):
		return _fail(
			report,
			"parse_failed",
			"raw_nul_byte",
			"JSON contains a raw NUL byte."
		)
	if not _is_valid_utf8(bytes):
		return _fail(
			report,
			"read_failed",
			"utf8_invalid",
			"JSON input is not valid UTF-8."
		)
	return _parse_text(
		bytes.get_string_from_utf8(),
		roots,
		options,
		report
	)


# --- 私有/辅助方法 ---

## 建立单次读取的有限预算，完整验证调用策略后才开始文件 I/O 或解析。
## [br]
## @api private
static func _new_report(
	path: String,
	roots: Root,
	options: Dictionary
) -> Dictionary:
	var report: Dictionary = _DEFAULT_LIMITS.duplicate()
	report.merge(
		{
			"ok": false,
			"data": null,
			"source_path": path,
			"size_bytes": 0,
			"error_kind": "",
			"error": "",
		}
	)
	var digest_requested: Variant = options.get("include_content_sha256", false)
	if digest_requested is bool and digest_requested:
		report["content_sha256"] = ""
	if not Root.values().has(roots):
		return _fail(
			report,
			"invalid_options",
			"invalid_policy",
			"Unknown JSON root policy."
		)
	for key: Variant in options:
		if not (key is String or key is StringName):
			return _fail(
				report,
				"invalid_options",
				"unknown_option",
				"JSON reader option keys must be strings."
			)
		var value: Variant = options[key]
		if _DEFAULT_LIMITS.has(key):
			if not value is int or value <= 0:
				return _fail(
					report,
					"invalid_options",
					"invalid_budget",
					"Expected a positive integer for %s." % key
				)
			report[key] = value
		elif key in [
			"include_content_sha256",
			"reject_duplicate_members",
			"exact_integers",
		]:
			if not value is bool:
				return _fail(
					report,
					"invalid_options",
					"invalid_policy",
					"Expected a bool for %s." % key
				)
		else:
			return _fail(
				report,
				"invalid_options",
				"unknown_option",
				"Unknown JSON reader option."
			)
	return report


## 计量驻留文本的精确 UTF-8 字节数，避免为被拒绝的文本再分配完整字节副本。
## [br]
## @api private
static func _text_byte_length(text: String) -> int:
	var size: int = text.length()
	for index: int in text.length():
		var code: int = text.unicode_at(index)
		if code > 0xffff:
			size += 3
		elif code > 0x7ff:
			size += 2
		elif code > 0x7f:
			size += 1
	return size


## 在解析前执行词法预算、数字归一和有限性检查，完成解析后校验根和解码键唯一性。
## [br]
## @api private
static func _parse_text(
	text: String,
	roots: Root,
	options: Dictionary,
	report: Dictionary
) -> Dictionary:
	var exact: bool = options.get("exact_integers", false)
	var admitted: String = _scan_text(
		text,
		report,
		exact
	)
	if report.error_kind != "":
		return report
	var value: Variant
	if exact:
		var parsed: Dictionary = _SOURCE_PARSER.new().parse_text(
			text,
			{
				"max_depth": report.max_depth,
				"max_nodes": report.max_nodes,
				"max_string_bytes": report.max_bytes,
				"capture_spans": false,
				"reject_duplicate_members": options.get("reject_duplicate_members", false),
			},
			_decode_document_float
		)
		if not parsed.ok:
			var reason: String = str(parsed.error_kind)
			match reason:
				"invalid_json", "invalid_unicode_escape", "non_finite_number":
					reason = "parse_failed"
				"duplicate_field":
					reason = "duplicate_member"
			report["pointer"] = parsed.pointer
			report["span"] = parsed.span
			return _fail(
				report,
				reason,
				reason,
				str(parsed.error)
			)
		value = parsed.value
	else:
		var parser: JSON = JSON.new()
		if parser.parse(admitted) != OK:
			return _fail(
				report,
				"parse_failed",
				"parse_failed",
				"Line %d: %s."
				% [parser.get_error_line(), parser.get_error_message()]
			)
		value = parser.data
	var object_allowed: bool = value is Dictionary and roots != Root.ARRAY
	var array_allowed: bool = value is Array and roots != Root.OBJECT
	if not (object_allowed or array_allowed):
		return _fail(
			report,
			"invalid_root_type",
			"root_type_invalid",
			"Expected %s, received %s."
			% [Root.keys()[roots], type_string(typeof(value))]
		)
	if not exact and options.get("reject_duplicate_members", false):
		var offset: int = _find_duplicate_member(text)
		if offset >= 0:
			return _fail(
				report,
				"duplicate_member",
				"duplicate_member",
				"Repeated object member at character offset %d." % offset
			)
	report.ok = true
	report.data = value
	return report


## 单遍计数容器、标量与成员名，缩小单个字符串和节点预算后再物化 JSON。
## 仅在数字需要精度归一时分配替换片段。严格限制未闭合或非法转义的扫描边界。
## [br]
## @api private
static func _scan_text(
	text: String,
	report: Dictionary,
	exact: bool
) -> String:
	var fragments: PackedStringArray = PackedStringArray()
	var unchanged: int = 0
	var depth: int = 0
	var nodes: int = 0
	var index: int = 0
	var comma: bool = false
	var max_depth: int = report.max_depth
	var max_nodes: int = report.max_nodes
	var max_chars: int = report.max_string_chars
	while index < text.length():
		var code: int = text.unicode_at(index)
		match code:
			32, 9, 13, 10:
				index += 1
				continue
			44, 58:
				comma = code == 44
				index += 1
				continue
			125, 93:
				if comma or depth <= 0:
					var _trailing: Dictionary = _fail(
						report,
						"parse_failed",
						"parse_failed",
						"Unexpected closing JSON delimiter."
					)
					return ""
				depth -= 1
				index += 1
				continue
		comma = false
		nodes += 1
		if nodes > max_nodes:
			var _nodes: Dictionary = _fail(
				report,
				"too_many_nodes",
				"node_limit",
				"JSON exceeds its node budget."
			)
			return ""
		if code == 123 or code == 91:
			depth += 1
			if depth > max_depth:
				var _depth: Dictionary = _fail(
					report,
					"nesting_too_deep",
					"nesting_depth_limit",
					"JSON exceeds its depth budget."
				)
				return ""
			index += 1
		elif code == 34:
			index = _string_end(
				text,
				index,
				max_chars,
				report
			)
			if index < 0:
				return ""
		elif code == 45 or _is_ascii_digit(code):
			var end: int = _scan_json_number_candidate_end(text, index)
			var token: String = text.substr(
				index,
				end - index
			)
			var normalized: String = ""
			if _json_number_token_is_structurally_valid(token):
				if (
					exact
					and not token.contains(".")
					and not token.contains("e")
					and not token.contains("E")
				):
					index = end
					continue
				normalized = _normalize_json_number_token(token)
			if normalized.is_empty():
				var _number: Dictionary = _fail(
					report,
					"parse_failed",
					"number_out_of_range",
					"Invalid or unrepresentable JSON number."
				)
				return ""
			if not is_finite(normalized.to_float()):
				var _nonfinite: Dictionary = _fail(
					report,
					"parse_failed",
					"number_not_finite",
					"JSON numbers must be finite."
				)
				return ""
			if normalized != token:
				var _kept: bool = fragments.append(
					text.substr(
						unchanged,
						index - unchanged
					)
				)
				var _replaced: bool = fragments.append(normalized)
				unchanged = end
			index = end
		elif code in [
			116,
			102,
			110,
		]:
			var literal: String = "null"
			if code == 116:
				literal = "true"
			elif code == 102:
				literal = "false"
			if text.substr(
				index,
				literal.length()
			) != literal:
				var _literal: Dictionary = _fail(
					report,
					"parse_failed",
					"parse_failed",
					"Invalid JSON literal."
				)
				return ""
			index += literal.length()
		else:
			var _token: Dictionary = _fail(
				report,
				"parse_failed",
				"parse_failed",
				"Unexpected JSON token."
			)
			return ""
	if fragments.is_empty():
		return text
	var _tail: bool = fragments.append(text.substr(unchanged))
	return "".join(fragments)


## 返回引号后的位置。原始码点和转义后的码点均按一计，UTF-16 代理对合计一个字符。
## [br]
## @api private
static func _string_end(
	text: String,
	start: int,
	max_chars: int,
	report: Dictionary
) -> int:
	var index: int = start + 1
	var count: int = 0
	while index < text.length():
		var code: int = text.unicode_at(index)
		index += 1
		if code == 34:
			return index
		count += 1
		if count > max_chars:
			var _length: Dictionary = _fail(
				report,
				"string_too_long",
				"string_length_limit",
				"JSON string exceeds its character budget."
			)
			return -1
		if code < 32:
			break
		if code != 92:
			continue
		if index >= text.length():
			break
		code = text.unicode_at(index)
		index += 1
		if code == 117:
			var unit: int = _hex_unit(text, index)
			index += 4
			if unit == 0:
				var _nul: Dictionary = _fail(
					report,
					"parse_failed",
					"escaped_nul_character",
					"JSON string escapes must not decode to U+0000."
				)
				return -1
			var lone_low_surrogate: bool = unit >= 0xdc00 and unit <= 0xdfff
			if unit < 0 or lone_low_surrogate:
				break
			if unit >= 0xd800 and unit <= 0xdbff:
				if text.substr(index, 2) != "\\u":
					break
				var low: int = _hex_unit(
					text,
					index + 2
				)
				if low < 0xdc00 or low > 0xdfff:
					break
				index += 6
		elif code not in [
			34,
			47,
			92,
			98,
			102,
			110,
			114,
			116,
		]:
			break
	var _syntax: Dictionary = _fail(
		report,
		"parse_failed",
		"parse_failed",
		"Invalid or incomplete JSON string."
	)
	return -1


## 从指定位置读取四个十六进制数字，不完整或非法时返回负一。
## [br]
## @api private
static func _hex_unit(text: String, index: int) -> int:
	var digits: String = text.substr(index, 4)
	if digits.length() != 4 or not digits.is_valid_hex_number(false):
		return -1
	if digits.begins_with("-") or digits.begins_with("+"):
		return -1
	return digits.hex_to_int()


## 在该调用独占的报告上记录首个错误类型与稳定诊断 ID。
## [br]
## @api private
static func _fail(
	report: Dictionary,
	kind: String,
	code: String,
	message: String
) -> Dictionary:
	report.error_kind = kind
	report.error = (
		"[GFJsonDocumentReader][json_document_reader.%s] %s"
		% [code, message]
	)
	return report


## 在已通过语法与深度检查的对象文本中返回第二次出现的键的字符偏移。冒号前的字符串才是成员名。
## 每个对象只保留自己的键，普通键直接取子串，带转义的键使用与整份文档相同的 Godot 解码器。
## [br]
## @api private
static func _find_duplicate_member(text: String) -> int:
	var objects: Array[Dictionary] = []
	var string_start: int = 0
	var string_end: int = 0
	var has_escape: bool = false
	var index: int = 0
	while index < text.length():
		match text.unicode_at(index):
			123: # {
				objects.append({})
			125: # }
				var _completed: Variant = objects.pop_back()
			34: # "
				string_start = index
				has_escape = false
				index += 1
				while text.unicode_at(index) != 34:
					if text.unicode_at(index) == 92:
						has_escape = true
						index += 1
					index += 1
				string_end = index
			58: # :
				var member_name: String
				if has_escape:
					var token: String = text.substr(
						string_start,
						string_end - string_start + 1
					)
					member_name = str(JSON.parse_string(token))
				else:
					member_name = text.substr(
						string_start + 1,
						string_end - string_start - 1
					)
				var members: Dictionary = objects[-1]
				if members.has(member_name):
					return string_start
				members[member_name] = true
		index += 1
	return -1


## 使用 HashingContext 计算 SHA-256；初始化、更新或摘要长度异常时返回空字符串。
## [br]
## @api private
static func _content_sha256(bytes: PackedByteArray) -> String:
	var hashing_context: HashingContext = HashingContext.new()
	if hashing_context.start(HashingContext.HASH_SHA256) != OK:
		return ""
	if hashing_context.update(bytes) != OK:
		return ""
	var digest_bytes: PackedByteArray = hashing_context.finish()
	if digest_bytes.size() != 32:
		return ""
	return digest_bytes.hex_encode()


## 从起点扫描连续的 ASCII 数字、正负号、小数点和指数标记并返回结束索引。
## [br]
## @api private
static func _scan_json_number_candidate_end(text: String, start_index: int) -> int:
	var index: int = start_index
	while index < text.length():
		var codepoint: int = text.unicode_at(index)
		if (
			_is_ascii_digit(codepoint)
			or codepoint == 43
			or codepoint == 45
			or codepoint == 46
			or codepoint == 69
			or codepoint == 101
		):
			index += 1
			continue
		break
	return index


## 检查数值 token 的符号、整数、小数和指数片段是否完整，且不含尾随字符。
## [br]
## @api private
static func _json_number_token_is_structurally_valid(token: String) -> bool:
	var index: int = 0
	if token.is_empty():
		return false
	if token.unicode_at(index) == 45:
		index += 1
		if index >= token.length():
			return false
	var first_integer_digit: int = token.unicode_at(index)
	if first_integer_digit == 48:
		index += 1
		if index < token.length() and _is_ascii_digit(token.unicode_at(index)):
			return false
	elif first_integer_digit >= 49 and first_integer_digit <= 57:
		index += 1
		while index < token.length() and _is_ascii_digit(token.unicode_at(index)):
			index += 1
	else:
		return false
	if index < token.length() and token.unicode_at(index) == 46:
		index += 1
		var fraction_start: int = index
		while index < token.length() and _is_ascii_digit(token.unicode_at(index)):
			index += 1
		if index == fraction_start:
			return false
	if index < token.length():
		var exponent_marker: int = token.unicode_at(index)
		if exponent_marker != 69 and exponent_marker != 101:
			return false
		index += 1
		if index < token.length():
			var exponent_sign: int = token.unicode_at(index)
			if exponent_sign == 43 or exponent_sign == 45:
				index += 1
		var exponent_start: int = index
		while index < token.length() and _is_ascii_digit(token.unicode_at(index)):
			index += 1
		if index == exponent_start:
			return false
	return index == token.length()


## 沿用普通文档相同的归一化与浮点转换；精确保整只改变整数 token 的类型。
## [br]
## @api private
static func _decode_document_float(token: String) -> Dictionary:
	var normalized: String = _normalize_json_number_token(token)
	var number: float = normalized.to_float()
	return { "ok": not normalized.is_empty() and is_finite(number), "value": number }


## 对已通过语法检查的数字提取最多 18 位有效数字并转换必要的科学计数表示；仍触发解析器指数警告则拒绝，不保证超长数字的任意精度。
## [br]
## @api private
static func _normalize_json_number_token(token: String) -> String:
	var parser_would_warn: bool = _json_number_token_triggers_parser_exponent_warning(token)
	var is_negative: bool = token.begins_with("-")
	var unsigned_token: String = token.trim_prefix("-")
	var exponent_index: int = unsigned_token.find("e")
	if exponent_index < 0:
		exponent_index = unsigned_token.find("E")
	var mantissa: String = unsigned_token
	var exponent: int = 0
	if exponent_index >= 0:
		mantissa = unsigned_token.substr(0, exponent_index)
		exponent = _parse_bounded_decimal_exponent(unsigned_token.substr(exponent_index + 1))
	var decimal_index: int = mantissa.find(".")
	var integer_digits: String = mantissa
	var fraction_digits: String = ""
	if decimal_index >= 0:
		integer_digits = mantissa.substr(0, decimal_index)
		fraction_digits = mantissa.substr(decimal_index + 1)
	var combined_digits: String = integer_digits + fraction_digits
	var first_significant_index: int = -1
	for digit_index: int in combined_digits.length():
		if combined_digits.unicode_at(digit_index) != 48:
			first_significant_index = digit_index
			break
	if first_significant_index < 0:
		return "" if parser_would_warn else token
	if not parser_would_warn and first_significant_index < 18:
		return token

	var significant_count: int = mini(
		18,
		combined_digits.length() - first_significant_index
	)
	var significant_digits: String = combined_digits.substr(first_significant_index, significant_count)
	var scientific_exponent: int = exponent + integer_digits.length() - first_significant_index - 1
	var normalized: String = "-" if is_negative else ""
	normalized += significant_digits.substr(0, 1)
	if significant_digits.length() > 1:
		normalized += "." + significant_digits.substr(1)
	normalized += "e" + str(scientific_exponent)
	if _json_number_token_triggers_parser_exponent_warning(normalized):
		return ""
	return normalized


## 模拟解析器按最多 18 位尾数计算有效十进制指数的边界，绝对值超过 511 即判为会触发指数警告；不是完整数值有限性检查。
## [br]
## @api private
static func _json_number_token_triggers_parser_exponent_warning(token: String) -> bool:
	var unsigned_token: String = token.trim_prefix("-")
	var exponent_index: int = unsigned_token.find("e")
	if exponent_index < 0:
		exponent_index = unsigned_token.find("E")
	var mantissa: String = unsigned_token
	var exponent: int = 0
	if exponent_index >= 0:
		mantissa = unsigned_token.substr(0, exponent_index)
		exponent = _parse_bounded_decimal_exponent(unsigned_token.substr(exponent_index + 1))
	var decimal_index: int = mantissa.find(".")
	var integer_digits: String = mantissa
	var fraction_digits: String = ""
	if decimal_index >= 0:
		integer_digits = mantissa.substr(0, decimal_index)
		fraction_digits = mantissa.substr(decimal_index + 1)
	var combined_digits: String = integer_digits + fraction_digits
	var mantissa_size: int = combined_digits.length()
	var decimal_point: int = integer_digits.length()
	var fractional_exponent: int = decimal_point - 18 if mantissa_size > 18 else decimal_point - mantissa_size
	var effective_exponent: int = fractional_exponent + exponent
	return absi(effective_exponent) > 511


## 指数在 2^32 饱和，此值大于单个 Godot 字符串能容纳的尾数长度，足以判断有效指数是否越界。
## [br]
## @api private
static func _parse_bounded_decimal_exponent(token: String) -> int:
	var saturation_limit: int = 4294967296
	var exponent_sign: int = 1
	var index: int = 0
	if token.begins_with("+"):
		index = 1
	elif token.begins_with("-"):
		exponent_sign = -1
		index = 1
	while index < token.length() and token.unicode_at(index) == 48:
		index += 1
	if index >= token.length():
		return 0
	var value: int = 0
	while index < token.length():
		var digit: int = token.unicode_at(index) - 48
		value = value * 10 + digit
		if value >= saturation_limit:
			return exponent_sign * saturation_limit
		index += 1
	return exponent_sign * value


## 判断 Unicode codepoint 是否为 ASCII 字符 0 到 9。
## [br]
## @api private
static func _is_ascii_digit(codepoint: int) -> bool:
	return codepoint >= 48 and codepoint <= 57


## 逐序列检查 UTF-8 首字节与续字节，拒绝截断、过长编码、代理区和超出 Unicode 上限的编码；ASCII 字节在此通过，NUL 由上层另行拒绝。
## [br]
## @api private
static func _is_valid_utf8(bytes: PackedByteArray) -> bool:
	var index: int = 0
	while index < bytes.size():
		var first: int = bytes[index]
		if first <= 0x7f:
			index += 1
			continue
		if first >= 0xc2 and first <= 0xdf:
			if not _has_utf8_continuations(
				bytes,
				index,
				1
			):
				return false
			index += 2
			continue
		if first == 0xe0:
			if not _has_utf8_second_byte(
				bytes,
				index,
				0xa0,
				0xbf,
				2
			):
				return false
			index += 3
			continue
		if (
			(
				first >= 0xe1
				and first <= 0xec
			)
			or (
				first >= 0xee
				and first <= 0xef
			)
		):
			if not _has_utf8_continuations(
				bytes,
				index,
				2
			):
				return false
			index += 3
			continue
		if first == 0xed:
			if not _has_utf8_second_byte(
				bytes,
				index,
				0x80,
				0x9f,
				2
			):
				return false
			index += 3
			continue
		if first == 0xf0:
			if not _has_utf8_second_byte(
				bytes,
				index,
				0x90,
				0xbf,
				3
			):
				return false
			index += 4
			continue
		if first >= 0xf1 and first <= 0xf3:
			if not _has_utf8_continuations(
				bytes,
				index,
				3
			):
				return false
			index += 4
			continue
		if first == 0xf4:
			if not _has_utf8_second_byte(
				bytes,
				index,
				0x80,
				0x8f,
				3
			):
				return false
			index += 4
			continue
		return false
	return true


## 验证多字节序列的第二字节范围与后续 continuation 字节。
## [br]
## @api private
static func _has_utf8_second_byte(
	bytes: PackedByteArray,
	index: int,
	minimum_second: int,
	maximum_second: int,
	continuation_count: int
) -> bool:
	if index + continuation_count >= bytes.size():
		return false
	var second: int = bytes[index + 1]
	if second < minimum_second or second > maximum_second:
		return false
	for offset: int in range(
		2,
		continuation_count + 1
	):
		var continuation: int = bytes[index + offset]
		if continuation < 0x80 or continuation > 0xbf:
			return false
	return true


## 使用 UTF-8 continuation 字节范围委托检查多字节序列。
## [br]
## @api private
static func _has_utf8_continuations(
	bytes: PackedByteArray,
	index: int,
	continuation_count: int
) -> bool:
	return _has_utf8_second_byte(
		bytes,
		index,
		0x80,
		0xbf,
		continuation_count
	)
