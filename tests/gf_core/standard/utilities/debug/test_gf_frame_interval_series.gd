extends GutTest


func test_archive_matches_streaming_without_changing_borrowed_columns() -> void:
	for count: int in [
		0,
		7,
		97,
		960,
		GFFrameIntervalSeries.MAX_CAPACITY,
	]:
		var values: PackedInt64Array = PackedInt64Array()
		var breaks: PackedByteArray = PackedByteArray()
		var capacity: int = maxi(1, count)
		var stream: GFFrameIntervalSeries = GFFrameIntervalSeries.create(capacity)
		var missing: int = 0
		for row: int in count:
			var value: int = 50002 if row % 16 == 15 else 16667
			if row % 71 == 6:
				value = 0
			var marker: int = GFFrameIntervalSeries.Boundary.CONTINUE
			if row % 97 == 45:
				marker = GFFrameIntervalSeries.Boundary.SKIP
				missing += 4
				var _gap: bool = stream.break_continuity(4)
			else:
				if row % 89 == 11:
					marker = GFFrameIntervalSeries.Boundary.START
					var _pause: bool = stream.break_continuity()
				var _recorded: bool = stream.record_interval_us(value)
			var _added_value: bool = values.append(value)
			var _added_marker: bool = breaks.append(marker)
		var original_values: PackedInt64Array = values.duplicate()
		var original_breaks: PackedByteArray = breaks.duplicate()
		for width: int in [1, 30]:
			var archived: Dictionary = GFFrameIntervalSeries.summarize_archived(
				values,
				breaks,
				width,
				33333,
				missing
			)
			assert_true(archived.erase("max_window_start_row"))
			assert_true(archived.erase("max_window_end_row"))
			assert_eq(
				archived,
				stream.summarize(width, 33333)
			)
		assert_eq(values, original_values)
		assert_eq(breaks, original_breaks)


func test_archives_locate_identical_peak_durations_in_different_raw_rows() -> void:
	for start_row: int in [1, 4]:
		var intervals: PackedInt64Array = PackedInt64Array()
		var _sized_intervals: int = intervals.resize(8)
		intervals.fill(10000)
		for offset: int in 3:
			intervals[start_row + offset] = 40000
		var boundaries: PackedByteArray = PackedByteArray()
		var _sized_boundaries: int = boundaries.resize(intervals.size())
		var result: Dictionary = GFFrameIntervalSeries.summarize_archived(
			intervals,
			boundaries,
			3,
			33333,
			0
		)
		assert_eq(
			[
				result.max_window_us,
				result.max_window_start_row,
				result.max_window_end_row,
			],
			[
				120000,
				start_row,
				start_row + 2,
			]
		)


func test_archive_window_rows_use_raw_slice_offsets_and_the_earliest_complete_tie() -> void:
	var intervals: PackedInt64Array = PackedInt64Array(
		[
			99,
			9,
			4,
			4,
			4,
			0,
			4,
			4,
			4,
			9,
		]
	)
	var boundaries: PackedByteArray = PackedByteArray(
		[
			0,
			2,
			1,
			0,
			0,
			0,
			0,
			0,
			0,
			1,
		]
	)
	var result: Dictionary = GFFrameIntervalSeries.summarize_archived(
		intervals.slice(1),
		boundaries.slice(1),
		3,
		0,
		0
	)
	assert_eq(
		[
			result.max_window_us,
			result.max_window_start_row,
			result.max_window_end_row,
		],
		[
			12,
			1,
			3,
		]
	)
	var short_segments: Dictionary = GFFrameIntervalSeries.summarize_archived(
		PackedInt64Array(
			[
				4,
				4,
				4,
				4,
				4,
			]
		),
		PackedByteArray(
			[
				0,
				0,
				2,
				0,
				0,
			]
		),
		3,
		0,
		1
	)
	assert_eq(
		[
			short_segments.max_window_us,
			short_segments.max_window_start_row,
			short_segments.max_window_end_row,
		],
		[
			null,
			null,
			null,
		]
	)
	var ordinary: Dictionary = GFFrameIntervalSeries.summarize_archived(
		intervals,
		boundaries,
		3,
		0
	)
	assert_eq(
		[ordinary.max_window_start_row, ordinary.max_window_end_row],
		[2, 4]
	)


func test_archive_boundaries_prevent_a_window_between_large_neighbors() -> void:
	var consecutive: PackedInt64Array = PackedInt64Array([40, 50])
	var continuous: Dictionary = GFFrameIntervalSeries.summarize_archived(
		consecutive,
		PackedByteArray([0, 0]),
		2,
		40
	)
	var full_window: int = continuous.max_window_us
	assert_eq(full_window, 90)
	var restarted: Dictionary = GFFrameIntervalSeries.summarize_archived(
		consecutive,
		PackedByteArray([0, 1]),
		2,
		40
	)
	assert_eq(
		[restarted.max_window_us, restarted.total_us],
		[null, 90]
	)
	for skipped: bool in [false, true]:
		var intervals: PackedInt64Array = PackedInt64Array(
			[
				40,
				99 if skipped else 0,
				50,
			]
		)
		var boundaries: PackedByteArray = PackedByteArray(
			[
				0,
				2 if skipped else 0,
				0,
			]
		)
		var result: Dictionary = GFFrameIntervalSeries.summarize_archived(
			intervals,
			boundaries,
			2,
			40
		)
		assert_eq(
			[
				result.ok,
				result.max_window_us,
				result.sample_count,
				result.total_us,
				result.over_budget_count,
				result.rejected_count,
			],
			[
				true,
				null,
				2,
				90,
				1,
				0 if skipped else 1,
			]
		)


