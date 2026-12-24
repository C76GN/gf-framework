## GFViewportUtility: 通用 SubViewport 布局管理工具。
##
## 用于本地多人、调试监视器、小地图或多视角预览等场景。它只管理 Viewport
## 容器、相机挂载和后处理材质，不接管玩家、场景切换或输入规则。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFViewportUtility
extends GFUtility


# --- 信号 ---

## 分屏布局创建完成后发出。
## [br]
## @api public
## [br]
## @param viewports: 当前 SubViewport 列表副本。
## [br]
## @schema viewports: Array，由分屏布局创建的 SubViewport 实例。
signal split_screen_configured(viewports: Array)

## 分屏布局被清理后发出。
## [br]
## @api public
signal split_screen_cleared


# --- 公共变量 ---

## 子 viewport 渲染尺寸缩放。1 表示使用配置尺寸。
## [br]
## @api public
var viewport_resolution_scale: float = 1.0:
	set(value):
		if not is_finite(value):
			return
		viewport_resolution_scale = maxf(value, 0.01)

## 新建 SubViewport 是否禁用 3D。
## [br]
## @api public
var default_disable_3d: bool = false

## 新建 SubViewport 是否启用透明背景。
## [br]
## @api public
var default_transparent_bg: bool = false


# --- 私有变量 ---

## 弱引用当前分屏布局根 Control，供 tick 检测根节点释放。
## [br]
## @api private
## [br]
var _root_ref: WeakRef = null

## 当前分屏布局创建的 GridContainer 根节点。
## [br]
## @api private
## [br]
var _grid: GridContainer = null

## 按分屏槽位顺序保存创建的容器节点。
## [br]
## @api private
## [br]
var _containers: Array[SubViewportContainer] = []

## 按分屏槽位顺序保存创建的子 Viewport。
## [br]
## @api private
## [br]
var _viewports: Array[SubViewport] = []

## 按槽位保存已挂载相机；未设置相机的槽位为 null。
## [br]
## @api private
## [br]
var _cameras: Array[Node] = []


# --- 公共方法 ---

## 创建 1 到 4 个 SubViewport 的分屏布局。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param root: 承载布局的 Control。
## [br]
## @param viewport_count: 目标 viewport 数量；小于等于 0 时只清理。
## [br]
## @param options: 可选设置，支持 viewport_size、columns、disable_3d、transparent_bg、stretch。
## [br]
## @return 当前 SubViewport 列表副本。
## [br]
## @schema options: Dictionary，包含 viewport_size: Vector2i 或 Vector2、columns: int、disable_3d: bool、transparent_bg: bool 和 stretch: bool。
func setup_split_screen(
	root: Control,
	viewport_count: int,
	options: Dictionary = {}
) -> Array[SubViewport]:
	clear_split_screen(false)
	if not is_instance_valid(root) or viewport_count <= 0:
		return []

	var count: int = clampi(
		viewport_count,
		1,
		4
	)
	_root_ref = weakref(root)
	_grid = GridContainer.new()
	_grid.name = "GFViewportGrid"
	var default_columns: int = _get_default_columns(count)
	_grid.columns = GFVariantData.get_option_int(
		options,
		"columns",
		default_columns
	)
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(_grid)

	for index: int in range(count):
		_create_viewport_slot(index, options)

	split_screen_configured.emit(get_viewports())
	return get_viewports()


## 清理当前分屏布局。
## [br]
## @api public
## [br]
## @param free_cameras: 是否连同已挂载相机一起释放。
func clear_split_screen(free_cameras: bool = false) -> void:
	for camera: Node in _cameras:
		if not is_instance_valid(camera):
			continue
		var camera_parent: Node = camera.get_parent()
		if (
			camera_parent != null
			and (
				camera_parent in _viewports
				or free_cameras
			)
		):
			camera_parent.remove_child(camera)
		if free_cameras:
			camera.queue_free()

	if is_instance_valid(_grid):
		var grid_parent: Node = _grid.get_parent()
		if grid_parent != null:
			grid_parent.remove_child(_grid)
		_grid.queue_free()

	_root_ref = null
	_grid = null
	_containers.clear()
	_viewports.clear()
	_cameras.clear()
	split_screen_cleared.emit()


