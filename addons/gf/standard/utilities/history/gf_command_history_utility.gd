## GFCommandHistoryUtility: 可撤销命令历史管理器。
##
## 负责维护 `GFUndoableCommand` 的撤销栈与重做栈，
## 并提供同步/异步重放与历史序列化能力。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFCommandHistoryUtility
extends GFUtility


# --- 信号 ---

## 历史内容、容量或真实操作锁状态变化时，同步发布有界、只读的值数据快照。
## 监听器只能观察；历史修改请求会被拒绝，init/dispose 仍可使当前生命周期失效。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param snapshot: 与 get_history_state() 相同的只读状态，revision 按发布顺序递增。
## [br]
## @schema snapshot: Dictionary with revision, undo_count, redo_count, max_history_size, can_undo, can_redo, is_processing_operation, and is_processing_async scalar values; no command references.
signal history_changed(snapshot: Dictionary)


# --- 常量 ---

## 提供异步 Signal 等待状态捕获的内部协助脚本。
## [br]
## @api private
## [br]
const _GF_ASYNC_WAIT_SUPPORT = preload("res://addons/gf/standard/common/gf_async_wait_support.gd")

## 历史条目也需要保留容器身份，包含命令自己的外层字段。
## [br]
## @api private
const _ENTRY_CAPTURE = preload("res://addons/gf/standard/command/gf_undo_snapshot_capture.gd")

## 按条目限制复制成本，给已准入的快照留出外层字典和元数据的空间。
## [br]
## @api private
## [br]
## @schema _ENTRY_LIMITS: Maximum graph depth, visits and estimated bytes per serialized command.
const _ENTRY_LIMITS: Dictionary = {
	"max_depth": 256,
	"max_items": 1_000_000,
	"max_estimated_bytes": 64 * 1024 * 1024,
}


# --- 公共变量 ---

## 命令历史栈的最大容量；为 0 时表示不限制。该上限分别约束撤销栈和重做栈。
## [br]
## @api public
## [br]
## @since 3.17.0
var max_history_size: int:
	get:
		return _max_history_size
	set(value):
		if _reject_history_notification_mutation():
			return
		if _is_processing_history_operation:
			push_warning("[GFCommandHistoryUtility][command_history_utility.capacity_change_during_operation] A history operation is active; capacity change ignored.")
			return
		var normalized_size: int = maxi(value, 0)
		if normalized_size == _max_history_size:
			return
		_max_history_size = normalized_size
		_trim_history_stacks()
		_publish_history_changed()

## 当前撤销栈深度。
## [br]
## @api public
var undo_count: int:
	get:
		return _undo_stack.size()

## 当前重做栈深度。
## [br]
## @api public
var redo_count: int:
	get:
		return _redo_stack.size()

## 异步命令等待告警阈值（秒）。超过阈值只告警并继续持有历史锁，直到命令进入真实终态。
## [br]
## @api public
## [br]
## @since 8.0.0
var async_stall_warning_seconds: float = 30.0:
	set(value):
		if is_finite(value):
			async_stall_warning_seconds = maxf(value, 0.0)

## 当前是否正在处理一条异步命令的等待、终态判断或历史栈提交。
## [br]
## @api public
## [br]
## @since 3.17.0
var is_processing_async: bool:
	get:
		return _is_processing_async

## 当前是否持有同步或异步历史操作锁，包括命令调用、终态判断和历史提交。
## [br]
## @api public
## [br]
## @since 12.0.0
var is_processing_operation: bool:
	get:
		return _is_processing_history_operation


# --- 私有变量 ---

## 每次公开状态变更递增的通知版本；生命周期重置不回退，快照不保存命令实例。
## [br]
## @api private
var _history_revision: int = 0

## 同步通知的观察边界；拒绝回调内历史修改以避免递归执行和乱序通知。
## [br]
## @api private
var _is_publishing_history_state: bool = false

## 通知回调中的生命周期重置发生实际状态变化时，在当前发射结束后发布最新状态。
## [br]
## @api private
var _history_notification_pending: bool = false

# 已执行命令的撤销栈。
## 保存已记录且尚未撤销的命令，末尾为下一条撤销目标。
## [br]
## @api private
## [br]
var _undo_stack: Array[GFUndoableCommand] = []

# 已撤销命令的重做栈。
## 保存已撤销且可重做的命令，末尾为下一条重做目标。
## [br]
## @api private
## [br]
var _redo_stack: Array[GFUndoableCommand] = []

# 当前是否正在等待一条异步命令完成。
## 标记当前历史操作是否正在等待命令返回的 Signal 完成。
## [br]
## @api private
## [br]
var _is_processing_async: bool = false

