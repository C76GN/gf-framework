## 测试 GFActionQueueSystem 的 push_front、push_front_parallel 功能。
extends GutTest


# --- 常量 ---

const GF_ACTION_QUEUE_SYSTEM_PATH: String = "res://addons/gf/extensions/action_queue/core/gf_action_queue_system.gd"
const ACTION_QUEUE_INTERCEPTOR_FIXTURES_PATH: String = ("res://tests/gf_core/fixtures/action_queue/action_queue_interceptor_fixtures.gd")
const GF_ACTION_PROTOCOL = preload("res://addons/gf/extensions/action_queue/core/gf_action_protocol.gd")


# --- 辅助子类 ---

## 立即完成的测试动作，记录执行顺序。
class ControlledWriter extends RefCounted:
	var cancel_count: int = 0
	var controls: Array[StringName] = []
	var on_control: Callable

	func control_action_execution(
		_execution: GFActionExecution,
		operation: StringName,
		_reason: StringName
	) -> void:
		controls.append(operation)
		if operation == &"cancel":
			cancel_count += 1
		if on_control.is_valid():
			on_control.call(operation)


class NodeWriterAction extends Node:
	var execution: GFActionExecution

	func execute() -> GFActionExecution:
		return execution


class SlowAdoptingOwner extends GFActionExecutionOwner:
	var after_cancel: Callable

	func adopt(execution: GFActionExecution) -> bool:
		if not super.adopt(execution):
			return false
		execution.request_cancel()
		after_cancel.call()
		OS.delay_msec(90)
		return true


class DelayedCancellationAction extends GFVisualAction:
	var starts: int = 0
	var injections: int = 0
	var on_inject: Callable
	var cancellations: int = 0
	var execution_ref: WeakRef
	var on_check: Callable
	var on_start: Callable

	func inject_dependencies(architecture: GFArchitecture) -> void:
		super.inject_dependencies(architecture)
		injections += 1
		if on_inject.is_valid():
			on_inject.call()


	func can_execute() -> bool:
		if on_check.is_valid():
			on_check.call()
		return true


	func execute() -> GFActionExecution:
		var execution: GFActionExecution = _begin_execution()
		if execution.is_pending():
			starts += 1
			execution_ref = weakref(execution)
			if on_start.is_valid():
				on_start.call()
		return execution


	func cancel() -> void:
		cancellations += 1


	func stop_writing(confirm_only: bool = false) -> void:
		var previous: GFActionExecution = _current_execution()
		if previous == null:
			return
		if confirm_only:
			previous.confirm_writes_stopped()
		else:
			_confirm_cancelled()


class FallbackWithHook extends GFVisualAction:
	var on_inject: Callable
	var on_check: Callable
	var calls: Array[String] = []
	var result: GFActionExecution

	func inject_dependencies(architecture: GFArchitecture) -> void:
		super.inject_dependencies(architecture)
		if on_inject.is_valid():
			on_inject.call()


	func can_execute() -> bool:
		if on_check.is_valid():
			on_check.call()
		return true


	func execute() -> GFActionExecution:
		calls.append("stale")
		return result if result != null else GFActionExecution.success()


class OrderAction:
	extends GFVisualAction

	var order_list: Array
	var label: String

	func _init(p_list: Array, p_label: String) -> void:
		order_list = p_list
		label = p_label


	func execute() -> GFActionExecution:
		order_list.append(label)
		return GFActionExecution.success()


## 执行前判定为无效的测试动作。
class UnconditionalObjectAction extends RefCounted:
	var executions: int = 0

	func execute() -> GFActionExecution:
		executions += 1
		return GFActionExecution.success()


class LegacyObjectAction extends UnconditionalObjectAction:
	var checks: int = 0

	func is_valid() -> bool:
		checks += 1
		return false


class ConditionalObjectAction extends LegacyObjectAction:
	var allowed: bool = false

	func can_execute() -> bool:
		return allowed


class OldVisualCondition extends OrderAction:
	func is_valid() -> bool:
		return false


class MigratedVisualCondition extends OldVisualCondition:
	func can_execute() -> bool:
		return true


class InheritedVisualCondition extends MigratedVisualCondition:
	pass


class ScriptChangingObjectAction extends UnconditionalObjectAction:
	func inject_dependencies(_architecture: GFArchitecture) -> void:
		set_script(ConditionalObjectAction)


class InvalidOrderAction:
	extends OrderAction

	func can_execute() -> bool:
		return false


## 模拟死锁信号动作。
class DeadlockSignalAction:
	extends GFVisualAction

	var emitter: Node

	func _init(e: Node) -> void:
		emitter = e


	func execute() -> GFActionExecution:
		var execution: GFActionExecution = _begin_execution()
		var _connected: Error = emitter.tree_exited.connect(
			func() -> void:
				var _done: bool = execution.succeed(),
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error
		return execution


## 返回进行中的执行，可由启动后继续的步骤交给所有者。
class SignalOrderAction:
	extends GFVisualAction

	var order_list: Array
	var label: String
	var emitter: Node

	func _init(
		p_list: Array,
		p_label: String,
		p_emitter: Node
	) -> void:
		order_list = p_list
		label = p_label
		emitter = p_emitter


	func execute() -> GFActionExecution:
		order_list.append(label)
		var execution: GFActionExecution = _begin_execution()
		var _connected: Error = emitter.tree_exited.connect(
			func() -> void:
				var _done: bool = execution.succeed(),
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error
		return execution


## 手动结算的动作，用于测试队列取消。
class ManualSignalAction:
	extends GFVisualAction

	var order_list: Array
	var label: String
	var cancelled: bool = false

	func _init(p_list: Array, p_label: String) -> void:
		order_list = p_list
		label = p_label


	func execute() -> GFActionExecution:
		order_list.append(label)
		return _begin_execution()


	func cancel() -> void:
		cancelled = true
		_confirm_cancelled()


	func complete() -> void:
		_confirm_success()


## 可暂停、恢复、完成的测试动作。
class ControllableSignalAction:
	extends ManualSignalAction

	var paused: bool = false
	var resumed: bool = false
	var finished: bool = false

	func pause() -> void:
		paused = true


	func resume() -> void:
		resumed = true


	func finish() -> void:
		finished = true
		complete()


class EnqueueOnCancelAction extends ManualSignalAction:
	var queue_system: Object

	func cancel() -> void:
		super.cancel()
		queue_system.call(
			"enqueue",
			OrderAction.new(order_list, "NEW")
		)


## 记录队列执行前注入到动作中的架构。
class InjectedAction:
	extends GFVisualAction

	var injected_architecture: GFArchitecture = null
	var executed: bool = false

	func inject_dependencies(architecture: GFArchitecture) -> void:
		super.inject_dependencies(architecture)
		injected_architecture = architecture


	func execute() -> GFActionExecution:
		executed = true
		return GFActionExecution.success()


## 同步执行后继续追加同类动作，用于验证单帧预算。
class RecursiveEnqueueAction:
	extends GFVisualAction

	var queue: Object
	var executions: Array[int]

	func _init(p_queue: Object, p_executions: Array[int]) -> void:
		queue = p_queue
		executions = p_executions


	func execute() -> GFActionExecution:
		executions.append(executions.size())
		var next_action: RecursiveEnqueueAction = RecursiveEnqueueAction.new(queue, executions)
		var _enqueue_result: Variant = queue.call(&"enqueue", next_action)
		return GFActionExecution.success()


## 控制 hook 同步反调所属队列；只反调一次，避免旧实现直接耗尽测试进程调用栈。
class ReentrantQueueControlAction:
	extends GFVisualAction

	var queue: Object
	var event_log: Array[String]
	var event_label: String
	var cancel_count: int = 0
	var pause_count: int = 0
	var resume_count: int = 0
	var finish_count: int = 0
	var reenter_cancel: bool = false
	var clear_on_cancel: bool = false
	var reenter_pause: bool = false
	var reenter_resume: bool = false
	var reenter_finish: bool = false
	var pause_callback: Callable = Callable()
	var resume_callback: Callable = Callable()
	var finish_callback: Callable = Callable()

	func _init(
		p_queue: Object,
		p_event_log: Array[String],
		p_event_label: String
	) -> void:
		queue = p_queue
		event_log = p_event_log
		event_label = p_event_label


	func execute() -> GFActionExecution:
		return _begin_execution()


	func cancel() -> void:
		cancel_count += 1
		event_log.append("%s:cancel" % event_label)
		if reenter_cancel and cancel_count == 1:
			var _skip_result: Variant = queue.call(&"skip_current_action")
		if clear_on_cancel and cancel_count == 1:
			var _clear_result: Variant = queue.call(&"clear_queue", true)
		_confirm_cancelled()


	func pause() -> void:
		pause_count += 1
		event_log.append("%s:pause_enter" % event_label)
		if reenter_pause and pause_count == 1:
			var _pause_result: Variant = queue.call(&"pause_current_action")
		if pause_callback.is_valid():
			var _pause_callback_result: Variant = pause_callback.call()
		event_log.append("%s:pause_exit" % event_label)


	func resume() -> void:
		resume_count += 1
		event_log.append("%s:resume_enter" % event_label)
		if reenter_resume and resume_count == 1:
			var _resume_result: Variant = queue.call(&"resume_current_action")
		if resume_callback.is_valid():
			var _resume_callback_result: Variant = resume_callback.call()
		event_log.append("%s:resume_exit" % event_label)


	func finish() -> void:
		finish_count += 1
		event_log.append("%s:finish" % event_label)
		if reenter_finish and finish_count == 1:
			var _finish_result: Variant = queue.call(&"finish_current_action")
		if finish_callback.is_valid():
			var _finish_callback_result: Variant = finish_callback.call()
		_confirm_success()


## 返回整数，验证自定义动作必须交回本次执行句柄。
class InvalidWaitContractAction:
	extends RefCounted

	var execute_count: int = 0

	func execute() -> Variant:
		execute_count += 1
		return 42


# --- 私有变量 ---

class ObjectSignalEmitter extends Object:
	signal completed

	func get_completed_signal() -> Signal:
		return completed


class NonNodeDeadlockSignalAction:
	extends GFVisualAction

	var emitter: ObjectSignalEmitter

	func _init(e: ObjectSignalEmitter) -> void:
		emitter = e


	func execute() -> GFActionExecution:
		var execution: GFActionExecution = _begin_execution()
		var _connected: Error = emitter.get_completed_signal().connect(
			execution.succeed,
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error
		return execution


	func cancel() -> void:
		var execution: GFActionExecution = _current_execution()
		if is_instance_valid(emitter) and execution != null:
			var finished: Signal = emitter.get_completed_signal()
			if finished.is_connected(execution.succeed):
				finished.disconnect(execution.succeed)
		_confirm_cancelled()


class InvalidCompletedSignalAction:
	extends GFVisualAction

	var order_list: Array
	var label: String

	func _init(p_order_list: Array, p_label: String) -> void:
		order_list = p_order_list
		label = p_label


	func execute() -> GFActionExecution:
		order_list.append(label)
		return GFActionExecution.failure("invalid_emitter")


var _system: Object = null
var _interceptor_fixtures: Object = null


# --- Godot 生命周期方法 ---

func before_each() -> void:
	_system = _new_action_queue(true)
	_interceptor_fixtures = _new_interceptor_fixtures()


func after_each() -> void:
	_dispose_queue(_system)
	_system = null
	_interceptor_fixtures = null
	await get_tree().process_frame


# --- 测试：push_front ---

## 验证 push_front 的动作在 enqueue 的动作之前执行。
## 通过 is_processing 标志防止自动消费，以构建完整的队列后再统一处理。
func test_push_front_executes_before_enqueue() -> void:
	var order: Array = []
	_set_queue_processing(_system, true)
	_enqueue(
		_system,
		OrderAction.new(order, "A")
	)
	_enqueue(
		_system,
		OrderAction.new(order, "B")
	)
	_push_front(
		_system,
		OrderAction.new(order, "FRONT")
	)
	_set_queue_processing(_system, false)
	_enqueue(
		_system,
		OrderAction.new(order, "END")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order.size(),
		4,
		"应有 4 个动作被执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[0]),
		"FRONT",
		"push_front 的动作应最先执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[1]),
		"A",
		"enqueue 的第一个动作应第二执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[2]),
		"B",
		"enqueue 的第二个动作应第三执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[3]),
		"END",
		"触发处理的动作应最后执行。"
	)


## 验证多次 push_front 保持后进先出的顺序。
func test_multiple_push_front_lifo() -> void:
	var order: Array = []
	_set_queue_processing(_system, true)
	_push_front(
		_system,
		OrderAction.new(order, "C")
	)
	_push_front(
		_system,
		OrderAction.new(order, "B")
	)
	_push_front(
		_system,
		OrderAction.new(order, "A")
	)
	_set_queue_processing(_system, false)
	_enqueue(
		_system,
		OrderAction.new(order, "END")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order.size(),
		4,
		"应有 4 个动作被执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[0]),
		"A",
		"最后 push_front 的应最先执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[1]),
		"B",
		"第二个 push_front 的应第二执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[2]),
		"C",
		"最早 push_front 的应第三执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[3]),
		"END",
		"触发处理的动作应最后执行。"
	)


## 验证空队列 push_front 能正常启动处理。
func test_push_front_on_empty_queue() -> void:
	var order: Array = []
	_push_front(
		_system,
		OrderAction.new(order, "ONLY")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(
		order.has("ONLY"),
		"空队列 push_front 应正常执行。"
	)


## 空动作插队不能移除等待中的动作或阻塞后续动作。
func test_push_front_null_action() -> void:
	var order: Array = []
	_set_queue_processing(_system, true)
	_enqueue(
		_system,
		OrderAction.new(order, "before")
	)
	_push_front(_system, null)
	_set_queue_processing(_system, false)
	_enqueue(
		_system,
		OrderAction.new(order, "after")
	)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(
		order,
		["before", "after"]
	)


## 验证 clear_queue 清空后 push_front 仍可工作。
func test_clear_then_push_front() -> void:
	var order: Array = []
	_set_queue_processing(_system, true)
	_enqueue(
		_system,
		OrderAction.new(order, "OLD")
	)
	_clear_queue(_system)
	_set_queue_processing(_system, false)
	_push_front(
		_system,
		OrderAction.new(order, "NEW")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order.size(),
		1,
		"应只有 1 个动作被执行。"
	)
	assert_eq(
		GFVariantData.to_text(order[0]),
		"NEW",
		"clear 后 push_front 应正常执行。"
	)


## 验证 clear_queue(true) 会终止当前等待并丢弃后续队列。
func test_clear_queue_can_stop_current_waiting_action() -> void:
	var order: Array = []
	var waiting_action: ManualSignalAction = ManualSignalAction.new(order, "WAIT")
	_enqueue(_system, waiting_action)
	_enqueue(
		_system,
		OrderAction.new(order, "AFTER")
	)

	await get_tree().process_frame
	assert_true(
		_is_queue_processing(_system),
		"队列应正在等待当前动作结算。"
	)

	watch_signals(_system)
	_clear_queue(_system, true)
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(waiting_action.cancelled, "stop_current 应向当前动作发送 cancel。")
	assert_false(
		_is_queue_processing(_system),
		"stop_current 后队列不应继续处于处理中。"
	)
	assert_eq(
		order,
		["WAIT"],
		"stop_current 后未执行的后续动作应被丢弃。"
	)
	assert_signal_emitted(
		_system,
		"queue_drained",
		"stop_current 清空运行中队列时应发出排空信号。"
	)


## 验证取消当前动作组时会递归取消正在等待的子动作。
func test_clear_queue_propagates_cancel_to_group_children() -> void:
	var order: Array = []
	var waiting_action: ManualSignalAction = ManualSignalAction.new(order, "WAIT_CHILD")
	var group: GFVisualActionGroup = GFVisualActionGroup.new(
		[waiting_action],
		false
	)
	_enqueue(_system, group)

	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(
		_is_queue_processing(_system),
		"动作组应正在等待子动作结算。"
	)

	_clear_queue(_system, true)
	await get_tree().process_frame

	assert_true(waiting_action.cancelled, "取消动作组时应向子动作传播 cancel。")


func test_current_action_controls_delegate_to_running_action() -> void:
	var order: Array = []
	var waiting_action: ControllableSignalAction = ControllableSignalAction.new(order, "WAIT")
	_enqueue(_system, waiting_action)

	await get_tree().process_frame
	assert_eq(
		_get_current_action(_system),
		waiting_action,
		"等待执行完成时应可查询当前动作。"
	)

	assert_true(
		_pause_current_action(_system),
		"存在当前动作时暂停应返回 true。"
	)
	assert_true(waiting_action.paused, "pause_current_action 应委托给当前动作。")

	assert_true(
		_resume_current_action(_system),
		"存在当前动作时恢复应返回 true。"
	)
	assert_true(waiting_action.resumed, "resume_current_action 应委托给当前动作。")

	_finish_current_action(_system)
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(waiting_action.finished, "finish_current_action 应委托给当前动作。")
	assert_false(
		_is_queue_processing(_system),
		"完成当前动作后队列应恢复空闲。"
	)
	assert_null(
		_get_current_action(_system),
		"完成后不应保留当前动作。"
	)


func test_finishing_last_action_emits_drained_once() -> void:
	var action: ControllableSignalAction = ControllableSignalAction.new([], "WAIT")
	_enqueue(_system, action)
	await get_tree().process_frame
	watch_signals(_system)
	_finish_current_action(_system)
	await get_tree().process_frame
	_finish_current_action(_system)
	assert_signal_emit_count(
		_system,
		"queue_drained",
		1
	)


func test_clear_current_reschedules_work_accepted_by_cancel_callback() -> void:
	var order: Array = []
	var action: EnqueueOnCancelAction = EnqueueOnCancelAction.new(order, "WAIT")
	action.queue_system = _system
	_enqueue(_system, action)
	await get_tree().process_frame
	_clear_queue(_system, true)
	await get_tree().process_frame
	assert_eq(
		order,
		["WAIT", "NEW"]
	)
	assert_false(_is_queue_processing(_system))
	action.queue_system = null


## cancel 内的嵌套清理取得新代次；同一队列消费只发布一次 drained。
func test_nested_clear_from_cancel_drains_once() -> void:
	var events: Array[String] = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	action.clear_on_cancel = true
	_enqueue(_system, action)
	await get_tree().process_frame
	watch_signals(_system)
	_clear_queue(_system, true)
	assert_eq(action.cancel_count, 1)
	assert_signal_emit_count(
		_system,
		"queue_drained",
		1
	)
	assert_null(_get_current_action(_system))
	assert_false(_is_queue_processing(_system))
	action.queue = null


func test_cancel_current_action_detaches_before_reentrant_cancel_hook() -> void:
	var events: Array[String] = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	action.reenter_cancel = true
	_enqueue(_system, action)
	await get_tree().process_frame

	_skip_current_action(_system)
	await get_tree().process_frame

	assert_eq(
		action.cancel_count,
		1,
		"cancel hook 反调 skip 时不得再次控制同一动作。"
	)
	assert_null(
		_get_current_action(_system),
		"取消回调期间当前动作所有权应已解除。"
	)


func test_pause_and_resume_current_action_ignore_same_hook_reentry() -> void:
	var events: Array[String] = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	action.reenter_pause = true
	_enqueue(_system, action)
	await get_tree().process_frame

	assert_true(
		_pause_current_action(_system),
		"等待动作应可暂停。"
	)
	assert_eq(
		action.pause_count,
		1,
		"pause hook 反调 pause 时不得递归委托。"
	)

	action.reenter_resume = true
	assert_true(
		_resume_current_action(_system),
		"暂停动作应可恢复。"
	)
	assert_eq(
		action.resume_count,
		1,
		"resume hook 反调 resume 时不得递归委托。"
	)

	_clear_queue(_system, true)


func test_pause_hook_clear_queue_defers_cancellation_until_hook_returns() -> void:
	var events: Array[String] = []
	var order: Array = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	action.reenter_pause = true
	action.pause_callback = func() -> void:
		_clear_queue(_system, true)
	_enqueue(_system, action)
	_enqueue(
		_system,
		OrderAction.new(order, "STALE")
	)
	await get_tree().process_frame

	assert_true(
		_pause_current_action(_system),
		"等待动作应接受外部暂停控制。"
	)

	assert_eq(
		action.pause_count,
		1,
		"pause hook 反调 pause 时仍不得重复控制同一动作。"
	)
	assert_eq(
		action.cancel_count,
		1,
		"clear_queue(true) 的取消请求必须在 pause hook 返回后执行一次。"
	)
	assert_eq(
		events,
		[
			"current:pause_enter",
			"current:pause_exit",
			"current:cancel",
		],
		"生命周期取消不得嵌套进入尚未返回的 pause hook。"
	)
	assert_null(
		_get_current_action(_system),
		"clear_queue(true) 必须立即解除当前动作所有权。"
	)
	assert_false(
		_is_queue_processing(_system),
		"清理后的队列必须回到空闲状态。"
	)

	_enqueue(
		_system,
		OrderAction.new(order, "FRESH")
	)
	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		["FRESH"],
		"清理后的新动作应正常执行，旧排队动作不得恢复。"
	)
	assert_eq(
		action.cancel_count,
		1,
		"旧消费协程恢复时不得重复取消已清理动作。"
	)


func test_finish_after_pause_rechecks_the_queue_after_resuming_the_producer() -> void:
	var events: Array[String] = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	action.resume_callback = func() -> void:
		_clear_queue(_system, true)
	_enqueue(_system, action)
	assert_true(_pause_current_action(_system))
	events.clear()
	_finish_current_action(_system)
	assert_eq(
		events,
		[
			"current:resume_enter",
			"current:resume_exit",
			"current:cancel",
		]
	)
	assert_eq(action.finish_count, 0)
	assert_eq(action.cancel_count, 1)


func test_resume_hook_dispose_defers_cancellation_until_hook_returns() -> void:
	var events: Array[String] = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	action.resume_callback = func() -> void:
		_dispose_queue(_system)
	_enqueue(_system, action)
	await get_tree().process_frame
	assert_true(
		_pause_current_action(_system),
		"等待动作应先进入暂停状态。"
	)
	events.clear()

	assert_true(
		_resume_current_action(_system),
		"暂停动作应接受恢复控制。"
	)

	assert_eq(
		action.resume_count,
		1,
		"resume hook 应只执行一次。"
	)
	assert_eq(
		action.cancel_count,
		1,
		"dispose() 必须在 resume hook 返回后取消当前动作一次。"
	)
	assert_eq(
		events,
		[
			"current:resume_enter",
			"current:resume_exit",
			"current:cancel",
		],
		"dispose() 的取消不得嵌套进入尚未返回的 resume hook。"
	)
	assert_null(
		_get_current_action(_system),
		"dispose() 后不得保留当前动作所有权。"
	)
	assert_false(
		_is_queue_processing(_system),
		"dispose() 后队列必须保持空闲。"
	)

	var order: Array = []
	_enqueue(
		_system,
		OrderAction.new(order, "REJECTED")
	)
	await get_tree().process_frame
	_dispose_queue(_system)

	assert_true(
		order.is_empty(),
		"已释放队列不得接受新动作。"
	)
	assert_eq(
		action.cancel_count,
		1,
		"重复 dispose() 不得重复取消同一动作。"
	)


func test_control_hook_flushes_multiple_deferred_cancellations_fifo_once() -> void:
	var events: Array[String] = []
	var first: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"first"
	)
	var second: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"second"
	)
	first.pause_callback = func() -> void:
		_clear_queue(_system, true)
		_enqueue(_system, second)
		_clear_queue(_system, true)
	_enqueue(_system, first)
	await get_tree().process_frame

	assert_true(
		_pause_current_action(_system),
		"第一个等待动作应接受暂停控制。"
	)
	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		events,
		[
			"first:pause_enter",
			"first:pause_exit",
			"first:cancel",
			"second:cancel",
		],
		"同一控制 hook 累积的不同动作必须在 hook 返回后按请求顺序取消。"
	)
	assert_eq(
		first.cancel_count,
		1,
		"第一个 pending 动作只能取消一次。"
	)
	assert_eq(
		second.cancel_count,
		1,
		"第二个 pending 动作只能取消一次。"
	)
	assert_null(
		_get_current_action(_system),
		"批量刷新 pending 取消后不得保留当前动作。"
	)
	assert_false(
		_is_queue_processing(_system),
		"批量刷新 pending 取消后队列必须空闲。"
	)


