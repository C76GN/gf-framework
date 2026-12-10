# 配置校验、多目标导出与项目扩展

[Config Pipeline](config-pipeline.md) 的目标隔离、项目校验规则与导出流程。

## 消费目标与字段边界

各目标的数据库和访问器路径共用写入器的 URI 规范化，并按忽略大小写的可移植身份检查冲突。首尾空白、点段或大小写别名不能形成独立产物；本次显式路径覆盖也不能占用其他目标或另一种产物的路径。

Profile 的 `consumer_targets` 最多容纳 64 个 `GFConfigPipelineConsumerTarget`。每个目标声明唯一 `target_id`、根表 `root_tables`、每表可见字段 `visible_fields`，以及数据库和可选访问器的输出路径。构建单个目标可使用 `--target` 或 `default_consumer_target`。导出时省略选择器会生成全部声明目标。`--targets client,server` 可指定目标集合，`--target client` 可单独导出一端。`--dry-run` 可预检同一选择。

```gdscript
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

生成目录应与运行中服务的配置目录分开。单个目标的数据库、访问器和可选增量清单沿用文件事务。某个目标生成失败时，之前成功目标的文件可能已写入制作目录，例如 client 已写入新文件，而 server 仍是旧文件。需要两端同步启用时，项目应为每次导出创建独立暂存目录。所有目标成功并通过验收后再部署，失败时丢弃本轮暂存结果。普通的产物清单只用于导出新鲜度检查，游戏无需读取。

## 项目校验规则与增量导出

只有当前声明、消费目标、编译器和所有参与校验的规则都具备完整证据时，`changed_only` 才能复用上次无诊断的成功结果。管线直接读取声明资源的存储字段，保留列、索引、引用和规则的位置，包括空槽。常规的 `describe()` 仍可用于显示。

项目规则默认每次执行。需要跳过未变化的编译时，可覆盖 `GFConfigValidationRule.get_cache_evidence()`。下面的规则从项目维护的文件读取退役 ID。

```gdscript
class_name ProjectRetiredItemRule
extends GFConfigValidationRule

@export var retired_ids_path: String = "res://config/retired_ids.json"

func get_cache_evidence() -> Dictionary:
    return {
        "implementation": ProjectRetiredItemRule,
        "configuration_key": "",
        "files": PackedStringArray([retired_ids_path]),
    }
