@tool
# 只读解析资源脚本的具名继承关系。索引只在一次菜单查询内有效。
extends RefCounted


# --- 常量 ---

## 每个脚本最多检查的声明文本字节数。
## [br]
## @api private
const _MAX_SCRIPT_BYTES: int = 1024 * 1024

## 词法搜索共享的跳过分支，保留字符串内的转义、跨行文本和行注释。
## [br]
## @api private
const _SKIP_NON_CODE: String = r"""(?:(?s:"{3}(?:\\.|(?!"{3})[^\\])*+(?:"{3}|\z)|'{3}(?:\\.|(?!'{3})[^\\])*+(?:'{3}|\z)|"(?:\\(?:\r\n|.)|[^"\\\r\n])*+"?|'(?:\\(?:\r\n|.)|[^'\\\r\n])*+'?)|#[^\r\n]*)(*SKIP)(*F)"""

## GDScript 标识符的首字符与后续字符遵循不同的 Unicode 属性。
## [br]
## @api private
const _IDENTIFIER: String = r"[_\p{XID_Start}]\p{XID_Continue}*+"

## extends 与 preload 共用同一个路径词元，包括原始字符串前缀和两侧引号。
## [br]
## @api private
const _PATH_LITERAL: String = r"""(r?(?:"(?:\\(?:\r\n|[\s\S])|[^"\\]++)*+"|'(?:\\(?:\r\n|[\s\S])|[^'\\]++)*+'))"""

## 同行声明可带多个注解。引号内的括号和分号属于注解参数。
## [br]
## @api private
const _ANNOTATIONS: String = r"""(?:@{id}(?:\h*\((?:[^()"'#\r\n]++|"(?:\\.|[^"\\])*+"|'(?:\\.|[^'\\])*+')*+\))?\h+)*+"""

## 一次查询最多解析的基类声明数，包括查找继承成员时访问的类。
## [br]
## @api private
const _MAX_BASES: int = 64


# --- 私有变量 ---

## 只在代码中合并反斜杠续行，使声明匹配器看到同一个逻辑行。
## [br]
## @api private
static var _continuation: RegEx = RegEx.create_from_string(_SKIP_NON_CODE + r"|\\\r?\n")

## 成员声明可由分号分隔。行内方法、匿名函数和属性访问器的语句属于自身作用域。
## [br]
## @api private
static var _statement_end: RegEx = RegEx.create_from_string(_SKIP_NON_CODE + r"|;|[\r\n]|(?<!\p{XID_Continue})func(?!\p{XID_Continue})|:\h*(?:get|set)(?:\h*\([^()\r\n]*+\))?\h*:")

## 已读取到完整声明时才提取名称、脚本路径和后续具名成员。
## [br]
## @api private
static var _target: RegEx = RegEx.create_from_string(r"\G(?:{path}|({id}))((?:\h*\.\h*{id})*)\h*(?=[:;#\r\n]|\z)".replace("{path}", _PATH_LITERAL).replace("{id}", _IDENTIFIER))

## 常量可直接标识类，或通过字面路径 preload 引用脚本；其他表达式仅占据声明名。
## [br]
## @api private
static var _alias_target: RegEx = RegEx.create_from_string(r"\G\h*(?::\h*(?:{id}(?:\h*\.\h*{id})*)?\h*)?=\h*(?:preload\h*\((?:\s++|#[^\r\n]*+)*+{path}(?:\s++|#[^\r\n]*+)*+\)|({id}))((?:\h*\.\h*{id})*)\h*(?=[;#\r\n]|\z)".replace("{path}", _PATH_LITERAL).replace("{id}", _IDENTIFIER))

## 按原顺序读取普通路径片段。相邻 Unicode 转义一起解码，以支持 UTF-16 代理对。
## [br]
## @api private
static var _path_piece: RegEx = RegEx.create_from_string(r"""\G(?:([^\\]++)|((?:\\(?:u[0-9A-Fa-f]{4}|U[0-9A-Fa-f]{6}))++)|\\([abfnrtv'"\\])|\\\r?\n)""")

