# 使用独立模块检查器

`gf-analyzer` 首版只读取 v6 模块依赖和资源归属。[AI Developer Kit](ai-developer.md) 仍检查完整契约、包状态、文档和 API 包使用。项目保留自己的专项检查。检查器不写项目文件，不更新快照，不运行项目脚本，不访问网络。

从可信的同版本构建获取宿主程序，核对制品摘要后在工程外安装。以下为 Linux 示例。

```sh
/opt/gf/0.1.0/gf-analyzer check-modules --project-root /games/demo --contract .gf/project_contract.json --json
```

| 独立退出码 | 项目如何处理 |
|---|---|
| 0 | 本项无阻断。检查 `status` 和警告。`not_configured` 表示未配置。若项目要求全部资源有归属，仍要拒绝非零的 `unowned_reference_count` |
| 1 | 有模块阻断，包括覆盖不完整的 `partial`。按证据中的文件、行号和引用种类排查 |
| 2 | 无可信报告。核查工具、输入路径、契约版本和摘要，不能当成合规 |

`--contract` 是工程内的相对文件路径，支持 `.gf/intent[pc].json`。它不改变资源归属路径的约束。退出 2 的 `error_code` 会区分输入无效、契约摘要不匹配、扫描期间变动等原因。聚合入口只转述识别出的错误类别，拒绝采用该响应的观察数据。

v6 的 `schema_version` 必须是 JSON 整数 `6`。`6.0` 和 `6e0` 会使契约无效。对照时让所有入口读取保存的原始字节。归属身份采用 Unicode 17.0.0 的 NFC 和完整大小写折叠，按目录段判定重叠。CLI 内嵌折叠表，Kit 在 Python 的 Unicode 版本不同时使用随包数据。

## 静态路径、扫描根与不完整检查

脚本中的静态 `preload("../game/entry.gd")` 从脚本所在目录解析。`preload("res://app/../game/entry.gd")` 从项目根解析。两者都保留字面量与规范化后的目标。场景和资源的 `[ext_resource]` 按引用文件所在目录解析相对路径，普通 `load` 和 `ResourceLoader` 按工程根目录解析。检查器先找完整的首参数，再判断它是否为字面量。分组括号与尾逗号不会改变依赖，其他对象的同名方法不会触发加载判断。

在 `load("game/entry.gd")`、`load(&"game/entry.gd")` 和 `ResourceLoader.load` 中，普通字符串与 StringName 都会解码转义。原始字符串 `r"..."` 保留反斜杠，`r"ga\u006de"` 不会得到 `game`。Windows x64 和 Linux x86-64 用各自的 Godot 进程验证反斜杠分隔的资源路径。契约的可移植路径约束保持不变。`preload` 的字面量支持普通字符串和原始字符串。

`preload` 的目标在编译时就必须确定。检查器不做常量求值。固定路径无法解析时（包括 `preload(PATH)`、`preload(DIR + "entry.gd")`、纯字面量拼接、未识别的命名空间和 `preload(&"...")`），将得到 `module_dependency_analysis_incomplete`、文件与行号，覆盖状态为 `partial`、`complete=false`。CLI 与 Kit 的 `validate` 返回 1。`context` 沿用现有退出约定，检查其 `snapshot.drift` 和依赖分析字段。此时不能按前缀认定违规。

`load("game/%s" % DirAccess.get_files_at("res://game")[0])` 的最终文件需要运行时决定。内层目录调用有独立的参数边界，引用已声明的扫描根时仍按覆盖模块检查权限。分行、内联和容器嵌套保留同一条角色证据。同一脚本、同一类中的命名函数也按实参位置判断。若 `pick(folder)` 将该参数直接传给 `DirAccess.get_files_at(folder)`，则分行调用和 `load(pick("res://game"))` 都在传入目录的行记录扫描。支持原样转发参数与 `self` 调用。函数声明、`store.load()` 和仅用于日志、展示的实参都不能证明发生了扫描。此规则不推导跨文件调用、任意对象的类型或变量别名。

资源加载和目录调用中已确认的 `user://` 属于用户数据域，不进入项目模块图。加载存档与加载项目资源可以出现在同一文件中，后者照常检查。用户数据的具体内容由项目负责。工程根目录 `res://` 本身不会命中项目声明的子目录扫描根。

`load("res://features/game" + suffix)` 中的字符串片段可以作为提示保留，不能据此确认访问了 `game`。`complete` 表示扫描覆盖完整，动态目标仍需项目自行确认。两次读取之间会比较实际字节摘要，发生变化时返回工具错误，聚合检查拒绝使用该结果。

## 给项目选择已锁定的工具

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

2. 在项目检查脚本中显式传递 `GF_ANALYZER_LOCK`，值为主机锁的绝对路径。清理子进程环境的启动器要保留该变量。Kit 11 只使用 Rust 计算模块依赖和归属。即使项目没有模块，漏传锁也会阻断检查。
3. 在同一份 v6 工程中分别核对原锁定工具与新工具。覆盖合法引用、撤销授权、跨场景和资源、未归属警告、缺失来源以及真实项目的门禁。再运行项目自己的完整验收。未切换工程继续锁定 Kit 10。回退时一起恢复原版 Kit、启动脚本、工具和锁。
4. 聚合端在运行前验证程序摘要，向 CLI 传入契约相对路径、原始字节摘要和每次调用的新标识，核验响应版本、摘要、字段和退出状态。结果过期、损坏或不可用时，验证返回 1 并报告 `module_analyzer_unavailable`，保留其他诊断。不会重试旧扫描。

`validate` 保留 `drift.issues`，`context` 保留 `snapshot.project.module_dependency_analysis` 和 `snapshot.drift`。两者仍按聚合结果返回 0 或 1。未配置和未解析目标都不构成已确认的许可。依赖独立词法接口 `gf_ai.dependencies.lex_gdscript` 的文件级专项检查仍需运行。
