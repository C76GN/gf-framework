@tool

## GFSceneGroupDock: 编辑器期已保存场景 Group 声明查询页面。
##
## 用户主动刷新后分批读取磁盘场景，按组名、场景路径或节点路径搜索并定位声明节点。
## 只读查询不包含未保存编辑或运行时添加的组；定位通过编辑器打开源场景。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since 12.0.0
class_name GFSceneGroupDock
extends VBoxContainer


# --- 常量 ---

## 已保存场景组声明索引实现脚本。
## [br]
## @api private
## [br]
const _INDEX_SCRIPT = preload("res://addons/gf/tools/scene_groups/gf_scene_group_index.gd")

## Editor workspace UI 辅助脚本。
## [br]
## @api private
## [br]
const _WORKSPACE_UI = preload("res://addons/gf/kernel/editor/gf_editor_workspace_ui.gd")

## Variant 字典读取辅助脚本。
## [br]
## @api private
## [br]
const _VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 查询结果页的最大行数。
## [br]
## @api private
## [br]
const _PAGE_SIZE: int = 100

## 每帧推进扫描索引处理的最大单位数。
## [br]
## @api private
## [br]
const _ENTRIES_PER_FRAME: int = 64

## Editor 定位流程允许等待场景打开的毫秒数。
## [br]
## @api private
## [br]
const _LOCATION_TIMEOUT_MSEC: int = 5000


# --- 私有变量 ---

## 当前 Dock 使用的声明索引。
## [br]
## @api private
## [br]
var _index: GFSceneGroupIndex = _INDEX_SCRIPT.new()

## 独立保留手动脚本扫描的结果。
## [br]
## @api private
var _scripts: GFSceneGroupIndex = _INDEX_SCRIPT.new()

## 选择声明、固定脚本调用或待确认调用。
## [br]
## @api private
var _view: OptionButton

## 根据所选视图打开场景或脚本。
## [br]
## @api private
var _open_button: Button

## 扫描根路径输入控件。
## [br]
## @api private
## [br]
var _scan_root: LineEdit

## 行搜索输入控件。
## [br]
## @api private
## [br]
var _search: LineEdit

## 刷新索引按钮。
## [br]
## @api private
## [br]
var _refresh_button: Button

## 取消当前扫描按钮。
## [br]
## @api private
## [br]
var _cancel_button: Button

## 查询结果树控件。
## [br]
## @api private
## [br]
var _results: Tree

## 上一页按钮。
## [br]
## @api private
## [br]
var _previous_button: Button

## 下一页按钮。
## [br]
## @api private
## [br]
var _next_button: Button

## 扫描摘要标签。
## [br]
## @api private
## [br]
var _summary: Label

## 分页摘要标签。
## [br]
## @api private
## [br]
var _page_summary: Label

## 扫描问题详情控件。
## [br]
## @api private
## [br]
var _issues: TextEdit

## 场景定位状态标签。
## [br]
## @api private
## [br]
var _location_status: Label

## 当前结果页的起始偏移。
## [br]
## @api private
## [br]
var _offset: int = 0

## Dock 是否正在推进索引扫描。
## [br]
## @api private
## [br]
var _scanning: bool = false

## 距上次摘要重绘累计的帧时间。
## [br]
## @api private
## [br]
var _summary_elapsed: float = 0.0

## 等待完成的场景节点定位请求。
## [br]
## @api private
## [br]
var _pending_location: Dictionary = {}

## 当前定位请求的超时时刻。
## [br]
## @api private
## [br]
var _location_deadline: int = 0


# --- Godot 生命周期方法 ---

## 建立查询控件并显示初始摘要与空结果页；有实际扫描或定位工作前关闭逐帧处理。
## [br]
## @api private
func _init() -> void:
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name = "GFSceneGroupDock"
	_WORKSPACE_UI.apply_page_root(self)
	_build_ui()
	_render_summary()
	_render_page()
	set_process(false)


## 根据已有扫描或节点定位工作恢复逐帧推进。
## [br]
## @api private
func _ready() -> void:
	set_process(_scanning or not _pending_location.is_empty())


