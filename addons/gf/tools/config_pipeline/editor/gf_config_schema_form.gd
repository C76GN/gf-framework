@tool

# 编辑独立工作草稿中的 Schema；所有控件共用标准 Resource 字段，不另建规则模型。
extends VBoxContainer


# --- 信号 ---

## 草稿中的结构或字段已改变。
## [br]
## @api framework_internal
signal changed()


# --- 私有变量 ---

## 当前独立工作草稿；引用目标候选只取自该草稿的来源，不查询磁盘表。
## [br]
## @api private
var _profile: GFConfigPipelineProfile

## 当前编辑来源；configure 替换后会移除旧表单，旧控件不能继续修改原来源。
## [br]
## @api private
var _source: GFConfigPipelineTableSource

## 选择字段、索引或引用集合；选项序号与 _definitions 的分支对应。
## [br]
## @api private
var _kind: OptionButton

## 当前集合的有序定义列表；列表索引直接对应草稿数组的位置。
## [br]
## @api private
var _list: ItemList

## 持有本次选中定义的编辑控件；重建时先移出树，使延迟回调失去写入资格。
## [br]
## @api private
var _form: VBoxContainer

## 展示显式 Schema 状态及默认值解析错误；错误输入不会覆盖草稿旧值。
## [br]
## @api private
var _status: Label


# --- Godot 生命周期方法 ---

## 构建仅操作草稿的定义列表与表单；实际来源由 configure 绑定，按钮执行前仍检查当前树归属。
## [br]
## @api private
func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name = "SchemaEditor"
	var toolbar: HBoxContainer = HBoxContainer.new()
	add_child(toolbar)
	_kind = OptionButton.new()
	_kind.name = "SchemaSection"
	for label: String in [
		GFEditorText.text("config_pipeline.fields"),
		GFEditorText.text("config_pipeline.indexes"),
		GFEditorText.text("config_pipeline.references"),
	]:
		_kind.add_item(label)
	toolbar.add_child(_kind)
	var _kind_connection: int = _kind.item_selected.connect(
		func(_index: int) -> void:
			_refresh_list()
	)
	_button(
		toolbar,
		"CreateSchema",
		GFEditorText.text("config_pipeline.create_empty_schema"),
		_create_schema
	)
	_button(
		toolbar,
		"AddDefinition",
		GFEditorText.text("config_pipeline.add"),
		_add_definition
	)
	_button(
		toolbar,
		"RemoveDefinition",
		GFEditorText.text("config_pipeline.delete_selected"),
		_remove_definition
	)
	_status = Label.new()
	add_child(_status)
	_list = ItemList.new()
	_list.name = "Definitions"
	_list.custom_minimum_size.y = 100
	add_child(_list)
	var _list_connection: int = _list.item_selected.connect(_show_definition)
	_form = VBoxContainer.new()
	add_child(_form)


# --- 框架内部方法 ---

## 绑定独立草稿的当前表；不会读取或保存来源文件。
## [br]
## @api framework_internal
## [br]
## @param profile: 草稿 Profile。
## [br]
## @param source: 当前来源。
func configure(profile: GFConfigPipelineProfile, source: GFConfigPipelineTableSource) -> void:
	_profile = profile
	_source = source
	_refresh_list()


# --- 私有/辅助方法 ---

## 仅接受仍属于当前表单树的存活控件；已移除或等待释放的控件不得写回捕获的资源。
## [br]
## @api private
func _can_edit(control: Node) -> bool:
	return (
		_source != null
		and is_inside_tree()
		and not is_queued_for_deletion()
		and is_instance_valid(control)
		and control.is_inside_tree()
		and not control.is_queued_for_deletion()
		and is_ancestor_of(control)
	)


## 清除旧控件并按当前集合重建列表；存在显式 Schema 时显示其整表规则。
## [br]
## @api private
func _refresh_list() -> void:
	_list.clear()
	_clear_form()
	var definitions: Array = _definitions()
	for index: int in range(definitions.size()):
		var resource: Resource = definitions[index]
		var property_name: String = [
			"field_name",
			"index_id",
			"reference_id",
		][_kind.selected]
		var _list_index: int = _list.add_item(
			"%d. %s"
			% [index + 1, str(resource.get(property_name)) if resource != null else GFEditorText.text("config_pipeline.empty_definition_delete_or_replace_it")]
		)
	_status.text = (GFEditorText.text("config_pipeline.no_explicit_schema_validate_and_copy_the_inferred") if _source == null or _source.schema == null else GFEditorText.text("config_pipeline.the_explicit_schema_takes_precedence_over_the_inferred"))
	if _source != null and _source.schema != null:
		for property_name: String in [
			"id_field",
			"require_unique_id",
			"allow_extra_fields",
			"coerce_values",
			"fail_on_coerce_error",
		]:
			_add_property(_source.schema, property_name)


