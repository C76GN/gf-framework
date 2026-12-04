@tool
extends EditorPlugin

# GF Framework 编辑器插件。
# 在启用/禁用插件时自动注册/注销 Gf AutoLoad 单例，并装配 GF 编辑器工具。


# --- 常量 ---

## AutoLoad 管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginAutoload = preload("res://addons/gf/kernel/editor/gf_plugin_autoload.gd")

## ProjectSettings 注册辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginProjectSettings = preload("res://addons/gf/kernel/editor/gf_plugin_project_settings.gd")

## Extension Settings 注册辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFExtensionSettingsBase = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")

## Inspector 与导出插件管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginInspectorTools = preload("res://addons/gf/kernel/editor/gf_plugin_inspector_tools.gd")

## 菜单动作管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginActions = preload("res://addons/gf/kernel/editor/gf_plugin_actions.gd")

## 工具菜单管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginMenu = preload("res://addons/gf/kernel/editor/gf_plugin_menu.gd")

## 工作区窗口管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginDockTools = preload("res://addons/gf/kernel/editor/gf_plugin_dock_tools.gd")

## Debugger 插件管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginDebuggerTools = preload("res://addons/gf/kernel/editor/gf_plugin_debugger_tools.gd")

## 导入插件管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginImportTools = preload("res://addons/gf/kernel/editor/gf_plugin_import_tools.gd")

## Resource 预览生成器管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginPreviewTools = preload("res://addons/gf/kernel/editor/gf_plugin_preview_tools.gd")

## glTF 文档扩展管理辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GFPluginGltfDocumentTools = preload("res://addons/gf/kernel/editor/gf_plugin_gltf_document_tools.gd")

## 编辑器贡献清单读取辅助脚本。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const GF_EDITOR_CONTRIBUTION_REGISTRY_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_contribution_registry.gd")

## 标准库编辑器贡献清单路径。
## [br]
## @api framework_internal
## [br]
## @layer plugin
const STANDARD_EDITOR_CONTRIBUTIONS_MANIFEST_PATH: String = ("res://addons/gf/standard/editor/gf_editor_contributions.json")

## 用于读取 data-only report 字段的 Variant 辅助脚本。
## [br]
## @api private
## [br]
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 编辑器贡献清单合并目录实现脚本。
## [br]
## @api private
## [br]
const _GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_contribution_catalog.gd")

## 编辑器贡献刷新状态机实现脚本。
## [br]
## @api private
## [br]
const _GF_PLUGIN_REFRESH_STATE_SCRIPT = preload("res://addons/gf/kernel/editor/gf_plugin_refresh_state.gd")

## 跨页面重建保存真实应用结果的报告脚本。
## [br]
## @api private
const _GF_PLUGIN_APPLY_REPORT_SCRIPT = preload("res://addons/gf/kernel/editor/gf_plugin_apply_report.gd")

## 内置工具编辑器贡献目录清单路径。
## [br]
## @api private
## [br]
const _BUILTIN_TOOL_CONTRIBUTIONS_CATALOG_PATH: String = "res://addons/gf/gf_builtin_tool_contributions.json"

## 编辑器贡献刷新等待允许的最大毫秒数。
## [br]
## @api private
## [br]
const _EDITOR_CONTRIBUTION_REFRESH_TIMEOUT_MSEC: int = 120_000

## 报告中保留的不同诊断 kind 上限。
## [br]
## @api private
## [br]
const _EDITOR_CONTRIBUTION_DIAGNOSTIC_KIND_LIMIT: int = 16


# --- 私有变量 ---

## Inspector 工具集合。
## [br]
## @api private
## [br]
var _inspector_tools: GFPluginInspectorTools

## 插件动作集合。
## [br]
## @api private
## [br]
var _actions: GFPluginActions

## 插件菜单集合。
## [br]
## @api private
## [br]
var _menu: GFPluginMenu

## Dock 工具集合。
## [br]
## @api private
## [br]
var _dock_tools: GFPluginDockTools

## Debugger 工具集合。
## [br]
## @api private
## [br]
var _debugger_tools: GFPluginDebuggerTools

## Import 工具集合。
## [br]
## @api private
## [br]
var _import_tools: GFPluginImportTools

## Preview 工具集合。
## [br]
## @api private
## [br]
var _preview_tools: GFPluginPreviewTools

