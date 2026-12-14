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

## 在全局脚本缓存建立之前也能验证原始字节。
## [br]
## @api private
const _UTF8 = preload("res://addons/gf/kernel/core/gf_utf8.gd")

## 精确整数及源码定位由制作工具和文档入口共用。
## [br]
## @api private
const _SOURCE_PARSER = preload("res://addons/gf/kernel/core/gf_json_source_parser.gd")

## 供无全局类缓存的命令行宿主加载路径规范化工具。
## [br]
## @api private
const _PATH_TOOLS_SCRIPT = preload("res://addons/gf/kernel/core/gf_path_tools.gd")

## 与文件事务共享字节摘要实现，启动期不依赖全局脚本缓存。
## [br]
## @api private
const _FILES = preload("res://addons/gf/kernel/core/gf_file_operations.gd")

## 机器码只对应一种大类。错误文本、来源和位置不参与分类。
## [br]
## @api private
const _ERROR_KINDS: Dictionary = {
	"invalid_policy": "invalid_options",
	"invalid_budget": "invalid_options",
	"unknown_option": "invalid_options",
	"file_open_failed": "open_failed",
	"file_read_failed": "read_failed",
	"file_changed": "read_failed",
	"utf8_invalid": "read_failed",
	"byte_limit": "payload_too_large",
	"nesting_depth_limit": "nesting_too_deep",
	"node_limit": "too_many_nodes",
	"string_length_limit": "string_too_long",
	"raw_nul_byte": "parse_failed",
	"escaped_nul_character": "parse_failed",
	"invalid_number": "parse_failed",
	"number_unrepresentable": "parse_failed",
	"number_not_finite": "parse_failed",
	"parse_failed": "parse_failed",
	"integer_out_of_range": "number_out_of_range",
	"invalid_root_type": "invalid_root_type",
	"duplicate_member": "duplicate_member",
}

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

## 读取内存中的 UTF-8 JSON，先限制字节数，再验证编码并解析。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param bytes: 已经取得的完整原始字节。
## [br]
## @param roots: 允许的根容器。
## [br]
## @param options: 与 read_file 相同的预算和解析选项。
## [br]
## @schema options: Dictionary，支持 max_bytes、max_depth、max_nodes、max_string_chars、exact_integers、reject_duplicate_members 和 include_content_sha256。
## [br]
## @return 来源路径为空，摘要来自完整、预算内的原始字节。
## [br]
## @schema return: Dictionary，字段和错误分类与 read_file 一致。error_code 为稳定细分码，成功时为空串。
static func parse_bytes(
	bytes: PackedByteArray,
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
	report.size_bytes = bytes.size()
	if bytes.size() > report.max_bytes:
		return _fail(
			report,
			"byte_limit",
			"JSON input exceeds the byte budget."
		)
	return _parse_bytes(
		bytes,
		roots,
		options,
		report
	)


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
## @return: 读取结果和实际采用的预算，失败优先检查 error_code，未知码按 error_kind 回退。error 仅供诊断。
## [br]
## @schema return: Dictionary 包含 ok、data、source_path、size_bytes、error_kind、error_code、error 及四项 max_* 预算。data 成功为 Dictionary 或 Array，失败为 null。请求 include_content_sha256 时另含同一份完整原文的 content_sha256。预算无效返回 invalid_options，超过上限分别返回 payload_too_large、nesting_too_deep、too_many_nodes 或 string_too_long。语法或非有限数值为 parse_failed。exact_integers 下超出 int64 的整数为 number_out_of_range。稳定细分码见 read_file。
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
			"byte_limit",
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
## 三个入口均先检查选项和输入，再检查词法预算、语法和数值。根类型错误优先于重复成员。
## error_code 成功时为空串。选项错误为 invalid_policy、invalid_budget 或 unknown_option。
## 文件和编码错误为 file_open_failed、file_read_failed、file_changed 或 utf8_invalid。
## 预算超限为 byte_limit、nesting_depth_limit、node_limit 或 string_length_limit。
## 格式错误为 raw_nul_byte、escaped_nul_character、invalid_number、number_unrepresentable、
## number_not_finite 或 parse_failed。精确整数越界为 integer_out_of_range。
## 根和重名错误分别为 invalid_root_type 和 duplicate_member。未知细分码按 error_kind 回退。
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
			"byte_limit",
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
			"byte_limit",
			"JSON file exceeds the byte budget."
		)
	var failure: String = _read_failure_code(
		declared,
		observed,
		bytes.size(),
		read_error
	)
	if not failure.is_empty():
		var message: String = "JSON file length changed while reading." if failure == "file_changed" else error_string(read_error)
		return _fail(
			report,
			failure,
			message
		)
	return _parse_bytes(
		bytes,
		roots,
		options,
		report
	)


