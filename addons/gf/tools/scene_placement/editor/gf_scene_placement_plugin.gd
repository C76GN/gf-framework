@tool

## GFScenePlacementPlugin: Godot 原生注册的 3D 指针摆放子插件。
##
## 所有预览绘制由本插件拥有的 RenderingServer RID 完成，不向编辑场景添加预览节点。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
## [br]
## @since 12.0.0
class_name GFScenePlacementPlugin
extends EditorPlugin


# --- 私有变量 ---

## 原生停靠页使用稳定布局键和可翻译标题。
## [br]
## @api private
var _dock: EditorDock = null

## 当前插件侧栏面板。
## [br]
## @api private
## [br]
var _panel: GFScenePlacementPanel = null

## 当前活动的单次场景摆放操作。
## [br]
## @api private
## [br]
var _operation: GFScenePlacementOperation = null

## 当前编辑场景根节点的弱引用。
## [br]
## @api private
## [br]
var _scene_ref: WeakRef = null

## 当前摆放操作读取的选项副本。
## [br]
## @api private
## [br]
var _options: Dictionary = {}

## 本次会话开始时选定的源场景。
## [br]
## @api private
## [br]
var _source: PackedScene = null

## 本次会话开始时选定的父节点弱引用。
## [br]
## @api private
## [br]
var _parent_ref: WeakRef = null

## 本次会话是否在确认后继续拾取。
## [br]
## @api private
## [br]
var _continuous: bool = false

## 当前会话是否使用笔刷手势。
## [br]
## @api private
var _brush_mode: bool = false

## 按下左键至松手之间的独立笔画，身份同时用于验证同步回调。
## [br]
## @api private
var _stroke: GFScenePlacementStrokeCommand = null

## 拖动中每个已采样位置的线框实例，共享同一来源网格。
## [br]
## @api private
var _stroke_previews: Array[RID] = []

## 本次会话固定的碰撞查询掩码。
## [br]
## @api private
## [br]
var _collision_mask: int = 0

## 同一插件的连续表面拾取复用查询参数，避免每次移动重新分配。
## [br]
## @api private
var _surface_query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.new()

## 只在本次查询命中时读取。未命中时引擎不会清除上次命中的字段。
## [br]
## @api private
var _surface_result: PhysicsIntersectRayResult3D = PhysicsIntersectRayResult3D.new()

## 本次会话固定的线框代理尺寸。
## [br]
## @api private
## [br]
var _proxy_size: Vector3 = Vector3.ONE

## 确认及其同步选择回调期间拒绝嵌套确认。
## [br]
## @api private
## [br]
var _confirming: bool = false

## 最近一次摆放操作报告。
## [br]
## @api private
## [br]
var _last_report: Dictionary = {}

## 当前预览线框使用的 ImmediateMesh。
## [br]
## @api private
## [br]
var _preview_mesh: ImmediateMesh = null

## 当前由插件创建的预览 RenderingServer 实例 RID。
## [br]
## @api private
## [br]
var _preview_instance: RID = RID()

## 当前指针操作累计收到的输入事件数。
## [br]
## @api private
## [br]
var _input_count: int = 0

## Editor 根 Control 的弱引用。
## [br]
## @api private
## [br]
var _editor_base_ref: WeakRef = null


# --- Godot 生命周期方法 ---

## 登记原生插件身份，创建侧栏并连接编辑器和面板事件，然后启用视口输入转发及目标有效性巡检。
## [br]
## @api private
func _enter_tree() -> void:
	GFScenePlacementLauncher.notify_plugin_lifecycle(self, true)
	_editor_base_ref = weakref(EditorInterface.get_base_control())
	_panel = GFScenePlacementPanel.new()
	_dock = EditorDock.new()
	_dock.layout_key = _panel.name
	_dock.title = GFEditorText.text("scene_placement.gf_scene_placement")
	_dock.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_dock.default_slot = EditorDock.DOCK_SLOT_RIGHT_UL
	_dock.add_child(_panel)
	add_dock(_dock)
	var _start_connected: int = _panel.placement_requested.connect(_on_placement_requested)
	var _cancel_connected: int = _panel.cancel_requested.connect(cancel_placement)
	var _parent_connected: int = _panel.parent_pick_requested.connect(_on_parent_pick_requested)
	var _configuration_connected: int = _panel.configuration_changed.connect(cancel_placement)
	var _close_connected: int = _panel.close_requested.connect(_on_close_requested)
	var _visibility_connected: int = _panel.visibility_changed.connect(_on_visibility_changed)
	var _scene_connected: int = scene_changed.connect(_on_scene_changed)
	var _focus_connected: int = get_window().focus_exited.connect(_on_window_focus_exited)
	set_input_event_forwarding_always_enabled()
	set_process(true)


