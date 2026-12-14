## 测试 GFViewportUtility 的分屏布局和相机挂载。
extends GutTest

var _utility: GFViewportUtility
var _root: Control


func before_each() -> void:
	_utility = GFViewportUtility.new()
	_root = Control.new()
	add_child_autofree(_root)


func after_each() -> void:
	if _utility != null:
		_utility.clear_split_screen()
	_utility = null
	_root = null
	await get_tree().process_frame


func test_control_projection_rounds_only_after_canvas_transform() -> void:
	var window: Window = get_tree().root
	var previous: Transform2D = window.global_canvas_transform
	window.global_canvas_transform = Transform2D(
		0.0,
		Vector2(1.1, 1.4),
		0.0,
		Vector2(0.42, 0.43)
	)
	var control: Control = Control.new()
	window.add_child(control)
	control.size = Vector2(50, 61)
	var errors: Array[int] = []
	for index: int in 901:
		control.position = Vector2(index, 50)
		var expected: Transform2D = window.get_final_transform() * control.get_global_transform_with_canvas()
		var report: Dictionary = _utility.get_control_window_rect(control)
		if not report.ok or report.position != Vector2i(expected.origin.round()):
			errors.append(index)
	control.free()
	window.global_canvas_transform = previous
	assert_eq(
		errors.size(),
		0
	)


func test_window_handoff_ignores_exited_owner_and_closed_window() -> void:
	var parent: SubViewport = SubViewport.new()
	parent.gui_embed_subwindows = true
	add_child_autofree(parent)
	var first: Window = Window.new()
	var second: Window = Window.new()
	parent.add_child(first)
	parent.add_child(second)
	var consumer: Node = Node.new()
	first.add_child(consumer)
	var revisions: Array[int] = []
	var callback: Callable = func(report: Dictionary) -> void:
		revisions.append(report.revision)
	var old: GFLifetimeSubscription = GFWindowObserver.subscribe(
		first,
		consumer,
		callback
	)
	var next: GFLifetimeSubscription = GFWindowObserver.subscribe(
		second,
		_root,
		callback
	)
	GFWindowObserver.invalidate(first)
	GFWindowObserver.invalidate(second)
	consumer.free()
	assert_false(old.is_active())
	await get_tree().process_frame
	assert_eq(
		revisions,
		[2]
	)
	var first_active: bool = GFWindowObserver.snapshot(first).ok
	assert_false(first_active)
	var second_active: bool = GFWindowObserver.snapshot(second).ok
	assert_true(second_active)
	GFWindowObserver.invalidate(second)
	second.free()
	await get_tree().process_frame
	assert_false(next.is_active())
	assert_eq(
		revisions,
		[2]
	)


func test_window_layout_expand_matches_engine_and_roundtrips() -> void:
	var parent: SubViewport = SubViewport.new()
	parent.gui_embed_subwindows = true
	add_child_autofree(parent)
	var window: Window = Window.new()
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	window.content_scale_stretch = Window.CONTENT_SCALE_STRETCH_FRACTIONAL
	parent.add_child(window)
	await get_tree().process_frame
	var sizes: Array[Vector2i] = [
		Vector2i(1920, 1080),
		Vector2i(1280, 720),
		Vector2i(960, 540),
		Vector2i(640, 360),
		Vector2i(1365, 769),
		Vector2i(2560, 1080),
		Vector2i(1024, 768),
		Vector2i(1537, 863),
		Vector2i(2560, 1441),
		Vector2i(2257, 1103),
		Vector2i(575, 314),
		Vector2i(1920, 1200),
		Vector2i(3440, 1440),
	]
	for index: int in 500:
		sizes.append(
			Vector2i(
				320 + (index * 239) % 3500,
				240 + (index * 71) % 1850
			)
		)
	var differences: Array[Vector2i] = []
	for size: Vector2i in sizes:
		var reference: Vector2i = size.clamp(
			Vector2i(720, 405),
			Vector2i(1920, 1080)
		)
		var density: float = clampf(
			minf(
				reference.x / 1920.0,
				reference.y / 1080.0
			) * 1.5,
			1.0,
			1.5
		)
		window.size = size
		window.content_scale_size = reference
		window.content_scale_factor = density
		var preview: Dictionary = GFWindowLayout.preview_expand(
			size,
			reference,
			density
		)
		var actual: Dictionary = GFWindowLayout.measure(window)
		var logical: Rect2 = actual.logical
		var content: Rect2 = actual.content
		var predicted: Rect2 = preview.logical
		var forward: Transform2D = preview.to_pixels
		var inverse: Transform2D = preview.to_logical
		if (
			window.size != size
			or (predicted.size - logical.size).length() > 0.001
			or (content.size - Vector2(size)).length() > 0.001
			or (inverse * (forward * logical.end) - logical.end).length() > 0.001
		):
			differences.append(size)
	assert_eq(differences, [])
	var has_preview: bool = GFWindowLayout.preview_expand(Vector2i.ZERO, Vector2i.ONE).ok
	assert_false(has_preview)
	var mapping: Dictionary = GFWindowLayout.from_mapping(
		Rect2(
			20,
			5,
			600,
			400
		),
		Rect2(
			-1,
			-2,
			300,
			200
		)
	)
	var to_pixels: Transform2D = mapping.to_pixels
	assert_eq(
		to_pixels * Vector2(-1, -2),
		Vector2(20, 5)
	)
	var logical_area: Rect2 = mapping.logical
	var ui: Dictionary = GFWindowLayout.resolve_ui(
		logical_area,
		2.0,
		0.8,
		1.25
	)
	var ui_requested: float = ui.requested
	assert_eq(ui_requested, 2.0)
	var ui_effective: float = ui.effective
	assert_eq(ui_effective, 1.25)
	var valid_scale: bool = GFWindowLayout.resolve_ui(
		logical_area,
		NAN,
		0.8,
		1.0
	).ok
	assert_false(valid_scale)


