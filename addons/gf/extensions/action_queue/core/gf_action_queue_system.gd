## GFActionQueueSystem: 逻辑与表现解耦的动作队列系统。
## 按步骤推进动作并发布本次执行结论。默认等待完成，超时按步骤配置处理。
## 动作可继承 GFVisualAction，或直接实现返回 GFActionExecution 的 execute()，并按需提供 can_execute()。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFActionQueueSystem
extends GFSystem


# --- 信号 ---

## 当队列从有内容变为全部执行完毕时发出。
## [br]
## @api public
signal queue_drained

## 步骤的编排结论已确定。句柄包含失败、取消或超时恢复的结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param action: 本步骤的动作或步骤定义。定义对象在结算前已释放时为 null。
## [br]
## @param execution: 本次步骤的结果。
signal step_settled(action: Object, execution: GFActionExecution)

## 唤醒等待中的队列协程，使其重新检查暂停状态。
## [br]
## @api private
signal _pause_state_changed


# --- 枚举 ---

## 手动跳过当前动作时，选择队尾何时可以启动。
## [br]
## @api public
## [br]
## @since unreleased
enum SkipPolicy {
	## 请求取消，等待本次执行及其登记的写入者停写后推进。
	WAIT_FOR_WRITES_STOPPED,
	## 请求取消后立即推进。项目负责协调仍与队尾并存的写入者。
	ADVANCE_IMMEDIATELY,
}


# --- 常量 ---

## 提供动作协议检查、依赖注入和生命周期控制操作。
## [br]
## @api private
const _ACTION_PROTOCOL = preload("res://addons/gf/extensions/action_queue/core/gf_action_protocol.gd")

## 手动交接使用与普通步骤相同的恢复预算和时钟。
## [br]
## @api private
const _STEP_RUN = preload("res://addons/gf/extensions/action_queue/core/gf_action_step_run.gd")

## 启动不阻塞当前调用栈的队列处理协程。
## [br]
## @api private
const _GF_ASYNC_CALL_SCRIPT = preload("res://addons/gf/kernel/core/gf_async_call.gd")

## 限制诊断快照展开命名队列的最大递归深度。
## [br]
## @api private
const _DEBUG_SNAPSHOT_MAX_DEPTH: int = 8


# --- 公共变量 ---

## 是否正在处理队列。
## [br]
## @api public
var is_processing: bool = false

## 单个处理切片最多消费的即时动作数；达到上限后让出到下一 process frame。
## [br]
## @api public
## [br]
## @since 8.0.0
var max_immediate_actions_per_slice: int:
	get:
		return _max_immediate_actions_per_slice
	set(value):
		_max_immediate_actions_per_slice = maxi(value, 1)

## 调试快照最多展开的直接命名队列数量。
## [br]
## @api public
## [br]
## @since 8.0.0
var max_debug_named_queue_entries: int:
	get:
		return _max_debug_named_queue_entries
	set(value):
		_max_debug_named_queue_entries = maxi(value, 0)


# --- 私有变量 ---

# 内部动作队列。
## 按待执行顺序存放主队列中的动作对象。
## [br]
## @api private
var _queue: Array[Object] = []

# 当前队头索引，避免消费队列时频繁 pop_front() 触发数组搬移。
## 指向下一个待处理动作，并与数组切片配合延后压缩。
## [br]
## @api private
var _queue_head_index: int = 0

# 当前处理轮次使等待旧执行的消费协程在队列替换后退出。
## 使暂停、清空或结束操作前启动的消费协程失效。
## [br]
## @api private
var _processing_serial: int = 0

# 当前正在执行或等待的动作。
## 保存当前由主队列交给动作协议执行的动作。
## [br]
## @api private
var _current_action: Object = null

## 正在等待的这一次执行。启动回调返回前可以为空。
## [br]
## @api private
var _current_execution: GFActionExecution

## 本次执行已捕获的步骤配置；普通动作使用协议默认值。
## [br]
## @api private
var _current_step: GFActionStep

## 启动回调内跳过时，按原处理轮次把随后返回的句柄交还给相应的跳过结果。
## [br]
## @api private
var _skipped_starts: Dictionary[int, GFActionExecution] = {}

## 当前动作发布后、启动返回前收到的完成请求。
## [br]
## @api private
var _finish_on_start: bool = false

## 最近一次步骤的可查询结果。
## [br]
## @api private
var _last_result: GFActionExecution

# 外部动作控制 hook 正在执行；阻止 hook 同步反调队列后重复控制同一动作。
## 标记 pause、resume、finish 或 cancel 回调执行期间的重入保护状态。
## [br]
## @api private
var _current_action_control_in_progress: bool = false

# 控制 hook 期间收到的生命周期取消请求；按动作身份去重并保持请求顺序。
## 暂存控制回调期间重入产生的取消请求，待回调返回后依序处理。
## [br]
## @api private
var _deferred_action_cancellations: Array[GFActionExecution] = []

# 按名称分流的子队列。
## 保存由名称索引的子动作队列。
## [br]
## @api private
var _named_queues: Dictionary = {}