## GLTF document 工具集合。
## [br]
## @api private
## [br]
var _gltf_document_tools: GFPluginGltfDocumentTools

## 当前插件是否已进入活动状态。
## [br]
## @api private
## [br]
var _plugin_active: bool = false

## 当前加载的编辑器贡献记录集合。
## [br]
## @api private
## [br]
var _editor_contribution_records: Dictionary = {}

## 随包词表本次安装的读取、归属与冲突问题，随同其他注册结果返回给扩展管理器。
## [br]
## @api private
var _text_catalog_issues: Array[Dictionary] = []

## 标准库编辑器贡献刷新报告。
## [br]
## @api private
## [br]
var _standard_editor_contribution_report: Dictionary = {}

## 内置工具编辑器贡献刷新报告。
## [br]
## @api private
## [br]
var _builtin_tool_editor_contribution_report: Dictionary = {}

## 当前编辑器贡献刷新状态机。
## [br]
## @api private
## [br]
var _refresh_state: _GF_PLUGIN_REFRESH_STATE_SCRIPT = _GF_PLUGIN_REFRESH_STATE_SCRIPT.new()

## 最新贡献应用请求与实际安装结果。
## [br]
## @api private
var _apply_report: _GF_PLUGIN_APPLY_REPORT_SCRIPT = _GF_PLUGIN_APPLY_REPORT_SCRIPT.new()


# --- Godot 生命周期方法 ---

## 编辑器加载插件时补齐缺失的 Gf 登记，并建立本次会话的编辑器工具。
## [br]
## @api private
func _enter_tree() -> void:
	_plugin_active = true
	GFPluginAutoload.ensure(self)
	_reload_editor_contribution_reports()
	_setup_actions_and_menu()
	var active_editor_records: Dictionary = _make_active_editor_records()
	GFPluginProjectSettings.ensure_all(_get_record_array(active_editor_records, "project_setting_records"))

	_inspector_tools = GFPluginInspectorTools.new()
	_inspector_tools.setup(self, active_editor_records)

	_dock_tools = GFPluginDockTools.new()
	_debugger_tools = GFPluginDebuggerTools.new()
	_debugger_tools.setup(
		self,
		_editor_contribution_records,
		GFExtensionSettingsBase.get_enabled_debugger_plugin_paths()
	)

	_import_tools = GFPluginImportTools.new()
	_import_tools.setup(self)
	_preview_tools = GFPluginPreviewTools.new()
	_preview_tools.setup(self)

	_gltf_document_tools = GFPluginGltfDocumentTools.new()
	_gltf_document_tools.setup()
	_apply_report = _GF_PLUGIN_APPLY_REPORT_SCRIPT.new()
	_apply_report.request(
		0,
		_capture_extension_settings()
	)
	call_deferred("_setup_dock_tools")


## 用户显式禁用插件时，撤销仍由插件持有的 Gf 登记。
## [br]
## @api private
func _disable_plugin() -> void:
	GFPluginAutoload.remove(self)


## 插件离树时取消待处理的刷新并释放本次编辑器会话的工具和贡献记录。
## [br]
## @api private
func _exit_tree() -> void:
	_plugin_active = false
	_apply_report.fail(
		_refresh_state.get_requested_generation(),
		"plugin_disabled"
	)
	_cancel_editor_contribution_refresh()

	if _dock_tools != null:
		_dock_tools.cleanup(self)
		_dock_tools = null
	if _debugger_tools != null:
		_debugger_tools.cleanup(self)
		_debugger_tools = null
	if _import_tools != null:
		_import_tools.cleanup(self)
		_import_tools = null
	if _preview_tools != null:
		_preview_tools.cleanup(self)
		_preview_tools = null
	if _gltf_document_tools != null:
		_gltf_document_tools.cleanup()
		_gltf_document_tools = null
	if _menu != null:
		_menu.cleanup(self)
		_menu = null
	if _actions != null:
		_actions.cleanup()
		_actions = null
	if _inspector_tools != null:
		_inspector_tools.cleanup(self)
		_inspector_tools = null
	_editor_contribution_records = {}
	_standard_editor_contribution_report = {}
	_builtin_tool_editor_contribution_report = {}
	_text_catalog_issues = GFEditorText.replace_tool_catalogs([])


# --- 框架内部方法 ---

