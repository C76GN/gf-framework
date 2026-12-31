# 索引与跨表引用

## 索引声明

需要表达唯一键或跨表关系时，可以在 `GFConfigTableSchema.indexes` 中加入 `GFConfigTableIndexDefinition`，在 `references` 中加入 `GFConfigTableReference`。唯一索引会参与单表校验；跨表引用由 `GFConfigReferenceResolver.validate_tables()` 在多表上下文中检查。

## 配置值和资源引用 {#compiled-references}

两名角色共用成长规则时，把规则存到 `growth` 表，两条角色记录都写 `growth_id = 1001`。在角色表 Schema 的 `references` 中添加一个 `GFConfigTableReference`，将 `source_fields = ["growth_id"]` 指向 `target_table_name = &"growth"`、`target_fields = ["id"]`。导表时缺少规则 1001 会阻止发布。游戏可直接使用 `growth.get_record(hero.growth_id)` 读取规则。调整表的注册顺序不会改变引用。

- 字段按值声明。标量、Packed 数组、数组和字典保留类型、顺序及只读约束。业务扩展用主键表达关系，切勿把对象地址或两次读取间的 `is_same()` 结果当作业务 ID。
- 表记录、默认值、元数据和来源映射只接收声明数据。保留类型、顺序和同一次物化中的局部共享。下一次读取或另一个目标会得到独立的可写结果。不能用内存地址表示跨表关系。
- Godot 原生 `Curve`、`Gradient` 等按有序存储字段还原，临时 getter 的结果按值核验。独立文件保留路径，导出时核验文件和内存内容。要把当前编辑结果作为内嵌值，请显式提供不带文件路径的独立副本。消费目标裁剪 Schema 时生成新的内嵌声明，完整发布仍保留原 Schema 的外部引用。
- Reader、Layout、Validator、Target 和 Writer 仍可执行项目逻辑。编译器只从 Schema 的规则字段采集校验声明。不要把校验器实例或规则数组当成行数据、元数据传入。

### 把项目资源转换为配置值

项目有一个 `GrowthSettings` 资源，赋值时会复制或整理数组。请让项目 Reader 在向表交出记录之前读取整理后的值。下面的适配函数只采集一份成长声明。

```gdscript
func growth_record(settings: GrowthSettings) -> Dictionary:
    return {"id": settings.growth_id, "levels": settings.levels}
```

把这条记录放入 `growth` 表。角色表保留 `growth_id`，游戏或项目 Writer 需要业务对象时再构造。若运行时应跟随独立文件更新，可在 Schema 中声明资源路径字段，保存稳定地址并用资源路径规则检查。Reader 读取的外部文件仍须声明为输入依赖。

直接把带业务脚本的对象放入 IR 将得到 `ir_resource_adapter_required`，包括任意层级的容器和自定义 Schema 子类。即使该对象能无参构造，也须先提取数据。构建时将自定义 Schema 转换为框架的 Schema 与列声明。不可还原的字段、循环和运行时句柄依然会阻止交付。

## 从作者校验规则迁移到编译声明 {#compiled-rules}

作者仍在 Schema 中配置 `GFConfigValidationRule`。编译器采集字段、元素、记录和整表规则的程序标识、规则 ID、启用状态、级别、空值策略、元数据和存储属性。只有导出控制和校验逻辑用到的普通变量请留在脚本中。参与校验的项目参数使用 `@export` 或 `@export_storage` 声明，遵守与记录相同的数据约束。原生 Curve、Gradient 等由资源适配器处理。

IR 和数据库里的规则是 `GFConfigRuleDeclaration`。读取、描述或再次物化不会构造项目校验器。含转换规则的外置 Schema 或列会生成随库内嵌的派生声明，以免重载时重新引入作者脚本。修改这类文件后需要重新导表。无需转换的完整外置 Schema 保留原引用。

例如原先用 `rule.require_knot` 读取项目参数，可在交付侧改为以下写法。

```gdscript
var rule: GFConfigRuleDeclaration = column.validation_rules[0]
var required: bool = rule.parameters[&"require_knot"]
```

内置程序由 GF 提供。只查询记录的游戏无需登记项目程序。需要对交付数据再次执行项目校验时，在项目启动代码中登记脚本。默认程序标识为脚本路径，声明本身没有加载任意路径的权限。

```gdscript
const SceneRole = preload("res://rules/scene_role.gd")

func install_rules() -> bool:
    return GFConfigRuleDeclaration.register_program(SceneRole)

func uninstall_rules() -> void:
    GFConfigRuleDeclaration.unregister_program(SceneRole)
```

内部类或使用业务别名的程序，要在**作者规则**上保存 `program_id`。该字段选择程序，`rule_id` 用来定位业务错误。登记只让当前进程能够解析已声明的程序，不参与编译时的名称选择。请保持独立脚本的默认路径，或像下面这样在作者配置和执行端使用相同的名称。

```gdscript
var rule := LevelRules.Entry.new()
rule.program_id = &"levels.entry.v1"
schema.table_validation_rules.append(rule)
# 需要显式复验数据库的进程还要检查登记结果。
var installed := GFConfigRuleDeclaration.register_program(LevelRules.Entry, rule.program_id)
```

