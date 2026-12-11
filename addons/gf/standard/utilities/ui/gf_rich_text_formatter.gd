## GFRichTextFormatter: 通用 RichTextLabel BBCode 格式化辅助。
##
## 提供安全转义、Markdown 子集转 BBCode、变量占位符替换和可配置 token 替换。
## 该类不加载任何资源，不规定文本来源、语言、本地化、图标集或 UI 展示规则。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFRichTextFormatter
extends RefCounted


# --- 枚举 ---

## 区分作者原文、显式构造的完整 BBCode 与字面数据。
## [br]
## @api private
enum _FragmentOrigin {
	SOURCE,
	RICH,
	LITERAL,
}


# --- 常量 ---

## BBCode 输入模式。
## [br]
## @api public
const MARKUP_BBCODE: StringName = &"bbcode"

## 普通文本输入模式，会先转义 BBCode 控制字符。
## [br]
## @api public
const MARKUP_PLAIN: StringName = &"plain"

## Markdown 子集输入模式，会转换为 RichTextLabel BBCode。
## [br]
## @api public
const MARKUP_MARKDOWN: StringName = &"markdown"

## strip_bbcode() 移除标签期间用于暂存已转义左方括号的占位文本。
## [br]
## @api private
const _STRIP_LEFT_BRACKET_PLACEHOLDER: String = "__GF_ESCAPED_LEFT_BRACKET__"

## strip_bbcode() 移除标签期间用于暂存已转义右方括号的占位文本。
## [br]
## @api private
const _STRIP_RIGHT_BRACKET_PLACEHOLDER: String = "__GF_ESCAPED_RIGHT_BRACKET__"


# --- 公共方法 ---

## 格式化文本为 RichTextLabel 可用的 BBCode。
## [br]
## @api public
## [br]
## @since 2.2.0
## [br]
## @param text: 原始文本。
## [br]
## @param options: 可选设置，支持 markup、variables、variable_resolver、variable_prefix、variable_suffix、token_resolver、token_prefix、token_suffix。
## [br]
## @return BBCode 文本。
## [br]
## @schema options: Dictionary，支持 markup、variables、variable_resolver、variable_prefix、variable_suffix、missing_variable_text、token_resolver、token_prefix、token_suffix 和 escape_policy。
static func to_bbcode(text: String, options: Dictionary = {}) -> String:
	return _format(
		text,
		options,
		GFTextPlaceholders.Scope.ALL
	)


## 把常见 Markdown 子集转换为 RichTextLabel BBCode。
## [br]
## @api public
## [br]
## @param text: Markdown 文本。
## [br]
## @return BBCode 文本。
static func markdown_to_bbcode(text: String) -> String:
	return _markdown(
		text,
		"",
		[]
	)


## 替换变量占位符。
## [br]
## @api public
## [br]
## @since 2.2.0
## [br]
## @param text: 输入文本。
## [br]
## @param variables: 变量字典。
## [br]
## @param resolver: 可选变量解析回调，签名为 func(name: String) -> Variant。
## [br]
## @param options: 模板只扫描变量，显式 token 按项目的 token_resolver 和分隔符解析或回显。
## [br]
## @return 替换后的文本。
## [br]
## @schema variables: Dictionary，key 为变量名 String，普通 value 按文字显示，GFRichTextValue 可显式插入标记、图像或可信 BBCode 片段。
## [br]
## @schema options: Dictionary，支持 variable_prefix、variable_suffix、missing_variable_text、token_resolver、token_prefix、token_suffix 和 escape_policy。
static func replace_variables(
	text: String,
	variables: Dictionary = {},
	resolver: Callable = Callable(),
	options: Dictionary = {}
) -> String:
	var settings: Dictionary = options.duplicate()
	settings.merge(
		{ "variables": variables, "variable_resolver": resolver, },
		true
	)
	return _format(
		text,
		settings,
		GFTextPlaceholders.Scope.VARIABLES
	)


## 替换可配置 token，例如 `:icon_id:`。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param text: 输入文本。
## [br]
## @param resolver: token 解析回调，签名为 func(token: String) -> Variant。返回普通文字或 GFRichTextValue。
## [br]
## @param options: 可选设置，支持 token_prefix、token_suffix 和 escape_policy。
## [br]
## @return 替换后的文本。
## [br]
## @schema options: Dictionary，支持 token_prefix、token_suffix 和 escape_policy。
static func replace_tokens(
	text: String,
	resolver: Callable,
	options: Dictionary = {}
) -> String:
	var settings: Dictionary = options.duplicate()
	settings.merge(
		{ "token_resolver": resolver },
		true
	)
	return _format(
		text,
		settings,
		GFTextPlaceholders.Scope.TOKENS
	)


