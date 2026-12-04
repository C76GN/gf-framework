@tool

## GFFlowGraphDock: FlowGraph 图形化编辑与结构检查工作区页面。
##
## 为资源化流程图提供路径加载、GraphEdit 预览/连线、校验摘要、节点/连接清单
## 和通用自动布局；支持节点复制、粘贴、重复及已保存的资源模板，不提供业务节点库。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since 3.17.0
class_name GFFlowGraphDock
extends Control


# --- 枚举 ---

## 工具栏、原生 GraphEdit 快捷键和右键菜单共享的编辑操作。
## [br]
## @api private
enum _ClipboardOperation {
	COPY,
	CUT,
	PASTE,
	DUPLICATE,
}


# --- 常量 ---

## 编辑器流程图工具使用的默认布局选项常量。
## [br]
## @api private
const _DEFAULT_LAYOUT_OPTIONS: Dictionary = { "x_spacing": 280.0, "y_spacing": 160.0, }

## 编辑器流程图工具使用的默认节点颜色常量。
## [br]
## @api private
const _DEFAULT_NODE_COLOR: Color = Color(
	0.52,
	0.68,
	0.92
)

## 编辑器流程图工具使用的执行端口颜色常量。
## [br]
## @api private
const _EXECUTION_PORT_COLOR: Color = Color(
	0.95,
	0.78,
	0.38
)

## 编辑器流程图工具使用的侧栏面板最小宽度常量。
## [br]
## @api private
const _SIDE_PANEL_MIN_WIDTH: float = 320.0

## 编辑器流程图工具使用的详情最小高度常量。
## [br]
## @api private
const _DETAIL_MIN_HEIGHT: float = 112.0

## 编辑器流程图工具使用的GF编辑器工作区UI脚本常量。
## [br]
## @api private
const _GF_EDITOR_WORKSPACE_UI_SCRIPT: Script = preload("res://addons/gf/kernel/editor/gf_editor_workspace_ui.gd")


# --- 私有变量 ---

## 保存流程图编辑器内部的流程图。
## [br]
## @api private
var _graph: GFFlowGraph = null

## 保存流程图编辑器内部的流程图路径。
## [br]
## @api private
var _graph_path: String = ""

## 保存流程图编辑器内部的最近视图模型。
## [br]
## @api private
var _last_view_model: Dictionary = {}

## 保存流程图编辑器内部的节点控件byID。
## [br]
## @api private
var _node_controls_by_id: Dictionary = {}

## 保存流程图编辑器内部的节点IDby控件名称。
## [br]
## @api private
var _node_ids_by_control_name: Dictionary = {}

## 保存流程图编辑器内部的选中节点ID。
## [br]
## @api private
var _selected_node_id: StringName = &""

## 保存流程图编辑器内部的路径编辑。
## [br]
## @api private
var _path_edit: LineEdit = null

## 保存流程图编辑器内部的摘要标签。
## [br]
## @api private
var _summary_label: Label = null

## 保存流程图编辑器内部的空标签。
## [br]
## @api private
var _empty_label: Label = null

## 保存流程图编辑器内部的内容分割容器。
## [br]
## @api private
var _content_split: HSplitContainer = null

## 保存流程图编辑器内部的流程图编辑。
## [br]
## @api private
var _graph_edit: GraphEdit = null

## 保存流程图编辑器内部的树。
## [br]
## @api private
var _tree: Tree = null

## 保存流程图编辑器内部的详情文本框。
## [br]
## @api private
var _details: TextEdit = null

## 保存流程图编辑器内部的文件对话框。
## [br]
## @api private
var _file_dialog: FileDialog = null

## 保存流程图编辑器内部的编辑器上下文。
## [br]
## @api private
var _editor_context: GFEditorToolContext = null

## 保存流程图编辑器内部的命令会话。
## [br]
## @api private
var _command_session: GFEditorCommandSession = GFEditorCommandSession.new()

## 保存流程图编辑器内部的自动布局按钮。
## [br]
## @api private
var _auto_layout_button: Button = null

## 保存流程图编辑器内部的保存按钮。
## [br]
## @api private
var _save_button: Button = null

## 保存流程图编辑器内部的刷新待处理。
## [br]
## @api private
var _refresh_pending: bool = false

## 保存流程图编辑器内部的移动流程图。
## [br]
## @api private
var _move_graph: GFFlowGraph = null

## 保存流程图编辑器内部的恢复命令。
## [br]
## @api private
var _recovery_command: GFFlowGraphEditCommand = null

## 保存流程图编辑器内部的恢复按钮。
## [br]
## @api private
var _recovery_button: Button = null

## 保存流程图编辑器内部的最近编辑报告。
## [br]
## @api private
var _last_edit_report: Dictionary = {}

## 当前页面持有的独立复制包；可跨图使用，离树时释放，不写系统文本剪贴板。
## [br]
## @api private
var _clipboard: Dictionary = {}

## 每个复制操作对应的工具栏按钮，用于同步选择和权限状态。
## [br]
## @api private
var _clipboard_buttons: Dictionary = {}

## 说明当前选择或最近复制操作的短消息。
## [br]
## @api private
var _clipboard_status: Label = null

## 图形控件当前投影的资源身份，防止换图后沿用旧画布选择。
## [br]
## @api private
var _selection_graph: GFFlowGraph = null

## 每次资源、权限或结构变更后递增，使旧菜单与模板选择失效。
## [br]
## @api private
var _edit_generation: int = 0

## 有界右键菜单；打开时固定资源代次和当前选择。
## [br]
## @api private
var _clipboard_menu: PopupMenu = null

## 右键菜单所属的资源代次。
## [br]
## @api private
var _menu_generation: int = -1

## 打开右键菜单时的选择标识，迟到操作不能改为作用于另一组节点。
## [br]
## @api private
var _menu_selection: PackedStringArray = PackedStringArray()

## 右键粘贴将节点组左上角放在点击位置，单位为图画布坐标。
## [br]
## @api private
var _menu_paste_offset: Vector2 = Vector2.ZERO

## 独立的已保存节点模板选择器；不与图资源选择器共享请求。
## [br]
## @api private
var _template_dialog: FileDialog = null

## 打开模板选择器时捕获的资源与权限代次。
## [br]
## @api private
var _template_generation: int = -1

## 模板插入允许在空图设置起点的明确选项。
## [br]
## @api private
var _template_start: CheckButton = null

## 模板入口在没有编辑历史或图资源时不可用。
## [br]
## @api private
var _template_button: Button = null

## 当前用户编辑操作正在提交，阻止同步回调再次消费同一页面的复制或模板入口。
## [br]
## @api private
var _clipboard_busy: bool = false

## 打开模板选择器时冻结起点选项，迟到选择不读取另一请求的表单值。
## [br]
## @api private
var _template_requested_start: bool = false

## 当前页面所属窗口；隐藏窗口和隐藏页面都会撤销未完成的菜单与模板请求。
## [br]
## @api private
var _clipboard_window: Window = null

## 当前原生历史的共享失配与属性补偿状态；页面释放不清除其历史。
## [br]
## @api private
var _history_state: GFFlowEditorHistoryState = null

## 与共享状态对应的原生管理器弱身份，防止宿主原地换管理器后沿用旧历史资格。
## [br]
## @api private
var _history_manager: WeakRef = null

## 共享历史的持续提示，独立于复制、保存和结构校验结果。
## [br]
## @api private
var _history_status: Label = null

## 仅实际原生历史支持的显式重置入口。
## [br]
## @api private
var _history_reset_button: Button = null

## 展示真实共享范围并取得不可撤回清除的明确确认。
## [br]
## @api private
var _history_reset_dialog: ConfirmationDialog = null

## 原生历史资格令牌；取消、隐藏或来源变化即清空，不复用旧确认。
## [br]
## @api private
var _history_reset_token: Dictionary = {}

## 发起确认时的图弱身份，避免对话框延长资源生命周期。
## [br]
## @api private
var _history_reset_graph: WeakRef = null

## 发起确认时的宿主弱身份，不能借新上下文执行旧确认。
## [br]
## @api private
var _history_reset_context: WeakRef = null

## 发起确认时的共享历史弱身份，禁止跨历史清除。
## [br]
## @api private
var _history_reset_guard: WeakRef = null

## 发起确认时的页面代次；换图、刷新和可见性变化会撤销资格。
## [br]
## @api private
var _history_reset_generation: int = -1

## 已消费确认后的同步清除边界，阻止回调重新发起页面写操作。
## [br]
## @api private
var _history_reset_busy: bool = false

## 清除期间若宿主切换来源或撤销页面资格，结束反馈不能覆盖新页面。
## [br]
## @api private
var _history_reset_view_invalidated: bool = false

## 最近一次显式重置的用户反馈；共享锁态提示始终优先。
## [br]
## @api private
var _history_feedback: String = ""

## 完成反馈对应的有界纯值状态，区分同次延后通知与后来新增的原生动作。
## [br]
## @api private
var _history_feedback_state: Dictionary = {}


# --- Godot 生命周期方法 ---

func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name = "GFFlowTools"
	set_meta("gf_workspace_title_key", "flow.gf_flow_tools")
	_apply_page_root(self)
	_build_ui()
	refresh()


func _enter_tree() -> void:
	if not visibility_changed.is_connected(_on_clipboard_visibility_changed):
		var _visibility_error: Error = visibility_changed.connect(_on_clipboard_visibility_changed) as Error
	_clipboard_window = get_window()
	if _clipboard_window != null and not _clipboard_window.visibility_changed.is_connected(_on_clipboard_visibility_changed):
		var _window_error: Error = _clipboard_window.visibility_changed.connect(_on_clipboard_visibility_changed) as Error
	_connect_graph_changes()
	_bind_history_state()
	_update_edit_availability()


func _exit_tree() -> void:
	_invalidate_history_reset_request()
	_disconnect_history_state()
	if is_instance_valid(_clipboard_window) and _clipboard_window.visibility_changed.is_connected(_on_clipboard_visibility_changed):
		_clipboard_window.visibility_changed.disconnect(_on_clipboard_visibility_changed)
	_clipboard_window = null
	_edit_generation += 1
	_clipboard.clear()
	_selection_graph = null
	_menu_generation = -1
	_template_generation = -1
	_disconnect_graph_changes()
	_editor_context = null
	_move_graph = null
	_command_session.clear_history()


# --- 公共方法 ---

## 注入编辑器上下文；缺少有效 UndoRedo 管理器时只允许查看。
## 上下文撤销或页面离树会终止未提交拖动，不清空编辑器资源历史。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param context: 工作区提供的编辑器上下文；null 表示撤销编辑权限。
func set_editor_context(context: GFEditorToolContext) -> void:
	_invalidate_history_reset_request()
	_history_feedback = ""
	_history_feedback_state.clear()
	_edit_generation += 1
	_editor_context = context
	_move_graph = null
	refresh()