## 阻止历史操作进行期间的重入修改，包括同步操作与异步等待。
## [br]
## @api private
## [br]
var _is_processing_history_operation: bool = false

## max_history_size 的内部存储；零表示不裁剪历史栈。
## [br]
## @api private
## [br]
var _max_history_size: int = 1024

## init/dispose 生命周期代数，用于拒绝旧代异步操作的后续写回。
## [br]
## @api private
## [br]
var _lifecycle_serial: int = 0

## 已分配历史操作序号的递增计数。
## [br]
## @api private
## [br]
var _operation_serial: int = 0

## 当前被锁定的历史操作序号；无活动操作时为零。
## [br]
## @api private
## [br]
var _active_operation_serial: int = 0

## 当前异步等待告警观察器关联的操作序号。
## [br]
## @api private
## [br]
var _stall_warning_operation_serial: int = 0

## 异步等待告警观察器所连接的 SceneTree。
## [br]
## @api private
## [br]
var _stall_warning_tree: SceneTree = null

## 异步等待告警观察器注册到 process_frame 的回调。
## [br]
## @api private
## [br]
var _stall_warning_callback: Callable = Callable()

## 本服务持有的按钮订阅，退出场景或释放时统一解绑。
## [br]
## @api private
var _button_subscriptions: Array[GFLifetimeSubscription] = []


# --- GF 生命周期方法 ---

## 初始化命令历史并清空撤销、重做栈。
## [br]
## @api public
func init() -> void:
	var previous_state: Dictionary = get_history_state()
	_disconnect_stall_warning_observer()
	_lifecycle_serial += 1
	_undo_stack = []
	_redo_stack = []
	_is_processing_async = false
	_is_processing_history_operation = false
	_active_operation_serial = 0
	if previous_state != get_history_state():
		_publish_history_changed()


## 释放命令历史并取消等待中的异步历史操作。
## [br]
## @api public
func dispose() -> void:
	for token: GFLifetimeSubscription in _button_subscriptions.duplicate():
		var _cancelled: bool = token.cancel()
	_button_subscriptions.clear()
	var previous_state: Dictionary = get_history_state()
	_disconnect_stall_warning_observer()
	_lifecycle_serial += 1
	_undo_stack.clear()
	_redo_stack.clear()
	_is_processing_async = false
	_is_processing_history_operation = false
	_active_operation_serial = 0
	if previous_state != get_history_state():
		_publish_history_changed()


# --- 公共方法 ---

## 注入当前架构并注册命令历史服务 capability。
## [br]
## @api framework_internal
## [br]
## @param architecture: 当前注册该工具的架构。
func inject_dependencies(architecture: GFArchitecture) -> void:
	super.inject_dependencies(architecture)
	if architecture != null:
		var _registered_history_service: bool = architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, self)


## 记录一条已经执行完成的命令。
## [br]
## @api public
## [br]
## @param cmd: 已执行的命令实例。
func record(cmd: GFUndoableCommand) -> void:
	if not is_instance_valid(cmd):
		return
	if _reject_history_notification_mutation():
		return
	if _is_processing_history_operation:
		_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.record_during_async_command] An asynchronous command is active; new history record ignored.", "[GFCommandHistoryUtility][command_history_utility.record_during_operation] A history operation is active; new history record ignored.")
		return

	var lifecycle_serial: int = _lifecycle_serial
	_inject_command_dependencies(cmd)
	if lifecycle_serial != _lifecycle_serial:
		return
	if cmd.can_record_snapshot_for_framework():
		_record_internal(cmd)
		_publish_history_changed()


## 执行命令并自动记录到撤销栈。
## [br]
## @api public
## [br]
## @param cmd: 要执行的命令实例。
## [br]
## @return `execute()` 的原始返回值；异步命令可由调用方自行 `await`。
## [br]
## @schema return: Variant returned by GFUndoableCommand.execute(), including null or Signal.
func execute_command(cmd: GFUndoableCommand) -> Variant:
	if not is_instance_valid(cmd):
		return null
	if _reject_history_notification_mutation():
		return null
	if _is_processing_history_operation:
		_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.execute_during_async_command] An asynchronous command is active; new execution request ignored.", "[GFCommandHistoryUtility][command_history_utility.execute_during_operation] A history operation is active; new execution request ignored.")
		return null

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return null
	_inject_command_dependencies(cmd)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return null

	var result: Variant = cmd.execute()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return result
	if result is Signal:
		_is_processing_async = true
		var result_signal: Signal = result
		var wait_state: Dictionary = await _await_command_signal(
			result_signal,
			operation_serial,
			lifecycle_serial
		)
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			_finish_history_operation(operation_serial)
			return result
		if not GFVariantData.get_option_bool(wait_state, "completed"):
			_finish_history_operation(operation_serial)
			return result
	if not cmd.should_record(result) or not cmd.can_record_snapshot_for_framework():
		_finish_history_operation(operation_serial)
		return result
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return result
	_record_internal(cmd)
	_finish_history_operation(operation_serial)
	return result


