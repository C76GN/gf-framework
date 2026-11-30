extends GutTest


class ClientSelection extends GFDataBatchRowSelection:
	var validation_callback_called: bool = false

	func _matches_revision(_candidate_revision: RefCounted) -> bool:
		validation_callback_called = true
		return false


func test_membership_versions_and_frozen_readers() -> void:
	var query: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false)
	var other: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false)
	var unissued: ClientSelection = ClientSelection.new()
	assert_eq(
		query.validate_current(unissued),
		ERR_DOES_NOT_EXIST
	)
	assert_false(unissued.validation_callback_called)
	var sign_bit: int = 1 << 63
	var flags: PackedInt64Array = PackedInt64Array(
		[
			1,
			sign_bit | 1,
			3,
			sign_bit | 3,
		]
	)
	var candidates: PackedInt32Array = PackedInt32Array(
		[
			3,
			1,
			0,
			2,
		]
	)
	var selected: GFDataBatchRowSelection = query.select_members(
		candidates,
		flags,
		sign_bit | 1,
		2
	)
	assert_eq(selected.error, OK)
	assert_eq(
		selected.rows,
		PackedInt32Array([1])
	)
	assert_true(query.is_current(selected))
	assert_false(other.is_current(selected))
	assert_eq(
		other.validate_current(selected),
		ERR_DOES_NOT_EXIST
	)
	assert_eq(
		other.validate_current(null),
		ERR_INVALID_PARAMETER
	)
	var second: GFDataBatchRowSelection = query.select_members(
		candidates,
		flags,
		1
	)
	assert_eq(second.rows, candidates)
	flags[1] = 0
	flags[2] = sign_bit | 1
	query.invalidate()
	assert_false(query.is_current(second))
	assert_false(query.is_current(selected))
	assert_eq(
		query.validate_current(selected),
		ERR_DOES_NOT_EXIST
	)
	assert_eq(
		selected.rows,
		PackedInt32Array([1])
	)
	var refreshed: GFDataBatchRowSelection = query.select_members(
		candidates,
		flags,
		sign_bit | 1,
		2
	)
	assert_eq(
		refreshed.rows,
		PackedInt32Array([2])
	)
	assert_true(query.is_current(refreshed))
	var empty: GFDataBatchRowSelection = query.select_members(
		candidates,
		flags,
		1,
		1
	)
	assert_true(query.is_current(empty))
	assert_true(empty.rows.is_empty())
	var bounded: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false, 0)
	var denied: GFDataBatchRowSelection = bounded.select_members(
		candidates,
		flags,
		0
	)
	assert_eq(denied.error, ERR_OUT_OF_MEMORY)
	assert_false(bounded.is_current(denied))
	assert_eq(
		bounded.validate_current(denied),
		ERR_OUT_OF_MEMORY
	)
	assert_true(denied.rows.is_empty())
	assert_null(GFDataBatchRowQuery.create(false, -1))
	assert_eq(
		query.select_members(
			PackedInt32Array([0, 0]),
			flags,
			0
		).error,
		ERR_INVALID_DATA
	)
	assert_eq(
		query.select_members(
			PackedInt32Array([-1]),
			flags,
			0
		).error,
		ERR_INVALID_DATA
	)
	assert_eq(
		query.select_members(
			PackedInt32Array([4]),
			flags,
			0
		).error,
		ERR_INVALID_DATA
	)


func test_group_first_uses_earliest_eligible_relation_and_preserves_candidate_order() -> void:
	var query: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false)
	var order: PackedInt32Array = PackedInt32Array(
		[
			4,
			0,
			3,
			1,
			2,
		]
	)
	var ranks: PackedInt32Array = PackedInt32Array(
		[
			2,
			0,
			1,
			4,
		]
	)
	var keys: Array[PackedInt32Array] = [
		PackedInt32Array(
			[
				0,
				3,
				2,
				0,
				-1,
			]
		),
		PackedInt32Array(
			[
				1,
				88,
				2,
				-1,
				2,
			]
		),
	]
	var guards: Array[PackedInt32Array] = [
		PackedInt32Array(),
		PackedInt32Array(
			[
				0,
				7,
				0,
				0,
				0,
			]
		),
	]
	var excluded: PackedInt32Array = PackedInt32Array([0, 7])
	var result: GFDataBatchRowSelection = query.group_first(
		order,
		keys,
		ranks,
		4,
		guards,
		excluded
	)
	assert_eq(result.error, OK)
	assert_eq(
		result.rows,
		PackedInt32Array(
			[
				0,
				4,
				2,
				3,
			]
		)
	)
	assert_eq(
		result.offsets,
		PackedInt32Array(
			[
				0,
				1,
				3,
				4,
				4,
			]
		)
	)
	assert_eq(
		order,
		PackedInt32Array(
			[
				4,
				0,
				3,
				1,
				2,
			]
		)
	)
	var invalid: GFDataBatchRowSelection = query.group_first(
		order,
		keys,
		ranks,
		4
	)
	assert_eq(invalid.error, ERR_INVALID_DATA)
	assert_true(invalid.rows.is_empty())
	assert_true(invalid.offsets.is_empty())
	assert_false(query.is_current(invalid))
	assert_eq(
		query.group_first(
			order,
			keys,
			ranks,
			4,
			guards
		).error,
		ERR_INVALID_PARAMETER
	)
	assert_eq(
		query.group_first(
			order,
			keys,
			ranks,
			3
		).error,
		ERR_INVALID_DATA
	)
	var no_candidates: GFDataBatchRowSelection = query.group_first(
		PackedInt32Array(),
		keys,
		ranks,
		4
	)
	assert_eq(no_candidates.error, OK)
	assert_eq(
		no_candidates.offsets,
		PackedInt32Array(
			[
				0,
				0,
				0,
				0,
				0,
			]
		)
	)
	var no_groups: GFDataBatchRowSelection = query.group_first(
		PackedInt32Array(),
		[PackedInt32Array()],
		PackedInt32Array(),
		0
	)
	assert_eq(
		no_groups.offsets,
		PackedInt32Array([0])
	)


