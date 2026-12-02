# 运行时会话轨迹

`GFSessionTraceUtility` 用于记录一段有界、结构化的运行时事件轨迹。它适合回答“玩家在报错前打开了哪些页面、触发了什么输入、存档流程走到了哪一步”，但不会扫描场景树、自动读取节点属性，也不会替项目上传玩家数据。

与逐帧录像或完整状态转储相比，会话轨迹只记录项目显式声明的语义事件。例如，一次 UI 故障可以只保留最近的 `route.opened`、`input.confirmed` 和 `save.completed`，而不是保存每一帧的全部节点状态。这样更容易控制数据体量，也更容易向玩家解释实际采集了什么。

## 建立最小轨迹

工具不会自动注册通道。项目应先声明允许记录的通道，再开始会话；未知通道会 fail closed：

```gdscript
var trace: GFSessionTraceUtility = GFSessionTraceUtility.new()
trace.max_events = 256
trace.max_event_buffer_bytes = 512 * 1024
trace.max_event_bytes = 8 * 1024

trace.register_channel(&"input", {
	"max_events": 80,
})
trace.register_channel(&"route", {
	"max_events": 120,
})
trace.register_channel(&"save", {
	"max_events": 24,
})

trace.start_session(&"play_session", {
	"build_channel": "public",
	"game_mode": &"campaign",
})
```

如果多个系统都需要查询同一条轨迹，可以在项目 Installer 中注册这个实例；若只有一个局部调试流程使用，也可以由该流程直接持有。GF 不会因类存在而自动开始采集。

显式 `session_id` 只应使用非敏感、本地、低基数的标识，例如 `play_session` 或自动生成值。它用于事件归组，不会自动识别账号 ID、网络令牌等业务秘密；超长通道、事件和 provider ID 会 fail closed，而不是截断后与既有白名单发生别名。

事件 ID 和载荷 schema 由项目定义。建议记录稳定、低基数的操作结果，不要直接记录玩家输入的自由文本、账号 token 或完整存档：

```gdscript
var result: Dictionary = trace.record_event(
	&"route",
	&"opened",
	{
		"route_id": &"settings",
		"entry": &"pause_menu",
	},
	{
		"simulation_tick": simulation_tick,
	}
)

if not GFVariantData.get_option_bool(result, "ok"):
	var reason: StringName = GFVariantData.get_option_string_name(result, "reason")
	push_warning("Session trace rejected event: %s" % reason)
```

每条成功事件包含会话 ID、单调序号、相对会话时间、可选模拟 tick、通道、事件 ID、载荷和 metadata。载荷和单次记录提供的 metadata 在进入内存轨迹前会经过 `GFReportValueCodec` 编码和当前字节预算约束；默认使用 `privacy` profile。

会话 context、通道 metadata 和注册 provider 时传入的 metadata 会被工具长期保存，并可能在 profile 改变后重复用于快照或事件。它们因此始终按 `privacy` 安全下限编码，不会因为注册时临时使用 `debug` 或 `support` 而保留对象实例 ID、节点名称或原始路径。单次调用 `capture_snapshot_provider()` 的 `options.metadata` 和这次采集的 payload 共用事件的脱敏级别，与 `record_event()` 一致。

## 在关键点采集状态

有些问题需要同时知道“发生了什么”和“当时的少量状态”。项目可以注册同步 snapshot provider，并只在报错、检查点或用户主动生成支持报告时调用它：

```gdscript
trace.register_snapshot_provider(
	&"player_summary",
	&"save",
	func() -> Dictionary:
		return {
			"checkpoint_id": current_checkpoint_id,
			"health_bucket": current_health_bucket,
			"inventory_count": inventory_count,
		}
)

var capture: Dictionary = trace.capture_snapshot_provider(
	&"player_summary",
	{ "simulation_tick": simulation_tick }
)
```

Provider 必须快速、同步、无参数且没有副作用。读取普通轨迹或构建报告不会自动执行 provider；只有显式调用 `capture_snapshot_provider()` 且当前会话与目标通道允许记录时才会采集。这一边界避免被拒绝的诊断请求仍执行项目回调，也避免任意节点被隐式反射。

## 用配方固定故障采集契约

当同一类故障需要稳定的通道预算、检查点和快照默认值时，可以用 `GFSessionTraceRecipe` 描述配置，用 `GFSessionTraceChannelDefinition` 和 `GFSessionTraceCheckpoint` 组合原子采集边界：

