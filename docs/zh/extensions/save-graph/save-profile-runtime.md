# Save Profile 运行时

`GFSaveProfileUtility` 用于协调一个项目存档中的多个独立模块。每个模块只实现
自己的 `GFSaveSectionProvider`，Profile 从 provider 清单派生当前文档 schema，
Provider 在主线程协作式生成一次性 Snapshot。`GFSaveProfileStore` 接收准备完成的文档，默认文件实现在 Storage 执行器中完成物化、编码和物理 I/O。

适合使用 Save Profile 的场景包括自动保存、账号进度、背包、任务和设置等多个
长期维护边界需要共享一个版本化文档。只保存单个缓存字典时直接使用
`GFStorageUtility`；需要遍历场景节点时由 provider 把 `GFSaveGraphUtility.gather_section()`
接入一个 section，不要复制 Save Graph 格式。

## 定义 section provider

Provider 必须拥有稳定 `section_id` 和正数 `schema_version`。保存入口实现
`_begin_save_snapshot()` 并返回 `GFSaveSectionSnapshotOperation`；Utility 在主线程
按预算调用 Operation 的 `_advance_snapshot()`。应用失败时，Utility 会把失败
provider 和此前已尝试 provider 按逆序恢复到应用前快照。

```gdscript
## 将项目进度接入一个存档 section；保存 Snapshot 与读取回滚快照分别实现。
class_name ProjectProgressSectionProvider
extends GFSaveSectionProvider

## 借用的项目状态根；Provider 不接管其生命周期，使用前须配置。
var progress: ProjectProgress


## 为固定小型载荷创建完成态 Snapshot；大型数据须用协作分片 Operation。
func _begin_save_snapshot(
	_context: Dictionary = {}
) -> GFSaveSectionSnapshotOperation:
	if progress == null:
		return null
	# 仅适用于固定且很小的载荷。大型载荷必须返回自定义 Operation，
	# 在 _advance_snapshot(step_budget) 中分片构造。
	var owned_payload: Dictionary = progress.to_small_dict()
	# 成功移交后不得再读写 payload 或任何嵌套集合别名。
	return make_completed_snapshot(owned_payload)


## 在读取事务应用前捕获回滚状态，不能用保存 Operation 替代此同步入口。
func _capture_section(_context: Dictionary = {}) -> GFSaveSection:
	if progress == null:
		return null
	return make_section(progress.to_dict())


## 同步应用项目进度；默认回滚也调用此入口，不能放入不可撤销的外部副作用。
func _apply_section(section: GFSaveSection, _context: Dictionary = {}) -> Error:
	if progress == null:
		return ERR_UNCONFIGURED
	var payload_value: Variant = section.get_payload()
	if not payload_value is Dictionary:
		return ERR_INVALID_DATA
	progress.apply_dict(GFVariantData.as_dictionary(payload_value))
	return OK
```

`begin_save_snapshot()` / `_begin_save_snapshot()` 只允许捕获稳定根引用或创建
Operation，不能同步遍历大型对象图。大型 Provider 应继承
`GFSaveSectionSnapshotOperation`，让每次 `_advance_snapshot(step_budget)` 最多消费
传入的 work units，完成后调用 `_complete_snapshot(make_snapshot(payload, metadata))`。
框架无法抢占一次已经开始的 Provider 回调，因此 Provider 还必须保证每个 work unit
本身具有明确上界；不能把全部工作放进一个 unit 后仅返回 `1`。

`make_snapshot()`、`make_completed_snapshot()` 与
`GFSaveSectionSnapshot.take_ownership()` 都采用逻辑 move，不会深复制。成功调用后，
Provider 必须立即放弃源 payload、metadata 及所有嵌套 `Dictionary` / `Array` alias，
不能再读取、修改或提交给其他执行边界。GDScript 没有语言级 move，违反该协议会破坏
Snapshot 跨异步执行边界的只读不变量。`make_completed_snapshot()` 只适合已经独占且固定成本
可移交的小型载荷，不是大型 Provider 的兼容捷径。