## 转义 BBCode 控制字符。
## [br]
## @api public
## [br]
## @param text: 输入文本。
## [br]
## @return 可安全嵌入 BBCode 的文本。
static func escape_bbcode(text: String) -> String:
	var result: String = ""
	for index: int in range(text.length()):
		var character: String = text.substr(index, 1)
		if character == "[":
			result += "[lb]"
		elif character == "]":
			result += "[rb]"
		else:
			result += character
	return result


## 移除 BBCode 标签。
## [br]
## @api public
## [br]
## @param text: 输入文本。
## [br]
## @return 去掉标签后的文本。
static func strip_bbcode(text: String) -> String:
	var regex: RegEx = RegEx.new()
	var error: Error = regex.compile("\\[[^\\]]*\\]")
	if error != OK:
		return text

	var protected_text: String = text
	protected_text = protected_text.replace("[lb]", _STRIP_LEFT_BRACKET_PLACEHOLDER)
	protected_text = protected_text.replace("[rb]", _STRIP_RIGHT_BRACKET_PLACEHOLDER)
	var stripped: String = regex.sub(
		protected_text,
		"",
		true
	)
	stripped = stripped.replace(_STRIP_LEFT_BRACKET_PLACEHOLDER, "[")
	stripped = stripped.replace(_STRIP_RIGHT_BRACKET_PLACEHOLDER, "]")
	return stripped


# --- 私有/辅助方法 ---

## 生成 Markdown 的 Godot 标签。不能安全写入链接属性或图像路径的值保留在文字位置。
## [br]
## @api private
static func _markdown(
	text: String,
	marker: String,
	safe_destinations: Array[bool]
) -> String:
	var pattern: String = ("!\\[([^\\]]*)\\]\\(([^\\)]+)\\)" + "|\\[([^\\]]+)\\]\\(([^\\)]+)\\)" + "|`([^`]+)`" + "|\\*\\*([^\\*]+)\\*\\*" + "|\\*([^\\*]+)\\*" + "|~~([^~]+)~~")
	return _replace_regex_matches(
		text,
		pattern,
		func(match_result: RegExMatch) -> String:
			var destination: String = match_result.get_string(2) + match_result.get_string(4)
			if not marker.is_empty() and destination.contains(marker):
				for part: String in destination.split(marker).slice(1):
					var index: int = part.get_slice(";", 0).to_int()
					if not safe_destinations[index]:
						return escape_bbcode(match_result.get_string(0))
			if not match_result.get_string(2).is_empty():
				return "[img]%s[/img]" % escape_bbcode(match_result.get_string(2))
			if not match_result.get_string(4).is_empty():
				return (
					"[url=%s]%s[/url]"
					% [escape_bbcode(match_result.get_string(4)), escape_bbcode(match_result.get_string(3)),]
				)
			if not match_result.get_string(5).is_empty():
				return "[code]%s[/code]" % escape_bbcode(match_result.get_string(5))
			if not match_result.get_string(6).is_empty():
				return "[b]%s[/b]" % escape_bbcode(match_result.get_string(6))
			if not match_result.get_string(7).is_empty():
				return "[i]%s[/i]" % escape_bbcode(match_result.get_string(7))
			if not match_result.get_string(8).is_empty():
				return "[s]%s[/s]" % escape_bbcode(match_result.get_string(8))
			return escape_bbcode(match_result.get_string(0))
	)


## 从 options 读取指定值；仅当值为 Callable 时返回，否则返回空回调。
## [br]
## @api private
static func _get_callable_option(options: Dictionary, key: String) -> Callable:
	var value: Variant = GFVariantData.get_option_value(
		options,
		key,
		Callable()
	)
	if value is Callable:
		return value
	return Callable()


## 从 options 读取文本选项，并在缺键时返回 fallback。
## [br]
## @api private
static func _get_option_text(
	options: Dictionary,
	key: String,
	fallback: String
) -> String:
	if not options.has(key):
		return fallback
	return GFVariantData.to_text(
		options[key],
		fallback
	)


## 从 options 读取 StringName 选项，并在缺键时返回 fallback。
## [br]
## @api private
static func _get_option_string_name(
	options: Dictionary,
	key: String,
	fallback: StringName
) -> StringName:
	if not options.has(key):
		return fallback
	return GFVariantData.to_string_name(
		options[key],
		fallback
	)


