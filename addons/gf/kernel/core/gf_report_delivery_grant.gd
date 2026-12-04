## 项目授予一个具体接收方和用途的可撤回发送权限，可进一步限定单份报告。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since unreleased
class_name GFReportDeliveryGrant
extends RefCounted


# --- 私有变量 ---

## 唯一获准接收记录的交付回调。
## [br]
## @api private
var _receiver: Callable

## 接收方获准使用报告的用途。
## [br]
## @api private
var _purpose: StringName

## 非空时只授权该稳定报告标识。
## [br]
## @api private
var _report_id: String

## 项目已撤回本授权。
## [br]
## @api private
var _revoked: bool = false


# --- Godot 生命周期方法 ---

func _init(
	receiver: Callable = Callable(),
	purpose: StringName = &"",
	report_id: String = ""
) -> void:
	_receiver = receiver
	_purpose = purpose
	_report_id = report_id


# --- 公共方法 ---

## 核对项目授权的实际接收方、用途及报告标识。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param receiver: 即将取得报告的回调。
## [br]
## @param purpose: 本次发送的用途。
## [br]
## @param report_id: 本次报告标识。
## [br]
## @return 当前精确的接收方和用途获准时返回 true。
func allows(
	receiver: Callable,
	purpose: StringName,
	report_id: String = ""
) -> bool:
	return (
		remains_valid_for(receiver)
		and purpose == _purpose
		and (
			_report_id.is_empty()
			or _report_id == report_id
		)
	)


## 确认已按用途和报告标识验收的记录仍获准交给同一接收方。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param receiver: 入队时已通过 allows 检查的接收回调。
## [br]
## @return 原授权仍有效且绑定同一接收方时为 true。
func remains_valid_for(receiver: Callable) -> bool:
	return (
		not _revoked
		and _purpose != &""
		and receiver.is_valid()
		and receiver == _receiver
	)


## 撤回本次授权。再次发送需要由项目创建新的授权。
## [br]
## @api public
## [br]
## @since unreleased
func revoke() -> void:
	_revoked = true
	_receiver = Callable()
