# GF AI 维护指南

## 核心规则

同类缺陷复发时先按[架构原则](docs/maintainers/architecture-principles.md#同类问题复发时)验证判定依据和相反对照。列出等价入口、会丢失的信息、删除条件和未验证边界。

测试修改遵循[测试质量验收](docs/maintainers/testing-and-installation.md#测试质量验收)。用可观察结果与故障对照说明检出能力。合并或删除用例前核对独立故障、平台、诊断和前后成本，证据不足时保留。

框架承载可独立复用的机制。游戏规则、平台 SDK 适配和项目目录选择归项目。评估新接口时，用一个实际调用点说明它解决的问题，核对已有模块能否承担该职责。[架构设计原则](docs/maintainers/architecture-principles.md)

选择验证范围时，从本次改动的可观察行为和失败路径出发。用 `python tools/gf_maintenance.py workspace-status --path <file> --json` 找到相关检查。套件实际运行的检查见[验证目录](tools/gf_validation_catalog.py)。对等待、取消、资源释放或缓存失效的保证，要看能触发该条件的测试。报告验证范围和仍待核实的行为。[验证与失败复验](docs/maintainers/validation-performance.md)

维护检查把日志写入各自的 `ai_analysis/godot_logs/run-<id>/`。成功后清理本次日志，失败或指定 `--keep-logs` 时保留。并行 Full 会先收回需保留的分片日志，再释放临时工作树。异常中止后，用 `log-hygiene --all --dry-run` 查看可回收的日志和仍被保留的目录。

API Reference、AI API 索引和覆盖矩阵生成器会整目录替换输出。用 `--allow-unsafe-output-root` 指定自定义位置时，使用新目录、空目录或内容可核对的旧生成目录。遇到手工编辑、额外文件或空子目录，生成器会停止写入。[生成与校验](docs/maintainers/index.md)

保留其他任务的工作和诊断证据。删除历史日志、修改第三方 GUT、削弱发布门禁和对外提交反馈需要对应授权。提交、推送、打标签及发布以维护者的明确授权为准。[分支与发布流程](docs/maintainers/branch-workflow.md)

## 公开 API 变更

从新项目调用者和已发布项目两边审查变更，尤其是默认值、事件顺序、所有权、存档和协议。给出旧调用或数据的迁移方式。稳定补丁遵循已发布契约。决定兼容性时，结合基线差异和行为测试。[公开 API 契约](API_SURFACE.md)

## 产品化交付

用没有参与讨论的开发者能理解的领域术语说明实际行为、适用前提、失败结果和限制。改动已有概念时更新其原有说明。对外部观察者不可见的维护过程留在仓库内部。提交说明用祈使句概括变更，正文写明主要改动及其目的。[更新日志写作](docs/maintainers/changelog-authoring.md)
