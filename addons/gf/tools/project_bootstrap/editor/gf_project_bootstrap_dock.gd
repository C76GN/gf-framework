@tool

# 项目创建器。一次按钮操作只创建新文件，不在页面中缓存写入计划。
extends VBoxContainer


# --- 常量 ---

## 统一的创建入口。
## [br]
## @api private
const _GENERATOR = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_generator.gd")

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
]


# --- 私有变量 ---

## 宿主上下文，页面退休后不再接受创建动作。
## [br]
## @api private
var _context: GFEditorToolContext

## 本次创建类型。
## [br]
## @api private
var _kind: OptionButton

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

## 创建独立项目需要复制内核，文件发布放到工作线程。
## [br]
## @api private
var _worker: Thread = Thread.new()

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
	_hint = _UI.make_summary_label("")
	add_child(_hint)
	var row: HBoxContainer = HBoxContainer.new()
	add_child(row)
	_directory = LineEdit.new()
	_directory.name = "OutputDirectory"
	_directory.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_directory)
	var browse: Button = Button.new()
	browse.text = GFEditorText.text("project_bootstrap.browse")
	var _browse_link: int = browse.pressed.connect(_choose)
	row.add_child(browse)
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


## 页面卸载时等待本次发布完成，避免在工作线程仍写入时销毁上下文。
## [br]
## @api private
func _exit_tree() -> void:
	if _worker.is_started():
		_worker.wait_to_finish()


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
	_identifier.visible = index != 0
	if index == 0:
		_directory.clear()
		_hint.text = GFEditorText.text("project_bootstrap.project_hint")
	elif index == 1:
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
	_dialog.access = EditorFileDialog.ACCESS_FILESYSTEM if _kind.selected == 0 else EditorFileDialog.ACCESS_RESOURCES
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
	var report: Dictionary
	if kind == "project":
		if _worker.start(_GENERATOR.create.bind(kind, _directory.text)) != OK:
			_result.text = GFEditorText.text("project_bootstrap.write_failed")
			return
		_submit.disabled = true
		_kind.disabled = true
		_result.text = GFEditorText.text("project_bootstrap.creating")
		while _worker.is_alive():
			await get_tree().process_frame
		if not _worker.is_started():
			return
		report = _worker.wait_to_finish()
		_submit.disabled = false
		_kind.disabled = false
	else:
		report = _GENERATOR.create(
			kind,
			_directory.text,
			_identifier.text
		)
	var key: String = "ok" if report["ok"] else str(report["status"])
	_result.text = GFEditorText.text("project_bootstrap." + key) + "\n" + str(report["path"])
	var retained: Array = report["retained"]
	if not retained.is_empty():
		_result.text += "\n" + GFEditorText.text("project_bootstrap.retained") + "\n" + "\n".join(retained)
	if kind != "project" and report["ok"]:
		EditorInterface.get_resource_filesystem().scan()