## 按固定条目预算推进扫描，节流刷新摘要并在结束时刷新结果页；同时推进待定位场景，空闲时关闭处理。
## [br]
## @api private
func _process(delta: float) -> void:
	if _scanning:
		_scanning = _active_index().advance(_ENTRIES_PER_FRAME)
		_summary_elapsed += delta
		if not _scanning or _summary_elapsed >= 0.15:
			_summary_elapsed = 0.0
			_render_summary()
		if not _scanning:
			_render_page()
	if not _pending_location.is_empty():
		_advance_location()
	set_process(_scanning or not _pending_location.is_empty())


## 退树时取消尚未完成的扫描及定位，停止持有目录枚举工作。
## [br]
## @api private
func _exit_tree() -> void:
	cancel_scan()


# --- 公共方法 ---

## 清除旧结果并开始扫描指定项目目录；页面入树后按帧推进。
## 返回 ERR_BUSY 时保留当前扫描和页面状态，不产生刷新副作用。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param root_path: res:// 下的已保存场景搜索根目录。
## [br]
## @return 初始化扫描的 Error；无效输入会呈现 failed 状态。
func refresh(root_path: String = "res://") -> Error:
	if _scanning:
		return ERR_BUSY
	_view.select(0)
	_configure_view()
	return _refresh_view(root_path)


## 取消当前扫描和待完成定位；保留已收集结果，并明确标记取消状态。
## [br]
## @api public
## [br]
## @since 12.0.0
func cancel_scan() -> void:
	_index.cancel()
	_scripts.cancel()
	_scanning = false
	_pending_location.clear()
	if is_instance_valid(_location_status):
		_location_status.text = ""
	_render_summary()
	_render_page()
	set_process(false)


## 获取扫描摘要的防御性副本；结果行通过页面分页呈现。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @return 与 GFSceneGroupIndex.get_snapshot() 相同的摘要。
## [br]
## @schema return: Dictionary，status 为 idle/scanning/complete/partial/cancelled/failed；root_path 为 String；entry_count、scene_count、row_count、omitted_issue_count 为 int；issues 为 Array[Dictionary]，每项含 String 字段 code、path、message。
func get_snapshot() -> Dictionary:
	return _active_index().get_snapshot()


# --- 私有/辅助方法 ---

## 读取当前视图所属的数据集。
## [br]
## @api private
func _active_index() -> GFSceneGroupIndex:
	return _index if _view.selected == 0 else _scripts


## 在用户请求后才扫描当前数据集。
## [br]
## @api private
func _refresh_view(root_path: String) -> Error:
	var scan_error: Error = _index.begin_scan(root_path) if _view.selected == 0 else _scripts.begin_script_scan(root_path)
	if scan_error == ERR_BUSY:
		return scan_error
	_pending_location.clear()
	_location_status.text = ""
	_offset = 0
	_scan_root.text = root_path
	_scanning = _status() == "scanning"
	_summary_elapsed = 0.0
	_render_summary()
	_render_page()
	set_process(_scanning)
	return scan_error


## 切换列标题、筛选提示与定位按钮。
## [br]
## @api private
func _configure_view() -> void:
	var scripts: bool = _view.selected != 0
	_search.placeholder_text = GFEditorText.text("scene_groups.search_groups_methods_or_script_paths") if scripts else GFEditorText.text("scene_groups.search_groups_scenes_or_node_paths")
	_results.set_column_title(
		0,
		GFEditorText.text("scene_groups.usage_status") if _view.selected == 2 else GFEditorText.text("scene_groups.group")
	)
	_results.set_column_title(
		1,
		GFEditorText.text("scene_groups.method") if scripts else GFEditorText.text("scene_groups.scene_declaration")
	)
	_results.set_column_title(
		2,
		GFEditorText.text("scene_groups.script_and_line") if scripts else GFEditorText.text("scene_groups.node_path")
	)
	_open_button.text = GFEditorText.text("scene_groups.open_script") if scripts else GFEditorText.text("scene_groups.locate_node")
	_open_button.tooltip_text = GFEditorText.text("scene_groups.open_the_selected_result_or_double_click_to")
	_scan_root.tooltip_text = GFEditorText.text("scene_groups.scan_saved_gdscript_files_in_this_directory") if scripts else GFEditorText.text("scene_groups.scan_saved_scenes_in_this_directory")