func test_finish_current_action_detaches_before_reentrant_finish_hook() -> void:
	var events: Array[String] = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	action.reenter_finish = true
	_enqueue(_system, action)
	await get_tree().process_frame

	_finish_current_action(_system)
	await get_tree().process_frame

	assert_eq(
		action.finish_count,
		1,
		"finish hook 反调 finish 时不得再次控制同一动作。"
	)
	assert_null(
		_get_current_action(_system),
		"finish 回调期间当前动作所有权应已解除。"
	)


func test_finish_hook_clear_emits_queue_drained_once() -> void:
	var events: Array[String] = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	action.finish_callback = func() -> void:
		_clear_queue(_system, true)
	watch_signals(_system)
	_enqueue(_system, action)
	await get_tree().process_frame

	_finish_current_action(_system)
	await get_tree().process_frame

	assert_signal_emit_count(
		_system,
		"queue_drained",
		1,
		"嵌套 clear 已提交排空，外层 finish 不得再次通知。"
	)
	assert_eq(action.finish_count, 1)
	assert_false(_is_queue_processing(_system))


func test_finish_hook_clear_preserves_reentrant_processing_generation() -> void:
	var events: Array[String] = []
	var action: ReentrantQueueControlAction = ReentrantQueueControlAction.new(
		_system,
		events,
		"current"
	)
	var replacement: ManualSignalAction = ManualSignalAction.new([], "replacement")
	action.finish_callback = func() -> void:
		_clear_queue(_system, true)
		_enqueue(_system, replacement)
	watch_signals(_system)
	_enqueue(_system, action)
	await get_tree().process_frame

	_finish_current_action(_system)
	await get_tree().process_frame

	assert_signal_emit_count(
		_system,
		"queue_drained",
		1
	)
	assert_eq(
		_get_current_action(_system),
		replacement
	)
	assert_true(
		_is_queue_processing(_system),
		"旧 finish 栈不得清除回调启动的新消费代。"
	)
	replacement.complete()
	await get_tree().process_frame
	assert_signal_emit_count(
		_system,
		"queue_drained",
		2,
		"新消费代完成后应独立排空一次。"
	)
	assert_false(_is_queue_processing(_system))


func test_pause_current_action_freezes_wait_action_and_queue_progress() -> void:
	var order: Array = []
	var wait_action: GFWaitAction = GFAction.wait(0.02, self)
	_enqueue(_system, wait_action)
	_enqueue(
		_system,
		OrderAction.new(order, "AFTER_WAIT")
	)

	await get_tree().process_frame
	assert_true(
		_pause_current_action(_system),
		"等待动作进入当前动作后应可暂停。"
	)
	await get_tree().create_timer(0.05).timeout
	await get_tree().process_frame

	assert_true(
		order.is_empty(),
		"队列暂停期间等待动作不应到期推进后续动作。"
	)
	assert_true(
		_is_queue_processing(_system),
		"暂停期间队列应保持处理中。"
	)

	assert_true(
		_resume_current_action(_system),
		"暂停后应可恢复当前动作。"
	)
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0,
		0.01,
		"恢复后等待动作应完成并排空队列。"
	)
	await get_tree().process_frame

	assert_eq(
		order,
		["AFTER_WAIT"],
		"恢复后队列应继续执行后续动作。"
	)


# --- 测试：并行队列与组合 ---

## 验证 enqueue_parallel 的子动作被一并执行。
func test_enqueue_parallel() -> void:
	var order: Array = []
	var act1: OrderAction = OrderAction.new(order, "P1")
	var act2: OrderAction = OrderAction.new(order, "P2")
	_enqueue_parallel(
		_system,
		[act1, act2]
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(
		order.has("P1"),
		"并行 P1 应执行。"
	)
	assert_true(
		order.has("P2"),
		"并行 P2 应执行。"
	)


## 验证顺序动作组中的瞬时动作会在同一轮队列处理中完整排空。
func test_enqueue_sequence_group_with_immediate_actions_drains() -> void:
	var order: Array = []
	var group: GFVisualActionGroup = GFVisualActionGroup.new(
		[OrderAction.new(order, "S1"), OrderAction.new(order, "S2"),],
		false
	)

	_enqueue(_system, group)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		["S1", "S2"],
		"顺序动作组应按顺序执行所有瞬时动作。"
	)
	assert_false(
		_is_queue_processing(_system),
		"顺序动作组执行完成后，队列应正常排空。"
	)


func test_parallel_group_completion_waits_for_launch_loop() -> void:
	var order: Array = []
	var group: GFVisualActionGroup = GFVisualActionGroup.new(
		[InvalidCompletedSignalAction.new(order, "WAIT_INVALID"), OrderAction.new(order, "SECOND"),],
		true
	)
	var execution: GFActionExecution = group.execute()
	var completion: Signal = execution.completed
	var _connect_result_367: Variant = completion.connect(
		func(_execution: GFAsyncCompletion) -> void:
			order.append("DONE")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		[
			"WAIT_INVALID",
			"SECOND",
			"DONE",
		],
		"并行动作组应在启动循环结束后再报告完成。"
	)


func test_repeat_action_yields_during_unbounded_immediate_repeats() -> void:
	var order: Array = []
	var factory: Callable = func() -> Object:
		return OrderAction.new(order, "R")
	var repeat: GFRepeatAction = GFRepeatAction.new(factory, 0)
	repeat.max_immediate_iterations_per_frame = 2
	var _repeat_run: GFActionExecution = repeat.execute()

	await get_tree().process_frame
	assert_eq(
		order.size(),
		2,
		"无限瞬时重复应按单帧预算让出主循环。"
	)

	await get_tree().process_frame
	assert_eq(
		order.size(),
		4,
		"让出主循环后应继续下一批重复。"
	)

	repeat.cancel()
	await get_tree().process_frame


func test_wait_action_cancel_publishes_one_cancelled_result() -> void:
	var wait_action: GFWaitAction = GFWaitAction.new(0.01)
	var completed: Array[bool] = []
	var execution: GFActionExecution = wait_action.execute()
	var completion: Signal = execution.completed
	var _connect_result_399: Variant = completion.connect(
		func(_execution: GFAsyncCompletion) -> void:
			completed.append(true)
	)

	wait_action.cancel()
	await get_tree().create_timer(0.05).timeout

	assert_eq(
		completed,
		[true],
		"取消必须只发布一次终态。"
	)
	assert_true(execution.is_cancelled())


## 验证启动后继续的步骤将运行中的执行交给所有者。
func test_enqueue_after_start_transfers_pending_execution_to_owner() -> void:
	var order: Array = []
	var node: Node = Node.new()
	add_child_autofree(node)

	_enqueue_after_start(
		_system,
		SignalOrderAction.new(
			order,
			"ASYNC_FAF",
			node
		)
	)
	_enqueue(
		_system,
		OrderAction.new(order, "NEXT")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		["ASYNC_FAF", "NEXT"],
		"启动后继续的步骤应放行后续动作。"
	)
	assert_false(
		_is_queue_processing(_system),
		"队列应在移交给所有者后正常排空。"
	)


func test_action_queue_skips_invalid_action_before_execute() -> void:
	var order: Array = []
	_enqueue(
		_system,
		InvalidOrderAction.new(order, "SKIP")
	)
	_enqueue(
		_system,
		OrderAction.new(order, "RUN")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		["RUN"],
		"执行前失效的动作应被跳过。"
	)


func test_visual_action_uses_only_the_current_precondition() -> void:
	var events: Array = []
	assert_is(_system, GFActionQueueSystem)
	if not _system is GFActionQueueSystem:
		return
	var queue: GFActionQueueSystem = _system
	queue.enqueue(OldVisualCondition.new(events, "old"))
	await get_tree().process_frame
	assert_true(queue.get_last_step_result().is_successful())
	queue.enqueue(InheritedVisualCondition.new(events, "inherited"))
	await get_tree().process_frame
	assert_eq(
		events,
		["old", "inherited"]
	)
	assert_true(queue.get_last_step_result().is_successful())


func test_settled_step_releases_control_before_listeners_choose_recovery() -> void:
	assert_is(_system, GFActionQueueSystem)
	if not _system is GFActionQueueSystem:
		return
	var queue: GFActionQueueSystem = _system
	for succeed: bool in [true, false]:
		var gate: GFActionExecution = GFActionExecution.new()
		var action: FallbackWithHook = FallbackWithHook.new()
		action.result = gate
		var events: Array = []
		var outcomes: Array[GFActionExecution] = []
		var observed: Callable = func(settled_action: Object, result: GFActionExecution) -> void:
			if settled_action != action:
				return
			outcomes.append(result)
			assert_null(queue.get_current_action())
			queue.skip_current_action()
			assert_same(
				queue.get_last_step_result(),
				result
			)
			if result.is_failed():
				var _recovery: int = queue.queue_drained.connect(
					func() -> void:
						queue.enqueue(OrderAction.new(events, "recovered")),
					CONNECT_ONE_SHOT as Object.ConnectFlags
				)
		var _connected: int = queue.step_settled.connect(observed)
		queue.enqueue(action)
		queue.enqueue(OrderAction.new(events, "tail"))
		if succeed:
			var _completed: bool = gate.succeed()
		else:
			var _failed: bool = gate.fail("failed")
		for _frame: int in 4:
			await get_tree().process_frame
		queue.step_settled.disconnect(observed)
		assert_eq(
			outcomes.size(),
			1
		)
		assert_eq(
			events,
			["tail"] if succeed else ["recovered"]
		)


func test_object_action_uses_can_execute_as_its_only_precondition() -> void:
	var results: Array[GFActionExecution] = []
	var _connected: Error = _system.connect(
		&"step_settled",
		func(_action: Object, result: GFActionExecution) -> void:
			results.append(result)
	) as Error
	var legacy: LegacyObjectAction = LegacyObjectAction.new()
	_enqueue(_system, legacy)
	await get_tree().process_frame
	assert_eq(legacy.executions, 1)
	assert_eq(legacy.checks, 0)
	assert_true(results[0].is_successful())
	var skipped: ConditionalObjectAction = ConditionalObjectAction.new()
	var allowed: ConditionalObjectAction = ConditionalObjectAction.new()
	allowed.allowed = true
	var unconditional: UnconditionalObjectAction = UnconditionalObjectAction.new()
	_enqueue(_system, skipped)
	_enqueue(_system, allowed)
	_enqueue(_system, unconditional)
	await get_tree().process_frame
	assert_eq(skipped.executions, 0)
	assert_eq(allowed.executions, 1)
	assert_eq(allowed.checks, 0)
	assert_eq(unconditional.executions, 1)
	assert_eq(
		results.size(),
		4
	)


func test_sequence_reads_the_object_precondition_after_dependency_injection() -> void:
	var changing: RefCounted = ScriptChangingObjectAction.new()
	var tail: UnconditionalObjectAction = UnconditionalObjectAction.new()
	var group: GFVisualActionGroup = GFAction.sequence([changing, tail])
	var execution: GFActionExecution = group.execute()
	var result: GFActionExecution = await execution.wait()
	var current: ConditionalObjectAction = changing as ConditionalObjectAction
	assert_not_null(current)
	assert_eq(current.executions, 0)
	assert_eq(tail.executions, 1)
	assert_true(result.is_successful())


func test_action_queue_injects_scoped_architecture_into_actions() -> void:
	var parent_arch: GFArchitecture = GFArchitecture.new()
	var child_arch: GFArchitecture = GFArchitecture.new(parent_arch)
	var action_queue: Object = _new_action_queue(false)
	await child_arch.register_system_instance(action_queue)
	await child_arch.init()

	var action: InjectedAction = InjectedAction.new()
	_enqueue(action_queue, action)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		action.injected_architecture,
		child_arch,
		"ActionQueue 应把自身所属架构注入到动作。"
	)

	child_arch.dispose()
	parent_arch.dispose()