## 活动操作的目标失效或编辑场景已切换时取消预览，避免继续向旧场景确认。
## [br]
## @api private
func _process(_delta: float) -> void:
	if _operation == null:
		return
	if not _operation.is_destination_valid() or _get_scene_root() != EditorInterface.get_edited_scene_root():
		cancel_placement()
		_panel.show_status(GFEditorText.text("scene_placement.target.select_again"))


## 先撤销原生插件身份和摆放操作，再移除并排队释放侧栏，清空基座引用与诊断报告。
## [br]
## @api private
func _exit_tree() -> void:
	GFScenePlacementLauncher.notify_plugin_lifecycle(self, false)
	if get_window().focus_exited.is_connected(_on_window_focus_exited):
		get_window().focus_exited.disconnect(_on_window_focus_exited)
	cancel_placement()
	if is_instance_valid(_dock):
		remove_dock(_dock)
		_dock.queue_free()
	_dock = null
	_panel = null
	_editor_base_ref = null
	_last_report.clear()


# --- Godot 回调方法 ---

## 返回插件显示名称。
## [br]
## @api private
## [br]
func _get_plugin_name() -> String:
	return GFEditorText.text("scene_placement.gf_scene_placement")


## 把原生 3D 编辑器输入转交给同一指针处理入口，并原样返回事件消费结果。
## [br]
## @api private
func _forward_3d_gui_input(camera: Camera3D, event: InputEvent) -> int:
	return process_pointer(camera, event)


# --- 框架内部方法 ---

## 获取当前原生侧栏；普通 GUT 不应实例化该插件。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @return 活动面板或 null。
func get_panel() -> GFScenePlacementPanel:
	return _panel


## 处理由 Godot 3D 编辑器转发的输入。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param camera: 当前 3D 编辑器视口相机。
## [br]
## @param event: 视口原生输入事件。
## [br]
## @return EditorPlugin.AfterGUIInput；非活动/导航事件保持 PASS。
func process_pointer(camera: Camera3D, event: InputEvent) -> int:
	_input_count += 1
	if _operation == null or not is_instance_valid(camera):
		return AFTER_GUI_INPUT_PASS
	if _get_scene_root() != EditorInterface.get_edited_scene_root() or not _operation.is_destination_valid():
		cancel_placement()
		return AFTER_GUI_INPUT_PASS
	if event is InputEventKey:
		var key_event: InputEventKey = event
		if key_event.pressed and not key_event.echo:
			if key_event.keycode == KEY_ESCAPE or key_event.physical_keycode == KEY_ESCAPE:
				cancel_placement()
				return AFTER_GUI_INPUT_STOP
			if key_event.keycode == KEY_ENTER or key_event.physical_keycode == KEY_ENTER:
				if not _brush_mode:
					_confirm_placement()
				return AFTER_GUI_INPUT_STOP
	if event is InputEventMouseButton:
		var button_event: InputEventMouseButton = event
		if button_event.button_index == MOUSE_BUTTON_RIGHT and button_event.pressed:
			cancel_placement()
			return AFTER_GUI_INPUT_STOP
		if _brush_mode:
			return _brush_button(camera, button_event)
		if button_event.button_index == MOUSE_BUTTON_LEFT and not button_event.alt_pressed:
			if button_event.pressed:
				_update_pointer(camera, button_event.position)
				_confirm_placement()
			return AFTER_GUI_INPUT_STOP
	if event is InputEventMouseMotion:
		var motion_event: InputEventMouseMotion = event
		if _brush_mode and _stroke != null:
			if _confirming:
				return AFTER_GUI_INPUT_STOP
			if motion_event.alt_pressed or motion_event.button_mask != MOUSE_BUTTON_MASK_LEFT:
				cancel_placement()
				return AFTER_GUI_INPUT_PASS
			_update_pointer(camera, motion_event.position)
			return AFTER_GUI_INPUT_STOP
		if motion_event.alt_pressed or motion_event.button_mask != 0:
			return AFTER_GUI_INPUT_PASS
		_update_pointer(camera, motion_event.position)
		return AFTER_GUI_INPUT_STOP
	return AFTER_GUI_INPUT_PASS


