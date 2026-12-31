# 更新日志 (Changelog)

## [未发布]

**版本概述**：GF Framework 13.0.0 的最低引擎版本为 Godot 4.8。新增可选并发通知，并降低了稳定画布和战术地图反复进行空间查询的固定开销。

### 🚀 新增特性 (Added)

- 普通 `@export_file` 字段交由 Godot 编辑。需要限制字符串地址对应的资源类型时，请使用 [GF 专用路径提示](editor/editor-extensions.md)。控件仅核验地址、UID 和类型，正文可加载性请通过引擎加载测试确认。
- [画布输入](standard/input-flow/spatial-canvas-2d.md)明确了上游同步接管时消费旧松手或延迟投递下一次按下的责任。
- [GF Starter 与模块创建器](editor/tools/project-bootstrap.md)提供可独立导入的空白工程压缩包。默认空场景启动，计数器可单独试运行。首次编辑器导入为每个副本设置独立存档目录。已有项目可查看接入示例，为选定的模块目录添加 `entry.gd` 或 Model、System、Command 脚本。角色子目录按需创建。工具不再从宿主生成整份工程。发行制品清单升级到 v7，加入 `starter` 角色。
- [命令序列回滚](standard/input-flow/command-sequence/failure-cancel.md)在 `run()` 开始时读取失败策略，运行中的修改下次生效。须在启动前开启回滚以保留每次执行的撤销依据。可撤销步骤在公开完成通知前固定结果和撤销依据，监听器可以复用原结果字典。补偿次数只统计实际调用的 `undo()`，未就绪时另报错误。完成凭证确认的步骤保留终态，同帧取消只会阻止后续启动或取消仍在执行的步骤。
- [配置表导入](editor/tools/config-pipeline-layout.md#xlsx-sheet-identity)按包关系、工作表身份、坐标与单元格类型严格校验 XLSX。只支持 UTF-8 的严格路径会拒绝有损解码、缓存错误、单元格直属的非空白文本、结构损坏的内联或共享字符串、缺失的共享字符串索引及无效关系，并保留旧产物。导表布尔列支持 y/n 和 on/off，严格导表仅接受数值 0 与 1。普通导表沿用 Schema 的转换失败策略和原生数值规则。XLSX 布尔列按单元格来源区分十进制的 0、1 与文本，特殊字段、映射键和值各取自身来源，同值续行也会逐格校验。类型表头重命名时同步更新结构化来源路径，保留原始格类型和坐标。仅含工作表片段的旧文件需要重新导出为完整 XLSX，普通导入也需迁移。两种模式均要求内容类型清单与部件用途匹配。
- 为 [GFVersionedDataStore](standard/foundation/data-validation/formula-variant/versioned-snapshots.md#record-layouts) 补充可复跑的批量写入、单行替换、旧版回读和分步回收对照。
- [整数点行号索引](standard/input-flow/spatial-query.md#point-grid) `GFPointGridIndex2D` 支持整数坐标列同步重建、闭区间候选计数和复用输出缓冲。
- [Model 图快照](kernel/architecture/snapshots-infrastructure.md#model-frame-budget)仅在同内容的独立容器较多时分块查找，减少大量小组的内存和清理开销。读档准备时复用已识别的引用关系来隔离目标与回滚数据，保留共享引用、类型约束和提交前核验。
- [架构快照](kernel/architecture/snapshots-infrastructure.md)支持单独配置每个 Model 的容量。异步捕获默认要求有界的 `get_snapshot_source()` 视图，普通序列化请显式允许阻塞。单个 Model 内的投影和身份比较可让帧，值树恢复保留实际容器类型并在失败后复核借出的引用。内置库存、槽位库存和关卡进度均支持有预算的捕获。每个派生脚本都须显式声明分帧视图。值树回滚复核借出的根字典。整次预算不足以继续时立即释放历史写锁。全局异步保存可选择分帧复制和投影历史，遇到来源变化时按配置重试。自定义历史服务须迁移到 `validate_full_history(data, command_builder)`，按实际解码结果预检构建器。
- 撤销命令可在制作预览前调用 `GFUndoableCommand.check_snapshot()` 检查快照预算。备好差量或逆操作后，可通过 [`mark_custom_undo_ready()`](standard/input-flow/command-sequence/undo-history.md#custom-undo) 接管撤销并终止未完成的捕获。历史与命令序列共用实例准入。异步可撤销命令须迁移到 [Completion.finish()](kernel/messaging/command-history/async-constraints.md#result-hooks)，在通知前固定结果与撤销依据。取消导入在通知空闲前释放候选。重做隔离注入期间的独立捕获，历史导入拒绝跨条目改写已交付的撤销依据。
- 新增[项目回归与诊断](overview/best-practices/project-checks.md)工具和[设置与改键示例](overview/best-practices/settings-panel.md)。项目可复核 GUT 结果、文件覆盖、固定版本安装及导出包。新增按操作标记的帧时间轴、日志快照、后台空闲查询、键盘避让、历史按钮绑定、JSON Schema 导出、几何查询和确定性弱网投递计划。
- [配置管线](editor/tools/config-pipeline.md)检查 XLSX 命名空间和工作表关系，支持按生成脚本行号批量反查输入声明。[页面对照](editor/tools/ui-review.md)增加视口输入回放、状态路径、焦点和截图差异检查。[资产浏览](editor/tools/asset-browser.md)增加图片导入预览、[文件版本复核](kernel/index.md)与批量撤销。
- 后台 CPU 和 IO 工作可用 `context.get_cancel_token()` 让输入复制和执行预算共享同一次取消。视图在任务清理后仍可读取首次原因和时间。[后台工作](standard/utilities/io/assets-jobs-warmup/background-work.md)
- Storage 单所有者读取支持后台校验和按帧校验。协作模式在校验暂停时允许另一文件的任务轮流推进，同文件仍按顺序执行。当前版本且无需补入默认字段的文档可直接转交。句柄可分别记录原始校验与最终复检耗时。文件格式不变。[校验与计时](standard/utilities/io/storage-snapshot/read-results.md#协作校验与耗时诊断)
- 增加按 Window 共享的观测、离线布局预览与 UI 倍率计算。控件坐标使用所属窗口的实际映射，在输出像素矩形时分别舍入位置与大小。[窗口与布局](standard/utilities/runtime/settings-ui-scene/ui-stack-routing/viewport-text-node-tools/viewport-coordinates.md)
- 增加严格 UTF-8、JSON 字节入口、原始字段集合和顺序检查、PNG 与 JPEG 尺寸探测和内存 PNG 预览。字节游标与文本加载器拒绝会截断文本的零字节。Windows 可信目录支持从工作线程替换单个文件。[文件与字节](kernel/index.md)
- 空间画布按最终候选顺序排序，超出候选预算后才构建有界堆。公开记录继续隔离内部状态。

- 窗口安全区查询分别返回可见矩形和系统手势安全矩形，支持已裁切 Surface、黑边和项目平台采样器。[窗口安全区](standard/utilities/runtime/settings-ui-scene/ui-stack-routing/viewport-text-node-tools/viewport-coordinates.md)
- Data Batch 指南新增派生列计算、脚本回退与整批发布的可运行对照示例。[派生列](extensions/data-batch/index.md)

- 配置工作台创建样例后统一排队扫描资源。后台任务等扫描完成后再启动。预览独立检查当前文件。预览后修改表格，下次导出会校验最新输入。后台导出保留各目标实际生效的预检模式。项目可声明匿名 GDScript 访问器。
- 每次配置导出都先固定所选目标的字段、生成器、选项和输出路径，再重新读表、校验和生成。生成文件与旧文件字节完全相同时保留原文件。批量导出的目标诊断会标明所属目标，后续目标失败时仍可查看之前的警告。
- [全局历史容量](kernel/architecture/snapshots-infrastructure.md#history-capacity)可按架构配置。循环、超限或无效的历史数据会在首次写入 Model 前被拒绝。提交前最后一次取消轮询计入整次和帧预算。独占来源只向首次收回者交还原图。
- 历史回调签名不兼容或调用中断时终止操作并释放锁。全局恢复提前拒绝超容量的目标，独立恢复在结果中报告裁剪数。每次 `step()` 固定入口额度，外部回调返回后重新检查取消、帧额度和总额度，暂停前复核整次期限。
- [历史保存和恢复](kernel/messaging/command-history/persistence.md)统一返回 Result。自定义历史服务也须迁移。保存成功后只持久化 `data`，失败时保留原存档。单栈和双栈可以按帧推进。同步入口必须传入执行预算或显式传 `null` 允许阻塞。四个恢复入口都要向已注册的历史服务取得[独占写入凭证](kernel/architecture/snapshots-infrastructure.md#history-service-migration)，凭证须提供 `commit()`。包含历史时另需预检、私有暂存、候选读回和回滚能力。失败的候选不能获得执行权。含历史的全局恢复只在提交或回滚后同步最终历史，界面用 `is_processing_operation` 观察忙碌状态。独立导入和导出保持原有协议。
- 默认异步保存交付已冻结的命令快照，显式分帧保存复核命令版本。进程内恢复核对单个 Model 和内置历史条目内的容器共享关系，包括 Packed 数组。手工快照与元数据读取恢复按值树复制。最终提交用同一时钟的最后读数裁决两个期限。
- Packed 数组键与其他容器键共用预检规则，折叠后的重复键在写入前定位到具体键。
- 每条历史独立保留已提交的快照。每个活动条目独占命令实例。命令和结果钩子须迁移到带 `HistoryContext` 的签名，撤销、重做和自定义导出通过 `context.get_snapshot()` 读取条目。撤销和重做在业务执行前核对本次撤销方案。历史恢复从首次通知前固定整次预算，在旧命令释放前发布一致的终态。全局恢复在提交前复核实际可见的历史服务。向量和颜色的临时分量字典不参与共享身份查找。全局恢复失败时保留原双栈的命令身份与共享关系，无法核验时报告回滚不完整。
- 捕获独立累计整次额度。重置或重新配置预算不能延长原期限或补充剩余步数，最后一次项目回调触发的违规会阻止发布。
- 撤销历史在内存中按命令隔离复制，保留共享容器与 128 层快照。无法完整复制的条目不会替换原历史。
- 分步快照在暂停前复核当前帧的取消登记，取消后无法通过换帧发布快照或进入撤销历史。
- 撤销快照仍允许容器键，拒绝已合并的键，并在查表前检查键子树的 50 层上限。普通值的深度上限仍为 128。
- 快照提交与框架令牌及后台任务的取消登记同步裁决。更换来源不会撤销当前捕获已收到的取消。纯轮询取消视图仍按检查点生效。历史恢复示例先检查字段和业务形态。
- 配置流水线的编译指纹覆盖提交阶段使用的文件操作脚本，并记录实际注入的 XLSX 读取器。使用不同读取器时，即使导出的数据库完全相同也能区分构建来源。

- 富文本校验与显示共享原模板解析。变量和回调返回的字符串按文字导出，使用 `GFRichTextValue.token()`、`image()` 或 `bbcode()` 插入显式标记、图片或可信的 Godot 样式片段。工作台清空导出目标框会切换为全部目标。ZIP 单次读取预算为零时保留条目供重试。

- 配置导表支持一次生成多个目标。项目维护固定 ID 并负责产物同步和启用。项目可通过 Profile 安装自定义输入、校验、输出与代码生成实现。普通 JSON 文档读取器可用 `exact_integers` 精确保留 int64 整数，并使用显式容器栈解析嵌套数据。配置 JSON 表沿用原有数字语义。CSV 保留物理行宽，多语言模板支持可选反斜杠转义。[多目标导出与项目扩展](editor/tools/config-pipeline-targets.md)
- 空间画布的完整可见集游标会复用已有空间索引，跳过视口外的子树。无索引时按预算线性扫描，首个分页不会触发建树。远坐标微移与双指缩放均发布最终视图。系统平移手势在远坐标下保留半像素步进。[空间画布](standard/input-flow/spatial-canvas-2d.md)
- 新增默认关闭的有界 ZIP 运行时扩展，以及支持 Windows x86-64 工作线程的 PNG 按行缩略图后端。原生入口不可用时，后台任务会在解码前选择普通解码。[归档会话](extensions/archive/index.md)
- 自定义表单控件可提供静默写入方法，缺少该能力时刷新会在改值前返回失败。表单静默刷新保持按钮组互斥，并转发共享 Range 后续的真实用户输入，控制台延迟回收，ENet 支持指定监听地址。同步存储读取和 `last_load_result` 均提供独立的物理失败诊断。补充存储跨进程交接、作者脚本、显式补偿和优先队列恢复示例。

- GF 工作区集中显示工具地图与扩展管理。内置制作工具从场景、资源、视口或分组菜单打开，第三方工具可在 v5 清单中声明相同入口。场景对照支持滚动、查看原图和定位采样文件。[GF 工具地图](editor/tool-map.md)
- 工具诊断随报告携带稳定词条键与原始参数。编辑器切换语言或覆盖译文时会保留诊断中的路径、名称、数值及项目自定义原因。[编辑器语言与文案](editor/editor-localization.md)
- 自定义界面动效统一覆写 `binding_diagnostic()`，成功返回 `{}`，失败返回诊断记录。已有自定义效果的迁移示例见[界面动效](extensions/action-queue/ui-motion.md)。
- 配置工作台按生产者提供的词条和参数翻译规则诊断，项目自由文字逐字显示。上下文入口可识别通过反斜杠续行声明基类的资源脚本。工作区页面省略简称时使用已解析的完整标题。



- 存档槽位支持文件和内存两种后端，共用文档校验与版本迁移。Profile 后端可独立提供异步读写和基于读取版本的恢复。[槽位](extensions/save-graph/serializers-slots.md) · [Profile](extensions/save-graph/save-profile-runtime.md)
- 任务新增 `apply_event(event_id, amount)`，供回放或其他事件源直接提交整数进度。[任务进度](extensions/domain/quest-progress.md)

- GF 编辑器的内置工具、Inspector、工作区和扩展面板提供中英文文案。外部 GF 工具可用 v5 贡献清单分发自己的译文。项目可逐键覆盖，恢复项目设置后会回到 GF 和已启用工具提供的默认文案。[编辑器语言与文案覆盖](editor/editor-localization.md)

- 资源属性编辑器支持字符串枚举和具名整数位标志。资源表可一次为多行勾选或清除指定标志，保留每行的其他位，并可整批撤销。[多选属性编辑](editor/resource-table-editor.md#多选属性编辑)

- Data Batch 可在整数列上按成员位筛行、把命中行稳定地归入最早分组，并按各组配额选择排名靠前的行。支持脚本和可选 GF Native 后端。[数值选行](extensions/data-batch/index.md#numeric-row-selection)

- 通知队列支持按 ID 更新等待或活动通知，保留队列位置、剩余时间和未指定的动作。展示器可订阅 `notification_updated`。[更新同一条通知](standard/utilities/runtime/debug-observability/support-notifications/notifications.md#更新同一条通知)
- `GFJsonDocumentReader` 可读取对象或数组根的普通 JSON，支持独立预算和解码后重名检查。长字符串和数字记录减少重复扫描，失败报告提供稳定的 `error_code`。[读取策略](kernel/index.md#通用内核工具)
- `GFSummaryCatalog` 可按项目提供的字符串键枚举记录，显示已核验、缓存及不可读摘要，区分截断和被替代的刷新。[摘要目录](standard/utilities/io/storage-snapshot/catalog-query.md#summary-catalog)
- 网络后端新增可选的房主单连接关闭接口。ENet 可立即释放指定远端的槽位，连接凭据能防止延迟关闭影响重连后的客户端。[关闭一条远端连接](extensions/network-turnbased/network-transport/backend-session.md#关闭一条远端连接)
- Action Queue 支持组合旧页、新页与局部组件的动效，现有路由可交接旧页，多播放器可显式接管属性。[双页与组件动效](extensions/action-queue/ui-motion.md)
- 新增可单独安装的界面动效素材包，提供原生网格翻片和信号失真材质，每个效果可独立取用和调参。[动效素材库](extensions/action-queue/ui-motion.md#ui-motion-assets)
- GF 新增从场景右键打开的真实页面对照工具，可在多组尺寸、语言和缩放下比较项目保存的场景。[使用指南](editor/tools/ui-review.md)

- 诊断标准库新增 `GFFrameIntervalSeries`，可用流式记录或已采集的微秒列统计分位数、超预算次数和最慢连续窗口。归档导入支持显式切段、漏采诊断，以及最慢完整窗口在原始输入中的首尾行号。[帧间隔统计](standard/utilities/runtime/debug-observability/runtime-telemetry/build-diagnostics/operation-diagnostics.md#frame-interval-series)
- 空间标准库新增 `GFSegmentVisibility2D`，可按多层障碍查询两点间的视线，也可批量计算整份拓扑。GF Native 支持主线程和 Windows x64 工作线程批量加速，结果报告实际执行后端。[整数线段可见性](standard/input-flow/spatial-query.md#segment-visibility-masks)
- Data Batch 新增 `GFDataBatchRowMatch.match_ids()`，可按稳定 ID 对齐两份批次，返回每个当前实体的旧行号。支持任意行序，并可自动使用 GF Native 加速。[对齐两份批次](extensions/data-batch/index.md#stable-id-row-matching)
- 场景组查询新增已保存 GDScript 调用位置，可按组名跳转到脚本行，并单独查看动态组名和接收对象待确认的调用。
- Resource 表格支持按当前可见选择粘贴一列。逐行核对资源与新旧值后，可用一次撤销或重做整批修改。
- GF Native 新增多平台原生补充包，覆盖 Linux x86_64、Android arm64-v8a/x86_64 和 iOS arm64。业务沿用现有高度图、WFC 与 Data Batch 接口。
- 二维 WFC 的熵选格在安装 GF Native 的主线程上支持 Rust 加速，适用于最多 4096 格、128 种瓦片的地图。相同种子保留候选域顺序、步数和矛盾位置。
- 3D 场景摆放新增笔刷模式，按住左键预览多个位置，松手后可一次撤销或重做整笔。
- 二维曲线支持按给定参数保形切分三次 Bézier 段，并在指定距离误差和计算预算下求最近参数。
- 通知队列可配置多个活动名额。每条通知独立计时，结束后按等待优先级补位。项目负责通知的布局和动画。
- 2D 空间画布可从指定视图计算滚轮缩放目标，供项目累积滚轮输入并驱动缩放动画。

### 🐛 Bug 修复 (Fixed)

- [触控控件](standard/input-flow/input-assist/input-devices-touch/index.md)的手动转发遵循节点处理状态。自定义指针钩子只接收已接纳的指针事件和原捕获的后续事件。暂停菜单可通过处理模式显式授权。嵌套画布空闲失焦后仍能接收正常冒泡的新按下。画布在业务子类构造前登记 GUI 事件，滚轮即时缩放与动画使用同一接纳条件。复用触控节点时，每次挂载都恢复输入。

- [空间画布](standard/input-flow/spatial-canvas-2d.md)重新进入场景树并再次初始化时复用原有输入监听。禁用画布输入时释放捕获并停止接纳和消费事件，监听节点仍记录本轮分派的原始指针样本。GUI 回调中取消或替换捕获后，旧事件不再恢复捕获或提交新会话。父控件缩小导致屏幕坐标无法转换时，真实移动仍会撤销长按重放资格，普通松手只移除对应触点，其余触点继续跟踪。没有后续移动的起点重放沿用已有预览，普通松手无法确定终点时不提交。嵌套分派输入事件时，长按释放保留外层事件的最后有效预览和历史坐标。资源路径 Inspector 在外部脚本缺失、无法确认类型时显示待核实，补回脚本后可在原地址重新提交。

- 编辑器在资源文件头不能确认具体类型时，单项和数组均标为待核实，数组单独统计无效项。显式校验结果跨 Inspector 刷新和数组其他行编辑保留，地址、目标类型、UID 解析路径或文件内容变化时重新判断。路径与 UID 都检查磁盘来源，缓存引用无法掩盖文件缺失。外部脚本或其父脚本的内容或 UID 指向与上次核验不一致时，原核验结论失效并显示待核实。检查不会主动重载其他对象持有的脚本。外部脚本文本已更新、已编译的继承关系仍旧时，Inspector 撤销确定结论并显示待核实。
- 画布的系统平移与缩放手势只分派一次，按事件送达时的坐标判断有效性。触控按钮和摇杆按所属 CanvasLayer 换算位置，按下回调里的后续拖动优先。失去可逆坐标变换时拒绝新命中、解除已有捕获并停止输出，恢复后需重新按下。
- 按钮、摇杆、指针和画布按设备与触点共同捕获。自定义触控控件的捕获、匹配与释放接口改传事件。完整流以原始按下匹配设备、按键和修饰键，重发副本不抢先消费。仅转发模拟指针时整段传入 `emulated_only = true`。自定义触控控件请迁移至 `_handle_pointer_input()`。按钮在回调中隐藏或主动释放仍可消费原始事件。画布在首次预览前绑定放置会话，旧手势无法提交回调中新建的会话。切换输入源时已有捕获由原设备结束。画布可调用 `cancel_input_capture()` 主动取消，内部监听不再改动子类输入开关。已接纳的长按重发沿用当前消费策略。长按重发后的陈旧松手沿用最后一次世界坐标预览，包含吸附结果。拖动结束回调可立即开始下一次按压。
- Inspector 资源路径按磁盘类型和显式提交结果显示。文件头无法确认脚本类型时先显示待核实。通用 `Resource` 字段可提交脚本、着色器等资源，按原生类型或专用加载器的结果核验。
- [全屏切换](standard/utilities/runtime/settings-ui-scene/settings-display/display-application.md)按主窗口实际模式判断方向。移动端[长按](standard/input-flow/input-assist/input-buffer-pointer-drag/pointer-activity.md)保留触摸起点和拖动状态，不再重复触发按下。
- 资源路径编辑器在加载前过滤明确不兼容的原生类型，包括 UID 引用。[场景放置](editor/tools/scene-placement.md)的连续表面拾取复用物理查询对象，未命中时清除预览。

- [严格 XLSX 导入](editor/tools/config-pipeline-layout.md#xlsx-sheet-identity)在预检和导出时拒绝根元素外的字符引用和多余的 U+FEFF，报告具体部件并保留已有产物。仅在部件开头识别 UTF-8 BOM。
- [严格 XLSX 导入](editor/tools/config-pipeline-layout.md)在原格拒绝错误值标签、无可读缓存的公式和错误缓存，保留真空白与样式空格的默认值语义。

- [结构化 CSV 与 XLSX](editor/tools/config-pipeline-layout.md)混用字符串键和数组下标时，独立记录保留各自字段，同一记录的容器冲突会阻止导出。集合路径支持 `Array[String]`，创建数组集合时的冲突会定位到首个有值的成员格。
- [架构读档](kernel/architecture/snapshots-infrastructure.md#model-only-timeline)分帧准备并在同一帧整体提交。自定义 Model 的变更通知请使用 `notify_after_restore()`，或监听 `snapshot_restored`。同域执行与恢复互斥。
- [仅恢复 Model](kernel/architecture/snapshots-infrastructure.md#model-only-timeline) 时，若目标与本级非空撤销或重做历史冲突，默认在写入前拒绝。可显式传入 `start_new_timeline = true` 让 Model 与空双栈一起提交。自定义本级历史凭证须报告 `has_entries()`，切换非空历史还须支持暂存空栈与检查点。

- [命令执行](kernel/messaging/command-history/index.md)在直接发送、历史和序列间共用实例运行检查。等待超时、取消或历史工具释放后，异步命令仍须在停止写入时调用原凭证的 `finish()`，方可释放运行占用。

- [导表资源发布](editor/tools/config-pipeline-targets.md#资源发布校验)会在预检时拒绝以 U+FEFF 开头的原生资源字符串。正式保存独立回读暂存数据库和外部依赖，防止映射键合并或主键变化后覆盖旧产物。预检保留内存编辑，重复交付保留已有项目资源的 UID。共享作者表的各目标交付共用构建预算。JSON 仍可保留这些键。

- 全局保存拒绝异步执行、撤销或重做尚未完成的历史。即使两次读取内容相同，交付前也复核版本。
- 创建和校验任务定义时，模式和完成策略可直接传入 `GFQuestDefinition` 常量。持久化记录仍将两者保存为字符串，恢复时会检查包括身份字段在内的所有键类型。[任务定义](extensions/domain/quest-progress.md)
- JSON 读取器为零字节文件、空字节数组和空文本返回相同的空内容摘要。空文档仍返回解析失败，不产生额外引擎错误。语法、数值和根类型错误优先于重名报告。

- 画布自动索引使用批量包围盒树，避免细长布局首次拾取时跨子树复制矩形。
- 代码检查按条件分支判定标量格式化的物理行，保留对跨行格式化和多参数调用的独立诊断。

- 发布检查能准确提示缺少 Asset Store 标签或 AI 使用披露原因的字段。
- 单独重建 Asset Store 安装包时，读取、写入或校验失败会保留上一次成功生成的 ZIP。
- 配置导出会在结束前复核本轮使用的生成模板与阶段依赖。生成期间修改模板会使本次目标回滚，下一次导出将使用更新后的模板。
- 配置工作台刷新贡献或重建页面后，仍可接管并重试待恢复的导出。裁剪失败重试报告中的日志字段不会影响原句柄。

- 文本或二进制资源重复设置根脚本时，输入工具按最终绑定判断类型。通过 raw 路径的 preload 别名或含 Unicode 转义的路径继承输入上下文时，两处资源菜单都可打开面板。[资源工具入口](editor/tool-map.md)
- 配置导出等待回滚或提交清理时，同一宿主的其他会话会在写入重叠路径前被拒绝。可以调用 `GFConfigPipeline.recover_export()` 让原提交阶段重试。独立导出目录仍可使用。[导出与恢复](editor/tools/config-pipeline-targets.md)
- 修改原生 Resource 默认值的存储属性后，旧的 `expected_input_digest` 会在写入前被拒绝。例如，修改 `RectangleShape2D.size` 后可使用新凭据导出最新的资源。
- 场景对照和实播可以从独立项目启动。资源动作识别同行注解、分号和同文件的继承别名。诊断报告经 JSON 保存后，切换语言仍能精确呈现有符号 64 位整数和有限浮点参数。
- 生成器的单份产物报告和批量汇总现在都保留错误词条与参数，读回 JSON 后仍可切换诊断语言。通过 raw 字符串路径直接继承的输入资源也可从文件系统和素材浏览器打开。[生成器报告](editor/access-generator.md) · [资源工具入口](editor/tool-map.md)
- 输入映射面板和资源菜单现在能识别在 `.tres` 中用转义字符书写的脚本属性、路径和引用 ID。生成器写出的 `"scr\u0069pt"` 和原生保存的 `script` 均可打开同一个输入上下文。[资源工具入口](editor/tool-map.md)

- 输入上下文等资源通过同文件内部类间接继承时，文件系统与素材浏览器现在都能识别并打开对应工具。菜单查询只读取声明。对无法静态确认的继承关系，可从输入映射面板明确加载，由 Godot 核验根对象类型。[GF 工具地图](editor/tool-map.md)
- 手动跳过默认等待原动作及其子执行停写。允许动作并存时，可在该次调用传入 `SkipPolicy.ADVANCE_IMMEDIATELY`。退场保留的页面会关闭打开的子窗口和菜单，把输入交给当前页。[手动跳过](extensions/action-queue/queue-streams.md#队列控制) · [退场页面](extensions/action-queue/ui-motion.md)
- 串行步骤在竞速选出赢家后，等待未移交的落败分支停止写入，再交接同一目标。保留的退场页面屏蔽输入，绑定到页面的 Tween 可自然完成并归还页面。[竞速交接](extensions/action-queue/visual-actions/groups-parallel.md#赢家与下一步的写入权) · [退场动效](extensions/action-queue/ui-motion.md)
- 竞速没有可执行候选时默认跳过，普通队列继续，外层竞速可继续等待。需要候选的步骤可显式选 `NoEligibleBranchPolicy.FAIL`。批次取消后，执行身份保留到生产者及其子执行停写。[竞速与分支策略](extensions/action-queue/visual-actions/groups-parallel.md#无可执行分支)
- 动作队列在暂停或启动回调中可结束当前步骤。批处理向生产者请求取消并报告尚未确认的条目。连续导航在旧轨道归还绑定后释放其使用的页面。配置化 Tween 的目标失效时报告取消，全部步骤无效时报告失败。批量日志关闭时跨帧送完回调追加的记录。UI 在旧写入者停写后交接属性，超时跳过也等待旧动作停写。动作步骤在一次恢复预算内等待停写并执行兜底。[动作编排](extensions/action-queue/visual-actions/enqueue-fire-and-forget.md)
- 自定义 MultiplayerPeer 同步嵌套发送时，各数据包保留各自的目标、通道和传输模式。会话轨迹撤权后停止投递并关闭由其托管的日志文件。

- AI Developer Kit 反馈草稿可显式区分提出新能力和违反现行契约，有演示步骤的功能建议可生成 `[Feature]` 标题。[项目开发工具](editor/tools/ai-developer.md)
- 受管 Profile 的写入全部停止后，即使后端无法确认最后一次写入是否提交，也可凭租约严格重读，恢复保存、切换和退出。[Profile 对账](extensions/save-graph/save-profile-transactions.md)
- Storage 的 JSON 严格校验覆盖正文中的正负无穷值和小数，开启数值归一化后仍能读回带符号的无穷值。[存储完整性](standard/utilities/io/storage-snapshot/storage-utility.md)

- Profile 后端在受理重试期间同步结算旧请求时，后续代次会等所有旧写入结束再提交。等待超过 `io_timeout_msec` 时，未提交的保存和相应的 flush 会返回明确的等待超时。[存档恢复](extensions/save-graph/save-profile-runtime.md)
- 有活动任务时，强制销毁架构和正常异步关闭都会按所有者释放事件订阅，清理过程中不会再触发重复退订错误。[任务事件](extensions/domain/quest-progress.md)
- JSON 槽位保存 Graph 属性中的字典与向量时，类型标记采用紧凑转义，普通规模的记录数组可在默认遍历预算内完整恢复。新建业务分区在内存、JSON 与 BINARY 槽位间转存时保留类型化键和字面标记。[槽位存档与恢复](extensions/save-graph/serializers-slots.md)
- 修复旧 JSON 槽位在文档迁移仅调整字典键顺序后，读档成功但无法恢复节点属性的问题。作为键的嵌套字典也按内容匹配，经内存槽位中转仍能恢复原属性。[槽位存档与恢复](extensions/save-graph/serializers-slots.md)
- JSON 和二进制槽位之间转存再应用场景时，属性保留类型化字典键、字面标记和真实引用，业务分区及元数据保留原生字典键。读取带有跨格式编码信息的新槽位需要更新文件适配器。文件槽位可通过 `recover_slot_document()` 从摘要缺失或损坏的槽位中取回通过目标 schema 校验的正文。[槽位存档与恢复](extensions/save-graph/serializers-slots.md)

- 先加载 Data Batch 后端基类再加载原生适配器，或先加载界面动效轨道再加载配方时，Godot 退出后均可释放已加载的脚本资源。
- 资源属性编辑器可显示并读回已退出声明的枚举值，直到作者明确选择替代项。[值字段控件](editor/resource-table-editor.md#值字段控件)

- `GFCapabilityContainer` 在进树前后均支持按需发现子能力。没有架构或非严格作用域未声明登记服务时，由发起查询的 Utility 登记。跨作用域或原登记服务卸载后，容器仍能向原服务注销子能力。显式重新登记会更新凭证，容器扫描保留现有凭证。[节点能力](extensions/capability/node-capabilities.md)
- 修复关闭 `auto_register_children` 时接收者重新入树后查询不到原场景子能力的问题。显式注销的能力仍会被按需查询跳过。
- 音频 Bank 的替换、卸载和清空现在先更新容量与挂载记录，再释放旧资源。释放回调取得的挂载令牌可以正常卸载。[Bank 挂载](standard/utilities/runtime/audio/backend-events.md)
- 投射物通过定义的 `bind_instance()` 校验后才能取得可发射的绑定，自定义定义的准入条件同样生效。2D 和 3D 发射器会在预留发射和扣费前核对绑定所属的定义与实例。[投射物绑定](extensions/combat/projectiles.md)
- 二维空间索引和四叉树的圆形查询包含与圆周相切的矩形边和角。画布在默认的 64 条记录阈值切换到 BVH 后，半径拾取仍保留相同的边界命中。
- Data Batch 类参考补充了原生 gather 的主线程连接条件。各平台的安装包与 Godot 4.7.2 的 iOS 模拟器模板重建步骤见[安装与 AutoLoad](overview/quickstart/install-autoload.md)。
- 修复关闭编辑器时插件误删 `Gf` AutoLoad、导致下次直接启动游戏缺少单例的问题。显式禁用插件时才清理插件拥有的登记。
- 修复启动取消或失败后，同一架构在旧异步模块仍挂起时报告重试成功的问题。旧步骤返回后即可重试并正常登记新模块。
- 高度场在配置阶段校验样本，单点高度、法线和地表散布查询可直接访问相邻格点。RGB8 和 RGBA8 支持批量读取，安装对应平台的原生扩展后主线程自动使用 Rust 解码。
- 四方向等成本流场使用多目标广度优先搜索。噪声网格复用采样源和归一化所需的极值，Delaunay 插点会跳过后续点无法触及的外接圆，Voronoi 多边形按三角形邻接关系构建。
- 修复 Windows 桌面导出时禁用扩展的 GDScript 字节码仍可能进入 PCK 的问题。严格引用检查会在导出报告中给出错误，发布验收会核对同一策略结果并实际运行启用、禁用两种导出物。

- AI Developer Kit 现在能通过 `background work`、`job` 或 `thread` 找到后台计算服务，以及纯数据输入、协作取消和主线程写回的用法。
- 2D 空间索引在记录和配置稳定时复用四叉树及建树失败后的线性回退，只检查可能失效的弱对象身份。使用值 ID 的项目在连续点查、半径查询和框选时省去预处理阶段的全表扫描。
- 对象池支持同一节点同时作为挂载父节点和借用接收方，修复了重复连接 `tree_exiting` 的引擎报错。该节点在交付前离树时，请求以 `parent_lost` 取消。

### 🔧 API 变动说明 (API Changes)

- 同一视口内同步投递下一次输入时，使用 `GFVirtualInputBridge.push_viewport_input()` 隔离内外层回调。画布会忽略归属不明的 GUI 副本，普通输入无需转发。[接管规则](standard/input-flow/spatial-canvas-2d.md)

- `GFInputBinding.match_device` 启用时严格比较设备 ID。键盘和鼠标的 0 只匹配 0。
- 新增 `GFDisplaySettingsUtility.capture_window_mode()`，供项目显式记住系统切换后的窗口模式。[控制台](standard/utilities/runtime/debug-observability/developer-console/command-registration.md)可以通过 `fuzzy_completion_enabled` 开启 Tab 模糊提示，默认关闭。

- `GFConfigPipeline.save_database()` 的 `options` 契约补充了独立保存资源时可选的 `work_limits`。Profile 导出沿用构建会话预算。

- [Project Layout](editor/tools/project-layout-dependencies.md) 分析报告与内嵌图升级为 v3。移除 `dependency_policy.owners`、重复归属、跨归属引用和分组体积诊断。旧配置请移除该字段后重新生成报告。启动预算和移动、删除影响预览保留。

- [AI Developer Kit 12](editor/tools/ai-developer.md) 使用 v8 项目契约，移除 `optional_packages`，旧可选包信息由项目归档。旧策略需先由项目接管，含退役字段的迁移会停止并保留原文。快照 v12 移除框架对业务源码、调用关系、模块依赖和资源归属的分析以及使用情况字段。保留项目意图、安装状态、能力查询、显式验证要求、可选文档检查和供项目工具调用的分词接口。

- 注册历史服务后，[全局保存](kernel/architecture/snapshots-infrastructure.md#saving-while-busy)要求服务提供只读的 `get_global_history_state()`。两种异步保存可通过 `history_wait` 显式选择有限等待。
- [撤销快照](standard/input-flow/command-sequence/undo-history.md)移除 `set_snapshot(data)`。同步写入必须传入 `try_set_snapshot(data, budget)` 所需的执行预算，或用 `try_set_snapshot_blocking(data)` 显式允许阻塞。跨帧操作通过 `begin_set_snapshot()` 交出独占来源，为每次推进分配独立额度。单次读回保留共享容器，预算按每次出现计费。写入的 `GFExecutionBudget` 从预检开始生效。共享索引按块读取文本和定宽 Packed 数组，减少等长但内容不同的记录之间的身份比较。复制时逐步释放候选索引。提交前复核单次和整次预算的取消令牌。恢复历史时，任一命令的撤销数据未就绪都会阻止替换原栈。需要完整计量时单独调用 `check_snapshot()`。空的对象类型容器也会被拒绝。
- `GFExecutionBudget.cancel_token`、`bind_cancel_token()` 和纯数据复制的取消参数接受 `GFCancellationView`。`GFCancellationToken` 实现该协议，继续提供取消信号和元数据。
- `GFRichTextValue.bbcode()` 接收独立的可信 Godot 片段，可通过变量或 token 解析器插入。边界错误时整段按文字显示。`replace_variables()` 会保留未解析显式 token 的两侧分隔符。

- Manifest 通过 `GFExtensionManifest.validate(manifest)` 合并基础错误和项目约束。项目拒绝会阻止实际启用。[读取与校验](extensions/manifest/loading-validation.md)
- 配置规则的 `_add_issue()` 现在接收普通字符串和结构化诊断。校验报告从摘要生产者取得词条身份，项目自由文字可与框架模板同文。[校验报告](standard/foundation/data-validation/validation-reporting/reports-diagnostics/report-objects.md)

- 内置 `gf_editor_contributions.json` 只接受 v6。`GFValidationReport.add_diagnostic()` 可将生产者词条、参数与原文一起写入校验问题。[工作区贡献](editor/workspace.md#贡献任务与资源动作) · [报告对象](standard/foundation/data-validation/validation-reporting/reports-diagnostics/report-objects.md)
- 扩展的 `editor/gf_tool_contribution.json` 统一使用 v5。省略的路径和任务记录均返回空数组，v2、v3 和 v4 将产生版本错误。[工具贡献格式](extensions/manifest/path-contributions.md)

- 动作每次执行都返回可查询的 `GFActionExecution`。队列默认等待完成，可显式将已启动的动作交给所有者并继续。每步可独立设置超时、时钟与恢复策略。异步批次分别用 `ALL`、`ANY`、`EACH` 表达全部成功、首个成功和收集全部结果。用 `from_inputs()` 提交完整集合，动态登记后调用 `seal()`。通过 `await batch.wait()` 读取本轮报告。[动作编排](extensions/action-queue/visual-actions/enqueue-fire-and-forget.md)
- 诊断报告统一使用 `privacy` 表示严格脱敏。项目用 `GFReportDeliveryGrant` 指定接收方和用途。日志批次、会话记录和离线支持报告在实际交付时检查授权。[支持报告与授权](standard/utilities/runtime/debug-observability/support-notifications/support-report.md)
- 事件调试支持一次修改指定字段。UI 路由按本次最终模式推导焦点与取消行为。网络包可独立覆盖通道的传输模式，脏字段可分别声明同步范围和优先级。[事件调试](kernel/messaging/events/dispatch-diagnostics.md) · [模态面板](standard/utilities/runtime/settings-ui-scene/ui-stack-routing/ui-stack-modal/modal-protocol.md) · [网络通道](extensions/network-turnbased/network-transport/channels-rate-limit.md) · [同步字段](extensions/network-turnbased/network-sync-coordinator.md)
- Shader 全局参数的名称列表与存在性查询采用同一范围。搜索分档只需指定档宽。Project Layout 用源路径和目标路径分析同目录改名及跨目录移动。[搜索档宽](standard/foundation/data-validation/budget-collections-timeline/text-search-scorer.md) · [路径影响分析](editor/tools/project-layout.md)

- 普通 JSON 读取改为 `GFJsonDocumentReader.parse_text()` 和 `read_file()`。两者都要求声明允许的根类型，预算与重复键策略作为本次 options 传入。[接口与预算](kernel/index.md#通用内核工具)
- Save 扩展升级至 `9.0.0`。Profile 使用 `storage_key` 和 `GFSaveProfileStore`，读取结果公开 `GFSaveStoreRead`。Domain 扩展升级至 `4.1.0`，增加直接提交任务事件的入口。

- 投射物的运动策略按维度提供带类型的资源。2D 和 3D 可以独立使用绑定、发射和运动实现。场景能力容器通过 `GFCapabilityRegistry` 登记和注销子节点。[投射物](extensions/combat/projectiles.md) · [节点能力](extensions/capability/node-capabilities.md)

- `GFSpatialCanvas2D.query_items_at()` 和 `select_point()` 新增可选参数 `world_radius`，可按世界单位扩大缩放画布上小手柄的点选范围。默认半径为 0。[点选容差示例](standard/input-flow/spatial-canvas-2d.md#pick-radius)
- `GFCurve2DMath` 新增 `split_cubic_bezier()` 和 `project_point_to_cubic_bezier()`。输入采用同一坐标系中的绝对控制点，投影结果包含原始曲线参数和距离误差界。
- `GFNotificationUtility` 新增 `max_active_notifications`、`get_active_notifications()`、`dismiss_notification()` 和 `invoke_notification_action()`。
- `GFSpatialCanvas2D` 新增 `resolve_wheel_zoom_target()`，返回输入路由结果和受画布约束的缩放目标。

### 📘 升级指南 (Migration Guide)

- 检查旧键鼠绑定。跨设备使用的操作关闭 `match_device`，限定设备的操作重新采集并保存实际 ID。详见[玩家设备](standard/input-flow/input-assist/input-devices-touch/player-devices.md)。
- GF 13 要求 Godot 4.8。请备份工程，在副本中用 4.8 重新导入资源并安装同版本导出模板。Apple Silicon 上的 iOS 模拟器仍需[补齐 arm64 库](overview/quickstart/install-autoload.md)。自定义 Android Gradle 工程请重新生成模板，将应用类和资源迁入 `android/build/dataLib/src/main`。

- 发布原生配置资源前，请复查以 U+FEFF 开头的键和值。确需保留时改用 JSON，否则修正源表并重新导出。请为暂存回读预留内存和工作量，临近上限时用完整数据复验正式导出。

- 已有项目继续使用自己的场景、Installer 和装配代码。新创建器不再提供设置写回。升级 Kit 前请核对[快照迁移说明](editor/tools/ai-developer.md#迁移项目契约)，特别是将旧版归属警告升级为失败的消费方。

- 生成 XLSX 时将原生布尔值写为 `0` 或 `1`。要使用 `YES`、`true` 等文本，请填在普通格中并声明 `bool` 列。
- `GFConfigAccessGenerator.trace_source_line()` 未发现显式索引时返回 `sheet_index = null`。需要实际页签位置时，请用 `GFConfigPipeline.trace_access_line()`。
- 为自定义历史服务提供布尔 `busy` 和非负整数 `revision`。操作和通知完成前保持忙碌，操作边界、历史变更及重置均推进版本。缺少有效状态时全局保存返回 `validate`，独立导出继续可用。
- 异步命令的 `should_record()` 现在收到[规范化完成参数](kernel/messaging/command-history/async-constraints.md)，与重做相同。原先检查 `Signal` 的钩子应改为检查发出的值。`execute_command()` 对外仍返回原始结果。
- 从预算读取令牌时，使用 `GFCancellationView` 类型。需要订阅信号的代码请直接保留取消源的 `GFCancellationToken`。传入无效的非空 `cancel_token` 后，预算检查会报告 `invalid_cancel_token`，请改传有效视图或显式传入 `null`。
- 手工组装任务定义记录时，`quest_id` 和 `metric_id` 的键也必须是 `String`。使用 `to_record()` 生成的记录无需转换。
- 空间画布完整枚举不保证槽位顺序。需要稳定展示时，收齐后按业务键排序。`read_page()` 的第一项预算限制节点和条目访问总数，将原有 `examined` 统计改为 `nodes_visited + items_examined`。[分页示例](standard/input-flow/spatial-canvas-2d.md#批量替换与分步可见集)
- 对 JSON 读取报告做固定字段校验时加入 `error_code`。按细分码选择处理方式，遇到未知码按 `error_kind` 回退。[错误码](kernel/index.md#通用内核工具)

- 多产物事务脚本移至 `res://addons/gf/kernel/core/gf_artifact_write_transaction.gd`。显式 preload 请更新路径。事务与原始资源物化不再接收 `scan_filesystem` 选项，制作工具在写入后自行刷新资源文件系统。类型名和 UID 保持不变。

- 将二维索引的 `auto_quadtree_threshold` 改为 `auto_index_threshold`。需要固定四叉树时显式选择 `quadtree`。
- 将显示安全边距查询迁移到 `get_window_safe_areas(window)`，自定义采样使用 `calculate_window_safe_areas()`。应用边距的第二个参数改为项目留白。

- 配置导表脚本请移除 `changed_only` 选项和 CLI 的 `--changed-only`，直接执行导出。工作台的预览仍是独立检查。若需要记录输入与产物摘要，可以在 CLI 指定 `--write-manifest`。详见[多目标导出](editor/tools/config-pipeline-targets.md)。

- 移除 `escape_variable_values` 和 `escape_token_values`。需要样式的 resolver 改为返回 `GFRichTextValue.bbcode(...)`，其余字符串直接返回。原先插值颜色属性的模板改为插入完整 `{{item}}` 片段，用受控的 `Color` 构造属性，用 `escape_bbcode()` 转义名称。[装备名迁移示例](standard/utilities/runtime/settings-ui-scene/ui-stack-routing/viewport-text-node-tools/text-richtext.md#按稀有度显示装备名)

- Manifest 子类将原先覆写 `get_validation_errors()` 或 `get_validation_diagnostics()` 的准入规则迁入 `_get_project_validation_diagnostics()`。读取结构化结果的调用方改用 `GFExtensionManifest.validate(manifest)`。[项目约束与缓存](extensions/manifest/loading-validation.md)
- 覆写 `GFConfigValidationRule._add_issue()` 时将 `message: String` 改为 `message: Variant`。显示原文时调用 `GFDiagnosticMessage.raw_text(message)`，向父类传递原始 `message`。[覆写示例](standard/utilities/io/config-remote-outbox/config-provider/validation-importer/validation-rules.md#使用边界)
- 自定义 `GFValidationReport.make_summary()` 的子类将摘要实现迁入 `_make_summary_value(subject_override: String, subject_key: String) -> Variant`。读取文字摘要的调用方继续使用 `make_summary()`。[摘要导出](standard/foundation/data-validation/validation-reporting/reports-diagnostics/report-objects.md)

- 将内置编辑器贡献清单的 `schema_version` 从 4 或 5 改为 6，保留已有的页面和动作声明。[内置清单升级说明](editor/workspace.md#贡献任务与资源动作)
- 将已有扩展工具贡献清单的 `schema_version` 从 2、3 或 4 改为 5，保留已有合法字段，再重新应用已启用的扩展。[升级到 v5](extensions/manifest/path-contributions.md#升级到-v5)

- 工作区内置页面使用 `.open` 任务 ID。原先收藏过旧入口的作者可在工具地图重新收藏。

- 自定义日志接收器覆写 `write(entry, source_grant = null)` 和 `discard_pending(source_grant = null)`。缓冲和重试保留每条记录的来源授权，每次交付前复核。关闭文件、解除订阅等清理移到 `release_resources()`。参阅[日志接收器](standard/utilities/runtime/debug-observability/runtime-telemetry/log-utility/sinks.md)。

- 清理所有命名队列改用无参 `clear_all_named_queues()`。该调用停止并释放所有子队列。[命名队列](extensions/action-queue/queue-streams.md)
- 将自定义动作改为每次返回一个新的执行结果。自定义子类和普通 Object 都须把已有的 `is_valid()` 迁到 `can_execute()`。省略 `can_execute()` 表示无条件执行。同步动作可以直接报告成功，异步动作在达到自己的终点时结算。需要继续播放的装饰动作应交给明确所有者。[自定义动作示例](extensions/action-queue/visual-actions/custom-action.md)
- 将面板选项和路由默认选项中的 `{"modal": true}` 改为 `{"mode": GFUIUtility.PanelMode.MODAL}`。省略 `mode` 时按普通面板处理。[模态面板](standard/utilities/runtime/settings-ui-scene/ui-stack-routing/ui-stack-modal/panel-stack.md)
- 使用严格脱敏的项目将 `public` 改为 `privacy`，并在绑定发送回调时提供项目授权。支持报告和请求 Outbox 的传输回调须用含布尔 `ok` 的字典确认交付。入队前在信封顶层声明路由和交付约束。所有入队入口先检查纯数据并返回同一种回执，从 `report.envelope` 读取已分配的身份。Outbox 仅读写 v3，其他版本返回 `ERR_FILE_UNRECOGNIZED` 并保留原文件。项目须为当前接收方重新授权。[支持报告示例](standard/utilities/runtime/debug-observability/support-notifications/support-report.md)
- 输入序列将简单按键列表转为一条 `from_action_ids()` 分支。旧单波形抖动资源将参数转入首轨。旧索敌形状 `SINGLE` 转为圆形并保留原有半径、排序和数量上限。[输入序列](standard/input-flow/input-assist/input-modifiers-triggers.md) · [抖动资源字段映射](extensions/feedback/shake-sampling.md) · [索敌规则](extensions/combat/core-model/targeting-events.md)

- 将 `GFBoundedJsonObjectReader.read_object(path, bytes, depth, strict)` 改为 `GFJsonDocumentReader.read_file(path, GFJsonDocumentReader.Root.OBJECT, {"max_bytes": bytes, "max_depth": depth, "reject_duplicate_members": strict})`。文本读取使用 `parse_text()`。使用默认预算时省略 options，传入的限额须为正整数。先检查 `ok` 再读取 `data`，失败时该字段为 `null`。
- 将 Profile 脚本中的 `file_name` 改为 `storage_key`。既有资源中的文件名在读取时映射到同一标识，文件后端沿用旧档路径。独立服务改用 `setup(GFFileSaveProfileStore.new(storage))`。读取诊断改从 `GFSaveStoreRead` 获取状态和错误码，注册报告使用 `canonical_storage_key`。[Profile 迁移](extensions/save-graph/save-profile-runtime.md)

- 将直线和追踪资源的脚本分别换为对应维度的 `GFLinearProjectileMotion2D`、`GFLinearProjectileMotion3D`、`GFHomingProjectileMotion2D` 或 `GFHomingProjectileMotion3D`，将原来的 `direction_2d` 或 `direction_3d` 值复制到 `direction`。自定义策略继承 `GFProjectileMotion2D` 或 `GFProjectileMotion3D`，实现 `_create_state()` 和 `_compute_intent()`。跨维度共用的旧资源需要分别创建。[运动策略](extensions/combat/projectiles.md)

覆写 `GFSpatialCanvas2D.query_items_at()` 或 `select_point()` 的 GDScript 子类，需要在覆写签名末尾添加 `world_radius: float = 0.0`。委托给 `super` 时也传入该半径。普通调用方可以继续省略半径。

按旧指南缓存 `GFQuery` 实例的项目，请改为每次发送时创建新实例。频繁刷新的界面可订阅数值或在页面作用域内持有只读接口。[查询指南](kernel/messaging/commands-queries-rules/queries.md)

通知队列默认继续串行展示，现有调用方式可直接使用。需要堆叠多条通知时，按[通知队列指南](standard/utilities/runtime/debug-observability/support-notifications/notifications.md#并发通知)设置活动上限，并用通知 ID 管理展示实例。

已安装 GF Framework 12.0.x 的项目可以继续使用当前版本。下一正式版发布后，请按对应的升级说明迁移。

需要从更早版本迁移到 12.0.0 时，请查阅该版本的[更新日志与升级指南](https://github.com/C76GN/gf-framework/blob/12.0.0/docs/zh/changelog.md)。

通用包、Windows x64 完整包和同版本原生补充包可从 [12.0.1 发布页](https://github.com/C76GN/gf-framework/releases/tag/12.0.1)下载。
