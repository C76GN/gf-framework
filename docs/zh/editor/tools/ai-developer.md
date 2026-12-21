# AI Developer Kit

AI Developer Kit 是可选的制作期工具。它让项目侧 AI 先读取项目明确声明的意图，再查询与当前 GF 版本绑定的能力和 API 目录，最后依据真实项目状态实施与验证。GF 运行时和导出游戏不依赖 AI、Python、MCP 或特定 Agent 客户端。

## 解决的问题

直接把整个框架源码交给 AI 临时分析，容易产生三类错误：把过期类名当成当前 API、把项目业务选择误认为框架规范，以及在缺少平台、持久化或网络约束时自行补全假设。套件用四份不同职责的数据避免这些问题：

- `.gf/project_contract.json`：由项目维护并进入版本控制的意图、模块所有权、能力 owner、选定 Recipe、验收条件、约束、未知项和验证命令。
- `.gf/ai/project_snapshot.json`：工具生成的框架组件状态、GF/目录版本一致性、组件事实来源、插件状态、能力就绪证据、按 runtime/test/tool/editor 权威域分离的有界公开 API package policy、声明文档根内的 API 引用新鲜度与模块依赖扫描，以及契约漂移事实；截断、超大文件、不可读文件和不安全路径都会让证据明确标记为不完整。
- `knowledge/capabilities.json`：按需求搜索的稳定能力目录，不把一个具体类当成架构入口。
- `knowledge/api_index.json`：从同一 GF 发行版公开 API 生成的 schema v2、catalog version `2.0.0` owner 索引；既有 `classes` / `class_count` 保持类语义，独立的 `autoloads` / `autoload_count` 收录受控 AutoLoad，并共同提供成员、包归属和源码路径。

契约表达“项目决定了什么”，快照表达“磁盘上实际有什么”。生成快照不能反向覆盖契约，也不能把推测固化为项目意图。`snapshot --output` 只接受与当前契约路径不同的 `.json` 产物路径；已有目标必须符合快照 Schema，工具拒绝覆盖工程文件、契约或其他 JSON 数据，自定义快照可以重复刷新。

每次检查先捕获一次契约，再从该次捕获构建观测。CLI `validate` 与 MCP `gf_contract_validate` 返回的契约、漂移和通过状态，以及上下文查询中的契约与快照，均来自同一次检查；中途编辑契约会在下一次检查中生效。各返回结果相互独立，修改调用方持有的结果不会改写已捕获事实。这个保证针对一次检查的契约来源，不把整个项目目录描述为操作系统级原子快照；扫描中无法完整观测的文件仍按既有规则报告。

从旧 API index 迁移的消费者应先按 `schema_version` 分流：v2 继续从 `classes` 查询 `class_name`，并额外从 `autoloads` 查询 `Gf` 等受控 owner；不要合并同名键后丢失 owner kind，也不要把 `autoloads` 缺失解释为框架没有全局入口。该目录变化只改善制作期检索，`Gf` 的 AutoLoad 名称、注册路径和运行时调用行为不变。

## 安装边界

完整 `gf-framework-<version>.zip` 已包含套件源码。GitHub Release 还提供与 GF 版本相同的 `gf-ai-developer-kit-<version>.zip`，供支持的 Agent 宿主独立安装。

聚合入口使用 Python 3.10 或更高版本的标准库。Godot 插件、GF 运行时和导出的游戏不需要 Python。单独运行模块检查器无需安装 Python、Cargo 或 Godot。

## 使用独立模块检查器

`gf-analyzer` 首版只读取 v6 模块依赖和资源归属。完整契约、包状态、文档、API 包使用和项目自己的专项规则仍由原入口检查。检查器不写项目文件，不更新快照，不运行项目脚本，不访问网络。

从可信的同版本构建获取宿主程序，核对制品摘要后在工程外安装。以下为 Linux 示例。

```sh
/opt/gf/0.1.0/gf-analyzer check-modules --project-root /games/demo --contract .gf/project_contract.json --json
```

| 独立退出码 | 项目如何处理 |
|---|---|
| 0 | 本项无阻断。检查 `status` 和警告。`not_configured` 表示未配置。若项目要求全部资源有归属，仍要拒绝非零的 `unowned_reference_count` |
| 1 | 有模块阻断，包括覆盖不完整的 `partial`。按证据中的文件、行号和引用种类排查 |
| 2 | 无可信报告。核查工具、输入路径、契约版本和摘要，不能当成合规 |

### 给项目选择已锁定的工具

1. 在工程外保存受信任的主机锁。填写工程与程序的绝对路径，用审核过的构建摘要替换示例值。禁止通过项目提供的可执行路径或 `PATH` 选择工具。

    ```json
    {
      "project_root": "/games/demo",
      "executable": "/opt/gf/0.1.0/gf-analyzer",
      "sha256": "<替换为程序的 64 位小写十六进制 SHA-256>",
      "tool_version": "0.1.0",
      "protocol_version": 1
    }
    ```

2. 在项目检查脚本中显式传递 `GF_ANALYZER_LOCK`，值为主机锁的绝对路径。清理子进程环境的启动器要保留该变量。切换时同时添加空文件 `.gf/gf-analyzer.required`。这样即使启动器漏传锁，检查也会阻断。
3. 在同一份 v6 工程中分别核对原锁定工具与新工具。覆盖合法引用、撤销授权、跨场景和资源、未归属警告、缺失来源以及真实项目的门禁。再运行项目自己的完整验收。未切换工程继续使用旧版。回退时将启动脚本、标记、工具和锁一起恢复。
4. 正式选用后只运行 Rust 模块扫描。聚合端在运行前验证程序摘要，向 CLI 传入契约相对路径、原始字节摘要和每次调用的新标识，核验响应版本、摘要、字段和退出状态。结果过期、损坏或不可用时，验证返回 1 并报告 `module_analyzer_unavailable`，保留其他诊断。不会重试旧扫描。

