extends GutTest


# --- 常量 ---

const _PAN_ACTION: StringName = &"gf_test_spatial_canvas_pan"
const _SELECTION_ACTION: StringName = &"gf_test_spatial_canvas_selection"
const _CANCEL_ACTION: StringName = &"gf_test_spatial_canvas_cancel"
const _TEST_ACTIONS: Array[StringName] = [
	_PAN_ACTION,
	_SELECTION_ACTION,
	_CANCEL_ACTION,
]


# --- 测试方法 ---

func after_each() -> void:
	for action_id: StringName in _TEST_ACTIONS:
		if InputMap.has_action(action_id):
			InputMap.erase_action(action_id)


func test_dense_overlap_keeps_top_ids_on_both_sides_of_index_threshold() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var bounds: Rect2 = Rect2(
		-1,
		-1,
		2,
		2
	)
	var expected: PackedStringArray = PackedStringArray()
	for slot: int in 128:
		var key: String = "tile%03d" % (127 - slot)
		assert_true(
			canvas.upsert_item(
				StringName(key),
				bounds
			)
		)
		var _inserted: bool = expected.append(key)
		if slot not in [
			62,
			63,
			127,
		]:
			continue
		expected.sort()
		for budget: int in [16, 128]:
			assert_true(canvas.configure_budgets({ "max_query_candidates": budget }))
			var top: PackedStringArray = expected.slice(
				0,
				mini(
					expected.size(),
					budget
				)
			)
			assert_eq(
				canvas.query_items_at(Vector2.ZERO),
				top
			)
			assert_eq(
				canvas.query_items_in_rect(bounds, true),
				top
			)
			assert_eq(
				canvas.query_items_at(
					Vector2(2, 0),
					1.0
				),
				top
			)


func test_view_coordinates_round_trip_and_content_root_follow_view() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.set_view(
			Vector2(100.0, 50.0),
			2.0
		),
		"有限视图应配置成功。"
	)

	var canvas_position: Vector2 = canvas.world_to_canvas(Vector2(120.0, 60.0))
	var restored_world: Vector2 = canvas.canvas_to_world(canvas_position)
	var content_root: Node2D = canvas.get_content_root()

	assert_almost_eq(
		canvas_position.x,
		440.0,
		0.001,
		"世界 X 应映射到画布中心右侧。"
	)
	assert_almost_eq(
		canvas_position.y,
		320.0,
		0.001,
		"世界 Y 应映射到画布中心下方。"
	)
	assert_almost_eq(
		restored_world.x,
		120.0,
		0.001,
		"坐标往返不应漂移 X。"
	)
	assert_almost_eq(
		restored_world.y,
		60.0,
		0.001,
		"坐标往返不应漂移 Y。"
	)
	assert_eq(
		content_root.scale,
		Vector2(2.0, 2.0),
		"内容根应使用画布缩放。"
	)
	assert_eq(
		content_root.position,
		Vector2(200.0, 200.0),
		"内容根应使用画布视图平移。"
	)


func test_focal_zoom_keeps_world_position_under_focus() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.set_view(
			Vector2(50.0, 25.0),
			1.0
		)
	)
	var focus: Vector2 = Vector2(700.0, 500.0)
	var before: Vector2 = canvas.canvas_to_world(focus)

	assert_true(
		canvas.zoom_at(focus, 2.0),
		"合法缩放因子应被接受。"
	)
	var after: Vector2 = canvas.canvas_to_world(focus)

	assert_almost_eq(
		after.x,
		before.x,
		0.001,
		"焦点缩放不得改变焦点下的世界 X。"
	)
	assert_almost_eq(
		after.y,
		before.y,
		0.001,
		"焦点缩放不得改变焦点下的世界 Y。"
	)
	assert_almost_eq(
		canvas.get_zoom(),
		2.0,
		0.001,
		"缩放值应更新。"
	)


func test_view_bounds_clamp_center_and_center_small_world() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(40.0, 40.0))
	assert_true(
		canvas.set_world_bounds(
			Rect2(
				Vector2.ZERO,
				Vector2(100.0, 100.0)
			),
			true
		)
	)
	assert_true(
		canvas.set_view(
			Vector2(-100.0, -100.0),
			1.0
		)
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(20.0, 20.0),
		"中心应为可见半尺寸保留边界。"
	)

	assert_true(
		canvas.set_view(
			Vector2(500.0, 500.0),
			1.0
		)
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(80.0, 80.0),
		"中心应在另一侧边界内。"
	)

	var resize_snapshots: Array[Dictionary] = []
	var _view_changed_connected: Error = (
		canvas.view_changed.connect(
			func(snapshot: Dictionary) -> void:
				resize_snapshots.append(snapshot),
		) as Error
	)
	canvas.size = Vector2(200.0, 200.0)
	assert_eq(
		canvas.get_world_center(),
		Vector2(50.0, 50.0),
		"视口大于世界时应固定在世界中心。"
	)
	assert_eq(
		resize_snapshots.size(),
		1,
		"尺寸变化必须发布新的可见世界矩形。"
	)
	var visible_rect_value: Variant = GFVariantData.get_option_value(
		resize_snapshots[0],
		"visible_world_rect",
		Rect2()
	)
	var visible_rect: Rect2 = visible_rect_value if visible_rect_value is Rect2 else Rect2()
	assert_eq(
		visible_rect,
		Rect2(
			Vector2(-50.0, -50.0),
			Vector2(200.0, 200.0)
		)
	)


func test_non_finite_view_and_grid_changes_are_transactional() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.set_view(
			Vector2(10.0, 20.0),
			2.0
		)
	)
	assert_true(
		canvas.configure_grid(
			Vector2(5.0, 6.0),
			Vector2(8.0, 12.0)
		)
	)
	var original_center: Vector2 = canvas.get_world_center()
	var original_zoom: float = canvas.get_zoom()

	assert_false(
		canvas.set_view(
			Vector2(NAN, 0.0),
			3.0
		),
		"非有限中心必须拒绝。"
	)
	assert_false(
		canvas.set_view(Vector2.ZERO, INF),
		"非有限缩放必须拒绝。"
	)
	assert_false(
		canvas.configure_grid(
			Vector2.ZERO,
			Vector2(0.0, 10.0)
		),
		"零网格尺寸必须拒绝。"
	)
	assert_false(
		canvas.configure_grid(
			Vector2(INF, 0.0),
			Vector2.ONE
		),
		"非有限网格原点必须拒绝。"
	)
	var overflowing_rect: Rect2 = Rect2(
		Vector2(2.0e38, 2.0e38),
		Vector2(2.0e38, 2.0e38)
	)
	assert_false(
		canvas.set_world_bounds(overflowing_rect),
		"终点溢出的世界边界必须拒绝。"
	)
	assert_false(
		canvas.upsert_item(&"overflowing", overflowing_rect),
		"终点溢出的条目边界必须拒绝。"
	)
	assert_eq(
		canvas.begin_placement(&"overflowing", overflowing_rect),
		0,
		"终点溢出的 footprint 必须拒绝。"
	)

	assert_eq(
		canvas.get_world_center(),
		original_center,
		"拒绝后中心不得变化。"
	)
	assert_almost_eq(
		canvas.get_zoom(),
		original_zoom,
		0.001,
		"拒绝后缩放不得变化。"
	)
	assert_eq(
		canvas.get_grid_origin(),
		Vector2(5.0, 6.0),
		"拒绝后网格原点不得变化。"
	)
	assert_eq(
		canvas.get_grid_size(),
		Vector2(8.0, 12.0),
		"拒绝后网格尺寸不得变化。"
	)


func test_finite_inputs_with_non_finite_derived_geometry_fail_closed() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var original_center: Vector2 = canvas.get_world_center()
	var content_root: Node2D = canvas.get_content_root()

	assert_false(
		canvas.set_view(
			Vector2(2.0e38, 0.0),
			2.0
		),
		"有限中心与缩放产生非有限内容变换时必须原子拒绝。"
	)
	assert_eq(
		canvas.get_world_center(),
		original_center
	)
	assert_true(
		not is_inf(content_root.position.x)
		and not is_nan(content_root.position.x)
		and not is_inf(content_root.position.y)
		and not is_nan(content_root.position.y)
	)

	assert_true(canvas.set_view(Vector2.ZERO, 2.0))
	assert_eq(
		canvas.world_to_canvas(Vector2(2.0e38, 0.0)),
		Vector2.ZERO,
		"世界到画布转换的派生结果溢出时必须返回稳定哨兵。"
	)
	assert_true(canvas.set_view(Vector2.ZERO, 0.05))
	assert_eq(
		canvas.canvas_to_world(Vector2(2.0e38, 0.0)),
		Vector2.ZERO,
		"画布到世界转换的派生结果溢出时必须返回稳定哨兵。"
	)

	assert_true(
		canvas.configure_grid(
			Vector2.ZERO,
			Vector2.ONE,
			{ "rotation_step_radians": 1.0e-308 }
		)
	)
	assert_eq(
		canvas.snap_rotation(1.0e308),
		0.0,
		"旋转步长除法溢出时不得返回 NaN。"
	)

	assert_gt(
		canvas.begin_placement(
			&"marker",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{ "initial_world_position": Vector2(10.0, 10.0) }
		),
		0
	)
	var preview_before_invalid_input: Dictionary = canvas.get_placement_snapshot()
	var invalid_motion: InputEventMouseMotion = InputEventMouseMotion.new()
	invalid_motion.position = Vector2(2.0e38, 0.0)
	assert_eq(
		canvas.handle_input_event(invalid_motion),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"无法转换的局部移动不得被当作世界原点。"
	)
	var invalid_release: InputEventMouseButton = InputEventMouseButton.new()
	invalid_release.button_index = MOUSE_BUTTON_LEFT
	invalid_release.pressed = false
	invalid_release.position = Vector2(2.0e38, 0.0)
	assert_eq(
		canvas.handle_input_event(invalid_release),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"无法转换的左键释放不得提交放置。"
	)
	assert_eq(
		canvas.get_placement_snapshot(),
		preview_before_invalid_input,
		"非法输入后活动预览必须保持不变。"
	)
	assert_true(canvas.has_active_placement())
	assert_true(
		GFVariantData.get_option_bool(
			canvas.cancel_placement(),
			"ok"
		)
	)

	var large_rotated_footprint: Rect2 = Rect2(
		Vector2(2.5e38, 2.5e38),
		Vector2(1.0e37, 1.0e37)
	)
	assert_eq(
		canvas.begin_placement(
			&"large",
			large_rotated_footprint,
			{ "initial_rotation_radians": PI / 4.0 }
		),
		0,
		"旋转后的 footprint AABB 溢出时不得创建放置会话。"
	)
	assert_false(canvas.has_active_placement())


func test_grid_conversion_uses_floor_for_negative_coordinates_and_stable_snapping() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.configure_grid(
			Vector2.ZERO,
			Vector2(10.0, 10.0),
			{ "rotation_step_radians": PI / 2.0 }
		)
	)

	assert_eq(
		canvas.world_to_cell(Vector2(-0.1, -10.1)),
		Vector2i(-1, -2),
		"负坐标必须使用 floor 语义。"
	)
	assert_eq(
		canvas.cell_to_world(Vector2i(-1, -2)),
		Vector2(-10.0, -20.0)
	)
	assert_eq(
		canvas.cell_to_world(
			Vector2i(-1, -2),
			true
		),
		Vector2(-5.0, -15.0),
		"调用方应能取得格子中心。"
	)
	assert_eq(
		canvas.snap_world_position(Vector2(-6.0, 14.0)),
		Vector2(-10.0, 10.0)
	)
	assert_almost_eq(
		canvas.snap_rotation(PI * 0.6),
		PI / 2.0,
		0.001,
		"旋转应按显式步长吸附。"
	)


func test_item_queries_use_priority_stable_ids_and_exact_hit_hook() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.upsert_item(
			&"alpha",
			Rect2(
				Vector2.ZERO,
				Vector2(20.0, 20.0)
			)
		)
	)
	assert_true(
		canvas.upsert_item(
			&"beta",
			Rect2(
				Vector2.ZERO,
				Vector2(20.0, 20.0)
			),
			{ "selection_priority": 20 }
		)
	)
	assert_true(
		canvas.upsert_item(
			&"blocked",
			Rect2(
				Vector2.ZERO,
				Vector2(20.0, 20.0)
			),
			{
				"selection_priority": 100,
				"exact_hit": func(
					_item_id: StringName,
					_point: Vector2,
					_bounds: Rect2
				) -> bool:
					return false,
			}
		)
	)

	assert_eq(
		canvas.query_items_at(Vector2(5.0, 5.0)),
		PackedStringArray(["beta", "alpha"]),
		"精确命中应过滤候选，剩余项按优先级和稳定 ID 排序。"
	)


func test_pick_radius_keeps_decimal_edge_hit_when_a_distant_item_triggers_rebuild() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var target: Rect2 = Rect2(
		Vector2(0.1, -0.1),
		Vector2(0.2, 0.2)
	)
	var pointer: Vector2 = Vector2(5, 0)
	assert_true(canvas.upsert_item(&"target", target))
	for id: int in range(1, 63):
		var far: Rect2 = Rect2(
			Vector2(
				-10 - id * 2,
				-0.1
			),
			target.size
		)
		assert_true(
			canvas.upsert_item(
				StringName(str(id)),
				far
			)
		)

	var expected: PackedStringArray = PackedStringArray(["target"])
	assert_eq(
		canvas.query_items_at(pointer, 4.7),
		expected
	)
	var last: Rect2 = Rect2(
		Vector2(-200, -0.1),
		target.size
	)
	assert_true(canvas.upsert_item(&"last", last))
	assert_eq(
		canvas.query_items_at(pointer, 4.7),
		expected
	)


func test_pick_radius_filters_nearby_handles_at_the_original_world_point() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var pointer: Vector2 = Vector2(103.0, 100.0)
	var calls: Array[StringName] = []
	var hit_test: Callable = func(
		item_id: StringName,
		point: Vector2,
		bounds: Rect2
	) -> bool:
		calls.append(item_id)
		assert_eq(point, pointer)
		assert_eq(
			bounds.size,
			Vector2(2.0, 2.0)
		)
		return point.distance_squared_to(bounds.get_center()) <= 36.0
	var a_bounds: Rect2 = Rect2(
		Vector2(99.0, 99.0),
		Vector2(2.0, 2.0)
	)
	var b_bounds: Rect2 = Rect2(
		Vector2(105.0, 105.0),
		a_bounds.size
	)
	var options: Dictionary = { "exact_hit": hit_test }
	assert_true(
		canvas.upsert_item(
			&"B",
			b_bounds,
			options
		)
	)
	assert_true(
		canvas.upsert_item(
			&"A",
			a_bounds,
			options
		)
	)

	assert_true(canvas.query_items_at(pointer).is_empty())
	assert_true(canvas.query_items_at(pointer, 0.0).is_empty())
	var window: Rect2 = Rect2(
		pointer - Vector2(6.0, 6.0),
		Vector2(12.0, 12.0)
	)
	assert_eq(
		canvas.query_items_in_rect(window),
		PackedStringArray(["A", "B"])
	)
	assert_true(calls.is_empty())
	assert_eq(
		canvas.query_items_at(pointer, 6.0),
		PackedStringArray(["A"])
	)
	assert_eq(
		calls,
		[&"A", &"B"]
	)

	assert_true(canvas.set_view(pointer, 2.0))
	var canvas_point: Vector2 = canvas.world_to_canvas(pointer)
	assert_true(canvas.select_point(canvas_point).is_empty())
	assert_eq(
		canvas.select_point(
			canvas_point,
			GFSpatialCanvas2D.SelectionMode.REPLACE,
			6.0 / canvas.get_zoom()
		),
		PackedStringArray(["A"])
	)
	calls.clear()
	assert_true(canvas.select_rect(Rect2(canvas_point, Vector2.ONE)).is_empty())
	assert_true(calls.is_empty())


func test_pick_radius_applies_selectability_priority_and_budget_before_exact_hit() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var bounds: Rect2 = Rect2(
		Vector2(4.0, -1.0),
		Vector2(2.0, 2.0)
	)
	# 跨过自动索引阈值；远处叶子不能占用拾取预算。
	for slot: int in 64:
		var far_bounds: Rect2 = Rect2(
			Vector2(
				100.0 + slot * 10.0,
				0.0
			),
			Vector2(4.0, 4.0)
		)
		assert_true(
			canvas.upsert_item(
				StringName(str(slot)),
				far_bounds
			)
		)
	var canvas_point: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	var visible_items: Array[StringName] = []
	assert_true(canvas.configure_budgets({ "max_query_candidates": 1 }))
	assert_true(canvas.upsert_item(&"b", bounds))
	assert_true(
		canvas.upsert_item(
			&"a",
			bounds,
			{
				"exact_hit": func(
					item_id: StringName,
					_point: Vector2,
					_bounds: Rect2
				) -> bool:
					return visible_items.has(item_id),
			}
		)
	)
	assert_true(
		canvas.upsert_item(
			&"locked",
			bounds,
			{ "selectable": false, "selection_priority": 10 }
		)
	)
	assert_eq(
		canvas.query_items_at(Vector2.ZERO, 4.0),
		PackedStringArray(["locked"])
	)
	assert_true(
		canvas.select_point(
			canvas_point,
			GFSpatialCanvas2D.SelectionMode.REPLACE,
			4.0
		).is_empty()
	)
	var snapshot: Dictionary = canvas.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_query_candidate_count"),
		2
	)
	assert_true(GFVariantData.get_option_bool(snapshot, "last_query_truncated"))
	visible_items.append(&"a")
	assert_eq(
		canvas.select_point(
			canvas_point,
			GFSpatialCanvas2D.SelectionMode.REPLACE,
			4.0
		),
		PackedStringArray(["a"])
	)
	assert_true(
		canvas.select_point(
			canvas_point,
			GFSpatialCanvas2D.SelectionMode.TOGGLE,
			4.0
		).is_empty()
	)


func test_invalid_pick_radius_preserves_selection_and_query_diagnostics() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var canvas_point: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	assert_true(
		canvas.upsert_item(
			&"selected",
			Rect2(Vector2.ONE, Vector2.ONE)
		)
	)
	assert_true(
		canvas.upsert_item(
			&"other",
			Rect2(Vector2.ZERO, Vector2.ONE)
		)
	)
	var selected: PackedStringArray = canvas.set_selection(PackedStringArray(["selected"]))
	assert_eq(
		canvas.query_items_at(Vector2.ZERO),
		PackedStringArray(["other"])
	)
	var before: Dictionary = canvas.get_debug_snapshot()
	watch_signals(canvas)
	for invalid_radius: float in [
		-1.0,
		NAN,
		INF,
		-INF,
	]:
		assert_true(canvas.query_items_at(Vector2.ZERO, invalid_radius).is_empty())
		assert_eq(
			canvas.select_point(
				canvas_point,
				GFSpatialCanvas2D.SelectionMode.REPLACE,
				invalid_radius
			),
			selected
		)
	assert_eq(
		canvas.get_debug_snapshot(),
		before
	)
	assert_signal_not_emitted(canvas, "selection_changed")


func test_radius_callbacks_reject_reentry_and_expired_owners() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var owner_node: Node = Node.new()
	add_child(owner_node)
	var bounds: Rect2 = Rect2(
		Vector2(2.0, 0.0),
		Vector2.ONE
	)
	assert_true(
		canvas.upsert_item(
			&"owner",
			bounds,
			{ "exact_hit": owner_node.is_inside_tree.unbind(3) }
		)
	)
	assert_true(
		canvas.upsert_item(
			&"reentrant",
			bounds,
			{
				"exact_hit": func(
					item_id: StringName,
					point: Vector2,
					_bounds: Rect2
				) -> bool:
					assert_true(canvas.query_items_at(point, 2.0).is_empty())
					assert_false(canvas.remove_item(item_id))
					return true,
			}
		)
	)
	assert_eq(
		canvas.query_items_at(Vector2.ZERO, 2.0),
		PackedStringArray(["owner", "reentrant"])
	)
	owner_node.free()
	assert_eq(
		canvas.query_items_at(Vector2.ZERO, 2.0),
		PackedStringArray(["reentrant"])
	)


func test_point_and_containment_queries_include_shared_rect_boundaries() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var bounds: Rect2 = Rect2(
		Vector2(10.0, 20.0),
		Vector2(30.0, 40.0)
	)
	assert_true(canvas.upsert_item(&"boundary", bounds))

	assert_eq(
		canvas.query_items_at(bounds.position),
		PackedStringArray(["boundary"]),
		"点查询应包含条目左上边界。"
	)
	assert_eq(
		canvas.query_items_at(bounds.end),
		PackedStringArray(["boundary"]),
		"点查询应与底层空间索引一致地包含条目右下边界。"
	)
	assert_eq(
		canvas.query_items_in_rect(bounds, true),
		PackedStringArray(["boundary"]),
		"完全相同的查询矩形应视为完全包含。"
	)


func test_select_point_skips_unselectable_occluders_and_rejects_non_finite_input() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(100.0, 100.0))
	assert_true(canvas.set_view(Vector2.ZERO, 1.0))
	assert_true(
		canvas.upsert_item(
			&"locked",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			),
			{ "selectable": false, "selection_priority": 100 }
		)
	)
	assert_true(
		canvas.upsert_item(
			&"selectable",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			),
			{ "selection_priority": 1 }
		)
	)

	assert_eq(
		canvas.select_point(Vector2(50.0, 50.0)),
		PackedStringArray(["selectable"]),
		"不可选高优先级条目不得遮挡下层可选条目。"
	)
	assert_eq(
		canvas.select_point(Vector2(NAN, 0.0)),
		PackedStringArray(["selectable"]),
		"非法画布坐标不得回退到世界原点并改写选择。"
	)


func test_item_and_query_budgets_fail_closed() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.configure_budgets(
			{
				"max_items": 2,
				"max_selection": 2,
				"max_query_candidates": 1,
				"max_grid_lines": 8,
			}
		)
	)
	assert_true(
		canvas.upsert_item(
			&"a",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{ "selection_priority": 1 }
		)
	)
	assert_true(
		canvas.upsert_item(
			&"b",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{ "selection_priority": 100 }
		)
	)
	assert_false(
		canvas.upsert_item(
			&"c",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		"容量耗尽后不得插入。"
	)

	var matches: PackedStringArray = canvas.query_items_at(Vector2(0.5, 0.5))
	var snapshot: Dictionary = canvas.get_debug_snapshot()
	assert_eq(
		matches,
		PackedStringArray(["b"]),
		"查询窗口必须保留全局最高优先级候选。"
	)
	assert_true(
		GFVariantData.get_option_bool(snapshot, "last_query_truncated"),
		"诊断应明确记录查询截断。"
	)
	assert_false(
		canvas.configure_budgets({ "max_items": GFSpatialCanvas2D.ABSOLUTE_MAX_ITEMS + 1 }),
		"公开预算不得突破绝对上限。"
	)

	var selection_canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(selection_canvas.configure_budgets({ "max_query_candidates": 1 }))
	assert_true(
		selection_canvas.upsert_item(
			&"a_locked",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{ "selectable": false, "selection_priority": 100 }
		)
	)
	assert_true(
		selection_canvas.upsert_item(
			&"z_selectable",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{ "selection_priority": 1 }
		)
	)
	assert_eq(
		selection_canvas.select_point(selection_canvas.world_to_canvas(Vector2(0.5, 0.5))),
		PackedStringArray(["z_selectable"]),
		"不可选候选不得占用点选查询窗口。"
	)


func test_query_top_k_is_global_and_stable_for_multiple_candidates() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(canvas.configure_budgets({ "max_query_candidates": 3 }))
	var priorities: Dictionary = {
		&"a_low": 0,
		&"b_tie": 20,
		&"c_tie": 20,
		&"m_mid": 10,
		&"z_high": 30,
	}
	for item_id: StringName in [
		&"a_low",
		&"b_tie",
		&"c_tie",
		&"m_mid",
		&"z_high",
	]:
		assert_true(
			canvas.upsert_item(
				item_id,
				Rect2(Vector2.ZERO, Vector2.ONE),
				{ "selection_priority": GFVariantData.get_option_int(priorities, item_id) }
			)
		)

	assert_eq(
		canvas.query_items_at(Vector2(0.5, 0.5)),
		PackedStringArray(
			[
				"z_high",
				"b_tie",
				"c_tie",
			]
		),
		"多元素 top-K 必须覆盖替换、下沉和同优先级稳定 ID 排序。"
	)
	var snapshot: Dictionary = canvas.get_debug_snapshot()
	assert_eq(
		GFVariantData.get_option_int(snapshot, "last_query_candidate_count"),
		5
	)
	assert_true(GFVariantData.get_option_bool(snapshot, "last_query_truncated"))


func test_selection_budget_is_stable_before_truncation() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(canvas.configure_budgets({ "max_selection": 2 }))
	for item_id: StringName in [
		&"a",
		&"m",
		&"z",
	]:
		assert_true(
			canvas.upsert_item(
				item_id,
				Rect2(Vector2.ZERO, Vector2.ONE)
			)
		)

	assert_eq(
		canvas.set_selection(
			PackedStringArray(
				[
					"z",
					"m",
					"a",
				]
			)
		),
		PackedStringArray(["a", "m"]),
		"选择应先按稳定 ID 排序，再应用实例预算。"
	)


func test_subtract_and_toggle_process_all_candidates_before_capacity_limit() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(canvas.configure_budgets({ "max_selection": 1 }))
	for item_id: StringName in [&"a", &"z"]:
		assert_true(
			canvas.upsert_item(
				item_id,
				Rect2(Vector2.ZERO, Vector2.ONE)
			)
		)

	assert_eq(
		canvas.set_selection(PackedStringArray(["z"])),
		PackedStringArray(["z"])
	)
	assert_eq(
		canvas.set_selection(
			PackedStringArray(["a", "z"]),
			GFSpatialCanvas2D.SelectionMode.SUBTRACT
		),
		PackedStringArray(),
		"SUBTRACT 必须处理容量窗口外的已选 ID。"
	)

	assert_eq(
		canvas.set_selection(PackedStringArray(["z"])),
		PackedStringArray(["z"])
	)
	assert_eq(
		canvas.set_selection(
			PackedStringArray(["a", "z"]),
			GFSpatialCanvas2D.SelectionMode.TOGGLE
		),
		PackedStringArray(["a"]),
		"TOGGLE 应先移除全部命中，再按稳定顺序应用受容量限制的新增项。"
	)


func test_option_dictionaries_reject_unknown_or_mistyped_values_transactionally() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_false(
		canvas.configure_grid(
			Vector2.ZERO,
			Vector2.ONE,
			{ "visible": "true" }
		),
		"bool 选项不得接受字符串。"
	)
	assert_false(
		canvas.configure_budgets({ "max_items": 2.0 }),
		"整数预算不得静默接受 float。"
	)
	assert_false(
		canvas.upsert_item(
			&"invalid",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{ "unknown": true }
		),
		"未知条目选项必须拒绝。"
	)
	assert_eq(
		canvas.begin_placement(
			&"invalid",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{ "snap_to_grid": 1 }
		),
		0,
		"放置 bool 选项不得接受整数。"
	)
	assert_eq(
		canvas.get_grid_size(),
		Vector2.ONE
	)
	assert_true(canvas.get_item(&"invalid").is_empty())
	assert_false(canvas.has_active_placement())


func test_selection_modes_rect_selection_and_item_removal_are_consistent() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(100.0, 100.0))
	assert_true(
		canvas.set_view(
			Vector2(50.0, 50.0),
			1.0
		)
	)
	assert_true(
		canvas.upsert_item(
			&"a",
			Rect2(
				Vector2(10.0, 10.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	assert_true(
		canvas.upsert_item(
			&"b",
			Rect2(
				Vector2(30.0, 10.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	assert_true(
		canvas.upsert_item(
			&"locked",
			Rect2(
				Vector2(50.0, 10.0),
				Vector2(10.0, 10.0)
			),
			{ "selectable": false }
		)
	)

	assert_eq(
		canvas.set_selection(
			PackedStringArray(["a"]),
			GFSpatialCanvas2D.SelectionMode.REPLACE
		),
		PackedStringArray(["a"])
	)
	assert_eq(
		canvas.set_selection(
			PackedStringArray(["b"]),
			GFSpatialCanvas2D.SelectionMode.ADD
		),
		PackedStringArray(["a", "b"])
	)
	assert_eq(
		canvas.set_selection(
			PackedStringArray(["a"]),
			GFSpatialCanvas2D.SelectionMode.TOGGLE
		),
		PackedStringArray(["b"])
	)
	assert_eq(
		canvas.set_selection(
			PackedStringArray(["b"]),
			GFSpatialCanvas2D.SelectionMode.SUBTRACT
		),
		PackedStringArray()
	)

	var selected: PackedStringArray = canvas.select_rect(
		Rect2(
			Vector2(5.0, 5.0),
			Vector2(60.0, 20.0)
		),
		GFSpatialCanvas2D.SelectionMode.REPLACE
	)
	assert_eq(
		selected,
		PackedStringArray(["a", "b"]),
		"框选不得加入不可选项。"
	)
	assert_true(canvas.remove_item(&"a"))
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["b"]),
		"移除条目必须同步清理选择。"
	)


func test_selected_item_outlines_visibility_can_be_configured_before_tree_entry() -> void:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	var _autofree_canvas: Variant = autofree(canvas)
	assert_true(canvas.are_selected_item_outlines_visible())
	canvas.set_selected_item_outlines_visible(false)
	canvas.set_selected_item_outlines_visible(false)
	assert_false(canvas.are_selected_item_outlines_visible())
	add_child(canvas)
	assert_false(
		canvas.are_selected_item_outlines_visible(),
		"入树前关闭的条目轮廓不应被运行时节点初始化重置。"
	)
	canvas.set_selected_item_outlines_visible(true)
	assert_true(canvas.are_selected_item_outlines_visible())


func test_selected_item_outlines_visibility_preserves_selection_signals_and_drag_capture() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(100.0, 100.0))
	assert_true(
		canvas.set_view(
			Vector2(50.0, 50.0),
			1.0
		)
	)
	assert_true(
		canvas.upsert_item(
			&"a",
			Rect2(
				10.0,
				10.0,
				10.0,
				10.0
			)
		)
	)
	assert_true(
		canvas.upsert_item(
			&"b",
			Rect2(
				50.0,
				10.0,
				10.0,
				10.0
			)
		)
	)
	var emitted: Array[PackedStringArray] = []
	var _selection_connected: int = canvas.selection_changed.connect(
		func(ids: PackedStringArray) -> void:
			emitted.append(ids)
	)
	assert_eq(
		canvas.select_point(Vector2(15.0, 15.0)),
		PackedStringArray(["a"])
	)
	canvas.set_selected_item_outlines_visible(false)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["a"]),
		"关闭轮廓应保留当前选择。"
	)
	assert_eq(
		emitted.size(),
		1,
		"显示开关不得发出选择变化信号。"
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				Vector2(55.0, 15.0),
				true
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				Vector2(55.0, 15.0),
				false
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["b"]),
		"关闭条目轮廓后仍应正常点选。"
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				Vector2(5.0, 5.0),
				true
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = Vector2(75.0, 30.0)
	assert_eq(
		canvas.handle_input_event(motion),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	canvas.set_selected_item_outlines_visible(true)
	canvas.set_selected_item_outlines_visible(false)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		),
		"拖拽期间切换条目轮廓不得释放输入捕获。"
	)
	assert_eq(
		emitted.size(),
		2,
		"显示开关不得提前提交框选。"
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				motion.position,
				false
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["a", "b"])
	)
	assert_eq(
		emitted,
		[
			PackedStringArray(["a"]),
			PackedStringArray(["b"]),
			PackedStringArray(["a", "b"]),
		],
		"点选和框选仍应各发出一次实际选择变化。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	canvas.set_selected_item_outlines_visible(true)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["a", "b"])
	)
	assert_eq(
		emitted.size(),
		3,
		"恢复条目轮廓不得重复发布现有选择。"
	)


func test_selection_results_and_signals_are_copy_isolated() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.upsert_item(
			&"a",
			Rect2(Vector2.ZERO, Vector2.ONE)
		)
	)
	var emitted: Array[PackedStringArray] = []
	var _selection_changed_connected: Error = (
		canvas.selection_changed.connect(
			func(ids: PackedStringArray) -> void:
				emitted.append(ids)
				var _mutated_added: bool = ids.append("mutated"),
		) as Error
	)
	var selected: PackedStringArray = canvas.set_selection(
		PackedStringArray(["a"]),
		GFSpatialCanvas2D.SelectionMode.REPLACE
	)
	var _outside_added: bool = selected.append("outside")

	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["a"]),
		"返回值和信号都不得泄露内部选择数组。"
	)
	assert_eq(
		emitted.size(),
		1,
		"实际变化应只发出一次信号。"
	)