## 取消活动操作并释放所有临时绘制 RID。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
func cancel_placement() -> void:
	var operation: GFScenePlacementOperation = _operation
	_operation = null
	_scene_ref = null
	_options.clear()
	_source = null
	_parent_ref = null
	_continuous = false
	_brush_mode = false
	_stroke = null
	_collision_mask = 0
	_proxy_size = Vector3.ONE
	_clear_preview()
	if is_instance_valid(_panel):
		_panel.show_status(GFEditorText.text("scene_placement.preview_stopped_adjust_the_parameters_to_start_again"))
	if operation != null:
		operation.cancel()


## 获取不含引擎对象的当前交互摘要。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @return 工具当前状态。
## [br]
## @schema return: Dictionary，包含 active/preview_visible/brush_mode: bool、state/input_count/stroke_samples/last_error: int。
func get_snapshot() -> Dictionary:
	var last_error: int = OK
	var error_value: Variant = _last_report.get("error_code", OK)
	if error_value is int:
		last_error = error_value
	return {
		"active": _operation != null,
		"preview_visible": _preview_instance.is_valid() or not _stroke_previews.is_empty(),
		"brush_mode": _brush_mode,
		"stroke_samples": _stroke_previews.size(),
		"state": _operation.get_state() if _operation != null else GFEditorPickOperation.State.IDLE,
		"input_count": _input_count,
		"last_error": last_error,
	}


# --- 私有/辅助方法 ---

## 按下只创建一笔数据，松手才将已采样的位置交给原编辑场景的撤销管理器。
## [br]
## @api private
func _brush_button(camera: Camera3D, event: InputEventMouseButton) -> int:
	if event.button_index == MOUSE_BUTTON_LEFT and event.is_canceled():
		cancel_placement()
		return AFTER_GUI_INPUT_STOP
	if event.button_index != MOUSE_BUTTON_LEFT or event.alt_pressed:
		if _stroke != null and event.alt_pressed:
			cancel_placement()
		return AFTER_GUI_INPUT_PASS
	if _confirming:
		return AFTER_GUI_INPUT_STOP
	if event.pressed:
		if _stroke == null:
			_stroke = GFScenePlacementStrokeCommand.new(
				_source,
				_panel.get_parent_node(),
				_get_scene_root(),
				_panel.get_brush_spacing()
			)
			_update_pointer(camera, event.position)
	elif _stroke != null:
		_update_pointer(camera, event.position)
		_finish_stroke()
	return AFTER_GUI_INPUT_STOP


## 创建期间重新核对笔画、目标与编辑场景，阻止同步回调替换操作后继续创建。
## [br]
## @api private
func _stroke_is_current(stroke: GFScenePlacementStrokeCommand) -> bool:
	return (
		_stroke == stroke
		and _operation != null
		and _operation.is_destination_valid()
		and _get_scene_root() == EditorInterface.get_edited_scene_root()
		and is_instance_valid(_panel)
		and _panel.is_visible_in_tree()
	)


