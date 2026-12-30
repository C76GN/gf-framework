# GFConfigPipelineProfile

[API Reference](../index.md) / [Tools](../tools.md) / [类索引](index.md)

- 路径：`addons/gf/tools/config_pipeline/gf_config_pipeline_profile.gd`
- 模块：`Tools`
- 继承：`Resource`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`5.2.0`

配置导表工具的批量构建声明。 描述一组表来源、数据库标识、输出路径和构建选项，供编辑器工具、CI 或项目脚本复用。 该资源属于可选 tool package，只表达制作期或 CI 期通用导表任务，不规定项目目录结构、业务字段语义或发布流程。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 属性 | [`profile_id`](#member-gfconfigpipelineprofile-properties-profile_id) | `var profile_id: StringName = &""` |
| 属性 | [`database_id`](#member-gfconfigpipelineprofile-properties-database_id) | `var database_id: StringName = &""` |
| 属性 | [`version`](#member-gfconfigpipelineprofile-properties-version) | `var version: String = ""` |
| 属性 | [`template_only`](#member-gfconfigpipelineprofile-properties-template_only) | `var template_only: bool = false` |
| 属性 | [`input_roots`](#member-gfconfigpipelineprofile-properties-input_roots) | `var input_roots: PackedStringArray = []` |
| 属性 | [`generated_root`](#member-gfconfigpipelineprofile-properties-generated_root) | `var generated_root: String = ""` |
| 属性 | [`output_path`](#member-gfconfigpipelineprofile-properties-output_path) | `var output_path: String = ""` |
| 属性 | [`access_output_path`](#member-gfconfigpipelineprofile-properties-access_output_path) | `var access_output_path: String = ""` |
| 属性 | [`access_class_name`](#member-gfconfigpipelineprofile-properties-access_class_name) | `var access_class_name: String = "GFConfigAccess"` |
| 属性 | [`access_provider_accessor`](#member-gfconfigpipelineprofile-properties-access_provider_accessor) | `var access_provider_accessor: String = "null"` |
| 属性 | [`sources`](#member-gfconfigpipelineprofile-properties-sources) | `var sources: Array[GFConfigPipelineTableSource] = []` |
| 属性 | [`build_options`](#member-gfconfigpipelineprofile-properties-build_options) | `var build_options: Dictionary = {}` |
| 属性 | [`save_options`](#member-gfconfigpipelineprofile-properties-save_options) | `var save_options: Dictionary = {}` |
| 属性 | [`access_options`](#member-gfconfigpipelineprofile-properties-access_options) | `var access_options: Dictionary = {}` |
| 属性 | [`metadata`](#member-gfconfigpipelineprofile-properties-metadata) | `var metadata: Dictionary = {}` |
| 属性 | [`consumer_targets`](#member-gfconfigpipelineprofile-properties-consumer_targets) | `var consumer_targets: Array[GFConfigPipelineConsumerTarget] = []` |
| 属性 | [`default_consumer_target`](#member-gfconfigpipelineprofile-properties-default_consumer_target) | `var default_consumer_target: StringName = &""` |
| 方法 | [`create_pipeline`](#member-gfconfigpipelineprofile-methods-create_pipeline) | `func create_pipeline() -> GFConfigPipeline:` |
| 方法 | [`resolve_consumer`](#member-gfconfigpipelineprofile-methods-resolve_consumer) | `func resolve_consumer(options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`make_build_options`](#member-gfconfigpipelineprofile-methods-make_build_options) | `func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:` |
| 方法 | [`make_save_options`](#member-gfconfigpipelineprofile-methods-make_save_options) | `func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:` |
| 方法 | [`make_access_options`](#member-gfconfigpipelineprofile-methods-make_access_options) | `func make_access_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:` |
| 方法 | [`resolve_output_path`](#member-gfconfigpipelineprofile-methods-resolve_output_path) | `func resolve_output_path(overrides: Dictionary = {}) -> String:` |
| 方法 | [`resolve_access_output_path`](#member-gfconfigpipelineprofile-methods-resolve_access_output_path) | `func resolve_access_output_path(overrides: Dictionary = {}) -> String:` |
| 方法 | [`resolve_access_class_name`](#member-gfconfigpipelineprofile-methods-resolve_access_class_name) | `func resolve_access_class_name(overrides: Dictionary = {}) -> String:` |
| 方法 | [`resolve_access_provider_accessor`](#member-gfconfigpipelineprofile-methods-resolve_access_provider_accessor) | `func resolve_access_provider_accessor(overrides: Dictionary = {}) -> String:` |
| 方法 | [`duplicate_profile`](#member-gfconfigpipelineprofile-methods-duplicate_profile) | `func duplicate_profile() -> GFConfigPipelineProfile:` |
| 方法 | [`describe`](#member-gfconfigpipelineprofile-methods-describe) | `func describe() -> Dictionary:` |

## 属性

<a id="member-gfconfigpipelineprofile-properties-profile_id"></a>

### `profile_id`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var profile_id: StringName = &""
```

Profile 稳定标识。

<a id="member-gfconfigpipelineprofile-properties-database_id"></a>

### `database_id`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var database_id: StringName = &""
```

生成数据库资源的标识。

<a id="member-gfconfigpipelineprofile-properties-version"></a>

### `version`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var version: String = ""
```

写入数据库资源的版本字符串。

<a id="member-gfconfigpipelineprofile-properties-template_only"></a>

### `template_only`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var template_only: bool = false
```

仅供其他任务复用配置的模板。模板可纯构建，不能直接发布或出具产物清单，也不保留输出路径。声明的作者输入仍受保护。

<a id="member-gfconfigpipelineprofile-properties-input_roots"></a>

### `input_roots`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export
var input_roots: PackedStringArray = []
```

自动导表可读取的作者数据目录。声明所有原表、外置 Schema 和其他数据资源所在的 res:// 或 user:// 子目录。各项均须与生成目录互斥。

<a id="member-gfconfigpipelineprofile-properties-generated_root"></a>

### `generated_root`

- API：`public`
- 首次版本：`unreleased`

```gdscript
@export_dir
var generated_root: String = ""
```

自动导表独占的输出目录。必须显式指定 res:// 或 user:// 子目录，作者输入和手写文件应放在目录外。纯构建无需指定。

<a id="member-gfconfigpipelineprofile-properties-output_path"></a>

### `output_path`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var output_path: String = ""
```

导出目标 URI。导出时必须位于 res:// 或 user://，通常以 .tres、.res 或 .json 结尾。

<a id="member-gfconfigpipelineprofile-properties-access_output_path"></a>

### `access_output_path`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var access_output_path: String = ""
```

可选访问器脚本输出 URI。非空时必须位于 res:// 或 user://；为空时不生成访问器。

<a id="member-gfconfigpipelineprofile-properties-access_class_name"></a>

### `access_class_name`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var access_class_name: String = "GFConfigAccess"
```

可选访问器脚本 class_name。

<a id="member-gfconfigpipelineprofile-properties-access_provider_accessor"></a>

### `access_provider_accessor`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var access_provider_accessor: String = "null"
```

可选访问器脚本默认 provider 获取表达式。

<a id="member-gfconfigpipelineprofile-properties-sources"></a>

### `sources`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var sources: Array[GFConfigPipelineTableSource] = []
```

单表来源列表。

结构：

- `sources`: Array[GFConfigPipelineTableSource]。

<a id="member-gfconfigpipelineprofile-properties-build_options"></a>

### `build_options`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var build_options: Dictionary = {}
```

传给 GFConfigPipeline.build_database() 的构建选项。

结构：

- `build_options`: Dictionary，可包含 database_id、version、metadata、validate_database、author_validation_policy（block 或 report）、validate_schema、parse_options、rebuild_indexes 和 work_limits。work_limits 是 GFConfigWorkBudget 的有限限额；Profile 不持有 work_budget，每次构建创建新会话。

<a id="member-gfconfigpipelineprofile-properties-save_options"></a>

### `save_options`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var save_options: Dictionary = {}
```

传给 GFConfigPipeline.save_database() 的保存选项。

结构：

- `save_options`: Dictionary，可包含 output_format、include_schema、include_indexes、indent、sort_keys、overwrite_existing、allow_parent_output_path、allowed_roots 和 dry_run；目标须在 generated_root 内，allowed_roots 只能缩小范围。

<a id="member-gfconfigpipelineprofile-properties-access_options"></a>

### `access_options`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var access_options: Dictionary = {}
```

传给 GFConfigAccessGenerator 的访问器生成选项。

结构：

- `access_options`: Dictionary，可包含 method_name_style、constant_prefix、record_method_pattern、table_method_pattern、include_schema_comments、include_typed_records、typed_record_method_pattern、typed_record_class_suffix、overwrite_existing、allow_parent_output_path、allowed_roots 和 dry_run；目标须在 generated_root 内，allowed_roots 只能缩小范围。

<a id="member-gfconfigpipelineprofile-properties-metadata"></a>

### `metadata`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
@export
var metadata: Dictionary = {}
```

附加到生成数据库资源的元数据。

结构：

- `metadata`: Dictionary，保存项目工具、编辑器或 CI 附加的构建信息。

<a id="member-gfconfigpipelineprofile-properties-consumer_targets"></a>

### `consumer_targets`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
@export
var consumer_targets: Array[GFConfigPipelineConsumerTarget] = []
```

可选消费目标；声明后每次构建必须选中一个目标。

结构：

- `consumer_targets`: Array[GFConfigPipelineConsumerTarget]，最多64项，ID唯一；每个目标需要独立的非空输出路径。

<a id="member-gfconfigpipelineprofile-properties-default_consumer_target"></a>

### `default_consumer_target`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
@export
var default_consumer_target: StringName = &""
```

没有显式 target 选项时使用的消费目标；不自动选中第一项。

## 方法

<a id="member-gfconfigpipelineprofile-methods-create_pipeline"></a>

### `create_pipeline`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func create_pipeline() -> GFConfigPipeline:
```

创建该 Profile 的导表实例。项目可重写此方法安装读取、校验、投影和生成阶段。

返回：完成项目扩展注册的独立导表实例。

<a id="member-gfconfigpipelineprofile-methods-resolve_consumer"></a>

### `resolve_consumer`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func resolve_consumer(options: Dictionary = {}) -> Dictionary:
```

解析消费目标并冻结声明；无目标声明的 Profile 沿用完整数据库构建。

参数：

| 名称 | 说明 |
|---|---|
| `options` | 本次选项；target 选择目标，显式输出路径覆盖目标默认路径。 |

返回：解析结果；失败时不提供可执行选项。

结构：

- `options`: Dictionary，可含 target:String/StringName、output_path:String 和 access_output_path:String；其他选项原样转交既有构建链。
- `return`: 封闭 Dictionary，success:bool、target:GFConfigPipelineConsumerTarget/null、options:Dictionary、error:String，失败时包含 error_diagnostic:Dictionary；成功目标是声明的独立副本。

<a id="member-gfconfigpipelineprofile-methods-make_build_options"></a>

### `make_build_options`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func make_build_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
```

合成构建选项。

参数：

| 名称 | 说明 |
|---|---|
| `overrides` | 本次构建的覆盖选项；build_options 子字典和直接字段都会覆盖 Profile 默认值。 |

返回：合成结果。先检查 success，只有成功时 options 才是可用字典。项目扩展须原样返回父类失败。

结构：

- `overrides`: Dictionary，可包含 build_options、database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、max_validation_cells、max_source_file_bytes、max_xlsx_file_bytes 和 work_limits；直接字段覆盖 Profile 同名选项。work_limits 由 Pipeline 在复制前解析为本次新会话，parse_options 不得设置预算。

<a id="member-gfconfigpipelineprofile-methods-make_save_options"></a>

### `make_save_options`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
```

合成保存选项。

参数：

| 名称 | 说明 |
|---|---|
| `overrides` | 本次导出的覆盖选项。 |

返回：合成结果。先检查 success，只有成功时 options 才是可用字典。项目扩展须原样返回父类失败。

结构：

- `overrides`: Dictionary，可包含 save_options；save_options 可包含 output_format、include_schema、include_indexes、indent、sort_keys、overwrite_existing、allow_parent_output_path、allowed_roots 和 dry_run。

<a id="member-gfconfigpipelineprofile-methods-make_access_options"></a>

### `make_access_options`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func make_access_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
```

合成访问器生成选项。

参数：

| 名称 | 说明 |
|---|---|
| `overrides` | 本次访问器生成的覆盖选项。 |

返回：合成结果。先检查 success，只有成功时 options 才是可用字典。项目扩展须原样返回父类失败。

结构：

- `overrides`: Dictionary，可包含 access_options；access_options 可包含生成器选项、overwrite_existing、allow_parent_output_path、allowed_roots 和 dry_run。

<a id="member-gfconfigpipelineprofile-methods-resolve_output_path"></a>

### `resolve_output_path`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func resolve_output_path(overrides: Dictionary = {}) -> String:
```

获取本次导出的输出路径。

参数：

| 名称 | 说明 |
|---|---|
| `overrides` | 本次导出的覆盖选项。 |

返回：覆盖后的输出路径；未覆盖时返回 output_path。

结构：

- `overrides`: Dictionary，可包含 output_path。

<a id="member-gfconfigpipelineprofile-methods-resolve_access_output_path"></a>

### `resolve_access_output_path`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func resolve_access_output_path(overrides: Dictionary = {}) -> String:
```

获取本次访问器生成的输出路径。

参数：

| 名称 | 说明 |
|---|---|
| `overrides` | 本次访问器生成的覆盖选项。 |

返回：覆盖后的访问器输出路径；未配置时返回空字符串。

结构：

- `overrides`: Dictionary，可包含 access_output_path。

<a id="member-gfconfigpipelineprofile-methods-resolve_access_class_name"></a>

### `resolve_access_class_name`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func resolve_access_class_name(overrides: Dictionary = {}) -> String:
```

获取本次访问器生成的 class_name。

参数：

| 名称 | 说明 |
|---|---|
| `overrides` | 本次访问器生成的覆盖选项。 |

返回：调用覆盖优先，其次是目标声明。具名 GDScript 目标未声明时为空；未分目标时使用 Profile 默认值。

结构：

- `overrides`: Dictionary，可包含 access_class_name。

<a id="member-gfconfigpipelineprofile-methods-resolve_access_provider_accessor"></a>

### `resolve_access_provider_accessor`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func resolve_access_provider_accessor(overrides: Dictionary = {}) -> String:
```

获取本次访问器生成的默认 provider 获取表达式。

参数：

| 名称 | 说明 |
|---|---|
| `overrides` | 本次访问器生成的覆盖选项。 |

返回：覆盖后的 provider 获取表达式。

结构：

- `overrides`: Dictionary，可包含 access_provider_accessor。

<a id="member-gfconfigpipelineprofile-methods-duplicate_profile"></a>

### `duplicate_profile`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func duplicate_profile() -> GFConfigPipelineProfile:
```

创建同内容拷贝；逐来源确认显式 Schema 可复制后，才采用完整 Profile 副本。 来源委托 duplicate_source()，嵌套声明遵循各自领域复制方法的扩展契约。

返回：新 Profile 资源；任一非空来源或 Profile 无法复制时返回 null，不交付部分来源列表。

<a id="member-gfconfigpipelineprofile-methods-describe"></a>

### `describe`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func describe() -> Dictionary:
```

导出 Profile 摘要。

返回：Profile 摘要字典。

结构：

- `return`: Dictionary，包含 profile_id、template_only、database_id、version、input_roots、generated_root、output_path、access_output_path、access_class_name、access_provider_accessor、source_count、sources、build_options、save_options、access_options 和 metadata。另含consumer_targets:Array[Dictionary]（各目标capture结果）、default_consumer_target:String。
