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

## 历史内容、容量或操作状态变化时同步发布只读快照。架构恢复只同步最终历史，期间忙碌状态请读取 is_processing_operation。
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

## 传输方向与栈数量共用的游标。
## [br]
## @api private
const _TRANSFER = preload("res://addons/gf/standard/utilities/history/gf_history_transfer.gd")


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
		if _reject_history_mutation():
			return
		if _is_processing_history_operation:
			push_warning("[GFCommandHistoryUtility][command_history_utility.capacity_change_during_operation] A history operation is active; capacity change ignored.")
			return
		var normalized_size: int = maxi(value, 0)
		if normalized_size == _max_history_size:
			return
		_max_history_size = normalized_size
		var _retired: Array[Array] = _replace_stacks(_undo_stack, _redo_stack)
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

## 当前是否占用历史写入权。架构恢复自预检至完成均为 true，跨帧期间可据此禁用按钮。
## [br]
## @api public
## [br]
## @since 12.0.0
var is_processing_operation: bool:
	get:
		return _is_processing_history_operation or _restore_owner != null


# --- 私有变量 ---

## 每次公开状态变更递增的通知版本；生命周期重置不回退，快照不保存命令实例。
## [br]
## @api private
var _history_revision: int = 0

## 仅跟踪历史写事务。命令就绪变化属于界面通知，分帧导出另核对每条命令的版本。
## [br]
## @api private
var _transaction_revision: int = 0

## 从 Model 预检到最终校验期间，只有持有本次凭证的回调可以切换历史。
## [br]
## @api private
var _restore_owner: _RestoreWriter = null

## 同步通知的观察边界；拒绝回调内历史修改以避免递归执行和乱序通知。
## [br]
## @api private
var _is_publishing_history_state: bool = false

## 通知回调中的生命周期重置发生实际状态变化时，在当前发射结束后发布最新状态。
## [br]
## @api private
var _history_notification_pending: bool = false

## 只订阅两个栈顶，命令补齐撤销方案后可重新启用按钮。
## [br]
## @api private
var _watched: Array[GFUndoableCommand] = []

## 上次通知的实际可用状态。
## [br]
## @api private
var _last_undo: bool = false

## 上次通知的重做可用状态。
## [br]
## @api private
var _last_redo: bool = false

# 已执行命令的撤销栈。
## 保存已记录且尚未撤销的命令，末尾为下一条撤销目标。
## [br]
## @api private
## [br]
var _undo_stack: Array[_TRANSFER.Entry] = []

# 已撤销命令的重做栈。
## 保存已撤销且可重做的命令，末尾为下一条重做目标。
## [br]
## @api private
## [br]
var _redo_stack: Array[_TRANSFER.Entry] = []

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

## 服务重置或时间线切换时递增，拒绝上一代异步写回及旧检查点。
## [br]
## @api private
## [br]
var _lifecycle_serial: int = 0

## 写入归属与历史服务的可见性分别管理。
## [br]
## @api private
var _state_owner: WeakRef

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
var _button_subscriptions: Dictionary[GFLifetimeSubscription, Callable] = {}


# --- GF 生命周期方法 ---

## 初始化命令历史并清空撤销、重做栈。
## [br]
## @api public
func init() -> void:
	_reset_history()


## 释放命令历史并取消等待中的异步历史操作。
## [br]
## @api public
func dispose() -> void:
	for token: GFLifetimeSubscription in _button_subscriptions.keys():
		var _cancelled: bool = token.cancel()
	_button_subscriptions.clear()
	_reset_history()


# --- 公共方法 ---

## 注入当前架构并注册命令历史服务 capability。
## [br]
## @api framework_internal
## [br]
## @param architecture: 当前注册该工具的架构。
func inject_dependencies(architecture: GFArchitecture) -> void:
	super.inject_dependencies(architecture)
	if architecture != null:
		if _state_owner == null:
			var _attached: bool = _track_state_owner(architecture)
		var _registered_history_service: bool = architecture.register_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, self)


## 将独立历史关联到其实际写入的 Model 所属架构。注册为本级工具时自动建立关系。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param architecture: 该历史操作的状态所属架构。应在记录或执行命令前指定。
## [br]
## @return 历史已有条目、正在执行或架构正在恢复时返回 false。
func bind_state_owner(architecture: GFArchitecture) -> bool:
	if architecture == null or _state_owner != null:
		return false
	if _has_active_timeline():
		return false
	return _track_state_owner(architecture)


## 指明读档时应使用的状态归属。
## [br]
## @api framework_internal
## [br]
## @param architecture: 正在读取本级 Model 的架构。
## [br]
## @return 显式或自动绑定到该架构时为 true。
func owns_state_for_framework(architecture: GFArchitecture) -> bool:
	if _state_owner == null:
		return architecture.get_service(GFArchitecture.SERVICE_COMMAND_HISTORY_STORE, false) == self
	return _state_architecture() == architecture


## 核验同一状态的其他历史是否仍可写回旧时间线。
## [br]
## @api framework_internal
## [br]
## @param architecture: 正准备读档的架构。
## [br]
## @return 存在未完成操作或任意历史条目时拒绝旁路恢复。
func conflicts_with_restore_for_framework(architecture: GFArchitecture) -> bool:
	return _state_architecture() == architecture and _has_active_timeline()


## 记录一条已经执行完成的命令。仍在任一历史双栈中的命令不能再次记录。
## 拒绝时保留双栈，业务层自行处理调用前已经发生的写入。
## [br]
## @api public
## [br]
## @since 13.0.0
## [br]
## @param cmd: 已执行的命令实例。
func record(cmd: GFUndoableCommand) -> void:
	if not is_instance_valid(cmd):
		return
	if _reject_history_mutation():
		return
	if _is_processing_history_operation:
		_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.record_during_async_command] An asynchronous command is active; new history record ignored.", "[GFCommandHistoryUtility][command_history_utility.record_during_operation] A history operation is active; new history record ignored.")
		return

	var pending: _TRANSFER.Entry = _TRANSFER.Entry.reserve(cmd)
	if pending == null:
		return
	var serial: int = _lifecycle_serial
	var revision: int = _history_revision
	_inject_command_dependencies(cmd)
	if not _transfer_current(serial, revision) or not cmd.can_record_snapshot_for_framework():
		return
	if not _transfer_current(serial, revision) or is_processing_operation:
		return
	pending.bind_snapshot()
	var _retired: Array[Array] = _record_internal(pending)
	_publish_history_changed()


