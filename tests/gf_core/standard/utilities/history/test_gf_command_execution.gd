## 跨入口执行资格只随真实终态释放，独立于历史栈持有和等待方生命周期。
extends GutTest


const _ASYNC = preload("res://addons/gf/kernel/core/gf_async_call.gd")


class Edit extends GFUndoableCommand:
	var value: int = 10
	var injected: int = 0
	var executions: int = 0
	var pending: Completion
	var inject_callback: Callable
	var cancel_count: int = 0
	var undo_async: bool = false
	var undo_count: int = 0
	var undo_checks: int = 0

	func inject(_architecture: GFArchitecture) -> void:
		injected += 1
		if inject_callback.is_valid():
			inject_callback.call()


	func execute(_context: HistoryContext = null) -> Variant:
		executions += 1
		var _saved: Dictionary = try_set_snapshot_blocking(value)
		value += 10
		pending = Completion.new()
		return pending.completed


	func cancel() -> void:
		cancel_count += 1


	func undo(context: HistoryContext) -> Variant:
		undo_count += 1
		if undo_async:
			pending = Completion.new()
			return pending.completed
		value = context.get_snapshot()
		return true


	func is_undo_successful(result: Variant, context: HistoryContext) -> bool:
		undo_checks += 1
		return super.is_undo_successful(result, context)


class RawCommand extends RefCounted:
	signal finished(result: bool)
	var executions: int = 0

	func execute() -> Variant:
		executions += 1
		return finished


var _arch: GFArchitecture
var _history: GFCommandHistoryUtility


func before_each() -> void:
	_arch = GFArchitecture.new()
	_history = GFCommandHistoryUtility.new()
	await _arch.register_utility_instance(_history)
	await _arch.init()


func after_each() -> void:
	_arch.dispose()


func _drain() -> void:
	for _frame: int in 4:
		await get_tree().process_frame


func test_all_ordered_pairs_reject_before_injection_and_keep_only_the_first_waiter() -> void:
	for first: String in [
		"send",
		"history",
		"sequence",
	]:
		for second: String in [
			"send",
			"history",
			"sequence",
		]:
			var cmd: Edit = Edit.new()
			var outer: GFCommandSequence = GFCommandSequence.new([cmd])
			var nested: GFCommandSequence = GFCommandSequence.new([cmd])
			outer.inject_dependencies(_arch)
			nested.inject_dependencies(_arch)
			var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
			other.init()
			_submit(
				first,
				cmd,
				outer,
				_history
			)
			var ticket: GFUndoableCommand.Completion = cmd.pending
			var listeners: int = ticket._settled.get_connections().size()
			_submit(
				second,
				cmd,
				nested,
				other if first == "history" else _history
			)
			assert_eq(cmd.injected, 1)
			assert_eq(cmd.executions, 1)
			assert_eq(cmd.value, 20)
			assert_same(cmd.pending, ticket)
			assert_eq(
				ticket._settled.get_connections().size(),
				listeners
			)
			assert_false(nested.is_running)
			if second == "sequence":
				assert_true(
					is_same(
						nested.last_run_report["error"],
						"command_running"
					)
				)
			assert_false(other.is_processing_operation)
			assert_true(ticket.finish(true))
			await _drain()
			assert_false(outer.is_running)
			if first == "history":
				assert_true(_history.undo_last())
				assert_eq(cmd.value, 10)
				assert_true(
					is_same(
						_arch.send_command(cmd),
						null
					)
				)
				_history.clear()
			_submit(
				"history",
				cmd,
				outer,
				_history
			)
			assert_eq(cmd.executions, 2)
			assert_true(cmd.pending.finish(true))
			await _drain()
			assert_eq(_history.undo_count, 1)
			_history.clear()
			other.dispose()
	assert_push_error_count(12)


func _submit(
	route: String,
	cmd: Edit,
	sequence: GFCommandSequence,
	history: GFCommandHistoryUtility
) -> void:
	match route:
		"send":
			var _result: Variant = _arch.send_command(cmd)
		"history":
			_ASYNC.run_detached(
				history.execute_command,
				[cmd]
			)
		"sequence":
			_ASYNC.run_detached(sequence.run, [])


func test_direct_injection_is_guarded_and_post_completion_record_is_legal() -> void:
	var cmd: Edit = Edit.new()
	cmd.inject_callback = func() -> void:
		cmd.inject_callback = Callable()
		_history.record(cmd)
		_ASYNC.run_detached(
			_history.execute_command,
			[cmd]
		)
		_ASYNC.run_detached(
			GFCommandSequence.new([cmd]).run,
			[]
		)
	var result: Variant = _arch.send_command(cmd)
	assert_push_error_count(3)
	assert_eq(cmd.executions, 1)
	assert_eq(cmd.injected, 1)
	assert_eq(_history.undo_count, 0)
	assert_true(is_same(result, cmd.pending.completed))
	assert_true(cmd.pending.finish(true))
	_history.record(cmd)
	assert_true(_history.undo_last())
	assert_eq(cmd.value, 10)


