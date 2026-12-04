@tool

# GF 插件 Inspector 与导出插件管理辅助。
extends RefCounted


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")

## 扩展导出过滤插件脚本路径。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const EXTENSION_EXPORT_PLUGIN_SCRIPT_PATH: String = ("res://addons/gf/kernel/editor/extension/gf_extension_export_plugin.gd")

## GF 通用资源路径 Inspector 脚本路径。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const RESOURCE_PATH_INSPECTOR_PLUGIN_SCRIPT_PATH: String = ("res://addons/gf/kernel/editor/gf_resource_path_inspector_plugin.gd")

## GF ProjectSettings 本地化 Inspector 脚本路径。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const PROJECT_SETTINGS_INSPECTOR_PLUGIN_SCRIPT_PATH: String = ("res://addons/gf/kernel/editor/gf_project_settings_inspector_plugin.gd")

## 扩展启用设置脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFExtensionSettingsBase = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")

## Inspector 配置读取与动态值转换所用的访问脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## ProjectSettings 分组展示器脚本，用于创建本工具管理的 presenter。
## [br]
## @api private
const _GF_PROJECT_SETTINGS_SECTION_PRESENTER_SCRIPT = preload("res://addons/gf/kernel/editor/gf_project_settings_section_presenter.gd")


# --- 私有变量 ---

## 最近一次安装中未能创建的贡献原因。
## [br]
## @api private
var _setup_issues: Array[Dictionary] = []

## 保存已注册的 Inspector 插件实例，供 cleanup(plugin) 移除。
## [br]
## @api private
var _inspector_plugins: Array[EditorInspectorPlugin] = []

## 保存标准导出插件实例，供 cleanup(plugin) 移除。
## [br]
## @api private
var _standard_export_plugins: Array[EditorExportPlugin] = []

## 保存内置扩展导出过滤插件，供 cleanup(plugin) 单独移除。
## [br]
## @api private
var _extension_export_plugin: EditorExportPlugin

## 保存当前启用的扩展导出插件实例，供 cleanup(plugin) 移除。
## [br]
## @api private
var _extension_export_plugins: Array[EditorExportPlugin] = []

## setup() 从 editor_records 复制出的标准 Inspector 记录。
## [br]
## @api private
var _standard_inspector_records: Array[Dictionary] = []

## setup() 从 editor_records 复制出的标准导出插件记录。
## [br]
## @api private
var _standard_export_records: Array[Dictionary] = []

## setup() 从 editor_records 复制出的 ProjectSettings 记录。
## [br]
## @api private
var _project_setting_records: Array[Dictionary] = []

## setup() 从 editor_records 复制出的 ProjectSettings 分组记录。
## [br]
## @api private
var _project_setting_section_records: Array[Dictionary] = []

## 当前创建并配置的 ProjectSettings 分组展示器；清理后置空。
## [br]
## @api private
var _project_settings_section_presenter: RefCounted = null

## 传给 Inspector 配置的展示语言覆盖值；setup() 会去除首尾空白。
## [br]
## @api private
var _presentation_locale: String = ""


# --- 公共方法 ---

## 返回本次安装失败原因，不把跳过贡献报告为完整应用。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @return: 安装失败原因副本。
## [br]
## @schema return: Array of GFDiagnosticMessage records.
func get_setup_issues() -> Array[Dictionary]:
	return _setup_issues.duplicate(true)


## 安装 GF Inspector 与导出插件。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param plugin: 当前 EditorPlugin 实例。
## [br]
## @param editor_records: 组合入口传入的 Inspector、导出插件与项目设置记录。
## [br]
## @schema editor_records: Dictionary containing inspector_plugin_records, export_plugin_records, project_setting_records, and project_setting_section_records arrays.
## [br]
## @param presentation_locale: 展示语言覆盖；留空时跟随 Godot 当前工具语言。
func setup(
	plugin: EditorPlugin,
	editor_records: Dictionary = {},
	presentation_locale: String = ""
) -> void:
	_setup_issues.clear()
	if plugin == null:
		_setup_issues.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.apply.inspector_plugin_unavailable", "inspector:plugin_unavailable"))
		return
	cleanup(plugin)
	_standard_inspector_records = _to_record_array(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			editor_records,
			"inspector_plugin_records",
			[]
		)
	)
	_standard_export_records = _to_record_array(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			editor_records,
			"export_plugin_records",
			[]
		)
	)
	_project_setting_records = _to_record_array(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			editor_records,
			"project_setting_records",
			[]
		)
	)
	_project_setting_section_records = _to_record_array(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			editor_records,
			"project_setting_section_records",
			[]
		)
	)
	_presentation_locale = presentation_locale.strip_edges()
	_setup_inspector_tools(plugin)
	_setup_standard_export_plugins(plugin)
	_setup_extension_export_plugin(plugin)
	_setup_enabled_extension_export_plugins(plugin)


