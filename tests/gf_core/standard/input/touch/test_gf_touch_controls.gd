@tool

## 测试触屏控件默认不桥接项目级输入。
extends GutTest

const _TOUCH_BUTTON_ACTION: StringName = &"gf_test_touch_button"
const _TOUCH_BUTTON_NEXT_ACTION: StringName = &"gf_test_touch_button_next"
const _TOUCH_JOYSTICK_RIGHT_ACTION: StringName = &"gf_test_touch_joystick_right"
const _TOUCH_JOYSTICK_NEXT_ACTION: StringName = &"gf_test_touch_joystick_next"
const _TOUCH_SHARED_ACTION: StringName = &"gf_test_touch_shared"
const _TOUCH_LIFETIME_ACTION: StringName = &"gf_test_touch_lifetime"
const _GF_POINTER_CAPTURE_SCRIPT = preload("res://addons/gf/standard/input/common/gf_pointer_capture.gd")


# --- 辅助类 ---

class ProjectButton extends GFTouchButton:
	var visits: int = 0
	var releases: int = 0
	var call_parent: bool = false


	func _enter_tree() -> void:
		visits += 1
		if call_parent:
			super()


	func _exit_tree() -> void:
		if call_parent:
			super()


	func release() -> void:
		releases += 1
		super()


class MouseStick extends GFTouchJoystick:
	var owners: Array[int] = []

	func _accepts_mouse_input() -> bool:
		return true


	func _handle_pointer_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var button: InputEventMouseButton = event
			if not button.pressed:
				release()
			elif _try_capture_mouse(button):
				owners.append(button.device)
			return
		super(event)


class PenStroke extends GFTouchControl2D:
	var stroke: Array[InputEvent] = []

	func _handle_pointer_input(event: InputEvent) -> void:
		stroke.append(event)
		if event is InputEventScreenTouch:
			if event.is_pressed():
				var _captured: bool = _try_capture_touch(event as InputEventScreenTouch)
			else:
				release()


class PointerProbe extends GFTouchControl2D:
	var arrivals: Array[StringName] = []
	var accept_mouse: bool = false
	var capture_mouse: bool = false
	var disable_on_query: bool = false

	func _accepts_mouse_input() -> bool:
		if disable_on_query:
			process_mode = Node.PROCESS_MODE_DISABLED
		return accept_mouse


	func _handle_pointer_input(event: InputEvent) -> void:
		arrivals.append(event.get_class())
		if capture_mouse and event is InputEventMouseButton:
			var button: InputEventMouseButton = event
			if button.pressed:
				var _captured: bool = _try_capture_mouse(button)
			else:
				release()


class JoypadEventRecorder extends Node:
	var events: Array[InputEvent] = []

	func _input(event: InputEvent) -> void:
		if event is InputEventJoypadButton or event is InputEventJoypadMotion:
			events.append(event.duplicate())


class ActionBetweenPointers extends Node:
	var after_copy: bool
	var sent: bool

	func _input(event: InputEvent) -> void:
		if sent:
			return
		if after_copy:
			if not event is InputEventScreenTouch or event.device != InputEvent.DEVICE_ID_EMULATION:
				return
		elif not event is InputEventMouseButton or event.device == InputEvent.DEVICE_ID_EMULATION:
			return
		sent = true
		var action: InputEventAction = InputEventAction.new()
		action.action = &"ui_accept"
		action.pressed = true
		get_viewport().push_input(action, true)


class HideOnVirtualInput extends Node:
	var target: GFTouchControl2D

	func _input(event: InputEvent) -> void:
		if event.device != 8:
			return
		if event is InputEventJoypadButton:
			var button: InputEventJoypadButton = event
			if button.pressed:
				target.hide()
		elif event is InputEventJoypadMotion:
			var motion: InputEventJoypadMotion = event
			if motion.axis == JOY_AXIS_LEFT_X and not is_zero_approx(motion.axis_value):
				target.hide()


func before_each() -> void:
	_cleanup_actions()


func after_each() -> void:
	_cleanup_actions()


func test_joystick_subclass_releases_mouse_before_touch_recapture() -> void:
	for finish: String in [
		"up",
		"manual",
		"hide",
		"remount",
	]:
		var stick: MouseStick = MouseStick.new()
		add_child(stick)
		var first: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ZERO)
		first.device = 2
		stick.handle_pointer_input(first)
		match finish:
			"up":
				first.pressed = false
				stick.handle_pointer_input(first)
			"manual":
				stick.release()
			"hide":
				stick.hide()
				stick.show()
			"remount":
				remove_child(stick)
				add_child(stick)
		var next: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ZERO)
		next.device = 3
		stick.handle_pointer_input(next)
		stick.release()
		stick.handle_pointer_input(
			_make_touch_event(
				0,
				true,
				Vector2(20, 0)
			)
		)
		assert_eq(
			stick.owners,
			[2, 3],
			finish
		)
		assert_true(
			stick.is_touch_active(),
			finish
		)
		stick.free()


func test_touch_button_mouse_and_action_bridges_are_opt_in_by_default() -> void:
	var button: GFTouchButton = GFTouchButton.new()
	add_child_autofree(button)

	assert_false(button.accept_mouse_input, "触屏按钮默认不应接管鼠标左键。")
	assert_eq(
		button.action_name,
		&"",
		"触屏按钮默认不应映射 InputMap 动作。"
	)
	assert_false(button.emit_joypad_button, "触屏按钮默认不应发送虚拟手柄事件。")


func test_joystick_restores_origin_without_inverting_a_collapsed_parent() -> void:
	var holder: Node2D = Node2D.new()
	add_child_autofree(holder)
	var rest: Vector2 = Vector2(32, 128)
	var point: Vector2 = Vector2(64, 128)
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.index = 2
	drag.position = Vector2(190, 145)
	for mode: GFTouchJoystick.PositionMode in [
		GFTouchJoystick.PositionMode.FIXED,
		GFTouchJoystick.PositionMode.RELATIVE,
		GFTouchJoystick.PositionMode.FOLLOW,
	]:
		var stick: GFTouchJoystick = GFTouchJoystick.new()
		stick.position_mode = mode
		holder.add_child(stick)
		for collapsed: bool in [true, false]:
			holder.transform = Transform2D.IDENTITY
			stick.position = rest
			stick.handle_pointer_input(
				_make_touch_event(
					2,
					true,
					point
				)
			)
			stick.handle_pointer_input(drag)
			assert_true(stick.is_touch_active())
			assert_gt(
				stick.get_direction().x,
				0.0
			)
			holder.transform = Transform2D(
				Vector2.ZERO if collapsed else Vector2.RIGHT,
				Vector2.DOWN,
				Vector2(2, 10)
			)
			await get_tree().process_frame
			await get_tree().process_frame
			assert_eq(
				stick.is_touch_active(),
				not collapsed
			)
			stick.handle_pointer_input(
				_make_touch_event(
					2,
					false,
					point
				)
			)
			assert_false(stick.is_touch_active())
			assert_eq(
				stick.get_direction(),
				Vector2.ZERO
			)
			if collapsed or mode == GFTouchJoystick.PositionMode.FIXED:
				assert_eq(stick.position, rest)
			else:
				assert_eq(stick.global_position, rest)
		stick.free()