## 完成整笔后回到下一笔的等待状态，只让当前笔画清理自身界面。
## [br]
## @api private
func _finish_stroke() -> void:
	var stroke: GFScenePlacementStrokeCommand = _stroke
	var count: int = stroke.get_sample_count()
	if count == 0:
		_stroke = null
		_clear_preview()
		_panel.show_status(GFEditorText.text("scene_placement.no_valid_positions_in_this_stroke_drag_to"))
		return
	_confirming = true
	var report: Dictionary = stroke.commit_stroke(
		get_undo_redo(),
		_stroke_is_current.bind(stroke)
	)
	_confirming = false
	if _stroke != stroke:
		var residuals: PackedStringArray = report["residuals"]
		if not residuals.is_empty():
			if is_instance_valid(_panel):
				_panel.show_placement_failure(report)
			push_error("[GFScenePlacementPlugin][scene_placement_plugin.stroke_rollback_incomplete] The interrupted stroke could not restore these samples: %s." % ", ".join(residuals))
		return
	_last_report = report
	_stroke = null
	_clear_preview()
	var succeeded: bool = report["ok"]
	if not succeeded:
		cancel_placement()
		_panel.show_placement_failure(report)
		return
	_panel.show_status(GFEditorText.text("scene_placement.placed_instances_in_one_undo_step_drag_with") % count)


## 从相机生成射线，表面模式另查询物理命中；只对 READY 且携带有效世界变换的拾取结果绘制代理预览。
## [br]
## @api private
func _update_pointer(camera: Camera3D, position: Vector2) -> void:
	if _stroke != null and _stroke.get_sample_count() >= GFScenePlacementStrokeCommand.MAX_SAMPLES:
		return
	var origin: Vector3 = camera.project_ray_origin(position)
	var direction: Vector3 = camera.project_ray_normal(position)
	var input_data: Dictionary = { "ray_origin": origin, "ray_direction": direction }
	if _options.get("mode") == "surface":
		var world: World3D = camera.get_world_3d()
		var distance: float = 10000.0
		var distance_value: Variant = _options.get("max_distance")
		if distance_value is float:
			distance = distance_value
		_surface_query.from = origin
		_surface_query.to = origin + direction * distance
		_surface_query.collision_mask = _collision_mask
		var space: PhysicsDirectSpaceState3D = world.direct_space_state if world != null else null
		if space != null and space.intersect_ray_into(_surface_query, _surface_result):
			input_data["hit"] = { "position": _surface_result.get_position(), "normal": _surface_result.get_normal(), }
	var state: GFEditorPickOperation.State = _operation.pick(input_data)
	if state != GFEditorPickOperation.State.READY:
		_clear_cursor_preview()
		if _stroke != null:
			_stroke.break_segment()
		_panel.show_status(GFEditorText.text("scene_placement.no_valid_hit_the_plane_must_be_in"))
		return
	var preview: Dictionary = _operation.get_preview()
	var transform_value: Variant = preview.get("world_transform")
	if not transform_value is Transform3D:
		_clear_cursor_preview()
		return
	var world_transform: Transform3D = transform_value
	if _stroke != null:
		var anchor: Vector3 = preview["position"]
		if _stroke.add_sample(anchor, world_transform):
			_draw_preview(camera, world_transform)
			_stroke_previews.append(_preview_instance)
			_preview_instance = RID()
		else:
			_clear_cursor_preview()
		if _stroke.get_sample_count() == GFScenePlacementStrokeCommand.MAX_SAMPLES:
			_panel.show_status(GFEditorText.text("scene_placement.reached_the_limit_of_positions_per_stroke_release") % GFScenePlacementStrokeCommand.MAX_SAMPLES)
		else:
			_panel.show_status(GFEditorText.text("scene_placement.positions_in_this_stroke_release_to_commit_or") % _stroke.get_sample_count())
		return
	_draw_preview(camera, world_transform)
	if _brush_mode:
		_panel.show_status(GFEditorText.text("scene_placement.brush.drag_to_commit"))
		return
	_panel.show_status(GFEditorText.text("scene_placement.click_or_press_enter_to_confirm_press_esc"))


## 拒绝确认栈内的嵌套确认；取消和开始仍可替换当前操作，由提交路径复核身份。
## [br]
## @api private
func _confirm_placement() -> void:
	if (
		_confirming
		or _operation == null
		or not _operation.can_apply()
	):
		return
	_confirming = true
	_apply_placement(_operation)
	_confirming = false


