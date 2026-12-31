## 测试 GFPointerActivityUtility 的指针活动状态。
extends GutTest


func test_ordered_reentry_preserves_drag_samples_and_lifetime_boundaries() -> void:
	for mouse: bool in [false, true]:
		for finish: String in [
			"release",
			"cancel",
			"reset",
		]:
			_verify_ordered_reentry(mouse, finish)


func _verify_ordered_reentry(mouse: bool, finish: String) -> void:
	var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var trace: Array = []
	var ending: InputEvent = _edge(
		mouse,
		false,
		95.0
	)
	if ending is InputEventMouseButton:
		(ending as InputEventMouseButton).canceled = finish == "cancel"
	else:
		(ending as InputEventScreenTouch).canceled = finish == "cancel"
	var moved: Callable = func(
		_id: int,
		pos: Vector2,
		_prev: Vector2,
		_event: InputEvent
	) -> void:
		if pos.x == 50.0:
			var other: InputEvent = _edge(
				mouse,
				false,
				88.0
			)
			other.device = 6
			assert_false(activity.handle_input_event(other))
			assert_true(activity.handle_input_event(_motion(mouse, 90.0)))
			assert_true(activity.handle_input_event(ending))
			if finish == "reset":
				activity.reset_activity()
			assert_true(
				activity.handle_input_event(
					_edge(
						mouse,
						true,
						110.0
					)
				)
			)
	var dragged: Callable = func(
		_id: int,
		pos: Vector2,
		delta: Vector2,
		_event: InputEvent
	) -> void:
		trace.append(
			[
				pos.x,
				delta.x,
				activity.last_position.x,
			]
		)
	var released: Callable = func(
		_id: int,
		pos: Vector2,
		event: InputEvent
	) -> void:
		trace.append([pos.x, event.is_canceled()])
	var _a: int = activity.pointer_moved.connect(moved)
	var _b: int = activity.pointer_dragged.connect(dragged)
	var _c: int = activity.pointer_released.connect(released)
	assert_true(
		activity.handle_input_event(
			_edge(
				mouse,
				true,
				30.0
			)
		)
	)
	assert_true(activity.handle_input_event(_motion(mouse, 50.0)))
	var expected: Array = [] if finish == "reset" else [
		[
			50.0,
			20.0,
			50.0,
		],
		[
			90.0,
			40.0,
			90.0,
		],
		[95.0, finish == "cancel"],
	]
	assert_eq(
		trace,
		expected,
		"%s %s"
		% [mouse, finish]
	)
	assert_true(activity.is_pointer_pressed)
	assert_eq(activity.last_position.x, 110.0)
	activity.pointer_moved.disconnect(moved)
	activity.pointer_dragged.disconnect(dragged)
	activity.reset_activity()


func _edge(
	mouse: bool,
	pressed: bool,
	x: float
) -> InputEvent:
	if mouse:
		var button: InputEventMouseButton = InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.pressed = pressed
		button.position = Vector2(x, 0)
		return button
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.pressed = pressed
	touch.position = Vector2(x, 0)
	return touch


func _motion(mouse: bool, x: float) -> InputEvent:
	if mouse:
		var motion: InputEventMouseMotion = InputEventMouseMotion.new()
		motion.position = Vector2(x, 0)
		return motion
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.position = Vector2(x, 0)
	return drag


func test_queued_long_press_uses_latest_accepted_drag_position() -> void:
	var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var nested: Callable = func(
		_id: int,
		_pos: Vector2,
		_prev: Vector2,
		_event: InputEvent
	) -> void:
		assert_true(activity.handle_input_event(_motion(false, 90.0)))
		for pressed: bool in [true, false]:
			var replay: InputEventScreenTouch = _edge(
				false,
				pressed,
				30.0
			) as InputEventScreenTouch
			replay.long_press = true
			assert_true(activity.handle_input_event(replay))
	var _connected: int = activity.pointer_moved.connect(nested, CONNECT_ONE_SHOT)
	assert_true(
		activity.handle_input_event(
			_edge(
				false,
				true,
				30.0
			)
		)
	)
	assert_true(activity.handle_input_event(_motion(false, 50.0)))
	assert_false(activity.is_pointer_pressed)
	assert_eq(activity.last_position.x, 90.0)


