# GFInputEventTools: 标准输入模块内部 InputEvent 辅助。
#
# 集中承载 InputEvent 子类收窄和复制逻辑，避免格式化、运行时和触控模块重复实现同一语义。
extends RefCounted


# --- 常量 ---

## 结构化输入事件记录中存放事件类名的字段。
## [br]
## @api private
## [br]
const _EVENT_CLASS_FIELD: String = "event_class"

## 结构化输入事件记录中存放可写属性字典的字段。
## [br]
## @api private
## [br]
const _EVENT_PROPERTIES_FIELD: String = "properties"

## 兼容旧格式时读取序列化事件文本的字段。
## [br]
## @api private
## [br]
const _LEGACY_EVENT_FIELD: String = "event"

## 允许从结构化记录实例化并恢复的 InputEvent 子类白名单。
## [br]
## @api private
## [br]
const _ALLOWED_INPUT_EVENT_CLASSES: Dictionary = {
	"InputEventAction": true,
	"InputEventJoypadButton": true,
	"InputEventJoypadMotion": true,
	"InputEventKey": true,
	"InputEventMIDI": true,
	"InputEventMagnifyGesture": true,
	"InputEventMouseButton": true,
	"InputEventMouseMotion": true,
	"InputEventPanGesture": true,
	"InputEventScreenDrag": true,
	"InputEventScreenTouch": true,
}

## 事件属性存取时跳过的 Resource 路径、名称和脚本等属性集合。
## [br]
## @api private
## [br]
const _SKIPPED_EVENT_PROPERTIES: Dictionary = {
	"resource_local_to_scene": true,
	"resource_name": true,
	"resource_path": true,
	"script": true,
}


# --- 公共方法 ---

## 当组件能直接处理原始事件时，跳过由另一种指针派生的副本。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param event: 当前指针事件。
## [br]
## @param accepts_mouse: 组件可直接处理鼠标。
## [br]
## @param accepts_touch: 组件可直接处理触摸。
## [br]
## @return 是否应跳过这份模拟事件。
static func is_pointer_echo(
	event: InputEvent,
	accepts_mouse: bool,
	accepts_touch: bool
) -> bool:
	if event.device != InputEvent.DEVICE_ID_EMULATION:
		return false
	if event is InputEventMouse:
		return accepts_touch
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		return accepts_mouse
	return false


## 复制输入事件，并在复制失败或类型不匹配时返回 null。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param event: 输入事件。
## [br]
## @return 输入事件副本。
static func duplicate_input_event(event: InputEvent) -> InputEvent:
	if event == null:
		return null

	var duplicated: Resource = event.duplicate(true)
	return get_input_event(duplicated)


## 将输入事件转换为可写入配置或存档的记录。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param event: 输入事件；null 表示显式解绑。
## [br]
## @return 事件记录。
## [br]
## @schema return: Dictionary with unbound, event_class, and properties fields.
static func input_event_to_record(event: InputEvent) -> Dictionary:
	if event == null:
		return { "unbound": true }

	var event_class: String = event.get_class()
	if not _ALLOWED_INPUT_EVENT_CLASSES.has(event_class):
		return { "unbound": true }

	return {
		"unbound": false,
		_EVENT_CLASS_FIELD: event_class,
		_EVENT_PROPERTIES_FIELD: _event_properties_to_record(event),
	}


## 从事件记录恢复输入事件。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param record: 事件记录。
## [br]
## @schema record: Dictionary created by input_event_to_record(), or legacy dictionary with event text.
## [br]
## @return 输入事件；显式解绑或记录无效时返回 null。
static func input_event_from_record(record: Dictionary) -> InputEvent:
	if is_event_record_unbound(record):
		return null

	var event_class: String = GFVariantData.get_option_string(record, _EVENT_CLASS_FIELD)
	if not event_class.is_empty():
		return _event_from_structured_record(event_class, record)

	var event_text: String = GFVariantData.get_option_string(record, _LEGACY_EVENT_FIELD)
	if event_text.is_empty():
		return null
	var value: Variant = str_to_var(event_text)
	var event: InputEvent = get_input_event(value)
	if event == null or not _ALLOWED_INPUT_EVENT_CLASSES.has(event.get_class()):
		return null
	return event