```gdscript
var route_channel: GFSessionTraceChannelDefinition = (
	GFSessionTraceChannelDefinition.new().configure(
		&"route",
		{ "max_events": 120 }
	)
)
var route_failure: GFSessionTraceCheckpoint = GFSessionTraceCheckpoint.new().configure(
	&"route_failure",
	PackedStringArray(["route_state", "optional_input_state"]),
	{ "optional_provider_ids": PackedStringArray(["optional_input_state"]) }
)
var recipe: GFSessionTraceRecipe = GFSessionTraceRecipe.new().configure(
	&"ui_route_failure",
	[route_channel],
	[route_failure],
	{
		"max_events": 256,
		"snapshot_limit": 120,
		"include_context": false,
	}
)

var applied: Dictionary = trace.apply_recipe(recipe)
if not GFVariantData.get_option_bool(applied, "ok"):
	push_error(GFVariantData.get_option_string(applied, "error_message"))
```

配方必须在第一次 `start_session()` 前应用。应用前会完整校验 ID、通道、检查点、冲突和容量；Utility 中若已有配方未声明的通道也会拒绝应用，避免相同配方指纹生成不同形状的支持报告。脚本直接写入 Resource 时必须满足 Inspector 声明的事件数与字节硬上限，不能依赖 `@export_range` 代替运行时校验。失败不会部分修改已有通道或全局预算。一个 Utility 生命周期只接受一份配方，同一指纹可幂等重放；应用后修改 Resource，或绕过配方修改、删除、新增运行时通道、容量与脱敏 profile，会让后续配方操作以 `recipe_changed` 或 `recipe_runtime_drift` fail closed。配置修订号是单调的，因此临时放宽配置后再恢复原值也不能清除漂移证据。检查点 metadata 的指纹使用配方实际 `redaction_profile`，确保 `support` / `debug` 下会改变事件内容的定义变化不会被更严格的目录脱敏掩盖。

Provider 的运行时 Callable 仍由项目在配方应用后显式注册，配方只保存稳定 ID，不序列化闭包或业务对象。活动会话中可以执行检查点并使用配方默认值构建快照：

```gdscript
var checkpoint_result: Dictionary = trace.capture_recipe_checkpoint(
	recipe,
	&"route_failure",
	{ "metadata": { "trigger": &"open_failed" } }
)
var snapshot: Dictionary = trace.build_recipe_snapshot(recipe)
```

检查点严格按声明顺序执行，单项失败不会阻止后续项。单个 Provider 列表最多 256 项；必需 Provider 失败会让检查点整体失败，只有明确列入 `optional_provider_ids` 的失败才会降级为可观察结果。`max_snapshot_providers` 仍只控制新注册容量，配方不会把调用时的可变容量误当成永久约束。配方不决定何时上传、是否提示玩家，也不把检查点解释成业务恢复策略。

## 接入支持报告

`build_snapshot()` 返回普通、JSON-safe 的有界字典，可以作为 `GFSupportReportUtility` 的项目分区。注册分区仍不代表自动进入报告；构建报告时还要显式启用 `include_sections`：

```gdscript
var reports: GFSupportReportUtility = (
	Gf.get_utility(GFSupportReportUtility, true) as GFSupportReportUtility
)
reports.register_section(
	&"session_trace",
	func(_options: Dictionary) -> Dictionary:
		return trace.build_snapshot({
			"limit": 120,
			"include_channel_catalog": false,
			"include_provider_catalog": false,
		})
)

var report: Dictionary = reports.build_report(
	"设置页面无法返回",
	{ "include_sections": true }
)
```

面向玩家的报告入口应先展示采集预览并取得适当许可。默认脱敏会处理路径、对象和非 JSON 原生类型，但不会理解项目自由文本里的业务秘密；字段白名单、账号数据分类和用户同意仍由项目负责。

## 可选的跨重启本地 journal

内存轨迹会随进程结束消失。需要在崩溃或强退后检查最近事件时，可以显式配置 `GFLogSink`；本地 JSONL 是一种可选实现：

```gdscript
var journal: GFJsonLineLogSink = GFJsonLineLogSink.new()
journal.file_path = "user://diagnostics/session_trace.jsonl"
journal.file_open_mode = GFJsonLineLogSink.FileOpenMode.APPEND
journal.flush_interval_msec = 250

trace.max_journal_events = 1000
var grant := GFReportDeliveryGrant.new(journal.write, &"session_trace")
if not trace.configure_journal_sink(journal, grant, {
	"initialize": true,
	"shutdown_on_dispose": true,
	"flush_after_write": false,
}):
	push_error("Session Trace journal 配置失败；检查 sink 与脱敏 profile。")
```

