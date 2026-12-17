## GFPointGridIndex2D: 为两列有符号 32 位整数坐标同步建立规则网格，查询闭区间覆盖的原行号。
## [br]
## 只生成候选。坐标、索引成员或原行号映射变化时应重建或清除。仅业务资格变化时可复用索引，调用方按最新资格精确过滤。单实例串行使用，不持有输入列。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 13.0.0
class_name GFPointGridIndex2D
extends RefCounted


# --- 常量 ---

## 默认索引数值载荷上限，包含重建所需的行格号暂存列。
## [br]
## @api public
## [br]
## @since 13.0.0
const DEFAULT_INDEX_BYTES: int = 32 * 1024 * 1024

## 索引不可用或输出容量不足时建议直接扫描原列。
## [br]
## @api public
## [br]
## @since 13.0.0
const SCAN_REQUIRED: int = -1

## 查询半径无效。
## [br]
## @api public
## [br]
## @since 13.0.0
const INVALID_QUERY: int = -2


# --- 私有变量 ---

## 每格在行号列中的起点，末项为总行数。
## [br]
## @api private
var _starts: PackedInt32Array = PackedInt32Array()

## 按格号及原行号升序排列的行号。
## [br]
## @api private
var _rows: PackedInt32Array = PackedInt32Array()

## 重建时复用的原行到格号映射。
## [br]
## @api private
var _cells: PackedInt32Array = PackedInt32Array()

## 覆盖最小 X 的格子的左边界，可能超出 int32。
## [br]
## @api private
var _origin_x: int = 0

## 覆盖最小 Y 的格子的上边界，可能超出 int32。
## [br]
## @api private
var _origin_y: int = 0

## 网格列数。
## [br]
## @api private
var _width: int = 0

## 网格行数。
## [br]
## @api private
var _height: int = 0

## 有效格边长，零表示当前不可查询。
## [br]
## @api private
var _size: int = 0


# --- 公共方法 ---

## 清除索引和暂存列。之后查询返回 SCAN_REQUIRED，直到下次重建成功。
## [br]
## @api public
## [br]
## @since 13.0.0
func clear() -> void:
	_size = 0
	_starts.clear()
	_rows.clear()
	_cells.clear()


## 批量重建。开始时旧索引立即失效，失败后不会返回旧行号。空列可成功建表。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param xs: 按原行号排列的 X 坐标。
## [br]
## @param ys: 同长度同顺序的 Y 坐标。
## [br]
## @param cell_size: 正整数格边长，格线以世界坐标零点为基准。
## [br]
## @param max_index_bytes: 索引与暂存列的数值载荷上限，不含输入、调用方输出和分配器开销。
## [br]
## @return OK 表示已建表，参数错误返回 ERR_INVALID_PARAMETER，跨度或载荷超限返回 ERR_OUT_OF_MEMORY，调用方可直接扫描。
func rebuild(
	xs: PackedInt32Array,
	ys: PackedInt32Array,
	cell_size: int,
	max_index_bytes: int = DEFAULT_INDEX_BYTES
) -> Error:
	_size = 0
	var count: int = xs.size()
	if (
		count != ys.size()
		or cell_size <= 0
		or max_index_bytes < 0
	):
		clear()
		return ERR_INVALID_PARAMETER
	# int32 坐标在更大的格边长下也只会落入 -1 和 0 两格。
	var size: int = mini(cell_size, 2_147_483_648)
	if count == 0:
		clear()
		_size = size
		return OK
	if count > 2_147_483_647 or count * 8 + 8 > max_index_bytes:
		clear()
		return ERR_OUT_OF_MEMORY

	var min_x: int = xs[0]
	var max_x: int = min_x
	var min_y: int = ys[0]
	var max_y: int = min_y
	for row: int in range(1, count):
		var x: int = xs[row]
		var y: int = ys[row]
		min_x = mini(min_x, x)
		max_x = maxi(max_x, x)
		min_y = mini(min_y, y)
		max_y = maxi(max_y, y)
	_origin_x = _cell_origin(min_x, size)
	_origin_y = _cell_origin(min_y, size)
	@warning_ignore("integer_division")
	_width = (max_x - _origin_x) / size + 1
	@warning_ignore("integer_division")
	_height = (max_y - _origin_y) / size + 1
	# 极端跨度的面积可超过 int64。先除后比，给前缀和末项预留一格。
	var max_cells: int = mini(
		((max_index_bytes - count * 8) >> 2) - 1,
		2_147_483_646
	)
	@warning_ignore("integer_division")
	if _width > max_cells / _height:
		clear()
		return ERR_OUT_OF_MEMORY
	var area: int = _width * _height
	if not _prepare_buffers(count, area):
		clear()
		return ERR_OUT_OF_MEMORY
	for row: int in count:
		@warning_ignore("integer_division")
		var column: int = (xs[row] - _origin_x) / size
		@warning_ignore("integer_division")
		var cell: int = (ys[row] - _origin_y) / size * _width + column
		_cells[row] = cell
		_starts[cell] += 1
	var end: int = 0
	for cell: int in area:
		end += _starts[cell]
		_starts[cell] = end
	_starts[area] = count
	# 逆序填写，每格的结束位置递减为起点，同格保持原行号升序。
	for row: int in range(
		count - 1,
		-1,
		-1
	):
		var cell: int = _cells[row]
		_starts[cell] -= 1
		_rows[_starts[cell]] = row
	_size = size
	return OK