## 获取当前 SubViewport 数量。
## [br]
## @api public
## [br]
## @return viewport 数量。
func get_viewport_count() -> int:
	return _viewports.size()


## 获取当前 SubViewport 列表副本。
## [br]
## @api public
## [br]
## @return viewport 列表。
func get_viewports() -> Array[SubViewport]:
	return _viewports.duplicate()


## 获取指定索引的 SubViewport。
## [br]
## @api public
## [br]
## @param index: viewport 索引。
## [br]
## @return SubViewport；不存在时返回 null。
func get_viewport(index: int) -> SubViewport:
	if index < 0 or index >= _viewports.size():
		return null
	return _viewports[index]


## 获取指定索引的 SubViewportContainer。
## [br]
## @api public
## [br]
## @param index: viewport 索引。
## [br]
## @return SubViewportContainer；不存在时返回 null。
func get_container(index: int) -> SubViewportContainer:
	if index < 0 or index >= _containers.size():
		return null
	return _containers[index]


## 将相机挂载到指定 SubViewport。
## [br]
## @api public
## [br]
## @param index: viewport 索引。
## [br]
## @param camera: Camera2D 或 Camera3D 节点。
## [br]
## @return 挂载成功返回 true。
func set_viewport_camera(index: int, camera: Node) -> bool:
	var viewport: SubViewport = get_viewport(index)
	if viewport == null or not is_instance_valid(camera):
		return false
	if camera.get_parent() != null and camera.get_parent() != viewport:
		push_warning("[GFViewportUtility][viewport_utility.camera_already_parented] The camera already has another parent and was not reparented automatically.")
		return false

	var previous: Node = _get_camera_at(index)
	if (
		is_instance_valid(previous)
		and previous != camera
		and previous.get_parent() == viewport
	):
		viewport.remove_child(previous)

	if camera.get_parent() == null:
		viewport.add_child(camera)
	_cameras[index] = camera
	_activate_camera(camera)
	return true


## 设置指定 SubViewportContainer 的后处理材质。
## [br]
## @api public
## [br]
## @param index: viewport 索引。
## [br]
## @param material: 材质；传 null 可清除。
## [br]
## @return 设置成功返回 true。
func set_postprocess_material(index: int, material: Material) -> bool:
	var container: SubViewportContainer = get_container(index)
	if container == null:
		return false
	container.material = material
	return true


## 从屏幕/Viewport 坐标构建 3D 射线。
## [br]
## @api public
## [br]
## @param camera: 用于投射的 Camera3D。
## [br]
## @param screen_position: Viewport 内的屏幕坐标。
## [br]
## @param length: 射线长度。
## [br]
## @return 包含 ok、origin、direction、end 的字典。
## [br]
## @schema return: Dictionary，包含 ok: bool、origin: Vector3、direction: Vector3 和 end: Vector3。
func screen_to_world_ray_3d(
	camera: Camera3D,
	screen_position: Vector2,
	length: float = 1000.0
) -> Dictionary:
	if not is_instance_valid(camera) or length <= 0.0:
		return {
			"ok": false,
			"origin": Vector3.ZERO,
			"direction": Vector3.ZERO,
			"end": Vector3.ZERO,
		}

	var origin: Vector3 = camera.project_ray_origin(screen_position)
	var direction: Vector3 = camera.project_ray_normal(screen_position).normalized()
	return {
		"ok": true,
		"origin": origin,
		"direction": direction,
		"end": origin + direction * length,
	}


## 从屏幕/Viewport 坐标执行 3D 射线检测。
## [br]
## @api public
## [br]
## @param camera: 用于投射的 Camera3D。
## [br]
## @param screen_position: Viewport 内的屏幕坐标。
## [br]
## @param collision_mask: 物理碰撞层掩码。
## [br]
## @param length: 射线长度。
## [br]
## @param exclude: 要排除的 RID 列表。
## [br]
## @return 包含射线信息、hit 标记和 result 的字典。
## [br]
## @schema return: Dictionary，包含物理射线检测得到的 ok、origin、direction、end、hit 和 result。
func raycast_from_screen_3d(
	camera: Camera3D,
	screen_position: Vector2,
	collision_mask: int = 0xffffffff,
	length: float = 1000.0,
	exclude: Array[RID] = []
) -> Dictionary:
	var ray: Dictionary = screen_to_world_ray_3d(
		camera,
		screen_position,
		length
	)
	ray["hit"] = false
	ray["result"] = {}
	if not GFVariantData.get_option_bool(ray, "ok"):
		return ray

	var world: World3D = camera.get_world_3d()
	if world == null:
		return ray

	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
		GFVariantData.get_option_vector3(ray, "origin"),
		GFVariantData.get_option_vector3(ray, "end"),
		collision_mask,
		exclude
	)
	var result: Dictionary = world.direct_space_state.intersect_ray(query)
	ray["hit"] = not result.is_empty()
	ray["result"] = result
	return ray


