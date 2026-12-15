## GFUndoableCommand: 可撤销命令的抽象基类。
##
## 继承自 GFCommand，在标准命令的基础上新增撤销能力。
## 子类须在 execute() 执行前通过 try_set_snapshot() 保存当前状态快照，
## 并在 undo() 中借助 get_snapshot() 取回快照以还原数据，
## 从而支持编辑器操作、运行时流程回放和项目自定义撤销功能。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since 3.17.0
class_name GFUndoableCommand
extends GFCommand


# --- 常量 ---

## 与内核纯数据捕获共享遍历和类型检查。
## [br]
## @api private
const _VALUE_CAPTURE = preload("res://addons/gf/kernel/core/gf_data_value_capture.gd")

## 快照容器递归校验允许的最大深度；超过此值的值会被拒绝。
## [br]
## @api private
const _MAX_SNAPSHOT_DEPTH: int = 128

## 单次快照校验允许访问的最大 Variant 项数，容器中的键和值也分别计数。
## [br]
## @api private
const _MAX_SNAPSHOT_ITEMS: int = 100_000

## 单个命令快照允许的最大保守内存成本估算，单位字节。
##
## [br]
## 估算覆盖容器节点、String/StringName/NodePath 和全部 PackedArray 载荷，
## 防止少量超大 Variant 绕过节点预算。
## [br]
## @api public
## [br]
## @since 11.0.0
const MAX_SNAPSHOT_BYTES: int = 16 * 1024 * 1024

## 独立预检与写入共用数据限制，执行预算由写入方单独提供。
## [br]
## @api private
const _SNAPSHOT_LIMITS: Dictionary = {
	"max_depth": _MAX_SNAPSHOT_DEPTH,
	"max_items": _MAX_SNAPSHOT_ITEMS,
	"max_estimated_bytes": MAX_SNAPSHOT_BYTES,
}


# --- 公共变量 ---

## 可选命令标签，供项目历史面板、日志或调试工具显示。默认为空，框架不生成用户可见文案。
## [br]
## @api public
var action_name: String = ""


# --- 私有变量 ---

## 由 try_set_snapshot() 接受并保存的命令状态数据，供 get_snapshot() 在 undo() 时读取。
## [br]
## @api private
var _snapshot: Variant = null

## 与已保存的值一同提交，供读回时选择安全的复制深度。
## [br]
## @api private
var _snapshot_depth: int = 0

## 保存共享引用的序号，读回时不再搜索源容器。
## [br]
## @api private
var _snapshot_links: PackedInt32Array = PackedInt32Array()


# --- 公共方法 ---

## 执行命令逻辑。子类必须重写此方法，并建议在此处先调用 try_set_snapshot()。
## [br]
## @api public
## [br]
## @return 同步命令返回 null；异步命令可返回 Signal 供外部 await。
## [br]
## @schema return: Variant, null or Signal.
func execute() -> Variant:
	return null


## 撤销命令。子类必须重写此方法，使用 get_snapshot() 还原状态。
## [br]
## @api public
## [br]
## @return 同步命令返回 null；异步命令可返回 Signal 供外部 await。
## [br]
## @schema return: Variant, null or Signal.
func undo() -> Variant:
	return null


## 判断 execute() 返回后是否应该写入命令历史。
## [br]
## @api public
## [br]
## @param _execute_result: execute() 的最终返回值。
## [br]
## @return 返回 false 时，GFCommandHistoryUtility 不会记录该命令。
## [br]
## @schema _execute_result: Variant returned by execute().
func should_record(_execute_result: Variant) -> bool:
	return true


## 判断一次 undo() 的终态结果是否成功。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## 该 hook 运行在非重入历史操作内，不得执行、记录、清空、调整容量或恢复历史。
## [br]
## @param _undo_result: 同步返回值，或异步完成 Signal 的规范化 payload；异步最多捕获 16 个参数。
## [br]
## @return 返回 false 时，GFCommandHistoryUtility 会保留原撤销栈位置并报告失败。
## [br]
## @schema _undo_result: Direct undo() result, null for a no-argument completion Signal, one emitted value, or an Array containing the first 2 to 16 emitted values.
func is_undo_successful(_undo_result: Variant) -> bool:
	return true


