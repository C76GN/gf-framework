## GFPointerGestureUtility: 通用指针手势摘要工具。
##
## 把鼠标、触摸和系统手势事件归一为平移、缩放和旋转摘要。
## 工具只输出数据，不控制 Camera、Control、Node2D 或项目业务对象。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 7.0.0
class_name GFPointerGestureUtility
extends GFUtility


# --- 信号 ---

## 手势摘要更新时发出。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param snapshot: 手势摘要字典。
## [br]
## @param event: 原始输入事件。
## [br]
## @schema snapshot: Dictionary with active, source, pointer_count, pointer_ids, center, previous_center, pan_delta, scale, rotation_delta, distance, previous_distance, and primary_pointer_id. Runtime mouse identity is -2; touch identities keep their event index.
signal gesture_updated(snapshot: Dictionary, event: InputEvent)

## 最后一个活动指针释放或 reset_gesture() 清理活动手势时发出。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param snapshot: 结束后的手势摘要。
## [br]
## @schema snapshot: Dictionary with active=false and the last known center fields.
signal gesture_ended(snapshot: Dictionary)


# --- 常量 ---

## 用于提取鼠标、触摸和系统手势事件。
## [br]
## @api private
## [br]
const _INPUT_EVENT_TOOLS = preload("res://addons/gf/standard/input/common/gf_input_event_tools.gd")

## 单个设备触点的来源与长按重发状态。
## [br]
## @api private
const _TOUCH_CAPTURE = preload("res://addons/gf/standard/input/common/gf_touch_capture.gd")

# 鼠标使用独立于非负触点 index 和 -1 inactive sentinel 的内部身份。
## 鼠标拖拽在活动指针字典中使用的内部 ID。
## [br]
## @api private
## [br]
const _MOUSE_POINTER_ID: int = -2

## 双指缩放安全距离和外部缩放因子的最小值。
## [br]
## @api private
## [br]
const _DEFAULT_MINIMUM_PINCH_DISTANCE: float = 0.001


# --- 公共变量 ---

## 是否追踪鼠标拖拽事件。
## [br]
## @api public
## [br]
## @since 7.0.0
var track_mouse: bool = true

## 是否把鼠标滚轮归一为缩放手势。
## [br]
## @api public
## [br]
## @since 7.0.0
var track_mouse_wheel: bool = true

## 是否追踪触摸事件。
## [br]
## @api public
## [br]
## @since 7.0.0
var track_touch: bool = true

## 是否追踪 Godot 提供的 pan / magnify 系统手势事件。
## [br]
## @api public
## [br]
## @since 7.0.0
var track_gesture_events: bool = true

## 鼠标模式下作为拖拽指针的按钮。
## [br]
## @api public
## [br]
## @since 7.0.0
var mouse_button_index: MouseButton = MOUSE_BUTTON_LEFT

## 鼠标滚轮单步缩放因子。向下滚动会使用该值的倒数。
## [br]
## @api public
## [br]
## @since 7.0.0
var mouse_wheel_zoom_factor: float = 1.1

## 双指距离低于该阈值时不产生缩放因子。
## [br]
## @api public
## [br]
## @since 7.0.0
var minimum_pinch_distance: float = _DEFAULT_MINIMUM_PINCH_DISTANCE


# --- 私有变量 ---

## 活动指针 ID 到当前位置的映射。
## [br]
## @api private
## [br]
var _active_pointers: Dictionary = {}

## 每个编号只能由先按下的设备持有，直到释放或重置。
## [br]
## @api private
var _touches: Dictionary[int, _TOUCH_CAPTURE] = {}

## 最近一次发送或初始化的手势摘要。
## [br]
## @api private
## [br]
var _last_snapshot: Dictionary = _make_empty_snapshot(&"none")

## 按下时锁定的鼠标来源，释放和重置时清空。
## [br]
## @api private
var _mouse: _INPUT_EVENT_TOOLS.MouseCapture

## 完整事件流只在原始按下时决定接纳哪一个指针。
## [br]
## @api private
var _stream: _INPUT_EVENT_TOOLS.PointerStream = _INPUT_EVENT_TOOLS.PointerStream.new()


# --- 公共方法 ---

