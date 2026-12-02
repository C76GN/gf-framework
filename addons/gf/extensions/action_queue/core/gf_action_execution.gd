## 一次表现动作的执行句柄。终态表示生产者已经结束写入，取消请求可先于停止确认。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since unreleased
class_name GFActionExecution
extends GFAsyncCompletion


# --- 私有变量 ---

## 本次执行的控制接收者，在句柄存活期间保留其生命周期。
## [br]
## @api private
var _controller: Object = null

## 仅向生产者传递首次取消请求。
## [br]
## @api private
var _cancel_requested: bool = false

## 生产者已撤销本次执行的写权限。
## [br]
## @api private
var _writes_stopped: bool = false

## 编排结束后仍需确认已停止写入的子执行。
## [br]
## @api private
var _writers: Array[GFActionExecution] = []

## 当前正在委托的控制操作，防止动作钩子反调同一操作。
## [br]
## @api private
var _active_control: StringName = &""

## 此轮原生动效所在的节点，在结算时解除绑定。
## [br]
## @api private
var _guard: Node

## 已由一次编排启动接收，防止同一执行作为下一次启动的结果复用。
## [br]
## @api private
var _claimed: bool = false

## 组合正在接收子动作的启动结果，此时尚未知道它是否仍能写入。
## [br]
## @api private
var _starting_writer: bool = false


# --- Godot 生命周期方法 ---

func _init(controller: Object = null) -> void:
	_controller = controller


# --- 公共方法 ---

## 标记成功完成。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param result: 成功结果。
## [br]
## @param metadata: 终态元数据。
## [br]
## @return 主线程首次进入终态时返回 true；非主线程或已有终态时返回 false。
## [br]
## @schema result: Variant，调用方定义的成功结果。
## [br]
## @schema metadata: Dictionary，调用方定义的终态元数据。
func succeed(result: Variant = null, metadata: Dictionary = {}) -> bool:
	var settled: bool = super.succeed(result, metadata)
	if settled:
		_disconnect_guard()
		_controller = null
	return settled


## 标记失败完成。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param error: 失败说明。
## [br]
## @param metadata: 终态元数据。
## [br]
## @return 主线程首次进入终态时返回 true；非主线程或已有终态时返回 false。
## [br]
## @schema metadata: Dictionary，调用方定义的终态元数据。
func fail(error: String = "", metadata: Dictionary = {}) -> bool:
	var settled: bool = super.fail(
		error if not error.is_empty() else "action_failed",
		metadata
	)
	if settled:
		_disconnect_guard()
		_controller = null
	return settled


## 标记取消完成。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param reason: 取消原因。
## [br]
## @param metadata: 终态元数据。
## [br]
## @param result: 可选取消结果。
## [br]
## @return 主线程首次进入终态时返回 true；非主线程或已有终态时返回 false。
## [br]
## @schema metadata: Dictionary，调用方定义的终态元数据。
## [br]
## @schema result: Variant，调用方定义的取消结果。
func cancel(
	reason: StringName = &"cancelled",
	metadata: Dictionary = {},
	result: Variant = null
) -> bool:
	var settled: bool = super.cancel(
		reason,
		metadata,
		result
	)
	if settled:
		_disconnect_guard()
		_controller = null
	return settled


## 等本次执行结束。已经结算时立即返回，便于先完成后等待。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 本次已结算的句柄。
func wait() -> GFActionExecution:
	if is_pending():
		await completed
	return self


## 创建当场成功的执行结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 本次执行独有的成功句柄。
static func success() -> GFActionExecution:
	var execution: GFActionExecution = GFActionExecution.new()
	var _settled: bool = execution.succeed()
	return execution


## 创建带明确原因的启动失败结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param reason: 失败原因。
## [br]
## @return 本次执行独有的失败句柄。
static func failure(reason: String) -> GFActionExecution:
	var execution: GFActionExecution = GFActionExecution.new()
	var _settled: bool = execution.fail(reason)
	return execution


## 请求停止本次执行，生产者停止写入后应确认取消。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param reason: 请求停止的原因。
func request_cancel(reason: StringName = &"cancelled") -> void:
	if _cancel_requested or not is_pending():
		return
	_cancel_requested = true
	_control(&"cancel", reason)


## 暂停本次执行，保留运行状态。
## [br]
## @api public
## [br]
## @since unreleased
func request_pause() -> void:
	_control(&"pause")