func test_reentry_feedback_loop_is_bounded_and_capture_can_restart() -> void:
	var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var rejected: Array[float] = []
	var feedback: Callable = func(
		_id: int,
		pos: Vector2,
		_prev: Vector2,
		_event: InputEvent
	) -> void:
		if pos.x < 1100.0 and not activity.handle_input_event(
			_motion(
				false,
				pos.x + 1.0
			)
		):
			rejected.append(pos.x)
	var _connected: int = activity.pointer_moved.connect(feedback)
	assert_true(
		activity.handle_input_event(
			_edge(
				false,
				true,
				0.0
			)
		)
	)
	assert_true(activity.handle_input_event(_motion(false, 1.0)))
	activity.pointer_moved.disconnect(feedback)
	assert_eq(
		rejected.size(),
		1
	)
	assert_false(activity.is_pointer_pressed)
	assert_true(
		activity.handle_input_event(
			_edge(
				true,
				true,
				20.0
			)
		)
	)
	assert_true(
		activity.handle_input_event(
			_edge(
				true,
				false,
				21.0
			)
		)
	)


func test_drag_end_callback_new_press_survives_old_release() -> void:
	var utility: GFPointerActivityUtility = GFPointerActivityUtility.new()
	utility.drag_threshold_pixels = 4.0
	var press: InputEventMouseButton = InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	var _pressed: bool = utility.handle_input_event(press)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = Vector2(8.0, 0.0)
	var _moved: bool = utility.handle_input_event(motion)
	var replacement: InputEventMouseButton = InputEventMouseButton.new()
	replacement.button_index = MOUSE_BUTTON_LEFT
	replacement.pressed = true
	replacement.position = Vector2(50.0, 20.0)
	var ended_callback: Callable = func(
		_pointer_id: int,
		_position: Vector2,
		_event: InputEvent
	) -> void:
		var _replaced: bool = utility.handle_input_event(replacement)
	var _ended_connected: int = utility.pointer_drag_ended.connect(ended_callback)
	watch_signals(utility)
	var release: InputEventMouseButton = InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.position = motion.position
	var _released: bool = utility.handle_input_event(release)
	assert_true(utility.is_pointer_pressed)
	assert_eq(utility.active_pointer_id, 0)
	assert_eq(utility.press_position, replacement.position)
	assert_signal_not_emitted(utility, "pointer_released")
	utility.pointer_drag_ended.disconnect(ended_callback)
	release.position = replacement.position
	var _new_released: bool = utility.handle_input_event(release)
	assert_false(utility.is_pointer_pressed)
	assert_signal_emit_count(
		utility,
		"pointer_released",
		1
	)


class SurfaceTouchObserver extends Node:
	var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()

	func _input(event: InputEvent) -> void:
		var _accepted: bool = activity.handle_input_event(event)


func test_surface_touch_reentry_starts_a_new_capture_before_old_release_returns() -> void:
	var target: SubViewport = SubViewport.new()
	target.size = Vector2i(201, 201)
	add_child_autofree(target)
	var observer: SurfaceTouchObserver = SurfaceTouchObserver.new()
	target.add_child(observer)
	await get_tree().process_frame
	var bridge: GFViewportSurfaceInputBridge = GFViewportSurfaceInputBridge.new()
	var activity: GFPointerActivityUtility = observer.activity
	var next: Array[GFViewportSurfaceInputCapture] = []
	var on_end: Callable = func(
		_id: int,
		_position: Vector2,
		_event: InputEvent
	) -> void:
		assert_false(activity.is_pointer_pressed)
		assert_false(activity.is_pointer_dragging)
		next.append(
			bridge.capture_pointer(
				&"map",
				1,
				3,
				GFViewportSurfaceInputBridge.PointerType.TOUCH,
				target,
				1,
				Vector2(0.85, 0.5),
				40
			)
		)
	var _connected: int = activity.pointer_drag_ended.connect(on_end, CONNECT_ONE_SHOT)
	watch_signals(activity)
	var first: GFViewportSurfaceInputCapture = bridge.capture_pointer(
		&"map",
		1,
		3,
		GFViewportSurfaceInputBridge.PointerType.TOUCH,
		target,
		1,
		Vector2(0.5, 0.5),
		10
	)
	assert_true(
		bridge.move_pointer(
			first,
			target,
			1,
			Vector2(0.58, 0.5),
			20
		)
	)
	assert_false(
		bridge.release_pointer(first, 30),
		"回调内重新捕获后，旧回执已失效。"
	)
	assert_eq(
		next.size(),
		1
	)
	if not next.is_empty():
		assert_true(bridge.has_capture(next[0]))
		assert_true(
			bridge.move_pointer(
				next[0],
				target,
				1,
				Vector2(0.95, 0.5),
				50
			)
		)
		assert_true(activity.is_pointer_pressed)
		assert_true(activity.is_pointer_dragging)
		assert_eq(activity.active_pointer_id, 3)
		assert_eq(
			activity.last_position,
			Vector2(190, 100)
		)
		assert_signal_not_emitted(activity, "pointer_released")
		assert_true(
			bridge.release_pointer(
				next[0],
				60
			)
		)
		assert_signal_emit_count(
			activity,
			"pointer_released",
			1
		)
	bridge.dispose()


