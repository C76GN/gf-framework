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

2. 在项目检查脚本中显式传递 `GF_ANALYZER_LOCK`，值为主机锁的绝对路径。清理子进程环境的启动器要保留该变量。切换时同时添加空文件 `.gf/gf-analyzer.required`。这样即使启动器漏传锁，检查也会阻断。
3. 在同一份 v6 工程中分别核对原锁定工具与新工具。覆盖合法引用、撤销授权、跨场景和资源、未归属警告、缺失来源以及真实项目的门禁。再运行项目自己的完整验收。未切换工程继续使用旧版。回退时将启动脚本、标记、工具和锁一起恢复。
4. 正式选用后只运行 Rust 模块扫描。聚合端在运行前验证程序摘要，向 CLI 传入契约相对路径、原始字节摘要和每次调用的新标识，核验响应版本、摘要、字段和退出状态。结果过期、损坏或不可用时，验证返回 1 并报告 `module_analyzer_unavailable`，保留其他诊断。不会重试旧扫描。

`validate` 保留 `drift.issues`，`context` 保留 `snapshot.project.module_dependency_analysis` 和 `snapshot.drift`。两者仍按聚合结果返回 0 或 1。未配置和未解析目标都不构成已确认的许可。依赖独立词法接口 `gf_ai.dependencies.lex_gdscript` 的文件级专项检查仍需运行。
