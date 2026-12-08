## GFFormBinder: 轻量 Control 表单读写绑定器。
##
## 将 StringName 字段映射到 Control 节点，提供批量 read/write 和变化信号。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since 3.17.0
class_name GFFormBinder
extends RefCounted


# --- 信号 ---

## 字段值变化时发出。
## [br]
## @api public
## [br]
## @param key: 字段键。
## [br]
## @param value: 当前控件值。
## [br]
## @schema value: Variant，当前控件值，类型取决于绑定控件。
signal field_changed(key: StringName, value: Variant)


# --- 常量 ---

## 提供通过弱引用查找仍有效 Control 的内部帮助脚本。
## [br]
## @api private
const _INSTANCE_GUARD = preload("res://addons/gf/kernel/core/gf_instance_guard.gd")


# --- 私有变量 ---

## 按字段键保存控件弱引用、读取回退值及两类信号连接信息。
## [br]
## @api private
var _fields: Dictionary = {}


# --- 公共方法 ---

## 绑定字段到控件。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param key: 字段键。
## [br]
## @param control: 控件节点。
## [br]
## @param default_value: 控件失效或读取失败时的默认值。
## [br]
## @schema default_value: Variant，控件失效或读取失败时返回的默认值。
func bind_field(
	key: StringName,
	control: Control,
	default_value: Variant = null
) -> void:
	if key == &"":
		push_error("[GFFormBinder][form_binder.field_key_empty] Cannot bind_field: field key is empty.")
		return
	if not is_instance_valid(control):
		push_error("[GFFormBinder][form_binder.control_invalid] Cannot bind_field: control is invalid.")
		return

	unbind_field(key)
	var value_changed_connections: Array[Dictionary] = GFControlValueAdapter.connect_value_changed_with_handles(
		control,
		func() -> void:
			_on_field_changed(key)
	)
	var tree_exited_callback: Callable = func() -> void:
		unbind_field(key)
	var _tree_exited_connection_result: int = control.tree_exited.connect(
		tree_exited_callback,
		CONNECT_ONE_SHOT as Object.ConnectFlags
	)
	_fields[key] = {
		"control_ref": weakref(control),
		"default_value": default_value,
		"value_changed_connections": value_changed_connections,
		"tree_exited_callable": tree_exited_callback,
	}


## 解绑字段。
## [br]
## @api public
## [br]
## @param key: 字段键。
func unbind_field(key: StringName) -> void:
	if _fields.has(key):
		_disconnect_field_info(_get_field_info(key))
	var _erased: bool = _fields.erase(key)


## 清空所有字段绑定。
## [br]
## @api public
func clear() -> void:
	var keys: Array = _fields.keys()
	for key_variant: Variant in keys:
		unbind_field(GFVariantData.to_string_name(key_variant))


## 获取绑定字段列表。
## [br]
## @api public
## [br]
## @return 字段键数组。
func get_bound_fields() -> Array[StringName]:
	var result: Array[StringName] = []
	var keys: Array = _fields.keys()
	for key_variant: Variant in keys:
		var key: StringName = GFVariantData.to_string_name(key_variant)
		if _get_control(key) != null:
			result.append(key)
		else:
			var _erased: bool = _fields.erase(key)
	return result


## 读取单个字段值。
## [br]
## @api public
## [br]
## @param key: 字段键。
## [br]
## @param fallback: 回退值。
## [br]
## @schema fallback: Variant，字段未绑定或控件无法读取时返回的回退值。
## [br]
## @return 字段值。
## [br]
## @schema return: Variant，字段当前值；无法读取时返回 fallback。
func get_field_value(key: StringName, fallback: Variant = null) -> Variant:
	var control: Control = _get_control(key)
	if control == null:
		return fallback

	var info: Dictionary = _get_field_info(key)
	var default_value: Variant = GFVariantData.get_option_value(
		info,
		"default_value",
		fallback
	)
	return GFControlValueAdapter.get_value(control, default_value)


## 写入单个字段值。
## [br]
## @api public
## [br]
## @param key: 字段键。
## [br]
## @param value: 字段值。
## [br]
## @schema value: Variant，要写入绑定控件的字段值。
## [br]
## @return 成功写入时返回 true。
func set_field_value(key: StringName, value: Variant) -> bool:
	var control: Control = _get_control(key)
	if control == null:
		return false
	var _removed: bool = _get_field_info(key).erase("projected_value")
	return GFControlValueAdapter.set_value(control, value)


## 将模型值投影到单个字段。抑制本绑定的 field_changed，原生控件信号遵循对应控件语义。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param key: 绑定字段名。
## [br]
## @param value: 要显示的模型值。
## [br]
## @schema value: 与 set_field_value 相同的控件值。
## [br]
## @return: 已写入有效控件时返回 true。
func refresh_field(key: StringName, value: Variant) -> bool:
	var control: Control = _get_control(key)
	if control == null:
		return false
	var info: Dictionary = _get_field_info(key)
	var depth: int = GFVariantData.get_option_int(info, "refresh_depth")
	info["refresh_depth"] = depth + 1
	var written: bool = true
	if control is Range:
		(control as Range).set_value_no_signal(GFVariantData.to_float(value))
	elif (
		control is BaseButton
		and not (
			control is OptionButton
			or control is ColorPickerButton
		)
	):
		var button: BaseButton = control
		var pressed: bool = GFVariantData.to_bool(value)
		if (
			pressed
			and button.toggle_mode
			and button.button_group != null
		):
			for peer: BaseButton in button.button_group.get_buttons():
				if peer != button and peer.button_pressed:
					peer.set_pressed_no_signal(false)
		button.set_pressed_no_signal(pressed)
	else:
		written = GFControlValueAdapter.set_value(control, value)
	if written and is_instance_valid(control):
		if control is BaseButton and (control as BaseButton).button_group != null:
			var _cleared: bool = info.erase("projected_value")
		else:
			info["projected_value"] = GFVariantData.duplicate_graph(GFControlValueAdapter.get_value(control))
	info["refresh_depth"] = depth
	return written


