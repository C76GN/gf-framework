# 相同记录数下分别测量不同值、等值独立和共享容器。语义校验不计入耗时。
extends SceneTree


func _initialize() -> void:
	for count: int in [1000, 2000, 4000]:
		for shape: String in ["distinct", "empty", "equal", "shared"]:
			var sample: Dictionary = _measure(count, shape)
			print(JSON.stringify(sample))
			if not sample.ok:
				quit(1)
				return
	quit()


func _measure(count: int, shape: String) -> Dictionary:
	var rows: Array[Dictionary] = []
	var common: Array = []
	for index: int in count:
		var values: Array = []
		match shape:
			"distinct":
				values.append(index)
			"equal":
				values.append(7)
			"shared":
				values = common
		rows.append({ "id": index, "loot": values })
	var build_us: Array[int] = []
	var read_us: Array[int] = []
	var result: Dictionary = { "ok": false, "rows": count, "shape": shape }
	for _attempt: int in 3:
		var start: int = Time.get_ticks_usec()
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(&"items", "user://items.json", &"json", rows)
		build_us.append(Time.get_ticks_usec() - start)
		if not GFVariantData.get_option_bool(table.validate_contract(), "success"):
			return result
		start = Time.get_ticks_usec()
		var copy: GFConfigIRReadResult = table.get_records()
		read_us.append(Time.get_ticks_usec() - start)
		if not copy.success or not _verify(rows, copy.value, shape):
			return result
	build_us.sort()
	read_us.sort()
	result.build_median_us = build_us[1]
	result.read_median_us = read_us[1]
	result.ok = true
	return result


func _verify(rows: Array[Dictionary], value: Variant, shape: String) -> bool:
	if not value is Array:
		return false
	var items: Array = value
	if items.size() != rows.size():
		return false
	for index: int in items.size():
		var item: Dictionary = items[index]
		var loot: Array = item.loot
		if item != rows[index] or is_same(loot, rows[index].loot):
			return false
		if shape == "shared":
			if not is_same(items[0].loot, loot):
				return false
		else:
			# 逐行修改，后续等值记录若错误地复用了先前的数组，会在比较时失败。
			loot.append(-1)
	return true
