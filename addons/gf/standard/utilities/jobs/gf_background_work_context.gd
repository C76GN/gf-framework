## GFBackgroundWorkContext: CPU/IO worker 的线程安全只读协作取消句柄。
##
## Utility 为已接纳的 CPU/IO work record 建立并由 Task 持有。
## opt-in 时作为 worker 第二参数；无需 release，终态、clear、dispose 后仍可读且不延长 Utility/线程寿命。
## 自行 new() 得到未绑定对象，不能作为取消入口。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 11.0.0
class_name GFBackgroundWorkContext
extends RefCounted


# --- 枚举 ---

## 框架拥有的稳定取消原因。
## [br]
## @api public
## [br]
## @since 11.0.0
enum CancellationReason {
	## 尚未请求取消。
	NONE = 0,
	## cancel_work() 请求取消。
	CANCEL_WORK = 1,
	## cancel_all() 请求取消。
	CANCEL_ALL = 2,
	## clear_all() 请求取消并清空任务。
	CLEAR_ALL = 3,
	## GFBackgroundWorkUtility.dispose() 请求取消。
	UTILITY_DISPOSED = 4,
}


# --- 私有变量 ---

## 上下文拥有唯一写入入口，视图只保留同一份取消状态。
## [br]
## @api private
var _state: _CancellationState = _CancellationState.new()

## 在工作交给线程前创建，所有读取者共用同一视图。
## [br]
## @api private
var _token: _WorkerCancellationView = _WorkerCancellationView.new(_state)

## 首次绑定的工作 ID；未绑定时为空名称。
## [br]
## @api private
## [br]
var _work_id: StringName = &""


# --- 公共方法 ---

## 返回所属工作的稳定 ID。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 建立上下文时从 work record 冻结的工作 ID。
func get_work_id() -> StringName:
	_state._mutex.lock()
	var work_id: StringName = _work_id
	_state._mutex.unlock()
	return work_id


## 获取供执行预算和快照复制轮询的线程安全视图。
## 重复读取返回同一对象。视图不保留工作、线程或服务，清理后仍能读取首次请求的原因和时间。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 只读视图。未取消时原因为空，否则为 cancel_work、cancel_all、clear_all 或 utility_disposed。
func get_cancel_token() -> GFCancellationView:
	return _token


## 返回是否已经收到取消请求。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 已请求取消时返回 true。
func is_cancel_requested() -> bool:
	return _token.is_cancel_requested()


## 返回稳定取消原因。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 首次取消请求提供的原因；未取消时为 NONE。
func get_cancel_reason() -> CancellationReason:
	return _state._read_reason()


## 返回首次取消请求发生时的 Time.get_ticks_msec()。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 首次取消请求的毫秒 tick；未取消时为 0。
func get_cancel_requested_msec() -> int:
	return _token.get_cancel_requested_msec()


## 获取纯数据取消状态快照。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @return 同一锁采样的取消状态快照。
## [br]
## @schema return: Dictionary，精确包含 work_id: String、cancel_requested: bool、cancel_reason: int、cancel_reason_name: String 和 cancel_requested_msec: int。
func get_debug_snapshot() -> Dictionary:
	_state._mutex.lock()
	var snapshot: Dictionary = {
		"work_id": String(_work_id),
		"cancel_requested": _state._reason != CancellationReason.NONE,
		"cancel_reason": _state._reason,
		"cancel_reason_name": cancellation_reason_name(_state._reason),
		"cancel_requested_msec": _state._requested_msec,
	}
	_state._mutex.unlock()
	return snapshot


## 获取取消原因名称。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param reason: 取消原因。
## [br]
## @return 稳定的小写原因名称。
static func cancellation_reason_name(reason: CancellationReason) -> String:
	match reason:
		CancellationReason.NONE:
			return "none"
		CancellationReason.CANCEL_WORK:
			return "cancel_work"
		CancellationReason.CANCEL_ALL:
			return "cancel_all"
		CancellationReason.CLEAR_ALL:
			return "clear_all"
		CancellationReason.UTILITY_DISPOSED:
			return "utility_disposed"
	return "unknown"