## 设置当前查看的 FlowGraph。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param graph: 流程图资源。
## [br]
## @param path: 可选资源路径。
func set_graph(graph: GFFlowGraph, path: String = "") -> void:
	if _has_pending_recovery() and graph != _graph:
		_show_details(_last_edit_report)
		return
	_invalidate_history_reset_request()
	_history_feedback = ""
	_history_feedback_state.clear()
	_disconnect_graph_changes()
	_edit_generation += 1
	_move_graph = null
	_last_edit_report.clear()
	_graph = graph
	var candidate_path: String = (
		path
		if not path.is_empty()
		else (
			graph.resource_path
			if graph != null
			else ""
		)
	)
	_graph_path = candidate_path if candidate_path.is_empty() or _is_project_resource_path(candidate_path) else ""
	if _path_edit != null:
		_path_edit.text = _graph_path
	_connect_graph_changes()
	refresh()
	_refresh_clipboard_feedback_for_graph()


## 设置并加载当前 FlowGraph 资源路径。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param path: `res://` 资源路径。
func set_graph_path(path: String) -> void:
	if _has_pending_recovery():
		_show_details(_last_edit_report)
		return
	_invalidate_history_reset_request()
	_history_feedback = ""
	_history_feedback_state.clear()
	_disconnect_graph_changes()
	_edit_generation += 1
	_move_graph = null
	_last_edit_report.clear()
	var candidate_path: String = path.strip_edges()
	_graph_path = candidate_path if _is_project_resource_path(candidate_path) else ""
	if _graph_path.is_empty():
		_graph = null
	if _path_edit != null:
		_path_edit.text = _graph_path
	_load_graph_from_path()
	_connect_graph_changes()
	refresh()
	_refresh_clipboard_feedback_for_graph()


## 刷新当前 FlowGraph 视图。
## [br]
## @api public
## [br]
## @since 3.17.0
func refresh() -> void:
	_build_ui()
	if _graph == null and not _graph_path.is_empty():
		_load_graph_from_path()
	_bind_history_state()
	_render_graph()
	_update_edit_availability()


## 获取最近一次 FlowGraph 视图模型。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @return: 视图模型字典副本。
## [br]
## @schema return: Dictionary，由 GFFlowGraphEditorModel.build_view_model() 生成的视图模型副本。
func get_last_view_model() -> Dictionary:
	return _last_view_model.duplicate(true)


# --- 框架内部方法 ---

## 接收从文件系统或素材浏览器明确选择的流程图。
## [br]
## @api framework_internal
## [br]
## @layer extensions/flow/editor
## [br]
## @param action_id: open_graph 负责切换目标。
## [br]
## @param paths: 一个已保存的流程图路径。
## [br]
## @return: 成功切换或被草稿恢复状态拒绝的结果。
## [br]
## @schema return: Dictionary，含 ok 和 message。
func receive_workspace_resources(action_id: String, paths: PackedStringArray) -> Dictionary:
	if (
		action_id == "open_graph"
		and paths.size() == 1
		and not _has_pending_recovery()
	):
		set_graph_path(paths[0])
		if _graph != null and _graph_path == paths[0]:
			return { "ok": true, "message": _graph_path }
	return { "ok": false, "message": GFEditorText.text("editor.tool_map.action_unavailable") }


## 接收当前资源命令的结果；旧页面命令不能覆盖新资源状态。
## [br]
## @api framework_internal
## [br]
## @param command: 当前图资源的编辑命令；读取完成后的 Flow 结果，补偿资格只来自底层事务报告。
func accept_flow_edit_result(command: GFFlowGraphEditCommand) -> void:
	if not is_inside_tree() or command.get_graph_for_editor() != _graph:
		return
	_last_edit_report = command.get_flow_edit_result()
	var transaction: Dictionary = GFVariantData.get_option_dictionary(_last_edit_report, "transaction")
	if _history_state == null:
		if GFVariantData.get_option_bool(transaction, "recovery_required"):
			_recovery_command = command
	if _recovery_command == command and not GFVariantData.get_option_bool(transaction, "recovery_required"):
		_recovery_command = null
	if not GFVariantData.get_option_bool(_last_edit_report, "ok"):
		var operation: StringName = GFVariantData.get_option_string_name(_last_edit_report, "operation")
		var reason: StringName = GFVariantData.get_option_string_name(_last_edit_report, "guard_reason")
		if operation == &"revert" and reason == &"source_mismatch":
			_set_status(
				_clipboard_status,
				GFEditorText.text("flow.undo_was_not_applied_because_the_flow_graph")
			)
		else:
			_set_status(
				_clipboard_status,
				GFEditorText.text("flow.the_edit_did_not_complete_check_the_error")
			)
	elif GFVariantData.get_option_string_name(_last_edit_report, "operation") == &"revert":
		_set_status(
			_clipboard_status,
			GFEditorText.text("flow.undo_applied_see_the_transaction_report_for_details")
		)
	elif GFVariantData.get_option_string_name(_last_edit_report, "operation") == &"recover":
		_set_status(
			_clipboard_status,
			GFEditorText.text("flow.property_recovery_completed_the_native_history_position_is")
		)
	_on_graph_changed()


# --- 私有/辅助方法 ---

## 图写操作同时遵守真实属性补偿欠账和原生共享历史锁；普通宿主保留既有提交协议。
## [br]
## @api private
func _can_edit() -> bool:
	return (
		_graph != null
		and is_inside_tree()
		and not is_queued_for_deletion()
		and _editor_context != null
		and is_instance_valid(_editor_context.undo_manager)
		and _history_binding_is_available()
		and not _has_pending_recovery()
		and not _history_operation_is_busy()
		and (
			_history_state == null
			or not _history_state.is_blocked()
		)
	)


## 保存当前完整内存图不创建历史动作；失配允许保存，半提交补偿和清除回调期间禁止保存。
## [br]
## @api private
func _can_save() -> bool:
	return (
		_graph != null
		and is_inside_tree()
		and not is_queued_for_deletion()
		and _editor_context != null
		and is_instance_valid(_editor_context.undo_manager)
		and _history_binding_is_available()
		and not _has_pending_recovery()
		and not _history_operation_is_busy()
	)


## 原生回调尚未结束或共享清除在途时不能读取可能半提交的图；静止失配不影响复制和保存。
## [br]
## @api private
func _history_operation_is_busy() -> bool:
	return (
		_history_reset_busy
		or (
			_history_state != null
			and GFVariantData.get_option_bool(
				_history_state.get_status(),
				"busy"
			)
		)
	)


## 读取真正待补偿命令；原生历史任务可以来自共享该历史的另一个页面。
## [br]
## @api private
func _get_recovery_command() -> GFFlowGraphEditCommand:
	if _recovery_command != null:
		var transaction: Dictionary = GFVariantData.get_option_dictionary(
			_recovery_command.get_flow_edit_result(),
			"transaction"
		)
		if GFVariantData.get_option_bool(transaction, "recovery_required"):
			return _recovery_command
		_recovery_command = null
	return _history_state.get_recovery_command() if _history_state != null else null


## 即使共享欠账当前没有可调用任务，也不能把不完整数据当作安全的复制或保存来源。
## [br]
## @api private
func _has_pending_recovery() -> bool:
	if _get_recovery_command() != null:
		return true
	return _history_state != null and GFVariantData.get_option_bool(
		_history_state.get_status(),
		"compensation_required"
	)


## 实际原生宿主必须具备可核实的当前共享状态；普通 Object 继续沿用原提交能力。
## [br]
## @api private
func _history_binding_is_available() -> bool:
	if _editor_context == null or not is_instance_valid(_editor_context.undo_manager):
		return _history_state == null
	if not _editor_context.undo_manager is EditorUndoRedoManager:
		return _history_state == null
	if (
		_history_state == null
		or _history_manager == null
		or _history_manager.get_ref() != _editor_context.undo_manager
	):
		return false
	var status: Dictionary = _history_state.get_status()
	if _graph == null or not GFVariantData.get_option_bool(status, "supported"):
		return false
	var manager: EditorUndoRedoManager = _editor_context.undo_manager
	return manager.get_object_history_id(_graph) == GFVariantData.get_option_int(
		status,
		"history_id",
		-1
	)


## 只为实际 EditorUndoRedoManager 绑定共享状态；未知宿主不被推测为可清除的原生历史。
## 旧历史仍有真实补偿时保留债务信息，不把该状态当作新上下文的操作授权。
## [br]
## @api private
func _bind_history_state() -> void:
	var graph: GFFlowGraph = _graph
	var context: GFEditorToolContext = _editor_context
	var generation: int = _edit_generation
	var candidate: GFFlowEditorHistoryState = null
	var manager: EditorUndoRedoManager = null
	if (
		is_inside_tree()
		and graph != null
		and context != null
		and is_instance_valid(context.undo_manager)
		and context.undo_manager is EditorUndoRedoManager
	):
		manager = context.undo_manager
		candidate = GFFlowEditorHistoryState.acquire(manager, graph)
	if (
		not is_instance_valid(self)
		or graph != _graph
		or context != _editor_context
		or generation != _edit_generation
	):
		return
	if candidate == _history_state:
		return
	if _history_state != null and GFVariantData.get_option_bool(
		_history_state.get_status(),
		"compensation_required"
	):
		return
	_invalidate_history_reset_request()
	if (
		not is_instance_valid(self)
		or graph != _graph
		or context != _editor_context
		or generation != _edit_generation
	):
		return
	_disconnect_history_state()
	_history_feedback = ""
	_history_feedback_state.clear()
	_history_state = candidate
	if candidate != null:
		_history_manager = weakref(manager)
	if _history_state != null and not _history_state.changed.is_connected(_on_history_state_changed):
		var _connection_error: int = _history_state.changed.connect(_on_history_state_changed)


## 释放页面订阅，不隐式清除原生历史，也不丢弃共享 guard 中的恢复任务。
## [br]
## @api private
func _disconnect_history_state() -> void:
	if _history_state != null and _history_state.changed.is_connected(_on_history_state_changed):
		_history_state.changed.disconnect(_on_history_state_changed)
	_history_state = null
	_history_manager = null


