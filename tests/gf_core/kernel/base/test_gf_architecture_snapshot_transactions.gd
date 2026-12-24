## 验证 GFArchitecture 快照捕获与恢复的事务边界。
extends GutTest


# --- 常量 ---

const GF_ASYNC_CALL_SCRIPT = preload("res://addons/gf/kernel/core/gf_async_call.gd")


# --- 测试用例 ---

class InvalidHistoryProtocol extends RefCounted:
	var calls: int = 0

	func get_global_history_state() -> Dictionary:
		return { "busy": false, "revision": 0 }


	func serialize_full_history(_budget: GFExecutionBudget, _extra: int) -> Dictionary:
		calls += 1
		return { "ok": true, "data": {} }


class HistoryReceiptStore extends RefCounted:
	var receipt: Dictionary = {}
	var calls: int = 0

	func get_global_history_state() -> Dictionary:
		return { "busy": false, "revision": 0 }


	func serialize_full_history(_budget: GFExecutionBudget) -> Dictionary:
		calls += 1
		if calls == 1:
			return {
				"ok": true,
				"data": { "undo": [], "redo": [] },
			}
		return receipt


func test_history_contract_rejects_wrong_arity_and_malformed_stability_receipts() -> void:
	var invalid: InvalidHistoryProtocol = InvalidHistoryProtocol.new()
	var architecture: GFArchitecture = GFArchitecture.new()
	assert_true(architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, invalid))
	var rejected: Dictionary = architecture.get_global_snapshot()
	assert_false(GFVariantData.get_option_bool(rejected, "ok"))
	assert_eq(invalid.calls, 0)
	architecture.dispose()
	for receipt: Dictionary in [
		{},
		{ "ok": true },
		{
			"ok": false,
			"data": { "undo": [], "redo": [] },
		},
		{
			"ok": 1,
			"data": { "undo": [], "redo": [] },
		},
	]:
		var store: HistoryReceiptStore = HistoryReceiptStore.new()
		store.receipt = receipt
		var current: GFArchitecture = GFArchitecture.new()
		assert_true(current.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, store))
		var result: Dictionary = current.get_global_snapshot()
		assert_eq(store.calls, 2)
		assert_false(GFVariantData.get_option_bool(result, "ok"))
		assert_false(result.has("snapshot"))
		current.dispose()


class OversizedCommand extends GFUndoableCommand:
	var payload: Array = []

	func serialize(_context: GFUndoableCommand.HistoryContext) -> Dictionary:
		return { "data": payload }


func test_history_entry_failure_reaches_global_capture_and_both_rollback_baselines() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	history.init()
	assert_true(await architecture.register_utility_instance(history))
	var cmd: OversizedCommand = OversizedCommand.new()
	history.record(cmd)
	var saved: Dictionary = architecture.get_global_snapshot()
	assert_true(GFVariantData.get_option_bool(saved, "ok"))
	var builder: Callable = func(_entry: Dictionary) -> GFUndoableCommand:
		return OversizedCommand.new()
	var _sized: int = cmd.payload.resize(17)
	cmd.payload.fill("x".repeat(1024 * 1024))
	var message: String = "[GFCommandHistoryUtility][command_history_utility.history_entry_invalid] History entry capture failed: limit_exceeded at $[0].value[15]."
	for full: bool in [false, true]:
		var result: Dictionary = history.serialize_full_history(null) if full else history.serialize_history(null)
		assert_push_error(message)
		assert_false(GFVariantData.get_option_bool(result, "ok"))
		assert_false(result.has("data"))
		assert_eq(
			GFVariantData.get_option_string(result, "stack"),
			"undo"
		)
		assert_eq(
			GFVariantData.get_option_int(result, "index"),
			0
		)
		assert_eq(
			GFVariantData.get_option_string(result, "error_kind"),
			"limit_exceeded"
		)
	for use_async: bool in [false, true]:
		var capture: Dictionary = (await architecture.get_global_snapshot_async({}) if use_async else architecture.get_global_snapshot())
		assert_push_error(message)
		assert_false(GFVariantData.get_option_bool(capture, "ok"))
		assert_false(capture.has("snapshot"))
		assert_string_contains(
			GFVariantData.get_option_string(capture, "error"),
			"limit_exceeded"
		)
		var restored: Dictionary = (
			await architecture.restore_global_snapshot_async(
				GFVariantData.get_option_dictionary(saved, "snapshot"),
				builder,
				{}
			)
			if use_async else architecture.restore_global_snapshot(
				GFVariantData.get_option_dictionary(saved, "snapshot"),
				builder
			)
		)
		assert_push_error(message)
		assert_false(GFVariantData.get_option_bool(restored, "ok"))
		assert_eq(
			GFVariantData.get_option_string_name(restored, "phase"),
			&"validate"
		)
		assert_eq(
			history.get_undo_history(),
			[cmd]
		)
	architecture.dispose()


func test_global_restore_does_not_infer_success_from_an_unchanged_readback() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	history.init()
	assert_true(await architecture.register_utility_instance(history))
	history.record(GFUndoableCommand.new())
	var saved: Dictionary = architecture.get_global_snapshot()
	var calls: Array[int] = [0]
	var builder: Callable = func(_entry: Dictionary) -> GFUndoableCommand:
		calls[0] += 1
		return null if calls[0] == 1 else GFUndoableCommand.new()
	var restored: Dictionary = architecture.restore_global_snapshot(
		GFVariantData.get_option_dictionary(saved, "snapshot"),
		builder
	)
	assert_push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] deserialize_full_history failed: builder did not return a GFUndoableCommand.")
	assert_false(GFVariantData.get_option_bool(restored, "ok"))
	assert_true(GFVariantData.get_option_bool(restored, "rolled_back"))
	assert_true(GFVariantData.get_option_string(restored, "error").contains("builder_result_invalid at undo[0]"))
	assert_eq(
		calls[0],
		1
	)
	architecture.dispose()


func test_global_history_rollback_preserves_live_graphs_before_and_after_commit() -> void:
	for use_async: bool in [false, true]:
		for failure: String in [
			"malformed",
			"builder",
			"readback",
			"changed",
		]:
			await _assert_history_rollback(use_async, failure)


func _assert_history_rollback(use_async: bool, failure: String) -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	history.init()
	assert_true(await architecture.register_utility_instance(history))
	var original: Array[GFUndoableCommand] = [GFUndoableCommand.new(), GFUndoableCommand.new()]
	for cmd: GFUndoableCommand in original:
		var shared: Dictionary = { "hp": 25 }
		var capture: Dictionary = cmd.try_set_snapshot_blocking(
			[
				shared,
				shared,
				shared.duplicate(),
				shared.duplicate(),
			]
		)
		assert_true(GFVariantData.get_option_bool(capture, "ok"))
		history.record(cmd)
	assert_true(history.undo_last())
	var data: Dictionary = GFVariantData.get_option_dictionary(
		architecture.get_global_snapshot(),
		"snapshot"
	)
	var target: Dictionary = {
		"undo": [
			{ "snapshot": "requested" },
		],
		"redo": [],
	}
	if failure == "malformed":
		target["undo"] = "bad"
	data["command_history"] = target
	var calls: Array[int] = [0]
	var builder: Callable = func(_entry: Dictionary) -> GFUndoableCommand:
		calls[0] += 1
		if failure == "changed":
			# 有外部持有者把共享图换成值相同的独立图。此时不允许声明已恢复原图。
			var equal: Array = original[0].get_snapshot()
			var _changed: Dictionary = original[0].try_set_snapshot_blocking(equal.duplicate(true))
		if failure != "readback":
			return null
		var different: GFUndoableCommand = GFUndoableCommand.new()
		var _wrong: Dictionary = different.try_set_snapshot_blocking("different")
		return different
	var result: Dictionary = (
		await architecture.restore_global_snapshot_async(
			data,
			builder,
			{}
		)
		if use_async else architecture.restore_global_snapshot(data, builder)
	)
	if failure == "malformed":
		assert_eq(
			GFVariantData.get_option_string_name(result, "phase"),
			&"validate"
		)
	elif failure != "readback":
		assert_push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] deserialize_full_history failed: builder did not return a GFUndoableCommand.")
	assert_eq(
		calls[0],
		0 if failure == "malformed" else 1
	)
	assert_false(GFVariantData.get_option_bool(result, "ok"))
	assert_eq(
		GFVariantData.get_option_bool(result, "rolled_back"),
		failure not in ["changed", "malformed"]
	)
	assert_eq(
		history.get_undo_history(),
		[original[0]]
	)
	assert_eq(
		history.get_redo_history(),
		[original[1]]
	)
	for cmd: GFUndoableCommand in [history.get_undo_history()[0], history.get_redo_history()[0]]:
		var graph: Array = cmd.get_snapshot()
		graph[0]["hp"] = 0
		graph[2]["hp"] = 5
		assert_eq(
			GFVariantData.get_option_int(
				GFVariantData.as_dictionary(graph[1]),
				"hp"
			),
			25 if failure == "changed" and cmd == original[0] else 0
		)
		assert_eq(
			GFVariantData.get_option_int(
				GFVariantData.as_dictionary(graph[3]),
				"hp"
			),
			25
		)
	architecture.dispose()


func test_global_restore_requires_a_live_checkpoint_before_applying_models_but_capture_does_not() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: PassiveHistoryStore = PassiveHistoryStore.new()
	var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	model.value = 10
	assert_true(await architecture.register_model_instance(model))
	assert_true(architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, history))
	var saved: Dictionary = architecture.get_global_snapshot()
	assert_true(GFVariantData.get_option_bool(saved, "ok"))
	var data: Dictionary = GFVariantData.get_option_dictionary(saved, "snapshot")
	assert_true(data.has("command_history"))
	data["models"] = {
		"concurrent_restore_first_model": { "value": 100 },
	}
	var builder: Callable = func(_entry: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()
	for use_async: bool in [false, true]:
		var result: Dictionary = (
			await architecture.restore_global_snapshot_async(
				data,
				builder,
				{}
			)
			if use_async else architecture.restore_global_snapshot(data, builder)
		)
		assert_false(GFVariantData.get_option_bool(result, "ok"))
		assert_eq(
			GFVariantData.get_option_string_name(result, "phase"),
			&"validate"
		)
		assert_eq(model.value, 10)
		assert_eq(history.deserialize_calls, 0)
	architecture.dispose()


func test_global_restore_rejects_invalid_checkpoints_and_verifies_rollback_identity() -> void:
	for mode: String in [
		"arity",
		"invalid_result",
		"value_only",
		"rejected",
	]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var history: InvalidCheckpointHistory = InvalidCheckpointHistory.new()
		history.mode = mode
		assert_true(await architecture.register_utility_instance(history))
		var data: Dictionary = GFVariantData.get_option_dictionary(
			architecture.get_global_snapshot(),
			"snapshot"
		)
		data["command_history"] = {
			"undo": [
				{ "id": "target" },
			],
			"redo": [],
		}
		var builder: Callable = func(_entry: Dictionary) -> GFUndoableCommand:
			return GFUndoableCommand.new()
		var result: Dictionary = architecture.restore_global_snapshot(data, builder)
		assert_false(GFVariantData.get_option_bool(result, "ok"))
		assert_false(GFVariantData.get_option_bool(result, "rolled_back"))
		var invalid: bool = mode in ["arity", "invalid_result"]
		assert_eq(
			GFVariantData.get_option_string_name(result, "phase"),
			&"validate" if invalid else &"commit"
		)
		assert_eq(
			history.restore_calls,
			0 if invalid else 1
		)
		architecture.dispose()


class SideEffectCommand extends GFUndoableCommand:
	var calls: int = 0

	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		calls += 1
		return true


func test_history_checkpoint_detects_lost_redo_readiness_even_when_snapshot_values_do_not_change() -> void:
	for use_async: bool in [false, true]:
		for mode: String in [
			"failed",
			"pending",
			"cancelled",
			"control",
		]:
			var architecture: GFArchitecture = GFArchitecture.new()
			var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
			assert_true(await architecture.register_utility_instance(history))
			var cmd: SideEffectCommand = SideEffectCommand.new()
			var _saved: Dictionary = cmd.try_set_snapshot_blocking("before")
			history.record(cmd)
			assert_true(history.undo_last())
			var data: Dictionary = GFVariantData.get_option_dictionary(
				architecture.get_global_snapshot(),
				"snapshot"
			)
			var operations: Array[GFUndoSnapshotOperation] = []
			var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
				if mode == "failed":
					var _rejected: Dictionary = cmd.try_set_snapshot_blocking(self)
				elif mode != "control":
					var capture: GFUndoSnapshotOperation = cmd.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive("after"))
					operations.append(capture)
					if mode == "cancelled":
						assert_true(capture.cancel())
				return null
			var result: Dictionary = (
				await architecture.restore_global_snapshot_async(
					data,
					builder,
					{}
				)
				if use_async else architecture.restore_global_snapshot(data, builder)
			)
			assert_push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] deserialize_full_history failed: builder did not return a GFUndoableCommand.")
			assert_false(GFVariantData.get_option_bool(result, "ok"))
			assert_eq(
				GFVariantData.get_option_bool(result, "rolled_back"),
				mode == "control"
			)
			assert_eq(
				history.get_redo_history(),
				[cmd]
			)
			assert_eq(
				history.can_redo(),
				mode == "control"
			)
			assert_eq(
				history.redo(),
				mode == "control"
			)
			assert_false(await history.redo_async())
			assert_eq(
				cmd.calls,
				1 if mode == "control" else 0
			)
			assert_eq(history.undo_count, cmd.calls)
			assert_eq(
				history.redo_count,
				1 - cmd.calls
			)
			architecture.dispose()


func test_invalid_history_graph_is_rejected_before_building_or_writing_models() -> void:
	for use_async: bool in [false, true]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
		model.value = 5
		assert_true(await architecture.register_model_instance(model))
		assert_true(await architecture.register_utility_instance(history))
		var original: GFUndoableCommand = GFUndoableCommand.new()
		history.record(original)
		var cycle: Array = []
		cycle.append(cycle)
		var nested: Dictionary = {}
		nested["ref"] = nested
		var too_deep: Array = []
		for _i: int in 34:
			too_deep = [too_deep]
		var objects: Array[Node] = []
		var bad_key: Dictionary = { 1: "bad key" }
		var entries: Array = [
			cycle,
			nested,
			self,
			objects,
			Callable(self, "before_each"),
			too_deep,
			bad_key,
		]
		var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
			fail_test("预检失败时不得构建任何一条命令。")
			return null
		for item: Variant in entries:
			var target: Dictionary = {
				"undo": [
					{ "snapshot": 5 },
				],
				"redo": [
					{},
					{ "snapshot": item },
				],
			}
			var checked: Dictionary = history.validate_full_history(target, _builder_with_default)
			if not is_same(item, too_deep) and not is_same(item, bad_key):
				assert_false(GFVariantData.get_option_bool(checked, "ok"))
				assert_eq(
					GFVariantData.get_option_string(checked, "stack"),
					"redo"
				)
				assert_eq(
					GFVariantData.get_option_int(checked, "index"),
					1
				)
			var data: Dictionary = {
				"format_version": 1,
				"models": {
					"concurrent_restore_first_model": { "value": 8 },
				},
				"command_history": target,
			}
			var rejected: Dictionary = (await architecture.restore_global_snapshot_async(data, builder) if use_async else architecture.restore_global_snapshot(data, builder))
			assert_false(GFVariantData.get_option_bool(rejected, "ok"))
			assert_eq(
				GFVariantData.get_option_string_name(rejected, "phase"),
				&"validate"
			)
			assert_eq(model.writes, [])
			assert_eq(
				history.get_undo_history(),
				[original]
			)
		cycle.clear()
		nested.clear()
		architecture.dispose()


func _invalid_builder_for_restore() -> GFUndoableCommand:
	fail_test("构建器签名不匹配，不能执行。")
	return null


func _invalid_builder_argument(_row: int) -> GFUndoableCommand:
	fail_test("构建器不能接收字典，不能执行。")
	return null


func _builder_with_node(row: Dictionary, _node: Node) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_typed_containers(
	row: Dictionary,
	_nodes: Array[Node],
	_models: Dictionary[String, GFModel]
) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_name(row: Dictionary, _value: StringName) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_path(row: Dictionary, _value: NodePath) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_text(row: Dictionary, _value: String) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_models(row: Dictionary, _value: Array[GFModel]) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_local_models(row: Dictionary, _value: Array[ConcurrentRestoreFirstModel]) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_model_keys(row: Dictionary, _value: Dictionary[GFModel, int]) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_commands(row: Dictionary, _commands: Array[int]) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_typed_dictionary(row: Dictionary[String, int]) -> GFUndoableCommand:
	return _builder_with_default(row)


func _builder_with_default(row: Dictionary, _context: int = 1) -> GFUndoableCommand:
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var result: Dictionary = cmd.try_set_snapshot_blocking(row["snapshot"])
	return cmd if result["ok"] else null


func test_custom_store_checks_argument_types_before_writes_and_releases_each_gate() -> void:
	for store: CustomTransferBase in [
		BadValidatePayload.new(),
		BadValidateBuilder.new(),
		BadBudgetType.new(),
		OldValidateStore.new(),
		BadTypedPayload.new(),
	]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
		model.value = 2
		assert_true(await architecture.register_model_instance(model))
		assert_true(architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, store))
		var saved: Dictionary = architecture.get_global_snapshot()
		var data: Dictionary = saved["snapshot"]
		data["models"]["concurrent_restore_first_model"]["value"] = 99
		for use_async: bool in [false, true]:
			var result: Dictionary
			if use_async:
				result = await architecture.restore_global_snapshot_async(data, _builder_with_default)
			else:
				result = architecture.restore_global_snapshot(data, _builder_with_default)
			assert_true(
				is_same(
					result.get("ok"),
					false
				)
			)
			assert_true(
				is_same(
					result.get("phase"),
					&"validate"
				)
			)
			assert_eq(store.checkpoints, 0)
			assert_eq(model.value, 2)
			assert_true(model.writes.is_empty())
			assert_true(
				is_same(
					architecture.get_global_snapshot().get("ok"),
					true
				)
			)
			assert_true(
				is_same(
					architecture.get_all_models_state().get("ok"),
					true
				)
			)
		architecture.dispose()


func test_custom_store_interrupted_receipts_roll_back_and_unlock() -> void:
	for use_async: bool in [false, true]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
		model.value = 2
		var store: BrokenReceiptStore = BrokenReceiptStore.new()
		assert_true(await architecture.register_model_instance(model))
		assert_true(await architecture.register_utility_instance(store))
		var saved: Dictionary = architecture.get_global_snapshot()
		var data: Dictionary = GFVariantData.get_option_dictionary(saved, "snapshot")
		data["models"]["concurrent_restore_first_model"]["value"] = 99
		data["command_history"]["undo"] = []
		for at_validation: bool in [true, false]:
			store.break_validation = at_validation
			var result: Dictionary
			if use_async:
				result = await architecture.restore_global_snapshot_async(data, _builder_with_default)
			else:
				result = architecture.restore_global_snapshot(data, _builder_with_default)
			assert_true(
				is_same(
					result.get("ok"),
					false
				)
			)
			assert_true(
				is_same(
					result.get("rolled_back"),
					not at_validation
				)
			)
			assert_eq(model.value, 2)
			if at_validation:
				assert_true(model.writes.is_empty())
			else:
				assert_eq(
					model.writes,
					[99, 2]
				)
			assert_eq(
				architecture.get_global_snapshot(),
				saved
			)
		architecture.dispose()


func test_custom_store_preflights_the_decoded_builder_input_without_building() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: IndexedHistory = IndexedHistory.new()
	assert_true(await architecture.register_utility_instance(history))
	var target: Dictionary = {
		"format_version": 1,
		"models": {},
		"command_history": {
			"undo": ["a"],
			"redo": [],
			"rows": { "a": 3 },
		},
	}
	var rejected: Dictionary = architecture.restore_global_snapshot(target, _invalid_builder_argument)
	assert_true(
		is_same(
			rejected.get("phase"),
			&"validate"
		)
	)
	assert_eq(history.deserialize_calls, 0)
	var result: Dictionary = await architecture.restore_global_snapshot_async(target, _builder_typed_dictionary)
	assert_true(
		is_same(
			result.get("ok"),
			true
		)
	)
	assert_eq(history.deserialize_calls, 1)
	assert_true(
		is_same(
			history.command.get_snapshot(),
			3
		)
	)
	assert_eq(
		GFVariantData.get_option_dictionary(
			architecture.get_global_snapshot(),
			"snapshot"
		),
		target
	)
	var unsupported: Dictionary = await architecture.get_global_snapshot_async({ "history_steps_per_frame": 2 })
	assert_true(
		is_same(
			unsupported.get("ok"),
			false
		)
	)
	assert_true(
		is_same(
			architecture.get_global_snapshot().get("ok"),
			true
		)
	)
	architecture.dispose()


