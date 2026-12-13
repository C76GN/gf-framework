# GF 维护者资料

本页收拢 GF 项目的维护规则、分层边界、扩展约束、生成文档和发布检查流程。面向使用者的项目实践建议维护在 `docs/zh/overview/best-practices/index.md`；公开 API 的可见性、类型分类和文档标签规范见仓库根目录的 `API_SURFACE.md`。编辑器层维护约束见 `docs/maintainers/editor.md`。

框架设计与评审遵循[架构设计原则](architecture-principles.md)。评估跨模块改动时，可按问题查阅[架构决策记录](../adr/index.md)，了解已有保证和当初的取舍。

多人审查未提交改动时，先固定 base、HEAD、Git 状态、已暂存和未暂存的二进制 diff，以及涉及的文件、未跟踪文件和评审规则的内容摘要与文件身份。所有评审者读取同一份只读快照，汇总前重新核对原输入；工作树或规则已变动时，重审受影响的部分。框架测试使用的工作区快照工具只覆盖相应测试流程。

## 使用类型断言

从架构中取得模块后，推荐立刻使用 `as Type` 获得明确类型。这样能保留 IDE 补全，也能让调用点更清楚。

```gdscript
var player_model := Gf.get_model(PlayerModel) as PlayerModel
if player_model == null:
	return

player_model.set_run_speed(30.0)
```

如果一个查询可能失败，调用点应该显式处理 `null`。不要把依赖缺失隐藏在后续属性访问错误里。

## 不要让 Model 只剩字段

`GFModel` 是数据层，但不是只能保存裸变量。和数据一致性直接相关的操作应放在 Model 内部，例如生命值钳制、背包容量限制、进度合并和状态快照。

```gdscript
class_name PlayerModel
extends GFModel

var hp: int = 100
var max_hp: int = 100


func apply_damage(amount: int) -> void:
	hp = maxi(hp - maxi(amount, 0), 0)


func heal(amount: int) -> void:
	hp = mini(hp + maxi(amount, 0), max_hp)
```

`GFSystem` 负责规则流程，`GFModel` 负责状态自身的合法性。这样即使多个系统修改同一个 Model，也更不容易写出非法状态。

## Controller 应该可以被删除

`GFController` 是 Godot 场景树和 GF 架构之间的桥。它可以处理输入、动画、UI、节点引用和场景信号，但核心业务规则不应写死在 Controller 中。

一个简单检验是：删除某个表现节点后，底层 Model 和 System 是否仍能正常推进。如果删除 UI、角色显示节点或特效节点就让核心规则无法运行，说明表现层承担了过多职责。

## 合理使用事件

事件适合跨模块通知，但不适合替代所有函数调用。

- UI 展示 Model 字段变化时，优先用 `GFBindableProperty` 或明确的绑定逻辑。
- 同一个类内部的连续步骤，直接调用私有方法。
- 同一 System 内部的计算流程，直接传参。
- 跨 System、跨 Utility 或跨局部上下文的通知，再使用类型事件或 simple 事件。

事件监听应优先绑定 owner。动态节点、临时模块和场景对象释放时，应通过 owner 让框架自动清理监听。

## ready() 中保持防御

GF 会按生命周期阶段推进模块，但大型项目中模块可能由扩展 Installer、项目 Installer、局部 `GFNodeContext` 和运行时动态注册共同装配。`ready()` 中读取其他模块时，应允许依赖暂时不存在或尚未完成 ready。

需要强依赖时，在模块的 required 依赖钩子中显式声明，由生命周期 DAG 校验并排序；Installer 负责注册装配集合，不能用注册先后替代依赖。具体约定见[初始化阶段](../zh/kernel/lifecycle/module-lifecycle/init-stages.md)。需要弱依赖时，使用 `get_utility(..., require_ready = true)` 这类查询，并在缺失时跳过本轮逻辑。

## 分清代码归属

新增能力时，先判断它属于哪一层：

- `kernel`：GF 启动、架构容器、基础契约、事件、绑定、扩展基础设施、核心编辑器装配。
- `standard/foundation`：纯值对象、纯算法、纯格式化、纯转换、纯校验。
- `standard/utilities`：默认稳定、足够通用、需要生命周期或运行时状态的服务。
- `standard/input`、`standard/state_machine`、`standard/sequence`：稳定标准能力。
- `extensions`：通用但可选的 GF 内置原子能力。
- `addons/gf` 外的独立插件：项目本地、跨扩展组合或更偏业务的扩展。
- 项目代码：具体玩法、关卡、SDK 适配、资源路径、业务表结构。

如果一个能力不需要框架生命周期，优先保持为纯对象或 Resource；如果它开始管理缓存、异步、事件、全局状态或跨模块服务，再考虑成为 Utility 或扩展 Installer 注册项。