func test_exit_time_subscriptions_end_with_the_window_even_when_owner_survives() -> void:
	var host: SubViewport = SubViewport.new()
	host.gui_embed_subwindows = true
	add_child_autofree(host)
	var baseline: int = GFWindowObserver._sources.size()
	for iteration: int in 5:
		var window: Window = Window.new()
		host.add_child(window)
		var late: Array[GFLifetimeSubscription] = []
		var captures: Array[WeakRef] = []
		if iteration > 0:
			var first: GFLifetimeSubscription = GFWindowObserver.subscribe(
				window,
				_root,
				func(_report: Dictionary) -> void:
					pass
			)
			GFWindowObserver.invalidate(window)
			late.append(first)
		var _connected: int = window.tree_exiting.connect(
			func() -> void:
				var held: RefCounted = RefCounted.new()
				captures.append(weakref(held))
				late.append(
					GFWindowObserver.subscribe(
						window,
						_root,
						func(_report: Dictionary) -> void:
							fail_test(str(held)),
					)
				),
			CONNECT_ONE_SHOT
		)
		host.remove_child(window)
		assert_eq(
			captures.size(),
			1
		)
		for token: GFLifetimeSubscription in late:
			assert_false(token.is_active())
		var detached: bool = GFWindowObserver.snapshot(window).ok
		assert_false(detached)
		if iteration == 1:
			host.add_child(window)
			var rebound: GFLifetimeSubscription = GFWindowObserver.subscribe(
				window,
				_root,
				func(_report: Dictionary) -> void:
					pass
			)
			assert_true(rebound.is_active())
			host.remove_child(window)
			assert_false(rebound.is_active())
		window.free()
		assert_true(captures[0].get_ref() == null)
		for token: GFLifetimeSubscription in late:
			assert_false(token.cancel())
		assert_eq(
			GFWindowObserver._sources.size(),
			baseline
		)
	await get_tree().process_frame


func test_observer_shares_window_and_defers_reentrant_invalidation() -> void:
	var window: Window = get_tree().root
	var calls: Array[int] = []
	var before: int = window.size_changed.get_connections().size()
	var listen: Callable = func(report: Dictionary) -> void:
		calls.append(report.revision)
		var copy: Dictionary = report.current
		copy.clear()
		if calls.size() == 1:
			GFWindowObserver.invalidate(window)
	var token: GFLifetimeSubscription = GFWindowObserver.subscribe(
		window,
		_root,
		listen
	)
	assert_same(
		token,
		GFWindowObserver.subscribe(
			window,
			_root,
			listen
		)
	)
	assert_eq(
		window.size_changed.get_connections().size(),
		before + 1
	)
	GFWindowObserver.invalidate(window)
	GFWindowObserver.invalidate(window)
	assert_true(calls.is_empty())
	await get_tree().process_frame
	assert_eq(
		calls,
		[2]
	)
	await get_tree().process_frame
	assert_eq(
		calls,
		[2, 3]
	)
	var current_ok: bool = GFWindowObserver.snapshot(window).current.ok
	assert_true(current_ok)
	GFWindowObserver.invalidate(window)
	assert_true(token.cancel())
	await get_tree().process_frame
	assert_eq(
		calls,
		[2, 3]
	)
	assert_eq(
		window.size_changed.get_connections().size(),
		before
	)
	var active: bool = GFWindowObserver.snapshot(window).ok
	assert_false(active)


func test_setup_split_screen_creates_viewports() -> void:
	var viewports: Array[SubViewport] = _utility.setup_split_screen(
		_root,
		3,
		{ "viewport_size": Vector2i(320, 180), }
	)

	assert_eq(
		viewports.size(),
		3
	)
	assert_eq(
		_utility.get_viewport_count(),
		3
	)
	assert_eq(
		_utility.get_container(0).get_child(0),
		viewports[0]
	)
	assert_eq(
		viewports[0].size,
		Vector2i(320, 180)
	)
	assert_eq(
		GFVariantData.get_option_int(
			_utility.get_debug_snapshot(),
			"viewport_count"
		),
		3
	)


