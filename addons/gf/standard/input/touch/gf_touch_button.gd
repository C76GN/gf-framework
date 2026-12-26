@tool

## GFTouchButton: 通用触屏虚拟按钮节点。
##
## 可直接发送按下/释放信号，也可映射到 Godot InputMap 动作或虚拟手柄按钮事件。
## 每次 press 会冻结当时的 action 与虚拟 joypad lane；运行时配置修改从下一次 press 生效。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFTouchButton
extends GFTouchControl2D


# --- 信号 ---

## 按钮按下时发出。
## [br]
## @api public
signal button_pressed

## 按钮释放时发出。
## [br]
## @api public
signal button_released


# --- 常量 ---

## 输入事件提取辅助脚本。
## [br]
## @api private
## [br]
const _INPUT_EVENT_TOOLS = preload("res://addons/gf/standard/input/common/gf_input_event_tools.gd")

## 虚拟输入动作和手柄按钮桥接脚本。
## [br]
## @api private
## [br]
const _VIRTUAL_INPUT_BRIDGE = preload("res://addons/gf/standard/input/common/gf_virtual_input_bridge.gd")


# --- 导出变量 ---

@export_group("Shape")
## 按钮半径。
## [br]
## @api public
@export var radius: float = 48.0:
	set(value):
		radius = maxf(value, 1.0)
		queue_redraw()

## 按钮常态颜色。
## [br]
## @api public
## [br]
## @since 1.17.0
@export var color: Color = Color(
	1.0,
	1.0,
	1.0,
	0.3
):
	set(value):
		color = value
		queue_redraw()

## 按钮按下颜色。
## [br]
## @api public
## [br]
## @since 1.17.0
@export var pressed_color: Color = Color(
	1.0,
	1.0,
	1.0,
	0.65
):
	set(value):
		pressed_color = value
		queue_redraw()

@export_group("Input")
## 是否允许鼠标左键模拟触屏。默认关闭，避免触屏控件在桌面端隐式接管鼠标输入。
## 活动 mouse press 期间关闭该选项会先完成当前 press 的 release。
## [br]
## @api public
## [br]
## @since 11.0.0
@export var accept_mouse_input: bool = false:
	set(value):
		if accept_mouse_input == value:
			return
		if (
			accept_mouse_input
			and not value
			and _mouse_pressed_inside
		):
			release()
		accept_mouse_input = value

## 映射到 Godot InputMap 的动作名。为空则不映射。
## [br]
## @api public
@export var action_name: StringName = &""

@export_group("Joypad Event")
## 是否额外发送虚拟手柄按钮事件。
## [br]
## @api public
@export var emit_joypad_button: bool = false

## 虚拟手柄设备 ID。建议使用负数以避开真实手柄。
## [br]
## @api public
@export var joypad_device_id: int = -2

## 对应的手柄按钮。
## [br]
## @api public
@export var joy_button: JoyButton = JOY_BUTTON_A


# --- 私有变量 ---

## 当前鼠标指针是否在本按钮内按下并由此控件跟踪。
## [br]
## @api private
## [br]
var _mouse_pressed_inside: bool = false

## 当前按钮是否处于按下状态。
## [br]
## @api private
## [br]
var _pressed: bool = false

## 当前按压是否已冻结输出绑定配置。
## [br]
## @api private
## [br]
var _output_binding_active: bool = false

## 当前按压开始时冻结的 InputMap 动作名。
## [br]
## @api private
## [br]
var _active_action_name: StringName = &""

## 当前按压开始时冻结的虚拟手柄按钮事件开关。
## [br]
## @api private
## [br]
var _active_emit_joypad_button: bool = false

## 当前按压开始时冻结的虚拟手柄设备 ID。
## [br]
## @api private
## [br]
var _active_joypad_device_id: int = -2

## 当前按压开始时冻结的手柄按钮。
## [br]
## @api private
## [br]
var _active_joy_button: JoyButton = JOY_BUTTON_A


# --- Godot 生命周期方法 ---

func _input(event: InputEvent) -> void:
	if Engine.is_editor_hint():
		return
	if not is_visible_in_tree():
		release()
		return
	if _INPUT_EVENT_TOOLS.is_pointer_echo(
		event,
		accept_mouse_input,
		true
	):
		return

	var screen_touch: InputEventScreenTouch = _INPUT_EVENT_TOOLS.get_screen_touch_event(event)
	if screen_touch != null:
		_handle_touch(screen_touch)
		return

	var screen_drag: InputEventScreenDrag = _INPUT_EVENT_TOOLS.get_screen_drag_event(event)
	if screen_drag != null:
		_handle_drag(screen_drag)
		return

	var mouse_button: InputEventMouseButton = _INPUT_EVENT_TOOLS.get_mouse_button_event(event)
	if accept_mouse_input and mouse_button != null:
		_handle_mouse_button(mouse_button)
		return

	var mouse_motion: InputEventMouseMotion = _INPUT_EVENT_TOOLS.get_mouse_motion_event(event)
	if accept_mouse_input and mouse_motion != null:
		_handle_mouse_motion(mouse_motion)


func _draw() -> void:
	draw_circle(
		Vector2.ZERO,
		radius,
		pressed_color if _pressed else color,
		true,
		-1.0,
		true
	)
	draw_circle(
		Vector2.ZERO,
		radius,
		Color(
			color,
			minf(
				color.a + 0.25,
				1.0
			)
		),
		false,
		2.0,
		true
	)