## 撤销最后一条命令，并仅在结果 hook 成功时提交历史栈移动。
## `is_undo_successful()` 返回 `false` 时，命令保留在撤销栈原位置，重做栈不变。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 成功提交撤销历史时返回 `true`，否则返回 `false`。
func undo_last() -> bool:
	if _reject_history_notification_mutation():
		return false
	if _is_processing_history_operation or _undo_stack.is_empty():
		return false

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	var cmd: GFUndoableCommand = _undo_stack.back()
	_inject_command_dependencies(cmd)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false

	var result: Variant = cmd.undo()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if result is Signal:
		push_warning("[GFCommandHistoryUtility][command_history_utility.synchronous_undo_async_command] undo_last() does not support asynchronous commands; use await undo_last_async().")
		_finish_history_operation(operation_serial)
		return false
	return _complete_undo_operation(
		cmd,
		result,
		operation_serial,
		lifecycle_serial
	)


## 异步撤销最后一条命令，并仅在结果 hook 成功时提交历史栈移动。
## Signal 完成参数会规范化后传入 `is_undo_successful()`：无参数为 null，一个参数为该值，
## 两个至 16 个参数为保持发射顺序的 Array；超过 16 个时告警并只保留前 16 个。
## 结果 hook 返回 `false` 时，命令保留在撤销栈原位置，重做栈不变。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 成功提交撤销历史时返回 `true`，否则返回 `false`。
func undo_last_async() -> bool:
	if _reject_history_notification_mutation():
		return false
	if _is_processing_history_operation or _undo_stack.is_empty():
		return false

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	var cmd: GFUndoableCommand = _undo_stack.back()
	_inject_command_dependencies(cmd)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false

	var result: Variant = cmd.undo()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if result is Signal:
		_is_processing_async = true
		var result_signal: Signal = result
		var wait_state: Dictionary = await _await_command_signal(
			result_signal,
			operation_serial,
			lifecycle_serial
		)
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			_finish_history_operation(operation_serial)
			return false
		if not GFVariantData.get_option_bool(wait_state, "completed"):
			_finish_history_operation(operation_serial)
			return false
		result = _normalize_signal_payload(GFVariantData.get_option_array(wait_state, "args"))
	return _complete_undo_operation(
		cmd,
		result,
		operation_serial,
		lifecycle_serial
	)


## 重做最近被撤销的命令，并仅在结果 hook 成功时提交历史栈移动。
## `is_redo_successful()` 返回 `false` 时，命令保留在重做栈原位置，撤销栈不变。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 成功提交重做历史时返回 `true`，否则返回 `false`。
func redo() -> bool:
	if _reject_history_notification_mutation():
		return false
	if _is_processing_history_operation or _redo_stack.is_empty():
		return false

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	var cmd: GFUndoableCommand = _redo_stack.back()
	_inject_command_dependencies(cmd)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false

	var result: Variant = cmd.execute()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if result is Signal:
		push_warning("[GFCommandHistoryUtility][command_history_utility.synchronous_redo_async_command] redo() does not support asynchronous commands; use await redo_async().")
		_finish_history_operation(operation_serial)
		return false
	return _complete_redo_operation(
		cmd,
		result,
		operation_serial,
		lifecycle_serial
	)


## 异步重做最近被撤销的命令，并仅在结果 hook 成功时提交历史栈移动。
## Signal 完成参数会规范化后传入 `is_redo_successful()`：无参数为 null，一个参数为该值，
## 两个至 16 个参数为保持发射顺序的 Array；超过 16 个时告警并只保留前 16 个。
## 结果 hook 返回 `false` 时，命令保留在重做栈原位置，撤销栈不变。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return 成功提交重做历史时返回 `true`，否则返回 `false`。
func redo_async() -> bool:
	if _reject_history_notification_mutation():
		return false
	if _is_processing_history_operation or _redo_stack.is_empty():
		return false

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	var cmd: GFUndoableCommand = _redo_stack.back()
	_inject_command_dependencies(cmd)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false

	var result: Variant = cmd.execute()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if result is Signal:
		_is_processing_async = true
		var result_signal: Signal = result
		var wait_state: Dictionary = await _await_command_signal(
			result_signal,
			operation_serial,
			lifecycle_serial
		)
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			_finish_history_operation(operation_serial)
			return false
		if not GFVariantData.get_option_bool(wait_state, "completed"):
			_finish_history_operation(operation_serial)
			return false
		result = _normalize_signal_payload(GFVariantData.get_option_array(wait_state, "args"))
	return _complete_redo_operation(
		cmd,
		result,
		operation_serial,
		lifecycle_serial
	)


