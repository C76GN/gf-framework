# 在工作线程读取一份普通 JSON 文件，输出本次耗时及 Godot 分配器的进程峰值。
extends SceneTree


var _worker: Thread = Thread.new()


func _initialize() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.size() != 1:
		printerr("Pass one JSON file path after --.")
		quit(2)
		return
	var error: Error = _worker.start(_measure.bind(args[0]))
	if error != OK:
		printerr(error_string(error))
		quit(1)


func _process(_delta: float) -> bool:
	if _worker.is_started() and not _worker.is_alive():
		var measured: Variant = _worker.wait_to_finish()
		if measured is Dictionary:
			var result: Dictionary = measured
			print(JSON.stringify(result))
			quit(0 if result.ok else 1)
		else:
			quit(1)
	return false


func _measure(path: String) -> Dictionary:
	var before: int = OS.get_static_memory_usage()
	var start: int = Time.get_ticks_usec()
	var document: Dictionary = GFJsonDocumentReader.read_file(
		path,
		GFJsonDocumentReader.Root.OBJECT_OR_ARRAY,
		{
			"max_bytes": 16 * 1024 * 1024,
			"max_nodes": 1048576,
			"reject_duplicate_members": true,
		}
	)
	return {
		"ok": document.ok,
		"error_kind": document.error_kind,
		"input_bytes": document.size_bytes,
		"worker_us": Time.get_ticks_usec() - start,
		"godot_allocated_before_bytes": before,
		"godot_process_peak_allocated_bytes": OS.get_static_memory_peak_usage(),
	}