新增跨层能力时还要遵守加载边界：

- `kernel` 不能直接引用 `standard` 或 GF 内置扩展的具体类名；需要内核识别的能力先抽成 kernel 契约。
- `kernel/editor` 不能硬编码可选扩展 ID、扩展模板或扩展内 Inspector；这些能力由扩展 manifest 注入。
- `standard` 不能硬 preload GF 内置扩展、写死 GF 内置扩展脚本路径、硬编码 GF 内置扩展 ID、动态探测 GF 内置扩展或直接类型引用 GF 内置扩展类。
- GF 内置扩展必须保持原子化，只能依赖 `gf.kernel` 与 `gf.standard`，不能声明其他 GF 内置扩展硬依赖或软协作字段，也不能通过路径、扩展 ID、`class_name` 或动态加载引用其他 GF 内置扩展。
- 可选扩展需要出现在诊断、Overlay、工具快照或其他标准库通道时，必须由扩展侧向标准库提供的通用注册入口主动贡献。

## Godot 物理以引擎为准

碰撞、刚体、导航、Area 和 RayCast 这类能力应由 Godot 节点负责采集事实，再交给 GF 的命令、事件或系统处理业务结果。

推荐流程：

1. Controller 或桥接节点读取 Godot 物理结果。
2. 把命中、接触、输入或区域变化转换成清晰的命令/事件/Payload。
3. System 根据这些事实修改 Model 或派发后续结果。

不要在纯 System 中维护一套和 Godot 场景树并行的“影子物理世界”，除非它是明确的纯模拟模型，并且不依赖实际场景节点。

## Controller 宿主引用

当 Controller 作为某个场景节点的输入、动画或状态桥接层时，推荐把 Controller 放在宿主节点下面，并使用 `get_host()`、`get_host_as()` 或 `host` 获取宿主引用。

```gdscript
class_name MovementController
extends GFController

@export var speed: float = 160.0

@onready var _body: CharacterBody2D = get_host_as(CharacterBody2D) as CharacterBody2D


func _physics_process(_delta: float) -> void:
	if _body == null:
		return

	var input_vector := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	_body.velocity = input_vector * speed
	_body.move_and_slide()
```

不推荐把 `owner` 当作运行时宿主引用。`owner` 表示编辑器场景所有权，不等同于父节点，也不一定是逻辑控制目标。

## 扩展使用规则

GF 内置可选扩展默认关闭；每个 `addons/gf/extensions/*/gf_extension.json` 的 `enabled_by_default` 是机器可校验的事实来源。项目只应在确实需要时，通过 `GF` 工作区的 `GF Extensions` 页面显式启用扩展；如果导出时启用了排除禁用扩展，未启用的扩展目录不会进入导出产物。

禁用或删除扩展前，应确认项目没有直接引用该扩展：

- 脚本中的 `preload()` / `load()` 路径。
- 场景、资源或导入文件中的脚本路径。
- 生成访问器中的扩展类型或扩展路径。
- 直接使用扩展内 `class_name` 的类型声明。

`GF Extensions` 页面提供“扫描引用”。导出开始时，GF 按该次导出预设审计引用，并记录一条策略结果。Windows 发布验收会从待发布的完整框架 ZIP 建立三个独立的临时项目，实际运行启用和禁用行为树的导出物，同时核对严格模式能拒绝强引用并指出引用来源。可在具有 Windows x86_64 导出模板的机器上单独重跑：

```powershell
python tools/gf_extension_export_acceptance.py --archive build/gf-framework-13.0.0-dev.0.zip
```

省略 `--archive` 会使用当前源码。要把同一策略用于自己的 CI，请将一次 Godot 导出的标准输出和错误输出保存为独立的 UTF-8 日志，然后把原始进程退出码传给 `python tools/gf_extension_export_check.py export.log --godot-exit <退出码>`。命令返回 0 才可放行。查阅[编辑器扩展管理器](../zh/extensions/editor-manager.md)了解确切的日志格式。

维护工具共用 `packages/` 清单的字段校验、路径排除和唯一归属规则。`package-boundary` 从 Git 已跟踪和未忽略的新文件中发现清单，再在实际的 `addons/gf` 文件树上检查归属重叠。API 文档和 AI 索引直接从生成时的文件树发现清单和源码。每次运行独立获取输入，因此提交前应同时运行模块边界检查与两个生成检查。

