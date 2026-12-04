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
var _recovery_budget: float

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

## 当前调用需要安全接管下一步的写入。
## [br]
## @api private
var _wait_for_handoff: bool = true

## 主动作的赢家已按时锁定，时钟现在跟踪停写确认。
## [br]
## @api private
var _in_handoff: bool = false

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

## 本步骤开始观察执行的时刻，已在运行的竞速从此处起承担交接预算。
## [br]
## @api private
var _watch_started_usec: int

## 当前阶段用尽预算的单调时刻，供延迟传播的结果核对。
## [br]
## @api private
var _exhausted_usec: int = -1

## 一次长采样同时跨过主预算与恢复预算时，保留第二个截止时刻。
## [br]
## @api private
var _recovery_exhausted_usec: int = -1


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
	if not is_instance_valid(action) or not action.has_method("execute"):
		return GFActionExecution.failure("invalid_action")
	if action.has_method("can_execute"):
		if not GFVariantData.to_bool(action.call("can_execute")):
			return GFActionExecution.inapplicable()
	if active.is_valid() and not GFVariantData.to_bool(active.call()):
		return GFActionExecution.failure("replaced")
	if not is_instance_valid(action) or not action.has_method("execute"):
		return GFActionExecution.failure("invalid_action")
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
## @param architecture: 本次动作注入的架构实例。
## [br]
## @param active: 检查原编排是否仍允许启动回退。
## [br]
## @param wait_for_handoff: 是否在发布步骤结果前等待竞速落败分支交还写入权。
## [br]
## @return 本次执行的句柄，启动失败时含原因。
func watch(
	source: GFActionExecution,
	step: GFActionStep,
	architecture: GFArchitecture,
	active: Callable,
	wait_for_handoff: bool
) -> GFActionExecution:
	var output: _WaitResult = _WaitResult.new(self)
	_output_ref = weakref(output)
	_source = source
	output._active = active
	_architecture = architecture
	_wait_for_handoff = wait_for_handoff
	_configure_clock(step, architecture)
	_recovery = step.timeout_policy if step != null else GFActionStep.TimeoutPolicy.STOP
	_fallback = step.fallback_action if step != null else null
	output.track_writer(source)
	_watch_started_usec = Time.get_ticks_usec()
	_last_usec = _watch_started_usec
	_observe(source)
	if output.is_pending():
		if _clock != null:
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
			# 已放弃启动兜底的权利，仍可写入的生产者由 output.track_writer 跟踪。
			output.confirm_writes_stopped()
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


## 以本步骤的恢复预算等待指定执行交还写入权，按实际确认时间裁决最后一帧。
## [br]
## @api layer_internal
## [br]
## @layer extensions/action_queue
## [br]
## @param writers: 关联原执行和启动中写入者的结果。
## [br]
## @param step: 本次执行捕获的步骤配置，空值使用默认预算。
## [br]
## @param architecture: 提供游戏时钟的架构。
## [br]
## @param requested_usec: 发出手动跳过请求时的单调时刻。
## [br]
## @param active: 判断调用方是否仍拥有该处理轮次。
## [br]
## @return 停写确认准时返回空值，其他情况返回原因。
func wait_for_writers(
	writers: GFActionExecution,
	step: GFActionStep,
	architecture: GFArchitecture,
	requested_usec: int,
	active: Callable
) -> StringName:
	_configure_clock(step, architecture)
	_remaining = _recovery_budget
	_last_usec = requested_usec
	if not is_finite(_remaining) or _remaining <= 0.0:
		return &"invalid_recovery_timeout"
	while active.is_valid() and GFVariantData.to_bool(active.call()):
		var stopped: int = writers.get_writes_stopped_ticks_usec()
		if _clock == null:
			return &"" if stopped >= 0 else &"missing_scene_tree"
		_charge_to(stopped if stopped >= 0 else Time.get_ticks_usec())
		if _remaining <= 0.0 and _missed_cutoff(stopped):
			return &"writer_still_active" if stopped < 0 else &"writer_stop_timeout"
		if stopped >= 0:
			return &""
		await _clock.process_frame
	return &"replaced"


# --- 私有/辅助方法 ---

