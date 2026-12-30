@tool
extends GutTest


const DIFF_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline_diff.gd")
const SESSION_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_session.gd")
var _paths: PackedStringArray = []


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _TEST_GF_CONFIG_PIPELINE_DIFF_UNIT: Array[StringName] = [&"StampedPipeline", &"TrackedPipeline"]


# --- Godot 生命周期方法 ---

func before_each() -> void:
	var _author_dir: Error = DirAccess.make_dir_recursive_absolute("user://gf-author")


func after_each() -> void:
	for path: String in _paths:
		if FileAccess.file_exists(path):
			var _removed: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_paths.clear()


func test_diff_uses_exact_ids_ignores_order_and_reports_field_names() -> void:
	var before: GFConfigPipelineIR = _ir(
		[
			{ "id": 9007199254740993, "name": "old" },
			{ "id": 2, "name": "same" },
			{ "id": 3, "name": "removed" },
		]
	)
	var after: GFConfigPipelineIR = _ir(
		[
			{ "id": 2, "name": "same" },
			{ "id": 9007199254740993, "name": "new" },
			{ "id": 4, "name": "added" },
		]
	)
	var result: Dictionary = DIFF_SCRIPT.compare(before, after)
	assert_true(GFVariantData.get_option_bool(result, "success"))
	var tables: Array = result["tables"]
	assert_eq(
		tables.size(),
		1
	)
	var table: Dictionary = tables[0]
	assert_false(GFVariantData.get_option_bool(table, "schema_changed"))
	assert_eq(
		GFVariantData.get_option_string(table, "record_comparison"),
		"complete"
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(table, "added"),
		PackedStringArray(["2:4"])
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(table, "removed"),
		PackedStringArray(["2:3"])
	)
	assert_eq(
		GFVariantData.get_option_array(table, "changed"),
		[
			{
				"id": "2:9007199254740993",
				"fields": PackedStringArray(["name"]),
			},
		]
	)
	assert_false(JSON.stringify(result).contains('"old"'))
	assert_false(JSON.stringify(result).contains('"new"'))
	assert_eq(
		GFVariantData.get_option_array(
			DIFF_SCRIPT.compare(after, after),
			"tables"
		),
		[]
	)


func test_unstable_identity_is_unknown_and_budget_exhaustion_fails() -> void:
	var ir: GFConfigPipelineIR = _ir(
		[
			{ "id": 1, "name": "a" },
			{ "id": 1, "name": "b" },
		]
	)
	var result: Dictionary = DIFF_SCRIPT.compare(ir, ir)
	assert_true(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(result["tables"][0]),
			"record_comparison"
		),
		"unknown"
	)
	assert_false(
		GFVariantData.get_option_bool(
			DIFF_SCRIPT.compare(
				null,
				_ir(
					[
						{ "id": 1, "name": "a" },
					]
				),
				[],
				{
					"work_limits": { "max_work_units": 1 },
				}
			),
			"success"
		)
	)


func test_reference_impact_uses_both_declarations_and_empty_dependent_tables() -> void:
	var before: GFConfigPipelineIR = _ir(
		[
			{ "id": 1, "name": "old" },
		],
		true
	)
	var after: GFConfigPipelineIR = _ir(
		[
			{ "id": 1, "name": "new" },
		],
		true
	)
	var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	target.target_id = &"client"
	target.root_tables = ["owners"]
	target.visible_fields = {
		"owners": ["id", "name"],
		"items": ["id", "name"],
	}
	var result: Dictionary = DIFF_SCRIPT.compare(
		before,
		after,
		[target]
	)
	assert_true(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		GFVariantData.get_option_packed_string_array(result, "affected_tables"),
		PackedStringArray(["items", "owners"])
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(result, "affected_targets"),
		PackedStringArray(["client"])
	)


func test_runner_and_cli_diff_require_baseline_and_write_nothing() -> void:
	var old_profile: String = _profile_path("id,name\n1,old\n")
	var new_profile: String = _profile_path("id,name\n1,new\n2,added\n")
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	assert_false(
		GFVariantData.get_option_bool(
			runner.diff_profile_path(new_profile),
			"success"
		)
	)
	var result: Dictionary = runner.diff_profile_path(
		new_profile,
		{ "baseline_profile": old_profile }
	)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result)
	)
	assert_false(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(result["input_capture"]),
			"digest"
		).is_empty()
	)
	assert_eq(
		GFVariantData.get_option_packed_string_array(
			GFVariantData.as_dictionary(result["diff_report"]["tables"][0]),
			"added"
		),
		PackedStringArray(["2:2"])
	)
	var command: GFConfigPipelineCommand = GFConfigPipelineCommand.new()
	var cli: Dictionary = command.run(
		[
			"--profile",
			new_profile,
			"--operation",
			"diff",
			"--baseline-profile",
			old_profile,
		]
	)
	assert_true(
		GFVariantData.get_option_bool(cli, "success"),
		str(cli.get("error"))
	)
	assert_false(FileAccess.file_exists(new_profile + ".output.tres"))
	assert_false(FileAccess.file_exists(old_profile + ".output.tres"))


func test_cli_target_and_inspect_match_projected_tables() -> void:
	var path: String = _profile_path("id,name\n1,label\n", true)
	var command: GFConfigPipelineCommand = GFConfigPipelineCommand.new()
	var result: Dictionary = command.run(
		[
			"--profile",
			path,
			"--operation",
			"inspect",
			"--target",
			"client",
		]
	)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	if not GFVariantData.get_option_bool(result, "success"):
		return
	var runner: Dictionary = result["runner_result"]
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.as_dictionary(runner["schema_report"]),
			"table_count"
		),
		1
	)
	assert_eq(
		GFVariantData.get_option_array(
			GFVariantData.as_dictionary(runner["schema_report"]["tables"][0]["schema"]),
			"columns"
		).size(),
		1
	)
	assert_false(FileAccess.file_exists("user://gf-output/" + path.get_file() + ".output.tres"))


func test_session_revalidates_edited_rows_after_preview() -> void:
	var path: String = _profile_path("id,name\n1,old\n")
	var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
	assert_true(session.load_profile(path))
	assert_true(
		GFVariantData.get_option_bool(
			session.run_operation(
				"export",
				{ "dry_run": true }
			),
			"success"
		)
	)
	var source: String = session.get_profile().sources[0].source_path
	assert_eq(
		DirAccess.remove_absolute(source),
		OK
	)
	var blocked: Dictionary = session.run_operation("export", {})
	assert_false(GFVariantData.get_option_bool(blocked, "success"))
	assert_false(FileAccess.file_exists("user://gf-output/" + path.get_file() + ".output.tres"))
	_write(source, "id,name\n1,fixed\n")
	assert_true(
		GFVariantData.get_option_bool(
			session.run_operation("export", {}),
			"success"
		)
	)
	assert_true(FileAccess.file_exists("user://gf-output/" + path.get_file() + ".output.tres"))