## 将 3D 世界坐标转换为屏幕/Viewport 坐标。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param camera: 用于投影的 Camera3D。
## [br]
## @param world_position: 3D 世界坐标。
## [br]
## @return 屏幕坐标；camera 无效时返回 Vector2.ZERO。需要失败原因时使用 world_to_screen_3d_report()。
func world_to_screen_3d(camera: Camera3D, world_position: Vector3) -> Vector2:
	if not is_instance_valid(camera):
		return Vector2.ZERO
	return camera.unproject_position(world_position)


## 将 3D 世界坐标转换为结构化屏幕/Viewport 坐标报告。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param camera: 用于投影的 Camera3D。
## [br]
## @param world_position: 3D 世界坐标。
## [br]
## @return 投影报告。
## [br]
## @schema return: Dictionary，包含 ok、reason、screen_position 和 world_position；失败时 screen_position 为 Vector2.ZERO。
func world_to_screen_3d_report(camera: Camera3D, world_position: Vector3) -> Dictionary:
	if not is_instance_valid(camera):
		return {
			"ok": false,
			"reason": "invalid_camera",
			"screen_position": Vector2.ZERO,
			"world_position": world_position,
		}
	return {
		"ok": true,
		"reason": "",
		"screen_position": camera.unproject_position(world_position),
		"world_position": world_position,
	}


## 将 CanvasItem 所在世界坐标转换为屏幕/Viewport 坐标。
## [br]
## @api public
## [br]
## @param canvas_item: 参考 CanvasItem。
## [br]
## @param world_position: 2D 世界坐标。
## [br]
## @return 屏幕坐标。
func world_to_screen_2d(canvas_item: CanvasItem, world_position: Vector2) -> Vector2:
	if not is_instance_valid(canvas_item):
		return world_position
	return canvas_item.get_global_transform_with_canvas() * world_position


## 将屏幕/Viewport 坐标转换为 CanvasItem 所在世界坐标。
## [br]
## @api public
## [br]
## @param canvas_item: 参考 CanvasItem。
## [br]
## @param screen_position: 屏幕坐标。
## [br]
## @return 2D 世界坐标。
func screen_to_world_2d(canvas_item: CanvasItem, screen_position: Vector2) -> Vector2:
	if not is_instance_valid(canvas_item):
		return screen_position
	return canvas_item.get_global_transform_with_canvas().affine_inverse() * screen_position


