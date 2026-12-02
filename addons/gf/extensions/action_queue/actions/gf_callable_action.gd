## GFCallableAction: 将 Callable 包装为队列动作。
##
## 适合把轻量表现指令、日志、回调或项目自定义命令插入 GFActionQueueSystem。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 3.17.0
class_name GFCallableAction
extends GFVisualAction


# --- 公共变量 ---

## 要执行的回调。
## [br]
## @api public
var callback: Callable

## 传给回调的参数。
## [br]
## @api public
## [br]
## @schema args: Array，传给 callback.callv() 的参数列表。
var args: Array = []


# --- Godot 生命周期方法 ---

func _init(p_callback: Callable = Callable(), p_args: Array = []) -> void:
	callback = p_callback
	args = p_args.duplicate()


## 调用项目提供的执行工厂。工厂必须返回本次执行的句柄。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 项目返回的执行，或明确的工厂契约错误。
func execute() -> GFActionExecution:
	if not callback.is_valid():
		return GFActionExecution.failure("invalid_callback")
	var result: Variant = callback.callv(args)
	if result is GFActionExecution:
		return result
	return GFActionExecution.failure("invalid_execution_result")
