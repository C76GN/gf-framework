extends "res://addons/gf_testing/case.gd"

signal changed(value: int)


func test_collection() -> void:
	assert_has([10, 20], 20)
	assert_almost_eq(0.1 + 0.2, 0.3, 0.00001)


func test_signal() -> void:
	var node: Node = track(Node.new())
	add_child(node)
	var calls: Array = watch(changed)
	changed.emit(42)
	await wait_frames()
	assert_eq(calls, [[42]])


func test_diagnostic() -> void:
	expect_warning("sample")
	push_warning("sample")
	expect_error("sample error")
	push_error("sample error")