## 将 Viewport 逻辑坐标中的 Control 矩形换算为物理窗口像素矩形。
##
## 适合需要把 Godot UI 区域同步给原生 overlay、平台控件或工具预览的桥接层。
## 该方法只做坐标换算，不创建或管理任何外部视图。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param control_rect: Control 的全局矩形，单位为 Viewport 逻辑坐标。
## [br]
## @param viewport_size: Viewport 可见尺寸。
## [br]
## @param window_size: DisplayServer 物理窗口尺寸。
## [br]
## @param options: 可选项，支持 content_rect 与 viewport_offset，用于 letterbox、HiDPI 或嵌入窗口映射。
## [br]
## @schema options: Dictionary，可包含 content_rect: Rect2i 或 Rect2；未提供 content_rect 时可用 viewport_offset: Vector2i/Vector2 叠加窗口偏移。
## [br]
## @return 窗口矩形报告。
## [br]
## @schema return: Dictionary，包含 ok、rect、position、size、scale_x、scale_y、mapping_mode、content_rect、viewport_offset、control_rect、viewport_size 和 window_size。
func calculate_control_window_rect(
	control_rect: Rect2,
	viewport_size: Vector2,
	window_size: Vector2i,
	options: Dictionary = {}
) -> Dictionary:
	if (
		not _is_finite_rect2(control_rect)
		or not _is_finite_vector2(viewport_size)
		or not _control_window_options_are_finite(options)
	):
		return _make_control_window_rect_report(
			control_rect,
			viewport_size,
			window_size,
			Rect2i(),
			options
		)
	var content_rect: Rect2i = _resolve_control_window_content_rect(options, window_size)
	var report: Dictionary = _make_control_window_rect_report(
		control_rect,
		viewport_size,
		window_size,
		content_rect,
		options
	)
	if (
		viewport_size.x <= 0.0
		or viewport_size.y <= 0.0
		or content_rect.size.x <= 0
		or content_rect.size.y <= 0
	):
		return report

	var scale_x: float = float(content_rect.size.x) / viewport_size.x
	var scale_y: float = float(content_rect.size.y) / viewport_size.y
	var physical: Rect2 = Rect2(
		content_rect.position.x + control_rect.position.x * scale_x,
		content_rect.position.y + control_rect.position.y * scale_y,
		control_rect.size.x * scale_x,
		control_rect.size.y * scale_y
	)
	return _finish_control_projection(
		report,
		physical,
		scale_x,
		scale_y
	)


## 读取 Control 所属原生窗口的像素矩形。嵌入窗口或 SubViewport 需显式提供映射并用 calculate_control_window_rect。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param control: 目标 Control。
## [br]
## @param viewport: 可选 Viewport；为空时使用 control 所在 Viewport。
## [br]
## @return 窗口矩形报告。
## [br]
## @schema return: Dictionary，包含 ok、rect、position、size、scale_x、scale_y、mapping_mode、content_rect、viewport_offset、control_rect、viewport_size 和 window_size。
func get_control_window_rect(control: Control, viewport: Viewport = null) -> Dictionary:
	var failed: Dictionary = _make_control_window_rect_report(
		Rect2(),
		Vector2.ZERO,
		Vector2i.ZERO,
		Rect2i(),
		{}
	)
	if not is_instance_valid(control) or not control.is_inside_tree():
		return failed
	var target: Viewport = control.get_viewport()
	if (
		not target is Window
		or (
			viewport != null
			and viewport != target
		)
	):
		return failed
	var window: Window = target as Window
	if window.is_embedded():
		return failed
	var mapping: Dictionary = GFWindowLayout.measure(window)
	if not mapping.ok:
		return failed
	var logical: Rect2 = mapping.logical
	var content: Rect2 = mapping.content
	var rect: Rect2 = control.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, control.size)
	if not rect.is_finite() or not rect.end.is_finite():
		return failed
	var transform: Transform2D = window.get_final_transform()
	var physical: Rect2 = transform * rect
	rect.position -= logical.position
	var report: Dictionary = _make_control_window_rect_report(
		rect,
		logical.size,
		window.size,
		Rect2i(
			content.position.round(),
			content.size.round()
		),
		{ "content_rect": content }
	)
	return _finish_control_projection(
		report,
		physical,
		transform.x.x,
		transform.y.y
	)


