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

## 测试质量验收

评审从用户可以复现的损失出发。测试、断言和覆盖率的数量可用于找空白，不能代替行为验收。每次变更按受影响的契约选证据。小改动可以共用一条可复跑的对照记录。

### 优先级和证据

| 优先级 | 先查的风险 | 合适的独立判据 |
| --- | --- | --- |
| 最高 | 错误交付、存档损坏、越界字段、事务失败 | 真实旧文件摘要、失败后重新打开、冷读内容和未授权字段缺席。对每个可失败的提交点注入一次故障 |
| 高 | 输入捕获、跨帧回调、网络重试、所有权转移 | 真实投递与对外动作、历史、信号。用独立状态机生成序列并在每一步检查归属、取消和终态次数 |
| 中 | 队列、效果、音频、界面、资源生命周期 | 观察顺序、剩余对象、迟到回调和最终状态。单独筛选时仍能检查前置契约 |
| 按影响提升 | 维护工具、文档、平台和发行流程 | 真实命令、导入或协议样本。能错误放行发布或静默跳过平台验证的缺陷按最高优先级处理 |

1. 在 PR 写明调用者、可观察结果、一个会违反它的具体故障和验证命令。先用历史坏版本或只改变一处行为的隔离副本跑同一用例，再跑正确实现。若旧接口无法直接重放，记录等价的故障注入位置和局限。仅编译失败、超时、脚本异常、意外警告、生命周期失败、没有选中用例都不能计作检出。
2. 期望值来自业务约束、预先给定样本或独立模型。产品的编码器、比较器和复制函数不能同时充当唯一判据。Mock 只控制时钟、设备、外部服务或失败时机。跨进程、磁盘、引擎分派等交接至少保留一条真实集成路径。内部数据结构仅在验证明确的算法成本或实现约束时单独检查。
3. 数据驱动逻辑换序、换表示、换引用关系和边界值，比较应保持不变的结果。异步流程组合多来源、重入、取消、释放、重试和迟到事件。随机序列要固定并输出种子、失败步骤和可独立重放的最短已知输入。真实设备和模拟环境分别报告。
4. 在第一处副作用前记录现场。用清理钩子或 finally 恢复输入选项、单例、环境、连接、临时文件。核对恢复结果，必要时按原顺序、逆序和单测独跑。条件不具备时报告跳过及所需平台，不能用恒真断言代替跳过。需要公共契约的场景应在缺失时自行失败。
5. 合并或删除重复用例前，列出各自独立命中的故障、边界、平台、筛选入口与诊断。相同基线、工具链和参数下，对照原组与候选组的正常耗时、夹具维护点和逐故障结果。失去任何独立检出能力或证据不足时保留原用例，优先只抽取搭建逻辑。性能结论需要重复样本与环境说明。
6. 故障注入在可清理的工程副本中运行，记录版本、注入内容和实际失败断言。回滚后复跑正常组。新变体若暴露同类问题，沿实际调用链检查共用入口、阶段边界和等价写法。

### 自动检查与人工复核

`test_quality` 通过验证目录进入 Draft quick、Ready 的 framework-static、完整与发布套件。它复用 `tests/gf_core` 声明清单，拒绝同一文件内重复的测试标识。在该目录的 `test_*.gd` 和 `test*.py` 中检查可确定的字面量成功断言和简单空测试体，包括辅助函数内的断言。Python 类方法按 unittest 的默认前缀 test 识别，模块函数沿用 test_，不导入业务代码或执行动态发现。GDScript 使用清单中的完整方法名，内部类的同名方法单独核算。只含 `pass` 的方法无论是否换行、采用 LF 或 CRLF，都按空测试体处理。注释、示例字符串、动态条件和辅助函数转发不按缺少断言处理。Python 同一模块重复定义测试类也会报错，即使新旧方法名不同。

静态快检只识别可确认的声明，包括直接脚本路径、常见的 preload 别名及文件内继承。实际执行以 GUT 的收集器为准。仓库 CLI 通过运行后钩子核对本次选中的脚本、内部类和方法。漏跑或执行后缺少断言会使进程失败，日志给出具体方法。显式 pending、按平台跳过的脚本和筛选范围外的方法不计为漏跑。生命周期冒烟测试用同一份继承夹具验证无断言和按方法筛选两种结果。草稿静态快检不启动完整 GUT，涉及动态发现时还要跑相应的 GUT 套件。

在相同选择范围内，普通运行和分片观测复用同一次收集结果和判据。同一脚本、内部套件与方法在收集器中出现多次时，两个模式都拒绝并报告身份和次数。遇到继承覆盖，请把复用逻辑移至不以 `test_` 开头的辅助方法。仅继承一次或不同套件各自使用同一方法名均允许。

参数化方法按方法判定。全部参数没有断言时拒绝。仅部分调用缺断言时保留 GUT 的 `Risky` 提示，方法通过不保证每个参数都有断言。需要逐项证明的业务应对每个输入核对结果。观测报告缺失、计时失败等证据问题单独报告。

使用 `python tools/gf_gut_lifecycle_smoke.py` 复验继承、筛选、重复收集和参数化。新增高风险回归时，在[架构原则](architecture-principles.md#同类问题复发时)所述业务边界记录失败和合法对照。用给定种子重放状态序列时，保留最短已知失败前缀。涉及磁盘、进程或引擎转换的保证，至少一次从最终消费者读回验证。

```sh
python tools/gf_test_quality.py --base origin/develop
python tools/gf_test_quality.py --all
python tools/gf_maintenance.py check --suite quick --failed-only
```

仅 PR 自动读取事件中的基线提交，按增量检查。develop 推送、标签发布、手动交付与本地运行默认检查全库，等同 `--all`。仅检查未提交修改时可显式传 `--base HEAD`。静态 GUT 测试、带分组括号的布尔字面量、Python 的 `expr=` 关键字参数均纳入检查。增量检查中的旧问题按文件、函数、规则和出现次数逐项抵扣，修复后再引入会被下一份 PR 拦截。此机制只处理明确的静态模式。功能重复、过度替身、共同盲区、平台缺失及状态污染仍需行为证据。保留 GUT 生命周期、脚本异常、警告和各平台既有门禁。
