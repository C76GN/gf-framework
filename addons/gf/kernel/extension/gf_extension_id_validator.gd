## GFExtensionIdValidator: GF 扩展 ID 语法校验辅助。
##
## 维护扩展 ID 的唯一正则事实来源，并缓存编译结果，避免 manifest、preset 和设置入口重复构造 RegEx。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
class_name GFExtensionIdValidator
extends RefCounted


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")

## 扩展 ID 的正则语法：点分段且每段以小写字母开头。
## [br]
## @api private
const _EXTENSION_ID_PATTERN: String = "^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)+$"


# --- 私有变量 ---

## 已编译并缓存的扩展 ID 正则；编译失败时为 null。
## [br]
## @api private
static var _extension_id_regex: RegEx = null

## 标记是否已尝试编译扩展 ID 正则。
## [br]
## @api private
static var _has_compile_attempt: bool = false

## 最近一次扩展 ID 正则编译返回的错误码。
## [br]
## @api private
static var _compile_error: Error = OK


# --- 框架内部方法 ---

## 判断文本是否是合法 GF 扩展 ID。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
## [br]
## @param extension_id: 要检查的扩展 ID。
## [br]
## @return 满足扩展 ID 语法时返回 true。
static func is_valid_extension_id(extension_id: String) -> bool:
	return get_extension_id_validation_error(extension_id).is_empty()


## 获取扩展 ID 语法错误。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
## [br]
## @param extension_id: 要检查的扩展 ID。
## [br]
## @param field_name: 报错中使用的字段名。
## [br]
## @return ID 合法时返回空字符串，否则返回错误说明。
static func get_extension_id_validation_error(extension_id: String, field_name: String = "id") -> String:
	var diagnostic: Dictionary = get_id_diagnostic(extension_id, field_name)
	return str(diagnostic.get("message", ""))


## 校验扩展 ID，保留发生错误的字段名和未经拆分的 ID。
## [br]
## @api framework_internal
## [br]
## @layer kernel/extension
## [br]
## @param extension_id: 扩展标识。
## [br]
## @param field_name: 声明此 ID 的字段。
## [br]
## @return 有问题时为结构化诊断。
## [br]
## @schema return: Empty Dictionary or GFDiagnosticMessage record.
static func get_id_diagnostic(extension_id: String, field_name: String = "id") -> Dictionary:
	var normalized_id: String = extension_id.strip_edges()
	if normalized_id.is_empty():
		return _DIAGNOSTIC_MESSAGE_SCRIPT.create(
			"editor.manifest.required",
			"%s is required",
			[field_name]
		)

	var regex: RegEx = _get_extension_id_regex()
	if regex == null:
		return _DIAGNOSTIC_MESSAGE_SCRIPT.create(
			"editor.manifest.identifier_regex",
			"%s validator failed to compile",
			[field_name]
		)
	if regex.search(normalized_id) == null:
		return _DIAGNOSTIC_MESSAGE_SCRIPT.create(
			"editor.manifest.identifier_segments",
			"%s must use lowercase dotted identifier segments: %s",
			[field_name, normalized_id]
		)
	return {}


# --- 私有/辅助方法 ---

## 首次调用时编译 ID 正则并缓存结果；编译失败时缓存 null。
## [br]
## @api private
static func _get_extension_id_regex() -> RegEx:
	if not _has_compile_attempt:
		_has_compile_attempt = true
		_extension_id_regex = RegEx.new()
		_compile_error = _extension_id_regex.compile(_EXTENSION_ID_PATTERN)
		if _compile_error != OK:
			_extension_id_regex = null
	return _extension_id_regex
