# GF Testing 与安装校验

[ADR-0008](../adr/0008-independent-testing.md) 说明测试工具的发行边界和切换条件。[ADR-0003](../adr/0003-validation-authority.md) 说明一次测试结果如何用于仓库验证。

## 测试工具的交付与对照

在仓库根目录运行以下命令。设置 GF_GODOT_EXECUTABLE 或传入 --godot 选择真实引擎。独立工具使用自己的版本及变更记录，归档输出到 build/gf-testing。

```sh
python tools/build_gf_testing.py
python tools/check_gf_testing.py --with-gf
python tests/gf_core/tools/test_gf_verify_install.py
```

[独立包使用说明](../../tools/gf_testing/README.md)包含安装、筛选、进程隔离和策略示例。故障验证从新建目录解开实物，清除对仓库 Python 路径的继承，先跑空白工程和故障样例，再对照五个真实套件，覆盖 JSON 读取、执行通道诊断、摘要目录、列表绑定和缓动创建。随后注入断言失败和遗漏释放，要求两者都被检出。此检查已加入 framework-integration 和 full，检查名为 gf_testing_acceptance。保留证据可增加 `--keep build/testing-audit`，每轮使用新目录。所有生产测试入口都需要 Python 监督并调用 Godot。故障工程只能在隔离目录运行。

现有 GUT 仍按 tests/gf_core/gut_shard_manifest.json 负责全部已登记脚本。对照程序只改临时副本，替换基类，并在缓动套件中复现 GUT 前置钩子的 zh_CN 语言设置。逐例比较项目相对路径、方法名、结果和断言数。原始测试保持一份。GF 自身验证继续用 gf_maintenance.py。部署新宿主前要复测控制样例并确认导入、进程回收、崩溃、输出上限和诊断策略。仅对照了部分套件时，禁止把新工具作为整个仓库的放行依据。

共享清理器的 `cleanup().ok` 决定所有已启用检查的结果。GUT 适配器的 `assert_clean()` 直接断言该值，失败时显示完整报告，并单独检查 GUT 记录的孤儿节点。调用 `observe_scene_changes()` 启用新增节点检测，传入 `true` 还会核对已有节点的实例和父子关系。独立发行包按套件配置 `preserve_scene_structure`。验收会在私有参考工程中实际运行一条故意遗留节点的 GUT 用例和一条已清理的对照用例，核对进程退出码和 JUnit 逐例结论。

默认关闭 GUT 编辑器面板，避免导入时由插件发起在线更新查询。命令行 GUT 仍可直接执行。需要面板时在 Godot 的「项目设置 → 插件」中启用 GUT。仅为本地操作，请勿随提交更改默认插件列表。

## 只读核对一个组件

把 tools/gf_verify_install.py 放在受检项目外。每个组件一份清单。可选 gf、gf_native、gf_testing、gf_testing_host、gf_testing_framework 和 gut。下面的命令使用已经通过独立渠道确认的发行 SHA-256。归档摘要可从可信发行清单中按角色和归档名读取。在独立目录保存标准输出。校验器本身不下载也不写项目。

```sh
python gf_verify_install.py inventory --component gf --archive gf.zip --sha256 <sha256> > gf.lock.json
python gf_verify_install.py verify --lock gf.lock.json --project game --archive gf.zip --sha256 <sha256> --require-source
python gf_verify_install.py verify --lock gf.lock.json --project game
```

GF Testing 需要核验两处安装。用同一份可信归档和相同 SHA-256 生成两份清单。将宿主解压在独立目录，例如 testing-host，游戏内安装 addons/gf_testing。两次核验均通过才能确认这一对安装。报告中的 python_host_only 覆盖 Python 包及其监督模块，godot_addon_only 只覆盖游戏中的插件。可选的 gf_testing_framework 另用它自身的归档和摘要核验。

```sh
python gf_verify_install.py inventory --component gf_testing_host --archive testing.zip --sha256 <sha256> > host.lock.json
python gf_verify_install.py inventory --component gf_testing --archive testing.zip --sha256 <sha256> > plugin.lock.json
python gf_verify_install.py verify --lock host.lock.json --project testing-host --archive testing.zip --sha256 <sha256> --require-source
python gf_verify_install.py verify --lock plugin.lock.json --project game --archive testing.zip --sha256 <sha256> --require-source
```

宿主必须使用专用解包目录。磁盘、Git 索引、固定提交和 ZIP 使用相同的 Python 文件范围。除发行清单中的文件外，目录内任何层级的 `.py`、`.pyw`、`.pyc`、`.pyd`、`.so` 都会导致核验失败，包括常规包的 `__init__`、带平台标记的扩展模块，以及命名空间目录中的模块。即使归档摘要正确，额外的 `argparse/__init__.py` 也可能改变真实导入结果。遇到此类差异，请检查 `worktree.differences` 和 `index.differences`，然后在干净目录中重新解包。

宿主包和发行模块同名目录保留给发行内容。其他目录可以存放普通数据，单独的命名空间目录无需删除。工具忽略 `__pycache__` 中带解释器标记的缓存字节码。它不执行被检查的代码，也不核验安装根之外的搜索路径。`source = verified` 只确认清单与可信来源相符，部署时仍应在目标环境启动宿主验证。

使用与安装目录布局相同的固定 Git 树时，把两处归档参数换为 `--repo /path/to/gf --commit <完整提交号>`。工具读提交中的 blob，忽略来源仓库工作目录。清单以安装根下的原始相对路径、文件类型、长度、文件模式和 SHA-256 为准。换行按字节比较，安装时请控制检出策略。归档含路径穿越、大小写碰撞、设备名或链接时拒绝。受信的发行归档摘要和 Git 记录不可由被检查的项目自证。

| 输出 | 用途 |
| --- | --- |
| worktree | 实际文件与清单的差异，含未跟踪文件 |
| index | 下次提交将带入的 blob 与清单差异。无 Git 时为 null |
| unstaged | 实际文件相对于索引的偏差 |
| mode_unverified | 系统或来源无法复核的执行位。需要执行位保证的项目必须另行拒绝 |
| source | verified 已从独立锚点复建清单，unverified 只验证本地内容，mismatch 代表来源不符 |

退出码 0 表示所选检查通过，1 表示差异或缺少要求的来源，2 表示输入或读取失败。项目决定采用的组件、渠道、允许的平台及目标版本。仅可在稳定可信的本地目录执行。工具对压缩包和内容设置数量与字节上限，未承诺在恶意进程不断交换父目录时仍能取得一致快照。
