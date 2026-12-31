@tool
extends GutTest


var _reader_files: Array[String] = []


func after_each() -> void:
	for path: String in _reader_files:
		if FileAccess.file_exists(path):
			assert_eq(
				DirAccess.remove_absolute(ProjectSettings.globalize_path(path)),
				OK
			)
	_reader_files.clear()


func test_empty_tables_still_require_authorized_reference_closure() -> void:
	var items: GFConfigTableSchema = _schema(
		&"items",
		[
			"id",
			"category",
			"secret",
		]
	)
	var categories: GFConfigTableSchema = _schema(
		&"categories",
		[
			"id",
			"label",
			"secret",
		]
	)
	var reference: GFConfigTableReference = GFConfigTableReference.new()
	reference.source_fields = ["category"]
	reference.target_table_name = &"categories"
	items.references = [reference]
	var ir: GFConfigPipelineIR = _ir([items, categories])
	var target: GFConfigPipelineConsumerTarget = _target()
	target.visible_fields = {
		"items": PackedStringArray(["id", "category"]),
	}
	var stage: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	assert_false(
		GFVariantData.get_option_bool(
			stage.project_database(ir, target),
			"success"
		)
	)
	target.visible_fields["categories"] = PackedStringArray(["id", "label"])
	var result: Dictionary = stage.project_database(ir, target)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result)
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(result, "tables"),
		PackedStringArray(["categories", "items"])
	)
	var projected: GFConfigPipelineIR = result["ir"]
	var products: GFConfigTableSchema = projected.get_table(&"items").get_schema().value
	var visible_categories: GFConfigTableSchema = projected.get_table(&"categories").get_schema().value
	assert_null(products.get_column(&"secret"))
	assert_eq(
		visible_categories.references.size(),
		0
	)


func test_hidden_reference_does_not_authorize_table_or_values() -> void:
	var items: GFConfigTableSchema = _schema(
		&"items",
		["id", "secret"]
	)
	var reference: GFConfigTableReference = GFConfigTableReference.new()
	reference.source_fields = ["secret"]
	reference.target_table_name = &"private"
	items.references = [reference]
	var ir: GFConfigPipelineIR = GFConfigPipelineIR.create(
		&"db",
		"1",
		{ "private": "database secret" }
	)
	var rows: Array[Dictionary] = [
		{
			"id": 1,
			"secret": 77,
			"extra": "private",
		},
	]
	assert_true(
		GFVariantData.get_option_bool(
			ir.add_table(
				GFConfigPipelineTableIR.create(
					&"items",
					"",
					&"json",
					rows,
					items,
					{},
					{ "private": "table secret" }
				)
			),
			"success"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			ir.seal(),
			"success"
		)
	)
	var target: GFConfigPipelineConsumerTarget = _target()
	var stage: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	var result: Dictionary = stage.materialize_database(
		ir,
		{ "consumer_target": target, "validate_database": false }
	)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result)
	)
	var database: GFConfigDatabaseResource = result["database"]
	assert_eq(
		database.get_table_ids(),
		PackedStringArray(["items"])
	)
	var table: GFConfigTableResource = database.get_table_resource(&"items")
	assert_eq(
		table.records,
		[
			{ "id": 1 },
		]
	)
	assert_eq(
		table.schema.references.size(),
		0
	)
	assert_false(table.metadata.has("private"))
	assert_false(database.metadata.has("private"))
	var read_rows: GFConfigIRReadResult = ir.get_table(&"items").get_records()
	assert_true(read_rows.success, read_rows.error)
	var checked_rows: Array[Dictionary] = read_rows.value
	assert_eq(checked_rows, rows)