## 请求刷新已保存设置；接纳后由根插件统一扫描和应用。
## [br]
## @api framework_internal
## [br]
## @layer plugin
## [br]
## @return: 最新请求结果，pending 不表示已经应用。
## [br]
## @schema return: Dictionary with status, generation, settings, installed_settings, previous_status, issues and an issues_diagnostics dictionary keyed by decimal issue index.
func request_editor_contribution_refresh() -> Dictionary:
	_refresh_editor_contributions()
	return get_editor_contribution_apply_report()


## 返回与当前扩展设置对应的应用结果，供重建后的页面恢复显示。
## [br]
## @api framework_internal
## [br]
## @layer plugin
## [br]
## @return: 独立应用结果副本。
## [br]
## @schema return: Dictionary with status, generation, settings, installed_settings, previous_status, issues and an issues_diagnostics dictionary keyed by decimal issue index.
func get_editor_contribution_apply_report() -> Dictionary:
	return _apply_report.get_report(_capture_extension_settings())


# --- 私有/辅助方法 ---

## 捕获所有扩展设置的值，用于识别扫描期间发生的未申请应用修改。
## [br]
## @api private
func _capture_extension_settings() -> Dictionary:
	var snapshot: Dictionary = {}
	for property: Dictionary in ProjectSettings.get_property_list():
		var setting_name: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(property, "name")
		if setting_name.begins_with("gf/extensions/"):
			snapshot[setting_name] = ProjectSettings.get_setting(setting_name)
	return snapshot.duplicate(true)


## 合并发现与实际注册失败；延迟创建的工具页面不属于本次安装成功保证。
## [br]
## @api private
func _collect_editor_apply_issues() -> Array[Dictionary]:
	var issues: Array[Dictionary] = _GF_PLUGIN_APPLY_REPORT_SCRIPT.collect_discovery_issues([_standard_editor_contribution_report, _builtin_tool_editor_contribution_report])
	issues.append_array(_text_catalog_issues)
	var selection_report: Dictionary = GFExtensionSettingsBase.get_extension_selection_report()
	if (
		not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			selection_report,
			"ok",
			false
		)
		or _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			selection_report,
			"partial",
			false
		)
	):
		issues.append(GFDiagnosticMessage.create("editor.apply.extension_selection_incomplete", "extension_selection_incomplete"))
	for helper: RefCounted in [
		_actions,
		_inspector_tools,
		_debugger_tools,
		_import_tools,
		_gltf_document_tools,
	]:
		if helper == null:
			issues.append(GFDiagnosticMessage.create("editor.apply.registration_helper_unavailable", "registration_helper_unavailable"))
			continue
		var helper_issues: Variant = helper.call("get_setup_issues")
		for issue: Dictionary in _GF_VARIANT_ACCESS_SCRIPT.as_array(helper_issues):
			issues.append(issue)
	return issues


## 延迟创建工作区停靠面板，只在插件仍启用且工具对象存在时使用当前贡献记录，避免卸载后的延迟调用重建界面。
## [br]
## @api private
func _setup_dock_tools() -> void:
	if not _plugin_active or _dock_tools == null:
		return

	var dock_records: Array[Dictionary] = []
	dock_records.assign(_get_record_array(_editor_contribution_records, "dock_records"))
	_dock_tools.setup(
		self,
		dock_records,
		_get_record_array(_editor_contribution_records, "task_records"),
		_get_record_array(_editor_contribution_records, "resource_action_records")
	)
	if _menu != null:
		_menu.install_tool_entries(_dock_tools.get_entry_points())
	if _refresh_state.get_requested_generation() == 0:
		_apply_report.complete(
			0,
			_capture_extension_settings(),
			_collect_editor_apply_issues()
		)


## 重建动作来源与菜单入口，复用动作对象并确保信号已连接；已有菜单先解除登记再安装新条目。
## [br]
## @api private
func _setup_actions_and_menu() -> void:
	if _actions == null:
		_actions = GFPluginActions.new()
	_actions.setup(_get_record_array(_editor_contribution_records, "template_records"))
	_connect_action_signals()

	if _menu == null:
		_menu = GFPluginMenu.new()
	else:
		_menu.cleanup(self)
	_menu.setup(
		self,
		Callable(_actions, "handle_menu_id"),
		_actions.get_menu_entries()
	)