## 成功提交后在每个编辑器选择回调边界复核身份；连续模式只从会话快照开启全新单次操作。
## [br]
## @api private
func _apply_placement(operation: GFScenePlacementOperation) -> void:
	var report: Dictionary = operation.apply()
	if _operation != operation or not is_instance_valid(_panel):
		return
	_last_report = report
	var success_value: Variant = _last_report.get("ok")
	var succeeded: bool = success_value is bool and success_value == true
	if not succeeded:
		cancel_placement()
		_panel.show_placement_failure(_last_report)
		return
	_clear_preview()
	var node_value: Variant = _last_report.get("node")
	if not _can_finish_confirmation(operation, node_value):
		return
	if node_value is Node3D:
		var node: Node3D = node_value
		var selection: EditorSelection = EditorInterface.get_selection()
		selection.clear()
		if not _can_finish_confirmation(operation, node_value):
			return
		selection.add_node(node)
		if not _can_finish_confirmation(operation, node_value):
			return
		EditorInterface.edit_node(node)
		if not _can_finish_confirmation(operation, node_value):
			return
	if _continuous:
		if _begin_operation():
			_panel.show_status(GFEditorText.text("scene_placement.instance_placed_move_the_pointer_or_click_the"))
		return
	cancel_placement()
	_panel.show_status(GFEditorText.text("scene_placement.instance_placed_use_editor_undo_and_redo_to"))


## 旧提交不得影响已替换的操作；原操作的场景、父节点、面板或创建节点失效时停止会话。
## [br]
## @api private
func _can_finish_confirmation(operation: GFScenePlacementOperation, node_value: Variant) -> bool:
	if _operation != operation:
		return false
	if (
		not is_inside_tree()
		or is_queued_for_deletion()
		or not is_instance_valid(_panel)
		or not _panel.is_visible_in_tree()
		or _panel.is_queued_for_deletion()
		or _get_scene_root() != EditorInterface.get_edited_scene_root()
		or not operation.is_destination_valid()
		or not is_instance_valid(node_value)
		or not node_value is Node3D
	):
		cancel_placement()
		return false
	var node: Node3D = node_value
	if node.is_queued_for_deletion() or not node.is_inside_tree():
		cancel_placement()
		return false
	return true


## 使用开始时捕获的来源、目标和选项创建单次操作，不继承上一次命中或 READY 状态。
## [br]
## @api private
func _begin_operation() -> bool:
	var parent: Node3D = null
	if _parent_ref != null:
		var parent_value: Variant = _parent_ref.get_ref()
		if parent_value is Node3D:
			parent = parent_value
	var operation: GFScenePlacementOperation = GFScenePlacementOperation.new()
	var error: Error = operation.configure(
		_source,
		parent,
		_get_scene_root(),
		_options
	)
	if error != OK:
		cancel_placement()
		_last_report = { "ok": false, "error_code": error }
		_panel.show_status(GFEditorText.text("scene_placement.could_not_start_select_a_3d_scene_and"))
		return false
	var context: GFEditorToolContext = GFEditorToolContext.from_plugin(self)
	if not operation.begin(context):
		cancel_placement()
		_panel.show_status(GFEditorText.text("scene_placement.could_not_start_picking"))
		return false
	_operation = operation
	return true


## 按面板声明的代理尺寸懒建线框 RenderingServer 实例；只更新其场景与变换，不实例化源 PackedScene。
## [br]
## @api private
func _draw_preview(camera: Camera3D, transform: Transform3D) -> void:
	if _preview_mesh == null:
		_preview_mesh = ImmediateMesh.new()
		var material: StandardMaterial3D = StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_color = Color(
			0.2,
			0.8,
			1.0
		)
		material.no_depth_test = true
		_preview_mesh.surface_begin(Mesh.PRIMITIVE_LINES, material)
		var bounds: AABB = AABB(
			-_proxy_size * 0.5,
			_proxy_size
		)
		for axis: int in range(3):
			for corner: int in range(8):
				var paired: int = corner ^ (1 << axis)
				if corner < paired:
					_preview_mesh.surface_add_vertex(bounds.get_endpoint(corner))
					_preview_mesh.surface_add_vertex(bounds.get_endpoint(paired))
		_preview_mesh.surface_end()
	if not _preview_instance.is_valid():
		_preview_instance = RenderingServer.instance_create()
		RenderingServer.instance_set_base(
			_preview_instance,
			_preview_mesh.get_rid()
		)
	RenderingServer.instance_set_scenario(
		_preview_instance,
		camera.get_world_3d().scenario
	)
	RenderingServer.instance_set_transform(_preview_instance, transform)