func test_viewport_resolution_scale_reduces_render_size() -> void:
	_utility.viewport_resolution_scale = 0.5
	var viewports: Array[SubViewport] = _utility.setup_split_screen(
		_root,
		1,
		{ "viewport_size": Vector2i(640, 360), }
	)

	assert_eq(
		viewports[0].size,
		Vector2i(320, 180)
	)


func test_viewport_resolution_scale_rejects_non_finite_values() -> void:
	_utility.viewport_resolution_scale = 0.5
	_utility.viewport_resolution_scale = NAN
	assert_eq(
		_utility.viewport_resolution_scale,
		0.5,
		"NaN 缩放不得污染已确认值。"
	)
	_utility.viewport_resolution_scale = INF
	assert_eq(
		_utility.viewport_resolution_scale,
		0.5,
		"Infinity 缩放不得污染已确认值。"
	)

	var viewports: Array[SubViewport] = _utility.setup_split_screen(
		_root,
		1,
		{ "viewport_size": Vector2i(640, 360), }
	)
	assert_eq(
		viewports[0].size,
		Vector2i(320, 180),
		"非法缩放后布局仍应使用最后一个有限值。"
	)


func test_set_viewport_camera_adds_camera_to_subviewport() -> void:
	var _setup_split_screen_result_45: Variant = _utility.setup_split_screen(_root, 1)
	var camera: Camera2D = Camera2D.new()

	assert_true(_utility.set_viewport_camera(0, camera))
	assert_eq(
		camera.get_parent(),
		_utility.get_viewport(0)
	)
	assert_true(camera.enabled)

	_utility.clear_split_screen(false)
	assert_null(
		camera.get_parent(),
		"清理布局但不释放相机时，应先从 SubViewport 移除。"
	)
	camera.free()


func test_clear_split_screen_detaches_grid_immediately() -> void:
	var _setup_split_screen_result_58: Variant = _utility.setup_split_screen(_root, 2)
	var grid: GridContainer = _viewport_grid()

	_utility.clear_split_screen(false)

	assert_null(
		grid.get_parent(),
		"清理分屏布局时 GridContainer 应立即脱离 root。"
	)
	assert_eq(
		_root.get_child_count(),
		0,
		"清理分屏布局后 root 不应继续持有旧布局节点。"
	)

	await get_tree().process_frame
	assert_false(
		is_instance_valid(grid),
		"下一帧旧布局节点应完成释放。"
	)


func test_clear_split_screen_with_free_cameras_detaches_camera_immediately() -> void:
	var _setup_split_screen_result_71: Variant = _utility.setup_split_screen(_root, 1)
	var camera: Camera2D = Camera2D.new()
	assert_true(_utility.set_viewport_camera(0, camera))

	_utility.clear_split_screen(true)

	assert_null(
		camera.get_parent(),
		"释放相机时应立即从 SubViewport 移除。"
	)

	await get_tree().process_frame
	assert_false(
		is_instance_valid(camera),
		"下一帧相机应完成释放。"
	)


func test_set_postprocess_material_updates_container() -> void:
	var _setup_split_screen_result_84: Variant = _utility.setup_split_screen(_root, 1)
	var material: ShaderMaterial = ShaderMaterial.new()

	assert_true(_utility.set_postprocess_material(0, material))
	assert_eq(
		_utility.get_container(0).material,
		material
	)


func test_screen_to_world_ray_3d_uses_camera_projection() -> void:
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(200, 200)
	add_child_autofree(viewport)
	var camera: Camera3D = Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	await get_tree().process_frame

	var ray: Dictionary = _utility.screen_to_world_ray_3d(
		camera,
		Vector2(100.0, 100.0),
		10.0
	)
	var direction: Vector3 = GFVariantData.get_option_vector3(ray, "direction")

	assert_true(
		GFVariantData.get_option_bool(ray, "ok"),
		"有效 Camera3D 应生成射线。"
	)
	assert_almost_eq(
		direction.x,
		0.0,
		0.01,
		"屏幕中心射线 X 分量应接近 0。"
	)
	assert_almost_eq(
		direction.y,
		0.0,
		0.01,
		"屏幕中心射线 Y 分量应接近 0。"
	)
	assert_lt(
		direction.z,
		-0.9,
		"默认 Camera3D 应朝 -Z 方向投射。"
	)


func test_world_screen_2d_roundtrip() -> void:
	var node: Node2D = Node2D.new()
	node.position = Vector2(10.0, 20.0)
	add_child_autofree(node)
	await get_tree().process_frame

	var world_position: Vector2 = Vector2(32.0, 48.0)
	var screen_position: Vector2 = _utility.world_to_screen_2d(node, world_position)
	var restored_position: Vector2 = _utility.screen_to_world_2d(node, screen_position)

	assert_almost_eq(
		restored_position.x,
		world_position.x,
		0.001
	)
	assert_almost_eq(
		restored_position.y,
		world_position.y,
		0.001
	)


