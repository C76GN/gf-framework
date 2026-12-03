## GFVisualActionGroup: 动作组复合节点 (Composite Pattern)
## 
## 继承自 GFVisualAction。允许将一组子动作打包，按并行（全部一起发出并按策略等待）
## 或顺序（逐个执行并等待各自完成）两种模式执行。
## 子动作可以继承 GFVisualAction，也可以直接实现动作协议方法。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 3.17.0
class_name GFVisualActionGroup
extends GFVisualAction


# --- 枚举 ---

## 并行动作组何时视为完成。
## [br]
## @api public
## [br]
## @since 3.24.0
enum ParallelCompletionPolicy {
	## 等待所有需要等待的子动作完成。
	WAIT_FOR_ALL,
	## 任一子动作完成后就结束动作组。
	FIRST_COMPLETED,
	## 任一分支成功即结束，全部结束仍无成功才失败。
	FIRST_SUCCESS,
}


## 竞速没有可执行分支时的结果，适用于 FIRST_COMPLETED 和 FIRST_SUCCESS。
## [br]
## @api public
## [br]
## @since unreleased
enum NoEligibleBranchPolicy {
	## 以未参与执行的跳过结算，普通队列继续。
	SKIP,
	## 报告 no_eligible_branch 失败，交给外层编排处理。
	FAIL,
}


# --- 常量 ---

## 为每次组合执行创建独立的控制状态。
## [br]
## @api private
const _COMPOSITION = preload("res://addons/gf/extensions/action_queue/core/gf_action_composition.gd")


# --- 公共变量 ---

## 包含的子动作列表。execute() 会冻结当前列表供本轮使用，运行期修改只影响下一轮；
## 并行计划不接受重复的同一动作实例。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @schema actions: Array，元素为 GFVisualAction 或实现 execute() 协议的动作对象。
var actions: Array[Object] = []

## 是否并行执行。为 true 时，并行触发所有子动作并按 parallel_completion_policy 完成；
## 为 false 时，按数组顺序依次执行并等待各自完成。
## [br]
## @api public
var is_parallel: bool = true

## 并行动作组完成策略。
## [br]
## @api public
## [br]
## @since 3.24.0
var parallel_completion_policy: ParallelCompletionPolicy = ParallelCompletionPolicy.WAIT_FOR_ALL

## 竞速输入为空或所有候选都不适用时的处理方式。本轮启动时捕获该设置。
## [br]
## @api public
## [br]
## @since unreleased
var no_eligible_branch_policy: NoEligibleBranchPolicy = NoEligibleBranchPolicy.SKIP

## 显式接管竞速剩余分支的所有者。串行后继可与已接管的分支独立运行；其余落败分支收到取消请求并须交还写入权。
## [br]
## @api public
## [br]
## @since unreleased
var remaining_owner: GFActionExecutionOwner


# --- Godot 生命周期方法 ---

func _init(
	actions_list: Array = [],
	parallel: bool = true,
	completion_policy: ParallelCompletionPolicy = ParallelCompletionPolicy.WAIT_FOR_ALL
) -> void:
	actions.clear()
	for action: Variant in actions_list:
		if action is Object:
			actions.append(action)
		else:
			actions.append(null)
	is_parallel = parallel
	parallel_completion_policy = completion_policy


# --- 公共方法 ---

## 添加一个子动作。缺失的动作保留为无效分支，本轮执行时报告 invalid_action。
## [br]
## @api public
## [br]
## @since 1.3.0
## [br]
## @param action: 动作对象。
func add(action: Object) -> void:
	actions.append(action if is_instance_valid(action) else null)


## 启动本轮组合并返回其独立执行句柄。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 可查询的组合执行结果。
func execute() -> GFActionExecution:
	var run: _COMPOSITION = _COMPOSITION.new()
	var execution: GFActionExecution = _begin_execution(run)
	if execution.is_pending():
		run.begin_group(
			execution,
			self,
			_get_architecture_or_null()
		)
	return execution


## 请求取消当前组合。
## [br]
## @api public
## [br]
## @since unreleased
func cancel() -> void:
	var execution: GFActionExecution = _current_execution()
	if execution != null:
		execution.request_cancel()


## 暂停当前组合。
## [br]
## @api public
## [br]
## @since unreleased
func pause() -> void:
	var execution: GFActionExecution = _current_execution()
	if execution != null:
		execution.request_pause()


## 恢复当前组合。
## [br]
## @api public
## [br]
## @since unreleased
func resume() -> void:
	var execution: GFActionExecution = _current_execution()
	if execution != null:
		execution.request_resume()


## 请求落实有限终点当前组合。
## [br]
## @api public
## [br]
## @since unreleased
func finish() -> void:
	var execution: GFActionExecution = _current_execution()
	if execution != null:
		execution.request_finish()
