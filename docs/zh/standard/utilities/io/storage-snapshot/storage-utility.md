# 本地存档管理器

`GFStorageUtility` 是基于 Godot `user://` 的本地持久化工具。它把调用方提供的 portable logical path 映射到 Storage root 内的私有 family namespace，通过分片 catalog、双向 owner 记录和 opaque UUID family 管理字典与 `Resource`，并在读取时执行 codec 解码、完整性校验、事务恢复和版本迁移。字典读取统一返回 `GFStorageReadResult`，调用方必须检查 `ok`，不能再用空字典猜测“合法空载荷”还是“读取失败”。需要用持久 token 判断摘要缓存是否过期时，可显式启用 [已提交版本](committed-revisions.md)；默认 layout schema 1 保持原有读写行为。

底层 storage 不作为项目槽位门面。项目需要槽位工作流时，应由项目自有的 slot adapter 把槽位身份映射到可配置文件名，再通过 `GFStorageUtility.save_data_group()` 让数据与 metadata 同事务落盘；标准层不规定槽位编号、命名、预览字段或 UI 语义。

`GFStorageCodec` 提供 JSON/Binary 编码、可选压缩、SHA-256 完整性校验、轻量 XOR 混淆和框架存储元信息。物理文档只接受当前 schema 和精确字段集合，业务数据始终位于独立 `payload`，即使包含 `__gf_storage_document`、`payload`、`data` 或 `_meta` 等相似键也会完整往返。未知物理字段、错误格式、未来版本、缺失完整性摘要或摘要不匹配会产生明确失败结果，不会回退成另一种格式继续猜测。这里的混淆只用于降低误编辑概率，不能用于保护敏感数据。

同时原生支持 Godot 的 `Resource` 类型保存，例如 `.tres` 或 `.res`。Resource logical path 必须带有 1 到 16 字节的 canonical lowercase 扩展名；无扩展名或无法稳定映射的扩展会在 claim 前被拒绝。读取 Resource 会进入 Godot `ResourceLoader`，因此默认关闭；项目必须先显式启用 `allow_resource_loads`，配置 `allowed_resource_load_type_hints` 与扩展名 allowlist，并用存储路径策略收窄加载边界。`load_resource()` 会在加载后再次确认实际资源实例匹配 `type_hint`，这个入口只面向项目生成或项目已确认来源与格式的本地文件，不是沙盒化的资源导入器；对用户下载、导入或可被篡改的资源，项目层应先做来源检查、格式转换，或改用纯 `Dictionary` / JSON 载荷。

`GFStorageCodec` 的 JSON 格式会自动通过 `GFVariantJsonCodec` 把 Vector、Color、PackedArray、AABB、Transform 和 `NaN` / `INF` / `-INF` 等值转换为 JSON 安全标记，再在读取时恢复为 Godot Variant；不会把非有限值直接交给 `JSON.stringify()` 后静默变成 `null`。若编码超过 Variant 遍历预算，codec 会把它视为编码失败，`GFStorageUtility` 的同步与异步事务都会拒绝提交并保留已有文件，不会把内部 `TraversalLimit` 标记当作业务存档落盘。需要保存 Resource 或 Node 引用时，仍应使用 `GFVariantReferenceCodec` 的显式引用标记，或由 SaveGraph 属性序列化器代为处理。

