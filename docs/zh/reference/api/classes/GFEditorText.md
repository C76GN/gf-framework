# GFEditorText

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/editor/gf_editor_text.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：编辑器 API (`editor_api`)
- 首次版本：`unreleased`

GF 编辑器文案目录。控件按稳定键读取当前作者语言下的译文，启用工具可随包提供默认词表，项目可逐键覆盖。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`text`](#member-gfeditortext-methods-text) | `static func text(key: String, locale: String = "") -> String:` |
| 方法 | [`get_language`](#member-gfeditortext-methods-get_language) | `static func get_language() -> String:` |
| 方法 | [`present_diagnostic`](#member-gfeditortext-methods-present_diagnostic) | `static func present_diagnostic(diagnostic: Dictionary, locale: String = "") -> String:` |

## 方法

<a id="member-gfeditortext-methods-text"></a>

### `text`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func text(key: String, locale: String = "") -> String:
```

查询一个公开键。语言留空时使用编辑器偏好，缺译依次查找父语言及英文。 找不到键时返回键本身，便于定位缺失的目录项。

参数：

| 名称 | 说明 |
|---|---|
| `key` | GF 或项目的稳定文案键，或已启用工具的“扩展ID:本地键”。 |
| `locale` | 可选的 Godot 语言标识，如 zh_CN 或 en。 |

返回：未格式化的显示模板，可将原始路径、名称或数值填入占位符。

<a id="member-gfeditortext-methods-get_language"></a>

### `get_language`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func get_language() -> String:
```

返回这次编辑会话使用的语言。项目的游戏语言由 Godot 独立管理。

返回：规范化后的编辑器语言标识。

<a id="member-gfeditortext-methods-present_diagnostic"></a>

### `present_diagnostic`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func present_diagnostic(diagnostic: Dictionary, locale: String = "") -> String:
```

按诊断标识选择译文，并按顺序放入生成者记录的参数。未知标识使用记录中的原文。

参数：

| 名称 | 说明 |
|---|---|
| `diagnostic` | GFDiagnosticMessage.create() 生成的记录，可来自同一操作的 JSON 报告。 |
| `locale` | 指定语言，留空使用编辑器偏好。 |

返回：保留路径、名称和数值参数的显示消息。

结构：

- `diagnostic`: Dictionary with id:String, arguments:Array and message:String. Optional integer_arguments and float_arguments carry the exact values recorded by GFDiagnosticMessage.create(). Nested records follow the same schema.
