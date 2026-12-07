@tool

# GF 扩展管理器工作区页面。
#
# 展示 `gf_extension.json` 元数据，并把扩展启用状态保存到 ProjectSettings。
extends VBoxContainer


# --- 常量 ---

## 读取选择表、preset 元数据和审计报告的 Variant 访问辅助脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 使用草稿路径发现组合，不提前修改全局项目设置。
## [br]
## @api private
const _PRESET_DISCOVERY = preload("res://addons/gf/kernel/extension/gf_extension_preset_discovery.gd")

## 扩展启用设置脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFExtensionSettingsBase = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")

## 扩展引用审计脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFExtensionUsageAuditBase = preload("res://addons/gf/kernel/extension/gf_extension_usage_audit.gd")

## 工作区 UI 辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFEditorWorkspaceUI = preload("res://addons/gf/kernel/editor/gf_editor_workspace_ui.gd")

## 扩展行最小高度。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const EXTENSION_ROW_MIN_HEIGHT: float = 32.0

## 详情区最小高度。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const DETAILS_MIN_HEIGHT: float = 160.0

## 启用列宽度。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const CHECK_COLUMN_WIDTH: float = 40.0

## 类型列宽度。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const KIND_COLUMN_WIDTH: float = 72.0

## 发行版本列宽度。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const VERSION_COLUMN_WIDTH: float = 72.0

## 扩展版本列宽度。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const EXTENSION_VERSION_COLUMN_WIDTH: float = 72.0

## 状态列宽度。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const STATUS_COLUMN_WIDTH: float = 72.0

## 扩展面板导出风险扫描忽略根目录。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const USAGE_AUDIT_IGNORED_ROOTS: Array[String] = [
	"res://.godot",
	"res://.git",
	"res://.gf",
	"res://addons/gf",
	"res://ai_analysis",
	"res://build",
	"res://packages",
	"res://site",
	"res://tests/gf_core",
]


# --- 私有变量 ---

## 承载扩展列表行的容器。
## [br]
## @api private
var _extension_rows: VBoxContainer

## 显示扩展详细信息与引用风险的文本控件。
## [br]
## @api private
var _details_output: RichTextLabel

## 显示选择与引用审计状态的标签。
## [br]
## @api private
var _status_label: Label

## 自动装配启用扩展 installer 的复选框。
## [br]
## @api private
var _auto_install_check: CheckBox

## 导出时排除禁用扩展的复选框。
## [br]
## @api private
var _export_exclude_check: CheckBox

## 项目仍引用禁用扩展时将导出审计判为失败的复选框。
## [br]
## @api private
var _export_fail_check: CheckBox

## 显示可用扩展组合的下拉框。
## [br]
## @api private
var _preset_option: OptionButton

## 选择项目扩展组合 JSON 文件的对话框。
## [br]
## @api private
var _preset_file_dialog: FileDialog

## 尚未保存的组合文件路径，与其他页面草稿使用相同提交边界。
## [br]
## @api private
var _preset_paths: Array[String] = []

## 基于当前草稿路径发现的可用组合。
## [br]
## @api private
var _presets: Array[GFExtensionPreset] = []

## 过滤扩展列表的搜索输入框。
## [br]
## @api private
var _search_field: LineEdit

## 按扩展 ID 索引当前列表中的 CheckBox。
## [br]
## @api private
var _extension_checks: Dictionary = {}

## 按扩展 ID 保存当前选择布尔值的字典。
## [br]
## @api private
var _selection_by_id: Dictionary = {}

## 当前采用默认选择还是显式选择的模式。
## [br]
## @api private
var _selection_mode: String = GFExtensionSettingsBase.SELECTION_MODE_DEFAULT

## 当前载入的扩展清单。
## [br]
## @api private
var _manifests: Array[GFExtensionManifest] = []

## 当前详情区展示的扩展 ID。
## [br]
## @api private
var _selected_manifest_id: String = ""

## 最近一次禁用扩展引用审计报告。
## [br]
## @api private
var _usage_report: Dictionary = {}

## 标记当前引用审计报告已失效。
## [br]
## @api private
var _usage_report_stale: bool = false

## 输入变更时递增的引用审计代数。
## [br]
## @api private
var _usage_input_generation: int = 0

## 当前分步审计会话；完成前不向详情发布候选证据。
## [br]
## @api private
var _usage_task: GFExtensionUsageAuditBase = null

## 创建当前会话时的输入代次，防止旧结果覆盖新选择。
## [br]
## @api private
var _usage_task_generation: int = 0

## 用户取消或页面隐藏后明确显示未发布结果，与从未扫描区分。
## [br]
## @api private
var _usage_cancelled: bool = false

## 正在执行审计时禁用重复启动，完成或取消后允许重扫。
## [br]
## @api private
var _usage_scan_button: Button = null

## 当前会话存在时可取消；不参与原生导出钩子的同步审计。
## [br]
## @api private
var _usage_cancel_button: Button = null

## 在编辑器环境中连接文件变更信号的文件系统对象。
## [br]
## @api private
var _editor_filesystem: EditorFileSystem = null

## 当前页面权限与贡献刷新接口；撤销后不能保存或应用。
## [br]
## @api private
var _editor_context: GFEditorToolContext = null

## 是否曾收到宿主上下文，用于区分未托管测试与已撤销页面。
## [br]
## @api private
var _context_was_bound: bool = false

## 最近从持久设置加载的草稿基线。
## [br]
## @api private
var _saved_draft: Dictionary = {}

## 独立展示应用状态，避免被引用审计提示覆盖。
## [br]
## @api private
var _apply_status_label: Label = null

## 保存按钮，权限撤销时禁用。
## [br]
## @api private
var _save_button: Button = null

## 保存并应用按钮，刷新宿主不可用时禁用。
## [br]
## @api private
var _save_apply_button: Button = null

## 有界查询应用结果的累计帧间隔。
## [br]
## @api private
var _apply_poll_elapsed: float = 0.0


# --- Godot 生命周期方法 ---

## 设置扩展面板名称和页面布局，建立界面，并延迟执行首次刷新。
## [br]
## @api private
func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name = "GFExtensions"
	set_meta("gf_workspace_title_key", "editor.plugin_dock_tools.gf_extensions")
	GFEditorWorkspaceUI.apply_page_root(self)
	_build_ui()
	_connect_signal_checked(visibility_changed, _on_usage_visibility_changed)
	call_deferred("_refresh_extensions")


## 订阅项目设置变化；在编辑器中同时监听文件系统、资源重导入与脚本类更新，以使使用扫描结果及时失效。
## [br]
## @api private
func _enter_tree() -> void:
	_connect_signal_checked(ProjectSettings.settings_changed, _on_audit_inputs_changed)
	if not Engine.is_editor_hint():
		return
	_editor_filesystem = EditorInterface.get_resource_filesystem()
	if _editor_filesystem == null:
		return
	_connect_signal_checked(_editor_filesystem.filesystem_changed, _on_audit_inputs_changed)
	_connect_signal_checked(_editor_filesystem.resources_reimported, _on_audit_resources_changed)
	_connect_signal_checked(_editor_filesystem.resources_reload, _on_audit_resources_changed)
	_connect_signal_checked(_editor_filesystem.script_classes_updated, _on_audit_inputs_changed)


