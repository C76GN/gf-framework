# GFMessageParametersValidationRule

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/config/validation/gf_message_parameters_validation_rule.gd`
- 模块：`Standard`
- 继承：`GFConfigValidationRule`
- API：`public`
- 类别：资源定义 (`resource_definition`)
- 首次版本：`unreleased`

逐行校验多语言消息声明，可挂在配置表 Schema 的 record_validation_rules。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 属性 | [`key_field`](#member-gfmessageparametersvalidationrule-properties-key_field) | `var key_field: StringName = &"id"` |
| 属性 | [`locales`](#member-gfmessageparametersvalidationrule-properties-locales) | `var locales: PackedStringArray = PackedStringArray()` |
| 属性 | [`contracts`](#member-gfmessageparametersvalidationrule-properties-contracts) | `var contracts: Dictionary = {}` |
| 属性 | [`variable_prefix`](#member-gfmessageparametersvalidationrule-properties-variable_prefix) | `var variable_prefix: String = "{{"` |
| 属性 | [`variable_suffix`](#member-gfmessageparametersvalidationrule-properties-variable_suffix) | `var variable_suffix: String = "}}"` |
| 属性 | [`token_prefix`](#member-gfmessageparametersvalidationrule-properties-token_prefix) | `var token_prefix: String = ":"` |
| 属性 | [`token_suffix`](#member-gfmessageparametersvalidationrule-properties-token_suffix) | `var token_suffix: String = ":"` |
| 属性 | [`escape_policy`](#member-gfmessageparametersvalidationrule-properties-escape_policy) | `var escape_policy: GFTextPlaceholders.EscapePolicy = GFTextPlaceholders.EscapePolicy.NONE` |
| 方法 | [`get_cache_evidence`](#member-gfmessageparametersvalidationrule-methods-get_cache_evidence) | `func get_cache_evidence() -> Dictionary:` |
| 方法 | [`describe`](#member-gfmessageparametersvalidationrule-methods-describe) | `func describe() -> Dictionary:` |
| 方法 | [`_get_default_rule_id`](#member-gfmessageparametersvalidationrule-methods-_get_default_rule_id) | `func _get_default_rule_id() -> StringName:` |
| 方法 | [`_validate_record`](#member-gfmessageparametersvalidationrule-methods-_validate_record) | `func _validate_record( record: Dictionary, context: Dictionary, report: Dictionary ) -> void:` |

## 属性

<a id="member-gfmessageparametersvalidationrule-properties-key_field"></a>

### `key_field`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var key_field: StringName = &"id"
```

用于取得消息名称的列。

<a id="member-gfmessageparametersvalidationrule-properties-locales"></a>

### `locales`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var locales: PackedStringArray = PackedStringArray()
```

存放每种语言译文的列名。

<a id="member-gfmessageparametersvalidationrule-properties-contracts"></a>

### `contracts`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var contracts: Dictionary = {}
```

每个词条的参数及允许缺译的语言。

结构：

- `contracts`: 词条映射到 required、optional、allow_missing_locales 三组名称。

<a id="member-gfmessageparametersvalidationrule-properties-variable_prefix"></a>

### `variable_prefix`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var variable_prefix: String = "{{"
```

与显示端一致的起始分隔符。

<a id="member-gfmessageparametersvalidationrule-properties-variable_suffix"></a>

### `variable_suffix`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var variable_suffix: String = "}}"
```

与显示端一致的结束分隔符。

<a id="member-gfmessageparametersvalidationrule-properties-token_prefix"></a>

### `token_prefix`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var token_prefix: String = ":"
```

与显示端一致的标记起始分隔符。

<a id="member-gfmessageparametersvalidationrule-properties-token_suffix"></a>

### `token_suffix`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var token_suffix: String = ":"
```

与显示端一致的标记结束分隔符。

<a id="member-gfmessageparametersvalidationrule-properties-escape_policy"></a>

### `escape_policy`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var escape_policy: GFTextPlaceholders.EscapePolicy = GFTextPlaceholders.EscapePolicy.NONE
```

与显示端 escape_policy 相同的语法策略。

## 方法

<a id="member-gfmessageparametersvalidationrule-methods-get_cache_evidence"></a>

### `get_cache_evidence`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_cache_evidence() -> Dictionary:
```

为此具体规则声明可复用的配置和文件依赖。

返回：本实现的缓存证据。

结构：

- `return`: GFConfigValidationRule.get_cache_evidence() 声明的 Dictionary。

<a id="member-gfmessageparametersvalidationrule-methods-describe"></a>

### `describe`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func describe() -> Dictionary:
```

返回使当前消息契约能够参与输入摘要的完整声明。

返回：规则描述。

结构：

- `return`: 基础规则字段以及 key_field、locales、contracts、variable_prefix、variable_suffix、token_prefix、token_suffix 和 escape_policy。

<a id="member-gfmessageparametersvalidationrule-methods-_get_default_rule_id"></a>

### `_get_default_rule_id`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _get_default_rule_id() -> StringName:
```

给消息参数规则分配固定标识。

返回：规则标识。

<a id="member-gfmessageparametersvalidationrule-methods-_validate_record"></a>

### `_validate_record`

- API：`protected`
- 首次版本：`unreleased`

```gdscript
func _validate_record( record: Dictionary, context: Dictionary, report: Dictionary ) -> void:
```

按词条声明核对每种语言的译文，并将缺失或未知参数写入对应单元格的问题列表。

参数：

| 名称 | 说明 |
|---|---|
| `record` | 包含词条和译文的作者记录。 |
| `context` | 当前表行的来源位置。 |
| `report` | 收集本条记录问题的验证报告。 |

结构：

- `record`: 词条列和 locales 指定的译文列。
- `context`: 可包含表名、行号、来源文件及工作表。
- `report`: GFConfigValidationReport 的 issues、错误和警告计数。
