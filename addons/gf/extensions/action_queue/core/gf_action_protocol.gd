# 动作协议只接收每次执行自己的类型化结果。
extends RefCounted


# --- 常量 ---

## 创建有限、可控制的本次步骤等待。
## [br]
## @api private
const _STEP_RUN = preload("res://addons/gf/extensions/action_queue/core/gf_action_step_run.gd")


# --- 层内方法 ---

## 由编排层判断是否进入下一步；项目动作只发布自己的执行结论。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param execution: 本步启动获得的结果。
## [br]
## @return 成功、前置条件失效或已按超时策略跳过时为 true。
static func allows_advance(execution: GFActionExecution) -> bool:
	if execution.is_successful() or was_inapplicable(execution):
		return true
	if execution is _STEP_RUN._WaitResult:
		var wait_result: _STEP_RUN._WaitResult = execution
		return wait_result._skipped and wait_result.is_cancelled()
	return false


## 区分框架的前置条件跳过和生产者返回的终态。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param execution: 本步启动获得的结果。
## [br]
## @return 框架因前置条件跳过执行时为 true。
static func was_inapplicable(execution: GFActionExecution) -> bool:
	return execution is _STEP_RUN._Inapplicable


## 将剩余分支以及它的后续恢复交给同一所有者。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param execution: 竞速结束时仍在运行的分支。
## [br]
## @param owner: 接手分支的生命周期所有者。
## [br]
## @return 所有者已接手时为 true。
static func adopt_remaining(execution: GFActionExecution, owner: GFActionExecutionOwner) -> bool:
	if owner == null or not owner.adopt(execution):
		return false
	if execution is _STEP_RUN._WaitResult:
		var wait_result: _STEP_RUN._WaitResult = execution
		wait_result._active = owner.is_open
	return true


## 识别普通动作或显式编排步骤。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param action: 待启动的动作或重复动作定义。
## [br]
## @return 动作或步骤可被启动时为 true。
static func is_action_valid(action: Object) -> bool:
	return (
		is_instance_valid(action)
		and (
			action is GFActionStep
			or action.has_method("execute")
		)
	)


## 在首次项目回调前固定本次步骤的动作、所有者和恢复策略。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param definition: 原始动作或步骤。
## [br]
## @return 普通动作本身，或该步骤的本次运行配置。
static func capture_step(definition: Object) -> Object:
	if not definition is GFActionStep:
		return definition
	var step: GFActionStep = definition
	var captured: GFActionStep = GFActionStep.new(step.action)
	captured.advance_policy = step.advance_policy
	captured.owner = step.owner
	captured.timeout_seconds = step.timeout_seconds
	captured.use_real_time = step.use_real_time
	captured.timeout_policy = step.timeout_policy
	captured.fallback_action = step.fallback_action
	captured.fallback_timeout_seconds = step.fallback_timeout_seconds
	return captured


## 启动生产者，先接住句柄再处理同步重入或所有权移交。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param definition: 普通动作或含独立策略的步骤。
## [br]
## @param architecture: 本次动作注入的架构实例。
## [br]
## @param active: 返回当前代际是否还有效的回调。
## [br]
## @param injected: 是否已经为该动作注入本轮架构。
## [br]
## @return 本次执行的句柄，启动失败时含原因。
static func start(
	definition: Object,
	architecture: GFArchitecture,
	active: Callable = Callable(),
	injected: bool = false
) -> GFActionExecution:
	var step: GFActionStep = null
	var action: Object = definition
	var destination: GFActionExecutionOwner
	var can_launch: Callable = active
	if definition is GFActionStep:
		step = definition if injected else capture_step(definition) as GFActionStep
		action = step.action
		if step.advance_policy not in GFActionStep.AdvancePolicy.values() or step.timeout_policy not in GFActionStep.TimeoutPolicy.values():
			return GFActionExecution.failure("invalid_step_policy")
		if not is_finite(step.timeout_seconds) or step.timeout_seconds <= 0.0:
			return GFActionExecution.failure("invalid_timeout")
		if step.timeout_policy == GFActionStep.TimeoutPolicy.FALLBACK:
			if not is_action_valid(step.fallback_action) or step.fallback_action is GFActionStep:
				return GFActionExecution.failure("invalid_fallback")
			if not is_finite(step.fallback_timeout_seconds) or step.fallback_timeout_seconds <= 0.0:
				return GFActionExecution.failure("invalid_fallback_timeout")
		if step.advance_policy == GFActionStep.AdvancePolicy.CONTINUE_AFTER_START:
			destination = step.owner
			if destination == null:
				return GFActionExecution.failure("missing_execution_owner")
			if not destination.is_open():
				return GFActionExecution.failure("owner_closed")
			can_launch = _allows_owned_start.bind(active, destination)
	var source: GFActionExecution = _STEP_RUN.launch(
		action,
		architecture,
		can_launch,
		not injected
	)
	if not _is_active(active):
		source.retire(&"replaced")
		return source
	if destination != null and not destination.is_open():
		source.retire(&"owner_closed")
		return GFActionExecution.failure("owner_closed")
	if source.is_completed():
		return source
	if destination != null:
		if not destination.adopt(source):
			source.retire(&"owner_closed")
			return GFActionExecution.failure("owner_closed")
		return GFActionExecution.success()
	return _STEP_RUN.new().watch(
		source,
		step,
		architecture,
		active
	)


# --- 私有/辅助方法 ---

## 项目钩子返回后同时复查编排代次和本次固定的接收者。
## [br]
## @api private
static func _allows_owned_start(active: Callable, destination: GFActionExecutionOwner) -> bool:
	return _is_active(active) and destination.is_open()


## 未配置代次回调时始终有效，已失效的回调终止启动。
## [br]
## @api private
static func _is_active(active: Callable) -> bool:
	if active.is_null():
		return true
	return active.is_valid() and GFVariantData.to_bool(active.call())
