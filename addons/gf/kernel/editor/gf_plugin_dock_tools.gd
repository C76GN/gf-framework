@tool

# GF 插件编辑器工作区窗口管理辅助。
extends RefCounted


# --- 常量 ---

## 扩展管理页面脚本路径。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const EXTENSION_MANAGER_DOCK_SCRIPT_PATH: String = ("res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd")

## 工作区窗口脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFEditorWorkspaceWindowBase = preload("res://addons/gf/kernel/editor/gf_editor_workspace_window.gd")

## 扩展启用设置脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFExtensionSettingsBase = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")

## 读取并规范化 Dock 贡献记录字段的类型化工具。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 工作区个人偏好存取。
## [br]
## @api private
const _PREFERENCES_SCRIPT = preload("res://addons/gf/kernel/editor/state/gf_editor_preferences.gd")

## 工作区任务与资源动作宿主。
## [br]
## @api private
const _TASK_HOST_SCRIPT = preload("res://addons/gf/kernel/editor/workspace/gf_workspace_task_host.gd")

## Godot 原生编辑器入口的生命周期管理。
## [br]
## @api private
const _ENTRY_POINTS = preload("res://addons/gf/kernel/editor/workspace/gf_tool_entry_points.gd")


# --- 私有变量 ---

## 由组合入口提供的标准 Dock 记录副本。
## [br]
## @api private
var _standard_dock_records: Array[Dictionary] = []

## 合并、去重和排序后传给工作区窗口的全部 Dock 记录。
## [br]
## @api private
var _dock_records: Array[Dictionary] = []

## EditorInterface 提供的窗口父级控件。
## [br]
## @api private
var _editor_base_control: Control = null

## 按需创建的独立 GF Workspace Window。
## [br]
## @api private
var _workspace_window: GFEditorWorkspaceWindowBase = null

## 按路径复用独立窗口，刷新时保留仍有效的未保存草稿。
## [br]
## @api private
var _tool_windows: Dictionary[String, GFEditorWorkspaceWindowBase] = {}

## setup 为工作区页面生成并注入的编辑器上下文。
## [br]
## @api private
var _editor_context: GFEditorToolContext = null

## 本次插件加载是否已处理启动策略，刷新贡献不会重新弹窗。
## [br]
## @api private
var _startup_handled: bool = false

## 当前代 Godot 入口与回调。
## [br]
## @api private
var _entries: _ENTRY_POINTS = _ENTRY_POINTS.new()

## 当前贡献代次的任务宿主。
## [br]
## @api private
var _task_host: _TASK_HOST_SCRIPT = _TASK_HOST_SCRIPT.new()


# --- 公共方法 ---