## 清空所有历史记录。
## [br]
## @api public
func clear() -> void:
	if _reject_history_notification_mutation():
		return
	if _is_processing_history_operation:
		_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.clear_during_async_command] An asynchronous command is active; clear request ignored.", "[GFCommandHistoryUtility][command_history_utility.clear_during_operation] A history operation is active; clear request ignored.")
		return

	if _undo_stack.is_empty() and _redo_stack.is_empty():
		return
	_undo_stack.clear()
	_redo_stack.clear()
	_publish_history_changed()


## 返回独立的有界历史状态快照，仅包含标量，不遍历历史或公开命令实例。
## 完成通知表示操作锁已经释放；操作失败也会发布从 busy 回到可用状态的变化。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @return 当前计数、容量、操作状态和通知版本。
## [br]
## @schema return: Dictionary with revision, undo_count, redo_count, max_history_size, can_undo, can_redo, is_processing_operation, and is_processing_async scalar values.
func get_history_state() -> Dictionary:
	return {
		"revision": _history_revision,
		"undo_count": undo_count,
		"redo_count": redo_count,
		"max_history_size": max_history_size,
		"can_undo": can_undo(),
		"can_redo": can_redo(),
		"is_processing_operation": is_processing_operation,
		"is_processing_async": is_processing_async,
	}


## 检查当前是否允许撤销。
## [br]
## @api public
## [br]
## @return 有可撤销命令时返回 `true`。
func can_undo() -> bool:
	return not _is_processing_history_operation and not _undo_stack.is_empty()


## 检查当前是否允许重做。
## [br]
## @api public
## [br]
## @return 有可重做命令时返回 `true`。
func can_redo() -> bool:
	return not _is_processing_history_operation and not _redo_stack.is_empty()


## 获取撤销栈副本。
## [br]
## @api public
## [br]
## @return 撤销历史的浅拷贝。
func get_undo_history() -> Array[GFUndoableCommand]:
	return _undo_stack.duplicate()


## 获取重做栈副本。
## [br]
## @api public
## [br]
## @return 重做历史的浅拷贝。
func get_redo_history() -> Array[GFUndoableCommand]:
	return _redo_stack.duplicate()


## 将撤销栈序列化为纯数据数组。
## [br]
## @api public
## [br]
## @return 适合持久化的历史数据。
## [br]
## @schema return: Array[Dictionary] serialized command snapshots produced by command serialize() or get_snapshot().
func serialize_history() -> Array[Dictionary]:
	return _serialize_stack(_undo_stack)


## 将完整命令历史序列化为纯数据字典。
## 包含 `undo` 与 `redo` 两个栈，可用于全量运行时快照恢复。
## [br]
## @api public
## [br]
## @return 适合持久化的完整历史数据。
## [br]
## @schema return: Dictionary with undo and redo Array[Dictionary] stacks.
func serialize_full_history() -> Dictionary:
	var undo: Array[Dictionary] = _serialize_stack(_undo_stack)
	if undo.size() != _undo_stack.size():
		return {}
	var redo_entries: Array[Dictionary] = _serialize_stack(_redo_stack)
	if redo_entries.size() != _redo_stack.size():
		return {}
	return { "undo": undo, "redo": redo_entries }


## 通过构造器从纯数据恢复撤销栈。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param data_array: 历史数据数组。
## [br]
## @schema data_array: Array[Dictionary] serialized command snapshots produced by serialize_history().
## [br]
## @param command_builder: 负责反序列化命令实例的构造器。
## [br]
## 依赖注入后检查撤销数据是否就绪。任一命令构建失败或撤销数据未就绪时保留原撤销栈和重做栈。
func deserialize_history(data_array: Array, command_builder: Callable) -> void:
	if _reject_history_notification_mutation():
		return
	if _is_processing_history_operation:
		_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.restore_during_async_command] An asynchronous command is active; history restore request ignored.", "[GFCommandHistoryUtility][command_history_utility.restore_during_operation] A history operation is active; history restore request ignored.")
		return

	if not command_builder.is_valid():
		push_error("[GFCommandHistoryUtility][command_history_utility.history_builder_invalid] Cannot deserialize_history: the supplied builder Callable is invalid.")
		return

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return
	var restored_undo_stack: Array[GFUndoableCommand] = []
	if not _try_deserialize_stack(
		data_array,
		command_builder,
		restored_undo_stack,
		"deserialize_history",
		operation_serial,
		lifecycle_serial
	):
		_finish_history_operation(operation_serial)
		return
	if not restored_undo_stack.all(_restored_command_ready):
		_finish_history_operation(operation_serial)
		return
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return

	_undo_stack = restored_undo_stack
	_redo_stack = []
	_trim_history_stacks()
	_finish_history_operation(operation_serial)