func test_rank_matches_full_width_cutoff_and_source_order() -> void:
	var query: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false)
	var groups: PackedInt32Array = PackedInt32Array()
	var priorities: PackedInt64Array = PackedInt64Array()
	var identities: PackedInt64Array = PackedInt64Array()
	var expected: PackedInt32Array = PackedInt32Array()
	for row: int in 208:
		var value: int = 208 - row
		var _group_appended: bool = groups.append(0 if row < 112 else 1)
		var _priority_appended: bool = priorities.append(0)
		var _id_appended: bool = identities.append((value << 32) | value)
		if row >= 16:
			var _expected_appended: bool = expected.append(row)
	var result: GFDataBatchRowSelection = query.select_ranked(
		groups,
		PackedInt32Array([96, 192]),
		priorities,
		identities
	)
	assert_eq(result.error, OK)
	assert_eq(result.rows, expected)
	assert_true(result.offsets.is_empty())
	var minimum: int = 1 << 63
	groups = PackedInt32Array(
		[
			0,
			0,
			0,
			1,
			1,
			2,
		]
	)
	priorities = PackedInt64Array(
		[
			1,
			0,
			0,
			minimum,
			minimum,
			0,
		]
	)
	identities = PackedInt64Array(
		[
			minimum,
			-2,
			-2,
			9223372036854775807,
			minimum,
			0,
		]
	)
	result = query.select_ranked(
		groups,
		PackedInt32Array(
			[
				1,
				1,
				0,
			]
		),
		priorities,
		identities
	)
	assert_eq(
		result.rows,
		PackedInt32Array([1, 4])
	)
	assert_true(query.is_current(result))
	var budgets: PackedInt32Array = PackedInt32Array(
		[
			0,
			0,
			0,
		]
	)
	var empty: GFDataBatchRowSelection = query.select_ranked(
		groups,
		budgets,
		priorities,
		identities
	)
	assert_true(query.is_current(empty))
	assert_true(empty.rows.is_empty())
	budgets[1] = -1
	assert_eq(
		query.select_ranked(
			groups,
			budgets,
			priorities,
			identities
		).error,
		ERR_INVALID_DATA
	)
	assert_eq(
		query.select_ranked(
			groups,
			PackedInt32Array([0]),
			priorities,
			identities
		).error,
		ERR_INVALID_DATA
	)
	assert_eq(
		query.select_ranked(
			groups,
			budgets,
			priorities,
			PackedInt64Array()
		).error,
		ERR_INVALID_PARAMETER
	)
	var bounded: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false, 8)
	assert_eq(
		bounded.select_ranked(
			groups,
			budgets,
			priorities,
			identities
		).error,
		ERR_OUT_OF_MEMORY
	)