## 判断事件记录是否表示显式解绑。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param record: 事件记录。
## [br]
## @schema record: Dictionary input event record.
## [br]
## @return 记录明确为 unbound 时返回 true。
static func is_event_record_unbound(record: Dictionary) -> bool:
	return GFVariantData.get_option_bool(record, "unbound")


## 将 Variant 收窄为 InputEvent。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEvent 或其派生事件对象。
## [br]
## @return 输入事件或 null。
static func get_input_event(value: Variant) -> InputEvent:
	if value is InputEvent:
		var event: InputEvent = value
		return event
	return null


## 将 Variant 收窄为 InputEventAction。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventAction 对象。
## [br]
## @return 输入事件或 null。
static func get_action_event(value: Variant) -> InputEventAction:
	if value is InputEventAction:
		var event: InputEventAction = value
		return event
	return null


## 将 Variant 收窄为 InputEventKey。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventKey 对象。
## [br]
## @return 输入事件或 null。
static func get_key_event(value: Variant) -> InputEventKey:
	if value is InputEventKey:
		var event: InputEventKey = value
		return event
	return null


## 将 Variant 收窄为 InputEventMouseButton。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventMouseButton 对象。
## [br]
## @return 输入事件或 null。
static func get_mouse_button_event(value: Variant) -> InputEventMouseButton:
	if value is InputEventMouseButton:
		var event: InputEventMouseButton = value
		return event
	return null


## 将 Variant 收窄为 InputEventMouseMotion。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventMouseMotion 对象。
## [br]
## @return 输入事件或 null。
static func get_mouse_motion_event(value: Variant) -> InputEventMouseMotion:
	if value is InputEventMouseMotion:
		var event: InputEventMouseMotion = value
		return event
	return null


## 将 Variant 收窄为 InputEventMagnifyGesture。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventMagnifyGesture 对象。
## [br]
## @return 输入事件或 null。
static func get_magnify_gesture_event(value: Variant) -> InputEventMagnifyGesture:
	if value is InputEventMagnifyGesture:
		var event: InputEventMagnifyGesture = value
		return event
	return null


## 将 Variant 收窄为 InputEventPanGesture。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventPanGesture 对象。
## [br]
## @return 输入事件或 null。
static func get_pan_gesture_event(value: Variant) -> InputEventPanGesture:
	if value is InputEventPanGesture:
		var event: InputEventPanGesture = value
		return event
	return null


## 将 Variant 收窄为 InputEventJoypadButton。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventJoypadButton 对象。
## [br]
## @return 输入事件或 null。
static func get_joypad_button_event(value: Variant) -> InputEventJoypadButton:
	if value is InputEventJoypadButton:
		var event: InputEventJoypadButton = value
		return event
	return null


## 将 Variant 收窄为 InputEventJoypadMotion。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventJoypadMotion 对象。
## [br]
## @return 输入事件或 null。
static func get_joypad_motion_event(value: Variant) -> InputEventJoypadMotion:
	if value is InputEventJoypadMotion:
		var event: InputEventJoypadMotion = value
		return event
	return null


## 将 Variant 收窄为 InputEventScreenTouch。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventScreenTouch 对象。
## [br]
## @return 输入事件或 null。
static func get_screen_touch_event(value: Variant) -> InputEventScreenTouch:
	if value is InputEventScreenTouch:
		var event: InputEventScreenTouch = value
		return event
	return null