func test_projection_loss_does_not_claim_a_button_or_an_action() -> void:
	InputMap.add_action(_TOUCH_BUTTON_ACTION)
	var hud: CanvasLayer = CanvasLayer.new()
	add_child(hud)
	var button: GFTouchButton = GFTouchButton.new()
	button.position = Vector2(0, 128)
	button.action_name = _TOUCH_BUTTON_ACTION
	button.accept_mouse_input = true
	hud.add_child(button)
	await get_tree().process_frame
	for manual: bool in [true, false]:
		button.set_process_input(not manual)
		for mouse: bool in [false, true]:
			for x: float in [
				1.0,
				0.0,
				1.0,
			]:
				hud.transform = Transform2D(
					Vector2(x, 0),
					Vector2.DOWN,
					Vector2.ZERO
				)
				var point: Vector2 = Vector2(690, 128)
				for down: bool in [true, false]:
					var event: InputEvent = _make_mouse_button_event(down, point) as InputEvent if mouse else _make_touch_event(
						2,
						down,
						point
					)
					if manual:
						button.handle_pointer_input(event)
					else:
						get_viewport().push_input(event, true)
					assert_false(button.is_pressed())
					assert_false(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
	# 小行列式仍能精确反解时正常命中。松手无需反解坐标。
	hud.transform = Transform2D(
		Vector2(0.001, 0),
		Vector2(0, 0.001),
		Vector2.ZERO
	)
	button.handle_pointer_input(
		_make_touch_event(
			3,
			true,
			Vector2(0.01, 0.128)
		)
	)
	assert_true(button.is_pressed())
	hud.transform = Transform2D(
		Vector2.ZERO,
		Vector2.DOWN,
		Vector2.ZERO
	)
	button.handle_pointer_input(
		_make_touch_event(
			3,
			false,
			Vector2.ZERO
		)
	)
	assert_false(button.is_pressed())
	assert_false(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
	hud.free()


func test_projection_loss_invalidates_only_the_owned_stick_and_requires_a_new_press() -> void:
	var hud: CanvasLayer = CanvasLayer.new()
	add_child(hud)
	var stick: GFTouchJoystick = GFTouchJoystick.new()
	stick.position = Vector2(0, 128)
	hud.add_child(stick)
	var point: Vector2 = Vector2(32, 128)
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.index = 2
	drag.position = Vector2(55, 152)
	var ends: Array[int] = []
	var _connected: int = stick.joystick_released.connect(
		func() -> void:
			ends.append(stick.get_active_touch_index())
	)
	for action: String in [
		"drag",
		"idle",
		"cancel",
		"parent",
	]:
		stick.handle_pointer_input(
			_make_touch_event(
				2,
				true,
				point
			)
		)
		assert_true(stick.is_touch_active())
		assert_gt(
			stick.get_direction().x,
			0.0
		)
		var before: int = ends.size()
		if action == "parent":
			stick.transform = Transform2D(
				Vector2.ONE,
				Vector2.ONE,
				stick.position
			)
		else:
			hud.transform = Transform2D(
				Vector2.ZERO,
				Vector2.DOWN,
				Vector2.ZERO
			)
		var foreign: InputEventScreenTouch = _make_touch_event(
			2,
			false,
			point
		)
		foreign.device = 17
		stick.handle_pointer_input(foreign)
		assert_true(stick.is_touch_active())
		if action == "idle":
			await get_tree().process_frame
			await get_tree().process_frame
		elif action == "cancel":
			var cancel: InputEventScreenTouch = _make_touch_event(
				2,
				false,
				point
			)
			cancel.canceled = true
			stick.handle_pointer_input(cancel)
		else:
			stick.handle_pointer_input(drag)
		assert_false(
			stick.is_touch_active(),
			action
		)
		assert_eq(
			stick.get_direction(),
			Vector2.ZERO,
			action
		)
		assert_eq(
			ends.size(),
			before + 1,
			action
		)
		hud.transform = Transform2D.IDENTITY
		stick.transform = Transform2D(
			0.0,
			Vector2(0, 128)
		)
		stick.handle_pointer_input(drag)
		assert_eq(
			stick.get_direction(),
			Vector2.ZERO,
			action
		)
		stick.handle_pointer_input(
			_make_touch_event(
				2,
				false,
				point
			)
		)
		assert_eq(
			ends.size(),
			before + 1
		)
	hud.free()


func test_delivery_boundary_hud_uses_its_own_layer_in_both_routes() -> void:
	var viewport: Viewport = get_viewport()
	var original: Transform2D = viewport.canvas_transform
	var layer: CanvasLayer = CanvasLayer.new()
	add_child(layer)
	var button: GFTouchButton = GFTouchButton.new()
	button.position = Vector2(150, 150)
	button.radius = 32
	layer.add_child(button)
	var stick: GFTouchJoystick = GFTouchJoystick.new()
	stick.position = Vector2(150, 340)
	stick.radius = 100
	stick.deadzone = 0.0
	layer.add_child(stick)
	await get_tree().process_frame
	for manual: bool in [true, false]:
		button.set_process_input(not manual)
		stick.set_process_input(not manual)
		for move_world: bool in [true, false]:
			viewport.canvas_transform = Transform2D(
				0.0,
				Vector2(140, 0)
			) if move_world else Transform2D.IDENTITY
			layer.offset = Vector2.ZERO if move_world else Vector2(140, 0)
			layer.scale = Vector2.ONE if move_world else Vector2(1.5, 0.75)
			await get_tree().process_frame
			var center: Vector2 = button.get_global_transform_with_canvas().origin
			var ghost: Vector2 = viewport.canvas_transform * button.global_position
			for point: Vector2 in [center, ghost]:
				var down: InputEventScreenTouch = _make_touch_event(
					0,
					true,
					point
				)
				var up: InputEventScreenTouch = _make_touch_event(
					0,
					false,
					point
				)
				if manual:
					button.handle_pointer_input(down)
				else:
					viewport.push_input(down, true)
				assert_eq(
					button.is_pressed(),
					point == center
				)
				if manual:
					button.handle_pointer_input(up)
				else:
					viewport.push_input(up, true)
				assert_false(button.is_pressed())
			var start: Vector2 = stick.get_global_transform_with_canvas().origin
			var press: InputEventScreenTouch = _make_touch_event(
				1,
				true,
				start
			)
			var drag: InputEventScreenDrag = InputEventScreenDrag.new()
			drag.index = 1
			drag.position = stick.get_global_transform_with_canvas() * Vector2(50, 0)
			if manual:
				stick.handle_pointer_input(press)
				stick.handle_pointer_input(drag)
			else:
				viewport.push_input(press, true)
				viewport.push_input(drag, true)
			assert_true(stick.is_touch_active())
			assert_true(stick.get_direction().is_equal_approx(Vector2(0.5, 0)))
			var release: InputEventScreenTouch = _make_touch_event(
				1,
				false,
				drag.position
			)
			if manual:
				stick.handle_pointer_input(release)
			else:
				viewport.push_input(release, true)
			assert_false(stick.is_touch_active())
	viewport.canvas_transform = original
	layer.free()


func test_delivery_boundary_newer_drag_supersedes_press_even_if_direction_is_unchanged() -> void:
	for variant: String in [
		"out",
		"center",
		"foreign",
	]:
		var stick: GFTouchJoystick = GFTouchJoystick.new()
		stick.radius = 100
		stick.deadzone = 0.0
		add_child(stick)
		var first: Vector2 = Vector2.ZERO if variant == "out" else Vector2(30, 0)
		var drag: InputEventScreenDrag = InputEventScreenDrag.new()
		drag.index = 3
		drag.device = 9 if variant == "foreign" else 0
		drag.position = Vector2.ZERO if variant == "center" else Vector2(50, 0)
		var changes: Array[Vector2] = []
		var _direction: int = stick.direction_changed.connect(
			func(value: Vector2) -> void:
				changes.append(value)
		)
		var _pressed: int = stick.joystick_pressed.connect(stick.handle_pointer_input.bind(drag))
		stick.handle_pointer_input(
			_make_touch_event(
				3,
				true,
				first
			)
		)
		var expected: Vector2 = (first if variant == "foreign" else drag.position) / 100.0
		assert_true(stick.is_touch_active())
		assert_eq(
			stick.get_direction(),
			expected,
			variant
		)
		assert_eq(
			changes,
			[] if expected == Vector2.ZERO else [expected],
			variant
		)
		stick.release()
		stick.free()


func test_joystick_callbacks_cannot_revive_or_release_gesture_twice() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	joystick.radius = 100.0
	joystick.deadzone = 0.0
	add_child_autofree(joystick)
	watch_signals(joystick)
	var _pressed_connection: Error = joystick.joystick_pressed.connect(
		joystick.release,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	) as Error
	joystick._begin_touch(
		_press_event(10),
		Vector2.ZERO,
		Vector2(80.0, 0.0)
	)
	assert_false(joystick.is_touch_active())
	assert_eq(
		joystick.get_direction(),
		Vector2.ZERO,
		"pressed 回调 release 后旧 begin 不得复活方向。"
	)
	joystick.release()
	joystick._begin_touch(
		_press_event(11),
		Vector2.ZERO,
		Vector2(80.0, 0.0)
	)
	var on_direction: Callable = func(direction: Vector2) -> void:
		if direction == Vector2.ZERO:
			joystick.release()
	var _direction_connection: Error = joystick.direction_changed.connect(on_direction) as Error
	joystick.release()
	assert_false(joystick.is_touch_active())
	assert_eq(
		joystick.get_direction(),
		Vector2.ZERO
	)
	assert_signal_emit_count(
		joystick,
		"joystick_released",
		2,
		"每个 gesture 只能发布一次 release。"
	)
	joystick.direction_changed.disconnect(on_direction)


func test_touch_joystick_action_bridges_are_opt_in_by_default() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)

	assert_eq(
		joystick.action_left,
		&"",
		"触屏摇杆默认不应映射左方向动作。"
	)
	assert_eq(
		joystick.action_right,
		&"",
		"触屏摇杆默认不应映射右方向动作。"
	)
	assert_eq(
		joystick.action_up,
		&"",
		"触屏摇杆默认不应映射上方向动作。"
	)
	assert_eq(
		joystick.action_down,
		&"",
		"触屏摇杆默认不应映射下方向动作。"
	)
	assert_false(joystick.emit_joypad_motion, "触屏摇杆默认不应发送虚拟手柄轴事件。")


func test_pointer_capture_tracks_single_active_pointer() -> void:
	var capture: RefCounted = _GF_POINTER_CAPTURE_SCRIPT.new()

	assert_false(
		GFVariantData.to_bool(capture.call("is_active")),
		"初始状态不应存在活动指针。"
	)
	assert_true(
		GFVariantData.to_bool(capture.call("try_capture", 2)),
		"空闲时应能捕获指针。"
	)
	assert_true(
		GFVariantData.to_bool(capture.call("matches", 2)),
		"捕获后应匹配同一指针。"
	)
	assert_false(
		GFVariantData.to_bool(capture.call("try_capture", 3)),
		"已有捕获时不应被其他指针抢占。"
	)
	assert_false(
		GFVariantData.to_bool(capture.call("release", 3)),
		"不匹配指针不应释放捕获。"
	)
	assert_true(
		GFVariantData.to_bool(capture.call("release", 2)),
		"匹配指针应能释放捕获。"
	)
	assert_false(
		GFVariantData.to_bool(capture.call("is_active")),
		"释放后不应保留活动指针。"
	)


func test_pointer_capture_rejects_inactive_sentinel() -> void:
	var capture: RefCounted = _GF_POINTER_CAPTURE_SCRIPT.new()

	assert_false(
		GFVariantData.to_bool(capture.call("try_capture", GFPointerCapture.NO_POINTER_ID)),
		"inactive sentinel 不能成为成功捕获的 pointer id。"
	)
	assert_false(
		GFVariantData.to_bool(capture.call("is_active")),
		"拒绝 sentinel 后必须保持 inactive。"
	)
	assert_false(
		GFVariantData.to_bool(capture.call("matches", GFPointerCapture.NO_POINTER_ID)),
		"inactive 状态不得报告匹配 sentinel。"
	)


func test_long_press_does_not_recapture_a_released_control() -> void:
	var button: GFTouchButton = GFTouchButton.new()
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(button)
	add_child_autofree(joystick)
	var held: InputEventScreenTouch = _make_touch_event(
		42,
		true,
		Vector2.ZERO
	)
	button._handle_touch(held)
	button.release()
	held.long_press = true
	button._handle_touch(held)
	assert_false(button.is_touch_active())
	joystick._handle_touch(held)
	assert_false(joystick.is_touch_active())


func test_touch_controls_share_base_touch_capture_state() -> void:
	var button: GFTouchButton = GFTouchButton.new()
	add_child_autofree(button)

	button._handle_touch(
		_make_touch_event(
			5,
			true,
			Vector2.ZERO
		)
	)
	assert_true(
		button.is_touch_active(),
		"触屏按钮应通过共享底座记录活动触点。"
	)
	assert_eq(
		button.get_active_touch_index(),
		5,
		"共享底座应暴露当前触点 index。"
	)

	button.release()
	assert_false(
		button.is_touch_active(),
		"释放后共享底座应清空触点捕获。"
	)
	assert_eq(
		button.get_active_touch_index(),
		-1,
		"历史内部状态应与共享底座保持同步。"
	)


func test_touch_controls_keep_the_owning_device_until_release_or_cancel() -> void:
	var button: GFTouchButton = GFTouchButton.new()
	var stick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(button)
	add_child_autofree(stick)
	var foreign: InputEventScreenTouch = _press_event(3, 2)
	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.device = foreign.device
	drag.index = foreign.index
	drag.position = Vector2(300, 0)
	for control: GFTouchControl2D in [button, stick]:
		var down: InputEventScreenTouch = _press_event(3, 1)
		assert_true(control._try_capture_touch(down))
		assert_false(control._touch_matches(drag))
		assert_false(control._release_touch_capture(foreign))
		assert_eq(
			control.get_active_touch_device(),
			1
		)
		assert_true(control._release_touch_capture(down))
	button._handle_touch(_press_event(3, 1))
	stick._handle_touch(_press_event(3, 1))
	button._handle_mouse_button(_make_mouse_button_event(true, Vector2.ZERO))
	button._handle_mouse_button(_make_mouse_button_event(false, Vector2.ZERO))
	button._handle_touch(foreign)
	stick._handle_touch(foreign)
	button._handle_drag(drag)
	stick._handle_drag(drag)
	assert_eq(
		stick.get_direction(),
		Vector2.ZERO
	)
	foreign.pressed = false
	for canceled: bool in [false, true]:
		foreign.canceled = canceled
		button._handle_touch(foreign)
		stick._handle_touch(foreign)
		assert_true(button.is_pressed())
		assert_eq(
			button.get_active_touch_device(),
			1
		)
		assert_eq(
			stick.get_active_touch_device(),
			1
		)
	foreign.device = 1
	button._handle_touch(foreign)
	stick._handle_touch(foreign)
	assert_false(button.is_pressed())
	assert_false(stick.is_touch_active())
	button._handle_touch(_press_event(3, 2))
	stick._handle_touch(_press_event(3, 2))
	assert_eq(
		button.get_active_touch_device(),
		2
	)
	assert_eq(
		stick.get_active_touch_device(),
		2
	)
	button.release()
	stick.release()


func test_touch_button_and_joystick_consume_emulated_pair_over_mouse_canvas() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = true
	Input.emulate_touch_from_mouse = true
	for front: String in [
		"button",
		"dual",
		"stick",
	]:
		var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
		canvas.size = Vector2(300, 300)
		var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
		policy.touch_enabled = false
		assert_true(canvas.set_input_policy(policy))
		add_child(canvas)
		assert_gt(
			canvas.begin_placement(
				&"tower",
				Rect2(
					0,
					0,
					2,
					2
				)
			),
			0
		)
		var operations: Array[String] = []
		var _commit: int = canvas.placement_committed.connect(
			func(_report: Dictionary) -> void:
				operations.append("commit")
		)
		var _history: int = canvas.history_operation_requested.connect(
			func(_operation: Dictionary) -> void:
				operations.append("history")
		)
		var control: GFTouchControl2D
		if front == "stick":
			control = GFTouchJoystick.new()
		else:
			var button: GFTouchButton = GFTouchButton.new()
			button.accept_mouse_input = front == "dual"
			control = button
		control.position = Vector2(100, 100)
		add_child(control)
		var pressed_signal: StringName = &"joystick_pressed" if front == "stick" else &"button_pressed"
		var _press: int = control.connect(
			pressed_signal,
			func() -> void:
				operations.append("press")
		)
		for pressed: bool in [true, false]:
			await _dispatch_pointer(
				_make_touch_event(
					0,
					pressed,
					control.position
				)
			)
		for pressed: bool in [true, false]:
			await _dispatch_pointer(_make_mouse_button_event(pressed, control.position))
		assert_eq(
			operations,
			["press", "press"]
		)
		for pressed: bool in [true, false]:
			await _dispatch_pointer(
				_make_mouse_button_event(
					pressed,
					Vector2(275, 275)
				)
			)
		assert_eq(
			operations,
			[
				"press",
				"press",
				"history",
				"commit",
			]
		)
		control.free()
		canvas.free()
	Input.emulate_touch_from_mouse = old_touch
	Input.emulate_mouse_from_touch = old_mouse


func test_unrelated_action_between_emulation_and_press_preserves_front_button() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	var accumulated: bool = Input.use_accumulated_input
	Input.emulate_touch_from_mouse = true
	for buffered: bool in [false, true]:
		Input.use_accumulated_input = buffered
		for both: bool in [false, true]:
			Input.emulate_mouse_from_touch = both
			for after_copy: bool in [false, true]:
				await _exercise_action_between_pointers(after_copy)
	Input.use_accumulated_input = accumulated
	Input.emulate_mouse_from_touch = old_mouse
	Input.emulate_touch_from_mouse = old_touch


func _exercise_action_between_pointers(after_copy: bool) -> void:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(300, 300)
	add_child(canvas)
	assert_gt(
		canvas.begin_placement(
			&"tower",
			Rect2(
				0,
				0,
				2,
				2
			)
		),
		0
	)
	var events: Array[String] = []
	var _commit: int = canvas.placement_committed.connect(
		func(_report: Dictionary) -> void:
			events.append("commit")
	)
	var _history: int = canvas.history_operation_requested.connect(
		func(_operation: Dictionary) -> void:
			events.append("history")
	)
	var listener: ActionBetweenPointers = ActionBetweenPointers.new()
	listener.after_copy = after_copy
	var front: GFTouchButton = GFTouchButton.new()
	front.position = Vector2(100, 100)
	var _press: int = front.button_pressed.connect(
		func() -> void:
			events.append("button")
	)
	if after_copy:
		add_child(listener)
	add_child(front)
	if not after_copy:
		add_child(listener)
	await get_tree().process_frame
	for down: bool in [true, false]:
		var event: InputEventMouseButton = _make_mouse_button_event(down, front.position)
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		await _dispatch_pointer(event)
	assert_true(listener.sent)
	assert_eq(
		events,
		["button"]
	)
	assert_false(front.is_pressed())
	listener.free()
	front.free()
	canvas.free()


func test_nested_input_does_not_reopen_a_consumed_pointer_press() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	var accumulated: bool = Input.use_accumulated_input
	Input.emulate_mouse_from_touch = false
	Input.emulate_touch_from_mouse = false
	Input.use_accumulated_input = false
	for front: String in [
		"button",
		"mouse",
		"stick",
		"detach",
	]:
		await _exercise_nested_input(front)
	Input.use_accumulated_input = accumulated
	Input.emulate_mouse_from_touch = old_mouse
	Input.emulate_touch_from_mouse = old_touch


func _exercise_nested_input(front: String) -> void:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(300, 300)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	add_child(canvas)
	assert_gt(
		canvas.begin_placement(
			&"tower",
			Rect2(
				0,
				0,
				2,
				2
			)
		),
		0
	)
	var events: Array[String] = []
	var _preview: int = canvas.placement_preview_changed.connect(
		func(_report: Dictionary) -> void:
			events.append("preview")
	)
	var _history: int = canvas.history_operation_requested.connect(
		func(_operation: Dictionary) -> void:
			events.append("history")
	)
	var control: GFTouchControl2D
	if front == "stick":
		var stick: GFTouchJoystick = GFTouchJoystick.new()
		stick.emit_joypad_motion = true
		control = stick
	else:
		var button: GFTouchButton = GFTouchButton.new()
		button.emit_joypad_button = front != "detach"
		button.accept_mouse_input = front == "mouse"
		control = button
	control.position = Vector2(100, 100)
	add_child(control)
	var pressed_signal: StringName = &"joystick_pressed" if front == "stick" else &"button_pressed"
	var _press: int = control.connect(
		pressed_signal,
		func() -> void:
			events.append("press")
			if front == "detach":
				remove_child(control)
				var action: InputEventAction = InputEventAction.new()
				action.action = &"ui_accept"
				get_viewport().push_input(action, true)
	)
	var point: Vector2 = Vector2(130, 100)
	for pressed: bool in [true, false]:
		if front == "mouse":
			await _dispatch_pointer(_make_mouse_button_event(pressed, point))
		else:
			await _dispatch_pointer(
				_make_touch_event(
					0,
					pressed,
					point
				)
			)
	assert_eq(
		events,
		["press"],
		front
	)
	control.free()
	canvas.free()


func test_consumed_emulated_press_survives_synchronous_release_and_hide() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = true
	Input.emulate_touch_from_mouse = true
	for mouse: bool in [true, false]:
		for response: String in [
			"hide",
			"release",
			"detach",
		]:
			await _exercise_button_callback(mouse, response)
	Input.emulate_touch_from_mouse = old_touch
	Input.emulate_mouse_from_touch = old_mouse


func _exercise_button_callback(mouse: bool, response: String) -> void:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(300, 300)
	add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_enabled = false
	assert_true(canvas.set_input_policy(policy))
	assert_gt(
		canvas.begin_placement(
			&"tower",
			Rect2(
				0,
				0,
				2,
				2
			)
		),
		0
	)
	var button: GFTouchButton = GFTouchButton.new()
	button.position = Vector2(100, 100)
	add_child(button)
	var events: Array[String] = []
	var _press: int = button.button_pressed.connect(
		func() -> void:
			events.append("press")
			if response == "detach":
				remove_child(button)
			elif response == "hide":
				button.hide()
			else:
				button.release()
	)
	var _release: int = button.button_released.connect(
		func() -> void:
			events.append("release")
	)
	var _commit: int = canvas.placement_committed.connect(
		func(_report: Dictionary) -> void:
			events.append("commit")
	)
	var _history: int = canvas.history_operation_requested.connect(
		func(_operation: Dictionary) -> void:
			events.append("history")
	)
	for pressed: bool in [true, false]:
		if mouse:
			await _dispatch_pointer(_make_mouse_button_event(pressed, button.position))
		else:
			await _dispatch_pointer(
				_make_touch_event(
					0,
					pressed,
					button.position
				)
			)
	assert_eq(
		events,
		["press", "release"]
	)
	assert_false(button.is_pressed())
	var point: Vector2 = Vector2(240, 100) if response == "release" else button.position
	for pressed: bool in [true, false]:
		await _dispatch_pointer(_make_mouse_button_event(pressed, point))
	assert_eq(
		events,
		[
			"press",
			"release",
			"history",
			"commit",
		]
	)
	button.free()
	canvas.free()


func test_pointer_hook_receives_only_admitted_sources_without_breaking_emulation() -> void:
	var probe: PointerProbe = PointerProbe.new()
	add_child_autofree(probe)
	var key: InputEventKey = InputEventKey.new()
	key.keycode = KEY_Q
	key.pressed = true
	var action: InputEventAction = InputEventAction.new()
	action.action = &"ui_accept"
	action.pressed = true
	var joy: InputEventJoypadButton = InputEventJoypadButton.new()
	joy.button_index = JOY_BUTTON_A
	joy.pressed = true
	var mouse: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ZERO)
	var copy: InputEventScreenTouch = _press_event(0, InputEvent.DEVICE_ID_EMULATION)
	var viewport: Viewport = probe.get_viewport()
	for enabled: bool in [false, true]:
		probe.accept_mouse = enabled
		probe.arrivals.clear()
		for event: InputEvent in [
			key,
			action,
			joy,
			mouse,
		]:
			viewport.push_input(event, true)
		assert_eq(
			probe.arrivals,
			[&"InputEventMouseButton"] if enabled else []
		)
		probe.arrivals.clear()
		for event: InputEvent in [
			copy,
			key,
			action,
			joy,
			mouse,
		]:
			viewport.push_input(event, true)
		assert_eq(
			probe.arrivals,
			[&"InputEventMouseButton" if enabled else &"InputEventScreenTouch"]
		)
		probe.arrivals.clear()
		var simulated: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ZERO)
		simulated.device = InputEvent.DEVICE_ID_EMULATION
		probe.handle_pointer_input(simulated, true)
		assert_eq(
			probe.arrivals,
			[&"InputEventMouseButton"] if enabled else []
		)
	probe.arrivals.clear()
	probe.disable_on_query = true
	probe.handle_pointer_input(mouse)
	assert_true(probe.arrivals.is_empty())