func test_partial_composite_reference_and_hidden_target_key_fail() -> void:
	var items: GFConfigTableSchema = _schema(
		&"items",
		[
			"id",
			"a",
			"b",
		]
	)
	var reference: GFConfigTableReference = GFConfigTableReference.new()
	reference.source_fields = ["a", "b"]
	reference.target_table_name = &"lookup"
	reference.target_fields = ["a", "b"]
	items.references = [reference]
	var ir: GFConfigPipelineIR = _ir(
		[
			items,
			_schema(
				&"lookup",
				[
					"id",
					"a",
					"b",
				]
			),
		]
	)
	var target: GFConfigPipelineConsumerTarget = _target()
	target.visible_fields = {
		"items": PackedStringArray(["id", "a"]),
		"lookup": PackedStringArray(
			[
				"id",
				"a",
				"b",
			]
		),
	}
	var stage: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	assert_false(
		GFVariantData.get_option_bool(
			stage.project_database(ir, target),
			"success"
		)
	)
	target.visible_fields["items"] = PackedStringArray(
		[
			"id",
			"a",
			"b",
		]
	)
	target.visible_fields["lookup"] = PackedStringArray(["id", "a"])
	assert_false(
		GFVariantData.get_option_bool(
			stage.project_database(ir, target),
			"success"
		)
	)


func test_cycles_are_finite_and_projected_references_are_validated() -> void:
	var items: GFConfigTableSchema = _schema(
		&"items",
		["id", "other"]
	)
	var reference: GFConfigTableReference = GFConfigTableReference.new()
	reference.source_fields = ["other"]
	reference.target_table_name = &"items"
	items.references = [reference]
	var rows: Array[Dictionary] = [
		{ "id": 1, "other": 2 },
	]
	var ir: GFConfigPipelineIR = GFConfigPipelineIR.create()
	assert_true(
		GFVariantData.get_option_bool(
			ir.add_table(
				GFConfigPipelineTableIR.create(
					&"items",
					"",
					&"json",
					rows,
					items
				)
			),
			"success"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			ir.seal(),
			"success"
		)
	)
	var target: GFConfigPipelineConsumerTarget = _target()
	target.visible_fields["items"] = PackedStringArray(["id", "other"])
	var stage: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	assert_true(
		GFVariantData.get_option_bool(
			stage.project_database(ir, target),
			"success"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			stage.materialize_database(
				ir,
				{ "consumer_target": target, "validate_database": false }
			),
			"success"
		)
	)


func test_invalid_target_names_and_fields_are_not_coerced_or_shared() -> void:
	var target: GFConfigPipelineConsumerTarget = _target()
	var captured: Dictionary = target.capture()
	assert_true(GFVariantData.get_option_bool(captured, "success"))
	target.visible_fields["items"] = PackedStringArray(["id", "secret"])
	assert_eq(
		GFVariantData.get_option_packed_string_array(
			GFVariantData.as_dictionary(captured["target"]["visible_fields"]),
			"items"
		),
		PackedStringArray(["id"])
	)
	target.visible_fields["items"] = ["id"]
	assert_true(
		GFVariantData.get_option_bool(
			target.capture(),
			"success"
		)
	)
	target.visible_fields["items"] = ["id", 1]
	assert_false(
		GFVariantData.get_option_bool(
			target.capture(),
			"success"
		)
	)
	target.visible_fields["items"] = PackedStringArray(["id", "id"])
	assert_false(
		GFVariantData.get_option_bool(
			target.capture(),
			"success"
		)
	)
	target.visible_fields["items"] = PackedStringArray(["id"])
	target.target_id = &" client "
	assert_false(
		GFVariantData.get_option_bool(
			target.capture(),
			"success"
		)
	)


func test_missing_schema_unknown_fields_and_inferred_schema_fail() -> void:
	var target: GFConfigPipelineConsumerTarget = _target()
	var stage: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	var ir: GFConfigPipelineIR = _ir(
		[
			_schema(
				&"items",
				["other"]
			),
		]
	)
	assert_false(
		GFVariantData.get_option_bool(
			stage.project_database(ir, target),
			"success"
		)
	)
	ir = GFConfigPipelineIR.create()
	assert_true(
		GFVariantData.get_option_bool(
			ir.add_table(
				GFConfigPipelineTableIR.create(
					&"items",
					"",
					&"json",
					[],
					_schema(
						&"items",
						["id"]
					),
					{},
					{ "schema_origin": "inferred" }
				)
			),
			"success"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			ir.seal(),
			"success"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			stage.project_database(ir, target),
			"success"
		)
	)


