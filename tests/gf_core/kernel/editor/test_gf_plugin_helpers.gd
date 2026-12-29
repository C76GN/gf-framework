extends GutTest


# --- 常量 ---

const GF_PLUGIN_SCRIPT = preload("res://addons/gf/plugin.gd")
const GF_PLUGIN_APPLY_REPORT_SCRIPT = preload("res://addons/gf/kernel/editor/gf_plugin_apply_report.gd")
const GF_PLUGIN_ACTIONS = preload("res://addons/gf/kernel/editor/gf_plugin_actions.gd")
const GF_PLUGIN_AUTOLOAD = preload("res://addons/gf/kernel/editor/gf_plugin_autoload.gd")
const GF_PLUGIN_DEBUGGER_TOOLS = preload("res://addons/gf/kernel/editor/gf_plugin_debugger_tools.gd")
const GF_PLUGIN_DOCK_TOOLS = preload("res://addons/gf/kernel/editor/gf_plugin_dock_tools.gd")
const GF_PLUGIN_INSPECTOR_TOOLS = preload("res://addons/gf/kernel/editor/gf_plugin_inspector_tools.gd")
const GF_PLUGIN_IMPORT_TOOLS = preload("res://addons/gf/kernel/editor/gf_plugin_import_tools.gd")
const GF_PLUGIN_GLTF_DOCUMENT_TOOLS = preload("res://addons/gf/kernel/editor/gf_plugin_gltf_document_tools.gd")
const GF_PLUGIN_MENU = preload("res://addons/gf/kernel/editor/gf_plugin_menu.gd")
const GF_PLUGIN_PREVIEW_TOOLS = preload("res://addons/gf/kernel/editor/gf_plugin_preview_tools.gd")
const GF_PLUGIN_PROJECT_SETTINGS = preload("res://addons/gf/kernel/editor/gf_plugin_project_settings.gd")
const GF_PLUGIN_ACTION_DEPENDENCIES_SCRIPT = preload("res://addons/gf/kernel/editor/gf_plugin_action_dependencies.gd")
const GF_EDITOR_CONTRIBUTION_REGISTRY = preload("res://addons/gf/kernel/editor/gf_editor_contribution_registry.gd")
const GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_contribution_catalog.gd")
const GF_PLUGIN_REFRESH_STATE = preload("res://addons/gf/kernel/editor/gf_plugin_refresh_state.gd")
const GF_RESOURCE_PATH_EDITOR_PROPERTY = preload("res://addons/gf/kernel/editor/gf_resource_path_editor_property.gd")
const GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY = preload("res://addons/gf/kernel/editor/gf_resource_path_array_editor_property.gd")
const GF_RESOURCE_PATH_PICKER_CONTROL = preload("res://addons/gf/kernel/editor/gf_resource_path_picker_control.gd")
const GF_RESOURCE_PATH_HINT = preload("res://addons/gf/kernel/editor/gf_resource_path_hint.gd")
const GF_RESOURCE_PATH_INSPECTOR_PLUGIN = preload("res://addons/gf/kernel/editor/gf_resource_path_inspector_plugin.gd")
const GF_RESOURCE_PREVIEW_GENERATOR = preload("res://addons/gf/kernel/editor/gf_resource_preview_generator.gd")
const GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT = preload("res://addons/gf/kernel/editor/gf_resource_preview_source_registry.gd")
const GF_EDITOR_WORKSPACE_DOCK = preload("res://addons/gf/kernel/editor/gf_editor_workspace_dock.gd")
const GF_EDITOR_WORKSPACE_UI = preload("res://addons/gf/kernel/editor/gf_editor_workspace_ui.gd")
const GF_EDITOR_WORKSPACE_WINDOW = preload("res://addons/gf/kernel/editor/gf_editor_workspace_window.gd")
const GF_EXTENSION_MANAGER_DOCK = preload("res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd")
const GF_EXTENSION_SETTINGS_BASE = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")
const GF_VARIANT_ACCESS = preload("res://addons/gf/kernel/core/gf_variant_access.gd")
const GF_STANDARD_EDITOR_CONTRIBUTIONS_PATH: String = "res://addons/gf/standard/editor/gf_editor_contributions.json"
const GF_BUILTIN_TOOL_CONTRIBUTIONS_PATH: String = "res://addons/gf/gf_builtin_tool_contributions.json"
const GF_PROJECT_LAYOUT_EDITOR_CONTRIBUTIONS_PATH: String = ("res://addons/gf/tools/project_layout/editor/gf_editor_contributions.json")
const GF_SCENE_GROUP_EDITOR_CONTRIBUTIONS_PATH: String = ("res://addons/gf/tools/scene_groups/editor/gf_editor_contributions.json")
const _TEST_PROJECT_SETTING_PREFIX: String = "gf/test/"


# --- Godot 生命周期方法 ---

func after_each() -> void:
	_clear_test_project_settings()


# --- 测试用例 ---

func test_plugin_split_helpers_load() -> void:
	assert_not_null(GF_PLUGIN_SCRIPT, "主插件脚本应可加载。")
	assert_not_null(GF_PLUGIN_ACTIONS, "菜单动作辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_AUTOLOAD, "Autoload 辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_DEBUGGER_TOOLS, "Debugger 插件辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_DOCK_TOOLS, "Dock 辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_INSPECTOR_TOOLS, "Inspector 辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_IMPORT_TOOLS, "导入插件辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_GLTF_DOCUMENT_TOOLS, "glTF 文档扩展辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_MENU, "菜单辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_PREVIEW_TOOLS, "预览生成器辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_PROJECT_SETTINGS, "ProjectSettings 辅助脚本应可加载。")
	assert_not_null(GF_PLUGIN_ACTION_DEPENDENCIES_SCRIPT, "菜单动作依赖 provider 脚本应可加载。")
	assert_not_null(GF_EDITOR_CONTRIBUTION_REGISTRY, "编辑器贡献清单读取器脚本应可加载。")
	assert_not_null(GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT, "内置可选工具贡献 catalog 读取器脚本应可加载。")
	assert_not_null(GF_RESOURCE_PATH_EDITOR_PROPERTY, "资源路径属性编辑器脚本应可加载。")
	assert_not_null(GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY, "资源路径数组属性编辑器脚本应可加载。")
	assert_not_null(GF_RESOURCE_PATH_PICKER_CONTROL, "窗口安全的资源路径选择控件脚本应可加载。")
	assert_not_null(GF_RESOURCE_PATH_HINT, "资源路径 hint 脚本应可加载。")
	assert_not_null(GF_RESOURCE_PATH_INSPECTOR_PLUGIN, "资源路径 Inspector 脚本应可加载。")
	assert_not_null(GF_RESOURCE_PREVIEW_GENERATOR, "Resource 预览生成器脚本应可加载。")
	assert_not_null(GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT, "Resource 预览来源注册表脚本应可加载。")
	assert_not_null(GF_EDITOR_WORKSPACE_UI, "工作区页面 UI 辅助脚本应可加载。")
	assert_not_null(GF_EDITOR_WORKSPACE_WINDOW, "独立工作区窗口脚本应可加载。")


func test_editor_workspace_ui_builds_common_page_chrome() -> void:
	var page: VBoxContainer = VBoxContainer.new()
	GF_EDITOR_WORKSPACE_UI.apply_page_root(page)

	var toolbar: HBoxContainer = GF_EDITOR_WORKSPACE_UI.make_toolbar()
	var state: WorkspaceButtonState = WorkspaceButtonState.new()
	var button: Button = GF_EDITOR_WORKSPACE_UI.make_button(
		"刷新",
		"重新加载。",
		_mark_workspace_ui_button_pressed.bind(state)
	)
	var summary: Label = GF_EDITOR_WORKSPACE_UI.make_summary_label("准备就绪")
	var empty: Label = GF_EDITOR_WORKSPACE_UI.make_empty_label("暂无内容")
	var details: TextEdit = GF_EDITOR_WORKSPACE_UI.make_details_output(96.0)

	button.pressed.emit()
	GF_EDITOR_WORKSPACE_UI.set_status(
		summary,
		"完成",
		GF_EDITOR_WORKSPACE_UI.OK_TEXT_COLOR
	)

	assert_true(page.clip_contents, "工作区页面根控件应裁剪自身内容。")
	assert_eq(
		page.size_flags_horizontal,
		Control.SIZE_EXPAND_FILL,
		"工作区页面根控件应横向填充。"
	)
	assert_eq(
		page.size_flags_vertical,
		Control.SIZE_EXPAND_FILL,
		"工作区页面根控件应纵向填充。"
	)
	assert_eq(
		toolbar.size_flags_horizontal,
		Control.SIZE_EXPAND_FILL,
		"通用工具栏应横向填充。"
	)
	assert_eq(
		toolbar.get_theme_constant("separation"),
		GF_EDITOR_WORKSPACE_UI.TOOLBAR_SEPARATION,
		"通用工具栏应使用统一间距。"
	)
	assert_eq(
		state.count,
		1,
		"通用按钮应连接按下回调。"
	)
	assert_eq(
		summary.text,
		"完成",
		"通用状态写入应更新文本。"
	)
	assert_eq(
		summary.modulate,
		Color.WHITE,
		"语义颜色不应乘到主题背景或子控件上。"
	)
	assert_eq(
		summary.get_theme_color("font_color"),
		GF_EDITOR_WORKSPACE_UI.OK_TEXT_COLOR,
		"无编辑器主题时保留语义颜色后备值。"
	)
	assert_eq(
		empty.modulate,
		Color.WHITE,
		"空状态使用主题文字颜色。"
	)
	assert_false(details.editable, "详情输出框应只读。")
	assert_eq(
		details.custom_minimum_size.y,
		96.0,
		"详情输出框应接受页面自定义高度。"
	)
	assert_eq(
		GF_EDITOR_WORKSPACE_UI.get_report_color({ "error_count": 1 }),
		GF_EDITOR_WORKSPACE_UI.ERROR_TEXT_COLOR,
		"错误报告应映射错误色。"
	)
	assert_eq(
		GF_EDITOR_WORKSPACE_UI.get_report_color({ "warning_count": 1 }),
		GF_EDITOR_WORKSPACE_UI.WARNING_TEXT_COLOR,
		"警告报告应映射警告色。"
	)
	assert_eq(
		GF_EDITOR_WORKSPACE_UI.get_report_color({}),
		GF_EDITOR_WORKSPACE_UI.OK_TEXT_COLOR,
		"无问题报告应映射成功色。"
	)

	page.free()
	toolbar.free()
	button.free()
	summary.free()
	empty.free()
	details.free()


func test_workspace_details_toggle_preserves_data_and_keyboard_access() -> void:
	var details: TextEdit = GF_EDITOR_WORKSPACE_UI.make_details_output()
	details.text = "retained report"
	var toggle: CheckButton = GF_EDITOR_WORKSPACE_UI.make_details_toggle(details)
	assert_false(details.visible)
	assert_eq(toggle.focus_mode, Control.FOCUS_ALL)
	toggle.button_pressed = true
	assert_true(details.visible)
	toggle.button_pressed = false
	assert_false(details.visible)
	assert_eq(details.text, "retained report")
	toggle.free()
	details.free()


func test_workspace_status_tracks_editor_theme_changes() -> void:
	var label: Label = GF_EDITOR_WORKSPACE_UI.make_summary_label("ready")
	add_child(label)
	var custom_theme: Theme = Theme.new()
	custom_theme.set_color(
		"success_color",
		"Editor",
		Color(
			0.1,
			0.3,
			0.1
		)
	)
	label.theme = custom_theme
	GF_EDITOR_WORKSPACE_UI.set_status(
		label,
		"done",
		GF_EDITOR_WORKSPACE_UI.OK_TEXT_COLOR
	)
	assert_eq(
		label.get_theme_color("font_color"),
		Color(
			0.1,
			0.3,
			0.1
		)
	)
	custom_theme.set_color(
		"success_color",
		"Editor",
		Color(
			0.5,
			0.9,
			0.5
		)
	)
	await get_tree().process_frame
	assert_eq(
		label.get_theme_color("font_color"),
		Color(
			0.5,
			0.9,
			0.5
		)
	)
	assert_eq(label.text, "done")
	label.free()


func test_plugin_action_menu_ids_are_unique() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[_get_standard_editor_records(&"get_template_records")]
	)
	var entries: Array = _call_array(actions, &"get_menu_entries")
	_call_void(actions, &"_cleanup_extension_editor_actions")
	var ids: Array[int] = []
	for entry: Dictionary in entries:
		ids.append(
			GF_VARIANT_ACCESS.get_option_int(
				entry,
				"id",
				-1
			)
		)

	var unique_ids: Dictionary = {}
	var highest_id: int = -1
	for id: int in ids:
		unique_ids[id] = true
		highest_id = maxi(highest_id, id)

	assert_eq(
		unique_ids.size(),
		ids.size(),
		"GF 菜单动作 ID 应保持唯一。"
	)
	assert_gt(
		GF_PLUGIN_ACTIONS.EXTENSION_MENU_ID_START,
		GF_PLUGIN_ACTIONS.TEMPLATE_MENU_ID_START,
		"扩展菜单动作 ID 应避开模板菜单动作 ID。"
	)
	assert_gt(
		highest_id,
		GF_PLUGIN_ACTIONS.MENU_GENERATE_PROJECT_ACCESSORS,
		"动态模板或包动作应可注册到菜单。"
	)


func test_plugin_actions_use_source_id_as_template_identity() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[
			[
				{
					"source_id": "gf.test.editor:template.system",
					"type": "System",
					"label": "替代 System",
					"base_class": "CustomSystem",
					"template": "custom",
				},
			],
		]
	)
	var core_source: String = _call_text(
		actions,
		&"_get_template",
		["gf.kernel.editor:template.system"]
	)
	var custom_source: String = _call_text(
		actions,
		&"_get_template",
		["gf.test.editor:template.system"]
	)
	var core_base_class: String = _call_text(
		actions,
		&"_get_base_class",
		["gf.kernel.editor:template.system"]
	)
	var custom_base_class: String = _call_text(
		actions,
		&"_get_base_class",
		["gf.test.editor:template.system"]
	)
	_call_void(actions, &"_cleanup_extension_editor_actions")

	assert_ne(
		core_source,
		"custom",
		"核心模板应保留自己的稳定 source identity。"
	)
	assert_eq(
		custom_source,
		"custom",
		"相同语义 type 的模板应按 source_id 独立注册。"
	)
	assert_eq(
		core_base_class,
		"GFSystem",
		"核心模板 base_class 不应被其他来源覆盖。"
	)
	assert_eq(
		custom_base_class,
		"CustomSystem",
		"自定义模板应按自己的 source_id 解析 base_class。"
	)


func test_plugin_actions_template_generation_uses_guarded_writer() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[[]]
	)
	actions.set("_current_template_id", "gf.kernel.editor:template.utility")
	var output_path: String = "res://ai_analysis/gf_plugin_actions_guarded_%d.gd" % Time.get_ticks_usec()
	_remove_path_if_exists(output_path)

	_call_void(
		actions,
		&"_on_file_selected",
		[output_path]
	)
	var generated_text: String = _read_text_file(output_path)
	_call_void(
		actions,
		&"_on_file_selected",
		[output_path]
	)
	var retained_text: String = _read_text_file(output_path)
	_remove_path_if_exists(output_path)

	assert_true(
		generated_text.contains("class_name GfPluginActionsGuarded"),
		"模板应成功生成。"
	)
	assert_eq(
		retained_text,
		generated_text,
		"已存在脚本不得被第二次生成覆盖。"
	)
	assert_push_error("[GFPluginActions][plugin_actions.output_exists] Generation cancelled because the file already exists: %s." % output_path)


func test_plugin_actions_reject_invalid_generated_identifiers_before_writing() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[
			[
				{
					"source_id": "gf.test.editor:template.invalid_base",
					"type": "InvalidBase",
					"label": "Invalid Base",
					"base_class": "Node\nextends RefCounted",
					"template": "class_name {ClassName}\nextends {BaseClass}\n",
				},
			],
		]
	)
	var invalid_class_path: String = "res://ai_analysis/25_gf_plugin_actions_invalid.gd"
	var invalid_base_path: String = "res://ai_analysis/gf_plugin_actions_invalid_base.gd"
	_remove_path_if_exists(invalid_class_path)
	_remove_path_if_exists(invalid_base_path)

	actions.set("_current_template_id", "gf.kernel.editor:template.utility")
	_call_void(
		actions,
		&"_on_file_selected",
		[invalid_class_path]
	)
	var invalid_class_was_written: bool = FileAccess.file_exists(invalid_class_path)
	_remove_path_if_exists(invalid_class_path)

	actions.set("_current_template_id", "gf.test.editor:template.invalid_base")
	_call_void(
		actions,
		&"_on_file_selected",
		[invalid_base_path]
	)
	var invalid_base_was_written: bool = FileAccess.file_exists(invalid_base_path)
	_remove_path_if_exists(invalid_base_path)
	_call_void(actions, &"_cleanup_extension_editor_actions")

	assert_false(invalid_class_was_written, "数字开头的派生 class_name 应在写入前被拒绝。")
	assert_false(invalid_base_was_written, "非法 base_class 应在写入前被拒绝。")
	assert_push_error("[GFPluginActions][plugin_actions.class_name_invalid] Generation cancelled because the filename cannot produce a valid GDScript class_name: %s." % invalid_class_path)
	assert_push_error("[GFPluginActions][plugin_actions.base_class_invalid] Generation cancelled because template base_class is not a valid GDScript identifier: %s." % "gf.test.editor:template.invalid_base")


func test_standard_state_machine_templates_render_to_loadable_scripts() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	var records: Array = _get_standard_editor_records(&"get_template_records")
	_call_void(
		actions,
		&"_setup_menu_actions",
		[records]
	)
	var cases: Array[Dictionary] = [
		{ "template_id": "gf.standard.state_machine.editor:state_machine.template.node_state", "file_stem": "gf_report25_node_state", },
		{ "template_id": "gf.standard.state_machine.editor:state_machine.template.node_state_machine", "file_stem": "gf_report25_node_state_machine", },
	]
	for case: Dictionary in cases:
		var output_path: String = (
			"res://ai_analysis/%s_%d.gd"
			% [GF_VARIANT_ACCESS.get_option_string(case, "file_stem"), Time.get_ticks_usec(),]
		)
		_remove_path_if_exists(output_path)
		actions.set(
			"_current_template_id",
			GF_VARIANT_ACCESS.get_option_string(case, "template_id")
		)
		_call_void(
			actions,
			&"_on_file_selected",
			[output_path]
		)
		var loaded_resource: Resource = ResourceLoader.load(
			output_path,
			"GDScript",
			ResourceLoader.CACHE_MODE_IGNORE
		)
		var generated_text: String = _read_text_file(output_path)
		_remove_path_if_exists(output_path)

		assert_true(
			loaded_resource is GDScript,
			"真实状态机模板渲染后应能被 GDScript 加载。"
		)
		assert_false(
			generated_text.contains("{ClassName}"),
			"渲染结果不应残留 ClassName 占位符。"
		)
		assert_false(
			generated_text.contains("{BaseClass}"),
			"渲染结果不应残留 BaseClass 占位符。"
		)
	_call_void(actions, &"_cleanup_extension_editor_actions")


func test_plugin_actions_setup_replaces_previous_file_dialog_immediately() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	var old_dialog: FileDialog = FileDialog.new()
	add_child(old_dialog)
	actions.set(&"_file_dialog", old_dialog)

	_call_void(
		actions,
		&"setup",
		[[]]
	)
	var current_dialog: FileDialog = _as_file_dialog(actions.get(&"_file_dialog"))

	assert_not_null(current_dialog, "setup 应创建新的文件对话框。")
	assert_ne(
		current_dialog,
		old_dialog,
		"重复 setup 应替换旧文件对话框。"
	)
	assert_null(
		old_dialog.get_parent(),
		"重复 setup 应立即让旧文件对话框脱离父节点。"
	)

	_call_void(actions, &"cleanup")
	assert_null(
		current_dialog.get_parent(),
		"cleanup 应立即让当前文件对话框脱离父节点。"
	)

	await get_tree().process_frame
	assert_false(
		is_instance_valid(old_dialog),
		"旧文件对话框应在下一帧释放。"
	)
	assert_false(
		is_instance_valid(current_dialog),
		"当前文件对话框应在下一帧释放。"
	)


func test_plugin_action_system_template_uses_gf_lifecycle_section() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[[]]
	)
	var source: String = _call_text(
		actions,
		&"_get_template",
		["gf.kernel.editor:template.system"]
	)
	_call_void(actions, &"_cleanup_extension_editor_actions")

	assert_true(
		source.contains("# --- GF 生命周期方法 ---"),
		"System 模板应使用 GF 生命周期 section。"
	)
	assert_false(
		source.contains("# --- Godot 生命周期方法 ---"),
		"System 模板不应误用 Godot 生命周期 section。"
	)


func test_plugin_action_open_workspace_emits_signal() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[[]]
	)
	watch_signals(actions)

	_call_void(
		actions,
		&"handle_menu_id",
		[GF_PLUGIN_ACTIONS.MENU_OPEN_WORKSPACE]
	)

	assert_signal_emitted(
		actions,
		"workspace_requested",
		"GF 工具菜单应能请求打开独立工作区。"
	)
	_call_void(actions, &"_cleanup_extension_editor_actions")


func test_plugin_action_refresh_editor_contributions_emits_signal() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[[]]
	)
	watch_signals(actions)

	_call_void(
		actions,
		&"handle_menu_id",
		[GF_PLUGIN_ACTIONS.MENU_REFRESH_EDITOR_CONTRIBUTIONS]
	)

	assert_signal_emitted(
		actions,
		"editor_contributions_refresh_requested",
		"GF 工具菜单应能请求刷新编辑器贡献。"
	)
	_call_void(actions, &"_cleanup_extension_editor_actions")


func test_plugin_actions_use_dependency_provider_for_generation_and_extension_paths() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	var fake_dependencies: FakePluginActionDependencies = FakePluginActionDependencies.new()
	_call_void(
		actions,
		&"setup",
		[[], fake_dependencies]
	)

	_call_void(
		actions,
		&"handle_menu_id",
		[GF_PLUGIN_ACTIONS.MENU_GENERATE_ACCESSORS]
	)
	_call_void(
		actions,
		&"handle_menu_id",
		[GF_PLUGIN_ACTIONS.MENU_GENERATE_PROJECT_ACCESSORS]
	)
	_call_void(actions, &"cleanup")
	await get_tree().process_frame

	assert_eq(
		fake_dependencies.editor_action_path_call_count,
		1,
		"扩展编辑器动作路径应由依赖 provider 提供。"
	)
	assert_eq(
		fake_dependencies.generated_access_path,
		fake_dependencies.access_output_path,
		"强类型访问器生成应通过依赖 provider 执行。"
	)
	assert_eq(
		fake_dependencies.generated_project_access_path,
		fake_dependencies.project_access_output_path,
		"项目常量访问器生成应通过依赖 provider 执行。"
	)


func test_plugin_actions_depend_on_provider_boundary_for_boot_dependencies() -> void:
	var source: String = _read_text_file("res://addons/gf/kernel/editor/gf_plugin_actions.gd")

	assert_true(
		source.contains("_GF_PLUGIN_ACTION_DEPENDENCIES_SCRIPT"),
		"菜单动作应通过 provider 边界取得启动依赖。"
	)
	assert_false(
		source.contains("GFAccessGenerator.new()"),
		"菜单动作不应直接创建访问器生成器。"
	)
	assert_false(
		source.contains("GFPluginProjectSettings."),
		"菜单动作不应直接读取 ProjectSettings helper。"
	)
	assert_false(
		source.contains("GFExtensionSettings."),
		"菜单动作不应直接读取扩展设置全局类。"
	)
	assert_false(
		source.contains("GFExtensionSettingsBase"),
		"菜单动作不应保留扩展设置 preload alias。"
	)


func test_plugin_refresh_path_clears_manifest_cache_and_reloads_dynamic_tools() -> void:
	var source: String = _read_text_file("res://addons/gf/plugin.gd")
	var refresh_request_source: String = _extract_function_source(
		source,
		"func _refresh_editor_contributions() -> void:",
		"func _begin_editor_contribution_refresh() -> void:"
	)
	var refresh_apply_source: String = _extract_function_source(
		source,
		"func _apply_editor_contributions_refresh(generation: int) -> void:",
		"func _scan_editor_filesystem() -> bool:"
	)

	assert_true(
		refresh_request_source.contains("_refresh_state.request("),
		"刷新请求必须进入单调 generation 状态机。"
	)
	assert_true(
		refresh_request_source.contains("call_deferred(\"_begin_editor_contribution_refresh\")"),
		"每个未完成批次只能调度一个启动回调。"
	)
	assert_true(
		refresh_apply_source.contains("GFExtensionSettingsBase.clear_manifest_cache()"),
		"编辑器贡献刷新必须清理扩展 manifest 缓存。"
	)
	assert_true(
		refresh_apply_source.contains("_import_tools.cleanup(self)"),
		"编辑器贡献刷新必须卸载旧 ImportPlugin。"
	)
	assert_true(
		refresh_apply_source.contains("_import_tools.setup(self)"),
		"编辑器贡献刷新必须重新安装启用扩展的 ImportPlugin。"
	)
	assert_true(
		refresh_apply_source.contains("_gltf_document_tools.cleanup()"),
		"编辑器贡献刷新必须卸载旧 glTF 文档扩展。"
	)
	assert_true(
		refresh_apply_source.contains("_gltf_document_tools.setup()"),
		"编辑器贡献刷新必须重新安装启用扩展的 glTF 文档扩展。"
	)
	assert_true(
		refresh_apply_source.contains("_setup_dock_tools()"),
		"刷新必须复用首次安装入口，完整转交页面、任务和资源动作记录。"
	)


func test_plugin_refresh_coalesces_same_frame_requests_into_latest_generation() -> void:
	var state: GF_PLUGIN_REFRESH_STATE = GF_PLUGIN_REFRESH_STATE.new()
	var begin_count: int = 0
	for index: int in 100:
		if state.request(0, 120_000):
			begin_count += 1

	var scan_action: Dictionary = state.begin(false)
	var apply_action: Dictionary = state.after_scan_idle()
	var done_action: Dictionary = state.after_applied(GF_VARIANT_ACCESS.get_option_int(apply_action, "generation"))

	assert_eq(
		begin_count,
		1,
		"同一 pending 批次的 100 个请求只能启动一次调度。"
	)
	assert_eq(
		state.get_requested_generation(),
		100,
		"请求 generation 应保留全部请求的最新值。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(scan_action, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_SCAN,
		"批次应启动一次扫描。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(scan_action, "generation"),
		100,
		"扫描必须绑定最新 generation。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(apply_action, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_APPLY,
		"扫描完成后才允许应用。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(done_action, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_DONE,
		"应用最新 generation 后批次应结束。"
	)
	assert_eq(
		state.get_applied_generation(),
		100,
		"应用结果必须对应最新 generation。"
	)