## 断开已连接的设置与文件系统信号，清除文件系统引用并使使用扫描结果失效。
## [br]
## @api private
func _exit_tree() -> void:
	_disconnect_signal_checked(ProjectSettings.settings_changed, _on_audit_inputs_changed)
	if _editor_filesystem != null and is_instance_valid(_editor_filesystem):
		_disconnect_signal_checked(_editor_filesystem.filesystem_changed, _on_audit_inputs_changed)
		_disconnect_signal_checked(_editor_filesystem.resources_reimported, _on_audit_resources_changed)
		_disconnect_signal_checked(_editor_filesystem.resources_reload, _on_audit_resources_changed)
		_disconnect_signal_checked(_editor_filesystem.script_classes_updated, _on_audit_inputs_changed)
	_editor_filesystem = null
	_invalidate_usage_report()


## 页面显示时定期读取根插件结果，重建页面仍可获得同一代应用结果。
## [br]
## @api private
func _process(delta: float) -> void:
	if _usage_task != null:
		if not _usage_view_visible():
			_cancel_usage_scan()
		else:
			_step_usage_scan()
	_apply_poll_elapsed += delta
	if _apply_poll_elapsed < 0.25 or not is_visible_in_tree():
		return
	_apply_poll_elapsed = 0.0
	_update_apply_status()


# --- 框架内部方法 ---

## 接收或撤销工作区权限，不覆盖仍在编辑的设置草稿。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param context: 当前工作区上下文；null 撤销保存和应用权限。
func set_editor_context(context: GFEditorToolContext) -> void:
	_invalidate_usage_report()
	_editor_context = context
	_context_was_bound = true
	_save_button.disabled = context == null
	_save_apply_button.disabled = context == null
	if context == null and is_instance_valid(_preset_file_dialog):
		_preset_file_dialog.hide()
	_update_usage_buttons()
	_update_apply_status()


## 告知工作区是否应保留未保存的扩展选择草稿。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @return: 当前选择或导出选项尚未保存时返回 true。
func has_unsaved_workspace_changes() -> bool:
	return not _saved_draft.is_empty() and _saved_draft != _capture_draft()


# --- 私有/辅助方法 ---

## 在信号和回调有效且尚未连接时尝试连接；失败时发出警告。
## [br]
## @api private
func _connect_signal_checked(
	source_signal: Signal,
	callback: Callable,
	flags: int = 0
) -> void:
	if source_signal.is_null() or not callback.is_valid():
		return
	if source_signal.is_connected(callback):
		return

	var error: Error = source_signal.connect(
		callback,
		flags as Object.ConnectFlags
	) as Error
	if error != OK:
		push_warning("[GFExtensionManagerDock][extension_manager_dock.signal_connection_failed] Signal connection failed: %s." % error_string(error))


## 仅在信号非空且已连接给定回调时断开连接。
## [br]
## @api private
func _disconnect_signal_checked(source_signal: Signal, callback: Callable) -> void:
	if not source_signal.is_null() and source_signal.is_connected(callback):
		source_signal.disconnect(callback)


## 保存 ProjectSettings，并在返回错误码非 OK 时发出错误信息。
## [br]
## @api private
func _save_project_settings() -> Error:
	var error: Error = ProjectSettings.save()
	if error != OK:
		push_error("[GFExtensionManagerDock][extension_manager_dock.settings_save_failed] Could not save ProjectSettings: %s." % error_string(error))
	return error


## 将字符串追加到 PackedStringArray；返回类型为 void，不传递 append 的结果。
## [br]
## @api private
func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var appended: bool = target.append(value)
	if appended:
		return


