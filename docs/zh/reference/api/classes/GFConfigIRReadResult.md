# GFConfigIRReadResult

[API Reference](../index.md) / [Tools](../tools.md) / [类索引](index.md)

- 路径：`addons/gf/tools/config_pipeline/gf_config_ir_read_result.gd`
- 模块：`Tools`
- 继承：`RefCounted`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`unreleased`

仅在成功时提供独立的 IR 读取值。 未声明的可选 Schema 是合法的空值。错误和任意业务键都不参与成功判定。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 属性 | [`success`](#member-gfconfigirreadresult-properties-success) | `var success: bool:` |
| 属性 | [`value`](#member-gfconfigirreadresult-properties-value) | `var value: Variant:` |
| 属性 | [`error`](#member-gfconfigirreadresult-properties-error) | `var error: String:` |

## 属性

<a id="member-gfconfigirreadresult-properties-success"></a>

### `success`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var success: bool:
```

读取本身是否成功。请在访问 value 前先检查。

<a id="member-gfconfigirreadresult-properties-value"></a>

### `value`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var value: Variant:
```

本次读取的独立值。失败时为 null。

结构：

- `value`: Array of records, Schema, Dictionary or null according to the read method.

<a id="member-gfconfigirreadresult-properties-error"></a>

### `error`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var error: String:
```

失败原因，成功时为空字符串。