func test_archive_rejects_invalid_inputs_and_preserves_overflow_semantics() -> void:
	var values: PackedInt64Array = PackedInt64Array([9223372036854775807, 1])
	var breaks: PackedByteArray = PackedByteArray([0, 0])
	assert_eq(
		GFFrameIntervalSeries.summarize_archived(
			values,
			breaks,
			1,
			0
		),
		{ "ok": false, "error": &"duration_overflow" }
	)
	assert_eq(
		GFFrameIntervalSeries.summarize_archived(
			values,
			breaks,
			0,
			0
		),
		{ "ok": false, "error": &"invalid_query" }
	)
	assert_eq(
		GFFrameIntervalSeries.summarize_archived(
			values,
			breaks,
			1,
			-1
		),
		{ "ok": false, "error": &"invalid_query" }
	)
	assert_eq(
		GFFrameIntervalSeries.summarize_archived(
			values,
			breaks,
			1,
			0,
			-1
		),
		{ "ok": false, "error": &"invalid_archive" }
	)
	breaks[0] = 3
	assert_eq(
		GFFrameIntervalSeries.summarize_archived(
			values,
			breaks,
			1,
			0
		),
		{ "ok": false, "error": &"invalid_archive" }
	)
	assert_eq(
		GFFrameIntervalSeries.summarize_archived(
			values,
			PackedByteArray(),
			1,
			0
		),
		{ "ok": false, "error": &"invalid_archive" }
	)
	var too_many: int = GFFrameIntervalSeries.MAX_CAPACITY + 1
	assert_eq(
		values.resize(too_many),
		OK
	)
	assert_eq(
		breaks.resize(too_many),
		OK
	)
	assert_eq(
		GFFrameIntervalSeries.summarize_archived(
			values,
			breaks,
			1,
			0
		),
		{ "ok": false, "error": &"invalid_archive" }
	)


func test_same_distribution_has_different_contiguous_windows() -> void:
	for clustered: bool in [true, false]:
		var series: GFFrameIntervalSeries = GFFrameIntervalSeries.create(120)
		for index: int in range(120):
			var slow: bool = (index >= 40 and index <= 45) if clustered else index % 20 == 10
			assert_true(series.record_interval_us(50000 if slow else 16667))
		var summary: Dictionary = series.summarize(30, 16667)
		assert_eq(
			summary,
			{
				"ok": true,
				"capacity": 120,
				"sample_count": 120,
				"total_us": 2200038,
				"mean_us": 18333.65,
				"p95_us": 16667,
				"p99_us": 50000,
				"over_budget_count": 6,
				"max_window_us": 700008 if clustered else 566676,
				"evicted_count": 0,
				"missing_count": 0,
				"rejected_count": 0,
			}
		)


func test_ring_wrap_and_discontinuities_match_a_full_window_scan() -> void:
	var series: GFFrameIntervalSeries = GFFrameIntervalSeries.create(7)
	var values: Array[int] = []
	var segments: Array[int] = []
	var segment: int = 0
	var missing: int = 0
	var rejected: int = 0
	var accepted: int = 0
	for index: int in range(40):
		if index % 9 == 3:
			missing += 2
			segment += 1
			assert_true(series.break_continuity(2))
		if index % 13 == 4:
			rejected += 1
			segment += 1
			assert_false(series.record_interval_us(0))
		else:
			accepted += 1
			var value: int = index * 17 % 29 + 1
			assert_true(series.record_interval_us(value))
			values.append(value)
			segments.append(segment)
			if values.size() > 7:
				var _old_value: int = values.pop_front()
				var _old_segment: int = segments.pop_front()
		for width: int in range(1, 10):
			var longest: int = 0
			for start: int in range(values.size() - width + 1):
				if segments[start] != segments[start + width - 1]:
					continue
				var sum_us: int = 0
				for offset: int in range(width):
					sum_us += values[start + offset]
				longest = maxi(longest, sum_us)
			var expected: Variant = null
			if longest > 0:
				expected = longest
			var summary: Dictionary = series.summarize(width, 17)
			assert_eq(
				[
					summary.ok,
					summary.max_window_us,
					summary.missing_count,
					summary.rejected_count,
					summary.evicted_count,
				],
				[
					true,
					expected,
					missing,
					rejected,
					accepted - values.size(),
				]
			)


