## 整数坐标行号索引的顺序、闭区间、容量、失效和外部精确筛选。
extends GutTest


func test_grid_keeps_cell_order_original_rows_duplicates_and_both_endpoints() -> void:
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	var xs: PackedInt32Array = PackedInt32Array(
		[
			10,
			-1,
			-10,
			0,
			-11,
			0,
			-1,
			9,
			20,
			-10,
		]
	)
	var ys: PackedInt32Array = PackedInt32Array(
		[
			10,
			0,
			-10,
			-1,
			0,
			0,
			0,
			-1,
			0,
			10,
		]
	)
	var rows: PackedInt32Array = PackedInt32Array()
	var _allocated: int = rows.resize(10)
	var expected: PackedInt32Array = PackedInt32Array(
		[
			2,
			3,
			7,
			1,
			6,
			5,
			9,
			0,
			-1,
			-1,
		]
	)
	for _rebuild: int in 2:
		rows.fill(-1)
		assert_eq(
			grid.rebuild(
				xs,
				ys,
				10,
				144
			),
			OK
		)
		assert_eq(
			grid.get_index_bytes(),
			144
		)
		assert_eq(
			grid.count_candidates(Vector2i.ZERO, 10),
			8
		)
		assert_eq(
			grid.query_into(
				Vector2i.ZERO,
				10,
				rows
			),
			8
		)
		assert_eq(rows, expected)
		assert_eq(
			grid.query_into(
				Vector2i(-1, 0),
				0,
				rows
			),
			2
		)
		assert_eq(
			rows[0],
			1
		)
		assert_eq(
			rows[1],
			6
		)
		assert_eq(
			grid.count_candidates(
				Vector2i(90, 0),
				10
			),
			0
		)
		assert_eq(
			grid.count_candidates(
				Vector2i(0, -11),
				0
			),
			0
		)
		assert_eq(
			grid.count_candidates(
				Vector2i(-21, 0),
				1
			),
			1
		)
	var small: PackedInt32Array = PackedInt32Array([77])
	assert_eq(
		grid.query_into(
			Vector2i(-1, 0),
			0,
			small
		),
		GFPointGridIndex2D.SCAN_REQUIRED
	)
	assert_eq(
		small,
		PackedInt32Array([77])
	)
	assert_eq(
		grid.query_into(
			Vector2i.ZERO,
			-1,
			small
		),
		GFPointGridIndex2D.INVALID_QUERY
	)
	assert_eq(
		grid.count_candidates(Vector2i.ZERO, -1),
		GFPointGridIndex2D.INVALID_QUERY
	)
	assert_eq(
		small[0],
		77
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			10,
			143
		),
		ERR_OUT_OF_MEMORY
	)
	assert_eq(
		grid.get_index_bytes(),
		0
	)
	assert_eq(
		grid.query_into(
			Vector2i.ZERO,
			10,
			rows
		),
		GFPointGridIndex2D.SCAN_REQUIRED
	)


func test_grid_rebuild_invalidates_and_never_borrows_coordinate_columns() -> void:
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	var xs: PackedInt32Array = PackedInt32Array([0, 10])
	var ys: PackedInt32Array = PackedInt32Array([0, 0])
	var output: PackedInt32Array = PackedInt32Array([-1, -1])
	assert_eq(
		grid.count_candidates(Vector2i.ZERO, 0),
		GFPointGridIndex2D.SCAN_REQUIRED
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			10
		),
		OK
	)
	xs.reverse()
	assert_eq(
		grid.query_into(
			Vector2i.ZERO,
			0,
			output
		),
		1
	)
	assert_eq(
		output[0],
		0
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			10
		),
		OK
	)
	assert_eq(
		grid.query_into(
			Vector2i.ZERO,
			0,
			output
		),
		1
	)
	assert_eq(
		output[0],
		1
	)
	assert_eq(
		grid.rebuild(
			xs,
			PackedInt32Array(),
			10
		),
		ERR_INVALID_PARAMETER
	)
	assert_eq(
		grid.count_candidates(Vector2i.ZERO, 0),
		GFPointGridIndex2D.SCAN_REQUIRED
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			0
		),
		ERR_INVALID_PARAMETER
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			1,
			-1
		),
		ERR_INVALID_PARAMETER
	)
	assert_eq(
		grid.rebuild(
			PackedInt32Array(),
			PackedInt32Array(),
			10,
			0
		),
		OK
	)
	assert_eq(
		grid.get_index_bytes(),
		0
	)
	assert_eq(
		grid.query_into(
			Vector2i.ZERO,
			0,
			output
		),
		0
	)
	grid.clear()
	assert_eq(
		grid.query_into(
			Vector2i.ZERO,
			0,
			output
		),
		GFPointGridIndex2D.SCAN_REQUIRED
	)


