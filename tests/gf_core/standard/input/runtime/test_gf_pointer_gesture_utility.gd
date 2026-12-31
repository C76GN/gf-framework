## 测试 GFPointerGestureUtility 的通用指针手势摘要。
extends GutTest


# --- 常量 ---

const _GF_POINTER_GESTURE_UTILITY_SCRIPT = preload("res://addons/gf/standard/input/runtime/gf_pointer_gesture_utility.gd")


# --- 测试方法 ---

func test_pointer_gestures_choose_a_single_route_for_emulated_input() -> void:
	var gestures: GFPointerGestureUtility = GFPointerGestureUtility.new()
	var mouse: InputEventMouseButton = InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.device = InputEvent.DEVICE_ID_EMULATION
	mouse.pressed = true
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.device = InputEvent.DEVICE_ID_EMULATION
	touch.pressed = true
	assert_false(gestures.handle_input_event(mouse))
	assert_false(gestures.handle_input_event(touch))
	gestures.track_touch = false
	assert_true(gestures.handle_input_event(mouse, true))
	mouse.pressed = false
	assert_true(gestures.handle_input_event(mouse, true))
	gestures.track_touch = true
	gestures.track_mouse = false
	assert_true(gestures.handle_input_event(touch, true))
	assert_eq(
		gestures.get_active_pointer_count(),
		1
	)
	touch.pressed = false
	assert_true(gestures.handle_input_event(touch, true))
	assert_eq(
		gestures.get_active_pointer_count(),
		0
	)


func test_gesture_uses_captured_sources_until_their_own_release() -> void:
	var gestures: GFPointerGestureUtility = GFPointerGestureUtility.new()
	watch_signals(gestures)
	gestures.track_mouse = false
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.device = InputEvent.DEVICE_ID_EMULATION
	touch.pressed = true
	assert_true(gestures.handle_input_event(touch, true))
	gestures.track_mouse = true
	gestures.track_touch = false
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.device = touch.device
	drag.position.x = 8
	assert_true(gestures.handle_input_event(drag, true))
	touch.pressed = false
	assert_true(gestures.handle_input_event(touch, true))
	assert_eq(
		gestures.get_active_pointer_count(),
		0
	)
	var mouse: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ZERO)
	mouse.device = InputEvent.DEVICE_ID_EMULATION
	assert_true(gestures.handle_input_event(mouse, true))
	gestures.track_mouse = false
	gestures.track_touch = true
	mouse.pressed = false
	mouse.device = 7
	assert_false(gestures.handle_input_event(mouse, true))
	assert_eq(
		gestures.get_active_pointer_count(),
		1
	)
	mouse.device = InputEvent.DEVICE_ID_EMULATION
	assert_true(gestures.handle_input_event(mouse, true))
	assert_false(gestures.handle_input_event(mouse, true))
	assert_eq(
		gestures.get_active_pointer_count(),
		0
	)
	assert_signal_emit_count(
		gestures,
		"gesture_ended",
		2
	)


func test_changing_tracking_in_first_signal_keeps_one_physical_pointer() -> void:
	for mouse_source: bool in [true, false]:
		var gestures: GFPointerGestureUtility = GFPointerGestureUtility.new()
		var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()
		gestures.track_mouse = not mouse_source
		gestures.track_touch = mouse_source
		activity.track_mouse = gestures.track_mouse
		activity.track_touch = gestures.track_touch
		var deltas: Array[float] = []
		var devices: Array[int] = []
		var counts: Array[int] = []
		var _switched: int = gestures.gesture_updated.connect(
			func(_snapshot: Dictionary, _event: InputEvent) -> void:
				gestures.track_mouse = true
				gestures.track_touch = true,
			CONNECT_ONE_SHOT
		)
		var _updated: int = gestures.gesture_updated.connect(
			func(snapshot: Dictionary, event: InputEvent) -> void:
				devices.append(event.device)
				counts.append(GFVariantData.get_option_int(snapshot, "pointer_count"))
				deltas.append(GFVariantData.get_option_vector2(snapshot, "pan_delta").x)
		)
		var _pressed: int = activity.pointer_pressed.connect(
			func(
				_id: int,
				_point: Vector2,
				event: InputEvent
			) -> void:
				activity.track_mouse = true
				activity.track_touch = true
				devices.append(event.device),
			CONNECT_ONE_SHOT
		)
		var mouse: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ZERO)
		var touch: InputEventScreenTouch = InputEventScreenTouch.new()
		touch.pressed = true
		var motion: InputEventMouseMotion = InputEventMouseMotion.new()
		motion.position = Vector2(16, 0)
		var drag: InputEventScreenDrag = InputEventScreenDrag.new()
		drag.position = motion.position
		mouse.device = 4 if mouse_source else InputEvent.DEVICE_ID_EMULATION
		motion.device = mouse.device
		touch.device = InputEvent.DEVICE_ID_EMULATION if mouse_source else 4
		drag.device = touch.device
		for phase: int in 3:
			if phase == 2:
				mouse.pressed = false
				touch.pressed = false
				mouse.position = motion.position
				touch.position = drag.position
			var physical: InputEvent = mouse
			var contact: InputEvent = touch
			if phase == 1:
				physical = motion
				contact = drag
			var copy: InputEvent = contact if mouse_source else physical
			var original: InputEvent = physical if mouse_source else contact
			assert_false(gestures.handle_input_event(copy))
			assert_false(activity.handle_input_event(copy))
			assert_true(gestures.handle_input_event(original))
			assert_true(activity.handle_input_event(original))
		assert_eq(
			counts,
			[1, 1]
		)
		assert_eq(
			deltas,
			[0.0, 16.0]
		)
		assert_eq(
			devices,
			[
				4,
				4,
				4,
			]
		)
		assert_eq(
			gestures.get_active_pointer_count(),
			0
		)
		assert_false(activity.is_pointer_pressed)