func test_captured_pointer_finishes_after_both_tracking_flags_change() -> void:
	var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()
	watch_signals(activity)
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.pressed = true
	touch.device = InputEvent.DEVICE_ID_EMULATION
	activity.track_mouse = false
	assert_true(activity.handle_input_event(touch, true))
	activity.track_touch = false
	activity.track_mouse = true
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.device = touch.device
	drag.position = Vector2(50, 10)
	assert_true(activity.handle_input_event(drag, true))
	touch.pressed = false
	assert_true(activity.handle_input_event(touch, true))
	assert_false(activity.is_pointer_pressed)
	var mouse: InputEventMouseButton = InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.pressed = true
	mouse.device = InputEvent.DEVICE_ID_EMULATION
	assert_true(activity.handle_input_event(mouse, true))
	activity.track_touch = true
	activity.track_mouse = false
	activity.mouse_button_index = MOUSE_BUTTON_RIGHT
	mouse.pressed = false
	mouse.device = 7
	assert_false(activity.handle_input_event(mouse, true))
	assert_true(activity.is_pointer_pressed)
	mouse.device = InputEvent.DEVICE_ID_EMULATION
	assert_true(activity.handle_input_event(mouse, true))
	assert_false(activity.handle_input_event(mouse, true))
	assert_false(activity.is_pointer_pressed)
	assert_signal_emit_count(
		activity,
		"pointer_released",
		2
	)


func test_pointer_activity_keeps_emulation_when_only_one_source_is_enabled() -> void:
	var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var mouse: InputEventMouseButton = InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.device = InputEvent.DEVICE_ID_EMULATION
	mouse.pressed = true
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.device = InputEvent.DEVICE_ID_EMULATION
	touch.pressed = true
	assert_false(activity.handle_input_event(mouse))
	assert_false(activity.handle_input_event(touch))
	activity.track_touch = false
	assert_true(activity.handle_input_event(mouse, true))
	assert_true(activity.is_pointer_pressed)
	activity.reset_activity()
	activity.track_touch = true
	activity.track_mouse = false
	assert_true(activity.handle_input_event(touch, true))
	assert_true(activity.is_pointer_pressed)
	activity.reset_activity()


func test_idle_end_callback_reset_cancels_old_pointer_press_notification() -> void:
	var utility: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var idle_callback: Callable = func(_pointer_id: int, _position: Vector2) -> void:
		utility.reset_activity()
	var _idle_connected: int = utility.pointer_idle_ended.connect(idle_callback)
	watch_signals(utility)
	var press: InputEventMouseButton = InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	var _pressed: bool = utility.handle_input_event(press)
	assert_false(utility.is_pointer_pressed)
	assert_signal_not_emitted(utility, "pointer_pressed")
	utility.pointer_idle_ended.disconnect(idle_callback)


func test_pointer_activity_tracks_mouse_drag_and_idle() -> void:
	var utility: GFPointerActivityUtility = GFPointerActivityUtility.new()
	utility.drag_threshold_pixels = 4.0
	utility.idle_threshold_seconds = 0.1
	watch_signals(utility)

	var press: InputEventMouseButton = InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(0.0, 0.0)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = Vector2(8.0, 0.0)
	var release: InputEventMouseButton = InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = Vector2(8.0, 0.0)

	assert_true(
		utility.handle_input_event(press),
		"鼠标主按钮应被识别。"
	)
	assert_true(utility.is_pointer_pressed, "按下后应记录按压状态。")
	assert_true(
		utility.handle_input_event(motion),
		"鼠标移动应被识别。"
	)
	assert_true(utility.is_pointer_dragging, "超过阈值后应进入拖拽状态。")
	assert_true(
		utility.handle_input_event(release),
		"鼠标释放应被识别。"
	)
	assert_false(utility.is_pointer_pressed, "释放后应清理按压状态。")

	utility.tick(0.0)
	utility.tick(0.11)

	assert_true(utility.is_pointer_idle, "无活动超过阈值后应进入空闲状态。")
	assert_signal_emitted(
		utility,
		"pointer_pressed",
		"按下应发出信号。"
	)
	assert_signal_emitted(
		utility,
		"pointer_drag_started",
		"进入拖拽应发出信号。"
	)
	assert_signal_emitted(
		utility,
		"pointer_drag_ended",
		"释放拖拽应发出结束信号。"
	)
	assert_signal_emitted(
		utility,
		"pointer_idle_started",
		"空闲开始应发出信号。"
	)