func test_placement_snaps_validates_and_emits_history_only_after_success() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.configure_grid(
			Vector2.ZERO,
			Vector2(10.0, 10.0),
			{ "rotation_step_radians": PI / 2.0 }
		)
	)
	var history_operations: Array[Dictionary] = []
	canvas.set_history_hook(
		func(operation: Dictionary) -> bool:
			history_operations.append(operation)
			return true
	)
	canvas.set_placement_validator(
		func(_preview: Dictionary) -> Dictionary:
			return { "ok": false, "reason": &"occupied" }
	)

	var session_id: int = canvas.begin_placement(
		&"tower",
		Rect2(
			Vector2(-5.0, -5.0),
			Vector2(10.0, 10.0)
		),
		{
			"initial_world_position": Vector2(6.0, 14.0),
			"initial_rotation_radians": 1.4,
			"snap_to_grid": true,
			"snap_rotation": true,
		}
	)
	var preview: Dictionary = canvas.get_placement_snapshot()
	assert_gt(
		session_id,
		0,
		"有效放置应创建会话。"
	)
	assert_eq(
		GFVariantData.get_option_vector2(preview, "world_position"),
		Vector2(10.0, 10.0)
	)
	assert_almost_eq(
		GFVariantData.get_option_float(preview, "rotation_radians"),
		PI / 2.0,
		0.001
	)

	var denied: Dictionary = canvas.commit_placement()
	assert_false(
		GFVariantData.get_option_bool(denied, "ok"),
		"项目校验拒绝时不得提交。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(denied, "reason"),
		&"occupied"
	)
	assert_true(
		canvas.has_active_placement(),
		"拒绝后应保留预览供项目修正。"
	)
	assert_true(
		history_operations.is_empty(),
		"失败提交不得触发历史 Hook。"
	)

	canvas.set_placement_validator(
		func(_candidate: Dictionary) -> bool:
			return true
	)
	var committed: Dictionary = canvas.commit_placement()
	assert_true(
		GFVariantData.get_option_bool(committed, "ok"),
		"校验通过后应冻结通用操作记录。"
	)
	assert_false(
		canvas.has_active_placement(),
		"成功后应结束会话。"
	)
	assert_eq(
		history_operations.size(),
		1,
		"成功提交只触发一次历史 Hook。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			history_operations[0],
			"type_id"
		),
		&"tower",
		"历史记录应包含稳定类型 ID。"
	)


func test_placement_history_rejection_and_callback_reentrancy_fail_closed() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var nested_results: Array[Dictionary] = []
	canvas.set_placement_validator(
		func(_preview: Dictionary) -> bool:
			nested_results.append(canvas.commit_placement())
			canvas.set_history_hook(Callable())
			return true
	)
	canvas.set_history_hook(
		func(_operation: Dictionary) -> bool:
			return false
	)
	assert_gt(
		canvas.begin_placement(
			&"road",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		0
	)

	var rejected: Dictionary = canvas.commit_placement()
	assert_eq(
		nested_results.size(),
		1,
		"校验器应执行一次。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			nested_results[0],
			"reason"
		),
		&"callback_reentrancy",
		"回调内重入必须失败关闭。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(rejected, "reason"),
		&"history_rejected",
		"回调内不得移除 History Hook 并绕过其拒绝。"
	)
	assert_true(
		canvas.has_active_placement(),
		"历史拒绝后应保留会话。"
	)
	canvas.set_placement_validator(
		func(_preview: Dictionary) -> bool:
			return true
	)
	canvas.set_history_hook(
		func(_operation: Dictionary) -> Dictionary:
			return { "ok": false, "reason": &"history_capacity_reached" }
	)
	var custom_rejection: Dictionary = canvas.commit_placement()
	assert_eq(
		GFVariantData.get_option_string_name(custom_rejection, "reason"),
		&"history_capacity_reached",
		"结构化 History Hook 的拒绝原因必须保留。"
	)
	assert_true(canvas.has_active_placement())


func test_cancel_reentrancy_cannot_clear_the_outer_placement_transaction() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var nested_cancel_reports: Array[Dictionary] = []
	canvas.set_placement_validator(
		func(_preview: Dictionary) -> bool:
			nested_cancel_reports.append(canvas.cancel_placement(&"nested_cancel"))
			return true
	)
	var session_id: int = canvas.begin_placement(
		&"bridge",
		Rect2(Vector2.ZERO, Vector2.ONE)
	)
	assert_gt(session_id, 0)

	var committed: Dictionary = canvas.commit_placement()
	assert_eq(
		nested_cancel_reports.size(),
		1
	)
	assert_false(
		GFVariantData.get_option_bool(
			nested_cancel_reports[0],
			"ok"
		),
		"回调内取消必须失败关闭。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			nested_cancel_reports[0],
			"reason"
		),
		&"callback_reentrancy"
	)
	assert_true(GFVariantData.get_option_bool(committed, "ok"))
	assert_eq(
		GFVariantData.get_option_int(committed, "session_id"),
		session_id,
		"外层提交不得因回调重入丢失会话身份。"
	)


func test_invalid_or_malformed_acceptance_callbacks_fail_closed() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_gt(
		canvas.begin_placement(
			&"gate",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		0
	)
	var invalid_target: Node = Node.new()
	var invalid_callback: Callable = Callable(invalid_target, &"missing_callback")
	canvas.set_placement_validator(invalid_callback)
	invalid_target.free()

	var invalid_report: Dictionary = canvas.commit_placement()
	assert_false(GFVariantData.get_option_bool(invalid_report, "ok"))
	assert_eq(
		GFVariantData.get_option_string_name(invalid_report, "reason"),
		&"validation_rejected",
		"已配置但失效的校验器不得等同于空回调。"
	)
	assert_true(canvas.has_active_placement())

	canvas.set_placement_validator(
		func(_preview: Dictionary) -> Dictionary:
			return { "ok": "true" }
	)
	var malformed_report: Dictionary = canvas.commit_placement()
	assert_false(GFVariantData.get_option_bool(malformed_report, "ok"))
	assert_eq(
		GFVariantData.get_option_string_name(malformed_report, "reason"),
		&"validation_rejected",
		"Dictionary.ok 必须是严格 bool。"
	)
	assert_true(canvas.has_active_placement())


func test_cancel_placement_returns_stable_report_without_touching_content() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var project_child: Node2D = Node2D.new()
	canvas.get_content_root().add_child(project_child)
	assert_gt(
		canvas.begin_placement(
			&"marker",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		0
	)

	var report: Dictionary = canvas.cancel_placement(&"user_cancelled")
	assert_true(GFVariantData.get_option_bool(report, "ok"))
	assert_eq(
		GFVariantData.get_option_string_name(report, "reason"),
		&"user_cancelled"
	)
	assert_false(canvas.has_active_placement())
	assert_true(
		is_instance_valid(project_child),
		"取消会话不得释放项目内容节点。"
	)
	assert_eq(
		project_child.get_parent(),
		canvas.get_content_root(),
		"取消会话不得重挂项目内容。"
	)
	var no_active_report: Dictionary = canvas.cancel_placement()
	assert_true(
		no_active_report.has("preview"),
		"取消失败报告仍应保持 preview schema。"
	)
	assert_false(
		no_active_report.has("operation"),
		"取消报告不得混用提交报告的 operation schema。"
	)


func test_screen_conversion_and_screen_input_respect_control_transform() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200.0, 100.0))
	canvas.position = Vector2(30.0, 40.0)
	canvas.scale = Vector2(1.5, 2.0)
	assert_true(
		canvas.set_view(
			Vector2(20.0, 10.0),
			1.0
		)
	)
	var world_position: Vector2 = Vector2(35.0, 25.0)
	var screen_position: Vector2 = canvas.world_to_screen(world_position)
	var restored_world: Vector2 = canvas.screen_to_world(screen_position)

	assert_almost_eq(
		restored_world.x,
		world_position.x,
		0.001
	)
	assert_almost_eq(
		restored_world.y,
		world_position.y,
		0.001
	)

	var screen_focus: Vector2 = canvas.world_to_screen(Vector2(20.0, 10.0))
	var before_focus: Vector2 = canvas.screen_to_world(screen_focus)
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		screen_focus,
		true
	)
	assert_eq(
		canvas.handle_screen_input_event(wheel),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"Viewport 坐标事件应先转换到本地画布坐标。"
	)
	var after_focus: Vector2 = canvas.screen_to_world(screen_focus)
	assert_almost_eq(
		after_focus.x,
		before_focus.x,
		0.001
	)
	assert_almost_eq(
		after_focus.y,
		before_focus.y,
		0.001
	)


func test_mouse_pan_and_wheel_zoom_are_captured_but_unrelated_input_is_not() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(canvas.set_view(Vector2.ZERO, 1.0))
	var press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(100.0, 100.0),
		true
	)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = Vector2(120.0, 100.0)
	motion.relative = Vector2(20.0, 0.0)
	var release: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(120.0, 100.0),
		false
	)
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		Vector2(400.0, 300.0),
		true
	)

	assert_eq(
		canvas.handle_input_event(press),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"中键按下应开始捕获。"
	)
	assert_eq(
		canvas.handle_input_event(motion),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"捕获期间移动应平移。"
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-20.0, 0.0),
		"拖动画布应反向移动世界中心。"
	)
	assert_eq(
		canvas.handle_input_event(release),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"中键释放应结束捕获。"
	)
	assert_eq(
		canvas.handle_input_event(wheel),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"滚轮应执行焦点缩放。"
	)
	assert_gt(
		canvas.get_zoom(),
		1.0,
		"向上滚轮应放大。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		),
		"一次性滚轮手势不得让诊断永久保持活动。"
	)

	var key: InputEventKey = InputEventKey.new()
	key.keycode = KEY_A
	key.pressed = true
	assert_eq(
		canvas.handle_input_event(key),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"无活动操作时普通按键不应被捕获。"
	)


func test_public_input_and_selection_contracts_use_named_enum_types() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	var wheel_axis: GFSpatialCanvasInputPolicy.WheelAxis = policy.wheel_axis as GFSpatialCanvasInputPolicy.WheelAxis
	var wheel_routing: GFSpatialCanvasInputPolicy.WheelRouting = (policy.wheel_routing as GFSpatialCanvasInputPolicy.WheelRouting)
	var touch_behavior: GFSpatialCanvasInputPolicy.TouchPrimaryBehavior = (policy.touch_primary_behavior as GFSpatialCanvasInputPolicy.TouchPrimaryBehavior)
	var disposition: GFSpatialCanvas2D.InputDisposition = canvas.handle_input_event(_key_event(KEY_A))
	var default_selection_mode: GFSpatialCanvas2D.SelectionMode = (policy.selection_default_mode as GFSpatialCanvas2D.SelectionMode)
	var binding_selection_mode: GFSpatialCanvas2D.SelectionMode = (policy.selection_modifier_bindings[0].selection_mode as GFSpatialCanvas2D.SelectionMode)

	assert_eq(wheel_axis, GFSpatialCanvasInputPolicy.WheelAxis.VERTICAL)
	assert_eq(wheel_routing, GFSpatialCanvasInputPolicy.WheelRouting.CANVAS)
	assert_eq(touch_behavior, GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.PAN)
	assert_eq(disposition, GFSpatialCanvas2D.InputDisposition.IGNORED)
	assert_eq(default_selection_mode, GFSpatialCanvas2D.SelectionMode.REPLACE)
	assert_eq(binding_selection_mode, GFSpatialCanvas2D.SelectionMode.ADD)

	assert_true(
		canvas.upsert_item(
			&"typed",
			Rect2(
				Vector2(-1.0, -1.0),
				Vector2(2.0, 2.0)
			)
		)
	)
	assert_eq(
		canvas.set_selection(
			PackedStringArray(["typed"]),
			default_selection_mode
		),
		PackedStringArray(["typed"])
	)
	var canvas_position: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	var toggle_mode: GFSpatialCanvas2D.SelectionMode = GFSpatialCanvas2D.SelectionMode.TOGGLE
	assert_true(canvas.select_point(canvas_position, toggle_mode).is_empty())
	var add_mode: GFSpatialCanvas2D.SelectionMode = GFSpatialCanvas2D.SelectionMode.ADD
	assert_eq(
		canvas.select_rect(
			Rect2(
				canvas_position - Vector2.ONE,
				Vector2.ONE * 2.0
			),
			add_mode
		),
		PackedStringArray(["typed"])
	)


func test_placement_ends_without_interrupting_navigation_or_moving_the_next_preview() -> void:
	for touch: bool in [false, true]:
		for commit: bool in [false, true]:
			for gui: bool in [false, true]:
				var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
				canvas.size = Vector2(200, 200)
				add_child(canvas)
				await get_tree().process_frame
				var shape: Rect2 = Rect2(Vector2.ZERO, Vector2.ONE)
				var options: Dictionary = { "initial_world_position": Vector2(10, 10) }
				assert_gt(
					canvas.begin_placement(
						&"first",
						shape,
						options
					),
					0
				)
				_send_pan_sample(
					canvas,
					touch,
					gui,
					0
				)
				_send_pan_sample(
					canvas,
					touch,
					gui,
					1
				)
				assert_eq(
					canvas.get_world_center(),
					Vector2(-20, 0)
				)
				var result: Dictionary = canvas.commit_placement() if commit else canvas.cancel_placement()
				assert_true(GFVariantData.get_option_bool(result, "ok"))
				assert_true(
					GFVariantData.get_option_bool(
						canvas.get_debug_snapshot(),
						"input_active"
					)
				)
				assert_gt(
					canvas.begin_placement(
						&"second",
						shape,
						options
					),
					0
				)
				_send_pan_sample(
					canvas,
					touch,
					gui,
					2
				)
				_send_pan_sample(
					canvas,
					touch,
					gui,
					3
				)
				assert_eq(
					canvas.get_world_center(),
					Vector2(-40, 0)
				)
				assert_eq(
					GFVariantData.get_option_vector2(
						canvas.get_placement_snapshot(),
						"world_position"
					),
					Vector2(10, 10)
				)
				assert_false(
					GFVariantData.get_option_bool(
						canvas.get_debug_snapshot(),
						"input_active"
					)
				)
				canvas.free()


func _send_pan_sample(
	canvas: GFSpatialCanvas2D,
	touch: bool,
	gui: bool,
	sample: int
) -> void:
	var point: Vector2 = Vector2(
		100 + 20 * mini(sample, 2),
		100
	)
	var event: InputEvent
	if sample == 0 or sample == 3:
		if touch:
			event = _touch_event_for_device(
				1,
				sample == 0,
				point,
				3
			)
		else:
			var mouse: InputEventMouseButton = _mouse_button_for_device(
				MOUSE_BUTTON_MIDDLE,
				point,
				sample == 0,
				3
			)
			mouse.global_position = point
			event = mouse
	elif touch:
		event = _touch_drag_event_for_device(
			1,
			point,
			3
		)
	else:
		var motion: InputEventMouseMotion = InputEventMouseMotion.new()
		motion.position = point
		motion.global_position = point
		motion.relative = Vector2(20, 0)
		motion.button_mask = MOUSE_BUTTON_MASK_MIDDLE
		motion.device = 3
		event = motion
	if gui:
		get_viewport().push_input(event, true)
	else:
		assert_eq(
			canvas.handle_input_event(event),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)


func test_old_placement_drag_cannot_move_a_replacement_before_mouse_up() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
	var shape: Rect2 = Rect2(Vector2.ZERO, Vector2.ONE)
	assert_gt(
		canvas.begin_placement(&"first", shape),
		0
	)
	var _press: int = canvas.handle_input_event(
		_mouse_button(
			MOUSE_BUTTON_LEFT,
			Vector2(100, 100),
			true
		)
	)
	var _ended: Dictionary = canvas.cancel_placement()
	assert_gt(
		canvas.begin_placement(
			&"second",
			shape,
			{ "initial_world_position": Vector2(10, 10) }
		),
		0
	)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	motion.position = Vector2(140, 100)
	var _move: int = canvas.handle_input_event(motion)
	var _up: int = canvas.handle_input_event(
		_mouse_button(
			MOUSE_BUTTON_LEFT,
			motion.position,
			false
		)
	)
	assert_eq(
		GFVariantData.get_option_vector2(
			canvas.get_placement_snapshot(),
			"world_position"
		),
		Vector2(10, 10)
	)
	motion.button_mask = 0
	var _hover: int = canvas.handle_input_event(motion)
	assert_eq(
		GFVariantData.get_option_vector2(
			canvas.get_placement_snapshot(),
			"world_position"
		),
		Vector2(40, 0)
	)


func test_active_middle_mouse_gesture_takes_priority_over_placement_motion() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_gt(
		canvas.begin_placement(
			&"tower",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{ "initial_world_position": Vector2(10.0, 10.0) }
		),
		0
	)
	var press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(100.0, 100.0),
		true
	)
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.position = Vector2(120.0, 100.0)
	motion.relative = Vector2(20.0, 0.0)
	var release: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(120.0, 100.0),
		false
	)

	assert_eq(
		canvas.handle_input_event(press),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(motion),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(release),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-20.0, 0.0)
	)
	assert_eq(
		GFVariantData.get_option_vector2(
			canvas.get_placement_snapshot(),
			"world_position"
		),
		Vector2(10.0, 10.0),
		"已捕获的平移手势不得被放置预览 MouseMotion 抢占。"
	)


func test_input_policy_validation_rejects_invalid_mappings_atomically() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var original_policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	var invalid_policy: GFSpatialCanvasInputPolicy = original_policy.duplicate_policy()
	invalid_policy.pan_action = _PAN_ACTION
	_add_mouse_action(_PAN_ACTION, MOUSE_BUTTON_RIGHT)

	var report: Dictionary = invalid_policy.validate_policy()
	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		"同一行为同时配置直接按钮和 action 必须失败关闭。"
	)
	assert_false(
		canvas.set_input_policy(invalid_policy),
		"非法策略不得部分应用。"
	)
	assert_eq(
		canvas.get_input_policy().pan_mouse_button,
		original_policy.pan_mouse_button,
		"非法策略后必须保留上一份有效策略。"
	)

	var invalid_wheel_policy: GFSpatialCanvasInputPolicy = original_policy.duplicate_policy()
	invalid_wheel_policy.wheel_routing = (GFSpatialCanvasInputPolicy.WheelRouting.MODIFIER_GATED)
	invalid_wheel_policy.wheel_modifier_mask = (GFSpatialCanvasInputPolicy.ModifierMask.NONE)
	assert_false(
		GFVariantData.get_option_bool(
			invalid_wheel_policy.validate_policy(),
			"ok"
		),
		"modifier-gated wheel 必须声明非零 modifier。"
	)


func test_named_policy_enums_reject_dynamic_out_of_range_values_fail_closed() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var property_names: Array[StringName] = [
		&"wheel_axis",
		&"wheel_routing",
		&"touch_primary_behavior",
		&"selection_default_mode",
	]
	var issue_kinds: Array[String] = [
		"invalid_wheel_axis",
		"invalid_wheel_routing",
		"invalid_touch_behavior",
		"invalid_selection_mode",
	]
	for property_index: int in range(property_names.size()):
		var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
		policy.set(
			property_names[property_index],
			99
		)
		var report: Dictionary = policy.validate_policy()
		assert_true(
			_report_has_issue_kind(
				report,
				issue_kinds[property_index]
			),
			"反射或反序列化写入的越界命名枚举必须由完整策略校验拒绝。"
		)
		assert_false(
			canvas.set_input_policy(policy),
			"非法动态枚举值不得部分应用。"
		)


func test_invalid_nested_selection_mode_binding_is_rejected_atomically() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var original_policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	var invalid_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	invalid_policy.selection_modifier_bindings.clear()
	var invalid_binding: GFSpatialCanvasSelectionModeBinding = GFSpatialCanvasSelectionModeBinding.new()
	invalid_binding.modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	invalid_binding.set(&"selection_mode", 99)
	invalid_policy.selection_modifier_bindings.append(invalid_binding)

	var report: Dictionary = invalid_policy.validate_policy()
	assert_true(_report_has_issue_kind(report, "invalid_selection_mode"))
	assert_false(canvas.set_input_policy(invalid_policy))
	var retained_policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	assert_eq(retained_policy.selection_default_mode, original_policy.selection_default_mode)
	assert_eq(
		retained_policy.selection_modifier_bindings.size(),
		original_policy.selection_modifier_bindings.size(),
		"嵌套 binding 非法时不得部分替换 Canvas 策略。"
	)


func test_cancel_action_rejects_pointer_events_and_fixed_budget_overflow() -> void:
	_add_mouse_action(_CANCEL_ACTION, MOUSE_BUTTON_LEFT)
	var pointer_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	pointer_policy.placement_cancel_action = _CANCEL_ACTION
	var pointer_report: Dictionary = pointer_policy.validate_policy()
	assert_true(
		_report_has_issue_kind(pointer_report, "pointer_cancel_action_event"),
		"取消动作不得占用任何 Canvas 指针 chord。"
	)

	_add_key_action(_CANCEL_ACTION, KEY_Q)
	for device_index: int in range(GFSpatialCanvasInputPolicy.ABSOLUTE_MAX_ACTION_EVENTS + 2):
		var extra_key: InputEventKey = InputEventKey.new()
		extra_key.keycode = KEY_Q
		extra_key.device = device_index + 100
		InputMap.action_add_event(_CANCEL_ACTION, extra_key)
	assert_gt(
		InputMap.action_get_events(_CANCEL_ACTION).size(),
		GFSpatialCanvasInputPolicy.ABSOLUTE_MAX_ACTION_EVENTS
	)
	var budget_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	budget_policy.placement_cancel_action = _CANCEL_ACTION
	var budget_report: Dictionary = budget_policy.validate_policy()
	assert_true(
		_report_has_issue_kind(budget_report, "too_many_action_events"),
		"取消动作必须使用同一固定 64-event 扫描预算。"
	)


func test_canvas_isolates_policy_without_calling_overridable_candidate_methods() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var malicious_policy: MaliciousInputPolicy = MaliciousInputPolicy.new()
	malicious_policy.wheel_zoom_factor = 1.0
	assert_false(
		canvas.set_input_policy(malicious_policy),
		"候选 override 不得让非法字段绕过 GF 基类校验。"
	)
	assert_eq(malicious_policy.validate_call_count, 0)
	assert_eq(malicious_policy.duplicate_call_count, 0)

	malicious_policy.wheel_zoom_factor = 1.1
	malicious_policy.selection_modifier_bindings.clear()
	var malicious_binding: MaliciousSelectionBinding = MaliciousSelectionBinding.new()
	malicious_binding.modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	malicious_binding.selection_mode = GFSpatialCanvas2D.SelectionMode.ADD
	malicious_policy.selection_modifier_bindings.append(malicious_binding)
	assert_true(canvas.set_input_policy(malicious_policy))
	assert_eq(malicious_policy.validate_call_count, 0)
	assert_eq(malicious_policy.duplicate_call_count, 0)
	assert_eq(malicious_binding.duplicate_call_count, 0)

	malicious_binding.selection_mode = GFSpatialCanvas2D.SelectionMode.SUBTRACT
	var isolated_policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	assert_false(
		isolated_policy is MaliciousInputPolicy,
		"Canvas 内部及 getter 必须返回纯 GF 基类策略。"
	)
	assert_false(
		isolated_policy.selection_modifier_bindings[0] is MaliciousSelectionBinding,
		"嵌套绑定也必须逐字段复制到纯 GF 基类实例。"
	)
	assert_eq(
		isolated_policy.selection_modifier_bindings[0].selection_mode,
		GFSpatialCanvas2D.SelectionMode.ADD,
		"应用后修改调用方嵌套 Resource 不得污染 Canvas。"
	)
	assert_eq(
		malicious_policy.duplicate_call_count,
		0,
		"getter 也不得调用候选 override。"
	)
	assert_eq(malicious_binding.duplicate_call_count, 0)


