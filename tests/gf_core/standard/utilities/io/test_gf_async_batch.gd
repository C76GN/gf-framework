extends GutTest


# --- 测试方法 ---

func test_async_batch_any_policy_cancels_remaining_items() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	batch.completion_policy = GFAsyncBatch.CompletionPolicy.ANY
	batch.cancel_remaining_on_finish = true
	var cancelled_keys: Array = []
	var report_state: Dictionary = { "report": {}, }
	var connect_error: Error = (
		batch.settled.connect(
			func(report: Dictionary) -> void:
				report_state["report"] = report.duplicate(true),
		) as Error
	)
	assert_eq(
		connect_error,
		OK,
		"测试应能监听 settled 信号。"
	)

	assert_true(
		batch.add_item(&"fast"),
		"应能添加 fast 条目。"
	)
	assert_true(
		batch.add_item(&"slow"),
		"应能添加 slow 条目。"
	)
	assert_true(batch.seal())
	assert_true(
		batch.set_item_cancel_callback(
			&"slow",
			func(key: Variant, _reason: StringName) -> void:
				cancelled_keys.append(key),
		),
		"应能设置条目取消回调。"
	)

	assert_true(
		batch.mark_completed(&"fast", "ok"),
		"ANY 策略下首个成功条目应完成批处理。"
	)

	assert_true(
		batch.is_completed(),
		"ANY 策略首个成功后应完成。"
	)
	assert_true(
		batch.is_successful(),
		"ANY 策略有成功条目时批处理应成功。"
	)
	assert_eq(
		cancelled_keys,
		[&"slow"],
		"终态后应取消剩余条目。"
	)
	var settled_report: Dictionary = GFVariantData.get_option_dictionary(report_state, "report")
	assert_eq(
		GFVariantData.get_option_int(settled_report, "cancelled_count"),
		1,
		"报告应统计被取消条目。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(settled_report, "first_success_key"),
		&"fast",
		"报告应记录首个成功 key。"
	)


func test_cached_inputs_are_all_registered_before_the_batch_settles() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	var cached: GFAsyncCompletion = GFAsyncCompletion.new()
	var failed: GFAsyncCompletion = GFAsyncCompletion.new()
	assert_true(cached.succeed("cache"))
	assert_true(failed.fail("missing"))
	assert_true(batch.watch_completion(cached, &"first"))
	assert_false(batch.is_completed())
	assert_true(batch.watch_completion(failed, &"second"))
	assert_true(batch.seal())
	assert_eq(
		batch.get_count(),
		2
	)
	assert_false(batch.is_successful())


func test_complete_input_set_handles_cached_and_pending_sources_for_each_policy() -> void:
	for policy: GFAsyncBatch.CompletionPolicy in [
		GFAsyncBatch.CompletionPolicy.ALL,
		GFAsyncBatch.CompletionPolicy.ANY,
		GFAsyncBatch.CompletionPolicy.EACH,
	]:
		var cached: GFAsyncCompletion = GFAsyncCompletion.new()
		var failed: GFHttpResponse = GFHttpResponse.new()
		var unfinished: GFAsyncCompletion = GFAsyncCompletion.new()
		assert_true(cached.succeed("cached"))
		failed.cancel("offline")
		var inputs: Dictionary = {
			"cached": cached,
			"failed": failed,
			"pending": unfinished,
		}
		var batch: GFAsyncBatch = GFAsyncBatch.from_inputs(inputs, policy)
		inputs.clear()
		assert_eq(
			batch.get_count(),
			3
		)
		assert_false(batch.add_item("late"))
		assert_false(batch.seal())
		assert_eq(
			batch.is_completed(),
			policy != GFAsyncBatch.CompletionPolicy.EACH
		)
		assert_true(unfinished.succeed("async"))
		var report: Dictionary = await batch.wait()
		assert_eq(
			GFVariantData.get_option_int(report, "count"),
			3
		)
		assert_eq(
			GFVariantData.get_option_bool(report, "success"),
			policy == GFAsyncBatch.CompletionPolicy.ANY
		)
		assert_eq(
			GFVariantData.get_option_int(report, "completed_count"),
			3 if policy == GFAsyncBatch.CompletionPolicy.EACH else 2
		)


