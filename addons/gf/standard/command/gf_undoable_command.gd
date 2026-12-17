## GFUndoableCommand: 可撤销命令的抽象基类。
##
## 继承自 GFCommand，在标准命令的基础上新增撤销能力。
## 子类可在修改业务数据前同步或分步保存快照，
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


# --- 信号 ---

## 历史工具仅观察栈顶的撤销资格变化。
## [br]
## @api framework_internal
signal undo_readiness_changed


# --- 常量 ---

## 可暂停的条目复制。
## [br]
## @api private
const _CAPTURE = preload("res://addons/gf/standard/command/gf_undo_snapshot_capture.gd")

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

## 弱引用同时标记尚未就绪的捕获。成功提交或显式接管撤销数据后解除。
## [br]
## @api private
var _pending: WeakRef

## 每次提交替换整个对象，历史可直接保留旧版本，显式 null 也有独立载荷。
## [br]
## @api private
var _snapshot: SnapshotData

## 已发布数据的版本，供分步保存识别命令在栈外被再次写入。
## [br]
## @api private
var _snapshot_revision: int = 0

## 当前条目读作用域，由历史操作持有，跨异步信号保留。
## [br]
## @api private
var _reader: WeakRef

## 所有已保留或暂存的条目共同持有占用状态，最后一条释放后自动失效。
## [br]
## @api private
var _history_owner: WeakRef


# --- 公共方法 ---

## 执行命令逻辑。子类必须重写此方法，并在编辑生效前准备好所需的撤销数据。
## [br]
## @api public
## [br]
## @return 同步命令返回 null；异步命令可返回 Signal 供外部 await。
## [br]
## @schema return: Variant, null or Signal.
func execute() -> Variant:
	return null


## 撤销命令。子类必须重写此方法，使用 get_snapshot() 或命令自有的撤销数据还原状态。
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
## @since 1.14.3
## [br]
## @param _execute_result: 同步返回值，或异步完成 Signal 的规范化载荷，与 is_redo_successful() 相同。
## [br]
## @return 返回 false 时不记录。快照未成功时，返回 true 仍需先调用 mark_custom_undo_ready() 确认替代数据。
## [br]
## @schema _execute_result: Direct execute() result, null for a no-argument completion Signal, one emitted value, or an Array containing the first 2 to 16 emitted values.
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
## @return 返回 false 或新捕获未就绪时保留原重做栈位置。改用自有撤销数据须调用 mark_custom_undo_ready()。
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
## @schema data: Acyclic pure data, at most 128 levels, 100000 visits and MAX_SNAPSHOT_BYTES estimated bytes. Dictionary keys must remain unique and searchable, with at most 50 nested Arrays or Dictionaries per key.
## [br]
## @return 首次失败的类型与路径。失败计量只包含已处理部分，observed 表示触发限制的下界。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
static func check_snapshot(data: Variant) -> Dictionary:
	return _VALUE_CAPTURE.check_storage(data, _SNAPSHOT_LIMITS)


## 限制整次写入的工作量。失败保留旧快照，独立预检可直接调用 check_snapshot()。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param data: 调用期间保持稳定的无环纯数据。
## [br]
## @schema data: Acyclic pure data with shared containers.
## [br]
## @param budget: 必须设置正数的 max_steps 或 max_elapsed_msec，可同时绑定取消令牌。
## [br]
## @return 准入与写入结果，取消或超过执行预算时 error_kind 为 execution_interrupted。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
func try_set_snapshot(data: Variant, budget: GFExecutionBudget) -> Dictionary:
	var operation: GFUndoSnapshotOperation = begin_set_snapshot(
		GFUndoSnapshotSource.take_exclusive(data),
		budget
	)
	operation.run_for_framework(false)
	return operation.get_result()


## 显式允许本次同步写入持续阻塞调用线程，适合离线工具。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param data: 调用期间保持稳定的无环纯数据。
## [br]
## @schema data: Acyclic pure data with shared containers.
## [br]
## @return 完整复制成功后才替换旧快照。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, limit_kind, limit, observed, counts_complete, items, packed_items, estimated_bytes and maximum_depth.
func try_set_snapshot_blocking(data: Variant) -> Dictionary:
	var operation: GFUndoSnapshotOperation = begin_set_snapshot(GFUndoSnapshotSource.take_exclusive(data))
	operation.run_for_framework(true)
	return operation.get_result()