func test_world_to_screen_3d_reports_invalid_camera_without_infinite_coordinates() -> void:
	var screen_position: Vector2 = _utility.world_to_screen_3d(null, Vector3.ONE)
	var report: Dictionary = _utility.world_to_screen_3d_report(null, Vector3.ONE)

	assert_eq(
		screen_position,
		Vector2.ZERO,
		"无效 Camera3D 不应返回 INF 坐标。"
	)
	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"无效 Camera3D 报告应失败。"
	)
	assert_eq(
		GFVariantData.get_option_string(report, "reason"),
		"invalid_camera"
	)
	assert_eq(
		GFVariantData.get_option_vector2(report, "screen_position"),
		Vector2.ZERO
	)


func test_calculate_control_window_rect_scales_to_physical_window_pixels() -> void:
	var report: Dictionary = _utility.calculate_control_window_rect(
		Rect2(
			Vector2(10.0, 20.0),
			Vector2(100.0, 50.0)
		),
		Vector2(200.0, 100.0),
		Vector2i(400, 300)
	)
	var rect: Rect2i = _get_report_rect2i(report)

	assert_true(
		GFVariantData.get_option_bool(report, "ok"),
		"有效尺寸应生成窗口矩形报告。"
	)
	assert_eq(
		rect.position,
		Vector2i(20, 60),
		"位置应按窗口与 viewport 比例换算。"
	)
	assert_eq(
		rect.size,
		Vector2i(200, 150),
		"尺寸应按窗口与 viewport 比例换算。"
	)
	assert_eq(
		GFVariantData.get_option_float(report, "scale_x"),
		2.0
	)
	assert_eq(
		GFVariantData.get_option_float(report, "scale_y"),
		3.0
	)


func test_calculate_control_window_rect_supports_content_rect_offset() -> void:
	var report: Dictionary = _utility.calculate_control_window_rect(
		Rect2(
			Vector2(10.0, 20.0),
			Vector2(100.0, 50.0)
		),
		Vector2(200.0, 100.0),
		Vector2i(800, 600),
		{
			"content_rect": Rect2i(
				Vector2i(100, 50),
				Vector2i(400, 300)
			),
		}
	)
	var rect: Rect2i = _get_report_rect2i(report)

	assert_true(
		GFVariantData.get_option_bool(report, "ok"),
		"有效 content_rect 应生成窗口矩形报告。"
	)
	assert_eq(
		GFVariantData.get_option_string(report, "mapping_mode"),
		"content_rect"
	)
	assert_eq(
		rect.position,
		Vector2i(120, 110),
		"位置应叠加 letterbox/content 偏移。"
	)
	assert_eq(
		rect.size,
		Vector2i(200, 150),
		"尺寸应按 content_rect 与 viewport 比例换算。"
	)
	assert_eq(
		GFVariantData.get_option_float(report, "scale_x"),
		2.0
	)
	assert_eq(
		GFVariantData.get_option_float(report, "scale_y"),
		3.0
	)


func test_calculate_control_window_rect_rejects_invalid_dimensions() -> void:
	var report: Dictionary = _utility.calculate_control_window_rect(
		Rect2(
			Vector2.ZERO,
			Vector2(10.0, 10.0)
		),
		Vector2.ZERO,
		Vector2i(400, 300)
	)

	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"无效 viewport 尺寸不应生成可用窗口矩形。"
	)
	assert_eq(
		_get_report_rect2i(report),
		Rect2i()
	)


func test_control_window_rect_rejects_non_finite_inputs_before_rounding() -> void:
	var invalid_control: Dictionary = _utility.calculate_control_window_rect(
		Rect2(
			Vector2(NAN, 0.0),
			Vector2(10.0, 10.0)
		),
		Vector2(200.0, 100.0),
		Vector2i(400, 300)
	)
	var invalid_viewport: Dictionary = _utility.calculate_control_window_rect(
		Rect2(
			Vector2.ZERO,
			Vector2(10.0, 10.0)
		),
		Vector2(INF, 100.0),
		Vector2i(400, 300)
	)
	var invalid_offset: Dictionary = _utility.calculate_control_window_rect(
		Rect2(
			Vector2.ZERO,
			Vector2(10.0, 10.0)
		),
		Vector2(200.0, 100.0),
		Vector2i(400, 300),
		{ "viewport_offset": Vector2(NAN, 0.0) }
	)

	for report: Dictionary in [
		invalid_control,
		invalid_viewport,
		invalid_offset,
	]:
		assert_false(
			GFVariantData.get_option_bool(report, "ok"),
			"非有限矩形输入必须失败闭合。"
		)
		assert_eq(
			_get_report_rect2i(report),
			Rect2i(),
			"非有限值不得进入 roundi 或物理矩形。"
		)


