## 测试 GFQuestUtility 的任务推进与 simple event 清理行为。
extends GutTest

var _quest: TrackingQuestUtility


class TrackingQuestUtility extends GFQuestUtility:
	var disposed_called: bool = false

	func dispose() -> void:
		disposed_called = true
		super.dispose()


func before_each() -> void:
	var arch: GFArchitecture = GFArchitecture.new()
	Gf._architecture = arch

	_quest = TrackingQuestUtility.new()
	await Gf.register_utility(_quest)
	await Gf.set_architecture(arch)
	await get_tree().process_frame


func after_each() -> void:
	var arch: GFArchitecture = Gf.get_architecture()
	if arch != null:
		arch.dispose()
		await Gf.set_architecture(GFArchitecture.new())
	await get_tree().process_frame


func test_quest_progress() -> void:
	_start_counted(
		&"kill_slimes",
		&"enemy_died",
		3
	)

	_quest.emit_quest_event(&"enemy_died", 1)
	var q_data: Dictionary = _quest.get_quest_report(&"kill_slimes")
	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		1
	)
	assert_false(_quest.is_quest_completed(&"kill_slimes"))

	_quest.emit_quest_event(&"enemy_died", 2)
	q_data = _quest.get_quest_report(&"kill_slimes")
	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		3
	)
	assert_true(_quest.is_quest_completed(&"kill_slimes"))
	assert_eq(
		GFVariantData.get_option_int(
			_quest.get_debug_snapshot(),
			"event_count",
			-1
		),
		0,
		"最后一个任务完成后应注销对应事件监听。"
	)


func test_direct_and_bus_inputs_each_apply_once() -> void:
	_start_counted(
		&"count",
		&"coin",
		10
	)
	_quest.apply_event(&"coin", 2)
	assert_eq(
		_quest.get_quest_state(&"count").get_current_count(),
		2
	)
	Gf.send_simple_event(
		&"coin",
		{ "amount": 2 }
	)
	assert_eq(
		_quest.get_quest_state(&"count").get_current_count(),
		4
	)
	Gf.send_simple_event(
		&"coin",
		{ "amount": "2" }
	)
	assert_eq(
		_quest.get_quest_state(&"count").get_current_count(),
		4
	)
	_quest.emit_quest_event(&"coin", 2)
	assert_eq(
		_quest.get_quest_state(&"count").get_current_count(),
		6
	)


func test_quest_integration_with_simple_event() -> void:
	_start_counted(
		&"collect_coins",
		&"money_looted",
		10
	)

	Gf.send_simple_event(&"money_looted", 5)
	assert_eq(
		_quest.get_quest_progress(&"collect_coins"),
		0.5
	)

	Gf.send_simple_event(
		&"money_looted",
		{ "amount": 5 }
	)
	assert_true(_quest.is_quest_completed(&"collect_coins"))


func test_start_signal_can_dispatch_target_event_without_losing_progress() -> void:
	var _connected: int = _quest.quest_started.connect(
		func(quest_id: StringName) -> void:
			if quest_id == &"signal_event":
				Gf.send_simple_event(&"signal_target", 1)
	)

	_start_counted(
		&"signal_event",
		&"signal_target",
		1
	)

	assert_true(
		_quest.is_quest_completed(&"signal_event"),
		"quest_started 观察到的 active 任务必须已经拥有目标事件订阅。"
	)


func test_start_signal_cancellation_does_not_leave_event_subscription() -> void:
	var progressed_count: Array[int] = [0]
	var _started_connected: int = _quest.quest_started.connect(
		func(quest_id: StringName) -> void:
			if quest_id == &"cancel_on_start":
				var _cancelled: bool = _quest.cancel_quest(quest_id)
	)
	var _progress_connected: int = _quest.quest_progressed.connect(
		func(
			quest_id: StringName,
			_current: int,
			_target: int
		) -> void:
			if quest_id == &"cancel_on_start":
				progressed_count[0] += 1
	)

	_start_counted(
		&"cancel_on_start",
		&"cancel_target",
		1
	)
	Gf.send_simple_event(&"cancel_target", 1)

	assert_eq(
		_quest.get_quest_status(&"cancel_on_start"),
		GFQuestUtility.STATUS_CANCELLED,
		"started 回调内取消必须成为唯一终态。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			_quest.get_debug_snapshot(),
			"event_count",
			-1
		),
		0,
		"started 回调内取消后不得重新附着事件订阅。"
	)
	assert_eq(
		progressed_count[0],
		0,
		"取消后目标事件不得继续推进任务。"
	)


