# 配置校验、多目标导出与项目扩展

[Config Pipeline](config-pipeline.md) 的目标隔离、项目校验规则与导出流程。

## 生成目录与手工保存

每份 Profile 在 `res://` 或 `user://` 下声明两类子目录，名称由项目决定。

- `input_roots` 是非空的作者数据目录列表，覆盖所有 CSV、XLSX、JSON 等原表和独立保存的表来源、Schema、字段等数据资源。内嵌资源按宿主文件处理。任务 Profile 自身和脚本可以单独存放，但也受覆盖保护。
- `generated_root` 是工具独占的生成目录。它必须与所有输入目录互斥，包含暂时未使用的输入目录。相同目录、任一方向的父子目录、大小写别名、链接和重解析点都会被拒绝。两个目录只是名字前缀相同，例如 `items` 与 `items_out`，可以并存。

工作台创建任务时把首张表所在目录写入「作者输入目录」。后续换源不会自动修改列表。可在 JSON 数组中显式添加目录，例如 `["res://config/items", "res://skills", "res://schemas"]`。输出默认使用 `res://generated/config/`。数据库默认仍在 `main.tres`，配置访问器改为该目录下的 `gf_config_access.gd`。自选目录时，两者直接写到所选目录内。通用入口 `res://generated/gf_access.gd` 和网络生成物位于默认配置目录之外。

**迁移已有任务**时，请同时填写作者输入目录和专属生成目录，并保存任务。选择一个只放生成物的目录，例如将表格、Schema、Profile 分别放在 `res://config/source/`、`res://config/schemas/`、`res://config/build/`，生成物统一放在 `res://config/generated/`。同步调整所有目标的数据库、访问器和显式清单路径，请通过 Godot 编辑器将旧的 `res://generated/gf_config_access.gd` 移至新目录并核对 UID，更新引用该脚本的路径。避免同时保留两个声明 `GFConfigAccess` 的脚本。先运行预检再导出。

- 临时换源时，只能使用当前任务声明的输入目录。已保存任务还会从磁盘独立读取原声明，避免未保存的修改把旧原表所在的目录变成输出。旧声明缺少目录时应先补齐并保存。若要重新分配目录，先保存新的表来源、外部资源和目录声明。纯内存任务也可以导出，纯构建无需填写目录。
- 独立保存的 `GFConfigPipelineTableSource` 也有自己的磁盘声明。即使它只挂在内存任务中，临时换源也不能覆盖磁盘声明引用的旧原表。要重新分配这块目录，需先保存外置来源，并更新仍声明该目录为输入的任务。
- 保护范围是本次调用中声明的目录、任务及其依赖。独立调用之间没有全项目登记或扫描。请勿将未声明的手写文件放入生成目录。
- 预检、选定目标、命令行覆盖和后台提交都受目录约束。数据库、访问器和启用的清单必须位于该目录内。额外的 `allowed_roots` 只能缩小范围，`overwrite_existing = false` 仍可阻止替换。框架在分派 JSON、资源和项目写入器前检查目标路径，直接保存同样执行 `allowed_roots` 限制。后台导出先核验最终路径，再写入暂存目录，宿主在提交前重新检查最终路径。自定义写入器须遵守传入的路径和预检选项。
- 自动导表按目录和本次声明的文件路径确定覆盖范围。即使旧库引用的 Schema 已删除，也可用新的有效输入重建。工具不会扫描并清空整个目录，改名或删除目标时请自行核对废弃文件。
- 单独调用 `GFConfigPipeline.save_database()` 只处理指定文件，默认仍检查磁盘上的归属标记。请先修复该文件缺失的依赖，或经人工确认后为该次保存显式传入 `allow_unowned_overwrite`。生成目录不会给手工保存授予额外权限。

## 批量导出

```gdscript
var tasks: Array[GFConfigPipelineProfile] = [items, skills]
var pipeline := GFConfigPipeline.new()
var preview := pipeline.export_profiles(tasks, {"dry_run": true})
if preview.success:
    var result := pipeline.export_profiles(tasks)
    if not result.success:
        push_error(str(result.failed_index, " ", result.error))
```