func test_projection_contract_negative_contacts_cannot_alias_a_mouse_or_empty_slot() -> void:
	for index: int in [
		-1,
		-2,
		-17,
	]:
		for simulated: bool in [false, true]:
			var utility: GFPointerGestureUtility = GFPointerGestureUtility.new()
			var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()
			var button: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ONE)
			button.device = InputEvent.DEVICE_ID_EMULATION if simulated else 2
			assert_true(utility.handle_input_event(button, simulated))
			var touch: InputEventScreenTouch = _make_touch_event(
				index,
				true,
				Vector2(40, 90)
			)
			touch.device = InputEvent.DEVICE_ID_EMULATION if simulated else 7
			assert_false(utility.handle_input_event(touch, simulated))
			assert_false(utility.handle_touch_contact(touch))
			assert_false(activity.handle_input_event(touch, simulated))
			assert_false(activity.is_pointer_pressed)
			assert_eq(
				utility.get_active_pointer_count(),
				1
			)
			touch.pressed = false
			assert_false(utility.handle_input_event(touch, simulated))
			assert_eq(
				utility.get_active_pointer_count(),
				1
			)
			button.pressed = false
			assert_true(utility.handle_input_event(button, simulated))
			assert_eq(
				utility.get_active_pointer_count(),
				0
			)
			touch.index = 0
			touch.pressed = true
			assert_true(utility.handle_input_event(touch, simulated))
			touch.pressed = false
			assert_true(utility.handle_input_event(touch, simulated))
			assert_eq(
				utility.get_active_pointer_count(),
				0
			)


func test_foreign_touch_cannot_borrow_or_replace_an_active_capture() -> void:
	var utility: Object = _make_utility()
	var primary: InputEventScreenTouch = InputEventScreenTouch.new()
	primary.pressed = true
	primary.position = Vector2(100, 100)
	assert_true(_handle_input_event(utility, primary))
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.position = Vector2(116, 100)
	assert_true(_handle_input_event(utility, drag))
	var other: InputEventScreenTouch = InputEventScreenTouch.new()
	other.device = 2
	other.position = primary.position
	other.pressed = true
	assert_false(_handle_input_event(utility, other))
	other.long_press = true
	assert_false(_handle_input_event(utility, other))
	drag.device = other.device
	drag.position = Vector2(151, 100)
	assert_false(_handle_input_event(utility, drag))
	other.pressed = false
	assert_false(_handle_input_event(utility, other))
	assert_eq(
		GFVariantData.get_option_vector2(
			_get_gesture_snapshot(utility),
			"center"
		),
		Vector2(116, 100)
	)
	primary.pressed = false
	primary.long_press = true
	assert_true(_handle_input_event(utility, primary))
	assert_eq(
		GFVariantData.get_option_vector2(
			_get_gesture_snapshot(utility),
			"center"
		),
		primary.position
	)
	other.long_press = false
	other.pressed = true
	assert_true(_handle_input_event(utility, other))
	utility.call(&"reset_gesture")
	assert_false(_handle_input_event(utility, drag))
	primary.long_press = false
	primary.pressed = true
	assert_true(_handle_input_event(utility, primary))


