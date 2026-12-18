## 测试 GFCommandHistoryUtility 的记录、撤销、重做与序列化行为。
extends GutTest


# --- 常量 ---

const GF_ASYNC_CALL_SCRIPT = preload("res://addons/gf/kernel/core/gf_async_call.gd")


# --- 私有变量 ---

var _history: GFCommandHistoryUtility


# --- Godot 生命周期方法 ---

func before_each() -> void:
	_history = GFCommandHistoryUtility.new()
	_history.init()


func after_each() -> void:
	_history = null


# --- 测试：record ---

func test_reclaim_transfers_the_graph_before_any_reentrant_completion_observer() -> void:
	for full: bool in [false, true]:
		for in_builder: bool in [false, true]:
			var original: GFUndoableCommand = GFUndoableCommand.new()
			_history.clear()
			_history.record(original)
			var rows: Array = [
				{ "snapshot": "payload" },
			]
			var graph: Variant = rows
			if full:
				graph = { "undo": rows, "redo": [] }
			var input: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(graph)
			var outer: Array = []
			var inner: Array = []
			var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
				outer.append(input.reclaim())
				return GFUndoableCommand.new()
			var op: GFUndoSnapshotOperation = _history.begin_deserialize_history(
				input,
				builder,
				full
			)
			var listener: Callable = func(state: Dictionary) -> void:
				if not GFVariantData.get_option_bool(state, "is_processing_operation"):
					assert_true(input.is_released())
					inner.append(input.reclaim())
			var _connected: Error = _history.history_changed.connect(listener) as Error
			if in_builder:
				var _status: StringName = op.step(GFExecutionBudget.new({ "max_steps": 100 }))
			else:
				outer.append(input.reclaim())
			_history.history_changed.disconnect(listener)
			assert_eq(
				outer.size(),
				1
			)
			assert_true(
				is_same(
					outer[0],
					graph
				)
			)
			assert_eq(
				inner,
				[null]
			)
			assert_true(
				is_same(
					input.reclaim(),
					null
				)
			)
			assert_eq(
				GFVariantData.get_option_string(
					op.get_result(),
					"error_kind"
				),
				"source_changed"
			)
			assert_eq(
				_history.get_undo_history(),
				[original]
			)


class ReleasingCommand extends GFUndoableCommand:
	var on_release: Callable

	func _notification(what: int) -> void:
		if what == NOTIFICATION_PREDELETE and on_release.is_valid():
			on_release.call()


func test_restore_releases_old_commands_only_after_terminal_notification() -> void:
	for full: bool in [false, true]:
		for action: String in [
			"reclaim",
			"cancel",
			"dispose",
			"init",
		]:
			_assert_restore_release(full, action)


func _assert_restore_release(full: bool, action: String) -> void:
	var observed: Array[Dictionary] = []
	var notifications: Array[Dictionary] = []
	var observe: Callable = func(state: Dictionary) -> void:
		notifications.append(state)
	var _connected: Error = _history.history_changed.connect(observe) as Error
	var target: Dictionary = {
		"undo": [{}, {}],
		"redo": [{}],
	}
	var source: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(target if full else target["undo"])
	var operations: Array[GFUndoSnapshotOperation] = []
	var old: ReleasingCommand = ReleasingCommand.new()
	old.on_release = func() -> void:
		var current: GFUndoSnapshotOperation = operations[0]
		assert_eq(
			current.get_status(),
			&"succeeded"
		)
		assert_true(
			GFVariantData.get_option_bool(
				current.get_result(),
				"ok"
			)
		)
		observed.append(_history.get_history_state())
		assert_eq(
			observed[-1],
			notifications[-1]
		)
		match action:
			"reclaim":
				var _returned: Variant = source.reclaim()
			"cancel":
				assert_false(current.cancel())
			"dispose":
				_history.dispose()
			"init":
				_history.init()
	_history.record(old)
	old = null
	if not full:
		assert_true(_history.undo_last())
	var builder: Callable = func(_item: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()
	var operation: GFUndoSnapshotOperation = _history.begin_deserialize_history(
		source,
		builder,
		full
	)
	operations.append(operation)
	assert_eq(
		operation.step(GFExecutionBudget.new({ "max_steps": 200 })),
		&"succeeded"
	)
	assert_true(
		GFVariantData.get_option_bool(
			operation.get_result(),
			"ok"
		)
	)
	assert_eq(
		GFVariantData.get_option_string(
			operation.get_result(),
			"error_kind"
		),
		""
	)
	assert_eq(
		observed.size(),
		1
	)
	assert_false(
		GFVariantData.get_option_bool(
			observed[0],
			"is_processing_operation"
		)
	)
	assert_eq(
		GFVariantData.get_option_int(
			observed[0],
			"undo_count"
		),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(
			observed[0],
			"redo_count"
		),
		1 if full else 0
	)
	assert_eq(
		notifications[-1],
		_history.get_history_state()
	)
	assert_eq(
		_history.undo_count,
		0 if action in ["dispose", "init"] else 2
	)
	_history.history_changed.disconnect(observe)
	_history.clear()


func _record_releasing_command(observed: Array[Dictionary]) -> void:
	var old: ReleasingCommand = ReleasingCommand.new()
	old.on_release = func() -> void:
		observed.append(_history.get_history_state())
	_history.record(old)


func test_clear_and_capacity_changes_retire_both_stacks_after_publication() -> void:
	for trim: bool in [false, true]:
		var observed: Array[Dictionary] = []
		var notifications: Array[Dictionary] = []
		var observe: Callable = func(state: Dictionary) -> void:
			notifications.append(state)
		var _connected: Error = _history.history_changed.connect(observe) as Error
		for index: int in 4:
			_record_releasing_command(observed)
		assert_true(_history.undo_last())
		assert_true(_history.undo_last())
		if trim:
			_history.max_history_size = 1
		else:
			_history.clear()
		assert_eq(
			observed.size(),
			2 if trim else 4
		)
		for state: Dictionary in observed:
			assert_eq(
				state,
				notifications[-1]
			)
			assert_eq(
				state,
				_history.get_history_state()
			)
		_history.history_changed.disconnect(observe)
		_history.clear()


func test_history_notifications_publish_bounded_independent_state_and_skip_noops() -> void:
	var snapshots: Array[Dictionary] = []
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				snapshots.append(snapshot),
		) as Error
	)
	_history.max_history_size = 1
	_history.record(CounterCommand.new(CounterState.new()))
	_history.record(CounterCommand.new(CounterState.new()))

	assert_eq(
		snapshots.size(),
		3,
		"容量和实际记录变化都必须通知，即使裁剪后计数相同。"
	)
	assert_eq(
		snapshots[-1].size(),
		8,
		"快照大小必须独立于历史深度，且不包含命令引用。"
	)
	assert_true(
		snapshots[-1].is_read_only(),
		"信号快照不得被前面的监听器改写。"
	)
	for snapshot: Dictionary in snapshots:
		for value: Variant in snapshot.values():
			assert_true(
				value is int or value is bool,
				"通知只允许计数和布尔状态。"
			)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"undo_count"
		),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"can_undo"
		)
	)
	assert_gt(
		GFVariantData.get_option_int(
			snapshots[2],
			"revision"
		),
		GFVariantData.get_option_int(
			snapshots[1],
			"revision"
		)
	)
	var detached_state: Dictionary = _history.get_history_state()
	detached_state["undo_count"] = 999
	assert_eq(
		_history.undo_count,
		1,
		"查询返回独立状态，不得改变 utility 或已发布快照。"
	)
	_history.max_history_size = 1
	_history.clear()
	_history.clear()
	_history.init()
	assert_eq(
		snapshots.size(),
		4,
		"同值容量、空 clear 和空 reset 不应制造通知。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"can_undo"
		)
	)


func test_sync_history_notifications_observe_busy_and_success_or_failure_terminal_state() -> void:
	var cmd: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	await _history.execute_command(cmd)
	var snapshots: Array[Dictionary] = []
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				snapshots.append(snapshot),
		) as Error
	)
	cmd.undo_success = false
	assert_false(_history.undo_last())
	assert_eq(
		snapshots.size(),
		2,
		"失败同步操作也必须通知 busy 和解锁终态。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[0],
			"is_processing_operation"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			snapshots[0],
			"can_undo"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			snapshots[0],
			"is_processing_async"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			snapshots[1],
			"is_processing_operation"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[1],
			"can_undo"
		)
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[1],
			"undo_count"
		),
		1
	)
	cmd.undo_success = true
	snapshots.clear()
	assert_true(_history.undo_last())
	assert_eq(
		snapshots.size(),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"redo_count"
		),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"can_redo"
		)
	)
	cmd.redo_success = false
	snapshots.clear()
	assert_false(_history.redo())
	assert_eq(
		snapshots.size(),
		2,
		"失败重做仍必须恢复可用按钮状态。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"redo_count"
		),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"can_redo"
		)
	)
	cmd.redo_success = true
	snapshots.clear()
	assert_true(_history.redo())
	assert_eq(
		snapshots.size(),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"undo_count"
		),
		1
	)
	assert_false(_history.is_processing_operation)


func test_async_history_notifications_hold_busy_until_actual_completion() -> void:
	var snapshots: Array[Dictionary] = []
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				snapshots.append(snapshot),
		) as Error
	)
	var cmd: ManualAsyncCommand = ManualAsyncCommand.new()
	@warning_ignore("missing_await")
	@warning_ignore("return_value_discarded")
	_history.execute_command(cmd)
	assert_eq(
		snapshots.size(),
		2,
		"异步命令进入等待前应发布同步 busy 和异步 busy。"
	)
	assert_true(_history.is_processing_operation)
	assert_true(_history.is_processing_async)
	assert_eq(_history.undo_count, 0)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"is_processing_async"
		)
	)
	cmd.complete()
	await get_tree().process_frame
	assert_eq(
		snapshots.size(),
		3
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"undo_count"
		),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"can_undo"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"is_processing_operation"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"is_processing_async"
		)
	)
	snapshots.clear()
	@warning_ignore("missing_await")
	@warning_ignore("return_value_discarded")
	_history.undo_last_async()
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"is_processing_async"
		)
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"undo_count"
		),
		1,
		"等待中快照应保留提交前来源栈。"
	)
	cmd.complete()
	await get_tree().process_frame
	assert_eq(
		snapshots.size(),
		3
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"redo_count"
		),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"can_redo"
		)
	)


func test_async_failed_history_notifications_restore_availability_without_moving_stack() -> void:
	var cmd: AsyncUndoOutcomeCommand = AsyncUndoOutcomeCommand.new(_history, false)
	_history.record(cmd)
	var snapshots: Array[Dictionary] = []
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				snapshots.append(snapshot),
		) as Error
	)
	assert_false(await _history.undo_last_async())
	assert_eq(
		snapshots.size(),
		3
	)
	assert_true(cmd.hook_saw_async_lock, "失败结果 hook 完成前不得过早通知 ready。")
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"undo_count"
		),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"redo_count"
		),
		0
	)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"can_undo"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"is_processing_async"
		)
	)


func test_async_notification_cannot_lose_completion_emitted_by_observer() -> void:
	var cmd: ManualAsyncCommand = ManualAsyncCommand.new()
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				if GFVariantData.get_option_bool(snapshot, "is_processing_async"):
					cmd.complete(),
		) as Error
	)
	var result: Variant = await _history.execute_command(cmd)

	assert_true(result is Signal)
	assert_eq(
		_history.undo_count,
		1,
		"async 通知监听器立即完成命令时，完成 Signal 必须已经接线。"
	)
	assert_false(_history.is_processing_operation)
	assert_false(_history.is_processing_async)


func test_history_notification_rejects_mutation_even_after_unlock() -> void:
	var nested_counter: CounterState = CounterState.new()
	var nested_cmd: CounterCommand = CounterCommand.new(nested_counter)
	var observations: Dictionary = {}
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				if not GFVariantData.get_option_bool(snapshot, "can_undo"):
					return
				observations["can_undo"] = _history.can_undo()
				observations["execute_result"] = _history.call("execute_command", nested_cmd)
				_history.record(nested_cmd)
				_history.clear()
				_history.max_history_size = 1
				observations["undo_result"] = _history.undo_last()
				observations["redo_result"] = _history.redo()
				var blocked_single: Dictionary = _history.deserialize_history(
					[],
					func(_data: Dictionary) -> GFUndoableCommand:
						return nested_cmd,
					null
				)
				assert_false(GFVariantData.get_option_bool(blocked_single, "ok"))
				var blocked_full: Dictionary = _history.deserialize_full_history(
					{},
					func(_data: Dictionary) -> GFUndoableCommand:
						return nested_cmd,
					null
				)
				assert_false(GFVariantData.get_option_bool(blocked_full, "ok")),
		) as Error
	)
	_history.record(CounterCommand.new(CounterState.new()))

	assert_true(
		GFVariantData.get_option_bool(observations, "can_undo"),
		"观察状态必须反映已释放的真实锁。"
	)
	assert_eq(
		nested_counter.value,
		0,
		"只读观察点不得启动嵌套业务命令。"
	)
	assert_true(observations.get("execute_result") == null)
	assert_false(
		GFVariantData.get_option_bool(
			observations,
			"undo_result",
			true
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			observations,
			"redo_result",
			true
		)
	)
	assert_eq(_history.undo_count, 1)
	assert_eq(_history.max_history_size, 1024)
	for _index: int in range(8):
		assert_push_warning("[GFCommandHistoryUtility][command_history_utility.mutation_during_notification] History notifications are read-only; mutation request ignored.")


func test_busy_notification_dispose_stops_command_before_business_execution() -> void:
	var counter: CounterState = CounterState.new()
	var snapshots: Array[Dictionary] = []
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				snapshots.append(snapshot)
				if GFVariantData.get_option_bool(snapshot, "is_processing_operation"):
					_history.dispose(),
		) as Error
	)
	var result: Variant = await _history.execute_command(CounterCommand.new(counter))

	assert_true(result == null)
	assert_eq(
		counter.value,
		0,
		"busy 通知取消生命周期后不得继续调用 execute。"
	)
	assert_eq(_history.undo_count, 0)
	assert_false(_history.is_processing_operation)
	assert_eq(
		snapshots.size(),
		2,
		"取消应在 busy 发射结束后发布空闲重置状态。"
	)
	assert_gt(
		GFVariantData.get_option_int(
			snapshots[1],
			"revision"
		),
		GFVariantData.get_option_int(
			snapshots[0],
			"revision"
		)
	)


func test_async_notification_init_stops_old_operation_without_waiting_or_recording() -> void:
	var cmd: ManualAsyncCommand = ManualAsyncCommand.new()
	var snapshots: Array[Dictionary] = []
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				snapshots.append(snapshot)
				if GFVariantData.get_option_bool(snapshot, "is_processing_async"):
					_history.init(),
		) as Error
	)
	var result: Variant = _history.call("execute_command", cmd)

	assert_true(
		result is Signal,
		"生命周期失效仍保留 execute 的原始结果。"
	)
	assert_eq(cmd.execute_count, 1)
	assert_eq(
		snapshots.size(),
		3,
		"同步 busy、异步 busy 和 reset 状态应依次发布。"
	)
	assert_false(_history.is_processing_async)
	assert_false(_history.is_processing_operation)
	cmd.complete()
	await get_tree().process_frame
	assert_eq(
		_history.undo_count,
		0,
		"旧 Signal 的迟到完成不得提交新生命周期。"
	)
	assert_eq(
		snapshots.size(),
		3,
		"旧操作不得再次发布伪终态。"
	)


func test_terminal_notification_reset_preserves_order_and_leaves_next_operation_available() -> void:
	var snapshots: Array[Dictionary] = []
	var _reset_connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				if GFVariantData.get_option_int(snapshot, "undo_count") > 0:
					_history.dispose(),
		) as Error
	)
	var _observer_connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				snapshots.append(snapshot),
		) as Error
	)
	var counter: CounterState = CounterState.new()
	await _history.execute_command(CounterCommand.new(counter))

	assert_eq(counter.value, 1)
	assert_eq(_history.undo_count, 0)
	assert_eq(
		snapshots.size(),
		3,
		"晚注册监听器应按 busy、提交、reset 顺序观察，不能先看到较新 reset。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[1],
			"undo_count"
		),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[2],
			"undo_count"
		),
		0
	)
	for index: int in range(
		1,
		snapshots.size()
	):
		assert_gt(
			GFVariantData.get_option_int(
				snapshots[index],
				"revision"
			),
			GFVariantData.get_option_int(
				snapshots[index - 1],
				"revision"
			)
		)
	await _history.execute_command(CounterCommand.new(counter))
	assert_eq(
		counter.value,
		2,
		"通知完成后必须释放观察保护，允许后续独立操作。"
	)


func test_restore_notifications_include_failed_terminal_and_capacity_trim() -> void:
	_history.record(CounterCommand.new(CounterState.new()))
	var snapshots: Array[Dictionary] = []
	var _connected: Error = (
		_history.history_changed.connect(
			func(snapshot: Dictionary) -> void:
				snapshots.append(snapshot),
		) as Error
	)
	var rejected: Dictionary = _history.deserialize_history(
		[{}],
		func(_data: Dictionary) -> GFUndoableCommand:
			return null,
		null
	)
	assert_false(GFVariantData.get_option_bool(rejected, "ok"))
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] deserialize_history failed: builder did not return a GFUndoableCommand.")
	assert_eq(
		snapshots.size(),
		2,
		"失败 restore 也应在候选构建后发布解锁状态。"
	)
	assert_eq(_history.undo_count, 1)
	assert_true(
		GFVariantData.get_option_bool(
			snapshots[-1],
			"can_undo"
		)
	)
	snapshots.clear()
	var accepted: Dictionary = _history.deserialize_full_history(
		{
			"undo": [{}, {}],
			"redo": [{}],
		},
		func(_data: Dictionary) -> GFUndoableCommand:
			return CounterCommand.new(CounterState.new()),
		null
	)
	assert_true(GFVariantData.get_option_bool(accepted, "ok"))
	assert_eq(
		snapshots.size(),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"undo_count"
		),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"redo_count"
		),
		1
	)
	_history.max_history_size = 1
	assert_eq(
		snapshots.size(),
		3,
		"容量裁剪必须发布最终深度。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"undo_count"
		),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(
			snapshots[-1],
			"redo_count"
		),
		1
	)


func test_undoable_command_default_action_name_is_empty() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()

	assert_eq(
		cmd.action_name,
		"",
		"可撤销命令默认不应生成历史面板展示文案。"
	)


## 验证 record 后 undo_count 自增。
func test_record_increases_undo_count() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: CounterCommand = CounterCommand.new(counter)
	cmd.execute()
	_history.record(cmd)

	assert_eq(
		_history.undo_count,
		1,
		"record 后撤销栈应有一条记录。"
	)


## 验证 record 后 redo_count 归零（新操作打断重做分支）。
func test_record_clears_redo_stack() -> void:
	var counter: CounterState = CounterState.new()
	var cmd1: CounterCommand = CounterCommand.new(counter)
	cmd1.execute()
	_history.record(cmd1)

	var _undo_last_result_46: Variant = _history.undo_last()
	assert_eq(
		_history.redo_count,
		1,
		"撤销后重做栈应有一条。"
	)

	var cmd2: CounterCommand = CounterCommand.new(counter)
	cmd2.execute()
	_history.record(cmd2)

	assert_eq(
		_history.redo_count,
		0,
		"record 新命令后重做栈应被清空。"
	)


## 验证 execute_command 会执行命令并自动记录到撤销栈。
func test_execute_command_executes_and_records() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: CounterCommand = CounterCommand.new(counter)

	await _history.execute_command(cmd)

	assert_eq(
		counter.value,
		1,
		"execute_command 应先执行命令。"
	)
	assert_eq(
		_history.undo_count,
		1,
		"execute_command 后应自动记录到撤销栈。"
	)


func test_execute_command_injects_history_architecture() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	_history.inject_dependencies(arch)

	var cmd: InjectedHistoryCommand = InjectedHistoryCommand.new()
	await _history.execute_command(cmd)

	assert_eq(
		cmd.injected_architecture,
		arch,
		"History 执行命令时应注入自身所属架构。"
	)
	arch.dispose()


func test_execute_command_can_skip_history_recording() -> void:
	var cmd: ConditionalRecordCommand = ConditionalRecordCommand.new(false)

	var result: Variant = await _history.execute_command(cmd)

	assert_eq(
		GFVariantData.to_int(result),
		1,
		"execute_command 应返回命令原始结果。"
	)
	assert_eq(
		cmd.execute_count,
		1,
		"跳过记录不应跳过命令执行。"
	)
	assert_eq(
		_history.undo_count,
		0,
		"should_record 返回 false 时不应写入撤销栈。"
	)


# --- 测试：undo_last ---

