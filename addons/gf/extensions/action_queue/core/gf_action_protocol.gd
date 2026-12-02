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
		wait_result._set_scope(owner, owner.is_open)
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
## @param owner: 持有待清理执行的生命周期所有者。
## [br]
## @param active: 返回当前代际是否还有效的回调。
## [br]
## @param injected: 是否已经为该动作注入本轮架构。
## [br]
## @return 本次执行的句柄，启动失败时含原因。
static func start(
	definition: Object,
	architecture: GFArchitecture,
	owner: GFActionExecutionOwner,
	active: Callable = Callable(),
	injected: bool = false
) -> GFActionExecution:
	var step: GFActionStep = null
	var action: Object = definition
	if definition is GFActionStep:
		step = definition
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
		if step.advance_policy == GFActionStep.AdvancePolicy.CONTINUE_AFTER_START and step.owner == null:
			return GFActionExecution.failure("missing_execution_owner")
	var source: GFActionExecution = _STEP_RUN.launch(
		action,
		architecture,
		active,
		not injected
	)
	if active.is_valid() and not GFVariantData.to_bool(active.call()):
		if owner != null:
			var _adopted: bool = owner.adopt(source)
		source.request_cancel(&"replaced")
		return source
	if source.is_completed():
		return source
	if step != null and step.advance_policy == GFActionStep.AdvancePolicy.CONTINUE_AFTER_START:
		if not step.owner.adopt(source):
			source.request_cancel(&"owner_closed")
			return GFActionExecution.failure("owner_closed")
		return GFActionExecution.success()
	return _STEP_RUN.new().watch(
		source,
		step,
		owner,
		architecture,
		active
	)