func test_pointer_activity_ignores_non_primary_mouse_button() -> void:
	var utility: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var press: InputEventMouseButton = InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_RIGHT
	press.pressed = true
	press.position = Vector2.ONE

	assert_false(
		utility.handle_input_event(press),
		"非主按钮不应被默认追踪。"
	)
	assert_false(utility.is_pointer_pressed, "忽略事件不应改变按压状态。")


func test_foreign_touch_cannot_borrow_or_replace_an_active_capture() -> void:
	var utility: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var primary: InputEventScreenTouch = InputEventScreenTouch.new()
	primary.pressed = true
	primary.position = Vector2(100, 100)
	assert_true(utility.handle_input_event(primary))
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.position = Vector2(116, 100)
	assert_true(utility.handle_input_event(drag))
	var other: InputEventScreenTouch = InputEventScreenTouch.new()
	other.device = 2
	other.position = primary.position
	other.pressed = true
	assert_false(utility.handle_input_event(other))
	other.long_press = true
	assert_false(utility.handle_input_event(other))
	drag.device = other.device
	drag.position = Vector2(151, 100)
	assert_false(utility.handle_input_event(drag))
	other.pressed = false
	assert_false(utility.handle_input_event(other))
	assert_eq(
		utility.last_position,
		Vector2(116, 100)
	)
	primary.pressed = false
	primary.long_press = true
	assert_true(utility.handle_input_event(primary))
	assert_eq(utility.last_position, primary.position)
	other.long_press = false
	other.pressed = true
	assert_true(utility.handle_input_event(other))
	utility.reset_activity()
	assert_false(utility.handle_input_event(drag))
	primary.long_press = false
	primary.pressed = true
	assert_true(utility.handle_input_event(primary))


func test_long_press_preserves_drag_and_only_one_press_is_dispatched() -> void:
	var utility: GFPointerActivityUtility = GFPointerActivityUtility.new()
	watch_signals(utility)
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.index = 4
	touch.pressed = true
	touch.long_press = true
	assert_false(utility.handle_input_event(touch))
	touch.long_press = false
	assert_true(utility.handle_input_event(touch))
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.index = 4
	drag.position = Vector2(64, 32)
	assert_true(utility.handle_input_event(drag))
	touch.position = Vector2(1, 1)
	touch.long_press = true
	assert_true(utility.handle_input_event(touch))
	assert_eq(utility.press_position, Vector2.ZERO)
	assert_eq(utility.last_position, drag.position)
	assert_true(utility.is_pointer_dragging)
	assert_signal_emit_count(
		utility,
		"pointer_pressed",
		1
	)
	touch.pressed = false
	touch.canceled = true
	assert_true(utility.handle_input_event(touch))
	assert_false(utility.is_pointer_dragging)
	assert_false(utility.is_pointer_pressed)


func test_repeated_long_press_release_preserves_the_drag_end_and_raw_event() -> void:
	var utility: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.pressed = true
	assert_true(utility.handle_input_event(touch))
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.position = Vector2(32, 10)
	assert_true(utility.handle_input_event(drag))
	touch.long_press = true
	assert_true(utility.handle_input_event(touch))
	watch_signals(utility)
	touch.pressed = false
	assert_true(utility.handle_input_event(touch))
	assert_signal_emitted_with_parameters(
		utility,
		"pointer_drag_ended",
		[
			touch.index,
			drag.position,
			touch,
		]
	)
	assert_eq(touch.position, Vector2.ZERO)


func test_pointer_activity_tracks_single_touch_pointer() -> void:
	var utility: GFPointerActivityUtility = GFPointerActivityUtility.new()
	var first_touch: InputEventScreenTouch = InputEventScreenTouch.new()
	first_touch.index = 1
	first_touch.pressed = true
	first_touch.position = Vector2(2.0, 3.0)
	var second_touch: InputEventScreenTouch = InputEventScreenTouch.new()
	second_touch.index = 2
	second_touch.pressed = true
	second_touch.position = Vector2(5.0, 6.0)

	assert_true(
		utility.handle_input_event(first_touch),
		"第一个触点应被追踪。"
	)
	assert_false(
		utility.handle_input_event(second_touch),
		"已有活动触点时应忽略其他触点。"
	)
	assert_eq(
		utility.active_pointer_id,
		1,
		"活动触点 ID 应保持为第一个触点。"
	)
