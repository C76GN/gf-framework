## 一次表现动作的执行句柄。取消请求和实际停写可分别确认。组合执行可通过 has_stopped_writing() 查询所有写入者。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since unreleased
class_name GFActionExecution
extends GFAsyncCompletion


# --- 信号 ---

## 已登记的清理方可以释放本次执行及其写入者。
## [br]
## @api private
signal _writers_stopped


# --- 常量 ---

## 主循环保管已脱离编排且仍在写入的执行，最后一项停写后移除。
## [br]
## @api private
const _RETIREMENTS: StringName = &"_gf_retiring_action_executions"


# --- 私有变量 ---

## 主线程终态的严格提交顺序，不依赖时钟精度。
## [br]
## @api private
static var _next_commit_order: int = 0

## 尚未返回的同步终态通知层数。
## [br]
## @api private
static var _notification_depth: int = 0

## 同一轮通知中需要裁决的竞速及其最早候选次序。
## [br]
## @api private
static var _race_decisions: Dictionary[Callable, int] = {}

## 本结果生效的次序。透明转发沿用实际生产者的次序。
## [br]
## @api private
var _commit_order: int = 0

## 本次结果来自不满足的前置条件或没有可执行候选的竞速。
## [br]
## @api private
var _inapplicable: bool = false

## 透明转发时保留源终态的时间，用于等待截止裁决。
## [br]
## @api private
var _inherited_ticks_usec: int = -1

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
var _writes_stopped_usec: int = -1

## 编排结束后仍需确认已停止写入的子执行。
## [br]
## @api private
var _writers: Array[GFActionExecution] = []

## 已释放子执行中最晚的物理停写时刻。
## [br]
## @api private
var _retired_writer_stop_usec: int = -1

## 已释放子执行中最晚的串行交接时刻，包含显式移交。
## [br]
## @api private
var _retired_owned_stop_usec: int = -1

## 本分支由显式所有者接管的时刻。物理停写检查仍包含已移交的写入者。
## [br]
## @api private
var _transferred_usec: int = -1

## 竞速赢家已经选定后，串行步骤使用的停写交接。
## [br]
## @api private
var _race_handoff: _RaceHandoff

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

## 保管本执行的主循环。关闭主循环时一并释放其仍持有的句柄。
## [br]
## @api private
var _cleanup_host: Object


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
	_begin_notification()
	var settled: bool = super.succeed(result, metadata)
	return _finish_notification(settled)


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
	_begin_notification()
	var settled: bool = super.fail(
		error if not error.is_empty() else "action_failed",
		metadata
	)
	return _finish_notification(settled)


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
	_begin_notification()
	var settled: bool = super.cancel(
		reason,
		metadata,
		result
	)
	return _finish_notification(settled)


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


## 查询本次执行是否因前置条件或无可执行分支而跳过。执行中取消和超时有各自的结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 本次执行或透明转发的结果未参与编排时为 true。
func was_inapplicable() -> bool:
	return _inapplicable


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


## 请求生产者停止本次执行。即使请求方已释放句柄，框架也会保管本次执行，直到它和已登记的子执行都已停写。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param reason: 请求停止的原因，空值使用 cancelled。
## [br]
## @param _request_metadata: 请求方提供的上下文。动作的终态数据由实际生产者提交。
## [br]
## @schema _request_metadata: Dictionary，调用方定义的取消请求上下文。
func request_cancel(reason: StringName = &"cancelled", _request_metadata: Dictionary = {}) -> void:
	if not Thread.is_main_thread() or _cancel_requested:
		return
	if not is_pending():
		if not has_stopped_writing():
			_hold_active_writers()
		return
	_cancel_requested = true
	_hold_active_writers()
	_control(
		&"cancel",
		reason if reason != &"" else &"cancelled"
	)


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


## 生产者确认自己已永久放弃对目标的写权限。已登记的子执行须各自确认停写或提交终态。
## [br]
## @api public
## [br]
## @since unreleased
func confirm_writes_stopped() -> void:
	if _writes_stopped_usec < 0:
		var previous: int = get_writes_stopped_ticks_usec()
		_writes_stopped_usec = previous if previous >= 0 else Time.get_ticks_usec()
	_update_cleanup_hold()


