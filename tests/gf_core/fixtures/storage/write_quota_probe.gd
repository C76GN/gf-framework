# 独立 Linux 子进程在真实文件限额下核对存储错误，临时用户目录由启动器管理。
extends SceneTree


const _TRACE = preload("res://addons/gf/standard/utilities/storage/gf_storage_io_trace.gd")
const _LIMIT: int = 1024 * 1024
var _failures: Array[String] = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var body: String = "x".repeat(2 * _LIMIT)
	var file: FileAccess = FileAccess.open("user://control", FileAccess.WRITE)
	if file == null:
		quit(1)
		return
	var stored: bool = file.store_buffer(body.to_utf8_buffer())
	var expected_error: Error = file.get_error()
	var operation: String = "write"
	if not stored and expected_error == OK:
		expected_error = ERR_FILE_CANT_WRITE
	elif expected_error == OK:
		file.flush()
		expected_error = file.get_error()
		operation = "flush"
	file.close()
	var control: FileAccess = FileAccess.open("user://control", FileAccess.READ)
	if (
		control == null
		or expected_error != ERR_FILE_CANT_WRITE
		or control.get_length() != _LIMIT
	):
		_failures.append("The native write did not encounter the requested quota.")
	if control != null:
		control.close()
	for mode: int in [
		-1,
		GFStorageUtility.AsyncExecutionMode.COOPERATIVE,
		GFStorageUtility.AsyncExecutionMode.THREADED,
	]:
		var storage: GFStorageUtility = GFStorageUtility.new()
		storage.save_dir_name = "quota-" + str(mode)
		storage.use_compression = false
		if mode >= 0:
			storage.async_execution_mode = mode as GFStorageUtility.AsyncExecutionMode
		storage.init()
		if storage.save_data(
			"slot.json",
			{ "value": "old" }
		) != OK:
			_failures.append("Seed failed.")
		var failure: Dictionary = _save(
			storage,
			mode,
			body
		)
		var diagnostic: Dictionary = GFVariantData.get_option_dictionary(failure, "io_diagnostic")
		if (
			failure.get("error_code") != expected_error
			or diagnostic.get("error_code") != expected_error
			or diagnostic.get("operation") != operation
			or diagnostic.get("member") != "candidate"
		):
			_failures.append(
				"Unexpected diagnostic for mode %s: %s"
				% [mode, diagnostic]
			)
		if diagnostic.get("reason") != "filesystem_error" or GFVariantData.get_option_int(diagnostic, "path_utf16_units") <= GFVariantData.get_option_int(diagnostic, "root_utf16_units"):
			_failures.append("Missing physical location.")
		var retained: GFStorageReadResult = storage.load_data("slot.json")
		if not retained.ok or retained.payload.get("value") != "old":
			_failures.append("Failed write changed the existing slot.")
		var next: Dictionary = _save(
			storage,
			mode,
			"new"
		)
		if next.get("error_code") != OK or not GFVariantData.get_option_dictionary(next, "io_diagnostic").is_empty():
			_failures.append("Next successful write inherited an error.")
		print(
			"QUOTA_RESULT mode=",
			mode,
			" operation=",
			diagnostic.get("operation"),
			" member=",
			diagnostic.get("member"),
			" code=",
			failure.get("error_code")
		)
		storage.dispose()
	_check_buffered_text()
	print(
		"GF_STORAGE_WRITE_QUOTA=",
		JSON.stringify({ "ok": _failures.is_empty(), "failures": _failures })
	)
	quit(0 if _failures.is_empty() else 1)


func _save(
	storage: GFStorageUtility,
	mode: int,
	body: String
) -> Dictionary:
	if mode == -1:
		return storage.save_data_result(
			"slot.json",
			{ "value": body }
		)
	var request: GFStorageAsyncOperation = storage.save_data_request_async(
		"slot.json",
		{ "value": body }
	)
	storage.wait_for_async_tasks()
	var result: GFStorageAsyncResult = request.get_result()
	return { "error_code": result.get_error_code(), "io_diagnostic": result.get_io_diagnostic() }


func _check_buffered_text() -> void:
	# A one-byte write at EOF may be buffered. Classify the step this Godot build actually reports.
	var path: String = "user://buffered-control"
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_failures.append("Cannot open buffered control.")
		return
	file.seek(_LIMIT)
	var stored: bool = file.store_string("x")
	var error: Error = file.get_error()
	var step: String = "write"
	if stored and error == OK:
		file.flush()
		error = file.get_error()
		step = "flush"
	file.close()
	if error == OK and stored:
		# This backend exposes no error on this particular buffered operation.
		return
	if error == OK:
		error = ERR_FILE_CANT_WRITE
	_TRACE.begin("user://")
	file = FileAccess.open(path, FileAccess.WRITE)
	file.seek(_LIMIT)
	var actual: Error = _TRACE.write_string(file, "x")
	var detail: Dictionary = _TRACE.current(actual)
	file.close()
	_TRACE.end()
	if actual != error or detail.get("operation") != step:
		_failures.append("Buffered text write disagreed with native control.")
	print(
		"QUOTA_BUFFERED operation=",
		detail.get("operation"),
		" code=",
		actual
	)