class AsyncOutcomeCommand extends GFUndoableCommand:
	var ticket: Completion
	var mode: String
	var observed: Array = []
	var history: GFCommandHistoryUtility
	var held: bool = true

	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		ticket = Completion.new()
		match mode:
			"none":
				ticket.finish.call_deferred()
			"many":
				ticket.finish.call_deferred([true, "done"])
			_:
				ticket.finish.call_deferred(mode != "reject")
		return ticket.completed


	func should_record(outcome: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
		observed.append(outcome)
		held = held and history.is_processing_async
		return not outcome is bool or outcome


	func is_redo_successful(outcome: Variant, context: GFUndoableCommand.HistoryContext) -> bool:
		return should_record(outcome, context)


func test_execute_and_redo_share_completion_payload_but_execute_returns_the_signal() -> void:
	var expected: Dictionary = {
		"none": null,
		"accept": true,
		"reject": false,
		"many": [true, "done"],
	}
	for mode: String in expected:
		_history.clear()
		var cmd: AsyncOutcomeCommand = AsyncOutcomeCommand.new()
		cmd.mode = mode
		cmd.history = _history
		var result: Variant = await _history.execute_command(cmd)
		assert_true(result is Signal)
		assert_eq(
			cmd.observed,
			[expected[mode]]
		)
		assert_eq(
			_history.undo_count,
			int(mode != "reject")
		)
		if mode == "reject":
			_history.record(cmd)
		assert_true(_history.undo_last())
		assert_eq(
			await _history.redo_async(),
			mode != "reject"
		)
		assert_eq(
			cmd.observed,
			[expected[mode], expected[mode]]
		)
		assert_eq(
			_history.undo_count,
			int(mode != "reject")
		)
		assert_eq(
			_history.redo_count,
			int(mode == "reject")
		)
		assert_true(cmd.held)
		cmd.history = null


func test_execute_command_async_records_after_completion() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: AsyncCounterCommand = AsyncCounterCommand.new(
		counter,
		5,
		0
	)

	@warning_ignore("missing_await")
	_history.execute_command(cmd)
	assert_eq(
		_history.undo_count,
		0,
		"异步命令完成前，不应提前写入撤销栈。"
	)

	await get_tree().process_frame
	await get_tree().process_frame

	assert_eq(
		counter.value,
		5,
		"异步 execute 完成后应更新状态。"
	)
	assert_eq(
		_history.undo_count,
		1,
		"异步命令完成后才应写入撤销栈。"
	)


func test_undo_last_restores_state() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: CounterCommand = CounterCommand.new(counter)
	cmd.execute()
	_history.record(cmd)

	assert_eq(
		counter.value,
		1,
		"execute 后 value 应为 1。"
	)

	var _undo_last_result_114: Variant = _history.undo_last()
	assert_eq(
		counter.value,
		0,
		"undo_last 后 value 应恢复为 0。"
	)


## 验证 undo_last 将命令压入重做栈。
func test_undo_last_moves_to_redo_stack() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: CounterCommand = CounterCommand.new(counter)
	cmd.execute()
	_history.record(cmd)
	var _undo_last_result_124: Variant = _history.undo_last()

	assert_eq(
		_history.redo_count,
		1,
		"undo_last 后重做栈应有一条。"
	)
	assert_eq(
		_history.undo_count,
		0,
		"undo_last 后撤销栈应为空。"
	)


## 验证撤销栈为空时 undo_last 返回 false 且不崩溃。
func test_undo_last_empty_stack_returns_false() -> void:
	var result: bool = _history.undo_last()
	assert_false(result, "空栈时 undo_last 应返回 false。")


## 验证同步 undo 遇到异步命令时会回滚撤销栈并提示使用异步接口。
func test_undo_last_rejects_async_command_and_preserves_stack() -> void:
	var cmd: ManualAsyncCommand = ManualAsyncCommand.new()
	_history.record(cmd)

	var result: bool = _history.undo_last()

	assert_false(result, "同步 undo_last 不应接受异步命令。")
	assert_true(cmd.undo_called, "同步 undo_last 应调用命令以识别返回值。")
	assert_eq(
		_history.undo_count,
		1,
		"异步命令被拒绝后应放回撤销栈。"
	)
	assert_eq(
		_history.redo_count,
		0,
		"异步命令被拒绝后不应进入重做栈。"
	)
	assert_push_warning("[GFCommandHistoryUtility][command_history_utility.synchronous_undo_async_command] undo_last() does not support asynchronous commands; use await undo_last_async().")


func test_failed_sync_undo_preserves_both_stack_orders() -> void:
	_history.max_history_size = 0
	var failing_cmd: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var redo_first: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var redo_second: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var redo_third: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	_history.record(failing_cmd)
	_history.record(redo_first)
	_history.record(redo_second)
	_history.record(redo_third)
	assert_true(
		_history.undo_last(),
		"测试前置撤销第三条命令应成功。"
	)
	assert_true(
		_history.undo_last(),
		"测试前置撤销第二条命令应成功。"
	)
	assert_true(
		_history.undo_last(),
		"测试前置撤销第一条命令应成功。"
	)
	_history.max_history_size = 3
	failing_cmd.undo_success = false
	var undo_before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()

	var result: bool = _history.undo_last()

	assert_false(result, "命令报告撤销失败时 undo_last 应返回 false。")
	var undo_after: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_after: Array[GFUndoableCommand] = _history.get_redo_history()
	assert_eq(
		undo_after.size(),
		undo_before.size(),
		"失败撤销不得改变撤销栈深度。"
	)
	if undo_after.size() == undo_before.size():
		assert_same(
			undo_after[0],
			undo_before[0],
			"失败撤销必须把命令恢复到原撤销栈位置。"
		)
	assert_eq(
		redo_after.size(),
		redo_before.size(),
		"失败撤销不得触发重做栈容量裁剪。"
	)
	if redo_after.size() == redo_before.size():
		for index: int in range(redo_before.size()):
			assert_same(
				redo_after[index],
				redo_before[index],
				"失败撤销不得改变重做栈顺序。"
			)


# --- 测试：redo ---

## 验证 redo 重新执行被撤销的命令。
func test_redo_reapplies_command() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: CounterCommand = CounterCommand.new(counter)
	cmd.execute()
	_history.record(cmd)
	var _undo_last_result_158: Variant = _history.undo_last()

	assert_eq(
		counter.value,
		0,
		"undo 后 value 应为 0。"
	)

	var _redo_result_162: Variant = _history.redo()
	assert_eq(
		counter.value,
		1,
		"redo 后 value 应恢复为 1。"
	)


## 验证 redo 后命令重回撤销栈。
func test_redo_moves_back_to_undo_stack() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: CounterCommand = CounterCommand.new(counter)
	cmd.execute()
	_history.record(cmd)
	var _undo_last_result_172: Variant = _history.undo_last()
	var _redo_result_173: Variant = _history.redo()

	assert_eq(
		_history.undo_count,
		1,
		"redo 后撤销栈应有一条。"
	)
	assert_eq(
		_history.redo_count,
		0,
		"redo 后重做栈应为空。"
	)


## 验证重做栈为空时 redo 返回 false 且不崩溃。
func test_redo_empty_stack_returns_false() -> void:
	var result: bool = _history.redo()
	assert_false(result, "空栈时 redo 应返回 false。")


## 验证同步 redo 遇到异步命令时会回滚重做栈并提示使用异步接口。
func test_redo_rejects_async_command_and_preserves_stack() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: AsyncCounterCommand = AsyncCounterCommand.new(
		counter,
		5,
		0
	)
	_history.record(cmd)
	await _history.undo_last_async()

	var result: bool = _history.redo()

	assert_false(result, "同步 redo 不应接受异步命令。")
	assert_eq(
		_history.undo_count,
		0,
		"异步 redo 被拒绝后不应进入撤销栈。"
	)
	assert_eq(
		_history.redo_count,
		1,
		"异步 redo 被拒绝后应放回重做栈。"
	)
	assert_push_warning("[GFCommandHistoryUtility][command_history_utility.synchronous_redo_async_command] redo() does not support asynchronous commands; use await redo_async().")


func test_failed_sync_redo_preserves_both_stack_orders() -> void:
	_history.max_history_size = 0
	var undo_first: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var undo_second: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var undo_third: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var failing_cmd: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	_history.record(undo_first)
	_history.record(undo_second)
	_history.record(undo_third)
	_history.record(failing_cmd)
	assert_true(
		_history.undo_last(),
		"测试前置撤销失败命令应成功。"
	)
	_history.max_history_size = 3
	failing_cmd.redo_success = false
	var undo_before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()

	var result: bool = _history.redo()

	assert_false(result, "命令报告重做失败时 redo 应返回 false。")
	var undo_after: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_after: Array[GFUndoableCommand] = _history.get_redo_history()
	assert_eq(
		undo_after.size(),
		undo_before.size(),
		"失败重做不得触发撤销栈容量裁剪。"
	)
	if undo_after.size() == undo_before.size():
		for index: int in range(undo_before.size()):
			assert_same(
				undo_after[index],
				undo_before[index],
				"失败重做不得改变撤销栈顺序。"
			)
	assert_eq(
		redo_after.size(),
		redo_before.size(),
		"失败重做不得改变重做栈深度。"
	)
	if redo_after.size() == redo_before.size():
		assert_same(
			redo_after[0],
			redo_before[0],
			"失败重做必须把命令恢复到原重做栈位置。"
		)


## 验证 undo_last_async 会等待异步撤销命令完成后再移动到重做栈。
func test_undo_last_async_awaits_async_command() -> void:
	var counter: CounterState = CounterState.new(10)
	var cmd: AsyncCounterCommand = AsyncCounterCommand.new(
		counter,
		20,
		0
	)
	_history.record(cmd)

	var result: bool = await _history.undo_last_async()

	assert_true(result, "异步撤销完成后应返回 true。")
	assert_true(cmd.undo_hook_called, "无参数完成 Signal 仍应调用默认成功 hook。")
	assert_true(
		cmd.observed_undo_payload == null,
		"无参数完成 Signal 应规范化为 null。"
	)
	assert_eq(
		counter.value,
		0,
		"异步 undo 完成后应恢复指定值。"
	)
	assert_eq(
		_history.redo_count,
		1,
		"异步 undo 完成后应推入重做栈。"
	)


func test_failed_async_undo_preserves_stacks_and_holds_lock_through_hook() -> void:
	_history.max_history_size = 0
	var failing_cmd: AsyncUndoOutcomeCommand = AsyncUndoOutcomeCommand.new(_history, false)
	var redo_first: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var redo_second: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var redo_third: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	_history.record(failing_cmd)
	_history.record(redo_first)
	_history.record(redo_second)
	_history.record(redo_third)
	assert_true(
		_history.undo_last(),
		"测试前置撤销第三条命令应成功。"
	)
	assert_true(
		_history.undo_last(),
		"测试前置撤销第二条命令应成功。"
	)
	assert_true(
		_history.undo_last(),
		"测试前置撤销第一条命令应成功。"
	)
	_history.max_history_size = 3
	var undo_before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()

	var result: bool = await _history.undo_last_async()

	assert_false(result, "异步命令报告撤销失败时 undo_last_async 应返回 false。")
	assert_eq(
		typeof(failing_cmd.observed_payload),
		TYPE_BOOL,
		"单参数完成 Signal 应保留参数类型。"
	)
	assert_false(
		GFVariantData.to_bool(failing_cmd.observed_payload, true),
		"单参数完成 Signal 应直接传给撤销结果 hook。"
	)
	assert_true(failing_cmd.hook_saw_async_lock, "撤销结果 hook 执行期间必须继续持有异步历史锁。")
	assert_false(_history.is_processing_async, "异步撤销终态提交后必须释放历史锁。")
	var undo_after: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_after: Array[GFUndoableCommand] = _history.get_redo_history()
	assert_eq(
		undo_after.size(),
		undo_before.size(),
		"失败异步撤销不得改变撤销栈深度。"
	)
	if undo_after.size() == undo_before.size():
		assert_same(
			undo_after[0],
			undo_before[0],
			"失败异步撤销必须保持原撤销栈位置。"
		)
	assert_eq(
		redo_after.size(),
		redo_before.size(),
		"失败异步撤销不得触发重做栈容量裁剪。"
	)
	if redo_after.size() == redo_before.size():
		for index: int in range(redo_before.size()):
			assert_same(
				redo_after[index],
				redo_before[index],
				"失败异步撤销不得改变重做栈顺序。"
			)


func test_sync_outcome_hook_cannot_clear_or_reenter_history() -> void:
	var cmd: ReentrantUndoOutcomeCommand = ReentrantUndoOutcomeCommand.new(_history)
	var redo_cmd: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking({ "id": "undo_source" }),
			"ok"
		),
		"测试命令快照应可保存。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			redo_cmd.try_set_snapshot_blocking({ "id": "redo_source" }),
			"ok"
		),
		"测试重做命令快照应可保存。"
	)
	_history.record(cmd)
	_history.record(redo_cmd)
	assert_true(
		_history.undo_last(),
		"测试前置撤销应生成非空重做栈。"
	)
	_history.max_history_size = 3
	var undo_before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()
	var serialized_before: Dictionary = _history.serialize_full_history(null)["data"]

	var result: bool = _history.undo_last()

	assert_false(result, "失败结果 hook 外层撤销应返回 false。")
	assert_false(cmd.reentrant_undo_result, "结果 hook 内不得重入另一条撤销操作。")
	assert_eq(
		cmd.nested_execute_count,
		0,
		"结果 hook 内的嵌套 execute_command 不得执行业务命令。"
	)
	assert_true(
		cmd.nested_execute_result == null,
		"被拒绝的嵌套 execute_command 应返回 null。"
	)
	assert_eq(
		cmd.observed_max_history_size,
		3,
		"结果 hook 内不得修改历史容量。"
	)
	assert_push_warning("[GFCommandHistoryUtility][command_history_utility.record_during_operation] A history operation is active; new history record ignored.")
	assert_push_warning("[GFCommandHistoryUtility][command_history_utility.execute_during_operation] A history operation is active; new execution request ignored.")
	assert_push_warning("[GFCommandHistoryUtility][command_history_utility.capacity_change_during_operation] A history operation is active; capacity change ignored.")
	assert_push_warning("[GFCommandHistoryUtility][command_history_utility.clear_during_operation] A history operation is active; clear request ignored.")
	assert_eq(
		cmd.observed_serialized_history,
		serialized_before,
		"结果 hook 内序列化必须观察到提交前完整历史。"
	)
	_assert_same_history_ids(
		cmd.observed_undo_history_ids,
		undo_before,
		"结果 hook 内撤销栈必须保持提交前身份与顺序。"
	)
	_assert_same_history_ids(
		cmd.observed_redo_history_ids,
		redo_before,
		"结果 hook 内重做栈必须保持提交前身份与顺序。"
	)
	var undo_after: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_after: Array[GFUndoableCommand] = _history.get_redo_history()
	assert_eq(
		undo_after.size(),
		undo_before.size(),
		"hook 内 clear 与重入不得改变撤销栈。"
	)
	if undo_after.size() == undo_before.size():
		assert_same(
			undo_after[0],
			undo_before[0],
			"失败命令应回到原撤销栈位置。"
		)
	assert_eq(
		redo_after.size(),
		redo_before.size(),
		"hook 内 clear 与重入不得改变重做栈。"
	)
	if redo_after.size() == redo_before.size():
		assert_same(
			redo_after[0],
			redo_before[0],
			"既有重做命令的身份与顺序必须保留。"
		)
	assert_false(
		undo_after.has(cmd.nested_record_command),
		"结果 hook 内的 record 请求不得写入历史。"
	)


func test_dispose_in_async_outcome_hook_does_not_commit_stale_generation() -> void:
	var replacement: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var cmd: AsyncUndoOutcomeCommand = AsyncUndoOutcomeCommand.new(_history, false)
	cmd.dispose_in_hook = true
	cmd.replacement_after_dispose = replacement
	_history.record(cmd)

	var result: bool = await _history.undo_last_async()

	assert_false(result, "hook 切换生命周期后旧异步撤销必须返回 false。")
	assert_true(cmd.hook_saw_async_lock, "dispose 前的结果 hook 仍应观察到异步锁。")
	assert_false(_history.is_processing_async, "dispose 切代后不得遗留旧异步锁。")
	var undo_history: Array[GFUndoableCommand] = _history.get_undo_history()
	assert_eq(
		undo_history.size(),
		1,
		"新生命周期写入的历史不得被旧操作覆盖。"
	)
	if undo_history.size() == 1:
		assert_same(
			undo_history[0],
			replacement,
			"旧操作不得把失败命令恢复进新生命周期。"
		)
	assert_eq(
		_history.redo_count,
		0,
		"旧操作不得向新生命周期的重做栈提交。"
	)


## 验证异步撤销过程中不会允许第二次撤销污染栈顺序。
func test_undo_last_async_blocks_reentrant_history_mutation() -> void:
	var first_cmd: CounterCommand = CounterCommand.new(CounterState.new())
	var second_cmd: ManualAsyncCommand = ManualAsyncCommand.new()
	assert_true(
		GFVariantData.get_option_bool(
			first_cmd.try_set_snapshot_blocking({ "id": "first" }),
			"ok"
		),
		"第一条测试命令快照应可保存。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			second_cmd.try_set_snapshot_blocking({ "id": "second" }),
			"ok"
		),
		"第二条测试命令快照应可保存。"
	)
	_history.record(first_cmd)
	_history.record(second_cmd)
	var undo_before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()
	var serialized_before: Dictionary = _history.serialize_full_history(null)["data"]

	@warning_ignore("missing_await")
	@warning_ignore("return_value_discarded")
	_history.undo_last_async()
	await get_tree().process_frame

	var sync_result: bool = _history.undo_last()

	assert_true(second_cmd.undo_called, "第一条异步 undo 应已开始执行。")
	assert_false(sync_result, "异步 undo 未完成时，同步 undo 应被拒绝。")
	assert_eq(
		_history.undo_count,
		2,
		"异步等待期间来源栈必须保持提交前深度。"
	)
	_assert_same_history(
		_history.get_undo_history(),
		undo_before,
		"异步等待期间撤销栈身份与顺序必须不变。"
	)
	_assert_same_history(
		_history.get_redo_history(),
		redo_before,
		"异步等待期间重做栈身份与顺序必须不变。"
	)
	assert_eq(
		GFVariantData.get_option_dictionary(
			_history.serialize_full_history(null),
			"data"
		),
		serialized_before,
		"异步等待期间序列化必须保留完整提交前历史。"
	)

	second_cmd.complete()
	await get_tree().process_frame

	assert_eq(
		_history.undo_count,
		1,
		"异步 undo 成功后才应从来源栈移除命令。"
	)
	assert_eq(
		_history.redo_count,
		1,
		"异步 undo 完成后才应写入 redo 栈。"
	)


func test_async_stall_warning_keeps_history_locked_until_late_completion() -> void:
	var cmd: ManualAsyncCommand = ManualAsyncCommand.new()
	_history.async_stall_warning_seconds = 0.001
	_history.record(cmd)

	@warning_ignore("missing_await")
	@warning_ignore("return_value_discarded")
	_history.undo_last_async()
	for _frame: int in range(5):
		await get_tree().process_frame

	assert_true(_history.is_processing_async, "告警阈值不能被当成异步命令终态。")
	assert_eq(
		_history.undo_count,
		1,
		"命令等待期间必须保留在来源 undo 栈。"
	)
	assert_eq(
		_history.redo_count,
		0,
		"命令等待期间不得提前写入 redo 栈。"
	)
	_history.record(CounterCommand.new(CounterState.new()))
	assert_eq(
		_history.undo_count,
		1,
		"迟到完成前新的历史 mutation 必须继续被锁拒绝。"
	)

	cmd.complete()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_false(_history.is_processing_async, "真实完成后应释放历史锁。")
	assert_eq(
		_history.redo_count,
		1,
		"迟到完成后命令应只进入正确的 redo 栈。"
	)
	assert_push_warning("[GFCommandHistoryUtility][command_history_utility.async_command_pending] The asynchronous command is still pending; the history lock remains held until its actual terminal state.")
	assert_push_warning("[GFCommandHistoryUtility][command_history_utility.record_during_async_command] An asynchronous command is active; new history record ignored.")


func test_dispose_cancels_pending_async_history_operation() -> void:
	var cmd: ManualAsyncCommand = ManualAsyncCommand.new()

	@warning_ignore("missing_await")
	_history.execute_command(cmd)
	await get_tree().process_frame
	assert_true(_history.is_processing_async, "异步命令未完成时应进入处理锁。")

	_history.dispose()
	cmd.complete()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_false(_history.is_processing_async, "dispose 应解除异步处理锁。")
	assert_eq(
		_history.undo_count,
		0,
		"dispose 后旧异步命令完成不应写入历史。"
	)


## 验证 redo_async 会等待异步执行命令完成后再移动回撤销栈。
func test_redo_async_awaits_async_command() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: AsyncCounterCommand = AsyncCounterCommand.new(
		counter,
		20,
		0
	)
	_history.record(cmd)
	await _history.undo_last_async()

	var result: bool = await _history.redo_async()

	assert_true(result, "异步重做完成后应返回 true。")
	assert_true(cmd.redo_hook_called, "无参数完成 Signal 仍应调用默认重做成功 hook。")
	assert_true(
		cmd.observed_redo_payload == null,
		"无参数完成 Signal 应规范化为 null。"
	)
	assert_eq(
		counter.value,
		20,
		"异步 redo 完成后应应用指定值。"
	)
	assert_eq(
		_history.undo_count,
		1,
		"异步 redo 完成后应推回撤销栈。"
	)


func test_failed_async_redo_preserves_stacks_and_normalizes_multi_payload() -> void:
	_history.max_history_size = 0
	var undo_first: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var undo_second: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var undo_third: ConditionalOutcomeCommand = ConditionalOutcomeCommand.new()
	var failing_cmd: AsyncRedoOutcomeCommand = AsyncRedoOutcomeCommand.new(
		_history,
		false,
		"redo_rejected"
	)
	_history.record(undo_first)
	_history.record(undo_second)
	_history.record(undo_third)
	_history.record(failing_cmd)
	assert_true(
		_history.undo_last(),
		"测试前置撤销失败命令应成功。"
	)
	_history.max_history_size = 3
	var undo_before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()

	var result: bool = await _history.redo_async()

	assert_false(result, "异步命令报告重做失败时 redo_async 应返回 false。")
	assert_true(
		failing_cmd.observed_payload is Array,
		"多参数完成 Signal 应规范化为 Array。"
	)
	var observed_payload: Array = GFVariantData.as_array(failing_cmd.observed_payload)
	assert_eq(
		observed_payload,
		[false, "redo_rejected"],
		"多参数完成 Signal 应以保持顺序的 Array 传给重做结果 hook。"
	)
	assert_true(failing_cmd.hook_saw_async_lock, "重做结果 hook 执行期间必须继续持有异步历史锁。")
	assert_false(_history.is_processing_async, "异步重做终态提交后必须释放历史锁。")
	var undo_after: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_after: Array[GFUndoableCommand] = _history.get_redo_history()
	assert_eq(
		undo_after.size(),
		undo_before.size(),
		"失败异步重做不得触发撤销栈容量裁剪。"
	)
	if undo_after.size() == undo_before.size():
		for index: int in range(undo_before.size()):
			assert_same(
				undo_after[index],
				undo_before[index],
				"失败异步重做不得改变撤销栈顺序。"
			)
	assert_eq(
		redo_after.size(),
		redo_before.size(),
		"失败异步重做不得改变重做栈深度。"
	)
	if redo_after.size() == redo_before.size():
		assert_same(
			redo_after[0],
			redo_before[0],
			"失败异步重做必须保持原重做栈位置。"
		)


# --- 测试：clear 与辅助方法 ---

## 验证 clear 清空两个栈。
func test_clear_empties_both_stacks() -> void:
	var counter: CounterState = CounterState.new()
	var cmd: CounterCommand = CounterCommand.new(counter)
	cmd.execute()
	_history.record(cmd)
	var _undo_last_result_275: Variant = _history.undo_last()

	_history.clear()

	assert_eq(
		_history.undo_count,
		0,
		"clear 后撤销栈应为空。"
	)
	assert_eq(
		_history.redo_count,
		0,
		"clear 后重做栈应为空。"
	)


## 验证 can_undo 与 can_redo 的返回值。
func test_can_undo_and_can_redo() -> void:
	assert_false(
		_history.can_undo(),
		"初始时 can_undo 应为 false。"
	)
	assert_false(
		_history.can_redo(),
		"初始时 can_redo 应为 false。"
	)

	var counter: CounterState = CounterState.new()
	var cmd: CounterCommand = CounterCommand.new(counter)
	cmd.execute()
	_history.record(cmd)

	assert_true(
		_history.can_undo(),
		"record 后 can_undo 应为 true。"
	)
	assert_false(
		_history.can_redo(),
		"record 后 can_redo 应为 false。"
	)

	var _undo_last_result_296: Variant = _history.undo_last()
	assert_false(
		_history.can_undo(),
		"undo 后 can_undo 应为 false。"
	)
	assert_true(
		_history.can_redo(),
		"undo 后 can_redo 应为 true。"
	)


## 验证 get_undo_history 和 get_redo_history 返回的数组及元素正确，且原栈不受外部修改影响。
func test_get_history_methods() -> void:
	var counter: CounterState = CounterState.new()
	var cmd1: CounterCommand = CounterCommand.new(counter)
	var cmd2: CounterCommand = CounterCommand.new(counter)
	cmd1.action_name = "动作1"
	cmd2.action_name = "动作2"

	cmd1.execute()
	_history.record(cmd1)
	cmd2.execute()
	_history.record(cmd2)

	var _undo_last_result_314: Variant = _history.undo_last()

	var undo_history: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_history: Array[GFUndoableCommand] = _history.get_redo_history()

	assert_eq(
		undo_history.size(),
		1,
		"撤销历史应有 1 个元素。"
	)
	assert_eq(
		undo_history[0].action_name,
		"动作1",
		"撤销历史的命令描述应正确。"
	)

	assert_eq(
		redo_history.size(),
		1,
		"重做历史应有 1 个元素。"
	)
	assert_eq(
		redo_history[0].action_name,
		"动作2",
		"重做历史的命令描述应正确。"
	)

	undo_history.clear()
	redo_history.clear()

	assert_eq(
		_history.undo_count,
		1,
		"返回的原撤销栈的拷贝被清空，不应影响内部撤销栈。"
	)
	assert_eq(
		_history.redo_count,
		1,
		"返回的原重做栈的拷贝被清空，不应影响内部重做栈。"
	)


# --- 测试：持久化与上限 ---

## 验证 serialize_history 能够提取正确的快照信息。
func test_serialize_history() -> void:
	var counter: CounterState = CounterState.new()
	var cmd1: CounterCommand = CounterCommand.new(counter)
	var cmd2: CounterCommand = CounterCommand.new(counter)

	cmd1.execute()
	_history.record(cmd1)
	cmd2.execute()
	_history.record(cmd2)

	var data_array: Array[Dictionary] = _history.serialize_history(null)["data"]
	var first_record: Dictionary = data_array[0]
	var second_record: Dictionary = data_array[1]
	assert_eq(
		data_array.size(),
		2,
		"序列化后的数据长度应为2。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_record, "snapshot"),
		0,
		"第一个快照值应正确。"
	)
	assert_eq(
		GFVariantData.get_option_int(second_record, "snapshot"),
		1,
		"第二个快照值应正确。"
	)


## 验证 deserialize_history 能够正确通过构造器恢复栈。
func test_deserialize_history() -> void:
	var counter: CounterState = CounterState.new()
	var builder: Callable = func(data: Dictionary) -> GFUndoableCommand:
		var command: CounterCommand = CounterCommand.new(counter)
		var _snapshot_saved: bool = command.try_set_snapshot_blocking(
			GFVariantData.get_option_value(
				data,
				"snapshot",
				0
			)
		)["ok"]
		return command

	var src_data: Array[Dictionary] = [
		{ "snapshot": 5 },
		{ "snapshot": 6 },
	]
	var restored: Dictionary = _history.deserialize_history(
		src_data,
		builder,
		null
	)
	assert_true(GFVariantData.get_option_bool(restored, "ok"))

	assert_eq(
		_history.undo_count,
		2,
		"撤销栈应恢复2条。"
	)
	var _undo_last_result_365: Variant = _history.undo_last()
	assert_eq(
		counter.value,
		6,
		"反序列化后的命令能正常提取之前快照执行 undo。"
	)
	assert_eq(
		_history.redo_count,
		1,
		"撤销后正常推入重做栈。"
	)


func test_history_builder_checks_snapshot_presence_and_shape_before_capture() -> void:
	var old: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = old.try_set_snapshot_blocking("old")
	_history.record(old)
	var builder: Callable = func(data: Dictionary) -> GFUndoableCommand:
		if data.get("type") != "TakeDamage" or not data.has("snapshot"):
			return null
		if not data["snapshot"] is Dictionary:
			return null
		var snapshot: Dictionary = data["snapshot"]
		if not snapshot.get("hp") is int or snapshot["hp"] < 0:
			return null
		var command: GFUndoableCommand = GFUndoableCommand.new()
		var result: Dictionary = command.try_set_snapshot_blocking(snapshot)
		return command if result.ok else null
	var invalid: Array[Dictionary] = [
		{ "type": "TakeDamage" },
		{ "type": "TakeDamage", "snapshot": null },
		{
			"type": "TakeDamage",
			"snapshot": { "hp": "1" },
		},
		{
			"type": "TakeDamage",
			"snapshot": { "hp": -1 },
		},
	]
	for entry: Dictionary in invalid:
		var rejected_entry: Dictionary = _history.deserialize_history(
			[entry],
			builder,
			null
		)
		assert_false(GFVariantData.get_option_bool(rejected_entry, "ok"))
		assert_push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] deserialize_history failed: builder did not return a GFUndoableCommand.")
		assert_eq(
			_history.get_undo_history(),
			[old]
		)
	var valid: Dictionary = _history.deserialize_history(
		[
			{
				"type": "TakeDamage",
				"snapshot": { "hp": 0 },
			},
		],
		builder,
		null
	)
	assert_true(GFVariantData.get_option_bool(valid, "ok"))
	assert_eq(
		GFVariantData.get_option_array(
			_history.serialize_history(null),
			"data"
		),
		[
			{
				"snapshot": { "hp": 0 },
			},
		]
	)
	assert_true(
		GFVariantData.get_option_bool(
			old.try_set_snapshot_blocking(null),
			"ok"
		)
	)