## 检查是否可以安全接管原执行写入的目标。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 本次执行已终结或已明确停写，且所有已登记子执行均已停写时返回 true。
func has_stopped_writing() -> bool:
	return get_writes_stopped_ticks_usec() >= 0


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


# --- 层内方法 ---

## 创建未参与执行的跳过结果。分类在终态通知前固定。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param reason: 前置条件或无可执行候选的原因。
## [br]
## @return 已结算的跳过结果。
static func inapplicable(reason: StringName = &"not_applicable") -> GFActionExecution:
	var execution: GFActionExecution = GFActionExecution.new()
	execution._inapplicable = true
	var _settled: bool = execution.cancel(
		reason,
		{ "action": &"not_started", "step": &"skipped" }
	)
	return execution


## 返回本次执行已经绑定的场景宿主。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @return 仍在场景树中的守卫节点，未绑定或已结算时返回 null。
func get_tree_guard() -> Node:
	if not is_pending() or not is_instance_valid(_guard):
		return null
	return _guard if _guard.is_inside_tree() else null


## 是否已请求生产者停止本次执行；等待层据此处理迟到的结果。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @return 已请求取消时返回 true。
func is_cancellation_requested() -> bool:
	return _cancel_requested


## 读取本次执行及其子写入全部交还写权限的单调时刻。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param owned_only: 计算竞速交接时允许已实际接管的分支独立继续。
## [br]
## @return 已停写或按要求完成交接时的微秒时间戳，仍有写入权时返回 -1。
func get_writes_stopped_ticks_usec(owned_only: bool = false) -> int:
	var transferred: int = _transferred_usec if owned_only else -1
	if _starting_writer:
		return transferred
	var stopped: int = _writes_stopped_usec
	if stopped < 0:
		if not is_completed():
			return transferred
		stopped = get_completed_ticks_usec()
	stopped = maxi(
		stopped,
		_retired_owned_stop_usec if owned_only else _retired_writer_stop_usec
	)
	for writer: GFActionExecution in _writers:
		var child_stopped: int = writer.get_writes_stopped_ticks_usec(owned_only)
		if child_stopped < 0:
			return transferred
		stopped = maxi(stopped, child_stopped)
	return mini(stopped, transferred) if transferred >= 0 else stopped


## 读取本次结果实际提交的时间，供外层步骤核对截止时间。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @return 自引擎启动以来的微秒数。
func get_effective_completion_ticks_usec() -> int:
	return _inherited_ticks_usec if _inherited_ticks_usec >= 0 else get_completed_ticks_usec()


## 判断实际终态是否早于目前的候选。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param other: 当前候选，为空时本次提交最早。
## [br]
## @return 当前结果应优先时为 true。
func precedes(other: GFActionExecution) -> bool:
	return other == null or _commit_order < other._commit_order


## 开始同步登记或传递执行结果，待本层退出再发布竞速裁决。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
static func begin_result_propagation() -> void:
	_notification_depth += 1


## 同步登记完毕或即将让帧。最外层按有效结果的提交次序裁决各组。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
static func end_result_propagation() -> void:
	if _notification_depth == 1:
		while not _race_decisions.is_empty():
			var earliest: Callable = Callable()
			for decide: Callable in _race_decisions:
				if earliest.is_null() or _race_decisions[decide] < _race_decisions[earliest]:
					earliest = decide
			var _removed: bool = _race_decisions.erase(earliest)
			if earliest.is_valid():
				earliest.call()
	_notification_depth -= 1


## 等待本栈内已提交的结果完成传播，再裁决竞速。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param decide: 组合复核并发布赢家的方法。
func arbitrate_race(decide: Callable) -> void:
	if _notification_depth == 0:
		decide.call()
		return
	if not _race_decisions.has(decide) or _commit_order < _race_decisions[decide]:
		_race_decisions[decide] = _commit_order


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
	if _race_handoff != null and _race_handoff._start_returned_usec < 0:
		if writer != null and writer.get_writes_stopped_ticks_usec(true) < 0:
			_race_handoff._writers.append(writer)
		_race_handoff._start_returned_usec = Time.get_ticks_usec()
	_starting_writer = false
	if has_stopped_writing():
		_writes_stopped_usec = Time.get_ticks_usec()
	_update_cleanup_hold()


