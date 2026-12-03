## 保管启动后继续运行的表现动作，由项目在场景或所属服务结束时请求清理。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFActionExecutionOwner
extends RefCounted


# --- 信号 ---

## 所持有的异步执行已结算。项目可读取成功、失败或取消原因。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param execution: 已从所有者的待处理集合移出的本次执行。
signal execution_settled(execution: GFActionExecution)


# --- 私有变量 ---

## 仍需保管的本次执行及其完成监听。
## [br]
## @api private
var _executions: Dictionary = {}

## 关闭的所有者拒绝接管新的执行。
## [br]
## @api private
var _closed: bool = false


# --- 公共方法 ---

## 接管一个可查询的执行，结算后自动释放。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param execution: 需要接管的本次执行。
## [br]
## @return 所有者已接管或执行已经结束时返回 true。
func adopt(execution: GFActionExecution) -> bool:
	if execution == null or _closed:
		return false
	if execution.is_completed() or _executions.has(execution):
		return true
	_executions[execution] = true
	var _connected: Error = execution.completed.connect(
		_on_execution_completed,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	return true


## 请求停止所有由本作用域持有的执行，并关闭作用域。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param reason: 发送给每个执行的取消原因。
func close(reason: StringName = &"owner_closed") -> void:
	_closed = true
	for execution: GFActionExecution in _executions.keys():
		execution.request_cancel(reason)


## 查询仍由本作用域持有的执行数量。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 尚未结算的执行数。
func get_pending_count() -> int:
	return _executions.size()


# --- 层内方法 ---

## 表示所有者仍允许已接收的步骤启动后续工作。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @return 未关闭时为 true。
func is_open() -> bool:
	return not _closed


# --- 信号处理函数 ---

## 执行结算后释放该句柄。
## [br]
## @api private
func _on_execution_completed(execution: GFAsyncCompletion) -> void:
	if _executions.erase(execution) and execution is GFActionExecution:
		var finished: GFActionExecution = execution
		execution_settled.emit(finished)
