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

## 直接接纳的鼠标按下也由底座记住设备和按键，输入模式变化后继续匹配。
## [br]
## @api private
var _mouse_capture: _POINTER_EVENTS.MouseCapture

## 从按下到释放期间由当前触点独占，释放后可重新捕获。
## [br]
## @api private
## [br]
var _touch_capture: _TOUCH_CAPTURE

## 退出树时的释放回调仍可能满足可见和可处理条件，直到下次入树都不再接纳。
## [br]
## @api private
var _pointer_attached: bool = false

## 每层同步分派仅记录自身是否接纳了事件。隐藏或释放捕获不会撤回已经作出的消费决定。
## [br]
## @api private
var _dispatch_handled: bool = false


# --- Godot 生命周期方法 ---

func _enter_tree() -> void:
	_set_pointer_attached(true)


func _exit_tree() -> void:
	_set_pointer_attached(false)


func _notification(what: int) -> void:
	if Engine.is_editor_hint():
		return
	match what:
		NOTIFICATION_ENTER_TREE:
			_set_pointer_attached(true)
		NOTIFICATION_EXIT_TREE:
			_set_pointer_attached(false)
		NOTIFICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			_stream.reset()
			release()
		NOTIFICATION_VISIBILITY_CHANGED:
			if not is_visible_in_tree():
				_stream.reset()
				release()


func _input(event: InputEvent) -> void:
	handle_pointer_input(event)


# --- 公共方法 ---

## 将视口指针分派到触控控件，手动与自动入口都要求控件可见且 can_process()。
## 手动转发可关闭自动输入。暂停菜单应显式配置允许暂停期间运行的 process_mode。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param event: 视口坐标输入事件。
## [br]
## @param emulated_only: 仅转发模拟指针时整段传 true。
func handle_pointer_input(event: InputEvent, emulated_only: bool = false) -> void:
	if not _can_receive_pointer():
		return
	var mouse: bool = event is InputEventMouse
	if (
		not mouse
		and not event is InputEventScreenTouch
		and not event is InputEventScreenDrag
	):
		return
	# 路由器负责配对与选路，接纳范围由控件决定。原始左键可以经配对转为触摸。
	var accepts_mouse: bool = false
	if (
		mouse
		and _mouse_capture == null
		and _touch_mouse == null
		and _touch_capture == null
	):
		accepts_mouse = _accepts_mouse_input()
		if not _can_receive_pointer():
			return
	var route: int = _stream.route(
		event,
		accepts_mouse,
		true,
		emulated_only
	)
	if route == _POINTER_EVENTS.PointerStream.Route.SKIP:
		return
	var captured: _POINTER_EVENTS.MouseCapture = _touch_mouse if _touch_mouse != null else _mouse_capture
	if captured != null:
		if event is InputEventMouseButton and event.is_pressed():
			return
		if captured.owns(event):
			_dispatch_pointer_input(_mouse_as_touch(event) if _touch_mouse != null else event)
		return
	if _touch_capture != null:
		if _touch_matches(event):
			_dispatch_pointer_input(event)
		return
	if route == _POINTER_EVENTS.PointerStream.Route.MOUSE_AS_TOUCH:
		_touch_mouse = _POINTER_EVENTS.MouseCapture.new(event as InputEventMouseButton)
		_dispatch_pointer_input(_mouse_as_touch(event))
		if not is_touch_active():
			_touch_mouse = null
		return
	if not mouse or accepts_mouse:
		_dispatch_pointer_input(event)


## 手动释放触屏控件。
## [br]
## 子类在重写时调用 super.release() 清除触摸和鼠标捕获，并清理自己的输出。
## [br]
## @api public
## [br]
## @since 8.0.0
func release() -> void:
	_mouse_capture = null
	_stop_projection_watch()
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

## 是否直接接纳新的鼠标输入。已捕获的移动与释放继续由原设备完成。默认仅接纳触摸。
## [br]
## @api protected
## [br]
## @since unreleased
func _accepts_mouse_input() -> bool:
	return false


## 处理接纳的触摸或鼠标事件。捕获后只接收匹配的后续事件。子类按视口坐标判断命中和消费。
## 键盘、动作和手柄事件请在独立的输入回调中处理。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param _event: 原始指针或已按本控件策略转换的触摸事件。
func _handle_pointer_input(_event: InputEvent) -> void:
	pass


## 在 _handle_pointer_input 中命中鼠标按下后捕获该设备与按键，结束时调用 release()。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param event: 本次接纳的鼠标按下事件。
## [br]
## @return 新建捕获时返回 true。
func _try_capture_mouse(event: InputEventMouseButton) -> bool:
	if (
		event == null
		or not event.pressed
		or event.is_canceled()
		or _mouse_capture != null
		or _touch_capture != null
		or _touch_mouse != null
		or not _can_receive_pointer()
	):
		return false
	_mouse_capture = _POINTER_EVENTS.MouseCapture.new(event)
	_watch_projection()
	return true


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
		or _mouse_capture != null
		or not _can_receive_pointer()
		or event.index < 0
		or not event.pressed
		or event.long_press
		or event.is_canceled()
	):
		return false
	_touch_capture = _TOUCH_CAPTURE.new(event)
	_watch_projection()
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
	_stop_projection_watch()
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


