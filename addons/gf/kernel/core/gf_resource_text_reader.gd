@tool
# 只读 Godot 文本资源和场景的段标签、根脚本引用。
extends RefCounted


# --- 常量 ---

## 同步菜单查询可完整检查的文本资源大小上限。
## [br]
## @api private
const _MAX_TEXT_BYTES: int = 2 * 1024 * 1024

## 每种容器的结束符，供快速跳过数组、字典和构造器。
## [br]
## @api private
const _CLOSING: Dictionary[String, String] = {
	"[": "]",
	"(": ")",
	"{": "}",
}


# --- 私有变量 ---

## 从上一个词元末尾继续，跳过空白及分号注释。带转义的字符串始终作为整体读取。
## [br]
## @api private
static var _lexeme: RegEx = RegEx.create_from_string(r'\G(?:\s++|;[^\n]*+)*+("(?:[^"\\]++|\\[\s\S])*+"|[\[\](){}=,:]|[^\s;"\[\](){}=,:]++|\z)')

## 跳过整个值时仅检查容器边界，字符串和注释中的括号均属于内容。
## [br]
## @api private
static var _boundary: RegEx = RegEx.create_from_string(r'"(?:[^"\\]++|\\[\s\S])*+"|;[^\n]*+|["\[\](){}]')

## 已读取的完整 UTF-8 文本。
## [br]
## @api private
var _source: String = ""

## 当前词元之后的位置。
## [br]
## @api private
var _offset: int = 0

## 当前词元，空字符串表示文件结束或无法继续解析。
## [br]
## @api private
var _token: String = ""


# --- 框架内部方法 ---

## 读取根对象的 script 引用，外部脚本返回路径与可选 UID，嵌入脚本返回源码。不据此判断资源可加载性。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param file: 当前选中的文本资源文件。
## [br]
## @return 根脚本描述，或无脚本根对象的原生类型。无法确认时返回空字典。
## [br]
## @schema return: Dictionary with path and optional uid, embedded source, or native_type for a root without a script.
func read_script(file: FileAccess) -> Dictionary:
	var length: int = file.get_length()
	if length > _MAX_TEXT_BYTES:
		return {}
	var bytes: PackedByteArray = file.get_buffer(length)
	if bytes.size() != length or file.get_length() != length:
		return {}
	var source: Variant = _decode_utf8(bytes)
	if not source is String:
		return {}
	var document_text: String = source
	return _read_document(
		document_text,
		"gd_resource",
		true
	)


## 检查场景或资源标签的边界，同时确认是否声明了外部依赖。正文属性只做词法跳读。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
## [br]
## @param source: 调用方已在扫描预算内读取的资源文本。
## [br]
## @param header: 场景使用 gd_scene，资源使用 gd_resource。
## [br]
## @return 空字典表示无法读完文档结构。
## [br]
## @schema return: Dictionary containing has_external_resources for a complete document.
func read_dependency_sections(source: String, header: String) -> Dictionary:
	return _read_document(
		source,
		header,
		false
	)


# --- 私有/辅助方法 ---