## 发起可分步的捕获，取代此命令尚未完成的请求。调用方在成功后决定何时应用编辑并记录历史。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param source: 一次性独占来源，保护所有嵌套引用。恢复编辑前调用 reclaim()。
## [br]
## @param total_budget: 跨所有推进累计的可选整次预算。
## [br]
## @return 由调用方使用独立预算推进的操作。
func begin_set_snapshot(source: GFUndoSnapshotSource, total_budget: GFExecutionBudget = null) -> GFUndoSnapshotOperation:
	var operation: GFUndoSnapshotOperation = GFUndoSnapshotOperation.new(total_budget)
	var was_ready: bool = _pending == null
	_replace_capture(operation)
	operation.prepare_for_framework(
		source,
		_SNAPSHOT_LIMITS,
		_publish_snapshot,
		_capture_finished
	)
	if was_ready and _pending != null:
		undo_readiness_changed.emit()
	return operation


## 确认命令已准备好自有撤销数据，撤销未完成的捕获并清除旧快照。
## [br]
## 仅在差量或逆操作已能独立撤销本次编辑时调用。已入栈的命令须在请求撤销或重做前准备就绪。
## [br]
## 此方法不会写入历史。should_record() 和 is_redo_successful() 仍可拒绝提交。
## [br]
## 再次请求快照会重新要求捕获成功或显式确认新的自有撤销数据。
## [br]
## @api public
## [br]
## @since 13.0.0
func mark_custom_undo_ready() -> void:
	var was_ready: bool = _pending == null
	_snapshot_revision += 1
	_snapshot = null
	_replace_capture(null)
	if not was_ready:
		undo_readiness_changed.emit()


## 获取独立的快照副本。单次读回保留数组、字典及 Packed 数组的共享引用。
## 撤销、重做和序列化期间读取对应历史条目的载荷，其他时候读取最近提交的快照。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 之前保存的快照数据，不存在则返回 null。
## [br]
## @schema return: Variant snapshot value or null.
func get_snapshot() -> Variant:
	var current: SnapshotData = _read_snapshot()
	if current == null:
		return null
	return _VALUE_CAPTURE.copy_captured(
		current.data,
		current.depth,
		current.links
	)


# --- 框架内部方法 ---

## 历史记录、导入和新执行共用准入。复用要求旧条目和本次提交各有独立载荷。
## [br]
## @api framework_internal
## [br]
## @param cmd: 要发起新执行的命令。
## [br]
## @return 实例尚未占用，或所有条目独立且本次载荷已就绪时为 true。
static func can_submit_for_framework(cmd: GFUndoableCommand) -> bool:
	var owner: HistoryOwnership = cmd._history_owner.get_ref() if cmd._history_owner != null else null
	if owner == null:
		return true
	if (
		not owner.needs_instance
		and cmd._pending == null
		and cmd._snapshot != null
		and not cmd._snapshot.claimed
	):
		return true
	push_error("[GFUndoableCommand][undoable_command.instance_in_history] Reusing this command requires a separate committed snapshot for every entry, including the new one. Prepare it before submission or use a new instance.")
	return false


## 架构的单次发送仍遵循 GFCommand 原有执行资格。
## [br]
## @api framework_internal
## [br]
## @param architecture: 执行架构。
## [br]
## @param lifecycle_serial: 生命周期代次。
## [br]
## @return 可以提交给架构时为 true。
func _gf_begin_execution_scope(architecture: GFArchitecture, lifecycle_serial: int) -> bool:
	return can_submit_for_framework(self) and super._gf_begin_execution_scope(architecture, lifecycle_serial)


## 捕获未成功且未确认自有撤销数据时，拒绝新记录和重做提交。
## [br]
## @api framework_internal
## [br]
## @return 未要求捕获、快照已提交或自有撤销数据已就绪时为 true。
func can_record_snapshot_for_framework() -> bool:
	return snapshot_ready_for_framework(self)


## 提交时只读框架状态，避免调用可重写的方法。
## [br]
## @api framework_internal
## [br]
## @param cmd: 候选命令。
## [br]
## @return 当前没有挂起或失败的捕获时返回 true。
static func snapshot_ready_for_framework(cmd: GFUndoableCommand) -> bool:
	return cmd._pending == null


## 只观察已提交的数据。正在准备的新请求不能改变读取得到的旧快照。
## [br]
## @api framework_internal
## [br]
## @param cmd: 当前保存在栈内的命令。
## [br]
## @return 已提交数据的版本。
static func snapshot_revision_for_framework(cmd: GFUndoableCommand) -> int:
	return cmd._snapshot_revision