## 按原始设备追踪完整输入流，已捕获的设备继续接收移动和结束事件。即使通过模拟方式接纳，也保留原始指针身份和事件。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param event: 输入事件。
## [br]
## @param emulated_only: 仅转发模拟指针时整段传 true，按收到的模拟事件立即处理。
## [br]
## @return 识别为受追踪手势事件时返回 true。
func handle_input_event(event: InputEvent, emulated_only: bool = false) -> bool:
	var route: int = _stream.route(
		event,
		track_mouse,
		track_touch,
		emulated_only
	)
	if route == _INPUT_EVENT_TOOLS.PointerStream.Route.SKIP:
		return false
	var owns_mouse: bool = _mouse != null and _mouse.owns(event)
	var owns_contact: bool = owns_touch(event)
	var as_touch: bool = route == _INPUT_EVENT_TOOLS.PointerStream.Route.MOUSE_AS_TOUCH
	var as_mouse: bool = route == _INPUT_EVENT_TOOLS.PointerStream.Route.TOUCH_AS_MOUSE and mouse_button_index == MOUSE_BUTTON_LEFT
	var accepts_touch: bool = (
		track_touch
		or owns_contact
		or as_mouse
	)

	var magnify_gesture: InputEventMagnifyGesture = _INPUT_EVENT_TOOLS.get_magnify_gesture_event(event)
	if track_gesture_events and magnify_gesture != null:
		return _handle_magnify_gesture(magnify_gesture)

	var pan_gesture: InputEventPanGesture = _INPUT_EVENT_TOOLS.get_pan_gesture_event(event)
	if track_gesture_events and pan_gesture != null:
		return _handle_pan_gesture(pan_gesture)

	var mouse_button: InputEventMouseButton = _INPUT_EVENT_TOOLS.get_mouse_button_event(event)
	var accepts_mouse: bool = (
		track_mouse
		or owns_mouse
		or as_touch
	)
	if mouse_button != null and accepts_mouse:
		return _handle_mouse_button(mouse_button, as_touch)

	var mouse_motion: InputEventMouseMotion = _INPUT_EVENT_TOOLS.get_mouse_motion_event(event)
	if mouse_motion != null and owns_mouse:
		return _handle_mouse_motion(mouse_motion)

	var screen_touch: InputEventScreenTouch = _INPUT_EVENT_TOOLS.get_screen_touch_event(event)
	if screen_touch != null and accepts_touch:
		return handle_touch_contact(
			screen_touch,
			null,
			as_mouse
		)

	var screen_drag: InputEventScreenDrag = _INPUT_EVENT_TOOLS.get_screen_drag_event(event)
	if screen_drag != null and accepts_touch:
		return handle_touch_drag(screen_drag)

	return false


## 清理当前手势状态。
## [br]
## @api public
## [br]
## @since 7.0.0
func reset_gesture() -> void:
	_stream.reset()
	var had_active_gesture: bool = not _active_pointers.is_empty()
	_active_pointers.clear()
	_mouse = null
	_touches.clear()
	_last_snapshot = _make_empty_snapshot(&"reset")
	if had_active_gesture:
		gesture_ended.emit(_last_snapshot.duplicate(true))


## 获取活动指针数量。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 当前活动指针数量。
func get_active_pointer_count() -> int:
	return _active_pointers.size()


## 获取最近一次手势摘要。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @return 手势摘要副本。
## [br]
## @schema return: Dictionary with active, source, pointer_count, pointer_ids, center, previous_center, pan_delta, scale, rotation_delta, distance, previous_distance, and primary_pointer_id. Runtime mouse identity is -2; touch identities keep their event index.
func get_gesture_snapshot() -> Dictionary:
	return _last_snapshot.duplicate(true)


