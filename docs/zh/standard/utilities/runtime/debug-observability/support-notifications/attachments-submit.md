# 附件与提交

附件可通过 `attachments` 传入文本、字节或带 `text` / `bytes` / `path` 字段的字典。`collect_attachments()` 与 `add_attachment_to_report()` 会统一写出 `ok`、`filename`、`mime_type`、`size_bytes`、`encoding`、`data` 和 `metadata`。

```gdscript
var report := reports.build_report("设置界面打开后无法返回", {
	"attachments": {
		"local_log": {
			"text": recent_log_text,
			"filename": "recent_log.txt",
			"mime_type": "text/plain",
		},
	},
	"max_attachment_bytes": 512 * 1024,
})
```

`include_screenshot` 可把当前 Viewport 截图作为普通附件加入报告，`screenshot_path` 可额外把截图写到本地路径。截图捕获复用 [GFScreenshotUtility](../debug-visual-inspection/screenshots.md)，需要批量尺寸、语言或项目自定义路径策略时可以直接使用该工具。默认 `default_max_attachment_bytes` 会限制单个附件大小，避免支持报告在玩家入口无限膨胀；当前非正值仍表示关闭该显示级限制，而且尚无不可关闭的报告总字节上限，因此只能由受信内部工具使用，不能把调用方可控预算直接暴露给玩家或插件。Markdown 导出只输出附件摘要，不内联附件正文或二进制内容。

路径附件和可选输出路径都会先做词法根边界检查，并拒绝 `DirAccess` 能识别的链接组件；保存结果中的绝对目录会脱敏为 `<redacted_path>`，仅额外返回 `saved_filename`。这些 GDScript 检查不能承诺覆盖所有 Windows reparse 类型，也不能把检查与文件打开绑定成同一个原子操作；不可信本机对手模型需要项目独占暂存区或原生 no-follow/句柄身份适配。

## 提交流程

使用 `submit_report(report, transport, grant, options)` 将报告交给客服或反馈管线。`grant` 绑定接收方和 `support_report` 用途。`transport(report, options)` 收到报告与选项副本，须同步返回含布尔 `ok` 的字典。项目可以先将任务交给有界队列，成功入队后回执 `{ "ok": true }`，由消费者执行上传。

结果含 `ok`、`value`、`error`、`metadata`，调用过接收方时还含 `submitted_at_unix`。缺少布尔 `ok` 会返回 `invalid_transport_result`，可由工作流转为离线入队。玩家可见入口由项目决定披露字段、附件大小和截图许可。
