extends RefCounted

static func check(expect_native: bool) -> Array[String]:
	var failures: Array[String] = []
	var native_here: bool = (
		expect_native
		and OS.get_name() == "Windows"
		and Engine.get_architecture_name() == "x86_64"
	)
	if (
		ClassDB.class_exists(&"GfPngPreviewBackend") and ClassDB.class_has_method(
			&"GfPngPreviewBackend",
			&"decode_rgba8_rows_v1",
			true
		)
	) != native_here:
		failures.append("Unexpected installed PNG preview capability.")
		return failures
	var path: String = "user://gf-png-preview-" + Crypto.new().generate_random_bytes(8).hex_encode() + ".png"
	for format: Image.Format in [Image.FORMAT_RGB8, Image.FORMAT_RGBA8]:
		var original: Image = Image.create_empty(
			31,
			13,
			false,
			format
		)
		for y: int in 13:
			for x: int in 31:
				original.set_pixel(
					x,
					y,
					Color8(
						x * 7,
						y * 17,
						x + y,
						(x * 13 + y * 11) % 256
					)
				)
		if original.save_png(path) != OK:
			failures.append("Cannot prepare preview fixture.")
			break
		for edge: int in [
			1,
			8,
			16,
			31,
			64,
		]:
			var threads: Array[Thread] = []
			for worker: int in 4:
				var thread: Thread = Thread.new()
				if thread.start(GFPngPreview.load_preview.bind(path, edge)) == OK:
					threads.append(thread)
			var report: Dictionary = GFPngPreview.load_preview(path, edge)
			if threads.size() != 4:
				failures.append("Could not start all PNG preview workers.")
			for thread: Thread in threads:
				var worker_result: Variant = thread.wait_to_finish()
				if report != worker_result:
					failures.append("Concurrent PNG worker disagrees with main-thread pixels or backend.")
			if (
				report.status != &"ok"
				or report.source_size != original.get_size()
				or (report.backend == &"native") != native_here
			):
				failures.append("Unexpected PNG preview report.")
				break
			var reference_image: Image = original.duplicate()
			var target_size: Vector2i = report.size
			reference_image.convert(Image.FORMAT_RGBA8)
			reference_image.resize(
				target_size.x,
				target_size.y,
				Image.INTERPOLATE_BILINEAR
			)
			if reference_image.get_data() != report.rgba8:
				failures.append("PNG bilinear pixel mismatch at edge %d." % edge)
	var _removed: Error = DirAccess.remove_absolute(path)
	return failures