## 根据上一组和当前组指针位置计算手势摘要。
## [br]
## @api public
## [br]
## @since 7.0.0
## [br]
## @param previous_points: 上一组指针位置，键为 pointer id，值为 Vector2。
## [br]
## @param current_points: 当前指针位置，键为 pointer id，值为 Vector2。
## [br]
## @param source: 摘要来源标识。
## [br]
## @param minimum_distance: 缩放计算的最小安全距离。
## [br]
## @return 手势摘要字典。
## [br]
## @schema previous_points: Dictionary[int, Vector2] previous pointer positions.
## [br]
## @schema current_points: Dictionary[int, Vector2] current pointer positions.
## [br]
## @schema return: Dictionary with active, source, pointer_count, pointer_ids, center, previous_center, pan_delta, scale, rotation_delta, distance, previous_distance, and primary_pointer_id.
static func calculate_gesture(
	previous_points: Dictionary,
	current_points: Dictionary,
	source: StringName = &"pointer",
	minimum_distance: float = _DEFAULT_MINIMUM_PINCH_DISTANCE
) -> Dictionary:
	var pointer_ids: Array[int] = _get_sorted_pointer_ids(current_points)
	if pointer_ids.is_empty():
		return _make_empty_snapshot(source)

	var aligned_previous_points: Dictionary = _align_previous_points(
		previous_points,
		current_points,
		pointer_ids
	)
	var center: Vector2 = _average_points(current_points, pointer_ids)
	var previous_center: Vector2 = _average_points(aligned_previous_points, pointer_ids)
	var distance: float = 0.0
	var previous_distance: float = 0.0
	var scale: float = 1.0
	var rotation_delta: float = 0.0
	if pointer_ids.size() >= 2:
		var first_pointer_id: int = pointer_ids[0]
		var second_pointer_id: int = pointer_ids[1]
		var first_point: Vector2 = _read_point(current_points, first_pointer_id)
		var second_point: Vector2 = _read_point(current_points, second_pointer_id)
		var previous_first_point: Vector2 = _read_point(aligned_previous_points, first_pointer_id)
		var previous_second_point: Vector2 = _read_point(aligned_previous_points, second_pointer_id)
		var current_vector: Vector2 = second_point - first_point
		var previous_vector: Vector2 = previous_second_point - previous_first_point
		distance = current_vector.length()
		previous_distance = previous_vector.length()
		var safe_minimum_distance: float = maxf(minimum_distance, _DEFAULT_MINIMUM_PINCH_DISTANCE)
		if previous_distance >= safe_minimum_distance and distance >= safe_minimum_distance:
			scale = distance / previous_distance
			rotation_delta = wrapf(
				current_vector.angle() - previous_vector.angle(),
				-PI,
				PI
			)

	return {
		"active": true,
		"source": source,
		"pointer_count": pointer_ids.size(),
		"pointer_ids": pointer_ids,
		"center": center,
		"previous_center": previous_center,
		"pan_delta": center - previous_center,
		"scale": scale,
		"rotation_delta": rotation_delta,
		"distance": distance,
		"previous_distance": previous_distance,
		"primary_pointer_id": pointer_ids[0],
	}


# --- 框架内部方法 ---

## 按设备和触点判断事件是否延续当前手势，不构建手势快照。
## [br]
## @api framework_internal
## [br]
## @param event: 触摸按下、移动或释放事件。
## [br]
## @return 事件来自已捕获的触点时返回 true。
func owns_touch(event: InputEvent) -> bool:
	var capture: _TOUCH_CAPTURE
	if event is InputEventScreenTouch:
		var touch: InputEventScreenTouch = event
		capture = _touches.get(touch.index)
	elif event is InputEventScreenDrag:
		var drag: InputEventScreenDrag = event
		capture = _touches.get(drag.index)
	return capture != null and capture.owns(event)


## 查询本次释放是否只重发旧起点，不消耗捕获。需在处理释放之前调用。
## [br]
## @api framework_internal
## [br]
## @param event: 局部触摸事件。
## [br]
## @param screen: 可选的变换前事件。
## [br]
## @return 可以直接使用最后有效预览时返回 true。
func is_touch_release_replay(event: InputEventScreenTouch, screen: InputEventScreenTouch = null) -> bool:
	var capture: _TOUCH_CAPTURE = _touches.get(event.index)
	return capture != null and capture.is_replayed_release(event, screen)


