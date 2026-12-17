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
