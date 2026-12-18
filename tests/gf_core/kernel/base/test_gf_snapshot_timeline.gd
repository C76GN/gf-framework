## 无历史字段的快照在同一事务内核验本级 Model 与命令时间线。
extends GutTest


class Ledger extends GFModel:
	var root: Dictionary = { "score": 10 }
	var writes: int = 0
	var on_write: Callable
	var on_change: Callable

	func get_save_key() -> StringName:
		return &"ledger"


	func uses_snapshot_value_tree() -> bool:
		return true


	func to_dict() -> Dictionary:
		return root


	func from_dict(data: Dictionary) -> void:
		writes += 1
		root = data
		if on_write.is_valid():
			on_write.call()
		notify_after_restore(on_change)


class Tail extends GFModel:
	signal changed
	var value: int = 3

	func get_save_key() -> StringName:
		return &"tail"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		var next: int = data["value"]
		value = -1 if next == 99 else next
		notify_after_restore(changed.emit)


class Add extends GFUndoableCommand:
	var model: Ledger
	var calls: int = 0

	func _init(ledger: Ledger) -> void:
		model = ledger


	func execute(_context: HistoryContext = null) -> Variant:
		calls += 1
		var _saved: Dictionary = try_set_snapshot_blocking(model.root["score"])
		model.root["score"] += 10
		return true


	func undo(context: HistoryContext) -> Variant:
		model.root["score"] = context.get_snapshot()
		return true


class PendingEdit extends GFUndoableCommand:
	var ticket: Completion
	var writes: int = 0
	var injections: int = 0

	func inject(_architecture: GFArchitecture) -> void:
		injections += 1


	func execute(_context: HistoryContext = null) -> Variant:
		writes += 1
		ticket = Completion.new()
		return ticket.completed


class IncompleteWriter extends GFCommandHistoryUtility:
	var defect: String

	func begin_global_history_restore() -> Dictionary:
		var writer: Dictionary = super.begin_global_history_restore()
		if defect == "ignored":
			writer["stage_empty"] = func() -> bool:
				return true
		elif defect == "wrong_type":
			writer["has_entries"] = func() -> int:
				return 0
		else:
			var _removed: bool = writer.erase(defect)
		return writer


class DenyCommit extends GFCommandHistoryUtility:
	var staged: bool = false

	func begin_global_history_restore() -> Dictionary:
		var writer: Dictionary = super.begin_global_history_restore()
		var read: Callable = writer["readback"]
		writer["commit"] = func() -> bool:
			var state: Dictionary = read.call()
			staged = state.get("data") == { "undo": [], "redo": [] }
			return false
		return writer


var _arch: GFArchitecture
var _history: GFCommandHistoryUtility
var _ledger: Ledger
var _tail: Tail


func _setup(arch: GFArchitecture, history: GFCommandHistoryUtility = null) -> void:
	_arch = arch
	_ledger = Ledger.new()
	_tail = Tail.new()
	assert_true(await _arch.register_model_instance(_ledger))
	assert_true(await _arch.register_model_instance(_tail))
	_history = history
	if history != null:
		assert_true(await _arch.register_utility_instance(history))


func _seed(both: bool = true) -> void:
	var _first: Variant = await _history.execute_command(Add.new(_ledger))
	if both:
		var _second: Variant = await _history.execute_command(Add.new(_ledger))
		assert_true(_history.undo_last())
	assert_true(
		is_same(
			_ledger.root["score"],
			20
		)
	)


func _snapshot(fail: bool = false) -> Dictionary:
	return {
		"format_version": 1,
		"models": {
			"ledger": { "score": 500 },
			"tail": { "value": 99 if fail else 4 },
		},
	}


func _restore(
	global: bool,
	framed: bool,
	data: Dictionary,
	options: Dictionary
) -> Dictionary:
	if framed:
		options["max_models_per_frame"] = 1
	if global:
		return await _arch.restore_global_snapshot_async(
			data,
			Callable(),
			options
		) if framed else _arch.restore_global_snapshot(
			data,
			Callable(),
			options
		)
	var models: Dictionary = data["models"]
	return await _arch.restore_all_models_state_async(models, options) if framed else _arch.restore_all_models_state(models, options)


