# 运行 godot --headless --script res://tools/benchmarks/snapshot_history.gd。
# 同值独立字典按值树压入，只有 get_current_snapshot() 计时。两种根类型都校验读隔离。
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
	quit()


# --- 私有/辅助方法 ---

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