## 返回可作为已执行操作撤销依据的快照版本。
## [br]
## @api framework_internal
## [br]
## @param cmd: 对应的历史命令。
## [br]
## @return 未保存快照或改用自定义数据时返回零。
static func committed_snapshot_for_framework(cmd: GFUndoableCommand) -> int:
	return cmd._snapshot_revision if cmd._snapshot != null else 0


## 使用已隔离的快照作为输入，避免在分步历史保存时同步执行 get_snapshot()。
## [br]
## @api framework_internal
## [br]
## @param limits: 历史条目准入限制。
## [br]
## @schema limits: Maximum depth, visits and estimated bytes.
## [br]
## @return 与自定义条目相同的可暂停捕获。
func capture_history_entry_for_framework(limits: Dictionary) -> _CAPTURE:
	var current: SnapshotData = _read_snapshot()
	return _CAPTURE.new(
		{ "snapshot": current.data if current != null else null },
		limits
	)


# --- 私有/辅助方法 ---

## 历史读作用域只改变取值，独立捕获仍发布到命令自身。
## [br]
## @api private
func _read_snapshot() -> SnapshotData:
	var reader: SnapshotRead = _reader.get_ref() if _reader != null else null
	return reader.payload if reader != null else _snapshot


## 状态固定后再通知，监听器重入不改变本次发布的结果。
## [br]
## @api private
func _capture_finished() -> void:
	if _pending == null and _snapshot != null:
		undo_readiness_changed.emit()


## 先撤销旧操作的发布资格，再让其释放捕获状态。
## [br]
## @api private
func _replace_capture(operation: GFUndoSnapshotOperation) -> void:
	var previous: GFUndoSnapshotOperation = _pending.get_ref() if _pending != null else null
	_pending = weakref(operation) if operation != null else null
	if previous != null:
		previous.supersede_for_framework()


## 同一线程同步替换，期间不执行用户回调。
## [br]
## @api private
func _publish_snapshot(operation: GFUndoSnapshotOperation, capture: _CAPTURE) -> bool:
	if _pending == null or _pending.get_ref() != operation:
		return false
	_snapshot_revision += 1
	_snapshot = SnapshotData.new(capture)
	_pending = null
	return true


# --- 内部类 ---

## 已提交的独立捕获。框架只替换引用，不再改写数据和共享关系。
## [br]
## @api framework_internal
class SnapshotData extends RefCounted:


	# --- 公共变量 ---

	## 本次捕获持有的纯数据。
	## [br]
	## @api framework_internal
	## [br]
	## @schema data: Isolated acyclic snapshot graph, including null.
	var data: Variant

	## 复制时使用的最大深度。
	## [br]
	## @api framework_internal
	var depth: int

	## 捕获时记录的共享容器序号。
	## [br]
	## @api framework_internal
	var links: PackedInt32Array

	## 入栈一次后就不能用旧版本证明下一次提交已准备完毕。
	## [br]
	## @api framework_internal
	var claimed: bool = false


	# --- Godot 生命周期方法 ---

	## 保留已完成的捕获结果，不重复复制。
	## [br]
	## @api framework_internal
	## [br]
	## @param capture: 通过全部预算和取消检查的捕获。
	func _init(capture: _CAPTURE) -> void:
		data = capture.result
		depth = capture.report["maximum_depth"]
		links = capture.links


## 有条目依赖实例字段时，该条目只能独占实例。
## [br]
## @api framework_internal
class HistoryOwnership extends RefCounted:


	# --- 公共变量 ---

	## 唯一条目缺少独立载荷时，禁止复用实例。
	## [br]
	## @api framework_internal
	var needs_instance: bool = false


## 操作持有读作用域直到结束。序列化嵌套在异步撤销中时，退出后恢复外层读取。
## [br]
## @api framework_internal
class SnapshotRead extends RefCounted:


	# --- 公共变量 ---

	## 业务回调和序列化读取的条目载荷。
	## [br]
	## @api framework_internal
	var payload: SnapshotData

	## 操作开始时的发布版本，供重做检查是否有新快照。
	## [br]
	## @api framework_internal
	var revision: int

	## 嵌套读取结束后恢复的外层作用域。
	## [br]
	## @api framework_internal
	var previous: WeakRef


	# --- Godot 生命周期方法 ---

	## 为当前命令选择一条历史的读取上下文。
	## [br]
	## @api framework_internal
	## [br]
	## @param cmd: 回调接收者。
	## [br]
	## @param saved: 对应条目的载荷，可为 null。
	func _init(cmd: GFUndoableCommand, saved: SnapshotData) -> void:
		payload = saved
		revision = cmd._snapshot_revision
		previous = cmd._reader
		cmd._reader = weakref(self)
