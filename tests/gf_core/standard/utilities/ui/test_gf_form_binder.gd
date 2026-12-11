## 测试 GFControlValueAdapter 与 GFFormBinder 的通用 Control 值读写。
extends GutTest


class DeferredValueControl extends Control:
	signal value_changed(value: int)
	var _value: int = 0


	func get_value() -> int:
		return _value


	func set_value(next: int) -> void:
		_value = next
		value_changed.emit.call_deferred(next)


	func try_set_silently(next: Variant) -> bool:
		if not next is int:
			return false
		_value = next
		return true


# --- 私有变量 ---

var _controls: Array[Control] = []
var _binders: Array[GFFormBinder] = []


# --- Godot 生命周期方法 ---

func after_each() -> void:
	for binder: GFFormBinder in _binders:
		binder.clear()
	_binders.clear()
	for control: Control in _controls:
		if is_instance_valid(control):
			control.free()
	_controls.clear()


# --- 测试方法 ---

func test_option_button_uses_selected_index_not_button_pressed() -> void:
	var option: OptionButton = OptionButton.new()
	_track_control(option)
	option.add_item("Low")
	option.add_item("High")

	assert_true(
		GFControlValueAdapter.set_value(option, 1),
		"OptionButton 应支持写入 selected。"
	)
	assert_eq(
		GFVariantData.to_int(GFControlValueAdapter.get_value(option)),
		1,
		"OptionButton 应读取 selected 索引。"
	)


func test_form_binder_reads_and_writes_common_controls() -> void:
	var binder: GFFormBinder = _make_binder()
	var name_edit: LineEdit = LineEdit.new()
	var enabled_check: CheckBox = CheckBox.new()
	_track_control(name_edit)
	_track_control(enabled_check)

	binder.bind_field(&"name", name_edit)
	binder.bind_field(&"enabled", enabled_check)
	binder.write_values({ "name": "Player", "enabled": true, })

	var values: Dictionary = binder.read_values()

	assert_eq(
		GFVariantData.get_option_string(values, &"name"),
		"Player",
		"表单绑定应读取 LineEdit 文本。"
	)
	assert_true(
		GFVariantData.get_option_bool(values, &"enabled"),
		"表单绑定应读取 BaseButton 状态。"
	)


func test_form_binder_emits_field_changed_from_control_signal() -> void:
	var binder: GFFormBinder = _make_binder()
	var name_edit: LineEdit = LineEdit.new()
	_track_control(name_edit)
	binder.bind_field(&"name", name_edit)
	watch_signals(binder)

	name_edit.text = "Changed"
	name_edit.text_changed.emit("Changed")

	assert_signal_emitted_with_parameters(
		binder,
		"field_changed",
		[&"name", "Changed"]
	)


func test_form_binder_rebind_disconnects_previous_signal_handlers() -> void:
	var binder: GFFormBinder = _make_binder()
	var name_edit: LineEdit = LineEdit.new()
	_track_control(name_edit)
	binder.bind_field(&"name", name_edit)
	binder.bind_field(&"name", name_edit)
	watch_signals(binder)

	name_edit.text = "Changed"
	name_edit.text_changed.emit("Changed")

	assert_signal_emit_count(
		binder,
		"field_changed",
		1
	)


func test_form_binder_unbind_disconnects_signal_handlers() -> void:
	var binder: GFFormBinder = _make_binder()
	var name_edit: LineEdit = LineEdit.new()
	_track_control(name_edit)
	binder.bind_field(&"name", name_edit)
	binder.unbind_field(&"name")
	watch_signals(binder)

	name_edit.text = "Changed"
	name_edit.text_changed.emit("Changed")

	assert_signal_emit_count(
		binder,
		"field_changed",
		0
	)


# --- 私有/辅助方法 ---

func _track_control(control: Control) -> void:
	_controls.append(control)


func _make_binder() -> GFFormBinder:
	var binder: GFFormBinder = GFFormBinder.new()
	_binders.append(binder)
	return binder


func test_deferred_custom_control_only_refreshes_with_an_explicit_silent_writer() -> void:
	var binder: GFFormBinder = _make_binder()
	var control: DeferredValueControl = DeferredValueControl.new()
	add_child(control)
	_track_control(control)
	binder.bind_field(&"custom", control)
	watch_signals(binder)
	assert_false(binder.refresh_field(&"custom", 7))
	assert_eq(
		control.get_value(),
		0
	)
	binder.bind_field(
		&"custom",
		control,
		null,
		control.try_set_silently
	)
	assert_true(binder.refresh_field(&"custom", 7))
	assert_false(binder.refresh_field(&"custom", "unsupported"))
	assert_eq(
		control.get_value(),
		7
	)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_signal_emit_count(
		binder,
		"field_changed",
		0
	)
	assert_true(binder.set_field_value(&"custom", 7))
	await get_tree().process_frame
	await get_tree().process_frame
	assert_signal_emitted_with_parameters(
		binder,
		"field_changed",
		[&"custom", 7]
	)
	assert_signal_emit_count(
		binder,
		"field_changed",
		1
	)