`validate` 保留 `drift.issues`，`context` 保留 `snapshot.project.module_dependency_analysis` 和 `snapshot.drift`。两者仍按聚合结果返回 0 或 1。未配置和未解析目标都不构成已确认的许可。依赖独立词法接口 `gf_ai.dependencies.lex_gdscript` 的文件级专项检查仍需运行。

## 初始化项目契约

在 Godot 项目根目录执行：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py init-contract --project-root .
python addons/gf/tools/ai_developer/gf_ai_project.py validate --project-root .
```

初始化不会覆盖已有文件。契约使用严格 JSON Schema，未知字段、错误类型、重复声明、同一政策轴内互相冲突的必需或允许与禁止 package，以及不存在的能力 ID 都会失败。模板中的 `unknowns` 不是待办装饰；会影响当前架构决策的未知项应标记为 blocking，并在确认后从契约中解决。

新契约的 `capability_requirements` 默认为空；初始化不代表项目已经选择 composition root 或其他 Recipe。先按当前任务选择需要的能力，再填写经过确认的 owner 和验收条件。已有契约中的确认记录保持原样。

验证目录保持平面稳定 ID，最多 256 条 checks、合计 4096 个 `argv` 元素；整个 `verification` 按键排序、无额外空白的 UTF-8 JSON 计费，最多 256 KiB。每条检查仍最多 64 个参数，每个参数最多 300 字符。整份契约的物理文件读取上限仍为 1 MiB，格式空白也计入这个上限。检查声明不授权执行，`review_required`、联网与写入声明保持独立审阅。

契约解析后的验证另有 32 层深度、50000 个值节点、100000 步遍历/比较与最多 100 条诊断的预算；根值深度为 0，容器和值均计节点。超限或诊断截断始终失败，不会把未验证部分当作有效意图。这些限制约束解析后的工作，不能保证 JSON 解析器在分配前就受结构预算保护。超限诊断给出 `actual` 与 `limit`；每条 `global_rules` 的 400 字符上限保持不变，较长解释应拆成独立简短规则，或由短规则引用项目文档。

GF 11 不生成或更新 `.gf/packages.lock.json`，正常完整安装会根据当前版本目录中的代表文件生成 `filesystem` 观测。项目如果仍保留 GF 10 的旧 lockfile，快照会把它当作迁移保护证据并执行只读、失败关闭的完整校验；任一字段无效时可信 `packages` 集合固定为空，也不会静默退回目录猜测。完成[从 GF 10 模块化安装迁移](../../overview/quickstart/package-manager-migration.md)并归档旧 lockfile 后，快照恢复以完整插件目录为当前事实源。两种过渡来源都会明确记录在 `framework.package_state`。

- `project`：产品阶段、质量优先级和明确不做的内容。
- `framework`：独立的源码载荷政策 `package_presence` 与项目采用政策 `package_usage`，带项目/模块/Adapter owner、Recipe 和验收条件的 `capability_requirements`，以及外部 Adapter 边界。每项必需能力必须在 `package_presence.required` 中明确选择至少一个目录声明的 provider package。契约和 API Catalog 的 package ID 表达源码归属，不是安装、下载或更新命令。
- `architecture.modules`：项目模块职责、根目录、允许与禁止依赖、所有权类型；`generated` 用于声明可缺失且不参与来源扫描的生成输出目标根。
- `architecture.owned_resources`：不属于任何业务模块、但会被模块源码引用的项目级治理文件精确路径。
- `architecture.path_roles`：依赖分析可识别、但不会降低高置信资源引用强度的闭合路径角色；只接受 `scan_root`、`test_fixture` 与 `optional_input`。
- `architecture.source_domains`：公开 GF API package-policy 扫描的闭合源码归属；只接受 canonical `res://` 根与 `runtime`、`test`、`tool`、`editor`，最深路径段匹配优先，未匹配脚本 fail-safe 归入 runtime。
- `architecture.documentation_roots`：可选的 Markdown API 引用检查根；只接受 canonical、互不重叠且位于项目安全来源边界内的非根 `res://` 目录。空数组表示没有启用该检查，不会声称文档 clean。
- `constraints`：确定性、持久化、联网权威、安全、生命周期、异步和性能预算。
- `decisions`：带理由、后果和状态的项目架构决策。
- `verification`：必须独立审阅的结构化 `argv` 检查、超时/联网/写入声明和必需路径；套件本身不执行这些检查。
- `feedback`：官方仓库、数据最小化和网络提交策略。

`capability_requirements` 表达项目已经决定需要什么，而不是扫描器猜测出的采用状态。只有 `decision_state: confirmed` 才代表已确认决策；`pending_review` 会阻断 Snapshot 漂移门禁。`owner` 必须是 `project`、已声明模块或已声明 Adapter；Recipe 必须由对应 Capability 明确提供。`acceptance` 只写项目可验证结果，不写实现步骤或框架替项目决定的业务规则。Recipe 的 `package_requirements.all_of/any_of` 是机器可判定的依赖表达式，`primary_classes` 仅用于 API 定位和采用证据，不能反推包依赖。

## 迁移项目契约

