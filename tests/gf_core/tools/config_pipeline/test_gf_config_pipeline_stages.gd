## 测试 Config Pipeline 的版本化 IR 与独立编译阶段契约。
extends GutTest


# --- 常量 ---

const BatchProfile = preload("fixtures/batch_profile.gd")
const VariantAccess = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _TEST_GF_CONFIG_PIPELINE_STAGES_UNIT: Array[StringName] = [
	&"TrackedStageA",
	&"TrackedStageB",
	&"OtherStampStage",
	&"StampStage",
]


# --- 私有变量 ---

var _temporary_paths: Array[String] = []


# --- Godot 生命周期方法 ---

func before_each() -> void:
	var _author_dir: Error = DirAccess.make_dir_recursive_absolute("user://gf-author")
	_temporary_paths.clear()


func after_each() -> void:
	for path: String in _temporary_paths:
		var absolute_path: String = ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(absolute_path):
			var _remove_result: Error = DirAccess.remove_absolute(absolute_path)
	_temporary_paths.clear()


# --- 测试 ---

func test_ir_adapter_boundary_never_invokes_business_setters_for_records_or_metadata() -> void:
	const SOURCE: String = """extends Resource
static var pool: Array = [7]
static var assignments: int = 0
@export_storage var levels: Array = [7]:
	set(value):
		assignments += 1
		levels = pool if value == pool else value
"""
	var path: String = _write_text(
		"user://gf-author/" + GFUuid.generate_v4() + ".gd",
		SOURCE
	)
	var script: GDScript = ResourceLoader.load(path)
	var author_entry: Resource = script.new()
	var initial: int = script.get(&"assignments")
	var input: Dictionary = { "entry": author_entry }
	var raw: GFConfigPipelineIR = GFConfigPipelineIR.create(
		&"db",
		"",
		input
	)
	var rows: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		&"items",
		"",
		&"csv",
		[input]
	)
	var target: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	for read: GFConfigIRReadResult in [
		raw.get_metadata(),
		raw.duplicate_ir().get_metadata(),
		rows.get_records(),
		rows.duplicate_ir().get_records(),
	]:
		assert_false(read.success)
		assert_eq(read.error, "ir_resource_adapter_required")
	_assert_outcome(
		raw.seal(),
		false
	)
	_assert_outcome(
		rows.validate_contract(),
		false
	)
	_assert_outcome(
		target.materialize_table(rows),
		false
	)
	# 项目适配器只交出有意义的值。后续读取与生成不得重跑原脚本。
	var values: Array = author_entry.get(&"levels")
	var adapted: Dictionary = {
		"id": 1,
		"entry": { "levels": values },
		"view": values,
	}
	var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		&"items",
		"",
		&"csv",
		[adapted]
	)
	var first: Dictionary = target.materialize_table(table)
	var second: Dictionary = target.materialize_table(table.duplicate_ir())
	_assert_outcome(first, true)
	_assert_outcome(second, true)
	var one: Dictionary = first.table.records[0]
	var two: Dictionary = second.table.records[0]
	one.entry.levels[0] = 42
	var shared: Array = one.view
	assert_eq(
		shared,
		[42]
	)
	for independent: Array in [
		two.entry.levels,
		table.get_records().value[0].view,
		values,
	]:
		assert_eq(
			independent,
			[7]
		)
	var total: int = script.get(&"assignments")
	assert_eq(total, initial)


func test_ir_adapter_boundary_keeps_defensive_author_setters_outside_the_compiler() -> void:
	const SOURCE: String = """extends Resource
@export_storage var payload: Variant:
	set(value):
		if value is Dictionary:
			payload = { "inner": value.inner.duplicate() }
		elif value != null:
			payload = value.duplicate()
"""
	var path: String = _write_text(
		"user://gf-author/" + GFUuid.generate_v4() + ".gd",
		SOURCE
	)
	var script: GDScript = ResourceLoader.load(path)
	for inner: Variant in [
		[7],
		PackedByteArray([7]),
		PackedFloat64Array([7]),
	]:
		for nested: bool in [false, true]:
			var holder: Resource = script.new()
			holder.set(
				&"payload",
				{ "inner": inner } if nested else inner
			)
			var stored: Variant = holder.get(&"payload")
			var shared: Variant = stored.inner if nested else stored
			var direct: GFConfigPipelineIR = GFConfigPipelineIR.create(
				&"db",
				"",
				{ "entry": holder }
			)
			_assert_outcome(
				direct.seal(),
				false
			)
			var metadata: Dictionary = {
				"entry": { "payload": stored },
				"view": shared,
			}
			var ir: GFConfigPipelineIR = GFConfigPipelineIR.create(
				&"db",
				"",
				metadata
			)
			var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
				&"items",
				"",
				&"csv",
				[
					{ "id": 1, "view": shared },
				],
				null,
				{},
				metadata
			)
			_assert_outcome(
				ir.seal(),
				true
			)
			var one: Dictionary = ir.get_metadata().value
			var two: Dictionary = ir.duplicate_ir().get_metadata().value
			var result: Dictionary = GFConfigPipelineTargetStage.new().materialize_table(table)
			_assert_outcome(result, true)
			var data: GFConfigTableResource = result.table
			for view: Dictionary in [one, data.metadata]:
				var payload: Variant = view.entry.payload
				var values: Variant = payload.inner if nested else payload
				assert_eq(
					typeof(values),
					typeof(inner)
				)
				assert_true(is_same(view.view, values))
				values[0] = 9
			var linked: bool = data.records[0].view[0] == 9
			assert_true(linked)
			var intact: bool = shared[0] == 7 and two.view[0] == 7
			assert_true(intact)


func test_ir_declarations_restore_compiled_values_after_the_author_is_released() -> void:
	var curve: Curve = Curve.new()
	var _start: int = curve.add_point(Vector2.ZERO)
	var _end: int = curve.add_point(Vector2.ONE)
	var path: Curve2D = Curve2D.new()
	path.add_point(Vector2(30, 60))
	var frames: SpriteFrames = SpriteFrames.new()
	frames.add_animation(&"jump")
	var animation: Animation = Animation.new()
	var track: int = animation.add_track(Animation.TYPE_VALUE)
	animation.track_set_path(track, ^".:position")
	var _key: int = animation.track_insert_key(
		track,
		0.0,
		Vector2(1, 2)
	)
	var weak: WeakRef = weakref(curve)
	var list: Array[Curve] = [curve]
	list.make_read_only()
	var ir: GFConfigPipelineIR = GFConfigPipelineIR.create(
		&"db",
		"",
		{
			"list": list,
			"path": path,
			"frames": frames,
			"animation": animation,
		}
	)
	_assert_outcome(
		ir.seal(),
		true
	)
	curve = null
	list = []
	assert_true(weak.get_ref() == null)
	for index: int in 2:
		var result: GFConfigIRReadResult = ir.get_metadata()
		assert_true(result.success, result.error)
		if not result.success:
			return
		var values: Array[Curve] = result.value.list
		assert_true(values.is_read_only())
		assert_eq(
			values[0].sample(1.0),
			1.0
		)
		values[0].set_point_value(1, 0.5)
		var line: Curve2D = result.value.path
		var sprites: SpriteFrames = result.value.frames
		var clip: Animation = result.value.animation
		assert_eq(
			line.get_point_position(0),
			Vector2(30, 60)
		)
		assert_true(sprites.has_animation(&"jump"))
		var point: Vector2 = clip.track_get_key_value(0, 0)
		assert_eq(
			point,
			Vector2(1, 2)
		)


func test_ir_declarations_check_growth_ids_before_publishing_either_table_order() -> void:
	var rows: String = "id,growth_id\n1,1001\n2,1001\n"
	var heroes: GFConfigPipelineTableSource = _make_source(
		_write_text("user://gf-author/heroes.csv", rows),
		_make_item_schema()
	)
	heroes.table_name = &"heroes"
	heroes.schema.table_name = heroes.table_name
	heroes.schema.columns.remove_at(2)
	heroes.schema.columns[1].field_name = &"growth_id"
	heroes.schema.columns[1].value_type = GFConfigTableColumn.ValueType.INT
	var reference: GFConfigTableReference = GFConfigTableReference.new()
	reference.reference_id = &"hero_growth"
	reference.source_fields = PackedStringArray(["growth_id"])
	reference.target_table_name = &"growth"
	reference.target_fields = PackedStringArray(["id"])
	heroes.schema.references.append(reference)
	var growth: GFConfigPipelineTableSource = _make_source(
		_write_text("user://gf-author/rules.csv", "id,name,power\n1001,base,2.5\n"),
		_make_item_schema()
	)
	growth.table_name = reference.target_table_name
	growth.schema.table_name = growth.table_name
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.output_path = _track_path("user://gf-output/hero_growth.res")
	profile.sources = [heroes, growth]
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for reverse: bool in [false, true]:
		if reverse:
			profile.sources.reverse()
		var _good: String = _write_text(heroes.source_path, rows)
		var result: Dictionary = pipeline.export_profile(profile)
		_assert_outcome(result, true)
		if not GFVariantData.get_option_bool(result, "success"):
			continue
		var db: GFConfigDatabaseResource = ResourceLoader.load(
			profile.output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		var characters: GFConfigTableResource = db.get_table_resource(&"heroes", false)
		var rules: GFConfigTableResource = db.get_table_resource(&"growth", false)
		assert_eq(
			characters.records.size(),
			2
		)
		for hero: Dictionary in characters.records:
			var rule: Dictionary = rules.get_record(hero.growth_id)
			var power: float = rule.power
			assert_eq(power, 2.5)
		var hash_before: String = FileAccess.get_sha256(profile.output_path)
		var _bad: String = _write_text(
			heroes.source_path,
			rows.replace("2,1001", "2,9999")
		)
		for preview: bool in [true, false]:
			_assert_outcome(
				pipeline.export_profile(
					profile,
					{ "dry_run": preview }
				),
				false
			)
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				hash_before
			)


func test_ir_declarations_publish_growth_curves_by_value_or_by_verified_path() -> void:
	var csv: String = _write_text("user://gf-author/growth.csv", "id,name,power\n1,Apple,5\n")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var file: String = _track_path("user://gf-author/growth.tres")
	var curve: Curve = Curve.new()
	var _start: int = curve.add_point(Vector2.ZERO)
	var _end: int = curve.add_point(Vector2.ONE)
	assert_eq(
		ResourceSaver.save(curve, file),
		OK
	)
	for site: String in [
		"inline",
		"external",
		"schema",
		"column",
	]:
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		profile.input_roots = ["user://gf-author"]
		profile.generated_root = "user://gf-output"
		profile.output_path = _track_path("user://gf-output/growth-" + site + ".res")
		var source: GFConfigPipelineTableSource = _make_source(
			csv,
			_make_item_schema()
		)
		profile.sources.append(source)
		var field: Dictionary = source.metadata
		if site == "schema":
			field = source.schema.metadata
		elif site == "column":
			field = source.schema.columns[0].metadata
		field.growth = ResourceLoader.load(
			file,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		) if site == "external" else curve
		_assert_outcome(
			pipeline.build_profile(profile),
			true,
			site
		)
		_assert_outcome(
			pipeline.export_profile(
				profile,
				{ "dry_run": true }
			),
			true,
			site
		)
		var saved: Dictionary = pipeline.export_profile(profile)
		_assert_outcome(
			saved,
			true,
			site
		)
		if not GFVariantData.get_option_bool(saved, "success"):
			continue
		var db: GFConfigDatabaseResource = ResourceLoader.load(
			profile.output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		assert_not_null(db)
		if db == null:
			continue
		var table: GFConfigTableResource = db.get_table_resource(&"items", false)
		var data: Dictionary = table.metadata
		if site == "schema":
			data = table.schema.metadata
		elif site == "column":
			data = table.schema.columns[0].metadata
		var restored: Curve = data.growth
		assert_eq(
			restored.sample(1.0),
			1.0,
			site
		)
		assert_eq(
			restored.resource_path == file,
			site == "external",
			site
		)


func test_ir_boundary_isolates_each_read_and_preserves_aliases_within_one_product() -> void:
	# 同一值从不同入口可达。颜色和标签是独立于复制实现的观察量。
	var target: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	for depth: int in range(4):
		var gradient: Gradient = Gradient.new()
		gradient.set_color(0, Color.RED)
		var labels: Array[String] = ["original"]
		var palette: Resource = Resource.new()
		palette.set_meta(&"labels", labels)
		var data: Dictionary = {
			"ink": gradient,
			"owner": palette,
			"labels": labels,
		}
		var field: Dictionary = data
		for index: int in depth:
			field = {
				"next": [field],
			}
		var schema: GFConfigTableSchema = _make_item_schema()
		schema.metadata = field
		schema.columns[0].metadata = field
		var rows: Array[Dictionary] = [
			{ "id": 1, "payload": field },
		]
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
			schema.table_name,
			"res://items.csv",
			&"csv",
			rows,
			schema,
			field,
			field
		)
		var database: GFConfigPipelineIR = GFConfigPipelineIR.create(
			&"inventory",
			"",
			field
		)
		_assert_outcome(
			database.add_table(table),
			true
		)
		_assert_outcome(
			database.seal(),
			true
		)
		gradient.set_color(0, Color.GREEN)
		labels.append("author")
		var copy: GFConfigPipelineTableIR = database.duplicate_ir().get_table(schema.table_name).duplicate_ir()
		var described: Dictionary = database.describe().value
		var item: Dictionary = described.tables[0]
		var product: GFConfigTableResource = target.materialize_table(copy).table
		var views: Array[Dictionary] = [
			described.metadata,
			item.schema.metadata,
			item.schema.columns[0].metadata,
			item.source_map,
			copy.get_schema().value.columns[0].metadata,
			copy.get_records().value[0].payload,
			copy.get_source_map().value,
			product.metadata,
		]
		for view: Dictionary in views:
			var nested: Dictionary = _nested_value(view, depth)
			var ink: Gradient = nested.ink
			ink.set_color(0, Color.BLUE)
			var mutable_labels: Array = nested.labels
			mutable_labels.append("reader")
		var again: GFConfigTableResource = target.materialize_table(table).table
		var fresh: Dictionary = _nested_value(again.metadata, depth)
		for location: Dictionary in [
			again.records[0].payload,
			again.schema.metadata,
			again.schema.columns[0].metadata,
		]:
			var other: Dictionary = _nested_value(location, depth)
			assert_true(is_same(fresh.ink, other.ink))
			assert_true(is_same(fresh.labels, other.labels))
		var stored_owner: Resource = fresh.owner
		assert_true(
			is_same(
				fresh.labels,
				stored_owner.get_meta(&"labels")
			)
		)
		for pristine: Dictionary in [
			fresh,
			_nested_value(
				_read_ir_dictionary(database.get_metadata()),
				depth
			),
			_nested_value(
				_read_ir_dictionary(table.get_source_map()),
				depth
			),
		]:
			var saved_labels: Array = pristine.labels
			var sealed_ink: Gradient = pristine.ink
			assert_eq(
				sealed_ink.get_color(0),
				Color.RED
			)
			assert_eq(
				saved_labels,
				["original"]
			)
		assert_eq(
			gradient.get_color(0),
			Color.GREEN
		)
		assert_eq(
			labels,
			["original", "author"]
		)


func _assert_outcome(
	result: Dictionary,
	expected: bool,
	context: String = ""
) -> void:
	var state: Variant = result.get("success")
	assert_true(
		state is bool,
		context
	)
	if state is bool:
		var actual: bool = state
		assert_eq(
			actual,
			expected,
			context
		)


func _read_ir_dictionary(read: GFConfigIRReadResult) -> Dictionary:
	assert_true(read.success, read.error)
	assert_true(read.value is Dictionary)
	if not read.value is Dictionary:
		return {}
	return read.value


func _nested_value(field: Dictionary, depth: int) -> Dictionary:
	var data: Dictionary = field
	for index: int in depth:
		data = data.next[0]
	return data


func test_ir_boundary_reads_data_without_running_setters_or_reserving_business_keys() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
static var discard: bool = false
@export var tag: String:
	set(value):
		if not discard:
			tag = value
"""
	var path: String = _write_text(
		"user://gf-author/" + GFUuid.generate_v4() + ".gd",
		SOURCE
	)
	var script: GDScript = ResourceLoader.load(path)
	var setting: Resource = script.new()
	setting.set(&"tag", "preserved")
	var keys: Dictionary = {
		"success": false,
		"error": "invalid_ir_metadata",
		"error_code": ERR_INVALID_PARAMETER,
	}
	var schema: GFConfigTableSchema = _make_item_schema()
	schema.columns[0].validation_rules.append(setting)
	var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		schema.table_name,
		"res://items.csv",
		&"csv",
		[],
		schema,
		{},
		keys
	)
	var database: GFConfigPipelineIR = GFConfigPipelineIR.create(
		&"inventory",
		"",
		keys
	)
	_assert_outcome(
		database.add_table(table),
		true
	)
	_assert_outcome(
		database.seal(),
		true
	)
	var target: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	for discard: bool in [
		false,
		true,
		false,
	]:
		script.set(&"discard", discard)
		for read: GFConfigIRReadResult in [database.get_metadata(), table.get_metadata()]:
			assert_true(read.success)
			assert_eq(
				_read_ir_dictionary(read),
				keys
			)
		for read: GFConfigIRReadResult in [
			table.get_schema(),
			table.describe(),
			database.describe(),
			database.duplicate_ir().describe(),
		]:
			assert_true(read.success)
		var output: Dictionary = target.materialize_database(database)
		assert_true(GFVariantData.get_option_bool(output, "success"))
		var saved: GFConfigRuleDeclaration = output.database.tables[0].schema.columns[0].validation_rules[0]
		assert_eq(
			str(saved.parameters.tag),
			"preserved"
		)
	var absent: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		&"x",
		"",
		&"csv",
		[]
	)
	var missing: GFConfigIRReadResult = absent.get_schema()
	assert_true(missing.success)
	assert_true(missing.value == null)


func test_ir_boundary_preserves_shared_parameters_even_if_author_setter_would_split_them() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
static var split: bool = false
@export var labels: Array[String]:
	set(value):
		labels = value.duplicate() if split else value
"""
	var path: String = _write_text(
		"user://gf-author/" + GFUuid.generate_v4() + ".gd",
		SOURCE
	)
	var script: GDScript = ResourceLoader.load(path)
	var holder: Resource = script.new()
	var labels: Array[String] = ["same"]
	holder.set(&"labels", labels)
	var schema: GFConfigTableSchema = _make_item_schema()
	schema.metadata = { "labels": labels }
	schema.record_validation_rules.append(holder)
	var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		schema.table_name,
		"",
		&"csv",
		[],
		schema
	)
	_assert_outcome(
		table.validate_contract(),
		true
	)
	script.set(&"split", true)
	var read: GFConfigIRReadResult = table.get_schema()
	script.set(&"split", false)
	assert_true(read.success)
	var saved: GFConfigTableSchema = read.value
	assert_true(
		is_same(
			saved.metadata.labels,
			(saved.record_validation_rules[0] as GFConfigRuleDeclaration).parameters.labels
		)
	)
	assert_false(is_same(labels, saved.metadata.labels))


func test_ir_boundary_requires_the_complete_external_owner_or_an_explicit_snapshot() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for site: String in [
		"profile",
		"table",
		"options",
	]:
		var profile: GFConfigPipelineProfile = _resource_option_profile(".res")
		var path: String = _track_path("user://gf-author/" + GFUuid.generate_v4() + ".tres")
		var texture: GradientTexture1D = GradientTexture1D.new()
		texture.gradient = Gradient.new()
		texture.gradient.set_color(0, Color.RED)
		assert_eq(
			ResourceSaver.save(texture, path),
			OK
		)
		var file: GradientTexture1D = ResourceLoader.load(path)
		var options: Dictionary = { "scan_filesystem": false }
		var metadata: Dictionary = { "color": file }
		match site:
			"profile":
				profile.metadata = metadata
			"table":
				profile.sources[0].metadata = metadata
			"options":
				options["metadata"] = metadata
		_assert_outcome(
			pipeline.export_profile(profile, options),
			true
		)
		var original: String = FileAccess.get_sha256(profile.output_path)
		metadata.color = file.gradient
		assert_true(file.gradient.resource_path.contains("::"))
		for changed: bool in [false, true]:
			if changed:
				file.gradient.set_color(0, Color.BLUE)
			var query: Dictionary = GFConfigPipelineArtifactManifest.new().make_manifest(
				"",
				profile,
				options
			)
			var scan: Dictionary = query.scan_report
			_assert_outcome(scan, false)
			for preview: bool in [true, false]:
				options["dry_run"] = preview
				var result: Dictionary = pipeline.export_profile(profile, options)
				_assert_outcome(
					result,
					false,
					site
				)
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					original
				)
		metadata.color = file.gradient.duplicate()
		_assert_outcome(
			pipeline.export_profile(profile, options),
			true
		)
		var fresh: GFConfigDatabaseResource = ResourceLoader.load(
			profile.output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		var delivered: Dictionary = fresh.tables[0].metadata if site == "table" else fresh.metadata
		var ink: Gradient = delivered.color
		assert_eq(
			ink.get_color(0),
			Color.BLUE
		)


func test_target_context_rejects_lossy_ir_without_reserving_business_metadata_keys() -> void:
	var valid: Dictionary = {
		"success": false,
		"error": "invalid_option_composition",
		"error_code": ERR_INVALID_PARAMETER,
	}
	var broken: Dictionary = {}
	broken["self"] = broken
	for source: Dictionary in [valid, broken]:
		var accepted: bool = is_same(source, valid)
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
			&"items",
			"res://items.csv",
			&"csv",
			[],
			null,
			{},
			source
		)
		var ir: GFConfigPipelineIR = GFConfigPipelineIR.create(
			&"db",
			"",
			source
		)
		assert_eq(
			GFVariantData.get_option_bool(
				table.validate_contract(),
				"success"
			),
			accepted
		)
		assert_eq(
			GFVariantData.get_option_bool(
				ir.seal(),
				"success"
			),
			accepted
		)
		if accepted:
			assert_eq(
				_read_ir_dictionary(table.get_metadata()),
				valid
			)
			assert_eq(
				_read_ir_dictionary(ir.get_metadata()),
				valid
			)
		else:
			assert_false(ir.is_sealed())
	broken.clear()


func test_ir_adapter_boundary_rejects_scripted_schema_before_callbacks_and_rule_aliases_outside_schema() -> void:
	const SOURCE: String = """extends GFConfigTableSchema
var attempts: int = 0
func duplicate_schema(options: Dictionary = {}) -> GFConfigTableSchema:
	attempts += 1
	return super.duplicate_schema(options)
"""
	var script: GDScript = ResourceLoader.load(
		_write_text(
			"user://gf-author/" + GFUuid.generate_v4() + ".gd",
			SOURCE
		)
	)
	var custom: GFConfigTableSchema = script.new()
	custom.table_name = &"items"
	var raw: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		&"items",
		"",
		&"csv",
		[],
		custom
	)
	assert_eq(
		raw.get_schema().error,
		"ir_resource_adapter_required"
	)
	var calls: int = custom.get(&"attempts")
	assert_eq(calls, 0)
	var schema: GFConfigTableSchema = _make_item_schema()
	schema.table_validation_rules.append(GFConfigNotDefaultValidationRule.new())
	var valid: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		schema.table_name,
		"",
		&"csv",
		[],
		schema
	)
	assert_true(valid.get_schema().success)
	for value: Variant in [schema.table_validation_rules, schema.table_validation_rules[0]]:
		var escaped: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
			schema.table_name,
			"",
			&"csv",
			[],
			schema,
			{},
			{ "exposed": value }
		)
		assert_eq(
			escaped.get_metadata().error,
			"ir_resource_adapter_required"
		)


func test_ir_adapter_boundary_rule_cannot_replace_a_nested_value_after_sealing() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
static var mode: String = ""
static var pool: Array = [7]
@export_storage var points: Dictionary = {"first": [7], "second": [7]}:
	set(value):
		points = value
		if mode == "pool":
			points.first = pool
		if mode == "merge":
			points.first = points.second
"""
	var script: GDScript = ResourceLoader.load(
		_write_text(
			"user://gf-author/" + GFUuid.generate_v4() + ".gd",
			SOURCE
		)
	)
	var schema: GFConfigTableSchema = _make_item_schema()
	schema.record_validation_rules.append(script.new())
	var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		schema.table_name,
		"",
		&"csv",
		[],
		schema
	)
	_assert_outcome(
		table.validate_contract(),
		true
	)
	for mode: String in [
		"",
		"pool",
		"merge",
		"",
	]:
		script.set(&"mode", mode)
		var view: GFConfigIRReadResult = table.duplicate_ir().get_schema()
		assert_true(view.success, mode)
		var rule: GFConfigRuleDeclaration = view.value.record_validation_rules[0]
		var fields: Dictionary = rule.parameters.points
		var first: Array = fields.first
		assert_eq(
			first,
			[7]
		)
		first[0] = 42
		var second: Array = fields.second
		assert_eq(
			second,
			[7]
		)


func test_rule_scope_rechecks_each_record_and_keeps_explicit_table_state() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
@export_storage var credits: Array[int] = [7]
var last: int = 0

func _validate_record(row: Dictionary, ctx: Dictionary, report: Dictionary) -> void:
	if row.id > last + credits[0]:
		_add_issue(report, ctx, "excess", "Seven per row")
	last = row.id
	credits[0] = 20

func _validate_table(rows: Array[Dictionary], ctx: Dictionary, report: Dictionary) -> void:
	for row: Dictionary in rows:
		if row.record.id > last + credits[0]:
			_add_issue(report, ctx, "gap", "Seven per step")
		last = row.record.id
"""
	var profile: GFConfigPipelineProfile = _author_rule_profile(SOURCE)
	var schema: GFConfigTableSchema = profile.sources[0].schema
	var author: GFConfigValidationRule = schema.record_validation_rules[0]
	var script: GDScript = author.get_script()
	assert_true(GFConfigRuleDeclaration.register_program(script))
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var csv: String = profile.sources[0].source_path
	var valid: String = "id,name,power\n7,Apple,3\n"
	var pair: String = valid + "8,Pear,4\n"
	for extension: String in ["tres", "res"]:
		profile.output_path = _track_path(profile.generated_root + "/" + str(profile.profile_id) + "." + extension)
		var _first: String = _write_text(csv, valid)
		_assert_outcome(
			pipeline.export_profile(profile),
			true
		)
		var db: GFConfigDatabaseResource = _load_rule_database(profile)
		if db == null:
			continue
		var rule: GFConfigRuleDeclaration = db.tables[0].schema.record_validation_rules[0]
		var credits: Array = rule.parameters.credits
		assert_eq(
			credits,
			[7]
		)
		_assert_rule_rejects(
			rule,
			{ "id": 8 },
			"excess"
		)
		var _both: String = _write_text(csv, pair)
		_assert_rule_publish_denied(profile, pipeline)
		schema.record_validation_rules.clear()
		schema.table_validation_rules.append(author)
		_assert_outcome(
			pipeline.export_profile(profile),
			true
		)
		db = _load_rule_database(profile)
		if db != null:
			assert_eq(
				db.tables[0].get_records().size(),
				2
			)
			assert_true(
				GFVariantData.get_option_bool(
					db.validate_database(),
					"ok"
				)
			)
		var _gap: String = _write_text(
			csv,
			valid + "15,Pear,4\n"
		)
		_assert_rule_publish_denied(profile, pipeline)
		schema.table_validation_rules.clear()
		schema.record_validation_rules.append(author)
	GFConfigRuleDeclaration.unregister_program(script)


func test_rule_metadata_crosses_native_boundaries_without_losing_type() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
@export_storage var palette: Gradient
"""
	var profile: GFConfigPipelineProfile = _author_rule_profile(SOURCE)
	var rule: GFConfigValidationRule = profile.sources[0].schema.record_validation_rules[0]
	var gradient: Gradient = Gradient.new()
	rule.set(&"palette", gradient)
	var tiers: Array[int] = [7, 12]
	var names: Dictionary[int, String] = {}
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for extension: String in ["tres", "res"]:
		profile.output_path = _track_path(profile.generated_root + "/" + str(profile.profile_id) + "." + extension)
		var declared: Array = [
			gradient,
			tiers,
			names,
		]
		rule.metadata = { "choices": declared }
		_assert_outcome(
			pipeline.export_profile(profile),
			true
		)
		var db: GFConfigDatabaseResource = _load_rule_database(profile)
		if db == null:
			continue
		var saved: GFConfigValidationRule = db.tables[0].schema.record_validation_rules[0]
		var choices: Array = saved.metadata.choices
		var saved_tiers: Array = choices[1]
		var saved_names: Dictionary = choices[2]
		assert_true(saved_tiers.is_same_typed(tiers))
		assert_true(saved_names.is_same_typed(names))
		for value: Variant in [tiers, names]:
			var data: Array = [value]
			gradient.set_meta(
				&"tiers",
				{ "values": data }
			)
			_assert_rule_publish_denied(profile, pipeline)
			gradient.remove_meta(&"tiers")


func test_rule_program_is_an_author_input_in_commands_and_workers() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var profile: GFConfigPipelineProfile = _author_rule_profile("extends GFConfigValidationRule\n")
	var author: GFConfigValidationRule = profile.sources[0].schema.record_validation_rules[0]
	var script: GDScript = author.get_script()
	author.program_id = &"items.tiers.v1"
	assert_true(GFConfigRuleDeclaration.register_program(script, author.program_id))
	var path: String = _track_path(profile.sources[0].source_path + ".tres")
	profile.output_path = _track_path(profile.generated_root + "/" + str(profile.profile_id) + ".tres")
	var args: PackedStringArray = [
		"--profile",
		path,
		"--operation",
		"export",
	]
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var receipt: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
	_assert_outcome(receipt, true)
	for worker: bool in [false, true]:
		var result: Dictionary = {}
		if worker:
			var job: Job = Job.new()
			assert_true(job.start(args))
			var deadline: int = Time.get_ticks_msec() + 60000
			while result.is_empty() and Time.get_ticks_msec() < deadline:
				await get_tree().process_frame
				result = job.poll()
			if result.is_empty():
				job.cancel()
		else:
			result = GFConfigPipelineCommand.new().run(args)
		_assert_outcome(result, true)
		var db: GFConfigDatabaseResource = _load_rule_database(profile)
		if db != null:
			var saved: GFConfigValidationRule = db.tables[0].schema.record_validation_rules[0]
			assert_eq(saved.program_id, &"items.tiers.v1")
			assert_true(
				GFVariantData.get_option_bool(
					db.validate_database(),
					"ok"
				)
			)
	GFConfigRuleDeclaration.unregister_program(script)
	author.program_id = &"items.tiers.v2"
	var before: String = FileAccess.get_sha256(profile.output_path)
	var current: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
	_assert_outcome(current, true)
	assert_ne(
		str(receipt.digest),
		str(current.digest)
	)
	_assert_outcome(
		GFConfigPipeline.new().export_profile(
			profile,
			{ "expected_input_digest": receipt.digest }
		),
		false
	)
	assert_eq(
		FileAccess.get_sha256(profile.output_path),
		before
	)


func _author_rule_profile(code: String) -> GFConfigPipelineProfile:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.profile_id = StringName("rule_" + GFUuid.generate_v4())
	profile.input_roots = PackedStringArray(["user://gf-author"])
	profile.generated_root = "user://generated"
	var path: String = "user://gf-author/" + str(profile.profile_id)
	var script: GDScript = ResourceLoader.load(
		_write_text(
			path + ".gd",
			code
		)
	)
	var schema: GFConfigTableSchema = _make_item_schema()
	schema.record_validation_rules.append(script.new())
	var csv: String = _write_text(
		path + ".csv",
		"id,name,power\n7,Apple,3\n"
	)
	profile.sources.append(_make_source(csv, schema))
	return profile


func _assert_rule_publish_denied(profile: GFConfigPipelineProfile, pipeline: GFConfigPipeline) -> void:
	var before: String = FileAccess.get_sha256(profile.output_path)
	assert_false(before.is_empty())
	for preview: bool in [true, false]:
		_assert_outcome(
			pipeline.export_profile(
				profile,
				{ "dry_run": preview }
			),
			false
		)
		assert_eq(
			FileAccess.get_sha256(profile.output_path),
			before
		)


func _load_rule_database(profile: GFConfigPipelineProfile) -> GFConfigDatabaseResource:
	var db: GFConfigDatabaseResource = ResourceLoader.load(
		profile.output_path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	assert_not_null(db)
	return db


func test_rule_declaration_survives_schema_copy_exports_and_binary_conversion() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
@export_storage var left: Array[int] = [7]
@export_storage var right: Array[int] = []
@export_storage var tiers: Dictionary[int, String] = { 7: "start", 12: "next" }

func _validate_record(row: Dictionary, ctx: Dictionary, report: Dictionary) -> void:
	var total: int = left[0] if is_same(left, right) else left[0] + right[0]
	if row.id > total:
		_add_issue(report, ctx, "quota", "Budget exceeded")
"""
	var root: String = "user://gf-author/" + GFUuid.generate_v4()
	var script: GDScript = ResourceLoader.load(
		_write_text(
			root + ".gd",
			SOURCE
		)
	)
	var author: GFConfigValidationRule = script.new()
	author.set(
		&"right",
		author.get(&"left")
	)
	assert_true(GFConfigRuleDeclaration.register_program(script))
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.profile_id = &"quota"
	profile.input_roots = PackedStringArray(["user://gf-author"])
	profile.generated_root = "user://generated"
	var schema: GFConfigTableSchema = _make_item_schema()
	schema.record_validation_rules.append(author)
	var csv: String = root + ".csv"
	profile.sources.append(_make_source(csv, schema))
	var valid: String = "id,name,power\n7,Apple,3\n"
	var invalid: String = "id,name,power\n8,Apple,3\n"
	for extension: String in ["tres", "res"]:
		profile.output_path = _track_path("user://generated/" + GFUuid.generate_v4() + "." + extension)
		var _original: String = _write_text(csv, valid)
		_assert_outcome(
			pipeline.export_profile(profile),
			true
		)
		var hash_before: String = FileAccess.get_sha256(profile.output_path)
		var db: GFConfigDatabaseResource = ResourceLoader.load(
			profile.output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		assert_not_null(db)
		if db == null:
			continue
		var copy: GFConfigTableSchema = db.get_schemas()[0]
		var rule: GFConfigRuleDeclaration = copy.record_validation_rules[0]
		var fields: Dictionary = rule.parameters
		var first: Array = fields.left
		var tiers: Dictionary = fields.tiers
		var original: Array = author.get(&"left")
		var expected: Dictionary = author.get(&"tiers")
		var second: Array = fields.right
		assert_true(first.is_same_typed(original))
		assert_true(tiers.is_same_typed(expected))
		assert_same(first, second)
		assert_true(
			GFVariantData.get_option_bool(
				rule.validate_record({ "id": 7 }),
				"ok"
			)
		)
		_assert_rule_rejects(
			rule,
			{ "id": 8 },
			"quota"
		)
		var _replacement: String = _write_text(csv, invalid)
		for candidate: GFConfigTableSchema in [schema, copy]:
			profile.sources[0].schema = candidate
			_assert_outcome(
				pipeline.export_profile(profile),
				false
			)
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				hash_before
			)
		profile.sources[0].schema = schema
	GFConfigRuleDeclaration.unregister_program(script)