func test_window_safe_areas_clip_before_mapping_and_keep_unknown_distinct() -> void:
	var visible: Rect2i = Rect2i(
		136,
		0,
		1464,
		900
	)
	var sample: Dictionary = {
		"surface": Rect2i(
			0,
			0,
			1600,
			900
		),
		"visible": visible,
	}
	var content: Rect2 = Rect2(
		0,
		0,
		1600,
		900
	)
	var logical: Rect2 = Rect2(
		0,
		0,
		800,
		450
	)
	var full: Dictionary = _utility.calculate_window_safe_areas(
		sample,
		content,
		logical
	)
	var full_visible: Rect2 = full.visible
	assert_eq(
		full_visible,
		Rect2(
			68,
			0,
			732,
			450
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			full,
			"gesture_known",
			true
		)
	)
	sample.surface = visible
	sample.gesture = Rect2i(
		0,
		0,
		1600,
		820
	)
	content = Rect2(
		0,
		20,
		1464,
		860
	)
	logical = Rect2(
		10,
		10,
		732,
		430
	)
	var cropped: Dictionary = _utility.calculate_window_safe_areas(
		sample,
		content,
		logical
	)
	var cropped_visible: Rect2 = cropped.visible
	var cropped_gesture: Rect2 = cropped.gesture
	assert_eq(cropped_visible, logical)
	assert_true(GFVariantData.get_option_bool(cropped, "gesture_known"))
	assert_eq(
		cropped_gesture,
		Rect2(
			10,
			10,
			732,
			400
		)
	)
	sample.gesture = Rect2i()
	var empty_gesture: Rect2 = _utility.calculate_window_safe_areas(
		sample,
		content,
		logical
	).gesture
	assert_eq(
		empty_gesture,
		Rect2()
	)
	sample.visible = Rect2i(
		-400,
		0,
		200,
		200
	)
	var empty_visible: Rect2 = _utility.calculate_window_safe_areas(
		sample,
		content,
		logical
	).visible
	assert_eq(
		empty_visible,
		Rect2()
	)
	sample.gesture = "invalid"
	var accepted: bool = _utility.calculate_window_safe_areas(
		sample,
		content,
		logical
	).ok
	assert_false(accepted)


func test_window_sampler_receives_target_and_maps_its_surface() -> void:
	var window: Window = get_tree().root
	var observed: Array[Window] = []
	var sampler: Callable = func(target: Window) -> Dictionary:
		observed.append(target)
		return {
			"surface": Rect2i(
				-900,
				0,
				900,
				600
			),
			"visible": Rect2i(
				-900,
				0,
				900,
				600
			),
			"gesture": Rect2i(
				-900,
				0,
				900,
				540
			),
			"content": Rect2(
				0,
				0,
				900,
				600
			),
		}
	var report: Dictionary = _utility.get_window_safe_areas(window, sampler)
	assert_eq(
		observed,
		[window]
	)
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		GFVariantData.get_option_int(report, "window_id"),
		window.get_window_id()
	)
	var visible: Rect2 = report.visible
	var gesture: Rect2 = report.gesture
	assert_eq(
		visible,
		window.get_visible_rect()
	)
	assert_almost_eq(
		gesture.size.y,
		window.get_visible_rect().size.y * 0.9,
		0.001
	)
	var detached: Window = Window.new()
	assert_false(
		GFVariantData.get_option_bool(
			_utility.get_window_safe_areas(detached, sampler),
			"ok",
			true
		)
	)
	detached.free()
	assert_eq(
		observed.size(),
		1
	)


func test_apply_safe_area_margins_updates_margin_container_theme_constants() -> void:
	var container: MarginContainer = MarginContainer.new()
	add_child_autofree(container)
	var margins: Dictionary = {
		"top": 12.4,
		"left": 4.2,
		"bottom": 8.6,
		"right": 2.0,
	}

	assert_true(
		_utility.apply_safe_area_margins(container, margins),
		"有效 MarginContainer 应接收安全区边距。"
	)
	assert_eq(
		container.get_theme_constant("margin_top"),
		12
	)
	assert_eq(
		container.get_theme_constant("margin_left"),
		4
	)
	assert_eq(
		container.get_theme_constant("margin_bottom"),
		9
	)
	assert_eq(
		container.get_theme_constant("margin_right"),
		2
	)


func test_safe_area_margins_reject_non_finite_values_without_partial_apply() -> void:
	var sample: Dictionary = {
		"surface": Rect2i(
			0,
			0,
			10,
			10
		),
		"visible": Rect2i(),
	}
	var accepted: bool = _utility.calculate_window_safe_areas(
		sample,
		Rect2(
			0,
			0,
			NAN,
			10
		),
		Rect2(
			0,
			0,
			10,
			10
		)
	).ok
	assert_false(accepted)

	var container: MarginContainer = MarginContainer.new()
	add_child_autofree(container)
	container.add_theme_constant_override("margin_top", 7)
	var applied: bool = _utility.apply_safe_area_margins(
		container,
		{
			"top": INF,
			"left": 1.0,
			"bottom": 2.0,
			"right": 3.0,
		}
	)
	assert_false(applied, "非有限边距不得应用到 MarginContainer。")
	assert_eq(
		container.get_theme_constant("margin_top"),
		7,
		"失败前必须完成全部数值预检，不能部分覆盖。"
	)


func test_setup_with_zero_count_clears_layout() -> void:
	var _setup_split_screen_result_124: Variant = _utility.setup_split_screen(_root, 2)
	var viewports: Array[SubViewport] = _utility.setup_split_screen(_root, 0)

	assert_eq(viewports, [])
	assert_eq(
		_utility.get_viewport_count(),
		0
	)
	assert_eq(
		_root.get_child_count(),
		0,
		"viewport_count 为 0 时应立即清空旧布局节点。"
	)