func test_export_does_not_bypass_preview_credential() -> void:
	var path: String = _profile_path("id,name\n1,old\n")
	var manifest_path: String = "user://gf-output/" + path.get_file() + ".manifest.json"
	var _tracked: bool = _paths.append(manifest_path)
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	var options: Dictionary = { "write_manifest": true, "manifest_path": manifest_path }
	assert_true(
		GFVariantData.get_option_bool(
			runner.export_profile_path(path, options),
			"success"
		)
	)
	options["expected_input_digest"] = "stale-preview"
	assert_false(
		GFVariantData.get_option_bool(
			runner.export_profile_path(path, options),
			"success"
		)
	)


func test_preview_then_edit_exports_current_inputs_in_session_and_worker() -> void:
	for background: bool in [false, true]:
		var path: String = _profile_path("id,name\n1,old\n", true)
		var profile: GFConfigPipelineProfile = _load_saved_profile(path)
		var input: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
		var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
		assert_true(session.load_profile(path))
		var options: Dictionary = {
			"dry_run": true,
			"targets": "client",
			"background": background,
		}
		var preview: Dictionary = await _session_export(session, options)
		assert_true(
			GFVariantData.get_option_bool(preview, "success"),
			str(preview.get("error"))
		)
		assert_true(GFVariantData.get_option_bool(preview, "dry_run"))
		assert_false(FileAccess.file_exists(profile.output_path))
		assert_false(session.make_arguments("export", {}).has("--expected-input-digest"))
		_write(
			profile.sources[0].source_path,
			"id,name\n2,ChangedAfterPreview\n"
		)
		options["dry_run"] = false
		options["expected_input_digest"] = input.digest
		var stale: Dictionary = await _session_export(session, options)
		assert_false(GFVariantData.get_option_bool(stale, "success"))
		assert_false(FileAccess.file_exists(profile.output_path))
		var _removed: bool = options.erase("expected_input_digest")
		var exported: Dictionary = await _session_export(session, options)
		assert_true(
			GFVariantData.get_option_bool(exported, "success"),
			str(exported.get("error"))
		)
		if FileAccess.file_exists(profile.output_path):
			var database: GFConfigDatabaseResource = _load_exported_database(profile.output_path)
			assert_true(database.get_table_resource(&"items").has_record(2))
			assert_false(database.get_table_resource(&"items").has_record(1))
		else:
			fail_test("Missing exported database")


func _session_export(session: SESSION_SCRIPT, options: Dictionary) -> Dictionary:
	if not GFVariantData.get_option_bool(options, "background"):
		return session.run_operation("export", options)
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var job: Job = Job.new()
	if not job.start(session.make_arguments("export", options)):
		fail_test("Worker did not start")
		return {}
	var deadline: int = Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		var result: Dictionary = job.poll()
		if not result.is_empty():
			session.adopt_export_result(result, job._delivery.input_receipt)
			return result
	job.cancel()
	fail_test("Worker did not finish")
	return {}


func test_input_capture_includes_dictionary_tail_and_blocks_stale_export() -> void:
	var profile: GFConfigPipelineProfile = _input_profile()
	for index: int in range(4097):
		profile.metadata["k%05d" % index] = index
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var before: Dictionary = helper.capture_inputs(profile)
	assert_true(GFVariantData.get_option_bool(before, "success"))
	profile.metadata["k04096"] = -1
	var after: Dictionary = helper.capture_inputs(profile)
	assert_true(GFVariantData.get_option_bool(after, "success"))
	assert_ne(
		GFVariantData.get_option_string(before, "profile_digest"),
		GFVariantData.get_option_string(after, "profile_digest")
	)
	assert_ne(
		GFVariantData.get_option_string(before, "digest"),
		GFVariantData.get_option_string(after, "digest")
	)
	assert_eq(
		GFVariantData.get_option_string(before, "source_digest"),
		GFVariantData.get_option_string(after, "source_digest")
	)
	var result: Dictionary = GFConfigPipeline.new().export_profile(
		profile,
		{ "expected_input_digest": before["digest"] }
	)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_false(FileAccess.file_exists(profile.output_path))


func test_input_capture_includes_array_and_packed_array_tails() -> void:
	var profile: GFConfigPipelineProfile = _input_profile()
	var values: Array[int] = []
	for index: int in range(4097):
		values.append(index)
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	for items: Variant in [values, PackedInt32Array(values)]:
		profile.metadata = { "items": items }
		var before: Dictionary = helper.capture_inputs(profile)
		assert_true(GFVariantData.get_option_bool(before, "success"))
		profile.metadata["items"][4096] = -1
		var after: Dictionary = helper.capture_inputs(profile)
		assert_true(GFVariantData.get_option_bool(after, "success"))
		assert_ne(
			GFVariantData.get_option_string(before, "digest"),
			GFVariantData.get_option_string(after, "digest")
		)


func test_input_capture_rejects_declarations_exceeding_digest_budget() -> void:
	var profile: GFConfigPipelineProfile = _input_profile()
	profile.metadata = { "large": "x".repeat(4 * 1024 * 1024) }
	var captured: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
	assert_false(GFVariantData.get_option_bool(captured, "success"))
	assert_eq(
		GFVariantData.get_option_string(captured, "digest"),
		""
	)
	assert_false(GFVariantData.get_option_string(captured, "error").is_empty())
	assert_false(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(captured, "scan_report"),
			"success"
		)
	)


func test_default_json_tracks_the_last_schema_default() -> void:
	for size: int in [4096, 4097]:
		var profile: GFConfigPipelineProfile = _input_profile()
		var source: GFConfigPipelineTableSource = profile.sources[0]
		_write(source.source_path, "id\n1\n")
		var column: GFConfigTableColumn = source.schema.columns[1]
		column.field_name = &"values"
		column.value_type = GFConfigTableColumn.ValueType.ARRAY
		column.default_value = range(size)
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = &"client"
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": ["id", "values"],
		}
		target.output_path = "user://gf-output/" + source.source_path.get_file() + ".json"
		target.output_format = &"json"
		profile.consumer_targets = [target]
		profile.default_consumer_target = target.target_id
		_paths.append_array([target.output_path, target.output_path + ".manifest.json"])
		var pipeline: GFConfigPipeline = profile.create_pipeline()
		var options: Dictionary = { "write_manifest": true }
		var first: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(first, "success"),
			str(first.get("error"))
		)
		assert_eq(
			_json_tail(target.output_path),
			size - 1
		)
		column.default_value[size - 1] = -1
		var updated: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(updated, "success"),
			str(updated.get("error"))
		)
		assert_eq(
			_json_tail(target.output_path),
			-1
		)
		var incremental_sha: String = FileAccess.get_sha256(target.output_path)
		var repeat_export: Dictionary = pipeline.export_profile(profile, options)
		assert_true(GFVariantData.get_option_bool(repeat_export, "success"))
		var forced: Dictionary = pipeline.export_profile(profile)
		assert_true(
			GFVariantData.get_option_bool(forced, "success"),
			str(forced.get("error"))
		)
		assert_eq(
			FileAccess.get_sha256(target.output_path),
			incremental_sha
		)