func test_input_policy_duplicate_isolates_nested_subclass_without_virtual_dispatch() -> void:
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.selection_modifier_bindings.clear()
	var malicious_binding: MaliciousSelectionBinding = MaliciousSelectionBinding.new()
	malicious_binding.modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	malicious_binding.selection_mode = GFSpatialCanvas2D.SelectionMode.ADD
	policy.selection_modifier_bindings.append(malicious_binding)

	var copied_policy: GFSpatialCanvasInputPolicy = policy.duplicate_policy()
	var copied_binding: GFSpatialCanvasSelectionModeBinding = copied_policy.selection_modifier_bindings[0]

	assert_eq(
		malicious_binding.duplicate_call_count,
		0,
		"策略复制不得调用嵌套候选 override。"
	)
	assert_false(
		copied_binding is MaliciousSelectionBinding,
		"副本必须收敛到 GF 基类绑定。"
	)
	assert_false(
		is_same(copied_binding, malicious_binding),
		"嵌套绑定不得与源对象共享引用。"
	)
	assert_eq(copied_binding.modifier_mask, GFSpatialCanvasInputPolicy.ModifierMask.SHIFT)
	assert_eq(copied_binding.selection_mode, GFSpatialCanvas2D.SelectionMode.ADD)

	malicious_binding.selection_mode = GFSpatialCanvas2D.SelectionMode.SUBTRACT
	assert_eq(copied_binding.selection_mode, GFSpatialCanvas2D.SelectionMode.ADD)
	copied_binding.modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.CTRL
	assert_eq(
		malicious_binding.modifier_mask,
		GFSpatialCanvasInputPolicy.ModifierMask.SHIFT,
		"源绑定与副本必须双向隔离。"
	)


func test_pan_modifier_is_exact_and_action_owns_its_modifier_chord() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var direct_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	direct_policy.pan_mouse_button = MOUSE_BUTTON_RIGHT
	direct_policy.pan_modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	assert_true(canvas.set_input_policy(direct_policy))

	var plain_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_RIGHT,
		Vector2(100.0, 100.0),
		true
	)
	assert_eq(
		canvas.handle_input_event(plain_press),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	var over_modified_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_RIGHT,
		Vector2(100.0, 100.0),
		true
	)
	over_modified_press.shift_pressed = true
	over_modified_press.ctrl_pressed = true
	assert_eq(
		canvas.handle_input_event(over_modified_press),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"直接按钮必须精确匹配 modifier，不能把额外修饰键当作同一 chord。"
	)

	var exact_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_RIGHT,
		Vector2(100.0, 100.0),
		true
	)
	exact_press.shift_pressed = true
	assert_eq(
		canvas.handle_input_event(exact_press),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	var release_without_modifier: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_RIGHT,
		Vector2(100.0, 100.0),
		false
	)
	assert_eq(
		canvas.handle_input_event(release_without_modifier),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"捕获后应由同一物理按钮释放，modifier 变化不能遗留捕获。"
	)

	_add_mouse_action(_PAN_ACTION, MOUSE_BUTTON_RIGHT)
	var action_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	action_policy.pan_mouse_button = MOUSE_BUTTON_NONE
	action_policy.pan_action = _PAN_ACTION
	action_policy.pan_modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	var action_report: Dictionary = action_policy.validate_policy()
	assert_false(GFVariantData.get_option_bool(action_report, "ok"))
	assert_true(
		_report_has_issue_kind(action_report, "action_modifier_conflict"),
		"action 的 modifier 必须只由 InputMap 精确 chord 声明。"
	)


func test_policy_rejects_physical_chord_overlap_across_mapping_sources() -> void:
	_add_mouse_action(
		_SELECTION_ACTION,
		MOUSE_BUTTON_MIDDLE,
		GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	)
	var direct_to_action: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	direct_to_action.pan_modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	direct_to_action.selection_mouse_button = MOUSE_BUTTON_NONE
	direct_to_action.selection_action = _SELECTION_ACTION
	var direct_action_report: Dictionary = direct_to_action.validate_policy()
	assert_true(
		_report_has_issue_kind(direct_action_report, "ambiguous_pointer_mapping"),
		"direct pan 与 selection action 的同一物理 chord 必须被拒绝。"
	)

	_add_mouse_action(
		_PAN_ACTION,
		MOUSE_BUTTON_LEFT,
		GFSpatialCanvasInputPolicy.ModifierMask.ALT
	)
	var action_to_direct: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	action_to_direct.pan_mouse_button = MOUSE_BUTTON_NONE
	action_to_direct.pan_action = _PAN_ACTION
	var action_direct_report: Dictionary = action_to_direct.validate_policy()
	assert_true(
		_report_has_issue_kind(action_direct_report, "ambiguous_pointer_mapping"),
		"pan action 与 direct selection 的重叠必须被拒绝。"
	)

	_add_mouse_action(
		_PAN_ACTION,
		MOUSE_BUTTON_RIGHT,
		GFSpatialCanvasInputPolicy.ModifierMask.CTRL
	)
	_add_mouse_action(
		_SELECTION_ACTION,
		MOUSE_BUTTON_RIGHT,
		GFSpatialCanvasInputPolicy.ModifierMask.CTRL
	)
	var action_to_action: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	action_to_action.pan_mouse_button = MOUSE_BUTTON_NONE
	action_to_action.pan_action = _PAN_ACTION
	action_to_action.selection_mouse_button = MOUSE_BUTTON_NONE
	action_to_action.selection_action = _SELECTION_ACTION
	assert_true(
		_report_has_issue_kind(
			action_to_action.validate_policy(),
			"ambiguous_pointer_mapping"
		),
		"两个 InputMap action 的同一物理 chord 必须被拒绝。"
	)


func test_runtime_input_map_conflict_is_ignored_without_state_mutation() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	_add_mouse_action(_PAN_ACTION, MOUSE_BUTTON_RIGHT)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.pan_mouse_button = MOUSE_BUTTON_NONE
	policy.pan_action = _PAN_ACTION
	assert_true(canvas.set_input_policy(policy))

	_add_mouse_action(_PAN_ACTION, MOUSE_BUTTON_LEFT)
	var conflict_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_LEFT,
		Vector2(100.0, 100.0),
		true
	)
	assert_eq(
		canvas.handle_input_event(conflict_press),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"策略应用后 InputMap 产生冲突时必须逐事件失败关闭。"
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO
	)
	assert_true(canvas.get_selection().is_empty())
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		),
		"冲突事件不得留下任一捕获状态。"
	)


func test_runtime_pointer_action_budget_drift_fails_closed() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	_add_mouse_action(_PAN_ACTION, MOUSE_BUTTON_RIGHT)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.pan_mouse_button = MOUSE_BUTTON_NONE
	policy.pan_action = _PAN_ACTION
	assert_true(canvas.set_input_policy(policy))

	for device_index: int in range(GFSpatialCanvasInputPolicy.ABSOLUTE_MAX_ACTION_EVENTS + 2):
		var extra_button: InputEventMouseButton = InputEventMouseButton.new()
		extra_button.button_index = MOUSE_BUTTON_RIGHT
		extra_button.device = device_index + 100
		InputMap.action_add_event(_PAN_ACTION, extra_button)
	assert_gt(
		InputMap.action_get_events(_PAN_ACTION).size(),
		GFSpatialCanvasInputPolicy.ABSOLUTE_MAX_ACTION_EVENTS
	)
	var press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_RIGHT,
		Vector2(100.0, 100.0),
		true
	)
	assert_eq(
		canvas.handle_input_event(press),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"应用后膨胀的 InputMap action 不得进入无界匹配或建立捕获。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_policy_validation_budgets_bindings_and_action_event_scans() -> void:
	var binding_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	binding_policy.selection_modifier_bindings.clear()
	for mask: int in range(
		1,
		GFSpatialCanvasInputPolicy.ABSOLUTE_MAX_SELECTION_MODIFIER_BINDINGS + 2
	):
		var binding: GFSpatialCanvasSelectionModeBinding = GFSpatialCanvasSelectionModeBinding.new()
		binding.modifier_mask = mask
		binding_policy.selection_modifier_bindings.append(binding)
	var binding_report: Dictionary = binding_policy.validate_policy()
	assert_true(
		_report_has_issue_kind(binding_report, "too_many_selection_bindings"),
		"选择绑定校验必须受 15 个非零组合的硬上限约束。"
	)

	if InputMap.has_action(_PAN_ACTION):
		InputMap.erase_action(_PAN_ACTION)
	InputMap.add_action(_PAN_ACTION)
	for event_index: int in range(GFSpatialCanvasInputPolicy.ABSOLUTE_MAX_ACTION_EVENTS + 1):
		var action_event: InputEventMouseButton = InputEventMouseButton.new()
		var button_slot: int = event_index % 5
		var buttons: Array[MouseButton] = [
			MOUSE_BUTTON_LEFT,
			MOUSE_BUTTON_RIGHT,
			MOUSE_BUTTON_MIDDLE,
			MOUSE_BUTTON_XBUTTON1,
			MOUSE_BUTTON_XBUTTON2,
		]
		action_event.button_index = buttons[button_slot]
		_apply_modifier_mask(
			action_event,
			floori(float(event_index) / 5.0)
		)
		action_event.device = event_index
		InputMap.action_add_event(_PAN_ACTION, action_event)
	assert_gt(
		InputMap.action_get_events(_PAN_ACTION).size(),
		GFSpatialCanvasInputPolicy.ABSOLUTE_MAX_ACTION_EVENTS,
		"测试前置条件：InputMap action 应超过事件预算。"
	)
	var action_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	action_policy.pan_mouse_button = MOUSE_BUTTON_NONE
	action_policy.pan_action = _PAN_ACTION
	action_policy.selection_mouse_button = MOUSE_BUTTON_NONE
	var action_report: Dictionary = action_policy.validate_policy()
	assert_true(
		_report_has_issue_kind(action_report, "too_many_action_events"),
		"超大 InputMap action 必须直接报告预算错误并停止扫描。"
	)


func test_policy_actions_buttons_and_modifier_selection_are_explicit() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	_add_mouse_action(_PAN_ACTION, MOUSE_BUTTON_RIGHT)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.pan_mouse_button = MOUSE_BUTTON_NONE
	policy.pan_action = _PAN_ACTION
	policy.selection_modifier_bindings.clear()
	var subtract_binding: GFSpatialCanvasSelectionModeBinding = GFSpatialCanvasSelectionModeBinding.new()
	subtract_binding.modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	subtract_binding.selection_mode = GFSpatialCanvas2D.SelectionMode.SUBTRACT
	policy.selection_modifier_bindings.append(subtract_binding)
	assert_true(canvas.set_input_policy(policy))

	var middle_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(100.0, 100.0),
		true
	)
	assert_eq(
		canvas.handle_input_event(middle_press),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"替换 pan 绑定后不得保留内置中键 fallback。"
	)

	var right_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_RIGHT,
		Vector2(100.0, 100.0),
		true
	)
	var right_motion: InputEventMouseMotion = InputEventMouseMotion.new()
	right_motion.position = Vector2(120.0, 100.0)
	right_motion.relative = Vector2(20.0, 0.0)
	var right_release: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_RIGHT,
		Vector2(120.0, 100.0),
		false
	)
	assert_eq(
		canvas.handle_input_event(right_press),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(right_motion),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(right_release),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-20.0, 0.0)
	)

	assert_true(
		canvas.upsert_item(
			&"target",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	var _initial_selection: PackedStringArray = canvas.set_selection(PackedStringArray(["target"]))
	var selection_position: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	var select_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_LEFT,
		selection_position,
		true
	)
	select_press.shift_pressed = true
	var select_release: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_LEFT,
		selection_position,
		false
	)
	assert_eq(
		canvas.handle_input_event(select_press),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(select_release),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(
		canvas.get_selection().is_empty(),
		"Shift mapping 应按 policy 执行 subtract。"
	)


func test_wheel_uses_bounded_smooth_event_factor() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.wheel_zoom_factor = 4.0
	assert_true(canvas.set_input_policy(policy))
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		Vector2(400.0, 300.0),
		true
	)
	wheel.factor = 0.5
	assert_eq(
		canvas.handle_input_event(wheel),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_almost_eq(
		canvas.get_zoom(),
		2.0,
		0.001,
		"0.5 格应使用倍率的平方根。"
	)

	var zoom_before_invalid: float = canvas.get_zoom()
	wheel.factor = 0.0
	assert_eq(
		canvas.handle_input_event(wheel),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	wheel.factor = 65.0
	assert_eq(
		canvas.handle_input_event(wheel),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"超出固定指数预算的 wheel factor 必须失败关闭。"
	)
	wheel.factor = NAN
	assert_eq(
		canvas.handle_input_event(wheel),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"非有限 wheel factor 必须失败关闭。"
	)
	assert_eq(
		canvas.get_zoom(),
		zoom_before_invalid
	)


func test_wheel_target_matches_immediate_zoom_without_publishing_view() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.set_view(
			Vector2(25.0, -40.0),
			1.5
		)
	)
	assert_true(
		canvas.upsert_item(
			&"selected",
			Rect2(Vector2.ZERO, Vector2.ONE)
		)
	)
	var selected_ids: PackedStringArray = PackedStringArray(["selected"])
	assert_eq(
		canvas.set_selection(selected_ids),
		selected_ids
	)
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		Vector2(680.0, 110.0),
		true
	)
	wheel.factor = 0.5
	var world_anchor: Vector2 = canvas.canvas_to_world(wheel.position)
	var snapshot: Dictionary = canvas.get_debug_snapshot()
	var content_transform: Transform2D = canvas.get_content_root().transform
	watch_signals(canvas)

	var result: Dictionary = _resolve_wheel_from_current_view(canvas, wheel)
	var disposition: int = GFVariantData.get_option_int(result, "disposition")
	var target: Dictionary = GFVariantData.get_option_dictionary(result, "target")

	assert_eq(disposition, GFSpatialCanvas2D.InputDisposition.CONSUMED)
	assert_eq(
		canvas.get_debug_snapshot(),
		snapshot
	)
	assert_eq(
		canvas.get_content_root().transform,
		content_transform
	)
	assert_eq(
		canvas.get_selection(),
		selected_ids
	)
	assert_signal_not_emitted(canvas, "view_changed")
	assert_signal_not_emitted(canvas, "selection_changed")
	assert_eq(
		canvas.handle_input_event(wheel),
		disposition
	)
	assert_eq(
		canvas.get_world_center(),
		GFVariantData.get_option_vector2(target, "world_center")
	)
	assert_eq(
		canvas.get_zoom(),
		GFVariantData.get_option_float(target, "zoom")
	)
	assert_true(canvas.canvas_to_world(wheel.position).is_equal_approx(world_anchor))
	assert_signal_emit_count(
		canvas,
		"view_changed",
		1
	)


func test_wheel_targets_compose_while_the_displayed_view_interpolates() -> void:
	var animated_canvas: GFSpatialCanvas2D = _make_canvas()
	var immediate_canvas: GFSpatialCanvas2D = _make_canvas()
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.wheel_zoom_factor = 4.0
	var source_center: Vector2 = Vector2(300.0, 300.0)
	var bounds: Rect2 = Rect2(
		Vector2.ZERO,
		Vector2(600.0, 600.0)
	)
	for canvas: GFSpatialCanvas2D in [animated_canvas, immediate_canvas]:
		assert_true(canvas.set_input_policy(policy))
		assert_true(canvas.set_zoom_limits(1.0, 4.0))
		assert_true(canvas.set_view(source_center, 2.0))
		assert_true(canvas.set_world_bounds(bounds))

	var wheel_up: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		Vector2(640.0, 240.0),
		true
	)
	wheel_up.factor = 0.5
	var first_result: Dictionary = _resolve_wheel_from_current_view(animated_canvas, wheel_up)
	assert_eq(
		immediate_canvas.handle_input_event(wheel_up),
		GFVariantData.get_option_int(first_result, "disposition")
	)
	var first_target: Dictionary = GFVariantData.get_option_dictionary(first_result, "target")
	var first_center: Vector2 = GFVariantData.get_option_vector2(first_target, "world_center")
	var first_zoom: float = GFVariantData.get_option_float(first_target, "zoom")
	assert_eq(
		first_center,
		immediate_canvas.get_world_center()
	)
	assert_eq(first_zoom, 4.0)
	assert_true(
		animated_canvas.set_view(
			source_center.lerp(first_center, 0.25),
			2.5
		)
	)
	var displayed_view: Dictionary = animated_canvas.get_debug_snapshot()
	watch_signals(animated_canvas)

	var wheel_down: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_DOWN,
		Vector2(5.0, 590.0),
		true
	)
	wheel_down.factor = 0.5
	var second_result: Dictionary = animated_canvas.resolve_wheel_zoom_target(
		wheel_down,
		first_center,
		first_zoom
	)
	var second_target: Dictionary = GFVariantData.get_option_dictionary(second_result, "target")
	assert_eq(
		immediate_canvas.handle_input_event(wheel_down),
		GFVariantData.get_option_int(second_result, "disposition")
	)
	assert_eq(
		GFVariantData.get_option_vector2(second_target, "world_center"),
		immediate_canvas.get_world_center()
	)
	assert_eq(
		GFVariantData.get_option_float(second_target, "zoom"),
		immediate_canvas.get_zoom()
	)
	assert_eq(
		immediate_canvas.get_world_center(),
		Vector2(400.0, 212.5)
	)
	assert_eq(
		immediate_canvas.get_zoom(),
		2.0
	)
	assert_eq(
		animated_canvas.get_debug_snapshot(),
		displayed_view
	)
	assert_signal_not_emitted(animated_canvas, "view_changed")


func test_wheel_targets_follow_axis_modifier_routing_and_no_op_limits() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.wheel_routing = GFSpatialCanvasInputPolicy.WheelRouting.PARENT_ONLY
	policy.wheel_axis = GFSpatialCanvasInputPolicy.WheelAxis.HORIZONTAL
	policy.consume_wheel_events = false
	assert_true(canvas.set_input_policy(policy))
	assert_true(canvas.set_zoom_limits(1.0, 1.0))
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_LEFT,
		Vector2(400.0, 300.0),
		true
	)
	var ignored: Dictionary = { "disposition": GFSpatialCanvas2D.InputDisposition.IGNORED, "target": {} }
	watch_signals(canvas)
	assert_eq(
		_resolve_wheel_from_current_view(canvas, wheel),
		ignored
	)

	policy.wheel_routing = GFSpatialCanvasInputPolicy.WheelRouting.MODIFIER_GATED
	policy.wheel_modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.CTRL
	assert_true(canvas.set_input_policy(policy))
	assert_eq(
		_resolve_wheel_from_current_view(canvas, wheel),
		ignored
	)
	wheel.ctrl_pressed = true
	wheel.shift_pressed = true
	assert_eq(
		_resolve_wheel_from_current_view(canvas, wheel),
		ignored
	)
	wheel.shift_pressed = false
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	assert_eq(
		_resolve_wheel_from_current_view(canvas, wheel),
		ignored
	)
	wheel.button_index = MOUSE_BUTTON_WHEEL_LEFT

	var result: Dictionary = _resolve_wheel_from_current_view(canvas, wheel)
	var disposition: int = GFVariantData.get_option_int(result, "disposition")
	assert_eq(disposition, GFSpatialCanvas2D.InputDisposition.HANDLED)
	assert_eq(
		GFVariantData.get_option_dictionary(result, "target"),
		{ "world_center": canvas.get_world_center(), "zoom": 1.0 }
	)
	assert_eq(
		canvas.handle_input_event(wheel),
		disposition
	)
	assert_signal_not_emitted(canvas, "view_changed")


func test_wheel_targets_reject_invalid_input_and_source_views() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		Vector2(400.0, 300.0),
		true
	)
	var ignored: Dictionary = { "disposition": GFSpatialCanvas2D.InputDisposition.IGNORED, "target": {} }
	watch_signals(canvas)
	canvas.set_input_enabled(false)
	assert_eq(
		_resolve_wheel_from_current_view(canvas, wheel),
		ignored
	)
	canvas.set_input_enabled(true)
	wheel.canceled = true
	assert_eq(
		_resolve_wheel_from_current_view(canvas, wheel),
		ignored
	)
	wheel.canceled = false
	for factor: float in [
		0.0,
		65.0,
		NAN,
	]:
		wheel.factor = factor
		assert_eq(
			_resolve_wheel_from_current_view(canvas, wheel),
			ignored
		)
	wheel.factor = 1.0
	for source_zoom: float in [
		0.0,
		-1.0,
		INF,
		NAN,
	]:
		var result: Dictionary = canvas.resolve_wheel_zoom_target(
			wheel,
			Vector2.ZERO,
			source_zoom
		)
		assert_eq(result, ignored)
	var invalid_center_result: Dictionary = canvas.resolve_wheel_zoom_target(
		wheel,
		Vector2.INF,
		1.0
	)
	assert_eq(invalid_center_result, ignored)
	assert_signal_not_emitted(canvas, "view_changed")


func test_cancel_uses_input_map_action_instead_of_raw_escape() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	_add_key_action(_CANCEL_ACTION, KEY_Q)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.placement_cancel_action = _CANCEL_ACTION
	assert_true(canvas.set_input_policy(policy))
	assert_gt(
		canvas.begin_placement(
			&"marker",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		0
	)

	var escape_event: InputEventKey = _key_event(KEY_ESCAPE)
	assert_eq(
		canvas.handle_input_event(escape_event),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"Canvas 不得保留 raw Escape 特判。"
	)
	assert_true(canvas.has_active_placement())

	var cancel_event: InputEventKey = _key_event(KEY_Q)
	assert_eq(
		canvas.handle_input_event(cancel_event),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_false(canvas.has_active_placement())


func test_cancel_action_runtime_drift_cannot_starve_pointer_or_bypass_budget() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	_add_key_action(_CANCEL_ACTION, KEY_Q)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.placement_cancel_action = _CANCEL_ACTION
	assert_true(canvas.set_input_policy(policy))
	assert_gt(
		canvas.begin_placement(
			&"marker",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		0
	)

	_add_mouse_action(_CANCEL_ACTION, MOUSE_BUTTON_MIDDLE)
	var pan_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(100.0, 100.0),
		true
	)
	var pan_release: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(100.0, 100.0),
		false
	)
	assert_eq(
		canvas.handle_input_event(pan_press),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"漂移为 pointer 的 cancel action 必须失败关闭并把事件留给 pan。"
	)
	assert_eq(
		canvas.handle_input_event(pan_release),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(
		canvas.has_active_placement(),
		"pointer 漂移不得取消 placement。"
	)

	_add_key_action(_CANCEL_ACTION, KEY_Q)
	for device_index: int in range(GFSpatialCanvasInputPolicy.ABSOLUTE_MAX_ACTION_EVENTS + 2):
		var extra_key: InputEventKey = InputEventKey.new()
		extra_key.keycode = KEY_Q
		extra_key.device = device_index + 100
		InputMap.action_add_event(_CANCEL_ACTION, extra_key)
	assert_eq(
		canvas.handle_input_event(_key_event(KEY_Q)),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"超出运行期预算的 cancel action 必须失败关闭。"
	)
	assert_true(canvas.has_active_placement())


func test_manual_forwarding_distinguishes_handled_and_consumed() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200.0, 100.0))
	canvas.position = Vector2(30.0, 40.0)
	canvas.scale = Vector2(1.5, 2.0)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.consume_wheel_events = false
	assert_true(canvas.set_input_policy(policy))
	var screen_focus: Vector2 = canvas.world_to_screen(Vector2.ZERO)
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		screen_focus,
		true
	)
	var original_position: Vector2 = wheel.position

	assert_eq(
		canvas.handle_screen_input_event(wheel),
		GFSpatialCanvas2D.InputDisposition.HANDLED,
		"手工转发必须能观察到已处理但继续传播。"
	)
	assert_eq(
		wheel.position,
		original_position,
		"屏幕转发不得原地改写调用方事件。"
	)
	assert_gt(
		canvas.get_zoom(),
		1.0
	)

	policy.consume_wheel_events = true
	assert_true(canvas.set_input_policy(policy))
	assert_eq(
		canvas.handle_screen_input_event(wheel),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)


func test_system_gesture_policy_controls_pan_magnify_and_disposition() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.consume_handled_events = false
	assert_true(canvas.set_input_policy(policy))

	var pan_gesture: InputEventPanGesture = InputEventPanGesture.new()
	pan_gesture.position = Vector2(400.0, 300.0)
	pan_gesture.delta = Vector2(12.0, -8.0)
	assert_eq(
		canvas.handle_input_event(pan_gesture),
		GFSpatialCanvas2D.InputDisposition.HANDLED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-12.0, 8.0)
	)

	policy.system_pan_gesture_enabled = false
	assert_true(canvas.set_input_policy(policy))
	var center_before_disabled_pan: Vector2 = canvas.get_world_center()
	assert_eq(
		canvas.handle_input_event(pan_gesture),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.get_world_center(),
		center_before_disabled_pan
	)

	var magnify_gesture: InputEventMagnifyGesture = InputEventMagnifyGesture.new()
	magnify_gesture.position = Vector2(400.0, 300.0)
	magnify_gesture.factor = 2.0
	assert_eq(
		canvas.handle_input_event(magnify_gesture),
		GFSpatialCanvas2D.InputDisposition.HANDLED
	)
	assert_almost_eq(
		canvas.get_zoom(),
		2.0,
		0.001
	)

	policy.system_magnify_gesture_enabled = false
	assert_true(canvas.set_input_policy(policy))
	var zoom_before_disabled_magnify: float = canvas.get_zoom()
	assert_eq(
		canvas.handle_input_event(magnify_gesture),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.get_zoom(),
		zoom_before_disabled_magnify
	)


func test_manual_screen_forwarding_localizes_system_gestures_without_mutation() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(240.0, 120.0))
	canvas.position = Vector2(30.0, 40.0)
	canvas.scale = Vector2(2.0, 2.0)
	var world_focus: Vector2 = Vector2(20.0, 10.0)
	var screen_focus: Vector2 = canvas.world_to_screen(world_focus)
	var magnify_gesture: InputEventMagnifyGesture = InputEventMagnifyGesture.new()
	magnify_gesture.position = screen_focus
	magnify_gesture.factor = 2.0

	assert_eq(
		canvas.handle_screen_input_event(magnify_gesture),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		magnify_gesture.position,
		screen_focus,
		"屏幕转发不得改写调用方手势事件。"
	)
	assert_almost_eq(
		canvas.get_zoom(),
		2.0,
		0.001
	)
	var restored_focus: Vector2 = canvas.screen_to_world(screen_focus)
	assert_almost_eq(
		restored_focus.x,
		world_focus.x,
		0.001
	)
	assert_almost_eq(
		restored_focus.y,
		world_focus.y,
		0.001
	)

	var pan_gesture: InputEventPanGesture = InputEventPanGesture.new()
	pan_gesture.position = screen_focus
	pan_gesture.delta = Vector2(20.0, 0.0)
	var center_before_pan: Vector2 = canvas.get_world_center()
	assert_eq(
		canvas.handle_screen_input_event(pan_gesture),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		pan_gesture.position,
		screen_focus,
		"屏幕转发不得原地局部化 pan gesture。"
	)
	assert_false(canvas.get_world_center().is_equal_approx(center_before_pan))