## 查询当前页，两个脚本视图共享同一次扫描。
## [br]
## @api private
func _query_page() -> Dictionary:
	if _view.selected == 0:
		return _index.query(
			_search.text,
			_offset,
			_PAGE_SIZE
		)
	return _scripts.query_script_usage(
		_search.text,
		_offset,
		_PAGE_SIZE,
		_view.selected == 2
	)


## 构建扫描根、搜索、分页、诊断和节点定位控件；结果描述限定为磁盘中保存的 Group 声明。
## [br]
## @api private
func _build_ui() -> void:
	_view = OptionButton.new()
	_view.name = "GroupView"
	_view.add_item(GFEditorText.text("scene_groups.scene_declarations"))
	_view.add_item(GFEditorText.text("scene_groups.script_usage"))
	_view.add_item(GFEditorText.text("scene_groups.script_calls_to_review"))
	var _view_connected: int = _view.item_selected.connect(_on_view_selected)
	add_child(_view)
	var toolbar: HBoxContainer = _WORKSPACE_UI.make_toolbar()
	add_child(toolbar)
	_scan_root = LineEdit.new()
	_scan_root.name = "ScanRoot"
	_scan_root.text = "res://"
	_scan_root.placeholder_text = GFEditorText.text("scene_groups.scene_root_directory_e_g_res_scenes")
	_scan_root.tooltip_text = GFEditorText.text("scene_groups.scan_tscn_and_scn_files_in_this_directory")
	_scan_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_child(_scan_root)
	_refresh_button = _WORKSPACE_UI.make_button(
		GFEditorText.text("scene_groups.refresh"),
		GFEditorText.text("scene_groups.reread_scenes_from_disk"),
		_on_refresh_pressed
	)
	_refresh_button.name = "Refresh"
	toolbar.add_child(_refresh_button)
	_cancel_button = _WORKSPACE_UI.make_button(
		GFEditorText.text("editor.common.cancel"),
		GFEditorText.text("scene_groups.stop_further_scanning"),
		cancel_scan
	)
	_cancel_button.name = "Cancel"
	toolbar.add_child(_cancel_button)
	_search = LineEdit.new()
	_search.name = "Search"
	_search.placeholder_text = GFEditorText.text("scene_groups.search_groups_scenes_or_node_paths")
	_search.tooltip_text = GFEditorText.text("scene_groups.text_searches_ignore_case_group_names_retain_their")
	var _search_result: int = _search.text_changed.connect(_on_search_text_changed)
	add_child(_search)
	_summary = _WORKSPACE_UI.make_summary_label()
	_summary.name = "Summary"
	add_child(_summary)
	_results = Tree.new()
	_results.name = "Results"
	_results.columns = 3
	_results.hide_root = true
	_results.select_mode = Tree.SELECT_ROW
	_results.column_titles_visible = true
	_results.set_column_title(
		0,
		GFEditorText.text("scene_groups.group")
	)
	_results.set_column_title(
		1,
		GFEditorText.text("scene_groups.scene_declaration")
	)
	_results.set_column_title(
		2,
		GFEditorText.text("scene_groups.node_path")
	)
	_results.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_results.custom_minimum_size.y = 160.0
	var _activate_result: int = _results.item_activated.connect(_on_location_requested)
	add_child(_results)
	var pagination: HBoxContainer = _WORKSPACE_UI.make_toolbar()
	add_child(pagination)
	_previous_button = _WORKSPACE_UI.make_button(
		GFEditorText.text("scene_groups.previous_page"),
		"",
		_on_previous_pressed
	)
	_previous_button.name = "PreviousPage"
	pagination.add_child(_previous_button)
	_page_summary = _WORKSPACE_UI.make_summary_label()
	_page_summary.name = "PageSummary"
	_page_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pagination.add_child(_page_summary)
	_next_button = _WORKSPACE_UI.make_button(
		GFEditorText.text("scene_groups.next_page"),
		"",
		_on_next_pressed
	)
	_next_button.name = "NextPage"
	pagination.add_child(_next_button)
	_open_button = _WORKSPACE_UI.make_button(
		GFEditorText.text("scene_groups.locate_node"),
		GFEditorText.text("scene_groups.open_the_scene_declaration_and_select_its_node"),
		_on_location_requested
	)
	_open_button.name = "OpenLocation"
	pagination.add_child(_open_button)
	_location_status = _WORKSPACE_UI.make_summary_label()
	_location_status.name = "LocationStatus"
	add_child(_location_status)
	_issues = _WORKSPACE_UI.make_details_output(96.0)
	_issues.name = "Issues"
	add_child(_issues)