func test_plugin_refresh_rescans_when_request_arrives_during_scan() -> void:
	var state: GF_PLUGIN_REFRESH_STATE = GF_PLUGIN_REFRESH_STATE.new()
	assert_true(
		state.request(0, 120_000),
		"首个请求应启动批次。"
	)
	var first_scan: Dictionary = state.begin(false)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(first_scan, "generation"),
		1,
		"首次扫描应绑定 generation 1。"
	)

	assert_false(
		state.request(1, 120_000),
		"扫描期间的新请求应合并到当前批次。"
	)
	var rescan_action: Dictionary = state.after_scan_idle()
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(rescan_action, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_SCAN,
		"旧扫描完成后必须重扫。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(rescan_action, "generation"),
		2,
		"重扫必须绑定 generation 2。"
	)
	assert_eq(
		state.get_applied_generation(),
		0,
		"旧 generation 不能先发布。"
	)

	var apply_action: Dictionary = state.after_scan_idle()
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(apply_action, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_APPLY,
		"最终重扫完成后才允许应用。"
	)
	var done_action: Dictionary = state.after_applied(2)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(done_action, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_DONE,
		"最新 generation 应结束批次。"
	)
	assert_eq(
		state.get_applied_generation(),
		2,
		"最终应用必须对应第二个 generation。"
	)


func test_plugin_refresh_exit_cancels_pending_apply() -> void:
	var state: GF_PLUGIN_REFRESH_STATE = GF_PLUGIN_REFRESH_STATE.new()
	assert_true(
		state.request(0, 120_000),
		"首个请求应启动批次。"
	)
	var _scan_action: Dictionary = state.begin(false)
	state.cancel()
	var after_cancel: Dictionary = state.after_scan_idle()

	assert_false(
		state.is_pending(),
		"取消后不应保留 pending 批次。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(after_cancel, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_DONE,
		"退出后延迟 poll 只能得到 done。"
	)
	assert_eq(
		state.get_applied_generation(),
		0,
		"退出取消不能发布 generation。"
	)


func test_plugin_refresh_timeout_fails_without_applying_stale_generation() -> void:
	var state: GF_PLUGIN_REFRESH_STATE = GF_PLUGIN_REFRESH_STATE.new()
	assert_true(
		state.request(10, 120),
		"首个请求应启动批次。"
	)

	assert_false(
		state.is_expired(129),
		"超时预算应采用闭区间前一毫秒。"
	)
	assert_true(
		state.is_expired(130),
		"达到 deadline 必须失败关闭。"
	)
	state.cancel()
	assert_eq(
		state.get_applied_generation(),
		0,
		"超时取消不能应用陈旧 generation。"
	)


func test_plugin_refresh_waits_out_preexisting_scan_before_own_generation_scan() -> void:
	var state: GF_PLUGIN_REFRESH_STATE = GF_PLUGIN_REFRESH_STATE.new()
	assert_true(
		state.request(0, 120_000),
		"首个请求应启动批次。"
	)
	var wait_action: Dictionary = state.begin(true)
	var scan_action: Dictionary = state.after_scan_idle()

	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(wait_action, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_WAIT,
		"已有扫描未完成时必须等待。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(scan_action, "kind"),
		GF_PLUGIN_REFRESH_STATE.ACTION_SCAN,
		"已有扫描结束后必须启动本批次自己的扫描。"
	)


func test_extension_manager_reload_button_clears_manifest_cache() -> void:
	var source: String = _read_text_file("res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd")
	var build_ui_source: String = _extract_function_source(
		source,
		"func _build_ui() -> void:",
		"func _create_header_row() -> Control:"
	)
	var reload_source: String = _extract_function_source(
		source,
		"func _reload_extensions() -> void:",
		"func _refresh_visible_extension_rows() -> void:"
	)

	assert_true(
		build_ui_source.contains("GFEditorWorkspaceUI.make_button(\n\t\t\tGFEditorText.text(\"editor.common.reload\"),\n\t\t\tGFEditorText.text(\"editor.extension_manager.reread_all_gf_extension_json_manifests\"),\n\t\t\t_reload_extensions\n\t\t)"),
		"扩展管理器重新加载按钮必须走清缓存入口。"
	)
	assert_true(
		reload_source.contains("GFExtensionSettingsBase.clear_manifest_cache()"),
		"扩展管理器手动重新加载必须清理 manifest 缓存。"
	)
	assert_true(
		reload_source.contains("_refresh_extensions()"),
		"清理缓存后应复用现有刷新流程。"
	)


func test_plugin_helper_setup_methods_are_idempotent_by_contract() -> void:
	var import_setup: String = _extract_function_source(
		_read_text_file("res://addons/gf/kernel/editor/gf_plugin_import_tools.gd"),
		"func setup(plugin: EditorPlugin) -> void:",
		"func cleanup(plugin: EditorPlugin) -> void:"
	)
	var inspector_setup: String = _extract_function_source(
		_read_text_file("res://addons/gf/kernel/editor/gf_plugin_inspector_tools.gd"),
		"func setup(\n\tplugin: EditorPlugin,",
		"func cleanup(plugin: EditorPlugin) -> void:"
	)
	var debugger_setup: String = _extract_function_source(
		_read_text_file("res://addons/gf/kernel/editor/gf_plugin_debugger_tools.gd"),
		"func setup(\n\tplugin: EditorPlugin,\n\tstandard_records: Dictionary = {},",
		"func cleanup(plugin: EditorPlugin) -> void:"
	)
	var preview_setup: String = _extract_function_source(
		_read_text_file("res://addons/gf/kernel/editor/gf_plugin_preview_tools.gd"),
		"func setup(plugin: EditorPlugin) -> void:",
		"func cleanup(plugin: EditorPlugin) -> void:"
	)
	var gltf_setup: String = _extract_function_source(
		_read_text_file("res://addons/gf/kernel/editor/gf_plugin_gltf_document_tools.gd"),
		"func setup() -> void:",
		"func cleanup() -> void:"
	)

	assert_true(
		import_setup.contains("cleanup(plugin)"),
		"Import helper setup 应先清理旧注册。"
	)
	assert_true(
		inspector_setup.contains("cleanup(plugin)"),
		"Inspector/export helper setup 应先清理旧注册。"
	)
	assert_true(
		debugger_setup.contains("cleanup(plugin)"),
		"Debugger helper setup 应先清理旧注册。"
	)
	assert_true(
		preview_setup.contains("cleanup(plugin)"),
		"Preview helper setup 应先清理旧注册。"
	)
	assert_true(
		gltf_setup.contains("cleanup()"),
		"glTF document helper setup 应先清理旧注册。"
	)


func test_gltf_document_helper_registers_once_and_cleans_up_symmetrically() -> void:
	var enabled_restore: Dictionary = _set_project_setting(
		GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING,
		["gf.asset_metadata"]
	)
	var mode_restore: Dictionary = _set_project_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING, GF_EXTENSION_SETTINGS_BASE.SELECTION_MODE_EXPLICIT)
	GF_EXTENSION_SETTINGS_BASE.clear_manifest_cache()
	var helper: Object = GF_PLUGIN_GLTF_DOCUMENT_TOOLS.new()

	helper.call(&"setup")
	var registered: Array = GF_VARIANT_ACCESS.as_array(helper.get("_document_extensions")).duplicate()
	helper.call(&"cleanup")
	var after_cleanup: Array = GF_VARIANT_ACCESS.as_array(helper.get("_document_extensions"))

	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING, mode_restore)
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING, enabled_restore)
	GF_EXTENSION_SETTINGS_BASE.clear_manifest_cache()

	assert_eq(
		registered.size(),
		1,
		"Asset Metadata 的 Tool Contribution 路径只应注册一个 glTF 文档扩展实例。"
	)
	assert_true(
		registered[0] is GFAssetMetadataGltfDocumentExtension,
		"glTF 文档扩展类型应由 Asset Metadata 的 Tool Contribution 路径解析。"
	)
	assert_true(
		after_cleanup.is_empty(),
		"cleanup 后不应保留已注册 glTF 文档扩展实例。"
	)


func test_plugin_autoload_persists_ownership_marker_changes() -> void:
	var source: String = _read_text_file("res://addons/gf/kernel/editor/gf_plugin_autoload.gd")

	assert_true(
		source.contains("var save_result: Error = ProjectSettings.save()"),
		"Autoload 归属 marker 变更必须显式保存 ProjectSettings。"
	)
	var error_call_pattern: RegEx = RegEx.new()
	var compile_result: Error = error_call_pattern.compile("\\bpush_error\\s*\\((?:\\s*\\()*\\s*\"\\[GFPluginAutoload\\]\\[plugin_autoload\\.settings_save_failed\\]")
	assert_eq(
		compile_result,
		OK,
		"保存错误调用的匹配表达式必须有效。"
	)
	assert_not_null(
		error_call_pattern.search(source),
		"Autoload marker 保存失败必须有可观察错误。"
	)


func test_plugin_project_settings_does_not_persist_process_local_defaults() -> void:
	var source: String = _read_text_file("res://addons/gf/kernel/editor/gf_plugin_project_settings.gd")

	assert_false(
		source.contains("ProjectSettings.save()"),
		"注册默认值不能顺带保存同进程测试或工具写入的临时 ProjectSettings。"
	)


func test_framework_project_does_not_persist_test_project_settings() -> void:
	var project_source: String = _read_text_file("res://project.godot")

	assert_false(
		project_source.contains("test/"),
		"框架仓库 project.godot 不应持久化 gf/test 测试夹具设置。"
	)


func test_standard_template_records_are_injected_without_kernel_hardcoding() -> void:
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	var records: Array = _get_standard_editor_records(&"get_template_records")
	_call_void(
		actions,
		&"_setup_menu_actions",
		[records]
	)
	var template_id: String = "gf.standard.state_machine.editor:state_machine.template.node_state"
	var source: String = _call_text(
		actions,
		&"_get_template",
		[template_id]
	)
	_call_void(actions, &"_cleanup_extension_editor_actions")

	assert_true(
		source.contains("func _enter("),
		"NodeState 模板应由 standard 扩展记录注入。"
	)
	assert_true(
		source.contains("# --- 可重写钩子 / 虚方法 ---"),
		"NodeState 模板应使用 canonical 可重写钩子 section。"
	)
	assert_false(
		source.contains("# --- 虚方法（由子类重写） ---"),
		"NodeState 模板不应继续输出旧 section 名。"
	)
	assert_eq(
		_call_text(
			actions,
			&"_get_base_class",
			[template_id]
		),
		"GFNodeState",
		"NodeState 基类应来自模板记录。"
	)
	for record_value: Variant in records:
		var record: Dictionary = GF_VARIANT_ACCESS.as_dictionary(record_value)
		var owner_package_id: String = GF_VARIANT_ACCESS.get_option_string(record, "owner_package_id")
		var source_id: String = GF_VARIANT_ACCESS.get_option_string(record, "source_id")
		assert_false(
			owner_package_id.is_empty(),
			"标准编辑器记录应带实际 owner_package_id。"
		)
		assert_eq(
			GF_VARIANT_ACCESS.get_option_string(record, "package_id"),
			owner_package_id,
			"package_id 应指向载荷 owner。"
		)
		assert_true(
			source_id.begins_with(owner_package_id + ":"),
			"source_id 应由 owner package 作用域限定。"
		)


func test_standard_editor_manifest_loads_every_record_family_as_one_valid_catalog() -> void:
	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(GF_STANDARD_EDITOR_CONTRIBUTIONS_PATH)
	var records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
	var expected_counts: Dictionary = {
		"inspector_plugin_records": 3,
		"export_plugin_records": 1,
		"debugger_plugin_records": 1,
		"dock_records": 5,
		"template_records": 2,
		"project_setting_section_records": 2,
		"project_setting_records": 5,
	}
	var source_ids: Dictionary = {}

	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"标准编辑器清单应整体有效。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(report, "state"),
		"valid",
		"完整清单应标记 valid。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(report, "skipped_record_count"),
		0,
		"完整安装不应跳过贡献记录。"
	)
	for record_key: String in expected_counts:
		var family_records: Array = GF_VARIANT_ACCESS.get_option_array(records, record_key)
		assert_eq(
			family_records.size(),
			GF_VARIANT_ACCESS.get_option_int(expected_counts, record_key),
			"标准编辑器贡献族计数应保持完整：%s。" % record_key
		)
		for record_value: Variant in family_records:
			var record: Dictionary = GF_VARIANT_ACCESS.as_dictionary(record_value)
			var source_id: String = GF_VARIANT_ACCESS.get_option_string(record, "source_id")
			assert_false(
				source_ids.has(source_id),
				"标准编辑器 source_id 应全局唯一：%s。" % source_id
			)
			source_ids[source_id] = true
			var target_path: String = ""
			if record_key == "template_records":
				target_path = GF_VARIANT_ACCESS.get_option_string(record, "template_path")
			elif (
				record_key
				in [
					"inspector_plugin_records",
					"export_plugin_records",
					"debugger_plugin_records",
					"dock_records",
				]
			):
				target_path = GF_VARIANT_ACCESS.get_option_string(record, "path")
			if not target_path.is_empty():
				assert_true(
					FileAccess.file_exists(target_path),
					"贡献目标应存在：%s。" % target_path
				)
	assert_eq(
		source_ids.size(),
		19,
		"标准编辑器清单应提供 19 个唯一贡献身份。"
	)


func test_standard_editor_contributions_use_data_manifest_boundary() -> void:
	var plugin_source: String = _read_text_file("res://addons/gf/plugin.gd")
	var manifest_source: String = _read_text_file(GF_STANDARD_EDITOR_CONTRIBUTIONS_PATH)

	assert_true(
		plugin_source.contains("GF_EDITOR_CONTRIBUTION_REGISTRY_SCRIPT"),
		"根插件应通过 kernel registry 读取标准编辑器贡献。"
	)
	assert_true(
		plugin_source.contains(GF_STANDARD_EDITOR_CONTRIBUTIONS_PATH),
		"根插件应引用标准编辑器 data-only manifest。"
	)
	assert_true(
		plugin_source.contains("load_manifest_report(manifest_path)"),
		"根插件必须保留贡献清单状态与诊断，不能只取得 records。"
	)
	assert_false(
		plugin_source.contains("load_manifest_records(STANDARD_EDITOR_CONTRIBUTIONS_MANIFEST_PATH)"),
		"根插件不能丢弃 manifest report。"
	)
	assert_false(
		plugin_source.contains("gf_standard_editor_extensions.gd"),
		"根插件不应再读取旧的 standard 可执行聚合脚本。"
	)
	assert_false(
		plugin_source.contains("_load_optional_script"),
		"根插件不应通过动态脚本加载读取 standard 记录。"
	)
	assert_false(
		manifest_source.contains("GFBuildInfo"),
		"标准编辑器 manifest 不应引用标准库运行时类型。"
	)
	assert_false(
		ResourceLoader.exists("res://addons/gf/standard/editor/gf_standard_editor_extensions.gd", "Script"),
		"旧标准编辑器聚合脚本应移除。"
	)


func test_builtin_tool_contribution_catalog_keeps_tool_identity_in_root_composition_data() -> void:
	var catalog_source: String = _read_text_file(GF_BUILTIN_TOOL_CONTRIBUTIONS_PATH)
	var catalog_value: Variant = JSON.parse_string(catalog_source)
	assert_true(
		catalog_value is Dictionary,
		"内置可选工具 catalog 应是 data-only JSON object。"
	)
	if not catalog_value is Dictionary:
		return
	var catalog_data: Dictionary = catalog_value
	var expected_manifests: Dictionary = {
		"gf.tool.code_quality": "res://addons/gf/tools/code_quality/editor/gf_editor_contributions.json",
		"gf.tool.project_layout": GF_PROJECT_LAYOUT_EDITOR_CONTRIBUTIONS_PATH,
		"gf.tool.scene_groups": GF_SCENE_GROUP_EDITOR_CONTRIBUTIONS_PATH,
		"gf.tool.ui_review": "res://addons/gf/tools/ui_review/editor/gf_editor_contributions.json",
		"gf.tool.scene_placement": "res://addons/gf/tools/scene_placement/editor/gf_editor_contributions.json",
		"gf.tool.asset_browser": "res://addons/gf/tools/asset_browser/editor/gf_editor_contributions.json",
		"gf.tool.config_pipeline": "res://addons/gf/tools/config_pipeline/editor/gf_editor_contributions.json",
		"gf.tool.project_bootstrap": "res://addons/gf/tools/project_bootstrap/editor/gf_editor_contributions.json",
	}
	var manifest_records: Array = GF_VARIANT_ACCESS.get_option_array(catalog_data, "manifest_records")
	var actual_manifests: Dictionary = {}
	for record_value: Variant in manifest_records:
		assert_true(
			record_value is Dictionary,
			"工具 manifest 记录应是对象。"
		)
		if not record_value is Dictionary:
			continue
		var record: Dictionary = record_value
		var package_id: String = GF_VARIANT_ACCESS.get_option_string(record, "package_id")
		assert_false(
			actual_manifests.has(package_id),
			"内置工具 package identity 应唯一：%s。" % package_id
		)
		actual_manifests[package_id] = GF_VARIANT_ACCESS.get_option_string(record, "manifest_path")
	assert_eq(
		manifest_records.size(),
		expected_manifests.size(),
		"catalog 应完整声明当前内置工具，每项恰好一次。"
	)
	assert_eq(
		actual_manifests,
		expected_manifests,
		"工具 package identity 与贡献路径应由根组合数据声明，数组顺序不影响身份。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(catalog_data, "schema_version"),
		GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.SCHEMA_VERSION,
		"catalog 应使用通用 loader 支持的 schema。"
	)
	assert_false(
		GF_BUILTIN_TOOL_CONTRIBUTIONS_PATH.contains("/kernel/"),
		"具体工具 catalog 应归根插件组合层所有，不能放入 kernel。"
	)
	var report: Dictionary = GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.load_catalog_report(GF_BUILTIN_TOOL_CONTRIBUTIONS_PATH)
	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"内置工具 catalog 应可被通用 loader 读取。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(report, "manifest_count"),
		expected_manifests.size(),
		"通用 loader 应识别全部内置工具 manifest。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(report, "issue_count"),
		0,
		"缺席或有效的可选工具 manifest 都不应制造 catalog 错误。"
	)


func test_builtin_tool_contribution_catalog_keeps_absent_manifest_silent() -> void:
	var catalog_path: String = "res://ai_analysis/gf_builtin_tool_absent_catalog.json"
	var missing_manifest_path: String = "res://ai_analysis/gf_builtin_tool_absent_manifest.json"
	_remove_path_if_exists(catalog_path)
	_remove_path_if_exists(missing_manifest_path)
	_write_text_file(
		catalog_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.SCHEMA_VERSION,
				"manifest_records": [
					{ "package_id": "gf.tool.absent_fixture", "manifest_path": missing_manifest_path, },
				],
			}
		)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.load_catalog_report(catalog_path)
	var manifest_reports: Array = GF_VARIANT_ACCESS.get_option_array(report, "manifest_reports")
	assert_true(GF_PLUGIN_APPLY_REPORT_SCRIPT.collect_discovery_issues([report]).is_empty())
	_remove_path_if_exists(catalog_path)

	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"缺席可选 manifest 不应使 catalog 失败。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(report, "state"),
		"valid",
		"缺席可选 manifest 不应让 catalog 降级。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(report, "issue_count"),
		0,
		"缺席可选 manifest 应保持静默。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(report, "absent_manifest_count"),
		1,
		"报告仍应保留缺席 manifest 计数。"
	)
	assert_eq(
		manifest_reports.size(),
		1,
		"报告应保留逐 manifest 状态供结构化观察。"
	)
	if manifest_reports.is_empty():
		return
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(
			_dictionary_at(manifest_reports, 0),
			"catalog_state"
		),
		"absent",
		"缺席 manifest 应有结构化 absent 状态。"
	)


func test_builtin_tool_contribution_catalog_merges_valid_manifest_after_base_records() -> void:
	var catalog_path: String = "res://ai_analysis/gf_builtin_tool_merge_catalog.json"
	var manifest_path: String = "res://ai_analysis/gf_builtin_tool_merge_manifest.json"
	_remove_path_if_exists(catalog_path)
	_remove_path_if_exists(manifest_path)
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.tool.catalog_fixture",
				"dock_records": [
					{
						"owner_package_id": "gf.tool.catalog_fixture",
						"source_id": "dock.optional_fixture",
						"path": "res://addons/gf/kernel/editor/gf_editor_workspace_dock.gd",
						"label": "Optional Fixture",
						"order": 90,
					},
				],
			}
		)
	)
	_write_text_file(
		catalog_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.SCHEMA_VERSION,
				"manifest_records": [
					{ "package_id": "gf.tool.catalog_fixture", "manifest_path": manifest_path, },
				],
			}
		)
	)
	var base_records: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.empty_records()
	base_records["dock_records"] = [
		{
			"source_id": "gf.standard.test:base.dock",
			"path": "res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd",
			"label": "Base Fixture",
			"short_label": "基础",
			"order": 70,
		},
	]

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.load_catalog_report(catalog_path, base_records)
	var merged_records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
	var dock_records: Array = GF_VARIANT_ACCESS.get_option_array(merged_records, "dock_records")
	_remove_path_if_exists(catalog_path)
	_remove_path_if_exists(manifest_path)

	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"有效可选 manifest 应完成合并。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(report, "state"),
		"valid",
		"无诊断合并应保持 valid。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(report, "loaded_manifest_count"),
		1,
		"有效 manifest 应被加载一次。"
	)
	assert_eq(
		dock_records.size(),
		2,
		"可选工具 Dock 应追加到已有标准贡献之后。"
	)
	assert_true(
		_record_array_has_identity(
			dock_records,
			"source_id",
			"gf.standard.test:base.dock"
		),
		"基础贡献记录必须保留。"
	)
	assert_true(
		_record_array_has_identity(
			dock_records,
			"source_id",
			"gf.tool.catalog_fixture:dock.optional_fixture"
		),
		"可选工具贡献应使用 package-scoped source_id 合并。"
	)


func test_builtin_tool_contribution_catalog_rejects_present_manifest_package_mismatch() -> void:
	var catalog_path: String = "res://ai_analysis/gf_builtin_tool_mismatch_catalog.json"
	var manifest_path: String = "res://ai_analysis/gf_builtin_tool_mismatch_manifest.json"
	_remove_path_if_exists(catalog_path)
	_remove_path_if_exists(manifest_path)
	_write_text_file(
		manifest_path,
		JSON.stringify({ "schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION, "package_id": "gf.tool.actual_fixture", })
	)
	_write_text_file(
		catalog_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.SCHEMA_VERSION,
				"manifest_records": [
					{ "package_id": "gf.tool.expected_fixture", "manifest_path": manifest_path, },
				],
			}
		)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.load_catalog_report(catalog_path)
	var apply_report: GF_PLUGIN_APPLY_REPORT_SCRIPT = GF_PLUGIN_APPLY_REPORT_SCRIPT.new()
	var issues: Array[Dictionary] = GF_PLUGIN_APPLY_REPORT_SCRIPT.collect_discovery_issues([report])
	apply_report.request(1, {})
	apply_report.complete(
		1,
		{},
		issues
	)
	var application: Dictionary = apply_report.get_report({})
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(application, "status"),
		"partial"
	)
	var records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
	_remove_path_if_exists(catalog_path)
	_remove_path_if_exists(manifest_path)

	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"单个无效可选工具不应阻断 catalog 的其他记录。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(report, "state"),
		"degraded",
		"存在的身份错配 manifest 必须显式降级。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(report, "skipped_manifest_count"),
		1,
		"身份错配 manifest 必须整体隔离。"
	)
	assert_eq(
		_count_report_issue_kind(report, "manifest_package_id_mismatch"),
		1,
		"报告应指出 catalog 与 manifest package_id 错配。"
	)
	assert_true(
		GF_VARIANT_ACCESS.get_option_array(records, "dock_records").is_empty(),
		"被隔离的 manifest 不能贡献 Workspace 页面。"
	)


func test_builtin_tool_contribution_catalog_rejects_present_invalid_manifest_strictly() -> void:
	var catalog_path: String = "res://ai_analysis/gf_builtin_tool_invalid_catalog.json"
	var manifest_path: String = "res://ai_analysis/gf_builtin_tool_invalid_manifest.json"
	_remove_path_if_exists(catalog_path)
	_remove_path_if_exists(manifest_path)
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.tool.invalid_fixture",
				"unexpected": true,
			}
		)
	)
	_write_text_file(
		catalog_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.SCHEMA_VERSION,
				"manifest_records": [
					{ "package_id": "gf.tool.invalid_fixture", "manifest_path": manifest_path, },
				],
			}
		)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.load_catalog_report(catalog_path)
	var manifest_reports: Array = GF_VARIANT_ACCESS.get_option_array(report, "manifest_reports")
	_remove_path_if_exists(catalog_path)
	_remove_path_if_exists(manifest_path)

	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"坏掉的单个工具应被隔离而不是阻断其他工具。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(report, "state"),
		"degraded",
		"存在但 schema 无效的 manifest 必须显式降级。"
	)
	assert_eq(
		_count_report_issue_kind(report, "invalid_contribution_manifest"),
		1,
		"catalog 报告应保留无效 manifest 摘要。"
	)
	assert_eq(
		manifest_reports.size(),
		1,
		"无效 manifest 应保留逐项诊断。"
	)
	if manifest_reports.is_empty():
		return
	assert_eq(
		_count_report_issue_kind(
			_dictionary_at(manifest_reports, 0),
			"unknown_manifest_field"
		),
		1,
		"存在的 manifest 必须使用既有严格字段白名单。"
	)


