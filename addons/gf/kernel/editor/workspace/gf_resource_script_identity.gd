@tool
# 在菜单查询与打开操作之间共享根脚本身份判断。只读索引、资源和脚本声明。
extends RefCounted


# --- 常量 ---

## 一次查询中解析命名类和脚本的词法继承关系。
## [br]
## @api private
const _HIERARCHY = preload("res://addons/gf/kernel/editor/workspace/gf_gdscript_resource_hierarchy.gd")

## Godot 二进制资源的只读根属性索引。
## [br]
## @api private
const _BINARY = preload("res://addons/gf/kernel/editor/workspace/gf_binary_resource_script.gd")

## Godot 文本资源的只读根属性索引。
## [br]
## @api private
const _TEXT = preload("res://addons/gf/kernel/editor/workspace/gf_text_resource_script.gd")


# --- 框架内部方法 ---

## 判断脚本类、其名义子类或原生资源类型是否满足动作声明。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param path: 选择的资源路径。
## [br]
## @param indexed_type: 编辑器索引已确认的资源类型。
## [br]
## @param classes: 允许的类名。
## [br]
## @schema classes: Array of native or registered script class names.
## [br]
## @return 实际根脚本或已确认原生类型符合要求时为 true。
static func matches(
	path: String,
	indexed_type: String,
	classes: Array
) -> bool:
	if indexed_type in classes:
		return true
	for wanted: String in classes:
		if (
			ClassDB.class_exists(indexed_type)
			and ClassDB.class_exists(wanted)
			and ClassDB.is_parent_class(indexed_type, wanted)
		):
			return true
	var paths: Dictionary[String, String] = {}
	var names: Dictionary[String, String] = {}
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		var script_path: String = str(entry["path"])
		var type_name: String = str(entry["class"])
		paths[type_name] = script_path
		names[script_path] = type_name
	var descriptor: Dictionary = {}
	if paths.has(indexed_type):
		descriptor = { "path": paths[indexed_type] }
	else:
		var file: FileAccess = FileAccess.open(path, FileAccess.READ)
		if file == null:
			return false
		match path.get_extension().to_lower():
			"tres":
				descriptor = _TEXT.new().read_script(file)
			"res":
				descriptor = _BINARY.new().read_script(file)
			_:
				return false
	if descriptor.is_empty():
		return false
	return _HIERARCHY.new(paths, names).matches(
		path,
		descriptor,
		classes
	)
