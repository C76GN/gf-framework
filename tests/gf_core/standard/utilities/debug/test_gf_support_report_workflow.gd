## 测试 GFSupportReportWorkflow 的支持报告提交、离线入队与重放。
extends GutTest


# --- 私有变量 ---

var _storage_paths: Array[String] = []


# --- Godot 生命周期方法 ---

func after_each() -> void:
	for storage_path: String in _storage_paths:
		_remove_outbox_files(storage_path)
	_storage_paths.clear()


# --- 测试方法 ---

func test_workflow_queues_when_transport_is_missing_and_replays_later() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new().setup(
		GFSupportReportUtility.new(),
		outbox
	)
	var queued_result: Dictionary = workflow.submit_report(
		"Offline",
		{
			"include_diagnostics": false,
			"include_scene": false,
			"metadata": { "screen": "menu", },
			"transport_options": { "channel": "qa", },
		}
	)
	var captured_reports: Array[Dictionary] = []
	var _workflow_with_transport: GFSupportReportWorkflow = _authorize_transport(
		workflow,
		func(report: Dictionary, options: Dictionary) -> Dictionary:
			captured_reports.append(report)
			return { "ok": true, "metadata": options.duplicate(true), }
	)

	var replay_result: Dictionary = await workflow.replay_queued()
	var captured_metadata: Dictionary = GFVariantData.get_option_dictionary(
		captured_reports[0],
		"metadata"
	)
	var queue_result: Dictionary = GFVariantData.get_option_dictionary(queued_result, "queue_result")

	assert_eq(
		GFVariantData.get_option_string_name(queued_result, "status"),
		&"queued",
		"缺少 transport 时应进入离线队列。"
	)
	assert_true(
		GFVariantData.get_option_bool(queue_result, "persisted"),
		"离线交接成功必须确认已持久化。"
	)
	assert_true(
		FileAccess.file_exists(outbox.storage_path),
		"离线交接应创建独立测试事务文件。"
	)
	assert_eq(
		outbox.get_queue_size(),
		0,
		"重放成功后队列应清空。"
	)
	assert_eq(
		GFVariantData.get_option_int(replay_result, "succeeded"),
		1,
		"重放应成功提交一个报告。"
	)
	assert_eq(
		captured_reports.size(),
		1,
		"transport 应收到离线报告。"
	)
	assert_eq(
		GFVariantData.get_option_string(captured_metadata, "screen"),
		"menu",
		"构建报告应保留元数据。"
	)
	outbox.dispose()


## 外部提交回执保留，但已释放工作流不能恢复计数或发布旧完成通知。
func test_offline_replay_selects_the_current_consent_for_each_report() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new().setup(
		GFSupportReportUtility.new(),
		outbox
	)
	var received: Array[String] = []
	var connection: Dictionary = { "online": false }
	var receiver: Callable = func(report: Dictionary, _options: Dictionary) -> Dictionary:
		if connection["online"]:
			received.append(str(report["report_id"]))
			return { "ok": true }
		return { "ok": false, "error": "offline" }
	var grants: Dictionary[String, GFReportDeliveryGrant] = {}
	for report_id: String in ["save", "replay"]:
		var grant: GFReportDeliveryGrant = GFReportDeliveryGrant.new(
			receiver,
			&"support_report",
			report_id
		)
		grants[report_id] = grant
		var queued: Dictionary = workflow.submit_report(
			report_id,
			{
				"report_id": report_id,
				"transport": receiver,
				"delivery_grant": grant,
			}
		)
		assert_eq(
			GFVariantData.get_option_string_name(queued, "status"),
			&"queued"
		)
	connection["online"] = true
	var _bound: GFSupportReportWorkflow = workflow.set_transport(receiver)
	var missing: Dictionary = await workflow.replay_queued()
	assert_eq(
		GFVariantData.get_option_int(
			missing,
			"processed",
			-1
		),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(
			missing,
			"skipped",
			-1
		),
		2
	)
	assert_eq(received, [])
	var select_grant: Callable = func(envelope: GFRequestEnvelope) -> bool:
		if not workflow.handles_request(envelope):
			return false
		var current: GFReportDeliveryGrant = grants.get(envelope.delivery_id)
		if current == null or not current.allows(
			receiver,
			&"support_report",
			envelope.delivery_id
		):
			return false
		var _selected: GFSupportReportWorkflow = workflow.set_transport(receiver, current)
		return true
	outbox.replay_filter = select_grant
	grants["save"].revoke()
	var partial: Dictionary = await workflow.replay_queued()
	assert_eq(
		GFVariantData.get_option_int(
			partial,
			"succeeded",
			-1
		),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(
			partial,
			"skipped",
			-1
		),
		1
	)
	assert_eq(
		received,
		["replay"]
	)
	assert_eq(
		outbox.get_queue_size(),
		1
	)
	var retained: GFRequestEnvelope = outbox.get_pending_requests()[0]
	assert_eq(retained.delivery_id, "save")
	assert_eq(retained.attempt_count, 0)
	# 项目取得新的同意后，下一轮同时处理各有精确授权的两份报告。
	grants["save"] = GFReportDeliveryGrant.new(
		receiver,
		&"support_report",
		"save"
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			workflow.queue_report({ "report_id": "controls" }),
			"status"
		),
		&"queued"
	)
	grants["controls"] = GFReportDeliveryGrant.new(
		receiver,
		&"support_report",
		"controls"
	)
	var delivered: Dictionary = await workflow.replay_queued()
	assert_eq(
		GFVariantData.get_option_int(
			delivered,
			"succeeded",
			-1
		),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(
			delivered,
			"pending",
			-1
		),
		0
	)
	assert_eq(
		received,
		[
			"replay",
			"save",
			"controls",
		]
	)
	outbox.replay_filter = Callable()
	workflow.dispose()
	outbox.dispose()