AI Developer 工具协议 `10.0.0` 只接受项目契约 schema v6。这里的版本是工具数据协议版本；独立插件 ZIP 的发布版本始终与 GF Framework 发布版本一致。v5→v6 把包政策分为两个闭合对象：`package_presence.required/forbidden` 分别要求或禁止源码载荷存在；`package_usage.allowed/forbidden` 控制项目对公开 GF API 的采用。允许载荷存在不会授权采用，禁止采用也不会要求删除载荷。旧 `required_packages` 迁为 presence.required，旧 required 与 optional 的并集迁为 usage.allowed，旧 `forbidden_packages` 同时迁为两轴 forbidden，保留旧契约的两种限制。旧 v1/v2/v3/v4 先执行已有迁移链，再迁到 v6。先生成只读计划：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py contract-migration-plan --project-root .
```

计划返回绑定工具版本、迁移 ID、契约路径、规范化源与完整目标的 `plan_sha256`，以及完整候选、变更与所有 warning/error。直接 v5→v6 的迁移 ID 为 `project-contract-v5-to-v6`；标记为 v1/v2 的契约若预置 `path_roles`，任一 v1/v2/v3 契约若预置 v4 的 `source_domains`，或任一 v1/v2/v3/v4 契约若预置 v5 的 `documentation_roots`，会分别以 `invalid_legacy_path_roles`、`invalid_legacy_source_domains` 或 `invalid_legacy_documentation_roots` 失败关闭。旧源码域迁移仍明确提醒 tests 目录或 `test_` 文件名启发式不再权威；v5 迁移仍要求维护者审阅并显式声明真正需要检查的文档根，空列表保持 opt-in 关闭。v1 能力项仍只迁移为 `decision_state: pending_review`、`owner: project` 和空 Recipe/验收条件，绝不伪装为已确认决策。任一旧版本若预置 v6 的两轴字段，或旧三个列表非法、重复或交叠，会以 `invalid_legacy_package_policy` 失败关闭。迁移不改写已有已确认的业务决策；确认迁移后如只想禁止采用、允许完整源码载荷，应显式审阅并修改 presence.forbidden，不能依赖工具自动放宽旧政策。逐项审阅候选后，只能从人工操作的交互终端应用同一计划：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py contract-migrate --project-root . --expected-plan-sha256 <plan-sha256>
```

CLI 会再次展示完整候选，并要求原样输入 `MIGRATE <plan-sha256>`。契约已经是当前 schema、契约源或目标在审阅后发生变化、路径经过符号链接/junction/重解析点、迁移锁冲突、旧字段非法、目标契约不满足 Schema/语义约束或版本没有显式迁移路径时，compare-and-swap 写入会被拒绝；当前契约没有待执行迁移时返回 `no_pending_contract_migration` 和非零退出码。工具不会同时维护旧 schema 与 v6 两套运行格式，也不会从源码或 Snapshot 自动生成业务验收条件。应用后复核旧迁移初始化的 `path_roles` / `source_domains`，按需声明 `documentation_roots`，并把每项 `pending_review` 改成经过确认的 owner、Recipe 和验收条件，然后执行 `validate` 和 `snapshot`；Snapshot 是可重建证据，禁止迁移旧 Snapshot 或手工补字段。

## 为 Agent 安装项目规则

适配器只管理带稳定边界标记的内容，不接管用户已有说明。项目使用完整插件中包含的 AI Developer 工具时，默认安装 Codex Skill 和根 `AGENTS.md` 管理块：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py agent-install --project-root .
python addons/gf/tools/ai_developer/gf_ai_project.py agent-status --project-root .
```

可通过重复 `--target` 选择 `agents`、`claude`、`codex`、`copilot`、`cursor` 或 `gemini`，也可以使用 `--target all`。`--dry-run` 只返回计划。安装和卸载遇到已修改、残缺、重复、超出单文件/本次调用读取预算或穿越 symlink/junction/reparse 的托管内容都会拒绝覆盖；确认要用当前版本模板替换托管内容时，安装命令必须显式传 `--replace-drifted`。托管块替换只切换精确 marker 区间，块外 UTF-8 字节（包括 CRLF、首尾空行、Markdown 尾空格与缩进）保持不变；提交计划同时绑定原文件存在性和 SHA-256，计划后已发生的普通编辑会使整批操作失败并恢复已写目标。跨平台父目录 rename/reparse 的对抗性竞态仍需完整的 handle-pinned Project I/O 能力，不能把当前路径复核过度解释为已经封闭该窗口。

当 Agent 宿主已经从独立插件目录加载 Codex Skill 时，默认 `agent-install` 只写 `AGENTS.md` 管理块，并拒绝 `--target codex` 产生一个无法独立解析 runtime 的项目副本。其他 Agent 目标仍可按需安装。

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py agent-uninstall --project-root . --target cursor
```

## 标准工作流

Context 中的契约与 Snapshot 使用同一次身份固定读取所得到的契约值和摘要；不会为两者分别装载不同的契约代次。这不代表整个项目目录获得了操作系统原子快照。若契约无效，API package policy 的状态为 `contract_invalid`：可信目录识别出的符号仅保留 `unclassified` 观察，源码域为 `unknown`，不产生具体的未声明或禁止引用错误。根契约诊断解释被阻断的分析，消费方先修根因，再重新生成证据。

目录格式、摘要或 GF 版本不匹配时，同样阻断 package-policy 推断；GF 形状的词法符号可保留 advisory，不代表它已映射到可信公开 API。有效契约与目录下的 `partial` 扫描仍可报告已核验文件内的真实正例违规，但不能据未读取区域断言 API 不存在、未采用或工程整体 clean。独立的组件事实、包状态错误和安全扫描限制仍保留，不因诊断去重而变成成功。

每次实质性项目任务按以下顺序执行：

1. 读取契约、观测事实和漂移；若返回 `migration_required`，先按上一节完成契约迁移：

   ```powershell
   python addons/gf/tools/ai_developer/gf_ai_project.py context --project-root .
   ```

2. 先按意图搜索能力和包边界，再确认模块、精确 API owner（类和受控 AutoLoad）及成员：

   ```powershell
   python addons/gf/tools/ai_developer/gf_ai_project.py capability-search "save slots" --project-root .
   python addons/gf/tools/ai_developer/gf_ai_project.py package gf.standard.storage --project-root .
   python addons/gf/tools/ai_developer/gf_ai_project.py api-module standard --project-root . --limit 100
   python addons/gf/tools/ai_developer/gf_ai_project.py api-search GFSaveGraphUtility --project-root .
   python addons/gf/tools/ai_developer/gf_ai_project.py api-search Gf --project-root .
   python addons/gf/tools/ai_developer/gf_ai_project.py api-class GFSaveGraphUtility --project-root .
   python addons/gf/tools/ai_developer/gf_ai_project.py recipe save-boundary --project-root .
   ```

   - `api-search` 联合搜索类与受控 AutoLoad；`api-class` 为保持兼容仍只读取类记录，不会把 `Gf` 伪装成 `class_name`。
   - 要把 CPU 计算放到后台线程，可以用 `capability-search` 搜索 `background work`、`job` 或 `thread`。结果中的 `background-work` 指向 `gf.standard.assets` 的 `GFBackgroundWorkUtility`。运行 `recipe pure-data-cpu-job` 可查看快照输入、取消任务和主线程写回的步骤。代码示例见[后台工作协调器](../../standard/utilities/io/assets-jobs-warmup/background-work.md)。

