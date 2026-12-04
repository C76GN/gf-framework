@tool
# 在菜单查询与打开操作之间共享根脚本身份判断。只读索引、资源和脚本声明。
extends RefCounted


# --- 常量 ---

## 从纯内核读取报告中的类型化字段。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## Godot 二进制资源的只读根属性索引。
## [br]
## @api private
const _BINARY = preload("res://addons/gf/kernel/editor/workspace/gf_binary_resource_script.gd")

## 单个嵌入脚本或顶层类声明的读取上限。
## [br]
## @api private
const _MAX_SCRIPT_BYTES: int = 1024 * 1024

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

## 跳过字符串与注释，只接受 GDScript 顶层的 extends 声明。
## [br]
## @api private
static var _base: RegEx = RegEx.create_from_string(r"""(?m)^(?:class_name\h+\w+\h+)?extends\h+(?:"((?:\\.|[^"\\])*+)"|'((?:\\.|[^'\\])*+)'|(\w+))((?:\.\w+)*)\h*(?:#[^\n]*)?\r?$|(?s:"{3}(?:\\.|(?!"{3})[^\\])*+(?:"{3}|\z)|'{3}(?:\\.|(?!'{3})[^\\])*+(?:'{3}|\z))|"(?:\\.|[^"\\\n])*+"?|'(?:\\.|[^'\\\n])*+'?|#[^\n]*""")

## 跳过字符串与注释，读取当前作用域中的内部类声明。
## [br]
## @api private
static var _inner: RegEx = RegEx.create_from_string(r"""(?m)^class\h+(\w+)(?:\h+extends\h+([^\n]+?))?\h*:\h*(?:#[^\n]*)?\r?$|(?s:"{3}(?:\\.|(?!"{3})[^\\])*+(?:"{3}|\z)|'{3}(?:\\.|(?!'{3})[^\\])*+(?:'{3}|\z))|"(?:\\.|[^"\\\n])*+"?|'(?:\\.|[^'\\\n])*+'?|#[^\n]*""")

## 类体结束于下一条顶格声明，跨行字符串里的顶格字符仍属于类体。
## [br]
## @api private
static var _scope_end: RegEx = RegEx.create_from_string(r"""(?s:"{3}(?:\\.|(?!"{3})[^\\])*+(?:"{3}|\z)|'{3}(?:\\.|(?!'{3})[^\\])*+(?:'{3}|\z))|"(?:\\.|[^"\\\n])*+"?|'(?:\\.|[^'\\\n])*+'?|#[^\n]*|(?m:^([^ \t\r\n#]))""")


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
	var visited: Dictionary = {}
	while not descriptor.is_empty() and visited.size() < 64:
		var members: String = str(descriptor.get("members", ""))
		var source: String = str(descriptor.get("source", ""))
		if not descriptor.has("source"):
			path = _script_path(descriptor, path)
			var identity: String = path + "::" + members
			if path.is_empty() or visited.has(identity):
				return false
			if (
				members.is_empty()
				and names.has(path)
				and names[path] in classes
			):
				return true
			if path.get_extension().to_lower() != "gd":
				return false
			visited[identity] = true
			var script_file: FileAccess = FileAccess.open(path, FileAccess.READ)
			if script_file == null:
				return false
			source = script_file.get_buffer(
				mini(
					_MAX_SCRIPT_BYTES,
					script_file.get_length()
				)
			).get_string_from_utf8()
		if not members.is_empty():
			source = _inner_source(source, members)
		descriptor = _declared_base(source)
		if descriptor.has("class"):
			var base: String = str(descriptor["class"])
			if str(descriptor.get("members", "")).is_empty() and base in classes:
				return true
			if not paths.has(base):
				return false
			descriptor["path"] = paths[base]
	return false


# --- 私有/辅助方法 ---

## 解析索引可用的 UID，否则按拥有该声明的文件解析路径。
## [br]
## @api private
static func _script_path(descriptor: Dictionary, owner_path: String) -> String:
	var uid: int = _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
		descriptor,
		"uid",
		ResourceUID.INVALID_ID
	)
	var path: String = str(descriptor.get("path", ""))
	if path.begins_with("uid://"):
		uid = ResourceUID.text_to_id(path)
	if uid != ResourceUID.INVALID_ID and ResourceUID.has_id(uid):
		path = ResourceUID.get_id_path(uid)
	if path.is_relative_path() and not path.is_empty():
		path = owner_path.get_base_dir().path_join(path)
	path = path.simplify_path()
	return path if path.begins_with("res://") or path.begins_with("user://") else ""


## 只取顶层继承目标。引号路径继续由调用方按当前脚本目录解析。
## [br]
## @api private
static func _declared_base(source: String) -> Dictionary:
	var cursor: int = 0
	while cursor < source.length():
		var token: RegExMatch = _base.search(source, cursor)
		if token == null:
			break
		if token.get_start(3) >= 0:
			return { "class": token.get_string(3), "members": token.get_string(4) }
		for group: int in [1, 2]:
			if token.get_start(group) >= 0:
				return { "path": token.get_string(group).c_unescape(), "members": token.get_string(4) }
		cursor = token.get_end()
	return {}


## 仅在具名内部类的词法作用域内解析其继承声明。
## [br]
## @api private
static func _inner_source(source: String, members: String) -> String:
	for member: String in members.split(".", false):
		var header: RegExMatch = _inner.search(source)
		while header != null and header.get_string(1) != member:
			header = _inner.search(
				source,
				header.get_end()
			)
		if header == null:
			return ""
		var start: int = header.get_end()
		var boundary: RegExMatch = _scope_end.search(source, start)
		while boundary != null and boundary.get_start(1) < 0:
			boundary = _scope_end.search(
				source,
				boundary.get_end()
			)
		var end: int = boundary.get_start() if boundary != null else source.length()
		source = source.substr(
			start,
			end - start
		).dedent()
		if not header.get_string(2).is_empty():
			source = "extends " + header.get_string(2) + "\n" + source
	return source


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
		if reading_source:
			if source.length() > _MAX_SCRIPT_BYTES:
				source = ""
				reading_source = false
			elif not in_string:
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
