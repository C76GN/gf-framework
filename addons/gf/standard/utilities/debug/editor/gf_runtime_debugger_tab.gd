@tool

## GFRuntimeDebuggerTab: GF 运行时调试会话页。
##
## 通过 Godot EditorDebuggerSession 向正在运行的游戏请求 GFDiagnosticsUtility 快照，
## 并以只读树和 JSON 详情展示返回数据。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since 6.0.0
class_name GFRuntimeDebuggerTab
extends Control


# --- 常量 ---

## 复用 GF 编辑器工作区控件工厂和状态颜色的脚本资源。
## [br]
## @api private
## [br]
const _EDITOR_WORKSPACE_UI = preload("res://addons/gf/kernel/editor/gf_editor_workspace_ui.gd")

## 提供诊断字典展示和脱敏 JSON 序列化的脚本资源。
## [br]
## @api private
## [br]
const _DIAGNOSTIC_TREE_PRESENTER = preload("res://addons/gf/standard/utilities/debug/editor/gf_diagnostic_tree_presenter.gd")


# --- 私有变量 ---

## 当前绑定的 EditorDebuggerSession。
## [br]
## @api private
## [br]
var _session: EditorDebuggerSession = null

## 当前调试会话的 Godot session ID。
## [br]
## @api private
## [br]
var _session_id: int = -1

## 最近接收并深复制的运行时诊断快照。
## [br]
## @api private
## [br]
var _last_snapshot: Dictionary = {}

## 最近接收并深复制的运行时命令与监控目录。
## [br]
## @api private
## [br]
var _last_catalog: Dictionary = {}

## 最近接收的诊断命令名及其深复制结果。
## [br]
## @api private
## [br]
var _last_command_result: Dictionary = {}

## 选择运行时监控预设的选项控件。
## [br]
## @api private
## [br]
var _preset_option: OptionButton = null

## 控制快照请求是否包含场景树的复选框。
## [br]
## @api private
## [br]
var _include_scene_tree_check: CheckBox = null

## 控制快照请求是否包含最近日志的复选框。
## [br]
## @api private
## [br]
var _include_logs_check: CheckBox = null

## 输入诊断命令名称的单行编辑控件。
## [br]
## @api private
## [br]
var _command_edit: LineEdit = null

## 显示会话、请求和结果状态摘要的标签。
## [br]
## @api private
## [br]
var _summary_label: Label = null

## 尚无运行时数据时显示的引导提示标签。
## [br]
## @api private
## [br]
var _empty_label: Label = null

## 按字段、类型和摘要展示诊断结果的树控件。
## [br]
## @api private
## [br]
var _tree: Tree = null

## 显示当前诊断结果 JSON 的文本控件。
## [br]
## @api private
## [br]
var _details: TextEdit = null


# --- Godot 生命周期方法 ---

func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name = "GFRuntime"
	_build_ui()


# --- 公共方法 ---

## 绑定调试会话。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param session: Godot 调试会话。
## [br]
## @param session_id: 会话 ID。
func setup_session(session: EditorDebuggerSession, session_id: int) -> void:
	_session = session
	_session_id = session_id
	_set_status(
		GFEditorText.text("standard_debug.waiting_for_the_running_gfdiagnosticsutility_to_respond"),
		_EDITOR_WORKSPACE_UI.INFO_TEXT_COLOR
	)


## 请求运行时诊断快照。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @return 消息是否已发送。
func request_snapshot() -> bool:
	return _send_debugger_message(
		GFDiagnosticsUtility.DEBUGGER_MESSAGE_REQUEST_SNAPSHOT,
		[_make_snapshot_options()]
	)


## 请求运行时诊断目录。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @return 消息是否已发送。
func request_catalog() -> bool:
	return _send_debugger_message(GFDiagnosticsUtility.DEBUGGER_MESSAGE_REQUEST_CATALOG, [])