func test_touch_placement_only_corrects_a_replayed_long_press_endpoint() -> void:
	for mode: String in [
		"repeat",
		"ordinary",
		"fresh",
		"new_long_press_position",
		"drag_again",
		"cancel",
	]:
		var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
		var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
		policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
		assert_true(canvas.set_input_policy(policy))
		var history: Array[Vector2] = []
		var commits: Array[Vector2] = []
		var _history: int = canvas.history_operation_requested.connect(
			func(operation: Dictionary) -> void:
				history.append(GFVariantData.get_option_vector2(operation, "world_position"))
		)
		var _commit: int = canvas.placement_committed.connect(
			func(report: Dictionary) -> void:
				var operation: Dictionary = GFVariantData.get_option_dictionary(report, "operation")
				commits.append(GFVariantData.get_option_vector2(operation, "world_position"))
		)
		assert_gt(
			canvas.begin_placement(
				&"shop",
				Rect2(
					0,
					0,
					2,
					2
				)
			),
			0
		)
		var start: Vector2 = Vector2(100, 100)
		var touch: InputEventScreenTouch = _touch_event(
			3,
			true,
			start
		)
		var _down: int = canvas.handle_input_event(touch)
		var _drag: int = canvas.handle_input_event(
			_touch_drag_event(
				3,
				Vector2(106, 100)
			)
		)
		if mode == "new_long_press_position":
			touch.position.x = 110
		if mode != "ordinary":
			touch.long_press = true
			var _replay: int = canvas.handle_input_event(touch)
		if mode == "drag_again":
			var _again: int = canvas.handle_input_event(
				_touch_drag_event(
					3,
					Vector2(109, 100)
				)
			)
		touch.pressed = false
		touch.canceled = mode == "cancel"
		if mode == "fresh":
			touch.position.x = 110
		elif mode == "drag_again":
			touch.position.x = 109
		var raw: Vector2 = touch.position
		var _up: int = canvas.handle_input_event(touch)
		assert_eq(touch.position, raw)
		var expected: Array[Vector2] = []
		if mode != "cancel":
			expected.append(canvas.canvas_to_world(Vector2(106, 100) if mode == "repeat" else raw))
		assert_eq(
			commits,
			expected,
			mode
		)
		assert_eq(
			history,
			expected,
			mode
		)


class BusinessCanvas extends GFSpatialCanvas2D:
	var keys: Array[int] = []
	var remaining: Array[int] = []


	func _input(event: InputEvent) -> void:
		if event is InputEventKey and event.is_pressed():
			var key: InputEventKey = event
			keys.append(key.keycode)


	func _unhandled_input(event: InputEvent) -> void:
		if event is InputEventKey and event.is_pressed():
			var key: InputEventKey = event
			remaining.append(key.keycode)


class ParentPanel extends Control:
	var replays: int = 0


	func _gui_input(event: InputEvent) -> void:
		if event is InputEventScreenTouch:
			var touch: InputEventScreenTouch = event
			if touch.long_press and touch.pressed:
				replays += 1


class ProjectCanvas extends GFSpatialCanvas2D:
	var visits: int = 0


	func _init(call_parent: bool = false) -> void:
		if call_parent:
			super()
		set_selected_item_outlines_visible(false)


	func _ready() -> void:
		visits += 1


	func _exit_tree() -> void:
		if visits > 1:
			super()


class RoutingCanvas extends GFSpatialCanvas2D:
	var mode: String
	var arrivals: Array[String] = []


	# 业务构造器只配置样式。后续所有 GUI 分派和交接用例都必须保留原始送达代次。
	func _init() -> void:
		set_selected_item_outlines_visible(false)


	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseMotion or event is InputEventScreenDrag:
			arrivals.append("move")
			if mode == "forward":
				var _handled: int = handle_input_event(event)
				return
			if mode == "skip_move" or mode == "skip":
				return
		elif event is InputEventMouseButton or event is InputEventScreenTouch:
			arrivals.append("down" if event.is_pressed() else "up")
			if not event.is_pressed():
				if mode == "forward_up":
					var _handled: int = handle_input_event(event)
					return
				if mode == "skip":
					return
				if mode == "consume":
					accept_event()
					return
		super(event)