`max_journal_events` 限制单次会话写入数量；`stop_session()` 和 `dispose()` 会刷新 journal。需要更强的每事件落盘保证时可启用 `flush_after_write`，但这会增加磁盘同步成本。文件轮换、保留期、加密、上传和玩家删除入口仍是项目策略，不由 Session Trace 自动决定。

项目为 journal 的 `write` 回调签发 `session_trace` 授权。每条入队记录保留当时的授权。撤权后，批量大小触发的发送、定时刷新、跨帧续发和重试都会丢弃该授权下的待发记录，共用接收器的其他来源继续按原顺序交付。

Journal 会先按 Session Trace 当前 `redaction_profile` 编码事件，再交给 sink。为了避免已经放宽的数据跨过更严格的输出边界，轨迹 profile 必须至少与 sink 的 `get_report_redaction_profile()` 声明一样严格：基础自定义 `GFLogSink` 默认声明 `privacy`，`GFJsonLineLogSink` 声明 `debug`，`GFBatchedLogSink` 声明 `privacy`。不安全或未知的组合会让 `configure_journal_sink()` 返回 `false`，且不会部分替换既有配置；每次写入还会重新读取声明，因此配置后无论项目把轨迹 profile 改弱，还是自定义 sink 动态改变输出 profile，后续不安全写入都会 fail closed，并计入 `journal_dropped_event_count`。

Journal 执行接收器回调期间会阻止递归写入。清除或释放先断开当前接收器，再完成清理。手动刷新、写后刷新和清理接收器都通过 `flush_pending()` 交付可发送的记录。接收器在每次交付前检查各条记录的原授权。清理受托管的接收器时，GF 随后调用 `release_resources()` 释放文件和回调。撤权时丢弃待发送数据，受托管的文件仍会关闭，借用文件由其所有者关闭。

旧接收器在清理回调中主动置空配置时，外层替换返回 `false`，调用方可在回调结束后重试。对同一实例可以原位更新授权、所有权和刷新选项。旧授权已撤销时先丢弃它留下的待发记录。显式传入 `initialize = true` 才会再次调用 `init()`。

自定义 sink 若需要反向访问 Session Trace，应保存 `WeakRef`，或在 `dispose()` 前主动断开反向引用。`GFSessionTraceUtility` 能释放自己持有的 sink，但无法自动打破外部对象自行建立的 RefCounted 强引用环。

## 容量与读取

- `max_events`：内存最多保留的事件数，超限时淘汰最旧事件。
- `max_event_buffer_bytes`：内存事件缓冲的总字节上限；上下文与通道/provider 目录另受各自数量和单份 metadata 预算约束。
- `max_event_bytes`：单事件上限；过大的事件会以稳定原因拒绝，而不是无界写入。
- 通道 `max_events` / `max_event_bytes`：为高频通道设置更严格的局部预算。
- `get_events(limit, filters)`：按通道、事件 ID 或序号范围读取最近事件。
- `get_debug_snapshot()`：只返回计数、容量、当前配方身份、拒绝原因和 journal 状态，不包含完整载荷。
- `build_snapshot(options)`：生成可交给支持报告、调试面板或离线分析器的结构化快照。

`dropped_event_count` 表示容量淘汰，`rejected_event_count` 表示事件未进入轨迹。两者应该分别观察：前者通常意味着需要调整采样或预算，后者通常意味着通道未注册、已禁用、会话未开始或单事件过大。

## 使用边界

Session Trace 不是输入录像、确定性重放、崩溃捕获器、性能 profiler 或远程监控 SDK。它只提供通用的事件包络、显式 provider、容量治理、脱敏边界和可选 sink。项目仍负责：

- 决定哪些业务事件值得记录，以及每个事件的最小字段 schema；
- 在主线程或自己的同步点记录事件，并维护模拟 tick 的含义；
- 处理玩家许可、访问控制、保留期、加密和远端传输；
- 把轨迹与构建版本、存档版本、网络会话或崩溃报告关联；
- 若需要真正重放，另行保存确定性输入、随机种子和权威状态。

需要复现单次候选选择时，先由项目保存独立、完整的输入与规则记录，再把其关联标识和结果摘要写入轨迹。事件成功入队只证明摘要被接纳，不证明全部输入都已保存；脱敏、单事件预算和旧事件淘汰都可能使轨迹无法独立复算。Decision 的具体边界见 [单次决策复现](../../../../../../extensions/decision/index.md#单次决策复现)，使用该扩展不是记录普通会话轨迹的前提。