func test_per_submission_grant_matches_the_actual_transport_and_leaves_the_default_available() -> void:
	var calls: Array[String] = []
	var original: Callable = func(_report: Dictionary, _options: Dictionary) -> Dictionary:
		calls.append("original")
		return { "ok": true }
	var other: Callable = func(_report: Dictionary, _options: Dictionary) -> Dictionary:
		calls.append("other")
		return { "ok": true }
	var workflow: GFSupportReportWorkflow = _authorize_transport(
		GFSupportReportWorkflow.new(),
		original
	)
	var options: Dictionary = {
		"report_id": "one",
		"transport": other,
		"queue_on_failure": false,
	}
	var denied: Dictionary = workflow.submit_report("check", options)
	assert_eq(
		GFVariantData.get_option_string(denied, "error"),
		"delivery_not_authorized"
	)
	assert_eq(calls, [])
	options["delivery_grant"] = GFReportDeliveryGrant.new(
		other,
		&"support_report",
		"one"
	)
	assert_true(
		GFVariantData.get_option_bool(
			workflow.submit_report("check", options),
			"ok"
		)
	)
	var report: Dictionary = { "report_id": "one" }
	assert_true(
		GFVariantData.get_option_bool(
			workflow.submit_built_report(report, options),
			"ok"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			workflow.submit_built_report(report),
			"ok"
		)
	)
	assert_eq(
		calls,
		[
			"other",
			"other",
			"original",
		]
	)
	workflow.dispose()


func test_direct_transport_dispose_preserves_receipt_without_workflow_commit() -> void:
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new()
	var _configured: GFSupportReportWorkflow = _authorize_transport(
		workflow,
		func(_report: Dictionary, _options: Dictionary) -> Dictionary:
			workflow.dispose()
			return { "ok": true, "receipt": "accepted" }
	)
	watch_signals(workflow)
	var result: Dictionary = workflow.submit_built_report({ "title": "Closed page" })
	assert_true(GFVariantData.get_option_bool(result, "workflow_stale"))
	assert_false(GFVariantData.get_option_bool(result, "workflow_commit_applied"))
	assert_true(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(result, "submit_result"),
			"ok"
		)
	)
	assert_eq(
		GFVariantData.get_option_int(
			workflow.get_debug_snapshot(),
			"reports_submitted_count"
		),
		0
	)
	assert_signal_not_emitted(workflow, "workflow_report_submitted")


func test_invalid_receipts_queue_reports_even_when_a_listener_edits_the_notification() -> void:
	var utility: GFSupportReportUtility = GFSupportReportUtility.new()
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new().setup(utility, outbox)
	var _connected: int = utility.report_submitted.connect(
		func(receipt: Dictionary) -> void:
			receipt["ok"] = not GFVariantData.get_option_bool(receipt, "ok")
	)
	var receipts: Array = [
		false,
		null,
		ERR_CONNECTION_ERROR,
		OK,
		{},
		{ "success": true },
		{ "ok": 1 },
		{ "ok": true },
	]
	var sender: Callable = func(_report: Dictionary, _options: Dictionary) -> Variant:
		return receipts.pop_front()
	var _configured: GFSupportReportWorkflow = _authorize_transport(workflow, sender)
	for index: int in receipts.size():
		var result: Dictionary = workflow.submit_built_report({ "report_id": str(index) })
		var accepted: bool = receipts.is_empty()
		assert_eq(
			GFVariantData.get_option_string_name(result, "status"),
			&"submitted" if accepted else &"queued"
		)
		var receipt: Dictionary = result["submit_result"]
		assert_eq(
			GFVariantData.get_option_bool(receipt, "ok"),
			accepted
		)
		if not accepted:
			assert_eq(
				GFVariantData.get_option_string(receipt, "error"),
				"invalid_transport_result"
			)
	assert_eq(
		outbox.get_queue_size(),
		7
	)
	var snapshot: Dictionary = utility.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(snapshot, "reports_submitted_count"),
		1
	)
	workflow.dispose()
	outbox.dispose()


