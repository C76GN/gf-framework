## Emits evidence only. The external Python host is the sole verdict authority.
extends SceneTree

const Case = preload("res://addons/gf_testing/case.gd")
const Scope = preload("res://addons/gf_testing/cleanup.gd")

var _stream: FileAccess
var _seq: int = 0
var _digest: String
var _run: String
var _logger: Capture = Capture.new()
var _batch_complete: bool = false
var _outside: Array[String] = []
var _diagnostic_gaps: Array[String] = []


class Capture extends Logger:
	var _entries: Array[String] = []
	var _mutex: Mutex = Mutex.new()

	func _log_error(
		source: String, _file: String, _line: int, code: String, reason: String,
		_editor: bool, _type: int, _traces: Array[ScriptBacktrace]
	) -> void:
		var entry: String = source + " " + code + " " + reason
		if source == "push_warning":
			entry = "WARNING: " + code
		elif source == "push_error":
			entry = "ERROR: " + code
		_mutex.lock()
		_entries.append(entry)
		_mutex.unlock()

	func take() -> Array[String]:
		_mutex.lock()
		var entries: Array[String] = _entries
		_entries = []
		_mutex.unlock()
		return entries


func _initialize() -> void:
	OS.add_logger(_logger)
	_check_diagnostics("startup")
	process_frame.connect(_check_diagnostics.bind("process_frame"))
	_run_tests.call_deferred()


# Disabling error output also silences Logger. Record the gap before a later hook
# can hide it, then turn diagnostics back on for teardown. A gap is never expected.
func _check_diagnostics(phase: String) -> void:
	if not Engine.print_error_messages:
		_diagnostic_gaps.append("Engine.print_error_messages disabled during " + phase)
		Engine.print_error_messages = true


func _emit(kind: String, data: Dictionary) -> void:
	data.merge({"schema": 1, "event": kind, "seq": _seq, "run": _run, "plan": _digest})
	_seq += 1
	_stream.store_line(JSON.stringify(data))
	_stream.flush()


func _run_tests() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() != 3 or FileAccess.get_sha256(args[0]) != args[1] or not args[2].is_valid_int():
		quit(2)
		return
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	if plan.schema != 1 or (plan.display and DisplayServer.get_name() == "headless"):
		quit(2)
		return
	_digest = args[1]
	_run = plan.run
	var selected: Array = plan.batches[args[2].to_int()]
	var user_dir: String = OS.get_user_data_dir().replace("\\", "/").simplify_path()
	var profile: String = String(plan.profiles).path_join(args[2]).simplify_path()
	if not user_dir.begins_with(profile + "/"):
		push_error("GF Testing requires an isolated user data directory")
		quit(2)
		return
	var path: String = args[0].get_base_dir().path_join(args[2] + ".jsonl")
	if FileAccess.file_exists(path):
		quit(2)
		return
	_stream = FileAccess.open(path, FileAccess.WRITE)
	if _stream == null:
		quit(2)
		return
	var discovered: Dictionary = {}
	var scripts: Dictionary = {}
	# Loading an unselected suite can run its static initializer in the wrong process.
	for key: String in selected:
		var file: String = key.split("::")[0]
		if scripts.has(file):
			continue
		var resource: String = "res://" + file
		var script: Script = load(resource) as Script
		_check_diagnostics("loading " + file)
		if script == null or not script.can_instantiate() or script.get_base_script() != Case:
			push_error("Invalid test suite or unsupported inheritance: " + file)
			quit(2)
			return
		var names: Array[String] = []
		for method: Dictionary in script.get_script_method_list():
			if String(method.name).begins_with("test_"):
				if not method.args.is_empty() or method.flags & METHOD_FLAG_STATIC:
					push_error("Unsupported test signature: " + file + "::" + method.name)
					quit(2)
					return
				names.append(method.name)
		var ordered: Array = plan.suites[file].duplicate()
		names.sort()
		ordered.sort()
		if names != ordered:
			push_error("Test discovery mismatch: " + file)
			quit(2)
			return
		discovered[file] = plan.suites[file]
		scripts[file] = script
	_emit("discovered", {"suites": discovered, "selected": selected, "user_dir": user_dir, "engine": Engine.get_version_info().string})
	_outside = _logger.take()
	for key: String in selected:
		if not _diagnostic_gaps.is_empty():
			break
		var parts: PackedStringArray = key.split("::")
		_emit("start", {"id": key})
		var preserve: bool = parts[0] in plan.policy.preserve_scene_structure
		if not await _run_case(key, scripts[parts[0]], parts[1], preserve):
			break
	await process_frame
	_check_diagnostics("shutdown")
	_batch_complete = true
	quit(0)