## 执行命令，按 should_record() 的判断记录到撤销栈。异步完成参数与重做采用相同的规范化规则。
## 同一实例只允许一个活动条目。已被预留或仍在任一历史栈中时，执行前返回 null。
## [br]
## @api public
## [br]
## @since 1.6.2
## [br]
## @param cmd: 要执行的命令实例。
## [br]
## @return `execute()` 的原始返回值；异步命令可由调用方自行 `await`。
## [br]
## @schema return: Variant returned by GFUndoableCommand.execute(), including null or Signal.
func execute_command(cmd: GFUndoableCommand) -> Variant:
	if not is_instance_valid(cmd):
		return null
	if _reject_history_mutation():
		return null
	if _is_processing_history_operation:
		_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.execute_during_async_command] An asynchronous command is active; new execution request ignored.", "[GFCommandHistoryUtility][command_history_utility.execute_during_operation] A history operation is active; new execution request ignored.")
		return null

	var pending: _TRANSFER.Entry = _TRANSFER.Entry.reserve(cmd)
	if pending == null or not GFCommand.begin_run_for_framework(
		cmd,
		_state_architecture()
	):
		return null
	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		var _released: Variant = GFCommand.returned_for_framework(cmd)
		_finish_history_operation(operation_serial, pending)
		return null
	_inject_command_dependencies(cmd)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		var _released: Variant = GFCommand.returned_for_framework(cmd)
		_finish_history_operation(operation_serial, pending)
		return null

	var action: _TRANSFER.Invocation = _TRANSFER.Invocation.new(pending, true)
	var result: Variant = GFCommand.returned_for_framework(
		cmd,
		cmd.execute()
	)
	var outcome: Variant = result
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial, pending)
		return result
	if result is Signal:
		_is_processing_async = true
		var result_signal: Signal = result
		var wait_state: Dictionary = await _await_command_signal(
			result_signal,
			operation_serial,
			lifecycle_serial,
			action.capture_completion
		)
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			_finish_history_operation(operation_serial, pending)
			return result
		if not GFVariantData.get_option_bool(wait_state, "completed"):
			_finish_history_operation(operation_serial, pending)
			return result
		outcome = _normalize_signal_payload(wait_state)
	else:
		action.capture_completion()
	if not action.accepts(outcome):
		_finish_history_operation(operation_serial, pending)
		return result
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial, pending)
		return result
	action.commit(pending)
	var _retired: Array[Array] = _record_internal(pending)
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
	if _reject_history_mutation():
		return false
	if not can_undo():
		return false

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	var action: _TRANSFER.Invocation = _prepare_history_action(
		true,
		operation_serial,
		lifecycle_serial
	)
	if action == null:
		_finish_history_operation(operation_serial)
		return false

	var result: Variant = GFCommand.returned_for_framework(
		action.command,
		action.command.undo(action.context)
	)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if result is Signal:
		push_warning("[GFCommandHistoryUtility][command_history_utility.synchronous_undo_async_command] undo_last() does not support asynchronous commands; use await undo_last_async().")
		_finish_history_operation(operation_serial)
		return false
	return _complete_undo_operation(
		action,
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
	if _reject_history_mutation():
		return false
	if not can_undo():
		return false

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	var action: _TRANSFER.Invocation = _prepare_history_action(
		true,
		operation_serial,
		lifecycle_serial
	)
	if action == null:
		_finish_history_operation(operation_serial)
		return false

	var result: Variant = GFCommand.returned_for_framework(
		action.command,
		action.command.undo(action.context)
	)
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
		result = _normalize_signal_payload(wait_state)
	return _complete_undo_operation(
		action,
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
	if _reject_history_mutation():
		return false
	if not can_redo():
		return false

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	var action: _TRANSFER.Invocation = _prepare_history_action(
		false,
		operation_serial,
		lifecycle_serial
	)
	if action == null:
		_finish_history_operation(operation_serial)
		return false

	var result: Variant = GFCommand.returned_for_framework(
		action.command,
		action.command.execute(action.context)
	)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if result is Signal:
		push_warning("[GFCommandHistoryUtility][command_history_utility.synchronous_redo_async_command] redo() does not support asynchronous commands; use await redo_async().")
		_finish_history_operation(operation_serial)
		return false
	action.capture_completion()
	return _complete_redo_operation(
		action,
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
	if _reject_history_mutation():
		return false
	if not can_redo():
		return false

	var lifecycle_serial: int = _lifecycle_serial
	var operation_serial: int = _begin_history_operation()
	var action: _TRANSFER.Invocation = _prepare_history_action(
		false,
		operation_serial,
		lifecycle_serial
	)
	if action == null:
		_finish_history_operation(operation_serial)
		return false

	var result: Variant = GFCommand.returned_for_framework(
		action.command,
		action.command.execute(action.context)
	)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if result is Signal:
		_is_processing_async = true
		var result_signal: Signal = result
		var wait_state: Dictionary = await _await_command_signal(
			result_signal,
			operation_serial,
			lifecycle_serial,
			action.capture_completion
		)
		if not _is_history_operation_current(operation_serial, lifecycle_serial):
			_finish_history_operation(operation_serial)
			return false
		if not GFVariantData.get_option_bool(wait_state, "completed"):
			_finish_history_operation(operation_serial)
			return false
		result = _normalize_signal_payload(wait_state)
	else:
		action.capture_completion()
	return _complete_redo_operation(
		action,
		result,
		operation_serial,
		lifecycle_serial
	)


## 清空所有历史记录。
## [br]
## @api public
func clear() -> void:
	if _reject_history_mutation():
		return
	if _is_processing_history_operation:
		_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.clear_during_async_command] An asynchronous command is active; clear request ignored.", "[GFCommandHistoryUtility][command_history_utility.clear_during_operation] A history operation is active; clear request ignored.")
		return

	if _undo_stack.is_empty() and _redo_stack.is_empty():
		return
	var _retired: Array[Array] = _replace_stacks([], [])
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
## @return 空闲且栈顶有可用的撤销方案时返回 `true`。当前执行已绑定的快照可在额外捕获失败后继续用于撤销。
func can_undo() -> bool:
	return not is_processing_operation and _top_ready(_undo_stack, true)


## 检查当前是否允许重做。
## [br]
## @api public
## [br]
## @return 空闲且栈顶已为下一次执行准备好撤销方案时返回 `true`。
func can_redo() -> bool:
	return not is_processing_operation and _top_ready(_redo_stack, false)


## 获取撤销栈副本。
## [br]
## @api public
## [br]
## @return 撤销历史的浅拷贝。
func get_undo_history() -> Array[GFUndoableCommand]:
	return _commands(_undo_stack)


## 获取重做栈副本。
## [br]
## @api public
## [br]
## @return 重做历史的浅拷贝。
func get_redo_history() -> Array[GFUndoableCommand]:
	return _commands(_redo_stack)


## 全局恢复的无副作用预检，要求双栈都能完整装入当前容量，并检查各条目的纯数据限制。项目的命令内容仍由构建器判断。
## [br]
## @api framework_internal
## [br]
## @param data: 目标历史载荷。
## [br]
## @schema data: Dictionary containing undo and redo arrays of entry dictionaries.
## [br]
## @param command_builder: 预检将要接收各条目的构建器，预检期间不会调用它。
## [br]
## @return 结构检查结果。
## [br]
## @schema return: Dictionary with ok, error_kind, error_path, stack and index.
func validate_full_history(data: Dictionary, command_builder: Callable) -> Dictionary:
	return _TRANSFER.new().validate(
		data,
		_max_history_size,
		command_builder
	)


## 为一次全局恢复保留原命令、双栈顺序及快照版本。凭证只在当前生命周期内有效，不可序列化。
## [br]
## @api framework_internal
## [br]
## @return 忙碌时返回空字典。调用方须在写入前和回滚后核验 matches。
## [br]
## @schema return: Dictionary with two zero-argument Callables, matches and restore, both returning bool.
func create_history_checkpoint() -> Dictionary:
	return _history_checkpoint(null)


## 为架构恢复保留写入权。仅在空闲时取得，调用方须在最终校验或回滚后释放。
## [br]
## @api framework_internal
## [br]
## @return 本次恢复私有的调用凭证，忙碌时返回空字典。
## [br]
## @schema return: has_entries() checks both stacks, reading the staged candidate when present. stage_empty() stages a new timeline without serializing old entries. apply(data, builder, budget) stages private stacks for readback(). Only commit() publishes verified stacks. release(phase) discards any pending data. checkpoint() protects the baseline. entries_match checks aliasing per entry.
func begin_global_history_restore() -> Dictionary:
	if _global_history_busy():
		return {}
	_restore_owner = _RestoreWriter.new()
	_restore_owner._serial = _lifecycle_serial
	_refresh_bound_buttons(get_history_state())
	return {
		"has_entries": _reserved_history_has_entries.bind(_restore_owner),
		"stage_empty": _stage_empty_history.bind(_restore_owner),
		"release": _release_history_restore.bind(_restore_owner),
		"commit": _commit_reserved_history.bind(_restore_owner),
		"checkpoint": _history_checkpoint.bind(_restore_owner),
		"apply": _apply_reserved_history.bind(_restore_owner),
		"readback": _read_reserved_history.bind(_restore_owner),
		"entries_match": _TRANSFER.entries_match,
	}


## 同步保存撤销栈。只有成功时才提供 data，合法空栈也会成功。
## [br]
## @api public
## [br]
## @param budget: 必须显式提供整次操作的步数或时间限制，或传 null 允许同步阻塞至结束。
## [br]
## @return 保存结果。失败时包含错误类型、栈名、条目下标与路径。
## [br]
## @schema return: Dictionary with ok, error_kind, stack, index and error_path. Success includes data, a Array of serialized command dictionaries.
func serialize_history(budget: GFExecutionBudget) -> Dictionary:
	return _run_transfer(
		begin_serialize_history(false, budget),
		budget
	)


## 同步保存撤销栈和重做栈。只有成功时才提供 data，合法空栈也会成功。
## [br]
## @api public
## [br]
## @param budget: 必须显式提供整次操作的步数或时间限制，或传 null 允许同步阻塞至结束。
## [br]
## @return 保存结果。失败时包含错误类型、栈名、条目下标与路径。
## [br]
## @schema return: Dictionary with ok, error_kind, stack, index and error_path. Success includes data, a Dictionary with undo and redo arrays of serialized commands.
func serialize_full_history(budget: GFExecutionBudget) -> Dictionary:
	return _run_transfer(
		begin_serialize_history(true, budget),
		budget
	)


## 同步恢复撤销栈。失败时保留原双栈。
## [br]
## @api public
## [br]
## @since 1.1.0
## [br]
## @param data_array: 成功保存结果中的 data。
## [br]
## @schema data_array: Array of serialized command dictionaries.
## [br]
## @param command_builder: 从独立条目副本构建命令的同步函数。
## [br]
## @param budget: 必须显式提供整次操作的步数或时间限制，或传 null 允许同步阻塞至结束。
## [br]
## @return 独立恢复允许按容量裁剪，成功时报告裁剪数。失败时包含错误类型、栈名、条目下标与路径。
## [br]
## @schema return: Dictionary with ok, error_kind, stack, index and error_path. Success includes trimmed_count, trimmed_undo and trimmed_redo.
func deserialize_history(
	data_array: Array,
	command_builder: Callable,
	budget: GFExecutionBudget
) -> Dictionary:
	return _run_transfer(
		begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive(data_array),
			command_builder,
			false,
			budget
		),
		budget
	)


## 同步恢复撤销栈和重做栈。失败时保留原双栈。
## [br]
## @api public
## [br]
## @since 1.6.3
## [br]
## @param data: 成功保存结果中的 data。
## [br]
## @schema data: Dictionary with undo and redo arrays of serialized commands.
## [br]
## @param command_builder: 从独立条目副本构建命令的同步函数。
## [br]
## @param budget: 必须显式提供整次操作的步数或时间限制，或传 null 允许同步阻塞至结束。
## [br]
## @return 独立恢复允许按容量裁剪，成功时报告裁剪数。失败时包含错误类型、栈名、条目下标与路径。
## [br]
## @schema return: Dictionary with ok, error_kind, stack, index and error_path. Success includes trimmed_count, trimmed_undo and trimmed_redo.
func deserialize_full_history(
	data: Dictionary,
	command_builder: Callable,
	budget: GFExecutionBudget
) -> Dictionary:
	return _run_transfer(
		begin_deserialize_history(
			GFUndoSnapshotSource.take_exclusive(data),
			command_builder,
			true,
			budget
		),
		budget
	)


## 只读全局保存状态，包含操作和通知的完整生命周期。独立导出仍可读取已提交的历史栈。
## [br]
## @api framework_internal
## [br]
## @return 全局保存的忙碌状态和单调版本。
## [br]
## @schema return: busy is a bool, revision is a nonnegative integer covering operations and lifecycle changes.
func get_global_history_state() -> Dictionary:
	return { "busy": _global_history_busy(), "revision": _transaction_revision + _lifecycle_serial }


## 向架构提供按步推进的双栈保存和最终版本检查。操作不锁定历史写入。
## [br]
## @api framework_internal
## [br]
## @return 忙碌时返回空字典。保存结果由服务独占交给投影器。
## [br]
## @schema return: step(positive_steps) returns the history Result with error_kind pending while active. matches() verifies the captured generation.
func begin_global_history_capture() -> Dictionary:
	if _global_history_busy():
		return {}
	var serial: int = _lifecycle_serial
	var revision: int = _history_revision
	var versions: PackedInt64Array = _history_command_state(_undo_stack, _redo_stack)
	var operation: GFUndoSnapshotOperation = begin_serialize_history(true)
	var matches: Callable = func() -> bool:
		return (
			_transfer_current(serial, revision)
			and not _global_history_busy()
			and versions == _history_command_state(_undo_stack, _redo_stack)
		)
	return { "step": _step_global_history.bind(operation), "matches": matches }


## 分步保存当前已提交的历史。历史版本或生命周期变化会使本次保存失效。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param full: 同时保存重做栈。
## [br]
## @param total_budget: 可选整次限制，与每次 step 的额度分开。
## [br]
## @return 调用方驱动的操作。成功后从 get_result().data 获取保存数据。
func begin_serialize_history(full: bool = false, total_budget: GFExecutionBudget = null) -> GFUndoSnapshotOperation:
	var stacks: Array[Array] = [_undo_stack]
	if full:
		stacks.append(_redo_stack)
	return _begin_history_export(stacks, total_budget)


## 分步恢复历史，直至提交、取消或失败期间独占历史写入权。收回来源时放弃恢复。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param source: 独占的已保存 data，含嵌套引用。
## [br]
## @param command_builder: 从独立条目副本构建命令的同步函数。
## [br]
## @param full: 输入包含撤销与重做两栈。单栈成功时清空重做栈。
## [br]
## @param total_budget: 可选整次限制。
## [br]
## @return 由调用方推进或取消的恢复操作。
func begin_deserialize_history(
	source: GFUndoSnapshotSource,
	command_builder: Callable,
	full: bool = false,
	total_budget: GFExecutionBudget = null
) -> GFUndoSnapshotOperation:
	return _begin_history_import(
		source,
		command_builder,
		full,
		total_budget,
		null
	)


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
	var cleanup: Callable = _unbind_history_buttons.bind(undo_button, redo_button)
	var token: GFLifetimeSubscription = GFLifetimeSubscription.new(undo_button, cleanup)
	_button_subscriptions[token] = render
	var _undo: int = undo_button.pressed.connect(undo_last_async)
	var _redo: int = redo_button.pressed.connect(redo_async)
	var _exit: int = redo_button.tree_exited.connect(token.cancel, CONNECT_ONE_SHOT)
	render.call(get_history_state())
	return token


# --- 私有/辅助方法 ---

## 在操作结束且两栈都为空之前不能把历史视为未使用。
## [br]
## @api private
func _has_active_timeline() -> bool:
	return (
		_global_history_busy()
		or not _undo_stack.is_empty()
		or not _redo_stack.is_empty()
	)


## 仅在架构接受登记时绑定。
## [br]
## @api private
func _track_state_owner(architecture: GFArchitecture) -> bool:
	if not architecture.track_state_history_for_framework(self):
		return false
	_state_owner = weakref(architecture)
	return true


## 取得写入对象的归属。
## [br]
## @api private
func _state_architecture() -> GFArchitecture:
	return _state_owner.get_ref() if _state_owner != null else _get_architecture_or_null()


## 未被选作主存储的同域历史也不得在事务中产生新条目。
## [br]
## @api private
func _state_locked() -> bool:
	var architecture: GFArchitecture = _state_architecture()
	return architecture != null and architecture.is_restoring_models_for_framework()


## 不序列化命令即可在同一凭证下判定原双栈是否非空，并在暂存后核对候选。
## [br]
## @api private
func _reserved_history_has_entries(owner: _RestoreWriter) -> Variant:
	if _global_history_busy(owner) or owner._serial != _lifecycle_serial:
		return null
	if owner._candidate != null:
		return not owner._candidate.undo.is_empty() or not owner._candidate.redo.is_empty()
	return not _undo_stack.is_empty() or not _redo_stack.is_empty()


## 使用与完整读档相同的私有双栈。提交前不移除原条目，也不发历史通知。
## [br]
## @api private
func _stage_empty_history(owner: _RestoreWriter) -> bool:
	if (
		_global_history_busy(owner)
		or owner._serial != _lifecycle_serial
		or owner._candidate != null
	):
		return false
	owner._candidate = _TRANSFER.new()
	owner._notify = true
	return true


## 仅在模型和私有双栈都通过读回后交换引用。失败时从未交出候选的执行权。
## [br]
## @api private
func _commit_reserved_history(owner: _RestoreWriter) -> bool:
	var candidate: _TRANSFER = owner._candidate
	if candidate == null or _global_history_busy(owner):
		return false
	if owner._serial != _lifecycle_serial:
		return false
	if owner._versions != _history_command_state(candidate.undo, candidate.redo):
		return false
	owner._retired = _replace_stacks(candidate.undo, candidate.redo)
	_lifecycle_serial += 1
	owner._serial = _lifecycle_serial
	owner._candidate = null
	return true


## 写入权按凭证释放，过期回调不能关闭新一轮恢复。
## [br]
## @api private
func _release_history_restore(phase: StringName, owner: _RestoreWriter) -> bool:
	if owner != _restore_owner:
		return false
	owner._candidate = null
	_restore_owner = null
	var reset: bool = owner._serial != _lifecycle_serial
	var completed: bool = reset or phase in [&"apply", &"commit"]
	if owner._notify and completed:
		_publish_history_changed(false)
	else:
		_refresh_bound_buttons(get_history_state())
	owner._retired.clear()
	return true


## 仅本次恢复可读回待验证双栈，独立导出仍观察原来的已提交历史。
## [br]
## @api private
func _read_reserved_history(owner: _RestoreWriter) -> Dictionary:
	if owner != _restore_owner or owner._serial != _lifecycle_serial:
		return { "ok": false, "error_kind": "source_changed" }
	var staged: _TRANSFER = owner._candidate
	var stacks: Array[Array] = [_undo_stack, _redo_stack]
	if staged != null:
		stacks = [staged.undo, staged.redo]
	return _run_transfer(
		_begin_history_export(stacks, null),
		null
	)


## 独立导出和事务读回共用同一条传输路径。
## [br]
## @api private
func _begin_history_export(stacks: Array[Array], total_budget: GFExecutionBudget) -> GFUndoSnapshotOperation:
	var operation: GFUndoSnapshotOperation = GFUndoSnapshotOperation.new(total_budget)
	var cursor: _TRANSFER = _TRANSFER.new()
	cursor.begin(
		stacks,
		_transfer_current.bind(_lifecycle_serial, _history_revision)
	)
	operation.prepare_cursor_for_framework(cursor, _publish_transfer)
	return operation


## 将凭证只传给内部导入入口，构建器和依赖注入回调仍受外部写入限制。
## [br]
## @api private
func _apply_reserved_history(
	data: Dictionary,
	builder: Callable,
	budget: GFExecutionBudget,
	owner: _RestoreWriter
) -> Dictionary:
	var source: GFUndoSnapshotSource = GFUndoSnapshotSource.take_exclusive(data)
	return _run_transfer(
		_begin_history_import(
			source,
			builder,
			true,
			budget,
			owner
		),
		budget
	)


## 独立和架构级导入共用校验、游标及发布流程。
## [br]
## @api private
func _begin_history_import(
	source: GFUndoSnapshotSource,
	command_builder: Callable,
	full: bool,
	total_budget: GFExecutionBudget,
	owner: _RestoreWriter
) -> GFUndoSnapshotOperation:
	var operation: GFUndoSnapshotOperation = GFUndoSnapshotOperation.new(total_budget)
	var cursor: _TRANSFER = _TRANSFER.new()
	var stacks: Array[Array] = _restore_inputs(
		cursor,
		source,
		command_builder,
		full,
		owner
	)
	var serial: int = _lifecycle_serial
	var close: Callable = Callable()
	if cursor.report["ok"]:
		var token: int = _begin_history_operation()
		close = _finish_history_import.bind(token, cursor)
		if not _is_history_operation_current(token, serial):
			cursor.reject("source_changed")
		else:
			cursor.begin(
				stacks,
				_transfer_current.bind(serial, _history_revision),
				command_builder,
				_inject_command_dependencies
			)
	operation.prepare_cursor_for_framework(
		cursor,
		_publish_transfer.bind(owner),
		source,
		close
	)
	return operation


## 检查点绑定创建时的写入权限，防止旧检查点绕开独占恢复。
## [br]
## @api private
func _history_checkpoint(owner: _RestoreWriter) -> Dictionary:
	if _global_history_busy(owner):
		return {}
	if owner != null:
		owner._notify = true
	var serial: int = _lifecycle_serial
	var capacity: int = _max_history_size
	var undo: Array[_TRANSFER.Entry] = _undo_stack.duplicate()
	var redo_entries: Array[_TRANSFER.Entry] = _redo_stack.duplicate()
	var versions: PackedInt64Array = _history_command_state(undo, redo_entries)
	var valid: Callable = func() -> bool:
		return (
			serial == _lifecycle_serial
			and capacity == _max_history_size
			and not _global_history_busy(owner)
			and versions == _history_command_state(undo, redo_entries)
		)
	var matches: Callable = func() -> bool:
		if owner != null and owner._candidate != null:
			return false
		return (
			valid.call()
			and _undo_stack == undo
			and _redo_stack == redo_entries
		)
	var restore: Callable = func() -> bool:
		if owner != null:
			# 丢弃候选不依赖旧命令仍然有效。原栈是否完整另行核验。
			if owner != _restore_owner:
				return false
			owner._candidate = null
			return matches.call()
		if _state_locked() or not valid.call():
			return false
		# 旧检查点不能夺走已重新提交给任一历史的实例。
		for stack: Array in [undo, redo_entries]:
			for entry: _TRANSFER.Entry in stack:
				if entry.command._history_owner.get_ref() != entry:
					return false
		var _retired: Array[Array] = _replace_stacks(
			undo.duplicate(),
			redo_entries.duplicate()
		)
		_publish_history_changed()
		return true
	return { "matches": matches, "restore": restore }


## 只向调用方返回命令引用，不泄漏内部执行凭证。
## [br]
## @api private
func _commands(stack: Array[_TRANSFER.Entry]) -> Array[GFUndoableCommand]:
	var result: Array[GFUndoableCommand] = []
	for entry: _TRANSFER.Entry in stack:
		result.append(entry.command)
	return result


## 可用性、按钮与实际执行使用同一判断。
## [br]
## @api private
func _top_ready(stack: Array[_TRANSFER.Entry], undoing: bool) -> bool:
	return (
		not stack.is_empty()
		and not GFCommand.is_running_for_framework(stack[-1].command)
		and stack[-1].ready(undoing)
	)


## 忙碌通知和依赖注入都可能让原操作或撤销方案失效。
## [br]
## @api private
func _prepare_history_action(
	undoing: bool,
	serial: int,
	lifecycle: int
) -> _TRANSFER.Invocation:
	if not _is_history_operation_current(serial, lifecycle):
		return null
	var stack: Array[_TRANSFER.Entry] = _undo_stack if undoing else _redo_stack
	if not _top_ready(stack, undoing):
		return null
	var entry: _TRANSFER.Entry = stack[-1]
	if not GFCommand.begin_run_for_framework(
		entry.command,
		_state_architecture()
	):
		return null
	_inject_command_dependencies(entry.command)
	if not _is_history_operation_current(serial, lifecycle) or not entry.ready(undoing):
		var _released: Variant = GFCommand.returned_for_framework(entry.command)
		return null
	return _TRANSFER.Invocation.new(entry)


## 条目的存活期由预留和实际栈成员关系决定，独立于检查点或分帧导出持有的引用。
## [br]
## @api private
func _set_stack_active(stack: Array[_TRANSFER.Entry], active: bool) -> void:
	for entry: _TRANSFER.Entry in stack:
		entry.active = active


## 用同一个边界发布双栈。调用者必须持有返回值到通知结束，避免旧命令在替换中途析构。
## [br]
## @api private
func _replace_stacks(undo: Array[_TRANSFER.Entry], redo_entries: Array[_TRANSFER.Entry]) -> Array[Array]:
	var retired: Array[Array] = [_undo_stack, _redo_stack]
	# 先解除退出的条目，再重新激活检查点中仍属原代的条目。
	# 同一数组原地追加或容量调整只需处理被裁剪的前缀。
	if not is_same(undo, _undo_stack):
		_set_stack_active(_undo_stack, false)
	if not is_same(redo_entries, _redo_stack):
		_set_stack_active(_redo_stack, false)
	if not is_same(undo, _undo_stack):
		_set_stack_active(undo, true)
	if not is_same(redo_entries, _redo_stack):
		_set_stack_active(redo_entries, true)
	_undo_stack = _bounded_stack(undo)
	_redo_stack = _bounded_stack(redo_entries)
	return retired


## 重置两条栈和锁。旧命令的释放只能观察到完成后的生命周期。
## [br]
## @api private
func _reset_history() -> void:
	var previous_state: Dictionary = get_history_state()
	_disconnect_stall_warning_observer()
	_lifecycle_serial += 1
	var _retired: Array[Array] = _replace_stacks([], [])
	if _restore_owner != null:
		_restore_owner._candidate = null
		_watch_history_tops()
	_is_processing_async = false
	_is_processing_history_operation = false
	_active_operation_serial = 0
	if previous_state != get_history_state():
		_publish_history_changed()


## 变更操作及只读通知结束前，Model 和历史不能一起交付。
## [br]
## @api private
func _global_history_busy(owner: _RestoreWriter = null) -> bool:
	return (
		_restore_owner != owner
		or _is_processing_history_operation
		or _is_publishing_history_state
	)


## 命令的快照版本与撤销就绪资格独立。失败、挂起和取消也会改变后者。
## [br]
## @api private
func _history_command_state(undo: Array[_TRANSFER.Entry], redo_entries: Array[_TRANSFER.Entry]) -> PackedInt64Array:
	var versions: PackedInt64Array = PackedInt64Array()
	for stack: Array in [undo, redo_entries]:
		for entry: _TRANSFER.Entry in stack:
			var cmd: GFUndoableCommand = entry.command
			var _added: bool = versions.append(GFUndoableCommand.snapshot_revision_for_framework(cmd))
			var _ready: bool = versions.append(int(GFUndoableCommand.snapshot_ready_for_framework(cmd)))
	return versions


## 按当前栈顶刷新订阅，允许同一命令同时出现在两个栈顶。
## [br]
## @api private
func _watch_history_tops() -> void:
	for cmd: GFUndoableCommand in _watched:
		cmd.undo_readiness_changed.disconnect(_on_readiness_changed)
	_watched.clear()
	for stack: Array in [_undo_stack, _redo_stack]:
		if stack.is_empty():
			continue
		var entry: _TRANSFER.Entry = stack[-1]
		if not _watched.has(entry.command):
			var _connected: Error = entry.command.undo_readiness_changed.connect(_on_readiness_changed) as Error
			_watched.append(entry.command)
	_last_undo = can_undo()
	_last_redo = can_redo()


## 保持快照发射顺序；通知期间只允许生命周期重置，其状态变化合并到后续一次发射。
## [br]
## @api private
func _publish_history_changed(transaction: bool = true) -> void:
	if transaction:
		_transaction_revision += 1
	if _restore_owner != null:
		_restore_owner._notify = true
		return
	_history_revision += 1
	if _is_publishing_history_state:
		_history_notification_pending = true
		return
	_is_publishing_history_state = true
	while true:
		_history_notification_pending = false
		_watch_history_tops()
		var snapshot: Dictionary = get_history_state()
		snapshot.make_read_only()
		_refresh_bound_buttons(snapshot)
		history_changed.emit(snapshot)
		if not _history_notification_pending:
			break
	_is_publishing_history_state = false


## 通知是同步观察点，拒绝修改以免终态回调递归创建操作；调用方可在回调结束后再提交。
## [br]
## @api private
func _reject_history_mutation(owner: _RestoreWriter = null) -> bool:
	if owner == null and _state_locked():
		return true
	if _restore_owner != owner:
		return true
	if not _is_publishing_history_state:
		return false
	push_warning("[GFCommandHistoryUtility][command_history_utility.mutation_during_notification] History notifications are read-only; mutation request ignored.")
	return true


## 将已执行命令压入撤销栈、清空重做栈并裁剪撤销历史。
## [br]
## @api private
## [br]
func _record_internal(pending: _TRANSFER.Entry) -> Array[Array]:
	_undo_stack.push_back(pending)
	return _replace_stacks(_undo_stack, [])


## 仅在超出非零容量时分配新数组。原数组的生命周期由发布方管理。
## [br]
## @api private
func _bounded_stack(stack: Array[_TRANSFER.Entry]) -> Array[_TRANSFER.Entry]:
	if _max_history_size <= 0 or stack.size() <= _max_history_size:
		return stack
	var dropped: int = stack.size() - _max_history_size
	for index: int in dropped:
		stack[index].active = false
	return stack.slice(dropped)


## 由服务将内核传入的帧步数转为自己的执行预算。
## [br]
## @api private
func _step_global_history(steps: int, operation: GFUndoSnapshotOperation) -> Dictionary:
	var _status: StringName = operation.step(GFExecutionBudget.new({ "max_steps": steps }))
	return operation.get_result()


## 同步只选择是否允许阻塞，沿用分步操作的全部检查点。
## [br]
## @api private
func _run_transfer(operation: GFUndoSnapshotOperation, budget: GFExecutionBudget) -> Dictionary:
	operation.run_for_framework(budget == null)
	return operation.get_result()


## 即使空历史重置不触发通知，生命周期也会变化。
## [br]
## @api private
func _transfer_current(serial: int, revision: int) -> bool:
	return serial == _lifecycle_serial and revision == _history_revision


## 开始前只检查输入外壳，条目内容在游标内按预算处理。
## [br]
## @api private
func _restore_inputs(
	cursor: _TRANSFER,
	source: GFUndoSnapshotSource,
	command_builder: Callable,
	full: bool,
	owner: _RestoreWriter
) -> Array[Array]:
	if _reject_history_mutation(owner):
		cursor.reject("busy")
		return []
	if _is_processing_history_operation:
		if full:
			_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.full_restore_during_async_command] An asynchronous command is active; full history restore request ignored.", "[GFCommandHistoryUtility][command_history_utility.full_restore_during_operation] A history operation is active; full history restore request ignored.")
		else:
			_push_history_operation_rejection("[GFCommandHistoryUtility][command_history_utility.restore_during_async_command] An asynchronous command is active; history restore request ignored.", "[GFCommandHistoryUtility][command_history_utility.restore_during_operation] A history operation is active; history restore request ignored.")
		cursor.reject("busy")
		return []
	if not command_builder.is_valid():
		if full:
			push_error("[GFCommandHistoryUtility][command_history_utility.full_history_builder_invalid] Cannot deserialize_full_history: the supplied builder Callable is invalid.")
		else:
			push_error("[GFCommandHistoryUtility][command_history_utility.history_builder_invalid] Cannot deserialize_history: the supplied builder Callable is invalid.")
		cursor.reject("builder_invalid")
		return []
	if source == null or source.is_released():
		cursor.reject("source_changed")
		return []
	var inputs: Array[Array] = cursor.unpack(
		source.data_for_framework(),
		full
	)
	if inputs.is_empty():
		push_error("[GFCommandHistoryUtility][command_history_utility.history_stacks_invalid] Full history requires undo and redo arrays.")
	return inputs