func test_deserialize_history_failure_preserves_existing_stacks() -> void:
	var first: GFUndoableCommand = GFUndoableCommand.new()
	var second: GFUndoableCommand = GFUndoableCommand.new()
	_history.record(first)
	_history.record(second)
	assert_true(
		_history.undo_last(),
		"测试前置应建立 undo/redo 两个非空栈。"
	)
	var undo_before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()

	var invalid_builder: Dictionary = _history.deserialize_history(
		[
			{ "snapshot": 1 },
		],
		Callable(),
		null
	)
	assert_false(GFVariantData.get_option_bool(invalid_builder, "ok"))

	_assert_history_identity(
		undo_before,
		redo_before,
		"无效 builder"
	)
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.history_builder_invalid] Cannot deserialize_history: the supplied builder Callable is invalid.")

	var builder_state: Dictionary = { "build_count": 0 }
	var late_failure_builder: Callable = func(_data: Dictionary) -> Variant:
		var build_count: int = GFVariantData.get_option_int(builder_state, "build_count") + 1
		builder_state["build_count"] = build_count
		return GFUndoableCommand.new() if build_count == 1 else null
	var invalid_command: Dictionary = _history.deserialize_history(
		[
			{ "snapshot": 1 },
			{ "snapshot": 2 },
		],
		late_failure_builder,
		null
	)
	assert_false(GFVariantData.get_option_bool(invalid_command, "ok"))

	_assert_history_identity(
		undo_before,
		redo_before,
		"中途构建失败"
	)
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] deserialize_history failed: builder did not return a GFUndoableCommand.")

	var valid_builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()
	var invalid_entry: Dictionary = _history.deserialize_history(
		[
			{ "snapshot": 1 },
			"invalid",
		],
		valid_builder,
		null
	)
	assert_false(GFVariantData.get_option_bool(invalid_entry, "ok"))

	_assert_history_identity(
		undo_before,
		redo_before,
		"非法条目"
	)
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.history_entry_type_invalid] deserialize_history failed: history entries must be Dictionary values.")


## 验证 max_history_size 超限清理 (FIFO抛弃)。
class GraphCommand extends GFUndoableCommand:
	var rows: Array = []

	func serialize(_context: GFUndoableCommand.HistoryContext) -> Dictionary:
		return { "rows": rows }


func _restore_graph(entry: Dictionary) -> GFUndoableCommand:
	var cmd: GraphCommand = GraphCommand.new()
	cmd.rows = entry["rows"]
	return cmd


func _drive_history(operation: GFUndoSnapshotOperation) -> Dictionary:
	for _frame: int in 4096:
		var frame: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 17 })
		if operation.step(frame) != &"pending":
			break
		assert_false(
			GFVariantData.get_option_bool(
				operation.get_result(),
				"ok"
			)
		)
		assert_false(operation.get_result().has("data"))
	assert_eq(
		operation.get_status(),
		&"succeeded"
	)
	return operation.get_result()


func test_cancelled_import_releases_candidates_before_idle_even_inside_builder() -> void:
	for reentrant: bool in [true, false]:
		var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		other.init()
		var first: GFUndoableCommand = GFUndoableCommand.new()
		var handle: Array[GFUndoSnapshotOperation] = []
		var built: Array[int] = []
		var builder: Callable = func(row: Dictionary) -> GFUndoableCommand:
			if row.has("first"):
				built.append(1)
				return first
			assert_true(handle[0].cancel())
			assert_eq(other.undo_count, 1)
			return GFUndoableCommand.new()
		var op: GFUndoSnapshotOperation = _history.begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive(
				[
					{ "first": true },
					{},
				]
			),
			builder
		)
		handle.append(op)
		var idle: Callable = func(state: Dictionary) -> void:
			if not GFVariantData.get_option_bool(state, "is_processing_operation"):
				GF_ASYNC_CALL_SCRIPT.run_detached(
					other.execute_command,
					[first]
				)
		var _connected: Error = _history.history_changed.connect(idle) as Error
		for _tick: int in 64:
			if op.step(GFExecutionBudget.new({ "max_steps": 1 })) != &"pending":
				break
			if not reentrant and not built.is_empty():
				assert_true(op.cancel())
				break
		_history.history_changed.disconnect(idle)
		handle.clear()
		assert_eq(
			op.get_status(),
			&"cancelled"
		)
		assert_false(_history.is_processing_operation)
		assert_eq(_history.undo_count, 0)
		assert_eq(other.undo_count, 1)
		other.dispose()


func test_history_save_restore_share_cancel_budget_and_alias_rules() -> void:
	var empty: Dictionary = _history.serialize_history(null)
	assert_true(GFVariantData.get_option_bool(empty, "ok"))
	assert_eq(
		GFVariantData.as_array(empty["data"]),
		[]
	)
	var cmd: GraphCommand = GraphCommand.new()
	for _row: int in 80:
		cmd.rows.append({})
	cmd.rows.append(cmd.rows[0])
	_history.record(cmd)
	_history.record(GraphCommand.new())
	assert_true(_history.undo_last())
	var before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()
	for full: bool in [false, true]:
		var small: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100 })
		var bounded: Dictionary = _history.serialize_full_history(small) if full else _history.serialize_history(small)
		assert_false(GFVariantData.get_option_bool(bounded, "ok"))
		assert_false(bounded.has("data"))
		var saved: Dictionary = _drive_history(_history.begin_serialize_history(full))
		var sync: Dictionary = _history.serialize_full_history(null) if full else _history.serialize_history(null)
		assert_eq(saved, sync)
		var restore: GFUndoSnapshotOperation = _history.begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive(saved["data"]),
			_restore_graph,
			full
		)
		assert_eq(
			restore.step(GFExecutionBudget.new({ "max_steps": 1000 })),
			&"pending"
		)
		assert_eq(
			restore.get_stage(),
			&"index"
		)
		assert_true(restore.cancel())
		assert_false(_history.is_processing_operation)
		_assert_history_identity(
			before,
			redo_before,
			"取消恢复"
		)
		small.reset()
		var failed: Dictionary = (
			_history.deserialize_full_history(
				GFVariantData.get_option_dictionary(saved, "data"),
				_restore_graph,
				small
			)
			if full else _history.deserialize_history(
				GFVariantData.get_option_array(saved, "data"),
				_restore_graph,
				small
			)
		)
		assert_false(GFVariantData.get_option_bool(failed, "ok"))
		_assert_history_identity(
			before,
			redo_before,
			"超限恢复"
		)
	var transfer: GFUndoSnapshotOperation = _history.begin_deserialize_history(
		GFUndoSnapshotSource.take_exclusive(_history.serialize_full_history(null)["data"]),
		_restore_graph,
		true
	)
	var _restored: Dictionary = _drive_history(transfer)
	assert_eq(_history.redo_count, 1)
	var copy: GraphCommand = _history.get_undo_history()[0] as GraphCommand
	assert_true(
		is_same(
			copy.rows[0],
			copy.rows[-1]
		)
	)
	assert_false(
		is_same(
			copy.rows[0],
			copy.rows[1]
		)
	)
	assert_false(
		is_same(
			copy.rows[0],
			cmd.rows[0]
		)
	)
	assert_false(transfer.cancel())
	assert_eq(
		transfer.step(null),
		&"succeeded"
	)


func test_history_save_rechecks_command_versions_and_never_serializes_on_pre_cancel() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _initial: Dictionary = cmd.try_set_snapshot_blocking([1])
	_history.record(cmd)
	var op: GFUndoSnapshotOperation = _history.begin_serialize_history()
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 1 })),
		&"pending"
	)
	var _changed: Dictionary = cmd.try_set_snapshot_blocking([2])
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 200 })),
		&"failed"
	)
	assert_eq(
		GFVariantData.get_option_string(
			op.get_result(),
			"error_kind"
		),
		"source_changed"
	)
	assert_false(op.get_result().has("data"))
	var cancel: GFCancellationSource = GFCancellationSource.new()
	var _cancelled: bool = cancel.cancel()
	var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 20, "cancel_token": cancel.get_token() })
	var stopped: Dictionary = _history.serialize_history(budget)
	assert_false(GFVariantData.get_option_bool(stopped, "ok"))
	assert_eq(
		GFVariantData.get_option_int(stopped, "index"),
		-1
	)
	assert_false(stopped.has("data"))


func test_history_transfer_rejects_version_loss_and_releases_abandoned_locks() -> void:
	_history.record(GraphCommand.new())
	var op: GFUndoSnapshotOperation = _history.begin_serialize_history()
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 1 })),
		&"pending"
	)
	_history.record(GraphCommand.new())
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 1 })),
		&"failed"
	)
	assert_false(op.get_result().has("data"))
	var source: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(
		[
			{ "rows": [] },
		]
	)
	op = _history.begin_deserialize_history(source, _restore_graph)
	assert_true(_history.is_processing_operation)
	var _reclaimed: Variant = source.reclaim()
	assert_eq(
		op.get_status(),
		&"failed"
	)
	assert_false(_history.is_processing_operation)
	op = _history.begin_deserialize_history(
		GFUndoSnapshotSource.take_exclusive([]),
		_restore_graph
	)
	assert_true(_history.is_processing_operation)
	op = null
	assert_false(_history.is_processing_operation)
	assert_eq(_history.undo_count, 2)
	op = _history.begin_deserialize_history(
		GFUndoSnapshotSource.take_exclusive([]),
		_restore_graph
	)
	_history.init()
	_history.record(GraphCommand.new())
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 2 })),
		&"failed"
	)
	assert_eq(_history.undo_count, 1)


class CustomHistoryCommand extends GFUndoableCommand:
	func serialize(context: GFUndoableCommand.HistoryContext) -> Dictionary:
		return { "snapshot": context.get_snapshot() }


func test_history_roundtrip_preserves_graph_identity_and_depth_per_command() -> void:
	var shared: Dictionary = {
		"items": [42],
		"packed": PackedByteArray([3]),
	}
	var deep: Variant = 42
	for _index: int in 128:
		deep = [deep]
	for custom: bool in [false, true]:
		_history.clear()
		var first: GFUndoableCommand = CustomHistoryCommand.new() if custom else GFUndoableCommand.new()
		var last: GFUndoableCommand = CustomHistoryCommand.new() if custom else GFUndoableCommand.new()
		var _first_report: Dictionary = first.try_set_snapshot_blocking(
			[
				shared,
				shared,
				shared.items,
				shared.packed,
			]
		)
		var _last_report: Dictionary = last.try_set_snapshot_blocking(deep)
		_history.record(first)
		_history.record(last)
		assert_true(_history.undo_last())
		var data: Dictionary = _history.serialize_full_history(null)["data"]
		var builder: Callable = func(entry: Dictionary) -> GFUndoableCommand:
			var command: GFUndoableCommand = GFUndoableCommand.new()
			var _report: Dictionary = command.try_set_snapshot_blocking(entry["snapshot"])
			entry.clear()
			return command
		var undo_entries: Array = data["undo"]
		var single_result: Dictionary = _history.deserialize_history(
			undo_entries,
			builder,
			null
		)
		assert_true(GFVariantData.get_option_bool(single_result, "ok"))
		_assert_restored_aliases()
		var full_result: Dictionary = _history.deserialize_full_history(
			data,
			builder,
			null
		)
		assert_true(GFVariantData.get_option_bool(full_result, "ok"))
		_assert_restored_aliases()
		var restored: Variant = _history.get_redo_history()[0].get_snapshot()
		for _index: int in 128:
			if not restored is Array or GFVariantData.as_array(restored).size() != 1:
				fail_test("历史快照的嵌套数组被截断。")
				return
			restored = restored[0]
		assert_true(is_same(restored, 42))
		var saved_entry: Dictionary = undo_entries[0]
		assert_true(saved_entry.has("snapshot"))
		var saved: Array = saved_entry["snapshot"]
		assert_eq(
			GFVariantData.as_array(saved[2]),
			[42]
		)


func _assert_restored_aliases() -> void:
	var value: Array = _history.get_undo_history()[0].get_snapshot()
	var box: Dictionary = value[0]
	assert_true(
		is_same(
			box,
			value[1]
		)
	)
	assert_true(
		is_same(
			box["items"],
			value[2]
		)
	)
	assert_true(
		is_same(
			box["packed"],
			value[3]
		)
	)
	var items: Array = value[2]
	items.append(73)


func test_full_restore_rejects_uncopyable_entries_and_malformed_stacks() -> void:
	_history.record(GFUndoableCommand.new())
	_history.record(GFUndoableCommand.new())
	assert_true(_history.undo_last())
	var undo_stack: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_stack: Array[GFUndoableCommand] = _history.get_redo_history()
	var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()
	var cycle: Array = []
	cycle.append(cycle)
	var invalid_cycle: Dictionary = _history.deserialize_full_history(
		{
			"undo": [{}],
			"redo": [
				{ "snapshot": cycle },
			],
		},
		builder,
		null
	)
	assert_false(GFVariantData.get_option_bool(invalid_cycle, "ok"))
	cycle.clear()
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.history_entry_invalid] History entry capture failed: cycle at $[0].value[0].")
	_assert_history_identity(
		undo_stack,
		redo_stack,
		"条目无法完整复制"
	)
	var invalid_shape: Dictionary = _history.deserialize_full_history(
		{ "undo": [], "redo": 1 },
		builder,
		null
	)
	assert_false(GFVariantData.get_option_bool(invalid_shape, "ok"))
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.history_stacks_invalid] Full history requires undo and redo arrays.")
	_assert_history_identity(
		undo_stack,
		redo_stack,
		"无效的重做栈"
	)


func test_serialize_full_history_roundtrip() -> void:
	var cmd1: GFUndoableCommand = GFUndoableCommand.new()
	var cmd2: GFUndoableCommand = GFUndoableCommand.new()

	_history.record(cmd1)
	_history.record(cmd2)
	var _undo_last_result_377: Variant = _history.undo_last()

	var full_history: Dictionary = _history.serialize_full_history(null)["data"]
	var restored: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	restored.init()

	var builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()

	var result: Dictionary = restored.deserialize_full_history(
		full_history,
		builder,
		null
	)
	assert_true(GFVariantData.get_option_bool(result, "ok"))

	assert_eq(
		restored.undo_count,
		1,
		"完整历史恢复后应保留 undo 栈。"
	)
	assert_eq(
		restored.redo_count,
		1,
		"完整历史恢复后应保留 redo 栈。"
	)


func test_deserialize_full_history_failure_preserves_existing_stacks() -> void:
	var first: GFUndoableCommand = GFUndoableCommand.new()
	var second: GFUndoableCommand = GFUndoableCommand.new()
	_history.record(first)
	_history.record(second)
	assert_true(
		_history.undo_last(),
		"测试前置应建立 undo/redo 两个非空栈。"
	)
	var undo_before: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_before: Array[GFUndoableCommand] = _history.get_redo_history()
	var invalid_builder: Dictionary = _history.deserialize_full_history(
		{ "undo": [] },
		Callable(),
		null
	)
	assert_false(GFVariantData.get_option_bool(invalid_builder, "ok"))
	_assert_history_identity(
		undo_before,
		redo_before,
		"完整历史无效 builder"
	)
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.full_history_builder_invalid] Cannot deserialize_full_history: the supplied builder Callable is invalid.")

	var builder_state: Dictionary = { "build_count": 0 }
	var late_failure_builder: Callable = func(_data: Dictionary) -> Variant:
		var build_count: int = GFVariantData.get_option_int(builder_state, "build_count") + 1
		builder_state["build_count"] = build_count
		return GFUndoableCommand.new() if build_count == 1 else null

	var invalid_command: Dictionary = _history.deserialize_full_history(
		{
			"undo": [
				{ "snapshot": 1 },
			],
			"redo": [
				{ "snapshot": 2 },
			],
		},
		late_failure_builder,
		null
	)
	assert_false(GFVariantData.get_option_bool(invalid_command, "ok"))

	_assert_history_identity(
		undo_before,
		redo_before,
		"完整历史中途构建失败"
	)
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] deserialize_full_history failed: builder did not return a GFUndoableCommand.")


class HistoryClock extends GFClock:
	var now: int = 0

	func get_monotonic_msec() -> int:
		return now


class IncompatibleSerializer extends GFUndoableCommand:
	func serialize(_required: Dictionary) -> Dictionary:
		return {}


class OptionalSerializer extends GFUndoableCommand:
	func serialize(_context: GFUndoableCommand.HistoryContext, value: int = 17) -> Dictionary:
		return { "snapshot": value }


func _empty_history_builder() -> GFUndoableCommand:
	return GFUndoableCommand.new()


func _typed_history_builder(_value: int) -> GFUndoableCommand:
	return GFUndoableCommand.new()


func _typed_dictionary_builder(_row: Dictionary[String, int]) -> GFUndoableCommand:
	return GFUndoableCommand.new()


func _context_builder(_row: Dictionary, _context: int) -> GFUndoableCommand:
	return GFUndoableCommand.new()


func _optional_builder(_row: Dictionary, _context: int = 0) -> GFUndoableCommand:
	return GFUndoableCommand.new()


func test_history_callbacks_accept_defaults_and_binding_but_invalid_signatures_are_terminal() -> void:
	var original: GFUndoableCommand = IncompatibleSerializer.new()
	_history.record(original)
	var saved: Dictionary = _history.serialize_history(null)
	assert_eq(
		GFVariantData.get_option_string(saved, "error_kind"),
		"serializer_invalid"
	)
	assert_false(saved.has("data"))
	var save: GFUndoSnapshotOperation = _history.begin_serialize_history(true)
	var frame: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 64 })
	assert_eq(
		save.step(frame),
		&"failed"
	)
	assert_eq(
		GFVariantData.get_option_int(
			save.get_result(),
			"index"
		),
		0
	)
	assert_eq(
		save.step(frame),
		&"failed"
	)
	assert_false(_history.is_processing_operation)
	for builder: Callable in [
		_empty_history_builder,
		_typed_history_builder,
		_typed_dictionary_builder,
		_context_builder,
		_context_builder.bind("wrong"),
	]:
		var direct: Dictionary = _history.deserialize_history(
			[{}],
			builder,
			null
		)
		assert_eq(
			GFVariantData.get_option_string(direct, "error_kind"),
			"builder_invalid"
		)
		var op: GFUndoSnapshotOperation = _history.begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive(
				{
					"undo": [{}],
					"redo": [],
				}
			),
			builder,
			true
		)
		assert_eq(
			op.step(frame),
			&"failed"
		)
		assert_false(_history.is_processing_operation)
		assert_eq(
			_history.get_undo_history(),
			[original]
		)
		assert_eq(
			op.step(frame),
			&"failed"
		)
	_history.clear()
	var typed: Dictionary[String, int] = { "snapshot": 2 }
	var typed_result: Dictionary = _history.deserialize_history(
		[typed],
		_typed_dictionary_builder,
		null
	)
	assert_true(GFVariantData.get_option_bool(typed_result, "ok"))
	_history.clear()
	_history.record(OptionalSerializer.new())
	assert_true(
		GFVariantData.get_option_bool(
			_history.serialize_history(null),
			"ok"
		)
	)
	for builder: Callable in [
		_optional_builder,
		_context_builder.bind(7),
		_empty_history_builder.unbind(1),
	]:
		var restored: Dictionary = _history.deserialize_history(
			[{}],
			builder,
			null
		)
		assert_true(GFVariantData.get_option_bool(restored, "ok"))
		assert_eq(
			GFVariantData.get_option_int(
				restored,
				"trimmed_count",
				-1
			),
			0
		)
		assert_false(_history.is_processing_operation)
	assert_engine_error_count(0)


func test_frame_allowance_survives_resets_and_total_time_wins_before_pausing() -> void:
	for mode: String in [
		"reset",
		"raise",
		"clear",
		"tighten",
		"clock",
		"both",
		"original_total",
	]:
		_history.clear()
		var original: GFUndoableCommand = GFUndoableCommand.new()
		_history.record(original)
		var clock: HistoryClock = HistoryClock.new()
		var timed_out: bool = mode in ["both", "original_total"]
		var total: GFExecutionBudget = GFExecutionBudget.new(
			{ "max_elapsed_msec": 5 if timed_out else 100 },
			clock
		)
		var frame: GFExecutionBudget = GFExecutionBudget.new(
			{
				"max_steps": 20 if mode in ["tighten", "clock"] else 8,
				"max_elapsed_msec": 5,
			},
			clock
		)
		assert_true(frame.consume_steps(2))
		var calls: Array[int] = [0]
		var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
			calls[0] += 1
			match mode:
				"reset":
					frame.reset()
				"raise":
					frame.max_steps = 100
				"clear":
					var _configured: GFExecutionBudget = frame.configure({ "max_steps": 0 })
				"tighten":
					frame.max_steps = 8
				"clock":
					clock.now = 40
					assert_true(frame.set_clock(HistoryClock.new()))
				"both", "original_total":
					clock.now = 40
					if mode == "original_total":
						total.reset()
						total.max_elapsed_msec = 500
			return GFUndoableCommand.new()
		var operation: GFUndoSnapshotOperation = _history.begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive([{}]),
			builder,
			false,
			total
		)
		assert_eq(
			operation.step(frame),
			&"failed" if timed_out else &"pending",
			mode
		)
		assert_eq(
			_history.is_processing_operation,
			not timed_out,
			mode
		)
		assert_eq(
			_history.get_undo_history(),
			[original],
			mode
		)
		if timed_out:
			assert_eq(
				total.get_violation_reason(),
				&"time_limit_exceeded",
				mode
			)
		assert_eq(
			operation.step(GFExecutionBudget.new({ "max_steps": 20 })),
			&"failed" if timed_out else &"succeeded",
			mode
		)
		assert_eq(
			calls[0],
			1,
			mode
		)
		assert_false(_history.is_processing_operation, mode)


class ResetFrameView extends GFCancellationView:
	var budget: GFExecutionBudget
	var polls: int = 0

	func is_cancel_requested() -> bool:
		polls += 1
		if polls == 2:
			budget.reset()
			budget.max_steps = 100
		return false


	func get_cancel_reason() -> StringName:
		return &""


	func get_cancel_requested_msec() -> int:
		return 0


func test_snapshot_frame_cannot_grow_during_a_cancellation_poll() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var view: ResetFrameView = ResetFrameView.new()
	view.budget = GFExecutionBudget.new({ "max_steps": 3, "cancel_token": view })
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive("new"))
	assert_eq(
		op.step(view.budget),
		&"pending"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	view.budget.cancel_token = null
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 1 })),
		&"succeeded"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"new"
	)


class ReentrantHistoryCommand extends GFUndoableCommand:
	var hook: Callable
	var executions: int = 0
	var reversals: int = 0

	func inject_dependencies(architecture: GFArchitecture) -> void:
		super.inject_dependencies(architecture)
		if hook.is_valid():
			hook.call()


	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		executions += 1
		return true


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		reversals += 1
		return true


func test_history_restore_exhausted_total_fails_on_the_last_useful_frame() -> void:
	for frame_cap: int in [
		1,
		2,
		3,
	]:
		var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		var original: GFUndoableCommand = GFUndoableCommand.new()
		history.record(original)
		var total: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 2 })
		var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
			return GFUndoableCommand.new()
		var operation: GFUndoSnapshotOperation = history.begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive(
				[
					{ "value": 200 },
				]
			),
			builder,
			false,
			total
		)
		if frame_cap == 1:
			assert_eq(
				operation.step(GFExecutionBudget.new({ "max_steps": 1 })),
				&"pending"
			)
			assert_true(history.is_processing_operation)
		var status: StringName = operation.step(GFExecutionBudget.new({ "max_steps": frame_cap }))
		assert_eq(status, &"failed")
		assert_eq(
			total.get_steps(),
			2
		)
		assert_eq(
			total.get_violation_reason(),
			&"step_limit_exceeded"
		)
		assert_false(history.is_processing_operation)
		assert_eq(
			history.get_undo_history(),
			[original]
		)
		history.dispose()


func test_restore_freezes_whole_budget_before_busy_notification() -> void:
	for mode: String in [
		"early",
		"cancel",
		"reset",
		"configure",
		"expire",
		"invalid",
		"release",
		"control",
	]:
		for stepped: bool in [false, true]:
			for full: bool in [false, true]:
				_assert_start_budget(
					mode,
					stepped,
					full
				)