## 构建工具栏、组合和导出选项、搜索框、扩展列表、详情区及状态标签。
## [br]
## @api private
func _build_ui() -> void:
	var toolbar: HBoxContainer = GFEditorWorkspaceUI.make_toolbar()
	add_child(toolbar)

	toolbar.add_child(
		GFEditorWorkspaceUI.make_button(
			GFEditorText.text("editor.common.reload"),
			GFEditorText.text("editor.extension_manager.reread_all_gf_extension_json_manifests"),
			_reload_extensions
		)
	)
	_usage_scan_button = GFEditorWorkspaceUI.make_button(
		GFEditorText.text("editor.extension_manager.scan_references"),
		GFEditorText.text("editor.extension_manager.check_project_files_for_direct_references_to_disabled"),
		_scan_disabled_extension_references
	)
	toolbar.add_child(_usage_scan_button)
	_usage_cancel_button = GFEditorWorkspaceUI.make_button(
		GFEditorText.text("editor.extension_manager.cancel_scan"),
		GFEditorText.text("editor.extension_manager.cancel_the_reference_audit_and_discard_the_incomplete"),
		_cancel_usage_scan
	)
	_usage_cancel_button.disabled = true
	toolbar.add_child(_usage_cancel_button)
	toolbar.add_child(
		GFEditorWorkspaceUI.make_button(
			GFEditorText.text("editor.extension_manager.restore_defaults"),
			GFEditorText.text("editor.extension_manager.restore_the_default_gf_extension_selection"),
			_restore_default_selection
		)
	)
	toolbar.add_child(
		GFEditorWorkspaceUI.make_button(
			GFEditorText.text("editor.extension_manager.enable_all"),
			GFEditorText.text("editor.extension_manager.select_every_discovered_extension"),
			_set_all_enabled.bind(true)
		)
	)
	toolbar.add_child(
		GFEditorWorkspaceUI.make_button(
			GFEditorText.text("editor.extension_manager.disable_all"),
			GFEditorText.text("editor.extension_manager.clear_every_discovered_extension"),
			_set_all_enabled.bind(false)
		)
	)
	_save_button = GFEditorWorkspaceUI.make_button(
		GFEditorText.text("editor.extension_manager.save_settings"),
		GFEditorText.text("editor.extension_manager.write_project_godot_editor_tools_can_be_refreshed"),
		_apply_selection
	)
	toolbar.add_child(_save_button)
	_save_apply_button = GFEditorWorkspaceUI.make_button(
		GFEditorText.text("editor.extension_manager.save_and_apply"),
		GFEditorText.text("editor.extension_manager.save_and_refresh_editor_contributions_results_appear_below"),
		_save_and_apply
	)
	_save_apply_button.disabled = true
	toolbar.add_child(_save_apply_button)
	_apply_status_label = Label.new()
	_apply_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_apply_status_label.text = GFEditorText.text("editor.extension_manager.editor_contributions_waiting_for_the_workspace")
	add_child(_apply_status_label)

	var preset_row: HBoxContainer = GFEditorWorkspaceUI.make_toolbar()
	add_child(preset_row)

	var preset_label: Label = Label.new()
	preset_label.text = GFEditorText.text("editor.extension_manager.extension_preset")
	preset_label.custom_minimum_size = Vector2(72.0, 0.0)
	preset_row.add_child(preset_label)

	_preset_option = OptionButton.new()
	_preset_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preset_option.tooltip_text = GFEditorText.text("editor.extension_manager.choose_a_built_in_preset_or_a_project")
	preset_row.add_child(_preset_option)

	preset_row.add_child(
		GFEditorWorkspaceUI.make_button(
			GFEditorText.text("editor.extension_manager.apply_preset"),
			GFEditorText.text("editor.extension_manager.select_the_extensions_listed_in_this_preset"),
			_apply_selected_preset
		)
	)
	preset_row.add_child(
		GFEditorWorkspaceUI.make_button(
			GFEditorText.text("editor.extension_manager.add_preset_file"),
			GFEditorText.text("editor.extension_manager.add_a_project_preset_json_file_to_the"),
			_open_preset_file_dialog
		)
	)
	preset_row.add_child(
		GFEditorWorkspaceUI.make_button(
			GFEditorText.text("editor.extension_manager.remove_preset_file"),
			GFEditorText.text("editor.extension_manager.remove_the_selected_project_preset_file_built_in"),
			_remove_selected_preset_path
		)
	)

	var option_row: HBoxContainer = GFEditorWorkspaceUI.make_toolbar()
	add_child(option_row)

	_auto_install_check = CheckBox.new()
	_auto_install_check.text = GFEditorText.text("editor.extension_manager.run_installers_for_enabled_extensions")
	_auto_install_check.tooltip_text = GFEditorText.text("editor.extension_manager.run_installer_paths_from_enabled_extension_manifests_when")
	option_row.add_child(_auto_install_check)

	_export_exclude_check = CheckBox.new()
	_export_exclude_check.text = GFEditorText.text("editor.extension_manager.exclude_disabled_extensions_from_exports")
	_export_exclude_check.tooltip_text = GFEditorText.text("editor.extension_manager.skip_files_under_disabled_extension_roots_when_exporting")
	option_row.add_child(_export_exclude_check)

	_export_fail_check = CheckBox.new()
	_export_fail_check.text = GFEditorText.text("editor.extension_manager.check_references_to_disabled_extensions")
	_export_fail_check.tooltip_text = GFEditorText.text("editor.extension_manager.with_export_exclusions_enabled_gf_fails_the_check")
	option_row.add_child(_export_fail_check)

	var filter_row: HBoxContainer = GFEditorWorkspaceUI.make_toolbar()
	add_child(filter_row)

	_search_field = LineEdit.new()
	_search_field.placeholder_text = GFEditorText.text("editor.extension_manager.search_by_name_id_or_tag")
	_search_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_connect_signal_checked(_search_field.text_changed, _on_search_changed)
	filter_row.add_child(_search_field)

	var split: HSplitContainer = HSplitContainer.new()
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(split)

	var list_panel: VBoxContainer = VBoxContainer.new()
	list_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(list_panel)

	list_panel.add_child(_create_header_row())

	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_panel.add_child(scroll)

	_extension_rows = VBoxContainer.new()
	_extension_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_extension_rows)

	_details_output = RichTextLabel.new()
	_details_output.custom_minimum_size = Vector2(0.0, DETAILS_MIN_HEIGHT)
	_details_output.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_details_output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_details_output.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART as TextServer.AutowrapMode
	_details_output.selection_enabled = true
	_details_output.scroll_active = true
	split.add_child(_details_output)

	_status_label = GFEditorWorkspaceUI.make_summary_label()
	add_child(_status_label)


## 创建包含启用、名称、类型、发行版、扩展版本和状态列标题的行。
## [br]
## @api private
func _create_header_row() -> Control:
	var row: HBoxContainer = HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	row.add_child(
		_create_header_label(
			GFEditorText.text("editor.extension_manager.enabled"),
			CHECK_COLUMN_WIDTH
		)
	)
	var name_label: Label = _create_header_label(
		GFEditorText.text("editor.common.extension"),
		0.0
	)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	row.add_child(
		_create_header_label(
			GFEditorText.text("editor.common.type"),
			KIND_COLUMN_WIDTH
		)
	)
	row.add_child(
		_create_header_label(
			GFEditorText.text("editor.extension_manager.release"),
			VERSION_COLUMN_WIDTH
		)
	)
	row.add_child(
		_create_header_label(
			GFEditorText.text("editor.extension_manager.extension_version"),
			EXTENSION_VERSION_COLUMN_WIDTH
		)
	)
	row.add_child(
		_create_header_label(
			GFEditorText.text("editor.common.state"),
			STATUS_COLUMN_WIDTH
		)
	)
	return row


## 创建表头标签，并在 width 大于零时设置其最小列宽。
## [br]
## @api private
func _create_header_label(text: String, width: float) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.modulate = Color(
		0.75,
		0.75,
		0.75
	)
	if width > 0.0:
		label.custom_minimum_size = Vector2(width, 0.0)
	return label


## 重载清单、选择模式与扩展设置，更新 preset、列表、详情和状态显示。
## [br]
## @api private
func _refresh_extensions() -> void:
	_extension_checks.clear()
	_selection_by_id.clear()
	_clear_extension_rows()

	_manifests = GFExtensionSettingsBase.get_all_manifests()
	_selection_mode = GFExtensionSettingsBase.get_extension_selection_mode()
	_preset_paths = GFExtensionSettingsBase.get_extension_preset_paths()
	_refresh_preset_options()
	var enabled_ids: Array[String] = GFExtensionSettingsBase.resolve_extension_dependencies(
		GFExtensionSettingsBase.get_enabled_extension_ids(),
		_manifests
	)
	for manifest: GFExtensionManifest in _manifests:
		_selection_by_id[manifest.id] = enabled_ids.has(manifest.id)

	_auto_install_check.button_pressed = GFExtensionSettingsBase.should_auto_install_enabled_installers()
	_export_exclude_check.button_pressed = GFExtensionSettingsBase.should_export_exclude_disabled_extensions()
	_export_fail_check.button_pressed = GFExtensionSettingsBase.should_fail_export_on_disabled_extension_references()
	_invalidate_usage_report()

	_refresh_visible_extension_rows()

	if not _manifests.is_empty():
		_show_manifest_details(_manifests[0])
	else:
		_details_output.text = GFEditorText.text("editor.extension_manager.no_gf_extensions_found")
	_set_selection_status()
	_saved_draft = _capture_draft()


## 清除扩展清单缓存，再重新载入并刷新面板。
## [br]
## @api private
func _reload_extensions() -> void:
	GFExtensionSettingsBase.clear_manifest_cache()
	_refresh_extensions()