func test_float_payload_is_rejected_without_implicit_rounding() -> void:
	_start_counted(
		&"collect_parts",
		&"part_looted",
		3
	)

	Gf.send_simple_event(&"part_looted", 1.6)

	var q_data: Dictionary = _quest.get_quest_report(&"collect_parts")
	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		0,
		"非法 payload 不得改变整数累计进度。"
	)


func test_non_finite_payload_is_rejected_without_progress() -> void:
	_start_counted(
		&"finite_progress",
		&"progress_event",
		5
	)

	Gf.send_simple_event(&"progress_event", NAN)
	Gf.send_simple_event(&"progress_event", INF)

	var q_data: Dictionary = _quest.get_quest_report(&"finite_progress")
	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		0,
		"非法 payload 不得改变整数累计进度。"
	)


func test_progress_addition_saturates_before_int64_overflow() -> void:
	_start_counted(
		&"overflow_safe",
		&"progress_event",
		10
	)

	Gf.send_simple_event(&"progress_event", 1)
	Gf.send_simple_event(&"progress_event", 9223372036854775807)

	var q_data: Dictionary = _quest.get_quest_report(&"overflow_safe")
	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		10,
		"极大增量应在加法前判溢出并夹到目标值。"
	)
	assert_true(
		_quest.is_quest_completed(&"overflow_safe"),
		"溢出防护不得把正向进度翻转为负数。"
	)


func test_out_of_range_float_payload_is_rejected() -> void:
	_start_counted(
		&"float_range",
		&"progress_event",
		5
	)

	Gf.send_simple_event(&"progress_event", 1.0e30)

	var q_data: Dictionary = _quest.get_quest_report(&"float_range")
	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		0,
		"非法 payload 不得改变整数累计进度。"
	)


func test_negative_payload_amount_is_ignored_by_default() -> void:
	_start_counted(
		&"hold_progress",
		&"progress_event",
		3
	)

	Gf.send_simple_event(&"progress_event", 2)
	Gf.send_simple_event(&"progress_event", -5)

	var q_data: Dictionary = _quest.get_quest_report(&"hold_progress")
	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		2,
		"默认不应允许负数 payload 反向扣减任务进度。"
	)


func test_negative_payload_amount_can_be_enabled() -> void:
	_start_counted(
		&"decay_progress",
		&"progress_event",
		3,
		true
	)

	Gf.send_simple_event(&"progress_event", 2)
	Gf.send_simple_event(&"progress_event", -1)

	var q_data: Dictionary = _quest.get_quest_report(&"decay_progress")
	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		1,
		"显式开启后应允许负数 payload 调整进度。"
	)


func test_negative_progress_percentage_is_clamped_to_documented_range() -> void:
	_start_counted(
		&"decay_progress",
		&"progress_event",
		3,
		true
	)

	Gf.send_simple_event(&"progress_event", -1)

	var q_data: Dictionary = _quest.get_quest_report(&"decay_progress")
	assert_eq(
		GFVariantData.get_option_int(q_data, "current_count"),
		-1,
		"原始任务计数仍应允许负数。"
	)
	assert_eq(
		_quest.get_quest_progress(&"decay_progress"),
		0.0,
		"公开进度百分比应保持在 0..1。"
	)