## 将 Variant 收窄为 InputEventScreenDrag。
## [br]
## @api framework_internal
## [br]
## @layer standard/input
## [br]
## @param value: 待收窄值。
## [br]
## @schema value: InputEventScreenDrag 对象。
## [br]
## @return 输入事件或 null。
static func get_screen_drag_event(value: Variant) -> InputEventScreenDrag:
	if value is InputEventScreenDrag:
		var event: InputEventScreenDrag = value
		return event
	return null


# --- 私有/辅助方法 ---

## 校验事件类白名单并实例化事件，只恢复记录中属于可写存储属性的值。
## [br]
## @api private
## [br]
static func _event_from_structured_record(event_class: String, record: Dictionary) -> InputEvent:
	if not _ALLOWED_INPUT_EVENT_CLASSES.has(event_class):
		return null
	if not ClassDB.can_instantiate(event_class):
		return null

	var event: InputEvent = get_input_event(ClassDB.instantiate(event_class))
	if event == null:
		return null

	var writable_properties: Dictionary = _get_event_writable_properties(event)
	var properties: Dictionary = GFVariantData.get_option_dictionary(record, _EVENT_PROPERTIES_FIELD)
	for property_key: Variant in properties.keys():
		var property_name: String = GFVariantData.to_text(property_key)
		if property_name.is_empty() or not writable_properties.has(property_name):
			continue
		event.set(
			property_name,
			GFVariantJsonCodec.json_compatible_to_variant(properties[property_key])
		)
	return event


## 枚举事件的存储属性，跳过禁用项并仅编码支持的值到记录字典。
## [br]
## @api private
## [br]
static func _event_properties_to_record(event: InputEvent) -> Dictionary:
	var result: Dictionary = {}
	for property_info: Dictionary in event.get_property_list():
		var property_name: String = GFVariantData.get_option_string(property_info, "name")
		if property_name.is_empty() or _SKIPPED_EVENT_PROPERTIES.has(property_name):
			continue
		if not _is_stored_event_property(property_info):
			continue

		var value: Variant = GFObjectPropertyTools.read_property(
			event,
			NodePath(property_name)
		)
		if _can_store_event_property(value):
			result[property_name] = GFVariantJsonCodec.variant_to_json_compatible(value)
	return result


## 枚举事件可写且可存储的属性名，排除空名及跳过属性。
## [br]
## @api private
## [br]
static func _get_event_writable_properties(event: InputEvent) -> Dictionary:
	var result: Dictionary = {}
	for property_info: Dictionary in event.get_property_list():
		var property_name: String = GFVariantData.get_option_string(property_info, "name")
		if property_name.is_empty() or _SKIPPED_EVENT_PROPERTIES.has(property_name):
			continue
		if _is_stored_event_property(property_info):
			result[property_name] = true
	return result


## 检查属性 usage 是否包含 PROPERTY_USAGE_STORAGE 标志。
## [br]
## @api private
## [br]
static func _is_stored_event_property(property_info: Dictionary) -> bool:
	var usage: int = GFVariantData.get_option_int(property_info, "usage")
	return (usage & PROPERTY_USAGE_STORAGE) != 0


## 只允许 nil、基本标量、文本、NodePath 和 Vector2/Vector2i 值进入事件记录。
## [br]
## @api private
## [br]
static func _can_store_event_property(value: Variant) -> bool:
	var value_type: int = typeof(value)
	return (
		value_type == TYPE_NIL
		or value_type == TYPE_BOOL
		or value_type == TYPE_INT
		or value_type == TYPE_FLOAT
		or value_type == TYPE_STRING
		or value_type == TYPE_STRING_NAME
		or value_type == TYPE_NODE_PATH
		or value_type == TYPE_VECTOR2
		or value_type == TYPE_VECTOR2I
	)


# --- 内部类型 ---