func test_support_transport_requires_a_synchronous_receipt_on_direct_submit_and_replay() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new().setup(
		GFSupportReportUtility.new(),
		outbox
	)
	var transport: ManualWorkflowTransport = ManualWorkflowTransport.new()
	var _configured: GFSupportReportWorkflow = _authorize_transport(workflow, transport.send)
	var direct: Dictionary = workflow.submit_built_report({ "report_id": "sync" })
	assert_eq(
		GFVariantData.get_option_string_name(direct, "status"),
		&"queued"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(direct, "submit_result"),
			"error"
		),
		"invalid_transport_result"
	)
	transport.emit_success.call_deferred()
	var replay: Dictionary = await workflow.replay_queued()
	assert_eq(
		GFVariantData.get_option_int(replay, "failed"),
		1
	)
	assert_eq(
		outbox.get_pending_requests()[0].last_error,
		"invalid_transport_result"
	)
	assert_eq(
		transport.captured_reports.size(),
		2
	)
	await get_tree().process_frame
	assert_eq(
		outbox.get_queue_size(),
		1
	)
	workflow.dispose()
	outbox.dispose()


func test_workflow_queues_failed_direct_submit() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new().setup(
		GFSupportReportUtility.new(),
		outbox
	)
	var _workflow_with_transport: GFSupportReportWorkflow = _authorize_transport(
		workflow,
		func(_report: Dictionary, _options: Dictionary) -> Dictionary:
			return { "ok": false, "error": "offline", }
	)

	var result: Dictionary = workflow.submit_report(
		"Submit",
		{ "include_diagnostics": false, "include_scene": false, }
	)
	var submit_result: Dictionary = GFVariantData.get_option_dictionary(result, "submit_result")

	assert_eq(
		GFVariantData.get_option_string_name(result, "status"),
		&"queued",
		"直接提交失败时应按默认策略入队。"
	)
	assert_eq(
		GFVariantData.get_option_string(submit_result, "error"),
		"offline",
		"结果应保留直接提交失败原因。"
	)
	assert_eq(
		outbox.get_queue_size(),
		1,
		"失败报告应进入 outbox。"
	)
	outbox.dispose()


func test_queue_report_forces_persistence_when_auto_persist_is_disabled() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	outbox.auto_persist = false
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)

	var result: Dictionary = workflow.queue_report({ "report_id": "forced-persistence", "description": "offline", })

	assert_true(
		GFVariantData.get_option_bool(result, "ok"),
		"queue_report 应强制完成持久化检查点。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "persisted"),
		"成功结果必须明确已经落盘。"
	)
	assert_true(
		FileAccess.file_exists(outbox.storage_path),
		"即使关闭自动保存也应创建可靠事务。"
	)
	outbox.dispose()


func test_queue_failure_is_propagated_without_success_notification() -> void:
	var outbox: GFRequestOutboxUtility = GFRequestOutboxUtility.new()
	outbox.storage_path = "res://gf_support_report_forbidden.json"
	outbox.auto_load_on_init = false
	outbox.auto_persist = false
	outbox.init()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var queued_signal_count: Array[int] = [0]
	var _queued_connected: Error = (
		workflow.workflow_report_queued.connect(
			func(_report: Dictionary, _envelope: GFRequestEnvelope) -> void:
				queued_signal_count[0] += 1,
		) as Error
	)
	var report: Dictionary = { "report_id": "must-not-drop", "description": "offline", }

	var queue_result: Dictionary = workflow.queue_report(report)
	var submit_result: Dictionary = workflow.submit_built_report(report)
	var propagated_queue_result: Dictionary = GFVariantData.get_option_dictionary(submit_result, "queue_result")

	assert_false(
		GFVariantData.get_option_bool(queue_result, "ok"),
		"落盘失败时 queue_report 必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(queue_result, "reason"),
		&"persistence_failed",
		"queue_report 应传播 Outbox 的稳定原因。"
	)
	assert_eq(
		GFVariantData.get_option_int(queue_result, "persistence_error"),
		ERR_UNAUTHORIZED,
		"queue_report 应传播持久化错误码。"
	)
	assert_false(
		GFVariantData.get_option_bool(submit_result, "ok"),
		"缺少 transport 且落盘失败时提交必须失败。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(propagated_queue_result, "reason"),
		&"persistence_failed",
		"顶层提交结果不得丢弃失败的 queue_result。"
	)
	assert_eq(
		outbox.get_queue_size(),
		0,
		"可靠入队失败必须回滚内存请求。"
	)
	assert_eq(
		queued_signal_count[0],
		0,
		"持久化失败不得发出 queued 成功通知。"
	)
	outbox.dispose()


