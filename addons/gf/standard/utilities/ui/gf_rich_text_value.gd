## 可作为变量或标记解析结果传递的富文本值。普通字符串始终显示为文字。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since unreleased
class_name GFRichTextValue
extends RefCounted


# --- 私有变量 ---

## 是否为图像。
## [br]
## @api private
var _image: bool = false

## 标记名或图像资源路径。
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
	value._image = false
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
	value._image = true
	value._value = path
	return value


## 判断该值是否为图像。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 图像返回 true，标记引用返回 false。
func is_image() -> bool:
	return _image


## 取得未经解释的标记名或图像路径。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 工厂方法接收的原始参数。
func get_value() -> String:
	return _value