## 取消对话框及其全部弱身份；晚到 confirmed 信号只能成为无操作。
## [br]
## @api private
func _invalidate_history_reset_request(revoke_running: bool = true) -> void:
	if revoke_running and _history_reset_busy:
		_history_reset_view_invalidated = true
	_history_reset_token.clear()
	_history_reset_graph = null
	_history_reset_context = null
	_history_reset_guard = null
	_history_reset_generation = -1
	if is_instance_valid(_history_reset_dialog):
		_history_reset_dialog.hide()


## 共享锁态优先于最近成功反馈；普通复制和保存反馈不能掩盖未处理的历史失配。
## [br]
## @api private
func _update_history_feedback() -> void:
	if _history_status == null:
		return
	var status: Dictionary = _history_state.get_status() if _history_state != null else {}
	var blocked: bool = GFVariantData.get_option_bool(status, "blocked")
	var text: String = GFEditorText.report(
		"flow",
		GFVariantData.get_option_string(status, "summary")
	) if blocked else _history_feedback
	if (
		_graph != null
		and _editor_context != null
		and is_instance_valid(_editor_context.undo_manager)
		and _editor_context.undo_manager is EditorUndoRedoManager
		and not _history_binding_is_available()
	):
		text = GFEditorText.text("flow.the_current_native_undo_history_could_not_be")
	elif blocked and not _history_feedback.is_empty():
		text += "\n" + _history_feedback
	_history_status.text = text
	_history_status.visible = not text.is_empty()
	if _history_reset_button != null:
		_history_reset_button.visible = (
			_history_state != null
			and (
				blocked
				or GFVariantData.get_option_bool(status, "desynchronized")
			)
		)
		_history_reset_button.disabled = (
			not GFVariantData.get_option_bool(status, "can_reset")
			or not _clipboard_is_visible()
			or _clipboard_busy
			or _history_reset_busy
			or _has_pending_recovery()
		)


## 完成反馈只绑定状态和原生历史标量；不以相同正常状态误认后来动作的通知。
## [br]
## @api private
func _capture_history_feedback_state() -> Dictionary:
	if (
		_history_state == null
		or _editor_context == null
		or not _editor_context.undo_manager is EditorUndoRedoManager
		or not _history_binding_is_available()
	):
		return {}
	var manager: EditorUndoRedoManager = _editor_context.undo_manager
	var status: Dictionary = _history_state.get_status()
	var history_id: int = GFVariantData.get_option_int(
		status,
		"history_id",
		-1
	)
	var history: UndoRedo = manager.get_history_undo_redo(history_id)
	if not is_instance_valid(history):
		return {}
	return {
		"guard_id": _history_state.get_instance_id(),
		"status": status,
		"history_object_id": history.get_instance_id(),
		"version": history.get_version(),
		"cursor": history.get_current_action(),
		"count": history.get_history_count(),
	}


## 说明将清除的真实原生历史范围，不虚称外部图资源拥有独立历史。
## [br]
## @api private
func _make_history_reset_text(scope: StringName) -> String:
	var scope_text: String = ""
	if scope == &"global":
		scope_text = GFEditorText.text("flow.this_graph_uses_the_editor_s_global_history")
	elif scope == &"scene":
		scope_text = GFEditorText.text("flow.this_graph_uses_scene_history_continuing_clears_every")
	elif scope == &"remote":
		scope_text = GFEditorText.text("flow.this_graph_uses_remote_object_history_continuing_clears")
	else:
		return ""
	return GFEditorText.text("flow.n_nthe_graph_keeps_its_current_in_memory") % scope_text


## 只接受仍可见且没有写操作在途的当前图确认，原生历史 token 由共享 guard 再次验证。
## [br]
## @api private
func _is_history_reset_view_current(
	graph: GFFlowGraph,
	context: GFEditorToolContext,
	state: GFFlowEditorHistoryState,
	generation: int
) -> bool:
	return (
		graph != null
		and graph == _graph
		and context != null
		and context == _editor_context
		and state != null
		and state == _history_state
		and generation == _edit_generation
		and _clipboard_is_visible()
		and not is_queued_for_deletion()
		and _history_binding_is_available()
		and not _clipboard_busy
		and not _history_reset_busy
		and not _has_pending_recovery()
	)


## 根据编辑上下文更新按钮状态和节点可拖动状态。
## [br]
## @api private
func _update_edit_availability() -> void:
	var editable: bool = _can_edit()
	var clipboard_editable: bool = (
		editable
		and _clipboard_is_visible()
		and not _clipboard_busy
	)
	var selected: bool = not _selected_node_ids().is_empty()
	for key: Variant in _clipboard_buttons:
		var button: Button = _get_button_value(_clipboard_buttons[key])
		if button != null:
			if key == _ClipboardOperation.COPY:
				button.disabled = not _can_copy() or not selected
			elif key == _ClipboardOperation.PASTE:
				button.disabled = not clipboard_editable or _clipboard.is_empty()
			else:
				button.disabled = not clipboard_editable or not selected
	if _template_button != null:
		_template_button.disabled = not clipboard_editable
	if _template_start != null:
		_template_start.visible = _graph != null and _graph.nodes.is_empty()
		_template_start.disabled = not clipboard_editable
	if _auto_layout_button != null:
		_auto_layout_button.disabled = not editable
	if _save_button != null:
		_save_button.disabled = not _can_save()
	if _recovery_button != null:
		_recovery_button.visible = _get_recovery_command() != null
		_recovery_button.disabled = (
			_editor_context == null
			or not is_instance_valid(_editor_context.undo_manager)
			or not _history_binding_is_available()
			or _history_reset_busy
			or (
				_history_state != null
				and GFVariantData.get_option_bool(
					_history_state.get_status(),
					"busy"
				)
			)
		)
	for value: Variant in _node_controls_by_id.values():
		var node: GraphNode = _get_graph_node_value(value)
		if node != null:
			node.draggable = editable
	_update_history_feedback()


## 复制无需 Undo 管理器，但只接受可见页面内的完整视图且不能读取待恢复的半提交状态。
## [br]
## @api private
func _can_copy() -> bool:
	return (
		_graph != null
		and _clipboard_is_visible()
		and not is_queued_for_deletion()
		and _selection_graph == _graph
		and _history_binding_is_available()
		and not _has_pending_recovery()
		and not _clipboard_busy
		and not _history_operation_is_busy()
	)


## 页面和所属窗口都可见才接受复制与插入；隐藏不会丢失已完成的复制包。
## [br]
## @api private
func _clipboard_is_visible() -> bool:
	return (
		is_inside_tree()
		and is_visible_in_tree()
		and is_instance_valid(_clipboard_window)
		and _clipboard_window.visible
	)


## 按资源稳定顺序收集当前画布选中的节点；不使用旧控件的索引或项目图查询。
## [br]
## @api private
func _selected_node_ids() -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if _graph == null or _selection_graph != _graph:
		return result
	for node: GFFlowNode in _graph.nodes:
		if node == null:
			continue
		var control: GraphNode = _get_graph_node_value(_node_controls_by_id.get(node.node_id))
		if (
			control != null
			and control.selected
			and control.get_parent() == _graph_edit
		):
			_append_packed_string(
				result,
				String(node.node_id)
			)
	return result


## 在重建后仅选择仍属于当前图的稳定标识；该更新只影响视图，不写入资源或历史。
## [br]
## @api private
func _select_node_ids(identifiers: PackedStringArray) -> void:
	for key: Variant in _node_controls_by_id:
		if not key is StringName:
			continue
		var node_id: StringName = key
		var control: GraphNode = _get_graph_node_value(_node_controls_by_id[key])
		if control != null:
			control.selected = identifiers.has(String(node_id))
	_update_edit_availability()


## 复用已保存资源的原生复制与统一属性事务；成功后只更新仍属于本页面的选择。
## [br]
## @api private
func _commit_insert(
	command: GFFlowGraphEditCommand,
	generation: int,
	graph: GFFlowGraph
) -> void:
	if command == null:
		_set_status(
			_clipboard_status,
			GFEditorText.text("flow.cannot_insert_nodes_the_node_bundle_or_ports")
		)
		return
	if (
		generation != _edit_generation
		or graph != _graph
		or not _can_edit()
		or not _clipboard_is_visible()
	):
		return
	var context: GFEditorToolContext = _editor_context
	_clipboard_busy = true
	_commit_edit(command)
	if not is_instance_valid(self):
		return
	_clipboard_busy = false
	_update_edit_availability()
	if (
		graph != _graph
		or context != _editor_context
		or not _can_edit()
		or not _clipboard_is_visible()
	):
		return
	if command.get_last_execute_error() == OK and command.is_executed():
		_select_node_ids(command.get_inserted_node_ids())
		_set_status(
			_clipboard_status,
			GFEditorText.text("flow.inserted_independent_nodes_you_can_undo_this_change") % command.get_inserted_node_ids().size()
		)
	else:
		_set_status(
			_clipboard_status,
			GFEditorText.text("flow.insertion_did_not_complete_check_the_transaction_report")
		)


## 显示复制失败的稳定错误报告，保留此前有效复制包。
## [br]
## @api private
func _show_clipboard_failure(report: Dictionary) -> void:
	_set_status(
		_clipboard_status,
		GFEditorText.text("flow.cannot_copy_this_selection_check_the_node_ids")
	)
	_show_details(report)


## 显式换图后只说明当前复制包可用性，不把上一图的操作结果带入当前图。
## [br]
## @api private
func _refresh_clipboard_feedback_for_graph() -> void:
	var text: String = GFEditorText.text("flow.the_copied_nodes_are_ready_to_paste_into") if not _clipboard.is_empty() else GFEditorText.text("flow.select_nodes_to_copy_duplicate_or_cut_you")
	_set_status(_clipboard_status, text)


## 从复制包计算节点组的左上角，用于右键定位粘贴；只读取已复制的资源属性。
## [br]
## @api private
func _clipboard_origin() -> Vector2:
	var origin: Vector2 = Vector2.ZERO
	var first: bool = true
	for value: Variant in GFVariantData.get_option_array(_clipboard, "nodes"):
		if value is GFFlowNode:
			var node: GFFlowNode = value
			origin = node.editor_position if first else origin.min(node.editor_position)
			first = false
	return origin


## 连接当前流程图资源的 changed 信号。
## [br]
## @api private
func _connect_graph_changes() -> void:
	if (
		_graph != null
		and is_inside_tree()
		and not _graph.changed.is_connected(_on_graph_changed)
	):
		var _error: Error = _graph.changed.connect(_on_graph_changed) as Error


## 断开当前流程图资源的 changed 信号。
## [br]
## @api private
func _disconnect_graph_changes() -> void:
	if _graph != null and _graph.changed.is_connected(_on_graph_changed):
		_graph.changed.disconnect(_on_graph_changed)