func test_action_interceptor_can_skip_and_replace_actions() -> void:
	var order: Array = []
	_add_interceptor(
		_system,
		_make_rewrite_interceptor(order)
	)

	_enqueue(
		_system,
		OrderAction.new(order, "SKIP")
	)
	_enqueue(
		_system,
		OrderAction.new(order, "OLD")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		[
			"before:SKIP",
			"before:OLD",
			"NEW",
			"after:NEW",
		],
		"拦截器应能跳过和替换动作。"
	)


func test_before_interceptor_clear_invalidates_dequeued_action() -> void:
	var order: Array = []
	var interceptor: Object = _get_object_value(_call_object(_interceptor_fixtures, &"make_clear_queue_before_interceptor"))
	interceptor.set(&"priority", 10)
	_add_interceptor(_system, interceptor)
	var observer: Object = _make_priority_interceptor(
		order,
		"STALE_HOOK",
		0
	)
	_add_interceptor(_system, observer)
	_enqueue(
		_system,
		OrderAction.new(order, "STALE")
	)

	await get_tree().process_frame

	assert_true(
		order.is_empty(),
		"before interceptor 清空队列后，已出队但未执行的动作也必须失效。"
	)
	assert_false(
		_is_queue_processing(_system),
		"失效处理链应回到空闲状态。"
	)


func test_immediate_action_budget_yields_between_processing_slices() -> void:
	var executions: Array[int] = []
	_system.set(&"max_immediate_actions_per_slice", 2)
	_enqueue(
		_system,
		RecursiveEnqueueAction.new(_system, executions)
	)

	assert_lte(
		executions.size(),
		2,
		"enqueue 调用栈内最多执行一个即时动作切片。"
	)
	await get_tree().process_frame
	assert_lte(
		executions.size(),
		4,
		"每帧恢复后仍应受即时动作切片预算约束。"
	)

	_clear_queue(_system, true)


func test_replaced_action_is_injected_before_following_interceptors() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	_inject_dependencies(_system, arch)
	var replacement: InjectedAction = InjectedAction.new()
	var observer: Object = _make_observe_injected_replacement_interceptor()
	var replacer: Object = _make_replace_with_injected_interceptor(replacement)
	replacer.set(&"priority", 10)
	observer.set(&"priority", 0)
	_add_interceptor(_system, replacer)
	_add_interceptor(_system, observer)

	_enqueue(
		_system,
		OrderAction.new([], "OLD")
	)
	await get_tree().process_frame
	await get_tree().process_frame

	assert_same(
		_get_observed_architecture(observer),
		arch,
		"替换动作进入后续拦截器前应完成依赖注入。"
	)
	assert_true(replacement.executed, "替换动作应被实际执行。")

	arch.dispose()


func test_action_interceptors_run_by_priority() -> void:
	var order: Array = []
	_add_interceptor(
		_system,
		_make_priority_interceptor(
			order,
			"low",
			0
		)
	)
	_add_interceptor(
		_system,
		_make_priority_interceptor(
			order,
			"high",
			10
		)
	)
	_enqueue(
		_system,
		OrderAction.new(order, "RUN")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		[
			"high",
			"low",
			"RUN",
		],
		"拦截器应按高优先级优先执行。"
	)


func test_action_interceptor_priority_changes_apply_to_next_action_with_stable_ties() -> void:
	var order: Array = []
	var first: Object = _make_priority_interceptor(
		order,
		"first",
		0
	)
	var second: Object = _make_priority_interceptor(
		order,
		"second",
		10
	)
	_add_interceptor(_system, first)
	_add_interceptor(_system, second)
	first.set(&"priority", 20)
	second.set(&"priority", 20)
	_enqueue(
		_system,
		OrderAction.new(order, "RUN")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		[
			"first",
			"second",
			"RUN",
		],
		"下一动作应读取当前 priority，并以注册序稳定同优先级顺序。"
	)


func test_action_protocol_rejects_an_invalid_execution_result() -> void:
	var action: InvalidWaitContractAction = InvalidWaitContractAction.new()
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(action, null)
	assert_true(result.is_failed())
	assert_eq(
		result.get_error(),
		"invalid_execution_result"
	)
	assert_eq(action.execute_count, 1)


func test_action_interceptor_can_stop_remaining_queue() -> void:
	var order: Array = []
	var stop_action: ManualSignalAction = ManualSignalAction.new(order, "STOP")
	_add_interceptor(
		_system,
		_make_stop_after_interceptor()
	)

	_enqueue(_system, stop_action)
	await get_tree().process_frame
	_enqueue(
		_system,
		OrderAction.new(order, "AFTER")
	)

	stop_action.complete()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		["STOP"],
		"after 拦截器停止队列后不应执行后续动作。"
	)
	assert_false(
		_is_queue_processing(_system),
		"停止后队列应回到空闲状态。"
	)


## 验证 push_front_parallel 能置顶插队执行。
func test_push_front_parallel() -> void:
	var order: Array = []
	# 为了测试插队，我们要利用一个需要稍微等待的动作或者在第一帧塞入
	_set_queue_processing(_system, true)
	_enqueue(
		_system,
		OrderAction.new(order, "END")
	)
	_push_front_parallel(
		_system,
		[OrderAction.new(order, "P1"), OrderAction.new(order, "P2")]
	)
	_set_queue_processing(_system, false)
	_try_start_processing(_system)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order.size(),
		3,
		"共有3个动作。"
	)
	assert_true(
		order.find("P1") < order.find("END"),
		"P1 应当在 END 之前"
	)
	assert_true(
		order.find("P2") < order.find("END"),
		"P2 应当在 END 之前"
	)


# --- 测试：防死锁安全网 (Task 5) ---

## 模拟动作返回的信号发射器被意外释放，验证队列不会永久卡死。
func test_no_deadlock_on_freed_non_node_emitter() -> void:
	var emitter: ObjectSignalEmitter = ObjectSignalEmitter.new()
	var step: GFActionStep = GFActionStep.new(NonNodeDeadlockSignalAction.new(emitter))
	step.timeout_seconds = 0.05
	step.use_real_time = true
	_enqueue(_system, step)

	await get_tree().process_frame
	assert_true(
		_is_queue_processing(_system),
		"队列应进入等待非 Node 信号的处理中状态。"
	)

	emitter.free()
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0
	)
	var result: GFActionExecution = _system.call("get_last_step_result")
	assert_true(result.is_failed())
	assert_eq(
		result.get_error(),
		"timeout"
	)


func test_signal_timeout_allows_queue_to_continue() -> void:
	var order: Array = []
	var emitter: ObjectSignalEmitter = ObjectSignalEmitter.new()
	var action: GFActionStep = GFActionStep.new(NonNodeDeadlockSignalAction.new(emitter))
	action.timeout_seconds = 0.25
	action.timeout_policy = GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE
	action.use_real_time = true
	_enqueue(_system, action)
	_enqueue(
		_system,
		OrderAction.new(order, "AFTER_TIMEOUT")
	)

	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0,
		0.01,
		"步骤超时后队列应排空。"
	)
	await get_tree().process_frame

	assert_eq(
		order,
		["AFTER_TIMEOUT"],
		"步骤超时后队列应继续执行后续动作。"
	)
	assert_false(
		_is_queue_processing(_system),
		"步骤超时后队列不应继续卡在处理中。"
	)
	emitter.free()


func test_signal_timeout_respects_time_utility_pause() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	var time_utility: GFTimeUtility = GFTimeUtility.new()
	var queue: Object = _new_action_queue(false)
	await arch.register_utility_instance(time_utility)
	await arch.register_system_instance(queue)
	await arch.init()

	var order: Array = []
	var emitter: ObjectSignalEmitter = ObjectSignalEmitter.new()
	var action: GFActionStep = GFActionStep.new(NonNodeDeadlockSignalAction.new(emitter))
	action.timeout_seconds = 0.001
	action.timeout_policy = GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE
	time_utility.is_paused = true
	_enqueue(queue, action)
	_enqueue(
		queue,
		OrderAction.new(order, "AFTER_TIMEOUT")
	)

	await get_tree().create_timer(0.03).timeout
	await get_tree().process_frame

	assert_true(
		_is_queue_processing(queue),
		"GFTimeUtility 暂停时，步骤超时计时不应继续推进。"
	)
	assert_true(
		order.is_empty(),
		"暂停期间队列不应因超时执行后续动作。"
	)

	time_utility.is_paused = false
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(queue),
		1.0,
		0.01,
		"恢复时间后队列应在 步骤超时后排空。"
	)
	await get_tree().process_frame

	assert_eq(
		order,
		["AFTER_TIMEOUT"],
		"恢复时间后，步骤超时应继续推进并执行后续动作。"
	)
	assert_false(
		_is_queue_processing(queue),
		"恢复时间并超时后队列应排空。"
	)

	emitter.free()
	arch.dispose()


func test_signal_timeout_is_frozen_while_current_action_is_paused() -> void:
	var order: Array = []
	var emitter: ObjectSignalEmitter = ObjectSignalEmitter.new()
	var action: GFActionStep = GFActionStep.new(NonNodeDeadlockSignalAction.new(emitter))
	action.timeout_seconds = 0.25
	action.timeout_policy = GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE
	action.use_real_time = true
	_enqueue(_system, action)
	_enqueue(
		_system,
		OrderAction.new(order, "AFTER_TIMEOUT")
	)

	await get_tree().process_frame
	assert_true(
		_pause_current_action(_system),
		"当前动作应可暂停。"
	)
	await get_tree().create_timer(0.03).timeout
	await get_tree().process_frame

	assert_true(
		_is_queue_processing(_system),
		"当前动作暂停时 步骤超时 不应推进队列。"
	)
	assert_true(
		order.is_empty(),
		"暂停期间不应因 timeout 执行后续动作。"
	)

	assert_true(
		_resume_current_action(_system),
		"恢复后 timeout 应继续计时。"
	)
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0,
		0.01,
		"恢复后队列应允许 步骤超时 排空。"
	)
	await get_tree().process_frame

	assert_eq(
		order,
		["AFTER_TIMEOUT"],
		"恢复后 步骤超时 应继续执行后续动作。"
	)
	emitter.free()


func test_no_deadlock_on_freed_node() -> void:
	var node: Node = Node.new()
	add_child_autofree(node)

	var action: DeadlockSignalAction = DeadlockSignalAction.new(node)
	_enqueue(_system, action)

	# 启动处理
	await get_tree().process_frame

	# 此时队列应正在等待 node 的信号
	assert_true(
		_is_queue_processing(_system),
		"队列应处于处理中。"
	)

	# 模拟节点被销毁 (由外部逻辑触发)
	node.free()

	# 等待几帧让系统响应处理
	await get_tree().process_frame
	await get_tree().process_frame

	assert_false(
		_is_queue_processing(_system),
		"队列应在节点销毁后自动恢复并结束处理，不产生死锁。"
	)


func test_sequence_group_no_deadlock_on_freed_node() -> void:
	var order: Array = []
	var node: Node = Node.new()
	add_child_autofree(node)

	var group: GFVisualActionGroup = GFVisualActionGroup.new(
		[DeadlockSignalAction.new(node), OrderAction.new(order, "AFTER"),],
		false
	)
	_enqueue(_system, group)

	await get_tree().process_frame
	assert_true(
		_is_queue_processing(_system),
		"顺序动作组应进入等待状态。"
	)

	node.free()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		order,
		["AFTER"],
		"等待源失效后，顺序动作组应继续执行后续动作。"
	)
	assert_false(
		_is_queue_processing(_system),
		"顺序动作组在等待源销毁后也应自动恢复。"
	)


# --- 测试：命名队列 ---

