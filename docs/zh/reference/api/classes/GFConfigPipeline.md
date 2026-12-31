# GFConfigPipeline

[API Reference](../index.md) / [Tools](../tools.md) / [类索引](index.md)

- 路径：`addons/gf/tools/config_pipeline/gf_config_pipeline.gd`
- 模块：`Tools`
- 继承：`RefCounted`
- API：`public`
- 类别：工具 API (`tool_api`)
- 首次版本：`5.2.0`

配置导表工具的资源构建入口。 负责把 CSV / JSON / ConfigFile / XLSX 文件来源构建为 GFConfigTableResource 与 GFConfigDatabaseResource。 该工具只处理通用导入、校验、索引重建和 Resource 保存，不绑定任何项目业务表或发布流程。

## 成员概览

| 类型 | 名称 | 签名 |
|---|---|---|
| 方法 | [`confirm_source_keys`](#member-gfconfigpipeline-methods-confirm_source_keys) | `func confirm_source_keys(implementations: Array[Script]) -> GFConfigPipeline:` |
| 方法 | [`configure_stages`](#member-gfconfigpipeline-methods-configure_stages) | `func configure_stages( reader_stage: GFConfigPipelineReaderStage = null, layout_stage: GFConfigPipelineLayoutStage = null, validation_stage: GFConfigPipelineValidationStage = null, target_stage: GFConfigPipelineTargetStage = null, commit_stage: GFConfigPipelineCommitStage = null, access_generator: GFConfigAccessGenerator = null ) -> GFConfigPipeline:` |
| 方法 | [`get_stage_descriptors`](#member-gfconfigpipeline-methods-get_stage_descriptors) | `func get_stage_descriptors() -> Array[Dictionary]:` |
| 方法 | [`get_implementation_descriptor`](#member-gfconfigpipeline-methods-get_implementation_descriptor) | `func get_implementation_descriptor() -> Dictionary:` |
| 方法 | [`build_table`](#member-gfconfigpipeline-methods-build_table) | `func build_table(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`build_table_from_text`](#member-gfconfigpipeline-methods-build_table_from_text) | `func build_table_from_text( source: GFConfigPipelineTableSource, text: String, options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`build_database`](#member-gfconfigpipeline-methods-build_database) | `func build_database(sources: Array, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`build_profile`](#member-gfconfigpipeline-methods-build_profile) | `func build_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`export_profiles`](#member-gfconfigpipeline-methods-export_profiles) | `func export_profiles(profiles: Array[GFConfigPipelineProfile], options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`export_profile`](#member-gfconfigpipeline-methods-export_profile) | `func export_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`recover_export`](#member-gfconfigpipeline-methods-recover_export) | `static func recover_export(handle: Dictionary) -> Dictionary:` |
| 方法 | [`make_database_export`](#member-gfconfigpipeline-methods-make_database_export) | `func make_database_export(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`save_database`](#member-gfconfigpipeline-methods-save_database) | `func save_database( database: GFConfigDatabaseResource, output_path: String, options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`trace_access_line`](#member-gfconfigpipeline-methods-trace_access_line) | `static func trace_access_line( profile: GFConfigPipelineProfile, exported: Dictionary, line: int ) -> Dictionary:` |
| 方法 | [`trace_access_lines`](#member-gfconfigpipeline-methods-trace_access_lines) | `static func trace_access_lines( profile: GFConfigPipelineProfile, exported: Dictionary, lines: PackedInt32Array ) -> Dictionary:` |
| 方法 | [`generate_access`](#member-gfconfigpipeline-methods-generate_access) | `func generate_access( database: GFConfigDatabaseResource, output_path: String, access_class_name: String = "GFConfigAccess", provider_accessor: String = "null", options: Dictionary = {} ) -> Dictionary:` |

## 方法

<a id="member-gfconfigpipeline-methods-confirm_source_keys"></a>

### `confirm_source_keys`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func confirm_source_keys(implementations: Array[Script]) -> GFConfigPipeline:
```

登记已改用稳定来源键的具体阶段。逐个核对项目 Reader、Layout、Validation 的选表逻辑后，在创建管线时调用。

参数：

| 名称 | 说明 |
|---|---|
| `implementations` | 已按 table_name 或显式业务键选表的实现脚本。子类单独登记，支持内部类。 |

返回：当前 Pipeline，便于链式配置。

结构：

- `implementations`: Array[Script] containing the exact implementations selected by the project.

<a id="member-gfconfigpipeline-methods-configure_stages"></a>

### `configure_stages`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
func configure_stages( reader_stage: GFConfigPipelineReaderStage = null, layout_stage: GFConfigPipelineLayoutStage = null, validation_stage: GFConfigPipelineValidationStage = null, target_stage: GFConfigPipelineTargetStage = null, commit_stage: GFConfigPipelineCommitStage = null, access_generator: GFConfigAccessGenerator = null ) -> GFConfigPipeline:
```

替换 Pipeline 使用的阶段实现。传入 null 的阶段保持当前实现不变。 自定义实现应继承对应内置阶段并保持其输入、输出契约；Pipeline 只负责编排，不探测项目业务类型。

参数：

| 名称 | 说明 |
|---|---|
| `reader_stage` | 可选来源读取阶段。 |
| `layout_stage` | 可选布局解析阶段。 |
| `validation_stage` | 可选语义校验阶段。 |
| `target_stage` | 可选目标物化阶段。 |
| `commit_stage` | 可选文件提交事务阶段。 |
| `access_generator` | 可选的项目访问器代码生成器。 |

返回：当前 Pipeline，便于链式配置。

<a id="member-gfconfigpipeline-methods-get_stage_descriptors"></a>

### `get_stage_descriptors`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
func get_stage_descriptors() -> Array[Dictionary]:
```

获取当前阶段组合的稳定描述。

返回：按 Reader、Layout、Validation、Target、Commit 排列的阶段描述。

结构：

- `return`: Array[Dictionary]，每项包含 stage_id、implementation_version、implementation_path、implementation_dependencies、required_implementation_dependencies 和阶段契约字段。

<a id="member-gfconfigpipeline-methods-get_implementation_descriptor"></a>

### `get_implementation_descriptor`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func get_implementation_descriptor() -> Dictionary:
```

声明实际流水线的源码、实现变体和影响产物的实例设置，供本次交付核验。

返回：可追踪的实现身份。项目子类未声明时，每次重新导出。

结构：

- `return`: Dictionary。implementation_path 为实现所在的源码文件，implementation_variant 区分同文件实现，implementation_version 为正整数，configuration_key 稳定表示全部影响产物的设置。implementation_dependencies 列出受保护的额外文件，生成时必须存在的文件列入 required_implementation_dependencies。

<a id="member-gfconfigpipeline-methods-build_table"></a>

### `build_table`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func build_table(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:
```

从来源文件构建单表资源。

参数：

| 名称 | 说明 |
|---|---|
| `source` | 单表来源声明。 |
| `options` | 可选构建选项，支持 parse_options、rebuild_indexes。 |

返回：构建结果。

结构：

- `options`: Dictionary，可包含 parse_options、rebuild_indexes、work_limits 和 max_validation_cells。work_limits 使用 GFConfigWorkBudget 限额，每次顶层构建新建会话；不接受顶层 work_budget 或解析选项内预算。max_validation_cells 的 -1 只取消附加单元格限额，不取消总预算。
- `return`: Dictionary，包含 success、table、ir、report、source_path、format、source_receipt、error 和 budget_report；预算失败保留 error_kind，table 和 ir 均为空。

<a id="member-gfconfigpipeline-methods-build_table_from_text"></a>

### `build_table_from_text`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func build_table_from_text( source: GFConfigPipelineTableSource, text: String, options: Dictionary = {} ) -> Dictionary:
```

从文本构建单表资源；向 Layout 提供原文 UTF-8 字节数，输入额度由解析阶段计量一次。

参数：

| 名称 | 说明 |
|---|---|
| `source` | 单表来源声明。 |
| `text` | CSV、JSON 或 ConfigFile 文本。 |
| `options` | 可选构建选项，支持 parse_options、rebuild_indexes。 |

返回：构建结果。

结构：

- `options`: Dictionary，可包含 parse_options、rebuild_indexes、work_limits 和 max_validation_cells。work_limits 使用 GFConfigWorkBudget 限额，每次顶层构建新建会话；不接受顶层 work_budget 或解析选项内预算。max_validation_cells 的 -1 只取消附加单元格限额，不取消总预算。
- `return`: Dictionary，包含 success、table、ir、report、source_path、format、error 和 budget_report；预算失败保留 error_kind，table 和 ir 均为空。

<a id="member-gfconfigpipeline-methods-build_database"></a>

### `build_database`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func build_database(sources: Array, options: Dictionary = {}) -> Dictionary:
```

从一组来源文件构建配置数据库资源。

参数：

| 名称 | 说明 |
|---|---|
| `sources` | 单表来源声明列表。 |
| `options` | 可选构建选项，支持 database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes。 |

返回：构建结果。

结构：

- `sources`: Array[GFConfigPipelineTableSource]。
- `options`: Dictionary，可包含 database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、work_limits、max_source_file_bytes、max_xlsx_file_bytes 和 max_validation_cells。work_limits 使用 GFConfigWorkBudget 限额，每次构建新建会话且整批共享；不接受顶层 work_budget 或解析选项内预算。其他局部限额的无限值不取消总预算。可另含 consumer_target:GFConfigPipelineConsumerTarget，声明字段和引用闭包投影；非空时目标引用校验不可关闭。
- `return`: Dictionary，包含 success、database、ir、report、table_results、error 和 budget_report；任一表失败时 database 和 ir 均为空，table_results 只保留诊断和来源收据。预算失败立即终止并保留 error_kind。成功另含 author_ir:GFConfigPipelineIR（完整作者IR），ir为最终消费目标IR；无消费目标时两者相同。

<a id="member-gfconfigpipeline-methods-build_profile"></a>

### `build_profile`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func build_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:
```

从导表 Profile 构建配置数据库资源。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | 导表 Profile 资源。 |
| `options` | 本次构建覆盖选项，支持 build_options 以及 build_database() 的直接选项。 |

返回：构建结果。

结构：

- `profile`: GFConfigPipelineProfile resource。
- `options`: Dictionary，可包含 build_options、database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、work_limits、max_validation_cells、max_source_file_bytes 和 max_xlsx_file_bytes；每次 Profile 构建只有一个整批共享的新预算会话，不接受 work_budget。局部无限值不取消总预算。独立构建不准入或复制 save_options、access_options；这些选项由 export_profile 在同一构建预算中准入。可另含 target:String/StringName，按Profile消费目标及默认目标解析，目标声明在构建开始时隔离捕获。
- `return`: Dictionary，包含 success、database、ir、report、table_results、profile_id、output_path、error 和 budget_report；失败不交付部分数据库或 IR，table_results 仅保留诊断与来源收据。另含 consumer_target:String、author_ir:GFConfigPipelineIR。

<a id="member-gfconfigpipeline-methods-export_profiles"></a>

### `export_profiles`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func export_profiles(profiles: Array[GFConfigPipelineProfile], options: Dictionary = {}) -> Dictionary:
```

每个任务只调用一次 create_pipeline()，每个选定目标只解析一次。预检与交付使用同一份字段、路径和生成设置，各自计量工作预算。调用方实例的配置不传给任务。首次写入前跨任务核验当前与已保存目录、作者输入、编译依赖、产物路径及生成器声明的全局类名。各任务仍按原有文件事务依次交付。

参数：

| 名称 | 说明 |
|---|---|
| `profiles` | 待导出的非空任务列表。相同批次内任一输入目录都不能用作生成目录。 |
| `options` | 传给每个任务的公共导出参数。 |

返回：按调用顺序返回任务报告。预检失败不写入，交付中断时保留先前已完成的任务。

结构：

- `options`: Dictionary，支持 export_profile 的路径、选定目标、工作预算及 dry_run 等选项。
- `return`: Dictionary，包含 success、error、failed_index 和 results（Array[Dictionary]），成功时 failed_index 为 -1。

<a id="member-gfconfigpipeline-methods-export_profile"></a>

### `export_profile`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func export_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:
```

一次解析每个所选目标的字段和交付设置，只在 Profile 的专属生成目录中写入所选产物。dry_run 只预检本次文件写入，每个目标独立读取和校验。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | 导表 Profile 资源。 |
| `options` | 本次导出覆盖选项，支持 output_path、build_options、save_options、access_output_path、access_options、access_class_name、access_provider_accessor、manifest_path、write_manifest、manifest_options、manifest_metadata、scan_filesystem 以及 build_database() 的直接选项；三个非空产物路径都必须位于 res:// 或 user:// URI 域。 |

返回：导出结果。

结构：

- `profile`: GFConfigPipelineProfile resource。
- `options`: Dictionary，可包含 output_path、build_options、save_options、access_output_path、access_options、access_class_name、access_provider_accessor、database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、manifest_path、write_manifest、manifest_options、manifest_metadata、scan_filesystem、max_freshness_file_bytes、max_freshness_total_bytes 和 max_freshness_entries；save_options、access_options 与 manifest_options 可分别包含 allow_parent_output_path 和 allowed_roots。规范化后的所有产物必须位于 Profile 声明的 generated_root 内。targets 可指定一个或多个命名目标，不能和 target 同时使用。单目标的文件写入完成后，按 scan_filesystem 选项扫描。dry_run只预览，expected_input_digest必须匹配capture_inputs的凭据。
- `return`: Dictionary，含 success、error、profile_id。完成预检或写入后，dry_run 表示实际执行模式。单目标含 database、report、table_results、build_result、save_result、access_result、manifest_path、manifest、manifest_result、source_validation_report、output_path 和 transaction_result。多目标含 targets（各目标的 success、dry_run 与产物路径）及 failed_target，report 按 target_id 统计各目标问题。各目标拥有独立的编译上下文、工作预算和文件事务。失败时已成功的目标可以留在暂存目录。来源变化会拒绝或回滚当前目标。recovery_required 为 true 时，在同一宿主调用 recover_export(recovery_transaction) 让原提交阶段重试。

<a id="member-gfconfigpipeline-methods-recover_export"></a>

### `recover_export`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func recover_export(handle: Dictionary) -> Dictionary:
```

在当前宿主重试配置导出事务。每次按最近的恢复报告调用原提交阶段。

参数：

| 名称 | 说明 |
|---|---|
| `handle` | 原样传入失败报告的 recovery_transaction。 |

返回：原提交阶段对本次恢复的报告。句柄未知或已终结时返回失败。

结构：

- `handle`: Dictionary，配置导出返回的不透明恢复句柄。
- `return`: Dictionary，包含 ok；重试失败时可能包含 recovery_required、recovery_transaction 和 recovery_action。

<a id="member-gfconfigpipeline-methods-make_database_export"></a>

### `make_database_export`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func make_database_export(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:
```

创建可保存为 JSON 的配置数据库导出字典。

参数：

| 名称 | 说明 |
|---|---|
| `database` | 要导出的配置数据库资源。 |
| `options` | 可选导出选项，支持 include_schema、include_indexes、max_depth、max_nodes 和 max_output_bytes。 |

返回：JSON 兼容导出字典；数据库为空或存在不支持的 Variant 时返回空字典。

结构：

- `options`: Dictionary，可包含 include_schema、include_indexes、max_depth、max_nodes 和 max_output_bytes；调用方值会被框架绝对上限约束。
- `return`: Dictionary，包含 format、format_version、database_id、version、metadata 和 tables。

<a id="member-gfconfigpipeline-methods-save_database"></a>

### `save_database`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func save_database( database: GFConfigDatabaseResource, output_path: String, options: Dictionary = {} ) -> Dictionary:
```

保存配置数据库资源。原生资源预检会检查已知的字符串表示限制。正式保存还会在交付前回读暂存文件并核对数据库字段。

参数：

| 名称 | 说明 |
|---|---|
| `database` | 要保存的配置数据库资源。 |
| `output_path` | res:// 或 user:// 输出 URI；resource 格式必须使用当前 ResourceSaver 为 database 声明的扩展名，JSON 格式不受该扩展名规则约束；成功结果会返回规范化后的 URI。 |
| `options` | 保存选项，支持 output_format、include_schema、include_indexes、indent、sort_keys、overwrite_existing、allowed_roots、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run 和 artifact_metadata。 |

返回：保存结果。

结构：

- `options`: Dictionary，所有格式均在分派前检查 allowed_roots，显式提供时须指定非空的有效目录集合。独立保存资源时可用 work_limits 约束校验工作量。可包含 output_format、include_schema、include_indexes、max_depth、max_nodes、max_output_bytes、indent、sort_keys、overwrite_existing、allowed_roots、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run 和 artifact_metadata；allow_parent_output_path 只允许规范化 URI 根内的父级片段，allow_gf_source_output 只放行 res://addons/gf 源码目录保护，三个 JSON 预算会被框架绝对上限约束，allow_unowned_overwrite 仅用于调用方已明确确认现有文件所有权的迁移场景。
- `return`: Dictionary，包含 success、path、format、error_code、error、artifact_report、status、written、changed 和 dry_run。

<a id="member-gfconfigpipeline-methods-trace_access_line"></a>

### `trace_access_line`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func trace_access_line( profile: GFConfigPipelineProfile, exported: Dictionary, line: int ) -> Dictionary:
```

在导出成功后按实际文件行号反查声明。重新核对整批作者输入和访问器字节，拒绝过期映射。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | 同次导出使用的配置。 |
| `exported` | export_profile 单目标成功结果。 |
| `line` | 从 1 开始的访问器文件行号。 |

返回：只在输入和输出都匹配时返回定位。该方法同步读取可信项目文件，适合编辑器按需调用。

结构：

- `exported`: Dictionary，含 build_result、access_result、success 与 dry_run。
- `return`: Dictionary，含 ok、status。成功字段见 trace_source_line，工作表以作者 IR 为准，合并时 sheet_index 为 null，唯一列另含 declaration。

<a id="member-gfconfigpipeline-methods-trace_access_lines"></a>

### `trace_access_lines`

- API：`public`
- 首次版本：`unreleased`

```gdscript
static func trace_access_lines( profile: GFConfigPipelineProfile, exported: Dictionary, lines: PackedInt32Array ) -> Dictionary:
```

批量反查同一访问器，整批只核对一次输入和输出。下次查询重新校验，避免使用过期缓存。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | 生成访问器时使用的配置。 |
| `exported` | 单目标导出结果。 |
| `lines` | 1 至 256 个一基行号。 |

返回：所有行都匹配时 ok 为 true。核对失败时不返回任何位置。

结构：

- `exported`: Dictionary，与 trace_access_line 相同。
- `return`: Dictionary，含 ok 和 status。核对成功时 locations 为输入顺序的 Array[Dictionary]，逐行结果同 trace_access_line。

<a id="member-gfconfigpipeline-methods-generate_access"></a>

### `generate_access`

- API：`public`
- 首次版本：`5.2.0`

```gdscript
func generate_access( database: GFConfigDatabaseResource, output_path: String, access_class_name: String = "GFConfigAccess", provider_accessor: String = "null", options: Dictionary = {} ) -> Dictionary:
```

根据配置数据库生成静态访问器脚本。

参数：

| 名称 | 说明 |
|---|---|
| `database` | 要生成访问器的配置数据库资源。 |
| `output_path` | res:// 或 user:// 访问器脚本输出 URI；成功结果会返回规范化后的 URI。 |
| `access_class_name` | 生成脚本的 class_name。 |
| `provider_accessor` | 无显式 provider 参数时用于获取 provider 的表达式。 |
| `options` | 访问器生成选项，支持 GFConfigAccessGenerator 选项、overwrite_existing、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run、scan_filesystem 和 metadata。 |

返回：访问器生成结果。

结构：

- `options`: Dictionary，可包含 method_name_style、constant_prefix、record_method_pattern、table_method_pattern、include_schema_comments、include_typed_records、typed_record_method_pattern、typed_record_class_suffix、overwrite_existing、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run、scan_filesystem 和 metadata；allow_parent_output_path 只允许规范化 URI 根内的父级片段，allow_gf_source_output 只放行 res://addons/gf 源码目录保护，allow_unowned_overwrite 仅用于调用方已明确确认现有文件所有权的迁移场景。
- `return`: Dictionary，包含 success、skipped、path、class_name、schema_count、input_schema_count、emitted_schema_count、skipped_schema_count、issues、error_code、error 和 artifact_report；成功时还含 source_map、source_line_offset 和 source_sha256，行段不含文件头，查询自动应用偏移。schema_count 是 emitted_schema_count 的兼容字段。
