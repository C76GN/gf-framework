@tool
# 只读 Godot 文本资源和场景的段标签、根脚本引用。
extends RefCounted


# --- 常量 ---

## 同步菜单查询最多读取的资源前缀。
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
static var _lexeme: RegEx = RegEx.create_from_string(r'\G(?:\s++|;[^\n]*+)*+("(?:[^"\\]++|\\[\s\S])*+"|[\[\](){}=,]|[^\s;"\[\](){}=,]++|\z)')

## 跳过整个值时仅检查容器边界，字符串和注释中的括号均属于内容。
## [br]
## @api private
static var _boundary: RegEx = RegEx.create_from_string(r'"(?:[^"\\]++|\\[\s\S])*+"|;[^\n]*+|["\[\](){}]')

## 已读取的完整 UTF-8 文本或截至完整行的有界前缀。
## [br]
## @api private
var _source: String = ""

## 当前词元之后的位置。
## [br]
## @api private
var _offset: int = 0

## 当前词元，空字符串表示前缀结束或无法继续解析。
## [br]
## @api private
var _token: String = ""


# --- 框架内部方法 ---

## 读取根对象的 script 引用，外部脚本返回路径与可选 UID，嵌入脚本返回源码。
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
	var bytes: PackedByteArray = file.get_buffer(mini(length, _MAX_TEXT_BYTES))
	if length > bytes.size():
		bytes = bytes.slice(
			0,
			bytes.rfind(10) + 1
		)
	return _read_document(
		bytes.get_string_from_utf8(),
		"gd_resource",
		true,
		length == bytes.size()
	)


## 检查场景或资源标签的边界，同时确认是否声明了外部依赖。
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

## 遍历同一套资源语法。只查询根脚本时，可在读到对应引用后结束。
## [br]
## @api private
func _read_document(
	source: String,
	header: String,
	read_root_script: bool,
	complete: bool = true
) -> Dictionary:
	_source = source.trim_prefix("\uFEFF")
	_offset = 0
	_advance()
	if _token != "[":
		return {}
	var document_header: Dictionary = _read_tag()
	if document_header.get("tag") != header:
		return {}
	var external: Dictionary = {}
	var embedded: Dictionary = {}
	var has_external_resources: bool = false
	var section: String = ""
	var script_id: String = ""
	while not _token.is_empty():
		if _token == "[":
			var tag: Dictionary = _read_tag()
			if tag.is_empty():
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
			elif (
				read_root_script
				and section == "sub_resource"
				and tag.get("type") == "GDScript"
			):
				script_id = id
			continue
		var field: String = _text_value()
		_advance()
		if _token != "=":
			return {}
		_advance()
		if (
			read_root_script
			and section == "resource"
			and field == "script"
		):
			if _token == "null":
				_advance()
				continue
			return _read_binding(external, embedded)
		if (
			not script_id.is_empty()
			and field == "script/source"
			and _token.begins_with('"')
		):
			embedded[script_id] = { "source": _text_value() }
		if not _skip_value():
			return {}
	if _offset != _source.length():
		return {}
	if read_root_script:
		if complete and section == "resource":
			return { "native_type": document_header.get("type", "") }
		return {}
	return { "has_external_resources": has_external_resources }


## 读到标签结束符，只采集定位脚本所需的标量属性。
## [br]
## @api private
func _read_tag() -> Dictionary:
	_advance()
	var tag: Dictionary = { "tag": _token }
	_advance()
	while _token != "]":
		var field: String = _token
		_advance()
		if _token != "=":
			return {}
		_advance()
		if field in [
			"type",
			"id",
			"path",
			"uid",
		]:
			tag[field] = _text_value()
		if not _skip_value():
			return {}
	_advance()
	return tag


## 根脚本只能由资源引用构造器及其单个路径或 ID 指定。
## [br]
## @api private
func _read_binding(external: Dictionary, embedded: Dictionary) -> Dictionary:
	var kind: String = _token
	_advance()
	if _token != "(":
		return {}
	_advance()
	if not _token.begins_with('"') and not _token.is_valid_int():
		return {}
	var id: String = _text_value()
	_advance()
	if _token != ")":
		return {}
	match kind:
		"Resource":
			return { "path": id }
		"ExtResource":
			return external.get(id, {})
		"SubResource":
			return embedded.get(id, {})
	return {}


## 跳过一个标量或完整的复合值，包括带元素类型的 Array 和 Dictionary。
## [br]
## @api private
func _skip_value() -> bool:
	if _CLOSING.has(_token):
		return _skip_group()
	if _token in [
		"",
		"]",
		")",
		"}",
		",",
		"=",
	]:
		return false
	var scalar: String = _token
	_advance()
	if scalar in [
		"&",
		"^",
		"@",
	] and _token.begins_with('"'):
		_advance()
	elif scalar in ["Array", "Dictionary"] and _token == "[":
		if not _skip_group():
			return false
	if _token == "(":
		return _skip_group()
	return true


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


## 解码资源属性名、字符串内容或数字 ID。
## [br]
## @api private
func _text_value() -> String:
	if _token.begins_with('"'):
		return _token.substr(
			1,
			_token.length() - 2
		).c_unescape()
	return _token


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