分层边界必须按硬规则维护：`kernel` 不认识 `standard` 或任何 extension；`standard` 只认识 `kernel`，不能通过扩展 ID、扩展路径、动态脚本探测或扩展内类名弱联动 GF 内置扩展；GF 内置扩展只能依赖 `kernel` 和稳定的 `standard`，彼此保持互不认识。需要跨 GF 内置扩展协作时，应放到项目 Installer 或 `addons/gf` 外的独立插件中。如果扩展能力需要显示在标准库诊断、Overlay 或工具快照里，应由扩展侧向标准库的通用注册入口贡献能力，而不是在标准库中写扩展探测逻辑。

需要导出阶段能力时，优先通过扩展 `editor/gf_tool_contribution.json` 的 `export_plugin_paths` 声明入口，并让导出逻辑只处理扩展目录、审计结果或平台无关的资源准备。平台 SDK、项目账号、在线服务和私有后端应放在项目 Installer、独立插件或可替换 backend 中；GF 内置扩展最多提供抽象 facade 与空实现 fallback，避免把平台或业务假设写入框架层。

## 测试建议

源码变更后优先运行：

```powershell
python tools\gf_maintenance.py check --check gut --failed-only
```

测试目录按框架层级组织：

- `tests/gf_core/maintenance`：API 注释、API Surface Contract、GDScript 布局、脚本解析、扩展边界等静态维护检查。
- `tests/gf_core/kernel`：内核、生命周期、事件、编辑器基础设施和扩展基础设施。
- `tests/gf_core/standard`：标准库。
- `tests/gf_core/extensions`：GF 内置扩展。
- `tests/gf_core/fixtures`：测试夹具。

移动目录、重命名公开类或移除公开脚本后，维护测试还会检查已移除公开类名、重复 `class_name` 和 `.gd.uid` 冲突。不要保留副本脚本；公开入口应只有一处真实定义。

公开 API、文档或生成器变化后，还应检查正式 API Catalog 和 API Reference：

```powershell
python tools\generate_api_reference.py
python tools\generate_api_reference.py --check
```

`--check` 会同时校验四件事：XML Catalog 与源码一致、Markdown Reference 与生成器一致、Catalog 中的公开 owner 和成员位于精确 owner section、候选 Reference 的本地链接与 fragment 全部可解析。重复/大小写冲突 owner、输出路径或 anchor 会在写 staging 前失败关闭。

API Reference、AI API 和覆盖矩阵生成器接受空的自定义输出目录，也可接管与本次生成结果逐字节一致的旧目录。首次写入后，`.gf-generated-tree.json` 记录生成器和内容摘要。手工编辑、额外文件或空子目录会阻止整次发布，此时可选择新的空目录。Reference 的 Catalog 和 Markdown 共同提交，`--check` 始终只读。

`tools/generate_api_reference.py` 与 `tools/generate_ai_api.py` 共用 `tools/gdscript_api_parser.py` 的 GDScript 声明扫描和 API 注释解析规则。维护生成器时应优先扩展共享解析器，避免正式 Reference 和 AI 摘要对 `class_name`、内部类、装饰导出变量、多行声明或文档标签产生不同理解。共享 parser 对字符串、三引号、转义和注释中的 delimiter 不计结构深度；多行 `signal` / `func` / `enum` / `const` / `var` 必须完整闭合，否则失败关闭。

Catalog v3 保留类 owner 以及 `classCount` / `methodCount` 的原统计语义，并以独立 `autoloads/Gf.xml`、`autoloadCount` / `autoloadMethodCount` 收录唯一受控 classless public surface。`Gf` 必须在固定源码路径用紧邻 `extends Node` 的 `## @api_owner autoload Gf` 声明，并与编辑器注册和唯一 `gf.kernel` package 归属一致；未知 owner 或普通 classless public script 会直接让生成失败，不能通过扫描项目单例猜测 owner，也不能伪装成普通 `class_name`。`sourceDigest` 和 owner digest 仍只是过滤后的语义 payload 摘要，不是源码字节、parser 版本或输出树摘要。

手写文档页面还应通过质量检查，避免页面重新变成长文堆积、缺少 H1 或代码块没有语言标注：

```powershell
python tools\check_docs_quality.py --strict
```

AI 维护任务需要快速索引源码时，仍可使用 `tools/generate_ai_api.py` 生成 `ai_analysis/generated_api`。该目录只服务 AI 阅读，不作为正式文档中间源。

GDScript、Rust 和 Python 的 API 文档注释格式、正文语言和完整示例见 [GF 源码文档注释规范](source-comments.md)。

私有声明可以通过 `## @api private` 记录生命周期、所有权与实现约束，采用独立于公开 API 的轻量文档要求。示范、分批补写边界和验证流程见 [私有维护文档编写指南](private-doc-comments.md)。

## AI MCP 维护入口

GF 提供一个可选的本地 MCP server，作为 AI 维护工具入口。它读取仓库状态、API 索引和维护文档，并可按白名单运行既有检查命令；它不是 GF 运行时功能，也不进入 `addons/gf`。API 查询默认使用 `public` 范围，显式选择 `maintenance` 可查看内部协作和私有声明；MCP API 资源保持公开范围。

