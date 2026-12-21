# 首次检出后等待 godot --headless --import 成功退出。Windows PowerShell 每条命令追加 | Out-Host。
# 每次运行后执行 if ($LASTEXITCODE -ne 0) { throw "Godot failed" }。
# godot --headless --path . --script res://tools/benchmarks/model_projection.gd
# 使用同一脚本测量仅支持旧接口的基线时，在 -- 后传入 baseline 或 before。
extends SceneTree


# --- 私有变量 ---

var _running: bool = false
var _start: int = 0
var _peak: int = 0
var _frames: int = 0


# --- Godot 生命周期方法 ---

func _initialize() -> void:
	var _connected: Error = process_frame.connect(_begin_frame) as Error
	call_deferred(&"_run")




func _begin_frame() -> void:
	if _running:
		_frames += 1
		_start = Time.get_ticks_usec()
		_end_frame.call_deferred()


func _end_frame() -> void:
	_peak = maxi(_peak, Time.get_ticks_usec() - _start)


func _run() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: ContainerModel = ContainerModel.new()
	if not await architecture.register_model_instance(model):
		quit(1)
		return
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.has("restore"):
		var passed: bool = await _measure_restore(architecture, model)
		architecture.dispose()
		quit(0 if passed else 1)
		return
	var modes: Array[String] = ["default", "values", "shared", "stepped", "guard"]
	if not args.is_empty():
		modes.assign(args)
	for count: int in [1024, 2048, 4096]:
		for mode: String in modes:
			model.values = mode == "values"
			model.rows = []
			var shared: Dictionary = {}
			for _index: int in count:
				model.rows.append(shared if mode == "shared" else {})
			var options: Dictionary = { "include_model_metrics": true }
			if mode == "stepped":
				options["history_steps_per_frame"] = 1
				options["max_models_per_frame"] = 1
			if mode == "guard":
				options["max_model_work"] = 2048
			for sample: int in 3:
				await process_frame
				model.callback_usec = 0
				_frames = 1
				_peak = 0
				_running = true
				_start = Time.get_ticks_usec()
				_end_frame.call_deferred()
				var started: int = _start
				var saved: Dictionary = await architecture.get_global_snapshot_async(options)
				_end_frame()
				_running = false
				var elapsed: int = Time.get_ticks_usec() - started
				var metrics: Dictionary = saved.get("model_metrics", {})
				var comparisons: int = metrics.get("identity_comparisons", 0)
				var pairs: int = (count * (count - 1)) >> 1
				var ok: bool = false
				if mode == "guard":
					ok = saved.get("phase") == &"work_limit_exceeded" and not saved.has("snapshot") and metrics.get("steps") == 2048
				elif saved.get("ok", false):
					var rows: Array = saved["snapshot"]["models"]["containers"]["rows"]
					ok = rows.size() == count and is_same(rows.front(), rows.back()) == (mode == "shared")
					if ok:
						rows[0]["test"] = 42
						var last: Dictionary = rows.back()
						var source: Dictionary = model.rows[0]
						ok = last.has("test") == (mode == "shared") and not source.has("test")
					if mode == "before":
						# 旧版无计数器，按两次遍历同一个空字典桶推算。
						comparisons = pairs * 2
					elif mode != "baseline":
						var expected: int = count - 1 if mode == "shared" else (0 if model.values else pairs)
						ok = ok and comparisons == expected
				print("sample ", JSON.stringify({
					"mode": mode,
					"n": count,
					"run": sample + 1,
					"max_frame_us": _peak,
					"frames": _frames,
					"total_us": elapsed,
					"identity_comparisons": comparisons,
					"callback_us": model.callback_usec,
					"ok": ok,
				}))
				if not ok:
					print(saved.get("error", "Unexpected projection, identity count or guard result."))
					architecture.dispose()
					quit(1)
					return
	architecture.dispose()
	quit()


# 同一脚本可在基线运行。读取量只统计实际交给 to_dict/from_dict 的行数，不估算引擎指令。
func _measure_restore(architecture: GFArchitecture, model: ContainerModel) -> bool:
	model.values = true
	for count: int in [100, 2000, 4000, 8000]:
		model.rows = []
		for _index: int in count:
			model.rows.append({})
		var capture: Dictionary = architecture.get_all_models_state()
		if not capture.get("ok", false):
			return false
		var state: Dictionary = capture["snapshot"]
		for asynchronous: bool in [false, true]:
			for sample: int in 3:
				await process_frame
				model.callback_usec = 0
				model.callback_rows = 0
				_frames = 1
				_peak = 0
				_running = true
				_start = Time.get_ticks_usec()
				var started: int = _start
				var result: Dictionary
				if asynchronous:
					result = await architecture.restore_all_models_state_async(state, { "max_models_per_frame": 1 })
				else:
					result = architecture.restore_all_models_state(state)
				_end_frame()
				_running = false
				var elapsed: int = Time.get_ticks_usec() - started
				var ok: bool = result.get("ok", false) and model.rows.size() == count
				if ok:
					ok = not is_same(model.rows.front(), model.rows.back()) and not is_same(model.rows.front(), state["containers"]["rows"][0])
				print("sample ", JSON.stringify({
					"mode": "restore_async" if asynchronous else "restore",
					"n": count,
					"run": sample + 1,
					"max_frame_us": _peak,
					"frames": _frames,
					"total_us": elapsed,
					"callback_rows": model.callback_rows,
					"callback_us": model.callback_usec,
					"ok": ok,
				}))
				if not ok:
					return false
	return true


# --- 内部类 ---

class ContainerModel extends GFModel:
	var rows: Array = []
	var values: bool = false
	var callback_usec: int = 0
	var callback_rows: int = 0


	func get_save_key() -> StringName:
		return &"containers"


	func uses_snapshot_value_tree() -> bool:
		return values


	func get_snapshot_source() -> Dictionary:
		var start: int = Time.get_ticks_usec()
		var source: Dictionary = { "immutable": true, "view": { "rows": rows } }
		callback_usec += Time.get_ticks_usec() - start
		return source


	func to_dict() -> Dictionary:
		var start: int = Time.get_ticks_usec()
		callback_rows += rows.size()
		var data: Dictionary = { "rows": rows }
		callback_usec += Time.get_ticks_usec() - start
		return data


	func from_dict(data: Dictionary) -> void:
		var start: int = Time.get_ticks_usec()
		rows = data["rows"]
		callback_rows += rows.size()
		callback_usec += Time.get_ticks_usec() - start
