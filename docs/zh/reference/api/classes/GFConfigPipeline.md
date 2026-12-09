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
| 方法 | [`configure_stages`](#member-gfconfigpipeline-methods-configure_stages) | `func configure_stages( reader_stage: GFConfigPipelineReaderStage = null, layout_stage: GFConfigPipelineLayoutStage = null, validation_stage: GFConfigPipelineValidationStage = null, target_stage: GFConfigPipelineTargetStage = null, commit_stage: GFConfigPipelineCommitStage = null ) -> GFConfigPipeline:` |
| 方法 | [`get_stage_descriptors`](#member-gfconfigpipeline-methods-get_stage_descriptors) | `func get_stage_descriptors() -> Array[Dictionary]:` |
| 方法 | [`build_table`](#member-gfconfigpipeline-methods-build_table) | `func build_table(source: GFConfigPipelineTableSource, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`build_table_from_text`](#member-gfconfigpipeline-methods-build_table_from_text) | `func build_table_from_text( source: GFConfigPipelineTableSource, text: String, options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`build_database`](#member-gfconfigpipeline-methods-build_database) | `func build_database(sources: Array, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`build_profile`](#member-gfconfigpipeline-methods-build_profile) | `func build_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`compile_release`](#member-gfconfigpipeline-methods-compile_release) | `func compile_release(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`preview_release`](#member-gfconfigpipeline-methods-preview_release) | `func preview_release(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`publish_release`](#member-gfconfigpipeline-methods-publish_release) | `func publish_release(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`export_profile`](#member-gfconfigpipeline-methods-export_profile) | `func export_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`make_database_export`](#member-gfconfigpipeline-methods-make_database_export) | `func make_database_export(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:` |
| 方法 | [`save_database`](#member-gfconfigpipeline-methods-save_database) | `func save_database( database: GFConfigDatabaseResource, output_path: String, options: Dictionary = {} ) -> Dictionary:` |
| 方法 | [`generate_access`](#member-gfconfigpipeline-methods-generate_access) | `func generate_access( database: GFConfigDatabaseResource, output_path: String, access_class_name: String = "GFConfigAccess", provider_accessor: String = "null", options: Dictionary = {} ) -> Dictionary:` |

## 方法

<a id="member-gfconfigpipeline-methods-configure_stages"></a>

### `configure_stages`

- API：`public`
- 首次版本：`9.0.0`

```gdscript
func configure_stages( reader_stage: GFConfigPipelineReaderStage = null, layout_stage: GFConfigPipelineLayoutStage = null, validation_stage: GFConfigPipelineValidationStage = null, target_stage: GFConfigPipelineTargetStage = null, commit_stage: GFConfigPipelineCommitStage = null ) -> GFConfigPipeline:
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

- `return`: Array[Dictionary]，每项包含 stage_id、implementation_version、implementation_path、implementation_dependencies 和阶段契约字段。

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
- `return`: Dictionary，包含 success、database、ir、report、table_results、profile_id、output_path、error 和 budget_report；失败不交付部分数据库或 IR，table_results 仅保留诊断与来源收据。另含 consumer_target:String、author_ir:GFConfigPipelineIR、stable_id_plan:Dictionary（GFConfigPipelineCommitStage.prepare_stable_ids结果）；只报告待登记变化，不写登记簿。

<a id="member-gfconfigpipeline-methods-compile_release"></a>

### `compile_release`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func compile_release(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:
```

编译所有选定目标并保留不可变候选目录。此入口要求新编译，不能传入 candidate_batch。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | 作者 Profile。 |
| `options` | 本次操作和目标选择。 |

返回：本次操作的结果与批次凭据。

结构：

- `options`: 新编译支持 target 或 targets、strict、register_ids、expected_input_digest、expected_release_base 及编译选项。预览或发布已有 candidate_batch 时只接受目标断言、发布门禁和授权。
- `return`: success、error、publication_status（committed、not_committed 或 unknown）、published（未知为 null）、commit_exit_code、commit_diagnostic、candidate_sha256、candidate_path、manifest_path、manifest、release_diff、failed_target 和 report。

<a id="member-gfconfigpipeline-methods-preview_release"></a>

### `preview_release`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func preview_release(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:
```

暂时生成真实格式的目标产物，比较上次发布后回收预览目录。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | 作者 Profile。 |
| `options` | 本次操作和目标选择。 |

返回：本次操作的结果与批次凭据。

结构：

- `options`: 新编译支持 target 或 targets、strict、register_ids、expected_input_digest、expected_release_base 及编译选项。预览或发布已有 candidate_batch 时只接受目标断言、发布门禁和授权。
- `return`: success、error、publication_status（committed、not_committed 或 unknown）、published（未知为 null）、commit_exit_code、commit_diagnostic、candidate_sha256、candidate_path、manifest_path、manifest、release_diff、failed_target 和 report。

<a id="member-gfconfigpipeline-methods-publish_release"></a>

### `publish_release`

- API：`public`
- 首次版本：`unreleased`

```gdscript
func publish_release(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:
```

验证所有选定目标并显式切换发布目录。可以直接发布先前编译的候选批次。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | 作者 Profile。 |
| `options` | 本次操作和目标选择。 |

返回：本次操作的结果与批次凭据。

结构：

- `options`: 新编译支持 target 或 targets、strict、register_ids、expected_input_digest、expected_release_base 及编译选项。预览或发布已有 candidate_batch 时只接受目标断言、发布门禁和授权。
- `return`: success、error、publication_status（committed、not_committed 或 unknown）、published（未知为 null）、commit_exit_code、commit_diagnostic、candidate_sha256、candidate_path、manifest_path、manifest、release_diff、failed_target 和 report。

<a id="member-gfconfigpipeline-methods-export_profile"></a>

### `export_profile`

- API：`public`
- 首次版本：`12.0.0`

```gdscript
func export_profile(profile: GFConfigPipelineProfile, options: Dictionary = {}) -> Dictionary:
```

将所选消费目标直接导出到声明路径。dry_run 只预检本次文件写入；使用 publish_release 发布批次。

参数：

| 名称 | 说明 |
|---|---|
| `profile` | 导表 Profile 资源。 |
| `options` | 本次导出覆盖选项，支持 output_path、build_options、save_options、access_output_path、access_options、access_class_name、access_provider_accessor、changed_only、manifest_path、write_manifest、manifest_options、manifest_metadata、scan_filesystem 以及 build_database() 的直接选项；三个非空产物路径都必须位于 res:// 或 user:// URI 域。 |

返回：导出结果。

结构：

- `profile`: GFConfigPipelineProfile resource。
- `options`: Dictionary，可包含 output_path、build_options、save_options、access_output_path、access_options、access_class_name、access_provider_accessor、database_id、version、metadata、validate_database、validate_schema、parse_options、rebuild_indexes、changed_only、manifest_path、write_manifest、manifest_options、manifest_metadata、scan_filesystem、max_freshness_file_bytes、max_freshness_total_bytes 和 max_freshness_entries；save_options、access_options 与 manifest_options 可分别包含 allow_parent_output_path、allow_gf_source_output 和 allow_unowned_overwrite。allow_parent_output_path 只允许在既有 resource URI 域内规范化，不能越过 URI 根。批量导出会强制所有 constituent 禁止 scan，并且仅在整批事务成功后按顶层 scan_filesystem 执行一次编辑器扫描。可另含 target:String/StringName、register_ids:bool（默认false）、expected_input_digest:String。待登记变化仅在显式register_ids时写入；dry_run只预览，expected_input_digest必须匹配capture_inputs的凭据。
- `return`: Dictionary，包含 success、database、report、table_results、build_result、save_result、access_result、manifest_path、manifest、manifest_result、source_validation_report、profile_id、output_path、error、transaction_result、recovery_required、recovery_action 和 recovery_transaction；写 manifest 时会在事务完成前复核 source_receipt，来源变化会回滚整批产物；recovery_required 为 true 时调用方必须按 recovery_action 使用 recovery_transaction 完成结果要求的终态动作。build_result另含input_capture:Dictionary（GFConfigPipelineArtifactManifest.capture_inputs结果）和stable_id_plan；登记簿写入归同一文件事务，所有导出均复核输入，来源变化则拒绝或回滚。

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

保存配置数据库资源。

参数：

| 名称 | 说明 |
|---|---|
| `database` | 要保存的配置数据库资源。 |
| `output_path` | res:// 或 user:// 输出 URI；resource 格式必须使用当前 ResourceSaver 为 database 声明的扩展名，JSON 格式不受该扩展名规则约束；成功结果会返回规范化后的 URI。 |
| `options` | 保存选项，支持 output_format、include_schema、include_indexes、indent、sort_keys、overwrite_existing、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run 和 artifact_metadata。 |

返回：保存结果。

结构：

- `options`: Dictionary，可包含 output_format、include_schema、include_indexes、max_depth、max_nodes、max_output_bytes、indent、sort_keys、overwrite_existing、allow_parent_output_path、allow_gf_source_output、allow_unowned_overwrite、dry_run 和 artifact_metadata；allow_parent_output_path 只允许规范化 URI 根内的父级片段，allow_gf_source_output 只放行 res://addons/gf 源码目录保护，三个 JSON 预算会被框架绝对上限约束，allow_unowned_overwrite 仅用于调用方已明确确认现有文件所有权的迁移场景。
- `return`: Dictionary，包含 success、path、format、error_code、error、artifact_report、status、written、changed 和 dry_run。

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
- `return`: Dictionary，包含 success、skipped、path、class_name、schema_count、input_schema_count、emitted_schema_count、skipped_schema_count、issues、error_code、error 和 artifact_report；schema_count 是 emitted_schema_count 的兼容字段。