func test_profile_requires_selection_and_keeps_target_paths_isolated() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var client: GFConfigPipelineConsumerTarget = _target()
	var server: GFConfigPipelineConsumerTarget = _target()
	server.target_id = &"server"
	server.output_path = "user://server.tres"
	profile.consumer_targets = [client, server]
	assert_false(
		GFVariantData.get_option_bool(
			profile.resolve_consumer(),
			"success"
		)
	)
	var resolved: Dictionary = profile.resolve_consumer({ "target": "client" })
	assert_true(GFVariantData.get_option_bool(resolved, "success"))
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(resolved["options"]),
			"output_path"
		),
		client.output_path
	)
	var frozen: GFConfigPipelineConsumerTarget = resolved["target"]
	client.visible_fields = {}
	assert_true(
		GFVariantData.get_option_bool(
			frozen.capture(),
			"success"
		)
	)
	client.visible_fields = {
		"items": PackedStringArray(["id"]),
	}
	server.output_path = client.output_path
	assert_false(
		GFVariantData.get_option_bool(
			profile.resolve_consumer({ "target": "client" }),
			"success"
		)
	)


func test_target_output_aliases_and_cross_role_collisions_fail() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var client: GFConfigPipelineConsumerTarget = _target()
	var server: GFConfigPipelineConsumerTarget = _target()
	server.target_id = &"server"
	profile.consumer_targets = [client, server]
	for alias: String in [
		" user://client.tres ",
		"user://Client.tres",
		"user://./client.tres",
	]:
		server.output_path = alias
		assert_false(
			GFVariantData.get_option_bool(
				profile.resolve_consumer({ "target": "client" }),
				"success"
			),
			alias
		)
	server.output_path = "user://server.tres"
	client.access_output_path = "user://client.gd"
	server.access_output_path = " user://Client.gd "
	assert_false(
		GFVariantData.get_option_bool(
			profile.resolve_consumer({ "target": "client" }),
			"success"
		)
	)
	server.access_output_path = "user://server.gd"
	assert_false(
		GFVariantData.get_option_bool(
			profile.resolve_consumer({ "target": "client", "output_path": "user://SERVER.tres" }),
			"success"
		)
	)


func test_author_reader_gets_explicit_settings_while_projection_applies_to_all_selectors() -> void:
	var profile: GFConfigPipelineProfile = _language_profile()
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var client: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	var direct: Dictionary = { "consumer_target": client, "language": "fr" }
	_check_projection(
		pipeline.build_database(profile.sources, direct),
		"Pomme"
	)
	assert_true(is_same(direct.consumer_target, client))
	_check_projection(
		pipeline.build_profile(profile),
		"Apple"
	)
	_check_projection(
		pipeline.build_profile(
			profile,
			{ "target": "server" }
		),
		"Pomme"
	)
	for options: Dictionary in [
		{ "target": "client" },
		{
			"targets": ["client"],
		},
		{
			"targets": ["server", "client"],
		},
		{
			"targets": ["client", "server"],
		},
	]:
		options["scan_filesystem"] = false
		var result: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		_check_language_file(client.output_path, "Apple")
		if GFVariantData.get_option_array(options, "targets").size() == 2:
			_check_language_file(
				profile.consumer_targets[1].output_path,
				"Pomme"
			)


