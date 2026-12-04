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

## 菜单同步检查的文本资源前缀上限，字节预算独立于磁盘文件长度。
## [br]
## @api private
const _MAX_TEXT_BYTES: int = 2 * 1024 * 1024


# --- 私有变量 ---

## 读取完整属性的双引号值，允许属性顺序变化。
## [br]
## @api private
static var _attribute: RegEx = RegEx.create_from_string(r'(\w+)\s*=\s*"((?:\\.|[^"\\])*+)"')

## 识别根 script 的三种资源引用。
## [br]
## @api private
static var _binding: RegEx = RegEx.create_from_string(r'^\s*script\s*=\s*(ExtResource|SubResource|Resource)\s*\(\s*"((?:\\.|[^"\\])*+)"\s*\)\s*(?:[;#].*)?$')

## 扫描引号、转义与注释，跨行字符串中的伪 section 不属于资源结构。
## [br]
## @api private
static var _quotes: RegEx = RegEx.create_from_string(r'\\.|[";#]')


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
				descriptor = _text_script(file)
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


# --- 私有/辅助方法 ---

## 在实际的根 section 中定位 script，忽略其他属性提到的脚本。
## [br]
## @api private
static func _text_script(file: FileAccess) -> Dictionary:
	var length: int = file.get_length()
	var bytes: PackedByteArray = file.get_buffer(mini(length, _MAX_TEXT_BYTES))
	var end: int = bytes.find(10)
	if end < 0:
		return {}
	var header: String = bytes.slice(0, end).get_string_from_utf8().strip_edges().trim_prefix("\uFEFF")
	var cursor: int = end + 1
	if not header.begins_with("[gd_resource ") or not header.ends_with("]"):
		return {}
	var external: Dictionary = {}
	var embedded: Dictionary = {}
	var in_root: bool = false
	var in_string: bool = false
	var sub_id: String = ""
	var source: String = ""
	var reading_source: bool = false
	while cursor < bytes.size():
		end = bytes.find(10, cursor)
		if end < 0:
			if length > bytes.size():
				return {}
			end = bytes.size()
		var line: String = bytes.slice(cursor, end).get_string_from_utf8().trim_suffix("\r")
		cursor = end + 1
		var continued: bool = in_string
		for token: RegExMatch in _quotes.search_all(line):
			var mark: String = token.get_string()
			if mark == "\"":
				in_string = not in_string
			elif not in_string and mark in [";", "#"]:
				break
		if continued:
			if reading_source:
				source += "\n" + line
		else:
			line = line.strip_edges()
			if line.begins_with("[") and line.ends_with("]"):
				in_root = line == "[resource]"
				sub_id = ""
				if line.begins_with("[ext_resource ") or line.begins_with("[sub_resource "):
					var fields: Dictionary = {}
					for item: RegExMatch in _attribute.search_all(line):
						fields[item.get_string(1)] = item.get_string(2).c_unescape()
					var id: String = str(fields.get("id", ""))
					if line.begins_with("[ext_resource "):
						var uid: String = str(fields.get("uid", ""))
						external[id] = { "path": fields.get("path", ""), "uid": ResourceUID.text_to_id(uid) if uid.begins_with("uid://") else ResourceUID.INVALID_ID }
					elif fields.get("type") == "GDScript":
						sub_id = id
			elif in_root:
				var item: RegExMatch = _binding.search(line)
				if item != null:
					var id: String = item.get_string(2).c_unescape()
					match item.get_string(1):
						"Resource":
							return { "path": id }
						"ExtResource":
							var match_path: Dictionary = external.get(id, {})
							return match_path
						"SubResource":
							var match_source: Dictionary = embedded.get(id, {})
							return match_source
			elif not sub_id.is_empty() and line.get_slice("=", 0).strip_edges() == "script/source":
				source = line.substr(line.find("=") + 1).strip_edges()
				reading_source = source.begins_with("\"")
		if reading_source and not in_string:
			source = source.strip_edges()
			if source.ends_with("\""):
				embedded[sub_id] = {
					"source": source.substr(
						1,
						source.length() - 2
					).c_unescape(),
				}
			reading_source = false
	return {}