## 刷新图变更后的视图，并重新显示最近编辑报告。
## [br]
## @api private
func _refresh_after_graph_change() -> void:
	_refresh_pending = false
	if is_inside_tree():
		_move_graph = null
		refresh()
		if not _last_edit_report.is_empty():
			_show_details(_last_edit_report)


## 预检并提交编辑命令，再刷新视图和事务报告。
## [br]
## @api private
func _commit_edit(command: GFFlowGraphEditCommand) -> void:
	if not _can_edit() or command == null:
		refresh()
		return
	_history_feedback = ""
	_history_feedback_state.clear()
	var graph: GFFlowGraph = _graph
	var context: GFEditorToolContext = _editor_context
	var generation: int = _edit_generation
	var preflight: Dictionary = command.validate()
	if (
		not is_instance_valid(self)
		or graph != _graph
		or context != _editor_context
		or generation != _edit_generation
		or not _can_edit()
	):
		return
	if not GFVariantData.get_option_bool(preflight, "ok"):
		refresh()
		_show_details(preflight)
		return
	command.observe_page(self)
	var result: Dictionary = _command_session.commit_command(command, context)
	if (
		not is_instance_valid(self)
		or graph != _graph
		or context != _editor_context
		or not _can_edit()
	):
		return
	refresh()
	if not GFVariantData.get_option_bool(result, "ok"):
		_last_edit_report = result
		_show_details(result)
	else:
		_last_edit_report = command.get_flow_edit_result()
		_show_details(_last_edit_report)


## 收集画布中各节点的位置偏移。
## [br]
## @api private
func _get_canvas_positions() -> Dictionary:
	var positions: Dictionary = {}
	for key: Variant in _node_controls_by_id:
		var node: GraphNode = _get_graph_node_value(_node_controls_by_id[key])
		if node != null:
			positions[key] = node.position_offset
	return positions


## 将文本值规范化为非空 StringName。
## [br]
## @api private
func _get_string_name_value(value: Variant, default_value: StringName = &"") -> StringName:
	if value is StringName:
		var string_name_value: StringName = value
		return default_value if string_name_value == &"" else string_name_value
	if value is String:
		var text_value: String = value
		var trimmed_value: String = text_value.strip_edges()
		return default_value if trimmed_value.is_empty() else StringName(trimmed_value)
	return default_value


## 读取颜色值。
## [br]
## @api private
func _get_color_value(value: Variant, default_value: Color = Color.TRANSPARENT) -> Color:
	if value is Color:
		return value
	return default_value


## 读取连接源节点ID。
## [br]
## @api private
func _get_connection_from_node_id(connection: Dictionary) -> StringName:
	return GFVariantData.get_option_string_name(
		connection,
		"from_node_id",
		&""
	)


## 读取连接源端口ID。
## [br]
## @api private
func _get_connection_from_port_id(connection: Dictionary) -> StringName:
	return GFVariantData.get_option_string_name(
		connection,
		"from_port_id",
		&""
	)


## 读取连接目标节点ID。
## [br]
## @api private
func _get_connection_to_node_id(connection: Dictionary) -> StringName:
	return GFVariantData.get_option_string_name(
		connection,
		"to_node_id",
		&""
	)


## 读取连接目标端口ID。
## [br]
## @api private
func _get_connection_to_port_id(connection: Dictionary) -> StringName:
	return GFVariantData.get_option_string_name(
		connection,
		"to_port_id",
		&""
	)


## 读取资源值。
## [br]
## @api private
func _get_resource_value(value: Variant) -> Resource:
	if value is Resource:
		return value
	return null


## 读取Flow流程图值。
## [br]
## @api private
func _get_flow_graph_value(value: Variant) -> GFFlowGraph:
	if value is GFFlowGraph:
		return value
	return null


## 读取流程图节点值。
## [br]
## @api private
func _get_graph_node_value(value: Variant) -> GraphNode:
	if value is GraphNode:
		return value
	return null


## 读取按钮值。
## [br]
## @api private
func _get_button_value(value: Variant) -> Button:
	if value is Button:
		return value
	return null


## 读取标签值。
## [br]
## @api private
func _get_label_value(value: Variant) -> Label:
	if value is Label:
		return value
	return null


## 读取水平容器容器值。
## [br]
## @api private
func _get_hbox_container_value(value: Variant) -> HBoxContainer:
	if value is HBoxContainer:
		return value
	return null


## 读取文本编辑值。
## [br]
## @api private
func _get_text_edit_value(value: Variant) -> TextEdit:
	if value is TextEdit:
		return value
	return null


## 向 PackedStringArray 追加文本。
## [br]
## @api private
func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var appended: bool = target.append(value)
	if appended:
		return


## 通过工作区 UI 工具设置页面根控件。
## [br]
## @api private
func _apply_page_root(page: Control) -> void:
	var result: Variant = _GF_EDITOR_WORKSPACE_UI_SCRIPT.call("apply_page_root", page)
	if result != null:
		return


## 构造随当前栏宽换行的工具栏，不用横向最小宽度挤压画布。
## [br]
## @api private
func _make_toolbar() -> HFlowContainer:
	var toolbar: HFlowContainer = HFlowContainer.new()
	toolbar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_theme_constant_override("h_separation", 8)
	toolbar.add_theme_constant_override("v_separation", 4)
	return toolbar


## 构造工作区按钮。
## [br]
## @api private
func _make_workspace_button(
	text: String,
	tooltip: String,
	handler: Callable
) -> Button:
	var button: Button = _get_button_value(
		_GF_EDITOR_WORKSPACE_UI_SCRIPT.call(
			"make_button",
			text,
			tooltip,
			handler
		)
	)
	return button if button != null else Button.new()


## 构造摘要标签。
## [br]
## @api private
func _make_summary_label() -> Label:
	var label: Label = _get_label_value(_GF_EDITOR_WORKSPACE_UI_SCRIPT.call("make_summary_label"))
	if label == null:
		label = Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## 构造空标签。
## [br]
## @api private
func _make_empty_label() -> Label:
	var label: Label = _get_label_value(_GF_EDITOR_WORKSPACE_UI_SCRIPT.call("make_empty_label"))
	if label == null:
		label = Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## 构造详情文本框输出。
## [br]
## @api private
func _make_details_output(min_height: float) -> TextEdit:
	var output: TextEdit = _get_text_edit_value(_GF_EDITOR_WORKSPACE_UI_SCRIPT.call("make_details_output", min_height))
	return output if output != null else TextEdit.new()


## 处理setstatus内部数据。
## [br]
## @api private
func _set_status(label: Label, text: String) -> void:
	var result: Variant = _GF_EDITOR_WORKSPACE_UI_SCRIPT.call(
		"set_status",
		label,
		text
	)
	if result != null:
		return


## 读取报告颜色。
## [br]
## @api private
func _get_report_color(report: Dictionary) -> Color:
	return _get_color_value(
		_GF_EDITOR_WORKSPACE_UI_SCRIPT.call("get_report_color", report),
		Color.WHITE
	)


