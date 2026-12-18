## GFCommandSequence: 通用顺序指令执行器。
##
## 可运行 `GFSequenceStep`、`GFCommand` 或任何实现 `execute()` / `resolve()`
## 的对象。它只负责顺序、等待和架构注入，不规定具体业务语义。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFCommandSequence
extends RefCounted


# --- 信号 ---

## 序列开始执行时发出。
## [br]
## @api public
signal sequence_started

## 步骤即将执行时发出。同步监听器可调用 [method cancel]，在 execute() 副作用提交前取消本步骤；
## 此时尚未开始的步骤不会收到 cancel hook。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param index: 步骤索引。
## [br]
## @param step: 步骤对象、命令或 Callable。
## [br]
## @schema step: Variant sequence step value.
signal step_started(index: int, step: Variant)

## 步骤执行完毕时发出。
## [br]
## @api public
## [br]
## @param index: 步骤索引。
## [br]
## @param step: 步骤对象、命令或 Callable。
## [br]
## @schema step: Variant sequence step value.
signal step_completed(index: int, step: Variant)

## 步骤报告失败时发出。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param index: 步骤索引。
## [br]
## @param step: 步骤对象、命令或 Callable。
## [br]
## @param error: 错误消息。
## [br]
## @schema step: Variant sequence step value.
signal step_failed(
	index: int,
	step: Variant,
	error: String
)

## 序列全部执行完成时发出。
## [br]
## @api public
signal sequence_completed

## 序列因步骤失败而停止时发出。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param report: 运行报告的独立副本。
## [br]
## @schema report: Dictionary { cancelled: bool, failed: bool, failed_index: int, error: String, succeeded: int, rolled_back: bool, rollback_failed: bool, rollback_status: StringName, rollback_cancelled: bool, rollback_timeout: bool, rollback_attempted_count: int, rollback_errors: Array[Dictionary], results: Array[Dictionary] }.
signal sequence_failed(report: Dictionary)

## 序列被取消时发出。
## [br]
## @api public
signal sequence_cancelled


# --- 常量 ---

## 安全等待 Signal payload 的异步辅助脚本。
## [br]
## @api private
## [br]
const _GF_ASYNC_WAIT_SUPPORT = preload("res://addons/gf/standard/common/gf_async_wait_support.gd")

## 将任意 Variant 编码为报告安全值的辅助脚本。
## [br]
## @api private
## [br]
const _GF_REPORT_VALUE_CODEC_SCRIPT = preload("res://addons/gf/kernel/core/gf_report_value_codec.gd")

## 检查步骤对象存活状态的辅助脚本。
## [br]
## @api private
## [br]
const _INSTANCE_GUARD = preload("res://addons/gf/kernel/core/gf_instance_guard.gd")

## 失败步骤要求序列在整体回滚时补偿自身所用的结果字段。
##
## [br]
## 只有返回失败结果、实现 undo()，并显式返回
## [code]{ "rollback_required": true }[/code] 的步骤才会加入失败回滚队列。
## [br]
## @api public
## [br]
## @since 8.0.0
const FAILED_STEP_ROLLBACK_REQUEST_KEY: StringName = &"rollback_required"

## 本次运行未进入 rollback。
## [br]
## @api public
## [br]
## @since 8.0.0
const ROLLBACK_STATUS_NOT_RUN: StringName = &"not_run"

## rollback 已完成。
## [br]
## @api public
## [br]
## @since 8.0.0
const ROLLBACK_STATUS_COMPLETED: StringName = &"completed"

## rollback 中至少一个 undo() 报告失败。
## [br]
## @api public
## [br]
## @since 8.0.0
const ROLLBACK_STATUS_FAILED: StringName = &"failed"

## rollback 等待异步 undo() 时被取消。
## [br]
## @api public
## [br]
## @since 8.0.0
const ROLLBACK_STATUS_CANCELLED: StringName = &"cancelled"

## rollback 等待异步 undo() 时超时。
## [br]
## @api public
## [br]
## @since 8.0.0
const ROLLBACK_STATUS_TIMEOUT: StringName = &"timeout"


# --- 公共变量 ---

## 默认步骤列表。
## [br]
## @api public
## [br]
## @schema steps: Array of GFSequenceStep, GFCommand, Callable, or objects with execute()/resolve().
var steps: Array = []