func test_rule_declaration_rejects_script_types_even_without_elements() -> void:
	var list: Array[GFConfigTableSchema] = []
	var keys: Dictionary[GFConfigTableSchema, int] = {}
	var values: Dictionary[String, GFConfigTableSchema] = {}
	for payload: Variant in [
		list,
		keys,
		values,
	]:
		var rule: GFConfigRuleDeclaration = GFConfigRuleDeclaration.new()
		rule.program_id = &"test.policy"
		rule.parameters = {
			"nested": [payload],
		}
		var schema: GFConfigTableSchema = _make_item_schema()
		schema.record_validation_rules.append(rule)
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
			&"items",
			"",
			&"csv",
			[],
			schema
		)
		_assert_outcome(
			table.validate_contract(),
			false
		)
		assert_null(schema.duplicate_schema())


func test_rule_declaration_rejects_invalid_local_references_and_preserves_distinct_values() -> void:
	const Values = preload("res://addons/gf/standard/utilities/config/gf_config_rule_values.gd")
	var quota: Array[int] = [7]
	quota.make_read_only()
	var fields: Dictionary = {
		"left": quota,
		"right": quota,
		"independent": [7],
	}
	var rows: Array = Values.encode(fields)
	var restored: Dictionary = Values.decode(rows)
	var frozen: Array = restored.left
	var right: Array = restored.right
	var independent: Array = restored.independent
	assert_same(frozen, right)
	assert_not_same(frozen, independent)
	assert_true(frozen.is_read_only())
	assert_true(frozen.is_same_typed(quota))
	var root: Array = rows.back()
	var members: Array = root.back()
	members[1] = rows.size() - 1
	assert_true(Values.decode(rows) == null)


func test_rule_binding_round_trip_preserves_effective_range_and_external_curve() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
@export_storage var minimum: int = 100
@export_storage var maximum: int = 100:
	set(value):
		maximum = maxi(minimum, value)
@export_storage var retired: Curve

func _validate_record(row: Dictionary, ctx: Dictionary, report: Dictionary) -> void:
	if row.id < minimum or row.id > maximum:
		_add_issue(report, ctx, "outside", "Outside range")
	if row.name == retired.resource_path:
		_add_issue(report, ctx, "retired", "Retired curve")
"""
	var root: String = "user://gf-author/" + GFUuid.generate_v4()
	var script: GDScript = ResourceLoader.load(
		_write_text(
			root + ".gd",
			SOURCE
		)
	)
	var author: GFConfigValidationRule = script.new()
	author.set(&"minimum", 1)
	author.set(&"maximum", 7)
	var path: String = _track_path(root + ".tres")
	assert_eq(
		ResourceSaver.save(
			Curve.new(),
			path
		),
		OK
	)
	author.set(
		&"retired",
		ResourceLoader.load(path)
	)
	var schema: GFConfigTableSchema = _make_item_schema()
	schema.record_validation_rules.append(author)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.profile_id = &"levels"
	profile.input_roots = PackedStringArray(["user://gf-author"])
	profile.generated_root = "user://generated"
	var csv: String = _write_text(
		root + ".csv",
		"id,name,power\n1,Apple,3\n"
	)
	profile.sources.append(_make_source(csv, schema))
	assert_true(GFConfigRuleDeclaration.register_program(script))
	for extension: String in ["tres", "res"]:
		profile.output_path = _track_path("user://generated/" + GFUuid.generate_v4() + "." + extension)
		var exported: Dictionary = pipeline.export_profile(profile)
		_assert_outcome(exported, true)
		if not GFVariantData.get_option_bool(exported, "success"):
			continue
		var cold: GFConfigDatabaseResource = ResourceLoader.load(
			profile.output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		for db: GFConfigDatabaseResource in [exported.database, cold]:
			var table: GFConfigTableResource = db.tables[0]
			var rule: GFConfigValidationRule = table.schema.record_validation_rules[0]
			assert_true(
				GFVariantData.get_option_bool(
					rule.validate_record({ "id": 7, "name": "safe" }),
					"ok"
				)
			)
			_assert_rule_rejects(
				rule,
				{ "id": 8, "name": "safe" },
				"outside"
			)
			_assert_rule_rejects(
				rule,
				{ "id": 1, "name": path },
				"retired"
			)
	GFConfigRuleDeclaration.unregister_program(script)


func _assert_rule_rejects(
	rule: GFConfigValidationRule,
	row: Dictionary,
	kind: String
) -> void:
	var report: Dictionary = rule.validate_record(row)
	assert_false(
		GFVariantData.get_option_bool(report, "ok"),
		kind
	)
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	assert_eq(
		issues.size(),
		1
	)
	if not issues.is_empty():
		assert_eq(
			str(issues[0].kind),
			kind
		)


func test_rule_binding_refuses_incomplete_or_lossy_parameters_before_validation() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
static var calls: int = 0
@export_storage var cap: int = 999:
	set(value):
		cap = maxi(value, 10)

func _bind_parameters(values: Dictionary) -> bool:
	if values.cap == 13:
		return false
	cap = values.cap
	return true

func _validate_record(_row: Dictionary, _ctx: Dictionary, _report: Dictionary) -> void:
	calls += 1
"""
	var script: GDScript = ResourceLoader.load(
		_write_text(
			"user://gf-author/" + GFUuid.generate_v4() + ".gd",
			SOURCE
		)
	)
	var rule: GFConfigRuleDeclaration = GFConfigRuleDeclaration.new()
	rule.program_id = &"levels.cap"
	_assert_rule_rejects(
		rule,
		{},
		"rule_program_unavailable"
	)
	assert_true(GFConfigRuleDeclaration.register_program(script, rule.program_id))
	for values: Dictionary in [
		{},
		{ "cap": 7 },
		{ "cap": 12, "extra": true },
		{ "cap": 12.0 },
		{ "cap": 13 },
	]:
		rule.parameters = values
		_assert_rule_rejects(
			rule,
			{},
			"rule_parameter_mismatch"
		)
	assert_eq(
		GFVariantData.to_int(script.get(&"calls")),
		0
	)
	rule.parameters = { "cap": 12 }
	assert_true(
		GFVariantData.get_option_bool(
			rule.validate_record({}),
			"ok"
		)
	)
	assert_eq(
		GFVariantData.to_int(script.get(&"calls")),
		1
	)
	GFConfigRuleDeclaration.unregister_program(script)


func test_rule_binding_keeps_local_aliases_and_rejects_lossy_publication() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
@export_storage var tiers: Array = []

func _validate_record(_row: Dictionary, ctx: Dictionary, report: Dictionary) -> void:
	if not is_same(tiers, metadata.other) or not tiers.is_read_only():
		_add_issue(report, ctx, "changed", "Local declaration changed")
"""
	var script: GDScript = ResourceLoader.load(
		_write_text(
			"user://gf-author/" + GFUuid.generate_v4() + ".gd",
			SOURCE
		)
	)
	var rule: GFConfigRuleDeclaration = GFConfigRuleDeclaration.new()
	rule.program_id = &"levels.tiers"
	var tiers: Array = [
		7,
		20,
		99,
	]
	tiers.make_read_only()
	rule.parameters = { "tiers": tiers }
	rule.metadata = { "other": tiers }
	assert_true(GFConfigRuleDeclaration.register_program(script, rule.program_id))
	assert_true(
		GFVariantData.get_option_bool(
			rule.validate_record({}),
			"ok"
		)
	)
	GFConfigRuleDeclaration.unregister_program(script)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var db: GFConfigDatabaseResource = GFConfigDatabaseResource.new()
	var table: GFConfigTableResource = GFConfigTableResource.new()
	table.schema = _make_item_schema()
	db.tables.append(table)
	table.schema.record_validation_rules.append(rule)
	for extension: String in ["tres", "res"]:
		var path: String = _track_path("user://levels-" + GFUuid.generate_v4() + "." + extension)
		var first: Array = [
			7,
			20,
			99,
		]
		rule.parameters = { "tiers": first }
		rule.metadata = {}
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.save_database(db, path),
				"success"
			)
		)
		rule.parameters = { "tiers": tiers }
		var allowed: Dictionary[int, String] = { 7: "first" }
		rule.metadata = {
			"other": tiers,
			"nested": [allowed],
		}
		_assert_outcome(
			pipeline.save_database(db, path),
			true
		)
		var loaded: GFConfigDatabaseResource = ResourceLoader.load(
			path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		var saved: GFConfigRuleDeclaration = loaded.tables[0].schema.record_validation_rules[0]
		var frozen: Array = saved.parameters.tiers
		assert_true(frozen.is_read_only())
		var other: Array = saved.metadata.other
		var reloaded: Dictionary = saved.metadata.nested[0]
		assert_same(frozen, other)
		assert_true(reloaded.is_same_typed(allowed))
		var digest: String = FileAccess.get_sha256(path)
		for loss: String in [
			"sharing",
			"order",
			"type",
		]:
			if loss == "order" and extension != "tres":
				continue
			rule.parameters = { "tiers": first }
			rule.metadata = {}
			# Object 附加属性由 Godot 单独写入。跨出参数声明的引用不能丢失后继续发布。
			if loss == "sharing":
				rule.set_meta(&"outside", first)
			elif loss == "type":
				rule.set_meta(
					&"outside",
					[allowed]
				)
			elif loss == "order":
				rule.set_meta(
					&"outside",
					{ "z_low": 7, "a_high": 99 }
				)
			var failed: Dictionary = pipeline.save_database(db, path)
			rule.remove_meta(&"outside")
			assert_false(
				GFVariantData.get_option_bool(failed, "success"),
				loss + extension
			)
			assert_eq(
				FileAccess.get_sha256(path),
				digest,
				loss + extension
			)


func test_ir_rule_data_survives_pooling_external_schema_and_database_reload_without_business_code() -> void:
	const SOURCE: String = """extends GFConfigValidationRule
static var pool: Array = [7]
static var calls: int = 0
static var pooling: bool = false
@export_storage var limits: Resource:
	set(value):
		calls += 1
		limits = value
		if pooling and limits != null:
			limits.set_meta(&"points", pool)

func _validate_record(row: Dictionary, context: Dictionary, report: Dictionary) -> void:
	if not get_meta(&"allowed", false) or row.id > limits.get_meta(&"points")[0]:
		_add_issue(report, context, "over_limit", "Limit exceeded")
	limits.get_meta(&"points")[0] = 99