## 创建页面控件并连接 UI 信号。
## [br]
## @api private
func _build_ui() -> void:
	if _graph_edit != null:
		return

	var root_box: VBoxContainer = VBoxContainer.new()
	root_box.clip_contents = true
	root_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(root_box)
	root_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var toolbar: HFlowContainer = _make_toolbar()

	_path_edit = LineEdit.new()
	_path_edit.placeholder_text = "res://path/to/flow_graph.tres"
	_path_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var path_connect_error: int = _path_edit.text_submitted.connect(_on_path_submitted)
	if path_connect_error != OK:
		return
	root_box.add_child(_path_edit)
	root_box.add_child(toolbar)

	toolbar.add_child(
		_make_workspace_button(
			GFEditorText.text("flow.select_resource"),
			GFEditorText.text("flow.choose_a_flowgraph_resource"),
			_on_browse_pressed
		)
	)
	toolbar.add_child(
		_make_workspace_button(
			GFEditorText.text("flow.locate_resource"),
			GFEditorText.text("flow.show_the_current_flow_graph_in_the_filesystem"),
			_on_locate_resource_pressed
		)
	)
	toolbar.add_child(
		_make_workspace_button(
			GFEditorText.text("flow.refresh"),
			GFEditorText.text("flow.reload_and_validate_the_current_flowgraph"),
			_on_refresh_pressed
		)
	)
	_auto_layout_button = _make_workspace_button(
		GFEditorText.text("flow.auto_layout"),
		GFEditorText.text("flow.update_each_node_s_editor_position_using_a"),
		_on_auto_layout_pressed
	)
	toolbar.add_child(_auto_layout_button)
	_save_button = _make_workspace_button(
		GFEditorText.text("editor.common.save"),
		GFEditorText.text("flow.save_the_current_flowgraph_resource"),
		_on_save_pressed
	)
	toolbar.add_child(_save_button)
	_recovery_button = _make_workspace_button(
		GFEditorText.text("editor.common.resume_editing"),
		GFEditorText.text("flow.editing.restore_pending_changes"),
		_on_recover_pressed
	)
	_recovery_button.visible = false
	toolbar.add_child(_recovery_button)
	_history_reset_button = _make_workspace_button(
		GFEditorText.text("flow.reset_undo_history"),
		GFEditorText.text("flow.keep_the_current_graph_data_and_after_confirmation"),
		_on_history_reset_pressed
	)
	_history_reset_button.name = "HistoryResetButton"
	_history_reset_button.visible = false
	toolbar.add_child(_history_reset_button)
	_history_status = _make_summary_label()
	_history_status.name = "HistoryStatus"
	_history_status.visible = false
	root_box.add_child(_history_status)
	var edit_toolbar: HFlowContainer = _make_toolbar()
	root_box.add_child(edit_toolbar)
	var labels: PackedStringArray = PackedStringArray(
		[
			GFEditorText.text("flow.copy"),
			GFEditorText.text("flow.cut"),
			GFEditorText.text("flow.paste"),
			GFEditorText.text("flow.duplicate"),
		]
	)
	var hints: PackedStringArray = PackedStringArray(
		[
			GFEditorText.text("flow.copy_the_selected_nodes_and_their_internal_connections"),
			GFEditorText.text("flow.copy_and_remove_the_selected_nodes_ctrl_x"),
			GFEditorText.text("flow.insert_independent_copies_of_the_nodes_ctrl_v"),
			GFEditorText.text("flow.duplicate_the_selected_nodes_with_a_small_position"),
		]
	)
	for operation: int in range(labels.size()):
		var button: Button = _make_workspace_button(
			labels[operation],
			hints[operation],
			_on_clipboard_action.bind(operation)
		)
		_clipboard_buttons[operation] = button
		edit_toolbar.add_child(button)
	_template_button = _make_workspace_button(
		GFEditorText.text("flow.add_node_template"),
		GFEditorText.text("flow.insert_an_independent_copy_of_a_saved_gfflownode"),
		_on_template_pressed
	)
	edit_toolbar.add_child(_template_button)
	_template_start = CheckButton.new()
	_template_start.text = GFEditorText.text("flow.set_as_start_node")
	_template_start.tooltip_text = GFEditorText.text("flow.on_an_empty_graph_use_the_new_template")
	edit_toolbar.add_child(_template_start)
	_clipboard_status = _make_summary_label()
	_clipboard_status.text = GFEditorText.text("flow.select_nodes_to_copy_duplicate_or_cut_you")
	root_box.add_child(_clipboard_status)

	_summary_label = _make_summary_label()
	root_box.add_child(_summary_label)

	_empty_label = _make_empty_label()
	root_box.add_child(_empty_label)

	_content_split = HSplitContainer.new()
	_content_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_box.add_child(_content_split)

	_graph_edit = GraphEdit.new()
	_graph_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_graph_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_connect_graph_edit_signal("connection_request", _on_connection_request)
	_connect_graph_edit_signal("disconnection_request", _on_disconnection_request)
	_connect_graph_edit_signal("delete_nodes_request", _on_delete_nodes_request)
	_connect_graph_edit_signal("node_selected", _on_node_selected)
	_connect_graph_edit_signal("node_deselected", _on_node_deselected)
	_connect_graph_edit_signal(
		"copy_nodes_request",
		_on_clipboard_action.bind(_ClipboardOperation.COPY)
	)
	_connect_graph_edit_signal(
		"cut_nodes_request",
		_on_clipboard_action.bind(_ClipboardOperation.CUT)
	)
	_connect_graph_edit_signal(
		"paste_nodes_request",
		_on_clipboard_action.bind(_ClipboardOperation.PASTE)
	)
	_connect_graph_edit_signal(
		"duplicate_nodes_request",
		_on_clipboard_action.bind(_ClipboardOperation.DUPLICATE)
	)
	_connect_graph_edit_signal("popup_request", _on_clipboard_popup_requested)
	_connect_graph_edit_signal("begin_node_move", _on_begin_node_move)
	_connect_graph_edit_signal("end_node_move", _on_end_node_move)
	_content_split.add_child(_graph_edit)

	var side_panel: VBoxContainer = VBoxContainer.new()
	side_panel.custom_minimum_size = Vector2(_SIDE_PANEL_MIN_WIDTH, 0.0)
	side_panel.size_flags_horizontal = Control.SIZE_SHRINK_END
	side_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content_split.add_child(side_panel)

	_tree = Tree.new()
	_tree.columns = 4
	_tree.hide_root = true
	_tree.column_titles_visible = true
	_tree.set_column_title(
		0,
		GFEditorText.text("editor.common.type")
	)
	_tree.set_column_title(
		1,
		GFEditorText.text("flow.id")
	)
	_tree.set_column_title(
		2,
		GFEditorText.text("flow.connection_category")
	)
	_tree.set_column_title(
		3,
		GFEditorText.text("flow.description")
	)
	_tree.set_column_expand(3, true)
	_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var tree_connect_error: int = _tree.item_selected.connect(_on_item_selected)
	if tree_connect_error != OK:
		return
	side_panel.add_child(_tree)

	_details = _make_details_output(_DETAIL_MIN_HEIGHT)
	side_panel.add_child(_details)
	var details_toggle: Button = _get_button_value(_GF_EDITOR_WORKSPACE_UI_SCRIPT.call("make_details_toggle", _details))
	if details_toggle != null:
		side_panel.add_child(details_toggle)
		side_panel.move_child(details_toggle, 0)

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_RESOURCES
	_file_dialog.filters = PackedStringArray(["*.tres, *.res ; " + GFEditorText.text("flow.file.godot_resources")])
	var file_dialog_connect_error: int = _file_dialog.file_selected.connect(_on_file_selected)
	if file_dialog_connect_error != OK:
		return
	add_child(_file_dialog)
	_clipboard_menu = PopupMenu.new()
	for operation: int in range(labels.size()):
		_clipboard_menu.add_item(
			labels[operation],
			operation
		)
	var _menu_connected: int = _clipboard_menu.id_pressed.connect(_on_clipboard_menu_pressed)
	add_child(_clipboard_menu)
	_template_dialog = FileDialog.new()
	_template_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_template_dialog.access = FileDialog.ACCESS_RESOURCES
	_template_dialog.title = GFEditorText.text("flow.select_a_saved_flow_node_template")
	_template_dialog.filters = PackedStringArray(["*.tres, *.res ; " + GFEditorText.text("flow.file.gfflownode_resource_templates")])
	var _template_connected: int = _template_dialog.file_selected.connect(_on_template_selected)
	add_child(_template_dialog)
	_history_reset_dialog = ConfirmationDialog.new()
	_history_reset_dialog.name = "HistoryResetConfirmation"
	_history_reset_dialog.title = GFEditorText.text("flow.reset_undo_history.reset_undo_history")
	_history_reset_dialog.dialog_autowrap = true
	_history_reset_dialog.get_ok_button().text = GFEditorText.text("flow.clear_history_and_continue")
	_history_reset_dialog.get_cancel_button().text = GFEditorText.text("editor.common.cancel")
	var _reset_confirmed_error: int = _history_reset_dialog.confirmed.connect(_on_history_reset_confirmed)
	var _reset_canceled_error: int = _history_reset_dialog.canceled.connect(_on_history_reset_canceled)
	add_child(_history_reset_dialog)


## 连接流程图编辑signal。
## [br]
## @api private
func _connect_graph_edit_signal(signal_name: StringName, handler: Callable) -> void:
	if _graph_edit != null and _graph_edit.has_signal(signal_name):
		var error: int = _graph_edit.connect(signal_name, handler)
		if error != OK:
			return


## 从当前路径加载流程图资源并更新页面视图。
## [br]
## @api private
func _load_graph_from_path() -> void:
	if not _is_project_resource_path(_graph_path):
		_graph_path = ""
		if _path_edit != null:
			_path_edit.text = ""
		_graph = null
		return
	if not ResourceLoader.exists(_graph_path):
		_graph = null
		return

	var resource: Resource = _get_resource_value(load(_graph_path))
	_graph = _get_flow_graph_value(resource)
	if _graph != null and _graph.resource_path.is_empty():
		_graph.resource_path = _graph_path


## 判断路径是否属于项目内可用的资源路径。
## [br]
## @api private
func _is_project_resource_path(path: String) -> bool:
	var normalized_path: String = path.strip_edges()
	return normalized_path.begins_with("res://") and normalized_path.length() > "res://".length()


## 根据当前视图模型重绘画布与条目清单。
## [br]
## @api private
func _render_graph() -> void:
	if _tree == null:
		return

	var selection: PackedStringArray = _selected_node_ids()
	_tree.clear()
	_details.text = ""
	_clear_graph_canvas()
	if _graph == null:
		_selection_graph = null
		_last_view_model = {}
		_set_status(
			_summary_label,
			GFEditorText.text("flow.no_flowgraph_loaded")
		)
		_empty_label.text = GFEditorText.text("flow.select_choose_resource_to_open_a_gfflowgraph_or")
		_empty_label.visible = true
		_tree.visible = false
		_content_split.visible = false
		return
	_empty_label.visible = _graph.nodes.is_empty()
	_empty_label.text = GFEditorText.text("flow.this_graph_has_no_nodes_add_a_saved")

	var editor_model: GFFlowGraphEditorModel = GFFlowGraphEditorModel.new()
	_last_view_model = editor_model.build_view_model(_graph)
	var validation: Dictionary = GFVariantData.get_option_dictionary(_last_view_model, "validation")
	_summary_label.text = (
		GFEditorText.text("flow.nnodes_connections_next")
		% [
			GFEditorText.report(
				"flow",
				GFVariantData.get_option_string(
					validation,
					"summary",
					""
				)
			),
			GFVariantData.get_option_int(
				_last_view_model,
				"node_count",
				0
			),
			GFVariantData.get_option_int(
				_last_view_model,
				"connection_count",
				0
			),
			GFEditorText.report(
				"flow",
				GFVariantData.get_option_string(
					validation,
					"next_action",
					""
				)
			),
		]
	)
	var _status_result: Variant = _GF_EDITOR_WORKSPACE_UI_SCRIPT.call(
		"set_status",
		_summary_label,
		_summary_label.text,
		_get_report_color(validation)
	)
	_content_split.visible = true
	_graph_edit.visible = true
	_render_graph_canvas(_last_view_model)
	_selection_graph = _graph
	_select_node_ids(selection)
	_render_entries(_last_view_model)


## 根据视图模型创建节点控件及图连接。
## [br]
## @api private
func _render_graph_canvas(view_model: Dictionary) -> void:
	var nodes: Array = GFVariantData.get_option_array(view_model, "nodes")

	for index: int in range(nodes.size()):
		var node: Dictionary = GFVariantData.as_dictionary(nodes[index])
		if node.is_empty():
			continue
		var graph_node: GraphNode = _make_graph_node(node, index)
		_graph_edit.add_child(graph_node)
		var node_id: StringName = GFVariantData.get_option_string_name(
			node,
			"node_id",
			&""
		)
		_node_controls_by_id[node_id] = graph_node
		_node_ids_by_control_name[StringName(graph_node.name)] = node_id

	var connections: Array = GFVariantData.get_option_array(view_model, "connections")
	for connection_variant: Variant in connections:
		var connection: Dictionary = GFVariantData.as_dictionary(connection_variant)
		if not connection.is_empty() and GFVariantData.get_option_bool(
			connection,
			"valid",
			false
		):
			_connect_graph_edit_nodes(connection)


## 根据节点条目创建并配置 GraphNode 控件。
## [br]
## @api private
func _make_graph_node(node_entry: Dictionary, index: int) -> GraphNode:
	var graph_node: GraphNode = GraphNode.new()
	var node_id: StringName = GFVariantData.get_option_string_name(
		node_entry,
		"node_id",
		&""
	)
	var display_name: String = _get_view_display_name(node_entry)
	graph_node.name = "FlowNode%d" % index
	graph_node.title = (
		"%s  [%s]"
		% [display_name, String(node_id)]
	)
	graph_node.position_offset = GFVariantData.to_vector2(
		GFVariantData.get_option_value(
			node_entry,
			"position",
			Vector2.ZERO
		)
	)
	graph_node.custom_minimum_size = GFVariantData.to_vector2(
		GFVariantData.get_option_value(
			node_entry,
			"size",
			Vector2(220.0, 120.0)
		),
		Vector2(220.0, 120.0)
	)
	graph_node.set_meta("node_id", node_id)
	_add_execution_slot(graph_node)
	_add_data_port_slots(graph_node, node_entry)
	return graph_node