func test_global_restore_rejects_invalid_builders_and_each_oversized_stack_before_notifications() -> void:
	for use_async: bool in [false, true]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
		model.value = 5
		assert_true(await architecture.register_model_instance(model))
		assert_true(await architecture.register_utility_instance(history))
		history.max_history_size = 1
		var original: GFUndoableCommand = GFUndoableCommand.new()
		history.record(original)
		var notifications: Array[Dictionary] = []
		assert_eq(
			history.history_changed.connect(notifications.append),
			OK
		)
		var payload: Dictionary = {
			"undo": [
				{ "snapshot": 11 },
			],
			"redo": [
				{ "snapshot": 12 },
			],
		}
		var data: Dictionary = {
			"format_version": 1,
			"models": {
				"concurrent_restore_first_model": { "value": 8 },
			},
			"command_history": payload,
		}
		var nodes: Array[Node] = [get_tree().root]
		var windows: Array[Window] = [get_tree().root]
		var models: Dictionary[String, GFModel] = {}
		var other: Dictionary[String, Node] = {}
		var instances: Array[GFModel] = [model]
		var locals: Array[ConcurrentRestoreFirstModel] = [model]
		var local_keys: Dictionary[ConcurrentRestoreFirstModel, int] = { model: 1 }
		var local_values: Dictionary[String, ConcurrentRestoreFirstModel] = { "key": model }
		for compatible: Callable in [
			_builder_with_name.bind("name"),
			_builder_with_path.bind("node"),
			_builder_with_text.bind(&"name"),
			_builder_with_text.bind(^"node"),
			_builder_with_models.bind(instances),
			_builder_with_local_models.bind(locals),
		]:
			assert_true(
				GFVariantData.get_option_bool(
					history.validate_full_history(payload, compatible),
					"ok"
				)
			)
			assert_true(compatible.call({ "snapshot": 1 }) is GFUndoableCommand)
		var typed: Callable = _builder_with_typed_containers.bind(nodes, models)
		assert_true(
			GFVariantData.get_option_bool(
				history.validate_full_history(payload, typed),
				"ok"
			)
		)
		for builder: Callable in [
			_invalid_builder_for_restore,
			_invalid_builder_argument,
			_builder_with_node.bind(RefCounted.new()),
			_builder_with_commands.bind(["wrong"]),
			_builder_with_typed_containers.bind(windows, models),
			_builder_with_typed_containers.bind(nodes, other),
			_builder_with_name.bind(^"node"),
			_builder_with_path.bind(&"name"),
			_builder_with_models.bind(locals),
			_builder_with_model_keys.bind(local_keys),
			_builder_with_typed_containers.bind(nodes, local_values),
			_builder_typed_dictionary,
		]:
			assert_false(
				GFVariantData.get_option_bool(
					history.validate_full_history(payload, builder),
					"ok"
				)
			)
			var failed: Dictionary = await architecture.restore_global_snapshot_async(data, builder) if use_async else architecture.restore_global_snapshot(data, builder)
			assert_eq(
				GFVariantData.get_option_string_name(failed, "phase"),
				&"validate"
			)
			assert_false(GFVariantData.get_option_bool(failed, "ok"))
			assert_true(model.writes.is_empty())
		var good_builder: Callable = _builder_with_node.bind(get_tree().root)
		assert_true(
			is_same(
				history.validate_full_history(payload, good_builder).get("ok"),
				true
			)
		)
		assert_true(
			is_same(
				history.validate_full_history(
					payload,
					_builder_with_node.bind(null)
				).get("ok"),
				true
			)
		)
		for noncanonical: Dictionary in [
			{
				"undo": [],
				"redo": [],
				"version": 1,
			},
			payload.merged({ "metadata": {} }),
		]:
			data["command_history"] = noncanonical
			assert_false(
				GFVariantData.get_option_bool(
					history.validate_full_history(noncanonical, good_builder),
					"ok"
				)
			)
			var rejected: Dictionary = await architecture.restore_global_snapshot_async(data, good_builder) if use_async else architecture.restore_global_snapshot(data, good_builder)
			assert_true(
				is_same(
					rejected.get("phase"),
					&"validate"
				)
			)
		data["command_history"] = payload
		var unexpected: Callable = func(_row: Dictionary) -> GFUndoableCommand:
			fail_test("全局精确恢复不能构建超出容量的栈。")
			return null
		for key: String in ["undo", "redo"]:
			var stack: Array = payload[key]
			stack.append({ "snapshot": 13 })
			var checked: Dictionary = history.validate_full_history(payload, unexpected)
			assert_eq(
				GFVariantData.get_option_string(checked, "error_kind"),
				"history_capacity_exceeded"
			)
			assert_eq(
				GFVariantData.get_option_string(checked, "stack"),
				key
			)
			var failed: Dictionary = await architecture.restore_global_snapshot_async(data, unexpected) if use_async else architecture.restore_global_snapshot(data, unexpected)
			assert_eq(
				GFVariantData.get_option_string_name(failed, "phase"),
				&"validate"
			)
			assert_false(GFVariantData.get_option_bool(failed, "rolled_back"))
			stack.remove_at(1)
		assert_eq(notifications, [])
		assert_eq(model.writes, [])
		assert_eq(
			history.get_undo_history(),
			[original]
		)
		assert_false(history.is_processing_operation)
		var undo: Dictionary[String, int] = { "snapshot": 11 }
		var redo: Dictionary[String, int] = { "snapshot": 12 }
		payload["undo"] = [undo]
		payload["redo"] = [redo]
		var valid: Callable = _builder_typed_dictionary if use_async else _builder_with_default
		var applied: Dictionary = await architecture.restore_global_snapshot_async(data, valid) if use_async else architecture.restore_global_snapshot(data, valid)
		assert_true(GFVariantData.get_option_bool(applied, "ok"))
		assert_eq(
			model.writes,
			[8]
		)
		assert_eq(history.undo_count, 1)
		assert_eq(history.redo_count, 1)
		assert_eq(
			notifications.size(),
			1
		)
		assert_false(
			GFVariantData.get_option_bool(
				notifications[0],
				"is_processing_operation"
			)
		)
		architecture.dispose()


class BlockingOnlyModel extends GFModel:
	var reads: int = 0
	var rows: Array = [1]

	func get_save_key() -> StringName:
		return &"blocking"


	func to_dict() -> Dictionary:
		reads += 1
		return { "rows": rows }


class BalanceModel extends GFModel:
	var accounts: Dictionary = {
		"left": [100],
		"rows": [],
		"right": [0],
	}
	var revision: int = 0
	var value_only: bool = false
	var reads: int = 0
	var invalidations: int = 0

	func get_save_key() -> StringName:
		return &"balance"


	func get_snapshot_source() -> Dictionary:
		reads += 1
		return { "revision": revision, "view": accounts }


	func uses_snapshot_value_tree() -> bool:
		return value_only


	func to_dict() -> Dictionary:
		return accounts


	func from_dict(data: Dictionary) -> void:
		accounts = data
		revision += 1


	func transfer(back: bool = false) -> void:
		revision += 1
		accounts["left"][0] = 0
		accounts["right"][0] = 100
		if back:
			revision += 1
			accounts["left"][0] = 100
			accounts["right"][0] = 0


	func invalidate_attempt() -> void:
		invalidations += 1
		transfer(true)


class MutatingGraphModel extends BalanceModel:
	var fail_once: bool = true

	func get_snapshot_source() -> Dictionary:
		return super.get_snapshot_source()


	func from_dict(data: Dictionary) -> void:
		if fail_once:
			fail_once = false
			accounts["table"][&"x"][0] = -1
			data["table"][&"y"][0] = -2
		super.from_dict(data)


func test_budgeted_model_source_rejects_unbounded_callbacks_before_first_read() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: BlockingOnlyModel = BlockingOnlyModel.new()
	assert_true(await architecture.register_model_instance(model))
	for result: Dictionary in [
		await architecture.get_all_models_state_async(),
		await architecture.get_global_snapshot_async(),
		await architecture.get_global_snapshot_async({ "history_steps_per_frame": 1 }),
	]:
		assert_eq(
			GFVariantData.get_option_string_name(result, "phase"),
			&"model_source_required"
		)
		assert_false(result.has("snapshot"))
	assert_eq(model.reads, 0)
	for malformed: Dictionary in [
		{ "allow_blocking_model_capture": 1 },
		{ "model_steps_per_frame": 0 },
		{ "model_frame_usec": 0 },
		{ "max_model_work": 1.5 },
		{ "allow_blocking_model_capture": true, "model_steps_per_frame": 1 },
	]:
		var rejected: Dictionary = await architecture.get_global_snapshot_async(malformed)
		assert_eq(
			GFVariantData.get_option_string_name(rejected, "phase"),
			&"validate"
		)
	assert_eq(model.reads, 0)
	var blocking: Dictionary = { "allow_blocking_model_capture": true }
	var saved: Dictionary = await architecture.get_global_snapshot_async(blocking)
	assert_true(GFVariantData.get_option_bool(saved, "ok"))
	assert_eq(model.reads, 2)
	model.rows[0] = 2
	assert_eq(
		GFVariantData.as_array(saved["snapshot"]["models"]["blocking"]["rows"]),
		[1]
	)
	architecture.dispose()


func test_budgeted_model_transfer_and_aba_never_publish_a_mixed_snapshot() -> void:
	for history_steps: int in [0, 1]:
		for back: bool in [false, true]:
			var architecture: GFArchitecture = GFArchitecture.new()
			var model: BalanceModel = BalanceModel.new()
			assert_true(await architecture.register_model_instance(model))
			var options: Dictionary = { "model_steps_per_frame": 3 }
			if history_steps > 0:
				options["history_steps_per_frame"] = history_steps
			var saved: Dictionary = await architecture.get_global_snapshot_async(options)
			assert_true(GFVariantData.get_option_bool(saved, "ok"))
			var previous: Dictionary = saved["snapshot"]
			var storage: GFSnapshotHistoryUtility = GFSnapshotHistoryUtility.new()
			assert_eq(
				storage.push_snapshot(previous),
				1
			)
			model.transfer.call_deferred(back)
			var failed: Dictionary = await architecture.get_global_snapshot_async(options)
			assert_eq(
				GFVariantData.get_option_string_name(failed, "phase"),
				&"source_changed"
			)
			assert_false(failed.has("snapshot"))
			var original: Dictionary = previous["models"]["balance"]
			assert_eq(
				GFVariantData.as_array(original["left"]),
				[100]
			)
			assert_eq(
				GFVariantData.as_array(original["right"]),
				[0]
			)
			assert_eq(
				GFVariantData.as_dictionary(storage.get_current_snapshot()["data"]),
				previous
			)
			var next: Dictionary = await architecture.get_global_snapshot_async(options)
			assert_true(GFVariantData.get_option_bool(next, "ok"))
			var current: Dictionary = next["snapshot"]["models"]["balance"]
			assert_eq(
				GFVariantData.as_array(current["left"]),
				([100] if back else [0])
			)
			assert_eq(
				GFVariantData.as_array(current["right"]),
				([0] if back else [100])
			)
			var persisted: Dictionary = storage.get_current_snapshot()["data"]
			var restored: Dictionary = architecture.restore_global_snapshot(persisted)
			assert_true(GFVariantData.get_option_bool(restored, "ok"))
			assert_eq(model.accounts, original)
			storage.dispose()
			architecture.dispose()


func test_budgeted_model_retries_are_finite_and_share_the_total_work_guard() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: BalanceModel = BalanceModel.new()
	assert_true(await architecture.register_model_instance(model))
	var opts: Dictionary = {
		"model_steps_per_frame": 3,
		"history_steps_per_frame": 1,
		"capture_retries": 1,
		"include_model_metrics": true,
	}
	var stored: Dictionary = await architecture.get_global_snapshot_async(opts)
	var storage: GFSnapshotHistoryUtility = GFSnapshotHistoryUtility.new()
	assert_eq(
		storage.push_snapshot(stored["snapshot"]),
		1
	)
	var _connected: Error = get_tree().process_frame.connect(model.invalidate_attempt) as Error
	var failed: Dictionary = await architecture.get_global_snapshot_async(opts)
	get_tree().process_frame.disconnect(model.invalidate_attempt)
	assert_eq(
		GFVariantData.get_option_string_name(failed, "phase"),
		&"source_changed"
	)
	assert_false(failed.has("snapshot"))
	assert_true(
		is_same(
			failed["model_metrics"]["steps"],
			6
		)
	)
	assert_eq(model.invalidations, 3)
	opts["max_model_work"] = 5
	model.transfer.call_deferred(true)
	var capped: Dictionary = await architecture.get_global_snapshot_async(opts)
	assert_eq(
		GFVariantData.get_option_string_name(capped, "phase"),
		&"work_limit_exceeded"
	)
	assert_true(
		is_same(
			capped["model_metrics"]["steps"],
			5
		)
	)
	assert_false(capped.has("snapshot"))
	assert_eq(
		GFVariantData.as_dictionary(storage.get_current_snapshot()["data"]),
		GFVariantData.as_dictionary(stored["snapshot"])
	)
	opts["max_model_work"] = 32
	model.transfer.call_deferred()
	var recovered: Dictionary = await architecture.get_global_snapshot_async(opts)
	assert_true(GFVariantData.get_option_bool(recovered, "ok"))
	var latest: Dictionary = recovered["snapshot"]["models"]["balance"]
	assert_eq(
		GFVariantData.as_array(latest["left"]),
		[0]
	)
	assert_eq(
		GFVariantData.as_array(latest["right"]),
		[100]
	)
	storage.dispose()
	architecture.dispose()


func test_budgeted_model_counts_identity_probes_and_keeps_value_semantics_explicit() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: BalanceModel = BalanceModel.new()
	assert_true(await architecture.register_model_instance(model))
	var opts: Dictionary = { "model_steps_per_frame": 64, "include_model_metrics": true }
	var shared: Dictionary = {}
	var rows: Array = model.accounts["rows"]
	for _index: int in 24:
		rows.append({})
	rows.append(shared)
	rows.append(shared)
	for value_only: bool in [false, true]:
		model.value_only = value_only
		var start: int = Engine.get_process_frames()
		var saved: Dictionary = await architecture.get_global_snapshot_async(opts)
		var local: Dictionary = await architecture.get_all_models_state_async(opts)
		assert_true(GFVariantData.get_option_bool(saved, "ok"))
		assert_eq(
			GFVariantData.as_dictionary(local["snapshot"]),
			GFVariantData.as_dictionary(saved["snapshot"]["models"])
		)
		assert_eq(
			GFVariantData.as_dictionary(local["model_metrics"]),
			GFVariantData.as_dictionary(saved["model_metrics"])
		)
		var comparisons: int = saved["model_metrics"]["identity_comparisons"]
		assert_eq(
			comparisons,
			0 if value_only else 325
		)
		if not value_only:
			assert_gt(
				Engine.get_process_frames() - start,
				2
			)
		var synchronous: Dictionary = architecture.get_all_models_state()
		for state: Dictionary in [
			synchronous["snapshot"],
			local["snapshot"],
			saved["snapshot"]["models"],
		]:
			var items: Array = state["balance"]["rows"]
			assert_false(
				is_same(
					items[0],
					items[1]
				)
			)
			assert_eq(
				is_same(
					items[-2],
					items[-1]
				),
				not value_only
			)
			items[-2]["value"] = 42
			assert_eq(
				GFVariantData.as_dictionary(items[-1]).has("value"),
				not value_only
			)
			assert_true(shared.is_empty())
	model.value_only = false
	opts["max_model_work"] = 42
	var capped: Dictionary = await architecture.get_all_models_state_async(opts)
	assert_eq(
		GFVariantData.get_option_string_name(capped, "phase"),
		&"work_limit_exceeded"
	)
	assert_true(
		is_same(
			capped["model_metrics"]["steps"],
			42
		)
	)
	assert_false(capped.has("snapshot"))
	architecture.dispose()


func test_compact_identity_bucket_preserves_order_and_budget_when_it_grows() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: BalanceModel = BalanceModel.new()
	assert_true(await architecture.register_model_instance(model))
	var rows: Array = []
	for _index: int in 16:
		rows.append({})
	rows.append(rows[0])
	rows.append(rows[15])
	rows.append({})
	rows.append(rows[0])
	rows.append(rows[15])
	rows.append(rows[18])
	model.accounts = { "rows": rows }
	# 首尾命中后加入第 17 个身份。扩容前后的相同身份必须保持各自的探测顺序。
	var probes: int = ((16 * 15) >> 1) + 1 + 16 + 16 + 1 + 16 + 17
	var steps: int = probes + rows.size() + 2
	var options: Dictionary = {
		"model_steps_per_frame": 7,
		"max_model_work": steps,
		"include_model_metrics": true,
	}
	var saved: Dictionary = await architecture.get_all_models_state_async(options)
	assert_true(GFVariantData.get_option_bool(saved, "ok"))
	if GFVariantData.get_option_bool(saved, "ok"):
		var metrics: Dictionary = saved["model_metrics"]
		assert_eq(
			GFVariantData.get_option_int(metrics, "identity_comparisons"),
			probes
		)
		assert_eq(
			GFVariantData.get_option_int(metrics, "steps"),
			steps
		)
		var items: Array = saved["snapshot"]["balance"]["rows"]
		_assert_compact_aliases(items, rows)
		var payload: Dictionary = saved["snapshot"]
		var applied: Dictionary = architecture.restore_all_models_state(payload)
		assert_true(GFVariantData.get_option_bool(applied, "ok"))
		var restored: Array = model.accounts["rows"]
		_assert_compact_aliases(restored, items)
	# 第 17 个身份还差一次比较，以及最后一个命中还差一次比较。
	var promotion_steps: int = 2 + 19 + ((16 * 15) >> 1) + 1 + 16 + 16
	for cap: int in [promotion_steps - 1, steps - 1]:
		options["max_model_work"] = cap
		var limited: Dictionary = await architecture.get_all_models_state_async(options)
		assert_false(limited.has("snapshot"))
		assert_eq(
			GFVariantData.get_option_string_name(limited, "phase"),
			&"work_limit_exceeded"
		)
		var spent: Dictionary = limited["model_metrics"]
		assert_eq(
			GFVariantData.get_option_int(spent, "steps"),
			cap
		)
	architecture.dispose()


func _assert_compact_aliases(items: Array, source: Array) -> void:
	for pair: Array in [
		[0, 16],
		[15, 17],
		[0, 19],
		[15, 20],
		[18, 21],
	]:
		assert_true(
			is_same(
				items[pair[0]],
				items[pair[1]]
			)
		)
		assert_false(
			is_same(
				items[pair[0]],
				source[pair[0]]
			)
		)
	assert_false(
		is_same(
			items[0],
			items[15]
		)
	)
	assert_false(
		is_same(
			items[15],
			items[18]
		)
	)


func test_identity_blocks_resume_and_charge_only_up_to_the_matching_slot() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: BalanceModel = BalanceModel.new()
	assert_true(await architecture.register_model_instance(model))
	var rows: Array = []
	for index: int in 270:
		rows.append({})
	rows.append(rows[255])
	rows.append(rows[256])
	rows.append(rows[269])
	model.accounts = { "rows": rows }
	# 270 个未命中，再命中首块末尾、第二块开头和最后一个槽位。
	var probes: int = ((270 * 269) >> 1) + 256 + 257 + 270
	var steps: int = probes + rows.size() + 2
	var options: Dictionary = {
		"model_steps_per_frame": 509,
		"max_model_work": steps,
		"include_model_metrics": true,
	}
	var saved: Dictionary = await architecture.get_all_models_state_async(options)
	assert_true(GFVariantData.get_option_bool(saved, "ok"))
	if GFVariantData.get_option_bool(saved, "ok"):
		var metrics: Dictionary = saved["model_metrics"]
		assert_eq(
			GFVariantData.get_option_int(metrics, "identity_comparisons"),
			probes
		)
		assert_eq(
			GFVariantData.get_option_int(metrics, "steps"),
			steps
		)
		var items: Array = saved["snapshot"]["balance"]["rows"]
		_assert_block_aliases(items, rows)
	options["max_model_work"] = steps - 1
	var capped: Dictionary = await architecture.get_all_models_state_async(options)
	assert_false(capped.has("snapshot"))
	assert_eq(
		GFVariantData.get_option_string_name(capped, "phase"),
		&"work_limit_exceeded"
	)
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.as_dictionary(capped["model_metrics"]),
			"steps"
		),
		steps - 1
	)
	var capture: Dictionary = architecture.get_all_models_state()
	assert_true(GFVariantData.get_option_bool(capture, "ok"))
	var state: Dictionary = capture["snapshot"]
	var source: Array = state["balance"]["rows"]
	_assert_block_aliases(source, rows)
	var restored: Dictionary = await architecture.restore_all_models_state_async(state)
	assert_true(GFVariantData.get_option_bool(restored, "ok"))
	var applied: Array = model.accounts["rows"]
	_assert_block_aliases(applied, source)
	architecture.dispose()


func _assert_block_aliases(items: Array, source: Array) -> void:
	assert_true(
		is_same(
			items[255],
			items[270]
		)
	)
	assert_true(
		is_same(
			items[256],
			items[271]
		)
	)
	assert_true(
		is_same(
			items[269],
			items[272]
		)
	)
	assert_false(
		is_same(
			items[255],
			items[256]
		)
	)
	assert_false(
		is_same(
			items[256],
			source[256]
		)
	)


func test_graph_rows_keep_their_aliases_and_never_borrow_another_input_row() -> void:
	for kind: String in [
		"typed_dict",
		"array",
		"packed",
	]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var model: MutatingGraphModel = MutatingGraphModel.new()
		assert_true(await architecture.register_model_instance(model))
		var original: Array = _equal_graph_rows(kind)
		var target: Array = _equal_graph_rows(kind)
		model.accounts = {
			"table": {
				&"x": [1],
			},
			"rows": original,
		}
		var state: Dictionary = {
			"balance": {
				"table": {
					&"y": [2],
				},
				"rows": target,
			},
		}
		var capture: Dictionary = await architecture.get_all_models_state_async()
		if not GFVariantData.get_option_bool(capture, "ok"):
			fail_test(kind + " capture " + str(capture))
			architecture.dispose()
			continue
		var captured: Array = capture["snapshot"]["balance"]["rows"]
		assert_eq(
			_graph_row_error(
				captured,
				original,
				target
			),
			"",
			kind + " capture"
		)

		# 第一次应用会原地修改状态并失败，第二次从修复后的状态恢复。
		var rollback: Dictionary = await architecture.restore_all_models_state_async(state)
		assert_false(GFVariantData.get_option_bool(rollback, "ok"))
		assert_true(GFVariantData.get_option_bool(rollback, "rolled_back"))
		var repaired: Array = model.accounts["rows"]
		_check_graph_row_isolation(
			repaired,
			original,
			target,
			kind + " rollback"
		)
		var applied: Dictionary = architecture.restore_all_models_state(state)
		assert_true(GFVariantData.get_option_bool(applied, "ok"))
		var restored: Array = model.accounts["rows"]
		_check_graph_row_isolation(
			restored,
			target,
			repaired,
			kind + " restore"
		)
		assert_eq(
			_graph_row_error(
				restored,
				target,
				original
			),
			"",
			kind + " original"
		)
		assert_eq(
			original,
			_equal_graph_rows(kind)
		)
		assert_eq(
			target,
			_equal_graph_rows(kind)
		)
		architecture.dispose()