func test_empty_and_invalid_complete_input_sets() -> void:
	for policy: GFAsyncBatch.CompletionPolicy in [
		GFAsyncBatch.CompletionPolicy.ALL,
		GFAsyncBatch.CompletionPolicy.ANY,
		GFAsyncBatch.CompletionPolicy.EACH,
	]:
		var empty: GFAsyncBatch = GFAsyncBatch.from_inputs({}, policy)
		var report: Dictionary = await empty.wait()
		assert_true(GFVariantData.get_option_bool(report, "completed"))
		assert_eq(
			GFVariantData.get_option_bool(report, "success"),
			policy != GFAsyncBatch.CompletionPolicy.ANY
		)
	var unfinished: GFAsyncCompletion = GFAsyncCompletion.new()
	assert_null(GFAsyncBatch.from_inputs({ "valid": unfinished, "bad": 7 }))
	assert_null(GFAsyncBatch.from_inputs({ null: unfinished }))
	assert_true(unfinished.completed.get_connections().is_empty())


func test_wait_keeps_generation_and_results_when_settled_listener_reuses_batch() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	assert_true(batch.add_item("old"))
	assert_true(batch.seal())
	var received: Array[Dictionary] = []
	var collect: Callable = func() -> void:
		var report: Dictionary = await batch.wait()
		received.append(report)
	collect.call()
	var reuse: Callable = func(report: Dictionary) -> void:
		var public_results: Dictionary = report["results"]
		public_results.clear()
		batch.clear()
		assert_true(batch.add_item("new"))
		assert_true(batch.seal())
		assert_true(batch.mark_completed("new", 2))
	var _connected: int = batch.settled.connect(
		reuse,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	)
	assert_true(batch.mark_completed("old", 1))
	assert_eq(
		received.size(),
		1
	)
	assert_eq(
		GFVariantData.get_option_dictionary(
			received[0],
			"results"
		),
		{ "old": 1 }
	)
	var current: Dictionary = await batch.wait()
	assert_eq(
		GFVariantData.get_option_dictionary(current, "results"),
		{ "new": 2 }
	)


func test_waiters_and_observers_receive_independent_reports_with_shared_children() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	assert_true(batch.add_item("task"))
	assert_true(batch.seal())
	var received: Array[Dictionary] = []
	var collect: Callable = func() -> void:
		var report: Dictionary = await batch.wait()
		received.append(report)
	collect.call()
	var observe: Callable = func(report: Dictionary) -> void:
		var result: Array = report.results["task"]
		assert_true(
			is_same(
				result[0],
				result[1]
			)
		)
		var child: Array = result[0]
		child.append("observer")
	var _connected: int = batch.settled.connect(
		observe,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	)
	var shared: Array = [1]
	assert_true(
		batch.mark_completed(
			"task",
			[shared, shared]
		)
	)
	var waited_result: Array = received[0].results["task"]
	assert_true(
		is_same(
			waited_result[0],
			waited_result[1]
		)
	)
	var waited_child: Array = waited_result[0]
	assert_eq(
		waited_child,
		[1]
	)
	assert_eq(
		shared,
		[1]
	)


func test_batch_freezes_policy_and_owns_mutable_input_keys() -> void:
	var key: Array = ["task"]
	var source: GFAsyncCompletion = GFAsyncCompletion.new()
	var cached: GFAsyncCompletion = GFAsyncCompletion.new()
	assert_true(cached.succeed())
	var batch: GFAsyncBatch = GFAsyncBatch.from_inputs(
		{ key: source, "cached": cached },
		GFAsyncBatch.CompletionPolicy.EACH
	)
	batch.completion_policy = GFAsyncBatch.CompletionPolicy.ANY
	batch.cancel_remaining_on_finish = true
	assert_eq(batch.completion_policy, GFAsyncBatch.CompletionPolicy.EACH)
	assert_false(batch.cancel_remaining_on_finish)
	key.append("caller")
	var public_keys: Array = batch.get_debug_snapshot()["keys"]
	var observed_key: Array = public_keys[0]
	observed_key.append("debug")
	var observer: Callable = func(item_key: Variant, _value: Variant) -> void:
		var reported: Array = item_key
		reported.append("signal")
	var _connected: int = batch.item_completed.connect(observer)
	assert_true(source.succeed("done"))
	assert_true(batch.is_completed())
	var results: Dictionary = batch.get_results()
	var result_key: Array = results.keys()[0]
	result_key.append("report")
	assert_true(batch.get_results().has(["task"]))
	batch.clear()
	batch.completion_policy = GFAsyncBatch.CompletionPolicy.ANY
	assert_eq(batch.completion_policy, GFAsyncBatch.CompletionPolicy.ANY)