func test_missing_history_defaults_reject_undo_and_redo_before_any_model_write() -> void:
	for redo_only: bool in [false, true]:
		await _setup(
			GFArchitecture.new(),
			GFCommandHistoryUtility.new()
		)
		await _seed(false)
		if redo_only:
			assert_true(_history.undo_last())
		var held: Dictionary = _ledger.root
		var old_undo: Array = _history.get_undo_history()
		var old_redo: Array = _history.get_redo_history()
		var notices: Array = []
		var _connected: int = _history.history_changed.connect(notices.append)
		for global: bool in [false, true]:
			for framed: bool in [false, true]:
				for options: Dictionary in [
					{},
					{ "start_new_timeline": "true" },
				]:
					var denied: Dictionary = await _restore(
						global,
						framed,
						_snapshot(),
						options
					)
					assert_true(
						is_same(
							denied["ok"],
							false
						)
					)
					assert_true(
						is_same(
							denied["phase"],
							&"validate"
						)
					)
					assert_true(
						is_same(
							denied["rolled_back"],
							false
						)
					)
					assert_eq(_ledger.writes, 0)
					assert_true(is_same(held, _ledger.root))
					assert_eq(
						_history.get_undo_history(),
						old_undo
					)
					assert_eq(
						_history.get_redo_history(),
						old_redo
					)
					assert_false(_history.is_processing_operation)
					assert_true(notices.is_empty())
		if redo_only:
			assert_true(_history.redo())
			assert_true(
				is_same(
					_ledger.root["score"],
					20
				)
			)
		assert_true(_history.undo_last())
		assert_true(
			is_same(
				_ledger.root["score"],
				10
			)
		)
		_arch.dispose()


func test_switch_publishes_exactly_one_final_state_or_preserves_root_and_both_stacks() -> void:
	for global: bool in [false, true]:
		for framed: bool in [false, true]:
			for outcome: String in [
				"ok",
				"apply",
				"commit",
			]:
				await _check_switch(
					global,
					framed,
					outcome
				)


