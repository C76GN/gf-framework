extends RefCounted


static func check(expect_native: bool) -> Array[String]:
	var failures: Array[String] = []
	expect_native = expect_native and OS.get_name() == "Windows" and Engine.get_architecture_name() == "x86_64"
	if Engine.has_singleton(&"GfNoiseNormalizationBackend") != expect_native:
		failures.append("Unexpected installed noise normalization capability.")
		return failures
	var backend: Object
	if expect_native:
		backend = Engine.get_singleton(&"GfNoiseNormalizationBackend")
		if not backend.has_method(&"normalize") or not backend.has_method(&"protocol_version"):
			failures.append("Installed noise backend is missing its normalization protocol.")
			return failures
		if not is_same(backend.call(&"protocol_version"), 1):
			failures.append("Unexpected noise normalization protocol version.")
			return failures
	var noise: FastNoiseLite = FastNoiseLite.new()
	noise.seed = 831
	for size: int in [4095, 4096, 4097]:
		var samples: PackedFloat32Array = PackedFloat32Array()
		var expected: PackedFloat32Array = PackedFloat32Array()
		if samples.resize(size) != OK or expected.resize(size) != OK:
			failures.append("Could not allocate noise normalization samples.")
			return failures
		for index: int in range(size):
			samples[index] = noise.get_noise_2d(index % 64, floori(float(index) / 64.0))
		for bounded: bool in [true, false]:
			for index: int in range(size):
				var value: float = (samples[index] + 0.125) / 0.375
				expected[index] = clampf(value, 0.0, 1.0) if bounded else value
			var options: Dictionary = {"minimum": -0.125, "maximum": 0.25, "clamp": bounded}
			if expect_native and size >= 4096:
				var direct: Variant = backend.call(&"normalize", samples, -0.125, 0.375, bounded)
				if direct is PackedFloat32Array:
					var native_samples: PackedFloat32Array = direct
					if native_samples.to_byte_array() != expected.to_byte_array():
						failures.append("Native noise normalization differs from the float32 reference.")
				else:
					failures.append("Native noise normalization must return a PackedFloat32Array.")
			var task: Callable = GFNoiseFieldTools.normalize_samples.bind(samples, options)
			var result: Dictionary = task.call()
			var worker: Thread = Thread.new()
			if worker.start(task) != OK:
				failures.append("Could not start noise normalization worker.")
				continue
			var actual: PackedFloat32Array = result["normalized_samples"]
			if not result["ok"] or actual.to_byte_array() != expected.to_byte_array():
				failures.append("Noise samples differ from the float32 reference.")
			if var_to_bytes(result) != var_to_bytes(worker.wait_to_finish()):
				failures.append("Main and worker normalization reports differ.")
		samples[size - 1] = 3.0e38
		var overflow: Dictionary = GFNoiseFieldTools.normalize_samples(samples, {"minimum": 0.0, "maximum": 0.1, "clamp": false})
		if overflow["ok"] or overflow["error"] != "normalized samples must be representable as finite float32 values.":
			failures.append("Noise normalization lost its float32 overflow diagnostic.")
	return failures
