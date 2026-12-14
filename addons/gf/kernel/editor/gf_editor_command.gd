@tool

## GFEditorCommand: 可撤销编辑器操作的通用基类。
##
## 用于把编辑器 UI、快捷键或交互工具产生的修改收敛成可执行、可撤销的命令。
## 命令只描述操作协议，不绑定具体资源、节点类型或业务含义。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since 3.17.0
## [br]
## @layer kernel/editor
class_name GFEditorCommand
extends RefCounted


# --- 公共变量 ---

## 命令显示名称，会作为 UndoRedo action 名称使用。
## [br]
## @api public
## [br]
## @since 3.17.0
var command_name: String:
	get:
		return _command_name
	set(new_command_name):
		if not _can_change_configuration("command_name"):
			return
		_command_name = new_command_name

## 调用方可附加的上下文数据。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @schema metadata: Dictionary for caller-defined command metadata.
var metadata: Dictionary:
	get:
		if _configuration_sealed:
			return _metadata.duplicate(true)
		return _metadata
	set(new_metadata):
		if not _can_change_configuration("metadata"):
			return
		_metadata = new_metadata.duplicate(true)


# --- 私有变量 ---

## 保存 public command_name 属性对应的默认显示名。
## [br]
## @api private
var _command_name: String = "GF Editor Command"

## 保存 public metadata 属性的内部字典值。
## [br]
## @api private
var _metadata: Dictionary = {}

## 记录 execute() 是否成功完成过，用于控制后续撤销与重复执行流程。
## [br]
## @api private
var _executed: bool = false

## 缓存最近一次 execute() 返回的 Godot 错误码。
## [br]
## @api private
var _last_execute_error: Error = OK

## 缓存最近一次 revert() 返回的 Godot 错误码。
## [br]
## @api private
var _last_revert_error: Error = OK

## 标记命令配置是否已冻结，公开属性的 setter 在该状态下拒绝修改。
## [br]
## @api private
var _configuration_sealed: bool = false


# --- 公共方法 ---

## 执行命令。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return Godot 错误码。
func execute() -> Error:
	if not can_execute():
		_last_execute_error = ERR_UNAVAILABLE
		return ERR_UNAVAILABLE

	var error: Error = _do_it()
	_last_execute_error = error
	if error == OK:
		_executed = true
		_seal_configuration_for_execution()
	return error


## 撤销命令。
## [br]
## @api public
## [br]
## @return Godot 错误码。
func revert() -> Error:
	if not _executed and not can_revert_before_execute():
		_last_revert_error = ERR_UNAVAILABLE
		return ERR_UNAVAILABLE

	var error: Error = _undo_it()
	_last_revert_error = error
	if error == OK:
		_executed = false
	return error


## 将命令写入 Godot 编辑器 UndoRedo 管理器。
##
## 返回值只表示 action 已成功写入并提交给 UndoRedo 管理器；Godot 原生
## `EditorUndoRedoManager` 不会把 do/undo 回调的错误码回传给提交方。需要诊断
## 回调执行结果时，读取命令自身的最近执行/撤销错误或调试快照。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param undo_manager: EditorUndoRedoManager 或兼容对象。
## [br]
## @param execute_immediately: 提交 action 时是否立即执行 do 方法。
## [br]
## @return Godot 错误码。
func add_to_undo_manager(undo_manager: Object, execute_immediately: bool = true) -> Error:
	return register_undo_action(
		undo_manager,
		execute_immediately,
		false
	)


## 获取最近一次 execute() 的错误码。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 最近 execute() 返回的 Godot 错误码。
func get_last_execute_error() -> Error:
	return _last_execute_error


## 获取最近一次 revert() 的错误码。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 最近 revert() 返回的 Godot 错误码。
func get_last_revert_error() -> Error:
	return _last_revert_error


## 当前命令是否已执行。
## [br]
## @api public
## [br]
## @return 已执行时返回 true。
func is_executed() -> bool:
	return _executed


## 返回命令配置是否已经冻结。
## 已执行或写入 UndoRedo 的命令实例代表一次编辑动作，冻结后不应再修改配置字段。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return 配置已冻结时返回 true。
func is_sealed() -> bool:
	return _configuration_sealed


## 命令当前是否允许执行。
## [br]
## @api public
## [br]
## @return 允许执行时返回 true。
func can_execute() -> bool:
	return true


## 未执行时是否仍允许调用 revert()。
## [br]
## @api public
## [br]
## @return 未执行时允许撤销返回 true。
func can_revert_before_execute() -> bool:
	return false


## 获取调试快照。
## [br]
## @api public
## [br]
## @return 调试信息字典。
## [br]
## @schema return: Dictionary containing command_name, executed, and metadata.
func get_debug_snapshot() -> Dictionary:
	return {
		"command_name": command_name,
		"executed": _executed,
		"sealed": _configuration_sealed,
		"last_execute_error": _last_execute_error,
		"last_revert_error": _last_revert_error,
		"metadata": _metadata.duplicate(true),
	}


# --- 可重写钩子 / 虚方法 ---

