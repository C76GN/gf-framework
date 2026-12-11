## 可作为变量或标记解析结果传递的富文本值。普通字符串始终显示为文字。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since unreleased
class_name GFRichTextValue
extends RefCounted


# --- 枚举 ---

## 决定该值在格式化时如何投影到 Godot。
## [br]
## @api public
## [br]
## @since unreleased
enum Kind {
	## 调用项目的 token 解析器。
	TOKEN,
	## 独立图像。
	IMAGE,
	## 交给 Godot 的完整 BBCode。
	BBCODE,
	## 边界无效，保留原文供字面显示。
	LITERAL,
}


# --- 私有变量 ---

## 工厂确定的渲染方式。
## [br]
## @api private
var _kind: Kind = Kind.TOKEN

## 标记名、图像资源路径或原始片段。
## [br]
## @api private
var _value: String


# --- 公共方法 ---

## 直接引用项目标记，无需拼接分隔符。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param name: 传给 token_resolver 的完整名称。
## [br]
## @return: 显式富文本值。
static func token(name: String) -> GFRichTextValue:
	var value: GFRichTextValue = GFRichTextValue.new()
	value._value = name
	return value


## 插入一张独立的图像。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param path: Godot 图像路径。含方括号的路径无法用 BBCode 表示，将显示为文字。
## [br]
## @return: 显式富文本值。
static func image(path: String) -> GFRichTextValue:
	var value: GFRichTextValue = GFRichTextValue.new()
	value._kind = Kind.IMAGE
	value._value = path
	return value


## 把可信的 Godot BBCode 作为一个值插入。只检查片段边界，标签语义由 Godot 解释。
## 边界不完整时整个输入按文字显示。调用方负责来源、资源及链接，动态文字需预先转义。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param source: 完整片段，不参与 GF 变量或 token 扫描。
## [br]
## @return: 可直接插值或从解析器返回的富文本值。
static func bbcode(source: String) -> GFRichTextValue:
	var value: GFRichTextValue = GFRichTextValue.new()
	value._kind = Kind.BBCODE if _is_closed(source) else Kind.LITERAL
	value._value = source
	return value


## 取得工厂检查后的值类型。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 最终渲染方式。无效 BBCode 返回 LITERAL。
func get_kind() -> Kind:
	return _kind


## 判断该值是否为图像。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 只有图像返回 true。
func is_image() -> bool:
	return _kind == Kind.IMAGE


## 取得原始标记名、图像路径或 BBCode 片段。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 工厂方法接收的原始参数。
func get_value() -> String:
	return _value


# --- 私有/辅助方法 ---

## 仅检查插入点两侧的边界。保持原始标签和参数供 Godot 或项目自定义效果读取。
## [br]
## @api private
static func _is_closed(source: String) -> bool:
	var stack: Array[String] = []
	var start: int = source.find("[")
	while start >= 0:
		var end: int = _tag_end(
			source,
			start + 1
		)
		if end < 0:
			return false
		var tag: String = source.substr(
			start + 1,
			end - start - 1
		)
		if tag.begins_with("/"):
			if stack.is_empty() or stack.pop_back() != tag.substr(1):
				return false
		else:
			var tag_name: String = tag.get_slice(" ", 0).get_slice("=", 0)
			var parent: String = stack.back() if not stack.is_empty() else ""
			if (tag_name == "cell") != (parent == "table"):
				return false
			if not _valid_opener(tag, tag_name):
				return false
			if not _is_singleton(tag_name):
				stack.append(tag_name)
		start = source.find(
			"[",
			end + 1
		)
	return stack.is_empty()


## Godot 允许引号内出现右括号。含嵌套左括号的标签头在未安装自定义效果时可能被引擎重新解释。
## [br]
## @api private
static func _tag_end(source: String, start: int) -> int:
	var quote: int = 0
	for index: int in range(
		start,
		source.length()
	):
		var ch: int = source.unicode_at(index)
		if quote != 0:
			if ch == quote:
				quote = 0
		elif ch == 34 or ch == 39:
			quote = ch
		elif ch == 91:
			return -1
		elif ch == 93:
			return index
	return -1


## Godot 直接写入字符、换行或分隔线的标签不会压入样式栈。
## [br]
## @api private
static func _is_singleton(tag_name: String) -> bool:
	return tag_name in [
		"lb",
		"rb",
		"br",
		"char",
		"hr",
		"lrm",
		"rlm",
		"lre",
		"rle",
		"lro",
		"rlo",
		"pdf",
		"alm",
		"lri",
		"rli",
		"fsi",
		"pdi",
		"zwj",
		"zwnj",
		"wj",
		"shy",
	]


## 原生开标签必须实际建立与闭标签同名的作用域。这里只区分开头形式，不解释颜色、字体或效果参数。
## 自定义效果使用 Godot 的「名称 + 空格分隔选项」形式。
## [br]
## @api private
static func _valid_opener(tag: String, tag_name: String) -> bool:
	if (
		tag_name.is_empty()
		or tag_name.begins_with("/")
		or tag_name.contains('"')
		or tag_name.contains("'")
	):
		return false
	match tag_name:
		"b", "i", "code", "center", "fill", "left", "right", "indent":
			return tag == tag_name
		"char", "table", "color", "bgcolor", "fgcolor", "lang", "hint", "outline_color", "outline_size", "font_size", "opentype_features", "otf":
			return tag.begins_with(tag_name + "=")
		"ul":
			return tag == tag_name or tag.begins_with("ul bullet=")
		"ol":
			return tag in [
				"ol",
				"ol type=1",
				"ol type=a",
				"ol type=A",
				"ol type=i",
				"ol type=I",
			]
		"u", "s", "p":
			return tag == tag_name or tag.begins_with(tag_name + " ")
		"url", "cell", "font", "dropcap", "img", "hr", "fade", "shake", "wave", "tornado", "rainbow", "pulse":
			return true
	if _is_singleton(tag_name):
		return tag == tag_name
	# Godot 为这些原生标签保留了整个前缀，不能将其误认为同名的项目效果。
	for prefix: String in [
		"font",
		"dropcap",
		"img",
		"hr",
	]:
		if tag_name.begins_with(prefix):
			return false
	return (
		not tag.contains("[")
		and (
			tag == tag_name
			or tag.begins_with(tag_name + " ")
		)
	)