func _json_tail(path: String) -> int:
	if not FileAccess.file_exists(path):
		fail_test("Missing output at " + path)
		return -2
	var data: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(FileAccess.get_file_as_string(path)))
	var tables: Array = GFVariantData.get_option_array(data, "tables")
	if not tables.is_empty():
		var rows: Array = GFVariantData.get_option_array(
			GFVariantData.as_dictionary(tables[0]),
			"records"
		)
		if not rows.is_empty():
			var values: Array = GFVariantData.get_option_array(
				GFVariantData.as_dictionary(rows[0]),
				"values"
			)
			if not values.is_empty():
				return GFVariantData.to_exact_int(
					values.back(),
					-2
				)
	fail_test("No exported values at " + path)
	return -2


func test_manifest_identity_covers_effective_option_tails_and_rejects_partial_digests() -> void:
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var profile: GFConfigPipelineProfile = _input_profile()
	var values: Array = range(4097)
	var options: Dictionary = {
		"metadata": { "values": values },
	}
	var original: Dictionary = helper.make_manifest(
		"",
		profile,
		options
	)
	values[4096] = -1
	var updated: Dictionary = helper.make_manifest(
		"",
		profile,
		options
	)
	assert_true(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(original, "scan_report"),
			"success"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(updated, "scan_report"),
			"success"
		)
	)
	assert_ne(
		GFVariantData.get_option_string(original, "options_digest"),
		GFVariantData.get_option_string(updated, "options_digest")
	)
	assert_eq(
		GFVariantData.get_option_string(original, "profile_digest"),
		GFVariantData.get_option_string(updated, "profile_digest")
	)
	var path: String = profile.output_path + ".manifest.json"
	var _added: bool = _paths.append(path)
	assert_true(
		GFVariantData.get_option_bool(
			helper.save_manifest(path, updated),
			"success"
		)
	)
	var healthy_sha: String = FileAccess.get_sha256(path)
	options["metadata"]["values"] = "x".repeat(4 * 1024 * 1024)
	var refused: Dictionary = helper.make_manifest(
		"",
		profile,
		options
	)
	assert_false(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(refused, "scan_report"),
			"success"
		)
	)
	assert_eq(
		GFVariantData.get_option_string(refused, "options_digest"),
		""
	)
	assert_false(
		GFVariantData.get_option_bool(
			helper.save_manifest(path, refused),
			"success"
		)
	)
	assert_eq(
		FileAccess.get_sha256(path),
		healthy_sha
	)


func test_worker_and_direct_dock_show_the_same_target_warning_location() -> void:
	var profile: GFConfigPipelineProfile = preload("fixtures/target_warning_profile.gd").new()
	var path: String = _profile_path(
		"id,name\n1,LongPotion\n",
		true,
		profile
	)
	profile.consumer_targets[0].visible_fields = {
		"items": ["id", "name"],
	}
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
	assert_true(session.load_profile(path))
	const Dock = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_dock.gd")
	var dock: Dock = add_child_autofree(Dock.new())
	var tree: Tree = dock.find_child(
		"Issues",
		true,
		false
	)
	for background: bool in [false, true]:
		var result: Dictionary = await _session_export(
			session,
			{ "targets": "client", "background": background }
		)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		dock.call("_show_result", result)
		var item: TreeItem = tree.get_root().get_first_child()
		var found: bool = false
		while item != null:
			var issue: Dictionary = GFVariantData.as_dictionary(item.get_metadata(0))
			if GFVariantData.get_option_string(issue, "kind") == "consumer_name":
				found = true
				assert_eq(
					str(issue.get("table_name")),
					"items"
				)
				assert_eq(
					item.get_text(1),
					profile.sources[0].source_path + ":2:2 · name"
				)
				assert_eq(
					item.get_text(2),
					"Name exceeds 6 characters"
				)
				var message: Dictionary = GFVariantData.get_option_dictionary(issue, "message_diagnostic")
				assert_eq(
					GFVariantData.get_option_string(message, "id"),
					"test.name_budget"
				)
				assert_eq(
					GFVariantData.get_option_dictionary(message, "integer_arguments"),
					{ "0": "6" }
				)
			item = item.get_next()
		assert_true(found, "Expected the client warning")


func test_native_resource_default_changes_input_credential_and_preserves_prior_output() -> void:
	var profile: GFConfigPipelineProfile = _input_profile()
	var source: GFConfigPipelineTableSource = profile.sources[0]
	_write(source.source_path, "id\n1\n")
	var column: GFConfigTableColumn = source.schema.columns[1]
	column.field_name = &"shape"
	column.value_type = GFConfigTableColumn.ValueType.ANY
	var shape: RectangleShape2D = RectangleShape2D.new()
	shape.size = Vector2(3, 7)
	column.default_value = shape
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var before: Dictionary = helper.capture_inputs(profile)
	assert_true(GFVariantData.get_option_bool(before, "success"))
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var options: Dictionary = { "expected_input_digest": before.get("digest") }
	var preview: Dictionary = pipeline.export_profile(
		profile,
		options.merged({ "dry_run": true })
	)
	assert_true(GFVariantData.get_option_bool(preview, "success"))
	var preview_database: GFConfigDatabaseResource = preview.get("database")
	assert_not_null(preview_database)
	if preview_database != null:
		var preview_shape: RectangleShape2D = preview_database.get_table_resource(&"items").records[0].get("shape")
		assert_eq(
			preview_shape.size,
			Vector2(3, 7)
		)
	assert_false(FileAccess.file_exists(profile.output_path))
	var first: Dictionary = pipeline.export_profile(profile, options)
	assert_true(
		GFVariantData.get_option_bool(first, "success"),
		str(first.get("error"))
	)
	var healthy: String = FileAccess.get_sha256(profile.output_path)
	shape.size = Vector2(300, 700)
	var after: Dictionary = helper.capture_inputs(profile)
	assert_true(GFVariantData.get_option_bool(after, "success"))
	assert_ne(
		GFVariantData.get_option_string(before, "digest"),
		GFVariantData.get_option_string(after, "digest")
	)
	var stale: Dictionary = pipeline.export_profile(profile, options)
	assert_false(GFVariantData.get_option_bool(stale, "success"))
	assert_eq(
		FileAccess.get_sha256(profile.output_path),
		healthy
	)
	var current: Dictionary = pipeline.export_profile(
		profile,
		{ "expected_input_digest": after.get("digest") }
	)
	assert_true(
		GFVariantData.get_option_bool(current, "success"),
		str(current.get("error"))
	)
	var database: GFConfigDatabaseResource = _load_exported_database(profile.output_path)
	var record: Dictionary = database.get_table_resource(&"items").records[0]
	var saved: Variant = record.get("shape")
	assert_true(saved is RectangleShape2D)
	if saved is RectangleShape2D:
		var exported_shape: RectangleShape2D = saved
		assert_eq(exported_shape.size, shape.size)