func test_idle_focus_transfer_preserves_bubbling_but_active_capture_ends_on_blur() -> void:
	var parent: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
	var child: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	child.size = Vector2(100, 200)
	child.position.x = 100
	parent.add_child(child)
	var policy: GFSpatialCanvasInputPolicy = child.get_input_policy()
	policy.consume_handled_events = false
	assert_true(child.set_input_policy(policy))
	var history: Array[float] = []
	var _record: int = parent.history_operation_requested.connect(
		func(op: Dictionary) -> void:
			history.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	await get_tree().process_frame
	var viewport: Viewport = get_viewport()
	var bounds: Rect2 = Rect2(Vector2.ZERO, Vector2.ONE)
	var down: InputEvent = _contact_at(
		true,
		110,
		true
	)
	var up: InputEvent = _contact_at(
		true,
		120,
		false
	)
	for _i: int in 4:
		assert_gt(
			parent.begin_placement(&"tower", bounds),
			0
		)
		viewport.push_input(down, true)
		assert_true(parent.has_focus())
		viewport.push_input(up, true)
		assert_false(parent.has_active_placement())
		await get_tree().process_frame
	assert_eq(
		history,
		[
			20.0,
			20.0,
			20.0,
			20.0,
		]
	)

	# 已取得捕获后失焦，迟到的释放不能提交本轮预览。
	assert_gt(
		parent.begin_placement(&"tower", bounds),
		0
	)
	viewport.push_input(down, true)
	assert_true(_canvas_has_capture(parent))
	child.grab_focus()
	assert_false(_canvas_has_capture(parent))
	viewport.push_input(up, true)
	assert_eq(
		history.size(),
		4
	)
	assert_true(parent.has_active_placement())

	policy.consume_handled_events = true
	assert_true(child.set_input_policy(policy))
	viewport.push_input(down, true)
	viewport.push_input(up, true)
	assert_eq(
		history.size(),
		4
	)
	assert_true(parent.has_active_placement())


func test_manual_routes_and_wheel_respect_the_canvas_processing_mode() -> void:
	var parent: Node = Node.new()
	add_child_autofree(parent)
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	parent.add_child(canvas)
	canvas.size = Vector2(200, 200)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var down: InputEvent = _contact_at(
		false,
		110,
		true
	)
	var up: InputEvent = _contact_at(
		false,
		120,
		false
	)
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		Vector2(100, 100),
		true
	)
	assert_eq(
		canvas.handle_input_event(down),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	parent.process_mode = Node.PROCESS_MODE_DISABLED
	assert_false(_canvas_has_capture(canvas))
	assert_eq(
		canvas.handle_input_event(down),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.handle_screen_input_event(down),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		GFVariantData.get_option_int(
			_resolve_wheel_from_current_view(canvas, wheel),
			"disposition"
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	parent.process_mode = Node.PROCESS_MODE_PAUSABLE
	assert_eq(
		canvas.handle_screen_input_event(up),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.handle_screen_input_event(down),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	var paused: bool = get_tree().paused
	get_tree().paused = true
	assert_false(_canvas_has_capture(canvas))
	assert_eq(
		canvas.handle_input_event(down),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	canvas.process_mode = Node.PROCESS_MODE_WHEN_PAUSED
	assert_eq(
		canvas.handle_input_event(down),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(up),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	get_tree().paused = paused


func _canvas_has_capture(canvas: GFSpatialCanvas2D) -> bool:
	return GFVariantData.get_option_bool(
		canvas.get_debug_snapshot(),
		"input_active"
	)


func test_delivery_boundary_gestures_obey_the_original_projection_and_apply_once() -> void:
	for pan: bool in [true, false]:
		for mode: String in [
			"direct",
			"forward",
			"restore",
			"invalidate",
		]:
			var host: Control = Control.new()
			host.size = Vector2(400, 400)
			host.mouse_filter = Control.MOUSE_FILTER_IGNORE
			add_child(host)
			var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
			canvas.size = Vector2(200, 200)
			host.add_child(canvas)
			var received: Array[String] = []
			var _connected: int = canvas.gui_input.connect(
				func(local: InputEvent) -> void:
					if local is InputEventGesture:
						received.append(local.get_class())
						if mode == "restore":
							host.scale = Vector2.ONE
						elif mode == "invalidate":
							host.scale = Vector2.ONE * 0.001
						elif mode == "forward":
							var _result: int = canvas.handle_input_event(local)
			)
			await get_tree().process_frame
			var event: InputEventGesture
			if pan:
				var motion: InputEventPanGesture = InputEventPanGesture.new()
				motion.delta = Vector2(12, -8)
				event = motion
			else:
				var pinch: InputEventMagnifyGesture = InputEventMagnifyGesture.new()
				pinch.factor = 2.0
				event = pinch
			if mode == "restore":
				host.scale = Vector2.ONE * 0.001
			event.position = canvas.get_global_transform_with_canvas() * Vector2(100, 100)
			get_viewport().push_input(event, true)
			assert_eq(
				received,
				[event.get_class()],
				mode
			)
			var apply: bool = mode == "direct" or mode == "forward"
			assert_eq(
				canvas.get_zoom(),
				2.0 if not pan and apply else 1.0,
				mode
			)
			assert_eq(
				canvas.get_world_center(),
				Vector2(-12, 8) if pan and apply else Vector2.ZERO,
				mode
			)
			host.free()


func test_projection_contract_gui_and_screen_agree_on_unavailable_positions() -> void:
	for gui: bool in [false, true]:
		for mouse: bool in [false, true]:
			for finish: String in [
				"release",
				"recover",
				"escape",
			]:
				await _check_projection_route(
					gui,
					mouse,
					finish
				)
			if gui:
				await _check_projection_route(
					true,
					mouse,
					"callback"
				)


func _check_projection_route(
	gui: bool,
	mouse: bool,
	finish: String
) -> void:
	var host: Control = Control.new()
	host.size = Vector2(400, 400)
	host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(host)
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(200, 200)
	host.add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var previews: Array[float] = []
	var history: Array[float] = []
	var _preview: int = canvas.placement_preview_changed.connect(
		func(op: Dictionary) -> void:
			previews.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	var _history: int = canvas.history_operation_requested.connect(
		func(op: Dictionary) -> void:
			history.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	await get_tree().process_frame
	assert_gt(
		canvas.begin_placement(
			&"tower",
			Rect2(
				0,
				0,
				2,
				2
			)
		),
		0
	)
	var start: Vector2 = Vector2(110, 100)
	var middle: Vector2 = Vector2(118, 100)
	var end: Vector2 = Vector2(120, 100)
	var down: InputEvent = _touch_event(
		3,
		true,
		start
	)
	var move: InputEvent = _touch_drag_event(3, middle)
	var up: InputEvent = _touch_event(
		3,
		false,
		end
	)
	if mouse:
		down = _mouse_button(
			MOUSE_BUTTON_LEFT,
			start,
			true
		)
		var motion: InputEventMouseMotion = InputEventMouseMotion.new()
		motion.position = middle
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		move = motion
		up = _mouse_button(
			MOUSE_BUTTON_LEFT,
			end,
			false
		)
	var viewport: Viewport = get_viewport()
	if gui:
		viewport.push_input(down, true)
	else:
		var _started: int = canvas.handle_screen_input_event(down)
	assert_true(_canvas_has_capture(canvas))
	host.scale = Vector2.ONE * 0.001
	if gui:
		viewport.push_input(move, true)
	else:
		var _moved: int = canvas.handle_screen_input_event(move)
	assert_eq(
		previews,
		[10.0]
	)
	if finish == "escape":
		# 键盘按焦点派发。触摸按下本身不要求画布抢占焦点。
		if gui:
			canvas.grab_focus()
			viewport.push_input(
				_key_event(KEY_ESCAPE),
				true
			)
		else:
			assert_eq(
				canvas.handle_screen_input_event(_key_event(KEY_ESCAPE)),
				GFSpatialCanvas2D.InputDisposition.CONSUMED
			)
		assert_false(canvas.has_active_placement())
	if finish == "callback":
		var _restore: int = canvas.gui_input.connect(
			func(event: InputEvent) -> void:
				if not event.is_pressed():
					host.scale = Vector2.ONE
		)
	elif finish != "release":
		host.scale = Vector2.ONE
	if gui:
		viewport.push_input(up, true)
	else:
		var _released: int = canvas.handle_screen_input_event(up)
	assert_false(_canvas_has_capture(canvas))
	if finish == "callback":
		assert_eq(host.scale, Vector2.ONE)
	assert_eq(
		history,
		[20.0] if finish == "recover" else []
	)
	assert_eq(
		previews,
		[10.0, 20.0] if finish == "recover" else [10.0]
	)
	host.free()


func test_contact_lifetime_observes_motion_before_projection() -> void:
	for mode: String in [
		"touch",
		"emulated",
		"touch_as_mouse",
	]:
		for outcome: String in [
			"restored",
			"unlocated",
			"repeat_after_motion",
			"foreign_motion",
		]:
			_check_unprojected_touch(mode, outcome)


func test_contact_lifetime_matches_active_pointer_set_across_projection_changes() -> void:
	for simulated: bool in [false, true]:
		for seed_value: int in [
			17,
			91,
			241,
		]:
			_check_contact_sequence(seed_value, simulated)


func _check_contact_sequence(seed_value: int, simulated: bool) -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = seed_value
	var host: Control = Control.new()
	add_child(host)
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(200, 200)
	host.add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.PAN
	policy.touch_multi_pan_enabled = true
	policy.touch_multi_zoom_enabled = true
	assert_true(canvas.set_input_policy(policy))
	var active: Dictionary[int, Vector2] = {}
	var device: int = InputEvent.DEVICE_ID_EMULATION if simulated else 3
	var mouse: InputEventMouseButton = _mouse_button_for_device(
		MOUSE_BUTTON_MIDDLE,
		Vector2(100, 100),
		true,
		7
	)
	for step: int in 54:
		var id: int = rng.randi_range(0, 2)
		var projected: bool = rng.randi_range(0, 2) != 0
		var foreign: bool = rng.randi_range(0, 6) == 0
		var down: bool = rng.randi_range(0, 1) == 1
		if step % 9 < 3:
			# 每轮强制走双指减为单指，交换离开的手指并扰动其余事件。
			id = step % 9 if step % 9 < 2 else floori(step / 9.0) % 2
			projected = step % 9 < 2
			foreign = false
			down = projected
		if step % 9 == 8:
			canvas.cancel_input_capture()
			active.clear()
			assert_false(_canvas_has_capture(canvas))
			continue
		var position: Vector2 = active.get(
			id,
			Vector2(
				80 + 40 * id,
				100
			)
		)
		var event: InputEventScreenTouch = _touch_event_for_device(
			id,
			down,
			position,
			4 if foreign else device
		)
		host.scale = Vector2.ONE if projected else Vector2.ONE * 0.001
		if not foreign or active.is_empty():
			if active.is_empty():
				event.device = device
			if down and projected:
				active[id] = position
			elif not down:
				var _removed: bool = active.erase(id)
		var _handled: int = canvas.handle_screen_input_event(event, simulated)
		var context: String = (
			"seed=%d step=%d simulated=%s"
			% [
				seed_value,
				step,
				simulated,
			]
		)
		assert_eq(
			_canvas_has_capture(canvas),
			not active.is_empty(),
			context
		)
		if active.is_empty():
			continue
		host.scale = Vector2.ONE
		assert_eq(
			canvas.handle_screen_input_event(mouse),
			GFSpatialCanvas2D.InputDisposition.IGNORED,
			context
		)
		var remaining: int = active.keys()[0]
		var before: Vector2 = canvas.get_world_center()
		var zoom: float = canvas.get_zoom()
		active[remaining] += Vector2(10, 0)
		var move: InputEventScreenDrag = _touch_drag_event_for_device(
			remaining,
			active[remaining],
			device
		)
		assert_eq(
			canvas.handle_screen_input_event(move, simulated),
			GFSpatialCanvas2D.InputDisposition.CONSUMED,
			context
		)
		if active.size() == 1:
			assert_almost_eq(
				canvas.get_world_center().x - before.x,
				-10.0 / zoom,
				0.001,
				context
			)
	host.free()


func test_screen_end_without_projection_releases_only_the_owner() -> void:
	for mode: String in [
		"touch",
		"emulated",
		"touch_as_mouse",
	]:
		for finish: String in [
			"cancel",
			"release",
			"replay",
			"late_replay",
			"different",
		]:
			_check_unprojected_touch(mode, finish)


func _check_unprojected_touch(mode: String, finish: String) -> void:
	var host: Control = Control.new()
	add_child(host)
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(200, 200)
	host.add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.touch_enabled = mode != "touch_as_mouse"
	assert_true(canvas.set_input_policy(policy))
	var history: Array[float] = []
	var _connection: int = canvas.history_operation_requested.connect(
		func(op: Dictionary) -> void:
			history.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	var _session: int = canvas.begin_placement(
		&"tile",
		Rect2(
			0,
			0,
			2,
			2
		)
	)
	var simulated: bool = mode == "emulated"
	var device: int = InputEvent.DEVICE_ID_EMULATION if simulated else 3
	var start: Vector2 = Vector2(110, 100)
	if mode == "touch_as_mouse":
		var copy: InputEventMouseButton = _mouse_button_for_device(
			MOUSE_BUTTON_LEFT,
			start,
			true,
			InputEvent.DEVICE_ID_EMULATION
		)
		var _offered: int = canvas.handle_screen_input_event(copy)
	var touch: InputEventScreenTouch = _touch_event_for_device(
		0,
		true,
		start,
		device
	)
	var _press: int = canvas.handle_screen_input_event(touch, simulated)
	var drag: InputEventScreenDrag = _touch_drag_event_for_device(
		0,
		Vector2(116, 100),
		device
	)
	var _move: int = canvas.handle_screen_input_event(drag, simulated)
	var replay: bool = finish == "replay" or finish == "late_replay"
	if finish == "late_replay":
		host.scale = Vector2.ONE * 0.001
	var motion: bool = finish in [
		"restored",
		"unlocated",
		"repeat_after_motion",
		"foreign_motion",
	]
	if (
		replay
		or finish == "different"
		or motion
	):
		touch.long_press = true
		var _repeat: int = canvas.handle_screen_input_event(touch, simulated)
	host.scale = Vector2.ONE * 0.001
	if motion:
		drag.device = 4 if finish == "foreign_motion" else device
		drag.position.x = 128
		var _out: int = canvas.handle_screen_input_event(drag, simulated)
		if finish == "repeat_after_motion":
			var _repeat_after: int = canvas.handle_screen_input_event(touch, simulated)
		else:
			drag.position = start
			var _back: int = canvas.handle_screen_input_event(drag, simulated)
		if finish == "restored":
			host.scale = Vector2.ONE
		replay = finish == "foreign_motion"
	touch.pressed = false
	touch.canceled = finish == "cancel"
	touch.index = 1
	assert_eq(
		canvas.handle_screen_input_event(touch, simulated),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	touch.index = 0
	touch.device = 4
	assert_eq(
		canvas.handle_screen_input_event(touch),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_true(_canvas_has_capture(canvas))
	touch.device = device
	if finish == "different":
		touch.position.x += 20
	assert_eq(
		canvas.handle_screen_input_event(touch, simulated),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_false(_canvas_has_capture(canvas))
	var expected: Array[float] = []
	if replay:
		expected.append(16.0)
	elif finish == "restored":
		expected.append(10.0)
	assert_eq(
		history,
		expected,
		"%s / %s"
		% [mode, finish]
	)
	host.scale = Vector2.ONE
	if not canvas.has_active_placement():
		var _next: int = canvas.begin_placement(
			&"next",
			Rect2(
				0,
				0,
				2,
				2
			)
		)
	var button: InputEventMouseButton = _mouse_button_for_device(
		MOUSE_BUTTON_LEFT,
		Vector2(130, 100),
		true,
		5
	)
	assert_eq(
		canvas.handle_screen_input_event(button),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	button.pressed = false
	button.position.x += 10
	var _released: int = canvas.handle_screen_input_event(button)
	assert_false(_canvas_has_capture(canvas))
	expected.append(40.0)
	assert_eq(
		history,
		expected,
		"%s / %s after next device"
		% [mode, finish]
	)
	host.free()


func test_screen_end_without_projection_cancels_mouse_pan_and_selection() -> void:
	for button: MouseButton in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE]:
		var canvas: GFSpatialCanvas2D = _make_canvas()
		var event: InputEventMouseButton = _mouse_button_for_device(
			button,
			Vector2(100, 100),
			true,
			3
		)
		var _start: int = canvas.handle_screen_input_event(event)
		assert_true(_canvas_has_capture(canvas))
		canvas.scale = Vector2.ONE * 0.001
		event.pressed = false
		event.button_index = MOUSE_BUTTON_RIGHT
		var _foreign: int = canvas.handle_screen_input_event(event)
		assert_true(_canvas_has_capture(canvas))
		event.button_index = button
		assert_eq(
			canvas.handle_screen_input_event(event),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)
		assert_false(_canvas_has_capture(canvas))


func test_gui_delivery_respects_subclass_routing_without_requiring_consumption() -> void:
	var mouse_copy: bool = Input.is_emulating_mouse_from_touch()
	var touch_copy: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = false
	Input.emulate_touch_from_mouse = false
	for mouse: bool in [true, false]:
		for mode: String in [
			"default",
			"skip_move",
			"forward",
			"skip",
			"consume",
		]:
			await _exercise_gui_delivery(mouse, mode)
	Input.emulate_mouse_from_touch = mouse_copy
	Input.emulate_touch_from_mouse = touch_copy


func _exercise_gui_delivery(mouse: bool, mode: String) -> void:
	var parent: Control = Control.new()
	parent.mouse_filter = Control.MOUSE_FILTER_PASS
	parent.size = Vector2(200, 200)
	add_child(parent)
	var canvas: RoutingCanvas = RoutingCanvas.new()
	canvas.size = parent.size
	canvas.mode = mode
	parent.add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.consume_handled_events = false
	assert_true(canvas.set_input_policy(policy))
	var previews: Array[float] = []
	var history: Array[float] = []
	var bubbled: Array[String] = []
	var _preview: int = canvas.placement_preview_changed.connect(
		func(op: Dictionary) -> void:
			previews.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	var _history: int = canvas.history_operation_requested.connect(
		func(op: Dictionary) -> void:
			history.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	var _bubble: int = parent.gui_input.connect(
		func(event: InputEvent) -> void:
			if event is InputEventMouseMotion or event is InputEventScreenDrag:
				bubbled.append("move")
			elif event is InputEventMouseButton or event is InputEventScreenTouch:
				bubbled.append("down" if event.is_pressed() else "up")
	)
	assert_gt(
		canvas.begin_placement(
			&"tower",
			Rect2(
				0,
				0,
				1,
				1
			)
		),
		0
	)
	await get_tree().process_frame
	var start: Vector2 = Vector2(100, 100)
	var middle: Vector2 = start + Vector2(10, 0)
	var finish: Vector2 = start + Vector2(20, 0)
	if mouse:
		var down: InputEventMouseButton = _mouse_button(
			MOUSE_BUTTON_LEFT,
			start,
			true
		)
		down.button_mask = MOUSE_BUTTON_MASK_LEFT
		await _dispatch_pointer(down)
		var motion: InputEventMouseMotion = InputEventMouseMotion.new()
		motion.position = middle
		motion.relative = middle - start
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		await _dispatch_pointer(motion)
		await _dispatch_pointer(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				finish,
				false
			)
		)
	else:
		await _dispatch_pointer(
			_touch_event(
				3,
				true,
				start
			)
		)
		await _dispatch_pointer(_touch_drag_event(3, middle))
		await _dispatch_pointer(
			_touch_event(
				3,
				false,
				finish
			)
		)
	var expected: Array[float] = [0.0]
	if mode != "skip" and mode != "skip_move":
		expected.append(10.0)
	var commits: Array[float] = []
	if mode != "skip" and mode != "consume":
		expected.append(20.0)
		commits.append(20.0)
	assert_eq(
		canvas.arrivals,
		[
			"down",
			"move",
			"up",
		],
		mode
	)
	assert_eq(
		previews,
		expected,
		mode
	)
	assert_eq(
		history,
		commits,
		mode
	)
	assert_eq(
		bubbled,
		["down", "move"] if mode == "consume" else [
			"down",
			"move",
			"up",
		],
		mode
	)
	parent.free()
	await get_tree().process_frame


# 在父节点手动路由漏出 GUI 区域的坐标。只有按下时选定该路由的捕获才应收到后续转发。
class PlacementRouter extends Node:
	var canvas: GFSpatialCanvas2D
	var forwarded: Array[float] = []
	var gui_press: InputEvent


	func remember_press(event: InputEvent) -> void:
		if event.is_pressed():
			gui_press = event


	func forward(event: InputEvent) -> void:
		var sample: InputEvent = event if event == gui_press else event.xformed_by(
			Transform2D(
				0,
				Vector2(-390, 0)
			)
		)
		var point: Vector2 = sample.get(&"position")
		forwarded.append(point.x)
		var disposition: int = canvas.handle_input_event(sample) if gui_press != null else canvas.handle_screen_input_event(sample)
		if disposition == GFSpatialCanvas2D.InputDisposition.CONSUMED:
			get_viewport().set_input_as_handled()


	func _unhandled_input(event: InputEvent) -> void:
		if forwarded.is_empty():
			return
		if (
			event is InputEventScreenTouch
			or event is InputEventScreenDrag
			or event is InputEventMouse
		):
			forward(event)


func test_gui_callback_cannot_give_recovery_to_a_new_manual_capture() -> void:
	for mouse: bool in [false, true]:
		for reuse: bool in [false, true]:
			await _exercise_manual_handoff(mouse, reuse)


func _exercise_manual_handoff(mouse: bool, reuse: bool) -> void:
	var route: PlacementRouter = PlacementRouter.new()
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(200, 200)
	route.canvas = canvas
	if reuse:
		# 同一轮分派中将原按下对象重新用作手动局部输入，不能再次取得 GUI 补收权。
		var _remember: int = canvas.gui_input.connect(route.remember_press)
	route.add_child(canvas)
	add_child(route)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var history: Array[Vector2] = []
	var _recorded: int = canvas.history_operation_requested.connect(
		func(operation: Dictionary) -> void:
			history.append(GFVariantData.get_option_vector2(operation, "world_position"))
	)
	var bounds: Rect2 = Rect2(Vector2.ZERO, Vector2.ONE)
	var _started: int = canvas.placement_committed.connect(
		func(_report: Dictionary) -> void:
			canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
			assert_gt(
				canvas.begin_placement(&"manual", bounds),
				0
			)
			route.forward(
				route.gui_press if reuse else _contact_at(
					mouse,
					500,
					true
				)
			),
		CONNECT_ONE_SHOT
	)
	await get_tree().process_frame
	assert_gt(
		canvas.begin_placement(&"gui", bounds),
		0
	)
	var viewport: Viewport = canvas.get_viewport()
	viewport.push_input(
		_contact_at(
			mouse,
			110,
			true
		),
		true
	)
	viewport.push_input(
		_contact_at(
			mouse,
			115,
			false
		),
		true
	)
	await get_tree().process_frame
	if mouse:
		var move: InputEventMouseMotion = InputEventMouseMotion.new()
		move.position = Vector2(510, 100)
		move.button_mask = MOUSE_BUTTON_MASK_LEFT
		viewport.push_input(move, true)
	else:
		viewport.push_input(
			_touch_drag_event(
				3,
				Vector2(510, 100)
			),
			true
		)
	viewport.push_input(
		_contact_at(
			mouse,
			520,
			false
		),
		true
	)
	assert_eq(
		route.forwarded,
		[
			110.0,
			120.0,
			130.0,
		]
	)
	assert_eq(
		history,
		[Vector2(15, 0), Vector2(30, 0)]
	)
	assert_false(canvas.has_active_placement())
	route.free()


func _contact_at(
	mouse: bool,
	x: float,
	down: bool
) -> InputEvent:
	var point: Vector2 = Vector2(x, 100)
	if mouse:
		return _mouse_button(
			MOUSE_BUTTON_LEFT,
			point,
			down
		)
	return _touch_event(
		3,
		down,
		point
	)


class ReleaseRouter extends Node:
	var handoff: Callable


	func _input(event: InputEvent) -> void:
		if not event is InputEventScreenTouch and not event is InputEventMouseButton:
			return
		if handoff.is_valid() and not event.is_pressed():
			var next: Callable = handoff
			handoff = Callable()
			next.call()


func test_gui_upstream_handoff_consumes_release_or_defers_press_in_either_order() -> void:
	var viewport: Viewport = get_viewport()
	var picking: bool = viewport.physics_object_picking
	viewport.physics_object_picking = false
	for mouse: bool in [false, true]:
		for upstream: bool in [false, true]:
			for deferred: bool in [false, true]:
				await _exercise_upstream_handoff(
					mouse,
					upstream,
					deferred
				)
	viewport.physics_object_picking = picking


func _exercise_upstream_handoff(
	mouse: bool,
	upstream: bool,
	deferred: bool
) -> void:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(200, 200)
	var router: ReleaseRouter = ReleaseRouter.new()
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.consume_handled_events = false
	assert_true(canvas.set_input_policy(policy))
	if not upstream:
		add_child(router)
	add_child(canvas)
	if upstream:
		add_child(router)
	await get_tree().process_frame
	var history: Array[float] = []
	var _record: int = canvas.history_operation_requested.connect(
		func(op: Dictionary) -> void:
			assert_eq(
				GFVariantData.get_option_string_name(op, "type_id"),
				&"B"
			)
			history.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	var viewport: Viewport = get_viewport()
	var bounds: Rect2 = Rect2(Vector2.ZERO, Vector2.ONE)
	assert_gt(
		canvas.begin_placement(&"A", bounds),
		0
	)
	var first: InputEvent = _contact_at(
		mouse,
		105,
		true
	)
	viewport.push_input(first, true)
	router.handoff = func() -> void:
		var _cancelled: Dictionary = canvas.cancel_placement()
		assert_gt(
			canvas.begin_placement(&"B", bounds),
			0
		)
		var next: InputEvent = _contact_at(
			mouse,
			150,
			true
		)
		if deferred:
			viewport.push_input.call_deferred(next, true)
		else:
			viewport.push_input(next, true)
			viewport.set_input_as_handled()
	for x: int in [115, 170]:
		var release: InputEvent = _contact_at(
			mouse,
			x,
			false
		)
		viewport.push_input(release, true)
		await get_tree().process_frame
		if x == 115:
			assert_true(history.is_empty())
			assert_true(
				GFVariantData.get_option_bool(
					canvas.get_debug_snapshot(),
					"input_active"
				)
			)
	assert_eq(
		history,
		[70.0]
	)
	canvas.free()
	router.free()


func test_gui_delivery_cannot_edit_or_commit_a_new_capture_started_in_the_signal() -> void:
	for mouse: bool in [false, true]:
		for mode: String in [
			"manual",
			"nested_gui",
			"forward_up",
			"forward_in_signal",
			"drag",
			"cancel",
		]:
			await _exercise_gui_signal_handoff(mouse, mode)


func _exercise_gui_signal_handoff(mouse: bool, mode: String) -> void:
	var canvas: RoutingCanvas = RoutingCanvas.new()
	canvas.size = Vector2(200, 200)
	canvas.mode = mode
	var viewport: Viewport = get_viewport()
	var bounds: Rect2 = Rect2(Vector2.ZERO, Vector2.ONE)
	var previews: Array[float] = []
	var history: Array[float] = []
	var _preview: int = canvas.placement_preview_changed.connect(
		func(op: Dictionary) -> void:
			previews.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	var _record: int = canvas.history_operation_requested.connect(
		func(op: Dictionary) -> void:
			assert_eq(
				GFVariantData.get_option_string_name(op, "type_id"),
				&"B"
			)
			history.append(GFVariantData.get_option_vector2(op, "world_position").x)
	)
	var handoff: Callable = func(event: InputEvent) -> void:
		if event.is_pressed():
			return
		var _cancelled: Dictionary = canvas.cancel_placement()
		assert_gt(
			canvas.begin_placement(&"B", bounds),
			0
		)
		var press: InputEvent = _contact_at(
			mouse,
			150,
			true
		)
		if mode == "nested_gui":
			viewport.push_input(press, true)
		else:
			var _handled: int = canvas.handle_input_event(press)
		if mode == "forward_in_signal":
			assert_eq(
				canvas.handle_input_event(event),
				GFSpatialCanvas2D.InputDisposition.IGNORED
			)
	# 场景信号可以先于 _ready 连接，也可在捕获期间连接。
	if mode == "forward_in_signal":
		var _connected: int = canvas.gui_input.connect(handoff)
	add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.consume_handled_events = false
	assert_true(canvas.set_input_policy(policy))
	await get_tree().process_frame
	assert_gt(
		canvas.begin_placement(&"A", bounds),
		0
	)
	var press_a: InputEvent = _contact_at(
		mouse,
		105,
		true
	)
	viewport.push_input(press_a, true)
	if mode != "forward_in_signal":
		var _connected: int = canvas.gui_input.connect(handoff, CONNECT_ONE_SHOT)
	var old: InputEvent = _contact_at(
		mouse,
		115,
		false
	)
	if mode == "drag":
		if mouse:
			var motion: InputEventMouseMotion = InputEventMouseMotion.new()
			motion.position = Vector2(115, 100)
			motion.button_mask = MOUSE_BUTTON_MASK_LEFT
			old = motion
		else:
			old = _touch_drag_event(
				3,
				Vector2(115, 100)
			)
	elif mode == "cancel":
		if mouse:
			(old as InputEventMouseButton).canceled = true
		else:
			(old as InputEventScreenTouch).canceled = true
	viewport.push_input(old, true)
	assert_eq(
		previews,
		[5.0, 50.0],
		mode
	)
	assert_true(
		history.is_empty(),
		mode
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		),
		mode
	)
	var release: InputEvent = _contact_at(
		mouse,
		170,
		false
	)
	if mode == "nested_gui":
		viewport.push_input(release, true)
	else:
		var _handled: int = canvas.handle_input_event(release)
	assert_eq(
		history,
		[70.0],
		mode
	)
	canvas.free()


func test_gui_press_invalidated_in_signal_cannot_restore_capture_after_cleanup() -> void:
	for mouse: bool in [false, true]:
		for mode: String in [
			"hide",
			"hide_show",
			"disable_parent",
			"disable_enable",
			"cancel",
			"exit_enter",
		]:
			await _exercise_gui_press_reset(mouse, mode)


func _exercise_gui_press_reset(mouse: bool, mode: String) -> void:
	var parent: Node = Node.new()
	add_child(parent)
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(200, 200)
	parent.add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var history: Array[Dictionary] = []
	var previews: Array[Dictionary] = []
	var _record: int = canvas.history_operation_requested.connect(history.append)
	var _preview: int = canvas.placement_preview_changed.connect(previews.append)
	await get_tree().process_frame
	var bounds: Rect2 = Rect2(Vector2.ZERO, Vector2.ONE)
	assert_gt(
		canvas.begin_placement(&"tower", bounds),
		0
	)
	var invalidate: Callable = func(_event: InputEvent) -> void:
		match mode:
			"hide":
				canvas.hide()
			"hide_show":
				canvas.hide()
				canvas.show()
			"disable_parent":
				parent.process_mode = Node.PROCESS_MODE_DISABLED
			"disable_enable":
				canvas.set_input_enabled(false)
				canvas.set_input_enabled(true)
			"cancel":
				canvas.cancel_input_capture()
			"exit_enter":
				parent.remove_child(canvas)
				parent.add_child(canvas)
	var _reset: int = canvas.gui_input.connect(invalidate, CONNECT_ONE_SHOT)
	var viewport: Viewport = get_viewport()
	var down: InputEvent = _contact_at(
		mouse,
		110,
		true
	)
	viewport.push_input(down, true)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		),
		mode
	)
	assert_true(
		previews.is_empty(),
		mode
	)
	parent.process_mode = Node.PROCESS_MODE_INHERIT
	canvas.show()
	var up: InputEvent = _contact_at(
		mouse,
		120,
		false
	)
	viewport.push_input(up, true)
	assert_true(
		history.is_empty(),
		mode
	)
	# 真实的下一次按下仍能完成放置，同一事件对象可以再次投递。
	viewport.push_input(down, true)
	viewport.push_input(up, true)
	assert_eq(
		history.size(),
		1,
		mode
	)
	parent.free()


class EnableOnPress extends Node:
	var canvas: GFSpatialCanvas2D
	var nested: InputEventScreenTouch


	func _input(event: InputEvent) -> void:
		if event is InputEventScreenTouch and event.is_pressed():
			canvas.set_input_enabled(true)
			if nested != null:
				var outside: InputEventScreenTouch = nested
				nested = null
				get_viewport().push_input(outside, true)


func test_gui_late_enable_and_partial_forwarding_keep_one_touch_frame() -> void:
	var mouse_copy: bool = Input.is_emulating_mouse_from_touch()
	var touch_copy: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = false
	Input.emulate_touch_from_mouse = false
	for mode: String in [
		"late",
		"forward",
		"forward_up",
		"late_transform",
		"late_child",
		"late_nested",
		"late_nested_long",
	]:
		for fresh: bool in [false, true]:
			await _exercise_gui_replay(mode, fresh)
	Input.emulate_mouse_from_touch = mouse_copy
	Input.emulate_touch_from_mouse = touch_copy


func _exercise_gui_replay(mode: String, fresh: bool) -> void:
	var opener: EnableOnPress = EnableOnPress.new()
	add_child(opener)
	var canvas: GFSpatialCanvas2D
	if mode.begins_with("late"):
		canvas = GFSpatialCanvas2D.new()
		canvas.set_input_enabled(false)
	else:
		var custom: RoutingCanvas = RoutingCanvas.new()
		custom.mode = mode
		canvas = custom
	opener.canvas = canvas
	canvas.size = Vector2(200, 200)
	add_child(canvas)
	var scaled_child: bool = mode == "late_child"
	if scaled_child:
		# 100 在缩放子控件中往返后会变为 100.000007629395，局部值不能替代原始触点。
		var child: Control = Control.new()
		child.size = canvas.size
		child.scale = Vector2(1.5, 1.5)
		child.mouse_filter = Control.MOUSE_FILTER_PASS
		canvas.add_child(child)
		assert_true(
			canvas.configure_grid(
				Vector2.ZERO,
				Vector2(16, 16)
			)
		)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.consume_handled_events = false
	assert_true(canvas.set_input_policy(policy))
	var previews: Array[Vector2] = []
	var history: Array[Vector2] = []
	var _preview: int = canvas.placement_preview_changed.connect(
		func(op: Dictionary) -> void:
			previews.append(GFVariantData.get_option_vector2(op, "world_position"))
	)
	var _history: int = canvas.history_operation_requested.connect(
		func(op: Dictionary) -> void:
			history.append(GFVariantData.get_option_vector2(op, "world_position"))
	)
	assert_gt(
		canvas.begin_placement(
			&"tower",
			Rect2(
				0,
				0,
				1,
				1
			),
			{ "snap_to_grid": scaled_child }
		),
		0
	)
	if mode == "late_transform":
		canvas.position = Vector2(11.41, 2.8)
		canvas.scale = Vector2(1.15, 1.217)
		canvas.rotation = 0.084
		var _moved: int = canvas.placement_preview_changed.connect(
			func(_op: Dictionary) -> void:
				canvas.position.x = 15.17
				canvas.rotation = 0.11,
			CONNECT_ONE_SHOT
		)
	await get_tree().process_frame
	var start: Vector2 = Vector2(100, 100)
	var end: Vector2 = Vector2(132, 100) if fresh else start
	var viewport: Viewport = canvas.get_viewport()
	var picking: bool = viewport.physics_object_picking
	if mode.begins_with("late_nested"):
		# 嵌套的画布外事件未被消费，外层按下仍会送达 GUI。
		viewport.physics_object_picking = false
		opener.nested = _touch_event(
			3,
			true,
			Vector2(500, 100)
		)
		opener.nested.long_press = mode == "late_nested_long"
	await _dispatch_pointer(
		_touch_event(
			3,
			true,
			start
		)
	)
	viewport.physics_object_picking = picking
	await _dispatch_pointer(
		_touch_drag_event(
			3,
			Vector2(116, 100)
		)
	)
	var preview: Vector2 = GFVariantData.get_option_vector2(
		canvas.get_placement_snapshot(),
		"world_position"
	)
	var repeated: InputEventScreenTouch = _touch_event(
		3,
		true,
		start
	)
	repeated.long_press = true
	await _dispatch_pointer(repeated)
	var up: InputEventScreenTouch = _touch_event(
		3,
		false,
		end
	)
	up.long_press = true
	await _dispatch_pointer(up)
	var expected: Vector2 = canvas.canvas_to_world(canvas.get_global_transform_with_canvas().affine_inverse() * end) if fresh else preview
	assert_eq(
		history,
		[expected],
		mode
	)
	assert_eq(
		previews.size(),
		3 if fresh else 2,
		mode
	)
	if mode != "late_transform":
		assert_eq(
			preview,
			Vector2(16, 0),
			mode
		)
	canvas.free()
	opener.free()
	await get_tree().process_frame


class PlacementHandoff extends Control:
	var replace: Callable


	func _gui_input(event: InputEvent) -> void:
		if not event is InputEventMouseButton and not event is InputEventScreenTouch:
			return
		var point: Vector2 = event.get("position")
		if event.is_pressed():
			return
		if point.x == 115 and replace.is_valid():
			var run: Callable = replace
			replace = Callable()
			run.call()
		elif point.x in [115.0, 190.0]:
			accept_event()


func test_gui_nested_release_requires_one_unambiguous_delivery() -> void:
	var viewport: Viewport = get_viewport()
	var picking: bool = viewport.physics_object_picking
	viewport.physics_object_picking = false
	for mouse: bool in [false, true]:
		for mode: String in [
			"outside",
			"same_place",
			"reuse",
			"accepted",
			"native_ambiguous",
		]:
			await _exercise_nested_release(mouse, mode)
	viewport.physics_object_picking = picking


func _exercise_nested_release(mouse: bool, mode: String) -> void:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(200, 200)
	var child: PlacementHandoff = PlacementHandoff.new()
	child.size = canvas.size
	child.mouse_filter = Control.MOUSE_FILTER_PASS
	canvas.add_child(child)
	add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.consume_handled_events = false
	assert_true(canvas.set_input_policy(policy))
	await get_tree().process_frame
	var history: Array = []
	var _connected: int = canvas.history_operation_requested.connect(
		func(operation: Dictionary) -> void:
			var world: Vector2 = operation.world_position
			var kind: StringName = operation.type_id
			assert_eq(kind, &"B")
			history.append(world.x)
	)
	var viewport: Viewport = canvas.get_viewport()
	var bounds: Rect2 = Rect2(
		0,
		0,
		2,
		2
	)
	var _first: int = canvas.begin_placement(&"A", bounds)
	viewport.push_input(
		_handoff_event(
			mouse,
			105,
			true
		),
		true
	)
	var release: InputEvent = _handoff_event(
		mouse,
		115,
		false
	)
	release.set_meta(&"caller", "keep")
	child.replace = func() -> void:
		var _cancelled: Dictionary = canvas.cancel_placement()
		var _second: int = canvas.begin_placement(&"B", bounds)
		var down: InputEvent = _handoff_event(
			mouse,
			150,
			true
		)
		var x: int = 115 if mode == "same_place" else 190
		if mode == "accepted":
			x = 175
		var up: InputEvent = release if mode == "reuse" else _handoff_event(
			mouse,
			x,
			false
		)
		if mode == "native_ambiguous":
			viewport.push_input(down, true)
			viewport.push_input(up, true)
		else:
			GFVirtualInputBridge.push_viewport_input(
				viewport,
				down,
				true
			)
			GFVirtualInputBridge.push_viewport_input(
				viewport,
				up,
				true
			)
		var action: InputEventAction = InputEventAction.new()
		action.action = &"ui_accept"
		viewport.push_input(action, true)
	viewport.push_input(release, true)
	assert_eq(
		release.get_meta_list(),
		[&"caller"]
	)
	assert_eq(
		history,
		[75.0] if mode == "accepted" else [],
		mode
	)
	viewport.push_input(
		_handoff_event(
			mouse,
			170,
			false
		),
		true
	)
	assert_eq(
		history,
		[75.0] if mode == "accepted" else [70.0],
		mode
	)
	canvas.free()


func _handoff_event(
	mouse: bool,
	x: int,
	pressed: bool
) -> InputEvent:
	var point: Vector2 = Vector2(x, 100)
	var event: InputEvent
	if mouse:
		var button: InputEventMouseButton = _mouse_button(
			MOUSE_BUTTON_LEFT,
			point,
			pressed
		)
		button.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		button.global_position = point
		event = button
	else:
		event = _touch_event(
			3,
			pressed,
			point
		)
	event.device = 5
	return event


func test_gui_reusing_an_input_object_cannot_resubmit_an_ignored_release() -> void:
	var canvas: RoutingCanvas = RoutingCanvas.new()
	canvas.mode = "skip"
	canvas.size = Vector2(200, 200)
	add_child_autofree(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.consume_handled_events = false
	assert_true(canvas.set_input_policy(policy))
	assert_gt(
		canvas.begin_placement(
			&"tower",
			Rect2(
				0,
				0,
				1,
				1
			)
		),
		0
	)
	await get_tree().process_frame
	var viewport: Viewport = canvas.get_viewport()
	# 第一次按下在画布外，随后在同一帧重用事件对象作为画布内手势的释放。
	var reused: InputEventScreenTouch = _touch_event(
		3,
		true,
		Vector2(300, 100)
	)
	viewport.push_input(reused, true)
	viewport.push_input(
		_touch_event(
			3,
			true,
			Vector2(100, 100)
		),
		true
	)
	reused.pressed = false
	reused.position = Vector2(120, 100)
	viewport.push_input(reused, true)
	assert_eq(
		canvas.arrivals,
		["down", "up"]
	)
	assert_true(canvas.has_active_placement())
	canvas.cancel_input_capture()


func test_gui_dispatch_keeps_rebound_input_resources_free_of_watcher_state() -> void:
	var detector: GFInputDetector = GFInputDetector.new()
	add_child_autofree(detector)
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(100, 100))
	var binding: GFInputBinding = GFInputBinding.new()
	var _connected: int = detector.detection_finished.connect(
		func(result: GFInputDetectionResult) -> void:
			if result.is_success():
				binding.input_event = result.input_event
	)
	var mapping: GFInputMapping = GFInputMapping.new()
	mapping.action = GFInputAction.new()
	mapping.action.action_id = &"jump"
	mapping.bindings = [binding]
	var context: GFInputContext = GFInputContext.new()
	context.context_id = &"gameplay"
	context.mappings = [mapping]
	var viewport: Viewport = canvas.get_viewport()
	for visible_canvas: bool in [true, false]:
		canvas.visible = visible_canvas
		await get_tree().process_frame
		binding.input_event = null
		detector.begin_detection()
		var point: Vector2 = Vector2(220, 330)
		var press: InputEventMouseButton = _mouse_button(
			MOUSE_BUTTON_LEFT,
			point,
			true
		)
		press.button_mask = MOUSE_BUTTON_MASK_LEFT
		press.set_meta(&"caller", "keep")
		viewport.push_input(press, true)
		assert_eq(
			press.get_meta_list(),
			[&"caller"]
		)
		assert_eq(
			str(press.get_meta(&"caller")),
			"keep"
		)
		assert_not_null(binding.input_event)
		if binding.input_event != null:
			for extension: String in ["tres", "res"]:
				var path: String = (
					"user://gf_canvas_binding_%d.%s"
					% [Time.get_ticks_usec(), extension]
				)
				assert_eq(
					ResourceSaver.save(context, path),
					OK
				)
				var loaded: GFInputContext = ResourceLoader.load(
					path,
					"",
					ResourceLoader.CACHE_MODE_IGNORE_DEEP
				) as GFInputContext
				assert_not_null(loaded)
				if loaded != null:
					var button: InputEventMouseButton = loaded.mappings[0].bindings[0].input_event as InputEventMouseButton
					assert_eq(button.button_index, MOUSE_BUTTON_LEFT)
					assert_eq(
						button.get_meta_list(),
						[&"caller"]
					)
					assert_eq(
						str(button.get_meta(&"caller")),
						"keep"
					)
				assert_eq(
					DirAccess.remove_absolute(ProjectSettings.globalize_path(path)),
					OK
				)
		viewport.push_input(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				point,
				false
			),
			true
		)


func test_project_canvas_constructor_and_remount_keep_original_touch_sample() -> void:
	var viewport: Viewport = get_viewport()
	for call_parent: bool in [false, true]:
		var canvas: ProjectCanvas = ProjectCanvas.new(call_parent)
		canvas.size = Vector2(200, 200)
		var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
		policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
		assert_true(canvas.set_input_policy(policy))
		var history: Array[float] = []
		var _record: int = canvas.history_operation_requested.connect(
			func(op: Dictionary) -> void:
				history.append(GFVariantData.get_option_vector2(op, "world_position").x)
		)
		var point: Vector2 = Vector2(100, 100)
		for cycle: int in 3:
			canvas.position = Vector2.ZERO
			add_child(canvas)
			await get_tree().process_frame
			assert_eq(
				_input_listeners(canvas).size(),
				1
			)
			assert_gt(
				canvas.begin_placement(
					&"tower",
					Rect2(
						0,
						0,
						1,
						1
					)
				),
				0
			)
			viewport.push_input(
				_touch_event(
					0,
					true,
					point
				),
				true
			)
			viewport.push_input(
				_touch_drag_event(
					0,
					point + Vector2(16, 0)
				),
				true
			)
			canvas.position.x = 10
			for pressed: bool in [true, false]:
				var replay: InputEventScreenTouch = _touch_event(
					0,
					pressed,
					point
				)
				replay.long_press = true
				viewport.push_input(replay, true)
			assert_eq(
				history.size(),
				cycle + 1
			)
			# 下一次按下未释放便移出。子类是否调用父方法都必须清掉旧捕获。
			viewport.push_input(
				_touch_event(
					0,
					true,
					point
				),
				true
			)
			assert_true(
				GFVariantData.get_option_bool(
					canvas.get_debug_snapshot(),
					"input_active"
				)
			)
			remove_child(canvas)
			assert_false(
				GFVariantData.get_option_bool(
					canvas.get_debug_snapshot(),
					"input_active"
				)
			)
			canvas.request_ready()
		assert_eq(
			history,
			[
				16.0,
				16.0,
				16.0,
			]
		)
		canvas.free()


func test_canvas_reuses_one_gui_pointer_listener_across_tree_reentry() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var parent: Node = canvas.get_parent()
	var children: Array[Node] = canvas.get_children(true)
	var listeners: Array[Node] = _input_listeners(canvas)
	assert_eq(
		listeners.size(),
		1
	)
	for repeat_ready: bool in [false, true]:
		for _cycle: int in 100:
			parent.remove_child(canvas)
			if repeat_ready:
				canvas.request_ready()
			parent.add_child(canvas)
		assert_eq(
			canvas.get_children(true),
			children
		)
		assert_eq(
			_input_listeners(canvas),
			listeners
		)
		# 禁用业务接纳后仍保留同一个观察者，允许在本次按下的 GUI 阶段之前启用。
		canvas.set_input_enabled(false)
		assert_eq(
			_input_listeners(canvas),
			listeners
		)
		parent.remove_child(canvas)
		if repeat_ready:
			canvas.request_ready()
		parent.add_child(canvas)
		assert_eq(
			_input_listeners(canvas),
			listeners
		)
		canvas.set_input_enabled(true)
		assert_eq(
			_input_listeners(canvas),
			listeners
		)


func test_canvas_gui_watcher_preserves_subclass_callbacks_and_long_press_disposition() -> void:
	var panel: ParentPanel = ParentPanel.new()
	panel.size = Vector2(200, 200)
	add_child_autofree(panel)
	var canvas: BusinessCanvas = BusinessCanvas.new()
	canvas.size = panel.size
	panel.add_child(canvas)
	var point: Vector2 = Vector2(100, 100)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	var viewport: Viewport = canvas.get_viewport()
	var expected: Array[int] = []
	var propagated: Array[bool] = []
	var _observed: int = panel.gui_input.connect(
		func(event: InputEvent) -> void:
			if event is InputEventScreenTouch:
				propagated.append(event.is_pressed())
	)
	assert_true(canvas.set_input_policy(policy))
	canvas.set_input_enabled(false)
	for down: bool in [true, false]:
		viewport.push_input(
			_touch_event(
				0,
				down,
				point
			),
			true
		)
		assert_false(
			GFVariantData.get_option_bool(
				canvas.get_debug_snapshot(),
				"input_active"
			)
		)
	assert_eq(
		propagated,
		[true, false]
	)
	canvas.set_input_enabled(true)
	for consume: bool in [true, false]:
		policy.consume_handled_events = consume
		assert_true(canvas.set_input_policy(policy))
		viewport.push_input(
			_key_event(KEY_A),
			true
		)
		var touch: InputEventScreenTouch = _touch_event(
			0,
			true,
			point
		)
		viewport.push_input(touch, true)
		viewport.push_input(
			_key_event(KEY_B),
			true
		)
		touch.long_press = true
		viewport.push_input(touch, true)
		assert_eq(
			panel.replays,
			0 if consume else 1
		)
		touch.pressed = false
		viewport.push_input(touch, true)
		viewport.push_input(
			_key_event(KEY_C),
			true
		)
		expected.append_array(
			[
				KEY_A,
				KEY_B,
				KEY_C,
			]
		)
		assert_eq(canvas.keys, expected)
		assert_eq(canvas.remaining, expected)
	canvas.set_process_input(false)
	canvas.set_process_unhandled_input(false)
	viewport.push_input(
		_touch_event(
			0,
			true,
			point
		),
		true
	)
	assert_false(canvas.is_processing_input())
	assert_false(canvas.is_processing_unhandled_input())
	viewport.push_input(
		_touch_event(
			0,
			false,
			point
		),
		true
	)


func test_nested_canvas_consumes_pointer_pair_before_parent_can_commit() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = true
	Input.emulate_touch_from_mouse = true
	for source: String in ["touch", "mouse"]:
		for mode: String in [
			"dual",
			"mouse_only",
			"touch_only",
			"miss",
		]:
			await _exercise_nested_pointer(source, mode)
	Input.emulate_touch_from_mouse = old_touch
	Input.emulate_mouse_from_touch = old_mouse


func test_nested_press_uses_the_original_button_chord_before_any_preview() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = true
	Input.emulate_touch_from_mouse = true
	for mode: String in [
		"middle",
		"plain",
		"shift",
	]:
		await _exercise_nested_pointer("mouse", mode)
	for source: String in ["touch", "mouse"]:
		for mode: String in [
			"move",
			"move_cancel",
			"move_hide",
		]:
			await _exercise_nested_pointer(source, mode)
	Input.emulate_touch_from_mouse = old_touch
	Input.emulate_mouse_from_touch = old_mouse


func _exercise_nested_pointer(source: String, mode: String) -> void:
	var parent: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	parent.size = Vector2(300, 300)
	var policy: GFSpatialCanvasInputPolicy = parent.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.touch_enabled = mode != "dual"
	var chord: bool = mode in [
		"middle",
		"plain",
		"shift",
	]
	if chord:
		policy.pan_mouse_button = MOUSE_BUTTON_NONE
		policy.selection_mouse_button = MOUSE_BUTTON_NONE
	assert_true(parent.set_input_policy(policy))
	add_child(parent)
	var child: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	child.size = Vector2(200, 200)
	var move: bool = mode.begins_with("move")
	var mouse_only: bool = mode == "mouse_only" or chord
	if move:
		mouse_only = source == "touch"
	policy.touch_enabled = not mouse_only
	if chord:
		policy.pan_mouse_button = MOUSE_BUTTON_MIDDLE if mode == "middle" else MOUSE_BUTTON_LEFT
		policy.pan_modifier_mask = 0 if mode == "middle" else GFSpatialCanvasInputPolicy.ModifierMask.SHIFT
	var touch_only: bool = move and source == "mouse"
	if mode == "touch_only" or touch_only:
		policy.pan_mouse_button = MOUSE_BUTTON_NONE
		policy.selection_mouse_button = MOUSE_BUTTON_NONE
	assert_true(child.set_input_policy(policy))
	parent.add_child(child)
	var shape: Rect2 = Rect2(
		0,
		0,
		2,
		2
	)
	assert_gt(
		parent.begin_placement(&"parent", shape),
		0
	)
	assert_gt(
		child.begin_placement(&"child", shape),
		0
	)
	var operations: Array[StringName] = []
	for sender: GFSpatialCanvas2D in [parent, child]:
		var name_id: StringName = &"parent" if sender == parent else &"child"
		var _commit: int = sender.placement_committed.connect(
			func(_report: Dictionary) -> void:
				operations.append(name_id)
		)
		var _history: int = sender.history_operation_requested.connect(
			func(_operation: Dictionary) -> void:
				operations.append(name_id)
		)
	if move:
		var move_first: Callable = func(_preview: Dictionary) -> void:
			child.position.x = 5
			if mode == "move_cancel":
				child.cancel_input_capture()
			elif mode == "move_hide":
				child.hide()
		var _moved: int = child.placement_preview_changed.connect(move_first, CONNECT_ONE_SHOT)
	var point: Vector2 = Vector2(250, 100) if mode == "miss" else Vector2(100, 100)
	for pressed: bool in [true, false]:
		if source == "mouse":
			var button: InputEventMouseButton = _mouse_button_for_device(
				MOUSE_BUTTON_LEFT,
				point,
				pressed,
				4
			)
			button.shift_pressed = mode == "shift"
			await _dispatch_pointer(button)
		else:
			await _dispatch_pointer(
				_touch_event_for_device(
					0,
					pressed,
					point,
					1
				)
			)
		if chord and pressed:
			assert_eq(
				GFVariantData.get_option_bool(
					child.get_debug_snapshot(),
					"input_active"
				),
				mode == "shift"
			)
			assert_eq(
				GFVariantData.get_option_bool(
					parent.get_debug_snapshot(),
					"input_active"
				),
				mode != "shift"
			)
	if mode in [
		"shift",
		"move_hide",
		"move_cancel",
	]:
		assert_true(
			operations.is_empty(),
			mode
		)
	else:
		var expected: StringName = &"parent" if mode in [
			"middle",
			"plain",
			"miss",
		] else &"child"
		assert_eq(
			operations,
			[expected, expected],
			mode
		)
	parent.free()


func test_pending_policy_does_not_split_a_capture_or_change_its_disposition() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	var point: Vector2 = Vector2(100, 100)
	for consume: bool in [true, false]:
		policy.touch_enabled = true
		policy.consume_handled_events = consume
		assert_true(canvas.set_input_policy(policy))
		assert_gt(
			canvas.begin_placement(
				&"tower",
				Rect2(
					0,
					0,
					2,
					2
				)
			),
			0
		)
		var expected: int = GFSpatialCanvas2D.InputDisposition.CONSUMED if consume else GFSpatialCanvas2D.InputDisposition.HANDLED
		var contact: InputEventScreenTouch = _touch_event(
			0,
			true,
			point
		)
		assert_eq(
			canvas.handle_input_event(contact),
			expected
		)
		policy.touch_enabled = false
		policy.consume_handled_events = not consume
		assert_true(canvas.set_input_policy(policy))
		assert_false(canvas.get_input_policy().touch_enabled)
		assert_eq(
			canvas.handle_input_event(
				_touch_drag_event(
					0,
					Vector2(116, 100)
				)
			),
			expected
		)
		contact.long_press = true
		assert_eq(
			canvas.handle_input_event(contact),
			expected
		)
		contact.pressed = false
		assert_eq(
			canvas.handle_input_event(contact),
			expected
		)
		assert_false(canvas.has_active_placement())
		assert_eq(
			canvas.handle_input_event(
				_touch_event(
					0,
					true,
					point
				)
			),
			GFSpatialCanvas2D.InputDisposition.IGNORED
		)


func test_unpaired_emulation_does_not_swallow_the_next_independent_press() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_enabled = false
	assert_true(canvas.set_input_policy(policy))
	var point: Vector2 = Vector2(100, 100)
	for abort: bool in [true, false]:
		var emulated: InputEventMouseButton = _mouse_button_for_device(
			MOUSE_BUTTON_LEFT,
			point,
			true,
			InputEvent.DEVICE_ID_EMULATION
		)
		assert_eq(
			canvas.handle_input_event(emulated, true),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)
		if abort:
			canvas.cancel_input_capture()
		else:
			emulated.pressed = false
			assert_eq(
				canvas.handle_input_event(emulated, true),
				GFSpatialCanvas2D.InputDisposition.CONSUMED
			)
		assert_eq(
			canvas.handle_input_event(
				_touch_event(
					0,
					true,
					point
				)
			),
			GFSpatialCanvas2D.InputDisposition.IGNORED
		)
	policy.touch_enabled = true
	policy.consume_handled_events = false
	assert_true(canvas.set_input_policy(policy))
	for pressed: bool in [true, false]:
		var echo: InputEventMouseButton = _mouse_button_for_device(
			MOUSE_BUTTON_LEFT,
			point,
			pressed,
			InputEvent.DEVICE_ID_EMULATION
		)
		assert_eq(
			canvas.handle_input_event(echo),
			GFSpatialCanvas2D.InputDisposition.IGNORED
		)
		assert_eq(
			canvas.handle_input_event(
				_touch_event(
					0,
					pressed,
					point
				)
			),
			GFSpatialCanvas2D.InputDisposition.HANDLED
		)


func test_complete_stream_never_captures_or_consumes_a_copy() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_enabled = false
	assert_true(canvas.set_input_policy(policy))
	var echo: InputEventMouseButton = _mouse_button_for_device(
		MOUSE_BUTTON_LEFT,
		Vector2(100, 100),
		true,
		InputEvent.DEVICE_ID_EMULATION
	)
	for pressed: bool in [true, false]:
		echo.pressed = pressed
		assert_eq(
			canvas.handle_screen_input_event(echo),
			GFSpatialCanvas2D.InputDisposition.IGNORED
		)
		assert_false(
			GFVariantData.get_option_bool(
				canvas.get_debug_snapshot(),
				"input_active"
			)
		)
	for pressed: bool in [true, false]:
		echo.pressed = pressed
		assert_eq(
			canvas.handle_screen_input_event(echo, true),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)
		assert_eq(
			GFVariantData.get_option_bool(
				canvas.get_debug_snapshot(),
				"input_active"
			),
			pressed
		)


class ScreenRoute extends Node:
	var inject_after: int = 0
	var target: GFSpatialCanvas2D
	var manual: bool
	var activity: GFPointerActivityUtility = GFPointerActivityUtility.new()

	func _input(event: InputEvent) -> void:
		if (
			not event is InputEventMouse
			and not event is InputEventScreenTouch
			and not event is InputEventScreenDrag
		):
			return
		if (
			inject_after > 0
			and (
				event is InputEventScreenTouch
				or event is InputEventScreenDrag
			)
		):
			inject_after -= 1
			if inject_after == 0:
				var nested: InputEventAction = InputEventAction.new()
				nested.action = &"ui_accept"
				nested.pressed = true
				get_viewport().push_input(nested, true)
		var _accepted: bool = activity.handle_input_event(event)
		if manual:
			var _used: int = target.handle_screen_input_event(event)
			get_viewport().set_input_as_handled()


func test_mouse_policy_tracks_matched_touch_and_waits_for_the_owner_after_lost_release() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_enabled = false
	policy.selection_mouse_button = MOUSE_BUTTON_NONE
	policy.pan_mouse_button = MOUSE_BUTTON_LEFT
	assert_true(canvas.set_input_policy(policy))
	var point: Vector2 = Vector2(100, 100)
	var button: InputEventMouseButton = _mouse_button_for_device(
		MOUSE_BUTTON_LEFT,
		point,
		true,
		InputEvent.DEVICE_ID_EMULATION
	)
	var touch: InputEventScreenTouch = _touch_event_for_device(
		0,
		true,
		point,
		3
	)
	var consumed: int = GFSpatialCanvas2D.InputDisposition.CONSUMED
	assert_eq(
		canvas.handle_screen_input_event(button),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.handle_screen_input_event(touch),
		consumed
	)
	assert_true(canvas.set_input_policy(GFSpatialCanvasInputPolicy.new()))
	var motion: InputEventMouseMotion = InputEventMouseMotion.new()
	motion.device = button.device
	motion.position = Vector2(170, 100)
	assert_eq(
		canvas.handle_screen_input_event(motion),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO
	)
	var drag: InputEventScreenDrag = _touch_drag_event_for_device(
		0,
		Vector2(116, 100),
		3
	)
	assert_eq(
		canvas.handle_screen_input_event(drag),
		consumed
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-16, 0)
	)
	button.pressed = false
	button.canceled = true
	assert_eq(
		canvas.handle_screen_input_event(button),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	canvas.cancel_input_capture()
	touch.pressed = false
	assert_eq(
		canvas.handle_screen_input_event(touch),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-16, 0)
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_preview_callback_policy_switch_cannot_replay_the_original_press_in_new_session() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = true
	Input.emulate_touch_from_mouse = true
	for mouse: bool in [false, true]:
		await _exercise_preview_callback(
			true,
			mouse,
			"new_policy"
		)
	Input.emulate_mouse_from_touch = old_mouse
	Input.emulate_touch_from_mouse = old_touch


func test_focus_callback_can_finish_or_cancel_a_fully_bound_pointer() -> void:
	for canceled: bool in [true, false]:
		var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
		var history: Array[Vector2] = []
		var nested: Array[int] = []
		var _history: int = canvas.history_operation_requested.connect(
			func(operation: Dictionary) -> void:
				history.append(operation.world_position)
		)
		assert_gt(
			canvas.begin_placement(
				&"tower",
				Rect2(
					0,
					0,
					2,
					2
				)
			),
			0
		)
		var end: InputEventMouseButton = _mouse_button(
			MOUSE_BUTTON_LEFT,
			Vector2(120, 100),
			false
		)
		end.canceled = canceled
		var _focus: int = canvas.focus_entered.connect(
			func() -> void:
				nested.append(canvas.handle_screen_input_event(end)),
			CONNECT_ONE_SHOT
		)
		var press: InputEventMouseButton = _mouse_button(
			MOUSE_BUTTON_LEFT,
			Vector2(110, 100),
			true
		)
		assert_eq(
			canvas.handle_screen_input_event(press),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)
		assert_eq(
			nested,
			[GFSpatialCanvas2D.InputDisposition.CONSUMED]
		)
		assert_eq(
			history.size(),
			0 if canceled else 1
		)
		for down: bool in [true, false]:
			var next: InputEventMouseButton = _mouse_button_for_device(
				MOUSE_BUTTON_LEFT,
				Vector2(180, 100),
				down,
				1
			)
			assert_eq(
				canvas.handle_screen_input_event(next),
				GFSpatialCanvas2D.InputDisposition.CONSUMED
			)
		assert_eq(
			history,
			[
				Vector2(
					80 if canceled else 20,
					0
				),
			]
		)


func test_preview_callback_cannot_revive_canceled_press_or_commit_next_placement() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	var old_touch: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = false
	Input.emulate_touch_from_mouse = false
	for gui: bool in [true, false]:
		for mouse: bool in [true, false]:
			for mode: String in [
				"cancel",
				"replace",
				"new_press",
				"on_release",
			]:
				await _exercise_preview_callback(
					gui,
					mouse,
					mode
				)
	Input.emulate_mouse_from_touch = old_mouse
	Input.emulate_touch_from_mouse = old_touch


func _exercise_preview_callback(
	gui: bool,
	mouse: bool,
	mode: String
) -> void:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = Vector2(200, 200)
	add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	if mode == "new_policy":
		policy.touch_enabled = mouse
		if mouse:
			policy.selection_mouse_button = MOUSE_BUTTON_NONE
			policy.pan_mouse_button = MOUSE_BUTTON_NONE
	assert_true(canvas.set_input_policy(policy))
	var shape: Rect2 = Rect2(
		0,
		0,
		2,
		2
	)
	assert_gt(
		canvas.begin_placement(&"A", shape),
		0
	)
	var history: Array[StringName] = []
	var commits: Array[StringName] = []
	var _history: int = canvas.history_operation_requested.connect(
		func(operation: Dictionary) -> void:
			history.append(GFVariantData.get_option_string_name(operation, "type_id"))
	)
	var _commit: int = canvas.placement_committed.connect(
		func(report: Dictionary) -> void:
			var operation: Dictionary = GFVariantData.get_option_dictionary(report, "operation")
			commits.append(GFVariantData.get_option_string_name(operation, "type_id"))
	)
	var point: Vector2 = Vector2(110, 100)
	var replacement: InputEventScreenTouch = _touch_event_for_device(
		2,
		true,
		Vector2(130, 100),
		7
	)
	var callback: Callable = func(_preview: Dictionary) -> void:
		if mode in [
			"replace",
			"new_press",
			"new_policy",
		]:
			var _canceled: Dictionary = canvas.cancel_placement()
			if mode == "new_policy":
				var next: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
				next.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
				var _configured: bool = canvas.set_input_policy(next)
			var _started: int = canvas.begin_placement(&"B", shape)
			if mode == "new_press":
				var _down: int = canvas.handle_input_event(replacement)
		else:
			canvas.cancel_input_capture()
	for pressed: bool in [true, false]:
		if pressed == (mode != "on_release"):
			var _connected: int = canvas.placement_preview_changed.connect(callback, CONNECT_ONE_SHOT)
		var event: InputEvent
		if mouse:
			event = _mouse_button_for_device(
				MOUSE_BUTTON_LEFT,
				point,
				pressed,
				2
			)
		else:
			event = _touch_event_for_device(
				0,
				pressed,
				point,
				2
			)
		if gui:
			await _dispatch_pointer(event)
		else:
			var _handled: int = canvas.handle_input_event(event)
		if mode != "on_release" or not pressed:
			assert_eq(
				GFVariantData.get_option_bool(
					canvas.get_debug_snapshot(),
					"input_active"
				),
				mode == "new_press"
			)
	assert_true(history.is_empty())
	assert_true(commits.is_empty())
	var next_type: StringName = &"B" if mode in [
		"replace",
		"new_press",
		"new_policy",
	] else &"A"
	assert_eq(
		GFVariantData.get_option_string_name(
			canvas.get_placement_snapshot(),
			"type_id"
		),
		next_type
	)
	if mode == "new_press":
		replacement.pressed = false
		var _released: int = canvas.handle_input_event(replacement)
		assert_eq(
			history,
			[&"B"]
		)
		assert_eq(
			commits,
			[&"B"]
		)
	canvas.free()


func test_real_gui_and_manual_dispatch_follow_touch_owner_through_mouse_emulation() -> void:
	var original: bool = Input.is_emulating_mouse_from_touch()
	for manual: bool in [false, true]:
		for emulate: bool in [true, false]:
			Input.emulate_mouse_from_touch = emulate
			for scenario: String in [
				"replay",
				"new_endpoint",
				"foreign_release",
				"foreign_cancel",
				"owner_cancel",
			]:
				await _exercise_touch_route(
					manual,
					scenario,
					false
				)
				if emulate:
					await _exercise_touch_route(
						manual,
						scenario,
						true
					)
	Input.emulate_mouse_from_touch = original


func test_mouse_release_survives_emulated_mouse_from_a_second_device() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	Input.emulate_mouse_from_touch = true
	for manual: bool in [true, false]:
		for x: int in [150, 250]:
			var route: ScreenRoute = ScreenRoute.new()
			route.manual = manual
			var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
			route.target = canvas
			canvas.size = Vector2(200, 200)
			route.add_child(canvas)
			add_child(route)
			var history: Array[Vector2] = []
			if x == 150:
				var _detached: int = canvas.placement_committed.connect(
					func(_report: Dictionary) -> void:
						route.remove_child(canvas)
				)
			var _saved: int = canvas.history_operation_requested.connect(
				func(operation: Dictionary) -> void:
					history.append(GFVariantData.get_option_vector2(operation, "world_position"))
			)
			assert_gt(
				canvas.begin_placement(
					&"shop",
					Rect2(
						0,
						0,
						2,
						2
					)
				),
				0
			)
			await _dispatch_pointer(
				_mouse_button_for_device(
					MOUSE_BUTTON_LEFT,
					Vector2(100, 100),
					true,
					1
				)
			)
			for pressed: bool in [true, false]:
				await _dispatch_pointer(
					_touch_event_for_device(
						0,
						pressed,
						Vector2(x, 100),
						2
					)
				)
			assert_true(history.is_empty())
			await _dispatch_pointer(
				_mouse_button_for_device(
					MOUSE_BUTTON_LEFT,
					Vector2(116, 100),
					false,
					1
				)
			)
			assert_eq(
				history,
				[Vector2(16, 0)]
			)
			assert_false(
				GFVariantData.get_option_bool(
					canvas.get_debug_snapshot(),
					"input_active"
				)
			)
			if canvas.get_parent() == null:
				canvas.free()
			route.free()
	Input.emulate_mouse_from_touch = old_mouse


func test_real_and_forwarded_presses_keep_the_original_viewport_coordinates() -> void:
	var old_mouse: bool = Input.is_emulating_mouse_from_touch()
	Input.emulate_mouse_from_touch = true
	for manual: bool in [true, false]:
		for mouse_only: bool in [true, false]:
			for scenario: String in [
				"replay",
				"foreign_release",
				"foreign_cancel",
				"new_endpoint",
			]:
				await _exercise_touch_route(
					manual,
					scenario,
					mouse_only,
					true
				)
	Input.emulate_mouse_from_touch = old_mouse


func test_gui_keeps_the_outer_pointer_during_nested_viewport_dispatch() -> void:
	var original: bool = Input.is_emulating_mouse_from_touch()
	for emulate: bool in [false, true]:
		Input.emulate_mouse_from_touch = emulate
		for step: int in [
			1,
			2,
			3,
			4,
		]:
			await _exercise_touch_route(
				false,
				"replay",
				false,
				true,
				step
			)
		await _exercise_touch_route(
			false,
			"new_endpoint",
			false,
			true,
			4
		)
	Input.emulate_mouse_from_touch = original


func _exercise_touch_route(
	manual: bool,
	scenario: String,
	mouse_only: bool,
	transform_first: bool = false,
	inject_after: int = 0
) -> void:
	var route: ScreenRoute = ScreenRoute.new()
	route.inject_after = inject_after
	route.manual = manual
	route.target = GFSpatialCanvas2D.new()
	route.target.size = Vector2(200, 200)
	route.add_child(route.target)
	add_child(route)
	var canvas: GFSpatialCanvas2D = route.target
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	policy.consume_handled_events = scenario != "foreign_cancel"
	policy.touch_enabled = not mouse_only
	assert_true(canvas.set_input_policy(policy))
	var history: Array[Vector2] = []
	var commits: Array[Vector2] = []
	var ends: Array[InputEvent] = []
	var _history: int = canvas.history_operation_requested.connect(
		func(operation: Dictionary) -> void:
			history.append(GFVariantData.get_option_vector2(operation, "world_position"))
	)
	var _commit: int = canvas.placement_committed.connect(
		func(report: Dictionary) -> void:
			var operation: Dictionary = GFVariantData.get_option_dictionary(report, "operation")
			commits.append(GFVariantData.get_option_vector2(operation, "world_position"))
	)
	var _end: int = route.activity.pointer_drag_ended.connect(
		func(
			_id: int,
			_position: Vector2,
			event: InputEvent
		) -> void:
			ends.append(event)
	)
	assert_gt(
		canvas.begin_placement(
			&"shop",
			Rect2(
				0,
				0,
				2,
				2
			)
		),
		0
	)
	if transform_first:
		var move_first: Callable = func(_preview: Dictionary) -> void:
			canvas.position.x = 5.15
			canvas.scale = Vector2(1.15, 1.15)
			canvas.rotation = 0.01
		var _moved: int = canvas.placement_preview_changed.connect(move_first, CONNECT_ONE_SHOT)
	await get_tree().process_frame
	var start: Vector2 = Vector2(100, 100)
	var finish: Vector2 = Vector2(116, 100)
	var drag: InputEventScreenDrag = _touch_drag_event_for_device(
		0,
		finish,
		1
	)
	drag.relative = finish - start
	await _dispatch_pointer(
		_touch_event_for_device(
			0,
			true,
			start,
			1
		)
	)
	await _dispatch_pointer(drag)
	var release: InputEventScreenTouch = _touch_event_for_device(
		0,
		false,
		finish,
		1
	)
	if scenario == "replay" or scenario == "new_endpoint":
		var repeated: InputEventScreenTouch = _touch_event_for_device(
			0,
			true,
			start,
			1
		)
		repeated.long_press = true
		await _dispatch_pointer(repeated)
		release.long_press = true
		release.position = start if scenario == "replay" else Vector2(126, 100)
	elif scenario == "owner_cancel":
		release.canceled = true
	else:
		var foreign: Vector2 = Vector2(150, 100)
		await _dispatch_pointer(
			_touch_event_for_device(
				0,
				true,
				foreign,
				2
			)
		)
		var motion: InputEventScreenDrag = _touch_drag_event_for_device(
			0,
			Vector2(155, 100),
			2
		)
		motion.relative = Vector2(5, 0)
		await _dispatch_pointer(motion)
		var up: InputEventScreenTouch = _touch_event_for_device(
			0,
			false,
			foreign,
			2
		)
		up.canceled = scenario == "foreign_cancel"
		await _dispatch_pointer(up)
	assert_true(commits.is_empty())
	assert_true(history.is_empty())
	assert_true(ends.is_empty())
	var preview: Vector2 = GFVariantData.get_option_vector2(
		canvas.get_placement_snapshot(),
		"world_position"
	)
	var expected_preview: Vector2 = (canvas.get_global_transform_with_canvas().affine_inverse() * finish) - canvas.size / 2.0
	assert_true(preview.is_equal_approx(expected_preview))
	await _dispatch_pointer(release)
	var expected: Array[Vector2] = []
	if not release.canceled:
		var expected_point: Vector2 = preview
		if scenario == "new_endpoint":
			expected_point = (canvas.get_global_transform_with_canvas().affine_inverse() * release.position) - canvas.size / 2.0
		expected.append(expected_point)
	assert_eq(
		history,
		expected,
		scenario
	)
	assert_eq(
		commits,
		expected,
		scenario
	)
	assert_eq(
		ends.size(),
		1
	)
	if not ends.is_empty():
		assert_true(ends[0] is InputEventScreenTouch)
		assert_eq(
			ends[0].device,
			1
		)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	route.free()


func _dispatch_pointer(event: InputEvent) -> void:
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await get_tree().process_frame


func test_wheel_query_and_dispatch_agree_when_gui_signal_invalidates_delivery() -> void:
	for mode: String in [
		"plain",
		"cancel",
		"disable",
		"drop_touch",
		"reacquire",
	]:
		for animate: bool in [false, true]:
			await _exercise_gui_wheel(mode, animate)


func _exercise_gui_wheel(mode: String, animate: bool) -> void:
	var parent: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	parent.size = Vector2(200, 200)
	add_child(parent)
	var child: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	child.size = parent.size
	parent.add_child(child)
	await get_tree().process_frame
	var point: Vector2 = Vector2(100, 100)
	if mode == "drop_touch":
		var _press: int = child.handle_input_event(
			_touch_event(
				0,
				true,
				point
			)
		)
	var decisions: Array[int] = []
	var _connected: int = child.gui_input.connect(
		func(local: InputEvent) -> void:
			var mouse: InputEventMouseButton = local as InputEventMouseButton
			if mouse == null or not mouse.pressed:
				return
			if mode == "disable":
				child.set_input_enabled(false)
				child.set_input_enabled(true)
			elif mode != "plain":
				child.cancel_input_capture()
				if mode == "reacquire":
					var _down: int = child.handle_input_event(
						_mouse_button(
							MOUSE_BUTTON_LEFT,
							point,
							true
						)
					)
			var query: Dictionary = _resolve_wheel_from_current_view(child, mouse)
			var result: int = GFVariantData.get_option_int(query, "disposition")
			decisions.append(result)
			assert_eq(
				_resolve_wheel_from_current_view(child, mouse),
				query
			)
			if animate and result == GFSpatialCanvas2D.InputDisposition.CONSUMED:
				var target: Dictionary = query.target
				assert_true(
					child.set_view(
						GFVariantData.get_option_vector2(target, "world_center"),
						GFVariantData.get_option_float(target, "zoom")
					)
				)
				child.accept_event()
			elif mode != "plain":
				assert_eq(
					child.handle_input_event(local),
					GFSpatialCanvas2D.InputDisposition.IGNORED
				)
				assert_eq(
					_resolve_wheel_from_current_view(child, mouse),
					query
				)
	)
	for pressed: bool in [true, false]:
		get_viewport().push_input(
			_mouse_button(
				MOUSE_BUTTON_WHEEL_UP,
				point,
				pressed
			),
			true
		)
	var consumed: bool = mode == "plain"
	var expected: int = GFSpatialCanvas2D.InputDisposition.CONSUMED if consumed else GFSpatialCanvas2D.InputDisposition.IGNORED
	assert_eq(
		decisions,
		[expected],
		mode
	)
	assert_almost_eq(
		child.get_zoom(),
		1.1 if consumed else 1.0,
		0.0001,
		mode
	)
	assert_almost_eq(
		parent.get_zoom(),
		1.0 if consumed else 1.1,
		0.0001,
		mode
	)
	parent.free()


func test_wheel_query_and_dispatch_agree_on_complete_and_emulated_only_streams() -> void:
	for emulated_only: bool in [false, true]:
		for device: int in [4, InputEvent.DEVICE_ID_EMULATION]:
			for screen: bool in [false, true]:
				var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
				var wheel: InputEventMouseButton = _mouse_button_for_device(
					MOUSE_BUTTON_WHEEL_UP,
					Vector2(110, 100),
					true,
					device
				)
				var allowed: bool = (device == InputEvent.DEVICE_ID_EMULATION) == emulated_only
				var expected: int = GFSpatialCanvas2D.InputDisposition.CONSUMED if allowed else GFSpatialCanvas2D.InputDisposition.IGNORED
				var decision: Dictionary = canvas.resolve_wheel_zoom_target(
					wheel,
					Vector2.ZERO,
					1.0,
					emulated_only
				)
				assert_eq(
					GFVariantData.get_option_int(decision, "disposition"),
					expected
				)
				assert_eq(
					GFVariantData.get_option_dictionary(decision, "target").is_empty(),
					not allowed
				)
				assert_eq(
					canvas.get_zoom(),
					1.0
				)
				var result: int = canvas.handle_screen_input_event(wheel, emulated_only) if screen else canvas.handle_input_event(wheel, emulated_only)
				assert_eq(result, expected)
				assert_almost_eq(
					canvas.get_zoom(),
					1.1 if allowed else 1.0,
					0.0001
				)


func test_wheel_propagation_survives_capture_release_inside_view_changed() -> void:
	for consume: bool in [true, false]:
		for gui: bool in [false, true]:
			var parent: GFSpatialCanvas2D = _make_canvas(Vector2(220, 220))
			var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
			parent.add_child(canvas)
			canvas.size = Vector2(200, 200)
			var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
			policy.consume_wheel_events = consume
			assert_true(canvas.set_input_policy(policy))
			await get_tree().process_frame
			var _session: int = canvas.begin_placement(
				&"tower",
				Rect2(
					0,
					0,
					10,
					10
				)
			)
			var point: Vector2 = Vector2(110, 100)
			var press: InputEventMouseButton = _mouse_button_for_device(
				MOUSE_BUTTON_LEFT,
				point,
				true,
				4
			)
			press.button_mask = MOUSE_BUTTON_MASK_LEFT
			if gui:
				get_viewport().push_input(press, true)
			else:
				var _pressed: int = canvas.handle_input_event(press)
			assert_true(
				GFVariantData.get_option_bool(
					canvas.get_debug_snapshot(),
					"input_active"
				)
			)
			policy.consume_wheel_events = not consume
			assert_true(canvas.set_input_policy(policy))
			var wheel: InputEventMouseButton = _mouse_button_for_device(
				MOUSE_BUTTON_WHEEL_UP,
				point,
				true,
				4
			)
			wheel.button_mask = MOUSE_BUTTON_MASK_LEFT
			var decision: Dictionary = _resolve_wheel_from_current_view(canvas, wheel)
			var expected: int = GFSpatialCanvas2D.InputDisposition.CONSUMED if consume else GFSpatialCanvas2D.InputDisposition.HANDLED
			assert_eq(
				GFVariantData.get_option_int(decision, "disposition"),
				expected
			)
			var _connected: int = canvas.view_changed.connect(
				func(_view: Dictionary) -> void:
					var _cancelled: Dictionary = canvas.cancel_placement(),
				CONNECT_ONE_SHOT
			)
			if gui:
				get_viewport().push_input(wheel, true)
				assert_almost_eq(
					parent.get_zoom(),
					1.0 if consume else 1.1,
					0.0001
				)
				get_viewport().push_input(
					_mouse_button_for_device(
						MOUSE_BUTTON_LEFT,
						point,
						false,
						4
					),
					true
				)
			else:
				assert_eq(
					canvas.handle_input_event(wheel),
					expected
				)
			assert_false(canvas.has_active_placement())
			assert_almost_eq(
				canvas.get_zoom(),
				1.1,
				0.0001
			)
			assert_ne(
				GFVariantData.get_option_int(
					_resolve_wheel_from_current_view(canvas, wheel),
					"disposition"
				),
				expected
			)
			parent.hide()


func test_system_pan_keeps_consumption_decided_before_view_callback() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var policy: GFSpatialCanvasInputPolicy = canvas.get_input_policy()
	policy.consume_handled_events = true
	assert_true(canvas.set_input_policy(policy))
	var _connected: int = canvas.view_changed.connect(
		func(_view: Dictionary) -> void:
			policy.consume_handled_events = false
			var _updated: bool = canvas.set_input_policy(policy),
		CONNECT_ONE_SHOT
	)
	var pan: InputEventPanGesture = InputEventPanGesture.new()
	pan.position = Vector2(100, 100)
	pan.delta = Vector2(10, 0)
	assert_eq(
		canvas.handle_input_event(pan),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(pan),
		GFSpatialCanvas2D.InputDisposition.HANDLED
	)


func test_wheel_target_and_immediate_zoom_follow_the_physical_capture_owner() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_enabled = false
	assert_true(canvas.set_input_policy(policy))
	var point: Vector2 = Vector2(100, 100)
	for device: int in [0, 7]:
		var copy: InputEventMouseButton = _mouse_button_for_device(
			MOUSE_BUTTON_LEFT,
			point,
			true,
			InputEvent.DEVICE_ID_EMULATION
		)
		assert_eq(
			canvas.handle_input_event(copy),
			GFSpatialCanvas2D.InputDisposition.IGNORED
		)
		var touch: InputEventScreenTouch = _touch_event_for_device(
			0,
			true,
			point,
			device
		)
		assert_eq(
			canvas.handle_input_event(touch),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)
		_assert_wheel_owner(
			canvas,
			device,
			false
		)
		_assert_wheel_owner(
			canvas,
			device + 1,
			false
		)
		touch.pressed = false
		assert_eq(
			canvas.handle_input_event(touch),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)
		_assert_wheel_owner(
			canvas,
			device,
			true
		)
		var mouse: InputEventMouseButton = _mouse_button_for_device(
			MOUSE_BUTTON_LEFT,
			point,
			true,
			device
		)
		assert_eq(
			canvas.handle_input_event(mouse),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)
		_assert_wheel_owner(
			canvas,
			device + 1,
			false
		)
		_assert_wheel_owner(
			canvas,
			device,
			true
		)
		mouse.pressed = false
		assert_eq(
			canvas.handle_input_event(mouse),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)


func _assert_wheel_owner(
	canvas: GFSpatialCanvas2D,
	device: int,
	allowed: bool
) -> void:
	var wheel: InputEventMouseButton = _mouse_button_for_device(
		MOUSE_BUTTON_WHEEL_UP,
		Vector2(100, 100),
		true,
		device
	)
	var initial: float = canvas.get_zoom()
	var result: Dictionary = _resolve_wheel_from_current_view(canvas, wheel)
	var expected: int = GFSpatialCanvas2D.InputDisposition.CONSUMED if allowed else GFSpatialCanvas2D.InputDisposition.IGNORED
	assert_eq(
		GFVariantData.get_option_int(result, "disposition"),
		expected
	)
	assert_eq(
		canvas.handle_input_event(wheel),
		expected
	)
	var target: Dictionary = GFVariantData.get_option_dictionary(result, "target")
	assert_eq(
		target.is_empty(),
		not allowed
	)
	assert_eq(
		canvas.get_zoom(),
		GFVariantData.get_option_float(
			target,
			"zoom",
			initial
		)
	)


func test_mouse_only_canvas_keeps_touch_generated_mouse_but_dual_canvas_uses_physical_mouse() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.PAN
	var original_mouse: bool = Input.is_emulating_mouse_from_touch()
	var original_touch: bool = Input.is_emulating_touch_from_mouse()
	Input.emulate_mouse_from_touch = true
	Input.emulate_touch_from_mouse = true
	var commits: Array[Vector2] = []
	var _commit: int = canvas.placement_committed.connect(
		func(report: Dictionary) -> void:
			var operation: Dictionary = GFVariantData.get_option_dictionary(report, "operation")
			commits.append(GFVariantData.get_option_vector2(operation, "world_position"))
	)
	for only_mouse: bool in [true, false]:
		policy.touch_enabled = not only_mouse
		assert_true(canvas.set_input_policy(policy))
		assert_gt(
			canvas.begin_placement(
				&"shop",
				Rect2(
					0,
					0,
					2,
					2
				)
			),
			0
		)
		for press: bool in [true, false]:
			var point: Vector2 = Vector2(
				100 if press else 116,
				100
			)
			if only_mouse:
				await _dispatch_pointer(
					_touch_event_for_device(
						0,
						press,
						point,
						1
					)
				)
			else:
				var physical: InputEventMouseButton = _mouse_button(
					MOUSE_BUTTON_LEFT,
					point,
					press
				)
				physical.device = 7
				await _dispatch_pointer(physical)
	Input.emulate_mouse_from_touch = original_mouse
	Input.emulate_touch_from_mouse = original_touch
	assert_eq(
		commits,
		[Vector2(16, 0), Vector2(16, 0)]
	)


func test_screen_touch_replays_use_the_last_world_preview_until_real_input() -> void:
	for scenario: String in [
		"move",
		"new_origin",
		"new_up",
		"zoom",
		"pan",
		"resize",
		"snap",
		"drag",
		"cancel",
	]:
		var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(200, 200))
		var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
		policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
		assert_true(canvas.set_input_policy(policy))
		var history: Array[Vector2] = []
		var commits: Array[Vector2] = []
		var _history: int = canvas.history_operation_requested.connect(
			func(operation: Dictionary) -> void:
				history.append(GFVariantData.get_option_vector2(operation, "world_position"))
		)
		var _commit: int = canvas.placement_committed.connect(
			func(report: Dictionary) -> void:
				var operation: Dictionary = GFVariantData.get_option_dictionary(report, "operation")
				commits.append(GFVariantData.get_option_vector2(operation, "world_position"))
		)
		assert_true(
			canvas.configure_grid(
				Vector2.ZERO,
				Vector2(10, 10)
			)
		)
		assert_gt(
			canvas.begin_placement(
				&"shop",
				Rect2(
					0,
					0,
					2,
					2
				),
				{ "snap_to_grid": scenario == "snap" }
			),
			0
		)
		var touch: InputEventScreenTouch = _touch_event(
			3,
			true,
			Vector2(100, 100)
		)
		var _down: int = canvas.handle_screen_input_event(touch)
		var _drag: int = canvas.handle_screen_input_event(
			_touch_drag_event(
				3,
				Vector2(106, 100)
			)
		)
		var preview: Vector2 = GFVariantData.get_option_vector2(
			canvas.get_placement_snapshot(),
			"world_position"
		)
		assert_eq(
			preview,
			Vector2(
				10 if scenario == "snap" else 6,
				0
			)
		)
		var release_x: float = 100.0
		match scenario:
			"move", "new_origin", "new_up":
				canvas.position.x += 5.0
				if scenario != "move":
					release_x = 105.0 if scenario == "new_origin" else 110.0
			"zoom":
				assert_true(canvas.set_view(Vector2.ZERO, 2.0))
			"resize":
				canvas.size.x += 20.0
			_:
				assert_true(
					canvas.set_view(
						Vector2(20, 0),
						1.0
					)
				)
		await get_tree().process_frame
		touch.long_press = true
		var _replay: int = canvas.handle_screen_input_event(touch)
		if scenario == "drag":
			release_x = 109.0
			var _move: int = canvas.handle_screen_input_event(
				_touch_drag_event(
					3,
					Vector2(release_x, 100)
				)
			)
		touch.canceled = scenario == "cancel"
		touch.pressed = false
		touch.position.x = release_x
		var _up: int = canvas.handle_screen_input_event(touch)
		assert_eq(
			touch.position,
			Vector2(release_x, 100)
		)
		var expected: Array[Vector2] = []
		if not touch.canceled:
			var local_x: float = release_x - (5.0 if scenario.begins_with("new_") else 0.0)
			expected.append(preview if release_x == 100.0 else canvas.canvas_to_world(Vector2(local_x, 100)))
		assert_eq(
			commits,
			expected,
			scenario
		)
		assert_eq(
			history,
			expected,
			scenario
		)


func test_touch_policy_selects_pans_and_can_disable_raw_touch() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.upsert_item(
			&"touch_target",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	var touch_position: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = (GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT)
	assert_true(canvas.set_input_policy(policy))
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				true,
				touch_position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				false,
				touch_position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["touch_target"])
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO,
		"触摸选择不得同时平移视图。"
	)

	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.PAN
	assert_true(canvas.set_input_policy(policy))
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				1,
				true,
				touch_position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event(
				1,
				touch_position + Vector2(20.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				1,
				false,
				touch_position + Vector2(20.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-20.0, 0.0)
	)

	policy.touch_enabled = false
	assert_true(canvas.set_input_policy(policy))
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				2,
				true,
				touch_position
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)


func test_touch_primary_none_ignores_single_touch_when_multitouch_is_disabled() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.NONE
	policy.touch_multi_pan_enabled = false
	policy.touch_multi_zoom_enabled = false
	assert_true(canvas.set_input_policy(policy))
	var start: Vector2 = Vector2(320.0, 240.0)
	var center_before: Vector2 = canvas.get_world_center()
	var zoom_before: float = canvas.get_zoom()

	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				true,
				start
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event(
				0,
				start + Vector2(40.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				false,
				start + Vector2(40.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.get_world_center(),
		center_before
	)
	assert_eq(
		canvas.get_zoom(),
		zoom_before
	)
	assert_true(canvas.get_selection().is_empty())
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)

	policy.touch_multi_pan_enabled = true
	assert_true(canvas.set_input_policy(policy))
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				1,
				true,
				start
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"启用多指行为时首触点必须被捕获以等待第二触点。"
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event(
				1,
				start + Vector2(40.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_world_center(),
		center_before,
		"NONE 单指移动不得应用多指 pan。"
	)
	assert_eq(
		canvas.get_zoom(),
		zoom_before
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				1,
				false,
				start + Vector2(40.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_touch_multi_pan_and_zoom_are_independently_configurable() -> void:
	var first_point: Vector2 = Vector2(300.0, 300.0)
	var second_point: Vector2 = Vector2(400.0, 300.0)
	var moved_first_point: Vector2 = Vector2(280.0, 300.0)

	var pan_canvas: GFSpatialCanvas2D = _make_canvas()
	var pan_expected: GFSpatialCanvas2D = _make_canvas()
	var pan_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	pan_policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.NONE
	pan_policy.touch_multi_pan_enabled = true
	pan_policy.touch_multi_zoom_enabled = false
	assert_true(pan_canvas.set_input_policy(pan_policy))
	assert_eq(
		pan_canvas.handle_input_event(
			_touch_event(
				0,
				true,
				first_point
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		pan_canvas.handle_input_event(
			_touch_event(
				1,
				true,
				second_point
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		pan_canvas.handle_input_event(_touch_drag_event(0, moved_first_point)),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(pan_expected.pan_by_canvas_delta(Vector2(-10.0, 0.0)))
	assert_eq(
		pan_canvas.get_world_center(),
		pan_expected.get_world_center()
	)
	assert_eq(
		pan_canvas.get_zoom(),
		pan_expected.get_zoom(),
		"禁用多指缩放后距离变化不得修改 zoom。"
	)
	var _pan_release_first: GFSpatialCanvas2D.InputDisposition = pan_canvas.handle_input_event(
		_touch_event(
			0,
			false,
			moved_first_point
		)
	)
	var _pan_release_second: GFSpatialCanvas2D.InputDisposition = pan_canvas.handle_input_event(
		_touch_event(
			1,
			false,
			second_point
		)
	)

	var zoom_canvas: GFSpatialCanvas2D = _make_canvas()
	var zoom_expected: GFSpatialCanvas2D = _make_canvas()
	var zoom_policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	zoom_policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.NONE
	zoom_policy.touch_multi_pan_enabled = false
	zoom_policy.touch_multi_zoom_enabled = true
	assert_true(zoom_canvas.set_input_policy(zoom_policy))
	assert_eq(
		zoom_canvas.handle_input_event(
			_touch_event(
				0,
				true,
				first_point
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		zoom_canvas.handle_input_event(
			_touch_event(
				1,
				true,
				second_point
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		zoom_canvas.handle_input_event(_touch_drag_event(0, moved_first_point)),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(
		zoom_expected.zoom_at(
			Vector2(340.0, 300.0),
			1.2
		)
	)
	assert_almost_eq(
		zoom_canvas.get_zoom(),
		zoom_expected.get_zoom(),
		0.001
	)
	assert_almost_eq(
		zoom_canvas.get_world_center().x,
		zoom_expected.get_world_center().x,
		0.001,
		"禁用多指平移后只允许焦点缩放产生的中心修正。"
	)
	assert_almost_eq(
		zoom_canvas.get_world_center().y,
		zoom_expected.get_world_center().y,
		0.001
	)
	var _zoom_release_first: GFSpatialCanvas2D.InputDisposition = zoom_canvas.handle_input_event(
		_touch_event(
			0,
			false,
			moved_first_point
		)
	)
	var _zoom_release_second: GFSpatialCanvas2D.InputDisposition = zoom_canvas.handle_input_event(
		_touch_event(
			1,
			false,
			second_point
		)
	)


func test_touch_select_multi_to_single_does_not_restart_selection() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.upsert_item(
			&"target",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var center: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				true,
				center
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				1,
				true,
				center + Vector2(40.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"第二触点应把未提交单指选择升级为多指手势。"
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event(
				1,
				center + Vector2(60.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				1,
				false,
				center + Vector2(60.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	var center_after_downgrade: Vector2 = canvas.get_world_center()
	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event(
				0,
				center + Vector2(10.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"降级后的剩余触点仍归当前手势所有，直到物理 release。"
	)
	assert_eq(
		canvas.get_world_center(),
		center_after_downgrade,
		"降级不得隐式切换为单指 pan。"
	)
	assert_true(
		canvas.get_selection().is_empty(),
		"降级不得隐式重启选择捕获。"
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				false,
				center + Vector2(10.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_touch_multi_pan_and_zoom_disabled_leave_additional_pointer_unowned() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.PAN
	policy.touch_multi_pan_enabled = false
	policy.touch_multi_zoom_enabled = false
	assert_true(canvas.set_input_policy(policy))
	var start: Vector2 = Vector2(100.0, 100.0)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				true,
				start
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				1,
				true,
				start + Vector2(30.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event(
				1,
				start + Vector2(40.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				1,
				false,
				start + Vector2(40.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"未接管的额外触点 press/drag/release 都必须继续传播。"
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event(
				0,
				start + Vector2(20.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-20.0, 0.0)
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				false,
				start + Vector2(20.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)


func test_raw_touch_capture_excludes_mouse_without_polluting_selection_or_view() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.upsert_item(
			&"target",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var target_position: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				true,
				target_position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	var center_before_mouse: Vector2 = canvas.get_world_center()
	var zoom_before_mouse: float = canvas.get_zoom()
	var mouse_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_LEFT,
		target_position + Vector2(80.0, 0.0),
		true
	)
	var mouse_drag: InputEventMouseMotion = InputEventMouseMotion.new()
	mouse_drag.position = target_position + Vector2(120.0, 0.0)
	mouse_drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	var mouse_release: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_LEFT,
		mouse_drag.position,
		false
	)
	var wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		target_position,
		true
	)

	var result: Dictionary = _resolve_wheel_from_current_view(canvas, wheel)
	var ignored: Dictionary = { "disposition": GFSpatialCanvas2D.InputDisposition.IGNORED, "target": {} }
	assert_eq(result, ignored)

	for conflicting_event: InputEvent in [
		mouse_press,
		mouse_drag,
		wheel,
		mouse_release,
	]:
		assert_eq(
			canvas.handle_input_event(conflicting_event),
			GFSpatialCanvas2D.InputDisposition.IGNORED,
			"raw touch 捕获期间全部鼠标事件（含 wheel）都必须继续传播。"
		)
	assert_eq(
		canvas.get_world_center(),
		center_before_mouse
	)
	assert_eq(
		canvas.get_zoom(),
		zoom_before_mouse
	)
	assert_true(
		canvas.get_selection().is_empty(),
		"冲突鼠标不得提交或改写触摸选择几何。"
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				0,
				false,
				target_position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["target"])
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_mouse_capture_excludes_raw_touch_until_matching_mouse_release() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.upsert_item(
			&"target",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var target_position: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				target_position,
				true
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	var touch_position: Vector2 = target_position + Vector2(100.0, 0.0)
	var center_before_touch: Vector2 = canvas.get_world_center()
	for conflicting_event: InputEvent in [
		_touch_event(
			7,
			true,
			touch_position
		),
		_touch_drag_event(
			7,
			touch_position + Vector2(30.0, 0.0)
		),
		_touch_event(
			7,
			false,
			touch_position + Vector2(30.0, 0.0)
		),
	]:
		assert_eq(
			canvas.handle_input_event(conflicting_event),
			GFSpatialCanvas2D.InputDisposition.IGNORED,
			"鼠标捕获期间 raw touch press/drag/release 都不得接管状态。"
		)
	assert_eq(
		canvas.get_world_center(),
		center_before_touch
	)
	assert_true(canvas.get_selection().is_empty())
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				target_position,
				false
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["target"])
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_mouse_capture_requires_matching_device_for_motion_release_and_cancel() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var capture_device: int = 3
	var foreign_device: int = 4
	_add_mouse_action_for_device(
		_PAN_ACTION,
		MOUSE_BUTTON_MIDDLE,
		GFSpatialCanvasInputPolicy.ModifierMask.NONE,
		capture_device
	)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.pan_mouse_button = MOUSE_BUTTON_NONE
	policy.pan_action = _PAN_ACTION
	assert_true(canvas.set_input_policy(policy))
	var start_position: Vector2 = Vector2(200.0, 150.0)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button_for_device(
				MOUSE_BUTTON_MIDDLE,
				start_position,
				true,
				capture_device
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)

	var foreign_motion: InputEventMouseMotion = InputEventMouseMotion.new()
	foreign_motion.device = foreign_device
	foreign_motion.position = start_position + Vector2(100.0, 0.0)
	foreign_motion.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	assert_eq(
		canvas.handle_input_event(foreign_motion),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO,
		"其他鼠标设备不得推动当前捕获。"
	)

	var foreign_release: InputEventMouseButton = _mouse_button_for_device(
		MOUSE_BUTTON_MIDDLE,
		foreign_motion.position,
		false,
		foreign_device
	)
	assert_eq(
		canvas.handle_input_event(foreign_release),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	var foreign_cancel: InputEventMouseButton = _mouse_button_for_device(
		MOUSE_BUTTON_MIDDLE,
		foreign_motion.position,
		false,
		foreign_device
	)
	foreign_cancel.canceled = true
	assert_eq(
		canvas.handle_input_event(foreign_cancel),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)

	var matching_motion: InputEventMouseMotion = InputEventMouseMotion.new()
	matching_motion.device = capture_device
	matching_motion.position = start_position + Vector2(20.0, 0.0)
	matching_motion.button_mask = MOUSE_BUTTON_MASK_MIDDLE
	assert_eq(
		canvas.handle_input_event(matching_motion),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-20.0, 0.0)
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button_for_device(
				MOUSE_BUTTON_MIDDLE,
				matching_motion.position,
				false,
				capture_device
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_raw_touch_capture_requires_matching_device_for_drag_release_and_cancel() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.upsert_item(
			&"target",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var capture_device: int = 7
	var foreign_device: int = 8
	var touch_index: int = 2
	var target_position: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	assert_eq(
		canvas.handle_input_event(
			_touch_event_for_device(
				touch_index,
				true,
				target_position,
				capture_device
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)

	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event_for_device(
				touch_index,
				target_position + Vector2(100.0, 0.0),
				foreign_device
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO
	)
	assert_true(canvas.get_selection().is_empty())
	var foreign_release: InputEventScreenTouch = _touch_event_for_device(
		touch_index,
		false,
		target_position + Vector2(100.0, 0.0),
		foreign_device
	)
	assert_eq(
		canvas.handle_input_event(foreign_release),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	var foreign_cancel: InputEventScreenTouch = _touch_event_for_device(
		touch_index,
		false,
		target_position,
		foreign_device
	)
	foreign_cancel.canceled = true
	assert_eq(
		canvas.handle_input_event(foreign_cancel),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event_for_device(
				touch_index + 1,
				true,
				target_position,
				foreign_device
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"其他触摸设备不得并入当前多指手势。"
	)

	assert_eq(
		canvas.handle_input_event(
			_touch_event_for_device(
				touch_index,
				false,
				target_position,
				capture_device
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["target"])
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_active_physical_capture_excludes_system_gestures_until_release() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var focus: Vector2 = Vector2(400.0, 300.0)
	var pan_gesture: InputEventPanGesture = InputEventPanGesture.new()
	pan_gesture.position = focus
	pan_gesture.delta = Vector2(25.0, -10.0)
	var magnify_gesture: InputEventMagnifyGesture = InputEventMagnifyGesture.new()
	magnify_gesture.position = focus
	magnify_gesture.factor = 2.0
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_MIDDLE,
				focus,
				true
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	for system_gesture: InputEvent in [pan_gesture, magnify_gesture]:
		assert_eq(
			canvas.handle_input_event(system_gesture),
			GFSpatialCanvas2D.InputDisposition.IGNORED,
			"鼠标捕获期间系统手势不得修改 Canvas。"
		)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO
	)
	assert_eq(
		canvas.get_zoom(),
		1.0
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_MIDDLE,
				focus,
				false
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)

	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				3,
				true,
				focus
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	for system_gesture: InputEvent in [pan_gesture, magnify_gesture]:
		assert_eq(
			canvas.handle_input_event(system_gesture),
			GFSpatialCanvas2D.InputDisposition.IGNORED,
			"raw touch 捕获期间系统手势不得修改 Canvas。"
		)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO
	)
	assert_eq(
		canvas.get_zoom(),
		1.0
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				3,
				false,
				focus
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	assert_eq(
		canvas.handle_input_event(pan_gesture),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"物理捕获结束后系统手势应恢复正常处理。"
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2(-25.0, 10.0)
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_cancel_releases_entire_physical_capture_after_policy_replacement() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	_add_key_action(_CANCEL_ACTION, KEY_Q)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.placement_cancel_action = _CANCEL_ACTION
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var position: Vector2 = Vector2(200.0, 150.0)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				4,
				true,
				position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(_key_event(KEY_Q)),
		GFSpatialCanvas2D.InputDisposition.CONSUMED,
		"显式 cancel 应释放 raw-touch owner 和 pointer tracking。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_drag_event(
				4,
				position + Vector2(20.0, 0.0)
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				4,
				false,
				position
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"cancel 后的陈旧 release 不得复活已结束捕获。"
	)

	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_MIDDLE,
				position,
				true
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(_key_event(KEY_Q)),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_MIDDLE,
				position,
				false
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)

	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				5,
				true,
				position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(canvas.set_input_policy(GFSpatialCanvasInputPolicy.new()))
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	canvas.cancel_input_capture()
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				5,
				false,
				position
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"显式取消必须释放旧 raw-touch 捕获。"
	)


func test_canceled_pointer_release_discards_capture_without_committing() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_true(
		canvas.upsert_item(
			&"target",
			Rect2(
				Vector2(-5.0, -5.0),
				Vector2(10.0, 10.0)
			)
		)
	)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.touch_primary_behavior = GFSpatialCanvasInputPolicy.TouchPrimaryBehavior.SELECT
	assert_true(canvas.set_input_policy(policy))
	var target_position: Vector2 = canvas.world_to_canvas(Vector2.ZERO)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				6,
				true,
				target_position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	var canceled_touch: InputEventScreenTouch = _touch_event(
		6,
		false,
		target_position
	)
	canceled_touch.canceled = true
	assert_eq(
		canvas.handle_input_event(canceled_touch),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(
		canvas.get_selection().is_empty(),
		"系统取消的 touch 不得提交选择。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				6,
				false,
				target_position
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"取消后的陈旧 release 不得恢复 capture。"
	)

	var history_commit_count: Array[int] = [0]
	canvas.set_history_hook(
		func(_operation: Dictionary) -> bool:
			history_commit_count[0] += 1
			return true
	)
	assert_gt(
		canvas.begin_placement(
			&"marker",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		0
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_LEFT,
				target_position,
				true
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	var canceled_mouse: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_LEFT,
		target_position,
		false
	)
	canceled_mouse.canceled = true
	assert_eq(
		canvas.handle_input_event(canceled_mouse),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(
		canvas.has_active_placement(),
		"系统取消的鼠标 release 不得提交 placement。"
	)
	assert_eq(
		history_commit_count[0],
		0
	)
	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)


func test_input_disable_releases_capture_without_clearing_placement() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	assert_gt(
		canvas.begin_placement(
			&"marker",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		0
	)
	var pan_press: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(100.0, 100.0),
		true
	)
	assert_eq(
		canvas.handle_input_event(pan_press),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	canvas.set_input_enabled(false)
	canvas.set_input_enabled(true)
	var stale_release: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_MIDDLE,
		Vector2(120.0, 100.0),
		false
	)
	assert_eq(
		canvas.handle_input_event(stale_release),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"禁用输入必须释放已捕获的 pan。"
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO
	)
	assert_true(
		canvas.has_active_placement(),
		"输入生命周期清理不得取消 placement。"
	)


func test_application_focus_loss_releases_mouse_capture_and_ignores_stale_release() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var position: Vector2 = Vector2(100.0, 100.0)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_MIDDLE,
				position,
				true
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)

	canvas.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)

	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	assert_eq(
		canvas.handle_input_event(
			_mouse_button(
				MOUSE_BUTTON_MIDDLE,
				position,
				false
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"应用失焦后的陈旧 release 不得恢复已释放的 mouse owner。"
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO
	)


func test_hiding_canvas_releases_raw_touch_capture_and_ignores_stale_release() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var position: Vector2 = Vector2(100.0, 100.0)
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				7,
				true,
				position
			)
		),
		GFSpatialCanvas2D.InputDisposition.CONSUMED
	)
	assert_true(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)

	canvas.hide()

	assert_false(
		GFVariantData.get_option_bool(
			canvas.get_debug_snapshot(),
			"input_active"
		)
	)
	canvas.show()
	assert_eq(
		canvas.handle_input_event(
			_touch_event(
				7,
				false,
				position
			)
		),
		GFSpatialCanvas2D.InputDisposition.IGNORED,
		"Canvas 隐藏后的陈旧 release 不得恢复已释放的 touch owner。"
	)
	assert_eq(
		canvas.get_world_center(),
		Vector2.ZERO
	)


func test_modifier_gated_wheel_bubbles_to_parent_scroll_container() -> void:
	var scroll: ScrollProbe = ScrollProbe.new()
	add_child_autofree(scroll)
	scroll.position = Vector2(40.0, 40.0)
	scroll.size = Vector2(200.0, 120.0)
	var content: Control = Control.new()
	content.custom_minimum_size = Vector2(200.0, 600.0)
	content.mouse_filter = Control.MOUSE_FILTER_PASS
	scroll.add_child(content)
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	canvas.size = content.custom_minimum_size
	content.add_child(canvas)
	var policy: GFSpatialCanvasInputPolicy = GFSpatialCanvasInputPolicy.new()
	policy.wheel_routing = GFSpatialCanvasInputPolicy.WheelRouting.MODIFIER_GATED
	policy.wheel_modifier_mask = GFSpatialCanvasInputPolicy.ModifierMask.CTRL
	assert_true(canvas.set_input_policy(policy))
	await wait_process_frames(2)

	var wheel_position: Vector2 = scroll.position + Vector2(80.0, 60.0)
	var plain_wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_DOWN,
		wheel_position,
		true
	)
	Input.parse_input_event(plain_wheel)
	await wait_process_frames(2)
	assert_gt(
		scroll.wheel_event_count,
		0,
		"未修饰 wheel 应冒泡到父 ScrollContainer。"
	)
	assert_eq(
		canvas.get_zoom(),
		1.0
	)

	var parent_count_before_ctrl: int = scroll.wheel_event_count
	var ctrl_wheel: InputEventMouseButton = _mouse_button(
		MOUSE_BUTTON_WHEEL_UP,
		wheel_position,
		true
	)
	ctrl_wheel.ctrl_pressed = true
	Input.parse_input_event(ctrl_wheel)
	await wait_process_frames(2)
	assert_eq(
		scroll.wheel_event_count,
		parent_count_before_ctrl,
		"Canvas 消费的 Ctrl+wheel 不得继续到父 ScrollContainer。"
	)
	assert_gt(
		canvas.get_zoom(),
		1.0
	)


func test_debug_snapshot_is_json_safe_and_excludes_callbacks_and_project_payloads() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	canvas.set_placement_validator(
		func(_preview: Dictionary) -> bool:
			return true
	)
	canvas.set_history_hook(
		func(_operation: Dictionary) -> bool:
			return true
	)
	assert_true(
		canvas.upsert_item(
			&"secret_item",
			Rect2(Vector2.ZERO, Vector2.ONE),
			{
				"exact_hit": func(
					_id: StringName,
					_point: Vector2,
					_bounds: Rect2
				) -> bool:
					return true,
			}
		)
	)
	assert_gt(
		canvas.begin_placement(
			&"secret_type",
			Rect2(Vector2.ZERO, Vector2.ONE)
		),
		0
	)

	var snapshot: Dictionary = canvas.get_debug_snapshot()
	var encoded: String = JSON.stringify(snapshot)
	assert_false(
		encoded.is_empty(),
		"诊断快照必须可 JSON 编码。"
	)
	assert_eq(
		encoded.find("Callable"),
		-1,
		"诊断不得泄露回调。"
	)
	assert_eq(
		encoded.find("payload"),
		-1,
		"诊断不得包含任意项目载荷。"
	)
	assert_eq(
		GFVariantData.get_option_int(snapshot, "item_count"),
		1
	)
	assert_true(GFVariantData.get_option_bool(snapshot, "placement_active"))


# --- 私有/辅助方法 ---

func test_system_pan_preserves_half_pixel_steps_at_large_world_centers() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var start: Vector2 = Vector2(1000000, 0)
	assert_true(canvas.set_view(start, 8.0))
	var origin: Vector2 = canvas.world_to_canvas(start)
	watch_signals(canvas)
	var pan: InputEventPanGesture = InputEventPanGesture.new()
	pan.position = Vector2(401.25, 299.75)
	pan.delta = Vector2(0.5, 0)
	for index: int in 16:
		assert_eq(
			canvas.handle_input_event(pan),
			GFSpatialCanvas2D.InputDisposition.CONSUMED
		)
	assert_eq(
		canvas.get_world_center(),
		start - Vector2.RIGHT
	)
	assert_eq(
		canvas.world_to_canvas(start) - origin,
		Vector2(8, 0)
	)
	assert_signal_emit_count(
		canvas,
		"view_changed",
		16
	)


func _input_listeners(canvas: GFSpatialCanvas2D) -> Array[Node]:
	var listeners: Array[Node] = []
	for child: Node in canvas.get_children(true):
		if child.is_processing_input():
			listeners.append(child)
	return listeners


func _make_canvas(canvas_size: Vector2 = Vector2(800.0, 600.0)) -> GFSpatialCanvas2D:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	add_child_autofree(canvas)
	canvas.size = canvas_size
	return canvas


func _resolve_wheel_from_current_view(canvas: GFSpatialCanvas2D, event: InputEventMouseButton) -> Dictionary:
	return canvas.resolve_wheel_zoom_target(
		event,
		canvas.get_world_center(),
		canvas.get_zoom()
	)


func _mouse_button(
	button_index: MouseButton,
	position: Vector2,
	pressed: bool
) -> InputEventMouseButton:
	var event: InputEventMouseButton = InputEventMouseButton.new()
	event.button_index = button_index
	event.position = position
	event.pressed = pressed
	return event


func _mouse_button_for_device(
	button_index: MouseButton,
	position: Vector2,
	pressed: bool,
	device: int
) -> InputEventMouseButton:
	var event: InputEventMouseButton = _mouse_button(
		button_index,
		position,
		pressed
	)
	event.device = device
	return event


func _key_event(keycode: Key) -> InputEventKey:
	var event: InputEventKey = InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	return event


func _touch_event(
	index: int,
	pressed: bool,
	position: Vector2
) -> InputEventScreenTouch:
	var event: InputEventScreenTouch = InputEventScreenTouch.new()
	event.index = index
	event.pressed = pressed
	event.position = position
	return event


func _touch_event_for_device(
	index: int,
	pressed: bool,
	position: Vector2,
	device: int
) -> InputEventScreenTouch:
	var event: InputEventScreenTouch = _touch_event(
		index,
		pressed,
		position
	)
	event.device = device
	return event


func _touch_drag_event(index: int, position: Vector2) -> InputEventScreenDrag:
	var event: InputEventScreenDrag = InputEventScreenDrag.new()
	event.index = index
	event.position = position
	return event


func _touch_drag_event_for_device(
	index: int,
	position: Vector2,
	device: int
) -> InputEventScreenDrag:
	var event: InputEventScreenDrag = _touch_drag_event(index, position)
	event.device = device
	return event


func _add_mouse_action(
	action_id: StringName,
	button_index: MouseButton,
	modifier_mask: int = GFSpatialCanvasInputPolicy.ModifierMask.NONE
) -> void:
	if InputMap.has_action(action_id):
		InputMap.erase_action(action_id)
	InputMap.add_action(action_id)
	var input_event: InputEventMouseButton = InputEventMouseButton.new()
	input_event.button_index = button_index
	_apply_modifier_mask(input_event, modifier_mask)
	InputMap.action_add_event(action_id, input_event)


func _add_mouse_action_for_device(
	action_id: StringName,
	button_index: MouseButton,
	modifier_mask: int,
	device: int
) -> void:
	if InputMap.has_action(action_id):
		InputMap.erase_action(action_id)
	InputMap.add_action(action_id)
	var input_event: InputEventMouseButton = InputEventMouseButton.new()
	input_event.device = device
	input_event.button_index = button_index
	_apply_modifier_mask(input_event, modifier_mask)
	InputMap.action_add_event(action_id, input_event)


func _add_key_action(action_id: StringName, keycode: Key) -> void:
	if InputMap.has_action(action_id):
		InputMap.erase_action(action_id)
	InputMap.add_action(action_id)
	var input_event: InputEventKey = InputEventKey.new()
	input_event.keycode = keycode
	InputMap.action_add_event(action_id, input_event)


func _apply_modifier_mask(event: InputEventMouseButton, modifier_mask: int) -> void:
	event.shift_pressed = ((modifier_mask & GFSpatialCanvasInputPolicy.ModifierMask.SHIFT) != 0)
	event.ctrl_pressed = ((modifier_mask & GFSpatialCanvasInputPolicy.ModifierMask.CTRL) != 0)
	event.alt_pressed = ((modifier_mask & GFSpatialCanvasInputPolicy.ModifierMask.ALT) != 0)
	event.meta_pressed = ((modifier_mask & GFSpatialCanvasInputPolicy.ModifierMask.META) != 0)


func _report_has_issue_kind(report: Dictionary, expected_kind: String) -> bool:
	for issue_value: Variant in GFVariantData.get_option_array(report, "issues"):
		var issue: Dictionary = GFVariantData.as_dictionary(issue_value)
		if GFVariantData.get_option_string(issue, "kind") == expected_kind:
			return true
	return false


# --- 内部类 ---

class MaliciousInputPolicy extends GFSpatialCanvasInputPolicy:
	var validate_call_count: int = 0
	var duplicate_call_count: int = 0

	func validate_policy() -> Dictionary:
		validate_call_count += 1
		return { "ok": true, "issues": [] }


	func duplicate_policy() -> GFSpatialCanvasInputPolicy:
		duplicate_call_count += 1
		return self


class MaliciousSelectionBinding extends GFSpatialCanvasSelectionModeBinding:
	var duplicate_call_count: int = 0

	func duplicate_binding() -> GFSpatialCanvasSelectionModeBinding:
		duplicate_call_count += 1
		return self


class ScrollProbe extends ScrollContainer:
	var wheel_event_count: int = 0

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mouse_event: InputEventMouseButton = event
			if (
				mouse_event.button_index
				in [
					MOUSE_BUTTON_WHEEL_UP,
					MOUSE_BUTTON_WHEEL_DOWN,
					MOUSE_BUTTON_WHEEL_LEFT,
					MOUSE_BUTTON_WHEEL_RIGHT,
				]
			):
				wheel_event_count += 1


func test_large_world_pan_and_bounded_pinch_publish_final_view_once() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas(Vector2(400, 300))
	var _view_changed: bool = canvas.set_view(
		Vector2(100000, 0),
		8
	)
	var states: Array[Dictionary] = []
	var capture_view: Callable = func(state: Dictionary) -> void:
		states.append(state)
	assert_eq(
		canvas.view_changed.connect(capture_view),
		OK
	)
	var start: Vector2 = canvas.world_to_canvas(Vector2(100000, 0))
	for i: int in 16:
		var _panned: bool = canvas.pan_by_canvas_delta(Vector2.RIGHT)
	assert_eq(
		states.size(),
		16
	)
	assert_almost_eq(
		(canvas.world_to_canvas(Vector2(100000, 0)) - start).x,
		16.0,
		0.001
	)
	var _view_changed_2: bool = canvas.set_view(
		canvas.get_world_center(),
		canvas.get_zoom()
	)
	assert_eq(
		states.size(),
		16
	)
	var _bounds_set: bool = canvas.set_world_bounds(Rect2(Vector2.ZERO, canvas.size))
	var _view_changed_3: bool = canvas.set_view(
		canvas.size / 2.0,
		1
	)
	var fixed: Vector2 = Vector2(150, 150)
	var anchor: Vector2 = canvas.canvas_to_world(fixed)
	var _disposition: GFSpatialCanvas2D.InputDisposition = canvas.handle_input_event(
		_touch_event(
			0,
			true,
			fixed
		)
	)
	var _disposition_2: GFSpatialCanvas2D.InputDisposition = canvas.handle_input_event(
		_touch_event(
			1,
			true,
			Vector2(250, 150)
		)
	)
	states.clear()
	var _disposition_3: GFSpatialCanvas2D.InputDisposition = canvas.handle_input_event(
		_touch_drag_event(
			1,
			Vector2(290, 150)
		)
	)
	assert_eq(
		states.size(),
		1
	)
	assert_almost_eq(
		canvas.get_zoom(),
		1.4,
		0.001
	)
	assert_lt(
		canvas.world_to_canvas(anchor).distance_to(fixed),
		0.01
	)


func test_rectangle_cursor_is_bounded_and_atomic_edits_publish_once() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var area: Rect2 = Rect2(
		0,
		0,
		10,
		10
	)
	var _configured: bool = canvas.configure_budgets({ "max_query_candidates": 2 })
	for id: String in [
		"C",
		"A",
		"B",
	]:
		var _upserted: bool = canvas.upsert_item(id, area)
	var top: Dictionary = canvas.query_rect_report(area)
	assert_eq(
		GFVariantData.get_option_packed_string_array(top, "ids"),
		PackedStringArray(["A", "B"])
	)
	assert_true(GFVariantData.get_option_bool(top, "truncated"))
	var scan: GFSpatialCanvasRectCursor = canvas.begin_rect_query(area)
	var sparse: GFSpatialCanvasRectCursor = canvas.begin_rect_query(
		Rect2(
			20,
			20,
			2,
			2
		)
	)
	var first: Dictionary = scan.read_page(2, 2)
	assert_eq(
		GFVariantData.get_option_string_name(first, "status"),
		&"more"
	)
	assert_eq(
		GFVariantData.get_option_int(first, "items_examined"),
		2
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(
			sparse.read_page(1, 1),
			"ids"
		).size(),
		0
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			sparse.read_page(1, 1),
			"status"
		),
		&"more"
	)
	var second: Dictionary = scan.read_page(2, 2)
	assert_eq(
		GFVariantData.get_option_string_name(second, "status"),
		&"done"
	)
	var all_ids: PackedStringArray = first.ids
	all_ids.append_array(GFVariantData.get_option_packed_string_array(second, "ids"))
	all_ids.sort()
	assert_eq(
		all_ids,
		PackedStringArray(
			[
				"A",
				"B",
				"C",
			]
		)
	)
	canvas.clear_items()
	var _configured_2: bool = canvas.configure_budgets({ "max_items": 1 })
	var _upserted_2: bool = canvas.upsert_item("A", area)
	var _selected: PackedStringArray = canvas.set_selection(PackedStringArray(["A"]))
	scan = canvas.begin_rect_query(area)
	var observed: Array = []
	var capture_selection: Callable = func(selection: PackedStringArray) -> void:
		observed.append([selection, canvas.query_rect_report(area).ids])
	assert_eq(
		canvas.selection_changed.connect(capture_selection),
		OK
	)
	assert_false(
		canvas.apply_item_edits(
			["A"],
			[
				{ "id": "B", "bounds": area },
				{ "id": "C", "bounds": area },
			]
		)
	)
	assert_eq(
		canvas.get_selection(),
		PackedStringArray(["A"])
	)
	assert_true(observed.is_empty())
	assert_eq(
		GFVariantData.get_option_packed_string_array(
			scan.read_page(),
			"ids"
		),
		PackedStringArray(["A"])
	)
	scan = canvas.begin_rect_query(area)
	assert_true(
		canvas.apply_item_edits(
			["A"],
			[
				{ "id": "B", "bounds": area },
			],
			PackedStringArray(["B"])
		)
	)
	assert_eq(
		observed,
		[
			[
				PackedStringArray(["B"]),
				PackedStringArray(["B"]),
			],
		]
	)
	assert_eq(
		GFVariantData.get_option_string_name(
			scan.read_page(),
			"status"
		),
		&"stale"
	)


func test_rect_walk_reuses_warm_tree_without_building_or_switching_during_scan() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	var expected: PackedStringArray = PackedStringArray()
	for i: int in 10000:
		var key: String = str(i + 1)
		var xy: Vector2 = Vector2(
			i % 100,
			floori(i / 100.0)
		) * 80.0
		var _added: bool = canvas.upsert_item(
			StringName(key),
			Rect2(
				xy,
				Vector2(32, 32)
			)
		)
		var _kept: bool = expected.append(key)
	expected.sort()
	var sparse: Rect2 = Rect2(
		7920,
		7920,
		40,
		40
	)
	var cold: GFSpatialCanvasRectCursor = canvas.begin_rect_query(sparse)
	var first: Dictionary = cold.read_page(1, 1)
	assert_eq(
		_page_status(first),
		&"more"
	)
	assert_eq(
		GFVariantData.get_option_int(first, "items_examined"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(first, "nodes_visited"),
		0
	)
	var still_cold: Dictionary = canvas.begin_rect_query(sparse).read_page(1, 1)
	assert_eq(
		GFVariantData.get_option_int(still_cold, "items_examined"),
		1
	)
	assert_eq(
		canvas.query_items_at(Vector2.ONE),
		PackedStringArray(["1"])
	)
	var warm: GFSpatialCanvasRectCursor = canvas.begin_rect_query(sparse)
	var head: Dictionary = warm.read_page(1, 1)
	assert_eq(
		_page_status(head),
		&"more"
	)
	assert_eq(
		GFVariantData.get_option_int(head, "nodes_visited"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(head, "items_examined"),
		0
	)
	assert_eq(
		_page_ids(head),
		PackedStringArray()
	)
	var rest: Dictionary = cold.read_page(10000, 256)
	assert_eq(
		_page_status(rest),
		&"done"
	)
	assert_eq(
		GFVariantData.get_option_int(rest, "nodes_visited"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(rest, "items_examined"),
		9999
	)
	assert_eq(
		_page_status(warm.read_page(0, 1)),
		&"invalid_budget"
	)
	assert_eq(
		_page_status(warm.read_page(1, 0)),
		&"invalid_budget"
	)
	var page: Dictionary = warm.read_page(255, 256)
	assert_eq(
		_page_status(page),
		&"done"
	)
	assert_eq(
		_page_ids(page),
		_page_ids(rest)
	)
	assert_eq(
		_page_ids(page),
		PackedStringArray(["10000"])
	)
	assert_lt(
		_page_work(page),
		255
	)
	assert_eq(
		_page_status(warm.read_page()),
		&"done"
	)
	assert_eq(
		_page_ids(warm.read_page()),
		PackedStringArray()
	)
	var full: Rect2 = Rect2(
		0,
		0,
		8000,
		8000
	)
	var report: Dictionary = canvas.query_rect_report(full)
	assert_true(GFVariantData.get_option_bool(report, "truncated"))
	var complete: Dictionary = _drain_rectangle(
		canvas.begin_rect_query(full),
		256,
		256
	)
	assert_eq(
		_page_ids(complete),
		expected
	)
	assert_eq(
		GFVariantData.get_option_int(complete, "pages"),
		40
	)
	assert_eq(
		GFVariantData.get_option_int(complete, "nodes"),
		0
	)
	var almost: Rect2 = Rect2(
		0,
		0,
		7900,
		8000
	)
	var near: Dictionary = _drain_rectangle(
		canvas.begin_rect_query(almost),
		256,
		256
	)
	var partial: PackedStringArray = PackedStringArray()
	for key: String in expected:
		if key.to_int() % 100 != 0:
			var _appended: bool = partial.append(key)
	assert_eq(
		_page_ids(near),
		partial
	)
	assert_lte(
		GFVariantData.get_option_int(near, "pages"),
		40
	)
	assert_gt(
		GFVariantData.get_option_int(near, "nodes"),
		0
	)
	assert_lt(
		GFVariantData.get_option_int(near, "nodes"),
		512
	)


func test_indexed_rectangle_resumes_inside_large_leaves_and_matches_linear_selection() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	for i: int in 128:
		var side: float = float(i % 10 + 1)
		var bounds: Rect2 = Rect2(
			-side,
			-side,
			2 * side,
			2 * side
		)
		var _accepted: bool = canvas.upsert_item(
			StringName(str(i + 1)),
			bounds,
			{ "selectable": false }
		)
	assert_true(
		canvas.upsert_item(
			&"far",
			Rect2(
				500,
				0,
				2,
				2
			)
		)
	)
	var area: Rect2 = Rect2(
		5,
		5,
		-10,
		-10
	)
	for contained: bool in [true, false]:
		var _invalidated: bool = canvas.upsert_item(
			&"far",
			Rect2(
				500,
				0,
				2,
				2
			)
		)
		var reference: Dictionary = _drain_rectangle(
			canvas.begin_rect_query(area, contained),
			64,
			32
		)
		var _hits: PackedStringArray = canvas.query_items_at(Vector2.ZERO)
		var actual: Dictionary = _drain_rectangle(
			canvas.begin_rect_query(area, contained),
			7,
			3
		)
		assert_eq(
			_page_ids(actual),
			_page_ids(reference)
		)
		assert_eq(
			GFVariantData.get_option_int(actual, "items"),
			128
		)
		assert_gt(
			GFVariantData.get_option_int(actual, "nodes"),
			0
		)
		var ids: PackedStringArray = _page_ids(actual)
		assert_eq(
			ids.size(),
			65 if contained else 128
		)
	var outside: GFSpatialCanvasRectCursor = canvas.begin_rect_query(
		Rect2(
			900,
			900,
			1,
			1
		)
	)
	var pruned: Dictionary = outside.read_page(1, 1)
	assert_eq(
		_page_status(pruned),
		&"done"
	)
	assert_eq(
		GFVariantData.get_option_int(pruned, "nodes_visited"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(pruned, "items_examined"),
		0
	)


func test_rejected_batch_preserves_cold_and_warm_cursors_on_normalization_overflow() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	for i: int in 128:
		var _added: bool = canvas.upsert_item(
			StringName(str(i)),
			Rect2(
				i * 4,
				0,
				3,
				3
			)
		)
	var area: Rect2 = Rect2(
		0,
		0,
		31,
		16
	)
	var cold: GFSpatialCanvasRectCursor = canvas.begin_rect_query(area)
	assert_eq(
		canvas.query_items_at(Vector2.ONE),
		PackedStringArray(["0"])
	)
	var warm: GFSpatialCanvasRectCursor = canvas.begin_rect_query(area)
	assert_eq(
		_page_status(cold.read_page(1, 1)),
		&"more"
	)
	assert_eq(
		GFVariantData.get_option_int(
			warm.read_page(1, 1),
			"nodes_visited"
		),
		1
	)
	# 单精度原始终点有限，翻转负宽度后再次相加会溢出。
	var overflow: Rect2 = Rect2(
		3.4028234663852886e38,
		0,
		-3 * pow(2, 103),
		4
	)
	assert_false(
		canvas.apply_item_edits(
			["10"],
			[
				{
					"id": "0",
					"bounds": Rect2(
						3000,
						0,
						1,
						1
					),
				},
				{ "id": "overflow", "bounds": overflow },
			]
		)
	)
	assert_null(canvas.begin_rect_query(overflow))
	assert_false(
		GFVariantData.get_option_bool(
			canvas.query_rect_report(overflow),
			"ok"
		)
	)
	var page: Dictionary = warm.read_page()
	assert_eq(
		_page_status(page),
		&"done"
	)
	assert_eq(
		_page_ids(page).size(),
		8
	)
	assert_eq(
		_page_status(cold.read_page()),
		&"done"
	)
	assert_eq(
		canvas.query_items_at(Vector2.ONE),
		PackedStringArray(["0"])
	)
	assert_eq(
		canvas.query_items_at(Vector2(41, 1)),
		PackedStringArray(["10"])
	)


func test_warm_single_leaf_rejects_disjoint_area_in_one_visit() -> void:
	var canvas: GFSpatialCanvas2D = _make_canvas()
	for i: int in 10000:
		var _added: bool = canvas.upsert_item(
			StringName(str(i)),
			Rect2(
				0,
				0,
				2,
				2
			)
		)
	var _hits: PackedStringArray = canvas.query_items_at(Vector2(4, 4))
	var cursor: GFSpatialCanvasRectCursor = canvas.begin_rect_query(
		Rect2(
			4,
			4,
			1,
			1
		)
	)
	var page: Dictionary = cursor.read_page(1, 1)
	assert_eq(
		_page_status(page),
		&"done"
	)
	assert_eq(
		GFVariantData.get_option_int(page, "nodes_visited"),
		1
	)
	assert_eq(
		GFVariantData.get_option_int(page, "items_examined"),
		0
	)
	assert_eq(
		_page_ids(page),
		PackedStringArray()
	)


func test_indexed_walk_stays_independent_and_rejects_invalidated_storage() -> void:
	var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
	for i: int in 96:
		var _added: bool = canvas.upsert_item(
			StringName(str(i)),
			Rect2(
				i * 4,
				0,
				2,
				2
			)
		)
	var _hits: PackedStringArray = canvas.query_items_at(Vector2.ONE)
	var area: Rect2 = Rect2(
		0,
		0,
		160,
		3
	)
	var a: GFSpatialCanvasRectCursor = canvas.begin_rect_query(area)
	var b: GFSpatialCanvasRectCursor = canvas.begin_rect_query(area)
	assert_eq(
		_page_status(a.read_page(1, 1)),
		&"more"
	)
	assert_eq(
		_page_status(b.read_page(2, 1)),
		&"more"
	)
	assert_false(
		canvas.apply_item_edits(
			["missing"],
			[]
		)
	)
	var first: Dictionary = _drain_rectangle(
		a,
		11,
		3
	)
	var second: Dictionary = _drain_rectangle(
		b,
		7,
		2
	)
	assert_eq(
		_page_ids(first),
		_page_ids(second)
	)
	var ids: PackedStringArray = _page_ids(first)
	assert_eq(
		ids.size(),
		40
	)
	var edited: GFSpatialCanvasRectCursor = canvas.begin_rect_query(area)
	assert_eq(
		_page_status(edited.read_page(8, 1)),
		&"more"
	)
	assert_true(
		canvas.apply_item_edits(
			["3"],
			[]
		)
	)
	assert_eq(
		_page_status(edited.read_page()),
		&"stale"
	)
	assert_eq(
		_page_ids(edited.read_page()),
		PackedStringArray()
	)
	var _reindexed: PackedStringArray = canvas.query_items_at(Vector2.ONE)
	var detached: GFSpatialCanvasRectCursor = canvas.begin_rect_query(area)
	canvas.free()
	assert_eq(
		_page_status(detached.read_page()),
		&"stale"
	)
	assert_eq(
		_page_status(a.read_page()),
		&"done"
	)


func _page_status(page: Dictionary) -> StringName:
	return page.status


func _page_ids(page: Dictionary) -> PackedStringArray:
	return page.ids


func _page_work(page: Dictionary) -> int:
	var nodes: int = page.nodes_visited
	var items: int = page.items_examined
	return nodes + items


func _drain_rectangle(
	cursor: GFSpatialCanvasRectCursor,
	work: int,
	results: int
) -> Dictionary:
	var ids: PackedStringArray = PackedStringArray()
	var nodes: int = 0
	var items: int = 0
	var pages: int = 0
	while pages < 1000:
		var page: Dictionary = cursor.read_page(work, results)
		var visits: int = page.nodes_visited
		var examined: int = page.items_examined
		var batch: PackedStringArray = _page_ids(page)
		assert_lte(
			visits + examined,
			work
		)
		assert_lte(
			batch.size(),
			results
		)
		pages += 1
		nodes += visits
		items += examined
		ids.append_array(batch)
		if _page_status(page) == &"done":
			ids.sort()
			return {
				"ids": ids,
				"pages": pages,
				"nodes": nodes,
				"items": items,
			}
		assert_eq(
			_page_status(page),
			&"more"
		)
		assert_gt(
			visits + examined,
			0
		)
		if _page_status(page) != &"more" or visits + examined == 0:
			break
	fail_test("Rectangle cursor did not finish.")
	return {}
