# Run with Godot --headless --path . --script <this file>.
extends SceneTree


func _initialize() -> void:
	var x: PackedInt32Array = PackedInt32Array(
		[
			10,
			20,
			30,
		]
	)
	var dx: PackedInt32Array = PackedInt32Array(
		[
			1,
			2,
			3,
		]
	)
	var source: GFDataBatchPublication = _publisher(&"x", GFDataBatchSchema.NumericType.INT32)
	var derived: GFDataBatchPublication = _publisher(&"next_x", GFDataBatchSchema.NumericType.INT64)
	if source == null or derived == null:
		quit(1)
		return
	var expected: PackedInt64Array = PackedInt64Array(
		[
			33,
			11,
			33,
		]
	)
	var started: int = Time.get_ticks_usec()
	var rows: PackedInt32Array = _selected_rows()
	var gathered: Error = source.publish_gather_copy(
		{ &"x": x },
		3,
		3,
		rows,
		1,
		1
	)
	if gathered != OK or source.get_current().borrow_int32_column(0) != PackedInt32Array(
		[
			30,
			10,
			30,
		]
	):
		quit(1)
		return
	print(
		"gather_us=",
		Time.get_ticks_usec() - started
	)
	started = Time.get_ticks_usec()
	rows = _selected_rows()
	var published: Error = _compute_and_publish(
		derived,
		x,
		dx,
		rows,
		1
	)
	if published != OK or derived.get_current().borrow_int64_column(0) != expected:
		quit(1)
		return
	print(
		"script_compute_publish_read_us=",
		Time.get_ticks_usec() - started
	)
	# Optionally measure a real project plugin on exactly the same selected rows.
	var arguments: PackedStringArray = OS.get_cmdline_user_args()
	if not arguments.is_empty():
		var singleton_name: StringName = StringName(arguments[0])
		if not Engine.has_singleton(singleton_name):
			push_error("Project compute singleton unavailable: %s" % singleton_name)
			quit(1)
			return
		var backend: Callable = Callable(
			Engine.get_singleton(singleton_name),
			&"derive_next_x"
		)
		var measured: GFDataBatchPublication = _publisher(&"next_x", GFDataBatchSchema.NumericType.INT64)
		if not backend.is_valid() or measured == null:
			quit(1)
			return
		started = Time.get_ticks_usec()
		rows = _selected_rows()
		published = _compute_and_publish(
			measured,
			x,
			dx,
			rows,
			1,
			backend,
			false
		)
		if published != OK or measured.get_current().borrow_int64_column(0) != expected:
			push_error("Project output differs from the script reference or the adapter failed.")
			quit(1)
			return
		print(
			"project_compute_publish_read_us=",
			Time.get_ticks_usec() - started
		)
	# A project adapter returns null on failure. Recompute from the original columns.
	var failed_adapter: Callable = func(
		_x: PackedInt32Array,
		_dx: PackedInt32Array,
		_rows: PackedInt32Array
	) -> Variant:
		return null
	if _compute_and_publish(
		derived,
		x,
		dx,
		rows,
		2,
		failed_adapter
	) != OK or derived.get_current().borrow_int64_column(0) != expected:
		quit(1)
		return
	var previous: GFDataBatchSnapshot = derived.get_current()
	if _compute_and_publish(
		derived,
		x,
		dx,
		PackedInt32Array([3]),
		3,
		failed_adapter
	) == OK or derived.get_current() != previous:
		quit(1)
		return
	print("derived_column_example=PASS")
	quit(0)


func _selected_rows() -> PackedInt32Array:
	return PackedInt32Array(
		[
			2,
			0,
			2,
		]
	)


func _publisher(column: StringName, type: int) -> GFDataBatchPublication:
	var schema: GFDataBatchSchema = GFDataBatchSchema.create(
		column,
		1,
		[column],
		PackedInt32Array([type])
	)
	if schema == null:
		return null
	return GFDataBatchPublication.create(
		schema,
		&"example",
		1,
		3,
		64,
		null
	)


func _compute_and_publish(
	publication: GFDataBatchPublication,
	x: PackedInt32Array,
	dx: PackedInt32Array,
	rows: PackedInt32Array,
	revision: int,
	project_compute: Callable = Callable(),
	allow_fallback: bool = true
) -> Error:
	if x.size() != dx.size():
		return ERR_INVALID_DATA
	for row: int in rows:
		if row < 0 or row >= x.size():
			return ERR_INVALID_PARAMETER
	var candidate: Variant = null
	if project_compute.is_valid():
		candidate = project_compute.call(
			x,
			dx,
			rows
		)
	var values: PackedInt64Array = PackedInt64Array()
	var complete: bool = false
	if candidate is PackedInt64Array:
		values = candidate
		complete = values.size() == rows.size()
	if not complete:
		if not allow_fallback:
			return ERR_INVALID_DATA
		values = PackedInt64Array()
		if values.resize(rows.size()) != OK:
			return ERR_OUT_OF_MEMORY
		for slot: int in rows.size():
			var row: int = rows[slot]
			values[slot] = x[row] + dx[row]
	return publication.publish_copy(
		{ &"next_x": values },
		rows.size(),
		rows.size(),
		1,
		revision
	)