func test_editor_contribution_registry_skips_missing_script_targets() -> void:
	var manifest_path: String = "user://gf_editor_contribution_registry_missing_target.json"
	var manifest: Dictionary = {
		"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
		"package_id": "gf.standard.editor",
		"debugger_plugin_records": [
			{
				"owner_package_id": "gf.test.editor",
				"source_id": "debugger.missing",
				"path": "res://addons/gf/standard/__missing__/missing_debugger_plugin.gd",
				"label": "Missing Debugger",
			},
		],
		"project_setting_records": [
			{
				"owner_package_id": "gf.test.editor",
				"source_id": "setting.kept",
				"name": "gf/test/kept_from_partial_manifest",
				"default_value": false,
				"type_name": "bool",
				"basic": true,
			},
		],
	}
	_write_text_file(
		manifest_path,
		JSON.stringify(manifest)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	var records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
	var debugger_records: Array = GF_VARIANT_ACCESS.get_option_array(records, "debugger_plugin_records")
	var project_setting_records: Array = GF_VARIANT_ACCESS.get_option_array(records, "project_setting_records")
	_remove_path_if_exists(manifest_path)

	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"缺失贡献目标应跳过记录，而不是让 manifest 读取失败。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(report, "state"),
		"degraded",
		"跳过局部记录时应显式标记 degraded。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(report, "skipped_record_count"),
		1,
		"缺失脚本目标应进入 skipped 诊断。"
	)
	assert_true(
		debugger_records.is_empty(),
		"缺失脚本目标不应传给插件 helper 加载。"
	)
	assert_eq(
		project_setting_records.size(),
		1,
		"无脚本依赖的 ProjectSettings 记录仍应保留。"
	)
	if project_setting_records.is_empty():
		return
	var setting_record: Dictionary = GF_VARIANT_ACCESS.as_dictionary(project_setting_records[0])
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(setting_record, "type"),
		TYPE_BOOL,
		"type_name 应被转换为 Godot Variant.Type。"
	)


func test_editor_contribution_registry_rejects_duplicate_global_source_ids() -> void:
	var manifest_path: String = "user://gf_editor_contribution_registry_duplicate_source.json"
	var manifest: Dictionary = {
		"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
		"package_id": "gf.test.editor.aggregate",
		"template_records": [
			{
				"owner_package_id": "gf.test.editor",
				"source_id": "template.shared",
				"type": "First",
				"label": "First",
				"base_class": "RefCounted",
				"template_path": "res://addons/gf/standard/state_machine/node/editor/templates/node_state.gdtemplate",
			},
			{
				"owner_package_id": "gf.test.editor",
				"source_id": "template.shared",
				"type": "Second",
				"label": "Second",
				"base_class": "RefCounted",
				"template_path": "res://addons/gf/standard/state_machine/node/editor/templates/node_state_machine.gdtemplate",
			},
		],
	}
	_write_text_file(
		manifest_path,
		JSON.stringify(manifest)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	var records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
	var templates: Array = GF_VARIANT_ACCESS.get_option_array(records, "template_records")
	_remove_path_if_exists(manifest_path)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"重复全局 source_id 应使 manifest 校验失败。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(report, "state"),
		"invalid",
		"整体校验问题应显式标记 invalid。"
	)
	assert_eq(
		templates.size(),
		1,
		"重复 source_id 应只保留第一条稳定记录。"
	)
	assert_eq(
		_count_report_issue_kind(report, "duplicate_source_id"),
		1,
		"报告应指出 source_id 冲突。"
	)


func test_editor_contribution_registry_workspace_routes_keep_first_dock_owner() -> void:
	var manifest_path: String = "user://gf_editor_contribution_registry_duplicate_dock_owner.json"
	var page_path: String = "res://tests/gf_core/kernel/editor/fixtures/gf_workspace_passive_page.gd"
	for first_owner: String in ["gf.test.first", "gf.test.second"]:
		var second_owner: String = "gf.test.second" if first_owner == "gf.test.first" else "gf.test.first"
		var docks: Array[Dictionary] = []
		var tasks: Array[Dictionary] = []
		var actions: Array[Dictionary] = []
		for owner_id: String in [first_owner, second_owner]:
			docks.append(
				{
					"owner_package_id": owner_id,
					"source_id": "page",
					"path": page_path,
					"label": owner_id,
					"short_label": "Page",
					"order": 0,
				}
			)
			tasks.append(
				{
					"owner_package_id": owner_id,
					"source_id": "open",
					"title": "Open",
					"page_path": page_path,
				}
			)
			actions.append(
				{
					"owner_package_id": owner_id,
					"source_id": "select",
					"title": "Select",
					"page_path": page_path,
					"action_id": "select_source",
					"resource_types": ["PackedScene"],
				}
			)
		_write_text_file(
			manifest_path,
			JSON.stringify(
				{
					"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
					"package_id": "gf.test.aggregate",
					"dock_records": docks,
					"task_records": tasks,
					"resource_action_records": actions,
				}
			)
		)
		var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
		var records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
		var kept_docks: Array = GF_VARIANT_ACCESS.get_option_array(records, "dock_records")
		assert_false(GF_VARIANT_ACCESS.get_option_bool(report, "ok"))
		assert_eq(
			GF_VARIANT_ACCESS.get_option_string(report, "state"),
			"invalid"
		)
		assert_eq(
			_count_report_issue_kind(report, "duplicate_payload_identity"),
			1
		)
		assert_eq(
			_count_report_issue_kind(report, "invalid_workspace_record"),
			2
		)
		assert_eq(
			kept_docks.size(),
			1
		)
		assert_eq(
			GF_VARIANT_ACCESS.get_option_string(
				_dictionary_at(kept_docks, 0),
				"owner_package_id"
			),
			first_owner
		)
		for family: String in ["task_records", "resource_action_records"]:
			var kept_routes: Array = GF_VARIANT_ACCESS.get_option_array(records, family)
			assert_eq(
				kept_routes.size(),
				1,
				"无效 manifest 的部分记录也只能授权保留的首个 dock owner。"
			)
			assert_eq(
				GF_VARIANT_ACCESS.get_option_string(
					_dictionary_at(kept_routes, 0),
					"owner_package_id"
				),
				first_owner,
				family
			)
	_remove_path_if_exists(manifest_path)


func test_editor_contribution_registry_removed_dock_cannot_authorize_workspace_routes() -> void:
	var manifest_path: String = "user://gf_editor_contribution_registry_removed_dock.json"
	var page_path: String = "res://tests/gf_core/kernel/editor/fixtures/gf_workspace_passive_page.gd"
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.test.aggregate",
				"inspector_plugin_records": [
					{
						"owner_package_id": "gf.test.owner",
						"source_id": "shared",
						"label": "Inspector",
						"path": "res://tests/gf_core/kernel/editor/fixtures/gf_workspace_context_page.gd",
					},
				],
				"dock_records": [
					{
						"owner_package_id": "gf.test.owner",
						"source_id": "shared",
						"path": page_path,
						"label": "Page",
						"short_label": "Page",
						"order": 0,
					},
				],
				"task_records": [
					{
						"owner_package_id": "gf.test.owner",
						"source_id": "open",
						"title": "Open",
						"page_path": page_path,
					},
				],
				"resource_action_records": [
					{
						"owner_package_id": "gf.test.owner",
						"source_id": "select",
						"title": "Select",
						"page_path": page_path,
						"action_id": "select_source",
						"resource_types": ["PackedScene"],
					},
				],
			}
		)
	)
	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	var records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
	_remove_path_if_exists(manifest_path)
	assert_false(GF_VARIANT_ACCESS.get_option_bool(report, "ok"))
	assert_eq(
		_count_report_issue_kind(report, "duplicate_source_id"),
		1
	)
	assert_eq(
		_count_report_issue_kind(report, "invalid_workspace_record"),
		2
	)
	assert_true(GF_VARIANT_ACCESS.get_option_array(records, "dock_records").is_empty())
	assert_true(GF_VARIANT_ACCESS.get_option_array(records, "task_records").is_empty())
	assert_true(GF_VARIANT_ACCESS.get_option_array(records, "resource_action_records").is_empty())


func test_editor_contribution_registry_rejects_empty_template() -> void:
	var template_path: String = "user://gf_editor_contribution_registry_empty_template.gdtemplate"
	var manifest_path: String = "user://gf_editor_contribution_registry_empty_template.json"
	_write_text_file(template_path, " \n\t")
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.test.editor",
				"template_records": [
					{
						"owner_package_id": "gf.test.editor",
						"source_id": "template.empty",
						"type": "Empty",
						"label": "Empty",
						"base_class": "RefCounted",
						"template_path": template_path,
					},
				],
			}
		)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	var records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
	var templates: Array = GF_VARIANT_ACCESS.get_option_array(records, "template_records")
	_remove_path_if_exists(manifest_path)
	_remove_path_if_exists(template_path)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"空模板必须使清单失败。"
	)
	assert_true(
		templates.is_empty(),
		"空模板记录不能进入可执行贡献。"
	)
	assert_eq(
		_count_report_issue_kind(report, "empty_template"),
		1,
		"报告应明确指出空模板。"
	)


func test_editor_contribution_registry_rejects_invalid_template_base_class() -> void:
	var template_path: String = "user://gf_editor_contribution_registry_invalid_base.gdtemplate"
	var manifest_path: String = "user://gf_editor_contribution_registry_invalid_base.json"
	_write_text_file(template_path, "class_name {ClassName}\nextends {BaseClass}\n")
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.test.editor",
				"template_records": [
					{
						"owner_package_id": "gf.test.editor",
						"source_id": "template.invalid_base",
						"type": "InvalidBase",
						"label": "Invalid Base",
						"base_class": "Node\nextends RefCounted",
						"template_path": template_path,
					},
				],
			}
		)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	var records: Dictionary = GF_VARIANT_ACCESS.get_option_dictionary(report, "records")
	var templates: Array = GF_VARIANT_ACCESS.get_option_array(records, "template_records")
	_remove_path_if_exists(manifest_path)
	_remove_path_if_exists(template_path)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"非法 base_class 必须使清单失败。"
	)
	assert_true(
		templates.is_empty(),
		"非法 base_class 记录不能进入可执行贡献。"
	)
	assert_eq(
		_count_report_issue_kind(report, "invalid_base_class"),
		1,
		"报告应指出非法 base_class。"
	)


func test_editor_contribution_registry_rejects_oversized_manifest() -> void:
	var manifest_path: String = "user://gf_editor_contribution_registry_oversized.json"
	_write_text_file(
		manifest_path,
		"x".repeat(1_048_577)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	_remove_path_if_exists(manifest_path)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"超大清单必须在解析前失败。"
	)
	assert_eq(
		_count_report_issue_kind(report, "manifest_too_large"),
		1,
		"报告应指出字节预算。"
	)


func test_editor_contribution_registry_rejects_excessive_json_depth() -> void:
	var manifest_path: String = "user://gf_editor_contribution_registry_deep.json"
	var deep_json: String = "{\"payload\":" + "[".repeat(64) + "0" + "]".repeat(64) + "}"
	_write_text_file(manifest_path, deep_json)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	_remove_path_if_exists(manifest_path)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"过深 JSON 必须在解析前失败。"
	)
	assert_eq(
		_count_report_issue_kind(report, "manifest_too_deep"),
		1,
		"报告应指出嵌套预算。"
	)


func test_editor_contribution_registry_rejects_record_count_over_budget() -> void:
	var manifest_path: String = "user://gf_editor_contribution_registry_many_records.json"
	var records: Array[Dictionary] = []
	for index: int in 1025:
		records.append({ "index": index })
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.test.editor",
				"project_setting_records": records,
			}
		)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	_remove_path_if_exists(manifest_path)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"记录总数超限必须失败。"
	)
	assert_eq(
		_count_report_issue_kind(report, "record_budget_exceeded"),
		1,
		"报告应指出记录预算。"
	)


func test_editor_contribution_registry_reports_absent_valid_and_invalid_states() -> void:
	var absent_path: String = "user://gf_editor_contribution_registry_absent.json"
	_remove_path_if_exists(absent_path)

	var absent_report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(absent_path)
	var valid_report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(GF_STANDARD_EDITOR_CONTRIBUTIONS_PATH)
	var invalid_report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report("")

	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(absent_report, "ok"),
		"缺席可选清单应保持成功。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(absent_report, "state"),
		"absent",
		"缺席清单必须与空有效清单区分。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(valid_report, "state"),
		"valid",
		"完整标准清单应标记 valid。"
	)
	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(invalid_report, "ok"),
		"无效路径不能伪装成可选清单缺席。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(invalid_report, "state"),
		"invalid",
		"无效路径应标记 invalid。"
	)
	assert_eq(
		_count_report_issue_kind(invalid_report, "invalid_manifest_path"),
		1,
		"无效路径应产生稳定诊断。"
	)


func test_editor_contribution_registry_rejects_oversized_template() -> void:
	var template_path: String = "user://gf_editor_contribution_registry_large_template.gdtemplate"
	var manifest_path: String = "user://gf_editor_contribution_registry_large_template.json"
	_write_text_file(
		template_path,
		"x".repeat(1_048_577)
	)
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.test.editor",
				"template_records": [
					{
						"owner_package_id": "gf.test.editor",
						"source_id": "template.large",
						"type": "Large",
						"label": "Large",
						"base_class": "RefCounted",
						"template_path": template_path,
					},
				],
			}
		)
	)

	var report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	_remove_path_if_exists(manifest_path)
	_remove_path_if_exists(template_path)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(report, "ok"),
		"超大模板必须在读取前失败。"
	)
	assert_eq(
		_count_report_issue_kind(report, "template_too_large"),
		1,
		"报告应指出模板字节预算。"
	)


func test_editor_contribution_registry_enforces_exact_cumulative_template_budget() -> void:
	var manifest_path: String = "user://gf_editor_contribution_registry_template_total.json"
	var template_paths: Array[String] = []
	var template_records: Array[Dictionary] = []
	var one_mebibyte: String = "x".repeat(1_048_576)
	for index: int in 4:
		var template_path: String = "user://gf_editor_contribution_registry_total_%d.gdtemplate" % index
		template_paths.append(template_path)
		_write_text_file(template_path, one_mebibyte)
		template_records.append(
			{
				"owner_package_id": "gf.test.editor",
				"source_id": "template.total.%d" % index,
				"type": "Total%d" % index,
				"label": "Total %d" % index,
				"base_class": "RefCounted",
				"template_path": template_path,
			}
		)
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.test.editor",
				"template_records": template_records,
			}
		)
	)
	var exact_report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)

	var overflow_path: String = "user://gf_editor_contribution_registry_total_overflow.gdtemplate"
	template_paths.append(overflow_path)
	_write_text_file(overflow_path, "z")
	template_records.append(
		{
			"owner_package_id": "gf.test.editor",
			"source_id": "template.total.overflow",
			"type": "Overflow",
			"label": "Overflow",
			"base_class": "RefCounted",
			"template_path": overflow_path,
		}
	)
	_write_text_file(
		manifest_path,
		JSON.stringify(
			{
				"schema_version": GF_EDITOR_CONTRIBUTION_REGISTRY.SCHEMA_VERSION,
				"package_id": "gf.test.editor",
				"template_records": template_records,
			}
		)
	)
	var overflow_report: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_report(manifest_path)
	_remove_path_if_exists(manifest_path)
	for template_path: String in template_paths:
		_remove_path_if_exists(template_path)

	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(exact_report, "ok"),
		"累计 4 MiB 模板应命中闭区间上界。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(exact_report, "state"),
		"valid",
		"精确上界仍应是 valid。"
	)
	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(overflow_report, "ok"),
		"累计模板超过 4 MiB 一字节必须失败。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(overflow_report, "state"),
		"invalid",
		"累计预算超限应标记 invalid。"
	)
	assert_eq(
		_count_report_issue_kind(overflow_report, "template_total_budget_exceeded"),
		1,
		"报告应指出累计模板预算。"
	)


func test_standard_dock_records_use_standard_order_band() -> void:
	var records: Array = _get_standard_editor_records(&"get_dock_records")

	assert_false(
		records.is_empty(),
		"标准库应贡献 dock 页面记录。"
	)
	for record_value: Variant in records:
		var record: Dictionary = GF_VARIANT_ACCESS.as_dictionary(record_value)
		assert_gte(
			GF_VARIANT_ACCESS.get_option_int(record, "order"),
			100,
			"标准库 dock 页面应使用 100+ order 段，避免与 kernel dock 撞位。"
		)


func test_standard_debugger_records_are_injected_without_kernel_hardcoding() -> void:
	var tools: Object = _new_object(GF_PLUGIN_DEBUGGER_TOOLS)
	var records: Array = _get_standard_editor_records(&"get_debugger_plugin_records")
	var standard_script_path: String = "res://addons/gf/standard/utilities/debug/editor/gf_runtime_debugger_plugin.gd"
	var extension_script_path: String = "res://addons/example_extension/editor/example_debugger_plugin.gd"
	var extension_paths: Array[String] = [
		" ",
		standard_script_path,
		" %s " % extension_script_path,
		extension_script_path,
	]
	var normalized: Array = _call_array(
		tools,
		&"_collect_debugger_records",
		[
			{ "debugger_plugin_records": records, },
			extension_paths,
		]
	)

	assert_eq(
		normalized.size(),
		2,
		"标准库记录应优先，并与扩展路径合并去重。"
	)
	if normalized.size() < 2:
		return

	var record: Dictionary = _dictionary_at(normalized, 0)
	var script_path: String = GF_VARIANT_ACCESS.get_option_string(record, "path")
	var extension_record: Dictionary = _dictionary_at(normalized, 1)
	var debugger_script: Script = _load_script_resource(script_path)
	var debugger_source: String = _read_text_file(script_path)
	var plugin_source: String = _read_text_file("res://addons/gf/plugin.gd")
	var enter_tree_source: String = _extract_function_source(
		plugin_source,
		"func _enter_tree() -> void:",
		"func _exit_tree() -> void:"
	)
	var refresh_source: String = _extract_function_source(
		plugin_source,
		"func _apply_editor_contributions_refresh(generation: int) -> void:",
		"func _scan_editor_filesystem() -> bool:"
	)

	assert_eq(
		script_path,
		standard_script_path,
		"Debugger 插件记录应来自 standard 贡献。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(record, "label"),
		"GF Runtime Debugger",
		"Debugger 插件记录应保留显示标签。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(extension_record, "path"),
		extension_script_path,
		"扩展 Debugger 插件路径应追加在标准库记录之后。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(extension_record, "label"),
		extension_script_path,
		"纯路径贡献应使用规范化路径作为诊断标签。"
	)
	assert_true(
		enter_tree_source.contains("GFExtensionSettingsBase.get_enabled_debugger_plugin_paths()"),
		"插件首次装配应查询当前启用扩展的 Debugger 插件路径。"
	)
	assert_true(
		refresh_source.contains("GFExtensionSettingsBase.get_enabled_debugger_plugin_paths()"),
		"插件刷新应重新查询当前启用扩展的 Debugger 插件路径。"
	)
	assert_not_null(debugger_script, "Debugger 插件脚本应可加载。")
	if debugger_script == null:
		return
	assert_true(
		debugger_script.can_instantiate(),
		"Debugger 插件脚本应可实例化。"
	)
	assert_eq(
		String(debugger_script.get_global_name()),
		"GFRuntimeDebuggerPlugin",
		"Debugger 插件记录应指向 GFRuntimeDebuggerPlugin。"
	)
	assert_eq(
		String(debugger_script.get_instance_base_type()),
		"EditorDebuggerPlugin",
		"Runtime Debugger 插件应继承 EditorDebuggerPlugin。"
	)
	assert_true(
		debugger_source.contains("func _has_capture(capture: String) -> bool:"),
		"Runtime Debugger 插件应声明 capture 回调。"
	)
	assert_true(
		debugger_source.contains("GFDiagnosticsUtility.DEBUGGER_CAPTURE_NAME"),
		"Runtime Debugger 插件应声明 GF diagnostics capture。"
	)
	assert_true(
		debugger_source.contains("session.add_session_tab(tab)"),
		"Runtime Debugger 页签应注册到 EditorDebuggerSession。"
	)
	assert_false(
		debugger_source.contains("session.stopped.connect"),
		"stopped 只表示远端断开，不应销毁可复用的会话页签。"
	)
	assert_false(
		debugger_source.contains("tab.queue_free()"),
		"已注册页签必须由 EditorDebuggerSession 统一释放。"
	)


func test_debugger_loader_rejects_non_plugin_before_instantiation() -> void:
	var tools: Object = _new_object(GF_PLUGIN_DEBUGGER_TOOLS)
	var fixture_path: String = "user://gf_invalid_debugger_plugin.gd"
	var side_effect_setting: String = _TEST_PROJECT_SETTING_PREFIX + "invalid_debugger_instantiated"
	_remove_path_if_exists(fixture_path)
	_clear_project_setting_if_exists(side_effect_setting)
	_write_text_file(
		fixture_path,
		"extends RefCounted\n\n" + "func _init() -> void:\n" + "\tProjectSettings.set_setting(" + JSON.stringify(side_effect_setting) + ", true)\n"
	)
	var invalid_script: Script = _load_script_resource(fixture_path)
	var standard_script: Script = _load_script_resource("res://addons/gf/standard/utilities/debug/editor/" + "gf_runtime_debugger_plugin.gd")

	assert_false(
		_call_bool(
			tools,
			&"_is_editor_debugger_plugin_script",
			[invalid_script]
		),
		"普通脚本不得通过 Debugger 插件基类预检。"
	)
	assert_true(
		_call_bool(
			tools,
			&"_is_editor_debugger_plugin_script",
			[standard_script]
		),
		"标准 Debugger 脚本应通过基类预检。"
	)
	var invalid_instance: Variant = _call_value(
		tools,
		&"_load_debugger_plugin",
		[fixture_path, "Invalid fixture"]
	)

	assert_true(
		invalid_instance == null,
		"非法脚本应在实例化前失败关闭。"
	)
	assert_false(
		ProjectSettings.has_setting(side_effect_setting),
		"基类不匹配的脚本不得执行构造逻辑。"
	)
	assert_push_error("[GFPluginDebuggerTools][plugin_debugger_tools.debugger_type_invalid] The Invalid fixture Debugger plugin script must extend EditorDebuggerPlugin.")
	_remove_path_if_exists(fixture_path)


func test_standard_project_setting_records_use_runtime_build_info_constants() -> void:
	var records: Array[Dictionary] = _get_standard_editor_records(&"get_project_setting_records")
	var names: Array[String] = []
	for record: Dictionary in records:
		names.append(GF_VARIANT_ACCESS.get_option_string(record, "name"))

	assert_true(
		names.has(GFBuildInfo.EXPORT_ENABLED_SETTING),
		"导出开关应来自 GFBuildInfo 常量。"
	)
	assert_true(
		names.has(GFBuildInfo.EXPORT_BUILD_METADATA_SETTING),
		"导出元数据设置应来自 GFBuildInfo 常量。"
	)


func test_plugin_project_settings_accepts_contributed_records() -> void:
	var setting_name: String = "gf/test/contributed_project_setting"
	var restore: Dictionary = { "had_setting": ProjectSettings.has_setting(setting_name), "value": ProjectSettings.get_setting(setting_name, null) if ProjectSettings.has_setting(setting_name) else null, }
	_clear_project_setting_if_exists(setting_name)
	var changed: bool = GF_PLUGIN_PROJECT_SETTINGS._ensure_project_setting_records(
		[
			{
				"name": setting_name,
				"default_value": "from-record",
				"type": TYPE_STRING,
				"basic": true,
			},
		]
	)
	var stored_value: String = GF_VARIANT_ACCESS.to_text(ProjectSettings.get_setting(setting_name, ""))
	_restore_project_setting(setting_name, restore)

	assert_true(changed, "通用 ProjectSettings 贡献记录应能写入缺失默认值。")
	assert_eq(
		stored_value,
		"from-record",
		"贡献记录应由所属包提供默认值，kernel 不需要硬编码具体 key。"
	)


func test_plugin_project_settings_retains_project_owned_settings_when_records_disappear() -> void:
	var setting_name: String = "gf/test/retained_project_setting"
	var restore: Dictionary = _set_project_setting(setting_name, "project-owned")

	GF_PLUGIN_PROJECT_SETTINGS.ensure_all([])
	var stored_value: String = GF_VARIANT_ACCESS.to_text(ProjectSettings.get_setting(setting_name, ""))

	_restore_project_setting(setting_name, restore)

	assert_eq(
		stored_value,
		"project-owned",
		"ensure_all 不应清理本次未贡献但已归项目所有的设置。"
	)


func test_plugin_inspector_tools_discovers_enabled_extension_inspectors() -> void:
	var restore: Dictionary = _set_enabled_extensions(
		[
			"gf.capability",
			"gf.flow",
			"gf.save",
		]
	)
	var tools: Object = _new_object(GF_PLUGIN_INSPECTOR_TOOLS)
	var records: Array = _call_array(tools, &"_collect_enabled_extension_inspector_records")
	var paths: Array[String] = []
	for record: Dictionary in records:
		paths.append(GF_VARIANT_ACCESS.get_option_string(record, "path"))

	_restore_enabled_extensions(restore)

	assert_true(
		paths.has("res://addons/gf/extensions/capability/editor/gf_capability_inspector_plugin.gd"),
		"Capability Inspector 路径应由扩展 Tool Contribution 声明。"
	)
	assert_true(
		paths.has("res://addons/gf/extensions/flow/editor/gf_flow_graph_inspector_plugin.gd"),
		"Flow Graph Inspector 路径应由扩展 Tool Contribution 声明。"
	)
	assert_true(
		paths.has("res://addons/gf/extensions/save/editor/gf_persist_properties_inspector_plugin.gd"),
		"Save 属性白名单 Inspector 路径应由扩展 Tool Contribution 声明。"
	)


func test_plugin_import_tools_ignores_null_plugin() -> void:
	var tools: Object = _new_object(GF_PLUGIN_IMPORT_TOOLS)

	_call_void(
		tools,
		&"setup",
		[null]
	)
	_call_void(
		tools,
		&"cleanup",
		[null]
	)

	var import_plugins: Array = GF_VARIANT_ACCESS.as_array(tools.get(&"_import_plugins"))
	assert_true(
		import_plugins.is_empty(),
		"无 EditorPlugin 实例时导入插件辅助脚本不应注册任何对象。"
	)