"""
	var root: String = "user://gf-author/" + GFUuid.generate_v4()
	var script: GDScript = ResourceLoader.load(
		_write_text(
			root + ".gd",
			SOURCE
		)
	)
	var author: GFConfigValidationRule = script.new()
	var limits: Resource = Resource.new()
	limits.set_meta(
		&"points",
		[7]
	)
	author.set(&"limits", limits)
	author.set_meta(&"allowed", true)
	var schema: GFConfigTableSchema = _make_item_schema()
	schema.record_validation_rules.append(author)
	var schema_path: String = root + ".tres"
	_temporary_paths.append(schema_path)
	assert_eq(
		ResourceSaver.save(schema, schema_path),
		OK
	)
	schema.set_path_cache(schema_path)
	script.set(&"calls", 0)
	script.set(&"pooling", true)
	var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		schema.table_name,
		"",
		&"csv",
		[],
		schema
	)
	var target: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	var earlier: GFConfigTableSchema = table.get_schema().value
	var first: GFConfigTableSchema = target.materialize_table(table).table.schema
	var second: GFConfigTableSchema = target.materialize_table(table.duplicate_ir()).table.schema
	assert_eq(second.resource_path, "")
	_rule_points(first)[0] = 42
	assert_eq(
		_rule_points(first),
		[42]
	)
	assert_eq(
		_rule_points(second),
		[7]
	)
	assert_eq(
		_rule_points(earlier),
		[7]
	)
	assert_eq(
		GFVariantData.as_array(limits.get_meta(&"points")),
		[7]
	)
	assert_eq(
		GFVariantData.to_int(script.get(&"calls")),
		0
	)
	script.set(&"pooling", false)
	for extension: String in [".res", ".tres"]:
		var output: String = root + "-output" + extension
		_temporary_paths.append(output)
		var item: GFConfigTableResource = target.materialize_table(table).table
		assert_eq(
			ResourceSaver.save(item, output),
			OK
		)
		var restored: GFConfigTableResource = ResourceLoader.load(
			output,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		assert_eq(
			_rule_points(restored.schema),
			[7]
		)
		var rule: GFConfigValidationRule = restored.schema.record_validation_rules[0]
		assert_true(rule is GFConfigRuleDeclaration)
		assert_false(
			GFVariantData.get_option_bool(
				rule.validate_record({ "id": 8 }),
				"ok"
			)
		)
		assert_eq(
			GFVariantData.to_int(script.get(&"calls")),
			0
		)
		assert_true(GFConfigRuleDeclaration.register_program(script))
		assert_true(
			GFVariantData.get_option_bool(
				rule.validate_record({ "id": 7 }),
				"ok"
			)
		)
		var result: Dictionary = rule.validate_record({ "id": 8 })
		GFConfigRuleDeclaration.unregister_program(script)
		assert_eq(
			str(result.issues[0].kind),
			"over_limit"
		)
		assert_eq(
			_rule_points(restored.schema),
			[7]
		)
		assert_eq(
			GFVariantData.to_int(script.get(&"calls")),
			2
		)
		script.set(&"calls", 0)


func _rule_points(schema: GFConfigTableSchema) -> Array:
	var declaration: GFConfigRuleDeclaration = schema.record_validation_rules[0]
	var limits: Resource = declaration.parameters.limits
	return limits.get_meta(&"points")


func test_ir_rule_builtin_value_table_and_registered_internal_program_are_bound_only_for_validation() -> void:
	var schema: GFConfigTableSchema = _make_item_schema()
	var limit: GFConfigRangeValidationRule = GFConfigRangeValidationRule.new()
	limit.has_maximum = true
	limit.maximum = 10
	schema.columns[0].validation_rules.append(limit)
	var rule: _TableRule = _TableRule.new()
	rule.program_id = &"items.limit"
	assert_true(GFConfigRuleDeclaration.register_program(_TableRule, &"items.limit"))
	assert_false(GFConfigRuleDeclaration.register_program(_TableRule, &"other"))
	schema.table_validation_rules.append(rule)
	var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		schema.table_name,
		"",
		&"csv",
		[],
		schema
	)
	var restored: GFConfigTableSchema = table.get_schema().value
	var field: GFConfigValidationRule = restored.columns[0].validation_rules[0]
	assert_true(
		GFVariantData.get_option_bool(
			field.validate_value(10),
			"ok"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			field.validate_value(11),
			"ok"
		)
	)
	var check: GFConfigRuleDeclaration = restored.table_validation_rules[0]
	assert_eq(check.program_id, &"items.limit")
	assert_true(
		GFVariantData.get_option_bool(
			check.validate_table([]),
			"ok"
		)
	)
	var report: Dictionary = check.validate_table(
		[
			{ "id": 1 },
		]
	)
	GFConfigRuleDeclaration.unregister_program(_TableRule)
	assert_eq(
		str(report.issues[0].kind),
		"unexpected_row"
	)
	assert_false(
		GFVariantData.get_option_bool(
			check.validate_table([]),
			"ok"
		)
	)


func test_ir_adapter_boundary_checks_native_metadata_schema_and_source_maps() -> void:
	var script: GDScript = ResourceLoader.load(
		_write_text(
			"user://gf-author/" + GFUuid.generate_v4() + ".gd",
			"extends Resource\n@export var tag: String\n"
		)
	)
	var value: Resource = script.new()
	value.set(&"tag", "server-beta")
	var native: Gradient = Gradient.new()
	native.set_meta(
		&"nested",
		[value]
	)
	var blocked: Dictionary = { "season": native }
	for site: String in [
		"schema",
		"column",
		"source_map",
		"metadata",
	]:
		var schema: GFConfigTableSchema = _make_item_schema()
		if site == "schema":
			schema.metadata = blocked
		if site == "column":
			schema.columns[0].metadata = blocked
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
			schema.table_name,
			"",
			&"csv",
			[],
			schema,
			blocked if site == "source_map" else {},
			blocked if site == "metadata" else {}
		)
		assert_eq(
			table.get_schema().error,
			"ir_resource_adapter_required",
			site
		)
		_assert_outcome(
			GFConfigPipelineTargetStage.new().materialize_table(table),
			false,
			site
		)
	var preserved: String = value.get(&"tag")
	assert_eq(preserved, "server-beta")


func test_target_context_isolates_writable_external_metadata_without_replacing_the_file_reference() -> void:
	var path: String = _track_path("user://gf-author/labels.tres")
	var source: Resource = Resource.new()
	source.set_meta(
		&"labels",
		["common"]
	)
	assert_eq(
		ResourceSaver.save(source, path),
		OK
	)
	var live: Resource = ResourceLoader.load(path)
	var labels: Array = live.get_meta(&"labels")
	var ir: GFConfigPipelineIR = GFConfigPipelineIR.create(
		&"db",
		"",
		{ "labels": labels, "holder": live }
	)
	assert_true(
		GFVariantData.get_option_bool(
			ir.seal(),
			"success"
		)
	)
	var view: Dictionary = ir.get_metadata().value
	var holder: Resource = view.holder
	var editable: Array = view.labels
	assert_false(is_same(holder, live))
	assert_eq(holder.resource_path, path)
	assert_true(
		is_same(
			editable,
			holder.get_meta(&"labels")
		)
	)
	editable.append("client")
	assert_eq(
		labels,
		["common"]
	)
	var sealed: Array = ir.get_metadata().value.labels
	assert_eq(
		sealed,
		["common"]
	)
	assert_true(
		is_same(
			ResourceLoader.get_cached_ref(path),
			live
		)
	)


func test_target_context_isolates_sealed_metadata_from_every_writable_view() -> void:
	var labels: Array = ["common"]
	var holder: Resource = Resource.new()
	holder.set_meta(&"labels", labels)
	var metadata: Dictionary = { "labels": labels, "holder": holder }
	var ir: GFConfigPipelineIR = GFConfigPipelineIR.create(
		&"db",
		"",
		metadata
	)
	var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		&"items",
		"res://items.csv",
		&"csv",
		[],
		null,
		{},
		metadata
	)
	assert_true(
		GFVariantData.get_option_bool(
			ir.add_table(table),
			"success"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			ir.seal(),
			"success"
		)
	)
	for copy: Dictionary in [
		_read_ir_dictionary(ir.get_metadata()),
		ir.describe().value.metadata,
		ir.duplicate_ir().get_metadata().value,
		_read_ir_dictionary(table.get_metadata()),
		table.describe().value.metadata,
		table.duplicate_ir().get_metadata().value,
	]:
		var owned: Resource = copy.holder
		assert_false(is_same(holder, owned))
		assert_true(
			is_same(
				copy.labels,
				owned.get_meta(&"labels")
			)
		)
		var writable: Array = copy.labels
		writable.append("extra")
		assert_eq(
			labels,
			["common"]
		)
		assert_eq(
			GFVariantData.get_option_array(
				_read_ir_dictionary(ir.get_metadata()),
				"labels"
			),
			["common"]
		)
		assert_eq(
			GFVariantData.get_option_array(
				_read_ir_dictionary(table.get_metadata()),
				"labels"
			),
			["common"]
		)


func test_target_context_reads_once_per_target_and_cold_products_never_inherit_sibling_labels() -> void:
	const Stages = preload("fixtures/author_setting_stages.gd")
	const Observer = preload("fixtures/project_export_observer.gd")
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var source: GFConfigPipelineTableSource = profile.sources[0]
	source.metadata = { "key": "fruit" }
	var _csv: String = _write_text(source.source_path, "id,en,fr\n1,Apple,Pomme\n")
	for shared: bool in [true, false]:
		var labels: Array = ["common"]
		var holder: Resource = Resource.new()
		holder.set_meta(
			&"labels",
			labels if shared else labels.duplicate()
		)
		profile.metadata = { "labels": labels, "holder": holder }
		for ids: Array in [
			["server"],
			["client", "server"],
			["server", "client"],
		]:
			var reader: Stages.KeyReader = Stages.KeyReader.new()
			reader.languages = { "fruit": "en" }
			var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Stages.KeyReader]).configure_stages(
				reader,
				null,
				null,
				Stages.LabelTarget.new()
			)
			Observer.reads = 0
			var options: Dictionary = {
				"targets": ids,
				"scan_filesystem": false,
				"database_id": &"foods",
			}
			var result: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			assert_eq(
				Observer.reads,
				ids.size()
			)
			var report: Dictionary = result.report
			assert_eq(
				GFVariantData.get_option_int(report, "row_count"),
				ids.size()
			)
			assert_eq(
				GFVariantData.get_option_string(report, "table_name"),
				"foods"
			)
			assert_eq(
				labels,
				["common"]
			)
			for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
				var id: String = String(target.target_id)
				if ids.has(id):
					var disk: Dictionary = JSON.parse_string(_read_text(target.output_path))
					var stored: Array = disk.metadata.labels
					assert_eq(
						stored,
						["common", id]
					)
					assert_eq(
						str(disk.tables[0].records[0].name),
						"Apple"
					)


func test_target_context_requires_explicit_keys_and_accepts_saved_language_rules() -> void:
	const Stages = preload("fixtures/author_setting_stages.gd")
	var profile: GFConfigPipelineProfile = _resource_option_profile(".res")
	var source: GFConfigPipelineTableSource = profile.sources[0]
	source.metadata = { "key": "fruit" }
	var _csv: String = _write_text(source.source_path, "id,en,fr\n1,Apple,Pomme\n")
	profile.build_options = {
		"languages": { "fruit": "en" },
	}
	var saved: String = _track_path(source.source_path + ".profile.tres")
	assert_eq(
		ResourceSaver.save(profile, saved),
		OK
	)
	var cold: GFConfigPipelineProfile = ResourceLoader.load(
		saved,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	for declaration: GFConfigPipelineProfile in [profile, cold]:
		for language: String in ["en", "fr"]:
			var expected: String = "Apple" if language == "en" else "Pomme"
			var options: Dictionary = { "scan_filesystem": false }
			if language == "fr":
				options["build_options"] = {
					"languages": { "fruit": "fr" },
				}
			for phase: String in [
				"build",
				"preview",
				"export",
			]:
				var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Stages.KeyReader]).configure_stages(Stages.KeyReader.new())
				options["dry_run"] = phase == "preview"
				var result: Dictionary = pipeline.build_profile(declaration, options) if phase == "build" else pipeline.export_profile(declaration, options)
				_assert_first_name(result, expected)
			_check_ordered_product(profile.output_path, expected)
		var previous: String = FileAccess.get_sha256(profile.output_path)
		var legacy: Stages.LegacyReader = Stages.LegacyReader.new()
		legacy.english_sources = [declaration.sources[0]]
		var old: GFConfigPipeline = GFConfigPipeline.new().configure_stages(legacy)
		for result: Dictionary in [
			old.build_profile(declaration),
			old.export_profile(
				declaration,
				{ "dry_run": true }
			),
			old.export_profile(declaration),
		]:
			_assert_resource_option_rejected(
				result,
				profile.output_path,
				previous
			)
			assert_string_contains(
				str(result.error),
				"source_key_migration_required"
			)


func test_target_context_preserves_batch_preview_manifest_and_skips_a_second_read() -> void:
	const Observer = preload("fixtures/project_export_observer.gd")
	var profile: GFConfigPipelineProfile = preload("fixtures/project_export_profile.gd").new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var options: Dictionary = {
		"target": "client",
		"write_manifest": true,
		"scan_filesystem": false,
	}
	var path: String = profile.consumer_targets[0].output_path
	var _manifest: String = _track_path(path + ".manifest.json")
	for role: String in [
		"save_options",
		"access_options",
		"manifest_options",
	]:
		var settings: Dictionary = options.duplicate()
		settings[role] = { "dry_run": true }
		Observer.reads = 0
		var batch: Array[GFConfigPipelineProfile] = [profile]
		var result: Dictionary = GFConfigPipeline.new().export_profiles(batch, settings)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		assert_eq(Observer.reads, 1)
		var item: Dictionary = result.results[0]
		assert_true(GFVariantData.get_option_bool(item, "dry_run"))
		var manifest: Dictionary = item.manifest
		var saved: Dictionary = item.manifest_result
		assert_false(GFVariantData.get_option_string(manifest, "options_digest").is_empty())
		assert_true(GFVariantData.get_option_bool(saved, "success"))
		assert_false(FileAccess.file_exists(path))
		assert_false(FileAccess.file_exists(_manifest))


func test_target_context_checks_original_typed_patch_key_before_merge() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = _resource_option_profile(".json")
	for populated: bool in [true, false]:
		var labels: Dictionary[String, String] = {}
		if populated:
			labels["lang"] = "en"
		profile.metadata = { "labels": labels }
		assert_eq(
			DirAccess.make_dir_recursive_absolute(profile.generated_root),
			OK
		)
		var _old: String = _write_text(profile.output_path, "old")
		var previous: String = FileAccess.get_sha256(profile.output_path)
		var options: Dictionary = {
			"build_options": {
				"metadata": {
					"labels": { &"lang": "fr" },
				},
			},
			"scan_filesystem": false,
		}
		_assert_resource_option_rejected(
			pipeline.build_profile(profile, options),
			profile.output_path,
			previous
		)
		for dry: bool in [true, false]:
			options.dry_run = dry
			_assert_resource_option_rejected(
				pipeline.export_profile(profile, options),
				profile.output_path,
				previous
			)
		options.build_options.metadata.labels = { "lang": "fr" }
		var result: Dictionary = pipeline.export_profile(profile, options)
		assert_true(GFVariantData.get_option_bool(result, "success"))
		var disk: Dictionary = JSON.parse_string(_read_text(profile.output_path))
		assert_eq(
			str(disk.metadata.labels.lang),
			"fr"
		)


func test_pipeline_ir_has_versioned_contract_and_rejects_duplicate_tables() -> void:
	var table_ir: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		&"items",
		"res://data/items.csv",
		&"csv",
		[
			{ &"id": 1, &"name": "Potion" },
		],
		_make_item_schema(),
		{
			"header": PackedStringArray(["id", "name"]),
		},
		{ "owner": "test" }
	)
	var contract: Dictionary = table_ir.validate_contract()
	var compilation_ir: GFConfigPipelineIR = GFConfigPipelineIR.create(
		&"main",
		"dev",
		{ "target": "test" }
	)
	var first_add: Dictionary = compilation_ir.add_table(table_ir)
	var duplicate_add: Dictionary = compilation_ir.add_table(table_ir)
	var unsealed_contract: Dictionary = compilation_ir.validate_contract()
	var seal_result: Dictionary = compilation_ir.seal()
	var sealed_add: Dictionary = compilation_ir.add_table(table_ir)
	var records_copy: Array[Dictionary] = table_ir.get_records().value
	records_copy[0][&"name"] = "Changed"
	var description: Dictionary = compilation_ir.describe().value

	assert_true(
		GFVariantData.get_option_bool(contract, "success"),
		"合法 Table IR 应通过契约校验。"
	)
	assert_eq(
		GFConfigPipelineTableIR.FORMAT_VERSION,
		1,
		"首版 Table IR 契约版本应固定为 1。"
	)
	assert_eq(
		GFConfigPipelineIR.FORMAT_VERSION,
		1,
		"首版 Database IR 契约版本应固定为 1。"
	)
	assert_true(
		GFVariantData.get_option_bool(first_add, "success"),
		"首张表应能加入编译 IR。"
	)
	assert_false(
		GFVariantData.get_option_bool(duplicate_add, "success"),
		"重复表名必须 fail closed。"
	)
	assert_eq(
		GFVariantData.get_option_string(duplicate_add, "error_kind"),
		"duplicate_table_ir",
		"重复表应返回稳定错误类型。"
	)
	assert_false(
		GFVariantData.get_option_bool(unsealed_contract, "success"),
		"未封存数据库 IR 不得满足 Target 契约。"
	)
	assert_eq(
		GFVariantData.get_option_string(unsealed_contract, "error_kind"),
		"unsealed_pipeline_ir",
		"未封存 IR 应返回稳定错误类型。"
	)
	assert_true(
		GFVariantData.get_option_bool(seal_result, "success"),
		"结构合法的数据库 IR 应能封存。"
	)
	assert_true(
		compilation_ir.is_sealed(),
		"可交给 Target 的数据库 IR 必须处于 sealed 状态。"
	)
	assert_false(
		GFVariantData.get_option_bool(sealed_add, "success"),
		"封存后的数据库 IR 必须拒绝修改。"
	)
	assert_eq(
		GFVariantData.get_option_string(sealed_add, "error_kind"),
		"ir_sealed",
		"封存写入应返回稳定错误类型。"
	)
	var copied_rows: Array[Dictionary] = table_ir.get_records().value
	assert_eq(
		GFVariantData.get_option_string(
			copied_rows[0],
			"name"
		),
		"Potion",
		"Table IR getter 不得暴露内部可变记录。"
	)
	assert_eq(
		GFVariantData.get_option_string(description, "format"),
		GFConfigPipelineIR.FORMAT,
		"IR 摘要应带稳定格式。"
	)
	assert_eq(
		GFVariantData.get_option_int(description, "format_version"),
		GFConfigPipelineIR.FORMAT_VERSION,
		"IR 摘要应带格式版本。"
	)
	assert_eq(
		GFVariantData.get_option_int(description, "table_count"),
		1,
		"重复表不得污染 IR。"
	)


func test_pipeline_descriptors_and_freshness_fingerprint_share_stage_contracts() -> void:
	var descriptors: Array[Dictionary] = GFConfigPipeline.new().get_stage_descriptors()
	var descriptor_ids: PackedStringArray = PackedStringArray()
	for descriptor: Dictionary in descriptors:
		var _descriptor_appended: bool = descriptor_ids.append(GFVariantData.get_option_string(descriptor, "stage_id"))
	var expected_stage_ids: PackedStringArray = PackedStringArray(
		[
			GFConfigPipelineReaderStage.STAGE_ID,
			GFConfigPipelineLayoutStage.STAGE_ID,
			GFConfigPipelineValidationStage.STAGE_ID,
			GFConfigPipelineTargetStage.STAGE_ID,
			GFConfigPipelineCommitStage.STAGE_ID,
		]
	)
	assert_eq(
		descriptor_ids,
		expected_stage_ids,
		"Pipeline 应以稳定顺序公开实际阶段组合。"
	)

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.output_path = "user://gf-output/fingerprint.json"
	var manifest: Dictionary = GFConfigPipelineArtifactManifest.new().make_manifest("", profile)
	var fingerprint: Dictionary = GFVariantData.get_option_dictionary(manifest, "compiler_fingerprint")
	var fingerprint_ids: PackedStringArray = PackedStringArray()
	for entry_value: Variant in GFVariantData.get_option_array(fingerprint, "stage_entries"):
		var entry: Dictionary = GFVariantData.as_dictionary(entry_value)
		var _fingerprint_id_appended: bool = fingerprint_ids.append(GFVariantData.get_option_string(entry, "id"))
	for stage_id: String in expected_stage_ids:
		assert_has(
			fingerprint_ids,
			stage_id,
			"freshness 指纹必须覆盖阶段实现：%s。" % stage_id
		)
	assert_has(
		fingerprint_ids,
		GFConfigPipelineIR.FORMAT,
		"freshness 指纹必须覆盖数据库 IR 契约。"
	)
	assert_has(
		fingerprint_ids,
		GFConfigPipelineTableIR.FORMAT,
		"freshness 指纹必须覆盖单表 IR 契约。"
	)


func test_custom_stage_implementation_is_recorded_in_export_fingerprint() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_custom_stage_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"custom_stage"
	profile.database_id = &"main"
	profile.output_path = _track_path("user://gf-output/gf_config_pipeline_custom_stage_%d.tres" % Time.get_ticks_usec())
	profile.sources = [
		_make_source(
			source_path,
			_make_item_schema()
		),
	]
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([CustomReaderStage]).configure_stages(CustomReaderStage.new())
	var export_result: Dictionary = pipeline.export_profile(
		profile,
		{ "dry_run": true, "write_manifest": true, }
	)
	var manifest: Dictionary = GFVariantData.get_option_dictionary(export_result, "manifest")
	var fingerprint: Dictionary = GFVariantData.get_option_dictionary(manifest, "compiler_fingerprint")
	var custom_entry: Dictionary = {}
	for entry_value: Variant in GFVariantData.get_option_array(fingerprint, "stage_entries"):
		var entry: Dictionary = GFVariantData.as_dictionary(entry_value)
		if GFVariantData.get_option_string(entry, "id") == CustomReaderStage.CUSTOM_STAGE_ID:
			custom_entry = entry
			break

	assert_true(
		GFVariantData.get_option_bool(export_result, "success"),
		"自定义 Stage 的 dry-run 导出应成功。"
	)
	assert_false(
		custom_entry.is_empty(),
		"导出 manifest 必须记录实际自定义 Stage，而不是内置 Reader。"
	)
	assert_eq(
		GFVariantData.get_option_int(custom_entry, "implementation_version"),
		7,
		"manifest 应记录自定义 Stage 实现版本。"
	)
	assert_eq(
		GFVariantData.get_option_string(custom_entry, "path"),
		"res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_stages.gd",
		"manifest 应哈希自定义 Stage 的真实脚本。"
	)


func test_compiler_fingerprint_tracks_declared_stage_dependencies() -> void:
	var dependency_path: String = _write_text(
		"user://gf_config_pipeline_stage_dependency_%d.gd" % Time.get_ticks_usec(),
		"extends RefCounted\nconst SEMANTIC_VALUE := 1\n"
	)
	var reader: DependencyReaderStage = DependencyReaderStage.new()
	reader.dependency_path = dependency_path
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([DependencyReaderStage]).configure_stages(reader)
	var manifest_helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	manifest_helper.configure_compiler_stages(pipeline.get_stage_descriptors())
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.output_path = "user://gf-output/fingerprint.json"
	var first_manifest: Dictionary = manifest_helper.make_manifest("", profile)
	var _rewritten_dependency: String = _write_text(dependency_path, "extends RefCounted\nconst SEMANTIC_VALUE := 2\n")
	var second_manifest: Dictionary = manifest_helper.make_manifest("", profile)
	var first_fingerprint: Dictionary = GFVariantData.get_option_dictionary(first_manifest, "compiler_fingerprint")
	var dependency_recorded: bool = false
	for entry_value: Variant in GFVariantData.get_option_array(first_fingerprint, "stage_entries"):
		var entry: Dictionary = GFVariantData.as_dictionary(entry_value)
		if GFVariantData.get_option_string(entry, "id") != DependencyReaderStage.CUSTOM_STAGE_ID:
			continue
		for dependency_value: Variant in GFVariantData.get_option_array(entry, "implementation_dependencies"):
			var dependency: Dictionary = GFVariantData.as_dictionary(dependency_value)
			if GFVariantData.get_option_string(dependency, "path") == dependency_path:
				dependency_recorded = true

	assert_true(dependency_recorded, "自定义 Stage 声明的实现依赖必须进入 compiler fingerprint。")
	assert_ne(
		GFVariantData.get_option_string(first_manifest, "compiler_digest"),
		GFVariantData.get_option_string(second_manifest, "compiler_digest"),
		"只修改 Stage helper 也必须改变 compiler digest。"
	)
	var validation_descriptor: Dictionary = GFConfigPipelineValidationStage.new().get_stage_descriptor()
	var validation_dependencies: PackedStringArray = GFVariantData.get_option_packed_string_array(validation_descriptor, "implementation_dependencies")
	assert_has(
		validation_dependencies,
		"res://addons/gf/standard/utilities/config/gf_config_table_schema.gd",
		"Validation fingerprint 必须覆盖 schema 推断实现。"
	)
	assert_has(
		validation_dependencies,
		"res://addons/gf/standard/utilities/config/gf_config_table_column.gd",
		"Validation fingerprint 必须覆盖 typed column 实现。"
	)
	for path: String in [
		"res://addons/gf/tools/config_pipeline/gf_config_ir_snapshot.gd",
		"res://addons/gf/standard/utilities/config/validation/gf_config_rule_declaration.gd",
		"res://addons/gf/standard/utilities/config/validation/gf_config_range_validation_rule.gd",
	]:
		assert_has(validation_dependencies, path)


func test_reader_stage_enforces_source_budget_before_returning_payload() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_reader_stage_%d.csv" % Time.get_ticks_usec(),
		"id,name\n1,Potion\n"
	)
	var source: GFConfigPipelineTableSource = _make_source(source_path)
	var reader: GFConfigPipelineReaderStage = GFConfigPipelineReaderStage.new()
	var success_result: Dictionary = reader.read_source(source)
	var budget_result: Dictionary = reader.read_source(
		source,
		{ "max_source_file_bytes": 4 }
	)
	var descriptor: Dictionary = reader.get_stage_descriptor()
	var source_receipt: Dictionary = GFVariantData.get_option_dictionary(success_result, "source_receipt")

	assert_true(
		GFVariantData.get_option_bool(success_result, "success"),
		"Reader 应读取受支持的文本来源。"
	)
	assert_eq(
		GFVariantData.get_option_string(success_result, "payload_kind"),
		"text",
		"CSV 应产生文本载荷。"
	)
	assert_eq(
		GFVariantData.get_option_string(success_result, "text"),
		"id,name\n1,Potion\n",
		"Reader 不应改写来源文本。"
	)
	assert_eq(
		GFVariantData.get_option_int(source_receipt, "size_bytes"),
		17,
		"Reader receipt 应绑定实际读取字节数。"
	)
	assert_eq(
		GFVariantData.get_option_string(source_receipt, "sha256"),
		FileAccess.get_sha256(source_path),
		"Reader receipt 应绑定实际读取字节摘要。"
	)
	assert_false(
		GFVariantData.get_option_bool(budget_result, "success"),
		"超预算来源必须在读取载荷前失败。"
	)
	assert_eq(
		GFVariantData.get_option_string(budget_result, "error_kind"),
		"source_budget_exceeded",
		"Reader 应暴露稳定预算错误。"
	)
	assert_eq(
		GFVariantData.get_option_string(descriptor, "stage_id"),
		"gf.config.reader.builtin",
		"Reader 应声明稳定阶段 ID。"
	)


func test_layout_stage_decodes_reader_payload_and_preserves_source_locations() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_layout_stage_%d.csv" % Time.get_ticks_usec(),
		"id,name\n1,Potion\n"
	)
	var source: GFConfigPipelineTableSource = _make_source(source_path)
	var read_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(source)
	var layout_result: Dictionary = GFConfigPipelineLayoutStage.new().decode_source(source, read_result)
	var rows: Array = GFVariantData.get_option_array(layout_result, "data")
	var row_locations: Array = GFVariantData.get_option_array(layout_result, "row_locations")

	assert_true(
		GFVariantData.get_option_bool(layout_result, "success"),
		"Layout 应解码 Reader 载荷。"
	)
	assert_eq(
		rows.size(),
		1,
		"Layout 应输出一条规范记录。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(rows[0]),
			"name"
		),
		"Potion",
		"Layout 不应丢失字段。"
	)
	assert_eq(
		row_locations.size(),
		1,
		"Layout 应保留记录来源位置。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.as_dictionary(row_locations[0]),
			"line"
		),
		2,
		"CSV 数据行应定位到源文件第二行。"
	)


## 直接调用 Layout 时，循环或超额解析覆盖必须在深复制前由原共享预算拒绝。
func test_layout_stage_admits_parse_overrides_before_copying() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_layout_options_%d.csv" % Time.get_ticks_usec(),
		"id,name\n1,Potion\n"
	)
	var source: GFConfigPipelineTableSource = _make_source(source_path)
	var reader_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(source)
	assert_true(GFVariantData.get_option_bool(reader_result, "success"))
	var reader_snapshot: Dictionary = reader_result.duplicate(true)
	for cyclic: bool in [true, false]:
		var parse_options: Dictionary = {}
		if cyclic:
			parse_options["self"] = parse_options
		else:
			parse_options["payload"] = "x".repeat(16384)
		var budget: GFConfigWorkBudget = GFConfigWorkBudget.new({ "max_value_bytes": 4096 })
		var result: Dictionary = GFConfigPipelineLayoutStage.new().decode_source(
			source,
			reader_result,
			{ "parse_options": parse_options, "work_budget": budget }
		)
		parse_options.clear()
		assert_false(
			GFVariantData.get_option_bool(result, "success"),
			"阶段入口不能先复制未准入的解析选项。"
		)
		var expected_kind: String = "config_work_cycle" if cyclic else "config_work_value_bytes_exceeded"
		assert_eq(
			GFVariantData.get_option_string(result, "error_kind"),
			expected_kind
		)
		assert_false(
			budget.is_ok(),
			"必须锁存调用方传入的同一个预算句柄。"
		)
		var budget_report: Dictionary = GFVariantData.get_option_dictionary(result, "budget_report")
		assert_eq(
			GFVariantData.get_option_string(budget_report, "context"),
			"layout.parse_options"
		)
		var rejected_data: Variant = result.get("data")
		assert_true(rejected_data == null)
		assert_true(GFVariantData.get_option_array(result, "row_locations").is_empty())
		assert_eq(
			reader_result,
			reader_snapshot,
			"拒绝解析覆盖不得修改已读取的正常载荷。"
		)


func test_strict_xlsx_checks_value_elements_instead_of_text_segments() -> void:
	for content: String in [
		"<v>1</v><v>8</v>",
		"<v/><v>8</v>",
		"<v>1</v><v/>",
		"<v>1<label><![CDATA[8]]></label></v>",
		"<v>1<!--split-->8</v>",
		"<v>1<![CDATA[8]]></v>",
	]:
		var sheet: String = '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>'
		sheet += '<row r="1"><c r="A1" t="inlineStr"><is><t>id</t></is></c></row>'
		sheet += '<row r="2"><c r="A2">%s</c></row><row r="3"><c r="A3"><v>7</v></c></row></sheetData></worksheet>' % content
		var source: GFConfigPipelineTableSource = _make_source(
			_write_xlsx_budget_fixture(
				"user://gf-author/gf_config_pipeline_value_%d.xlsx" % Time.get_ticks_usec(),
				sheet
			)
		)
		source.parse_options = { "strict_row_width": false }
		var options: Dictionary = { "strict": true }
		var result: Dictionary = GFConfigPipelineLayoutStage.new().decode_source(
			source,
			GFConfigPipelineReaderStage.new().read_source(source, options),
			options
		)
		if content.count("<v") == 2 or content.contains("<label>"):
			assert_false(
				GFVariantData.get_option_bool(result, "success"),
				content
			)
			assert_eq(
				GFVariantData.get_option_int(result, "error_line"),
				2
			)
			assert_eq(
				GFVariantData.get_option_int(result, "error_column"),
				1
			)
			assert_true(
				is_same(
					result.get("data"),
					null
				)
			)
		else:
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				content
			)
			var rows: Array = GFVariantData.get_option_array(result, "data")
			assert_eq(
				rows,
				[
					{ "id": "18" },
					{ "id": "7" },
				]
			)


func test_xlsx_layout_xml_depth_counts_document_root_as_zero() -> void:
	var source_path: String = _write_xlsx_budget_fixture(
		"user://gf-author/gf_config_pipeline_xlsx_depth_%d.xlsx" % Time.get_ticks_usec(),
		"<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>name</t></is></c></row><row r=\"2\"><c r=\"A2\" t=\"inlineStr\"><is><t>Cat</t></is></c></row></sheetData></worksheet>"
	)
	var source: GFConfigPipelineTableSource = _make_source(source_path)
	var accepted_budget: GFConfigWorkBudget = GFConfigWorkBudget.new({ "max_depth": 5 })
	var accepted: Dictionary = _decode_xlsx_with_budget(source, accepted_budget)
	assert_true(
		GFVariantData.get_option_bool(accepted, "success"),
		"worksheet 根深度为零，最深的 t 元素深度五应在边界内成功。"
	)
	var accepted_usage: Dictionary = GFVariantData.get_option_dictionary(
		accepted_budget.get_report(),
		"usage"
	)
	assert_eq(
		GFVariantData.get_option_int(accepted_usage, "peak_depth"),
		5
	)
	var accepted_rows: Array = GFVariantData.get_option_array(accepted, "data")
	assert_eq(
		accepted_rows.size(),
		1
	)
	var rejected_budget: GFConfigWorkBudget = GFConfigWorkBudget.new({ "max_depth": 4 })
	var rejected: Dictionary = _decode_xlsx_with_budget(source, rejected_budget)
	assert_false(GFVariantData.get_option_bool(rejected, "success"))
	assert_eq(
		GFVariantData.get_option_string(rejected, "error_kind"),
		"config_work_depth_exceeded"
	)
	var no_partial_rows: bool = GFVariantData.get_option_value(rejected, "data") == null
	assert_true(no_partial_rows)


func test_xlsx_layout_input_budget_counts_resolved_cells_before_trim_or_overwrite() -> void:
	var repeated_text: String = " 猫 ".repeat(128)
	var duplicate_count: int = 8
	var repeated_cell: String = "<c r=\"A2\" t=\"s\"><v>1</v></c>"
	var worksheet: String = "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>0</v></c></row><row r=\"2\">"
	worksheet += repeated_cell.repeat(duplicate_count)
	worksheet += "<c r=\"A2\" t=\"s\"><v>2</v></c></row><row r=\"3\"><c r=\"A3\" t=\"s\"><v>1</v></c></row></sheetData></worksheet>"
	var shared_strings: String = "<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><si><t>name</t></si><si><t>%s</t></si><si><t>Cat</t></si></sst>" % repeated_text
	var source_path: String = _write_xlsx_budget_fixture(
		"user://gf-author/gf_config_pipeline_xlsx_input_%d.xlsx" % Time.get_ticks_usec(),
		worksheet,
		shared_strings
	)
	var source: GFConfigPipelineTableSource = _make_source(source_path)
	var archive_bytes: int = FileAccess.get_file_as_bytes(source_path).size()
	var resolved_bytes: int = "name".to_utf8_buffer().size() + "Cat".to_utf8_buffer().size() + repeated_text.to_utf8_buffer().size() * (duplicate_count + 1)
	assert_gt(
		resolved_bytes,
		archive_bytes,
		"共享字符串重复展开的文本应大于压缩归档，才能覆盖解压后的输入预算。"
	)
	var accepted_budget: GFConfigWorkBudget = GFConfigWorkBudget.new({ "max_input_bytes": archive_bytes + resolved_bytes })
	var accepted: Dictionary = _decode_xlsx_with_budget(source, accepted_budget)
	assert_true(
		GFVariantData.get_option_bool(accepted, "success"),
		"归档与每次实际解析的单元格文本恰好达到上限时应成功，最终行映射不得重复计费。"
	)
	var usage: Dictionary = GFVariantData.get_option_dictionary(
		accepted_budget.get_report(),
		"usage"
	)
	assert_eq(
		GFVariantData.get_option_int(usage, "input_bytes"),
		archive_bytes + resolved_bytes,
		"重复共享字符串引用、被覆盖单元格和裁剪前空白均属于已解析输入。"
	)
	var rows: Array = GFVariantData.get_option_array(accepted, "data")
	assert_eq(
		rows.size(),
		2
	)
	if rows.size() == 2:
		assert_eq(
			GFVariantData.get_option_string(
				GFVariantData.as_dictionary(rows[0]),
				"name"
			),
			"Cat"
		)
		assert_eq(
			GFVariantData.get_option_string(
				GFVariantData.as_dictionary(rows[1]),
				"name"
			),
			repeated_text.strip_edges()
		)
	var rejected_budget: GFConfigWorkBudget = GFConfigWorkBudget.new({ "max_input_bytes": archive_bytes + resolved_bytes - 1 })
	var rejected: Dictionary = _decode_xlsx_with_budget(source, rejected_budget)
	assert_false(GFVariantData.get_option_bool(rejected, "success"))
	assert_eq(
		GFVariantData.get_option_string(rejected, "error_kind"),
		"config_work_input_bytes_exceeded"
	)
	var no_partial_rows: bool = GFVariantData.get_option_value(rejected, "data") == null
	assert_true(no_partial_rows)


func test_validation_stage_compiles_layout_result_into_typed_table_ir() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_validation_stage_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var source: GFConfigPipelineTableSource = _make_source(
		source_path,
		_make_item_schema()
	)
	var reader_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(source)
	var layout_result: Dictionary = GFConfigPipelineLayoutStage.new().decode_source(source, reader_result)
	var layout_snapshot: Dictionary = layout_result.duplicate(true)
	var compile_result: Dictionary = GFConfigPipelineValidationStage.new().compile_table(source, layout_result)
	var ir_value: Variant = GFVariantData.get_option_value(compile_result, "ir")

	assert_true(
		GFVariantData.get_option_bool(compile_result, "success"),
		"Validation 应接受合法记录。"
	)
	assert_eq(
		layout_result,
		layout_snapshot,
		"Validation 不应修改调用方持有的 Layout 结果。"
	)
	assert_true(
		ir_value is GFConfigPipelineTableIR,
		"Validation 成功结果必须交付 Table IR。"
	)
	if ir_value is GFConfigPipelineTableIR:
		var table_ir: GFConfigPipelineTableIR = ir_value
		var records: Array[Dictionary] = table_ir.get_records().value
		assert_eq(
			GFVariantData.get_option_int(
				records[0],
				"id"
			),
			1,
			"IR 应保存 schema 转换后的整数。"
		)
		assert_eq(
			GFVariantData.get_option_float(
				records[0],
				"power"
			),
			2.5,
			"IR 应保存 schema 转换后的浮点数。"
		)
		assert_eq(
			GFVariantData.get_option_string(
				_read_ir_dictionary(table_ir.get_metadata()),
				"source_format"
			),
			"csv",
			"IR 应保留通用来源元数据。"
		)


## 直接调用 Validation 时先准入解析覆盖，循环或超额失败不产生 IR，也不改原布局。
func test_validation_stage_admits_parse_overrides_before_copying() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_validation_options_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var source: GFConfigPipelineTableSource = _make_source(
		source_path,
		_make_item_schema()
	)
	var reader_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(source)
	var layout_result: Dictionary = GFConfigPipelineLayoutStage.new().decode_source(source, reader_result)
	assert_true(GFVariantData.get_option_bool(layout_result, "success"))
	var layout_snapshot: Dictionary = layout_result.duplicate(true)
	for cyclic: bool in [true, false]:
		var parse_options: Dictionary = {}
		if cyclic:
			parse_options["self"] = parse_options
		else:
			parse_options["payload"] = "x".repeat(16384)
		var budget: GFConfigWorkBudget = GFConfigWorkBudget.new({ "max_value_bytes": 4096 })
		var result: Dictionary = GFConfigPipelineValidationStage.new().compile_table(
			source,
			layout_result,
			{ "parse_options": parse_options, "work_budget": budget }
		)
		parse_options.clear()
		assert_false(
			GFVariantData.get_option_bool(result, "success"),
			"阶段入口不能先复制未准入的解析选项。"
		)
		var expected_kind: String = "config_work_cycle" if cyclic else "config_work_value_bytes_exceeded"
		assert_eq(
			GFVariantData.get_option_string(result, "error_kind"),
			expected_kind
		)
		assert_false(
			budget.is_ok(),
			"必须锁存调用方传入的同一个预算句柄。"
		)
		var budget_report: Dictionary = GFVariantData.get_option_dictionary(result, "budget_report")
		assert_eq(
			GFVariantData.get_option_string(budget_report, "context"),
			"validation.copy_inputs"
		)
		var rejected_ir: Variant = result.get("ir")
		assert_true(rejected_ir == null)
		assert_eq(
			layout_result,
			layout_snapshot,
			"拒绝解析覆盖不得修改已接纳的正常布局。"
		)


func test_target_stage_materializes_ir_without_reinterpreting_source() -> void:
	var table_ir: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		&"items",
		"res://data/items.csv",
		&"csv",
		[
			{
				&"id": 1,
				&"name": "Potion",
				&"power": 2.5,
			},
		],
		_make_item_schema(),
		{},
		{ "source_path": "res://data/items.csv", "source_format": &"csv" }
	)
	var compilation_ir: GFConfigPipelineIR = GFConfigPipelineIR.create(&"main", "dev")
	assert_true(
		GFVariantData.get_option_bool(
			compilation_ir.add_table(table_ir),
			"success"
		),
		"测试 IR 应能注册表。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			compilation_ir.seal(),
			"success"
		),
		"Target 测试 IR 应先完成封存。"
	)
	var target: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	var target_result: Dictionary = target.materialize_database(compilation_ir)
	var database_value: Variant = GFVariantData.get_option_value(target_result, "database")
	assert_true(
		database_value is GFConfigDatabaseResource,
		"Target 应物化数据库 Resource。"
	)
	if database_value is GFConfigDatabaseResource:
		var database: GFConfigDatabaseResource = database_value
		var export_result: Dictionary = target.make_database_export(database)
		var json_result: Dictionary = target.make_database_json(database)
		var export_data: Dictionary = GFVariantData.get_option_dictionary(export_result, "data")
		assert_true(
			GFVariantData.get_option_bool(target_result, "success"),
			"合法 IR 应物化成功。"
		)
		assert_eq(
			GFVariantData.get_option_string(export_data, "format"),
			"gf.config.database",
			"JSON 目标应保留稳定格式。"
		)
		assert_true(
			GFVariantData.get_option_string(json_result, "text").contains("\"format\": \"gf.config.database\""),
			"Target 应完整拥有稳定 JSON 文本序列化。"
		)
		assert_eq(
			database.get_table_ids(),
			PackedStringArray(["items"]),
			"Target 不应重解释或重命名表。"
		)


func test_commit_stage_rolls_back_existing_and_new_artifacts() -> void:
	var existing_path: String = _write_text(
		"user://gf_config_pipeline_commit_existing_%d.txt" % Time.get_ticks_usec(),
		"before"
	)
	var new_path: String = _track_path("user://gf_config_pipeline_commit_new_%d.txt" % Time.get_ticks_usec())
	var commit_stage: GFConfigPipelineCommitStage = GFConfigPipelineCommitStage.new()
	var transaction: Dictionary = commit_stage.begin(
		PackedStringArray([existing_path, new_path]),
		{
			"allowed_roots": PackedStringArray([existing_path.get_base_dir()]),
		}
	)
	assert_true(
		GFVariantData.get_option_bool(transaction, "ok"),
		"Commit 应成功捕获事务前状态。"
	)
	var _existing_rewrite_path: String = _write_text(existing_path, "after")
	var _new_write_path: String = _write_text(new_path, "new")
	var rollback_result: Dictionary = commit_stage.rollback(transaction)

	assert_true(
		GFVariantData.get_option_bool(rollback_result, "ok"),
		"Rollback 应恢复全部路径。"
	)
	assert_eq(
		_read_text(existing_path),
		"before",
		"Rollback 应恢复已有文件。"
	)
	assert_false(
		FileAccess.file_exists(new_path),
		"Rollback 应删除事务中新建的文件。"
	)


func test_commit_stage_rejects_canonical_duplicate_targets() -> void:
	var target_path: String = _track_path("user://gf_config_pipeline_duplicate_target_%d.txt" % Time.get_ticks_usec())
	var equivalent_path: String = (target_path.get_base_dir().path_join("./%s" % target_path.get_file()))
	var transaction: Dictionary = (
		GFConfigPipelineCommitStage.new().begin(
			PackedStringArray([target_path, equivalent_path]),
			{
				"allowed_roots": PackedStringArray([target_path.get_base_dir()]),
			}
		)
	)

	assert_false(
		GFVariantData.get_option_bool(transaction, "ok"),
		"规范化后相同的产物目标必须在事务 begin 阶段被拒绝。"
	)
	assert_true(
		"; ".join(GFVariantData.get_option_packed_string_array(transaction, "issues")).contains("duplicated"),
		"重复目标应返回可诊断的事务问题。"
	)
	assert_false(
		FileAccess.file_exists(target_path),
		"重复目标 preflight 不得产生任何文件。"
	)


func test_export_rolls_back_when_source_changes_after_compilation() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_receipt_source_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_receipt_database_%d.json" % Time.get_ticks_usec())
	var manifest_path: String = _track_path("user://gf-output/gf_config_pipeline_receipt_manifest_%d.json" % Time.get_ticks_usec())
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"source_receipt"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.sources = [
		_make_source(
			source_path,
			_make_item_schema()
		),
	]
	var commit_stage: MutatingSourceCommitStage = MutatingSourceCommitStage.new()
	commit_stage.source_path = source_path
	commit_stage.replacement_text = "id,name,power\n2,Elixir,7.5\n"
	var pipeline: GFConfigPipeline = (
		GFConfigPipeline.new().configure_stages(
			null,
			null,
			null,
			null,
			commit_stage
		)
	)
	var export_result: Dictionary = pipeline.export_profile(
		profile,
		{
			"manifest_path": manifest_path,
			"write_manifest": true,
			"scan_filesystem": false,
		}
	)
	var source_validation: Dictionary = GFVariantData.get_option_dictionary(export_result, "source_validation_report")

	assert_false(
		GFVariantData.get_option_bool(export_result, "success"),
		"来源在 build 后漂移时，整批导出必须失败。"
	)
	assert_true(
		GFVariantData.get_option_bool(source_validation, "success"),
		"来源漂移比较本身应成功完成。"
	)
	assert_false(
		GFVariantData.get_option_bool(source_validation, "stable"),
		"来源漂移报告必须区分不稳定状态。"
	)
	assert_eq(
		GFVariantData.get_option_string(source_validation, "error_code"),
		"source_changed_during_export",
		"来源漂移应返回稳定错误码。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"来源漂移后数据库产物必须回滚。"
	)
	assert_false(
		FileAccess.file_exists(manifest_path),
		"来源漂移后 manifest 产物必须回滚。"
	)
	assert_eq(
		_read_text(source_path),
		commit_stage.replacement_text,
		"事务只能回滚产物，不应改写外部来源文件。"
	)


func test_target_json_export_enforces_cycle_depth_node_and_byte_budgets() -> void:
	var target: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	var database: GFConfigDatabaseResource = GFConfigDatabaseResource.new()
	var cyclic_metadata: Dictionary = {}
	cyclic_metadata["self"] = cyclic_metadata
	database.metadata = cyclic_metadata
	var cycle_result: Dictionary = target.make_database_export(database)
	cyclic_metadata.clear()
	database.metadata = {}

	var deep_metadata: Dictionary = {}
	var cursor: Dictionary = deep_metadata
	for depth_index: int in range(300):
		var child: Dictionary = {}
		cursor["child"] = child
		cursor = child
	database.metadata = deep_metadata
	var depth_result: Dictionary = target.make_database_export(
		database,
		{ "max_depth": 1000000 }
	)
	database.metadata = { "values": range(16) }
	var node_result: Dictionary = target.make_database_export(
		database,
		{ "max_nodes": 8 }
	)
	database.metadata = { "text": "x".repeat(256) }
	var byte_result: Dictionary = target.make_database_json(
		database,
		{ "max_output_bytes": 64 }
	)

	assert_false(
		GFVariantData.get_option_bool(cycle_result, "success"),
		"循环 metadata 必须 fail-closed。"
	)
	assert_true(
		GFVariantData.get_option_string(cycle_result, "error").contains("循环"),
		"循环失败应明确报告 cycle 原因。"
	)
	assert_false(
		GFVariantData.get_option_bool(depth_result, "success"),
		"调用方不得用超大 max_depth 取消框架硬上限。"
	)
	assert_true(
		GFVariantData.get_option_string(depth_result, "error").contains("max_depth"),
		"深度失败应报告 max_depth。"
	)
	assert_false(
		GFVariantData.get_option_bool(node_result, "success"),
		"JSON 转换必须执行 max_nodes 预算。"
	)
	assert_true(
		GFVariantData.get_option_string(node_result, "error").contains("max_nodes"),
		"节点失败应报告 max_nodes。"
	)
	assert_false(
		GFVariantData.get_option_bool(byte_result, "success"),
		"JSON 文本必须执行 max_output_bytes 预算。"
	)
	assert_true(
		GFVariantData.get_option_string(byte_result, "error").contains("max_output_bytes"),
		"字节失败应报告 max_output_bytes。"
	)


func test_pipeline_build_result_exposes_the_ir_used_by_target_stage() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_ir_result_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var source: GFConfigPipelineTableSource = _make_source(
		source_path,
		_make_item_schema()
	)
	var result: Dictionary = GFConfigPipeline.new().build_table(source)

	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		"Pipeline 应通过阶段链构建合法表。"
	)
	assert_true(
		GFVariantData.get_option_value(result, "ir") is GFConfigPipelineTableIR,
		"构建结果应暴露实际物化的版本化 IR。"
	)
	assert_true(
		GFVariantData.get_option_value(result, "table") is GFConfigTableResource,
		"既有表资源结果应继续由 Target 交付。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(result, "source_receipt"),
			"sha256"
		),
		FileAccess.get_sha256(source_path),
		"构建结果必须携带实际 Reader 编译收据。"
	)


func test_export_requires_concrete_stage_and_configuration() -> void:
	for explicit_targets: bool in [false, true]:
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		_setup_consumer_profile(
			profile,
			["client"]
		)
		var path: String = profile.consumer_targets[0].output_path
		var options: Dictionary = { "write_manifest": true, "manifest_path": _track_path(path + ".manifest.json") }
		if explicit_targets:
			options["targets"] = ["client"]
		var tracked: TrackedStageB = TrackedStageB.new()
		var stages: Array[StampStage] = [
			StampStage.new(),
			OtherStampStage.new(),
			TrackedStageA.new(),
			tracked,
			tracked,
			tracked,
			InheritedStage.new(),
		]
		for i: int in stages.size():
			if i == 5:
				tracked.suffix = "-changed"
			var stage: StampStage = stages[i]
			var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
				null,
				null,
				null,
				stage
			)
			var run: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(run, "success"),
				str(run.get("error"))
			)
			var document: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(FileAccess.get_file_as_string(path)))
			assert_eq(
				GFVariantData.get_option_string(
					GFVariantData.get_option_dictionary(document, "metadata"),
					"implementation"
				),
				stage.stamp()
			)


func test_export_rechecks_real_bytes_and_rejects_retired_cli_option() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var path: String = profile.consumer_targets[0].output_path
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var result: Dictionary = pipeline.export_profile(
		profile,
		{ "target": "client" }
	)
	assert_true(GFVariantData.get_option_bool(result, "success"))
	var generated: PackedByteArray = FileAccess.get_file_as_bytes(path)
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	if file == null:
		return
	assert_true(
		file.store_buffer(
			PackedByteArray(
				[
					239,
					187,
					191,
				]
			) + generated
		)
	)
	file.close()
	result = pipeline.export_profile(
		profile,
		{ "target": "client" }
	)
	assert_true(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		FileAccess.get_file_as_bytes(path),
		generated
	)
	assert_false(FileAccess.file_exists(path + ".manifest.json"))
	var invalid: Dictionary = GFConfigPipelineCommand.new().run(["--changed-only"])
	assert_false(GFVariantData.get_option_bool(invalid, "success"))
	assert_string_contains(
		GFDiagnosticMessage.raw_text(GFDiagnosticMessage.get_field(invalid, "error")),
		"--changed-only"
	)


func test_export_freezes_dynamic_target_and_next_export_rechecks_field_projection() -> void:
	const Profile = preload("fixtures/fixed_plan_profile.gd")
	var profile: Profile = Profile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	for grouped: bool in [false, true]:
		for trim: bool in [false, true]:
			profile.trim_client = trim
			profile.calls.clear()
			var options: Dictionary = {
				"targets": ["client", "server"],
			} if grouped else { "target": "client" }
			options["write_manifest"] = true
			var report: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(report, "success"),
				str(report.get("error"))
			)
			for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
				if not grouped and target.target_id != &"client":
					continue
				var id: String = String(target.target_id)
				for key: String in [
					id,
					"build_" + id,
					"save_" + id,
				]:
					assert_eq(
						GFVariantData.get_option_int(profile.calls, key),
						1,
						key
					)
				var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(target.output_path))
				var row: Dictionary = data.tables[0].records[0]
				assert_eq(
					row.has("power"),
					id != "client" or not trim
				)
				assert_eq(
					GFVariantData.get_option_int(row, "id"),
					1
				)
				var _manifest: String = _track_path(target.output_path + ".manifest.json")


func test_profile_business_methods_supply_the_effective_plan_without_framework_reload() -> void:
	const SOURCE: String = """extends GFConfigPipelineProfile
func resolve_consumer(options: Dictionary = {}) -> Dictionary:
	var result: Dictionary = super.resolve_consumer(options)
	if result.success:
		result.target.visible_fields = {"items": ["id", "name"]}
	return result