## 序列上下文。
## [br]
## @api public
var context: GFSequenceContext

## 当前是否正在执行。
## [br]
## @api public
var is_running: bool = false

## 等待步骤 Signal 的超时时间（秒）。小于等于 0 时表示不启用超时；
## 非有限赋值会被拒绝并保留上一次有效值。
## [br]
## @api public
## [br]
## @since 3.17.0
var signal_timeout_seconds: float = 30.0:
	set(value):
		if not is_finite(value):
			push_warning("[GFCommandSequence][command_sequence.signal_timeout_non_finite] Signal timeout must be finite.")
			return
		signal_timeout_seconds = maxf(value, 0.0)

## Signal 超时计时是否跟随 GFTimeUtility 的暂停与 time_scale。
## [br]
## @api public
var signal_timeout_respects_time_scale: bool = true

## 步骤返回失败结果时是否停止后续步骤。run() 开始时读取，运行中修改在下一次生效。
## [br]
## @api public
var stop_on_error: bool = false

## 与 stop_on_error 同时开启时，逆序补偿实现 undo() 的步骤。run() 开始时读取，运行中修改在下一次生效。
## [br]
## @api public
var rollback_on_failure: bool = false

## 最近一次运行报告。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @schema last_run_report: Dictionary { cancelled: bool, failed: bool, failed_index: int, error: String, succeeded: int, rolled_back: bool, rollback_failed: bool, rollback_status: StringName, rollback_cancelled: bool, rollback_timeout: bool, rollback_attempted_count: int, rollback_errors: Array[Dictionary], results: Array[Dictionary] } from the most recent run().
var last_run_report: Dictionary = {}


# --- 私有变量 ---

## 当前运行是否已收到取消请求。
## [br]
## @api private
## [br]
var _cancel_requested: bool = false

## 当前序列所属架构的弱引用。
## [br]
## @api private
## [br]
var _architecture_ref: WeakRef = null

## 当前正在执行的步骤值，用于取消时转发取消请求。
## [br]
## @api private
## [br]
var _current_step: Variant = null

## 当前正在回滚的步骤值，用于取消等待中的 undo。
## [br]
## @api private
## [br]
var _current_rollback_step: Variant = null

## 最近一次 Signal 等待结果，用于步骤报告与回滚状态判断。
## [br]
## @api private
## [br]
var _last_wait_result: Dictionary = {}


# --- Godot 生命周期方法 ---

## 创建指令序列。
## [br]
## @api public
## [br]
## @param p_steps: 初始步骤列表。
## [br]
## @param p_context: 初始序列上下文；为空时自动创建。
## [br]
## @schema p_steps: Array of GFSequenceStep, GFCommand, Callable, or objects with execute()/resolve().
func _init(p_steps: Array = [], p_context: GFSequenceContext = null) -> void:
	steps = p_steps.duplicate()
	context = p_context if p_context != null else GFSequenceContext.new()


# --- 公共方法 ---

## 注入架构。通常由 GFArchitecture 创建或注册时自动调用。
## [br]
## @api framework_internal
## [br]
## @param architecture: 架构实例。
func inject_dependencies(architecture: GFArchitecture) -> void:
	_architecture_ref = weakref(architecture) if architecture != null else null
	if context != null:
		context.set_architecture(architecture)