func test_resource_preview_generator_declines_translation_types_before_resource_fallback() -> void:
	var preview_script: Script = GF_RESOURCE_PREVIEW_GENERATOR
	var has_type_policy: bool = false
	for method: Dictionary in preview_script.get_script_method_list():
		if GF_VARIANT_ACCESS.get_option_string(method, "name") == "_handles_resource_type":
			has_type_policy = true
			break
	assert_true(has_type_policy, "Resource 预览器应暴露可独立验证的私有类型策略。")
	if not has_type_policy:
		return

	assert_false(
		GF_VARIANT_ACCESS.to_bool(preview_script.call(&"_handles_resource_type", "Translation")),
		"Translation 不应进入通用 Resource 预览路径。"
	)
	assert_false(
		GF_VARIANT_ACCESS.to_bool(preview_script.call(&"_handles_resource_type", "OptimizedTranslation")),
		"Translation 子类不应进入通用 Resource 预览路径。"
	)
	assert_true(
		GF_VARIANT_ACCESS.to_bool(preview_script.call(&"_handles_resource_type", "Resource")),
		"通用 Resource fallback 应保持兼容。"
	)
	assert_true(
		GF_VARIANT_ACCESS.to_bool(preview_script.call(&"_handles_resource_type", "PackedScene")),
		"非 Translation 的 Resource 子类应继续由通用预览器处理。"
	)
	assert_false(
		GF_VARIANT_ACCESS.to_bool(preview_script.call(&"_handles_resource_type", "Object")),
		"已知的非 Resource 类型不应进入通用预览路径。"
	)
	assert_true(
		GF_VARIANT_ACCESS.to_bool(preview_script.call(&"_handles_resource_type", "GFUnknownPreviewResource")),
		"未知资源类型应保持既有 fallback 行为。"
	)


func test_resource_preview_generator_uses_resource_icon_property() -> void:
	var source_image: Image = Image.create(
		4,
		2,
		false,
		Image.FORMAT_RGBA8
	)
	source_image.fill(
		Color(
			1.0,
			0.0,
			0.0,
			1.0
		)
	)
	var source_texture: ImageTexture = ImageTexture.create_from_image(source_image)
	var resource: PreviewIconResource = PreviewIconResource.new()
	resource.icon = source_texture

	var source_preview: Texture2D = GF_RESOURCE_PREVIEW_GENERATOR.get_resource_preview_texture(resource)
	var preview_value: Variant = GF_RESOURCE_PREVIEW_GENERATOR.make_preview_texture(
		source_preview,
		Vector2i(8, 8)
	)

	assert_true(
		preview_value is Texture2D,
		"带 icon 字段的 Resource 应生成预览纹理。"
	)
	if not (preview_value is Texture2D):
		return

	var preview_texture: Texture2D = preview_value
	var preview_image: Image = preview_texture.get_image()
	assert_eq(
		preview_texture.get_size(),
		Vector2(8.0, 8.0),
		"预览纹理应使用请求尺寸。"
	)
	assert_lt(
		preview_image.get_pixel(0, 0).a,
		0.1,
		"等比适配后的空白区域应保持透明。"
	)
	assert_gt(
		preview_image.get_pixel(4, 4).a,
		0.9,
		"源图像主体应居中绘制到预览纹理。"
	)


func test_resource_preview_generator_prefers_explicit_preview_method() -> void:
	var icon_image: Image = Image.create(
		2,
		2,
		false,
		Image.FORMAT_RGBA8
	)
	icon_image.fill(
		Color(
			1.0,
			0.0,
			0.0,
			1.0
		)
	)
	var preview_image: Image = Image.create(
		2,
		2,
		false,
		Image.FORMAT_RGBA8
	)
	preview_image.fill(
		Color(
			0.0,
			1.0,
			0.0,
			1.0
		)
	)
	var resource: PreviewMethodResource = PreviewMethodResource.new()
	resource.icon = ImageTexture.create_from_image(icon_image)
	resource.preview_texture = ImageTexture.create_from_image(preview_image)

	var source_preview: Texture2D = GF_RESOURCE_PREVIEW_GENERATOR.get_resource_preview_texture(resource)
	var preview_value: Variant = GF_RESOURCE_PREVIEW_GENERATOR.make_preview_texture(
		source_preview,
		Vector2i(4, 4)
	)

	assert_true(
		preview_value is Texture2D,
		"显式 GF 预览方法应生成预览纹理。"
	)
	if preview_value is Texture2D:
		var texture: Texture2D = preview_value
		var pixel: Color = texture.get_image().get_pixel(2, 2)
		assert_gt(
			pixel.g,
			0.9,
			"显式 GF 预览方法应优先于 icon 字段。"
		)


func test_resource_preview_source_registry_prefers_high_priority_provider() -> void:
	var registry: GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT = GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT.new()
	var low_provider: PreviewSourceProvider = PreviewSourceProvider.new()
	low_provider.texture = _make_preview_test_texture(
		Color(
			1.0,
			0.0,
			0.0,
			1.0
		)
	)
	var high_provider: PreviewSourceProvider = PreviewSourceProvider.new()
	high_provider.texture = _make_preview_test_texture(
		Color(
			0.0,
			1.0,
			0.0,
			1.0
		)
	)

	var low_registered: bool = registry.register_source(
		low_provider,
		{ "source_id": "low", "priority": 1 }
	)
	var high_registered: bool = registry.register_source(
		high_provider,
		{ "source_id": "high", "priority": 100 }
	)
	var result: Dictionary = registry.build_preview_result(
		Resource.new(),
		Vector2i(4, 4)
	)
	var texture: Texture2D = _get_preview_result_texture(result)

	assert_true(low_registered, "低优先级 provider 应可注册。")
	assert_true(high_registered, "高优先级 provider 应可注册。")
	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(result, "ok"),
		"高优先级 provider 应生成预览。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(result, "source_id"),
		"high",
		"注册表应选择最高优先级 provider。"
	)
	assert_not_null(texture, "预览结果应包含生成纹理。")
	if texture != null:
		assert_gt(
			texture.get_image().get_pixel(2, 2).g,
			0.9,
			"高优先级 provider 的纹理应进入最终预览。"
		)


func test_resource_preview_source_registry_reports_unknown_resource_without_source() -> void:
	var registry: GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT = GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT.make_default()
	var result: Dictionary = registry.build_preview_result(
		Resource.new(),
		Vector2i(4, 4)
	)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(result, "ok"),
		"未知 Resource 没有预览来源时不应生成预览。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(result, "status"),
		GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT.STATUS_NO_SOURCE,
		"未知 Resource 应稳定报告 no_source。"
	)
	assert_null(
		_get_preview_result_texture(result),
		"no_source 不应携带纹理对象。"
	)


func test_resource_preview_source_registry_blocks_oversized_source_before_decode() -> void:
	var registry: GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT = GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT.new()
	var oversized_texture: HugePreviewTexture = HugePreviewTexture.new()
	var provider: PreviewSourceProvider = PreviewSourceProvider.new()
	provider.texture = oversized_texture
	var _registered: bool = registry.register_source(
		provider,
		{ "source_id": "huge", "priority": 1 }
	)

	var result: Dictionary = registry.build_preview_result(
		Resource.new(),
		Vector2i(4, 4)
	)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(result, "ok"),
		"超预算源纹理不应生成预览。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(result, "status"),
		GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT.STATUS_SOURCE_TOO_LARGE,
		"超预算源纹理应稳定报告 source_too_large。"
	)
	assert_false(oversized_texture.image_requested, "源纹理超预算时不应调用 get_image 解码。")
	assert_null(
		_get_preview_result_texture(result),
		"source_too_large 不应携带纹理对象。"
	)


func test_resource_preview_source_registry_blocks_oversized_target() -> void:
	var registry: GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT = GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT.new()
	var provider: PreviewSourceProvider = PreviewSourceProvider.new()
	provider.texture = _make_preview_test_texture(
		Color(
			0.0,
			1.0,
			0.0,
			1.0
		)
	)
	var _registered: bool = registry.register_source(
		provider,
		{ "source_id": "small", "priority": 1 }
	)

	var result: Dictionary = registry.build_preview_result(
		Resource.new(),
		Vector2i(2048, 2048)
	)

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(result, "ok"),
		"超预算目标尺寸不应生成预览。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string_name(result, "status"),
		GF_RESOURCE_PREVIEW_SOURCE_REGISTRY_SCRIPT.STATUS_TARGET_TOO_LARGE,
		"超预算目标尺寸应稳定报告 target_too_large。"
	)
	assert_null(
		_get_preview_result_texture(result),
		"target_too_large 不应携带纹理对象。"
	)


func test_resource_path_editor_maps_file_hints_to_resource_types() -> void:
	assert_eq(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.get_base_type_for_hint(PROPERTY_HINT_FILE, "*.tscn,*.scn"),
		"PackedScene",
		"场景扩展名应映射为 PackedScene。"
	)
	assert_eq(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.get_base_type_for_hint(PROPERTY_HINT_FILE, "*.png,*.jpg"),
		"Texture2D",
		"图像扩展名应映射为 Texture2D。"
	)
	assert_eq(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.get_base_type_for_hint(PROPERTY_HINT_FILE, "*.tscn,*.png"),
		"Resource",
		"混合资源类型应回退到 Resource。"
	)
	assert_eq(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.get_base_type_for_hint(PROPERTY_HINT_FILE, "*.txt"),
		"",
		"普通文本文件不应被 ResourcePicker 接管。"
	)
	assert_true(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.should_handle_property(
			TYPE_STRING,
			PROPERTY_HINT_FILE,
			"*.tscn"
		),
		"String + 可识别资源文件 hint 应接管。"
	)
	assert_true(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.should_handle_property(
			TYPE_STRING,
			GF_RESOURCE_PATH_HINT.RESOURCE_PATH,
			"PackedScene"
		),
		"String + GF 资源路径 hint 应接管。"
	)
	assert_false(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.should_handle_property(
			TYPE_STRING,
			PROPERTY_HINT_SAVE_FILE,
			"*.gd"
		),
		"保存目标不是既有资源引用，不应被资源路径编辑器接管。"
	)
	assert_eq(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.get_base_type_for_hint(GF_RESOURCE_PATH_HINT.RESOURCE_PATH, ""),
		"Resource",
		"GF 资源路径 hint 未声明类型时应回退到 Resource。"
	)
	assert_false(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.should_handle_property(
			TYPE_STRING_NAME,
			PROPERTY_HINT_FILE,
			"*.tscn"
		),
		"非 String 字段不应被资源路径编辑器接管。"
	)
	assert_false(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.should_handle_property(
			TYPE_STRING,
			GF_RESOURCE_PATH_HINT.RESOURCE_PATH_ARRAY,
			"PackedScene"
		),
		"单值 String 不应被数组资源路径 hint 接管。"
	)
	var script_filters: PackedStringArray = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_file_filters("Script")
	assert_false(
		script_filters.is_empty(),
		"Script 资源选择器应提供文件过滤器。"
	)
	assert_true(
		script_filters[0].contains("*.gd"),
		"Script 过滤器应包含 GDScript 扩展名。"
	)


func test_codegen_settings_register_output_and_access_policy_semantics() -> void:
	GF_PLUGIN_PROJECT_SETTINGS.ensure_all()
	var access_output_info: Dictionary = _find_project_setting_property_info(GF_PLUGIN_PROJECT_SETTINGS.ACCESS_OUTPUT_SETTING)
	var access_policies_info: Dictionary = _find_project_setting_property_info(GF_PLUGIN_PROJECT_SETTINGS.ACCESS_POLICIES_SETTING)
	var project_access_output_info: Dictionary = _find_project_setting_property_info(GF_PLUGIN_PROJECT_SETTINGS.PROJECT_ACCESS_OUTPUT_SETTING)
	var access_policies_value: Variant = ProjectSettings.get_setting(GF_PLUGIN_PROJECT_SETTINGS.ACCESS_POLICIES_SETTING, null)

	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(
			access_output_info,
			"hint",
			PROPERTY_HINT_NONE
		),
		PROPERTY_HINT_SAVE_FILE,
		"框架访问器输出应使用保存文件语义。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(
			project_access_output_info,
			"hint",
			PROPERTY_HINT_NONE
		),
		PROPERTY_HINT_SAVE_FILE,
		"项目访问器输出应使用保存文件语义。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(
			access_policies_info,
			"type",
			TYPE_NIL
		),
		TYPE_DICTIONARY,
		"访问策略应注册为 Dictionary ProjectSetting。"
	)
	assert_true(
		access_policies_value is Dictionary,
		"访问策略应注册空 Dictionary 默认值。"
	)
	if access_policies_value is Dictionary:
		var access_policies: Dictionary = access_policies_value
		assert_true(
			access_policies.is_empty(),
			"默认访问策略不应为项目预置类型规则。"
		)


func test_project_installers_use_script_resource_path_array_semantics() -> void:
	GF_PLUGIN_PROJECT_SETTINGS.ensure_all()
	var installers_info: Dictionary = _find_project_setting_property_info(GF_PLUGIN_PROJECT_SETTINGS.INSTALLERS_SETTING)

	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(
			installers_info,
			"hint",
			PROPERTY_HINT_NONE
		),
		GF_RESOURCE_PATH_HINT.RESOURCE_PATH_ARRAY,
		"启动 Installer 应使用 GF 资源路径数组编辑器。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(installers_info, "hint_string"),
		"Script",
		"启动 Installer 选择器应只接受 Script 资源。"
	)


func test_resource_path_array_editor_uses_explicit_custom_hint() -> void:
	assert_true(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.should_handle_property(
			TYPE_ARRAY,
			GF_RESOURCE_PATH_HINT.RESOURCE_PATH_ARRAY,
			"PackedScene"
		),
		"Array + GF 资源路径数组 hint 应接管。"
	)
	assert_true(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.should_handle_property(
			TYPE_PACKED_STRING_ARRAY,
			GF_RESOURCE_PATH_HINT.RESOURCE_PATH_ARRAY,
			"*.tscn"
		),
		"PackedStringArray + GF 资源路径数组 hint 应接管。"
	)
	assert_true(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.should_handle_property(
			TYPE_PACKED_STRING_ARRAY,
			GF_RESOURCE_PATH_HINT.RESOURCE_PATH_ARRAY,
			"GFNetworkContract"
		),
		"GDScript 全局 Resource 子类应能作为资源路径数组的精确类型。"
	)
	assert_false(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.should_handle_property(
			TYPE_ARRAY,
			PROPERTY_HINT_FILE,
			"*.tscn"
		),
		"数组字段必须显式使用 GF 资源路径数组 hint，避免误接管普通数组。"
	)
	assert_eq(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.get_base_type_for_hint(GF_RESOURCE_PATH_HINT.RESOURCE_PATH_ARRAY, ""),
		"Resource",
		"资源路径数组 hint 未声明类型时应回退到 Resource。"
	)

	var paths: PackedStringArray = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.to_resource_path_array(
		[
			" res://scene.tscn ",
			&"uid://abc",
			123,
		]
	)
	var packed_value: Variant = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.make_property_value(paths, TYPE_PACKED_STRING_ARRAY)
	var array_value: Variant = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.make_property_value(paths, TYPE_ARRAY)

	assert_eq(
		paths,
		PackedStringArray(
			[
				"res://scene.tscn",
				"uid://abc",
				"",
			]
		),
		"资源路径数组应规范化 String 与 StringName。"
	)
	assert_true(
		packed_value is PackedStringArray,
		"PackedStringArray 字段应写回 PackedStringArray。"
	)
	assert_true(
		array_value is Array,
		"Array 字段应写回 Array。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.as_array(array_value),
		[
			"res://scene.tscn",
			"uid://abc",
			"",
		],
		"Array 写回值应保留路径顺序。"
	)


func test_resource_path_editor_prefers_uid_paths_for_saved_resources() -> void:
	var script_path: String = "res://addons/gf/kernel/core/gf_path_tools.gd"
	var script_resource: Resource = load(script_path)
	var uid: int = ResourceLoader.get_resource_uid(script_path)
	assert_ne(
		uid,
		ResourceUID.INVALID_ID,
		"测试脚本资源应具有 Godot UID。"
	)

	var stable_path: String = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_stable_resource_path(script_resource, true)
	var resolved_path: String = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resolved_resource_path(stable_path, "Script")
	var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(stable_path, "Script")
	var loaded_resource: Resource = GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(stable_path, "Script")

	assert_eq(
		stable_path,
		ResourceUID.id_to_text(uid),
		"保存路径应优先使用 uid://。"
	)
	assert_eq(
		resolved_path,
		script_path,
		"uid:// 路径应能解析回真实 res:// 路径。"
	)
	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(status, "valid"),
		"已注册 UID 状态应有效。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(status, "state"),
		"ok",
		"已注册 UID 状态应标记为 ok。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(status, "resolved_path"),
		script_path,
		"状态字典应暴露解析后的资源路径。"
	)
	assert_true(
		loaded_resource is Script,
		"uid:// 路径应能按类型提示重新加载资源。"
	)


func test_resource_path_editor_rejects_incompatible_cached_types_for_path_and_uid() -> void:
	var script_path: String = "res://addons/gf/kernel/core/gf_path_tools.gd"
	var script_resource: Resource = load(script_path)
	var uid_path: String = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_stable_resource_path(script_resource, true)
	for path: String in [script_path, uid_path]:
		var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(path, "Texture2D")
		assert_false(GFVariantData.get_option_bool(status, "valid"))
		assert_eq(
			GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resolved_resource_path(path, "Texture2D"),
			""
		)
		assert_null(GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(path, "Texture2D"))
		assert_same(
			GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(path, "Script"),
			script_resource
		)


func test_resource_path_duplicate_uid_preserves_chosen_file_until_reverse_mapping_agrees() -> void:
	var root: String = "res://ai_analysis/path-uid-%d" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(root.get_base_dir())
	var original: String = root + "-original.tres"
	var chosen: String = root + "-chosen.tres"
	var id: int = ResourceUID.create_id()
	var uid: String = ResourceUID.id_to_text(id)
	for path: String in [original, chosen]:
		var gradient: Gradient = Gradient.new()
		gradient.resource_name = path
		assert_eq(
			ResourceSaver.save(gradient, path),
			OK
		)
		assert_eq(
			ResourceSaver.set_uid(path, id),
			OK
		)
	if ResourceUID.has_id(id):
		ResourceUID.remove_id(id)
	var unknown: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
		chosen,
		"Gradient",
		true
	)
	assert_eq(
		str(unknown.path),
		chosen
	)
	ResourceUID.add_id(id, original)
	var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
		chosen,
		"Gradient",
		true
	)
	assert_eq(
		str(entry.path),
		chosen
	)
	assert_true(GFVariantData.get_option_bool(entry, "valid"))
	# 运行时只提供已登记的 UID，重复文件头的冲突提示另由真实编辑器冒烟测试覆盖。
	assert_false(GF_RESOURCE_PATH_EDITOR_PROPERTY._uid_matches(id, chosen))
	var resolved: Resource = ResourceLoader.load(
		str(entry.path),
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	assert_eq(resolved.resource_name, chosen)
	var required: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
		chosen,
		"Gradient",
		true,
		true
	)
	assert_true(GFVariantData.get_option_bool(required, "rejected"))
	assert_eq(
		str(required.state),
		"uid_required"
	)
	var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
		chosen,
		"Gradient",
		entry
	)
	assert_eq(
		str(status.path),
		chosen
	)
	ResourceUID.set_id(id, chosen)
	status = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
		chosen,
		"Gradient",
		entry
	)
	assert_false(status.has("uid_conflict"))
	assert_false(status.has("message_diagnostic"))
	assert_eq(
		str(
			GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				chosen,
				"Gradient",
				false
			).path
		),
		chosen
	)
	assert_eq(
		str(
			GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				chosen,
				"Gradient",
				true,
				true
			).path
		),
		uid
	)
	ResourceUID.remove_id(id)
	_remove_path_if_exists(chosen)
	_remove_path_if_exists(original)


func test_resource_path_refresh_uses_current_native_type_even_with_a_stale_cache() -> void:
	for valid: bool in [false, true]:
		var path: String = "res://ai_analysis/path-native-%d.tres" % Time.get_ticks_usec()
		var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var curve: Resource = Curve.new()
		var texture: Resource = GradientTexture2D.new()
		var previous: Resource = curve if valid else texture
		var current: Resource = texture if valid else curve
		assert_eq(
			ResourceSaver.save(previous, path),
			OK
		)
		var held: Resource = ResourceLoader.load(path)
		assert_eq(
			ResourceSaver.save(current, path),
			OK
		)
		var id: int = ResourceUID.create_id()
		assert_eq(
			ResourceSaver.set_uid(path, id),
			OK
		)
		if not ResourceUID.has_id(id):
			ResourceUID.add_id(id, path)
		var addresses: PackedStringArray = [path, ResourceUID.id_to_text(id)]
		for address: String in addresses:
			var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				address,
				"Texture2D",
				true
			)
			assert_eq(
				GFVariantData.get_option_bool(entry, "valid"),
				valid
			)
			assert_false(entry.has("source_sha256"))
			await get_tree().process_frame
			var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
				str(entry.path),
				"Texture2D",
				entry
			)
			assert_eq(
				str(status.state),
				str(entry.state)
			)
		assert_eq(
			GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.summarize_resource_paths(addresses, "Texture2D"),
			{ "invalid_count": 0 if valid else 2, "unverified_count": 0 }
		)
		assert_same(
			ResourceLoader.get_cached_ref(path),
			held
		)
		ResourceUID.remove_id(id)
		_remove_path_if_exists(path)


func test_resource_path_refresh_preserves_explicit_load_failure_until_source_changes() -> void:
	var path: String = "res://ai_analysis/level-%d.gfsceneprobe" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	_write_text_file(path, "partial")
	var id: int = ResourceUID.create_id()
	ResourceUID.add_id(id, path)
	var uid: String = ResourceUID.id_to_text(id)
	var loader: SceneLoaderProbe = SceneLoaderProbe.new()
	ResourceLoader.add_resource_format_loader(loader, true)
	var addresses: PackedStringArray = [path, uid]
	var submitted: Dictionary[String, Dictionary] = {}
	for address: String in addresses:
		var initial: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(address, "PackedScene")
		assert_true(GFVariantData.get_option_bool(initial, "valid"))
		assert_eq(
			loader.attempts,
			submitted.size()
		)
		var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			address,
			"PackedScene",
			false
		)
		assert_engine_error("Failed loading resource")
		assert_engine_error("Error loading resource")
		assert_eq(
			str(entry.state),
			"unverified_type"
		)
		assert_eq(
			str(entry.path),
			address
		)
		submitted[address] = entry
	for _refresh: int in 2:
		var rows: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
			addresses,
			"PackedScene",
			submitted
		)
		assert_eq(
			GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._summarize(rows),
			{ "invalid_count": 0, "unverified_count": 2 }
		)
		for address: String in addresses:
			var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
				address,
				"PackedScene",
				submitted[address]
			)
			assert_eq(
				str(status.state),
				"unverified_type"
			)
			assert_false(GFVariantData.get_option_bool(status, "valid"))
			submitted[address] = status
		await get_tree().process_frame
	# 相同字节下只有 UID 改指向，先前的失败也不能沿用。
	var other: String = path + ".gfsceneprobe"
	_write_text_file(other, "partial")
	ResourceUID.set_id(id, other)
	var redirected: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
		uid,
		"PackedScene",
		submitted[uid]
	)
	assert_eq(
		str(redirected.resolved_path),
		other
	)
	assert_true(GFVariantData.get_option_bool(redirected, "valid"))
	ResourceUID.set_id(id, path)
	_remove_path_if_exists(other)
	assert_eq(loader.attempts, 2)
	_write_text_file(path, "complete")
	var repaired: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
		addresses,
		"PackedScene",
		submitted
	)
	assert_eq(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._summarize(repaired),
		{ "invalid_count": 0, "unverified_count": 0 }
	)
	assert_eq(loader.attempts, 2)
	for address: String in addresses:
		var verified: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			address,
			"PackedScene",
			false
		)
		assert_true(GFVariantData.get_option_bool(verified, "valid"))
	assert_eq(loader.attempts, 4)
	ResourceLoader.remove_resource_format_loader(loader)
	ResourceUID.remove_id(id)
	_remove_path_if_exists(path)


func test_resource_path_generic_hint_allows_specialized_loaders_with_or_without_cache() -> void:
	var kind: String = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_base_type_for_hint(GF_RESOURCE_PATH_HINT.RESOURCE_PATH, "")
	assert_eq(kind, "Resource")
	assert_eq(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.get_base_type_for_hint(PROPERTY_HINT_FILE, "*.gd,*.tres"),
		kind
	)
	var filters: PackedStringArray = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_file_filters(kind)
	for extension: String in ["gd", "gdshader"]:
		assert_true(filters[0].split(" ; ")[0].split(", ").has("*." + extension))
		_check_generic_resource_path(
			kind,
			extension,
			false
		)
		_check_generic_resource_path(
			kind,
			extension,
			true
		)


func test_resource_path_checks_are_scoped_to_address_type_and_exact_file_content() -> void:
	var path: String = "res://ai_analysis/path-confirm-%d.tres" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	assert_eq(
		ResourceSaver.save(
			GFInputDeadzoneModifier.new(),
			path
		),
		OK
	)
	var id: int = ResourceUID.create_id()
	ResourceUID.add_id(id, path)
	var uid: String = ResourceUID.id_to_text(id)
	var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
		uid,
		"GFNetworkContract",
		false
	)
	assert_eq(
		str(entry.state),
		"missing_or_type_mismatch"
	)
	await get_tree().process_frame
	var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
		uid,
		"GFNetworkContract",
		entry
	)
	assert_eq(
		str(status.state),
		"missing_or_type_mismatch"
	)
	status = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
		uid,
		"GFInputModifier",
		entry
	)
	assert_eq(
		str(status.state),
		"unverified_type"
	)
	var other: String = path + ".tres"
	assert_eq(
		DirAccess.copy_absolute(path, other),
		OK
	)
	ResourceUID.set_id(id, other)
	status = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
		uid,
		"GFNetworkContract",
		entry
	)
	assert_eq(
		str(status.state),
		"unverified_type"
	)
	ResourceUID.set_id(id, path)
	var held: Resource = ResourceLoader.load(path)
	assert_true(held is GFInputDeadzoneModifier)
	assert_eq(
		ResourceSaver.save(
			GFNetworkContract.new(),
			path
		),
		OK
	)
	status = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
		uid,
		"GFNetworkContract",
		entry
	)
	assert_eq(
		str(status.state),
		"unverified_type"
	)
	# 提交别名后，单项与数组刷新使用的都是实际保存的地址。
	for address: String in [
		uid,
		path.replace("res://", "res://./"),
		path.replace("res://", "res://addons/../"),
	]:
		entry = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			address,
			"GFNetworkContract",
			false
		)
		assert_true(GFVariantData.get_option_bool(entry, "valid"))
		assert_eq(
			str(entry.path),
			path
		)
		assert_eq(
			str(entry.resolved_path),
			path
		)
		await get_tree().process_frame
		status = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
			path,
			"GFNetworkContract",
			entry
		)
		assert_eq(
			str(status.state),
			"ok"
		)
		var rows: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
			[path],
			"GFNetworkContract",
			{ path: entry }
		)
		assert_eq(
			str(rows[0].state),
			"ok"
		)
	assert_same(
		ResourceLoader.get_cached_ref(path),
		held
	)
	ResourceUID.remove_id(id)
	_remove_path_if_exists(path)
	_remove_path_if_exists(other)


