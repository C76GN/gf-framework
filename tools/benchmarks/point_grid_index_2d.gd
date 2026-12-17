# 首次检出后先在仓库根目录运行 godot --headless --import。
# godot --headless --script res://tools/benchmarks/point_grid_index_2d.gd
# 比较固定种子的两种分布。计时包含同步重建和八次查询，不作为 CI 性能阈值。
extends SceneTree


# --- 常量 ---

## 每批原行数。
## [br]
## @api private
const _ROWS: int = 100000

## 每批使用前八行作为查询中心。
## [br]
## @api private
const _QUERIES: int = 8

## 精确复核使用闭圆。
## [br]
## @api private
const _RADIUS: int = 240000

## 两轴的格边长相同。
## [br]
## @api private
const _CELL_SIZE: int = 128000


# --- 私有变量 ---

## X 坐标列。
## [br]
## @api private
var _xs: PackedInt32Array = PackedInt32Array()

## Y 坐标列。
## [br]
## @api private
var _ys: PackedInt32Array = PackedInt32Array()

## 预分配一次的候选行号输出。
## [br]
## @api private
var _rows: PackedInt32Array = PackedInt32Array()

## 反复重建的索引。
## [br]
## @api private
var _grid: GFPointGridIndex2D = GFPointGridIndex2D.new()


# --- Godot 生命周期方法 ---

func _initialize() -> void:
	var _x_allocated: int = _xs.resize(_ROWS)
	var _y_allocated: int = _ys.resize(_ROWS)
	var _output_allocated: int = _rows.resize(_ROWS)
	for clustered: bool in [false, true]:
		if not _measure(clustered):
			printerr("Point grid build or linear comparison failed.")
			quit(1)
			return
	quit()


# --- 私有/辅助方法 ---

## 首轮预热，然后统计七轮的中位耗时。半数阈值只用于本实验的回退组。
## [br]
## @api private
func _measure(clustered: bool) -> bool:
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.seed = 351
	var low: int = 2000000 if clustered else 0
	var high: int = 2144999 if clustered else 4095999
	for row: int in _ROWS:
		_xs[row] = random.randi_range(low, high)
		_ys[row] = random.randi_range(low, high)
	if clustered:
		_xs[_ROWS - 1] = 0
		_ys[_ROWS - 1] = 0
	_grid.clear()
	var centers: Array[Vector2i] = []
	var hits: PackedInt32Array = PackedInt32Array()
	var counts: PackedInt32Array = PackedInt32Array()
	for i: int in _QUERIES:
		centers.append(
			Vector2i(
				_xs[i],
				_ys[i]
			)
		)
		var _hit_added: bool = hits.append(0)
		var _count_added: bool = counts.append(0)
	var linear: Array[int] = []
	var build: Array[int] = []
	var indexed: Array[int] = []
	var adaptive: Array[int] = []
	for sample: int in 8:
		var start: int = Time.get_ticks_usec()
		for i: int in _QUERIES:
			hits[i] = _filter(
				centers[i],
				-1
			)
		var before_build: int = Time.get_ticks_usec()
		if _grid.rebuild(
			_xs,
			_ys,
			_CELL_SIZE
		) != OK:
			return false
		var after_build: int = Time.get_ticks_usec()
		for i: int in _QUERIES:
			var count: int = _grid.query_into(
				centers[i],
				_RADIUS,
				_rows
			)
			if count < 0 or _filter(
				centers[i],
				count
			) != hits[i]:
				return false
			counts[i] = count
		var after_queries: int = Time.get_ticks_usec()
		for i: int in _QUERIES:
			var count: int = _grid.count_candidates(
				centers[i],
				_RADIUS
			)
			if count != counts[i]:
				return false
			var limit: int = -1
			if count * 2 <= _ROWS:
				limit = _grid.query_into(
					centers[i],
					_RADIUS,
					_rows
				)
			if _filter(
				centers[i],
				limit
			) != hits[i]:
				return false
		var finish: int = Time.get_ticks_usec()
		if sample > 0:
			linear.append(before_build - start)
			build.append(after_build - before_build)
			indexed.append(after_queries - before_build)
			adaptive.append(after_build - before_build + finish - after_queries)
	linear.sort()
	build.sort()
	indexed.sort()
	adaptive.sort()
	print(
		"clustered=",
		clustered,
		" candidates=",
		counts,
		" hits=",
		hits,
		" index_bytes=",
		_grid.get_index_bytes()
	)
	print(
		"median_us linear=",
		linear[3],
		" build=",
		build[3],
		" indexed_total=",
		indexed[3],
		" adaptive_total=",
		adaptive[3]
	)
	return true


## 两组使用完全相同的距离条件。负数量表示对原列线性扫描。
## [br]
## @api private
func _filter(center: Vector2i, count: int) -> int:
	var hits: int = 0
	var limit: int = _ROWS if count < 0 else count
	for i: int in limit:
		var row: int = i if count < 0 else _rows[i]
		var dx: int = _xs[row] - center.x
		var dy: int = _ys[row] - center.y
		if dx * dx + dy * dy <= _RADIUS * _RADIUS:
			hits += 1
	return hits