# --- 框架内部方法 ---

## 绑定所属工作 ID。
## [br]
## @api framework_internal
## [br]
## @param work_id: 已冻结的非空工作 ID。
## [br]
## @return 首次绑定或同值重复绑定返回 OK；其它情况返回错误。
func configure_for_framework(work_id: StringName) -> Error:
	if work_id == &"":
		return ERR_INVALID_PARAMETER
	_state._mutex.lock()
	var error: Error = OK
	if _work_id == &"":
		_work_id = work_id
	elif _work_id != work_id:
		error = ERR_ALREADY_IN_USE
	_state._mutex.unlock()
	return error


## 原子发布取消请求。
## [br]
## @api framework_internal
## [br]
## @param reason: 非 NONE 的稳定取消原因。
## [br]
## @return 首次发布返回 true；重复请求返回 false 且不覆盖原原因。
func request_cancel_for_framework(reason: CancellationReason) -> bool:
	if reason == CancellationReason.NONE:
		return false
	_state._mutex.lock()
	if _state._reason != CancellationReason.NONE:
		_state._mutex.unlock()
		return false
	_token._register_cancellation()
	_state._reason = reason
	_state._requested_msec = Time.get_ticks_msec()
	_state._mutex.unlock()
	return true


# --- 内部类 ---

## 保留首次请求的原因与时间，不反向引用上下文。
## [br]
## @api private
class _CancellationState extends RefCounted:


	# --- 私有变量 ---

	## 同步工作标识、取消发布和快照采样。
	## [br]
	## @api private
	var _mutex: Mutex = Mutex.new()

	## NONE 表示尚未收到请求。
	## [br]
	## @api private
	var _reason: CancellationReason = CancellationReason.NONE

	## 与首次原因在同一临界区提交。
	## [br]
	## @api private
	var _requested_msec: int = 0


	# --- 私有/辅助方法 ---

	## 轮询只读取枚举，避免在热循环构造文本或字典。
	## [br]
	## @api private
	func _read_reason() -> CancellationReason:
		_mutex.lock()
		var reason: CancellationReason = _reason
		_mutex.unlock()
		return reason


## 为后台检查点提供无信号的只读视图。
## [br]
## @api private
class _WorkerCancellationView extends GFCancellationView:


	# --- 私有变量 ---

	## 独立于任务和 Utility 生命周期的共享取消状态。
	## [br]
	## @api private
	var _state: _CancellationState


	# --- Godot 生命周期方法 ---

	## 绑定上下文的唯一取消状态。
	## [br]
	## @api private
	func _init(state: _CancellationState) -> void:
		_state = state


	# --- 公共方法 ---

	## 轮询后台工作取消状态。
	## [br]
	## @api public
	## [br]
	## @since unreleased
	## [br]
	## @return 已收到取消请求时返回 true。
	func is_cancel_requested() -> bool:
		return _state._read_reason() != CancellationReason.NONE


	## 将后台工作的首次取消原因映射为轮询协议的名称。
	## [br]
	## @api public
	## [br]
	## @since unreleased
	## [br]
	## @return 取消前为空，取消后为上下文的稳定原因名称。
	func get_cancel_reason() -> StringName:
		var reason: CancellationReason = _state._read_reason()
		if reason == CancellationReason.NONE:
			return &""
		return StringName(GFBackgroundWorkContext.cancellation_reason_name(reason))


	## 读取与上下文一致的首次请求时间。
	## [br]
	## @api public
	## [br]
	## @since unreleased
	## [br]
	## @return 首次取消请求的毫秒 tick，未取消时为 0。
	func get_cancel_requested_msec() -> int:
		_state._mutex.lock()
		var requested_msec: int = _state._requested_msec
		_state._mutex.unlock()
		return requested_msec