## 运行序列。
## [br]
## @api public
## [br]
## @param p_steps: 可选临时步骤列表；为空时使用 `steps`。
## [br]
## @schema p_steps: Array of GFSequenceStep, GFCommand, Callable, or objects with execute()/resolve().
func run(p_steps: Array = []) -> void:
	if is_running:
		push_warning("[GFCommandSequence][command_sequence.run_already_active] The sequence is running; repeated run() was ignored.")
		return

	var run_steps: Array = (p_steps if not p_steps.is_empty() else steps).duplicate()
	is_running = true
	_cancel_requested = false
	var reservation: GFUndoableCommand.HistoryOwnership = GFUndoableCommand.HistoryOwnership.new()
	var stop_on_failure: bool = stop_on_error
	var rollback_enabled: bool = stop_on_failure and rollback_on_failure
	var completed_steps: Array[Dictionary] = []
	var succeeded_count: int = 0
	var results: Array[Dictionary] = []
	var failed: bool = false
	var failed_index: int = -1
	var failed_error: String = ""
	sequence_started.emit()

	for index: int in range(run_steps.size()):
		_last_wait_result.clear()
		if _cancel_requested:
			break

		var step: Variant = run_steps[index]
		step_started.emit(index, step)
		if _cancel_requested:
			break
		_current_step = step
		var result: Variant = _execute_step(step, reservation)
		if _cancel_requested:
			break
		var step_record: Dictionary = { "step": step, "context": null } if rollback_enabled else {}
		if _should_wait_for_step(step, result):
			var result_signal: Signal = result
			result = await _await_signal_result_safely(
				result_signal,
				step is GFUndoableCommand,
				_accept_step_completion.bind(step_record)
			)
			if _cancel_requested and _current_step != null:
				break
		elif rollback_enabled:
			_pin_step_context(step_record)
		_current_step = null
		var step_error: String = _get_step_error(result)
		# 通知后步骤可以立即复用结果字典。报告和补偿决定都只消费通知前的终态。
		var succeeded: bool = step_error.is_empty()
		results.append(
			_make_step_report(
				index,
				succeeded,
				step_error,
				result
			)
		)
		if rollback_enabled:
			if succeeded or _should_compensate_failed_step(step, result):
				completed_steps.append(step_record)
		if succeeded:
			succeeded_count += 1
			step_completed.emit(index, step)
			continue

		failed = true
		failed_index = index
		failed_error = step_error
		step_failed.emit(
			index,
			step,
			step_error
		)
		if stop_on_failure:
			break

	_current_step = null
	var rolled_back: bool = false
	var rollback_errors: Array[Dictionary] = []
	var rollback_status: StringName = ROLLBACK_STATUS_NOT_RUN
	var rollback_cancelled: bool = false
	var rollback_timeout: bool = false
	var rollback_attempted_count: int = 0
	if failed and rollback_enabled:
		var rollback_report: Dictionary = await _rollback_steps(completed_steps)
		rollback_errors = _get_dictionary_array(rollback_report, "errors")
		rollback_status = GFVariantData.get_option_string_name(
			rollback_report,
			"status",
			ROLLBACK_STATUS_COMPLETED
		)
		rollback_cancelled = GFVariantData.get_option_bool(rollback_report, "cancelled")
		rollback_timeout = GFVariantData.get_option_bool(rollback_report, "timeout")
		rollback_attempted_count = GFVariantData.get_option_int(rollback_report, "attempted_count")
		var timed_out: bool = not _last_wait_result.is_empty() and _get_last_wait_status() == GFAsyncWaitUtility.STATUS_TIMEOUT
		if timed_out and rollback_status == ROLLBACK_STATUS_COMPLETED:
			rollback_status = ROLLBACK_STATUS_TIMEOUT
			rollback_timeout = true
		rolled_back = not timed_out
	reservation.active = false
	is_running = false

	last_run_report = {
		"cancelled": _cancel_requested,
		"failed": failed,
		"failed_index": failed_index,
		"error": failed_error,
		"succeeded": succeeded_count,
		"rolled_back": rolled_back,
		"rollback_failed": (
			rollback_status == ROLLBACK_STATUS_FAILED
			or rollback_status == ROLLBACK_STATUS_CANCELLED
			or rollback_status == ROLLBACK_STATUS_TIMEOUT
		),
		"rollback_status": rollback_status,
		"rollback_cancelled": rollback_cancelled,
		"rollback_timeout": rollback_timeout,
		"rollback_attempted_count": rollback_attempted_count,
		"rollback_errors": rollback_errors,
		"results": results,
	}
	if _cancel_requested:
		sequence_cancelled.emit()
	elif failed and stop_on_failure:
		if sequence_failed.has_connections():
			sequence_failed.emit(last_run_report.duplicate(true))
	else:
		sequence_completed.emit()


## 请求取消序列。当前步骤实现取消入口时会先收到取消请求，正在等待的 Signal 会在下一帧取消检查后停止。
## [br]
## @api public
func cancel() -> void:
	if _cancel_requested:
		return
	_cancel_requested = true
	_cancel_current_step()
	_cancel_current_rollback_step()


