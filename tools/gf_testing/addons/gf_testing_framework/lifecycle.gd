## GF-specific assertions. Lifecycle ownership stays with the test for explicit release checks.
extends RefCounted


static func expect_disposed(test: Node, architecture: GFArchitecture) -> void:
	test.defer_cleanup(func() -> void:
		test.assert_true(architecture.is_disposed(), "Architecture still active before fallback")
		if not architecture.is_disposed():
			architecture.dispose()
	)


static func expect_cancelled(test: Node, subscription: GFLifetimeSubscription) -> void:
	test.defer_cleanup(func() -> void:
		test.assert_false(subscription.is_active(), "Subscription still active before fallback")
		if subscription.is_active():
			subscription.cancel()
	)


static func expect_system_released(test: Node, system: GFSystem) -> void:
	test.expect_released(system, "GFSystem")


static func expect_task_finished(test: Node, is_finished: Callable, cancel: Callable) -> void:
	test.defer_cleanup(func() -> void:
		var finished: bool = is_finished.is_valid() and is_finished.call() == true
		test.assert_true(finished, "Task incomplete before fallback")
		if not finished and cancel.is_valid():
			await cancel.call()
	)