func test_grid_limits_extreme_span_before_multiplication_and_clips_radius() -> void:
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	var xs: PackedInt32Array = PackedInt32Array([-2147483648, 2147483647])
	var ys: PackedInt32Array = PackedInt32Array([2147483647, -2147483648])
	var output: PackedInt32Array = PackedInt32Array([-1, -1])
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			1,
			9223372036854775807
		),
		ERR_OUT_OF_MEMORY
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			9223372036854775807,
			36
		),
		OK
	)
	assert_eq(
		grid.query_into(
			Vector2i(-2147483648, 2147483647),
			9223372036854775807,
			output
		),
		2
	)
	assert_eq(
		output,
		PackedInt32Array([1, 0])
	)
	assert_eq(
		grid.query_into(
			Vector2i(-2147483648, 2147483647),
			0,
			output
		),
		1
	)
	assert_eq(
		output[0],
		0
	)
	xs = PackedInt32Array([16777216, 16777217])
	ys.fill(-3)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			1
		),
		OK
	)
	assert_eq(
		grid.query_into(
			Vector2i(16777217, -3),
			0,
			output
		),
		1
	)
	assert_eq(
		output[0],
		1
	)


func test_grid_counts_clustered_rows_even_when_a_distant_outlier_expands_bounds() -> void:
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	var xs: PackedInt32Array = PackedInt32Array()
	var _allocated: int = xs.resize(100000)
	xs.fill(2144999)
	xs[99999] = 0
	assert_eq(
		grid.rebuild(
			xs,
			xs,
			128000
		),
		OK
	)
	var center: Vector2i = Vector2i(2000000, 2000000)
	assert_eq(
		grid.count_candidates(center, 240000),
		99999
	)
	var output: PackedInt32Array = PackedInt32Array([42])
	assert_eq(
		grid.query_into(
			center,
			240000,
			output
		),
		GFPointGridIndex2D.SCAN_REQUIRED
	)
	assert_eq(
		output[0],
		42
	)


func test_grid_exact_external_filter_matches_linear_scan() -> void:
	var random: RandomNumberGenerator = RandomNumberGenerator.new()
	random.seed = 351
	var xs: PackedInt32Array = PackedInt32Array()
	var ys: PackedInt32Array = PackedInt32Array()
	var rows: PackedInt32Array = PackedInt32Array()
	var _allocated: int = rows.resize(1024)
	for _i: int in rows.size():
		var _x_added: bool = xs.append(random.randi_range(-512, 512))
		var _y_added: bool = ys.append(random.randi_range(-512, 512))
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	for size: int in [
		9,
		32,
		127,
	]:
		assert_eq(
			grid.rebuild(
				xs,
				ys,
				size
			),
			OK
		)
		for sample: int in 16:
			var center: Vector2i = Vector2i(
				xs[sample],
				ys[sample]
			)
			var radius: int = random.randi_range(1, 200)
			var count: int = grid.query_into(
				center,
				radius,
				rows
			)
			assert_eq(
				count,
				grid.count_candidates(center, radius)
			)
			var expected: PackedInt32Array = PackedInt32Array()
			var actual: PackedInt32Array = PackedInt32Array()
			for row: int in xs.size():
				if center.distance_squared_to(
					Vector2i(
						xs[row],
						ys[row]
					)
				) <= radius * radius:
					var _included: bool = expected.append(row)
			for index: int in count:
				var row: int = rows[index]
				if center.distance_squared_to(
					Vector2i(
						xs[row],
						ys[row]
					)
				) <= radius * radius:
					var _matched: bool = actual.append(row)
			actual.sort()
			assert_eq(actual, expected)


func test_full_width_query_starts_at_requested_cell_row_and_keeps_output_tail() -> void:
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	var xs: PackedInt32Array = PackedInt32Array(
		[
			0,
			0,
			0,
		]
	)
	var ys: PackedInt32Array = PackedInt32Array(
		[
			0,
			10,
			20,
		]
	)
	var center: Vector2i = Vector2i(0, 10)
	var output: PackedInt32Array = PackedInt32Array([77, 88])
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			10
		),
		OK
	)
	assert_eq(
		grid.count_candidates(center, 0),
		1
	)
	assert_eq(
		grid.query_into(
			center,
			0,
			output
		),
		1
	)
	assert_eq(
		output,
		PackedInt32Array([1, 88])
	)


