# 支持报告

`GFSupportReportUtility` 用于把用户描述、项目元数据、构建信息、按精度控制的运行时信息、`GFDiagnosticsUtility` 快照和项目自定义分区聚合成一个普通字典。它可以导出 JSON、写入本地文件，也可以通过项目传入的 `Callable` 提交给任意自有流程；GF 不内置上传地址、工单系统或玩家反馈 UI。

默认报告遵循最小采集原则：`runtime` 只使用 `RuntimeDetail.MINIMAL` 保留平台信息，场景、诊断、自定义分区和截图都不会自动采集。项目应在展示预览并取得适当许可后，按问题类型显式增加所需数据，而不是先生成完整报告再尝试删除字段。

```gdscript
var reports := Gf.get_utility(GFSupportReportUtility) as GFSupportReportUtility
# 同步白名单投影，只读取本次报告需要的项目状态，不在 provider 中执行 IO。
reports.register_section(&"save_slot", func(_options: Dictionary) -> Dictionary:
	return {
		"slot_id": current_slot_id,
		"checkpoint": current_checkpoint_id,
	}
)

# 本例显式增加场景与诊断采集；项目应在报告预览和许可之后执行。
var report := reports.build_report("设置界面打开后无法返回", {
	"metadata": {
		"screen": "settings",
	},
	"tags": ["ui", "runtime"],
	"runtime_detail": GFSupportReportUtility.RuntimeDetail.COARSE,
	"include_diagnostics": true,
	"include_scene": true,
	"include_sections": true,
	"scene_options": {
		"max_depth": 64,
		"max_nodes": 10000,
	},
})
reports.save_report(report, "user://support/report_latest.json")
var markdown_summary := reports.export_report_markdown(report, {
	"title": "Support Report",
})
```

运行时快照分为三档：

- `MINIMAL`：只包含 `detail` 和 `platform`，适合默认玩家反馈入口。
- `COARSE`：增加语言代码，以及处理器数量、静态内存和对象数量的范围；范围不能还原为精确计数，适合定位设备档位或运行规模差异。
- `FULL`：包含完整 locale、Engine 信息和精确计数，只应在内部 QA、开发构建或用户明确同意的诊断流程中启用。

`collect_runtime_snapshot(detail)` 可在真正构建报告前生成预览。完全不需要运行时信息时传入 `include_runtime = false`；需要项目自定义分区时传入 `include_sections = true`。已注册分区不会因为“存在”就自动进入报告，避免存档槽位、账号状态或项目诊断数据被意外带入。

场景快照只记录当前场景名称、路径和节点数量，节点数量统计默认限制深度与节点数；被截断时 `scene.node_count_truncated` 为 `true`。`export_report_json()` 适合自动化传输和持久化；`export_report_markdown()` 适合把同一份报告摘要贴进 Issue、PR、客服工单或测试记录。

`save_report()` 先写同目录临时文件并 flush，再原子替换目标文件；写入中断不会先破坏已有报告。替换成功后还会清理旧 backup；若这一步失败，目标文件已经提交，但方法返回对应非 `OK` 错误，且不会增加 clean-success 计数。当前 `Error` 返回类型不能同时表达“已提交”和“存在清理债务”，调用方遇到该错误时应先检查目标文件，不要直接把它当成未写入并盲目重试。

路径附件默认拒绝，只有 `allow_path_attachments = true` 且路径位于 `allowed_attachment_roots` 时才会探测和读取文件，避免权限拒绝前泄露文件是否存在。读取路径和附件的可选输出路径都会拒绝 `DirAccess` 能识别的链接组件；本机绝对输出路径不会写回可上传报告，只保留 `<redacted_path>` 与无目录文件名。这里的检查仍不是跨平台、抗并发替换的文件句柄安全边界：敌对本地进程可能利用平台 reparse 类型或检查与打开之间的竞态。需要处理不可信本机对手时，应先把候选数据复制到项目独占的受信暂存区，或使用提供 no-follow/句柄身份校验的原生适配层。

