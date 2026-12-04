@tool

## GFEditorMultiPropertyField: 编辑器中多个对象的单属性暂存输入。
##
## 显示一致、混合、缺失与不兼容状态。枚举按值、位标志按掩码、向量按分量编辑。
## 输入不写对象；调用方将 prepare_changes 的结果交给 GFEditorPropertyBatchCommand。
## 目标在暂存期间使用弱引用，取消、重新配置和离树均丢弃草稿。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since 12.0.0
## [br]
## @layer kernel/editor
class_name GFEditorMultiPropertyField
extends VBoxContainer


# --- 信号 ---

## 草稿或选择状态变化后发出，不表示对象已写入。
## [br]
## @api public
## [br]
## @since 12.0.0
signal draft_changed()


# --- 常量 ---

## 读取属性声明、值和可写状态的工具脚本。
## [br]
## @api private
const _PROPERTY_TOOLS_SCRIPT = preload("res://addons/gf/kernel/core/gf_object_property_tools.gd")

## 用于渲染每个暂存分量输入控件的脚本。
## [br]
## @api private
const _VALUE_FIELD_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_value_field.gd")

## 显示各目标共有或部分设置的具名标志。
## [br]
## @api private
const _FLAGS_MENU_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_flags_menu.gd")

## 多分量向量按顺序读取和构造的属性名称。
## [br]
## @api private
const _VECTOR_COMPONENTS: Array[String] = [
	"x",
	"y",
	"z",
	"w",
]

## 当前控件支持编辑的标量和向量 Variant 类型。
## [br]
## @api private
const _SUPPORTED_TYPES: Array[int] = [
	TYPE_BOOL,
	TYPE_INT,
	TYPE_FLOAT,
	TYPE_STRING,
	TYPE_STRING_NAME,
	TYPE_NODE_PATH,
	TYPE_VECTOR2,
	TYPE_VECTOR2I,
	TYPE_VECTOR3,
	TYPE_VECTOR3I,
	TYPE_VECTOR4,
	TYPE_VECTOR4I,
]

## 需要按 x/y/z/w 分解显示的整数和浮点向量类型。
## [br]
## @api private
const _VECTOR_TYPES: Array[int] = [
	TYPE_VECTOR2,
	TYPE_VECTOR2I,
	TYPE_VECTOR3,
	TYPE_VECTOR3I,
	TYPE_VECTOR4,
	TYPE_VECTOR4I,
]


# --- 私有变量 ---

## 选择目标的弱引用；null 项表示 configure 收到的无效目标。
## [br]
## @api private
var _targets: Array[WeakRef] = []

## 当前共同编辑的直接属性名。
## [br]
## @api private
var _property: StringName = &""

## 配置时读取的属性声明，用于提交前比较属性 schema 是否变化。
## [br]
## @api private
var _property_info: Dictionary = {}

## 当前选择可编辑性与值一致性的显示状态。
## [br]
## @api private
var _status: String = "empty"

## 每个值或向量分量的初始值及混合标记。
## [br]
## @api private
var _components: Dictionary = {}

## 用户已勾选并修改的分量草稿；未出现的分量不会提交。
## [br]
## @api private
var _draft: Dictionary = {}

## 选择建立时全部目标都已设置的位，供菜单判断全选。
## [br]
## @api private
var _common_flags: int = 0

## 选择建立时至少一个目标已设置的位。
## [br]
## @api private
var _any_flags: int = 0

## 用户明确编辑过的位。草稿的 value 保存其中最后要求设置的位。
## [br]
## @api private
var _edited_flags: int = 0

## 当前状态说明标签，控件重建时替换。
## [br]
## @api private
var _status_label: Label = null

## 重建或重置输入期间为 true，用于忽略控件同步发出的信号。
## [br]
## @api private
var _updating: bool = false

## 每次重建控件递增，连接闭包用它过滤旧控件迟到的输入信号。
## [br]
## @api private
var _ui_generation: int = 0

## 控件离树后关闭输入处理，重新进入场景树时再开启。
## [br]
## @api private
var _accepting_input: bool = true


# --- Godot 生命周期方法 ---

## 进入树时清除组件输入状态并开放编辑输入。
## [br]
## @api private
func _enter_tree() -> void:
	_reset_component_inputs()
	_accepting_input = true