## 返回当前 Schema 集合的原数组供增删；没有来源或 Schema 时返回独立空数组。
## [br]
## @api private
func _definitions() -> Array:
	if _source == null or _source.schema == null:
		return []
	match _kind.selected:
		0:
			return _source.schema.columns
		1:
			return _source.schema.indexes
		_:
			return _source.schema.references


## 为选中定义重建支持的字段编辑器；自定义校验规则保留原对象，仅提示转至 Inspector 编辑。
## [br]
## @api private
func _show_definition(index: int) -> void:
	_clear_form()
	var definitions: Array = _definitions()
	if index < 0 or index >= definitions.size():
		return
	var resource: Resource = definitions[index]
	if resource == null:
		_status.text = GFEditorText.text("config_pipeline.this_declaration_is_empty_delete_it_to_create")
		return
	if resource is GFConfigTableColumn:
		var column: GFConfigTableColumn = resource
		_add_property(column, "field_name")
		if column.type_definition == null:
			_add_property(column, "value_type")
		else:
			var structured_notice: Label = Label.new()
			structured_notice.name = "StructuredTypeNotice"
			structured_notice.text = GFEditorText.text("config_pipeline.uses_a_structured_type_declaration_edit_it_in")
			_form.add_child(structured_notice)
		for property_name: String in ["required", "allow_null",]:
			_add_property(resource, property_name)
		_add_json_default(resource)
		_button(
			_form,
			"AddRangeRule",
			GFEditorText.text("config_pipeline.add_range_rule"),
			func() -> void:
				column.validation_rules.append(GFConfigRangeValidationRule.new())
				changed.emit()
				_show_definition(index)
		)
		for rule: GFConfigValidationRule in column.validation_rules:
			if rule is GFConfigRangeValidationRule:
				for property_name: String in [
					"enabled",
					"has_minimum",
					"minimum",
					"inclusive_minimum",
					"has_maximum",
					"maximum",
					"inclusive_maximum",
				]:
					_add_property(rule, property_name)
			else:
				var rule_label: Label = Label.new()
				rule_label.text = GFEditorText.text("config_pipeline.custom_rule_retained_editable_in_the_profile_inspector") % (rule.get_class() if rule != null else GFEditorText.text("config_pipeline.empty_rule"))
				_form.add_child(rule_label)
	elif resource is GFConfigTableIndexDefinition:
		for property_name: String in [
			"index_id",
			"field_names",
			"unique",
			"allow_null_values",
		]:
			_add_property(resource, property_name)
	elif resource is GFConfigTableReference:
		var reference: GFConfigTableReference = resource
		for property_name: String in [
			"reference_id",
			"source_fields",
			"source_mode",
		]:
			_add_property(resource, property_name)
		_add_target_picker(reference)
		for property_name: String in [
			"target_fields",
			"required",
			"allow_null_values",
		]:
			_add_property(resource, property_name)


## 依据资源属性元数据绑定草稿字段；PackedStringArray 通过逗号分隔文本编辑，回调先核对控件归属。
## [br]
## @api private
func _add_property(resource: Resource, property_name: String) -> void:
	for property_info: Dictionary in resource.get_property_list():
		if GFVariantData.get_option_string(property_info, "name") != property_name:
			continue
		var field: GFEditorValueField = GFEditorValueField.new()
		field.name = property_name.to_pascal_case()
		var display_label: String = GFEditorText.text("config_pipeline.schema." + property_name)
		field.set_label(display_label)
		_form.add_child(field)
		var initial: Variant = resource.get(property_name)
		if initial is PackedStringArray:
			var words: PackedStringArray = initial
			field.set_label(display_label + GFEditorText.text("config_pipeline.comma_separated"))
			field.configure(
				{ "name": property_name, "type": TYPE_STRING },
				",".join(words)
			)
			var _words_connection: int = field.value_changed.connect(
				func(value: Variant) -> void:
					if not _can_edit(field):
						return
					var parts: PackedStringArray = GFVariantData.to_text(value).split(",", false)
					for part_index: int in range(parts.size()):
						parts[part_index] = parts[part_index].strip_edges()
					resource.set(property_name, parts)
					changed.emit()
			)
		else:
			field.configure(property_info, initial)
			var _value_connection: int = field.value_changed.connect(
				func(value: Variant) -> void:
					if not _can_edit(field):
						return
					resource.set(property_name, value)
					changed.emit()
			)
		return


