# 单个等待步骤的运行状态。时限结论和生产者的实际终态独立保存。
extends RefCounted


# --- 私有变量 ---

## 步骤的编排结果，由调用方持有。
## [br]
## @api private
var _output_ref: WeakRef

## 当前生产者的执行句柄。
## [br]
## @api private
var _source: GFActionExecution

## 原动作超时时启动的一次兜底定义。
## [br]
## @api private
var _fallback: Object

## 步骤独立选择的恢复方式。
## [br]
## @api private
var _recovery: GFActionStep.TimeoutPolicy

## 剩余等待秒数。
## [br]
## @api private
var _remaining: float

## 写入权移交和兜底的总时间预算。
## [br]
## @api private
var _fallback_budget: float

## 实际时间或游戏时间的选择。
## [br]
## @api private
var _real_time: bool

## 游戏为表现层提供的可选时钟。
## [br]
## @api private
var _time: GFTimeUtility

## 向兜底注入的架构。
## [br]
## @api private
var _architecture: GFArchitecture

## 显式暂停会冻结当前等待预算。
## [br]
## @api private
var _paused: bool = false

## 原等待的超时结论在取消回调之前锁定。
## [br]
## @api private
var _timed_out: bool = false

## 兜底已经启动，禁止再次恢复。
## [br]
## @api private
var _in_fallback: bool = false

## 正处于重入敏感的兜底启动调用中。
## [br]
## @api private
var _launching: bool = false

## 回退尚在启动钩子中时收到的结束请求。
## [br]
## @api private
var _finish_when_started: bool = false

## 请求停止的原因，直到生产者确认。
## [br]
## @api private
var _cancel_reason: StringName = &""

## 提供本次等待的逐帧时钟。
## [br]
## @api private
var _clock: SceneTree

## 上一帧的单调时钟读数。
## [br]
## @api private
var _last_usec: int


# --- 层内方法 ---

## 启动动作并以明确的失败结果报告无效的执行协议。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param action: 待启动的动作或重复动作定义。
## [br]
## @param architecture: 本次动作注入的架构实例。
## [br]
## @param active: 返回当前代际是否还有效的回调。
## [br]
## @param inject: 是否在启动前注入架构。
## [br]
## @return 本次执行的句柄，启动失败时含原因。
static func launch(
	action: Object,
	architecture: GFArchitecture,
	active: Callable = Callable(),
	inject: bool = true
) -> GFActionExecution:
	if not is_instance_valid(action) or not action.has_method("execute"):
		return GFActionExecution.failure("invalid_action")
	if inject and action.has_method("inject_dependencies"):
		action.call("inject_dependencies", architecture)
	if active.is_valid() and not GFVariantData.to_bool(active.call()):
		return GFActionExecution.failure("replaced")
	if action.has_method("can_execute") and not GFVariantData.to_bool(action.call("can_execute")):
		return _Inapplicable.new()
	if active.is_valid() and not GFVariantData.to_bool(active.call()):
		return GFActionExecution.failure("replaced")
	var value: Variant = action.call("execute")
	if value is GFActionExecution:
		var execution: GFActionExecution = value
		if execution.claim_start():
			return execution
		return GFActionExecution.failure("reused_execution_result")
	return GFActionExecution.failure("invalid_execution_result")


## 绑定已经启动的生产者。仅运行中的等待步骤需要监听与时钟。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param source: 实际生产结果的执行句柄。
## [br]
## @param step: 本次等待采用的时限和恢复策略。
## [br]
## @param owner: 持有待清理执行的生命周期所有者。
## [br]
## @param architecture: 本次动作注入的架构实例。
## [br]
## @param active: 检查原编排是否仍允许启动回退。
## [br]
## @return 本次执行的句柄，启动失败时含原因。
func watch(
	source: GFActionExecution,
	step: GFActionStep,
	owner: GFActionExecutionOwner,
	architecture: GFArchitecture,
	active: Callable
) -> GFActionExecution:
	var output: _WaitResult = _WaitResult.new(self)
	_output_ref = weakref(output)
	_source = source
	output._set_scope(owner, active)
	_architecture = architecture
	if architecture != null:
		var utility: Object = architecture.get_utility(GFTimeUtility)
		if utility is GFTimeUtility:
			_time = utility
	_remaining = step.timeout_seconds if step != null else 30.0
	_real_time = step != null and step.use_real_time
	_recovery = step.timeout_policy if step != null else GFActionStep.TimeoutPolicy.STOP
	_fallback = step.fallback_action if step != null else null
	_fallback_budget = step.fallback_timeout_seconds if step != null else 30.0
	output.track_writer(source)
	_observe(source)
	if output.is_pending():
		var loop: MainLoop = Engine.get_main_loop()
		if loop is SceneTree:
			_clock = loop
			_last_usec = Time.get_ticks_usec()
			var _tick: Error = _clock.process_frame.connect(_on_frame) as Error
			var _end: Error = output.completed.connect(
				_stop_clock,
				CONNECT_ONE_SHOT as Object.ConnectFlags
			) as Error
		else:
			_source.request_cancel(&"missing_scene_tree")
			var _settled: bool = output.fail("missing_scene_tree")
	return output