func test_workflow_queue_notification_runs_after_durable_receipt() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var _queued_connected: Error = (
		workflow.workflow_report_queued.connect(
			func(_report: Dictionary, _envelope: GFRequestEnvelope) -> void:
				outbox.clear_queue(),
		) as Error
	)

	var result: Dictionary = workflow.queue_report({ "report_id": "listener-cleared", "description": "offline", })

	assert_true(
		GFVariantData.get_option_bool(result, "ok"),
		"成功后通知中的后续消费不应反转已完成的耐久回执。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(result, "reason"),
		&"queued",
		"Workflow 成功后通知仍应保留原始 queued 回执。"
	)
	assert_true(
		GFVariantData.get_option_bool(result, "persisted"),
		"通知前的 Outbox 交接必须已经可靠持久化。"
	)
	assert_eq(
		outbox.get_queue_size(),
		0,
		"成功后监听器可作为后续操作清理队列。"
	)
	var loaded: GFRequestOutboxUtility = GFRequestOutboxUtility.new()
	loaded.storage_path = outbox.storage_path
	loaded.auto_load_on_init = false
	loaded.auto_persist = false
	assert_eq(
		loaded.load_queue(),
		OK,
		"监听器清理应留下可读取的检查点。"
	)
	assert_eq(
		loaded.get_queue_size(),
		0,
		"重启不得恢复已被同步监听器清理的报告。"
	)
	loaded.dispose()
	outbox.dispose()


func test_queue_report_clamps_retry_attempts_to_safe_range() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)

	var minimum_result: Dictionary = workflow.queue_report(
		{ "report_id": "minimum" },
		{ "max_attempts": 0 }
	)
	var maximum_result: Dictionary = workflow.queue_report(
		{ "report_id": "maximum" },
		{ "max_attempts": 1000 }
	)
	var pending_requests: Array[GFRequestEnvelope] = outbox.get_pending_requests()

	assert_true(
		GFVariantData.get_option_bool(minimum_result, "ok"),
		"最小边界请求应可靠入队。"
	)
	assert_true(
		GFVariantData.get_option_bool(maximum_result, "ok"),
		"最大边界请求应可靠入队。"
	)
	assert_eq(
		pending_requests[0].max_attempts,
		1,
		"非正尝试次数应钳制为 1。"
	)
	assert_eq(
		pending_requests[1].max_attempts,
		64,
		"尝试次数应钳制到 64 的硬上限。"
	)
	outbox.dispose()


func test_workflow_queue_listener_observes_count_and_dispose_keeps_it_reset() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var observed_queued_count: Array[int] = [-1]
	var on_workflow_report_queued: Callable = func(_report: Dictionary, _envelope: GFRequestEnvelope) -> void:
		observed_queued_count[0] = GFVariantData.get_option_int(
			workflow.get_debug_snapshot(),
			"reports_queued_count"
		)
		workflow.dispose()
	var _queued_connected: Error = workflow.workflow_report_queued.connect(on_workflow_report_queued) as Error

	var result: Dictionary = workflow.queue_report({ "report_id": "listener-disposed", "description": "offline", })

	assert_true(
		GFVariantData.get_option_bool(result, "ok"),
		"通知中的 dispose 不应反转既有耐久回执。"
	)
	assert_eq(
		observed_queued_count[0],
		1,
		"queued 监听器应看到已经提交的计数。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			workflow.get_debug_snapshot(),
			"reports_queued_count"
		),
		0,
		"监听器 dispose 后不得由通知尾部重新写回旧计数。"
	)
	assert_eq(
		outbox.get_queue_size(),
		1,
		"工作流 dispose 不得撤销外部 Outbox 的耐久所有权。"
	)
	workflow.workflow_report_queued.disconnect(on_workflow_report_queued)
	outbox.dispose()