## 画布与手势摘要共用触摸终点。只在同一触点重复旧起点时使用最后轨迹。
## [br]
## @api framework_internal
## [br]
## @param event: 交互坐标系内的触摸事件。
## [br]
## @param screen: 可选的变换前事件，须在整段捕获中使用同一坐标系。
## [br]
## @return 本次触摸的有效释放位置。
func resolve_touch_release_position(event: InputEventScreenTouch, screen: InputEventScreenTouch = null) -> Vector2:
	var capture: _TOUCH_CAPTURE = _touches.get(event.index)
	if capture == null or not capture.owns(event):
		return event.position
	var last: Vector2 = _read_point(
		_active_pointers,
		event.index,
		event.position
	)
	return capture.release_position(
		event,
		last,
		screen
	)


## 按下建立捕获。只有原设备的同一触点可更新长按状态或结束捕获。
## [br]
## @api framework_internal
## [br]
## @param event: 交互坐标系内的触摸事件。
## [br]
## @param screen: 可选的变换前事件，用于识别起点重发。
## [br]
## @param as_mouse: 允许已匹配鼠标模拟的触点发起手势。
## [br]
## @param located: 没有局部坐标时仅更新已有触点的生命周期，不写入屏幕位置。
## [br]
## @return 是否接受该触摸事件。
func handle_touch_contact(
	event: InputEventScreenTouch,
	screen: InputEventScreenTouch = null,
	as_mouse: bool = false,
	located: bool = true
) -> bool:
	if event == null or event.index < 0:
		return false
	var capture: _TOUCH_CAPTURE = _touches.get(event.index)
	if event.pressed and not event.long_press:
		var accepted: bool = track_touch or as_mouse
		if (
			not located
			or not accepted
			or capture != null
		):
			return false
		_touches[event.index] = _TOUCH_CAPTURE.new(event, screen)
		_start_pointer(
			event.index,
			event.position,
			event,
			&"touch_press"
		)
		return true
	if capture == null or not capture.owns(event):
		return false
	if event.pressed:
		capture.long_press(event, screen)
		_update_pointer_snapshot(
			_active_pointers,
			event,
			&"touch_long_press"
		)
	else:
		var end: Vector2 = _active_pointers[event.index]
		if located:
			end = resolve_touch_release_position(event, screen)
		var _cleared: bool = _touches.erase(event.index)
		_release_pointer(
			event.index,
			end,
			event,
			&"touch_release"
		)
	return true


## 只更新已捕获的同一设备和触点，真实移动使上次长按重发失效。
## [br]
## @api framework_internal
## [br]
## @param event: 交互坐标系内的拖动事件。
## [br]
## @param screen: 可选的变换前事件，用于判断是否离开起点。
## [br]
## @param located: 没有局部坐标时只撤销重放资格，保留最后有效位置。
## [br]
## @return 是否接受该拖动事件。
func handle_touch_drag(
	event: InputEventScreenDrag,
	screen: InputEventScreenDrag = null,
	located: bool = true
) -> bool:
	if event == null or event.index < 0:
		return false
	var capture: _TOUCH_CAPTURE = _touches.get(event.index)
	if capture == null or not capture.owns(event):
		return false
	capture.drag(
		event,
		screen,
		located
	)
	if not located:
		return true
	_move_pointer(
		event.index,
		event.position,
		event,
		&"touch_drag"
	)
	return true


# --- 私有/辅助方法 ---

## 将鼠标滚轮按钮交给缩放处理；否则只处理配置的鼠标按钮并开始或释放鼠标指针。
## [br]
## @api private
## [br]
func _handle_mouse_button(event: InputEventMouseButton, as_touch: bool) -> bool:
	if track_mouse_wheel and _is_mouse_wheel_button(event.button_index):
		return _handle_mouse_wheel(event)
	if event.pressed:
		var expected: MouseButton = MOUSE_BUTTON_LEFT if as_touch else mouse_button_index
		if _mouse != null or event.button_index != expected:
			return false
		_mouse = _INPUT_EVENT_TOOLS.MouseCapture.new(event)
		_start_pointer(
			_MOUSE_POINTER_ID,
			event.position,
			event,
			&"mouse_press"
		)
	else:
		if _mouse == null or not _mouse.owns(event):
			return false
		_mouse = null
		_release_pointer(
			_MOUSE_POINTER_ID,
			event.position,
			event,
			&"mouse_release"
		)
	return true