## 退出树时关闭输入、清空草稿并重置组件状态，然后通知草稿变化。
## [br]
## @api private
func _exit_tree() -> void:
	_accepting_input = false
	_draft.clear()
	_edited_flags = 0
	_reset_component_inputs()
	draft_changed.emit()


# --- 公共方法 ---

## 以去重后的目标重新建立选择，丢弃此前草稿；不保活目标。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param targets: 要共同编辑的对象；失效目标使整组不可编辑。
## [br]
## @param property: 直接属性名。
func configure(targets: Array[Object], property: StringName) -> void:
	_targets.clear()
	_property = property
	var seen: Dictionary = {}
	for target: Object in targets:
		if not is_instance_valid(target):
			_targets.append(null)
			continue
		var instance_id: int = target.get_instance_id()
		if seen.has(instance_id):
			continue
		seen[instance_id] = true
		_targets.append(weakref(target))
	cancel_edit()


## 取消草稿并重新读取仍然有效的选中对象，不写入任何属性。
## [br]
## @api public
## [br]
## @since 12.0.0
func cancel_edit() -> void:
	_draft.clear()
	_edited_flags = 0
	_components.clear()
	var selection: Dictionary = _inspect_selection()
	_status = _string_field(selection, "status")
	_property_info = _dictionary_field(selection, "property_info")
	var values: Array = _array_field(selection, "values")
	if _status == "uniform" or _status == "mixed":
		if _uses_flags_menu():
			_common_flags = -1
			_any_flags = 0
			for mask: int in values:
				_common_flags &= mask
				_any_flags |= mask
		var first_components: Array = _split_value(values[0])
		for index: int in range(first_components.size()):
			var component: String = "value" if first_components.size() == 1 else _VECTOR_COMPONENTS[index]
			var mixed: bool = false
			for value: Variant in values:
				var parts: Array = _split_value(value)
				if parts[index] != first_components[index]:
					mixed = true
			_components[component] = { "value": first_components[index], "mixed": mixed }
	_rebuild_controls()
	draft_changed.emit()


## 返回选择与暂存状态的独立副本；状态在配置、取消或准备提交时重新检查。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @return 选择摘要，不包含对象引用。
## [br]
## @schema return: Dictionary 包含 status（empty/invalid/missing/incompatible/readonly/unsupported/uniform/mixed）、property: StringName、target_count: int、dirty: bool、components: Dictionary；各分量包含 value: Variant 标量值、mixed: bool、edited: bool。
func get_snapshot() -> Dictionary:
	var components: Dictionary = _components.duplicate(true)
	for key: Variant in components:
		var entry: Dictionary = _dictionary_field(components, key)
		entry["edited"] = _draft.has(key)
		components[key] = entry
	return {
		"status": _status,
		"property": _property,
		"target_count": _targets.size(),
		"dirty": not _draft.is_empty(),
		"components": components,
	}


## 再次验证目标和属性声明，生成只包含已编辑分量的批量命令输入，不执行写入。
## 未编辑分量在执行时由命令读取当前值；任一失效、缺失或不兼容目标使整批失败。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @return 准备结果。返回 changes 的目标引用由调用方负责释放或移交给命令历史。
## [br]
## @schema return: Dictionary 包含 ok: bool、error: Error、status: String、changes: Array[Dictionary]；每项包含 target: Object、new_value: Variant，及 property_name: StringName 或 property_path: NodePath。
func prepare_changes() -> Dictionary:
	var selection: Dictionary = _inspect_selection()
	var status: String = _string_field(selection, "status")
	var info: Dictionary = _dictionary_field(selection, "property_info")
	if status not in ["uniform", "mixed"] or not _same_schema(info, _property_info):
		if status in ["uniform", "mixed"]:
			status = "incompatible"
		_status = status
		_rebuild_controls()
		draft_changed.emit()
		return {
			"ok": false,
			"error": ERR_INVALID_DATA,
			"status": status,
			"changes": [],
		}
	var changes: Array[Dictionary] = []
	var values: Array = _array_field(selection, "values")
	var choice: bool = (
		_edited_flags != 0
		or (
			_int_field(info, "hint") == PROPERTY_HINT_ENUM
			and _int_field(info, "type") in [TYPE_INT, TYPE_STRING]
		)
	)
	var has_effect: bool = not choice
	for index: int in range(_targets.size()):
		var reference: WeakRef = _targets[index]
		var target_value: Variant = reference.get_ref()
		if not target_value is Object or not is_instance_valid(target_value):
			return {
				"ok": false,
				"error": ERR_INVALID_DATA,
				"status": "invalid",
				"changes": [],
			}
		var target: Object = target_value
		for component: String in _components:
			if not _draft.has(component):
				continue
			var new_value: Variant = _draft[component]
			if _edited_flags != 0:
				var current: int = values[index]
				new_value = _apply_flag_draft(current)
			if choice and values[index] != new_value:
				has_effect = true
			var change: Dictionary = { "target": target, "new_value": new_value }
			if component == "value":
				change["property_name"] = _property
			else:
				change["property_path"] = NodePath(String(_property) + ":" + component)
			changes.append(change)
	if not has_effect:
		changes.clear()
	return {
		"ok": true,
		"error": OK,
		"status": status,
		"changes": changes,
	}