func test_ir_adapter_boundary_projects_an_external_schema_as_a_new_embedded_declaration() -> void:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.metadata = { "note": "author-only" }
	for key: StringName in [&"id", &"server_only"]:
		var column: GFConfigTableColumn = GFConfigTableColumn.new()
		column.field_name = key
		column.value_type = GFConfigTableColumn.ValueType.INT
		schema.columns.append(column)
	var prefix: String = "user://" + GFUuid.generate_v4()
	var path: String = prefix + "-author.tres"
	_reader_files.append(path)
	assert_eq(
		ResourceSaver.save(schema, path),
		OK
	)
	var previous: String = FileAccess.get_sha256(path)
	var author: GFConfigTableSchema = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	var ir: GFConfigPipelineIR = GFConfigPipelineIR.create(&"shop", "v1")
	var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		&"items",
		"",
		&"json",
		[
			{ "id": 1, "server_only": 17 },
		],
		author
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
	var stage: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	for trimmed: bool in [true, false]:
		var result: Dictionary = stage.materialize_database(
			ir,
			{ "consumer_target": _target() } if trimmed else {}
		)
		assert_true(GFVariantData.get_option_bool(result, "success"))
		var db: GFConfigDatabaseResource = result.database
		var projected: GFConfigTableSchema = db.tables[0].schema
		assert_eq(
			projected.resource_path,
			"" if trimmed else path
		)
		for extension: String in [".tres", ".res"]:
			var output: String = prefix + str(trimmed) + extension
			_reader_files.append(output)
			var saved: Dictionary = GFConfigPipeline.new().save_database(db, output)
			assert_true(
				GFVariantData.get_option_bool(saved, "success"),
				str(saved.get("error"))
			)
			if not GFVariantData.get_option_bool(saved, "success"):
				continue
			var cold: GFConfigDatabaseResource = ResourceLoader.load(
				output,
				"",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			)
			var data: GFConfigTableResource = cold.tables[0]
			assert_eq(
				data.schema.columns.size(),
				1 if trimmed else 2
			)
			assert_eq(
				data.schema.metadata.is_empty(),
				trimmed
			)
			assert_eq(
				data.records[0].has("server_only"),
				not trimmed
			)
			assert_eq(
				data.schema.resource_path == path,
				not trimmed
			)
	assert_eq(author.resource_path, path)
	assert_eq(
		author.columns.size(),
		2
	)
	assert_eq(
		FileAccess.get_sha256(path),
		previous
	)


func test_projection_uses_sealed_schema_origin_after_explicit_metadata_adaptation() -> void:
	const SETTING: String = """extends Resource
@export var tag: String:
	set(value):
		tag = value.strip_edges()
"""
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var prefix: String = GFUuid.generate_v4()
	var author: String = profile.input_roots[0].path_join(prefix)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = author + ".csv"
	profile.sources = [source]
	var target: GFConfigPipelineConsumerTarget = _target()
	target.output_path = profile.generated_root.path_join(prefix + ".json")
	profile.consumer_targets = [target]
	for directory: String in [profile.input_roots[0], profile.generated_root]:
		assert_eq(
			DirAccess.make_dir_recursive_absolute(directory),
			OK
		)
	var rule_path: String = author + "-rule.gd"
	_write_fixture(rule_path, SETTING)
	var rule: GDScript = ResourceLoader.load(rule_path)
	var setting: Resource = rule.new()
	setting.set(&"tag", " season ")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for typed: bool in [true, false]:
		source.schema_options = { "typed_headers": typed }
		var header: String = "id:int!,name:string" if typed else "id,name"
		_write_fixture(
			source.source_path,
			header + "\n1,Apple\n"
		)
		_write_fixture(target.output_path, "previous")
		var previous: String = FileAccess.get_sha256(target.output_path)
		for dry_run: bool in [true, false]:
			source.metadata = { "setting": setting }
			var blocked: Dictionary = pipeline.export_profile(
				profile,
				{
					"target": "client",
					"dry_run": dry_run,
					"scan_filesystem": false,
				}
			)
			assert_false(GFVariantData.get_option_bool(blocked, "success"))
			assert_eq(
				FileAccess.get_sha256(target.output_path),
				previous
			)
			source.metadata = {
				"setting": { "tag": setting.get(&"tag") },
			}
			var result: Dictionary = pipeline.export_profile(
				profile,
				{
					"target": "client",
					"dry_run": dry_run,
					"scan_filesystem": false,
				}
			)
			assert_eq(
				GFVariantData.get_option_bool(result, "success"),
				typed,
				str(result.get("error"))
			)
			if not typed or dry_run:
				assert_eq(
					FileAccess.get_sha256(target.output_path),
					previous
				)
			else:
				var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(target.output_path))
				var metadata: Dictionary = data.tables[0].metadata
				assert_eq(
					GFVariantData.get_option_string(metadata, "schema_origin"),
					"typed_headers"
				)
				var records: Array = data.tables[0].records
				assert_eq(
					records,
					[
						{ "id": 1.0 },
					]
				)


