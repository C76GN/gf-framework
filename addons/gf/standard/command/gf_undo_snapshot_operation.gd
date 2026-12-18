## GFUndoSnapshotOperation: 调用方驱动的撤销快照捕获或命令历史传输。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 13.0.0
class_name GFUndoSnapshotOperation
extends RefCounted


# --- 常量 ---

## 三种策略共用的捕获流程。
## [br]
## @api private
const _CAPTURE = preload("res://addons/gf/standard/command/gf_undo_snapshot_capture.gd")

## 统一控制批次推进、预算、取消和发布。
## [br]
## @api private
const _CURSOR = preload("res://addons/gf/standard/command/gf_undo_capture_cursor.gd")


# --- 私有变量 ---

## 有效期间持有来源，收回时禁止再读取。
## [br]
## @api private
var _source: GFUndoSnapshotSource

## 从请求开始计费的整次预算。
## [br]
## @api private
var _total: GFExecutionBudget

## 捕获时固定的原始步数和期限。
## [br]
## @api private
var _allowance: GFExecutionBudget.OperationAllowance

## 整次操作开始时的预算违规记录。
## [br]
## @api private
var _total_violations: int = 0

## 本次推进开始时的预算违规记录。
## [br]
## @api private
var _frame_violations: int = 0

## 整次预算从创建操作开始追踪，单次预算只在当前推进期间追踪。
## [br]
## @api private
var _total_revision: int = 0

## 此次推进开始时预算记录的取消次数。
## [br]
## @api private
var _frame_revision: int = 0

## 只有命令持有提交资格。
## [br]
## @api private
var _publish: Callable

## 所有未提交数据随操作结束释放。
## [br]
## @api private
var _capture: _CURSOR

## 历史恢复持有的操作锁在所有出口释放。
## [br]
## @api private
var _close: Callable

## 终态只能写一次。
## [br]
## @api private
var _status: StringName = &"idle"

## 终态留存的计量，不持有快照。
## [br]
## @api private
var _report: Dictionary = {}

## 当前或终止时所在的阶段。
## [br]
## @api private
var _stage: StringName = &"preflight"

## 防止取消视图或时钟重入推进。
## [br]
## @api private
var _running: bool = false

## 整次与本次推进共用的单次提交资格。
## [br]
## @api private
var _publication: GFCancellationView.Publication = GFCancellationView.Publication.new()


# --- Godot 生命周期方法 ---

## 在认领来源、替换旧请求或通知历史监听器之前固定整次预算。
## [br]
## @api framework_internal
## [br]
## @param total: 整次操作的预算，省略时仅使用每次推进的预算。
func _init(total: GFExecutionBudget = null) -> void:
	_total = total
	if total != null:
		_allowance = GFExecutionBudget.OperationAllowance.new(total)
	_total_violations = GFExecutionBudget.violation_revision_for_framework(total)
	_total_revision = GFExecutionBudget.cancellation_revision_for_framework(total)


## 未推进到终态的最后一个句柄消失时，丢弃候选数据。
## [br]
## @api private
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _close.is_valid():
		_close.call()


# --- 公共方法 ---

## 本次推进固定入口剩余步数和原始期限。可收紧额度，放宽或重置不能延长本次推进。只有帧额度耗尽时才保留游标，下一次应传入新预算。
## [br]
## 预算检查后轮询两种视图，再与 GF 令牌、后台任务的取消登记同步裁决。
## 取消先于换绑或提交时仍会终止捕获。先解绑的旧来源不再生效。先取得提交资格则之后的取消不回滚。自定义纯轮询视图只保证检查点语义。
## 命令、操作和预算由同一线程串行使用。跨线程取消请通过后台任务的取消入口。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param budget: 至少设置一个正数的 max_steps 或 max_elapsed_msec，取消令牌触发时终止整个操作。
## [br]
## @return pending、succeeded、failed 或 cancelled。
func step(budget: GFExecutionBudget) -> StringName:
	if _status != &"pending" or _running:
		return _status
	if not _bounded(budget) or budget == _total:
		_fail("invalid_policy")
		return _status
	_run(budget)
	return _status