# --- 私有/辅助方法 ---

## 优先保留实际 I/O 错误。到达文件末尾时仍要核对本次实际取得的字节数。
## [br]
## @api private
static func _read_failure_code(
	declared: int,
	observed: int,
	received: int,
	read_error: Error
) -> String:
	if read_error != OK and read_error != ERR_FILE_EOF:
		return "file_read_failed"
	if declared != observed or declared != received:
		return "file_changed"
	return ""


## 文件和内存输入在完成长度检查后共用的解码步骤。
## [br]
## @api private
static func _parse_bytes(
	bytes: PackedByteArray,
	roots: Root,
	options: Dictionary,
	report: Dictionary
) -> Dictionary:
	if report.has("content_sha256"):
		report.content_sha256 = _FILES._sha256_bytes(bytes)
	if bytes.has(0):
		return _fail(
			report,
			"raw_nul_byte",
			"JSON contains a raw NUL byte."
		)
	if not _UTF8.is_valid(bytes):
		return _fail(
			report,
			"utf8_invalid",
			"JSON input is not valid UTF-8."
		)
	return _parse_text(
		bytes.get_string_from_utf8(),
		roots,
		options,
		report
	)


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
			"error_code": "",
			"error": "",
		}
	)
	var digest_requested: Variant = options.get("include_content_sha256", false)
	if digest_requested is bool and digest_requested:
		report["content_sha256"] = ""
	if not Root.values().has(roots):
		return _fail(
			report,
			"invalid_policy",
			"Unknown JSON root policy."
		)
	for key: Variant in options:
		if not (key is String or key is StringName):
			return _fail(
				report,
				"unknown_option",
				"JSON reader option keys must be strings."
			)
		var value: Variant = options[key]
		if _DEFAULT_LIMITS.has(key):
			if not value is int or value <= 0:
				return _fail(
					report,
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
					"invalid_policy",
					"Expected a bool for %s." % key
				)
		else:
			return _fail(
				report,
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


## 解析前检查预算和数值。重名位置先暂存，解析成功并接受根类型后再报告。
## [br]
## @api private
static func _parse_text(
	text: String,
	roots: Root,
	options: Dictionary,
	report: Dictionary
) -> Dictionary:
	var exact: bool = options.get("exact_integers", false)
	var reject_duplicates: bool = options.get("reject_duplicate_members", false)
	var duplicate: Dictionary = {}
	var admitted: String = _scan_text(
		text,
		report,
		exact,
		reject_duplicates and not exact,
		duplicate
	)
	if report.error_kind != "":
		return report
	var value: Variant
	if exact:
		var policy: _SOURCE_PARSER.DuplicatePolicy = (_SOURCE_PARSER.DuplicatePolicy.DEFER if reject_duplicates else _SOURCE_PARSER.DuplicatePolicy.KEEP_LAST)
		var parsed: Dictionary = _SOURCE_PARSER.new().parse_text(
			text,
			{
				"max_depth": report.max_depth,
				"max_nodes": report.max_nodes,
				"max_string_bytes": report.max_bytes,
				"capture_spans": false,
			},
			_decode_document_float,
			policy
		)
		if not parsed.ok:
			var code: String = "parse_failed"
			match str(parsed.error_kind):
				"input_budget_exceeded":
					match str(parsed.metadata.limit):
						"max_nodes":
							code = "node_limit"
						"max_depth":
							code = "nesting_depth_limit"
						"max_string_bytes":
							code = "string_length_limit"
				"number_out_of_range":
					code = "integer_out_of_range"
				"non_finite_number":
					code = "number_not_finite"
			report["pointer"] = parsed.pointer
			report["span"] = parsed.span
			return _fail(
				report,
				code,
				str(parsed.error)
			)
		duplicate = parsed.first_duplicate
		value = parsed.value
	else:
		var parser: JSON = JSON.new()
		if parser.parse(admitted) != OK:
			return _fail(
				report,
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
			"Expected %s, received %s."
			% [Root.keys()[roots], type_string(typeof(value))]
		)
	if not duplicate.is_empty():
		var message: String = "Repeated object member."
		if exact:
			report["pointer"] = duplicate.pointer
			report["span"] = duplicate.span
		else:
			message = "Repeated object member at character offset %d." % duplicate.offset
		return _fail(
			report,
			"duplicate_member",
			message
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
	exact: bool,
	check_keys: bool,
	duplicate: Dictionary
) -> String:
	var rewrites: _NumberRewrites = null if exact else _NumberRewrites.new()
	var depth: int = 0
	var nodes: int = 0
	var index: int = 0
	var comma: bool = false
	var object_keys: Array[Dictionary] = []
	var key_start: int = -1
	var key_end: int = -1
	var boundary: RegEx = RegEx.new()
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
				if (
					check_keys
					and code == 58
					and key_start >= 0
					and not object_keys.is_empty()
				):
					if _seen_key(
						text,
						key_start,
						key_end,
						object_keys[-1]
					):
						duplicate["offset"] = key_start
						check_keys = false
						object_keys.clear()
				key_start = -1
				index += 1
				continue
			125, 93:
				if comma or depth <= 0:
					var _trailing: Dictionary = _fail(
						report,
						"parse_failed",
						"Unexpected closing JSON delimiter."
					)
					return ""
				if (
					check_keys
					and code == 125
					and not object_keys.is_empty()
				):
					var _closed: Variant = object_keys.pop_back()
				key_start = -1
				depth -= 1
				index += 1
				continue
		comma = false
		key_start = -1
		nodes += 1
		if nodes > max_nodes:
			if not _SOURCE_PARSER._is_value_start(code):
				var _unexpected: Dictionary = _fail(
					report,
					"parse_failed",
					"Unexpected JSON token."
				)
				return ""
			var _nodes: Dictionary = _fail(
				report,
				"node_limit",
				"JSON exceeds its node budget."
			)
			return ""
		if code == 123 or code == 91:
			if check_keys and code == 123:
				object_keys.append({})
			depth += 1
			if depth > max_depth:
				var _depth: Dictionary = _fail(
					report,
					"nesting_depth_limit",
					"JSON exceeds its depth budget."
				)
				return ""
			index += 1
		elif code == 34:
			key_start = index
			index = _string_end(
				text,
				index,
				max_chars,
				report,
				boundary
			)
			key_end = index
			if index < 0:
				return ""
		elif (
			code == 45
			or (
				code >= 48
				and code <= 57
			)
		):
			index = _scan_number(
				text,
				index,
				report,
				rewrites
			)
			if index < 0:
				return ""
		else:
			var literal: String = "null"
			if code == 116:
				literal = "true"
			elif code == 102:
				literal = "false"
			elif code != 110:
				var _unexpected: Dictionary = _fail(
					report,
					"parse_failed",
					"Unexpected JSON token."
				)
				return ""
			if text.substr(
				index,
				literal.length()
			) != literal:
				var _literal: Dictionary = _fail(
					report,
					"parse_failed",
					"Invalid JSON literal."
				)
				return ""
			index += literal.length()
	return text if rewrites == null else rewrites._finish(text)


## 数字仅消费自身的词法单元。缺少成员分隔符属于结构错误。
## 精确模式校验浮点范围，但保留原始文本和位置，不构造改写片段。
## [br]
## @api private
static func _scan_number(
	text: String,
	start: int,
	report: Dictionary,
	rewrites: _NumberRewrites
) -> int:
	var digits: int = start + 1 if text.unicode_at(start) == 45 else start
	var integer_end: int = _digits_end(
		text,
		digits if digits != start else start + 1
	)
	var end: int = integer_end
	if (
		integer_end == digits
		or (
			integer_end > digits + 1
			and text.unicode_at(digits) == 48
		)
	):
		end = -1
	elif not _number_terminated(text, integer_end):
		end = _fraction_exponent_end(text, integer_end)
		if end >= 0 and not _number_terminated(text, end):
			var _delimiter: Dictionary = _fail(
				report,
				"parse_failed",
				"Missing delimiter after JSON number."
			)
			return -1
	if end < 0:
		var _syntax: Dictionary = _fail(
			report,
			"invalid_number",
			"Invalid JSON number."
		)
		return -1
	if (
		end == integer_end
		and (
			rewrites == null
			or end - digits <= 15
		)
	):
		return end
	var token: String = text.substr(
		start,
		end - start
	)
	var normalized: String = _normalize_json_number_token(token)
	if normalized.is_empty():
		var _number: Dictionary = _fail(
			report,
			"number_unrepresentable",
			"Unrepresentable JSON number."
		)
		return -1
	if not is_finite(normalized.to_float()):
		var _nonfinite: Dictionary = _fail(
			report,
			"number_not_finite",
			"JSON numbers must be finite."
		)
		return -1
	if rewrites != null and normalized != token:
		rewrites._replace(
			text,
			start,
			end,
			normalized
		)
	return end


## 返回引号后的位置。原始码点和转义后的码点均按一计，UTF-16 代理对合计一个字符。
## [br]
## @api private
static func _string_end(
	text: String,
	start: int,
	max_chars: int,
	report: Dictionary,
	boundary: RegEx
) -> int:
	var index: int = start + 1
	var count: int = 0
	while index < text.length():
		# 只额外看一个码点，既能识别恰好闭合的字符串，也不会遍历超预算长尾。
		var stop: int = index + mini(
			text.length() - index - 1,
			max_chars - count
		) + 1
		var end: int = _SOURCE_PARSER._plain_run_end(
			text,
			index,
			stop,
			boundary
		)
		count += end - index
		index = end
		if count > max_chars:
			return _string_over_limit(report)
		if index == text.length():
			break
		var code: int = text.unicode_at(index)
		index += 1
		if code == 34:
			return index
		count += 1
		if count > max_chars:
			return _string_over_limit(report)
		if code < 32:
			break
		if code != 92:
			break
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
		"Invalid or incomplete JSON string."
	)
	return -1


