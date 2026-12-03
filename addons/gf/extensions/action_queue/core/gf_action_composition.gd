# 单次组合编排。每次执行独立保存子句柄、结论和清理状态。
extends RefCounted


# --- 常量 ---

## 启动一个具有明确运行结果的子步骤。
## [br]
## @api private
const _PROTOCOL = preload("res://addons/gf/extensions/action_queue/core/gf_action_protocol.gd")


# --- 私有变量 ---

## 本轮组合执行结果。
## [br]
## @api private
var _output_ref: WeakRef

## 冻结的组动作或延迟创建动作的重复工厂。
## [br]
## @api private
var _actions: Array[Object] = []

## 本轮是否由重复工厂生成子动作。
## [br]
## @api private
var _is_repeat: bool = false

## 本次重复的动作工厂。
## [br]
## @api private
var _factory: Callable

## 零表示持续到工厂结束或显式取消。
## [br]
## @api private
var _limit: int

## 每帧允许的连续即时动作数。
## [br]
## @api private
var _budget: int

## 是否同时启动各分支。
## [br]
## @api private
var _parallel: bool

## 并行结算规则。
## [br]
## @api private
var _policy: GFVisualActionGroup.ParallelCompletionPolicy

## 本轮竞速在所有候选均未参与时发布的结果。
## [br]
## @api private
var _no_eligible_branch_policy: GFVisualActionGroup.NoEligibleBranchPolicy

## 明确接管竞速后仍运行分支的外部作用域。
## [br]
## @api private
var _remaining_owner: GFActionExecutionOwner

## 所属架构。
## [br]
## @api private
var _architecture: GFArchitecture

## 正在运行的子执行及其监听。
## [br]
## @api private
var _active: Dictionary = {}

## 记录实际首个终态。
## [br]
## @api private
var _first: GFActionExecution

## 竞速中首个成功结果。
## [br]
## @api private
var _success: GFActionExecution

## 全部结束时应报告的失败或取消。
## [br]
## @api private
var _unsuccessful: GFActionExecution

## 全部预定分支已完成启动。
## [br]
## @api private
var _launch_complete: bool = false

## 当前同步批次仍可能返回更早提交的分支。
## [br]
## @api private
var _registering_batch: bool = false

## 组合已锁定结论。
## [br]
## @api private
var _closed: bool = false

## 是否暂停启动下一步。
## [br]
## @api private
var _paused: bool = false

## 还需落实后续有限步骤的终点。
## [br]
## @api private
var _finishing: bool = false


# --- 层内方法 ---

## 冻结组配置并调度本次执行。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param output: 本轮编排对外发布的执行结果。
## [br]
## @param group: 提供本轮并行条件和子动作的定义。
## [br]
## @param architecture: 本次动作注入的架构实例。
func begin_group(
	output: GFActionExecution,
	group: GFVisualActionGroup,
	architecture: GFArchitecture
) -> void:
	_output_ref = weakref(output)
	_architecture = architecture
	_actions.assign(group.actions)
	_limit = _actions.size()
	_parallel = group.is_parallel
	_policy = group.parallel_completion_policy
	_no_eligible_branch_policy = group.no_eligible_branch_policy
	_remaining_owner = group.remaining_owner
	_budget = 256
	if _limit == 0:
		_launch_complete = true
		_check_group()
		return
	if _parallel:
		var seen: Dictionary = {}
		for definition: Object in _actions:
			var action: Object = definition
			if definition is GFActionStep:
				var step: GFActionStep = definition
				action = step.action
			if not is_instance_valid(action):
				continue
			if seen.has(action):
				_end(GFActionExecution.failure("duplicate_parallel_action"))
				return
			seen[action] = true
	_drive.call_deferred()


## 冻结重复工厂、次数和单帧预算。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param output: 本轮编排对外发布的执行结果。
## [br]
## @param action: 待启动的动作或重复动作定义。
## [br]
## @param architecture: 本次动作注入的架构实例。
func begin_repeat(
	output: GFActionExecution,
	action: GFRepeatAction,
	architecture: GFArchitecture
) -> void:
	_output_ref = weakref(output)
	_architecture = architecture
	_is_repeat = true
	_factory = action.action_factory
	_limit = action.repeat_count
	_budget = maxi(action.max_immediate_iterations_per_frame, 1)
	if not _factory.is_valid():
		_end(GFActionExecution.failure("invalid_action_factory"))
		return
	_drive.call_deferred()


## 控制本轮已经启动的分支，并在强制完成时处理后续有限步骤。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param _execution: 收到请求的本轮执行。
## [br]
## @param operation: 请求取消、暂停、恢复或落实终点。
## [br]
## @param reason: 取消原因。
func control_action_execution(
	_execution: GFActionExecution,
	operation: StringName,
	reason: StringName
) -> void:
	if _closed:
		return
	match operation:
		&"cancel":
			var cancelled: GFActionExecution = GFActionExecution.new()
			var _confirmed: bool = cancelled.cancel(reason)
			_remaining_owner = null
			_end(cancelled)
			return
		&"pause", &"resume":
			_paused = operation == &"pause"
		&"finish":
			if _is_repeat and _limit == 0:
				_remaining_owner = null
				_end(GFActionExecution.failure("no_finite_endpoint"))
				return
			_finishing = true
			_paused = false
		_:
			return
	for child: GFActionExecution in _active.keys():
		# 上一个子动作的项目回调可能已经结束组，或把其余动作交给另一个所有者。
		if _closed:
			return
		if (
			not _registering_batch
			and not _paused
			and _race_candidate() != null
		):
			break
		if not _active.has(child):
			continue
		match operation:
			&"pause":
				child.request_pause()
			&"resume":
				child.request_resume()
			&"finish":
				child.request_finish()
	_check_group()


