@tool

## GFEditorCommandSession: 编辑器命令会话。
##
## 为编辑器工具、Dock 或快捷键入口提供统一的命令预览、提交、撤销和结果字典格式。
## 会话只管理通用命令生命周期，不绑定具体资源、节点类型或项目业务。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since 6.0.0
## [br]
## @layer kernel/editor
class_name GFEditorCommandSession
extends RefCounted


# --- 常量 ---

## 编辑器命令基类脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFEditorCommandBase = preload("res://addons/gf/kernel/editor/gf_editor_command.gd")

## 编辑器工具上下文脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFEditorToolContextBase = preload("res://addons/gf/kernel/editor/gf_editor_tool_context.gd")


# --- 公共变量 ---

## 会话稳定标识。
## [br]
## @api public
## [br]
## @since 6.0.0
var session_id: StringName = &""

## 会话显示名称。
## [br]
## @api public
## [br]
## @since 6.0.0
var label: String = ""

## 调用方附加元数据。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @schema metadata: Dictionary for caller-defined editor command session metadata.
var metadata: Dictionary = {}


# --- 私有变量 ---

## 在会话未交由外部 UndoRedo 管理时，按提交顺序保存可撤销的命令。
## [br]
## @api private
var _history: Array[GFEditorCommandBase] = []


# --- 公共方法 ---

## 配置会话。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param p_session_id: 会话稳定标识。
## [br]
## @param p_label: 会话显示名称。
## [br]
## @param p_metadata: 调用方元数据。
## [br]
## @schema p_metadata: Dictionary copied into metadata.
## [br]
## @return 当前会话。
func configure(
	p_session_id: StringName,
	p_label: String = "",
	p_metadata: Dictionary = {}
) -> GFEditorCommandSession:
	session_id = p_session_id
	label = p_label
	metadata = p_metadata.duplicate(true)
	return self


## 预览命令可执行性，不修改项目状态。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param command: 待预览命令。
## [br]
## @param context: 调用方上下文字典，会复制到结果中便于诊断。
## [br]
## @schema context: Dictionary command preview context.
## [br]
## @return 预览结果字典。
## [br]
## @schema return: Dictionary with ok, status, command_name, executed, history_count, context, and metadata.
func preview_command(command: GFEditorCommandBase, context: Dictionary = {}) -> Dictionary:
	if command == null:
		return _make_command_result(
			false,
			&"missing_command",
			null,
			ERR_INVALID_PARAMETER,
			context
		)
	if not command.can_execute():
		return _make_command_result(
			false,
			&"unavailable",
			command,
			ERR_UNAVAILABLE,
			context
		)
	return _make_command_result(
		true,
		&"ready",
		command,
		OK,
		context
	)


## 提交命令。存在上下文时可接入 UndoRedo，否则直接执行。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param command: 待提交命令。
## [br]
## @param context: 可选编辑器工具上下文。
## [br]
## @param use_undo: 为 true 且 context 拥有 undo_manager 时写入 UndoRedo。
## [br]
## @return 提交结果字典。
## [br]
## @schema return: Dictionary with ok, status, error, command_name, executed, history_count, and metadata.
func commit_command(
	command: GFEditorCommandBase,
	context: GFEditorToolContextBase = null,
	use_undo: bool = true
) -> Dictionary:
	if command == null:
		return _make_command_result(
			false,
			&"missing_command",
			null,
			ERR_INVALID_PARAMETER
		)
	var error: Error = OK
	var managed_by_undo: bool = (
		context != null
		and use_undo
		and context.undo_manager != null
	)
	if context != null:
		error = context.commit_command(command, use_undo)
	else:
		error = command.execute()
	return _finish_commit(
		command,
		error,
		managed_by_undo
	)