func _equal_graph_rows(kind: String) -> Array:
	var rows: Array = []
	for _index: int in 273:
		match kind:
			"typed_dict":
				var fields: Dictionary[String, int] = { "one": 1 }
				rows.append(fields)
			"array":
				rows.append([7])
			"packed":
				rows.append(PackedInt32Array([7]))
	# 跨越紧凑存储和分块的边界，并保留有意共享的引用。
	for index: int in [
		0,
		15,
		16,
		17,
		255,
		256,
		257,
		272,
	]:
		rows.append(rows[index])
	return rows


func _check_graph_row_isolation(
	rows: Array,
	source: Array,
	other: Array,
	label: String
) -> void:
	assert_eq(
		_graph_row_error(
			rows,
			source,
			other
		),
		"",
		label
	)
	assert_eq(
		rows,
		source,
		label
	)
	# 只改动外层副本，通过两个非首行的等值反例验证检查器本身。
	var broken: Array = rows.duplicate()
	broken[271] = source[270]
	assert_string_contains(
		_graph_row_error(
			broken,
			source,
			other
		),
		"input"
	)
	broken[271] = other[270]
	assert_string_contains(
		_graph_row_error(
			broken,
			source,
			other
		),
		"input"
	)
	broken[271] = rows[270]
	assert_string_contains(
		_graph_row_error(
			broken,
			source,
			other
		),
		"sharing"
	)


# 有界夹具逐对核对别名关系。大样本性能基准不承担这部分平方级检查。
func _graph_row_error(
	rows: Array,
	source: Array,
	other: Array
) -> String:
	if rows.size() != source.size() or rows.size() != other.size():
		return "row count"
	if is_same(rows, source) or is_same(rows, other):
		return "input root"
	for i: int in rows.size():
		var row: Variant = rows[i]
		for j: int in rows.size():
			var expected: Variant = source[j]
			var second: Variant = other[j]
			if is_same(row, expected) or is_same(row, second):
				return "input " + str(j) + " at " + str(i)
			if j >= i:
				continue
			var shared: bool = is_same(
				source[i],
				expected
			)
			if is_same(
				row,
				rows[j]
			) != shared:
				return "sharing " + str(j) + " at " + str(i)
	return ""


func test_graph_restore_detaches_typed_edges_and_rolls_back_after_in_place_mutation() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: MutatingGraphModel = MutatingGraphModel.new()
	assert_true(await architecture.register_model_instance(model))
	var before: Array[int] = [5]
	var live: Dictionary[StringName, Array] = { &"x": before, &"y": before }
	var current_stats: Dictionary[String, int] = { "coins": 5 }
	model.accounts = { "table": live, "stats": current_stats }
	var incoming: Array[int] = [7]
	var table: Dictionary[StringName, Array] = { &"x": incoming, &"y": incoming }
	var incoming_stats: Dictionary[String, int] = { "coins": 7 }
	var state: Dictionary = {
		"balance": { "table": table, "stats": incoming_stats },
	}
	var result: Dictionary = architecture.restore_all_models_state(state)
	assert_false(GFVariantData.get_option_bool(result, "ok"))
	assert_true(GFVariantData.get_option_bool(result, "rolled_back"))
	assert_eq(
		incoming,
		[7]
	)
	var repaired_stats: Dictionary = model.accounts["stats"]
	assert_true(repaired_stats.is_same_typed(current_stats))
	assert_eq(repaired_stats, current_stats)
	assert_false(is_same(repaired_stats, current_stats))
	var repaired: Dictionary = model.accounts["table"]
	assert_true(repaired.is_same_typed(live))
	assert_true(
		is_same(
			repaired[&"x"],
			repaired[&"y"]
		)
	)
	var repaired_row: Array = repaired[&"x"]
	assert_true(repaired_row.is_same_typed(before))
	assert_eq(
		repaired_row,
		[5]
	)
	assert_false(is_same(repaired_row, before))
	var success: Dictionary = architecture.restore_all_models_state(state)
	assert_true(GFVariantData.get_option_bool(success, "ok"))
	var applied_stats: Dictionary = model.accounts["stats"]
	assert_true(applied_stats.is_same_typed(incoming_stats))
	assert_eq(applied_stats, incoming_stats)
	assert_false(is_same(applied_stats, incoming_stats))
	var applied: Dictionary = model.accounts["table"]
	assert_true(applied.is_same_typed(table))
	assert_true(
		is_same(
			applied[&"x"],
			applied[&"y"]
		)
	)
	assert_false(
		is_same(
			applied[&"x"],
			incoming
		)
	)
	architecture.dispose()


func test_model_projection_round_trips_at_the_old_vector_expansion_boundary() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: VectorPayloadModel = VectorPayloadModel.new()
	assert_true(await architecture.register_model_instance(model))
	assert_true(architecture.configure_global_history_limits({ "max_nodes": 1 }))
	for count: int in [4095, 4096]:
		var items: Array = []
		assert_eq(
			items.resize(count),
			OK
		)
		items.fill(
			Vector3(
				1,
				2,
				3
			)
		)
		model.value = items
		var saved: Dictionary = architecture.get_global_snapshot()
		var other: Dictionary = await architecture.get_global_snapshot_async()
		assert_true(
			is_same(
				saved.get("ok"),
				true
			)
		)
		assert_eq(other, saved)
		var data: Dictionary = saved["snapshot"]
		var values: Array = data["models"]["vectors"]["value"]
		assert_eq(
			values.size(),
			count
		)
		var first: Dictionary = values.front()
		var last: Dictionary = values.back()
		assert_eq(
			first,
			{
				"x": 1.0,
				"y": 2.0,
				"z": 3.0,
			}
		)
		assert_eq(last, first)
		var small: Dictionary = {
			"format_version": 1,
			"models": {
				"vectors": { "value": 3 },
			},
		}
		assert_true(
			is_same(
				architecture.restore_global_snapshot(data).get("ok"),
				true
			)
		)
		assert_eq(
			GFVariantData.as_array(model.value),
			values
		)
		model.value = items
		var reduced: Dictionary = await architecture.restore_global_snapshot_async(small)
		assert_true(
			is_same(
				reduced.get("ok"),
				true
			)
		)
		assert_true(is_same(model.value, 3))
		var restored: Dictionary = await architecture.restore_global_snapshot_async(data)
		assert_true(
			is_same(
				restored.get("ok"),
				true
			)
		)
		assert_eq(
			GFVariantData.as_array(model.value),
			values
		)
	architecture.dispose()


func test_model_limits_count_projected_nodes_and_restore_the_original_live_types() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: VectorPayloadModel = VectorPayloadModel.new()
	assert_true(await architecture.register_model_instance(model))
	for bad: Dictionary in [
		{ "max_depth": 49 },
		{ "max_nodes": 0 },
		{ "max_bytes": true },
		{ "other": 1 },
	]:
		assert_false(architecture.configure_model_snapshot_limits(bad))
	var items: Array = []
	assert_eq(
		items.resize(4096),
		OK
	)
	items.fill(
		Vector3(
			1,
			2,
			3
		)
	)
	model.value = items
	assert_true(architecture.configure_model_snapshot_limits({ "max_nodes": 16_386 }))
	var saved: Dictionary = architecture.get_all_models_state()
	assert_true(
		is_same(
			saved.get("ok"),
			true
		)
	)
	assert_true(architecture.configure_model_snapshot_limits({ "max_nodes": 16_385 }))
	var failed: Dictionary = await architecture.get_all_models_state_async()
	assert_true(
		is_same(
			failed.get("ok"),
			false
		)
	)
	assert_false(failed.has("snapshot"))
	assert_true(
		is_same(
			architecture.get_global_snapshot().get("ok"),
			false
		)
	)
	model.value = 3
	var target: Dictionary = saved["snapshot"]
	assert_true(
		is_same(
			architecture.restore_all_models_state(target).get("ok"),
			false
		)
	)
	assert_true(is_same(model.value, 3))
	assert_true(architecture.configure_model_snapshot_limits({}))
	model.value = items
	var history: BrokenReceiptStore = BrokenReceiptStore.new()
	assert_true(await architecture.register_utility_instance(history))
	var snapshot: Dictionary = architecture.get_global_snapshot()["snapshot"]
	snapshot["models"]["vectors"]["value"] = 3
	var reverted: Dictionary = await architecture.restore_global_snapshot_async(snapshot, _builder_with_default)
	assert_true(
		is_same(
			reverted.get("rolled_back"),
			true
		)
	)
	assert_eq(
		GFVariantData.as_array(model.value),
		items
	)
	assert_true(model.value[0] is Vector3)
	architecture.dispose()


func test_global_save_requires_completed_execute_undo_and_redo_even_when_the_bytes_are_stable() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history))
	model.value = 7
	var cmd: PendingDelta = PendingDelta.new()
	cmd.model = model
	assert_true(
		is_same(
			cmd.try_set_snapshot_blocking(3).get("ok"),
			true
		)
	)
	var after_undo: Dictionary = {}
	for operation: String in [
		"execute",
		"undo",
		"redo",
	]:
		match operation:
			"execute":
				@warning_ignore("missing_await")
				history.execute_command(cmd)
			"undo":
				@warning_ignore("missing_await", "return_value_discarded")
				history.undo_last_async()
			"redo":
				@warning_ignore("missing_await", "return_value_discarded")
				history.redo_async()
		assert_eq(
			model.value,
			7 if operation == "undo" else 10
		)
		assert_true(
			is_same(
				history.serialize_full_history(null).get("ok"),
				true
			)
		)
		assert_true(
			is_same(
				history.serialize_history(null).get("ok"),
				true
			)
		)
		_assert_capture_busy_result(
			architecture.get_global_snapshot(),
			operation
		)
		_assert_capture_busy_result(
			await architecture.get_global_snapshot_async(),
			operation
		)
		var stepped: Dictionary = { "history_steps_per_frame": 16 }
		_assert_capture_busy_result(
			await architecture.get_global_snapshot_async(stepped),
			operation
		)
		var options: Dictionary = {
			"history_wait": { "max_frames": 8 },
		}
		if operation != "undo":
			options.merge(stepped)
		cmd.finish.call_deferred()
		var waited: Dictionary = await architecture.get_global_snapshot_async(options)
		assert_true(
			is_same(
				waited.get("ok"),
				true
			)
		)
		assert_eq(
			history.undo_count,
			0 if operation == "undo" else 1
		)
		assert_eq(
			history.redo_count,
			1 if operation == "undo" else 0
		)
		assert_eq(
			architecture.get_global_snapshot(),
			waited
		)
		assert_eq(
			await architecture.get_global_snapshot_async(),
			waited
		)
		assert_eq(
			await architecture.get_global_snapshot_async(stepped),
			waited
		)
		if operation == "undo":
			after_undo = GFVariantData.as_dictionary(waited.get("snapshot"))
	var restored: Dictionary = architecture.restore_global_snapshot(after_undo, _builder_with_default)
	assert_true(
		is_same(
			restored.get("ok"),
			true
		)
	)
	assert_eq(model.value, 7)
	assert_false(history.can_undo())
	assert_true(history.can_redo())
	architecture.dispose()


func test_custom_restore_writer_requires_private_readback_and_positive_commit() -> void:
	for use_async: bool in [false, true]:
		for fault: String in [
			"missing",
			"arity",
			"no_readback",
			"reject",
			"",
		]:
			var architecture: GFArchitecture = GFArchitecture.new()
			var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
			var store: StableHistoryUtility = StableHistoryUtility.new()
			model.value = 7
			store.writer_fault = fault
			assert_true(await architecture.register_model_instance(model))
			assert_true(await architecture.register_utility_instance(store))
			var data: Dictionary = architecture.get_global_snapshot()["snapshot"]
			data["models"]["concurrent_restore_first_model"]["value"] = 10
			data["command_history"]["undo"] = [
				{ "id": "target" },
			]
			var result: Dictionary = await architecture.restore_global_snapshot_async(data, _builder_with_default) if use_async else architecture.restore_global_snapshot(data, _builder_with_default)
			assert_eq(
				GFVariantData.get_option_bool(result, "ok"),
				fault.is_empty()
			)
			assert_eq(
				model.value,
				10 if fault.is_empty() else 7
			)
			var live: Dictionary = store.serialize_full_history(null)
			assert_true(
				is_same(
					live["data"]["undo"][0]["id"],
					"target" if fault.is_empty() else "baseline"
				)
			)
			assert_true(store.candidate == null)
			assert_false(store.reserved)
			if fault in [
				"missing",
				"arity",
				"no_readback",
			]:
				assert_eq(store.commit_calls, 0)
				assert_eq(store.deserialize_calls, 0)
				assert_true(model.writes.is_empty())
				if fault != "no_readback":
					var models: Dictionary = data["models"]
					var denied: Dictionary = await architecture.restore_all_models_state_async(models) if use_async else architecture.restore_all_models_state(models)
					assert_false(GFVariantData.get_option_bool(denied, "ok"))
					assert_true(model.writes.is_empty())
					assert_false(store.reserved)
			else:
				assert_eq(store.commit_calls, 1)
				assert_eq(
					GFVariantData.get_option_bool(result, "rolled_back"),
					fault == "reject"
				)
			architecture.dispose()


func test_failed_restore_never_grants_execution_even_when_the_old_entry_changed() -> void:
	for use_async: bool in [false, true]:
		for invalidated: bool in [false, true]:
			for target_stack: String in ["undo", "redo"]:
				await _check_failed_candidate(
					use_async,
					invalidated,
					target_stack
				)


func _check_failed_candidate(
	use_async: bool,
	invalidated: bool,
	target_stack: String
) -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	model.value = 7
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history))
	var old: GFUndoableCommand = _builder_with_default({ "snapshot": 7 })
	history.record(old)
	if target_stack == "undo":
		assert_true(history.undo_last())
	var data: Dictionary = architecture.get_global_snapshot()["snapshot"]
	data["models"]["concurrent_restore_first_model"]["value"] = 10
	data["command_history"] = { "undo": [], "redo": [] }
	data["command_history"][target_stack] = [
		{ "snapshot": 9 },
	]
	var notices: Array[Dictionary] = []
	var _connected: int = history.history_changed.connect(
		func(state: Dictionary) -> void:
			notices.append(state)
	)
	var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
		if invalidated:
			var capture: GFUndoSnapshotOperation = old.begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(100))
			var _cancelled: bool = capture.cancel()
		var bad: RejectedValueCommand = RejectedValueCommand.new()
		bad.model = model
		var _captured: Dictionary = bad.try_set_snapshot_blocking(-99)
		return bad
	var result: Dictionary = await architecture.restore_global_snapshot_async(data, builder) if use_async else architecture.restore_global_snapshot(data, builder)
	assert_false(GFVariantData.get_option_bool(result, "ok"))
	assert_eq(
		GFVariantData.get_option_bool(result, "rolled_back"),
		not invalidated
	)
	assert_eq(
		notices.size(),
		1
	)
	assert_false(history.is_processing_operation)
	var was_undo: bool = target_stack == "undo"
	var originals: Array[GFUndoableCommand] = history.get_redo_history() if was_undo else history.get_undo_history()
	assert_eq(
		originals,
		[old]
	)
	assert_eq(
		history.undo_count,
		0 if was_undo else 1
	)
	assert_eq(
		history.redo_count,
		1 if was_undo else 0
	)
	if not notices.is_empty():
		assert_eq(
			GFVariantData.get_option_int(
				notices[0],
				"undo_count"
			),
			history.undo_count
		)
		assert_eq(
			GFVariantData.get_option_int(
				notices[0],
				"redo_count"
			),
			history.redo_count
		)
	assert_false(history.undo_last() if was_undo else history.redo())
	assert_eq(model.value, 7)
	architecture.dispose()


func test_history_resets_while_models_are_yielding_retire_every_watcher() -> void:
	for action: String in [
		"init",
		"dispose",
		"parent",
	]:
		for scope: String in [
			"models",
			"global",
			"history",
		]:
			await _check_reset_during_restore(action, scope)


func _check_reset_during_restore(action: String, scope: String) -> void:
	var parent: GFArchitecture = GFArchitecture.new()
	var child: GFArchitecture = GFArchitecture.new(parent)
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	var first: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	assert_true(await child.register_model_instance(first))
	assert_true(await child.register_model_instance(second))
	assert_true(await parent.register_utility_instance(history))
	var original: GFUndoableCommand = _builder_with_default({ "snapshot": 7 })
	var ref: WeakRef = weakref(original)
	history.record(original)
	assert_eq(
		original.undo_readiness_changed.get_connections().size(),
		1
	)
	original = null
	var before: int = GFVariantData.get_option_int(
		history.get_history_state(),
		"revision"
	)
	var notices: Array[Dictionary] = []
	var _connected: int = history.history_changed.connect(
		func(state: Dictionary) -> void:
			notices.append(state)
	)
	var reset: Callable = func() -> void:
		assert_true(history.is_processing_operation)
		match action:
			"init":
				history.init()
			"dispose":
				history.dispose()
			"parent":
				parent.dispose()
	var data: Dictionary = child.get_global_snapshot()["snapshot"]
	data["models"]["concurrent_restore_first_model"]["value"] = 42
	data["models"]["concurrent_restore_second_model"]["value"] = 43
	if scope == "global":
		var _removed: bool = data.erase("command_history")
	var limit: Dictionary = { "max_models_per_frame": 1 }
	reset.call_deferred()
	var result: Dictionary
	if scope == "models":
		var models: Dictionary = data["models"]
		result = await child.restore_all_models_state_async(models, limit)
	else:
		result = await child.restore_global_snapshot_async(
			data,
			_builder_with_default,
			limit
		)
	assert_eq(
		GFVariantData.get_option_bool(result, "ok"),
		scope != "history"
	)
	assert_false(history.is_processing_operation)
	assert_eq(history.undo_count, 0)
	assert_eq(
		notices.size(),
		1
	)
	if not notices.is_empty():
		assert_eq(
			GFVariantData.get_option_int(
				notices[0],
				"undo_count"
			),
			0
		)
		assert_false(
			GFVariantData.get_option_bool(
				notices[0],
				"is_processing_operation"
			)
		)
		assert_gt(
			GFVariantData.get_option_int(
				notices[0],
				"revision"
			),
			before
		)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_true(
		ref.get_ref() == null,
		str([scope, action])
	)
	child.dispose()
	if not parent.is_disposed():
		parent.dispose()


func test_history_panel_sees_the_committed_stack_until_one_final_restore_notification() -> void:
	for outcome: String in [
		"success",
		"rollback",
		"preflight",
	]:
		await _check_history_panel_restore(outcome)


func _check_history_panel_restore(outcome: String) -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	var first: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	assert_true(await architecture.register_model_instance(first))
	assert_true(await architecture.register_model_instance(second))
	assert_true(await architecture.register_utility_instance(history))
	for value: int in 3:
		history.record(_builder_with_default({ "snapshot": value }))
	var left: Button = Button.new()
	var right: Button = Button.new()
	add_child_autofree(left)
	add_child_autofree(right)
	var binding: GFLifetimeSubscription = history.bind_history_buttons(left, right)
	assert_not_null(binding)
	assert_false(left.disabled)
	var before: Array[GFUndoableCommand] = history.get_undo_history()
	var notices: Array[Dictionary] = []
	assert_eq(
		history.history_changed.connect(notices.append),
		OK
	)
	var data: Dictionary = architecture.get_global_snapshot()["snapshot"]
	data["models"]["concurrent_restore_first_model"]["value"] = 10
	data["models"]["concurrent_restore_second_model"]["value"] = 20
	var rows: Array = []
	for value: int in 5:
		rows.append({ "snapshot": value + 10 })
	data["command_history"]["undo"] = rows
	var observed: Array[int] = []
	var check_busy: Callable = func() -> void:
		var state: Dictionary = history.get_history_state()
		assert_true(history.is_processing_operation)
		assert_true(GFVariantData.get_option_bool(state, "is_processing_operation"))
		assert_eq(
			GFVariantData.get_option_int(state, "undo_count"),
			3
		)
		assert_eq(
			history.get_undo_history(),
			before
		)
		assert_true(notices.is_empty())
		assert_true(left.disabled and right.disabled)
		assert_false(history.undo_last())
		assert_false(history.can_undo())
		var exported: Dictionary = history.serialize_full_history(null)
		assert_eq(
			GFVariantData.get_option_array(
				GFVariantData.get_option_dictionary(exported, "data"),
				"undo"
			).size(),
			3
		)
		observed.append(second.value)
	if outcome == "preflight":
		data["command_history"]["extra"] = true
	else:
		check_busy.call_deferred()
	var build: Callable = func(entry: Dictionary) -> GFUndoableCommand:
		first.observe = check_busy
		return _builder_with_default({ "snapshot": -1 } if outcome == "rollback" else entry)
	var result: Dictionary = await architecture.restore_global_snapshot_async(
		data,
		build,
		{ "max_models_per_frame": 1 }
	)
	first.observe = Callable()
	assert_false(history.is_processing_operation)
	assert_false(left.disabled)
	assert_true(right.disabled)
	assert_eq(
		GFVariantData.get_option_bool(result, "ok"),
		outcome == "success"
	)
	assert_eq(
		GFVariantData.get_option_bool(result, "rolled_back"),
		outcome == "rollback"
	)
	var expected: int = 5 if outcome == "success" else 3
	assert_eq(history.undo_count, expected)
	if outcome == "preflight":
		assert_true(notices.is_empty())
		assert_true(observed.is_empty())
	else:
		assert_eq(
			observed[0],
			0
		)
		assert_gt(
			observed.size(),
			1
		)
		assert_eq(
			notices.size(),
			1
		)
		assert_eq(
			GFVariantData.get_option_int(
				notices[0],
				"undo_count"
			),
			expected
		)
		assert_false(
			GFVariantData.get_option_bool(
				notices[0],
				"is_processing_operation"
			)
		)
	if outcome != "success":
		assert_eq(
			history.get_undo_history(),
			before
		)
	notices.clear()
	var imported: Dictionary = history.deserialize_full_history(
		{ "undo": [], "redo": [] },
		_builder_with_default,
		null
	)
	assert_true(GFVariantData.get_option_bool(imported, "ok"))
	assert_eq(
		notices.size(),
		2
	)
	assert_true(
		GFVariantData.get_option_bool(
			notices[0],
			"is_processing_operation"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			notices[1],
			"is_processing_operation"
		)
	)
	assert_true(binding.cancel())
	architecture.dispose()