## 按当前搜索过滤清单并重建可见扩展行；无匹配项时显示提示标签。
## [br]
## @api private
func _refresh_visible_extension_rows() -> void:
	_extension_checks.clear()
	_clear_extension_rows()

	var visible_manifests: Array[GFExtensionManifest] = _get_visible_manifests()
	var last_kind: String = ""
	for manifest: GFExtensionManifest in visible_manifests:
		if manifest.kind != last_kind:
			_add_group_header(manifest.kind)
			last_kind = manifest.kind
		_add_extension_row(
			manifest,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
				_selection_by_id,
				manifest.id,
				false
			)
		)

	if visible_manifests.is_empty():
		var empty_label: Label = Label.new()
		empty_label.text = GFEditorText.text("editor.extension_manager.no_matching_extensions")
		empty_label.modulate = Color(
			0.65,
			0.65,
			0.65
		)
		_extension_rows.add_child(empty_label)


## 从列表容器移除所有行子节点并排队释放。
## [br]
## @api private
func _clear_extension_rows() -> void:
	for child: Node in _extension_rows.get_children():
		_extension_rows.remove_child(child)
		child.queue_free()


## 向列表添加显示指定扩展类型名称的分组标题。
## [br]
## @api private
func _add_group_header(kind: String) -> void:
	var label: Label = Label.new()
	label.text = _format_kind(kind)
	label.modulate = Color(
		0.85,
		0.85,
		0.85
	)
	label.custom_minimum_size = Vector2(0.0, 28.0)
	_extension_rows.add_child(label)


## 创建扩展行控件并连接选择、详情按钮，记录对应的启用复选框。
## [br]
## @api private
func _add_extension_row(manifest: GFExtensionManifest, enabled: bool) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.custom_minimum_size = Vector2(0.0, EXTENSION_ROW_MIN_HEIGHT)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_extension_rows.add_child(row)

	var check: CheckBox = CheckBox.new()
	check.button_pressed = enabled
	check.tooltip_text = manifest.id
	check.custom_minimum_size = Vector2(CHECK_COLUMN_WIDTH, 0.0)
	_connect_signal_checked(
		check.toggled,
		_on_extension_toggled.bind(manifest.id)
	)
	row.add_child(check)
	_extension_checks[manifest.id] = check

	var name_button: Button = Button.new()
	name_button.flat = true
	name_button.text = _manifest_text(manifest, manifest.display_name)
	name_button.tooltip_text = (
		"%s\n%s"
		% [manifest.id, _manifest_text(manifest, manifest.description)]
	)
	name_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_connect_signal_checked(
		name_button.pressed,
		_show_manifest_details.bind(manifest)
	)
	row.add_child(name_button)

	var kind_label: Label = Label.new()
	kind_label.text = _format_kind(manifest.kind)
	kind_label.custom_minimum_size = Vector2(KIND_COLUMN_WIDTH, 0.0)
	row.add_child(kind_label)

	var version_label: Label = Label.new()
	version_label.text = manifest.version
	version_label.custom_minimum_size = Vector2(VERSION_COLUMN_WIDTH, 0.0)
	row.add_child(version_label)

	var extension_version_label: Label = Label.new()
	extension_version_label.text = manifest.extension_version if not manifest.extension_version.is_empty() else "-"
	extension_version_label.custom_minimum_size = Vector2(EXTENSION_VERSION_COLUMN_WIDTH, 0.0)
	row.add_child(extension_version_label)

	var status_label: Label = Label.new()
	var diagnostics: Array[Dictionary] = GFExtensionManifest.validate(manifest)
	status_label.text = GFEditorText.text("editor.common.valid") if diagnostics.is_empty() else GFEditorText.text("editor.common.invalid")
	status_label.tooltip_text = _join_strings(_present_issues(diagnostics))
	status_label.custom_minimum_size = Vector2(STATUS_COLUMN_WIDTH, 0.0)
	row.add_child(status_label)


## 写入当前选择与选项并保存；保存失败时显示错误且不刷新面板状态。
## [br]
## @api private
func _apply_selection() -> void:
	var _saved: bool = _save_selection()


## 保存成功后发起统一刷新，不能将排队接纳解释为应用成功。
## [br]
## @api private
func _save_and_apply() -> void:
	if _editor_context == null:
		_set_status(GFEditorText.text("editor.extension_manager.the_editor_context_is_unavailable_changes_cannot_be"))
		return
	if not _save_selection():
		return
	var _requested: Dictionary = _editor_context.request_editor_contribution_refresh()
	_update_apply_status()


## 写入并持久化草稿，失败时保留草稿和错误，不请求刷新。
## [br]
## @api private
func _save_selection() -> bool:
	if _context_was_bound and _editor_context == null:
		_set_status(GFEditorText.text("editor.extension_manager.access_to_this_page_was_revoked_your_draft"))
		return false
	_write_selection_to_project_settings()
	var save_error: Error = _save_project_settings()
	if save_error != OK:
		_set_status(GFEditorText.text("editor.extension_manager.save_failed_the_in_memory_settings_have_not") % error_string(save_error))
		return false
	_refresh_extensions()
	_set_status(GFEditorText.text("editor.extension_manager.extension_settings_saved_choose_save_and_apply_or"))
	_update_apply_status()
	return true


## 捕获当前草稿值，比较不依赖设置变化信号的到达时机。
## [br]
## @api private
func _capture_draft() -> Dictionary:
	return {
		"mode": _selection_mode,
		"ids": _get_selected_enabled_ids(),
		"auto_install": _auto_install_check.button_pressed,
		"export_exclude": _export_exclude_check.button_pressed,
		"export_fail": _export_fail_check.button_pressed,
		"preset_paths": _preset_paths.duplicate(),
	}


## 显示实际应用结果；完整应用只保证贡献记录和立即注册工具，不保证延迟加载页面或运行时 Installer。
## [br]
## @api private
func _update_apply_status() -> void:
	if _apply_status_label == null:
		return
	if _editor_context == null:
		_apply_status_label.text = GFEditorText.text("editor.extension_manager.editor_contributions_context_unavailable")
		return
	var report: Dictionary = _editor_context.get_editor_contribution_apply_report()
	var status: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		report,
		"status",
		"failed"
	)
	var labels: Dictionary = {
		"pending": GFEditorText.text("editor.extension_manager.pending"),
		"applied": GFEditorText.text("editor.extension_manager.applied"),
		"partial": GFEditorText.text("editor.extension_manager.partially_applied"),
		"failed": GFEditorText.text("editor.extension_manager.apply_failed"),
	}
	var label: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		labels,
		status,
		GFEditorText.text("editor.extension_manager.apply_failed")
	)
	var issues: Array[String] = GFEditorText.report_list(
		"",
		report,
		"issues"
	)
	_apply_status_label.text = (
		GFEditorText.text("editor.extension_manager.editor_contributions_generation")
		% [
			label,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(report, "generation"),
			GFEditorText.text("editor.extension_manager.reason") % _join_strings(issues) if not issues.is_empty() else "",
		]
	)


