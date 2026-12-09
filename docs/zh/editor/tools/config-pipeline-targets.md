# 配置目标与变更管理

[Config Pipeline](config-pipeline.md) 的目标隔离、身份登记与提交校验。

## 消费目标与字段边界

各目标的数据库和访问器路径共用写入器的 URI 规范化，并按忽略大小写的可移植身份检查冲突。首尾空白、点段或大小写别名不能形成独立产物；本次显式路径覆盖也不能占用其他目标或另一种产物的路径。

Profile 的 `consumer_targets` 最多容纳 64 个 `GFConfigPipelineConsumerTarget`。每个目标声明唯一 `target_id`、根表 `root_tables`、每表可见字段 `visible_fields`，以及数据库和可选访问器的输出路径。构建单个目标可使用 `--target` 或 `default_consumer_target`。新编译默认选中全部声明目标，`--targets` 可指定子集。预览或发布已有候选时，省略目标会沿用候选的目标集合。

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

## 稳定 ID 登记

`GFConfigStableIDRegistry` 维护项目声明的身份与数字 ID 映射及删除墓碑。登记源属于项目；
流水线先验收封闭记录和唯一性，再将新登记与产物一起提交。读取、预览和差异比较不分配 ID。

需要数字 ID 稳定性的表可选用 `stable_id_registry_path` 与 `stable_id_bindings`：

```gdscript
profile.stable_id_registry_path = "res://config/ids.json"
profile.stable_id_bindings = {
    "items": {"symbol_field": "symbol", "id_field": "id"},
}
```

作者记录明确提供符号和1至2147483647的整数 ID；GF 不自动分配 ID，也不修改表格。表名形成独立登记命名空间。登记使用完整作者数据，不受当前消费目标隐藏 `symbol` 或其他表的影响；未启用登记的表仍可使用字符串等 ID。

`build`、`inspect`、`diff` 和预览均只读。编译可以保存带待登记项的候选。批次发布遇到新增、退役或恢复的身份，需要 `--operation publish --register-ids` 才会连同产物一起生效。`--register-ids` 只接受裸开关。`--register-ids=false`、`--register-ids=true` 和空赋值均会在执行发布前返回参数错误。直接导出使用 `--operation register-ids --target client` 将登记簿和该目标文件放在同一个文件事务中。

登记路径由输出路径策略规范化。首次实际登记或带登记簿的批次发布在原路径旁建立 `<登记文件>.gf-id-owner/owner.json`，固定唯一写入方。直接登记先建立归属时，批次读取该登记簿，新增或退役身份先用直接登记操作确认。批次先建立归属时，直接导出读取该目录的已发布登记历史，身份变更由该目录的 `publish --register-ids` 确认。两种方式都能交付已登记的数据。变更目标数量或顺序会沿用原归属。

归属记录只指定写入位置，生效的 ID 由登记簿或发布目录记录。提交受到中断时归属记录可能已建立。备份或搬迁登记域时一并保留归属记录、权威登记簿及其退役记录；批次登记还要保留发布目录。如需切换写入方，先暂停制作写入，将权威登记簿的完整活动及退役记录复制到新的登记路径，由新的登记方首次确认后再切换各 Profile。

删除产生历史占号记录：原 ID 不能交给其他符号，已登记符号也不能改号。临时停止售卖时，可以保留作者行，用项目自己的可用状态控制业务；确实移除作者行后需要让原身份回归时，必须显式声明恢复。

### 对账范围

`stable_id_scope_tables` 默认是空数组，保留**整簿全量对账**：登记簿中没有出现在本次绑定作者数据里的活动符号都会退役，遗漏整张表也一样。多个模块不能在这个默认模式下分别构建后轮流覆盖同一登记簿。

共用登记簿时，明确列出本次负责的表：

```gdscript
profile.stable_id_scope_tables = ["items"]
profile.stable_id_bindings = {
    "items": {"symbol_field": "symbol", "id_field": "id"},
}
```

非空范围必须与 `stable_id_bindings` 的表集合完全一致：该范围内仍按完整作者表对账，没出现的符号退役；范围外历史表保持不变。不能靠漏写某个范围内的表来表示删除。整张表退役时，绑定一张保留 schema、没有数据行的作者表；直接使用 Registry 时显式传入 `{"items": {}}`，同时给出 `scope_tables: ["items"]`。

### 恢复原身份

```gdscript
profile.stable_id_restorations = {
    "items": {"potion": "1"},
}
```

这明确表示“恢复历史上的 `items/potion/1`”，不是把 `1` 分给新内容。作者表必须重新提供 `symbol = "potion"` 和整数 `id = 1`；恢复声明中的 ID 则采用登记簿同样的**规范十进制字符串**。`"01"`、`"+1"`、`"1.0"`、数字 `1`、其他符号或不同 ID 都不能作为恢复声明。字符串形式也避免工作台 JSON 编辑把 ID 变成浮点数。