# Autoload exit callbacks run after quit(). Only a completed batch may issue
# a terminal receipt, and only after those callbacks have left the tree.
func _finalize() -> void:
	_check_diagnostics("finalization")
	if _batch_complete:
		_outside.append_array(_diagnostic_gaps)
		_outside.append_array(_logger.take())
		_emit("end", {"clean": _outside.is_empty(), "diagnostics": _outside})
	if _stream != null:
		_stream.close()
	OS.remove_logger(_logger)


func _run_case(key: String, script: Script, method: String, preserve_scene_structure: bool) -> bool:
	var start: int = Time.get_ticks_usec()
	var baseline: Array = root.get_children(true)
	var scope = Scope.new(self)
	scope.observe_scene_changes(preserve_scene_structure)
	var instance: Case = script.new()
	_check_diagnostics("case construction")
	instance._scope = scope
	root.add_child(instance)
	_check_diagnostics("entering the scene tree")
	await instance.before_each()
	_check_diagnostics("before_each")
	if instance._skip.is_empty() and instance._failures.is_empty():
		await instance.call(method)
		_check_diagnostics(method)
	var body_end: int = Time.get_ticks_usec()
	await instance.after_each()
	_check_diagnostics("after_each")
	var summary: Dictionary = {}
	var finish := func() -> void:
		summary.checks = instance._checks
		summary.failures = instance._failures
		summary.expected = instance._expected
		summary.reason = instance._skip
		instance.free()
		_check_diagnostics("case destruction")
	var released: Dictionary = await scope.cleanup(
		Scope.DEFAULT_SETTLE_FRAME_COUNT, finish, _check_diagnostics.bind("cleanup callback")
	)
	_check_diagnostics("release checks")
	var checks: int = summary.checks
	var failures: Array[String] = summary.failures
	var expected: Array[String] = summary.expected
	var reason: String = summary.reason
	var diagnostics: Array[String] = _logger.take()
	var matches: Array[String] = []
	for entry: String in expected:
		if entry in diagnostics:
			diagnostics.erase(entry)
			matches.append(entry)
			checks += 1
		else:
			failures.append("missing diagnostic " + entry)
	var lost_diagnostics: bool = not _diagnostic_gaps.is_empty()
	diagnostics.append_array(_diagnostic_gaps)
	_diagnostic_gaps.clear()
	var leaks: Array[String] = []
	if not released.ok:
		leaks.append(str(released))
	if baseline != root.get_children(true):
		leaks.append("root children changed")
	var status: String = "skipped" if not reason.is_empty() else "passed"
	if not failures.is_empty():
		status = "failed"
	if not diagnostics.is_empty() or not leaks.is_empty():
		status = "error"
	_emit("result", {
		"id": key, "status": status, "reason": reason,
		"assertions": checks, "failures": failures, "leaks": leaks, "clean": leaks.is_empty(),
		"diagnostics": diagnostics, "expected": matches, "body_ms": (body_end - start) / 1000.0,
		"cleanup_ms": (Time.get_ticks_usec() - body_end) / 1000.0,
	})
	# A contaminated process cannot provide evidence for another case.
	return leaks.is_empty() and not lost_diagnostics
