# 操作诊断时间线

`GFOperationDiagnosticsUtility` 用于记录工具、运行时服务或项目流程的一次性操作、阶段耗时和异常事件。它只保存普通字典和数组，适合接入编辑器面板、支持报告、运行时调试器或项目自己的调试 UI，不绑定任何外部服务、远程协议或业务流程。

## 定位

当一个工具需要回答“最近做了什么、哪一步慢、同类错误出现了几次”时，可以把记录写入 `GFOperationDiagnosticsUtility`。它和 `GFDiagnosticsUtility` 的关系是：前者维护有界时间线，后者负责聚合快照和命令入口。把 `GFOperationDiagnosticsUtility` 注册到架构后，`GFDiagnosticsUtility.collect_snapshot()` 会在 `tools.operation_diagnostics` 中包含它的 `get_debug_snapshot()`。如果同时注册并启用 `GFAsyncTrackerUtility`，总快照也会在 `tools.async_tracker` 中包含活动异步句柄摘要。

## 典型流程

```gdscript
var operation_diagnostics := Gf.get_utility(GFOperationDiagnosticsUtility) as GFOperationDiagnosticsUtility
var operation_id := operation_diagnostics.begin_operation(&"tools.import", {
	"component": &"config",
	"metadata": {
		"source": "items.cfg",
	},
})

var parse_started := Time.get_ticks_usec()
# 执行解析逻辑。
operation_diagnostics.record_phase_from_ticks(operation_id, &"parse", parse_started)

operation_diagnostics.record_state_snapshot(operation_id, &"write", GFOperationDiagnosticsUtility.STATE_RUNNING, {
	"progress": 0.75,
	"attempt": 1,
	"max_attempts": 3,
})

operation_diagnostics.finish_operation(operation_id, true, {
	"metadata": {
		"row_count": 128,
	},
})
```

如果调用方已经有耗时结果，可直接使用 `record_completed_operation()`。操作只允许从 active 单调进入首次终态：重复 `finish_operation()` 会幂等返回已保留的首次终态，后到的 phase、state 或 async terminal 不会改写结果、耗时和 metadata。需要修订诊断时应创建新 operation，而不是复用已经结束的 ID。

异常事件使用 `record_incident()`，相同 `severity`、`category`、`code`、`component`、`phase` 和 `message` 的事件会合并，递增 `occurrence_count` 并刷新 `last_seen_*`。容量收紧时按 `last_sequence` 淘汰最久未再次发生的事件，因此刚刚重复的活跃故障不会因首次插入较早而被误删。

## 帧间隔与连续慢帧 {#frame-interval-series}

`gf.standard.diagnostics` 的 `GFFrameIntervalSeries` 以固定容量保存正整数微秒间隔。项目用同一个单调时钟测量相邻采样点的差值，诊断面板与基准程序都可以调用同一份摘要。记录一次为常量时间，读取摘要时才复制并排序保留的数值。每个序列由调用方串行访问。

```gdscript
var intervals := GFFrameIntervalSeries.create(120)
intervals.record_interval_us(16667)
intervals.record_interval_us(50000)
var summary := intervals.summarize(2, 16667)
assert(summary.ok and summary.over_budget_count == 1)
assert(summary.max_window_us == 66667)
```

项目决定采样边界与合格阈值。使用 `RenderingServer.frame_post_draw` 时，报告应注明观测的是视口更新完成边界。暂停或切换来源时调用 `break_continuity()` 并重新建立起始时间戳。已知漏采三个间隔可传入 `break_continuity(3)`。非正间隔也会切断连续性。

报告导出器已有按时间排列的列时，可直接调用 `GFFrameIntervalSeries.summarize_archived(intervals_us, boundaries, window_frames, budget_us, known_missing)`。每个原始间隔对应一个边界标记。`CONTINUE` 延续当前段，`START` 先切段再处理本行，`SKIP` 跳过本行并切段。两列在调用期间只读。项目依据自己的时钟和帧编号提供已知漏采总数，并自行选择至多 65,536 行的归档范围。分位数取整个范围中的有效行，连续窗口只在同一段中比较。空范围的容量报告为 1，归档范围内没有环形覆盖。