## 在操作所属线程取消尚未取得提交资格的捕获，并丢弃未提交结果。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 本次取消生效时为 true。
func cancel() -> bool:
	if _status != &"pending" or not _publication.cancel():
		return false
	_fail("execution_interrupted", true)
	return true


## 获取当前状态，终态的重复推进不会再次提交。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return pending、succeeded、failed 或 cancelled。
func get_status() -> StringName:
	return _status


## 获取下一步或结束时所在阶段。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return preflight、index、copy 或 commit。历史操作还包括 entry 和 build。
func get_stage() -> StringName:
	return _stage


## 获取结果外壳的浅副本。只有成功的历史保存提供 data，其所有权交给调用方。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 成功或首次失败的报告，等待推进时 error_kind 为 pending。
## [br]
## @schema return: Dictionary with ok, error_kind and error_path. Snapshots add limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth. History adds stack, index and data only on successful serialization.
func get_result() -> Dictionary:
	var result: Dictionary = _report.duplicate()
	if _status == &"pending":
		result["ok"] = false
		result["error_kind"] = "pending"
	return result


# --- 框架内部方法 ---

## 认领来源并准备游标，暂不扫描。
## [br]
## @api framework_internal
## [br]
## @param source: 仅供此操作读取的独占输入。
## [br]
## @param limits: 写入与独立预检共用的限制。
## [br]
## @schema limits: Dictionary with max_items, max_depth and max_estimated_bytes.
## [br]
## @param publish: 命令提供的一次性提交入口。
## [br]
## @param close: 状态固定后通知命令。
func prepare_for_framework(
	source: GFUndoSnapshotSource,
	limits: Dictionary,
	publish: Callable,
	close: Callable
) -> void:
	if _status != &"idle":
		return
	var capture: _CAPTURE = _CAPTURE.new(
		source.data_for_framework() if source != null else null,
		limits
	)
	prepare_cursor_for_framework(
		capture,
		publish,
		source,
		close
	)
	if source == null:
		_fail("source_changed")


## 为一个操作设置唯一游标。历史保存没有外部输入，恢复与快照写入必须认领独占来源。
## [br]
## @api framework_internal
## [br]
## @param cursor: 仅在本操作内可推进的游标。
## [br]
## @param publish: 获得资格之后的同步提交函数。
## [br]
## @param source: 可收回的独占来源。
## [br]
## @param close: 可选释放回调。
func prepare_cursor_for_framework(
	cursor: _CURSOR,
	publish: Callable,
	source: GFUndoSnapshotSource = null,
	close: Callable = Callable()
) -> void:
	if _status != &"idle":
		return
	_status = &"pending"
	_source = source
	_publish = publish
	_close = close
	_capture = cursor
	_stage = cursor.stage
	_report = cursor.report
	if not _report["ok"]:
		_finish(&"failed")
	elif source != null and not source.claim_for_framework(self):
		_fail("source_changed")


## 同步策略也使用逐项捕获与统一提交检查。
## [br]
## @api framework_internal
## [br]
## @param blocking: 是否明确接受无执行上限。
func run_for_framework(blocking: bool) -> void:
	if _status != &"pending" or _running:
		return
	if (
		not blocking
		and (
			_allowance == null
			or not _allowance.is_bounded()
		)
	):
		_fail("invalid_policy")
		return
	_run(null)


## 收回写权限时同步撤销发布资格。
## [br]
## @api framework_internal
func release_source_for_framework() -> void:
	if _status == &"pending":
		_fail("source_changed")


## 新请求已经取代本次捕获。
## [br]
## @api framework_internal
func supersede_for_framework() -> void:
	if _status == &"pending":
		_fail("superseded")


# --- 私有/辅助方法 ---

## 仅步数与时间对整次捕获构成工作上限。
## [br]
## @api private
func _bounded(budget: GFExecutionBudget) -> bool:
	if budget == null:
		return false
	return budget.max_steps > 0 or budget.max_elapsed_msec > 0


