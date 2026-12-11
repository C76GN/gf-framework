# Compare public canvas operations with identical geometry in a headless process.
extends SceneTree


func _initialize() -> void:
	_measure.call_deferred()


func _measure() -> void:
	for width: int in [
		32,
		1024,
		1,
		0,
	]:
		var nodes: int = 0
		var references: int = 0
		var writes: Array[int] = []
		var first_pick: Array[int] = []
		var warm: Array[int] = []
		var relayout: Array[int] = []
		for sample: int in 6:
			var canvas: GFSpatialCanvas2D = GFSpatialCanvas2D.new()
			root.add_child(canvas)
			var start: int = Time.get_ticks_usec()
			if not _layout(
				canvas,
				width,
				Vector2.ZERO
			):
				quit(1)
				return
			writes.append(Time.get_ticks_usec() - start)
			start = Time.get_ticks_usec()
			var first: PackedStringArray = canvas.query_items_at(Vector2(30, 30))
			first_pick.append(Time.get_ticks_usec() - start)
			var wrong_count: bool = width > 0 and first.size() != 1
			if (
				first.is_empty()
				or first[0] != "1"
				or wrong_count
			):
				quit(1)
				return
			start = Time.get_ticks_usec()
			for repeat: int in 40:
				if canvas.query_items_at(Vector2(30, 30)) != first:
					quit(1)
					return
			warm.append(Time.get_ticks_usec() - start)
			start = Time.get_ticks_usec()
			if not _layout(
				canvas,
				width,
				Vector2(200, 0)
			) or canvas.query_items_at(Vector2(230, 30)) != first:
				quit(1)
				return
			relayout.append(Time.get_ticks_usec() - start)
			if sample == 0:
				# Inspect the measured instance after all timing, without rebuilding it.
				var index: GFSpatialQueryIndex2D = canvas.get("_query_index")
				var snapshot: Dictionary = index.get_debug_snapshot()
				nodes = GFVariantData.get_option_int(snapshot, "bvh_node_count")
				references = GFVariantData.get_option_int(snapshot, "bvh_stored_entries")
			canvas.free()
		print(
			"width=",
			width,
			" write_us=",
			_median(writes),
			" first_us=",
			_median(first_pick),
			" warm40_us=",
			_median(warm),
			" relayout_pick_us=",
			_median(relayout),
			" bvh_nodes=",
			nodes,
			" stored_entries=",
			references
		)
	quit(0)


func _layout(
	canvas: GFSpatialCanvas2D,
	width: int,
	offset: Vector2
) -> bool:
	for slot: int in 1024:
		var position: Vector2 = offset
		if width > 0:
			position += Vector2(
				slot % width,
				floori(float(slot) / width)
			) * 128
		if not canvas.upsert_item(
			StringName(str(slot + 1)),
			Rect2(
				position,
				Vector2(120, 120)
			)
		):
			return false
	return true


func _median(samples: Array[int]) -> int:
	samples.remove_at(0)
	samples.sort()
	return samples[2]