## 通过构造器从完整历史数据恢复撤销栈与重做栈。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param data: 由 `serialize_full_history()` 生成的字典数据。
## [br]
## @schema data: Dictionary with undo and redo Array[Dictionary] stacks.
## [br]
## @param command_builder: 负责反序列化命令实例的构造器。
## [br]
## 依赖注入后检查撤销数据是否就绪。任一命令构建失败或撤销数据未就绪时保留原撤销栈和重做栈。
func deserialize_full_history(data: Dictionary, command_builder: Callable) -> void:
	if _reject_history_notification_mutation():
		return
	if _is_processing_history_operation:
		_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.full_restore_during_async_command] An asynchronous command is active; full history restore request ignored.", "[GFCommandHistoryUtility][command_history_utility.full_restore_during_operation] A history operation is active; full history restore request ignored.")
		return

	if not command_builder.is_valid():
		push_error("[GFCommandHistoryUtility][command_history_utility.full_history_builder_invalid] Cannot deserialize_full_history: the supplied builder Callable is invalid.")
		return

	var undo: Variant = data.get("undo")
	var redo_entries: Variant = data.get("redo")
	if not undo is Array or not redo_entries is Array:
		push_error("[GFCommandHistoryUtility][command_history_utility.history_stacks_invalid] Full history requires undo and redo arrays.")
		return

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return
	var restored_undo_stack: Array[GFUndoableCommand] = []
	var restored_redo_stack: Array[GFUndoableCommand] = []
	if not _try_deserialize_stack(
		GFVariantData.as_array(undo),
		command_builder,
		restored_undo_stack,
		"deserialize_full_history",
		operation_serial,
		lifecycle_serial
	):
		_finish_history_operation(operation_serial)
		return
	if not _try_deserialize_stack(
		GFVariantData.as_array(redo_entries),
		command_builder,
		restored_redo_stack,
		"deserialize_full_history",
		operation_serial,
		lifecycle_serial
	):
		_finish_history_operation(operation_serial)
		return
	if not restored_undo_stack.all(_restored_command_ready) or not restored_redo_stack.all(_restored_command_ready):
		_finish_history_operation(operation_serial)
		return
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return

	_undo_stack = restored_undo_stack
	_redo_stack = restored_redo_stack
	_trim_history_stacks()
	_finish_history_operation(operation_serial)


## 绑定同一对撤销重做按钮，忙碌时禁用。任一按钮离树、手动取消或服务释放后解除绑定。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param undo_button: 已入树的撤销按钮。
## [br]
## @param redo_button: 已入树的重做按钮。
## [br]
## @return 可取消的订阅。按钮无效或已经绑定本服务时返回 null。
func bind_history_buttons(undo_button: BaseButton, redo_button: BaseButton) -> GFLifetimeSubscription:
	if (
		not is_instance_valid(undo_button)
		or not is_instance_valid(redo_button)
		or undo_button == redo_button
	):
		return null
	for button: BaseButton in [undo_button, redo_button]:
		if (
			not button.is_inside_tree()
			or button.pressed.is_connected(undo_last_async)
			or button.pressed.is_connected(redo_async)
		):
			return null
	var render: Callable = _refresh_history_buttons.bind(undo_button, redo_button)
	var cleanup: Callable = _unbind_history_buttons.bind(
		undo_button,
		redo_button,
		render
	)
	var token: GFLifetimeSubscription = GFLifetimeSubscription.new(undo_button, cleanup)
	_button_subscriptions.append(token)
	var _undo: int = undo_button.pressed.connect(undo_last_async)
	var _redo: int = redo_button.pressed.connect(redo_async)
	var _exit: int = redo_button.tree_exited.connect(token.cancel, CONNECT_ONE_SHOT)
	var _changed: int = history_changed.connect(render)
	render.call(get_history_state())
	return token


# --- 私有/辅助方法 ---

## 保持快照发射顺序；通知期间只允许生命周期重置，其状态变化合并到后续一次发射。
## [br]
## @api private
func _publish_history_changed() -> void:
	_history_revision += 1
	if _is_publishing_history_state:
		_history_notification_pending = true
		return
	_is_publishing_history_state = true
	while true:
		_history_notification_pending = false
		var snapshot: Dictionary = get_history_state()
		snapshot.make_read_only()
		history_changed.emit(snapshot)
		if not _history_notification_pending:
			break
	_is_publishing_history_state = false