```powershell
python tools\gf_mcp_server.py
```

常用的非 MCP CLI 入口：

```powershell
python tools\gf_maintenance.py summary
python tools\gf_maintenance.py workspace-status
python tools\gf_maintenance.py api-search GFAudioClip
python tools\gf_maintenance.py api-class GFValidationReportDictionary
python tools\gf_maintenance.py api-module extensions/domain
python tools\gf_maintenance.py review-hotspots --path addons/gf/kernel/core --limit 20
python tools\generate_api_coverage_matrix.py
python tools\gf_maintenance.py check --suite quick
python tools\gf_maintenance.py check --suite full
python tools\build_gf_release_artifacts.py --version 3.19.0 --output-dir build\release
python tools\gf_maintenance.py release-status --version 3.19.0 --artifact-manifest build\release\gf-release-artifacts-3.19.0.json
```

可选界面动效素材在 `libraries/ui_motion/<效果名>/` 中维护。一个目录对应一种可跨项目复用的画面算法，带齐材质及依赖，使用同目录相对引用。方向、配色和时序变体由材质参数或项目配方表达，主题美术由项目维护。预览图随使用文档维护。运行 `python tools/build_gf_ui_motion_assets.py` 即可单独生成可安装的 ZIP，正式发布由现有清单统一校验。

在空项目中解压基础包与素材包，启用 GF Framework 并完成首次导入。在源码仓库根目录运行下面的图形测试，核对已安装文件的首尾画面、中段变化、透明度叠加及取消回收。

```powershell
$probe = (Resolve-Path tests/gf_core/extensions/action_queue/fixtures/material_pack_probe.gd).Path
godot --path "<消费项目目录>" --script $probe -- res://addons/gf_ui_motion_assets/tile_flip/tile_flip.tres res://addons/gf_ui_motion_assets/signal_distortion/signal_distortion.tres
```

`quick` 面向本地开发内环，不包含维护工具自身的契约自测；修改 `tools/gf_maintenance*.py`、CI 或 release workflow 时，需另外运行 `python tools\gf_maintenance.py maintenance-self-test`。正式 `framework` / `full` 质量门仍会执行该自测。

无业务参数、以 `ok` 决定退出码的普通进程内命令由 `tools/gf_maintenance_commands.py` 的只读 `CommandDescriptor` 统一名称、帮助和 JSON 调用参数。CLI 解析与 Catalog 命令投影读取同一描述；处理器仍从受控 runtime registry 绑定，文本 renderer 按精确集合注册。描述本身不含 callable，也不能改变检查准入、依赖、suite 或执行器类型。带报告/严格模式差异、额外参数或外部进程所有权的命令保留显式适配器；Catalog 的数据闭包与执行注册表的精确匹配检查仍独立生效。

### GDScript 格式预览与安全写入

`gdscript-readability` 的规范布局诊断与格式预览共同读取 `FormatPlan`。它捕获原始源码与各布局阶段的具体编辑；预览顺序重新分析阶段结果，直到有界收敛，输出可供审查的 diff。所有现有可读性规则、全量扫描范围和失败关闭条件保持有效。

```powershell
python tools/gf_gdscript_format.py --path addons/gf/standard/example.gd --json
python tools/gf_gdscript_format.py --path addons/gf/standard/example.gd --write --json
```

路径必须指向 `addons/gf` 或 `tests/gf_core` 中一个规范相对路径文件；预览不写入。`--write` 只处理 `.gd` 的水平 token 间空格/Tab，并重新词法分析，证明 token 与注释内容及顺序、物理行边界和每行首缩进均未改变，同时验证幂等。含 `$` 或 `%` 节点简写的行保守排除；涉及换行、缩进、括号载体或其他结构的编辑，以及 `.gd.txt` 模板，都仅提供建议 diff。`suggested_diff` 表示完整建议，`safe_diff` 表示可自动写入部分，两者可能不同。

写入前会重新捕获并比较源码，在同目录暂存、检查身份与内容后原子替换；拒绝符号链接、junction、路径逃逸、超预算或不完整输入。它检测普通并发编辑，不承诺抵抗恶意进程在最终替换瞬间改写文件系统。预览预算为 512 KiB / 10,000 行，不影响仓库检查的原有预算。部分调整后仍有规则未满足时，`complete` / `ok` 为 `false` 且退出码非零；不得把成功写入当作检查通过。复杂布局需人工审查建议并重新运行原有检查。

### 函数审查热点报告