func test_pointer_hook_keeps_only_the_captured_device_when_mouse_mode_changes() -> void:
	var probe: PointerProbe = PointerProbe.new()
	probe.accept_mouse = true
	probe.capture_mouse = true
	add_child_autofree(probe)
	var down: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ZERO)
	var up: InputEventMouseButton = _make_mouse_button_event(false, Vector2.ZERO)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	probe.handle_pointer_input(down)
	probe.accept_mouse = false
	probe.handle_pointer_input(down)
	probe.handle_pointer_input(_press_event(0))
	up.device = 1
	motion.device = 1
	probe.handle_pointer_input(up)
	probe.handle_pointer_input(motion)
	up.device = down.device
	up.button_index = MOUSE_BUTTON_RIGHT
	probe.handle_pointer_input(up)
	assert_eq(
		probe.arrivals,
		[&"InputEventMouseButton"]
	)
	motion.device = down.device
	up.button_index = down.button_index
	probe.handle_pointer_input(motion)
	probe.handle_pointer_input(up)
	probe.handle_pointer_input(motion)
	probe.handle_pointer_input(down)
	assert_eq(
		probe.arrivals,
		[
			&"InputEventMouseButton",
			&"InputEventMouseMotion",
			&"InputEventMouseButton",
		]
	)