导出器需要定位原始记录时，将 `summarize_archived()` 的最后一个参数 `include_window_rows` 设为 `true`。`max_window_start_row` 和 `max_window_end_row` 从传入切片的第 0 行起计，包含两端。并列最大值取最早的完整窗口。跳过行、非正间隔和分段会切断窗口，没有完整窗口时两个行号均为 `null`。调用方可用切片基址把行号映射回自己的事件或帧标识。

P95/P99 使用排序后一基位置 `ceil(p × n)` 的实测值。超预算计数只包括严格大于预算的间隔。均值、分位数与超预算次数涵盖所有保留样本。最慢窗口只统计同一连续段内恰好 N 个间隔。空序列的均值和分位数为 `null`，没有完整窗口时 `max_window_us` 为 `null`。缓冲覆盖、已知漏采和非法记录分别累计到 `evicted_count`、`missing_count` 和 `rejected_count`。整数微秒总和溢出时返回 `duration_overflow`，后续记录仍可继续。

## 命名采样统计

完整操作适合记录“开始、阶段、状态、结束”的长流程；高频短诊断点更适合使用命名采样统计。`record_sample()` 会按 `sample_id` 聚合调用次数、累计耗时、平均耗时、最近耗时、最大/最小耗时、慢采样次数和 metadata，不会把每次采样都写入时间线：

```gdscript
var started := Time.get_ticks_usec()
# 执行一次需要观察的短逻辑。
operation_diagnostics.record_sample_from_ticks(&"tools.parse_row", started, {
	"component": &"config",
	"metadata": {
		"table": "items",
	},
})

var samples := operation_diagnostics.get_sample_stats(5, {
	"component": &"config",
})
```

`max_sample_stats` 控制采样统计数量上限，设置为 `0` 时会清空并禁用采样统计。健康快照会额外包含 `sample_stat_count`、`slow_sample_count`、`recent_sample_stats` 和 `slowest_sample`，用于快速判断某类短操作是否持续变慢。采样统计仍是调试数据，不替代真正的运行时 profiler，也不负责采样频率、权限或上传策略。

## 状态轨迹

长流程除了阶段耗时，通常还需要说明“当前在哪一步、重试到第几次、进度是多少、是否等待用户决策”。`record_state_snapshot()` 把这些信息追加到操作的 `state_trace`，并同步更新 `current_state_id`、`current_state_status`、`progress`、`attempt`、`max_attempts`、`user_action_required` 和 `last_error`。

```gdscript
operation_diagnostics.record_state_snapshot(operation_id, &"confirm_overwrite", GFOperationDiagnosticsUtility.STATE_WAITING_FOR_USER, {
	"user_action_required": true,
	"progress": 0.9,
})
```

状态 ID 和 metadata 由调用方定义；GF 不解释这些字段，也不替项目执行重试、弹窗或恢复。健康快照会统计等待用户决策的操作数量，便于编辑器页面或支持报告提示流程正在等待上层决定。

## 异步句柄追踪

`GFAsyncTrackerUtility` 默认关闭，适合在开发构建、编辑器工具或项目调试模式中显式启用。它只保存弱引用、标签、metadata、可选堆栈，以及快照方法的弱目标与方法名，不会替代任务调度，也不会阻止被追踪对象释放。读取 tracker 快照不会执行外部回调；只有显式调用 `refresh_snapshot()` / `refresh_snapshots()` 时才会刷新缓存。

```gdscript
var tracker := Gf.get_utility(GFAsyncTrackerUtility) as GFAsyncTrackerUtility
tracker.tracking_enabled = true

var completion := GFAsyncCompletion.new()
var tracking_id := tracker.track_handle(
	completion,
	&"asset.preload",
	{ "asset": asset_path },
	Callable(completion, "get_debug_snapshot")
)

# 在项目自己的受控诊断刷新点更新缓存；普通快照采集不会调用 provider。
var refresh_report := tracker.refresh_snapshot(tracking_id)

# 流程结束后移除追踪。
tracker.untrack_id(tracking_id)
```