## 为动作对象的工作区与刷新请求安装去重信号连接，重复初始化不会追加相同 Callable。
## [br]
## @api private
func _connect_action_signals() -> void:
	if _actions == null:
		return

	var workspace_callable: Callable = Callable(self, "_on_workspace_requested")
	var workspace_signal: Signal = Signal(_actions, &"workspace_requested")
	if not workspace_signal.is_connected(workspace_callable):
		var _workspace_requested_connected: int = workspace_signal.connect(workspace_callable)

	var refresh_callable: Callable = Callable(self, "_on_editor_contributions_refresh_requested")
	var refresh_signal: Signal = Signal(_actions, &"editor_contributions_refresh_requested")
	if not refresh_signal.is_connected(refresh_callable):
		var _refresh_requested_connected: int = refresh_signal.connect(refresh_callable)


## 向刷新状态机登记当前请求与超时时限，仅在状态机要求启动时延迟进入刷新流程，合并处理中到来的新请求。
## [br]
## @api private
func _refresh_editor_contributions() -> void:
	if not _plugin_active:
		_apply_report.fail(
			_refresh_state.get_requested_generation(),
			"plugin_disabled"
		)
		return
	var start_batch: bool = _refresh_state.request(
		_refresh_now_msec(),
		_EDITOR_CONTRIBUTION_REFRESH_TIMEOUT_MSEC
	)
	_apply_report.request(
		_refresh_state.get_requested_generation(),
		_capture_extension_settings()
	)
	if start_batch:
		call_deferred("_begin_editor_contribution_refresh")


## 仅在插件启用且请求仍待处理时，根据编辑器文件扫描状态推进刷新状态机。
## [br]
## @api private
func _begin_editor_contribution_refresh() -> void:
	if not _plugin_active or not _refresh_state.is_pending():
		return
	_execute_editor_contribution_refresh_action(_refresh_state.begin(_is_editor_filesystem_scanning()))


## 以去重的一次性 process_frame 连接安排下一次轮询；无场景树或连接失败时记录问题并取消本轮刷新。
## [br]
## @api private
func _schedule_editor_contribution_refresh_poll() -> void:
	if not _plugin_active or not _refresh_state.is_pending():
		return
	var scene_tree: SceneTree = get_tree()
	if scene_tree == null:
		_fail_editor_contribution_refresh("scene_tree_unavailable")
		return
	var poll_callable: Callable = Callable(self, "_poll_editor_contribution_refresh")
	var process_frame_signal: Signal = scene_tree.process_frame
	if process_frame_signal.is_connected(poll_callable):
		return
	var connect_error: Error = process_frame_signal.connect(
		poll_callable,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	if connect_error != OK:
		_fail_editor_contribution_refresh("poll_connect_failed")


## 每帧检查刷新超时及文件系统忙闲，忙时继续调度，空闲时执行状态机的下一步动作；失效请求不再推进。
## [br]
## @api private
func _poll_editor_contribution_refresh() -> void:
	if not _plugin_active or not _refresh_state.is_pending():
		return
	if _refresh_state.is_expired(_refresh_now_msec()):
		_fail_editor_contribution_refresh("scan_timeout")
		return
	if _is_editor_filesystem_scanning():
		_schedule_editor_contribution_refresh_poll()
		return
	_execute_editor_contribution_refresh_action(_refresh_state.after_scan_idle())


## 解释等待、扫描、应用和结束动作；应用后按代次通知状态机并继续推进，插件被回调卸载或动作非法时取消刷新。
## [br]
## @api private
func _execute_editor_contribution_refresh_action(action: Dictionary) -> void:
	var kind: StringName = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(action, "kind")
	if kind == _GF_PLUGIN_REFRESH_STATE_SCRIPT.ACTION_WAIT:
		_schedule_editor_contribution_refresh_poll()
		return
	if kind == _GF_PLUGIN_REFRESH_STATE_SCRIPT.ACTION_SCAN:
		if not _scan_editor_filesystem():
			_fail_editor_contribution_refresh("filesystem_unavailable")
			return
		_schedule_editor_contribution_refresh_poll()
		return
	if kind == _GF_PLUGIN_REFRESH_STATE_SCRIPT.ACTION_APPLY:
		var generation: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
			action,
			"generation",
			0
		)
		if not _apply_report.accepts(
			generation,
			_capture_extension_settings()
		):
			_fail_editor_contribution_refresh("settings_changed_before_apply")
			return
		_apply_editor_contributions_refresh(generation)
		if not _plugin_active:
			_cancel_editor_contribution_refresh()
			return
		_execute_editor_contribution_refresh_action(_refresh_state.after_applied(generation))
		return
	if kind == _GF_PLUGIN_REFRESH_STATE_SCRIPT.ACTION_DONE:
		return
	_fail_editor_contribution_refresh("invalid_state_action")