## 执行运行时诊断命令。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param command_name: 命令名。
## [br]
## @param args: 命令参数。
## [br]
## @return 消息是否已发送。
## [br]
## @schema args: Dictionary diagnostic command arguments.
func execute_command(command_name: StringName, args: Dictionary = {}) -> bool:
	if command_name == &"":
		_set_status(
			GFEditorText.text("standard_debug.the_diagnostic_command_is_empty"),
			_EDITOR_WORKSPACE_UI.WARNING_TEXT_COLOR
		)
		return false
	return _send_debugger_message(
		GFDiagnosticsUtility.DEBUGGER_MESSAGE_EXECUTE_COMMAND,
		[String(command_name), args]
	)


## 处理运行时快照 payload。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param payload: 运行时返回的快照。
## [br]
## @schema payload: Dictionary snapshot payload.
func handle_snapshot(payload: Dictionary) -> void:
	_last_snapshot = payload.duplicate(true)
	_render_dictionary("snapshot", _last_snapshot)


## 处理运行时目录 payload。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param payload: 运行时返回的目录。
## [br]
## @schema payload: Dictionary catalog payload.
func handle_catalog(payload: Dictionary) -> void:
	_last_catalog = payload.duplicate(true)
	_render_dictionary("catalog", _last_catalog)


## 处理诊断命令结果。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param command_name: 命令名。
## [br]
## @param payload: 命令结果。
## [br]
## @schema payload: Dictionary command result payload.
func handle_command_result(command_name: StringName, payload: Dictionary) -> void:
	_last_command_result = { "command_name": command_name, "result": payload.duplicate(true), }
	_render_dictionary("command", _last_command_result)


## 获取页面调试快照。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @return 页面调试快照。
## [br]
## @schema return: Dictionary containing session_id, last_snapshot, last_catalog, last_command_result, and ui fields.
func get_debug_snapshot() -> Dictionary:
	_build_ui()
	return {
		"session_id": _session_id,
		"last_snapshot": _last_snapshot.duplicate(true),
		"last_catalog": _last_catalog.duplicate(true),
		"last_command_result": _last_command_result.duplicate(true),
		"ui": {
			"summary": _summary_label.text if _summary_label != null else "",
			"details": _details.text if _details != null else "",
			"tree_visible": _tree != null and _tree.visible,
			"empty_visible": _empty_label != null and _empty_label.visible,
		},
	}


# --- 私有/辅助方法 ---