## 静默投影一组已绑定字段，缺失键跳过，返回成功写入数。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param data: 字段到模型值的映射。
## [br]
## @schema data: Dictionary，键为字段名，值为对应控件的值。
## [br]
## @return: 成功刷新字段数。
func refresh_values(data: Dictionary) -> int:
	var written: int = 0
	for key: Variant in data:
		if refresh_field(
			GFVariantData.to_string_name(key),
			data[key]
		):
			written += 1
	return written


## 读取全部字段值。
## [br]
## @api public
## [br]
## @return 字段值字典。
## [br]
## @schema return: Dictionary，键为字段 StringName，值为对应控件当前值。
func read_values() -> Dictionary:
	var data: Dictionary = {}
	for key: StringName in get_bound_fields():
		data[key] = get_field_value(key)
	return data


## 批量写入字段值。
## [br]
## @api public
## [br]
## @param data: 字段值字典。
## [br]
## @schema data: Dictionary，键为字段名，值为要写入绑定控件的字段值。
## [br]
## @param ignore_missing_fields: true 时忽略未绑定字段，false 时输出 warning。
func write_values(data: Dictionary, ignore_missing_fields: bool = true) -> void:
	for key_variant: Variant in data.keys():
		var key: StringName = GFVariantData.to_string_name(key_variant)
		if not _fields.has(key):
			if not ignore_missing_fields:
				push_warning("[GFFormBinder][form_binder.field_unbound] Field is not bound: %s." % String(key))
			continue
		var _set_field_value_result_182: Variant = set_field_value(
			key,
			data[key_variant]
		)


# --- 私有/辅助方法 ---

## 解析字段绑定的弱引用控件；控件已失效时清理该字段并返回 null。
## [br]
## @api private
func _get_control(key: StringName) -> Control:
	var info: Dictionary = _get_field_info(key)
	if info.is_empty():
		return null

	var control_ref: WeakRef = _variant_to_weak_ref(GFVariantData.get_option_value(info, "control_ref"))
	var control: Control = _INSTANCE_GUARD._get_live_control_from_ref(control_ref)
	if not is_instance_valid(control):
		unbind_field(key)
		return null
	return control


## 按字段键读取绑定记录；缺失或值不是 Dictionary 时返回空字典。
## [br]
## @api private
func _get_field_info(key: StringName) -> Dictionary:
	var info_variant: Variant = GFVariantData.get_option_value(
		_fields,
		key,
		{}
	)
	if info_variant is Dictionary:
		var info: Dictionary = info_variant
		return info
	return {}


## 断开值变化连接，并在控件仍有效时断开记录的 tree_exited 回调。
## [br]
## @api private
func _disconnect_field_info(info: Dictionary) -> void:
	if info.is_empty():
		return

	var connections: Array = GFVariantData.get_option_array(info, "value_changed_connections")
	GFControlValueAdapter.disconnect_value_changed_handles(connections)

	var control_ref: WeakRef = _variant_to_weak_ref(GFVariantData.get_option_value(info, "control_ref"))
	var control: Control = _INSTANCE_GUARD._get_live_control_from_ref(control_ref)
	var tree_exited_callable: Callable = _variant_to_callable(GFVariantData.get_option_value(info, "tree_exited_callable"))
	if (
		is_instance_valid(control)
		and tree_exited_callable.is_valid()
		and control.tree_exited.is_connected(tree_exited_callable)
	):
		control.tree_exited.disconnect(tree_exited_callable)


## 将 WeakRef Variant 收窄为 WeakRef；其他类型返回 null。
## [br]
## @api private
func _variant_to_weak_ref(value: Variant) -> WeakRef:
	if value is WeakRef:
		var control_ref: WeakRef = value
		return control_ref
	return null


## 将 Callable Variant 收窄为 Callable；其他类型返回无效 Callable。
## [br]
## @api private
func _variant_to_callable(value: Variant) -> Callable:
	if value is Callable:
		var callable: Callable = value
		return callable
	return Callable()


# --- 信号处理函数 ---

## 只转发仍登记字段的变更，发信号时重新读取当前字段值，避免使用连接时的旧值。
## [br]
## @api private
func _on_field_changed(key: StringName) -> void:
	var info: Dictionary = _get_field_info(key)
	if info.is_empty() or GFVariantData.get_option_int(info, "refresh_depth") > 0:
		return
	var current: Variant = get_field_value(key)
	if info.has("projected_value"):
		if (
			is_same(
				current,
				info["projected_value"]
			)
			or (
				typeof(current) == typeof(info["projected_value"])
				and current == info["projected_value"]
			)
		):
			return
		var _removed: bool = info.erase("projected_value")
	field_changed.emit(key, current)