# --- 私有/辅助方法 ---

## 重新读取全部弱引用目标的属性声明和值，判定缺失、只读、不兼容、混合或可编辑状态。
## 只接受声明类型与当前值类型一致的目标，并对向量属性拒绝带索引路径的属性名。
## [br]
## @api private
func _inspect_selection() -> Dictionary:
	var result: Dictionary = {
		"status": "empty",
		"property_info": {},
		"values": [],
	}
	if _targets.is_empty() or _property == &"":
		return result
	var values: Array = []
	var first_info: Dictionary = {}
	var state: String = "uniform"
	for reference: WeakRef in _targets:
		if reference == null:
			result["status"] = "invalid"
			return result
		var value: Variant = reference.get_ref()
		if not value is Object or not is_instance_valid(value):
			result["status"] = "invalid"
			return result
		var target: Object = value
		var info: Dictionary = _PROPERTY_TOOLS_SCRIPT.get_property_info(target, _property)
		if info.is_empty():
			result["status"] = "missing"
			return result
		if not _PROPERTY_TOOLS_SCRIPT.is_property_writable(info):
			result["status"] = "readonly"
			return result
		if first_info.is_empty():
			first_info = info
		elif not _same_schema(first_info, info):
			result["status"] = "incompatible"
			return result
		var property_value: Variant = target.get(_property)
		if typeof(property_value) != _int_field(info, "type"):
			result["status"] = "incompatible"
			return result
		if not values.is_empty() and values[0] != property_value:
			state = "mixed"
		values.append(property_value)
	var value_type: int = _int_field(first_info, "type")
	var indexed_name_unsupported: bool = String(_property).contains(":") or String(_property).contains("/")
	if (
		value_type not in _SUPPORTED_TYPES
		or (
			value_type in _VECTOR_TYPES
			and indexed_name_unsupported
		)
	):
		state = "unsupported"
	return {
		"status": state,
		"property_info": first_info,
		"values": values,
	}


## 仅当两份非空属性声明的 type、hint 和 hint_string 全部相同时视为同一编辑 schema。
## [br]
## @api private
func _same_schema(first: Dictionary, second: Dictionary) -> bool:
	for key: String in [
		"type",
		"hint",
		"hint_string",
	]:
		if first.get(key) != second.get(key):
			return false
	return not first.is_empty() and not second.is_empty()


## 普通整数位标志有独立的逐位草稿，其他整数提示沿用标量输入。
## [br]
## @api private
func _uses_flags_menu() -> bool:
	return _int_field(_property_info, "type") == TYPE_INT and _int_field(_property_info, "hint") == PROPERTY_HINT_FLAGS


## 保留目标当前的未编辑位，将草稿内的设置与清除意图合并到该值中。
## [br]
## @api private
func _apply_flag_draft(current: int) -> int:
	return (current & ~_edited_flags) | _int_field(_draft, "value")