## 在树控件尚未创建时构建请求工具栏、结果树和详情区域。
## [br]
## @api private
## [br]
func _build_ui() -> void:
	if _tree != null:
		return

	_EDITOR_WORKSPACE_UI.apply_page_root(self)

	var root_box: VBoxContainer = VBoxContainer.new()
	root_box.clip_contents = true
	root_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(root_box)
	root_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var toolbar: HBoxContainer = _EDITOR_WORKSPACE_UI.make_toolbar()
	root_box.add_child(toolbar)

	toolbar.add_child(
		_EDITOR_WORKSPACE_UI.make_button(
			GFEditorText.text("standard_debug.snapshot"),
			GFEditorText.text("standard_debug.request_a_gf_diagnostics_snapshot_from_the_running"),
			request_snapshot
		)
	)
	toolbar.add_child(
		_EDITOR_WORKSPACE_UI.make_button(
			GFEditorText.text("standard_debug.catalog"),
			GFEditorText.text("standard_debug.request_the_runtime_catalog_of_diagnostic_commands_and"),
			request_catalog
		)
	)

	_preset_option = OptionButton.new()
	_preset_option.tooltip_text = GFEditorText.text("standard_debug.select_a_runtime_monitor_preset")
	_preset_option.add_item(
		GFEditorText.text("standard_debug.all"),
		0
	)
	_preset_option.set_item_metadata(0, &"")
	_add_monitor_preset_option(
		&"minimal",
		GFEditorText.text("standard_debug.minimal")
	)
	_add_monitor_preset_option(
		&"performance",
		GFEditorText.text("standard_debug.performance")
	)
	_add_monitor_preset_option(
		&"architecture",
		GFEditorText.text("standard_debug.architecture")
	)
	_add_monitor_preset_option(
		&"tools",
		GFEditorText.text("editor.common.tools")
	)
	toolbar.add_child(_preset_option)

	_include_scene_tree_check = CheckBox.new()
	_include_scene_tree_check.text = GFEditorText.text("standard_debug.scene_tree")
	_include_scene_tree_check.tooltip_text = GFEditorText.text("standard_debug.request_a_runtime_scene_tree_summary")
	toolbar.add_child(_include_scene_tree_check)

	_include_logs_check = CheckBox.new()
	_include_logs_check.text = GFEditorText.text("standard_debug.logs")
	_include_logs_check.button_pressed = true
	_include_logs_check.tooltip_text = GFEditorText.text("standard_debug.request_recent_logs")
	toolbar.add_child(_include_logs_check)

	_command_edit = LineEdit.new()
	_command_edit.placeholder_text = "diagnostics.performance"
	_command_edit.tooltip_text = GFEditorText.text("standard_debug.enter_a_registered_diagnostic_command_name")
	_command_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_child(_command_edit)
	toolbar.add_child(
		_EDITOR_WORKSPACE_UI.make_button(
			GFEditorText.text("standard_debug.run"),
			GFEditorText.text("standard_debug.run_the_entered_diagnostic_command"),
			_on_execute_pressed
		)
	)
	toolbar.add_child(
		_EDITOR_WORKSPACE_UI.make_button(
			GFEditorText.text("standard_debug.copy"),
			GFEditorText.text("standard_debug.copy_the_current_details_as_json"),
			_on_copy_pressed
		)
	)

	_summary_label = _EDITOR_WORKSPACE_UI.make_summary_label(GFEditorText.text("standard_debug.waiting_for_a_runtime_connection"))
	root_box.add_child(_summary_label)

	_empty_label = _EDITOR_WORKSPACE_UI.make_empty_label(GFEditorText.text("standard_debug.run_the_game_then_click_snapshot_or_catalog"))
	root_box.add_child(_empty_label)

	var split: HSplitContainer = HSplitContainer.new()
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_box.add_child(split)

	_tree = Tree.new()
	_tree.columns = 3
	_tree.hide_root = true
	_tree.column_titles_visible = true
	_tree.set_column_title(
		0,
		GFEditorText.text("standard_debug.field")
	)
	_tree.set_column_title(
		1,
		GFEditorText.text("editor.common.type")
	)
	_tree.set_column_title(
		2,
		GFEditorText.text("standard_debug.summary")
	)
	_tree.set_column_expand(2, true)
	_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var _tree_connected: Error = _tree.item_selected.connect(_on_tree_item_selected) as Error
	split.add_child(_tree)

	_details = _EDITOR_WORKSPACE_UI.make_details_output()
	_details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_details.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(_details)


## 将带 preset ID 元数据的监控预设加入选项控件。
## [br]
## @api private
## [br]
func _add_monitor_preset_option(preset_id: StringName, label: String) -> void:
	var index: int = _preset_option.item_count
	_preset_option.add_item(label, index)
	_preset_option.set_item_metadata(index, preset_id)


## 从当前选项控件状态组装场景树、日志和可选监控预设请求参数。
## [br]
## @api private
## [br]
func _make_snapshot_options() -> Dictionary:
	var preset_id: StringName = _get_selected_preset_id()
	var options: Dictionary = { "include_scene_tree": _include_scene_tree_check != null and _include_scene_tree_check.button_pressed, "include_recent_logs": _include_logs_check == null or _include_logs_check.button_pressed, }
	if preset_id != &"":
		options["monitor_preset"] = preset_id
	return options


## 读取当前选项的元数据并转换为预设 ID；控件未初始化时返回空 ID。
## [br]
## @api private
## [br]
func _get_selected_preset_id() -> StringName:
	if _preset_option == null:
		return &""
	var metadata: Variant = _preset_option.get_item_metadata(_preset_option.selected)
	return GFVariantData.to_string_name(metadata)