自定义 section provider 同步接收一个 `Dictionary`。`submit_report()` 的 transport 同步接收 `(report, options)`，以 `{ "ok": true }` 确认承担交付责任，或以 `{ "ok": false, "error": "offline" }` 说明失败。缺少布尔 `ok` 时返回 `invalid_transport_result` 并进入工作流的失败处理。`report_submitted` 监听器收到独立的回执副本。慢 I/O 由项目消费者异步执行。

## 工作流与离线重放

需要把“构建报告、尝试提交、失败后排队、稍后重放”作为同一条流程复用时，可以组合 `GFSupportReportWorkflow`。它内部仍使用 `GFSupportReportUtility` 构建报告，并把离线请求交给 `GFRequestOutboxUtility`；上传地址、鉴权、玩家确认、隐私脱敏和重试窗口仍由项目层决定。

```gdscript
var workflow := GFSupportReportWorkflow.new()
workflow.setup(reports, request_outbox)
workflow.set_session_metadata({
	"session_id": session_id,
})
# 默认使用项目为工作流配置的接收方与授权。
workflow.set_transport(submit_support_payload, GFReportDeliveryGrant.new(submit_support_payload, &"support_report"))

# 本次直接提交交给 QA。失败入队后，重放使用届时的路由和授权。
var report := workflow.build_report("读档失败", { "metadata": { "screen": "load_game" } })
var receiver: Callable = submit_to_qa
var grant := GFReportDeliveryGrant.new(receiver, &"support_report", str(report["report_id"]))
var result := workflow.submit_built_report(report, {
	"transport": receiver,
	"delivery_grant": grant,
	"transport_options": { "priority": "normal" },
})

if result["status"] == &"queued":
	print("报告已进入离线队列")
```

`submit_report()` 和 `submit_built_report()` 的单次选项相同。直接交付使用本次实际接收方和对应的 `delivery_grant`。省略授权时使用工作流默认授权，接收方不匹配会得到 `delivery_not_authorized`。是否在失败后入队由 `queue_on_failure` 决定。重放时重新核验当前接收方的授权。

`request_url` 只是 outbox 中的逻辑端点，默认不表示真实 HTTP 地址。`GFSupportReportWorkflow.transport_callback` 必须是签名为 `func(report: Dictionary, options: Dictionary) -> Dictionary` 的受信同步交接 hook；项目可在里面调用不会阻塞的内存队列或测试替身，网络、平台 SDK 与文件 I/O 应由队列消费者异步完成。建议为 Support Report 使用独立的 `GFRequestOutboxUtility` 与 `storage_path`：Outbox 只有一个 transport/filter 入口，不同报告、Analytics、购买或云存档请求通常有不同隐私、许可和重放政策。

`setup(..., outbox)` / `set_transport()` 的自动装配只会在 Outbox 尚未设置有效 `transport_callback` 时绑定 workflow 的内部路由，不会覆盖项目已有 transport。切换 Outbox、清空 transport、关闭自动装配或 `dispose()` 时，workflow 只解除仍由自己安装的绑定，不会清除项目后来替换的 transport。共享 Outbox 已有项目 transport 时，项目路由应先调用 `workflow.handles_request(envelope)`，只把匹配 Support Report 固定信封契约的请求交给 workflow；如果自动装配的内部路由收到非匹配请求，它会 fail closed，不调用 Support transport，请求按 Outbox 的重试/失败策略保留，而不会误把其他业务 body 当作报告发送。

同步 transport 返回前若工作流已释放或切换 Outbox，直接提交返回 `ok=false`、`status=stale`、`workflow_stale=true` 和 `workflow_commit_applied=false`，不再更新计数、发完成通知或转入失败队列。`submit_result` 仍保留外部交接的实际回执；外部已经成功接收的报告不会因工作流失效而被撤销。