"""
	var path: String = _write_text(
		"user://gf-author/" + GFUuid.generate_v4() + ".gd",
		SOURCE
	)
	var script: GDScript = ResourceLoader.load(path)
	var profile: GFConfigPipelineProfile = script.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	var _manifest: String = _track_path(target.output_path + ".manifest.json")
	var updated: String = SOURCE.replace('["id", "name"]', '["id"]')
	var _updated: String = _write_text(path, updated)
	script.source_code = updated
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var options: Dictionary = {
		"target": "client",
		"write_manifest": true,
		"scan_filesystem": false,
	}
	var digests: Array[String] = []
	for reloaded: bool in [false, true]:
		if reloaded:
			assert_eq(
				script.reload(true),
				OK
			)
		var result: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		if not GFVariantData.get_option_bool(result, "success"):
			continue
		var manifest: Dictionary = result.manifest
		var digest: String = GFVariantData.get_option_string(manifest, "options_digest")
		assert_false(digest.is_empty())
		assert_false(digests.has(digest))
		digests.append(digest)
		var data: Dictionary = JSON.parse_string(_read_text(target.output_path))
		var row: Dictionary = data.tables[0].records[0]
		assert_eq(
			row.has("name"),
			not reloaded
		)
		assert_eq(
			GFVariantData.get_option_int(row, "id"),
			1
		)
	assert_eq(
		digests.size(),
		2
	)


func test_batch_freezes_each_projection_before_preview_and_allows_new_plans_next_time() -> void:
	const Profile = preload("fixtures/fixed_plan_profile.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for selection: Dictionary in [
		{ "target": "client" },
		{
			"targets": ["client"],
		},
		{},
	]:
		var profiles: Array[GFConfigPipelineProfile] = []
		for expand: bool in [false, true]:
			var profile: Profile = Profile.new()
			_setup_consumer_profile(
				profile,
				["client", "server"]
			)
			profile.expand_on_repeat = expand
			profile.sources[0].schema = null
			profile.sources[0].schema_options = { "typed_headers": true }
			var _source: String = _write_text(
				profile.sources[0].source_path,
				"id:int!,power:int!,secret:string\n1,3,STAFF_ONLY\n"
			)
			profiles.append(profile)
		var options: Dictionary = selection.merged({ "scan_filesystem": false })
		for pass_index: int in 2:
			var result: Dictionary = pipeline.export_profiles(profiles, options)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			if not GFVariantData.get_option_bool(result, "success"):
				continue
			for profile: Profile in profiles:
				var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
				for key: String in [
					"client",
					"save_client",
					"build_client",
				]:
					assert_eq(
						GFVariantData.get_option_int(profile.calls, key),
						pass_index + 1,
						key
					)
				assert_eq(
					GFVariantData.get_option_int(profile.calls, "server"),
					pass_index + 1 if selection.is_empty() else 0
				)
				var json: String = _read_text(target.output_path)
				var data: Dictionary = JSON.parse_string(json)
				var row: Dictionary = data.tables[0].records[0]
				var include_secret: bool = profile.expand_on_repeat and pass_index == 1
				assert_eq(
					row.has("power"),
					not profile.expand_on_repeat and pass_index == 0
				)
				assert_eq(
					row.has("secret"),
					include_secret
				)
				assert_eq(
					json.contains("STAFF_ONLY"),
					include_secret
				)
				assert_eq(
					GFVariantData.get_option_int(row, "id"),
					1
				)


func test_export_plan_detaches_resource_settings_from_the_project() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var setting: Gradient = Gradient.new()
	setting.set_color(0, Color.RED)
	var options: Dictionary = {
		"target": "client",
		"save_options": { "project_setting": setting },
	}
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var plan: Dictionary = pipeline.resolve_export_consumer(profile, options)
	assert_true(GFVariantData.get_option_bool(plan, "success"))
	var frozen: Gradient = plan.save_options.project_setting
	assert_not_same(frozen, setting)
	setting.set_color(0, Color.BLUE)
	assert_eq(
		frozen.get_color(0),
		Color.RED
	)
	var target: GFConfigPipelineConsumerTarget = plan.target
	assert_not_same(
		target,
		profile.consumer_targets[0]
	)
	assert_eq(
		String(target.target_id),
		"client"
	)


func test_job_progress_never_uses_business_directories_or_overwrites_author_data() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var directory: String = profile.sources[0].source_path.get_basename()
	var _created: Error = DirAccess.make_dir_recursive_absolute(directory)
	var table: String = _write_text(
		directory.path_join("progress.json"),
		'{"a":{"id":1,"name":"Potion","power":2.5}}'
	)
	profile.sources[0].source_path = table
	var output: String = profile.consumer_targets[0].output_path
	var options: Dictionary = { "scan_filesystem": false }
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	var source_digest: String = FileAccess.get_sha256(table)
	var previous: String = FileAccess.get_sha256(output)
	assert_false(previous.is_empty())
	profile.build_options["export_progress"] = { "directory": directory, "job_id": "build" }
	var batch: Array[GFConfigPipelineProfile] = [profile]
	for dry_run: bool in [true, false]:
		options["dry_run"] = dry_run
		for result: Dictionary in [
			pipeline.export_profile(profile, options),
			pipeline.export_profiles(batch, options),
			pipeline.build_profile(profile),
			pipeline.build_database(profile.sources, profile.build_options),
		]:
			assert_false(GFVariantData.get_option_bool(result, "success"))
			assert_eq(
				FileAccess.get_sha256(table),
				source_digest
			)
			assert_eq(
				FileAccess.get_sha256(output),
				previous
			)
	profile.build_options.clear()
	for root: String in [
		"user://gf-config",
		"user://gf-config/jobs",
		"user://gf-config/jobs/child",
	]:
		profile.input_roots = ["user://gf-author", root]
		assert_false(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		profile.input_roots = ["user://gf-author"]
		profile.generated_root = root
		profile.consumer_targets[0].output_path = root.path_join(output.get_file())
		assert_false(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		profile.generated_root = "user://gf-output"
		profile.consumer_targets[0].output_path = output
	assert_eq(
		FileAccess.get_sha256(table),
		source_digest
	)
	assert_eq(
		FileAccess.get_sha256(output),
		previous
	)


func test_parameter_failure_never_drops_delivery_guards_or_publishes_a_partial_batch() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var other: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	_setup_consumer_profile(
		other,
		["client"]
	)
	var output: String = profile.consumer_targets[0].output_path
	other.generated_root = "user://gf-other-output"
	assert_eq(
		DirAccess.make_dir_recursive_absolute(other.generated_root),
		OK
	)
	var earlier: String = _track_path(other.generated_root.path_join(output.get_file()))
	other.consumer_targets[0].output_path = earlier
	var _first: String = _write_text(earlier, "keep-first")
	var options: Dictionary = { "target": "client", "scan_filesystem": false }
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	var old_digest: String = FileAccess.get_sha256(output)
	var _csv: String = _write_text(
		profile.sources[0].source_path,
		"id,name,power\n1,NewPrice,4\n"
	)
	var typed: Dictionary[String, String] = { "indent": "  " }
	profile.save_options = typed
	var batch: Array[GFConfigPipelineProfile] = [other, profile]
	for patch: Dictionary in [
		{ "dry_run": true },
		{ "overwrite_existing": false },
		{
			"allowed_roots": PackedStringArray([other.generated_root]),
		},
		{
			"extension_setting": [1],
		},
	]:
		options["save_options"] = patch
		var single: Dictionary = pipeline.export_profile(profile, options)
		assert_false(GFVariantData.get_option_bool(single, "success"))
		assert_eq(
			GFVariantData.get_option_string(single, "error"),
			"invalid_option_composition"
		)
		assert_eq(
			FileAccess.get_sha256(output),
			old_digest
		)
		var grouped: Dictionary = pipeline.export_profile(
			profile,
			{
				"save_options": patch,
				"targets": ["client"],
			}
		)
		assert_false(GFVariantData.get_option_bool(grouped, "success"))
		assert_eq(
			FileAccess.get_sha256(output),
			old_digest
		)
		var report: Dictionary = pipeline.export_profiles(batch, options)
		assert_false(GFVariantData.get_option_bool(report, "success"))
		assert_eq(
			GFVariantData.get_option_int(report, "failed_index"),
			1
		)
		assert_eq(
			_read_text(earlier),
			"keep-first"
		)
		assert_eq(
			FileAccess.get_sha256(output),
			old_digest
		)
		var manifest: Dictionary = GFConfigPipelineArtifactManifest.new().make_manifest(
			"",
			profile,
			options
		)
		var scan: Dictionary = manifest.scan_report
		assert_false(GFVariantData.get_option_bool(scan, "success"))
		assert_eq(
			GFVariantData.get_option_string(manifest, "options_digest"),
			""
		)
	options["save_options"] = { "indent": " " }
	options["dry_run"] = true
	var preview: Dictionary = pipeline.export_profile(profile, options)
	assert_true(GFVariantData.get_option_bool(preview, "success"))
	assert_true(GFVariantData.get_option_bool(preview, "dry_run"))
	assert_eq(
		FileAccess.get_sha256(output),
		old_digest
	)
	assert_eq(
		typed,
		{ "indent": "  " }
	)
	options["dry_run"] = false
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	assert_ne(
		FileAccess.get_sha256(output),
		old_digest
	)


func test_parameter_rejection_reaches_standalone_operations_before_any_file_write() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var output: String = profile.consumer_targets[0].output_path
	var built: Dictionary = pipeline.build_profile(
		profile,
		{ "target": "client" }
	)
	assert_true(GFVariantData.get_option_bool(built, "success"))
	var database: GFConfigDatabaseResource = built.database
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.save_database(database, output),
			"success"
		)
	)
	var previous: String = FileAccess.get_sha256(output)
	database.version = "must-not-write"
	var typed: Dictionary[String, String] = {}
	profile.save_options = typed
	profile.access_options = typed
	profile.build_options = typed
	var path: String = _track_path(output.get_basename() + "_access.gd")
	var _existing: String = _write_text(path, "keep")
	profile.consumer_targets[0].access_output_path = path
	for key: String in [
		"build_options",
		"save_options",
		"access_options",
	]:
		var invalid: Dictionary = {
			key: { "bad": true },
			"target": "client",
		}
		var composed: GFConfigOptionsResult
		match key:
			"build_options":
				composed = profile.make_build_options(invalid)
			"save_options":
				composed = profile.make_save_options(invalid)
			"access_options":
				composed = profile.make_access_options(invalid)
		assert_false(composed.success)
		assert_true(composed.options == null)
		assert_eq(composed.error, "invalid_option_composition")
		_assert_resource_option_rejected(
			pipeline.export_profile(profile, invalid),
			output,
			previous
		)
		assert_eq(
			_read_text(path),
			"keep"
		)


func test_option_results_reject_masked_errors_and_isolate_nested_calls() -> void:
	const ReentrantProfile = preload("fixtures/reentrant_profile.gd")
	var profile: ReentrantProfile = ReentrantProfile.new()
	var typed: Dictionary[String, String] = {}
	profile.build_options = typed
	profile.save_options = { "success": false }
	var invalid: Dictionary = { "save_options": 17 }
	for mode: String in [
		"ignore",
		"null",
		"recover",
		"reject",
		"nested",
	]:
		profile.mode = mode
		var input: Dictionary = invalid if mode == "ignore" else {}
		var outcome: GFConfigOptionsResult = profile._resolve_options(
			null,
			"save_options",
			input
		)
		if mode == "nested":
			assert_true(outcome.success)
			var values: Dictionary = outcome.options
			assert_eq(
				values,
				{ "success": false }
			)
			assert_true(values.is_read_only())
			assert_true(profile.nested_rejection)
		else:
			assert_false(outcome.success, mode)
			assert_true(outcome.options == null)
			assert_eq(
				outcome.error,
				"blocked" if mode == "reject" else "invalid_option_composition"
			)
		var next: GFConfigOptionsResult = profile.make_build_options()
		assert_true(next.success)


func test_stage_boundaries_observe_all_reads_without_rewriting_the_declaration() -> void:
	const Project = preload("fixtures/consumer_reader_profile.gd")
	const Reader = preload("fixtures/project_export_reader.gd")
	var profile: Project = Project.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var reader: Reader = Reader.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Reader]).configure_stages(reader)
	for order: Array in [
		["client"],
		["server", "client"],
		["client", "server"],
	]:
		Reader.reads = 0
		Reader.Observer.visits.clear()
		var result: Dictionary = pipeline.export_profile(
			profile,
			{ "targets": order, "scan_filesystem": false }
		)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		assert_eq(
			Reader.reads,
			order.size()
		)
		var expected: Array[String] = []
		for id: String in order:
			expected.append("en" if id == "client" else "fr")
		assert_eq(Reader.Observer.visits, expected)
		assert_eq(reader.local_reads, 0)
		assert_true(reader.local_visits.is_empty())


func test_stage_boundaries_filter_delivery_before_budget_snapshot_and_callbacks() -> void:
	const StageOptionsProfile = preload("fixtures/stage_options_profile.gd")
	var profile: StageOptionsProfile = StageOptionsProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "project_language": "en" }
	var basic: Dictionary = pipeline.build_profile(profile, options)
	assert_true(GFVariantData.get_option_bool(basic, "success"))
	var data: Array = []
	var _allocated: int = data.resize(33000)
	data.fill(1)
	var payload: Dictionary = { "data": data, "extra": data.duplicate() }
	for layer: String in [
		"manifest_metadata",
		"manifest_options",
		"save_options",
		"access_options",
	]:
		var overrides: Dictionary = options.duplicate()
		overrides[layer] = payload
		var result: Dictionary = pipeline.build_profile(profile, overrides)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		assert_false(profile.seen.has(layer))
		assert_eq(
			GFVariantData.get_option_string(profile.seen, "project_language"),
			"en"
		)
		assert_eq(
			GFVariantData.get_option_dictionary(result, "budget_report"),
			GFVariantData.get_option_dictionary(basic, "budget_report")
		)
	var invalid: Dictionary = pipeline.build_profile(
		profile,
		{ "build_options": payload }
	)
	assert_false(GFVariantData.get_option_bool(invalid, "success"))


func test_stage_boundaries_work_limits_belong_to_the_entry_before_the_callback() -> void:
	const StageOptionsProfile = preload("fixtures/stage_options_profile.gd")
	var profile: StageOptionsProfile = StageOptionsProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	profile.late_limit = true
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var path: String = profile.consumer_targets[0].output_path
	var produced: Dictionary = pipeline.export_profile(
		profile,
		{ "scan_filesystem": false }
	)
	assert_true(
		GFVariantData.get_option_bool(produced, "success"),
		str(produced.get("error"))
	)
	var old: String = FileAccess.get_sha256(path)
	for layer: String in ["work_limits", "build_options"]:
		var options: Dictionary = {
			"work_limits": { "max_input_bytes": 4 },
		}
		if layer == "build_options":
			options = { "build_options": options }
		var denied: Dictionary = pipeline.export_profile(profile, options)
		assert_false(GFVariantData.get_option_bool(denied, "success"))
		assert_eq(
			FileAccess.get_sha256(path),
			old
		)


func test_build_profile_keeps_only_target_permissions_from_unused_delivery_layers() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for layer: String in ["save_options", "access_options"]:
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		_setup_consumer_profile(
			profile,
			["client"]
		)
		var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
		var path: String = "user://gf-output/nested/../" + target.output_path.get_file()
		if layer == "save_options":
			target.output_path = path
		else:
			target.access_output_path = path.get_basename() + ".gd"
			target.access_class_name = "BuildOnlyAccess"
		var unused: Dictionary = {}
		unused["cycle"] = unused
		var options: Dictionary = { "target": "client" }
		options[layer] = unused
		var denied: Dictionary = pipeline.build_profile(profile, options)
		unused["allow_parent_output_path"] = true
		var permitted: Dictionary = pipeline.build_profile(profile, options)
		unused.clear()
		assert_false(GFVariantData.get_option_bool(denied, "success"))
		var issues: Array = denied.report.issues
		if not issues.is_empty():
			var issue: Dictionary = issues[0]
			assert_eq(
				GFVariantData.get_option_string(issue, "kind"),
				"invalid_consumer_target"
			)
		assert_true(
			GFVariantData.get_option_bool(permitted, "success"),
			str(permitted.get("error"))
		)


func test_target_boundary_owns_parameters_before_selection_composition_and_query() -> void:
	const Project = preload("fixtures/target_options_profile.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var manifests: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var profile: Project = Project.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var client: String = profile.consumer_targets[0].output_path
	for in_defaults: bool in [false, true]:
		var columns: Array[String] = ["id", "name"]
		var resource: Resource = Resource.new()
		resource.set_meta(&"columns", columns)
		var options: Dictionary = {
			"scan_filesystem": false,
			"build_options": { "fields": columns },
		}
		if in_defaults:
			profile.save_options = { "context": resource }
		else:
			options["save_options"] = { "context": resource }
		for order: Array in [
			["server", "client"],
			["client", "server"],
			["client"],
		]:
			options["targets"] = order
			var result: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			assert_eq(
				columns.size(),
				2
			)
			assert_true(profile.shared_within_target)
			if FileAccess.file_exists(client):
				var data: Dictionary = JSON.parse_string(_read_text(client))
				var row: Dictionary = data.tables[0].records[0]
				assert_false(row.has("power"))
				assert_eq(
					str(row.name),
					"LongPotion"
				)
		options["targets"] = ["server"]
		var query: Dictionary = manifests.make_manifest(
			"",
			profile,
			options
		)
		var scan: Dictionary = query.scan_report
		assert_true(GFVariantData.get_option_bool(scan, "success"))
		assert_eq(
			columns.size(),
			2
		)
		assert_true(
			is_same(
				resource.get_meta(&"columns"),
				columns
			)
		)
		var local: GFConfigOptionsResult = profile.make_build_options(options)
		assert_true(local.success)
		assert_eq(
			columns.size(),
			2
		)


func test_target_boundary_retains_the_same_fields_after_an_earlier_callback_edits_them() -> void:
	const Project = preload("fixtures/target_options_profile.gd")
	var profile: Project = Project.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	profile.write_in_save = true
	var columns: Array[String] = ["id", "name"]
	var context: Resource = Resource.new()
	context.set_meta(&"columns", columns)
	var options: Dictionary = {
		"scan_filesystem": false,
		"targets": ["server", "client"],
		"build_options": { "fields": columns },
		"save_options": { "context": context },
	}
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var report: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(report, "success"),
		str(report.get("error"))
	)
	assert_true(profile.shared_within_target)
	assert_eq(
		columns.size(),
		2
	)
	assert_true(
		is_same(
			context.get_meta(&"columns"),
			columns
		)
	)


func test_target_boundary_rechecks_all_compiler_files_after_the_last_preview() -> void:
	const Last = preload("fixtures/final_preview_profile.gd")
	const Template = preload("fixtures/compiler_template_profile.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var first: GFConfigPipelineProfile = _resource_option_profile(".json")
	var middle: Template = Template.new()
	_setup_consumer_profile(
		middle,
		["client"]
	)
	var target: GFConfigPipelineConsumerTarget = middle.consumer_targets[0]
	target.access_output_path = _track_path(target.output_path + ".gd")
	target.access_class_name = "BoundaryAccess"
	var last: Last = Last.new()
	_setup_consumer_profile(
		last,
		["client"]
	)
	var path: String = middle.sources[0].source_path + ".template"
	var _created: Error = DirAccess.make_dir_recursive_absolute(first.generated_root)
	var _seed: String = _write_text(first.output_path, "previous product")
	var previous: String = FileAccess.get_sha256(first.output_path)
	for remove: bool in [true, false]:
		for preview: bool in [true, false]:
			var _initial: String = _write_text(path, "original")
			last.after_preview = func() -> void:
				if remove:
					assert_eq(
						DirAccess.remove_absolute(ProjectSettings.globalize_path(path)),
						OK
					)
				else:
					var _edited: String = _write_text(path, "modified")
			var batch: Dictionary = pipeline.export_profiles(
				[
					first,
					middle,
					last,
				],
				{ "scan_filesystem": false, "dry_run": preview }
			)
			assert_false(GFVariantData.get_option_bool(batch, "success"))
			assert_eq(
				GFVariantData.get_option_int(batch, "failed_index"),
				1
			)
			assert_eq(
				FileAccess.get_sha256(first.output_path),
				previous
			)
			assert_false(FileAccess.file_exists(target.output_path))
			assert_false(FileAccess.file_exists(target.access_output_path))


func test_batch_rechecks_earlier_dependencies_after_the_last_preview() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var first: GFConfigPipelineProfile = _resource_option_profile(".json")
	var second: GFConfigPipelineProfile = _resource_option_profile(".res")
	var palette: Gradient = ResourceLoader.load(_save_palette(Color.RED))
	second.sources[0].metadata["palette"] = palette
	const FinalPreviewProfile = preload("fixtures/final_preview_profile.gd")
	var last: FinalPreviewProfile = FinalPreviewProfile.new()
	_setup_consumer_profile(
		last,
		["client"]
	)
	last.default_consumer_target = &"client"
	last.after_preview = func() -> void:
		palette.set_color(0, Color.BLUE)
	var batch: Dictionary = pipeline.export_profiles(
		[
			first,
			second,
			last,
		],
		{ "scan_filesystem": false }
	)
	assert_eq(
		palette.get_color(0),
		Color.BLUE
	)
	assert_false(GFVariantData.get_option_bool(batch, "success"))
	var failed_index: int = batch.failed_index
	assert_eq(failed_index, 1)
	assert_false(FileAccess.file_exists(first.output_path))
	assert_false(FileAccess.file_exists(second.output_path))
	assert_false(FileAccess.file_exists(last.consumer_targets[0].output_path))


func test_parameter_constraints_are_checked_in_nested_and_direct_overrides() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var table: Dictionary[String, int] = { "count": 1 }
	var keyed: Dictionary[int, String] = { 1: "valid" }
	profile.build_options = {
		"rules": [1],
		"mapping": keyed,
	}
	profile.access_options = { "limits": table }
	assert_eq(
		DirAccess.make_dir_recursive_absolute(profile.generated_root),
		OK
	)
	var output: String = profile.consumer_targets[0].output_path
	var _first: String = _write_text(output, "keep")
	for overrides: Dictionary in [
		{
			"build_options": {
				"mapping": { "1": "wrong" },
			},
		},
		{
			"access_options": {
				"limits": { "count": 1.5 },
			},
		},
		{
			"save_options": ["dry_run"],
		},
		{ "build_options": false },
		{ "manifest_options": 1 },
		{ "access_options": "invalid" },
	]:
		overrides["target"] = "client"
		var result: Dictionary = pipeline.export_profile(profile, overrides)
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_eq(
			GFVariantData.get_option_string(result, "error"),
			"invalid_option_composition"
		)
		assert_eq(
			_read_text(output),
			"keep"
		)
	profile.build_options = table
	var direct: Dictionary = pipeline.build_profile(
		profile,
		{ "strict": true }
	)
	assert_false(GFVariantData.get_option_bool(direct, "success"))
	assert_eq(
		table,
		{ "count": 1 }
	)
	assert_eq(
		keyed,
		{ 1: "valid" }
	)


func test_parameter_graph_keeps_identity_across_declaration_layers_and_target_selection() -> void:
	const Profile = preload("fixtures/project_export_profile.gd")
	const Reader = preload("fixtures/project_export_reader.gd")
	var profile: Profile = Profile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var _csv: String = _write_text(
		profile.sources[0].source_path,
		"id,en,fr\n1,Apple,Pomme\n"
	)
	for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
		target.output_path = _track_path(target.output_path.get_basename() + ".res")
		var _manifest: String = _track_path(target.output_path + ".manifest.json")
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var names: PackedStringArray = ["id", "name"]
	profile.build_options = { "base_columns": names }
	var client: String = profile.consumer_targets[0].output_path
	var batch: Array[GFConfigPipelineProfile] = [profile]
	for version: String in ["", "v1"]:
		profile.version = version
		var digests: Array[String] = []
		for shared: bool in [true, false]:
			var options: Dictionary = {
				"target": "client",
				"build_options": { "variant_columns": names if shared else names.duplicate(), "language": "en" if shared else "fr", },
				"write_manifest": true,
				"scan_filesystem": false,
			}
			var expected: String = "Apple" if shared else "Pomme"
			var composed: Dictionary = profile.make_build_options(options).options
			assert_eq(
				is_same(composed.base_columns, composed.variant_columns),
				shared
			)
			var built: Dictionary = pipeline.build_profile(profile, options)
			assert_true(GFVariantData.get_option_bool(built, "success"))
			var database: GFConfigDatabaseResource = built.database
			var row: Dictionary = database.tables[0].records[0]
			assert_eq(
				GFVariantData.get_option_string(row, "name"),
				expected
			)
			var single: Dictionary = pipeline.export_profile(profile, options)
			assert_true(GFVariantData.get_option_bool(single, "success"))
			_check_ordered_product(client, expected)
			var digest: String = _options_from_manifest(client)
			digests.append(digest)
			var query: Dictionary = GFConfigPipelineArtifactManifest.new().make_manifest(
				"",
				profile,
				options
			)
			assert_eq(
				GFVariantData.get_option_string(query, "options_digest"),
				digest
			)
			var _removed: bool = options.erase("target")
			options["targets"] = ["server", "client"]
			Reader.reads = 0
			var result: Dictionary = pipeline.export_profiles(batch, options)
			assert_true(GFVariantData.get_option_bool(result, "success"))
			# 预检和交付共用各自的结果，两个目标各读一次。
			assert_eq(Reader.reads, 2)
			for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
				_check_ordered_product(target.output_path, expected)
			assert_eq(
				_options_from_manifest(client),
				digest
			)
		assert_ne(
			digests[0],
			digests[1]
		)


func test_parameter_snapshot_requires_lossless_setters_and_accepts_business_error_fields() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	const SIGNED_PARAMETER = preload("fixtures/signed_parameter.gd")
	var source: SIGNED_PARAMETER = SIGNED_PARAMETER.new()
	source.normalize = false
	var zero: float = float("0.0")
	source.direction = Vector2(-1.0, -zero)
	assert_lt(
		source.direction.angle(),
		0.0
	)
	assert_true(pipeline._copy_settings({ "direction": source }).is_empty())
	source.direction = Vector2(-1.0, zero)
	assert_false(pipeline._copy_settings({ "direction": source }).is_empty())
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	profile.build_options = { "success": false, "error": "invalid_option_composition" }
	var result: Dictionary = pipeline.export_profile(
		profile,
		{ "target": "client", "dry_run": true }
	)
	assert_true(GFVariantData.get_option_bool(result, "success"))


func test_parameter_evidence_preserves_zero_sign_without_changing_public_canonical_values() -> void:
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var previous: String = ""
	var public_digest: String = ""
	var zero: float = float("0.0")
	for kind: int in 8:
		for negative: bool in [false, true]:
			var y: float = -zero if negative else zero
			var direction: Vector2 = Vector2(-1, y)
			var values: Array = [
				y,
				direction,
				Transform2D(
					Vector2.RIGHT,
					Vector2.DOWN,
					direction
				),
				PackedFloat32Array([y]),
				PackedFloat64Array([y]),
				PackedVector2Array([direction]),
				PackedVector3Array(
					[
						Vector3(
							1,
							y,
							2
						),
					]
				),
				PackedColorArray(
					[
						Color(
							1,
							y,
							0
						),
					]
				),
			]
			var value: Variant = values[kind]
			var settings: Dictionary = {
				"nested": [
					{ "direction": value },
				],
			}
			var current: String = _parameter_digest(helper, settings)
			var canonical: String = GFDeterministicVariantSerializer.sha256(
				value,
				{ "allow_floats": true }
			)
			assert_false(current.is_empty())
			assert_false(canonical.is_empty())
			if negative:
				assert_ne(
					current,
					previous,
					str(kind)
				)
				assert_eq(
					canonical,
					public_digest,
					str(kind)
				)
			previous = current
			public_digest = canonical


func test_setting_graph_rejects_external_alias_drift_even_when_all_values_match() -> void:
	const Reader = preload("fixtures/project_export_reader.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Reader]).configure_stages(Reader.new())
	var profile: GFConfigPipelineProfile = _resource_option_profile(".res")
	var _csv: String = _write_text(
		profile.sources[0].source_path,
		"id,en,fr\n1,Apple,Pomme\n"
	)
	var _manifest: String = _track_path(profile.output_path + ".manifest.json")
	var options: Dictionary = { "write_manifest": true, "scan_filesystem": false }
	for ext: String in [".tres", ".res"]:
		var path: String = _track_path(profile.sources[0].source_path.get_basename() + ext)
		var labels: Array[String] = ["en", "fr"]
		var initial: Resource = Resource.new()
		initial.set_meta(&"columns", labels)
		initial.set_meta(
			&"alternate",
			labels.duplicate()
		)
		assert_eq(
			ResourceSaver.save(initial, path),
			OK
		)
		var stored: Resource = ResourceLoader.load(
			path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		profile.build_options = { "translation": stored }
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		_check_ordered_product(profile.output_path, "Pomme")
		var previous: String = FileAccess.get_sha256(profile.output_path)
		var previous_manifest: String = FileAccess.get_sha256(_manifest)
		stored.set_meta(
			&"alternate",
			stored.get_meta(&"columns")
		)
		for dry: bool in [true, false]:
			options.dry_run = dry
			var failed: Dictionary = pipeline.export_profile(profile, options)
			_assert_resource_option_rejected(
				failed,
				profile.output_path,
				previous
			)
			assert_eq(
				FileAccess.get_sha256(_manifest),
				previous_manifest
			)
			assert_true(
				is_same(
					stored.get_meta(&"columns"),
					stored.get_meta(&"alternate")
				)
			)
		profile.build_options.translation = ResourceLoader.load(
			path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		_check_ordered_product(profile.output_path, "Pomme")


func test_setting_graph_preserves_aliases_across_resource_fields_and_layers() -> void:
	const Reader = preload("fixtures/project_export_reader.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Reader]).configure_stages(Reader.new())
	var profile: GFConfigPipelineProfile = _resource_option_profile(".res")
	var _csv: String = _write_text(
		profile.sources[0].source_path,
		"id,en,fr\n1,Apple,Pomme\n"
	)
	var _manifest: String = _track_path(profile.output_path + ".manifest.json")
	var labels: Array[String] = ["en", "fr"]
	var translation: Resource = Resource.new()
	translation.set_meta(&"columns", labels)
	var digest: String = ""
	for shared: bool in [true, false]:
		var columns: Array[String] = labels if shared else labels.duplicate()
		for mode: String in [
			"first",
			"last",
			"override",
		]:
			var options: Dictionary = { "write_manifest": true, "scan_filesystem": false }
			if mode == "override":
				profile.build_options = { "translation": translation }
				options.build_options = { "columns": columns }
			elif mode == "first":
				profile.build_options = { "translation": translation, "columns": columns }
			else:
				profile.build_options = { "columns": columns, "translation": translation }
			profile.build_options["language"] = "en" if shared else "fr"
			var composed: Dictionary = profile.make_build_options(options).options
			var item: Resource = composed.translation
			assert_eq(
				is_same(
					item.get_meta(&"columns"),
					composed.columns
				),
				shared
			)
			var snapshot: Dictionary = pipeline._copy_settings(composed)
			var frozen: Resource = snapshot.translation
			assert_ne(frozen, translation)
			assert_false(
				is_same(
					frozen.get_meta(&"columns"),
					labels
				)
			)
			assert_eq(
				is_same(
					frozen.get_meta(&"columns"),
					snapshot.columns
				),
				shared
			)
			var result: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			_check_ordered_product(
				profile.output_path,
				"Apple" if shared else "Pomme"
			)
			if mode == "first":
				var next: String = _options_from_manifest(profile.output_path)
				assert_ne(digest, next)
				digest = next
	labels.make_read_only()
	var nested: Resource = Resource.new()
	nested.set_meta(&"preference", translation)
	nested.set_meta(
		&"other",
		[labels]
	)
	var copy: Dictionary = pipeline._copy_settings({ "root": nested, "columns": labels })
	var root: Resource = copy.root
	var child: Resource = root.get_meta(&"preference")
	var rows: Array = root.get_meta(&"other")
	var copied: Array = copy.columns
	assert_true(
		is_same(
			copied,
			child.get_meta(&"columns")
		)
	)
	assert_true(
		is_same(
			copied,
			rows[0]
		)
	)
	assert_true(copied.is_read_only())
	assert_false(is_same(copied, labels))


func test_setting_graph_uses_one_preview_copy_for_database_and_writer() -> void:
	const Writer = preload("fixtures/resource_setting_writer.gd")
	for shared: bool in [true, false]:
		Writer.Observer.reset_writer()
		var writer: Writer = Writer.new()
		var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
			null,
			null,
			null,
			writer
		)
		var profile: GFConfigPipelineProfile = _resource_option_profile(".txt")
		var palette: Gradient = Gradient.new()
		palette.set_color(0, Color.RED)
		profile.metadata = { "palette": palette, "palette_key": "default" }
		profile.save_options = {
			"output_format": &"palette",
			"compare_palette": true,
			"palette_key": "default" if shared else "custom",
			"project_setting": palette if shared else palette.duplicate(true),
		}
		assert_eq(
			DirAccess.make_dir_recursive_absolute(profile.generated_root),
			OK
		)
		var _old: String = _write_text(profile.output_path, "inline=ff0000")
		for dry: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				{ "dry_run": dry, "scan_filesystem": false }
			)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			var saved: Dictionary = result.save_result
			assert_eq(
				GFVariantData.get_option_bool(saved, "changed"),
				shared
			)
			assert_eq(
				GFVariantData.get_option_bool(saved, "written"),
				shared and not dry
			)
			assert_eq(
				_read_text(profile.output_path),
				"ref=palette" if shared and not dry else "inline=ff0000"
			)
		assert_eq(
			Writer.Observer.aliases,
			[
				shared,
				shared,
				shared,
			]
		)
		assert_eq(
			Writer.Observer.indexed,
			[
				true,
				true,
				true,
			]
		)
		assert_eq(
			palette.get_color(0),
			Color.RED
		)


func test_author_boundary_keeps_shared_columns_for_each_projection_and_writer_preview() -> void:
	const Reader = preload("fixtures/project_export_reader.gd")
	const Stages = preload("fixtures/author_setting_stages.gd")
	var writer: Stages.ColumnWriter = Stages.ColumnWriter.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Reader]).configure_stages(
		Reader.new(),
		null,
		null,
		writer
	)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
		target.output_path = _track_path(target.output_path.get_basename() + ".txt")
		var _manifest: String = _track_path(target.output_path + ".manifest.json")
	var labels: Array[String] = ["id", "target_name"]
	for packed: bool in [false, true]:
		var columns: Variant = labels
		if packed:
			columns = PackedStringArray(labels)
		var source: Resource = Resource.new()
		source.set_meta(&"columns", columns)
		profile.metadata = { "source": source, "column_key": "main" }
		for shared: bool in [true, false]:
			var dest: Resource = Resource.new()
			var other: Variant = columns
			if not shared:
				other = labels.duplicate()
				if packed:
					other = PackedStringArray(labels)
			dest.set_meta(&"columns", other)
			for wrapped: bool in [false, true]:
				profile.save_options = { "output_format": &"columns", "column_key": "main" if shared else "local", }
				if wrapped:
					profile.save_options["dest"] = dest
				else:
					profile.save_options["columns"] = other
				_check_author_column_output(
					profile,
					pipeline,
					shared
				)


func _check_author_column_output(
	profile: GFConfigPipelineProfile,
	pipeline: GFConfigPipeline,
	shared: bool
) -> void:
	const Reader = preload("fixtures/project_export_reader.gd")
	var digests: Dictionary = {}
	for ids: Array in [
		["client"],
		["server"],
		["client", "server"],
		["server", "client"],
	]:
		var options: Dictionary = { "write_manifest": true, "scan_filesystem": false }
		if ids.size() == 1:
			options["target"] = ids[0]
		else:
			options["targets"] = ids
		const Observer = preload("fixtures/project_export_observer.gd")
		var observed_actions: Array = Observer.column_writes
		observed_actions.clear()
		Reader.reads = 0
		var result: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		assert_eq(
			Reader.reads,
			ids.size()
		)
		assert_eq(
			observed_actions.size(),
			2 * ids.size()
		)
		for observed: bool in observed_actions:
			assert_eq(observed, shared)
		for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
			var target_name: String = String(target.target_id)
			if not ids.has(target_name):
				continue
			assert_eq(
				_read_text(target.output_path),
				"ref" if shared else "inline"
			)
			var digest: String = _options_from_manifest(target.output_path)
			if ids.size() == 1:
				digests[target_name] = digest
			else:
				assert_eq(
					digest,
					GFVariantData.get_option_string(digests, target_name)
				)


func test_author_boundary_restores_reader_resources_and_direct_columns_together() -> void:
	const Stages = preload("fixtures/author_setting_stages.gd")
	var profile: GFConfigPipelineProfile = _resource_option_profile(".res")
	var _csv: String = _write_text(
		profile.sources[0].source_path,
		"id,en,fr\n1,Apple,Pomme\n"
	)
	var _manifest: String = _track_path(profile.output_path + ".manifest.json")
	var labels: Array[String] = ["en", "fr"]
	for columns: Variant in [labels, PackedStringArray(labels)]:
		var translation: Resource = Resource.new()
		translation.set_meta(&"columns", columns)
		var previous: String = ""
		for shared: bool in [true, false]:
			var reader: Stages.ColumnReader = Stages.ColumnReader.new()
			reader.language = "en" if shared else "fr"
			reader.translation = translation
			reader.columns = columns if shared else VariantAccess.duplicate_graph(columns)
			var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Stages.ColumnReader]).configure_stages(reader)
			var expected: String = "Apple" if shared else "Pomme"
			var options: Dictionary = { "write_manifest": true, "scan_filesystem": false }
			var built: Dictionary = pipeline.build_profile(profile, options)
			_assert_first_name(built, expected)
			for preview: bool in [true, false]:
				options["dry_run"] = preview
				var result: Dictionary = pipeline.export_profile(profile, options)
				_assert_first_name(result, expected)
				assert_same(reader.translation, translation)
				assert_eq(
					is_same(reader.columns, columns),
					shared
				)
			_check_ordered_product(profile.output_path, expected)
			var loaded: Dictionary = GFConfigPipelineArtifactManifest.new().load_manifest(profile.output_path + ".manifest.json")
			var manifest: Dictionary = loaded.manifest
			var digest: String = GFVariantData.get_option_string(manifest, "compiler_digest")
			assert_false(digest.is_empty())
			assert_ne(digest, previous)
			previous = digest


func _assert_first_name(result: Dictionary, expected: String) -> void:
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	var database: GFConfigDatabaseResource = result.get("database")
	assert_not_null(database)
	if database != null:
		var row: Dictionary = database.tables[0].records[0]
		assert_eq(
			GFVariantData.get_option_string(row, "name"),
			expected
		)


func test_author_boundary_rejects_stale_source_order_and_aliases_before_writes() -> void:
	const Stages = preload("fixtures/author_setting_stages.gd")
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Stages.ColumnReader]).configure_stages(Stages.ColumnReader.new())
	var labels: Array[String] = ["en", "fr"]
	for columns: Variant in [
		null,
		labels,
		PackedStringArray(labels),
	]:
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		_setup_consumer_profile(
			profile,
			["client"]
		)
		var client: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
		client.output_path = _track_path(client.output_path.get_basename() + ".res")
		var source: GFConfigPipelineTableSource = profile.sources[0]
		var _csv: String = _write_text(source.source_path, "id,en,fr\n1,Apple,Pomme\n")
		if columns == null:
			source.set_meta(&"en", 1)
			source.set_meta(&"fr", 2)
		else:
			source.metadata = { "base": columns, "columns": columns }
		source.metadata["language"] = "en"
		var before: Dictionary = helper.capture_inputs(profile)
		assert_true(GFVariantData.get_option_bool(before, "success"))
		var options: Dictionary = {
			"target": "client",
			"expected_input_digest": before.digest,
			"scan_filesystem": false,
		}
		_assert_first_name(
			pipeline.export_profile(profile, options),
			"Apple"
		)
		var previous: String = FileAccess.get_sha256(client.output_path)
		if columns == null:
			source.remove_meta(&"en")
			source.set_meta(&"en", 1)
		else:
			source.metadata.columns = VariantAccess.duplicate_graph(columns)
		var after: Dictionary = helper.capture_inputs(profile)
		assert_true(GFVariantData.get_option_bool(after, "success"))
		for key: String in ["digest", "profile_digest"]:
			assert_ne(
				GFVariantData.get_option_string(after, key),
				GFVariantData.get_option_string(before, key)
			)
		assert_eq(
			GFVariantData.get_option_string(after, "source_digest"),
			GFVariantData.get_option_string(before, "source_digest")
		)
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			var refused: Dictionary = pipeline.export_profile(profile, options)
			assert_false(GFVariantData.get_option_bool(refused, "success"))
			assert_eq(
				FileAccess.get_sha256(client.output_path),
				previous
			)
		options["expected_input_digest"] = after.digest
		_assert_first_name(
			pipeline.export_profile(profile, options),
			"Apple"
		)
		source.metadata.language = "fr"
		options["expected_input_digest"] = helper.capture_inputs(profile).digest
		_assert_first_name(
			pipeline.export_profile(profile, options),
			"Pomme"
		)
		_check_ordered_product(client.output_path, "Pomme")


func test_author_boundary_shares_nested_columns_but_not_role_overrides() -> void:
	var profile: GFConfigPipelineProfile = _resource_option_profile(".json")
	var columns: Array[String] = ["id"]
	var defaults: Dictionary = { "columns": columns }
	profile.build_options = defaults
	profile.save_options = defaults
	profile.access_options = defaults
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for patch: Dictionary in [
		{},
		{ "selected": columns },
	]:
		var options: Dictionary = {
			"strict": true,
			"build_options": patch,
			"save_options": patch,
			"access_options": patch,
		}
		var plan: Dictionary = pipeline.resolve_export_consumer(profile, options)
		assert_true(GFVariantData.get_option_bool(plan, "success"))
		var build: Dictionary = plan.build_options
		assert_true(GFVariantData.get_option_bool(build, "strict"))
		for role: Dictionary in [plan.save_options, plan.access_options]:
			assert_false(role.has("strict"))
			assert_true(is_same(role.columns, build.columns))
			assert_false(is_same(role.columns, columns))
			if not patch.is_empty():
				assert_true(is_same(role.selected, build.columns))
	assert_false(defaults.has("strict"))


func test_author_boundary_checks_setter_results_against_the_original_graph() -> void:
	const Evidence = preload("res://addons/gf/tools/config_pipeline/gf_config_declaration_evidence.gd")
	var labels: Array[String] = ["id", "name"]
	var settings: Dictionary = { "a": labels, "b": labels }
	var evidence: Evidence = Evidence.parameters_for(settings)
	var assigned: Dictionary = evidence.copy_internal().get_meta(&"settings")
	assert_true(evidence.matches_settings(assigned))
	assigned.b = labels.duplicate()
	assert_false(evidence.matches_settings(assigned))
	assigned.a = labels
	assigned.b = labels
	assert_false(evidence.matches_settings(assigned))
	assert_false(evidence.matches_settings(settings))


func test_author_boundary_recomputes_manifest_from_saved_inline_and_external_resources() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "write_manifest": true, "scan_filesystem": false }
	for ext: String in [".tres", ".res"]:
		for mode: String in [
			"metadata",
			"build",
			"external",
		]:
			var profile: GFConfigPipelineProfile = _resource_option_profile(".res")
			var _manifest: String = _track_path(profile.output_path + ".manifest.json")
			var path: String = _track_path(profile.sources[0].source_path.get_basename() + ext)
			var palette: Gradient = Gradient.new()
			if mode == "external":
				palette = ResourceLoader.load(
					_save_palette(
						Color.RED,
						_track_path(path.get_basename() + "-palette" + ext)
					)
				)
			if mode == "build":
				profile.build_options = { "palette": palette }
			else:
				profile.metadata = { "palette": palette }
			assert_eq(
				ResourceSaver.save(profile, path),
				OK
			)
			var saved: GFConfigPipelineProfile = ResourceLoader.load(path)
			var result: Dictionary = pipeline.export_profile(saved, options)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			var digest: String = _options_from_manifest(profile.output_path)
			var cold: GFConfigPipelineProfile = ResourceLoader.load(
				path,
				"",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			)
			for source: GFConfigPipelineProfile in [saved, cold]:
				var query: Dictionary = GFConfigPipelineArtifactManifest.new().make_manifest(
					path,
					source,
					options
				)
				assert_true(
					GFVariantData.get_option_bool(
						GFVariantData.get_option_dictionary(query, "scan_report"),
						"success"
					)
				)
				assert_eq(
					digest,
					GFVariantData.get_option_string(query, "options_digest")
				)
			var setting: Gradient = cold.build_options.palette if mode == "build" else cold.metadata.palette
			setting.set_color(0, Color.BLUE)
			var changed: Dictionary = GFConfigPipelineArtifactManifest.new().make_manifest(
				path,
				cold,
				options
			)
			assert_ne(
				digest,
				GFVariantData.get_option_string(changed, "options_digest")
			)


func test_author_boundary_restores_reader_signed_zero_before_export() -> void:
	const Stages = preload("fixtures/author_setting_stages.gd")
	var profile: GFConfigPipelineProfile = _resource_option_profile(".res")
	var _csv: String = _write_text(
		profile.sources[0].source_path,
		"id,en,fr\n1,Apple,Pomme\n"
	)
	for mode: String in [
		"default",
		"scalar",
		"vector",
		"nonzero",
	]:
		var reader: Stages.SignedReader = Stages.SignedReader.new()
		if mode == "scalar":
			reader.elevation = -0.0
		elif mode == "vector":
			reader.heading = Vector2(-1.0, -0.0)
		elif mode == "nonzero":
			reader.elevation = -0.125
		var expected: String = "Apple" if mode == "default" else "Pomme"
		var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Stages.SignedReader]).configure_stages(reader)
		var built: Dictionary = pipeline.build_profile(profile)
		assert_true(GFVariantData.get_option_bool(built, "success"))
		var database: GFConfigDatabaseResource = built.database
		var record: Dictionary = database.tables[0].records[0]
		assert_eq(
			GFVariantData.get_option_string(record, "name"),
			expected
		)
		var result: Dictionary = pipeline.export_profile(
			profile,
			{ "scan_filesystem": false }
		)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		_check_ordered_product(profile.output_path, expected)


func test_each_target_reads_independently_even_with_equal_parameters() -> void:
	const Profile = preload("fixtures/resource_setting_profile.gd")
	const Reader = preload("fixtures/project_export_reader.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Reader]).configure_stages(Reader.new())
	var profile: Profile = Profile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var setting: Gradient = Gradient.new()
	profile.build_options = { "project_setting": setting }
	for mode: String in [
		"same",
		"distinct",
		"delivery",
	]:
		profile.server_setting = Gradient.new() if mode == "distinct" else setting
		profile.save_options = { "linked": setting } if mode == "delivery" else {}
		Reader.reads = 0
		var report: Dictionary = pipeline.export_profile(
			profile,
			{
				"targets": ["client", "server"],
				"scan_filesystem": false,
			}
		)
		assert_true(
			GFVariantData.get_option_bool(report, "success"),
			str(report.get("error"))
		)
		assert_eq(Reader.reads, 2)


func test_ordered_settings_keep_single_and_joint_exports_equivalent() -> void:
	const Profile = preload("fixtures/ordered_setting_profile.gd")
	const Reader = preload("fixtures/project_export_reader.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Reader]).configure_stages(Reader.new())
	var profile: Profile = Profile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var _csv: String = _write_text(
		profile.sources[0].source_path,
		"id,en,fr\n1,Apple,Pomme\n"
	)
	for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
		target.output_path = _track_path(target.output_path.get_basename() + ".res")
		var _manifest: String = _track_path(target.output_path + ".manifest.json")
	for mode: String in [
		"resource",
		"ordered",
		"script_type",
		"packed_alias",
		"signed_zero",
		"metadata_order",
	]:
		profile.metadata_order = mode == "metadata_order"
		profile.signed_direction = mode == "signed_zero"
		profile.packed_columns = mode == "packed_alias"
		profile.plain_options = mode == "ordered"
		profile.typed_rows = mode == "script_type"
		profile.client_french = false
		var digests: Dictionary = {}
		for ids: Array in [
			["client"],
			["server"],
			["client", "server"],
			["server", "client"],
		]:
			var options: Dictionary = { "write_manifest": true, "scan_filesystem": false }
			if ids.size() == 1:
				options["target"] = ids[0]
			else:
				options["targets"] = ids
			Reader.reads = 0
			var result: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			assert_eq(
				Reader.reads,
				ids.size()
			)
			for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
				var id: String = String(target.target_id)
				if not ids.has(id):
					continue
				_check_ordered_product(
					target.output_path,
					"Apple" if id == "client" else "Pomme"
				)
				var digest: String = _options_from_manifest(target.output_path)
				assert_eq(
					digest,
					GFVariantData.get_option_string(
						digests,
						id,
						digest
					)
				)
				digests[id] = digest
		profile.client_french = true
		Reader.reads = 0
		var shared: Dictionary = pipeline.export_profile(
			profile,
			{ "write_manifest": true, "scan_filesystem": false }
		)
		assert_true(GFVariantData.get_option_bool(shared, "success"))
		assert_eq(
			Reader.reads,
			2,
			mode
		)
		if profile.typed_rows:
			var both: Dictionary = pipeline.export_profile(
				profile,
				{
					"targets": ["server", "client"],
					"scan_filesystem": false,
				}
			)
			assert_true(GFVariantData.get_option_bool(both, "success"))
			assert_eq(Reader.reads, 4)
			_check_ordered_product(
				profile.consumer_targets[1].output_path,
				"Pomme"
			)
		var path: String = profile.consumer_targets[0].output_path
		_check_ordered_product(path, "Pomme")
		assert_ne(
			_options_from_manifest(path),
			GFVariantData.get_option_string(digests, "client")
		)


func _check_ordered_product(path: String, expected: String) -> void:
	var database: GFConfigDatabaseResource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	assert_not_null(database)
	if database != null:
		var record: Dictionary = database.tables[0].records[0]
		assert_eq(
			GFVariantData.get_option_string(record, "name"),
			expected
		)


func _options_from_manifest(path: String) -> String:
	var loaded: Dictionary = GFConfigPipelineArtifactManifest.new().load_manifest(path + ".manifest.json")
	var manifest: Dictionary = GFVariantData.get_option_dictionary(loaded, "manifest")
	var digest: String = GFVariantData.get_option_string(manifest, "options_digest")
	assert_false(digest.is_empty())
	return digest


func test_parameter_composition_keeps_defaults_local_and_preserves_actual_sharing() -> void:
	const Fields = preload("res://addons/gf/tools/config_pipeline/gf_config_compiler_fields.gd")
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var english: Dictionary = { "language": "en" }
	var french: Dictionary = { "language": "fr" }
	var defaults: Dictionary = {
		"a": english,
		"b": french,
		"c": english,
		"d": english,
	}
	var labels: Array[String] = ["id", "name"]
	labels.make_read_only()
	var common: Dictionary = { "enabled": true, "labels": labels }
	profile.build_options = defaults
	profile.save_options = defaults
	profile.access_options = defaults
	for patch: Dictionary in [
		{
			"a": common,
			"b": common,
			"c": common,
			"raw": common,
		},
		{
			"raw": common,
			"c": common,
			"b": common,
			"a": common,
		},
	]:
		var options: Dictionary = {
			"build_options": patch,
			"save_options": patch,
			"access_options": patch,
			"parse_options": patch,
		}
		for actual: Dictionary in [
			profile.make_build_options(options).options,
			profile.make_save_options(options).options,
			profile.make_access_options(options).options,
			Fields.parse_settings(defaults, options).options,
		]:
			var first_language: String = actual.a.language
			var second_language: String = actual.b.language
			var unchanged: Dictionary = actual.d
			var raw: Dictionary = actual.raw
			assert_eq(first_language, "en")
			assert_eq(second_language, "fr")
			assert_eq(unchanged, english)
			assert_eq(raw, common)
			assert_true(is_same(actual.a, actual.c))
			assert_false(is_same(actual.a, actual.d))
			assert_true(is_same(actual.a.labels, actual.b.labels))
			var copied: Array = actual.raw.labels
			assert_true(is_same(copied, actual.a.labels))
			assert_true(copied.is_same_typed(labels))
			assert_true(copied.is_read_only())
			assert_false(is_same(copied, labels))
	assert_eq(
		english,
		{ "language": "en" }
	)
	assert_eq(
		french,
		{ "language": "fr" }
	)
	assert_false(common.has("language"))


func test_parameter_composition_redirects_back_edges_to_the_correct_field() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var shared: Dictionary = { "power": 1 }
	shared["self"] = shared
	profile.build_options = { "a": shared, "b": shared }
	var merged: Dictionary = profile.make_build_options(
		{
			"build_options": {
				"a": { "power": 2 },
			},
		}
	).options
	var first: Dictionary = merged.a
	var second: Dictionary = merged.b
	assert_eq(
		GFVariantData.get_option_int(first, "power"),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(second, "power"),
		1
	)
	assert_true(is_same(first, first.self))
	assert_true(is_same(second, second.self))
	assert_false(is_same(first, second))
	first.clear()
	second.clear()
	shared.clear()


func test_parameter_graph_includes_packed_identity_for_every_supported_element_type() -> void:
	const Fields = preload("res://addons/gf/tools/config_pipeline/gf_config_compiler_fields.gd")
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	for value: Variant in [
		PackedByteArray([1]),
		PackedInt32Array([1]),
		PackedInt64Array([1]),
		PackedFloat32Array([1.0]),
		PackedFloat64Array([1.0]),
		PackedStringArray(["id"]),
		PackedColorArray([Color.RED]),
		PackedVector2Array([Vector2.ONE]),
		PackedVector3Array([Vector3.ONE]),
		PackedVector4Array([Vector4.ONE]),
	]:
		var shared: Dictionary = {
			"left": value,
			"right": [value],
		}
		var snapshot: Dictionary = Fields.options(shared)
		var digest: String = _parameter_digest(helper, shared)
		assert_false(digest.is_empty())
		assert_true(_is_parameter_copy(shared, snapshot))
		assert_eq(
			_parameter_digest(helper, snapshot),
			digest
		)
		snapshot.right = [Fields.new().copy(value)]
		assert_false(_is_parameter_copy(shared, snapshot))
		assert_ne(
			_parameter_digest(helper, snapshot),
			digest
		)


func test_parameter_copy_limits_candidates_for_large_uniform_rule_sets() -> void:
	const Fields = preload("res://addons/gf/tools/config_pipeline/gf_config_compiler_fields.gd")
	const Evidence = preload("res://addons/gf/tools/config_pipeline/gf_config_declaration_evidence.gd")
	for count: int in [
		256,
		512,
		1024,
		2048,
	]:
		for position: int in [
			0,
			1,
			4,
			11,
		]:
			var rows: Array[Dictionary] = []
			var prefix: Dictionary = {}
			for column: int in position:
				prefix[column] = 1
			for index: int in count:
				var rule: Dictionary = prefix.duplicate()
				rule["id"] = index
				rule["weight"] = 1
				rows.append(rule)
			rows.append(rows[0].duplicate())
			rows.append(rows[0])
			var graph: Fields = Fields.new()
			var copied: Array = graph.copy(rows)
			assert_eq(copied, rows)
			assert_false(
				is_same(
					copied[0],
					copied[count]
				)
			)
			assert_true(
				is_same(
					copied[0],
					copied[count + 1]
				)
			)
			# 直接核验候选数，不依赖机器速度。复制和取证不得依赖唯一字段的位置。
			_assert_sparse_rule_candidates(
				graph._links.values(),
				count
			)
			if position == 4:
				var declaration: Evidence._ContainerIndex = Evidence._ContainerIndex.new()
				for row: Dictionary in rows:
					var _index: int = declaration.container_index(row)
				assert_eq(
					declaration.container_index(rows[0]),
					0
				)
				assert_eq(
					declaration.container_index(rows[count]),
					count
				)
				_assert_sparse_rule_candidates(
					declaration._buckets.values(),
					count
				)
				var other: Evidence._ContainerIndex = Evidence._ContainerIndex.new()
				var _copy_index: int = other.container_index(copied[0])
				assert_false(other.intersects(declaration))
				var _shared_index: int = other.container_index(rows[0])
				assert_true(other.intersects(declaration))
				assert_true(declaration.intersects(other))


func test_parameter_copy_common_prefix_preserves_nested_aliases_and_exact_collisions() -> void:
	const Fields = preload("res://addons/gf/tools/config_pipeline/gf_config_compiler_fields.gd")
	var defaults: Dictionary = {}
	var patches: Dictionary = {}
	var rows: Array = []
	for index: int in 256:
		defaults[index] = {
			"world": 1,
			"level": 1,
			"rarity": 1,
			"weight": 1,
			"id": index,
		}
		patches[index] = { "active": true }
		rows.append(
			[
				1,
				1,
				1,
				1,
				index,
				1,
			]
		)
		rows.append(
			PackedInt32Array(
				[
					1,
					1,
					1,
					1,
					index,
					1,
				]
			)
		)
	var composition: Fields = Fields.new()
	var result: Dictionary = composition.overlay(defaults, patches).options
	assert_eq(
		result.size(),
		defaults.size()
	)
	var last_rule: Dictionary = result[255]
	assert_true(GFVariantData.get_option_bool(last_rule, "active"))
	assert_eq(
		GFVariantData.get_option_int(last_rule, "id"),
		255
	)
	_assert_sparse_rule_candidates(
		composition._compositions.values(),
		defaults.size()
	)
	var graph: Fields = Fields.new()
	var copied: Array = graph.copy(rows)
	_assert_sparse_rule_candidates(
		graph._links.values(),
		rows.size()
	)
	assert_true(_is_parameter_copy(rows, copied))

	# 来源映射每行都有相同的短键集合，行号在下一层。读取同一字段的两种写法应指向同一份副本。
	var locations: Array[Dictionary] = []
	for line: int in 1024:
		var cell: Dictionary = { "line": line }
		locations.append({ "id": cell, "primary": cell })
	var source_graph: Fields = Fields.new()
	var projected: Array[Dictionary] = source_graph.copy(locations)
	_assert_sparse_rule_candidates(
		source_graph._links.values(),
		locations.size()
	)
	for line: int in locations.size():
		var row: Dictionary = projected[line]
		if (
			not is_same(row.id, row.primary)
			or is_same(
				row.id,
				locations[line].id
			)
			or row.id.line != line
		):
			fail_test("Source location alias or row mismatch at %d" % line)
			break

	# 当前层信息完全相同。细分后仍要逐一核对原引用、独立副本和跨行误共享。
	var collision: Array = []
	for _index: int in 32:
		collision.append(
			[
				1,
				1,
				1,
				1,
				["same"],
			]
		)
	collision.append(collision[0])
	var separate: Array = Fields.new().copy(collision)
	assert_true(_is_parameter_copy(collision, separate))
	assert_true(
		is_same(
			separate[0],
			separate.back()
		)
	)
	assert_false(
		is_same(
			separate[0],
			separate[1]
		)
	)
	separate[1] = separate[0]
	assert_false(_is_parameter_copy(collision, separate))


func test_parameter_copy_reuses_wide_containers_without_repeated_full_scans() -> void:
	const Fields = preload("res://addons/gf/tools/config_pipeline/gf_config_compiler_fields.gd")
	var rows: Array[Dictionary] = []
	for index: int in 16:
		var rule: Dictionary = {}
		for column: int in 1024:
			rule[column] = 1
		rule["id"] = index
		rows.append(rule)
	for index: int in 1024:
		rows.append(rows[index % 16])
	var graph: Fields = Fields.new()
	var copied: Array = graph.copy(rows)
	assert_true(
		is_same(
			copied[15],
			copied.back()
		)
	)
	assert_true(graph._links._split.is_empty())


func test_parameter_graph_survives_synchronous_and_worker_delivery_and_manifest_recalculation() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	const Profile = preload("fixtures/parameter_job_profile.gd")
	var profile: Profile = Profile.new()
	_setup_consumer_profile(profile, [])
	profile.default_consumer_target = &""
	var path: String = _track_path(profile.sources[0].source_path + ".tres")
	profile.output_path = _track_path(profile.generated_root.path_join(path.get_file() + ".txt"))
	profile.save_options = { "output_format": &"columns" }
	var _manifest: String = _track_path(profile.output_path + ".manifest.json")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var args: PackedStringArray = [
		"--profile",
		path,
		"--operation",
		"export",
		"--write-manifest",
	]
	var expected: String = ""
	for background: bool in [
		false,
		true,
		false,
	]:
		var result: Dictionary = {}
		if background:
			var job: Job = Job.new()
			assert_true(job.start(args))
			var deadline: int = Time.get_ticks_msec() + 60000
			while result.is_empty() and Time.get_ticks_msec() < deadline:
				await get_tree().process_frame
				result = job.poll()
		else:
			result = GFConfigPipelineCommand.new().run(args)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		assert_eq(
			FileAccess.get_file_as_string(profile.output_path).strip_edges(),
			"id,name"
		)
		var digest: String = _options_from_manifest(profile.output_path)
		if expected.is_empty():
			expected = digest
		assert_eq(digest, expected)

	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var values: Array[int] = [1]
	values.make_read_only()
	var options: Dictionary = {
		"build_options": { "left": values, "right": values },
		"scan_filesystem": false,
		"write_manifest": true,
	}
	var direct: Dictionary = profile.create_pipeline().export_profile(profile, options)
	assert_true(GFVariantData.get_option_bool(direct, "success"))
	var query: Dictionary = helper.make_manifest(
		"",
		profile,
		options
	)
	assert_eq(
		GFVariantData.get_option_string(query, "options_digest"),
		_options_from_manifest(profile.output_path)
	)


func _parameter_digest(helper: GFConfigPipelineArtifactManifest, settings: Dictionary) -> String:
	return helper._settings_evidence(settings).hash_profile(
		[],
		helper._digest_limits()
	)


func test_parameter_graph_records_script_types_on_both_sides_and_keeps_shared_read_only_values() -> void:
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var by_column: Dictionary[GFConfigTableColumn, GFConfigTableColumn] = {}
	var by_schema: Dictionary[GFConfigTableSchema, GFConfigTableColumn] = {}
	var schema_values: Dictionary[GFConfigTableColumn, GFConfigTableSchema] = {}
	var first: String = _parameter_digest(
		helper,
		{
			"nested": [by_column],
		}
	)
	assert_false(first.is_empty())
	assert_ne(
		first,
		_parameter_digest(
			helper,
			{
				"nested": [by_schema],
			}
		)
	)
	assert_ne(
		first,
		_parameter_digest(
			helper,
			{
				"nested": [schema_values],
			}
		)
	)
	var rows: Array[GFConfigTableSchema] = []
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.build_options = {
		"left": rows,
		"right": [rows, by_schema],
	}
	var mutable: String = _parameter_digest(helper, profile.build_options)
	rows.make_read_only()
	var frozen: String = _parameter_digest(helper, profile.build_options)
	assert_false(frozen.is_empty())
	assert_ne(frozen, mutable)
	var other: Array[GFConfigTableSchema] = []
	other.make_read_only()
	assert_ne(
		frozen,
		_parameter_digest(
			helper,
			{
				"left": rows,
				"right": [other, by_schema],
			}
		)
	)
	var other_profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var overrides: Dictionary = {
		"build_options": profile.build_options,
		"save_options": profile.build_options,
		"access_options": profile.build_options,
	}
	for layered: Dictionary in [
		other_profile.make_build_options(overrides).options,
		other_profile.make_save_options(overrides).options,
		other_profile.make_access_options(overrides).options,
	]:
		assert_eq(
			frozen,
			_parameter_digest(helper, layered)
		)
		var layered_rows: Array = layered.left
		assert_not_same(layered_rows, rows)
	var composed: Dictionary = profile.make_build_options().options
	var copy: Dictionary = pipeline._copy_settings(composed)
	assert_false(copy.is_empty())
	if copy.is_empty():
		return
	var left: Array = copy.left
	var right: Array = copy.right
	var index: Dictionary = right[1]
	assert_true(left.is_same_typed(rows))
	assert_true(index.is_same_typed(by_schema))
	assert_true(left.is_read_only())
	var shared_rows: Array = right[0]
	assert_same(left, shared_rows)
	assert_not_same(left, rows)
	assert_eq(
		frozen,
		_parameter_digest(helper, copy)
	)
	var evidence: RefCounted = helper._settings_evidence(copy)
	var paths: PackedStringArray = evidence.call(&"get_backing_paths")
	assert_true(paths.has(GFConfigTableColumn.resource_path))
	assert_true(paths.has(GFConfigTableSchema.resource_path))


func test_parameter_snapshot_rejects_a_setter_changing_only_the_element_script() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var destination: String = profile.consumer_targets[0].output_path
	var options: Dictionary = { "scan_filesystem": false }
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	var previous: String = FileAccess.get_sha256(destination)
	var source: String = profile.sources[0].source_path
	var before: String = FileAccess.get_sha256(source)
	var rows: Array[GFConfigTableColumn] = []
	const RowSettings = preload("fixtures/retagging_row_settings.gd")
	var settings: RowSettings = RowSettings.new()
	settings.columns["rows"] = rows
	profile.build_options["selection"] = settings
	for dry_run: bool in [true, false]:
		options["dry_run"] = dry_run
		var rejected: Dictionary = pipeline.export_profile(profile, options)
		assert_false(GFVariantData.get_option_bool(rejected, "success"))
		assert_eq(
			str(rejected.error),
			"invalid_export_snapshot"
		)
		assert_eq(
			FileAccess.get_sha256(destination),
			previous
		)
		assert_eq(
			FileAccess.get_sha256(source),
			before
		)
		var original: Array = settings.columns.rows
		assert_same(original, rows)


func test_author_settings_preserve_order_inside_dictionary_and_array_keys() -> void:
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var english: Dictionary = { "en": 1, "fr": 2 }
	var french: Dictionary = { "fr": 2, "en": 1 }
	for wrapped: bool in [false, true]:
		var left: Dictionary = {}
		var right: Dictionary = {}
		if wrapped:
			left[[english]] = 1
			right[[french]] = 1
		else:
			left[english] = 1
			right[french] = 1
		var first: String = _parameter_digest(helper, left)
		var second: String = _parameter_digest(helper, right)
		assert_false(first.is_empty())
		assert_false(second.is_empty())
		assert_ne(first, second)
		assert_eq(
			first,
			_parameter_digest(
				helper,
				left.duplicate(true)
			)
		)
	var invalid: Dictionary = {}
	invalid[[Resource.new()]] = 1
	assert_true(_parameter_digest(helper, invalid).is_empty())


func test_reordering_setting_setter_rejects_snapshot_before_writes() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var path: String = profile.consumer_targets[0].output_path
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var settings: Dictionary = { "target": "client", "scan_filesystem": false }
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, settings),
			"success"
		)
	)
	var previous: String = FileAccess.get_sha256(path)
	var script_path: String = _write_text(
		profile.sources[0].source_path + ".gd",
		"extends Resource\n@export var priority: Dictionary = {}:\n\tset(value):\n\t\tpriority = value.duplicate()\n\t\tpriority.sort()\n"
	)
	var script: GDScript = load(script_path)
	var hint: Resource = script.new()
	var priority: Dictionary = hint.get("priority")
	priority["fr"] = 2
	priority["en"] = 1
	settings["build_options"] = { "language_setting": hint }
	for preview: bool in [true, false]:
		settings["dry_run"] = preview
		var result: Dictionary = pipeline.export_profile(profile, settings)
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_eq(
			GFVariantData.get_option_string(result, "error"),
			"invalid_export_snapshot"
		)
		assert_eq(
			priority.keys(),
			["fr", "en"]
		)
		assert_eq(
			FileAccess.get_sha256(path),
			previous
		)


func test_resource_build_settings_use_independent_target_limits() -> void:
	const Profile = preload("fixtures/resource_setting_profile.gd")
	const Reader = preload("fixtures/project_export_reader.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([Reader]).configure_stages(Reader.new())
	var setting: Gradient = Gradient.new()
	setting.set_color(0, Color.RED)
	for targets: Array in [
		["client", "server"],
		["server", "client"],
	]:
		for separate: bool in [false, true]:
			var profile: Profile = Profile.new()
			_setup_consumer_profile(
				profile,
				["client", "server"]
			)
			if separate:
				profile.server_setting = Gradient.new()
				profile.server_setting.set_color(0, Color.BLUE)
			for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
				target.output_path = _track_path(target.output_path.get_basename() + ".tres")
			for limit: int in [1550, 9999]:
				Reader.reads = 0
				var report: Dictionary = pipeline.export_profile(
					profile,
					{
						"targets": targets,
						"scan_filesystem": false,
						"build_options": { "project_setting": setting },
						"work_limits": { "max_work_units": limit },
					}
				)
				assert_eq(Reader.reads, 2)
				assert_true(
					GFVariantData.get_option_bool(report, "success"),
					str(report.get("error"))
				)
				for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
					assert_true(FileAccess.file_exists(target.output_path))
					var usage: Dictionary = report.targets[target.target_id].budget_report.usage
					assert_gt(
						GFVariantData.get_option_int(usage, "input_bytes"),
						0
					)


func test_resource_metadata_keeps_external_references_and_embeds_explicit_copies() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for extension: String in [".tres", ".res"]:
		var profile: GFConfigPipelineProfile = _resource_option_profile(extension)
		var path: String = _save_palette(Color.RED)
		var palette: Gradient = ResourceLoader.load(path)
		var snapshot: Gradient = palette.duplicate() as Gradient
		assert_true(snapshot.resource_path.is_empty())
		var metadata: Dictionary = { "live": palette, "snapshot": snapshot }
		var options: Dictionary = { "scan_filesystem": false }
		var manifest_path: String = ""
		if extension == ".tres":
			options["metadata"] = metadata
		else:
			profile.metadata = metadata
			options["write_manifest"] = true
			manifest_path = _track_path(profile.output_path + ".manifest.json")
		var report: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(report, "success"),
			str(report.get("error"))
		)
		if not GFVariantData.get_option_bool(report, "success"):
			continue
		if not manifest_path.is_empty():
			var loaded: Dictionary = GFConfigPipelineArtifactManifest.new().load_manifest(manifest_path)
			assert_true(
				GFVariantData.get_option_bool(loaded, "success"),
				str(loaded.get("error"))
			)
			var queried: Dictionary = GFConfigPipelineArtifactManifest.new().make_manifest(
				"",
				profile,
				options
			)
			assert_false(GFVariantData.get_option_string(queried, "options_digest").is_empty())
			var published: Dictionary = GFVariantData.get_option_dictionary(loaded, "manifest")
			assert_eq(
				GFVariantData.get_option_string(queried, "options_digest"),
				GFVariantData.get_option_string(published, "options_digest")
			)
		var _changed: String = _save_palette(Color.BLUE, path)
		snapshot.set_color(0, Color.GREEN)
		var database: GFConfigDatabaseResource = ResourceLoader.load(
			profile.output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		assert_not_null(database)
		if database == null:
			continue
		var live: Gradient = database.metadata.live
		var embedded: Gradient = database.metadata.snapshot
		assert_eq(live.resource_path, path)
		assert_eq(
			live.get_color(0),
			Color.BLUE
		)
		assert_true(embedded.is_built_in())
		assert_eq(
			embedded.get_color(0),
			Color.RED
		)
		assert_eq(
			palette.get_color(0),
			Color.RED
		)


func test_delivery_contract_rejects_invalid_layers_before_overriding_outputs() -> void:
	const Profile = preload("fixtures/parameter_job_profile.gd")
	var profile: Profile = Profile.new()
	_setup_consumer_profile(profile, [])
	profile.default_consumer_target = &""
	var _created: Error = DirAccess.make_dir_recursive_absolute(profile.generated_root)
	var filename: String = profile.sources[0].source_path.get_file() + ".json"
	profile.output_path = _write_text(
		profile.generated_root.path_join(filename),
		"previous"
	)
	var previous: String = FileAccess.get_sha256(profile.output_path)
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var typed: Dictionary[String, String] = { "locale": "en" }
	profile.save_options = { "overwrite_existing": false, "params": typed, }
	for layer: Variant in [
		17,
		{
			"params": { &"locale": "fr" },
		},
	]:
		var options: Dictionary = { "save_options": layer, "scan_filesystem": false, }
		var query: Dictionary = helper.make_manifest(
			"",
			profile,
			options
		)
		var scan: Dictionary = query.scan_report
		assert_false(GFVariantData.get_option_bool(scan, "success"))
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			_assert_resource_option_rejected(
				pipeline.export_profile(profile, options),
				profile.output_path,
				previous
			)
	# 合法业务数据可以与过去的错误字典逐项相同。
	profile.save_options = {
		"success": false,
		"error": "invalid_option_composition",
		"error_code": ERR_INVALID_PARAMETER,
	}
	profile.save_options.make_read_only()
	var published: Dictionary = pipeline.export_profile(profile)
	assert_true(
		GFVariantData.get_option_bool(published, "success"),
		str(published.get("error"))
	)
	assert_ne(
		FileAccess.get_sha256(profile.output_path),
		previous
	)


func test_delivery_contract_verifies_source_resources_before_first_batch_write() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var first: GFConfigPipelineProfile = _resource_option_profile(".json")
	var second: GFConfigPipelineProfile = _resource_option_profile(".res")
	var palette: Gradient = ResourceLoader.load(_save_palette(Color.RED))
	var source: GFConfigPipelineTableSource = second.sources[0]
	source.metadata = {
		"layers": [
			{ "palette": palette },
		],
	}
	var options: Dictionary = { "scan_filesystem": false }
	var published: Dictionary = pipeline.export_profile(second, options)
	assert_true(
		GFVariantData.get_option_bool(published, "success"),
		str(published.get("error"))
	)
	var previous: String = FileAccess.get_sha256(second.output_path)
	palette.set_color(0, Color.BLUE)
	var capture: Dictionary = helper.capture_inputs(second, options)
	var current: String = GFVariantData.get_option_string(capture, "digest")
	assert_false(current.is_empty())
	var query: Dictionary = helper.make_manifest(
		"",
		second,
		options
	)
	var scan: Dictionary = query.scan_report
	assert_false(GFVariantData.get_option_bool(scan, "success"))
	assert_true(GFVariantData.get_option_array(query, "output_entries").is_empty())
	for preview: bool in [true, false]:
		options["dry_run"] = preview
		var one: Dictionary = options.merged({ "expected_input_digest": current })
		_assert_resource_option_rejected(
			pipeline.export_profile(second, one),
			second.output_path,
			previous
		)
		var batch: Dictionary = pipeline.export_profiles(
			[first, second],
			options
		)
		_assert_resource_option_rejected(
			batch,
			second.output_path,
			previous
		)
		assert_false(FileAccess.file_exists(first.output_path))
	assert_eq(
		palette.get_color(0),
		Color.BLUE
	)
	palette.set_color(0, Color.RED)
	var recovered: Dictionary = pipeline.export_profiles(
		[first, second],
		options
	)
	assert_true(
		GFVariantData.get_option_bool(recovered, "success"),
		str(recovered.get("error"))
	)
	assert_true(FileAccess.file_exists(first.output_path))


func test_delivery_contract_checks_writer_inputs_with_fresh_receipts() -> void:
	const Profile = preload("fixtures/palette_profile.gd")
	var profile: Profile = Profile.new()
	_setup_consumer_profile(profile, [])
	profile.default_consumer_target = &""
	var basename: String = profile.sources[0].source_path.get_file()
	profile.output_path = _track_path(profile.generated_root.path_join(basename + ".palette"))
	var manifest_path: String = _track_path(profile.output_path + ".manifest.json")
	profile.save_options = { "output_format": &"palette" }
	var source: GFConfigPipelineTableSource = profile.sources[0]
	var palette: Gradient = ResourceLoader.load(_save_palette(Color.RED))
	source.metadata = { "palette": palette }
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var options: Dictionary = { "scan_filesystem": false, "write_manifest": true, }
	var first: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(first, "success"),
		str(first.get("error"))
	)
	var previous: String = FileAccess.get_sha256(profile.output_path)
	var previous_manifest: String = FileAccess.get_sha256(manifest_path)
	palette.set_color(0, Color.BLUE)
	var current: Dictionary = helper.capture_inputs(profile, options)
	options["expected_input_digest"] = current.digest
	assert_false(GFVariantData.get_option_string(current, "digest").is_empty())
	for preview: bool in [true, false]:
		options["dry_run"] = preview
		_assert_resource_option_rejected(
			pipeline.export_profile(profile, options),
			profile.output_path,
			previous
		)
		assert_eq(
			FileAccess.get_sha256(manifest_path),
			previous_manifest
		)
		assert_eq(
			_read_text(profile.output_path).strip_edges(),
			"ff0000"
		)
	assert_eq(
		ResourceSaver.save(palette, palette.resource_path),
		OK
	)
	var saved: Dictionary = helper.capture_inputs(profile, options)
	options["expected_input_digest"] = saved.digest
	var final: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(final, "success"),
		str(final.get("error"))
	)
	assert_eq(
		_read_text(profile.output_path).strip_edges(),
		"0000ff"
	)


func test_resource_metadata_rejects_unsaved_edits_before_replacing_a_database() -> void:
	var profile: GFConfigPipelineProfile = _resource_option_profile(".tres")
	var palette: Gradient = ResourceLoader.load(_save_palette(Color.RED))
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = {
		"scan_filesystem": false,
		"metadata": { "palette": palette },
	}
	var initial: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(initial, "success"),
		str(initial.get("error"))
	)
	var previous: String = FileAccess.get_sha256(profile.output_path)
	palette.set_color(0, Color.BLUE)
	for preview: bool in [true, false]:
		options["dry_run"] = preview
		_assert_resource_option_rejected(
			pipeline.export_profile(profile, options),
			profile.output_path,
			previous
		)
		assert_eq(
			palette.get_color(0),
			Color.BLUE
		)


func test_export_snapshot_rejects_unconstructable_or_lossy_resources_before_writing() -> void:
	const SETTING: String = """extends Resource