## 安装 GF 编辑器工作区窗口入口。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param plugin: 当前 EditorPlugin 实例。
## [br]
## @param standard_dock_records: 组合入口传入的标准库页面记录。
## [br]
## @param task_records: 组合入口传入且已校验的任务记录，配置时复制。
## [br]
## @param resource_action_records: 组合入口传入且已校验的资源动作记录，配置时复制。
## [br]
## @schema standard_dock_records: Array of Dictionary dock page records.
## [br]
## @schema task_records: Array[Dictionary]；每项包含 owner_package_id、全局 source_id、title、description、keywords、group、page_path、action_id。
## [br]
## @schema resource_action_records: Array[Dictionary]；任务记录字段加 resource_types: Array[String] 和 max_selection: int；action_id 非空。
func setup(
	plugin: EditorPlugin,
	standard_dock_records: Array[Dictionary] = [],
	task_records: Array[Dictionary] = [],
	resource_action_records: Array[Dictionary] = []
) -> void:
	if plugin == null:
		return

	_entries.clear()
	_editor_base_control = EditorInterface.get_base_control()
	if _editor_context != null:
		_editor_context.bind_workspace_host(null)
		_editor_context.bind_contribution_refresh_host(null)
	_editor_context = GFEditorToolContext.from_plugin(plugin)
	_editor_context.bind_contribution_refresh_host(plugin)
	set_standard_dock_records(standard_dock_records)
	_dock_records = _collect_dock_records()
	var tasks: Array[Dictionary] = _copy_records(task_records)
	var actions: Array[Dictionary] = _copy_records(resource_action_records)
	var manifests: Array[GFExtensionManifest] = GFExtensionSettingsBase.get_enabled_manifests()
	manifests.append_array(GFExtensionSettingsBase.get_disabled_manifests())
	var extension_records: Dictionary = _TASK_HOST_SCRIPT.collect_extension_records(manifests)
	for record: Dictionary in _GF_VARIANT_ACCESS_SCRIPT.get_option_array(extension_records, "task_records"):
		tasks.append(record)
	for record: Dictionary in _GF_VARIANT_ACCESS_SCRIPT.get_option_array(extension_records, "resource_action_records"):
		actions.append(record)
	_append_page_tasks(tasks)
	_task_host.configure(
		tasks,
		actions,
		_dock_records,
		self
	)
	_editor_context.bind_workspace_host(_task_host)
	_entries = _ENTRY_POINTS.new()
	_entries.setup(plugin, _task_host)
	if is_instance_valid(_workspace_window):
		_workspace_window.setup(
			_workspace_records(),
			_editor_context
		)
	_refresh_tool_windows()
	if not _startup_handled:
		_startup_handled = true
		var mode_value: Variant = _PREFERENCES_SCRIPT.get_value("startup_mode", "first_use")
		var opened_value: Variant = _PREFERENCES_SCRIPT.get_value("has_opened", false)
		var has_opened: bool = opened_value == true
		if (
			Engine.is_editor_hint()
			and (
				_PREFERENCES_SCRIPT.should_auto_open(
					str(mode_value),
					has_opened
				)
			)
		):
			show_workspace()


## 移除 GF 编辑器工作区窗口入口。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param _plugin: 当前 EditorPlugin 实例。
func cleanup(_plugin: EditorPlugin) -> void:
	_entries.clear()
	_task_host.clear()
	if _editor_context != null:
		_editor_context.bind_workspace_host(null)
		_editor_context.bind_contribution_refresh_host(null)
	if is_instance_valid(_workspace_window):
		_workspace_window.set_editor_context(null)
		_workspace_window.queue_free()
	_workspace_window = null
	for window: GFEditorWorkspaceWindowBase in _tool_windows.values():
		window.set_editor_context(null)
		window.queue_free()
	_tool_windows.clear()
	_editor_base_control = null
	_editor_context = null
	_dock_records.clear()


## 设置由组合入口收集到的标准库页面记录。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param standard_dock_records: 标准库页面记录。
## [br]
## @schema standard_dock_records: Array of Dictionary dock page records.
func set_standard_dock_records(standard_dock_records: Array[Dictionary]) -> void:
	_standard_dock_records = _copy_records(standard_dock_records)


## 显示 GF 编辑器工作区。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
func show_workspace() -> void:
	if _ensure_workspace_window() and _workspace_window.has_method("popup_workspace"):
		_workspace_window.call("popup_workspace")
		_PREFERENCES_SCRIPT.set_value("has_opened", true)


## 提供当前代的原生菜单与动作。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @return: 当前插件拥有的入口适配器。
func get_entry_points() -> _ENTRY_POINTS:
	return _entries


## 获取当前工作区窗口。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @return 工作区窗口；未安装时返回 null。
func get_workspace_window() -> Window:
	return _workspace_window


## 查询已经打开的工具宿主，查询时不会创建窗口。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param path: 视图的完整贡献路径。
## [br]
## @return: 独立窗口或隐藏的接收器宿主；尚未创建时为空。
func get_tool_window(path: String) -> Window:
	return _tool_windows.get(path)