## 仅在调试会话可用时发送消息，并更新失败或发送状态提示。
## [br]
## @api private
## [br]
func _send_debugger_message(message: String, data: Array) -> bool:
	if _session == null or not _session.is_debuggable():
		_set_status(
			GFEditorText.text("standard_debug.no_runtime_debugging_session_is_available"),
			_EDITOR_WORKSPACE_UI.WARNING_TEXT_COLOR
		)
		return false
	_session.send_message(message, data)
	_set_status(
		GFEditorText.text("standard_debug.request_sent") % message,
		_EDITOR_WORKSPACE_UI.INFO_TEXT_COLOR
	)
	return true


## 更新详情 JSON、摘要状态和诊断树以显示收到的字典数据。
## [br]
## @api private
## [br]
func _render_dictionary(kind: String, payload: Dictionary) -> void:
	_build_ui()
	_tree.clear()
	_tree.visible = true
	_empty_label.visible = false
	_details.text = _safe_json(payload)
	_set_status(
		_make_summary(kind, payload),
		_EDITOR_WORKSPACE_UI.OK_TEXT_COLOR
	)

	_DIAGNOSTIC_TREE_PRESENTER.populate_dictionary(_tree, payload)


## 根据快照、目录或命令结果的类型生成相应摘要文本。
## [br]
## @api private
## [br]
func _make_summary(kind: String, payload: Dictionary) -> String:
	if kind == "snapshot":
		var architecture: Dictionary = GFVariantData.get_option_dictionary(payload, "architecture")
		var performance: Dictionary = GFVariantData.get_option_dictionary(payload, "performance")
		return (
			GFEditorText.text("standard_debug.snapshot_fps_models_systems_utilities")
			% [
				GFVariantData.get_option_float(
					performance,
					"fps",
					0.0
				),
				GFVariantData.get_option_dictionary(architecture, "models").size(),
				GFVariantData.get_option_dictionary(architecture, "systems").size(),
				GFVariantData.get_option_dictionary(architecture, "utilities").size(),
			]
		)
	if kind == "catalog":
		return (
			GFEditorText.text("standard_debug.catalog_commands_monitors")
			% [GFVariantData.get_option_dictionary(payload, "commands").size(), GFVariantData.get_option_dictionary(payload, "monitors").size(),]
		)
	if kind == "command":
		var result: Dictionary = GFVariantData.get_option_dictionary(payload, "result")
		return (
			GFEditorText.text("standard_debug.command")
			% [GFVariantData.get_option_string(payload, "command_name"), GFEditorText.text("standard_debug.ok") if GFVariantData.get_option_bool(result, "ok") else GFEditorText.text("standard_debug.failed"),]
		)
	return (
		GFEditorText.text("standard_debug.fields")
		% [kind.capitalize(), payload.size()]
	)


## 通过工作区 UI 辅助设置摘要标签的文本和颜色。
## [br]
## @api private
## [br]
func _set_status(text: String, color: Color) -> void:
	_EDITOR_WORKSPACE_UI.set_status(
		_summary_label,
		text,
		color
	)


## 使用诊断树展示器的 debug 脱敏规则序列化数据。
## [br]
## @api private
## [br]
func _safe_json(value: Variant) -> String:
	return _DIAGNOSTIC_TREE_PRESENTER.safe_json(value)


# --- 信号处理函数 ---

## 读取并修剪命令输入框文本，发起诊断命令请求。
## [br]
## @api private
## [br]
func _on_execute_pressed() -> void:
	if _command_edit == null:
		return
	var command_name: StringName = StringName(_command_edit.text.strip_edges())
	var _sent: bool = execute_command(command_name)


## 详情文本非空时将其复制到剪贴板并更新状态提示。
## [br]
## @api private
## [br]
func _on_copy_pressed() -> void:
	if _details == null or _details.text.is_empty():
		return
	DisplayServer.clipboard_set(_details.text)
	_set_status(
		GFEditorText.text("standard_debug.current_details_copied"),
		_EDITOR_WORKSPACE_UI.OK_TEXT_COLOR
	)


## 将选中树项的元数据编码为安全 JSON 并显示在详情控件。
## [br]
## @api private
## [br]
func _on_tree_item_selected() -> void:
	var item: TreeItem = _tree.get_selected()
	if item == null:
		return
	_details.text = _safe_json(item.get_metadata(0))