func test_resource_path_distinguishes_missing_script_from_unscripted_resources() -> void:
	var kind: String = "GFNetworkContract"
	var missing: String = GF_RESOURCE_PATH_EDITOR_PROPERTY._loaded_type_state(
		null,
		kind,
		{},
		{}
	)
	assert_eq(missing, "unverified_type")
	for suffix: String in ["tres", "res"]:
		var path: String = "res://ai_analysis/path-partial-%d." % Time.get_ticks_usec() + suffix
		var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		assert_eq(
			ResourceSaver.save(
				Resource.new(),
				path
			),
			OK
		)
		var partial: Resource = ResourceLoader.load(path)
		var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			path,
			kind,
			false
		)
		assert_eq(
			str(entry.state),
			"missing_or_type_mismatch"
		)
		await get_tree().process_frame
		var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
			path,
			kind,
			entry
		)
		assert_eq(
			str(status.state),
			"missing_or_type_mismatch"
		)
		# 模拟编辑器无法加载依赖时返回的原生对象，避免人为触发引擎的缺文件错误。
		assert_eq(
			ResourceSaver.save(
				GFNetworkContract.new(),
				path
			),
			OK
		)
		assert_true(partial.get_script() == null)
		var unverified: String = GF_RESOURCE_PATH_EDITOR_PROPERTY._loaded_type_state(
			partial,
			kind,
			{},
			{}
		)
		assert_eq(unverified, "unverified_type")
		var repaired: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			path,
			kind,
			false
		)
		assert_eq(
			str(repaired.state),
			"ok"
		)
		assert_true(partial.get_script() == null)
		_remove_path_if_exists(path)


func test_resource_path_refresh_tracks_script_uid_resolution_for_success_and_mismatch() -> void:
	var path: String = "res://ai_analysis/script-binding-%d.tres" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var original: String = path + ".gd"
	var other: String = path + "-other.gd"
	_write_text_file(original, "extends GFNetworkContract\n")
	_write_text_file(other, "extends Resource\n")
	var script_id: int = ResourceUID.create_id()
	ResourceUID.add_id(script_id, original)
	var id: int = ResourceUID.create_id()
	ResourceUID.add_id(id, path)
	var uid: String = ResourceUID.id_to_text(id)
	var header: String = '[gd_resource type="Resource" format=3 uid="%s"]\n' % uid
	var external: String = (
		'[ext_resource type="Script" uid="%s" path="%s" id="1"]\n'
		% [ResourceUID.id_to_text(script_id), original]
	)
	_write_text_file(
		path,
		header + external + '[resource]\nscript = ExtResource("1")\n'
	)
	var held: Resource = ResourceLoader.load(path)
	assert_true(held is GFNetworkContract)
	var attached: Script = held.get_script()
	var addresses: PackedStringArray = [path, uid]
	var entries: Dictionary[String, Dictionary] = {}
	for target: String in [original, other]:
		var expected: String = "ok" if target == original else "missing_or_type_mismatch"
		for address: String in addresses:
			var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				address,
				"GFNetworkContract",
				address == uid
			)
			assert_eq(
				str(entry.state),
				expected
			)
			entries[address] = entry
		await get_tree().process_frame
		var rows: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
			addresses,
			"GFNetworkContract",
			entries
		)
		for row: Dictionary in rows:
			assert_eq(
				str(row.state),
				expected
			)
		ResourceUID.remove_id(script_id)
		var missing: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
			uid,
			"GFNetworkContract",
			entries[uid]
		)
		assert_eq(
			str(missing.state),
			"unverified_type"
		)
		ResourceUID.add_id(
			script_id,
			other if target == original else original
		)
		rows = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
			addresses,
			"GFNetworkContract",
			entries
		)
		assert_eq(
			GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._summarize(rows),
			{ "invalid_count": 0, "unverified_count": 2 }
		)
		var retained: Script = held.get_script()
		assert_same(retained, attached)
		assert_true(held is GFNetworkContract)
	ResourceUID.remove_id(id)
	ResourceUID.remove_id(script_id)
	for file: String in [
		path,
		original,
		other,
	]:
		_remove_path_if_exists(file)
		_remove_path_if_exists(file + ".uid")


func test_direct_script_submission_checks_native_type_without_running_initializers() -> void:
	var path: String = "res://ai_analysis/installer-%d.gd" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	const KEY: StringName = &"_gf_installer_init"
	const CODE: String = """@tool
extends GFInstaller
static func _static_init() -> void:
	Engine.set_meta(&"_gf_installer_init", true)
"""
	_write_text_file(path, CODE)
	for kind: String in [
		"Script",
		"GDScript",
		"Resource",
	]:
		var cold: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			path,
			kind,
			false
		)
		assert_eq(
			str(cold.state),
			"ok",
			kind
		)
		assert_false(Engine.has_meta(KEY))
	var held: Script = ResourceLoader.load(path)
	assert_true(Engine.has_meta(KEY))
	Engine.remove_meta(KEY)
	for _submission: int in 3:
		var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			path,
			"Script",
			true
		)
		assert_eq(
			str(entry.state),
			"ok"
		)
		assert_false(Engine.has_meta(KEY))
		assert_same(
			ResourceLoader.get_cached_ref(path),
			held
		)
		path = str(entry.path)
	if Engine.has_meta(KEY):
		Engine.remove_meta(KEY)
	_remove_path_if_exists(held.resource_path)
	_remove_path_if_exists(held.resource_path + ".uid")


func test_resource_path_text_scene_requires_complete_sections_before_confirmation() -> void:
	const ROOT: String = '[node name="Root" type="Node"]\n'
	const SUB: String = '[sub_resource type="Resource" id="2"]\n'
	const CONNECTION: String = '[connection signal="ready" from="." to="." method="_ready"]\n'
	const EDITABLE: String = '[editable path="Child"]\n'
	const CHILD: String = '[node name="Child" parent="." instance=ExtResource("1")]\n'
	var path: String = "res://ai_analysis/structure-%d.tscn" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var child_path: String = path + ".child.tscn"
	var external: String = '[ext_resource type="PackedScene" path="%s" id="1"]\n' % child_path
	_write_text_file(
		child_path,
		"[gd_scene format=3]\n" + ROOT
	)
	var incomplete: Array[String] = [
		ROOT + "[connection]\n",
		ROOT + "[editable]\n",
		ROOT + external,
		ROOT + SUB,
		SUB + external + ROOT,
		CONNECTION + ROOT,
		EDITABLE + ROOT,
		ROOT + CONNECTION + "unexpected = 1\n",
		external + "unexpected = 1\n" + ROOT,
		ROOT + CHILD,
		ROOT + '[editable path=42]',
		ROOT + CONNECTION.replace('method="_ready"', 'method=[]'),
		SUB.replace('type="Resource"', "") + ROOT,
		external.replace('id="1"', "") + ROOT,
	]
	for field: String in [
		'signal="ready"',
		'from="."',
		'to="."',
		'method="_ready"',
	]:
		incomplete.append(ROOT + CONNECTION.replace(field, ""))
	for body: String in incomplete:
		_check_scene_sections(
			path,
			body,
			"unverified_type"
		)
	# 继承场景可以只声明根实例。连接和 editable 之间允许出现其他节点。
	for body: String in [
		ROOT + CONNECTION,
		external + '[node name="Root" instance=ExtResource("1")]\n' + CONNECTION,
		external + SUB + ROOT + CHILD + EDITABLE + CONNECTION,
		external + ROOT + CONNECTION + CHILD + EDITABLE,
		ROOT + '[connection signal=&"ready" from=NodePath(".") to="." method=&"_ready"]',
	]:
		_check_scene_sections(
			path,
			body,
			"ok"
		)
		assert_true(
			ResourceLoader.load(
				path,
				"PackedScene",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			) is PackedScene
		)
	_remove_path_if_exists(path)
	_remove_path_if_exists(child_path)


func test_resource_path_text_scene_needs_a_complete_value_after_every_cut() -> void:
	var path: String = "res://ai_analysis/cut-%d.tscn" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var node: Node2D = Node2D.new()
	node.name = "Root"
	node.position = Vector2(17, 23)
	var scene: PackedScene = PackedScene.new()
	assert_eq(
		scene.pack(node),
		OK
	)
	node.free()
	assert_eq(
		ResourceSaver.save(scene, path),
		OK
	)
	scene = null
	var id: int = ResourceUID.create_id()
	assert_eq(
		ResourceSaver.set_uid(path, id),
		OK
	)
	ResourceUID.add_id(id, path)
	var uid: String = ResourceUID.id_to_text(id)
	var full: String = FileAccess.get_file_as_string(path)
	var value: String = var_to_str(Vector2(17, 23))
	var start: int = full.find(value)
	assert_gte(start, 0)
	# 在引擎实际保存的场景上逐字截断，包含只有类型名、缺少左括号的边界。最后恢复原文件。
	for size: int in range(value.length() + 1):
		var complete: bool = size == value.length()
		_write_text_file(
			path,
			full if complete else full.left(start + size)
		)
		for address: String in [path, uid]:
			_check_scene_confirmation(
				address,
				"ok" if complete else "unverified_type",
				value.left(size)
			)
			var strict: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				address,
				"PackedScene",
				true,
				true
			)
			assert_eq(
				GF_VARIANT_ACCESS.get_option_bool(strict, "rejected"),
				not complete
			)
		assert_false(ResourceLoader.has_cached(path))
	ResourceUID.remove_id(id)
	_remove_path_if_exists(path)


func test_resource_path_nested_dictionary_checks_every_key_and_value() -> void:
	var valid: Array[String] = [
		'{"bonus":[1, 123456, 2]}',
		'{"a:b": [{&"nested": Array[int]([1, 2, 3])}], "more": {},}',
		'Dictionary[String, Array]({"items": [{"stats": [1,2]}]})',
		'{1:2, 2:3, Vector2(1,2): [; comment\n#abc, true]}',
		'{[1,2]: {1: "a:b,]"}}',
	]
	var invalid: Array[String] = [
		'{"bonus":[1, , 2]}',
		'[{"bonus":[1, , 2]}]',
		'Dictionary[String, Array]({"bonus": Array[int]([1,,2])})',
		'{"stats":{"bonus":[1,,2]}}',
		'{[1,,2]: 0}',
		'{"bonus":}',
		'{:[]}',
		'{"a" 1}',
		'{"a": 1 "b": 2}',
		'{"a": [1],, "b": 2}',
		'{"a": [1}]}',
		'{"a": [1, 2]',
	]
	for scene: bool in [false, true]:
		var kind: String = "PackedScene" if scene else "Resource"
		var suffix: String = ".tscn" if scene else ".tres"
		var path: String = "res://ai_analysis/nested-%d" % Time.get_ticks_usec() + suffix
		var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var id: int = ResourceUID.create_id()
		var uid: String = ResourceUID.id_to_text(id)
		ResourceUID.add_id(id, path)
		var header: String = '[gd_resource type="Resource" format=3 uid="%s"]\n[resource]\n'
		if scene:
			header = '[gd_scene format=3 uid="%s"]\n[node name="Root" type="Node"]\n'
		for value: String in valid + invalid:
			var accepted: bool = value in valid
			var expected: String = "ok" if accepted else "unverified_type"
			_write_text_file(
				path,
				header % uid + "metadata/value = " + value + "\n"
			)
			for address: String in [path, uid]:
				_check_scene_confirmation(
					address,
					expected,
					value,
					kind
				)
				var strict: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
					address,
					kind,
					true,
					true
				)
				assert_eq(
					GF_VARIANT_ACCESS.get_option_bool(strict, "rejected"),
					not accepted,
					value
				)
			assert_false(ResourceLoader.has_cached(path))
			if accepted:
				assert_not_null(
					ResourceLoader.load(
						path,
						kind,
						ResourceLoader.CACHE_MODE_IGNORE_DEEP
					),
					value
				)
		ResourceUID.remove_id(id)
		_remove_path_if_exists(path)


func test_resource_path_text_values_cannot_consume_the_following_section() -> void:
	const ROOT: String = '[node name="Root" type="Node"]\nmetadata/value = '
	const CHILD: String = '[node name="Child" type="Node" parent="."]\n'
	var path: String = "res://ai_analysis/boundary-%d.tscn" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var id: int = ResourceUID.create_id()
	var uid: String = ResourceUID.id_to_text(id)
	var header: String = '[gd_scene format=3 uid="%s"]\n' % uid
	ResourceUID.add_id(id, path)
	var valid: Array[String] = [
		"#ff0000\n" + CHILD,
		"#abc ; short color\n" + CHILD,
		"#ff0000cc\n" + CHILD,
		"; list follows\n[\n; item\n#abc, [1, 2,], [],\n]\n" + CHILD,
		'Array[String](["[node]", "[resource]", "#ff0000"])\n' + CHILD,
		'[[], Array[int]([2, 3]), {"title": "[node]"}]\n' + CHILD,
		"[" + "1,".repeat(10000) + "2]\n" + CHILD,
	]
	var missing: Array[String] = [
		"\n" + CHILD,
		"; ignored value: [1]\n\n" + CHILD,
		'\n[connection signal="ready" from="." to="." method="_ready"]',
		'\n[editable path="Child"]',
		'\n[sub_resource type="Resource" id="1"]',
		"\n[resource]",
		"\n[node]",
		"[1, [node]]",
		"Array[int]([node])",
		"[1,2,,]",
		"[" + "1,".repeat(10000) + "[node]]",
		"#ff0000",
	]
	for accepted: bool in [false, true]:
		for value: String in (valid if accepted else missing):
			_write_text_file(
				path,
				header + ROOT + value
			)
			for address: String in [path, uid]:
				_check_scene_confirmation(
					address,
					"ok" if accepted else "unverified_type",
					value.left(80)
				)
				var strict: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
					address,
					"PackedScene",
					true,
					true
				)
				assert_eq(
					GF_VARIANT_ACCESS.get_option_bool(strict, "rejected"),
					not accepted
				)
			assert_false(ResourceLoader.has_cached(path))
			if accepted:
				assert_true(
					ResourceLoader.load(
						path,
						"PackedScene",
						ResourceLoader.CACHE_MODE_IGNORE_DEEP
					) is PackedScene
				)
	ResourceUID.remove_id(id)
	_remove_path_if_exists(path)


func test_resource_path_text_values_distinguish_literals_from_constructor_prefixes() -> void:
	const BODY: String = '[node name="Root" type="Node"]\nmetadata/value = '
	var path: String = "res://ai_analysis/value-%d.tscn" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	for value: String in [
		"tru",
		"-",
		"1e-",
		"&",
		'& "name"',
		"Unknown",
		"NodePath ; no value\n",
		"SubResource",
		"PackedStringArray",
		"Array[String]",
		"Array[String]()",
		"Dictionary[String, int]",
		"Dictionary[String, int]([])",
		'Vector3\n[node name="Child" type="Node" parent="."]',
	]:
		_check_scene_sections(
			path,
			BODY + value,
			"unverified_type"
		)
	for value: String in [
		"true",
		"null",
		"-1.23e+5",
		"nan",
		"-inf",
		'&"name"',
		'"Vector2"',
		'NodePath(".")',
		'PackedStringArray(");")',
		'Array[String](["one"])',
		'Dictionary[String, int]({"two": 2})',
	]:
		_check_scene_sections(
			path,
			BODY + value,
			"ok"
		)
	_remove_path_if_exists(path)


func _check_scene_sections(
	path: String,
	body: String,
	expected: String
) -> void:
	_write_text_file(
		path,
		"[gd_scene format=3]\n" + body
	)
	_check_scene_confirmation(
		path,
		expected,
		body
	)
	assert_false(ResourceLoader.has_cached(path))


func _check_scene_confirmation(
	path: String,
	expected: String,
	body: String,
	kind: String = "PackedScene"
) -> void:
	var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
		path,
		kind,
		false
	)
	var refreshed: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
		path,
		kind,
		entry
	)
	var rows: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
		[path],
		kind,
		{ path: entry }
	)
	for result: Dictionary in [
		entry,
		refreshed,
		rows[0],
	]:
		assert_eq(
			str(result.state),
			expected,
			body
		)


func test_resource_path_embedded_tools_are_never_constructed_during_submission() -> void:
	const KEY: StringName = &"_gf_path_embedded_init"
	const CODE: String = """@tool
extends Node
static func _static_init() -> void:
	Engine.set_meta(&"_gf_path_embedded_init", true)
"""
	for scene: bool in [true, false]:
		var path: String = "res://ai_analysis/tool-%d" % Time.get_ticks_usec()
		var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var text: String = path + (".tscn" if scene else ".tres")
		var binary: String = path + (".scn" if scene else ".res")
		var kind: String = "PackedScene" if scene else "GFNetworkContract"
		var source: String = CODE if scene else CODE.replace("extends Node", "extends GFNetworkContract")
		var header: String = '[gd_scene format=3]' if scene else '[gd_resource type="Resource" format=3]'
		var root: String = '[node name="Level" type="Node"]' if scene else '[resource]'
		var document: String = header + '\n[sub_resource type="GDScript" id="GDScript_1"]\nscript/source = '
		document += var_to_str(source) + "\n" + root + '\nscript = SubResource("GDScript_1")\n'
		_write_text_file(text, document)
		_check_read_only_submission(
			text,
			kind,
			KEY
		)
		# 真正加载后计数标记必须出现，证明测试能区分声明检查和构造脚本。
		var held: Resource = ResourceLoader.load(text)
		assert_true(Engine.has_meta(KEY))
		if Engine.has_meta(KEY):
			Engine.remove_meta(KEY)
		_check_read_only_submission(
			text,
			kind,
			KEY
		)
		assert_same(
			ResourceLoader.get_cached_ref(text),
			held
		)
		for flags: int in [0, ResourceSaver.FLAG_COMPRESS]:
			assert_eq(
				ResourceSaver.save(
					held,
					binary,
					flags
				),
				OK
			)
			_check_read_only_submission(
				binary,
				kind,
				KEY
			)
		if scene:
			_write_text_file(
				text,
				document + "position = Vector2(4,"
			)
			var failed: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				text,
				kind,
				false
			)
			assert_eq(
				str(failed.state),
				"unverified_type"
			)
			var refreshed: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
				text,
				kind,
				failed
			)
			assert_eq(
				str(refreshed.state),
				"unverified_type"
			)
			assert_same(
				ResourceLoader.get_cached_ref(text),
				held
			)
			_write_text_file(text, document)
			_check_read_only_submission(
				text,
				kind,
				KEY
			)
		for file: String in [text, binary]:
			_remove_path_if_exists(file)


func test_resource_path_cold_script_binding_checks_the_declaration_without_executing_it() -> void:
	const KEY: StringName = &"_gf_path_external_init"
	const CODE: String = """@tool
extends GFNetworkContract
static func _static_init() -> void:
	Engine.set_meta(&"_gf_path_external_init", true)
"""
	var path: String = "res://ai_analysis/external-%d.tres" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var script: String = path + ".gd"
	_write_text_file(script, CODE)
	_write_text_file(
		path,
		'[gd_resource type="Resource" format=3]\n[ext_resource type="Script" path="%s" id="1"]\n[resource]\nscript = ExtResource("1")\n' % script
	)
	for kind: String in [
		"Resource",
		"GFNetworkContract",
		"GFInputModifier",
	]:
		var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			path,
			kind,
			false
		)
		assert_eq(
			str(entry.state),
			"missing_or_type_mismatch" if kind == "GFInputModifier" else "ok"
		)
		assert_false(Engine.has_meta(KEY))
		assert_false(ResourceLoader.has_cached(script))
	if Engine.has_meta(KEY):
		Engine.remove_meta(KEY)
	for file: String in [
		path,
		script,
		script + ".uid",
	]:
		_remove_path_if_exists(file)


func _check_read_only_submission(
	path: String,
	kind: String,
	key: StringName
) -> void:
	var id: int = ResourceUID.create_id()
	ResourceUID.add_id(id, path)
	var uid: String = ResourceUID.id_to_text(id)
	var addresses: PackedStringArray = [path, uid]
	var entries: Dictionary[String, Dictionary] = {}
	var held: Resource = ResourceLoader.get_cached_ref(path)
	for address: String in [
		path,
		uid,
		uid,
	]:
		var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			address,
			kind,
			address == uid
		)
		assert_eq(
			str(entry.state),
			"ok"
		)
		entries[address] = entry
		assert_false(Engine.has_meta(key))
		if Engine.has_meta(key):
			Engine.remove_meta(key)
	var rows: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
		addresses,
		kind,
		entries
	)
	assert_eq(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._summarize(rows),
		{ "invalid_count": 0, "unverified_count": 0 }
	)
	assert_same(
		ResourceLoader.get_cached_ref(path),
		held
	)
	ResourceUID.remove_id(id)


func test_resource_path_check_does_not_repeat_tool_script_static_initialization() -> void:
	var path: String = "res://ai_analysis/verify-tool-%d.tres" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var leaf: String = path + ".gd"
	const CODE: String = """@tool
extends GFNetworkContract
# class_name IgnoredInComments
static func _static_init() -> void:
	Engine.set_meta(&"_gf_path_test_initialized", true)
"""
	const KEY: StringName = &"_gf_path_test_initialized"
	_write_text_file(leaf, CODE)
	var script: GDScript = ResourceLoader.load(leaf)
	var held: Resource = Resource.new()
	held.set_script(script)
	assert_true(Engine.has_meta(KEY))
	Engine.remove_meta(KEY)
	assert_eq(
		ResourceSaver.save(held, path),
		OK
	)
	for _submission: int in 2:
		var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			path,
			"GFNetworkContract",
			false
		)
		assert_eq(
			str(entry.state),
			"ok"
		)
		assert_false(Engine.has_meta(KEY))
		var attached: Script = held.get_script()
		assert_same(attached, script)
		assert_same(
			ResourceLoader.get_cached_ref(leaf),
			script
		)
	if Engine.has_meta(KEY):
		Engine.remove_meta(KEY)
	for file: String in [
		path,
		leaf,
		leaf + ".uid",
	]:
		_remove_path_if_exists(file)


func test_resource_path_verification_tracks_external_scripts_and_unnamed_bases_without_reloading() -> void:
	for change_parent: bool in [false, true]:
		var path: String = "res://ai_analysis/path-script-%d.tres" % Time.get_ticks_usec()
		var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var leaf: String = path + ".gd"
		var parent: String = path + "-base.gd"
		_write_text_file(parent, "extends GFNetworkContract\n")
		_write_text_file(
			leaf,
			'extends "%s"\n' % parent
		)
		var parent_id: int = ResourceUID.create_id()
		ResourceUID.add_id(parent_id, parent)
		var source: Resource = Resource.new()
		source.set_script(ResourceLoader.load(leaf))
		assert_eq(
			ResourceSaver.save(source, path),
			OK
		)
		var id: int = ResourceUID.create_id()
		assert_eq(
			ResourceSaver.set_uid(path, id),
			OK
		)
		if not ResourceUID.has_id(id):
			ResourceUID.add_id(id, path)
		var held: Resource = ResourceLoader.load(path)
		assert_true(held is GFNetworkContract)
		var attached: Script = held.get_script()
		var changed: Script = attached.get_base_script() if change_parent else attached
		var previous: String = changed.source_code
		var uid: String = ResourceUID.id_to_text(id)
		var addresses: PackedStringArray = [path, uid]
		var entries: Dictionary[String, Dictionary] = {}
		for address: String in addresses:
			var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				address,
				"GFNetworkContract",
				address == uid
			)
			assert_eq(
				str(entry.state),
				"ok"
			)
			entries[address] = entry
		ResourceUID.remove_id(parent_id)
		var stale: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
			path,
			"GFNetworkContract",
			entries[path]
		)
		assert_eq(
			str(stale.state),
			"unverified_type"
		)
		ResourceUID.add_id(parent_id, parent)
		_write_text_file(changed.resource_path, "extends Resource\n")
		await get_tree().process_frame
		var rows: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
			addresses,
			"GFNetworkContract",
			entries
		)
		assert_eq(
			GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._summarize(rows),
			{ "invalid_count": 0, "unverified_count": 2 }
		)
		for address: String in addresses:
			var retry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				address,
				"GFNetworkContract",
				address == uid
			)
			assert_eq(
				str(retry.state),
				"unverified_type"
			)
			assert_false(GFVariantData.get_option_bool(retry, "valid"))
			assert_null(GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(address, "GFNetworkContract"))
		var retained: Script = held.get_script()
		assert_same(retained, attached)
		assert_eq(changed.source_code, previous)
		assert_true(held is GFNetworkContract)
		# 模拟用户重载临时脚本。只有这一步可改变持有者的脚本类型。
		changed.source_code = FileAccess.get_file_as_string(changed.resource_path)
		_assert_pending_script_submissions(addresses, uid)
		assert_true(held is GFNetworkContract)
		assert_eq(
			changed.reload(true),
			OK
		)
		for address: String in addresses:
			var fresh: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				address,
				"GFNetworkContract",
				address == uid
			)
			assert_eq(
				str(fresh.state),
				"missing_or_type_mismatch"
			)
		# 反向切换。未编译的文本不能证明类型已恢复。
		_write_text_file(changed.resource_path, previous)
		changed.source_code = previous
		_assert_pending_script_submissions(addresses, uid)
		assert_eq(
			changed.reload(true),
			OK
		)
		for address: String in addresses:
			var restored: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				address,
				"GFNetworkContract",
				address == uid
			)
			assert_eq(
				str(restored.state),
				"ok"
			)
			entries[address] = restored
		# 文件与文本最终都没变，只有已加载的继承关系变化。刷新仍须撤回旧凭据。
		changed.source_code = "extends Resource\n"
		assert_eq(
			changed.reload(true),
			OK
		)
		changed.source_code = previous
		rows = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
			addresses,
			"GFNetworkContract",
			entries
		)
		assert_eq(
			GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._summarize(rows),
			{ "invalid_count": 0, "unverified_count": 2 }
		)
		assert_eq(
			changed.reload(true),
			OK
		)
		ResourceUID.remove_id(id)
		ResourceUID.remove_id(parent_id)
		for file: String in [
			path,
			leaf,
			parent,
		]:
			_remove_path_if_exists(file)
			_remove_path_if_exists(file + ".uid")


func _assert_pending_script_submissions(addresses: PackedStringArray, uid: String) -> void:
	var entries: Dictionary[String, Dictionary] = {}
	for address: String in addresses:
		var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			address,
			"GFNetworkContract",
			address == uid
		)
		assert_eq(
			str(entry.state),
			"unverified_type"
		)
		assert_false(entry.has("source_sha256"))
		entries[address] = entry
	var rows: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
		addresses,
		"GFNetworkContract",
		entries
	)
	assert_eq(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._summarize(rows),
		{ "invalid_count": 0, "unverified_count": 2 }
	)


