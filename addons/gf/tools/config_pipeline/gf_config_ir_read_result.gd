## GFConfigIRReadResult: 仅在成功时提供独立的 IR 读取值。
##
## 未声明的可选 Schema 是合法的空值。错误和任意业务键都不参与成功判定。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since unreleased
class_name GFConfigIRReadResult
extends RefCounted


# --- 公开变量 ---

## 读取本身是否成功。请在访问 value 前先检查。
## [br]
## @api public
## [br]
## @since unreleased
var success: bool:
	get:
		return _error.is_empty()

## 本次读取的独立值。失败时为 null。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @schema value: Array of records, Schema, Dictionary or null according to the read method.
var value: Variant:
	get:
		return _value

## 失败原因，成功时为空字符串。
## [br]
## @api public
## [br]
## @since unreleased
var error: String:
	get:
		return _error


# --- 私有变量 ---

## 仅存储一次读取的有效结果。
## [br]
## @api private
var _value: Variant

## 未初始化时不能假定读取成功。
## [br]
## @api private
var _error: String = "invalid_ir_read"


# --- 框架内部方法 ---

## 只接受独立值，不借出快照内的可写对象。
## [br]
## @api framework_internal
static func accepted(data: Variant) -> GFConfigIRReadResult:
	var result: GFConfigIRReadResult = GFConfigIRReadResult.new()
	result._value = data
	result._error = ""
	return result


## 失败时丢弃已经读出的部分值。
## [br]
## @api framework_internal
static func rejected(reason: String) -> GFConfigIRReadResult:
	var result: GFConfigIRReadResult = GFConfigIRReadResult.new()
	if not reason.is_empty():
		result._error = reason
	return result