## 从索引快照读取状态字段；字段缺失或类型不匹配时回退为 idle。
## [br]
## @api private
## [br]
func _status() -> String:
	return _VARIANT_ACCESS_SCRIPT.get_option_string(
		_active_index().get_snapshot(),
		"status",
		"idle"
	)


## 从索引快照区分完整、部分、取消和失败结果，显示预算省略诊断，并随扫描状态锁定输入控件。
## [br]
## @api private
func _render_summary() -> void:
	var snapshot: Dictionary = _active_index().get_snapshot()
	var status: String = _VARIANT_ACCESS_SCRIPT.get_option_string(
		snapshot,
		"status",
		"idle"
	)
	var prefix: String = GFEditorText.text("scene_groups.no_scan_yet_click_refresh_to_read_files")
	match status:
		"scanning":
			prefix = GFEditorText.text("scene_groups.scanning")
		"complete":
			prefix = GFEditorText.text("scene_groups.scan_complete")
		"partial":
			prefix = GFEditorText.text("scene_groups.scan_incomplete_results_cover_only_the_files_read")
		"cancelled":
			prefix = GFEditorText.text("scene_groups.scan_canceled_results_cover_files_read_before_cancellation")
		"failed":
			prefix = GFEditorText.text("scene_groups.scan_failed_check_the_root_directory_and_issue")
	_summary.text = (
		GFEditorText.text("scene_groups.checked_entries_processed_scenes_and_collected_declarations")
		% [
			prefix,
			_VARIANT_ACCESS_SCRIPT.get_option_int(
				snapshot,
				"entry_count",
				0
			),
			_VARIANT_ACCESS_SCRIPT.get_option_int(
				snapshot,
				"scene_count",
				0
			),
			_VARIANT_ACCESS_SCRIPT.get_option_int(
				snapshot,
				"row_count",
				0
			),
		]
	)
	if _view.selected != 0:
		_summary.text = (
			GFEditorText.text("scene_groups.checked_entries_processed_scripts_and_collected_calls")
			% [
				prefix,
				snapshot["entry_count"],
				snapshot.get("script_count", 0),
				snapshot.get("script_row_count", 0),
			]
		)
	if status != "idle":
		_summary.text += GFEditorText.text("scene_groups.scope") % _VARIANT_ACCESS_SCRIPT.get_option_string(snapshot, "root_path")
	_view.disabled = _scanning
	_refresh_button.disabled = _scanning
	_cancel_button.disabled = not _scanning
	_scan_root.editable = not _scanning
	_search.editable = not _scanning
	var messages: PackedStringArray = PackedStringArray()
	var issue_values: Variant = snapshot.get("issues", [])
	if issue_values is Array:
		for issue_value: Variant in issue_values:
			if issue_value is Dictionary:
				var issue: Dictionary = issue_value
				var _message_added: bool = messages.append(
					"%s: %s\n%s"
					% [
						_VARIANT_ACCESS_SCRIPT.get_option_string(
							issue,
							"code",
							""
						),
						_VARIANT_ACCESS_SCRIPT.get_option_string(
							issue,
							"path",
							""
						),
						GFEditorText.report(
							"scene_groups",
							_VARIANT_ACCESS_SCRIPT.get_option_string(
								issue,
								"message",
								""
							)
						),
					]
				)
	var omitted: int = _VARIANT_ACCESS_SCRIPT.get_option_int(
		snapshot,
		"omitted_issue_count",
		0
	)
	if omitted > 0:
		var _omission_added: bool = messages.append(GFEditorText.text("scene_groups.more_issues_are_not_shown") % omitted)
	_issues.text = "\n\n".join(messages)
	_issues.visible = not messages.is_empty()