`review-hotspots` 按当前 GDScript 源码列出函数位置和结构观测，帮助维护者安排审查顺序。默认读取 `addons/gf`；可重复传入 `--path` 合并文件或目录范围。路径按仓库相对字面值匹配，支持 Windows 路径分隔符，不接受绝对路径、上级跳转或 Git pathspec。只纳入 Git 已跟踪和未忽略的文件，不执行 GDScript，也不扫描历史提交。Git 为嵌套仓库返回的目录标记经过路径校验后排除，报告不递归进入这些独立仓库。

```powershell
python tools\gf_maintenance.py review-hotspots --path addons/gf/kernel/core/gf_architecture.gd
python tools\gf_maintenance.py review-hotspots --path addons/gf/standard --limit 50 --json-output build/review-hotspots.json
```

报告逐项展示分支数、循环数、最大控制块嵌套和有效代码行，依次降序排列，再按文件路径与函数位置稳定排序。没有加权总分或“超过多少必须重构”的阈值。正常的取消、重入和预算保护同样会增加这些观测值；审查时应结合职责、调用约束和测试判断，不能为降低数字而删除保护逻辑或机械拆函数。

JSON 的 `schema_version` 为 `1`。每个函数保留内类限定名、起止行、结构指标和扫描状态；同名函数通过文件、限定名与起始行区分。`files` 保留扫描文件的 SHA-256 和问题。文件读取固定普通文件及其父目录身份，拒绝符号链接、junction/reparse 和读取期间的替换；这是逐文件观测，不声称整个仓库来自同一个原子快照。源码后续变化时，应重新生成报告并按摘要核对。

`complete` 只表示支持的词法与结构观测完成，不表示通过 Godot 编译或获得精确圈复杂度。注释和字符串不计控制结构，多行签名与表达式不因换行增加嵌套；lambda 体计入最近外层命名函数。条件表达式与 match 分支有单独计数，指标的具体口径见 `tools/gf_review_hotspots.py` 模块说明。遇到不完整语法、未知结构、文件读取失败或预算耗尽，报告明确标记不完整并列出问题。

当前不解析控制条件内部的多行 lambda，也不解析分号连接的多条语句；含这些结构的文件会标记为 `incomplete`，其函数结果仍可辅助阅读，但不能当作完整计数。JSON 同时给出 `algorithm_version`、`metric_definitions` 和排序规则，后续算法变化应先核对这些字段再比较报告。每文件最多展示 16 条问题，多余问题通过 `omitted_issue_count` 显式计数。

一次最多扫描 4096 个文件、每文件 1 MiB、总计 64 MiB 和 100000 个函数；源码扫描时间预算为 30 秒，Git 清单单独受 30 秒进程 deadline、2 MiB 输出和 20000 条路径限制。结构扫描另有行数、函数数与嵌套预算。`--limit` 为 1–500，默认 30；仅限制展示数量，`omitted_function_count` 说明省略数量，不把正常分页当作扫描失败。

完整报告退出码为 0；输入错误或不完整报告为 1，表示观测覆盖不足，与指标高低无关。该命令保持显式调用，不进入默认 CI、检查套件或合并门禁；其解析与捕获回归测试由现有维护生成器测试负责。

清单的 UTF-8、路径和截断错误保留各自的诊断码，区别于 Git 进程失败。总字节预算成为读取限制时，报告以 `review_hotspots.total_bytes_limit` 停止后续扫描；单文件超过其独立上限仍使用 `path_security.file_too_large`。

Git 清单只有在原进程 deadline 内确认整个进程树已清理后才可使用；无法完成清理时保留监督错误并失败退出，不把清理责任降级为普通扫描问题。

本地构建结果统一写入 `build/`；已跟踪的 `build/.gdignore` 会阻止 Godot 将这些生成物当成 `res://` 资源扫描，清理脚本不得删除它。保存机器可读结果时使用 `python tools\gf_maintenance.py --json-output build\quick-result.json check --suite quick`，该参数会隐含 `--json` 并以无 BOM 的 UTF-8 原子写入。在 Windows PowerShell 5.1 中不要使用默认 `>` 或 `Out-File` 生成 JSON，它们会把原本的 UTF-8 stdout 转写成 UTF-16。

MCP 暴露的主要工具：

- `gf_project_summary`：返回 Git 状态、版本元数据、API Catalog 统计和维护入口。
- `gf_workspace_status`：返回按运行时代码、测试、手写文档、生成文档和维护工具分类的变更快照，并给出推荐检查命令。
- `gf_api_search`：按类名、成员名、路径或注释搜索 GF API，避免一次性读取大量源码。
- `gf_api_class`：返回单个 `class_name` 的路径、摘要、Reference 页面和公开成员。
- `gf_api_module`：返回单个模块的类清单、路径和成员计数，适合先理解模块边界再打开具体源码。
- `gf_run_checks`：运行 `api`、`docs`、`quick`、`framework`、`framework-gut`、`framework-lsp`、`framework-static`、`framework-integration`、`full` 或 `release` 检查套件。
- `gf_release_status`：接收一次构建产生的 artifact manifest，校验 `plugin.cfg`、扩展 manifest、`ASSET_LIBRARY.md`、`ASSET_STORE.md`、changelog、既有发布字节和本地 tag 状态；不会重建发布产物。