## 先保留一步，再按实际身份比较次数补扣。单次预算耗尽时不标记整次操作失败。
## [br]
## @api private
func _run(slice: GFExecutionBudget) -> void:
	_running = true
	var frame: GFExecutionBudget.OperationAllowance = GFExecutionBudget.OperationAllowance.new(slice) if slice != null else null
	_frame_violations = GFExecutionBudget.violation_revision_for_framework(slice)
	_frame_revision = GFExecutionBudget.cancellation_revision_for_framework(slice)
	if _interrupted_by_rebinding(slice):
		_running = false
		return
	if slice != null and _total != null:
		if not _total.check():
			_interrupt(_total)
		elif _status == &"pending" and not _allowance.within_time(_total):
			_interrupt(_total)
	var readings: Dictionary = {}
	while _status == &"pending":
		if not _reserve(
			slice,
			frame,
			readings
		):
			break
		if _stage == &"commit":
			_commit(slice, frame)
			break
		var available: int = 2147483647
		if _allowance != null:
			available = _allowance.available(_total)
		if frame != null:
			available = mini(
				available,
				frame.available(slice)
			)
		assert(available > 0)
		var cursor: _CURSOR = _capture
		var extra: int = cursor.advance(available)
		if _status != &"pending":
			break
		_stage = _capture.stage
		if not _report["ok"]:
			_finish(&"failed")
			break
		if extra > 0:
			assert(extra < available)
			if _allowance != null:
				_allowance.charge(_total, extra)
			if frame != null:
				frame.charge(slice, extra)

	if _status == &"pending":
		var _resumable: bool = _check_boundary(
			slice,
			frame,
			false
		)
	_running = false


## 取消后换绑或重置预算不能恢复本次捕获的发布资格。正常换绑则以新视图继续执行。
## [br]
## @api private
func _interrupted_by_rebinding(slice: GFExecutionBudget) -> bool:
	if _status != &"pending":
		return true
	if _total != null and GFExecutionBudget.cancellation_revision_for_framework(_total) != _total_revision:
		_total.mark_cancelled_for_framework()
	elif slice != null and GFExecutionBudget.cancellation_revision_for_framework(slice) != _frame_revision:
		slice.mark_cancelled_for_framework()
	else:
		return false
	_fail("execution_interrupted", true)
	return true


## 两种额度分别计量。只有本次的步数或时间用完能恢复。
## [br]
## @api private
func _reserve(
	slice: GFExecutionBudget,
	frame: GFExecutionBudget.OperationAllowance,
	readings: Dictionary
) -> bool:
	if slice != null:
		if (
			frame.steps_exhausted()
			or (
				slice.max_steps > 0
				and slice.get_steps() >= slice.max_steps
			)
		):
			if not slice.check():
				_check_slice(slice)
			return false
	# 回调可收紧另一份预算。完成两边检查后再统一判定，帧暂停不移动游标，也不消耗这一步。
	var total: GFExecutionBudget = _total
	var allowance: GFExecutionBudget.OperationAllowance = _allowance
	readings.clear()
	var checked: bool = frame == null or frame.reserve(slice, readings)
	if (
		checked
		and _status == &"pending"
		and allowance != null
	):
		checked = allowance.reserve(total, readings)
	if checked:
		if frame != null:
			var _frame_current: bool = frame.accepts_deadlines(slice, readings)
		if allowance != null:
			var _total_current: bool = allowance.accepts_deadlines(total, readings)
	var accepted: bool = _admit(
		slice,
		frame,
		false
	) and checked
	var debit: int = int(accepted or _status == &"cancelled")
	if frame != null:
		frame.settle(slice, debit)
	if allowance != null:
		allowance.settle(total, debit)
	return accepted


## 帧额度用尽时允许暂停，其他失败不能恢复。
## [br]
## @api private
func _check_slice(budget: GFExecutionBudget) -> void:
	if budget.get_violation_reason() not in [&"step_limit_exceeded", &"time_limit_exceeded"]:
		_interrupt(budget)