## 递增 UI 代次并重建状态标签与分量输入行，将每个控件信号绑定到本代次。
## 重建期间 `_updating` 保持开启，避免初始化值触发草稿更新。
## [br]
## @api private
func _rebuild_controls() -> void:
	_updating = true
	_ui_generation += 1
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	_status_label = Label.new()
	_status_label.name = "MultiPropertyStatus"
	_status_label.text = _status_text()
	add_child(_status_label)
	if _status in ["uniform", "mixed"] and _uses_flags_menu():
		var row: HBoxContainer = HBoxContainer.new()
		var label: Label = Label.new()
		label.text = String(_property)
		row.add_child(label)
		var menu: _FLAGS_MENU_SCRIPT = _FLAGS_MENU_SCRIPT.new(_string_field(_property_info, "hint_string"))
		menu.name = "Component_value"
		menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		menu.set_masks(_common_flags, _any_flags)
		row.add_child(menu)
		add_child(row)
		var _connected: int = menu.flag_toggled.connect(_on_flag_toggled.bind(menu, _ui_generation))
	elif _status in ["uniform", "mixed"]:
		for component: String in _components:
			var entry: Dictionary = _dictionary_field(_components, component)
			var row: HBoxContainer = HBoxContainer.new()
			var enabled: CheckBox = CheckBox.new()
			enabled.name = "Edit_" + component
			enabled.text = GFEditorText.text("editor.common.edit")
			enabled.button_pressed = _draft.has(component)
			row.add_child(enabled)
			var field: GFEditorValueField = _VALUE_FIELD_SCRIPT.new()
			field.name = "Component_" + component
			var info: Dictionary = _property_info.duplicate(true)
			var component_value: Variant = entry.get("value")
			if component != "value":
				info = { "name": component, "type": typeof(component_value) }
			field.configure(
				info,
				_draft.get(component, component_value)
			)
			if entry.get("mixed") == true and not _draft.has(component):
				enabled.disabled = field.show_mixed_enum()
			field.set_label(component if component != "value" else String(_property))
			row.add_child(field)
			var label: Label = Label.new()
			label.text = GFEditorText.text("editor.multi_property_field.mixed") if entry.get("mixed") == true else GFEditorText.text("editor.multi_property_field.uniform")
			row.add_child(label)
			add_child(row)
			var _value_connection: int = field.value_changed.connect(
				_on_component_value_changed.bind(
					component,
					enabled,
					_ui_generation
				)
			)
			var _toggle_connection: int = enabled.toggled.connect(
				_on_component_toggled.bind(
					component,
					field,
					_ui_generation
				)
			)
	_updating = false


## 将现有分量输入恢复为读取值，并无信号地清除对应编辑勾选框。
## [br]
## @api private
func _reset_component_inputs() -> void:
	_updating = true
	for component: String in _components:
		var entry: Dictionary = _dictionary_field(_components, component)
		var field_node: Node = find_child(
			"Component_" + component,
			true,
			false
		)
		var requires_choice: bool = false
		if field_node is GFEditorValueField:
			var field: GFEditorValueField = field_node
			field.set_value(entry.get("value"))
			if entry.get("mixed") == true:
				requires_choice = field.show_mixed_enum()
		elif field_node is _FLAGS_MENU_SCRIPT:
			var menu: _FLAGS_MENU_SCRIPT = field_node
			menu.set_masks(_common_flags, _any_flags)
		var checkbox_node: Node = find_child(
			"Edit_" + component,
			true,
			false
		)
		if checkbox_node is CheckBox:
			var checkbox: CheckBox = checkbox_node
			checkbox.set_pressed_no_signal(false)
			checkbox.disabled = requires_choice
	_updating = false


## 将内部选择状态映射为控件显示的中文状态提示。
## 未显式列出的状态使用一致值提示。
## [br]
## @api private
func _status_text() -> String:
	if _status in ["uniform", "mixed"] and _uses_flags_menu():
		return GFEditorText.text("editor.multi_property_field.select_the_flags_to_set_or_clear")
	match _status:
		"empty":
			return GFEditorText.text("editor.multi_property_field.select_resources_and_a_property")
		"invalid":
			return GFEditorText.text("editor.multi_property_field.the_selection_contains_an_invalid_target_editing_is")
		"missing":
			return GFEditorText.text("editor.multi_property_field.some_selected_targets_lack_this_property_editing_is")
		"incompatible":
			return GFEditorText.text("editor.multi_property_field.the_property_types_or_editor_hints_are_incompatible")
		"readonly":
			return GFEditorText.text("editor.multi_property_field.this_property_is_read_only")
		"unsupported":
			return GFEditorText.text("editor.multi_property_field.this_type_is_display_only_multi_edit_supports")
		"mixed":
			return GFEditorText.text("editor.multi_property_field.mixed_values_only_checked_values_or_components_will")
		_:
			return GFEditorText.text("editor.multi_property_field.uniform_values_only_checked_values_or_components_will")


