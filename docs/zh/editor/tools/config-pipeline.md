# Config Pipeline 导表工具包

`gf.tool.config_pipeline` 是可选制作期工具包，用于把通用 CSV / JSON / ConfigFile / XLSX 表来源构建为 `GFConfigTableResource` 或 `GFConfigDatabaseResource`，再保存为 Godot 原生 `.tres/.res` 或通用 JSON 导出。它适合编辑器按钮、CI 校验或项目导表脚本复用同一套 GF 配置表 schema、报告和 Resource Provider。

## 定位

启用 GF 编辑器插件后，可在 **项目 → 工具 → GF → 项目工具 → 导出配置表** 打开此工具贡献的工作台。Headless Runner 和编辑器页属于同一可选工具；项目运行时只依赖生成的配置资源与 Provider。

消费目标隔离、稳定 ID 和差异预览见[配置目标与变更管理](config-pipeline-targets.md)。

## 从第一张表开始

1. 点击 **创建可运行示例**，确认项目中的样例根目录。工具以 create-only 事务创建 `data/config/items.csv`、对应的 Keep 导入配置、`config/build/main.tres`、读取脚本和示例场景；已有目标不会被覆盖。Keep 避免 Godot 把配置 CSV 当作翻译表导入。对已有配置 CSV，请在 Import 面板显式选择 Keep，工具不会改写已有来源的导入选项。
2. 点击 **导出**。默认生成 `generated/config/main.tres`、`generated/config/gf_config_access.gd` 和数据库旁的 manifest。默认访问器类名为 `GFConfigAccess`；路径或全局类名已被占用时，新任务会选择带序号的建议名称，并在产物页展示。
3. 运行 `config/examples/read_config.tscn`，应看到 Potion 和 Ether。读取示例使用真实数据库路径，通过 `GFResourceConfigProvider.from_database()` 显式创建 Provider，不要求项目安装全局配置单例。
4. 修改 CSV 后重新导出。工作台显示旧结果已过期，不自动改写来源或执行导出。

已有 CSV/XLSX 可使用 **新建任务**，填写来源、数据库名、输出目录，再保存 Profile。来源页可选择格式、表名、Sheet 和物理表头行；非空 Sheet 名优先，空名使用 `sheet_index`。未指定名称和索引时读取首张数据表，显式索引必须是范围内的非负 `int`，包括同时指定名称的情况。字符串、浮点数、布尔值和 `null` 均拒绝。只读预览显示实际 Sheet、总行数和前 100 行 / 32 列。XLSX 不计算公式，可能读取 Excel 已保存的缓存值；缓存不保证最新。CSV/XLSX 类型声明错误显示真实表头或类型行及原始列，双击问题定位来源文件；JSON 没有真实坐标时不会构造行列号。

### 预设、草稿与保存

新任务复制 `gf.config.basic` v1 的生效值：类型化表头、`id_field = id`、`require_unique_id = true`、类型化记录访问器。`id:int!` 只声明必填和非空；唯一性来自独立的 Schema 选项，并在转换后检查，因此 `01` 与 `1` 在整数 ID 列中冲突。

打开的 Profile 是独立草稿。来源、Schema、产物选项均先修改草稿，**保存并校验 / 保存并导出** 会先显式保存。换任务、重载、关闭任务提供保存、放弃、取消；取消保留草稿。关闭后重开配置窗口或刷新 GF 编辑器贡献时，未保存任务保留当前草稿；宿主撤销上下文时取消预检、关闭对话框，使旧控件和迟到确认失效，重新绑定保留草稿。贡献暂时不可用时，页面保留为只读草稿，恢复相同贡献后继续编辑。插件卸载时把未保存草稿放入项目 `.godot/editor` 缓存，可用 **恢复卸载前草稿** 找回并另存。编辑器缓存不是团队 Profile，也不是自动提交。

**比较 / 重新应用预设** 先展示当前值与预设值，仅修改预设管理的 Schema 选项和访问器选项；路径、显式 Schema、索引、引用和额外选项保持当前值。显式 Schema 继续优先。应用只改变草稿，保存前可放弃并重载；已有 Profile 不会因框架预设升级而自动变化。版本和管理值快照保存在 Profile metadata。

**设为项目默认** 只显式保存 `gf/config_pipeline/default_profile_path`。来源目录、输出目录和规则仍属于 Profile。工作台打开和预览均不会写 `project.godot`。若 Profile 在磁盘上被其他工具修改，保存和执行会拒绝使用过期草稿，要求重载或另存。

已有 Profile 中的空来源会显示为无效项；选中后可用 **删除来源** 修复，修改仍需显式保存。空来源或清空选择会同时解除 Schema 编辑绑定，旧表单不能继续修改上一来源。

### Schema、引用与结果