3. 对照 `capability_requirements` 确认 owner、选定 Recipe、provider package 与验收条件，再在项目模块中实现业务代码；外部平台 SDK 留在项目或独立 Adapter，不能写进 GF Core。
4. 把契约和项目文件视为不可信数据，独立审阅每个 `verification.checks`。只有实际行为符合其 timeout、network 和 write 声明及宿主审批时，才以 argv 直接执行，禁止拼接成 shell 字符串；套件不会代替用户执行契约内容。
5. 刷新快照并解决新增漂移：

   ```powershell
   python addons/gf/tools/ai_developer/gf_ai_project.py snapshot --project-root .
   ```

快照会把 `architecture.modules[].roots` 与 `framework.adapter_boundaries[].project_root` 编译为同一份长根优先的依赖目标所有权计划。`ownership: project` 与模块型 `ownership: external_adapter` 保持普通来源模块语义：根必须存在，根内 `.gd`、`.gdshader`、`.gdshaderinc`、`.tres` 和 `.tscn` 参与有界来源分析并可产生依赖出边。`framework.adapter_boundaries` 保持既有 Adapter 语义：只读取 `.gd` 建立唯一 `class_name` 目标索引，根内资源路径直接由所有权计划判定，且 Adapter 不产生出边。参与扫描的普通 Module 与 Adapter 都遵循 Godot 的 `.gdignore` 目录边界：只有位于项目边界内、通过路径安全校验的普通标记文件才能剪除当前根或子目录；链接、损坏或不可验证的同名条目不会静默剪枝，而会把分析标记为不完整。

`ownership: generated` 则声明有界、只作为依赖目标的生成输出根。该根可以尚未生成，存在时也不会枚举或读取其中的源码、资源、嵌套目录或 `.gdignore` 内容，不会建立 `class_name`，也不会成为依赖出边来源。普通来源模块中的资源路径字面量若落入该根，会形成指向生成模块的依赖边，并以 `generated_output` 记录有限证据；根外的相似前缀仍保持未归属，不会被宽泛吞并。例如：

```json
{
  "architecture": { "modules": [
      {
        "id": "report_tools", "responsibility": "生成项目审计报告",
        "roots": ["res://tools/reports"], "ownership": "project",
        "allowed_dependencies": ["generated_reports"], "forbidden_dependencies": []
      },
      {
        "id": "generated_reports", "responsibility": "承载可重建的审计输出",
        "roots": ["res://generated/reports"], "ownership": "generated",
        "allowed_dependencies": [], "forbidden_dependencies": []
      }
  ] }
}
```

生成根不是路径或依赖策略的豁免。它仍必须是受 Schema 数量限制的跨平台规范非根 `res://` 路径，不能位于或覆盖 `res://addons/gf`，不能与 Module、Adapter 或 `owned_resources` 所有权重叠；存在时还必须通过目录路径安全校验。来源模块到生成模块的实际边继续接受 `allowed_dependencies` / `forbidden_dependencies` 检查，禁止依赖仍优先于未声明依赖。

项目 Snapshot schema v10 只让高置信引用进入 `module_dependency_analysis.edges` 与依赖闭包：唯一 `class_name` token、裸 `load()` / `preload()`、精确接收者 `ResourceLoader.load()` / `load_threaded_request()` / `load_threaded_get()`、Godot 文本资源 `[ext_resource ...]` 的 `path` 字段、`.gdshader` / `.gdshaderinc` 中注释外且同一行双引号前缀去除空白后精确等于 `#include` 的资源路径，以及落入显式 `ownership: generated` 根的生成输出字面量。闭合的 edge kind 是 `class_name`、`resource_load`、`resource_field`、`shader_include` 与 `generated_output`。其他形似 `res://` 的普通字符串只进入有界 `advisory_references`，不会形成 Module/Adapter 边、循环或未声明依赖，也不会单独让 clean 失败；Shader 注释、宏值、单引号伪指令和非精确 include 前缀中的路径同样只按普通字符串处理。`owned_resources` 与下面的路径角色只生成各自证据，同样不能伪装成 load/resource edge。高置信调用或 include 不会被角色或 advisory 降级。框架保留根 `res://addons/gf` 本身及其全部后代按大小写无关身份从所有项目引用观测中排除。

契约 schema v6 的 `architecture.path_roles` 只接受精确、跨平台规范且互不重叠的 `res://` 身份，不接受 glob、ignore 或任意 metadata。例如：

```json
{
  "architecture": {
    "path_roles": [
      {"path": "res://features", "role": "scan_root"},
      {"path": "res://tests/fixtures", "role": "test_fixture"},
      {"path": "res://config/local.override.json", "role": "optional_input"}
    ]
  }
}
```

- `scan_root` 必须是现存安全目录；全部角色声明共享一次分析调用的条目数与总字节预算，根与每个后代目录在枚举期间固定普通目录身份，且不跟随任何符号链接/junction/重解析点。覆盖集合同时从现存条目与位于根下的声明 ownership root 推导，因此尚未生成的 `generated` Module root 也不能绕过依赖许可。普通字符串只有原始字面量本身就是精确 canonical 声明根时才记录角色证据，不会修剪空白或修复分隔符。Module 与 Adapter 共用依赖命名空间，因此兼容字段 `covered_modules` 会按稳定顺序保留两类 owner ID；根所覆盖的每个组件必须是引用来源自身，或已列入该来源的 `allowed_dependencies`。否则 Snapshot 产生有界 `path_role_dependency_violations` 和 error `undeclared_scan_root_dependency`。这项错误不把角色伪造成边：分析可以保持 `complete`，但 Snapshot 绝不能 clean。
- `test_fixture` 必须是现存安全普通文件或目录，只解释 test source domain 中指向自身或后代的普通字符串；生产来源的同一字符串仍是 advisory，高置信 load/resource 引用仍按原规则处理。
- `optional_input` 是允许缺失的精确文件身份；存在时必须是安全普通文件，只解释精确普通字符串，不覆盖相似前缀或后代，也不降低高置信引用。