## 将支持的 Vector2/3/4 整数或浮点向量展开为分量数组，其余值包装为单元素数组。
## [br]
## @api private
func _split_value(value: Variant) -> Array:
	if value is Vector2:
		var vector: Vector2 = value
		return [vector.x, vector.y]
	if value is Vector2i:
		var vector: Vector2i = value
		return [vector.x, vector.y]
	if value is Vector3:
		var vector: Vector3 = value
		return [
			vector.x,
			vector.y,
			vector.z,
		]
	if value is Vector3i:
		var vector: Vector3i = value
		return [
			vector.x,
			vector.y,
			vector.z,
		]
	if value is Vector4:
		var vector: Vector4 = value
		return [
			vector.x,
			vector.y,
			vector.z,
			vector.w,
		]
	if value is Vector4i:
		var vector: Vector4i = value
		return [
			vector.x,
			vector.y,
			vector.z,
			vector.w,
		]
	return [value]


## 从字典取出字典值并原样返回引用；键不存在或类型不符时返回新空字典。
## [br]
## @api private
func _dictionary_field(source: Dictionary, key: Variant) -> Dictionary:
	var value: Variant = source.get(key)
	if value is Dictionary:
		var dictionary: Dictionary = value
		return dictionary
	return {}


## 从字典取出数组值并原样返回引用；键不存在或类型不符时返回新空数组。
## [br]
## @api private
func _array_field(source: Dictionary, key: String) -> Array:
	var value: Variant = source.get(key)
	if value is Array:
		var array: Array = value
		return array
	return []


## 仅当字段值为 String 时返回该值，其余情况返回空字符串。
## [br]
## @api private
func _string_field(source: Dictionary, key: String) -> String:
	var value: Variant = source.get(key)
	if value is String:
		var text: String = value
		return text
	return ""


## 仅当字段值为 int 时返回该值，其余情况返回 -1。
## [br]
## @api private
func _int_field(source: Dictionary, key: String) -> int:
	var value: Variant = source.get(key)
	if value is int:
		var number: int = value
		return number
	return -1


# --- 信号处理函数 ---

## 后一次操作覆盖重叠位的先前意图，其余位仍由每个目标在提交前提供。
## [br]
## @api private
func _on_flag_toggled(
	mask: int,
	enabled: bool,
	menu: _FLAGS_MENU_SCRIPT,
	generation: int
) -> void:
	if (
		_updating
		or not _accepting_input
		or generation != _ui_generation
	):
		return
	var set_bits: int = 0 if _edited_flags == 0 else _int_field(_draft, "value")
	_edited_flags |= mask
	_draft["value"] = (set_bits | mask) if enabled else (set_bits & ~mask)
	menu.set_masks(
		_apply_flag_draft(_common_flags),
		_apply_flag_draft(_any_flags)
	)
	draft_changed.emit()


## 接受当前控件代次的值变化，将分量加入草稿并自动勾选其编辑框。
## 重建、离树或过期控件发出的信号会被忽略。
## [br]
## @api private
func _on_component_value_changed(
	value: Variant,
	component: String,
	enabled: CheckBox,
	generation: int
) -> void:
	if (
		_updating
		or not _accepting_input
		or generation != _ui_generation
	):
		return
	_draft[component] = value
	enabled.disabled = false
	enabled.set_pressed_no_signal(true)
	draft_changed.emit()


## 接受当前控件代次的勾选变化；勾选时读取控件当前值，取消时移除对应草稿。
## 重建、离树或过期控件发出的信号会被忽略。
## [br]
## @api private
func _on_component_toggled(
	enabled: bool,
	component: String,
	field: GFEditorValueField,
	generation: int
) -> void:
	if (
		_updating
		or not _accepting_input
		or generation != _ui_generation
	):
		return
	if enabled:
		var value: Variant = field.get_value()
		if value == null:
			return
		_draft[component] = value
	else:
		var _erased: bool = _draft.erase(component)
	draft_changed.emit()