func _viewport_grid() -> GridContainer:
	var node: Node = _root.get_node("GFViewportGrid")
	if node is GridContainer:
		var grid: GridContainer = node
		return grid
	return null


func _get_report_rect2i(report: Dictionary) -> Rect2i:
	var rect_value: Variant = GFVariantData.get_option_value(
		report,
		"rect",
		Rect2i()
	)
	if rect_value is Rect2i:
		var rect: Rect2i = rect_value
		return rect
	return Rect2i()


func test_keyboard_respects_insets_scale_floating_and_clipped_keyboard() -> void:
	var mapping: Dictionary = GFWindowLayout.from_mapping(
		Rect2(
			20,
			0,
			200,
			400
		),
		Rect2(
			0,
			0,
			100,
			200
		)
	)
	var safe: Rect2 = Rect2(
		20,
		20,
		200,
		360
	)
	var focus: Rect2 = Rect2(
		20,
		160,
		50,
		20
	)
	var keyboard: Rect2 = Rect2(
		0,
		300,
		240,
		120
	)
	var result: Dictionary = GFWindowLayout.resolve_keyboard(
		mapping,
		safe,
		keyboard,
		focus
	)
	var delta: float = result.scroll_delta
	var visible: Rect2 = result.visible
	assert_eq(delta, 30.0)
	assert_eq(
		visible,
		Rect2(
			0,
			10,
			100,
			140
		)
	)
	var clear_delta: float = GFWindowLayout.resolve_keyboard(
		mapping,
		safe,
		Rect2(
			180,
			300,
			40,
			90
		),
		focus
	).scroll_delta
	var below_delta: float = GFWindowLayout.resolve_keyboard(
		mapping,
		safe,
		Rect2(
			0,
			200,
			240,
			130
		),
		focus
	).scroll_delta
	assert_eq(clear_delta, 0.0)
	assert_eq(below_delta, -5.0)
	var covered_ok: bool = GFWindowLayout.resolve_keyboard(
		mapping,
		safe,
		safe,
		focus
	).ok
	var invalid_ok: bool = GFWindowLayout.resolve_keyboard(
		{},
		safe,
		keyboard,
		focus
	).ok
	assert_false(covered_ok)
	assert_false(invalid_ok)


func test_reveal_input_moves_scroll_container_once_and_rejects_full_occlusion() -> void:
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size = Vector2(60, 60)
	_root.add_child(scroll)
	var content: Control = Control.new()
	content.custom_minimum_size = Vector2(40, 400)
	scroll.add_child(content)
	var field: LineEdit = LineEdit.new()
	field.add_theme_constant_override("minimum_character_width", 1)
	field.position = Vector2(2, 160)
	content.add_child(field)
	await get_tree().process_frame
	await get_tree().process_frame
	var mapping: Dictionary = GFWindowLayout.measure(scroll.get_window())
	var to_pixels: Transform2D = mapping.to_pixels
	var safe: Rect2 = to_pixels * Rect2(
		0,
		0,
		60,
		60
	)
	var keyboard: Rect2 = to_pixels * Rect2(
		0,
		46,
		60,
		14
	)
	assert_true(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			keyboard
		)
	)
	var offset: int = scroll.scroll_vertical
	await get_tree().process_frame
	assert_gt(offset, 0)
	assert_lte(
		field.get_global_rect().end.y,
		46.0
	)
	assert_true(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			keyboard
		)
	)
	assert_eq(scroll.scroll_vertical, offset)
	assert_false(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			safe
		)
	)
	assert_eq(scroll.scroll_vertical, offset)


func test_reveal_input_excludes_horizontal_and_vertical_scroll_bars() -> void:
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size = Vector2(60, 60)
	_root.add_child(scroll)
	var content: Control = Control.new()
	content.custom_minimum_size = Vector2(140, 300)
	scroll.add_child(content)
	var field: LineEdit = LineEdit.new()
	field.add_theme_constant_override("minimum_character_width", 1)
	field.position = Vector2(1, 160)
	content.add_child(field)
	await get_tree().process_frame
	await get_tree().process_frame
	var mapping: Dictionary = GFWindowLayout.measure(scroll.get_window())
	var safe: Rect2 = mapping.to_pixels * scroll.get_global_rect()
	assert_true(scroll.get_h_scroll_bar().is_visible_in_tree())
	assert_true(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			Rect2()
		)
	)
	await get_tree().process_frame
	assert_false(field.get_global_rect().intersects(scroll.get_h_scroll_bar().get_global_rect()))
	field.position.x = scroll.get_v_scroll_bar().position.x - field.size.x + 1
	assert_false(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			Rect2()
		)
	)