# 当前队列绑定节点的弱引用。
## 跟踪绑定节点是否仍存活，而不延长其生命周期。
## [br]
## @api private
var _linked_node_ref: WeakRef = null

# 当前队列绑定节点；用于主动断开 tree_exited。
## 保存可用于断开 tree_exited 连接的节点引用。
## [br]
## @api private
var _linked_node: Node = null

# 动作执行拦截器。
## 保存参与动作执行前后拦截的实例。
## [br]
## @api private
var _interceptors: Array[GFActionInterceptor] = []

# 拦截器注册序；priority 相同时维持确定顺序。
## 记录每个拦截器的注册序号以稳定排序同优先级项。
## [br]
## @api private
var _interceptor_registration_order: Dictionary = {}

## 分配给新拦截器的下一个注册序号。
## [br]
## @api private
var _next_interceptor_registration_order: int = 0

# 当前队列暂停状态。
## 指示消费协程是否应等待恢复信号。
## [br]
## @api private
var _is_paused: bool = false

# 当前队列是否已经释放。
## 阻止已释放队列继续接收或处理动作。
## [br]
## @api private
var _is_disposed: bool = false

# 单帧同步消费预算的受控存储。
## 保存每个处理切片允许立即消费的动作数。
## [br]
## @api private
var _max_immediate_actions_per_slice: int = 256

## 同一队列在当前处理帧消费的动作数，手动交接继续使用本帧的额度。
## [br]
## @api private
var _slice_actions: int = 0

## 当前切片所属的引擎处理帧。
## [br]
## @api private
var _slice_frame: int = -1

## 队尾在一次手动跳过的调用栈内循环派发，避免嵌套跳过递归启动消费协程。
## [br]
## @api private
var _dispatching_skip_tail: bool = false

## 保存诊断快照中最多展开的命名子队列数量。
## [br]
## @api private
var _max_debug_named_queue_entries: int = 64


# --- GF 生命周期方法 ---

## 初始化主队列、命名队列和拦截器状态。
## [br]
## @api public
func init() -> void:
	if (
		is_processing
		or is_instance_valid(_current_action)
		or not _queue.is_empty()
		or not _named_queues.is_empty()
	):
		clear_queue(true)
		_dispose_all_named_queues()

	_last_result = null
	_is_disposed = false
	_processing_serial += 1
	_queue.clear()
	_queue_head_index = 0
	_current_action = null
	_named_queues.clear()
	_disconnect_linked_node()
	_linked_node_ref = null
	_interceptors.clear()
	_interceptor_registration_order.clear()
	_next_interceptor_registration_order = 0
	_set_paused(false)
	is_processing = false


## 注册诊断工具快照。
## [br]
## @api public
func ready() -> void:
	_register_diagnostics_contribution()


## 释放当前队列、命名队列和诊断注册。
## [br]
## @api public
func dispose() -> void:
	if _is_disposed:
		return
	_is_disposed = true
	_unregister_diagnostics_contribution()
	clear_queue(true)

	_disconnect_linked_node()
	_linked_node_ref = null
	_dispose_all_named_queues()
	_interceptors.clear()
	_interceptor_registration_order.clear()
	_next_interceptor_registration_order = 0


# --- 公共方法 ---

## 注入当前队列所属架构，并同步给已注册拦截器。
## [br]
## @api framework_internal
## [br]
## @param architecture: 当前架构。
func inject_dependencies(architecture: GFArchitecture) -> void:
	super.inject_dependencies(architecture)
	for interceptor: GFActionInterceptor in _interceptors:
		_inject_interceptor_dependencies(interceptor)


## 将一个动作加入顺序队列。
## [br]
## @api public
## [br]
## @param action: 要处理的动作对象。
func enqueue(action: Object) -> void:
	if _is_disposed:
		return
	if not is_instance_valid(action):
		return

	_queue.push_back(action)
	_try_start_processing()


## 将一批动作加入队列并并行执行。
## [br]
## @api public
## [br]
## @param actions: 要处理的动作对象列表。
## [br]
## @schema actions: Array，元素为 GFVisualAction 或实现 execute() 协议的动作对象。
func enqueue_parallel(actions: Array) -> void:
	if _is_disposed:
		return
	if actions.is_empty():
		return

	var group: GFVisualActionGroup = GFVisualActionGroup.new(actions, true)
	_queue.push_back(group)
	_try_start_processing()


## 将一个动作插入队列头部。
## [br]
## @api public
## [br]
## @param action: 要处理的动作对象。
func push_front(action: Object) -> void:
	if _is_disposed:
		return
	if not is_instance_valid(action):
		return

	_push_front_action(action)
	_try_start_processing()


## 将一批并行动作插入队列头部。
## [br]
## @api public
## [br]
## @param actions: 要处理的动作对象列表。
## [br]
## @schema actions: Array，元素为 GFVisualAction 或实现 execute() 协议的动作对象。
func push_front_parallel(actions: Array) -> void:
	if _is_disposed:
		return
	if actions.is_empty():
		return

	var group: GFVisualActionGroup = GFVisualActionGroup.new(actions, true)
	_push_front_action(group)
	_try_start_processing()