func test_clear_releases_only_previous_waiters_while_producers_can_finish() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	var source: GFAsyncCompletion = GFAsyncCompletion.new()
	assert_true(batch.watch_completion(source, "old"))
	var received: Array[Dictionary] = []
	var collect: Callable = func() -> void:
		var report: Dictionary = await batch.wait()
		received.append(report)
	collect.call()
	batch.clear()
	assert_eq(
		received.size(),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(
			received[0],
			"cancelled"
		)
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			received[0],
			"cancel_reason"
		),
		&"cleared"
	)
	assert_eq(
		GFVariantData.get_option_int(
			received[0],
			"pending_count"
		),
		1
	)
	assert_true(source.succeed())
	assert_true(batch.seal())
	var empty: Dictionary = await batch.wait()
	assert_true(GFVariantData.get_option_bool(empty, "success"))
	assert_eq(
		GFVariantData.get_option_int(empty, "count"),
		0
	)


func test_async_batch_all_stops_on_failed_item() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	assert_true(
		batch.add_item("a"),
		"应能添加 a。"
	)
	assert_true(
		batch.add_item("b"),
		"应能添加 b。"
	)
	assert_true(batch.seal())

	assert_true(
		batch.mark_failed("a", "network"),
		"失败条目应可标记。"
	)
	var report: Dictionary = batch.get_report()
	var items: Dictionary = GFVariantData.get_option_dictionary(report, "items")
	var item_a: Dictionary = GFVariantData.get_option_dictionary(items, "a")

	assert_true(
		batch.is_completed(),
		"全部成功策略下失败应结束批处理。"
	)
	assert_false(
		batch.is_successful(),
		"存在失败条目时批处理不应成功。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "failed_count"),
		1,
		"报告应统计失败条目。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "pending_count"),
		1,
		"未取消剩余条目时仍应保留 pending 统计。"
	)
	assert_eq(
		GFVariantData.get_option_string(item_a, "error"),
		"network",
		"条目报告应保留失败说明。"
	)


func test_async_batch_timeout_uses_cancel_token_path() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	assert_true(
		batch.add_item("slow"),
		"应能添加慢条目。"
	)
	assert_true(batch.seal())
	assert_true(
		batch.set_timeout(
			0.01,
			get_tree()
		),
		"应能设置批处理超时。"
	)

	var wait_result: Dictionary = await (
		GFAsyncWaitUtility.await_signal_payload(
			batch.settled,
			{ "timeout_seconds": 1.0, }
		)
	)
	var args: Array = GFVariantData.get_option_array(wait_result, "args")
	var report: Dictionary = GFVariantData.as_dictionary(args[0]) if args.size() > 0 else {}

	assert_true(
		batch.is_completed(),
		"超时后批处理应进入终态。"
	)
	assert_true(
		GFVariantData.get_option_bool(report, "cancelled"),
		"超时报表应标记 cancelled。"
	)
	assert_true(
		GFVariantData.get_option_bool(report, "timed_out"),
		"超时报表应标记 timed_out。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "cancelled_count"),
		1,
		"等待中的条目应被取消。"
	)


func test_async_batch_timeout_keeps_existing_cancel_token() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	var source: GFCancellationSource = GFCancellationSource.new()
	assert_true(
		batch.add_item("slow"),
		"应能添加慢条目。"
	)
	assert_true(batch.seal())
	assert_true(
		batch.bind_cancel_token(source.get_token()),
		"应能绑定外部取消 token。"
	)
	assert_true(
		batch.set_timeout(
			1.0,
			get_tree()
		),
		"设置超时不应移除外部取消 token。"
	)

	assert_true(
		source.cancel(&"user_cancelled"),
		"外部取消应成功。"
	)
	var report: Dictionary = batch.get_report()

	assert_true(
		batch.is_completed(),
		"外部 token 取消后批处理应完成。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(report, "cancel_reason"),
		&"user_cancelled",
		"批处理应保留外部取消原因。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "cancelled_count"),
		1,
		"外部取消应取消等待条目。"
	)