func test_floating_keyboard_chooses_reachable_integer_scroll_on_either_side() -> void:
	var scroll: ScrollContainer = ScrollContainer.new()
	var window: Window = _root.get_window()
	var previous_size: Vector2i = window.size
	window.size = Vector2i(400, 400)
	scroll.size = Vector2(96, 200)
	scroll.add_theme_stylebox_override(
		&"panel",
		StyleBoxEmpty.new()
	)
	_root.add_child(scroll)
	var content: Control = Control.new()
	content.custom_minimum_size = Vector2(60, 600)
	scroll.add_child(content)
	var field: Control = Control.new()
	field.size = Vector2(40, 31)
	field.position = Vector2(2, 125)
	content.add_child(field)
	await get_tree().process_frame
	await get_tree().process_frame
	var to_pixels: Transform2D = GFWindowLayout.measure(scroll.get_window()).to_pixels
	var safe: Rect2 = to_pixels * Rect2(
		0,
		0,
		96,
		200
	)
	var keyboard: Rect2 = to_pixels * Rect2(
		0,
		40,
		96,
		110
	)
	assert_true(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			keyboard
		)
	)
	assert_eq(scroll.scroll_vertical, 116)
	await get_tree().process_frame
	assert_eq(
		field.get_global_rect().end.y,
		40.0
	)
	scroll.scroll_vertical = 400
	field.position.y = 440
	await get_tree().process_frame
	assert_true(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			keyboard
		)
	)
	assert_eq(scroll.scroll_vertical, 290)
	await get_tree().process_frame
	assert_eq(
		field.get_global_rect().position.y,
		150.0
	)
	scroll.scroll_vertical = 100
	field.position.y = 135.5
	await get_tree().process_frame
	# 上方恰好能放下，但半像素偏移无法用整数滚动对齐，下面也越界。
	keyboard = to_pixels * Rect2(
		0,
		31,
		96,
		119
	)
	assert_false(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			keyboard
		)
	)
	assert_eq(scroll.scroll_vertical, 100)
	# 同样的半像素偏移，但这次下方可达。
	scroll.scroll_vertical = 200
	field.position.y = 235.5
	await get_tree().process_frame
	assert_true(
		GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			keyboard
		)
	)
	assert_eq(scroll.scroll_vertical, 85)
	await get_tree().process_frame
	assert_gte(
		field.get_global_rect().position.y,
		150.0
	)
	window.size = previous_size


func test_reveal_requires_unbroken_canvas_parentage_before_scrolling() -> void:
	var window: Window = _root.get_window()
	var previous: Vector2i = window.size
	window.size = Vector2i(400, 400)
	for kind: String in [
		"node",
		"layer",
		"top_level",
		"control",
	]:
		var scroll: ScrollContainer = ScrollContainer.new()
		scroll.size = Vector2(160, 200)
		scroll.add_theme_stylebox_override(
			&"panel",
			StyleBoxEmpty.new()
		)
		_root.add_child(scroll)
		var content: Control = Control.new()
		content.custom_minimum_size = Vector2(120, 600)
		scroll.add_child(content)
		var middle: Node
		match kind:
			"node":
				middle = Node.new()
			"layer":
				middle = CanvasLayer.new()
			_:
				var intermediate: Control = Control.new()
				intermediate.top_level = kind == "top_level"
				middle = intermediate
		content.add_child(middle)
		var field: LineEdit = LineEdit.new()
		field.add_theme_constant_override("minimum_character_width", 1)
		field.position = Vector2(5, 125)
		middle.add_child(field)
		await get_tree().process_frame
		await get_tree().process_frame
		var original: Rect2 = field.get_global_rect()
		var mapping: Dictionary = GFWindowLayout.measure(window)
		var safe: Rect2 = mapping.to_pixels * Rect2(
			0,
			0,
			160,
			200
		)
		var keyboard: Rect2 = mapping.to_pixels * Rect2(
			0,
			40,
			160,
			110
		)
		var moved: bool = GFWindowLayout.reveal_input(
			scroll,
			field,
			safe,
			keyboard
		)
		await get_tree().process_frame
		if kind == "control":
			assert_true(moved)
			assert_gt(scroll.scroll_vertical, 0)
			assert_lte(
				field.get_global_rect().end.y,
				40.0
			)
		else:
			assert_false(moved, kind)
			assert_eq(
				scroll.scroll_vertical,
				0,
				kind
			)
			assert_eq(
				field.get_global_rect(),
				original,
				kind
			)
		scroll.free()
	window.size = previous


func test_review_reveal_respects_moving_and_fixed_clipping_ancestors() -> void:
	await _check_reveal_case({ "expected": 116 })
	await _check_reveal_case(
		{
			"inner_height": 50,
			"expected": 0,
			"ok": false,
		}
	)
	await _check_reveal_case({ "inner_height": 160, "expected": 116 })
	await _check_reveal_case(
		{
			"outer_height": 90,
			"keyboard": false,
			"expected": 66,
		}
	)
	await _check_reveal_case(
		{
			"outer_height": 25,
			"keyboard": false,
			"initial": 60,
			"expected": 60,
			"ok": false,
		}
	)