成功预览列出 `kind = "restore"`。批次工作台选择 **登记 ID 并发布** 才会切换当前版本。重复保留同一恢复声明时，已经活动的原身份不会再次产生登记变化。之后删除该作者行前，应移除相应恢复声明。

直接调用 `GFConfigStableIDRegistry.preview(assignments, options)` 或 `with_assignments(assignments, options)` 时，`assignments` 的 ID 严格为整数，`options.restorations` 的 ID 严格为上述字符串。`options.scope_tables` 省略或为空都保留整簿语义。预览失败返回 `success = false` 且没有部分变化。日志和 CLI 可读取 `error` 原文。改号等带词条的错误同时返回 `error_diagnostic`，工作台用其中的词条和参数按当前语言显示原因。构造失败返回 `null`，原登记簿不变。

范围和恢复声明属于保存的 Profile，工作台、CLI 与 Runner 使用同一份配置；它们进入预览输入摘要和构建指纹。修改任一声明后，旧 `expected_input_digest` 不能用于提交，须重新预览。`to_record()` / `from_record()` 只负责记录导入导出，不替代带历史校验的恢复流程。

登记簿由项目纳入版本管理，不能通过删文件“重置”历史。JSON 中 ID 保存为规范十进制文本，读取时严格验证。上限为4096个表命名空间、65536个历史条目及8MiB；活动与退役项都计入预算。恢复不分配新 ID、不释放旧占号，也不提供符号重命名或跨内容复用。

## 差异预览与提交新鲜度

工作台填写 **差异基线 Profile** 后点击 **比较作者变化**。CLI 使用 `--operation diff --baseline-profile res://baseline/build.tres`；基线可来自项目保存的旧版作者文件或独立版本检出。两边均通过同一 GDScript 构建链，适用于 CSV、JSON、ConfigFile 和 XLSX 来源，不依赖导出文件格式。缺失基线明确失败，不伪装成“没有变化”。

报告列出 schema 变化、按稳定 ID 的记录增删、修改字段名和两代引用声明的保守影响闭包，不输出原始业务值。记录顺序变化不会被当作身份变化；没有唯一稳定 ID 或无法完整摘要的值显示 `unknown`。受影响目标是保守上界，不能代替项目业务判断。超出共享工作预算时整次比较失败，不交付部分成功报告。

成功差异报告的 `input_capture.digest`，以及预览导出报告中 `build_result.input_capture.digest`，可传给正式导出的 `--expected-input-digest`。工作台在成功只读操作后自动保留凭据；外部来源、Profile 依赖或登记簿变化后，必须重新预览。CLI 不传该参数时表示构建并提交当前输入，不代表批准过某次旧预览。

输入凭据完整编码内存声明，保留值类型且不因字典插入顺序改变；不会采用诊断报告的集合截断结果。每次声明摘要限制为深度 64、65536 个值和 4 MiB 规范编码字节；超限或包含无法编码的对象等值时，`capture_inputs()` 返回失败与空 `digest`，不能用于批准导出。更新到这一实现后，已有预览凭据需要重新生成。

单目标直接导出在构建前、文件事务前和事务完成前复核作者输入，登记簿自己的写入单独匹配候选摘要。输入变化导致拒绝或整批回滚。文件事务沿用现有工作区独占写入前提，不提供跨进程数据库锁；项目构建与外部编辑应避免同时写同一登记簿或产物。校验、摘要和差异处理是有预算的同步制作期操作，不承诺帧耗时。


## 固定一个发布批次

调用批次入口即可通过同一份发布目录选择完整批次或子集。省略 `release_root` 时，框架从已加载 Profile 的资源路径或项目分配的稳定 `profile_id` 推导默认根。内存中的 Profile 若两者都没有，编译、预览和发布均会在写文件前返回 `release_identity_required`。直接导出和直接登记 ID 可继续使用匿名 Profile。根目录可选 `user://config-releases` 或项目的 `res://.godot/config-releases`。制作端提交需要 Python 3，可用 `GF_PYTHON` 指定解释器。游戏和分发工具通过 `GFConfigRelease` 读取已发布文件。

| 动作 | 产物与对当前版本的影响 |
| --- | --- |
| `--operation compile` | 从一份作者 IR 生成并校验所选目标，返回候选的 `manifest.batch_id` 和目录。当前版本保持原样。 |
| `--operation preview` | 在临时目录生成实际格式的产物并比较，完成后回收临时文件。也可预览已编译的候选。 |
| `--operation publish` | 重新编译当前输入，或用 `--candidate-batch <id>` 发布指定候选的原有字节。输入、目标、警告门禁、登记历史、产物摘要及发布基线须通过校验，随后原子切换当前版本。 |
| `--operation publish --register-ids` | 在同一次显式发布中批准待生效的稳定 ID 登记、退役或恢复。 |

对应脚本入口为 `GFConfigPipeline.compile_release()`、`preview_release()`、`publish_release()`。`export_profile()` 和 CLI `export --target client` 始终把所选目标写到声明路径，`export --dry-run` 预检本次文件写入。增删备用目标不会改变交付方式。工作台分别提供直接导出、编译、批次预览和发布按钮。工作台目标框留空表示当前 Profile 的全部目标。只有目标集合一致时才会复用刚编译的候选。从子集改为留空后会发布完整集合。可以保存候选并在之后经过审核再发布。