## 将同一显示坐标系的物理像素样本映射到窗口的逻辑坐标。有效空交集保留为空矩形。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param sample: 目标窗口本次布局的物理像素样本。
## [br]
## @schema sample: surface 和 visible 是显示坐标的 Rect2i；可选 gesture 是同坐标系内避开系统手势的 Rect2i，缺省表示未知。
## [br]
## @param content: Viewport 内容在 Surface 局部像素坐标中的矩形，可含黑边偏移。
## [br]
## @param logical: 与 content 对应的 Viewport 逻辑矩形。
## [br]
## @return 有效样本的逻辑安全区；输入无效时 ok 为 false。
## [br]
## @schema return: ok 为 bool。成功时 visible、gesture、viewport 为 Rect2，gesture_known 为 bool。未知手势样本的 gesture 为空矩形。
func calculate_window_safe_areas(
	sample: Dictionary,
	content: Rect2,
	logical: Rect2
) -> Dictionary:
	if not (sample.get("surface") is Rect2i and sample.get("visible") is Rect2i):
		return { "ok": false }
	var surface: Rect2i = sample["surface"]
	var visible: Rect2i = sample["visible"]
	var known: bool = sample.has("gesture")
	if known and not sample["gesture"] is Rect2i:
		return { "ok": false }
	var gesture: Rect2i = sample.get(
		"gesture",
		Rect2i()
	)
	if (
		not surface.has_area()
		or visible.size.x < 0
		or visible.size.y < 0
		or gesture.size.x < 0
		or gesture.size.y < 0
		or not content.is_finite()
		or not content.end.is_finite()
		or not content.has_area()
		or not logical.is_finite()
		or not logical.end.is_finite()
		or not logical.has_area()
	):
		return { "ok": false }
	var scale: Vector2 = logical.size / content.size
	if not scale.is_finite():
		return { "ok": false }
	var visible_clip: Rect2i = surface.intersection(visible)
	var visible_rect: Rect2 = _map_safe_rect(
		visible_clip,
		surface.position,
		content,
		logical,
		scale
	)
	var gesture_rect: Rect2 = Rect2()
	if known:
		gesture_rect = _map_safe_rect(
			visible_clip.intersection(gesture),
			surface.position,
			content,
			logical,
			scale
		)
	return {
		"ok": true,
		"viewport": logical,
		"visible": visible_rect,
		"gesture_known": known,
		"gesture": gesture_rect,
	}


## 读取一个原生窗口的逻辑安全区。项目采样器可按窗口替换平台数据来源。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param window: 已入树的目标原生 Window。
## [br]
## @param sampler: 可选同步回调，接收 Window，返回物理像素样本。可附加 content（Rect2）指定实际 Surface 局部内容映射。
## [br]
## @return 换算报告；窗口不可用、采样失败或布局不可映射时 ok 为 false。
## [br]
## @schema return: 与 calculate_window_safe_areas 相同，成功时另含整型 window_id。
func get_window_safe_areas(window: Window, sampler: Callable = Callable()) -> Dictionary:
	if (
		not is_instance_valid(window)
		or not window.is_inside_tree()
		or window.is_embedded()
	):
		return { "ok": false }
	var window_id: int = window.get_window_id()
	if window_id == DisplayServer.INVALID_WINDOW_ID:
		return { "ok": false }
	var sample: Dictionary = {}
	if not sampler.is_null():
		if not sampler.is_valid():
			return { "ok": false }
		var supplied: Variant = sampler.call(window)
		if (
			not supplied is Dictionary
			or not is_instance_valid(window)
			or not window.is_inside_tree()
			or window.get_window_id() != window_id
		):
			return { "ok": false }
		sample = supplied
	else:
		var surface: Rect2i = Rect2i(
			DisplayServer.window_get_position(window_id),
			DisplayServer.window_get_size(window_id)
		)
		var screen: int = DisplayServer.window_get_current_screen(window_id)
		var visible: Rect2i = DisplayServer.screen_get_usable_rect(screen)
		if OS.get_name() in ["Android", "iOS"]:
			visible = DisplayServer.get_display_safe_area(screen)
		sample = { "surface": surface, "visible": visible }
	var mapping: Dictionary = GFWindowLayout.measure(window)
	if not mapping.ok:
		return { "ok": false }
	var logical: Rect2 = mapping.logical
	var content: Rect2 = mapping.content
	if sample.has("content"):
		if not sample["content"] is Rect2:
			return { "ok": false }
		content = sample["content"]
	var report: Dictionary = calculate_window_safe_areas(
		sample,
		content,
		logical
	)
	if report["ok"]:
		report["window_id"] = window_id
	return report