func test_resource_paths_defer_script_type_checks_until_explicit_verification() -> void:
	var path: String = "res://ai_analysis/path-type-%d.tres" % Time.get_ticks_usec()
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	assert_eq(
		ResourceSaver.save(
			GFInputDeadzoneModifier.new(),
			path
		),
		OK
	)
	var id: int = ResourceUID.create_id()
	assert_eq(
		ResourceSaver.set_uid(path, id),
		OK
	)
	if not ResourceUID.has_id(id):
		ResourceUID.add_id(id, path)
	var uid: String = ResourceUID.id_to_text(id)
	for address: String in [path, uid]:
		var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(address, "GFInputModifier")
		assert_eq(
			GFVariantData.get_option_string(status, "state"),
			"unverified_type"
		)
		assert_false(GFVariantData.get_option_bool(status, "valid"))
	var addresses: PackedStringArray = PackedStringArray(
		[
			path,
			uid,
			path + ".missing.tres",
		]
	)
	assert_eq(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.summarize_resource_paths(addresses, "GFInputModifier"),
		{ "invalid_count": 1, "unverified_count": 2 }
	)
	assert_false(ResourceLoader.has_cached(path))
	assert_null(GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(uid, "GFNetworkContract"))
	for address: String in [path, uid]:
		var submission: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			address,
			"GFNetworkContract",
			true
		)
		assert_eq(
			GFVariantData.get_option_string(submission, "state"),
			"missing_or_type_mismatch"
		)
		var rows: Array[Dictionary] = GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._collect_statuses(
			addresses,
			"GFNetworkContract",
			{ address: submission }
		)
		assert_eq(
			GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY._summarize(rows),
			{ "invalid_count": 2, "unverified_count": 1 }
		)
		assert_false(ResourceLoader.has_cached(path))
	var cached: Resource = GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(path, "GFInputModifier")
	assert_true(cached is GFInputDeadzoneModifier)
	assert_eq(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.summarize_resource_paths(addresses, "GFInputModifier"),
		{ "invalid_count": 1, "unverified_count": 2 }
	)
	assert_eq(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.summarize_resource_paths(addresses, "GFNetworkContract"),
		{ "invalid_count": 1, "unverified_count": 2 }
	)
	for address: String in [path, uid]:
		for kind: String in ["Script", "GFNetworkContract"]:
			var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
				address,
				kind,
				true
			)
			assert_eq(
				GFVariantData.get_option_string(status, "state"),
				"missing_or_type_mismatch"
			)
			assert_false(GFVariantData.get_option_bool(status, "valid"))
			assert_eq(
				GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resolved_resource_path(address, kind),
				""
			)
			assert_null(GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(address, kind))
		assert_same(
			GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(address, "GFInputModifier"),
			cached
		)
	cached = null
	assert_eq(
		GF_RESOURCE_PATH_ARRAY_EDITOR_PROPERTY.summarize_resource_paths(addresses, "GFInputModifier"),
		{ "invalid_count": 1, "unverified_count": 2 }
	)
	cached = GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(path, "GFInputModifier")
	assert_not_null(cached)
	assert_eq(
		DirAccess.remove_absolute(path),
		OK
	)
	for address: String in [path, uid]:
		var missing: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(address, "GFInputModifier")
		assert_false(GFVariantData.get_option_bool(missing, "valid"))
		assert_null(GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(address, "GFInputModifier"))
	ResourceUID.remove_id(id)


func test_resource_path_editor_reports_invalid_resource_paths() -> void:
	var missing_path: String = "res://tests/gf_core/kernel/editor/missing_resource_path_fixture.tres"
	var missing_status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(missing_path, "Resource")
	var unsupported_status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status("user://config.tres", "Resource")
	var unknown_uid_value: int = 123456789012345
	while ResourceUID.has_id(unknown_uid_value):
		unknown_uid_value += 1
	var unknown_uid: String = ResourceUID.id_to_text(unknown_uid_value)
	var uid_status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(unknown_uid, "Resource")

	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(missing_status, "valid"),
		"不存在的 res:// 资源应报告无效。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(missing_status, "state"),
		"missing_or_type_mismatch",
		"缺失资源应使用稳定状态值。"
	)
	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(unsupported_status, "valid"),
		"非资源路径 scheme 不应被接受。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(unsupported_status, "state"),
		"unsupported_scheme",
		"不支持的 scheme 应使用稳定状态值。"
	)
	assert_false(
		GF_VARIANT_ACCESS.get_option_bool(uid_status, "valid"),
		"未注册 UID 应报告无效。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(uid_status, "state"),
		"invalid_uid",
		"未注册 UID 应使用稳定状态值。"
	)
	assert_eq(
		GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resolved_resource_path(unknown_uid, "Resource"),
		"",
		"无效 UID 不应解析出资源路径。"
	)


func test_plugin_actions_discovers_enabled_extension_menu_entries() -> void:
	var restore: Dictionary = _set_enabled_extensions(["gf.save", "gf.network"])
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[[]]
	)
	var entries: Array = _call_array(actions, &"get_menu_entries")
	var setting_records: Array = _call_array(actions, &"get_project_setting_records")
	var section_records: Array = _call_array(actions, &"get_project_setting_section_records")
	_call_void(actions, &"_cleanup_extension_editor_actions")
	_restore_enabled_extensions(restore)

	var labels: Array[String] = []
	for entry: Dictionary in entries:
		labels.append(GF_VARIANT_ACCESS.get_option_string(entry, "label"))

	assert_true(
		labels.has("校验当前场景 SaveGraph"),
		"SaveGraph 诊断应由 Save 扩展 Tool Contribution 注册。"
	)
	assert_true(
		labels.has("生成 Network Contract 访问器"),
		"Network Contract 生成器应由 Network 扩展 Tool Contribution 注册。"
	)
	assert_true(
		_record_array_has_identity(
			setting_records,
			"name",
			"gf/network/contract_paths"
		),
		"Network tool 应通过扩展编辑器动作贡献自己的项目设置。"
	)
	assert_true(
		_record_array_has_identity(
			section_records,
			"path",
			"gf/network"
		),
		"Network tool 应通过扩展编辑器动作贡献自己的项目设置分区。"
	)


func test_plugin_actions_discovers_enabled_extension_templates() -> void:
	var restore: Dictionary = _set_enabled_extensions(["gf.capability"])
	var actions: Object = _new_object(GF_PLUGIN_ACTIONS)
	_call_void(
		actions,
		&"_setup_menu_actions",
		[[]]
	)
	var entries: Array = _call_array(actions, &"get_menu_entries")
	var source: String = _call_text(
		actions,
		&"_get_template",
		["gf.extension.capability:template.node_capability"]
	)
	_call_void(actions, &"_cleanup_extension_editor_actions")
	_restore_enabled_extensions(restore)

	var labels: Array[String] = []
	for entry: Dictionary in entries:
		labels.append(GF_VARIANT_ACCESS.get_option_string(entry, "label"))

	assert_true(
		labels.has("生成 NodeCapability"),
		"Capability 模板应由 Capability 扩展 Tool Contribution 注册。"
	)
	assert_true(
		source.contains("func get_dependency_removal_policy()"),
		"Capability 模板源码应由包动作贡献。"
	)
	assert_false(
		source.contains("@since 3.17.0"),
		"项目能力模板不得冒用 GF Framework 3.17.0 的版本来源。"
	)


func test_plugin_dock_tools_keeps_core_docks_available_without_extensions() -> void:
	var restore: Dictionary = _set_enabled_extensions([])
	var tools: Object = _new_object(GF_PLUGIN_DOCK_TOOLS)
	_call_void(
		tools,
		&"set_standard_dock_records",
		[_get_standard_editor_records(&"get_dock_records")]
	)
	var core_records: Array = _call_array(tools, &"_collect_core_dock_records")
	var extension_records: Array = _call_array(tools, &"_collect_enabled_extension_dock_records")
	_restore_enabled_extensions(restore)

	var core_paths: Array[String] = []
	for record: Dictionary in core_records:
		core_paths.append(GF_VARIANT_ACCESS.get_option_string(record, "path"))

	assert_true(
		core_paths.has("res://addons/gf/standard/utilities/storage/editor/gf_storage_viewer_dock.gd"),
		"Storage Viewer 应作为 standard Dock 保持可用。"
	)
	assert_true(
		core_paths.has("res://addons/gf/standard/input/editor/gf_input_mapping_dock.gd"),
		"输入映射工作区页面应作为 standard Dock 保持可用。"
	)
	assert_true(
		core_paths.has("res://addons/gf/standard/state_machine/node/editor/gf_node_state_machine_dock.gd"),
		"节点状态机工具应作为 standard Dock 保持可用。"
	)
	assert_true(
		core_paths.has("res://addons/gf/standard/utilities/debug/editor/gf_diagnostics_dock.gd"),
		"诊断工作区页面应作为 standard Dock 保持可用。"
	)
	assert_true(
		core_paths.has("res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd"),
		"扩展管理器应作为 kernel Dock 保持可用。"
	)
	assert_true(
		extension_records.is_empty(),
		"全禁用时不应注册任何扩展级 Dock。"
	)


func test_plugin_dock_tools_discovers_enabled_extension_docks() -> void:
	var restore: Dictionary = _set_enabled_extensions(["gf.flow", "gf.save"])
	var tools: Object = _new_object(GF_PLUGIN_DOCK_TOOLS)
	var extension_records: Array = _call_array(tools, &"_collect_enabled_extension_dock_records")
	var contributed_windows: Array[Dictionary] = GF_EXTENSION_SETTINGS_BASE.get_enabled_editor_contribution_records("editor_window_paths")
	_restore_enabled_extensions(restore)

	var flow_path: String = "res://addons/gf/extensions/flow/editor/gf_flow_graph_dock.gd"
	var flow_record: Dictionary = _find_record_by_path(extension_records, flow_path)
	assert_true(
		contributed_windows.any(
			func(record: Dictionary) -> bool:
				return record.get("path") == flow_path,
		),
		"Flow 工具面板路径应由 Flow 扩展 Tool Contribution 提供。"
	)
	assert_false(
		flow_record.is_empty(),
		"Flow Tool Contribution 路径应生成对应 Dock 记录。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(flow_record, "label"),
		"GF 流程",
		"Flow Dock 应显示所属扩展的中文名称。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(flow_record, "short_label"),
		"流程",
		"Flow Dock 应保留所属 manifest 的 editor_dock_short_label。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(flow_record, "order"),
		40,
		"Flow Dock 应保留所属 manifest 的 editor_dock_order。"
	)
	var save_path: String = "res://addons/gf/extensions/save/editor/gf_save_graph_dock.gd"
	var save_record: Dictionary = _find_record_by_path(extension_records, save_path)
	assert_true(
		contributed_windows.any(
			func(record: Dictionary) -> bool:
				return record.get("path") == save_path,
		),
		"Save Dock 路径应与 Flow 一起由 Tool Contribution 提供。"
	)
	assert_false(
		save_record.is_empty(),
		"Save Tool Contribution 路径应生成独立 Dock 记录。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(save_record, "label"),
		"GF 存档",
		"Save Dock 应显示所属扩展的中文名称。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(save_record, "short_label"),
		"保存",
		"Save Dock 应保留自己的短标签。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(save_record, "order"),
		30,
		"Save Dock 应保留自己的排序。"
	)


func test_plugin_dock_tools_discovers_save_extension_window() -> void:
	var restore: Dictionary = _set_enabled_extensions(["gf.save"])
	var tools: Object = _new_object(GF_PLUGIN_DOCK_TOOLS)
	var extension_records: Array = _call_array(tools, &"_collect_enabled_extension_dock_records")
	var contributed_windows: Array[Dictionary] = GF_EXTENSION_SETTINGS_BASE.get_enabled_editor_contribution_records("editor_window_paths")
	_restore_enabled_extensions(restore)

	var save_path: String = "res://addons/gf/extensions/save/editor/gf_save_graph_dock.gd"
	var save_record: Dictionary = _find_record_by_path(extension_records, save_path)
	assert_true(
		contributed_windows.any(
			func(record: Dictionary) -> bool:
				return record.get("path") == save_path,
		),
		"SaveGraph 工作区页面路径应由 Save 扩展 Tool Contribution 提供。"
	)
	assert_false(
		save_record.is_empty(),
		"Save Tool Contribution 路径应生成对应 Dock 记录。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(save_record, "label"),
		"GF 存档",
		"Save Dock 应显示存档扩展的中文名称。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(save_record, "short_label"),
		"保存",
		"Save Dock 应保留所属 manifest 的 editor_dock_short_label。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(save_record, "order"),
		30,
		"Save Dock 应保留所属 manifest 的 editor_dock_order。"
	)


func test_plugin_dock_tools_sorts_workspace_records_by_order() -> void:
	var tools: Object = _new_object(GF_PLUGIN_DOCK_TOOLS)
	var records: Array[Dictionary] = [
		{
			"path": "res://z.gd",
			"label": "Z",
			"order": 30,
		},
		{
			"path": "res://b.gd",
			"label": "B",
			"order": 10,
		},
		{
			"path": "res://a.gd",
			"label": "A",
			"order": 10,
		},
	]

	records.sort_custom(Callable(tools, "_sort_dock_records"))

	var labels: Array[String] = []
	for record: Dictionary in records:
		labels.append(GF_VARIANT_ACCESS.get_option_string(record, "label"))
	assert_eq(
		labels,
		[
			"A",
			"B",
			"Z",
		],
		"工作区页面应先按 order，再按标题稳定排序。"
	)


func test_plugin_dock_tools_deduplicates_workspace_records_by_path() -> void:
	var tools: Object = _new_object(GF_PLUGIN_DOCK_TOOLS)
	var records: Array[Dictionary] = [
		{
			"path": "res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd",
			"label": "Core Extension",
			"order": 70,
		},
		{
			"path": "res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd",
			"label": "Duplicate Extension",
			"order": 1,
		},
		{
			"path": "res://addons/gf/extensions/save/editor/gf_save_graph_dock.gd",
			"label": "Save",
			"order": 30,
		},
	]

	var deduplicated: Array = _call_array(
		tools,
		&"_deduplicate_dock_records",
		[records]
	)

	assert_eq(
		deduplicated.size(),
		2,
		"工作区页面应按 path 全局去重。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(
			_dictionary_at(deduplicated, 0),
			"label"
		),
		"Core Extension",
		"重复 path 应保留先出现的核心/标准记录。"
	)


func test_plugin_dock_tools_creates_workspace_lazily() -> void:
	var tools: Object = _new_object(GF_PLUGIN_DOCK_TOOLS)
	var base_control: Control = Control.new()
	add_child(base_control)
	var records: Array[Dictionary] = []
	tools.set(&"_editor_base_control", base_control)
	tools.set(&"_dock_records", records)

	var initial_window_value: Variant = _call_value(tools, &"get_workspace_window")
	assert_true(
		initial_window_value == null,
		"setup 不应立即实例化独立工作区窗口。"
	)

	_call_void(tools, &"show_workspace")

	var window_value: Variant = _call_value(tools, &"get_workspace_window")
	assert_true(
		window_value is Window,
		"首次打开工作区时才应创建独立窗口。"
	)
	var window_ref: WeakRef = null
	if window_value is Window:
		var window: Window = window_value
		window_ref = weakref(window)
		assert_eq(
			window.title,
			GFEditorText.text("editor.workspace.window_title"),
			"懒加载窗口应保持统一标题。"
		)
		assert_eq(
			window.get_parent(),
			base_control,
			"懒加载窗口应挂到编辑器根控件。"
		)

	_call_void(
		tools,
		&"cleanup",
		[null]
	)

	await get_tree().process_frame
	if window_ref != null:
		var released_window_value: Variant = window_ref.get_ref()
		assert_true(
			released_window_value == null,
			"cleanup 后懒加载窗口应在下一帧释放。"
		)
	base_control.free()


func test_workspace_refresh_retains_dirty_instance_and_revokes_context_before_rebinding() -> void:
	var dock: DraftWorkspaceProbe = DraftWorkspaceProbe.new()
	add_child_autofree(dock)
	var first_context: GFEditorToolContext = GFEditorToolContext.new()
	var second_context: GFEditorToolContext = GFEditorToolContext.new()
	var record: Dictionary = _draft_record("draft")
	dock.setup(
		[record],
		first_context
	)
	var page: DraftPageProbe = _get_draft_probe(dock, "draft")
	if page == null:
		return
	page.dirty = true
	var wrapper: Node = page.get_parent()
	page.contexts.clear()
	page.context_tree_states.clear()
	record["label"] = "Renamed draft"
	dock.setup(
		[record],
		second_context
	)
	assert_same(
		dock.open_page("draft"),
		page,
		"稳定来源和脚本路径相同的未保存页必须保留实例。"
	)
	assert_same(
		page.get_parent(),
		wrapper,
		"保留页不得离树或替换 wrapper。"
	)
	assert_true(page.is_inside_tree())
	assert_eq(page.enter_count, 1)
	assert_eq(page.exit_count, 0)
	assert_eq(
		page.contexts.size(),
		2
	)
	if page.contexts.size() == 2:
		assert_null(page.contexts[0])
		assert_same(
			page.contexts[1],
			second_context
		)
	assert_eq(
		page.context_tree_states,
		[true, true],
		"撤销和重绑定应发生在同一已挂树页面。"
	)
	page.dirty = false
	dock.setup(
		[record],
		first_context
	)
	assert_false(
		page.is_inside_tree(),
		"保存或 Undo 回到基线后的页面应在下次刷新正常回收。"
	)
	assert_eq(page.exit_count, 1)
	assert_not_same(
		dock.open_page("draft"),
		page
	)
	await get_tree().process_frame
	assert_false(is_instance_valid(page))


func test_workspace_dirty_orphan_rejects_routing_and_restores_only_exact_source_and_path() -> void:
	var dock: DraftWorkspaceProbe = DraftWorkspaceProbe.new()
	add_child_autofree(dock)
	var context: GFEditorToolContext = GFEditorToolContext.new()
	var record: Dictionary = _draft_record("draft")
	dock.setup(
		[record],
		context
	)
	var page: DraftPageProbe = _get_draft_probe(dock, "draft")
	if page == null:
		return
	page.dirty = true
	dock.setup([], context)
	assert_true(
		page.is_inside_tree(),
		"撤销贡献仍应保留未保存草稿。"
	)
	assert_null(page.current_context)
	assert_null(
		dock.open_page("draft"),
		"只读草稿不能作为任务或资源动作接收页。"
	)
	assert_true(
		dock.select_page_id("draft"),
		"用户仍可查看只读草稿。"
	)
	dock.set_editor_context(GFEditorToolContext.new())
	assert_null(page.current_context, "通用上下文重新注入不能复活已撤销草稿。")
	var changed_path: Dictionary = _draft_record("draft", true)
	dock.setup(
		[changed_path],
		context
	)
	assert_null(
		dock.open_page("draft"),
		"同来源换脚本不能将旧草稿路由到新贡献。"
	)
	assert_null(page.current_context)
	assert_eq(page.enter_count, 1)
	assert_eq(page.exit_count, 0)
	dock.setup(
		[record],
		context
	)
	assert_same(
		dock.open_page("draft"),
		page
	)
	assert_same(page.current_context, context)
	assert_eq(page.enter_count, 1)
	assert_eq(page.exit_count, 0)
	page.dirty = false
	dock.setup([], context)
	assert_false(page.is_inside_tree())
	assert_null(dock.open_page("draft"))
	await get_tree().process_frame
	assert_false(is_instance_valid(page))


func test_workspace_dirty_reentrant_revocation_cannot_rebind_stale_context() -> void:
	var dock: DraftWorkspaceProbe = DraftWorkspaceProbe.new()
	add_child_autofree(dock)
	var record: Dictionary = _draft_record("draft")
	dock.setup(
		[record],
		GFEditorToolContext.new()
	)
	var page: DraftPageProbe = _get_draft_probe(dock, "draft")
	if page == null:
		return
	page.dirty = true
	page.contexts.clear()
	page.before_context = func(context: GFEditorToolContext) -> void:
		if context == null:
			page.before_context = Callable()
			dock.setup(
				[],
				GFEditorToolContext.new()
			)
	dock.setup(
		[record],
		GFEditorToolContext.new()
	)
	assert_null(
		dock.open_page("draft"),
		"上下文撤销回调中的新贡献快照必须优先。"
	)
	assert_true(page.is_inside_tree())
	assert_null(page.current_context)
	assert_eq(page.enter_count, 1)
	assert_eq(page.exit_count, 0)
	for context: GFEditorToolContext in page.contexts:
		assert_null(context, "重入已撤销来源后，不得再注入外层旧快照上下文。")
	dock.setup(
		[record],
		GFEditorToolContext.new()
	)
	assert_same(
		dock.open_page("draft"),
		page,
		"后续显式恢复仍能路由到同一草稿。"
	)
	await get_tree().process_frame


func test_workspace_dirty_retirement_callbacks_preserve_other_drafts_and_never_rebind_retired_page() -> void:
	for retirement_phase: String in ["dirty_query", "context_revoke"]:
		for retirement_mode: String in [
			"detach",
			"free",
			"queue_free",
			"reparent",
			"reparent_wrapper",
		]:
			var dock: DraftWorkspaceProbe = DraftWorkspaceProbe.new()
			add_child(dock)
			var new_owner: Control = Control.new()
			add_child(new_owner)
			var new_owner_context: GFEditorToolContext = GFEditorToolContext.new()
			var transferring: bool = retirement_mode.begins_with("reparent")
			var records: Array[Dictionary] = [_draft_record("retiring"), _draft_record("surviving")]
			dock.setup(
				records,
				GFEditorToolContext.new()
			)
			var retiring: DraftPageProbe = _get_draft_probe(dock, "retiring")
			var surviving: DraftPageProbe = _get_draft_probe(dock, "surviving")
			if retiring == null or surviving == null:
				dock.free()
				new_owner.free()
				return
			retiring.dirty = true
			surviving.dirty = true
			var old_wrapper: Node = retiring.get_parent()
			var retired_stats: Dictionary = retiring.stats
			var active_calls: int = GF_VARIANT_ACCESS.get_option_int(retired_stats, "active_contexts")
			# Godot 锁定正在 call 的对象；同步 free 必须由另一页回调触发，才是真实可发生路径。
			var callback_page: DraftPageProbe = surviving if retirement_mode == "free" else retiring
			if retirement_phase == "dirty_query":
				callback_page.before_dirty = func() -> void:
					_retire_draft_probe(
						retiring,
						retirement_mode,
						new_owner,
						new_owner_context
					)
			else:
				callback_page.before_context = func(context: GFEditorToolContext) -> void:
					if context == null:
						callback_page.before_context = Callable()
						_retire_draft_probe(
							retiring,
							retirement_mode,
							new_owner,
							new_owner_context
						)
			var replacement: GFEditorToolContext = GFEditorToolContext.new()
			dock.setup(records, replacement)
			assert_same(
				dock.open_page("surviving"),
				surviving,
				retirement_phase + ":" + retirement_mode
			)
			assert_same(surviving.current_context, replacement)
			assert_true(surviving.is_inside_tree())
			assert_eq(surviving.enter_count, 1)
			assert_eq(surviving.exit_count, 0)
			var expected_active_calls: int = active_calls + (1 if transferring else 0)
			assert_eq(
				GF_VARIANT_ACCESS.get_option_int(retired_stats, "active_contexts"),
				expected_active_calls,
				"旧宿主不能再次给退役页授予权限。"
			)
			if transferring:
				assert_eq(
					GF_VARIANT_ACCESS.get_option_int(retired_stats, "contexts"),
					GF_VARIANT_ACCESS.get_option_int(retired_stats, "transferred_context_count"),
					"移交后旧宿主不能再调用 null setter 撤销新所有者权限。"
				)
				assert_same(retiring.current_context, new_owner_context)
			var routed: Control = dock.open_page("retiring")
			if is_instance_valid(retiring):
				assert_not_same(
					routed,
					retiring,
					"不可将仍待释放或已离树的旧页交给任务路由。"
				)
				if transferring:
					if retirement_mode == "reparent_wrapper":
						assert_same(
							old_wrapper.get_parent(),
							new_owner
						)
						assert_same(
							retiring.get_parent(),
							old_wrapper
						)
					else:
						assert_same(
							retiring.get_parent(),
							new_owner
						)
					assert_true(retiring.is_inside_tree())
				else:
					assert_false(retiring.is_inside_tree())
				if retirement_mode == "detach":
					retiring.free()
			await get_tree().process_frame
			dock.set_editor_context(GFEditorToolContext.new())
			assert_true(
				surviving.is_inside_tree(),
				"后续上下文转发不能解引用已释放的旧内容。"
			)
			dock.free()
			if transferring:
				assert_true(
					is_instance_valid(retiring),
					"旧宿主释放不能删除迁往新所有者的内容。"
				)
				assert_eq(
					GF_VARIANT_ACCESS.get_option_int(retired_stats, "active_contexts"),
					expected_active_calls
				)
				assert_eq(
					GF_VARIANT_ACCESS.get_option_int(retired_stats, "contexts"),
					GF_VARIANT_ACCESS.get_option_int(retired_stats, "transferred_context_count")
				)
				assert_same(retiring.current_context, new_owner_context)
			new_owner.free()
			await get_tree().process_frame