## 设置等待 Signal 的超时时间，并返回自身以便链式调用。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param seconds: 超时时间；小于等于 0 时表示不启用超时，非有限值会被拒绝。
## [br]
## @param respect_time_scale: 是否跟随 GFTimeUtility 的暂停与 time_scale。
## [br]
## @return 当前序列。
func with_signal_timeout(seconds: float, respect_time_scale: bool = true) -> GFCommandSequence:
	signal_timeout_seconds = seconds
	signal_timeout_respects_time_scale = respect_time_scale
	return self


## 设置下一次 run() 的失败处理策略，并返回自身以便链式调用。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param should_stop_on_error: 是否在失败结果后停止。
## [br]
## @param should_rollback_on_failure: 是否逆序调用已完成步骤 undo()。
## [br]
## @return 当前序列。
func with_failure_policy(should_stop_on_error: bool = true, should_rollback_on_failure: bool = false) -> GFCommandSequence:
	stop_on_error = should_stop_on_error
	rollback_on_failure = should_rollback_on_failure
	return self


# --- 私有/辅助方法 ---

## 按支持的对象协议执行步骤，或调用有效 Callable；其他值生成 unsupported_step 失败结果。
## [br]
## @api private
## [br]
func _execute_step(step: Variant, reservation: GFUndoableCommand.HistoryOwnership) -> Variant:
	var step_object: Object = _get_valid_step_object(step)
	if step_object != null:
		if step_object is GFUndoableCommand:
			var command: GFUndoableCommand = step_object
			if not GFUndoableCommand.admit_for_framework(command, reservation):
				var reason: String = "command_running" if GFCommand.is_running_for_framework(command) else "instance_in_history"
				return { "ok": false, "error": reason }
		if step_object is GFSequenceStep:
			if not _inject_step(step_object):
				return null
			var sequence_step: GFSequenceStep = step_object
			return sequence_step.execute(context)
		if step_object.has_method("execute"):
			if not GFCommand.begin_run_for_framework(
				step_object,
				_get_architecture_or_null()
			):
				return { "ok": false, "error": "command_running" }
			if not _inject_step(step_object):
				return GFCommand.returned_for_framework(step_object)
			return GFCommand.returned_for_framework(
				step_object,
				step_object.call("execute")
			)
		if step_object.has_method("resolve"):
			if not _inject_step(step_object):
				return null
			return step_object.call("resolve")
	if step is Callable:
		var callable: Callable = step
		if callable.is_valid():
			return callable.call()
	return _make_unsupported_step_result(step)


## 将取消请求转发给当前执行步骤。
## [br]
## @api private
## [br]
func _cancel_current_step() -> void:
	_cancel_step(_current_step)


## 将取消请求转发给当前回滚步骤。
## [br]
## @api private
## [br]
func _cancel_current_rollback_step() -> void:
	_cancel_step(_current_rollback_step)


## 若步骤是 GFSequenceStep 则传入 context 调用 cancel，否则对支持 cancel() 的对象动态调用。
## [br]
## @api private
## [br]
func _cancel_step(step: Variant) -> void:
	if step == null:
		return

	var step_object: Object = _get_valid_step_object(step)
	if step_object == null:
		return

	if step_object is GFSequenceStep:
		var sequence_step: GFSequenceStep = step_object
		sequence_step.cancel(context)
		return

	if step_object.has_method("cancel"):
		var _cancel_result: Variant = step_object.call("cancel")


## 从 Dictionary 的状态与错误字段识别失败，并把复杂错误值编码为 JSON 文本。
## [br]
## @api private
## [br]
func _get_step_error(result: Variant) -> String:
	if not (result is Dictionary):
		return ""

	var data: Dictionary = result
	var failed: bool = false
	if data.has("ok") and not GFVariantData.get_option_bool(
		data,
		"ok",
		true
	):
		failed = true
	if data.has("success") and not GFVariantData.get_option_bool(
		data,
		"success",
		true
	):
		failed = true

	var status: String = GFVariantData.get_option_string(data, "status").to_lower()
	if (
		status == "error"
		or status == "failed"
		or status == "failure"
	):
		failed = true

	if not failed:
		return ""

	var error_value: Variant = GFVariantData.get_option_value(
		data,
		"error",
		GFVariantData.get_option_value(
			data,
			"message",
			GFVariantData.get_option_value(
				data,
				"reason",
				""
			)
		)
	)
	if error_value is Dictionary or error_value is Array:
		return _GF_REPORT_VALUE_CODEC_SCRIPT.stringify_json_compatible(error_value)

	var error: String = GFVariantData.to_text(error_value)
	return error if not error.is_empty() else "Step failed."