func test_project_button_remounts_without_requiring_parent_callbacks_or_releasing_twice() -> void:
	InputMap.add_action(_TOUCH_BUTTON_ACTION)
	for forward: bool in [false, true]:
		for call_parent: bool in [false, true]:
			var button: ProjectButton = ProjectButton.new()
			button.action_name = _TOUCH_BUTTON_ACTION
			button.call_parent = call_parent
			var presses: Array[int] = []
			var _connected: int = button.button_pressed.connect(
				func() -> void:
					presses.append(button.visits)
			)
			for cycle: int in 3:
				add_child(button)
				button.set_process_input(not forward)
				var press: InputEventScreenTouch = _press_event(0)
				if forward:
					button.handle_pointer_input(press)
				else:
					get_viewport().push_input(press, true)
				assert_true(button.is_pressed())
				assert_true(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
				var count: int = button.releases
				remove_child(button)
				assert_eq(
					button.releases,
					count + 1
				)
				assert_false(button.is_pressed())
				assert_false(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
				assert_eq(
					presses.size(),
					cycle + 1
				)
			assert_eq(
				presses,
				[
					1,
					2,
					3,
				]
			)
			button.free()


func test_manual_pointer_input_obeys_ancestor_disable_and_tree_exit_during_release() -> void:
	InputMap.add_action(_TOUCH_BUTTON_ACTION)
	var parent: Node = Node.new()
	add_child_autofree(parent)
	var button: GFTouchButton = GFTouchButton.new()
	button.action_name = _TOUCH_BUTTON_ACTION
	parent.add_child(button)
	var touch: InputEventScreenTouch = _press_event(0, InputEvent.DEVICE_ID_EMULATION)
	var forward: Callable = button.handle_pointer_input.bind(touch, true)
	for interrupt: String in ["disable", "remove"]:
		button.set_process_input(false)
		forward.call()
		assert_true(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
		var _connected: int = button.button_released.connect(forward, CONNECT_ONE_SHOT)
		if interrupt == "disable":
			parent.process_mode = Node.PROCESS_MODE_DISABLED
		else:
			parent.remove_child(button)
		forward.call()
		assert_false(button.is_touch_active())
		assert_false(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
		if interrupt == "disable":
			parent.process_mode = Node.PROCESS_MODE_INHERIT
		else:
			parent.add_child(button)
	button.set_process_input(false)
	forward.call()
	assert_true(button.is_touch_active())
	button.release()


func test_manual_pointer_input_respects_pause_menu_authorization() -> void:
	var tree: SceneTree = get_tree()
	var previous: bool = tree.paused
	var stick: GFTouchJoystick = GFTouchJoystick.new()
	stick.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child_autofree(stick)
	stick.set_process_input(false)
	var down: InputEventScreenTouch = _press_event(0)
	tree.paused = false
	stick.handle_pointer_input(down)
	assert_true(stick.is_touch_active())
	tree.paused = true
	assert_false(stick.is_touch_active())
	stick.handle_pointer_input(down)
	assert_false(stick.is_touch_active())
	stick.process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	stick.handle_pointer_input(down)
	assert_true(stick.is_touch_active())
	tree.paused = false
	assert_false(stick.is_touch_active())
	stick.process_mode = Node.PROCESS_MODE_ALWAYS
	stick.handle_pointer_input(down)
	tree.paused = true
	assert_true(stick.is_touch_active())
	stick.release()
	tree.paused = previous


func test_manual_release_drops_an_unconfirmed_compatibility_press() -> void:
	for control: GFTouchControl2D in [GFTouchButton.new(), GFTouchJoystick.new()]:
		add_child_autofree(control)
		control.handle_pointer_input(_press_event(0, InputEvent.DEVICE_ID_EMULATION))
		assert_false(control.is_touch_active())
		control.release()
		control.handle_pointer_input(_make_mouse_button_event(true, Vector2.ZERO))
		assert_false(control.is_touch_active())


func test_explicit_emulation_stream_releases_before_an_independent_mouse_press() -> void:
	var button: GFTouchButton = GFTouchButton.new()
	add_child_autofree(button)
	for canceled: bool in [true, false]:
		button.accept_mouse_input = false
		var touch: InputEventScreenTouch = _press_event(0, InputEvent.DEVICE_ID_EMULATION)
		button.handle_pointer_input(touch, true)
		assert_true(button.is_pressed())
		touch.pressed = false
		touch.canceled = canceled
		button.handle_pointer_input(touch, true)
		button.accept_mouse_input = true
		button._input(_make_mouse_button_event(true, Vector2.ZERO))
		assert_true(button.is_pressed())
		button._input(_make_mouse_button_event(false, Vector2.ZERO))
		assert_false(button.is_pressed())


func test_mouse_as_touch_preserves_local_screen_and_pen_fields() -> void:
	var brush: PenStroke = PenStroke.new()
	add_child_autofree(brush)
	brush.set_process_input(false)
	var copy: InputEventScreenTouch = _make_touch_event(
		0,
		true,
		Vector2(20, 30)
	)
	copy.device = InputEvent.DEVICE_ID_EMULATION
	var press: InputEventMouseButton = _make_mouse_button_event(true, copy.position)
	copy.window_id = 12
	press.window_id = copy.window_id
	press.device = 4
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.window_id = press.window_id
	motion.device = press.device
	motion.position = Vector2(23, 35)
	motion.relative = Vector2(3, 5)
	motion.screen_relative = Vector2(12, 20)
	motion.velocity = Vector2(17, 21)
	motion.screen_velocity = Vector2(68, 84)
	motion.pressure = 0.625
	motion.tilt = Vector2(0.25, -0.5)
	motion.pen_inverted = true
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	brush.handle_pointer_input(copy)
	brush.handle_pointer_input(press)
	brush.handle_pointer_input(motion)
	press = press.duplicate()
	press.pressed = false
	brush.handle_pointer_input(press)
	assert_false(brush.is_touch_active())
	assert_eq(
		brush.stroke.size(),
		3
	)
	if brush.stroke.size() != 3:
		return
	for event: InputEvent in brush.stroke:
		assert_eq(event.device, InputEvent.DEVICE_ID_EMULATION)
		assert_eq(
			(event as InputEventFromWindow).window_id,
			press.window_id
		)
	var drag: InputEventScreenDrag = brush.stroke[1] as InputEventScreenDrag
	assert_not_null(drag)
	if drag != null:
		assert_eq(drag.position, motion.position)
		assert_eq(drag.relative, motion.relative)
		assert_eq(drag.screen_relative, motion.screen_relative)
		assert_eq(drag.velocity, motion.velocity)
		assert_eq(drag.screen_velocity, motion.screen_velocity)
		assert_eq(drag.pressure, motion.pressure)
		assert_eq(drag.tilt, motion.tilt)
		assert_eq(drag.pen_inverted, motion.pen_inverted)


func test_mode_change_keeps_emulated_touch_until_matching_release() -> void:
	InputMap.add_action(_TOUCH_BUTTON_ACTION)
	var button: GFTouchButton = GFTouchButton.new()
	button.action_name = _TOUCH_BUTTON_ACTION
	button.position = Vector2(100, 100)
	add_child_autofree(button)
	watch_signals(button)
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_touch_from_mouse = true
	for next_mode: bool in [true, false]:
		await _dispatch_pointer(_make_mouse_button_event(true, button.position))
		assert_true(button.is_touch_active() == next_mode)
		assert_true(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
		button.accept_mouse_input = next_mode
		assert_true(button.is_pressed())
		await _dispatch_pointer(_make_mouse_button_event(false, button.position))
		assert_false(button.is_pressed())
		assert_false(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
	assert_signal_emit_count(
		button,
		"button_released",
		2
	)
	Input.emulate_touch_from_mouse = old_touch
	button._input(_press_event(2))
	assert_false(button.is_pressed())
	button._input(
		_make_touch_event(
			2,
			true,
			button.position
		)
	)
	assert_true(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))
	button.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	assert_false(Input.is_action_pressed(_TOUCH_BUTTON_ACTION))


func _dispatch_pointer(event: InputEvent) -> void:
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await get_tree().process_frame


func test_dual_input_button_keeps_real_touch_device_and_real_mouse() -> void:
	var button: GFTouchButton = GFTouchButton.new()
	button.accept_mouse_input = true
	add_child_autofree(button)
	var original: bool = Input.is_emulating_mouse_from_touch()
	Input.emulate_mouse_from_touch = true
	var down: InputEventScreenTouch = _press_event(0, 1)
	Input.parse_input_event(down)
	Input.flush_buffered_events()
	await get_tree().process_frame
	assert_eq(
		button.get_active_touch_device(),
		1
	)
	assert_true(button.is_pressed())
	var other: InputEventScreenTouch = _press_event(0, 2)
	other.pressed = false
	Input.parse_input_event(other)
	Input.flush_buffered_events()
	await get_tree().process_frame
	assert_true(button.is_pressed())
	down.pressed = false
	Input.parse_input_event(down)
	Input.flush_buffered_events()
	await get_tree().process_frame
	assert_false(button.is_pressed())
	Input.emulate_mouse_from_touch = original
	button._input(_make_mouse_button_event(true, Vector2.ZERO))
	assert_true(button.is_pressed())
	assert_false(button.is_touch_active())
	button._input(_make_mouse_button_event(false, Vector2.ZERO))
	assert_false(button.is_pressed())


func test_overlapping_touch_buttons_real_input_path_has_single_owner() -> void:
	var first_button: GFTouchButton = GFTouchButton.new()
	var second_button: GFTouchButton = GFTouchButton.new()
	add_child_autofree(first_button)
	add_child_autofree(second_button)
	await get_tree().process_frame

	Input.parse_input_event(
		_make_touch_event(
			41,
			true,
			Vector2.ZERO
		)
	)
	await get_tree().process_frame

	var active_count: int = int(first_button.is_touch_active()) + int(second_button.is_touch_active())
	assert_eq(
		active_count,
		1,
		"真实 _input 路径中一个 touch 只能由一个重叠控件取得。"
	)
	var capturing_button: GFTouchButton = first_button if first_button.is_touch_active() else second_button
	var other_button: GFTouchButton = second_button if capturing_button == first_button else first_button
	assert_true(
		capturing_button.is_pressed(),
		"取得 touch 的控件必须进入 pressed。"
	)
	assert_false(
		other_button.is_pressed(),
		"Viewport handled 必须阻止另一个重叠控件重复取得 touch。"
	)

	Input.parse_input_event(
		_make_touch_event(
			41,
			false,
			Vector2.ZERO
		)
	)
	await get_tree().process_frame

	assert_false(
		capturing_button.is_touch_active(),
		"真实 release 必须清除 owner capture。"
	)
	assert_false(
		capturing_button.is_pressed(),
		"真实 release 必须清除 owner pressed。"
	)


func test_touch_joystick_preserves_analog_strength_after_deadzone() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	joystick.radius = 100.0
	joystick.deadzone = 0.2

	joystick._update_from_local_position(Vector2(10.0, 0.0))
	assert_eq(
		joystick.get_direction(),
		Vector2.ZERO,
		"死区内应输出零向量。"
	)

	joystick._update_from_local_position(Vector2(60.0, 0.0))
	assert_almost_eq(
		joystick.get_direction().x,
		0.5,
		0.001,
		"死区外应按剩余行程保留模拟强度。"
	)
	assert_almost_eq(
		joystick.get_direction().y,
		0.0,
		0.001,
		"水平输入不应产生垂直分量。"
	)


func test_touch_joystick_dpad_modes_quantize_direction() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	joystick.radius = 100.0
	joystick.deadzone = 0.1

	joystick.output_mode = GFTouchJoystick.OutputMode.DPAD_4
	joystick._update_from_local_position(Vector2(40.0, 80.0))
	assert_eq(
		joystick.get_direction(),
		Vector2(0.0, 1.0),
		"四方向模式应选择主轴方向。"
	)

	joystick.output_mode = GFTouchJoystick.OutputMode.DPAD_8
	joystick._update_from_local_position(Vector2(40.0, 80.0))
	assert_eq(
		joystick.get_direction(),
		Vector2(1.0, 1.0),
		"八方向模式应允许对角方向。"
	)


func test_touch_joystick_active_region_blocks_start_and_release_outside() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	joystick.radius = 100.0
	joystick.deadzone = 0.0
	joystick.use_active_region = true
	joystick.active_region = Rect2(
		Vector2(10.0, 10.0),
		Vector2(50.0, 50.0)
	)

	assert_false(
		joystick._can_begin_at(
			Vector2(0.0, 0.0),
			Vector2(5.0, 5.0)
		),
		"active region 外不应开始触控。"
	)
	assert_true(
		joystick._can_begin_at(
			Vector2(0.0, 0.0),
			Vector2(20.0, 20.0)
		),
		"active region 内应允许开始触控。"
	)

	joystick._begin_touch(
		_press_event(2),
		Vector2.ZERO,
		Vector2.ZERO
	)
	assert_eq(
		joystick.get_active_touch_index(),
		2,
		"测试应能建立触控状态。"
	)

	var drag: InputEventScreenDrag = InputEventScreenDrag.new()
	drag.index = 2
	drag.position = Vector2(90.0, 90.0)
	joystick._handle_drag(drag)

	assert_eq(
		joystick.get_active_touch_index(),
		-1,
		"拖出 active region 后应自动释放。"
	)


func test_touch_joystick_empty_active_region_rejects_and_warns_once() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	joystick.use_active_region = true
	joystick.active_region = Rect2()

	assert_false(
		joystick._can_begin_at(
			Vector2.ZERO,
			Vector2(10.0, 10.0)
		),
		"启用 active_region 但区域为空时应拒绝触摸起点。"
	)
	assert_push_warning("[GFTouchJoystick][touch_joystick.active_region_missing] use_active_region is enabled but active_region is empty; touch starts and dragging will be rejected.")

	assert_false(
		joystick._can_begin_at(
			Vector2.ZERO,
			Vector2(10.0, 10.0)
		),
		"空 active_region 后续仍应拒绝触摸起点。"
	)
	assert_push_warning_count(1, "空 active_region warning 应只发出一次，避免每帧刷屏。")


func test_touch_joystick_active_region_accepts_negative_size_rect_after_normalization() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	joystick.use_active_region = true
	joystick.active_region = Rect2(
		Vector2(60.0, 60.0),
		Vector2(-50.0, -50.0)
	)

	assert_true(
		joystick._can_begin_at(
			Vector2.ZERO,
			Vector2(20.0, 20.0)
		),
		"负尺寸 active_region 应先规范化再判断命中。"
	)


func test_touch_joystick_follow_mode_moves_origin_when_touch_exceeds_radius() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	joystick.radius = 50.0
	joystick.deadzone = 0.0
	joystick.position_mode = GFTouchJoystick.PositionMode.FOLLOW
	joystick.global_position = Vector2(10.0, 20.0)

	joystick._update_from_local_position(Vector2(80.0, 0.0))

	assert_almost_eq(
		joystick.global_position.x,
		40.0,
		0.001,
		"FOLLOW 模式应让摇杆中心跟随超出半径的触点。"
	)
	assert_almost_eq(
		joystick.global_position.y,
		20.0,
		0.001,
		"水平拖动不应移动垂直中心。"
	)
	assert_almost_eq(
		joystick.get_direction().x,
		1.0,
		0.001,
		"超出半径后手柄应保持满强度方向。"
	)
	assert_almost_eq(
		joystick.get_direction().y,
		0.0,
		0.001,
		"FOLLOW 模式不应改变输入方向。"
	)


func test_touch_button_releases_action_when_hidden() -> void:
	InputMap.add_action(_TOUCH_BUTTON_ACTION)
	var button: GFTouchButton = GFTouchButton.new()
	button.action_name = _TOUCH_BUTTON_ACTION
	add_child_autofree(button)
	watch_signals(button)

	button._handle_touch(
		_make_touch_event(
			1,
			true,
			Vector2.ZERO
		)
	)
	assert_true(
		Input.is_action_pressed(_TOUCH_BUTTON_ACTION),
		"触屏按钮按下后应桥接动作。"
	)

	button.visible = false
	button._notification(CanvasItem.NOTIFICATION_VISIBILITY_CHANGED)

	assert_false(
		button.is_pressed(),
		"隐藏按钮应释放内部按下状态。"
	)
	assert_false(
		Input.is_action_pressed(_TOUCH_BUTTON_ACTION),
		"隐藏按钮应释放桥接动作。"
	)
	assert_signal_emit_count(
		button,
		"button_released",
		1,
		"隐藏释放只应发出一次释放信号。"
	)


func test_touch_button_releases_action_when_process_mode_is_disabled() -> void:
	InputMap.add_action(_TOUCH_BUTTON_ACTION)
	var button: GFTouchButton = GFTouchButton.new()
	button.action_name = _TOUCH_BUTTON_ACTION
	add_child_autofree(button)

	button._handle_touch(
		_make_touch_event(
			1,
			true,
			Vector2.ZERO
		)
	)
	assert_true(
		Input.is_action_pressed(_TOUCH_BUTTON_ACTION),
		"测试前置 action 必须被按下。"
	)

	button.process_mode = Node.PROCESS_MODE_DISABLED

	assert_false(
		Input.is_action_pressed(_TOUCH_BUTTON_ACTION),
		"process mode 禁用前必须释放动作 lease。"
	)
	assert_false(
		button.is_pressed(),
		"process mode 禁用后按钮不得保留 pressed。"
	)
	assert_false(
		button.is_touch_active(),
		"process mode 禁用后不得保留 touch capture。"
	)


func test_touch_buttons_keep_shared_action_pressed_until_all_owners_release() -> void:
	InputMap.add_action(_TOUCH_SHARED_ACTION)
	var first_button: GFTouchButton = GFTouchButton.new()
	first_button.action_name = _TOUCH_SHARED_ACTION
	add_child_autofree(first_button)
	var second_button: GFTouchButton = GFTouchButton.new()
	second_button.action_name = _TOUCH_SHARED_ACTION
	add_child_autofree(second_button)

	first_button._handle_touch(
		_make_touch_event(
			1,
			true,
			Vector2.ZERO
		)
	)
	second_button._handle_touch(
		_make_touch_event(
			2,
			true,
			Vector2.ZERO
		)
	)
	assert_true(
		Input.is_action_pressed(_TOUCH_SHARED_ACTION),
		"任一触控 owner 按住时动作应保持按下。"
	)

	first_button._handle_touch(
		_make_touch_event(
			1,
			false,
			Vector2.ZERO
		)
	)
	assert_true(
		Input.is_action_pressed(_TOUCH_SHARED_ACTION),
		"仍有其他 owner 按住时动作不应被提前释放。"
	)

	second_button._handle_touch(
		_make_touch_event(
			2,
			false,
			Vector2.ZERO
		)
	)
	assert_false(
		Input.is_action_pressed(_TOUCH_SHARED_ACTION),
		"最后一个 owner 释放后动作才应释放。"
	)


func test_virtual_input_bridge_releases_actions_when_node_owner_exits_tree() -> void:
	InputMap.add_action(_TOUCH_LIFETIME_ACTION)
	var owner_node: Node = Node.new()
	add_child(owner_node)

	assert_true(
		GFVirtualInputBridge.press_action(
			_TOUCH_LIFETIME_ACTION,
			owner_node,
			&"primary"
		),
		"有效 Node owner 应能按下虚拟动作。"
	)
	assert_true(
		Input.is_action_pressed(_TOUCH_LIFETIME_ACTION),
		"owner 存活时动作应保持按下。"
	)

	owner_node.queue_free()
	await get_tree().process_frame

	assert_false(
		Input.is_action_pressed(_TOUCH_LIFETIME_ACTION),
		"Node owner 退出树时必须自动释放动作。"
	)


func test_touch_joystick_releases_action_when_hidden() -> void:
	InputMap.add_action(_TOUCH_JOYSTICK_RIGHT_ACTION)
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	joystick.radius = 100.0
	joystick.deadzone = 0.0
	joystick.action_right = _TOUCH_JOYSTICK_RIGHT_ACTION
	add_child_autofree(joystick)
	watch_signals(joystick)

	joystick._begin_touch(
		_press_event(1),
		Vector2.ZERO,
		Vector2.ZERO
	)
	joystick._update_from_local_position(Vector2(80.0, 0.0))
	assert_true(
		Input.is_action_pressed(_TOUCH_JOYSTICK_RIGHT_ACTION),
		"摇杆右向输入应桥接动作。"
	)

	joystick.visible = false
	joystick._notification(CanvasItem.NOTIFICATION_VISIBILITY_CHANGED)

	assert_eq(
		joystick.get_direction(),
		Vector2.ZERO,
		"隐藏摇杆应清空方向。"
	)
	assert_false(
		Input.is_action_pressed(_TOUCH_JOYSTICK_RIGHT_ACTION),
		"隐藏摇杆应释放桥接动作。"
	)
	assert_signal_emit_count(
		joystick,
		"joystick_released",
		1,
		"隐藏释放只应发出一次释放信号。"
	)


func test_touch_joystick_dpad_same_direction_does_not_repeat_action_or_signal() -> void:
	InputMap.add_action(_TOUCH_JOYSTICK_RIGHT_ACTION)
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	joystick.radius = 100.0
	joystick.deadzone = 0.0
	joystick.output_mode = GFTouchJoystick.OutputMode.DPAD_4
	joystick.action_right = _TOUCH_JOYSTICK_RIGHT_ACTION
	add_child_autofree(joystick)
	watch_signals(joystick)

	joystick._begin_touch(
		_press_event(1),
		Vector2.ZERO,
		Vector2.ZERO
	)
	joystick._update_from_local_position(Vector2(40.0, 0.0))
	joystick._update_from_local_position(Vector2(80.0, 0.0))

	assert_true(
		Input.is_action_pressed(_TOUCH_JOYSTICK_RIGHT_ACTION),
		"同方向 DPAD 拖动期间动作应保持按下。"
	)
	assert_signal_emit_count(
		joystick,
		"direction_changed",
		1,
		"DPAD 方向未变化时不应重复发方向信号。"
	)

	joystick.release()
	assert_false(
		Input.is_action_pressed(_TOUCH_JOYSTICK_RIGHT_ACTION),
		"释放摇杆后动作应释放。"
	)


func test_touch_joystick_relative_release_restores_pre_touch_position() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	joystick.position_mode = GFTouchJoystick.PositionMode.RELATIVE
	joystick.global_position = Vector2(20.0, 30.0)
	var rest_position: Vector2 = joystick.global_position

	joystick._begin_touch(
		_press_event(1),
		Vector2(100.0, 100.0),
		Vector2.ZERO
	)
	joystick.release()

	assert_eq(
		joystick.global_position,
		rest_position,
		"RELATIVE 模式释放后应回到触摸前中心。"
	)


func test_touch_joystick_release_is_idempotent() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	watch_signals(joystick)

	joystick.release()
	joystick.release()
	assert_signal_emit_count(
		joystick,
		"joystick_released",
		0,
		"未激活时重复释放不应发信号。"
	)

	joystick._begin_touch(
		_press_event(1),
		Vector2.ZERO,
		Vector2.ZERO
	)
	joystick.release()
	joystick.release()

	assert_signal_emit_count(
		joystick,
		"joystick_released",
		1,
		"活跃触点只应释放一次。"
	)


func test_touch_control_rejects_inactive_sentinel_capture() -> void:
	var button: GFTouchButton = GFTouchButton.new()
	add_child_autofree(button)

	button._handle_touch(
		_make_touch_event(
			-1,
			true,
			Vector2.ZERO
		)
	)

	assert_false(
		button.is_touch_active(),
		"inactive sentinel 不得成为 touch capture。"
	)
	assert_false(
		button.is_pressed(),
		"捕获失败时按钮不得继续进入 pressed。"
	)


func test_touch_button_disabling_mouse_input_keeps_current_press_until_matching_release() -> void:
	var button: GFTouchButton = GFTouchButton.new()
	button.accept_mouse_input = true
	add_child_autofree(button)
	watch_signals(button)
	var press: InputEventMouseButton = _make_mouse_button_event(true, Vector2.ZERO)
	var release_event: InputEventMouseButton = _make_mouse_button_event(false, Vector2.ZERO)

	button._input(press)
	assert_true(
		button.is_pressed(),
		"测试前置 mouse press 必须生效。"
	)

	button.accept_mouse_input = false
	release_event.device = press.device + 1
	button._input(release_event)
	assert_true(button.is_pressed())
	release_event.device = press.device
	button._input(release_event)

	assert_false(
		button.is_pressed(),
		"原设备的真实抬起应终结鼠标交互。"
	)
	assert_signal_emit_count(
		button,
		"button_released",
		1,
		"配置切换只能发布一次 release。"
	)


func test_touch_button_releases_begin_time_action_after_configuration_changes() -> void:
	InputMap.add_action(_TOUCH_BUTTON_ACTION)
	InputMap.add_action(_TOUCH_BUTTON_NEXT_ACTION)
	var button: GFTouchButton = GFTouchButton.new()
	button.action_name = _TOUCH_BUTTON_ACTION
	add_child_autofree(button)

	button._handle_touch(
		_make_touch_event(
			1,
			true,
			Vector2.ZERO
		)
	)
	assert_true(
		Input.is_action_pressed(_TOUCH_BUTTON_ACTION),
		"测试前置 action 必须被按下。"
	)

	button.action_name = _TOUCH_BUTTON_NEXT_ACTION
	button.release()

	assert_false(
		Input.is_action_pressed(_TOUCH_BUTTON_ACTION),
		"release 必须使用 begin-time action identity。"
	)
	assert_false(
		Input.is_action_pressed(_TOUCH_BUTTON_NEXT_ACTION),
		"新配置不得收到伪 release 或 press。"
	)

	button._handle_touch(
		_make_touch_event(
			2,
			true,
			Vector2.ZERO
		)
	)
	assert_true(
		Input.is_action_pressed(_TOUCH_BUTTON_NEXT_ACTION),
		"下一 gesture 必须采用更新后的 action。"
	)
	button.release()
	assert_false(
		Input.is_action_pressed(_TOUCH_BUTTON_NEXT_ACTION),
		"下一 gesture 的 action 也必须对称释放。"
	)


func test_synchronous_joypad_release_stops_superseded_direction_and_button_signals() -> void:
	var accumulated: bool = Input.use_accumulated_input
	Input.use_accumulated_input = false
	var sink: HideOnVirtualInput = HideOnVirtualInput.new()
	add_child_autofree(sink)
	var stick: GFTouchJoystick = GFTouchJoystick.new()
	stick.deadzone = 0.0
	stick.radius = 100.0
	stick.emit_joypad_motion = true
	stick.joypad_device_id = 8
	add_child_autofree(stick)
	var directions: Array[Vector2] = []
	var _direction: int = stick.direction_changed.connect(
		func(direction: Vector2) -> void:
			directions.append(direction)
	)
	var button: GFTouchButton = GFTouchButton.new()
	button.emit_joypad_button = true
	button.joypad_device_id = 8
	add_child_autofree(button)
	var signals: Array[String] = []
	var _pressed: int = button.button_pressed.connect(
		func() -> void:
			signals.append("pressed")
	)
	var _released: int = button.button_released.connect(
		func() -> void:
			signals.append("released")
	)
	await get_tree().process_frame
	sink.target = stick
	stick.handle_pointer_input(
		_make_touch_event(
			0,
			true,
			Vector2(40, 40)
		)
	)
	stick.handle_pointer_input(
		_make_touch_event(
			0,
			false,
			Vector2(40, 40)
		)
	)
	assert_false(stick.is_touch_active())
	assert_eq(
		stick.get_direction(),
		Vector2.ZERO
	)
	assert_eq(
		directions,
		[Vector2.ZERO]
	)
	assert_eq(
		Input.get_joy_axis(8, JOY_AXIS_LEFT_X),
		0.0
	)
	assert_eq(
		Input.get_joy_axis(8, JOY_AXIS_LEFT_Y),
		0.0
	)
	sink.target = button
	button.handle_pointer_input(
		_make_touch_event(
			1,
			true,
			Vector2.ZERO
		)
	)
	button.handle_pointer_input(
		_make_touch_event(
			1,
			false,
			Vector2.ZERO
		)
	)
	assert_false(button.is_pressed())
	assert_eq(
		signals,
		["pressed", "released"]
	)
	assert_false(Input.is_joy_button_pressed(8, JOY_BUTTON_A))
	Input.use_accumulated_input = accumulated


func test_touch_button_releases_begin_time_joypad_lane_after_configuration_changes() -> void:
	var recorder: JoypadEventRecorder = JoypadEventRecorder.new()
	add_child_autofree(recorder)
	var button: GFTouchButton = GFTouchButton.new()
	button.emit_joypad_button = true
	button.joypad_device_id = -20
	button.joy_button = JOY_BUTTON_A
	add_child_autofree(button)
	await get_tree().process_frame

	button._handle_touch(
		_make_touch_event(
			1,
			true,
			Vector2.ZERO
		)
	)
	button.emit_joypad_button = false
	button.joypad_device_id = -21
	button.joy_button = JOY_BUTTON_B
	button.release()
	await get_tree().process_frame

	var lane_events: Array[InputEventJoypadButton] = _get_joy_button_events(
		recorder.events,
		-20,
		JOY_BUTTON_A
	)
	assert_eq(
		lane_events.size(),
		2,
		"begin-time Joypad button lane 必须收到 press/release 一对事件。"
	)
	if lane_events.size() == 2:
		assert_true(
			lane_events[0].pressed,
			"首个 lane event 应为 press。"
		)
		assert_false(
			lane_events[1].pressed,
			"第二个 lane event 应为 release。"
		)
	assert_eq(
		_get_joy_button_events(
			recorder.events,
			-21,
			JOY_BUTTON_B
		).size(),
		0,
		"新 lane 不得收到伪 release。"
	)


func test_touch_joystick_releases_begin_time_actions_after_configuration_changes() -> void:
	InputMap.add_action(_TOUCH_JOYSTICK_RIGHT_ACTION)
	InputMap.add_action(_TOUCH_JOYSTICK_NEXT_ACTION)
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	joystick.radius = 100.0
	joystick.deadzone = 0.0
	joystick.action_right = _TOUCH_JOYSTICK_RIGHT_ACTION
	add_child_autofree(joystick)

	joystick._begin_touch(
		_press_event(1),
		Vector2.ZERO,
		Vector2.ZERO
	)
	joystick._update_from_local_position(Vector2(80.0, 0.0))
	assert_true(
		Input.is_action_pressed(_TOUCH_JOYSTICK_RIGHT_ACTION),
		"测试前置 action 必须被按下。"
	)

	joystick.action_right = _TOUCH_JOYSTICK_NEXT_ACTION
	joystick.release()

	assert_false(
		Input.is_action_pressed(_TOUCH_JOYSTICK_RIGHT_ACTION),
		"release 必须清理 begin-time joystick action。"
	)
	assert_false(
		Input.is_action_pressed(_TOUCH_JOYSTICK_NEXT_ACTION),
		"新 action 不得收到伪输出。"
	)

	joystick._begin_touch(
		_press_event(2),
		Vector2.ZERO,
		Vector2.ZERO
	)
	joystick._update_from_local_position(Vector2(80.0, 0.0))
	assert_true(
		Input.is_action_pressed(_TOUCH_JOYSTICK_NEXT_ACTION),
		"下一 gesture 必须采用更新后的 action。"
	)
	joystick.release()
	assert_false(
		Input.is_action_pressed(_TOUCH_JOYSTICK_NEXT_ACTION),
		"下一 gesture 的 action 也必须对称释放。"
	)


func test_touch_joystick_releases_begin_time_joypad_lanes_after_configuration_changes() -> void:
	var recorder: JoypadEventRecorder = JoypadEventRecorder.new()
	add_child_autofree(recorder)
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	joystick.radius = 100.0
	joystick.deadzone = 0.0
	joystick.emit_joypad_motion = true
	joystick.joypad_device_id = -30
	joystick.joy_axis_x = JOY_AXIS_LEFT_X
	joystick.joy_axis_y = JOY_AXIS_LEFT_Y
	add_child_autofree(joystick)
	await get_tree().process_frame

	joystick._begin_touch(
		_press_event(1),
		Vector2.ZERO,
		Vector2.ZERO
	)
	joystick._update_from_local_position(Vector2(80.0, 0.0))
	joystick.emit_joypad_motion = false
	joystick.joypad_device_id = -31
	joystick.joy_axis_x = JOY_AXIS_RIGHT_X
	joystick.joy_axis_y = JOY_AXIS_RIGHT_Y
	joystick.release()
	await get_tree().process_frame

	var x_events: Array[InputEventJoypadMotion] = _get_joy_axis_events(
		recorder.events,
		-30,
		JOY_AXIS_LEFT_X
	)
	var y_events: Array[InputEventJoypadMotion] = _get_joy_axis_events(
		recorder.events,
		-30,
		JOY_AXIS_LEFT_Y
	)
	assert_eq(
		x_events.size(),
		2,
		"begin-time X lane 必须收到 active/zero 一对事件。"
	)
	assert_eq(
		y_events.size(),
		2,
		"begin-time Y lane 必须收到 active/zero 一对事件。"
	)
	if x_events.size() == 2:
		assert_gt(
			absf(x_events[0].axis_value),
			0.0,
			"X lane 首事件应携带活动值。"
		)
		assert_eq(
			x_events[1].axis_value,
			0.0,
			"X lane 终态必须归零。"
		)
	if y_events.size() == 2:
		assert_eq(
			y_events[1].axis_value,
			0.0,
			"Y lane 终态必须归零。"
		)
	assert_eq(
		_get_joy_axis_events(
			recorder.events,
			-31,
			JOY_AXIS_RIGHT_X
		).size(),
		0,
		"新 X lane 不得收到伪归零。"
	)
	assert_eq(
		_get_joy_axis_events(
			recorder.events,
			-31,
			JOY_AXIS_RIGHT_Y
		).size(),
		0,
		"新 Y lane 不得收到伪归零。"
	)


func test_touch_joystick_release_uses_begin_time_relative_mode() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	joystick.position_mode = GFTouchJoystick.PositionMode.RELATIVE
	joystick.global_position = Vector2(20.0, 30.0)
	var rest_position: Vector2 = joystick.global_position

	joystick._begin_touch(
		_press_event(1),
		Vector2(100.0, 100.0),
		Vector2.ZERO
	)
	joystick.position_mode = GFTouchJoystick.PositionMode.FIXED
	joystick.release()

	assert_eq(
		joystick.global_position,
		rest_position,
		"RELATIVE acquire 必须按 begin-time mode 恢复位置。"
	)


func test_touch_joystick_release_does_not_apply_stale_rest_to_fixed_gesture() -> void:
	var joystick: GFTouchJoystick = GFTouchJoystick.new()
	add_child_autofree(joystick)
	await get_tree().process_frame
	joystick.global_position = Vector2(50.0, 60.0)
	joystick.position_mode = GFTouchJoystick.PositionMode.FIXED
	var fixed_position: Vector2 = joystick.global_position

	joystick._begin_touch(
		_press_event(1),
		Vector2(100.0, 100.0),
		Vector2.ZERO
	)
	joystick.position_mode = GFTouchJoystick.PositionMode.RELATIVE
	joystick.release()

	assert_eq(
		joystick.global_position,
		fixed_position,
		"FIXED acquire 不得因当前 mode 改变而恢复陈旧位置。"
	)


func _cleanup_actions() -> void:
	GFVirtualInputBridge.clear_all_actions()
	for action_id: StringName in [
		_TOUCH_BUTTON_ACTION,
		_TOUCH_BUTTON_NEXT_ACTION,
		_TOUCH_JOYSTICK_RIGHT_ACTION,
		_TOUCH_JOYSTICK_NEXT_ACTION,
		_TOUCH_SHARED_ACTION,
		_TOUCH_LIFETIME_ACTION,
	]:
		if InputMap.has_action(action_id):
			InputMap.erase_action(action_id)


func _make_touch_event(
	index: int,
	pressed: bool,
	position: Vector2
) -> InputEventScreenTouch:
	var event: InputEventScreenTouch = InputEventScreenTouch.new()
	event.index = index
	event.pressed = pressed
	event.position = position
	return event


func _make_mouse_button_event(pressed: bool, position: Vector2) -> InputEventMouseButton:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = position
	return event


func _get_joy_button_events(
	events: Array[InputEvent],
	device_id: int,
	button: JoyButton
) -> Array[InputEventJoypadButton]:
	var result: Array[InputEventJoypadButton] = []
	for event: InputEvent in events:
		if not event is InputEventJoypadButton:
			continue
		var joy_button: InputEventJoypadButton = event
		if joy_button.device == device_id and joy_button.button_index == button:
			result.append(joy_button)
	return result


func _get_joy_axis_events(
	events: Array[InputEvent],
	device_id: int,
	axis: JoyAxis
) -> Array[InputEventJoypadMotion]:
	var result: Array[InputEventJoypadMotion] = []
	for event: InputEvent in events:
		if not event is InputEventJoypadMotion:
			continue
		var joy_motion: InputEventJoypadMotion = event
		if joy_motion.device == device_id and joy_motion.axis == axis:
			result.append(joy_motion)
	return result


func _press_event(index: int, device: int = 0) -> InputEventScreenTouch:
	var event: InputEventScreenTouch = InputEventScreenTouch.new()
	event.pressed = true
	event.index = index
	event.device = device
	return event