func test_replay_completion_after_dispose_is_stale_and_does_not_revive_workflow() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var queue_result: Dictionary = workflow.queue_report({ "report_id": "dispose-during-replay", "description": "offline", })
	var transport: ManualWorkflowTransport = ManualWorkflowTransport.new()
	var sender: Callable = func(request: GFRequestEnvelope) -> Signal:
		return transport.send(
			GFVariantData.get_option_dictionary(request.body, "report"),
			{}
		)
	outbox.transport_callback = sender
	outbox.set_delivery_grant(
		&"support_report",
		GFReportDeliveryGrant.new(sender, &"support_report")
	)
	var completion_count: Array[int] = [0]
	var _completion_connected: Error = (
		workflow.workflow_replay_completed.connect(
			func(_result: Dictionary) -> void:
				completion_count[0] += 1,
		) as Error
	)
	var replay_state: WorkflowReplayState = WorkflowReplayState.new()
	@warning_ignore("missing_await")
	_await_workflow_replay(workflow, replay_state)
	await get_tree().process_frame

	assert_true(
		GFVariantData.get_option_bool(queue_result, "ok"),
		"测试报告应先可靠入队。"
	)
	assert_eq(
		transport.captured_reports.size(),
		1,
		"replay 应已进入可控的异步 transport。"
	)
	workflow.dispose()
	transport.emit_success()
	await get_tree().process_frame
	await get_tree().process_frame

	assert_true(replay_state.done, "底层 transport 结束后旧 replay 调用应有限完成。")
	assert_true(
		GFVariantData.get_option_bool(replay_state.report, "workflow_stale"),
		"dispose 前启动的 replay 结果必须显式标记为 stale。"
	)
	assert_false(
		GFVariantData.get_option_bool(replay_state.report, "ok"),
		"stale replay 不得伪装为当前 workflow 成功。"
	)
	assert_eq(
		GFVariantData.get_option_string(replay_state.report, "reason"),
		"workflow_lifecycle_changed",
		"stale replay 应返回稳定原因。"
	)
	assert_eq(
		completion_count[0],
		0,
		"dispose 后不得发出 workflow_replay_completed。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			workflow.get_debug_snapshot(),
			"replay_completed_count"
		),
		0,
		"dispose 后旧 continuation 不得复活 replay 计数。"
	)
	outbox.dispose()


func test_queue_report_persists_final_retry_and_idempotency_values_atomically() -> void:
	var storage_path: String = "user://gf_support_report_outbox_test_%d.json" % Time.get_ticks_usec()
	var outbox: GFRequestOutboxUtility = GFRequestOutboxUtility.new()
	outbox.storage_path = storage_path
	outbox.auto_load_on_init = false
	outbox.auto_persist = true
	outbox.init()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var queued_signal_envelope: Array[GFRequestEnvelope] = []
	var _queued_connected: Error = (
		workflow.workflow_report_queued.connect(
			func(report: Dictionary, envelope: GFRequestEnvelope) -> void:
				report["report_id"] = "mutated-by-listener"
				envelope.idempotency_key = "mutated-by-listener"
				envelope.max_attempts = 1
				queued_signal_envelope.append(envelope),
		) as Error
	)
	var queue_result: Dictionary = workflow.queue_report(
		{ "report_id": "report-atomic", "description": "atomic", },
		{ "max_attempts": 9, "idempotency_key": "support-operation-42", }
	)
	var result_envelope: GFRequestEnvelope = _variant_to_request_envelope(GFVariantData.get_option_value(queue_result, "envelope"))
	var pending_requests: Array[GFRequestEnvelope] = outbox.get_pending_requests()

	assert_true(
		GFVariantData.get_option_bool(queue_result, "ok"),
		"支持报告应通过原子入口入队。"
	)
	assert_not_null(result_envelope, "入队结果应返回隔离请求快照。")
	assert_eq(
		queued_signal_envelope.size(),
		1,
		"成功入队应发出一次 workflow 通知。"
	)
	assert_eq(
		pending_requests[0].idempotency_key,
		"support-operation-42",
		"监听器不得改写队列幂等键。"
	)
	assert_eq(
		pending_requests[0].max_attempts,
		9,
		"监听器不得改写队列尝试上限。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(
				pending_requests[0].body,
				"report"
			),
			"report_id"
		),
		"report-atomic",
		"监听器不得改写持久化报告。"
	)

	var loaded: GFRequestOutboxUtility = GFRequestOutboxUtility.new()
	loaded.storage_path = storage_path
	loaded.auto_load_on_init = false
	loaded.auto_persist = false
	assert_eq(
		loaded.load_queue(),
		OK,
		"支持报告首次原子事务应可恢复。"
	)
	var restored: GFRequestEnvelope = loaded.get_pending_requests()[0]
	assert_eq(
		restored.idempotency_key,
		"support-operation-42",
		"首次持久化应包含最终幂等键。"
	)
	assert_eq(
		restored.max_attempts,
		9,
		"首次持久化应包含最终尝试上限。"
	)

	loaded.dispose()
	outbox.dispose()
	_remove_outbox_files(storage_path)