func test_restore_compares_the_live_history_after_project_callbacks_and_before_publication() -> void:
	for stepped: bool in [false, true]:
		for change: String in [
			"none",
			"parent",
			"strict",
			"ancestor",
			"same_provider",
			"builder",
			"readback",
		]:
			await _check_restore_history_route(change, stepped)


func _check_restore_history_route(change: String, stepped: bool) -> void:
	var left: GFArchitecture = GFArchitecture.new()
	var right: GFArchitecture = GFArchitecture.new()
	var bridge: GFArchitecture = GFArchitecture.new(left)
	var child: GFArchitecture = GFArchitecture.new(bridge)
	var first: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	var original: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	var other: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(await left.register_utility_instance(original))
	assert_true(await right.register_utility_instance(other))
	assert_true(await child.register_model_instance(first))
	assert_true(await child.register_model_instance(second))
	original.record(_builder_with_default({ "snapshot": 1 }))
	other.record(_builder_with_default({ "snapshot": 55 }))
	var baseline: Array[GFUndoableCommand] = original.get_undo_history()
	var alternative: Array[GFUndoableCommand] = other.get_undo_history()
	var target: Dictionary = {
		"format_version": 1,
		"models": {
			"concurrent_restore_first_model": { "value": 10 },
			"concurrent_restore_second_model": { "value": 20 },
		},
		"command_history": {
			"undo": [
				{ "snapshot": 9 },
			],
			"redo": [],
		},
	}
	var key: StringName = GFArchitecture.SERVICE_COMMAND_HISTORY_STORE
	var move: Callable = func() -> void:
		if stepped:
			assert_eq(first.value, 0)
			assert_eq(second.value, 0)
		elif first.value != 10:
			return
		match change:
			"parent":
				child.set_parent_architecture(right)
			"ancestor":
				bridge.set_parent_architecture(right)
			"strict":
				bridge.strict_dependency_lookup = true
			"same_provider":
				child.set_parent_architecture(left)
		assert_eq(
			child.get_service(key),
			original
		)
		assert_true(original.is_processing_operation)
	if stepped:
		move.call_deferred()
	else:
		first.on_apply = move
	var build: Callable = func(row: Dictionary) -> GFUndoableCommand:
		if change == "builder":
			child.set_parent_architecture(right)
		if change == "readback":
			first.observe = func() -> void:
				bridge.strict_dependency_lookup = true
		return _builder_with_default(row)
	var result: Dictionary
	if stepped:
		result = await child.restore_global_snapshot_async(
			target,
			build,
			{ "max_models_per_frame": 1 }
		)
	else:
		result = child.restore_global_snapshot(target, build)
	first.on_apply = Callable()
	first.observe = Callable()
	var success: bool = change in ["none", "same_provider"]
	assert_eq(
		GFVariantData.get_option_bool(result, "ok"),
		success,
		change
	)
	assert_eq(
		first.value,
		10 if success else 0
	)
	assert_eq(
		second.value,
		20 if success else 0
	)
	assert_false(original.is_processing_operation)
	assert_eq(
		other.get_undo_history(),
		alternative
	)
	var saved: Dictionary = child.get_global_snapshot()
	assert_true(GFVariantData.get_option_bool(saved, "ok"))
	var snapshot: Dictionary = GFVariantData.get_option_dictionary(saved, "snapshot")
	if success:
		assert_eq(snapshot, target)
	else:
		assert_eq(
			original.get_undo_history(),
			baseline
		)
		assert_eq(
			GFVariantData.get_option_string(result, "phase"),
			"commit"
		)
		if change in ["strict", "readback"]:
			assert_false(snapshot.has("command_history"))
		else:
			assert_eq(
				GFVariantData.get_option_dictionary(snapshot, "command_history"),
				{
					"undo": [
						{ "snapshot": 55 },
					],
					"redo": [],
				}
			)
	child.dispose()
	bridge.dispose()
	left.dispose()
	right.dispose()


func test_history_reservation_honors_dependency_visibility_without_freezing_other_services() -> void:
	var key: StringName = GFArchitecture.SERVICE_COMMAND_HISTORY_STORE
	for initially_strict: bool in [false, true]:
		var parent: GFArchitecture = GFArchitecture.new()
		var child: GFArchitecture = GFArchitecture.new(parent)
		var first: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
		var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		assert_true(await child.register_model_instance(first))
		assert_true(await parent.register_utility_instance(history))
		assert_true(parent.register_service(&"other", first))
		child.strict_dependency_lookup = initially_strict
		first.on_apply = func() -> void:
			child.strict_dependency_lookup = not initially_strict
			assert_eq(history.is_processing_operation, not initially_strict)
			assert_eq(
				child.get_service(key) == history,
				not initially_strict
			)
			assert_eq(
				child.get_service(&"other") == first,
				initially_strict
			)
			assert_eq(
				parent.unregister_service(key, history),
				initially_strict
			)
		var result: Dictionary = child.restore_all_models_state(
			{
				"concurrent_restore_first_model": { "value": 11 },
			}
		)
		first.on_apply = Callable()
		assert_true(GFVariantData.get_option_bool(result, "ok"))
		assert_null(child.get_service(key))
		child.dispose()
		parent.dispose()


func test_restore_reserves_inherited_history_before_model_callbacks_and_across_frames() -> void:
	for scope: String in [
		"models",
		"global",
		"history",
	]:
		for use_async: bool in [false, true]:
			await _check_writer_isolation(scope, use_async)


func _check_writer_isolation(scope: String, use_async: bool) -> void:
	var parent: GFArchitecture = GFArchitecture.new()
	var child: GFArchitecture = GFArchitecture.new(parent)
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	var first: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	assert_true(await parent.register_utility_instance(history))
	assert_true(await child.register_model_instance(first))
	assert_true(await child.register_model_instance(second))
	var original: GFUndoableCommand = GFUndoableCommand.new()
	history.record(original)
	var checkpoint: Dictionary = history.create_history_checkpoint()
	var old_write: Callable = checkpoint["restore"]
	var intruder: PendingDelta = PendingDelta.new()
	intruder.model = first
	var hits: Array[int] = []
	var attempt: Callable = func() -> void:
		hits.append(first.value)
		assert_true(history.is_processing_operation)
		assert_true(
			GFVariantData.get_option_bool(
				history.get_global_history_state(),
				"busy"
			)
		)
		assert_false(history.can_undo())
		assert_false(history.undo_last())
		assert_false(history.redo())
		assert_false(
			is_same(
				old_write.call(),
				true
			)
		)
		assert_true(history.create_history_checkpoint().is_empty())
		assert_true(history.begin_global_history_restore().is_empty())
		history.clear()
		history.record(GFUndoableCommand.new())
		history.max_history_size = 0
		assert_eq(history.undo_count, 1)
		assert_same(
			history.get_undo_history()[0],
			original
		)
		assert_false(parent.unregister_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE))
		assert_false(
			child.register_service(
				GFArchitecture.SERVICE_COMMAND_HISTORY_STORE,
				PassiveHistoryStore.new()
			)
		)
		assert_true(child.register_service(&"unrelated", second))
		assert_true(child.unregister_service(&"unrelated", second))
		var rejected: Dictionary = history.deserialize_full_history(
			{ "undo": [], "redo": [] },
			_builder_with_default,
			null
		)
		assert_eq(
			GFVariantData.get_option_string(rejected, "error_kind"),
			"busy"
		)
		@warning_ignore("missing_await")
		history.execute_command(intruder)
	first.on_apply = attempt
	var models: Dictionary = {
		"concurrent_restore_first_model": { "value": 10 },
		"concurrent_restore_second_model": { "value": 20 },
	}
	var data: Dictionary = { "format_version": 1, "models": models }
	if scope == "history":
		data["command_history"] = {
			"undo": [
				{ "snapshot": 8 },
			],
			"redo": [],
		}
	var build: Callable = func(row: Dictionary) -> GFUndoableCommand:
		attempt.call()
		return _builder_with_default(row)
	var options: Dictionary = { "max_models_per_frame": 1 }
	if use_async:
		var between: Callable = func() -> void:
			assert_eq(second.value, 0)
			attempt.call()
			assert_false(await parent.unregister_utility(GFCommandHistoryUtility))
		between.call_deferred()
	var result: Dictionary
	if scope == "models":
		result = await child.restore_all_models_state_async(models, options) if use_async else child.restore_all_models_state(models)
	else:
		result = await child.restore_global_snapshot_async(
			data,
			build,
			options
		) if use_async else child.restore_global_snapshot(data, build)
	first.on_apply = Callable()
	assert_true(
		GFVariantData.get_option_bool(result, "ok"),
		str(result)
	)
	assert_eq(
		hits.size(),
		1 + int(use_async) + int(scope == "history")
	)
	assert_eq(first.value, 10)
	assert_eq(second.value, 20)
	assert_false(history.is_processing_operation)
	assert_eq(history.undo_count, 1)
	assert_true(history.undo_last())
	assert_eq(first.value, 10)
	assert_true(parent.unregister_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE))
	child.dispose()
	parent.dispose()


func test_model_restore_requires_idle_writer_and_pins_even_an_empty_history_slot() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	assert_true(await architecture.register_model_instance(first))
	var key: StringName = GFArchitecture.SERVICE_COMMAND_HISTORY_STORE
	var models: Dictionary = {
		"concurrent_restore_first_model": { "value": 11 },
	}
	var data: Dictionary = { "format_version": 1, "models": models }
	var legacy: PassiveHistoryStore = PassiveHistoryStore.new()
	assert_true(architecture.register_service(key, legacy))
	for phase: StringName in [&"validate", &"busy"]:
		var results: Array[Dictionary] = [
			architecture.restore_all_models_state(models),
			await architecture.restore_all_models_state_async(models),
			architecture.restore_global_snapshot(data),
			await architecture.restore_global_snapshot_async(data),
		]
		for result: Dictionary in results:
			assert_eq(
				GFVariantData.get_option_string_name(result, "phase"),
				phase
			)
		assert_true(first.writes.is_empty())
		if phase == &"validate":
			assert_true(architecture.unregister_service(key))
			var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
			var delayed: PendingDelta = PendingDelta.new()
			delayed.model = first
			assert_true(await architecture.register_utility_instance(history))
			@warning_ignore("missing_await")
			history.execute_command(delayed)
			delayed.finish.call_deferred()
	await get_tree().process_frame
	assert_true(architecture.unregister_service(key))
	# 服务位空了，仍注册在本架构的旧历史仍拥有当前 Model。
	assert_true(
		is_same(
			architecture.restore_all_models_state(models)["ok"],
			false
		)
	)
	assert_true(await architecture.unregister_utility(GFCommandHistoryUtility))
	first.on_apply = func() -> void:
		assert_false(architecture.register_service(key, legacy))
	assert_true(
		GFVariantData.get_option_bool(
			architecture.restore_all_models_state(models),
			"ok"
		)
	)
	first.on_apply = Callable()
	assert_true(architecture.register_service(key, legacy))
	architecture.dispose()


func test_frozen_capture_keeps_the_original_command_at_every_position_and_versioned_capture_rejects_changes() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(await architecture.register_model_instance(ConcurrentRestoreFirstModel.new()))
	assert_true(await architecture.register_model_instance(ConcurrentRestoreSecondModel.new()))
	assert_true(await architecture.register_utility_instance(history))
	for placement: String in [
		"top",
		"bottom",
		"redo",
		"again",
	]:
		for versioned: bool in [false, true]:
			history.clear()
			var cmd: GFUndoableCommand = GFUndoableCommand.new()
			assert_true(
				GFVariantData.get_option_bool(
					cmd.try_set_snapshot_blocking(10),
					"ok"
				)
			)
			history.record(cmd)
			if placement == "bottom":
				history.record(GFUndoableCommand.new())
			elif placement == "redo":
				assert_true(history.undo_last())
			elif placement == "again":
				assert_true(
					GFVariantData.get_option_bool(
						cmd.try_set_snapshot_blocking(10),
						"ok"
					)
				)
			var options: Dictionary = { "max_models_per_frame": 1 }
			if versioned:
				options["history_steps_per_frame"] = 256
			cmd.try_set_snapshot_blocking.call_deferred(22)
			var saved: Dictionary = await architecture.get_global_snapshot_async(options)
			assert_true(
				is_same(
					cmd.get_snapshot(),
					22
				)
			)
			if versioned:
				assert_eq(
					GFVariantData.get_option_string_name(saved, "phase"),
					&"source_changed"
				)
			else:
				var stack: String = "redo" if placement == "redo" else "undo"
				assert_true(
					is_same(
						saved["snapshot"]["command_history"][stack][0]["snapshot"],
						10
					)
				)
	architecture.dispose()


func test_projected_values_and_real_lookalikes_under_shared_parents() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: LinkedModel = LinkedModel.new()
	assert_true(await architecture.register_model_instance(model))
	var point: Dictionary = {
		"x": 0.0,
		"y": 0.0,
		"z": 0.0,
	}
	var block: Array = [
		Vector3.ZERO,
		Vector3.ZERO,
		point,
		point,
		point.duplicate(),
		PackedVector3Array([Vector3.ZERO, Vector3.ZERO]),
		Vector2.ZERO,
		Vector4.ZERO,
		Color.WHITE,
	]
	model.state = {
		"right": block,
		"left": block,
		"point": point,
	}
	var captured: Dictionary = await architecture.get_global_snapshot_async()
	assert_true(GFVariantData.get_option_bool(captured, "ok"))
	var state: Dictionary = captured["snapshot"]["models"]["linked"]
	assert_eq(
		state.size(),
		3
	)
	assert_true(
		is_same(
			state["right"],
			state["left"]
		)
	)
	var rows: Array = state["left"]
	var components: Dictionary = rows[0]
	assert_eq(components, point)
	assert_false(
		is_same(
			rows[0],
			rows[1]
		)
	)
	assert_false(
		is_same(
			rows[0],
			rows[2]
		)
	)
	assert_true(
		is_same(
			rows[2],
			rows[3]
		)
	)
	assert_true(
		is_same(
			rows[2],
			state["point"]
		)
	)
	assert_false(
		is_same(
			rows[2],
			rows[4]
		)
	)
	assert_false(
		is_same(
			rows[5][0],
			rows[5][1]
		)
	)
	model.state = {}
	model.rebuild_values = true
	var applied: Dictionary = await architecture.restore_all_models_state_async({ "linked": state })
	assert_true(
		GFVariantData.get_option_bool(applied, "ok"),
		str(applied)
	)
	assert_true(model.state["left"][0] is Vector3)
	model.split = true
	model.rebuild_values = false
	var rejected: Dictionary = architecture.restore_all_models_state({ "linked": state })
	assert_false(GFVariantData.get_option_bool(rejected, "ok"))
	assert_false(GFVariantData.get_option_bool(rejected, "rolled_back"))
	architecture.dispose()


func test_value_tree_restore_detaches_typed_targets_and_restores_borrowed_edges_after_in_place_failure() -> void:
	for asynchronous: bool in [false, true]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var model: TreeRestoreModel = TreeRestoreModel.new()
		assert_true(await architecture.register_model_instance(model))
		var cells: Array[int] = [10]
		var typed: Dictionary[StringName, int] = { &"amount": 3 }
		var packed: PackedInt32Array = PackedInt32Array([10])
		var target: Dictionary = {
			"tree": {
				"a": cells,
				"b": cells,
				"typed": typed,
				"p": packed,
				"q": packed,
			},
		}
		var applied: Dictionary = await architecture.restore_all_models_state_async(target) if asynchronous else architecture.restore_all_models_state(target)
		assert_true(GFVariantData.get_option_bool(applied, "ok"))
		var restored: Array = model.state["a"]
		var fields: Dictionary = model.state["typed"]
		assert_true(restored.is_same_typed(cells))
		assert_true(fields.is_same_typed(typed))
		assert_true(model.state["p"] is PackedInt32Array)
		restored[0] = 99
		model.state["p"][0] = 88
		assert_eq(
			GFVariantData.to_int(model.state["b"][0]),
			10
		)
		assert_eq(
			GFVariantData.to_int(model.state["q"][0]),
			10
		)
		assert_eq(
			cells[0],
			10
		)
		assert_eq(
			packed[0],
			10
		)
		model.state = {
			"a": cells,
			"b": cells,
			"c": cells.duplicate(),
			"p": packed,
			"q": packed,
			"typed": typed,
		}
		var captured: Dictionary = await architecture.get_global_snapshot_async()
		assert_true(GFVariantData.get_option_bool(captured, "ok"))
		var projected: Dictionary = captured["snapshot"]["models"]["tree"]
		assert_false(
			is_same(
				projected["a"],
				projected["b"]
			)
		)
		var bad: Dictionary = captured["snapshot"]
		bad["models"]["tree"] = { "reject": true }
		var failed: Dictionary = await architecture.restore_global_snapshot_async(bad) if asynchronous else architecture.restore_global_snapshot(bad)
		assert_false(GFVariantData.get_option_bool(failed, "ok"))
		assert_true(
			GFVariantData.get_option_bool(failed, "rolled_back"),
			str(failed)
		)
		assert_eq(model.writes, 3)
		assert_eq(
			cells[0],
			10
		)
		assert_eq(
			packed[0],
			10
		)
		assert_eq(
			typed[&"amount"],
			3
		)
		model.state["a"][0] = 42
		model.state["p"][0] = 43
		assert_eq(
			GFVariantData.to_int(model.state["b"][0]),
			42
		)
		assert_eq(
			GFVariantData.to_int(model.state["c"][0]),
			10
		)
		assert_eq(
			GFVariantData.to_int(model.state["q"][0]),
			43
		)
		assert_eq(
			GFVariantData.to_int(projected["a"][0]),
			10
		)
		model.split_rollback = true
		var split: Dictionary = architecture.restore_global_snapshot(bad)
		assert_false(GFVariantData.get_option_bool(split, "ok"))
		assert_false(GFVariantData.get_option_bool(split, "rolled_back"))
		architecture.dispose()


class EditingModel extends GFModel:
	var live: Dictionary = {}
	var freeze_child: bool = true
	var detach_on_rollback: bool = false


	func get_save_key() -> StringName:
		return &"editing"


	func uses_snapshot_value_tree() -> bool:
		return true


	func to_dict() -> Dictionary:
		return live


	func from_dict(data: Dictionary) -> void:
		if freeze_child and not is_same(live, data):
			var child: Variant = live["items"]
			if child is Dictionary:
				var fields: Dictionary = child
				fields.make_read_only()
			else:
				var items: Array = child
				items.make_read_only()
		live = data.duplicate() if detach_on_rollback else data


func test_rollback_restores_editability_of_borrowed_root_children() -> void:
	for asynchronous: bool in [false, true]:
		for dictionary: bool in [false, true]:
			for mode: String in [
				"freeze",
				"normal",
				"readonly",
				"detach",
			]:
				var architecture: GFArchitecture = GFArchitecture.new()
				var doc: EditingModel = EditingModel.new()
				var fields: Dictionary[String, int] = { "id": 10 }
				var items: Array[int] = [10]
				if mode == "readonly":
					fields.make_read_only()
					items.make_read_only()
				if dictionary:
					doc.live["items"] = fields
				else:
					doc.live["items"] = items
				doc.freeze_child = mode != "normal"
				doc.detach_on_rollback = mode == "detach"
				var held: Dictionary = doc.live
				assert_true(await architecture.register_model_instance(doc))
				assert_true(await architecture.register_model_instance(FailingApplyModel.new()))
				var target: Dictionary = {
					"editing": {
						"items": [20],
					},
					"failing_apply_model": { "value": 200 },
				}
				var result: Dictionary = await architecture.restore_all_models_state_async(
					target,
					{ "max_models_per_frame": 1 }
				) if asynchronous else architecture.restore_all_models_state(target)
				assert_false(GFVariantData.get_option_bool(result, "ok"))
				assert_eq(
					GFVariantData.get_option_bool(result, "rolled_back"),
					mode != "detach",
					str(result)
				)
				if mode == "detach":
					assert_string_contains(
						GFVariantData.get_option_string(result, "error"),
						"editing"
					)
				else:
					assert_true(is_same(held, doc.live))
				if dictionary:
					var restored: Dictionary[String, int] = doc.live["items"]
					assert_eq(
						restored["id"],
						10
					)
					assert_eq(
						restored.is_read_only(),
						mode == "readonly"
					)
					if not restored.is_read_only():
						restored["id"] = 11
						assert_true(
							is_same(
								held["items"]["id"],
								11
							)
						)
				else:
					var restored: Array[int] = doc.live["items"]
					assert_eq(
						restored[0],
						10
					)
					assert_eq(
						restored.is_read_only(),
						mode == "readonly"
					)
					if not restored.is_read_only():
						restored.append(11)
						assert_true(
							is_same(
								held["items"][1],
								11
							)
						)
				architecture.dispose()


class BorrowedWallet extends GFModel:
	var state: Dictionary = { "coins": 5 }
	var detach: bool = false


	func get_save_key() -> StringName:
		return &"wallet"


	func uses_snapshot_value_tree() -> bool:
		return true


	func to_dict() -> Dictionary:
		return state


	func from_dict(data: Dictionary) -> void:
		if data.has("reject"):
			state.clear()
			state = { "coins": -1 }
			return
		state = data.duplicate() if detach else data


