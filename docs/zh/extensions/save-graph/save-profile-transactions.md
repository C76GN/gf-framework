# Save Profile 会话与事务

`GFSaveProfileTransactionCoordinator` 在 `GFSaveProfileUtility` 的单 Profile 保存、读取、
flush 原语之上，提供跨 Profile 的活动身份、切换、恢复、类型化修改和未知结果对账。
项目需要管理槽位、账号或角色存档时使用 Coordinator；只读写一个没有活动身份语义的
独立文档时，继续直接使用 Utility 原语。

## 两层职责

- `GFSaveProfileUtility` 负责 generation、Snapshot 准备预算、单 Profile IO 调度、迁移、
  校验和 section 应用回滚。它不决定哪个 Profile 当前代表运行时状态。
- `GFSaveProfileTransactionCoordinator` 负责 provider domain、活动 Profile 身份和跨原语
  事务。它复用 Utility，不引入第二套存档格式、迁移引擎或 Storage 提交协议。

Coordinator 的异步入口统一返回 `GFSaveProfileTransactionOperation`，终态由不可变的
`GFSaveProfileTransactionResult` 表达。项目不应通过字符串错误、底层文件名或普通
`GFSaveProfileResult` 猜测跨 Profile 事务是否提交。

## Provider domain 与活动身份

Coordinator 按 provider 的“完全相同对象身份、完全相同顺序”编译 domain。只有两个
Profile 的 provider 数量、每一位置的实例身份和顺序都一致，它们才共享一个 domain；
只重排同一组 provider 也不是同一拓扑。注册时若两个拓扑只部分重叠，Coordinator 会
失败关闭，避免同一权威状态被两个独立锁域并发修改。

每个 domain 最多有一个活动 Profile 身份，但互不相交的 domain 可以独立推进。活动身份
不是 UI 当前选中项，而是“当前 provider 状态由哪个已确认持久化身份拥有”的框架事实。
通过 `get_active_profile_id()` 查询它，通过 `get_domain_state_snapshot()` 取得有界诊断；
不要在项目中维护第二份可写 active 标志。

Profile 应通过 Coordinator 的 `register_profile()` / `unregister_profile()` 进入和退出该
边界。注册后，managed gate 只允许稳定活动 Profile 直接 `save_profile()` /
`flush_profile()`，供普通游戏状态与自动保存继续使用；直接 `load_profile()`、非活动
Profile 的 save/flush，以及事务或 reconcile fence 期间的全部直接原语都会被拒绝。
活动身份变更和原子 section 修改必须经 Coordinator，否则无法维持 domain 串行化。
同一 domain 已有活动身份时，仍可注销空闲的非活动成员；活动成员、进行中的事务或
reconcile fence 仍拒绝注销，成功注销会使该 domain 的 recovery lease 失效。

## 严格激活与切换

`activate_profile()` 只在 domain 尚无活动身份时加载一份已经存在且有效的 Profile。
读取、迁移、校验和所有 provider 应用全部成功后，活动身份才原子发布。它不会把当前
默认状态自动解释成已存在存档。

`switch_profile()` 要求目标与当前活动 Profile 属于同一精确拓扑，并按固定顺序执行：

1. 捕获调用时源 Profile 的 generation 屏障，并确认源状态已 flush。
2. 在触碰目标前采集全部 provider 的稳定回滚快照。
3. 严格读取、迁移、校验并事务化应用目标 Profile。
4. 全部成功后才把活动身份从源 Profile 原子切换到目标 Profile。

源 flush 已知失败时不会读取目标。目标读取或应用发生已知失败时，Coordinator 按逆序
恢复已尝试的 provider，并保留源活动身份；任一恢复失败都返回显式 rollback failure，
不能把部分恢复状态标成仍然安全的源状态。切换不会把任意两个不同 provider 拓扑转换成
同一业务状态，项目需要的字段映射必须留在自己的迁移或导入流程中。

## 缺失与损坏的显式边界

严格 activate 遇到缺失文件时返回 `recovery_required` 与一次性的
`GFSaveProfileRecoveryLease`；遇到已知损坏文件时也返回 recovery lease，但两种原因
不能互换。Switch 的目标缺失或可恢复损坏也会返回绑定当前活动来源的 Lease，并在整个
恢复流程中保留源活动身份：

