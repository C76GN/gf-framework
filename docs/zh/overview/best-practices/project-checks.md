# 项目回归与诊断

## 判断一次检查能否放行

在 GF 源码仓库中执行 `python tools/gf_project_checks.py --help`。保留完整的 `tools/` 目录，包括 `gf_project_gut_hook.gd.txt`。脚本复用仓库的进程监督与安装校验组件，适合由项目的 CI 调用。需要 Python 3.11 或以上，运行测试还需要 Godot 与项目里的 GUT。命令在标准输出写 JSON。CI 必须同时检查退出码和 `ok`，输出丢失时保持未完成状态。

| 退出码 | status | 含义 |
|---|---|---|
| 0 | passed | 请求范围内的全部检查通过 |
| 1 | failed | 检查已完成，发现不符合要求的内容 |
| 2 | incomplete | 未能证明检查完成，例如超时、漏跑、证据损坏、输入不受支持 |

### GUT 和文件覆盖

```shell
python tools/gf_project_checks.py gut --project ../game --godot godot --import --script tests/test_menu.gd --script tests/test_save.gd
python tools/gf_project_checks.py junit --project ../game --script tests/test_menu.gd --report menu.xml
python tools/gf_project_checks.py coverage --plan expected.json --report observed.json
```

- `gut` 只运行显式选择的脚本。适用于顶层 `func test_*` 声明的普通测试，参数化测试以 GUT 输出的方法为单位。嵌套类、动态生成的测试和需要专用钩子的套件请使用宿主入口。项目要提供完整的预期脚本列表，未选脚本不计入结论。
- 每个进程独占临时用户配置。导入仍会更新项目的 Godot 缓存，测试也能访问项目文件，建议在隔离的工作副本中运行。工具检查进程退出、超时、输出截断、原生日志、用例归属和计数、重复、缺失、跳过及零断言。确需免除某个零断言检查时传入 `--allow-zero tests/test_menu.gd::test_fixture`。允许项必须对应选中的真实用例。GUT 的 `no asserts` 仅在断言数确为零且命中该用例的豁免时通过。失败、跳过和错误始终阻止放行。GUT 断言失败并以 1 退出时保留失败用例。异常退出不能靠一份通过报告放行。
- `gut` 在临时目录部署运行后钩子，记录 GUT 已处理的 `push_error`。每份日志按完整消息和次数单独核对。多出的同名错误、未处理的错误或缺少钩子记录都会阻止放行。
- `junit` 只核对已有报告，结果带 `evidence=report_only`，不能证明原进程正常退出。
- `coverage` 用于对接项目的静态检查器。计划示例为 `{"run":"build-42","files":["ui/menu.gd"]}`。报告另需 `"complete":true` 和 `"diagnostics":[]`。由调度方提供本次唯一标识，实际文件列表来自检查器的完成事件。缺文件、多文件和旧批次都不能放行。

### 固定来源与核对安装

```shell
python tools/gf_project_checks.py pin --repo . --commit FULL_COMMIT_ID --with-gut
python tools/gf_project_checks.py vendor --repo . --project ../game --lock ../game/.gf/vendor.lock.json
```

把 `FULL_COMMIT_ID` 换成评审过的 40 位提交号。保存成功输出作为锁文件，单独使用 GF 时省略 `--with-gut`。工具不切换分支、不联网、不更新项目。省略 `--lock` 时只在 `.gf/vendor.lock.json`、`GF_REVISION`、`docs/framework_source.json`、`FRAMEWORK_VERSION.txt` 中有唯一记录时自动选择。

也可通过 `--lock` 指定 `gf_verify_install.py` 生成的 GF 单组件 Git 锁。来源校验以传入的本地 Git 仓库和锁文件为信任起点。逐组件核对提交、目录树、工作目录中的路径与字节，在 Git 工作区还会核对索引。游戏位于仓库子目录时，检查父仓库中对应目录的索引。它不验证发布者签名。换行变化和可识别的 Python 缓存单独标注，仍计为差异。平台无法验证的权限位有单独计数。

### 验证导出包

```shell
python tools/gf_project_checks.py export --archive player.pck --target windows --plan windows.json
python tools/gf_project_checks.py export --report inventory.json --target windows --plan windows.json
```

```json
{
  "target": "windows",
  "required": ["main.tscn", "project.binary"],
  "forbidden": ["tests/", "platform/android/", "addons/gut/"],
  "sha256": {}
}
```