func test_full_width_query_distinguishes_grid_row_cell_offset_and_input_row() -> void:
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	# 格行 1 从格号 2 开始。偏移 3 对应原行 4，查询按格顺序返回原行 4、3。
	var xs: PackedInt32Array = PackedInt32Array(
		[
			0,
			10,
			11,
			10,
			9,
			0,
		]
	)
	var ys: PackedInt32Array = PackedInt32Array(
		[
			0,
			0,
			0,
			14,
			14,
			20,
		]
	)
	var center: Vector2i = Vector2i(9, 14)
	var output: PackedInt32Array = PackedInt32Array(
		[
			77,
			88,
			99,
		]
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			10
		),
		OK
	)
	assert_eq(
		grid.count_candidates(center, 1),
		2
	)
	assert_eq(
		grid.query_into(
			center,
			1,
			output
		),
		2
	)
	assert_eq(
		output,
		PackedInt32Array(
			[
				4,
				3,
				99,
			]
		)
	)

	var exact: PackedInt32Array = PackedInt32Array([77, 88])
	assert_eq(
		grid.query_into(
			center,
			1,
			exact
		),
		2
	)
	assert_eq(
		exact,
		PackedInt32Array([4, 3])
	)
	var short_buffer: PackedInt32Array = PackedInt32Array([77])
	assert_eq(
		grid.query_into(
			center,
			1,
			short_buffer
		),
		GFPointGridIndex2D.SCAN_REQUIRED
	)
	assert_eq(
		short_buffer,
		PackedInt32Array([77])
	)

	# 同一起点覆盖两行，结束位置必须包含最后一行。
	var lower: Vector2i = Vector2i(9, 19)
	assert_eq(
		grid.count_candidates(lower, 1),
		3
	)
	assert_eq(
		grid.query_into(
			lower,
			1,
			output
		),
		3
	)
	assert_eq(
		output,
		PackedInt32Array(
			[
				4,
				3,
				5,
			]
		)
	)


func test_indexed_members_can_lose_and_regain_eligibility_without_rebuild() -> void:
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	# (11, 1) 在闭方框内、圆外。(19, 0) 在方框外，仍是同格候选。
	var xs: PackedInt32Array = PackedInt32Array(
		[
			11,
			9,
			10,
			11,
			19,
		]
	)
	var ys: PackedInt32Array = PackedInt32Array(
		[
			0,
			0,
			0,
			1,
			0,
		]
	)
	var members: PackedInt32Array = PackedInt32Array(
		[
			0,
			1,
			2,
			3,
			4,
		]
	)
	var flags: PackedByteArray = PackedByteArray(
		[
			1,
			1,
			0,
			1,
			1,
		]
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			10
		),
		OK
	)
	for eligible: int in [
		0,
		1,
		0,
	]:
		flags[2] = eligible
		var expected: PackedInt32Array = PackedInt32Array()
		for row: int in xs.size():
			var dx: int = xs[row] - 10
			if flags[row] == 1 and dx * dx + ys[row] * ys[row] <= 1:
				var _added: bool = expected.append(row)
		assert_eq(
			_eligible_rows(
				grid,
				xs,
				ys,
				members,
				flags
			),
			expected
		)


func test_omitted_member_requires_updated_input_and_original_row_mapping() -> void:
	var grid: GFPointGridIndex2D = GFPointGridIndex2D.new()
	var members: PackedInt32Array = PackedInt32Array(
		[
			0,
			1,
			3,
		]
	)
	var flags: PackedByteArray = PackedByteArray(
		[
			1,
			1,
			0,
			1,
		]
	)
	var xs: PackedInt32Array = PackedInt32Array(
		[
			11,
			9,
			101,
		]
	)
	var ys: PackedInt32Array = PackedInt32Array(
		[
			0,
			0,
			2,
		]
	)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			10
		),
		OK
	)
	flags[2] = 1
	flags[3] = 0
	assert_eq(
		_eligible_rows(
			grid,
			xs,
			ys,
			members,
			flags
		),
		PackedInt32Array([0, 1])
	)
	var _members_appended: bool = members.append(2)
	var _xs_appended: bool = xs.append(10)
	var _ys_appended: bool = ys.append(0)
	assert_eq(
		grid.rebuild(
			xs,
			ys,
			10
		),
		OK
	)
	assert_eq(
		_eligible_rows(
			grid,
			xs,
			ys,
			members,
			flags
		),
		PackedInt32Array(
			[
				0,
				1,
				2,
			]
		)
	)


func _eligible_rows(
	grid: GFPointGridIndex2D,
	xs: PackedInt32Array,
	ys: PackedInt32Array,
	members: PackedInt32Array,
	flags: PackedByteArray
) -> PackedInt32Array:
	var output: PackedInt32Array = PackedInt32Array()
	var _allocated: int = output.resize(members.size())
	var center: Vector2i = Vector2i(10, 0)
	var radius: int = 1
	var count: int = grid.query_into(
		center,
		radius,
		output
	)
	var result: PackedInt32Array = PackedInt32Array()
	for index: int in count:
		var slot: int = output[index]
		var row: int = members[slot]
		var point: Vector2i = Vector2i(
			xs[slot],
			ys[slot]
		)
		if flags[row] == 1 and center.distance_squared_to(point) <= radius * radius:
			var _added: bool = result.append(row)
	result.sort()
	return result