func _assert_start_budget(
	mode: String,
	stepped: bool,
	full: bool
) -> void:
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	var old: GFUndoableCommand = GFUndoableCommand.new()
	history.record(old)
	var clock: HistoryClock = HistoryClock.new()
	var token: GFCancellationSource = GFCancellationSource.new()
	var total: GFExecutionBudget = GFExecutionBudget.new(
		{
			"max_steps": 100,
			"max_elapsed_msec": 10,
			"cancel_token": token.get_token(),
		},
		clock
	)
	if mode == "early":
		var _cancelled: bool = token.cancel()
	if mode in ["reset", "configure"]:
		assert_true(total.consume_steps(99))
	var payload: Dictionary = {
		"undo": [
			{ "value": 1 },
		],
		"redo": [],
	}
	var rows: Array = payload["undo"]
	var incoming: Variant = rows
	if full:
		incoming = payload
	var input: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(incoming)
	var on_state: Callable = func(state: Dictionary) -> void:
		if not GFVariantData.get_option_bool(state, "is_processing_operation"):
			return
		match mode:
			"early", "cancel":
				var _cancelled: bool = token.cancel()
				var _detached: GFExecutionBudget = total.bind_cancel_token(null)
			"reset":
				total.reset()
			"configure":
				var _configured: GFExecutionBudget = total.configure({ "max_steps": 200 })
			"expire":
				clock.now = 20
				total.reset()
			"release":
				var _released: Variant = input.reclaim()
			"invalid":
				history.init()
	var _connected: Error = history.history_changed.connect(on_state) as Error
	var calls: Array[int] = [0]
	var builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		calls[0] += 1
		return GFUndoableCommand.new()
	var result: Dictionary
	if stepped:
		var operation: GFUndoSnapshotOperation = history.begin_deserialize_history(
			input,
			builder,
			full,
			total
		)
		for iteration: int in 20:
			if operation.step(GFExecutionBudget.new({ "max_steps": 4 })) != &"pending":
				break
		result = operation.get_result()
	elif full:
		result = history.deserialize_full_history(
			payload,
			builder,
			total
		)
	else:
		result = history.deserialize_history(
			rows,
			builder,
			total
		)
	var succeeds: bool = (
		mode == "control"
		or (
			mode == "release"
			and not stepped
		)
	)
	assert_eq(
		GFVariantData.get_option_bool(result, "ok"),
		succeeds,
		mode
	)
	assert_eq(
		calls[0],
		1 if succeeds else 0,
		mode
	)
	assert_false(history.is_processing_operation)
	if not succeeds and mode != "invalid":
		assert_eq(
			history.get_undo_history(),
			[old]
		)
	history.history_changed.disconnect(on_state)
	history.dispose()


func test_record_rechecks_injection_even_when_a_nested_restore_finishes_immediately() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	assert_true(await architecture.register_utility_instance(_history))
	for immediate: bool in [false, true]:
		_history.clear()
		var existing: GFUndoableCommand = GFUndoableCommand.new()
		_history.record(existing)
		assert_true(_history.undo_last())
		var started: Array[GFUndoSnapshotOperation] = []
		var builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
			return GFUndoableCommand.new()
		var outer: ReentrantHistoryCommand = ReentrantHistoryCommand.new()
		outer.hook = func() -> void:
			var operation: GFUndoSnapshotOperation = _history.begin_deserialize_history(
				GFUndoSnapshotSource.take_exclusive([{}, {}]),
				builder
			)
			started.append(operation)
			if immediate:
				assert_eq(
					operation.step(GFExecutionBudget.new({ "max_steps": 100 })),
					&"succeeded"
				)
		_history.record(outer)
		outer.hook = Callable()
		if not immediate:
			assert_true(_history.is_processing_operation)
			assert_eq(_history.undo_count, 0)
			assert_eq(
				_history.get_redo_history(),
				[existing]
			)
		assert_eq(
			started[0].step(GFExecutionBudget.new({ "max_steps": 100 })),
			&"succeeded"
		)
		assert_eq(_history.undo_count, 2)
		assert_eq(_history.redo_count, 0)
	architecture.dispose()


func test_both_directions_require_a_ready_plan_before_business_callbacks() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	assert_true(await architecture.register_utility_instance(_history))
	for undoing: bool in [true, false]:
		for at_injection: bool in [false, true]:
			_history.clear()
			var cmd: ReentrantHistoryCommand = ReentrantHistoryCommand.new()
			_history.record(cmd)
			if not undoing:
				assert_true(_history.undo_last())
				cmd.reversals = 0
			var invalidate: Callable = func() -> void:
				var _failed: Dictionary = cmd.try_set_snapshot_blocking(self)
			if at_injection:
				cmd.hook = invalidate
			else:
				invalidate.call()
			var old_undo: Array[GFUndoableCommand] = _history.get_undo_history()
			var old_redo: Array[GFUndoableCommand] = _history.get_redo_history()
			assert_false(_history.undo_last() if undoing else _history.redo())
			assert_false(await _history.undo_last_async() if undoing else await _history.redo_async())
			assert_eq(
				cmd.executions + cmd.reversals,
				0
			)
			assert_false(_history.can_undo() if undoing else _history.can_redo())
			_assert_history_identity(
				old_undo,
				old_redo,
				"未就绪"
			)
			cmd.hook = Callable()
			var notices: Array[Dictionary] = []
			var observe: Callable = func(state: Dictionary) -> void:
				notices.append(state)
			var _connected: Error = _history.history_changed.connect(observe) as Error
			if at_injection:
				cmd.mark_custom_undo_ready()
			else:
				assert_true(
					GFVariantData.get_option_bool(
						cmd.try_set_snapshot_blocking(null),
						"ok"
					)
				)
			assert_eq(
				notices[-1],
				_history.get_history_state()
			)
			_history.history_changed.disconnect(observe)
			assert_true(_history.undo_last() if undoing else _history.redo())
			assert_eq(
				cmd.executions + cmd.reversals,
				1
			)
	architecture.dispose()


class RetainedPayloadCommand extends GFUndoableCommand:
	var ticket: Completion
	var value: int = 0
	var deferred: bool = false
	var replay: bool = false
	var during: Callable
	var seen: Array = []

	func execute(context: GFUndoableCommand.HistoryContext = null) -> Variant:
		if deferred:
			call_deferred(
				&"_finish",
				false,
				context
			)
			ticket = Completion.new()
			return ticket.completed
		return _apply(false, context)


	func undo(context: GFUndoableCommand.HistoryContext) -> Variant:
		if deferred:
			call_deferred(
				&"_finish",
				true,
				context
			)
			ticket = Completion.new()
			return ticket.completed
		return _apply(true, context)


	func _finish(undoing: bool, context: GFUndoableCommand.HistoryContext) -> void:
		var _sent: bool = ticket.finish(_apply(undoing, context))


	func _apply(undoing: bool, context: GFUndoableCommand.HistoryContext) -> bool:
		if undoing or replay:
			if during.is_valid():
				during.call()
			var saved: Variant = context.get_snapshot()
			seen.append(saved)
			if not saved is int:
				return false
			value = saved if undoing else saved + 1
			return true
		var captured: Dictionary = try_set_snapshot_blocking(value)
		if not captured["ok"]:
			return false
		value += 1
		return true


class CapturingInjection extends RetainedPayloadCommand:
	func inject(_architecture: GFArchitecture) -> void:
		if replay:
			var _independent: Dictionary = try_set_snapshot_blocking(999)


func test_redo_excludes_independent_injection_captures_from_the_execution() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	assert_true(await architecture.register_utility_instance(_history))
	assert_true(await architecture.init())
	for deferred: bool in [false, true]:
		_history.clear()
		var cmd: CapturingInjection = CapturingInjection.new()
		cmd.value = 10
		var _first: Variant = await _history.execute_command(cmd)
		assert_true(_history.undo_last())
		cmd.replay = true
		cmd.deferred = deferred
		assert_true(await _history.redo_async() if deferred else _history.redo())
		assert_true(
			is_same(
				cmd.get_snapshot(),
				999
			)
		)
		assert_true(await _history.undo_last_async() if deferred else _history.undo_last())
		assert_eq(
			cmd.seen,
			[
				10,
				10,
				10,
			]
		)
		assert_eq(cmd.value, 10)
	architecture.dispose()


class CustomPayloadCommand extends RetainedPayloadCommand:
	func serialize(context: GFUndoableCommand.HistoryContext) -> Dictionary:
		return { "snapshot": context.get_snapshot(), "kind": "increment" }


func test_history_entry_payload_outlives_overwrites_across_both_stacks_and_signals() -> void:
	for deferred: bool in [false, true]:
		for custom: bool in [false, true]:
			_history.clear()
			var cmd: RetainedPayloadCommand = CustomPayloadCommand.new() if custom else RetainedPayloadCommand.new()
			cmd.deferred = deferred
			cmd.value = 1
			var first: RetainedPayloadCommand = CustomPayloadCommand.new() if custom else RetainedPayloadCommand.new()
			first.deferred = deferred
			var _initial: Variant = await _history.execute_command(first)
			var _result: Variant = await _history.execute_command(cmd)
			assert_eq(cmd.value, 2)
			var _overwrite: Dictionary = cmd.try_set_snapshot_blocking(77)
			var _failed: Dictionary = cmd.try_set_snapshot_blocking(self)
			_assert_stored_payloads(
				[0, 1],
				[],
				custom
			)
			cmd.during = func() -> void:
				var report: Dictionary = _history.serialize_full_history(null)
				assert_true(GFVariantData.get_option_bool(report, "ok"))
			assert_true(await _history.undo_last_async() if deferred else _history.undo_last())
			assert_eq(cmd.value, 1)
			assert_false(_history.can_redo())
			_assert_stored_payloads(
				[0],
				[1],
				custom
			)
			assert_true(await _history.undo_last_async() if deferred else _history.undo_last())
			assert_eq(first.value, 0)
			_assert_stored_payloads(
				[],
				[1, 0],
				custom
			)
			var _prepared: Dictionary = cmd.try_set_snapshot_blocking(88)
			first.replay = true
			cmd.replay = true
			for step: int in 2:
				assert_true(await _history.redo_async() if deferred else _history.redo())
				assert_eq(
					first.value if step == 0 else cmd.value,
					step + 1
				)
			cmd.during = Callable()
			assert_eq(
				cmd.seen,
				[1, 1]
			)
			assert_eq(
				first.seen,
				[0, 0]
			)
			_assert_stored_payloads(
				[0, 1],
				[],
				custom
			)
			assert_true(await _history.undo_last_async())
			assert_eq(cmd.value, 1)
			cmd.replay = false
			cmd.value = 40
			assert_true(await _history.redo_async())
			_assert_stored_payloads(
				[0, 40],
				[],
				custom
			)


func _assert_stored_payloads(
	undo: Array,
	redo: Array,
	custom: bool
) -> void:
	var report: Dictionary = _history.serialize_full_history(null)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	for key: String in ["undo", "redo"]:
		var rows: Array = report["data"][key]
		var expected: Array = undo if key == "undo" else redo
		assert_eq(
			rows.size(),
			expected.size()
		)
		for index: int in rows.size():
			var row: Dictionary = rows[index]
			var matches: bool = row["snapshot"] == expected[index]
			assert_true(matches)
			assert_eq(
				row.has("kind"),
				custom
			)


func test_history_entry_payload_blocks_reuse_before_injection_even_after_new_capture() -> void:
	var cmd: ReentrantHistoryCommand = ReentrantHistoryCommand.new()
	var _first: Dictionary = cmd.try_set_snapshot_blocking(1)
	var _applied: Variant = await _history.execute_command(cmd)
	assert_eq(cmd.executions, 1)
	for mode: String in [
		"same",
		"failed",
		"pending",
		"custom",
	]:
		var capture_operation: GFUndoSnapshotOperation = null
		if mode == "failed":
			var _failed: Dictionary = cmd.try_set_snapshot_blocking(self)
		elif mode == "pending":
			capture_operation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(2))
		elif mode == "custom":
			cmd.mark_custom_undo_ready()
		var rejected: Variant = await _history.execute_command(cmd)
		assert_true(
			rejected == null,
			mode
		)
		_assert_instance_rejected()
		assert_eq(
			cmd.executions,
			1,
			mode
		)
		assert_eq(_history.undo_count, 1)
		assert_true(_history.can_undo())
		if capture_operation != null:
			assert_true(capture_operation.cancel())
	assert_true(_history.undo_last())
	assert_eq(cmd.reversals, 1)
	var _new: Dictionary = cmd.try_set_snapshot_blocking(2)
	var rejected_again: Variant = await _history.execute_command(cmd)
	assert_true(rejected_again == null)
	_assert_instance_rejected()
	assert_eq(cmd.executions, 1)
	_assert_stored_payloads(
		[],
		[1],
		false
	)
	assert_true(_history.redo())
	assert_eq(cmd.executions, 2)
	_assert_stored_payloads(
		[1],
		[],
		false
	)


func test_history_entry_payload_releases_discarded_and_trimmed_entries_even_with_checkpoint() -> void:
	var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	other.init()
	var kept: GFUndoableCommand = GFUndoableCommand.new()
	var removed: GFUndoableCommand = GFUndoableCommand.new()
	_history.record(kept)
	_history.record(removed)
	var checkpoint: Dictionary = _history.create_history_checkpoint()
	assert_true(_history.undo_last())
	_history.record(GFUndoableCommand.new())
	assert_eq(_history.redo_count, 0)
	other.record(removed)
	assert_eq(other.undo_count, 1)
	var restore: Callable = checkpoint["restore"]
	assert_true(
		is_same(
			restore.call(),
			false
		)
	)
	_history.max_history_size = 1
	other.record(kept)
	assert_eq(other.undo_count, 2)
	other.clear()
	_history.record(removed)
	assert_eq(
		_history.get_undo_history(),
		[removed]
	)
	other.dispose()


func test_history_entry_payload_rejects_manual_reuse_without_changing_either_stack() -> void:
	for initial: bool in [true, false]:
		_history.clear()
		var cmd: GFUndoableCommand = GFUndoableCommand.new()
		if initial:
			var _first: Dictionary = cmd.try_set_snapshot_blocking(10)
		_history.record(cmd)
		_history.record(GFUndoableCommand.new())
		assert_true(_history.undo_last())
		var undo: Array[GFUndoableCommand] = _history.get_undo_history()
		var redo_entries: Array[GFUndoableCommand] = _history.get_redo_history()
		if initial:
			cmd.mark_custom_undo_ready()
		else:
			var _second: Dictionary = cmd.try_set_snapshot_blocking(20)
		_history.record(cmd)
		_assert_instance_rejected()
		_assert_history_identity(
			undo,
			redo_entries,
			"record"
		)
		if initial:
			var _independent: Dictionary = cmd.try_set_snapshot_blocking(10)
			_history.record(cmd)
			_assert_instance_rejected()
			_assert_history_identity(
				undo,
				redo_entries,
				"fresh"
			)


func test_history_entry_payload_rejects_mixed_ownership_in_same_import_atomically() -> void:
	_history.record(GFUndoableCommand.new())
	_history.record(GFUndoableCommand.new())
	assert_true(_history.undo_last())
	var prior: Array[GFUndoableCommand] = _history.get_undo_history()
	var redo_entries: Array[GFUndoableCommand] = _history.get_redo_history()
	for first: bool in [true, false]:
		for full: bool in [true, false]:
			var cmd: GFUndoableCommand = GFUndoableCommand.new()
			var builder: Callable = func(row: Dictionary) -> GFUndoableCommand:
				if row["capture"]:
					var _captured: Dictionary = cmd.try_set_snapshot_blocking(null)
				else:
					cmd.mark_custom_undo_ready()
				return cmd
			var a: Dictionary = { "capture": first }
			var b: Dictionary = { "capture": not first }
			var rejected: Dictionary
			if full:
				rejected = _history.deserialize_full_history(
					{
						"undo": [a],
						"redo": [b],
					},
					builder,
					null
				)
			else:
				rejected = _history.deserialize_history(
					[a, b],
					builder,
					null
				)
			_assert_instance_rejected()
			assert_false(GFVariantData.get_option_bool(rejected, "ok"))
			assert_eq(
				GFVariantData.get_option_string(rejected, "error_kind"),
				"instance_in_history"
			)
			assert_eq(
				GFVariantData.get_option_string(rejected, "stack"),
				"redo" if full else "undo"
			)
			_assert_history_identity(
				prior,
				redo_entries,
				"import"
			)


func test_history_entry_payload_disallows_shared_builders_and_drops_rejected_reservations() -> void:
	var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	other.init()
	var cmd: CustomPayloadCommand = CustomPayloadCommand.new()
	var builder: Callable = func(row: Dictionary) -> GFUndoableCommand:
		var _saved: Dictionary = cmd.try_set_snapshot_blocking(row["snapshot"])
		return cmd
	var row_a: Dictionary = { "snapshot": 10 }
	var row_b: Dictionary = { "snapshot": 20 }
	var baseline: GFUndoableCommand = GFUndoableCommand.new()
	_history.record(baseline)
	for stacks: Dictionary in [
		{
			"undo": [row_a, row_b],
			"redo": [],
		},
		{
			"undo": [row_a],
			"redo": [row_b],
		},
		{
			"undo": [],
			"redo": [row_a, row_b],
		},
	]:
		var rejected: Dictionary = _history.deserialize_full_history(
			stacks,
			builder,
			null
		)
		_assert_instance_rejected()
		assert_eq(
			GFVariantData.get_option_string(rejected, "error_kind"),
			"instance_in_history"
		)
		assert_eq(
			_history.get_undo_history(),
			[baseline]
		)
		assert_eq(_history.redo_count, 0)
		other.record(cmd)
		assert_eq(other.undo_count, 1)
		var conflict: Dictionary = _history.deserialize_history(
			[row_a],
			builder,
			null
		)
		_assert_instance_rejected()
		assert_false(GFVariantData.get_option_bool(conflict, "ok"))
		assert_eq(
			_history.get_undo_history(),
			[baseline]
		)
		other.clear()
	other.dispose()


class ReadingCommand extends GFUndoableCommand:
	var ticket: Completion
	var later: bool = false
	var visit: Callable
	var seen: Array = []

	func undo(context: GFUndoableCommand.HistoryContext) -> Variant:
		seen.append(context.get_snapshot())
		if visit.is_valid():
			visit.call()
		if later:
			ticket = Completion.new()
			return ticket.completed
		return true


	func is_undo_successful(_result: Variant, context: GFUndoableCommand.HistoryContext) -> bool:
		seen.append(context.get_snapshot())
		return true


class MutatingReader extends GFUndoableCommand:
	var observed: Array = []

	func serialize(context: GFUndoableCommand.HistoryContext) -> Dictionary:
		var copy: Array = context.get_snapshot()
		copy[0][0] = 99
		return { "snapshot": context.get_snapshot() }


	func undo(context: GFUndoableCommand.HistoryContext) -> Variant:
		var copy: Array = context.get_snapshot()
		copy[0][0] = 88
		observed.append(context.get_snapshot())
		return true


func test_history_entry_payload_never_exposes_the_stored_graph_and_reserves_before_injection() -> void:
	var reader: MutatingReader = MutatingReader.new()
	var _first: Dictionary = reader.try_set_snapshot_blocking(
		[
			[10],
		]
	)
	_history.record(reader)
	var _second: Dictionary = reader.try_set_snapshot_blocking(
		[
			[20],
		]
	)
	_assert_stored_payloads(
		[
			[
				[10],
			],
		],
		[],
		false
	)
	assert_true(_history.undo_last())
	assert_eq(
		reader.observed,
		[
			[
				[10],
			],
		]
	)
	assert_eq(
		GFVariantData.as_array(reader.get_snapshot()),
		[
			[20],
		]
	)
	_assert_stored_payloads(
		[],
		[
			[
				[10],
			],
		],
		false
	)
	_history.clear()
	var architecture: GFArchitecture = GFArchitecture.new()
	assert_true(await architecture.register_utility_instance(_history))
	assert_true(await architecture.init())
	var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	other.init()
	var cmd: ReentrantHistoryCommand = ReentrantHistoryCommand.new()
	cmd.hook = func() -> void:
		other.record(cmd)
	var _result: Variant = await _history.execute_command(cmd)
	_assert_instance_rejected()
	assert_eq(other.undo_count, 0)
	assert_eq(_history.undo_count, 1)
	assert_eq(cmd.executions, 1)
	cmd.hook = Callable()
	other.dispose()
	architecture.dispose()


func test_history_entry_payload_isolated_for_nested_and_out_of_order_completions() -> void:
	for later: bool in [false, true]:
		_history.clear()
		var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		other.init()
		var left: ReadingCommand = ReadingCommand.new()
		var right: ReadingCommand = ReadingCommand.new()
		left.later = later
		right.later = later
		var _old: Dictionary = left.try_set_snapshot_blocking(10)
		_history.record(left)
		var _next: Dictionary = left.try_set_snapshot_blocking(20)
		assert_true(
			is_same(
				left.get_snapshot(),
				20
			)
		)
		_assert_stored_payloads(
			[10],
			[],
			false
		)
		other.record(left)
		_assert_instance_rejected()
		assert_eq(other.undo_count, 0)
		var _second: Dictionary = right.try_set_snapshot_blocking(20)
		other.record(right)
		if later:
			GF_ASYNC_CALL_SCRIPT.run_detached(_history.undo_last_async, [])
			GF_ASYNC_CALL_SCRIPT.run_detached(other.undo_last_async, [])
			assert_true(
				is_same(
					left.get_snapshot(),
					20
				)
			)
			_assert_stored_payloads(
				[10],
				[],
				false
			)
			assert_eq(
				left.seen,
				[10]
			)
			assert_eq(
				right.seen,
				[20]
			)
			assert_true(left.ticket.finish(true))
			await get_tree().process_frame
			await get_tree().process_frame
			assert_eq(_history.redo_count, 1)
			assert_true(other.is_processing_operation)
			assert_true(right.ticket.finish(true))
			await get_tree().process_frame
			await get_tree().process_frame
		else:
			left.visit = func() -> void:
				assert_true(other.undo_last())
			assert_true(_history.undo_last())
			left.visit = Callable()
		assert_eq(
			left.seen,
			[10, 10]
		)
		assert_eq(
			right.seen,
			[20, 20]
		)
		assert_eq(_history.redo_count, 1)
		assert_eq(other.redo_count, 1)
		other.dispose()


class CaptureAfterSignal extends GFUndoableCommand:
	var ticket: Completion
	var seen: Array = []
	var fail_capture: bool = false
	var delayed: bool = true
	var accept: bool = true
	var original: GFUndoableCommand.HistoryContext

	func execute(context: GFUndoableCommand.HistoryContext = null) -> Variant:
		original = context
		var _captured: Dictionary = try_set_snapshot_blocking(10 if context == null else 42)
		if fail_capture:
			var _failed: Dictionary = try_set_snapshot_blocking(self)
		if not delayed:
			return { "ok": true }
		_finish.call_deferred()
		ticket = Completion.new()
		return ticket.completed


	func _finish() -> void:
		var result: Dictionary = { "ok": true }
		var _sent: bool = ticket.finish(result)
		result["ok"] = false
		var _next: Dictionary = try_set_snapshot_blocking(999)


	func should_record(result: Variant, context: GFUndoableCommand.HistoryContext) -> bool:
		seen.append(context.get_snapshot())
		return GFVariantData.get_option_bool(
			GFVariantData.as_dictionary(result),
			"ok"
		)


	func is_redo_successful(result: Variant, context: GFUndoableCommand.HistoryContext) -> bool:
		var accepted: bool = should_record(result, context) and accept
		var input_matches: bool = is_same(context, original) and is_same(
			context.get_snapshot(),
			10
		)
		return accepted and input_matches


	func undo(context: GFUndoableCommand.HistoryContext) -> Variant:
		seen.append(context.get_snapshot())
		return true


class ObservedCompletion extends GFUndoableCommand:
	var ticket: Completion = Completion.new()
	var observed: Array = []

	func execute(_context: HistoryContext = null) -> Variant:
		return ticket.completed


	func should_record(result: Variant, context: HistoryContext) -> bool:
		observed.append(context.get_snapshot())
		return GFVariantData.get_option_bool(
			GFVariantData.as_dictionary(result),
			"ok"
		)


	func undo(context: HistoryContext) -> Variant:
		observed.append(context.get_snapshot())
		return true


	func rewrite(result: Dictionary) -> void:
		result.clear()
		var _saved: Dictionary = try_set_snapshot_blocking(999)


func test_async_command_commits_before_early_and_late_public_listeners() -> void:
	for early: bool in [true, false]:
		_history.clear()
		var cmd: ObservedCompletion = ObservedCompletion.new()
		if early:
			var _early: Error = cmd.ticket.completed.connect(cmd.rewrite) as Error
		GF_ASYNC_CALL_SCRIPT.run_detached(
			_history.execute_command,
			[cmd]
		)
		if not early:
			var _late: Error = cmd.ticket.completed.connect(cmd.rewrite) as Error
		assert_true(
			GFVariantData.get_option_bool(
				cmd.try_set_snapshot_blocking(10),
				"ok"
			)
		)
		var result: Dictionary = { "ok": true }
		assert_true(cmd.ticket.finish(result))
		assert_true(result.is_empty())
		assert_false(cmd.ticket.finish(false))
		await get_tree().process_frame
		await get_tree().process_frame
		_assert_stored_payloads(
			[10],
			[],
			false
		)
		assert_true(_history.undo_last())
		assert_eq(
			cmd.observed,
			[10, 10]
		)
		assert_true(
			is_same(
				cmd.get_snapshot(),
				999
			)
		)


func test_history_entry_payload_is_fixed_inside_the_completion_signal() -> void:
	var cmd: CaptureAfterSignal = CaptureAfterSignal.new()
	var _done: Variant = await _history.execute_command(cmd)
	assert_true(
		is_same(
			cmd.get_snapshot(),
			999
		)
	)
	assert_true(_history.undo_last())
	cmd.fail_capture = true
	assert_false(await _history.redo_async())
	assert_eq(_history.redo_count, 1)
	cmd.fail_capture = false
	assert_true(await _history.redo_async())
	assert_true(_history.undo_last())
	assert_eq(
		cmd.seen,
		[
			10,
			10,
			10,
			10,
			42,
		]
	)
	assert_true(
		is_same(
			cmd.get_snapshot(),
			999
		)
	)
	var rejected: CaptureAfterSignal = CaptureAfterSignal.new()
	rejected.fail_capture = true
	var _rejected: Variant = await _history.execute_command(rejected)
	assert_eq(_history.undo_count, 0)
	assert_eq(_history.redo_count, 1)