func test_queue_report_rejects_report_ids_that_cannot_be_replayed() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var invalid_reports: Array[Dictionary] = [
		{ "description": "missing" },
		{ "report_id": "" },
		{ "report_id": 42 },
		{ "report_id": "report\u0001hidden" },
		{ "report_id": "x".repeat(4097) },
	]

	for report: Dictionary in invalid_reports:
		var result: Dictionary = workflow.queue_report(report)
		assert_false(
			GFVariantData.get_option_bool(result, "ok"),
			"不可重放的 report_id 必须在入队前拒绝。"
		)
		assert_eq(
			GFVariantData.get_option_string_name(result, "reason"),
			&"invalid_report",
			"report_id 协议失败应返回稳定原因。"
		)
	assert_eq(
		outbox.get_queue_size(),
		0,
		"入口协议失败不得留下永久不可重放请求。"
	)
	outbox.dispose()


func test_queue_report_and_outbox_reject_each_legacy_metadata_field() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new().setup(
		GFSupportReportUtility.new(),
		outbox
	)
	var report: Dictionary = { "report_id": "legacy-metadata" }
	for field: String in ["request_kind", "delivery_purpose"]:
		var metadata: Dictionary = { "project_tag": "preserve_me", "transport_options": {} }
		metadata[field] = "legacy_value"
		var direct: GFRequestEnvelope = GFRequestEnvelope.new(
			HTTPClient.METHOD_POST,
			workflow.request_url,
			{ "report": report },
			PackedStringArray(),
			metadata
		)
		direct.request_kind = &"support_report"
		direct.delivery_purpose = &"support_report"
		direct.delivery_id = "legacy-metadata"
		var rejected: Dictionary = outbox.enqueue(direct)
		assert_false(
			GFVariantData.get_option_bool(rejected, "ok"),
			field
		)
		assert_eq(
			GFVariantData.get_option_string_name(rejected, "reason"),
			&"invalid_envelope",
			field
		)
		assert_eq(
			outbox.get_queue_size(),
			0,
			field
		)

		var result: Dictionary = workflow.queue_report(
			report,
			{ "request_metadata": metadata }
		)
		assert_false(
			GFVariantData.get_option_bool(result, "ok"),
			field
		)
		assert_eq(
			GFVariantData.get_option_string_name(result, "reason"),
			&"invalid_request",
			field
		)
		assert_eq(
			outbox.get_queue_size(),
			0,
			field
		)
	outbox.dispose()


func test_queue_report_preserves_project_metadata_on_the_queued_envelope() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new().setup(
		GFSupportReportUtility.new(),
		outbox
	)
	var metadata: Dictionary = {
		"project_tag": "preserve_me",
		"project_context": { "screen": "menu" },
	}
	var result: Dictionary = workflow.queue_report(
		{ "report_id": "current-metadata" },
		{
			"request_metadata": metadata,
			"transport_options": { "channel": "qa" },
		}
	)
	assert_true(GFVariantData.get_option_bool(result, "ok"))
	assert_true(GFVariantData.get_option_bool(result, "persisted"))
	var queued: Array[GFRequestEnvelope] = outbox.get_pending_requests()
	assert_eq(
		queued.size(),
		1
	)
	if queued.size() == 1:
		assert_eq(
			queued[0].metadata,
			{
				"project_tag": "preserve_me",
				"project_context": { "screen": "menu" },
				"transport_options": { "channel": "qa" },
			}
		)
		assert_eq(
			queued[0].request_kind,
			&"support_report"
		)
		assert_eq(
			queued[0].delivery_purpose,
			&"support_report"
		)
		assert_eq(
			queued[0].delivery_id,
			"current-metadata"
		)
	outbox.dispose()


func test_handles_request_matches_the_queue_report_protocol() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var queue_result: Dictionary = workflow.queue_report({ "report_id": "protocol-match", "description": "offline", })
	var valid: GFRequestEnvelope = _variant_to_request_envelope(GFVariantData.get_option_value(queue_result, "envelope"))

	assert_not_null(valid, "成功入口应返回协议信封。")
	if valid == null:
		outbox.dispose()
		return
	assert_true(
		workflow.handles_request(valid),
		"queue_report 接受的信封必须可由同一工作流重放。"
	)

	var wrong_method: GFRequestEnvelope = valid.duplicate_request()
	wrong_method.method = HTTPClient.METHOD_GET
	var extra_body: GFRequestEnvelope = valid.duplicate_request()
	extra_body.body["extra"] = true
	var mismatched_id: GFRequestEnvelope = valid.duplicate_request()
	mismatched_id.delivery_id = "other"
	var wrong_purpose: GFRequestEnvelope = valid.duplicate_request()
	wrong_purpose.delivery_purpose = &"other"
	var wrong_kind: GFRequestEnvelope = valid.duplicate_request()
	wrong_kind.request_kind = &"other"
	var invalid_retry_state: GFRequestEnvelope = valid.duplicate_request()
	invalid_retry_state.attempt_count = -1
	for invalid: GFRequestEnvelope in [
		wrong_method,
		extra_body,
		mismatched_id,
		wrong_purpose,
		wrong_kind,
		invalid_retry_state,
	]:
		assert_false(
			workflow.handles_request(invalid),
			"篡改后的请求必须在共享边界 fail closed。"
		)
	outbox.dispose()


