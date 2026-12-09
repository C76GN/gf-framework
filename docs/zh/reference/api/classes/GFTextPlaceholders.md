# GFTextPlaceholders

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/foundation/text/gf_text_placeholders.gd`
- 模块：`Standard`
- 继承：`RefCounted`
- API：`public`
- 类别：运行时服务 (`runtime_service`)
- 首次版本：`unreleased`

以项目选择的语法扫描原始模板，偏移和区间均以 Unicode 字符计数。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 枚举 | [`EscapePolicy`](#member-gftextplaceholders-enums-escapepolicy) | `enum EscapePolicy` |
| 枚举 | [`Scope`](#member-gftextplaceholders-enums-scope) | `enum Scope` |
| 方法 | [`parse`](#member-gftextplaceholders-methods-parse) | `static func parse( text: String, options: Dictionary = {}, scope: Scope = Scope.ALL ) -> Array[Dictionary]:` |

## 枚举

<a id="member-gftextplaceholders-enums-escapepolicy"></a>

### `EscapePolicy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum EscapePolicy {
	## 保留原文中的反斜杠。
	NONE,
	## 允许转义完整占位符与反斜杠。
	BACKSLASH,
}
```

默认将反斜杠作为普通字符。BACKSLASH 允许转义完整占位符和反斜杠本身。

<a id="member-gftextplaceholders-enums-scope"></a>

### `Scope`

- API：`public`
- 首次版本：`unreleased`

```gdscript
enum Scope {
	## 同时识别变量和标记。
	ALL,
	## 只识别变量。
	VARIABLES,
	## 只识别标记。
	TOKENS,
}
```

选择这次要识别的原模板语法，不改变项目配置的分隔符。

## 方法

<a id="member-gftextplaceholders-methods-parse"></a>

### `parse`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func parse( text: String, options: Dictionary = {}, scope: Scope = Scope.ALL ) -> Array[Dictionary]:
```

在原模板上识别文字、变量及标记。标记中的变量保留为独立子片段。

参数：

| 名称 | 说明 |
|---|---|
| `text` | 原模板。 |
| `options` | 分隔符和转义策略。 |
| `scope` | 本次需要识别的模板结构。 |

返回：按原文顺序排列的片段。

结构：

- `options`: variable_prefix、variable_suffix、token_prefix、token_suffix 和 escape_policy。空分隔符关闭对应语法。
- `return`: 每项含 kind（text、variable 或 token）、text 和 offset。转义文字另含 literal，标记另含 parts。