## 默认值只在提交合法 JSON 后写入；解析失败或控件退休时保留资源原值。
## [br]
## @api private
func _add_json_default(resource: Resource) -> void:
	var label: Label = Label.new()
	label.text = GFEditorText.text("config_pipeline.default_value_json_press_enter_to_update_the")
	_form.add_child(label)
	var field: LineEdit = LineEdit.new()
	field.name = "DefaultValue"
	field.placeholder_text = GFEditorText.text("config_pipeline.default_value_json")
	field.text = JSON.stringify(resource.get("default_value"))
	_form.add_child(field)
	var _default_connection: int = field.text_submitted.connect(
		func(text: String) -> void:
			if not _can_edit(field):
				return
			var parser: JSON = JSON.new()
			if parser.parse(text) != OK:
				_status.text = GFEditorText.text("config_pipeline.invalid_json_the_draft_keeps_the_previous_default")
				return
			resource.set("default_value", parser.data)
			changed.emit()
			_status.text = GFEditorText.text("config_pipeline.default_value_applied_to_the_draft")
	)
	field.tooltip_text = GFEditorText.text("config_pipeline.enter_json_and_press_enter_to_apply_use")


## 从同一 Profile 的表及显式 Schema 提供引用目标建议；选中字段会替换为单字段目标，复合字段仍可手工编辑。
## [br]
## @api private
func _add_target_picker(reference: GFConfigTableReference) -> void:
	var picker: OptionButton = OptionButton.new()
	picker.name = "TargetTable"
	picker.add_item(GFEditorText.text("config_pipeline.choose_target_table"))
	for source: GFConfigPipelineTableSource in _profile.sources:
		if source == null:
			continue
		picker.add_item(String(source.get_table_key()))
		if source.get_table_key() == reference.target_table_name:
			picker.select(picker.item_count - 1)
	_form.add_child(picker)
	var _target_connection: int = picker.item_selected.connect(
		func(index: int) -> void:
			if not _can_edit(picker):
				return
			if index > 0:
				reference.target_table_name = StringName(picker.get_item_text(index))
				changed.emit()
				var selected: PackedInt32Array = _list.get_selected_items()
				if not selected.is_empty():
					_show_definition(selected[0])
	)
	var field_picker: OptionButton = OptionButton.new()
	field_picker.name = "TargetFieldSuggestion"
	field_picker.add_item(GFEditorText.text("config_pipeline.choose_target_field_edit_composite_fields_below"))
	for source: GFConfigPipelineTableSource in _profile.sources:
		if (
			source != null
			and source.get_table_key() == reference.target_table_name
			and source.schema != null
		):
			for column: GFConfigTableColumn in source.schema.columns:
				if column != null:
					field_picker.add_item(String(column.field_name))
	_form.add_child(field_picker)
	var _field_connection: int = field_picker.item_selected.connect(
		func(index: int) -> void:
			if not _can_edit(field_picker):
				return
			if index > 0:
				reference.target_fields = PackedStringArray([field_picker.get_item_text(index)])
				changed.emit()
				var selected: PackedInt32Array = _list.get_selected_items()
				if not selected.is_empty():
					_show_definition(selected[0])
	)


## 仅为尚无显式 Schema 的当前来源创建草稿定义；已有 Schema 不覆盖，也不保存文件。
## [br]
## @api private
func _create_schema() -> void:
	if _source == null or _source.schema != null:
		return
	_source.schema = GFConfigTableSchema.new()
	_source.schema.table_name = _source.get_table_key()
	_source.schema.require_unique_id = true
	_source.schema.coerce_values = true
	changed.emit()
	_refresh_list()


## 向当前类别追加空定义并选中它；修改直接作用于草稿，后续保存由工作台负责。
## [br]
## @api private
func _add_definition() -> void:
	if _source == null or _source.schema == null:
		return
	match _kind.selected:
		0:
			_source.schema.columns.append(GFConfigTableColumn.new())
		1:
			_source.schema.indexes.append(GFConfigTableIndexDefinition.new())
		2:
			_source.schema.references.append(GFConfigTableReference.new())
	changed.emit()
	_refresh_list()
	_list.select(_list.item_count - 1)
	_show_definition(_list.item_count - 1)


## 删除列表选中项对应的草稿数组元素；重建表单以撤销旧控件对该定义的写入入口。
## [br]
## @api private
func _remove_definition() -> void:
	var selected: PackedInt32Array = _list.get_selected_items()
	if selected.is_empty():
		return
	_definitions().remove_at(selected[0])
	changed.emit()
	_refresh_list()


## 先移出表单树再排队释放控件，使 _can_edit 在实际释放前就拒绝其旧回调。
## [br]
## @api private
func _clear_form() -> void:
	for child: Node in _form.get_children():
		_form.remove_child(child)
		child.queue_free()


## 为草稿操作创建按钮；只有按钮仍在当前编辑树且来源有效时才调用捕获的操作。
## [br]
## @api private
func _button(
	parent: Node,
	node_name: String,
	text: String,
	callback: Callable
) -> void:
	var button: Button = Button.new()
	button.name = node_name
	button.text = text
	parent.add_child(button)
	var _connection: int = button.pressed.connect(
		func() -> void:
			if _can_edit(button):
				callback.call()
	)