func test_redo_shares_input_with_hook_and_only_commits_accepted_candidate() -> void:
	for delayed: bool in [false, true]:
		_history.clear()
		var cmd: CaptureAfterSignal = CaptureAfterSignal.new()
		cmd.delayed = delayed
		var _done: Variant = await _history.execute_command(cmd)
		assert_true(_history.undo_last())
		cmd.accept = false
		assert_false(await _history.redo_async() if delayed else _history.redo())
		_assert_stored_payloads(
			[],
			[10],
			false
		)
		cmd.accept = true
		assert_true(await _history.redo_async() if delayed else _history.redo())
		_assert_stored_payloads(
			[42],
			[],
			false
		)
		assert_true(
			is_same(
				cmd.get_snapshot(),
				999 if delayed else 42
			)
		)


class DeltaOnReplay extends GFUndoableCommand:
	var ticket: Completion
	var value: int = 10
	var saved: int = -1
	var writes: int = 0
	var use_hook: bool = false
	var original: GFUndoableCommand.HistoryContext
	var accept: bool = true

	func execute(context: GFUndoableCommand.HistoryContext = null) -> Variant:
		original = context
		saved = value
		writes += 1
		value += 1
		if writes > 1:
			if use_hook:
				ticket = Completion.new()
				ticket.finish.call_deferred(true)
				return ticket.completed
			mark_custom_undo_ready()
		return true


	func is_redo_successful(result: Variant, context: GFUndoableCommand.HistoryContext) -> bool:
		if use_hook:
			mark_custom_undo_ready()
		var accepted: bool = accept and is_same(result, true)
		var input_matches: bool = is_same(context, original) and is_same(
			context.get_snapshot(),
			10
		)
		return accepted and input_matches


	func undo(context: GFUndoableCommand.HistoryContext) -> Variant:
		var snapshot: Variant = context.get_snapshot()
		value = saved if snapshot == null else snapshot
		return true


func test_history_entry_payload_redo_commits_the_plan_and_clears_retired_snapshot_together() -> void:
	for hook: bool in [false, true]:
		_history.clear()
		var cmd: DeltaOnReplay = DeltaOnReplay.new()
		var _captured: Dictionary = cmd.try_set_snapshot_blocking(10)
		cmd.use_hook = hook
		var _accepted: Variant = await _history.execute_command(cmd)
		assert_true(_history.undo_last())
		assert_eq(cmd.value, 10)
		cmd.value = 42
		cmd.accept = false
		assert_false(await _history.redo_async() if hook else _history.redo())
		_assert_stored_payloads(
			[],
			[10],
			false
		)
		cmd.value = 42
		cmd.accept = true
		assert_true(await _history.redo_async() if hook else _history.redo())
		assert_eq(cmd.value, 43)
		_assert_stored_payloads(
			[null],
			[],
			false
		)
		var _prepared: Dictionary = cmd.try_set_snapshot_blocking(99)
		var rejected: Variant = await _history.execute_command(cmd)
		_assert_instance_rejected()
		assert_true(rejected == null)
		assert_eq(cmd.writes, 3)
		assert_true(_history.undo_last())
		assert_eq(cmd.value, 42)


func test_history_entry_payload_rejects_new_writes_before_injection_even_if_only_redo_retains_it() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	assert_true(await architecture.register_utility_instance(_history))
	assert_true(await architecture.init())
	var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	other.init()
	var cmd: ReentrantHistoryCommand = ReentrantHistoryCommand.new()
	var _first: Variant = await _history.execute_command(cmd)
	assert_eq(cmd.executions, 1)
	for undoing: bool in [true, false]:
		if not undoing:
			assert_true(await _history.undo_last_async())
			assert_eq(_history.undo_count, 0)
			assert_eq(_history.redo_count, 1)
		var injected: Array = []
		cmd.hook = func() -> void:
			injected.append(true)
		for receiver: GFCommandHistoryUtility in [_history, other]:
			var rejected: Variant = await receiver.execute_command(cmd)
			assert_true(rejected == null)
			_assert_instance_rejected()
		assert_true(architecture.send_command(cmd) == null)
		_assert_instance_rejected()
		assert_eq(cmd.executions, 1)
		assert_true(injected.is_empty())
		cmd.hook = Callable()
	assert_true(_history.redo())
	assert_eq(cmd.executions, 2)
	_history.clear()
	var _released: Variant = await _history.execute_command(cmd)
	assert_eq(cmd.executions, 3)
	assert_eq(_history.undo_count, 1)
	other.dispose()
	architecture.dispose()


func test_history_and_sequence_allow_only_one_waiter_in_both_orders() -> void:
	for history_first: bool in [true, false]:
		_history.clear()
		var cmd: ManualAsyncCommand = ManualAsyncCommand.new()
		var sequence: GFCommandSequence = GFCommandSequence.new([cmd]).with_failure_policy(true, true)
		if not history_first:
			GF_ASYNC_CALL_SCRIPT.run_detached(sequence.run, [])
		GF_ASYNC_CALL_SCRIPT.run_detached(
			_history.execute_command,
			[cmd]
		)
		if history_first:
			GF_ASYNC_CALL_SCRIPT.run_detached(sequence.run, [])
		_assert_instance_rejected()
		assert_eq(cmd.execute_count, 1)
		assert_eq(_history.is_processing_operation, history_first)
		cmd.complete()
		for _frame: int in 3:
			await get_tree().process_frame
		assert_false(sequence.is_running)
		assert_eq(
			_history.undo_count,
			1 if history_first else 0
		)
		assert_eq(
			GFVariantData.get_option_int(sequence.last_run_report, "succeeded"),
			0 if history_first else 1
		)
		if not history_first:
			_history.record(cmd)
			assert_eq(_history.undo_count, 1)


func test_sequence_can_reuse_its_step_but_cannot_overwrite_a_history_entry() -> void:
	var cmd: ReentrantHistoryCommand = ReentrantHistoryCommand.new()
	var sequence: GFCommandSequence = GFCommandSequence.new([cmd, cmd])
	await sequence.run()
	assert_eq(cmd.executions, 2)
	var _first: Variant = await _history.execute_command(cmd)
	assert_eq(cmd.executions, 3)
	for undoing: bool in [true, false]:
		if not undoing:
			assert_true(_history.undo_last())
		await sequence.run([cmd])
		_assert_instance_rejected()
		assert_eq(cmd.executions, 3)
		assert_eq(
			GFVariantData.get_option_int(sequence.last_run_report, "succeeded"),
			0
		)
	_history.clear()
	await sequence.run()
	assert_eq(cmd.executions, 5)


func _assert_instance_rejected() -> void:
	assert_push_error("[GFUndoableCommand][undoable_command.instance_in_history] This command instance is already reserved by a history operation, entry or command sequence. Use a new instance.")


func test_extra_capture_failure_retains_only_the_applied_executions_snapshot_for_undo() -> void:
	var cmd: ReentrantHistoryCommand = ReentrantHistoryCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking(null)
	_history.record(cmd)
	var _failed: Dictionary = cmd.try_set_snapshot_blocking(self)
	assert_true(_history.can_undo())
	assert_true(_history.undo_last())
	assert_eq(cmd.reversals, 1)
	assert_false(_history.can_redo())
	assert_false(_history.redo())
	assert_eq(cmd.executions, 0)
	var _next: Dictionary = cmd.try_set_snapshot_blocking("next")
	assert_true(_history.redo())
	var _unrelated: Dictionary = cmd.try_set_snapshot_blocking("later")
	var _rejected: Dictionary = cmd.try_set_snapshot_blocking(self)
	assert_true(_history.undo_last())
	assert_eq(cmd.reversals, 2)
	assert_false(_history.can_redo())
	var exported: Dictionary = _history.serialize_full_history(null)
	assert_true(exported["data"]["redo"][0]["snapshot"] == null)


func test_history_restore_requires_current_undo_data_on_both_stacks() -> void:
	_history.record(GFUndoableCommand.new())
	_history.record(GFUndoableCommand.new())
	assert_true(_history.undo_last())
	var old_undo: Array[GFUndoableCommand] = _history.get_undo_history()
	var old_redo: Array[GFUndoableCommand] = _history.get_redo_history()
	var cmd: DeltaCommand = DeltaCommand.new()
	var _report: Dictionary = cmd.try_set_snapshot(
		[1],
		GFExecutionBudget.new({ "max_steps": 1 })
	)
	var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
		return cmd
	var rejected: Dictionary = _history.deserialize_history(
		[{}],
		builder,
		null
	)
	assert_false(GFVariantData.get_option_bool(rejected, "ok"))
	_assert_history_identity(
		old_undo,
		old_redo,
		"捕获失败"
	)
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.history_undo_not_ready] Cannot restore history before undo data is ready.")

	var operation: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive([1]))
	var data: Dictionary = {
		"undo": [{}],
		"redo": [
			{ "last": true },
		],
	}
	var full_builder: Callable = func(row: Dictionary) -> GFUndoableCommand:
		return cmd if row.has("last") else GFUndoableCommand.new()
	for cancel: bool in [false, true]:
		if cancel:
			assert_true(operation.cancel())
		var rejected_full: Dictionary = _history.deserialize_full_history(
			data,
			full_builder,
			null
		)
		assert_false(GFVariantData.get_option_bool(rejected_full, "ok"))
		_assert_history_identity(
			old_undo,
			old_redo,
			"重做条目未就绪"
		)
		assert_push_error("[GFCommandHistoryUtility][command_history_utility.history_undo_not_ready] Cannot restore history before undo data is ready.")

	cmd.value = 1
	cmd.mark_custom_undo_ready()
	var accepted: Dictionary = _history.deserialize_history(
		[{}],
		builder,
		null
	)
	assert_true(GFVariantData.get_option_bool(accepted, "ok"))
	assert_true(
		is_same(
			_history.get_undo_history()[0],
			cmd
		)
	)
	assert_false(_history.can_redo())
	assert_true(_history.undo_last())
	assert_eq(cmd.value, 0)


func test_history_restore_checks_readiness_after_dependency_injection() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	_history.inject_dependencies(architecture)
	var cmd: InjectedDeltaCommand = InjectedDeltaCommand.new()
	var _failed: Dictionary = cmd.try_set_snapshot_blocking(self)
	var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
		return cmd
	var accepted: Dictionary = _history.deserialize_full_history(
		{
			"undo": [{}],
			"redo": [],
		},
		builder,
		null
	)
	assert_true(GFVariantData.get_option_bool(accepted, "ok"))
	assert_true(_history.can_undo())
	assert_true(_history.undo_last())
	assert_eq(cmd.value, 0)
	architecture.dispose()


func test_restore_reports_the_actual_invalid_entry_in_both_stacks() -> void:
	_history.record(GFUndoableCommand.new())
	var old_undo: Array[GFUndoableCommand] = _history.get_undo_history()
	var old_redo: Array[GFUndoableCommand] = _history.get_redo_history()
	for full: bool in [true, false]:
		for stepped: bool in [true, false]:
			for affected: int in 3:
				var rejected: Dictionary = _restore_with_invalidated_entry(
					full,
					stepped,
					affected
				)
				assert_false(GFVariantData.get_option_bool(rejected, "ok"))
				assert_eq(
					GFVariantData.get_option_string(rejected, "error_kind"),
					"undo_not_ready"
				)
				var redo_entry: bool = full and affected == 2
				assert_eq(
					GFVariantData.get_option_string(rejected, "stack"),
					"redo" if redo_entry else "undo"
				)
				assert_eq(
					GFVariantData.get_option_int(
						rejected,
						"index",
						-1
					),
					0 if redo_entry else affected
				)
				_assert_history_identity(
					old_undo,
					old_redo,
					"构建最后一项时使候选命令失效"
				)
				assert_push_error("[GFCommandHistoryUtility][command_history_utility.history_undo_not_ready] Cannot restore history before undo data is ready.")


func _restore_with_invalidated_entry(
	full: bool,
	stepped: bool,
	affected: int
) -> Dictionary:
	var commands: Array[GFUndoableCommand] = []
	var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
		var next: GFUndoableCommand = GFUndoableCommand.new()
		commands.append(next)
		if commands.size() == 3:
			var _failed: Dictionary = commands[affected].try_set_snapshot_blocking(self)
		return next
	var stacks: Dictionary = {
		"undo": [{}, {}],
		"redo": [{}],
	}
	var entries: Array = [
		{},
		{},
		{},
	]
	if not stepped:
		if full:
			return _history.deserialize_full_history(
				stacks,
				builder,
				null
			)
		return _history.deserialize_history(
			entries,
			builder,
			null
		)
	var payload: Variant = entries
	if full:
		payload = stacks
	var source: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(payload)
	var operation: GFUndoSnapshotOperation = _history.begin_deserialize_history(
		source,
		builder,
		full
	)
	for _frame: int in 128:
		if operation.step(GFExecutionBudget.new({ "max_steps": 3 })) != &"pending":
			break
	return operation.get_result()


func test_restore_rejects_revisions_of_already_delivered_undo_plans() -> void:
	_history.record(ReentrantHistoryCommand.new())
	_history.record(ReentrantHistoryCommand.new())
	assert_true(_history.undo_last())
	var old_undo: Array[GFUndoableCommand] = _history.get_undo_history()
	var old_redo: Array[GFUndoableCommand] = _history.get_redo_history()
	for stepped: bool in [false, true]:
		for plan: String in [
			"unset",
			"custom",
			"snapshot",
			"to_custom",
			"null",
			"aba",
		]:
			var first: GFUndoableCommand = GFUndoableCommand.new()
			var builder: Callable = func(row: Dictionary) -> GFUndoableCommand:
				if not row.has("last"):
					if plan == "custom":
						first.mark_custom_undo_ready()
					elif plan != "unset":
						var value: Variant = 10
						if plan == "null":
							value = null
						var _prepared: Dictionary = first.try_set_snapshot_blocking(value)
					return first
				if plan == "to_custom":
					first.mark_custom_undo_ready()
				else:
					var _changed: Dictionary = first.try_set_snapshot_blocking(999)
					if plan == "aba":
						var _again: Dictionary = first.try_set_snapshot_blocking(10)
				return GFUndoableCommand.new()
			var data: Dictionary = {
				"undo": [{}],
				"redo": [
					{ "last": true },
				],
			}
			var rejected: Dictionary
			if stepped:
				var source: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(data)
				var operation: GFUndoSnapshotOperation = _history.begin_deserialize_history(
					source,
					builder,
					true
				)
				for _frame: int in 128:
					if operation.step(GFExecutionBudget.new({ "max_steps": 3 })) != &"pending":
						break
				rejected = operation.get_result()
			else:
				rejected = _history.deserialize_full_history(
					data,
					builder,
					null
				)
			assert_false(GFVariantData.get_option_bool(rejected, "ok"))
			assert_false(rejected.has("data"))
			assert_eq(
				GFVariantData.get_option_string(rejected, "error_kind"),
				"source_changed"
			)
			assert_eq(
				GFVariantData.get_option_string(rejected, "stack"),
				"undo"
			)
			assert_eq(
				GFVariantData.get_option_int(
					rejected,
					"index",
					-1
				),
				0
			)
			_assert_history_identity(
				old_undo,
				old_redo,
				plan
			)


func test_restored_undo_uses_the_plan_delivered_by_the_builder() -> void:
	var first: ReentrantHistoryCommand = ReentrantHistoryCommand.new()
	var builder: Callable = func(row: Dictionary) -> GFUndoableCommand:
		if row.has("last"):
			return GFUndoableCommand.new()
		var _prepared: Dictionary = first.try_set_snapshot_blocking("applied")
		return first
	var restored: Dictionary = _history.deserialize_full_history(
		{
			"undo": [{}],
			"redo": [
				{ "last": true },
			],
		},
		builder,
		null
	)
	assert_true(GFVariantData.get_option_bool(restored, "ok"))
	var _failed: Dictionary = first.try_set_snapshot_blocking(self)
	assert_true(_history.undo_last())
	assert_eq(first.reversals, 1)
	assert_false(_history.can_redo())
	var capture: GFUndoSnapshotOperation = first.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive("next"))
	var notices: Array[Dictionary] = []
	var observe: Callable = func(state: Dictionary) -> void:
		notices.append(state)
	var _connected: Error = _history.history_changed.connect(observe) as Error
	first.mark_custom_undo_ready()
	_history.history_changed.disconnect(observe)
	assert_eq(
		notices,
		[_history.get_history_state()]
	)
	assert_eq(
		GFVariantData.get_option_string(
			capture.get_result(),
			"error_kind"
		),
		"superseded"
	)
	assert_true(_history.can_redo())


func test_history_size_limit() -> void:
	_history.max_history_size = 2
	var counter: CounterState = CounterState.new()

	for _index: int in range(3):
		var cmd: CounterCommand = CounterCommand.new(counter)
		cmd.execute()
		_history.record(cmd)

	assert_eq(
		_history.undo_count,
		2,
		"超出最大限制时撤销栈大小应保持为 max_history_size (2)。"
	)

	var _undo_last_result_403: Variant = _history.undo_last()
	assert_eq(
		counter.value,
		2,
		"最新撤销的应是第三个命令，执行撤销后恢复为 2。"
	)

	var _undo_last_result_406: Variant = _history.undo_last()
	assert_eq(
		counter.value,
		1,
		"再次撤销的是第二个命令，执行撤销后恢复为 1。"
	)

	assert_false(
		_history.undo_last(),
		"第一条命令应已被超限丢弃，无法再撤销。"
	)


func test_history_size_limit_trims_deserialized_redo_stack() -> void:
	_history.max_history_size = 2
	var builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()
	var restored: Dictionary = _history.deserialize_full_history(
		{
			"undo": [
				{ "snapshot": 1 },
				{ "snapshot": 2 },
				{ "snapshot": 3 },
			],
			"redo": [
				{ "snapshot": 4 },
				{ "snapshot": 5 },
				{ "snapshot": 6 },
			],
		},
		builder,
		null
	)
	assert_true(GFVariantData.get_option_bool(restored, "ok"))
	assert_eq(
		GFVariantData.get_option_int(restored, "trimmed_undo"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(restored, "trimmed_redo"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(restored, "trimmed_count"),
		2
	)

	assert_eq(
		_history.undo_count,
		2,
		"反序列化后撤销栈应遵守容量上限。"
	)
	assert_eq(
		_history.redo_count,
		2,
		"反序列化后重做栈应遵守容量上限。"
	)


# --- 测试：深拷贝快照 (Task 7) ---

## 验证 set_snapshot 对于引用类型（字典/数组）执行深拷贝，防止外部修改破坏快照。
	var one_stack: Dictionary = _history.deserialize_history(
		[
			{},
			{},
			{},
			{},
		],
		builder,
		null
	)
	assert_eq(
		GFVariantData.get_option_int(one_stack, "trimmed_count"),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(
			one_stack,
			"trimmed_redo",
			-1
		),
		0
	)


func test_snapshot_deep_copy() -> void:
	var data: Dictionary = {
		"a": 1,
		"b": [1, 2],
	}
	var cmd: CounterCommand = CounterCommand.new(CounterState.new())

	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking(data),
			"ok"
		),
		"纯 Variant 快照应保存成功。"
	)

	# 修改原数据
	data["a"] = 99
	var data_values: Array = GFVariantData.as_array(data["b"])
	data_values.append(3)

	var snapshot: Dictionary = GFVariantData.as_dictionary(cmd.get_snapshot())
	assert_eq(
		GFVariantData.get_option_int(snapshot, "a"),
		1,
		"字典快照不应受原字典修改影响。"
	)
	assert_eq(
		GFVariantData.get_option_array(snapshot, "b").size(),
		2,
		"嵌套数组快照不应受原数组修改影响。"
	)

	snapshot["a"] = 42
	var snapshot_values: Array = GFVariantData.get_option_array(snapshot, "b")
	snapshot_values.append(99)
	var second_snapshot: Dictionary = GFVariantData.as_dictionary(cmd.get_snapshot())
	assert_eq(
		GFVariantData.get_option_int(second_snapshot, "a"),
		1,
		"get_snapshot 返回值不应共享内部快照。"
	)
	assert_eq(
		GFVariantData.get_option_array(second_snapshot, "b").size(),
		2,
		"修改已返回快照不应污染内部嵌套数组。"
	)


func test_snapshot_rejects_runtime_references_transactionally() -> void:
	var cmd: CounterCommand = CounterCommand.new(CounterState.new())
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking({ "value": 7 }),
			"ok"
		),
		"初始纯数据快照应保存成功。"
	)

	assert_false(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking({ "owner": cmd }),
			"ok"
		),
		"快照不应保留运行时 Object 引用。"
	)
	var preserved_snapshot: Dictionary = GFVariantData.as_dictionary(cmd.get_snapshot())
	assert_eq(
		preserved_snapshot,
		{ "value": 7 },
		"无效快照不应覆盖最近一次有效快照。"
	)


func test_snapshot_enforces_type_aware_cumulative_byte_budget() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking({ "value": 7 }),
			"ok"
		),
		"测试应先保存一个有效快照。"
	)
	var oversized_text: String = "x".repeat(int(GFUndoableCommand.MAX_SNAPSHOT_BYTES / 4.0) + 1)

	assert_false(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking(oversized_text),
			"ok"
		),
		"超出累计字节预算的单个 String 必须被拒绝。"
	)
	var preserved_snapshot: Dictionary = GFVariantData.as_dictionary(cmd.get_snapshot())
	assert_eq(
		preserved_snapshot,
		{ "value": 7 },
		"字节预算失败不得覆盖最近一次有效快照。"
	)

	var bounded_values: Array = [
		"x",
		&"x",
		NodePath("x"),
		PackedByteArray([1]),
		PackedInt32Array([1]),
		PackedInt64Array([1]),
		PackedFloat32Array([1.0]),
		PackedFloat64Array([1.0]),
		PackedStringArray(["x"]),
		PackedVector2Array([Vector2.ONE]),
		PackedVector3Array([Vector3.ONE]),
		PackedVector4Array([Vector4.ONE]),
		PackedColorArray([Color.WHITE]),
	]
	for value: Variant in bounded_values:
		var report: Dictionary = GFUndoableCommand.check_snapshot(value)
		assert_true(GFVariantData.get_option_bool(report, "ok"))
		assert_gt(
			GFVariantData.get_option_int(report, "estimated_bytes"),
			64
		)
		assert_eq(
			cmd.try_set_snapshot_blocking(value),
			report
		)
	assert_eq(
		GFVariantData.get_option_int(
			GFUndoableCommand.check_snapshot("x"),
			"estimated_bytes"
		),
		68
	)
	var bytes: PackedByteArray = PackedByteArray()
	assert_eq(
		bytes.resize(GFUndoableCommand.MAX_SNAPSHOT_BYTES - 64),
		OK
	)
	assert_true(
		GFVariantData.get_option_bool(
			GFUndoableCommand.check_snapshot(bytes),
			"ok"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking(bytes),
			"ok"
		)
	)
	var _appended: bool = bytes.append(1)
	var rejected: Dictionary = GFUndoableCommand.check_snapshot(bytes)
	assert_eq(
		GFVariantData.get_option_string(rejected, "limit_kind"),
		"max_estimated_bytes"
	)
	assert_eq(
		GFVariantData.get_option_int(rejected, "observed"),
		GFUndoableCommand.MAX_SNAPSHOT_BYTES + 1
	)
	assert_eq(
		cmd.try_set_snapshot_blocking(bytes),
		rejected
	)
	var saved: PackedByteArray = cmd.get_snapshot()
	assert_eq(
		saved.size(),
		bytes.size() - 1
	)


func test_snapshot_preflight_has_no_history_effect_and_write_rechecks_input() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking("previous"),
			"ok"
		)
	)
	_history.record(cmd)
	var before: Dictionary = _history.get_history_state()
	var values: Array = []
	assert_eq(
		values.resize(99999),
		OK
	)
	values.fill(1)
	var report: Dictionary = GFUndoableCommand.check_snapshot(values)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	assert_true(GFVariantData.get_option_bool(report, "counts_complete"))
	assert_eq(
		GFVariantData.get_option_int(report, "items"),
		100000
	)
	assert_eq(
		GFVariantData.get_option_int(report, "estimated_bytes"),
		6400000
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"previous"
	)
	values.append(1)
	var rejected: Dictionary = cmd.try_set_snapshot_blocking(values)
	assert_eq(
		rejected,
		GFUndoableCommand.check_snapshot(values)
	)
	assert_false(GFVariantData.get_option_bool(rejected, "ok"))
	assert_false(GFVariantData.get_option_bool(rejected, "counts_complete"))
	assert_eq(
		GFVariantData.get_option_string(rejected, "limit_kind"),
		"max_items"
	)
	assert_eq(
		GFVariantData.get_option_int(rejected, "observed"),
		100001
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"previous"
	)
	assert_eq(
		_history.get_history_state(),
		before
	)
	var packed: PackedInt32Array = PackedInt32Array(values)
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking(packed),
			"ok"
		)
	)
	assert_eq(
		GFVariantData.get_option_int(
			GFUndoableCommand.check_snapshot(packed),
			"items"
		),
		1
	)
	var _removed: Variant = values.pop_back()
	assert_eq(
		cmd.try_set_snapshot_blocking(values),
		report
	)