## 按默认或显式选择模式写入扩展 ID，并写入 installer 与导出选项。
## [br]
## @api private
func _write_selection_to_project_settings() -> void:
	if _selection_mode == GFExtensionSettingsBase.SELECTION_MODE_DEFAULT:
		GFExtensionSettingsBase.use_default_extension_selection()
	else:
		GFExtensionSettingsBase.set_enabled_extension_ids(
			_get_selected_enabled_ids(),
			true
		)
	GFExtensionSettingsBase.set_auto_install_enabled_installers(_auto_install_check.button_pressed)
	GFExtensionSettingsBase.set_export_exclude_disabled_extensions(_export_exclude_check.button_pressed)
	GFExtensionSettingsBase.set_fail_export_on_disabled_extension_references(_export_fail_check.button_pressed)
	GFExtensionSettingsBase.set_extension_preset_paths(_preset_paths)


## 将当前所有清单项设为给定启用值并切换到显式选择模式。
## [br]
## @api private
func _set_all_enabled(enabled: bool) -> void:
	_selection_mode = GFExtensionSettingsBase.SELECTION_MODE_EXPLICIT
	for manifest: GFExtensionManifest in _manifests:
		_selection_by_id[manifest.id] = enabled
	_invalidate_usage_report()
	_refresh_visible_extension_rows()
	_refresh_selected_manifest_details()
	_set_status(GFEditorText.text("editor.extension_manager.selection_updated_save_it_then_refresh_gf_editor"))


## 将选择模式切回默认，并按默认启用 ID 更新当前清单选择。
## [br]
## @api private
func _restore_default_selection() -> void:
	_selection_mode = GFExtensionSettingsBase.SELECTION_MODE_DEFAULT
	var default_ids: Array[String] = GFExtensionSettingsBase.get_default_enabled_extension_ids()
	for manifest: GFExtensionManifest in _manifests:
		_selection_by_id[manifest.id] = default_ids.has(manifest.id)
	_invalidate_usage_report()
	_refresh_visible_extension_rows()
	_refresh_selected_manifest_details()
	_set_status(GFEditorText.text("editor.extension_manager.default_selection_restored_save_it_then_refresh_gf"))


## 重新填充组合下拉框的名称、ID 元数据与说明提示，并按条目数设置禁用状态。
## [br]
## @api private
func _refresh_preset_options() -> void:
	if _preset_option == null:
		return

	_preset_option.clear()
	_presets.clear()
	var snapshot: Dictionary = _PRESET_DISCOVERY.get_snapshot(_manifests, _preset_paths)
	for value: Variant in _GF_VARIANT_ACCESS_SCRIPT.get_option_array(snapshot, "presets"):
		if value is GFExtensionPreset:
			var discovered_preset: GFExtensionPreset = value
			_presets.append(discovered_preset)
	for preset: GFExtensionPreset in _presets:
		var item_index: int = _preset_option.item_count
		_preset_option.add_item(_preset_text(preset, preset.display_name))
		_preset_option.set_item_metadata(
			item_index,
			String(preset.id)
		)
		_preset_option.set_item_tooltip(
			item_index,
			_preset_text(preset, preset.description)
		)
	_preset_option.disabled = _preset_option.item_count == 0


## 读取当前组合 ID；无可选 ID 时显示提示，否则应用该组合。
## [br]
## @api private
func _apply_selected_preset() -> void:
	var preset_id: StringName = _get_selected_preset_id()
	if preset_id == &"":
		_set_status(GFEditorText.text("editor.extension_manager.no_extension_preset_is_available_to_apply"))
		return

	var _applied: bool = _apply_extension_preset_by_id(preset_id)


## 确保组合文件对话框存在后打开它；创建失败时更新状态文本。
## [br]
## @api private
func _open_preset_file_dialog() -> void:
	if not _can_edit_preset_paths():
		return
	_ensure_preset_file_dialog()
	if _preset_file_dialog == null:
		_set_status(GFEditorText.text("editor.extension_manager.could_not_open_the_extension_preset_file_picker"))
		return

	_preset_file_dialog.popup_centered_ratio(0.5)


## 在对话框尚不可用时创建 JSON 文件选择器并连接 file_selected 信号。
## [br]
## @api private
func _ensure_preset_file_dialog() -> void:
	if _preset_file_dialog != null and is_instance_valid(_preset_file_dialog):
		return

	_preset_file_dialog = FileDialog.new()
	_preset_file_dialog.title = GFEditorText.text("editor.extension_manager.select_a_gf_extension_preset_json_file")
	_preset_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_preset_file_dialog.access = FileDialog.ACCESS_RESOURCES
	_preset_file_dialog.filters = PackedStringArray(["*.json ; " + GFEditorText.text("editor.file.json_files")])
	add_child(_preset_file_dialog)
	_connect_signal_checked(_preset_file_dialog.file_selected, _on_preset_file_selected)


## 将有效项目 preset 加入页面草稿，保存前不写入全局设置。
## [br]
## @api private
func _add_extension_preset_path(path: String) -> bool:
	if not _can_edit_preset_paths():
		return false
	var normalized_path: String = GFPathTools.normalize_resource_path(path)
	if (
		not normalized_path.begins_with("res://")
		or normalized_path.get_extension().to_lower() != "json"
		or _preset_paths.has(normalized_path)
	):
		_set_status(GFEditorText.text("editor.extension_manager.this_extension_preset_file_is_invalid_or_already"))
		return false
	var preset: GFExtensionPreset = GFExtensionPreset.from_json_file(normalized_path)
	if preset == null or not preset.is_valid():
		_set_status(GFEditorText.text("editor.extension_manager.this_extension_preset_file_is_invalid_or_already"))
		return false

	_preset_paths.append(normalized_path)
	_refresh_preset_options()
	_set_status(GFEditorText.text("editor.extension_manager.extension_preset_file_added_save_the_settings_then"))
	return true


## 移除当前选择的项目 preset 路径；空选择、内置组合或移除失败时返回 false。
## [br]
## @api private
func _remove_selected_preset_path() -> bool:
	if not _can_edit_preset_paths():
		return false
	var preset_id: StringName = _get_selected_preset_id()
	if preset_id == &"":
		_set_status(GFEditorText.text("editor.extension_manager.no_extension_preset_is_available_to_remove"))
		return false

	var preset: GFExtensionPreset = _get_draft_preset(preset_id)
	if preset == null or preset.source_path.is_empty():
		_set_status(GFEditorText.text("editor.extension_manager.built_in_extension_presets_cannot_be_removed"))
		return false

	if not _preset_paths.has(preset.source_path):
		_set_status(GFEditorText.text("editor.extension_manager.the_extension_preset_file_path_does_not_exist"))
		return false

	_preset_paths.erase(preset.source_path)
	_refresh_preset_options()
	_set_status(GFEditorText.text("editor.extension_manager.extension_preset_file_removed_save_the_settings_then"))
	return true