## 将边距字典应用到 MarginContainer。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param container: 目标 MarginContainer。
## [br]
## @param margins: 边距字典。
## [br]
## @return 应用成功返回 true。
## [br]
## @schema margins: Dictionary，包含 top、left、bottom、right，单位为 Viewport 逻辑坐标。
func apply_safe_area_margins(container: MarginContainer, margins: Dictionary) -> bool:
	if not is_instance_valid(container):
		return false
	var margin_names: PackedStringArray = PackedStringArray(
		[
			"top",
			"left",
			"bottom",
			"right",
		]
	)
	if not _float_options_are_finite(margins, margin_names):
		return false
	var top: int = maxi(
		roundi(GFVariantData.get_option_float(margins, "top")),
		0
	)
	var left: int = maxi(
		roundi(GFVariantData.get_option_float(margins, "left")),
		0
	)
	var bottom: int = maxi(
		roundi(GFVariantData.get_option_float(margins, "bottom")),
		0
	)
	var right: int = maxi(
		roundi(GFVariantData.get_option_float(margins, "right")),
		0
	)
	container.add_theme_constant_override("margin_top", top)
	container.add_theme_constant_override("margin_left", left)
	container.add_theme_constant_override("margin_bottom", bottom)
	container.add_theme_constant_override("margin_right", right)
	return true


## 将容器所在窗口的可见安全区换算成逻辑边距，用于铺满窗口的容器。
## [br]
## @api public
## [br]
## @since 5.2.0
## [br]
## @param container: 与窗口逻辑矩形对齐的 MarginContainer。
## [br]
## @param extra_margins: 项目追加的逻辑边距。
## [br]
## @schema extra_margins: 可选非负 top、left、bottom、right。
## [br]
## @param sampler: 可选项目采样器，契约见 get_window_safe_areas。
## [br]
## @return 安全区报告与应用结果；空可见区不写入容器。
## [br]
## @schema return: get_window_safe_areas 的报告及 bool 字段 applied。
func apply_display_safe_area_margins(
	container: MarginContainer,
	extra_margins: Dictionary = {},
	sampler: Callable = Callable()
) -> Dictionary:
	if (
		not is_instance_valid(container)
		or not container.is_inside_tree()
		or container.get_viewport() != container.get_window()
	):
		return { "ok": false, "applied": false }
	var window: Window = container.get_window()
	var report: Dictionary = get_window_safe_areas(window, sampler)
	report["applied"] = false
	if (
		not report["ok"]
		or not is_instance_valid(container)
		or not container.is_inside_tree()
		or container.get_viewport() != window
	):
		return report
	var visible: Rect2 = report["visible"]
	var logical: Rect2 = report["viewport"]
	if not visible.has_area() or not _float_options_are_finite(
		extra_margins,
		PackedStringArray(
			[
				"top",
				"left",
				"right",
				"bottom",
			]
		)
	):
		return report
	var margins: Dictionary = {
		"left": visible.position.x - logical.position.x,
		"top": visible.position.y - logical.position.y,
		"right": logical.end.x - visible.end.x,
		"bottom": logical.end.y - visible.end.y,
	}
	for side: String in margins:
		margins[side] = GFVariantData.get_option_float(margins, side) + maxf(
			GFVariantData.get_option_float(extra_margins, side),
			0.0
		)
	report["applied"] = apply_safe_area_margins(container, margins)
	return report


## 获取调试快照。
## [br]
## @api public
## [br]
## @return 调试信息字典。
## [br]
## @schema return: Dictionary，包含 viewport_count、container_count、has_root、has_grid 和 resolution_scale。
func get_debug_snapshot() -> Dictionary:
	return {
		"viewport_count": _viewports.size(),
		"container_count": _containers.size(),
		"has_root": _root_ref != null and _root_ref.get_ref() != null,
		"has_grid": is_instance_valid(_grid),
		"resolution_scale": viewport_resolution_scale,
	}


## 驱动布局生命周期清理。
## [br]
## @api public
## [br]
## @param _delta: 本帧时间增量。
func tick(_delta: float) -> void:
	if _root_ref != null and _root_ref.get_ref() == null:
		clear_split_screen(false)


# --- 私有/辅助方法 ---

## 创建一个容器与 SubViewport，并将它们及空相机槽位追加到对应数组。
## [br]
## @api private
## [br]
func _create_viewport_slot(index: int, options: Dictionary) -> void:
	var resolved_size: Vector2i = _resolve_viewport_size(options)
	var container: SubViewportContainer = SubViewportContainer.new()
	container.name = "ViewportContainer%d" % index
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	container.custom_minimum_size = Vector2(resolved_size)
	_grid.add_child(container)

	var viewport: SubViewport = SubViewport.new()
	viewport.size = resolved_size
	container.stretch = GFVariantData.get_option_bool(options, "stretch")
	viewport.name = "Viewport%d" % index
	viewport.disable_3d = GFVariantData.get_option_bool(
		options,
		"disable_3d",
		default_disable_3d
	)
	viewport.transparent_bg = GFVariantData.get_option_bool(
		options,
		"transparent_bg",
		default_transparent_bg
	)
	container.add_child(viewport)
	viewport.size = resolved_size

	_containers.append(container)
	_viewports.append(viewport)
	_cameras.append(null)