func test_async_batch_watch_completion_any_policy_cancels_remaining_completion() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	batch.completion_policy = GFAsyncBatch.CompletionPolicy.ANY
	batch.cancel_remaining_on_finish = true
	var fast: GFAsyncCompletion = GFAsyncCompletion.new()
	var slow: GFAsyncCompletion = GFAsyncCompletion.new()

	assert_true(
		batch.watch_completion(fast, &"fast"),
		"应能监听 fast completion。"
	)
	assert_true(
		batch.watch_completion(slow, &"slow"),
		"应能监听 slow completion。"
	)
	assert_true(batch.seal())

	var _fast_completed: bool = fast.succeed("ok")
	var report: Dictionary = batch.get_report()
	var results: Dictionary = GFVariantData.get_option_dictionary(report, "results")

	assert_true(
		batch.is_completed(),
		"ANY 策略应在首个成功 completion 后完成。"
	)
	assert_true(
		batch.is_successful(),
		"ANY 策略存在成功 completion 时应成功。"
	)
	assert_true(
		slow.is_cancelled(),
		"终态后应取消剩余 completion。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(report, "first_success_key"),
		&"fast",
		"报告应记录首个成功 completion key。"
	)
	assert_eq(
		GFVariantData.get_option_string(results, &"fast"),
		"ok",
		"结果字典应保留 completion 成功值。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "cancelled_count"),
		1,
		"报告应统计被取消 completion。"
	)


func test_async_batch_watch_completion_each_policy_preserves_terminal_metadata() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	batch.completion_policy = GFAsyncBatch.CompletionPolicy.EACH
	var successful: GFAsyncCompletion = GFAsyncCompletion.new()
	var failed: GFAsyncCompletion = GFAsyncCompletion.new()

	assert_true(
		batch.watch_completion(
			successful,
			&"successful",
			{ "slot": "a" }
		),
		"应能监听成功 completion。"
	)
	assert_true(
		batch.watch_completion(failed, &"failed"),
		"应能监听失败 completion。"
	)
	assert_true(batch.seal())

	var _successful_completed: bool = successful.succeed(
		"done",
		{ "source": "completion" }
	)
	var _failed_completed: bool = failed.fail(
		"network",
		{ "code": 500 }
	)
	var report: Dictionary = batch.get_report()
	var items: Dictionary = GFVariantData.get_option_dictionary(report, "items")
	var successful_item: Dictionary = GFVariantData.get_option_dictionary(items, &"successful")
	var failed_item: Dictionary = GFVariantData.get_option_dictionary(items, &"failed")
	var successful_metadata: Dictionary = GFVariantData.get_option_dictionary(successful_item, "metadata")
	var failed_metadata: Dictionary = GFVariantData.get_option_dictionary(failed_item, "metadata")

	assert_true(
		batch.is_completed(),
		"EACH 策略应等待所有 completion 进入终态。"
	)
	assert_false(
		batch.is_successful(),
		"EACH 策略存在失败 completion 时不应成功。"
	)
	assert_eq(
		GFVariantData.get_option_string(successful_item, "result"),
		"done",
		"成功条目应保留 completion 结果。"
	)
	assert_eq(
		GFVariantData.get_option_string(failed_item, "error"),
		"network",
		"失败条目应保留 completion 错误。"
	)
	assert_eq(
		GFVariantData.get_option_string(successful_metadata, "slot"),
		"a",
		"条目 metadata 应保留调用方上下文。"
	)
	assert_eq(
		GFVariantData.get_option_string(successful_metadata, "source"),
		"completion",
		"条目 metadata 应合并终态 metadata。"
	)
	assert_eq(
		GFVariantData.get_option_int(failed_metadata, "code"),
		500,
		"失败条目应合并 completion metadata。"
	)


func test_async_batch_watched_response_failure_marks_item_failed() -> void:
	var response: GFHttpResponse = GFHttpResponse.new()
	response.url = "https://example.invalid/config"
	var batch: GFAsyncBatch = GFAsyncBatch.new()

	assert_true(
		batch.watch_response(response, &"request"),
		"批处理应能监听响应。"
	)
	assert_true(batch.seal())
	response.complete_failure(
		"HTTP 500",
		{ "status_code": 500, }
	)

	var report: Dictionary = batch.get_report()
	var items: Dictionary = GFVariantData.get_option_dictionary(report, "items")
	var request_item: Dictionary = GFVariantData.get_option_dictionary(items, &"request")

	assert_true(
		batch.is_completed(),
		"默认 ALL + fail_fast 下响应失败应结束批处理。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "failed_count"),
		1,
		"响应失败应统计为 failed。"
	)
	assert_eq(
		GFVariantData.get_option_string(request_item, "error"),
		"HTTP 500",
		"条目应保留响应错误。"
	)