## 标量计量与连续片段计量共用相同的失败出口。
## [br]
## @api private
static func _string_over_limit(report: Dictionary) -> int:
	var _failure: Dictionary = _fail(
		report,
		"string_length_limit",
		"JSON string exceeds its character budget."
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
	code: String,
	message: String
) -> Dictionary:
	report.error_kind = _ERROR_KINDS[code]
	report.error_code = code
	report.error = (
		"[GFJsonDocumentReader][json_document_reader.%s] %s"
		% [code, message]
	)
	return report


## 仅在当前对象内比较解码后的成员名，发现首个重名后无需保留其它键。
## [br]
## @api private
static func _seen_key(
	text: String,
	start: int,
	end: int,
	members: Dictionary
) -> bool:
	var name: String = text.substr(
		start + 1,
		end - start - 2
	)
	if name.contains("\\"):
		name = str(
			JSON.parse_string(
				text.substr(
					start,
					end - start
				)
			)
		)
	if members.has(name):
		return true
	members[name] = true
	return false


## 返回连续 ASCII 十进制数字的开区间终点。无数字时返回起点。
## [br]
## @api private
static func _digits_end(text: String, start: int) -> int:
	var index: int = start
	while index < text.length():
		var digit: int = text.unicode_at(index)
		if digit < 48 or digit > 57:
			break
		index += 1
	return index