func test_detaching_waiter_does_not_authorize_another_writer_until_late_finish() -> void:
	for cancel: bool in [true, false]:
		var cmd: Edit = Edit.new()
		var sequence: GFCommandSequence = GFCommandSequence.new([cmd]).with_signal_timeout(0.001, false)
		_ASYNC.run_detached(sequence.run, [])
		var first: GFUndoableCommand.Completion = cmd.pending
		if cancel:
			sequence.cancel()
		while sequence.is_running:
			await get_tree().process_frame
		if not cancel:
			assert_push_warning("[GFCommandSequence][command_sequence.signal_wait_timeout] Signal wait timed out; the sequence marked the current step as failed.")
		else:
			assert_eq(cmd.cancel_count, 1)
		var prior: Dictionary = sequence.last_run_report.duplicate(true)
		assert_eq(
			first._settled.get_connections().size(),
			0
		)
		assert_true(
			is_same(
				_arch.send_command(cmd),
				null
			)
		)
		_ASYNC.run_detached(
			_history.execute_command,
			[cmd]
		)
		var other: GFCommandSequence = GFCommandSequence.new([cmd])
		_ASYNC.run_detached(other.run, [])
		assert_false(other.is_running)
		assert_true(
			is_same(
				other.last_run_report["error"],
				"command_running"
			)
		)
		assert_eq(cmd.executions, 1)
		assert_false(_history.is_processing_operation)
		cmd.value = 42
		assert_false(first.finish(false))
		_ASYNC.run_detached(
			_history.execute_command,
			[cmd]
		)
		assert_eq(cmd.executions, 2)
		assert_false(first.finish(false))
		assert_true(
			is_same(
				_arch.send_command(cmd),
				null
			)
		)
		assert_true(cmd.pending.finish(true))
		await _drain()
		assert_true(_history.undo_last())
		assert_eq(cmd.value, 42)
		assert_eq_deep(sequence.last_run_report, prior)
		_history.clear()
	assert_push_error_count(8)


func test_history_disposal_cannot_release_pending_undo_to_another_entry() -> void:
	var cmd: Edit = Edit.new()
	cmd.undo_async = true
	_history.record(cmd)
	_ASYNC.run_detached(_history.undo_last_async, [])
	_history.dispose()
	await _drain()
	assert_true(
		is_same(
			_arch.send_command(cmd),
			null
		)
	)
	assert_push_error_count(1)
	assert_eq(cmd.executions, 0)
	assert_eq(cmd.undo_count, 1)
	assert_false(cmd.pending.finish(false))
	var result: Variant = _arch.send_command(cmd)
	assert_true(is_same(result, cmd.pending.completed))
	assert_true(cmd.pending.finish(true))


func test_plain_execute_object_keeps_its_signal_contract() -> void:
	var cmd: RawCommand = RawCommand.new()
	var first: Variant = _arch.send_command(cmd)
	assert_true(is_same(first, cmd.finished))
	var seq: GFCommandSequence = GFCommandSequence.new([cmd])
	await seq.run()
	assert_push_error_count(1)
	assert_eq(cmd.executions, 1)
	cmd.finished.emit(true)
	_ASYNC.run_detached(seq.run, [])
	assert_true(
		is_same(
			_arch.send_command(cmd),
			null
		)
	)
	assert_push_error_count(2)
	assert_eq(cmd.executions, 2)
	cmd.finished.emit(true)
	await _drain()
	assert_false(seq.is_running)


func test_running_instance_cannot_be_imported_and_late_public_callback_can_send_serially() -> void:
	var cmd: Edit = Edit.new()
	var _first: Variant = _arch.send_command(cmd)
	var old: GFUndoableCommand.Completion = cmd.pending
	var builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return cmd
	var rejected: Dictionary = _history.deserialize_full_history(
		{
			"undo": [{}],
			"redo": [],
		},
		builder,
		null
	)
	assert_true(
		is_same(
			rejected["error_kind"],
			"command_running"
		)
	)
	assert_eq(cmd.injected, 1)
	assert_eq(_history.undo_count, 0)
	var _connected: int = old.completed.connect(
		func(_result: Variant) -> void:
			var _next: Variant = _arch.send_command(cmd),
		CONNECT_ONE_SHOT
	)
	assert_true(old.finish(true))
	assert_eq(cmd.executions, 2)
	assert_eq(cmd.value, 30)
	assert_false(old.finish(true))
	assert_true(
		is_same(
			_arch.send_command(cmd),
			null
		)
	)
	assert_true(cmd.pending.finish(true))
	assert_push_error_count(2)