func test_review_reveal_uses_actual_range_steps_before_writing() -> void:
	await _check_reveal_case({ "step": 10.0, "expected": 120 })
	await _check_reveal_case({ "step": 6.0, "expected": 120 })
	await _check_reveal_case({ "step": 11.0, "expected": 121 })
	await _check_reveal_case(
		{
			"step": 14.0,
			"expected": 0,
			"ok": false,
		}
	)
	await _check_reveal_case({ "step": 2.75, "expected": 118 })
	await _check_reveal_case(
		{
			"step": 1.7,
			"field_y": 144,
			"expected": 136,
		}
	)
	await _check_reveal_case(
		{
			"step": 2.75,
			"rounded": true,
			"expected": 116,
		}
	)
	await _check_reveal_case(
		{
			"step": 14.0,
			"initial": 280,
			"keyboard_height": 160,
			"expected": 400,
		}
	)
	await _check_reveal_case(
		{
			"step": 10.0,
			"initial": 200,
			"expected": 170,
		}
	)
	await _check_reveal_case(
		{
			"step": 10.0,
			"min": 3.0,
			"expected": 123,
		}
	)


func _check_reveal_case(options: Dictionary) -> void:
	var window: Window = _root.get_window()
	var previous: Vector2i = window.size
	window.size = Vector2i(400, 400)
	var layer: CanvasLayer = CanvasLayer.new()
	layer.layer = 1024
	_root.add_child(layer)
	var outer: Control = Control.new()
	outer.size = Vector2(
		160,
		GFVariantData.get_option_float(
			options,
			"outer_height",
			200.0
		)
	)
	outer.clip_contents = true
	layer.add_child(outer)
	var scroll: ScrollContainer = ScrollContainer.new()
	scroll.size = Vector2(160, 200)
	scroll.add_theme_stylebox_override(
		&"panel",
		StyleBoxEmpty.new()
	)
	outer.add_child(scroll)
	var content: Control = Control.new()
	content.custom_minimum_size = Vector2(120, 600)
	scroll.add_child(content)
	var inner: Control = Control.new()
	inner.size = Vector2(
		120,
		GFVariantData.get_option_float(
			options,
			"inner_height",
			600.0
		)
	)
	inner.clip_contents = true
	content.add_child(inner)
	var initial: int = GFVariantData.get_option_int(options, "initial")
	var field: LineEdit = LineEdit.new()
	field.add_theme_constant_override("minimum_character_width", 1)
	field.add_theme_font_size_override("font_size", 10)
	field.size = Vector2(80, 31)
	field.position = Vector2(
		5,
		GFVariantData.get_option_int(
			options,
			"field_y",
			125
		) + initial
	)
	inner.add_child(field)
	await get_tree().process_frame
	await get_tree().process_frame
	var bar: VScrollBar = scroll.get_v_scroll_bar()
	bar.min_value = GFVariantData.get_option_float(options, "min")
	bar.step = GFVariantData.get_option_float(
		options,
		"step",
		1.0
	)
	bar.rounded = GFVariantData.get_option_bool(options, "rounded")
	scroll.scroll_vertical = initial
	await get_tree().process_frame
	await get_tree().process_frame
	var before: float = bar.value
	var to_pixels: Transform2D = GFWindowLayout.measure(window).to_pixels
	var keyboard: Rect2 = Rect2()
	if GFVariantData.get_option_bool(
		options,
		"keyboard",
		true
	):
		keyboard = Rect2(
			0,
			40,
			160,
			GFVariantData.get_option_float(
				options,
				"keyboard_height",
				110.0
			)
		)
	var events: Array[float] = []
	var record: Callable = func(value: float) -> void:
		events.append(value)
	assert_eq(
		bar.value_changed.connect(record),
		OK
	)
	var result: bool = GFWindowLayout.reveal_input(
		scroll,
		field,
		to_pixels * Rect2(
			0,
			0,
			160,
			200
		),
		to_pixels * keyboard
	)
	await get_tree().process_frame
	await get_tree().process_frame
	var success: bool = GFVariantData.get_option_bool(
		options,
		"ok",
		true
	)
	var expected: int = GFVariantData.get_option_int(options, "expected")
	assert_eq(
		result,
		success,
		str(options)
	)
	assert_eq(
		scroll.scroll_vertical,
		expected,
		str(options)
	)
	if success:
		var final_rect: Rect2 = field.get_global_rect()
		assert_eq(
			events.size(),
			1,
			str(options)
		)
		assert_true(
			inner.get_global_rect().encloses(final_rect),
			str(options)
		)
		assert_true(
			outer.get_global_rect().encloses(final_rect),
			str(options)
		)
		assert_false(
			keyboard.intersects(final_rect),
			str(options)
		)
		var motion: InputEventMouseMotion = InputEventMouseMotion.new()
		motion.position = final_rect.get_center()
		motion.global_position = motion.position
		window.push_input(motion, true)
		assert_same(
			window.gui_get_hovered_control(),
			field,
			str(options)
		)
	else:
		assert_eq(
			bar.value,
			before,
			str(options)
		)
		assert_true(
			events.is_empty(),
			str(options)
		)
	layer.free()
	window.size = previous