func test_snapshot_restores_shared_graph_without_merging_equal_values() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var packed: PackedInt32Array = PackedInt32Array([2])
	var cell: Dictionary = { "hp": 10, "data": packed }
	var all_cells: Array[Dictionary] = [cell, cell.duplicate(true)]
	var nested: Array = [all_cells, all_cells]
	var input: Dictionary = {
		"all": nested,
		"selection": cell,
		"data": packed,
		"other": cell.duplicate(true),
	}
	var report: Dictionary = GFUndoableCommand.check_snapshot(input)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		cmd.try_set_snapshot_blocking(input),
		report
	)
	assert_false(report.has("links"))
	cell["hp"] = 11
	packed[0] = 6
	_history.record(cmd)
	var exported: Array[Dictionary] = _history.serialize_history(null)["data"]
	for snapshot: Dictionary in [
		cmd.get_snapshot(),
		exported[0]["snapshot"],
		cmd.get_snapshot(),
	]:
		var restored: Array = snapshot["all"]
		var cells: Array[Dictionary] = restored[0]
		var selected: Dictionary = snapshot["selection"]
		var data: PackedInt32Array = snapshot["data"]
		assert_true(
			is_same(
				cells,
				restored[1]
			)
		)
		assert_true(
			is_same(
				cells[0],
				selected
			)
		)
		assert_false(
			is_same(
				cells[1],
				selected
			)
		)
		assert_false(
			is_same(
				cells[1],
				snapshot["other"]
			)
		)
		assert_true(
			is_same(
				data,
				selected["data"]
			)
		)
		assert_eq(
			GFVariantData.get_option_int(selected, "hp"),
			10
		)
		assert_eq(
			data[0],
			2
		)
		selected["hp"] = 3
		data[0] = 7
		assert_eq(
			GFVariantData.get_option_int(
				cells[0],
				"hp"
			),
			3
		)
		assert_eq(
			GFVariantData.get_option_int(
				cells[1],
				"hp"
			),
			10
		)
	assert_eq(
		GFVariantData.get_option_int(cell, "hp"),
		11
	)
	assert_eq(
		packed[0],
		6
	)


func test_snapshot_aliases_include_dictionary_keys_and_deeper_visits() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var key: Array = ["key"]
	var keyed: Dictionary = { key: key }
	var deep: Array = key
	for _index: int in 126:
		deep = [deep]
	var input: Array = [
		keyed,
		key,
		deep,
	]
	var report: Dictionary = GFUndoableCommand.check_snapshot(input)
	assert_eq(
		GFVariantData.get_option_int(report, "maximum_depth"),
		128
	)
	assert_eq(
		cmd.try_set_snapshot_blocking(input),
		report
	)
	var too_deep: Array = [
		keyed,
		key,
		[deep],
	]
	var rejected: Dictionary = GFUndoableCommand.check_snapshot(too_deep)
	assert_eq(
		GFVariantData.get_option_string(rejected, "limit_kind"),
		"max_depth"
	)
	assert_eq(
		cmd.try_set_snapshot_blocking(too_deep),
		rejected
	)
	var restored: Array = cmd.get_snapshot()
	var mapping: Dictionary = restored[0]
	var last: Array = restored[2]
	for _index: int in 126:
		last = last[0]
	assert_true(
		is_same(
			restored[1],
			mapping.keys()[0]
		)
	)
	assert_true(
		is_same(
			restored[1],
			mapping[key]
		)
	)
	assert_true(
		is_same(
			restored[1],
			last
		)
	)
	assert_false(is_same(last, key))


func test_snapshot_pre_cancel_skips_even_an_invalid_root() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var source: GFCancellationSource = GFCancellationSource.new()
	var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100_000 }).bind_cancel_token(source.get_token())
	var _cancelled: bool = source.cancel()
	var rejected: Dictionary = cmd.try_set_snapshot(
		RID(),
		budget
	)
	assert_eq(
		GFVariantData.get_option_string(rejected, "error_kind"),
		"execution_interrupted"
	)
	assert_false(GFVariantData.get_option_bool(rejected, "counts_complete"))
	assert_eq(
		GFVariantData.get_option_int(rejected, "items"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(rejected, "estimated_bytes"),
		0
	)
	assert_eq(
		budget.get_steps(),
		0
	)
	assert_eq(
		budget.get_violation_reason(),
		&"cancelled"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFUndoableCommand.check_snapshot(RID()),
			"error_kind"
		),
		"unsupported_type"
	)


func test_snapshot_interrupts_during_preflight_and_keeps_previous_aliases() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var cell: Dictionary = { "hp": 7 }
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking([cell, cell]),
			"ok"
		)
	)
	var values: Array = []
	for index: int in 100:
		values.append(index)
	var baseline: Dictionary = GFUndoableCommand.check_snapshot(values)
	var cancelled: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100_000 }).bind_cancel_token(SnapshotCancelProbe.new())
	var expired: GFExecutionBudget = GFExecutionBudget.new(
		{ "max_elapsed_msec": 12 },
		SnapshotTickClock.new()
	)
	var steps: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 5 })
	for budget: GFExecutionBudget in [
		cancelled,
		expired,
		steps,
	]:
		var result: Dictionary = cmd.try_set_snapshot(values, budget)
		assert_false(GFVariantData.get_option_bool(result, "ok"))
		assert_false(GFVariantData.get_option_bool(result, "counts_complete"))
		assert_eq(
			GFVariantData.get_option_string(result, "error_kind"),
			"execution_interrupted"
		)
		assert_eq(
			GFVariantData.get_option_string(result, "limit_kind"),
			""
		)
		assert_gt(
			GFVariantData.get_option_int(result, "items"),
			0
		)
		assert_lt(
			GFVariantData.get_option_int(result, "items"),
			101
		)
		assert_true(GFVariantData.get_option_string(result, "error_path").begins_with("$["))
		var previous: Array = cmd.get_snapshot()
		assert_true(
			is_same(
				previous[0],
				previous[1]
			)
		)
		assert_eq(
			GFVariantData.get_option_int(
				GFVariantData.as_dictionary(previous[0]),
				"hp"
			),
			7
		)
	assert_eq(
		cancelled.get_violation_reason(),
		&"cancelled"
	)
	assert_eq(
		expired.get_violation_reason(),
		&"time_limit_exceeded"
	)
	assert_eq(
		steps.get_violation_reason(),
		&"step_limit_exceeded"
	)
	assert_eq(
		cmd.try_set_snapshot_blocking(values),
		baseline
	)


func test_snapshot_preflight_checks_packed_strings_and_keeps_first_error() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var texts: PackedStringArray = PackedStringArray(
		[
			"a",
			"b",
			"c",
		]
	)
	var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 2 })
	var result: Dictionary = cmd.try_set_snapshot(texts, budget)
	assert_eq(
		GFVariantData.get_option_string(result, "error_kind"),
		"execution_interrupted"
	)
	assert_eq(
		GFVariantData.get_option_string(result, "error_path"),
		"$[1]"
	)
	assert_false(GFVariantData.get_option_bool(result, "counts_complete"))
	var invalid: Array = [RID(), texts]
	var late: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 2 })
	assert_eq(
		cmd.try_set_snapshot(invalid, late),
		GFUndoableCommand.check_snapshot(invalid)
	)
	assert_false(late.is_exceeded())


class SnapshotCancelProbe extends GFCancellationView:
	var polls: int = 0

	func is_cancel_requested() -> bool:
		polls += 1
		return polls >= 12


	func get_cancel_reason() -> StringName:
		return &"cancelled" if polls >= 12 else &""


	func get_cancel_requested_msec() -> int:
		return 1 if polls >= 12 else 0


class SnapshotTickClock extends GFClock:
	var now: int = 0

	func get_monotonic_msec() -> int:
		now += 1
		return now


func test_snapshot_admission_is_independent_of_record_width_and_identity_work() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var rows: Array[Dictionary] = []
	for index: int in 3000:
		var row: Dictionary = { "id": index }
		for field: int in range(1, 16):
			row["field_%02d" % field] = field
		rows.append(row)
	var report: Dictionary = GFUndoableCommand.check_snapshot(rows)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		GFVariantData.get_option_int(report, "items"),
		99_001
	)
	assert_eq(
		GFVariantData.get_option_int(report, "estimated_bytes"),
		7_800_064
	)
	assert_eq(
		GFVariantData.get_option_int(report, "maximum_depth"),
		2
	)
	var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 350_000 })
	assert_eq(
		cmd.try_set_snapshot(rows, budget),
		report
	)
	assert_lt(
		budget.get_steps(),
		350_000
	)
	var restored: Array[Dictionary] = cmd.get_snapshot()
	assert_eq(
		restored.size(),
		3000
	)
	assert_eq(
		GFVariantData.get_option_int(
			restored[2999],
			"id"
		),
		2999
	)
	for index: int in rows.size():
		rows[index] = {}
	var empty_report: Dictionary = GFUndoableCommand.check_snapshot(rows)
	assert_true(GFVariantData.get_option_bool(empty_report, "ok"))
	assert_eq(
		cmd.try_set_snapshot_blocking(rows),
		empty_report
	)
	restored = cmd.get_snapshot()
	assert_false(
		is_same(
			restored[0],
			restored[2999]
		)
	)
	restored[0]["id"] = 7
	assert_true(restored[2999].is_empty())


func test_snapshot_bounded_write_interrupts_only_the_write() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var cell: Dictionary = { "hp": 10 }
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking([cell, cell]),
			"ok"
		)
	)
	var rows: Array = []
	for _index: int in 10_000:
		rows.append({ "id": 1 })
	var report: Dictionary = GFUndoableCommand.check_snapshot(rows)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 50_000 })
	var interrupted: Dictionary = cmd.try_set_snapshot(rows, budget)
	assert_eq(
		GFVariantData.get_option_string(interrupted, "error_kind"),
		"execution_interrupted"
	)
	assert_eq(
		GFVariantData.get_option_string(interrupted, "limit_kind"),
		""
	)
	assert_true(GFVariantData.get_option_bool(interrupted, "counts_complete"))
	assert_eq(
		budget.get_violation_reason(),
		&"step_limit_exceeded"
	)
	var source: GFCancellationSource = GFCancellationSource.new()
	var _cancelled: bool = source.cancel()
	var cancelled: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100_000 }).bind_cancel_token(source.get_token())
	assert_false(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot(rows, cancelled),
			"ok"
		)
	)
	assert_eq(
		cancelled.get_violation_reason(),
		&"cancelled"
	)
	var previous: Array = cmd.get_snapshot()
	assert_eq(
		previous.size(),
		2
	)
	assert_true(
		is_same(
			previous[0],
			previous[1]
		)
	)
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.as_dictionary(previous[0]),
			"hp"
		),
		10
	)
	assert_eq(
		GFUndoableCommand.check_snapshot(rows),
		report
	)


func test_snapshot_strategies_preserve_independent_equal_containers() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var data: Array[Dictionary] = []
	for _i: int in 8000:
		data.append({})
	var report: Dictionary = GFUndoableCommand.check_snapshot(data)
	assert_eq(
		cmd.try_set_snapshot_blocking(data),
		report
	)
	var sync: Array[Dictionary] = cmd.get_snapshot()
	assert_false(
		is_same(
			sync[0],
			sync[-1]
		)
	)
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("before")
	var bounded: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100_000 })
	var interrupted: Dictionary = cmd.try_set_snapshot(data, bounded)
	assert_eq(
		GFVariantData.get_option_string(interrupted, "error_kind"),
		"execution_interrupted"
	)
	assert_true(GFVariantData.get_option_bool(interrupted, "counts_complete"))
	assert_eq(
		str(cmd.get_snapshot()),
		"before"
	)
	var source: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(data)
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(source)
	var slices: int = 0
	var longest: int = 0
	while op.get_status() == &"pending" and slices < 400:
		var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100_000 })
		var _status: StringName = op.step(budget)
		longest = maxi(
			longest,
			budget.get_steps()
		)
		slices += 1
	assert_gt(slices, 1)
	assert_lte(longest, 100_000)
	assert_eq(
		op.get_result(),
		report
	)
	var stepped: Array[Dictionary] = cmd.get_snapshot()
	assert_eq(stepped, sync)
	assert_false(
		is_same(
			stepped[0],
			stepped[-1]
		)
	)
	stepped[0]["id"] = 42
	assert_true(stepped[-1].is_empty())
	assert_true(sync[0].is_empty())


func test_snapshot_copy_retires_index_blocks_before_the_commit_step() -> void:
	var rows: Array = []
	for i: int in 256:
		rows.append([i])
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(rows))
	var capture: RefCounted = op.get("_capture")
	var buckets: Dictionary = capture.get("_buckets")
	var initial: int = 0
	for _step: int in 3000:
		if op.get_stage() == &"copy":
			initial = buckets.size()
			break
		var _status: StringName = op.step(GFExecutionBudget.new({ "max_steps": 1 }))
	assert_gt(initial, 1)
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 1 })),
		&"pending"
	)
	assert_eq(
		buckets.size(),
		initial - 1
	)
	for _step: int in 3000:
		if op.get_stage() == &"commit":
			break
		var _status: StringName = op.step(GFExecutionBudget.new({ "max_steps": 1 }))
	assert_eq(
		op.get_stage(),
		&"commit"
	)
	assert_true(buckets.is_empty())
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 1 })),
		&"succeeded"
	)
	assert_eq(
		GFVariantData.as_array(cmd.get_snapshot()),
		rows
	)


func test_snapshot_shared_graph_round_trips_under_all_strategies() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var packed: PackedInt32Array = PackedInt32Array([1, 2])
	var child: Dictionary = { "data": packed }
	var group: Array[Dictionary] = [child, child.duplicate(true)]
	var input: Array = [
		group,
		group,
		child,
		packed,
	]
	var report: Dictionary = GFUndoableCommand.check_snapshot(input)
	for method: String in [
		"bounded",
		"blocking",
		"step",
	]:
		if method == "bounded":
			assert_eq(
				cmd.try_set_snapshot(
					input,
					GFExecutionBudget.new({ "max_steps": 500 })
				),
				report
			)
		elif method == "blocking":
			assert_eq(
				cmd.try_set_snapshot_blocking(input),
				report
			)
		else:
			var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(input))
			var phases: Dictionary = {}
			for _index: int in 500:
				phases[op.get_stage()] = true
				if op.step(GFExecutionBudget.new({ "max_steps": 1 })) != &"pending":
					break
			assert_eq(
				phases.keys(),
				[
					&"preflight",
					&"index",
					&"copy",
					&"commit",
				]
			)
			assert_eq(
				op.get_result(),
				report
			)
		for _read: int in 2:
			var snapshot: Array = cmd.get_snapshot()
			var items: Array[Dictionary] = snapshot[0]
			var saved: PackedInt32Array = snapshot[3]
			assert_true(
				is_same(
					items,
					snapshot[1]
				)
			)
			assert_true(
				is_same(
					items[0],
					snapshot[2]
				)
			)
			assert_true(
				is_same(
					saved,
					items[0]["data"]
				)
			)
			assert_false(
				is_same(
					items[0],
					items[1]
				)
			)
			assert_eq(
				saved[0],
				1
			)
			saved[0] = 42
		assert_eq(
			packed[0],
			1
		)


func test_snapshot_equal_width_binary_rows_keep_content_after_each_block_boundary() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	for length: int in [
		1024,
		1025,
		4097,
	]:
		var rows: Array = []
		for index: int in 1000:
			var row: PackedByteArray = PackedByteArray()
			var _allocated: int = row.resize(length)
			row.encode_u32(0, index)
			rows.append(row)
		var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100000 })
		var result: Dictionary = cmd.try_set_snapshot(rows, budget)
		assert_true(GFVariantData.get_option_bool(result, "ok"))
		assert_lte(
			budget.get_steps(),
			10000
		)
		assert_eq(
			GFVariantData.get_option_int(result, "estimated_bytes"),
			64 + 1000 * (64 + length)
		)
		assert_true(GFVariantData.as_array(cmd.get_snapshot()) == rows)


func test_snapshot_fixed_fingerprints_include_interior_and_final_elements() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	for position: int in [1357, 4096]:
		var rows: Array = []
		for index: int in 128:
			var row: PackedInt32Array = PackedInt32Array()
			var _allocated: int = row.resize(4097)
			row[position] = index
			rows.append(row)
		var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 2048 })
		assert_true(
			GFVariantData.get_option_bool(
				cmd.try_set_snapshot(rows, budget),
				"ok"
			)
		)
		assert_true(GFVariantData.as_array(cmd.get_snapshot()) == rows)


func test_snapshot_fixed_fingerprints_resume_and_disambiguate_equal_packed_values() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var shared: PackedByteArray = PackedByteArray()
	var _allocated: int = shared.resize(32769)
	shared[-1] = 7
	var input: Array = [
		shared.duplicate(),
		shared,
		shared,
	]
	var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 16 })
	var report: Dictionary = cmd.try_set_snapshot(input, budget)
	assert_eq(
		GFVariantData.get_option_string(report, "error_kind"),
		"execution_interrupted"
	)
	assert_true(GFVariantData.get_option_bool(report, "counts_complete"))
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(input))
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 16 })),
		&"pending"
	)
	assert_eq(
		op.get_stage(),
		&"index"
	)
	assert_true(op.cancel())
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	op = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(input))
	for _i: int in 160:
		if op.step(GFExecutionBudget.new({ "max_steps": 1 })) != &"pending":
			break
	assert_eq(
		op.get_status(),
		&"succeeded"
	)
	var restored: Array = cmd.get_snapshot()
	assert_true(restored == input)
	assert_true(
		is_same(
			restored[1],
			restored[2]
		)
	)
	assert_false(
		is_same(
			restored[0],
			restored[1]
		)
	)
	assert_false(
		is_same(
			restored[1],
			shared
		)
	)
	assert_eq(
		cmd.try_set_snapshot_blocking(input),
		op.get_result()
	)
	assert_true(GFVariantData.as_array(cmd.get_snapshot()) == restored)


func test_snapshot_distinct_packed_text_rows_fit_a_linear_work_budget() -> void:
	var rows: Array = []
	for index: int in 8000:
		rows.append(PackedStringArray(["row_%06d" % index]))
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 10 * rows.size() })
	var report: Dictionary = cmd.try_set_snapshot(rows, budget)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		GFVariantData.get_option_int(report, "estimated_bytes"),
		1344064
	)
	assert_eq(
		GFVariantData.as_array(cmd.get_snapshot()),
		rows
	)


func test_snapshot_resumes_text_fingerprints_without_merging_equal_packed_arrays() -> void:
	var text: String = "字".repeat(65536)
	var shared: PackedStringArray = PackedStringArray(
		[
			"",
			text,
			"end",
		]
	)
	var input: Array = [
		shared,
		PackedStringArray(
			[
				"",
				text,
				"end",
			]
		),
		shared,
		text,
	]
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var bounded: Dictionary = cmd.try_set_snapshot(
		input,
		GFExecutionBudget.new({ "max_steps": 48 })
	)
	assert_false(GFVariantData.get_option_bool(bounded, "ok"))
	assert_true(GFVariantData.get_option_bool(bounded, "counts_complete"))
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(input))
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 48 })),
		&"pending"
	)
	assert_eq(
		op.get_stage(),
		&"index"
	)
	assert_true(op.cancel())
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	op = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(input))
	for _i: int in 1024:
		if op.step(GFExecutionBudget.new({ "max_steps": 1 })) != &"pending":
			break
	assert_eq(
		op.get_status(),
		&"succeeded"
	)
	var restored: Array = cmd.get_snapshot()
	assert_eq(restored, input)
	assert_true(
		is_same(
			restored[0],
			restored[2]
		)
	)
	assert_false(
		is_same(
			restored[0],
			restored[1]
		)
	)
	assert_false(
		is_same(
			restored[0],
			shared
		)
	)
	assert_eq(
		cmd.try_set_snapshot_blocking(input),
		op.get_result()
	)
	assert_eq(
		GFVariantData.as_array(cmd.get_snapshot()),
		restored
	)


class CaptureClock extends GFClock:
	var now: int = 0

	func get_monotonic_msec() -> int:
		return now


func test_snapshot_total_allowance_survives_reset_reconfiguration_and_clock_replacement() -> void:
	for mode: String in [
		"reset",
		"configure",
		"raise",
		"time",
		"clock",
		"enough",
	]:
		var cmd: GFUndoableCommand = GFUndoableCommand.new()
		var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
		var clock: CaptureClock = CaptureClock.new()
		var timed: bool = mode in ["time", "clock"]
		var limit: int = 4 if timed or mode == "enough" else 3
		var total: GFExecutionBudget = GFExecutionBudget.new(
			{ "max_steps": limit, "max_elapsed_msec": 5 },
			clock
		)
		var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
			GFUndoSnapshotSource.take_exclusive("new"),
			total
		)
		# 保留至少一个总步骤，以便在两个有效切片之间改动预算。
		var first: int = limit - 1
		assert_eq(
			op.step(GFExecutionBudget.new({ "max_steps": first })),
			&"pending"
		)
		assert_eq(
			total.get_steps(),
			first
		)
		if timed:
			clock.now = 100
		match mode:
			"clock":
				assert_true(total.set_clock(CaptureClock.new()))
			"configure", "time", "enough":
				var _configured: GFExecutionBudget = total.configure({ "cancel_token": GFCancellationSource.new().get_token() })
			"raise":
				total.max_steps = 40
			_:
				total.reset()
		var ok: bool = mode == "enough"
		assert_eq(
			op.step(GFExecutionBudget.new({ "max_steps": 10 })),
			&"succeeded" if ok else &"failed",
			mode
		)
		assert_eq(
			str(cmd.get_snapshot()),
			"new" if ok else "old",
			mode
		)
		if not ok:
			assert_eq(
				total.get_violation_reason(),
				&"time_limit_exceeded" if timed else &"step_limit_exceeded",
				mode
			)


class DeadlineView extends GFCancellationView:
	var clock: HistoryClock
	var polls: int = 0

	func is_cancel_requested() -> bool:
		polls += 1
		if polls == 3:
			clock.now = 50
		return false


	func get_cancel_reason() -> StringName:
		return &""


	func get_cancel_requested_msec() -> int:
		return 0


class BoundaryClock extends GFClock:
	var action: Callable
	var reads: int = 0
	var trigger: int = 0
	var after: int = 0

	func get_monotonic_msec() -> int:
		reads += 1
		if reads == trigger and action.is_valid():
			action.call()
		return after if trigger > 0 and reads >= trigger else 0


func test_commit_requires_a_sample_for_every_active_deadline_after_the_last_clock_callback() -> void:
	for mode: String in [
		"write",
		"import",
		"export",
	]:
		for action: String in [
			"enable",
			"replace",
			"total",
			"same",
		]:
			_check_last_deadline(mode, action)


func _check_last_deadline(mode: String, action: String) -> void:
	_history.clear()
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	_history.record(cmd)
	var clock: BoundaryClock = BoundaryClock.new()
	var other: BoundaryClock = BoundaryClock.new()
	var total: GFExecutionBudget = GFExecutionBudget.new(
		{ "max_elapsed_msec": 100 },
		clock
	)
	var op: GFUndoSnapshotOperation
	if mode == "write":
		op = cmd.begin_set_snapshot(
			GFUndoSnapshotSource.take_exclusive("new"),
			total
		)
	elif mode == "import":
		var build: Callable = func(_row: Dictionary) -> GFUndoableCommand:
			return GFUndoableCommand.new()
		op = _history.begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive([]),
			build,
			false,
			total
		)
	else:
		op = _history.begin_serialize_history(true, total)
	for _step: int in 100:
		if op.get_stage() == &"commit":
			break
		assert_eq(
			op.step(GFExecutionBudget.new({ "max_steps": 1 })),
			&"pending"
		)
	assert_eq(
		op.get_stage(),
		&"commit"
	)
	var frame: GFExecutionBudget = GFExecutionBudget.new(
		{ "max_steps": 10 },
		clock if action == "same" else other
	)
	var replacement: BoundaryClock = BoundaryClock.new()
	if action == "replace":
		frame.max_elapsed_msec = 20
	other.after = 10
	other.trigger = other.reads + 1
	clock.trigger = clock.reads + 4
	clock.after = 3
	clock.action = func() -> void:
		if action == "total":
			assert_true(total.set_clock(replacement))
		else:
			if action == "replace":
				assert_true(frame.set_clock(replacement))
			frame.max_elapsed_msec = 5
	var status: StringName = op.step(frame)
	clock.action = Callable()
	assert_gte(clock.reads, clock.trigger)
	if action == "same":
		assert_eq(status, &"succeeded")
		return
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	assert_eq(
		_history.get_undo_history(),
		[cmd]
	)
	assert_false(op.get_result().has("data"))
	if action == "total":
		assert_eq(status, &"failed")
		assert_false(_history.is_processing_operation)
		return
	assert_eq(status, &"pending")
	assert_eq(
		frame.get_violation_reason(),
		&"time_limit_exceeded"
	)
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 10 })),
		&"succeeded"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"new" if mode == "write" else "old"
	)
	assert_eq(
		_history.undo_count,
		0 if mode == "import" else 1
	)
	if mode == "export":
		assert_true(op.get_result().has("data"))