func test_named_queues_run_independently() -> void:
	var order: Array = []

	_enqueue_to(
		_system,
		&"battle",
		OrderAction.new(order, "BATTLE")
	)
	_enqueue_to(
		_system,
		&"dialogue",
		OrderAction.new(order, "DIALOGUE")
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(
		order.has("BATTLE"),
		"命名队列 battle 应执行动作。"
	)
	assert_true(
		order.has("DIALOGUE"),
		"命名队列 dialogue 应执行动作。"
	)
	assert_false(
		_is_queue_processing(_get_named_queue(_system, &"battle")),
		"battle 队列应排空。"
	)
	assert_false(
		_is_queue_processing(_get_named_queue(_system, &"dialogue")),
		"dialogue 队列应排空。"
	)


func test_linked_queue_clears_when_node_is_released() -> void:
	var node: Node = Node.new()
	add_child(node)
	var queue: Object = _get_linked_queue(
		_system,
		&"linked",
		node
	)
	var order: Array = []
	var waiting_action: ManualSignalAction = ManualSignalAction.new(order, "WAIT")
	_enqueue(queue, waiting_action)

	await get_tree().process_frame
	assert_true(
		_is_queue_processing(queue),
		"绑定队列应进入等待状态。"
	)

	node.free()
	_tick_queue(_system, 0.016)
	await get_tree().process_frame

	assert_true(waiting_action.cancelled, "绑定节点释放后队列应取消当前动作。")
	assert_false(
		_is_queue_processing(queue),
		"绑定节点释放后队列应停止处理。"
	)


func test_linked_queue_clears_on_node_tree_exit_without_parent_tick() -> void:
	var node: Node = Node.new()
	add_child(node)
	var queue: Object = _get_linked_queue(
		_system,
		&"linked_direct",
		node
	)
	var order: Array = []
	var waiting_action: ManualSignalAction = ManualSignalAction.new(order, "WAIT")
	_enqueue(queue, waiting_action)

	await get_tree().process_frame
	assert_true(
		_is_queue_processing(queue),
		"绑定队列应进入等待状态。"
	)

	node.free()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(waiting_action.cancelled, "绑定节点离树后队列应主动取消当前动作。")
	assert_false(
		_is_queue_processing(queue),
		"绑定节点离树后不应依赖父队列 tick 才停止。"
	)


func test_dispose_releases_named_queue_dependency_scope() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	var parent_queue: Object = _new_action_queue(false)
	await arch.register_system_instance(parent_queue)
	await arch.init()
	var named_queue: Object = _get_named_queue(parent_queue, &"scene")
	var order: Array = []
	var waiting_action: ManualSignalAction = ManualSignalAction.new(order, "WAIT")
	_enqueue(named_queue, waiting_action)

	await get_tree().process_frame
	assert_true(
		_is_queue_processing(named_queue),
		"命名子队列应进入等待状态。"
	)

	arch.dispose()
	assert_true(waiting_action.cancelled, "父队列销毁时应取消命名子队列当前动作。")
	assert_false(
		_is_queue_processing(named_queue),
		"父队列销毁后命名子队列不应继续处理。"
	)

	var injected_action: InjectedAction = InjectedAction.new()
	_enqueue(named_queue, injected_action)
	await get_tree().process_frame

	assert_null(injected_action.injected_architecture, "已被父队列销毁的命名子队列不应继续持有旧架构。")
	assert_false(injected_action.executed, "已被父队列销毁的命名子队列不应继续执行新动作。")


func test_clear_all_named_queues_disposes_owned_named_queues() -> void:
	var named_queue: Object = _get_named_queue(_system, &"scene")
	var order: Array = []
	var waiting_action: ManualSignalAction = ManualSignalAction.new(order, "WAIT")
	_enqueue(named_queue, waiting_action)

	await get_tree().process_frame
	assert_true(
		_is_queue_processing(named_queue),
		"命名子队列应进入等待状态。"
	)

	var _cleared: Variant = _call_object(_system, &"clear_all_named_queues")
	await get_tree().process_frame

	assert_true(waiting_action.cancelled, "clear_all_named_queues 应取消命名子队列当前动作。")
	assert_false(
		_is_queue_processing(named_queue),
		"clear_all_named_queues 后旧命名子队列不应继续处理。"
	)
	var next_action: OrderAction = OrderAction.new(order, "NEXT")
	_enqueue(named_queue, next_action)
	await get_tree().process_frame
	assert_eq(
		order,
		["WAIT"],
		"已被清理的旧命名子队列不应再执行新动作。"
	)


func test_reinit_cancels_current_action_and_disposes_named_queues() -> void:
	var order: Array = []
	var waiting_action: ManualSignalAction = ManualSignalAction.new(order, "WAIT")
	_enqueue(_system, waiting_action)
	var named_queue: Object = _get_named_queue(_system, &"scene")
	var named_waiting_action: ManualSignalAction = ManualSignalAction.new(order, "NAMED")
	_enqueue(named_queue, named_waiting_action)

	await get_tree().process_frame
	assert_true(
		_is_queue_processing(_system),
		"主队列应进入等待状态。"
	)
	assert_true(
		_is_queue_processing(named_queue),
		"命名队列应进入等待状态。"
	)

	_call_object(_system, &"init")
	await get_tree().process_frame

	assert_true(waiting_action.cancelled, "重复 init 应取消主队列当前动作。")
	assert_true(named_waiting_action.cancelled, "重复 init 应释放命名子队列。")
	assert_false(
		_is_queue_processing(_system),
		"重复 init 后主队列不应保持 processing。"
	)
	assert_false(
		_is_queue_processing(named_queue),
		"重复 init 后旧命名队列不应继续 processing。"
	)


func test_skip_current_action_continues_with_next_action() -> void:
	var order: Array = []
	var waiting_action: ManualSignalAction = ManualSignalAction.new(order, "WAIT")
	_enqueue(_system, waiting_action)
	_enqueue(
		_system,
		OrderAction.new(order, "NEXT")
	)

	await get_tree().process_frame
	_skip_current_action(_system)
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(waiting_action.cancelled, "skip_current_action 应取消当前动作。")
	assert_eq(
		order,
		["WAIT", "NEXT"],
		"skip_current_action 后应继续执行后续动作。"
	)


func test_manual_skip_waits_for_a_real_tween_to_release_the_target_before_the_tail() -> void:
	var queue: GFActionQueueSystem = _system
	var target: Node2D = add_child_autofree(Node2D.new())
	var producer: GFActionExecution = GFActionExecution.new()
	var old: GFCallableAction = _returning(producer)
	var tween: Tween = target.create_tween()
	tween.pause()
	var _move: PropertyTweener = tween.tween_property(
		target,
		^"position:x",
		42.0,
		0.06
	)
	var _stop: CallbackTweener = tween.tween_callback(producer.confirm_writes_stopped)
	var reports: Array[GFActionExecution] = []
	var record: Callable = func(action: Object, result: GFActionExecution) -> void:
		if action == old:
			reports.append(result)
	var _listening: int = queue.step_settled.connect(record)
	queue.enqueue(old)
	var stopped_at_tail: Array[bool] = []
	var tail: Callable = func() -> void:
		stopped_at_tail.append(producer.has_stopped_writing())
		target.position.x = 999.0
	queue.enqueue(GFAction.callback(tail))
	queue.skip_current_action()
	assert_true(producer.is_cancellation_requested())
	for frame: int in 3:
		await get_tree().process_frame
	assert_true(queue.is_processing)
	assert_eq(stopped_at_tail, [])
	assert_eq(
		reports.size(),
		0
	)
	tween.play()
	var drained: Callable = func() -> bool:
		return not queue.is_processing
	await wait_until(drained, 1.0)
	assert_eq(
		stopped_at_tail,
		[true]
	)
	assert_eq(target.position.x, 999.0)
	assert_eq(
		reports.size(),
		1
	)
	if reports.size() == 1:
		assert_true(reports[0].is_cancelled())
		assert_eq(
			reports[0].get_cancel_reason(),
			&"skipped"
		)
		assert_true(reports[0].has_stopped_writing())
	assert_true(producer.is_pending())
	assert_true(producer.cancel())


func test_manual_skip_during_start_keeps_the_unknown_writer_until_it_returns_and_stops() -> void:
	var queue: GFActionQueueSystem = _system
	var writer: GFActionExecution = GFActionExecution.new()
	var events: Array = []
	var start: Callable = func() -> GFActionExecution:
		queue.enqueue(OrderAction.new(events, "tail"))
		queue.skip_current_action()
		events.append("returned")
		return writer
	queue.enqueue(GFCallableAction.new(start))
	assert_true(writer.is_cancellation_requested())
	assert_eq(
		events,
		["returned"]
	)
	writer.confirm_writes_stopped()
	var drained: Callable = func() -> bool:
		return not queue.is_processing
	await wait_until(drained, 0.5)
	assert_eq(
		events,
		["returned", "tail"]
	)
	assert_true(writer.cancel())


func test_manual_skip_immediate_reports_live_writers_and_advances_without_an_owner() -> void:
	for during_start: bool in [false, true]:
		var queue: GFActionQueueSystem = GFActionQueueSystem.new()
		var action: DelayedCancellationAction = DelayedCancellationAction.new()
		var child: GFActionExecution = GFActionExecution.new()
		var reports: Array[GFActionExecution] = []
		var stopped_at_publication: Array[bool] = []
		var order: Array = []
		var record: Callable = func(definition: Object, result: GFActionExecution) -> void:
			if definition == action:
				reports.append(result)
				stopped_at_publication.append(result.has_stopped_writing())
		var _observed: int = queue.step_settled.connect(record)
		var skip: Callable = func() -> void:
			queue.enqueue(OrderAction.new(order, "tail"))
			queue.skip_current_action(GFActionQueueSystem.SkipPolicy.ADVANCE_IMMEDIATELY)
			order.append("skip returned")
		if during_start:
			action.on_start = skip
		queue.enqueue(action)
		if not during_start:
			skip.call()
		action.on_start = Callable()
		assert_eq(
			order,
			["tail", "skip returned"]
		)
		assert_eq(
			stopped_at_publication,
			[false]
		)
		assert_eq(action.cancellations, 1)
		var original: WeakRef = action.execution_ref
		queue.dispose()
		await get_tree().process_frame
		assert_true(is_instance_valid(original.get_ref()))
		var source: GFActionExecution = original.get_ref()
		source.track_writer(child)
		source.confirm_writes_stopped()
		assert_eq(
			reports.size(),
			1
		)
		if reports.size() == 1:
			assert_eq(
				reports[0].get_cancel_reason(),
				&"skipped"
			)
			assert_false(reports[0].has_stopped_writing())
			child.confirm_writes_stopped()
			assert_true(reports[0].has_stopped_writing())
			assert_true(source.is_pending())
		assert_true(child.cancel())
		assert_true(source.cancel())


func test_manual_skip_cancels_a_live_writer_after_its_action_node_was_freed() -> void:
	for immediate: bool in [false, true]:
		var queue: GFActionQueueSystem = GFActionQueueSystem.new()
		var node: NodeWriterAction = NodeWriterAction.new()
		var source: GFActionExecution = GFActionExecution.new()
		node.execution = source
		queue.enqueue(node)
		var results: Array[GFActionExecution] = []
		var record: Callable = func(action: Object, result: GFActionExecution) -> void:
			if action == null:
				results.append(result)
		var _observed: int = queue.step_settled.connect(record)
		var tail: Array = []
		queue.enqueue(OrderAction.new(tail, "tail"))
		node.free()
		if immediate:
			queue.skip_current_action(GFActionQueueSystem.SkipPolicy.ADVANCE_IMMEDIATELY)
		else:
			queue.skip_current_action()
		assert_true(source.is_cancellation_requested())
		assert_eq(
			tail,
			["tail"] if immediate else []
		)
		source.confirm_writes_stopped()
		var drained: Callable = func() -> bool:
			return not queue.is_processing
		await wait_until(drained, 0.6)
		assert_eq(
			results.size(),
			1
		)
		assert_eq(
			tail,
			["tail"]
		)
		assert_true(source.cancel())
		queue.dispose()


func test_manual_skip_inside_owner_callbacks_keeps_the_real_producer() -> void:
	for rejected: bool in [true, false]:
		var queue: GFActionQueueSystem = GFActionQueueSystem.new()
		var controller: ControlledWriter = ControlledWriter.new()
		var source: GFActionExecution = GFActionExecution.new(controller)
		var destination: GFActionExecutionOwner = GFActionExecutionOwner.new() if rejected else SlowAdoptingOwner.new()
		var tail: Array = []
		var start: Callable = func() -> GFActionExecution:
			queue.enqueue(OrderAction.new(tail, "tail"))
			if rejected:
				destination.close()
			return source
		if rejected:
			controller.on_control = func(operation: StringName) -> void:
				if operation == &"cancel":
					queue.skip_current_action()
		else:
			(destination as SlowAdoptingOwner).after_cancel = queue.skip_current_action
		queue.enqueue(
			GFActionStep.after_start(
				GFCallableAction.new(start),
				destination
			)
		)
		assert_eq(controller.cancel_count, 1)
		assert_eq(tail, [])
		assert_true(queue.is_processing)
		source.confirm_writes_stopped()
		var drained: Callable = func() -> bool:
			return not queue.is_processing
		await wait_until(drained, 0.5)
		assert_eq(
			tail,
			["tail"]
		)
		assert_true(source.cancel())
		queue.dispose()


func test_manual_skip_drains_before_an_idle_diagnostics_callback_can_start_new_work() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	var diagnostics: GFDiagnosticsUtility = GFDiagnosticsUtility.new()
	var queue: GFActionQueueSystem = GFActionQueueSystem.new()
	await arch.register_utility_instance(diagnostics)
	await arch.register_system_instance(queue)
	await arch.init()
	var first: GFActionExecution = GFActionExecution.new()
	var next: GFActionExecution = GFActionExecution.new()
	queue.enqueue(_returning(first))
	var idle_snapshots: Array[bool] = []
	var drains: Array[bool] = []
	var record_drain: Callable = func() -> void:
		drains.append(queue.is_processing)
	var restart: Callable = func(id: StringName, _sample: Dictionary) -> void:
		if (
			id == &"tools.action_queue"
			and not queue.is_processing
			and idle_snapshots.is_empty()
		):
			idle_snapshots.append(true)
			queue.enqueue(_returning(next))
	var _observed: int = queue.queue_drained.connect(record_drain)
	var _subscribed: int = diagnostics.monitor_sampled.connect(restart)
	queue.skip_current_action(GFActionQueueSystem.SkipPolicy.ADVANCE_IMMEDIATELY)
	assert_eq(
		idle_snapshots,
		[true]
	)
	assert_eq(
		drains,
		[false]
	)
	assert_true(queue.is_processing)
	diagnostics.monitor_sampled.disconnect(restart)
	queue.queue_drained.disconnect(record_drain)
	assert_true(first.cancel())
	assert_true(next.succeed())
	arch.dispose()


func test_manual_skips_during_start_share_one_frame_budget() -> void:
	var queue: GFActionQueueSystem = _system
	queue.max_immediate_actions_per_slice = 3
	var first: GFActionExecution = GFActionExecution.new()
	queue.enqueue(_returning(first))
	var frames: Array[int] = []
	var skip: Callable = func() -> GFActionExecution:
		frames.append(Engine.get_process_frames())
		queue.skip_current_action(GFActionQueueSystem.SkipPolicy.ADVANCE_IMMEDIATELY)
		return GFActionExecution.success()
	for index: int in 12:
		queue.enqueue(GFCallableAction.new(skip))
	queue.skip_current_action(GFActionQueueSystem.SkipPolicy.ADVANCE_IMMEDIATELY)
	assert_lte(
		frames.size(),
		3
	)
	var drained: Callable = func() -> bool:
		return not queue.is_processing
	await wait_until(drained, 0.8)
	assert_eq(
		frames.size(),
		12
	)
	for frame: int in frames:
		assert_lte(
			frames.count(frame),
			3
		)
	assert_true(first.cancel())


func test_manual_skip_uses_the_captured_budget_and_true_stop_time_even_in_a_slow_cancel_hook() -> void:
	for timing: String in [
		"before",
		"after",
		"missing",
	]:
		var queue: GFActionQueueSystem = GFActionQueueSystem.new()
		var controller: ControlledWriter = ControlledWriter.new()
		var source: GFActionExecution = GFActionExecution.new(controller)
		var order: Array = []
		var step: GFActionStep = GFActionStep.new(_returning(source))
		step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
		step.fallback_action = OrderAction.new(order, "fallback")
		step.timeout_seconds = 5.0
		step.recovery_timeout_seconds = 0.06
		step.use_real_time = true
		var settled: Array[GFActionExecution] = []
		var record: Callable = func(definition: Object, result: GFActionExecution) -> void:
			if definition == step:
				settled.append(result)
		var _listening: int = queue.step_settled.connect(record)
		controller.on_control = func(operation: StringName) -> void:
			if operation == &"cancel":
				if timing == "before":
					source.confirm_writes_stopped()
				OS.delay_msec(100)
				if timing == "after":
					source.confirm_writes_stopped()
		queue.enqueue(step)
		queue.enqueue(OrderAction.new(order, "tail"))
		step.recovery_timeout_seconds = 5.0
		queue.skip_current_action()
		assert_eq(
			settled.size(),
			1
		)
		if settled.size() == 1:
			var result: GFActionExecution = settled[0]
			match timing:
				"before":
					assert_true(result.is_cancelled())
					assert_eq(
						order,
						["tail"]
					)
				"after":
					assert_eq(
						result.get_error(),
						"writer_stop_timeout"
					)
					assert_eq(order, [])
				"missing":
					assert_eq(
						result.get_error(),
						"writer_still_active"
					)
					assert_false(result.has_stopped_writing())
					source.confirm_writes_stopped()
					assert_true(result.has_stopped_writing())
					assert_eq(order, [])
		assert_eq(controller.cancel_count, 1)
		controller.on_control = Callable()
		assert_true(source.cancel())
		queue.dispose()


func test_manual_skip_obeys_the_steps_game_or_real_clock() -> void:
	for real_clock: bool in [false, true]:
		var queue: GFActionQueueSystem = GFActionQueueSystem.new()
		var source: GFActionExecution = GFActionExecution.new()
		var step: GFActionStep = GFActionStep.new(_returning(source))
		step.use_real_time = real_clock
		step.recovery_timeout_seconds = 0.05
		queue.enqueue(step)
		var previous_pause: bool = get_tree().paused
		get_tree().paused = true
		queue.skip_current_action()
		OS.delay_msec(90)
		source.confirm_writes_stopped()
		await get_tree().process_frame
		await get_tree().process_frame
		get_tree().paused = previous_pause
		var result: GFActionExecution = queue.get_last_step_result()
		assert_not_null(result)
		if result != null:
			if real_clock:
				assert_eq(
					result.get_error(),
					"writer_stop_timeout"
				)
			else:
				assert_eq(
					result.get_cancel_reason(),
					&"skipped"
				)
		assert_true(source.cancel())
		queue.dispose()


func test_manual_skip_wait_cannot_publish_over_a_replacement_queue() -> void:
	var queue: GFActionQueueSystem = _system
	var source: GFActionExecution = GFActionExecution.new()
	var order: Array = []
	var reports: Array[Object] = []
	var record: Callable = func(definition: Object, _result: GFActionExecution) -> void:
		reports.append(definition)
	var _listening: int = queue.step_settled.connect(record)
	var replacement: OrderAction = OrderAction.new(order, "replacement")
	queue.enqueue(_returning(source))
	queue.enqueue(OrderAction.new(order, "old tail"))
	queue.skip_current_action()
	queue.clear_queue(true)
	queue.enqueue(replacement)
	source.confirm_writes_stopped()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(
		reports,
		[replacement]
	)
	assert_eq(
		order,
		["replacement"]
	)
	assert_true(source.cancel())


func test_debug_snapshot_reports_queue_and_named_queue_state() -> void:
	_set_queue_processing(_system, true)
	_enqueue(
		_system,
		OrderAction.new([], "A")
	)
	var named_queue: Object = _get_named_queue(_system, &"named")
	_set_queue_processing(named_queue, true)
	_enqueue_to(
		_system,
		&"named",
		OrderAction.new([], "B")
	)

	var snapshot: Dictionary = _get_debug_snapshot(_system)
	var named_queues: Dictionary = GFVariantData.get_option_dictionary(snapshot, "named_queues")
	var named_snapshot: Dictionary = GFVariantData.get_option_dictionary(named_queues, &"named")

	assert_eq(
		GFVariantData.get_option_int(snapshot, "queued_count"),
		1,
		"快照应报告主队列待执行数量。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "named_queue_count"),
		1,
		"快照应报告命名队列数量。"
	)
	assert_eq(
		GFVariantData.get_option_int(named_snapshot, "queued_count"),
		1,
		"命名队列快照应报告自身待执行数量。"
	)


func test_debug_snapshot_bounds_named_queue_expansion() -> void:
	_system.set(&"max_debug_named_queue_entries", 1)
	var _first_queue: Object = _get_named_queue(_system, &"first")
	var _second_queue: Object = _get_named_queue(_system, &"second")

	var snapshot: Dictionary = _get_debug_snapshot(_system)
	var named_snapshots: Dictionary = GFVariantData.get_option_dictionary(snapshot, "named_queues")

	assert_eq(
		GFVariantData.get_option_int(snapshot, "named_queue_count"),
		2,
		"总数应保留真实命名队列数量。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "named_queue_snapshot_count"),
		1,
		"快照展开数应受预算约束。"
	)
	assert_true(
		GFVariantData.get_option_bool(snapshot, "named_queues_truncated"),
		"截断时应显式标记。"
	)
	assert_eq(
		named_snapshots.size(),
		1,
		"诊断预算不能只在编码后截断。"
	)


func test_tween_action_step_reports_invalid_property() -> void:
	var node: Node2D = Node2D.new()
	add_child_autofree(node)
	var step: GFTweenActionStep = GFTweenActionStep.new()
	step.property_name = ^"missing_property"
	step.target_value = Vector2.ONE

	assert_false(
		step.can_apply_to(node),
		"不存在的属性不应通过配置校验。"
	)
	assert_true(
		step.get_validation_error(node).contains("Property not found"),
		"校验错误应指出缺失属性。"
	)


# --- 私有/辅助方法 ---

func _new_action_queue(init_queue: bool) -> Object:
	var script: Script = _load_script(GF_ACTION_QUEUE_SYSTEM_PATH)
	if script == null:
		return null

	var queue: Object = _get_object_value(script.call(&"new"))
	if queue != null and init_queue:
		_call_object(queue, &"init")
	return queue


func _new_interceptor_fixtures() -> Object:
	var script: Script = _load_script(ACTION_QUEUE_INTERCEPTOR_FIXTURES_PATH)
	if script == null:
		return null
	return _get_object_value(script.call(&"new"))


func _load_script(script_path: String) -> Script:
	var resource: Resource = ResourceLoader.load(
		script_path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	if resource is Script:
		var script: Script = resource
		return script
	return null


func _call_object(
	target: Object,
	method_name: StringName,
	arguments: Array = []
) -> Variant:
	if target == null or not target.has_method(method_name):
		return null
	return target.callv(method_name, arguments)


func _read_object_property(target: Object, property_name: StringName) -> Variant:
	if target == null:
		return null
	return target.call(&"get", property_name)


func _set_queue_processing(queue: Object, processing_active: bool) -> void:
	if queue != null:
		queue.set(&"is_processing", processing_active)


func _is_queue_processing(queue: Object) -> bool:
	return GFVariantData.to_bool(_read_object_property(queue, &"is_processing"))


func _enqueue(queue: Object, action: Object) -> void:
	var _result: Variant = _call_object(
		queue,
		&"enqueue",
		[action]
	)


func _enqueue_after_start(queue: Object, action: Object) -> void:
	var _result: Variant = _call_object(
		queue,
		&"enqueue",
		[
			GFActionStep.after_start(
				action,
				GFActionExecutionOwner.new()
			),
		]
	)


func _enqueue_parallel(queue: Object, actions: Array) -> void:
	var _result: Variant = _call_object(
		queue,
		&"enqueue_parallel",
		[actions]
	)


func _enqueue_to(
	queue: Object,
	queue_name: StringName,
	action: Object
) -> void:
	var _result: Variant = _call_object(
		queue,
		&"enqueue_to",
		[queue_name, action]
	)


func _push_front(queue: Object, action: Object) -> void:
	var _result: Variant = _call_object(
		queue,
		&"push_front",
		[action]
	)


func _push_front_parallel(queue: Object, actions: Array) -> void:
	var _result: Variant = _call_object(
		queue,
		&"push_front_parallel",
		[actions]
	)


func _clear_queue(queue: Object, stop_current: bool = false) -> void:
	var _result: Variant = _call_object(
		queue,
		&"clear_queue",
		[stop_current]
	)


func _dispose_queue(queue: Object) -> void:
	var _result: Variant = _call_object(queue, &"dispose")


func _try_start_processing(queue: Object) -> void:
	var _result: Variant = _call_object(queue, &"_try_start_processing")


func _tick_queue(queue: Object, delta: float) -> void:
	var _result: Variant = _call_object(
		queue,
		&"tick",
		[delta]
	)


func _skip_current_action(queue: Object) -> void:
	var _result: Variant = _call_object(queue, &"skip_current_action")


func _finish_current_action(queue: Object) -> void:
	var _result: Variant = _call_object(queue, &"finish_current_action")


func _pause_current_action(queue: Object) -> bool:
	return GFVariantData.to_bool(_call_object(queue, &"pause_current_action"))


func _resume_current_action(queue: Object) -> bool:
	return GFVariantData.to_bool(_call_object(queue, &"resume_current_action"))


func _get_current_action(queue: Object) -> Object:
	return _get_object_value(_call_object(queue, &"get_current_action"))


func _get_named_queue(queue: Object, queue_name: StringName) -> Object:
	return _get_object_value(
		_call_object(
			queue,
			&"get_named_queue",
			[queue_name]
		)
	)


func _get_linked_queue(
	queue: Object,
	queue_name: StringName,
	linked_node: Node
) -> Object:
	return _get_object_value(
		_call_object(
			queue,
			&"get_linked_queue",
			[queue_name, linked_node]
		)
	)


func _get_debug_snapshot(queue: Object) -> Dictionary:
	var value: Variant = _call_object(queue, &"get_debug_snapshot")
	if value is Dictionary:
		var snapshot: Dictionary = value
		return snapshot
	return {}


func _inject_dependencies(target: Object, architecture: GFArchitecture) -> void:
	var _result: Variant = _call_object(
		target,
		&"inject_dependencies",
		[architecture]
	)


func _add_interceptor(queue: Object, interceptor: Object) -> void:
	var _result: Variant = _call_object(
		queue,
		&"add_interceptor",
		[interceptor]
	)


func _make_rewrite_interceptor(order_list: Array) -> Object:
	return _get_object_value(
		_call_object(
			_interceptor_fixtures,
			&"make_rewrite_interceptor",
			[order_list]
		)
	)


func _make_priority_interceptor(
	order_list: Array,
	label: String,
	priority: int
) -> Object:
	return _get_object_value(
		_call_object(
			_interceptor_fixtures,
			&"make_priority_interceptor",
			[
				order_list,
				label,
				priority,
			]
		)
	)


func _make_stop_after_interceptor() -> Object:
	return _get_object_value(_call_object(_interceptor_fixtures, &"make_stop_after_interceptor"))


func _make_replace_with_injected_interceptor(replacement: Object) -> Object:
	return _get_object_value(
		_call_object(
			_interceptor_fixtures,
			&"make_replace_with_injected_interceptor",
			[replacement]
		)
	)


func _make_observe_injected_replacement_interceptor() -> Object:
	return _get_object_value(_call_object(_interceptor_fixtures, &"make_observe_injected_replacement_interceptor"))


func _get_observed_architecture(observer: Object) -> GFArchitecture:
	var value: Variant = _read_object_property(observer, &"observed_architecture")
	if value is GFArchitecture:
		var architecture: GFArchitecture = value
		return architecture
	return null


func _get_object_value(value: Variant) -> Object:
	if value is Object:
		var object: Object = value
		return object
	return null


func test_start_that_replaces_queue_cleans_returned_handle_exactly_once() -> void:
	var writer: ControlledWriter = ControlledWriter.new()
	var old: GFActionExecution = GFActionExecution.new(writer)
	var events: Array = []
	var replaces: GFCallableAction = GFCallableAction.new(
		func() -> GFActionExecution:
			_clear_queue(_system, true)
			_enqueue(
				_system,
				OrderAction.new(events, "new")
			)
			return old
	)
	_enqueue(_system, replaces)
	await get_tree().process_frame
	assert_eq(
		events,
		["new"]
	)
	assert_eq(writer.cancel_count, 1)
	var _late: bool = old.succeed()
	await get_tree().process_frame
	assert_eq(
		events,
		["new"]
	)
	assert_eq(writer.cancel_count, 1)


func test_group_control_stops_when_a_child_cancels_the_group() -> void:
	for operation: StringName in [
		&"pause",
		&"resume",
		&"finish",
	]:
		var first_control: ControlledWriter = ControlledWriter.new()
		var second_control: ControlledWriter = ControlledWriter.new()
		var first: GFActionExecution = GFActionExecution.new(first_control)
		var second: GFActionExecution = GFActionExecution.new(second_control)
		var group: GFVisualActionGroup = GFAction.parallel([_returning(first), _returning(second)])
		var run: GFActionExecution = group.execute()
		await get_tree().process_frame
		if operation == &"resume":
			run.request_pause()
		second_control.controls.clear()
		var target: Node2D = add_child_autofree(Node2D.new())
		var cleanup: Tween = target.create_tween()
		cleanup.pause()
		var _move: PropertyTweener = cleanup.tween_property(
			target,
			^"position:x",
			10.0,
			0.025
		)
		var _end: CallbackTweener = cleanup.tween_callback(second.cancel)
		second_control.on_control = func(command: StringName) -> void:
			if command == &"cancel":
				cleanup.play()
			elif command == &"pause":
				cleanup.pause()
		first_control.on_control = func(command: StringName) -> void:
			if command == operation:
				run.request_cancel()
			elif command == &"cancel":
				var _stopped: bool = first.cancel()
		match operation:
			&"pause":
				run.request_pause()
			&"resume":
				run.request_resume()
			&"finish":
				run.request_finish()
		assert_true(run.is_cancelled())
		assert_false(run.has_stopped_writing())
		assert_eq(
			second_control.controls,
			[&"cancel"],
			str(operation)
		)
		await wait_until(run.has_stopped_writing, 0.5)
		assert_true(run.has_stopped_writing())
		assert_eq(target.position.x, 10.0)
		first_control.on_control = Callable()
		second_control.on_control = Callable()
		cleanup.kill()
		if second.is_pending():
			var _stopped: bool = second.cancel()


func test_finishing_a_race_leaves_transferred_branches_under_their_owner() -> void:
	for trigger: String in [
		"direct",
		"nested",
		"paused",
	]:
		var first_control: ControlledWriter = ControlledWriter.new()
		var second_control: ControlledWriter = ControlledWriter.new()
		var first: GFActionExecution = GFActionExecution.new(first_control)
		var second: GFActionExecution = GFActionExecution.new(second_control)
		first_control.on_control = func(operation: StringName) -> void:
			if operation == &"finish":
				var _done: bool = first.succeed()
		var branch_owner: GFActionExecutionOwner = GFActionExecutionOwner.new()
		var race: GFActionExecution = GFAction.race(
			[_returning(first), _returning(second)],
			branch_owner
		).execute()
		await get_tree().process_frame
		match trigger:
			"direct":
				race.request_finish()
			"nested":
				var notifier: GFActionExecution = GFActionExecution.new()
				var _connected: Error = notifier.succeeded.connect(
					func(_value: Variant, _metadata: Dictionary) -> void:
						race.request_finish()
				) as Error
				var _done: bool = notifier.succeed()
			"paused":
				race.request_pause()
				assert_true(first.succeed())
				second_control.controls.clear()
				race.request_finish()
		assert_true(race.is_successful())
		assert_eq(
			branch_owner.get_pending_count(),
			1
		)
		assert_eq(second_control.controls, [])
		branch_owner.close()
		second.request_pause()
		second.request_resume()
		second.request_finish()
		assert_eq(
			second_control.controls,
			[&"cancel"]
		)
		assert_true(second.cancel())
		first_control.on_control = Callable()


func test_detached_queue_retains_cancelled_writer_until_it_stops() -> void:
	for operation: String in [
		"clear",
		"skip",
		"skip_immediately",
		"dispose",
		"reinit",
	]:
		var queue: GFActionQueueSystem = GFActionQueueSystem.new()
		queue.init()
		var action: DelayedCancellationAction = DelayedCancellationAction.new()
		queue.enqueue(action)
		var original: WeakRef = action.execution_ref
		match operation:
			"clear":
				queue.clear_queue(true)
			"skip":
				queue.skip_current_action()
			"skip_immediately":
				queue.skip_current_action(GFActionQueueSystem.SkipPolicy.ADVANCE_IMMEDIATELY)
			"dispose":
				queue.dispose()
				queue = null
			"reinit":
				queue.init()
		await get_tree().process_frame
		await get_tree().process_frame
		assert_true(
			is_instance_valid(original.get_ref()),
			operation
		)
		var retry: GFActionExecution = action.execute()
		assert_eq(
			retry.get_error(),
			"previous_execution_active",
			operation
		)
		assert_eq(
			action.starts,
			1,
			operation
		)
		assert_eq(
			action.cancellations,
			1,
			operation
		)
		action.stop_writing(operation.begins_with("skip"))
		retry = null
		await get_tree().process_frame
		await get_tree().process_frame
		assert_false(
			is_instance_valid(original.get_ref()),
			operation
		)
		var next: GFActionExecution = action.execute()
		assert_true(
			next.is_pending(),
			operation
		)
		action.stop_writing()
		if queue != null:
			queue.dispose()


func test_terminal_group_identity_survives_until_its_last_writer_stops() -> void:
	var first: GFActionExecution = GFActionExecution.new()
	var last: GFActionExecution = GFActionExecution.new()
	var inner: GFActionExecution = GFActionExecution.new()
	inner.track_writer(first)
	var outer: GFActionExecution = GFActionExecution.new()
	outer.track_writer(inner)
	outer.track_writer(last)
	var identity: WeakRef = weakref(outer)
	assert_true(inner.succeed())
	assert_true(outer.succeed())
	assert_false(outer.has_stopped_writing())
	inner = null
	outer = null
	first.confirm_writes_stopped()
	await get_tree().process_frame
	assert_true(is_instance_valid(identity.get_ref()))
	last.confirm_writes_stopped()
	await get_tree().process_frame
	assert_false(is_instance_valid(identity.get_ref()))


func test_after_start_closed_owner_checks_each_start_boundary() -> void:
	for close_at: String in [
		"before",
		"inject",
		"check",
		"execute",
	]:
		var playback: GFActionExecutionOwner = GFActionExecutionOwner.new()
		var action: DelayedCancellationAction = DelayedCancellationAction.new()
		match close_at:
			"before":
				playback.close()
			"inject":
				action.on_inject = playback.close
			"check":
				action.on_check = playback.close
			"execute":
				action.on_start = playback.close
		var queue: GFActionQueueSystem = GFActionQueueSystem.new()
		queue.init()
		queue.enqueue(GFActionStep.after_start(action, playback))
		var result: GFActionExecution = queue.get_last_step_result()
		assert_eq(
			result.get_error(),
			"owner_closed",
			close_at
		)
		queue.dispose()
		queue = null
		await get_tree().process_frame
		await get_tree().process_frame
		assert_eq(
			action.injections,
			int(close_at != "before"),
			close_at
		)
		assert_eq(
			action.starts,
			int(close_at == "execute"),
			close_at
		)
		if close_at == "execute":
			assert_true(is_instance_valid(action.execution_ref.get_ref()))
			assert_eq(action.cancellations, 1)
			assert_eq(
				action.execute().get_error(),
				"previous_execution_active"
			)
		action.stop_writing()
		if close_at == "execute":
			await get_tree().process_frame
			await get_tree().process_frame
			assert_false(is_instance_valid(action.execution_ref.get_ref()))
	var immediate_calls: Array = []
	var closed: GFActionExecutionOwner = GFActionExecutionOwner.new()
	closed.close()
	var step: GFActionStep = GFActionStep.after_start(
		OrderAction.new(immediate_calls, "ran"),
		closed
	)
	var rejected: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	assert_eq(
		rejected.get_error(),
		"owner_closed"
	)
	assert_eq(immediate_calls, [])


func test_step_uses_the_owner_from_before_injection() -> void:
	for entry: String in [
		"queue",
		"group",
		"same_candidate",
		"replacement",
	]:
		var original: GFActionExecutionOwner = GFActionExecutionOwner.new()
		var replacement: GFActionExecutionOwner = GFActionExecutionOwner.new()
		var action: DelayedCancellationAction = DelayedCancellationAction.new()
		var step: GFActionStep = GFActionStep.after_start(action, original)
		action.on_inject = func() -> void:
			original.close()
			step.owner = replacement
		var result: GFActionExecution
		if entry == "group":
			result = GFAction.race([step]).execute()
			await result.wait()
		else:
			var queue: GFActionQueueSystem = GFActionQueueSystem.new()
			queue.init()
			if entry in ["same_candidate", "replacement"]:
				_add_interceptor(
					queue,
					_make_replace_with_injected_interceptor(step)
				)
			var initial_action: Object = step
			if entry == "replacement":
				initial_action = OrderAction.new([], "replaced")
			queue.enqueue(initial_action)
			result = queue.get_last_step_result()
			queue.dispose()
		assert_eq(
			action.injections,
			1,
			entry
		)
		assert_eq(
			result.get_error(),
			"owner_closed"
		)
		assert_eq(action.starts, 0)
		assert_eq(
			replacement.get_pending_count(),
			0
		)
		action.on_inject = Callable()
		action.stop_writing()
		replacement.close()


func test_race_settles_before_the_next_launch_batch_or_outer_deadline() -> void:
	for policy: GFVisualActionGroup.ParallelCompletionPolicy in [GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED, GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS]:
		var starts: Array = []
		var branches: Array = []
		if policy == GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS:
			branches.append(_returning(GFActionExecution.failure("early failure")))
		var start_winner: Callable = func() -> GFActionExecution:
			var winner: GFActionExecution = GFActionExecution.new()
			var _settled: bool = winner.succeed("winner")
			return winner
		branches.append(GFCallableAction.new(start_winner))
		for index: int in 300:
			branches.append(
				OrderAction.new(
					starts,
					str(index)
				)
			)
		var step: GFActionStep = GFActionStep.new(
			GFAction.race(
				branches,
				null,
				policy
			)
		)
		step.timeout_seconds = 1.0
		step.use_real_time = true
		var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
		await get_tree().process_frame
		assert_true(
			result.is_successful(),
			"首批赢家应在本帧交给外层步骤"
		)
		var started_before_yield: int = starts.size()
		assert_lt(started_before_yield, 300)
		await get_tree().process_frame
		assert_eq(
			starts.size(),
			started_before_yield
		)
		assert_eq(
			str(result.get_result()),
			"winner"
		)


func test_race_settles_between_batches_and_first_success_can_reach_a_later_batch() -> void:
	for between_frames: bool in [true, false]:
		var first: GFActionExecution = GFActionExecution.new()
		var branches: Array = [_returning(first)]
		var miss: Callable = func() -> GFActionExecution:
			return GFActionExecution.failure("miss")
		for _i: int in 299:
			branches.append(GFCallableAction.new(miss))
		var tail: UnconditionalObjectAction = UnconditionalObjectAction.new()
		branches.append(tail)
		var race: GFActionExecution = GFAction.race(
			branches,
			null,
			GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS
		).execute()
		await get_tree().process_frame
		assert_true(race.is_pending())
		if between_frames:
			assert_true(first.succeed("between frames"))
			assert_true(race.is_successful())
		else:
			assert_true(first.fail("miss"))
			assert_true(race.is_pending())
		await race.wait()
		await get_tree().process_frame
		assert_eq(
			tail.executions,
			0 if between_frames else 1
		)
		assert_true(race.is_successful())


func test_race_tail_waits_for_losing_tween_to_give_up_the_target() -> void:
	var target: Node2D = add_child_autofree(Node2D.new())
	var control: ControlledWriter = ControlledWriter.new()
	var loser: GFActionExecution = GFActionExecution.new(control)
	var winner: GFActionExecution = GFActionExecution.new()
	var cleanup: Tween = target.create_tween()
	cleanup.pause()
	var _move: PropertyTweener = cleanup.tween_property(
		target,
		^"position:x",
		42.0,
		0.08
	)
	var _release: CallbackTweener = cleanup.tween_callback(loser.confirm_writes_stopped)
	var observations: Array[bool] = []
	_enqueue(
		_system,
		GFAction.race([_returning(loser), _returning(winner)])
	)
	var write_tail: Callable = func() -> void:
		observations.append(loser.has_stopped_writing())
		target.position.x = -999.0
	_enqueue(
		_system,
		GFAction.callback(write_tail)
	)
	await get_tree().process_frame
	assert_true(winner.succeed("winner"))
	for frame: int in 3:
		await get_tree().process_frame
	assert_eq(control.cancel_count, 1)
	assert_eq(observations, [])
	cleanup.play()
	await wait_until(loser.has_stopped_writing, 1.0)
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0
	)
	assert_eq(control.cancel_count, 1)
	assert_eq(
		observations,
		[true]
	)
	assert_eq(target.position.x, -999.0)
	assert_true(loser.is_pending())
	assert_true(loser.cancel())


func test_race_winner_meets_outer_deadline_even_when_retiring_a_sibling_is_slow() -> void:
	var winner: GFActionExecution = GFActionExecution.new()
	var controller: ControlledWriter = ControlledWriter.new()
	var loser: GFActionExecution = GFActionExecution.new(controller)
	var race: GFActionExecution = GFAction.race([_returning(winner), _returning(loser)]).execute()
	await get_tree().process_frame
	var step: GFActionStep = GFActionStep.new(_returning(race))
	step.timeout_seconds = 0.05
	step.use_real_time = true
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	controller.on_control = func(operation: StringName) -> void:
		if operation == &"cancel":
			OS.delay_msec(80)
			result.request_pause()
			result.request_resume()
	assert_true(winner.succeed("on time"))
	assert_true(race.is_successful())
	assert_true(result.is_pending())
	loser.confirm_writes_stopped()
	await result.wait()
	assert_true(result.is_successful())
	assert_eq(
		str(result.get_result()),
		"on time"
	)
	assert_eq(
		race.get_effective_completion_ticks_usec(),
		winner.get_completed_ticks_usec()
	)
	assert_eq(controller.cancel_count, 1)
	assert_true(loser.cancel())


func test_race_handoff_deadline_uses_ack_time_and_never_runs_a_fallback_over_a_writer() -> void:
	for timing: String in [
		"before",
		"after",
		"missing",
	]:
		var writer: GFActionExecution = GFActionExecution.new()
		var winner: GFActionExecution = GFActionExecution.new()
		var race: GFActionExecution = GFAction.race([_returning(writer), _returning(winner)]).execute()
		await get_tree().process_frame
		var step: GFActionStep = GFActionStep.new(_returning(race))
		step.use_real_time = true
		step.timeout_seconds = 5.0
		step.recovery_timeout_seconds = 0.06
		step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
		var calls: Array = []
		step.fallback_action = OrderAction.new(calls, "fallback")
		var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
		assert_true(winner.succeed("won"))
		assert_true(race.is_successful())
		assert_true(result.is_pending())
		if timing == "before":
			writer.confirm_writes_stopped()
		OS.delay_msec(85)
		if timing == "after":
			writer.confirm_writes_stopped()
		await get_tree().process_frame
		await get_tree().process_frame
		assert_eq(calls, [])
		assert_true(race.is_successful())
		if timing == "before":
			assert_true(result.is_successful())
			assert_eq(
				str(result.get_result()),
				"won"
			)
		else:
			assert_eq(
				result.get_error(),
				"writer_still_active" if timing == "missing" else "writer_stop_timeout"
			)
			assert_eq(
				GFVariantData.get_option_string_name(
					result.get_metadata(),
					"handoff"
				),
				&"timed_out"
			)
			assert_false(GF_ACTION_PROTOCOL.allows_advance(result))
		assert_true(writer.cancel())


func test_race_serial_handoff_excludes_only_a_branch_its_owner_really_adopts() -> void:
	for open: bool in [false, true]:
		var branch_owner: GFActionExecutionOwner = GFActionExecutionOwner.new()
		if not open:
			branch_owner.close()
		var loser: GFActionExecution = GFActionExecution.new()
		var winner: GFActionExecution = GFActionExecution.new()
		var raw: GFActionExecution = GFAction.race(
			[_returning(loser), _returning(winner)],
			branch_owner
		).execute()
		await get_tree().process_frame
		var calls: Array = []
		_enqueue(
			_system,
			_returning(raw)
		)
		_enqueue(
			_system,
			OrderAction.new(calls, "tail")
		)
		assert_true(winner.succeed())
		for frame: int in 3:
			await get_tree().process_frame
		assert_true(raw.is_successful())
		assert_false(raw.has_stopped_writing())
		assert_eq(
			loser.is_cancellation_requested(),
			not open
		)
		assert_eq(
			calls,
			["tail"] if open else []
		)
		var handoff_usec: int = raw.get_writes_stopped_ticks_usec(true)
		branch_owner.close()
		loser.confirm_writes_stopped()
		for frame: int in 3:
			await get_tree().process_frame
		assert_eq(
			calls,
			["tail"]
		)
		if open:
			assert_gte(handoff_usec, 0)
			assert_eq(
				raw.get_writes_stopped_ticks_usec(true),
				handoff_usec
			)
			assert_gt(
				raw.get_writes_stopped_ticks_usec(),
				handoff_usec
			)
		assert_true(loser.cancel())


func test_nested_race_keeps_early_winner_and_waits_before_the_next_sequence_step() -> void:
	var writer: GFActionExecution = GFActionExecution.new()
	var winner: GFActionExecution = GFActionExecution.new()
	var later: GFActionExecution = GFActionExecution.new()
	var nested: GFVisualActionGroup = GFAction.race([_returning(writer), _returning(winner)])
	var outer: GFActionExecution = GFAction.race([nested, _returning(later)]).execute()
	var calls: Array = []
	var sequence: GFActionExecution = GFAction.sequence([_returning(outer), OrderAction.new(calls, "tail")]).execute()
	for frame: int in 3:
		await get_tree().process_frame
	assert_true(winner.succeed("earliest"))
	assert_true(outer.is_successful())
	assert_eq(
		str(outer.get_result()),
		"earliest"
	)
	assert_true(later.cancel())
	for frame: int in 3:
		await get_tree().process_frame
	assert_true(sequence.is_pending())
	assert_eq(calls, [])
	writer.confirm_writes_stopped()
	await wait_until(sequence.is_completed, 1.0)
	assert_true(sequence.is_successful())
	assert_eq(
		calls,
		["tail"]
	)
	assert_true(writer.cancel())


func test_first_success_joins_writers_of_a_loser_that_already_reported_failure() -> void:
	var writing: GFActionExecution = GFActionExecution.new()
	var failed: GFActionExecution = GFActionExecution.new()
	failed.track_writer(writing)
	assert_true(failed.fail("branch_failed"))
	var success: GFActionExecution = GFActionExecution.new()
	var race: GFVisualActionGroup = GFAction.race(
		[_returning(failed), _returning(success)],
		null,
		GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS
	)
	var calls: Array = []
	_enqueue(_system, race)
	_enqueue(
		_system,
		OrderAction.new(calls, "tail")
	)
	await get_tree().process_frame
	assert_true(success.succeed())
	for frame: int in 3:
		await get_tree().process_frame
	assert_eq(calls, [])
	writing.confirm_writes_stopped()
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0
	)
	assert_eq(
		calls,
		["tail"]
	)
	assert_true(writing.cancel())