@export var tag: String
func _init(initial: String):
	tag = initial
"""
	const LOSSY: String = """extends Resource
var _tag: String
@export var tag: String:
	get:
		return _tag
	set(_value):
		pass
func _init(initial: String = ""):
	_tag = initial
"""
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for source: String in [
		SETTING,
		LOSSY,
		SETTING.replace("initial: String", 'initial: String = ""'),
	]:
		var script_path: String = _write_text(
			"user://gf-author/" + GFUuid.generate_v4() + ".gd",
			source
		)
		var setting: GDScript = ResourceLoader.load(script_path)
		var value: Resource = setting.new("server-beta")
		var supported: bool = source != SETTING and source != LOSSY
		for extension: String in [".res", ".tres"]:
			var profile: GFConfigPipelineProfile = _resource_option_profile(extension)
			var initial: Dictionary = pipeline.export_profile(
				profile,
				{
					"metadata": { "season": "previous" },
				}
			)
			assert_true(GFVariantData.get_option_bool(initial, "success"))
			var previous: String = FileAccess.get_sha256(profile.output_path)
			for mode: String in [
				"options",
				"batch",
				"profile",
			]:
				var options: Dictionary = { "scan_filesystem": false }
				var metadata: Dictionary = { "season": value }
				if supported:
					metadata["season"] = { "tag": value.get(&"tag") }
				if mode == "profile":
					profile.metadata = metadata
				else:
					options["metadata"] = metadata
				for preview: bool in [true, false]:
					options["dry_run"] = preview
					var result: Dictionary = pipeline.export_profiles(
						[profile],
						options
					) if mode == "batch" else pipeline.export_profile(profile, options)
					if not supported:
						_assert_resource_option_rejected(
							result,
							profile.output_path,
							previous
						)
						continue
					assert_true(
						GFVariantData.get_option_bool(result, "success"),
						str(result.get("error"))
					)
					if preview:
						assert_eq(
							FileAccess.get_sha256(profile.output_path),
							previous
						)
						continue
					var cold: GFConfigDatabaseResource = ResourceLoader.load(
						profile.output_path,
						"",
						ResourceLoader.CACHE_MODE_IGNORE_DEEP
					)
					var saved: Dictionary = cold.metadata.season
					assert_eq(
						GFVariantData.get_option_string(saved, "tag"),
						"server-beta"
					)
					previous = FileAccess.get_sha256(profile.output_path)
			assert_eq(
				str(value.get("tag")),
				"server-beta"
			)


func test_preview_snapshot_of_large_database_uses_the_work_budget_instead_of_the_declaration_limit() -> void:
	var profile: GFConfigPipelineProfile = _resource_option_profile(".json")
	var records: PackedStringArray = ["id,name"]
	for i: int in 22000:
		var _added: bool = records.append("%d,Apple" % (i + 1))
	var _table: String = _write_text(
		profile.sources[0].source_path,
		"\n".join(records) + "\n"
	)
	var _power: Variant = profile.sources[0].schema.columns.pop_back()
	var pipeline: GFConfigPipeline = _pipeline_with_empty_target_subclass()
	var result: Dictionary = pipeline.export_profile(
		profile,
		{
			"scan_filesystem": false,
			"work_limits": { "max_work_units": 20000000 },
			"save_options": { "max_nodes": 1000000 },
		}
	)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	if not FileAccess.file_exists(profile.output_path):
		fail_test("Missing large database")
		return
	var published: Dictionary = JSON.parse_string(_read_text(profile.output_path))
	var rows: Array = published.tables[0].records
	assert_eq(
		rows.size(),
		22000
	)
	assert_eq(
		str(rows.back().name),
		"Apple"
	)


func test_preview_snapshot_uses_exact_per_target_limit_in_either_order() -> void:
	const Profile = preload("fixtures/resource_setting_profile.gd")
	var profile: Profile = Profile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var pipeline: GFConfigPipeline = _pipeline_with_empty_target_subclass()
	for ids: Array in [
		["client", "server"],
		["server", "client"],
	]:
		profile.server_setting = null
		var options: Dictionary = {
			"targets": ids,
			"scan_filesystem": false,
			"dry_run": true,
			"work_limits": { "max_work_units": 100000 },
		}
		var preview: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(preview, "success"),
			str(preview.get("error"))
		)
		if not GFVariantData.get_option_bool(preview, "success"):
			continue
		var first: Dictionary = preview.targets[ids[0]].budget_report.usage
		var last: Dictionary = preview.targets[ids[1]].budget_report.usage
		assert_eq(
			GFVariantData.get_option_int(last, "work_units"),
			GFVariantData.get_option_int(first, "work_units")
		)
		assert_eq(
			GFVariantData.get_option_int(last, "input_bytes"),
			GFVariantData.get_option_int(first, "input_bytes")
		)
		var limit: int = last.work_units
		options.work_limits.max_work_units = limit
		var exact: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(exact, "success"),
			str(exact.get("error"))
		)
		options.work_limits.max_work_units = limit - 1
		var rejected: Dictionary = pipeline.export_profile(profile, options)
		assert_false(GFVariantData.get_option_bool(rejected, "success"))
		assert_eq(
			str(rejected.get("failed_target")),
			str(ids[0])
		)
		assert_string_contains(
			str(rejected.get("error")),
			"pipeline.preview_snapshot"
		)
		assert_string_contains(
			str(rejected.get("error")),
			"max_work_units=%d" % (limit - 1)
		)
		var budget: Dictionary = rejected.targets[ids[0]].budget_report
		assert_eq(
			str(budget.context),
			"pipeline.preview_snapshot"
		)
		assert_eq(
			str(budget.error_kind),
			"config_work_limit_exceeded"
		)
		options.work_limits.max_work_units = 100000
		profile.server_setting = Gradient.new()
		var separate: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(separate, "success"),
			str(separate.get("error"))
		)
	for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
		assert_false(FileAccess.file_exists(target.output_path))


func test_preview_snapshot_exhaustion_reports_the_limit_before_replacing_a_database() -> void:
	var profile: GFConfigPipelineProfile = _resource_option_profile(".json")
	var pipeline: GFConfigPipeline = _pipeline_with_empty_target_subclass()
	var limits: Dictionary = { "max_work_units": 100000, "max_value_bytes": 100000 }
	var options: Dictionary = {
		"scan_filesystem": false,
		"dry_run": false,
		"work_limits": limits,
	}
	var published: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(published, "success"),
		str(published.get("error"))
	)
	if not GFVariantData.get_option_bool(published, "success"):
		return
	var usage: Dictionary = published.build_result.budget_report.usage
	var previous: String = FileAccess.get_sha256(profile.output_path)
	var path: String = profile.sources[0].source_path
	var _edit: String = _write_text(
		path,
		_read_text(path).replace("Apple", "Mango")
	)
	for field: String in ["work_units", "value_bytes"]:
		var limit: int = GFVariantData.get_option_int(usage, field) - 1
		limits["max_" + field] = limit
		var rejected: Dictionary = pipeline.export_profile(profile, options)
		assert_false(GFVariantData.get_option_bool(rejected, "success"))
		assert_string_contains(
			str(rejected.get("error")),
			"pipeline.preview_snapshot"
		)
		assert_string_contains(
			str(rejected.get("error")),
			"max_%s=%d"
			% [field, limit]
		)
		assert_eq(
			FileAccess.get_sha256(profile.output_path),
			previous
		)
		limits["max_" + field] = GFVariantData.get_option_int(usage, field)
	var exact: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(exact, "success"),
		str(exact.get("error"))
	)
	assert_string_contains(
		_read_text(profile.output_path),
		"Mango"
	)


func _pipeline_with_empty_target_subclass() -> GFConfigPipeline:
	var path: String = _write_text(
		"user://gf-author/" + GFUuid.generate_v4() + ".gd",
		"extends GFConfigPipelineTargetStage\n"
	)
	var script: GDScript = ResourceLoader.load(path)
	var stage: GFConfigPipelineTargetStage = script.new()
	return GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		stage
	)


func test_export_snapshot_isolates_the_mutable_writer_preview_from_delivery() -> void:
	const Writer = preload("fixtures/resource_setting_writer.gd")
	Writer.Observer.reset_writer()
	var writer: Writer = Writer.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		writer
	)
	var profile: GFConfigPipelineProfile = _resource_option_profile(".txt")
	var _manifest: String = _track_path(profile.output_path + ".manifest.json")
	var palette: Gradient = Gradient.new()
	palette.set_color(0, Color.RED)
	palette.set_color(1, Color.BLUE)
	var options: Dictionary = {
		"write_manifest": true,
		"scan_filesystem": false,
		"save_options": {
			"output_format": &"palette",
			"project_setting": palette,
			"reverse": true,
		},
	}
	var result: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	assert_eq(
		Writer.Observer.colors,
		[Color.RED, Color.RED]
	)
	assert_eq(
		Writer.Observer.names,
		["Apple", "Apple"]
	)
	assert_eq(
		palette.get_color(0),
		Color.RED
	)
	assert_eq(
		_read_text(profile.output_path),
		"0000ff\n"
	)


func test_compiler_binding_preserves_iteration_order_and_accepts_defensive_copies() -> void:
	const COLUMNS: String = "var columns: Dictionary = {}\n"
	const COPY: String = """var columns: Dictionary = {}:
	set(value):
		columns = value.duplicate(true)
