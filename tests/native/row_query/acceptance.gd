extends RefCounted


static func check(expect_native: bool) -> Array[String]:
	var failures: Array[String] = []
	var automatic: GFDataBatchRowQuery = GFDataBatchRowQuery.create()
	var portable: GFDataBatchRowQuery = GFDataBatchRowQuery.create(false)
	if automatic.uses_native() != expect_native or portable.uses_native():
		failures.append("Unexpected row-query backend selection.")
		return failures
	for query: GFDataBatchRowQuery in [portable, automatic]:
		var order: PackedInt32Array = PackedInt32Array([4, 1, 3, 0])
		var bits: PackedInt64Array = PackedInt64Array([1, 3, 0, 3, -1])
		var members: GFDataBatchRowSelection = query.select_members(order, bits, 3, 4)
		if members.error != OK or members.rows != PackedInt32Array([1, 3]):
			failures.append("Membership ordering or exclusion differs.")
		var keys: Array[PackedInt32Array] = [PackedInt32Array([1, 2, -1, 0, 0]), PackedInt32Array([-1, 1, -1, 77, 1])]
		var guards: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array([0, 0, 0, 1, 0])]
		var ranks: PackedInt32Array = PackedInt32Array([1, 0, 3])
		var grouped: GFDataBatchRowSelection = query.group_first(order, keys, ranks, 3, guards, PackedInt32Array([0, 1]))
		if grouped.error != OK or grouped.rows != PackedInt32Array([4, 1, 0, 3]) or grouped.offsets != PackedInt32Array([0, 3, 4, 4]):
			failures.append("Earliest relation, stable groups or empty group differs.")
		if query.group_first(order, keys, ranks, 3).error != ERR_INVALID_DATA:
			failures.append("Enabled invalid relation was accepted.")
		var groups: PackedInt32Array = PackedInt32Array()
		var priorities: PackedInt64Array = PackedInt64Array()
		var ids: PackedInt64Array = PackedInt64Array()
		var expected: PackedInt32Array = PackedInt32Array()
		for row: int in 208:
			var v: int = 208 - row
			var _group_appended: bool = groups.append(0 if row < 112 else 1)
			var _priority_appended: bool = priorities.append(0)
			var _id_appended: bool = ids.append((v << 32) | v)
			if row >= 16:
				var _expected_appended: bool = expected.append(row)
		var ranked: GFDataBatchRowSelection = query.select_ranked(groups, PackedInt32Array([96, 192]), priorities, ids)
		if ranked.error != OK or ranked.rows != expected or not query.is_current(ranked):
			failures.append("Full-width ranked cutoff or source order differs.")
		var collision: GFDataBatchRowSelection = query.select_ranked(
			PackedInt32Array([0, 0, 0, 0]), PackedInt32Array([1]),
			PackedInt64Array([0, 0, 0, 0]), PackedInt64Array([4294967296, -4294967296, -4294967296, 1])
		)
		if collision.error != OK or collision.rows != PackedInt32Array([1]):
			failures.append("High identity bits, signed order or exact-tie source order were lost.")
		var empty: GFDataBatchRowSelection = query.select_ranked(groups, PackedInt32Array([0, 0]), priorities, ids)
		if empty.error != OK or not empty.rows.is_empty():
			failures.append("Zero quotas must return an empty success.")
		query.invalidate()
		if query.is_current(members) or query.is_current(ranked):
			failures.append("Source invalidation accepted stale rows.")
	var worker: Thread = Thread.new()
	if worker.start(_check_worker.bind(automatic)) != OK:
		failures.append("Unable to start the worker-thread fallback check.")
	elif worker.wait_to_finish() != true:
		failures.append("Worker-thread row query did not use the portable path.")
	return failures


static func _check_worker(query: GFDataBatchRowQuery) -> bool:
	if query.uses_native():
		return false
	var result: GFDataBatchRowSelection = query.select_members(PackedInt32Array([0]), PackedInt64Array([3]), 1)
	return result.error == OK and result.rows == PackedInt32Array([0]) and query.validate_current(result) == OK
