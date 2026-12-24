# 首次检出后等待 godot --headless --import 成功退出。Windows PowerShell 每条命令追加 | Out-Host。
# 每次运行后执行 if ($LASTEXITCODE -ne 0) { throw "Godot failed" }。
# godot --headless --path . --script res://tools/benchmarks/model_projection.gd
# 传入 -- pairs 对照 16,384 组两两共享和等值独立的字典。捕获计时包含同帧协程清理。
# 传入 -- graph_restore 测量图模式的单模型恢复和失败回滚。可追加 dict、shared、array、packed、typed_array、typed_dict 选择输入。
# 捕获可在 -- 后选择 default、values、shared、stepped、guard。所有捕获样本都要求实际工作步数和身份比较计数。
# 传入 -- restore 对照值树的同步和异步恢复。
extends SceneTree


# --- 私有变量 ---

var _running: bool = false
var _start: int = 0
var _peak: int = 0
var _frames: int = 0
var _max_memory: int = 0
var _last_frame_us: int = 0
var _finished_frame: int = -1
var _finished_at: int = 0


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
	_max_memory = maxi(_max_memory, OS.get_static_memory_usage())


# 协程返回时仍可能持有身份索引。保留源和结果，等调用栈释放后在同帧再采样。
func _finish_capture() -> void:
	_finished_at = Time.get_ticks_usec()
	_finished_frame = Engine.get_process_frames()
	_last_frame_us = _finished_at - _start
	_peak = maxi(_peak, _last_frame_us)
	_running = false


func _paired_rows(count: int, share: bool) -> Array:
	var rows: Array = []
	for id: int in count:
		var item: Dictionary = { "id": id }
		rows.append(item)
		rows.append(item if share else { "id": id })
	return rows


func _pairs_match(rows: Array, source: Array, share: bool) -> bool:
	if rows.size() != source.size():
		return false
	for i: int in range(0, rows.size(), 2):
		if is_same(rows[i], rows[i + 1]) != share:
			return false
		for slot: int in [i, i + 1]:
			if rows[slot] != source[slot] or is_same(rows[slot], source[slot]):
				return false
	return true


func _run() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: ContainerModel = ContainerModel.new()
	if not await architecture.register_model_instance(model):
		quit(1)
		return
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var graph_restore: bool = not args.is_empty() and args[0] == "graph_restore"
	if graph_restore or args == PackedStringArray(["restore"]):
		var passed: bool
		if graph_restore:
			passed = await _measure_graph_restore(architecture, model, args.slice(1))
		else:
			passed = await _measure_restore(architecture, model)
		architecture.dispose()
		quit(0 if passed else 1)
		return
	var modes: Array[String] = ["default", "values", "shared", "stepped", "guard"]
	var paired: bool = args == PackedStringArray(["pairs"])
	if paired:
		modes = ["paired_shared", "paired_distinct"]
	elif not args.is_empty():
		for arg: String in args:
			if arg not in modes:
				push_error("Unknown capture mode or invalid combination: " + arg)
				architecture.dispose()
				quit(1)
				return
		modes.assign(args)
	var counts: Array = [16384] if paired else [1024, 2048, 4096]
	for count: int in counts:
		for mode: String in modes:
			model.values = mode == "values"
			model.rows = []
			var shared: Dictionary = {}
			if not paired:
				for _index: int in count:
					model.rows.append(shared if mode == "shared" else {})
			var options: Dictionary = { "include_model_metrics": true }
			if mode == "stepped":
				options["history_steps_per_frame"] = 1
				options["max_models_per_frame"] = 1
			if mode == "guard":
				options["max_model_work"] = 2048
			for sample: int in 3:
				if paired:
					model.rows = _paired_rows(count, mode == "paired_shared")
				if not await _capture_sample(architecture, model, options, mode, count, sample):
					architecture.dispose()
					quit(1)
					return
	architecture.dispose()
	quit()