## 构造 JSON 兼容步骤结果；存在等待记录时附加等待状态、是否完成及等待报告。
## [br]
## @api private
## [br]
func _make_step_report(
	index: int,
	ok: bool,
	error: String,
	result: Variant
) -> Dictionary:
	var report: Dictionary = {
		"index": index,
		"ok": ok,
		"error": error,
		"result": _GF_REPORT_VALUE_CODEC_SCRIPT.to_json_compatible(result),
	}
	if not _last_wait_result.is_empty():
		report["wait_result"] = _GF_REPORT_VALUE_CODEC_SCRIPT.to_json_compatible(_last_wait_result)
		report["wait_status"] = _get_last_wait_status()
		report["wait_completed"] = GFVariantData.get_option_bool(_last_wait_result, "completed")
	return report


## 为不受支持的步骤值构造 ok=false 的 unsupported_step 结果字典。
## [br]
## @api private
## [br]
func _make_unsupported_step_result(step: Variant) -> Dictionary:
	return {
		"ok": false,
		"status": "failed",
		"error": "unsupported_step",
		"type": type_string(typeof(step)),
	}


## 仅当失败结果显式请求 rollback_required 且步骤对象实现 undo() 时允许补偿失败步骤自身。
## [br]
## @api private
## [br]
func _should_compensate_failed_step(step_value: Variant, result: Variant) -> bool:
	if not (result is Dictionary):
		return false
	var result_data: Dictionary = result
	if not GFVariantData.get_option_bool(result_data, FAILED_STEP_ROLLBACK_REQUEST_KEY):
		return false
	var step: Object = _get_valid_step_object(step_value)
	return step != null and step.has_method("undo")


## 逆序调用已完成步骤的 undo()，等待异步信号，收集失败并在取消或超时时停止。
## [br]
## @api private
## [br]
func _rollback_steps(completed_steps: Array[Dictionary]) -> Dictionary:
	var rollback_errors: Array[Dictionary] = []
	var rollback_status: StringName = ROLLBACK_STATUS_COMPLETED
	var rollback_cancelled: bool = false
	var rollback_timeout: bool = false
	var attempted_count: int = 0
	var previous_wait_result: Dictionary = _last_wait_result.duplicate(true)
	for index: int in range(
		completed_steps.size() - 1,
		-1,
		-1
	):
		if _cancel_requested:
			rollback_status = ROLLBACK_STATUS_CANCELLED
			rollback_cancelled = true
			break
		var step_value: Variant = completed_steps[index]["step"]
		var step: Object = _get_valid_step_object(step_value)
		if step == null or not step.has_method("undo"):
			continue
		_last_wait_result.clear()
		var history_context: GFUndoableCommand.HistoryContext = completed_steps[index]["context"]
		var result: Variant
		if step is GFUndoableCommand and history_context == null:
			result = { "ok": false, "error": "snapshot_not_ready" }
		elif not GFCommand.begin_run_for_framework(
			step,
			_get_architecture_or_null()
		):
			history_context = null
			result = { "ok": false, "error": "command_running" }
		else:
			_current_rollback_step = step_value
			if not _inject_step(step):
				var _released: Variant = GFCommand.returned_for_framework(step)
				_current_rollback_step = null
				if _cancel_requested:
					rollback_status = ROLLBACK_STATUS_CANCELLED
					rollback_cancelled = true
					break
				continue
			attempted_count += 1
			if step is GFUndoableCommand:
				var command: GFUndoableCommand = step
				result = command.undo(history_context)
			else:
				result = step.call("undo")
			result = GFCommand.returned_for_framework(step, result)
		if result is Signal:
			var result_signal: Signal = result
			result = await _await_signal_result_safely(
				result_signal,
				step is GFUndoableCommand,
				_accept_undo_completion
			)
		_current_rollback_step = null
		var wait_status: StringName = (_get_last_wait_status() if not _last_wait_result.is_empty() else ROLLBACK_STATUS_COMPLETED)
		if not _last_wait_result.is_empty() and wait_status == GFAsyncWaitUtility.STATUS_CANCELLED:
			rollback_status = ROLLBACK_STATUS_CANCELLED
			rollback_cancelled = true
		elif not _last_wait_result.is_empty() and wait_status == GFAsyncWaitUtility.STATUS_TIMEOUT:
			rollback_status = ROLLBACK_STATUS_TIMEOUT
			rollback_timeout = true
		var step_error: String = _get_rollback_step_error(
			step,
			result,
			history_context
		)
		if _cancel_requested and rollback_status == ROLLBACK_STATUS_COMPLETED:
			rollback_status = ROLLBACK_STATUS_CANCELLED
			rollback_cancelled = true
		if not step_error.is_empty():
			if rollback_status == ROLLBACK_STATUS_COMPLETED:
				rollback_status = ROLLBACK_STATUS_FAILED
			var rollback_report: Dictionary = {
				"index": index,
				"error": step_error,
				"status": rollback_status,
				"result": _GF_REPORT_VALUE_CODEC_SCRIPT.to_json_compatible(result),
			}
			if not _last_wait_result.is_empty():
				rollback_report["wait_result"] = _GF_REPORT_VALUE_CODEC_SCRIPT.to_json_compatible(_last_wait_result)
				rollback_report["wait_status"] = wait_status
			rollback_errors.append(rollback_report)
		if rollback_cancelled or rollback_timeout:
			break
	_current_rollback_step = null
	_last_wait_result = previous_wait_result
	return {
		"errors": rollback_errors,
		"status": rollback_status,
		"cancelled": rollback_cancelled,
		"timeout": rollback_timeout,
		"attempted_count": attempted_count,
	}