## 遍历完整文档。根脚本在同一节中可以多次赋值，最后一次决定资源类型。
## [br]
## @api private
func _read_document(
	source: String,
	header: String,
	read_root_script: bool
) -> Dictionary:
	_source = source.trim_prefix("\uFEFF")
	_offset = 0
	_advance()
	if _token != "[":
		return {}
	var document_header: Dictionary = _read_tag(read_root_script)
	if document_header.get("tag") != header:
		return {}
	var external: Dictionary = {}
	var embedded: Dictionary = {}
	var has_external_resources: bool = false
	var section: String = ""
	var script_id: String = ""
	var last_script_offset: int = -1
	while not _token.is_empty():
		if _token == "[":
			var tag: Dictionary = _read_tag(read_root_script)
			if tag.is_empty():
				return {}
			if read_root_script and not _accept_resource_tag(section, tag):
				return {}
			section = str(tag["tag"])
			var id: String = str(tag.get("id", ""))
			script_id = ""
			if section == "ext_resource":
				has_external_resources = true
				if not read_root_script:
					continue
				var uid: String = str(tag.get("uid", ""))
				var resource_uid: int = ResourceUID.text_to_id(uid) if uid.begins_with("uid://") else ResourceUID.INVALID_ID
				external[id] = { "path": tag.get("path", ""), "uid": resource_uid, }
			elif read_root_script and section == "sub_resource":
				if tag.get("type") == "GDScript":
					script_id = id
			continue
		if read_root_script and section not in ["sub_resource", "resource"]:
			return {}
		var field: Variant = _text_value()
		if field == null:
			return {}
		_advance()
		if _token != "=":
			return {}
		if (
			read_root_script
			and section == "resource"
			and field == "script"
		):
			last_script_offset = _offset
		_advance()
		if (
			not script_id.is_empty()
			and field == "script/source"
			and _token.begins_with('"')
		):
			var script_source: Variant = _text_value()
			if script_source == null:
				return {}
			embedded[script_id] = { "source": script_source }
		if not _skip_value():
			return {}
	if _offset != _source.length():
		return {}
	if read_root_script:
		if section != "resource":
			return {}
		if last_script_offset >= 0:
			_offset = last_script_offset
			_advance()
			if _token != "null":
				return _read_binding(external, embedded)
		return { "native_type": document_header.get("type", "") }
	return { "has_external_resources": has_external_resources }


## 仅定位能决定根脚本归属的资源段，无法定位唯一根段则不确认类型。
## [br]
## @api private
static func _accept_resource_tag(previous: String, tag: Dictionary) -> bool:
	if previous == "resource":
		return false
	match tag["tag"]:
		"ext_resource":
			return previous != "sub_resource" and tag.has_all(
				[
					"id",
					"path",
					"type",
				]
			)
		"sub_resource":
			return tag.has_all(["id", "type"])
		"resource":
			return true
	return false


## 依赖扫描只需要段边界，脚本索引额外读取资源类型和引用身份。
## [br]
## @api private
func _read_tag(verify: bool) -> Dictionary:
	_advance()
	var tag: Dictionary = { "tag": _token }
	_advance()
	while _token != "]":
		var field: String = _token
		if not field.is_valid_identifier():
			return {}
		_advance()
		if _token != "=":
			return {}
		_advance()
		if verify and field in [
			"type",
			"id",
			"path",
			"uid",
		]:
			var value: String = _read_tag_text(field)
			if value.is_empty():
				return {}
			tag[field] = value
		elif not _skip_value():
			return {}
	_advance()
	return tag


## 文本资源用 NodePath 构造器和带前缀的 StringName 字面量。旧格式还允许整数资源 ID。
## [br]
## @api private
func _read_tag_text(field: String) -> String:
	if field == "id" and _token.is_valid_int():
		var id: String = _token
		_advance()
		return id
	var constructor: bool = _token == "NodePath"
	if constructor or _starts_string_name():
		var path: bool = field == "path"
		if path != constructor:
			return ""
		_advance()
		if constructor:
			if _token != "(":
				return ""
			_advance()
	if not _token.begins_with('"'):
		return ""
	var value: Variant = _text_value()
	_advance()
	if constructor:
		if _token != ")":
			return ""
		_advance()
	return value if value is String else ""


## 根脚本只能由资源引用构造器及其单个路径或 ID 指定。
## [br]
## @api private
func _read_binding(external: Dictionary, embedded: Dictionary) -> Dictionary:
	var binding: Dictionary = _read_reference()
	match binding.get("kind"):
		"Resource":
			return { "path": binding.id }
		"ExtResource":
			return external.get(binding.id, {})
		"SubResource":
			return embedded.get(binding.id, {})
	return {}


