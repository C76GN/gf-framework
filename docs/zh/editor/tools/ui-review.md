# 真实页面对照

在文件系统或场景标签右键一个已保存的场景，选择 **对照此场景…**。也可以在 GF 工具地图打开窗口，再选择目标。该工具由独立编辑器工具包 `gf.tool.ui_review` 提供，可以在静态页面或带动效的页面上使用。

选择项目自己的 PackedScene、状态标识和采样时刻。填写窗口尺寸、语言、UI 缩放列表，运行后可并排看图。选择 **实播所选场景** 会使用第一组配置打开独立游戏窗口，可验证只支持向前模拟的项目动作。关闭窗口或停止采样即可返回。每个组合由独立游戏进程运行，并使用自己的临时用户目录。结果目录内的 PNG 以及 JSON 记录实际窗口、语言、控件路径、矩形和文本。若项目采用自定义缩放或延迟布局，使用可选场景钩子对齐正式流程。

`Label` 的布局记录同时保存 `source_text`（原始文本）和 `text`（遵循控件自动翻译设置的文本）。换行、裁切和最终字形可以在同一组 PNG 中核对。实播在场景准备完成前退出时，工具窗口会显示失败原因和日志目录。

| 可选方法 | 调用时机 |
|---|---|
| `configure_ui_review(options)` | 根节点入树前，注入同一状态、语言、缩放、种子和样例数据 |
| `prepare_ui_review(options)` | 节点就绪后，可等待布局、应用项目自己的界面倍率 |
| `sample_ui_review(seconds)` | 采图前按同一时刻定位表现。未提供时等待指定时长 |

默认窗口组合包括 1280×720、960×540、1470×630 和 540×810。状态、种子和采样秒数在各组合中保持一致。结果支持滚轮和滚动条。点击缩略图查看原始 PNG，在预览窗口切换“原始大小（1:1）”；返回后保留浏览位置。“打开结果目录”定位本批次的 PNG 与 JSON。若所有缩略图均为纯色，可检查样例是否已显示要比较的内容。

采样进程会从磁盘重新打开场景。编辑中的页面或配方需要先保存，页面引用的资源才会随这次采样加载。

## 回放按钮与焦点路径

采样用例可在场景根节点提供以下两个方法。这里假定场景已有名为 Open 的按钮，按下后项目打开详情页并将焦点交给 Details/Close。

```gdscript
func get_ui_review_plan(_options: Dictionary) -> Dictionary:
	return {
		"edges": {
			"select": {
				"from": "home", "to": "home", "target": "Open", "action": "focus"
			},
			"open": {
				"from": "home", "to": "details", "target": "Open",
				"focus": "Details/Close", "wait_frames": 10
			},
		},
		"route": ["select", "open"],
	}

func get_ui_review_state() -> String:
	return "details" if $Details.visible else "home"
```

每条边指定起点、终点及相对样例根的目标路径。默认 `press` 先让可用按钮获取焦点，再向所属视口发送配对的 `ui_accept` 按下与释放事件，走按钮原生处理流程。不能获取焦点时改用 `click`，在按钮中心检查鼠标命中并点击。需要验证遮挡时请显式选择 `click`。两种原生操作都要在输入期间收到目标按钮的 `pressed` 信号。输入被拦截时返回 `not_activated`，即使起点和终点相同也不计入覆盖。数据是否成功保存仍由项目断言。`focus` 只转移焦点，`signal` 只发出 `pressed` 信号，适合单独验证监听器。局部视口回放不能证明设备触摸和操作系统输入正常。

回放在 `prepare_ui_review` 后、`sample_ui_review` 前运行，实播跳过自动回归。每步默认等一帧，可用 `wait_frames` 指定最多 120 帧。协调器仍按整个用例限制时间。

项目测试也可直接调用 `await GFUIReviewReplay.run(fixture, plan)`。计划最多 256 条边和 512 次操作。全部已声明的边都必须在本次路径上实际通过。各用例的 JSON 在 `regression` 下保存 `trace`、`visited`、`missing` 和 `status`，失败会反馈给编辑器。路径不可达或应独立准备的起点可拆分为不同样例。

## 检查截图

可选钩子 `get_ui_review_baseline(options)` 返回 `{"image": expected_image, "tolerance": 3, "allowed_pixels": 10}`。由项目按窗口、缩放、语言和状态选择基线并提供已解码的 Image。没有该钩子时仅保存截图。提供钩子却缺少图片时用例失败。

已有图片可直接调用 `GFUIReviewComparison.compare_images(actual, baseline)`，传入与钩子返回值相同的字典。同尺寸的未压缩图片按 RGBA8 比较，上限为 8388608 像素。任一通道绝对差超过 `tolerance` 的像素计一次，变化数超过 `allowed_pixels` 则失败。两个阈值默认为零。报告保留变化像素总数、最大通道差和实际截图，不覆盖基线。