## 查询覆盖格内的候选数，不枚举行号。项目可先按实际数量决定是否直接扫描。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param center: 整数查询中心。
## [br]
## @param radius: 非负半径，两轴都包含两侧端点。
## [br]
## @return 候选数、SCAN_REQUIRED 或 INVALID_QUERY。
func count_candidates(center: Vector2i, radius: int) -> int:
	if radius < 0:
		return INVALID_QUERY
	if _size == 0:
		return SCAN_REQUIRED
	return _count(_region(center, radius))


## 按格 Y、格 X、原行号升序写入候选。只写返回数量对应的前缀，尾部不变。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param center: 整数查询中心。
## [br]
## @param radius: 非负半径。按闭区间外接方框覆盖的格取候选，精确距离由调用方复核。
## [br]
## @param output: 调用方预分配的行号缓冲，不能与仍需使用的坐标列共用。长度也是本次可接受的候选上限。
## [br]
## @return 成功返回写入数。容量不足或无有效索引返回 SCAN_REQUIRED，负半径返回 INVALID_QUERY。负值时不写入。
func query_into(
	center: Vector2i,
	radius: int,
	output: PackedInt32Array
) -> int:
	if radius < 0:
		return INVALID_QUERY
	if _size == 0:
		return SCAN_REQUIRED
	var region: Rect2i = _region(center, radius)
	var count: int = _count(region)
	if count > output.size():
		return SCAN_REQUIRED
	if count == 0:
		return 0
	var cell: int = region.position.y * _width + region.position.x
	if region.size.x == _width:
		var start: int = _starts[cell]
		for offset: int in count:
			output[offset] = _rows[start + offset]
		return count
	var written: int = 0
	for _line: int in region.size.y:
		var begin: int = _starts[cell]
		var end: int = _starts[cell + region.size.x]
		for index: int in range(begin, end):
			output[written] = _rows[index]
			written += 1
		cell += _width
	return written


## 获取当前索引及重建暂存列的数值载荷字节数。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 三个 PackedInt32Array 的逻辑字节总数。
func get_index_bytes() -> int:
	return (_rows.size() + _cells.size() + _starts.size()) * 4


# --- 私有/辅助方法 ---

## 先收缩后扩展，尺寸不变时复用全部缓冲。
## [br]
## @api private
func _prepare_buffers(count: int, area: int) -> bool:
	if _starts.size() > area + 1:
		_starts.clear()
	if _rows.size() != count:
		if _rows.resize(count) != OK or _cells.resize(count) != OK:
			return false
	if _starts.size() != area + 1 and _starts.resize(area + 1) != OK:
		return false
	_starts.fill(0)
	return true


## 只对裁剪后的非负偏移执行整除。世界坐标的加减使用 int64。
## [br]
## @api private
func _region(center: Vector2i, radius: int) -> Rect2i:
	if _rows.is_empty():
		return Rect2i()
	var reach: int = mini(radius, 4_294_967_295)
	var x: int = center.x - _origin_x
	var y: int = center.y - _origin_y
	if (
		x + reach < 0
		or y + reach < 0
		or x - reach >= _width * _size
		or y - reach >= _height * _size
	):
		return Rect2i()
	@warning_ignore("integer_division")
	var left: int = maxi(
		0,
		x - reach
	) / _size
	@warning_ignore("integer_division")
	var top: int = maxi(
		0,
		y - reach
	) / _size
	@warning_ignore("integer_division")
	var right: int = mini(
		_width - 1,
		(x + reach) / _size
	)
	@warning_ignore("integer_division")
	var bottom: int = mini(
		_height - 1,
		(y + reach) / _size
	)
	return Rect2i(
		left,
		top,
		right - left + 1,
		bottom - top + 1
	)


## 每行覆盖连续区间，利用前缀和直接统计，不按包围盒面积估计。
## [br]
## @api private
func _count(region: Rect2i) -> int:
	if region.size.y == 0:
		return 0
	var cell: int = region.position.y * _width + region.position.x
	if region.size.x == _width:
		return _starts[cell + region.size.y * _width] - _starts[cell]
	var count: int = 0
	for _line: int in region.size.y:
		count += _starts[cell + region.size.x] - _starts[cell]
		cell += _width
	return count


## 负余数向前一格修正，避免浮点精度损失。
## [br]
## @api private
static func _cell_origin(value: int, size: int) -> int:
	var remainder: int = value % size
	return value - remainder - (size if remainder < 0 else 0)