# 每个样本单独持有结果，避免上一轮的快照在本轮采样期间释放。
func _capture_sample(
	architecture: GFArchitecture,
	model: ContainerModel,
	options: Dictionary,
	mode: String,
	count: int,
	sample: int
) -> bool:
	var paired: bool = mode in ["paired_shared", "paired_distinct"]
	await process_frame
	model.callback_usec = 0
	_frames = 1
	_peak = 0
	_finished_frame = -1
	_running = true
	_start = Time.get_ticks_usec()
	_end_frame.call_deferred()
	var memory: int = OS.get_static_memory_usage()
	_max_memory = memory
	var started: int = _start
	var saved: Dictionary
	if paired:
		saved = await architecture.get_all_models_state_async(options)
	else:
		saved = await architecture.get_global_snapshot_async(options)
	var returned: int = Time.get_ticks_usec()
	var return_frame: int = Engine.get_process_frames()
	var retained: int = OS.get_static_memory_usage() - memory
	_max_memory = maxi(_max_memory, memory + retained)
	_finish_capture.call_deferred()
	await process_frame
	var metrics: Variant = saved.get("model_metrics")
	if not metrics is Dictionary or not metrics.get("steps") is int or not metrics.get("identity_comparisons") is int:
		push_error("Capture requires integer model_metrics.steps and model_metrics.identity_comparisons.")
		return false
	var steps: int = metrics["steps"]
	var comparisons: int = metrics["identity_comparisons"]
	if steps <= 0 or comparisons < 0 or comparisons > steps:
		push_error("Invalid capture counters: steps=%d, identity_comparisons=%d." % [steps, comparisons])
		return false
	var ok: bool = false
	if mode == "guard":
		ok = saved.get("phase") == &"work_limit_exceeded" and not saved.has("snapshot") and steps == 2048
	elif paired and saved.get("ok", false):
		var items: Array = saved["snapshot"]["containers"]["rows"]
		ok = _pairs_match(items, model.rows, mode == "paired_shared")
		ok = ok and comparisons <= count
	elif saved.get("ok", false):
		var rows: Array = saved["snapshot"]["models"]["containers"]["rows"]
		ok = rows.size() == count and is_same(rows.front(), rows.back()) == (mode == "shared")
		if ok:
			rows[0]["test"] = 42
			var last: Dictionary = rows.back()
			var source: Dictionary = model.rows[0]
			ok = last.has("test") == (mode == "shared") and not source.has("test")
		# 允许减少查找次数。精确的跨帧计费由事务测试覆盖。
		var pairs: int = (count * (count - 1)) >> 1
		var ceiling: int = count - 1 if mode == "shared" else (0 if model.values else pairs)
		ok = ok and comparisons <= ceiling
	ok = ok and _finished_frame == return_frame
	print("sample ", JSON.stringify({
		"mode": mode,
		"n": count,
		"run": sample + 1,
		"max_frame_us": _peak,
		"frames": _frames,
		"total_us": _finished_at - started,
		"last_frame_us": _last_frame_us,
		"cleanup_us": _finished_at - returned,
		"max_sample_delta_bytes": _max_memory - memory,
		"steps": steps,
		"identity_comparisons": comparisons,
		"retained_bytes": retained,
		"callback_us": model.callback_usec,
		"ok": ok,
	}))
	if not ok:
		print(saved.get("error", "Unexpected projection, identity count or guard result."))
	return ok


# 读取量只统计实际交给 to_dict/from_dict 的行数，不估算引擎指令。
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


func _graph_rows(count: int, kind: String) -> Array:
	var rows: Array = []
	var shared: Dictionary = {}
	for _index: int in count:
		match kind:
			"shared":
				rows.append(shared)
			"dict":
				rows.append({})
			"array":
				rows.append([])
			"packed":
				rows.append(PackedInt32Array([7]))
			"typed_array":
				var items: Array[int] = [7]
				rows.append(items)
			"typed_dict":
				var fields: Dictionary[String, int] = { "one": 1 }
				rows.append(fields)
	return rows