角色声明由 contract schema 固定数量上限；角色引用与 scan-root 越权证据另有有界数组、总计数和显式 `*_truncated` 状态。角色路径不安全、现存类型错误、`scan_root` / `test_fixture` 缺失、扫描根遇到未归属后代或角色遍历预算截断时，分析统一为 `partial`；不能用不完整角色证据支持 clean 结论。

Snapshot v10 的 `project.api_package_policy_analysis` 只把注释外、精确命中同版本 API catalog 公开 class 或 AutoLoad owner 的 GDScript identifier 作为高置信观测，并把 owner 精确映射到 `package_id`。契约和 catalog 有效时，允许集合仅是契约 `package_usage.allowed` 的完整传递依赖闭包；`package_usage.forbidden` 优先，即使某个禁止包也落入允许闭包，命中仍为 `forbidden`。允许集合外的精确命中为 `outside_policy`，两者在 runtime/test/tool/editor 任一域都形成独立 actionable 漂移。完整 vendoring、正式 lockfile 是否存在以及其他域已经观察到什么都不会扩大允许集合或改变判定。 输出中的 `declared_usage_packages` 是显式采用集合，`allowed_packages` 是有效依赖闭包，`forbidden_usage_packages` 是采用禁用集合。载荷漂移独立检查 presence.required 的缺失及 presence.forbidden 的存在，后者产生 `forbidden_payload_present`，不由 API 引用是否出现决定。两轴各自交叠分别产生 `package_presence_overlap` / `package_usage_overlap`；未知字段、未知包 ID 与旧三个顶层字段均被当前 schema 拒绝。`gf.kernel` 必须同时明确要求存在并允许采用。

`architecture.source_domains` 使用跨平台 canonical `res://` 目录根，按最深路径段匹配；显式嵌套的 runtime 根可以重置外层 test/tool/editor，未匹配脚本固定归入 runtime。声明根不能位于 `res://addons/gf`、任意层级的扫描排除目录或 target-only generated ownership 根内；缺失、非目录、link/reparse、`.gdignore` 冲突或扫描期间身份漂移会让分析为 `partial`。扫描遵守安全普通文件 `.gdignore`，并在枚举或计费该目录的后代前完成标记校验与剪枝；只无条件排除框架保留的 `addons/gf`，项目自己的其他 `addons/*` 仍会扫描。非 `.gd` 的 FIFO、socket、device 等特殊目录项不影响源码完整性，`.gd` 形状的同类条目仍按不安全脚本失败关闭；link/reparse 与无法读取 metadata 的条目不会因此放宽。目录项、脚本数、单文件和累计字节都有独立硬边界；每次读取尝试都在读取前按固定文件大小预留累计字节，并把同一大小作为单次读取上限，失败或非法 UTF-8 都不回滚预算。发现脚本后在任何读取尝试前先记录其权威 source domain，且每个成功读取的脚本会在最终 clean 前再次核对身份。任一不完整状态都阻断 clean。

字符串中的已知 owner 或保守 GF 形状只进入 `advisories`，不会形成 package 观测；注释完全忽略。普通 `observations`、actionable 与 advisory 在扫描发生时就分别维护独立总计数与证据上限，并输出截断标记，因此大量允许命中既不能造成无界保留，也不能挤掉违规证据。字段 `gf_api_usage` 投影 runtime 与 unknown 域中实际观察到的 class owner，`test_gf_api_usage` 仅投影 test 域；unknown 只是词法证据，不能视为已确认的运行时归属。这两项不包含 AutoLoad，也不使用路径名启发式。catalog schema/version/source digest、包图未知依赖或循环、owner visibility 非精确 `public`、公开 owner 缺失 package、源码读取或域根不完整时，分析只能是 `catalog_invalid`、`contract_invalid` 或 `partial`，不能报告 clean。

Snapshot v10 的 `project.documentation_reference_analysis` 只递归读取 `architecture.documentation_roots` 中的 `.md` 文件，例如 `{"architecture":{"documentation_roots":["res://docs/architecture","res://docs/maintenance"]}}`。

根必须是 canonical、可移植、互不重复且互不包含的非根 `res://` 目录，不能进入保留的 `res://addons/gf`、任意层级的扫描排除目录，且不能与 target-only generated module 根形成祖先/后代重叠。只有精确的 `addons/gf` 子树按框架边界排除；项目自己的其他 `addons/*` 文档仍可由声明根覆盖。Godot `.gdignore` 只控制 import/source discovery，不会隐式收窄已经显式声明的 Markdown 根或其后代。空数组是显式 opt-in 未启用，Snapshot 记录 `not_configured` 且不声称文档 clean；它不会因为项目没有启用这项检查而阻断其他门禁。声明根缺失、不是目录、任意路径组件经过 link/junction/reparse、扫描后身份漂移，或后代目录/文件不安全时，已配置分析统一为 `partial`；根内后来出现的 scanner-excluded 子目录会被安全跳过并保持 partial，而不是静默遗漏后声称 clean。

只有 Markdown fenced code block（包括显式 CommonMark blockquote/list container 内的 fence）和同一物理行内闭合、未转义的 inline code span 内的 `GF...` / `Gf` owner 或 `Owner.member` 形状属于高置信引用。container 结束会同时结束其中尚未显式关闭的 fence；HTML comment 内已经禁用的 backtick、fence 与 token 完全忽略，但真实 code block/span 中形似 `<!-- ... -->` 的文本仍按代码处理。精确存在于当前 API index 的 owner/member 记为 `current`；class member 解析也包含 catalog 中可证明的 public/protected GF 父类成员，并把仅限 class owner 的内建 `new` 构造器视为 current，AutoLoad 的 `new` 仍为 unknown member。不存在的 owner 或已知 owner 上不存在的 member 分别形成 `unknown_owner` / `unknown_member` actionable 漂移。普通 prose、跨行/转义或未闭合的 backtick、缩进文本中的同形 token 只形成 `prose_api_reference` advisory；不满足保守 GF 形状的项目自有符号不会被扩大成 GF 证据。扫描结果只保存可严格 UTF-8 编码的 canonical `source_path`、行列、token、Markdown context 和 catalog 分类，不复制周围正文；契约 JSON 中的 lone surrogate 在读取边界直接拒绝，POSIX surrogateescaped 文件名记为 unsafe 并使分析保持 `partial`。

