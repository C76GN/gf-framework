# 后台工作协调器

这一页说明 `GFBackgroundWorkUtility` 如何执行纯数据 CPU/IO 线程任务、合并资源线程加载，并把结果安排回主线程应用。

## 核心模型 (`GFBackgroundWorkUtility` / `GFBackgroundWorkTask`)

`GFBackgroundWorkUtility` 适合真正需要线程执行的“纯数据工作”：解析大型 JSON、生成寻路网格中间数据、压缩/解压缓存、计算导入报告，或把 Godot 的 threaded `ResourceLoader` 请求纳入统一状态面板。它和 `GFJobQueueUtility` 的分工不同：任务队列只保存状态并等待项目消费；后台工作协调器会启动受限数量的 `Thread`，通过显式共享的 `GFResourceBroker` 观察资源加载，并把结果安排回下一次 `tick()` 的主线程应用回调。

```gdscript
var utility: Object = Gf.get_utility(GFBackgroundWorkUtility)
if not utility is GFBackgroundWorkUtility:
	return
var background: GFBackgroundWorkUtility = utility
var captured: Dictionary = GFDataSnapshot.capture(rows_from_disk)
if not captured.ok:
	return
var input_snapshot: GFDataSnapshot = captured.snapshot
var task: GFBackgroundWorkTask = background.submit_cpu_work(
	func(input: GFDataSnapshot) -> Dictionary:
		return GFDeterministicVariantSerializer.hash_result(input),
	input_snapshot,
	func(completed: GFBackgroundWorkTask) -> void:
		# 已回到主线程，可以更新 Model 或界面。
		print(completed.result)
)
```

## 线程数据边界

`submit_cpu_work()` 和 `submit_io_work()` 必须接收已成功捕获的 `GFDataSnapshot`。null 或尚未构造完成的快照立即返回 failed 任务，不创建取消上下文或进入队列。提交只保留快照引用，不递归检查或复制输入；捕获成本由调用方在准备阶段安排，源数据在捕获期间必须稳定。快照可以被多个任务复用。

快照只包含标量、数学结构、PackedArray、Array 和 Dictionary 组成的纯数据，拒绝循环、对象及可执行值。公开 `get_value(path)` 返回选定子树的副本，修改型 worker 显式调用 `copy_value()`。哈希等只读框架消费者可直接接收快照。已删除 `allow_object_payloads` 及可写 `task.input_data`；`task.get_input_snapshot()` 只提供只读快照句柄，排队及运行期间保留，线程物理 join 后释放。取消运行任务不会提前释放输入。

已接受任务会强持有 `RefCounted` worker target，直到对应线程完成 join；主线程 `apply_callback` 的 `RefCounted` target 则持有到任务进入 completed、failed 或 cancelled 终态。这样局部创建的纯数据处理器不会在排队期间提前释放。框架不会据此延长 `Node` 的场景树生命周期：需要节点拥有任务时，仍应由项目在节点退出时取消任务，并让回调只写入仍有效的权威状态。

## 调度、取消与诊断

`clear_all()` 与 `dispose()` 在发布取消、join 和清空期间统一拒绝新任务，重入 `tick()` 不推进执行或应用；释放后的 Utility 永久关闭接纳，普通 clear 完成后可以继续提交。全部原任务先收到取消请求，回调不会改变兄弟任务的首次取消原因。

资源任务可以在 `work_queued` 回调中取消；取消后不会再启动底层请求。进度回调清空工作并提交同路径新任务时，旧轮询只结束原请求的处理，新请求仍会由后续 tick 推进。

资源加载使用 `submit_resource_load(path, type_hint, apply_callback)`。Utility 内相同路径、兼容 `type_hint` 的任务会合并兴趣；共享 Broker 还会让 Asset、Scene 和 BackgroundWork 的相同资源身份复用一个底层 threaded request。取消某个任务只移除该任务兴趣并阻止 GF 侧应用和完成回调；最后一个兴趣离开后才取消当前 Utility 的 Lease，若它也是 Broker 最后一个消费者，已发起请求会进入 drain。若同路径新任务在本地取消记录尚未完成下一次轮询前到达，Utility 会重新取得 live Lease，而不会让新任务继承旧 Lease 的取消终态。

未注入 Broker 时，`submit_resource_load()` 不会建立私有加载通道，而是立即返回
`failed` 任务；`task.result` 为结构化字典，其中 `request_error` 是
`ERR_UNCONFIGURED`、`reason` 是 `resource_broker_not_configured`。该错误码与
调试快照一致，调用方无需从本地化错误文本反推失败类型。