func test_cancel_last_quest_unregisters_event_listener() -> void:
	_start_counted(
		&"cleanup_listener",
		&"enemy_died",
		3
	)

	assert_true(
		_quest.cancel_quest(&"cleanup_listener"),
		"取消 active 任务应成功。"
	)

	assert_eq(
		GFVariantData.get_option_int(
			_quest.get_debug_snapshot(),
			"event_count",
			-1
		),
		0,
		"最后一个任务取消后应注销对应事件监听。"
	)


func test_definition_rejects_empty_required_ids() -> void:
	assert_null(GFQuestDefinition.create(&"", &"event"))
	assert_null(GFQuestDefinition.create(&"quest", &""))
	assert_false(_quest.define_quest(null))
	assert_eq(
		_quest.get_quest_report(&"quest"),
		{}
	)


func test_nested_payload_is_rejected_without_recursion() -> void:
	_start_counted(
		&"nested_payload",
		&"nested_event",
		3
	)
	var payload: Variant = { "amount": 1 }
	for i: int in range(20):
		payload = { "amount": payload }

	Gf.send_simple_event(&"nested_event", payload)
	var q_data: Dictionary = _quest.get_quest_report(&"nested_payload")

	assert_eq(
		GFVariantData.get_option_int(
			q_data,
			"current_count",
			-1
		),
		0,
		"非法 payload 不得改变整数累计进度。"
	)


func test_zero_target_quest_completes_immediately() -> void:
	watch_signals(_quest)

	_start_counted(
		&"already_done",
		&"unused_event",
		0
	)

	assert_true(
		_quest.is_quest_completed(&"already_done"),
		"target_count <= 0 的任务应立即完成。"
	)
	assert_eq(
		_quest.get_quest_progress(&"already_done"),
		1.0,
		"立即完成任务的进度应为 100%。"
	)
	assert_signal_emitted(
		_quest,
		"quest_completed",
		"立即完成任务应发出完成信号。"
	)


func test_quest_lifecycle_blocker_and_debug_snapshot() -> void:
	watch_signals(_quest)
	_define_counted(
		&"gated",
		&"gate_event",
		1,
		{ "chapter": 1 }
	)
	assert_eq(
		_quest.get_quest_status(&"gated"),
		GFQuestUtility.STATUS_AVAILABLE,
		"define_quest 应创建可接取任务。"
	)
	assert_signal_emitted(
		_quest,
		"quest_available",
		"任务进入 available 时应发出信号。"
	)

	var gate: Dictionary = { "allow": false }
	_quest.add_completion_blocker(
		&"gated",
		func(_quest_id: StringName, _report: Dictionary) -> Dictionary:
			return { "ok": GFVariantData.get_option_bool(gate, "allow"), "reason": "locked" }
	)

	assert_true(
		_quest.accept_quest(&"gated"),
		"可接取任务应能进入 active。"
	)
	_quest.emit_quest_event(&"gate_event", 1)
	assert_eq(
		_quest.get_quest_status(&"gated"),
		GFQuestUtility.STATUS_ACTIVE,
		"被阻塞时任务应保持 active。"
	)
	assert_signal_emitted(
		_quest,
		"quest_completion_blocked",
		"完成阻塞器拒绝时应发出阻塞信号。"
	)

	gate["allow"] = true
	assert_true(
		_quest.complete_quest(&"gated"),
		"阻塞解除后应允许手动完成。"
	)
	assert_eq(
		_quest.get_quest_status(&"gated"),
		GFQuestUtility.STATUS_COMPLETED,
		"完成后状态应更新。"
	)
	assert_true(
		_quest.get_quests_by_status(GFQuestUtility.STATUS_COMPLETED).has("gated"),
		"状态查询应包含完成任务。"
	)
	var snapshot: Dictionary = _quest.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(snapshot, "quest_count"),
		1,
		"调试快照应统计任务数量。"
	)
	var quests: Dictionary = GFVariantData.get_option_dictionary(snapshot, "quests")
	var gated_report: Dictionary = GFVariantData.get_option_dictionary(quests, "gated")
	var metadata: Dictionary = GFVariantData.get_option_dictionary(gated_report, "metadata")
	assert_eq(
		GFVariantData.get_option_int(metadata, "chapter"),
		1,
		"任务报告应保留 metadata。"
	)