## 通知是同步观察点，拒绝修改以免终态回调递归创建操作；调用方可在回调结束后再提交。
## [br]
## @api private
func _reject_history_notification_mutation() -> bool:
	if not _is_publishing_history_state:
		return false
	push_warning("[GFCommandHistoryUtility][command_history_utility.mutation_during_notification] History notifications are read-only; mutation request ignored.")
	return true


## 将已执行命令压入撤销栈、清空重做栈并裁剪撤销历史。
## [br]
## @api private
## [br]
func _record_internal(cmd: GFUndoableCommand) -> void:
	_undo_stack.push_back(cmd)
	_redo_stack.clear()

	_trim_undo_stack()


## 按容量移除撤销栈最早的命令；容量为零时不裁剪。
## [br]
## @api private
## [br]
func _trim_undo_stack() -> void:
	if max_history_size <= 0 or _undo_stack.size() <= max_history_size:
		return

	var overflow: int = _undo_stack.size() - max_history_size
	_undo_stack = _undo_stack.slice(overflow)


## 按容量移除重做栈最早的命令；容量为零时不裁剪。
## [br]
## @api private
## [br]
func _trim_redo_stack() -> void:
	if max_history_size <= 0 or _redo_stack.size() <= max_history_size:
		return

	var overflow: int = _redo_stack.size() - max_history_size
	_redo_stack = _redo_stack.slice(overflow)


## 依次按当前容量裁剪撤销栈与重做栈。
## [br]
## @api private
## [br]
func _trim_history_stacks() -> void:
	_trim_undo_stack()
	_trim_redo_stack()


## 序列化命令栈；优先调用 serialize()，否则直接使用 get_snapshot() 返回的独立副本。
## [br]
## @api private
## [br]
func _serialize_stack(stack: Array[GFUndoableCommand]) -> Array[Dictionary]:
	var arr: Array[Dictionary] = []
	for cmd: GFUndoableCommand in stack:
		if cmd.has_method("serialize"):
			var entry: Variant = _copy_history_entry(cmd.call("serialize"))
			if not entry is Dictionary:
				return []
			arr.append(entry)
		else:
			arr.append({ "snapshot": cmd.get_snapshot() })

	return arr


## 按条目复制纯值图。仅在所有阶段均成功后交给调用方，避免原生深复制截断或拆散共享容器。
## [br]
## @api private
func _copy_history_entry(entry: Variant) -> Variant:
	if not entry is Dictionary:
		push_error("[GFCommandHistoryUtility][command_history_utility.serialization_type_invalid] A serialized command must return a Dictionary.")
		return null
	var capture: _ENTRY_CAPTURE = _ENTRY_CAPTURE.new(entry, _ENTRY_LIMITS)
	while capture.stage != &"commit" and capture.report["ok"]:
		var _extra: int = capture.advance(1024)
	if not capture.report["ok"]:
		push_error(
			"[GFCommandHistoryUtility][command_history_utility.history_entry_invalid] History entry capture failed: %s at %s."
			% [capture.report["error_kind"], capture.report["error_path"]]
		)
		return null
	return capture.result


## 注入后立即拒绝未就绪的命令。提交前复查，防止后续构建器改变前面命令的状态。
## [br]
## @api private
func _restored_command_ready(cmd: GFUndoableCommand) -> bool:
	if cmd.can_record_snapshot_for_framework():
		return true
	push_error("[GFCommandHistoryUtility][command_history_utility.history_undo_not_ready] Cannot restore history before undo data is ready.")
	return false


## 将数据逐项构造成命令并追加到暂存栈，期间验证操作仍有效。失败时不提交历史栈。
## [br]
## @api private
func _try_deserialize_stack(
	data_array: Array,
	command_builder: Callable,
	restored_stack: Array[GFUndoableCommand],
	operation_name: String,
	operation_serial: int,
	lifecycle_serial: int
) -> bool:
	for data: Variant in data_array:
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			return false
		if not data is Dictionary:
			push_error("[GFCommandHistoryUtility][command_history_utility.history_entry_type_invalid] %s failed: history entries must be Dictionary values." % operation_name)
			return false

		var command_data: Variant = _copy_history_entry(data)
		if not command_data is Dictionary:
			return false
		var restored_cmd: GFUndoableCommand = _build_command(
			command_builder,
			GFVariantData.as_dictionary(command_data)
		)
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			return false
		if not is_instance_valid(restored_cmd):
			push_error("[GFCommandHistoryUtility][command_history_utility.builder_result_invalid] %s failed: builder did not return a GFUndoableCommand." % operation_name)
			return false
		_inject_command_dependencies(restored_cmd)
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			return false
		if not _restored_command_ready(restored_cmd):
			return false
		restored_stack.append(restored_cmd)

	return true