一次调用为每个任务调用一次 `create_pipeline()`，同一实例负责该任务的预检和交付。可在同一批次使用不同的校验器、输出语言和文件写入器。接收调用的 `pipeline` 只负责调度。此前通过调用方 `configure_stages()` 注入的定制行为，需移入相应 Profile 的工厂。单任务导出仍由调用方选择实例。

每份任务只能使用自己的输入范围。首次写入前，框架统一核验当前与磁盘声明、输入摘要、各活动目标的产物路径、编译阶段实现及 `implementation_dependencies`，并检查 `get_global_class_names()` 返回的符号。模板不能位于批次的生成目录内。匿名生成器可返回空名称列表。未启用的访问器不会占用模板或类名。

预检冲突时整批不写入。实际交付前再次核对目标与编译器指纹。各任务按顺序独立提交，运行中途失败时，先前完成的任务可能已发布，可按 `failed_index` 和 `results` 排查。

## 消费目标与字段边界

各目标的数据库和访问器路径共用写入器的 URI 规范化，并按忽略大小写的可移植身份检查冲突。首尾空白、点段或大小写别名不能形成独立产物；本次显式路径覆盖也不能占用其他目标或另一种产物的路径。

Profile 的 `consumer_targets` 最多容纳 64 个 `GFConfigPipelineConsumerTarget`。每个目标声明唯一 `target_id`、根表 `root_tables`、每表可见字段 `visible_fields`，以及数据库和可选访问器的输出路径。构建单个目标可使用 `--target` 或 `default_consumer_target`。导出时省略选择器会生成全部声明目标。`--targets client,server` 可指定目标集合，`--target client` 可单独导出一端。`--dry-run` 可预检同一选择。

```gdscript
profile.input_roots = ["res://config/source", "res://config/schemas"]
profile.generated_root = "res://generated/config"
var client := GFConfigPipelineConsumerTarget.new()
client.target_id = &"client"
client.root_tables = ["items"]
client.visible_fields = {
    "items": ["id", "name", "category_id"],
    "categories": ["id", "label"],
}
client.output_path = "res://generated/config/client.tres"
profile.consumer_targets = [client]
profile.default_consumer_target = &"client"
```

目标资源属于项目作者声明，可在 Inspector 或项目脚本中编辑。每个可见字段是一个**完整顶层值单元**：结构、数组、映射、多态等类型和值共同保留；这里没有嵌套路径过滤或通配符。需要分离的客户端与服务端数据应在作者 schema 中分成独立字段。未列出的字段、未声明的表默认不可见。

引用闭包由 schema 的引用声明计算，与当前行数、空数组或实际引用值无关。引用来源字段全部隐藏时，该引用不进入目标；复合引用只有部分来源字段可见、引用目标未授权，或目标键不可见时直接失败。必要的 ID 字段必须显式授权，闭包不会替项目扩大字段权限。样本推导 schema 不能作为消费目标授权依据，使用显式 schema 或类型表头声明。

源 IR 先执行作者规则。投影保留可见字段的完整类型与字段规则，移除不再完整的索引、隐藏引用及原始表级元数据；整记录/整表规则不复制到已裁剪 schema。目标始终重新执行跨表引用校验，即使调用方关闭普通数据库验证。IR 已有 schema 与来源定位证据，因此这一步复用原 IR，不增加另一套作者格式。

### 作者库的问题是否阻止导出

`--target client` 和 `--targets client` 都先校验完整作者库，再校验所选目标。默认 `profile.build_options["author_validation_policy"] = "block"`。如果只对其他端可见的引用有错，项目可以选择 `"report"`，让作者库校验错误作为警告保留原始行列及 `author_severity`；显式严格模式仍会阻止有警告的导出。已有的 `validate_database = false` 会跳过作者库的整库检查。无论采用何种策略，无法读取的输入、无效的结构、超过预算或所选目标中的无效引用都会阻止交付。按项目规则发出的业务警告同样可由 strict 决定是否阻断。

## 项目维护固定 ID