"""
	const SORT: String = """var preset: String = "":
	set(value):
		preset = value
		columns.sort()
"""
	const WRITER: String = """extends GFConfigPipelineTargetStage
const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")
%s
func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = super.get_stage_descriptor()
	descriptor["implementation_variant"] = "ordered"
	descriptor["configuration_key"] = preset + "/" + ",".join(columns.keys())
	return descriptor
func write_custom_format(db: GFConfigDatabaseResource, path: String, _format: StringName, options: Dictionary) -> Dictionary:
	var row: Dictionary = db.tables[0].records[0]
	var line: PackedStringArray = []
	for key: String in columns:
		line.append(str(row[key]))
	return Artifact.save_text(path, ",".join(line), options)
"""
	for declaration: String in [
		COPY + SORT,
		COLUMNS + SORT,
		SORT + COLUMNS,
	]:
		var profile: GFConfigPipelineProfile = _resource_option_profile(".txt")
		var path: String = _write_text(
			"user://gf-author/" + GFUuid.generate_v4() + ".gd",
			WRITER % declaration
		)
		var script: GDScript = ResourceLoader.load(path)
		var writer: GFConfigPipelineTargetStage = script.new()
		writer.set(&"preset", "client")
		writer.set(
			&"columns",
			{ "name": 1, "id": 1 }
		)
		var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
			null,
			null,
			null,
			writer
		)
		var _created: Error = DirAccess.make_dir_recursive_absolute(profile.generated_root)
		var _old: String = _write_text(profile.output_path, "previous")
		for preview: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				{
					"dry_run": preview,
					"scan_filesystem": false,
					"save_options": { "output_format": &"ordered" },
				}
			)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			assert_eq(
				_read_text(profile.output_path).strip_edges(),
				"previous" if preview else "Apple,1"
			)
			var columns: Dictionary = writer.get("columns")
			assert_eq(
				columns.keys(),
				["name", "id"]
			)


func test_compiler_binding_checks_shared_identity_types_and_caller_isolation_across_fields() -> void:
	const Fields = preload("res://addons/gf/tools/config_pipeline/gf_config_compiler_fields.gd")
	var shared: Dictionary[String, int] = { "name": 1, "id": 1 }
	var other: Dictionary[String, int] = shared.duplicate()
	var data: PackedInt32Array = [4, 2]
	var source: Dictionary = {
		"a": [shared, data],
		"b": shared,
		"c": other,
		"d": data,
	}
	var candidate: Dictionary = Fields.new().copy(source)
	assert_true(_is_parameter_copy(source, candidate))
	var independent: Dictionary = candidate.c
	candidate.c = candidate.b
	assert_false(_is_parameter_copy(source, candidate))
	candidate.c = GFVariantData.get_option_dictionary(candidate, "b").duplicate()
	assert_true(_is_parameter_copy(source, candidate))
	candidate.c = shared
	assert_false(_is_parameter_copy(source, candidate))
	candidate.c = { "name": 1, "id": 1 }
	assert_false(_is_parameter_copy(source, candidate))
	candidate.c = independent
	candidate.b = independent.duplicate()
	assert_false(_is_parameter_copy(source, candidate))
	candidate.b = candidate.a[0]
	candidate.d = data.duplicate()
	assert_false(_is_parameter_copy(source, candidate))
	candidate.d = candidate.a[1]
	independent.sort()
	assert_false(_is_parameter_copy(source, candidate))
	assert_eq(
		other.keys(),
		["name", "id"]
	)
	assert_false(
		_is_parameter_copy(
			[1],
			[1.0]
		)
	)
	assert_false(
		_is_parameter_copy(
			{ "id": 1 },
			{ &"id": 1 }
		)
	)
	var frozen: Array[String] = ["stable"]
	frozen.make_read_only()
	assert_true(
		_is_parameter_copy(
			frozen,
			Fields.new().copy(frozen)
		)
	)
	assert_false(
		_is_parameter_copy(
			frozen,
			frozen.duplicate()
		)
	)


func test_compiler_entry_restores_the_complete_configuration_before_observing_writes() -> void:
	const FIELDS: String = """var fields: String = "all"
var selected: Array[String] = ["id", "name"]
"""
	const PRESET: String = """var preset: String = "":
	set(value):
		preset = value
		fields = "all"
		selected.assign(["id", "name"])
"""
	const SOURCE: String = """extends GFConfigPipelineTargetStage
const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")
%s
func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = super.get_stage_descriptor()
	descriptor["implementation_variant"] = "preset"
	descriptor["configuration_key"] = preset + "/" + fields
	return descriptor
func write_custom_format(db: GFConfigDatabaseResource, path: String, _format: StringName, options: Dictionary) -> Dictionary:
	var row: Dictionary = db.tables[0].records[0]
	var content: String = str(row.id)
	if fields != "id" or selected.has("name"):
		content += "," + str(row.name)
	return Artifact.save_text(path, content, options)
"""
	for declaration: String in [FIELDS + PRESET, PRESET + FIELDS]:
		var profile: GFConfigPipelineProfile = _resource_option_profile(".txt")
		var path: String = _write_text(
			"user://gf-author/" + GFUuid.generate_v4() + ".gd",
			SOURCE % declaration
		)
		var script: GDScript = ResourceLoader.load(path)
		var writer: GFConfigPipelineTargetStage = script.new()
		writer.set(&"preset", "server")
		writer.set(&"fields", "id")
		var selected: Array[String] = ["id"]
		writer.set(&"selected", selected)
		var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
			null,
			null,
			null,
			writer
		)
		var options: Dictionary = {
			"scan_filesystem": false,
			"write_manifest": true,
			"save_options": { "output_format": &"fields" },
		}
		var _generated: Error = DirAccess.make_dir_recursive_absolute(profile.generated_root)
		var _old: String = _write_text(profile.output_path, "previous")
		var manifest: String = _track_path(profile.output_path + ".manifest.json")
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			var result: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			assert_eq(
				str(writer.get("fields")),
				"id"
			)
			assert_eq(
				str(writer.get("preset")),
				"server"
			)
			var retained: Array[String] = writer.get("selected")
			assert_same(retained, selected)
			assert_eq(
				selected,
				["id"]
			)
			assert_eq(
				_read_text(profile.output_path).strip_edges(),
				"previous" if preview else "1"
			)
			assert_eq(
				FileAccess.file_exists(manifest),
				not preview
			)
		assert_string_contains(
			_read_text(manifest),
			"server/id"
		)
		# 新编译的入口无法恢复选项时，禁止将默认值作为调用方的执行结果。
		var previous: String = FileAccess.get_sha256(profile.output_path)
		var digest: String = FileAccess.get_sha256(manifest)
		var incompatible: String = script.source_code.replace('var fields: String = "all"', 'var fields: String = "all":\n\tset(_value):\n\t\tfields = "all"')
		var _updated: String = _write_text(path, incompatible)
		script.source_code = incompatible
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			_assert_resource_option_rejected(
				pipeline.export_profile(profile, options),
				profile.output_path,
				previous
			)
			assert_eq(
				FileAccess.get_sha256(manifest),
				digest
			)
			assert_eq(
				str(writer.get("fields")),
				"id"
			)
			assert_eq(
				selected,
				["id"]
			)


func test_snapshot_keeps_external_subtrees_and_still_checks_embedded_content() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for extension: String in [".tres", ".res"]:
		var profile: GFConfigPipelineProfile = _resource_option_profile(extension)
		var path: String = _track_path("user://gf-author/" + GFUuid.generate_v4() + extension)
		var source: GradientTexture1D = GradientTexture1D.new()
		source.gradient = Gradient.new()
		source.gradient.set_color(0, Color.RED)
		assert_eq(
			ResourceSaver.save(source, path),
			OK
		)
		var texture: GradientTexture1D = ResourceLoader.load(path)
		var owned: Gradient = texture.gradient
		assert_true(owned.is_built_in())
		profile.metadata = { "texture": texture }
		var options: Dictionary = { "scan_filesystem": false }
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			var result: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			assert_same(texture.gradient, owned)
			assert_eq(
				FileAccess.file_exists(profile.output_path),
				not preview
			)
		var database: GFConfigDatabaseResource = ResourceLoader.load(
			profile.output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		assert_not_null(database)
		if database == null:
			continue
		var stored: GradientTexture1D = database.metadata.texture
		assert_ne(stored, texture)
		assert_eq(stored.resource_path, path)
		assert_true(stored.gradient.is_built_in())
		assert_eq(
			stored.gradient.get_color(0),
			Color.RED
		)
		var previous: String = FileAccess.get_sha256(profile.output_path)
		owned.set_color(0, Color.BLUE)
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			_assert_resource_option_rejected(
				pipeline.export_profile(profile, options),
				profile.output_path,
				previous
			)
			assert_eq(
				owned.get_color(0),
				Color.BLUE
			)


func test_compiler_entry_rejects_disk_drift_and_recompiles_even_when_text_was_assigned() -> void:
	const SOURCE: String = """extends GFConfigPipelineTargetStage
const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")
func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = super.get_stage_descriptor()
	descriptor["implementation_variant"] = "hot_writer"
	descriptor["configuration_key"] = ""
	return descriptor
func version() -> String:
	return "writer-v1"
func write_custom_format(_db: GFConfigDatabaseResource, path: String, _format: StringName, options: Dictionary) -> Dictionary:
	return Artifact.save_text(path, version(), options)
"""
	var profile: GFConfigPipelineProfile = _resource_option_profile(".txt")
	var _manifest: String = _track_path(profile.output_path + ".manifest.json")
	var path: String = _write_text(
		"user://gf-author/" + GFUuid.generate_v4() + ".gd",
		SOURCE
	)
	var cached: GDScript = ResourceLoader.load(path)
	var writer: GFConfigPipelineTargetStage = cached.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		writer
	)
	var options: Dictionary = {
		"write_manifest": true,
		"save_options": { "output_format": &"test" },
	}
	var _generated: Error = DirAccess.make_dir_recursive_absolute(profile.generated_root)
	var _old: String = _write_text(profile.output_path, "previous")
	var previous: String = FileAccess.get_sha256(profile.output_path)
	var updated: String = SOURCE.replace("writer-v1", "writer-v2")
	var _updated: String = _write_text(path, updated)
	for preview: bool in [true, false]:
		options["dry_run"] = preview
		_assert_resource_option_rejected(
			pipeline.export_profile(profile, options),
			profile.output_path,
			previous
		)
	cached.source_code = updated
	assert_eq(
		str(writer.call("version")),
		"writer-v1"
	)
	var result: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	assert_eq(
		_read_text(profile.output_path).strip_edges(),
		"writer-v2"
	)
	assert_eq(
		str(writer.call("version")),
		"writer-v1"
	)
	assert_same(
		ResourceLoader.get_cached_ref(path),
		cached
	)


func test_compiler_entry_recompiles_a_cached_external_parent_before_using_its_methods() -> void:
	const PARENT: String = """extends GFConfigPipelineTargetStage
const Artifact = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")
func write_custom_format(_db: GFConfigDatabaseResource, path: String, _format: StringName, options: Dictionary) -> Dictionary:
	return Artifact.save_text(path, "parent-v1", options)
"""
	var prefix: String = "user://gf-author/" + GFUuid.generate_v4()
	var parent_path: String = _write_text(
		prefix + ".gd",
		PARENT
	)
	var child_path: String = _write_text(
		prefix + "-child.gd",
		'extends "' + parent_path + '"\n'
	)
	var child: GDScript = ResourceLoader.load(child_path)
	var parent: Script = child.get_base_script()
	var writer: GFConfigPipelineTargetStage = child.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		writer
	)
	var profile: GFConfigPipelineProfile = _resource_option_profile(".txt")
	var options: Dictionary = {
		"save_options": { "output_format": &"test" },
	}
	var updated: String = PARENT.replace("parent-v1", "parent-v2")
	var _updated: String = _write_text(parent_path, updated)
	assert_false(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	assert_false(FileAccess.file_exists(profile.output_path))
	parent.source_code = updated
	var result: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	assert_eq(
		_read_text(profile.output_path).strip_edges(),
		"parent-v2"
	)


func test_compiler_entry_rejects_an_old_definition_replaced_by_a_same_name_alias() -> void:
	const SOURCE: String = """extends RefCounted
class Reader extends GFConfigPipelineReaderStage:

	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "%s"
		return descriptor