## 执行具体编辑器操作，供子类重写。
## [br]
## @api protected
## [br]
## @return Godot 错误码。
func _do_it() -> Error:
	return OK


## 撤销具体编辑器操作，供子类重写。
## [br]
## @api protected
## [br]
## @return Godot 错误码。
func _undo_it() -> Error:
	return OK


## 返回用于 EditorUndoRedoManager 历史路由的实际变更上下文。
##
## 修改 Node 或 Resource 的命令应返回被修改对象，而不是命令自身。没有明确目标、
## 或使用普通 UndoRedo 兼容对象时可返回 null。
## [br]
## @api protected
## [br]
## @since 11.0.0
## [br]
## @return: 用于选择 UndoRedo history 的对象。
func _get_undo_context() -> Object:
	return null


## 返回命令会修改的全部对象，用于拒绝跨 UndoRedo history 的混合事务。
##
## 默认只包含 `_get_undo_context()`。多目标命令应返回所有实际目标。
## [br]
## @api protected
## [br]
## @since 11.0.0
## [br]
## @return: 命令的全部变更目标。
func _get_undo_targets() -> Array[Object]:
	var undo_context: Object = _get_undo_context()
	if undo_context == null:
		return []
	return [undo_context]


## 返回指定配置字段当前是否可修改。
## [br]
## @api protected
## [br]
## @since 8.0.0
## [br]
## @param field_name: 配置字段名。
## [br]
## @return 配置未冻结时返回 true；已冻结时报告错误并返回 false。
func _can_change_configuration(field_name: String) -> bool:
	if not _configuration_sealed:
		return true
	push_error("[GFEditorCommand][editor_command.configuration_frozen] Command configuration is frozen and cannot be modified: %s." % field_name)
	return false


## 冻结命令配置。
##
## 会在命令成功执行或注册到 UndoRedo 后由基类调用。可能发生部分写入的事务子类
## 应在第一笔实际写入前主动调用，确保失败恢复仍使用不可变配置与首次快照。
## [br]
## @api protected
## [br]
## @since 10.0.0
func _seal_configuration_for_execution() -> void:
	_configuration_sealed = true


# --- 框架内部方法 ---

## 统一校验管理器和目标历史。预览事务在登记前执行，登记时不重复执行。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param undo_manager: 管理本次撤销动作的对象。
## [br]
## @param execute_immediately: 登记时执行普通命令。
## [br]
## @param execute_first: 先执行受保护的命令，失败时不登记。
## [br]
## @return 执行或登记结果。
func register_undo_action(
	undo_manager: Object,
	execute_immediately: bool,
	execute_first: bool
) -> Error:
	if undo_manager == null:
		return ERR_UNCONFIGURED
	if (
		execute_immediately
		and not execute_first
		and not can_execute()
	):
		return ERR_UNAVAILABLE
	if not undo_manager.has_method("create_action"):
		return ERR_INVALID_PARAMETER
	if not undo_manager.has_method("add_do_method"):
		return ERR_INVALID_PARAMETER
	if not undo_manager.has_method("add_undo_method"):
		return ERR_INVALID_PARAMETER
	if not undo_manager.has_method("commit_action"):
		return ERR_INVALID_PARAMETER

	var undo_context: Object = _get_undo_context()
	var custom_history: bool = undo_context != null and undo_manager.has_method("get_object_history_id")
	if custom_history:
		var context_history_value: Variant = undo_manager.call("get_object_history_id", undo_context)
		if not context_history_value is int:
			return ERR_INVALID_DATA
		var context_history_id: int = context_history_value
		for target: Object in _get_undo_targets():
			if target == null:
				continue
			var target_history_value: Variant = undo_manager.call("get_object_history_id", target)
			if not target_history_value is int:
				return ERR_INVALID_DATA
			var target_history_id: int = target_history_value
			if target_history_id != context_history_id:
				return ERR_INVALID_PARAMETER
	# 有条件的事务先执行，只有成功后才允许开启撤销动作。
	if execute_first:
		var execution: Error = execute()
		if execution != OK:
			return execution
	if custom_history:
		undo_manager.call(
			"create_action",
			command_name,
			0,
			undo_context
		)
	else:
		undo_manager.call("create_action", command_name)
	undo_manager.call(
		"add_do_method",
		self,
		"execute"
	)
	undo_manager.call(
		"add_undo_method",
		self,
		"revert"
	)
	if undo_manager.has_method("add_do_reference"):
		undo_manager.call("add_do_reference", self)
	if undo_manager.has_method("add_undo_reference"):
		undo_manager.call("add_undo_reference", self)
	var commit_result: Variant = undo_manager.call(
		"commit_action",
		execute_immediately and not execute_first
	)
	if commit_result is int:
		var commit_error_value: int = commit_result
		var commit_error: Error = commit_error_value as Error
		if commit_error == OK:
			_seal_configuration_for_execution()
		elif execute_first:
			var rollback: Error = revert()
			if rollback != OK:
				return rollback
		return commit_error
	_seal_configuration_for_execution()
	return OK


# --- 私有/辅助方法 ---