校验程序须支持无参构造。先保存作者声明，再重启后台作业。宿主已为此脚本登记不同名称时，先解除旧登记并修正声明。登记冲突会返回 `false`。加载数据库无需业务代码，显式执行却缺少程序时返回 `rule_program_unavailable`。

每次值、元素或记录校验使用独立的临时实例，执行过程中的成员变化不会写回作者声明或交付物。依靠成员变量保存上一行、余额或去重集合的规则，请迁至 `_validate_table(rows, context, report)`，在一次整表调用内维护状态，按项目定义的行序比较。进程全局变量、时钟和未声明的外部读取仍由项目负责。

编译器契约 23 更新了输入凭据。重导数据库和清单，重新取得审核摘要，勿沿用旧作业终态。回退时一起恢复旧数据库、清单及其配套运行版本。

### 持久化规则参数

作者可以使用 Godot 资源编辑规则。编译器把规则标识、字段和元数据转成数据声明。运行时读取数据库无需项目校验脚本。执行规则之前仍需按上面的方式登记程序。

- `parameters` 和规则的 `metadata` 共同记录参数值、数组元素类型、字典键值类型、只读状态和局部引用。读取时只允许引用已完成的值，缺项、循环引用、类型不符均不能按默认值执行。两处引用同一个额度时，复制 Schema、导出或打包都只保留一份额度。相同内容的独立数组仍然独立。
- 表间关系使用稳定的业务键，优先级用数组表达。局部编号只在单条规则内有效。不要用对象地址作为业务标识。
- `Curve`、`Gradient` 等原生资源走资源适配。项目脚本类型不能进入值声明，空的 `Array[Piece]` 和 `Dictionary[String, Piece]` 也会引用业务脚本。请转换为原生值或业务键。
- 使用 `rule.metadata` 保存有类型的附加参数。`Object.set_meta()` 由引擎单独保存。原生资源交付拒绝这里的强类型容器，包括嵌套在调色板等原生资源的附加属性中的容器，防止导出 PCK 时丢失类型。承载无法保真的跨边界共享、只读状态或顺序时，暂存核验也会拒绝替换原文件。
- 升级后从作者输入重新导出数据库和清单。保留 Godot 的文本资源转二进制选项即可。需要为项目自定义规则验证打包结果时，分别冷读文本、二进制和发布包，检查同一组合法与非法数据。

使用 `godot --headless --script res://tools/benchmarks/config_ir.gd` 可比较 1,000、2,000、4,000 行不同值、独立空数组、等值独立数组和共享数组的 IR 封存与读取耗时。每组输出三次测量的中位数。计时结束后核验行内容和引用隔离。大量独立等值容器仍可能触发平方级比较，请在相同引擎和机器上对照。

### 绑定完整的规则参数

执行声明时，框架先按登记程序的存储属性核对全部参数名和类型，再物化独立的参数、元数据和原生资源。外部资源保留文件路径。同一次绑定中的共享容器和只读状态保留，修改本次可写值不会改动声明。默认按程序属性声明顺序赋值。若属性之间有依赖，可在 `_bind_parameters` 中先校验整组参数，再按业务要求一次完成赋值。例如上下限必须一起生效时可写成以下形式。

```gdscript
@export_storage var minimum: int = 1
@export_storage var maximum: int = 7

func _bind_parameters(values: Dictionary) -> bool:
    if values.minimum > values.maximum:
        return false
    minimum = values.minimum
    maximum = values.maximum
    return true
```

框架会重新核对实际存储字段。参数缺少、多余、类型不符、钩子拒绝或 setter 改写参数时，校验返回 `rule_parameter_mismatch`，不会以默认值继续。钩子只处理本实例，项目应避免产生外部副作用。

参数名与值按名称对应，文件中的参数名排列不决定赋值顺序。需要依次试用的档位应写成 `[7, 20, 99]`。业务字典表示映射，勿借助首个键表达优先级。GF 发布原生资源时在替换前核验暂存文件。若嵌套映射被重排、局部共享被拆开、只读状态丢失或外部引用改变，则拒绝发布并保留旧文件。直接调用 Godot 的 `ResourceSaver.save()` 不经过这项交付检查。

## 运行时查询

如果表数据保存为 `GFConfigTableResource`，`schema.indexes` 还可以作为运行时命名索引来源。调用 `rebuild_indexes()` 会把索引缓存写入 `records_by_index`，适合随 `.tres/.res` 一起保存；缓存为空时，`get_index_record()` 和 `get_index_records()` 会按 schema 临时构建查询结果。

## 跨表引用

`GFConfigTableReference.source_mode` 默认为 `SourceMode.FIELDS`，把来源字段的完整值组成单字段键或复合键。`resolve_record_references()` 只处理这一模式，可把一条记录的引用解析为目标记录副本。GF 只理解字段、键和报告结构，表关系及其业务含义由项目声明。

如果多张表已经聚合到 `GFConfigDatabaseResource`，可以直接调用 `validate_database()`，它会复用 `GFConfigReferenceResolver.validate_tables()` 检查整包 schema、表数据和跨表引用。

