# 在完整源码仓库根目录执行。首次检出或清除 .godot 后须先完成导入。
# Windows PowerShell 通过管道等待进程结束，并检查每次退出码。
# godot --headless --import | Out-Host
# if ($LASTEXITCODE -ne 0) { throw "Import failed" }
#
# godot --headless --script res://tools/benchmarks/versioned_data_store.gd | Out-Host
# if ($LASTEXITCODE -ne 0) { throw "Benchmark failed" }
# POSIX shell
# godot --headless --import && godot --headless --script res://tools/benchmarks/versioned_data_store.gd
# 每轮使用独立的默认存储。以下编码仅用于比较同一批逻辑行的读写和回收成本。
extends SceneTree


# --- 常量 ---

## 逻辑行数。
## [br]
## @api private
const _ROWS: int = 4096

## 示例中的业务页长，独立于存储内部的分页。
## [br]
## @api private
const _PAGE: int = 256

## 只更新这一行的分数。
## [br]
## @api private
const _EDIT: int = 2049


# --- Godot 生命周期方法 ---

func _initialize() -> void:
	for round_id: int in range(4):
		for mode: String in [
			"row",
			"page",
			"indexed",
		]:
			var store: GFVersionedDataStore = GFVersionedDataStore.create()
			var report: Dictionary = { "mode": mode, "round": round_id }
			var begin: int = Time.get_ticks_usec()
			var valid: bool = _exercise(
				store,
				mode,
				report
			)
			var start: int = Time.get_ticks_usec()
			store.close()
			report["close_us"] = Time.get_ticks_usec() - start
			if not _drain(store, report) or not valid:
				printerr("Versioned store check failed ", report)
				quit(1)
				return
			report["total_us"] = Time.get_ticks_usec() - begin
			if round_id > 0:
				print(JSON.stringify(report))
	quit()


# --- 私有/辅助方法 ---

## 各组使用同一生成规则，并逐行核对所有字段。
## [br]
## @api private
func _row(index: int) -> Dictionary:
	return {
		"id": index,
		"timestamp": 1700000000,
		"score": index * 7,
		"team": index % 13,
		"active": index % 3 != 0,
		"label": "event_%02d" % (index % 8),
	}


## 时间戳在页内共享，数值列按行交错。索引组另建每页独立的字符串表。
## [br]
## @api private
func _pack(mode: String) -> Array:
	var records: Array = []
	var fields: PackedInt32Array
	var labels: PackedStringArray
	var codes: PackedInt32Array
	var lookup: Dictionary[String, int] = {}
	for index: int in range(_ROWS):
		var row: Dictionary = _row(index)
		if mode == "row":
			records.append(row)
			continue
		if index % _PAGE == 0:
			fields = PackedInt32Array()
			labels = PackedStringArray()
			codes = PackedInt32Array()
			var _allocated: int = fields.resize(_PAGE * 4)
			lookup.clear()
			records.append(
				{
					"timestamp": row.timestamp,
					"fields": fields,
					"labels": labels,
					"codes": codes,
				}
			)
		var label: String = row.label
		var base: int = (index % _PAGE) * 4
		fields[base] = index
		fields[base + 1] = row.score
		fields[base + 2] = row.team
		fields[base + 3] = 1 if row.active else 0
		if mode == "page":
			var _stored: bool = labels.append(label)
			continue
		if not lookup.has(label):
			lookup[label] = labels.size()
			var _interned: bool = labels.append(label)
		var _indexed: bool = codes.append(lookup[label])
	return records


## 通过公开读接口取得可独立修改的副本。
## [br]
## @api private
func _copy(version: GFDataVersion, position: int) -> Dictionary:
	var snapshot: GFDataSnapshot = version.read_record(position)
	if snapshot == null:
		return {}
	var result: Dictionary = snapshot.copy_value()
	return result.value if result.ok else {}


## 按声明的布局检查每页，避免用编码结果反推实验分组。
## [br]
## @api private
func _matches_page(mode: String, record: Dictionary) -> bool:
	# 对照实验只允许声明的四列，避免同时保留另一种编码的载荷。
	if not (
		record.size() == 4
		and record.get("fields") is PackedInt32Array
		and record.get("labels") is PackedStringArray
		and record.get("codes") is PackedInt32Array
		and record.get("timestamp") is int
	):
		return false
	var fields: PackedInt32Array = record.fields
	var labels: PackedStringArray = record.labels
	var codes: PackedInt32Array = record.codes
	if fields.size() != _PAGE * 4:
		return false
	if mode == "page":
		return labels.size() == _PAGE and codes.is_empty()
	if mode != "indexed" or codes.size() != _PAGE or labels.size() != 8:
		return false
	for code: int in codes:
		if code < 0 or code >= labels.size():
			return false
	return true