## 按已登记路径打开页面；工具间的交接只经过此宿主入口。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param page_path: 当前贡献集合中页面脚本的完整 res:// 路径。
## [br]
## @return: 已打开页面的实际内容控件；路径未登记、加载失败或导航期间失效时返回 null。
func open_workspace_page(page_path: String) -> Control:
	for record: Dictionary in _dock_records:
		if str(record.get("path", "")) != page_path:
			continue
		if record.get("presentation") in ["window", "receiver"]:
			return _open_tool_window(record)
		show_workspace()
		if not is_instance_valid(_workspace_window):
			return null
		var workspace: Control = _workspace_window.get_workspace()
		var page_id: String = str(record.get("source_id", page_path))
		var value: Variant = workspace.call("open_page", page_id)
		if value is Control:
			var page: Control = value
			return page
	return null


# --- 私有/辅助方法 ---

## 深复制标准记录并追加内置 GF Extensions 管理页。
## [br]
## @api private
func _collect_core_dock_records() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for record: Dictionary in _standard_dock_records:
		var presented: Dictionary = GFEditorText.present_record(record)
		presented["localized_label"] = str(record.get("label", "")).begins_with("@gf:")
		records.append(presented)
	records.append(
		{
			"source_id": "gf.kernel.home",
			"path": "res://addons/gf/kernel/editor/workspace/gf_workspace_home.gd",
			"label": GFEditorText.text("editor.plugin_dock_tools.gf_home"),
			"short_label": GFEditorText.text("editor.plugin_dock_tools.home"),
			"order": -100,
		}
	)
	records.append(
		{
			"source_id": "gf.kernel.extensions",
			"path": EXTENSION_MANAGER_DOCK_SCRIPT_PATH,
			"label": GFEditorText.text("editor.plugin_dock_tools.gf_extensions"),
			"short_label": GFEditorText.text("editor.common.extension"),
			"order": 80,
		}
	)
	return records


## 没有专用任务声明的旧页面继续提供通用打开入口。
## [br]
## @api private
func _append_page_tasks(tasks: Array[Dictionary]) -> void:
	var described_paths: Dictionary = {}
	var by_id: Dictionary[String, Dictionary] = {}
	for task: Dictionary in tasks:
		described_paths[str(task.get("page_path", ""))] = true
		by_id[str(task.get("source_id", ""))] = task
	for page: Dictionary in _dock_records:
		var path: String = str(page.get("path", ""))
		var source_id: String = str(page.get("source_id", path))
		var open_id: String = source_id + ".open"
		if by_id.has(open_id) and by_id[open_id].get("page_path") == path:
			by_id[open_id]["legacy_source_id"] = source_id + ":open"
		if (
			described_paths.has(path)
			or source_id == "gf.kernel.home"
			or page.get("presentation", "workspace") != "workspace"
		):
			continue
		tasks.append(
			{
				"source_id": "%s:open" % source_id,
				"group": "@gf:editor.plugin_dock_tools.tool_page",
				"description": "@gf:editor.plugin_dock_tools.open_this_page_to_view_its_status_and",
				"keywords": [],
				"page_path": path,
				"action_id": "",
			}
		)


## 合并核心页与启用扩展页，按规范化路径去重并按稳定比较器排序。
## [br]
## @api private
func _collect_dock_records() -> Array[Dictionary]:
	var records: Array[Dictionary] = _collect_core_dock_records()
	records.append_array(_collect_enabled_extension_dock_records())
	records = _deduplicate_dock_records(records)
	records.sort_custom(_sort_dock_records)
	return records


## 内置包的可见名称从该包的目录查询；外部工具的自定义名称按原值显示。
## [br]
## @api private
func _extension_text(record: Dictionary, field: String) -> String:
	var value: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, field)
	if value.begins_with("@gf:"):
		return GFEditorText.display(value)
	var owner: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "extension_id").trim_prefix("gf.")
	var path: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "path")
	if path.begins_with(GFExtensionCatalog.EXTENSIONS_PATH.path_join(owner) + "/"):
		return GFEditorText.report(owner, value)
	return value