## 将另一个已结算执行的结果交给本次编排，保留失败与取消原因。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param source: 实际生产结果的执行句柄。
## [br]
## @param metadata: 非空时替换源元数据，用于同时报告超时和兜底结论。
## [br]
## @param inherit_order: 透明转发或采用竞速赢家时沿用源提交次序。
## [br]
## @param forward_applicability: 转发源的未执行分类。已启动的主动作进入兜底时传 false。
## [br]
## @schema metadata: Dictionary，步骤恢复详情或空字典。
func settle_from(
	source: GFActionExecution,
	metadata: Dictionary = {},
	inherit_order: bool = false,
	forward_applicability: bool = true
) -> void:
	if (
		not Thread.is_main_thread()
		or not is_pending()
		or not source.is_completed()
	):
		return
	if _race_handoff == null:
		_race_handoff = source._race_handoff
	_inapplicable = forward_applicability and source.was_inapplicable()
	if inherit_order:
		_commit_order = source._commit_order
		_inherited_ticks_usec = source.get_effective_completion_ticks_usec()
	var details: Dictionary = source.get_metadata() if metadata.is_empty() else metadata
	if source.is_successful():
		var _done: bool = succeed(
			source.get_result(),
			details
		)
	elif source.is_cancelled():
		var _cancelled: bool = cancel(
			source.get_cancel_reason(),
			details,
			source.get_result()
		)
	elif source.is_failed():
		var _failed: bool = fail(
			source.get_error(),
			details
		)


## 在并行组自然结算时捕获串行后继需要等待的写入。竞速保留落败分支，等待全部的组合汇集子竞速的交接。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param outcome: 即将发布的组结果。
## [br]
## @param racing: 是否需要取消或移交落败分支。
## [br]
## @param inherit_order: 是否以获选分支的真实提交时间裁决主动作时限。
func lock_parallel_handoff(
	outcome: GFActionExecution,
	racing: bool,
	inherit_order: bool
) -> void:
	var handoff: _RaceHandoff = null
	var locked: int = Time.get_ticks_usec()
	if racing and _starting_writer:
		handoff = _RaceHandoff.new()
		handoff._start_returned_usec = -1
	for writer: GFActionExecution in _writers:
		if writer.get_writes_stopped_ticks_usec(true) >= 0:
			continue
		if (
			racing
			and (
				writer != outcome
				or not outcome.is_successful()
			)
		):
			if handoff == null:
				handoff = _RaceHandoff.new()
			handoff._writers.append(writer)
		elif not racing and writer._race_handoff != null:
			if handoff == null:
				handoff = _RaceHandoff.new()
			handoff._nested.append(writer._race_handoff)
	if outcome._race_handoff != null:
		if handoff == null:
			handoff = _RaceHandoff.new()
		if not handoff._nested.has(outcome._race_handoff):
			handoff._nested.append(outcome._race_handoff)
	if handoff != null:
		handoff._locked_usec = locked
		handoff._winner_ticks_usec = outcome.get_effective_completion_ticks_usec() if inherit_order else locked
		_race_handoff = handoff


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
		_release_stopped_writers()
		_writers.append(writer)


# --- 私有/辅助方法 ---

## 与完成源的主线程首次提交条件一致，在专属信号运行前标记次序。
## [br]
## @api private
func _begin_notification() -> void:
	if not Thread.is_main_thread() or not is_pending():
		return
	if _commit_order == 0:
		_next_commit_order += 1
		_commit_order = _next_commit_order
	begin_result_propagation()


## 公开信号全部返回后处理竞速。先裁决更早的候选，嵌套组合可以继续加入本轮。
## [br]
## @api private
func _finish_notification(settled: bool) -> bool:
	if not settled:
		return false
	_disconnect_guard()
	_controller = null
	_hold_active_writers()
	end_result_propagation()
	return true