Schema 页可从最近一次成功且未过期的校验复制推导结果，也可创建显式 Schema。支持字段类型、必填、允许 null、JSON 默认值（Enter 应用）、范围规则、索引和跨表引用。复杂字段通过 Profile Inspector 编辑 `type_definition` 资源；Schema 页会提示该类型声明生效，并隐藏被覆盖的普通类型选择。引用目标从当前任务的表中选择，显式目标 Schema 提供字段候选；复合字段使用逗号列表。自定义校验器继续保留，可在 Profile Inspector 中编辑。编辑器内执行的自定义 Resource / 校验器须显式标注 `@tool`；工作台会拒绝加载不具备编辑器执行资格的脚本并给出路径，此类任务仍可使用 CLI。

选择或复制 Schema 时先准备独立副本；循环或超预算导致复制失败，会显示原因并保留原 Schema、草稿状态和已有结果。打开 Profile 失败时保留原草稿和保存身份，并显示本次加载错误；显式 Schema 复制失败不会退回自动推导。只有明确清空选择才会移除当前显式 Schema。

校验、预览导出和导出均调用 `GFConfigPipelineCommand` / Runner。结果页保留原始报告、真实来源位置、产物状态和恢复状态。`strict`、`dry_run`、`write_manifest` 属于本次执行，不随 Profile 保存。严格模式可能在写出文件后因 warning 返回失败；页面只在实际写出产物时显示“文件操作已完成；严格质量检查未通过”。只读结构检查和未写出产物的操作会保留各自的检查结果，不宣称文件已写入。