## 将屏幕位置经控件所属画布层的逆变换换算到画布坐标；无 Viewport 时原样返回。
## [br]
## @api protected
## [br]
## @since 12.0.0
## [br]
## @param screen_position: 输入事件在 Viewport 中的屏幕坐标。
## [br]
## @return 当前画布坐标。变换失效时返回 Vector2.INF，尚未入树时返回原坐标。
## [br]
func _screen_to_global_position(screen_position: Vector2) -> Vector2:
	if not is_inside_tree():
		return screen_position
	var canvas: Transform2D = get_canvas_transform()
	if not _can_invert(canvas):
		return Vector2.INF
	return canvas.affine_inverse() * screen_position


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

## 退出虚方法先于 tree_exiting 信号。未调用父方法的子类也收到节点通知，同一轮只释放一次。
## [br]
## @api private
func _set_pointer_attached(attached: bool) -> void:
	if _pointer_attached == attached or Engine.is_editor_hint():
		return
	_pointer_attached = attached
	if not attached:
		_stream.reset()
		release()


## 自动输入开关不参与判定，常驻路由器可在关闭自动分派时转发。
## [br]
## @api private
func _can_receive_pointer() -> bool:
	return (
		_pointer_attached
		and not Engine.is_editor_hint()
		and is_visible_in_tree()
		and can_process()
	)


## 检查真实可逆性，允许极小但可逆的布局缩放。
## [br]
## @api private
func _can_invert(transform_value: Transform2D) -> bool:
	var determinant: float = transform_value.determinant()
	return (
		transform_value.is_finite()
		and is_finite(determinant)
		and determinant != 0.0
	)


## 视口到画布、画布到控件都必须可定位。先校验再求逆，避免把退化变换当命中。
## [br]
## @api private
func _can_locate(point: Vector2) -> bool:
	var local_to_canvas: Transform2D = get_global_transform()
	if not point.is_finite() or not _can_invert(local_to_canvas):
		return false
	var projected: Vector2 = _screen_to_global_position(point)
	return projected.is_finite() and (local_to_canvas.affine_inverse() * projected).is_finite()


## 静止手指也可能跨越 HUD 动画。只在有捕获时监听，不改变子类的处理开关。
## [br]
## @api private
func _watch_projection() -> void:
	var tree: SceneTree = get_tree()
	if not tree.process_frame.is_connected(_check_projection):
		var _connected: int = tree.process_frame.connect(_check_projection)


## 结束捕获后停止逐帧检查。
## [br]
## @api private
func _stop_projection_watch() -> void:
	if is_inside_tree() and get_tree().process_frame.is_connected(_check_projection):
		get_tree().process_frame.disconnect(_check_projection)


## 即使没有新的指针事件，布局失效也要结束持续输出。
## [br]
## @api private
func _check_projection() -> void:
	if is_inside_tree() and not _can_locate(Vector2.ZERO):
		release()


## 结束事件已由路由器校验身份，不依赖最后坐标。未命中的初次按下不消费。
## [br]
## @api private
func _needs_valid_position(event: InputEvent) -> bool:
	if event is InputEventScreenTouch or event is InputEventMouseButton:
		return event.is_pressed() and not event.is_canceled()
	return true


## 虚拟手柄或业务回调可同步分派另一事件，重置 Viewport 的 handled 标记。
## 退出本层时将消费决定交还原视口，即使控件已离树或更换了视口。
## [br]
## @api private
func _dispatch_pointer_input(event: InputEvent) -> void:
	var viewport: Viewport = get_viewport()
	var outer_handled: bool = _dispatch_handled
	_dispatch_handled = false
	var point: Vector2 = GFVariantData.to_vector2(
		event.get(&"position"),
		Vector2.INF
	)
	if _needs_valid_position(event) and not _can_locate(point):
		if _touch_capture != null or _mouse_capture != null:
			_mark_input_as_handled()
			release()
	else:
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
		drag.window_id = motion.window_id
		drag.position = motion.position
		drag.relative = motion.relative
		drag.velocity = motion.velocity
		drag.screen_relative = motion.screen_relative
		drag.screen_velocity = motion.screen_velocity
		drag.pressure = motion.pressure
		drag.tilt = motion.tilt
		drag.pen_inverted = motion.pen_inverted
		return drag
	var button: InputEventMouseButton = event
	var touch: InputEventScreenTouch = InputEventScreenTouch.new()
	touch.device = InputEvent.DEVICE_ID_EMULATION
	touch.window_id = button.window_id
	touch.position = button.position
	touch.pressed = button.pressed
	touch.canceled = button.is_canceled()
	touch.double_tap = button.double_click
	return touch