- `bootstrap_profile()` 只消费由 `missing` 产生且仍属于当前 domain generation 的 lease。
- `adopt_profile()` 只消费由 `corrupt` 产生且仍属于当前 domain generation 的 lease。
- `bootstrap_and_switch_profile()` 消费 source-bound `missing` lease，重新 flush 调用时来源
  generation，再保存目标并在确认成功后切换身份。
- `adopt_and_switch_profile()` 消费 source-bound `corrupt` lease；Storage family 结构损坏
  必须先使用同一 Utility、同一目标读取签发的 opaque 授权完成 family reset，无法授权时
  失败关闭。Coordinator 会在消费 reset 授权前重新验证目标 family 的观察快照；目标已经
  被较新写入修复时会保留当前来源与修复后的目标，不执行破坏性 reset。Save 文档或完整性
  损坏不需要破坏性 reset。

四个入口都把当前内存状态作为候选，只有 Storage 写入获得确定成功后才激活或切换目标。
无效、过期、重复消费或原因不匹配的 lease 会失败关闭。框架不会因为 Profile 的普通
读取恢复政策而替项目自动创建、覆盖或接管一个活动身份；是否向用户展示“新建”或
“接管损坏存档”，以及是否先备份损坏文件，均由项目决定。

## 类型化修改并持久化

`GFSaveSectionMutation` 表达一个 section 的候选替换，`GFSaveProfileMutationRequest`
以一次性所有权句柄提交有界、类型化的 mutation 清单。`mutate_and_persist()` 只修改当前
活动 Profile，不接受任意回调，也不允许项目绕过 provider 的 section 身份、schema 与
应用契约。

Coordinator 固定本次 provider 顺序，先采集回滚快照，再按请求应用候选 section，最后
通过 Utility 保存并等待对应 generation 的确定终态。已知应用或 Storage 失败时，已尝试
provider 按逆序恢复；Storage 的已知失败已经证明本次写入没有提交，因此不会再发起一笔
“补偿保存”。这种额外写入既不能增加正确性，还会扩大新的未知提交窗口。

`GFSaveProfileMutationRequest.create()` 先隔离普通元数据，再原子接管全部
`GFSaveSectionMutation`。元数据创建失败不会消费任何 Mutation；元数据源字典可以继续使用。
候选 section 仍通过 `GFSaveSectionMutation.take_ownership()` 移交，大型 payload 不能继续
读写或保留嵌套别名。Request 可以保留以查询 claim 状态，但不能重复提交；无效或 busy 的
前置拒绝不消费请求。项目仍负责业务字段含义、跨 section
约束和候选生成，框架只保证类型、顺序、所有权与事务终态。

## 业务意图与确认结果

同一 domain 的事务互斥不等于项目业务意图已经排队。依赖同一份权威状态的修改，应由项目
按明确顺序处理：先保留意图，在获得执行资格后读取最新状态、校验条件并构造候选，再提交
mutation。不要在按钮点击时提前生成多个完整替换快照，随后遇到 `busy` 就原样重试；较晚
快照可能覆盖前一笔已经成功的修改。其他直接修改 provider 状态的入口也必须遵守同一边界。

例如两次“增加数量”应依次基于当时状态生成候选，而不是都把旧值加一后提交。队列容量、
重复意图、失效条件和等待期间的 UI 由项目决定；Coordinator 不自动排队、合并或重试业务。

项目应以同一 Transaction Operation 的类型化终态发布确认结果，使用
`await operation.wait_result_async()` 同时处理立即拒绝与异步完成。候选已应用到内存、动画
播放完成或页面已关闭，都不能证明写入成功。已知失败还须检查是否存在 rollback failure；
`outcome_unknown` 必须进入下节的对账流程，不能作为“未提交”依据再次执行业务意图。
页面结束只影响结果展示资格，不撤销已经接纳的存档事务或改变其物理结果。

需要防止奖励、购买结果或网络回调重复应用时，由项目定义稳定的业务操作 ID，并把去重记录
与对应状态变更纳入同一次持久化候选。重试前检查该记录；不能把临时请求 ID、页面 scope
或回调次数当作跨重启幂等证明。外部支付、云端写入等副作用还需要各自的确认与幂等协议，
本地事务成功不等于外部系统已经确认。