接入 MCP 客户端时，将 server 命令指向仓库根目录下的 `python tools/gf_mcp_server.py` 即可。不要把个人客户端配置、会话记录或 MCP 运行日志提交到仓库；需要新增维护能力时，优先扩展 `tools/gf_maintenance.py`，再让 MCP server 调用同一套函数。

维护套件会为每项检查记录耗时、执行方式、依赖、分层 timeout budget、输入指纹和结果指纹。检查先验证 DAG，共享依赖只执行一次；维护边界的纯静态检查在单次 suite 内共享只读工作区快照，API、AI API 与文档检查也通过进程内 adapter 执行。Godot、构建器和其他外部检查在独立进程组中运行，持续转发输出，静默期报告 heartbeat，超时会清理完整后代进程树。直接子进程退出后若后台后代仍持有输出管道，检查会失败并清理剩余后代，避免输出被静默截断。Windows Steam 安装会自动从可能提前返回的 `godot.exe` launcher 切换到同目录真实 tools 可执行文件；其他特殊安装可通过 `GF_GODOT_EXECUTABLE` 显式覆盖。`--timeout` 用于提高最小单项预算，不会压低长检查的专项预算；总墙钟 deadline 使用 `--suite-timeout`。Ready/main 将框架检查拆为并行的 `framework-gut`、`framework-lsp`、`framework-static` 与 Godot-backed `framework-integration`，再与 Windows process supervision 一起汇总；不再维护 package 专用 suite 或 job。

准备补指南或审计测试空洞时，先运行 `python tools\generate_api_coverage_matrix.py`。生成结果位于 `ai_analysis/api_coverage/`，用于查看公开类和成员在非 Reference 正文与 `tests/gf_core` 中的命中情况；它是维护排查清单，不作为正式用户文档提交。`--examples <path>` 仅用于显式指定的外部或项目自有目录，可重复传入；未指定时 examples 统计为 0。GF 仓库不维护独立示例项目。

原外部 Reference 示例工程及其同步任务已经退役。历史磁盘备份归备份持有人管理，不在框架维护、同步或清理范围内。

## 发布流程

GF 正式版本 tag 统一使用不带 `v` 的 SemVer 格式，例如 `3.5.0`。不要使用 `v3.5.0`，避免编辑器版本检测、发布自动化和 Asset Library 元数据出现两套版本名。

版本号表达消费者兼容性，不表达开发频率、diff 大小或内部风险：

- `patch`：不需要消费者采用新公开能力的向后兼容修复或内部加固。
- `minor`：新增公开类、成员、可选参数、ProjectSettings 项或其他向后兼容的消费者能力。
- `major`：删除、重命名、不兼容签名或默认行为变化，以及 API、设置、包、扩展、存档、协议或平台支持契约中要求正常消费者迁移的变化。

高风险 patch 仍须运行完整发布检查。`main` 只接收正式大版本和兼容补丁，`develop` 独立推进下一大版本。分支保护、固定 API 基线和大版本发布步骤见[分支与发布流程](branch-workflow.md)。

准备发布时，应先把 `[未发布]` 合并为对应版本条目，并同步更新这些位置：

- `addons/gf/plugin.cfg` 的 `version`。
- `ASSET_LIBRARY.md` 的 `Asset Version` 与 `Download Commit/URL`。
- `ASSET_STORE.md` 的 `Current release version` 与 `Release tag`。
- 所有 `addons/gf/extensions/*/gf_extension.json` 的 `version`。
- `docs/zh/changelog.md` 中对应 `## [x.y.z] - YYYY-MM-DD` 段落。

新版本 changelog 只记录相对上一稳定版本的增量。发布态的 `docs/zh/changelog.md` 只保留目标正式版本，并从工作树删除所有旧正式段；不可变 Git tag 与 GitHub Release 是已发布历史的唯一事实源，不再维护平行的 Markdown 归档。不得把旧版本重命名为新版本，也不得重写已发布 tag。`release-status` 会拒绝当前页中的旧版本、重复版本、未发布段、不受支持标题、空正文和非法日期。完整作者规则见 [Changelog 编写契约](changelog-authoring.md)；公开 changelog 不承载维护策略或文件清单。