## 架构可用时，依次调用命令支持的 inject_dependencies 与 inject。
## [br]
## @api private
## [br]
func _inject_command_dependencies(cmd: GFUndoableCommand) -> void:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return
	if cmd.has_method("inject_dependencies"):
		cmd.call("inject_dependencies", architecture)
	if cmd.has_method("inject"):
		cmd.call("inject", architecture)


## 分配并激活新的操作序号，同时取得历史操作锁。
## [br]
## @api private
## [br]
func _begin_history_operation() -> int:
	_operation_serial += 1
	_active_operation_serial = _operation_serial
	_is_processing_history_operation = true
	var operation_serial: int = _active_operation_serial
	_publish_history_changed()
	return operation_serial


## 根据当前是否在异步等待中选择对应的重入拒绝警告。
## [br]
## @api private
## [br]
func _push_history_operation_rejection(async_message: String, sync_message: String) -> void:
	push_warning(async_message if _is_processing_async else sync_message)


## 检查锁仍持有且操作序号、生命周期代数都与调用方快照匹配。
## [br]
## @api private
## [br]
func _is_history_operation_current(operation_serial: int, lifecycle_serial: int) -> bool:
	return (
		_is_processing_history_operation
		and _active_operation_serial == operation_serial
		and _lifecycle_serial == lifecycle_serial
	)


## 仅由当前操作序号结束操作，断开告警观察器并复位锁与异步标记。
## [br]
## @api private
## [br]
func _finish_history_operation(operation_serial: int) -> void:
	if _active_operation_serial != operation_serial:
		return
	_disconnect_stall_warning_observer(operation_serial)
	_active_operation_serial = 0
	_is_processing_history_operation = false
	_is_processing_async = false
	_publish_history_changed()


## 结果 hook 成功且撤销栈顶仍是目标命令时，才移动命令到重做栈。
## [br]
## @api private
## [br]
func _complete_undo_operation(
	cmd: GFUndoableCommand,
	result: Variant,
	operation_serial: int,
	lifecycle_serial: int
) -> bool:
	var successful: bool = cmd.is_undo_successful(result)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if not successful:
		_finish_history_operation(operation_serial)
		return false
	var committed_cmd: GFUndoableCommand = _pop_expected_history_top(
		_undo_stack,
		cmd,
		"undo"
	)
	if committed_cmd == null:
		_finish_history_operation(operation_serial)
		return false
	_redo_stack.push_back(committed_cmd)
	_trim_redo_stack()
	_finish_history_operation(operation_serial)
	return true


## 结果 hook 成功且重做栈顶仍是目标命令时，才移动命令到撤销栈。
## [br]
## @api private
## [br]
func _complete_redo_operation(
	cmd: GFUndoableCommand,
	result: Variant,
	operation_serial: int,
	lifecycle_serial: int
) -> bool:
	var successful: bool = cmd.is_redo_successful(result) and cmd.can_record_snapshot_for_framework()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if not successful:
		_finish_history_operation(operation_serial)
		return false
	var committed_cmd: GFUndoableCommand = _pop_expected_history_top(
		_redo_stack,
		cmd,
		"redo"
	)
	if committed_cmd == null:
		_finish_history_operation(operation_serial)
		return false
	_undo_stack.push_back(committed_cmd)
	_trim_undo_stack()
	_finish_history_operation(operation_serial)
	return true


## 仅当源栈顶与预期命令为同一实例时弹出，否则报告栈变化并返回 null。
## [br]
## @api private
## [br]
func _pop_expected_history_top(
	source_stack: Array[GFUndoableCommand],
	expected_cmd: GFUndoableCommand,
	operation_name: String
) -> GFUndoableCommand:
	if source_stack.is_empty() or not is_same(
		source_stack.back(),
		expected_cmd
	):
		push_error("[GFCommandHistoryUtility][command_history_utility.source_stack_changed] Cannot commit %s: the source stack top identity has changed." % operation_name)
		return null
	return source_stack.pop_back()


