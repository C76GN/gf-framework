## GFVisualAction: 视觉表现动作的抽象基类。
##
## 继承自 RefCounted，代表一个具体的、可 await 的表现动作单元，
## 如移动动画、卡牌翻面、粒子爆炸等。
## 通过将每个视觉动作封装为独立对象，GFActionQueueSystem 可以严格按序
## 或并行地消费它们，从而彻底隔离底层逻辑时序与 UI 表现时序。
##
## 子类的 execute() 为每次执行返回独立的 GFActionExecution。
## 立即完成的动作报告成功；异步动作在真正到达终点时结算。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since 3.17.0
class_name GFVisualAction
extends RefCounted


# --- 常量 ---

## 统一处理表现持续时长的有效数值。
## [br]
## @api private
const _ACTION_TIME_POLICY = preload("res://addons/gf/extensions/action_queue/core/gf_action_time_policy.gd")


# --- 私有变量 ---

## 最近一次执行的架构作用域。
## [br]
## @api private
var _architecture_ref: WeakRef = null

## 只允许正在运行的句柄控制此动作。
## [br]
## @api private
var _execution_ref: WeakRef = null

## 生产者确认取消时记录的原因。
## [br]
## @api private
var _requested_cancel_reason: StringName = &"cancelled"


# --- 公共方法 ---

## 启动一次执行，动作作者负责在终点确认成功、失败或取消。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 只属于本次执行的句柄。执行可在返回前完成。
func execute() -> GFActionExecution:
	return GFActionExecution.failure("unimplemented_action")


## 判断动作在入队消费时是否仍然有效。
## 子类可根据目标节点、战斗目标或运行时状态决定是否跳过。
## [br]
## @api public
## [br]
## @return 有效返回 true。
func is_valid() -> bool:
	return true


## 判断动作是否可以执行。默认委托 is_valid()，便于子类覆盖更明确的语义。
## [br]
## @api public
## [br]
## @return 可以执行返回 true。
func can_execute() -> bool:
	return is_valid()


## 注入当前动作执行所在的架构实例。
## [br]
## @api framework_internal
## [br]
## @param architecture: 当前架构。
func inject_dependencies(architecture: GFArchitecture) -> void:
	_architecture_ref = weakref(architecture) if architecture != null else null


## 请求取消动作。基础实现不做处理；持有 Tween、Timer、信号连接或外部任务的自定义动作应重写。
## [br]
## @api public
func cancel() -> void:
	pass


## 请求暂停动作。基础实现不做处理；可暂停动作应重写。
## [br]
## @api public
func pause() -> void:
	pass


## 请求恢复动作。基础实现不做处理；可暂停动作应重写。
## [br]
## @api public
func resume() -> void:
	pass


## 请求立即完成动作。基础实现由动作作者定义终点；需要区分取消和完成的动作应重写。
## [br]
## @api public
## [br]
## @since unreleased
func finish() -> void:
	pass


## 返回实际承载本次动效的节点。
## 原生 Tween 在该节点离树时停止写入并确认取消。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 等待保护节点；没有时返回 null。
func get_wait_guard_node() -> Node:
	return null


## 将控制请求限制在指定的这次执行。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param execution: 要控制的执行。
## [br]
## @param operation: cancel、pause、resume 或 finish。
## [br]
## @param reason: 取消原因。
func control_action_execution(
	execution: GFActionExecution,
	operation: StringName,
	reason: StringName
) -> void:
	if _current_execution() != execution:
		return
	match operation:
		&"cancel":
			_requested_cancel_reason = reason
			cancel()
		&"pause":
			pause()
		&"resume":
			resume()
		&"finish":
			finish()


# --- 可重写钩子 / 虚方法 ---

## 建立本次执行的身份。复用同一动作时先请求上一次执行停止。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param controller: 为本轮管理组合子执行的控制器，省略时由动作本身控制。
## [br]
## @return 可启动的句柄，或上次执行仍持有目标时的失败结果。
func _begin_execution(controller: Object = null) -> GFActionExecution:
	var previous: GFActionExecution = _current_execution()
	if previous != null:
		if previous.is_pending():
			previous.request_cancel(&"replaced")
		if _current_execution() != previous or not previous.has_stopped_writing():
			return GFActionExecution.failure("previous_execution_active")
	var execution: GFActionExecution = GFActionExecution.new(controller if controller != null else self)
	_execution_ref = weakref(execution)
	_requested_cancel_reason = &"cancelled"
	return execution


## 读取此定义当前所控制的执行。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @return 当前执行，尚未启动或句柄已释放时返回 null。
func _current_execution() -> GFActionExecution:
	if _execution_ref != null:
		var value: Variant = _execution_ref.get_ref()
		if value is GFActionExecution:
			return value
	return null


## 在生产者已落实终点时结算本次执行。
## [br]
## @api protected
## [br]
## @since unreleased
func _confirm_success() -> void:
	var execution: GFActionExecution = _current_execution()
	if execution != null:
		var _settled: bool = execution.succeed()


## 在生产者已经停止写入后确认本次取消。
## [br]
## @api protected
## [br]
## @since unreleased
func _confirm_cancelled() -> void:
	var execution: GFActionExecution = _current_execution()
	if execution != null:
		var _settled: bool = execution.cancel(_requested_cancel_reason)


# --- 私有/辅助方法 ---

## 从当前架构读取 GFTimeUtility；架构或工具缺失时返回 null。
## [br]
## @api private
func _get_time_utility() -> GFTimeUtility:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return null
	return _get_time_utility_value(architecture.get_utility(GFTimeUtility))


## 优先解析注入的架构弱引用，失效时回退到自动加载器的当前架构。
## [br]
## @api private
func _get_architecture_or_null() -> GFArchitecture:
	if _architecture_ref != null:
		var architecture: GFArchitecture = _get_architecture_value(_architecture_ref.get_ref())
		if architecture != null:
			return architecture
	return GFAutoload.get_architecture_or_null()


## 将 Variant 收窄为 GFTimeUtility；类型不符时返回 null。
## [br]
## @api private
func _get_time_utility_value(value: Variant) -> GFTimeUtility:
	if value is GFTimeUtility:
		var utility: GFTimeUtility = value
		return utility
	return null


## 将 Variant 收窄为 GFArchitecture；类型不符时返回 null。
## [br]
## @api private
func _get_architecture_value(value: Variant) -> GFArchitecture:
	if value is GFArchitecture:
		var architecture: GFArchitecture = value
		return architecture
	return null