func test_resource_container_declarations_reject_old_credentials_at_every_level() -> void:
	var integers: Array[int] = [1, 2]
	var plain_array: Array = [1, 2]
	var typed_map: Dictionary[String, int] = { "x": 1 }
	var plain_map: Dictionary = { "x": 1 }
	for mode: String in [
		"array",
		"dictionary",
		"nested_value",
		"nested_key",
	]:
		var profile: GFConfigPipelineProfile = _input_profile()
		_write(
			profile.sources[0].source_path,
			"id\n1\n"
		)
		var column: GFConfigTableColumn = profile.sources[0].schema.columns[1]
		column.value_type = GFConfigTableColumn.ValueType.ANY
		var item: Resource = Resource.new()
		column.default_value = item
		var pipeline: GFConfigPipeline = profile.create_pipeline()
		var first: String = ""
		var healthy: String = ""
		for typed: bool in [true, false]:
			var array: Array = plain_array
			var dictionary: Dictionary = plain_map
			if typed:
				array = integers
				dictionary = typed_map
			match mode:
				"array":
					item.set_meta("values", array)
				"dictionary":
					item.set_meta("values", dictionary)
				"nested_value":
					item.set_meta(
						"values",
						{
							"outer": [dictionary],
						}
					)
				"nested_key":
					item.set_meta(
						"values",
						{ array: "value" }
					)
			var capture: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
			assert_true(
				GFVariantData.get_option_bool(capture, "success"),
				mode
			)
			var digest: String = GFVariantData.get_option_string(capture, "digest")
			if not typed:
				assert_ne(
					digest,
					first,
					mode
				)
				var rejected: Dictionary = pipeline.export_profile(
					profile,
					{ "expected_input_digest": first }
				)
				assert_false(
					GFVariantData.get_option_bool(rejected, "success"),
					mode
				)
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					healthy,
					mode
				)
			var exported: Dictionary = pipeline.export_profile(
				profile,
				{ "expected_input_digest": digest }
			)
			assert_true(
				GFVariantData.get_option_bool(exported, "success"),
				mode
			)
			var database: GFConfigDatabaseResource = _load_exported_database(profile.output_path)
			if database == null:
				return
			var loaded: Resource = database.get_table_resource(&"items").records[0].get(column.field_name)
			var value: Variant = loaded.get_meta("values")
			if mode == "nested_key":
				var keyed: Dictionary = value
				value = keyed.keys()[0]
			if mode == "array" or mode == "nested_key":
				var loaded_array: Array = value
				assert_eq(
					loaded_array.get_typed_builtin(),
					TYPE_INT if typed else TYPE_NIL,
					mode
				)
			else:
				var loaded_map: Dictionary = value
				if mode == "nested_value":
					var children: Array = loaded_map["outer"]
					loaded_map = children[0]
				assert_eq(
					loaded_map.get_typed_key_builtin(),
					TYPE_STRING if typed else TYPE_NIL,
					mode
				)
				assert_eq(
					loaded_map.get_typed_value_builtin(),
					TYPE_INT if typed else TYPE_NIL,
					mode
				)
			first = digest
			healthy = FileAccess.get_sha256(profile.output_path)


func test_resource_script_and_array_type_invalidate_existing_input_credentials() -> void:
	for scripted: bool in [true, false]:
		var profile: GFConfigPipelineProfile = _input_profile()
		_write(
			profile.sources[0].source_path,
			"id\n1\n"
		)
		var column: GFConfigTableColumn = profile.sources[0].schema.columns[1]
		column.value_type = GFConfigTableColumn.ValueType.ANY
		var shape: RectangleShape2D = RectangleShape2D.new()
		var general: Array[Resource] = [shape]
		var specific: Array[RectangleShape2D] = [shape]
		var before: String = ""
		var raw_before: String = ""
		var healthy: String = ""
		for version: int in [10, 20]:
			if scripted:
				var script: GDScript = GDScript.new()
				script.source_code = "extends Resource\nfunc value() -> int:\n\treturn %d\n" % version
				assert_eq(
					script.reload(),
					OK
				)
				var item: Resource = script.new()
				column.default_value = item
				# 作者凭据仍区分脚本。含行为的源只能显式求值后再进入生成物。
				var raw: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
				assert_true(GFVariantData.get_option_bool(raw, "success"))
				var raw_digest: String = GFVariantData.get_option_string(raw, "digest")
				if version == 20:
					assert_ne(raw_digest, raw_before)
				raw_before = raw_digest
				var refused: Dictionary = profile.create_pipeline().export_profile(
					profile,
					{ "expected_input_digest": raw_digest }
				)
				assert_false(GFVariantData.get_option_bool(refused, "success"))
				if version == 20:
					assert_eq(
						FileAccess.get_sha256(profile.output_path),
						healthy
					)
				column.default_value = { "value": item.call("value") }
			elif version == 10:
				column.default_value = general
			else:
				column.default_value = specific
			var capture: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
			assert_true(GFVariantData.get_option_bool(capture, "success"))
			var digest: String = GFVariantData.get_option_string(capture, "digest")
			if version == 20:
				assert_ne(digest, before)
				var stale: Dictionary = profile.create_pipeline().export_profile(
					profile,
					{ "expected_input_digest": before }
				)
				assert_false(GFVariantData.get_option_bool(stale, "success"))
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					healthy
				)
			var current: Dictionary = profile.create_pipeline().export_profile(
				profile,
				{ "expected_input_digest": digest }
			)
			assert_true(GFVariantData.get_option_bool(current, "success"))
			var database: GFConfigDatabaseResource = _load_exported_database(profile.output_path)
			if database == null:
				return
			var value: Variant = database.get_table_resource(&"items").records[0].get(column.field_name)
			if scripted:
				var declaration: Dictionary = value
				var loaded_value: int = declaration.value
				assert_eq(loaded_value, version)
			else:
				var loaded: Array = value
				assert_eq(
					loaded.get_typed_class_name(),
					&"Resource" if version == 10 else &"RectangleShape2D"
				)
			before = digest
			healthy = FileAccess.get_sha256(profile.output_path)


func test_background_export_reads_saved_external_target_while_old_instance_is_held() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var path: String = _profile_path("id,name\n1,current\n", true)
	var profile: GFConfigPipelineProfile = _load_saved_profile(path)
	var target_path: String = path + ".target.tres"
	var old_output: String = "user://gf-output/" + path.get_file() + ".old.json"
	var fresh_output: String = "user://gf-output/" + path.get_file() + ".fresh.json"
	_paths.append_array(
		[
			target_path,
			old_output,
			fresh_output,
		]
	)
	var external: GFConfigPipelineConsumerTarget = profile.consumer_targets[0].duplicate_target()
	external.output_path = old_output
	external.output_format = &"json"
	assert_eq(
		ResourceSaver.save(external, target_path),
		OK
	)
	var held: GFConfigPipelineConsumerTarget = ResourceLoader.load(target_path)
	profile.consumer_targets = [held]
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var disk: GFConfigPipelineConsumerTarget = held.duplicate_target()
	disk.output_path = fresh_output
	assert_eq(
		ResourceSaver.save(disk, target_path),
		OK
	)
	assert_eq(held.output_path, old_output)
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
			]
		)
	)
	var deadline: int = Time.get_ticks_msec() + 30000
	var result: Dictionary = job.poll()
	while result.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		result = job.poll()
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	assert_true(FileAccess.file_exists(fresh_output))
	assert_false(FileAccess.file_exists(old_output))
	assert_eq(held.output_path, old_output)