## 对非空 Signal 委托异步等待与载荷捕获，先接好完成监听再发布 async 状态，避免回调内完成丢失。
## 在通知或后续帧使操作失效时停止等待；空 Signal 不等待但仍发布当前 async 阶段。
## [br]
## @api private
## [br]
func _await_command_signal(
	result_signal: Signal,
	operation_serial: int,
	lifecycle_serial: int
) -> Dictionary:
	if result_signal.is_null():
		_publish_history_changed()
		return { "completed": true, "args": [], }

	_start_async_stall_warning_observer(operation_serial, lifecycle_serial)
	var notification_state: Dictionary = { "published": false }
	var should_continue: Callable = func() -> bool:
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			return false
		if not GFVariantData.get_option_bool(notification_state, "published"):
			notification_state["published"] = true
			_publish_history_changed()
		return _is_history_operation_current(operation_serial, lifecycle_serial)
	return await (
		_GF_ASYNC_WAIT_SUPPORT.await_signal_state(
			result_signal,
			{
				"capture_payload": true,
				"should_continue": should_continue,
				"timeout_seconds": 0.0,
			}
		)
	)


## 通过 SceneTree.process_frame 观察等待时长，超阈值只告警并断开观察器。
## [br]
## @api private
## [br]
func _start_async_stall_warning_observer(operation_serial: int, lifecycle_serial: int) -> void:
	_disconnect_stall_warning_observer()
	var warning_seconds: float = async_stall_warning_seconds
	if warning_seconds <= 0.0:
		return
	var main_loop: MainLoop = Engine.get_main_loop()
	if not (main_loop is SceneTree):
		return
	var scene_tree: SceneTree = main_loop
	var warning_msec: int = maxi(
		ceili(warning_seconds * 1000.0),
		1
	)
	var start_msec: int = Time.get_ticks_msec()
	var on_process_frame: Callable = func() -> void:
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			_disconnect_stall_warning_observer(operation_serial)
			return
		if Time.get_ticks_msec() - start_msec < warning_msec:
			return
		push_warning("[GFCommandHistoryUtility][command_history_utility.async_command_pending] The asynchronous command is still pending; the history lock remains held until its actual terminal state.")
		_disconnect_stall_warning_observer(operation_serial)
	_stall_warning_operation_serial = operation_serial
	_stall_warning_tree = scene_tree
	_stall_warning_callback = on_process_frame
	var connect_result: Error = scene_tree.process_frame.connect(on_process_frame) as Error
	if connect_result != OK:
		_stall_warning_operation_serial = 0
		_stall_warning_tree = null
		_stall_warning_callback = Callable()


## 在序号匹配时断开仍连接的告警回调，并清除观察器关联状态。
## [br]
## @api private
## [br]
func _disconnect_stall_warning_observer(operation_serial: int = 0) -> void:
	if operation_serial > 0 and _stall_warning_operation_serial != operation_serial:
		return
	if (
		_stall_warning_tree != null
		and _stall_warning_callback.is_valid()
		and _stall_warning_tree.process_frame.is_connected(_stall_warning_callback)
	):
		_stall_warning_tree.process_frame.disconnect(_stall_warning_callback)
	_stall_warning_operation_serial = 0
	_stall_warning_tree = null
	_stall_warning_callback = Callable()


## 将 Signal 参数规范为 null、单个参数值或多个参数组成的副本数组。
## [br]
## @api private
## [br]
func _normalize_signal_payload(args: Array) -> Variant:
	match args.size():
		0:
			return null
		1:
			return args[0]
		_:
			return args.duplicate(true)


## 调用命令构造器并收窄结果；非 GFUndoableCommand 返回 null。
## [br]
## @api private
## [br]
func _build_command(command_builder: Callable, command_data: Dictionary) -> GFUndoableCommand:
	var command: Variant = command_builder.call(command_data)
	if command is GFUndoableCommand:
		var undoable_command: GFUndoableCommand = command
		return undoable_command
	return null


## 仅同步当前可用性，不修改历史。
## [br]
## @api private
func _refresh_history_buttons(
	state: Dictionary,
	left: BaseButton,
	right: BaseButton
) -> void:
	if is_instance_valid(left) and is_instance_valid(right):
		left.disabled = not state.can_undo
		right.disabled = not state.can_redo


## 释放连接并清理已失效的句柄。
## [br]
## @api private
func _unbind_history_buttons(
	left: BaseButton,
	right: BaseButton,
	render: Callable
) -> void:
	if history_changed.is_connected(render):
		history_changed.disconnect(render)
	if is_instance_valid(left) and left.pressed.is_connected(undo_last_async):
		left.pressed.disconnect(undo_last_async)
		left.disabled = true
	if is_instance_valid(right) and right.pressed.is_connected(redo_async):
		right.pressed.disconnect(redo_async)
		right.disabled = true
	for index: int in range(
		_button_subscriptions.size() - 1,
		-1,
		-1
	):
		var token: GFLifetimeSubscription = _button_subscriptions[index]
		if not token.is_active():
			if is_instance_valid(right) and right.tree_exited.is_connected(token.cancel):
				right.tree_exited.disconnect(token.cancel)
			_button_subscriptions.remove_at(index)