## 为 GraphNode 添加执行输入和输出槽位。
## [br]
## @api private
func _add_execution_slot(graph_node: GraphNode) -> void:
	var row: HBoxContainer = HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_make_slot_label("in", HORIZONTAL_ALIGNMENT_LEFT))
	row.add_child(_make_slot_label("flow", HORIZONTAL_ALIGNMENT_RIGHT))
	graph_node.add_child(row)
	graph_node.set_slot(
		0,
		true,
		0,
		_EXECUTION_PORT_COLOR,
		true,
		0,
		_EXECUTION_PORT_COLOR
	)


## 根据端口条目添加 GraphNode 数据槽位。
## [br]
## @api private
func _add_data_port_slots(graph_node: GraphNode, node_entry: Dictionary) -> void:
	var input_ports: Array = GFVariantData.get_option_array(node_entry, "input_ports")
	var output_ports: Array = GFVariantData.get_option_array(node_entry, "output_ports")

	var row_count: int = maxi(
		input_ports.size(),
		output_ports.size()
	)
	for index: int in range(row_count):
		var input_entry: Dictionary = GFVariantData.as_dictionary(input_ports[index]) if index < input_ports.size() else {}
		var output_entry: Dictionary = GFVariantData.as_dictionary(output_ports[index]) if index < output_ports.size() else {}
		var row: HBoxContainer = HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(
			_make_slot_label(
				_get_port_label(input_entry),
				HORIZONTAL_ALIGNMENT_LEFT
			)
		)
		row.add_child(
			_make_slot_label(
				_get_port_label(output_entry),
				HORIZONTAL_ALIGNMENT_RIGHT
			)
		)
		graph_node.add_child(row)
		graph_node.set_slot(
			index + 1,
			not input_entry.is_empty(),
			0,
			_get_port_color(input_entry),
			not output_entry.is_empty(),
			0,
			_get_port_color(output_entry)
		)


## 构造槽位标签。
## [br]
## @api private
func _make_slot_label(text: String, alignment: HorizontalAlignment) -> Label:
	var label: Label = Label.new()
	label.text = text
	label.horizontal_alignment = alignment
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## 仅翻译视图模型明确标记的默认名称，保留名称字段、资源路径和标识符提供的文本。
## [br]
## @api private
func _get_view_display_name(entry: Dictionary) -> String:
	var key: String = GFVariantData.get_option_string(entry, "display_name_key")
	return GFEditorText.text(key) if not key.is_empty() else GFVariantData.get_option_string(entry, "display_name")


## 读取端口标签。
## [br]
## @api private
func _get_port_label(port_entry: Dictionary) -> String:
	if port_entry == null or port_entry.is_empty():
		return ""
	var display_name: String = _get_view_display_name(port_entry)
	if not display_name.is_empty():
		return display_name
	return GFVariantData.get_option_string(
		port_entry,
		"port_id",
		""
	)


## 读取端口颜色。
## [br]
## @api private
func _get_port_color(port_entry: Dictionary) -> Color:
	if port_entry == null or port_entry.is_empty():
		return _DEFAULT_NODE_COLOR
	var color: Color = _get_color_value(
		GFVariantData.get_option_value(
			port_entry,
			"editor_color",
			Color.TRANSPARENT
		)
	)
	if color.a > 0.0:
		return color
	return _DEFAULT_NODE_COLOR


## 将连接条目的端点与槽位索引连到 GraphEdit。
## [br]
## @api private
func _connect_graph_edit_nodes(connection: Dictionary) -> void:
	var from_node_id: StringName = _get_connection_from_node_id(connection)
	var to_node_id: StringName = _get_connection_to_node_id(connection)
	var from_node: GraphNode = _get_graph_node_value(GFVariantData.get_option_value(_node_controls_by_id, from_node_id))
	var to_node: GraphNode = _get_graph_node_value(GFVariantData.get_option_value(_node_controls_by_id, to_node_id))
	if from_node == null or to_node == null:
		return

	var from_slot: int = GFVariantData.get_option_int(
		connection,
		"from_graph_slot_index",
		GFVariantData.get_option_int(
			connection,
			"from_port_index",
			0
		)
	)
	var to_slot: int = GFVariantData.get_option_int(
		connection,
		"to_graph_slot_index",
		GFVariantData.get_option_int(
			connection,
			"to_port_index",
			0
		)
	)
	if from_slot < 0 or to_slot < 0:
		return
	_graph_edit.call(
		"connect_node",
		from_node.name,
		from_slot,
		to_node.name,
		to_slot
	)


## 清除画布中的节点与连接，并重置控件映射。
## [br]
## @api private
func _clear_graph_canvas() -> void:
	_node_controls_by_id.clear()
	_node_ids_by_control_name.clear()
	_selected_node_id = &""
	if _graph_edit == null:
		return

	if _graph_edit.has_method("clear_connections"):
		_graph_edit.call("clear_connections")
	for child: Node in _graph_edit.get_children():
		if child is GraphNode:
			_graph_edit.remove_child(child)
			child.queue_free()


## 根据视图模型重建节点和连接条目清单。
## [br]
## @api private
func _render_entries(view_model: Dictionary) -> void:
	var root_item: TreeItem = _tree.create_item()
	var visible_count: int = 0
	for node_variant: Variant in GFVariantData.get_option_array(view_model, "nodes"):
		var node: Dictionary = GFVariantData.as_dictionary(node_variant)
		if node.is_empty():
			continue
		var item: TreeItem = _tree.create_item(root_item)
		item.set_text(
			0,
			GFEditorText.text("flow.node")
		)
		item.set_text(
			1,
			GFVariantData.get_option_string(
				node,
				"node_id",
				""
			)
		)
		item.set_text(
			2,
			GFVariantData.get_option_string(
				node,
				"category",
				""
			)
		)
		item.set_text(
			3,
			"%s  @ %s"
			% [
				_get_view_display_name(node),
				str(
					GFVariantData.get_option_value(
						node,
						"position",
						Vector2.ZERO
					)
				),
			]
		)
		item.set_metadata(
			0,
			_node_details(node)
		)
		visible_count += 1

	for connection_variant: Variant in GFVariantData.get_option_array(view_model, "connections"):
		var connection: Dictionary = GFVariantData.as_dictionary(connection_variant)
		if connection.is_empty():
			continue
		var item: TreeItem = _tree.create_item(root_item)
		item.set_text(
			0,
			GFEditorText.text("flow.connections")
		)
		item.set_text(
			1,
			"%s -> %s"
			% [String(_get_connection_from_node_id(connection)), String(_get_connection_to_node_id(connection))]
		)
		item.set_text(
			2,
			"%s -> %s"
			% [String(_get_connection_from_port_id(connection)), String(_get_connection_to_port_id(connection))]
		)
		item.set_text(
			3,
			GFEditorText.text("flow.valid") % str(
				GFVariantData.get_option_bool(
					connection,
					"valid",
					false
				)
			)
		)
		item.set_metadata(
			0,
			connection.duplicate(true)
		)
		visible_count += 1

	var validation: Dictionary = GFVariantData.get_option_dictionary(view_model, "validation")
	for issue_variant: Variant in GFVariantData.get_option_array(validation, "issues"):
		var issue: Dictionary = GFVariantData.as_dictionary(issue_variant)
		if issue.is_empty():
			continue
		var item: TreeItem = _tree.create_item(root_item)
		item.set_text(
			0,
			GFVariantData.get_option_string(
				issue,
				"severity",
				""
			)
		)
		item.set_text(
			1,
			GFVariantData.get_option_string(
				issue,
				"kind",
				""
			)
		)
		item.set_text(
			2,
			GFVariantData.get_option_string(
				issue,
				"key",
				""
			)
		)
		item.set_text(
			3,
			GFEditorText.report(
				"flow",
				GFVariantData.get_option_string(
					issue,
					"message",
					""
				)
			)
		)
		item.set_metadata(
			0,
			issue.duplicate(true)
		)
		visible_count += 1

	_tree.visible = visible_count > 0
	_empty_label.visible = visible_count == 0
	_empty_label.text = GFEditorText.text("flow.this_flowgraph_has_no_nodes_connections_or_validation") if visible_count == 0 else ""


## 将当前流程图保存到编辑路径或资源路径。
## [br]
## @api private
func _save_graph() -> Error:
	if not _can_save():
		return ERR_UNCONFIGURED

	var output_path: String = _graph_path
	if output_path.is_empty():
		output_path = _graph.resource_path
	if output_path.is_empty():
		return ERR_FILE_BAD_PATH

	var error: Error = ResourceSaver.save(_graph, output_path)
	if error == OK and Engine.is_editor_hint():
		var filesystem: EditorFileSystem = EditorInterface.get_resource_filesystem()
		if filesystem != null:
			filesystem.scan()
	return error


## 读取节点IDfor控件。
## [br]
## @api private
func _get_node_id_for_control(control_name: StringName) -> StringName:
	return _get_string_name_value(
		GFVariantData.get_option_value(
			_node_ids_by_control_name,
			control_name,
			&""
		)
	)


## 按节点和图形槽位索引反查端口 ID。
## [br]
## @api private
func _get_port_lookup_for_slot(
	node_id: StringName,
	ports_key: String,
	slot_index: int
) -> Dictionary:
	if slot_index <= 0:
		return { "ok": true, "port_id": &"", }

	var node_entry: Dictionary = _get_node_entry(node_id)
	var ports: Array = GFVariantData.get_option_array(node_entry, ports_key)

	for port_variant: Variant in ports:
		var port: Dictionary = GFVariantData.as_dictionary(port_variant)
		if not port.is_empty() and GFVariantData.get_option_int(
			port,
			"graph_slot_index",
			-1
		) == slot_index:
			return {
				"ok": true,
				"port_id": GFVariantData.get_option_string_name(
					port,
					"port_id",
					&""
				),
			}
	return _make_port_lookup(false)


## 构造端口查找表。
## [br]
## @api private
func _make_port_lookup(ok: bool) -> Dictionary:
	return { "ok": ok, "port_id": &"", }


## 读取节点条目。
## [br]
## @api private
func _get_node_entry(node_id: StringName) -> Dictionary:
	var lookup: Dictionary = GFVariantData.get_option_dictionary(_last_view_model, "node_lookup")
	if lookup.has(node_id):
		return GFVariantData.as_dictionary(
			GFVariantData.get_option_value(
				lookup,
				node_id,
				{}
			)
		)
	return {}