func test_failed_and_cancelled_races_hold_queue_drained_until_the_writer_stops() -> void:
	var queue: GFActionQueueSystem = _system
	for outcome: String in [
		"failure",
		"cancellation",
		"all_failed",
	]:
		var writer: GFActionExecution = GFActionExecution.new()
		var first: GFActionExecution = GFActionExecution.new()
		var other: GFActionExecution = GFActionExecution.new()
		var policy: GFVisualActionGroup.ParallelCompletionPolicy = GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED
		if outcome == "all_failed":
			policy = GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS
			first.track_writer(writer)
		else:
			other = writer
		var race: GFActionExecution = GFAction.race(
			[_returning(first), _returning(other)],
			null,
			policy
		).execute()
		await get_tree().process_frame
		var calls: Array = []
		var on_drained: Callable = func() -> void:
			calls.append("drained")
		var _connected: int = queue.queue_drained.connect(on_drained, CONNECT_ONE_SHOT)
		queue.enqueue(_returning(race))
		queue.enqueue(OrderAction.new(calls, "tail"))
		if outcome == "cancellation":
			assert_true(first.cancel(&"withdrawn"))
			assert_true(race.is_cancelled())
		else:
			assert_true(first.fail("branch_failed"))
			if outcome == "all_failed":
				assert_true(other.fail("other_failed"))
			assert_true(race.is_failed())
		for frame: int in 3:
			await get_tree().process_frame
		assert_eq(calls, [])
		writer.confirm_writes_stopped()
		var was_drained: Callable = func() -> bool:
			return not calls.is_empty()
		await wait_until(was_drained, 0.5)
		assert_eq(
			calls,
			["drained"]
		)
		var result: GFActionExecution = queue.get_last_step_result()
		if outcome == "cancellation":
			assert_eq(
				result.get_cancel_reason(),
				race.get_cancel_reason()
			)
		else:
			assert_eq(
				result.get_error(),
				race.get_error()
			)
		assert_true(writer.cancel())