func test_long_press_keeps_the_tracked_position_and_does_not_invent_a_pointer() -> void:
	var utility: Object = _make_utility()
	watch_signals(utility)
	var touch: InputEventScreenTouch = _make_touch_event(
		3,
		true,
		Vector2(10, 10)
	)
	touch.long_press = true
	assert_false(_handle_input_event(utility, touch))
	assert_eq(
		_get_active_pointer_count(utility),
		0
	)
	touch.long_press = false
	assert_true(_handle_input_event(utility, touch))
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.index = 3
	drag.position = Vector2(40, 30)
	assert_true(_handle_input_event(utility, drag))
	touch.long_press = true
	assert_true(_handle_input_event(utility, touch))
	var snapshot: Dictionary = _get_gesture_snapshot(utility)
	assert_eq(
		GFVariantData.get_option_string_name(snapshot, "source"),
		&"touch_long_press"
	)
	assert_eq(
		GFVariantData.get_option_vector2(snapshot, "center"),
		drag.position
	)
	assert_eq(
		GFVariantData.get_option_vector2(snapshot, "pan_delta"),
		Vector2.ZERO
	)
	assert_eq(
		_get_active_pointer_count(utility),
		1
	)
	touch.pressed = false
	assert_true(_handle_input_event(utility, touch))
	assert_eq(
		GFVariantData.get_option_vector2(
			_get_gesture_snapshot(utility),
			"center"
		),
		drag.position
	)
	assert_eq(
		touch.position,
		Vector2(10, 10)
	)
	assert_eq(
		_get_active_pointer_count(utility),
		0
	)
	assert_signal_emit_count(
		utility,
		"gesture_ended",
		1
	)


func test_pointer_gesture_tracks_single_pointer_pan() -> void:
	var utility: Object = _make_utility()
	watch_signals(utility)

	var press: InputEventScreenTouch = InputEventScreenTouch.new()
	press.index = 1
	press.pressed = true
	press.position = Vector2(2.0, 3.0)
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.index = 1
	drag.position = Vector2(7.0, 5.0)

	assert_true(
		_handle_input_event(utility, press),
		"触摸按下应被识别。"
	)
	assert_true(
		_handle_input_event(utility, drag),
		"触摸拖动应被识别。"
	)

	var snapshot: Dictionary = _get_gesture_snapshot(utility)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "pointer_count"),
		1,
		"单指手势应报告一个活动指针。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(snapshot, "center"),
		Vector2(7.0, 5.0),
		"中心应等于单指位置。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(snapshot, "pan_delta"),
		Vector2(5.0, 2.0),
		"单指移动应输出 pan delta。"
	)
	assert_almost_eq(
		GFVariantData.get_option_float(snapshot, "scale"),
		1.0,
		0.001,
		"单指移动不应产生缩放。"
	)
	assert_signal_emitted(
		utility,
		"gesture_updated",
		"手势更新应发出信号。"
	)


func test_pointer_gesture_tracks_two_pointer_scale_and_rotation() -> void:
	var utility: Object = _make_utility()
	var first_touch: InputEventScreenTouch = _make_touch_event(
		1,
		true,
		Vector2.ZERO
	)
	var second_touch: InputEventScreenTouch = _make_touch_event(
		2,
		true,
		Vector2(10.0, 0.0)
	)
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.index = 2
	drag.position = Vector2(0.0, 20.0)

	var _first_handled: bool = _handle_input_event(utility, first_touch)
	var _second_handled: bool = _handle_input_event(utility, second_touch)
	assert_true(
		_handle_input_event(utility, drag),
		"第二个触点移动应更新双指手势。"
	)

	var snapshot: Dictionary = _get_gesture_snapshot(utility)

	assert_eq(
		GFVariantData.get_option_int(snapshot, "pointer_count"),
		2,
		"双指手势应报告两个活动指针。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(snapshot, "center"),
		Vector2(0.0, 10.0),
		"中心应取两个触点中点。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(snapshot, "previous_center"),
		Vector2(5.0, 0.0),
		"上一中心应来自移动前两个触点。"
	)
	assert_almost_eq(
		GFVariantData.get_option_float(snapshot, "scale"),
		2.0,
		0.001,
		"距离 10 -> 20 应输出 2 倍缩放。"
	)
	assert_almost_eq(
		GFVariantData.get_option_float(snapshot, "rotation_delta"),
		PI / 2.0,
		0.001,
		"水平到垂直应输出 90 度旋转。"
	)