func test_bounds_empty_saturation_overflow_and_recovery() -> void:
	const MAX_I64: int = 9223372036854775807
	assert_null(GFFrameIntervalSeries.create(0))
	assert_null(GFFrameIntervalSeries.create(GFFrameIntervalSeries.MAX_CAPACITY + 1))
	var unprepared: GFFrameIntervalSeries = GFFrameIntervalSeries.new()
	assert_false(unprepared.record_interval_us(1))
	assert_eq(
		unprepared.summarize(1, 1),
		{ "ok": false, "error": &"unprepared" }
	)
	var series: GFFrameIntervalSeries = GFFrameIntervalSeries.create(2)
	var empty: Dictionary = series.summarize(1, 0)
	assert_eq(
		empty,
		{
			"ok": true,
			"capacity": 2,
			"sample_count": 0,
			"total_us": 0,
			"mean_us": null,
			"p95_us": null,
			"p99_us": null,
			"over_budget_count": 0,
			"max_window_us": null,
			"evicted_count": 0,
			"missing_count": 0,
			"rejected_count": 0,
		}
	)
	assert_eq(
		series.summarize(0, 1),
		{ "ok": false, "error": &"invalid_query" }
	)
	assert_eq(
		series.summarize(1, -1),
		{ "ok": false, "error": &"invalid_query" }
	)
	assert_true(series.break_continuity(MAX_I64))
	assert_true(series.break_continuity(10))
	assert_true(series.record_interval_us(MAX_I64))
	assert_false(series.break_continuity(-1))
	assert_true(series.record_interval_us(1))
	assert_eq(
		series.summarize(2, 1),
		{ "ok": false, "error": &"duration_overflow" }
	)
	assert_true(series.record_interval_us(2))
	var recovered: Dictionary = series.summarize(2, 1)
	assert_eq(
		recovered,
		{
			"ok": true,
			"capacity": 2,
			"sample_count": 2,
			"total_us": 3,
			"mean_us": 1.5,
			"p95_us": 2,
			"p99_us": 2,
			"over_budget_count": 1,
			"max_window_us": 3,
			"evicted_count": 1,
			"missing_count": MAX_I64,
			"rejected_count": 0,
		}
	)
	assert_true(series.break_continuity())
	assert_true(series.record_interval_us(5))
	assert_true(series.summarize(2, 0).max_window_us == null)


func test_operation_timeline_breaks_overwrites_and_compares_retained_samples() -> void:
	var series: GFFrameIntervalSeries = GFFrameIntervalSeries.create(2)
	var reference: GFFrameIntervalSeries = GFFrameIntervalSeries.create(2)
	assert_true(reference.record_interval_us(20))
	assert_true(
		series.record_operation(
			25,
			20,
			"open",
			"shop"
		)
	)
	var first_operation: String = series.get_timeline()[0].operation
	assert_eq(first_operation, "open")
	assert_true(series.break_continuity())
	assert_true(
		series.record_operation(
			30,
			20,
			"close"
		)
	)
	assert_true(series.record_interval_us(10))
	var rows: Array[Dictionary] = series.get_timeline()
	var first_index: int = rows[0].index
	var starts_segment: bool = rows[0].segment_start
	assert_eq(first_index, 1)
	assert_true(starts_segment)
	assert_false(rows[1].has("operation"))
	rows[0].operation = "mutated"
	var retained_operation: String = series.get_timeline()[0].operation
	assert_eq(retained_operation, "close")
	var comparison: Dictionary = series.compare_with(
		reference,
		1,
		20
	)
	var p95_delta: int = comparison.delta.p95_us
	var rate_delta: float = comparison.over_budget_rate_delta
	assert_eq(p95_delta, 10)
	assert_eq(rate_delta, 0.5)
	var longer_window_ok: bool = series.compare_with(
		reference,
		2,
		20
	).ok
	assert_false(longer_window_ok)


func test_peak_preview_preserves_spikes_and_segment_markers() -> void:
	var series: GFFrameIntervalSeries = GFFrameIntervalSeries.create(5)
	assert_true(series.record_interval_us(2))
	assert_true(
		series.record_operation(
			100,
			10,
			"save"
		)
	)
	assert_true(series.record_interval_us(5))
	assert_true(series.break_continuity())
	assert_true(series.record_interval_us(5))
	assert_true(series.record_interval_us(3))
	var peaks: Array[Dictionary] = series.get_peak_timeline(2)
	assert_eq(
		peaks.size(),
		2
	)
	var operation: String = peaks[0].operation
	var first_index: int = peaks[0].index
	var second_index: int = peaks[1].index
	var contains_break: bool = peaks[1].contains_break
	var count: int = series.summarize(1, 10).sample_count
	assert_eq(operation, "save")
	assert_eq(first_index, 1)
	assert_eq(second_index, 2)
	assert_true(contains_break)
	assert_eq(count, 5)
	assert_true(series.get_peak_timeline(0).is_empty())
