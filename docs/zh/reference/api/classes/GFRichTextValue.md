# GFRichTextValue

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/ui/gf_rich_text_value.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：值对象 (`value_object`)
- 首次版本：`unreleased`

可作为变量或标记解析结果传递的富文本值。普通字符串始终显示为文字。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`token`](#member-gfrichtextvalue-methods-token) | `static func token(name: String) -> GFRichTextValue:` |
| 方法 | [`image`](#member-gfrichtextvalue-methods-image) | `static func image(path: String) -> GFRichTextValue:` |
| 方法 | [`is_image`](#member-gfrichtextvalue-methods-is_image) | `func is_image() -> bool:` |
| 方法 | [`get_value`](#member-gfrichtextvalue-methods-get_value) | `func get_value() -> String:` |

## 方法

<a id="member-gfrichtextvalue-methods-token"></a>

### `token`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func token(name: String) -> GFRichTextValue:
```

直接引用项目标记，无需拼接分隔符。

参数：

| 名称 | 说明 |
|---|---|
| `name` | 传给 token_resolver 的完整名称。 |

返回：显式富文本值。

<a id="member-gfrichtextvalue-methods-image"></a>

### `image`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func image(path: String) -> GFRichTextValue:
```

插入一张独立的图像。

参数：

| 名称 | 说明 |
|---|---|
| `path` | Godot 图像路径。含方括号的路径无法用 BBCode 表示，将显示为文字。 |

返回：显式富文本值。

<a id="member-gfrichtextvalue-methods-is_image"></a>

### `is_image`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func is_image() -> bool:
```

判断该值是否为图像。

返回：图像返回 true，标记引用返回 false。

<a id="member-gfrichtextvalue-methods-get_value"></a>

### `get_value`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_value() -> String:
```

取得未经解释的标记名或图像路径。

返回：工厂方法接收的原始参数。