## 重新核对属性批次与预检条目，再按项目提供的版本条件交给同一条命令提交路径。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param command: 预检时使用的属性批量命令。
## [br]
## @param expected_entries: 来自成功预检的独立条目快照。
## [br]
## @schema expected_entries: Array[Dictionary]，每项包含目标、属性选择器、原值和新值。
## [br]
## @param context: 可选编辑器撤销上下文。
## [br]
## @param version_check: 可选只读无参检查，需要显式返回 true。在首次写入前的最后一次属性预检后调用，项目负责保护资源内部状态。
## [br]
## @return 匹配时按 commit_command 语义提交，任何条件改变均拒绝写入。
## [br]
## @schema return: Dictionary，含 ok 和 status。预检失效返回 stale_preview。
func commit_property_preview(
	command: GFEditorPropertyBatchCommand,
	expected_entries: Array,
	context: GFEditorToolContextBase = null,
	version_check: Callable = Callable()
) -> Dictionary:
	var stale: Dictionary = { "ok": false, "status": &"stale_preview" }
	if command == null or expected_entries.is_empty():
		return stale
	var report: Dictionary = command.validate()
	if not report.ok or report.entries != expected_entries:
		return stale
	var manager: Object = context.undo_manager if context != null else null
	var error: Error = command.execute_preview(
		expected_entries,
		version_check,
		manager
	)
	if error == ERR_SKIP:
		return stale
	return _finish_commit(
		command,
		error,
		manager != null
	)


## 撤销最近一次提交的命令。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @return 撤销结果字典。
## [br]
## @schema return: Dictionary with ok, status, error, command_name, executed, history_count, and metadata.
func revert_last() -> Dictionary:
	if _history.is_empty():
		return _make_command_result(
			false,
			&"empty_history",
			null,
			ERR_UNAVAILABLE
		)
	var command: GFEditorCommandBase = _history[_history.size() - 1]
	var error: Error = command.revert()
	if error != OK:
		return _make_command_result(
			false,
			&"revert_failed",
			command,
			error
		)
	_history.remove_at(_history.size() - 1)
	return _make_command_result(
		true,
		&"reverted",
		command,
		OK
	)


## 清空会话历史，不调用撤销。
## [br]
## @api public
## [br]
## @since 6.0.0
func clear_history() -> void:
	_history.clear()


## 获取命令历史数量。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @return 已提交命令数量。
func get_history_count() -> int:
	return _history.size()


## 获取调试快照。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @return 调试信息字典。
## [br]
## @schema return: Dictionary containing session_id, label, history_count, command_names, and metadata.
func get_debug_snapshot() -> Dictionary:
	var command_names: PackedStringArray = PackedStringArray()
	for command: GFEditorCommandBase in _history:
		if command == null:
			continue
		var _append_command_name: bool = command_names.append(command.command_name)
	return {
		"session_id": String(session_id),
		"label": label,
		"history_count": _history.size(),
		"command_names": command_names,
		"metadata": metadata.duplicate(true),
	}


# --- 私有/辅助方法 ---

## 只有成功执行且未交给外部管理器的命令才进入会话历史。
## [br]
## @api private
func _finish_commit(
	command: GFEditorCommandBase,
	error: Error,
	managed_by_undo: bool
) -> Dictionary:
	if error != OK:
		return _make_command_result(
			false,
			&"commit_failed",
			command,
			error
		)
	if managed_by_undo:
		return _make_command_result(
			true,
			&"committed_to_undo_manager",
			command,
			OK
		)
	_history.append(command)
	return _make_command_result(
		true,
		&"committed",
		command,
		OK
	)


## 按会话当前状态组装命令操作结果，并深复制调用方上下文与会话元数据。
## 命令为空时以空名称和未执行状态填充结果。
## [br]
## @api private
func _make_command_result(
	ok: bool,
	status: StringName,
	command: GFEditorCommandBase,
	error: Error,
	context: Dictionary = {}
) -> Dictionary:
	return {
		"ok": ok,
		"status": status,
		"error": error,
		"command_name": command.command_name if command != null else "",
		"executed": command.is_executed() if command != null else false,
		"history_count": _history.size(),
		"context": context.duplicate(true),
		"metadata": metadata.duplicate(true),
	}
