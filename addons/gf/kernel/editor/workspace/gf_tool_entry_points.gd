@tool

# 把同一套工具动作映射到 Godot 正式提供的菜单和 3D 编辑器工具栏。
extends RefCounted


# --- 常量 ---

## 复用资源和任务的现有执行入口。
## [br]
## @api private
const _HOST = preload("res://addons/gf/kernel/editor/workspace/gf_workspace_task_host.gd")

## 原生上下文菜单适配器。
## [br]
## @api private
const _MENU = preload("res://addons/gf/kernel/editor/workspace/gf_tool_context_menu.gd")


# --- 私有变量 ---

## 本代工具动作的实际宿主。
## [br]
## @api private
var _host: _HOST = null

## 当前插件拥有的菜单实例。
## [br]
## @api private
var _menus: Array[_MENU] = []

## 当前插件拥有的视口按钮。
## [br]
## @api private
var _buttons: Array[Button] = []

## 将执行失败展示在当前编辑器。
## [br]
## @api private
var _plugin: EditorPlugin = null


# --- 框架内部方法 ---

## 为当前代动作安装入口，安装前先解除旧回调。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param plugin: 安装入口的编辑器插件。
## [br]
## @param host: 已配置的任务宿主。
func setup(plugin: EditorPlugin, host: _HOST) -> void:
	clear()
	_plugin = plugin
	_host = host
	var slots: Dictionary[String, EditorContextMenuPlugin.ContextMenuSlot] = {
		"filesystem": EditorContextMenuPlugin.CONTEXT_SLOT_FILESYSTEM,
		"scene_tabs": EditorContextMenuPlugin.CONTEXT_SLOT_SCENE_TABS,
		"scene_tree": EditorContextMenuPlugin.CONTEXT_SLOT_SCENE_TREE,
	}
	for placement: String in slots:
		var menu: _MENU = _MENU.new(placement, self)
		_menus.append(menu)
		plugin.add_context_menu_plugin(
			slots[placement],
			menu
		)
	for entry: Dictionary in entries_at("spatial_toolbar"):
		var button: Button = Button.new()
		button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		button.text = str(entry["title"])
		var _connected: Error = button.pressed.connect(
			activate_entry.bind(
				"spatial_toolbar",
				str(entry["action_id"])
			)
		) as Error
		plugin.add_control_to_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, button)
		_buttons.append(button)


## 撤销已安装的回调和控件。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
func clear() -> void:
	_host = null
	for menu: _MENU in _menus:
		menu.revoke()
		if is_instance_valid(_plugin):
			_plugin.remove_context_menu_plugin(menu)
	_menus.clear()
	for button: Button in _buttons:
		if is_instance_valid(button):
			if is_instance_valid(_plugin):
				_plugin.remove_control_from_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, button)
			button.queue_free()
	_buttons.clear()
	_plugin = null


## 查询适用于该位置和显式选择的可执行动作。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param placement: 已公布的入口位置。
## [br]
## @param paths: 弹出菜单时的资源选择路径。
## [br]
## @return: 仅包含当前可用的动作。
## [br]
## @schema return: Array[Dictionary]，每项包含 action_id 和已翻译的 title。
func entries_at(placement: String, paths: PackedStringArray = []) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if _host == null:
		return result
	if placement in [
		"filesystem",
		"scene_tabs",
		"asset_browser",
	]:
		for record: Dictionary in _host.get_resource_actions(paths, placement):
			if record["available"]:
				result.append(record)
	else:
		for record: Dictionary in _host.get_workspace_tasks():
			var placements: Array = record.get("placements", [])
			if record["available"] and placements.has(placement):
				result.append({ "action_id": record["source_id"], "title": record["title"] })
	return result


## 从已呈现的入口执行，并在目标被移除时给出当前原因。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param placement: 触发操作的入口。
## [br]
## @param id: 该入口持有的完整稳定动作 ID。
## [br]
## @param paths: 当时的选择路径。
func activate_entry(
	placement: String,
	id: String,
	paths: PackedStringArray = []
) -> void:
	if _host == null:
		return
	var report: Dictionary
	if placement in [
		"filesystem",
		"scene_tabs",
		"asset_browser",
	]:
		report = _host.request_resource_action(id, paths)
	else:
		report = _host.request_workspace_task(id)
	if report.get("ok", false) != true and is_instance_valid(_plugin):
		var dialog: AcceptDialog = AcceptDialog.new()
		dialog.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		dialog.dialog_text = str(report.get("message", ""))
		dialog.title = GFEditorText.text("editor.tool_map.action_unavailable")
		EditorInterface.get_base_control().add_child(dialog)
		var _closed: Error = dialog.visibility_changed.connect(
			func() -> void:
				if not dialog.visible:
					dialog.queue_free()
		) as Error
		dialog.popup_centered()