## 按缩进区分类、常量与方法等成员。PCRE 在同一次搜索中跳过整段字面量和注释。
## [br]
## @api private
static var _declaration: RegEx = RegEx.create_from_string((r"(?m)(?:^([ \t]*)|\G;\h*)" + _ANNOTATIONS + r"""(?:(?:class_name\h+{id}(?:\h*;\h*|\h+))?extends\h+|class\h+({id})(?:\h+extends\h+|\h*(?=:))|const\h+({id})|((?:static\h+)?(?:func|var|enum|signal|pass)(?!\p{XID_Continue})|@))|""").replace("{id}", _IDENTIFIER) + _SKIP_NON_CODE)

## 复核全局类名时沿用同一套字符串、注释与标识符规则，避免把过期的索引当成文件声明。
## [br]
## @api private
static var _registered_name: RegEx = RegEx.create_from_string(_SKIP_NON_CODE + r"|(?<!\p{XID_Continue})class_name\h+(" + _IDENTIFIER + ")")

## 注册类与脚本路径只使用编辑器已有的索引。
## [br]
## @api private
var _global_paths: Dictionary[String, String]

## 全局脚本在文件系统中的规范名称。
## [br]
## @api private
var _global_names: Dictionary[String, String]

## 类之间使用整数索引，词法父子引用不会形成对象引用环。
## [br]
## @api private
var _scopes: Array[_Scope] = []

## 已读取的脚本文件及已遇到的原生类。
## [br]
## @api private
var _roots: Dictionary[String, int] = {}

## 同时限制外层类和限定名称查找所需的继承解析工作。
## [br]
## @api private
var _remaining: int = _MAX_BASES

## 更近的作用域或基类超出读取预算时，禁止改用外层同名声明。
## [br]
## @api private
var _incomplete: bool = false

## 仅在显式核验期间记录实际解析的文件内容和 UID。每个索引只用于一次查询。
## [br]
## @api private
var _record_sources: bool = false

## 与本次解析使用相同文本的摘要。
## [br]
## @api private
var _sources: Dictionary[String, String] = {}

## 本轮实际使用的 UID 解析结果。
## [br]
## @api private
var _bindings: Dictionary[int, String] = {}


# --- Godot 生命周期方法 ---

## 固定本次检查使用的全局类索引。
## [br]
## @api private
func _init(paths: Dictionary[String, String], names: Dictionary[String, String]) -> void:
	_global_paths = paths
	_global_names = names


# --- 框架内部方法 ---

## 沿根脚本的继承关系查找目标类，或确认继承链结束于哪个原生类。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param owner_path: 保存根资源的文件，负责解析嵌入脚本的相对路径。
## [br]
## @param descriptor: 根脚本引用或嵌入脚本原文。
## [br]
## @schema descriptor: Dictionary with path and optional uid, or source for an embedded script.
## [br]
## @param classes: 接受的注册脚本类或原生类。
## [br]
## @schema classes: Array of native or registered script class names.
## [br]
## @return 首个命中的目标类或最终的原生类。无法解析完整继承链时返回空字符串。
func resolve_class(
	owner_path: String,
	descriptor: Dictionary,
	classes: Array
) -> String:
	var current: int = -1
	if descriptor.has("source"):
		var source: String = str(descriptor["source"])
		var bytes: PackedByteArray = source.left(_MAX_SCRIPT_BYTES).to_utf8_buffer()
		current = _index_bytes(
			owner_path,
			bytes,
			source.length() > _MAX_SCRIPT_BYTES or bytes.size() > _MAX_SCRIPT_BYTES
		)
	else:
		current = _file_root(_script_path(descriptor, owner_path))
	var visited: Dictionary[int, bool] = {}
	while (
		current >= 0
		and not _incomplete
		and not visited.has(current)
	):
		var scope: _Scope = _scopes[current]
		var registered_match: bool = scope._outer < 0 and scope._name in classes
		if registered_match or scope._path.is_empty():
			return scope._name
		visited[current] = true
		current = _base_of(current)
	return ""