## 捕获一次步骤使用的处理时钟、主时限与恢复时限。
## [br]
## @api private
func _configure_clock(step: GFActionStep, architecture: GFArchitecture) -> void:
	_clock = Engine.get_main_loop() as SceneTree
	if architecture != null:
		var utility: Object = architecture.get_utility(GFTimeUtility)
		if utility is GFTimeUtility:
			_time = utility
	_remaining = step.timeout_seconds if step != null else 30.0
	_real_time = step != null and step.use_real_time
	_recovery_budget = step.recovery_timeout_seconds if step != null else 30.0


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
		var reason: String = "writer_still_active"
		var metadata: Dictionary = { "action": &"timed_out", "step": &"stopped" }
		if _recovery == GFActionStep.TimeoutPolicy.FALLBACK:
			if _in_fallback or _source.has_stopped_writing():
				reason = "fallback_timeout"
			metadata = { "action": &"timed_out", "fallback": reason }
		elif _source.has_stopped_writing():
			reason = "writer_stop_timeout"
		var _failed: bool = output.fail(reason, metadata)
		_source.request_cancel(StringName(reason))
		return
	_timed_out = true
	_exhausted_usec = _recovery_exhausted_usec
	_remaining += _recovery_budget
	_source.request_cancel(&"timeout")
	if output.is_completed() or output.is_cancellation_requested():
		return
	if _recovery == GFActionStep.TimeoutPolicy.STOP:
		var _failed: bool = output.fail(
			"timeout",
			{ "action": &"timed_out", "step": &"stopped" }
		)
		return
	_charge_elapsed()
	if _deadline_reached():
		_expire(output)
	elif not _paused and _source.has_stopped_writing():
		_finish_handoff(output)


## 旧生产者交还写权限后才允许跳过或启动兜底。
## [br]
## @api private
func _finish_handoff(output: _WaitResult) -> void:
	if _recovery == GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE:
		output._skipped = true
		var _cancelled: bool = output.cancel(
			&"timeout",
			{ "action": &"timed_out", "step": &"skipped" }
		)
	else:
		_start_fallback(output)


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
		and not _deadline_reached()
		and not output.is_cancellation_requested()
		and _owns_step()
	)


## 旧执行确认停止写入后，启动一次兜底并检查重入期间的取消。
## [br]
## @api private
func _start_fallback(output: _WaitResult) -> void:
	if (
		_in_fallback
		or output.is_cancellation_requested()
		or output.is_completed()
	):
		return
	_charge_elapsed()
	if _remaining <= 0.0:
		_expire(output)
		return
	GFActionExecution.begin_result_propagation()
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
		fallback.request_cancel(_cancel_reason if output.is_cancellation_requested() else &"replaced")
	elif _finish_when_started:
		fallback.request_finish()
	elif _paused:
		fallback.request_pause()
	if output.is_pending():
		_observe(fallback)
	GFActionExecution.end_result_propagation()


## 对同一个倒计时扣除上次采样以来的有效时长，回退启动和完成共用原余额。
## [br]
## @api private
func _charge_elapsed() -> void:
	if _clock == null:
		return
	if (
		_wait_for_handoff
		and not _launching
		and not _in_handoff
		and (
			not _timed_out
			or _in_fallback
		)
	):
		var handoff: GFActionExecution._RaceHandoff = _source._race_handoff
		if handoff != null:
			_charge_to(handoff._winner_ticks_usec)
			if _remaining > 0.0 or handoff._winner_ticks_usec < _exhausted_usec:
				_in_handoff = true
				if not _in_fallback:
					_remaining = _recovery_budget
					_exhausted_usec = -1
					_last_usec = maxi(handoff._locked_usec, _watch_started_usec)
	var committed: int = _stage_result_ticks_usec()
	_charge_to(committed if committed >= 0 else Time.get_ticks_usec())


## 按步骤选择的时钟与暂停状态，将时限计至指定的单调时间戳。
## [br]
## @api private
func _charge_to(now_usec: int) -> void:
	if now_usec <= _last_usec:
		return
	var interval_usec: int = now_usec - _last_usec
	var elapsed: float = float(interval_usec) / 1000000.0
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
	if not _timed_out and not _in_handoff:
		var total_remaining: float = _remaining + _recovery_budget
		if total_remaining > 0.0 and elapsed >= total_remaining:
			_recovery_exhausted_usec = now_usec - interval_usec + ceili(float(interval_usec) * (total_remaining / elapsed))
	if _remaining > 0.0 and elapsed >= _remaining:
		_exhausted_usec = now_usec - interval_usec + ceili(float(interval_usec) * (_remaining / elapsed))
	_remaining -= elapsed