func test_early_physical_stop_counts_when_the_owner_returns_after_the_handoff_deadline() -> void:
	var branch_owner: SlowAdoptingOwner = SlowAdoptingOwner.new()
	var control: ControlledWriter = ControlledWriter.new()
	var writer: GFActionExecution = GFActionExecution.new(control)
	branch_owner.after_cancel = writer.confirm_writes_stopped
	var winner: GFActionExecution = GFActionExecution.new()
	var race: GFVisualActionGroup = GFAction.race(
		[_returning(writer), _returning(winner)],
		branch_owner
	)
	var step: GFActionStep = GFActionStep.new(race)
	step.recovery_timeout_seconds = 0.05
	step.use_real_time = true
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	await get_tree().process_frame
	assert_true(winner.succeed("on time"))
	await wait_until(result.is_completed, 0.5)
	assert_true(result.is_successful())
	assert_eq(
		str(result.get_result()),
		"on time"
	)
	assert_true(writer.has_stopped_writing())
	assert_true(writer.cancel())
	assert_eq(control.cancel_count, 1)


func test_direct_race_cancellation_waits_for_registered_and_starting_writers() -> void:
	for during_start: bool in [false, true]:
		var writer: GFActionExecution = GFActionExecution.new()
		var group: GFVisualActionGroup = GFAction.race([])
		var start: Callable = func() -> GFActionExecution:
			if during_start:
				group.cancel()
			return writer
		group.actions = [GFCallableAction.new(start)]
		var raw: GFActionExecution = group.execute()
		var result: GFActionExecution = GF_ACTION_PROTOCOL.start(
			GFActionStep.new(_returning(raw)),
			null
		)
		await get_tree().process_frame
		if not during_start:
			group.cancel()
		assert_true(raw.is_cancelled())
		assert_true(writer.is_cancellation_requested())
		assert_true(result.is_pending())
		writer.confirm_writes_stopped()
		await wait_until(result.is_completed, 0.5)
		assert_true(result.is_cancelled())
		assert_eq(
			result.get_cancel_reason(),
			raw.get_cancel_reason()
		)
		assert_true(writer.cancel())
		group.actions.clear()


func test_parallel_transmits_a_nested_race_handoff_to_the_next_serial_step() -> void:
	var writer: GFActionExecution = GFActionExecution.new()
	var winner: GFActionExecution = GFActionExecution.new()
	var other: GFActionExecution = GFActionExecution.new()
	var inner: GFVisualActionGroup = GFAction.race([_returning(writer), _returning(winner)])
	var group: GFVisualActionGroup = GFAction.parallel([inner])
	var outer: GFActionExecution = GFAction.race([group, _returning(other)]).execute()
	var calls: Array = []
	var sequence: GFActionExecution = GFAction.sequence([_returning(outer), OrderAction.new(calls, "tail")]).execute()
	for frame: int in 3:
		await get_tree().process_frame
	assert_true(winner.succeed())
	assert_true(outer.is_successful())
	assert_true(other.is_cancellation_requested())
	assert_true(other.cancel())
	await get_tree().process_frame
	assert_eq(calls, [])
	writer.confirm_writes_stopped()
	await wait_until(sequence.is_completed, 0.5)
	assert_true(sequence.is_successful())
	assert_eq(
		calls,
		["tail"]
	)
	assert_true(writer.cancel())


func test_ordinary_wait_rejects_nonpositive_and_nonfinite_recovery_budgets_before_start() -> void:
	var queue: GFActionQueueSystem = _system
	var calls: Array = []
	for budget: float in [
		0.0,
		-1.0,
		INF,
		NAN,
	]:
		var step: GFActionStep = GFActionStep.new(OrderAction.new(calls, "started"))
		step.recovery_timeout_seconds = budget
		queue.enqueue(step)
		await get_tree().process_frame
		assert_eq(
			queue.get_last_step_result().get_error(),
			"invalid_recovery_timeout"
		)
	assert_eq(calls, [])


func test_joining_an_already_settled_race_starts_the_callers_own_handoff_budget() -> void:
	var writer: GFActionExecution = GFActionExecution.new()
	var winner: GFActionExecution = GFActionExecution.new()
	var race: GFActionExecution = GFAction.race([_returning(writer), _returning(winner)]).execute()
	await get_tree().process_frame
	assert_true(winner.succeed("won"))
	OS.delay_msec(50)
	var step: GFActionStep = GFActionStep.new(_returning(race))
	step.use_real_time = true
	step.recovery_timeout_seconds = 0.03
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	assert_true(result.is_pending())
	writer.confirm_writes_stopped()
	await wait_until(result.is_completed, 0.5)
	assert_true(result.is_successful())
	assert_true(writer.cancel())


func test_paused_race_handoff_resumes_with_its_remaining_budget() -> void:
	var loser: GFActionExecution = GFActionExecution.new()
	var winner: GFActionExecution = GFActionExecution.new()
	var step: GFActionStep = GFActionStep.new(GFAction.race([_returning(loser), _returning(winner)]))
	step.use_real_time = true
	step.recovery_timeout_seconds = 0.05
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	await get_tree().process_frame
	assert_true(winner.succeed())
	result.request_pause()
	OS.delay_msec(80)
	loser.confirm_writes_stopped()
	await get_tree().process_frame
	assert_true(result.is_pending())
	result.request_resume()
	await wait_until(result.is_completed, 0.5)
	assert_true(result.is_successful())
	assert_true(loser.cancel())


func test_late_race_winner_cannot_supply_the_handoff_of_an_unrelated_fallback() -> void:
	var writer: GFActionExecution = GFActionExecution.new()
	var winner: GFActionExecution = GFActionExecution.new()
	var control: ControlledWriter = ControlledWriter.new()
	var losing: GFActionExecution = GFActionExecution.new(control)
	control.on_control = func(command: StringName) -> void:
		if command == &"cancel":
			var _done: bool = losing.cancel()
	var race: GFActionExecution = GFAction.race([_returning(losing), _returning(winner)]).execute()
	await get_tree().process_frame
	var step: GFActionStep = GFActionStep.new(_returning(race))
	step.use_real_time = true
	step.timeout_seconds = 0.01
	step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
	step.recovery_timeout_seconds = 0.5
	step.fallback_action = _returning(writer)
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	OS.delay_msec(30)
	assert_true(winner.succeed("late winner"))
	assert_true(writer.succeed("recovered"))
	await wait_until(result.is_completed, 0.5)
	assert_true(result.is_successful())
	assert_eq(
		str(result.get_result()),
		"recovered"
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			result.get_metadata(),
			"action"
		),
		&"timed_out"
	)
	control.on_control = Callable()


func test_fallback_races_handoff_spends_the_original_recovery_budget() -> void:
	var original: GFActionExecution = GFActionExecution.new()
	original.confirm_writes_stopped()
	var writer: GFActionExecution = GFActionExecution.new()
	var winner: GFActionExecution = GFActionExecution.new()
	var step: GFActionStep = GFActionStep.new(_returning(original))
	step.timeout_seconds = 0.01
	step.use_real_time = true
	step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
	step.recovery_timeout_seconds = 0.4
	step.fallback_action = GFAction.race([_returning(writer), _returning(winner)])
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	OS.delay_msec(30)
	assert_true(original.cancel())
	await get_tree().process_frame
	OS.delay_msec(180)
	assert_true(winner.succeed("won"))
	OS.delay_msec(235)
	writer.confirm_writes_stopped()
	await wait_until(result.is_completed, 0.5)
	assert_eq(
		result.get_error(),
		"writer_stop_timeout"
	)
	var details: Dictionary = result.get_metadata()
	assert_eq(
		GFVariantData.get_option_string_name(details, "action"),
		&"timed_out"
	)
	assert_eq(
		GFVariantData.get_option_string_name(details, "handoff"),
		&"timed_out"
	)
	assert_true(writer.cancel())


func test_parallel_waits_for_branches_beyond_the_first_launch_batch() -> void:
	var starts: Array = []
	var branches: Array = []
	for index: int in 300:
		branches.append(
			OrderAction.new(
				starts,
				str(index)
			)
		)
	var result: GFActionExecution = GFAction.parallel(branches).execute()
	assert_true(result.is_pending())
	assert_lt(
		starts.size(),
		300
	)
	await result.wait()
	assert_true(result.is_successful())
	assert_eq(
		starts.size(),
		300
	)


func test_race_registers_commits_during_nested_and_fallback_start() -> void:
	for use_fallback: bool in [false, true]:
		var sibling: GFActionExecution = GFActionExecution.new()
		var first: GFCallableAction = GFCallableAction.new(
			func() -> GFActionExecution:
				var own: GFActionExecution = GFActionExecution.new()
				var _done: bool = own.succeed("earlier")
				var _later: bool = sibling.succeed("sibling")
				return own
		)
		var participant: Object
		if use_fallback:
			var stopped: GFActionExecution = GFActionExecution.new()
			stopped.confirm_writes_stopped()
			var step: GFActionStep = GFActionStep.new(_returning(stopped))
			step.use_real_time = true
			step.timeout_seconds = 0.02
			step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
			step.fallback_action = first
			participant = step
		else:
			participant = GFAction.race([first])
		var race: GFActionExecution = GFAction.race([participant, _returning(sibling)]).execute()
		await race.wait()
		assert_eq(
			str(race.get_result()),
			"earlier"
		)


func test_race_uses_commit_order_when_a_listener_finishes_another_branch() -> void:
	for policy: GFVisualActionGroup.ParallelCompletionPolicy in [GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED, GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS,]:
		for first_fails: bool in [false, true]:
			var first: GFActionExecution = GFActionExecution.new()
			var second: GFActionExecution = GFActionExecution.new()
			var notifier: Signal = first.failed if first_fails else first.succeeded
			var notify_second: Callable = func(_value: Variant, _metadata: Dictionary) -> void:
				var _done: bool = second.succeed("second")
			var _connected: Error = notifier.connect(notify_second) as Error
			var race: GFActionExecution = GFAction.race(
				[_returning(first), _returning(second)],
				null,
				policy
			).execute()
			await get_tree().process_frame
			if first_fails:
				var _done: bool = first.fail("first_failed")
			else:
				var _done: bool = first.succeed("first")
			await race.wait()
			if first_fails and policy == GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED:
				assert_eq(
					race.get_error(),
					"first_failed"
				)
			else:
				assert_eq(
					str(race.get_result()),
					"second" if first_fails else "first"
				)


func test_nested_race_preserves_earliest_eligible_child_commit() -> void:
	var first: GFActionExecution = GFActionExecution.new()
	var other_inner: GFActionExecution = GFActionExecution.new()
	var sibling: GFActionExecution = GFActionExecution.new()
	var _connected: Error = first.succeeded.connect(
		func(_value: Variant, _metadata: Dictionary) -> void:
			var _done: bool = sibling.succeed("outer sibling")
	) as Error
	var inner: GFVisualActionGroup = GFAction.race([_returning(first), _returning(other_inner)])
	var outer: GFActionExecution = GFAction.race([inner, _returning(sibling)]).execute()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(first.succeed("inner winner"))
	await outer.wait()
	assert_eq(
		str(outer.get_result()),
		"inner winner"
	)
	assert_true(other_inner.cancel())