```gdscript
var unique_index := GFConfigTableIndexDefinition.new()
unique_index.index_id = &"item_variant"
unique_index.field_names = PackedStringArray(["item_id", "variant"])
unique_index.unique = true
item_schema.indexes.append(unique_index)

var reference := GFConfigTableReference.new()
reference.source_fields = PackedStringArray(["item_id"])
reference.target_table_name = &"items"
reference.target_fields = PackedStringArray(["id"])
owner_schema.references.append(reference)

var report := GFConfigReferenceResolver.validate_tables({
	&"items": item_rows,
	&"owners": owner_rows,
}, [item_schema, owner_schema])

var table := GFConfigTableResource.new()
table.table_name = &"items"
table.schema = item_schema
table.records = item_rows
table.rebuild_indexes()

var key := table.make_index_key(&"item_variant", {
	"item_id": 1001,
	"variant": "normal",
})
var item := table.get_index_record(&"item_variant", key)
```

## 数组元素引用

当一个字段保存多个目标 ID 时，把 `source_mode` 设为 `SourceMode.ARRAY_ELEMENTS`。此模式要求 `source_fields` 恰好包含一个字段；`target_fields` 可以显式指定一个字段，也可以留空以使用目标 schema 的 `id_field`。它逐项校验一维 `Array`，每个元素匹配一个目标键。

下面的内存记录示例检查 `collections.catalog_ids` 中每个值是否存在于 `catalog.id`：

```gdscript
var catalog_rows: Array[Dictionary] = [{"id": 101}, {"id": 102}]
var collection_rows: Array[Dictionary] = [
	{"id": 7, "catalog_ids": [101, 102, 999]},
]
var catalog_schema: GFConfigTableSchema = GFConfigTableSchema.infer_from_records(
	&"catalog", catalog_rows
)
var collection_schema: GFConfigTableSchema = GFConfigTableSchema.infer_from_records(
	&"collections", collection_rows
)

var catalog_reference: GFConfigTableReference = GFConfigTableReference.new()
catalog_reference.source_mode = GFConfigTableReference.SourceMode.ARRAY_ELEMENTS
catalog_reference.source_fields = PackedStringArray(["catalog_ids"])
catalog_reference.target_table_name = &"catalog"
catalog_reference.required = true
catalog_reference.allow_null_values = false
# target_fields 留空，使用 catalog_schema.id_field。
collection_schema.references = [catalog_reference]

var schemas: Array[GFConfigTableSchema] = [catalog_schema, collection_schema]
var reference_report: Dictionary = GFConfigReferenceResolver.validate_tables({
	&"catalog": catalog_rows,
	&"collections": collection_rows,
}, schemas)
```

`999` 没有匹配目标，报告中的 issue 包含以下字段：

```json
{
  "kind": "missing_reference",
  "table_name": "collections",
  "row_key": 7,
  "field": "catalog_ids",
  "element_index": 2,
  "value": 999
}
```

`field` 始终是原字段名，`element_index` 从 `0` 开始；读取报告时无需拆解 `catalog_ids[2]` 这样的拼接字段名。重复值按各自位置检查，例如 `[999, 999]` 会分别报告位置 `0` 和 `1`。

下表以引用声明有效、目标表存在为前提；独立的 schema 校验仍然生效。

| 来源情况 | `required=true` | `required=false` |
| --- | --- | --- |
| 来源字段缺失 | `missing_reference_value` | 允许缺失 |
| 空 `Array` | 通过 | 通过 |
| 合法元素匹配目标键 | 通过 | 通过 |
| 合法元素没有匹配目标键 | `missing_reference`，包含元素位置和值 | 允许未匹配 |
| 来源不是 `Array`，包括整个字段为 `null` | `invalid_reference_value` | `invalid_reference_value` |
| 元素类型非法，或 `null` 元素被禁止 | `invalid_reference_element`，包含元素位置和值 | `invalid_reference_element`，包含元素位置和值 |

元素支持 `bool`、`int`、有限 `float`、`String` 和 `StringName`。引用匹配不转换类型，例如整数 `101`、浮点数 `101.0`、字符串 `"101"` 与 `StringName` 值 `&"101"` 是不同的键。嵌套数组、Dictionary、PackedArray、对象等值不属于元素支持范围；PackedArray 也不能作为来源容器。

`allow_null_values` 默认为 `true`，在数组模式下只控制元素能否为 `null`。这个元素仍作为键参与匹配：当 `required=true` 且目标不存在 `null` 键时，仍报 `missing_reference`；它不会跳过必需引用。设置为 `false` 时，`null` 元素报 `invalid_reference_element`。整个字段为 `null` 在两种设置下都不是合法数组。

`duplicate_reference()`、`describe()` 以及 Resource 保存与加载都会保留 `source_mode`。未显式指定 `reference_id` 时，数组模式生成的标识形如 `catalog_ids[]->catalog`，与字段模式分开。数组模式只提供引用校验，`make_source_key()` 返回空字符串，`resolve_record_references()` 跳过该模式；需要读取目标记录时，由项目使用已有表查询入口组织结果。