## 只在仍有资格提交的终态边界替换一次。
## [br]
## @api private
func _commit(slice: GFExecutionBudget, frame: GFExecutionBudget.OperationAllowance) -> void:
	if _total != null and not _total.check_cancellation_for_framework():
		_interrupt(_total)
		return
	if _status != &"pending":
		return
	if slice != null and not slice.check_cancellation_for_framework():
		_check_slice(slice)
		return
	if _status != &"pending":
		return
	# 先采集，再用同一时钟的最后读数裁决。后读的整次预算也可能已经越过帧期限。
	var readings: Dictionary = {}
	if frame != null:
		frame.sample_deadlines(slice, readings)
	if _status != &"pending":
		return
	if _total != null:
		_allowance.sample_deadlines(_total, readings)
	if _status != &"pending":
		return
	if frame != null and not frame.accepts_deadlines(slice, readings):
		_check_slice(slice)
	if _total != null and not _allowance.accepts_deadlines(_total, readings):
		_interrupt(_total)
		return
	if _source != null and _source.is_released():
		_fail("source_changed")
		return
	if not _publish.is_valid():
		_fail("superseded")
		return
	# 最后一个项目回调已返回。先核对已解绑的来源，再同步裁决当前两个来源。
	if not _check_boundary(
		slice,
		frame,
		true
	):
		return
	if not _publish.call(self, _capture):
		if not _report["ok"]:
			_finish(&"failed")
		else:
			_fail("superseded")
		return
	_finish(&"succeeded")


## 先处理已解绑的来源，再以同一个锁内检查划定本帧结束或取得提交资格的时点。
## [br]
## @api private
func _check_boundary(
	slice: GFExecutionBudget,
	frame: GFExecutionBudget.OperationAllowance,
	publish: bool
) -> bool:
	# 帧预留失败也必须先确认整次期限，避免把已超时的操作和历史锁留给下一帧。
	if not publish and _total != null:
		if (
			not _total.check_time_for_framework()
			or not _allowance.within_time(_total)
			or not _allowance.within_steps(_total, true)
		):
			_interrupt(_total)
			return false
	return _admit(
		slice,
		frame,
		publish
	)


## 外部回调全部返回后按同一规则裁决每次推进、暂停与发布。
## [br]
## @api private
func _admit(
	slice: GFExecutionBudget,
	frame: GFExecutionBudget.OperationAllowance,
	publish: bool
) -> bool:
	if _interrupted_by_rebinding(slice):
		return false
	var total_reason: StringName = GFExecutionBudget.rejection_for_framework(
		_total,
		_total_violations,
		_allowance
	)
	var frame_reason: StringName = GFExecutionBudget.rejection_for_framework(
		slice,
		_frame_violations,
		frame
	)
	var can_resume: bool = frame_reason in [&"step_limit_exceeded", &"time_limit_exceeded"]
	var frame_failed: bool = frame_reason != &"" and not can_resume
	if total_reason != &"" or frame_failed:
		_fail("execution_interrupted")
		return false
	var decision: StringName = _publication.decide(
		_total.cancel_token if _total != null else null,
		slice.cancel_token if slice != null else null,
		publish and not can_resume
	)
	if decision == &"pending":
		return not publish and not can_resume
	if decision == &"granted":
		return true
	if decision == &"total":
		_total.mark_cancelled_for_framework()
	elif decision == &"frame":
		slice.mark_cancelled_for_framework()
	_fail("execution_interrupted", true)
	return false


## 从预算读取具体中断原因。
## [br]
## @api private
func _interrupt(budget: GFExecutionBudget) -> void:
	if _status == &"pending":
		_fail(
			"execution_interrupted",
			budget.get_violation_reason() == &"cancelled"
		)


## 异常终止不会更改已完成的准入计量。
## [br]
## @api private
func _fail(reason: String, cancelled: bool = false) -> void:
	if _status != &"pending":
		return
	_report["ok"] = false
	_report["error_kind"] = reason
	_report["error_path"] = _capture.location() if _capture != null else "$"
	_finish(&"cancelled" if cancelled else &"failed")


## 清理中间图和命令引用，只保留无容器的结果计量。
## [br]
## @api private
func _finish(status: StringName) -> void:
	if _status != &"pending":
		return
	_status = status
	var close: Callable = _close
	_close = Callable()
	if close.is_valid():
		close.call()
	# 游标和预算都可能持有项目对象。终态、解锁和通知完成后才允许析构回调重入。
	_capture = null
	_publish = Callable()
	_source = null
	_total = null
	_allowance = null