## 判断一次重做 execute() 的终态结果是否成功。
## [br]
## @api public
## [br]
## @since 10.0.0
## [br]
## 该 hook 运行在非重入历史操作内，不得执行、记录、清空、调整容量或恢复历史。
## [br]
## @param _execute_result: 同步返回值，或异步完成 Signal 的规范化 payload；异步最多捕获 16 个参数。
## [br]
## @return 返回 false 时，GFCommandHistoryUtility 会保留原重做栈位置并报告失败。
## [br]
## @schema _execute_result: Direct execute() result, null for a no-argument completion Signal, one emitted value, or an Array containing the first 2 to 16 emitted values.
func is_redo_successful(_execute_result: Variant) -> bool:
	return true


## 只检查候选快照。不生成副本、不输出错误、不修改命令或历史。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param data: 调用期间保持稳定的候选数据。根深度为零，共享子容器按出现次数计算。
## [br]
## @schema data: Acyclic pure data, at most 128 levels, 100000 visits and MAX_SNAPSHOT_BYTES estimated bytes.
## [br]
## @return 首次失败的类型与路径。失败计量只包含已处理部分，observed 表示触发限制的下界。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
static func check_snapshot(data: Variant) -> Dictionary:
	return _VALUE_CAPTURE.check_storage(data, _SNAPSHOT_LIMITS)


## 在修改业务数据前重新验证并按值隔离快照。失败保留原快照，不输出错误。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param data: 调用期间保持稳定的纯数据。拒绝循环、对象类型容器、Object、Callable、Signal 和 RID。
## [br]
## @schema data: Acyclic pure data with shared containers, bounded by the same admission rules as check_snapshot().
## [br]
## @param work_budget: 可选写入执行预算，独立于数据准入。从预检开始检查取消和耗时，累计预检访问、Packed 字符串、索引容器和身份比较。
## [br]
## @return 仅当 ok 为 true 时完成替换。执行中断返回 execution_interrupted。预检被中断时 counts_complete 为 false。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
func try_set_snapshot(data: Variant, work_budget: GFExecutionBudget = null) -> Dictionary:
	var consume_work: Callable = work_budget.consume_steps if work_budget != null else Callable()
	var report: Dictionary = _VALUE_CAPTURE.check_storage(
		data,
		_SNAPSHOT_LIMITS,
		consume_work
	)
	if not report["ok"]:
		return report
	var depth: int = report["maximum_depth"]
	var links: PackedInt32Array = _SnapshotIndex.new(work_budget).build(data)
	if work_budget != null and not work_budget.check():
		return _interrupted(report)
	var captured: Variant = _VALUE_CAPTURE.copy_captured(
		data,
		depth,
		links
	)
	if work_budget != null and not work_budget.check():
		return _interrupted(report)
	_snapshot = captured
	_snapshot_depth = depth
	_snapshot_links = links
	return report


## 获取独立的快照副本。单次读回保留数组、字典及 Packed 数组的共享引用。
## [br]
## @api public
## [br]
## @return 之前保存的快照数据，不存在则返回 null。
## [br]
## @schema return: Variant snapshot value or null.
func get_snapshot() -> Variant:
	return _VALUE_CAPTURE.copy_captured(
		_snapshot,
		_snapshot_depth,
		_snapshot_links
	)


# --- 私有/辅助方法 ---

## 执行预算不会改变已经完成的数据计量，也不提交部分结果。
## [br]
## @api private
func _interrupted(report: Dictionary) -> Dictionary:
	report["ok"] = false
	report["error_kind"] = "execution_interrupted"
	report["error_path"] = "$"
	return report


