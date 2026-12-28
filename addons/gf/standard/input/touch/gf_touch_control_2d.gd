@tool

## GFTouchControl2D: 触屏 Node2D 控件共享底座。
##
## 提供触点捕获、隐藏/离树/process mode 禁用释放、屏幕坐标到画布坐标转换和输入 handled 标记。
## 具体按钮、摇杆、滑条或项目自定义触屏控件仍负责自己的形状、输出和业务无关配置。
## 直接调用 set_process_input(false) 不会产生可拦截的 Node 禁用通知；调用方必须先 release()。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 8.0.0
class_name GFTouchControl2D
extends Node2D


# --- 常量 ---

## 指针工具与触控控件共用的设备触点身份。
## [br]
## @api private
const _TOUCH_CAPTURE = preload("res://addons/gf/standard/input/common/gf_touch_capture.gd")

## 判别并跟踪同一操作的模拟事件。
## [br]
## @api private
const _POINTER_EVENTS = preload("res://addons/gf/standard/input/common/gf_input_event_tools.gd")


# --- 私有变量 ---

## 完整流以原始指针接纳交互。
## [br]
## @api private
var _stream: _POINTER_EVENTS.PointerStream = _POINTER_EVENTS.PointerStream.new()

## 仅触摸模式从原始鼠标接纳左键后，保留物理设备直至释放。
## [br]
## @api private
var _touch_mouse: _POINTER_EVENTS.MouseCapture

## 从按下到释放期间由当前触点独占，释放后可重新捕获。
## [br]
## @api private
## [br]
var _touch_capture: _TOUCH_CAPTURE

## 每层同步分派仅记录自身是否接纳了事件。隐藏或释放捕获不会撤回已经作出的消费决定。
## [br]
## @api private
var _dispatch_handled: bool = false


# --- Godot 生命周期方法 ---

func _notification(what: int) -> void:
	if Engine.is_editor_hint():
		return
	if (
		what == Node.NOTIFICATION_DISABLED
		or what == NOTIFICATION_APPLICATION_FOCUS_OUT
		or what == NOTIFICATION_APPLICATION_PAUSED
	):
		_stream.reset()
		release()
	elif what == CanvasItem.NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		_stream.reset()
		release()


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	_stream.reset()
	release()


func _input(event: InputEvent) -> void:
	handle_pointer_input(event)


# --- 公共方法 ---

## 将视口输入分派到触控控件。自动分派时无需手动调用。只转发模拟事件时须禁用重复分派。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param event: 视口坐标输入事件。
## [br]
## @param emulated_only: 仅转发模拟指针时整段传 true。
func handle_pointer_input(event: InputEvent, emulated_only: bool = false) -> void:
	if Engine.is_editor_hint() or not is_visible_in_tree():
		return
	var route: int = _stream.route(
		event,
		_accepts_mouse_input(),
		true,
		emulated_only
	)
	if route == _POINTER_EVENTS.PointerStream.Route.SKIP:
		return
	if _touch_mouse != null:
		if _touch_mouse.owns(event):
			_dispatch_pointer_input(_mouse_as_touch(event))
		return
	if route == _POINTER_EVENTS.PointerStream.Route.MOUSE_AS_TOUCH:
		if is_touch_active():
			return
		_touch_mouse = _POINTER_EVENTS.MouseCapture.new(event as InputEventMouseButton)
		_dispatch_pointer_input(_mouse_as_touch(event))
		if not is_touch_active():
			_touch_mouse = null
		return
	_dispatch_pointer_input(event)


## 手动释放触屏控件。
## [br]
## 子类应重写该方法并清理自己的输出状态；底座默认只释放触点捕获。
## [br]
## @api public
## [br]
## @since 8.0.0
func release() -> void:
	var _released_touch: bool = _release_touch_capture()


## 检查当前是否捕获了触点。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return 有活动触点捕获时返回 true。
func is_touch_active() -> bool:
	return _touch_capture != null


## 获取当前活动触点 index。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return 当前活动触点 index；没有捕获时返回 -1。
func get_active_touch_index() -> int:
	return _touch_capture.get_index() if _touch_capture != null else -1


## 获取捕获的输入设备。模拟触摸可使用负编号，是否捕获请查询 is_touch_active()。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 已捕获的设备编号，空闲时返回 -1。
func get_active_touch_device() -> int:
	return _touch_capture.get_device() if _touch_capture != null else -1