func test_rollback_keeps_a_borrowed_root_and_detects_an_equal_but_detached_copy() -> void:
	for asynchronous: bool in [false, true]:
		for global: bool in [false, true]:
			for detach: bool in [false, true]:
				var architecture: GFArchitecture = GFArchitecture.new()
				var wallet: BorrowedWallet = BorrowedWallet.new()
				wallet.detach = detach
				assert_true(await architecture.register_model_instance(wallet))
				var held: Dictionary = wallet.state
				var models: Dictionary = {
					"wallet": { "reject": true },
				}
				var result: Dictionary
				if global:
					var snapshot: Dictionary = { "format_version": 1, "models": models }
					result = await architecture.restore_global_snapshot_async(snapshot) if asynchronous else architecture.restore_global_snapshot(snapshot)
				else:
					result = await architecture.restore_all_models_state_async(models) if asynchronous else architecture.restore_all_models_state(models)
				assert_true(
					is_same(
						result.get("ok"),
						false
					)
				)
				assert_true(
					is_same(
						result.get("rolled_back"),
						not detach
					),
					str(result)
				)
				assert_true(
					is_same(
						held.get("coins"),
						5
					)
				)
				assert_eq(
					is_same(held, wallet.state),
					not detach
				)
				wallet.state["coins"] = 7
				assert_true(
					is_same(
						held.get("coins"),
						5 if detach else 7
					)
				)
				architecture.dispose()


func test_value_tree_restore_rejects_over_limit_or_cyclic_inputs_before_from_dict() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: TreeRestoreModel = TreeRestoreModel.new()
	assert_true(await architecture.register_model_instance(model))
	assert_true(architecture.configure_model_snapshot_limits({ "max_depth": 3, "max_nodes": 8 }))
	var cycle: Array = []
	cycle.append(cycle)
	for bad: Variant in [
		cycle,
		[
			[
				[
					[
						[1],
					],
				],
			],
		],
		PackedInt32Array(
			[
				1,
				2,
				3,
				4,
				5,
				6,
				7,
			]
		),
	]:
		var result: Dictionary = await architecture.restore_all_models_state_async(
			{
				"tree": { "bad": bad },
			}
		)
		assert_false(GFVariantData.get_option_bool(result, "ok"))
		assert_eq(model.writes, 0)
	cycle.clear()
	architecture.dispose()


func test_packed_snapshot_links_survive_all_capture_paths_and_model_rollback() -> void:
	for mode: String in [
		"sync",
		"async",
		"stepped",
	]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var model: LinkedModel = LinkedModel.new()
		var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		assert_true(await architecture.register_model_instance(model))
		assert_true(await architecture.register_utility_instance(history))
		var cells: PackedInt32Array = PackedInt32Array([10])
		var state: Dictionary = {
			"a": cells,
			"b": cells,
			"c": cells.duplicate(),
		}
		model.state = state
		history.record(_builder_with_default({ "snapshot": state }))
		var saved: Dictionary
		if mode == "sync":
			saved = architecture.get_global_snapshot()
		else:
			var options: Dictionary = { "history_steps_per_frame": 3 } if mode == "stepped" else {}
			saved = await architecture.get_global_snapshot_async(options)
		assert_true(
			GFVariantData.get_option_bool(saved, "ok"),
			mode
		)
		var data: Dictionary = saved["snapshot"]
		var projected: Dictionary = data["models"]["linked"]
		var entry: Dictionary = data["command_history"]["undo"][0]["snapshot"]
		for part: Dictionary in [projected, entry]:
			assert_true(
				is_same(
					part["a"],
					part["b"]
				),
				mode
			)
			assert_false(
				is_same(
					part["a"],
					part["c"]
				),
				mode
			)
		var bad: Dictionary = {
			"linked": { "fail": true },
		}
		var denied: Dictionary = architecture.restore_all_models_state(bad)
		assert_eq(
			GFVariantData.get_option_string_name(denied, "phase"),
			&"validate"
		)
		assert_true(is_same(model.state, state))
		var switch: Dictionary = { "start_new_timeline": true }
		var failed: Dictionary = architecture.restore_all_models_state(bad, switch) if mode == "sync" else await architecture.restore_all_models_state_async(bad, switch)
		assert_false(GFVariantData.get_option_bool(failed, "ok"))
		assert_true(GFVariantData.get_option_bool(failed, "rolled_back"))
		_check_packed_links(model.state)
		assert_eq(
			cells[0],
			10
		)
		data["models"]["linked"] = state
		data["command_history"]["undo"][0]["snapshot"] = state
		var restored: Dictionary = architecture.restore_global_snapshot(data, _builder_with_default) if mode == "sync" else await architecture.restore_global_snapshot_async(data, _builder_with_default)
		assert_true(GFVariantData.get_option_bool(restored, "ok"))
		_check_packed_links(model.state)
		var command: GFUndoableCommand = history.get_undo_history()[0]
		var restored_snapshot: Dictionary = command.get_snapshot()
		_check_packed_links(restored_snapshot)
		assert_eq(
			cells[0],
			10
		)
		model.break_packed_links = true
		var loss: Dictionary = architecture.restore_all_models_state(bad, switch)
		assert_false(GFVariantData.get_option_bool(loss, "rolled_back"))
		architecture.dispose()


func _check_packed_links(state: Dictionary) -> void:
	assert_true(state["a"] is PackedInt32Array)
	assert_true(
		is_same(
			state["a"],
			state["b"]
		)
	)
	assert_false(
		is_same(
			state["a"],
			state["c"]
		)
	)
	assert_true(
		is_same(
			state["a"][0],
			10
		)
	)
	state["a"][0] = 42
	assert_true(
		is_same(
			state["b"][0],
			42
		)
	)
	assert_true(
		is_same(
			state["c"][0],
			10
		)
	)


func test_packed_snapshot_comparison_uses_identity_for_every_packed_container_kind() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: LinkedModel = LinkedModel.new()
	assert_true(await architecture.register_model_instance(model))
	for shared: Variant in [
		PackedByteArray([1]),
		PackedInt32Array([1]),
		PackedInt64Array([1]),
		PackedFloat32Array([1]),
		PackedFloat64Array([1]),
		PackedStringArray(["one"]),
		PackedVector2Array([Vector2.ONE]),
		PackedVector3Array([Vector3.ONE]),
		PackedVector4Array([Vector4.ONE]),
		PackedColorArray([Color.WHITE]),
		PackedInt32Array(),
	]:
		var target: Dictionary = {
			"linked": {
				"a": shared,
				"b": shared,
				"c": GFVariantData.duplicate_variant(shared),
			},
		}
		var result: Dictionary = architecture.restore_all_models_state(target)
		assert_true(
			GFVariantData.get_option_bool(result, "ok"),
			type_string(typeof(shared))
		)
		assert_true(
			is_same(
				model.state["a"],
				model.state["b"]
			)
		)
		assert_false(
			is_same(
				model.state["a"],
				model.state["c"]
			)
		)
		assert_false(
			is_same(
				model.state["a"],
				shared
			)
		)
		var saved: Dictionary = architecture.get_global_snapshot()
		var view: Dictionary = saved["snapshot"]["models"]["linked"]
		assert_true(
			is_same(
				view["a"],
				view["b"]
			)
		)
		assert_false(
			is_same(
				view["a"],
				view["c"]
			)
		)
	architecture.dispose()


func test_global_round_trip_checks_shared_and_equal_distinct_containers_per_model_and_entry() -> void:
	for use_async: bool in [false, true]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var model: LinkedModel = LinkedModel.new()
		var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		assert_true(await architecture.register_model_instance(model))
		assert_true(await architecture.register_utility_instance(history))
		var shared: Dictionary = { "hp": 9 }
		var pair: Array = [
			shared,
			shared,
			shared.duplicate(),
		]
		model.state = { "left": pair, "right": pair }
		history.record(_builder_with_default({ "snapshot": model.state }))
		var saved: Dictionary = await architecture.get_global_snapshot_async() if use_async else architecture.get_global_snapshot()
		var data: Dictionary = saved["snapshot"]
		shared["hp"] = 42
		history.clear()
		model.state = {}
		var restored: Dictionary = await architecture.restore_global_snapshot_async(data, _builder_with_default) if use_async else architecture.restore_global_snapshot(data, _builder_with_default)
		assert_true(GFVariantData.get_option_bool(restored, "ok"))
		var cmd: GFUndoableCommand = history.get_undo_history()[0]
		var live: Dictionary = cmd.get_snapshot()
		_check_links(live)
		_check_links(model.state)
		assert_true(
			is_same(
				data["models"]["linked"]["left"][0]["hp"],
				9
			)
		)
		assert_true(
			is_same(
				data["command_history"]["undo"][0]["snapshot"]["left"][0]["hp"],
				9
			)
		)
		var split: Callable = func(row: Dictionary) -> GFUndoableCommand:
			return _builder_with_default(row.duplicate(true))
		var failed: Dictionary = await architecture.restore_global_snapshot_async(data, split) if use_async else architecture.restore_global_snapshot(data, split)
		assert_false(GFVariantData.get_option_bool(failed, "ok"))
		assert_true(GFVariantData.get_option_bool(failed, "rolled_back"))
		assert_same(
			history.get_undo_history()[0],
			cmd
		)
		assert_true(
			is_same(
				model.state["right"][1]["hp"],
				0
			)
		)
		assert_true(
			is_same(
				model.state["left"],
				model.state["right"]
			)
		)
		assert_true(
			is_same(
				model.state["left"][0],
				model.state["right"][1]
			)
		)
		model.split = true
		var models: Dictionary = data["models"]
		assert_true(
			is_same(
				models["linked"]["left"],
				models["linked"]["right"]
			)
		)
		var loss: Dictionary = architecture.restore_all_models_state(models)
		assert_false(GFVariantData.get_option_bool(loss, "ok"))
		assert_false(GFVariantData.get_option_bool(loss, "rolled_back"))
		architecture.dispose()


func _check_links(value: Dictionary) -> void:
	assert_true(
		is_same(
			value["left"],
			value["right"]
		)
	)
	assert_true(
		is_same(
			value["left"][0],
			value["left"][1]
		)
	)
	assert_false(
		is_same(
			value["left"][0],
			value["left"][2]
		)
	)
	value["left"][0]["hp"] = 0
	assert_true(
		is_same(
			value["right"][1]["hp"],
			0
		)
	)
	assert_true(
		is_same(
			value["right"][2]["hp"],
			9
		)
	)


func test_default_async_capture_discards_history_changed_during_materialization_and_rejects_notification_reentry() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(await architecture.register_model_instance(ConcurrentRestoreFirstModel.new()))
	assert_true(await architecture.register_model_instance(ConcurrentRestoreSecondModel.new()))
	assert_true(await architecture.register_utility_instance(history))
	var observations: Array[Dictionary] = []
	var observe: Callable = func(_state: Dictionary) -> void:
		observations.append(architecture.get_global_snapshot())
	var _connected: Error = history.history_changed.connect(observe) as Error
	var command: GFUndoableCommand = GFUndoableCommand.new()
	assert_true(
		is_same(
			command.try_set_snapshot_blocking(3).get("ok"),
			true
		)
	)
	history.record(command)
	assert_false(observations.is_empty())
	for result: Dictionary in observations:
		_assert_capture_busy_result(result, "history_changed")
	history.history_changed.disconnect(observe)
	history.clear.call_deferred()
	var stale: Dictionary = await architecture.get_global_snapshot_async({ "max_models_per_frame": 1 })
	assert_true(
		is_same(
			stale.get("phase"),
			&"source_changed"
		)
	)
	assert_false(stale.has("snapshot"))
	assert_eq(history.undo_count, 0)
	assert_true(
		is_same(
			architecture.get_global_snapshot().get("ok"),
			true
		)
	)
	architecture.dispose()


func test_history_wait_is_bounded_cancellable_and_does_not_lock_or_switch_services() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var key: StringName = GFArchitecture.SERVICE_COMMAND_HISTORY_STORE
	var store: ObservedHistory = ObservedHistory.new()
	store.state["busy"] = true
	assert_true(architecture.register_service(key, store))
	for invalid: Variant in [
		null,
		true,
		{},
		{ "max_frames": 0 },
		{ "max_frames": 1.5 },
		{ "max_frames": 1, "cancel_token": true },
	]:
		var rejected: Dictionary = await architecture.get_global_snapshot_async({ "history_wait": invalid })
		assert_true(
			is_same(
				rejected.get("phase"),
				&"validate"
			)
		)
	var wait_options: Dictionary = {
		"history_wait": { "max_frames": 2 },
	}
	var timeout: Dictionary = await architecture.get_global_snapshot_async(wait_options)
	assert_true(
		is_same(
			timeout.get("phase"),
			&"timeout"
		)
	)
	assert_false(timeout.has("snapshot"))
	var source: GFCancellationSource = GFCancellationSource.new()
	var cancellable: Dictionary = {
		"history_wait": { "max_frames": 8, "cancel_token": source.get_token() },
	}
	source.cancel.call_deferred()
	for _attempt: int in 2:
		var cancelled: Dictionary = await architecture.get_global_snapshot_async(cancellable)
		assert_true(
			is_same(
				cancelled.get("phase"),
				&"cancelled"
			)
		)
		assert_false(cancelled.has("snapshot"))
	var replacement: ObservedHistory = ObservedHistory.new()
	var replace: Callable = func() -> void:
		assert_true(architecture.unregister_service(key, store))
		assert_true(architecture.register_service(key, replacement))
		assert_true(
			is_same(
				architecture.get_global_snapshot().get("ok"),
				true
			)
		)
	replace.call_deferred()
	var changed: Dictionary = await architecture.get_global_snapshot_async(wait_options)
	assert_true(
		is_same(
			changed.get("phase"),
			&"source_changed"
		)
	)
	assert_false(changed.has("snapshot"))
	assert_eq(store.reads, 0)
	architecture.dispose()


func test_global_save_rejects_missing_or_invalid_state_and_rechecks_even_for_unchanged_data() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var key: StringName = GFArchitecture.SERVICE_COMMAND_HISTORY_STORE
	var old: ExportOnlyHistory = ExportOnlyHistory.new()
	assert_true(architecture.register_service(key, old))
	assert_true(
		is_same(
			architecture.get_global_snapshot().get("phase"),
			&"validate"
		)
	)
	assert_eq(old.reads, 0)
	assert_true(architecture.unregister_service(key, old))
	var store: ObservedHistory = ObservedHistory.new()
	assert_true(architecture.register_service(key, store))
	for invalid: Dictionary in [
		{},
		{ "busy": 1, "revision": 0 },
		{ "busy": false, "revision": -1 },
		{ "busy": false, "revision": "1" },
	]:
		store.state = invalid
		var result: Dictionary = await architecture.get_global_snapshot_async()
		assert_true(
			is_same(
				result.get("phase"),
				&"validate"
			)
		)
		assert_false(result.has("snapshot"))
	assert_eq(store.reads, 0)
	store.state = { "busy": false, "revision": 1 }
	store.advance = true
	for result: Dictionary in [architecture.get_global_snapshot(), await architecture.get_global_snapshot_async()]:
		assert_true(
			is_same(
				result.get("phase"),
				&"source_changed"
			)
		)
		assert_false(result.has("snapshot"))
	store.advance = false
	assert_true(
		is_same(
			architecture.get_global_snapshot().get("ok"),
			true
		)
	)
	architecture.dispose()


func test_versioned_capture_spreads_both_transfer_and_json_work_across_frames() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(await architecture.register_utility_instance(history))
	var command: GFUndoableCommand = GFUndoableCommand.new()
	var values: Array = range(10_000)
	values.append(
		{
			&"points": PackedVector3Array([Vector3.ONE, Vector3.ZERO]),
		}
	)
	assert_true(
		is_same(
			command.try_set_snapshot_blocking(values).get("ok"),
			true
		)
	)
	history.record(command)
	var frame: int = Engine.get_process_frames()
	var frozen: Dictionary = await architecture.get_global_snapshot_async({ "max_models_per_frame": 1 })
	assert_eq(
		Engine.get_process_frames(),
		frame
	)
	assert_true(
		is_same(
			frozen.get("ok"),
			true
		)
	)
	var options: Dictionary = { "history_steps_per_frame": 1024 }
	var stepped: Dictionary = await architecture.get_global_snapshot_async(options)
	assert_gt(
		Engine.get_process_frames() - frame,
		10
	)
	assert_eq(stepped, frozen)
	assert_true(architecture.configure_global_history_limits({ "max_nodes": 8 }))
	var rejected: Dictionary = await architecture.get_global_snapshot_async(options)
	assert_true(
		is_same(
			rejected.get("ok"),
			false
		)
	)
	assert_false(rejected.has("snapshot"))
	for invalid: Dictionary in [
		{ "history_steps_per_frame": 0 },
		{ "capture_retries": 1 },
		{ "history_steps_per_frame": 1, "capture_retries": -1 },
	]:
		var result: Dictionary = await architecture.get_global_snapshot_async(invalid)
		assert_true(
			is_same(
				result.get("phase"),
				&"validate"
			)
		)
	architecture.dispose()


func test_versioned_capture_detects_model_and_history_changes_and_retries_only_when_requested() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history))
	var command: GFUndoableCommand = GFUndoableCommand.new()
	assert_true(
		is_same(
			command.try_set_snapshot_blocking(range(200)).get("ok"),
			true
		)
	)
	history.record(command)
	var options: Dictionary = { "history_steps_per_frame": 128 }
	var mutate: Callable = func() -> void:
		assert_false(architecture.configure_model_snapshot_limits({ "max_nodes": 1 }))
		assert_true(
			is_same(
				architecture.get_global_snapshot().get("phase"),
				&"busy"
			)
		)
		model.value = 7
	mutate.call_deferred()
	var changed: Dictionary = await architecture.get_global_snapshot_async(options)
	assert_true(
		is_same(
			changed.get("phase"),
			&"source_changed"
		)
	)
	assert_false(changed.has("snapshot"))
	command.try_set_snapshot_blocking.call_deferred(10)
	var stale: Dictionary = await architecture.get_global_snapshot_async(options)
	assert_true(
		is_same(
			stale.get("phase"),
			&"source_changed"
		)
	)
	assert_false(stale.has("snapshot"))
	options["capture_retries"] = 1
	history.clear.call_deferred()
	var retried: Dictionary = await architecture.get_global_snapshot_async(options)
	assert_true(
		is_same(
			retried.get("ok"),
			true
		)
	)
	assert_eq(
		retried,
		architecture.get_global_snapshot()
	)
	architecture.dispose()


func test_versioned_capture_discards_every_unstable_attempt_and_stops_at_the_retry_limit() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: UnstableCaptureModel = UnstableCaptureModel.new()
	assert_true(await architecture.register_model_instance(model))
	var result: Dictionary = await architecture.get_global_snapshot_async({ "history_steps_per_frame": 1, "capture_retries": 2 })
	assert_true(
		is_same(
			result.get("ok"),
			false
		)
	)
	assert_true(
		is_same(
			result.get("phase"),
			&"source_changed"
		)
	)
	assert_false(result.has("snapshot"))
	assert_eq(model.reads, 6)
	assert_true(architecture.configure_model_snapshot_limits({}))
	architecture.dispose()


func test_global_history_round_trip_above_the_general_json_node_limit() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
	assert_true(await architecture.register_utility_instance(history))
	var cmd: GFUndoableCommand = GFUndoableCommand.new()
	var values: Array = range(18_000)
	var captured: Dictionary = cmd.try_set_snapshot_blocking(values)
	assert_true(GFVariantData.get_option_bool(captured, "ok"))
	history.record(cmd)
	var saved: Dictionary = architecture.get_global_snapshot()
	assert_true(GFVariantData.get_option_bool(saved, "ok"))
	var data: Dictionary = saved["snapshot"]
	history.clear()
	var builder: Callable = func(row: Dictionary) -> GFUndoableCommand:
		var restored: GFUndoableCommand = GFUndoableCommand.new()
		var result: Dictionary = restored.try_set_snapshot_blocking(row["snapshot"])
		return restored if result["ok"] else null
	var applied: Dictionary = await architecture.restore_global_snapshot_async(data, builder)
	assert_true(GFVariantData.get_option_bool(applied, "ok"))
	var actual: Array = history.get_undo_history()[0].get_snapshot()
	assert_eq(actual, values)
	architecture.dispose()


func test_global_history_limits_cover_the_complete_envelope_and_remain_fixed_until_commit() -> void:
	for use_async: bool in [false, true]:
		var architecture: GFArchitecture = GFArchitecture.new()
		var history: GFCommandHistoryUtility = GFCommandHistoryUtility.new()
		var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
		assert_true(await architecture.register_model_instance(model))
		assert_true(await architecture.register_utility_instance(history))
		var cmd: GFUndoableCommand = GFUndoableCommand.new()
		var values: Array = range(12)
		var saved: Dictionary = cmd.try_set_snapshot_blocking(values)
		assert_true(GFVariantData.get_option_bool(saved, "ok"))
		history.record(cmd)
		var capture: Dictionary = (await architecture.get_global_snapshot_async() if use_async else architecture.get_global_snapshot())
		assert_true(GFVariantData.get_option_bool(capture, "ok"))
		var data: Dictionary = capture["snapshot"]
		var payload: Dictionary = data["command_history"]
		var exact: Dictionary = {
			"max_nodes": values.size() + 5,
			"max_collection_items": values.size() + 4,
			"max_depth": 4,
			"max_bytes": JSON.stringify(payload).to_utf8_buffer().size(),
		}
		var calls: Array[int] = [0]
		var builder: Callable = func(row: Dictionary) -> GFUndoableCommand:
			calls[0] += 1
			assert_false(architecture.configure_global_history_limits({ "max_nodes": 1 }))
			var restored: GFUndoableCommand = GFUndoableCommand.new()
			var result: Dictionary = restored.try_set_snapshot_blocking(row["snapshot"])
			return restored if result["ok"] else null
		for key: String in exact:
			var short: Dictionary = exact.duplicate()
			short[key] -= 1
			assert_true(architecture.configure_global_history_limits(short))
			short[key] += 1
			assert_false(architecture.configure_global_history_limits({ "max_nodes": 0 }))
			assert_false(architecture.configure_global_history_limits({ "max_depth": 49 }))
			assert_false(architecture.configure_global_history_limits({ "unknown": 1 }))
			var failed: Dictionary = (await architecture.get_global_snapshot_async() if use_async else architecture.get_global_snapshot())
			assert_false(
				failed.has("snapshot"),
				key
			)
			assert_string_contains(
				GFVariantData.get_option_string(failed, "error"),
				key
			)
			var rejected: Dictionary = (await architecture.restore_global_snapshot_async(data, builder) if use_async else architecture.restore_global_snapshot(data, builder))
			assert_eq(
				GFVariantData.get_option_string_name(rejected, "phase"),
				&"validate"
			)
			assert_eq(model.writes, [])
			assert_eq(
				calls[0],
				0
			)
		assert_true(architecture.configure_global_history_limits(exact))
		var accepted: Dictionary = (await architecture.restore_global_snapshot_async(data, builder) if use_async else architecture.restore_global_snapshot(data, builder))
		assert_true(GFVariantData.get_option_bool(accepted, "ok"))
		assert_eq(
			calls[0],
			1
		)
		var actual: Array = history.get_undo_history()[0].get_snapshot()
		assert_eq(actual, values)
		assert_true(architecture.configure_global_history_limits({}))
		assert_true(architecture.get_global_snapshot().has("snapshot"))
		architecture.dispose()


