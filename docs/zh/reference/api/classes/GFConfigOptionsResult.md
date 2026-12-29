# GFConfigOptionsResult

[API Reference](../index.md) / [Tools](../tools.md) / [类索引](index.md)

- 路径：`addons/gf/tools/config_pipeline/gf_config_options_result.gd`
- 模块：`Tools`
- 继承：`RefCounted`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`unreleased`

一次配置选项合成的结果。 先检查 success。失败时 options 为 null，不能传给构建、生成或写入入口。 成功的选项字典可自由使用 success、error、error_code 等业务字段。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 属性 | [`success`](#member-gfconfigoptionsresult-properties-success) | `var success: bool:` |
| 属性 | [`options`](#member-gfconfigoptionsresult-properties-options) | `var options: Variant:` |
| 属性 | [`error`](#member-gfconfigoptionsresult-properties-error) | `var error: String:` |
| 方法 | [`accepted`](#member-gfconfigoptionsresult-methods-accepted) | `static func accepted(values: Dictionary) -> GFConfigOptionsResult:` |
| 方法 | [`rejected`](#member-gfconfigoptionsresult-methods-rejected) | `static func rejected(reason: String = "") -> GFConfigOptionsResult:` |

## 属性

<a id="member-gfconfigoptionsresult-properties-success"></a>

### `success`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var success: bool:
```

本次合成是否成功。只读。

<a id="member-gfconfigoptionsresult-properties-options"></a>

### `options`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var options: Variant:
```

成功时为本次合成的 Dictionary，失败时为 null。仅在确认 success 后读取。

结构：

- `options`: Dictionary containing the effective stage settings, or null on failure.

<a id="member-gfconfigoptionsresult-properties-error"></a>

### `error`

- API：`public`
- 首次版本：`unreleased`

```gdscript
var error: String:
```

失败的原因。成功时为空字符串。

## 方法

<a id="member-gfconfigoptionsresult-methods-accepted"></a>

### `accepted`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func accepted(values: Dictionary) -> GFConfigOptionsResult:
```

封装已成功合成的选项。允许空字典、只读字典和强类型字典。

参数：

| 名称 | 说明 |
|---|---|
| `values` | 本次执行的有效参数。 |

返回：持有该字典的成功结果。

结构：

- `values`: Dictionary of project and framework options for one stage.

<a id="member-gfconfigoptionsresult-methods-rejected"></a>

### `rejected`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func rejected(reason: String = "") -> GFConfigOptionsResult:
```

拒绝本次合成。自定义扩展可提供项目诊断。

参数：

| 名称 | 说明 |
|---|---|
| `reason` | 失败原因。留空时报告 invalid_option_composition。 |

返回：不携带选项的失败结果。