"""
	var prefix: String = "user://gf-author/" + GFUuid.generate_v4()
	var path: String = prefix + ".gd"
	var _definition: String = _write_text(
		path,
		SOURCE % path
	)
	var other: String = _write_text(
		prefix + "-other.gd",
		SOURCE % path
	)
	var host: GDScript = ResourceLoader.load(path)
	var entry: GDScript = host.get_script_constant_map()[&"Reader"]
	var reader: GFConfigPipelineReaderStage = entry.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([entry]).configure_stages(reader)
	var profile: GFConfigPipelineProfile = _resource_option_profile(".json")
	var initial: Dictionary = pipeline.export_profile(profile)
	assert_true(GFVariantData.get_option_bool(initial, "success"))
	var previous: String = FileAccess.get_sha256(profile.output_path)
	var alias: String = 'extends RefCounted\nconst Reader = preload("%s").Reader\n' % other
	var _updated: String = _write_text(path, alias)
	host.source_code = alias
	for preview: bool in [true, false]:
		_assert_resource_option_rejected(
			pipeline.export_profile(
				profile,
				{ "dry_run": preview }
			),
			profile.output_path,
			previous
		)


func test_compiler_entry_uses_actual_inner_classes_even_with_alias_text_in_comments() -> void:
	const SOURCE: String = """extends RefCounted
# const Reader = preload("res://unrelated.gd")
class Group:
	class Reader extends GFConfigPipelineReaderStage:

		func get_stage_descriptor() -> Dictionary:
			var descriptor: Dictionary = super.get_stage_descriptor()
			descriptor["implementation_path"] = "%s"
			return descriptor