```

- `implementation` 填写具体规则的脚本。子类改变了行为，需要声明自己的证据。管线检查可定位的脚本及其基类、已加载的实现和依赖文件。
- `configuration_key` 记录影响校验的非导出设置。所有配置都来自导出字段时可填空字符串。`files` 列出额外代码和数据的完整文件路径，无依赖时传空的 `PackedStringArray`。规则钩子须只读，同一次导出可能调用多次。
- 规则依赖时间、服务、数据行里动态选出的文件，或无法给出完整证据时，返回空字典。文件缺失、不可读或可选证据超出预算也会回到当次编译与校验。内置资源路径规则每次重新检查来源中的路径。允许查询 `TranslationServer` 的本地化规则也会重验。

## 扩展导表

- 自定义业务规则可继承 `GFConfigValidationRule`，将资源放入 Schema 的字段、记录或整表校验规则。记录规则通过 `_add_issue(report, context, kind, message)` 报错，保留表格定位。
- 项目可继承 `GFConfigPipelineProfile` 并重写 `create_pipeline()`。CLI、工作台和后台作业都从保存的 Profile 创建实例。代码调用方使用 `profile.create_pipeline().export_profile(profile, options)` 可得到相同的扩展。
- 在工厂内用 `configure_stages()` 安装读取器、布局解析器、校验阶段、目标阶段或访问器生成器。新格式在目标阶段重写 `write_custom_format()`，接收已经裁剪的数据库和通过路径检查的输出 URI。写入器需遵守 dry-run、覆盖和大小限制，返回写入结果；项目代码生成器可继承 `GFConfigAccessGenerator`，用 `get_artifact_marker()` 为输出语言提供合法注释。扩展使用的额外输入和实现依赖应纳入阶段描述，无法追踪的外部输入应禁用增量跳过。
- 仓库的配置流水线测试含一个项目示例。它通过保存的 Profile 加载自定义读取器、退役道具规则和文本写入器，客户端直接读文本和生成的 JavaScript 表名，服务端直接加载资源。两端均无需配置工作台或发布目录。

### 访问器的类名和增量导出

使用内置生成器为具名目标生成 `.gd` 访问器时，在目标资源的 Inspector 中填写 `access_class_name`，例如 client 填 `GameClientItems`，server 填 `GameServerItems`。两个目标可同时导入同一 Godot 工程。该名称独立于目标 ID 和文件名；批次内重复会在写入前报错。单次调用可覆盖类名。没有具名目标的 Profile 继续使用自己的访问器类名。

项目生成器可覆盖 `get_global_class_names(output_path, access_class_name)`，返回该文件实际注册的 Godot 全局符号。按路径加载的匿名 GDScript 返回 `PackedStringArray()`，目标类名可留空，生成器收到的也是空串。若生成器自行指定类名，应返回实际名称。GF 在写入任何目标之前检查这些符号是否合法、是否重名。

自定义代码生成器要参加 `changed_only`，可覆盖 `get_stage_descriptor()`。例如同一个脚本中的客户端生成器可返回以下描述：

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

`implementation_path` 指向可读取的实现源码。内部类填写外层脚本路径，并用不同的 `implementation_variant` 区分实现。无状态生成器可以将 `configuration_key` 设为空字符串；有状态生成器应按稳定顺序编码全部影响输出的设置。框架计算源码和依赖文件摘要。返回空描述、缺少具体身份或无法定位已声明文件时，仍然导出，但每次重新生成该目标。没有访问器的目标不需要生成器身份。

需要跨进程复用的 GDScript 扩展通过 `GFCompiledScriptSource` 在脚本初始化时固定执行来源。下面的声明放在项目生成器、阶段或可缓存校验器自己的脚本中，各个参与执行的 GDScript 基类和已载入的脚本依赖也遵循同一约定。

```gdscript
const _ITEM_GENERATOR_UNIT: Array[StringName] = []

static func _static_init() -> void:
    GFCompiledScriptSource.capture(_static_init, &"_ITEM_GENERATOR_UNIT")