策划直接在表中填写固定编号。通过 Schema 的必填、类型、唯一主键和引用声明检查缺失、重复和失效引用。表内有效性不会证明编号过去没有被占用。编号分配、退役和禁止复用由项目负责。需要跨版本检查时，由项目保存历史记录并实现校验规则，可以注册到 GF 的通用校验入口。

从使用过 GF 登记簿的版本迁移时，先冻结编号变更，备份现有文件，按表移交每个符号的原始 ID 和 active/retired 状态。对照存档、配置引用和仍在运行的版本验证后，再移除旧消费者。不要根据当前表重新分配编号，也不要通过删除登记文件恢复导出。

## 一次导出多个目标

```sh
godot --headless --path . -s res://addons/gf/tools/config_pipeline/gf_config_pipeline_cli.gd -- --profile res://config/items.tres --operation export --targets client,server --json
```

为每个目标设置独立的数据库、可选访问器路径及字段授权。一次多目标导出读取并校验同一份作者数据，再逐目标投影、生成文件。每个目标使用声明的格式，包括保留 Godot 类型的资源格式。使用 `--target client` 只导出客户端。未指定选择器时，导出所有声明的目标。没有消费目标的 Profile 继续使用自身的输出路径。加 `--dry-run` 会执行导出预检。报告中的 `targets` 记录各目标结果，`failed_target` 标明发生目标级错误的位置；作者数据校验失败时检查 `report.issues` 中的表名、行、列。

生成目录应与运行中服务的配置目录分开。单个目标的数据库、访问器和可选产物清单沿用文件事务。某个目标生成失败时，之前成功目标的文件可能已写入制作目录，例如 client 已写入新文件，而 server 仍是旧文件。需要两端同步启用时，项目应为每次导出创建独立暂存目录。所有目标成功并通过验收后再部署，失败时丢弃本轮暂存结果。普通的产物清单可记录本次使用的输入、编译来源和输出摘要，游戏无需读取。

## 每次导出的计划与校验

每次导出先固定所选目标、字段投影、生成器、选项和输出路径，再按这份计划读取、校验和生成。同一轮中，采用相同构建设置的客户端和服务端共享作者表的编译结果。下次导出会重新执行项目规则。因此即使表格没变，缩减客户端可见字段也会更新产物，删除被引用的资源也会在当前导出时报错。

## 资源发布校验

CSV、XLSX 和其他来源共用资源目标校验。导出到 `.tres` 或 `.res` 时，若字符串以 U+FEFF 开头，Godot 回读时可能丢失这个字符，使两个不同的映射键合并。预检会拒绝这样的键或值并指出字段路径，普通和严格模式都适用。正文中间的 U+FEFF 可以保留。确需保留开头字符时，可显式选择 JSON 输出。

预检不创建文件。自动导表无需反序列化旧库及其依赖来判断归属。正式导出会先保存暂存资源，再通过 `ResourceLoader.CACHE_MODE_IGNORE_DEEP` 递归回读数据库和外部依赖，核对表顺序、记录、索引、Schema 和配置元数据。字典按键查找，数组按位置比较，不要求资源对象身份、子资源编号或文件字节相同。通过内容和资源身份校验后才交付。原生配置资源与现有文件字节相同时跳过替换。无法回读或发现差异时，旧数据库保持不变。自定义输出格式沿用各自的写入器。

原生资源回读时，浮点值或分量在相同位置保留 `NaN` 视为一致。其余数值仍须精确相等。紧凑数组还要保留元素类型、长度和顺序。

外部 Schema 保持独立引用。请先保存依赖，再发布引用它的数据库。若内存中更改了主键字段而文件仍是旧版本，交付时会报告差异并保留原数据库。之后单独更新 Schema 仍会影响下一次加载，项目需要同步验证依赖。

直接保存和后台交付都要保留已有 `res://` 原生资源的 UID。尚未扫描时，命令行可从 Godot 4 常规文本和未压缩二进制资源头核对身份。若文件缺少 UID 或文件头无法核实，请先在编辑器中核对并保存资源，再重新导出。仅新建项目资源时分配 UID。