func test_last_observation_is_charged_to_each_deadline_on_the_same_clock_only() -> void:
	for restore: bool in [true, false]:
		for scenario: Array in [
			[
				6,
				6,
				true,
			],
			[
				7,
				6,
				true,
			],
			[
				7,
				5,
				true,
			],
			[
				7,
				6,
				false,
			],
			[
				7,
				1001,
				true,
			],
		]:
			var trigger: int = scenario[0]
			var elapsed: int = scenario[1]
			var shared: bool = scenario[2]
			_history.clear()
			var cmd: GFUndoableCommand = GFUndoableCommand.new()
			var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
			_history.record(cmd)
			var clock: BoundaryClock = BoundaryClock.new()
			var total: GFExecutionBudget = GFExecutionBudget.new(
				{ "max_elapsed_msec": 1000 },
				clock
			)
			var op: GFUndoSnapshotOperation
			if restore:
				var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
					return GFUndoableCommand.new()
				op = _history.begin_deserialize_history(
					GFUndoSnapshotSource.take_exclusive([]),
					builder,
					false,
					total
				)
			else:
				op = cmd.begin_set_snapshot(
					GFUndoSnapshotSource.take_exclusive("new"),
					total
				)
			for _step: int in 10:
				if op.get_stage() == &"commit":
					break
				assert_eq(
					op.step(GFExecutionBudget.new({ "max_steps": 1 })),
					&"pending"
				)
			var frame: GFExecutionBudget = GFExecutionBudget.new(
				{ "max_elapsed_msec": 5 },
				clock if shared else BoundaryClock.new()
			)
			clock.trigger = clock.reads + (trigger if shared else 4)
			clock.after = elapsed
			var state: StringName = op.step(frame)
			assert_gte(clock.reads, clock.trigger)
			if shared and elapsed > 5:
				assert_eq(
					state,
					&"failed" if elapsed > 1000 else &"pending"
				)
				assert_eq(
					frame.get_violation_reason(),
					&"time_limit_exceeded"
				)
				assert_eq(
					str(cmd.get_snapshot()),
					"old"
				)
				assert_eq(
					_history.get_undo_history(),
					[cmd]
				)
				if elapsed > 1000:
					continue
				state = op.step(GFExecutionBudget.new({ "max_steps": 1 }))
			assert_eq(state, &"succeeded")
			assert_eq(
				str(cmd.get_snapshot()),
				"old" if restore else "new"
			)
			assert_eq(
				_history.undo_count,
				0 if restore else 1
			)


func test_commit_charges_last_cancellation_poll_to_both_deadlines() -> void:
	for restore: bool in [true, false]:
		for total_limit: int in [5, 100]:
			for frame_limit: int in [5, 50]:
				_assert_commit_deadlines(
					restore,
					total_limit,
					frame_limit
				)


func _assert_commit_deadlines(
	restore: bool,
	total_limit: int,
	frame_limit: int
) -> void:
	_history.clear()
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	_history.record(cmd)
	var clock: HistoryClock = HistoryClock.new()
	var probe: DeadlineView = DeadlineView.new()
	probe.clock = clock
	var total: GFExecutionBudget = GFExecutionBudget.new(
		{ "max_elapsed_msec": total_limit },
		clock
	)
	var op: GFUndoSnapshotOperation
	if restore:
		var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
			return GFUndoableCommand.new()
		op = _history.begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive([]),
			builder,
			false,
			total
		)
	else:
		op = cmd.begin_set_snapshot(
			GFUndoSnapshotSource.take_exclusive("new"),
			total
		)
	for _step: int in 8:
		if op.get_stage() == &"commit":
			break
		assert_eq(
			op.step(GFExecutionBudget.new({ "max_steps": 1 })),
			&"pending"
		)
	assert_eq(
		op.get_stage(),
		&"commit"
	)
	var frame: GFExecutionBudget = GFExecutionBudget.new(
		{ "max_elapsed_msec": frame_limit, "cancel_token": probe },
		clock
	)
	var status: StringName = op.step(frame)
	assert_eq(probe.polls, 3)
	assert_eq(
		total.get_violation_reason(),
		&"time_limit_exceeded" if total_limit < 50 else &""
	)
	assert_eq(
		frame.get_violation_reason(),
		&"time_limit_exceeded" if frame_limit < 50 else &""
	)
	if total_limit < 50 or frame_limit < 50:
		assert_eq(
			status,
			&"failed" if total_limit < 50 else &"pending"
		)
		assert_eq(
			str(cmd.get_snapshot()),
			"old"
		)
		assert_eq(
			_history.get_undo_history(),
			[cmd]
		)
		status = op.step(GFExecutionBudget.new({ "max_steps": 1 }))
	assert_eq(
		status,
		&"failed" if total_limit < 50 else &"succeeded"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"new" if not restore and total_limit >= 50 else "old"
	)
	assert_eq(
		_history.undo_count,
		0 if restore and total_limit >= 50 else 1
	)


class TighteningClock extends GFClock:
	var frame: GFExecutionBudget
	var trigger: int
	var action: Callable
	func get_monotonic_msec() -> int:
		if trigger > 0 and frame.get_steps() == trigger:
			trigger = 0
			action.call()
		return 0


func test_external_budget_change_never_advances_a_rejected_cursor() -> void:
	for mode: String in [
		"write",
		"export",
		"import",
	]:
		var center: int = 9 if mode == "write" else 15
		for step: int in range(
			center - 1,
			center + 2
		):
			for reason: String in [
				"frame",
				"total",
				"cancel",
				"deadline",
			]:
				_check_cursor_reservation(
					mode,
					step,
					reason
				)


func _check_cursor_reservation(
	mode: String,
	trigger: int,
	reason: String
) -> void:
	_history.clear()
	var shared: Array = []
	var data: Array = [shared, shared]
	var payload: Variant = 90
	if mode == "export":
		payload = data
	var command: GFUndoableCommand = _make_budget_command({ "snapshot": payload })
	var clock: TighteningClock = TighteningClock.new()
	var total: GFExecutionBudget = GFExecutionBudget.new(
		{ "max_steps": 20 if mode == "write" else 36, "max_elapsed_msec": 1000 },
		clock
	)
	var frame: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100 })
	var cancel: GFCancellationSource = GFCancellationSource.new()
	var _bound: GFExecutionBudget = frame.bind_cancel_token(cancel.get_token())
	var operation: GFUndoSnapshotOperation
	if mode == "write":
		operation = command.begin_set_snapshot(
			GFUndoSnapshotSource.take_exclusive(data),
			total
		)
	else:
		_history.record(command)
		if mode == "import":
			operation = _history.begin_deserialize_history(
				GFUndoSnapshotSource.take_exclusive(
					[
						{ "snapshot": data },
					]
				),
				_make_budget_command,
				false,
				total
			)
		else:
			operation = _history.begin_serialize_history(false, total)
	clock.frame = frame
	clock.trigger = trigger
	clock.action = func() -> void:
		match reason:
			"frame":
				frame.max_steps = trigger - 3
			"total":
				total.max_steps = trigger - 3
			"deadline":
				frame.max_elapsed_msec = 1
			"cancel":
				var _stopped: bool = cancel.cancel()
	var first: StringName = operation.step(frame)
	clock.action = Callable()
	assert_eq(clock.trigger, 0)
	assert_false(operation.get_result().has("data"))
	if mode != "export":
		assert_true(
			is_same(
				command.get_snapshot(),
				90
			)
		)
	if mode != "write":
		assert_eq(
			_history.get_undo_history(),
			[command]
		)
	if reason in ["total", "cancel"]:
		assert_eq(
			first,
			&"failed" if reason == "total" else &"cancelled"
		)
		assert_false(_history.is_processing_operation)
		return
	assert_eq(first, &"pending")
	assert_eq(
		frame.get_steps(),
		trigger - 1
	)
	assert_eq(
		total.get_steps(),
		trigger - 1
	)
	assert_eq(
		operation.step(GFExecutionBudget.new({ "max_steps": 32 })),
		&"succeeded"
	)
	var costs: Dictionary[String, int] = {
		"write": 15,
		"export": 26,
		"import": 27,
	}
	assert_eq(
		total.get_steps(),
		costs[mode]
	)
	var result: Array
	if mode == "export":
		result = operation.get_result()["data"][0]["snapshot"]
	elif mode == "import":
		result = _history.get_undo_history()[0].get_snapshot()
	else:
		result = command.get_snapshot()
	assert_eq(
		result.size(),
		2
	)
	assert_true(
		is_same(
			result[0],
			result[1]
		)
	)


func _make_budget_command(row: Dictionary) -> GFUndoableCommand:
	var command: GFUndoableCommand = GFUndoableCommand.new()
	var _stored: Dictionary = command.try_set_snapshot_blocking(row["snapshot"])
	return command


class FinalBudgetView extends GFCancellationView:
	var target: int = 0
	var charged: int = 0
	var budget: GFExecutionBudget
	var mode: String
	var polls: int = 0
	var trigger: int = 3

	func is_cancel_requested() -> bool:
		polls += 1
		if polls == trigger:
			match mode:
				"tighten":
					charged = budget.get_steps()
					budget.max_steps = target
				"steps":
					var _consumed: bool = budget.consume_steps(2)
				"token":
					var _configured: GFExecutionBudget = budget.configure({ "cancel_token": 1 })
				"output", "cleared":
					var _allowed: bool = budget.check_output_length(2)
					if mode == "cleared":
						budget.reset()
		return false


	func get_cancel_reason() -> StringName:
		return &""


	func get_cancel_requested_msec() -> int:
		return 0


func test_snapshot_publication_obeys_limits_tightened_after_charging_the_last_step() -> void:
	for frame_only: bool in [false, true]:
		for limit: int in [
			4,
			3,
			1,
		]:
			var cmd: GFUndoableCommand = GFUndoableCommand.new()
			var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
			var total: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 10 if frame_only else 4 })
			var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
				GFUndoSnapshotSource.take_exclusive("new"),
				total
			)
			assert_eq(
				op.step(GFExecutionBudget.new({ "max_steps": 3 })),
				&"pending"
			)
			var frame: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 4 })
			if frame_only:
				assert_true(frame.consume_steps(3))
			var probe: FinalBudgetView = FinalBudgetView.new()
			probe.budget = frame if frame_only else total
			probe.mode = "tighten"
			probe.target = limit
			var _bound: GFExecutionBudget = frame.bind_cancel_token(probe)
			var status: StringName = op.step(frame)
			assert_eq(probe.charged, 4)
			if limit == 4:
				assert_eq(status, &"succeeded")
				assert_true(
					is_same(
						cmd.get_snapshot(),
						"new"
					)
				)
			else:
				assert_eq(
					status,
					&"pending" if frame_only else &"failed"
				)
				assert_eq(
					probe.budget.get_violation_reason(),
					&"step_limit_exceeded"
				)
				assert_true(
					is_same(
						cmd.get_snapshot(),
						"old"
					)
				)
				if frame_only:
					assert_eq(
						op.step(GFExecutionBudget.new({ "max_steps": 1 })),
						&"succeeded"
					)
					assert_true(
						is_same(
							cmd.get_snapshot(),
							"new"
						)
					)
			probe.budget = null


func test_snapshot_commit_resumes_if_final_total_poll_exhausts_only_the_frame() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var total: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 10 })
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
		GFUndoSnapshotSource.take_exclusive("new"),
		total
	)
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 3 })),
		&"pending"
	)
	var probe: FinalBudgetView = FinalBudgetView.new()
	probe.budget = GFExecutionBudget.new({ "max_steps": 1 })
	probe.mode = "steps"
	probe.trigger = 4
	var _bound: GFExecutionBudget = total.bind_cancel_token(probe)
	assert_eq(
		op.step(probe.budget),
		&"pending"
	)
	assert_eq(
		probe.budget.get_violation_reason(),
		&"step_limit_exceeded"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 1 })),
		&"succeeded"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"new"
	)


func test_snapshot_last_callback_cannot_publish_after_a_budget_rejection() -> void:
	for mode: String in [
		"steps",
		"output",
		"token",
		"cleared",
		"control",
	]:
		var cmd: GFUndoableCommand = GFUndoableCommand.new()
		var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
		var probe: FinalBudgetView = FinalBudgetView.new()
		probe.mode = mode
		probe.budget = GFExecutionBudget.new({ "max_steps": 4, "max_output_length": 1 })
		var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
			GFUndoSnapshotSource.take_exclusive("new"),
			probe.budget
		)
		assert_eq(
			op.step(GFExecutionBudget.new({ "max_steps": 3 })),
			&"pending"
		)
		var frame: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 1, "cancel_token": probe })
		var ok: bool = mode == "control"
		assert_eq(
			op.step(frame),
			&"succeeded" if ok else &"failed",
			mode
		)
		assert_eq(probe.polls, 3)
		assert_eq(
			str(cmd.get_snapshot()),
			"new" if ok else "old"
		)
		_history.clear()
		_history.record(cmd)
		assert_eq(
			_history.can_undo(),
			ok
		)


class SnapshotExitClock extends GFClock:
	var source: GFCancellationSource = GFCancellationSource.new()
	var reads: int = 0
	var trigger: int = 0
	var expire: bool = false

	func get_monotonic_msec() -> int:
		reads += 1
		if reads == trigger:
			var _cancelled: bool = source.cancel()
		return 10 if expire and reads >= 4 else 0


func test_final_frame_clock_can_cancel_without_reentering_publication() -> void:
	var clock: SnapshotExitClock = SnapshotExitClock.new()
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive("new"))
	var _pending: StringName = op.step(GFExecutionBudget.new({ "max_steps": 3 }))
	assert_eq(
		op.get_stage(),
		&"commit"
	)
	var frame: GFExecutionBudget = GFExecutionBudget.new(
		{ "max_elapsed_msec": 5, "cancel_token": clock.source.get_token() },
		clock
	)
	# 两次预留检查后，最后一次读钟触发取消。
	clock.trigger = clock.reads + 3
	assert_eq(
		op.step(frame),
		&"cancelled"
	)
	assert_eq(
		frame.get_violation_reason(),
		&"cancelled"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)


func test_snapshot_pause_settles_frame_cancellation_before_replacing_the_budget() -> void:
	for expire: bool in [false, true]:
		for trigger: int in [
			2,
			3,
			4,
			5,
		]:
			var clock: SnapshotExitClock = SnapshotExitClock.new()
			clock.trigger = trigger
			clock.expire = expire
			var cmd: GFUndoableCommand = GFUndoableCommand.new()
			var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
			var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive("new"))
			var frame: GFExecutionBudget = GFExecutionBudget.new(
				{
					"max_steps": 1,
					"max_elapsed_msec": 5,
					"cancel_token": clock.source.get_token(),
				},
				clock
			)
			var cancelled: bool = trigger <= 4
			assert_eq(
				op.step(frame),
				&"cancelled" if cancelled else &"pending"
			)
			assert_eq(
				clock.source.is_cancel_requested(),
				cancelled
			)
			var _late: bool = clock.source.cancel()
			assert_eq(
				op.step(GFExecutionBudget.new({ "max_steps": 100 })),
				&"cancelled" if cancelled else &"succeeded"
			)
			assert_eq(
				str(cmd.get_snapshot()),
				"old" if cancelled else "new"
			)
			var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
			history.init()
			history.record(cmd)
			assert_eq(
				history.can_undo(),
				not cancelled
			)
			history.dispose()


class ReentrantFrameView extends GFCancellationView:
	var other: GFCancellationSource
	var before_cancel: Callable
	var polls: int = 0
	var trigger: int = 0

	func is_cancel_requested() -> bool:
		polls += 1
		if polls == trigger:
			if before_cancel.is_valid():
				before_cancel.call()
			var _cancelled: bool = other.cancel()
		return false


	func get_cancel_reason() -> StringName:
		return &""


	func get_cancel_requested_msec() -> int:
		return 0


func test_snapshot_commit_arbitrates_reentrant_cancellation_and_late_notifications() -> void:
	for detach: bool in [false, true]:
		for trigger: int in range(5):
			_check_snapshot_commit_cancel(trigger, detach)


func _check_snapshot_commit_cancel(trigger: int, detach: bool) -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _old: Dictionary = cmd.try_set_snapshot_blocking("old")
	var probe: ReentrantFrameView = ReentrantFrameView.new()
	probe.other = GFCancellationSource.new()
	probe.trigger = trigger
	var total: GFExecutionBudget = GFExecutionBudget.new().bind_cancel_token(probe.other.get_token())
	if detach:
		var linked: int = probe.other.cancel_requested.connect(
			func(_reason: StringName, _metadata: Dictionary) -> void:
				var _unbound: GFExecutionBudget = total.bind_cancel_token(null),
			CONNECT_ONE_SHOT
		)
		assert_eq(linked, OK)
	var operation: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
		GFUndoSnapshotSource.take_exclusive("new"),
		total
	)
	for _step: int in range(16):
		if operation.get_stage() == &"commit":
			break
		var _advanced: StringName = operation.step(GFExecutionBudget.new({ "max_steps": 1 }))
	assert_eq(
		operation.get_stage(),
		&"commit"
	)
	var frame: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 1, "cancel_token": probe })
	var cancelled: bool = trigger in [
		1,
		2,
		3,
	]
	var expected: StringName = &"cancelled" if cancelled else &"succeeded"
	assert_eq(
		operation.step(frame),
		expected
	)
	assert_eq(
		probe.other.is_cancel_requested(),
		cancelled
	)
	assert_eq(
		total.get_violation_reason(),
		&"cancelled" if cancelled else &""
	)
	assert_eq(
		GFVariantData.get_option_bool(
			operation.get_result(),
			"ok"
		),
		not cancelled
	)
	var _late: bool = probe.other.cancel()
	assert_false(operation.cancel())
	assert_eq(
		operation.step(frame),
		expected
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old" if cancelled else "new"
	)
	assert_eq(
		probe.polls,
		2 if trigger in [1, 2] else 3
	)


func test_snapshot_rebinding_only_transfers_future_cancellation() -> void:
	for mode: String in [
		"detached",
		"replacement",
		"reset",
		"configure",
	]:
		var cmd: GFUndoableCommand = GFUndoableCommand.new()
		var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
		var first: GFCancellationSource = GFCancellationSource.new()
		var next: GFCancellationSource = GFCancellationSource.new()
		var total: GFExecutionBudget = GFExecutionBudget.new().bind_cancel_token(first.get_token())
		var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
			GFUndoSnapshotSource.take_exclusive("new"),
			total
		)
		assert_eq(
			op.step(GFExecutionBudget.new({ "max_steps": 1 })),
			&"pending"
		)
		if mode in ["detached", "replacement"]:
			total.cancel_token = next.get_token()
			assert_true(first.cancel())
			if mode == "replacement":
				assert_true(next.cancel())
		else:
			assert_true(first.cancel())
			if mode == "reset":
				total.cancel_token = null
				total.reset()
			else:
				var _reconfigured: GFExecutionBudget = total.configure({ "cancel_token": next.get_token() })
		var cancelled: bool = mode != "detached"
		assert_eq(
			op.step(GFExecutionBudget.new({ "max_steps": 100 })),
			&"cancelled" if cancelled else &"succeeded",
			mode
		)
		assert_eq(
			str(cmd.get_snapshot()),
			"old" if cancelled else "new",
			mode
		)
		assert_eq(
			total.get_violation_reason(),
			&"cancelled" if cancelled else &"",
			mode
		)
		total.cancel_token = null
		total.reset()
		var fresh: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
			GFUndoSnapshotSource.take_exclusive("fresh"),
			total
		)
		assert_eq(
			fresh.step(GFExecutionBudget.new({ "max_steps": 100 })),
			&"succeeded",
			mode
		)


func test_snapshot_final_poll_uses_the_current_binding_in_both_directions() -> void:
	for change_frame: bool in [false, true]:
		for cancel_new: bool in [false, true]:
			var cmd: GFUndoableCommand = GFUndoableCommand.new()
			var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
			var total: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 100 })
			var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
				GFUndoSnapshotSource.take_exclusive("new"),
				total
			)
			for _index: int in range(16):
				if op.get_stage() == &"commit":
					break
				var _step: StringName = op.step(GFExecutionBudget.new({ "max_steps": 1 }))
			assert_eq(
				op.get_stage(),
				&"commit"
			)
			var frame: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 1 })
			var watched: GFExecutionBudget = frame if change_frame else total
			var polling: GFExecutionBudget = total if change_frame else frame
			var first: GFCancellationSource = GFCancellationSource.new()
			var replacement: GFCancellationSource = GFCancellationSource.new()
			watched.cancel_token = first.get_token()
			var probe: ReentrantFrameView = ReentrantFrameView.new()
			probe.trigger = 4 if change_frame else 3
			probe.other = replacement if cancel_new else first
			probe.before_cancel = func() -> void:
				watched.cancel_token = replacement.get_token()
			polling.cancel_token = probe
			assert_eq(
				op.step(frame),
				&"cancelled" if cancel_new else &"succeeded"
			)
			assert_true(probe.other.is_cancel_requested())
			assert_eq(
				str(cmd.get_snapshot()),
				"old" if cancel_new else "new"
			)
			assert_eq(
				watched.get_violation_reason(),
				&"cancelled" if cancel_new else &""
			)


func test_snapshot_cancellation_is_terminal_at_every_checkpoint() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var cell: Dictionary = { "value": 42 }
	var _saved: Dictionary = cmd.try_set_snapshot_blocking([cell, cell])
	for phase: StringName in [
		&"before",
		&"preflight",
		&"index",
		&"copy",
		&"commit",
	]:
		var cancel: GFCancellationSource = GFCancellationSource.new()
		var total: GFExecutionBudget = GFExecutionBudget.new().bind_cancel_token(cancel.get_token())
		var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
			GFUndoSnapshotSource.take_exclusive(
				[
					{},
					{},
					{},
				]
			),
			total
		)
		if phase != &"before":
			for _index: int in 100:
				var _advance: StringName = op.step(GFExecutionBudget.new({ "max_steps": 1 }))
				if op.get_stage() == phase:
					break
			assert_eq(
				op.get_stage(),
				phase
			)
		var _cancelled: bool = cancel.cancel()
		assert_eq(
			op.step(GFExecutionBudget.new({ "max_steps": 500 })),
			&"cancelled"
		)
		var result: Dictionary = op.get_result()
		assert_eq(
			GFVariantData.get_option_string(result, "error_kind"),
			"execution_interrupted"
		)
		assert_eq(
			GFVariantData.get_option_bool(result, "counts_complete"),
			phase in [
				&"index",
				&"copy",
				&"commit",
			]
		)
		if phase == &"before":
			assert_eq(
				GFVariantData.get_option_int(result, "items"),
				0
			)
		elif phase == &"preflight":
			assert_eq(
				GFVariantData.get_option_int(result, "items"),
				1
			)
		var previous: Array = cmd.get_snapshot()
		assert_true(
			is_same(
				previous[0],
				previous[1]
			)
		)
		assert_eq(
			GFVariantData.as_dictionary(previous[0]),
			cell
		)
		assert_false(op.cancel())


func test_snapshot_reclaim_supersession_and_repeated_submission_never_replace_a_newer_edit() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var source: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(
		[
			{
				"cell": [1, 2],
			},
		]
	)
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(source)
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 3 })),
		&"pending"
	)
	_history.record(cmd)
	assert_false(_history.can_undo())
	var editable: Array = source.reclaim()
	var record: Dictionary = editable[0]
	var values: Array = record["cell"]
	values[0] = 9
	assert_eq(
		op.get_status(),
		&"failed"
	)
	assert_eq(
		GFVariantData.get_option_string(
			op.get_result(),
			"error_kind"
		),
		"source_changed"
	)
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 30 })),
		&"failed"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	_history.record(cmd)
	assert_false(_history.can_undo())
	var first: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive("first"))
	var second: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive("second"))
	assert_eq(
		GFVariantData.get_option_string(
			first.get_result(),
			"error_kind"
		),
		"superseded"
	)
	assert_eq(
		second.step(GFExecutionBudget.new({ "max_steps": 10 })),
		&"succeeded"
	)
	var _next: Dictionary = cmd.try_set_snapshot_blocking("latest")
	assert_eq(
		first.step(GFExecutionBudget.new({ "max_steps": 10 })),
		&"failed"
	)
	assert_eq(
		second.step(GFExecutionBudget.new({ "max_steps": 10 })),
		&"succeeded"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"latest"
	)
	assert_false(second.cancel())
	_history.record(cmd)
	assert_true(_history.can_undo())


func test_snapshot_fallback_requires_explicit_readiness_and_both_result_hooks() -> void:
	var blocked: DeltaCommand = DeltaCommand.new()
	blocked.confirm_delta = false
	var _blocked_result: Variant = await _history.execute_command(blocked)
	assert_eq(blocked.failure, "execution_interrupted")
	assert_false(_history.can_undo())

	var rejected: DeltaCommand = DeltaCommand.new()
	rejected.accept = false
	var _rejected_result: Variant = await _history.execute_command(rejected)
	assert_false(_history.can_undo())

	var cmd: DeltaCommand = DeltaCommand.new()
	var _executed: Variant = await _history.execute_command(cmd)
	assert_eq(cmd.failure, "execution_interrupted")
	assert_eq(cmd.value, 1)
	assert_true(_history.undo_last())
	assert_eq(cmd.value, 0)

	cmd.confirm_delta = false
	assert_false(_history.redo())
	assert_false(_history.can_redo())
	assert_false(_history.can_undo())
	cmd.confirm_delta = true
	cmd.mark_custom_undo_ready()
	cmd.accept = false
	assert_false(_history.redo())
	assert_true(_history.can_redo())
	cmd.accept = true
	assert_true(_history.redo())
	assert_eq(cmd.value, 1)
	assert_true(_history.undo_last())
	assert_eq(cmd.value, 0)
	assert_true(await _history.redo_async())
	assert_eq(cmd.value, 1)


