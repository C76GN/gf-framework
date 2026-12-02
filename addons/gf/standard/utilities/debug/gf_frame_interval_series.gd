## GFFrameIntervalSeries: 按采样顺序保存定长的正整数微秒帧间隔，按需统计分位数和连续慢帧窗口。
## 调用方选定时钟、采样边界和预算，并在同一线程串行记录与读取。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since unreleased
class_name GFFrameIntervalSeries
extends RefCounted


# --- 枚举 ---

## 归档行的连续性标志，由采样时钟的所有者生成。跳过的行也会切断窗口。
## [br]
## @api public
## [br]
## @since unreleased
enum Boundary {
	## 本行接续上一有效间隔所在的连续段。
	CONTINUE,
	## 在本行之前切断连续性；有效间隔从本行开始一个新段。
	START,
	## 跳过本行并切断连续性，下一有效行开始新段。跳过的行不计为非法间隔。
	SKIP,
}


# --- 常量 ---

## 可配置的最大保留间隔数，限制环形缓冲和摘要临时数组的大小。
## [br]
## @api public
## [br]
## @since unreleased
const MAX_CAPACITY: int = 65536

## 累计计数饱和值与微秒总和的表示上限。
## [br]
## @api private
const _MAX_I64: int = 9223372036854775807


# --- 私有变量 ---

## 固定容量的间隔缓冲，只有从 _head 开始的 _count 个槽有效。
## [br]
## @api private
var _intervals: PackedInt64Array = PackedInt64Array()

## 对应间隔开始新连续段时为 1，窗口不能向它之前延伸。
## [br]
## @api private
var _segment_starts: PackedByteArray = PackedByteArray()

## 最旧保留间隔的物理下标。
## [br]
## @api private
var _head: int = 0

## 当前保留的有效间隔数。
## [br]
## @api private
var _count: int = 0

## 下一次成功写入是否开启新连续段。
## [br]
## @api private
var _starts_next: bool = true

## 累计被新间隔覆盖的有效样本数。
## [br]
## @api private
var _evicted_count: int = 0

## 调用方在断点处明确报告的累计缺失间隔数。
## [br]
## @api private
var _missing_count: int = 0

## 累计拒绝的非正间隔数。
## [br]
## @api private
var _rejected_count: int = 0


# --- 公共方法 ---

## 创建固定容量序列并一次分配记录空间。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param capacity: 保留的间隔数，取值 1 至 MAX_CAPACITY。
## [br]
## @return: 可记录的空序列。容量无效或分配失败时返回 null。
static func create(capacity: int) -> GFFrameIntervalSeries:
	if capacity < 1 or capacity > MAX_CAPACITY:
		return null
	var series: GFFrameIntervalSeries = GFFrameIntervalSeries.new()
	if series._intervals.resize(capacity) != OK or series._segment_starts.resize(capacity) != OK:
		return null
	return series


## 同步汇总已采集的整数间隔。排序使用独立工作列，输入始终归调用方所有。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param intervals_us: 按采样顺序排列的微秒间隔，最多 MAX_CAPACITY 行。非正数计为拒绝并切断窗口。
## [br]
## @param boundaries: 每行一个 Boundary。START 在本行前切段。SKIP 跳过本行并切段，跳过行不计为拒绝。
## [br]
## @param window_frames: 最慢连续窗口的正整数帧数。
## [br]
## @param budget_us: 非负微秒预算。
## [br]
## @param known_missing: 调用方根据时钟和帧编号确定的漏采总数，须非负。暂停和跳过本身不推算漏采数。
## [br]
## @param include_window_rows: 在成功摘要中包含最慢完整窗口相对于输入列从零开始的首尾行号，两端均包含。并列时取最早窗口。
## [br]
## @return: 与 summarize 相同的摘要。capacity 为原始行数与 1 的较大者，evicted_count 为零。
## [br]
## @schema return: Dictionary。成功字段见 summarize。include_window_rows 为 true 时另含 max_window_start_row、max_window_end_row，均为 int，无完整窗口时均为 null。失败含 ok=false 和 error。长度、标记或漏采总数无效为 invalid_archive，查询无效为 invalid_query，工作列分配失败为 allocation_failed，总微秒溢出为 duration_overflow。
static func summarize_archived(
	intervals_us: PackedInt64Array,
	boundaries: PackedByteArray,
	window_frames: int,
	budget_us: int,
	known_missing: int = 0,
	include_window_rows: bool = false
) -> Dictionary:
	if (
		intervals_us.size() != boundaries.size()
		or intervals_us.size() > MAX_CAPACITY
		or known_missing < 0
	):
		return { "ok": false, "error": &"invalid_archive" }
	return _summarize_columns(
		intervals_us,
		boundaries,
		0,
		intervals_us.size(),
		window_frames,
		budget_us,
		0,
		known_missing,
		0,
		include_window_rows
	)


## 记录一段相邻采样边界之间的耗时。写满后覆盖最旧项。非正间隔会计入拒绝数并切断连续性。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param interval_us: 同一单调时钟测得的正整数微秒差值。
## [br]
## @return: 记录成功返回 true。未创建缓冲或间隔无效返回 false。
func record_interval_us(interval_us: int) -> bool:
	var capacity: int = _intervals.size()
	if capacity == 0:
		return false
	if interval_us <= 0:
		_rejected_count = _saturating_add(_rejected_count, 1)
		_starts_next = true
		return false
	var slot: int = (_head + _count) % capacity
	if _count == capacity:
		_head = (_head + 1) % capacity
		_evicted_count = _saturating_add(_evicted_count, 1)
	else:
		_count += 1
	_intervals[slot] = interval_us
	_segment_starts[slot] = int(_starts_next)
	_starts_next = false
	return true