func test_auto_wire_does_not_replace_an_existing_outbox_transport() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var existing_transport: Callable = func(_envelope: GFRequestEnvelope) -> Dictionary:
		return { "ok": true }
	outbox.transport_callback = existing_transport
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var _configured_workflow: GFSupportReportWorkflow = _authorize_transport(
		workflow,
		func(_report: Dictionary, _options: Dictionary) -> Dictionary:
			return { "ok": true }
	)

	assert_eq(
		outbox.transport_callback,
		existing_transport,
		"工作流不得覆盖共享 Outbox 已安装的 transport。"
	)
	outbox.dispose()


func test_auto_wire_releases_only_its_owned_outbox_binding() -> void:
	var first_outbox: GFRequestOutboxUtility = _make_outbox()
	var second_outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			first_outbox
		)
	)
	var transport: Callable = func(_report: Dictionary, _options: Dictionary) -> Dictionary:
		return { "ok": true }
	var _configured_workflow: GFSupportReportWorkflow = _authorize_transport(workflow, transport)
	assert_true(
		first_outbox.transport_callback.is_valid(),
		"有效 transport 应自动绑定首个专用 Outbox。"
	)

	var _configured_second_outbox: GFSupportReportWorkflow = workflow.setup(null, second_outbox)

	assert_false(
		first_outbox.transport_callback.is_valid(),
		"切换 Outbox 时必须解除工作流拥有的旧绑定。"
	)
	assert_true(
		second_outbox.transport_callback.is_valid(),
		"切换后应绑定新的专用 Outbox。"
	)

	var _configured_empty_transport: GFSupportReportWorkflow = _authorize_transport(
		workflow,
		Callable()
	)
	assert_false(
		second_outbox.transport_callback.is_valid(),
		"清空 transport 时必须解除工作流拥有的绑定。"
	)

	var _configured_restored_transport: GFSupportReportWorkflow = _authorize_transport(workflow, transport)
	assert_true(
		second_outbox.transport_callback.is_valid(),
		"恢复 transport 后应允许重新自动绑定。"
	)
	workflow.auto_wire_outbox_transport = false
	assert_false(
		second_outbox.transport_callback.is_valid(),
		"关闭自动绑定时必须解除工作流拥有的绑定。"
	)

	workflow.auto_wire_outbox_transport = true
	assert_true(
		second_outbox.transport_callback.is_valid(),
		"重新启用后应恢复自动绑定。"
	)
	workflow.dispose()
	assert_false(
		second_outbox.transport_callback.is_valid(),
		"dispose 必须解除工作流拥有的最终绑定。"
	)
	first_outbox.dispose()
	second_outbox.dispose()


func test_dispose_preserves_transport_replaced_after_auto_wire() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var _configured_workflow: GFSupportReportWorkflow = _authorize_transport(
		workflow,
		func(_report: Dictionary, _options: Dictionary) -> Dictionary:
			return { "ok": true }
	)
	assert_true(
		outbox.transport_callback.is_valid(),
		"有效 transport 应先自动绑定专用 Outbox。"
	)

	var project_transport: Callable = func(_envelope: GFRequestEnvelope) -> Dictionary:
		return { "ok": true }
	outbox.transport_callback = project_transport
	workflow.dispose()

	assert_eq(
		outbox.transport_callback,
		project_transport,
		"项目替换自动绑定后，dispose 不得清除项目拥有的 transport。"
	)
	outbox.dispose()


func test_auto_wired_transport_rejects_unrelated_requests_without_project_dispatch() -> void:
	var outbox: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = (
		GFSupportReportWorkflow.new().setup(
			GFSupportReportUtility.new(),
			outbox
		)
	)
	var project_transport_calls: Array[int] = [0]
	var _configured_workflow: GFSupportReportWorkflow = _authorize_transport(
		workflow,
		func(_report: Dictionary, _options: Dictionary) -> Dictionary:
			project_transport_calls[0] += 1
			return { "ok": true }
	)
	var unrelated: GFRequestEnvelope = GFRequestEnvelope.new(
		HTTPClient.METHOD_POST,
		"gf://other/request",
		{ "value": 1 }
	)
	unrelated.max_attempts = 2
	assert_true(
		GFVariantData.get_option_bool(
			outbox.enqueue(unrelated),
			"ok"
		),
		"测试无关请求应进入共享 Outbox。"
	)

	var replay_result: Dictionary = await outbox.replay(1)

	assert_eq(
		project_transport_calls[0],
		0,
		"非 Support 请求不得进入项目 Support transport。"
	)
	assert_eq(
		GFVariantData.get_option_int(replay_result, "failed"),
		1,
		"协议拒绝应记录一次可重试失败。"
	)
	assert_eq(
		outbox.get_queue_size(),
		1,
		"无关请求必须保留给其真正 owner，不能被误删。"
	)
	outbox.dispose()