推送 `x.y.z` tag 后，GitHub Actions 的 `Release` 工作流会从该 tag 提取更新说明，核对版本、Asset Store 标签与 AI 披露字段，构建文档并创建 GitHub Release。Windows 构建任务一次生成通用框架、Windows x64 完整框架、同版本原生补充包、独立 AI Developer Kit 共四个 ZIP，并生成一份 SHA-256 清单。完整包和补充包共用经过真实项目导入、调试导出和发布导出的 DLL。后续检查按清单复核同一批文件。框架安装包解压后直接得到 `addons/`。原生能力的维护入口见[构建与验收](../../native/gf_native/README.md)。

## 文档维护

文档应按功能归属更新：

- 内核、生命周期、依赖、事件、命令、查询：更新 `docs/zh/kernel/**`。
- 使用入口和项目落地建议：更新 `docs/zh/overview/**`。
- Foundation 与 Standard Utilities：更新 `docs/zh/standard/**`。
- 扩展规范和 GF 内置扩展：更新 `docs/zh/extensions/**`。
- 编辑器工具和代码生成：更新 `docs/zh/editor/**`。
- API Reference：更新源码 API 注释后运行 `tools/generate_api_reference.py`，并用 `--check` 校验生成物一致性和公开 API 覆盖。
- 维护流程、测试和发布规则：更新 `AI_MAINTENANCE.md` 或 `docs/maintainers/**`，不要写入公开正文。

行为变化、公开 API 变化、路径调整、移除和升级说明应写入 `docs/zh/changelog.md`。

根 README 使用双语入口：`README.md` 是 GitHub 默认英文页，`README.zh.md` 是中文页。两者应保持同一章节顺序和信息粒度；安装步骤、核心概念、分层说明、测试命令和文档入口变化时必须同步更新。`addons/gf/README.md` 只作为插件目录内的简短分发说明，链接根 README 与 Read the Docs，不承载完整正文。

## Read the Docs 结构

GF 文档使用 MkDocs 构建，并由 Read the Docs 托管。源码结构如下：

- `docs/zh/` 是中文文档源文件。
- `docs/en/` 是未来英文文档源文件。
- `mkdocs.yml` 维护全站导航、主题和 Markdown 扩展。
- `.readthedocs.yaml` 维护 Read the Docs 构建环境。
- `docs/requirements.txt` 锁定文档构建依赖。
- `docs/wiki/` 只保留 GitHub Wiki 的 Home、Sidebar 和 Footer 入口，不再作为正式正文来源。
- `docs/api_catalog/` 是正式 API Reference 的 XML 中间层，由 `tools/generate_api_reference.py` 生成；索引使用全局 `sourceDigest`，单类 XML 使用自身 `classDigest` 且不记录源码行号，避免单类 API 变化或纯位置变化造成无关 class XML 噪声。
- `tools/gdscript_api_parser.py` 是正式 API Reference 和 AI API 摘要的共享 GDScript 解析入口；除非检查目标必须运行在 Godot 内，否则不要在其他 Python 生成器里复制声明解析逻辑。

调整阅读顺序、增加页面或重命名页面时，应同步检查 `mkdocs.yml`、`docs/zh/index.md`、`README.md` 和站内交叉链接。除非确实改变页面职责，不应为了局部措辞优化重命名文件；文档 URL 会跟随 slug 变化，反复重命名会影响外部链接和翻译配对。

站内链接使用标准 Markdown 相对链接，例如 `[本地存储、编码、同步与快照](../standard/utilities/io/storage-snapshot.md)`。指向源码、命令、类名、设置键和文件路径时继续使用反引号。

`docs/zh` 的文件目录应和网站导航保持一致：顶层是 `overview/`、`kernel/`、`standard/`、`extensions/`、`editor/`、`reference/` 等语义目录，顶层 Markdown 只保留 `index.md`、`faq.md` 和 `changelog.md`。各组的 `index.md` 只作为导读，例如 `standard/utilities/io/index.md` 负责说明资源、存储与 IO 的页面入口；具体能力放到所属语义目录下的子页，例如 `standard/utilities/io/storage-snapshot.md`。新增专题时优先追加同组子页，不要把无关能力重新堆回一个长页面。

导航中的嵌套专题组必须对应真实目录，并用该目录的 `index.md` 作为总览。子页应放在同一目录内，保持导航层级、文件目录和未来本地化 slug 一一对应。

## 页面模板

普通能力页应先说明解决的问题和边界，再说明主要入口、典型用法和必要示例。目录入口页应保持更短，只承担导读职责。

目录 `index.md` 的推荐骨架：