## 编译正则表达式并逐个构建替换片段；编译失败或 builder 无效时原样返回输入。
## [br]
## @api private
static func _replace_regex_matches(
	text: String,
	pattern: String,
	replacement_builder: Callable
) -> String:
	var regex: RegEx = RegEx.new()
	var error: Error = regex.compile(pattern)
	if error != OK or not replacement_builder.is_valid():
		return text

	var result: String = ""
	var cursor: int = 0
	for match_result: RegExMatch in regex.search_all(text):
		var start: int = match_result.get_start()
		var end: int = match_result.get_end()
		if start < cursor:
			continue

		result += escape_bbcode(
			text.substr(
				cursor,
				start - cursor
			)
		)
		result += GFVariantData.to_text(replacement_builder.call(match_result))
		cursor = end

	result += escape_bbcode(text.substr(cursor))
	return result


## 先冻结作者模板结构，再分别投影普通值和显式富文本值。
## [br]
## @api private
static func _format(
	text: String,
	options: Dictionary,
	scope: GFTextPlaceholders.Scope
) -> String:
	var force_variables: bool = scope == GFTextPlaceholders.Scope.VARIABLES
	var nodes: Array[Dictionary] = GFTextPlaceholders.parse(
		text,
		options,
		scope
	)
	var variables: Dictionary = GFVariantData.get_option_dictionary(options, "variables")
	var variable: Callable = _get_callable_option(options, "variable_resolver")
	var token: Callable = _get_callable_option(options, "token_resolver")
	var pieces: Array[_Fragment] = []
	for node: Dictionary in nodes:
		var content: String = node.text
		if node.kind == "text":
			pieces.append(
				_Fragment.new(
					content,
					_FragmentOrigin.LITERAL if node.get("literal", false) else _FragmentOrigin.SOURCE
				)
			)
		elif node.kind == "variable":
			var value: Variant = _variable(
				content,
				variables,
				variable,
				options,
				force_variables
			)
			pieces.append(
				_value_piece(
					value,
					token,
					options
				)
			)
		else:
			var names: Array[String] = []
			var dynamic: bool = false
			for part: Dictionary in GFVariantData.get_option_array(node, "parts"):
				var name: String = part.text
				if part.kind == "variable":
					dynamic = true
					names.append(
						str(
							_variable(
								name,
								variables,
								variable,
								options,
								force_variables
							)
						)
					)
				else:
					names.append(name)
			var key: String = "".join(names)
			var replacement: Variant = token.call(key) if token.is_valid() else null
			if replacement != null:
				pieces.append(
					_value_piece(
						replacement,
						Callable(),
						options
					)
				)
			elif dynamic:
				pieces.append(
					_Fragment.new(
						_token_spelling(key, options),
						_FragmentOrigin.LITERAL
					)
				)
			else:
				pieces.append(_Fragment.new(content))
	return _render_fragments(
		_merge_source(pieces),
		_get_option_string_name(
			options,
			"markup",
			MARKUP_BBCODE
		),
		text
	)


## 读取变量数据。没有启用填值时保留变量原来的显示形式。
## [br]
## @api private
static func _variable(
	key: String,
	variables: Dictionary,
	resolver: Callable,
	options: Dictionary,
	force: bool
) -> Variant:
	if resolver.is_valid():
		var value: Variant = resolver.call(key)
		if value != null:
			return value
	if variables.has(key):
		return variables[key]
	if (
		force
		or resolver.is_valid()
		or not variables.is_empty()
	):
		return _get_option_text(
			options,
			"missing_variable_text",
			""
		)
	return _get_option_text(
		options,
		"variable_prefix",
		"{{"
	) + key + _get_option_text(
		options,
		"variable_suffix",
		"}}"
	)


## 将一个标记名按当前分隔符显示为普通文字。
## [br]
## @api private
static func _token_spelling(key: String, options: Dictionary) -> String:
	return _get_option_text(
		options,
		"token_prefix",
		":"
	) + key + _get_option_text(
		options,
		"token_suffix",
		":"
	)


## 普通结果成为字面文字。显式标记最多分派一次，图像由框架生成完整的标签对。
## [br]
## @api private
static func _value_piece(
	value: Variant,
	token: Callable,
	options: Dictionary
) -> _Fragment:
	if value is GFRichTextValue:
		var rich: GFRichTextValue = value
		var payload: String = rich.get_value()
		if rich.get_kind() == GFRichTextValue.Kind.BBCODE:
			return _Fragment.new(payload, _FragmentOrigin.RICH)
		if rich.get_kind() == GFRichTextValue.Kind.LITERAL:
			return _Fragment.new(payload, _FragmentOrigin.LITERAL)
		if rich.get_kind() == GFRichTextValue.Kind.IMAGE:
			if (
				not payload.is_empty()
				and not payload.contains("[")
				and not payload.contains("]")
			):
				return _Fragment.new(
					"[img]" + payload + "[/img]",
					_FragmentOrigin.RICH
				)
			return _Fragment.new(payload, _FragmentOrigin.LITERAL)
		if token.is_valid():
			var replacement: Variant = token.call(payload)
			if replacement != null:
				return _value_piece(
					replacement,
					Callable(),
					options
				)
		return _Fragment.new(
			_token_spelling(payload, options),
			_FragmentOrigin.LITERAL
		)
	return _Fragment.new(
		str(value),
		_FragmentOrigin.LITERAL
	)