func test_any_waits_for_success_and_freezes_the_published_report() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	batch.completion_policy = GFAsyncBatch.CompletionPolicy.ANY
	var reports: Array[Dictionary] = []
	var on_settled: Callable = func(report: Dictionary) -> void:
		reports.append(report)
	var _connected: Error = batch.settled.connect(on_settled) as Error
	assert_true(batch.add_item("failed"))
	assert_true(batch.add_item("winner"))
	assert_true(batch.add_item("late"))
	assert_true(batch.seal())
	assert_true(batch.mark_failed("failed", "unavailable"))
	assert_false(batch.is_completed())
	assert_true(batch.mark_completed("winner"))
	assert_false(batch.mark_completed("late"))
	assert_eq(
		reports.size(),
		1
	)
	assert_true(batch.is_successful())
	assert_eq(
		batch.get_report(),
		reports[0]
	)


func test_reentrant_clear_publishes_each_generation_to_its_waiters() -> void:
	for from_cancel: bool in [false, true]:
		var batch: GFAsyncBatch = GFAsyncBatch.new()
		assert_true(batch.add_item("old"))
		assert_true(batch.seal())
		var seen: Array = []
		var old_done: Callable = func(report: Dictionary) -> void:
			seen.append(GFVariantData.get_option_dictionary(report, "results").keys())
		var new_done: Callable = func(report: Dictionary) -> void:
			seen.append(GFVariantData.get_option_dictionary(report, "results").keys())
		var reuse: Callable = func() -> void:
			batch.clear()
			assert_true(batch.add_item("new"))
			assert_true(batch.seal())
			var _connected: Error = batch.settled.connect(
				new_done,
				CONNECT_ONE_SHOT as Object.ConnectFlags
			) as Error
			assert_true(
				batch.mark_completed(
					"new",
					[2]
				)
			)
		if from_cancel:
			var _connected: Error = batch.cancelled.connect(
				reuse.unbind(2),
				CONNECT_ONE_SHOT as Object.ConnectFlags
			) as Error
		else:
			var _connected: Error = batch.settled.connect(
				reuse.unbind(1),
				CONNECT_ONE_SHOT as Object.ConnectFlags
			) as Error
		var _old: Error = batch.settled.connect(
			old_done,
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error
		if from_cancel:
			assert_true(batch.cancel())
		else:
			assert_true(
				batch.mark_completed(
					"old",
					[1]
				)
			)
		assert_eq(
			seen,
			[
				["old"],
				["new"],
			]
		)
		assert_eq(
			batch.get_results(),
			{
				"new": [2],
			}
		)


func test_synchronous_producer_acknowledges_one_cancel_request() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	var execution: GFAsyncCompletion = GFAsyncCompletion.new()
	var calls: Array[StringName] = []
	assert_true(batch.watch_completion(execution, "work"))
	assert_true(batch.seal())
	var request: Callable = func(_key: Variant, reason: StringName) -> void:
		calls.append(reason)
		execution.request_cancel(reason)
	assert_true(batch.set_item_cancel_callback("work", request))
	assert_true(batch.cancel(&"stop"))
	assert_eq(
		calls,
		[&"stop"]
	)
	assert_true(execution.is_cancelled())


func test_mutating_a_report_cannot_mutate_the_published_results() -> void:
	var batch: GFAsyncBatch = GFAsyncBatch.new()
	assert_true(batch.add_item("a"))
	assert_true(batch.seal())
	var change_report: Callable = func(report: Dictionary) -> void:
		var results: Dictionary = report["results"]
		var values: Array = results["a"]
		values.append(2)
	var _connected: Error = batch.settled.connect(change_report) as Error
	assert_true(
		batch.mark_completed(
			"a",
			[1]
		)
	)
	assert_eq(
		batch.get_results(),
		{
			"a": [1],
		}
	)
