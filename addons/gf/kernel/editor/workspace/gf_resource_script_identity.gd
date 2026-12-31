@tool
# 在菜单查询与打开操作之间共享根脚本身份判断。只读索引、资源和脚本声明。
extends RefCounted


# --- 枚举 ---

## 被动查询可提供的根资源类型证据。
## [br]
## @api framework_internal
enum MatchResult {
	## 已确认原生类型或脚本继承链满足要求。
	MATCH,
	## 已确认根类型不满足要求。
	MISMATCH,
	## 当前索引、支持的声明语法或读取预算无法确认。
	UNKNOWN,
}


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
const _TEXT = preload("res://addons/gf/kernel/core/gf_resource_text_reader.gd")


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
## @return 类型匹配、不匹配或无法静态确认。
static func classify(
	path: String,
	indexed_type: String,
	classes: Array
) -> MatchResult:
	if _matches_class(indexed_type, classes):
		return MatchResult.MATCH
	var paths: Dictionary[String, String] = {}
	var hierarchy: _HIERARCHY = _create_hierarchy(paths)
	var descriptor: Dictionary = {}
	if paths.has(indexed_type):
		descriptor = { "path": paths[indexed_type] }
	else:
		descriptor = read_root_script(path)
	if descriptor.is_empty():
		return MatchResult.UNKNOWN
	var resolved: String
	if descriptor.has("native_type"):
		resolved = descriptor["native_type"]
		if not ClassDB.class_exists(resolved):
			return MatchResult.UNKNOWN
	else:
		resolved = hierarchy.resolve_class(
			path,
			descriptor,
			classes
		)
	if resolved.is_empty():
		return MatchResult.UNKNOWN
	return MatchResult.MATCH if _matches_class(resolved, classes) else MatchResult.MISMATCH


## 检查每个外部脚本声明的直接父类。内嵌脚本由调用方按当前主资源的内容核验。
## [br]
## @api framework_internal
## [br]
## @param chain: 从实际挂载脚本到基类的继承链。
## [br]
## @schema chain: Array[Script]
## [br]
## @return 所有外部声明都与已编译的继承关系相符时返回 true。
static func matches_compiled_chain(chain: Array[Script]) -> bool:
	var hierarchy: _HIERARCHY = _create_hierarchy({})
	for current: Script in chain:
		if current.is_built_in():
			continue
		if not current is GDScript:
			return false
		var compiled: GDScript = current
		if not hierarchy.matches_compiled_type(compiled):
			return false
	return not chain.is_empty()


## 只读根资源的脚本声明，区分未挂载脚本与挂载失败。沿用文本和二进制读取器的预算。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param path: 主资源路径。
## [br]
## @return 根脚本描述，无法确认时返回空字典。
## [br]
## @schema return: 外部脚本含 path 和可选的 uid，内嵌脚本含 source，明确无脚本时含 native_type。
static func read_root_script(path: String) -> Dictionary:
	# 场景中的脚本属于节点。查询 PackedScene 本身无需读取节点或子资源。
	if path.get_extension().to_lower() in ["tscn", "scn"]:
		return { "native_type": "PackedScene" } if ResourceLoader.get_resource_type(path) == "PackedScene" else {}
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	match path.get_extension().to_lower():
		"tres":
			return _TEXT.new().read_script(file)
		"res":
			return _BINARY.new().read_script(file)
	return {}


## 返回完整继承链的原生基类，同时收集外部脚本的类型和来源。无法独立证明时返回空字符串。
## [br]
## @api framework_internal
## [br]
## @param path: 声明拥有者的文件路径。
## [br]
## @param descriptor: 根脚本声明，外部引用或内嵌源码。
## [br]
## @schema descriptor: Dictionary with path and optional uid, or source for an embedded script.
## [br]
## @param sources: 本次核验的脚本源码摘要。
## [br]
## @schema sources: Dictionary of script path to source hash.
## [br]
## @param bindings: 本次使用的 UID 绑定。
## [br]
## @schema bindings: Dictionary of UID to resolved path.
## [br]
## @param types: 直接继承关系。
## [br]
## @schema types: Dictionary of script path to registered name, native class and parent path.
## [br]
## @return 原生基类，声明不完整时返回空字符串。
static func describe_script(
	path: String,
	descriptor: Dictionary,
	sources: Dictionary[String, String],
	bindings: Dictionary[int, String],
	types: Dictionary[String, PackedStringArray]
) -> String:
	return _create_hierarchy({}).describe(
		path,
		descriptor,
		sources,
		bindings,
		types
	)


# --- 私有/辅助方法 ---

## 只索引项目已注册的类，按需读取实际继承链。
## [br]
## @api private
static func _create_hierarchy(paths: Dictionary[String, String]) -> _HIERARCHY:
	var names: Dictionary[String, String] = {}
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		var script_path: String = str(entry["path"])
		var type_name: String = str(entry["class"])
		paths[type_name] = script_path
		names[script_path] = type_name
	return _HIERARCHY.new(paths, names)


## 注册脚本名按身份匹配，原生类型同时检查 ClassDB 的父类。
## [br]
## @api private
static func _matches_class(type_name: String, classes: Array) -> bool:
	if type_name in classes:
		return true
	if ClassDB.class_exists(type_name):
		for wanted: String in classes:
			if ClassDB.class_exists(wanted) and ClassDB.is_parent_class(type_name, wanted):
				return true
	return false