## 只在复核版本和所有候选后发布一次。不回调序列化器或构建器。
## [br]
## @api private
func _publish_transfer(
	_operation: GFUndoSnapshotOperation,
	cursor: _TRANSFER,
	owner: _RestoreWriter = null
) -> bool:
	if not cursor.is_current():
		return false
	if not cursor.deliver():
		return false
	if owner != null:
		if owner != _restore_owner or owner._serial != _lifecycle_serial:
			return false
		if owner._candidate != null:
			return false
		cursor.transferred = true
		owner._candidate = cursor
		owner._versions = _history_command_state(cursor.undo, cursor.redo)
		return true
	if cursor.restoring:
		cursor.transferred = true
		cursor.retired = _replace_stacks(cursor.undo, cursor.redo)
		var dropped_undo: int = cursor.undo.size() - _undo_stack.size()
		var dropped_redo: int = cursor.redo.size() - _redo_stack.size()
		cursor.report["trimmed_undo"] = dropped_undo
		cursor.report["trimmed_redo"] = dropped_redo
		cursor.report["trimmed_count"] = dropped_undo + dropped_redo
	return true


## 架构可用时，依次调用命令支持的 inject_dependencies 与 inject。
## [br]
## @api private
## [br]
func _inject_command_dependencies(cmd: GFUndoableCommand) -> void:
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return
	var serial: int = _lifecycle_serial
	var revision: int = _history_revision
	if cmd.has_method("inject_dependencies"):
		cmd.call("inject_dependencies", architecture)
	if _transfer_current(serial, revision) and cmd.has_method("inject"):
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