## 读取并校验组合、解析其依赖选择，再更新当前选择图和详情显示。
## [br]
## @api private
func _apply_extension_preset_by_id(preset_id: StringName) -> bool:
	var preset: GFExtensionPreset = _get_draft_preset(preset_id)
	if preset == null:
		_set_status(GFEditorText.text("editor.extension_manager.the_extension_preset_is_missing_or_failed_validation"))
		return false

	var enabled_ids: Array[String] = GFExtensionSettingsBase.resolve_extension_dependencies(preset.extension_ids, _manifests)
	_selection_mode = GFExtensionSettingsBase.SELECTION_MODE_EXPLICIT
	for manifest: GFExtensionManifest in _manifests:
		_selection_by_id[manifest.id] = enabled_ids.has(manifest.id)
	_invalidate_usage_report()
	_refresh_visible_extension_rows()
	_refresh_selected_manifest_details()
	_set_status(GFEditorText.text("editor.extension_manager.extension_preset_selected_save_it_then_refresh_gf") % _preset_text(preset, preset.display_name))
	return true


## 撤销后拒绝组合文件操作，包括已经打开的对话框迟到信号。
## [br]
## @api private
func _can_edit_preset_paths() -> bool:
	if _context_was_bound and _editor_context == null:
		_set_status(GFEditorText.text("editor.extension_manager.access_to_this_page_was_revoked_restore_the"))
		return false
	return true


## 从页面自己的发现快照查找组合，避免混入尚未保存的全局设置。
## [br]
## @api private
func _get_draft_preset(preset_id: StringName) -> GFExtensionPreset:
	for preset: GFExtensionPreset in _presets:
		if preset.id == preset_id:
			return preset
	return null


## 将指定清单的元数据、校验错误和可用引用风险写入详情文本。
## [br]
## @api private
func _show_manifest_details(manifest: GFExtensionManifest) -> void:
	_selected_manifest_id = manifest.id
	var diagnostics: Array[Dictionary] = GFExtensionManifest.validate(manifest)

	var lines: PackedStringArray = PackedStringArray()
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.name") % _manifest_text(manifest, manifest.display_name)
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.id") % manifest.id
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.release_version") % manifest.version
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.extension_version.extension_version") % (manifest.extension_version if not manifest.extension_version.is_empty() else "-")
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.type") % _format_kind(manifest.kind)
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.enabled_by_default") % (GFEditorText.text("editor.common.yes") if manifest.enabled_by_default else GFEditorText.text("editor.common.no"))
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.currently_enabled") % (
			GFEditorText.text("editor.common.yes") if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
				_selection_by_id,
				manifest.id,
				false
			) else GFEditorText.text("editor.common.no")
		)
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.status") % (GFEditorText.text("editor.common.valid") if diagnostics.is_empty() else GFEditorText.text("editor.common.invalid"))
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.root_directory") % manifest.root_path
	)
	_append_packed_string(lines, "")
	_append_packed_string(
		lines,
		_manifest_text(manifest, manifest.description)
	)
	_append_packed_string(lines, "")
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.dependencies") % _format_dependencies(manifest.dependencies)
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.installer") % _format_string_array(manifest.installer_paths)
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.workspace_short_label") % (_manifest_text(manifest, manifest.editor_dock_short_label) if not manifest.editor_dock_short_label.is_empty() else "-")
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.workspace_order") % manifest.editor_dock_order
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.contribution_file")
	)
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.tags") % _format_string_array(manifest.tags)
	)
	_append_usage_warning_lines(lines, manifest)

	var errors: Array[String] = _present_issues(diagnostics)
	if not errors.is_empty():
		_append_packed_string(lines, "")
		_append_packed_string(
			lines,
			GFEditorText.text("editor.extension_manager.validation_issues")
		)
		for error: String in errors:
			_append_packed_string(
				lines,
				"- %s" % error
			)

	_details_output.text = "\n".join(lines)


## 仅内置清单使用 GF 提供的名称和说明，外部清单保留项目文案。
## [br]
## @api private
func _manifest_text(manifest: GFExtensionManifest, value: String) -> String:
	if value.begins_with("@gf:"):
		return GFEditorText.display(value)
	var extension_id: String = manifest.id.trim_prefix("gf.")
	if manifest.source_path == GFExtensionCatalog.EXTENSIONS_PATH.path_join(extension_id).path_join("gf_extension.json"):
		return GFEditorText.report(extension_id, value)
	return value


## 项目 preset 的名称与描述属于项目；动态内置 preset 使用内核的显示词条。
## [br]
## @api private
func _preset_text(preset: GFExtensionPreset, value: String) -> String:
	if value.begins_with("@gf:"):
		return GFEditorText.display(value)
	if preset.source_path.is_empty():
		return GFEditorText.report("editor", value)
	return value


## 返回通过当前搜索条件的清单子集，保持原清单顺序。
## [br]
## @api private
func _get_visible_manifests() -> Array[GFExtensionManifest]:
	var result: Array[GFExtensionManifest] = []
	for manifest: GFExtensionManifest in _manifests:
		if not _matches_search(manifest):
			continue
		result.append(manifest)
	return result


## 将名称、ID、说明、类型和标签拼合后与去空格转小写的查询文本比较。
## [br]
## @api private
func _matches_search(manifest: GFExtensionManifest) -> bool:
	if _search_field == null:
		return true

	var query: String = _search_field.text.strip_edges().to_lower()
	if query.is_empty():
		return true

	var haystack: String = (
		"%s %s %s %s %s"
		% [
			_manifest_text(manifest, manifest.display_name),
			manifest.id,
			_manifest_text(manifest, manifest.description),
			manifest.kind,
			_join_strings(manifest.tags),
		]
	)
	return haystack.to_lower().contains(query)


## 收集当前选择字典中已启用的清单 ID，并按字母顺序排序。
## [br]
## @api private
func _get_selected_enabled_ids() -> Array[String]:
	var ids: Array[String] = []
	for manifest: GFExtensionManifest in _manifests:
		if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			_selection_by_id,
			manifest.id,
			false
		):
			ids.append(manifest.id)
	ids.sort()
	return ids


## 当前组合选择无效时返回空 StringName，否则将选中项元数据转换为 ID。
## [br]
## @api private
func _get_selected_preset_id() -> StringName:
	if (
		_preset_option == null
		or _preset_option.item_count == 0
		or _preset_option.selected < 0
	):
		return &""

	var raw_id: Variant = _preset_option.get_item_metadata(_preset_option.selected)
	return StringName(_GF_VARIANT_ACCESS_SCRIPT.to_text(raw_id))


## 返回当前选择字典中未启用的清单。
## [br]
## @api private
func _get_disabled_manifests_from_selection() -> Array[GFExtensionManifest]:
	var manifests: Array[GFExtensionManifest] = []
	for manifest: GFExtensionManifest in _manifests:
		if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			_selection_by_id,
			manifest.id,
			false
		):
			manifests.append(manifest)
	return manifests


## 构造管理面板引用审计参数，包含忽略根目录与每个扩展的引用上限。
## [br]
## @api private
func _make_usage_audit_options() -> Dictionary:
	return {
		"ignored_roots": USAGE_AUDIT_IGNORED_ROOTS,
		"max_references_per_extension": 20,
		"respect_gdignore": true,
	}


## 捕获当前禁用清单与审计选项，创建不执行文件 I/O 的单次会话。
## [br]
## @api private
func _refresh_usage_report() -> void:
	_usage_task = GFExtensionUsageAuditBase.new()
	var _accepted: bool = _usage_task.start(
		_get_disabled_manifests_from_selection(),
		_make_usage_audit_options()
	)