- H1：目录或能力组名称。
- 导语：一句到两段说明本组职责。
- `## 阅读入口`：列出本目录下的稳定子页，并说明每页覆盖的主题。
- `## 使用边界`：说明本组负责什么、不负责什么，以及和项目层或其他模块的边界。
- `## API Reference`：顶层扩展入口和 Kernel / Standard 顶层入口应链接对应生成 Reference；普通专题入口可按需要链接。

单页能力文档不必强行拆出 `## 阅读入口`。如果该能力没有子页，应保留完整的 `## 使用边界`、核心类型或流程说明，并链接 API Reference。

顶层入口页的最低模板可以用脚本校验：

```powershell
python tools\check_docs_quality.py --fail-entry-templates
```

该检查会覆盖 `kernel/`、`standard/` 和 `extensions/` 下所有带子页的 `index.md`，要求这些目录入口至少包含 `## 阅读入口` 与 `## 使用边界`。Kernel / Standard 顶层入口和 GF 内置扩展入口还会检查对应 API Reference 链接。

发布前使用严格模式统一检查页面粒度、入口模板、本地链接、渲染敏感语法和公开正文中的维护流程泄漏：

```powershell
python tools\check_docs_quality.py --strict
```

## 页面粒度边界

拆分文档时必须先判断“这个页面是否值得单独阅读”，不能把每个段落都拆成独立页。目录和导航应对应真实主题边界，而不是对应每个二级标题。

一个普通正文页应至少满足这些条件：

- 有一个独立任务、概念、API 族或工作流，读者可以只打开这一页获得完整答案。
- 除 H1 外，通常应包含背景/边界说明、用法或规则、至少一个示例或明确的交叉引用。
- 通常不少于 12 行；低于这个阈值的正文页默认视为碎片候选。
- 页面标题能稳定作为 URL slug 存在，不会因为补充一两句说明就需要重命名。

这些内容不应单独成页，应合并到相邻主题页：

- 只有一段边界声明、限制说明或小型注意事项。
- 只有一个字段、一个设置、一个布尔开关或一个短列表。
- 必须和前后小节一起读才有意义的 setup/cleanup、格式/限制、概念/边界。
- 为了让导航“更细”而拆出的 5 到 8 行短页。

`index.md` 是例外：它可以很短，只负责说明该目录的职责、阅读入口和使用边界。正文子页如果低于粒度阈值，应优先回收合并，而不是继续扩展导航层级。

可以用脚本检查拆分粒度：

```powershell
python tools\check_docs_quality.py --report-fragments
```

当前碎片页合并完成后，应把粒度检查提升为失败模式：

```powershell
python tools\check_docs_quality.py --fail-fragments
```

`tests/gf_core/maintenance/test_docs_structure_validation.gd` 会检查 `docs/zh` 页面是否能从 `mkdocs.yml` 导航入口通过文档链接访问、导航路径是否真实存在、顶层目录是否为允许的语义目录、旧编号目录是否没有回流，并确认旧 GitHub Wiki 目录只保留入口文件。该测试还会限制左侧导航规模和深度，防止细节页重新塞回导航。`reference/api/classes/*.md` 是生成的 API 详情页，可通过 `not_in_nav` 保持可链接但不进入左侧导航；API 模块页必须保持索引形态，成员详情只放在单类页。这类结构问题应先修测试失败，再补正文内容。

旧 Wiki 不再维护正文副本、章节页或迁移页。`docs/wiki/Home.md`、`_Sidebar.md` 和 `_Footer.md` 只提供 Read the Docs 入口。需要修改正式内容时，应修改 `docs/zh/**`，再由 MkDocs / Read the Docs 发布。

## 本地化维护

后续维护中英文两份文档时，应把“编号 + 章节顺序”作为对齐标准，而不是只依赖翻译后的标题：

- 中文页和英文页保留相同语义目录与子页 slug，例如 `standard/utilities/io/storage-snapshot.md` 对应同一个存储与快照主题。
- 同 slug 页面保持相同一级标题数量和主要二级标题顺序；允许翻译标题，但不要改变内容边界。
- 代码示例、类名、方法名、ProjectSettings 键、路径、manifest 字段和命令行保持一致，不做语言本地化。
- 中文页新增或删除一段行为说明时，英文页应同步新增或删除同一信息；如果暂时不能翻译，应在维护记录或 PR 描述中明确标记待同步页。
- 不把同一概念复制到两种语言的多个页面中。中文和英文都应遵循“一个概念一个主说明页，其他页面只交叉引用”的规则。
- Changelog 的版本、API Changes 和 Migration Guide 应保持事实一致；翻译可以不同，但不得让两个语言版本描述出不同迁移路径。

双语文档准备阶段不建议先批量生成粗糙译文。应先保证中文主线页面边界稳定、重复内容归零、示例可运行，再按编号逐页翻译和校验。

[GF Testing 与组件安装校验](testing-and-installation.md)