## 按槽位索引读取相机；索引越界时返回 null。
## [br]
## @api private
## [br]
func _get_camera_at(index: int) -> Node:
	if index < 0 or index >= _cameras.size():
		return null
	return _cameras[index]


## 读取正的 Vector2i/有限 Vector2 尺寸，否则使用 640×360，再应用缩放。
## [br]
## @api private
## [br]
func _resolve_viewport_size(options: Dictionary) -> Vector2i:
	var configured_size: Variant = GFVariantData.get_option_value(
		options,
		"viewport_size",
		Vector2i.ZERO
	)
	if configured_size is Vector2i:
		var size_2i: Vector2i = configured_size
		if size_2i.x > 0 and size_2i.y > 0:
			return _scale_size(size_2i)
	if configured_size is Vector2:
		var size_2: Vector2 = configured_size
		if (
			_is_finite_vector2(size_2)
			and size_2.x > 0.0
			and size_2.y > 0.0
		):
			return _scale_size(
				Vector2i(
					roundi(size_2.x),
					roundi(size_2.y)
				)
			)
	return _scale_size(Vector2i(640, 360))


## 按 viewport_resolution_scale 缩放尺寸并将每个边长至少限制为 1。
## [br]
## @api private
## [br]
func _scale_size(size: Vector2i) -> Vector2i:
	return Vector2i(
		maxi(
			roundi(float(size.x) * viewport_resolution_scale),
			1
		),
		maxi(
			roundi(float(size.y) * viewport_resolution_scale),
			1
		)
	)


## 为单视口返回一列，为多视口返回两列。
## [br]
## @api private
## [br]
func _get_default_columns(count: int) -> int:
	return 1 if count <= 1 else 2


## 启用 Camera2D，或将 Camera3D 设为当前相机。
## [br]
## @api private
## [br]
func _activate_camera(camera: Node) -> void:
	if camera is Camera2D:
		var camera_2d: Camera2D = camera
		camera_2d.enabled = true
	elif camera is Camera3D:
		var camera_3d: Camera3D = camera
		camera_3d.current = true


## 裁去黑边并将剩余物理矩形映射到对应逻辑位置。
## [br]
## @api private
func _map_safe_rect(
	clipped: Rect2i,
	origin: Vector2i,
	content: Rect2,
	logical: Rect2,
	scale: Vector2
) -> Rect2:
	if not clipped.has_area():
		return Rect2()
	var local: Rect2 = Rect2(
		Vector2(clipped.position) - Vector2(origin),
		Vector2(clipped.size)
	)
	var overlap: Rect2 = local.intersection(content)
	if not overlap.has_area():
		return Rect2()
	return Rect2(
		logical.position + (overlap.position - content.position) * scale,
		overlap.size * scale
	)


## 完成浮点投影后分别舍入最终位置与大小。报告中的整数内容矩形只用于描述。
## [br]
## @api private
func _finish_control_projection(
	report: Dictionary,
	physical: Rect2,
	scale_x: float,
	scale_y: float
) -> Dictionary:
	if not physical.is_finite() or not physical.end.is_finite():
		return report
	var physical_position: Vector2i = Vector2i(
		roundi(physical.position.x),
		roundi(physical.position.y)
	)
	var physical_size: Vector2i = Vector2i(
		maxi(
			roundi(physical.size.x),
			0
		),
		maxi(
			roundi(physical.size.y),
			0
		)
	)

	report["ok"] = true
	report["rect"] = Rect2i(physical_position, physical_size)
	report["position"] = physical_position
	report["size"] = physical_size
	report["scale_x"] = scale_x
	report["scale_y"] = scale_y
	return report