## 节点实例和脚本引用共用相同的资源构造器语法。
## [br]
## @api private
func _read_reference() -> Dictionary:
	var kind: String = _token
	if not kind in [
		"Resource",
		"ExtResource",
		"SubResource",
	]:
		return {}
	_advance()
	if _token != "(":
		return {}
	_advance()
	if not _token.begins_with('"') and not _token.is_valid_int():
		return {}
	var id: Variant = _text_value()
	if id == null:
		return {}
	_advance()
	if _token != ")" or id == "":
		return {}
	_advance()
	return { "kind": kind, "id": id }


## StringName 的前缀必须紧接引号，不能跨过空白或注释借用下一个字符串。
## [br]
## @api private
func _starts_string_name() -> bool:
	return (
		_token in ["@", "&"]
		and _offset < _source.length()
		and _source[_offset] == '"'
	)


## 只定位下一个字段或段首。脚本索引和依赖扫描均不解释普通属性的值。
## [br]
## @api private
func _skip_value() -> bool:
	if _token in ["[", "{"]:
		return _skip_group()
	if _starts_string_name():
		_advance()
	if _token.is_empty() or _token in [
		"]",
		")",
		"}",
		",",
		"=",
		"(",
	]:
		return false
	var typed: bool = _token in ["Array", "Dictionary"]
	_advance()
	if (
		typed
		and _token == "["
		and not _skip_group()
	):
		return false
	return _token != "(" or _skip_group()


## 使用配对结束符跳过整个值，长数值数组无需逐项构造词元。
## [br]
## @api private
func _skip_group() -> bool:
	var closing: Array[String] = [_CLOSING[_token]]
	while not closing.is_empty():
		var part: RegExMatch = _boundary.search(_source, _offset)
		if part == null:
			return false
		_offset = part.get_end()
		var mark: String = _source[part.get_start()]
		if mark == '"':
			if _offset == part.get_start() + 1:
				return false
		elif _CLOSING.has(mark):
			closing.append(_CLOSING[mark])
		elif mark != ";":
			if closing.back() != mark:
				return false
			var _closed: String = closing.pop_back()
	_advance()
	return true


## 仅向 Variant 解析器传入词法器已隔离的双引号字符串。返回 null 表示无法无损解码。
## [br]
## @api private
func _text_value() -> Variant:
	if not _token.begins_with('"'):
		return _token
	if not _token.contains("\\"):
		return _token.substr(
			1,
			_token.length() - 2
		).trim_prefix("\uFEFF")
	# 文本资源按文件字节解释转义，再将结果读为 UTF-8。str_to_var 的输入则是 Unicode 字符串。
	var unicode_escape: bool = _token.contains("\\u") or _token.contains("\\U")
	var literal: String = _token.to_utf8_buffer().get_string_from_ascii() if unicode_escape else _token
	var decoded: Variant = str_to_var(literal)
	if not decoded is String:
		return null
	var byte_text: String = decoded
	if not unicode_escape:
		return byte_text.trim_prefix("\uFEFF")
	var bytes: PackedByteArray = PackedByteArray()
	var _resized: int = bytes.resize(byte_text.length())
	for index: int in range(byte_text.length()):
		var value: int = byte_text.unicode_at(index)
		if value > 0xff:
			return null
		bytes[index] = value
	return _decode_utf8(bytes)


## 接受文件解析器会跳过的 UTF-8 BOM；若解码丢失了其他字节则返回 null。
## [br]
## @api private
func _decode_utf8(bytes: PackedByteArray) -> Variant:
	var text: String = bytes.get_string_from_utf8()
	if text.to_utf8_buffer() == bytes or ("\uFEFF" + text).to_utf8_buffer() == bytes:
		return text
	return null


## 读取下一个有效词元，注释中的引号不会改变字符串状态。
## [br]
## @api private
func _advance() -> void:
	var part: RegExMatch = _lexeme.search(_source, _offset)
	if part == null:
		_token = ""
		return
	_token = part.get_string(1)
	_offset = part.get_end()