## 重新查询当前文本与偏移，必要时把越界偏移退回最后一页；每行保留独立元数据用于后续节点定位。
## [br]
## @api private
func _render_page() -> void:
	_results.clear()
	var page: Dictionary = _query_page()
	var total: int = _VARIANT_ACCESS_SCRIPT.get_option_int(
		page,
		"total",
		0
	)
	if _offset >= total and _offset > 0:
		_offset = maxi(
			0,
			int((total - 1) / float(_PAGE_SIZE)) * _PAGE_SIZE
		)
		page = _query_page()
	var tree_root: TreeItem = _results.create_item()
	var rows: Variant = page.get("rows", [])
	var visible_count: int = 0
	if rows is Array:
		for row_value: Variant in rows:
			if row_value is Dictionary:
				var row: Dictionary = row_value
				var item: TreeItem = _results.create_item(tree_root)
				if _view.selected == 0:
					item.set_text(
						0,
						_VARIANT_ACCESS_SCRIPT.get_option_string(row, "group")
					)
					item.set_text(
						1,
						_VARIANT_ACCESS_SCRIPT.get_option_string(row, "scene_path")
					)
					item.set_text(
						2,
						_VARIANT_ACCESS_SCRIPT.get_option_string(row, "node_path")
					)
				else:
					var description: String = _VARIANT_ACCESS_SCRIPT.get_option_string(row, "group")
					if _view.selected == 2:
						description = GFEditorText.text("scene_groups.dynamic_group_name") if row["resolution"] == "dynamic_group" else GFEditorText.text("scene_groups.receiver_needs_confirmation")
					item.set_text(0, description)
					item.set_text(
						1,
						_VARIANT_ACCESS_SCRIPT.get_option_string(row, "method")
					)
					item.set_text(
						2,
						"%s:%d"
						% [row["path"], row["line"]]
					)
				item.set_metadata(
					0,
					row.duplicate(true)
				)
				visible_count += 1
	_page_summary.text = (
		GFEditorText.text("scene_groups.matches_of")
		% [
			_offset + 1 if visible_count > 0 else 0,
			_offset + visible_count,
			total,
		]
	)
	if total == 0:
		_page_summary.text = GFEditorText.text("scene_groups.no_matching_declarations") if _view.selected == 0 and _status() == "complete" else GFEditorText.text("scene_groups.no_matching_results")
	_previous_button.disabled = _scanning or _offset == 0
	_next_button.disabled = _scanning or _offset + visible_count >= total


## 等待编辑器打开指定场景直到截止时间；消费定位请求后复核节点和组仍存在，才修改编辑器选择。
## [br]
## @api private
func _advance_location() -> void:
	var scene_path: String = _VARIANT_ACCESS_SCRIPT.get_option_string(
		_pending_location,
		"scene_path",
		""
	)
	var edited_root: Node = EditorInterface.get_edited_scene_root()
	if edited_root == null or edited_root.scene_file_path != scene_path:
		if Time.get_ticks_msec() >= _location_deadline:
			_location_status.text = GFEditorText.text("scene_groups.could_not_open_the_scene_containing_this_declaration")
			_pending_location.clear()
		return
	var node_path: String = _VARIANT_ACCESS_SCRIPT.get_option_string(
		_pending_location,
		"node_path",
		""
	)
	var group: String = _VARIANT_ACCESS_SCRIPT.get_option_string(
		_pending_location,
		"group",
		""
	)
	var target_node: Node = edited_root.get_node_or_null(NodePath(node_path))
	_pending_location.clear()
	if target_node == null or not target_node.is_in_group(StringName(group)):
		_location_status.text = GFEditorText.text("scene_groups.the_declaration_moved_or_the_open_scene_has")
		return
	var selection: EditorSelection = EditorInterface.get_selection()
	if selection == null:
		_location_status.text = GFEditorText.text("scene_groups.editor_selection_is_unavailable")
		return
	selection.clear()
	selection.add_node(target_node)
	EditorInterface.edit_node(target_node)
	_location_status.text = (
		GFEditorText.text("scene_groups.located")
		% [scene_path, node_path]
	)