## 结果未知与对账

### 购买、领奖与消耗的组合

以下是项目服务的组合约定，不要求引入另一套框架事务、全局 Manager 或演示场景。配置快照提供规则，项目状态提供事实，Coordinator 负责一次候选的本地持久化结果。

| 意图 | 获得执行资格后检查 | 同一候选中持久化的变更 |
|---|---|---|
| 用游戏内货币购买 | 商品仍可购买、数量合法、库存空间与余额充分 | 扣款、增加物品、业务操作 ID 与结果摘要 |
| 领取任务奖励 | 任务已完成、奖励资格有效、该次领取尚未登记 | 奖励到账、已领取标记、业务操作 ID 与结果摘要 |
| 消耗物品 | 物品身份有效、数量充足、目标仍接受该操作 | 扣除数量、应用目标状态、业务操作 ID 与结果摘要 |

建议项目服务按以下顺序处理：

1. 在按钮或网络入口记录业务意图及稳定操作 ID，只保存商品/任务/目标身份和必要参数，不提前计算完整存档替换值。账号、角色或活动周期改变时，重新验证该意图是否仍适用。
2. 在项目的有限意图队列取得执行资格。此资格应覆盖所有会修改同一业务状态的项目入口；Coordinator 的 `busy` 拒绝不等于替项目排队。
3. 读取当前活动 Profile 和最新状态，检查业务去重记录。相同 ID、相同意图返回已确认结果；相同 ID 配上不同意图必须拒绝。记录的保留时间和清理条件由项目按最长重试窗口确定，不能仅因页面关闭而删除。
4. 持有同一个 `GFConfigSnapshot` 完成价格、奖励和引用查询，并记录配置摘要。是否接受排队时的旧报价、是否强制使用最新版本，由项目明确规定。快照不能替代服务端支付验证或授权。
5. 构造全部受影响 section 的候选，把业务去重记录和业务变化放入同一 `GFSaveProfileMutationRequest`，提交 `mutate_and_persist()`。涉及未知内容保留时，沿用 Provider 的[保留政策与显式删除](save-payload-retention.md)，不手工拼接隐藏字段。
6. 等待同一个 Operation 的最终结果。确定提交后才发布“购买成功/领取成功”，更新确认后的提示、红点与奖励表现。已知失败按结果处理回滚失败；`outcome_unknown` 保留原业务 ID 和对账资格，待严格恢复后检查持久化去重记录，不能当作失败再发一笔奖励。

任务“完成”和奖励“已领取”应分别建模。`GFQuestUtility` 的完成事件可以触发项目意图，奖励确认仍由上面的持久化事务决定。恢复任务快照不重放奖励；周期任务把明确的周期 ID 纳入领取身份，不能仅靠本机日期或任务 ID 去重。

UI 可用 `GFUILoadingUtility` 的 Lease 表达等待，并在页面销毁或等待结束时释放。UI owner 结束只撤销展示资格，不能撤销已接纳的存档写入；对账与业务结果仍由项目服务持有。红点通过 `GFUIBadgeUtility` 接收项目重新计算的叶子值，不应另存一份可独立发奖的“可领取”权威。

需要云同步时，先确认这笔本地事务，再按[Save 文档同步](cloud-sync.md)上传冻结文档。业务去重 ID、同步 operation ID 和本地 generation 分别解决业务重复、远端提交查证和本地版本确认，不能互相替代。外部支付或服务器发奖需要项目服务端自己的幂等记录与确认协议；本地事务并不使跨系统副作用自动原子化。

### 保留未知结果

写入超时、释放中仍有物理写入等无法证明是否提交的情况返回 `outcome_unknown`，并交付
一次性的 `GFSaveProfileReconcileLease`。Coordinator 此时冻结整个 provider domain：
不发布新的活动身份，不执行反向回滚、自动重试或补偿写，也拒绝新的 activate、switch、
bootstrap、adopt、bootstrap/adopt-and-switch、mutation 和直接原语。否则磁盘可能已经
保存候选状态，而内存又被静默改回旧状态。