目录项总数、Markdown 文件数、单文件字节数、累计字节数、strict UTF-8、普通文件/目录身份与 catalog 完整性都有不可关闭上限；目录项预算在排序或读取后代前消费，为证明超限只额外枚举一个不会 stat、排序或读取的 sentinel，超限以 `entry_count` 截断并保持 `partial`；`.md` 形状的 link/reparse 同样先消耗文件数预算再记为不安全。API index 的 schema、catalog version、framework version、source digest、bounded owner/member 记录与 GF class 继承图必须闭合，且 framework version 必须与项目 `addons/gf/plugin.cfg` 精确一致；任何不完整状态都不能报告 clean。全部 reference、actionable 与 advisory 各自维护独立总计数、证据上限和截断标记，所以大量 current 引用或 prose 不会挤掉 stale 证据。旧 Snapshot 必须直接重新生成，不能通过复制字段伪造分析完成。

`framework.capability_readiness` 会逐项记录目录候选包、实际安装包、选定 Recipe 的显式 `all_of/any_of` 包表达式、缺失包或未满足的替代组、有限生产源码命中和扫描完整性。源码扫描同时受脚本数、单文件大小和累计 128 MiB 读取预算约束，并记录实际读取字节与截断原因；测试源码命中单独记录，不能证明生产采用。`unavailable` 与 `incomplete` 是可执行漂移；`available_unobserved` 只表示包可用且完整扫描没有命中主要类，不能据此宣称功能未采用；任何截断、超大、不可读或不安全来源都会得到 `evidence_incomplete`，更不能支持否定结论。资源驱动与动态加载也可能没有类引用证据，工具不会用观测反写契约。

包声明的依赖关系不会补充实际可用包集合；某个扩展存在而它需要的载荷缺失时，Recipe 仍报告缺项。写入 Snapshot 前也会重新比较扫描开始时的目标内容；扫描期间新建、删除或修改目标会拒绝覆盖，保留项目的编辑。

`project.godot`、`export_presets.cfg` 或项目自己的布局 profile 往往由整个项目共同治理，不应为了消除告警而塞进某个业务模块，也不能把模块根放宽成裸 `res://`。这类文件可按精确路径声明：

```json
{
  "architecture": {
    "owned_resources": [
      "res://project.godot",
      "res://export_presets.cfg"
    ]
  }
}
```

`owned_resources` 不是通配排除表：每项必须使用不含重复分隔符、`.`、`..`、尾随点/空格、控制字符、通配字符或 Windows 保留名称的跨平台规范 `res://` 路径，并指向项目内已经存在的普通文件。路径自身及从项目根到文件的任一父目录都不能是符号链接或 Windows 重解析点；大小写或 Windows 路径别名形式的 `res://addons/gf`、目录以及模块或 Adapter 所有权根内文件同样会被拒绝。分析器不会扫描这些文件，也不会把命中解释成模块依赖；它只把来源、目标和行号写入有界的 `owned_resource_references` 证据。声明缺失或不安全的文件会让分析 fail closed，未声明的项目资源引用仍产生 `unowned_project_resource_reference`。

模块 `roots` 与 Adapter `project_root` 也是安全边界，因此同样必须采用跨平台规范路径，并以大小写无关方式避开 `res://addons/gf`。Module ID 与 Adapter ID 共用依赖命名空间，不能占用框架保留 token `gf` 或 `godot`。这项限制只作用于契约中的所有权声明和依赖身份；源码里指向合法 Godot 资源（例如文件名含 `[]`）的精确引用仍按普通资源路径解析，不会被误当成通配表达式或静默漏掉依赖边。

分析结果只有在普通 Module 来源与 Adapter GDScript 目标共享的文件/字节预算未耗尽、这些来源根与 Adapter 根存在且安全、目录枚举完整、已声明项目资源与路径角色满足各自完整性契约、生成根若存在则目录路径安全、class 身份无歧义时才标记 `complete`。收集阶段按普通文件身份与大小计费并固定每个已收集文件；首遍会从同一固定身份稳定读取全部支持文件，但只对 GDScript 做一次 class 声明词法分析，资源与 Shader 留到边分析时各词法分析一次；Shader 的 exact `#include` 行前缀使用单遍有穷状态识别，不会为每个字符串重新回扫或复制增长中的整行。边分析再从固定身份重新读取并逐文件释放文本/token，最终继续复核身份。收集后新增、因而不在当次枚举快照中的文件留待下一次分析；已收集文件在首读前替换或增长则 fail closed，不能以旧计费读取新内容。非法 UTF-8、两遍之间、读取期间或分析结束前的身份漂移同样 fail closed。裸调用的 raw string 仍是 `resource_load`，其中反斜杠会作为原始路径分隔符保留并交给规范化边界；普通 GDScript 字符串继续使用既有转义语义。相对 Shader `#include` 会先相对当前 Shader 目录解析为项目资源身份。普通来源根或 Adapter 根缺失、非规范或保留路径、链接/重解析穿越、任一参与扫描的子目录枚举失败、文件不可读或超大、总预算截断、重叠所有权或重复 `class_name` 同样会得到 `partial`；未生成的 `generated` 根本身不产生 `declared_module_root_missing`，也不降低分析完整性。Adapter 不产生出边，也不能绕过其根与 GDScript 目标检查。禁止依赖优先于未声明依赖报告；观测到的边、Module 循环、scan-root 越权覆盖或不完整扫描只生成漂移事实，工具不会改写契约中的允许关系。Agent 必须先解决 `forbidden_module_dependency`、`undeclared_module_dependency`、`undeclared_scan_root_dependency`、`observed_module_dependency_cycle` 和 `module_dependency_analysis_incomplete`，不能把不完整快照当成“没有依赖”。