# --- 私有/辅助方法 ---

func _make_outbox() -> GFRequestOutboxUtility:
	var outbox: GFRequestOutboxUtility = GFRequestOutboxUtility.new()
	var storage_path: String = "user://gf_support_report_outbox_test_%d.json" % Time.get_ticks_usec()
	_storage_paths.append(storage_path)
	outbox.storage_path = storage_path
	outbox.auto_load_on_init = false
	outbox.auto_persist = true
	outbox.retry_delays_msec = [0]
	outbox.init()
	return outbox


func _variant_to_request_envelope(value: Variant) -> GFRequestEnvelope:
	if value is GFRequestEnvelope:
		var envelope: GFRequestEnvelope = value
		return envelope
	return null


func _await_workflow_replay(workflow: GFSupportReportWorkflow, state: WorkflowReplayState) -> void:
	state.report = await workflow.replay_queued()
	state.done = true


func _remove_outbox_files(storage_path: String) -> void:
	for path: String in [
		storage_path,
		storage_path + ".tmp",
		storage_path + ".bak",
	]:
		if FileAccess.file_exists(path):
			var remove_error: Error = DirAccess.remove_absolute(path)
			assert_eq(
				remove_error,
				OK,
				"测试应能删除支持报告 outbox 临时文件。"
			)


class ManualWorkflowTransport:
	extends RefCounted

	signal finished(result: Dictionary)
	var captured_reports: Array[Dictionary] = []

	func send(report: Dictionary, _options: Dictionary) -> Signal:
		captured_reports.append(report.duplicate(true))
		return finished


	func emit_success() -> void:
		finished.emit({ "ok": true })


class WorkflowReplayState:
	extends RefCounted

	var done: bool = false
	var report: Dictionary = {}


func _authorize_transport(workflow: GFSupportReportWorkflow, receiver: Callable) -> GFSupportReportWorkflow:
	return workflow.set_transport(
		receiver,
		GFReportDeliveryGrant.new(receiver, &"support_report")
	)


func test_restored_support_report_requires_current_recipient_and_live_purpose_grant() -> void:
	var original: GFRequestOutboxUtility = _make_outbox()
	var workflow: GFSupportReportWorkflow = GFSupportReportWorkflow.new().setup(
		GFSupportReportUtility.new(),
		original
	)
	var receipt: Dictionary = workflow.submit_report(
		"Offline",
		{ "report_id": "sample" }
	)
	assert_eq(
		GFVariantData.get_option_string_name(receipt, "status"),
		&"queued"
	)
	var restored: GFRequestOutboxUtility = GFRequestOutboxUtility.new()
	restored.storage_path = original.storage_path
	assert_eq(
		restored.load_queue(),
		OK
	)
	var calls: Array[String] = []
	var receiver: Callable = func(_envelope: GFRequestEnvelope) -> Dictionary:
		calls.append("sent")
		return { "ok": true }
	restored.transport_callback = receiver
	var denied: Dictionary = await restored.replay()
	assert_eq(
		GFVariantData.get_option_int(denied, "skipped"),
		1
	)
	var wrong: GFReportDeliveryGrant = GFReportDeliveryGrant.new(receiver, &"session_trace")
	restored.set_delivery_grant(&"support_report", wrong)
	var wrong_purpose: Dictionary = await restored.replay()
	assert_eq(
		GFVariantData.get_option_int(wrong_purpose, "skipped"),
		1
	)
	var grant: GFReportDeliveryGrant = GFReportDeliveryGrant.new(
		receiver,
		&"support_report",
		"sample"
	)
	restored.set_delivery_grant(&"support_report", grant)
	var _connected: Error = restored.request_started.connect(
		func(_envelope: GFRequestEnvelope) -> void:
			grant.revoke(),
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	var revoked: Dictionary = await restored.replay()
	assert_eq(
		GFVariantData.get_option_int(revoked, "processed"),
		0
	)
	assert_true(calls.is_empty())
	assert_eq(
		restored.get_queue_size(),
		1
	)
	restored.set_delivery_grant(
		&"support_report",
		GFReportDeliveryGrant.new(
			receiver,
			&"support_report",
			"sample"
		)
	)
	var delivered: Dictionary = await restored.replay()
	assert_eq(
		GFVariantData.get_option_int(delivered, "succeeded"),
		1
	)
	assert_eq(
		calls,
		["sent"]
	)
	restored.dispose()
	workflow.dispose()
	original.dispose()