## 清空扩展发现缓存并重载贡献报告，依次重建相关设置与编辑器工具；这是当前记录的重新安装流程，不提供失败后的原子回滚。
## [br]
## @api private
func _apply_editor_contributions_refresh(generation: int) -> void:
	if not _plugin_active:
		return
	var applied_settings: Dictionary = _capture_extension_settings()
	GFExtensionSettingsBase.clear_manifest_cache()
	_reload_editor_contribution_reports()

	if _inspector_tools != null:
		_inspector_tools.cleanup(self)

	_setup_actions_and_menu()
	var active_editor_records: Dictionary = _make_active_editor_records()
	GFPluginProjectSettings.ensure_all(_get_record_array(active_editor_records, "project_setting_records"))
	if _inspector_tools != null:
		_inspector_tools.setup(self, active_editor_records)

	if _debugger_tools != null:
		_debugger_tools.cleanup(self)
		_debugger_tools.setup(
			self,
			_editor_contribution_records,
			GFExtensionSettingsBase.get_enabled_debugger_plugin_paths()
		)

	if _import_tools != null:
		_import_tools.cleanup(self)
		_import_tools.setup(self)

	if _gltf_document_tools != null:
		_gltf_document_tools.cleanup()
		_gltf_document_tools.setup()

	_setup_dock_tools()
	_apply_report.complete(
		generation,
		applied_settings,
		_collect_editor_apply_issues()
	)

	print("[GF Framework] 已刷新 GF 编辑器贡献记录（generation=%d）。" % generation)


## 仅在编辑器环境且资源文件系统可用时发起扫描；返回值表示已发起，不表示扫描完成。
## [br]
## @api private
func _scan_editor_filesystem() -> bool:
	if not Engine.is_editor_hint():
		return false
	var filesystem: EditorFileSystem = EditorInterface.get_resource_filesystem()
	if filesystem == null:
		return false
	filesystem.scan()
	return true


## 查询编辑器资源文件系统是否正扫描，非编辑器或服务缺失时返回 false。
## [br]
## @api private
func _is_editor_filesystem_scanning() -> bool:
	if not Engine.is_editor_hint():
		return false
	var filesystem: EditorFileSystem = EditorInterface.get_resource_filesystem()
	return filesystem != null and filesystem.is_scanning()


## 返回当前单调时钟毫秒值。
## [br]
## @api private
## [br]
func _refresh_now_msec() -> int:
	return Time.get_ticks_msec()


## 为当前请求代次报告失败种类，然后断开轮询并取消状态机，避免继续应用未准备好的记录。
## [br]
## @api private
func _fail_editor_contribution_refresh(kind: String) -> void:
	_apply_report.fail(
		_refresh_state.get_requested_generation(),
		kind
	)
	_report_editor_contribution_refresh_issue(
		kind,
		_refresh_state.get_requested_generation()
	)
	_cancel_editor_contribution_refresh()


## 以稳定诊断码输出未应用刷新请求的种类与代次，供编辑器日志定位；不修改刷新状态。
## [br]
## @api private
func _report_editor_contribution_refresh_issue(kind: String, generation: int) -> void:
	push_warning(
		"[GFPlugin][plugin.contribution_refresh_not_applied] Editor contribution refresh was not applied: kind=%s generation=%d."
		% [kind, generation]
	)


## 断开仍挂起的一次性帧轮询并取消刷新状态机；不尝试中断编辑器已经启动的文件扫描。
## [br]
## @api private
func _cancel_editor_contribution_refresh() -> void:
	var scene_tree: SceneTree = get_tree()
	var poll_callable: Callable = Callable(self, "_poll_editor_contribution_refresh")
	if scene_tree != null and scene_tree.process_frame.is_connected(poll_callable):
		scene_tree.process_frame.disconnect(poll_callable)
	_refresh_state.cancel()