默认 `_rollback_section()` 会复用 `_apply_section()`。如果应用过程涉及额外缓存或
可撤销外部状态，应重写该钩子；不可回滚的网络请求、支付或平台副作用不能放进
普通 section 应用。终态中的每个 `GFSaveRollbackFailure` 都分别保存 section ID 和
Godot `Error`，调用方不应解析错误字符串来定位回滚失败。

保存协议不再提供 `_gather_section()` 回退，读取前回滚快照也不再隐式复用保存实现。
需要读取能力的 Provider 必须单独实现 `_capture_section()`；这是为了把协作式保存
Snapshot 与读取事务回滚分成两个清晰的一致性边界。

## 注册 Profile

Save 扩展安装器注册共享的文件服务，并将默认的 `GFFileSaveProfileStore` 按 `GFSaveProfileStore` 契约注册。项目可以提前按同一契约注册自己的后端。独立创建文件版服务时，用 `GFSaveProfileUtility.new().setup(GFFileSaveProfileStore.new(storage))`。在同一 Utility 内，Profile ID 和规范化后的存储标识分别唯一。文件实现把标识解析为既有的相对文件名。

自定义后端实现 `resolve_key()`、`prepare_write()` 和 `read_profile()`。一次准备对应同一代文档，重试使用该材料发起新的请求。在 Godot 主线程用 `GFSavePersistenceOperation.finish()` 发布一次最终结果。工作线程用 `finish.call_deferred(...)` 将结算交回主线程。写入超时但可能仍在执行时保持请求待定，稍后交付真实结算。后端已经停止本次写入、仍无法确认是否已提交时可明确返回 `OUTCOME_UNKNOWN`。读取以 `GFSaveStoreRead` 区分缺失、损坏、未来版本和迁移失败。需要清理损坏记录的后端通过 `authorize_recovery()`、`can_recover()` 和 `recover()` 将恢复绑定到先前读取的目标和版本。

