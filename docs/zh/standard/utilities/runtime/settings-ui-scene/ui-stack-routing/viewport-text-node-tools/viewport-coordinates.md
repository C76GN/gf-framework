# 视口与坐标转换

## 窗口观测、预览和 UI 缩放

每个窗口由项目指定一个组件应用显示偏好。加载页和主界面可以同时读取同一个 `GFWindowObserver`，无需等待框架初始化。订阅后立即读初值。主动隐藏或改绑前调用 `token.cancel()`。窗口或使用者离树时会自动释放令牌。窗口的 `tree_exiting` 回调中建立的订阅也在本次 `tree_exited` 时结束。窗口重新入树后需要重新订阅。

```gdscript
var token: GFLifetimeSubscription

func _ready() -> void:
	var window := get_window()
	token = GFWindowObserver.subscribe(window, self, _on_window)
	_on_window(GFWindowObserver.snapshot(window))

func _on_window(report: Dictionary) -> void:
	if not report.ok:
		return
	var sample: Dictionary = report.current
	var ui := GFWindowLayout.resolve_ui(sample.logical, requested_scale, 0.75, 1.5)
	if ui.ok:
		layout_panel(ui.layout, sample.pixels_per_unit)
```

`first` 保存本次绑定期的首次有效读数。`last_valid` 只供失效时诊断，布局仅使用有效的 `current`。`revision` 随窗口状态或显式失效递增，最后一人取消后结束本次绑定期。同一轮尺寸通知合并，回调中再次请求重采样会留到下一帧。系统遮挡变化或写入未触发尺寸信号的设置后，调用 `GFWindowObserver.invalidate(window)`。应用端按差异写入并读回，系统拒绝时等下一次外部输入。限幅只修改 `effective`，用户请求 `requested` 保持原值。

离线使用 `GFWindowLayout.preview_expand(Vector2i(2560, 1441), Vector2i(1280, 720), 1.0)`，Canvas Items + Expand + Fractional 的逻辑高度为 720。扩展参考尺寸后先向下取整，再应用内容倍率。其余模式使用 `measure(window)` 或 `from_mapping(content, logical)` 显式传入映射。`to_pixels` 与 `to_logical` 保留黑边偏移。相同逻辑尺寸也要检查实际像素密度。嵌入窗口只提供自身局部映射，跨窗口或 SubViewport 请提供完整变换。已裁切的 Surface 使用实际可见区域，避免重复扣减系统栏。


如果项目需要本地多人分屏、每玩家相机或简单的编辑器预览布局，可以使用 `GFViewportUtility`。它只创建和维护 `SubViewportContainer` / `SubViewport` 结构，并提供按索引挂载相机与后处理材质的 API，不接管玩家、镜头规则或场景生命周期。

```gdscript
var viewport_util := GFViewportUtility.new()
var viewports := viewport_util.setup_split_screen(%Root, 2, {
	"viewport_size": Vector2i(640, 360),
})
viewport_util.set_viewport_camera(0, $Camera2D)
```

默认情况下，`viewport_size` 会保持 SubViewport 的渲染尺寸，`viewport_resolution_scale` 会按比例缩放该尺寸；需要让 SubViewport 跟随容器大小时，可在 options 中传入 `"stretch": true`。`clear_split_screen()` 会立即把旧 `GridContainer` 和已挂载相机从当前树上移除，再按参数决定是否释放相机，便于同一帧重建布局或切换分屏配置。

`viewport_resolution_scale` 只接受有限值，`NaN` / `Inf` 不会覆盖最后一个有效缩放。Control 到窗口矩形换算以及安全区换算也会在 `roundi()` 或 Control theme 写入前验证全部浮点输入；任一矩形、偏移、Viewport 尺寸或边距不是有限值时返回 `ok = false`，`apply_safe_area_margins()` 返回 `false` 且不会部分覆盖现有边距。

同一个工具还提供少量不绑定输入来源的坐标辅助。`screen_to_world_ray_3d(camera, screen_position, length)` 可从 Camera3D 和 Viewport 坐标生成射线，`raycast_from_screen_3d()` 在此基础上执行物理射线检测，`world_to_screen_3d()` 做 3D 投影；无效 Camera3D 会返回 `Vector2.ZERO`，需要失败原因时使用 `world_to_screen_3d_report()`。2D 侧可用 `world_to_screen_2d(canvas_item, world_position)` 与 `screen_to_world_2d(canvas_item, screen_position)` 在 CanvasItem 世界坐标和屏幕坐标之间转换。

这些方法不读取鼠标、不选择玩家、不决定命中对象含义，只提供稳定几何转换。

需要把 Godot UI 区域同步给原生平台视图、外部 overlay 或编辑器预览时，可用 `get_control_window_rect(control, viewport)` 读取 Control 全局矩形并换算为物理窗口像素。纯计算场景使用 `calculate_control_window_rect(control_rect, viewport_size, window_size, options)`，返回值包含 `ok`、`rect`、`scale_x`、`scale_y`、`content_rect` 和原始尺寸。窗口存在 letterbox、HiDPI 内容区或嵌入式 viewport 偏移时，传入 `"content_rect": Rect2i(...)`；只需要整体偏移时可传 `"viewport_offset"`。实测换算保留画布和窗口的浮点变换，在最后分别舍入矩形的位置与大小。报告中的整数内容区只供展示，不参与反推像素位置。调用方仍负责外部视图的创建、权限和生命周期。

## 窗口可见区和手势安全区

调用 `get_window_safe_areas(get_window())` 获取当前原生窗口的逻辑矩形。检查 `ok` 后，读数使用 `visible`，拖动控件在 `gesture_known` 为真时使用 `gesture`。已知的空矩形表示没有可用空间。未知时由项目决定是否追加设计留白。铺满窗口的容器可用 `apply_display_safe_area_margins(container, {"bottom": 16.0})` 应用可见区及项目逻辑边距。

默认采样使用目标窗口的客户区、屏幕可用区域和窗口内容变换。在 Android 和 iOS 上，GF 会先取得目标窗口当前所在的屏幕编号，再读取该屏幕的显示安全区。默认手势信息为未知。项目可传入同步的 `sampler(window)`，返回同一时刻、同一显示物理像素坐标系的 `surface` 与 `visible`，可选 `gesture`。三个字段均为 Rect2i。平台 Surface 与 Godot 客户区的尺寸或内容映射不同时，另传局部像素矩形 `content: Rect2`。Android 项目插件可将 WindowInsets 和渲染 Surface 边界归一到这一坐标系。选取系统手势类型、读取插件数据及订阅设备变化由项目负责。

纯换算入口 `calculate_window_safe_areas(sample, content, logical)` 的第二个参数是内容在 Surface **局部像素**中的矩形，第三个是对应的逻辑矩形。等比缩放产生黑边时传入黑边内的内容。示例中的窗口未缩放。

| 1600 × 900 横屏 | Surface | 可见区和手势样本 | 逻辑结果 |
| --- | --- | --- | --- |
| 全屏、左侧挖孔 | (0,0,1600,900) | visible=(136,0,1464,900) | 可见区左侧留 136 |
| 系统已裁掉挖孔 | (136,0,1464,900) | 同上 | 可见区从局部 x=0 开始 |
| 底部 80 像素由系统优先接管滑动 | 同上 | 另传 gesture=(0,0,1600,820) | 可见高度 900，手势安全高度 820 |

升级时将旧的 `calculate_safe_area_margins()` 与 `get_display_safe_area_margins()` 替换为上述查询。不要把显示器安全矩形直接除以窗口尺寸。嵌入式或项目自定义渲染表面应使用纯换算入口并提供实际映射。