## 鼠标按下时记住实际设备和按键。配置变更只参与下一次按下。
## [br]
## @api framework_internal
class MouseCapture extends RefCounted:
	var _device: int
	var _button: MouseButton


	func _init(event: InputEventMouseButton) -> void:
		_device = event.device
		_button = event.button_index


	func owns(event: InputEvent) -> bool:
		if event.device != _device:
			return false
		if event is InputEventMouseButton:
			var button: InputEventMouseButton = event
			return button.button_index == _button
		return event is InputEventMouseMotion


## 同一次输入沿用首次命中的传播决定。双输入控件消费先到的副本，单输入控件
## 若用副本完成捕获，则为紧随其后的同位置原始按下保留归属。后续按设备与按键或触点匹配。
## [br]
## @api framework_internal
class EchoCapture extends RefCounted:
	const _TOUCH = preload("res://addons/gf/standard/input/common/gf_touch_capture.gd")
	var _mouse: MouseCapture
	var _touch: _TOUCH
	var _expect_mouse: bool = false
	var _expect_touch: bool = false
	var _position: Vector2


	func reset() -> void:
		_mouse = null
		_touch = null
		clear_pending()


	func clear_pending() -> void:
		_expect_mouse = false
		_expect_touch = false


	func capture_source(event: InputEvent) -> void:
		if event.device != InputEvent.DEVICE_ID_EMULATION:
			return
		if event is InputEventMouseButton:
			var button: InputEventMouseButton = event
			_expect_touch = true
			_position = button.position
		elif event is InputEventScreenTouch:
			var touch: InputEventScreenTouch = event
			_expect_mouse = true
			_position = touch.position


	## 仅鼠标策略接纳模拟按下后，将配对的原始触点交给该鼠标捕获。
	## [br]
	## @api framework_internal
	func take_touch_source(event: InputEvent, screen: InputEvent) -> _TOUCH:
		if not _expect_touch or not event is InputEventScreenTouch:
			return null
		var touch: InputEventScreenTouch = event
		if (
			touch.device == InputEvent.DEVICE_ID_EMULATION
			or not touch.pressed
			or touch.long_press
			or touch.index < 0
			or touch.position != _position
		):
			return null
		clear_pending()
		return _TOUCH.new(
			touch,
			screen as InputEventScreenTouch
		)


	func claims(event: InputEvent, hit: Callable = Callable()) -> bool:
		# 信号回调可以同步发出手柄或动作事件，配对只考察相邻的指针事件。
		if (
			not event is InputEventMouse
			and not event is InputEventScreenTouch
			and not event is InputEventScreenDrag
		):
			return false
		# 回调取消了模拟鼠标的业务捕获时，仍要消费与该按下配对的原始触点。
		var source: _TOUCH = take_touch_source(event, null)
		if source != null:
			_touch = source
			return true
		var expect_mouse: bool = _expect_mouse and event.device != InputEvent.DEVICE_ID_EMULATION
		clear_pending()
		if event is InputEventMouseButton:
			var button: InputEventMouseButton = event
			if button.pressed:
				var paired: bool = (
					expect_mouse
					and button.button_index == MOUSE_BUTTON_LEFT
					and button.position == _position
				)
				if _mouse != null and _mouse.owns(event):
					_mouse = null
				if paired or _hits(hit, button.position):
					_mouse = MouseCapture.new(button)
					return true
				return false
			if _mouse != null and _mouse.owns(button):
				_mouse = null
				return true
		elif event is InputEventMouseMotion:
			return _mouse != null and _mouse.owns(event)
		elif event is InputEventScreenTouch:
			var touch: InputEventScreenTouch = event
			if touch.pressed and not touch.long_press:
				if _touch != null and _touch.owns(event):
					_touch = null
				if _hits(hit, touch.position):
					_touch = _TOUCH.new(touch)
					return true
				return false
			if _touch != null and _touch.owns(touch):
				if not touch.pressed:
					_touch = null
				return true
		elif event is InputEventScreenDrag:
			return _touch != null and _touch.owns(event)
		return false


	func _hits(hit: Callable, point: Vector2) -> bool:
		return hit.is_valid() and hit.call(point) == true