`queue_report()` 只接受 `report_id` 为 String/StringName、长度 `1..4096` 且不含 C0 控制字符（U+0000..U+001F）或 DEL（U+007F）的报告；不合法的报告会在修改 Outbox 前失败。只有在 Outbox 完成持久化检查点、且 Outbox 自己的同步通知没有撤销该精确请求后，才返回 `status = "queued"`。随后发出的 `workflow_report_queued` 是耐久成功后的通知，参数都是隔离副本；监听器在通知中清理或重放 Outbox 属于下一项显式操作，不会反转已经完成的回执。失败结果的 `queue_result` 会保留 `reason`、`persisted` 和 `persistence_error`，不会把仅内存状态描述为离线交接成功。`max_attempts` 会钳制到 `1..64`。`replay_queued()` 会把 outbox 中保存的报告重新交给同一个 transport；若等待期间 workflow 被释放或替换 outbox，旧 continuation 返回 `workflow_lifecycle_changed`，不再递增计数或发完成信号。因此不要把账号 token、用户隐私许可或临时 UI 状态写死在 workflow 中，应该在 transport 或项目会话层动态处理。


直接提交、离线队列重放都要检查当前授权。项目可在授权构造函数的第三个参数指定唯一的 `report_id`。撤回同意时调用 `grant.revoke()`。磁盘信封以 `delivery_purpose` 保存用途、以 `delivery_id` 保存报告 ID，恢复后由项目为实际接收方重新授权。共享 Outbox 的 `transport_callback(envelope)` 是项目路由。授权直接给该路由时，调用 `outbox.set_delivery_grant(&"support_report", grant)`。路由校验信封后转交给另一个接收方时，调用 `outbox.set_delivery_grant(&"support_report", grant, receiver)`，并把报告交给该授权绑定的 `receiver`。

### 两份离线报告分别授权

项目为同一接收方收集了两份报告，每份报告都有单独的用户同意。下面使用支持报告专用的 Outbox。项目在用户确认某一份报告时调用一次 `submit_approved`，在恢复连接后调用 `replay_approved`。

```gdscript
# 由项目持有。跨会话时，根据项目保存的有效同意记录恢复这些授权。
var current_grants: Dictionary[String, GFReportDeliveryGrant] = {}

func submit_approved(workflow: GFSupportReportWorkflow, receiver: Callable, report: Dictionary) -> Dictionary:
	var id := str(report["report_id"])
	var grant := GFReportDeliveryGrant.new(receiver, &"support_report", id)
	current_grants[id] = grant
	# 接收方离线并返回 {"ok": false} 时，工作流将这份报告排队。
	return workflow.submit_built_report(report, {"transport": receiver, "delivery_grant": grant})

func replay_approved(workflow: GFSupportReportWorkflow, receiver: Callable) -> Dictionary:
	var outbox := workflow.request_outbox
	workflow.set_transport(receiver)
	outbox.replay_filter = func(envelope: GFRequestEnvelope) -> bool:
		if not workflow.handles_request(envelope):
			return false
		var grant: GFReportDeliveryGrant = current_grants.get(envelope.delivery_id)
		if grant == null or not grant.allows(receiver, &"support_report", envelope.delivery_id):
			return false
		workflow.set_transport(receiver, grant)
		return true
	var result := await workflow.replay_queued()
	outbox.replay_filter = Callable()
	workflow.set_transport(receiver)
	return result
```

例如，两次确认分别覆盖报告 A 和 B。两份授权仍有效时，一轮重放可交付两份。若 A 的授权已撤回（`current_grants[id_a].revoke()`），本轮只交付 B。A 留在队列，尝试次数保持原值。

单次提交的 `delivery_grant` 选项只设置当次交付。重放时可显式绑定同一份仍有效的授权。Outbox 的 `set_delivery_grant()` 针对每个用途保留一个当前绑定，再次设置同用途会替换前一个。示例在处理每份信封时调用 `workflow.set_transport(receiver, grant)`，同时更新工作流接收方和专用 Outbox 的绑定。信封中的 `delivery_id` 用于查找项目已经取得的同意。