CPU/IO worker 默认使用一参 `(input_snapshot: GFDataSnapshot)` 调用契约。需要协作取消时，显式设置 `options["pass_cancellation_context"] = true`，并让 worker 精确接收 `(input_snapshot: GFDataSnapshot, context: GFBackgroundWorkContext)` 两个参数；`GFBackgroundWorkContext` 与纯数据 payload 分离，以线程安全的只读查询公开 work ID、首次取消原因和一致诊断快照。worker 应在自身有界循环或 I/O 分段之间调用 `context.is_cancel_requested()`，并在观察到请求后尽快返回；首次原因可能是单任务取消、批量取消、`clear_all()` 或 Utility 释放，重复请求不会覆盖它。

用 `context.get_cancel_token()` 取一次线程安全的 `GFCancellationView`，在复制输入和处理各行时共用。视图只放在本次复制的限制和工作线程自己的预算里，不能放进输入快照。下面假定输入是行数组，每行处理都有明确的工作量上限。

```gdscript
var options: Dictionary = { "pass_cancellation_context": true }
var task: GFBackgroundWorkTask = background.submit_cpu_work(
	func(input: GFDataSnapshot, context: GFBackgroundWorkContext) -> Dictionary:
		var token: GFCancellationView = context.get_cancel_token()
		var exported: Dictionary = input.copy_value({ "cancel_token": token })
		if not exported.ok:
			return exported
		var budget: GFExecutionBudget = GFExecutionBudget.new({
			"cancel_token": token,
			"max_steps": 10000,
		})
		var rows: Array = exported.value
		for row: Variant in rows:
			if not budget.consume_steps():
				return { "ok": false, "error": String(budget.get_violation_reason()) }
			process_row(row)
		return { "processed": budget.get_steps() },
	input_snapshot,
	Callable(),
	options
)
```

同一上下文始终返回同一个视图。取消前 `get_cancel_reason()` 为空，`get_cancel_requested_msec()` 返回 0。首次请求固定原因和时间，原因可为 `cancel_work`、`cancel_all`、`clear_all` 或 `utility_disposed`。保留视图不会延长任务或服务寿命。清理后仍能读取它，已正常结束的任务不会被补记为取消。

复制遇到取消时返回 `error_kind = "cancelled"` 和空值，丢弃部分副本。预算在检查点记录 `cancelled`。传错非空令牌时，复制返回 `invalid_limits`，预算检查报告 `invalid_cancel_token`。重置计数仍保留此配置错误，请显式绑定有效视图或传入 `null` 解除绑定。

协作上下文不是线程强杀能力：等待中的任务会立即进入 `cancelled`，运行中的任务仍要等 worker 返回并完成 join，随后 Utility 以取消优先提交唯一终态并抑制 apply callback。未 opt-in 或不轮询上下文的 worker 仍不可抢占，`clear_all()` / `dispose()` 也必须等待它结束。因此所有 worker 都必须受信、保证终止且具有输入或工作量硬上限；不得提交无界阻塞、不可控外部 I/O 或可能永久循环的工作。`get_debug_snapshot()` 会报告等待、运行、资源请求、Broker draining/admission、应用队列和终态任务 ID，适合和运行时诊断面板或加载界面联动。

CPU/IO 等待任务使用 `GFPriorityWorkQueue` 仲裁。`options["priority"]` 仍表示基础优先级，但等待中的任务会按 `priority_aging_interval_msec` 和 `priority_aging_step` 获得无上限加成：刚进入场景所需的解析工作可以先跑，而较早排入的缓存整理、索引生成或遥测压缩也会最终获得执行机会。这个机制只改变启动顺序，不解释 priority 的业务含义，也不抢占已经运行的线程。`get_debug_snapshot()` 的 `queued_priority_entries` 会给出 work ID、基础/有效优先级、等待时间和稳定顺序，不暴露 worker、payload 或任务对象；诊断面板可据此区分“确实在等待”和“调度参数不合理”。

## 主线程应用预算

主线程应用回调用 `max_apply_per_tick` 限制每帧数量；如果每个应用回调成本差异很大，可以再设置 `max_apply_seconds_per_tick` 作为时间预算。时间预算小于等于 `0.0` 时关闭；启用后每次 `tick()` 仍至少尝试一个应用回调，避免预算过低导致队列永远不前进。重活仍应放在线程 worker 中完成，`apply_callback` 只做写回 Model、创建节点或刷新 UI 这类必须回到主线程的收尾。

## 使用边界

这套工具不替代 `GFAssetUtility` 或 `GFSceneUtility` 的专用缓存/切场景能力。需要资源句柄、分组预加载和 LRU 缓存时继续用 `GFAssetUtility`；需要场景切换和 loading scene 时继续用 `GFSceneUtility`；需要“排队后由项目自己的系统逐帧消费”时继续用 `GFJobQueueUtility`。架构模式应为三者注册同一个 `GFResourceBroker`；独立模式应显式注入或调用单 Utility 的 `setup_standalone_resource_broker()`。`GFBackgroundWorkUtility` 的定位是把通用 CPU/IO 纯数据工作和主线程应用边界标准化。
