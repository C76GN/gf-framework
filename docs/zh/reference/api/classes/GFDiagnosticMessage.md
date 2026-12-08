# GFDiagnosticMessage

[API Reference](../index.md) / [Kernel](../kernel.md) / [类索引](index.md)

- 路径：`addons/gf/kernel/core/gf_diagnostic_message.gd`
- 模块：`Kernel`
- 继承：`RefCounted`
- API：`public`
- 类别：值对象 (`value_object`)
- 首次版本：`unreleased`

一条可跨进程传递的 GF 诊断。生成者同时记录稳定标识、原始参数与供日志或 CLI 使用的消息。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`create`](#member-gfdiagnosticmessage-methods-create) | `static func create( id: String, source: String, arguments: Array = [] ) -> Dictionary:` |
| 方法 | [`messages`](#member-gfdiagnosticmessage-methods-messages) | `static func messages(diagnostics: Array[Dictionary]) -> Array[String]:` |
| 方法 | [`is_record`](#member-gfdiagnosticmessage-methods-is_record) | `static func is_record(value: Variant) -> bool:` |
| 方法 | [`raw_text`](#member-gfdiagnosticmessage-methods-raw_text) | `static func raw_text(value: Variant) -> String:` |
| 方法 | [`set_field`](#member-gfdiagnosticmessage-methods-set_field) | `static func set_field( report: Dictionary, field: String, value: Variant ) -> void:` |
| 方法 | [`get_field`](#member-gfdiagnosticmessage-methods-get_field) | `static func get_field( report: Dictionary, field: String, fallback: String = "" ) -> Variant:` |
| 方法 | [`append_record`](#member-gfdiagnosticmessage-methods-append_record) | `static func append_record( values: Array[String], bindings: Dictionary, record: Dictionary ) -> void:` |

## 方法

<a id="member-gfdiagnosticmessage-methods-create"></a>

### `create`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func create( id: String, source: String, arguments: Array = [] ) -> Dictionary:
```

以同一组参数生成原文和可本地化的记录。标识对应工具公开的词条键。

参数：

| 名称 | 说明 |
|---|---|
| `id` | 生产者命名空间中的诊断标识。 |
| `source` | 机器报告所使用的原文模板。 |
| `arguments` | 按模板顺序提供标量。子原因可显式传入另一条诊断记录。 |

返回：独立的纯数据记录，message 可直接写入原始日志。

结构：

- `arguments`: Array of format arguments. Nested GFDiagnosticMessage records retain their own id, arguments and message.
- `return`: Dictionary with id:String, arguments:Array and message:String. integer_arguments maps decimal indices to exact signed decimal integers. float_arguments maps decimal indices of finite floats to the 16 lowercase hex digits of their little-endian IEEE 754 binary64 bytes. Nested records use the same shape.

<a id="member-gfdiagnosticmessage-methods-messages"></a>

### `messages`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func messages(diagnostics: Array[Dictionary]) -> Array[String]:
```

从一组诊断导出原文，保留产生顺序与重复项。

参数：

| 名称 | 说明 |
|---|---|
| `diagnostics` | 同一次操作产生的诊断。 |

返回：对应的原始消息。

结构：

- `diagnostics`: Array of GFDiagnosticMessage records.

<a id="member-gfdiagnosticmessage-methods-is_record"></a>

### `is_record`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func is_record(value: Variant) -> bool:
```

检查动态值是否符合诊断记录的最小协议。

参数：

| 名称 | 说明 |
|---|---|
| `value` | 待检查的原文或结构化记录。 |

返回：值包含类型正确的 id、arguments 和 message 时为 true。

结构：

- `value`: Variant accepting any value.

<a id="member-gfdiagnosticmessage-methods-raw_text"></a>

### `raw_text`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func raw_text(value: Variant) -> String:
```

读取日志使用的原文。项目提供的字符串按原值返回。

参数：

| 名称 | 说明 |
|---|---|
| `value` | 原文或结构化记录。 |

返回：生产者提供的原文。

结构：

- `value`: Variant accepting String or a GFDiagnosticMessage record.

<a id="member-gfdiagnosticmessage-methods-set_field"></a>

### `set_field`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func set_field( report: Dictionary, field: String, value: Variant ) -> void:
```

为原有字符串字段同时写入原文和可选诊断。重新写入自由文字会清除旧的绑定。

参数：

| 名称 | 说明 |
|---|---|
| `report` | 拥有该消息字段的报告。 |
| `field` | 原始字符串字段名。 |
| `value` | 自由文字或由 create 生成的记录。 |

结构：

- `report`: Dictionary mutated in place.
- `value`: Variant accepting String or a GFDiagnosticMessage record.

<a id="member-gfdiagnosticmessage-methods-get_field"></a>

### `get_field`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func get_field( report: Dictionary, field: String, fallback: String = "" ) -> Variant:
```

取出可继续传给父报告的原始参数或不透明的自由文字。

参数：

| 名称 | 说明 |
|---|---|
| `report` | 含消息字段的报告。 |
| `field` | 原始字符串字段名。 |
| `fallback` | 缺少字段时返回的原文。 |

返回：有效且属于当前消息的记录，或原文。

结构：

- `report`: Dictionary with an optional field-specific diagnostic.
- `return`: Variant containing a GFDiagnosticMessage record or String.

<a id="member-gfdiagnosticmessage-methods-append_record"></a>

### `append_record`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func append_record( values: Array[String], bindings: Dictionary, record: Dictionary ) -> void:
```

按消息位置保存参数绑定，保留重复项和原有字符串列表的顺序。

参数：

| 名称 | 说明 |
|---|---|
| `values` | 原始消息列表。 |
| `bindings` | 此列表专用的参数绑定。 |
| `record` | 生产者生成的诊断。 |

结构：

- `bindings`: Dictionary keyed by decimal list index. Values are GFDiagnosticMessage records.
- `record`: GFDiagnosticMessage record.