共享 Storage 默认使用 `GFStorageUtility.AsyncExecutionMode.AUTOMATIC`。带 `threads`
能力的运行时会选择线程执行器；默认无线程 Web 导出会选择 cooperative 执行器，因此
Save Profile 可以沿用同一套 Installer、activation、Operation 和事务语义，不需要新增
Save 配置或 API。cooperative 请求不会在 `save_profile()` / `load_profile()` 调用栈内
偷跑同步 I/O，而是由 Storage 生命周期 tick 先接纳、再在后续 tick 执行；单个文件 I/O
不可抢占，可能占用一帧。需要强制线程的项目可以在首个合法 Storage 异步请求前设置
`THREADED`，但无线程运行时会让 Storage activation 确定性失败，Profile 也不会越过失败的
依赖激活。完整模式、冻结和同步 drain 契约见
[本地存档管理器：异步执行模式](../../standard/utilities/io/storage-snapshot/storage-utility.md#async-execution-mode)。

```gdscript
var profile := GFSaveProfile.new()
profile.profile_id = &"project.player"
profile.schema_id = &"project.player.document"
profile.storage_key = "player/profile.sav"
profile.schema_version = 3
profile.providers = [progress_provider, inventory_provider, quest_provider]

var save_profiles := Gf.get_utility(GFSaveProfileUtility) as GFSaveProfileUtility
if save_profiles == null:
	push_error("Save Profile Utility is unavailable.")
	return
var registration: Dictionary = save_profiles.register_profile(profile, migrations)
if not GFVariantData.get_option_bool(registration, "registered"):
	push_error("Player save profile registration failed.")
```

注册成功后，Utility 会编译并持有 profile ID、schema、规范存储路径、provider 清单和
恢复政策。之后修改 `GFSaveProfile` 不会改变运行时定义；provider 的身份和能力字段也
会被永久锁定。需要变更契约时，应等待 profile 空闲后注销，并使用新的
`GFSaveProfile` 与新的 Provider 实例重新注册，而不是复用或修改已锁定 Resource。
注册报告保留完整校验问题以及最终 `canonical_storage_key`，可直接写入诊断。

`GFSaveMigrationRegistry` 仍是唯一迁移引擎。Profile 不提供字段级兼容回退；文档或
section 版本落后时必须存在完整迁移链，未来版本始终拒绝读取。

## 与活动 Profile 事务组合

`load_profile()` 与 `flush_profile()` 是单 Profile 原语，不负责活动槽位、账号身份或
跨 Profile 切换。需要在 Architecture activation 中严格恢复既有存档，或需要原子切换、
显式创建/接管、类型化修改和未知写入对账时，使用
`GFSaveProfileTransactionCoordinator`。完整拓扑、恢复 lease、managed gate 和生命周期
组合见 [Save Profile 会话与事务](save-profile-transactions.md)。

直接使用原语的非 managed Profile 仍可把 Operation 终态桥接到
`GFAsyncCompletion`。`load_profile()` 恢复并应用状态；`flush_profile()` 只保证调用时
捕获的 generation 或更新 generation 已持久化，不能替代读取，也不能发布活动身份。

## 保存、flush 与读取屏障

`save_profile()` 接收一次性 opaque `GFSaveProfileRequest`。Request 把持久化
document metadata、Provider context 和只进入终态的 result metadata 分开；Utility
在 `GFSaveProfileRequest.create()` 中先检查预算与纯数据类型，再复制为请求快照。
Utility 通过 O(1) claim 接管隔离后的引用，不在 `save_profile()` 调用栈内执行 Provider、
构造文档或提交 Storage。`request == null` 表示三个字典均为空。

```gdscript
var request := GFSaveProfileRequest.create(
	{"slot_kind": "auto"},
	{"reason": "checkpoint"},
	{"request_tag": "autosave-ui"},
)
if request == null:
	push_error("Save request metadata is invalid or exceeds the budget.")
	return
var operation := save_profiles.save_profile(&"project.player", request)
```

创建后可以继续读取或修改源字典与嵌套集合，不会影响请求。三个字典共享 64 层、100000
节点、1 MiB 保守计量预算；每个普通节点按 128 字节计量，字符串按每字符 4 字节追加，
Packed 数组按类型及遍历成本计量。这是输入工作量上界，不是编码后的文件大小。
`Object`、`Callable`、`Signal`、`RID`、循环集合、非有限数和超预算输入返回 `null`；
调用方必须检查创建结果，不能把失败的 `null` 当成“空元数据”提交。大型数据仍通过
Provider 的 section Snapshot 分步准备。`load_profile()`、`flush_profile()`、activate 与
switch 的普通元数据也遵循同一预算，输入无效会返回已完成的拒绝操作。

Request 没有 payload getter，只能被成功 claim 一次；重复提交、直接
`new()` 得到的未初始化 Request 会以 `STATUS_INVALID_REQUEST` 拒绝。Profile 不存在、
操作关闭或当前生命周期不允许保存时，Utility 会先拒绝再 claim，因此同一 Request 仍可
提交到合法边界。

后续 `tick()` 才按所有 Profile 共享的 `save_preparation_work_budget_per_tick` 推进准备；
每个 Profile 一轮最多获得 `save_preparation_slice_budget`。
`save_preparation_time_budget_usec` 是软时间预算，只会阻止开始下一个 slice，不能抢占
正在运行的 Provider 回调；设为 `0` 时只使用确定性 work-unit 预算。

同一 profile 只推进一个当前 IO；在途写入期间的多个请求会合并为一次最新 generation
写入。较早句柄只有在覆盖其 generation 的写入完成后才进入终态。物理写入超时后无法
可靠取消时，原请求会 detached 并继续保有路径所有权，因此它可能与后续重试短暂物理
并存，但不再作为状态机的当前 IO。

```gdscript
save_profiles.save_preparation_work_budget_per_tick = 64
save_profiles.save_preparation_slice_budget = 8
save_profiles.save_preparation_time_budget_usec = 2000

# 等待 Operation 终态；outcome_unknown 不能按“磁盘未写入”处理。
var result: GFSaveProfileResult = await operation.wait_result_async()
if not result.is_successful():
	push_warning(result.get_error())

print("prepare_ms=", result.get_preparation_duration_msec())
print("storage_ms=", result.get_storage_duration_msec())
print("prepare_units=", result.get_preparation_work_units())
```

准备完成后，Profile 将文档交给后端的 `prepare_write()`。返回的 `GFSaveProfileWrite` 持有同一代快照，供该代的重试复用。

默认文件后端把文档交给 `GFStoragePayloadTransfer`。Storage 首次 claim 会冻结 Storage 实例、规范文件名、
canonical target file-family identity 与 codec options；写入超时后，同一 generation
的新 attempt 可在旧 detached attempt 尚未结束时从同一个 transfer 取得只读 lease。
所有 attempt 共享同一逻辑 Snapshot，最后一个 lease 结束且 Profile 调用 `release()`
后才释放载荷，重试不会重新遍历 Provider 或重新复制完整文档。

`GFSaveProfileResult` 分开报告 preparation 与活跃 Storage attempt 的累计耗时；重试
等待不计入 Storage 耗时；detached attempt 与重试同时活跃时，各自的活跃区间都会
计入，因此重叠区间会按两个物理 attempt 分别累计。Storage 执行器载荷失败由隔离 Adapter
转换为标准校验报告，并只用文档构造时记录的 Dictionary entry index 推断 section，
不复制 key/value 或任何 key 派生摘要。Save 结果不再携带完整 `GFSaveDocument`，
因此 Save 的 `get_document()` 返回 `null`；只有 load 结果会返回迁移、校验后的文档。
调用方审计 Save 时应读取 generation、request IDs、阶段耗时、校验报告和独立
result metadata，而不是依赖一份额外深复制的完整文档。Save Operation 只保留
result metadata，不保留 document metadata 或 Provider context。

`flush_profile()` 和 `load_profile()` 都捕获调用时的写入屏障。保存会把屏障推进到新分配的 generation。
受管 Profile 显式对账成功后，屏障回到最近确认写入的 generation。此后 flush 可以立即成功，
原写入仍保留 `outcome_unknown`。普通读取遇到失败的写入屏障时不会静默读取
旧文件。最老读取的屏障一旦满足，就会先获得一个调度轮次，避免持续自动保存让已就绪
读取长期饥饿；如果仍有保存等待，服务一个读取后会把下一轮交给保存，避免大量读取反向
饿死保存和 flush。尚未满足的读取仍等待能够覆盖其 generation 的保存。加载、迁移、应用
期间的保存请求会以 `busy` 明确拒绝，避免旧文件覆盖刚应用到内存的新状态。provider 和
状态变更回调中的重入请求会被拒绝；完成信号在状态稳定后发出，因此完成回调可以发起一个
新的非递归操作。

Profile 使用 `GFSavePersistenceOperation` 的实例和请求 ID 匹配完成通知。文件适配器负责将具体的 `GFStorageAsyncOperation` 转换成该操作。其他调用方对同一标识的操作独立结算。
完成信号只在状态机恢复稳定状态后发出，回调可以安全查询快照或释放 Utility。

普通和受管读取都会在进入文档应用及每次 Provider 回调后检查释放状态。在 `APPLYING`
通知、恢复快照捕获或 Provider 应用回调中调用 `dispose()`，会取消尚未执行的应用，
已应用的 section 按逆序恢复；恢复失败仍会明确报告。`begin_quiesce()` 则保留已接纳操作的
收敛过程，不等同于强制释放。

## 恢复政策

`GFSaveRecoveryPolicy` 默认对缺失和损坏文件返回失败。直接管理非 managed Profile 的
项目可以显式选择 `ACTION_USE_CURRENT_STATE`，此时普通读取成功终态会标记 recovered，
但只保留当前内存状态，不删除、替换或自动覆盖原文件。

```gdscript
var policy := GFSaveRecoveryPolicy.new()
policy.missing_file_action = GFSaveRecoveryPolicy.ACTION_USE_CURRENT_STATE
policy.retry_delays_msec = PackedInt32Array([50, 250, 1000])
policy.io_timeout_msec = 10_000
profile.recovery_policy = policy
```

重试只处理策略中列出的临时 `Error`，并使用有限延迟序列和单调时钟。未来 schema、
schema ID 不匹配、迁移失败和 provider 应用失败不进入损坏恢复。读取超时可以安全失败；
写入无法可靠取消，因此超时或写入期间释放会返回 `outcome_unknown`，调用方不得假定磁盘
未发生提交。未知证据按 generation 保存，结果中的 `storage_request_ids` 可用于对账；
同一存储标识已有超时写入仍在执行时，下一代可以准备正文，待旧写入结束后再提交。独立 Profile 通过后续覆盖保存成功清除未知状态。受管 Profile 可在该 Profile 的全部物理写入停止后，凭租约严格重读并应用后端记录。
准备完成后，等待旧写入占用的时间上限同样为 `io_timeout_msec`。到期时，尚未提交的保存返回 `busy` 和 `ERR_TIMEOUT`，尝试数为 0，也没有底层请求 ID。没有更新的保存覆盖目标代次时，对应的 `flush_profile()` 返回相同的失败。旧请求仍持有存储标识，结算后可以重新发起保存。
迟到的完成回调不会改变已经进入终态的操作句柄；如果同一逻辑保存仍在等待或执行重试，
任一覆盖其 generation 的物理写入成功会立即完成该句柄并取消尚未启动的重试。已经启动的
其他写请求继续由 Profile 保有路径直到物理终态，但其后续失败不会翻转已确认的保存成功。

Coordinator 管理的 Profile 不把 `ACTION_USE_CURRENT_STATE` 当成激活授权：严格 activate
会把 missing/corrupt 分别转换为受约束的 Recovery Lease，项目必须显式调用
bootstrap/adopt，且只有写确认后才发布活动身份。Switch 的目标缺失或可恢复损坏会返回
绑定当前来源的 Lease；项目显式调用 `bootstrap_and_switch_profile()` 或
`adopt_and_switch_profile()` 后，Coordinator 会重新 flush 来源，再按需执行来源绑定的
Storage family reset，最后保存目标。目标保存确认前
来源始终保持活动；结构损坏无法获得精确 reset 授权时失败关闭。

未知 section 默认拒绝。`profile.preserved_sections = PackedStringArray(["season_archive"])`
只允许保留清单中的精确 ID，不把它交给 Provider。清单在注册时冻结；没有通配允许或
自动丢弃开关。永久删除分区由显式文档变更或版本迁移执行。每个保留分区仍须满足
原生持久化值契约，并限制为 64 层、100000 个规范编码节点和 16 MiB 规范编码字节。

分区内部的字段与内容条目使用 [载荷保留政策](save-payload-retention.md)。它不会放宽
文档封套、已知字段类型、文档版本或已知分区版本检查。

完整状态机、不变量和失败矩阵见 [Save Profile 运行时编排决策](save-profile-adr.md)。

需要远端同步时，先明确准备 Profile 的同步快照，再成功加载或保存；接线见
[Profile 云端同步](cloud-sync.md)。框架保留文档 metadata 的 `_gf_sync` 键，普通项目请求
不可写入，普通保存会保留已有记录，迁移也必须保持它。内容代际与物理保存 generation
分开，checkpoint 专用写入不代表新的业务内容。