## 合并标准库和内置工具记录，补齐扩展设置，在创建菜单和面板前安装启用工具的词表。
## [br]
## @api private
func _reload_editor_contribution_reports() -> void:
	_standard_editor_contribution_report = _collect_standard_editor_contribution_report()
	var standard_records: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(
		_standard_editor_contribution_report,
		"records",
		GF_EDITOR_CONTRIBUTION_REGISTRY_SCRIPT.empty_records()
	)
	_builtin_tool_editor_contribution_report = _collect_builtin_tool_editor_contribution_report(standard_records)
	_editor_contribution_records = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(
		_builtin_tool_editor_contribution_report,
		"records",
		standard_records
	)
	_publish_standard_editor_contribution_diagnostic(_standard_editor_contribution_report)
	_publish_builtin_tool_editor_contribution_diagnostic(_builtin_tool_editor_contribution_report)
	GFPluginProjectSettings.ensure_all(_get_record_array(_editor_contribution_records, "project_setting_records"))
	_text_catalog_issues = GFEditorText.replace_tool_catalogs(GFExtensionSettingsBase.get_enabled_editor_contribution_records("editor_text_catalog_paths"))


## 委托注册表读取 standard 编辑器贡献清单，保留加载状态及可用记录供后续合并与诊断。
## [br]
## @api private
func _collect_standard_editor_contribution_report(manifest_path: String = STANDARD_EDITOR_CONTRIBUTIONS_MANIFEST_PATH) -> Dictionary:
	return GF_EDITOR_CONTRIBUTION_REGISTRY_SCRIPT.load_manifest_report(manifest_path)


## 以已有 standard 记录为基础读取工具贡献目录，返回目录加载报告及合并后的有效记录。
## [br]
## @api private
func _collect_builtin_tool_editor_contribution_report(base_records: Dictionary, catalog_path: String = _BUILTIN_TOOL_CONTRIBUTIONS_CATALOG_PATH) -> Dictionary:
	return _GF_EDITOR_CONTRIBUTION_CATALOG_SCRIPT.load_catalog_report(catalog_path, base_records)


## 对既非缺省也非有效的 standard 报告输出去重排序后的问题类别，按固定数量上限截断，不输出整个清单。
## [br]
## @api private
func _publish_standard_editor_contribution_diagnostic(report: Dictionary) -> void:
	var state: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(report, "state")
	if state == "absent" or state == "valid":
		return
	var issue_kinds: Array[String] = []
	_append_report_issue_kinds(
		issue_kinds,
		_GF_VARIANT_ACCESS_SCRIPT.get_option_array(report, "issues")
	)
	_append_report_issue_kinds(
		issue_kinds,
		_GF_VARIANT_ACCESS_SCRIPT.get_option_array(report, "skipped_records")
	)
	issue_kinds.sort()
	var kinds_truncated: bool = issue_kinds.size() > _EDITOR_CONTRIBUTION_DIAGNOSTIC_KIND_LIMIT
	if kinds_truncated:
		var _resize_error: Error = issue_kinds.resize(_EDITOR_CONTRIBUTION_DIAGNOSTIC_KIND_LIMIT) as Error
	var kinds_text: String = ",".join(PackedStringArray(issue_kinds))
	if kinds_text.is_empty():
		kinds_text = "unknown"
	if kinds_truncated:
		kinds_text += ",..."
	push_warning(
		("[GFPlugin][plugin.invalid_standard_contribution_manifest] Standard editor contribution manifest " + "state=%s issue_count=%d skipped_record_count=%d issue_kinds=%s.")
		% [
			state if not state.is_empty() else "invalid",
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
				report,
				"issue_count",
				0
			),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
				report,
				"skipped_record_count",
				0
			),
			kinds_text,
		]
	)


