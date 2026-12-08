@tool

# 把原生菜单打开时的目标交给当前代的工具宿主。
extends EditorContextMenuPlugin


# --- 私有变量 ---

## 已登记的菜单位置。
## [br]
## @api private
var _placement: String = ""

## 随插件刷新撤销的宿主。
## [br]
## @api private
var _host: RefCounted = null


# --- Godot 生命周期方法 ---

func _init(placement: String, host: RefCounted) -> void:
	_placement = placement
	_host = host


# --- Godot 回调方法 ---

func _popup_menu(paths: PackedStringArray) -> void:
	if _host == null or paths.is_empty():
		return
	var root: Node = EditorInterface.get_edited_scene_root() if _placement == "scene_tree" else null
	var scene_id: int = root.get_instance_id() if root != null else 0
	var records: Array = _host.call(
		"entries_at",
		_placement,
		paths
	)
	var labels: Dictionary[String, int] = {}
	for record: Dictionary in records:
		var label: String = str(record["title"])
		var count: int = labels.get(label, 0)
		labels[label] = count + 1
	for record: Dictionary in records:
		var label: String = str(record["title"])
		var id: String = str(record["action_id"])
		if labels[label] > 1:
			label = (
				"%s (%s)"
				% [label, id]
			)
		add_context_menu_item(
			label,
			_on_item_pressed.bind(
				id,
				paths.duplicate(),
				scene_id
			)
		)


# --- 框架内部方法 ---

## 清除原生弹出菜单仍可能持有的回调目标。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
func revoke() -> void:
	_host = null


# --- 信号处理函数 ---

## 使用右键当时的目标，菜单激活后可能已经切换编辑场景。
## [br]
## @api private
func _on_item_pressed(
	_selection: Variant,
	id: String,
	paths: PackedStringArray,
	scene_id: int
) -> void:
	if _placement == "scene_tree":
		var root: Node = EditorInterface.get_edited_scene_root()
		if root == null or root.get_instance_id() != scene_id:
			return
	if _host != null:
		var _result: Variant = _host.call(
			"activate_entry",
			_placement,
			id,
			paths
		)