func _check_switch(
	global: bool,
	framed: bool,
	outcome: String
) -> void:
	var history: GFCommandHistoryUtility = DenyCommit.new() if outcome == "commit" else GFCommandHistoryUtility.new()
	await _setup(
		GFArchitecture.new(),
		history
	)
	var empty_checkpoint: Callable = _history.create_history_checkpoint()["restore"]
	await _seed()
	var held: Dictionary = _ledger.root
	var old_undo: Array = _history.get_undo_history()
	var old_redo: Array = _history.get_redo_history()
	var checkpoint: Callable = _history.create_history_checkpoint()["restore"]
	var intruder: Add = Add.new(_ledger)
	var attempts: Array = []
	var notices: Array = []
	var _connected: int = _history.history_changed.connect(
		func(_state: Dictionary) -> void:
			notices.append(
				[
					_ledger.root["score"],
					_history.undo_count,
					_history.redo_count,
					_history.can_undo(),
					_history.can_redo(),
				]
			)
	)
	var attempt: Callable = func() -> void:
		assert_true(_history.is_processing_operation)
		assert_false(_history.undo_last())
		assert_false(_history.redo())
		assert_true(
			is_same(
				checkpoint.call(),
				false
			)
		)
		_history.record(intruder)
		@warning_ignore("missing_await")
		_history.execute_command(intruder)
		_history.clear()
		assert_eq(
			_history.get_undo_history(),
			old_undo
		)
		assert_eq(
			_history.get_redo_history(),
			old_redo
		)
		assert_true(notices.is_empty())
		attempts.append(_ledger.root["score"])
	_ledger.on_write = attempt
	if framed:
		attempt.call_deferred()
	var result: Dictionary = await _restore(
		global,
		framed,
		_snapshot(outcome == "apply"),
		{ "start_new_timeline": true }
	)
	_ledger.on_write = Callable()
	assert_eq(intruder.calls, 0)
	if framed:
		assert_true(
			is_same(
				attempts.front(),
				20
			)
		)
	assert_eq(
		attempts.count(500),
		1
	)
	assert_false(_history.is_processing_operation)
	if outcome == "ok":
		assert_true(
			is_same(
				result["ok"],
				true
			),
			str(result)
		)
		assert_eq_deep(
			notices,
			[
				[
					500,
					0,
					0,
					false,
					false,
				],
			]
		)
		assert_true(
			is_same(
				checkpoint.call(),
				false
			)
		)
		assert_false(_history.undo_last())
		assert_false(_history.redo())
		assert_true(
			is_same(
				_ledger.root["score"],
				500
			)
		)
		var _next: Variant = await _history.execute_command(intruder)
		assert_true(
			is_same(
				empty_checkpoint.call(),
				false
			)
		)
		assert_true(_history.undo_last())
		assert_true(
			is_same(
				_ledger.root["score"],
				500
			)
		)
	else:
		assert_true(
			is_same(
				result["ok"],
				false
			)
		)
		assert_true(
			is_same(
				result["phase"],
				StringName(outcome)
			)
		)
		assert_true(
			is_same(
				result["rolled_back"],
				true
			),
			str(result)
		)
		if outcome == "commit":
			assert_true((history as DenyCommit).staged)
		assert_true(is_same(_ledger.root, held))
		assert_true(
			is_same(
				held["score"],
				20
			)
		)
		assert_eq(_tail.value, 3)
		assert_eq_deep(
			notices,
			[
				[
					20,
					1,
					1,
					true,
					true,
				],
			]
		)
		assert_eq(
			_history.get_undo_history(),
			old_undo
		)
		assert_eq(
			_history.get_redo_history(),
			old_redo
		)
		assert_true(_history.undo_last())
		assert_true(
			is_same(
				held["score"],
				10
			)
		)
		assert_true(_history.redo())
		assert_true(_history.redo())
		assert_true(
			is_same(
				held["score"],
				30
			)
		)
	_arch.dispose()


func test_independent_history_same_state_and_redo_only_switch() -> void:
	for framed: bool in [false, true]:
		var parent: GFArchitecture = GFArchitecture.new()
		var separate: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		assert_true(await parent.register_utility_instance(separate))
		var foreign: Ledger = Ledger.new()
		var _applied: Variant = await separate.execute_command(Add.new(foreign))
		await _setup(GFArchitecture.new(parent))
		var loaded: Dictionary = await _restore(
			true,
			framed,
			_snapshot(),
			{ "start_new_timeline": true }
		)
		assert_true(
			is_same(
				loaded["ok"],
				true
			)
		)
		assert_true(
			is_same(
				_ledger.root["score"],
				500
			)
		)
		assert_true(separate.undo_last())
		assert_true(
			is_same(
				foreign.root["score"],
				10
			)
		)
		_arch.dispose()
		parent.dispose()
		await _setup(
			GFArchitecture.new(),
			GFCommandHistoryUtility.new()
		)
		await _seed(false)
		assert_true(_history.undo_last())
		var unchanged: Dictionary = _arch.get_global_snapshot()["snapshot"]
		var _removed: bool = unchanged.erase("command_history")
		var same: Dictionary = await _restore(
			true,
			framed,
			unchanged,
			{}
		)
		assert_true(
			is_same(
				same["ok"],
				true
			)
		)
		assert_true(_history.can_redo())
		var switched: Dictionary = await _restore(
			true,
			framed,
			_snapshot(),
			{ "start_new_timeline": true }
		)
		assert_true(
			is_same(
				switched["ok"],
				true
			)
		)
		assert_eq(_history.redo_count, 0)
		assert_true(
			is_same(
				_ledger.root["score"],
				500
			)
		)
		_arch.dispose()


