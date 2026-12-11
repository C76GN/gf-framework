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
| 枚举 | [`Kind`](#member-gfrichtextvalue-enums-kind) | `enum Kind` |
| 方法 | [`token`](#member-gfrichtextvalue-methods-token) | `static func token(name: String) -> GFRichTextValue:` |
| 方法 | [`image`](#member-gfrichtextvalue-methods-image) | `static func image(path: String) -> GFRichTextValue:` |
| 方法 | [`bbcode`](#member-gfrichtextvalue-methods-bbcode) | `static func bbcode(source: String) -> GFRichTextValue:` |
| 方法 | [`get_kind`](#member-gfrichtextvalue-methods-get_kind) | `func get_kind() -> Kind:` |
| 方法 | [`is_image`](#member-gfrichtextvalue-methods-is_image) | `func is_image() -> bool:` |
| 方法 | [`get_value`](#member-gfrichtextvalue-methods-get_value) | `func get_value() -> String:` |

## 枚举

<a id="member-gfrichtextvalue-enums-kind"></a>

### `Kind`

- API：`public`
- 首次版本：`unreleased`

```gdscript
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
```

决定该值在格式化时如何投影到 Godot。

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

<a id="member-gfrichtextvalue-methods-bbcode"></a>

### `bbcode`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func bbcode(source: String) -> GFRichTextValue:
```

把可信的 Godot BBCode 作为一个值插入。只检查片段边界，标签语义由 Godot 解释。 边界不完整时整个输入按文字显示。调用方负责来源、资源及链接，动态文字需预先转义。

参数：

| 名称 | 说明 |
|---|---|
| `source` | 完整片段，不参与 GF 变量或 token 扫描。 |

返回：可直接插值或从解析器返回的富文本值。

<a id="member-gfrichtextvalue-methods-get_kind"></a>

### `get_kind`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_kind() -> Kind:
```

取得工厂检查后的值类型。

返回：最终渲染方式。无效 BBCode 返回 LITERAL。

<a id="member-gfrichtextvalue-methods-is_image"></a>

### `is_image`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func is_image() -> bool:
```

判断该值是否为图像。

返回：只有图像返回 true。

<a id="member-gfrichtextvalue-methods-get_value"></a>

### `get_value`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_value() -> String:
```

取得原始标记名、图像路径或 BBCode 片段。

返回：工厂方法接收的原始参数。