## 仅在内部鼠标指针已活动时更新其位置。
## [br]
## @api private
## [br]
func _handle_mouse_motion(event: InputEventMouseMotion) -> bool:
	if not _active_pointers.has(_MOUSE_POINTER_ID):
		return false
	_move_pointer(
		_MOUSE_POINTER_ID,
		event.position,
		event,
		&"mouse_motion"
	)
	return true


## 只接受按下的鼠标滚轮事件；向上使用安全缩放因子，向下使用其倒数。
## [br]
## @api private
## [br]
func _handle_mouse_wheel(event: InputEventMouseButton) -> bool:
	if not event.pressed:
		return false
	var safe_factor: float = maxf(mouse_wheel_zoom_factor, _DEFAULT_MINIMUM_PINCH_DISTANCE)
	var scale: float = safe_factor
	if event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
		scale = 1.0 / safe_factor
	var snapshot: Dictionary = _make_external_gesture_snapshot(
		&"mouse_wheel",
		event.position,
		Vector2.ZERO,
		scale
	)
	_store_and_emit_snapshot(snapshot, event)
	return true


## 将 magnify 手势因子下限钳到默认最小值后生成并发出外部手势摘要。
## [br]
## @api private
## [br]
func _handle_magnify_gesture(event: InputEventMagnifyGesture) -> bool:
	var safe_factor: float = maxf(event.factor, _DEFAULT_MINIMUM_PINCH_DISTANCE)
	var snapshot: Dictionary = _make_external_gesture_snapshot(
		&"magnify_gesture",
		event.position,
		Vector2.ZERO,
		safe_factor
	)
	_store_and_emit_snapshot(snapshot, event)
	return true


## 将 pan 手势的位置和位移生成外部手势摘要并发出。
## [br]
## @api private
## [br]
func _handle_pan_gesture(event: InputEventPanGesture) -> bool:
	var snapshot: Dictionary = _make_external_gesture_snapshot(
		&"pan_gesture",
		event.position,
		event.delta,
		1.0
	)
	_store_and_emit_snapshot(snapshot, event)
	return true


## 复制当前指针位置集合，更新指定指针位置，再计算并发布摘要。
## [br]
## @api private
## [br]
func _start_pointer(
	pointer_id: int,
	position: Vector2,
	event: InputEvent,
	source: StringName
) -> void:
	var previous_points: Dictionary = _copy_points(_active_pointers)
	_active_pointers[pointer_id] = position
	_update_pointer_snapshot(
		previous_points,
		event,
		source
	)


## 复制更新前的指针位置，写入新位置并计算、发布摘要。
## [br]
## @api private
## [br]
func _move_pointer(
	pointer_id: int,
	position: Vector2,
	event: InputEvent,
	source: StringName
) -> void:
	var previous_points: Dictionary = _copy_points(_active_pointers)
	_active_pointers[pointer_id] = position
	_update_pointer_snapshot(
		previous_points,
		event,
		source
	)


## 只处理已登记指针；记录释放位置后删除它，最后一个指针释放时发 inactive 摘要，否则重算剩余手势。
## [br]
## @api private
## [br]
func _release_pointer(
	pointer_id: int,
	position: Vector2,
	event: InputEvent,
	source: StringName
) -> void:
	if not _active_pointers.has(pointer_id):
		return
	var _erased_pointer: bool = _active_pointers.erase(pointer_id)
	if _active_pointers.is_empty():
		_last_snapshot = _make_inactive_snapshot(source, position)
		gesture_ended.emit(_last_snapshot.duplicate(true))
		return
	# 换指后只以幸存触点的当前位置为基准。释放本身没有平移或缩放增量。
	_update_pointer_snapshot(
		_active_pointers,
		event,
		source
	)


## 用当前活动指针和上一位置集合计算手势摘要，再保存并发出。
## [br]
## @api private
## [br]
func _update_pointer_snapshot(
	previous_points: Dictionary,
	event: InputEvent,
	source: StringName
) -> void:
	var snapshot: Dictionary = calculate_gesture(
		previous_points,
		_active_pointers,
		source,
		minimum_pinch_distance
	)
	_store_and_emit_snapshot(snapshot, event)