## 在暂停、采样源切换或漏采时开始新的连续段。旧样本继续参与分位数统计。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param known_missing: 已知漏采的间隔数。未知数量或主动暂停传 0，负数无效。
## [br]
## @return: 接受断点返回 true。未创建缓冲或参数无效返回 false 并保留原状态。
func break_continuity(known_missing: int = 0) -> bool:
	if _intervals.is_empty() or known_missing < 0:
		return false
	_missing_count = _saturating_add(_missing_count, known_missing)
	_starts_next = true
	return true


## 按最近秩统计保留样本的 P95 与 P99，并扫描各连续段中耗时最大的完整窗口。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param window_frames: 一个完整窗口所需的相邻间隔数，必须为正数。
## [br]
## @param budget_us: 非负微秒预算，仅严格超过预算的间隔计入 over_budget_count。
## [br]
## @return: 以微秒为单位的独立摘要。空序列的分位数和均值、没有完整窗口时的窗口耗时均为 null。
## [br]
## @schema return: Dictionary。成功含 ok=true、capacity、sample_count、total_us、mean_us、p95_us、p99_us、over_budget_count、max_window_us，以及饱和于 int64 最大值的累计 evicted_count、missing_count、rejected_count。失败仅含 ok=false 和 error，值为 unprepared、invalid_query、allocation_failed 或 duration_overflow。
func summarize(window_frames: int, budget_us: int) -> Dictionary:
	if _intervals.is_empty():
		return { "ok": false, "error": &"unprepared" }
	return _summarize_columns(
		_intervals,
		_segment_starts,
		_head,
		_count,
		window_frames,
		budget_us,
		_evicted_count,
		_missing_count,
		_rejected_count,
		false
	)


# --- 私有/辅助方法 ---

## 环形序列及归档共用一次扫描。排序前工作列按时间存放有效间隔，可直接移出窗口的最旧值。
## [br]
## @api private
static func _summarize_columns(
	intervals: PackedInt64Array,
	boundaries: PackedByteArray,
	head: int,
	count: int,
	window_frames: int,
	budget_us: int,
	evicted: int,
	missing: int,
	rejected: int,
	include_window_rows: bool
) -> Dictionary:
	if window_frames <= 0 or budget_us < 0:
		return { "ok": false, "error": &"invalid_query" }
	var sorted: PackedInt64Array = PackedInt64Array()
	if sorted.resize(count) != OK:
		return { "ok": false, "error": &"allocation_failed" }
	var capacity: int = maxi(
		1,
		intervals.size()
	)
	var valid: int = 0
	var total_us: int = 0
	var over_budget_count: int = 0
	var window_us: int = 0
	var window_count: int = 0
	var max_window_us: int = 0
	var max_window_end_row: int = -1
	for index: int in range(count):
		var slot: int = (head + index) % capacity
		var marker: int = boundaries[slot]
		var interval: int = intervals[slot]
		if marker != Boundary.CONTINUE or interval <= 0:
			window_count = 0
			window_us = 0
			if marker > Boundary.SKIP:
				return { "ok": false, "error": &"invalid_archive" }
			if marker == Boundary.SKIP:
				continue
			if interval <= 0:
				rejected = _saturating_add(rejected, 1)
				continue
		if total_us > _MAX_I64 - interval:
			return { "ok": false, "error": &"duration_overflow" }
		total_us += interval
		over_budget_count += int(interval > budget_us)
		if window_count == window_frames:
			window_us -= sorted[valid - window_frames]
		else:
			window_count += 1
		sorted[valid] = interval
		valid += 1
		window_us += interval
		if window_count == window_frames and window_us > max_window_us:
			max_window_us = window_us
			max_window_end_row = index
	if valid < count and sorted.resize(valid) != OK:
		return { "ok": false, "error": &"allocation_failed" }
	sorted.sort()
	var mean_us: Variant = null
	var complete_window_us: Variant = null
	if valid > 0:
		mean_us = float(total_us) / valid
	if max_window_us > 0:
		complete_window_us = max_window_us
	var report: Dictionary = {
		"ok": true,
		"capacity": capacity,
		"sample_count": valid,
		"total_us": total_us,
		"mean_us": mean_us,
		"p95_us": _nearest_rank(sorted, 95),
		"p99_us": _nearest_rank(sorted, 99),
		"over_budget_count": over_budget_count,
		"max_window_us": complete_window_us,
		"evicted_count": evicted,
		"missing_count": missing,
		"rejected_count": rejected,
	}
	if include_window_rows:
		if max_window_end_row >= 0:
			report["max_window_start_row"] = max_window_end_row - window_frames + 1
			report["max_window_end_row"] = max_window_end_row
		else:
			report["max_window_start_row"] = null
			report["max_window_end_row"] = null
	return report


## 从已排序的副本取 ceil(p*n/100) 的一基秩。容量上限保证索引乘法可表示。
## [br]
## @api private
static func _nearest_rank(sorted: PackedInt64Array, percentile: int) -> Variant:
	if sorted.is_empty():
		return null
	@warning_ignore("integer_division")
	var index: int = (percentile * sorted.size() + 99) / 100 - 1
	return sorted[index]


## 诊断计数饱和后仍可继续记录样本和划分连续段。
## [br]
## @api private
static func _saturating_add(current: int, increment: int) -> int:
	return current + mini(
		increment,
		_MAX_I64 - current
	)
