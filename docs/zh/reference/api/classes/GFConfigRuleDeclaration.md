# GFConfigRuleDeclaration

[API Reference](../index.md) / [Standard](../standard.md) / [类索引](index.md)

- 路径：`addons/gf/standard/utilities/config/validation/gf_config_rule_declaration.gd`
- 模块：`Standard`
- 继承：`GFConfigValidationRule`
- API：`public`
- 类别：资源定义 (`resource_definition`)
- 首次版本：`unreleased`

编译后保存在表结构中的校验声明。 读取声明只需要程序标识和参数。执行校验时才从受信任的注册表创建独立规则。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 属性 | [`program_id`](#member-gfconfigruledeclaration-properties-program_id) | `var program_id: StringName` |
| 属性 | [`parameters`](#member-gfconfigruledeclaration-properties-parameters) | `var parameters: Dictionary = {}` |
| 方法 | [`register_program`](#member-gfconfigruledeclaration-methods-register_program) | `static func register_program(program: GDScript, identifier: StringName = &"") -> bool:` |
| 方法 | [`unregister_program`](#member-gfconfigruledeclaration-methods-unregister_program) | `static func unregister_program(program: GDScript) -> void:` |
| 方法 | [`describe`](#member-gfconfigruledeclaration-methods-describe) | `func describe() -> Dictionary:` |
| 方法 | [`validate_value`](#member-gfconfigruledeclaration-methods-validate_value) | `func validate_value(value: Variant, context: Dictionary = {}) -> Dictionary:` |
| 方法 | [`validate_record`](#member-gfconfigruledeclaration-methods-validate_record) | `func validate_record(record: Dictionary, context: Dictionary = {}) -> Dictionary:` |
| 方法 | [`validate_table`](#member-gfconfigruledeclaration-methods-validate_table) | `func validate_table(rows: Array[Dictionary], context: Dictionary = {}) -> Dictionary:` |

## 属性

<a id="member-gfconfigruledeclaration-properties-program_id"></a>

### `program_id`

- API：`public`

```gdscript
@export_storage
var program_id: StringName
```

程序的稳定标识，和业务诊断所用的 rule_id 分开。

<a id="member-gfconfigruledeclaration-properties-parameters"></a>

### `parameters`

- API：`public`

```gdscript
@export_storage
var parameters: Dictionary = {}
```

自定义规则的存储属性。通用字段由规则基类提供。

## 方法

<a id="member-gfconfigruledeclaration-methods-register_program"></a>

### `register_program`

- API：`public`

```gdscript
static func register_program(program: GDScript, identifier: StringName = &"") -> bool:
```

登记可用于执行声明的项目规则。同名不同实现不能覆盖已有登记。

参数：

| 名称 | 说明 |
|---|---|
| `program` | 支持无参数构造的校验脚本。 |
| `identifier` | 默认使用脚本路径。内部类需在编译和运行时使用相同的显式标识。 |

返回：实现与标识可用时返回 true。

<a id="member-gfconfigruledeclaration-methods-unregister_program"></a>

### `unregister_program`

- API：`public`

```gdscript
static func unregister_program(program: GDScript) -> void:
```

仅注销项目本次登记的实现。

参数：

| 名称 | 说明 |
|---|---|
| `program` | 已登记的校验脚本。 |

<a id="member-gfconfigruledeclaration-methods-describe"></a>

### `describe`

- API：`public`

```gdscript
func describe() -> Dictionary:
```

仅描述声明，不执行校验代码。

返回：声明摘要。

结构：

- `return`: Dictionary，包含基础规则字段、program_id 和 parameters。

<a id="member-gfconfigruledeclaration-methods-validate_value"></a>

### `validate_value`

- API：`public`

```gdscript
func validate_value(value: Variant, context: Dictionary = {}) -> Dictionary:
```

使用单独的规则实例校验字段。

参数：

| 名称 | 说明 |
|---|---|
| `value` | 字段值。 |
| `context` | 校验上下文。 |

返回：规则报告。程序不可用时返回错误。

结构：

- `context`: Dictionary，沿用 GFConfigValidationRule 的校验上下文。
- `return`: Dictionary，包含 ok、issues 等校验报告字段。

<a id="member-gfconfigruledeclaration-methods-validate_record"></a>

### `validate_record`

- API：`public`

```gdscript
func validate_record(record: Dictionary, context: Dictionary = {}) -> Dictionary:
```

使用单独的规则实例校验记录。

参数：

| 名称 | 说明 |
|---|---|
| `record` | 数据记录。 |
| `context` | 校验上下文。 |

返回：校验报告。

结构：

- `record`: Dictionary，字段名映射到业务值。
- `context`: Dictionary，沿用 GFConfigValidationRule 的校验上下文。
- `return`: Dictionary，包含 ok、issues 等校验报告字段。

<a id="member-gfconfigruledeclaration-methods-validate_table"></a>

### `validate_table`

- API：`public`

```gdscript
func validate_table(rows: Array[Dictionary], context: Dictionary = {}) -> Dictionary:
```

使用单独的规则实例校验整表。

参数：

| 名称 | 说明 |
|---|---|
| `rows` | 表记录列表。 |
| `context` | 校验上下文。 |

返回：校验报告。

结构：

- `rows`: Array[Dictionary]，每项为一条记录。
- `context`: Dictionary，沿用 GFConfigValidationRule 的校验上下文。
- `return`: Dictionary，包含 ok、issues 等校验报告字段。
