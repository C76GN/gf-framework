# GFConfigPipelineTargetStage

[API Reference](../index.md) / [Tools](../tools.md) / [类索引](index.md)

- 路径：`addons/gf/tools/config_pipeline/gf_config_pipeline_target_stage.gd`
- 模块：`Tools`
- 继承：`RefCounted`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`9.0.0`

Config Pipeline 的内置目标物化阶段。 只接受版本化 IR，并将其物化为 GFConfigTableResource、GFConfigDatabaseResource 或 JSON 兼容数据。 Target 不读取来源，也不重新推导 schema 或解释项目业务语义。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 常量 | [`STAGE_ID`](#member-gfconfigpipelinetargetstage-constants-stage_id) | `const STAGE_ID: String = "gf.config.target.godot_resource"` |
| 常量 | [`IMPLEMENTATION_VERSION`](#member-gfconfigpipelinetargetstage-constants-implementation_version) | `const IMPLEMENTATION_VERSION: int = 5` |
| 方法 | [`write_custom_format`](#member-gfconfigpipelinetargetstage-methods-write_custom_format) | `func write_custom_format( _database: GFConfigDatabaseResource, _output_path: String, output_format: StringName, _options: Dictionary ) -> Dictionary:` |
| 方法 | [`materialize_table`](#member-gfconfigpipelinetargetstage-methods-materialize_table) | `func materialize_table(table_ir: GFConfigPipelineTableIR, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`materialize_database`](#member-gfconfigpipelinetargetstage-methods-materialize_database) | `func materialize_database(compilation_ir: GFConfigPipelineIR, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`project_database`](#member-gfconfigpipelinetargetstage-methods-project_database) | `func project_database( compilation_ir: GFConfigPipelineIR, target: GFConfigPipelineConsumerTarget, options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`make_database_export`](#member-gfconfigpipelinetargetstage-methods-make_database_export) | `func make_database_export(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`make_database_json`](#member-gfconfigpipelinetargetstage-methods-make_database_json) | `func make_database_json(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`get_stage_descriptor`](#member-gfconfigpipelinetargetstage-methods-get_stage_descriptor) | `func get_stage_descriptor() -> Dictionary:` |

## 常量

<a id="member-gfconfigpipelinetargetstage-constants-stage_id"></a>

### `STAGE_ID`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
const STAGE_ID: String = "gf.config.target.godot_resource"
```

Target 阶段的稳定实现标识。

<a id="member-gfconfigpipelinetargetstage-constants-implementation_version"></a>

### `IMPLEMENTATION_VERSION`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
const IMPLEMENTATION_VERSION: int = 5
```

Target 阶段的实现版本；改变 Resource 或 JSON 物化语义时递增。

## 方法

<a id="member-gfconfigpipelinetargetstage-methods-write_custom_format"></a>

### `write_custom_format`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func write_custom_format( _database: GFConfigDatabaseResource, _output_path: String, output_format: StringName, _options: Dictionary ) -> Dictionary:
```

项目输出格式的写入入口。内置资源和 JSON 在标准写入器处理。

参数：

| 名称 | 说明 |
|---|---|
| `_database` | 已校验、按目标裁剪的数据库。 |
| `_output_path` | 通过输出路径策略的资源 URI。 |
| `output_format` | 目标声明的格式名称。 |
| `_options` | 本次文件写入选项。实现必须遵守 dry_run、覆盖策略和输出预算，只写声明路径。 |

返回：产物写入报告。

结构：

- `_options`: Dictionary，可含 dry_run、allow_unowned_overwrite、overwrite_existing。
- `return`: Dictionary，含 error_code、error、written、changed 和 dry_run；成功时 error_code 为 OK。

<a id="member-gfconfigpipelinetargetstage-methods-materialize_table"></a>

### `materialize_table`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
func materialize_table(table_ir: GFConfigPipelineTableIR, options: Dictionary = {}) -> Dictionary:
```

将单表 IR 物化为 Godot Resource。

参数：

| 名称 | 说明 |
|---|---|
| `table_ir` | 已通过 Validation 的版本化单表 IR。 |
| `options` | 目标选项。 |

返回：单表物化结果。

结构：

- `options`: Dictionary，可包含 rebuild_indexes。
- `return`: Dictionary，包含 success、phase、table、ir、error_kind 和 error。

<a id="member-gfconfigpipelinetargetstage-methods-materialize_database"></a>

### `materialize_database`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func materialize_database(compilation_ir: GFConfigPipelineIR, options: Dictionary = {}) -> Dictionary:
```

将数据库 IR 物化为 Godot Resource，并可执行数据库级引用校验。 引用问题的位置从 IR 来源映射补全；来源未提供物理行列时不推测位置。

参数：

| 名称 | 说明 |
|---|---|
| `compilation_ir` | 已完成单表校验的版本化数据库 IR。 |
| `options` | 目标选项。 |

返回：数据库物化结果。

结构：

- `options`: Dictionary，可包含 rebuild_indexes、validate_database 和 validate_schema。可另含consumer_target:GFConfigPipelineConsumerTarget；非空时先投影声明闭包，并强制验证目标引用。
- `return`: Dictionary，包含 success、phase、database、report、ir、error_kind 和 error。ir为最终投影IR；不暴露未完成的部分投影。

<a id="member-gfconfigpipelinetargetstage-methods-project_database"></a>

### `project_database`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func project_database( compilation_ir: GFConfigPipelineIR, target: GFConfigPipelineConsumerTarget, options: Dictionary = {} ) -> Dictionary:
```

按声明闭包投影已验收 IR；不根据行数或当前引用值推测依赖。 顶层字段是完整值单元，结构化类型与其数据共同保留。所有引用来源字段不可见时删除该引用； 部分可见、目标表未授权或目标键不可见时拒绝。源表必须具备声明型 schema，不能使用样本推导。 全记录/全表规则已在源 IR 验收时执行，不复制到裁剪后的 schema；不导出未授权的表级元数据。

参数：

| 名称 | 说明 |
|---|---|
| `compilation_ir` | 封存的完整作者 IR。 |
| `target` | 消费目标声明，调用时捕获隔离快照。 |
| `options` | 构建预算选项。 |

返回：完整投影或失败，无部分结果。

结构：

- `options`: Dictionary，可含 work_budget 或 work_limits；复用本次构建的 GFConfigWorkBudget。
- `return`: 封闭 Dictionary，success:bool、ir:GFConfigPipelineIR/null、tables:PackedStringArray（排序后的闭包）、error:String。

<a id="member-gfconfigpipelinetargetstage-methods-make_database_export"></a>

### `make_database_export`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
func make_database_export(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:
```

把数据库 Resource 转换为稳定、JSON 兼容的导出数据。

参数：

| 名称 | 说明 |
|---|---|
| `database` | 待导出的数据库资源。 |
| `options` | JSON 目标选项。 |

返回：JSON 兼容导出结果。

结构：

- `options`: Dictionary，可包含 include_schema、include_indexes、max_depth、max_nodes 和 max_output_bytes；调用方值会被框架绝对上限约束。
- `return`: Dictionary，包含 success、data 和 error。

<a id="member-gfconfigpipelinetargetstage-methods-make_database_json"></a>

### `make_database_json`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
func make_database_json(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:
```

把数据库 Resource 序列化为稳定 JSON 文本。

参数：

| 名称 | 说明 |
|---|---|
| `database` | 待导出的数据库资源。 |
| `options` | JSON 目标选项。 |

返回：JSON 目标结果。

结构：

- `options`: Dictionary，可包含 include_schema、include_indexes、max_depth、max_nodes、max_output_bytes、indent 和 sort_keys；调用方值会被框架绝对上限约束。
- `return`: Dictionary，包含 success、data、text 和 error。

<a id="member-gfconfigpipelinetargetstage-methods-get_stage_descriptor"></a>

### `get_stage_descriptor`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
func get_stage_descriptor() -> Dictionary:
```

返回阶段实现的稳定描述，用于流水线诊断和编译指纹。

返回：阶段描述。

结构：

- `return`: Dictionary，包含 stage_id、implementation_version、implementation_dependencies、input_contracts 和 output_contracts。