func test_race_uses_fallback_commit_when_primary_finishes_past_its_deadline() -> void:
	var primary: GFActionExecution = GFActionExecution.new()
	var fallback: GFActionExecution = GFActionExecution.new()
	var sibling: GFActionExecution = GFActionExecution.new()
	var step: GFActionStep = GFActionStep.new(_returning(primary))
	step.timeout_seconds = 0.02
	step.use_real_time = true
	step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
	step.fallback_action = _returning(fallback)
	var _connected: Error = primary.succeeded.connect(
		func(_value: Variant, _metadata: Dictionary) -> void:
			var _done: bool = sibling.succeed("on time")
	) as Error
	var race: GFActionExecution = GFAction.race([step, _returning(sibling)]).execute()
	await get_tree().process_frame
	OS.delay_msec(35)
	assert_true(primary.succeed("too late"))
	await race.wait()
	assert_eq(
		str(race.get_result()),
		"on time"
	)
	assert_true(fallback.cancel())


func test_race_compares_a_completed_handle_even_when_its_start_returns_last() -> void:
	var later_branch: GFActionExecution = GFActionExecution.new()
	var earlier: GFCallableAction = GFCallableAction.new(
		func() -> GFActionExecution:
			var own: GFActionExecution = GFActionExecution.new()
			var _first: bool = own.succeed("earliest")
			var _second: bool = later_branch.succeed("later")
			return own
	)
	var race: GFActionExecution = GFAction.race([_returning(later_branch), earlier]).execute()
	await race.wait()
	assert_eq(
		str(race.get_result()),
		"earliest"
	)


func test_inapplicable_action_preserves_an_already_queued_tail() -> void:
	var events: Array = []
	var gate: ManualSignalAction = ManualSignalAction.new(events, "gate")
	var skipped: InvalidOrderAction = InvalidOrderAction.new(events, "invalid")
	var observed: Array[GFActionExecution] = []
	var _connected: Error = _system.connect(
		&"step_settled",
		func(action: Object, execution: GFActionExecution) -> void:
			if action == skipped:
				observed.append(execution)
	)
	_enqueue(_system, gate)
	_enqueue(_system, skipped)
	_enqueue(
		_system,
		OrderAction.new(events, "tail")
	)
	gate.complete()
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0
	)
	assert_eq(
		events,
		["gate", "tail"]
	)
	assert_eq(
		observed.size(),
		1
	)
	if not observed.is_empty():
		assert_true(observed[0].is_cancelled())
		assert_eq(
			GFVariantData.get_option_string_name(
				observed[0].get_metadata(),
				"step"
			),
			&"skipped"
		)


func test_inapplicable_branch_cannot_win_a_race() -> void:
	for policy: GFVisualActionGroup.ParallelCompletionPolicy in [GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED, GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS,]:
		var skipped: InvalidOrderAction = InvalidOrderAction.new([], "invalid")
		var source: GFActionExecution = GFActionExecution.new()
		var race: GFActionExecution = GFAction.race(
			[skipped, _returning(source)],
			null,
			policy
		).execute()
		await get_tree().process_frame
		assert_true(race.is_pending())
		var _done: bool = source.succeed("winner")
		await race.wait()
		assert_true(race.is_successful())
		assert_eq(
			str(race.get_result()),
			"winner"
		)
		var empty_race: GFActionExecution = GFAction.race(
			[skipped],
			null,
			policy
		).execute()
		await empty_race.wait()
		assert_true(empty_race.is_cancelled())


func test_no_eligible_branch_policy_controls_the_already_queued_tail() -> void:
	for required: bool in [false, true]:
		for members: Array in [
			[],
			[InvalidOrderAction.new([], "unused")],
		]:
			var events: Array = []
			var gate: ManualSignalAction = ManualSignalAction.new(events, "gate")
			var race: GFVisualActionGroup = GFAction.race(members)
			if required:
				race.no_eligible_branch_policy = GFVisualActionGroup.NoEligibleBranchPolicy.FAIL
			var results: Array[GFActionExecution] = []
			var observe: Callable = func(action: Object, execution: GFActionExecution) -> void:
				if action == race:
					results.append(execution)
			var _connection: Error = _system.connect(&"step_settled", observe)
			_enqueue(_system, gate)
			_enqueue(_system, race)
			_enqueue(
				_system,
				OrderAction.new(events, "tail")
			)
			gate.complete()
			await wait_until(
				func() -> bool:
					return not _is_queue_processing(_system),
				1.0
			)
			_system.disconnect(&"step_settled", observe)
			assert_eq(
				results.size(),
				1
			)
			var result: GFActionExecution = results[0]
			if required:
				assert_eq(
					events,
					["gate"]
				)
				assert_true(result.is_failed())
				assert_false(result.was_inapplicable())
				assert_eq(
					result.get_error(),
					"no_eligible_branch"
				)
			else:
				assert_eq(
					events,
					["gate", "tail"]
				)
				assert_true(result.is_cancelled())
				assert_true(result.was_inapplicable())
				assert_eq(
					result.get_cancel_reason(),
					&"no_eligible_branch"
				)


func test_nested_inapplicable_race_cannot_win_or_cancel_an_eligible_sibling() -> void:
	for policy: GFVisualActionGroup.ParallelCompletionPolicy in [GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED, GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS]:
		var sibling: GFActionExecution = GFActionExecution.new()
		var inner: GFVisualActionGroup = GFAction.race([InvalidOrderAction.new([], "unused")])
		var outer: GFActionExecution = GFAction.race(
			[inner, _returning(sibling)],
			null,
			policy
		).execute()
		await get_tree().process_frame
		await get_tree().process_frame
		assert_true(outer.is_pending())
		assert_false(sibling.is_cancellation_requested())
		assert_true(sibling.succeed("winner"))
		await outer.wait()
		assert_true(outer.is_successful())
		assert_eq(
			str(outer.get_result()),
			"winner"
		)


func test_no_eligible_branch_failure_obeys_the_outer_race_policy() -> void:
	for policy: GFVisualActionGroup.ParallelCompletionPolicy in [GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS, GFVisualActionGroup.ParallelCompletionPolicy.FIRST_COMPLETED]:
		var sibling: GFActionExecution = GFActionExecution.new()
		var inner: GFVisualActionGroup = GFAction.race(
			[],
			null,
			GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS,
			GFVisualActionGroup.NoEligibleBranchPolicy.FAIL
		)
		var outer: GFActionExecution = GFAction.race(
			[inner, _returning(sibling)],
			null,
			policy
		).execute()
		await get_tree().process_frame
		if policy == GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS:
			assert_true(outer.is_pending())
			assert_false(sibling.is_cancellation_requested())
			assert_true(sibling.succeed("winner"))
			assert_eq(
				str(outer.get_result()),
				"winner"
			)
		else:
			assert_eq(
				outer.get_error(),
				"no_eligible_branch"
			)
			assert_false(outer.was_inapplicable())
			assert_true(sibling.cancel())


func test_race_never_converts_started_outcomes_or_an_invalid_branch_to_inapplicable() -> void:
	for policy: GFVisualActionGroup.NoEligibleBranchPolicy in [GFVisualActionGroup.NoEligibleBranchPolicy.SKIP, GFVisualActionGroup.NoEligibleBranchPolicy.FAIL]:
		var source: GFActionExecution = GFActionExecution.new()
		var skipped: InvalidOrderAction = InvalidOrderAction.new([], "unused")
		var mixed: GFVisualActionGroup = GFAction.race([skipped, _returning(source)])
		mixed.no_eligible_branch_policy = policy
		var race: GFActionExecution = mixed.execute()
		await get_tree().process_frame
		assert_true(
			source.cancel(
				&"no_eligible_branch",
				{ "step": &"skipped" }
			)
		)
		await race.wait()
		assert_true(race.is_cancelled())
		assert_false(race.was_inapplicable())
		assert_false(GF_ACTION_PROTOCOL.allows_advance(race))
		for entry: Variant in [null, _returning(GFActionExecution.failure("start_failed"))]:
			var group: GFVisualActionGroup = GFAction.race([entry, skipped])
			group.no_eligible_branch_policy = policy
			var result: GFActionExecution = await group.execute().wait()
			assert_true(result.is_failed())
			assert_eq(
				result.get_error(),
				"invalid_action" if entry == null else "start_failed"
			)
			assert_false(result.was_inapplicable())


func test_adding_an_invalid_race_member_matches_declaring_it_in_the_list() -> void:
	for policy: GFVisualActionGroup.NoEligibleBranchPolicy in [GFVisualActionGroup.NoEligibleBranchPolicy.SKIP, GFVisualActionGroup.NoEligibleBranchPolicy.FAIL]:
		var appended: GFVisualActionGroup = GFAction.race([])
		appended.add(null)
		for group: GFVisualActionGroup in [
			appended,
			GFAction.race([null]),
		]:
			group.no_eligible_branch_policy = policy
			var result: GFActionExecution = await group.execute().wait()
			assert_true(result.is_failed())
			assert_eq(
				result.get_error(),
				"invalid_action"
			)
			assert_false(result.was_inapplicable())


func test_first_success_can_reach_a_valid_action_after_multiple_invalid_members() -> void:
	for invalid: Array in [
		[null, 7],
		[GFActionStep.new(), GFActionStep.new()],
	]:
		var winner: GFActionExecution = GFActionExecution.success()
		invalid.append(_returning(winner))
		var group: GFVisualActionGroup = GFAction.race(
			invalid,
			null,
			GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS
		)
		var result: GFActionExecution = await group.execute().wait()
		assert_true(result.is_successful())
		assert_false(result.was_inapplicable())


func test_inapplicable_fallback_does_not_erase_primary_timeout_in_a_race() -> void:
	var primary: GFActionExecution = GFActionExecution.new()
	primary.confirm_writes_stopped()
	var step: GFActionStep = GFActionStep.new(_returning(primary))
	step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
	step.timeout_seconds = 0.01
	step.use_real_time = true
	step.fallback_action = GFAction.race([])
	var race: GFActionExecution = await GFAction.race([step]).execute().wait()
	assert_true(race.is_cancelled())
	assert_false(race.was_inapplicable())
	assert_eq(
		GFVariantData.get_option_string_name(
			race.get_metadata(),
			"action"
		),
		&"timed_out"
	)
	assert_false(GF_ACTION_PROTOCOL.allows_advance(race))
	assert_true(primary.cancel())


func test_repeat_stops_after_a_nested_race_reports_no_eligible_branch() -> void:
	var starts: Array[bool] = []
	var factory: Callable = func() -> GFVisualActionGroup:
		starts.append(true)
		return GFAction.race([InvalidOrderAction.new([], "unused")])
	var result: GFActionExecution = await GFAction.repeat(factory, 3).execute().wait()
	assert_true(result.is_successful())
	assert_eq(
		starts,
		[true]
	)


func test_no_eligible_policy_is_frozen_at_start_and_applies_only_to_races() -> void:
	var members: Array = [InvalidOrderAction.new([], "unused")]
	var group: GFVisualActionGroup = GFAction.race(members)
	var first: GFActionExecution = group.execute()
	group.no_eligible_branch_policy = GFVisualActionGroup.NoEligibleBranchPolicy.FAIL
	await first.wait()
	assert_true(first.was_inapplicable())
	var second: GFActionExecution = await group.execute().wait()
	assert_eq(
		second.get_error(),
		"no_eligible_branch"
	)
	for actions: Array in [[], members]:
		for parallel: bool in [true, false]:
			var ordinary: GFVisualActionGroup = GFVisualActionGroup.new(actions, parallel)
			ordinary.no_eligible_branch_policy = GFVisualActionGroup.NoEligibleBranchPolicy.FAIL
			var result: GFActionExecution = await ordinary.execute().wait()
			assert_true(result.is_successful())
			assert_false(result.was_inapplicable())


func test_timeout_skip_waits_for_write_access_to_end_before_starting_the_tail() -> void:
	var source: GFActionExecution = GFActionExecution.new()
	var calls: Array = []
	var step: GFActionStep = GFActionStep.new(_returning(source))
	step.timeout_policy = GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE
	step.timeout_seconds = 0.01
	step.recovery_timeout_seconds = 2.0
	step.use_real_time = true
	_enqueue(_system, step)
	_enqueue(
		_system,
		OrderAction.new(calls, "tail")
	)
	await get_tree().process_frame
	OS.delay_msec(30)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(source.is_cancellation_requested())
	assert_eq(calls, [])
	source.confirm_writes_stopped()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(
		calls,
		["tail"]
	)
	assert_true(source.is_pending())
	assert_true(source.cancel())


func test_skip_handoff_deadline_uses_write_ack_time_and_preserves_pending_writer() -> void:
	for timing: String in [
		"before",
		"after",
		"missing",
	]:
		var source: GFActionExecution = GFActionExecution.new()
		var step: GFActionStep = GFActionStep.new(_returning(source))
		step.timeout_seconds = 0.005
		step.recovery_timeout_seconds = 0.10
		step.use_real_time = true
		step.timeout_policy = GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE
		var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
		OS.delay_msec(15)
		if timing == "before":
			source.confirm_writes_stopped()
		OS.delay_msec(130)
		if timing == "after":
			source.confirm_writes_stopped()
		await get_tree().process_frame
		await get_tree().process_frame
		assert_true(source.is_cancellation_requested())
		assert_true(source.is_pending())
		assert_eq(
			GF_ACTION_PROTOCOL.allows_advance(result),
			timing == "before"
		)
		match timing:
			"before":
				assert_true(result.is_cancelled())
			"after":
				assert_eq(
					result.get_error(),
					"writer_stop_timeout"
				)
			"missing":
				assert_eq(
					result.get_error(),
					"writer_still_active"
				)
				assert_false(result.has_stopped_writing())
		assert_true(source.cancel())


func test_source_completion_before_next_frame_obeys_elapsed_deadlines() -> void:
	for recovery: GFActionStep.TimeoutPolicy in [
		GFActionStep.TimeoutPolicy.STOP,
		GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE,
		GFActionStep.TimeoutPolicy.FALLBACK,
	]:
		var source: GFActionExecution = GFActionExecution.new()
		var calls: Array = []
		var step: GFActionStep = GFActionStep.new(_returning(source))
		step.use_real_time = true
		step.timeout_seconds = 0.01
		step.timeout_policy = recovery
		step.fallback_action = OrderAction.new(calls, "recover")
		step.recovery_timeout_seconds = 5.0
		var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
		OS.delay_msec(35)
		var _late: bool = source.succeed()
		assert_eq(
			GFVariantData.get_option_string_name(
				result.get_metadata(),
				"action"
			),
			&"timed_out"
		)
		match recovery:
			GFActionStep.TimeoutPolicy.STOP:
				assert_eq(
					result.get_error(),
					"timeout"
				)
			GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE:
				assert_true(result.is_cancelled())
				assert_true(GF_ACTION_PROTOCOL.allows_advance(result))
			GFActionStep.TimeoutPolicy.FALLBACK:
				assert_true(result.is_successful())
				assert_eq(
					calls,
					["recover"]
				)


func test_completion_deadline_uses_commit_time_before_slow_signal_listeners() -> void:
	var source: GFActionExecution = GFActionExecution.new()
	var _listener: Error = source.succeeded.connect(
		func(_value: Variant, _metadata: Dictionary) -> void:
			OS.delay_msec(80)
	) as Error
	var step: GFActionStep = GFActionStep.new(_returning(source))
	step.timeout_seconds = 0.04
	step.use_real_time = true
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	var _done: bool = source.succeed()
	assert_true(result.is_successful())


func test_closed_race_owner_tracks_unconfirmed_writes_across_both_deadlines() -> void:
	var playback_owner: GFActionExecutionOwner = GFActionExecutionOwner.new()
	var writer: ControlledWriter = ControlledWriter.new()
	var source: GFActionExecution = GFActionExecution.new(writer)
	var calls: Array = []
	var step: GFActionStep = GFActionStep.new(_returning(source))
	step.use_real_time = true
	step.timeout_seconds = 0.06
	step.recovery_timeout_seconds = 0.03
	step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
	step.fallback_action = OrderAction.new(calls, "fallback")
	var race: GFActionExecution = GFAction.race(
		[step, _returning(GFActionExecution.success())],
		playback_owner
	).execute()
	await race.wait()
	watch_signals(playback_owner)
	playback_owner.close(&"scene_exit")
	OS.delay_msec(110)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(
		playback_owner.get_pending_count(),
		1
	)
	assert_eq(writer.cancel_count, 1)
	assert_eq(calls, [])
	source.confirm_writes_stopped()
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(
		playback_owner.get_pending_count(),
		0
	)
	var args: Array = get_signal_parameters(playback_owner, "execution_settled")
	assert_eq(
		args.size(),
		1
	)
	if not args.is_empty():
		var branch: GFActionExecution = args[0]
		assert_eq(
			branch.get_cancel_reason(),
			&"scene_exit"
		)
	assert_true(race.is_successful())
	var _done: bool = source.cancel(&"scene_exit")


func test_race_owner_empty_cancel_reason_still_cancels_a_delayed_writer() -> void:
	for late_success_first: bool in [true, false]:
		var playback_owner: GFActionExecutionOwner = GFActionExecutionOwner.new()
		var writer: ControlledWriter = ControlledWriter.new()
		var source: GFActionExecution = GFActionExecution.new(writer)
		var settled: Array[GFActionExecution] = []
		var _observed: int = playback_owner.execution_settled.connect(
			func(execution: GFActionExecution) -> void:
				settled.append(execution)
		)
		var race: GFActionExecution = GFAction.race(
			[_returning(source), _returning(GFActionExecution.success())],
			playback_owner
		).execute()
		await race.wait()
		playback_owner.close(&"")
		assert_eq(writer.cancel_count, 1)
		if late_success_first:
			var _late: bool = source.succeed()
		else:
			source.confirm_writes_stopped()
		await get_tree().process_frame
		await get_tree().process_frame
		assert_eq(
			playback_owner.get_pending_count(),
			0
		)
		if source.is_pending():
			var _late: bool = source.succeed()
		assert_eq(
			settled.size(),
			1
		)
		if settled.size() == 1:
			assert_true(settled[0].is_cancelled())
			assert_eq(
				settled[0].get_cancel_reason(),
				&"cancelled"
			)