## 推进扫描输入代次；已有报告首次过期时更新过期标记、选中扩展详情与状态。
## [br]
## @api private
func _invalidate_usage_report() -> void:
	_usage_input_generation += 1
	var had_task: bool = _usage_task != null
	_discard_usage_task()
	if _usage_task != null:
		return
	if had_task:
		_usage_report_stale = true
		_usage_cancelled = false
		_refresh_selected_manifest_details()
		_set_selection_status()
		return
	if _usage_report.is_empty() or _usage_report_stale:
		return
	_usage_report_stale = true
	_refresh_selected_manifest_details()
	_set_selection_status()


## 根据报告缺失、失效、扫描不完整或引用计数生成状态说明。
## [br]
## @api private
func _format_usage_status() -> String:
	if _usage_task != null:
		return _format_usage_progress(_usage_task.get_progress())
	if _usage_report_stale:
		return GFEditorText.text("editor.extension_manager.reference_audit_is_stale_the_selection_settings_or")
	if _usage_cancelled:
		return GFEditorText.text("editor.extension_manager.reference_audit_canceled_no_results_were_published_you")
	if _usage_report.is_empty():
		return GFEditorText.text("editor.extension_manager.references_have_not_been_scanned_choose_scan_references")
	var reference_count: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		_usage_report,
		"reference_count",
		0
	)
	if (
		_GF_VARIANT_ACCESS_SCRIPT.get_option_bool(_usage_report, "partial_scan")
		or _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(_usage_report, "budget_exceeded")
		or _GF_VARIANT_ACCESS_SCRIPT.get_option_int(_usage_report, "issue_count") > 0
		or (
			not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(_usage_report, "ok")
			and reference_count == 0
		)
	):
		return GFEditorText.text("editor.extension_manager.incomplete_reference_count") % reference_count
	if reference_count > 0:
		return GFEditorText.text("editor.extension_manager.reference_scan_complete_found_disabled_extension_references") % reference_count
	return GFEditorText.text("editor.extension_manager.reference_scan_complete_no_direct_references_to_disabled")


## 对禁用清单追加审计状态及其引用明细，最多列出前 8 条路径和行号。
## [br]
## @api private
func _append_usage_warning_lines(lines: PackedStringArray, manifest: GFExtensionManifest) -> void:
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		_selection_by_id,
		manifest.id,
		false
	):
		return
	_append_packed_string(lines, "")
	_append_packed_string(
		lines,
		_format_usage_status()
	)
	if _usage_report.is_empty() or _usage_report_stale:
		return

	_append_usage_scope_lines(lines)
	var extensions: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			_usage_report,
			"extensions",
			{}
		)
	)
	if not extensions.has(manifest.id):
		return

	var extension_report: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(extensions[manifest.id])
	if extension_report.is_empty():
		return

	_append_packed_string(lines, "")
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.reference_risk_project_references_still_point_directly_to") % _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
			extension_report,
			"reference_count",
			0
		)
	)
	var references: Array = _GF_VARIANT_ACCESS_SCRIPT.as_array(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			extension_report,
			"references",
			[]
		)
	)
	for i: int in range(
		mini(
			references.size(),
			8
		)
	):
		var reference: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.as_dictionary(references[i])
		if reference.is_empty():
			continue
		_append_packed_string(
			lines,
			"- %s:%d"
			% [
				_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
					reference,
					"path",
					""
				),
				_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
					reference,
					"line",
					0
				),
			]
		)
	if references.size() > 8:
		_append_packed_string(
			lines,
			GFEditorText.text("editor.extension_manager.more_references_not_shown") % (references.size() - 8)
		)


## 显示审计实际覆盖声明；各组只展示前八条路径并明确截断，不把排除目录当作已扫描。
## [br]
## @api private
func _append_usage_scope_lines(lines: PackedStringArray) -> void:
	var scope: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(_usage_report, "scope")
	if scope.is_empty():
		return
	_append_packed_string(
		lines,
		GFEditorText.text("editor.extension_manager.scan_scope") % (GFEditorText.text("editor.extension_manager.respect") if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(scope, "respect_gdignore") else GFEditorText.text("editor.extension_manager.ignore"))
	)
	var labels: Dictionary = {
		"ignored_directories": GFEditorText.text("editor.extension_manager.directories_skipped"),
		"additional_scan_files": GFEditorText.text("editor.extension_manager.explicitly_included_files"),
		"dependency_files": GFEditorText.text("editor.extension_manager.additional_dependencies_in_scope"),
	}
	for key: String in labels:
		var paths: Array[String] = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(scope, key)
		_append_packed_string(
			lines,
			"%s：%d"
			% [labels[key], paths.size()]
		)
		for index: int in range(
			mini(
				paths.size(),
				8
			)
		):
			_append_packed_string(
				lines,
				"- " + paths[index]
			)
		if paths.size() > 8:
			_append_packed_string(
				lines,
				GFEditorText.text("editor.extension_manager.more_items_not_shown") % (paths.size() - 8)
			)


## 将 GF 标准类型和扩展类型映射为界面中文标签。
## [br]
## @api private
func _format_kind(kind: String) -> String:
	match kind:
		GFExtensionManifest.KIND_EXTENSION:
			return GFEditorText.text("editor.common.extension")
		GFExtensionManifest.KIND_STANDARD:
			return GFEditorText.text("editor.extension_manager.standard")
		_:
			return kind


## 将依赖 ID 转为显示名称；空数组显示“无”。
## [br]
## @api private
func _format_dependencies(values: Array[String]) -> String:
	if values.is_empty():
		return GFEditorText.text("editor.common.none")

	var labels: PackedStringArray = PackedStringArray()
	for value: String in values:
		match value:
			"gf.kernel":
				_append_packed_string(
					labels,
					GFEditorText.text("editor.extensions.kernel")
				)
			"gf.standard":
				_append_packed_string(
					labels,
					GFEditorText.text("editor.extensions.standard")
				)
			_:
				_append_packed_string(labels, value)
	return ", ".join(labels)


## 将字符串数组以逗号和空格连接；空数组显示“无”。
## [br]
## @api private
func _format_string_array(values: Array[String]) -> String:
	if values.is_empty():
		return GFEditorText.text("editor.common.none")
	return _join_strings(values)


## 将框架验证消息投影为当前语言，保留调用方提供的未知原因。
## [br]
## @api private
func _present_issues(values: Array[Dictionary]) -> Array[String]:
	var result: Array[String] = []
	for value: Dictionary in values:
		result.append(GFEditorText.present_diagnostic(value))
	return result


## 复制字符串数组到 PackedStringArray 后以逗号和空格连接。
## [br]
## @api private
func _join_strings(values: Array[String]) -> String:
	var packed: PackedStringArray = PackedStringArray()
	for value: String in values:
		_append_packed_string(packed, value)
	return ", ".join(packed)


