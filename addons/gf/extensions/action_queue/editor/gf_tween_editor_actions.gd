@tool

# Tween 资源创建菜单和可复制绑定示例；所有文件写入由用户选择目标后触发。
extends RefCounted


# --- 常量 ---

## 为新资源构造当前样机对应的独立 move_by 预设步骤。
## [br]
## @api private
const _PRESETS_SCRIPT = preload("res://addons/gf/extensions/action_queue/editor/presets/gf_tween_authoring_presets.gd")


# --- 私有变量 ---

## 挂在编辑器根控件下的复用保存对话框；本动作负责在 cleanup 时排队释放。
## [br]
## @api private
var _dialog: EditorFileDialog = null

## 对话框子控件，选定新配置的 2D、UI 或 3D 样机；随对话框一起释放。
## [br]
## @api private
var _kind_picker: OptionButton = null

## 对话框中的保存反馈标签；拒绝目标或保存失败时更新并重新显示对话框。
## [br]
## @api private
var _error_label: Label = null


# --- 框架内部方法 ---

## 贡献创建资源菜单，不创建资源或修改项目设置。
## [br]
## @api framework_internal
## [br]
## @return: 编辑器宿主菜单贡献。
## [br]
## @schema return: Array[Dictionary]，每项包含 id: StringName、label/section: String。
func get_menu_entries() -> Array[Dictionary]:
	return [
		{
			"id": &"create_tween_config",
			"label": "@gf:action_queue.create_tween_configuration",
			"section": "@gf:action_queue.create",
		},
	]


## 显示创建对话框；相同入口重复调用复用对话框。
## [br]
## @api framework_internal
## [br]
## @param action_id: 仅处理 create_tween_config。
func handle_menu_action(action_id: StringName) -> void:
	if action_id != &"create_tween_config":
		return
	if not is_instance_valid(_dialog):
		_dialog = EditorFileDialog.new()
		_dialog.name = "GFTweenCreateDialog"
		_dialog.title = GFEditorText.text("action_queue.create_tween_configuration_new_file")
		_dialog.file_mode = EditorFileDialog.FILE_MODE_SAVE_FILE
		_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		_dialog.add_filter(
			"*.tres",
			GFEditorText.text("action_queue.tween_configuration")
		)
		_dialog.current_file = "new_tween.tres"
		_kind_picker = OptionButton.new()
		for label: String in [
			GFEditorText.text("action_queue.2d_movement_offset"),
			GFEditorText.text("action_queue.ui_movement_offset"),
			GFEditorText.text("action_queue.3d_movement_offset"),
		]:
			_kind_picker.add_item(label)
		_dialog.get_vbox().add_child(_kind_picker)
		_error_label = Label.new()
		_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_dialog.get_vbox().add_child(_error_label)
		var _connected: int = _dialog.file_selected.connect(_on_file_selected)
		EditorInterface.get_base_control().add_child(_dialog)
	_error_label.text = GFEditorText.text("action_queue.the_new_configuration_uses_the_selected_preview_target")
	_dialog.popup_centered_ratio(0.6)


## 对称释放菜单持有的界面。
## [br]
## @api framework_internal
func cleanup() -> void:
	if is_instance_valid(_dialog):
		_dialog.queue_free()
	_dialog = null
	_kind_picker = null
	_error_label = null


## 按实际资源路径生成明确 target、host 与取消所有权的绑定示例。
## [br]
## @api framework_internal
## [br]
## @param resource_path: 已保存的独立 res:// 资源路径；其他值使用占位路径。
## [br]
## @return: 供项目复制使用的 GDScript 文本。
static func make_binding_example(resource_path: String) -> String:
	var path: String = (resource_path if resource_path.begins_with("res://") and not resource_path.contains("::") else "res://path/to/tween.tres")
	return ("extends Node\n\n@export var target: Node\n@export var tween_config: GFTweenActionConfig = preload(%s)\nvar _execution: GFActionExecution\n\nfunc _ready() -> void:\n\tif target == null or tween_config == null:\n\t\treturn\n\t_execution = tween_config.create_action(target, self).execute()\n\nfunc _exit_tree() -> void:\n\tif _execution != null:\n\t\t_execution.request_cancel()\n\t\t_execution = null\n" % JSON.stringify(path))


## 将创建动作中已明确选择的原生用途交给当前来源的弱会话缓存。
## 只通过共享目标目录复核；不添加资源元数据或永久用途关联，非法用途不覆盖已有选择。
## [br]
## @api framework_internal
## [br]
## @param config: 刚创建的原生配置资源。
## [br]
## @param kind: 0 为 2D、1 为 UI、2 为 3D；其他值拒绝。
## [br]
## @param registry: 可选隔离目录；null 使用编辑器共享目录。
## [br]
## @return: 当前来源仍保有已验证的明确用途时返回 true。
static func remember_created_preview(
	config: Resource,
	kind: int,
	registry: GFTweenPreviewRegistry = null
) -> bool:
	if (
		kind < 0
		or kind > 2
		or not is_instance_valid(config)
	):
		return false
	var selected_registry: GFTweenPreviewRegistry = (registry if registry != null else GFTweenPreviewRegistry.get_shared())
	var context: GFTweenPreviewContext = GFTweenPreviewContext.new()
	context.configure(config, selected_registry)
	for choice: Dictionary in context.get_choices():
		if choice["kind"] != kind or choice["supported"] != true:
			continue
		var id_value: Variant = choice.get("id")
		if not id_value is StringName:
			return false
		var target_id: StringName = id_value
		if not context.select_target(target_id):
			return false
		return selected_registry._get_selection(config).get("id") == target_id
	return false


# --- 信号处理函数 ---

## 保存前拒绝非项目路径、非 tres 后缀和已存在文件；保存成功后才扫描并打开新资源。
## 保存失败时保留对话框供重试；存在性检查不提供与其他文件写入者之间的原子互斥。
## [br]
## @api private
func _on_file_selected(path: String) -> void:
	if not is_instance_valid(_dialog) or not is_instance_valid(_kind_picker):
		return
	if (
		not path.begins_with("res://")
		or path != path.simplify_path()
		or ".." in path.trim_prefix("res://").split("/")
		or path.get_extension().to_lower() != "tres"
		or FileAccess.file_exists(path)
	):
		_error_label.text = GFEditorText.text("action_queue.choose_a_new_tres_path_inside_the_project")
		_dialog.popup_centered_ratio(0.6)
		return
	var config: GFTweenActionConfig = GFTweenActionConfig.new()
	config.steps = _PRESETS_SCRIPT.create_steps("move_by", _kind_picker.selected)
	var error: Error = ResourceSaver.save(
		config,
		path,
		ResourceSaver.FLAG_CHANGE_PATH
	)
	if error != OK:
		_error_label.text = GFEditorText.text("action_queue.save_failed") % error_string(error)
		_dialog.popup_centered_ratio(0.6)
		return
	config.take_over_path(path)
	if not remember_created_preview(config, _kind_picker.selected):
		push_warning("[GFTweenEditorActions][tween_editor_actions.preview_selection_not_retained] The configuration was saved, but its preview selection could not be retained; choose a preview target in the Inspector.")
	EditorInterface.get_resource_filesystem().scan()
	EditorInterface.edit_resource(config)