func test_acceptance_condition_can_block_accepting_quest() -> void:
	watch_signals(_quest)
	_define_counted(
		&"locked",
		&"gate_event",
		1
	)
	_quest.add_acceptance_condition(
		&"locked",
		func(_quest_id: StringName, _report: Dictionary) -> Dictionary:
			return { "ok": false, "reason": "missing_key", }
	)

	assert_false(
		_quest.accept_quest(&"locked"),
		"接取条件拒绝时不应进入 active。"
	)
	assert_eq(
		_quest.get_quest_status(&"locked"),
		GFQuestUtility.STATUS_AVAILABLE,
		"被拒绝后任务应保持 available。"
	)
	assert_signal_emitted(
		_quest,
		"quest_acceptance_blocked",
		"接取条件拒绝时应发出信号。"
	)

	_quest.clear_acceptance_conditions(&"locked")
	assert_true(
		_quest.accept_quest(&"locked"),
		"清空条件后应可接取。"
	)


func test_accept_signal_can_dispatch_target_event_without_losing_progress() -> void:
	_define_counted(
		&"signal_accept",
		&"accept_target",
		1
	)
	var _connected: int = _quest.quest_started.connect(
		func(quest_id: StringName) -> void:
			if quest_id == &"signal_accept":
				Gf.send_simple_event(&"accept_target", 1)
	)

	var accepted: bool = _quest.accept_quest(&"signal_accept")

	assert_true(accepted, "合法任务应成功接取。")
	assert_true(
		_quest.is_quest_completed(&"signal_accept"),
		"accept 的 started 信号也必须观察到已提交的事件订阅。"
	)


func test_acceptance_condition_reentry_cannot_revive_cancelled_quest() -> void:
	_define_counted(
		&"cancel_during_acceptance",
		&"accept_target",
		1
	)
	_quest.add_acceptance_condition(
		&"cancel_during_acceptance",
		func(quest_id: StringName, _report: Dictionary) -> bool:
			var _cancelled: bool = _quest.cancel_quest(quest_id)
			return true
	)

	var accepted: bool = _quest.accept_quest(&"cancel_during_acceptance")

	assert_false(accepted, "条件回调已改变任务状态时外层接取不得继续提交。")
	assert_eq(
		_quest.get_quest_status(&"cancel_during_acceptance"),
		GFQuestUtility.STATUS_CANCELLED,
		"条件回调先提交的取消状态必须保留。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			_quest.get_debug_snapshot(),
			"event_count",
			-1
		),
		0,
		"被取消任务不得附着目标事件。"
	)


func test_counted_definition_rejects_empty_metric_before_publication() -> void:
	watch_signals(_quest)
	assert_null(
		GFQuestDefinition.create(
			&"broken",
			&"",
			{ "target": 1 }
		)
	)
	assert_false(_quest.define_quest(null))
	assert_signal_not_emitted(_quest, "quest_available")
	assert_eq(
		_quest.get_quest_report(&"broken"),
		{}
	)


func test_condition_dictionary_must_declare_ok_field() -> void:
	watch_signals(_quest)
	_define_counted(
		&"strict",
		&"gate_event",
		1
	)
	_quest.add_acceptance_condition(
		&"strict",
		func(_quest_id: StringName, _report: Dictionary) -> Dictionary:
			return { "reason": "ambiguous", }
	)

	assert_false(
		_quest.accept_quest(&"strict"),
		"条件字典缺少 ok 字段时应按无效条件结果拒绝。"
	)
	assert_eq(
		_quest.get_quest_status(&"strict"),
		GFQuestUtility.STATUS_AVAILABLE,
		"无效条件结果不应推进任务生命周期。"
	)
	assert_signal_emitted(
		_quest,
		"quest_acceptance_blocked",
		"无效条件结果应通过阻塞信号显式暴露。"
	)