## 处理show详情文本框内部数据。
## [br]
## @api private
func _show_details(value: Variant) -> void:
	_details.text = _safe_json(value)


## 列表和画布展示相同的节点数据。只移除视图层添加的字段，保留资源作者的 metadata。
## [br]
## @api private
func _node_details(node_entry: Dictionary) -> Dictionary:
	var details: Dictionary = node_entry.duplicate(true)
	var _node_key_removed: bool = details.erase("display_name_key")
	for field: String in ["input_ports", "output_ports"]:
		var ports: Array = GFVariantData.as_array(details.get(field))
		for port: Dictionary in ports:
			var _port_key_removed: bool = port.erase("display_name_key")
	return details


## 以 JSON 兼容格式序列化值并隐藏完整路径。
## [br]
## @api private
func _safe_json(value: Variant) -> String:
	return GFReportValueCodec.stringify_json_compatible(
		value,
		"\t",
		false,
		{ "path_redaction": "basename", }
	)


# --- 信号处理函数 ---


# --- 信号处理函数 ---

## 关闭可见性边界撤销所有已打开入口；重新显示必须重新发起操作。
## [br]
## @api private
func _on_clipboard_visibility_changed() -> void:
	_invalidate_history_reset_request()
	_edit_generation += 1
	_menu_generation = -1
	_template_generation = -1
	if not _clipboard_is_visible():
		if _clipboard_menu != null:
			_clipboard_menu.hide()
		if _template_dialog != null:
			_template_dialog.hide()
	_update_edit_availability()


## 处理流程图资源变更并刷新视图。
## [br]
## @api private
func _on_graph_changed() -> void:
	_invalidate_history_reset_request()
	_edit_generation += 1
	_menu_generation = -1
	_template_generation = -1
	if not _refresh_pending:
		_refresh_pending = true
		_refresh_after_graph_change.call_deferred()


## 处理节点拖动开始并记录拖动前位置。
## [br]
## @api private
func _on_begin_node_move() -> void:
	_move_graph = _graph if _can_edit() else null


## 处理恢复按钮并重试待恢复编辑命令。
## [br]
## @api private
func _on_recover_pressed() -> void:
	var command: GFFlowGraphEditCommand = _get_recovery_command()
	if (
		command == null
		or not _clipboard_is_visible()
		or is_queued_for_deletion()
		or _editor_context == null
		or not is_instance_valid(_editor_context.undo_manager)
		or not _history_binding_is_available()
		or _history_operation_is_busy()
	):
		return
	var page_ref: WeakRef = weakref(self)
	var view_graph: GFFlowGraph = _graph
	var context: GFEditorToolContext = _editor_context
	var state: GFFlowEditorHistoryState = _history_state
	var command_graph: GFFlowGraph = command.get_graph_for_editor()
	var error: Error = command.recover()
	if error == OK and command_graph != null:
		command_graph.emit_changed()
	var page_value: Variant = page_ref.get_ref()
	if (
		not page_value is GFFlowGraphDock
		or not is_inside_tree()
		or is_queued_for_deletion()
	):
		return
	refresh()
	if (
		view_graph != _graph
		or context != _editor_context
		or state != _history_state
	):
		return
	_show_details(command.get_flow_edit_result())


## 所有共享历史事件撤销旧确认和写入口；不因空历史或成功属性补偿自动解除失配。
## 脱离的旧债务恢复后延后重绑，避免在原生回调栈中取得新历史资格。
## [br]
## @api private
func _on_history_state_changed() -> void:
	_invalidate_history_reset_request(false)
	if (
		not is_instance_valid(self)
		or not is_inside_tree()
		or is_queued_for_deletion()
	):
		return
	_edit_generation += 1
	_menu_generation = -1
	_template_generation = -1
	_move_graph = null
	if not _history_reset_busy:
		if _history_feedback_state.is_empty() or _history_feedback_state != _capture_history_feedback_state():
			_history_feedback = ""
			_history_feedback_state.clear()
	if _clipboard_menu != null:
		_clipboard_menu.hide()
	if _template_dialog != null:
		_template_dialog.hide()
	if (
		_history_state != null
		and not _has_pending_recovery()
		and not _history_binding_is_available()
		and not _refresh_pending
	):
		_refresh_pending = true
		_refresh_after_graph_change.call_deferred()
	_update_edit_availability()


## 捕获真实历史及页面资格后展示一次性确认，不执行旧命令或写入当前图。
## [br]
## @api private
func _on_history_reset_pressed() -> void:
	_invalidate_history_reset_request()
	if (
		not is_instance_valid(self)
		or _history_state == null
		or _graph == null
		or _editor_context == null
		or not _clipboard_is_visible()
		or is_queued_for_deletion()
		or _clipboard_busy
		or _history_reset_busy
		or _has_pending_recovery()
	):
		return
	var graph: GFFlowGraph = _graph
	var context: GFEditorToolContext = _editor_context
	var state: GFFlowEditorHistoryState = _history_state
	var generation: int = _edit_generation
	var status: Dictionary = state.get_status()
	if not GFVariantData.get_option_bool(status, "can_reset"):
		_update_edit_availability()
		return
	var token: Dictionary = state.capture_reset_token()
	if not is_instance_valid(self) or not _is_history_reset_view_current(
		graph,
		context,
		state,
		generation
	):
		return
	if not GFVariantData.get_option_bool(token, "ok"):
		_history_feedback = GFEditorText.text("flow.the_native_history_cannot_be_reset_right_now")
		_history_feedback_state = _capture_history_feedback_state()
		_show_details(token)
		_update_edit_availability()
		return
	var scope: StringName = GFVariantData.get_option_string_name(
		status,
		"scope",
		&"unavailable"
	)
	var text: String = _make_history_reset_text(scope)
	if text.is_empty():
		return
	_history_reset_token = token.duplicate(true)
	_history_reset_graph = weakref(graph)
	_history_reset_context = weakref(context)
	_history_reset_guard = weakref(state)
	_history_reset_generation = generation
	_history_reset_dialog.dialog_text = text
	_history_reset_dialog.popup_centered(Vector2i(640, 320))


## 提交前消费确认，清除回调后再检查页面；失权不更新新页面，也不恢复旧图值。
## [br]
## @api private
func _on_history_reset_confirmed() -> void:
	if _history_reset_token.is_empty():
		return
	var token: Dictionary = _history_reset_token.duplicate(true)
	var graph: GFFlowGraph = _get_flow_graph_value(_history_reset_graph.get_ref()) if _history_reset_graph != null else null
	var context: GFEditorToolContext = null
	if _history_reset_context != null:
		var context_value: Variant = _history_reset_context.get_ref()
		if context_value is GFEditorToolContext:
			context = context_value
	var state: GFFlowEditorHistoryState = null
	if _history_reset_guard != null:
		var state_value: Variant = _history_reset_guard.get_ref()
		if state_value is GFFlowEditorHistoryState:
			state = state_value
	var generation: int = _history_reset_generation
	var page_ref: WeakRef = weakref(self)
	_invalidate_history_reset_request(false)
	if not is_instance_valid(self) or not _is_history_reset_view_current(
		graph,
		context,
		state,
		generation
	):
		return
	_history_reset_busy = true
	_history_reset_view_invalidated = false
	_update_edit_availability()
	var result: Dictionary = state.confirm_reset(token)
	var page_value: Variant = page_ref.get_ref()
	if not page_value is GFFlowGraphDock:
		return
	_history_reset_busy = false
	if is_inside_tree() and not is_queued_for_deletion():
		_update_edit_availability()
	if (
		not is_inside_tree()
		or is_queued_for_deletion()
		or _history_reset_view_invalidated
		or graph != _graph
		or context != _editor_context
		or state != _history_state
	):
		return
	if GFVariantData.get_option_bool(result, "ok"):
		_history_feedback = GFEditorText.text("flow.undo_history_reset_the_graph_retains_its_data")
		if GFVariantData.get_option_string_name(result, "scope") == &"global":
			_history_feedback += GFEditorText.text("flow.entries_for_other_resources_in_the_shared_global")
	elif GFVariantData.get_option_string_name(result, "reason") == &"postcondition_failed" or GFVariantData.get_option_bool(result, "history_cleared"):
		_history_feedback = GFEditorText.text("flow.history_was_cleared_but_it_changed_again_or")
	elif GFVariantData.get_option_string_name(result, "reason") == &"confirmation_stale":
		_history_feedback = GFEditorText.text("flow.confirmation_expired_no_entries_were_cleared_start_the")
	else:
		_history_feedback = GFEditorText.text("flow.undo_history_was_not_fully_reset_the_current")
	_history_feedback_state = _capture_history_feedback_state()
	_update_edit_availability()
	_show_details(result)


## 取消只撤销本次确认，不改变图值、原生历史或共享失配状态。
## [br]
## @api private
func _on_history_reset_canceled() -> void:
	_invalidate_history_reset_request()


## 处理路径提交并加载指定流程图资源。
## [br]
## @api private
func _on_path_submitted(path: String) -> void:
	set_graph_path(path)


## 处理浏览按钮并打开资源选择对话框。
## [br]
## @api private
func _on_browse_pressed() -> void:
	if is_instance_valid(_file_dialog):
		_file_dialog.popup_centered_ratio(0.6)


## 定位已经加载的流程图资源。
## [br]
## @api private
func _on_locate_resource_pressed() -> void:
	if _graph == null or _graph.resource_path.is_empty():
		_set_status(
			_summary_label,
			GFEditorText.text("flow.select_a_saved_flowgraph_resource_first")
		)
		return
	if Engine.is_editor_hint():
		EditorInterface.get_file_system_dock().navigate_to_path(_graph.resource_path)


## 处理资源选择结果并加载选中文件。
## [br]
## @api private
func _on_file_selected(path: String) -> void:
	set_graph_path(path)


## 通过统一资源入口重新加载路径，撤销此前菜单与模板请求。
## [br]
## @api private
func _on_refresh_pressed() -> void:
	set_graph_path(_path_edit.text if _path_edit != null else _graph_path)


## 处理自动布局按钮并提交节点位置变更。
## [br]
## @api private
func _on_auto_layout_pressed() -> void:
	if not _can_edit():
		return

	var editor_model: GFFlowGraphEditorModel = GFFlowGraphEditorModel.new()
	var positions: Dictionary = editor_model.build_layout_positions(_graph, _DEFAULT_LAYOUT_OPTIONS)
	_commit_edit(
		GFFlowGraphEditCommand.create_layout_edit(
			_graph,
			positions,
			GFEditorText.text("flow.auto_layout_flow_nodes")
		)
	)