## 移除 GF Inspector 与导出插件。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param plugin: 当前 EditorPlugin 实例。
func cleanup(plugin: EditorPlugin) -> void:
	if plugin == null:
		return
	_cleanup_project_settings_section_presenter()
	_cleanup_enabled_extension_export_plugins(plugin)
	_cleanup_extension_export_plugin(plugin)
	_cleanup_standard_export_plugins(plugin)
	_cleanup_inspector_tools(plugin)
	_presentation_locale = ""


# --- 私有/辅助方法 ---

## 注册内置、标准与启用扩展提供的 Inspector/导出插件，并配置设置分组展示器。
## [br]
## @api private
func _setup_inspector_tools(plugin: EditorPlugin) -> void:
	_add_inspector_plugin(
		plugin,
		RESOURCE_PATH_INSPECTOR_PLUGIN_SCRIPT_PATH,
		"Resource Path Inspector"
	)
	for record: Dictionary in _standard_inspector_records:
		_add_inspector_plugin(
			plugin,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "path"),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "label")
		)
	for record: Dictionary in _collect_enabled_extension_inspector_records():
		_add_inspector_plugin(
			plugin,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "path"),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "label")
		)
	_add_project_settings_inspector_plugin(plugin)
	_setup_project_settings_section_presenter()


## 加载 ProjectSettings Inspector 并配置记录；缺少 configure() 时报告错误且不注册。
## [br]
## @api private
func _add_project_settings_inspector_plugin(plugin: EditorPlugin) -> void:
	var inspector_plugin: EditorInspectorPlugin = _load_inspector_plugin(PROJECT_SETTINGS_INSPECTOR_PLUGIN_SCRIPT_PATH, "GF ProjectSettings Inspector")
	if inspector_plugin == null:
		return
	if not inspector_plugin.has_method(&"configure"):
		_setup_issues.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.apply.inspector_configure_missing", "inspector:configure_missing"))
		push_error("[GFPluginInspectorTools][plugin_inspector_tools.configure_missing] The ProjectSettings Inspector has no configure() method.")
		return

	var _configure_result: Variant = inspector_plugin.call(
		&"configure",
		_project_setting_records,
		_project_setting_section_records,
		_presentation_locale
	)
	plugin.add_inspector_plugin(inspector_plugin)
	_inspector_plugins.append(inspector_plugin)


## 创建分组展示器并以当前设置记录和语言调用其 setup()；实例类型不符时报告错误。
## [br]
## @api private
func _setup_project_settings_section_presenter() -> void:
	var presenter_value: Variant = _GF_PROJECT_SETTINGS_SECTION_PRESENTER_SCRIPT.new()
	if not presenter_value is RefCounted:
		_setup_issues.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.apply.inspector_section_presenter_instantiation_failed", "inspector:section_presenter_instantiation_failed"))
		push_error("[GFPluginInspectorTools][plugin_inspector_tools.section_presenter_instantiation_failed] Could not instantiate the ProjectSettings section presenter.")
		return
	_project_settings_section_presenter = presenter_value
	var _setup_result: Variant = _project_settings_section_presenter.call(
		&"setup",
		_project_setting_records,
		_project_setting_section_records,
		_presentation_locale
	)


## 若展示器仍存在则调用 cleanup()，随后清空保存的实例引用。
## [br]
## @api private
func _cleanup_project_settings_section_presenter() -> void:
	if _project_settings_section_presenter != null:
		var _cleanup_result: Variant = _project_settings_section_presenter.call(&"cleanup")
	_project_settings_section_presenter = null


## 逐条加载标准导出插件记录，并注册及保存成功创建的实例。
## [br]
## @api private
func _setup_standard_export_plugins(plugin: EditorPlugin) -> void:
	for record: Dictionary in _standard_export_records:
		var export_plugin: EditorExportPlugin = _load_export_plugin(
			_get_record_string(record, "path"),
			_get_record_string(record, "label")
		)
		if export_plugin == null:
			continue
		plugin.add_export_plugin(export_plugin)
		_standard_export_plugins.append(export_plugin)


