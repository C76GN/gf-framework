# 指针活动与手势摘要

## 原始触摸与鼠标模拟

同一活动工具在信号回调里再次收到输入时，立即按设备、触点和按键确认接纳。返回值反映接纳结果。当前样本的移动与拖拽通知完成后，再按接纳顺序派发后续移动、释放和按下。原始事件应视为只读。reset_activity() 立即作废旧队列，结束回调重新按下时仍会撤销旧释放回执。一次同步调用链最多接纳 1,024 个样本，超限拒绝新样本并重置，以免回调无限反馈。

Godot 可能先送达模拟事件，再送达原始事件。`GFPointerActivityUtility` 和 `GFPointerGestureUtility` 同时追踪触摸和鼠标时，按 `InputEvent.DEVICE_ID_EMULATION` 跳过模拟副本，保留真实设备编号。只追踪一种来源时，可继续通过另一种设备模拟该来源。例如 `track_touch = false` 的鼠标工具仍可使用触摸模拟鼠标。项目全局开关保持原值。

`track_mouse`、`track_touch` 和 `mouse_button_index` 用于接纳新的按下。按住期间改变这些设置后，原设备和按键或触点编号仍能完成移动和释放，包括已接纳的模拟输入。要立即取消追踪，可调用 `reset_activity()` 或 `reset_gesture()`。

完整转发时调用 `handle_input_event(event)`。即使只追踪一种来源，模拟副本也不会触发业务回调。紧接着的原始按下决定是否开始追踪，信号保留原始事件和指针身份。只转发模拟指针的项目需要整段调用 `handle_input_event(event, true)`。此时立即按收到的模拟事件处理，无法还原真实设备或缺失的修饰键。

## 长按与首次按下

Android 和 iOS 可将同一触点的长按作为带 `long_press` 的按下事件再次送达。对于已经按下的触点，`GFPointerGestureUtility` 的 `gesture_updated` 用 `source == &"touch_long_press"` 报告长按，保留最近一次移动的位置，平移增量为零。业务若要在长按时弹出菜单，请监听这个来源。只有首次按下触发 `touch_press`。

触点由设备和触点编号共同标识。捕获期间，其他设备的同编号事件无法接管、移动或释放这个触点。释放或重置后该编号可重新使用。

拖动中如果系统重发长按起点，随后同一触点的松手仍带长按标记、坐标又完全相同，手势、拖拽和画布放置使用最后一次有效移动的位置。画布直接提交最后有效的世界坐标预览，包括吸附结果。视图缩放、平移和画布尺寸变化都不会重新投影陈旧的松手坐标，放置历史记录与预览保持一致。后续拖动会清除这次重发记录。普通松手或松手带来的新坐标仍是终点，取消不会提交放置。拖拽结束信号保留原始输入事件，业务可同时读取修正后的终点和原始坐标。

拖动期间画布可能平移或缩放时，请从按下到释放统一调用 `handle_screen_input_event()`。画布用变换前的 Viewport 坐标识别重发，用局部坐标保留预览。`handle_input_event()` 只收到局部坐标，无法还原画布移动前的屏幕位置。请保持输入坐标系稳定。

指针活动、手势工具和画布只接纳编号非负的触点。转发或回放时也应保留真实设备和触点编号。没有收到初始按下时，单独的长按不会捕获触点。指针活动保留拖动起点和拖动状态，触屏按钮、摇杆、空间画布和改键检测不会因长按重新取得触点。普通触摸绑定不把长按通知当成新按下，仍处理携带长按标记的抬起。设备事件摘要的 `long_press` 保留原始标记。启用长按模拟右键时，双输入工具使用原始触摸的 `long_press` 标记。

如果项目需要把鼠标或触摸事件整理成“按下、移动、拖拽、空闲”的通用状态，而不是立刻绑定到按钮、棋盘或摄像机业务，可以注册或直接持有 `GFPointerActivityUtility`。

它不会读取全局 `Input`，也不会消费事件；项目在 `_input(event)` 中显式转发即可。

```gdscript
# 接入片段：对应 Utility 须已注册且架构已就绪。
var pointer := Gf.get_utility(GFPointerActivityUtility) as GFPointerActivityUtility
pointer.drag_threshold_pixels = 8.0
pointer.idle_threshold_seconds = 0.5

## 只采集指针活动，不消费事件或决定拖拽业务。
func _input(event: InputEvent) -> void:
	pointer.handle_input_event(event)

## 用项目帧时钟推进空闲判断；只转发事件无法发现持续无输入。
func _process(delta: float) -> void:
	pointer.tick(delta)
```

`GFPointerActivityUtility` 发出 `pointer_pressed`、`pointer_moved`、`pointer_drag_started`、`pointer_dragged`、`pointer_drag_ended`、`pointer_released` 和空闲相关信号，只描述输入活动本身。

触点释放时，活动工具先清空按压与拖动状态，再通知拖动结束。信号回调中开始新按压或调用 `reset_activity()` 会使旧事件尚未执行的通知失效。例如 `pointer_drag_ended` 回调开始新按压后，旧 release 不再清除新状态，也不再补发可能被误认为新手势结束的 `pointer_released`；新按压由后续对应释放事件结束。

是否把拖拽解释成地图平移、物品拖放、框选、UI 滚动或编辑器画刷，应继续留在项目层或具体工具层。

## 手势摘要

需要把单指移动、双指缩放、双指旋转、触控板 pan / magnify 或鼠标滚轮统一为数据时，可以使用 `GFPointerGestureUtility`。它输出 `Dictionary` 摘要，不直接修改 Camera、Control、Node2D 或业务对象。

```gdscript
# 接入片段：手势 Utility 只生成数据，视图变换仍由项目负责。
var gesture := Gf.get_utility(GFPointerGestureUtility) as GFPointerGestureUtility

## 将原始输入交给摘要器；不在这里绑定相机或控件行为。
func _input(event: InputEvent) -> void:
	gesture.handle_input_event(event)

## 在视图接入时订阅摘要；回调中的数值供项目映射到具体交互。
func _ready() -> void:
	gesture.gesture_updated.connect(func(snapshot: Dictionary, _event: InputEvent) -> void:
		var pan_delta := snapshot["pan_delta"] as Vector2
		var scale := float(snapshot["scale"])
	)
```

摘要包含 `active`、`source`、`pointer_count`、`pointer_ids`、`center`、`previous_center`、`pan_delta`、`scale`、`rotation_delta`、`distance`、`previous_distance` 和 `primary_pointer_id`。项目可把这些值映射到地图拖动、相机缩放、画布操作或自定义控件，但这些策略不属于输入层。

鼠标与触摸属于不同身份域：运行时摘要当前以 `-2` 表示鼠标拖拽指针，触点保留 `InputEventScreenTouch.index`，`-1` 只表示没有 primary pointer。这样 touch index 0 与鼠标可以同时活动并独立释放。项目不应把 `pointer_ids` 当作纯 touch index；若只接受触摸，应同时根据事件来源或自己的输入模式过滤。

`GFPointerGestureUtility.calculate_gesture()` 也可以直接对两组指针位置字典做纯数据计算，适合编辑器工具、录制回放或测试中复用同一套手势数学。