## 构造窗口矩形换算的初始失败报告及坐标映射输入。
## [br]
## @api private
## [br]
func _make_control_window_rect_report(
	control_rect: Rect2,
	viewport_size: Vector2,
	window_size: Vector2i,
	content_rect: Rect2i,
	options: Dictionary
) -> Dictionary:
	return {
		"ok": false,
		"rect": Rect2i(),
		"position": Vector2i.ZERO,
		"size": Vector2i.ZERO,
		"scale_x": 0.0,
		"scale_y": 0.0,
		"mapping_mode": "content_rect" if options.has("content_rect") else "window",
		"content_rect": content_rect,
		"viewport_offset": content_rect.position,
		"control_rect": control_rect,
		"viewport_size": viewport_size,
		"window_size": window_size,
	}


## 优先读取 content_rect，否则以 viewport_offset 和窗口尺寸构造内容矩形。
## [br]
## @api private
## [br]
func _resolve_control_window_content_rect(options: Dictionary, window_size: Vector2i) -> Rect2i:
	if options.has("content_rect"):
		return _get_option_rect2i(
			options,
			"content_rect",
			Rect2i()
		)
	var viewport_offset: Vector2i = _get_option_vector2i(
		options,
		"viewport_offset",
		Vector2i.ZERO
	)
	return Rect2i(viewport_offset, window_size)


## 将 Vector2i 或有限 Vector2 选项规范为整数坐标，其它情况返回默认值。
## [br]
## @api private
## [br]
func _get_option_vector2i(
	options: Dictionary,
	key: String,
	default_value: Vector2i
) -> Vector2i:
	var value: Variant = GFVariantData.get_option_value(
		options,
		key,
		default_value
	)
	if value is Vector2i:
		var vector_2i: Vector2i = value
		return vector_2i
	if value is Vector2:
		var vector_2: Vector2 = value
		if not _is_finite_vector2(vector_2):
			return default_value
		return Vector2i(
			roundi(vector_2.x),
			roundi(vector_2.y)
		)
	return default_value


## 将 Rect2i 或有限 Rect2 选项规范为整数矩形，其它情况返回默认值。
## [br]
## @api private
## [br]
func _get_option_rect2i(
	options: Dictionary,
	key: String,
	default_value: Rect2i
) -> Rect2i:
	var value: Variant = GFVariantData.get_option_value(
		options,
		key,
		default_value
	)
	if value is Rect2i:
		var rect_2i: Rect2i = value
		return rect_2i
	if value is Rect2:
		var rect_2: Rect2 = value
		if not _is_finite_rect2(rect_2):
			return default_value
		return Rect2i(
			Vector2i(
				roundi(rect_2.position.x),
				roundi(rect_2.position.y)
			),
			Vector2i(
				roundi(rect_2.size.x),
				roundi(rect_2.size.y)
			)
		)
	return default_value


## 检查 Rect2 内容矩形及 Vector2 偏移选项是否包含有限坐标。
## [br]
## @api private
## [br]
func _control_window_options_are_finite(options: Dictionary) -> bool:
	var content_rect_value: Variant = GFVariantData.get_option_value(options, "content_rect")
	if content_rect_value is Rect2:
		var content_rect: Rect2 = content_rect_value
		if not _is_finite_rect2(content_rect):
			return false
	var viewport_offset_value: Variant = GFVariantData.get_option_value(options, "viewport_offset")
	if viewport_offset_value is Vector2:
		var viewport_offset: Vector2 = viewport_offset_value
		if not _is_finite_vector2(viewport_offset):
			return false
	return true


## 确认指定选项键对应的浮点值均为有限数。
## [br]
## @api private
## [br]
func _float_options_are_finite(options: Dictionary, keys: PackedStringArray) -> bool:
	for key: String in keys:
		if options.has(key) and not is_finite(GFVariantData.get_option_float(options, key)):
			return false
	return true


## 检查 Vector2 的两个分量是否均为有限数。
## [br]
## @api private
## [br]
static func _is_finite_vector2(value: Vector2) -> bool:
	return is_finite(value.x) and is_finite(value.y)


## 检查 Rect2 的位置与尺寸分量是否均为有限数。
## [br]
## @api private
## [br]
static func _is_finite_rect2(value: Rect2) -> bool:
	return _is_finite_vector2(value.position) and _is_finite_vector2(value.size)