## 加载内置扩展导出过滤插件，成功实例会保存并注册到 EditorPlugin。
## [br]
## @api private
func _setup_extension_export_plugin(plugin: EditorPlugin) -> void:
	var export_script: Script = _load_script(EXTENSION_EXPORT_PLUGIN_SCRIPT_PATH)
	if export_script == null or not export_script.can_instantiate():
		_setup_issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.apply.export_load_failed",
				"export:load_failed:%s",
				[EXTENSION_EXPORT_PLUGIN_SCRIPT_PATH]
			)
		)
		push_error("[GFPluginInspectorTools][plugin_inspector_tools.extension_filter_load_failed] Could not load the extension export filter plugin script.")
		return

	_extension_export_plugin = _instantiate_export_plugin(export_script)
	if _extension_export_plugin == null:
		_setup_issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.apply.export_instantiation_failed",
				"export:instantiation_failed:%s",
				[EXTENSION_EXPORT_PLUGIN_SCRIPT_PATH]
			)
		)
		push_error("[GFPluginInspectorTools][plugin_inspector_tools.extension_filter_instantiation_failed] Could not instantiate the extension export filter plugin.")
		return

	plugin.add_export_plugin(_extension_export_plugin)


## 读取启用扩展的导出插件路径，逐个加载并注册成功实例。
## [br]
## @api private
func _setup_enabled_extension_export_plugins(plugin: EditorPlugin) -> void:
	for export_plugin_path: String in GFExtensionSettingsBase.get_enabled_export_plugin_paths():
		var export_plugin: EditorExportPlugin = _load_export_plugin(export_plugin_path, export_plugin_path)
		if export_plugin == null:
			continue
		plugin.add_export_plugin(export_plugin)
		_extension_export_plugins.append(export_plugin)


## 从脚本路径加载并创建 Inspector 插件；任一步失败时记录带标签的错误并返回 null。
## [br]
## @api private
func _load_inspector_plugin(script_path: String, label: String) -> EditorInspectorPlugin:
	var inspector_script: Script = _load_script(script_path)
	if inspector_script == null or not inspector_script.can_instantiate():
		_setup_issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.apply.inspector_load_failed",
				"inspector:load_failed:%s",
				[script_path]
			)
		)
		push_error("[GFPluginInspectorTools][plugin_inspector_tools.plugin_load_failed] Could not load the %s plugin script." % label)
		return null

	var inspector_plugin: EditorInspectorPlugin = _instantiate_inspector_plugin(inspector_script)
	if inspector_plugin == null:
		push_error("[GFPluginInspectorTools][plugin_inspector_tools.plugin_instantiation_failed] Could not instantiate the %s plugin." % label)
		_setup_issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.apply.inspector_instantiation_failed",
				"inspector:instantiation_failed:%s",
				[script_path]
			)
		)
		return null

	return inspector_plugin


## 从脚本路径加载并创建导出插件；任一步失败时记录带标签的错误并返回 null。
## [br]
## @api private
func _load_export_plugin(script_path: String, label: String) -> EditorExportPlugin:
	var export_script: Script = _load_script(script_path)
	if export_script == null or not export_script.can_instantiate():
		push_error("[GFPluginInspectorTools][plugin_inspector_tools.export_plugin_load_failed] Could not load the %s export plugin script." % label)
		_setup_issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.apply.export_load_failed",
				"export:load_failed:%s",
				[script_path]
			)
		)
		return null

	var export_plugin: EditorExportPlugin = _instantiate_export_plugin(export_script)
	if export_plugin == null:
		push_error("[GFPluginInspectorTools][plugin_inspector_tools.export_plugin_instantiation_failed] Could not instantiate the %s export plugin." % label)
		_setup_issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.apply.export_instantiation_failed",
				"export:instantiation_failed:%s",
				[script_path]
			)
		)
		return null

	return export_plugin


## 创建 Inspector 插件后注册到 EditorPlugin，并保存实例供后续移除。
## [br]
## @api private
func _add_inspector_plugin(
	plugin: EditorPlugin,
	script_path: String,
	label: String
) -> void:
	var inspector_plugin: EditorInspectorPlugin = _load_inspector_plugin(script_path, label)
	if inspector_plugin == null:
		return

	plugin.add_inspector_plugin(inspector_plugin)
	_inspector_plugins.append(inspector_plugin)


