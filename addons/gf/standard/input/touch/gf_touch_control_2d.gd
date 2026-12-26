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

## 记录已命中控件的模拟副本，避免在底层重新触发业务操作。
## [br]
## @api private
var _echo: _POINTER_EVENTS.EchoCapture = _POINTER_EVENTS.EchoCapture.new()

## 从按下到释放期间由当前触点独占，释放后可重新捕获。
## [br]
## @api private
## [br]
var _touch_capture: _TOUCH_CAPTURE


# --- Godot 生命周期方法 ---

func _notification(what: int) -> void:
	if Engine.is_editor_hint():
		return
	if (
		what == Node.NOTIFICATION_DISABLED
		or what == NOTIFICATION_APPLICATION_FOCUS_OUT
		or what == NOTIFICATION_APPLICATION_PAUSED
	):
		_echo.reset()
		release()
	elif what == CanvasItem.NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		# 隐藏可结束业务动作，不能撤销本次输入先前作出的消费决定。
		release()


func _exit_tree() -> void:
	if Engine.is_editor_hint():
		return
	_echo.reset()
	release()


# --- 公共方法 ---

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

## 在业务处理前拦截本控件已接纳来源的模拟副本。命中后按当前捕获继续消费副本。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param event: 视口输入事件。
## [br]
## @param accepts_mouse: 本次交互是否直接接受鼠标。
## [br]
## @param hit: 接收屏幕坐标并判断当前能否开始交互的回调。
## [br]
## @return 当前事件属于已处理的副本或控件已隐藏时返回 true，调用方应结束处理。
func _route_pointer_echo(
	event: InputEvent,
	accepts_mouse: bool,
	hit: Callable
) -> bool:
	if not is_visible_in_tree():
		# 已消费的副本继续接收与之配对的原始事件，隐藏期间不做新的命中。
		if _echo.claims(event):
			_mark_input_as_handled()
		return true
	if _touch_matches(event):
		_echo.clear_pending()
		return false
	var echo: bool = _POINTER_EVENTS.is_pointer_echo(
		event,
		accepts_mouse,
		true
	)
	if _echo.claims(
		event,
		hit if echo else Callable()
	):
		_mark_input_as_handled()
		return true
	return echo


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
	_echo.capture_source(event)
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
	if _touch_capture == null:
		return false
	if event != null and not _touch_matches(event):
		return false
	_touch_capture = null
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
	var viewport: Viewport = get_viewport()
	if viewport != null:
		viewport.set_input_as_handled()