## 回调、局部游标及放弃操作的最后一个句柄都可能延长条目寿命。先撤销候选资格，再公开空闲。
## [br]
## @api private
func _finish_history_import(operation_serial: int, cursor: _TRANSFER) -> void:
	if not cursor.transferred:
		_set_stack_active(cursor.undo, false)
		_set_stack_active(cursor.redo, false)
	_finish_history_operation(operation_serial)


## 仅由当前操作序号结束操作，断开告警观察器并复位锁与异步标记。
## [br]
## @api private
## [br]
func _finish_history_operation(operation_serial: int, discarded: _TRANSFER.Entry = null) -> void:
	if discarded != null:
		discarded.active = false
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
	action: _TRANSFER.Invocation,
	result: Variant,
	operation_serial: int,
	lifecycle_serial: int
) -> bool:
	var cmd: GFUndoableCommand = action.command
	var successful: bool = cmd.is_undo_successful(result, action.context)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if not successful:
		_finish_history_operation(operation_serial)
		return false
	var committed: _TRANSFER.Entry = _pop_expected_history_top(
		_undo_stack,
		cmd,
		"undo"
	)
	if committed == null:
		_finish_history_operation(operation_serial)
		return false
	_redo_stack.push_back(committed)
	var _retired: Array[_TRANSFER.Entry] = _redo_stack
	_redo_stack = _bounded_stack(_redo_stack)
	_finish_history_operation(operation_serial)
	return true