## 仅将暂停、取消或强制完成交给正在执行的生产者。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param output: 本轮编排对外发布的执行结果。
## [br]
## @param operation: 请求取消、暂停、恢复或落实终点。
## [br]
## @param reason: 取消原因。
func control_action_execution(
	output: GFActionExecution,
	operation: StringName,
	reason: StringName
) -> void:
	match operation:
		&"cancel":
			_cancel_reason = reason
			_source.request_cancel(reason)
			if (
				not _launching
				and _source.has_stopped_writing()
				and output.is_pending()
			):
				var _settled: bool = output.cancel(reason)
		&"pause":
			_charge_elapsed()
			_paused = true
			if not _launching:
				_source.request_pause()
		&"resume":
			_charge_elapsed()
			_paused = false
			if not _launching:
				_source.request_resume()
		&"finish":
			if _paused:
				_charge_elapsed()
				_paused = false
				if not _launching:
					_source.request_resume()
			if _launching:
				_finish_when_started = true
			elif output.is_pending() and _owns_step():
				_source.request_finish()


# --- 私有/辅助方法 ---

## 读取本轮编排句柄。
## [br]
## @api private
func _output() -> _WaitResult:
	var value: Variant = _output_ref.get_ref()
	if value is _WaitResult:
		return value
	return null