# --- 内部类 ---

## 只在同一候选组内比较身份。并行数组将原生查找的下标映射到先序序号。
## [br]
## @api private
class _Candidates extends RefCounted:


	# --- 公共变量 ---

	## 存活期仅限一次写入的容器引用。
	## [br]
	## @api framework_internal
	## [br]
	## @schema sources: Array of previously visited containers.
	var sources: Array = []

	## 每个来源首次出现时的序号。
	## [br]
	## @api framework_internal
	var slots: PackedInt32Array = PackedInt32Array()


## 写入才需要引用表。逐层混合直接标量和子容器序号，不对深图做递归散列。
## [br]
## @api private
class _SnapshotIndex extends RefCounted:


	# --- 私有变量 ---

	## 调用方可选的累计执行预算。
	## [br]
	## @api private
	var _budget: GFExecutionBudget

	## 相同指纹只表示需要检查引用身份。
	## [br]
	## @api private
	var _buckets: Dictionary[int, _Candidates] = {}

	## 首次出现记为 -1，后续出现直接指向首次序号。
	## [br]
	## @api private
	var _links: PackedInt32Array = PackedInt32Array()

	## 不含共享引用时直接使用原生复制。
	## [br]
	## @api private
	var _shared: bool = false


	# --- Godot 生命周期方法 ---

	## 独立索引不缓存调用方数据。
	## [br]
	## @api private
	func _init(budget: GFExecutionBudget) -> void:
		_budget = budget


	# --- 框架内部方法 ---

	## 只有通过数据准入且输入稳定时才能建立索引。
	## [br]
	## @api framework_internal
	## [br]
	## @param value: 已校验的候选快照。
	## [br]
	## @schema value: An admitted pure acyclic Variant graph.
	## [br]
	## @return 供保存和读回使用的引用表，无共享时为空。
	func build(value: Variant) -> PackedInt32Array:
		var _root: int = _visit(value)
		return _links if _shared else PackedInt32Array()


	# --- 私有/辅助方法 ---

	## 已完成的子图用唯一序号参与父节点指纹。同值独立容器不会被合并。
	## [br]
	## @api private
	func _visit(value: Variant) -> int:
		var kind: int = typeof(value)
		if (
			kind != TYPE_ARRAY
			and kind != TYPE_DICTIONARY
			and kind < TYPE_PACKED_BYTE_ARRAY
		):
			return hash(value)
		if _budget != null and not _budget.consume_steps():
			return -1
		var slot: int = _links.size()
		var _added: bool = _links.append(-1)
		var fingerprint: int = kind
		if value is Array:
			var items: Array = value
			for child: Variant in items:
				fingerprint = ((fingerprint * 33) ^ _visit(child)) & 0xFFFFFFFF
				if _budget != null and _budget.is_exceeded():
					return -1
		elif value is Dictionary:
			var entries: Dictionary = value
			for key: Variant in entries:
				fingerprint = ((fingerprint * 33) ^ _visit(key)) & 0xFFFFFFFF
				fingerprint = ((fingerprint * 33) ^ _visit(entries[key])) & 0xFFFFFFFF
				if _budget != null and _budget.is_exceeded():
					return -1
		else:
			fingerprint = hash(value)
		if slot == 0:
			return slot
		var bucket: _Candidates = _buckets.get(fingerprint)
		if bucket == null:
			bucket = _Candidates.new()
			_buckets[fingerprint] = bucket
		else:
			var index: int = bucket.sources.find_custom(is_same.bind(value))
			var comparisons: int = index + 1 if index >= 0 else bucket.sources.size()
			if _budget != null and not _budget.consume_steps(comparisons):
				return -1
			if index >= 0:
				_shared = true
				_links[slot] = bucket.slots[index]
				var _resized: int = _links.resize(slot + 1)
				return bucket.slots[index]
		bucket.sources.append(value)
		var _recorded: bool = bucket.slots.append(slot)
		return slot
