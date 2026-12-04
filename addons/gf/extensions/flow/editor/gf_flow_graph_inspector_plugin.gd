@tool

# GF Flow Graph Inspector: 在 Inspector 中辅助检查资源化流程图。
extends EditorInspectorPlugin


# --- 常量 ---

## 编辑器流程图工具使用的Flow扩展ID常量。
## [br]
## @api private
const _FLOW_EXTENSION_ID: String = "gf.flow"

## 编辑器流程图工具使用的GFFlow流程图脚本路径常量。
## [br]
## @api private
const _GF_FLOW_GRAPH_SCRIPT_PATH: String = "res://addons/gf/extensions/flow/resources/gf_flow_graph.gd"

## 编辑器流程图工具使用的GF扩展settings脚本常量。
## [br]
## @api private
const _GF_EXTENSION_SETTINGS_SCRIPT = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")

## 编辑器流程图工具使用的脚本类型Inspector常量。
## [br]
## @api private
const _SCRIPT_TYPE_INSPECTOR = preload("res://addons/gf/kernel/core/gf_script_type_inspector.gd")


# --- Godot 回调方法 ---

func _can_handle(object: Object) -> bool:
	if not _GF_EXTENSION_SETTINGS_SCRIPT.is_extension_enabled(_FLOW_EXTENSION_ID):
		return false

	var resource: Resource = _get_resource_value(object)
	if resource == null:
		return false

	var flow_graph_script: Script = _get_flow_graph_script()
	var script: Script = _get_script_value(resource.get_script())
	return (
		flow_graph_script != null
		and script != null
		and _SCRIPT_TYPE_INSPECTOR.script_extends_or_equals(script, flow_graph_script)
	)


func _parse_begin(object: Object) -> void:
	var graph: Resource = _get_resource_value(object)
	if graph == null:
		return

	var root: VBoxContainer = VBoxContainer.new()
	root.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	root.name = "GFFlowGraphInspector"
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_custom_control(root)

	var header: HBoxContainer = HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(header)

	var title: Label = Label.new()
	title.text = GFEditorText.text("flow.gf_flow_graph")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var validate_button: Button = Button.new()
	validate_button.text = GFEditorText.text("flow.validate")
	validate_button.tooltip_text = GFEditorText.text("flow.validate_flow_graph_nodes_ports_and_connections")
	header.add_child(validate_button)

	var start_row: HBoxContainer = HBoxContainer.new()
	start_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(start_row)

	var start_label: Label = Label.new()
	start_label.text = GFEditorText.text("flow.start_node")
	start_label.custom_minimum_size = Vector2(72.0, 0.0)
	start_row.add_child(start_label)

	var start_option: OptionButton = OptionButton.new()
	start_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	start_option.tooltip_text = GFEditorText.text("flow.select_start_node_id_from_the_current_flow")
	start_row.add_child(start_option)
	_populate_start_options(start_option, graph)
	_connect_signal(
		start_option.item_selected,
		_on_start_node_selected.bind(start_option, graph),
		CONNECT_DEFERRED
	)

	var summary_label: Label = Label.new()
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART as TextServer.AutowrapMode
	root.add_child(summary_label)
	_update_summary(summary_label, graph)
	_connect_signal(
		validate_button.pressed,
		_on_validate_pressed.bind(summary_label, graph),
		CONNECT_DEFERRED
	)


# --- 私有/辅助方法 ---

## 构建起始节点下拉选项并选中当前起始节点。
## [br]
## @api private
func _populate_start_options(option: OptionButton, graph: Resource) -> void:
	option.clear()
	option.add_item(
		GFEditorText.text("flow.not_set"),
		0
	)
	option.set_item_metadata(0, &"")
	option.select(0)

	var editor_model: GFFlowGraphEditorModel = GFFlowGraphEditorModel.new()
	var catalog: Dictionary = editor_model.build_editor_catalog(graph)
	var nodes: Array = GFVariantData.get_option_array(catalog, "nodes")
	if nodes.is_empty():
		return

	var entries: Array[Dictionary] = []
	for node_variant: Variant in nodes:
		var node: Dictionary = GFVariantData.as_dictionary(node_variant)
		if node.is_empty():
			continue
		var node_id: StringName = GFVariantData.get_option_string_name(
			node,
			"node_id",
			&""
		)
		if node_id == &"":
			continue
		entries.append(
			{
				"node_id": node_id,
				"display_name": GFVariantData.get_option_string(
					node,
					"display_name",
					String(node_id)
				),
			}
		)

	entries.sort_custom(
		func(left: Dictionary, right: Dictionary) -> bool:
			return (GFVariantData.get_option_string(left, "display_name") < GFVariantData.get_option_string(right, "display_name"))
	)

	var current_start: StringName = GFVariantData.to_string_name(
		GFObjectPropertyTools.read_property(
			graph,
			NodePath("start_node_id")
		)
	)
	for index: int in range(entries.size()):
		var entry: Dictionary = entries[index]
		option.add_item(
			GFVariantData.get_option_string(entry, "display_name"),
			index + 1
		)
		option.set_item_metadata(
			index + 1,
			entry["node_id"]
		)
		if entry["node_id"] == current_start:
			option.select(index + 1)