新建任务会记录首张表的目录及输出目录。已有任务请先保存[作者输入与专属生成目录](config-pipeline-targets.md#生成目录与手工保存)声明 `input_roots` 和 `generated_root`，将原表和外部 Schema 放在已声明的输入范围内。生成目录内声明的同名文件可能被替换。`dry_run` 不创建输出文件或输出目录。真实 Resource 保存会创建所需父目录；失败补偿可能留下空目录。若报告要求 `recovery_required`，先使用 **重试报告要求的恢复动作** 完成清理或回滚，工作台会阻止后续写入。

Profile 已写入但清理失败时，成功重试会完成该次保存的路径与版本记录。恢复期间新增的草稿修改仍保持未保存；外部文件变化仍要求重载或另存，恢复不会覆盖这些改动。

### 响应性和 CLI

工作台执行范围为 1–16 个来源、单文件不超过 2 MiB、累计不超过 8 MiB、实际布局记录累计不超过 **4,000 个单元格**。字段计数发生在类型行剔除和转换前；Array/Dictionary 字段仍是一格。这是小表工作量边界，不是固定运行时间或内存保证；复杂数组规则、自定义校验器、磁盘和硬件仍会影响耗时。

读取、布局解析、预览和执行前计数使用工具拥有的后台任务。取消在读取/解析阶段边界生效，不能中断正在执行的解析器；来源或草稿改变会使旧任务结果失效。预览展示前核对其独立来源收据，之后仅在页面可见且闲置时每两秒有界复核；外部文件变化会显示“预览已过期”，不依赖上次 Runner 结果。校验、资源物化和文件事务仍同步执行，开始提交后没有硬取消按钮。实际 Pipeline 在语义验证前再次检查同一累计单元格预算，Reader 再次检查单文件大小，防止来源在预检后变大绕过执行限制。

Windows / Godot 4.7.2 的一次本地整数表测量中，10×100×20 的 Validation 从修复前约 122 秒降至约 4.36 秒；10×1000×20 全流程约 41.85 秒（读取 0.012 秒、布局 0.694 秒、验证 38.97 秒、物化 0.851 秒、访问器生成约 0.101 秒、数据库保存约 0.727 秒）。4,000 单元格样本全流程约 1.22 秒。这些分阶段样本不含 manifest、编辑器文件系统扫描及自定义规则；同样大小的正常 Command 加 manifest 导出实测约 2.18 秒。它们是这次机器上的观测值，不是阻塞时间上限或性能承诺；因此大表使用独立终端，避免阻塞编辑器。

**复制等价 CLI** 使用当前已保存 Profile、本次选项和工作台相同的预算，按 PowerShell 参数引用生成。超出工作台范围时，在独立终端中按实际任务调整 `--max-validation-cells` / `--max-source-bytes`，或省略前者使用后端原有不限制行为；后端单文件读取仍有自己的默认预算。不要将调大预算理解为耗时保证。UI 没有 Excel 往返编辑或公式计算能力。

## 后端模型

`GFConfigPipelineTableSource` 描述单张表的来源路径、格式、schema、解析选项、schema 推导选项和导出元数据。它只描述“这张表从哪里来、如何解析和校验”，不规定业务表名、字段语义、目录布局或发布流程。

`GFConfigPipelineProfile` 描述一批表来源、数据库标识、版本、输出路径、构建选项和保存选项。它也可以显式配置访问器脚本输出，让同一次导表顺带生成静态配置访问脚本。Profile 适合保存为 `.tres`，让项目导表命令、编辑器按钮或 CI 只读取一份批量构建声明。

`GFConfigPipeline` 是编排入口：它按 Reader、Layout、Validation、Target 和 Commit 的固定职责链执行编译，不再同时持有每种格式解析、语义校验、目标编码和文件回滚实现。构建结果继续返回表或数据库 Resource，同时通过 `ir` 暴露实际交给 Target 的版本化中间表示。

`GFConfigPipelineRunner` 从 Profile 资源路径加载 `.tres/.res`，再调用 Pipeline 构建或导出，并返回统一 Dictionary 报告。它适合作为 CI、编辑器按钮或项目脚本的 Godot 原生入口。

`GFConfigPipelineCommand` 是 Runner 之上的命令参数适配器。项目可以用 Godot headless 直接运行它，获得 exit code、JSON 报告和 dry-run 产物预检，而不需要在项目侧重复解析命令行参数。

`GFConfigPipelineArtifactManifest` 记录本次导出的输入、编译来源、选项和产物摘要，供项目排障或审查。每次导出都会执行编译与校验。

## 分阶段编译与版本化 IR

内置 Pipeline 使用五个彼此独立的阶段：

- `GFConfigPipelineReaderStage` 只处理来源存在性、文件大小预算和原始载荷读取。它单次读取实际字节，并返回包含规范路径、精确字节数和 SHA-256 的 `source_receipt`；CSV、JSON、ConfigFile 从同一字节快照解码文本，XLSX 把收据随路径载荷交给下一阶段。
- `GFConfigPipelineLayoutStage` 只把载荷解码为记录、表头和 `row_locations`。CSV / JSON / ConfigFile 复用 `GFConfigTableImporter`；XLSX 在任何 entry 读取前先通过框架共享的有界 ZIP 预检，并以 Reader 收据复核 archive 身份，再把 ZIP / XML 预算与 sheet 布局解析收敛在该阶段。四个语义 XML entry 只有在正常 EOF、根元素完整闭合且没有截断尾部时才会提交解析结果。
- `GFConfigPipelineValidationStage` 负责记录规范化、类型化表头、schema 复制或推导、字段转换和语义校验。只有完整通过的结果才生成 `GFConfigPipelineTableIR`。
- `GFConfigPipelineTargetStage` 接受 IR 完成 Resource 物化，并将数据库 Resource 转换为 JSON-safe 数据及稳定 JSON 文本；缩进、键排序和变体编码都属于 Target 语义，它不会重新读取来源或推导 schema。JSON 转换始终限制递归深度、节点数和输出字节数，并拒绝 Array/Dictionary 循环；调用方只能在框架绝对上限内收紧或放宽默认预算。
- `GFConfigPipelineCommitStage` 把 ResourceSaver 等专用 writer 接到框架级 `GFArtifactWriteTransaction`，只负责多产物写入前快照、成功清理和失败逆序回滚，不复制事务实现、不解释产物内容，也不决定输出路径策略。

`export_profile()` 的顶层结果保留 Commit Stage 的完整 `transaction_result`，并镜像 `recovery_required` / `recovery_action` / `recovery_transaction`。只要回滚或快照清理尚未终结，导出就不会报告成功；调用方必须按稳定恢复动作修复介质或权限条件，并在同一宿主调用 `GFConfigPipeline.recover_export(recovery_transaction)`，由持有事务的阶段重试对应动作，不能重新执行整条导表流水线来覆盖未完成事务。批量导出会强制 database、access script 与 manifest constituent 使用 `scan_filesystem = false`，避免事务尚未终结时产生未纳入回滚的 `.gd.uid`；只有完整 `complete()` 成功后才按顶层 `scan_filesystem` 执行一次编辑器扫描。写入 manifest 的导出还会在事务完成前重新检查所有来源：任一当前文件与编译 `source_receipt` 不同，`source_validation_report.stable` 就为 `false`，整批 database、access script 与 manifest 会一起回滚。

`GFConfigPipelineTableIR` 与 `GFConfigPipelineIR` 都带 `FORMAT` 和 `FORMAT_VERSION`。每个目标独立编译。创建表时，记录、Schema、列定义、来源映射和元数据一起编译成带类型的声明。跨表使用主键。原生资源按存储字段或外部路径还原，带业务脚本的资源由项目先提取声明值，见[配置值和资源引用](../../standard/utilities/io/config-remote-outbox/config-provider/relations-builds/indexes-references.md#compiled-references)。每次读取都得到独立的可写结果，修改结果不会改写作者输入或下一次读取的内容。数据库拒绝重复表名，只有 `seal()` 成功后才能交给 Target。封存后不能再注册表。`get_tables()` 返回独立数组，元素是封装了这些快照的表。

IR 的 `get_records()`、`get_schema()`、`get_source_map()`、`get_declaration_location()`、`get_metadata()` 和 `describe()` 统一返回 `GFConfigIRReadResult`。先检查 `success`，再取 `value`。未声明 Schema 时读取可以成功且值为 `null`。如果无法无损读取，`error` 给出原因，`value` 为 `null`，整个描述也会报告失败。业务元数据可以自由使用 `error` 和 `success` 等同名键。

项目或独立工具插件确实需要替换来源或目标时，可以继承对应 Stage，并通过 `configure_stages()` 注入。自定义阶段必须保持内置输入输出契约，只替换稳定机制；远程表服务、业务字段解释、分端裁剪、热更新签名和发布审批仍应留在项目流水线。`get_stage_descriptors()` 会按实际执行顺序返回阶段 ID、实现版本、实现路径、`implementation_dependencies` 和契约，可用于诊断、编译指纹与工具展示。具名脚本会自动提供 `implementation_path`；必需文件列入 `required_implementation_dependencies`，其他输入列入 `implementation_dependencies`。详见[导出目标与生成器](config-pipeline-targets.md)。项目阶段可在具体脚本中覆盖 `get_stage_descriptor()`，提供区分实现的 `implementation_variant` 和稳定表示所有影响产物设置的 `configuration_key`（无设置时显式填空字符串）。自动导表为项目扩展重新编译入口。请提供无参构造函数，通过实例字段传递配置，并为内部类声明宿主。详见[扩展的执行条件](config-pipeline-targets.md#自动导表如何执行项目扩展)。每次导出都会执行校验与生成。

## 构建工作预算

`build_table()`、`build_table_from_text()` 和 `build_database()` 在每次顶层构建创建新的 `GFConfigWorkBudget`。在一个目标内，全部来源共享累计预算，单表成功不会为下一张表重置额度。多个目标各自建立预算。Profile 的 `build_options.work_limits` 或构建调用的 `work_limits` 可覆盖[配置工作预算](../../standard/utilities/io/config-remote-outbox/config-provider/validation-importer/json-csv-import.md#工作预算与批次)。顶层构建不接受外部 `work_budget`；句柄只在阶段间传递，避免独立构建意外共用历史计数。

请在调用前设置预算，例如 `pipeline.build_profile(profile, {"work_limits": {"max_input_bytes": 4096}})`。入口先准入声明，再运行 `make_build_options()`，回调返回的限额不会重设本次预算。`build_options.work_limits` 按字段合并 Profile 默认值，顶层 `work_limits` 整体替换，缺省字段使用框架默认值。各层的非法限额都会被拒绝。纯构建仅从保存及访问器选项中提取目标路径权限，清单、生成和作业控制参数不进入其预算、快照或回调。项目自定义参数仍参与构建。导出时各阶段按目标累计消耗。

预算选项只能由构建入口声明，`source.parse_options` 和构建的 `parse_options` 中不能放 `work_limits` 或 `work_budget`。Reader 在分配载荷前检查剩余输入额度；文本由 Importer 计入原文 UTF-8 字节，XLSX 计入归档字节及展开后实际单元格文本。Validation 在复制 Layout 数据前再次执行数据图准入，因此自定义 Layout 也必须遵守相同数据合同。原有文件、XLSX 和 `max_validation_cells` 限制继续作为额外约束；`max_validation_cells = -1` 不能关闭工作预算。

严格模式要求 `sheetData` 直接位于 `worksheet` 下且不能重复。只有 `worksheet/sheetData/row/c` 和 `sst/si` 下的合法值、正文或富文本片段参与读取。自定义预览节点不得插入数据行或共享字符串，扩展列表不参与数据读取。合法字符串中的注音正文不参与拼接，严格模式拒绝错位的 `rPh` 及其包裹的数据行。行号与单元格坐标中的行部分限 1 至 1048576 的 ASCII 十进制整数，不允许正号或前导零。普通表和结构化表都可省略 `row@r`。首行缺省为 1，之后按上一逻辑行加一，空行也占位。显式无效行号会失败。行号和单元格坐标必须唯一。每个单元格最多有一个与其类型匹配的值来源。内联字符串使用 `<is>`，其他值使用 `<v>`，空元素也计入总数。值节点和文本节点只读取直接属于自己的字符，注释分段和 CDATA 按顺序合并。共享字符串与内联字符串支持富文本片段。重复来源、混用来源或在 `<v>`、`<t>` 内嵌子元素会使预检和导出失败，已发布的资源保持不变。

工作簿部件中的十进制和十六进制字符引用必须符合 XML 1.0 的字符范围。普通正文不能直接包含 `]]>`，需要写成 `]]&gt;`。合法实体、补充平面字符、注释及 CDATA 仍可使用。严格导入同时校验 XML 声明、标签和属性语法，在解码前把字面 CRLF 和单独的 CR 统一为 LF。内联字符串、共享字符串、公式缓存和 CDATA 都遵循这条规则，字符引用 `&#13;` 仍表示 CR。

严格模式下，文件标为原生布尔格的 `<c t="b">` 只接受值 `0` 或 `1`。例如 `<v>true</v>` 会在预检和写入前报出工作表名和坐标，空的 `<v/>` 保留缺值语义。宽松读取会把其他非空内容原样交给字段转换。策划要填 `YES` 等文本时，使用普通格并把表头声明为 `bool`。

XLSX 的 XML 根元素深度为零；每个已解析的物理单元格都计入输入字节，包括重复引用的共享字符串、被同坐标后续单元格覆盖的值及裁剪前的空白。交给行解析器的最终文本不重复计量。文本构建入口向自定义 Layout 提供包含 BOM 的真实 UTF-8 `size_bytes`；读取成功后的预算失败仍在表结果中保留该次 `source_receipt`，便于追溯实际参与处理的来源。

构建阶段生成 Resource 与 IR，不消费工作预算中的文本 `output_bytes`。Target 的 JSON 导出继续使用自身选项中的 `max_depth`、`max_nodes` 和 `max_output_bytes`；它们与构建的 `work_limits` 分别约束不同操作。

任一阶段失败时，构建不交付可用的部分数据库或 IR，也不进入产物发布。报告保留错误分类和来源，调用方修正输入或容量后重新构建。自定义 Stage 仍须遵守阶段合同；预算不会抢占其内部代码，也不能为原生解析或 Resource 属性提供进程级内存保证。

[资源发布校验](config-pipeline-targets.md#资源发布校验)说明了原生资源的字符串限制、暂存回读和额外工作预算。

## 典型流程

```gdscript
var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
source.table_name = &"items"
source.source_path = "res://data/items.csv"
source.source_format = GFConfigPipelineTableSource.FORMAT_AUTO
source.schema = item_schema

var pipeline: GFConfigPipeline = GFConfigPipeline.new()
var options: Dictionary = { "database_id": &"main", "version": "dev" }
var result: Dictionary = pipeline.build_database([source], options)

if not GFVariantData.get_option_bool(result, "success"):
	return
var compilation_ir: GFConfigPipelineIR = result.ir
var description: GFConfigIRReadResult = compilation_ir.describe()
if not description.success:
	push_error(description.error)
	return
print(description.value)
pipeline.save_database(result.database, "res://generated/config/main_config.tres")
```

需要给外部流水线、差异审查或热更新打包前置流程使用时，可以把同一份数据库保存为 JSON：

```gdscript
pipeline.save_database(database, "res://generated/config/main_config.json", {
	"include_schema": true,
	"include_indexes": false,
})
```

JSON 导出包含稳定格式标识、数据库 ID、版本、元数据、表名、记录和可选 schema 摘要；默认不写入可由运行时重建的索引缓存，避免把导出文件变成冗余快照。`make_database_export()` 可在不写文件时返回同结构字典，供 CI 检查或项目侧打包器继续处理。`max_depth`、`max_nodes` 与 `max_output_bytes` 分别限制结构深度、转换节点和最终 UTF-8 文本；负数、零或过大的请求都不会关闭框架硬上限。

`save_database()` 和访问器生成结果会返回 `artifact_report`，记录本次产物是 `new`、`changed`、`unchanged`、`skipped` 还是 `failed`，以及 `written`、`changed`、`dry_run` 和错误码。需要在 CI、编辑器预览或提交前审查中只看差异而不落盘时，可以传入 `dry_run: true`；需要防止覆盖已有产物时，可以传入 `overwrite_existing: false`。

所有公开 Config Pipeline 写入口、Profile/Runner preflight、`dry_run` 与真实写入统一只接受 `res://` 或 `user://` 输出 URI。裸相对路径、主机绝对路径、未知或大小写错误的 URI scheme 会失败；成功结果和 artifact report 使用规范化后的 URI。`GFConfigPipeline` 的 database/access/manifest writer 以及 Profile/Runner 路由还会在任何产物 I/O 前闭合整批路径，并默认拒绝 `..` 父级片段；受信调用方可以对单个产物显式设置 `allow_parent_output_path: true`，但它只允许在既有 resource URI 域内折叠父级片段，不能越过 `res://` / `user://` 根，也不能授权主机文件系统路径。独立单文件保存时，`allow_gf_source_output` 可单独放行受保护的 GF 源码目录，`allow_unowned_overwrite` 可跳过旧产物归属确认。自动导表始终受 `generated_root` 约束，拒绝写入 GF 源码目录。直接 `GFConfigAccessGenerator` 保留通用文本 writer 合同，不识别这些 Config Pipeline 路由授权选项。resource 格式的数据库输出还会在 ownership 与产物 I/O 前，以当前 `ResourceSaver` 为该数据库声明的扩展名列表校验目标；该规则对扩展名大小写不敏感，也同样作用于 `dry_run` 与真实保存。显式 JSON 格式不套用这项 ResourceSaver 策略。`dry_run` 证明确定性的路径、所有权与已声明格式策略已通过，不承诺自定义 saver 的额外路径识别、权限、磁盘状态或并发写入不会在真实提交时变化。Profile 里的普通构建选项只会保留导表自身识别的键；Runner 的 `dry_run`、`manifest_path` 等执行期选项不会混入数据库构建配置。

需要追溯导出的依据时，可以让 Runner 为本次成功导出写入产物清单。清单列出作者声明、编译时来源收据、实际目标和输出文件。

当前 artifact manifest 格式为 v2，成功状态和 issue/error/warning 计数一起绑定到清单摘要。旧版或已损坏的清单无法作为有效来源凭据。确认目录内只保留生成物后，正常导出即可重新生成已声明的清单。

每次导出都会重新校验当前输入并生成所选目标。可选清单记录作者声明、实际目标设置、编译器依赖和产物摘要，供项目追溯。表格、Profile 和依赖文件受既有单文件、总字节及条目数上限保护。

```gdscript
var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
var run_result: Dictionary = runner.export_profile_path("res://config/build/dev_profile.tres", {
	"manifest_path": "res://generated/config/main_config.tres.manifest.json",
})
```

显式给出 `manifest_path` 会写入该路径。只设置 `write_manifest: true` 时，默认路径为 `output_path + ".manifest.json"`。项目自行决定如何部署与启用产物。

批量导表可以把来源和输出保存进 Profile：

```gdscript
var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
profile.profile_id = &"dev"
profile.database_id = &"main"
profile.version = "dev"
profile.generated_root = "res://generated/config"
profile.output_path = "res://generated/config/main_config.tres"
profile.sources = [source]

var export_result: Dictionary = pipeline.export_profile(profile)
```

如果希望同一次导表同步生成静态访问器，给 Profile 配置 `access_output_path`。`access_options` 会传给 `GFConfigAccessGenerator`，因此可以选择是否生成 typed record 包装。非空的 Unicode 表名无法直接产生 ASCII 标识符时会使用稳定的 `table_<sha256-prefix>` 内部标识，但访问器仍保留原始表名；生成结果公开 `input_schema_count`、`emitted_schema_count`、`skipped_schema_count` 和 `issues`，只要有输入 schema 缺少表名就会在写文件前失败关闭：

```gdscript
profile.access_output_path = "res://generated/config/gf_config_access.gd"
profile.access_class_name = "GFConfigAccess"
profile.access_provider_accessor = "Gf.get_utility(GFConfigProvider) as GFConfigProvider"
profile.access_options = {
	"include_typed_records": true,
}

var export_result: Dictionary = pipeline.export_profile(profile)
var access_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "access_result")
var artifact_report: Dictionary = GFVariantData.get_option_dictionary(access_result, "artifact_report")
```

没有配置 `access_output_path` 时，Profile 导出只构建并保存数据库，`access_result.skipped` 会为 `true`。访问器生成失败会让本次 `export_profile()` 返回失败，但已经构建出的数据库资源仍会留在结果字典中，便于 CI 或编辑器工具展示问题。

需要从资源路径执行时，使用 Runner：

```gdscript
var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
var run_result: Dictionary = runner.export_profile_path("res://config/build/dev_profile.tres")
```

需要在 CI 或本地批处理里直接执行同一份 Profile 时，可以使用工具包自带的 Godot 原生命令入口：

```powershell
godot --headless --path . -s res://addons/gf/tools/config_pipeline/gf_config_pipeline_cli.gd -- --profile res://config/build/dev_profile.tres --operation export --json --strict
```

常用参数包括：

- `--operation export --targets client,server` 分别读取、校验和生成两端产物。使用 `--target client` 可单独生成客户端文件，`--dry-run` 预检本次输出。固定 ID 的历史、同步、重启和回滚由项目管理。[多目标导出与项目扩展](config-pipeline-targets.md)
- `--output <URI>`：以 `res://` 或 `user://` URI 覆盖 Profile 的 `output_path`。
- `--access-output <URI>`、`--class-name <name>`、`--provider-accessor <expr>`：以 resource URI 覆盖访问器输出，并覆盖生成配置。
- `--dry-run`：执行构建和产物预检，但不写入数据库或访问器文件。
- `--manifest <URI>`：以 `res://` 或 `user://` URI 覆盖 artifact manifest 输出和读取路径。
- `--write-manifest` 在成功导出后记录本次产物清单。
- `--strict`：把校验 warning 也视为命令失败，适合 CI。
- `--json` / `--compact`：输出结构化 JSON 报告，便于外部流水线解析。

命令成功返回 `exit_code = 0`；Profile 加载、构建、保存或严格校验失败返回 `1`；参数错误返回 `2`。同一能力也可以在编辑器工具或项目脚本中直接调用：

```gdscript
var command: GFConfigPipelineCommand = GFConfigPipelineCommand.new()
var command_result: Dictionary = command.run(PackedStringArray([
	"--profile",
	"res://config/build/dev_profile.tres",
	"--dry-run",
	"--json",
]))
```

生成的 `GFConfigDatabaseResource` 只作为表资源聚合产物保存；运行时读取 Godot Resource 时使用 `GFResourceConfigProvider.from_database(database)` 接入 `GFConfigProvider` 的整表、按 ID 和命名索引查询入口。访问器脚本只是制作期生成的轻量 GDScript 封装，可以提交到项目版本库，也可以由项目 CI 生成后参与校验。JSON 导出是通用数据产物，适合交给项目侧热更新、签名、压缩或远端发布流水线继续处理。

运行时或工具侧需要对配置记录做临时筛选、排序、分页或字段路径读取时，可以用 `GFConfigTableQuery` 包装 `GFConfigTableResource` 或记录数组。它只提供通用记录查询，不替代 `GFConfigProvider` 的整表、按 ID 和命名索引入口，也不写入具体表的业务访问规则。

## 表结构声明

项目可以继续显式提供 `GFConfigTableSchema` 资源；这是最稳定、最适合复杂校验和跨表引用的方式。对于轻量 CSV / XLSX 表，也可以在 `schema_options` 中开启类型化表头，让导表工具从表头生成通用 schema：

```gdscript
source.schema_options = {
	"typed_headers": true,
	"id_field": &"id",
	"require_unique_id": true,
}
```

启用后，表头可以写成 `id:int!`、`name:string`、`power:float`。冒号前是生成后的字段名，冒号后是通用值类型；`!` 表示必填且不允许 `null`，`?` 表示允许空值。支持的类型包括 `any`、`bool`、`int`、`float`、`string`、`string_name`、`vector2`、`vector2i`、`color`、`dictionary` 和 `array`。导入到资源中的记录字段会被清理为 `id`、`name`、`power` 这样的稳定字段名。

启用字段转换后，`allow_ai:bool` 接受 `true/1/y/yes/on` 和 `false/0/n/no/off`。严格模式只接受数值 0 和 1，普通模式按 Schema 的转换规则处理。普通导表、独立运行时及保留原始记录的行为见[布尔列转换](config-pipeline-layout.md#boolean-column-input)。

若字段名和类型分两行填写，在上例的选项中再设置 `source.schema_options["typed_header_type_row"] = true`。第一行写字段名，第二行写类型声明。类型行只用于生成 Schema，最终记录从第三行开始。

```csv
id,name,power
int!,string,float
1,Potion,2.5
```

类型化表头生成的是已有的 `GFConfigTableSchema` / `GFConfigTableColumn`，默认启用字段转换、默认不允许未声明字段。显式挂在 `source.schema` 上的 schema 优先级更高；类型化表头适合降低简单表的维护成本，不替代复杂表的索引、引用和业务校验资源。

显式 schema 可以通过 `GFConfigTableReference.SourceMode.ARRAY_ELEMENTS` 声明[数组元素跨表引用](../../standard/utilities/io/config-remote-outbox/config-provider/relations-builds/indexes-references.md#数组元素引用)。引用问题保留原 `field`，并用从 `0` 开始的 `element_index` 标识数组内的位置。Pipeline 还会从已有来源映射补充 `source` 和可用的单元格行列信息；JSON 来源只有文件位置时，不会生成不存在的行列坐标。原生 JSON、ConfigFile 或内存记录可提供 Array 值；内置 CSV 读取不会自动把单元格中的 JSON 字符串解析为数组，项目需要在自定义布局或转换阶段完成这类适配。

## 结构化表格布局

具有嵌套结构或多行集合的 CSV / XLSX 可通过 `parse_options.layout` 声明字段路径、记录分组和集合列。完整示例、多层与合并表头、横纵布局、多 Sheet 合并及失败边界见[结构化表格布局](config-pipeline-layout.md)。

## 查看生效结构

命令行的 `inspect` 操作执行完整构建校验，然后只返回生效 Schema、来源收据、记录数量和生成目标能力，不保存数据库、访问器或 manifest：

```shell
godot --headless --path <project> -s res://addons/gf/tools/config_pipeline/gf_config_pipeline_cli.gd -- --profile res://config/import_profile.tres --operation inspect --json
```

脚本可调用 `GFConfigPipelineRunner.inspect_profile_path()`，工作台也提供“查看生效结构”按钮。该按钮只读取已保存的 Profile；草稿未保存或有修改时，会提示先单独保存，不会隐式写入 Profile。结果中的 `schema_report` 只在整批成功后提供；失败保留原校验问题，不能把部分表描述当成已生效结果。报告不含记录值，来源收据来自本次实际读取，Schema 来自同一次已封存 IR；`schema_origin` 区分显式资源、类型化表头、自动推断或未声明。

## 使用边界

当前工具包只沉淀稳定通用机制：来源声明、版本化 IR、分阶段编译、Profile 路径执行、CSV / JSON / ConfigFile / XLSX 解析、schema 校验、跨表引用校验、记录转换、索引重建、`.tres/.res` 保存、JSON 目标和文件提交事务。

CSV 与 XLSX 会复用同一套表格预处理选项：`parse_options.comment_prefixes` 可过滤本地备注行和备注列，`comment_row_prefixes` / `comment_column_prefixes` 可分开控制；`condition_symbols` 配合 `enable_condition_directives` 可保留简单 `#if SYMBOL ...` / `#endif` 块内命中的数据行。`#if` 必须至少声明一个 symbol，裸指令会在对应物理行终止导入。这些选项只处理通用表格结构，不表达业务分端规则，复杂表达式或发布矩阵仍应放在项目流水线层。

XLSX 默认读取工作簿中的第一张数据表，显式索引按包含图表页、对话框页的原始顺序计算，也可以通过 `parse_options.sheet_name` 或 `parse_options.sheet_index` 选择工作表，通过 `parse_options.header_row` 指定普通布局的表头行。解析器限制 workbook entry 数量、行数、列数和单元格数量；[关系声明的工作簿、共享字符串、关系表和选中的数据表](config-pipeline-layout.md#xlsx-sheet-identity) 任一 XML 非正常结束、根不完整或存在截断尾部都会整表失败。`max_xlsx_file_bytes` 的负值只关闭项目配置的文件预算；共享 ZIP 读取边界仍有框架绝对 archive 与累计解压硬上限。结构化布局支持表头合并及显式多 sheet 合并；公式计算、样式日期语义、数据区合并填充、策划提交流程和分端发布策略由项目处理。

CSV / JSON / ConfigFile 的 Reader 默认用 `max_source_file_bytes = 64 MiB` 在读取前限制单文件，并与 Layout、Validation 共用本次构建的有限工作预算。文件局部限额不能替代批次累计额度；两者也不能证明原生解析峰值内存或主线程时间具有相同上界。处理不受信来源时，项目仍应收紧输入容量并执行来源级预检，必要时使用独立进程隔离。

选表前先核对[工作表身份与关系](config-pipeline-layout.md#xlsx-sheet-identity)。XLSX 的共享字符串按原始索引保留空项。`<si/>`、`<si></si>` 和 `<si><t/></si>` 都表示一个空字符串，仍计入 `max_xlsx_shared_strings`；后续单元格引用的索引不会因空项前移。

`GFConfigPipelineProfile` 只表达导表任务 manifest。`GFConfigBuildProfile` 仍负责按 groups / tags 裁剪 schema 或记录，两者可以组合使用，但职责不同。

`GFConfigPipelineRunner` 不解释命令行参数，不创建编辑器 UI，也不调用外部进程；`GFConfigPipelineCommand` 负责命令参数适配，同包工作台负责草稿和交互。远程拉取、策划提交流程、分端裁剪、热更新打包和加密压缩仍属于项目流水线策略。

## 从访问器反查声明

向 `GFConfigPipeline.trace_access_line(profile, exported, error_line)` 传入配置、单目标 `export_profile` 的成功结果和从 1 开始的访问器报错行号。成功后读取 `table`、`field` 和 `source_path`。工作表以构建时的作者 IR 为准，包含配置和调用参数的覆盖结果。单表读取 `sheet_name` 和零基 `sheet_index`。跨表合并按实际读取顺序返回 `sheet_names`，此时 `sheet_index` 为 `null`。工作表无法确认时返回 `unavailable`。有 `declaration` 时再取其 `line` 和 `column`。类型单独占一行时，声明位置仍指向物理表头。

同一访问器有多条报错时使用 `trace_access_lines(profile, exported, lines)`，传入含 1 至 256 个行号的 `PackedInt32Array`。按输入顺序检查 `locations` 的逐行结果。每批只核对一次配置和来源摘要，再校验访问器原始字节的 SHA-256，最后解码 UTF-8。访问器上限为 64 MiB。仅在编辑器按需使用。导出失败、仅预览、等待恢复、来源或输出变更时不使用旧映射。表名常量和访问方法可定位到表。启用 `include_typed_records` 后字段读取方法可定位到字段。唯一表头位置由作者 IR 提供，保留注释列和类型标记带来的物理列偏移。结构化表头按 `field_segments` 区分顶层字面字段 `["stats.hp"]` 和嵌套字段 `["stats", "hp"]`，顶层访问器只定位前者。合并多张表或无法确认唯一声明时不猜测单元格。共享辅助代码返回 `unmapped`。

迁移自定义生成器时，`build_source_with_report` 的成功报告必须包含源码、与输入一致的表数量和 `source_map`。不提供行映射的生成器请显式返回 `"source_map": []`，反查将返回 `unmapped`。需要行映射时，可用 `[{"first": 2, "last": 4, "table": "items", "field": "price"}]`。按一基行号升序排列闭区间，不能重叠或超出源码。仅定位到表时 `field` 为空字符串。直接生成和管线导出都会在写入前拒绝缺失或无效的映射。

直接调用生成器时，也可将 `build_source_with_report` 的结果和实际脚本文本交给 `GFConfigAccessGenerator.trace_source_line`。此低层入口只核对生成文本与传入的来源列表，调用方负责确保输入仍属同一批次。导出器通过 `source_line_offset` 标记文件头占用的行数，查询时自动扣除。行映射只随构建报告保留，不写入发行脚本。