候选 ID 指向完成编译时的目标、选项和产物。已有候选的 `target` 或 `targets` 是可选断言，集合不同会返回 `candidate_targets_mismatch`。候选模式可设置严格警告门禁、登记授权、预期输入和发布基线。传入 `version`、`save_options`、编译预算或未知参数会返回 `candidate_option_not_allowed` 并指出参数名。候选清单保存原编译阶段的实现路径、版本和内容摘要，以及各目标的选项摘要。终端报告保留 `compiler_sha256` 和完整清单的位置。项目更换编译阶段后，如需采用新规则，须重新编译并审核新候选。

例如，只编译了 `client` 的候选可通过 `publish_release(profile, {"candidate_batch": id})` 发布。读者使用 `GFConfigRelease.pin(current, ["client"])` 固定该批。若从未发布过完整批次，`pin(current)` 仍返回 `null`。

每个目标使用自己的字段授权和输出格式。目标的 `output_format` 留空会继承 Profile 保存设置，`auto` 按目的路径扩展名推断。显式 `json` 可写到 `.txt` 等分发路径，资源写出器可保存 `Rect2` 等 Godot 类型。只有投影到某个 JSON 目标的值超出该写出器的值域时，该目标才会失败。批次清单记录输入摘要、目标产物及各自的 SHA-256。作者表格的历史由项目在 Git 或表格对比工具中维护。

发布差异按目标比较候选数据库、访问器和分发路径。每个目标的基线都是它最近一次成功发布的产物，即使那次只发布了一个子集。报告给出 `baseline_batch` 和比较精度。首次发布显示 `no_baseline`，读取失败或比较预算耗尽显示 `unavailable`，此时 `change_count` 为空。行身份唯一时可列出具体字段变化。合法重复 ID 的表使用表级变化，只有字节差异能确认时报告产物级变化。后台命令保留精确计数、批次身份和发布状态，界面明细最多展示 64 条。

`current.json` 在同一次替换中记录完整批次、各子集、各目标最近发布以及该发布根内的稳定 ID 历史。目标顺序不影响子集身份。发布子集可更新该目标的下次比较基线，读取完整批次的游戏仍能固定此前的整批。任一目标未通过门禁或候选过期会在切换前拒绝。

候选清单与发布目录使用同一套运行时元数据预算。每个文件最多 1 MiB、131072 个节点和 64 层容器，每个键或字符串最多 1048576 个 Unicode 码点。键、容器和标量各算一个节点。提交程序在替换 `current.json` 前检查新目录实际编码后的字节和结构，超限即拒绝，上一批仍可读取。

`publication_status` 区分 `committed`、`not_committed` 和 `unknown`。提交子进程失去确认时，框架会核对当前目标组中的批次 ID 和清单 SHA-256。匹配时仍报告已发布；后续批次已经覆盖指针时，结果可能保持未知，此时 `published` 为 `null`。API、CLI 和工作台保留尝试的批次、候选路径、摘要和子进程退出码，供项目协调核实。框架不会自动重试或回滚。

```gdscript
var release := GFConfigRelease.pin("user://config-releases/current.json")
if release == null:
    return ERR_FILE_CORRUPT
var asset := release.read_artifact(&"client", &"database")
if not asset.ok:
    return ERR_FILE_CANT_READ
print(release.get_identity().batch_id)
```

已发布的子集可用 `GFConfigRelease.pin(path, ["client", "server"])` 固定。分发工具按每个目标凭据中的 `destination` 写入已验证的字节。默认目标和命名目标遵守相同的交付路径规则。命名目标的访问器路径为空时不生成访问器，也不继承 Profile 的默认访问器。数据库与访问器的最终 URI 会在暂存前规范化，同一批次内不能重复占用同一文件，也不能把一个产物当成另一个产物的父目录。预览或发布已编译的候选时也会检查这些凭据，拒绝候选不会切换当前批次。调用方固定的旧批次在切换后仍可读取。回收时应保留当前目录引用、待审核的候选和仍有读者持有的批次。V2 目录与本次开发期间的 V1 清单格式不同，读取旧制作目录会明确报错。


### XLSX 读取器的来源

给 `GFConfigPipelineLayoutStage.new(reader_script)` 注入文件脚本时，编译清单在 Layout 阶段的 `implementation_dependencies` 中记录实际读取器的路径和文件 SHA-256。未注入时仍按需使用已安装的归档扩展。相同 XLSX 可以生成完全相同的数据库字节，同时保留不同的编译指纹。

内嵌脚本记录宿主文件和子资源标识。有源码的内存脚本使用源码 SHA-256 作为 `implementation_variant`，不写临时脚本。若读取器既没有可定位的文件或子资源，也没有可读取的源码，它仍可用于直接导表；需要编译指纹的操作会明确报告依赖不可用。