func test_stalled_frame_spends_both_primary_and_recovery_budgets() -> void:
	var source: GFActionExecution = GFActionExecution.new()
	var calls: Array = []
	var step: GFActionStep = GFActionStep.new(_returning(source))
	step.use_real_time = true
	step.timeout_seconds = 0.01
	step.recovery_timeout_seconds = 0.01
	step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
	step.fallback_action = OrderAction.new(calls, "too late")
	var result: GFActionExecution = GF_ACTION_PROTOCOL.start(step, null)
	OS.delay_msec(45)
	var _late: bool = source.succeed()
	assert_eq(
		result.get_error(),
		"fallback_timeout"
	)
	assert_eq(calls, [])


func test_adopted_race_branch_can_recover_until_its_owner_closes() -> void:
	for close_at: String in [
		"never",
		"before",
		"during",
	]:
		var playback_owner: GFActionExecutionOwner = GFActionExecutionOwner.new()
		var settled: Array[GFActionExecution] = []
		var _observed: Error = playback_owner.execution_settled.connect(
			func(execution: GFActionExecution) -> void:
				settled.append(execution)
		) as Error
		var events: Array = []
		var primary: ManualSignalAction = ManualSignalAction.new(events, "primary")
		var fallback: ManualSignalAction = ManualSignalAction.new(events, "fallback")
		var step: GFActionStep = GFActionStep.new(primary)
		step.use_real_time = true
		step.timeout_seconds = 0.08
		step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
		step.recovery_timeout_seconds = 2.0
		step.fallback_action = fallback
		var race: GFActionExecution = GFAction.race(
			[step, _returning(GFActionExecution.success())],
			playback_owner
		).execute()
		await race.wait()
		assert_true(race.is_successful())
		assert_eq(
			playback_owner.get_pending_count(),
			1
		)
		if close_at == "before":
			playback_owner.close()
			assert_true(primary.cancelled)
			assert_eq(
				events,
				["primary"]
			)
		else:
			await wait_until(
				func() -> bool:
					return events.has("fallback") or playback_owner.get_pending_count() == 0,
				1.0
			)
			assert_eq(
				events,
				["primary", "fallback"]
			)
			if close_at == "during":
				playback_owner.close()
				assert_true(fallback.cancelled)
			else:
				fallback.complete()
		assert_eq(
			playback_owner.get_pending_count(),
			0
		)
		assert_false(settled.is_empty())
		if not settled.is_empty():
			var branch: GFActionExecution = settled.back()
			assert_eq(
				branch.is_successful(),
				close_at == "never"
			)
		assert_true(race.is_successful())


func test_after_start_keeps_late_failure_with_owner_and_rejects_start_failure() -> void:
	var playback_owner: GFActionExecutionOwner = GFActionExecutionOwner.new()
	var source: GFActionExecution = GFActionExecution.new()
	watch_signals(playback_owner)
	var starts: GFCallableAction = _returning(source)
	var events: Array = []
	_enqueue(
		_system,
		GFActionStep.after_start(starts, playback_owner)
	)
	_enqueue(
		_system,
		OrderAction.new(events, "continued")
	)
	await get_tree().process_frame
	assert_eq(
		playback_owner.get_pending_count(),
		1
	)
	assert_eq(
		events,
		["continued"]
	)
	var _late: bool = source.fail("late")
	assert_signal_emitted_with_parameters(
		playback_owner,
		"execution_settled",
		[source]
	)
	assert_eq(
		playback_owner.get_pending_count(),
		0
	)
	var failed: GFCallableAction = _returning(GFActionExecution.failure("cannot_start"))
	var gate: ManualSignalAction = ManualSignalAction.new([], "gate")
	_enqueue(_system, gate)
	_enqueue(
		_system,
		GFActionStep.after_start(failed, playback_owner)
	)
	_enqueue(
		_system,
		OrderAction.new(events, "unreachable")
	)
	gate.complete()
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0
	)
	assert_eq(
		events,
		["continued"]
	)
	var last: GFActionExecution = _system.call("get_last_step_result")
	assert_eq(
		last.get_error(),
		"cannot_start"
	)


func test_fallback_waits_for_write_revocation_and_preserves_both_outcomes() -> void:
	var writer: ControlledWriter = ControlledWriter.new()
	var source: GFActionExecution = GFActionExecution.new(writer)
	var step: GFActionStep = GFActionStep.new(_returning(source))
	var recovery: GFActionExecution = GFActionExecution.new()
	var calls: Array[String] = []
	step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
	step.use_real_time = true
	step.timeout_seconds = 0.02
	step.recovery_timeout_seconds = 1.0
	step.fallback_action = GFCallableAction.new(
		func() -> GFActionExecution:
			calls.append("recovery")
			return recovery
	)
	_enqueue(_system, step)
	await wait_until(
		func() -> bool:
			return writer.cancel_count == 1,
		1.0
	)
	assert_eq(
		calls.size(),
		0
	)
	source.confirm_writes_stopped()
	await wait_until(
		func() -> bool:
			return not calls.is_empty(),
		1.0
	)
	assert_eq(
		calls,
		["recovery"]
	)
	var _late: bool = source.fail("late")
	assert_true(_is_queue_processing(_system))
	var _recovered: bool = recovery.succeed()
	await wait_until(
		func() -> bool:
			return not _is_queue_processing(_system),
		1.0
	)
	var result: GFActionExecution = _system.call("get_last_step_result")
	assert_true(result.is_successful())
	assert_eq(
		GFVariantData.get_option_string_name(
			result.get_metadata(),
			"action"
		),
		&"timed_out"
	)
	assert_true(result.get_metadata()["fallback"] is Dictionary)
	assert_eq(writer.cancel_count, 1)


func test_controls_finish_paused_or_starting_action() -> void:
	for during_start: bool in [false, true]:
		var events: Array = []
		var action: ControllableSignalAction = ControllableSignalAction.new(events, "start")
		var start: GFCallableAction = GFCallableAction.new(
			func() -> GFActionExecution:
				var result: GFActionExecution = action.execute()
				if during_start:
					_finish_current_action(_system)
				return result
		)
		_enqueue(_system, start)
		_enqueue(
			_system,
			OrderAction.new(events, "next")
		)
		if not during_start:
			assert_true(_pause_current_action(_system))
			_finish_current_action(_system)
		await get_tree().process_frame
		await get_tree().process_frame
		assert_true(action.finished)
		assert_eq(
			events,
			["start", "next"]
		)
		assert_false(_is_queue_processing(_system))
		_clear_queue(_system, true)
		action.complete()


func test_async_finish_resumes_deadline_and_reaches_a_starting_fallback() -> void:
	for mode: String in [
		"paused",
		"fallback_pause",
		"fallback_finish",
	]:
		var writer: ControlledWriter = ControlledWriter.new()
		var primary: GFActionExecution = GFActionExecution.new(writer)
		var start: Callable = func() -> GFActionExecution:
			return primary
		var step: GFActionStep = GFActionStep.new(GFCallableAction.new(start))
		step.timeout_seconds = 0.05
		step.use_real_time = true
		var fallback: FallbackWithHook = FallbackWithHook.new()
		var second: ControlledWriter = ControlledWriter.new()
		if mode != "paused":
			primary.confirm_writes_stopped()
			step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
			step.recovery_timeout_seconds = 0.1
			fallback.result = GFActionExecution.new(second)
			fallback.on_check = func() -> void:
				if mode == "fallback_pause":
					var _paused: bool = _pause_current_action(_system)
				else:
					_finish_current_action(_system)
			step.fallback_action = fallback
		_enqueue(_system, step)
		if mode == "paused":
			assert_true(_pause_current_action(_system))
			_finish_current_action(_system)
			assert_eq(
				writer.controls,
				[
					&"pause",
					&"resume",
					&"finish",
				]
			)
		elif mode == "fallback_pause":
			await wait_until(
				func() -> bool:
					return not second.controls.is_empty(),
				1.0
			)
			assert_eq(
				second.controls,
				[&"pause"]
			)
			_finish_current_action(_system)
		await wait_until(
			func() -> bool:
				return not _is_queue_processing(_system),
			1.0
		)
		assert_false(_is_queue_processing(_system))
		if mode != "paused":
			assert_has(second.controls, &"finish")
			fallback.result.confirm_writes_stopped()
			var _cancelled: bool = fallback.result.cancel()
		primary.confirm_writes_stopped()
		var _stopped: bool = primary.cancel()
		_clear_queue(_system, true)


func test_replaced_fallback_never_executes_after_a_start_hook() -> void:
	for replace_on_inject: bool in [true, false]:
		var events: Array = []
		var source: GFActionExecution = GFActionExecution.new()
		source.confirm_writes_stopped()
		var step: GFActionStep = GFActionStep.new(_returning(source))
		var fallback: FallbackWithHook = FallbackWithHook.new()
		var replace_queue: Callable = func() -> void:
			_clear_queue(_system, true)
			_enqueue(
				_system,
				OrderAction.new(events, "new")
			)
		if replace_on_inject:
			fallback.on_inject = replace_queue
		else:
			fallback.on_check = replace_queue
		step.timeout_seconds = 0.01
		step.use_real_time = true
		step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
		step.fallback_action = fallback
		_enqueue(_system, step)
		var replaced: Callable = func() -> bool:
			return not events.is_empty()
		await wait_until(replaced, 1.0)
		assert_eq(
			events,
			["new"]
		)
		assert_eq(fallback.calls, [])
		var _late: bool = source.succeed()


func test_fallback_shares_the_deadline_with_writer_handoff() -> void:
	var writer: ControlledWriter = ControlledWriter.new()
	var source: GFActionExecution = GFActionExecution.new(writer)
	var recovery: GFActionExecution = GFActionExecution.new()
	var step: GFActionStep = GFActionStep.new(_returning(source))
	var starts: Array[int] = []
	step.timeout_seconds = 0.01
	step.recovery_timeout_seconds = 0.4
	step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
	step.use_real_time = true
	step.fallback_action = GFCallableAction.new(
		func() -> GFActionExecution:
			starts.append(1)
			return recovery
	)
	_enqueue(_system, step)
	var cancel_requested: Callable = func() -> bool:
		return writer.cancel_count == 1
	await wait_until(cancel_requested, 1.0)
	await get_tree().create_timer(
		0.24,
		true,
		false,
		true
	).timeout
	source.confirm_writes_stopped()
	var fallback_started: Callable = func() -> bool:
		return not starts.is_empty()
	await wait_until(fallback_started, 1.0)
	await get_tree().create_timer(
		0.23,
		true,
		false,
		true
	).timeout
	var _late_result: bool = recovery.succeed()
	await get_tree().process_frame
	var last: GFActionExecution = _system.call("get_last_step_result")
	assert_not_null(last)
	if last != null:
		assert_eq(
			last.get_error(),
			"fallback_timeout"
		)
	var _late: bool = source.succeed()


func test_batch_cancellation_reaches_real_tween_and_delayed_writer() -> void:
	for early: bool in [false, true]:
		var target: Node2D = add_child_autofree(Node2D.new())
		var execution: GFActionExecution = GFAction.move_to(
			target,
			Vector2(100, 0),
			1.0
		).execute()
		var batch: GFAsyncBatch = GFAsyncBatch.new()
		batch.completion_policy = GFAsyncBatch.CompletionPolicy.ANY
		batch.cancel_remaining_on_finish = true
		assert_true(batch.watch_completion(execution, "move"))
		assert_true(batch.add_item("winner"))
		assert_true(batch.seal())
		if early:
			assert_true(batch.mark_completed("winner"))
		else:
			assert_true(batch.cancel(&"closed"))
		assert_true(execution.is_cancelled())
		assert_true(execution.has_stopped_writing())
		target.position = Vector2(-50, 0)
		await get_tree().process_frame
		await get_tree().process_frame
		assert_eq(
			target.position,
			Vector2(-50, 0)
		)
	var writer: ControlledWriter = ControlledWriter.new()
	var delayed: GFActionExecution = GFActionExecution.new(writer)
	var collecting: GFAsyncBatch = GFAsyncBatch.new()
	assert_true(collecting.watch_completion(delayed, "delayed"))
	assert_true(collecting.cancel())
	assert_eq(writer.cancel_count, 1)
	assert_true(delayed.is_pending())
	assert_false(delayed.has_stopped_writing())
	assert_eq(
		collecting.get_pending_count(),
		1
	)
	var _ack: bool = delayed.cancel()


func test_batch_cancellation_retains_the_only_execution_until_the_tween_stops_writing() -> void:
	for cancel_batch: bool in [true, false]:
		var target: Node2D = Node2D.new()
		add_child_autofree(target)
		var action: DelayedCancellationAction = DelayedCancellationAction.new()
		var tweens: Array[Tween] = []
		action.on_start = func() -> void:
			var tween: Tween = target.create_tween()
			tween.pause()
			var _move: PropertyTweener = tween.tween_property(
				target,
				^"position:x",
				100.0,
				1.0
			)
			tweens.append(tween)
		var winner: GFAsyncCompletion = GFAsyncCompletion.new()
		var batch: GFAsyncBatch = GFAsyncBatch.from_inputs(
			{ "move": action.execute(), "winner": winner },
			GFAsyncBatch.CompletionPolicy.ANY,
			true
		)
		var old: WeakRef = action.execution_ref
		if cancel_batch:
			assert_true(batch.cancel(&"page_closed"))
		else:
			assert_true(winner.succeed())
		assert_true(batch.is_completed())
		assert_eq(
			batch.get_pending_count(),
			1
		)
		batch.clear()
		batch = null
		await get_tree().process_frame
		await get_tree().process_frame
		assert_eq(action.cancellations, 1)
		assert_true(tweens[0].custom_step(0.1))
		assert_gt(target.position.x, 0.0)
		assert_true(is_instance_valid(old.get_ref()))
		var second: GFActionExecution = action.execute()
		assert_eq(
			second.get_error(),
			"previous_execution_active"
		)
		assert_eq(action.starts, 1)
		tweens[0].kill()
		action.stop_writing(cancel_batch)
		assert_false(is_instance_valid(old.get_ref()))
		var next: GFActionExecution = action.execute()
		assert_true(next.is_pending())
		assert_eq(action.starts, 2)
		for tween: Tween in tweens:
			tween.kill()
		assert_true(next.cancel())


func test_cancelled_execution_remains_guarded_until_its_last_writer_stops() -> void:
	var action: DelayedCancellationAction = DelayedCancellationAction.new()
	var parent: GFActionExecution = action.execute()
	var child: GFActionExecution = GFActionExecution.new()
	parent.track_writer(child)
	parent.request_cancel()
	parent.confirm_writes_stopped()
	parent.request_cancel()
	var original: WeakRef = weakref(parent)
	parent = null
	await get_tree().process_frame
	assert_true(is_instance_valid(original.get_ref()))
	assert_eq(
		action.execute().get_error(),
		"previous_execution_active"
	)
	assert_eq(action.cancellations, 1)
	child.confirm_writes_stopped()
	assert_false(is_instance_valid(original.get_ref()))
	var next: GFActionExecution = action.execute()
	assert_true(next.is_pending())
	assert_eq(action.starts, 2)
	assert_true(next.cancel())
	assert_true(child.cancel())


func test_fallback_error_or_second_deadline_stops_queue() -> void:
	for expire: bool in [false, true]:
		var source: GFActionExecution = GFActionExecution.new()
		var recovery: GFActionExecution = GFActionExecution.new()
		var step: GFActionStep = GFActionStep.new(_returning(source))
		step.timeout_seconds = 0.02
		step.use_real_time = true
		step.timeout_policy = GFActionStep.TimeoutPolicy.FALLBACK
		step.recovery_timeout_seconds = 0.05
		source.confirm_writes_stopped()
		step.fallback_action = GFCallableAction.new(
			func() -> GFActionExecution:
				if not expire:
					var _failed: bool = recovery.fail("recovery_failed")
				return recovery
		)
		var events: Array = []
		_enqueue(_system, step)
		_enqueue(
			_system,
			OrderAction.new(events, "unreachable")
		)
		await wait_until(
			func() -> bool:
				return not _is_queue_processing(_system),
			1.0
		)
		var result: GFActionExecution = _system.call("get_last_step_result")
		assert_true(result.is_failed())
		assert_eq(
			result.get_error(),
			"fallback_timeout" if expire else "recovery_failed"
		)
		assert_eq(
			events.size(),
			0
		)
		var _late: bool = source.succeed()
		var _done: bool = recovery.succeed()


func test_first_success_ignores_early_failure_and_all_failed_group_reports_failure() -> void:
	for late_success: bool in [true, false]:
		var second: GFActionExecution = GFActionExecution.new()
		var failing: GFCallableAction = _returning(GFActionExecution.failure("first"))
		var second_action: GFCallableAction = _returning(second)
		var group: GFVisualActionGroup = GFVisualActionGroup.new(
			[failing, second_action],
			true,
			GFVisualActionGroup.ParallelCompletionPolicy.FIRST_SUCCESS
		)
		var result: GFActionExecution = group.execute()
		await get_tree().process_frame
		assert_true(result.is_pending())
		if late_success:
			var _settled: bool = second.succeed()
		else:
			var _settled: bool = second.fail("second")
		await result.wait()
		assert_eq(
			result.is_successful(),
			late_success
		)
		assert_eq(
			result.is_failed(),
			not late_success
		)


func test_invalid_action_result_and_already_settled_result_use_distinct_fast_paths() -> void:
	var invalid: GFCallableAction = _returning(null)
	var result: GFActionExecution = invalid.execute()
	assert_eq(
		result.get_error(),
		"invalid_execution_result"
	)
	var settled: GFActionExecution = GFActionExecution.success()
	var early: GFCallableAction = _returning(settled)
	var returned: GFActionExecution = GF_ACTION_PROTOCOL.start(early, null)
	assert_same(returned, settled)
	var reused: GFActionExecution = GF_ACTION_PROTOCOL.start(early, null)
	assert_eq(
		reused.get_error(),
		"reused_execution_result"
	)
	var observed: GFActionExecution = await returned.wait()
	assert_same(observed, settled)
	assert_false(settled.fail("late"))


## 将给定测试结果原样交给动作入口，包括模拟契约错误的 null。
func _returning(value: Variant) -> GFCallableAction:
	var producer: Callable = func() -> Variant:
		return value
	return GFCallableAction.new(producer)
