@tool

# GF 插件导入插件管理辅助。
extends RefCounted


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")

## 扩展启用设置脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFExtensionSettingsBase = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")


# --- 私有变量 ---

## 最近一次安装中未能创建的贡献原因。
## [br]
## @api private
var _setup_issues: Array[Dictionary] = []

## 保存已交给 EditorPlugin 注册的导入插件实例，供 cleanup(plugin) 移除。
## [br]
## @api private
var _import_plugins: Array[EditorImportPlugin] = []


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


## 注册当前启用扩展声明的 EditorImportPlugin。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param plugin: 当前 EditorPlugin 实例。
func setup(plugin: EditorPlugin) -> void:
	_setup_issues.clear()
	if plugin == null:
		_setup_issues.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.apply.import_plugin_unavailable", "import:plugin_unavailable"))
		return

	cleanup(plugin)
	for import_plugin_path: String in GFExtensionSettingsBase.get_enabled_import_plugin_paths():
		_add_import_plugin(plugin, import_plugin_path)


## 注销已注册的 EditorImportPlugin。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param plugin: 当前 EditorPlugin 实例。
func cleanup(plugin: EditorPlugin) -> void:
	if plugin == null:
		return

	for import_plugin: EditorImportPlugin in _import_plugins:
		if import_plugin != null:
			plugin.remove_import_plugin(import_plugin)
	_import_plugins.clear()


# --- 私有/辅助方法 ---

## 从脚本路径创建导入插件，注册到传入的 EditorPlugin 后保存实例。
## [br]
## @api private
func _add_import_plugin(plugin: EditorPlugin, script_path: String) -> void:
	var import_plugin: EditorImportPlugin = _load_import_plugin(script_path)
	if import_plugin == null:
		return

	plugin.add_import_plugin(import_plugin)
	_import_plugins.append(import_plugin)


## 加载并实例化导入插件脚本；脚本无效或实例类型不符时记录错误并返回 null。
## [br]
## @api private
func _load_import_plugin(script_path: String) -> EditorImportPlugin:
	var import_script: Script = _load_script(script_path)
	if import_script == null or not import_script.can_instantiate():
		_setup_issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.apply.import_load_failed",
				"import:load_failed:%s",
				[script_path]
			)
		)
		push_error("[GFPluginImportTools][plugin_import_tools.plugin_load_failed] Could not load the import plugin script: %s." % script_path)
		return null

	var import_plugin: EditorImportPlugin = _instantiate_import_plugin(import_script)
	if import_plugin == null:
		push_error("[GFPluginImportTools][plugin_import_tools.plugin_instantiation_failed] Could not instantiate the import plugin: %s." % script_path)
		_setup_issues.append(
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.apply.import_instantiation_failed",
				"import:instantiation_failed:%s",
				[script_path]
			)
		)
		return null

	return import_plugin


## 加载路径对应的资源，仅在结果是 Script 时返回脚本。
## [br]
## @api private
func _load_script(script_path: String) -> Script:
	var resource: Resource = load(script_path)
	if resource is Script:
		var script: Script = resource
		return script
	return null


## 调用脚本的 new()，并仅返回 EditorImportPlugin 类型的实例。
## [br]
## @api private
func _instantiate_import_plugin(script: Script) -> EditorImportPlugin:
	var instance: Variant = script.call("new")
	if instance is EditorImportPlugin:
		var import_plugin: EditorImportPlugin = instance
		return import_plugin
	return null