## 保存摘要副本，并发出另一份摘要副本及原始输入事件。
## [br]
## @api private
## [br]
func _store_and_emit_snapshot(snapshot: Dictionary, event: InputEvent) -> void:
	_last_snapshot = snapshot.duplicate(true)
	gesture_updated.emit(
		_last_snapshot.duplicate(true),
		event
	)


## 为鼠标滚轮、magnify 或 pan 等非指针集合手势构造摘要字典。
## [br]
## @api private
## [br]
func _make_external_gesture_snapshot(
	source: StringName,
	center: Vector2,
	pan_delta: Vector2,
	scale: float
) -> Dictionary:
	return {
		"active": true,
		"source": source,
		"pointer_count": 0,
		"pointer_ids": [],
		"center": center,
		"previous_center": center - pan_delta,
		"pan_delta": pan_delta,
		"scale": scale,
		"rotation_delta": 0.0,
		"distance": 0.0,
		"previous_distance": 0.0,
		"primary_pointer_id": -1,
	}


## 创建指定来源、中心位于零点的 inactive 摘要。
## [br]
## @api private
## [br]
static func _make_empty_snapshot(source: StringName) -> Dictionary:
	return _make_inactive_snapshot(source, Vector2.ZERO)


## 创建包含完整字段、inactive 标记和给定最后中心位置的摘要。
## [br]
## @api private
## [br]
static func _make_inactive_snapshot(source: StringName, center: Vector2) -> Dictionary:
	return {
		"active": false,
		"source": source,
		"pointer_count": 0,
		"pointer_ids": [],
		"center": center,
		"previous_center": center,
		"pan_delta": Vector2.ZERO,
		"scale": 1.0,
		"rotation_delta": 0.0,
		"distance": 0.0,
		"previous_distance": 0.0,
		"primary_pointer_id": -1,
	}


## 复制字典中的整数指针键及其 Vector2 位置，忽略其他键类型。
## [br]
## @api private
## [br]
static func _copy_points(points: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for pointer_key: Variant in points.keys():
		if not (pointer_key is int):
			continue
		var pointer_id: int = pointer_key
		result[pointer_id] = _read_point(points, pointer_id)
	return result


## 为当前指针 ID 对齐上一位置；上一字典缺少该 ID 时使用当前位置。
## [br]
## @api private
## [br]
static func _align_previous_points(
	previous_points: Dictionary,
	current_points: Dictionary,
	pointer_ids: Array[int]
) -> Dictionary:
	var result: Dictionary = {}
	for pointer_id: int in pointer_ids:
		result[pointer_id] = _read_point(
			previous_points,
			pointer_id,
			_read_point(current_points, pointer_id)
		)
	return result


## 提取整数指针 ID 并按升序返回。
## [br]
## @api private
## [br]
static func _get_sorted_pointer_ids(points: Dictionary) -> Array[int]:
	var pointer_ids: Array[int] = []
	for pointer_key: Variant in points.keys():
		if pointer_key is int:
			var pointer_id: int = pointer_key
			pointer_ids.append(pointer_id)
	pointer_ids.sort()
	return pointer_ids


## 计算指定指针位置的平均值；空 ID 列表返回零向量。
## [br]
## @api private
## [br]
static func _average_points(points: Dictionary, pointer_ids: Array[int]) -> Vector2:
	if pointer_ids.is_empty():
		return Vector2.ZERO
	var total: Vector2 = Vector2.ZERO
	for pointer_id: int in pointer_ids:
		total += _read_point(points, pointer_id)
	return total / float(pointer_ids.size())


## 读取指定指针的 Vector2 位置；键缺失或值类型不符时返回默认位置。
## [br]
## @api private
## [br]
static func _read_point(
	points: Dictionary,
	pointer_id: int,
	default_value: Vector2 = Vector2.ZERO
) -> Vector2:
	if not points.has(pointer_id):
		return default_value
	var value: Variant = points[pointer_id]
	if value is Vector2:
		var point: Vector2 = value
		return point
	return default_value


## 判断按钮索引是否为鼠标滚轮向上或向下。
## [br]
## @api private
## [br]
static func _is_mouse_wheel_button(button_index: MouseButton) -> bool:
	return button_index == MOUSE_BUTTON_WHEEL_UP or button_index == MOUSE_BUTTON_WHEEL_DOWN