func test_snapshot_history_viewer_can_restore_an_earlier_model_only_record_safely() -> void:
	await _setup(GFArchitecture.new())
	var viewer: GFSnapshotHistoryUtility = GFSnapshotHistoryUtility.new()
	assert_true(await _arch.register_utility_instance(viewer))
	_ledger.root["score"] = 500
	var id: int = viewer.capture()
	_ledger.root["score"] = 10
	_history = GFCommandHistoryUtility.new()
	assert_true(await _arch.register_utility_instance(_history))
	await _seed()
	var _next: int = viewer.capture()
	assert_false(viewer.restore_snapshot_id(id))
	assert_push_warning("[GFSnapshotHistoryUtility][snapshot_history_utility.restore_failed]")
	assert_true(viewer.can_step_back())
	assert_true(
		is_same(
			_ledger.root["score"],
			20
		)
	)
	viewer.configure(
		Callable(),
		Callable(),
		{ "start_new_timeline": true }
	)
	assert_true(viewer.restore_snapshot_id(id))
	assert_true(
		is_same(
			_ledger.root["score"],
			500
		)
	)
	assert_eq(_history.undo_count, 0)
	assert_eq(_history.redo_count, 0)
	assert_true(viewer.can_step_forward())
	_arch.dispose()


func test_incomplete_writer_cannot_publish_models_or_request_clear_before_restore() -> void:
	for defect: String in [
		"has_entries",
		"wrong_type",
		"stage_empty",
		"checkpoint",
		"ignored",
	]:
		var writer: IncompleteWriter = IncompleteWriter.new()
		writer.defect = defect
		await _setup(
			GFArchitecture.new(),
			writer
		)
		await _seed()
		var held: Dictionary = _ledger.root
		var denied: Dictionary = await _restore(
			true,
			true,
			_snapshot(),
			{ "start_new_timeline": true }
		)
		assert_true(
			is_same(
				denied["ok"],
				false
			)
		)
		if defect == "ignored":
			assert_true(
				is_same(
					denied["phase"],
					&"commit"
				)
			)
			assert_true(
				is_same(
					denied["rolled_back"],
					true
				)
			)
		else:
			assert_true(
				is_same(
					denied["phase"],
					&"validate"
				)
			)
			assert_eq(_ledger.writes, 0)
		assert_true(is_same(_ledger.root, held))
		assert_true(
			is_same(
				held["score"],
				20
			)
		)
		assert_eq(_history.redo_count, 1)
		assert_true(_history.undo_last())
		assert_true(
			is_same(
				held["score"],
				10
			)
		)
		_arch.dispose()


func test_observers_and_frame_gap_only_see_complete_pairs_and_accepted_history() -> void:
	for global: bool in [false, true]:
		for framed: bool in [false, true]:
			for fail: bool in [false, true]:
				await _check_observers(
					global,
					framed,
					fail
				)