## 使用同一套词法索引解析至原生基类，同时记录完整的直接继承关系。
## [br]
## @api framework_internal
## [br]
## @param owner_path: 声明拥有者的文件路径。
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
func describe(
	owner_path: String,
	descriptor: Dictionary,
	sources: Dictionary[String, String],
	bindings: Dictionary[int, String],
	types: Dictionary[String, PackedStringArray]
) -> String:
	_record_sources = true
	_sources = sources
	_bindings = bindings
	var native: String = resolve_class(
		owner_path,
		descriptor,
		[]
	)
	if native.is_empty():
		return ""
	for path: String in sources:
		var scope: _Scope = _scopes[_roots[path]]
		if scope._base < 0 or scope._truncated:
			return ""
		var parent: _Scope = _scopes[scope._base]
		if parent._outer >= 0:
			return ""
		types[path] = PackedStringArray(
			[
				scope._name,
				native,
				parent._path,
			]
		)
	return native


## 逐层核对已加载的直接父类与文件中的继承声明，不创建脚本实例或运行静态初始化器。
## [br]
## @api framework_internal
## [br]
## @param script: 已加载的外部脚本。调用方另行核对其源码摘要。
## [br]
## @return 继承关系、注册类名、脚本路径均能确认时返回 true。
func matches_compiled_type(script: GDScript) -> bool:
	var path: String = script.resource_path
	if script.source_code.length() > _MAX_SCRIPT_BYTES:
		return false
	var index: int = _file_root(path)
	if (
		index < 0
		or _scopes[index]._truncated
		or _scopes[index]._name != String(script.get_global_name())
	):
		return false
	if _registered_type(script.source_code) != _scopes[index]._name:
		return false
	var base: int = _base_of(index)
	if base < 0 or _incomplete:
		return false
	var resolved: _Scope = _scopes[base]
	var parent: Script = script.get_base_script()
	if parent == null:
		return resolved._path.is_empty() and resolved._name == String(script.get_instance_base_type())
	return (
		resolved._outer < 0
		and not resolved._path.is_empty()
		and resolved._path == parent.resource_path
	)


# --- 私有/辅助方法 ---

## 注册表可能尚未反映最新的 class_name 声明。
## [br]
## @api private
static func _registered_type(source: String) -> String:
	var declaration: RegExMatch = _registered_name.search(source)
	return declaration.get_string(1) if declaration != null else ""


## 解析索引可用的 UID，否则按拥有该声明的文件解析路径。
## [br]
## @api private
func _script_path(descriptor: Dictionary, owner_path: String) -> String:
	var uid: int = descriptor.get("uid", ResourceUID.INVALID_ID)
	var path: String = str(descriptor.get("path", ""))
	if path.begins_with("uid://"):
		uid = ResourceUID.text_to_id(path)
	if uid != ResourceUID.INVALID_ID and ResourceUID.has_id(uid):
		path = ResourceUID.get_id_path(uid)
	if path.is_relative_path() and not path.is_empty():
		path = owner_path.get_base_dir().path_join(path)
	path = path.simplify_path()
	if _record_sources and uid != ResourceUID.INVALID_ID:
		_bindings[uid] = path
	return path if path.begins_with("res://") or path.begins_with("user://") else ""


## 每个文件只在本次查询中读一次。截断的末行不能作为声明证据。
## [br]
## @api private
func _file_root(path: String) -> int:
	if _roots.has(path):
		return _roots[path]
	if path.get_extension().to_lower() != "gd":
		return _index_script(path, "") if not _record_sources and _global_names.has(path) else -1
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return -1
	var bytes: PackedByteArray = file.get_buffer(
		mini(
			file.get_length(),
			_MAX_SCRIPT_BYTES
		)
	)
	return _index_bytes(
		path,
		bytes,
		file.get_length() > bytes.size()
	)


## 外部脚本和嵌入脚本共享 UTF-8 字节预算，只解析前缀内完整的声明行。
## [br]
## @api private
func _index_bytes(
	path: String,
	bytes: PackedByteArray,
	truncated: bool
) -> int:
	if _record_sources and truncated:
		return -1
	if truncated:
		var last_line: int = bytes.rfind(
			10,
			_MAX_SCRIPT_BYTES - 1
		)
		bytes = bytes.slice(
			0,
			last_line + 1
		)
	var source: String = bytes.get_string_from_utf8()
	if _record_sources and path.get_extension().to_lower() == "gd":
		if _registered_type(source) != str(_global_names.get(path, "")):
			return -1
		_sources[path] = source.sha256_text()
		var uid: int = ResourceLoader.get_resource_uid(path)
		if uid != ResourceUID.INVALID_ID:
			_bindings[uid] = path
	return _index_script(
		path,
		source,
		truncated
	)