func test_workspace_dirty_rebind_wrapper_transfer_keeps_routes_bound_to_their_original_pages() -> void:
	var dock: DraftWorkspaceProbe = DraftWorkspaceProbe.new()
	add_child(dock)
	var new_owner: Control = Control.new()
	add_child(new_owner)
	var new_owner_context: GFEditorToolContext = GFEditorToolContext.new()
	var records: Array[Dictionary] = [_draft_record("transferring"), _draft_record("stable")]
	dock.setup(
		records,
		GFEditorToolContext.new()
	)
	var transferring: DraftPageProbe = _get_draft_probe(dock, "transferring")
	var stable: DraftPageProbe = _get_draft_probe(dock, "stable")
	if transferring == null or stable == null:
		dock.free()
		new_owner.free()
		return
	transferring.dirty = true
	stable.dirty = true
	var wrapper: Node = transferring.get_parent()
	transferring.before_context = func(context: GFEditorToolContext) -> void:
		if context != null:
			transferring.before_context = Callable()
			_retire_draft_probe(
				transferring,
				"reparent_wrapper",
				new_owner,
				new_owner_context
			)
	var replacement: GFEditorToolContext = GFEditorToolContext.new()
	dock.setup(records, replacement)
	var transferred_context_count: int = GF_VARIANT_ACCESS.get_option_int(transferring.stats, "transferred_context_count")
	var routed_transfer: Control = dock.open_page("transferring")
	assert_not_same(
		routed_transfer,
		stable,
		"A 重绑定回调迁走 wrapper 后，A 路由不得按旧索引误返回 B。"
	)
	assert_not_same(
		routed_transfer,
		transferring,
		"已移交新所有者的 A 不能继续由旧宿主路由。"
	)
	assert_same(
		dock.open_page("stable"),
		stable,
		"其余 dirty 页的稳定身份必须与实际 wrapper 同步。"
	)
	assert_eq(
		dock.get_selected_page_id(),
		"stable"
	)
	assert_same(stable.current_context, replacement)
	assert_same(
		wrapper.get_parent(),
		new_owner
	)
	assert_same(transferring.current_context, new_owner_context)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(transferring.stats, "contexts"),
		transferred_context_count,
		"移交后旧宿主不得再撤销新所有者上下文。"
	)
	dock.set_editor_context(GFEditorToolContext.new())
	dock.free()
	assert_true(is_instance_valid(transferring))
	assert_same(transferring.current_context, new_owner_context)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(transferring.stats, "contexts"),
		transferred_context_count
	)
	new_owner.free()
	await get_tree().process_frame


func test_workspace_draft_capacity_counts_active_opt_in_pages_and_readonly_orphans() -> void:
	var dock: DraftWorkspaceProbe = DraftWorkspaceProbe.new()
	add_child_autofree(dock)
	var context: GFEditorToolContext = GFEditorToolContext.new()
	var records: Array[Dictionary] = []
	for index: int in range(17):
		records.append(_draft_record("draft-%d" % index))
	dock.setup(records, context)
	var pages: Array[DraftPageProbe] = []
	for index: int in range(16):
		var page: DraftPageProbe = _get_draft_probe(
			dock,
			"draft-%d" % index
		)
		if page == null:
			return
		pages.append(page)
	assert_null(
		dock.open_page("draft-16"),
		"即使尚未 dirty，声明草稿保留协议的活动页也必须预留容量。"
	)
	var refused: Dictionary = dock.creation_stats.back()
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(refused, "contexts"),
		0,
		"超容量实例不能收到编辑器上下文。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(refused, "enters"),
		0,
		"超容量实例不能进入场景树。"
	)
	for page: DraftPageProbe in pages:
		page.dirty = true
	dock.setup(
		[records[16]],
		context
	)
	assert_null(
		dock.open_page("draft-16"),
		"被撤销但仍 dirty 的草稿必须继续占用容量。"
	)
	for page: DraftPageProbe in pages:
		assert_true(page.is_inside_tree())
		assert_null(page.current_context)
		assert_eq(page.exit_count, 0)
	pages[0].dirty = false
	dock.setup(
		[records[16]],
		context
	)
	assert_false(pages[0].is_inside_tree())
	assert_not_null(
		dock.open_page("draft-16"),
		"已保存的孤立页回收后，应释放一个新页容量。"
	)
	await get_tree().process_frame
	assert_false(is_instance_valid(pages[0]))


func test_editor_workspace_dock_groups_gf_panels() -> void:
	var dock: Control = _new_control(GF_EDITOR_WORKSPACE_DOCK)
	var records: Array[Dictionary] = [
		{
			"path": "res://addons/gf/standard/utilities/storage/editor/gf_storage_viewer_dock.gd",
			"label": "GF Storage Viewer",
			"short_label": "存储",
		},
		{
			"path": "res://addons/gf/standard/input/editor/gf_input_mapping_dock.gd",
			"label": "GF Input Mapping",
			"short_label": "输入",
		},
		{
			"path": "res://addons/gf/standard/utilities/debug/editor/gf_signal_graph_dock.gd",
			"label": "GF Signal Diagnostics",
			"short_label": "信号诊断",
		},
		{
			"path": "res://addons/gf/standard/utilities/debug/editor/gf_diagnostics_dock.gd",
			"label": "GF Diagnostics",
			"short_label": "诊断",
		},
		{
			"path": "res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd",
			"label": "GF Extensions",
			"short_label": "扩展",
		},
	]
	_call_void(
		dock,
		&"setup",
		[records]
	)

	assert_eq(
		dock.name,
		"GF",
		"统一工作区根节点应保留 GF 名称。"
	)
	assert_true(dock.clip_contents, "统一工作区应裁剪超出内容，避免覆盖 Godot 底部栏。")
	assert_eq(
		dock.custom_minimum_size,
		Vector2(0.0, 72.0),
		"统一工作区最小高度只应保留顶部入口区。"
	)
	assert_eq(
		_call_int(dock, &"get_page_count"),
		5,
		"工作区应把多个 GF 面板收束为内部页面。"
	)
	assert_eq(
		_call_packed_string_array(dock, &"get_page_titles"),
		PackedStringArray(
			[
				"GF Storage Viewer",
				"GF Input Mapping",
				"GF Signal Diagnostics",
				"GF Diagnostics",
				"GF Extensions",
			]
		),
		"页面标题应保留原面板语义。"
	)
	assert_eq(
		_call_packed_string_array(dock, &"get_page_button_titles"),
		PackedStringArray(
			[
				"存储",
				"输入",
				"信号诊断",
				"诊断",
				"扩展",
			]
		),
		"响应式页面入口应使用短标签。"
	)
	var about_summary: String = _call_text(dock, &"get_about_text")
	assert_true(
		about_summary.contains("版本：%s" % _call_text(dock, &"_get_framework_version")),
		"关于弹窗应展示当前框架版本。"
	)
	assert_true(
		about_summary.contains("https://github.com/C76GN/gf-framework"),
		"关于弹窗应提供项目地址。"
	)
	assert_true(
		about_summary.contains("https://gf-framework.readthedocs.io/"),
		"关于弹窗应提供正式文档地址。"
	)
	assert_true(
		about_summary.contains("https://github.com/C76GN/gf-framework/issues"),
		"关于弹窗应提供问题反馈地址。"
	)
	assert_true(
		about_summary.contains("https://github.com/C76GN/gf-framework/releases"),
		"关于弹窗应提供发布记录地址。"
	)
	assert_true(
		about_summary.contains("cl7o6dgyn@gmail.com"),
		"关于弹窗应提供联系邮箱。"
	)
	var tabs: TabContainer = _get_tab_container(dock, &"_tabs")
	var page_count: int = _call_int(dock, &"get_page_count")
	for index: int in range(page_count):
		var page: Control = _as_control(tabs.get_child(index))
		assert_true(
			_call_bool(
				dock,
				&"select_page",
				[String(page.name)]
			),
			"访问页面后检查其内容布局。"
		)
		var content: Control = _as_control(page.get_child(0))
		assert_true(page.clip_contents, "每个页面容器都应裁剪内容，避免覆盖底部栏。")
		assert_eq(
			page.custom_minimum_size,
			Vector2.ZERO,
			"页面容器不应继承内部工具最小高度。"
		)
		assert_true(content.clip_contents, "被装入工作区的工具页面应裁剪自身溢出内容。")
		assert_eq(
			content.anchor_right,
			1.0,
			"工具页面应横向铺满页面容器。"
		)
		assert_eq(
			content.anchor_bottom,
			1.0,
			"工具页面应纵向跟随页面容器。"
		)

	_call_void(dock, &"_ensure_about_dialog")
	var about_dialog: AcceptDialog = _get_accept_dialog(dock, &"_about_dialog")
	var about_scroll: ScrollContainer = _as_scroll_container(about_dialog.get_node("AboutContent/AboutLayout/AboutScroll"))
	var about_text: RichTextLabel = _as_rich_text_label(about_dialog.get_node("AboutContent/AboutLayout/AboutScroll/AboutText"))
	var about_actions: HBoxContainer = _as_hbox_container(about_dialog.get_node("AboutContent/AboutLayout/AboutActionRow"))
	var about_issues: Button = _as_button(about_dialog.get_node("AboutContent/AboutLayout/AboutActionRow/AboutIssuesButton"))
	var about_releases: Button = _as_button(about_dialog.get_node("AboutContent/AboutLayout/AboutActionRow/AboutReleasesButton"))
	var about_version_check: Button = _as_button(about_dialog.get_node("AboutContent/AboutLayout/AboutActionRow/AboutVersionCheckButton"))
	var about_update_release: Button = _as_button(about_dialog.get_node("AboutContent/AboutLayout/AboutActionRow/AboutUpdateReleaseButton"))
	var about_version_status: Label = _as_label(about_dialog.get_node("AboutContent/AboutLayout/AboutVersionStatus"))
	var about_confirm: Button = _as_button(about_dialog.get_node("AboutContent/AboutLayout/AboutConfirmCenter/AboutConfirmButton"))
	assert_eq(
		about_dialog.min_size,
		Vector2i(560, 320),
		"关于弹窗应保持固定可控尺寸。"
	)
	assert_eq(
		about_dialog.max_size,
		Vector2i(560, 320),
		"关于弹窗应限制最大尺寸，避免被编辑器窗口撑高。"
	)
	assert_true(about_dialog.unresizable, "关于弹窗应避免被内容撑成过大的可调整窗口。")
	assert_false(about_dialog.wrap_controls, "关于弹窗不应按内容自动包裹成异常尺寸。")
	assert_eq(
		about_scroll.custom_minimum_size.y,
		150.0,
		"关于正文区域应限制高度，避免长链接撑高弹窗。"
	)
	assert_not_null(about_text, "关于弹窗应使用可点击链接文本。")
	assert_false(about_text.fit_content, "关于正文不应使用 fit_content，避免参与过长最小高度计算。")
	assert_true(
		about_text.text.contains("[url=https://github.com/C76GN/gf-framework]%s[/url]" % GFEditorText.text("editor.workspace.github_link")),
		"项目地址应作为短正文链接呈现。"
	)
	assert_true(
		about_text.text.contains("[url=https://gf-framework.readthedocs.io/]%s[/url]" % GFEditorText.text("editor.workspace.documentation_link")),
		"文档地址应作为短正文链接呈现。"
	)
	assert_true(
		about_text.text.contains("[url=https://github.com/C76GN/gf-framework/issues]%s[/url]" % GFEditorText.text("editor.workspace.issues_button")),
		"Issues 地址应作为短正文链接呈现。"
	)
	assert_true(
		about_text.text.contains("[url=https://github.com/C76GN/gf-framework/releases]%s[/url]" % GFEditorText.text("editor.workspace.releases.releases")),
		"Releases 地址应作为短正文链接呈现。"
	)
	assert_true(
		about_text.get_parsed_text().contains(GFEditorText.text("editor.workspace.wechat") % "C76_GN"),
		"关于弹窗应展示微信联系方式。"
	)
	assert_true(
		about_text.get_parsed_text().contains(GFEditorText.text("editor.workspace.qq") % "403150493"),
		"关于弹窗应展示 QQ 联系方式。"
	)
	assert_not_null(about_actions, "关于弹窗应提供项目链接快捷按钮行。")
	assert_eq(
		about_issues.text,
		GFEditorText.text("editor.workspace.issues_button"),
		"关于弹窗应提供 Issues 快捷按钮。"
	)
	assert_eq(
		about_releases.text,
		GFEditorText.text("editor.workspace.releases.releases"),
		"关于弹窗应提供 Releases 快捷按钮。"
	)
	assert_eq(
		about_version_check.text,
		"检测最新版本",
		"关于弹窗应提供手动版本检测按钮。"
	)
	assert_eq(
		about_update_release.text,
		"打开更新页面",
		"关于弹窗应提供检测后的更新入口。"
	)
	assert_false(about_update_release.visible, "更新入口应只在检测到新版本后显示。")
	assert_true(
		about_version_status.text.contains("当前版本："),
		"版本检测状态应先展示当前版本。"
	)
	assert_true(
		about_version_status.text.contains("手动检测"),
		"版本检测状态应提示可手动检查最新发布版本。"
	)
	assert_eq(
		_call_text(
			dock,
			&"_normalize_version_tag",
			["refs/tags/v3.5.0-beta+1"]
		),
		"3.5.0",
		"版本号归一化应忽略 tag 前缀、预发布和构建元数据。"
	)
	assert_eq(
		_call_int(
			dock,
			&"_compare_version_strings",
			["v3.5.1", "3.5.0"]
		),
		1,
		"更新版本应被识别为更高版本。"
	)
	assert_eq(
		_call_int(
			dock,
			&"_compare_version_strings",
			["3.5.0", "v3.5.0"]
		),
		0,
		"相同版本应被识别为一致。"
	)
	assert_eq(
		_call_int(
			dock,
			&"_compare_version_strings",
			["3.4.9", "3.5.0"]
		),
		-1,
		"旧版本应被识别为更低版本。"
	)
	assert_true(
		GF_VARIANT_ACCESS.get_option_string(
			_call_dictionary(
				dock,
				&"_make_latest_version_status",
				["v3.5.1", "3.5.0"]
			),
			"message"
		).contains("发现新版本"),
		"最新版本高于当前版本时应提示更新。"
	)
	var latest_release_url: String = "https://github.com/C76GN/gf-framework/releases/tag/3.5.1"
	var latest_status: Dictionary = _call_dictionary(
		dock,
		&"_make_latest_version_status",
		[
			"v3.5.1",
			"3.5.0",
			latest_release_url,
		]
	)
	assert_true(
		GF_VARIANT_ACCESS.get_option_bool(latest_status, "update_available"),
		"检测到新版本时应标记可更新。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_string(latest_status, "release_url"),
		latest_release_url,
		"更新入口应保留具体 Release URL。"
	)
	assert_eq(
		_call_text(
			dock,
			&"_normalize_release_url",
			["https://example.com/gf-framework/releases/tag/3.5.1"]
		),
		"https://github.com/C76GN/gf-framework/releases",
		"更新入口不应接受非官方 Release URL。"
	)
	assert_eq(
		_call_text(
			dock,
			&"_normalize_release_url",
			["https://github.com/C76GN/gf-framework/releases.evil/tag/3.5.1"]
		),
		"https://github.com/C76GN/gf-framework/releases",
		"更新入口不应接受伪装成 releases 前缀的 URL。"
	)
	_call_void(
		dock,
		&"_apply_latest_version_status",
		[latest_status]
	)
	assert_true(about_update_release.visible, "检测到新版本后应显示更新入口。")
	assert_false(about_update_release.disabled, "检测到新版本后更新入口应可点击。")
	assert_eq(
		GF_VARIANT_ACCESS.to_text(dock.get("_latest_release_url")),
		latest_release_url,
		"工作区应记录待打开的新版本 Release URL。"
	)
	assert_true(
		GF_VARIANT_ACCESS.get_option_string(
			_call_dictionary(
				dock,
				&"_make_latest_version_status",
				["v3.5.0", "3.5.0"]
			),
			"message"
		).contains("当前已是最新版本"),
		"最新版本等于当前版本时应提示已是最新。"
	)
	add_child(dock)
	_call_void(dock, &"show_about_dialog")
	assert_eq(
		about_dialog.size,
		Vector2i(560, 320),
		"关于弹窗弹出后仍应保持紧凑尺寸。"
	)
	assert_eq(
		about_dialog.mode,
		Window.MODE_WINDOWED,
		"关于弹窗弹出时应重置为普通窗口，避免沿用最大化状态。"
	)
	about_dialog.hide()
	assert_false(
		about_dialog.get_ok_button().visible,
		"默认底部确认按钮应隐藏，避免按钮停在右下角。"
	)
	assert_eq(
		about_confirm.text,
		"确定",
		"自定义确认按钮应使用中文确定。"
	)
	assert_true(
		about_confirm.get_parent() is CenterContainer,
		"自定义确认按钮应放在居中容器中。"
	)

	dock.free()


func test_editor_workspace_prefers_record_label_over_page_script_name() -> void:
	var dock: Control = _new_control(GF_EDITOR_WORKSPACE_DOCK)
	var records: Array[Dictionary] = [
		{ "path": "res://addons/gf/standard/utilities/storage/editor/gf_storage_viewer_dock.gd", "label": "GF Save", },
	]
	_call_void(
		dock,
		&"setup",
		[records]
	)

	assert_eq(
		_call_packed_string_array(dock, &"get_page_titles"),
		PackedStringArray(["GF Save"]),
		"工作区页面标题应优先使用产品化记录标题。"
	)
	assert_eq(
		_call_packed_string_array(dock, &"get_page_button_titles"),
		PackedStringArray(["GF Save"]),
		"省略简称时按钮应完整保留贡献标题。"
	)

	dock.free()


func test_editor_workspace_window_hosts_workspace_pages() -> void:
	var window: Window = _new_window(GF_EDITOR_WORKSPACE_WINDOW)
	var records: Array[Dictionary] = [
		{ "path": "res://addons/gf/standard/utilities/storage/editor/gf_storage_viewer_dock.gd", "label": "GF Storage Viewer", },
		{ "path": "res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd", "label": "GF Extensions", },
	]

	_call_void(
		window,
		&"setup",
		[records]
	)

	assert_eq(
		window.title,
		GFEditorText.text("editor.workspace.window_title"),
		"独立窗口应使用统一 GF 工作区标题。"
	)
	assert_eq(
		window.min_size,
		Vector2i(640, 420),
		"工具地图应允许紧凑窗口尺寸。"
	)
	assert_eq(
		_call_int(window, &"get_page_count"),
		2,
		"独立窗口应承载注入的工作区页面。"
	)
	assert_eq(
		_call_packed_string_array(window, &"get_page_titles"),
		PackedStringArray(["GF Storage Viewer", "GF Extensions"]),
		"独立窗口应保留页面标题。"
	)
	var workspace: Control = _call_control(window, &"get_workspace")
	assert_not_null(workspace, "独立窗口应持有内部工作区控件。")
	window.transient = true
	window.exclusive = true
	_call_void(
		window,
		&"set_always_on_top_enabled",
		[true]
	)
	assert_true(
		_call_bool(window, &"is_always_on_top_enabled"),
		"独立工作区窗口应支持置顶。"
	)
	assert_false(window.transient, "启用置顶前应解除 transient，避免 Godot 报错。")
	assert_false(window.exclusive, "启用置顶前应解除 exclusive，避免沿用临时弹窗语义。")
	var always_on_top_button: Button = _get_button(workspace, &"_always_on_top_button")
	assert_true(always_on_top_button.button_pressed, "工作区置顶按钮应同步窗口状态。")
	_call_void(
		workspace,
		&"_on_always_on_top_toggled",
		[false]
	)
	assert_false(
		_call_bool(window, &"is_always_on_top_enabled"),
		"置顶按钮应能关闭独立窗口置顶。"
	)

	window.free()


func test_extension_manager_dock_exposes_strict_reference_export_policy() -> void:
	var restore: Dictionary = _set_project_setting(GF_EXTENSION_SETTINGS_BASE.EXPORT_FAIL_ON_DISABLED_REFERENCES_SETTING, true)
	var dock: VBoxContainer = _new_vbox_container(GF_EXTENSION_MANAGER_DOCK)
	_call_void(dock, &"_refresh_extensions")

	var export_fail_check: CheckBox = _get_check_box(dock, &"_export_fail_check")
	assert_not_null(export_fail_check, "扩展管理面板应暴露禁用扩展引用的严格导出策略。")
	assert_eq(
		export_fail_check.text,
		"严格检查禁用扩展引用",
		"严格导出策略应有清晰的 UI 文案。"
	)
	assert_true(export_fail_check.button_pressed, "扩展管理面板应读取当前严格导出策略。")

	dock.free()
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.EXPORT_FAIL_ON_DISABLED_REFERENCES_SETTING, restore)


func test_extension_manager_dock_usage_audit_ignores_framework_outputs() -> void:
	var dock: VBoxContainer = _new_vbox_container(GF_EXTENSION_MANAGER_DOCK)
	var options: Dictionary = _call_dictionary(dock, &"_make_usage_audit_options")
	var ignored_roots: Array[String] = GF_VARIANT_ACCESS.get_option_string_array(options, "ignored_roots")

	assert_true(
		ignored_roots.has("res://ai_analysis"),
		"扩展管理面板不应把 AI 工作区算作项目引用风险。"
	)
	assert_true(
		ignored_roots.has("res://site"),
		"扩展管理面板不应把生成站点算作项目引用风险。"
	)
	assert_true(
		ignored_roots.has("res://tests/gf_core"),
		"扩展管理面板不应把 GF 框架测试算作用户项目引用风险。"
	)
	assert_false(
		ignored_roots.has("res://tests"),
		"扩展管理面板不应泛化屏蔽用户项目测试目录。"
	)
	assert_eq(
		GF_VARIANT_ACCESS.get_option_int(options, "max_references_per_extension"),
		20,
		"面板引用风险预览应保持有限输出。"
	)

	dock.free()


func test_extension_manager_dock_writes_setup_policy_to_project_settings() -> void:
	var enabled_restore: Dictionary = _set_project_setting(
		GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING,
		["gf.save"]
	)
	var auto_install_restore: Dictionary = _set_project_setting(GF_EXTENSION_SETTINGS_BASE.AUTO_INSTALL_ENABLED_INSTALLERS_SETTING, true)
	var export_exclude_restore: Dictionary = _set_project_setting(GF_EXTENSION_SETTINGS_BASE.EXPORT_EXCLUDE_DISABLED_SETTING, true)
	var export_fail_restore: Dictionary = _set_project_setting(GF_EXTENSION_SETTINGS_BASE.EXPORT_FAIL_ON_DISABLED_REFERENCES_SETTING, true)
	var dock: VBoxContainer = _new_vbox_container(GF_EXTENSION_MANAGER_DOCK)
	_call_void(dock, &"_refresh_extensions")

	var auto_install_check: CheckBox = _get_check_box(dock, &"_auto_install_check")
	var export_exclude_check: CheckBox = _get_check_box(dock, &"_export_exclude_check")
	var export_fail_check: CheckBox = _get_check_box(dock, &"_export_fail_check")
	assert_true(auto_install_check.button_pressed, "扩展 setup 面板应读取 Installer 自动装配设置。")
	assert_true(export_exclude_check.button_pressed, "扩展 setup 面板应读取导出排除设置。")
	assert_true(export_fail_check.button_pressed, "扩展 setup 面板应读取禁用引用失败设置。")

	_call_void(
		dock,
		&"_set_all_enabled",
		[false]
	)
	auto_install_check.button_pressed = false
	export_exclude_check.button_pressed = false
	export_fail_check.button_pressed = false
	_call_void(dock, &"_write_selection_to_project_settings")

	var stored_enabled_ids: Array[String] = GF_EXTENSION_SETTINGS_BASE.get_enabled_extension_ids()
	var stored_selection_mode: String = GF_EXTENSION_SETTINGS_BASE.get_extension_selection_mode()
	var stored_auto_install: bool = GF_EXTENSION_SETTINGS_BASE.should_auto_install_enabled_installers()
	var stored_export_exclude: bool = GF_EXTENSION_SETTINGS_BASE.should_export_exclude_disabled_extensions()
	var stored_export_fail: bool = GF_EXTENSION_SETTINGS_BASE.should_fail_export_on_disabled_extension_references()

	dock.free()
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.EXPORT_FAIL_ON_DISABLED_REFERENCES_SETTING, export_fail_restore)
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.EXPORT_EXCLUDE_DISABLED_SETTING, export_exclude_restore)
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.AUTO_INSTALL_ENABLED_INSTALLERS_SETTING, auto_install_restore)
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING, enabled_restore)
	await get_tree().process_frame

	assert_eq(
		stored_enabled_ids,
		[],
		"扩展 setup 面板应把当前勾选状态写入启用扩展设置。"
	)
	assert_eq(
		stored_selection_mode,
		GF_EXTENSION_SETTINGS_BASE.SELECTION_MODE_EXPLICIT,
		"手动勾选保存应进入显式扩展选择模式。"
	)
	assert_false(stored_auto_install, "扩展 setup 面板应保存 Installer 自动装配策略。")
	assert_false(stored_export_exclude, "扩展 setup 面板应保存导出排除策略。")
	assert_false(stored_export_fail, "扩展 setup 面板应保存禁用引用失败策略。")


func test_extension_manager_dock_restore_default_writes_default_selection_mode() -> void:
	var enabled_restore: Dictionary = _set_project_setting(
		GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING,
		["gf.save"]
	)
	var mode_restore: Dictionary = _set_project_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING, GF_EXTENSION_SETTINGS_BASE.SELECTION_MODE_EXPLICIT)
	var dock: VBoxContainer = _new_vbox_container(GF_EXTENSION_MANAGER_DOCK)
	_call_void(dock, &"_refresh_extensions")

	_call_void(dock, &"_restore_default_selection")
	_call_void(dock, &"_write_selection_to_project_settings")
	var stored_selection_mode: String = GF_EXTENSION_SETTINGS_BASE.get_extension_selection_mode()

	dock.free()
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING, mode_restore)
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING, enabled_restore)
	await get_tree().process_frame

	assert_eq(
		stored_selection_mode,
		GF_EXTENSION_SETTINGS_BASE.SELECTION_MODE_DEFAULT,
		"恢复默认保存时应保留 default 模式，而不是固化当前默认列表。"
	)


func test_extension_manager_dock_exposes_extension_presets() -> void:
	var dock: VBoxContainer = _new_vbox_container(GF_EXTENSION_MANAGER_DOCK)
	_call_void(dock, &"_refresh_extensions")
	var preset_option: OptionButton = _get_option_button(dock, &"_preset_option")
	assert_not_null(preset_option, "扩展管理面板应暴露 preset 选择器。")

	var preset_labels: PackedStringArray = PackedStringArray()
	for index: int in range(preset_option.item_count):
		var _append_result: bool = preset_labels.append(preset_option.get_item_text(index))

	var applied: bool = _call_bool(
		dock,
		&"_apply_extension_preset_by_id",
		[&"gf.none"]
	)
	var selected_ids: Array = _call_array(dock, &"_get_selected_enabled_ids")

	assert_true(
		preset_labels.has("默认选择"),
		"扩展管理面板应提供动态默认选择 preset。"
	)
	assert_true(
		preset_labels.has("全部关闭"),
		"扩展管理面板应提供全部关闭 preset。"
	)
	assert_true(
		preset_labels.has("全部扩展"),
		"扩展管理面板应提供全部扩展 preset。"
	)
	assert_true(applied, "扩展管理面板应能应用 preset 到当前勾选状态。")
	assert_true(
		selected_ids.is_empty(),
		"全部关闭 preset 应清空当前扩展选择。"
	)

	dock.free()
	await get_tree().process_frame


