## GFRepeatAction: 按工厂重复创建并执行队列动作。
##
## 每轮通过 action_factory 创建一个新的动作对象，避免复用同一个动作实例时
## 残留 Tween、Timer 或节点引用状态。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 3.17.0
class_name GFRepeatAction
extends GFVisualAction


# --- 常量 ---

## 连续即时迭代的默认单帧预算。
## [br]
## @api public
## [br]
## @since 11.0.0
const DEFAULT_MAX_IMMEDIATE_ITERATIONS_PER_FRAME: int = 256

## 为每轮重复流程创建独立的控制状态。
## [br]
## @api private
const _COMPOSITION = preload("res://addons/gf/extensions/action_queue/core/gf_action_composition.gd")


# --- 公共变量 ---

## 动作工厂。每次调用应返回一个动作对象；返回 null 会结束重复。
## [br]
## @api public
var action_factory: Callable

## 重复次数。0 表示无限重复，直到 cancel()、finish() 或工厂返回 null。
## [br]
## @api public
var repeat_count: int = 1

## 单帧最多连续执行的瞬时重复次数。小于 1 时按 1 处理。
## [br]
## @api public
var max_immediate_iterations_per_frame: int = DEFAULT_MAX_IMMEDIATE_ITERATIONS_PER_FRAME


# --- Godot 生命周期方法 ---

func _init(p_action_factory: Callable = Callable(), p_repeat_count: int = 1) -> void:
	action_factory = p_action_factory
	repeat_count = maxi(p_repeat_count, 0)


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
		run.begin_repeat(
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