## 建立当前文件内的类树，保留每个继承声明所属的词法作用域。
## [br]
## @api private
func _index_script(
	path: String,
	source: String,
	truncated: bool = false
) -> int:
	if source.contains("\\\n") or source.contains("\\\r\n"):
		source = _continuation.sub(
			source,
			" ",
			true
		)
		if truncated and not source.ends_with("\n"):
			# 前缀恰好以续行符结束时，退回上一个完整的逻辑行。
			source = source.left(source.rfind("\n") + 1)
	var root: int = _scopes.size()
	_scopes.append(
		_Scope.new(
			path,
			str(_global_names.get(path, "")),
			-1,
			-1
		)
	)
	_roots[path] = root
	var owner: int = root
	var block_indent: int = -1
	var cursor: int = 0
	var has_separators: bool = source.contains(";")
	var next_statement_indent: int = -1
	while cursor < source.length():
		if has_separators and next_statement_indent >= 0:
			var separator: RegExMatch = _statement_end.search(source, cursor)
			if separator != null and separator.get_string() == ";":
				cursor = separator.get_start()
			else:
				next_statement_indent = -1
		var declaration: RegExMatch = _declaration.search(source, cursor)
		if declaration == null:
			break
		cursor = declaration.get_end()
		var indent: int = declaration.get_string(1).length() if declaration.get_start(1) >= 0 else next_statement_indent
		next_statement_indent = -1
		if indent < 0:
			continue
		if block_indent >= 0 and indent > block_indent:
			continue
		block_indent = -1
		while _scopes[owner]._indent >= indent:
			owner = _scopes[owner]._outer
		if declaration.get_start(4) >= 0:
			block_indent = indent
			if not declaration.get_string(4).ends_with("func"):
				next_statement_indent = indent
			continue
		var member_name: String = declaration.get_string(2)
		var is_alias: bool = declaration.get_start(3) >= 0
		var entry_id: int = owner
		next_statement_indent = indent
		if is_alias or not member_name.is_empty():
			if is_alias:
				member_name = declaration.get_string(3)
			entry_id = _scopes.size()
			_scopes[owner]._children[member_name] = entry_id
			_scopes.append(
				_Scope.new(
					path,
					member_name,
					owner,
					indent
				)
			)
			if is_alias:
				block_indent = indent
			else:
				owner = entry_id
				next_statement_indent += 1
		var pattern: RegEx = _alias_target if is_alias else _target
		var target: RegExMatch = pattern.search(source, cursor)
		var entry: _Scope = _scopes[entry_id]
		if target != null:
			entry._base_name = target.get_string(2)
			if target.get_start(1) >= 0:
				entry._base_path = _decode_path(target.get_string(1))
				entry._unknown_base = entry._base_path.is_empty()
			entry._members = target.get_string(3).strip_edges().split(".", false)
			cursor = target.get_end()
		else:
			entry._unknown_base = is_alias or source.substr(cursor, 1) != ":"
	if truncated:
		while owner >= 0:
			_scopes[owner]._truncated = true
			owner = _scopes[owner]._outer
	return root


## 只解码词法器截出的单个路径。原始字符串逐字保留，普通字符串按 GDScript 转义读取。
## [br]
## @api private
static func _decode_path(literal: String) -> String:
	if literal.begins_with("r"):
		return literal.substr(
			2,
			literal.length() - 3
		)
	var path: String = literal.substr(
		1,
		literal.length() - 2
	)
	if not path.contains("\\"):
		return path
	var parts: Array[String] = []
	var cursor: int = 0
	while cursor < path.length():
		var part: RegExMatch = _path_piece.search(path, cursor)
		if part == null:
			return ""
		if part.get_start(2) >= 0:
			var decoded: Variant = str_to_var('"' + part.get_string(2) + '"')
			if not decoded is String:
				return ""
			var characters: String = decoded
			parts.append(characters)
		elif part.get_start(3) >= 0:
			parts.append(part.get_string().c_unescape())
		else:
			parts.append(part.get_string(1))
		cursor = part.get_end()
	return "".join(parts)


