## GFConfigOptionsResult: 一次配置选项合成的结果。
##
## 先检查 success。失败时 options 为 null，不能传给构建、生成或写入入口。
## 成功的选项字典可自由使用 success、error、error_code 等业务字段。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since unreleased
class_name GFConfigOptionsResult
extends RefCounted


# --- 公开变量 ---

## 本次合成是否成功。只读。
## [br]
## @api public
## [br]
## @since unreleased
var success: bool:
	get:
		return _values != null

## 成功时为本次合成的 Dictionary，失败时为 null。仅在确认 success 后读取。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @schema options: Dictionary containing the effective stage settings, or null on failure.
var options: Variant:
	get:
		return _values

## 失败的原因。成功时为空字符串。
## [br]
## @api public
## [br]
## @since unreleased
var error: String:
	get:
		return _reason


# --- 私有变量 ---

## 成功结果持有选项，不额外复制合成完成的容器图。
## [br]
## @api private
var _values: Variant = null

## 未完成初始化的实例默认拒绝执行。
## [br]
## @api private
var _reason: String = "invalid_option_composition"


# --- 公共方法 ---

## 封装已成功合成的选项。允许空字典、只读字典和强类型字典。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param values: 本次执行的有效参数。
## [br]
## @schema values: Dictionary of project and framework options for one stage.
## [br]
## @return: 持有该字典的成功结果。
static func accepted(values: Dictionary) -> GFConfigOptionsResult:
	var result: GFConfigOptionsResult = GFConfigOptionsResult.new()
	result._values = values
	result._reason = ""
	return result


## 拒绝本次合成。自定义扩展可提供项目诊断。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param reason: 失败原因。留空时报告 invalid_option_composition。
## [br]
## @return: 不携带选项的失败结果。
static func rejected(reason: String = "") -> GFConfigOptionsResult:
	var result: GFConfigOptionsResult = GFConfigOptionsResult.new()
	if not reason.is_empty():
		result._reason = reason
	return result


# --- 框架内部方法 ---

## 仅用于向已经有独立 success 协议的计划入口传递诊断。
## [br]
## @api framework_internal
## [br]
## @schema return: Dictionary with success, error, error_kind and error_code.
func _failure_report() -> Dictionary:
	return {
		"success": false,
		"error": error,
		"error_kind": "invalid_option_composition",
		"error_code": ERR_INVALID_PARAMETER,
	}