func test_model_refresh_is_silent_then_user_edits_are_delivered() -> void:
	var binder: GFFormBinder = _make_binder()
	var range_control: HSlider = HSlider.new()
	var check: CheckBox = CheckBox.new()
	var option: OptionButton = OptionButton.new()
	option.add_item("One")
	option.add_item("Two")
	for control: Control in [
		range_control,
		check,
		option,
	]:
		add_child(control)
		_track_control(control)
	binder.bind_field(&"amount", range_control)
	binder.bind_field(&"enabled", check)
	binder.bind_field(&"page", option)
	watch_signals(binder)
	assert_eq(
		binder.refresh_values(
			{
				"amount": 7,
				"enabled": true,
				"page": 1,
			}
		),
		3
	)
	assert_eq(
		binder.read_values(),
		{
			&"amount": 7.0,
			&"enabled": true,
			&"page": 1,
		}
	)
	assert_signal_emit_count(
		binder,
		"field_changed",
		0
	)
	range_control.value = 6
	assert_signal_emit_count(
		binder,
		"field_changed",
		1
	)
	var replacement: CheckBox = CheckBox.new()
	_track_control(replacement)
	binder.bind_field(&"enabled", replacement)
	check.button_pressed = false
	assert_signal_emit_count(
		binder,
		"field_changed",
		1
	)


func test_silent_button_group_refresh_preserves_exclusivity_and_later_edits() -> void:
	var binder: GFFormBinder = _make_binder()
	var group: ButtonGroup = ButtonGroup.new()
	var a: CheckBox = CheckBox.new()
	var b: CheckBox = CheckBox.new()
	for button: CheckBox in [a, b]:
		button.button_group = group
		add_child(button)
		_track_control(button)
	b.button_pressed = true
	binder.bind_field(&"a", a)
	binder.bind_field(&"b", b)
	watch_signals(binder)
	watch_signals(group)
	assert_true(binder.refresh_field(&"a", true))
	assert_true(a.button_pressed)
	assert_false(b.button_pressed)
	assert_eq(
		group.get_pressed_button(),
		a
	)
	assert_eq(
		binder.refresh_values({ "b": true }),
		1
	)
	assert_false(a.button_pressed)
	assert_true(b.button_pressed)
	assert_signal_emit_count(
		binder,
		"field_changed",
		0
	)
	assert_signal_emit_count(
		group,
		"pressed",
		0
	)
	a.button_pressed = true
	assert_false(b.button_pressed)
	assert_true(a.button_pressed)
	assert_signal_emit_count(
		binder,
		"field_changed",
		2
	)


func test_shared_ranges_forward_native_keyboard_edits_after_silent_refresh() -> void:
	var binder: GFFormBinder = _make_binder()
	var a: HSlider = HSlider.new()
	var b: HSlider = HSlider.new()
	for slider: HSlider in [a, b]:
		add_child(slider)
		_track_control(slider)
	a.share(b)
	binder.bind_field(&"a", a)
	binder.bind_field(&"b", b)
	var changes: Dictionary = {}
	var record: Callable = func(field: StringName, value: Variant) -> void:
		changes[field] = value
	var _connected: int = binder.field_changed.connect(record)
	watch_signals(a)
	watch_signals(b)
	assert_true(binder.refresh_field(&"b", 100))
	assert_true(binder.refresh_field(&"a", 10))
	assert_eq(b.value, 10.0)
	assert_true(changes.is_empty())
	assert_signal_emit_count(
		a,
		"value_changed",
		0
	)
	assert_signal_emit_count(
		b,
		"value_changed",
		0
	)
	b.grab_focus()
	await get_tree().process_frame
	var key: InputEventKey = InputEventKey.new()
	key.keycode = KEY_END
	key.physical_keycode = KEY_END
	key.pressed = true
	Input.parse_input_event(key)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_eq(
		changes,
		{ &"a": 100.0, &"b": 100.0 }
	)
	assert_signal_emit_count(
		a,
		"value_changed",
		1
	)
	assert_signal_emit_count(
		b,
		"value_changed",
		1
	)
	key.pressed = false
	Input.parse_input_event(key)