## 汇总当前模式、已启用数量和清单总数并更新状态标签。
## [br]
## @api private
func _set_selection_status() -> void:
	var enabled_count: int = _get_selected_enabled_ids().size()
	var mode_label: String = GFEditorText.text("editor.common.default") if _selection_mode == GFExtensionSettingsBase.SELECTION_MODE_DEFAULT else GFEditorText.text("editor.extension_manager.explicit")
	_set_status(
		GFEditorText.text("editor.extension_manager.mode_of_extensions_selected")
		% [
			mode_label,
			enabled_count,
			_manifests.size(),
		]
	)


## 将指定消息与当前引用审计状态组合后交给工作区 UI 设置状态标签。
## [br]
## @api private
func _set_status(message: String) -> void:
	GFEditorWorkspaceUI.set_status(
		_status_label,
		"%s %s"
		% [message, _format_usage_status()]
	)


## 显式启动一次分步审计；撤销旧任务后捕获输入代次，输入变化时不发布任何候选结果。
## [br]
## @api private
func _scan_disabled_extension_references() -> void:
	if _context_was_bound and _editor_context == null:
		return
	_discard_usage_task()
	if _usage_task != null:
		return
	_usage_report = {}
	_usage_report_stale = false
	_usage_cancelled = false
	_usage_task_generation = _usage_input_generation
	_refresh_usage_report()
	if _usage_task_generation != _usage_input_generation:
		_discard_usage_task()
		_usage_report_stale = true
	_update_usage_buttons()
	_refresh_selected_manifest_details()
	_set_selection_status()


## 每帧推进真实会话，调用返回后再次核对任务身份和输入代次，防止同步重入发布旧结果。
## [br]
## @api private
func _step_usage_scan() -> void:
	var task: GFExtensionUsageAuditBase = _usage_task
	if task == null:
		return
	if _usage_task_generation != _usage_input_generation:
		_invalidate_usage_report()
		return
	var finished: bool = task.step()
	if task != _usage_task:
		return
	if _usage_task_generation != _usage_input_generation:
		_invalidate_usage_report()
		return
	if finished:
		_usage_report = task.take_result()
		_usage_task = null
		_update_usage_buttons()
		_refresh_selected_manifest_details()
	_set_selection_status()


## 先解除当前任务所有权再取消旧实例，避免取消过程中的重入误清新会话。
## [br]
## @api private
func _discard_usage_task() -> void:
	var task: GFExtensionUsageAuditBase = _usage_task
	_usage_task = null
	_update_usage_buttons()
	if task != null:
		task.cancel()


## 用户取消或隐藏页面时清除候选证据并允许重新扫描。
## [br]
## @api private
func _cancel_usage_scan() -> void:
	if _usage_task == null:
		return
	_discard_usage_task()
	if _usage_task != null:
		return
	_usage_report = {}
	_usage_report_stale = false
	_usage_cancelled = true
	_refresh_selected_manifest_details()
	_set_selection_status()


## 按实际会话与页面权限更新按钮，取消不改变扩展选择或保存状态。
## [br]
## @api private
func _update_usage_buttons() -> void:
	_usage_scan_button.disabled = (
		_usage_task != null
		or (
			_context_was_bound
			and _editor_context == null
		)
	)
	_usage_cancel_button.disabled = _usage_task == null


## 隐藏独立工作区 Window 也属于不可见，不能只检查 CanvasItem 祖先。
## [br]
## @api private
func _usage_view_visible() -> bool:
	if not is_inside_tree() or not is_visible_in_tree():
		return false
	var window: Window = get_window()
	return window == null or window.visible


## 阶段文本由页面拥有；展示真实枚举、读取和行计数，不为未知总量推算百分比。
## [br]
## @api private
func _format_usage_progress(progress: Dictionary) -> String:
	var labels: Dictionary = {
		"idle": GFEditorText.text("editor.extension_manager.prepare"),
		"class_names": GFEditorText.text("editor.extension_manager.checking_extension_class_names"),
		"enumerate": GFEditorText.text("editor.extension_manager.listing_project_files"),
		"read": GFEditorText.text("editor.extension_manager.read_files"),
		"dependencies": GFEditorText.text("editor.extension_manager.read_dependencies"),
		"preprocess": GFEditorText.text("editor.extension_manager.prepare_text"),
		"match": GFEditorText.text("editor.extension_manager.match_references"),
		"finalize": GFEditorText.text("editor.extension_manager.collect_evidence"),
		"finished": GFEditorText.text("editor.extension_manager.collect_evidence"),
	}
	var phase: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(progress, "phase")
	return (
		GFEditorText.text("editor.extension_manager.reference_audit_entries_candidates_read_files_bytes_line")
		% [
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				labels,
				phase,
				GFEditorText.text("editor.extension_manager.scan")
			),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(progress, "entries"),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(progress, "candidate_files"),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(progress, "scanned_files"),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(progress, "scanned_bytes"),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(progress, "line_offset"),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(progress, "line_count"),
		]
	)


## 当前所选 ID 非空且仍在清单中时刷新对应详情文本。
## [br]
## @api private
func _refresh_selected_manifest_details() -> void:
	if _selected_manifest_id.is_empty():
		return

	for manifest: GFExtensionManifest in _manifests:
		if manifest.id == _selected_manifest_id:
			_show_manifest_details(manifest)
			return


# --- 信号处理函数 ---

## 页面隐藏即撤销未完成审计，避免隐藏页面持续占用编辑器主线程。
## [br]
## @api private
func _on_usage_visibility_changed() -> void:
	if not _usage_view_visible():
		_cancel_usage_scan()


## 将选择的文件路径登记为扩展预设路径。
## [br]
## @api private
func _on_preset_file_selected(path: String) -> void:
	var _added: bool = _add_extension_preset_path(path)


## 按最新搜索条件重建可见扩展行并更新状态。
## [br]
## @api private
func _on_search_changed(_new_text: String) -> void:
	_refresh_visible_extension_rows()
	_set_selection_status()


## 将当前扩展使用报告标记为需要重新扫描。
## [br]
## @api private
func _on_audit_inputs_changed() -> void:
	_invalidate_usage_report()


## 资源重导入或重载后使整份使用报告失效，不按传入路径缩小失效范围。
## [br]
## @api private
func _on_audit_resources_changed(_paths: PackedStringArray) -> void:
	_invalidate_usage_report()


## 更新扩展的显式启用选择并使引用报告失效；选中扩展受影响时刷新详情，提示分别保存设置和刷新编辑器贡献。
## [br]
## @api private
func _on_extension_toggled(enabled: bool, extension_id: String) -> void:
	_selection_mode = GFExtensionSettingsBase.SELECTION_MODE_EXPLICIT
	_selection_by_id[extension_id] = enabled
	_invalidate_usage_report()
	if extension_id == _selected_manifest_id:
		for manifest: GFExtensionManifest in _manifests:
			if manifest.id == extension_id:
				_show_manifest_details(manifest)
				break
	_set_status(GFEditorText.text("editor.extension_manager.selection_updated_save_it_then_refresh_gf_editor"))