## 深复制 Dock 字典数组中的每条记录。
## [br]
## @api private
func _copy_records(source: Array[Dictionary]) -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for record: Dictionary in source:
		records.append(record.duplicate(true))
	return records


## 去除空路径和重复路径，首次出现的记录保留，并将其 path 写为去空白形式。
## [br]
## @api private
func _deduplicate_dock_records(source: Array[Dictionary]) -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	var used_paths: Dictionary = {}
	for record: Dictionary in source:
		var path: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			record,
			"path",
			""
		).strip_edges()
		if path.is_empty() or used_paths.has(path):
			continue
		used_paths[path] = true
		var copied_record: Dictionary = record.duplicate(true)
		copied_record["path"] = path
		records.append(copied_record)
	return records


## 从启用扩展贡献读取 Dock 路径，按路径去重并生成 label、short_label 与 order 记录。
## 同一扩展贡献多个 Dock 时，显示标签会从脚本文件名派生区分后缀。
## [br]
## @api private
func _collect_enabled_extension_dock_records() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	var used_paths: Dictionary = {}
	var contribution_records: Array[Dictionary] = GFExtensionSettingsBase.get_enabled_editor_contribution_records("editor_dock_paths")
	var windows: Array[Dictionary] = GFExtensionSettingsBase.get_enabled_editor_contribution_records("editor_window_paths")
	for window: Dictionary in windows:
		var item: Dictionary = window.duplicate()
		item["presentation"] = "window"
		contribution_records.append(item)
	var receivers: Array[Dictionary] = GFExtensionSettingsBase.get_enabled_editor_contribution_records("editor_receiver_paths")
	for receiver: Dictionary in receivers:
		var item: Dictionary = receiver.duplicate()
		item["presentation"] = "receiver"
		contribution_records.append(item)
	var dock_counts_by_extension: Dictionary = {}
	for contribution_record: Dictionary in contribution_records:
		var extension_id: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "extension_id")
		if extension_id.is_empty():
			continue
		dock_counts_by_extension[extension_id] = (_GF_VARIANT_ACCESS_SCRIPT.get_option_int(dock_counts_by_extension, extension_id) + 1)
	for contribution_record: Dictionary in contribution_records:
		var normalized_path: String = (_GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "path").strip_edges())
		if normalized_path.is_empty() or used_paths.has(normalized_path):
			continue
		var extension_id: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "extension_id")
		used_paths[normalized_path] = true
		records.append(
			{
				"source_id": "%s:%s"
				% [extension_id, normalized_path],
				"path": normalized_path,
				"presentation": contribution_record.get("presentation", "workspace"),
				"owner_package_id": extension_id,
				"label": _get_extension_dock_label(
					contribution_record,
					normalized_path,
					_GF_VARIANT_ACCESS_SCRIPT.get_option_int(dock_counts_by_extension, extension_id)
				),
				"short_label": _get_extension_short_label(contribution_record),
				"localized_label": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "display_name").begins_with("@gf:"),
				"order": _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
					contribution_record,
					"editor_dock_order",
					1000
				),
			}
		)
	return records


## 只将显式常驻页面交给工作区。
## [br]
## @api private
func _workspace_records() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for record: Dictionary in _dock_records:
		if record.get("presentation", "workspace") == "workspace":
			records.append(record)
	return records


## 打开工具自己的窗口，并让原有页面宿主管理编辑上下文与草稿。
## [br]
## @api private
func _open_tool_window(record: Dictionary) -> Control:
	var path: String = str(record["path"])
	var window: GFEditorWorkspaceWindowBase = _tool_windows.get(path)
	if not is_instance_valid(window):
		if not is_instance_valid(_editor_base_control):
			return null
		window = GFEditorWorkspaceWindowBase.new(str(record["label"]))
		_tool_windows[path] = window
		_editor_base_control.add_child(window)
		window.setup(
			[record],
			_editor_context
		)
	if not is_instance_valid(window) or window.is_queued_for_deletion():
		return null
	if record.get("presentation") != "receiver":
		window.popup_workspace()
	var result: Variant = window.get_workspace().call(
		"open_page",
		str(record.get("source_id", path))
	)
	return result if result is Control else null