## 结合 undo 返回值和 GFUndoableCommand 专用成功判定得出回滚步骤错误。
## [br]
## @api private
## [br]
func _get_rollback_step_error(
	step: Object,
	result: Variant,
	history_context: GFUndoableCommand.HistoryContext
) -> String:
	var undo_successful: bool = true
	var undo_reached_terminal: bool = (_last_wait_result.is_empty() or GFVariantData.get_option_bool(_last_wait_result, "completed"))
	if (
		undo_reached_terminal
		and step is GFUndoableCommand
		and history_context != null
	):
		var command: GFUndoableCommand = step
		undo_successful = command.is_undo_successful(result, history_context)
	var result_error: String = _get_step_error(result)
	if not result_error.is_empty():
		return result_error
	return "" if undo_successful else "undo_failed"


## 取得架构后注入依赖，每个回调后检查取消和对象存活；返回是否仍可开始执行或回滚。
## [br]
## @api private
## [br]
func _inject_step(step: Object) -> bool:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return not _cancel_requested and is_instance_valid(step)
	if step.has_method("inject_dependencies"):
		var _dependencies_injected: Variant = step.call("inject_dependencies", architecture)
		if _cancel_requested or not is_instance_valid(step):
			return false
	if step.has_method("inject"):
		var _injected: Variant = step.call("inject", architecture)
	return not _cancel_requested and is_instance_valid(step)


## 判断结果是否为等待信号；GFSequenceStep 可通过 wait_for_result 关闭该等待。
## [br]
## @api private
## [br]
func _should_wait_for_step(step: Variant, result: Variant) -> bool:
	if not (result is Signal):
		return false
	var step_object: Object = _get_valid_step_object(step)
	if step_object is GFSequenceStep:
		var sequence_step: GFSequenceStep = step_object
		return sequence_step.wait_for_result
	return true


## 通过实例守卫返回仍有效的 Object 步骤；无效或非 Object 值返回 null。
## [br]
## @api private
## [br]
func _get_valid_step_object(step: Variant) -> Object:
	return _INSTANCE_GUARD._get_live_object(step)


## 完成凭证的私有投递先于公开回调。取消先到时继续走原取消路径。
## [br]
## @api private
func _accept_step_completion(step_record: Dictionary) -> void:
	if not _cancel_requested:
		_current_step = null
	if not step_record.is_empty():
		_pin_step_context(step_record)


## 已经交付终态的撤销不能再次收到取消钩子。
## [br]
## @api private
func _accept_undo_completion() -> void:
	_current_rollback_step = null


