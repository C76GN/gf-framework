@tool

# 项目创建器。一次按钮操作只创建新文件，不在页面中缓存写入计划。
extends VBoxContainer


# --- 常量 ---

## 只读接入示例使用与独立工程一致的启动模板。
## [br]
## @api private
const _TEMPLATES = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_templates.gd")

## 工程发布任务由编辑器持有，页面重新打开时可继续观察。
## [br]
## @api private
const _JOB = preload("res://addons/gf/tools/project_bootstrap/editor/gf_project_creation_job.gd")

## 编辑器中在途任务的位置。
## [br]
## @api private
const _JOB_NAME: String = "GFProjectCreationJob"

## 工作区说明文字样式。
## [br]
## @api private
const _UI = preload("res://addons/gf/kernel/editor/gf_editor_workspace_ui.gd")

## 与模式选择器顺序一致。
## [br]
## @api private
const _KINDS: PackedStringArray = [
	"project",
	"module",
	"model",
	"system",
	"command",
	"integration",
]

## 只在新工程模式下选择启动示例。
## [br]
## @api private
const _STARTERS: PackedStringArray = ["counter", "empty"]


# --- 私有变量 ---

## 宿主上下文，页面退休后不再接受创建动作。
## [br]
## @api private
var _context: GFEditorToolContext

## 本次创建类型。
## [br]
## @api private
var _kind: OptionButton

## 新工程的启动模板。
## [br]
## @api private
var _starter: OptionButton

## 仅供查看、选取和复制的接入示例。
## [br]
## @api private
var _example: TextEdit

## 目标路径和选择目录的按钮。
## [br]
## @api private
var _row: HBoxContainer

## 当前创建范围。
## [br]
## @api private
var _hint: Label

## 外部空目录、模块父目录或已有模块。
## [br]
## @api private
var _directory: LineEdit

## 模块或功能名称。
## [br]
## @api private
var _identifier: LineEdit

## 本次创建的结果和冲突位置。
## [br]
## @api private
var _result: Label

## 按创建范围切换文件系统和工程目录。
## [br]
## @api private
var _dialog: EditorFileDialog

## 发布期间禁用重复提交。
## [br]
## @api private
var _submit: Button


# --- Godot 回调方法 ---

## 构造类型选择、目录、名称和结果。
## [br]
## @api private
func _ready() -> void:
	_kind = OptionButton.new()
	_kind.name = "CreationKind"
	for kind: String in _KINDS:
		_kind.add_item(GFEditorText.text("project_bootstrap." + kind))
	var _kind_link: int = _kind.item_selected.connect(_select)
	add_child(_kind)
	_starter = OptionButton.new()
	_starter.name = "StartupTemplate"
	for starter: String in _STARTERS:
		_starter.add_item(GFEditorText.text("project_bootstrap." + starter))
	add_child(_starter)
	_hint = _UI.make_summary_label("")
	add_child(_hint)
	_example = TextEdit.new()
	_example.name = "IntegrationExample"
	_example.editable = false
	_example.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_example.custom_minimum_size.y = 240
	add_child(_example)
	_row = HBoxContainer.new()
	add_child(_row)
	_directory = LineEdit.new()
	_directory.name = "OutputDirectory"
	_directory.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_row.add_child(_directory)
	var browse: Button = Button.new()
	browse.text = GFEditorText.text("project_bootstrap.browse")
	var _browse_link: int = browse.pressed.connect(_choose)
	_row.add_child(browse)
	_identifier = LineEdit.new()
	_identifier.name = "LocalName"
	_identifier.placeholder_text = GFEditorText.text("project_bootstrap.name")
	add_child(_identifier)
	_submit = Button.new()
	_submit.name = "CreateFiles"
	_submit.text = GFEditorText.text("project_bootstrap.create")
	var _submit_link: int = _submit.pressed.connect(_create)
	add_child(_submit)
	_result = _UI.make_summary_label("")
	_result.name = "CreationResult"
	add_child(_result)
	_dialog = EditorFileDialog.new()
	_dialog.file_mode = EditorFileDialog.FILE_MODE_OPEN_DIR
	var _dialog_link: int = _dialog.dir_selected.connect(_select_directory)
	add_child(_dialog)
	_select(0)
	var job: _JOB = EditorInterface.get_base_control().get_node_or_null(_JOB_NAME) as _JOB
	if job != null and not job.is_queued_for_deletion():
		_observe(job)


## 卸载只解除订阅，编辑器继续持有正在写入的任务。
## [br]
## @api private
func _exit_tree() -> void:
	var job: _JOB = EditorInterface.get_base_control().get_node_or_null(_JOB_NAME) as _JOB
	if job != null and job.completed.is_connected(_project_finished):
		job.completed.disconnect(_project_finished)


# --- 框架内部方法 ---

