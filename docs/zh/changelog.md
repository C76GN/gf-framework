# 更新日志 (Changelog)

## [未发布]

**版本概述**：GF Framework 13.0.0 正在开发。新增可选并发通知，并降低了稳定画布和战术地图反复进行空间查询的固定开销。

### 🚀 新增特性 (Added)

- 存档槽位支持文件和内存两种后端，共用文档校验与版本迁移。Profile 后端可独立提供异步读写和基于读取版本的恢复。[槽位](extensions/save-graph/serializers-slots.md) · [Profile](extensions/save-graph/save-profile-runtime.md)
- 任务新增 `apply_event(event_id, amount)`，供回放或其他事件源直接提交整数进度。[任务进度](extensions/domain/quest-progress.md)

- Data Batch 可在整数列上按成员位筛行、把命中行稳定地归入最早分组，并按各组配额选择排名靠前的行。支持脚本和可选 GF Native 后端。[数值选行](extensions/data-batch/index.md#numeric-row-selection)

- 通知队列支持按 ID 更新等待或活动通知，保留队列位置、剩余时间和未指定的动作。展示器可订阅 `notification_updated`。[更新同一条通知](standard/utilities/runtime/debug-observability/support-notifications/notifications.md#更新同一条通知)
- 有界 JSON 对象读取器可选择拒绝同一对象内解码后重复的成员名。默认继续保留最后一个值。[通用内核工具](kernel/index.md#通用内核工具)
- 网络后端新增可选的房主单连接关闭接口。ENet 可立即释放指定远端的槽位，连接凭据能防止延迟关闭影响重连后的客户端。[关闭一条远端连接](extensions/network-turnbased/network-transport/backend-session.md#关闭一条远端连接)
- Action Queue 支持组合旧页、新页与局部组件的动效，现有路由可交接旧页，多播放器可显式接管属性。[双页与组件动效](extensions/action-queue/ui-motion.md)
- 新增可单独安装的界面动效素材包，提供原生网格翻片和信号失真材质，每个效果可独立取用和调参。[动效素材库](extensions/action-queue/ui-motion.md#ui-motion-assets)
- GF 工作区新增独立的真实页面对照工具，可在多组尺寸、语言和缩放下比较项目保存的场景。[使用指南](editor/tools/ui-review.md)

- 诊断标准库新增 `GFFrameIntervalSeries`，可用流式记录或已采集的微秒列统计分位数、超预算次数和最慢连续窗口。归档导入支持显式切段和漏采诊断。[帧间隔统计](standard/utilities/runtime/debug-observability/runtime-telemetry/build-diagnostics/operation-diagnostics.md#frame-interval-series)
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

- 受管 Profile 的写入全部停止后，即使后端无法确认最后一次写入是否提交，也可凭租约严格重读，恢复保存、切换和退出。[Profile 对账](extensions/save-graph/save-profile-transactions.md)
- Storage 的 JSON 严格校验覆盖正文中的正负无穷值和小数，开启数值归一化后仍能读回带符号的无穷值。[存储完整性](standard/utilities/io/storage-snapshot/storage-utility.md)

- Profile 后端在受理重试期间同步结算旧请求时，后续代次会等所有旧写入结束再提交。等待超过 `io_timeout_msec` 时，未提交的保存和相应的 flush 会返回明确的等待超时。[存档恢复](extensions/save-graph/save-profile-runtime.md)
- 有活动任务时，强制销毁架构和正常异步关闭都会按所有者释放事件订阅，清理过程中不会再触发重复退订错误。[任务事件](extensions/domain/quest-progress.md)
- JSON 槽位保存 Graph 属性中的字典与向量时，类型标记采用紧凑转义，普通规模的记录数组可在默认遍历预算内完整恢复。新建业务分区在内存、JSON 与 BINARY 槽位间转存时保留类型化键和字面标记。[槽位存档与恢复](extensions/save-graph/serializers-slots.md)
- 修复旧 JSON 槽位在文档迁移仅调整字典键顺序后，读档成功但无法恢复节点属性的问题。作为键的嵌套字典也按内容匹配，经内存槽位中转仍能恢复原属性。[槽位存档与恢复](extensions/save-graph/serializers-slots.md)
- JSON 和二进制槽位之间转存再应用场景时，属性保留类型化字典键、字面标记和真实引用，业务分区及元数据保留原生字典键。读取带有跨格式编码信息的新槽位需要更新文件适配器。文件槽位可通过 `recover_slot_document()` 从摘要缺失或损坏的槽位中取回通过目标 schema 校验的正文。[槽位存档与恢复](extensions/save-graph/serializers-slots.md)

- `GFCapabilityContainer` 在进树前后均支持按需发现子能力。没有架构或非严格作用域未声明登记服务时，由发起查询的 Utility 登记。跨作用域或原登记服务卸载后，容器仍能向原服务注销子能力。显式重新登记会更新凭证，容器扫描保留现有凭证。[节点能力](extensions/capability/node-capabilities.md)
- 修复关闭 `auto_register_children` 时接收者重新入树后查询不到原场景子能力的问题。显式注销的能力仍会被按需查询跳过。
- 音频 Bank 的替换、卸载和清空现在先更新容量与挂载记录，再释放旧资源。释放回调取得的挂载令牌可以正常卸载。[Bank 挂载](standard/utilities/runtime/audio/backend-events.md)
- 投射物通过定义的 `bind_instance()` 校验后才能取得可发射的绑定，自定义定义的准入条件同样生效。2D 和 3D 发射器会在预留发射和扣费前核对绑定所属的定义与实例。[投射物绑定](extensions/combat/projectiles.md)
- 二维空间索引和四叉树的圆形查询现在能命中恰好与圆周相切的矩形边和角。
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

- Save 扩展升级至 `9.0.0`。Profile 使用 `storage_key` 和 `GFSaveProfileStore`，读取结果公开 `GFSaveStoreRead`。Domain 扩展升级至 `4.1.0`，增加直接提交任务事件的入口。

- 投射物的运动策略按维度提供带类型的资源。2D 和 3D 可以独立使用绑定、发射和运动实现。场景能力容器通过 `GFCapabilityRegistry` 登记和注销子节点。[投射物](extensions/combat/projectiles.md) · [节点能力](extensions/capability/node-capabilities.md)

- `GFSpatialCanvas2D.query_items_at()` 和 `select_point()` 新增可选参数 `world_radius`，可按世界单位扩大缩放画布上小手柄的点选范围。默认半径为 0。[点选容差示例](standard/input-flow/spatial-canvas-2d.md#pick-radius)
- `GFCurve2DMath` 新增 `split_cubic_bezier()` 和 `project_point_to_cubic_bezier()`。输入采用同一坐标系中的绝对控制点，投影结果包含原始曲线参数和距离误差界。
- `GFNotificationUtility` 新增 `max_active_notifications`、`get_active_notifications()`、`dismiss_notification()` 和 `invoke_notification_action()`。
- `GFSpatialCanvas2D` 新增 `resolve_wheel_zoom_target()`，返回输入路由结果和受画布约束的缩放目标。

### 📘 升级指南 (Migration Guide)

- 将 Profile 脚本中的 `file_name` 改为 `storage_key`。既有资源中的文件名在读取时映射到同一标识，文件后端沿用旧档路径。独立服务改用 `setup(GFFileSaveProfileStore.new(storage))`。读取诊断改从 `GFSaveStoreRead` 获取状态和错误码，注册报告使用 `canonical_storage_key`。[Profile 迁移](extensions/save-graph/save-profile-runtime.md)

- 将直线和追踪资源的脚本分别换为对应维度的 `GFLinearProjectileMotion2D`、`GFLinearProjectileMotion3D`、`GFHomingProjectileMotion2D` 或 `GFHomingProjectileMotion3D`，将原来的 `direction_2d` 或 `direction_3d` 值复制到 `direction`。自定义策略继承 `GFProjectileMotion2D` 或 `GFProjectileMotion3D`，实现 `_create_state()` 和 `_compute_intent()`。跨维度共用的旧资源需要分别创建。[运动策略](extensions/combat/projectiles.md)

覆写 `GFSpatialCanvas2D.query_items_at()` 或 `select_point()` 的 GDScript 子类，需要在覆写签名末尾添加 `world_radius: float = 0.0`。委托给 `super` 时也传入该半径。普通调用方可以继续省略半径。

按旧指南缓存 `GFQuery` 实例的项目，请改为每次发送时创建新实例。频繁刷新的界面可订阅数值或在页面作用域内持有只读接口。[查询指南](kernel/messaging/commands-queries-rules/queries.md)

通知队列默认继续串行展示，现有调用方式可直接使用。需要堆叠多条通知时，按[通知队列指南](standard/utilities/runtime/debug-observability/support-notifications/notifications.md#并发通知)设置活动上限，并用通知 ID 管理展示实例。

已安装 GF Framework 12.0.x 的项目可以继续使用当前版本。下一正式版发布后，请按对应的升级说明迁移。

需要从更早版本迁移到 12.0.0 时，请查阅该版本的[更新日志与升级指南](https://github.com/C76GN/gf-framework/blob/12.0.0/docs/zh/changelog.md)。

通用包、Windows x64 完整包和同版本原生补充包可从 [12.0.1 发布页](https://github.com/C76GN/gf-framework/releases/tag/12.0.1)下载。