func test_available_quest_cannot_be_completed_before_acceptance() -> void:
	watch_signals(_quest)
	_define_counted(
		&"locked",
		&"gate_event",
		1
	)
	_quest.add_acceptance_condition(
		&"locked",
		func(_quest_id: StringName, _report: Dictionary) -> Dictionary:
			return { "ok": false, "reason": "missing_key", }
	)

	assert_false(
		_quest.complete_quest(&"locked"),
		"available 任务未接取前不应被手动完成。"
	)
	assert_eq(
		_quest.get_quest_status(&"locked"),
		GFQuestUtility.STATUS_AVAILABLE,
		"手动完成失败后任务应保持 available。"
	)
	assert_signal_not_emitted(
		_quest,
		"quest_completed",
		"被接取条件保护的任务不应绕过生命周期完成。"
	)


func test_completion_blocker_reentry_cannot_double_commit_terminal_state() -> void:
	watch_signals(_quest)
	_start_counted(
		&"cancel_during_completion",
		&"complete_target",
		1
	)
	_quest.add_completion_blocker(
		&"cancel_during_completion",
		func(quest_id: StringName, _report: Dictionary) -> bool:
			var _cancelled: bool = _quest.cancel_quest(quest_id)
			return true
	)

	Gf.send_simple_event(&"complete_target", 1)

	assert_eq(
		_quest.get_quest_status(&"cancel_during_completion"),
		GFQuestUtility.STATUS_CANCELLED,
		"完成阻塞器先提交的取消必须成为唯一终态。"
	)
	assert_signal_emitted(
		_quest,
		"quest_cancelled",
		"合法取消终态应发出信号。"
	)
	assert_signal_not_emitted(
		_quest,
		"quest_completed",
		"同一转换不得随后再次提交 completed。"
	)
	assert_signal_not_emitted(
		_quest,
		"quest_completion_blocked",
		"状态已由回调改变时不得再发布过期的阻塞结果。"
	)


func test_fail_quest_detaches_listener_and_records_reason() -> void:
	watch_signals(_quest)
	_start_counted(
		&"timed",
		&"timer_done",
		2
	)

	assert_true(
		_quest.fail_quest(&"timed", "timeout"),
		"active 任务应可标记失败。"
	)
	assert_eq(
		_quest.get_quest_status(&"timed"),
		GFQuestUtility.STATUS_FAILED,
		"失败后状态应更新。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			_quest.get_debug_snapshot(),
			"event_count",
			-1
		),
		0,
		"失败后应注销事件监听。"
	)
	var timed_report: Dictionary = _quest.get_quest_report(&"timed")
	var timed_metadata: Dictionary = GFVariantData.get_option_dictionary(timed_report, "metadata")
	assert_eq(
		GFVariantData.get_option_string(timed_metadata, "last_failure_reason"),
		"timeout",
		"失败原因应写入 metadata。"
	)
	assert_signal_emitted(
		_quest,
		"quest_failed",
		"失败时应发出 quest_failed 信号。"
	)


func test_quest_parent_child_tree_report_aggregates_progress() -> void:
	_define_counted(
		&"root",
		&"root_event",
		1
	)
	assert_true(
		_quest.define_quest(
			GFQuestDefinition.create(
				&"child_a",
				&"",
				{ "completion": "external" }
			)
		)
	)
	_define_counted(
		&"child_b",
		&"child_b_event",
		1
	)

	assert_true(
		_quest.set_quest_parent(&"child_a", &"root"),
		"应能设置父子关系。"
	)
	assert_true(
		_quest.set_quest_parent(&"child_b", &"root"),
		"应能设置第二个子任务。"
	)
	assert_eq(
		_quest.get_child_quests(&"root"),
		PackedStringArray(["child_a", "child_b"]),
		"子任务 ID 应稳定排序。"
	)
	assert_false(
		_quest.set_quest_parent(&"root", &"child_a"),
		"不应允许形成循环父子关系。"
	)

	var _accept_quest_result_210: Variant = _quest.accept_quest(&"child_a")
	var _complete_quest_result_211: Variant = _quest.complete_quest(&"child_a")
	var report: Dictionary = _quest.get_quest_tree_report(&"root")

	assert_eq(
		GFVariantData.get_option_int(report, "total_count"),
		3,
		"树报告应统计根和所有子任务。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "completed_count"),
		1,
		"树报告应统计已完成任务数量。"
	)
	assert_almost_eq(
		GFVariantData.get_option_float(report, "aggregate_progress"),
		1.0 / 3.0,
		0.001,
		"树报告应提供聚合进度。"
	)