func test_projection_cannot_promote_inferred_schema_via_typed_or_conflicting_metadata() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	for path: String in [profile.input_roots[0], profile.generated_root]:
		assert_eq(
			DirAccess.make_dir_recursive_absolute(path),
			OK
		)
	var prefix: String = GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = profile.input_roots[0].path_join(prefix + ".csv")
	profile.sources = [source]
	var target: GFConfigPipelineConsumerTarget = _target()
	target.output_path = profile.generated_root.path_join(prefix + ".json")
	profile.consumer_targets = [target]
	_write_fixture(source.source_path, "id,name\n1,Apple\n")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var numbers: Dictionary[String, int] = { "n": 1 }
	numbers.make_read_only()
	var conflict: Dictionary[StringName, StringName] = { &"schema_origin": &"explicit" }
	for fields: Dictionary in [numbers, conflict]:
		source.metadata = fields
		_write_fixture(target.output_path, "previous")
		for dry: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				{ "target": "client", "dry_run": dry }
			)
			assert_false(GFVariantData.get_option_bool(result, "success"))
			assert_eq(
				FileAccess.get_file_as_string(target.output_path),
				"previous"
			)
		assert_eq(
			fields.size(),
			1
		)
	source.metadata = numbers
	source.schema = _schema(
		&"items",
		["id", "name"]
	)
	source.schema.columns[1].value_type = GFConfigTableColumn.ValueType.STRING
	source.schema.coerce_values = true
	var published: Dictionary = pipeline.export_profile(
		profile,
		{ "target": "client", "scan_filesystem": false }
	)
	assert_true(
		GFVariantData.get_option_bool(published, "success"),
		str(published.get("error"))
	)
	if GFVariantData.get_option_bool(published, "success"):
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(target.output_path))
		var metadata: Dictionary = data.tables[0].metadata
		assert_eq(
			GFVariantData.get_option_string(metadata, "schema_origin"),
			"explicit"
		)
		assert_eq(
			numbers,
			{ "n": 1 }
		)


func test_projection_requires_a_recognized_origin_and_preserves_it_in_nested_projections() -> void:
	var target: GFConfigPipelineConsumerTarget = _target()
	var stage: GFConfigPipelineTargetStage = GFConfigPipelineTargetStage.new()
	for origin: String in [
		"explicit",
		"typed_headers",
		"inferred",
		"none",
		"",
		"unknown",
	]:
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
			&"items",
			"",
			&"csv",
			[],
			_schema(
				&"items",
				["id"]
			),
			{},
			{ "schema_origin": origin }
		)
		var view: Dictionary = table.get_metadata().value
		view["schema_origin"] = "explicit"
		var ir: GFConfigPipelineIR = GFConfigPipelineIR.create()
		assert_true(
			GFVariantData.get_option_bool(
				ir.add_table(table.duplicate_ir()),
				"success"
			)
		)
		assert_true(
			GFVariantData.get_option_bool(
				ir.seal(),
				"success"
			)
		)
		var declared: bool = origin in ["explicit", "typed_headers"]
		for attempt: int in 2:
			var result: Dictionary = stage.project_database(ir, target)
			assert_eq(
				GFVariantData.get_option_bool(result, "success"),
				declared,
				origin
			)
			if not declared or not result.has("ir"):
				break
			ir = result.ir
			assert_eq(
				ir.get_table(&"items")._get_schema_origin(),
				origin,
				str(attempt)
			)


