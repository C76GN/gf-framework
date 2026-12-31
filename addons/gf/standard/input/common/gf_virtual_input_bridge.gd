## GFVirtualInputBridge: InputMap 与虚拟手柄事件桥接工具。
##
## 将触屏按钮、虚拟摇杆或项目自定义输入源写入 Godot InputMap action，
## 或发送虚拟 joypad button/axis 事件。它不创建 InputMap 动作，也不绑定玩家席位。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 8.0.0
class_name GFVirtualInputBridge
extends RefCounted


# --- 常量 ---

## 预载动作按压注册表，供虚拟输入动作共享持有与生命周期清理。
## [br]
## @api private
## [br]
const _ACTION_PRESS_REGISTRY = preload("res://addons/gf/standard/input/common/gf_input_action_press_registry.gd")


# --- 静态变量 ---

## 仅存活于同步 push_input 调用栈。视口之间独立，不持有节点或向业务事件写入元数据。
## [br]
## @api private
static var _dispatches: Dictionary[int, Dictionary] = {}


# --- 公共方法 ---

## 在当前输入回调内向同一视口同步投递新输入时使用。嵌套调用返回即恢复外层事件的交付范围。
## 普通系统输入无需转发。沿用 Viewport 的坐标换算、GUI 冒泡和消费规则。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param viewport: 接收输入的在树视口。
## [br]
## @param event: 本次投递的输入。不会向其写入派发标记。
## [br]
## @param in_local_coords: 位置是否已经位于目标视口坐标系，与 Viewport.push_input 一致。
static func push_viewport_input(
	viewport: Viewport,
	event: InputEvent,
	in_local_coords: bool = false
) -> void:
	if (
		not is_instance_valid(viewport)
		or not viewport.is_inside_tree()
		or event == null
	):
		return
	var key: int = viewport.get_instance_id()
	var outer: Variant = _dispatches.get(key)
	_dispatches[key] = {}
	viewport.push_input(event, in_local_coords)
	if outer == null:
		var _removed: bool = _dispatches.erase(key)
	else:
		_dispatches[key] = outer


## 取得本次投递中独属于观察者的记录。原生输入保留观察者在本轮的未决样本。
## [br]
## @api framework_internal
## [br]
## @param observer: 目标视口中的观察者。
## [br]
## @param native_samples: 原生输入的未决记录。
## [br]
## @return 当前投递的观察记录。
static func _viewport_samples(observer: Node, native_samples: Array) -> Array:
	if not observer.is_inside_tree():
		return native_samples
	var key: int = observer.get_viewport().get_instance_id()
	if not _dispatches.has(key):
		return native_samples
	return _dispatches[key].get_or_add(
		observer.get_instance_id(),
		[]
	)


## 以指定 owner 身份按下 InputMap action。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param action_id: InputMap action 名。
## [br]
## @param owner: 当前虚拟输入来源对象；Node 退出树时自动释放。
## [br]
## @param channel_id: owner 内部的稳定通道 ID。
## [br]
## @param strength: action 强度；非有限值会被视为 0。
## [br]
## @return action 与 owner 有效时返回 true。
static func press_action(
	action_id: StringName,
	owner: Object,
	channel_id: StringName = &"default",
	strength: float = 1.0
) -> bool:
	return _ACTION_PRESS_REGISTRY.press(
		action_id,
		owner,
		channel_id,
		_normalize_strength(strength)
	)


## 释放指定 owner 身份按下的 InputMap action。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param action_id: InputMap action 名。
## [br]
## @param owner: 当前虚拟输入来源对象。
## [br]
## @param channel_id: owner 内部的稳定通道 ID。
## [br]
## @return action 与 owner 有效时返回 true。
static func release_action(
	action_id: StringName,
	owner: Object,
	channel_id: StringName = &"default"
) -> bool:
	return _ACTION_PRESS_REGISTRY.release(
		action_id,
		owner,
		channel_id
	)


## 释放指定 owner 持有的所有 InputMap action。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param owner: 当前虚拟输入来源对象。
## [br]
## @return owner 有效时返回 true。
static func release_owner(owner: Object) -> bool:
	return _ACTION_PRESS_REGISTRY.release_owner(owner)


## 释放全部由 GF 虚拟输入桥持有的 InputMap action。
## [br]
## @api public
## [br]
## @since 8.0.0
static func clear_all_actions() -> void:
	_ACTION_PRESS_REGISTRY.clear_all()


## 清理生命周期已经结束的普通 Object owner。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return 本次清理的 owner 数量。
static func prune_released_owners() -> int:
	return _ACTION_PRESS_REGISTRY.prune_released_owners()


## 发送虚拟手柄按钮事件。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param device_id: 虚拟手柄设备 ID。
## [br]
## @param button: 手柄按钮。
## [br]
## @param pressed: 是否按下。
static func emit_joypad_button(
	device_id: int,
	button: JoyButton,
	pressed: bool
) -> void:
	var event: InputEventJoypadButton = InputEventJoypadButton.new()
	event.device = device_id
	event.button_index = button
	event.pressed = pressed
	event.pressure = 1.0 if pressed else 0.0
	Input.parse_input_event(event)


## 发送虚拟手柄轴事件。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param device_id: 虚拟手柄设备 ID。
## [br]
## @param axis: 手柄轴。
## [br]
## @param value: 轴值；会钳制到 -1..1，非有限值会视为 0。
static func emit_joypad_axis(
	device_id: int,
	axis: JoyAxis,
	value: float
) -> void:
	var event: InputEventJoypadMotion = InputEventJoypadMotion.new()
	event.device = device_id
	event.axis = axis
	event.axis_value = _normalize_axis_value(value)
	Input.parse_input_event(event)


# --- 私有/辅助方法 ---

## 将非有限动作强度归零，并把有限值钳制到 0..1。
## [br]
## @api private
## [br]
static func _normalize_strength(strength: float) -> float:
	if is_nan(strength) or is_inf(strength):
		return 0.0
	return clampf(
		strength,
		0.0,
		1.0
	)


## 将非有限轴值归零，并把有限值钳制到 -1..1。
## [br]
## @api private
## [br]
static func _normalize_axis_value(value: float) -> float:
	if is_nan(value) or is_inf(value):
		return 0.0
	return clampf(
		value,
		-1.0,
		1.0
	)