## 汇总目录及各清单的问题类别并限制日志长度；目录缺失也作为问题报告，只有完全有效状态静默。
## [br]
## @api private
func _publish_builtin_tool_editor_contribution_diagnostic(report: Dictionary) -> void:
	var state: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(report, "state")
	if state == "valid":
		return
	var issue_kinds: Array[String] = []
	_append_report_issue_kinds(
		issue_kinds,
		_GF_VARIANT_ACCESS_SCRIPT.get_option_array(report, "issues")
	)
	for manifest_report_value: Variant in _GF_VARIANT_ACCESS_SCRIPT.get_option_array(report, "manifest_reports"):
		if not manifest_report_value is Dictionary:
			continue
		var manifest_report: Dictionary = manifest_report_value
		_append_report_issue_kinds(
			issue_kinds,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_array(manifest_report, "issues")
		)
		_append_report_issue_kinds(
			issue_kinds,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_array(manifest_report, "skipped_records")
		)
	if state == "absent" and not issue_kinds.has("catalog_absent"):
		issue_kinds.append("catalog_absent")
	issue_kinds.sort()
	var kinds_truncated: bool = issue_kinds.size() > _EDITOR_CONTRIBUTION_DIAGNOSTIC_KIND_LIMIT
	if kinds_truncated:
		var _resize_error: Error = issue_kinds.resize(_EDITOR_CONTRIBUTION_DIAGNOSTIC_KIND_LIMIT) as Error
	var kinds_text: String = ",".join(PackedStringArray(issue_kinds))
	if kinds_text.is_empty():
		kinds_text = "unknown"
	if kinds_truncated:
		kinds_text += ",..."
	push_warning(
		("[GFPlugin][plugin.invalid_builtin_tool_contribution_catalog] Built-in tool contribution catalog " + "state=%s issue_count=%d loaded_manifest_count=%d " + "absent_manifest_count=%d skipped_manifest_count=%d issue_kinds=%s.")
		% [
			state if not state.is_empty() else "invalid",
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
				report,
				"issue_count",
				0
			),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
				report,
				"loaded_manifest_count",
				0
			),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
				report,
				"absent_manifest_count",
				0
			),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
				report,
				"skipped_manifest_count",
				0
			),
			kinds_text,
		]
	)


## 将诊断数组中非空且尚未存在的 kind 追加到目标数组。
## [br]
## @api private
## [br]
func _append_report_issue_kinds(target: Array[String], values: Array) -> void:
	for value: Variant in values:
		if not value is Dictionary:
			continue
		var issue: Dictionary = value
		var kind: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(issue, "kind").strip_edges()
		if not kind.is_empty() and not target.has(kind):
			target.append(kind)


## 复制当前贡献记录并追加动作提供的设置及设置分区，分别按名称与路径去重，供 Inspector 与项目设置安装使用。
## [br]
## @api private
func _make_active_editor_records() -> Dictionary:
	var records: Dictionary = _editor_contribution_records.duplicate(true)
	if _actions == null:
		return records
	_append_unique_records(
		records,
		"project_setting_records",
		_actions.get_project_setting_records(),
		"name"
	)
	_append_unique_records(
		records,
		"project_setting_section_records",
		_actions.get_project_setting_section_records(),
		"path"
	)
	return records


## 按去空白后的 identity_key 字段合并记录，保留已有项并复制新的唯一项。
## [br]
## @api private
## [br]
func _append_unique_records(
	records: Dictionary,
	record_key: String,
	additional_records: Array[Dictionary],
	identity_key: String
) -> void:
	var merged_records: Array[Dictionary] = _get_record_array(records, record_key)
	var used_identities: Dictionary = {}
	for record: Dictionary in merged_records:
		var identity: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, identity_key).strip_edges()
		if not identity.is_empty():
			used_identities[identity] = true
	for record: Dictionary in additional_records:
		var identity: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, identity_key).strip_edges()
		if identity.is_empty() or used_identities.has(identity):
			continue
		used_identities[identity] = true
		merged_records.append(record.duplicate(true))
	records[record_key] = merged_records


## 复制字典字段中的 Dictionary 项；缺失或其他类型返回空数组。
## [br]
## @api private
## [br]
func _get_record_array(records: Dictionary, key: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var value: Variant = records.get(key, [])
	if not value is Array:
		return result
	for record_variant: Variant in value:
		if record_variant is Dictionary:
			var record: Dictionary = record_variant
			result.append(record.duplicate(true))
	return result


# --- 信号处理函数 ---

## 响应动作菜单请求，存在 Dock 工具时显示 GF 工作区。
## [br]
## @api private
func _on_workspace_requested() -> void:
	if _dock_tools != null:
		var _map: Control = _dock_tools.open_workspace_page("res://addons/gf/kernel/editor/workspace/gf_workspace_home.gd")


## 将动作菜单的刷新信号交给统一刷新请求入口，沿用状态机的合并及超时处理。
## [br]
## @api private
func _on_editor_contributions_refresh_requested() -> void:
	_refresh_editor_contributions()
