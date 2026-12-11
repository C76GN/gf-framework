# 分支与发布流程

`main` 是默认分支，只接收正式大版本和兼容补丁。`develop` 始终面向下一大版本。两条分支独立演进，通过 PR、最新目标分支检查、`GF repository policy` 和 `GF merge gate` 保护合并。`main` 保持线性历史。

## 日常开发和稳定补丁

| 变更 | 短分支基线 | PR 目标 | 分支示例 |
| --- | --- | --- | --- |
| 新能力、重构、开发线修复 | 最新 `develop` | `develop` | `fix/save-rollback` |
| 稳定版兼容修复 | 当前正式 tag | `main` | `hotfix/12.0.2` |
| 大版本发布 | 最新 `develop`，在发布分支纳入当前 `main` | `main` | `release/13.0.0` |
| 开启下一大版本 | 最新 `develop` | `develop` | `chore/start-14.0.0` |

同一个 bug 影响两条线时，从各自基线分别提 PR 和验证。稳定线按当前正式版的 API、数据及行为契约修复。开发线按下一大版本的设计修复，需要迁移的改动补齐升级说明。补丁发布后，开发线继续使用当前开发版本和 API 基线。

## API 基线

开发线在 `.github/repository-policy.json` 的 `development_api_baseline` 固定本周期的稳定 tag 和完整提交 SHA。`13.0.0-dev.*` 使用 `12.0.0`。开发检查验证 annotated tag 指向配置中的提交，支持该提交位于独立的稳定线，并在整个周期使用同一版本比较。

稳定补丁和大版本候选与当前最新正式版比较。发布 PR 门禁显式选用 `main` 上已发布的基线。例如，在已纳入 `main` 的 `release/13.0.0` 分支上，当前正式版本为 `12.0.1` 时执行：

```powershell
python tools/gf_maintenance.py api-baseline-diff --version 13.0.0 --base-tag 12.0.1 --enforce-version --json
```

仅当能证实基线误报，或历史接口已明确排除在稳定契约之外时，才可在 `check` 或 `release-status` 中使用 `--allow-breaking-api`，并在更新日志或发行说明中记录证据。真正破坏稳定契约的变更需要提升主版本，兼容新增至少提升次版本。迁移说明仍按门禁要求提供。

## 提升大版本

1. 从最新 `develop` 创建内部 `release/<version>` 分支。在该短分支合并当前 `main`，使候选包含两条分支的最新提交。逐项复核稳定线独有的补丁，确认新版本中的实现或写明有意的迁移变化。
2. 完成正式版本元数据、升级说明和候选分支的 Full 检查。最后一次 Ready Full 前暂停两条线的其他合并，并取消可能触发的自动合并。合并前重新核对候选包含两条分支的最新提交。任一基线前移时更新候选并重新验证。
3. 通过 PR squash 合入 `main`。在该提交上等待 Full CI、构建并验证发行物，再推送不带 `v` 的 annotated tag。核对 GitHub Release 与 tag。
4. 正式发布完成后，从最新 `develop` 提交 `chore/start-<下一大版本>` PR。将开发版本推进到 `<下一大版本>-dev.0`，用唯一的 `[未发布]` 段开启 changelog，并把 `development_api_baseline` 改为实际发布的 tag 和完整提交 SHA。通过该 PR 落地新周期元数据后恢复日常合并。

## 发行物验收

稳定补丁与大版本都在最终 `main` 提交的干净工作树验收。先确认该提交的 Full CI 已通过。Windows x64 构建机需要匹配的 Godot 导出模板，并在 `build/native-delivery` 备齐同一提交的原生包与验收报告。[原生构建与验收](../../native/gf_native/README.md)

依次运行以下命令，每步成功后再继续。一次构建产生整套发行物，后续检查使用同一份清单。候选提交变动后重新构建和验收。

```powershell
$version = Read-Host '输入本次正式版本号'
$manifest = "build/release/gf-release-artifacts-$version.json"
python tools/build_gf_release_artifacts.py --version $version --output-dir build/release
python tools/gf_maintenance.py check --suite release --artifact-manifest $manifest --json
python tools/build_gf_release_artifacts.py --version $version --manifest $manifest --validate-only
```

提交、打标签、推送及发布各自需要维护者明确授权。推送带注解的正式标签后，执行 `git ls-remote --tags origin "refs/tags/$version" "refs/tags/$version^{}"`。确认带 `^{}` 的行指向通过验收的完整提交 SHA，再核对 GitHub Release 的附件与清单。

## 发布失败后的恢复

- 打 tag 前发现候选问题，从当前 `main` 开 `release/<当前候选版本>` 修复 PR，重新运行 Full 和发行物预检。
- 发布工作流遇到临时设施故障时，在同一 tag 重试。
- tag 已推送且 GitHub Release 尚未正式发布时，如需修源码，通过 `release/<下一补丁号>` 修正。将未正式发布的 tag 和完整提交 SHA 记录到 `abandoned_release_tags`，继续以上一个正式版为发布比较基线。大版本开发周期切换使用最终成功发布的 tag。

## 分支保护审计

运行 `python tools/gf_repository_policy.py protection --include-develop --json` 核对两条分支。写入保护前，先确认检查绑定 GitHub Actions App `15368`，再取得维护者对 `--apply` 的明确授权。发生部分写入时，通过 `completed_mutations` 核对已完成的步骤。

单维护者阶段，PR 所需批准数为 0。第二名能够独立审阅变更的维护者加入时，将 `.github/repository-policy.json` 的 `branch_protection.required_approving_review_count` 调为 1，经授权后同步远端保护。