## 结果 hook 成功且重做栈顶仍是目标命令时，才移动命令到撤销栈。
## [br]
## @api private
## [br]
func _complete_redo_operation(
	action: _TRANSFER.Invocation,
	result: Variant,
	operation_serial: int,
	lifecycle_serial: int
) -> bool:
	var cmd: GFUndoableCommand = action.command
	var successful: bool = action.accepts(result)
	if not _is_history_operation_current(operation_serial, lifecycle_serial):
		_finish_history_operation(operation_serial)
		return false
	if not successful:
		_finish_history_operation(operation_serial)
		return false
	var committed: _TRANSFER.Entry = _pop_expected_history_top(
		_redo_stack,
		cmd,
		"redo"
	)
	if committed == null:
		_finish_history_operation(operation_serial)
		return false
	action.commit(committed)
	_undo_stack.push_back(committed)
	var _retired: Array[_TRANSFER.Entry] = _undo_stack
	_undo_stack = _bounded_stack(_undo_stack)
	_finish_history_operation(operation_serial)
	return true


## 仅当源栈顶与预期命令为同一实例时弹出，否则报告栈变化并返回 null。
## [br]
## @api private
## [br]
func _pop_expected_history_top(
	source_stack: Array[_TRANSFER.Entry],
	expected_cmd: GFUndoableCommand,
	operation_name: String
) -> _TRANSFER.Entry:
	if source_stack.is_empty() or not is_same(
		source_stack[-1].command,
		expected_cmd
	):
		push_error("[GFCommandHistoryUtility][command_history_utility.source_stack_changed] Cannot commit %s: the source stack top identity has changed." % operation_name)
		return null
	return source_stack.pop_back()


