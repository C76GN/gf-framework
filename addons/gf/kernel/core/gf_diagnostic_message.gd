## 一条可跨进程传递的 GF 诊断。生成者同时记录稳定标识、原始参数与供日志或 CLI 使用的消息。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since unreleased
class_name GFDiagnosticMessage
extends RefCounted


# --- 公共方法 ---

## 以同一组参数生成原文和可本地化的记录。标识对应工具公开的词条键。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param id: 生产者命名空间中的诊断标识。
## [br]
## @param source: 机器报告所使用的原文模板。
## [br]
## @param arguments: 按模板顺序提供标量。子原因可显式传入另一条诊断记录。
## [br]
## @schema arguments: Array of format arguments. Nested GFDiagnosticMessage records retain their own id, arguments and message.
## [br]
## @return 独立的纯数据记录，message 可直接写入原始日志。
## [br]
## @schema return: Dictionary with id:String, arguments:Array and message:String. integer_arguments maps decimal indices to exact signed decimal integers. float_arguments maps decimal indices of finite floats to the 16 lowercase hex digits of their little-endian IEEE 754 binary64 bytes. Nested records use the same shape.
static func create(
	id: String,
	source: String,
	arguments: Array = []
) -> Dictionary:
	var values: Array = []
	var stored: Array = []
	var integer_arguments: Dictionary = {}
	var float_arguments: Dictionary = {}
	for argument: Variant in arguments:
		if argument is NodePath or argument is StringName:
			argument = str(argument)
		if argument is int:
			integer_arguments[str(stored.size())] = str(argument)
		elif argument is float:
			var number: float = argument
			if is_finite(number):
				var bytes: PackedByteArray = PackedByteArray()
				var _resized: int = bytes.resize(8)
				bytes.encode_double(0, number)
				float_arguments[str(stored.size())] = bytes.hex_encode()
		stored.append(argument)
		if is_record(argument):
			var nested: Dictionary = argument
			values.append(nested["message"])
		else:
			values.append(argument)
	var message: String = source
	if not values.is_empty():
		message = source % values
	elif not id.is_empty():
		message = source.replace("%%", "%")
	var diagnostic: Dictionary = {
		"id": id,
		"arguments": stored.duplicate(true),
		"message": message,
	}
	if not integer_arguments.is_empty():
		diagnostic["integer_arguments"] = integer_arguments
	if not float_arguments.is_empty():
		diagnostic["float_arguments"] = float_arguments
	return diagnostic


## 从一组诊断导出原文，保留产生顺序与重复项。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param diagnostics: 同一次操作产生的诊断。
## [br]
## @schema diagnostics: Array of GFDiagnosticMessage records.
## [br]
## @return 对应的原始消息。
static func messages(diagnostics: Array[Dictionary]) -> Array[String]:
	var result: Array[String] = []
	for diagnostic: Dictionary in diagnostics:
		result.append(str(diagnostic["message"]))
	return result


## 检查动态值是否符合诊断记录的最小协议。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param value: 待检查的原文或结构化记录。
## [br]
## @schema value: Variant accepting any value.
## [br]
## @return 值包含类型正确的 id、arguments 和 message 时为 true。
static func is_record(value: Variant) -> bool:
	if not value is Dictionary:
		return false
	var record: Dictionary = value
	return (
		record.get("id") is String
		and record.get("arguments") is Array
		and record.get("message") is String
	)


## 读取日志使用的原文。项目提供的字符串按原值返回。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param value: 原文或结构化记录。
## [br]
## @schema value: Variant accepting String or a GFDiagnosticMessage record.
## [br]
## @return 生产者提供的原文。
static func raw_text(value: Variant) -> String:
	if is_record(value):
		var record: Dictionary = value
		return str(record["message"])
	return str(value)


## 为原有字符串字段同时写入原文和可选诊断。重新写入自由文字会清除旧的绑定。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param report: 拥有该消息字段的报告。
## [br]
## @schema report: Dictionary mutated in place.
## [br]
## @param field: 原始字符串字段名。
## [br]
## @param value: 自由文字或由 create 生成的记录。
## [br]
## @schema value: Variant accepting String or a GFDiagnosticMessage record.
static func set_field(
	report: Dictionary,
	field: String,
	value: Variant
) -> void:
	var binding: String = field + "_diagnostic"
	if is_record(value):
		var record: Dictionary = value
		report[field] = record["message"]
		report[binding] = record.duplicate(true)
	else:
		report[field] = str(value)
		var _erased: bool = report.erase(binding)


## 取出可继续传给父报告的原始参数或不透明的自由文字。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param report: 含消息字段的报告。
## [br]
## @schema report: Dictionary with an optional field-specific diagnostic.
## [br]
## @param field: 原始字符串字段名。
## [br]
## @param fallback: 缺少字段时返回的原文。
## [br]
## @return 有效且属于当前消息的记录，或原文。
## [br]
## @schema return: Variant containing a GFDiagnosticMessage record or String.
static func get_field(
	report: Dictionary,
	field: String,
	fallback: String = ""
) -> Variant:
	var value: Variant = report.get(field + "_diagnostic")
	var raw: String = str(report.get(field, fallback))
	if is_record(value):
		var record: Dictionary = value
		if record["message"] == raw:
			return record
	return raw


## 按消息位置保存参数绑定，保留重复项和原有字符串列表的顺序。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param values: 原始消息列表。
## [br]
## @param bindings: 此列表专用的参数绑定。
## [br]
## @schema bindings: Dictionary keyed by decimal list index. Values are GFDiagnosticMessage records.
## [br]
## @param record: 生产者生成的诊断。
## [br]
## @schema record: GFDiagnosticMessage record.
static func append_record(
	values: Array[String],
	bindings: Dictionary,
	record: Dictionary
) -> void:
	bindings[str(values.size())] = record.duplicate(true)
	values.append(str(record["message"]))