func test_history_preflight_precedes_every_model_write_and_accepts_service_specific_layouts() -> void:
	for use_async: bool in [false, true]:
		for custom: bool in [false, true]:
			var architecture: GFArchitecture = GFArchitecture.new()
			var model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
			model.value = 7
			assert_true(await architecture.register_model_instance(model))
			var store: LogHistoryUtility = LogHistoryUtility.new()
			var history: GFUtility = store
			if not custom:
				history = GFCommandHistoryUtility.new()
			assert_true(await architecture.register_utility_instance(history))
			var data: Dictionary = GFVariantData.get_option_dictionary(
				architecture.get_global_snapshot(),
				"snapshot"
			)
			data["models"] = {
				"concurrent_restore_first_model": { "value": 99 },
			}
			var builder: Callable = func(_row: Dictionary) -> GFUndoableCommand:
				fail_test("结构预检不能调用命令构建器。")
				return null
			var valid: Dictionary = {
				"records": ["event"],
				"position": 1,
			} if custom else { "undo": [], "redo": [] }
			var malformed: Array[Dictionary] = [
				{},
				{ "undo": [] },
				{ "undo": "broken", "redo": [] },
				{
					"undo": [42],
					"redo": [],
				},
				{
					"undo": [{}],
					"redo": [{}, false],
				},
				{ "records": [], "position": 1 },
			]
			if custom:
				malformed.append(valid)
			for target: Dictionary in malformed:
				store.invalid_receipt = is_same(target, valid)
				data["command_history"] = target
				var rejected: Dictionary = (
					await architecture.restore_global_snapshot_async(
						data,
						builder,
						{}
					)
					if use_async else architecture.restore_global_snapshot(data, builder)
				)
				assert_false(GFVariantData.get_option_bool(rejected, "ok"))
				assert_false(GFVariantData.get_option_bool(rejected, "rolled_back"))
				assert_eq(
					GFVariantData.get_option_string_name(rejected, "phase"),
					&"validate"
				)
				assert_eq(model.writes, [])
				assert_eq(store.deserialize_calls, 0)
			store.invalid_receipt = false
			data["command_history"] = valid
			var accepted: Dictionary = (
				await architecture.restore_global_snapshot_async(
					data,
					builder,
					{}
				)
				if use_async else architecture.restore_global_snapshot(data, builder)
			)
			assert_true(GFVariantData.get_option_bool(accepted, "ok"))
			assert_eq(
				model.writes,
				[99]
			)
			assert_eq(
				store.deserialize_calls,
				1 if custom else 0
			)
			architecture.dispose()


func test_global_capture_result_distinguishes_empty_success_from_failure() -> void:
	var empty_architecture: GFArchitecture = GFArchitecture.new()
	var empty_result: Dictionary = empty_architecture.get_global_snapshot()

	assert_true(
		GFVariantData.get_option_bool(empty_result, "ok"),
		"合法空快照必须通过显式 Result 报告成功。"
	)
	assert_true(
		empty_result.has("snapshot"),
		"成功 Result 必须包含可提交 snapshot。"
	)
	var empty_snapshot: Dictionary = GFVariantData.get_option_dictionary(empty_result, "snapshot")
	assert_eq(
		GFVariantData.get_option_dictionary(empty_snapshot, "models"),
		{},
		"合法空快照应保留空 models 数据。"
	)

	var failed_architecture: GFArchitecture = GFArchitecture.new()
	var first_model: DuplicateSaveKeyModel = DuplicateSaveKeyModel.new()
	var second_model: DuplicateSaveKeyModelPeer = DuplicateSaveKeyModelPeer.new()
	assert_true(await failed_architecture.register_model_instance(first_model))
	assert_true(await failed_architecture.register_model_instance(second_model))

	var failed_result: Dictionary = failed_architecture.get_global_snapshot()

	assert_false(
		GFVariantData.get_option_bool(
			failed_result,
			"ok",
			true
		),
		"Model 捕获失败必须通过 Result 显式报告。"
	)
	assert_false(
		failed_result.has("snapshot"),
		"失败 Result 不得包含可被持久化层误提交的 snapshot。"
	)
	assert_false(
		GFVariantData.get_option_string(failed_result, "error").is_empty(),
		"失败 Result 必须提供错误原因。"
	)
	assert_false(
		failed_result.has("models"),
		"失败 Result 不得伪装为旧式全局快照。"
	)
	assert_push_error("[GFArchitecture][architecture.snapshot_key_duplicate] Duplicate Model snapshot keys were found.\nDuplicate Model snapshot key: duplicate_snapshot_key. Provide a unique get_save_key() for each Model.")

	empty_architecture.dispose()
	failed_architecture.dispose()


func test_global_capture_rejects_non_dictionary_json_model_projection() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: InvalidJsonProjectionModel = InvalidJsonProjectionModel.new()
	assert_true(await architecture.register_model_instance(model))

	var result: Dictionary = architecture.get_global_snapshot()

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"Model 数据无法保持 Dictionary 投影时捕获必须失败。"
	)
	assert_false(
		result.has("snapshot"),
		"JSON 投影失败不得留下可提交 snapshot。"
	)
	assert_false(
		GFVariantData.get_option_string(result, "error").is_empty(),
		"JSON 投影失败必须提供错误原因。"
	)

	architecture.dispose()


func test_sync_model_capture_rejects_verification_serializer_mutating_earlier_model() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var victim: CaptureMutationVictimModel = CaptureMutationVictimModel.new()
	var mutator: CrossMutatingCaptureModel = CrossMutatingCaptureModel.new()
	victim.value = 10
	mutator.victim = victim
	mutator.mutate_on_serialization_call = 2
	assert_true(await architecture.register_model_instance(victim))
	assert_true(await architecture.register_model_instance(mutator))

	var result: Dictionary = architecture.get_all_models_state()

	_assert_unstable_capture_failure(result, "同步 Model capture")
	assert_eq(
		victim.value,
		99,
		"测试必须确认后序 serializer 已修改先捕获的 Model。"
	)
	architecture.dispose()


func test_async_model_capture_rejects_later_serializer_mutating_earlier_model() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var victim: CaptureMutationVictimModel = CaptureMutationVictimModel.new()
	var mutator: CrossMutatingCaptureModel = CrossMutatingCaptureModel.new()
	victim.value = 10
	mutator.victim = victim
	assert_true(await architecture.register_model_instance(victim))
	assert_true(await architecture.register_model_instance(mutator))

	var result: Dictionary = await (architecture.get_all_models_state_async({ "max_models_per_frame": 1, "allow_blocking_model_capture": true }))

	_assert_unstable_capture_failure(result, "异步 Model capture")
	assert_eq(
		victim.value,
		99,
		"异步测试必须确认后序 serializer 已修改先捕获的 Model。"
	)
	architecture.dispose()


func test_sync_global_capture_rejects_history_verification_mutating_model() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: CaptureMutationVictimModel = CaptureMutationVictimModel.new()
	var history_store: CaptureModelMutatingHistoryUtility = CaptureModelMutatingHistoryUtility.new()
	model.value = 10
	history_store.model = model
	history_store.mutate_on_serialization_call = 2
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history_store))

	var result: Dictionary = architecture.get_global_snapshot()

	_assert_unstable_capture_failure(result, "同步 global capture")
	assert_eq(
		model.value,
		90,
		"测试必须确认 history serializer 已修改 Model。"
	)
	architecture.dispose()


func test_async_global_capture_rejects_history_serializer_mutating_model() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: CaptureMutationVictimModel = CaptureMutationVictimModel.new()
	var history_store: CaptureModelMutatingHistoryUtility = CaptureModelMutatingHistoryUtility.new()
	model.value = 10
	history_store.model = model
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history_store))

	var result: Dictionary = await (architecture.get_global_snapshot_async({ "max_models_per_frame": 1, "allow_blocking_model_capture": true }))

	_assert_unstable_capture_failure(result, "异步 global capture")
	assert_eq(
		model.value,
		90,
		"异步测试必须确认 history serializer 已修改 Model。"
	)
	architecture.dispose()


func test_global_restore_rolls_back_all_models_when_apply_verification_fails() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: RollbackModel = RollbackModel.new()
	var failing_model: FailingApplyModel = FailingApplyModel.new()
	first_model.value = 10
	failing_model.value = 20
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(failing_model))

	var raw_result: Variant = architecture.call(
		&"restore_global_snapshot",
		{
			"format_version": 1,
			"models": {
				"rollback_model": { "value": 100 },
				"failing_apply_model": { "value": 200 },
			},
		}
	)
	var result: Dictionary = {}
	if raw_result is Dictionary:
		result = raw_result

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"任一 Model 应用未产生目标状态时，整个 restore 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"apply",
		"失败 Result 应标记 apply 阶段。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "rolled_back"),
		"失败 Result 应确认事务已回滚。"
	)
	assert_eq(
		first_model.value,
		10,
		"已成功应用的前序 Model 必须回滚到恢复前状态。"
	)
	assert_eq(
		failing_model.value,
		20,
		"失败 Model 自身也必须回滚到恢复前状态。"
	)

	architecture.dispose()


func test_global_restore_rolls_back_models_and_history_when_commit_verification_fails() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: RollbackModel = RollbackModel.new()
	var history_store: CommitRejectingHistoryUtility = CommitRejectingHistoryUtility.new()
	model.value = 10
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history_store))
	var baseline_history: Dictionary = GFVariantData.get_option_dictionary(
		history_store.serialize_full_history(null),
		"data"
	)
	var command_builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()

	var result: Dictionary = architecture.restore_global_snapshot(
		{
			"format_version": 1,
			"models": {
				"rollback_model": { "value": 100 },
			},
			"command_history": {
				"undo": [
					{ "id": "target" },
				],
				"redo": [],
			},
		},
		command_builder
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"历史提交未达到目标状态时，整个 restore 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"commit",
		"历史提交验证失败应标记 commit 阶段。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "rolled_back"),
		"commit 失败 Result 应确认 Model 与历史均已回滚。"
	)
	assert_eq(
		model.value,
		10,
		"commit 失败后已应用的 Model 必须回滚。"
	)
	assert_eq(
		GFVariantData.get_option_dictionary(
			history_store.serialize_full_history(null),
			"data"
		),
		baseline_history,
		"commit 失败后命令历史必须回滚到恢复前基线。"
	)

	architecture.dispose()


func test_async_global_capture_fails_when_frozen_registry_changes_between_frames() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: AsyncCaptureModel = AsyncCaptureModel.new()
	var second_model: AsyncCaptureModelPeer = AsyncCaptureModelPeer.new()
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))
	var pending_result: Dictionary = { "done": false, "result": {}, }
	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_capture_async_global_result"),
		[architecture, pending_result]
	)

	assert_true(await architecture.unregister_model(AsyncCaptureModelPeer))
	assert_true(
		await _wait_for_result(pending_result),
		"分帧捕获应在有界帧数内结束。"
	)
	var result: Dictionary = GFVariantData.get_option_dictionary(pending_result, "result")

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"冻结后的 Model 注册表跨帧变化必须显式使捕获失败。"
	)
	assert_false(
		result.has("snapshot"),
		"跨帧一致性失败不得留下可提交 snapshot。"
	)
	assert_false(
		GFVariantData.get_option_string(result, "error").is_empty(),
		"跨帧一致性失败必须提供错误原因。"
	)

	architecture.dispose()


func test_async_capture_with_single_final_batch_finishes_without_yield() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: AsyncCaptureModel = AsyncCaptureModel.new()
	assert_true(await architecture.register_model_instance(model))
	var pending_result: Dictionary = { "done": false, "result": {}, }

	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_capture_async_global_result"),
		[architecture, pending_result]
	)
	var result: Dictionary = GFVariantData.get_option_dictionary(pending_result, "result")

	assert_true(
		GFVariantData.get_option_bool(pending_result, "done"),
		"单个 Model 恰好填满末批时不应额外让出 process_frame。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "ok"),
		"没有后续批次的异步捕获应同步完成并返回成功。"
	)
	architecture.dispose()


func test_async_capture_with_two_single_model_batches_yields_once() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: AsyncCaptureModel = AsyncCaptureModel.new()
	var second_model: AsyncCaptureModelPeer = AsyncCaptureModelPeer.new()
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))
	var pending_result: Dictionary = { "done": false, "result": {}, }

	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_capture_async_global_result"),
		[architecture, pending_result]
	)

	assert_false(
		GFVariantData.get_option_bool(pending_result, "done"),
		"两个单 Model 批次之间必须保留一次 process_frame 让帧。"
	)
	assert_true(
		await _wait_for_result(pending_result, 1),
		"第二个也是最终批次时应在一次让帧后完成，不得再次等待。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(pending_result, "result"),
			"ok"
		),
		"双批次异步捕获应成功。"
	)
	architecture.dispose()


func test_async_global_restore_rolls_back_models_and_history_when_commit_fails() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: RollbackModel = RollbackModel.new()
	var history_store: CommitRejectingHistoryUtility = CommitRejectingHistoryUtility.new()
	model.value = 10
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history_store))
	var baseline_history: Dictionary = GFVariantData.get_option_dictionary(
		history_store.serialize_full_history(null),
		"data"
	)
	var command_builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()

	var raw_result: Variant = await (
		architecture.restore_global_snapshot_async(
			{
				"format_version": 1,
				"models": {
					"rollback_model": { "value": 100 },
				},
				"command_history": {
					"undo": [
						{ "id": "target" },
					],
					"redo": [],
				},
			},
			command_builder,
			{ "max_models_per_frame": 1 }
		)
	)
	var result: Dictionary = {}
	if raw_result is Dictionary:
		result = raw_result

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"异步历史提交失败必须使整个 restore 失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"commit",
		"异步历史提交验证失败应标记 commit 阶段。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "rolled_back"),
		"异步 commit 失败应确认 Model 与历史均已回滚。"
	)
	assert_eq(
		model.value,
		10,
		"异步 commit 失败后 Model 必须回滚。"
	)
	assert_eq(
		GFVariantData.get_option_dictionary(
			history_store.serialize_full_history(null),
			"data"
		),
		baseline_history,
		"异步 commit 失败后命令历史必须回滚。"
	)

	architecture.dispose()


func test_async_restore_with_single_final_batch_finishes_without_yield() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: RollbackModel = RollbackModel.new()
	model.value = 10
	assert_true(await architecture.register_model_instance(model))
	var pending_result: Dictionary = { "done": false, "result": {}, }

	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_restore_async_global_result"),
		[
			architecture,
			{
				"format_version": 1,
				"models": {
					"rollback_model": { "value": 100 },
				},
			},
			Callable(),
			pending_result,
		]
	)
	var result: Dictionary = GFVariantData.get_option_dictionary(pending_result, "result")

	assert_true(
		GFVariantData.get_option_bool(pending_result, "done"),
		"单个 Model 恰好填满末批时 restore 不应额外让出 process_frame。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "ok"),
		"没有后续批次的异步 restore 应同步提交成功。"
	)
	assert_eq(
		model.value,
		100,
		"单批次 restore 应保持已提交目标状态。"
	)
	architecture.dispose()


func test_async_restore_with_two_single_model_batches_yields_once() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second_model: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	first_model.value = 10
	second_model.value = 20
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))
	var pending_result: Dictionary = { "done": false, "result": {}, }

	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_restore_async_global_result"),
		[
			architecture,
			{
				"format_version": 1,
				"models": {
					"concurrent_restore_first_model": { "value": 100 },
					"concurrent_restore_second_model": { "value": 200 },
				},
			},
			Callable(),
			pending_result,
		]
	)

	assert_false(
		GFVariantData.get_option_bool(pending_result, "done"),
		"两个单 Model restore 批次之间必须保留一次 process_frame 让帧。"
	)
	assert_eq(
		first_model.value,
		10,
		"分帧准备期间两个 Model 都必须保持原值。"
	)
	assert_eq(
		second_model.value,
		20,
		"后续批次 Model 不应在第一次让帧前提前应用。"
	)
	assert_true(
		await _wait_for_result(pending_result, 1),
		"最终 restore 批次应在一次让帧后完成，不得再次等待。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(pending_result, "result"),
			"ok"
		),
		"双批次异步 restore 应成功。"
	)
	assert_eq(
		first_model.value,
		100,
		"首批 Model 应保持目标状态。"
	)
	assert_eq(
		second_model.value,
		200,
		"最终批次 Model 应提交目标状态。"
	)
	architecture.dispose()


func test_sync_restore_fails_closed_when_model_replaces_registry_identity() -> void:
	var architecture: RegistryMutationArchitecture = RegistryMutationArchitecture.new()
	var replacement: IdentityReplacingModel = IdentityReplacingModel.new()
	var model: IdentityReplacingModel = IdentityReplacingModel.new()
	model.value = 10
	replacement.value = 777
	model.replacement = replacement
	assert_true(await architecture.register_model_instance(model))

	var result: Dictionary = architecture.restore_all_models_state(
		{
			"identity_replacing_model": { "value": 100 },
		}
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"from_dict 内替换注册表 identity 后 restore 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"apply",
		"identity 漂移应在 apply 阶段被检测。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			result,
			"rolled_back",
			true
		),
		"原 identity 已不再是当前目标时不得误报 rollback 成功。"
	)
	assert_eq(
		model.value,
		100,
		"rollback 不得再次写入已被替换的陈旧 Model。"
	)
	assert_eq(
		model.from_dict_calls,
		1,
		"陈旧 Model 只能收到最初一次 from_dict。"
	)
	assert_eq(
		replacement.value,
		777,
		"新注册 identity 不得被陈旧事务修改。"
	)
	var model_script: Script = model.get_model_script()
	assert_same(
		architecture.get_model(model_script),
		replacement,
		"注册表必须保留事务期间写入的新 identity。"
	)

	architecture.dispose()


func test_sync_restore_checks_save_key_before_each_model_apply() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: PeerKeyMutatingModel = PeerKeyMutatingModel.new()
	var second_model: MutableSaveKeyModel = MutableSaveKeyModel.new()
	first_model.value = 10
	second_model.value = 20
	first_model.peer = second_model
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))

	var result: Dictionary = architecture.restore_all_models_state(
		{
			"peer_key_mutating_model": { "value": 100 },
			"mutable_save_key_model": { "value": 200 },
		}
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"前序 Model 改变后序目标 save key 后 restore 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"apply",
		"调用下一次 from_dict 前发现 save key 漂移应标记 apply。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			result,
			"rolled_back",
			true
		),
		"事务目标集合仍有 save key 漂移时不得误报完整 rollback。"
	)
	assert_eq(
		first_model.value,
		10,
		"已经应用且仍为当前目标的前序 Model 应恢复基线。"
	)
	assert_eq(
		first_model.from_dict_calls,
		2,
		"前序 Model 应包含一次 apply 和一次 rollback。"
	)
	assert_eq(
		second_model.value,
		20,
		"save key 已漂移的后序 Model 不得执行 from_dict。"
	)
	assert_eq(
		second_model.from_dict_calls,
		0,
		"每次 from_dict 前必须先校验 save key。"
	)
	assert_eq(
		second_model.get_save_key(),
		&"mutable_save_key_model_changed",
		"测试必须确认后序目标确实发生了 save key 漂移。"
	)

	architecture.dispose()


func test_async_restore_does_not_rollback_model_after_save_key_drift() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: SelfKeyMutatingModel = SelfKeyMutatingModel.new()
	model.value = 10
	assert_true(await architecture.register_model_instance(model))

	var result: Dictionary = await (
		architecture.restore_all_models_state_async(
			{
				"self_key_mutating_model": { "value": 100 },
			},
			{ "max_models_per_frame": 1 }
		)
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"异步 from_dict 改变自身 save key 后 restore 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"apply",
		"异步 save key 漂移应在 apply 阶段被检测。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			result,
			"rolled_back",
			true
		),
		"save key 已漂移时不得误报 rollback 成功。"
	)
	assert_eq(
		model.value,
		100,
		"rollback 不得写入 save key 已漂移的陈旧目标。"
	)
	assert_eq(
		model.from_dict_calls,
		1,
		"save key 漂移后不得再次调用 from_dict 回滚。"
	)

	architecture.dispose()


func test_history_store_replacement_during_apply_is_blocked_until_restore_finishes() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: RollbackModel = RollbackModel.new()
	var replacement_store: PassiveHistoryStore = PassiveHistoryStore.new()
	var history_store: ReplacingHistoryUtility = ReplacingHistoryUtility.new()
	model.value = 10
	history_store.replacement = replacement_store
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history_store))
	var command_builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()

	var result: Dictionary = architecture.restore_global_snapshot(
		{
			"format_version": 1,
			"models": {
				"rollback_model": { "value": 100 },
			},
			"command_history": {
				"undo": [
					{ "id": "target" },
				],
				"redo": [],
			},
		},
		command_builder
	)

	assert_true(GFVariantData.get_option_bool(result, "ok"))
	assert_false(history_store.reserved)
	assert_eq(history_store.deserialize_calls, 1)
	assert_eq(replacement_store.deserialize_calls, 0)
	assert_same(
		architecture.get_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE),
		history_store
	)
	assert_eq(model.value, 100)
	assert_true(architecture.unregister_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, history_store))
	assert_true(architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, replacement_store))

	architecture.dispose()


