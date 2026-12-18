## GFUndoableCommand: 可撤销命令的抽象基类。
##
## 继承自 GFCommand，在标准命令的基础上新增撤销能力。
## 子类可在修改业务数据前同步或分步保存快照，
## 并在 undo(context) 中借助 context.get_snapshot() 取回条目快照，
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

## 版本 0 表示未设置。提交后有载荷（含显式 null）表示快照，无载荷表示自定义撤销。每次交付都递增。
## [br]
## @api private
var _snapshot_revision: int = 0

## 唯一的活动历史条目或序列运行，弱引用避免双方互相保活。
## [br]
## @api private
var _history_owner: WeakRef


# --- 公共方法 ---

## 执行命令逻辑。子类必须重写此方法，并在编辑生效前准备好所需的撤销数据。
## [br]
## @api public
## [br]
## @param _context: 首次执行时为 null，重做时提供本条目的只读上下文。
## [br]
## @return 同步命令返回 null；异步命令可返回 Signal 供外部 await。
## [br]
## @schema return: Variant, null or Signal.
func execute(_context: HistoryContext = null) -> Variant:
	return null


## 撤销命令。子类使用 context.get_snapshot() 或命令自有的撤销数据还原状态。
## [br]
## @api public
## [br]
## @param _context: 本次历史操作的只读上下文。
## [br]
## @return 同步命令返回 null；异步命令可返回 Signal 供外部 await。
## [br]
## @schema return: Variant, null or Signal.
func undo(_context: HistoryContext) -> Variant:
	return null


## 判断 execute() 返回后是否应该写入命令历史。
## [br]
## @api public
## [br]
## @since 1.14.3
## [br]
## @param _execute_result: 同步返回值，或异步完成 Signal 的规范化载荷，与 is_redo_successful() 相同。
## [br]
## @param _context: 执行完成时的只读快照。
## [br]
## @return 返回 false 时不记录。快照未成功时，返回 true 仍需先调用 mark_custom_undo_ready() 确认替代数据。
## [br]
## @schema _execute_result: Direct execute() result, null for a no-argument completion Signal, one emitted value, or an Array containing the first 2 to 16 emitted values.
func should_record(_execute_result: Variant, _context: HistoryContext) -> bool:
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
## @param _context: 本次历史操作的只读上下文。
## [br]
## @return 返回 false 时，GFCommandHistoryUtility 会保留原撤销栈位置并报告失败。
## [br]
## @schema _undo_result: Direct undo() result, null for a no-argument completion Signal, one emitted value, or an Array containing the first 2 to 16 emitted values.
func is_undo_successful(_undo_result: Variant, _context: HistoryContext) -> bool:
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
## @param _context: 与重做 execute() 共用的原条目上下文。新捕获仅在重做提交后用于撤销。
## [br]
## @return 返回 false 或新捕获未就绪时保留原重做栈位置。改用自有撤销数据须调用 mark_custom_undo_ready()。
## [br]
## @schema _execute_result: Direct execute() result, null for a no-argument completion Signal, one emitted value, or an Array containing the first 2 to 16 emitted values.
func is_redo_successful(_execute_result: Variant, _context: HistoryContext) -> bool:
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
## 始终读取命令最近提交的捕获。历史回调通过传入的 HistoryContext 读取条目。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @return 之前保存的快照数据，不存在则返回 null。
## [br]
## @schema return: Variant snapshot value or null.
func get_snapshot() -> Variant:
	return _snapshot.copy() if _snapshot != null else null


# --- 框架内部方法 ---

## 历史记录、导入和序列执行共用准入。一次序列运行可串行复用自己的命令。
## [br]
## @api framework_internal
## [br]
## @param cmd: 要发起新执行的命令。
## [br]
## @param reservation: 本次预留的所有者，传 null 时只检查资格。
## [br]
## @return 实例未被其他提交或活动条目占用时为 true。
static func admit_for_framework(cmd: GFUndoableCommand, reservation: HistoryOwnership = null) -> bool:
	var owner: HistoryOwnership = cmd._history_owner.get_ref() if cmd._history_owner != null else null
	if owner == null or not owner.active:
		if reservation != null:
			cmd._history_owner = weakref(reservation)
		return true
	if owner == reservation:
		return true
	push_error("[GFUndoableCommand][undoable_command.instance_in_history] This command instance is already reserved by a history operation, entry or command sequence. Use a new instance.")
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
	return admit_for_framework(self) and super._gf_begin_execution_scope(architecture, lifecycle_serial)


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


## 为不经过历史栈的执行结果和命令序列回滚固定当前快照。
## [br]
## @api framework_internal
## [br]
## @return 只读上下文，后续捕获不影响其内容。
func current_context_for_framework() -> HistoryContext:
	return HistoryContext.new(_snapshot)


# --- 私有/辅助方法 ---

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


	# --- 框架内部方法 ---

	## 向调用方交付独立副本。
	## [br]
	## @api framework_internal
	## [br]
	## @return 保留内部共享关系的快照副本。
	## [br]
	## @schema return: Isolated snapshot value, including null.
	func copy() -> Variant:
		return _VALUE_CAPTURE.copy_captured(
			data,
			depth,
			links
		)


## 预留从进入业务回调前开始，持续至序列结束或条目退出双栈。检查点和导出引用不延长占用。
## [br]
## @api framework_internal
class HistoryOwnership extends RefCounted:


	# --- 公共变量 ---

	## 出栈或裁剪时立即解除，释放后可以重新提交。
	## [br]
	## @api framework_internal
	var active: bool = true


## 单次撤销、重做、结果检查或导出的只读上下文。每次读取都返回独立副本。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since 13.0.0
class HistoryContext extends RefCounted:


	# --- 私有变量 ---

	## 闭包只提供复制操作，不向回调交出载荷或命令。
	## [br]
	## @api private
	var _copy: Callable


	# --- Godot 生命周期方法 ---

	## 固定本次调用使用的版本。
	## [br]
	## @api framework_internal
	## [br]
	## @param saved: 条目快照或空的自定义撤销依据。
	func _init(saved: SnapshotData) -> void:
		_copy = func() -> Variant:
			return saved.copy() if saved != null else null


	# --- 公共方法 ---

	## 读取本次调用的快照。修改返回值不影响条目或下一次读取。
	## [br]
	## @api public
	## [br]
	## @since 13.0.0
	## [br]
	## @return 独立副本，自定义撤销或显式保存 null 时为空。
	## [br]
	## @schema return: Isolated snapshot value or null.
	func get_snapshot() -> Variant:
		return _copy.call()