## 活跃写入需要独立于队列、所有者和等待协程的强引用。
## [br]
## @api private
func _hold_active_writers() -> void:
	_release_stopped_writers()
	if _cleanup_host == null and not has_stopped_writing():
		_cleanup_host = Engine.get_main_loop()
		if _cleanup_host == null:
			_cleanup_host = Engine
		if not _cleanup_host.has_meta(_RETIREMENTS):
			_cleanup_host.set_meta(_RETIREMENTS, {})
		var executions: Dictionary = _cleanup_host.get_meta(_RETIREMENTS)
		executions[self] = true
	_update_cleanup_hold()


## 仅对尚在写入的后代订阅停写确认，最后一个确认释放本次身份。
## [br]
## @api private
func _update_cleanup_hold() -> void:
	if _cleanup_host == null and not _writers_stopped.has_connections():
		return
	if _starting_writer:
		return
	if has_stopped_writing():
		_release_stopped_writers()
		if _cleanup_host != null:
			var executions: Dictionary = _cleanup_host.get_meta(_RETIREMENTS)
			var _removed: bool = executions.erase(self)
			if executions.is_empty():
				_cleanup_host.remove_meta(_RETIREMENTS)
			_cleanup_host = null
		_writers_stopped.emit()
		return
	if not is_completed() and _writes_stopped_usec < 0:
		return
	for writer: GFActionExecution in _writers:
		if not writer.has_stopped_writing() and not writer._writers_stopped.is_connected(_update_cleanup_hold):
			var _connected: Error = writer._writers_stopped.connect(
				_update_cleanup_hold,
				CONNECT_ONE_SHOT as Object.ConnectFlags
			) as Error
			writer._update_cleanup_hold()


## 保存两种交接时刻后释放已停写的尾项。并行组仍有活跃分支时避免反复遍历全组。
## [br]
## @api private
func _release_stopped_writers() -> void:
	while not _writers.is_empty():
		var writer: GFActionExecution = _writers[-1]
		var stopped: int = writer.get_writes_stopped_ticks_usec()
		if stopped < 0:
			return
		_retired_writer_stop_usec = maxi(_retired_writer_stop_usec, stopped)
		_retired_owned_stop_usec = maxi(
			_retired_owned_stop_usec,
			writer.get_writes_stopped_ticks_usec(true)
		)
		_writers.pop_back()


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
			operation != &"cancel"
			and (
				_cancel_requested
				or _active_control != &""
			)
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


# --- 内部类 ---

## 一次竞速的串行交接。赢家对外提交后，仍可独立核查最后一个落败写入者。
## [br]
## @api private
class _RaceHandoff extends RefCounted:


	# --- 私有变量 ---

	## 向落败分支发出控制请求之前锁定赢家的时刻。
	## [br]
	## @api private
	var _locked_usec: int

	## 启动中取消时登记本次启动返回的时刻，负值表示尚未收到分支句柄。
	## [br]
	## @api private
	var _start_returned_usec: int = 0

	## 赢家原始提交时刻，用于主动作时限。
	## [br]
	## @api private
	var _winner_ticks_usec: int

	## 在组结算时仍须交还写入权的分支。
	## [br]
	## @api private
	var _writers: Array[GFActionExecution] = []

	## 并行结果可能包含多个仍待交接的子竞速。
	## [br]
	## @api private
	var _nested: Array[_RaceHandoff] = []

	## 所有未移交分支都停写后缓存最后一次确认时间。
	## [br]
	## @api private
	var _stopped_usec: int = -1


	# --- 私有/辅助方法 ---

	## 查询实际停写或接管时刻，仍有任一分支可写时返回 -1。
	## [br]
	## @api private
	func _stopped_ticks_usec() -> int:
		if _stopped_usec >= 0:
			return _stopped_usec
		if _start_returned_usec < 0:
			return -1
		var stopped: int = maxi(_locked_usec, _start_returned_usec)
		for handoff: _RaceHandoff in _nested:
			var nested_stop: int = handoff._stopped_ticks_usec()
			if nested_stop < 0:
				return -1
			stopped = maxi(stopped, nested_stop)
		for writer: GFActionExecution in _writers:
			var ack: int = writer.get_writes_stopped_ticks_usec(true)
			if ack < 0:
				return -1
			stopped = maxi(stopped, ack)
		_stopped_usec = stopped
		_writers.clear()
		_nested.clear()
		return stopped
