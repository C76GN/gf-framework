@tool

# GF 插件工具菜单管理辅助。
extends RefCounted


# --- 常量 ---

## 菜单记录字段的类型化读取辅助脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")


# --- 私有变量 ---

## 当前创建并交给 EditorPlugin 注册的 GF PopupMenu。
## [br]
## @api private
var _menu: PopupMenu

## 本代从工具清单创建的菜单分组。
## [br]
## @api private
var _tool_groups: Array[PopupMenu] = []


# --- 公共方法 ---

## 创建并注册 GF 工具菜单。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param plugin: 当前 EditorPlugin 实例。
## [br]
## @param handler: 处理菜单 ID 的回调。
## [br]
## @param menu_entries: 菜单项记录列表。
## [br]
## @schema menu_entries: Array of Dictionary entries with label, id, optional section caption and stable section_id.
func setup(
	plugin: EditorPlugin,
	handler: Callable,
	menu_entries: Array = []
) -> void:
	if plugin == null:
		return
	cleanup(plugin)
	_menu = PopupMenu.new()
	_menu.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var _connected: int = _menu.id_pressed.connect(handler)
	_populate_menu(menu_entries)
	plugin.add_tool_submenu_item("GF", _menu)


## 移除并释放 GF 工具菜单。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param plugin: 当前 EditorPlugin 实例。
func cleanup(plugin: EditorPlugin) -> void:
	if plugin != null:
		plugin.remove_tool_menu_item("GF")
	if is_instance_valid(_menu):
		_menu.queue_free()
	_menu = null
	_tool_groups.clear()


## 在 GF 工具菜单下安装仅含可用动作的项目、资源和诊断分组。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param entries: 当前代已配置的原生动作入口。
func install_tool_entries(entries: RefCounted) -> void:
	if not is_instance_valid(_menu):
		return
	for index: int in range(
		_menu.item_count - 1,
		-1,
		-1
	):
		if _menu.get_item_metadata(index) == &"gf_tool_group":
			_menu.remove_item(index)
	for old_group: PopupMenu in _tool_groups:
		if is_instance_valid(old_group):
			old_group.queue_free()
	_tool_groups.clear()
	for placement: String in [
		"project_menu",
		"resources_menu",
		"debug_menu",
	]:
		var records: Array = entries.call("entries_at", placement)
		if records.is_empty():
			continue
		var submenu: PopupMenu = PopupMenu.new()
		submenu.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		for record: Dictionary in records:
			submenu.add_item(str(record["title"]))
			submenu.set_item_metadata(
				submenu.item_count - 1,
				record["action_id"]
			)
		var _connected: Error = submenu.index_pressed.connect(
			_on_tool_index_pressed.bind(
				submenu,
				placement,
				entries
			)
		) as Error
		_menu.add_submenu_node_item(
			GFEditorText.text("editor.tool_map." + placement),
			submenu
		)
		_menu.set_item_metadata(
			_menu.item_count - 1,
			&"gf_tool_group"
		)
		_tool_groups.append(submenu)


# --- 私有/辅助方法 ---

## 跳过非字典、空标签和负 ID 项；按 section 变化插入分隔线后添加有效菜单项。
## 空 section 使用“工具”作为分组标题。
## [br]
## @api private
func _populate_menu(menu_entries: Array) -> void:
	var current_section: String = ""
	for entry_variant: Variant in menu_entries:
		if not (entry_variant is Dictionary):
			continue
		var entry: Dictionary = entry_variant
		var label: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "label").strip_edges()
		var id: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
			entry,
			"id",
			-1
		)
		if label.is_empty() or id < 0:
			continue

		var section: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(entry, "section").strip_edges()
		if section.is_empty():
			section = GFEditorText.text("editor.common.tools")
		var section_id: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			entry,
			"section_id",
			section
		)
		if section_id.is_empty():
			section_id = "@gf:editor.common.tools"
		if section_id != current_section:
			_menu.add_separator(section)
			current_section = section_id

		_menu.add_item(label, id)


# --- 信号处理函数 ---

## 用稳定动作 ID 执行分组菜单项，重名和语言变化不影响目标。
## [br]
## @api private
func _on_tool_index_pressed(
	index: int,
	submenu: PopupMenu,
	placement: String,
	entries: RefCounted
) -> void:
	var _result: Variant = entries.call(
		"activate_entry",
		placement,
		str(submenu.get_item_metadata(index))
	)