func test_pointer_gesture_tracks_mouse_wheel_zoom() -> void:
	var utility: Object = _make_utility()
	utility.set("mouse_wheel_zoom_factor", 1.25)
	var wheel: InputEventMouseButton = InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = Vector2(9.0, 4.0)

	assert_true(
		_handle_input_event(utility, wheel),
		"鼠标滚轮应被识别为缩放手势。"
	)

	var snapshot: Dictionary = _get_gesture_snapshot(utility)
	assert_eq(
		GFVariantData.get_option_string_name(snapshot, "source"),
		&"mouse_wheel",
		"快照应标记鼠标滚轮来源。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(snapshot, "center"),
		Vector2(9.0, 4.0),
		"缩放中心应使用事件位置。"
	)
	assert_almost_eq(
		GFVariantData.get_option_float(snapshot, "scale"),
		1.25,
		0.001,
		"滚轮向上应输出放大因子。"
	)


func test_pointer_gesture_ends_when_last_pointer_releases() -> void:
	var utility: Object = _make_utility()
	watch_signals(utility)
	var press: InputEventScreenTouch = _make_touch_event(
		4,
		true,
		Vector2.ONE
	)
	var release: InputEventScreenTouch = _make_touch_event(
		4,
		false,
		Vector2.ONE
	)

	var _press_handled: bool = _handle_input_event(utility, press)
	assert_true(
		_handle_input_event(utility, release),
		"释放活动触点应被识别。"
	)

	var snapshot: Dictionary = _get_gesture_snapshot(utility)
	assert_false(
		GFVariantData.get_option_bool(snapshot, "active"),
		"最后一个触点释放后手势应结束。"
	)
	assert_eq(
		_get_active_pointer_count(utility),
		0,
		"活动指针应清空。"
	)
	assert_signal_emitted(
		utility,
		"gesture_ended",
		"手势结束应发出信号。"
	)


func test_pointer_gesture_keeps_mouse_and_touch_zero_in_separate_identity_namespaces() -> void:
	var utility: Object = _make_utility()
	watch_signals(utility)
	var mouse_press: InputEventMouseButton = _make_mouse_button_event(
		true,
		Vector2(2.0, 3.0)
	)
	var touch_press: InputEventScreenTouch = _make_touch_event(
		0,
		true,
		Vector2(8.0, 9.0)
	)
	var touch_release: InputEventScreenTouch = _make_touch_event(
		0,
		false,
		Vector2(8.0, 9.0)
	)
	var mouse_release: InputEventMouseButton = _make_mouse_button_event(
		false,
		Vector2(2.0, 3.0)
	)

	assert_true(_handle_input_event(utility, mouse_press))
	assert_true(_handle_input_event(utility, touch_press))
	assert_eq(
		_get_active_pointer_count(utility),
		2,
		"鼠标与 touch index 0 必须占用不同活动身份。"
	)

	assert_true(_handle_input_event(utility, touch_release))
	assert_eq(
		_get_active_pointer_count(utility),
		1,
		"释放 touch 0 不得同时释放仍按住的鼠标。"
	)
	assert_signal_emit_count(
		utility,
		"gesture_ended",
		0,
		"仍有鼠标活动时不得结束手势。"
	)

	assert_true(_handle_input_event(utility, mouse_release))
	assert_eq(
		_get_active_pointer_count(utility),
		0,
		"最后释放鼠标后才应清空活动指针。"
	)
	assert_signal_emit_count(
		utility,
		"gesture_ended",
		1,
		"最后一个独立来源释放时只应结束一次。"
	)


# --- 私有/辅助方法 ---

func _make_utility() -> Object:
	var instance: Object = _GF_POINTER_GESTURE_UTILITY_SCRIPT.new()
	return instance


func _handle_input_event(utility: Object, event: InputEvent) -> bool:
	return GFVariantData.to_bool(utility.call("handle_input_event", event))


func _get_gesture_snapshot(utility: Object) -> Dictionary:
	var value: Variant = utility.call("get_gesture_snapshot")
	return GFVariantData.as_dictionary(value).duplicate(true)


func _get_active_pointer_count(utility: Object) -> int:
	return GFVariantData.to_int(utility.call("get_active_pointer_count"))


func _make_touch_event(
	pointer_id: int,
	pressed: bool,
	position: Vector2
) -> InputEventScreenTouch:
	var event: InputEventScreenTouch = InputEventScreenTouch.new()
	event.index = pointer_id
	event.pressed = pressed
	event.position = position
	return event


func _make_mouse_button_event(pressed: bool, position: Vector2) -> InputEventMouseButton:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = position
	return event