"""
	var path: String = "user://gf-author/" + GFUuid.generate_v4() + ".gd"
	var _host: String = _write_text(
		path,
		SOURCE % path
	)
	var host: Script = ResourceLoader.load(path)
	var group: Script = host.get_script_constant_map()[&"Group"]
	var entry: GDScript = group.get_script_constant_map()[&"Reader"]
	var reader: GFConfigPipelineReaderStage = entry.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([entry]).configure_stages(reader)
	var profile: GFConfigPipelineProfile = _resource_option_profile(".json")
	for preview: bool in [true, false]:
		var result: Dictionary = pipeline.export_profile(
			profile,
			{ "dry_run": preview }
		)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		assert_eq(
			FileAccess.file_exists(profile.output_path),
			not preview
		)


func test_resource_writer_sees_the_dependency_and_rejects_changes_after_preview() -> void:
	const Writer = preload("fixtures/resource_setting_writer.gd")
	var profile: GFConfigPipelineProfile = _resource_option_profile(".txt")
	Writer.Observer.reset_writer()
	var writer: Writer = Writer.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		writer
	)
	var path: String = _save_palette(Color.RED)
	var options: Dictionary = {
		"scan_filesystem": false,
		"save_options": { "output_format": &"palette", "project_setting": ResourceLoader.load(path), },
	}
	var report: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(report, "success"),
		str(report.get("error"))
	)
	assert_eq(
		Writer.Observer.paths,
		[path, path]
	)
	assert_eq(
		_read_text(profile.output_path),
		"palette=" + path + "\n"
	)
	var previous: String = FileAccess.get_sha256(profile.output_path)
	for change_disk: bool in [true, false]:
		var next_path: String = _save_palette(Color.RED)
		var palette: Gradient = ResourceLoader.load(next_path)
		options.save_options.project_setting = palette
		Writer.Observer.paths.clear()
		writer.after_preview = func() -> void:
			if change_disk:
				# 仅字节变化，读取后属性仍然相同。
				var _changed: String = _write_text(
					next_path,
					_read_text(next_path) + "\n"
				)
			else:
				palette.set_color(0, Color.BLUE)
		_assert_resource_option_rejected(
			pipeline.export_profile(profile, options),
			profile.output_path,
			previous
		)
		assert_eq(
			Writer.Observer.paths,
			[next_path]
		)


func test_batch_preview_and_delivery_start_with_separate_work_budgets() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var options: Dictionary = { "target": "client", "scan_filesystem": false }
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var warmup: Dictionary = pipeline.export_profiles(
		[profile],
		options
	)
	assert_true(GFVariantData.get_option_bool(warmup, "success"))
	var before: String = FileAccess.get_sha256(profile.consumer_targets[0].output_path)
	options["work_limits"] = { "max_input_bytes": FileAccess.get_file_as_bytes(profile.sources[0].source_path).size() }
	var exact: Dictionary = pipeline.export_profiles(
		[profile],
		options
	)
	assert_true(
		GFVariantData.get_option_bool(exact, "success"),
		str(exact.get("error"))
	)
	options.work_limits.max_input_bytes -= 1
	var blocked: Dictionary = pipeline.export_profiles(
		[profile],
		options
	)
	assert_false(GFVariantData.get_option_bool(blocked, "success"))
	assert_eq(
		FileAccess.get_sha256(profile.consumer_targets[0].output_path),
		before
	)


func test_standalone_manifest_uses_the_published_database_and_access_paths() -> void:
	var manifests: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	for spelling: String in [
		"exact",
		"trim",
		"dot",
		"override",
		"slash",
	]:
		var profile: GFConfigPipelineProfile = _resource_option_profile(".json")
		var output: String = profile.output_path
		var access: String = _track_path(output.get_basename() + ".gd")
		profile.access_output_path = access
		profile.access_class_name = "OrderedItems"
		var options: Dictionary = { "scan_filesystem": false, "write_manifest": true }
		match spelling:
			"trim":
				profile.output_path = " " + output + " "
				profile.access_output_path = " " + access + " "
			"dot":
				profile.output_path = output.get_base_dir() + "/./" + output.get_file()
				profile.access_output_path = access.get_base_dir() + "/./" + access.get_file()
			"override":
				options["output_path"] = " " + output + " "
				options["access_output_path"] = " " + access + " "
			"slash":
				profile.output_path = output.replace("output/", "output\\")
				profile.access_output_path = access.replace("output/", "output\\")
		var result: Dictionary = GFConfigPipeline.new().export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		if not GFVariantData.get_option_bool(result, "success"):
			continue
		var loaded: Dictionary = manifests.load_manifest(_track_path(str(result.manifest_path)))
		var query: Dictionary = manifests.make_manifest(
			"",
			profile,
			options
		)
		var scan: Dictionary = query.scan_report
		assert_true(GFVariantData.get_option_bool(scan, "success"))
		assert_eq(
			str(query.output_entries[0].path),
			output
		)
		assert_eq(
			str(query.output_entries[1].path),
			access
		)
		for entry: Dictionary in query.output_entries:
			assert_true(GFVariantData.get_option_bool(entry, "exists"))
		for field: String in [
			"profile_digest",
			"compiler_digest",
			"input_digest",
			"options_digest",
			"output_digest",
		]:
			assert_eq(
				str(query[field]),
				str(loaded.manifest[field]),
				spelling + " " + field
			)


func test_declared_artifact_roles_protect_unselected_outputs_and_allow_independent_overrides() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		[
			"client",
			"server",
			"tools",
		]
	)
	var client: String = profile.consumer_targets[0].output_path
	var server: GFConfigPipelineConsumerTarget = profile.consumer_targets[1]
	var tools: String = profile.consumer_targets[2].output_path
	server.output_path = _track_path(client + ".manifest.json")
	server.access_output_path = _track_path(server.output_path + ".gd")
	server.access_class_name = "ServerItems"
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var initial: Dictionary = pipeline.export_profile(
		profile,
		{ "target": "server", "scan_filesystem": false }
	)
	assert_true(GFVariantData.get_option_bool(initial, "success"))
	var db_hash: String = FileAccess.get_sha256(server.output_path)
	var access_hash: String = FileAccess.get_sha256(server.access_output_path)
	assert_false(db_hash.is_empty())
	assert_false(access_hash.is_empty())
	for selection: Dictionary in [
		{ "target": "client", "manifest_path": server.output_path },
		{ "target": "client", "manifest_path": profile.generated_root.path_join(server.access_output_path.get_file().to_upper()) },
		{ "target": "client", "write_manifest": true },
		{
			"targets": ["client"],
			"manifest_path": server.output_path,
		},
		{
			"targets": ["tools", "client"],
			"write_manifest": true,
		},
		{ "target": "client", "output_path": tools },
	]:
		for preview: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				selection.merged({ "dry_run": preview, "scan_filesystem": false })
			)
			assert_false(
				GFVariantData.get_option_bool(result, "success"),
				str(selection)
			)
			assert_eq(
				FileAccess.get_sha256(server.output_path),
				db_hash
			)
			assert_eq(
				FileAccess.get_sha256(server.access_output_path),
				access_hash
			)
			assert_false(FileAccess.file_exists(client))
			assert_false(FileAccess.file_exists(tools))
	var alternate_path: String = _track_path(client + ".alternate.json")
	var separate: String = _track_path(alternate_path + ".manifest.json")
	for selection: Dictionary in [
		{ "target": "client" },
		{
			"target": "client",
			"output_path": alternate_path,
			"write_manifest": true,
		},
		{ "target": "client", "manifest_path": separate },
	]:
		var allowed: Dictionary = pipeline.export_profile(
			profile,
			selection.merged({ "scan_filesystem": false })
		)
		assert_true(
			GFVariantData.get_option_bool(allowed, "success"),
			str(allowed.get("error"))
		)
	assert_true(FileAccess.file_exists(client))
	assert_true(FileAccess.file_exists(separate))
	assert_eq(
		FileAccess.get_sha256(server.output_path),
		db_hash
	)
	assert_eq(
		FileAccess.get_sha256(server.access_output_path),
		access_hash
	)


func test_declared_artifact_roles_keep_plain_profile_paths_when_overridden() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(profile, [])
	profile.default_consumer_target = &""
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var prefix: String = profile.generated_root.path_join(GFUuid.generate_v4())
	profile.output_path = _track_path(prefix + ".json")
	profile.access_output_path = _track_path(prefix + ".gd")
	var initial: Dictionary = pipeline.export_profile(
		profile,
		{ "scan_filesystem": false }
	)
	assert_true(GFVariantData.get_option_bool(initial, "success"))
	var alternate_path: String = _track_path(prefix + "-new.json")
	for path: String in [profile.output_path, profile.access_output_path]:
		var previous: String = FileAccess.get_sha256(path)
		assert_false(previous.is_empty())
		for preview: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				{
					"output_path": alternate_path,
					"access_output_path": "",
					"manifest_path": path,
					"dry_run": preview,
					"scan_filesystem": false,
				}
			)
			assert_false(GFVariantData.get_option_bool(result, "success"))
			assert_eq(
				FileAccess.get_sha256(path),
				previous
			)
			assert_false(FileAccess.file_exists(alternate_path))


func test_declared_artifact_roles_retain_saved_targets_until_the_declaration_is_replaced() -> void:
	for external: bool in [false, true]:
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		_setup_consumer_profile(
			profile,
			["client", "server"]
		)
		var server: String = profile.consumer_targets[1].output_path
		var client: String = profile.consumer_targets[0].output_path
		var path: String = _track_path(profile.sources[0].source_path + ".tres")
		var target_path: String = _track_path(profile.sources[0].source_path + "-server.tres")
		if external:
			assert_eq(
				ResourceSaver.save(
					profile.consumer_targets[1],
					target_path
				),
				OK
			)
			profile.consumer_targets[1] = ResourceLoader.load(target_path)
		assert_eq(
			ResourceSaver.save(profile, path),
			OK
		)
		profile = ResourceLoader.load(path)
		var pipeline: GFConfigPipeline = profile.create_pipeline()
		var options: Dictionary = { "target": "server", "scan_filesystem": false }
		for _attempt: int in 2:
			assert_true(
				GFVariantData.get_option_bool(
					pipeline.export_profile(profile, options),
					"success"
				)
			)
		var previous: String = FileAccess.get_sha256(server)
		profile.consumer_targets[1].output_path = _track_path(server + ".new.json")
		options = {
			"target": "client",
			"manifest_path": server,
			"scan_filesystem": false,
		}
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			assert_false(
				GFVariantData.get_option_bool(
					pipeline.export_profile(profile, options),
					"success"
				)
			)
			assert_eq(
				FileAccess.get_sha256(server),
				previous
			)
			assert_false(FileAccess.file_exists(client))
		if external:
			assert_eq(
				ResourceSaver.save(
					profile.consumer_targets[1],
					target_path
				),
				OK
			)
		else:
			assert_eq(
				ResourceSaver.save(profile, path),
				OK
			)
		var replaced: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(replaced, "success"),
			str(replaced.get("error"))
		)
		assert_true(FileAccess.file_exists(client))


func test_stage_boundaries_referenced_job_reserves_files_without_stealing_its_own_batch_slot() -> void:
	const Project = preload("fixtures/stage_options_profile.gd")
	var profile: Project = Project.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var linked: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		linked,
		["client", "server"]
	)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var reserved: String = linked.consumer_targets[1].output_path
	var options: Dictionary = { "scan_filesystem": false, "target": "server" }
	var baseline: Dictionary = pipeline.export_profile(linked, options)
	assert_true(GFVariantData.get_option_bool(baseline, "success"))
	var old: String = FileAccess.get_sha256(reserved)
	var path: String = _track_path(linked.sources[0].source_path + ".tres")
	var task: String = _track_path(profile.sources[0].source_path + ".tres")
	for saved: bool in [false, true]:
		profile.link = linked
		if saved:
			assert_eq(
				ResourceSaver.save(linked, path),
				OK
			)
			profile.link = ResourceLoader.load(path)
			assert_eq(
				ResourceSaver.save(profile, task),
				OK
			)
			profile = ResourceLoader.load(task)
			linked = ResourceLoader.load(
				path,
				"",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			)
		var profiles: Array[GFConfigPipelineProfile] = [profile, linked]
		for _order: int in 2:
			var allowed: Dictionary = pipeline.export_profiles(
				profiles,
				{ "scan_filesystem": false }
			)
			assert_true(
				GFVariantData.get_option_bool(allowed, "success"),
				str(allowed.get("error"))
			)
			profiles.reverse()
		for role: String in ["output_path", "manifest_path"]:
			var overrides: Dictionary = { "scan_filesystem": false }
			overrides[role] = reserved
			var manifest: Dictionary = helper.make_manifest(
				"",
				profile,
				overrides
			)
			var scan: Dictionary = manifest.scan_report
			assert_false(GFVariantData.get_option_bool(scan, "success"))
			for preview: bool in [true, false]:
				overrides["dry_run"] = preview
				var denied: Dictionary = pipeline.export_profile(profile, overrides)
				assert_false(GFVariantData.get_option_bool(denied, "success"))
				assert_eq(
					FileAccess.get_sha256(reserved),
					old
				)
	# 去掉当前引用也不能撤销尚未替换的磁盘声明。
	profile.link = null
	var blocked: Dictionary = pipeline.export_profile(
		profile,
		{ "output_path": reserved, "scan_filesystem": false }
	)
	assert_false(GFVariantData.get_option_bool(blocked, "success"))
	assert_eq(
		FileAccess.get_sha256(reserved),
		old
	)


func test_template_role_omits_outputs_only_after_the_saved_job_is_replaced() -> void:
	const Project = preload("fixtures/stage_options_profile.gd")
	var profile: Project = Project.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var other: GFConfigPipelineProfile = _resource_option_profile(".json")
	var reserved: String = other.output_path
	var path: String = _track_path(other.sources[0].source_path + ".tres")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "scan_filesystem": false }
	var baseline: Dictionary = pipeline.export_profile(other, options)
	assert_true(GFVariantData.get_option_bool(baseline, "success"))
	var old: String = FileAccess.get_sha256(reserved)
	assert_eq(
		ResourceSaver.save(other, path),
		OK
	)
	profile.link = ResourceLoader.load(path)
	profile.link.template_only = true
	profile.consumer_targets[0].output_path = reserved
	var rejected: Dictionary = pipeline.export_profile(profile, options)
	assert_false(GFVariantData.get_option_bool(rejected, "success"))
	assert_eq(
		FileAccess.get_sha256(reserved),
		old
	)
	assert_eq(
		ResourceSaver.save(profile.link, path),
		OK
	)
	var template: GFConfigPipelineProfile = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	assert_true(template.template_only)
	profile.link = template
	var built: Dictionary = pipeline.build_profile(template)
	assert_true(GFVariantData.get_option_bool(built, "success"))
	var direct: Dictionary = pipeline.export_profile(template, options)
	assert_false(GFVariantData.get_option_bool(direct, "success"))
	var query: Dictionary = GFConfigPipelineArtifactManifest.new().make_manifest(
		"",
		template,
		options
	)
	var scan: Dictionary = query.scan_report
	assert_false(GFVariantData.get_option_bool(scan, "success"))
	var profiles: Array[GFConfigPipelineProfile] = [profile, template]
	var batch: Dictionary = pipeline.export_profiles(profiles, options)
	assert_false(GFVariantData.get_option_bool(batch, "success"))
	assert_eq(
		FileAccess.get_sha256(reserved),
		old
	)
	var allowed: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(allowed, "success"),
		str(allowed.get("error"))
	)
	assert_ne(
		FileAccess.get_sha256(reserved),
		old
	)
	template.input_roots = [profile.generated_root]
	var invalid: Dictionary = pipeline.export_profile(profile, options)
	assert_false(GFVariantData.get_option_bool(invalid, "success"))
	var settings: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	settings.template_only = true
	settings.output_path = reserved
	profile.link = settings
	var reused: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(reused, "success"),
		str(reused.get("error"))
	)


func test_declared_artifact_roles_span_profiles_before_the_first_write() -> void:
	var first: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var second: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		first,
		["client"]
	)
	_setup_consumer_profile(
		second,
		["client", "server"]
	)
	var client: String = first.consumer_targets[0].output_path
	var other: String = second.consumer_targets[0].output_path
	var reserved: String = _track_path(client + ".manifest.json")
	second.consumer_targets[1].output_path = reserved
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profiles: Array[GFConfigPipelineProfile] = [first, second]
	for _order: int in 2:
		for preview: bool in [true, false]:
			var result: Dictionary = pipeline.export_profiles(
				profiles,
				{
					"target": "client",
					"write_manifest": true,
					"dry_run": preview,
				}
			)
			assert_false(GFVariantData.get_option_bool(result, "success"))
			assert_false(FileAccess.file_exists(client))
			assert_false(FileAccess.file_exists(other))
			assert_false(FileAccess.file_exists(reserved))
		profiles.reverse()
	var allowed: Dictionary = pipeline.export_profiles(
		profiles,
		{ "target": "client", "scan_filesystem": false }
	)
	assert_true(GFVariantData.get_option_bool(allowed, "success"))
	assert_false(FileAccess.file_exists(reserved))


func test_job_execution_selects_fields_once_without_host_or_diagnostic_overrides() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	const Profile = preload("fixtures/projection_job_profile.gd")
	var profile: Profile = Profile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var path: String = _track_path(profile.sources[0].source_path + ".tres")
	profile.trace_path = _track_path(path + ".calls")
	var client: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	client.output_path = _track_path(client.output_path.get_basename() + ".res")
	var _manifest: String = _track_path(client.output_path + ".manifest.json")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var expected: String = ""
	for selector: String in ["--target", "--targets"]:
		var args: PackedStringArray = [
			"--profile",
			path,
			"--operation",
			"export",
			selector,
			"client",
			"--write-manifest",
		]
		for background: bool in [false, true]:
			var _trace: String = _write_text(profile.trace_path, "")
			var result: Dictionary = {}
			var pid: int = OS.get_process_id()
			if background:
				var job: Job = Job.new()
				assert_true(job.start(args))
				var deadline: int = Time.get_ticks_msec() + 60000
				while result.is_empty() and Time.get_ticks_msec() < deadline:
					await get_tree().process_frame
					result = job.poll()
				pid = job.pid
			else:
				result = GFConfigPipelineCommand.new().run(args)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			assert_eq(
				_read_text(profile.trace_path).split("\n", false),
				PackedStringArray([str(pid)])
			)
			var database: GFConfigDatabaseResource = ResourceLoader.load(
				client.output_path,
				"",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			)
			assert_not_null(database)
			if database != null:
				var record: Dictionary = database.tables[0].records[0]
				assert_eq(
					record,
					{ "id": 1 }
				)
			var digest: String = _options_from_manifest(client.output_path)
			if expected.is_empty():
				expected = digest
			assert_eq(digest, expected)


func test_job_rejects_manifest_from_a_different_plan_before_installing() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var path: String = _track_path(profile.sources[0].source_path + ".tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	assert_eq(
		DirAccess.make_dir_recursive_absolute(profile.generated_root),
		OK
	)
	var output: String = _write_text(
		profile.consumer_targets[0].output_path,
		"previous"
	)
	var manifest: String = _track_path(output + ".manifest.json")
	var job: Job = Job.new()
	assert_true(
		job.start(
			[
				"--profile",
				path,
				"--operation",
				"export",
				"--target",
				"client",
				"--write-manifest",
			]
		)
	)
	var deadline: int = Time.get_ticks_msec() + 60000
	while OS.is_process_running(job.pid) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_false(OS.is_process_running(job.pid))
	var terminal: String = job.directory.path_join("result.json")
	var raw: String = _read_text(terminal)
	var result: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(raw))
	var prepared: Array = GFVariantData.get_option_array(result, "prepared_targets")
	assert_eq(
		prepared.size(),
		1
	)
	if prepared.size() == 1:
		var group: Dictionary = prepared[0]
		var digest: String = GFVariantData.get_option_string(group, "options_digest")
		assert_eq(
			digest.length(),
			64
		)
		# 只替换交接摘要，保留原始 JSON 的整数类型和暂存文件字节。
		var file: FileAccess = FileAccess.open(terminal, FileAccess.WRITE)
		assert_true(
			file.store_string(
				raw.replace(
					digest,
					"different selection".sha256_text()
				)
			)
		)
		file.close()
	var report: Dictionary = job.poll()
	assert_false(GFVariantData.get_option_bool(report, "success"))
	assert_eq(
		GFVariantData.get_option_string(report, "error"),
		"invalid_staged_plan"
	)
	assert_eq(
		_read_text(output),
		"previous"
	)
	assert_false(FileAccess.file_exists(manifest))


func test_declared_artifact_roles_protect_unselected_database_in_background_exports() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var client: String = profile.consumer_targets[0].output_path
	var server: String = profile.consumer_targets[1].output_path
	var path: String = _track_path(profile.sources[0].source_path + ".tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var initial: Dictionary = profile.create_pipeline().export_profile(
		profile,
		{ "target": "server", "scan_filesystem": false }
	)
	assert_true(GFVariantData.get_option_bool(initial, "success"))
	var before: String = FileAccess.get_sha256(server)
	var separate: String = _track_path(client + ".manifest.json")
	for manifest: String in [server, separate]:
		var job: Job = Job.new()
		assert_true(
			job.start(
				[
					"--profile",
					path,
					"--operation",
					"export",
					"--target",
					"client",
					"--manifest",
					manifest,
				]
			)
		)
		var result: Dictionary = job.poll()
		var deadline: int = Time.get_ticks_msec() + 60000
		while result.is_empty() and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
			result = job.poll()
		assert_false(result.is_empty())
		assert_eq(
			GFVariantData.get_option_bool(result, "success"),
			manifest == separate
		)
		assert_eq(
			FileAccess.file_exists(client),
			manifest == separate
		)
		assert_eq(
			FileAccess.file_exists(separate),
			manifest == separate
		)
		assert_eq(
			FileAccess.get_sha256(server),
			before
		)


func test_export_admission_protects_all_active_templates_for_an_injected_pipeline() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var data: String = profile.consumer_targets[0].output_path
	var code: GFConfigPipelineConsumerTarget = profile.consumer_targets[1]
	code.access_output_path = _track_path(code.output_path + ".gd")
	code.access_class_name = "ServerAccess"
	assert_eq(
		DirAccess.make_dir_recursive_absolute(profile.generated_root),
		OK
	)
	var _template: String = _write_text(data, "authored")
	var before: String = FileAccess.get_sha256(data)
	var custom: BatchProfile = BatchProfile.new()
	custom.template_path = data
	var pipeline: GFConfigPipeline = custom.create_pipeline()
	for _order: int in 2:
		for preview: bool in [true, false]:
			for selection: Dictionary in [
				{},
				{ "target": "server" },
			]:
				var options: Dictionary = selection.merged({ "dry_run": preview, "scan_filesystem": false })
				var result: Dictionary = pipeline.export_profile(profile, options)
				assert_false(GFVariantData.get_option_bool(result, "success"))
				assert_string_contains(
					GFVariantData.get_option_string(result, "error"),
					"compiler_dependency_in_generated_root"
				)
				assert_eq(
					FileAccess.get_sha256(data),
					before
				)
				assert_false(FileAccess.file_exists(code.output_path))
				assert_false(FileAccess.file_exists(code.access_output_path))
		profile.consumer_targets.reverse()
	# 没有启用此生成器的任务不占用模板。启用时，模板可位于独立的只读目录。
	var inactive: Dictionary = pipeline.export_profile(
		profile,
		{ "target": "client", "dry_run": true }
	)
	assert_true(GFVariantData.get_option_bool(inactive, "success"))
	custom.template_path = _write_text(
		profile.sources[0].source_path + ".template",
		"authored"
	)
	var accepted: Dictionary = custom.create_pipeline().export_profile(
		profile,
		{ "scan_filesystem": false }
	)
	assert_true(GFVariantData.get_option_bool(accepted, "success"))
	assert_eq(
		FileAccess.get_sha256(custom.template_path),
		before
	)
	assert_true(FileAccess.file_exists(code.access_output_path))


func test_export_admission_checks_all_worker_dependencies_before_installing_any_target() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var profile: BatchProfile = BatchProfile.new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	var data: String = profile.consumer_targets[0].output_path
	var code: GFConfigPipelineConsumerTarget = profile.consumer_targets[1]
	code.access_class_name = "WorkerAccess"
	code.access_output_path = _track_path(code.output_path + ".gd")
	var path: String = _track_path("user://" + data.get_file() + ".profile.tres")
	assert_eq(
		DirAccess.make_dir_recursive_absolute(profile.generated_root),
		OK
	)
	var _template: String = _write_text(data, "authored")
	var before: String = FileAccess.get_sha256(data)
	var safe: String = _write_text(
		profile.sources[0].source_path + ".template",
		"separate"
	)
	for conflict_in_worker: bool in [true, false]:
		profile.template_path = data if conflict_in_worker else safe
		profile.extra_path = safe + ".optional"
		assert_eq(
			ResourceSaver.save(profile, path),
			OK
		)
		var job: Job = Job.new()
		assert_true(
			job.start(
				[
					"--profile",
					path,
					"--operation",
					"export",
					"--targets",
					"client,server",
				]
			)
		)
		var terminal: String = job.directory.path_join("result.json")
		var deadline: int = Time.get_ticks_msec() + 60000
		while OS.is_process_running(job.pid) and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		assert_true(FileAccess.file_exists(terminal))
		if not conflict_in_worker and FileAccess.file_exists(terminal):
			# 模拟旧进程返回一份摘要正确但依赖位于生成目录的交付凭据。
			var parsed: Dictionary = GFJsonDocumentReader.read_file(
				terminal,
				GFJsonDocumentReader.Root.OBJECT,
				{ "exact_integers": true }
			)
			var receipt: Dictionary = GFVariantData.get_option_dictionary(parsed, "data")
			var groups: Array = receipt.prepared_targets
			assert_eq(
				groups.size(),
				2
			)
			if groups.size() == 2:
				var last: Dictionary = groups.back()
				var dependencies: Dictionary = last.compiler_files
				dependencies[data] = before
				var file: FileAccess = FileAccess.open(terminal, FileAccess.WRITE)
				var _written: bool = file.store_string(JSON.stringify(receipt))
				file.close()
		var result: Dictionary = job.poll()
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_string_contains(
			GFVariantData.get_option_string(result, "error"),
			"compiler_dependency_in_generated_root"
		)
		assert_eq(
			FileAccess.get_sha256(data),
			before
		)
		assert_false(FileAccess.file_exists(code.output_path))
		assert_false(FileAccess.file_exists(code.access_output_path))


func test_export_admission_protects_missing_inputs_without_claiming_a_complete_identity() -> void:
	var profile: BatchProfile = BatchProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	target.access_output_path = _track_path(target.output_path + ".gd")
	target.access_class_name = "OptionalInputAccess"
	var base: String = profile.sources[0].source_path
	profile.template_path = _write_text(
		base + ".template",
		"original"
	)
	var missing: String = _track_path(base + ".optional")
	profile.extra_path = missing
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var options: Dictionary = { "target": "client", "scan_filesystem": false }
	var plan: Dictionary = pipeline.resolve_export_consumer(profile, options)
	var helper: GFConfigPipelineArtifactManifest = plan.compiler
	var scan: Dictionary = helper._pin_compiler(
		pipeline,
		profile,
		options
	)
	assert_true(GFVariantData.get_option_bool(scan, "success"))
	assert_eq(
		GFVariantData.get_option_string(helper._compiled_files, missing),
		"missing"
	)
	assert_eq(
		GFVariantData.get_option_string(helper._compiled_files, profile.template_path),
		FileAccess.get_sha256(profile.template_path)
	)
	var witnessed: bool = false
	for stage: Dictionary in helper._compiled_fingerprint.stage_entries:
		if stage.id == "config_access_generator":
			witnessed = true
			assert_false(
				GFVariantData.get_option_bool(
					stage,
					"source_declared",
					true
				)
			)
	assert_true(witnessed)
	assert_true(helper._files_match(helper._compiled_files, options))
	var _now_present: String = _write_text(missing, "appeared")
	assert_false(helper._files_match(helper._compiled_files, options))
	assert_false(
		helper._compiler_matches(
			pipeline,
			profile,
			options
		)
	)
	for preview: bool in [true, false]:
		options["dry_run"] = preview
		for required: bool in [false, true]:
			profile.template_path = _write_text(
				base + ".template",
				"original"
			) if not required else base + ".required"
			profile.extra_path = target.output_path if not required else missing
			var rejected: Dictionary = profile.create_pipeline().export_profile(profile, options)
			assert_false(GFVariantData.get_option_bool(rejected, "success"))
			assert_false(FileAccess.file_exists(target.output_path))
			assert_false(FileAccess.file_exists(target.access_output_path))
	profile.template_path = base + ".template"
	profile.extra_path = base + ".absent"
	var delivered: Dictionary = profile.create_pipeline().export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(delivered, "success"),
		str(delivered.get("error"))
	)
	assert_string_contains(
		_read_text(target.access_output_path),
		"original"
	)


func test_export_admission_preflights_default_transaction_names_before_the_batch() -> void:
	var tasks: Array[GFConfigPipelineProfile] = []
	for suffix: String in ["client", "服务端"]:
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		_setup_consumer_profile(
			profile,
			["client"]
		)
		profile.consumer_targets[0].output_path = _track_path(profile.consumer_targets[0].output_path + suffix + ".json")
		tasks.append(profile)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for preview: bool in [true, false]:
		var result: Dictionary = pipeline.export_profiles(
			tasks,
			{ "dry_run": preview, "scan_filesystem": false }
		)
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_string_contains(
			GFVariantData.get_option_string(result, "error"),
			"non-portable"
		)
		for task: GFConfigPipelineProfile in tasks:
			assert_false(FileAccess.file_exists(task.consumer_targets[0].output_path))
	var custom: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		null,
		ProjectPathCommit.new()
	)
	var accepted: Dictionary = custom.export_profile(
		tasks[1],
		{ "dry_run": true }
	)
	assert_true(
		GFVariantData.get_option_bool(accepted, "success"),
		str(accepted.get("error"))
	)


func test_cross_profile_export_protects_all_active_compiler_dependencies_before_writing() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var producer: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		producer,
		["client"]
	)
	var other: BatchProfile = BatchProfile.new()
	_setup_consumer_profile(
		other,
		["server"]
	)
	var template: String = producer.consumer_targets[0].output_path
	assert_eq(
		DirAccess.make_dir_recursive_absolute(producer.generated_root),
		OK
	)
	var _authored: String = _write_text(template, "authored")
	other.template_path = template
	other.extra_path = other.sources[0].source_path + ".optional"
	other.generated_root = "user://gf-batch-code"
	var target: GFConfigPipelineConsumerTarget = other.consumer_targets[0]
	target.output_path = _track_path(other.generated_root.path_join(template.get_file()))
	target.access_output_path = _track_path(target.output_path + ".gd")
	target.access_class_name = "DependentAccess"
	var tasks: Array[GFConfigPipelineProfile] = [producer, other]
	for _order: int in 2:
		for preview: bool in [true, false]:
			var result: Dictionary = pipeline.export_profiles(
				tasks,
				{ "scan_filesystem": false, "dry_run": preview }
			)
			assert_false(GFVariantData.get_option_bool(result, "success"))
			assert_string_contains(
				GFVariantData.get_option_string(result, "error"),
				"compiler_dependency_in_generated_root"
			)
			assert_eq(
				FileAccess.get_file_as_string(template),
				"authored"
			)
			assert_false(FileAccess.file_exists(target.output_path))
			assert_false(FileAccess.file_exists(target.access_output_path))
		tasks.reverse()
	# 未启用访问器时，生成器的模板不参与本次编译。
	target.access_output_path = ""
	var dry: Dictionary = pipeline.export_profiles(
		tasks,
		{ "scan_filesystem": false, "dry_run": true }
	)
	assert_true(GFVariantData.get_option_bool(dry, "success"))
	assert_eq(
		FileAccess.get_file_as_string(template),
		"authored"
	)


func test_cross_profile_export_rejects_duplicate_symbols_but_allows_anonymous_access() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profiles: Array[GFConfigPipelineProfile] = []
	for id: String in ["client", "server"]:
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		_setup_consumer_profile(
			profile,
			[id]
		)
		var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
		target.access_output_path = _track_path(target.output_path + ".gd")
		target.access_class_name = "SharedAccess"
		profiles.append(profile)
	for preview: bool in [true, false]:
		var result: Dictionary = pipeline.export_profiles(
			profiles,
			{ "scan_filesystem": false, "dry_run": preview }
		)
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_string_contains(
			GFVariantData.get_option_string(result, "error"),
			"duplicate_access_class_name"
		)
		for profile: GFConfigPipelineProfile in profiles:
			assert_false(FileAccess.file_exists(profile.consumer_targets[0].output_path))
			assert_false(FileAccess.file_exists(profile.consumer_targets[0].access_output_path))
	var anonymous: BatchProfile = BatchProfile.new()
	_setup_consumer_profile(
		anonymous,
		["client"]
	)
	anonymous.consumer_targets[0].access_output_path = _track_path(anonymous.consumer_targets[0].output_path + ".js")
	anonymous.consumer_targets[0].access_class_name = "SharedAccess"
	profiles[0] = anonymous
	var accepted: Dictionary = pipeline.export_profiles(
		profiles,
		{ "scan_filesystem": false, "dry_run": true }
	)
	assert_true(GFVariantData.get_option_bool(accepted, "success"))


func test_cross_profile_export_forbids_reusing_another_tasks_approved_destination() -> void:
	var first: BatchProfile = BatchProfile.new()
	var second: BatchProfile = BatchProfile.new()
	for profile: BatchProfile in [first, second]:
		_setup_consumer_profile(
			profile,
			["client"]
		)
	var before: String = first.consumer_targets[0].output_path
	var other: String = second.consumer_targets[0].output_path
	first.redirect_on_write = other
	var result: Dictionary = GFConfigPipeline.new().export_profiles(
		[first, second],
		{ "scan_filesystem": false }
	)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_string_contains(
		GFVariantData.get_option_string(result, "error"),
		"duplicate_export_destination"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "failed_index"),
		0
	)
	assert_false(FileAccess.file_exists(before))
	assert_false(FileAccess.file_exists(other))


func test_cross_profile_export_preserves_individual_validation_and_factory_identity() -> void:
	var client: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		client,
		["client"]
	)
	var server: GFConfigPipelineProfile = preload("fixtures/target_warning_profile.gd").new()
	server.set("reject_server", true)
	_setup_consumer_profile(
		server,
		["server"]
	)
	var tasks: Array[GFConfigPipelineProfile] = [client, server]
	for preview: bool in [true, false]:
		var rejected: Dictionary = client.create_pipeline().export_profiles(
			tasks,
			{ "scan_filesystem": false, "dry_run": preview }
		)
		assert_false(GFVariantData.get_option_bool(rejected, "success"))
		assert_eq(
			GFVariantData.get_option_int(rejected, "failed_index"),
			1
		)
		assert_eq(
			GFVariantData.get_option_string(rejected, "error"),
			"name_budget_exceeded"
		)
		assert_false(FileAccess.file_exists(client.consumer_targets[0].output_path))
		assert_false(FileAccess.file_exists(server.consumer_targets[0].output_path))
	var project: BatchProfile = BatchProfile.new()
	_setup_consumer_profile(
		project,
		["server"]
	)
	tasks[1] = project
	var client_target: GFConfigPipelineConsumerTarget = client.consumer_targets[0]
	client_target.access_class_name = "ClientAccess"
	client_target.access_output_path = _track_path(client_target.output_path + ".gd")
	var module: GFConfigPipelineConsumerTarget = project.consumer_targets[0]
	module.access_class_name = "ServerAccess"
	module.access_output_path = _track_path(module.output_path + ".js")
	var result: Dictionary = client.create_pipeline().export_profiles(
		tasks,
		{ "scan_filesystem": false }
	)
	assert_true(GFVariantData.get_option_bool(result, "success"))
	assert_eq(project.factory_calls, 1)
	assert_string_contains(
		FileAccess.get_file_as_string(client_target.access_output_path),
		"extends RefCounted"
	)
	assert_string_contains(
		FileAccess.get_file_as_string(module.access_output_path),
		"export const tables"
	)


func test_batch_scopes_independent_author_and_consumer_issues_by_target() -> void:
	var profile: GFConfigPipelineProfile = preload("fixtures/target_warning_profile.gd").new()
	_setup_consumer_profile(
		profile,
		["client", "server"]
	)
	for scenario: String in [
		"client",
		"both",
		"reject_server",
	]:
		profile.set(
			"reject_server",
			scenario == "reject_server"
		)
		var ids: Array = ["client"] if scenario == "client" else ["client", "server"]
		var result: Dictionary = profile.create_pipeline().export_profile(
			profile,
			{ "targets": ids }
		)
		assert_eq(
			GFVariantData.get_option_bool(result, "success"),
			scenario != "reject_server"
		)
		var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
		var errors: int = 1 if scenario == "reject_server" else 0
		assert_eq(
			GFVariantData.get_option_int(report, "error_count"),
			errors
		)
		assert_eq(
			GFVariantData.get_option_int(report, "warning_count"),
			ids.size() * 2 - errors
		)
		var scopes: Array[String] = []
		for issue: Dictionary in GFVariantData.get_option_array(report, "issues"):
			scopes.append(
				GFVariantData.get_option_string(
					issue,
					"target_id",
					"shared"
				) + "/" + GFVariantData.get_option_string(issue, "kind") + "/" + GFVariantData.get_option_string(issue, "severity")
			)
		var expected: Array[String] = ["client/author_name/warning", "client/consumer_name/warning"]
		if ids.size() == 2:
			expected.append("server/author_name/warning")
			expected.append("server/consumer_name/" + ("error" if errors > 0 else "warning"))
		assert_eq(scopes, expected)


func test_cli_target_and_targets_expose_the_same_projected_warnings() -> void:
	var profile: GFConfigPipelineProfile = preload("fixtures/target_warning_profile.gd").new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var path: String = _track_path("user://" + profile.consumer_targets[0].output_path.get_file() + ".profile.tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	for selector: String in ["--target", "--targets"]:
		var output: Array = []
		var code: int = OS.execute(
			OS.get_executable_path(),
			[
				"--headless",
				"--path",
				ProjectSettings.globalize_path("res://"),
				"-s",
				"res://addons/gf/tools/config_pipeline/gf_config_pipeline_cli.gd",
				"--",
				"--profile",
				path,
				selector,
				"client",
				"--json",
				"--compact",
			],
			output,
			true
		)
		var transcript: String = "\n".join(PackedStringArray(output))
		assert_eq(
			code,
			0,
			transcript.right(1500)
		)
		var report: Dictionary = {}
		for line: String in transcript.split("\n", false):
			if line.begins_with("{"):
				var command: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(line))
				report = GFVariantData.get_option_dictionary(
					GFVariantData.get_option_dictionary(command, "runner_result"),
					"report"
				)
		assert_eq(
			GFVariantData.get_option_int(report, "warning_count"),
			2,
			selector
		)
		var issues: Array = GFVariantData.get_option_array(report, "issues")
		assert_eq(
			issues.size(),
			2
		)
		if issues.size() == 2:
			assert_eq(
				GFVariantData.get_option_string(
					GFVariantData.as_dictionary(issues[1]),
					"target_id"
				),
				"client"
			)
		assert_true(FileAccess.file_exists(profile.consumer_targets[0].output_path))


# --- 私有/辅助方法 ---

func test_export_rejects_deleted_resource_while_godot_still_holds_it() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var asset: String = _track_path("res://gf-plan-asset-" + GFUuid.generate_v4() + ".tres")
	assert_eq(
		ResourceSaver.save(
			Resource.new(),
			asset
		),
		OK
	)
	var held: Resource = ResourceLoader.load(asset)
	assert_not_null(held)
	var relative: String = asset.trim_prefix("res://")
	var aliases: PackedStringArray = [
		asset,
		ProjectSettings.globalize_path(asset),
		relative,
		"./" + relative,
	]
	var rule: GFConfigResourcePathValidationRule = GFConfigResourcePathValidationRule.new()
	rule.require_resource_prefix = false
	var source: GFConfigPipelineTableSource = profile.sources[0]
	source.schema.columns[1].validation_rules = [rule]
	# 由工程提供的虚拟资源也通过原始路径解析，无须磁盘文件。
	var virtual_path: String = "catalog://items/" + relative
	var virtual_item: Resource = Resource.new()
	virtual_item.take_over_path(virtual_path)
	var rows: PackedStringArray = ["id,name,power", "99,%s,1" % virtual_path]
	for index: int in aliases.size():
		var _added: bool = rows.append(
			"%d,%s,1"
			% [index + 1, aliases[index]]
		)
	var _csv: String = _write_text(
		source.source_path,
		"\n".join(rows) + "\n"
	)
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var exported: Dictionary = pipeline.export_profile(
		profile,
		{ "target": "client" }
	)
	assert_true(GFVariantData.get_option_bool(exported, "success"))
	var output: String = profile.consumer_targets[0].output_path
	var healthy: String = FileAccess.get_sha256(output)
	var content: String = _read_text(output)
	assert_string_contains(
		content,
		JSON.stringify(virtual_path)
	)
	for alias: String in aliases:
		assert_string_contains(
			content,
			JSON.stringify(alias)
		)
	var saved: String = _track_path(source.source_path + ".profile.tres")
	var cold_output: String = _track_path("user://gf-output/" + source.source_path.get_file() + ".cold.json")
	profile.consumer_targets[0].output_path = cold_output
	assert_eq(
		ResourceSaver.save(profile, saved),
		OK
	)
	profile.consumer_targets[0].output_path = output
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(asset)),
		OK
	)
	for alias: String in aliases:
		assert_true(
			ResourceLoader.exists(alias),
			alias
		)
		_csv = _write_text(
			source.source_path,
			"id,name,power\n7,%s,1\n" % alias
		)
		var warm: Dictionary = pipeline.export_profile(
			profile,
			{ "target": "client" }
		)
		_assert_missing_resource_alias(warm, alias)
		assert_eq(
			FileAccess.get_sha256(output),
			healthy,
			alias
		)
		var cold: Dictionary = _asset_cli(
			saved,
			false,
			1
		)
		_assert_missing_resource_alias(
			GFVariantData.get_option_dictionary(cold, "runner_result"),
			alias
		)
		assert_false(
			FileAccess.file_exists(cold_output),
			alias
		)


func _assert_missing_resource_alias(result: Dictionary, alias: String) -> void:
	assert_false(
		GFVariantData.get_option_bool(result, "success"),
		alias
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	assert_eq(
		issues.size(),
		1,
		alias
	)
	if issues.size() == 1:
		var issue: Dictionary = GFVariantData.as_dictionary(issues[0])
		assert_eq(
			GFVariantData.get_option_string(issue, "kind"),
			"resource_path_missing",
			alias
		)
		assert_eq(
			GFVariantData.get_option_string(issue, "actual_value"),
			alias
		)


func test_export_revalidates_missing_resource_in_independent_cli_processes() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var source: GFConfigPipelineTableSource = profile.sources[0]
	var asset: String = _write_text(
		"res://gf-rule-test-" + GFUuid.generate_v4() + ".txt",
		"present"
	)
	var _csv: String = _write_text(
		source.source_path,
		"id,name,power\n1,%s,1\n" % asset
	)
	var rule: GFConfigResourcePathValidationRule = GFConfigResourcePathValidationRule.new()
	rule.use_resource_loader = false
	source.schema.columns[1].validation_rules = [rule]
	var path: String = _track_path(source.source_path + ".profile.tres")
	var output_path: String = profile.consumer_targets[0].output_path
	var _manifest: String = _track_path(output_path + ".manifest.json")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var first: Dictionary = _asset_cli(
		path,
		true,
		0
	)
	assert_true(GFVariantData.get_option_bool(first, "success"))
	var healthy: String = FileAccess.get_sha256(output_path)
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(asset)),
		OK
	)
	for incremental: bool in [true, false]:
		var command: Dictionary = _asset_cli(
			path,
			incremental,
			1
		)
		assert_false(GFVariantData.get_option_bool(command, "success"))
		var run: Dictionary = GFVariantData.get_option_dictionary(command, "runner_result")
		var report: Dictionary = GFVariantData.get_option_dictionary(run, "report")
		var issues: Array = GFVariantData.get_option_array(report, "issues")
		assert_false(issues.is_empty())
		if not issues.is_empty():
			var issue: Dictionary = GFVariantData.as_dictionary(issues[0])
			assert_eq(
				GFVariantData.get_option_string(issue, "kind"),
				"resource_path_missing"
			)
			assert_eq(
				GFVariantData.get_option_int(issue, "line"),
				2
			)
			assert_eq(
				GFVariantData.get_option_int(issue, "column"),
				2
			)
		assert_eq(
			FileAccess.get_sha256(output_path),
			healthy
		)


func test_compiler_template_change_during_generation_rolls_back_before_next_cli_export() -> void:
	var profile: GFConfigPipelineProfile = preload("fixtures/compiler_template_profile.gd").new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	var path: String = _track_path("user://" + profile.consumer_targets[0].output_path.get_file() + ".profile.tres")
	var template: String = _write_text(
		profile.sources[0].source_path + ".template",
		"healthy"
	)
	target.access_output_path = _track_path(target.output_path + ".gd")
	target.access_class_name = "TemplateRaceAccessor"
	var manifest: String = _track_path(GFConfigPipelineArtifactManifest.new().get_default_manifest_path(target.output_path))
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var baseline: Dictionary = _asset_cli(
		path,
		true,
		0
	)
	assert_true(GFVariantData.get_option_bool(baseline, "success"))
	var healthy: PackedStringArray = []
	for file: String in [
		target.output_path,
		target.access_output_path,
		manifest,
	]:
		var _added: bool = healthy.append(FileAccess.get_sha256(file))
	var _first: String = _write_text(template, "A")
	var gate: String = _write_text(
		template + ".wait",
		""
	)
	var marker: String = _track_path(template + ".read")
	var log_path: String = _track_path(path + ".race.log")
	var pid: int = OS.create_process(
		OS.get_executable_path(),
		[
			"--headless",
			"--log-file",
			ProjectSettings.globalize_path(log_path),
			"--path",
			ProjectSettings.globalize_path("res://"),
			"-s",
			"res://addons/gf/tools/config_pipeline/gf_config_pipeline_cli.gd",
			"--",
			"--profile",
			path,
			"--targets",
			"client",
			"--write-manifest",
			"--json",
			"--compact",
		]
	)
	assert_gt(pid, 0)
	var deadline: int = Time.get_ticks_msec() + 30000
	while (
		not FileAccess.file_exists(marker)
		and OS.is_process_running(pid)
		and Time.get_ticks_msec() < deadline
	):
		await get_tree().process_frame
	assert_true(
		FileAccess.file_exists(marker),
		"The generator must have consumed template A inside the writer."
	)
	var _second: String = _write_text(template, "B")
	assert_eq(
		DirAccess.remove_absolute(gate),
		OK
	)
	deadline = Time.get_ticks_msec() + 30000
	while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if OS.is_process_running(pid):
		var _killed: Error = OS.kill(pid)
		fail_test("Timed out waiting for the controlled CLI writer.")
		return
	assert_string_contains(
		FileAccess.get_file_as_string(log_path),
		"compiler_changed_during_export"
	)
	assert_eq(
		FileAccess.get_sha256(target.output_path),
		healthy[0]
	)
	assert_eq(
		FileAccess.get_sha256(target.access_output_path),
		healthy[1]
	)
	assert_eq(
		FileAccess.get_sha256(manifest),
		healthy[2]
	)
	var rebuilt: Dictionary = _asset_cli(
		path,
		true,
		0
	)
	assert_true(GFVariantData.get_option_bool(rebuilt, "success"))
	var generated: String = FileAccess.get_file_as_string(target.access_output_path)
	assert_string_contains(generated, 'const TEMPLATE_VALUE = "B"')
	var hit: Dictionary = _asset_cli(
		path,
		true,
		0
	)
	assert_true(GFVariantData.get_option_bool(hit, "success"))
	var forced: Dictionary = _asset_cli(
		path,
		false,
		0
	)
	assert_true(GFVariantData.get_option_bool(forced, "success"))
	assert_eq(
		FileAccess.get_file_as_string(target.access_output_path),
		generated
	)


func test_host_binds_the_same_internal_commit_entry_and_source_as_the_worker() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	const Host = preload("fixtures/compiler_host_profile.gd")
	var profile: GFConfigPipelineProfile = Host.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var output: String = profile.consumer_targets[0].output_path
	var path: String = _track_path("user://" + output.get_file() + ".profile.tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var job: Job = Job.new()
	assert_true(
		job.start(
			[
				"--profile",
				path,
				"--operation",
				"export",
				"--targets",
				"client",
			]
		)
	)
	var entry: String = Host.resource_path + "::Commit"
	var files: Dictionary = { Host.resource_path: FileAccess.get_sha256(Host.resource_path), }
	var base: Script = GFConfigPipelineCommitStage
	files[base.resource_path] = FileAccess.get_sha256(base.resource_path)
	assert_true(job._delivery._resolve_owner(entry, files))
	assert_false(
		job._delivery._resolve_owner(
			Host.resource_path + "::Reader",
			files
		)
	)
	files[Host.resource_path] = "other-source"
	assert_false(job._delivery._resolve_owner(entry, files))
	var deadline: int = Time.get_ticks_msec() + 30000
	while OS.is_process_running(job.pid) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	var result: Dictionary = job.poll()
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	assert_true(FileAccess.file_exists(output))


func test_host_rechecks_worker_compiler_files_before_installing_staged_outputs() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var profile: GFConfigPipelineProfile = preload("fixtures/compiler_template_profile.gd").new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	target.access_output_path = _track_path(target.output_path + ".gd")
	target.access_class_name = "StagedTemplateAccessor"
	var manifest: String = _track_path(GFConfigPipelineArtifactManifest.new().get_default_manifest_path(target.output_path))
	var template: String = _write_text(
		profile.sources[0].source_path + ".template",
		"A"
	)
	var path: String = _track_path("user://" + profile.consumer_targets[0].output_path.get_file() + ".profile.tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var job: Job = Job.new()
	assert_true(
		job.start(
			[
				"--profile",
				path,
				"--operation",
				"export",
				"--targets",
				"client",
				"--write-manifest",
			]
		)
	)
	var deadline: int = Time.get_ticks_msec() + 30000
	while OS.is_process_running(job.pid) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_true(FileAccess.file_exists(job.directory.path_join("result.json")))
	var _edit: String = _write_text(template, "B")
	var outcome: Dictionary = job.poll()
	assert_false(GFVariantData.get_option_bool(outcome, "success"))
	assert_eq(
		GFVariantData.get_option_string(outcome, "error"),
		"compiler_changed_during_export"
	)
	for file: String in [
		target.output_path,
		target.access_output_path,
		manifest,
	]:
		assert_false(FileAccess.file_exists(file))


func test_adopted_worker_result_checks_content_when_size_and_timestamp_are_preserved() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	const Session = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_session.gd")
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	profile.sources[0].source_path = ProjectSettings.globalize_path(profile.sources[0].source_path)
	var output: String = profile.consumer_targets[0].output_path
	var path: String = _track_path("user://" + profile.consumer_targets[0].output_path.get_file() + ".profile.tres")
	var _manifest: String = _track_path(GFConfigPipelineArtifactManifest.new().get_default_manifest_path(output))
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var session: Session = Session.new()
	assert_true(session.load_profile(path))
	var job: Job = Job.new()
	assert_true(
		job.start(
			[
				"--profile",
				path,
				"--operation",
				"export",
				"--targets",
				"client",
				"--write-manifest",
			]
		)
	)
	var result: Dictionary = {}
	var deadline: int = Time.get_ticks_msec() + 30000
	while result.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		result = job.poll()
	assert_true(GFVariantData.get_option_bool(result, "success"))
	session.adopt_export_result(result, job._delivery.input_receipt)
	assert_eq(
		GFVariantData.get_option_string(
			session.get_state(),
			"input_verification"
		),
		"checking"
	)
	await _await_content_check(session)
	assert_eq(
		GFVariantData.get_option_string(
			session.get_state(),
			"input_verification"
		),
		"verified"
	)
	var csv: String = profile.sources[0].source_path
	var modified: int = FileAccess.get_modified_time(csv)
	var original: String = FileAccess.get_sha256(csv)
	var edit: String = "import os,pathlib,sys; p=pathlib.Path(sys.argv[1]); st=p.stat(); p.write_bytes(p.read_bytes().replace(b'LongPotion', b'LongElixir')); os.utime(p, ns=(st.st_atime_ns,st.st_mtime_ns))"
	assert_eq(
		OS.execute(
			"python" if OS.get_name() == "Windows" else "python3",
			[
				"-c",
				edit,
				ProjectSettings.globalize_path(csv),
			]
		),
		0
	)
	assert_eq(
		FileAccess.get_modified_time(csv),
		modified
	)
	assert_ne(
		FileAccess.get_sha256(csv),
		original
	)
	session.refresh_freshness()
	assert_eq(
		GFVariantData.get_option_string(
			session.get_state(),
			"input_verification"
		),
		"checking"
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"stale"
		)
	)
	await _await_content_check(session)
	assert_eq(
		GFVariantData.get_option_string(
			session.get_state(),
			"input_verification"
		),
		"stale"
	)
	assert_string_contains(
		FileAccess.get_file_as_string(output),
		"LongPotion"
	)


func _await_content_check(session: RefCounted) -> void:
	var deadline: int = Time.get_ticks_msec() + 10000
	while not session.call("poll_freshness") and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame


func _asset_cli(
	path: String,
	write_manifest: bool,
	expected_code: int
) -> Dictionary:
	var log_path: String = _track_path(path + GFUuid.generate_v4() + ".cli.log")
	var args: PackedStringArray = [
		"--headless",
		"--log-file",
		ProjectSettings.globalize_path(log_path),
		"--path",
		ProjectSettings.globalize_path("res://"),
		"-s",
		"res://addons/gf/tools/config_pipeline/gf_config_pipeline_cli.gd",
		"--",
		"--profile",
		path,
		"--targets",
		"client",
		"--json",
		"--compact",
	]
	if write_manifest:
		var _added: bool = args.append("--write-manifest")
	var output: Array = []
	var code: int = OS.execute(
		OS.get_executable_path(),
		args,
		output,
		true
	)
	var transcript: String = FileAccess.get_file_as_string(log_path)
	assert_eq(
		code,
		expected_code,
		transcript.right(1200)
	)
	for line: String in transcript.split("\n", false):
		if line.begins_with("{"):
			return GFVariantData.as_dictionary(JSON.parse_string(line))
	fail_test("Missing CLI report")
	return {}


func test_in_memory_profile_retains_null_declarations_and_rejects_current_schema() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	_setup_consumer_profile(
		profile,
		["client"]
	)
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var output_path: String = profile.consumer_targets[0].output_path
	var _manifest: String = _track_path(output_path + ".manifest.json")
	var original: Dictionary = helper.capture_inputs(profile)
	var options: Dictionary = { "write_manifest": true }
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	var healthy: String = FileAccess.get_sha256(output_path)
	var schema: GFConfigTableSchema = profile.sources[0].schema
	for property: String in [
		"columns",
		"indexes",
		"references",
		"record_validation_rules",
		"table_validation_rules",
	]:
		var slots: Array = schema.get(property)
		slots.append(null)
		var changed: Dictionary = helper.capture_inputs(profile)
		assert_ne(
			GFVariantData.get_option_string(original, "profile_digest"),
			GFVariantData.get_option_string(changed, "profile_digest"),
			property
		)
		if property == "columns":
			for incremental: bool in [true, false]:
				var result: Dictionary = pipeline.export_profile(
					profile,
					{ "write_manifest": incremental }
				)
				assert_false(GFVariantData.get_option_bool(result, "success"))
				var issues: Array = GFVariantData.get_option_array(
					GFVariantData.get_option_dictionary(result, "report"),
					"issues"
				)
				assert_false(issues.is_empty())
				if not issues.is_empty():
					assert_eq(
						GFVariantData.get_option_string(
							GFVariantData.as_dictionary(issues[0]),
							"kind"
						),
						"null_column"
					)
				assert_eq(
					FileAccess.get_sha256(output_path),
					healthy
				)
		var _removed: Variant = slots.pop_back()


func _resource_option_profile(extension: String) -> GFConfigPipelineProfile:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var prefix: String = "resource-" + GFUuid.generate_v4()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.output_path = _track_path("user://gf-output/" + prefix + extension)
	var path: String = _write_text(
		"user://gf-author/" + prefix + ".csv",
		"id,name,power\n1,Apple,3\n"
	)
	profile.sources = [
		_make_source(
			path,
			_make_item_schema()
		),
	]
	return profile


func _is_parameter_copy(original: Variant, candidate: Variant) -> bool:
	const Evidence = preload("res://addons/gf/tools/config_pipeline/gf_config_declaration_evidence.gd")
	var evidence: Evidence = Evidence.parameters_for({ "value": original })
	return evidence.matches_settings({ "value": candidate })


func _assert_sparse_rule_candidates(groups: Array, count: int) -> void:
	var candidates: int = 0
	for entries: Array in groups:
		candidates += entries.size() * (entries.size() - 1)
	assert_lt(
		candidates,
		count * 2
	)


func _save_palette(color: Color, path: String = "") -> String:
	if path.is_empty():
		path = _track_path("user://gf-author/" + GFUuid.generate_v4() + ".tres")
	var palette: Gradient = Gradient.new()
	palette.set_color(0, color)
	assert_eq(
		ResourceSaver.save(palette, path),
		OK
	)
	return path


func _assert_resource_option_rejected(
	result: Dictionary,
	path: String,
	previous: String
) -> void:
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_false(GFVariantData.get_option_string(result, "error").is_empty())
	assert_eq(
		FileAccess.get_sha256(path),
		previous
	)


func _setup_consumer_profile(profile: GFConfigPipelineProfile, ids: Array) -> void:
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var prefix: String = "user://gf-author/consumer-stage-" + GFUuid.generate_v4()
	profile.sources = [
		_make_source(
			_write_text(
				prefix + ".csv",
				"id,name,power\n1,LongPotion,3\n"
			),
			_make_item_schema()
		),
	]
	for id: String in ids:
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = StringName(id)
		target.output_path = _track_path("user://gf-output/" + prefix.get_file() + id + ".json")
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": ["id", "name"],
		}
		profile.consumer_targets.append(target)
	profile.default_consumer_target = &"client"


func _make_source(path: String, schema: GFConfigTableSchema = null) -> GFConfigPipelineTableSource:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = path
	source.source_format = GFConfigPipelineTableSource.FORMAT_AUTO
	source.schema = schema
	return source


func _make_item_schema() -> GFConfigTableSchema:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.id_field = &"id"
	schema.allow_extra_fields = false
	schema.coerce_values = true
	schema.require_unique_id = true
	var id_column: GFConfigTableColumn = GFConfigTableColumn.new()
	id_column.field_name = &"id"
	id_column.value_type = GFConfigTableColumn.ValueType.INT
	id_column.required = true
	id_column.allow_null = false
	var name_column: GFConfigTableColumn = GFConfigTableColumn.new()
	name_column.field_name = &"name"
	name_column.value_type = GFConfigTableColumn.ValueType.STRING
	name_column.required = true
	name_column.allow_null = false
	var power_column: GFConfigTableColumn = GFConfigTableColumn.new()
	power_column.field_name = &"power"
	power_column.value_type = GFConfigTableColumn.ValueType.FLOAT
	schema.columns = [
		id_column,
		name_column,
		power_column,
	]
	return schema


## 通过公开 Reader 与 Layout 入口复用同一个预算，保证归档和展开文本属于同一次操作。
## [br]
## @api private
func _decode_xlsx_with_budget(source: GFConfigPipelineTableSource, budget: GFConfigWorkBudget) -> Dictionary:
	var options: Dictionary = { "work_budget": budget }
	var read_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(source, options)
	assert_true(
		GFVariantData.get_option_bool(read_result, "success"),
		"测试预算应足以读取归档，目标失败必须发生在 Layout。"
	)
	return GFConfigPipelineLayoutStage.new().decode_source(
		source,
		read_result,
		options
	)


## 创建具有单张工作表和可选共享字符串的 XLSX，使预算边界测试经过真实 ZIP 和 XML 解析。
## [br]
## @api private
func _write_xlsx_budget_fixture(
	path: String,
	worksheet: String,
	shared_strings: String = ""
) -> String:
	var entries: Dictionary[String, String] = {
		"[Content_Types].xml": "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>",
		"_rels/.rels": "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
		"xl/workbook.xml": "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"items\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>",
		"xl/_rels/workbook.xml.rels": "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>",
		"xl/worksheets/sheet1.xml": worksheet,
	}
	if not shared_strings.is_empty():
		entries["[Content_Types].xml"] = entries["[Content_Types].xml"].replace("</Types>", '<Override PartName="/xl/sharedStrings.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/></Types>')
		entries["xl/sharedStrings.xml"] = shared_strings
		entries["xl/_rels/workbook.xml.rels"] = entries["xl/_rels/workbook.xml.rels"].replace("</Relationships>", '<Relationship Id="sst" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/></Relationships>')
	var _tracked_path: String = _track_path(path)
	var packer: ZIPPacker = ZIPPacker.new()
	var open_result: Error = packer.open(path)
	assert_eq(open_result, OK)
	if open_result != OK:
		return path
	for entry_path: String in entries:
		var entry_text: String = entries[entry_path]
		var start_result: Error = packer.start_file(entry_path)
		assert_eq(start_result, OK)
		var write_result: Error = packer.write_file(entry_text.to_utf8_buffer())
		assert_eq(write_result, OK)
		var close_file_result: Error = packer.close_file()
		assert_eq(close_file_result, OK)
	var close_result: Error = packer.close()
	assert_eq(close_result, OK)
	return path


func _write_text(path: String, content: String) -> String:
	var _tracked_path: String = _track_path(path)
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file, "测试文件应能写入。")
	if file != null:
		var _store_string_result: bool = file.store_string(content)
		file.close()
	return path


func _read_text(path: String) -> String:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	assert_not_null(file, "测试文件应能读取。")
	if file == null:
		return ""
	var text: String = file.get_as_text()
	file.close()
	return text


func _track_path(path: String) -> String:
	if not _temporary_paths.has(path):
		_temporary_paths.append(path)
	return path


# --- 内部类 ---

# 这里验证游戏端注册的内部类，测试夹具不加载到编辑器。
@warning_ignore("missing_tool")
class _TableRule extends GFConfigValidationRule:
	func _validate_table(
		rows: Array[Dictionary],
		context: Dictionary,
		report: Dictionary
	) -> void:
		if not rows.is_empty():
			_add_issue(
				report,
				context,
				"unexpected_row",
				"Unexpected row"
			)


class CustomReaderStage extends GFConfigPipelineReaderStage:
	const CUSTOM_STAGE_ID: String = "test.config.reader"

	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["stage_id"] = CUSTOM_STAGE_ID
		descriptor["implementation_version"] = 7
		descriptor["implementation_path"] = ("res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_stages.gd")
		return descriptor


class DependencyReaderStage extends GFConfigPipelineReaderStage:
	const CUSTOM_STAGE_ID: String = "test.config.reader.dependency"
	var dependency_path: String = ""

	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["stage_id"] = CUSTOM_STAGE_ID
		descriptor["implementation_version"] = 1
		descriptor["implementation_path"] = ("res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_stages.gd")
		descriptor["implementation_dependencies"] = PackedStringArray([dependency_path])
		return descriptor


class ProjectPathCommit extends GFConfigPipelineCommitStage:
	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_stages.gd"
		return descriptor


	func get_path_error(_paths: PackedStringArray, _options: Dictionary) -> String:
		return ""


class MutatingSourceCommitStage extends GFConfigPipelineCommitStage:
	var source_path: String = ""
	var replacement_text: String = ""

	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["stage_id"] = "test.config.commit.mutating_source"
		descriptor["implementation_version"] = 1
		descriptor["implementation_path"] = ("res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_stages.gd")
		return descriptor


	func begin(paths: PackedStringArray, options: Dictionary = {}) -> Dictionary:
		var transaction: Dictionary = super.begin(paths, options)
		if not GFVariantData.get_option_bool(transaction, "ok"):
			return transaction
		var source_file: FileAccess = FileAccess.open(source_path, FileAccess.WRITE)
		if source_file != null:
			var _store_result: bool = source_file.store_string(replacement_text)
			source_file.close()
		return transaction


class StampStage extends GFConfigPipelineTargetStage:
	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = "res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_stages.gd"
		return descriptor


	func stamp() -> String:
		return "A"


	func materialize_database(compilation_ir: GFConfigPipelineIR, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = super.materialize_database(compilation_ir, options)
		if GFVariantData.get_option_bool(result, "success"):
			var database: GFConfigDatabaseResource = result.database
			database.metadata["implementation"] = stamp()
		return result


class OtherStampStage extends StampStage:
	func stamp() -> String:
		return "B"


class TrackedStageA extends StampStage:
	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_variant"] = "A"
		descriptor["configuration_key"] = ""
		return descriptor


class TrackedStageB extends OtherStampStage:
	var suffix: String = ""

	func stamp() -> String:
		return "B" + suffix


	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_variant"] = "B"
		descriptor["configuration_key"] = suffix
		return descriptor


class InheritedStage extends TrackedStageB:
	func stamp() -> String:
		return "inherited"