## 耗尽预算后，以源结果真正提交的时刻区分准时完成和超时。
## [br]
## @api private
func _deadline_reached() -> bool:
	if _remaining > 0.0:
		return false
	return _missed_cutoff(_stage_result_ticks_usec())


## 预算耗尽后，确认先于截止才可推进；负值表示仍未交接。
## [br]
## @api private
func _missed_cutoff(committed: int) -> bool:
	return committed < 0 or committed >= _exhausted_usec


## 主等待与兜底按执行终态计时，跳过交接按真实停写时刻计时。
## [br]
## @api private
func _stage_result_ticks_usec() -> int:
	if _launching:
		return -1
	if _in_handoff:
		return _source._race_handoff._stopped_ticks_usec()
	if _timed_out and not _in_fallback:
		if _recovery == GFActionStep.TimeoutPolicy.SKIP_AND_CONTINUE:
			return _source.get_writes_stopped_ticks_usec()
		return -1
	return _source.get_effective_completion_ticks_usec() if _source.is_completed() else -1


## 主动作已经有赢家。停写预算耗尽时停止本步骤，并保留竞速的原始结果。
## [br]
## @api private
func _check_race_handoff(output: _WaitResult) -> void:
	if _paused:
		return
	var stopped: int = _source._race_handoff._stopped_ticks_usec()
	if _deadline_reached():
		var reason: String = "writer_still_active" if stopped < 0 else "writer_stop_timeout"
		var winner: Dictionary = _source.get_debug_snapshot()
		var details: Dictionary = {
			"handoff": &"timed_out",
			"step": &"stopped",
			"winner": winner,
		}
		if _in_fallback:
			details["action"] = &"timed_out"
			details["fallback"] = winner
		var _failed: bool = output.fail(reason, details)
	elif stopped >= 0:
		_forward_source(output)


## 保留实际赢家的结果及提交次序，兜底另外记录主动作超时。
## [br]
## @api private
func _forward_source(output: _WaitResult) -> void:
	var metadata: Dictionary = {}
	if _in_fallback:
		metadata = { "action": &"timed_out", "fallback": _source.get_debug_snapshot() }
	output.settle_from(
		_source,
		metadata,
		true,
		not _in_fallback
	)


# --- 信号处理函数 ---

## 按真实经过的时间计算本步骤的等待预算。
## [br]
## @api private
func _on_frame() -> void:
	var output: _WaitResult = _output()
	if output == null or output.is_completed():
		return
	_charge_elapsed()
	if output.is_cancellation_requested():
		if _source.has_stopped_writing():
			var _cancelled: bool = output.cancel(_cancel_reason)
		return
	if _paused:
		return
	if _in_handoff:
		if _source.is_completed():
			_check_race_handoff(output)
	elif _deadline_reached():
		_expire(output)
	elif (
		_timed_out
		and not _in_fallback
		and _source.has_stopped_writing()
	):
		_finish_handoff(output)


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
	if output.is_cancellation_requested():
		if _source.has_stopped_writing():
			var _cancelled: bool = output.cancel(_cancel_reason)
		return
	if _timed_out and not _in_fallback:
		return
	_charge_elapsed()
	if _in_handoff:
		_check_race_handoff(output)
		return
	if _deadline_reached():
		_expire(output)
		return
	_forward_source(output)


# --- 内部类 ---

## 超时跳过的动作保留取消结论，允许编排进入下一步。
## [br]
## @api private
class _WaitResult extends GFActionExecution:


	# --- 私有变量 ---

	## 本步的超时恢复策略已决定跳过。
	## [br]
	## @api private
	var _skipped: bool = false

	## 当前所有者允许继续启动本步工作的条件。
	## [br]
	## @api private
	var _active: Callable


	# --- 私有/辅助方法 ---

	## 当前生命周期允许继续执行本步。
	## [br]
	## @api private
	func _owns_step() -> bool:
		if _active.is_null():
			return true
		return _active.is_valid() and GFVariantData.to_bool(_active.call())