```

数组常量在每次脚本编译时都有新的对象身份。需要登记同文件内部类时，可以在数组里列出它们的名字，例如 `[&"ClientGenerator", &"ServerGenerator"]`。GF 保留调用方传入的实例。缺少执行来源、声明不完整或已加载的实现与文件不一致时，这次仍会导出，后续增量调用会重建。无需为每次源码修改手动更新版本号。Godot 运行模板不能提供编译初始化调用栈时，GF 也会正常导出并关闭复用。持有注入脚本的实现可在阶段描述中返回 `implementation_scripts: [reader_script]`。GF 会按传入的 Script 及其基类核验执行来源，即使引擎缓存中已有同路径的另一个对象。模板等按路径读取的文件继续列入 `implementation_dependencies`。

读取、布局、校验、目标和提交阶段也使用这套增量身份约定。具体子类须自行声明，避免继承到与自身逻辑不符的父类身份。

项目继承 `GFConfigPipeline` 并更改写出行为时，可通过 `get_implementation_descriptor()` 提供同样格式的身份。未声明或信息不全时，数据库和访问器均会重建。

批量导出的 `report.issues` 包含共享作者问题和本次已执行目标的问题。作者问题只统计一次。目标问题带有 `target_id`，项目可据此筛选。后续目标失败时，前面目标的诊断仍在同一报告中。缓存仅可复用之前没有待复验诊断的产物。

## 工作台的后台导出

CLI 和工作台子进程在启动游戏 Autoload 之前移除本进程内的自动加载设置，项目文件保持原样。工作进程使用 Profile 声明的读取器、规则、写入器及生成器。自定义 writer 要写入传入的暂存路径；需要把最终路径编码进产物时，从 options 的 `logical_output_path` 读取。代码生成器的 `get_artifact_marker(output_path)` 和正文生成选项 `output_path` 都使用规范化后的最终交付路径。重新导出时，工作台用这个路径核对已有访问器的来源标记。

工作进程生成暂存文件并记录目标和字节摘要。工作台宿主复核项目声明、作者输入、目标旧文件和暂存字节，然后逐目标提交。预览是对当次输入的独立检查，不写文件。预览后改表，下一次导出将重新检查当时的输入。需要绑定审核版本的项目可显式传入 `expected_input_digest` 或 `--expected-input-digest`。输入凭据覆盖 Godot Resource 默认值的原生存储属性。改变这些属性会使旧凭据失效，无法完整编码时不会签发凭据。规则缺少可复用的校验证据时仍会实际执行校验。单次作业从读取到交付期间仍会核对输入一致性。

顶层 `dry_run`、Profile 的保存或访问器预检选项、启用清单的预检选项均会使相应目标仅执行预检。后台结果中的 `targets[id].dry_run` 对应各目标的实际模式，全部目标预检时顶层 `dry_run` 为真。

提交清理或回滚需要重试时，同一个制作宿主保留原事务涉及的数据库、访问器和清单路径。新建工作台会话也不能向重叠路径导出。刷新编辑器贡献时，页面会保留待恢复事务。重建的会话向重叠路径导出时会收到原事务的恢复动作和句柄，可直接点击恢复。原提交阶段恢复成功后，这些路径重新开放，其他目录可以照常导出。各个独立 CLI 应使用各自的暂存目录，对同一测试服的更新由项目工具排队。自定义提交阶段在制作宿主执行；要在编辑器中使用自定义提交阶段，Profile 的工厂和该阶段都须能在编辑器运行。独立 CLI 可执行普通项目脚本。事务句柄仅在拥有它的进程存活期间有效。

工作台在已提交的 `res://` 产物发生变化后请求一次编辑器扫描，新目录、资源类型及访问器的全局类名会在扫描完成后可用。预览、全量命中缓存、内容未变及仅写入 `user://` 不会请求扫描。需要自行安排扫描的调用方可以传入 `scan_filesystem = false`，命令参数为 `--no-scan-filesystem`。

生成开始前固定实际流水线、阶段、访问器生成器及其声明文件的摘要，清单引用这份证据。事务完成前会再次核对，发现不一致时回滚本目标并保留健康产物和清单。工作进程向编辑器交付时，宿主也会核对声明文件。两次摘要检查不能观测中间短暂写入后又恢复的内容。项目需同时编辑模板和导出时，可为每次导出提供独立的只读模板目录。

启用 `changed_only` 后，各目标独立核对消费目标 ID、输入、编译器选项和输出摘要。两次调用即使覆盖到同一路径，只要换了目标，就会重新生成该目标可见的字段。只要仍然新鲜就保留原文件，其他目标缺失时只重建失效目标。

## 项目同步测试服

项目工具为每轮导出准备独立暂存目录，检查进程退出码、所有目标结果和文件。两端都成功后才停止或隔离测试服，保存上一对文件，替换两端并重启。用项目自己的版本标识或文件摘要确认两端加载了同一轮产物，再允许会话进入。任一步失败时恢复旧的一对并复核，或保持停机。运行中的旧对局如何继续使用配置，由项目决定。

后台导出在宿主写入第一个文件之前，会复核所有命中缓存的交付目标和所有暂存目标的编译文件。任一目标的模板在 worker 完成后发生变化，本次交付会停止。重新导出即可使用当前模板，此检查不改变每个目标独立提交的约定。

工作台采用后台报告后，在独立线程按文件内容核对已保存的 Profile、资源依赖和表格。页面显示“正在核对输入内容”时仍没有当前核验结论。只有摘要与导出时的记录一致才显示“结果对应当前输入”，即使修改时间和文件长度相同也会检查。
