## GFInputTextProvider: 输入文本格式化扩展点。
##
## 项目可继承此资源，为特定设备、平台、本地化或图标字体提供自定义文本。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since 3.17.0
class_name GFInputTextProvider
extends Resource


# --- 导出变量 ---

## 优先级。数值越大越先尝试。
## [br]
## @api public
@export var priority: int = 0


# --- 公共方法 ---

## 获取优先级。
## [br]
## @api public
## [br]
## @return 优先级。
func get_priority() -> int:
	return priority


## 判断是否支持指定输入事件。
## [br]
## @api public
## [br]
## @param _input_event: 输入事件。
## [br]
## @param _options: 调用选项。
## [br]
## @schema _options: Dictionary，由 GFInputFormatter 传入，包含 provider 特定格式化字段。
## [br]
## @return 支持返回 true。
func supports_event(_input_event: InputEvent, _options: Dictionary = {}) -> bool:
	return false


## 获取输入事件文本。
## [br]
## @api public
## [br]
## @param _input_event: 输入事件。
## [br]
## @param _options: 调用选项。
## [br]
## @schema _options: Dictionary，由 GFInputFormatter 传入，包含 provider 特定格式化字段。
## [br]
## @return 文本；返回空字符串会回退到后续 provider 或默认格式化。
func get_event_text(_input_event: InputEvent, _options: Dictionary = {}) -> String:
	return ""


## 仅在框架生成设备标签后调用调用方提供的文本投影。未设置回调时保留通用设备文本。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param source: 框架内置的设备标签。
## [br]
## @param options: 格式化选项。
## [br]
## @schema options: Dictionary，可通过 builtin_text_formatter 提供接收和返回 String 的 Callable。
## [br]
## @return 显示文本。
static func format_builtin_text(source: String, options: Dictionary) -> String:
	var formatter: Variant = options.get("builtin_text_formatter")
	if formatter is Callable:
		var project_text: Callable = formatter
		if project_text.is_valid():
			var value: Variant = project_text.call(source)
			if value is String:
				return value
	return source


## 将带设备编号的内置标签传给调用方，保留原始整数与通用显示文本。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param record: 内置设备标签的稳定标识及编号。
## [br]
## @schema record: GFDiagnosticMessage record.
## [br]
## @param options: 显示选项。
## [br]
## @schema options: Dictionary with optional builtin_diagnostic_formatter Callable accepting a record.
## [br]
## @return 投影结果或原有的通用文本。
static func format_builtin_diagnostic(record: Dictionary, options: Dictionary) -> String:
	var formatter: Variant = options.get("builtin_diagnostic_formatter")
	if formatter is Callable:
		var project_formatter: Callable = formatter
		if project_formatter.is_valid():
			var text: Variant = project_formatter.call(record)
			if text is String:
				return text
	return format_builtin_text(
		str(record["message"]),
		options
	)
