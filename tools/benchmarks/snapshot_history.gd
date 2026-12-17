# 首次检出后等待 godot --headless --import 成功退出。Windows PowerShell 每条命令追加 | Out-Host。
# 每次运行后执行 if ($LASTEXITCODE -ne 0) { throw "Godot failed" }。
# 运行 godot --headless --script res://tools/benchmarks/snapshot_history.gd。
# 同值独立字典按值树压入，记录读取耗时和读隔离。随后测量重复向量全局保存。
extends SceneTree


# --- Godot 生命周期方法 ---

func _initialize() -> void:
	for count: int in [64, 1000, 2000, 4000, 8000]:
		var rows: Array = []
		for _index: int in count:
			rows.append({})
		for wrapped: bool in [true, false]:
			if not _measure(rows, wrapped):
				quit(1)
				return
	call_deferred(&"_measure_global")


# --- 私有/辅助方法 ---

## 对照相同和不同向量的默认全局保存，并报告帧跨度。
## [br]
## @api private
func _measure_global() -> void:
	var architecture: GFArchitecture = GFArchitecture.new()
	var model: VectorModel = VectorModel.new()
	if not await architecture.register_model_instance(model):
		quit(1)
		return
	for count: int in [16, 1024, 2048, 4095]:
		for equal: bool in [false, true]:
			model.items.clear()
			for index: int in count:
				model.items.append(Vector3(0 if equal else index, 0, 0))
			var samples: Array[float] = []
			var frames: Array[int] = []
			for _iteration: int in 3:
				var frame: int = Engine.get_process_frames()
				var start: int = Time.get_ticks_usec()
				var saved: Dictionary = await architecture.get_global_snapshot_async()
				samples.append(float(Time.get_ticks_usec() - start) / 1000.0)
				frames.append(Engine.get_process_frames() - frame)
				var items: Array = saved["snapshot"]["models"]["vectors"]["items"] if saved["ok"] else []
				if items.size() != count:
					architecture.dispose()
					quit(1)
					return
			samples.sort()
			print("vectors=%d equal=%s median_ms=%.3f frames=%s" % [count, equal, samples[1], frames])
	architecture.dispose()
	quit()


## 对同一条记录读三次，校验每份副本再报告中位数。
## [br]
## @api private
func _measure(rows: Array, wrapped: bool) -> bool:
	var history: GFSnapshotHistoryUtility = GFSnapshotHistoryUtility.new()
	var input: Variant = rows
	if wrapped:
		input = { "rows": rows }
	if history.push_snapshot(input) != 1:
		return false
	var samples: Array[float] = []
	for _iteration: int in 3:
		var start: int = Time.get_ticks_usec()
		var record: Dictionary = history.get_current_snapshot()
		samples.append(float(Time.get_ticks_usec() - start) / 1000.0)
		var items: Array = record["data"]["rows"] if wrapped else record["data"]
		if items.size() != rows.size() or items[0] != {}:
			return false
		items[0]["changed"] = true
		if items[1] != {} or rows[0] != {}:
			return false
	history.dispose()
	samples.sort()
	print("%s rows=%d median_ms=%.3f samples=%s" % ["dictionary" if wrapped else "array", rows.size(), samples[1], samples])
	return true


# --- 内部类 ---

class VectorModel extends GFModel:
	var items: Array = []

	func get_save_key() -> StringName:
		return &"vectors"


	func get_snapshot_source() -> Dictionary:
		return { "immutable": true, "view": to_dict() }


	func to_dict() -> Dictionary:
		return { "items": items }