# 在计时结束后逐行核对两个输入，恢复和回滚都不能借用任一侧的可变容器。
func _graph_rows_match(rows: Array, original: Array, target: Array, fault: bool, shared: bool) -> bool:
	if is_same(rows, original) or is_same(rows, target):
		return false
	var expected: Array = original if fault else target
	for index: int in rows.size():
		var row: Variant = rows[index]
		var source: Variant = expected[index]
		if is_same(row, original[index]) or is_same(row, target[index]):
			push_error("Restored row %d aliases an input." % index)
			return false
		if index > 0 and is_same(row, rows[0]) != shared:
			push_error("Unexpected sharing at restored row %d." % index)
			return false
		if row is Dictionary and source is Dictionary and row.is_same_typed(source) and row == source:
			continue
		if row is Array and source is Array and row.is_same_typed(source) and row == source:
			continue
		if row is PackedInt32Array and source is PackedInt32Array and row == source:
			continue
		push_error("Restored container type or value mismatch at row %d." % index)
		return false
	return true


# 在回调入口采样静态内存增量。保留交给项目的现场和目标，核对隔离与共享关系。
func _measure_graph_restore(
	architecture: GFArchitecture,
	model: ContainerModel,
	args: PackedStringArray
) -> bool:
	model.measure_graph = true
	var passed: bool = true
	var kinds: Array[String] = ["dict", "shared", "array", "packed", "typed_array", "typed_dict"]
	for arg: String in args:
		if arg not in kinds:
			push_error("Unknown graph fixture: " + arg)
			return false
	for kind: String in kinds:
		if not args.is_empty() and not args.has(kind):
			continue
		var counts: Array = [1024, 2048, 4096] if kind == "dict" else [1024]
		for count: int in counts:
			for fault: bool in [false, true]:
				var original: Array = _graph_rows(count, kind)
				var target: Array = _graph_rows(count, kind)
				var state: Dictionary = { "containers": { "rows": target, "revision": 2 } }
				model.rows = original
				model.revision = 1
				model.reject_next = fault
				model.apply_count = 0
				model.sample_bytes = 0
				model.callback_usec = 0
				await process_frame
				_frames = 1
				_peak = 0
				_running = true
				var memory: int = OS.get_static_memory_usage()
				_start = Time.get_ticks_usec()
				var started: int = _start
				var result: Dictionary = await architecture.restore_all_models_state_async(state, { "max_models_per_frame": 1 })
				_end_frame()
				_running = false
				var elapsed: int = Time.get_ticks_usec() - started
				var ok: bool = result.get("ok", false) == (not fault) and model.rows.size() == count
				ok = ok and model.revision == (1 if fault else 2) and model.apply_count == (2 if fault else 1)
				ok = ok and (not fault or result.get("rolled_back", false))
				if ok:
					ok = _graph_rows_match(model.rows, original, target, fault, kind == "shared")
				print("sample ", JSON.stringify({
					"mode": "graph_rollback" if fault else "graph_restore",
					"kind": kind,
					"n": count,
					"max_frame_us": _peak,
					"frames": _frames,
					"total_us": elapsed,
					"callback_us": model.callback_usec,
					"max_apply_delta_bytes": model.sample_bytes - memory,
					"ok": ok,
				}))
				if not ok:
					passed = false
	return passed


# --- 内部类 ---

class ContainerModel extends GFModel:
	var rows: Array = []
	var values: bool = false
	var callback_usec: int = 0
	var callback_rows: int = 0
	var measure_graph: bool = false
	var revision: int = 0
	var reject_next: bool = false
	var apply_count: int = 0
	var sample_bytes: int = 0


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
		if measure_graph:
			data["revision"] = revision
		callback_usec += Time.get_ticks_usec() - start
		return data


	func from_dict(data: Dictionary) -> void:
		var start: int = Time.get_ticks_usec()
		if measure_graph:
			sample_bytes = maxi(sample_bytes, OS.get_static_memory_usage())
			apply_count += 1
			revision = -1 if reject_next else data["revision"]
			reject_next = false
		rows = data["rows"]
		callback_rows += rows.size()
		callback_usec += Time.get_ticks_usec() - start