## 数字只能由空白、值分隔符、容器结尾或文档结尾终止。
## [br]
## @api private
static func _number_terminated(text: String, index: int) -> bool:
	if index == text.length():
		return true
	match text.unicode_at(index):
		32, 9, 10, 13, 44, 93, 125:
			return true
	return false


## 从已验证整数尾部继续读取小数和指数。片段缺少数字时返回负一。
## [br]
## @api private
static func _fraction_exponent_end(text: String, index: int) -> int:
	if text.unicode_at(index) == 46:
		var fraction: int = index + 1
		index = _digits_end(text, fraction)
		if index == fraction:
			return -1
	if index < text.length() and text.unicode_at(index) in [69, 101]:
		index += 1
		if index < text.length() and text.unicode_at(index) in [43, 45]:
			index += 1
		var exponent: int = index
		index = _digits_end(text, exponent)
		if index == exponent:
			return -1
	return index


## 精确整数模式仅改变整数的类型，小数和指数沿用普通模式的归一化与浮点转换。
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
	var parser_would_warn: bool = _exponent_would_warn(
		exponent,
		integer_digits.length(),
		combined_digits.length()
	)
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
	if _exponent_would_warn(
		scientific_exponent,
		1,
		significant_count
	):
		return ""
	return normalized


## 根据已分离的数字长度计算解析器采用的十进制指数。解析器只保留前 18 位，指数绝对值超过 511 时会发出警告。
## [br]
## @api private
static func _exponent_would_warn(
	exponent: int,
	integer_digits: int,
	total_digits: int
) -> bool:
	var effective_exponent: int = exponent + integer_digits - mini(total_digits, 18)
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


# --- 内部类 ---

## 仅供普通模式解析使用。没有替换时直接复用原始字符串。
## [br]
## @api private
class _NumberRewrites:


	# --- 私有变量 ---

	## 尚未复制的原文起点。
	## [br]
	## @api private
	var _unchanged: int = 0

	## 逐段保留原文和需要改写的数字。
	## [br]
	## @api private
	var _parts: PackedStringArray = PackedStringArray()


	# --- 私有/辅助方法 ---

	## 原始 token 下标始终相对输入文本。
	## [br]
	## @api private
	func _replace(
		text: String,
		start: int,
		end: int,
		normalized: String
	) -> void:
		var _kept: bool = _parts.append(
			text.substr(
				_unchanged,
				start - _unchanged
			)
		)
		var _replaced: bool = _parts.append(normalized)
		_unchanged = end


	## 必要时追加原文尾部，再一次性拼接。
	## [br]
	## @api private
	func _finish(text: String) -> String:
		if _parts.is_empty():
			return text
		var _tail: bool = _parts.append(text.substr(_unchanged))
		return "".join(_parts)