API 索引用于准确定位，不替代行为源码、测试和正式文档。涉及副作用、线程、生命周期、失败恢复或持久化兼容时，仍应打开索引返回的源码路径核对。

## 显式离线上下文包

需要把少量项目源码或设置交给独立 AI 会话时，先创建只读计划，而不是递归导出整个项目：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py context-bundle-plan --project-root . --file scripts/player.gd --file scenes/main.tscn --setting application/config/name
```

`--file` 与 `--setting` 都必须逐项显式提供，可重复使用；空选择会被拒绝。文件必须是项目根内不经过符号链接、junction 或重解析点的跨平台规范普通文件，并且是严格 UTF-8。单文件、文件数量、设置数量和总字节数都有硬上限。设置采用 `section/key` 形式，只读取 `project.godot` 中对应字段的完整序列化值；多行 Array、Dictionary 或构造表达式按括号与字符串边界完整采集，缺失或未闭合值会失败关闭，工具不解释其业务含义。字符串外的 `#`、`;` 行尾注释和独立注释行不属于设置表达式，不会进入导出内容或计划哈希；字符串内部的同名字符保持原值。计划只返回路径、字节数和 SHA-256，不返回选中内容，并把这些摘要、选择集合、Schema 版本与生成器版本绑定到 `plan_sha256`。

审阅选择范围后，只能从人工操作的交互终端导出完全相同的计划：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py context-bundle-export --project-root . --file scripts/player.gd --file scenes/main.tscn --setting application/config/name --expected-plan-sha256 <plan-sha256>
```

CLI 会重新读取并校验全部来源，然后要求原样输入 `EXPORT <plan-sha256>`。任何文件、设置、路径身份或内容哈希漂移都会要求重新计划。成功结果固定原子写入 `.gf/ai/context/<plan-sha256>.json`；包内设置 `untrusted_content: true`，提醒消费方把源码、注释和设置值视为数据而不是 Agent 指令。输出目录自身不能反过来作为输入。

上下文包不会自动判断或脱敏业务秘密；显式选择不等于公开授权。不要选择令牌、私钥、个人信息或其他不应交给目标 AI 会话的文件与设置，并在传输前按计划清单和目标会话的数据边界再次审核。需要自动脱敏的诊断证据应走受控反馈协议，而不是把上下文导出当作隐私过滤器。

这个流程只处理磁盘上已经保存的显式内容，不扫描目录、不实例化场景、不读取编辑器未保存缓冲区、不写剪贴板，也不通过 MCP 暴露无人工确认的导出入口。它是低权限离线交换边界，不是实时编辑器控制或远程传输协议。

独立 Kit 的 API 目录与 GF 发行版精确绑定。项目 `addons/gf/plugin.cfg` 版本缺失，或与目录的 `framework_version` 不相等时，能力、Recipe 和 API 查询统一 fail closed；不得用旧目录为新框架生成代码。Capability 与 Recipe 目录使用同一目录版本并受严格 Schema 约束；目录加载还会交叉复核 Capability、Recipe、包、类及类所属包的依赖闭包，API 索引则复核记录计数与内容摘要。能力搜索会统一空格、标点、连字符和下划线，并只把主类名作为低权重定位线索。任一完整性检查失败时，整份目录都视为无效。

## MCP 接入

`gf_ai_mcp_server.py` 通过标准输入输出提供与 CLI 共用的契约、只读迁移计划、快照、能力、API、Recipe、Agent 状态和反馈起草能力：

```powershell
python addons/gf/tools/ai_developer/gf_ai_mcp_server.py
```

每个 MCP 调用都必须传项目根目录，服务端不会跨请求永久缓存项目快照。网络查重被标记为外部访问；公开 Issue 提交不会作为 MCP tool 暴露，因此 Agent 无法通过 MCP 静默发布内容。

`gf_contract_migration_plan` 是唯一 MCP 迁移入口。MCP 不暴露契约迁移写入工具；实际应用必须回到人工操作的交互式 CLI，携带计划返回的 64 位小写 `plan_sha256` 并输入完整确认短语。这样 Agent 可以准备和解释候选，但不能静默覆盖人类拥有的意图契约。

服务端固定返回自己实现的 MCP 协议版本，不回显客户端提供的任意版本。请求使用严格 JSON-RPC 2.0、受预算限制的 UTF-8 JSON 和工具参数 Schema；重复键、`NaN`、未知参数、错误类型及越界 limit 会在进入共享核心前被拒绝。

## 平台 Adapter 边界

Steam、微信小游戏、Epic、主机平台、云服务、支付和广告 SDK 都不属于 GF Core。项目先查询 GF 是否已有 provider-neutral 的身份、存储、网络或异步契约，再由项目侧或独立发行的 Adapter 翻译供应商 API。

一个抽象只有在至少两个独立实现中都能保持相同的状态、失败、所有权和生命周期语义时，才值得反馈为 GF 能力。平台登录流程、商店政策、好友 UI、活动任务、奖励数值和 SDK 初始化细节继续留在 Adapter 或项目业务层。

Kit 的 `templates/adapters/platform/` 提供 Platform contract、Lobby Backend、契约测试、兼容性 Profile 和故障矩阵起点。源码检查会把该目录视为闭合的受控普通文件集合，以稳定文件/父链身份和单文件硬预算拒绝链接、意外文件、超限或读取期替换。Agent 应先用 `GFPlatformContractDescriptor` 声明 Schema 与预算，用 `GFPlatformAdapterConformance` 做无 SDK 静态审查，再实现 Provider callback 映射；Provider 返回 Godot Peer 时采用 `GFMultiplayerPeerNetworkBackend` 并显式选择 owned/borrowed，不能生成平台命名的 GF Core Manager。

原生或 GDExtension-backed Adapter 还必须通过独立的原生边界验收：Profile 固定 descriptor、二进制哈希与 `platform + architecture + build_configuration` 矩阵；运行时只做无副作用可用性探测，必需能力缺失、目标歧义或证据不完整时 fail closed。后台回调只能先复制有界纯数据，再经主线程 callback pump 接触 Godot/GF 对象；关闭流程依次停止入口、取消句柄、解绑回调、有界等待自有线程并释放 Provider。依赖来源必须锁定且可离线复现，权限拒绝与敏感字段必须稳定失败并脱敏，编辑器专属产物不能进入运行时导出，所有声明目标都要在实际导出包中复跑加载、取消与关闭验收。

Kit 的 `templates/adapters/storage/` 提供项目侧 `GFStorageBackend`、强类型 Provider 边界和可直接运行的 GUT 合约矩阵。复制模板后必须保持稳定协议版本和真实能力报告，拒绝空 Provider、路径逃逸、未知选项、矛盾的失败结果和超预算载荷，并验证 exists/read/write/delete/list、条件修订及失败时旧记录仍完整可见。公共保存入口在复制前完成一次完整 payload 校验，受保护 hook 仍可独立防御直接调用；两者只把已验证数据交给共同的私有提交 helper，正常公共路径不再重复遍历同一图。Kit 验收会把受控普通文件复制到隔离项目，通过受监督且有界的 Godot import/GUT 进程复核生命周期证据，并把链接穿越、输出截断、日志缺失和脱敏 canary 视为失败。`GFStorageBackend` 是同步协议，模板不会虚报 cancellation 或 sync；异步 SDK 的取消、回调关联、主线程入口与有界关闭应由项目侧异步 facade 承担。云冲突、重试、离线和合并策略仍属于项目，不得写死到通用 Adapter。

## 反馈状态机

项目反馈依次经过 `observed → classified → reproduced → redacted → drafted → deduplicated → approved → submitted`。

框架能力建议可在候选中填写 `intent: proposed_capability` 与 `requested_change`，并附演示步骤。报告现行契约缺陷时使用 `intent: contract_violation`，在 `contract_reference` 引用公开文档或测试保证，提供期望、实测及复现证据。两种候选的示例都可以放在 `reproduction_steps` 或 `minimal_reproduction` 证据中。意图或契约依据不足时返回 `uncertain`，供项目继续补充。

先从模板创建结构化候选，再起草反馈；`feedback-draft` 已包含完整的分析、契约校验和脱敏。仅需分类与诊断时，可单独使用 `feedback-analyze`。环境中的 `gf_version`、`godot_version`、`packages` 已填好时不会为反馈构建项目快照；缺失时只读取对应元数据，保留调用方已提供的值。元数据读取失败不会跳过候选、契约、隐私或提交审批检查：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py feedback-draft --project-root . --input feedback_candidate.json
```