func test_timeout_on_reused_step_cannot_compensate_across_a_live_write() -> void:
	var cmd: Edit = Edit.new()
	var sequence: GFCommandSequence = GFCommandSequence.new([cmd, cmd]).with_failure_policy(true, true).with_signal_timeout(0.01, false)
	_ASYNC.run_detached(sequence.run, [])
	assert_true(cmd.pending.finish(true))
	while sequence.is_running:
		await get_tree().process_frame
	assert_push_warning("[GFCommandSequence][command_sequence.signal_wait_timeout] Signal wait timed out; the sequence marked the current step as failed.")
	assert_push_error_count(1)
	assert_eq(cmd.executions, 2)
	assert_eq(cmd.undo_count, 0)
	assert_eq(cmd.undo_checks, 0)
	assert_true(
		is_same(
			sequence.last_run_report["rolled_back"],
			false
		)
	)
	assert_true(
		is_same(
			sequence.last_run_report["rollback_attempted_count"],
			0
		)
	)
	assert_true(
		is_same(
			sequence.last_run_report["rollback_errors"][0]["error"],
			"command_running"
		)
	)
	assert_false(cmd.pending.finish(false))
	var _next: Variant = _arch.send_command(cmd)
	assert_eq(cmd.executions, 3)
	assert_true(cmd.pending.finish(true))


func test_prior_compensation_does_not_hide_the_later_steps_timeout() -> void:
	var prior: Edit = Edit.new()
	var current: Edit = Edit.new()
	var sequence: GFCommandSequence = GFCommandSequence.new([prior, current]).with_failure_policy(true, true).with_signal_timeout(0.01, false)
	_ASYNC.run_detached(sequence.run, [])
	assert_true(prior.pending.finish(true))
	while sequence.is_running:
		await get_tree().process_frame
	assert_push_warning("[GFCommandSequence][command_sequence.signal_wait_timeout] Signal wait timed out; the sequence marked the current step as failed.")
	assert_eq(prior.undo_count, 1)
	assert_eq(prior.undo_checks, 1)
	assert_eq(current.undo_count, 0)
	assert_eq(current.undo_checks, 0)
	assert_true(
		is_same(
			sequence.last_run_report["rolled_back"],
			false
		)
	)
	assert_true(
		is_same(
			sequence.last_run_report["rollback_status"],
			&"timeout"
		)
	)
	var report: Dictionary = sequence.last_run_report.duplicate(true)
	assert_false(current.pending.finish(true))
	assert_eq(current.undo_count, 0)
	assert_eq_deep(sequence.last_run_report, report)


func test_finish_wins_same_frame_cancel_and_does_not_cancel_the_finished_step() -> void:
	for rollback: bool in [true, false]:
		for success: bool in [true, false]:
			for public: bool in [true, false]:
				var cmd: Edit = Edit.new()
				var next: Edit = Edit.new()
				var seq: GFCommandSequence = GFCommandSequence.new([cmd, next]).with_failure_policy(true, rollback)
				_ASYNC.run_detached(seq.run, [])
				if public:
					var _connected: int = cmd.pending.completed.connect(
						func(_value: Variant) -> void:
							seq.cancel(),
						CONNECT_ONE_SHOT
					)
				var result: Dictionary = { "ok": success, "rollback_required": not success }
				if not success:
					result["error"] = "failed_request"
				assert_true(cmd.pending.finish(result))
				if not public:
					seq.cancel()
				result.clear()
				await _drain()
				assert_true(
					is_same(
						seq.last_run_report["cancelled"],
						true
					)
				)
				assert_true(
					is_same(
						seq.last_run_report["failed"],
						not success
					)
				)
				assert_true(
					is_same(
						seq.last_run_report["failed_index"],
						-1 if success else 0
					)
				)
				assert_true(
					is_same(
						GFVariantData.get_option_array(seq.last_run_report, "results").size(),
						1
					)
				)
				assert_true(
					is_same(
						seq.last_run_report["succeeded"],
						int(success)
					)
				)
				assert_eq(cmd.cancel_count, 0)
				assert_eq(cmd.undo_count, 0)
				assert_eq(next.executions, 0)


func test_cancellation_after_next_step_started_targets_only_that_step() -> void:
	var first: Edit = Edit.new()
	var second: Edit = Edit.new()
	var sequence: GFCommandSequence = GFCommandSequence.new([first, second])
	_ASYNC.run_detached(sequence.run, [])
	assert_true(first.pending.finish(true))
	await _drain()
	assert_eq(second.executions, 1)
	sequence.cancel()
	await _drain()
	assert_eq(first.cancel_count, 0)
	assert_eq(second.cancel_count, 1)
	assert_true(
		is_same(
			sequence.last_run_report["succeeded"],
			1
		)
	)
	assert_false(second.pending.finish(false))