## 先检查可查询的终态，再为异步阶段订阅一次。
## [br]
## @api private
func _observe(source: GFActionExecution) -> void:
	if source.is_completed():
		_on_source_completed(source)
		return
	var _connected: Error = source.completed.connect(
		_on_source_completed,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error


## 结算时立即解除本轮计时。
## [br]
## @api private
func _stop_clock(_completion: GFAsyncCompletion) -> void:
	if is_instance_valid(_clock) and _clock.process_frame.is_connected(_on_frame):
		_clock.process_frame.disconnect(_on_frame)
	_clock = null


## 先固定超时事实，之后的同步取消通知也属于旧执行。
## [br]
## @api private
func _expire(output: _WaitResult) -> void:
	if _timed_out:
		output._retain_writer(_source)
		var reason: String = "fallback_timeout" if _in_fallback or _source.has_stopped_writing() else "writer_still_active"
		var _failed: bool = output.fail(
			reason,
			{ "action": &"timed_out", "fallback": reason }
		)
		_source.request_cancel(StringName(reason))
		return
	_timed_out = true
	_remaining += _fallback_budget
	output._retain_writer(_source)
	_source.request_cancel(&"timeout")
	if output.is_completed():
		return
	match _recovery:
		GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE:
			output._skipped = true
			var _cancelled: bool = output.cancel(
				&"timeout",
				{ "action": &"timed_out", "step": &"skipped" }
			)
		GFActionStep.TimeoutPolicy.FALLBACK:
			if _remaining <= 0.0:
				_expire(output)
			elif _source.has_stopped_writing():
				_start_fallback(output)
		_:
			var _failed: bool = output.fail(
				"timeout",
				{ "action": &"timed_out", "step": &"stopped" }
			)


## 控制回调返回后重新核验本轮编排。
## [br]
## @api private
func _owns_step() -> bool:
	var output: _WaitResult = _output()
	return output != null and output._owns_step()


## 回退在执行依赖注入和启动条件后复核原编排与当前等待。
## [br]
## @api private
func _can_start_fallback() -> bool:
	_charge_elapsed()
	var output: _WaitResult = _output()
	return (
		output != null
		and output.is_pending()
		and _remaining > 0.0
		and _cancel_reason == &""
		and _owns_step()
	)


## 旧执行确认停止写入后，启动一次兜底并检查重入期间的取消。
## [br]
## @api private
func _start_fallback(output: _WaitResult) -> void:
	if (
		_in_fallback
		or _cancel_reason != &""
		or output.is_completed()
	):
		return
	_charge_elapsed()
	if _remaining <= 0.0:
		_expire(output)
		return
	_in_fallback = true
	_launching = true
	output.begin_writer_start()
	var fallback: GFActionExecution = launch(
		_fallback,
		_architecture,
		_can_start_fallback
	)
	_launching = false
	_source = fallback
	output.end_writer_start(fallback)
	if not _can_start_fallback():
		output._retain_writer(fallback)
		fallback.request_cancel(_cancel_reason if _cancel_reason != &"" else &"replaced")
	elif _finish_when_started:
		fallback.request_finish()
	elif _paused:
		fallback.request_pause()
	if output.is_pending():
		_observe(fallback)


## 对同一个倒计时扣除上次采样以来的有效时长，回退启动和完成共用原余额。
## [br]
## @api private
func _charge_elapsed() -> void:
	if _clock == null:
		return
	var now_usec: int = Time.get_ticks_usec()
	if (
		not _launching
		and (
			not _timed_out
			or _in_fallback
		)
		and _source.is_completed()
	):
		now_usec = _source.get_completed_ticks_usec()
	if now_usec <= _last_usec:
		return
	var elapsed: float = float(now_usec - _last_usec) / 1000000.0
	_last_usec = now_usec
	if _paused:
		return
	if not _real_time:
		if (
			(
				_time != null
				and _time.is_paused
			)
			or (
				_time == null
				and _clock.paused
			)
		):
			return
		elapsed *= _time.time_scale if _time != null else Engine.time_scale
	_remaining -= elapsed


# --- 信号处理函数 ---

## 按真实经过的时间计算本步骤的等待预算。
## [br]
## @api private
func _on_frame() -> void:
	var output: _WaitResult = _output()
	if output == null or output.is_completed():
		return
	_charge_elapsed()
	if _cancel_reason != &"":
		if _source.has_stopped_writing():
			var _cancelled: bool = output.cancel(_cancel_reason)
		return
	if _paused:
		return
	if _remaining <= 0.0:
		_expire(output)
	elif (
		_timed_out
		and not _in_fallback
		and _source.has_stopped_writing()
		and _cancel_reason == &""
	):
		_start_fallback(output)


## 传递生产者的明确终态，超时后保留原动作与兜底的两个结果。
## [br]
## @api private
func _on_source_completed(completion: GFAsyncCompletion) -> void:
	var output: _WaitResult = _output()
	if (
		output == null
		or output.is_completed()
		or _launching
		or completion != _source
	):
		return
	if _cancel_reason != &"":
		if _source.has_stopped_writing():
			var _cancelled: bool = output.cancel(_cancel_reason)
		return
	if _timed_out and not _in_fallback:
		return
	_charge_elapsed()
	if _remaining <= 0.0:
		_expire(output)
		return
	var metadata: Dictionary = completion.get_metadata()
	if _in_fallback:
		metadata = { "action": &"timed_out", "fallback": completion.get_debug_snapshot() }
	if completion.is_successful():
		var _succeeded: bool = output.succeed(
			completion.get_result(),
			metadata
		)
	elif completion.is_cancelled():
		var _cancelled: bool = output.cancel(
			completion.get_cancel_reason(),
			metadata,
			completion.get_result()
		)
	else:
		var _failed: bool = output.fail(
			completion.get_error(),
			metadata
		)


# --- 内部类 ---

## 前置条件未满足，本次启动没有调用动作的 execute。
## [br]
## @api private
class _Inapplicable extends GFActionExecution:


	# --- Godot 生命周期方法 ---

	func _init() -> void:
		var _settled: bool = cancel(
			&"not_applicable",
			{ "action": &"not_started", "step": &"skipped" }
		)


## 超时跳过的动作保留取消结论，允许编排进入下一步。
## [br]
## @api private
class _WaitResult extends GFActionExecution:


	# --- 私有变量 ---

	## 本步的超时恢复策略已决定跳过。
	## [br]
	## @api private
	var _skipped: bool = false

	## 当前负责清理仍在写入的生产者的所有者。
	## [br]
	## @api private
	var _owner_ref: WeakRef

	## 当前所有者允许继续启动本步工作的条件。
	## [br]
	## @api private
	var _active: Callable


	# --- 私有/辅助方法 ---

	## 同时交接运行资格和后续生产者的清理责任。
	## [br]
	## @api private
	func _set_scope(owner: GFActionExecutionOwner, active: Callable) -> void:
		_owner_ref = weakref(owner) if owner != null else null
		_active = active


	## 当前生命周期允许继续执行本步。
	## [br]
	## @api private
	func _owns_step() -> bool:
		if _active.is_null():
			return true
		return _active.is_valid() and GFVariantData.to_bool(_active.call())


	## 将仍可能需要清理的生产者交给当前所有者。
	## [br]
	## @api private
	func _retain_writer(execution: GFActionExecution) -> void:
		if _owner_ref == null:
			return
		var value: Variant = _owner_ref.get_ref()
		if value is GFActionExecutionOwner:
			var owner: GFActionExecutionOwner = value
			var _adopted: bool = owner.adopt(execution)