## 汇总启用扩展的 Inspector 路径；跳过空路径和重复路径，并为每条记录生成标签。
## [br]
## @api private
func _collect_enabled_extension_inspector_records() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	var used_paths: Dictionary = {}
	for contribution_record: Dictionary in GFExtensionSettingsBase.get_enabled_editor_contribution_records("editor_inspector_paths"):
		var normalized_path: String = (_GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "path").strip_edges())
		if normalized_path.is_empty() or used_paths.has(normalized_path):
			continue

		used_paths[normalized_path] = true
		records.append({ "path": normalized_path, "label": _get_extension_inspector_label(contribution_record, normalized_path), })
	return records


## 以 display_name 为扩展名，缺失时回退到 extension_id，并追加脚本文件名标签。
## [br]
## @api private
func _get_extension_inspector_label(contribution_record: Dictionary, inspector_path: String) -> String:
	var extension_name: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "display_name")
	if extension_name.is_empty():
		extension_name = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "extension_id")
	var script_name: String = inspector_path.get_file().get_basename().to_pascal_case()
	return (
		"%s %s"
		% [extension_name, script_name]
	)


## 仅接受 Array 中的 Dictionary 项，并对每项执行深复制；其他输入返回空数组。
## [br]
## @api private
func _to_record_array(value: Variant) -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	if not value is Array:
		return records
	for record_variant: Variant in value:
		if record_variant is Dictionary:
			var record: Dictionary = record_variant
			records.append(record.duplicate(true))
	return records


## 从记录中读取指定字符串字段，字段缺失或类型不符时使用空字符串。
## [br]
## @api private
func _get_record_string(record: Dictionary, key: String) -> String:
	return _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		record,
		key,
		""
	)


## 加载路径对应的资源，仅在结果是 Script 时返回脚本。
## [br]
## @api private
func _load_script(script_path: String) -> Script:
	var resource: Resource = load(script_path)
	if resource is Script:
		var script: Script = resource
		return script
	return null


## 调用脚本的 new()，并仅返回 EditorInspectorPlugin 类型的实例。
## [br]
## @api private
func _instantiate_inspector_plugin(script: Script) -> EditorInspectorPlugin:
	var instance: Variant = script.call("new")
	if instance is EditorInspectorPlugin:
		var plugin: EditorInspectorPlugin = instance
		return plugin
	return null


## 调用脚本的 new()，并仅返回 EditorExportPlugin 类型的实例。
## [br]
## @api private
func _instantiate_export_plugin(script: Script) -> EditorExportPlugin:
	var instance: Variant = script.call("new")
	if instance is EditorExportPlugin:
		var plugin: EditorExportPlugin = instance
		return plugin
	return null


## 移除所有非 null 的 Inspector 插件实例，并清空本地列表。
## [br]
## @api private
func _cleanup_inspector_tools(plugin: EditorPlugin) -> void:
	for inspector_plugin: EditorInspectorPlugin in _inspector_plugins:
		if inspector_plugin != null:
			plugin.remove_inspector_plugin(inspector_plugin)
	_inspector_plugins.clear()


## 移除所有非 null 的标准导出插件实例，并清空本地列表。
## [br]
## @api private
func _cleanup_standard_export_plugins(plugin: EditorPlugin) -> void:
	for export_plugin: EditorExportPlugin in _standard_export_plugins:
		if export_plugin != null:
			plugin.remove_export_plugin(export_plugin)
	_standard_export_plugins.clear()


## 移除已保存的内置扩展导出过滤插件，并将实例引用置空。
## [br]
## @api private
func _cleanup_extension_export_plugin(plugin: EditorPlugin) -> void:
	if _extension_export_plugin != null:
		plugin.remove_export_plugin(_extension_export_plugin)
		_extension_export_plugin = null


## 移除所有非 null 的启用扩展导出插件实例，并清空本地列表。
## [br]
## @api private
func _cleanup_enabled_extension_export_plugins(plugin: EditorPlugin) -> void:
	for export_plugin: EditorExportPlugin in _extension_export_plugins:
		if export_plugin != null:
			plugin.remove_export_plugin(export_plugin)
	_extension_export_plugins.clear()