## 更新工作区提供的宿主。
## [br]
## @api framework_internal
## [br]
## @param context: 当前编辑器上下文，置空时停止接收操作。
func set_editor_context(context: GFEditorToolContext) -> void:
	_context = context


## 工作区任务只聚焦页面。
## [br]
## @api framework_internal
## [br]
## @param action_id: 工作区注册的创建任务。
## [br]
## @return 任务是否已打开页面。
## [br]
## @schema return: Dictionary，含 ok:bool、status:String 和 message:String。
func run_workspace_task(action_id: String) -> Dictionary:
	var active: bool = _active() and action_id in ["", "new_project"]
	if active:
		_directory.grab_focus()
	return {
		"ok": active,
		"status": "wizard_opened" if active else "not_ready",
		"message": _hint.text if active else GFEditorText.text("project_bootstrap.not_ready"),
	}


# --- 私有/辅助方法 ---

## 宿主或页面已关闭时拒绝旧按钮触发的写入。
## [br]
## @api private
func _active() -> bool:
	return (
		Engine.is_editor_hint()
		and is_node_ready()
		and is_inside_tree()
		and not is_queued_for_deletion()
		and _context != null
		and is_instance_valid(_context.plugin)
		and _context.plugin.is_inside_tree()
		and not _context.plugin.is_queued_for_deletion()
	)


## 切换类型时不把外部目录带入当前项目。
## [br]
## @api private
func _select(index: int) -> void:
	_result.text = ""
	var kind: String = _KINDS[index]
	var guidance: bool = kind == "integration"
	_example.visible = guidance
	_row.visible = not guidance
	_submit.visible = not guidance
	_starter.visible = kind == "project"
	_identifier.visible = not guidance and kind != "project"
	if guidance:
		_example.text = _TEMPLATES.integration_example()
		_hint.text = GFEditorText.text("project_bootstrap.missing_source" if _example.text.is_empty() else "project_bootstrap.integration_hint")
	elif kind == "project":
		_directory.clear()
		_hint.text = GFEditorText.text("project_bootstrap.project_hint")
	elif kind == "module":
		_directory.text = "res://modules"
		_hint.text = GFEditorText.text("project_bootstrap.module_hint")
	else:
		if _directory.text == "res://modules" or not _directory.text.begins_with("res://"):
			_directory.clear()
		_hint.text = GFEditorText.text("project_bootstrap.script_hint")


## 目录选择只改变表单内容。
## [br]
## @api private
func _choose() -> void:
	_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM if _KINDS[_kind.selected] == "project" else EditorFileDialog.ACCESS_RESOURCES
	_dialog.popup_centered_ratio(0.65)


## 将明确选中的目录交给创建器。
## [br]
## @api private
func _select_directory(path: String) -> void:
	_directory.text = path


## 创建器返回结构化状态。只刷新当前项目新建的文件。
## [br]
## @api private
func _create() -> void:
	if not _active() or _submit.disabled:
		return
	var kind: String = _KINDS[_kind.selected]
	if kind == "integration":
		return
	var host: Control = EditorInterface.get_base_control()
	var running: Node = host.get_node_or_null(_JOB_NAME)
	if running != null:
		if running is _JOB and not running.is_queued_for_deletion():
			_observe(running as _JOB)
		else:
			_result.text = GFEditorText.text("project_bootstrap.not_ready")
		return
	var job: _JOB = _JOB.new()
	job.name = _JOB_NAME
	if not job.start(
		kind,
		_directory.text,
		_identifier.text,
		_STARTERS[_starter.selected]
	):
		job.free()
		_result.text = GFEditorText.text("project_bootstrap.write_failed")
		return
	host.add_child(job)
	_observe(job)


## 同一时刻只观察一个编辑器任务，重开页面也不能重复提交。
## [br]
## @api private
func _observe(job: _JOB) -> void:
	_submit.disabled = true
	_kind.disabled = true
	_starter.disabled = true
	_result.text = GFEditorText.text("project_bootstrap.creating")
	var _link: int = job.completed.connect(_project_finished, CONNECT_ONE_SHOT)


## 结果只交给仍在使用的页面。
## [br]
## @api private
func _project_finished(report: Dictionary) -> void:
	if not _active():
		return
	_submit.disabled = false
	_kind.disabled = false
	_starter.disabled = false
	_show_result(report)


## 提示创建位置和需要人工确认的路径。
## [br]
## @api private
func _show_result(report: Dictionary) -> void:
	var key: String = "ok" if report["ok"] else str(report["status"])
	_result.text = GFEditorText.text("project_bootstrap." + key) + "\n" + str(report["path"])
	var retained: Array = report["retained"]
	if not retained.is_empty():
		_result.text += "\n" + GFEditorText.text("project_bootstrap.retained") + "\n" + "\n".join(retained)