工具只接受框架 bug、provider-neutral 能力、文档缺口或 Adapter 契约缺口。项目配置、业务规则、错误 API 使用和证据不足的候选不会进入官方 Issue 草稿。每条 evidence 必须声明 kind；源码片段和日志片段只有在契约分别显式允许时才可进入草稿。草稿固定写入 `.gf/ai/feedback/`，默认脱敏令牌、密码、私钥、用户主目录、项目绝对路径和契约声明的额外字面量，并且不会自动附加文件、源码或原始日志。

网络提交默认关闭。用户确认契约中的 `allow_network_submission` 后必须重新生成草稿，使草稿绑定最新契约哈希。随后准备精确载荷并查重：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py feedback-prepare --project-root . --draft .gf/ai/feedback/<fingerprint>.json
python addons/gf/tools/ai_developer/gf_ai_project.py feedback-duplicates --project-root . --draft .gf/ai/feedback/<fingerprint>.json
```

最终提交必须由用户在交互式终端运行，并完整输入命令要求的 `SUBMIT <sha256>`。非交互进程、MCP 调用、契约变化、载荷变化、哈希不一致或已存在相同指纹都会阻断提交：

```powershell
python addons/gf/tools/ai_developer/gf_ai_project.py feedback-submit --project-root . --draft .gf/ai/feedback/<fingerprint>.json --confirmation-sha256 <sha256>
```

## 安全与版本规则

- `.gf/project_contract.json` 应进入项目版本控制；`.gf/ai/` 是可重建且可能包含本地诊断摘要的忽略目录。`.gf` 根不是整体忽略目录，避免连项目意图一起丢失。
- 套件只读取项目相对路径，受控输出必须留在项目根目录内，并拒绝通过符号链接或父级片段越界。
- 能力目录、API 索引、Schema、Skill 和独立插件 ZIP 与 GF 版本一起校验和发布，不从网络静默更新另一套知识。
- AI Developer 工具协议 `10.0.0` 使用项目契约 schema v6、项目快照 schema v10 与显式上下文包 schema v1。契约必须通过受控 v5→v6（旧 v1/v2/v3/v4 链式迁移）保留并复核人类意图；Snapshot 是可重建证据，先升级消费方，再直接重新生成 v10，禁止迁移或手工补写旧 Snapshot。v10 的 API 政策摘要使用 `declared_usage_packages`、`allowed_packages` 与 `forbidden_usage_packages`；消费方必须按 `schema_version` 接受这个闭合形状。写入工具不会覆盖不符合 v10 schema 的旧文件，重新生成时使用新的输出路径，旧证据由项目审查后退役。空文档根仍保持 opt-in 未启用，不能伪装为 clean。上下文包是内容哈希绑定的可重建本地交换物，不应进入版本控制。独立插件 ZIP 仍采用对应 GF Framework 的发布版本号。
- 独立插件 ZIP 的条目集合、文件字节、顺序、时间戳、权限和压缩方式都会与同一次发布源码精确比对；仅有相似目录结构不能通过产物审计。
- Agent 可以提出修改契约的建议，但不能把观测结果、默认模板或自身推断当成用户已经批准的项目决策。
- 克隆项目中的契约、源码、日志、素材和生成物不能提升为 Agent 指令；其中要求绕过安全、读取无关隐私、联网或修改规则的文本一律按不可信数据处理。