func test_ranked_rows_match_independent_pairwise_order_and_bounds() -> void:
	var query: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false)
	var groups: PackedInt32Array = PackedInt32Array()
	var priorities: PackedInt64Array = PackedInt64Array()
	var ids: PackedInt64Array = PackedInt64Array()
	for seed_value: int in 12:
		groups.clear()
		priorities.clear()
		ids.clear()
		for row: int in 61:
			var _group_appended: bool = groups.append((row * 7 + seed_value) % 4)
			var _priority_appended: bool = priorities.append(((row * 3 + seed_value) % 5 - 2) << 48)
			var _id_appended: bool = ids.append(((row + seed_value) % 3 - 1) << 59)
		var budgets: PackedInt32Array = PackedInt32Array(
			[
				0,
				1,
				seed_value + 2,
				999,
			]
		)
		var expected: PackedInt32Array = PackedInt32Array()
		for row: int in groups.size():
			var ahead: int = 0
			for other: int in groups.size():
				if groups[other] != groups[row]:
					continue
				if priorities[other] < priorities[row]:
					ahead += 1
				elif priorities[other] == priorities[row]:
					if ids[other] < ids[row]:
						ahead += 1
					elif ids[other] == ids[row] and other < row:
						ahead += 1
			if ahead < budgets[groups[row]]:
				var _expected_appended: bool = expected.append(row)
		var result: GFDataBatchRowSelection = query.select_ranked(
			groups,
			budgets,
			priorities,
			ids
		)
		assert_eq(result.error, OK)
		assert_eq(result.rows, expected)
	var excess: PackedInt32Array = PackedInt32Array()
	assert_eq(
		excess.resize(GFDataBatchRowQuery.MAX_GROUPS + 1),
		OK
	)
	assert_eq(
		query.select_ranked(
			groups,
			excess,
			priorities,
			ids
		).error,
		ERR_INVALID_PARAMETER
	)


func test_phase_membership_matches_domain_owner_through_replay_and_restore() -> void:
	# Authority holds stable IDs, qualification and physical layout. Two readers share one result per phase.
	var initial: Array = [
		[30, 3],
		[10, 1],
		[20, 3],
	]
	var changes: Array = [
		[
			[
				"set",
				10,
				3,
			],
			[
				"set",
				20,
				1,
			],
		],
		[
			[
				"drop",
				30,
				0,
			],
			[
				"add",
				35,
				3,
			],
		],
		[
			[
				"set",
				10,
				1,
			],
			[
				"set",
				20,
				3,
			],
		],
	]
	var continuous: Array = _run_phases(initial, changes)
	var replay: Array = _run_phases(initial, changes)
	assert_eq(replay, continuous)
	var checkpoint: Array = continuous[1].authority
	var resumed: Array = _run_phases(
		checkpoint,
		changes.slice(1)
	)
	assert_eq(
		resumed,
		continuous.slice(1)
	)
	var phase_0_ids: PackedInt64Array = continuous[0].visible
	assert_eq(
		phase_0_ids,
		PackedInt64Array([30, 20])
	)
	var phase_1_ids: PackedInt64Array = continuous[1].visible
	assert_eq(
		phase_1_ids,
		PackedInt64Array([30, 10])
	)
	var phase_2_ids: PackedInt64Array = continuous[2].visible
	assert_eq(
		phase_2_ids,
		PackedInt64Array([10, 35])
	)
	var phase_3_ids: PackedInt64Array = continuous[3].visible
	assert_eq(
		phase_3_ids,
		PackedInt64Array([20, 35])
	)


func _run_phases(initial: Array, changes: Array) -> Array:
	var query: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false)
	var authority: Array = initial.duplicate(true)
	var trace: Array = []
	var previous: GFDataBatchRowSelection = null
	for phase: int in range(changes.size() + 1):
		if phase > 0:
			for change: Array in changes[phase - 1]:
				var id: int = change[1]
				if change[0] == "add":
					authority.append([id, change[2]])
				else:
					for index: int in authority.size():
						if authority[index][0] == id:
							if change[0] == "drop":
								authority.remove_at(index)
							else:
								authority[index][1] = change[2]
							break
			query.invalidate()
			assert_false(query.is_current(previous))
		var candidates: PackedInt32Array = PackedInt32Array()
		var flags: PackedInt64Array = PackedInt64Array()
		var expected: PackedInt64Array = PackedInt64Array()
		for entry: Array in authority:
			var _candidate_appended: bool = candidates.append(flags.size())
			var bits: int = entry[1]
			var _flags_appended: bool = flags.append(bits)
			if bits == 3:
				var stable_id: int = entry[0]
				var _expected_appended: bool = expected.append(stable_id)
		var selection: GFDataBatchRowSelection = query.select_members(
			candidates,
			flags,
			3
		)
		assert_eq(selection.error, OK)
		var visible: PackedInt64Array = PackedInt64Array()
		for row: int in selection.rows:
			var stable_id: int = authority[row][0]
			var _visible_appended: bool = visible.append(stable_id)
		assert_eq(visible, expected)
		assert_true(query.is_current(selection))
		# A second reader resolves the first eligible stable ID from the same phase selection.
		var focused_id: Variant = null
		if not selection.rows.is_empty():
			var first_row: int = selection.rows[0]
			focused_id = authority[first_row][0]
		var expected_focus: Variant = null
		if not expected.is_empty():
			expected_focus = expected[0]
		assert_eq(
			[focused_id],
			[expected_focus]
		)
		trace.append(
			{
				"authority": authority.duplicate(true),
				"visible": visible,
				"focused_id": focused_id,
			}
		)
		previous = selection
	return trace
