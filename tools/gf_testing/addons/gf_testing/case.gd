## A fresh Node is constructed for each test. Use the explicit script path.
extends Node

var _checks: int = 0
var _failures: Array[String] = []
var _expected: Array[String] = []
var _skip: String = ""
var _scope: RefCounted


func before_each() -> void:
	pass


func after_each() -> void:
	pass


func _check(ok: bool, detail: String, message: String) -> void:
	_checks += 1
	if ok:
		return
	var frames: Array[Dictionary] = get_stack()
	var where: String = ""
	for frame: Dictionary in frames:
		if frame.source != "res://addons/gf_testing/case.gd":
			where = "%s:%d " % [frame.source, frame.line]
			break
	_failures.append(where + message + " " + detail)


func assert_true(value: bool, message: String = "") -> void:
	_check(value, "expected true", message)


func assert_false(value: bool, message: String = "") -> void:
	_check(not value, "expected false", message)


func assert_eq(actual: Variant, expected: Variant, message: String = "") -> void:
	_check(is_same(actual, expected) or actual == expected, "%s != %s" % [actual, expected], message)


func assert_same(actual: Variant, expected: Variant, message: String = "") -> void:
	_check(is_same(actual, expected), "expected identity", message)


func assert_not_null(value: Variant, message: String = "") -> void:
	_check(value != null, "unexpected null", message)


func assert_almost_eq(actual: float, expected: float, tolerance: float, message: String = "") -> void:
	_check(absf(actual - expected) <= tolerance, "%s outside %s +/- %s" % [actual, expected, tolerance], message)


func assert_has(values: Variant, needle: Variant, message: String = "") -> void:
	_check(needle in values, "missing %s" % [needle], message)


func assert_string_contains(value: String, fragment: String, message: String = "") -> void:
	_check(value.contains(fragment), "missing " + fragment, message)


func expect_warning(text: String) -> void:
	_expected.append("WARNING: " + text)


func expect_error(text: String) -> void:
	_expected.append("ERROR: " + text)


func skip(reason: String) -> void:
	if reason.strip_edges().is_empty():
		_failures.append("missing skip reason")
		return
	_skip = reason


func wait_frames(count: int = 1) -> void:
	for _index: int in count:
		await get_tree().process_frame


func defer_cleanup(action: Callable) -> void:
	if not _scope.defer_cleanup(action):
		_failures.append("cleanup registration failed")


func track(node: Node) -> Node:
	if _scope.defer_queue_free(node) == 0:
		_failures.append("cannot track node")
	return node


func expect_released(target: Object, label: String = "") -> void:
	if not is_instance_valid(target) or _scope.expect_released(target, label) == 0:
		_failures.append("cannot track release of " + label)
		return
	# The scope verifies this assertion at settlement. Automatic track() calls bypass it.
	_checks += 1


## Each observation records arguments, including nulls. Unsupported arity fails.
func watch(event: Signal) -> Array:
	var calls: Array = []
	var receiver: Callable
	var arity: int = -1
	for info: Dictionary in event.get_object().get_signal_list():
		if info.name == event.get_name():
			arity = info.args.size()
			break
	match arity:
		0:
			receiver = func() -> void: calls.append([])
		1:
			receiver = func(a: Variant) -> void: calls.append([a])
		2:
			receiver = func(a: Variant, b: Variant) -> void: calls.append([a, b])
		3:
			receiver = func(a: Variant, b: Variant, c: Variant) -> void: calls.append([a, b, c])
		_:
			_failures.append("unsupported signal arity %d" % arity)
			return calls
	if event.connect(receiver) != OK:
		_failures.append("cannot watch signal")
	else:
		defer_cleanup(func() -> void:
			if is_instance_valid(event.get_object()) and event.is_connected(receiver):
				event.disconnect(receiver)
		)
	return calls