func test_manifest_checks_the_same_paths_as_export_before_returning_any_file_digest() -> void:
	var profile: GFConfigPipelineProfile = _language_profile()
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var output: String = profile.consumer_targets[0].output_path
	var server: String = profile.consumer_targets[1].output_path
	var options: Dictionary = {
		"target": "client",
		"write_manifest": true,
		"scan_filesystem": false,
	}
	var manifest_path: String = helper.get_default_manifest_path(output)
	_reader_files.append(manifest_path)
	var published: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(published, "success"),
		str(published.get("error"))
	)
	var previous: String = FileAccess.get_sha256(output)
	var refused: Dictionary = {
		"allowed_roots": ["user://other"],
	}
	for override: Dictionary in [
		{ "save_options": refused },
		{ "manifest_options": refused },
		{ "access_output_path": output + ".gd", "access_options": refused },
		{ "manifest_path": output.get_base_dir() + "/arch/../" + manifest_path.get_file() },
		{ "manifest_path": output },
		{ "manifest_path": server },
		{ "manifest_path": "user://other/manifest.json" },
		{ "manifest_path": output + "/child.json" },
		{ "manifest_path": output + "." },
	]:
		var query_options: Dictionary = options.merged(override, true)
		var query: Dictionary = helper.make_manifest(
			"",
			profile,
			query_options
		)
		var preview: Dictionary = pipeline.export_profile(
			profile,
			query_options.merged({ "dry_run": true })
		)
		var scan: Dictionary = query.scan_report
		assert_false(
			GFVariantData.get_option_bool(preview, "success"),
			str(override)
		)
		assert_false(
			GFVariantData.get_option_bool(scan, "success"),
			str(override)
		)
		assert_false(GFVariantData.get_option_string(scan, "error_code").is_empty())
		assert_true(GFVariantData.get_option_array(query, "output_entries").is_empty())
		for field: String in [
			"options_digest",
			"output_digest",
			"manifest_digest",
		]:
			assert_eq(
				GFVariantData.get_option_string(query, field),
				""
			)
		assert_eq(
			FileAccess.get_sha256(output),
			previous
		)
	var no_manifest: Dictionary = options.merged(
		{ "write_manifest": false, "manifest_options": refused },
		true
	)
	var inactive_report: Dictionary = helper.make_manifest(
		"",
		profile,
		no_manifest
	).scan_report
	assert_true(
		GFVariantData.get_option_bool(inactive_report, "success"),
		str(inactive_report)
	)


func _write_fixture(path: String, contents: String) -> void:
	if path not in _reader_files:
		_reader_files.append(path)
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_true(file.store_string(contents))
	file.close()


func test_manifest_recomputes_the_only_selected_target_including_implicit_selection() -> void:
	var profile: GFConfigPipelineProfile = _language_profile()
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var server_path: String = profile.consumer_targets[1].output_path
	for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
		_reader_files.append(helper.get_default_manifest_path(target.output_path))
	var options: Dictionary = { "scan_filesystem": false, "write_manifest": true }
	var exported: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(exported, "success"),
		str(exported.get("error"))
	)
	if not GFVariantData.get_option_bool(exported, "success"):
		return
	var loaded: Dictionary = helper.load_manifest(helper.get_default_manifest_path(server_path))
	var published: Dictionary = loaded.manifest
	var names: Array[StringName] = [&"server"]
	names.make_read_only()
	for selector: Dictionary in [
		{ "target": "server" },
		{ "target": &"server" },
		{ "targets": " server " },
		{ "targets": names },
		{
			"targets": ["server"],
		},
		{
			"targets": PackedStringArray(["server"]),
		},
		{},
	]:
		if selector.is_empty():
			profile.consumer_targets.remove_at(0)
			profile.default_consumer_target = &""
		var query: Dictionary = helper.make_manifest(
			"",
			profile,
			options.merged(selector)
		)
		var scan: Dictionary = query.scan_report
		assert_true(
			GFVariantData.get_option_bool(scan, "success"),
			str(selector)
		)
		assert_eq(
			str(query.output_entries[0].path),
			server_path
		)
		for key: String in ["output_digest", "options_digest"]:
			assert_eq(
				GFVariantData.get_option_string(query, key),
				GFVariantData.get_option_string(published, key)
			)


