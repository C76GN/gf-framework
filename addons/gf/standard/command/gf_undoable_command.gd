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

## 常驻预算不受时钟或取消令牌影响，预检与写入使用同一组限制。
## [br]
## @api private
const _SNAPSHOT_LIMITS: Dictionary = {
	"max_depth": _MAX_SNAPSHOT_DEPTH,
	"max_items": _MAX_SNAPSHOT_ITEMS,
	"max_estimated_bytes": MAX_SNAPSHOT_BYTES,
	"max_identity_checks": 4_194_304,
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
## @schema data: Acyclic pure data, at most 128 levels, 100000 visits, 4194304 identity comparisons and MAX_SNAPSHOT_BYTES estimated bytes.
## [br]
## @return 首次失败的类型与路径。失败计量只包含已处理部分，observed 表示触发限制的下界。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
static func check_snapshot(data: Variant) -> Dictionary:
	return _VALUE_CAPTURE.capture_storage(
		data,
		_SNAPSHOT_LIMITS,
		true
	)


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
## @return 仅当 ok 为 true 时完成替换。返回的计量不持有输入或快照。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
func try_set_snapshot(data: Variant) -> Dictionary:
	var report: Dictionary = _VALUE_CAPTURE.capture_storage(
		data,
		_SNAPSHOT_LIMITS,
		false
	)
	if report["ok"]:
		_snapshot = report["value"]
		_snapshot_depth = report["maximum_depth"]
		_snapshot_links = report["links"]
	var _links_removed: bool = report.erase("links")
	var _removed: bool = report.erase("value")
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