## 释放预览 RenderingServer RID 并清空网格引用；重复清理不会再次释放无效 RID。
## [br]
## @api private
func _clear_preview() -> void:
	_clear_cursor_preview()
	for instance: RID in _stroke_previews:
		RenderingServer.free_rid(instance)
	_stroke_previews.clear()
	_preview_mesh = null


## 只释放当前光标线框，拖动中已经接受的样本仍可见。
## [br]
## @api private
func _clear_cursor_preview() -> void:
	if _preview_instance.is_valid():
		RenderingServer.free_rid(_preview_instance)
	_preview_instance = RID()


## 从编辑场景弱引用中取得仍存活的根节点。
## [br]
## @api private
## [br]
func _get_scene_root() -> Node:
	if _scene_ref != null:
		var value: Variant = _scene_ref.get_ref()
		if value is Node:
			var root: Node = value
			return root
	return null


# --- 信号处理函数 ---

## 取消旧操作并捕获面板参数；连续摆放只复用这份会话快照，不从自动选中的实例推导父节点。
## [br]
## @api private
func _on_placement_requested() -> void:
	if (
		not is_inside_tree()
		or is_queued_for_deletion()
		or not is_instance_valid(_panel)
		or not _panel.is_visible_in_tree()
		or _panel.is_queued_for_deletion()
	):
		return
	cancel_placement()
	var scene_root: Node = EditorInterface.get_edited_scene_root()
	_scene_ref = weakref(scene_root) if is_instance_valid(scene_root) else null
	_source = _panel.get_source_scene()
	var parent: Node3D = _panel.get_parent_node()
	_parent_ref = weakref(parent) if is_instance_valid(parent) else null
	_options = _panel.get_options()
	_continuous = _panel.is_continuous_placement_enabled()
	_brush_mode = _panel.is_brush_enabled()
	_collision_mask = _panel.get_collision_mask()
	_proxy_size = _panel.get_proxy_size()
	if not _begin_operation():
		return
	_last_report.clear()
	if _brush_mode:
		_panel.show_status(GFEditorText.text("scene_placement.brush.drag_to_commit_or_cancel"))
	else:
		_panel.show_status(GFEditorText.text("scene_placement.move_the_pointer_in_the_3d_viewport_to"))


## 只有编辑器恰好选择一个 Node3D 时更新父节点，否则保留选择并提示用户。
## [br]
## @api private
func _on_parent_pick_requested() -> void:
	var selected: Array[Node] = EditorInterface.get_selection().get_selected_nodes()
	if selected.size() == 1 and selected[0] is Node3D:
		var parent: Node3D = selected[0]
		_panel.set_parent_node(parent)
	else:
		_panel.show_status(GFEditorText.text("scene_placement.select_a_single_node3d_in_the_scene_tree"))


## 切换场景时取消当前操作并清除面板父节点，要求用户在新场景重新选择。
## [br]
## @api private
func _on_scene_changed(_scene_root: Node) -> void:
	cancel_placement()
	if is_instance_valid(_panel):
		_panel.set_parent_node(null)
		_panel.show_status(GFEditorText.text("scene_placement.the_scene_changed_select_a_parent_node3d_again"))


## 侧栏被隐藏时取消摆放，释放不再可见的工具预览。
## [br]
## @api private
func _on_visibility_changed() -> void:
	if is_instance_valid(_panel) and not _panel.is_visible_in_tree():
		cancel_placement()


## 窗口外松开左键可能不会被视口收到，失焦时丢弃未提交的笔画。
## [br]
## @api private
func _on_window_focus_exited() -> void:
	if _stroke != null:
		cancel_placement()


## 先取消摆放，再通过存活的编辑器基座向启动器排队请求关闭插件。
## [br]
## @api private
func _on_close_requested() -> void:
	cancel_placement()
	if _editor_base_ref == null:
		return
	var value: Variant = _editor_base_ref.get_ref()
	if value is Control:
		var editor_base: Control = value
		GFScenePlacementLauncher.request_plugin_close(editor_base)