func test_manifest_rejects_ambiguous_and_invalid_selections_before_using_default_output() -> void:
	var profile: GFConfigPipelineProfile = _language_profile()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	for selector: Dictionary in [
		{},
		{ "targets": "client,server" },
		{ "target": "missing" },
		{ "targets": "missing" },
		{ "targets": "client,client" },
		{ "target": "client", "targets": "client" },
		{ "targets": "client," },
		{ "targets": [] },
		{
			"targets": [false],
		},
	]:
		var query: Dictionary = helper.make_manifest(
			"",
			profile,
			selector
		)
		var scan: Dictionary = query.scan_report
		assert_false(
			GFVariantData.get_option_bool(scan, "success"),
			str(selector)
		)
		assert_false(GFVariantData.get_option_string(scan, "error_code").is_empty())
		assert_true(GFVariantData.get_option_array(query, "output_entries").is_empty())
		for key: String in [
			"output_digest",
			"options_digest",
			"manifest_digest",
		]:
			assert_eq(
				GFVariantData.get_option_string(query, key),
				""
			)


func _language_profile() -> GFConfigPipelineProfile:
	const Profile = preload("fixtures/consumer_reader_profile.gd")
	var profile: GFConfigPipelineProfile = Profile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var _author_dir: Error = DirAccess.make_dir_recursive_absolute(profile.input_roots[0])
	var prefix: String = "consumer-reader-" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = profile.input_roots[0].path_join(prefix + ".csv")
	_reader_files.append(source.source_path)
	var file: FileAccess = FileAccess.open(source.source_path, FileAccess.WRITE)
	assert_true(file.store_string("id,en,fr\n1,Apple,Pomme\n"))
	file.close()
	source.schema = _schema(
		&"items",
		[
			"id",
			"name",
			"secret",
		]
	)
	source.schema.columns[1].value_type = GFConfigTableColumn.ValueType.STRING
	source.schema.coerce_values = true
	profile.sources = [source]
	profile.default_consumer_target = &"client"
	for id: String in ["client", "server"]:
		var target: GFConfigPipelineConsumerTarget = _target()
		target.target_id = StringName(id)
		target.output_path = profile.generated_root.path_join(prefix + id + ".res")
		target.visible_fields = {
			"items": ["id", "name"],
		}
		_reader_files.append(target.output_path)
		profile.consumer_targets.append(target)
	return profile


func _check_projection(result: Dictionary, expected_name: String) -> void:
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	var author: GFConfigPipelineIR = result.get("author_ir")
	var database: GFConfigDatabaseResource = result.get("database")
	assert_not_null(author)
	assert_not_null(database)
	if author != null and database != null:
		var read_rows: GFConfigIRReadResult = author.get_table(&"items").get_records()
		assert_true(read_rows.success, read_rows.error)
		var checked_rows: Array[Dictionary] = read_rows.value
		assert_eq(
			checked_rows,
			[
				{
					"id": 1,
					"name": expected_name,
					"secret": 99,
				},
			]
		)
		assert_eq(
			database.get_table_resource(&"items").records,
			[
				{ "id": 1, "name": expected_name },
			]
		)


func _check_language_file(path: String, expected_name: String) -> void:
	var database: GFConfigDatabaseResource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	) as GFConfigDatabaseResource
	assert_not_null(database)
	if database != null:
		assert_eq(
			database.get_table_resource(&"items").records,
			[
				{ "id": 1, "name": expected_name },
			]
		)


func _schema(table: StringName, names: PackedStringArray) -> GFConfigTableSchema:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = table
	for field_name: String in names:
		var column: GFConfigTableColumn = GFConfigTableColumn.new()
		column.field_name = StringName(field_name)
		column.value_type = GFConfigTableColumn.ValueType.INT
		schema.columns.append(column)
	return schema


func _ir(schemas: Array[GFConfigTableSchema]) -> GFConfigPipelineIR:
	var result: GFConfigPipelineIR = GFConfigPipelineIR.create()
	for schema: GFConfigTableSchema in schemas:
		assert_true(
			GFVariantData.get_option_bool(
				result.add_table(
					GFConfigPipelineTableIR.create(
						schema.table_name,
						"",
						&"json",
						[],
						schema
					)
				),
				"success"
			)
		)
	assert_true(
		GFVariantData.get_option_bool(
			result.seal(),
			"success"
		)
	)
	return result


func _target() -> GFConfigPipelineConsumerTarget:
	var result: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	result.target_id = &"client"
	result.root_tables = ["items"]
	result.visible_fields = {
		"items": PackedStringArray(["id"]),
	}
	result.output_path = "user://client.tres"
	return result