成功刷新会更新 `snapshot_refreshed_msec` 并清除 `snapshot_stale` / `snapshot_error`。后续 provider 不可用、句柄失效或发生重入时，tracker 保留 last-good snapshot，但写入最近的 `snapshot_attempted_msec`、稳定 `snapshot_error`，并把已有 last-good 标记为 `snapshot_stale=true`；失败不会伪造新的成功刷新时间。批量刷新也会把已经登记但后来不可用的 provider 计入 `failed_count` 和逐项 `reports`。

批量注销和失效清理允许注销信号回调移除后续记录，后续遍历会跳过这些 ID；返回数量只统计本次调用实际完成的移除。

## 常用 API

- `begin_operation(operation_type, options)`：创建运行中的操作记录并返回 `operation_id`。
- `record_phase()` / `record_phase_from_ticks()`：为操作追加阶段耗时。
- `record_state_snapshot()` / `get_operation_state_trace()`：为长流程追加状态、进度、重试和用户决策点记录。
- `finish_operation(operation_id, success, options)`：写入成功或失败状态、最终耗时和 metadata。
- `record_incident(severity, code, message, options)`：记录可聚合异常事件。
- `record_async_snapshot(operation_type, snapshot, options)`：把异步对象的普通字典快照记录为 running、completed、cancelled 或 failed 操作，并把失败、取消或超时转为 `async` 分类 incident；取消会保留 `STATE_CANCELLED` 语义，不计入 failed operation。

完成快照显式携带 `success=false` 或 `successful=false` 时按失败记录，并产生失败 incident。仅有 `completed=true`、未提供成功字段的旧快照继续按成功解释；取消与超时标志仍优先。
- `record_sample()` / `record_sample_from_ticks()`：记录命名耗时采样，并按 `sample_id` 聚合调用次数、耗时和慢采样数量。
- `get_sample_stat()` / `get_sample_stats()` / `clear_sample_stats()`：读取或清理命名采样统计。
- `get_operations()` / `get_incidents()` / `get_timeline()`：按最近更新倒序读取历史，并支持基础过滤。
- `get_health_snapshot()`：返回 `status`、失败操作数、慢操作数、最近操作和最近异常。
- `build_copy_text()`：生成适合复制到 issue、日志或支持报告的简短文本。
- `GFAsyncTrackerUtility.track_handle()` / `refresh_snapshot()` / `refresh_snapshots()` / `untrack_id()` / `get_debug_snapshot()`：可选追踪活动异步句柄，在显式刷新点更新有界缓存，并接入 `GFDiagnosticsUtility` 工具快照。

## 注意事项

活动操作与终态历史使用独立容量：`max_active_operations` 限制仍在 pending/running 的记录，达到上限时 `begin_operation()` 拒绝新操作；`max_completed_operations` 只裁剪成功、失败或取消后的历史，不会为了腾出历史空间隐式删除仍在运行的操作。`max_phases_per_operation` 限制单条 operation 保留的最近 phase 数，淘汰量累计在 `dropped_phase_count`；`max_incidents`、`max_state_trace_entries` 与 `max_sample_stats` 分别限制其他时间线数据。

耗时和采样入口只接受有限数值。`max_metadata_keys` 限制单份 metadata 的唯一业务键数，超额键会被丢弃并计入 `__gf_dropped_key_count`，避免长期采样通过不断制造新键绕过历史容量。当前 raw metadata 仍未承诺嵌套节点或总字节硬上限；不要把资源图、巨大集合或递归业务快照写入该字段，跨信任边界时必须使用 JSON-safe 导出并配置 codec 预算。`slow_operation_threshold_ms` 只影响健康快照中的慢操作和慢采样统计，不会自动把慢记录写成错误事件。

记录中的 `metadata` 是项目自定义字典，GF 不解释其中字段。面向玩家、线上调试或远程工具暴露这些数据前，应在项目层做权限、脱敏和字段白名单。异步追踪同样应保持默认关闭，只在明确需要诊断活动句柄时启用。

`__gf_dropped_key_count` 是框架保留的累计值：再次设置或扩大 `max_metadata_keys` 不会清零，缩小容量带来的新增丢弃继续累加。外部输入同名保留键不能伪造这一计数。