## 撤销停用工具的上下文；原宿主按页面身份保留未保存的只读草稿。
## [br]
## @api private
func _refresh_tool_windows() -> void:
	var available: Dictionary = {}
	for record: Dictionary in _dock_records:
		if record.get("presentation") in ["window", "receiver"]:
			available[record["path"]] = record
	for path: String in _tool_windows.keys():
		var window: GFEditorWorkspaceWindowBase = _tool_windows[path]
		if available.has(path):
			var record: Dictionary = available[path]
			window.title = str(record["label"])
			window.setup(
				[record],
				_editor_context
			)
		else:
			window.setup([], null)
			if str(window.get_workspace().call("get_selected_page_id")).is_empty():
				var _removed: bool = _tool_windows.erase(path)
				window.queue_free()


## 已有有效窗口时复用；否则必要时重收集页面记录并创建窗口。
## [br]
## @api private
func _ensure_workspace_window() -> bool:
	if is_instance_valid(_workspace_window):
		return true
	if _dock_records.is_empty():
		_dock_records = _collect_dock_records()
	return _add_workspace_window(_workspace_records())


## 父级控件有效时创建窗口、先注入页面与上下文，再加入编辑器控件树。
## 父级无效时不创建并返回 false。
## [br]
## @api private
func _add_workspace_window(records: Array[Dictionary]) -> bool:
	if not is_instance_valid(_editor_base_control):
		return false

	_workspace_window = GFEditorWorkspaceWindowBase.new()
	_workspace_window.setup(records, _editor_context)
	_editor_base_control.add_child(_workspace_window)
	return true


## 优先用扩展 display_name，否则用 extension_id；多 Dock 时追加由路径文件名整理出的后缀。
## [br]
## @api private
func _get_extension_dock_label(
	contribution_record: Dictionary,
	dock_path: String,
	dock_count: int
) -> String:
	var extension_name: String = _extension_text(contribution_record, "display_name")
	if extension_name.is_empty():
		extension_name = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "extension_id")
	if dock_count <= 1:
		return extension_name

	var script_label: String = dock_path.get_file().get_basename()
	if script_label.begins_with("gf_"):
		script_label = script_label.substr(3)
	if script_label.ends_with("_dock"):
		script_label = script_label.substr(
			0,
			script_label.length() - 5
		)
	if script_label.is_empty():
		return extension_name
	script_label = script_label.to_pascal_case()
	if extension_name.ends_with(script_label):
		return extension_name
	return (
		"%s %s"
		% [extension_name, script_label]
	)


## 优先返回 editor_dock_short_label，否则取扩展显示名或 ID 并移除 `GF ` 前缀。
## [br]
## @api private
func _get_extension_short_label(contribution_record: Dictionary) -> String:
	var short_label: String = _extension_text(contribution_record, "editor_dock_short_label")
	if not short_label.is_empty():
		return short_label

	var extension_name: String = _extension_text(contribution_record, "display_name")
	if extension_name.is_empty():
		extension_name = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(contribution_record, "extension_id")
	if extension_name.begins_with("GF "):
		extension_name = extension_name.substr(3)
	return extension_name


## 先按 order，再按 label，最后按 path 进行升序比较。
## [br]
## @api private
func _sort_dock_records(left: Dictionary, right: Dictionary) -> bool:
	var left_order: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		left,
		"order",
		1000
	)
	var right_order: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		right,
		"order",
		1000
	)
	if left_order != right_order:
		return left_order < right_order

	var left_label: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		left,
		"label",
		""
	)
	var right_label: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		right,
		"label",
		""
	)
	if left_label != right_label:
		return left_label < right_label
	return (
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			left,
			"path",
			""
		)
		< _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			right,
			"path",
			""
		)
	)