func test_history_store_replacement_during_verify_is_blocked_until_restore_finishes() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var replacement_store: PassiveHistoryStore = PassiveHistoryStore.new()
	var history_store: VerifyReplacingHistoryUtility = VerifyReplacingHistoryUtility.new()
	history_store.replacement = replacement_store
	assert_true(await architecture.register_utility_instance(history_store))
	var command_builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()

	var result: Dictionary = architecture.restore_global_snapshot(
		{
			"format_version": 1,
			"models": {},
			"command_history": {
				"undo": [
					{ "id": "target" },
				],
				"redo": [],
			},
		},
		command_builder
	)

	assert_true(GFVariantData.get_option_bool(result, "ok"))
	assert_false(history_store.reserved)
	assert_eq(history_store.deserialize_calls, 1)
	assert_eq(replacement_store.deserialize_calls, 0)
	assert_same(
		architecture.get_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE),
		history_store
	)
	assert_true(architecture.unregister_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, history_store))
	assert_true(architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, replacement_store))

	architecture.dispose()


func test_history_store_replacement_during_yield_is_blocked_until_restore_finishes() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second_model: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	var history_store: StableHistoryUtility = StableHistoryUtility.new()
	var replacement_store: PassiveHistoryStore = PassiveHistoryStore.new()
	first_model.value = 10
	second_model.value = 20
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))
	assert_true(await architecture.register_utility_instance(history_store))
	var command_builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()
	var pending_result: Dictionary = { "done": false, "result": {}, }

	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_restore_async_global_result"),
		[
			architecture,
			{
				"format_version": 1,
				"models": {
					"concurrent_restore_first_model": { "value": 100 },
					"concurrent_restore_second_model": { "value": 200 },
				},
				"command_history": {
					"undo": [
						{ "id": "target" },
					],
					"redo": [],
				},
			},
			command_builder,
			pending_result,
		]
	)
	assert_eq(
		first_model.value,
		10,
		"历史服务锁定期间不能提前公布第一个 Model。"
	)
	assert_eq(
		second_model.value,
		20,
		"后续批次应保持待恢复状态，证明测试发生在真实批间让帧。"
	)
	assert_false(architecture.unregister_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, history_store))
	assert_false(architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, replacement_store))
	assert_true(
		await _wait_for_result(pending_result),
		"异步 restore 应在有界帧数内结束。"
	)
	var result: Dictionary = GFVariantData.get_option_dictionary(pending_result, "result")

	assert_true(GFVariantData.get_option_bool(result, "ok"))
	assert_false(history_store.reserved)
	assert_eq(history_store.deserialize_calls, 1)
	assert_eq(replacement_store.deserialize_calls, 0)
	assert_same(
		architecture.get_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE),
		history_store
	)
	assert_eq(first_model.value, 100)
	assert_eq(second_model.value, 200)
	assert_true(architecture.unregister_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, history_store))
	assert_true(architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, replacement_store))

	architecture.dispose()


func test_sync_restore_aggregate_verification_catches_later_model_corruption() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: AggregateFirstModel = AggregateFirstModel.new()
	var second_model: LaterCorruptingModel = LaterCorruptingModel.new()
	first_model.value = 10
	second_model.value = 20
	second_model.first_model = first_model
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))

	var result: Dictionary = architecture.restore_all_models_state(
		{
			"aggregate_first_model": { "value": 100 },
			"later_corrupting_model": { "value": 200 },
		}
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"后序 from_dict 回写前序 Model 后同步 restore 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"commit",
		"逐项 apply 均通过但聚合目标失配应标记 commit。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "rolled_back"),
		"identity 稳定且聚合基线恢复成功时应报告 rollback 成功。"
	)
	assert_eq(
		first_model.value,
		10,
		"同步聚合校验失败后前序 Model 应恢复基线。"
	)
	assert_eq(
		second_model.value,
		20,
		"同步聚合校验失败后后序 Model 应恢复基线。"
	)

	architecture.dispose()


func test_async_restore_aggregate_verification_catches_later_model_corruption() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: AggregateFirstModel = AggregateFirstModel.new()
	var second_model: LaterCorruptingModel = LaterCorruptingModel.new()
	first_model.value = 10
	second_model.value = 20
	second_model.first_model = first_model
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))

	var result: Dictionary = await (
		architecture.restore_all_models_state_async(
			{
				"aggregate_first_model": { "value": 100 },
				"later_corrupting_model": { "value": 200 },
			},
			{ "max_models_per_frame": 1 }
		)
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"后序 from_dict 回写前序 Model 后异步 restore 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"commit",
		"异步逐项 apply 均通过但聚合目标失配应标记 commit。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "rolled_back"),
		"异步聚合失败且完整恢复基线时应报告 rollback 成功。"
	)
	assert_eq(
		first_model.value,
		10,
		"异步聚合校验失败后前序 Model 应恢复基线。"
	)
	assert_eq(
		second_model.value,
		20,
		"异步聚合校验失败后后序 Model 应恢复基线。"
	)

	architecture.dispose()


func test_rollback_aggregate_verification_catches_later_callback_corruption() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: RollbackCorruptingFirstModel = RollbackCorruptingFirstModel.new()
	var failing_model: RollbackTriggerModel = RollbackTriggerModel.new()
	first_model.value = 10
	failing_model.value = 20
	first_model.peer = failing_model
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(failing_model))

	var result: Dictionary = architecture.restore_all_models_state(
		{
			"rollback_corrupting_first_model": { "value": 100 },
			"rollback_trigger_model": { "value": 200 },
		}
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"触发 apply 失败后事务必须返回失败。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			result,
			"rolled_back",
			true
		),
		"后执行的 rollback callback 改坏已回滚 Model 时不得误报成功。"
	)
	assert_eq(
		first_model.value,
		10,
		"最后执行的前序 Model rollback 应恢复自身基线。"
	)
	assert_eq(
		failing_model.value,
		999,
		"测试必须确认后序 Model 在通过逐项 rollback 校验后又被回写。"
	)

	architecture.dispose()


func test_history_commit_aggregate_verification_catches_model_corruption() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: RollbackModel = RollbackModel.new()
	var history_store: ModelCorruptingHistoryUtility = ModelCorruptingHistoryUtility.new()
	model.value = 10
	history_store.model = model
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history_store))
	var baseline_history: Dictionary = GFVariantData.get_option_dictionary(
		history_store.serialize_full_history(null),
		"data"
	)
	var command_builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()

	var result: Dictionary = architecture.restore_global_snapshot(
		{
			"format_version": 1,
			"models": {
				"rollback_model": { "value": 100 },
			},
			"command_history": {
				"undo": [
					{ "id": "target" },
				],
				"redo": [],
			},
		},
		command_builder
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"history deserialize 改坏已验收 Model 后全局 restore 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"commit",
		"history commit 后聚合 Model 失配应标记 commit。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "rolled_back"),
		"Model 与 history 都恢复并通过最终聚合基线时应报告 rollback 成功。"
	)
	assert_eq(
		model.value,
		10,
		"history commit 污染 Model 后应回滚 Model 基线。"
	)
	assert_eq(
		GFVariantData.get_option_dictionary(
			history_store.serialize_full_history(null),
			"data"
		),
		baseline_history,
		"history commit 污染 Model 后也应回滚历史基线。"
	)

	architecture.dispose()


func test_global_rollback_reverifies_history_after_model_callbacks() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var history_store: CommitRejectingHistoryUtility = CommitRejectingHistoryUtility.new()
	var model: HistoryCorruptingRollbackModel = HistoryCorruptingRollbackModel.new()
	model.value = 10
	model.history_store = history_store
	assert_true(await architecture.register_model_instance(model))
	assert_true(await architecture.register_utility_instance(history_store))
	var command_builder: Callable = func(_data: Dictionary) -> GFUndoableCommand:
		return GFUndoableCommand.new()

	var result: Dictionary = architecture.restore_global_snapshot(
		{
			"format_version": 1,
			"models": {
				"history_corrupting_rollback_model": { "value": 100 },
			},
			"command_history": {
				"undo": [
					{ "id": "target" },
				],
				"redo": [],
			},
		},
		command_builder
	)

	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"history commit 拒绝后全局 restore 必须失败。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			result,
			"rolled_back",
			true
		),
		"Model rollback callback 再次污染 history 时不得误报完整 rollback。"
	)
	assert_eq(
		model.value,
		10,
		"Model 自身仍应恢复到基线。"
	)
	assert_eq(
		GFVariantData.get_option_dictionary(
			history_store.serialize_full_history(null),
			"data"
		),
		{
			"undo": [
				{ "id": "rollback_corrupted" },
			],
			"redo": [],
		},
		"测试必须确认 history 在先通过 rollback 后又被 Model callback 污染。"
	)

	architecture.dispose()


func test_async_restore_rejects_overlap_until_transaction_finishes() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second_model: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	first_model.value = 10
	second_model.value = 20
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))
	var pending_result: Dictionary = { "done": false, "result": {}, }

	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_restore_async_global_result"),
		[
			architecture,
			{
				"format_version": 1,
				"models": {
					"concurrent_restore_first_model": { "value": 100 },
					"concurrent_restore_second_model": { "value": 200 },
				},
			},
			Callable(),
			pending_result,
		]
	)
	var overlapping_result: Dictionary = architecture.restore_all_models_state(
		{
			"concurrent_restore_first_model": { "value": 300 },
			"concurrent_restore_second_model": { "value": 400 },
		}
	)

	assert_false(
		GFVariantData.get_option_bool(
			overlapping_result,
			"ok",
			true
		),
		"异步 restore 让帧期间，后启动的同步 restore 必须 fail-fast。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(overlapping_result, "phase"),
		&"busy",
		"并发 restore 应返回稳定 busy phase。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			overlapping_result,
			"rolled_back",
			true
		),
		"未获得事务所有权的 restore 不得报告 rollback。"
	)
	assert_true(
		await _wait_for_result(pending_result),
		"持有 gate 的异步 restore 应在有界帧数内完成。"
	)
	var first_result: Dictionary = GFVariantData.get_option_dictionary(pending_result, "result")
	assert_true(
		GFVariantData.get_option_bool(first_result, "ok"),
		"先启动的异步 restore 应完整提交。"
	)
	assert_eq(
		first_model.value,
		100,
		"并发拒绝后首个 Model 应保持第一事务目标。"
	)
	assert_eq(
		second_model.value,
		200,
		"并发拒绝后第二个 Model 应保持第一事务目标。"
	)

	var later_result: Dictionary = architecture.restore_all_models_state(
		{
			"concurrent_restore_first_model": { "value": 300 },
			"concurrent_restore_second_model": { "value": 400 },
		}
	)
	assert_true(
		GFVariantData.get_option_bool(later_result, "ok"),
		"首个事务结束后 gate 必须允许新的 restore。"
	)
	assert_eq(
		first_model.value,
		300,
		"后续事务应在 gate 释放后提交第一个 Model。"
	)
	assert_eq(
		second_model.value,
		400,
		"后续事务应在 gate 释放后提交第二个 Model。"
	)

	architecture.dispose()


func test_model_apply_callback_cannot_reenter_other_restore_entry() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: ReentrantRestoreModel = ReentrantRestoreModel.new()
	model.value = 10
	assert_true(await architecture.register_model_instance(model))

	var outer_result: Dictionary = architecture.restore_global_snapshot(
		{
			"format_version": 1,
			"models": {
				"reentrant_restore_model": { "value": 100 },
			},
		}
	)

	assert_true(
		GFVariantData.get_option_bool(outer_result, "ok"),
		"内部实现不应因共享 gate 误拒持有事务的全局 restore。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			model.reentrant_result,
			"ok",
			true
		),
		"Model.from_dict() 回调重入其他 restore 入口必须 fail-fast。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(model.reentrant_result, "phase"),
		&"busy",
		"回调重入应返回稳定 busy phase。"
	)
	assert_eq(
		model.value,
		100,
		"被拒绝的重入不得覆盖外层事务目标。"
	)

	var later_result: Dictionary = architecture.restore_all_models_state(
		{
			"reentrant_restore_model": { "value": 300 },
		}
	)
	assert_true(
		GFVariantData.get_option_bool(later_result, "ok"),
		"回调返回且外层提交后，restore gate 必须恢复。"
	)
	assert_eq(
		model.value,
		300,
		"gate 恢复后新的 Model restore 应正常提交。"
	)

	architecture.dispose()


func test_async_restore_rejects_every_capture_entry_until_transaction_finishes() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second_model: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	first_model.value = 10
	second_model.value = 20
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))
	var pending_result: Dictionary = { "done": false, "result": {}, }

	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_restore_async_global_result"),
		[
			architecture,
			{
				"format_version": 1,
				"models": {
					"concurrent_restore_first_model": { "value": 100 },
					"concurrent_restore_second_model": { "value": 200 },
				},
			},
			Callable(),
			pending_result,
		]
	)
	var sync_models_capture: Dictionary = architecture.get_all_models_state()
	var sync_global_capture: Dictionary = architecture.get_global_snapshot()
	var async_models_capture: Dictionary = await (architecture.get_all_models_state_async({ "max_models_per_frame": 1 }))
	var async_global_capture: Dictionary = await (architecture.get_global_snapshot_async({ "max_models_per_frame": 1 }))

	_assert_capture_busy_result(sync_models_capture, "同步 Model capture")
	_assert_capture_busy_result(sync_global_capture, "同步 global capture")
	_assert_capture_busy_result(async_models_capture, "异步 Model capture")
	_assert_capture_busy_result(async_global_capture, "异步 global capture")
	assert_true(
		await _wait_for_result(pending_result),
		"持有 gate 的异步 restore 应在有界帧数内完成。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(pending_result, "result"),
			"ok"
		),
		"capture 被拒绝后，原异步 restore 仍应完整提交。"
	)

	var later_capture: Dictionary = architecture.get_global_snapshot()
	assert_true(
		GFVariantData.get_option_bool(later_capture, "ok"),
		"restore 结束后 snapshot gate 必须允许新的 capture。"
	)
	architecture.dispose()


func test_async_capture_rejects_capture_and_restore_until_transaction_finishes() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var first_model: ConcurrentRestoreFirstModel = ConcurrentRestoreFirstModel.new()
	var second_model: ConcurrentRestoreSecondModel = ConcurrentRestoreSecondModel.new()
	first_model.value = 10
	second_model.value = 20
	assert_true(await architecture.register_model_instance(first_model))
	assert_true(await architecture.register_model_instance(second_model))
	var pending_result: Dictionary = { "done": false, "result": {}, }

	GF_ASYNC_CALL_SCRIPT.run_detached(
		Callable(self, &"_capture_async_global_result"),
		[architecture, pending_result]
	)
	var overlapping_capture: Dictionary = architecture.get_all_models_state()
	var overlapping_restore: Dictionary = architecture.restore_all_models_state(
		{
			"concurrent_restore_first_model": { "value": 100 },
			"concurrent_restore_second_model": { "value": 200 },
		}
	)

	_assert_capture_busy_result(overlapping_capture, "异步 global capture 期间的 Model capture")
	assert_false(
		GFVariantData.get_option_bool(
			overlapping_restore,
			"ok",
			true
		),
		"异步 capture 让帧期间 restore 必须 fail-fast。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(overlapping_restore, "phase"),
		&"busy",
		"capture 持有 gate 时 restore 应返回稳定 busy phase。"
	)
	assert_eq(
		first_model.value,
		10,
		"被拒绝的 restore 不得改写第一个 Model。"
	)
	assert_eq(
		second_model.value,
		20,
		"被拒绝的 restore 不得改写第二个 Model。"
	)
	assert_true(
		await _wait_for_result(pending_result),
		"持有 gate 的异步 capture 应在有界帧数内完成。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(pending_result, "result"),
			"ok"
		),
		"先启动的异步 capture 应完整返回。"
	)

	var later_restore: Dictionary = architecture.restore_all_models_state(
		{
			"concurrent_restore_first_model": { "value": 100 },
			"concurrent_restore_second_model": { "value": 200 },
		}
	)
	assert_true(
		GFVariantData.get_option_bool(later_restore, "ok"),
		"capture 结束后 snapshot gate 必须允许新的 restore。"
	)
	architecture.dispose()


func test_model_capture_callback_cannot_reenter_restore() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: CaptureReentrantRestoreModel = CaptureReentrantRestoreModel.new()
	model.value = 10
	assert_true(await architecture.register_model_instance(model))

	var capture_result: Dictionary = architecture.get_all_models_state()
	var snapshot: Dictionary = GFVariantData.get_option_dictionary(capture_result, "snapshot")
	var model_snapshot: Dictionary = GFVariantData.get_option_dictionary(snapshot, "capture_reentrant_restore_model")

	assert_true(
		GFVariantData.get_option_bool(capture_result, "ok"),
		"持有 gate 的 Model capture 自身应成功。"
	)
	assert_eq(
		GFVariantData.get_option_int(model_snapshot, "value"),
		10,
		"被拒绝的 restore 不得让 capture 返回混合状态。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			model.reentrant_result,
			"ok",
			true
		),
		"Model.to_dict() 回调重入 restore 必须 fail-fast。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(model.reentrant_result, "phase"),
		&"busy",
		"capture callback 重入 restore 应返回稳定 busy phase。"
	)
	assert_eq(
		model.value,
		10,
		"被拒绝的 callback restore 不得改写 Model。"
	)

	var later_restore: Dictionary = architecture.restore_all_models_state(
		{
			"capture_reentrant_restore_model": { "value": 300 },
		}
	)
	assert_true(
		GFVariantData.get_option_bool(later_restore, "ok"),
		"capture callback 返回且事务完成后 restore gate 必须恢复。"
	)
	assert_eq(
		model.value,
		300,
		"gate 恢复后的 restore 应正常提交。"
	)
	architecture.dispose()


func test_model_restore_callback_cannot_reenter_capture() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: RestoreReentrantCaptureModel = RestoreReentrantCaptureModel.new()
	model.value = 10
	assert_true(await architecture.register_model_instance(model))

	var restore_result: Dictionary = architecture.restore_all_models_state(
		{
			"restore_reentrant_capture_model": { "value": 200 },
		}
	)

	assert_true(
		GFVariantData.get_option_bool(restore_result, "ok"),
		"持有 gate 的 Model restore 自身应成功。"
	)
	_assert_capture_busy_result(model.reentrant_result, "Model.from_dict() 回调重入 global capture")
	assert_eq(
		model.value,
		200,
		"被拒绝的 callback capture 不得影响外层 restore。"
	)

	var later_capture: Dictionary = architecture.get_all_models_state()
	assert_true(
		GFVariantData.get_option_bool(later_capture, "ok"),
		"restore callback 返回且外层提交后，snapshot gate 必须允许新的 capture。"
	)
	var later_snapshot: Dictionary = GFVariantData.get_option_dictionary(later_capture, "snapshot")
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.get_option_dictionary(later_snapshot, "restore_reentrant_capture_model"),
			"value"
		),
		200,
		"gate 恢复后的 capture 应读取已提交 Model 状态。"
	)
	architecture.dispose()


# --- 私有/辅助方法 ---

func _capture_async_global_result(architecture: GFArchitecture, state: Dictionary) -> void:
	state["result"] = await (architecture.get_global_snapshot_async({ "max_models_per_frame": 1 }))
	state["done"] = true


func _restore_async_global_result(
	architecture: GFArchitecture,
	snapshot: Dictionary,
	command_builder: Callable,
	state: Dictionary
) -> void:
	state["result"] = await (
		architecture.restore_global_snapshot_async(
			snapshot,
			command_builder,
			{ "max_models_per_frame": 1 }
		)
	)
	state["done"] = true


func _wait_for_result(state: Dictionary, max_frames: int = 30) -> bool:
	for _frame_index: int in range(max_frames):
		if GFVariantData.get_option_bool(state, "done"):
			return true
		await get_tree().process_frame
	return GFVariantData.get_option_bool(state, "done")


func _assert_capture_busy_result(result: Dictionary, label: String) -> void:
	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"%s 必须 fail-fast。" % label
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "phase"),
		&"busy",
		"%s 应返回稳定 busy phase。" % label
	)
	assert_false(
		result.has("snapshot"),
		"%s 不得返回可提交 snapshot。" % label
	)
	assert_false(
		GFVariantData.get_option_string(result, "error").is_empty(),
		"%s 应返回稳定错误信息。" % label
	)


func _assert_unstable_capture_failure(result: Dictionary, label: String) -> void:
	assert_false(
		GFVariantData.get_option_bool(
			result,
			"ok",
			true
		),
		"%s 遇到跨对象状态变化时必须 fail closed。" % label
	)
	assert_false(
		result.has("snapshot"),
		"%s 一致性复核失败后不得返回可提交 snapshot。" % label
	)
	var error: String = GFVariantData.get_option_string(result, "error")
	assert_false(
		error.is_empty(),
		"%s 必须返回稳定错误原因。" % label
	)
	assert_true(
		error.contains("stability verification failed"),
		"%s 应明确标识 snapshot 稳定性复核失败。" % label
	)


# --- 辅助类型 ---

class DuplicateSaveKeyModel extends GFModel:
	func get_save_key() -> StringName:
		return &"duplicate_snapshot_key"


class DuplicateSaveKeyModelPeer extends GFModel:
	func get_save_key() -> StringName:
		return &"duplicate_snapshot_key"


class RollbackModel extends GFModel:
	var value: int = 0

	func get_save_key() -> StringName:
		return &"rollback_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")


class InvalidJsonProjectionModel extends GFModel:
	func get_save_key() -> StringName:
		return &"invalid_json_projection_model"


	func to_dict() -> Dictionary:
		return { 1: "Dictionary key must stay string-like.", }


class CaptureMutationVictimModel extends GFModel:
	var value: int = 0

	func get_save_key() -> StringName:
		return &"capture_mutation_victim_model"


	func to_dict() -> Dictionary:
		return { "value": value }


class CrossMutatingCaptureModel extends GFModel:
	var victim: CaptureMutationVictimModel = null
	var mutate_on_serialization_call: int = 1
	var _serialization_calls: int = 0

	func get_save_key() -> StringName:
		return &"cross_mutating_capture_model"


	func to_dict() -> Dictionary:
		_serialization_calls += 1
		if (victim != null and _serialization_calls == mutate_on_serialization_call):
			victim.value = 99
		return { "value": 20 }