## 同一基类只解析一次。解析开始时先置为空结果，使循环依赖有限终止。
## [br]
## @api private
func _base_of(index: int) -> int:
	var scope: _Scope = _scopes[index]
	if scope._resolved:
		return scope._base
	if _remaining <= 0:
		_incomplete = true
		return -1
	_remaining -= 1
	scope._resolved = true
	var base_name: String = scope._base_name
	if base_name.is_empty() and scope._base_path.is_empty():
		if scope._unknown_base:
			_incomplete = true
		return -1
	var base: int = -1
	if base_name.is_empty():
		base = _file_root(
			_script_path(
				{ "path": scope._base_path },
				scope._path
			)
		)
	elif _global_paths.has(base_name):
		base = _file_root(_global_paths[base_name])
	elif ClassDB.class_exists(base_name):
		if not _roots.has(base_name):
			_roots[base_name] = _scopes.size()
			_scopes.append(
				_Scope.new(
					"",
					base_name,
					-1,
					-1
				)
			)
		base = _roots[base_name]
	else:
		base = _lexical_class(index, base_name)
	for part: String in scope._members:
		base = _member(
			base,
			part.strip_edges()
		)
	scope._base = base
	if base < 0:
		_incomplete = true
	return base


## 从当前类向外查找，较近作用域及其继承成员优先。
## [br]
## @api private
func _lexical_class(owner: int, name: String) -> int:
	while owner >= 0:
		var scope: _Scope = _scopes[owner]
		if scope._name == name:
			return owner
		var found: int = _member(owner, name)
		if found >= 0 or _incomplete:
			return found
		owner = scope._outer
	return -1


## 限定名称只能命中该类或其基类公开的内部类。
## [br]
## @api private
func _member(owner: int, name: String) -> int:
	var visited: Dictionary[int, bool] = {}
	while owner >= 0 and not visited.has(owner):
		var scope: _Scope = _scopes[owner]
		if scope._children.has(name):
			return scope._children[name]
		if scope._truncated:
			_incomplete = true
			return -1
		visited[owner] = true
		owner = _base_of(owner)
	return -1


# --- 内部类 ---

## 一个脚本类声明。词法外层与子类都以本次查询内的索引表示。
## [br]
## @api private
class _Scope extends RefCounted:


	# --- 私有变量 ---

	## 外部脚本路径或嵌入脚本所在的资源，用于解析相对引用。
	## [br]
	## @api private
	var _path: String

	## 文件根保存注册名，内部类保存未限定的声明名。
	## [br]
	## @api private
	var _name: String

	## 直属外层的索引；文件根和原生类使用 -1。
	## [br]
	## @api private
	var _outer: int

	## 类声明的缩进深度，用于在扫描后续声明时返回外层。
	## [br]
	## @api private
	var _indent: int

	## 只登记该类直接声明的成员，继承成员在查询时查找。
	## [br]
	## @api private
	var _children: Dictionary[String, int] = {}

	## extends 首段为具名类型时的标识。
	## [br]
	## @api private
	var _base_name: String = ""

	## extends 首段为脚本路径时的字面值，由本声明所在文件解析。
	## [br]
	## @api private
	var _base_path: String = ""

	## 显式基类或常量表达式超出了可解析语法，其继承成员可能遮蔽外层同名声明。
	## [br]
	## @api private
	var _unknown_base: bool = false

	## 首段之后逐级查找的限定名称。
	## [br]
	## @api private
	var _members: PackedStringArray = PackedStringArray()

	## 文件截断时仍未闭合，后续声明可能遮蔽继承或外层名称。
	## [br]
	## @api private
	var _truncated: bool = false

	## 开始解析就置位，正在解析的回边返回当前空结果。
	## [br]
	## @api private
	var _resolved: bool = false

	## 解析出的直接基类索引，未确认时为 -1。
	## [br]
	## @api private
	var _base: int = -1


	# --- Godot 生命周期方法 ---

	## 记录声明位置；文件内索引独立于 Godot 的脚本缓存。
	## [br]
	## @api private
	func _init(
		script_path: String,
		class_id: String,
		parent_index: int,
		indentation: int
	) -> void:
		_path = script_path
		_name = class_id
		_outer = parent_index
		_indent = indentation