## 继续本次执行。
## [br]
## @api public
## [br]
## @since unreleased
func request_resume() -> void:
	_control(&"resume")


## 请求生产者落实终点，成功或失败由生产者确认。
## [br]
## @api public
## [br]
## @since unreleased
func request_finish() -> void:
	_control(&"finish")


## 生产者确认本次执行已永久放弃对目标的写权限。
## [br]
## @api public
## [br]
## @since unreleased
func confirm_writes_stopped() -> void:
	_writes_stopped = true


## 检查是否可以安全接管原执行写入的目标。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 已终结或生产者明确撤销写权限时返回 true。
func has_stopped_writing() -> bool:
	if _starting_writer:
		return false
	if _writes_stopped:
		return true
	if not is_completed():
		return false
	for writer: GFActionExecution in _writers:
		if not writer.has_stopped_writing():
			return false
	return true


## 将本次原生写入的生命周期绑定到节点。节点离树时请求取消。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param node: 实际承载本次写入的节点。
func cancel_on_tree_exit(node: Node) -> void:
	_disconnect_guard()
	if is_pending() and is_instance_valid(node):
		_guard = node
		var _connected: Error = node.tree_exiting.connect(_on_tree_exiting) as Error


# --- 可重写钩子 / 虚方法 ---

## 外部取消令牌请求动作停止，实际写入者负责确认终态。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param reason: 原因。
## [br]
## @param _token_metadata: 令牌元数据。
## [br]
## @schema _token_metadata: Dictionary，令牌随附的项目上下文。
func _handle_token_cancel(reason: StringName, _token_metadata: Dictionary) -> void:
	request_cancel(reason)


# --- 层内方法 ---

## 绑定到一次启动，拒绝重复使用同一执行身份。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @return 首次接收该执行时为 true。
func claim_start() -> bool:
	if _claimed:
		return false
	_claimed = true
	return true


## 标记组合开始调用一个可能同步替换队列的子动作。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
func begin_writer_start() -> void:
	_starting_writer = true


## 登记实际返回的写入者，再解除启动保护。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param writer: 刚刚从子动作启动入口返回的执行。
func end_writer_start(writer: GFActionExecution) -> void:
	track_writer(writer)
	_starting_writer = false


## 将另一个已结算执行的结果交给本次编排，保留失败与取消原因。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param source: 实际生产结果的执行句柄。
func settle_from(source: GFActionExecution) -> void:
	if source.is_successful():
		var _done: bool = succeed(
			source.get_result(),
			source.get_metadata()
		)
	elif source.is_cancelled():
		var _cancelled: bool = cancel(
			source.get_cancel_reason(),
			source.get_metadata(),
			source.get_result()
		)
	elif source.is_failed():
		var _failed: bool = fail(
			source.get_error(),
			source.get_metadata()
		)


## 将子执行的写入生命周期纳入本编排的接管检查。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param writer: 仍可能写入目标的本轮子执行。
func track_writer(writer: GFActionExecution) -> void:
	if (
		writer != null
		and writer != self
		and not writer.has_stopped_writing()
	):
		# 串行或无限重复只需保留仍能写入的前一轮。
		while not _writers.is_empty() and _writers[-1].has_stopped_writing():
			_writers.pop_back()
		_writers.append(writer)


# --- 私有/辅助方法 ---

## 撤销节点上的本次订阅。
## [br]
## @api private
func _disconnect_guard() -> void:
	if is_instance_valid(_guard) and _guard.tree_exiting.is_connected(_on_tree_exiting):
		_guard.tree_exiting.disconnect(_on_tree_exiting)
	_guard = null


## 将操作和句柄身份交给生产者，旧句柄不能控制其他执行。
## [br]
## @api private
func _control(operation: StringName, reason: StringName = &"") -> void:
	if (
		not is_pending()
		or not is_instance_valid(_controller)
		or (
			_active_control != &""
			and operation != &"cancel"
		)
	):
		return
	if _controller.has_method("control_action_execution"):
		var previous: StringName = _active_control
		_active_control = operation
		_controller.call(
			"control_action_execution",
			self,
			operation,
			reason
		)
		_active_control = previous


# --- 信号处理函数 ---

## 节点离树时取消这次写入。
## [br]
## @api private
func _on_tree_exiting() -> void:
	request_cancel(&"target_left_tree")