## 处理保存按钮并显示保存结果。
## [br]
## @api private
func _on_save_pressed() -> void:
	var error: Error = _save_graph()
	_details.text = GFEditorText.text("flow.save_result") % error_string(error)


## 处理 GraphEdit 连线请求并创建连接编辑命令。
## [br]
## @api private
func _on_connection_request(
	from_control_name: StringName,
	from_port_index: int,
	to_control_name: StringName,
	to_port_index: int
) -> void:
	if not _can_edit():
		return

	var from_node_id: StringName = _get_node_id_for_control(from_control_name)
	var to_node_id: StringName = _get_node_id_for_control(to_control_name)
	var from_lookup: Dictionary = _get_port_lookup_for_slot(
		from_node_id,
		"output_ports",
		from_port_index
	)
	var to_lookup: Dictionary = _get_port_lookup_for_slot(
		to_node_id,
		"input_ports",
		to_port_index
	)
	if not GFVariantData.get_option_bool(
		from_lookup,
		"ok",
		false
	) or not GFVariantData.get_option_bool(
		to_lookup,
		"ok",
		false
	):
		_show_details(
			{
				"ok": false,
				"error": "missing_port_for_slot",
				"from_slot": from_port_index,
				"to_slot": to_port_index,
			}
		)
		return

	var command: GFFlowGraphEditCommand = GFFlowGraphEditCommand.create_connection_edit(
		_graph,
		from_node_id,
		GFVariantData.get_option_string_name(
			from_lookup,
			"port_id",
			&""
		),
		to_node_id,
		GFVariantData.get_option_string_name(
			to_lookup,
			"port_id",
			&""
		)
	)
	_commit_edit(command)


## 处理 GraphEdit 断线请求并创建连接移除命令。
## [br]
## @api private
func _on_disconnection_request(
	from_control_name: StringName,
	from_port_index: int,
	to_control_name: StringName,
	to_port_index: int
) -> void:
	if not _can_edit():
		return

	var from_node_id: StringName = _get_node_id_for_control(from_control_name)
	var to_node_id: StringName = _get_node_id_for_control(to_control_name)
	var from_lookup: Dictionary = _get_port_lookup_for_slot(
		from_node_id,
		"output_ports",
		from_port_index
	)
	var to_lookup: Dictionary = _get_port_lookup_for_slot(
		to_node_id,
		"input_ports",
		to_port_index
	)
	if GFVariantData.get_option_bool(
		from_lookup,
		"ok",
		false
	) and GFVariantData.get_option_bool(
		to_lookup,
		"ok",
		false
	):
		_commit_edit(
			GFFlowGraphEditCommand.create_connection_edit(
				_graph,
				from_node_id,
				GFVariantData.get_option_string_name(
					from_lookup,
					"port_id",
					&""
				),
				to_node_id,
				GFVariantData.get_option_string_name(
					to_lookup,
					"port_id",
					&""
				),
				true
			)
		)


## 处理 GraphEdit 节点删除请求并创建图编辑命令。
## [br]
## @api private
func _on_delete_nodes_request(control_names: Array) -> void:
	if not _can_edit():
		return

	var node_ids: PackedStringArray = PackedStringArray()
	for control_name_variant: Variant in control_names:
		var node_id: StringName = _get_node_id_for_control(_get_string_name_value(control_name_variant))
		if node_id != &"":
			_append_packed_string(
				node_ids,
				String(node_id)
			)
	if node_ids.is_empty() and _selected_node_id != &"":
		_append_packed_string(
			node_ids,
			String(_selected_node_id)
		)

	_commit_edit(GFFlowGraphEditCommand.create_node_removal(_graph, node_ids))


## 处理 GraphEdit 节点选择事件并显示详情。
## [br]
## @api private
func _on_node_selected(node: Node) -> void:
	if node == null or node.get_parent() != _graph_edit:
		return
	_selected_node_id = _get_string_name_value(node.get_meta("node_id", &""))
	if _node_controls_by_id.get(_selected_node_id) != node:
		return
	_update_edit_availability()
	var node_entry: Dictionary = _get_node_entry(_selected_node_id)
	if not node_entry.is_empty():
		_show_details(_node_details(node_entry))


## 取消选择后同步复制按钮；旧画布控件不能改变当前页面资格。
## [br]
## @api private
func _on_node_deselected(node: Node) -> void:
	if node != null and node.get_parent() == _graph_edit:
		_update_edit_availability()


## 所有复制入口共用的操作；候选构建后重新验证图、权限和代次。
## [br]
## @api private
func _on_clipboard_action(operation: int, offset: Vector2 = Vector2(30, 30)) -> void:
	if not _can_copy():
		return
	var graph: GFFlowGraph = _graph
	var generation: int = _edit_generation
	if operation == _ClipboardOperation.PASTE:
		if _can_edit() and not _clipboard.is_empty():
			var command: GFFlowGraphEditCommand = GFFlowGraphEditCommand.create_selection_paste(
				graph,
				_clipboard,
				offset
			)
			if is_instance_valid(self):
				_commit_insert(
					command,
					generation,
					graph
				)
		return
	var identifiers: PackedStringArray = _selected_node_ids()
	if identifiers.is_empty():
		return
	var model: GFFlowGraphEditorModel = GFFlowGraphEditorModel.new()
	var package: Dictionary = model.build_selection_package(graph, identifiers)
	if (
		not is_instance_valid(self)
		or generation != _edit_generation
		or graph != _graph
		or not _can_copy()
	):
		return
	if not GFVariantData.get_option_bool(package, "ok"):
		_show_clipboard_failure(package)
		return
	if operation == _ClipboardOperation.DUPLICATE:
		if _can_edit():
			var command: GFFlowGraphEditCommand = GFFlowGraphEditCommand.create_selection_paste(
				graph,
				package,
				offset,
				GFEditorText.text("flow.duplicate_flow_nodes")
			)
			if is_instance_valid(self):
				_commit_insert(
					command,
					generation,
					graph
				)
		return
	if operation == _ClipboardOperation.CUT:
		if not _can_edit():
			return
		var command: GFFlowGraphEditCommand = GFFlowGraphEditCommand.create_node_removal(graph, identifiers)
		_clipboard_busy = true
		_commit_edit(command)
		if not is_instance_valid(self):
			return
		_clipboard_busy = false
		_update_edit_availability()
		if (
			command == null
			or command.get_last_execute_error() != OK
			or not command.is_executed()
			or graph != _graph
			or not is_inside_tree()
		):
			return
	elif operation != _ClipboardOperation.COPY:
		return
	_clipboard = package
	_update_edit_availability()
	_set_status(
		_clipboard_status,
		GFEditorText.text("flow.clipboard.nodes_copied_with_external_successors") % GFVariantData.get_option_int(package, "node_count")
	)


## 打开右键菜单并固定当前资源、选择与粘贴位置；菜单不会执行节点业务。
## [br]
## @api private
func _on_clipboard_popup_requested(_at_position: Vector2) -> void:
	if not _can_copy():
		return
	_update_edit_availability()
	_menu_generation = _edit_generation
	_menu_selection = _selected_node_ids()
	_menu_paste_offset = (_graph_edit.get_local_mouse_position() + _graph_edit.scroll_offset) / _graph_edit.zoom - _clipboard_origin()
	for operation: int in range(4):
		var button: Button = _get_button_value(_clipboard_buttons.get(operation))
		_clipboard_menu.set_item_disabled(
			operation,
			button == null or button.disabled
		)
	_clipboard_menu.position = Vector2i(get_global_mouse_position())
	_clipboard_menu.popup()


## 只消费当前菜单的动作；换图、外部结构变化或选择变化后迟到请求被拒绝。
## [br]
## @api private
func _on_clipboard_menu_pressed(operation: int) -> void:
	if _menu_generation != _edit_generation or _menu_selection != _selected_node_ids():
		return
	_menu_generation = -1
	_on_clipboard_action(
		operation,
		_menu_paste_offset if operation == _ClipboardOperation.PASTE else Vector2(30, 30)
	)


## 用户明确请求已保存资源模板；冻结本次资源和权限代次，不扫描项目脚本。
## [br]
## @api private
func _on_template_pressed() -> void:
	if (
		not _can_edit()
		or not _clipboard_is_visible()
		or _clipboard_busy
	):
		return
	_template_generation = _edit_generation
	_template_requested_start = _template_start.button_pressed
	_template_dialog.popup_centered_ratio(0.6)


## 读取明确选择的节点资源并构建独立副本；加载或复制回调重入后失权则不提交。
## [br]
## @api private
func _on_template_selected(path: String) -> void:
	var generation: int = _template_generation
	_template_generation = -1
	if (
		generation != _edit_generation
		or not _can_edit()
		or not _clipboard_is_visible()
		or _clipboard_busy
	):
		return
	if (
		not _is_project_resource_path(path)
		or path != path.simplify_path()
		or path.get_extension().to_lower() not in ["tres", "res"]
		or not FileAccess.file_exists(path)
	):
		return
	var graph: GFFlowGraph = _graph
	var resource: Resource = ResourceLoader.load(path)
	if (
		not is_instance_valid(self)
		or generation != _edit_generation
		or graph != _graph
		or not _can_edit()
		or not _clipboard_is_visible()
	):
		return
	if not (resource is GFFlowNode):
		_set_status(
			_clipboard_status,
			GFEditorText.text("flow.the_selected_file_does_not_contain_a_gfflownode")
		)
		return
	var template: GFFlowNode = resource
	var insertion_position: Vector2 = (_graph_edit.scroll_offset + _graph_edit.size * 0.5) / _graph_edit.zoom
	var command: GFFlowGraphEditCommand = GFFlowGraphEditCommand.create_template_insertion(
		graph,
		template,
		insertion_position,
		_template_requested_start
	)
	if is_instance_valid(self):
		_commit_insert(
			command,
			generation,
			graph
		)


## 处理节点拖动结束并提交位置变更。
## [br]
## @api private
func _on_end_node_move() -> void:
	if (
		_move_graph == null
		or _move_graph != _graph
		or not _can_edit()
	):
		_move_graph = null
		refresh()
		return
	_move_graph = null
	_commit_edit(
		GFFlowGraphEditCommand.create_layout_edit(
			_graph,
			_get_canvas_positions(),
			GFEditorText.text("flow.move_flow_node")
		)
	)


## 处理条目树选择事件并显示所选详情。
## [br]
## @api private
func _on_item_selected() -> void:
	var item: TreeItem = _tree.get_selected()
	if item == null:
		return

	var metadata: Variant = item.get_metadata(0)
	if metadata is Dictionary:
		_show_details(metadata)