按平台分别维护策略。检查归档时必须传入实际平台，检查清单时提供的 `--target` 也必须与策略和报告一致。`.remap` 只支持单个 `[remap]` 段中的唯一 `path="res://…"`，歧义重定向会阻止放行。可直接读取目录位于数据之后的独立未加密 Godot PCK v4 和 ZIP，校验物理路径、`.remap` 的目标、禁止目录及指定物理文件的 SHA-256。ZIP 使用包内完整路径。导入资源的 `.import` 与转换后文件应分别列入策略。包大小、ZIP 展开总量上限均为 8 GiB，条目上限 20 万。

其他打包方式可提供由最终产物提取的清单，例如 `{"complete":true,"target":"windows","entries":[{"path":"main.tscn.remap","destination":"main.scn"},{"path":"main.scn"},{"path":"project.binary"}]}`。策略要求摘要时相应条目还须携带 `sha256`。不要用源项目文件列表代替实际产物。

## 从慢帧回看操作

```gdscript
var frames: GFFrameIntervalSeries = GFFrameIntervalSeries.create(600)

func record_frame(elapsed_us: int, operation: String, screen: String) -> void:
	frames.record_operation(elapsed_us, 16667, operation, screen)

func snapshot(logs: GFLogUtility, baseline: GFFrameIntervalSeries) -> Dictionary:
	return {
		"timeline": frames.get_timeline(120),
		"comparison": frames.compare_with(baseline, 5, 16667),
		"incident": logs.capture_incident(32, GFLogUtility.LogLevel.INFO, PackedStringArray(["count"])),
	}
```

项目用单调时钟取得相邻帧间隔，暂停或漏采时调用 `break_continuity`。时间轴只为超预算帧记录短标签。用 `get_peak_timeline(80)` 绘制 80 列预览，每列保留最高耗时帧，`contains_break` 标出断点。比较使用两个序列中的全部保留样本，差值为当前减对照。保留样本数量、连续性和设备环境便于判断可比性。日志行包含时间、级别、标签、正文、追踪标识与允许的标量上下文，可逐项绑定到列表，也可将 `incident.text` 赋给普通 Label。项目应在错误处理入口主动截取并按需要持久化。未捕获的进程崩溃没有机会执行该调用。操作名、场景名、日志正文和标签中请勿写入用户输入或凭据。

## 运行时接入

| 需求 | 入口和约束 |
|---|---|
| 轮询后台工作 | 主线程使用 `GFBackgroundWorkUtility.is_thread_work_idle()`。不构造全量快照，资源代理尚未返回的请求需另行核对。 |
| 键盘与安全区 | 用同一窗口的局部像素矩形表示安全区和键盘。窗口被系统缩小时以实际内容区为准。布局完成后调用 `GFWindowLayout.reveal_input(scroll, field, safe_pixels, keyboard_pixels)`，等下一次布局再复查。计算可见区时扣除面板边距和可见滚动条。外层裁剪区限制可见范围。内层裁剪区若已遮住输入框，滚动内容也无法将它露出。遇到悬浮键盘时分别检查上下两侧，按滚动步长、整数取整和页末限制选择能完整显示输入框的最短位移。没有可行位置时保持原偏移。只支持同一视口内的单层纵向滚动。输入框必须沿连续的 CanvasItem 父链继承滚动内容的变换。中间隔有普通 Node、CanvasLayer 或顶层画布项时，返回 `false` 并保持原滚动位置。自定义滚动用 `resolve_keyboard` 获取逻辑坐标差值。 |
| 历史按钮 | 两个按钮入树后调用 `history.bind_history_buttons(undo_button, redo_button)`。按钮离树或服务释放时自动解绑，也可调用返回句柄的 `cancel()`。 |
| 文件写入 | `GFFileCommit.replace` 的状态、路径及恢复边界见[文件与字节](../../kernel/index.md)。 |
| Schema | `schema.to_json_schema()` 生成 JSON Schema 2020-12 的结构投影，支持嵌套、数组、允许空值和额外字段策略。检查 `ok` 和 `omitted`，规则、隐式转换、默认值填充及 Godot 特有类型仍由 GF 处理。 |
| 几何 | `GFCurve2DMath.signed_distance_to_capsule` 在内部返回负数。用 `polyline_intersections` 计算两条折线的交点或共线重叠段。曲线先离散化，精度取决于采样密度。最多比较 65536 对。 |
| 弱网测试 | 网络扩展的 `GFNetworkPacketSimulator.schedule(PackedInt64Array([0, 10, 20]), 42, 80, 60, 100, 50)` 以毫秒和千分概率生成投递序列。遍历 `deliveries`，按 `at_msec` 推进测试时钟，按 `index` 取原消息，`copy` 区分副本。可用相同种子复现，不占用实际网络。 |

另见[设置与改键示例](settings-panel.md)、[真实页面对照](../../editor/tools/ui-review.md)、[配置管线](../../editor/tools/config-pipeline.md)与[资产浏览](../../editor/tools/asset-browser.md)。