func _check_observers(
	global: bool,
	framed: bool,
	fail: bool
) -> void:
	await _setup(
		GFArchitecture.new(),
		GFCommandHistoryUtility.new()
	)
	assert_true(await _arch.init())
	await _seed()
	var observations: Array = []
	var probe: PendingEdit = PendingEdit.new()
	var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(other.bind_state_owner(_arch))
	var observe: Callable = func() -> void:
		observations.append(
			[
				_ledger.root["score"],
				_tail.value,
				_history.undo_count,
				_history.redo_count,
			]
		)
	var _connected: int = _ledger.snapshot_restored.connect(observe)
	_connected = _tail.changed.connect(observe)
	_ledger.on_change = observe
	var intrude: Callable = func() -> void:
		assert_true(
			is_same(
				_arch.send_command(probe),
				null
			)
		)
		var sequence: GFCommandSequence = GFCommandSequence.new([probe])
		sequence.inject_dependencies(_arch)
		@warning_ignore("missing_await")
		sequence.run()
		assert_true(
			is_same(
				sequence.last_run_report["failed"],
				true
			)
		)
		@warning_ignore("missing_await")
		other.execute_command(probe)
		other.record(Add.new(_ledger))
		assert_eq(other.undo_count, 0)
		assert_eq(probe.injections, 0)
		assert_eq(probe.writes, 0)
	_ledger.on_write = intrude
	var gaps: Array = []
	if framed:
		var between: Callable = func() -> void:
			gaps.append(
				[
					_ledger.root["score"],
					_tail.value,
					_history.undo_count,
					_history.redo_count,
				]
			)
			intrude.call()
		between.call_deferred()
	var result: Dictionary = await _restore(
		global,
		framed,
		_snapshot(fail),
		{ "start_new_timeline": true }
	)
	assert_true(
		is_same(
			result["ok"],
			not fail
		)
	)
	assert_eq_deep(
		gaps,
		[
			[
				20,
				3,
				1,
				1,
			],
		] if framed else []
	)
	assert_eq(
		observations.size(),
		0 if fail else 3
	)
	for pair: Array in observations:
		assert_eq_deep(
			pair,
			[
				500,
				4,
				0,
				0,
			]
		)
	assert_false(_ledger.is_blocking_signals())
	assert_false(_tail.is_blocking_signals())
	_ledger.on_write = Callable()
	_ledger.on_change = Callable()
	other.dispose()
	_arch.dispose()


func test_additional_writer_uses_the_state_owner_even_after_a_service_swap() -> void:
	await _setup(
		GFArchitecture.new(),
		GFCommandHistoryUtility.new()
	)
	var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(other.bind_state_owner(_arch))
	var _result: Variant = await other.execute_command(Add.new(_ledger))
	assert_true(other.undo_last())
	assert_eq(other.redo_count, 1)
	for global: bool in [false, true]:
		for framed: bool in [false, true]:
			var denied: Dictionary = await _restore(
				global,
				framed,
				_snapshot(),
				{}
			)
			assert_true(
				is_same(
					denied["ok"],
					false
				)
			)
			assert_eq(_ledger.writes, 0)
			assert_eq(other.redo_count, 1)
	assert_true(other.redo())
	assert_true(
		is_same(
			_ledger.root["score"],
			20
		)
	)
	other.dispose()
	_arch.dispose()


func test_running_direct_command_or_timed_out_sequence_prevents_restore_until_finish() -> void:
	for direct: bool in [false, true]:
		await _setup(
			GFArchitecture.new(),
			GFCommandHistoryUtility.new()
		)
		assert_true(await _arch.init())
		var cmd: PendingEdit = PendingEdit.new()
		if direct:
			var _result: Variant = _arch.send_command(cmd)
		else:
			var seq: GFCommandSequence = GFCommandSequence.new([cmd]).with_failure_policy(true, true).with_signal_timeout(0.001, false)
			seq.inject_dependencies(_arch)
			await seq.run()
			assert_push_warning("[GFCommandSequence][command_sequence.signal_wait_timeout]")
			assert_true(
				is_same(
					seq.last_run_report["rollback_failed"],
					true
				)
			)
			assert_true(
				is_same(
					seq.last_run_report["rolled_back"],
					false
				)
			)
			assert_true(
				is_same(
					seq.last_run_report["rollback_status"],
					&"timeout"
				)
			)
		for global: bool in [false, true]:
			for framed: bool in [false, true]:
				var denied: Dictionary = await _restore(
					global,
					framed,
					_snapshot(),
					{ "start_new_timeline": true }
				)
				assert_true(
					is_same(
						denied["phase"],
						&"busy"
					)
				)
				assert_eq(_ledger.writes, 0)
		assert_eq(
			cmd.ticket.finish(true),
			direct
		)
		var loaded: Dictionary = await _restore(
			true,
			true,
			_snapshot(),
			{}
		)
		assert_true(
			is_same(
				loaded["ok"],
				true
			)
		)
		assert_true(
			is_same(
				_ledger.root["score"],
				500
			)
		)
		_arch.dispose()