## 每条记录各调用一次 read_record 和 copy_value。再校验行号、顺序、类型和内容。
## [br]
## @api private
func _verify(
	version: GFDataVersion,
	mode: String,
	edited: bool
) -> bool:
	var width: int = 1 if mode == "row" else _PAGE
	if version.get_record_count() * width != _ROWS:
		return false
	for position: int in range(version.get_record_count()):
		var record: Dictionary = _copy(version, position)
		if record.is_empty() or (mode != "row" and not _matches_page(mode, record)):
			return false
		for offset: int in range(width):
			var index: int = position * width + offset
			var expected: Dictionary = _row(index)
			if edited and index == _EDIT:
				expected.score = -1
			var actual: Dictionary = record
			if width > 1:
				var fields: PackedInt32Array = record.fields
				var labels: PackedStringArray = record.labels
				var codes: PackedInt32Array = record.codes
				var base: int = offset * 4
				actual = {
					"id": fields[base],
					"timestamp": record.timestamp,
					"score": fields[base + 1],
					"team": fields[base + 2],
					"active": fields[base + 3] != 0,
					"label": labels[offset if mode == "page" else codes[offset]],
				}
			if actual != expected:
				return false
	return true


## 持有旧版本时修改一行。计时包含受影响记录的读取、复制、修改和提交。
## [br]
## @api private
func _replace(
	store: GFVersionedDataStore,
	old: GFDataVersion,
	width: int
) -> bool:
	var position: int = floori(float(_EDIT) / width)
	var replacement: Dictionary = _copy(old, position)
	if replacement.is_empty():
		return false
	if width == 1:
		replacement.score = -1
	else:
		var fields: PackedInt32Array = replacement.fields
		fields[(_EDIT % width) * 4 + 1] = -1
	var result: Dictionary = store.commit(
		{ position: replacement },
		[],
		old.get_revision()
	)
	return result.ok


## 确认新版本只改变指定行，清空后旧读者仍可逐项读回原序列。
## [br]
## @api private
func _exercise(
	store: GFVersionedDataStore,
	mode: String,
	report: Dictionary
) -> bool:
	var width: int = 1 if mode == "row" else _PAGE
	var start: int = Time.get_ticks_usec()
	var input: Array = _pack(mode)
	report["pack_us"] = Time.get_ticks_usec() - start
	report["records"] = input.size()
	start = Time.get_ticks_usec()
	var written: Dictionary = store.commit({}, input)
	report["commit_us"] = Time.get_ticks_usec() - start
	input.clear()
	if not written.ok:
		report["error"] = written.error_kind
		return false
	var old: GFDataVersion = store.acquire_snapshot()
	if old == null:
		return false
	start = Time.get_ticks_usec()
	var replaced: bool = _replace(
		store,
		old,
		width
	)
	report["replace_us"] = Time.get_ticks_usec() - start
	var held: Dictionary = store.get_statistics()
	report["peak_bytes"] = held.peak_bytes
	report["held_bytes"] = held.charged_bytes
	var current: GFDataVersion = store.acquire_snapshot()
	if current == null:
		old.release()
		return false
	var valid: bool = replaced and _verify(
		current,
		mode,
		true
	)
	current.release()
	start = Time.get_ticks_usec()
	var cleared: Dictionary = store.clear()
	report["clear_us"] = Time.get_ticks_usec() - start
	start = Time.get_ticks_usec()
	valid = (
		valid
		and cleared.ok
		and _verify(
			old,
			mode,
			false
		)
	)
	report["read_check_us"] = Time.get_ticks_usec() - start
	start = Time.get_ticks_usec()
	old.release()
	report["release_us"] = Time.get_ticks_usec() - start
	return valid


## 离线连续推进以测量总量。交互式项目可按帧调度同一个存储。
## [br]
## @api private
func _drain(store: GFVersionedDataStore, report: Dictionary) -> bool:
	var total: int = 0
	var longest: int = 0
	var calls: int = 0
	var stats: Dictionary = store.get_statistics()
	while stats.pending_nodes > 0:
		var start: int = Time.get_ticks_usec()
		var freed: int = store.collect_garbage(64)
		var elapsed: int = Time.get_ticks_usec() - start
		if freed < 1 or freed > 64:
			return false
		total += elapsed
		longest = maxi(longest, elapsed)
		calls += 1
		stats = store.get_statistics()
	report["gc_calls"] = calls
	report["gc_max_us"] = longest
	report["gc_total_us"] = total
	return (
		stats.pending_nodes == 0
		and stats.nodes == 0
		and stats.readers == 0
		and stats.charged_bytes == 0
	)