# --- 私有/辅助方法 ---

## 读取本轮组合句柄。
## [br]
## @api private
func _output() -> GFActionExecution:
	var value: Variant = _output_ref.get_ref()
	if value is GFActionExecution:
		return value
	return null


## 动作启动在用户代码重入后仍属于此轮时返回真。
## [br]
## @api private
func _is_active() -> bool:
	return not _closed and _output() != null


## 执行冻结计划。异步步骤由子句柄记录真实完成顺序，大量同步步骤按帧让出。
## [br]
## @api private
func _drive() -> void:
	# 协程持有本轮控制器直到最后一个逐帧等待返回。
	var _lifetime: RefCounted = self
	var loop: MainLoop = Engine.get_main_loop()
	if not loop is SceneTree:
		_end(GFActionExecution.failure("missing_scene_tree"))
		return
	var tree: SceneTree = loop
	var index: int = 0
	var immediate: int = 0
	_registering_batch = true
	GFActionExecution.begin_result_propagation()
	while (
		_is_active()
		and (
			_limit == 0
			or index < _limit
		)
	):
		if _paused or immediate >= _budget:
			_registering_batch = false
			_check_group()
			GFActionExecution.end_result_propagation()
			if not _is_active():
				return
			await tree.process_frame
			GFActionExecution.begin_result_propagation()
			_registering_batch = true
			immediate = 0
			continue
		var action: Object
		if _is_repeat:
			if not _factory.is_valid():
				_end(GFActionExecution.failure("invalid_action_factory"))
				break
			var created: Variant = _factory.call()
			if created == null:
				break
			if created is Object:
				action = created
		else:
			action = _actions[index]
		if not _is_active():
			break
		var group_result: GFActionExecution = _output()
		group_result.begin_writer_start()
		var child: GFActionExecution = _PROTOCOL.start(
			action,
			_architecture,
			_is_active,
			false,
			not _parallel
		)
		group_result.end_writer_start(child)
		if not _is_active():
			child.request_cancel(&"replaced")
			break
		index += 1
		immediate += 1
		if child.is_pending():
			_active[child] = true
			var _connected: Error = child.completed.connect(
				_on_child_completed,
				CONNECT_ONE_SHOT as Object.ConnectFlags
			) as Error
			if _finishing:
				child.request_finish()
			elif _paused:
				child.request_pause()
		else:
			_on_child_completed(child)
		if not _parallel:
			while (
				_is_active()
				and (
					child.is_pending()
					or _paused
				)
			):
				GFActionExecution.end_result_propagation()
				await tree.process_frame
				GFActionExecution.begin_result_propagation()
				immediate = 0
			if _is_repeat and child.was_inapplicable():
				break
			if not _PROTOCOL.allows_advance(child):
				_end(child)
				break
	_registering_batch = false
	_launch_complete = true
	_check_group()
	GFActionExecution.end_result_propagation()


## 仅在本规则已能得到确定结论时结束。
## [br]
## @api private
func _check_group() -> void:
	if (
		_closed
		or _registering_batch
		or _paused
	):
		return
	var candidate: GFActionExecution = _race_candidate()
	if candidate != null:
		candidate.arbitrate_race(_finish_race)
	elif _launch_complete and _active.is_empty():
		if (
			_parallel
			and _policy != GFVisualActionGroup.ParallelCompletionPolicy.WAIT_FOR_ALL
			and _first == null
		):
			if _no_eligible_branch_policy == GFVisualActionGroup.NoEligibleBranchPolicy.SKIP:
				_end(GFActionExecution.inapplicable(&"no_eligible_branch"))
			else:
				_end(GFActionExecution.failure("no_eligible_branch"))
		else:
			_end(_unsuccessful if _unsuccessful != null else GFActionExecution.success())


## 当前竞速策略接受的最早终态。
## [br]
## @api private
func _race_candidate() -> GFActionExecution:
	if _parallel:
		match _policy:
			GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED:
				return _first
			GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS:
				return _success
	return null


## 通知传播完毕后使用最新候选，暂停和取消优先于还未发布的裁决。
## [br]
## @api private
func _finish_race() -> void:
	if not _closed and not _paused:
		_end(
			_race_candidate(),
			true
		)


## 锁定组结论和写入交接，再向其余分支移交或请求取消。
## [br]
## @api private
func _end(winner: GFActionExecution, inherit_order: bool = false) -> void:
	if _closed:
		return
	_closed = true
	var output: GFActionExecution = _output()
	if output != null and _parallel:
		output.lock_parallel_handoff(
			winner,
			_policy != GFVisualActionGroup.ParallelCompletionPolicy.WAIT_FOR_ALL,
			inherit_order
		)
	for child: GFActionExecution in _active.keys():
		if child.completed.is_connected(_on_child_completed):
			child.completed.disconnect(_on_child_completed)
		if not _PROTOCOL.adopt_remaining(child, _remaining_owner):
			child.request_cancel(&"group_finished")
	_active.clear()

	if output != null:
		output.settle_from(
			winner,
			{},
			inherit_order
		)


# --- 信号处理函数 ---

## 按子执行实际提交终态的顺序登记竞速结果。
## [br]
## @api private
func _on_child_completed(completion: GFAsyncCompletion) -> void:
	if _closed or not completion is GFActionExecution:
		return
	var child: GFActionExecution = completion
	var _removed: bool = _active.erase(child)
	if child.was_inapplicable():
		_check_group()
		return
	if child.precedes(_first):
		_first = child
	if child.is_successful():
		if child.precedes(_success):
			_success = child
	elif (
		child.precedes(_unsuccessful)
		and (
			not _PROTOCOL.allows_advance(child)
			or _policy == GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS
		)
	):
		_unsuccessful = child
	_check_group()