# --- 可重写钩子 / 虚方法 ---

## 是否直接处理鼠标输入。默认只通过触摸语义处理附带模拟触摸的原始左键。
## [br]
## @api protected
## [br]
## @since unreleased
func _accepts_mouse_input() -> bool:
	return false


## 处理已分派的指针事件。子类在这里判断命中和消费，直接使用视口坐标。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param _event: 原始指针或已按本控件策略转换的触摸事件。
func _handle_pointer_input(_event: InputEvent) -> void:
	pass


## 只接受新的触摸按下。长按通知、取消和已持有捕获时的按下都不会重新捕获。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param event: 触摸按下事件，设备编号和触点编号共同标识本次捕获。
## [br]
## @return 新建捕获时返回 true。
func _try_capture_touch(event: InputEventScreenTouch) -> bool:
	if (
		event == null
		or _touch_capture != null
		or event.index < 0
		or not event.pressed
		or event.long_press
		or event.is_canceled()
	):
		return false
	_touch_capture = _TOUCH_CAPTURE.new(event)
	return true


## 释放匹配的设备触点。仅主动结束交互或生命周期清理时省略事件。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param event: 当前触摸或拖动事件。
## [br]
## @return 实际解除捕获时返回 true。
func _release_touch_capture(event: InputEvent = null) -> bool:
	if event == null:
		_stream.reset()
		_touch_mouse = null
	if _touch_capture == null:
		return false
	if event != null and not _touch_matches(event):
		return false
	_touch_capture = null
	_touch_mouse = null
	return true


## 触摸事件和拖动事件必须来自捕获的设备和触点。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param event: 当前触摸或拖动事件。
## [br]
## @return 同一设备的同一触点持有捕获时返回 true。
func _touch_matches(event: InputEvent) -> bool:
	return _touch_capture != null and _touch_capture.owns(event)


## 将屏幕位置经当前 Viewport 的 canvas 逆变换换算到画布坐标；无 Viewport 时原样返回。
## [br]
## @api protected
## [br]
## @since 12.0.0
## [br]
## @param screen_position: 输入事件在 Viewport 中的屏幕坐标。
## [br]
## @return 当前画布坐标；尚未取得 Viewport 时返回原坐标。
## [br]
func _screen_to_global_position(screen_position: Vector2) -> Vector2:
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return screen_position
	return viewport.get_canvas_transform().affine_inverse() * screen_position


## 若存在当前 Viewport，将本次输入标记为已处理。
## [br]
## @api protected
## [br]
## @since 12.0.0
## [br]
func _mark_input_as_handled() -> void:
	_dispatch_handled = true
	var viewport: Viewport = get_viewport()
	if viewport != null:
		viewport.set_input_as_handled()


# --- 私有/辅助方法 ---

## 虚拟手柄或业务回调可同步分派另一事件，重置 Viewport 的 handled 标记。
## 退出本层时将消费决定交还原视口，即使控件已离树或更换了视口。
## [br]
## @api private
func _dispatch_pointer_input(event: InputEvent) -> void:
	var viewport: Viewport = get_viewport()
	var outer_handled: bool = _dispatch_handled
	_dispatch_handled = false
	_handle_pointer_input(event)
	if _dispatch_handled and is_instance_valid(viewport):
		viewport.set_input_as_handled()
	_dispatch_handled = outer_handled


## 用原始鼠标的位置和取消状态驱动触摸控件。物理设备由 _touch_mouse 校验。
## [br]
## @api private
func _mouse_as_touch(event: InputEvent) -> InputEvent:
	if event is InputEventMouseMotion:
		var motion: InputEventMouseMotion = event
		var drag: InputEventScreenDrag = InputEventScreenDrag.new()
		drag.device = InputEvent.DEVICE_ID_EMULATION
		drag.position = motion.position
		drag.relative = motion.relative
		drag.velocity = motion.velocity
		return drag
	var button: InputEventMouseButton = event
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.device = InputEvent.DEVICE_ID_EMULATION
	touch.position = button.position
	touch.pressed = button.pressed
	touch.canceled = button.is_canceled()
	touch.double_tap = button.double_click
	return touch
