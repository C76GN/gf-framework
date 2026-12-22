@tool

# 模块向导不修改旧的初始化表单。显式预览后才激活提交按钮。
extends VBoxContainer


# --- 常量 ---

## 预览和提交共享同一个规划器。
## [br]
## @api private
const _PLANNER = preload("res://addons/gf/tools/project_bootstrap/gf_module_scaffold.gd")

## 与下拉列表逐项对应。
## [br]
## @api private
const _MODES: Array[String] = [
	"declare",
	"start",
	"action",
	"wire",
]


# --- 私有变量 ---

## 外层工作区的生命周期检查。
## [br]
## @api private
var _active: Callable

## 读取本次明确选择的操作。
## [br]
## @api private
var _mode: OptionButton = OptionButton.new()

## 仅在初始声明中由用户明确授权。
## [br]
## @api private
var _grant: CheckBox = CheckBox.new()

## 项目声明的接收方根目录。
## [br]
## @api private
var _root: LineEdit = LineEdit.new()

## 用作文件名，不参与所有权推断。
## [br]
## @api private
var _id: LineEdit = LineEdit.new()

## 用户本次明确确认的入口，预览后变更将使计划失效。
## [br]
## @api private
var _entry: LineEdit = LineEdit.new()

## 应用按钮只对有效预览开放。
## [br]
## @api private
var _apply: Button = Button.new()

## 显示文件全文、许可、设置或故障范围。
## [br]
## @api private
var _summary: TextEdit = TextEdit.new()

## 一次提交后丢弃。
## [br]
## @api private
var _plan: Dictionary = {}


# --- Godot 生命周期方法 ---

## 初始化新入口所需的表单控件。
## [br]
## @api private
func _ready() -> void:
	_mode.add_item(GFEditorText.text("project_bootstrap.module_declare"))
	_mode.add_item(GFEditorText.text("project_bootstrap.module_start"))
	_mode.add_item(GFEditorText.text("project_bootstrap.module_action"))
	_mode.add_item(GFEditorText.text("project_bootstrap.module_wire"))
	if FileAccess.file_exists("res://.gf/project_contract.json"):
		_mode.select(2)
	add_child(_mode)
	_grant.text = GFEditorText.text("project_bootstrap.module_grant")
	add_child(_grant)
	_root.placeholder_text = GFEditorText.text("project_bootstrap.module_root")
	_id.placeholder_text = GFEditorText.text("project_bootstrap.module_name")
	_entry.placeholder_text = GFEditorText.text("project_bootstrap.module_entry")
	for field: LineEdit in [
		_root,
		_id,
		_entry,
	]:
		field.tooltip_text = field.placeholder_text
		add_child(field)
		var _changed: int = field.text_changed.connect(_invalidate.unbind(1))
	var _selected: int = _mode.item_selected.connect(_invalidate.unbind(1))
	var _granted: int = _grant.toggled.connect(_invalidate.unbind(1))
	var toolbar: HBoxContainer = HBoxContainer.new()
	add_child(toolbar)
	var preview_button: Button = Button.new()
	preview_button.text = GFEditorText.text("project_bootstrap.module_preview")
	toolbar.add_child(preview_button)
	var _preview_connected: int = preview_button.pressed.connect(_preview)
	_apply.text = GFEditorText.text("project_bootstrap.module_apply")
	toolbar.add_child(_apply)
	var _apply_connected: int = _apply.pressed.connect(_commit)
	_summary.editable = false
	_summary.custom_minimum_size.y = 200.0
	_summary.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	add_child(_summary)
	_invalidate()


# --- 私有/辅助方法 ---

## 根据当前模式只采纳可见字段。
## [br]
## @api private
func _invalidate() -> void:
	_grant.visible = _mode.selected == 0
	_root.visible = _mode.selected >= 2
	_id.visible = _root.visible
	_entry.visible = _mode.selected == 3
	_apply.disabled = true
	_plan = {}
	_summary.text = GFEditorText.text("project_bootstrap.module_help")


## 以当前表单重建项目请求，输入值不传给解释器。
## [br]
## @api private
func _request() -> Dictionary:
	return {
		"mode": _MODES[_mode.selected],
		"grant": _grant.visible and _grant.button_pressed,
		"root": _root.text.strip_edges() if _root.visible else "",
		"id": _id.text if _id.visible else "",
		"entry": _entry.text.strip_edges() if _entry.visible else "",
	}


## 保留分阶段的恢复指引与已写入路径。
## [br]
## @api private
func _result(report: Dictionary) -> String:
	var status: String = report["status"]
	var message: String = GFEditorText.text("project_bootstrap.module_rejected")
	match status:
		"ignored":
			message = GFEditorText.text("project_bootstrap.module_ignored")
		"settings_changed":
			message = GFEditorText.text("project_bootstrap.module_settings_changed")
		"manual":
			message = GFEditorText.text("project_bootstrap.module_manual")
		"unsaved":
			message = GFEditorText.text("project_bootstrap.module_unsaved")
		"write_failed", "unsupported":
			message = GFEditorText.text("project_bootstrap.module_write_failed")
		"settings_failed":
			message = GFEditorText.text("project_bootstrap.module_save_failed")
		"import_failed":
			message = GFEditorText.text("project_bootstrap.module_import_failed")
		"created":
			message = GFEditorText.text("project_bootstrap.module_created")
	return message + "\n" + JSON.stringify(report, "  ")


## 展示实际文件和跨模块引用，拒绝时不保留可提交的签名。
## [br]
## @api private
func _preview() -> void:
	if not _active.is_valid() or _active.call() != true:
		return
	_plan = _PLANNER.preview(_request())
	_apply.disabled = _plan.get("ok") != true
	if _apply.disabled:
		_summary.text = _result(_plan)
		return
	var lines: Array[String] = [GFEditorText.text("project_bootstrap.module_review")]
	var edges: Array = _plan["edges"]
	lines.append_array(edges)
	if _plan["main_scene"] != "":
		lines.append("application/run/main_scene = " + str(_plan["main_scene"]))
		var overrides: Array = _plan["main_scene_overrides"]
		if not overrides.is_empty():
			lines.append(GFEditorText.text("project_bootstrap.module_overrides"))
			lines.append_array(overrides)
	for path: String in _plan["files"]:
		lines.append("\n" + path)
		lines.append(_plan["files"][path])
	_summary.text = "\n".join(lines)


## 提交前复核工作区仍有效及选项未改变，项目代码不由编辑器接管。
## [br]
## @api private
func _commit() -> void:
	if (
		not _active.is_valid()
		or _active.call() != true
		or _plan.get("request") != _request()
	):
		_invalidate()
		return
	_apply.disabled = true
	var report: Dictionary = _PLANNER.apply(_plan)
	_plan = {}
	_summary.text = _result(report)
	var written: Array = report.get("written", [])
	if not written.is_empty():
		EditorInterface.get_resource_filesystem().scan()