func test_extension_manager_dock_manages_project_preset_file_paths() -> void:
	var preset_path: String = "res://tests/gf_core/kernel/editor/tmp_project_tools_preset.json"
	_remove_path_if_exists(preset_path)
	_write_text_file(
		preset_path,
		JSON.stringify(
			{
				"id": "project.tools",
				"display_name": "Project Tools",
				"description": "Project preset from editor dock.",
				"extension_ids": ["gf.save"],
			}
		)
	)
	var restore: Dictionary = _set_project_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_PRESET_PATHS_SETTING, [])
	var dock: VBoxContainer = _new_vbox_container(GF_EXTENSION_MANAGER_DOCK)
	_call_void(dock, &"_refresh_extensions")
	_call_void(dock, &"_ensure_preset_file_dialog")

	var added: bool = _call_bool(
		dock,
		&"_add_extension_preset_path",
		[preset_path.replace("/", "\\")]
	)
	var paths_after_add: Array[String] = GF_EXTENSION_SETTINGS_BASE.get_extension_preset_paths()
	var preset_option: OptionButton = _get_option_button(dock, &"_preset_option")
	var selected: bool = _select_option_by_text(preset_option, "Project Tools")
	var removed: bool = _call_bool(dock, &"_remove_selected_preset_path")
	var paths_after_remove: Array[String] = GF_EXTENSION_SETTINGS_BASE.get_extension_preset_paths()
	var preset_file_dialog: FileDialog = _get_file_dialog(dock, &"_preset_file_dialog")
	var preset_file_dialog_mode: int = preset_file_dialog.file_mode
	var preset_file_dialog_access: int = preset_file_dialog.access
	var has_json_filter: bool = preset_file_dialog.filters.has("*.json ; JSON 文件")

	dock.free()
	_restore_project_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_PRESET_PATHS_SETTING, restore)
	_remove_path_if_exists(preset_path)

	assert_true(added, "扩展管理面板应能把项目 preset JSON 路径加入页面草稿。")
	assert_eq(
		paths_after_add,
		[],
		"保存前不应修改全局 ProjectSettings。"
	)
	assert_true(selected, "新增项目 preset 应出现在扩展组合下拉框中。")
	assert_true(removed, "扩展管理面板应能移除当前项目 preset JSON 路径。")
	assert_eq(
		paths_after_remove,
		[],
		"移除项目 preset 后 ProjectSettings 路径列表应为空。"
	)
	assert_eq(
		preset_file_dialog_mode,
		FileDialog.FILE_MODE_OPEN_FILE,
		"preset 文件选择器应只打开已有 JSON。"
	)
	assert_eq(
		preset_file_dialog_access,
		FileDialog.ACCESS_RESOURCES,
		"preset 文件选择器应限制在 res:// 资源路径。"
	)
	assert_true(has_json_filter, "preset 文件选择器应只提示 JSON 文件。")


func test_extension_manager_dock_clears_rows_immediately() -> void:
	var dock: VBoxContainer = _new_vbox_container(GF_EXTENSION_MANAGER_DOCK)
	var first: Label = Label.new()
	var second: Label = Label.new()
	var extension_rows: VBoxContainer = _get_vbox_container(dock, &"_extension_rows")
	extension_rows.add_child(first)
	extension_rows.add_child(second)

	_call_void(dock, &"_clear_extension_rows")

	assert_eq(
		extension_rows.get_child_count(),
		0,
		"刷新扩展列表时旧行应立即从容器移除。"
	)
	assert_null(
		first.get_parent(),
		"第一行应立即脱离扩展列表容器。"
	)
	assert_null(
		second.get_parent(),
		"第二行应立即脱离扩展列表容器。"
	)

	await get_tree().process_frame
	assert_false(
		is_instance_valid(first),
		"下一帧第一行应完成释放。"
	)
	assert_false(
		is_instance_valid(second),
		"下一帧第二行应完成释放。"
	)
	dock.free()


# --- 私有/辅助方法 ---

func _make_preview_test_texture(color: Color) -> Texture2D:
	var image: Image = Image.create(
		2,
		2,
		false,
		Image.FORMAT_RGBA8
	)
	image.fill(color)
	return ImageTexture.create_from_image(image)


func _get_preview_result_texture(result: Dictionary) -> Texture2D:
	var value: Variant = GF_VARIANT_ACCESS.get_option_value(result, "texture")
	if value is Texture2D:
		var texture: Texture2D = value
		return texture
	return null


func _set_enabled_extensions(extension_ids: Array[String]) -> Dictionary:
	var setting_name: String = GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING
	var restore: Dictionary = {
		"had_setting": ProjectSettings.has_setting(setting_name),
		"value": ProjectSettings.get_setting(setting_name, []),
		"selection_mode_had_setting": ProjectSettings.has_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING),
		"selection_mode_value": ProjectSettings.get_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING, null),
	}
	ProjectSettings.set_setting(setting_name, extension_ids)
	ProjectSettings.set_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING, GF_EXTENSION_SETTINGS_BASE.SELECTION_MODE_EXPLICIT)
	return restore


func _restore_enabled_extensions(restore: Dictionary) -> void:
	var setting_name: String = GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING
	if GF_VARIANT_ACCESS.get_option_bool(restore, "had_setting"):
		ProjectSettings.set_setting(
			setting_name,
			GF_VARIANT_ACCESS.get_option_value(
				restore,
				"value",
				[]
			)
		)
	else:
		ProjectSettings.clear(setting_name)
	if GF_VARIANT_ACCESS.get_option_bool(restore, "selection_mode_had_setting"):
		ProjectSettings.set_setting(
			GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING,
			GF_VARIANT_ACCESS.get_option_value(
				restore,
				"selection_mode_value",
				null
			)
		)
	else:
		ProjectSettings.clear(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING)


func _mark_workspace_ui_button_pressed(state: WorkspaceButtonState) -> void:
	state.count += 1


func _set_project_setting(setting_name: String, value: Variant) -> Dictionary:
	var restore: Dictionary = { "had_setting": ProjectSettings.has_setting(setting_name), "value": ProjectSettings.get_setting(setting_name, null), }
	if setting_name == GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING:
		restore["selection_mode_had_setting"] = ProjectSettings.has_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING)
		restore["selection_mode_value"] = ProjectSettings.get_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING, null)
	ProjectSettings.set_setting(setting_name, value)
	if setting_name == GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING:
		ProjectSettings.set_setting(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING, GF_EXTENSION_SETTINGS_BASE.SELECTION_MODE_EXPLICIT)
	return restore


func _restore_project_setting(setting_name: String, restore: Dictionary) -> void:
	if GF_VARIANT_ACCESS.get_option_bool(restore, "had_setting"):
		ProjectSettings.set_setting(
			setting_name,
			GF_VARIANT_ACCESS.get_option_value(
				restore,
				"value",
				null
			)
		)
	else:
		_clear_project_setting_if_exists(setting_name)
	if setting_name != GF_EXTENSION_SETTINGS_BASE.ENABLED_EXTENSIONS_SETTING:
		return

	if GF_VARIANT_ACCESS.get_option_bool(restore, "selection_mode_had_setting"):
		ProjectSettings.set_setting(
			GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING,
			GF_VARIANT_ACCESS.get_option_value(
				restore,
				"selection_mode_value",
				null
			)
		)
	else:
		_clear_project_setting_if_exists(GF_EXTENSION_SETTINGS_BASE.EXTENSION_SELECTION_MODE_SETTING)


func _clear_project_setting_if_exists(setting_name: String) -> void:
	if ProjectSettings.has_setting(setting_name):
		ProjectSettings.clear(setting_name)


func _find_project_setting_property_info(setting_name: String) -> Dictionary:
	for property_info: Dictionary in ProjectSettings.get_property_list():
		if GF_VARIANT_ACCESS.get_option_string(property_info, "name") == setting_name:
			return property_info
	return {}


func _clear_test_project_settings() -> void:
	for property_info: Dictionary in ProjectSettings.get_property_list():
		var setting_name: String = GF_VARIANT_ACCESS.get_option_string(property_info, "name")
		if setting_name.begins_with(_TEST_PROJECT_SETTING_PREFIX):
			ProjectSettings.clear(setting_name)


func _check_generic_resource_path(
	kind: String,
	extension: String,
	use_uid: bool
) -> void:
	# 首次加载脚本后引擎可能自行保留缓存，路径和 UID 各用一份独立的冷启动文件。
	var path: String = (
		"res://ai_analysis/path-generic-%d.%s"
		% [Time.get_ticks_usec(), extension]
	)
	var _created: Error = DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var id: int = ResourceUID.create_id()
	var uid: String = ResourceUID.id_to_text(id)
	_write_text_file(
		path,
		"extends Resource\n" if extension == "gd" else "shader_type canvas_item;\n"
	)
	_write_text_file(
		path + ".uid",
		uid + "\n"
	)
	ResourceUID.add_id(id, path)
	var address: String = uid if use_uid else path
	var held: Resource
	for warm: bool in [false, true]:
		if warm:
			held = GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(path, kind)
			assert_true(held is Script if extension == "gd" else held is Shader)
		assert_eq(
			ResourceLoader.has_cached(path),
			warm
		)
		var entry: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.validate_submission(
			address,
			kind,
			true
		)
		assert_eq(
			str(entry.state),
			"ok"
		)
		assert_eq(
			str(entry.path),
			uid
		)
		var status: Dictionary = GF_RESOURCE_PATH_EDITOR_PROPERTY.get_resource_path_status(
			uid,
			kind,
			entry
		)
		assert_eq(
			str(status.state),
			"ok"
		)
		if warm:
			assert_same(
				GF_RESOURCE_PATH_EDITOR_PROPERTY.load_resource_from_path(address, kind),
				held
			)
	ResourceUID.remove_id(id)
	_remove_path_if_exists(path)
	_remove_path_if_exists(path + ".uid")


func _write_text_file(path: String, text: String) -> void:
	var write_path: String = ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
	var file: FileAccess = FileAccess.open(write_path, FileAccess.WRITE)
	assert_not_null(file, "测试应能创建临时文本文件。")
	if file == null:
		return
	var _store_string_result: Variant = file.store_string(text)
	file.close()


func _remove_path_if_exists(path: String) -> void:
	var absolute_path: String = ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(absolute_path) or DirAccess.dir_exists_absolute(absolute_path):
		var _remove_absolute_result: Variant = DirAccess.remove_absolute(absolute_path)


func _count_report_issue_kind(report: Dictionary, issue_kind: String) -> int:
	var count: int = 0
	for issue_value: Variant in GF_VARIANT_ACCESS.get_option_array(report, "issues"):
		var issue: Dictionary = GF_VARIANT_ACCESS.as_dictionary(issue_value)
		if GF_VARIANT_ACCESS.get_option_string(issue, "kind") == issue_kind:
			count += 1
	return count


func _load_script_resource(path: String) -> Script:
	var resource: Resource = load(path)
	assert_true(
		resource is Script,
		"测试资源路径应指向 Script：%s" % path
	)
	if resource is Script:
		var script: Script = resource
		return script
	return null


func _get_standard_editor_records(method_name: StringName) -> Array[Dictionary]:
	var record_key: String = _standard_method_to_record_key(method_name)
	if record_key.is_empty():
		return []
	var records: Array[Dictionary] = []
	var manifest_records: Dictionary = GF_EDITOR_CONTRIBUTION_REGISTRY.load_manifest_records(GF_STANDARD_EDITOR_CONTRIBUTIONS_PATH)
	var value: Variant = manifest_records.get(record_key, [])
	if not (value is Array):
		return records
	var raw_records: Array = value
	for raw_record: Variant in raw_records:
		if raw_record is Dictionary:
			var record: Dictionary = raw_record
			records.append(record.duplicate(true))
	return records


func _standard_method_to_record_key(method_name: StringName) -> String:
	match method_name:
		&"get_inspector_plugin_records":
			return "inspector_plugin_records"
		&"get_export_plugin_records":
			return "export_plugin_records"
		&"get_debugger_plugin_records":
			return "debugger_plugin_records"
		&"get_dock_records":
			return "dock_records"
		&"get_template_records":
			return "template_records"
		&"get_project_setting_records":
			return "project_setting_records"
		_:
			return ""


func _read_text_file(path: String) -> String:
	var read_path: String = ProjectSettings.globalize_path(path) if path.begins_with("res://") else path
	var file: FileAccess = FileAccess.open(read_path, FileAccess.READ)
	assert_not_null(
		file,
		"测试应能读取文本文件：%s" % path
	)
	if file == null:
		return ""
	var text: String = file.get_as_text()
	file.close()
	return text


func _extract_function_source(
	source: String,
	start_marker: String,
	end_marker: String
) -> String:
	var start_index: int = source.find(start_marker)
	assert_gte(
		start_index,
		0,
		"测试 helper 应能找到函数起点。"
	)
	if start_index < 0:
		return ""
	var end_index: int = source.find(end_marker, start_index)
	assert_gt(
		end_index,
		start_index,
		"测试 helper 应能找到函数终点。"
	)
	if end_index <= start_index:
		return source.substr(start_index)
	return source.substr(
		start_index,
		end_index - start_index
	)


func _new_object(script: Variant) -> Object:
	assert_true(
		script is Script,
		"测试 helper 脚本应是可实例化 Script。"
	)
	if script is Script:
		var helper_script: Script = script
		var instance: Variant = helper_script.call(&"new")
		assert_true(
			instance is Object,
			"测试 helper 脚本应实例化为 Object。"
		)
		if instance is Object:
			var object_instance: Object = instance
			return object_instance
	return null


func _retire_draft_probe(
	page: DraftPageProbe,
	mode: String,
	new_owner: Control,
	new_context: GFEditorToolContext
) -> void:
	match mode:
		"detach":
			page.get_parent().remove_child(page)
		"free":
			page.free()
		"queue_free":
			page.queue_free()
		"reparent":
			page.reparent(new_owner)
		"reparent_wrapper":
			page.get_parent().reparent(new_owner)
	if mode.begins_with("reparent"):
		page.set_editor_context(new_context)
		page.stats["transferred_context_count"] = GF_VARIANT_ACCESS.get_option_int(page.stats, "contexts")


func _draft_record(source_id: String, alternate_path: bool = false) -> Dictionary:
	return {
		"source_id": source_id,
		"label": source_id,
		"path": ("res://tests/gf_core/kernel/editor/fixtures/gf_workspace_context_page.gd" if alternate_path else "res://tests/gf_core/kernel/editor/fixtures/gf_workspace_passive_page.gd"),
	}


func _get_draft_probe(dock: DraftWorkspaceProbe, source_id: String) -> DraftPageProbe:
	var page: Control = dock.open_page(source_id)
	assert_true(
		page is DraftPageProbe,
		"已准入页面应返回对应的真实探针实例。"
	)
	if page is DraftPageProbe:
		var probe: DraftPageProbe = page
		return probe
	return null


func _new_control(script: Variant) -> Control:
	var object_instance: Object = _new_object(script)
	assert_true(
		object_instance is Control,
		"测试 helper 脚本应实例化为 Control。"
	)
	if object_instance is Control:
		var control: Control = object_instance
		return control
	return null


func _new_vbox_container(script: Variant) -> VBoxContainer:
	var object_instance: Object = _new_object(script)
	assert_true(
		object_instance is VBoxContainer,
		"测试 helper 脚本应实例化为 VBoxContainer。"
	)
	if object_instance is VBoxContainer:
		var container: VBoxContainer = object_instance
		return container
	return null


func _new_window(script: Variant) -> Window:
	var object_instance: Object = _new_object(script)
	assert_true(
		object_instance is Window,
		"测试 helper 脚本应实例化为 Window。"
	)
	if object_instance is Window:
		var window: Window = object_instance
		return window
	return null


func _call_value(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> Variant:
	assert_not_null(
		target,
		"测试 helper 反射调用目标不能为空：%s" % method_name
	)
	if target == null:
		return null
	assert_true(
		target.has_method(method_name),
		"测试 helper 反射调用目标应包含方法：%s" % method_name
	)
	if not target.has_method(method_name):
		return null
	return target.callv(method_name, args)


func _call_void(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> void:
	var _call_result: Variant = _call_value(
		target,
		method_name,
		args
	)


func _call_array(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> Array:
	return GF_VARIANT_ACCESS.as_array(
		_call_value(
			target,
			method_name,
			args
		)
	)


func _call_dictionary(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> Dictionary:
	return GF_VARIANT_ACCESS.as_dictionary(
		_call_value(
			target,
			method_name,
			args
		)
	)


func _call_int(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> int:
	return GF_VARIANT_ACCESS.to_int(
		_call_value(
			target,
			method_name,
			args
		)
	)


func _call_bool(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> bool:
	return GF_VARIANT_ACCESS.to_bool(
		_call_value(
			target,
			method_name,
			args
		)
	)


func _call_text(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> String:
	return GF_VARIANT_ACCESS.to_text(
		_call_value(
			target,
			method_name,
			args
		)
	)


func _call_packed_string_array(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> PackedStringArray:
	var value: Variant = _call_value(
		target,
		method_name,
		args
	)
	if value is PackedStringArray:
		var strings: PackedStringArray = value
		return strings
	if value is Array:
		var values: Array = value
		var result: PackedStringArray = PackedStringArray()
		for item: Variant in values:
			var _append_result: bool = result.append(GF_VARIANT_ACCESS.to_text(item))
		return result
	return PackedStringArray()


func _call_control(
	target: Object,
	method_name: StringName,
	args: Array = []
) -> Control:
	var value: Variant = _call_value(
		target,
		method_name,
		args
	)
	assert_true(
		value is Control,
		"测试观察值应为 Control。"
	)
	if value is Control:
		var control: Control = value
		return control
	return null


func _dictionary_at(values: Array, index: int) -> Dictionary:
	assert_true(
		index >= 0 and index < values.size(),
		"测试记录索引应在数组范围内。"
	)
	var value: Variant = values[index] if index >= 0 and index < values.size() else {}
	assert_true(
		value is Dictionary,
		"测试记录应为 Dictionary。"
	)
	return GF_VARIANT_ACCESS.as_dictionary(value)


func _find_record_by_path(records: Array, path: String) -> Dictionary:
	for record_value: Variant in records:
		if not record_value is Dictionary:
			continue
		var record: Dictionary = record_value
		if GF_VARIANT_ACCESS.get_option_string(record, "path") == path:
			return record
	return {}


func _record_array_has_identity(
	records: Array,
	identity_key: String,
	identity: String
) -> bool:
	for record_value: Variant in records:
		if not record_value is Dictionary:
			continue
		var record: Dictionary = record_value
		if GF_VARIANT_ACCESS.get_option_string(record, identity_key) == identity:
			return true
	return false


func _select_option_by_text(option_button: OptionButton, text: String) -> bool:
	if option_button == null:
		return false

	for index: int in range(option_button.item_count):
		if option_button.get_item_text(index) == text:
			option_button.select(index)
			return true
	return false


func _get_tab_container(target: Object, property_name: StringName) -> TabContainer:
	return _as_tab_container(target.get(property_name))


func _get_accept_dialog(target: Object, property_name: StringName) -> AcceptDialog:
	return _as_accept_dialog(target.get(property_name))


func _get_button(target: Object, property_name: StringName) -> Button:
	return _as_button(target.get(property_name))


func _get_check_box(target: Object, property_name: StringName) -> CheckBox:
	return _as_check_box(target.get(property_name))


func _get_option_button(target: Object, property_name: StringName) -> OptionButton:
	return _as_option_button(target.get(property_name))


func _get_vbox_container(target: Object, property_name: StringName) -> VBoxContainer:
	return _as_vbox_container(target.get(property_name))


func _get_file_dialog(target: Object, property_name: StringName) -> FileDialog:
	return _as_file_dialog(target.get(property_name))


func _as_file_dialog(value: Variant) -> FileDialog:
	assert_true(
		value is FileDialog,
		"测试观察值应为 FileDialog。"
	)
	if value is FileDialog:
		var dialog: FileDialog = value
		return dialog
	return null


func _as_control(value: Variant) -> Control:
	assert_true(
		value is Control,
		"测试观察值应为 Control。"
	)
	if value is Control:
		var control: Control = value
		return control
	return null


func _as_scroll_container(value: Variant) -> ScrollContainer:
	assert_true(
		value is ScrollContainer,
		"测试观察值应为 ScrollContainer。"
	)
	if value is ScrollContainer:
		var control: ScrollContainer = value
		return control
	return null


func _as_rich_text_label(value: Variant) -> RichTextLabel:
	assert_true(
		value is RichTextLabel,
		"测试观察值应为 RichTextLabel。"
	)
	if value is RichTextLabel:
		var label: RichTextLabel = value
		return label
	return null


func _as_hbox_container(value: Variant) -> HBoxContainer:
	assert_true(
		value is HBoxContainer,
		"测试观察值应为 HBoxContainer。"
	)
	if value is HBoxContainer:
		var container: HBoxContainer = value
		return container
	return null


func _as_vbox_container(value: Variant) -> VBoxContainer:
	assert_true(
		value is VBoxContainer,
		"测试观察值应为 VBoxContainer。"
	)
	if value is VBoxContainer:
		var container: VBoxContainer = value
		return container
	return null


func _as_tab_container(value: Variant) -> TabContainer:
	assert_true(
		value is TabContainer,
		"测试观察值应为 TabContainer。"
	)
	if value is TabContainer:
		var container: TabContainer = value
		return container
	return null


func _as_accept_dialog(value: Variant) -> AcceptDialog:
	assert_true(
		value is AcceptDialog,
		"测试观察值应为 AcceptDialog。"
	)
	if value is AcceptDialog:
		var dialog: AcceptDialog = value
		return dialog
	return null


func _as_button(value: Variant) -> Button:
	assert_true(
		value is Button,
		"测试观察值应为 Button。"
	)
	if value is Button:
		var button: Button = value
		return button
	return null


func _as_line_edit(value: Variant) -> LineEdit:
	assert_true(
		value is LineEdit,
		"测试观察值应为 LineEdit。"
	)
	if value is LineEdit:
		var line_edit: LineEdit = value
		return line_edit
	return null


func _as_check_box(value: Variant) -> CheckBox:
	assert_true(
		value is CheckBox,
		"测试观察值应为 CheckBox。"
	)
	if value is CheckBox:
		var check_box: CheckBox = value
		return check_box
	return null


func _as_option_button(value: Variant) -> OptionButton:
	assert_true(
		value is OptionButton,
		"测试观察值应为 OptionButton。"
	)
	if value is OptionButton:
		var option_button: OptionButton = value
		return option_button
	return null


func _as_label(value: Variant) -> Label:
	assert_true(
		value is Label,
		"测试观察值应为 Label。"
	)
	if value is Label:
		var label: Label = value
		return label
	return null


# --- 辅助类型 ---

# 文件头始终可识别。用可计数的加载器模拟正文损坏，刷新不应重试加载。
class SceneLoaderProbe extends ResourceFormatLoader:
	var attempts: int = 0


	func _get_recognized_extensions() -> PackedStringArray:
		return PackedStringArray(["gfsceneprobe"])


	func _handles_type(type: StringName) -> bool:
		return type == &"PackedScene"


	func _get_resource_type(path: String) -> String:
		return "PackedScene" if path.ends_with(".gfsceneprobe") else ""


	func _load(
		path: String,
		_original_path: String,
		_use_sub_threads: bool,
		_cache_mode: int
	) -> Variant:
		attempts += 1
		if FileAccess.get_file_as_string(path) != "complete":
			return ERR_FILE_CORRUPT
		return PackedScene.new()


class DraftPageProbe:
	extends Control

	var dirty: bool = false
	var current_context: GFEditorToolContext = null
	var contexts: Array[GFEditorToolContext] = []
	var context_tree_states: Array[bool] = []
	var enter_count: int = 0
	var exit_count: int = 0
	var stats: Dictionary = {
		"contexts": 0,
		"enters": 0,
		"active_contexts": 0,
	}
	var before_context: Callable = Callable()
	var before_dirty: Callable = Callable()

	func _enter_tree() -> void:
		enter_count += 1
		stats["enters"] = enter_count


	func _exit_tree() -> void:
		exit_count += 1


	func has_unsaved_workspace_changes() -> bool:
		var result: bool = dirty
		var callback: Callable = before_dirty
		before_dirty = Callable()
		if callback.is_valid():
			var _called: Variant = callback.call()
		return result


	func set_editor_context(context: GFEditorToolContext) -> void:
		current_context = context
		contexts.append(context)
		context_tree_states.append(is_inside_tree())
		stats["contexts"] = contexts.size()
		if context != null:
			stats["active_contexts"] = GF_VARIANT_ACCESS.get_option_int(stats, "active_contexts") + 1
		if before_context.is_valid():
			var _called: Variant = before_context.call(context)


class DraftWorkspaceProbe:
	extends GF_EDITOR_WORKSPACE_DOCK

	var creation_stats: Array[Dictionary] = []

	func _instantiate_page(_record: Dictionary) -> Control:
		var page: DraftPageProbe = DraftPageProbe.new()
		creation_stats.append(page.stats)
		return page


class WorkspaceButtonState:
	extends RefCounted

	var count: int = 0


class FakePluginActionDependencies:
	extends RefCounted

	var access_output_path: String = "user://gf_fake_access.gd"
	var project_access_output_path: String = "user://gf_fake_project_access.gd"
	var generated_access_path: String = ""
	var generated_project_access_path: String = ""
	var editor_action_path_call_count: int = 0

	func get_access_output_path() -> String:
		return access_output_path


	func get_project_access_output_path() -> String:
		return project_access_output_path


	func generate_accessors(output_path: String) -> Error:
		generated_access_path = output_path
		return OK


	func generate_project_accessors(output_path: String) -> Error:
		generated_project_access_path = output_path
		return OK


	func get_enabled_editor_action_paths() -> Array[String]:
		editor_action_path_call_count += 1
		return []


class PreviewIconResource:
	extends Resource

	var icon: Texture2D = null


class PreviewSourceProvider:
	extends RefCounted

	var texture: Texture2D = null

	func get_preview_texture(_resource: Resource) -> Texture2D:
		return texture


class HugePreviewTexture:
	extends Texture2D

	var image_requested: bool = false

	func _get_width() -> int:
		return 8192


	func _get_height() -> int:
		return 8192


	func _get_image() -> Image:
		image_requested = true
		var image: Image = Image.create(
			2,
			2,
			false,
			Image.FORMAT_RGBA8
		)
		image.fill(
			Color(
				1.0,
				0.0,
				0.0,
				1.0
			)
		)
		return image


class PreviewMethodResource:
	extends Resource

	var icon: Texture2D = null
	var preview_texture: Texture2D = null

	func get_gf_preview_texture() -> Texture2D:
		return preview_texture