## 清空队列中尚未执行的动作。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param stop_current: 为 true 时同时取消当前步骤和本轮队列消费。
func clear_queue(stop_current: bool = false) -> void:
	var was_processing: bool = is_processing
	_queue.clear()
	_queue_head_index = 0
	if stop_current:
		_processing_serial += 1
		var clearing_serial: int = _processing_serial
		_set_paused(false)
		if clearing_serial != _processing_serial:
			return
		_cancel_current_action()
		if clearing_serial != _processing_serial:
			return
		is_processing = false
		if (
			was_processing
			and not _has_queued_actions()
			and not _is_disposed
		):
			queue_drained.emit()
		_try_start_processing()
	_publish_diagnostics_contribution()


## 获取或创建一个命名动作队列。
## [br]
## @api public
## [br]
## @param queue_name: 动作队列名称。
## [br]
## @return 命名队列；queue_name 为空时返回 null。
func get_named_queue(queue_name: StringName) -> GFActionQueueSystem:
	if _is_disposed:
		return null
	if queue_name == &"":
		push_error("[GFActionQueueSystem][action_queue_system.empty_queue_name] get_named_queue failed: queue_name is empty.")
		return null
	if _named_queues.has(queue_name):
		return _get_named_queue_value(queue_name)

	var queue: GFActionQueueSystem = GFActionQueueSystem.new()
	var architecture: GFArchitecture = _get_architecture_or_null()
	queue.init()
	queue.max_immediate_actions_per_slice = max_immediate_actions_per_slice
	queue.max_debug_named_queue_entries = max_debug_named_queue_entries
	if architecture != null:
		queue.inject_dependencies(architecture)
	_named_queues[queue_name] = queue
	_publish_diagnostics_contribution()
	return queue


## 创建或获取一个绑定到节点生命周期的命名队列。
## [br]
## @api public
## [br]
## @param queue_name: 动作队列名称。
## [br]
## @param linked_node: 与队列生命周期绑定的节点。
## [br]
## @return 绑定后的命名队列；queue_name 为空时返回 null。
func get_linked_queue(queue_name: StringName, linked_node: Node) -> GFActionQueueSystem:
	var queue: GFActionQueueSystem = get_named_queue(queue_name)
	if queue == null:
		return null
	queue.bind_to_node(linked_node)
	return queue


