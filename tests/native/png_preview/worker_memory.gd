extends SceneTree


func _initialize() -> void:
	var paths: PackedStringArray = OS.get_cmdline_user_args()
	if paths.size() != 1:
		quit(1)
		return
	if paths[0] == "reference":
		var issues: Array[String] = preload("acceptance.gd").check(true)
		if not issues.is_empty():
			print(issues)
		else:
			print("PNG_REFERENCE_OK")
		quit(0 if issues.is_empty() else 1)
		return
	var threads: Array[Thread] = []
	for index: int in 4:
		var thread: Thread = Thread.new()
		if thread.start(
			GFPngPreview.load_preview.bind(
				paths[0],
				64,
				{ "allow_full_decode": false }
			)
		) == OK:
			threads.append(thread)
	var ok: bool = threads.size() == 4
	var expected: PackedByteArray = PackedByteArray()
	for pixel: int in 64 * 64:
		expected.append_array(
			PackedByteArray(
				[
					17,
					31,
					61,
					127,
				]
			)
		)
	for thread: Thread in threads:
		var value: Variant = thread.wait_to_finish()
		if not value is Dictionary:
			ok = false
			continue
		var report: Dictionary = value
		if (
			report.get("backend") != &"native"
			or report.get("size") != Vector2i(64, 64)
			or report.get("rgba8") != expected
		):
			ok = false
	if ok:
		print("PNG_WORKERS_OK")
	quit(0 if ok else 1)