func test_snapshot_fallback_revokes_pending_publish_and_resets_on_a_new_request() -> void:
	var cmd: DeltaCommand = DeltaCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var cancelled: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive("edit"))
	assert_true(cancelled.cancel())
	_history.record(cmd)
	assert_false(_history.can_undo())
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	cmd.mark_custom_undo_ready()
	assert_true(cmd.get_snapshot() == null)

	var operation: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive([1, 2]))
	assert_eq(
		operation.step(GFExecutionBudget.new({ "max_steps": 1 })),
		&"pending"
	)
	_history.record(cmd)
	assert_false(_history.can_undo())
	cmd.value = 1
	cmd.mark_custom_undo_ready()
	_history.record(cmd)
	assert_eq(_history.undo_count, 1)
	assert_eq(
		GFVariantData.get_option_string(
			operation.get_result(),
			"error_kind"
		),
		"superseded"
	)
	assert_eq(
		operation.step(GFExecutionBudget.new({ "max_steps": 100 })),
		&"failed"
	)
	assert_true(cmd.get_snapshot() == null)
	assert_true(_history.undo_last())
	assert_eq(cmd.value, 0)


func test_snapshot_step_deadline_is_distinct_from_total_budget_and_policy_is_required() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	for policy: GFExecutionBudget in [null, GFExecutionBudget.new()]:
		var invalid: Dictionary = cmd.try_set_snapshot(
			[1],
			policy
		)
		assert_eq(
			GFVariantData.get_option_string(invalid, "error_kind"),
			"invalid_policy"
		)
		assert_eq(
			GFVariantData.get_option_int(invalid, "items"),
			0
		)
	var total: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 6 })
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(
		GFUndoSnapshotSource.take_exclusive(
			[
				1,
				2,
				3,
			]
		),
		total
	)
	var frame: GFExecutionBudget = GFExecutionBudget.new(
		{ "max_elapsed_msec": 4 },
		SnapshotTickClock.new()
	)
	assert_eq(
		op.step(frame),
		&"pending"
	)
	assert_gt(
		total.get_steps(),
		0
	)
	assert_false(
		GFVariantData.get_option_bool(
			op.get_result(),
			"ok"
		)
	)
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 50 })),
		&"failed"
	)
	assert_eq(
		total.get_violation_reason(),
		&"step_limit_exceeded"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	var invalid_op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive([RID()]))
	assert_eq(
		invalid_op.step(GFExecutionBudget.new({ "max_steps": 50 })),
		&"failed"
	)
	assert_eq(
		invalid_op.get_result(),
		GFUndoableCommand.check_snapshot([RID()])
	)
	var stopped: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive([1]))
	assert_true(stopped.cancel())
	assert_eq(
		stopped.step(GFExecutionBudget.new({ "max_steps": 50 })),
		&"cancelled"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)


func test_snapshot_rejects_missing_children_on_resume_and_can_pause_inside_a_bucket() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var child: Array = [1, 2]
	var invalid: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive([child]))
	assert_eq(
		invalid.step(GFExecutionBudget.new({ "max_steps": 2 })),
		&"pending"
	)
	# 故意违反独占约定，检查恢复时发现失效下标能安全失败。
	child.clear()
	assert_eq(
		invalid.step(GFExecutionBudget.new({ "max_steps": 20 })),
		&"failed"
	)
	assert_eq(
		GFVariantData.get_option_string(
			invalid.get_result(),
			"error_kind"
		),
		"source_changed"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)
	var data: Array = []
	for _i: int in 80:
		data.append({})
	data.append(data[73])
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(data))
	var longest: int = 0
	for _i: int in 500:
		var budget: GFExecutionBudget = GFExecutionBudget.new({ "max_steps": 11 })
		var status: StringName = op.step(budget)
		longest = maxi(
			longest,
			budget.get_steps()
		)
		if status != &"pending":
			break
	assert_eq(
		op.get_status(),
		&"succeeded"
	)
	assert_lte(longest, 11)
	var output: Array = cmd.get_snapshot()
	assert_true(
		is_same(
			output[-1],
			output[73]
		)
	)
	assert_false(
		is_same(
			output[-1],
			output[74]
		)
	)


func test_snapshot_validates_the_entire_key_before_hashing_it() -> void:
	var candidate: Dictionary = {}
	candidate[candidate] = 1
	_assert_snapshot_key_rejected(
		candidate,
		"$[0].key",
		2
	)
	candidate.clear()

	var key: Array = []
	candidate[key] = 1
	key.append(key)
	_assert_snapshot_key_rejected(
		candidate,
		"$[0].key[0]",
		3
	)
	key.clear()
	candidate.clear()


func test_snapshot_all_packed_keys_use_the_same_preflight_and_write_diagnostics() -> void:
	for pair: Array in [
		[
			PackedByteArray([1]),
			PackedByteArray([2]),
		],
		[
			PackedInt32Array([1]),
			PackedInt32Array([2]),
		],
		[
			PackedInt64Array([1]),
			PackedInt64Array([2]),
		],
		[
			PackedFloat32Array([1.0]),
			PackedFloat32Array([2.0]),
		],
		[
			PackedFloat64Array([1.0]),
			PackedFloat64Array([2.0]),
		],
		[
			PackedStringArray(["x"]),
			PackedStringArray(["y"]),
		],
		[
			PackedVector2Array([Vector2.ONE]),
			PackedVector2Array([Vector2.ZERO]),
		],
		[
			PackedVector3Array([Vector3.ONE]),
			PackedVector3Array([Vector3.ZERO]),
		],
		[
			PackedVector4Array([Vector4.ONE]),
			PackedVector4Array([Vector4.ZERO]),
		],
		[
			PackedColorArray([Color.WHITE]),
			PackedColorArray([Color.BLACK]),
		],
	]:
		var left: Variant = pair[0]
		var right: Variant = pair[1]
		var entries: Dictionary = { left: "first", right: "second" }
		var initial: Dictionary = GFUndoableCommand.check_snapshot(entries)
		assert_true(GFVariantData.get_option_bool(initial, "ok"))
		right[0] = left[0]
		_assert_snapshot_key_rejected(
			entries,
			"$[1].key",
			4,
			"duplicate_key"
		)


func test_snapshot_rejects_collapsed_keys_before_recording_aliases() -> void:
	var first: Array = [1]
	var second: Array = [2]
	var x: Array = [73]
	var y: Array = [84]
	var entries: Dictionary = { first: x, second: y }
	var data: Array = [
		entries,
		x,
		y,
		x,
	]
	var command: GFUndoableCommand = GFUndoableCommand.new()
	assert_true(
		GFVariantData.get_option_bool(
			command.try_set_snapshot_blocking(data),
			"ok"
		)
	)
	second[0] = 1
	_assert_snapshot_key_rejected(
		data,
		"$[0][1].key",
		8,
		"duplicate_key"
	)
	var original: Array = command.get_snapshot()
	assert_true(
		is_same(
			original[1],
			original[3]
		)
	)
	assert_eq(
		GFVariantData.as_array(original[2]),
		[84]
	)
	var left: Dictionary = { "id": 1 }
	var right: Dictionary = { "id": 2 }
	var keyed: Dictionary = { left: x, right: x }
	right["id"] = 1
	_assert_snapshot_key_rejected(
		keyed,
		"$[1].key",
		9,
		"duplicate_key"
	)


func test_snapshot_container_keys_bound_comparison_before_hashing() -> void:
	var key: Array = [1]
	var same_value: Array = [1]
	for _i: int in 49:
		key = [key]
		same_value = [same_value]
	var command: GFUndoableCommand = GFUndoableCommand.new()
	var data: Dictionary = { key: key }
	assert_true(
		GFVariantData.get_option_bool(
			command.try_set_snapshot_blocking(data),
			"ok"
		)
	)
	var restored: Dictionary = command.get_snapshot()
	assert_true(restored.has(same_value))
	assert_true(
		is_same(
			restored.keys()[0],
			restored.get(same_value)
		)
	)
	var deep: Array = []
	var invalid: Dictionary = { deep: 1 }
	var tail: Array = deep
	for _i: int in 101:
		var child: Array = []
		tail.append(child)
		tail = child
	_assert_snapshot_key_rejected(
		invalid,
		"$[0].key" + "[0]".repeat(50),
		52,
		"limit_exceeded"
	)
	var nested: Dictionary = { "inside": key }
	var report: Dictionary = GFUndoableCommand.check_snapshot({ nested: 2 })
	assert_eq(
		GFVariantData.get_option_string(report, "limit_kind"),
		"max_key_depth"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "limit"),
		50
	)
	assert_eq(
		GFVariantData.get_option_int(report, "observed"),
		51
	)


func _assert_snapshot_key_rejected(
	candidate: Variant,
	path: String,
	items: int,
	kind: String = "cycle"
) -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var report: Dictionary = GFUndoableCommand.check_snapshot(candidate)
	assert_false(GFVariantData.get_option_bool(report, "ok"))
	assert_false(GFVariantData.get_option_bool(report, "counts_complete"))
	assert_eq(
		GFVariantData.get_option_string(report, "error_kind"),
		kind
	)
	assert_eq(
		GFVariantData.get_option_string(report, "error_path"),
		path
	)
	assert_eq(
		GFVariantData.get_option_int(report, "items"),
		items
	)
	assert_eq(
		cmd.try_set_snapshot(
			candidate,
			GFExecutionBudget.new({ "max_steps": 512 })
		),
		report
	)
	assert_eq(
		cmd.try_set_snapshot_blocking(candidate),
		report
	)
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(candidate))
	for _i: int in 512:
		if op.step(GFExecutionBudget.new({ "max_steps": 1 })) != &"pending":
			break
	assert_eq(
		op.get_status(),
		&"failed"
	)
	assert_eq(
		op.get_result(),
		report
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)


func test_snapshot_detects_key_replacement_before_reading_the_value() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var _saved: Dictionary = cmd.try_set_snapshot_blocking("old")
	var data: Dictionary = { "before": 1 }
	var op: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(data))
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 2 })),
		&"pending"
	)
	# 故意违反独占约定，键被替换但字典大小不变。
	data.clear()
	data["after"] = 2
	assert_eq(
		op.step(GFExecutionBudget.new({ "max_steps": 20 })),
		&"failed"
	)
	assert_eq(
		GFVariantData.get_option_string(
			op.get_result(),
			"error_kind"
		),
		"source_changed"
	)
	assert_eq(
		str(cmd.get_snapshot()),
		"old"
	)


func test_snapshot_counts_shared_values_per_occurrence_and_rejects_only_active_cycles() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var shared: Array = [7]
	var data: Array = [shared, shared]
	var report: Dictionary = GFUndoableCommand.check_snapshot(data)
	assert_eq(
		GFVariantData.get_option_int(report, "items"),
		5
	)
	assert_eq(
		report,
		cmd.try_set_snapshot_blocking(data)
	)
	var copy: Array = cmd.get_snapshot()
	assert_true(
		is_same(
			copy[0],
			copy[1]
		)
	)
	var first: Array = copy[0]
	first.append(8)
	assert_eq(
		GFVariantData.as_array(copy[1]),
		[7, 8]
	)
	assert_eq(
		GFVariantData.as_array(cmd.get_snapshot()),
		[
			[7],
			[7],
		]
	)
	shared.append(data)
	var cyclic: Dictionary = GFUndoableCommand.check_snapshot(data)
	assert_eq(
		GFVariantData.get_option_string(cyclic, "error_kind"),
		"cycle"
	)
	assert_eq(
		GFVariantData.get_option_string(cyclic, "error_path"),
		"$[0][1]"
	)
	assert_eq(
		cmd.try_set_snapshot_blocking(data),
		cyclic
	)
	shared.clear()
	assert_eq(
		GFVariantData.as_array(cmd.get_snapshot()),
		[
			[7],
			[7],
		]
	)


func test_snapshot_readback_isolates_packed_roots_nested_values_keys_and_history() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var packed: PackedInt32Array = PackedInt32Array([7])
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking(packed),
			"ok"
		)
	)
	var direct: PackedInt32Array = cmd.get_snapshot()
	direct[0] = 99
	packed[0] = 8
	var retained: PackedInt32Array = cmd.get_snapshot()
	assert_eq(
		retained[0],
		7
	)
	var values: Array[PackedInt32Array] = [packed]
	var key: Array = ["key"]
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking({ key: values }),
			"ok"
		)
	)
	var first: Dictionary = cmd.get_snapshot()
	var copy: Array[PackedInt32Array] = first[key]
	var read_key: Array = first.keys()[0]
	copy[0][0] = 42
	_history.record(cmd)
	var exported: Array[Dictionary] = _history.serialize_history(null)["data"]
	var serialized: Dictionary = exported[0]["snapshot"]
	var saved: Array[PackedInt32Array] = serialized[key]
	saved[0][0] = 51
	var second: Dictionary = cmd.get_snapshot()
	var original: Array[PackedInt32Array] = second[key]
	assert_eq(
		original[0][0],
		8
	)
	assert_false(
		is_same(
			read_key,
			second.keys()[0]
		)
	)
	assert_true(original.is_same_typed(values))


func test_snapshot_reads_the_entire_admitted_tree_after_a_rejected_write() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	for use_arrays: bool in [true, false]:
		var value: Variant = PackedInt32Array([17])
		for _index: int in 128:
			if use_arrays:
				value = [value]
			else:
				value = { "key": value }
		assert_true(
			GFVariantData.get_option_bool(
				cmd.try_set_snapshot_blocking(value),
				"ok"
			)
		)
		assert_false(
			GFVariantData.get_option_bool(
				cmd.try_set_snapshot_blocking(RID()),
				"ok"
			)
		)
		for _read: int in 2:
			var leaf: Variant = cmd.get_snapshot()
			for _index: int in 128:
				if use_arrays:
					var current: Array = leaf
					if current.size() != 1:
						fail_test("快照读回时截断了数组。")
						return
					leaf = current[0]
				else:
					var current: Dictionary = leaf
					if not current.has("key"):
						fail_test("快照读回时截断了字典。")
						return
					leaf = current["key"]
			var packed: PackedInt32Array = leaf
			assert_eq(
				packed[0],
				17
			)
			packed[0] = 9


func test_snapshot_reports_first_error_and_inclusive_depth() -> void:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var nested: Array = []
	for _index: int in 128:
		nested = [nested]
	assert_true(
		GFVariantData.get_option_bool(
			cmd.try_set_snapshot_blocking(nested),
			"ok"
		)
	)
	var rejected: Dictionary = GFUndoableCommand.check_snapshot([nested])
	assert_eq(
		GFVariantData.get_option_string(rejected, "limit_kind"),
		"max_depth"
	)
	assert_eq(
		GFVariantData.get_option_int(rejected, "observed"),
		129
	)
	assert_eq(
		rejected,
		cmd.try_set_snapshot_blocking([nested])
	)
	var objects: Array[Node] = []
	var keys: Dictionary[Node, int] = {}
	for invalid: Variant in [
		objects,
		keys,
		cmd,
		Callable(),
		Signal(),
		RID(),
	]:
		var candidate: Dictionary = {
			"first": invalid,
			"later": [nested],
		}
		var report: Dictionary = GFUndoableCommand.check_snapshot(candidate)
		assert_eq(
			GFVariantData.get_option_string(report, "error_kind"),
			"unsupported_type"
		)
		assert_eq(
			GFVariantData.get_option_string(report, "error_path"),
			"$[0].value"
		)
		assert_eq(
			GFVariantData.get_option_int(report, "items"),
			3
		)
		assert_eq(
			report,
			cmd.try_set_snapshot_blocking(candidate)
		)


func _assert_same_history(
	actual: Array[GFUndoableCommand],
	expected: Array[GFUndoableCommand],
	message: String
) -> void:
	assert_eq(
		actual.size(),
		expected.size(),
		"%s（数量）" % message
	)
	if actual.size() != expected.size():
		return
	for index: int in range(expected.size()):
		assert_same(
			actual[index],
			expected[index],
			"%s（索引 %d）"
			% [message, index]
		)


func _assert_history_identity(
	undo_expected: Array[GFUndoableCommand],
	redo_expected: Array[GFUndoableCommand],
	context: String
) -> void:
	_assert_same_history(
		_history.get_undo_history(),
		undo_expected,
		"%s不得改变撤销栈" % context
	)
	_assert_same_history(
		_history.get_redo_history(),
		redo_expected,
		"%s不得改变重做栈" % context
	)


func _assert_same_history_ids(
	actual: Array[int],
	expected: Array[GFUndoableCommand],
	message: String
) -> void:
	assert_eq(
		actual.size(),
		expected.size(),
		"%s（数量）" % message
	)
	if actual.size() != expected.size():
		return
	for index: int in range(expected.size()):
		assert_eq(
			actual[index],
			expected[index].get_instance_id(),
			"%s（索引 %d）"
			% [message, index]
		)


# --- 内部类 ---

class CounterState:
	var value: int = 0

	func _init(initial_value: int = 0) -> void:
		value = initial_value


class CounterCommand:
	extends GFUndoableCommand

	var _counter: CounterState

	func _init(counter: CounterState) -> void:
		_counter = counter


	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		var _snapshot_saved: bool = try_set_snapshot_blocking(_counter.value)["ok"]
		_counter.value += 1
		return null


	func undo(context: GFUndoableCommand.HistoryContext) -> Variant:
		_counter.value = GFVariantData.to_int(context.get_snapshot())
		return null


class DeltaCommand:
	extends GFUndoableCommand

	var value: int = 0
	var before: int = 0
	var confirm_delta: bool = true
	var accept: bool = true
	var failure: String = ""

	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		var report: Dictionary = try_set_snapshot(
			[value],
			GFExecutionBudget.new({ "max_steps": 1 })
		)
		failure = GFVariantData.get_option_string(report, "error_kind")
		before = value
		if confirm_delta and accept:
			value += 1
		return true


	func should_record(_execute_result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
		if confirm_delta:
			mark_custom_undo_ready()
		return accept


	func is_redo_successful(execute_result: Variant, context: GFUndoableCommand.HistoryContext) -> bool:
		return should_record(execute_result, context)


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		value = before
		return true


class InjectedDeltaCommand:
	extends DeltaCommand

	func inject_dependencies(architecture: GFArchitecture) -> void:
		super.inject_dependencies(architecture)
		before = 0
		value = 1
		mark_custom_undo_ready()


class AsyncCounterCommand:
	extends GFUndoableCommand

	var ticket: Completion
	var undo_hook_called: bool = false
	var redo_hook_called: bool = false
	var observed_undo_payload: Variant = "not_called"
	var observed_redo_payload: Variant = "not_called"
	var _counter: CounterState
	var _execute_value: int
	var _undo_value: int

	func _init(
		counter: CounterState,
		execute_value: int,
		undo_value: int
	) -> void:
		_counter = counter
		_execute_value = execute_value
		_undo_value = undo_value


	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		call_deferred("_finish_execute")
		ticket = Completion.new()
		return ticket.completed


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		call_deferred("_finish_undo")
		ticket = Completion.new()
		return ticket.completed


	func is_undo_successful(undo_result: Variant, context: GFUndoableCommand.HistoryContext) -> bool:
		undo_hook_called = true
		observed_undo_payload = undo_result
		return super.is_undo_successful(undo_result, context)


	func is_redo_successful(execute_result: Variant, context: GFUndoableCommand.HistoryContext) -> bool:
		redo_hook_called = true
		observed_redo_payload = execute_result
		return super.is_redo_successful(execute_result, context)


	func _finish_execute() -> void:
		_counter.value = _execute_value
		var _sent: bool = ticket.finish()


	func _finish_undo() -> void:
		_counter.value = _undo_value
		var _sent: bool = ticket.finish()


class ManualAsyncCommand:
	extends GFUndoableCommand

	var ticket: Completion
	var undo_called: bool = false
	var execute_count: int = 0

	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		execute_count += 1
		ticket = Completion.new()
		return ticket.completed


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		undo_called = true
		ticket = Completion.new()
		return ticket.completed


	func complete() -> void:
		var _sent: bool = ticket.finish()


class AsyncUndoOutcomeCommand:
	extends GFUndoableCommand

	var ticket: Completion
	var observed_payload: Variant = null
	var hook_saw_async_lock: bool = false
	var dispose_in_hook: bool = false
	var replacement_after_dispose: GFUndoableCommand = null
	var _history_ref: WeakRef
	var _undo_success: bool

	func _init(history: GFCommandHistoryUtility, undo_success: bool) -> void:
		_history_ref = weakref(history)
		_undo_success = undo_success


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		call_deferred("_finish_undo")
		ticket = Completion.new()
		return ticket.completed


	func is_undo_successful(undo_result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
		observed_payload = undo_result
		var history_value: Variant = _history_ref.get_ref()
		var history: GFCommandHistoryUtility = null
		if history_value is GFCommandHistoryUtility:
			history = history_value
		hook_saw_async_lock = history != null and history.is_processing_async
		if dispose_in_hook and history != null:
			history.dispose()
			if replacement_after_dispose != null:
				history.record(replacement_after_dispose)
		return GFVariantData.to_bool(undo_result, false)


	func _finish_undo() -> void:
		var _sent: bool = ticket.finish(_undo_success)


class AsyncRedoOutcomeCommand:
	extends GFUndoableCommand

	var ticket: Completion
	var observed_payload: Variant = null
	var hook_saw_async_lock: bool = false
	var _history_ref: WeakRef
	var _redo_success: bool
	var _reason: String

	func _init(
		history: GFCommandHistoryUtility,
		redo_success: bool,
		reason: String
	) -> void:
		_history_ref = weakref(history)
		_redo_success = redo_success
		_reason = reason


	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		call_deferred("_finish_redo")
		ticket = Completion.new()
		return ticket.completed


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		return true


	func is_redo_successful(execute_result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
		observed_payload = execute_result
		var history_value: Variant = _history_ref.get_ref()
		var history: GFCommandHistoryUtility = null
		if history_value is GFCommandHistoryUtility:
			history = history_value
		hook_saw_async_lock = history != null and history.is_processing_async
		if not (execute_result is Array):
			return false
		var payload: Array = execute_result
		return not payload.is_empty() and GFVariantData.to_bool(
			payload[0],
			false
		)


	func _finish_redo() -> void:
		var _sent: bool = ticket.finish([_redo_success, _reason])


class ReentrantUndoOutcomeCommand:
	extends GFUndoableCommand

	var reentrant_undo_result: bool = true
	var nested_execute_result: Variant = "not_called"
	var nested_execute_count: int = -1
	var nested_record_command: GFUndoableCommand = null
	var observed_max_history_size: int = -1
	var observed_undo_history_ids: Array[int] = []
	var observed_redo_history_ids: Array[int] = []
	var observed_serialized_history: Dictionary = {}
	var _history_ref: WeakRef

	func _init(history: GFCommandHistoryUtility) -> void:
		_history_ref = weakref(history)
		nested_record_command = CounterCommand.new(CounterState.new())


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		return false


	func is_undo_successful(_undo_result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
		var history_value: Variant = _history_ref.get_ref()
		var history: GFCommandHistoryUtility = null
		if history_value is GFCommandHistoryUtility:
			history = history_value
		if history != null:
			observed_undo_history_ids = _history_instance_ids(history.get_undo_history())
			observed_redo_history_ids = _history_instance_ids(history.get_redo_history())
			observed_serialized_history = history.serialize_full_history(null)["data"]
			history.record(nested_record_command)
			var nested_counter: CounterState = CounterState.new()
			var nested_execute_command: CounterCommand = CounterCommand.new(nested_counter)
			nested_execute_result = history.call("execute_command", nested_execute_command)
			nested_execute_count = nested_counter.value
			history.max_history_size = history.max_history_size + 1
			observed_max_history_size = history.max_history_size
			history.clear()
			reentrant_undo_result = history.undo_last()
		return false


	static func _history_instance_ids(history: Array[GFUndoableCommand]) -> Array[int]:
		var instance_ids: Array[int] = []
		for command: GFUndoableCommand in history:
			instance_ids.append(command.get_instance_id())
		return instance_ids


class InjectedHistoryCommand:
	extends GFUndoableCommand

	var injected_architecture: GFArchitecture = null

	func inject_dependencies(architecture: GFArchitecture) -> void:
		super.inject_dependencies(architecture)
		injected_architecture = architecture


class ConditionalRecordCommand:
	extends GFUndoableCommand

	var should_store: bool = true
	var execute_count: int = 0

	func _init(p_should_store: bool) -> void:
		should_store = p_should_store


	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		execute_count += 1
		return execute_count


	func should_record(_execute_result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
		return should_store


class ConditionalOutcomeCommand:
	extends GFUndoableCommand

	var undo_success: bool = true
	var redo_success: bool = true

	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		return redo_success


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		return undo_success


	func is_undo_successful(undo_result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
		return GFVariantData.to_bool(undo_result, false)


	func is_redo_successful(execute_result: Variant, _context: GFUndoableCommand.HistoryContext) -> bool:
		return GFVariantData.to_bool(execute_result, false)


func test_history_button_binding_tracks_changes_and_exits() -> void:
	var left: Button = Button.new()
	var right: Button = Button.new()
	add_child_autofree(left)
	add_child_autofree(right)
	var token: GFLifetimeSubscription = _history.bind_history_buttons(left, right)
	assert_true(left.disabled and right.disabled)
	assert_null(_history.bind_history_buttons(left, right))
	var counter: CounterState = CounterState.new()
	var command: CounterCommand = CounterCommand.new(counter)
	command.execute()
	_history.record(command)
	assert_false(left.disabled)
	left.pressed.emit()
	assert_eq(counter.value, 0)
	assert_false(right.disabled)
	right.pressed.emit()
	assert_eq(counter.value, 1)
	right.get_parent().remove_child(right)
	assert_false(token.is_active())
	left.pressed.emit()
	assert_eq(counter.value, 1)