字典读写的物理文件与解析前明文默认各受 64 MiB 正整数预算限制，预算拒绝不提交本次新存档；配置与恢复边界见[读写预算与失败恢复](read-results.md#读写预算与失败恢复)。异步读取同样返回 `GFStorageReadResult`；大型结果需要单个消费者领取时，可显式使用 `load_data_owned_request_async()`，普通读取保持副本与广播行为。两种入口的选择、一次性领取、取消和释放规则见[读取结果与副本隔离](read-results.md)。

JSON 完整性摘要覆盖实际序列化的类型标记和数值。标量、普通数组和字典中的 `INF` 与 `-INF` 保留各自的符号，即使开启 `normalize_json_numbers` 也如此。该选项可将交付给调用方的有限小数按近似整数归一，摘要仍校验正文中的数值。严格读取时，旧摘要若按不同的数值表示计算，会报告 `ERR_FILE_CORRUPT`。受影响的数据包括丢失符号的无穷值，以及曾被舍入为整数的小数。

直接调用 `GFStorageCodec` 的 JSON 编码、底层序列化或 checksum 入口时，字典键和值都会先通过 `GFVariantJsonCodec` 的默认有界完整性检查，再进入递归排序或数字归一化。循环引用、不支持的值和遍历预算超限会返回编码失败，不会生成部分 bytes 或 checksum；共享但无环的集合仍可编码。结构预算与最终明文字节预算分别执行；checksum 的 JSON 标记规范树可能比原始载荷更大，原始图通过不代表该树也通过，无法完整生成摘要时整次编码失败，不会交付空 digest 文件。

如果确实需要把受控 `Resource` 属性图编码成字典，再使用 `GFSafeResourceCodec` 与 `GFSafeResourceCodecPolicy`。默认策略不会实例化任何对象，项目必须显式允许类、脚本路径和外部资源路径：

```gdscript
var policy := GFSafeResourceCodecPolicy.new()
policy.allow_class("Resource")
policy.allow_resource_path("res://data/*.tres")

var encoded := GFSafeResourceCodec.encode(my_resource, policy)
var decoded := GFSafeResourceCodec.decode(encoded.data, policy)
```

安全 codec 只处理 allowlist 内的存储属性、集合、重复引用和可选外部资源路径。类型化 `Array` / `Dictionary` 会连同元素、键和值的类型约束一起往返；类型约束引用脚本时，该脚本路径及脚本的原生基类都必须分别进入 policy 的脚本与类 allowlist。解码还会拒绝非正数、非整数或重复的对象编号，并通过报告式属性写入返回类型不匹配，而不是把伪造值直接交给对象。`max_items` 同时是处理预算：Array 的元素、Dictionary 的键和值以及 Object 的属性值会在扫描或暂存完整容器形状前按直接子节点基数预检；嵌套节点仍在递归入口逐项消费预算。

它不注册 Godot ResourceFormatLoader/Saver，不执行表达式，也不把未知内容变成可直接使用的对象；面对用户下载内容或网络载荷时，应先在项目层完成格式收窄和风险处理。成功解码出的非 `RefCounted` 对象（例如 `Node`）由调用方负责持有和释放。allowlist 内脚本在附加时仍会按 Godot 语义执行初始化，因此只应允许项目已信任的脚本；失败清理会回滚 codec 已写属性并释放本次创建的对象，但不能撤销脚本初始化对外部系统产生的副作用。

## 项目级存档聚合

`GFStorageUtility` 只负责把项目给出的载荷可靠落盘，不提供全局 SaveSystem、业务模块注册表或固定存档目录规范。项目可以在自己的 System、Installer、slot adapter 或存档服务中收集多个 Model、Domain 容器、运行时快照和项目配置，再把聚合后的字典交给 `save_data()` 或 `save_data_group()`。

这种聚合结构应由项目定义，例如 schema 版本、玩家资料、世界状态、设置、统计和自定义预览字段。GF 侧只承诺通用机制：路径安全、事务恢复、codec、checksum、压缩、多文件事务、Resource 存取和 `register_migration()` 版本迁移。模块优先级、业务字段含义、奖励发放、云同步账号隔离、平台加密和冲突策略都应留在项目层或独立插件。

大型载荷推荐拆成两段：先用项目自己的分帧流程生成纯 `Dictionary`，或调用 `GFArchitecture.get_global_snapshot_async()` 并在 `ok == true` 后取出 `snapshot`，再交给 Storage 执行器预检、物化、编码和落盘。不要把 Architecture 的 Result 外壳或失败结果当作存档载荷。`GFStorageUtility` 的执行器只处理已经生成的纯 Variant 图，不会遍历场景树、读取 `Resource` 或调用业务对象；这一约束在线程和协作式模式下相同。

`save_data_async()` 与 `save_data_request_async()` 是安全的普通入口：它们会在请求入队时深复制 `Dictionary`，调用方可以继续使用原值。
已经通过分帧流程独占大型载荷，并且希望避免再次主线程深复制时，才使用 `GFStoragePayloadTransfer` 与 `save_payload_request_async()`：

```gdscript
var payload: Dictionary = await _build_owned_payload_over_multiple_frames()
var transfer := GFStoragePayloadTransfer.take_ownership(payload)
# take_ownership() 成功后必须放弃 payload 及其全部嵌套 alias。
payload = {}

var operation := storage.save_payload_request_async("profile.json", transfer)
# 等待物理收尾再决定重试或释放；调用方停止观察不等于写入已停止。
var result: GFStorageAsyncResult = await operation.wait_physical_result_async()

if not result.is_successful():
	# 仅在句柄允许领取失败载荷时复用所有权，不从已转交的 payload 重建别名。
	var retry_transfer := operation.reclaim_failed_payload()
	if retry_transfer != null:
		_schedule_bounded_retry(retry_transfer)
	else:
		transfer.release()
else:
	transfer.release()
```

这条入口采用逻辑 move，不做深复制，也没有公开 payload getter。调用成功后，生产者必须
永久放弃源 `Dictionary` 及全部嵌套 `Array` / `Dictionary` alias；GDScript 不会替框架
执行语言级 move，继续访问这些 alias 会破坏跨异步执行边界的只读不变量。

首次合法请求会冻结 Storage 实例、原样合法的 portable logical path、canonical target file-family identity
和 codec options；Utility 的存储目录或 codec 配置发生变化后，旧 transfer 不会漂移到
新目标，也不能伪装成同一 retry binding。同一 transfer 可以让超时后仍在运行的
detached attempt 与有界重试分别取得只读 lease；重试复用同一个逻辑 Snapshot，不重新
遍历业务对象，也不重新复制完整载荷。失败句柄只允许通过
`reclaim_failed_payload()` 归还同一个 opaque transfer 一次；整个重试 generation
结束后，所有者必须调用 `release()`。如果仍有 attempt 活动，载荷会延迟到最后一个
lease 收敛后再清空。

Storage 执行器会在本次新写入的编码以及 temp、marker、final 事务提交副作用前检查图深度、
值数量、估算原始字节数、支持的 Variant 类型、typed container 约束、集合循环和非有限
数值，再物化隔离副本。当前硬上限为 128 层、1,000,000 个值与 64 MiB；Dictionary
使用逐条迭代，不会先物化完整 key snapshot。Packed Array 的每个元素都会计入值预算，
其固定宽度或字符串内容同时计入字节预算；需逐项检查有限性的 Packed
Float/Vector/Color 也必须先通过预算才能开始扫描。携带 Object、Resource 或 Script
类型元数据的空 typed Array/Dictionary 同样会被拒绝，不能借空容器把对象约束带入
执行器。

启动前的既有事务 recovery 与 layout 初始化属于独立前置生命周期，不受这条“新写入尚未
提交”的保证覆盖。同步与异步写入都先原子发布不可变 prepare record，再创建 candidate；
只有 final 已完成切换后才发布独立、不可变的 commit evidence。单文件入口发现经过交叉
校验的多文件 record 时，会先核对并恢复完整成员集合，再开始该成员的异步 I/O。只有完整
commit evidence 集合才提交新代次；部分 prepare、部分 commit、部分证据清理和 rollback
重试都按物理状态与每成员 `had_final` 快照收敛，任何歧义、损坏或缺失恢复证据都失败关闭。
若进程在 commit evidence 已落盘但 cleanup 尚未完成时退出，后续 recovery 会保留新 final，
而不是把已提交代次误判为回滚。`dispose()` 会先关闭新的异步 admission，
再 drain 活动 attempt 并拒绝终态回调中的重入提交，所有 transfer lease 仍须在终态前收敛。
`GFStorageAsyncResult.get_write_failure_kind()` 区分请求、载荷、编码、线程、生命周期和
IO 故障；`get_write_validation_report()` 只暴露有界的结构索引、类型和预算计数，不
返回载荷 key/value，也不返回可离线关联 key 的 digest。调用方应根据这些类型化证据
决定是否重试，不能把不可持久化载荷当成临时 IO 故障。

## 基础用法

```gdscript
var storage := Gf.get_utility(GFStorageUtility) as GFStorageUtility

# -- 字典与多文件事务 --
storage.save_data("profile.json", {"player_hp": 100})
storage.save_data_group({
	"slots/1/data.json": {"player_hp": 100},
	"slots/1/meta.json": {"display_name": "手动槽位 1"},
})

var read_result := storage.load_data("profile.json")
if not read_result.ok:
	push_error("Load failed: %s" % read_result.error)
	return
var profile: Dictionary = read_result.payload

# -- Resource 存档 --
var my_res := Resource.new()
storage.save_resource("my_custom_resource.tres", my_res)

# 仅加载项目自己写入或已确认来源与格式的资源文件。
storage.allow_resource_loads = true
storage.allowed_resource_load_extensions = PackedStringArray(["tres"])
storage.allowed_resource_load_type_hints = PackedStringArray(["Resource"])
var loaded_res := storage.load_resource("my_custom_resource.tres", "Resource")
```

## 异步执行模式 {#async-execution-mode}

`async_execution_mode` 通过 `GFStorageUtility.AsyncExecutionMode` 显式选择异步请求的执行器，不会把同一个请求静默改成调用栈内的同步 I/O：

- `AUTOMATIC` 默认按 Godot feature tag 解析能力：带 `threads` 的构建使用线程执行器，`nothreads` Web 导出以及其他不具备 `threads` 能力的运行时使用 cooperative 执行器。
- `THREADED` 强制创建线程；在无线程运行时，`begin_activation()` 以 `ERR_CANT_CREATE` 确定性失败。只要尚未入队合法异步请求，失败后仍可改为 `COOPERATIVE` 并重新激活。
- `COOPERATIVE` 不创建 `Thread`，由生命周期 `tick()` 在主线程推进。请求 API 只入队。执行器接纳请求时取得对应的 family 锁，最早在下一次 `tick()` 执行。每轮最多推进一项，回调重入 `tick()` 不增加本轮次数。
- 独占读取暂停[分帧校验](read-results.md#协作校验与耗时诊断)时，可以再接纳队列中最早的另一文件任务。两项轮流推进，仍各自持锁。同一 family 的后续请求按 FIFO 等待。两项都暂停时，第三项要等到有空位。这样最多同时保留两份校验中的解码结果，每份分别受读取与交付预算约束。等待期限始终计入排队时间。
- 应在首个合法异步请求前设置模式。请求入队时模式冻结，之后的赋值被拒绝。`max_async_thread_count` 只影响线程模式。
- 协作模式不会把 codec 或文件 I/O 自动切成可抢占片段，单个大型 I/O 仍可能占用一帧。`wait_for_async_tasks()` 同步排空全部队列。`dispose()` 取消尚未接纳项，并同步推进已接纳的任务到物理终态。
- 两种执行器共用请求身份、同 family FIFO、caller/物理双终态、取消/deadline、事务恢复、settling ownership、quiesce 和迟到诊断。`worker_accepted` 兼容字段表示所选执行器已接纳请求，不保证创建过 Godot `Thread`；已接纳请求继续持有 family 锁到物理终态。

## 异步请求身份

简单调用方可以继续使用 `save_data_async()` / `load_data_async()` 和全局完成信号。需要把
终态精确关联到一次请求的协调器、自动保存服务或并发调用方，应使用请求句柄。删除与
family reset 没有全局完成信号，必须分别使用 `delete_file_request_async()` 与
`reset_file_family_request_async()` 返回的请求句柄：

```gdscript
var operation: GFStorageAsyncOperation = storage.load_data_request_async("profile.json")
# 分类恢复政策须在物理结果上判断，不能把所有失败都当作存档损坏。
var async_result: GFStorageAsyncResult = await operation.wait_physical_result_async()

if not async_result.is_successful():
	var read_failure := async_result.get_read_result()
	match read_failure.failure_kind:
		GFStorageReadResult.FailureKind.NOT_FOUND:
			_initialize_new_profile()
		GFStorageReadResult.FailureKind.CORRUPT:
			_offer_recovery(read_failure)
		_:
			_report_storage_failure(read_failure)
```

删除句柄使用 `GFStorageAsyncOperation.OPERATION_DELETE`，其 `GFStorageAsyncResult` 只携带
`GFStorageDeleteResult`，不会同时伪装成读或写终态：

```gdscript
var delete_operation := storage.delete_file_request_async("profile.json")
var delete_async_result: GFStorageAsyncResult = await delete_operation.wait_physical_result_async()

var delete_result: GFStorageDeleteResult = delete_async_result.get_delete_result()
if not delete_result.is_successful():
	match delete_result.get_failure_kind():
		GFStorageDeleteResult.FailureKind.NOT_FOUND:
			_pass()
		GFStorageDeleteResult.FailureKind.CONFLICT:
			_report_storage_conflict(delete_result)
		_:
			_report_storage_failure(delete_result)
```

每个 `GFStorageAsyncOperation` 都持有唯一 request ID、规范文件名、操作类型和 exactly-once
终态，`GFStorageAsyncResult` 是该请求身份与读、写、删除或 reset 结果的不可变终态快照。不得用文件名或
`last_load_result` 猜测某个句柄是否完成；同一文件可以存在来自不同调用方的多个排队
请求。同步拒绝的非法请求也会返回已失败句柄，不会留下永不完成的等待。

### Caller 与物理双终态

`GFStorageAsyncOperation` 在兼容的物理终态之外增加了独立 consumer 终态。既有
`completed`、`is_pending()`、`is_completed()` 与 `get_result()` 始终只表示物理请求是否已经
结算；它们不会因为 owner 释放、deadline 或调用方停止观察而提前完成。新的
`caller_completed`、`is_caller_pending()`、`is_caller_completed()` 与 `get_caller_result()`
表示当前 consumer 是否已经得到确定结果，或已经安全离开等待。未传 options 的请求仍有
caller 轴，但 caller 终态会跟随物理终态，不增加额外生命周期约束。

需要限定 consumer 生命周期时，通过
`GFStorageAsyncRequestOptions.create(owner, cancel_token, timeout_msec)` 创建有效选项，再把它
作为 typed request 方法的最后一个参数。选项只弱持有 owner，token 为只读取消信号，timeout
使用 Utility 的单调时钟且 `0` 表示不设 deadline；直接 `new()`、空 owner 或负 timeout 都是
无效配置。Node 仅退出 SceneTree 不等于 owner 已释放；需要离树即取消时，应显式绑定由项目
生命周期驱动的 cancellation token。

弱 owner 释放也会提交并通知 caller 终态，所有等待者都会恢复。使用
`await operation.wait_caller_result_async()` 等待观察终态，使用
`await operation.wait_physical_result_async()` 等待实际结算；两者都支持已完成请求和重复等待。
`GFStorageOwnedRead.wait_result_async()` 只返回诊断，不领取 payload。

终态通知是请求事实，不保证原页面仍有展示资格。业务回调或等待后的代码应检查目标仍存活、
作用域仍有效及请求身份仍匹配，再更新 UI；owner 失效不会吞掉信号，也不会证明写入没有发生。

caller 生命周期触发时，框架先区分请求是否已被所选执行器接纳：

- 排队请求若能在执行器接纳前移除，会得到真实物理取消。`GFStorageAsyncResult` 的
  `SettlementKind` 为 `CANCELLED`、Error 为 `ERR_SKIP`，并且不会伪造 read、write 或 delete
  领域结果；caller 同时得到包含该物理取消结果的
  `GFStorageAsyncCallerResult.Status.PHYSICAL_SETTLED`。
- 已接纳的 load 没有持久化副作用，caller 终态为
  `GFStorageAsyncCallerResult.Status.CANCELLED`；已接纳的 save/delete/reset 可能已经产生持久化
  副作用，caller 终态为 `GFStorageAsyncCallerResult.Status.OUTCOME_UNKNOWN`。
  这两种情况都只停止当前 consumer 的等待：执行器活动记录、family 文件锁与 settling
  ownership 会保留到物理终态写入，不能让同文件 follower 越过结算边界。线程模式还会
  保留线程槽到真实线程退出；cooperative 模式会在后续 lifecycle tick 完成已接纳任务。

同一调度轮先收割已经可观察的物理终态，再仲裁显式取消、token、owner 与 deadline，因此已经
可观察的物理终态优先；否则首个 caller 结束原因获胜。物理先完成时，Operation 先写入两条
终态，依次发出 `completed`、`caller_completed`。caller 先完成时只发出
`caller_completed`，晚到物理终态随后仍恰好发出一次 `completed`，不会改写或重发 caller
终态。`dispose()` 会把尚未接纳的排队请求按真实取消结算，并同步 drain 已接纳执行器工作后
返回真实物理结果；不会在物理执行收敛前释放活动配额或 family 锁。

`GFStorageUtility.get_late_settlement_diagnostics()` 按物理结算顺序保留最近 64 条 caller-first
记录，返回顺序为最旧到最新，ring 在 `dispose()` 后仍可读取。每条记录使用精确 29 字段
schema：

```text
consumer_id, request_id, operation, file_name,
caller_status, caller_end_kind, caller_reason, caller_completed_msec,
worker_accepted, physical_cancel_requested,
settlement_kind, physical_ok, physical_error_code, physical_completed_msec,
late_duration_msec, read_failure_kind, write_failure_kind, delete_failure_kind,
delete_existing_member_count, delete_removed_member_count,
delete_remaining_member_count, delete_failed_member, reset_failure_kind, reset_source_kind, reset_failed_phase, reset_retired_member_count, reset_recreated_member_count, reset_remaining_evidence_count, reset_failed_member
```

诊断不包含读 payload、待写 payload、write report、Storage root、opaque family ID 或私有物理
路径；不适用的类型化字段固定为 `-1`。它用于对账和运行诊断，不替代 Operation 的物理终态。

`GFStorageDeleteResult.FailureKind` 把删除终态分为 `NONE`、`INVALID_REQUEST`、
`NOT_FOUND`、`CONFLICT`、`THREAD_START_FAILED`、`UNAVAILABLE` 和 `IO_FAILED`。
`NOT_FOUND` 表示精确 family 尚未 claim，或已 claim family 已没有任何可变成员；它不等同于
“final payload 不存在”，因为只有 markerless sidecar 的精确 family 仍可被成功清理。
`get_existing_member_count()`、`get_removed_member_count()` 与
`get_remaining_member_count()` 只统计本次可变 family 成员，始终满足
existing = removed + remaining，且每项最多为 8；`get_failed_member()` 只返回 `NONE`、
`FAMILY_METADATA`、`BACKUP`、`TRANSACTION_EVIDENCE`、`CANDIDATE`、`RESOURCE_STAGE` 或
`FINAL` 这类有界语义分类，不暴露 Storage root、opaque family ID 或私有文件名。调用方可以
据此区分“没有目标”“删除前发现冲突”和“已经删除部分 sidecar 后发生 IO 故障”，但不能用
这些计数重建或直接管理物理布局。

9.0 的物理存储文档是有意收紧的契约，不会把旧明文 JSON 或旧 envelope 当成当前格式。需要保留既有玩家数据的项目应在升级发布前使用独立、版本锁定的一次性导入器读取旧文件，验证后写成当前文档，再移除导入入口；不要在主读取路径长期保留格式猜测。

`save_data_group()` 要求所有成员本身已经是唯一 portable logical identity；`group/a.json` 与 `group//a.json`、大小写别名或反斜杠输入不会被偷偷归一，而是在任何 claim 或写入前被拒绝。事务 record 带版本、transaction id、精确排序成员、opaque family ID、每成员原 final 状态和数量上限，恢复时磁盘证据只能引用 catalog 已授权的精确 family，不能扩大到请求范围之外。提交失败会按同一 family 集合恢复备份，并在物理状态确认收敛前保留恢复证据。

## 文件管理

运行时文件管理只公开 logical API：`has_file()` 判断 committed payload，`list_files()` 从 catalog 投影 logical identity，`query_catalog()` 同时报告查询状态与结果完整性，`delete_file()` 同步删除一个精确 family，`delete_file_request_async()` 返回逐请求 typed handle 并让物理删除由所选 Storage 执行器完成；受控的破坏性恢复使用 `create_family_reset_authorization()` 与同步/异步 family reset。框架不再公开 Storage 物理根、目录创建或嵌套目录开关；logical 目录只是 selector，不对应调用方可管理的物理目录。项目 slot adapter 应使用受控模板与 logical API，不能扫描或拼接内部事务、备份和 family 路径。

同步与异步删除共享同一套 fail-closed family executor。删除不会在开始前自动执行事务
recovery 或 repair，也不会把冲突证据改写成可删除状态；执行器会重新验证冻结的 logical
identity、catalog 与 owner 互证，以及四个事务证据位置。有效的、只引用该目标的精确单成员
prepare/commit evidence 可以随 family 删除；没有 marker 但可由该 opaque family 独占证明的
candidate、backup 或 Resource stage 也可以删除。引用多个成员的 group evidence、损坏 record、
pending/final 不一致、prepare/commit 身份不一致或任何无法证明精确 family 所有权的状态都会以
`CONFLICT` 在首次删除前失败关闭，不会借删除入口扩大恢复或清理范围。

通过授权后，成员按 `backup → prepare.pending → prepare → commit.pending → commit → candidate →
resource stage → final` 的固定顺序删除。执行在首个 IO 失败处停止，不回滚已经删除的 sidecar；
final 始终最后删除，因此失败结果可以通过 removed/remaining 计数与粗粒度 failed member 精确表示
部分进度。成功删除仍保留 immutable catalog/owner tombstone，同一 logical identity 不会在以后映射
到另一个 family。损坏 family 的破坏性恢复、来源绑定授权、崩溃重试与异步终态见[显式重置损坏 Storage family](family-reset.md)。

同一 `GFStorageUtility` 对同一 canonical family 的保存、读取、删除和 reset 请求按 FIFO 串行执行。不同 family 可按[执行模式](#async-execution-mode)在线程中并行或跨帧轮转。
同一 Storage root 只允许一个活动 writer Utility 或进程。框架不提供跨 Utility 或跨进程的线性化保证。

`portable-ascii-v1` 不做 `replace()`、`simplify_path()`、大小写折叠或 Unicode 规范化。文件路径由 1 到 16 个 `/` 分隔的 segment 组成，总长最多 255 个 ASCII 字节；每段 1 到 64 字节，首尾必须是小写字母或数字，中间只允许 `[a-z0-9._-]`，并拒绝 Windows 设备名 stem。空字符串只可作为根目录 selector；反斜杠、空段、`.`、`..`、大写、Unicode、控制字符、尾点/空格和非 canonical 输入都在副作用前失败关闭。`.tmp`、`.bak`、`.txn` 只是普通 logical leaf 后缀，各自拥有独立 family，不再与事务 sidecar 冲突。

物理布局固定在 Storage root 的 `.gf-storage/v1` 私有 namespace：框架内部协作者 `GFStorageFamilyStore` 负责冻结 layout manifest 的 path profile 与 identity algorithm；SHA-256 分片 catalog 把 logical identity 绑定到 domain-separated UUID v8 family；family 内 owner 记录反向绑定 logical digest、family ID 和 payload leaf。catalog 与 owner 必须精确互证，错误 shard、未知字段、损坏 record、未知 family entry、无证据 candidate/backup 或事务歧义全部失败关闭。删除 payload 会保留 immutable catalog/owner tombstone，因此同一 logical identity 始终归属于同一 family；`list_files()` 的扫描成本随已 claim identity 数增长，`max_file_count` 只限制返回数量，不是 catalog 工作量预算。

旧版在 Storage root 可见位置写入的文件永远不会被运行时自动收养、读取、列出或删除。由于旧 `.tmp` / `.bak` / `.txn` 可同时是合法业务文件和旧 sidecar，运行时无法安全猜测其所有权；需要导入旧数据时，使用版本锁定的编辑器或离线迁移工具显式读取、验证并写入新 logical API，然后移除迁移能力。

首次 activation、显式 `init()` 或首次合法 I/O 尝试会冻结当前 `save_dir_name`，加载 layout 并全量收敛 catalog 中的事务；损坏 layout 会让 activation 失败并关闭 I/O admission。`begin_quiesce()` 关闭新准入并等待已接纳异步工作排空。`list_files()` 与 `query_catalog()` 还会先等待当前 Utility 的异步任务，再重新执行 root recovery，因而只投影该实例可证明的 committed view。同一 Storage root 只允许一个活动 writer Utility/进程；当前没有跨 Utility 或跨进程 lease，违反 single-writer 约束时不承诺线性化。

这是一条 GF API 的词法身份、catalog ownership 与单 writer 边界，不是宿主文件系统安全沙箱：同进程代码仍可直接调用 `FileAccess` / `DirAccess`。family reset 会对自己将要修改的 private ancestry 执行 no-follow 预检，并在遇到 symlink、junction、wrong-type leaf 或等价重定向时失败关闭，但这不替代平台级隔离，也不阻止其他同进程代码绕过 GF API。涉及不可信宿主环境时，应由平台沙箱和文件系统权限提供实际隔离。需要任意本机路径的可信编辑器或离线工具，应在自己的能力边界内直接使用 Godot 文件 API，不能重新扩大 runtime Storage。

递归枚举默认限制 logical 深度和返回数量，可通过 `list_files(..., { "max_scan_depth": 64, "max_file_count": 20000 })` 调整。扩展名过滤器使用不带点号的 canonical lowercase token，例如 `"json"`；`.json` 会被拒绝。枚举结果可直接交给 `load_data()`、显式启用后的 `load_resource()` 或项目自己的 logical 读取流程。需要区分确认空集合、失败和数量截断时，使用 [catalog 查询状态与完整性](catalog-query.md)。

同步 `load_data()` 会同时记录 `last_load_result`。发生物理读取错误时，两份结果都包含失败操作、文件成员及错误码，各自拥有独立的 `io_diagnostic` 字典。跨进程使用同一存储根、Windows 路径长度和失败位置的读取示例见[进程交接与物理 I/O 诊断](storage-process-handoff.md)。