回读会增加资源及其依赖的加载和字段遍历，预检成功后仍可能在正式导出时发现差异或耗尽预算。复用同一次作者表构建的目标共用一份预算，逐目标累加投影和原生资源交付的消耗。交换目标顺序不会重置预算。独立调用 `save_database()` 可用 `work_limits` 设置限额。直接保存使用目标目录下的独占暂存目录，若同名目录已存在，请先确认没有其他写入任务并核查残留内容。

## 扩展导表

- 自定义业务规则可继承 `GFConfigValidationRule`，将资源放入 Schema 的字段、记录或整表校验规则。记录规则通过 `_add_issue(report, context, kind, message)` 报错，保留表格定位。
- 项目可继承 `GFConfigPipelineProfile` 并重写 `create_pipeline()`。CLI、工作台和后台作业都从保存的 Profile 创建实例。代码调用方使用 `profile.create_pipeline().export_profile(profile, options)` 可得到相同的扩展。
- 在工厂内用 `configure_stages()` 安装读取器、布局解析器、校验阶段、目标阶段或访问器生成器。新格式在目标阶段重写 `write_custom_format()`，接收已经裁剪的数据库和通过路径检查的输出 URI。写入器需遵守 dry-run、覆盖和大小限制，返回写入结果；项目代码生成器可继承 `GFConfigAccessGenerator`，用 `get_artifact_marker()` 为输出语言提供合法注释。扩展使用的额外输入和实现依赖应纳入阶段描述，供宿主在交付时核对。
- 仓库的配置流水线测试含一个项目示例。它通过保存的 Profile 加载自定义读取器、退役道具规则和文本写入器，客户端直接读文本和生成的 JavaScript 表名，服务端直接加载资源。两端均无需配置工作台或发布目录。

### 访问器的类名和来源

使用内置生成器为具名目标生成 `.gd` 访问器时，在目标资源的 Inspector 中填写 `access_class_name`，例如 client 填 `GameClientItems`，server 填 `GameServerItems`。两个目标可同时导入同一 Godot 工程。该名称独立于目标 ID 和文件名；批次内重复会在写入前报错。单次调用可覆盖类名。没有具名目标的 Profile 继续使用自己的访问器类名。

项目生成器可覆盖 `get_global_class_names(output_path, access_class_name)`，返回该文件实际注册的 Godot 全局符号。按路径加载的匿名 GDScript 返回 `PackedStringArray()`，目标类名可留空，生成器收到的也是空串。若生成器自行指定类名，应返回实际名称。GF 在写入任何目标之前检查这些符号是否合法、是否重名。

自定义代码生成器可用阶段描述记录本次导出的来源。可覆盖 `get_stage_descriptor()`。例如同一个脚本中的客户端生成器可返回以下描述：

```gdscript
func get_stage_descriptor() -> Dictionary:
    return {
        "implementation_path": "res://tools/item_generators.gd",
        "implementation_variant": "client_items",
        "implementation_version": 1,
        "configuration_key": JSON.stringify([namespace_name, emit_types]),
        "implementation_dependencies": ["res://tools/templates/items.txt"],
    }
```

`implementation_path` 指向可读取的实现源码。内部类填写外层脚本路径，并用不同的 `implementation_variant` 区分实现。无状态生成器可以将 `configuration_key` 设为空字符串；有状态生成器应按稳定顺序编码全部影响输出的设置。框架计算源码和依赖文件摘要。返回空描述、缺少具体身份或无法定位已声明文件时，仍然执行该目标的导出。没有访问器的目标不需要生成器身份。

## 工作台的后台导出

CLI 和工作台子进程在启动游戏 Autoload 之前移除本进程内的自动加载设置，项目文件保持原样。工作进程使用 Profile 声明的读取器、规则、写入器及生成器。自定义 writer 要写入传入的暂存路径；需要把最终路径编码进产物时，从 options 的 `logical_output_path` 读取。代码生成器的 `get_artifact_marker(output_path)` 和正文生成选项 `output_path` 都使用规范化后的最终交付路径。该标记用于追溯生成来源。