# --- 公共方法 ---

## 检查按钮是否处于按下状态。
## [br]
## @api public
## [br]
## @return 是否按下。
func is_pressed() -> bool:
	return _pressed


## 手动释放按钮。
## [br]
## @api public
func release() -> void:
	var _released_touch: bool = _release_touch_capture()
	_mouse_pressed_inside = false
	_set_pressed(false)


# --- 私有/辅助方法 ---

## 在触点按下命中圆形区域时获取该触点并按下；匹配触点抬起时释放并标记输入已处理。
## [br]
## @api private
## [br]
func _handle_touch(event: InputEventScreenTouch) -> void:
	if event.is_canceled():
		if _touch_matches(event):
			release()
			_mark_input_as_handled()
		return
	if event.pressed and event.long_press:
		return
	var local_pos: Vector2 = to_local(_screen_to_global_position(event.position))
	if event.pressed:
		if not _mouse_pressed_inside and local_pos.length() <= radius:
			if _try_capture_touch(event):
				_set_pressed(true)
				_mark_input_as_handled()
	elif _touch_matches(event):
		release()
		_mark_input_as_handled()


## 只跟踪已捕获触点的拖动；触点离开半径时释放，跟踪中的拖动会标记为已处理。
## [br]
## @api private
## [br]
func _handle_drag(event: InputEventScreenDrag) -> void:
	if not _touch_matches(event):
		return

	var local_pos: Vector2 = to_local(_screen_to_global_position(event.position))
	if local_pos.length() > radius:
		release()
	_mark_input_as_handled()


## 处理左键鼠标模拟：按下时判断命中区域并开始跟踪，跟踪中的释放完成按钮释放。
## [br]
## @api private
## [br]
func _handle_mouse_button(event: InputEventMouseButton) -> void:
	if is_touch_active() or event.button_index != MOUSE_BUTTON_LEFT:
		return

	var local_pos: Vector2 = to_local(_screen_to_global_position(event.position))
	if event.pressed:
		_mouse_pressed_inside = local_pos.length() <= radius
		if _mouse_pressed_inside:
			_set_pressed(true)
			_mark_input_as_handled()
	else:
		if _mouse_pressed_inside:
			release()
			_mark_input_as_handled()


## 只跟踪本按钮内开始的鼠标按压；指针移出半径后释放并标记输入已处理。
## [br]
## @api private
## [br]
func _handle_mouse_motion(event: InputEventMouseMotion) -> void:
	if not _mouse_pressed_inside:
		return

	var local_pos: Vector2 = to_local(_screen_to_global_position(event.position))
	if local_pos.length() > radius:
		release()
	_mark_input_as_handled()


## 忽略重复状态；按下时冻结输出配置，再应用动作和手柄事件、发信号并请求重绘。
## [br]
## @api private
## [br]
func _set_pressed(next_pressed: bool) -> void:
	if _pressed == next_pressed:
		return

	if next_pressed:
		_capture_output_binding()
	_pressed = next_pressed
	_apply_input_action(next_pressed)
	_emit_joypad_button(next_pressed)
	if not next_pressed:
		_clear_output_binding()
	if next_pressed:
		button_pressed.emit()
	else:
		button_released.emit()
	queue_redraw()


## 根据本次按压冻结的动作名（若尚未冻结则用当前配置）经虚拟输入桥接按下或释放动作。
## [br]
## @api private
## [br]
func _apply_input_action(pressed: bool) -> void:
	var bound_action_name: StringName = _active_action_name if _output_binding_active else action_name
	if bound_action_name == &"":
		return
	if pressed:
		var _pressed_action: bool = _VIRTUAL_INPUT_BRIDGE.press_action(
			bound_action_name,
			self,
			bound_action_name
		)
	else:
		var _released_action: bool = _VIRTUAL_INPUT_BRIDGE.release_action(
			bound_action_name,
			self,
			bound_action_name
		)


## 根据当前按压冻结的开关、设备 ID 和按钮（尚未冻结时使用当前配置）发送手柄按钮事件。
## [br]
## @api private
## [br]
func _emit_joypad_button(pressed: bool) -> void:
	var should_emit: bool = (_active_emit_joypad_button if _output_binding_active else emit_joypad_button)
	if not should_emit:
		return

	var device_id: int = _active_joypad_device_id if _output_binding_active else joypad_device_id
	var button: JoyButton = _active_joy_button if _output_binding_active else joy_button
	_VIRTUAL_INPUT_BRIDGE.emit_joypad_button(
		device_id,
		button,
		pressed
	)


## 在按压开始时复制动作映射和虚拟手柄输出设置，保证释放与本次按压配置配对。
## [br]
## @api private
## [br]
func _capture_output_binding() -> void:
	_output_binding_active = true
	_active_action_name = action_name
	_active_emit_joypad_button = emit_joypad_button
	_active_joypad_device_id = joypad_device_id
	_active_joy_button = joy_button


## 清除当前按压冻结的输出绑定并恢复内部字段的默认值。
## [br]
## @api private
## [br]
func _clear_output_binding() -> void:
	_output_binding_active = false
	_active_action_name = &""
	_active_emit_joypad_button = false
	_active_joypad_device_id = -2
	_active_joy_button = JOY_BUTTON_A