## 读取Flow流程图脚本。
## [br]
## @api private
func _get_flow_graph_script() -> Script:
	if not ResourceLoader.exists(_GF_FLOW_GRAPH_SCRIPT_PATH):
		return null
	var resource: Resource = load(_GF_FLOW_GRAPH_SCRIPT_PATH)
	return _get_script_value(resource)


## 通过撤销重做事务更新流程图起始节点。
## [br]
## @api private
func _set_start_node(graph: Resource, node_id: StringName) -> void:
	var old_value: StringName = GFVariantData.to_string_name(
		GFObjectPropertyTools.read_property(
			graph,
			NodePath("start_node_id")
		)
	)
	if old_value == node_id:
		return

	var undo_redo: EditorUndoRedoManager = EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(GFEditorText.text("flow.set_gf_flowgraph_start_node"))
	undo_redo.add_do_property(
		graph,
		"start_node_id",
		node_id
	)
	undo_redo.add_undo_property(
		graph,
		"start_node_id",
		old_value
	)
	undo_redo.commit_action()


## 生成校验摘要并更新 Inspector 文本与颜色。
## [br]
## @api private
func _update_summary(label: Label, graph: Resource) -> void:
	if label == null or graph == null:
		return

	var editor_model: GFFlowGraphEditorModel = GFFlowGraphEditorModel.new()
	var report: Dictionary = editor_model.build_editor_report(graph)
	var validation: Dictionary = GFVariantData.get_option_dictionary(report, "validation")
	label.text = (
		GFEditorText.text("flow.summary_and_next")
		% [
			GFEditorText.report(
				"flow",
				GFVariantData.get_option_string(report, "summary")
			),
			GFEditorText.report(
				"flow",
				GFVariantData.get_option_string(report, "next_action")
			),
		]
	)
	if GFVariantData.get_option_int(validation, "error_count") > 0:
		label.modulate = Color(
			1.0,
			0.45,
			0.35
		)
	elif GFVariantData.get_option_int(validation, "warning_count") > 0:
		label.modulate = Color(
			1.0,
			0.75,
			0.25
		)
	else:
		label.modulate = Color(
			0.55,
			0.9,
			0.65
		)


## 读取脚本值。
## [br]
## @api private
func _get_script_value(value: Variant) -> Script:
	if value is Script:
		var script: Script = value
		return script
	return null


## 读取资源值。
## [br]
## @api private
func _get_resource_value(value: Variant) -> Resource:
	if value is Resource:
		var resource: Resource = value
		return resource
	return null


## 连接signal。
## [br]
## @api private
func _connect_signal(
	source_signal: Signal,
	callback: Callable,
	flags: int = 0
) -> void:
	var connected: int = source_signal.connect(
		callback,
		flags as Object.ConnectFlags
	)
	if connected == OK:
		return


# --- 信号处理函数 ---

## 处理校验按钮并刷新 Inspector 摘要。
## [br]
## @api private
func _on_validate_pressed(summary_label: Label, graph: Resource) -> void:
	_update_summary(summary_label, graph)


## 处理起始节点选择并通过撤销重做更新资源。
## [br]
## @api private
func _on_start_node_selected(
	index: int,
	option: OptionButton,
	graph: Resource
) -> void:
	if graph == null:
		return

	var node_id: StringName = GFVariantData.to_string_name(option.get_item_metadata(index))
	_set_start_node(graph, node_id)