## 合并相邻原文，保留跨未解析标记的原生 BBCode。数据片段始终形成边界。
## [br]
## @api private
static func _merge_source(pieces: Array[_Fragment]) -> Array[_Fragment]:
	var result: Array[_Fragment] = []
	var source: Array[String] = []
	for piece: _Fragment in pieces:
		if piece._origin == _FragmentOrigin.SOURCE:
			source.append(piece._text)
			continue
		if not source.is_empty():
			result.append(_Fragment.new("".join(source)))
			source.clear()
		result.append(piece)
	if not source.is_empty():
		result.append(_Fragment.new("".join(source)))
	return result


## 避免不完整的作者标签跨越变量边界形成 Godot 指令。
## [br]
## @api private
static func _closed_bbcode(source: String) -> String:
	if not source.contains("["):
		return source
	var pieces: Array[String] = []
	var start: int = 0
	var open: int = -1
	var quote: int = 0
	for index: int in range(source.length()):
		var ch: int = source.unicode_at(index)
		if quote != 0:
			if ch == quote:
				quote = 0
			continue
		if ch == 91:
			if open >= 0:
				pieces.append(
					source.substr(
						start,
						open - start
					)
				)
				pieces.append(
					source.substr(
						open,
						index - open
					).replace("[", "[lb]")
				)
				start = index
			open = index
		elif open >= 0:
			if ch == 34 or ch == 39:
				quote = ch
			elif ch == 93:
				open = -1
	if open >= 0:
		pieces.append(
			source.substr(
				start,
				open - start
			)
		)
		pieces.append(source.substr(open).replace("[", "[lb]"))
	else:
		pieces.append(source.substr(start))
	return "".join(pieces)


## 只对作者原文解释标记。Markdown 使用原文未占用的临时标识保留跨变量的加粗、链接等结构。
## [br]
## @api private
static func _render_fragments(
	pieces: Array[_Fragment],
	markup: StringName,
	source: String
) -> String:
	var text: Array[String] = []
	var values: Array[String] = []
	var safe_destinations: Array[bool] = []
	var marker: String = "\uFDD0\uFDD1"
	if markup == MARKUP_MARKDOWN:
		while source.contains(marker):
			marker = "\uFDD0" + marker
	for piece: _Fragment in pieces:
		if piece._origin == _FragmentOrigin.SOURCE:
			if markup == MARKUP_PLAIN:
				text.append(escape_bbcode(piece._text))
			elif markup == MARKUP_BBCODE:
				text.append(_closed_bbcode(piece._text))
			else:
				text.append(piece._text)
			continue
		var rendered: String = escape_bbcode(piece._text) if piece._origin == _FragmentOrigin.LITERAL else piece._text
		if markup == MARKUP_MARKDOWN:
			text.append(marker + str(values.size()) + ";")
			values.append(rendered)
			safe_destinations.append(
				piece._origin == _FragmentOrigin.LITERAL
				and not rendered.contains("[")
				and not rendered.contains('"')
				and not rendered.contains("'")
			)
		else:
			text.append(rendered)
	var result: String = "".join(text)
	if markup != MARKUP_MARKDOWN:
		return result
	result = _markdown(
		result,
		marker,
		safe_destinations
	)
	if values.is_empty():
		return result
	var parts: PackedStringArray = result.split(marker)
	text.clear()
	text.append(parts[0])
	for index: int in range(
		1,
		parts.size()
	):
		var part: String = parts[index]
		var separator: int = part.find(";")
		text.append(values[part.left(separator).to_int()])
		text.append(part.substr(separator + 1))
	return "".join(text)


# --- 内部类 ---

## 具有共同来源和渲染规则的连续文本。
## [br]
## @api private
class _Fragment extends RefCounted:


	# --- 私有变量 ---

	## 片段内容。
	## [br]
	## @api private
	var _text: String

	## 决定标记渲染和后续 token 解析的来源。
	## [br]
	## @api private
	var _origin: _FragmentOrigin


	# --- Godot 生命周期方法 ---

	func _init(content: String, origin: _FragmentOrigin = _FragmentOrigin.SOURCE) -> void:
		_text = content
		_origin = origin