## 读取有界磁盘快照并检查现有编辑缓冲，拒绝跳转到已变化的行。
## [br]
## @api private
func _open_script_location(row: Dictionary) -> void:
	var path: String = _VARIANT_ACCESS_SCRIPT.get_option_string(row, "path")
	var digest: String = _VARIANT_ACCESS_SCRIPT.get_option_string(row, "digest")
	_location_status.text = GFEditorText.text("scene_groups.the_script_changed_or_is_unreadable_save_it")
	if not _scripts.is_script_location_current(row):
		return
	var script: Script = ResourceLoader.load(path, "GDScript") as Script
	if script == null:
		return
	EditorInterface.edit_script(script)
	var script_editor: ScriptEditor = EditorInterface.get_script_editor()
	var editor: ScriptEditorBase = script_editor.get_current_editor()
	if editor == null or script_editor.get_current_script() != script:
		return
	var control: Control = editor.get_base_editor()
	if not control is CodeEdit:
		return
	var code: CodeEdit = control
	if code.text.sha256_text() != digest:
		return
	var line: int = _VARIANT_ACCESS_SCRIPT.get_option_int(
		row,
		"line",
		1
	)
	code.set_caret_line(line - 1)
	code.set_caret_column(0)
	code.center_viewport_to_caret()
	_location_status.text = (
		"%s:%d"
		% [path, line]
	)


# --- 信号处理函数 ---

## 视图切换只重绘已有结果，取消旧定位。
## [br]
## @api private
func _on_view_selected(_index_value: int) -> void:
	_pending_location.clear()
	_location_status.text = ""
	_offset = 0
	_configure_view()
	_render_summary()
	_render_page()


## 使用扫描根输入框的当前文本启动一次刷新，错误由刷新流程更新界面。
## [br]
## @api private
func _on_refresh_pressed() -> void:
	var _scan_error: Error = _refresh_view(_scan_root.text)


## 撤销旧定位请求并回到第一页，再使用更新后的搜索文本渲染结果。
## [br]
## @api private
func _on_search_text_changed(_text: String) -> void:
	_pending_location.clear()
	_location_status.text = ""
	_offset = 0
	_render_page()


## 清除待定位状态，把结果偏移向前移动一页且不低于零。
## [br]
## @api private
func _on_previous_pressed() -> void:
	_pending_location.clear()
	_location_status.text = ""
	_offset = maxi(
		0,
		_offset - _PAGE_SIZE
	)
	_render_page()


## 清除待定位状态后推进一页；实际查询负责纠正超出当前结果总数的偏移。
## [br]
## @api private
func _on_next_pressed() -> void:
	_pending_location.clear()
	_location_status.text = ""
	_offset += _PAGE_SIZE
	_render_page()


## 捕获所选结果的元数据副本并有界等待编辑器打开场景；只有项目文件仍存在时才发起定位。
## [br]
## @api private
func _on_location_requested() -> void:
	_pending_location.clear()
	if not Engine.is_editor_hint():
		_location_status.text = GFEditorText.text("scene_groups.navigation_is_available_only_in_the_godot_editor")
		return
	var selected_item: TreeItem = _results.get_selected()
	if selected_item == null:
		_location_status.text = GFEditorText.text("scene_groups.select_a_result_first")
		return
	var row_value: Variant = selected_item.get_metadata(0)
	if not row_value is Dictionary:
		return
	var row: Dictionary = row_value
	if _view.selected != 0:
		_open_script_location(row)
		return
	var scene_path: String = _VARIANT_ACCESS_SCRIPT.get_option_string(
		row,
		"scene_path",
		""
	)
	if not FileAccess.file_exists(scene_path):
		_location_status.text = GFEditorText.text("scene_groups.the_scene_containing_this_declaration_was_moved_or")
		return
	_pending_location = row.duplicate(true)
	_location_deadline = Time.get_ticks_msec() + _LOCATION_TIMEOUT_MSEC
	_location_status.text = GFEditorText.text("scene_groups.opening_the_scene_containing_this_declaration")
	EditorInterface.open_scene_from_path(scene_path)
	set_process(true)