工作进程生成暂存文件并记录目标和字节摘要。工作台宿主复核项目声明、作者输入、目标旧文件和暂存字节，然后逐目标提交。预览是对当次输入的独立检查，不写文件。预览后改表，下一次导出将重新检查当时的输入。需要绑定审核版本的项目可显式传入 `expected_input_digest` 或 `--expected-input-digest`。输入凭据覆盖 Godot Resource 默认值的原生存储属性。改变这些属性会使旧凭据失效，无法完整编码时不会签发凭据。规则缺少可复用的校验证据时仍会实际执行校验。单次作业从读取到交付期间仍会核对输入一致性。

顶层 `dry_run`、Profile 的保存或访问器预检选项、启用清单的预检选项均会使相应目标仅执行预检。后台结果中的 `targets[id].dry_run` 对应各目标的实际模式，全部目标预检时顶层 `dry_run` 为真。

提交清理或回滚需要重试时，同一个制作宿主保留原事务涉及的数据库、访问器和清单路径。新建工作台会话也不能向重叠路径导出。刷新编辑器贡献时，页面会保留待恢复事务。重建的会话向重叠路径导出时会收到原事务的恢复动作和句柄，可直接点击恢复。原提交阶段恢复成功后，这些路径重新开放，其他目录可以照常导出。各个独立 CLI 应使用各自的暂存目录，对同一测试服的更新由项目工具排队。自定义提交阶段在制作宿主执行；要在编辑器中使用自定义提交阶段，Profile 的工厂和该阶段都须能在编辑器运行。独立 CLI 可执行普通项目脚本。事务句柄仅在拥有它的进程存活期间有效。

工作台在已提交的 `res://` 产物发生变化后请求一次编辑器扫描，新目录、资源类型及访问器的全局类名会在扫描完成后可用。预览、内容未变及仅写入 `user://` 不会请求扫描。需要自行安排扫描的调用方可以传入 `scan_filesystem = false`，命令参数为 `--no-scan-filesystem`。

生成开始前固定实际流水线、阶段、访问器生成器及其声明文件的摘要，清单引用这份证据。事务完成前会再次核对，发现不一致时回滚本目标并保留健康产物和清单。工作进程向编辑器交付时，宿主也会核对声明文件。两次摘要检查不能观测中间短暂写入后又恢复的内容。项目需同时编辑模板和导出时，可为每次导出提供独立的只读模板目录。


## 项目同步测试服

项目工具为每轮导出准备独立暂存目录，检查进程退出码、所有目标结果和文件。两端都成功后才停止或隔离测试服，保存上一对文件，替换两端并重启。用项目自己的版本标识或文件摘要确认两端加载了同一轮产物，再允许会话进入。任一步失败时恢复旧的一对并复核，或保持停机。运行中的旧对局如何继续使用配置，由项目决定。

后台导出在宿主写入第一个文件之前，会复核所有暂存目标的编译文件。任一目标的模板在 worker 完成后发生变化，本次交付会停止。重新导出即可使用当前模板，此检查不改变每个目标独立提交的约定。

JSON 数据库及文本产物的 `allowed_roots` 和 `expected_previous_sha256` 都针对最终文件。后台 worker 对最终路径做预检，再将生成内容写入该作业的私有目录。宿主交付时复核原目录约束、旧文本摘要和文件字节身份。若生成期间有人更新了最终文件，本轮交付会被拒绝，保留其更新。

工作台节点退出场景树时会取消尚未接收的作业。即使 worker 已经写出结果，宿主也不会交付这批文件。宿主在子进程退出后回收本作业的 `files/` 暂存目录，保留日志和终态供排查。单纯隐藏页面不会触发这项清理。

后台任务的最终产物报告使用宿主批准的交付路径。单目标的数据库、访问器和清单列在 `runner_result` 下，批量选择时列在 `runner_result.targets[目标 ID]` 下。宿主成功提交后，该目标的产物才会标记为 `success = true`。只有本次实际替换的文件才标记为 `written = true`。若交付被拒绝，可检查报告中的目标路径与失败原因。

工作台采用后台报告后，在独立线程按文件内容核对已保存的 Profile、资源依赖和表格。页面显示“正在核对输入内容”时仍没有当前核验结论。只有摘要与导出时的记录一致才显示“结果对应当前输入”，即使修改时间和文件长度相同也会检查。
