# 每次真实按下创建一份捕获。只记录来源身份和数值，事件仍归调用方所有。
extends RefCounted


# --- 私有变量 ---

## 按下时的设备。
## [br]
## @api private
var _device: int

## 设备内触点编号。
## [br]
## @api private
var _index: int

## 识别重发时使用按下事件所在的坐标系。
## [br]
## @api private
var _screen_space: bool

## 原始按下位置。
## [br]
## @api private
var _origin: Vector2

## 最后一次真实移动是否偏离起点。
## [br]
## @api private
var _away: bool = false

## 只有重发和释放之间没有真实移动时才允许校正终点。
## [br]
## @api private
var _replayed: bool = false


# --- 内建方法 ---

## 捕获设备、编号和变换前的起点。
## [br]
## @api private
func _init(event: InputEventScreenTouch, screen: InputEventScreenTouch = null) -> void:
	_device = event.device
	_index = event.index
	_screen_space = screen != null
	_origin = event.position if screen == null else screen.position


# --- 框架内部方法 ---

## 获取捕获的设备编号。
## [br]
## @api framework_internal
## [br]
## @return 原始设备编号，包含模拟设备。
func get_device() -> int:
	return _device


## 获取设备内的触点编号。
## [br]
## @api framework_internal
## [br]
## @return 捕获的触点编号。
func get_index() -> int:
	return _index


## 触摸和拖动事件共用同一套身份判定。
## [br]
## @api framework_internal
## [br]
## @param event: 触摸或拖动事件。
## [br]
## @return 设备和编号都匹配时返回 true。
func owns(event: InputEvent) -> bool:
	if event == null or _device != event.device:
		return false
	if event is InputEventScreenTouch:
		var touch: InputEventScreenTouch = event
		return _index == touch.index
	if event is InputEventScreenDrag:
		var motion: InputEventScreenDrag = event
		return _index == motion.index
	return false


## 真实移动使上次重发失效。混用坐标入口时不据此推断重发。
## [br]
## @api framework_internal
## [br]
## @param event: 当前拖动事件。
## [br]
## @param screen: 经画布转换前的同一事件。
## [br]
## @param located: 这次移动是否有可用于更新预览的局部坐标。
func drag(
	event: InputEventScreenDrag,
	screen: InputEventScreenDrag = null,
	located: bool = true
) -> void:
	# 只有实际定位过的移动能为下一次起点重发提供依据。
	_replayed = false
	if not located:
		_away = false
		return
	var position: Vector2 = event.position if screen == null else screen.position
	_away = _screen_space == (screen != null) and position != _origin


## 记录长按通知是否重复了已经离开的原始起点。
## [br]
## @api framework_internal
## [br]
## @param event: 当前长按事件。
## [br]
## @param screen: 经画布转换前的同一事件。
func long_press(event: InputEventScreenTouch, screen: InputEventScreenTouch = null) -> void:
	_replayed = _away and _at_origin(event, screen)


## 判断释放是否仅重发已离开的旧起点。调用方可以直接沿用最后的业务预览。
## [br]
## @api framework_internal
## [br]
## @param event: 释放事件。
## [br]
## @param screen: 可选的变换前事件。
## [br]
## @return 没有提供新终点的长按重发返回 true。
func is_replayed_release(event: InputEventScreenTouch, screen: InputEventScreenTouch = null) -> bool:
	return (
		_replayed
		and owns(event)
		and event.long_press
		and not event.pressed
		and not event.is_canceled()
		and _at_origin(event, screen)
	)


## 旧起点被再次重发时保留上次有效的局部位置，其他释放使用本次的局部位置。
## [br]
## @api framework_internal
## [br]
## @param event: 当前释放事件。
## [br]
## @param last: 最后一次真实移动产生的局部位置。
## [br]
## @param screen: 经画布转换前的同一事件。
## [br]
## @return: 当前交互坐标系中的终点。
func release_position(
	event: InputEventScreenTouch,
	last: Vector2,
	screen: InputEventScreenTouch = null
) -> Vector2:
	if is_replayed_release(event, screen):
		return last
	return event.position


# --- 私有方法 ---

## 仅在同一坐标系中判断重发，避免画布平移或缩放改变识别结果。
## [br]
## @api private
func _at_origin(event: InputEventScreenTouch, screen: InputEventScreenTouch) -> bool:
	if _screen_space != (screen != null):
		return false
	return (event.position if screen == null else screen.position) == _origin