## 先接好本次凭证的内部交付通道，再发布 async 状态，避免回调内完成丢失。
## 在通知或后续帧使操作失效时停止等待。
## [br]
## @api private
## [br]
func _await_command_signal(
	result_signal: Signal,
	operation_serial: int,
	lifecycle_serial: int,
	on_payload: Callable = Callable()
) -> Dictionary:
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
		GFUndoableCommand.Completion.wait_for_framework(
			result_signal,
			{
				"capture_payload": true,
				"on_payload": on_payload,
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
func _normalize_signal_payload(wait_state: Dictionary) -> Variant:
	# 等待器已经为本次完成生成独立的参数副本。
	var args: Array = GFVariantData.as_array(wait_state.get("args"))
	match args.size():
		0:
			return null
		1:
			return args[0]
		_:
			return args


## 按钮直接读取操作可用性，架构恢复开始时不必发布历史通知。
## [br]
## @api private
func _refresh_bound_buttons(state: Dictionary) -> void:
	for render: Callable in _button_subscriptions.values():
		render.call(state)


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
func _unbind_history_buttons(left: BaseButton, right: BaseButton) -> void:
	if is_instance_valid(left) and left.pressed.is_connected(undo_last_async):
		left.pressed.disconnect(undo_last_async)
		left.disabled = true
	if is_instance_valid(right) and right.pressed.is_connected(redo_async):
		right.pressed.disconnect(redo_async)
		right.disabled = true
	for token: GFLifetimeSubscription in _button_subscriptions.keys():
		if not token.is_active():
			if is_instance_valid(right) and right.tree_exited.is_connected(token.cancel):
				right.tree_exited.disconnect(token.cancel)
			var _removed: bool = _button_subscriptions.erase(token)


# --- 信号处理函数 ---

## 只在栈顶的可用性实际改变时发布新状态。持锁操作在结束时统一通知。
## [br]
## @api private
func _on_readiness_changed() -> void:
	if (
		not _is_processing_history_operation
		and (
			_last_undo != _top_ready(_undo_stack, true)
			or _last_redo != _top_ready(_redo_stack, false)
		)
	):
		_publish_history_changed(false)


# --- 内部类 ---

## 独占凭证私有地保存已构建的候选及其版本，原双栈在最终提交前保持不变。
## [br]
## @api private
class _RestoreWriter extends RefCounted:


	# --- 私有变量 ---

	## 凭证取得时的生命周期。
	## [br]
	## @api private
	var _serial: int = 0

	## 已完成构建的私有双栈。
	## [br]
	## @api private
	var _candidate: _TRANSFER = null

	## 最后一次核验就绪状态时的命令版本。
	## [br]
	## @api private
	var _versions: PackedInt64Array = PackedInt64Array()

	## 最终通知结束后再回收被替换的命令。
	## [br]
	## @api private
	var _retired: Array[Array] = []

	## 含历史的恢复和本次状态变更，只在结束时同步一次。
	## [br]
	## @api private
	var _notify: bool = false