func test_native_resource_with_unencodable_stored_state_cannot_issue_input_credential() -> void:
	var profile: GFConfigPipelineProfile = _input_profile()
	var shape: RectangleShape2D = RectangleShape2D.new()
	shape.set_meta(
		"opaque",
		Callable(self, "_input_profile")
	)
	profile.sources[0].schema.columns[1].default_value = shape
	var capture: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(profile)
	assert_false(GFVariantData.get_option_bool(capture, "success"))
	assert_eq(
		GFVariantData.get_option_string(capture, "digest"),
		""
	)


func _input_profile() -> GFConfigPipelineProfile:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = (
		"user://gf-author/gf_input_capture_%d_%d.csv"
		% [Time.get_ticks_usec(), _paths.size()]
	)
	source.schema = _schema(&"items")
	profile.sources = [source]
	profile.output_path = "user://gf-output/" + source.source_path.get_file() + ".output.tres"
	_paths.append_array([source.source_path, profile.output_path])
	_write(source.source_path, "id,name\n1,item\n")
	return profile


func _ir(rows: Array[Dictionary], with_dependents: bool = false) -> GFConfigPipelineIR:
	var result: GFConfigPipelineIR = GFConfigPipelineIR.create(&"db")
	assert_true(
		GFVariantData.get_option_bool(
			result.add_table(
				GFConfigPipelineTableIR.create(
					&"items",
					"",
					&"json",
					rows,
					_schema(&"items")
				)
			),
			"success"
		)
	)
	if with_dependents:
		var owner_schema: GFConfigTableSchema = _schema(&"owners")
		var ref: GFConfigTableReference = GFConfigTableReference.new()
		ref.source_fields = ["id"]
		ref.target_table_name = &"items"
		owner_schema.references = [ref]
		assert_true(
			GFVariantData.get_option_bool(
				result.add_table(
					GFConfigPipelineTableIR.create(
						&"owners",
						"",
						&"json",
						[],
						owner_schema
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


func _schema(table_name: StringName) -> GFConfigTableSchema:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = table_name
	schema.coerce_values = true
	for field: String in ["id", "name"]:
		var column: GFConfigTableColumn = GFConfigTableColumn.new()
		column.field_name = StringName(field)
		column.value_type = GFConfigTableColumn.ValueType.INT if field == "id" else GFConfigTableColumn.ValueType.STRING
		schema.columns.append(column)
	return schema


func _profile_path(
	csv: String,
	with_target: bool = false,
	profile: GFConfigPipelineProfile = null
) -> String:
	var path: String = (
		"user://gf-author/gf_diff_%d_%d.tres"
		% [Time.get_ticks_usec(), _paths.size()]
	)
	if profile == null:
		profile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = path + ".csv"
	source.schema = _schema(&"items")
	profile.sources = [source]
	profile.output_path = "user://gf-output/" + path.get_file() + ".output.tres"
	if with_target:
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = &"client"
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": ["id"],
		}
		target.output_path = profile.output_path
		profile.consumer_targets = [target]
	_paths.append_array(
		[
			path,
			source.source_path,
			profile.output_path,
		]
	)
	_write(source.source_path, csv)
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	return path


func _load_saved_profile(path: String) -> GFConfigPipelineProfile:
	var resource: Resource = ResourceLoader.load(path)
	if resource is GFConfigPipelineProfile:
		return resource
	fail_test("Expected a saved Profile at " + path)
	return null


func _load_exported_database(path: String) -> GFConfigDatabaseResource:
	var resource: Resource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	if resource is GFConfigDatabaseResource:
		return resource
	fail_test("Expected an exported database at " + path)
	return null


func _write(path: String, content: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	if file != null:
		var _written: bool = file.store_string(content)
		file.close()


class StampedPipeline extends GFConfigPipeline:
	var stamp: String = "A"

	# 明确源码范围，但不提供实现版本和配置键，继续覆盖不可复用的实现。
	func get_implementation_descriptor() -> Dictionary:
		return { "implementation_path": "res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_diff.gd" }


	func save_database(
		database: GFConfigDatabaseResource,
		output_path: String,
		options: Dictionary = {}
	) -> Dictionary:
		database.metadata["stamp"] = stamp
		return super.save_database(
			database,
			output_path,
			options
		)


class SecondPipeline extends StampedPipeline:
	func _init() -> void:
		stamp = "B"


class TrackedPipeline extends StampedPipeline:
	func get_implementation_descriptor() -> Dictionary:
		return {
			"implementation_path": "res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_diff.gd",
			"implementation_version": 1,
			"implementation_variant": "tracked",
			"configuration_key": stamp,
		}


func test_export_checks_actual_pipeline_before_reusing_database() -> void:
	var path: String = _profile_path("id,name\n1,first\n", true)
	var profile: GFConfigPipelineProfile = _load_saved_profile(path)
	var manifest: String = "user://gf-output/" + path.get_file() + ".manifest.json"
	var _added: bool = _paths.append(manifest)
	var options: Dictionary = {
		"targets": ["client"],
		"write_manifest": true,
		"manifest_path": manifest,
	}
	var tracked: TrackedPipeline = TrackedPipeline.new()
	var unknown: SecondPipeline = SecondPipeline.new()
	var implementations: Array[StampedPipeline] = [
		StampedPipeline.new(),
		unknown,
		unknown,
		tracked,
		tracked,
		tracked,
	]
	for i: int in implementations.size():
		var pipeline: StampedPipeline = implementations[i]
		if i == 5:
			tracked.stamp = "custom"
		var result: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		var database: GFConfigDatabaseResource = _load_exported_database(profile.output_path)
		assert_not_null(database)
		if database != null:
			assert_eq(
				GFVariantData.get_option_string(database.metadata, "stamp"),
				pipeline.stamp
			)


class AnonymousAccess extends GFConfigAccessGenerator:
	var symbol: String = ""

	func get_stage_descriptor() -> Dictionary:
		return { "implementation_path": "res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline_diff.gd" }


	func get_global_class_names(_output_path: String, _access_class_name: String) -> PackedStringArray:
		return PackedStringArray() if symbol.is_empty() else PackedStringArray([symbol])


	func build_source_with_report(
		schemas: Array,
		access_class_name: String = DEFAULT_CLASS_NAME,
		_provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
		_options: Dictionary = {}
	) -> Dictionary:
		var declaration: String = "" if symbol.is_empty() else "class_name " + symbol + "\n"
		return {
			"success": true,
			"source": declaration + "extends RefCounted\n\nstatic func requested_name() -> String:\n\treturn " + JSON.stringify(access_class_name) + "\n",
			"input_schema_count": schemas.size(),
			"source_map": [],
			"error": "",
			"emitted_schema_count": schemas.size(),
			"skipped_schema_count": 0,
			"issues": [],
		}


func test_generator_can_declare_anonymous_or_fixed_symbols_per_output() -> void:
	var path: String = _profile_path("id,name\n1,first\n", true)
	var profile: GFConfigPipelineProfile = _load_saved_profile(path)
	var client: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	client.access_output_path = "user://gf-output/" + path.get_file() + ".gd"
	var server: GFConfigPipelineConsumerTarget = client.duplicate_target()
	server.target_id = &"server"
	server.access_output_path = "user://gf-output/" + path.get_file() + ".server.gd"
	server.output_path = "user://gf-output/" + path.get_file() + ".server.tres"
	profile.consumer_targets.append(server)
	_paths.append_array(
		[
			client.access_output_path,
			server.access_output_path,
			server.output_path,
		]
	)
	var generator: AnonymousAccess = AnonymousAccess.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		null,
		null,
		generator
	)
	generator.symbol = "SharedGlobalAccess"
	client.access_class_name = "First"
	server.access_class_name = "Second"
	var collision: Dictionary = pipeline.export_profile(profile)
	assert_false(GFVariantData.get_option_bool(collision, "success"))
	assert_string_contains(
		GFVariantData.get_option_string(collision, "error"),
		"duplicate_access_class_name"
	)
	assert_false(FileAccess.file_exists(client.output_path))
	assert_false(FileAccess.file_exists(server.access_output_path))
	generator.symbol = ""
	client.access_class_name = ""
	server.access_class_name = ""
	var exported: Dictionary = pipeline.export_profile(profile)
	assert_true(
		GFVariantData.get_option_bool(exported, "success"),
		str(exported.get("error"))
	)
	for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
		var script: GDScript = ResourceLoader.load(
			target.access_output_path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE
		) as GDScript
		assert_not_null(script)
		if script != null:
			assert_eq(
				script.reload(),
				OK
			)
			assert_eq(
				script.get_global_name(),
				&""
			)
			assert_eq(
				str(script.call(&"requested_name")),
				""
			)


func test_worker_reports_effective_preview_for_single_and_grouped_exports() -> void:
	for mode: String in [
		"top",
		"save",
		"access",
		"manifest",
		"inactive_manifest",
		"write",
		"mixed",
	]:
		var profile: GFConfigPipelineProfile = preload("fixtures/manifest_preview_profile.gd").new() if mode in [
			"manifest",
			"inactive_manifest",
			"mixed",
		] else GFConfigPipelineProfile.new()
		var path: String = _profile_path(
			"id,name\n1,test\n",
			true,
			profile
		)
		var client: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
		var manifest: String = profile.output_path + ".manifest.json"
		var _added: bool = _paths.append(manifest)
		var options: Dictionary = { "background": true }
		if mode in [
			"access",
			"top",
			"manifest",
		]:
			options["target"] = "client"
		if mode == "top":
			options["dry_run"] = true
		elif mode == "save":
			profile.save_options["dry_run"] = true
		elif mode == "access":
			profile.access_options["dry_run"] = true
		elif mode == "mixed":
			var server: GFConfigPipelineConsumerTarget = client.duplicate_target()
			server.target_id = &"server"
			server.output_path = "user://gf-output/" + path.get_file() + ".server.tres"
			profile.consumer_targets.append(server)
			_paths.append_array([server.output_path, server.output_path + ".manifest.json"])
		options["write_manifest"] = mode != "inactive_manifest"
		assert_eq(
			ResourceSaver.save(profile, path),
			OK
		)
		var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
		assert_true(session.load_profile(path))
		var result: Dictionary = await _session_export(session, options)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			mode + ": " + str(result.get("error"))
		)
		var preview: bool = mode not in [
			"write",
			"inactive_manifest",
			"mixed",
		]
		assert_eq(
			GFVariantData.get_option_bool(
				result,
				"dry_run",
				not preview
			),
			preview,
			mode
		)
		assert_eq(
			FileAccess.file_exists(client.output_path),
			mode in ["write", "inactive_manifest"],
			mode
		)
		assert_eq(
			FileAccess.file_exists(manifest),
			mode == "write",
			mode
		)
		if mode == "mixed":
			var targets: Dictionary = GFVariantData.get_option_dictionary(
				GFVariantData.get_option_dictionary(result, "runner_result"),
				"targets"
			)
			assert_true(
				GFVariantData.get_option_bool(
					GFVariantData.get_option_dictionary(targets, "client"),
					"dry_run"
				)
			)
			assert_false(
				GFVariantData.get_option_bool(
					GFVariantData.get_option_dictionary(targets, "server"),
					"dry_run"
				)
			)
			assert_true(FileAccess.file_exists(profile.consumer_targets[1].output_path))


func test_background_staging_keeps_destination_constraints_on_installed_artifacts() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var path: String = _profile_path("id,name\n1,old\n", true)
	var profile: GFConfigPipelineProfile = _load_saved_profile(path)
	var client: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	var folder: String = "user://gf-output/" + path.get_file() + ".generated"
	client.output_path = folder.path_join("items.json")
	client.output_format = &"json"
	client.visible_fields = {
		"items": ["id", "name"],
	}
	client.access_output_path = folder.path_join("access.gd")
	client.access_class_name = "ScopedAccess"
	var manifest: String = client.output_path + ".manifest.json"
	var options: Dictionary = {
		"target": "client",
		"write_manifest": true,
		"background": true,
	}
	var outputs: PackedStringArray = [
		client.output_path,
		client.access_output_path,
		manifest,
	]
	_paths.append_array(outputs)
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var initial: Dictionary = GFConfigPipeline.new().export_profile(profile, options)
	assert_true(GFVariantData.get_option_bool(initial, "success"))
	var old: Dictionary = {}
	for output: String in outputs:
		old[output] = FileAccess.get_file_as_string(output)
	var database_text: String = old[client.output_path]
	var access_text: String = old[client.access_output_path]
	var old_digest: String = database_text.sha256_text()
	_write(
		profile.sources[0].source_path,
		"id,name\n1,new\n"
	)
	for mode: String in [
		"root",
		"baseline",
		"both",
		"wrong_baseline",
		"wrong_root",
		"changed_before_install",
	]:
		for output: String in outputs:
			var original: String = old[output]
			_write(output, original)
		profile.save_options = {}
		profile.access_options = {}
		if mode != "baseline":
			profile.save_options["allowed_roots"] = [folder + ".elsewhere" if mode == "wrong_root" else folder]
			profile.access_options["allowed_roots"] = [folder]
		if mode != "root":
			profile.save_options["expected_previous_sha256"] = "wrong".sha256_text() if mode == "wrong_baseline" else old_digest
			profile.access_options["expected_previous_sha256"] = access_text.sha256_text()
		assert_eq(
			ResourceSaver.save(profile, path),
			OK
		)
		var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
		assert_true(session.load_profile(path))
		var accepted: bool = mode in [
			"root",
			"baseline",
			"both",
		]
		var sync_sha: String = ""
		if accepted:
			var sync: Dictionary = GFConfigPipeline.new().export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(sync, "success"),
				mode
			)
			assert_true(FileAccess.get_file_as_string(client.output_path).contains('"new"'))
			sync_sha = FileAccess.get_sha256(client.output_path)
			for output: String in outputs:
				var original: String = old[output]
				_write(output, original)
		assert_eq(
			FileAccess.get_sha256(client.output_path),
			old_digest
		)
		var job: Job = Job.new()
		assert_true(job.start(session.make_arguments("export", options)))
		var deadline: int = Time.get_ticks_msec() + 30000
		while OS.is_process_running(job.pid) and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		assert_true(FileAccess.file_exists(job.directory.path_join("result.json")))
		if mode == "changed_before_install":
			_write(
				client.output_path,
				database_text + " "
			)
		var before_install: String = FileAccess.get_sha256(client.output_path)
		var result: Dictionary = job.poll()
		assert_eq(
			GFVariantData.get_option_bool(
				result,
				"success",
				not accepted
			),
			accepted,
			mode + " " + GFVariantData.get_option_string(result, "error")
		)
		assert_eq(
			FileAccess.get_sha256(client.output_path),
			sync_sha if accepted else before_install,
			mode
		)
		if not accepted:
			if mode in ["wrong_baseline", "wrong_root"]:
				var error: String = GFVariantData.get_option_string(result, "error")
				assert_true(
					error.contains(client.output_path),
					error
				)
				assert_false(
					error.contains(job.directory),
					error
				)
				var log_text: String = FileAccess.get_file_as_string(job.directory.path_join("worker.log"))
				if mode == "wrong_root":
					assert_true(
						log_text.contains("config_pipeline.outside_allowed_roots"),
						log_text
					)
					assert_true(
						log_text.contains(client.output_path),
						log_text
					)
					assert_false(log_text.contains("generated_artifact_report.output_path_invalid"))
				else:
					assert_true(
						log_text.contains("generated_artifact_report.read_baseline_changed"),
						mode
					)
			for output: String in [client.access_output_path, manifest]:
				var original: String = old[output]
				assert_eq(
					FileAccess.get_sha256(output),
					original.sha256_text()
				)
			if mode == "changed_before_install":
				assert_eq(
					GFVariantData.get_option_string(result, "error"),
					"export_destination_changed"
				)
	for output: String in outputs:
		if FileAccess.file_exists(output):
			var _removed: Error = DirAccess.remove_absolute(output)
	var _folder_removed: Error = DirAccess.remove_absolute(folder)


func test_destroyed_workbenches_reclaim_staging_without_late_delivery() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	const Dock = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_dock.gd")
	var csv: String = "id,name\n"
	for index: int in 250:
		csv += (
			"%d,item%d\n"
			% [index, index]
		)
	var path: String = _profile_path(csv, true)
	var profile: GFConfigPipelineProfile = _load_saved_profile(path)
	var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	target.output_path = "user://gf-output/" + path.get_file() + ".json"
	target.output_format = &"json"
	var manifest: String = target.output_path + ".manifest.json"
	_paths.append_array([target.output_path, manifest])
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
	assert_true(session.load_profile(path))
	var options: Dictionary = {
		"target": "client",
		"write_manifest": true,
		"background": true,
	}
	var discarded: PackedStringArray = []
	for _attempt: int in 2:
		var job: Job = Job.new()
		assert_true(job.start(session.make_arguments("export", options)))
		var dock: Dock = Dock.new()
		add_child(dock)
		dock.set_process(false)
		dock._export_job = job
		var directory: String = job.directory
		var child_pid: int = job.pid
		var files: String = directory.path_join("files")
		var marker: String = directory.path_join("result.json")
		var deadline: int = Time.get_ticks_msec() + 30000
		while not FileAccess.file_exists(marker) and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		assert_true(FileAccess.file_exists(marker))
		assert_eq(
			DirAccess.get_directories_at(files).size(),
			2
		)
		for output: String in [target.output_path, manifest]:
			var staged: String = files.path_join(output.sha256_text()).path_join(output.get_file())
			assert_gt(
				FileAccess.get_file_as_bytes(staged).size(),
				0
			)
		var weak_job: WeakRef = weakref(job)
		job = null
		dock.free()
		assert_true(weak_job.get_ref() == null)
		assert_true(FileAccess.file_exists(directory.path_join("cancel")))
		deadline = Time.get_ticks_msec() + 5000
		while (
			(
				OS.is_process_running(child_pid)
				or DirAccess.dir_exists_absolute(files)
			)
			and Time.get_ticks_msec() < deadline
		):
			await get_tree().process_frame
		assert_false(OS.is_process_running(child_pid))
		assert_false(
			DirAccess.dir_exists_absolute(files),
			"Cancelled staging was reclaimed"
		)
		assert_false(FileAccess.file_exists(target.output_path))
		assert_false(FileAccess.file_exists(manifest))
		var _added: bool = discarded.append(files)
	var normal: Dictionary = await _session_export(session, options)
	assert_true(GFVariantData.get_option_bool(normal, "success"))
	assert_true(FileAccess.file_exists(target.output_path))
	assert_true(FileAccess.file_exists(manifest))
	for files: String in discarded:
		assert_false(DirAccess.dir_exists_absolute(files))


func test_releasing_unpolled_job_without_a_page_cleans_staging() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var path: String = _profile_path("id,name\n1,one\n", true)
	var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
	assert_true(session.load_profile(path))
	var job: Job = Job.new()
	assert_true(
		job.start(
			session.make_arguments(
				"export",
				{ "target": "client" }
			)
		)
	)
	var directory: String = job.directory
	var terminal: String = directory.path_join("result.json")
	var deadline: int = Time.get_ticks_msec() + 30000
	while not FileAccess.file_exists(terminal) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_true(FileAccess.file_exists(terminal))
	var files: String = directory.path_join("files")
	assert_true(DirAccess.dir_exists_absolute(files))
	job = null
	deadline = Time.get_ticks_msec() + 5000
	while DirAccess.dir_exists_absolute(files) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_true(FileAccess.file_exists(directory.path_join("cancel")))
	assert_false(DirAccess.dir_exists_absolute(files))
	assert_false(FileAccess.file_exists(session.get_profile().output_path))


func test_destroyed_workbench_leaves_live_writer_staging_until_exit() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	const Dock = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_dock.gd")
	var profile: GFConfigPipelineProfile = preload("fixtures/compiler_template_profile.gd").new()
	var path: String = _profile_path(
		"id,name\n1,one\n",
		true,
		profile
	)
	var client: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
	client.access_output_path = "user://gf-output/" + path.get_file() + ".gd"
	client.access_class_name = "WaitForStagingWriter"
	var template: String = profile.sources[0].source_path + ".template"
	var gate: String = template + ".wait"
	var entered: String = template + ".read"
	_paths.append_array(
		[
			client.access_output_path,
			template,
			gate,
			entered,
		]
	)
	_write(template, "test")
	_write(gate, "")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
	assert_true(session.load_profile(path))
	var job: Job = Job.new()
	assert_true(
		job.start(
			session.make_arguments(
				"export",
				{ "target": "client" }
			)
		)
	)
	var directory: String = job.directory
	var files: String = directory.path_join("files")
	var child_pid: int = job.pid
	var dock: Dock = Dock.new()
	add_child(dock)
	dock.set_process(false)
	dock._export_job = job
	var deadline: int = Time.get_ticks_msec() + 15000
	while not FileAccess.file_exists(entered) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_true(FileAccess.file_exists(entered))
	# 结果路径提前可见不代表生产者已经放弃写入权。
	var terminal: String = directory.path_join("result.json")
	_write(terminal, "{}")
	assert_true(job.poll().is_empty())
	assert_eq(
		DirAccess.remove_absolute(terminal),
		OK
	)
	var weak_job: WeakRef = weakref(job)
	job = null
	dock.free()
	assert_true(
		weak_job.get_ref() == null,
		"Cleanup must not retain the delivery object"
	)
	for _frame: int in 3:
		await get_tree().process_frame
	assert_true(OS.is_process_running(child_pid))
	assert_true(DirAccess.dir_exists_absolute(files))
	assert_eq(
		DirAccess.remove_absolute(gate),
		OK
	)
	deadline = Time.get_ticks_msec() + 15000
	while (
		(
			OS.is_process_running(child_pid)
			or DirAccess.dir_exists_absolute(files)
		)
		and Time.get_ticks_msec() < deadline
	):
		await get_tree().process_frame
	assert_false(OS.is_process_running(child_pid))
	assert_false(DirAccess.dir_exists_absolute(files))
	assert_false(FileAccess.file_exists(client.output_path))
	assert_false(FileAccess.file_exists(client.access_output_path))


func test_worker_artifacts_describe_only_final_delivery_for_both_selectors() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	for selector: String in ["target", "targets"]:
		var path: String = _profile_path("id,name\n1,first\n", true)
		var profile: GFConfigPipelineProfile = _load_saved_profile(path)
		var client: GFConfigPipelineConsumerTarget = profile.consumer_targets[0]
		client.output_format = &"json"
		client.output_path = "user://gf-output/" + path.get_file() + ".json"
		client.access_output_path = "user://gf-output/" + path.get_file() + ".gd"
		client.access_class_name = "DeliveryItems"
		var paths: Dictionary = {
			"save_result": client.output_path,
			"access_result": client.access_output_path,
			"manifest_result": client.output_path + ".manifest.json",
		}
		_paths.append_array(PackedStringArray(paths.values()))
		assert_eq(
			ResourceSaver.save(profile, path),
			OK
		)
		var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
		assert_true(session.load_profile(path))
		var options: Dictionary = { "write_manifest": true, "background": true }
		options[selector] = "client"
		for mode: String in [
			"reject",
			"install",
			"repeat",
			"edit",
		]:
			if mode == "edit":
				_write(
					profile.sources[0].source_path,
					"id,name\n3,last\n"
				)
			var job: Job = Job.new()
			assert_true(job.start(session.make_arguments("export", options)))
			var deadline: int = Time.get_ticks_msec() + 30000
			while OS.is_process_running(job.pid):
				if Time.get_ticks_msec() >= deadline:
					job.cancel()
					fail_test("Worker did not exit")
					return
				await get_tree().process_frame
			if mode == "reject":
				_write(
					profile.sources[0].source_path,
					"id,name\n2,next\n"
				)
			var result: Dictionary = job.poll()
			var accepted: bool = mode != "reject"
			assert_eq(
				GFVariantData.get_option_bool(
					result,
					"success",
					not accepted
				),
				accepted,
				selector + "/" + mode
			)
			if not accepted:
				assert_eq(
					GFVariantData.get_option_string(result, "error"),
					"stale_authoring_inputs"
				)
			var runner: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
			var report: Dictionary = runner if selector == "target" else GFVariantData.get_option_dictionary(
				GFVariantData.get_option_dictionary(runner, "targets"),
				"client"
			)
			if selector == "targets":
				assert_eq(
					GFVariantData.get_option_bool(
						report,
						"success",
						not accepted
					),
					accepted
				)
			for key: String in paths:
				var destination: String = paths[key]
				var artifact: Dictionary = GFVariantData.get_option_dictionary(report, key)
				assert_eq(
					GFVariantData.get_option_string(artifact, "path"),
					destination,
					selector + "/" + mode + "/" + key
				)
				assert_eq(
					GFVariantData.get_option_string(artifact, "output_path"),
					destination
				)
				assert_eq(
					GFVariantData.get_option_bool(
						artifact,
						"success",
						not accepted
					),
					accepted
				)
				var copied: bool = (
					mode == "install"
					or (
						mode == "edit"
						and key != "access_result"
					)
				)
				assert_eq(
					GFVariantData.get_option_bool(
						artifact,
						"written",
						not copied
					),
					copied
				)
				assert_eq(
					FileAccess.file_exists(destination),
					accepted
				)


func test_export_previews_keep_mode_and_ordinary_delivery_requires_staged_files() -> void:
	const Delivery = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_export_delivery.gd")
	var path: String = _profile_path("id,name\n1,healthy\n", true)
	var session: SESSION_SCRIPT = SESSION_SCRIPT.new()
	assert_true(session.load_profile(path))
	var database: String = session.get_profile().output_path
	var _added: bool = _paths.append(database + ".manifest.json")
	var options: Dictionary = {
		"target": "client",
		"write_manifest": true,
		"background": true,
	}
	var first: Dictionary = await _session_export(session, options)
	assert_true(GFVariantData.get_option_bool(first, "success"))
	var digest: String = FileAccess.get_sha256(database)
	options["dry_run"] = true
	for selector: String in ["target", "targets"]:
		var _removed: bool = options.erase("target")
		options[selector] = "client"
		var result: Dictionary = await _session_export(session, options)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			str(result.get("error"))
		)
		assert_true(GFVariantData.get_option_bool(result, "dry_run"))
		var run: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
		if selector == "targets":
			assert_true(
				GFVariantData.get_option_bool(
					GFVariantData.get_option_dictionary(
						GFVariantData.get_option_dictionary(run, "targets"),
						"client"
					),
					"dry_run"
				)
			)

	var delivery: Delivery = Delivery.new()
	delivery.prepare(
		session.make_arguments(
			"export",
			{ "target": "client" }
		),
		"user://gf-config/jobs/" + GFUuid.generate_v4()
	)
	var incomplete: Dictionary = delivery.finish(
		{
			"success": true,
			"exit_code": 0,
			"dry_run": false,
			"runner_result": { "targets": {} },
			"prepared_targets": [],
		}
	)
	assert_false(GFVariantData.get_option_bool(incomplete, "success"))
	assert_eq(
		GFVariantData.get_option_string(incomplete, "error"),
		"missing_staged_target"
	)
	assert_eq(
		FileAccess.get_sha256(database),
		digest
	)