class FailingApplyModel extends GFModel:
	var value: int = 0

	func get_save_key() -> StringName:
		return &"failing_apply_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		var requested_value: int = GFVariantData.get_option_int(data, "value")
		value = requested_value + 1 if requested_value == 200 else requested_value


class AsyncCaptureModel extends GFModel:
	func get_save_key() -> StringName:
		return &"async_capture_model"


	# 本夹具在捕获期间不改写已交付的视图。
	func get_snapshot_source() -> Dictionary:
		return { "immutable": true, "view": to_dict() }


	func to_dict() -> Dictionary:
		return { "value": 1 }


class AsyncCaptureModelPeer extends GFModel:
	func get_save_key() -> StringName:
		return &"async_capture_model_peer"


	# 本夹具在捕获期间不改写已交付的视图。
	func get_snapshot_source() -> Dictionary:
		return { "immutable": true, "view": to_dict() }


	func to_dict() -> Dictionary:
		return { "value": 2 }


class StableHistoryUtility extends GFUtility:
	var reserved: bool = false
	var candidate: Variant = null
	var writer_fault: String = ""
	var commit_calls: int = 0
	var deserialize_calls: int = 0
	var _state: Dictionary = {
		"undo": [
			{ "id": "baseline" },
		],
		"redo": [],
	}

	func inject_dependencies(architecture: GFArchitecture) -> void:
		super.inject_dependencies(architecture)
		var _registered_service: bool = architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, self)


	func get_global_history_state() -> Dictionary:
		return { "busy": reserved, "revision": 0 }


	func begin_global_history_restore() -> Dictionary:
		if reserved:
			return {}
		reserved = true
		var writer: Dictionary = {
			"release": _release_writer,
			"commit": _commit_candidate,
			"readback": _readback,
			"apply": Callable(self, "deserialize_full_history"),
			"checkpoint": create_history_checkpoint,
		}
		if writer_fault == "arity":
			writer["commit"] = func(_value: int) -> bool:
				return true
		if writer_fault == "missing":
			var _removed: bool = writer.erase("commit")
		if writer_fault == "no_readback":
			var _removed: bool = writer.erase("readback")
		return writer


	func _readback() -> Dictionary:
		if candidate == null:
			return serialize_full_history(null)
		return { "ok": true, "data": candidate }


	func _commit_candidate() -> bool:
		commit_calls += 1
		if candidate == null or writer_fault == "reject":
			return false
		_state = candidate
		candidate = null
		return true


	func _release_writer(_phase: StringName) -> bool:
		candidate = null
		reserved = false
		return true


	func serialize_full_history(_budget: GFExecutionBudget) -> Dictionary:
		return { "ok": true, "data": _state.duplicate(true) }


	func validate_full_history(data: Dictionary, _command_builder: Callable) -> Dictionary:
		return { "ok": data.get("undo") is Array and data.get("redo") is Array }


	func create_history_checkpoint() -> Dictionary:
		var before: Dictionary = _state
		var matches: Callable = func() -> bool:
			return candidate == null and is_same(_state, before)
		var restore: Callable = func() -> bool:
			candidate = null
			_state = before
			return true
		return { "matches": matches, "restore": restore }


	func deserialize_full_history(
		data: Dictionary,
		_command_builder: Callable,
		_budget: GFExecutionBudget
	) -> Dictionary:
		deserialize_calls += 1
		candidate = data.duplicate(true)
		return { "ok": true }


class LogHistoryUtility extends StableHistoryUtility:
	var invalid_receipt: bool = false

	func _init() -> void:
		_state = { "records": [], "position": 0 }


	func validate_full_history(data: Dictionary, _command_builder: Callable) -> Dictionary:
		if invalid_receipt:
			return { "ok": 1 }
		if not data.get("records") is Array or not data.get("position") is int:
			return { "ok": false }
		var records: Array = data["records"]
		var position: int = data["position"]
		return { "ok": position >= 0 and position <= records.size() }


class CommitRejectingHistoryUtility extends StableHistoryUtility:
	func deserialize_full_history(
		data: Dictionary,
		_command_builder: Callable,
		_budget: GFExecutionBudget
	) -> Dictionary:
		var undo_entries: Array = GFVariantData.get_option_array(data, "undo")
		var first_entry: Dictionary = {}
		if not undo_entries.is_empty() and undo_entries[0] is Dictionary:
			first_entry = undo_entries[0]
		if GFVariantData.get_option_string(first_entry, "id") == "target":
			candidate = {
				"undo": [
					{ "id": "corrupted" },
				],
				"redo": [],
			}
			return { "ok": true }
		candidate = data.duplicate(true)
		return { "ok": true }


class InvalidCheckpointHistory extends CommitRejectingHistoryUtility:
	var mode: String
	var restore_calls: int = 0

	func create_history_checkpoint() -> Dictionary:
		var before: Dictionary = _state
		var matches: Callable = func() -> Variant:
			if mode == "invalid_result":
				return 1
			return candidate == null and is_same(_state, before)
		var restore: Callable = func() -> bool:
			restore_calls += 1
			candidate = null
			_state = before.duplicate(true) if mode == "value_only" else before
			return mode != "rejected"
		if mode == "arity":
			restore = func(_arg: int) -> bool:
				return true
		return { "matches": matches, "restore": restore }


class CaptureModelMutatingHistoryUtility extends GFUtility:
	var model: CaptureMutationVictimModel = null
	var mutate_on_serialization_call: int = 1
	var _serialization_calls: int = 0

	func inject_dependencies(architecture: GFArchitecture) -> void:
		super.inject_dependencies(architecture)
		var _registered_service: bool = architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, self)


	func get_global_history_state() -> Dictionary:
		return { "busy": false, "revision": 0 }


	func serialize_full_history(_budget: GFExecutionBudget) -> Dictionary:
		_serialization_calls += 1
		if (model != null and _serialization_calls == mutate_on_serialization_call):
			model.value = 90
		return {
			"ok": true,
			"data": {
				"undo": [
					{ "id": "baseline" },
				],
				"redo": [],
			},
		}


class RegistryMutationArchitecture extends GFArchitecture:
	func replace_model_identity_for_test(script: Script, replacement: GFModel) -> void:
		_models[script] = replacement


class IdentityReplacingModel extends GFModel:
	var value: int = 0
	var from_dict_calls: int = 0
	var replacement: IdentityReplacingModel = null

	func get_save_key() -> StringName:
		return &"identity_replacing_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func get_model_script() -> Script:
		var script_value: Variant = get_script()
		if script_value is Script:
			var model_script: Script = script_value
			return model_script
		return null


	func from_dict(data: Dictionary) -> void:
		from_dict_calls += 1
		value = GFVariantData.get_option_int(data, "value")
		if value != 100 or replacement == null:
			return
		var architecture: GFArchitecture = _get_architecture_or_null()
		if architecture is RegistryMutationArchitecture:
			var mutation_architecture: RegistryMutationArchitecture = architecture
			mutation_architecture.replace_model_identity_for_test(
				get_model_script(),
				replacement
			)


class PeerKeyMutatingModel extends GFModel:
	var value: int = 0
	var from_dict_calls: int = 0
	var peer: MutableSaveKeyModel = null

	func get_save_key() -> StringName:
		return &"peer_key_mutating_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		from_dict_calls += 1
		value = GFVariantData.get_option_int(data, "value")
		if value == 100 and peer != null:
			peer.save_key = &"mutable_save_key_model_changed"


class MutableSaveKeyModel extends GFModel:
	var value: int = 0
	var from_dict_calls: int = 0
	var save_key: StringName = &"mutable_save_key_model"

	func get_save_key() -> StringName:
		return save_key


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		from_dict_calls += 1
		value = GFVariantData.get_option_int(data, "value")


class SelfKeyMutatingModel extends GFModel:
	var value: int = 0
	var from_dict_calls: int = 0
	var save_key: StringName = &"self_key_mutating_model"

	func get_save_key() -> StringName:
		return save_key


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		from_dict_calls += 1
		value = GFVariantData.get_option_int(data, "value")
		if value == 100:
			save_key = &"self_key_mutating_model_changed"


class PassiveHistoryStore extends RefCounted:
	var deserialize_calls: int = 0
	var _state: Dictionary = {
		"undo": [
			{ "id": "replacement" },
		],
		"redo": [],
	}

	func get_global_history_state() -> Dictionary:
		return { "busy": false, "revision": 0 }


	func serialize_full_history(_budget: GFExecutionBudget) -> Dictionary:
		return { "ok": true, "data": _state.duplicate(true) }


	func deserialize_full_history(
		data: Dictionary,
		_command_builder: Callable,
		_budget: GFExecutionBudget
	) -> Dictionary:
		deserialize_calls += 1
		_state = data.duplicate(true)
		return { "ok": true }


class ReplacingHistoryUtility extends StableHistoryUtility:
	var replacement: PassiveHistoryStore = null

	func deserialize_full_history(
		data: Dictionary,
		command_builder: Callable,
		_budget: GFExecutionBudget
	) -> Dictionary:
		var result: Dictionary = super.deserialize_full_history(
			data,
			command_builder,
			_budget
		)
		if replacement == null:
			return result
		var architecture: GFArchitecture = _get_architecture_or_null()
		if architecture == null:
			return result
		var _unregistered: bool = architecture.unregister_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, self)
		var _registered: bool = architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, replacement)
		return result


class VerifyReplacingHistoryUtility extends StableHistoryUtility:
	var replacement: PassiveHistoryStore = null
	var _replace_during_verify: bool = false

	func deserialize_full_history(
		data: Dictionary,
		command_builder: Callable,
		_budget: GFExecutionBudget
	) -> Dictionary:
		var result: Dictionary = super.deserialize_full_history(
			data,
			command_builder,
			_budget
		)
		_replace_during_verify = true
		return result


	func _readback() -> Dictionary:
		var snapshot: Dictionary = super._readback()
		if not _replace_during_verify or replacement == null:
			return snapshot
		_replace_during_verify = false
		var architecture: GFArchitecture = _get_architecture_or_null()
		if architecture == null:
			return snapshot
		var _unregistered: bool = architecture.unregister_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, self)
		var _registered: bool = architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, replacement)
		return snapshot


class AggregateFirstModel extends GFModel:
	var value: int = 0

	func get_save_key() -> StringName:
		return &"aggregate_first_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")


class LaterCorruptingModel extends GFModel:
	var value: int = 0
	var first_model: AggregateFirstModel = null

	func get_save_key() -> StringName:
		return &"later_corrupting_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")
		if value == 200 and first_model != null:
			first_model.value = 999


class RollbackTriggerModel extends GFModel:
	var value: int = 0

	func get_save_key() -> StringName:
		return &"rollback_trigger_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		var requested_value: int = GFVariantData.get_option_int(data, "value")
		value = requested_value + 1 if requested_value == 200 else requested_value


class RollbackCorruptingFirstModel extends GFModel:
	var value: int = 0
	var peer: RollbackTriggerModel = null

	func get_save_key() -> StringName:
		return &"rollback_corrupting_first_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")
		if value == 10 and peer != null:
			peer.value = 999


class ModelCorruptingHistoryUtility extends StableHistoryUtility:
	var model: RollbackModel = null

	func deserialize_full_history(
		data: Dictionary,
		command_builder: Callable,
		_budget: GFExecutionBudget
	) -> Dictionary:
		var result: Dictionary = super.deserialize_full_history(
			data,
			command_builder,
			_budget
		)
		var undo_entries: Array = GFVariantData.get_option_array(data, "undo")
		var first_entry: Dictionary = {}
		if not undo_entries.is_empty() and undo_entries[0] is Dictionary:
			first_entry = undo_entries[0]
		if (GFVariantData.get_option_string(first_entry, "id") == "target" and model != null):
			model.value = 999
		return result


class HistoryCorruptingRollbackModel extends GFModel:
	var value: int = 0
	var history_store: CommitRejectingHistoryUtility = null

	func get_save_key() -> StringName:
		return &"history_corrupting_rollback_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")
		if value == 10 and history_store != null:
			history_store._state = {
				"undo": [
					{ "id": "rollback_corrupted" },
				],
				"redo": [],
			}


class TreeRestoreModel extends GFModel:
	var state: Dictionary = {}
	var writes: int = 0
	var split_rollback: bool = false


	func get_save_key() -> StringName:
		return &"tree"


	func get_snapshot_source() -> Dictionary:
		return { "view": state, "revision": writes }


	func uses_snapshot_value_tree() -> bool:
		return true


	func to_dict() -> Dictionary:
		return state


	func from_dict(data: Dictionary) -> void:
		writes += 1
		if data.has("reject"):
			state["a"][0] = 1000
			state["p"][0] = 2000
			state["typed"][&"amount"] = 0
			state.clear()
			return
		state = data
		if split_rollback:
			var a: Array = state["a"]
			state["b"] = a.duplicate()


class LinkedModel extends GFModel:
	var rebuild_values: bool = false
	var break_packed_links: bool = false
	var state: Dictionary = {}
	var split: bool = false

	func get_save_key() -> StringName:
		return &"linked"


	# 本夹具在捕获期间不改写已交付的视图。
	func get_snapshot_source() -> Dictionary:
		return { "immutable": true, "view": to_dict() }


	func to_dict() -> Dictionary:
		return state


	func from_dict(data: Dictionary) -> void:
		state = data.duplicate(true) if split else data
		if rebuild_values:
			var rows: Array = state["right"]
			rows[0] = Vector3.ZERO
			rows[1] = Vector3.ZERO
			rows[5] = PackedVector3Array([Vector3.ZERO, Vector3.ZERO])
			state = {
				"point": state["point"],
				"left": rows,
				"right": rows,
			}
		if state.has("fail"):
			state["fail"] = false
		if break_packed_links and state.has("b"):
			var packed: PackedInt32Array = state["b"]
			state["b"] = packed.duplicate()


class ConcurrentRestoreFirstModel extends GFModel:
	var on_apply: Callable
	var observe: Callable
	var revision: int = 0
	var value: int = 0:
		set(next):
			value = next
			revision += 1
	var writes: Array[int] = []

	func get_save_key() -> StringName:
		return &"concurrent_restore_first_model"


	func get_snapshot_source() -> Dictionary:
		return {
			"revision": revision,
			"view": { "value": value },
		}


	func to_dict() -> Dictionary:
		if observe.is_valid():
			observe.call()
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")
		writes.append(value)
		if on_apply.is_valid():
			on_apply.call()


class ConcurrentRestoreSecondModel extends GFModel:
	var value: int = 0

	func get_save_key() -> StringName:
		return &"concurrent_restore_second_model"


	# 本夹具在捕获期间不改写已交付的视图。
	func get_snapshot_source() -> Dictionary:
		return { "immutable": true, "view": to_dict() }


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")


class ReentrantRestoreModel extends GFModel:
	var value: int = 0
	var reentrant_result: Dictionary = {}
	var _attempted_reentry: bool = false

	func get_save_key() -> StringName:
		return &"reentrant_restore_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")
		if value != 100 or _attempted_reentry:
			return
		_attempted_reentry = true
		var architecture: GFArchitecture = _get_architecture_or_null()
		if architecture == null:
			return
		reentrant_result = architecture.restore_all_models_state(
			{
				"reentrant_restore_model": { "value": 200 },
			}
		)


class CaptureReentrantRestoreModel extends GFModel:
	var value: int = 0
	var reentrant_result: Dictionary = {}
	var _attempted_reentry: bool = false

	func get_save_key() -> StringName:
		return &"capture_reentrant_restore_model"


	func to_dict() -> Dictionary:
		var captured_value: int = value
		if not _attempted_reentry:
			_attempted_reentry = true
			var architecture: GFArchitecture = _get_architecture_or_null()
			if architecture != null:
				reentrant_result = architecture.restore_all_models_state(
					{
						"capture_reentrant_restore_model": { "value": 200 },
					}
				)
		return { "value": captured_value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")


class RestoreReentrantCaptureModel extends GFModel:
	var value: int = 0
	var reentrant_result: Dictionary = {}
	var _attempted_reentry: bool = false

	func get_save_key() -> StringName:
		return &"restore_reentrant_capture_model"


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = GFVariantData.get_option_int(data, "value")
		if _attempted_reentry:
			return
		_attempted_reentry = true
		var architecture: GFArchitecture = _get_architecture_or_null()
		if architecture != null:
			reentrant_result = architecture.get_global_snapshot()


class CustomTransferBase extends RefCounted:
	var reserved: bool = false
	var checkpoints: int = 0

	func get_global_history_state() -> Dictionary:
		return { "busy": reserved, "revision": 0 }


	func begin_global_history_restore() -> Dictionary:
		if reserved:
			return {}
		reserved = true
		return {
			"release": _release_writer,
			"commit": _unexpected,
			"readback": serialize_full_history.bind(null),
			"apply": Callable(self, "deserialize_full_history"),
			"checkpoint": create_history_checkpoint,
		}


	func _release_writer(_phase: StringName) -> bool:
		reserved = false
		return true


	func serialize_full_history(_budget: GFExecutionBudget) -> Dictionary:
		return { "ok": true, "data": {} }


	func create_history_checkpoint() -> Dictionary:
		checkpoints += 1
		return { "matches": _unexpected, "restore": _unexpected }


	func _unexpected() -> bool:
		return false


class UnexpectedTransfer extends CustomTransferBase:
	func deserialize_full_history(
		_data: Dictionary,
		_builder: Callable,
		_budget: GFExecutionBudget
	) -> Dictionary:
		return { "ok": true }


class BadValidatePayload extends UnexpectedTransfer:
	func validate_full_history(_data: Array, _builder: Callable) -> Dictionary:
		return { "ok": true }


class BadValidateBuilder extends UnexpectedTransfer:
	func validate_full_history(_data: Dictionary, _builder: String) -> Dictionary:
		return { "ok": true }


class OldValidateStore extends UnexpectedTransfer:
	func validate_full_history(_data: Dictionary) -> Dictionary:
		return { "ok": true }


class BadTypedPayload extends UnexpectedTransfer:
	func validate_full_history(_data: Dictionary[String, int], _builder: Callable) -> Dictionary:
		return { "ok": true }


class BadBudgetType extends CustomTransferBase:
	func validate_full_history(_data: Dictionary, _builder: Callable) -> Dictionary:
		return { "ok": true }


	func deserialize_full_history(
		_data: Dictionary,
		_builder: Callable,
		_budget: int
	) -> Dictionary:
		return { "ok": true }


class BrokenReceiptStore extends StableHistoryUtility:
	var break_validation: bool = false

	func validate_full_history(data: Dictionary, command_builder: Callable) -> Dictionary:
		return {} if break_validation else super.validate_full_history(data, command_builder)


	func deserialize_full_history(
		data: Dictionary,
		command_builder: Callable,
		budget: GFExecutionBudget
	) -> Dictionary:
		var _applied: Dictionary = super.deserialize_full_history(
			data,
			command_builder,
			budget
		)
		return {}


class IndexedHistory extends StableHistoryUtility:
	const ACCESS = preload("res://addons/gf/kernel/core/gf_variant_access.gd")
	var command: GFUndoableCommand

	func _decode(data: Dictionary) -> Dictionary[String, int]:
		return { "snapshot": data["rows"][data["undo"][0]] }


	func validate_full_history(data: Dictionary, command_builder: Callable) -> Dictionary:
		var signature: Dictionary = ACCESS.check_call(
			command_builder,
			[TYPE_DICTIONARY]
		)
		if not signature["ok"]:
			return { "ok": false }
		var types: PackedStringArray = signature.get(
			"dictionary_types",
			PackedStringArray()
		)
		return {
			"ok": ACCESS.accepts_dictionary(
				_decode(data),
				types
			),
		}


	func deserialize_full_history(
		data: Dictionary,
		command_builder: Callable,
		budget: GFExecutionBudget
	) -> Dictionary:
		command = command_builder.call(_decode(data))
		return super.deserialize_full_history(
			data,
			command_builder,
			budget
		)


class VectorPayloadModel extends GFModel:
	var value: Variant

	func get_save_key() -> StringName:
		return &"vectors"


	# 本夹具在捕获期间不改写已交付的视图。
	func get_snapshot_source() -> Dictionary:
		return { "immutable": true, "view": to_dict() }


	func to_dict() -> Dictionary:
		return { "value": value }


	func from_dict(data: Dictionary) -> void:
		value = data["value"]


class UnstableCaptureModel extends GFModel:
	var reads: int = 0

	func get_save_key() -> StringName:
		return &"unstable"


	func get_snapshot_source() -> Dictionary:
		reads += 1
		return {
			"revision": reads,
			"view": { "value": reads },
		}


	func to_dict() -> Dictionary:
		reads += 1
		return { "value": reads }


class RejectedValueCommand extends GFUndoableCommand:
	var model: ConcurrentRestoreFirstModel

	func undo(context: GFUndoableCommand.HistoryContext) -> Variant:
		model.value = context.get_snapshot()
		return true


	func execute(context: GFUndoableCommand.HistoryContext = null) -> Variant:
		return undo(context)


class PendingDelta extends GFUndoableCommand:
	var ticket: Completion
	var model: ConcurrentRestoreFirstModel

	func execute(_context: GFUndoableCommand.HistoryContext = null) -> Variant:
		model.value += 3
		ticket = Completion.new()
		return ticket.completed


	func undo(_context: GFUndoableCommand.HistoryContext) -> Variant:
		model.value -= 3
		ticket = Completion.new()
		return ticket.completed


	func finish() -> void:
		var _sent: bool = ticket.finish(true)


class ExportOnlyHistory extends RefCounted:
	var reads: int = 0

	func serialize_full_history(_budget: GFExecutionBudget) -> Dictionary:
		reads += 1
		return {
			"ok": true,
			"data": { "undo": [], "redo": [] },
		}


class ObservedHistory extends ExportOnlyHistory:
	var state: Dictionary = { "busy": false, "revision": 0 }
	var advance: bool = false

	func get_global_history_state() -> Dictionary:
		return state


	func serialize_full_history(budget: GFExecutionBudget) -> Dictionary:
		if advance:
			state["revision"] += 1
		return super.serialize_full_history(budget)
