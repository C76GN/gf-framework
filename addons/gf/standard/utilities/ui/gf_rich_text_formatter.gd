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

## 区分模板原文、替换值与显式转义文本的渲染规则。
## [br]
## @api private
enum _FragmentOrigin {
	SOURCE,
	VALUE,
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
## @schema options: Dictionary，支持 markup、variables、variable_resolver、variable_prefix、variable_suffix、escape_variable_values、missing_variable_text、token_resolver、token_prefix、token_suffix、escape_token_values 和 escape_policy。
static func to_bbcode(text: String, options: Dictionary = {}) -> String:
	var markup: StringName = _get_option_string_name(
		options,
		"markup",
		MARKUP_BBCODE
	)
	var variables: Dictionary = GFVariantData.get_option_dictionary(options, "variables")
	var variable_resolver: Callable = _get_callable_option(options, "variable_resolver")
	var token_resolver: Callable = _get_callable_option(options, "token_resolver")
	var resolve_values: bool = not variables.is_empty() or variable_resolver.is_valid()
	var pieces: Array[_Fragment] = [_Fragment.new(text)]
	if resolve_values or GFVariantData.get_option_int(options, "escape_policy") == GFTextPlaceholders.EscapePolicy.BACKSLASH:
		pieces = _variables(
			pieces,
			variables,
			variable_resolver,
			options,
			resolve_values
		)
	if token_resolver.is_valid():
		pieces = _tokens(
			pieces,
			token_resolver,
			options
		)
	return _render_fragments(
		pieces,
		markup,
		text
	)


## 把常见 Markdown 子集转换为 RichTextLabel BBCode。
## [br]
## @api public
## [br]
## @param text: Markdown 文本。
## [br]
## @return BBCode 文本。
static func markdown_to_bbcode(text: String) -> String:
	var pattern: String = ("!\\[([^\\]]*)\\]\\(([^\\)]+)\\)" + "|\\[([^\\]]+)\\]\\(([^\\)]+)\\)" + "|`([^`]+)`" + "|\\*\\*([^\\*]+)\\*\\*" + "|\\*([^\\*]+)\\*" + "|~~([^~]+)~~")
	return _replace_regex_matches(
		text,
		pattern,
		func(match_result: RegExMatch) -> String:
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
## @param options: 可选设置，支持 variable_prefix、variable_suffix、escape_variable_values、missing_variable_text 和 escape_policy。
## [br]
## @return 替换后的文本。
## [br]
## @schema variables: Dictionary，key 为变量名 String，value 为会转成文本的任意值。
## [br]
## @schema options: Dictionary，支持 variable_prefix、variable_suffix、escape_variable_values、missing_variable_text 和 escape_policy。
static func replace_variables(
	text: String,
	variables: Dictionary = {},
	resolver: Callable = Callable(),
	options: Dictionary = {}
) -> String:
	return _join_fragments(
		_variables(
			[_Fragment.new(text)],
			variables,
			resolver,
			options,
			true
		)
	)


## 替换可配置 token，例如 `:icon_id:`。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param text: 输入文本。
## [br]
## @param resolver: token 解析回调，签名为 func(token: String) -> String。
## [br]
## @param options: 可选设置，支持 token_prefix、token_suffix、escape_token_values 和 escape_policy。
## [br]
## @return 替换后的文本。
## [br]
## @schema options: Dictionary，支持 token_prefix、token_suffix、escape_token_values 和 escape_policy。
static func replace_tokens(
	text: String,
	resolver: Callable,
	options: Dictionary = {}
) -> String:
	return _join_fragments(
		_tokens(
			[_Fragment.new(text)],
			resolver,
			options
		)
	) if resolver.is_valid() else text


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


## 从 options 读取布尔选项，并在缺键时返回 fallback。
## [br]
## @api private
static func _get_option_bool(
	options: Dictionary,
	key: String,
	fallback: bool
) -> bool:
	if not options.has(key):
		return fallback
	return GFVariantData.to_bool(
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


## 解析变量后保留片段来源，稍后的 token 和标记处理可区分作者文本与解析结果。
## [br]
## @api private
static func _variables(
	pieces: Array[_Fragment],
	variables: Dictionary,
	resolver: Callable,
	options: Dictionary,
	resolve_values: bool
) -> Array[_Fragment]:
	var resolve: Callable = Callable()
	if resolve_values:
		var escape_values: bool = _get_option_bool(
			options,
			"escape_variable_values",
			true
		)
		var missing: String = _get_option_text(
			options,
			"missing_variable_text",
			""
		)
		resolve = func(key: String) -> String:
			var value: Variant = resolver.call(key) if resolver.is_valid() else null
			if value == null:
				if not variables.has(key):
					return missing
				value = variables[key]
			return escape_bbcode(str(value)) if escape_values else str(value)
	return _substitute(
		pieces,
		_get_option_text(
			options,
			"variable_prefix",
			"{{"
		),
		_get_option_text(
			options,
			"variable_suffix",
			"}}"
		),
		options,
		resolve
	)


## 解析安全 token，回调没有值时保留原片段。
## [br]
## @api private
static func _tokens(
	pieces: Array[_Fragment],
	resolver: Callable,
	options: Dictionary
) -> Array[_Fragment]:
	var escape_values: bool = _get_option_bool(
		options,
		"escape_token_values",
		false
	)
	var resolve: Callable = func(token: String) -> Variant:
		if not _is_safe_token(token):
			return null
		var value: Variant = resolver.call(token)
		if value == null:
			return null
		var resolved: String = GFVariantData.to_text(value)
		if resolved.is_empty():
			return null
		return escape_bbcode(resolved) if escape_values else resolved
	return _substitute(
		pieces,
		_get_option_text(
			options,
			"token_prefix",
			":"
		),
		_get_option_text(
			options,
			"token_suffix",
			":"
		),
		options,
		resolve
	)


## 按同一转义策略扫描可解释的连续文本，隔开已转义的字面片段。
## [br]
## @api private
static func _substitute(
	pieces: Array[_Fragment],
	prefix: String,
	suffix: String,
	options: Dictionary,
	resolve: Callable
) -> Array[_Fragment]:
	var policy: GFTextPlaceholders.EscapePolicy = GFVariantData.get_option_int(options, "escape_policy") as GFTextPlaceholders.EscapePolicy
	var output: Array[_Fragment] = []
	var group: Array[_Fragment] = []
	for piece: _Fragment in pieces:
		if piece._origin == _FragmentOrigin.LITERAL:
			_substitute_group(
				group,
				prefix,
				suffix,
				policy,
				resolve,
				output
			)
			group.clear()
			output.append(piece)
		else:
			group.append(piece)
	_substitute_group(
		group,
		prefix,
		suffix,
		policy,
		resolve,
		output
	)
	return output


## 对连续原文和变量结果做一次线性扫描，使跨片段的 token 仍能正常匹配。
## [br]
## @api private
static func _substitute_group(
	group: Array[_Fragment],
	prefix: String,
	suffix: String,
	policy: GFTextPlaceholders.EscapePolicy,
	resolve: Callable,
	output: Array[_Fragment]
) -> void:
	if group.is_empty():
		return
	var source: String = _join_fragments(group)
	var offset: int = 0
	var unchanged: int = 0
	var position: Vector2i = Vector2i.ZERO
	while offset < source.length():
		var span: Vector3i = GFTextPlaceholders.next_segment(
			source,
			prefix,
			suffix,
			offset,
			policy
		)
		if span.x < 0:
			break
		offset = span.y
		var fragment: _Fragment
		if span.z == 1:
			fragment = _Fragment.new(
				source.substr(
					span.x + 1,
					span.y - span.x - 1
				),
				_FragmentOrigin.LITERAL
			)
		elif resolve.is_valid():
			var token: String = source.substr(
				span.x + prefix.length(),
				span.y - span.x - prefix.length() - suffix.length()
			)
			var value: Variant = resolve.call(token)
			if value is String:
				var resolved: String = value
				fragment = _Fragment.new(resolved, _FragmentOrigin.VALUE)
		if fragment != null:
			position = _append_range(
				group,
				position,
				unchanged,
				span.x,
				output
			)
			output.append(fragment)
			unchanged = span.y
	if unchanged == 0:
		output.append_array(group)
	else:
		var _end: Vector2i = _append_range(
			group,
			position,
			unchanged,
			source.length(),
			output
		)


## 复制未替换区间并保留各片段来源。位置包含片段序号和其在连续文本中的起点。
## [br]
## @api private
static func _append_range(
	group: Array[_Fragment],
	position: Vector2i,
	first: int,
	end: int,
	output: Array[_Fragment]
) -> Vector2i:
	while position.x < group.size() and position.y < end:
		var piece: _Fragment = group[position.x]
		var next: int = position.y + piece._text.length()
		var start: int = maxi(first, position.y)
		var stop: int = mini(end, next)
		if start < stop:
			output.append(
				_Fragment.new(
					piece._text.substr(
						start - position.y,
						stop - start
					),
					piece._origin
				)
			)
		if next > end:
			break
		position = Vector2i(
			position.x + 1,
			next
		)
	return position


## 连接已处理片段并保留原始字符。
## [br]
## @api private
static func _join_fragments(pieces: Array[_Fragment]) -> String:
	var text: Array[String] = []
	for piece: _Fragment in pieces:
		text.append(piece._text)
	return "".join(text)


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
	var marker: String = "\uFDD0\uFDD1"
	if markup == MARKUP_MARKDOWN:
		while source.contains(marker):
			marker = "\uFDD0" + marker
	for piece: _Fragment in pieces:
		if piece._origin == _FragmentOrigin.SOURCE:
			text.append(escape_bbcode(piece._text) if markup == MARKUP_PLAIN else piece._text)
			continue
		var rendered: String = escape_bbcode(piece._text) if piece._origin == _FragmentOrigin.LITERAL else piece._text
		if markup == MARKUP_MARKDOWN:
			text.append(marker + str(values.size()) + ";")
			values.append(rendered)
		else:
			text.append(rendered)
	var result: String = "".join(text)
	if markup != MARKUP_MARKDOWN:
		return result
	result = markdown_to_bbcode(result)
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


## 仅当 token 非空且每个字符都由 _is_safe_token_character() 接受时返回 true。
## [br]
## @api private
static func _is_safe_token(token: String) -> bool:
	if token.is_empty():
		return false

	for index: int in range(token.length()):
		var character: String = token.substr(index, 1)
		if not _is_safe_token_character(character):
			return false
	return true


## 接受 ASCII 字母、数字、下划线、连字符和句点。
## [br]
## @api private
static func _is_safe_token_character(character: String) -> bool:
	return (
		(
			character >= "a"
			and character <= "z"
		)
		or (
			character >= "A"
			and character <= "Z"
		)
		or (
			character >= "0"
			and character <= "9"
		)
		or character == "_"
		or character == "-"
		or character == "."
	)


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