## 将当前队列绑定到节点生命周期；节点失效后队列会停止并清空。
## [br]
## @api public
## [br]
## @param linked_node: 与队列生命周期绑定的节点。
func bind_to_node(linked_node: Node) -> void:
	_disconnect_linked_node()
	_linked_node_ref = weakref(linked_node) if linked_node != null else null
	_linked_node = linked_node
	if linked_node != null:
		var _tree_exited_connected: Error = linked_node.tree_exited.connect(
			_on_linked_node_tree_exited,
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error


## 添加动作执行拦截器。
## [br]
## @api public
## [br]
## @param interceptor: 拦截器实例。
## [br]
## @return 添加成功返回 true。
func add_interceptor(interceptor: GFActionInterceptor) -> bool:
	if interceptor == null:
		return false
	if _interceptors.has(interceptor):
		return false

	_interceptor_registration_order[interceptor] = _next_interceptor_registration_order
	_next_interceptor_registration_order += 1
	_interceptors.append(interceptor)
	_inject_interceptor_dependencies(interceptor)
	_sort_interceptors()
	_publish_diagnostics_contribution()
	return true


## 移除动作执行拦截器。
## [br]
## @api public
## [br]
## @param interceptor: 拦截器实例。
## [br]
## @return 移除成功返回 true。
func remove_interceptor(interceptor: GFActionInterceptor) -> bool:
	if interceptor == null or not _interceptors.has(interceptor):
		return false
	_interceptors.erase(interceptor)
	var _registration_erased: bool = _interceptor_registration_order.erase(interceptor)
	_publish_diagnostics_contribution()
	return true


## 批量替换动作执行拦截器。
## [br]
## @api public
## [br]
## @param interceptors: 新拦截器列表。
func set_interceptors(interceptors: Array[GFActionInterceptor]) -> void:
	_interceptors.clear()
	_interceptor_registration_order.clear()
	_next_interceptor_registration_order = 0
	for interceptor: GFActionInterceptor in interceptors:
		if interceptor == null or _interceptors.has(interceptor):
			continue
		_interceptor_registration_order[interceptor] = _next_interceptor_registration_order
		_next_interceptor_registration_order += 1
		_interceptors.append(interceptor)
		_inject_interceptor_dependencies(interceptor)
	_sort_interceptors()
	_publish_diagnostics_contribution()


## 清空动作执行拦截器。
## [br]
## @api public
func clear_interceptors() -> void:
	_interceptors.clear()
	_interceptor_registration_order.clear()
	_next_interceptor_registration_order = 0
	_publish_diagnostics_contribution()


## 获取动作执行拦截器副本。
## [br]
## @api public
## [br]
## @return 拦截器列表副本。
func get_interceptors() -> Array[GFActionInterceptor]:
	_sort_interceptors()
	var result: Array[GFActionInterceptor] = []
	result.assign(_interceptors)
	return result


## 将动作加入指定命名队列。
## [br]
## @api public
## [br]
## @param queue_name: 动作队列名称。
## [br]
## @param action: 要处理的动作对象。
func enqueue_to(queue_name: StringName, action: Object) -> void:
	var queue: GFActionQueueSystem = get_named_queue(queue_name)
	if queue != null:
		queue.enqueue(action)


## 将一批动作加入指定命名队列并行执行。
## [br]
## @api public
## [br]
## @param queue_name: 动作队列名称。
## [br]
## @param actions: 要处理的动作对象列表。
## [br]
## @schema actions: Array，元素为 GFVisualAction 或实现 execute() 协议的动作对象。
func enqueue_parallel_to(queue_name: StringName, actions: Array) -> void:
	var queue: GFActionQueueSystem = get_named_queue(queue_name)
	if queue != null:
		queue.enqueue_parallel(actions)


## 将动作插入指定命名队列头部。
## [br]
## @api public
## [br]
## @param queue_name: 动作队列名称。
## [br]
## @param action: 要处理的动作对象。
func push_front_to(queue_name: StringName, action: Object) -> void:
	var queue: GFActionQueueSystem = get_named_queue(queue_name)
	if queue != null:
		queue.push_front(action)


## 清理指定命名队列。
## [br]
## @api public
## [br]
## @param queue_name: 动作队列名称。
## [br]
## @param stop_current: 是否停止当前正在执行的动作。
func clear_named_queue(queue_name: StringName, stop_current: bool = false) -> void:
	var queue: GFActionQueueSystem = _get_named_queue_value(queue_name)
	if queue != null:
		queue.clear_queue(stop_current)


## 停止并释放父队列持有的所有命名队列。
## [br]
## @api public
## [br]
## @since 8.0.0
func clear_all_named_queues() -> void:
	_dispose_all_named_queues()
	_publish_diagnostics_contribution()


## 请求取消当前动作。默认在该步骤的恢复预算内等待写入者停写，随后启动队尾。
## 显式立即推进时，跳过结果仍通过 has_stopped_writing() 反映原执行的实际状态。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param policy: 本次跳过的推进策略。默认等待停写，交接超时使步骤失败并清空队尾。
func skip_current_action(policy: SkipPolicy = SkipPolicy.WAIT_FOR_WRITES_STOPPED) -> void:
	if _is_disposed or _current_action_control_in_progress:
		return
	var action: Object = get_current_action()
	if action == null and _current_execution == null:
		return
	if policy not in SkipPolicy.values():
		return
	if _current_execution != null and _current_execution.is_completed():
		return
	var requested_usec: int = Time.get_ticks_usec()
	var step: GFActionStep = _current_step
	var skipped: GFActionExecution = GFActionExecution.new()
	if _current_execution == null:
		skipped.begin_writer_start()
		_skipped_starts[_processing_serial] = skipped
	else:
		skipped.track_writer(_current_execution)
	skipped.confirm_writes_stopped()
	_processing_serial += 1
	var serial: int = _processing_serial
	_cancel_current_action()
	if serial != _processing_serial:
		return
	_set_paused(false)
	if serial == _processing_serial:
		_GF_ASYNC_CALL_SCRIPT.run_detached(
			_settle_manual_skip.bind(
				action if is_instance_valid(action) else null,
				skipped,
				step,
				policy,
				requested_usec,
				serial
			)
		)


## 暂停当前动作。
## [br]
## @api public
## [br]
## @return 存在当前动作时返回 true。
func pause_current_action() -> bool:
	if _current_action_control_in_progress or not is_instance_valid(_current_action):
		return false
	var execution: GFActionExecution = _current_execution
	_set_paused(true)
	_current_action_control_in_progress = true
	if execution != null:
		execution.request_pause()
	_current_action_control_in_progress = false
	_flush_deferred_action_cancellations()
	return true


## 恢复当前动作。
## [br]
## @api public
## [br]
## @return 存在当前动作时返回 true。
func resume_current_action() -> bool:
	if _current_action_control_in_progress or not is_instance_valid(_current_action):
		return false
	var execution: GFActionExecution = _current_execution
	_current_action_control_in_progress = true
	if execution != null:
		execution.request_resume()
	_current_action_control_in_progress = false
	_set_paused(false)
	_flush_deferred_action_cancellations()
	return true


## 将当前动作标记为立即完成并继续消费后续动作。
## [br]
## @api public
func finish_current_action() -> void:
	if _current_action_control_in_progress or not is_instance_valid(_current_action):
		return
	var serial: int = _processing_serial
	var action: Object = _current_action
	if _current_execution == null:
		_finish_on_start = true
	else:
		_current_action_control_in_progress = true
		_current_execution.request_finish()
		_current_action_control_in_progress = false
	if serial == _processing_serial and action == _current_action:
		_set_paused(false)
	_flush_deferred_action_cancellations()


## 获取当前正在执行或等待的动作。
## [br]
## @api public
## [br]
## @return 当前动作；没有动作时返回 null。
func get_current_action() -> Object:
	return _current_action if is_instance_valid(_current_action) else null


## 获取最近一次步骤的编排结论。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 最后一次结算的句柄，尚无结果时返回 null。
func get_last_step_result() -> GFActionExecution:
	return _last_result


## 获取动作队列诊断快照。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @return 诊断快照字典。
## [br]
## @schema return: Dictionary，包含 is_processing、is_paused、queued_count、has_current_action、processing_serial、max_immediate_actions_per_slice、named_queue_count、named_queue_snapshot_count、named_queues_truncated、named_queues、linked_node_alive 和 interceptor_count。
func get_debug_snapshot() -> Dictionary:
	return _build_debug_snapshot(_DEBUG_SNAPSHOT_MAX_DEPTH)


## 驱动命名队列的生命周期清理。
## [br]
## @api public
## [br]
## @param _delta: 本帧时间增量（秒），默认实现不直接使用。
func tick(_delta: float) -> void:
	if _linked_node_ref != null and _linked_node_ref.get_ref() == null:
		clear_queue(true)
	for queue_name: StringName in _named_queues.keys():
		var queue: GFActionQueueSystem = _get_named_queue_value(queue_name)
		if queue == null:
			var _queue_erased: bool = _named_queues.erase(queue_name)
			continue
		queue.tick(_delta)


# --- 私有/辅助方法 ---

## 构建当前队列及其有限层级命名子队列的诊断数据。
## [br]
## @api private
func _build_debug_snapshot(remaining_depth: int) -> Dictionary:
	var named_snapshots: Dictionary = {}
	var queue_names: Array[StringName] = []
	for queue_name_value: Variant in _named_queues.keys():
		queue_names.append(GFVariantData.to_string_name(queue_name_value))
	queue_names.sort()
	var named_queues_truncated: bool = remaining_depth <= 0 and not queue_names.is_empty()
	var snapshot_count: int = mini(
		queue_names.size(),
		max_debug_named_queue_entries
	)
	if snapshot_count < queue_names.size():
		named_queues_truncated = true
	if remaining_depth > 0:
		for index: int in snapshot_count:
			var queue_name: StringName = queue_names[index]
			var queue: GFActionQueueSystem = _get_named_queue_value(queue_name)
			if queue != null:
				named_snapshots[queue_name] = queue._build_debug_snapshot(remaining_depth - 1)

	return {
		"is_processing": is_processing,
		"is_paused": _is_paused,
		"queued_count": maxi(
			_queue.size() - _queue_head_index,
			0
		),
		"has_current_action": is_instance_valid(_current_action),
		"processing_serial": _processing_serial,
		"max_immediate_actions_per_slice": max_immediate_actions_per_slice,
		"named_queue_count": _named_queues.size(),
		"named_queue_snapshot_count": named_snapshots.size(),
		"named_queues_truncated": named_queues_truncated,
		"named_queues": named_snapshots,
		"linked_node_alive": _linked_node_ref != null and _linked_node_ref.get_ref() != null,
		"interceptor_count": _interceptors.size(),
	}


## 在队列未释放时启动消费协程，并刷新诊断贡献。
## [br]
## @api private
func _try_start_processing() -> void:
	if _is_disposed:
		return
	if not is_processing:
		_GF_ASYNC_CALL_SCRIPT.run_detached(Callable(self, &"_process_queue"))
	_publish_diagnostics_contribution()


## 按队列顺序执行动作，处理拦截结果、暂停以及等待切片预算。
## [br]
## @api private
func _process_queue() -> void:
	if _is_disposed:
		return
	if not _has_queued_actions():
		return

	is_processing = true
	var current_serial: int = _processing_serial

	while (
		not _is_disposed
		and current_serial == _processing_serial
		and _has_queued_actions()
	):
		var frame: int = Engine.get_process_frames()
		if _slice_frame != frame:
			_slice_frame = frame
			_slice_actions = 0
		if _slice_actions >= max_immediate_actions_per_slice:
			var resumed: bool = await _wait_for_next_processing_slice(current_serial)
			if not resumed:
				if current_serial == _processing_serial:
					is_processing = false
				return
			_slice_frame = Engine.get_process_frames()
			_slice_actions = 0
		await _wait_until_resumed(current_serial)
		if _is_disposed or current_serial != _processing_serial:
			return

		var action: Object = _dequeue_action()
		_slice_actions += 1
		var plan: Object = _prepare_action(action)
		if _is_disposed or current_serial != _processing_serial:
			return
		var skip_step: bool = false
		for interceptor: GFActionInterceptor in _get_enabled_interceptors():
			var decision: GFActionInterceptionResult = _normalize_interception_result(interceptor._before_execute(action, self))
			if _is_disposed or current_serial != _processing_serial:
				return
			if decision.is_stop_queue():
				_stop_processing_from_interceptor(false)
				return
			if decision.is_skip():
				skip_step = true
				break
			if decision.is_replace() and decision.replacement_action != action:
				action = decision.replacement_action
				plan = _prepare_action(action)
				if _is_disposed or current_serial != _processing_serial:
					return
		if skip_step or not is_instance_valid(action):
			continue

		_finish_on_start = false
		_current_action = action
		_current_step = null
		if plan is GFActionStep:
			_current_step = plan
		_publish_diagnostics_contribution()
		var result: GFActionExecution = _ACTION_PROTOCOL.start(
			plan,
			_get_architecture_or_null(),
			_is_processing_serial_current.bind(current_serial),
			true
		)
		if _skipped_starts.has(current_serial):
			var skipped: GFActionExecution = _skipped_starts[current_serial]
			var _removed: bool = _skipped_starts.erase(current_serial)
			skipped.end_writer_start(result)
		if _is_disposed or current_serial != _processing_serial:
			result.request_cancel(&"replaced")
			return
		_current_execution = result
		if result.is_pending():
			if _finish_on_start:
				_finish_on_start = false
				finish_current_action()
			elif _is_paused:
				result.request_pause()
			var loop: MainLoop = Engine.get_main_loop()
			if loop is SceneTree:
				var tree: SceneTree = loop
				while (
					result.is_pending()
					and current_serial == _processing_serial
					and not _is_disposed
				):
					await tree.process_frame
		if _is_disposed or current_serial != _processing_serial:
			return
		await _wait_until_resumed(current_serial)
		if _is_disposed or current_serial != _processing_serial:
			return
		_current_execution = null
		_current_action = null
		_current_step = null
		_last_result = result
		step_settled.emit(
			action if is_instance_valid(action) else null,
			result
		)
		if _is_disposed or current_serial != _processing_serial:
			return
		if not _ACTION_PROTOCOL.allows_advance(result):
			_stop_processing_from_interceptor(false)
			return
		if is_instance_valid(action) and not result.was_inapplicable():
			var after_result: GFActionInterceptionResult = _apply_after_interceptors(action, result)
			if _is_disposed or current_serial != _processing_serial:
				return
			if after_result.is_stop_queue():
				_stop_processing_from_interceptor(false)
				return
		_publish_diagnostics_contribution()

	_current_action = null
	_set_paused(false)
	is_processing = false
	queue_drained.emit()
	_publish_diagnostics_contribution()


## 判断队头索引之后是否仍有待处理动作。
## [br]
## @api private
func _has_queued_actions() -> bool:
	return _queue_head_index < _queue.size()


## 取出队头动作、清空其槽位并在需要时压缩队列。
## [br]
## @api private
func _dequeue_action() -> Object:
	var action: Object = _variant_to_action(_queue[_queue_head_index])
	_queue[_queue_head_index] = null
	_queue_head_index += 1
	_compact_queue_if_needed()
	_publish_diagnostics_contribution()
	return action


## 将动作放到下一个待处理位置之前。
## [br]
## @api private
func _push_front_action(action: Object) -> void:
	if _queue_head_index > 0:
		_queue_head_index -= 1
		_queue[_queue_head_index] = action
	else:
		var _insert_result: int = _queue.insert(0, action)


## 在已消费前缀足够大时切片队列以回收无效槽位。
## [br]
## @api private
func _compact_queue_if_needed() -> void:
	if _queue_head_index < 64 or _queue_head_index * 2 < _queue.size():
		return

	_queue = _queue.slice(_queue_head_index)
	_queue_head_index = 0


## 在注入依赖前固定本次步骤配置，返回供队列启动的动作。
## [br]
## @api private
func _prepare_action(action: Object) -> Object:
	var plan: Object = action
	if action is GFActionStep:
		var definition: GFActionStep = action
		var step: GFActionStep = _ACTION_PROTOCOL.capture_step(definition)
		plan = step
		if step.advance_policy == GFActionStep.AdvancePolicy.CONTINUE_AFTER_START:
			if step.owner == null or not step.owner.is_open():
				return plan
		action = step.action
	if is_instance_valid(action) and action.has_method("inject_dependencies"):
		action.call(
			"inject_dependencies",
			_get_architecture_or_null()
		)
	return plan


## 在拦截器支持依赖注入时传入当前架构。
## [br]
## @api private
func _inject_interceptor_dependencies(interceptor: GFActionInterceptor) -> void:
	if interceptor != null and interceptor.has_method("inject_dependencies"):
		interceptor.call(
			"inject_dependencies",
			_get_architecture_or_null()
		)


## 按优先级降序排序拦截器，并以注册序稳定同优先级顺序。
## [br]
## @api private
func _sort_interceptors() -> void:
	_interceptors.sort_custom(
		func(left: GFActionInterceptor, right: GFActionInterceptor) -> bool:
			if left == null:
				return false
			if right == null:
				return true
			if left.priority != right.priority:
				return left.priority > right.priority
			return _get_interceptor_registration_order(left) < _get_interceptor_registration_order(right)
	)


## 依序运行启用的后置拦截器，并在要求停止时返回该结果。
## [br]
## @api private
func _apply_after_interceptors(action: Object, execute_result: GFActionExecution) -> GFActionInterceptionResult:
	for interceptor: GFActionInterceptor in _get_enabled_interceptors():
		var result: GFActionInterceptionResult = _normalize_interception_result(
			interceptor._after_execute(
				action,
				self,
				execute_result
			)
		)
		if result.is_stop_queue():
			return result
	return GFActionInterceptionResult.continue_action()


## 返回按执行顺序排列且当前启用的拦截器。
## [br]
## @api private
func _get_enabled_interceptors() -> Array[GFActionInterceptor]:
	_sort_interceptors()
	var result: Array[GFActionInterceptor] = []
	for interceptor: GFActionInterceptor in _interceptors:
		if interceptor != null and interceptor.enabled:
			result.append(interceptor)
	return result


## 读取拦截器的注册序号；缺失或非整数时返回零。
## [br]
## @api private
func _get_interceptor_registration_order(interceptor: GFActionInterceptor) -> int:
	var order_value: Variant = _interceptor_registration_order.get(interceptor, 0)
	return order_value if order_value is int else 0


## 将空拦截结果规范化为继续执行结果。
## [br]
## @api private
func _normalize_interception_result(result: GFActionInterceptionResult) -> GFActionInterceptionResult:
	if result == null:
		return GFActionInterceptionResult.continue_action()
	return result


## 判断消费协程持有的轮次编号是否仍为当前轮次。
## [br]
## @api private
func _is_processing_serial_current(serial: int) -> bool:
	return serial == _processing_serial


## 在轮次有效且队列暂停时等待暂停状态变化信号。
## [br]
## @api private
func _wait_until_resumed(serial: int) -> void:
	while serial == _processing_serial and _is_paused:
		await _pause_state_changed


## 等待下一个 process frame 以让出当前切片的执行预算。
## [br]
## @return 恢复后队列未释放且轮次仍有效时返回 true。
## [br]
## @api private
func _wait_for_next_processing_slice(serial: int) -> bool:
	var main_loop: Variant = Engine.get_main_loop()
	if not (main_loop is SceneTree):
		return false
	var tree: SceneTree = main_loop
	await tree.process_frame
	return not _is_disposed and serial == _processing_serial


## 更新暂停状态，并在状态变化时发布诊断数据和唤醒等待者。
## [br]
## @api private
func _set_paused(paused: bool) -> void:
	if _is_paused == paused:
		return
	_is_paused = paused
	_publish_diagnostics_contribution()
	_pause_state_changed.emit()


## 等到本次跳过允许推进后发布一次结论。清空、替换或销毁队列会撤销旧轮次的发布权。
## [br]
## @api private
func _settle_manual_skip(
	action: Object,
	skipped: GFActionExecution,
	step: GFActionStep,
	policy: SkipPolicy,
	requested_usec: int,
	serial: int
) -> void:
	var failure: StringName = &""
	if policy == SkipPolicy.WAIT_FOR_WRITES_STOPPED:
		var run: _STEP_RUN = _STEP_RUN.new()
		failure = await run.wait_for_writers(
			skipped,
			step,
			_get_architecture_or_null(),
			requested_usec,
			_is_processing_serial_current.bind(serial)
		)
	if serial != _processing_serial or _is_disposed:
		return
	if failure == &"":
		var _skipped: bool = skipped.cancel(
			&"skipped",
			{ "step": &"skipped" }
		)
	else:
		var _failed: bool = skipped.fail(
			String(failure),
			{ "action": &"skip_requested", "step": &"stopped" }
		)
	_last_result = skipped
	step_settled.emit(
		action if is_instance_valid(action) else null,
		skipped
	)
	if serial != _processing_serial:
		return
	if skipped.is_failed():
		_stop_processing_from_interceptor(false)
		return
	is_processing = false
	if not _has_queued_actions():
		queue_drained.emit()
		_publish_diagnostics_contribution()
		return
	if _dispatching_skip_tail:
		return
	_dispatching_skip_tail = true
	while (
		not _is_disposed
		and not is_processing
		and _has_queued_actions()
	):
		var dispatched_serial: int = _processing_serial
		_try_start_processing()
		if dispatched_serial == _processing_serial:
			break
	_dispatching_skip_tail = false


## 清除当前动作并通过重入安全队列请求取消。
## [br]
## @api private
func _cancel_current_action() -> void:
	var execution: GFActionExecution = _current_execution
	_current_action = null
	_current_execution = null
	_current_step = null
	_publish_diagnostics_contribution()
	_queue_deferred_action_cancellation(execution)
	_flush_deferred_action_cancellations()


## 暂存有效且尚未登记的动作取消请求。
## [br]
## @api private
func _queue_deferred_action_cancellation(action: GFActionExecution) -> void:
	if not is_instance_valid(action) or _deferred_action_cancellations.has(action):
		return
	_deferred_action_cancellations.append(action)


## 在没有动作控制回调运行时依序执行暂存的取消请求。
## [br]
## @api private
func _flush_deferred_action_cancellations() -> void:
	if _current_action_control_in_progress:
		return
	while not _deferred_action_cancellations.is_empty():
		var action: GFActionExecution = _deferred_action_cancellations[0]
		if not is_instance_valid(action):
			_deferred_action_cancellations.remove_at(0)
			continue
		_current_action_control_in_progress = true
		action.request_cancel(&"queue_cancelled")
		_current_action_control_in_progress = false
		_deferred_action_cancellations.remove_at(0)


## 释放全部命名队列、清空映射并释放各子队列的依赖作用域。
## [br]
## @api private
func _dispose_all_named_queues() -> void:
	var queues: Array = _named_queues.values()
	_named_queues.clear()
	for queue_value: Variant in queues:
		var queue: GFActionQueueSystem = _variant_to_action_queue(queue_value)
		if queue == null:
			continue
		queue.dispose()
		queue._release_dependency_scope()


## 读取并转换指定名称对应的命名队列。
## [br]
## @api private
func _get_named_queue_value(queue_name: StringName) -> GFActionQueueSystem:
	return _variant_to_action_queue(GFVariantData.get_option_value(_named_queues, queue_name))


## 将 Variant 转为动作队列；值不是目标类型时返回 null。
## [br]
## @api private
func _variant_to_action_queue(value: Variant) -> GFActionQueueSystem:
	if value is GFActionQueueSystem:
		var queue: GFActionQueueSystem = value
		return queue
	return null


## 将 Variant 转为 Object；值不是对象时返回 null。
## [br]
## @api private
func _variant_to_action(value: Variant) -> Object:
	if value is Object:
		var action: Object = value
		return action
	return null


## 获取当前架构中的诊断工具；类型不匹配时返回 null。
## [br]
## @api private
func _get_diagnostics_utility() -> GFDiagnosticsUtility:
	var utility: Object = get_utility(GFDiagnosticsUtility)
	if utility is GFDiagnosticsUtility:
		var diagnostics: GFDiagnosticsUtility = utility
		return diagnostics
	return null


## 注册动作队列监视项、加入工具预设并发布初始快照。
## [br]
## @api private
func _register_diagnostics_contribution() -> void:
	var diagnostics: GFDiagnosticsUtility = _get_diagnostics_utility()
	if diagnostics == null:
		return

	var _monitor_registered: bool = diagnostics.register_monitor(
		self,
		&"tools.action_queue",
		{ "label": "Action Queue", "group": "Tools", }
	)
	var _preset_updated: bool = diagnostics.add_monitor_to_preset(&"tools", &"tools.action_queue")
	_publish_diagnostics_contribution()


## 移除动作队列工具快照及其监视项注册。
## [br]
## @api private
func _unregister_diagnostics_contribution() -> void:
	var diagnostics: GFDiagnosticsUtility = _get_diagnostics_utility()
	if diagnostics == null:
		return

	var _snapshot_removed: bool = diagnostics.remove_tool_snapshot(self, &"action_queue")
	var _monitor_unregistered: bool = diagnostics.unregister_monitor(self, &"tools.action_queue")


## 将当前调试快照发布到诊断工具快照和监视样本。
## [br]
## @api private
func _publish_diagnostics_contribution() -> void:
	var diagnostics: GFDiagnosticsUtility = _get_diagnostics_utility()
	if diagnostics == null:
		return
	var snapshot: Dictionary = get_debug_snapshot()
	var _tool_snapshot_published: bool = diagnostics.publish_tool_snapshot(
		self,
		&"action_queue",
		snapshot
	)
	var _monitor_sample_published: bool = diagnostics.publish_monitor_sample(
		self,
		&"tools.action_queue",
		snapshot
	)


## 使当前消费轮次失效、清空待处理动作并结束处理状态。
## [br]
## @param cancel_current: 为 true 时同时请求取消当前动作。
## [br]
## @api private
func _stop_processing_from_interceptor(cancel_current: bool) -> void:
	var was_processing: bool = is_processing
	_processing_serial += 1
	_queue.clear()
	_queue_head_index = 0
	_set_paused(false)
	if cancel_current:
		_cancel_current_action()
	else:
		_current_action = null
	is_processing = false
	if was_processing:
		queue_drained.emit()


## 断开绑定节点的退出信号并清除节点引用。
## [br]
## @api private
func _disconnect_linked_node() -> void:
	if is_instance_valid(_linked_node) and _linked_node.tree_exited.is_connected(_on_linked_node_tree_exited):
		_linked_node.tree_exited.disconnect(_on_linked_node_tree_exited)
	_linked_node = null


# --- 信号处理函数 ---

## 绑定节点离开场景树时清除引用并停止、清空当前队列。
## [br]
## @api private
func _on_linked_node_tree_exited() -> void:
	_linked_node_ref = null
	_linked_node = null
	clear_queue(true)