该 Profile 仍有排队或可能落盘的写入时，`GFSaveProfileReconcileLease` 保持 waiting。
此时调用 `reconcile_profile()` 返回 `reconcile_pending`，Request 可留待稍后使用。
全部写入停止后，lease 进入 ready。后端直接报告终态 `OUTCOME_UNKNOWN` 且没有其他写入时，
事务可以立即交付 ready 的 lease。此时域继续隔离，等待调用方显式对账。

项目随后用同一 lease 和 Request 再次调用 reconcile。Coordinator 此时才 claim Request，
严格重读 lease 记录的 reconcile Profile；读取和全部 provider 应用成功后，才解除 fence
并从该 Profile 重建活动身份。读取或应用失败后可凭同一 lease 重试。成功对账后，新读取与
flush 从已采用的持久化状态开始，最近确认写入的 generation 仅在取得写入成功证据时推进。
下一次保存继续分配新的 generation。Request 只携带本次严格读取的 context 与 result metadata，
通过 `GFSaveProfileReconcileRequest.create()` 隔离，预算和拒绝规则与普通 Save Request 相同。
不接受“已提交/未提交”布尔结论、可执行 patch 或恢复回调。Switch 的源 flush 结果未知时，
reconcile Profile 固定为源 Profile，原目标不会在迟到成功后自动继续；项目需要重新发起
一次新的 switch。对账成功前 lease 保持 domain 所有权，错误 domain、过期或重复消费均
返回显式失败。

## Architecture 生命周期

需要在首个运行场景开放前恢复存档的项目 System，应声明
`GFSaveProfileTransactionCoordinator` 为必需 Utility，并在 `begin_activation(scope)`
中把 activate/switch/bootstrap/adopt 及 bootstrap/adopt-and-switch Operation 的唯一终态桥接到
`GFAsyncCompletion`。不要手动轮询 `architecture.tick()`；依赖 DAG 会继续推进
Coordinator、Save Profile 与 Storage 的本地依赖闭包。

Quiesce 先关闭 Coordinator 的新事务准入，再等待已接纳事务、底层 Profile 原语和仍持有
路径所有权的迟到写入收敛。关闭期间只保留一个窄例外：已经持有的 ready Reconcile Lease
可作为 closure continuation 发起严格重读，从而解除既有 fence；它不能创建新业务事务，
waiting lease 也仍须先等待物理尾部收敛。同步 `dispose()` 只用于无法等待的最终释放：未开始事务进入
`disposed`，无法证明的写入保持 `outcome_unknown` 与诊断证据，不能伪装成已回滚。
Dispose 会立即撤销 manager capability；已经完成 Storage 读取但尚未应用的 strict load 会
在触碰 Provider 前终止，正在 Provider apply 回调中的读取会在回调返回后复核 capability
并逆序恢复，避免迟到读取在 Coordinator 终态之后改写权威内存。
项目可控退出、账号登出或运行域替换应等待 Architecture 的类型化异步关闭。

## 项目责任边界

框架不内置槽位数量、账号到路径映射、自动覆盖政策、损坏文件备份、云端冲突合并、
存档选择 UI、业务字段 schema 或跨 section 业务校验。项目负责构造 Profile 与 provider、
选择目标身份、生成 mutation、决定何时重试 reconcile，并决定何时把失败展示给用户。
Coordinator 只提供可复用的活动身份和事务安全边界，不把任何一种游戏流程固化为默认策略。

云端同步应使用项目显式定义的字段投影、版本和冲突策略。可上传字段不自动等于全部本地
section；本机设置、缓存、瞬时状态和不需要同步的数据应按项目合同分别处理。云端候选
仍须经过业务校验和本地事务边界才能成为权威状态，不能在同步回调中直接改写 provider。
需要保留未知云字段时，由项目的云文档协议表达；本地 unknown-section 政策不会自动成为
云合并规则。GF Save 不提供云同步协议，也不统一采用“取较大值”等业务合并政策。

完整 primitive 状态机与失败矩阵见
[Save Profile 运行时编排决策](save-profile-adr.md)，单 Profile 保存与读取用法见
[Save Profile 运行时](save-profile-runtime.md)。