func test_quest_tree_report_handles_deep_valid_chains_iteratively() -> void:
	const QUEST_COUNT: int = 1024
	for index: int in range(QUEST_COUNT):
		var quest_id: StringName = StringName("quest_%04d" % index)
		_define_counted(
			quest_id,
			StringName("event_%04d" % index),
			1
		)
		if index > 0:
			var parent_id: StringName = StringName("quest_%04d" % (index - 1))
			assert_true(
				_quest.set_quest_parent(quest_id, parent_id),
				"合法深链应可建立父子关系。"
			)

	var report: Dictionary = _quest.get_quest_tree_report(&"quest_0000")

	assert_eq(
		GFVariantData.get_option_int(report, "total_count"),
		QUEST_COUNT,
		"深任务树报告应稳定统计全部节点。"
	)


func test_active_quest_unsubscribes_cleanly_on_utility_and_architecture_shutdown() -> void:
	for finish: StringName in [
		&"force",
		&"graceful",
		&"utility",
	]:
		var arch: GFArchitecture = GFArchitecture.new()
		var quest: GFQuestUtility = GFQuestUtility.new()
		assert_true(await arch.register_utility_instance(quest))
		assert_true(await arch.init())
		assert_true(
			quest.define_quest(
				GFQuestDefinition.create(
					&"coins",
					&"coin",
					{ "target": 10 }
				)
			)
		)
		assert_true(quest.accept_quest(&"coins"))
		var listeners: Dictionary = GFVariantData.get_option_dictionary(
			arch.get_event_debug_stats(),
			"simple_events"
		)
		assert_eq(
			GFVariantData.get_option_int(listeners, "coin"),
			1
		)
		match finish:
			&"force":
				arch.dispose()
			&"graceful":
				var result: GFArchitectureShutdownResult = await arch.shutdown_async()
				assert_eq(
					result.get_status(),
					GFArchitectureShutdownResult.Status.SUCCEEDED
				)
			&"utility":
				quest.dispose()
		listeners = GFVariantData.get_option_dictionary(
			arch.get_event_debug_stats(),
			"simple_events"
		)
		assert_eq(
			GFVariantData.get_option_int(listeners, "coin"),
			0
		)
		assert_push_error_count(0)
		if finish == &"utility":
			arch.dispose()


func test_dispose_unregisters_simple_event_listener() -> void:
	_start_counted(
		&"cleanup_listener",
		&"enemy_died",
		1
	)

	var arch: GFArchitecture = Gf.get_architecture()
	var quest_script: Script = _quest.get_script()
	assert_true(await arch.unregister_utility(quest_script))

	assert_true(_quest.disposed_called, "注销 Utility 时应执行 dispose。")
	Gf.send_simple_event(&"enemy_died", 1)
	assert_false(
		_quest.is_quest_completed(&"cleanup_listener"),
		"dispose 后旧 simple event 回调不应继续推进任务。"
	)


func _define_counted(
	quest_id: StringName,
	event_id: StringName,
	target: int,
	metadata: Dictionary = {}
) -> void:
	assert_true(
		_quest.define_quest(
			GFQuestDefinition.create(
				quest_id,
				event_id,
				{ "target": target, "metadata": metadata }
			)
		)
	)


func _start_counted(
	quest_id: StringName,
	event_id: StringName,
	target: int,
	allow_negative: bool = false
) -> void:
	assert_true(
		_quest.define_quest(
			GFQuestDefinition.create(
				quest_id,
				event_id,
				{ "target": target, "allow_negative": allow_negative }
			)
		)
	)
	assert_true(_quest.accept_quest(quest_id))