## 在同步返回或收到完成信号时固定本次执行。未就绪的步骤不能借用后来捕获的快照。
## [br]
## @api private
func _pin_step_context(step_record: Dictionary) -> void:
	var completed: Object = _get_valid_step_object(step_record["step"])
	if completed is GFUndoableCommand:
		var command: GFUndoableCommand = completed
		if GFUndoableCommand.snapshot_ready_for_framework(command):
			step_record["context"] = command.current_context_for_framework()


## 等待 Signal payload 并应用取消、超时和时钟配置，保存等待报告并规范化完成参数。
## [br]
## @api private
## [br]
func _await_signal_result_safely(
	result_signal: Signal,
	undoable: bool,
	on_payload: Callable
) -> Variant:
	var options: Dictionary = {
		"capture_payload": true,
		"on_payload": on_payload if undoable else Callable(),
		"should_continue": _should_continue_waiting,
		"time_utility": _get_time_utility(),
		"timeout_seconds": signal_timeout_seconds,
		"respect_time_scale": signal_timeout_respects_time_scale,
		"timeout_warning": "[GFCommandSequence][command_sequence.signal_wait_timeout] Signal wait timed out; the sequence marked the current step as failed.",
	}
	var wait_result: Dictionary
	if undoable:
		wait_result = await GFUndoableCommand.Completion.wait_for_framework(result_signal, options)
	else:
		wait_result = await _GF_ASYNC_WAIT_SUPPORT.await_signal_state(result_signal, options)
	_last_wait_result = wait_result.duplicate(true)
	if not GFVariantData.get_option_bool(wait_result, "completed"):
		return {
			"ok": false,
			"status": _get_last_wait_status(),
			"error": String(_get_last_wait_status()),
			"wait_result": wait_result.duplicate(true),
		}
	return _normalize_signal_result(GFVariantData.get_option_array(wait_result, "args"))


## 从等待报告读取 status；缺失时根据完成、取消状态回退到 completed、cancelled 或 timeout。
## [br]
## @api private
## [br]
func _get_last_wait_status() -> StringName:
	var status: StringName = GFVariantData.get_option_string_name(_last_wait_result, "status")
	if status != &"":
		return status
	if GFVariantData.get_option_bool(_last_wait_result, "completed"):
		return GFAsyncWaitUtility.STATUS_COMPLETED
	if _cancel_requested:
		return GFAsyncWaitUtility.STATUS_CANCELLED
	return GFAsyncWaitUtility.STATUS_TIMEOUT


## 将 Signal 参数列表规范化：非数组原样返回，零参数返回 null，单参数解包，多参数保留数组。
## [br]
## @api private
## [br]
func _normalize_signal_result(args: Variant) -> Variant:
	if not (args is Array):
		return args
	var values: Array = args
	if values.is_empty():
		return null
	if values.size() == 1:
		return values[0]
	return values


## 从指定字典数组中复制 Dictionary 元素并过滤其他类型。
## [br]
## @api private
## [br]
static func _get_dictionary_array(source: Dictionary, key: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for value: Variant in GFVariantData.get_option_array(source, key):
		if value is Dictionary:
			var entry: Dictionary = value
			result.append(entry.duplicate(true))
	return result


## 通过所属架构取得 GFTimeUtility；架构或 Utility 不可用时返回 null。
## [br]
## @api private
## [br]
func _get_time_utility() -> GFTimeUtility:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return null
	var utility: Object = architecture.get_utility(GFTimeUtility)
	if utility is GFTimeUtility:
		var time_utility: GFTimeUtility = utility
		return time_utility
	return null


## 只要当前运行尚未收到取消请求，就继续异步等待。
## [br]
## @api private
## [br]
func _should_continue_waiting() -> bool:
	return not _cancel_requested


## 优先从架构弱引用、再从 context、最后从 GFAutoload 取得架构实例。
## [br]
## @api private
## [br]
func _get_architecture_or_null() -> GFArchitecture:
	if _architecture_ref != null:
		var architecture_value: Object = _architecture_ref.get_ref()
		if architecture_value is GFArchitecture:
			var architecture: GFArchitecture = architecture_value
			return architecture
	if context != null:
		return context.get_architecture()
	return GFAutoload.get_architecture_or_null()
