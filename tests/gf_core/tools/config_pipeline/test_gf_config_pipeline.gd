@tool

## 测试配置导表工具包的 CSV / JSON / XLSX 到 Resource 构建流程。
extends GutTest


# --- 常量 ---

## 编译代次标记。每次 GDScript 重编译都会创建新的只读数组。
## [br]
## @api private
const _TEST_GF_CONFIG_PIPELINE_UNIT: Array[StringName] = [
	&"AccessA",
	&"AccessB",
	&"PartialAccess",
	&"UntrackedAccess",
]

const _HOST_PATH: String = "res://tests/gf_core/tools/config_pipeline/test_gf_config_pipeline.gd"
const GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT = preload("res://tests/gf_core/support/gf_transient_gdscript_test_support.gd")
const GF_BOUNDED_ZIP_SUPPORT_SCRIPT = preload("res://addons/gf/extensions/archive/runtime/gf_bounded_zip_support.gd")
const GF_CONFIG_PIPELINE_COMMAND_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline_command.gd")
const GF_CONFIG_OUTPUT_PATH_POLICY_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_pipeline_output_path_policy.gd")
const GF_CONFIG_EXPORT_DIRECTORIES = preload("res://addons/gf/tools/config_pipeline/gf_config_export_directories.gd")
const GF_DIRECTORY_LINK_FIXTURE = preload("res://tests/gf_core/support/gf_test_directory_link_fixture.gd")


# --- 私有变量 ---

var _temporary_paths: Array[String] = []


# --- Godot 生命周期方法 ---

func before_each() -> void:
	var _author_dir: Error = DirAccess.make_dir_recursive_absolute("user://gf-author")
	assert_eq(
		DirAccess.make_dir_recursive_absolute("user://gf-output"),
		OK
	)
	_temporary_paths.clear()


func after_each() -> void:
	for path: String in _temporary_paths:
		var absolute_path: String = ProjectSettings.globalize_path(path)
		if FileAccess.file_exists(absolute_path):
			var _remove_file_result: Error = DirAccess.remove_absolute(absolute_path)
	_temporary_paths.clear()


# --- 测试 ---

func test_pipeline_builds_typed_database_from_csv_and_saves_resource() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n2,Ether,3\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema = _make_item_schema()
	source.metadata = { "owner": "test" }

	var build_result: Dictionary = _call_pipeline(
		&"build_database",
		[
			[source],
			{ "database_id": &"main", "version": "test" },
		]
	)
	var database: GFConfigDatabaseResource = _get_database_from_result(build_result)
	var provider: GFResourceConfigProvider = (GFResourceConfigProvider.from_database(database) if database != null else null)
	var report: Dictionary = GFVariantData.get_option_dictionary(build_result, "report")
	var record: Dictionary = GFVariantData.as_dictionary(provider.get_record(&"items", 1)) if provider != null else {}
	var output_path: String = _track_path("user://gf_config_pipeline_database_%d.tres" % Time.get_ticks_usec())
	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[database, output_path]
	)
	var loaded: GFConfigDatabaseResource = _load_database_resource(output_path)
	var loaded_provider: GFResourceConfigProvider = (GFResourceConfigProvider.from_database(loaded) if loaded != null else null)

	assert_true(
		GFVariantData.get_option_bool(build_result, "success"),
		"合法 CSV 来源应构建数据库成功。"
	)
	assert_true(
		GFVariantData.get_option_bool(report, "ok"),
		"构建报告应通过校验。"
	)
	assert_not_null(database, "构建结果应返回数据库资源。")
	assert_not_null(provider, "数据库资源应能接入 Resource Provider。")
	assert_eq(
		GFVariantData.get_option_int(record, "id"),
		1,
		"CSV 字符串 ID 应按 schema 转为 int 后写入资源。"
	)
	assert_eq(
		GFVariantData.get_option_float(record, "power"),
		2.5,
		"CSV 字符串数值应按 schema 转为 float 后写入资源。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			database.get_table_resource(&"items").metadata,
			"owner"
		),
		"test",
		"来源 metadata 应写入表资源。"
	)
	assert_true(
		GFVariantData.get_option_bool(save_result, "success"),
		"数据库资源应可保存为 .tres。"
	)
	assert_not_null(loaded, "保存后的数据库资源应能重新加载。")
	assert_not_null(loaded_provider, "加载后的数据库资源应能接入 Resource Provider。")
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(loaded_provider.get_record(&"items", 2)),
			"name"
		),
		"Ether",
		"加载后的数据库资源应保留记录。"
	)


func test_pipeline_saves_database_as_json_export() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("json_save")
	var output_path: String = _track_path("user://gf_config_pipeline_database_%d.json" % Time.get_ticks_usec())

	var export_data: Dictionary = _call_pipeline(
		&"make_database_export",
		[database]
	)
	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			output_path,
			{ "indent": "", "sort_keys": true, },
		]
	)
	var loaded_data: Dictionary = _load_json_dictionary(output_path)
	var tables: Array = GFVariantData.get_option_array(loaded_data, "tables")
	var first_table: Dictionary = GFVariantData.as_dictionary(tables[0]) if not tables.is_empty() else {}
	var records: Array = GFVariantData.get_option_array(first_table, "records")
	var first_record: Dictionary = GFVariantData.as_dictionary(records[0]) if not records.is_empty() else {}
	var table_metadata: Dictionary = GFVariantData.get_option_dictionary(first_table, "metadata")

	assert_eq(
		GFVariantData.get_option_string(export_data, "format"),
		"gf.config.database",
		"导出字典应带稳定格式标识。"
	)
	assert_true(
		GFVariantData.get_option_bool(save_result, "success"),
		"数据库应能保存为 JSON 导出。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(save_result, "format"),
		&"json",
		"保存结果应报告 JSON 输出格式。"
	)
	assert_eq(
		GFVariantData.get_option_string(loaded_data, "database_id"),
		"main",
		"JSON 导出应保留数据库 ID。"
	)
	assert_eq(
		tables.size(),
		1,
		"JSON 导出应包含表列表。"
	)
	assert_eq(
		GFVariantData.get_option_string(first_table, "table_name"),
		"items",
		"JSON 导出应保留表名。"
	)
	assert_true(
		first_table.has("schema"),
		"JSON 导出默认应包含 schema 摘要。"
	)
	assert_false(
		first_table.has("records_by_index"),
		"JSON 导出默认不应写入可重建索引缓存。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_record, "id"),
		1,
		"JSON 导出应保留转换后的记录数据。"
	)
	assert_eq(
		GFVariantData.get_option_string(table_metadata, "source_format"),
		"csv",
		"JSON 导出应把 StringName metadata 转为 JSON 字符串。"
	)


func test_pipeline_save_database_json_dry_run_reports_artifact_without_writing() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("json_dry_run")
	var output_path: String = _track_path("user://gf_config_pipeline_database_dry_run_%d.json" % Time.get_ticks_usec())

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			output_path,
			{ "output_format": &"json", "dry_run": true, },
		]
	)
	var artifact_report: Dictionary = GFVariantData.get_option_dictionary(save_result, "artifact_report")

	assert_true(
		GFVariantData.get_option_bool(save_result, "success"),
		"JSON dry-run 保存应报告成功。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(save_result, "status"),
		GFGeneratedArtifactReport.STATUS_NEW,
		"新文件 dry-run 应报告 new。"
	)
	assert_true(
		GFVariantData.get_option_bool(save_result, "dry_run"),
		"保存结果应保留 dry_run 标记。"
	)
	assert_false(
		GFVariantData.get_option_bool(save_result, "written"),
		"dry-run 不应写入文件。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(artifact_report, "status"),
		GFGeneratedArtifactReport.STATUS_NEW,
		"artifact_report 应保留产物状态。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"JSON dry-run 不应创建输出文件。"
	)


func _resource_publication_input() -> GFConfigDatabaseResource:
	var database: GFConfigDatabaseResource = GFConfigDatabaseResource.new()
	database.version = "old"
	var table: GFConfigTableResource = GFConfigTableResource.new()
	table.table_name = &"items"
	table.records.append(
		{
			"id": 1,
			"key": 2,
			"name": "before",
		}
	)
	database.tables.append(table)
	return database


func test_declared_directories_protect_unsaved_source_changes_and_allow_saved_reassignment() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for external: bool in [false, true]:
		var tag: String = GFUuid.generate_v4()
		var raw: String = _write_text(
			"user://gf-author/" + tag + ".json",
			'[{"id":1,"name":"Pear"}]'
		)
		var original: String = FileAccess.get_sha256(raw)
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		profile.input_roots = ["user://gf-author", "user://gf-declarations"]
		profile.generated_root = "user://gf-output"
		profile.output_path = _track_path("user://gf-output/" + tag + ".json")
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = &"items"
		source.source_format = GFConfigPipelineTableSource.FORMAT_JSON
		source.source_path = raw
		assert_eq(
			DirAccess.make_dir_recursive_absolute("user://gf-declarations"),
			OK
		)
		if external:
			var path: String = _track_path("user://gf-declarations/" + tag + ".tres")
			assert_eq(
				ResourceSaver.save(source, path),
				OK
			)
			source = ResourceLoader.load(
				path,
				"",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			)
		profile.sources.append(source)
		var task: String = _track_path("user://gf-declarations/" + tag + "-task.tres")
		assert_eq(
			ResourceSaver.save(profile, task),
			OK
		)
		profile = ResourceLoader.load(task)
		assert_eq(
			DirAccess.make_dir_recursive_absolute("user://gf-other"),
			OK
		)
		var fresh: String = _write_text(
			"user://gf-other/" + tag + ".json",
			'[{"id":2,"name":"Apple"}]'
		)
		profile.sources[0].source_path = fresh
		var options: Dictionary = { "scan_filesystem": false }
		assert_false(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		profile.input_roots = ["user://gf-other", "user://gf-declarations"]
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		assert_true(_read_text(profile.output_path).contains("Apple"))
		profile.generated_root = "user://gf-author"
		profile.output_path = raw
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			var rejected: Dictionary = pipeline.export_profile(profile, options)
			assert_false(GFVariantData.get_option_bool(rejected, "success"))
			assert_eq(
				FileAccess.get_sha256(raw),
				original
			)
			assert_eq(
				profile.sources[0].source_path,
				fresh
			)
		var saved: GFConfigPipelineProfile = ResourceLoader.load(
			task,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		assert_eq(
			saved.sources[0].source_path,
			raw
		)
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.build_profile(saved),
				"success"
			)
		)
		if external:
			assert_eq(
				ResourceSaver.save(
					profile.sources[0],
					profile.sources[0].resource_path
				),
				OK
			)
		assert_eq(
			ResourceSaver.save(profile, task),
			OK
		)
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		assert_true(_read_text(raw).contains("Apple"))


func test_declared_directories_protect_external_sources_outside_the_saved_task() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	assert_eq(
		DirAccess.make_dir_recursive_absolute("user://gf-other"),
		OK
	)
	for mode: String in [
		"memory",
		"saved",
		"extension",
	]:
		var tag: String = GFUuid.generate_v4()
		var original: String = _write_text(
			"user://gf-author/" + tag + ".json",
			'[{"id":1,"name":"Pear"}]'
		)
		var prior: String = FileAccess.get_sha256(original)
		var fresh: String = _write_text(
			"user://gf-other/" + tag + ".json",
			'[{"id":2,"name":"Apple"}]'
		)
		var path: String = _track_path("user://gf-other/" + tag + ".tres")
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = &"items"
		source.source_format = GFConfigPipelineTableSource.FORMAT_JSON
		source.source_path = original
		assert_eq(
			ResourceSaver.save(source, path),
			OK
		)
		source = ResourceLoader.load(path)
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		profile.input_roots = ["user://gf-other"]
		profile.generated_root = "user://gf-output"
		profile.output_path = _track_path("user://gf-output/" + tag + ".json")
		if mode == "saved":
			var task: String = _track_path("user://gf-other/" + tag + "-task.tres")
			var other: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
			other.table_name = &"items"
			other.source_path = fresh
			profile.sources = [other]
			assert_eq(
				ResourceSaver.save(profile, task),
				OK
			)
			profile = ResourceLoader.load(task)
		source.source_path = fresh
		if mode == "extension":
			profile.set_meta(&"project_source", source)
			var primary: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
			primary.table_name = &"items"
			primary.source_path = fresh
			profile.sources = [primary]
		else:
			profile.sources = [source]
		var options: Dictionary = { "scan_filesystem": false }
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		assert_true(_read_text(profile.output_path).contains("Apple"))
		profile.generated_root = "user://gf-author"
		profile.output_path = original
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			var result: Dictionary = pipeline.export_profile(profile, options)
			assert_false(GFVariantData.get_option_bool(result, "success"))
			assert_eq(
				FileAccess.get_sha256(original),
				prior
			)
			assert_eq(source.source_path, fresh)
		var stored: GFConfigPipelineTableSource = ResourceLoader.load(
			path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE
		)
		assert_eq(stored.source_path, original)
		assert_eq(
			ResourceSaver.save(source, path),
			OK
		)
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		assert_true(_read_text(original).contains("Apple"))


func test_declared_directories_restore_the_entire_borrowed_source_host() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	assert_eq(
		DirAccess.make_dir_recursive_absolute("user://gf-other"),
		OK
	)
	for extension: String in ["tres", "res"]:
		var tag: String = GFUuid.generate_v4()
		var original: String = _write_text(
			"user://gf-author/" + tag + ".json",
			'[{"id":1,"name":"Pear"}]'
		)
		var prior: String = FileAccess.get_sha256(original)
		var fresh: String = _write_text(
			"user://gf-other/" + tag + ".json",
			'[{"id":2,"name":"Apple"}]'
		)
		var host: String = _track_path("user://gf-other/" + tag + "." + extension)
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = &"items"
		source.source_path = original
		var saved_task: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		saved_task.input_roots = ["user://gf-author", "user://gf-reserved"]
		saved_task.generated_root = "user://gf-output"
		saved_task.output_path = _track_path("user://gf-output/" + tag + ".json")
		saved_task.sources = [source]
		assert_eq(
			ResourceSaver.save(saved_task, host),
			OK
		)
		saved_task = ResourceLoader.load(host)
		var borrowed: GFConfigPipelineTableSource = saved_task.sources[0]
		borrowed.source_path = fresh
		var task: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		task.input_roots = ["user://gf-other"]
		task.generated_root = "user://gf-output"
		task.output_path = saved_task.output_path
		task.sources = [borrowed]
		var options: Dictionary = { "scan_filesystem": false }
		# 借用来源不授予宿主的产物权限。仍可以在同一生成目录写入独立文件。
		var conflict: Dictionary = pipeline.export_profile(task, options)
		assert_false(GFVariantData.get_option_bool(conflict, "success"))
		assert_false(FileAccess.file_exists(saved_task.output_path))
		task.output_path = _track_path("user://gf-output/" + tag + "-borrowed.json")
		options["dry_run"] = true
		var permitted: Dictionary = pipeline.export_profile(task, options)
		assert_true(GFVariantData.get_option_bool(permitted, "success"))
		assert_false(FileAccess.file_exists(task.output_path))
		options["dry_run"] = false
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(task, options),
				"success"
			)
		)
		assert_true(_read_text(task.output_path).contains("Apple"))
		for root: String in ["user://gf-author", "user://gf-reserved"]:
			task.generated_root = root
			task.output_path = root.path_join(tag + ".json")
			for preview: bool in [true, false]:
				options["dry_run"] = preview
				assert_false(
					GFVariantData.get_option_bool(
						pipeline.export_profile(task, options),
						"success"
					)
				)
				assert_eq(
					FileAccess.get_sha256(original),
					prior
				)
				assert_eq(borrowed.source_path, fresh)
		var restored: GFConfigPipelineProfile = ResourceLoader.load(
			host,
			"",
			ResourceLoader.CACHE_MODE_IGNORE
		)
		assert_eq(
			restored.sources[0].source_path,
			original
		)
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.build_profile(restored),
				"success"
			)
		)


func test_declared_directories_authorize_extension_tables_and_pin_their_contents() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	assert_eq(
		DirAccess.make_dir_recursive_absolute("user://gf-other"),
		OK
	)
	for mode: String in [
		"transient",
		"embedded",
		"external",
	]:
		var tag: String = GFUuid.generate_v4()
		var original: String = _write_text(
			"user://gf-author/" + tag + ".json",
			'[{"id":1,"name":"Pear"}]'
		)
		var prior: String = FileAccess.get_sha256(original)
		var primary: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		primary.table_name = &"items"
		primary.source_path = _write_text(
			"user://gf-other/" + tag + ".json",
			'[{"id":1,"name":"Pera"}]'
		)
		var reference: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		reference.table_name = &"items"
		if mode == "external":
			reference.source_path = primary.source_path
			var external: String = _track_path("user://gf-other/" + tag + "-source.tres")
			assert_eq(
				ResourceSaver.save(reference, external),
				OK
			)
			reference = ResourceLoader.load(external)
		reference.source_path = original
		var adapter: Resource = Resource.new()
		var links: Array[GFConfigPipelineTableSource] = [
			null,
			reference,
			reference,
		]
		adapter.set_meta(&"references", links)
		var task: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		task.input_roots = ["user://gf-other"]
		task.generated_root = "user://gf-author"
		task.output_path = original
		task.sources = [primary]
		task.set_meta(&"extension", adapter)
		if mode == "embedded":
			var host: String = _track_path("user://gf-other/" + tag + ".tres")
			assert_eq(
				ResourceSaver.save(task, host),
				OK
			)
			task = ResourceLoader.load(host)
		var captured: Dictionary = helper.capture_inputs(task)
		assert_true(GFVariantData.get_option_bool(captured, "success"))
		var files: Dictionary = GFVariantData.get_option_dictionary(captured, "files")
		assert_eq(
			GFVariantData.get_option_string(files, original),
			prior
		)
		var scan: Dictionary = GFVariantData.get_option_dictionary(captured, "scan_report")
		var entries: int = GFVariantData.get_option_int(scan, "entry_count")
		assert_eq(
			entries,
			files.size()
		)
		var limited: Dictionary = helper.capture_inputs(
			task,
			{ "max_freshness_entries": entries - 1 }
		)
		assert_false(GFVariantData.get_option_bool(limited, "success"))
		var declaration: Dictionary = GFVariantData.as_dictionary(captured.get("directory_declaration"))
		var paths: Array = declaration.sources
		assert_true(declaration.is_read_only())
		assert_true(paths.is_read_only())
		assert_eq(
			paths.size(),
			2
		)
		var options: Dictionary = { "scan_filesystem": false }
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			assert_false(
				GFVariantData.get_option_bool(
					pipeline.export_profile(task, options),
					"success"
				)
			)
			assert_eq(
				FileAccess.get_sha256(original),
				prior
			)
		task.generated_root = "user://gf-output"
		task.output_path = _track_path("user://gf-output/" + tag + ".json")
		assert_false(
			GFVariantData.get_option_bool(
				pipeline.export_profile(task, options),
				"success"
			)
		)
		var _added: bool = task.input_roots.append("user://gf-author")
		if mode == "embedded":
			assert_eq(
				ResourceSaver.save(task, task.resource_path),
				OK
			)
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(task, options),
				"success"
			)
		)
		captured = helper.capture_inputs(task)
		var _changed: String = _write_text(original, '[{"id":1,"name":"Fig"}]')
		assert_ne(
			GFVariantData.get_option_string(captured, "digest"),
			GFVariantData.get_option_string(
				helper.capture_inputs(task),
				"digest"
			)
		)
		options["expected_input_digest"] = GFVariantData.get_option_string(captured, "digest")
		assert_false(
			GFVariantData.get_option_bool(
				pipeline.export_profile(task, options),
				"success"
			)
		)


func test_declared_directories_protect_the_saved_table_behind_a_directory_link() -> void:
	var tag: String = GFUuid.generate_v4()
	var folder: String = "user://gf-output/" + tag
	var alias: String = "user://gf-author/" + tag
	var target: String = ProjectSettings.globalize_path(folder)
	var link: String = ProjectSettings.globalize_path(alias)
	assert_eq(
		DirAccess.make_dir_recursive_absolute(target),
		OK
	)
	var original: String = _write_text(
		folder.path_join("items.json"),
		'[{"id":1,"name":"Pear"}]'
	)
	var prior: String = FileAccess.get_sha256(original)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = alias.path_join("items.json")
	var path: String = _track_path("user://gf-author/" + tag + ".tres")
	assert_eq(
		ResourceSaver.save(source, path),
		OK
	)
	source = ResourceLoader.load(path)
	var link_error: Error = GF_DIRECTORY_LINK_FIXTURE.create(target, link)
	assert_eq(link_error, OK)
	if link_error != OK:
		return
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.build_table(source),
			"success"
		)
	)
	source.source_path = _write_text(
		"user://gf-author/" + tag + ".json",
		'[{"id":2,"name":"Apple"}]'
	)
	var task: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	task.input_roots = ["user://gf-author"]
	task.generated_root = "user://gf-output"
	task.output_path = original
	task.sources = [source]
	for preview: bool in [true, false]:
		var result: Dictionary = pipeline.export_profile(
			task,
			{ "dry_run": preview, "scan_filesystem": false }
		)
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_eq(
			FileAccess.get_sha256(original),
			prior
		)
	var restored: GFConfigPipelineTableSource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.build_table(restored),
			"success"
		)
	)
	assert_eq(
		DirAccess.remove_absolute(link),
		OK
	)
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(original)),
		OK
	)
	assert_eq(
		DirAccess.remove_absolute(target),
		OK
	)


func test_declared_directories_recheck_missing_dependency_and_destination_parents() -> void:
	var tag: String = GFUuid.generate_v4()
	var task: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	task.input_roots = ["user://gf-author"]
	task.generated_root = "user://gf-output"
	var capture: Dictionary = GFConfigPipelineArtifactManifest.new().capture_inputs(task)
	for dependency: bool in [true, false]:
		var policy: GF_CONFIG_EXPORT_DIRECTORIES = GF_CONFIG_EXPORT_DIRECTORIES.new()
		assert_eq(
			policy.admit(task, capture),
			""
		)
		var parent: String = "user://gf-author" if dependency else "user://gf-output"
		var other: String = "user://gf-output" if dependency else "user://gf-author"
		var link: String = ProjectSettings.globalize_path(parent.path_join(tag))
		var target: String = ProjectSettings.globalize_path(other)
		var path: String = parent.path_join(tag + "/sub/items.json")
		var destination: String = task.generated_root.path_join(tag + ".json") if dependency else path
		if dependency:
			assert_eq(
				policy.admit_dependencies([path]),
				""
			)
		assert_eq(
			policy.admit_destinations(
				task.generated_root,
				[destination]
			),
			""
		)
		assert_eq(
			policy.recheck(),
			""
		)
		assert_eq(
			policy.recheck([destination]),
			""
		)
		var link_error: Error = GF_DIRECTORY_LINK_FIXTURE.create(target, link)
		assert_eq(link_error, OK)
		if link_error != OK:
			return
		assert_eq(
			policy.recheck(),
			path
		)
		assert_eq(
			policy.recheck([destination]),
			path
		)
		var fresh: GF_CONFIG_EXPORT_DIRECTORIES = GF_CONFIG_EXPORT_DIRECTORIES.new()
		if dependency:
			assert_eq(
				fresh.admit_dependencies([path]),
				path
			)
			assert_eq(
				fresh.admit_dependencies([ProjectSettings.globalize_path(path)]),
				ProjectSettings.globalize_path(path)
			)
		else:
			assert_eq(
				fresh.admit(task, capture),
				""
			)
			assert_eq(
				fresh.admit_destinations(
					task.generated_root,
					[path]
				),
				path
			)
		assert_eq(
			DirAccess.remove_absolute(link),
			OK
		)
		assert_eq(
			policy.recheck(),
			""
		)


func test_declared_directories_reject_aliases_unused_overlaps_and_undeclared_schema() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	profile.generated_root = "user://gf-output/db"
	profile.output_path = _track_path(profile.generated_root.path_join(GFUuid.generate_v4() + ".json"))
	profile.sources = [_make_work_budget_source("items", "id,name,power\n1,Pear,3\n")]
	var options: Dictionary = { "scan_filesystem": false }
	assert_false(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	profile.input_roots = ["user://gf-author/"]
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	var prior: String = FileAccess.get_sha256(profile.output_path)
	for directory: String in [
		"",
		"user://",
		"user://gf-output/db",
		"user://gf-output",
		"USER://bad",
		"user://GF-Output/DB",
		"user://gf-output/db/tables",
		"user://gf-author/../gf-output",
		"user://gf-output//db",
		"relative",
	]:
		profile.input_roots = ["user://gf-author", directory]
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			assert_false(
				GFVariantData.get_option_bool(
					pipeline.export_profile(profile, options),
					"success"
				),
				directory
			)
		assert_eq(
			FileAccess.get_sha256(profile.output_path),
			prior
		)
	assert_eq(
		DirAccess.make_dir_recursive_absolute("user://gf-schemas"),
		OK
	)
	var path: String = _track_path("user://gf-schemas/" + GFUuid.generate_v4() + ".tres")
	assert_eq(
		ResourceSaver.save(
			_make_item_schema(),
			path
		),
		OK
	)
	profile.sources[0].schema = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	profile.input_roots = ["user://gf-author"]
	assert_false(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	assert_eq(
		FileAccess.get_sha256(profile.output_path),
		prior
	)
	profile.input_roots = ["user://gf-author", "user://gf-schemas"]
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)


func test_declared_directories_are_checked_across_profiles_before_the_first_write() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var first: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	first.sources = [_make_work_budget_source("items", "id,name,power\n1,Pear,3\n")]
	first.input_roots = ["user://gf-author"]
	first.generated_root = "user://gf-output"
	first.output_path = _track_path(first.generated_root.path_join(GFUuid.generate_v4() + ".json"))
	var second: GFConfigPipelineProfile = first.duplicate_profile()
	second.generated_root = "user://gf-batch"
	second.output_path = _track_path(second.generated_root.path_join(GFUuid.generate_v4() + ".json"))
	second.input_roots = ["user://gf-author", "user://gf-output/unused"]
	var tasks: Array[GFConfigPipelineProfile] = [first, second]
	var options: Dictionary = { "scan_filesystem": false }
	for _order: int in 2:
		for preview: bool in [true, false]:
			options["dry_run"] = preview
			assert_false(
				GFVariantData.get_option_bool(
					pipeline.export_profiles(tasks, options),
					"success"
				)
			)
			assert_false(FileAccess.file_exists(first.output_path))
			assert_false(FileAccess.file_exists(second.output_path))
		tasks.reverse()
	second.input_roots = ["user://gf-author"]
	var repeated: GFConfigPipelineProfile = first.duplicate_profile()
	var clash: Dictionary = pipeline.export_profiles(
		[first, repeated],
		options
	)
	assert_eq(
		GFVariantData.get_option_string(clash, "error"),
		"duplicate_export_destination"
	)
	assert_false(FileAccess.file_exists(first.output_path))
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profiles(tasks, options),
			"success"
		)
	)
	assert_true(FileAccess.file_exists(first.output_path))
	assert_true(FileAccess.file_exists(second.output_path))


func test_generated_root_confines_all_outputs_and_never_claims_inputs() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.schema = _make_item_schema()
	source.table_name = &"items"
	var tag: String = GFUuid.generate_v4()
	source.source_path = _write_text(
		"user://gf-author/" + tag + ".csv",
		"id,name,power\n1,Pear,3\n"
	)
	profile.sources = [source]
	profile.output_path = _track_path("user://gf-output/" + tag + ".json")
	var neighbor: String = _write_text(
		"user://gf-output-copy-" + tag + ".json",
		"untouched"
	)
	var permissions: Dictionary = {
		"allow_unowned_overwrite": true,
		"allow_parent_output_path": true,
		"allowed_roots": ["user://"],
	}
	var options: Dictionary = {
		"save_options": permissions,
		"access_options": permissions,
		"manifest_options": permissions,
		"write_manifest": false,
	}
	for root: String in [
		"",
		"user://",
		"res://",
		"user://.",
		"user://gf-output/../gf-output",
		"res://addons/gf",
		"user://gf-output-copy",
	]:
		profile.input_roots = ["user://gf-author"]
		profile.generated_root = root
		assert_false(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			),
			root
		)
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output/"
	for path_option: String in [
		"output_path",
		"access_output_path",
		"manifest_path",
	]:
		for preview: bool in [true, false]:
			var outside: Dictionary = options.duplicate(true)
			outside["dry_run"] = preview
			outside["write_manifest"] = path_option == "manifest_path"
			outside[path_option] = neighbor
			var rejected: Dictionary = pipeline.export_profile(profile, outside)
			assert_false(
				GFVariantData.get_option_bool(rejected, "success"),
				path_option
			)
			assert_eq(
				_read_text(neighbor),
				"untouched"
			)
			assert_false(FileAccess.file_exists(profile.output_path))
	var authored: String = _write_text(
		"user://gf-output/" + tag + ".csv",
		"id,name,power\n1,Pear,3\n"
	)
	source.source_path = authored
	assert_false(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	assert_eq(
		_read_text(authored),
		"id,name,power\n1,Pear,3\n"
	)
	assert_false(FileAccess.file_exists(profile.output_path))


func test_generated_root_protects_the_actual_declaration_graph_before_any_write() -> void:
	const Uid = preload("res://addons/gf/tools/config_pipeline/gf_config_resource_uid.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var root: String = "res://tests/gf_core/generated"
	assert_eq(
		DirAccess.make_dir_recursive_absolute(root),
		OK
	)
	for mode: String in [
		"source",
		"saved",
		"column",
		"sibling",
	]:
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n1,Pear,3\n")
		source.schema = _make_item_schema()
		var extension: String = ".res" if mode == "column" else ".tres"
		var path: String = _track_path(root.path_join(GFUuid.generate_v4() + extension))
		var author: Resource = source
		if mode == "column":
			author = source.schema.columns[1]
		assert_eq(
			ResourceSaver.save(author, path),
			OK
		)
		var uid: int = ResourceUID.create_id()
		assert_eq(
			ResourceSaver.set_uid(
				ProjectSettings.globalize_path(path),
				uid
			),
			OK
		)
		if mode == "column":
			source.schema.columns[1] = ResourceLoader.load(path)
		else:
			source = ResourceLoader.load(path)
		profile.input_roots = ["user://gf-author"]
		profile.generated_root = root
		profile.sources = [source]
		profile.output_path = _track_path(path + ".json") if mode == "sibling" else path
		if mode == "saved":
			var saved: String = _track_path("user://" + GFUuid.generate_v4() + ".tres")
			assert_eq(
				ResourceSaver.save(profile, saved),
				OK
			)
			profile = ResourceLoader.load(
				saved,
				"",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			)
		var original: String = FileAccess.get_sha256(path)
		var captured: Dictionary = helper.capture_inputs(profile)
		assert_true(
			GFVariantData.get_option_bool(captured, "success"),
			mode
		)
		assert_eq(
			GFVariantData.get_option_string(
				GFVariantData.get_option_dictionary(captured, "files"),
				path
			),
			original,
			mode
		)
		for preview: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				{ "dry_run": preview, "scan_filesystem": false }
			)
			assert_false(
				GFVariantData.get_option_bool(result, "success"),
				mode
			)
			assert_eq(
				FileAccess.get_sha256(path),
				original
			)
			assert_eq(
				Uid.read(path),
				uid
			)
			var actual: Resource = ResourceLoader.load(
				path,
				"",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			)
			var actual_script: Script = actual.get_script()
			var author_script: Script = author.get_script()
			assert_same(actual_script, author_script)
			if mode == "sibling":
				assert_false(FileAccess.file_exists(profile.output_path))


func test_generated_root_default_keeps_other_project_generators_outside_config() -> void:
	const Preset = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_preset.gd")
	const Access = preload("res://addons/gf/kernel/editor/gf_access_generator.gd")
	const Paths = preload("res://addons/gf/kernel/core/gf_project_artifact_paths.gd")
	var csv: String = _write_text(
		"user://gf-author/" + GFUuid.generate_v4() + ".csv",
		"id,name\n1,Pear\n"
	)
	var profile: GFConfigPipelineProfile = Preset.make_profile(csv)
	assert_eq(profile.generated_root, "res://generated/config")
	assert_eq(
		profile.output_path.get_base_dir(),
		profile.generated_root
	)
	assert_eq(
		profile.access_output_path.get_base_dir(),
		profile.generated_root
	)
	assert_eq(Paths.CONFIG_ACCESS_OUTPUT_PATH, "res://generated/config/gf_config_access.gd")
	assert_ne(
		Access.DEFAULT_OUTPUT_PATH.get_base_dir(),
		profile.generated_root
	)
	var paths: Dictionary = GFConfigPipeline.new().resolve_export_consumer(
		profile,
		{ "access_output_path": Access.DEFAULT_OUTPUT_PATH }
	)
	assert_false(GFVariantData.get_option_bool(paths, "success"))
	var custom: GFConfigPipelineProfile = Preset.make_profile(
		csv,
		"sample",
		"user://gf-output"
	)
	assert_eq(custom.output_path, "user://gf-output/sample.tres")
	assert_eq(custom.access_output_path, "user://gf-output/sample_config_access.gd")


func test_generated_root_applies_allowed_roots_before_dispatching_a_custom_writer() -> void:
	_CountWriter.Observer.custom_writes = 0
	var writer: _CountWriter = _CountWriter.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		writer
	)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.output_path = _track_path(profile.generated_root.path_join(GFUuid.generate_v4() + ".count"))
	profile.sources = [_make_work_budget_source("items", "id,name,power\n1,Pear,3\n")]
	profile.save_options = {
		"output_format": &"count",
		"allowed_roots": [profile.generated_root.path_join("restricted")],
	}
	for preview: bool in [true, false]:
		var options: Dictionary = profile.make_save_options().options
		options["dry_run"] = preview
		var direct: Dictionary = pipeline.save_database(
			_resource_publication_input(),
			profile.output_path,
			options
		)
		assert_false(GFVariantData.get_option_bool(direct, "success"))
		assert_eq(
			GFVariantData.get_option_int(direct, "error_code"),
			ERR_FILE_NO_PERMISSION
		)
		var exported: Dictionary = pipeline.export_profile(
			profile,
			{ "dry_run": preview, "scan_filesystem": false }
		)
		assert_false(GFVariantData.get_option_bool(exported, "success"))
		assert_eq(_CountWriter.Observer.custom_writes, 0)
		assert_false(FileAccess.file_exists(profile.output_path))
	profile.save_options["allowed_roots"] = [profile.generated_root]
	var result: Dictionary = pipeline.export_profile(
		profile,
		{ "scan_filesystem": false }
	)
	assert_true(GFVariantData.get_option_bool(result, "success"))
	assert_gt(_CountWriter.Observer.custom_writes, 0)
	assert_eq(
		FileAccess.get_file_as_bytes(profile.output_path).decode_u32(0),
		1
	)


func test_generated_root_rebuilds_without_loading_the_previous_schema_and_preserves_uid() -> void:
	const Identity = preload("res://addons/gf/tools/config_pipeline/gf_config_resource_uid.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.schema = _make_item_schema()
	source.table_name = &"items"
	var tag: String = GFUuid.generate_v4()
	source.source_path = _write_text(
		"user://gf-author/" + tag + ".csv",
		"id,name,power\n1,Pear,3\n"
	)
	profile.sources = [source]
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "res://tests/gf_core/generated"
	assert_eq(
		DirAccess.make_dir_recursive_absolute(profile.generated_root),
		OK
	)
	var options: Dictionary = { "write_manifest": false, "scan_filesystem": false }
	for extension: String in ["tres", "res"]:
		var path: String = _track_path(profile.generated_root.path_join(tag + "." + extension))
		profile.output_path = path
		var schema_path: String = _track_path("user://gf-author/" + tag + extension + ".tres")
		assert_eq(
			ResourceSaver.save(source.schema, schema_path),
			OK
		)
		var old: GFConfigDatabaseResource = _resource_publication_input()
		old.tables[0].schema = ResourceLoader.load(schema_path)
		assert_eq(
			ResourceSaver.save(old, path),
			OK
		)
		old = null
		var uid: int = ResourceUID.create_id()
		assert_eq(
			ResourceSaver.set_uid(
				ProjectSettings.globalize_path(path),
				uid
			),
			OK
		)
		var original: PackedByteArray = FileAccess.get_file_as_bytes(path)
		for warm: bool in [false, true]:
			var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
			assert_true(file.store_buffer(original))
			file.close()
			assert_eq(
				ResourceSaver.save(source.schema, schema_path),
				OK
			)
			var held: Resource = ResourceLoader.load(schema_path) if warm else null
			assert_eq(
				DirAccess.remove_absolute(schema_path),
				OK
			)
			assert_eq(
				ResourceLoader.has_cached(schema_path),
				warm
			)
			var preview: Dictionary = pipeline.export_profile(
				profile,
				options.merged({ "dry_run": true })
			)
			assert_true(
				GFVariantData.get_option_bool(preview, "success"),
				str(preview.get("error"))
			)
			assert_eq(
				FileAccess.get_file_as_bytes(path),
				original
			)
			var exported: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(exported, "success"),
				str(exported.get("error"))
			)
			assert_eq(
				Identity.read(path),
				uid
			)
			var database: GFConfigDatabaseResource = _load_database_resource(path)
			assert_not_null(database)
			if database != null:
				assert_eq(
					GFVariantData.get_option_string(
						database.tables[0].records[0],
						"name"
					),
					"Pear"
				)
			assert_eq(
				held != null,
				warm
			)
		assert_eq(profile.save_options, {})
		assert_false(options.has("allow_unowned_overwrite"))


func test_generated_root_only_replaces_named_outputs_and_respects_overwrite_policy() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.schema = _make_item_schema()
	source.table_name = &"items"
	var tag: String = GFUuid.generate_v4()
	source.source_path = _write_text(
		"user://gf-author/" + tag + ".csv",
		"id,name,power\n1,Pear,3\n"
	)
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.sources = [source]
	profile.output_path = _write_text(
		profile.generated_root.path_join(tag + ".json"),
		"broken"
	)
	var neighbor: String = _write_text(
		profile.generated_root.path_join(tag + ".other"),
		"retained"
	)
	var options: Dictionary = {
		"write_manifest": false,
		"save_options": { "overwrite_existing": false },
	}
	assert_false(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	assert_push_warning("[GFGeneratedArtifactReport][generated_artifact_report.output_exists] Artifact operation for GFConfigPipeline reported the following.\nThe target file already exists and was skipped: %s." % profile.output_path)
	assert_eq(
		_read_text(profile.output_path),
		"broken"
	)
	var exported: Dictionary = pipeline.export_profile(
		profile,
		{ "write_manifest": false }
	)
	assert_true(
		GFVariantData.get_option_bool(exported, "success"),
		str(exported.get("error"))
	)
	assert_true(_read_text(profile.output_path).contains("Pear"))
	assert_eq(
		_read_text(neighbor),
		"retained"
	)


func test_manual_resource_save_uses_the_disk_owner_even_when_cached_metadata_disagrees() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var marker: StringName = &"_gf_config_pipeline_artifact_owner"
	for ext: String in ["tres", "res"]:
		for owned: bool in [false, true]:
			var path: String = _track_path("user://owner-" + GFUuid.generate_v4() + "." + ext)
			var database: GFConfigDatabaseResource = _resource_publication_input()
			if owned:
				var first: Dictionary = pipeline.save_database(database, path)
				assert_true(GFVariantData.get_option_bool(first, "written"))
			else:
				assert_eq(
					ResourceSaver.save(database, path),
					OK
				)
			var digest: String = FileAccess.get_sha256(path)
			var held: GFConfigDatabaseResource = ResourceLoader.load(path)
			held.version = "editing"
			if owned:
				held.remove_meta(marker)
			else:
				held.set_meta(marker, "gf.tool.config_pipeline")
			database.version = "published"
			for preview: bool in [true, false]:
				var result: Dictionary = pipeline.save_database(
					database,
					path,
					{ "dry_run": preview }
				)
				assert_eq(
					GFVariantData.get_option_bool(result, "success"),
					owned
				)
				assert_eq(
					GFVariantData.get_option_bool(result, "written"),
					owned and not preview
				)
				assert_eq(held.version, "editing")
				assert_eq(
					held.has_meta(marker),
					not owned
				)
				if preview or not owned:
					assert_eq(
						FileAccess.get_sha256(path),
						digest
					)
				else:
					var fresh: GFConfigDatabaseResource = ResourceLoader.load(
						path,
						"",
						ResourceLoader.CACHE_MODE_IGNORE
					)
					assert_eq(fresh.version, "published")


func test_resource_publication_does_not_reload_over_the_callers_edits() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for ext: String in ["tres", "res"]:
		var path: String = _track_path("user://edit-" + GFUuid.generate_v4() + "." + ext)
		var initial_save: Dictionary = pipeline.save_database(
			_resource_publication_input(),
			path
		)
		assert_true(GFVariantData.get_option_bool(initial_save, "success"))
		var digest: String = FileAccess.get_sha256(path)
		var edited: GFConfigDatabaseResource = ResourceLoader.load(path)
		var held: GFConfigTableResource = edited.tables[0]
		var illegal: String = String.chr(65279) + "after"
		edited.version = "new"
		held.records[0]["name"] = illegal
		for preview: bool in [true, false]:
			var failed: Dictionary = pipeline.save_database(
				edited,
				path,
				{ "dry_run": preview }
			)
			assert_false(GFVariantData.get_option_bool(failed, "success"))
			assert_false(GFVariantData.get_option_bool(failed, "written"))
			assert_string_contains(
				str(failed.get("error")),
				"U+FEFF"
			)
			assert_eq(edited.version, "new")
			assert_true(
				is_same(
					edited.tables[0],
					held
				)
			)
			assert_eq(
				GFVariantData.get_option_string(
					held.records[0],
					"name"
				),
				illegal
			)
			assert_eq(
				FileAccess.get_sha256(path),
				digest
			)
		held.records[0]["name"] = "after"
		var saved: Dictionary = pipeline.save_database(edited, path)
		assert_true(GFVariantData.get_option_bool(saved, "written"))
		var loaded: GFConfigDatabaseResource = _load_database_resource(path)
		assert_eq(loaded.version, "new")
		assert_eq(
			GFVariantData.get_option_string(
				loaded.tables[0].records[0],
				"name"
			),
			"after"
		)


func test_resource_publication_checks_external_schema_on_disk_and_keeps_the_reference() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for ext: String in ["tres", "res"]:
		var root: String = "user://external-" + GFUuid.generate_v4()
		var path: String = _track_path(root + "." + ext)
		var schema_path: String = _track_path(root + "-schema.tres")
		var database: GFConfigDatabaseResource = _resource_publication_input()
		var initial_save: Dictionary = pipeline.save_database(database, path)
		assert_true(GFVariantData.get_option_bool(initial_save, "success"))
		var digest: String = FileAccess.get_sha256(path)
		var schema: GFConfigTableSchema = GFConfigTableSchema.new()
		schema.table_name = &"items"
		schema.id_field = &"id"
		assert_eq(
			ResourceSaver.save(schema, schema_path),
			OK
		)
		var held: GFConfigTableSchema = ResourceLoader.load(schema_path)
		database.tables[0].schema = held
		held.id_field = &"key"
		var rejected: Dictionary = pipeline.save_database(database, path)
		assert_false(GFVariantData.get_option_bool(rejected, "success"))
		assert_string_contains(
			str(rejected.get("error")),
			"schema.id_field"
		)
		assert_eq(held.id_field, &"key")
		assert_eq(
			FileAccess.get_sha256(path),
			digest
		)
		assert_eq(
			ResourceSaver.save(held, schema_path),
			OK
		)
		var saved: Dictionary = pipeline.save_database(database, path)
		assert_true(GFVariantData.get_option_bool(saved, "written"))
		# 内存又改回 id 时仍应读到磁盘上的 key。依赖单独更新后，数据库应跟随切换。
		held.id_field = &"id"
		for expected: int in [2, 1]:
			if expected == 1:
				assert_eq(
					ResourceSaver.save(held, schema_path),
					OK
				)
			var fresh: GFConfigDatabaseResource = ResourceLoader.load(
				path,
				"",
				ResourceLoader.CACHE_MODE_IGNORE_DEEP
			)
			var table: GFConfigTableResource = fresh.tables[0]
			assert_false(is_same(held, table.schema))
			assert_true(table.has_record(expected))
			assert_false(table.has_record(3 - expected))


func test_resource_publication_uses_each_targets_own_budget_in_either_order() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var root: String = "user://gf-author/batch-" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = _write_text(
		root + ".csv",
		"id,name\n1,Apple\n2,Pear\n"
	)
	source.source_format = &"csv"
	source.table_name = &"items"
	source.schema = GFConfigTableSchema.new()
	source.schema.table_name = &"items"
	for key: StringName in [&"id", &"name"]:
		var column: GFConfigTableColumn = GFConfigTableColumn.new()
		column.field_name = key
		column.value_type = GFConfigTableColumn.ValueType.STRING
		source.schema.columns.append(column)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"target"
	profile.sources.append(source)
	for key: StringName in [&"client", &"server"]:
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = key
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": PackedStringArray(["id", "name"]),
		}
		target.output_path = _track_path("user://gf-output/" + root.get_file() + (".json" if key == &"client" else ".tres"))
		profile.consumer_targets.append(target)
	var server: String = profile.consumer_targets[1].output_path
	# 先验证限额不足时不产生文件，成功交付后再次超限也必须保留旧产物。
	for cap: int in [
		1200,
		2000,
		1200,
	]:
		var old_hash: String = FileAccess.get_sha256(server) if FileAccess.file_exists(server) else ""
		if not old_hash.is_empty():
			var _updated: String = _write_text(source.source_path, "id,name\n1,Peach\n2,Pear\n")
		for dry: bool in [true, false]:
			var options: Dictionary = {
				"write_manifest": false,
				"scan_filesystem": false,
				"dry_run": dry,
				"work_limits": { "max_work_units": cap },
			}
			var expected: bool = dry or cap == 2000
			var budgets: Dictionary = {}
			for id: String in ["client", "server"]:
				var single: Dictionary = pipeline.export_profile(
					profile,
					options.merged({ "target": id })
				)
				assert_eq(
					GFVariantData.get_option_bool(single, "success"),
					id == "client" or expected,
					str(single.get("error"))
				)
				var budget: Dictionary = single.build_result.budget_report
				var usage: Dictionary = budget.usage
				assert_eq(
					GFVariantData.get_option_int(usage, "input_bytes"),
					23
				)
				budgets[id] = budget
			for order: Array in [
				["server", "client"],
				["client", "server"],
			]:
				var result: Dictionary = pipeline.export_profile(
					profile,
					options.merged({ "targets": order })
				)
				assert_eq(
					GFVariantData.get_option_bool(result, "success"),
					expected,
					str(order)
				)
				if not expected:
					assert_eq(
						GFVariantData.get_option_string(result, "failed_target"),
						"server"
					)
					assert_false(str(result.get("error")).is_empty())
				var observed: Dictionary = result.targets
				assert_eq(
					observed.size(),
					2 if expected else order.find("server") + 1
				)
				for id: String in observed:
					var actual: Dictionary = observed[id].budget_report
					var reference: Dictionary = budgets[id]
					assert_eq(
						actual,
						reference,
						str(order)
					)
				if dry or not expected:
					if old_hash.is_empty():
						assert_false(FileAccess.file_exists(server))
					else:
						assert_eq(
							FileAccess.get_sha256(server),
							old_hash
						)
				else:
					assert_true(FileAccess.file_exists(server))


func test_resource_publication_preserves_an_unscanned_uid_and_rejects_unknown_identity() -> void:
	const Identity = preload("res://addons/gf/tools/config_pipeline/gf_config_resource_uid.gd")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for ext: String in ["tres", "res"]:
		var path: String = _track_path("res://tests/gf_core/generated/uid-" + GFUuid.generate_v4() + "." + ext)
		var db: GFConfigDatabaseResource = _resource_publication_input()
		var initial_save: Dictionary = pipeline.save_database(db, path)
		assert_true(
			GFVariantData.get_option_bool(initial_save, "success"),
			str(initial_save.get("error"))
		)
		for version: String in ["new", "again"]:
			var assigned: int = ResourceUID.create_id()
			assert_eq(
				ResourceSaver.set_uid(
					ProjectSettings.globalize_path(path),
					assigned
				),
				OK
			)
			db.version = version
			var saved: Dictionary = pipeline.save_database(db, path)
			assert_true(
				GFVariantData.get_option_bool(saved, "written"),
				str(saved.get("error"))
			)
			assert_eq(
				Identity.read(path),
				assigned
			)
			assert_eq(
				_load_database_resource(path).version,
				version
			)
		# 允许迁移无所有权标记的文件也不意味着可以猜测未知身份。
		var unrelated: String = _write_text(path, "unknown\n[ext_resource uid=\"uid://b\"]\n")
		var digest: String = FileAccess.get_sha256(unrelated)
		for preview: bool in [true, false]:
			var denied: Dictionary = pipeline.save_database(
				db,
				path,
				{ "dry_run": preview, "allow_unowned_overwrite": true }
			)
			assert_false(GFVariantData.get_option_bool(denied, "success"))
			assert_string_contains(
				str(denied.get("error")),
				"UID"
			)
			assert_eq(
				FileAccess.get_sha256(path),
				digest
			)


func test_resource_integrity_rejects_lossy_map_keys_before_replacing_outputs() -> void:
	var root: String = "user://gf-author/gf_resource_keys_" + GFUuid.generate_v4()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"demo"
	source.parse_options = {
		"layout": {
			"record_key_column": 1,
			"columns": [
				{
					"column": 1,
					"path": ["id"],
				},
			],
			"collections": [
				{
					"kind": "map",
					"path": ["items"],
					"key_column": 2,
					"columns": [
						{ "column": 3, "path": [] },
					],
				},
			],
		},
	}
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"demo"
	profile.sources.append(source)
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var marker: String = String.chr(0xFEFF)
	for format: String in [
		"csv",
		"xlsx",
		"reference",
	]:
		for extension: String in [
			"tres",
			"res",
			"json",
		]:
			var prefix: String = root + format + extension
			profile.output_path = _track_path("user://gf-output/" + prefix.get_file() + "." + extension)
			source.source_path = _write_text(
				prefix + ".csv",
				"id,key,value\n1,other,old\n,item,bar\n"
			)
			var saved: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(saved, "success"),
				str(saved.get("error"))
			)
			var previous: String = FileAccess.get_sha256(profile.output_path)
			var key: String = marker + "item"
			if format == "csv":
				source.source_path = _write_text(
					prefix + ".csv",
					"id,key,value\n1," + key + ",foo\n,item,bar\n"
				)
			else:
				var rows: Array[PackedStringArray] = [
					PackedStringArray(
						[
							"id",
							"key",
							"value",
						]
					),
					PackedStringArray(
						[
							"1",
							key,
							"foo",
						]
					),
					PackedStringArray(
						[
							"",
							"item",
							"bar",
						]
					),
				]
				var sheet: String = _xlsx_sheet_xml(rows)
				if format == "reference":
					sheet = sheet.replace(marker, "&#xFEFF;")
				source.source_path = _write_xlsx_with_xml_overrides(
					prefix + ".xlsx",
					"demo",
					rows,
					{ "worksheet": sheet }
				)
			for dry: bool in [true, false]:
				var result: Dictionary = pipeline.export_profile(
					profile,
					options.merged({ "dry_run": dry })
				)
				assert_eq(
					GFVariantData.get_option_bool(result, "success"),
					extension == "json",
					str(result.get("error"))
				)
				if extension != "json":
					var error: String = str(result.get("error"))
					assert_string_contains(error, "demo")
					assert_string_contains(error, "items")
					assert_string_contains(error, "U+FEFF")
					assert_false(
						GFVariantData.get_option_bool(
							GFVariantData.get_option_dictionary(result, "save_result"),
							"written"
						)
					)
				if dry or extension != "json":
					assert_eq(
						FileAccess.get_sha256(profile.output_path),
						previous
					)
			if extension == "json":
				var data: Dictionary = _load_json_dictionary(profile.output_path)
				var json_items: Dictionary = data.tables[0].records[0].items
				assert_eq(
					json_items,
					{ key: "foo", "item": "bar" }
				)
			else:
				var loaded: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
				var resource_items: Dictionary = loaded.tables[0].records[0].items
				assert_eq(
					resource_items,
					{ "other": "old", "item": "bar" }
				)


class StaleDatabaseSaver extends ResourceFormatSaver:
	var bytes: PackedByteArray
	var candidate: String = ""

	func _recognize(resource: Resource) -> bool:
		return resource is GFConfigDatabaseResource


	func _get_recognized_extensions(_resource: Resource) -> PackedStringArray:
		return PackedStringArray(["tres", "res"])


	func _save(
		_resource: Resource,
		path: String,
		_flags: int
	) -> Error:
		candidate = path
		var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			return FileAccess.get_open_error()
		return OK if file.store_buffer(bytes) else ERR_FILE_CANT_WRITE


func test_resource_integrity_preserves_nan_and_detects_changed_components() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var database: GFConfigDatabaseResource = GFConfigDatabaseResource.new()
	var point: Vector2 = Vector2(NAN, 1.0)
	var direction: Vector3 = Vector3(
		2.0,
		NAN,
		3.0
	)
	var weight: Vector4 = Vector4(
		1.0,
		2.0,
		3.0,
		NAN
	)
	var tint: Color = Color(
		0.5,
		NAN,
		1.0,
		0.25
	)
	var original: Dictionary = {
		"scalar": NAN,
		"point": point,
		"transform": Transform3D(Basis.IDENTITY, direction),
		"samples": PackedFloat32Array([NAN, 1.0]),
		"values": PackedFloat64Array([0.0, NAN]),
		"points": PackedVector2Array([point, Vector2.ONE]),
		"directions": PackedVector3Array([direction]),
		"weights": PackedVector4Array([weight]),
		"colors": PackedColorArray([tint]),
	}
	for extension: String in ["tres", "res"]:
		var path: String = _track_path("user://gf_nan_" + GFUuid.generate_v4() + "." + extension)
		database.metadata = original.duplicate()
		var preview: Dictionary = pipeline.save_database(
			database,
			path,
			{ "dry_run": true }
		)
		assert_true(GFVariantData.get_option_bool(preview, "success"))
		var saved: Dictionary = pipeline.save_database(database, path)
		assert_true(
			GFVariantData.get_option_bool(saved, "written"),
			str(saved.get("error"))
		)
		if not FileAccess.file_exists(path):
			continue
		var stored: Dictionary = _load_database_resource(path).metadata
		var scalar: float = stored["scalar"]
		var points: PackedVector2Array = stored["points"]
		assert_true(is_nan(scalar))
		assert_true(is_nan(points[0].x))
		assert_eq(
			points[0].y,
			1.0
		)
		var digest: String = FileAccess.get_sha256(path)
		var saver: StaleDatabaseSaver = StaleDatabaseSaver.new()
		saver.bytes = FileAccess.get_file_as_bytes(path)
		# 暂存文件始终返回原值。改变一个分量、NaN 的位置或数组长度均须阻止交付。
		for change: Dictionary in [
			{ "scalar": 0.0 },
			{ "point": Vector2(NAN, 1.0001) },
			{
				"samples": PackedFloat32Array([1.0, NAN]),
			},
			{
				"values": PackedFloat64Array([0.000000000001, NAN]),
			},
			{
				"points": PackedVector2Array([point, Vector2.ZERO]),
			},
			{
				"points": PackedVector2Array([point]),
			},
			{
				"weights": PackedVector4Array([Vector4.ONE]),
			},
			{
				"colors": PackedColorArray([Color.WHITE]),
			},
		]:
			database.metadata = original.merged(change, true)
			ResourceSaver.add_resource_format_saver(saver, true)
			var rejected: Dictionary = pipeline.save_database(database, path)
			ResourceSaver.remove_resource_format_saver(saver)
			assert_false(GFVariantData.get_option_bool(rejected, "success"))
			assert_false(GFVariantData.get_option_bool(rejected, "written"))
			assert_string_contains(
				str(rejected.get("error")),
				str(change.keys()[0])
			)
			assert_eq(
				FileAccess.get_sha256(path),
				digest
			)


func test_resource_integrity_checks_actual_candidate_and_keeps_prior_database() -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var database: GFConfigDatabaseResource = GFConfigDatabaseResource.new()
	var table: GFConfigTableResource = GFConfigTableResource.new()
	table.table_name = &"items"
	database.tables.append(table)
	for extension: String in ["tres", "res"]:
		var path: String = _track_path("user://gf_bytes_" + GFUuid.generate_v4() + "." + extension)
		var marker: String = String.chr(0xFEFF)
		table.records = [
			{
				"data": ["a" + marker + "b"],
			},
		]
		var preview: Dictionary = pipeline.save_database(
			database,
			path,
			{ "dry_run": true }
		)
		assert_true(GFVariantData.get_option_bool(preview, "success"))
		assert_false(FileAccess.file_exists(path))
		var limited: Dictionary = pipeline.save_database(
			database,
			path,
			{
				"work_limits": { "max_work_units": 1 },
			}
		)
		assert_false(GFVariantData.get_option_bool(limited, "success"))
		assert_false(FileAccess.file_exists(path))
		var original: Dictionary = pipeline.save_database(database, path)
		assert_true(
			GFVariantData.get_option_bool(original, "success"),
			str(original.get("error"))
		)
		var digest: String = FileAccess.get_sha256(path)
		table.records[0].data[0] = marker + "x"
		for dry: bool in [true, false]:
			var rejected: Dictionary = pipeline.save_database(
				database,
				path,
				{ "dry_run": dry }
			)
			assert_false(GFVariantData.get_option_bool(rejected, "success"))
			assert_eq(
				FileAccess.get_sha256(path),
				digest
			)
		table.records[0].data[0] = "incoming"
		table.metadata = {
			"labels": PackedStringArray(["ok", marker + "text"]),
		}
		var metadata_failure: Dictionary = pipeline.save_database(
			database,
			path,
			{ "dry_run": true }
		)
		assert_false(GFVariantData.get_option_bool(metadata_failure, "success"))
		assert_string_contains(
			str(metadata_failure.get("error")),
			"labels"
		)
		table.metadata.clear()
		var saver: StaleDatabaseSaver = StaleDatabaseSaver.new()
		saver.bytes = FileAccess.get_file_as_bytes(path)
		ResourceSaver.add_resource_format_saver(saver, true)
		var failed: Dictionary = pipeline.save_database(database, path)
		ResourceSaver.remove_resource_format_saver(saver)
		assert_false(saver.candidate.is_empty())
		assert_ne(saver.candidate, path)
		assert_false(FileAccess.file_exists(saver.candidate))
		assert_false(DirAccess.dir_exists_absolute(saver.candidate.get_base_dir()))
		assert_false(GFVariantData.get_option_bool(failed, "success"))
		assert_false(GFVariantData.get_option_bool(failed, "written"))
		assert_eq(
			GFVariantData.get_option_int(failed, "error_code"),
			ERR_INVALID_DATA
		)
		assert_string_contains(
			str(failed.get("error")),
			"data"
		)
		assert_eq(
			FileAccess.get_sha256(path),
			digest
		)
		var preserved: String = _load_database_resource(path).tables[0].records[0].data[0]
		assert_eq(
			preserved,
			"a" + marker + "b"
		)
		var folder: String = saver.candidate.get_base_dir()
		assert_eq(
			DirAccess.make_dir_absolute(folder),
			OK
		)
		var _occupied: String = _write_text(saver.candidate, "keep")
		var busy: Dictionary = pipeline.save_database(database, path)
		assert_false(GFVariantData.get_option_bool(busy, "success"))
		assert_eq(
			FileAccess.get_file_as_string(saver.candidate),
			"keep"
		)
		assert_eq(
			FileAccess.get_sha256(path),
			digest
		)
		assert_eq(
			DirAccess.remove_absolute(saver.candidate),
			OK
		)
		assert_eq(
			DirAccess.remove_absolute(folder),
			OK
		)
		var retried: Dictionary = pipeline.save_database(database, path)
		assert_true(GFVariantData.get_option_bool(retried, "success"))
		var saved: String = _load_database_resource(path).tables[0].records[0].data[0]
		assert_eq(saved, "incoming")


func test_pipeline_resource_routes_reject_unrecognized_target_extension() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("resource_extension")
	var output_path: String = _track_path("user://gf_config_pipeline_resource_extension_%d.unknown" % Time.get_ticks_usec())
	var recognized_extensions: PackedStringArray = ResourceSaver.get_recognized_extensions(database)

	var dry_run_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			output_path,
			{ "dry_run": true, },
		]
	)
	var real_run_result: Dictionary = _call_pipeline(
		&"save_database",
		[database, output_path]
	)
	var dry_run_artifact_report: Dictionary = GFVariantData.get_option_dictionary(dry_run_result, "artifact_report")
	var real_run_artifact_report: Dictionary = GFVariantData.get_option_dictionary(real_run_result, "artifact_report")

	assert_false(
		recognized_extensions.has("unknown"),
		"测试扩展名不得被当前 ResourceSaver 接受。"
	)
	for result: Dictionary in [dry_run_result, real_run_result]:
		assert_false(
			GFVariantData.get_option_bool(result, "success"),
			"resource dry/real 路由都必须拒绝未识别扩展名。"
		)
		assert_eq(
			GFVariantData.get_option_int(result, "error_code"),
			ERR_FILE_UNRECOGNIZED,
			"resource dry/real 路由应共享 ResourceSaver 未识别文件错误。"
		)
		assert_eq(
			GFVariantData.get_option_string_name(result, "format"),
			&"resource",
			"失败结果应保留 resource 格式。"
		)
		assert_false(
			GFVariantData.get_option_bool(result, "written"),
			"扩展名预检失败不得写入。"
		)
		assert_false(
			GFVariantData.get_option_bool(result, "changed"),
			"扩展名预检失败不得宣称产物变化。"
		)
	assert_eq(
		GFVariantData.get_option_string(dry_run_result, "error"),
		GFVariantData.get_option_string(real_run_result, "error"),
		"dry-run 与真实路由必须返回同一确定性诊断。"
	)
	assert_eq(
		GFVariantData.get_option_int(dry_run_artifact_report, "error_code"),
		ERR_FILE_UNRECOGNIZED,
		"dry-run artifact report 应保留未识别文件错误。"
	)
	assert_eq(
		GFVariantData.get_option_int(real_run_artifact_report, "error_code"),
		ERR_FILE_UNRECOGNIZED,
		"真实路由 artifact report 应保留未识别文件错误。"
	)
	for artifact_report: Dictionary in [dry_run_artifact_report, real_run_artifact_report]:
		assert_eq(
			GFVariantData.get_option_string_name(artifact_report, "status"),
			GFGeneratedArtifactReport.STATUS_FAILED,
			"未识别扩展名应形成 failed artifact report。"
		)
	assert_true(
		GFVariantData.get_option_bool(dry_run_artifact_report, "dry_run"),
		"dry-run 失败报告应保留标记。"
	)
	assert_false(
		GFVariantData.get_option_bool(real_run_artifact_report, "dry_run"),
		"真实保存失败报告不得冒充 dry-run。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"扩展名预检失败不得创建文件。"
	)


func test_pipeline_resource_extension_matching_is_case_insensitive() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("resource_extension_case")
	var output_path: String = _track_path("user://gf_config_pipeline_resource_extension_%d.TRES" % Time.get_ticks_usec())

	var dry_run_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			output_path,
			{ "output_format": &"resource", "dry_run": true, },
		]
	)
	var real_run_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			output_path,
			{ "output_format": &"resource", },
		]
	)

	assert_true(
		GFVariantData.get_option_bool(dry_run_result, "success"),
		"ResourceSaver dry-run 扩展名匹配应忽略大小写。"
	)
	assert_eq(
		GFVariantData.get_option_int(dry_run_result, "error_code"),
		OK,
		"合法大写扩展名 dry-run 应通过。"
	)
	assert_true(
		GFVariantData.get_option_bool(real_run_result, "success"),
		"ResourceSaver 真实保存扩展名匹配应忽略大小写。"
	)
	assert_eq(
		GFVariantData.get_option_int(real_run_result, "error_code"),
		OK,
		"合法大写扩展名真实保存应通过。"
	)
	assert_true(
		FileAccess.file_exists(output_path),
		"合法大写扩展名真实保存应创建资源文件。"
	)


func test_pipeline_resource_target_rejects_trailing_directory_uri() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("resource_directory_uri")
	var output_path: String = "user://gf_config_pipeline_resource_directory_%d/" % Time.get_ticks_usec()

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			output_path,
			{ "output_format": &"resource", "dry_run": true, },
		]
	)

	assert_false(
		GFVariantData.get_option_bool(save_result, "success"),
		"resource 输出必须指向文件 URI。"
	)
	assert_eq(
		GFVariantData.get_option_int(save_result, "error_code"),
		ERR_INVALID_PARAMETER,
		"尾随目录 URI 应由公开保存入口报告参数错误。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(save_result, "format"),
		&"resource",
		"失败结果应保留 resource 格式。"
	)
	assert_false(
		GFVariantData.get_option_bool(save_result, "written"),
		"目录 URI 失败不得产生写入。"
	)


func test_pipeline_explicit_json_format_keeps_non_json_extension_policy() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("explicit_json_extension")
	var output_path: String = _track_path("user://gf_config_pipeline_explicit_json_%d.unknown" % Time.get_ticks_usec())

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			output_path,
			{ "output_format": &"json", "dry_run": true, },
		]
	)

	assert_true(
		GFVariantData.get_option_bool(save_result, "success"),
		"显式 JSON 格式不应套用 ResourceSaver 扩展名策略。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(save_result, "format"),
		&"json",
		"显式 JSON 格式应保持不变。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"显式 JSON dry-run 不得创建文件。"
	)


func test_project_generator_preserves_direct_write_receipt_without_line_mappings() -> void:
	var generator: GFConfigAccessGenerator = preload("res://tests/gf_core/tools/config_pipeline/fixtures/project_export_generator.gd").new()
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	var path: String = _track_path("user://gf_config_direct_%d.js" % Time.get_ticks_usec())
	var result: Dictionary = generator.generate_with_report(
		[schema],
		path
	)
	var success: bool = result.success
	var written: bool = result.written
	var source_map: Array = result.source_map
	var digest: String = result.source_sha256
	assert_true(success)
	assert_true(written)
	assert_eq(source_map, [])
	assert_eq(
		digest,
		FileAccess.get_sha256(path)
	)
	var source: String = FileAccess.get_file_as_string(path)
	assert_true(source.contains("items"))
	var status: StringName = GFConfigAccessGenerator.trace_source_line(
		result,
		source,
		1,
		[]
	).status
	assert_eq(status, &"unmapped")


class InvalidMapGenerator extends GFConfigAccessGenerator:
	var invalid_map: Variant

	func build_source_with_report(
		schemas: Array,
		access_class_name: String = DEFAULT_CLASS_NAME,
		provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
		options: Dictionary = {}
	) -> Dictionary:
		var result: Dictionary = super.build_source_with_report(
			schemas,
			access_class_name,
			provider_accessor,
			options
		)
		if invalid_map == null:
			var _removed: bool = result.erase("source_map")
		else:
			result.source_map = invalid_map
		return result


func test_generator_rejects_missing_or_malformed_maps_before_either_writer() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("access_invalid_map")
	var generator: InvalidMapGenerator = InvalidMapGenerator.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		null,
		null,
		generator
	)
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	var span: Dictionary = {
		"first": 1,
		"last": 2,
		"table": "items",
		"field": "",
	}
	for invalid: Variant in [
		null,
		{},
		[1],
		[{}],
		[span, span],
	]:
		generator.invalid_map = invalid
		var path: String = _track_path("user://gf_bad_map_%d.gd" % Time.get_ticks_usec())
		var result: Dictionary = generator.generate_with_report(
			[schema],
			path
		)
		var success: bool = result.success
		var written: bool = result.written
		var error_code: int = result.error_code
		assert_false(success)
		assert_false(written)
		assert_eq(error_code, ERR_INVALID_DATA)
		assert_false(FileAccess.file_exists(path))
		var access: Dictionary = pipeline.generate_access(database, path)
		var access_success: bool = access.success
		var access_error: int = access.error_code
		var artifact_written: bool = access.artifact_report.written
		assert_false(access_success)
		assert_eq(access_error, ERR_INVALID_DATA)
		assert_false(artifact_written)
		assert_false(FileAccess.file_exists(path))


func test_pipeline_generate_access_dry_run_reports_artifact_without_writing() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("access_dry_run")
	var output_path: String = _track_path("user://gf_config_pipeline_access_dry_run_%d.gd" % Time.get_ticks_usec())

	var access_result: Dictionary = _call_pipeline(
		&"generate_access",
		[
			database,
			output_path,
			"DryRunConfigAccess",
			"null",
			{ "dry_run": true, },
		]
	)
	var artifact_report: Dictionary = GFVariantData.get_option_dictionary(access_result, "artifact_report")

	assert_true(
		GFVariantData.get_option_bool(access_result, "success"),
		"访问器 dry-run 生成应报告成功。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(artifact_report, "status"),
		GFGeneratedArtifactReport.STATUS_NEW,
		"artifact_report 应报告 new。"
	)
	assert_true(
		GFVariantData.get_option_bool(artifact_report, "dry_run"),
		"artifact_report 应保留 dry_run 标记。"
	)
	assert_false(
		GFVariantData.get_option_bool(artifact_report, "written"),
		"dry-run 不应写入访问器。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"访问器 dry-run 不应创建输出文件。"
	)


func test_pipeline_loads_json_source_with_auto_format() -> void:
	var json_path: String = _write_text(
		"user://gf_config_pipeline_items_%d.json" % Time.get_ticks_usec(),
		"{\"b\":{\"id\":2,\"name\":\"Ether\",\"power\":3.0},\"a\":{\"id\":1,\"name\":\"Potion\",\"power\":2.5}}"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = json_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_AUTO
	source.schema = _make_item_schema()

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)

	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"JSON 来源应按扩展名自动解析。"
	)
	assert_not_null(table, "JSON 来源应构建表资源。")
	assert_eq(
		table.get_table_key(),
		&"items",
		"表名应可从 schema 推断。"
	)
	assert_eq(
		GFVariantData.get_option_int(
			table.records[0],
			"id"
		),
		1,
		"Dictionary 形式 JSON 表应按键排序保持确定性。"
	)


func test_pipeline_loads_config_file_source_with_auto_format() -> void:
	var cfg_path: String = _write_text(
		"user://gf_config_pipeline_items_%d.cfg" % Time.get_ticks_usec(),
		"[1]\nname=\"Potion\"\npower=2.5\n\n[2]\nname=\"Ether\"\npower=3\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = cfg_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_AUTO
	source.schema = _make_item_schema()
	source.parse_options = { "section_field": &"id", }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)
	var first_record: Dictionary = table.records[0] if table != null and not table.records.is_empty() else {}

	assert_eq(
		source.get_resolved_format(),
		GFConfigPipelineTableSource.FORMAT_CONFIG_FILE,
		"cfg 扩展名应被自动识别为 ConfigFile。"
	)
	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"ConfigFile 来源应能构建表资源。"
	)
	assert_not_null(table, "ConfigFile 来源应返回表资源。")
	assert_eq(
		GFVariantData.get_option_string_name(table.metadata, "source_format"),
		GFConfigPipelineTableSource.FORMAT_CONFIG_FILE,
		"表 metadata 应记录 ConfigFile 来源格式。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_record, "id"),
		1,
		"section 名应按 schema 转为 id。"
	)
	assert_eq(
		GFVariantData.get_option_float(first_record, "power"),
		2.5,
		"ConfigFile 数值应按 schema 保留或转换。"
	)


func test_pipeline_loads_xlsx_source_with_auto_format() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_items_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"Potion",
					"2.5",
				]
			),
			PackedStringArray(
				[
					"2",
					"Ether",
					"3",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_AUTO
	source.schema = _make_item_schema()
	source.parse_options = { "sheet_name": "Items" }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")
	var first_record: Dictionary = table.records[0] if table != null and not table.records.is_empty() else {}

	assert_eq(
		source.get_resolved_format(),
		GFConfigPipelineTableSource.FORMAT_XLSX,
		"xlsx 扩展名应被自动识别。"
	)
	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"XLSX 来源应能构建表资源。"
	)
	assert_true(
		GFVariantData.get_option_bool(report, "ok"),
		"XLSX 构建报告应通过校验。"
	)
	assert_not_null(table, "XLSX 来源应返回表资源。")
	assert_eq(
		GFVariantData.get_option_string_name(table.metadata, "source_format"),
		GFConfigPipelineTableSource.FORMAT_XLSX,
		"表 metadata 应记录 xlsx 来源格式。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_record, "id"),
		1,
		"XLSX 字符串 ID 应按 schema 转为 int。"
	)
	assert_eq(
		GFVariantData.get_option_float(first_record, "power"),
		2.5,
		"XLSX 字符串数值应按 schema 转为 float。"
	)


func test_pipeline_xlsx_resolves_scoped_namespace_uris() -> void:
	var main: String = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
	var rel: String = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
	var xml: String = '<x:worksheet xmlns:x="%s"><x:sheetData>' % main
	xml += '<x:row r="1"><x:c r="A1" t="inlineStr"><x:is><x:t>id</x:t></x:is></x:c>'
	xml += '<x:c r="B1" t="inlineStr"><x:is><x:t>name</x:t></x:is></x:c>'
	xml += '<x:c r="C1" t="inlineStr"><x:is><x:t>power</x:t></x:is></x:c></x:row>'
	xml += '<x:row r="2"><x:c r="A2"><x:v>1</x:v></x:c><x:c r="B2" t="s"><x:v>0</x:v></x:c>'
	xml += '<x:c r="C2"><x:v>9</x:v></x:c></x:row></x:sheetData></x:worksheet>'
	var workbook: String = _xlsx_workbook_xml("Items").replace("xmlns:r=", "xmlns:z=").replace("r:id=", "z:id=")
	var strings: String = '<x:sst xmlns:x="%s"><ext xmlns:x="urn:other"/><x:si><x:t>apple</x:t></x:si></x:sst>' % main
	var rels: String = '<p:Relationships xmlns:p="http://schemas.openxmlformats.org/package/2006/relationships">'
	rels += '<p:Relationship Id="sst" Type="%s/sharedStrings" Target="sharedStrings.xml"/>' % rel
	rels += '<p:Relationship Id="rId1" Type="%s/worksheet" Target="worksheets/sheet1.xml"/></p:Relationships>' % rel
	var valid: Dictionary = {
		"workbook": workbook,
		"relationships": rels,
		"worksheet": xml,
		"shared_strings": strings,
	}
	var variants: Array[Dictionary] = [
		{},
		{ "shared_strings": strings.replace(main, "urn:wrong") },
		{ "worksheet": xml.replace(main, "urn:wrong") },
		{ "workbook": workbook.replace(rel, "urn:wrong") },
		{ "workbook": workbook.replace("z:id=", "id=") },
		{ "workbook": "" },
		{ "workbook": workbook.replace("z:id=", "missing:id=") },
		{ "worksheet": xml.replace("<x:sheetData>", '<x:sheetData xmlns:x="urn:wrong">') },
		{ "relationships": rels.replace("xmlns:p=", "xmlns:q=") },
	]
	for variant: Dictionary in variants:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.source_path = _write_xlsx_with_xml_overrides(
			"user://gf-author/gf_namespace_%d.xlsx" % Time.get_ticks_usec(),
			"Items",
			[],
			valid.merged(variant, true)
		)
		source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
		source.schema = _make_item_schema()
		var result: Dictionary = _call_pipeline(
			&"build_table",
			[source]
		)
		var success: bool = result.success
		assert_eq(
			success,
			variant.is_empty(),
			str(result.get("error"))
		)
		if variant.is_empty() and success:
			var table: GFConfigTableResource = _get_table_from_result(result)
			var item_name: String = table.records[0].name
			assert_eq(item_name, "apple")


func test_strict_xlsx_export_preserves_sheet_order_across_prefixes_and_rejects_invalid_parts() -> void:
	var uri: String = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
	var workbook: String = _xlsx_workbook_xml("First").replace("</sheets>", '<sheet name="Second" sheetId="2" r:id="rId2"/></sheets>')
	var rels: String = _xlsx_workbook_relationships_xml().replace("sheet1.xml", "sheet2.xml").replace(
		"</Relationships>",
		_worksheet_relation(2).replace("sheet2.xml", "sheet1.xml") + _strings_relation() + "</Relationships>"
	)
	var sheet: String = _xlsx_sheet_xml(
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"fruit",
					"9",
				]
			),
		]
	).replace('t="inlineStr"><is><t>fruit</t></is>', 't="s"><v>0</v>')
	var strings: String = '<sst xmlns="%s"><si><t>apple</t></si><si><t>pear</t></si></sst>' % uri
	var root: String = "user://gf-author/gf347-" + GFUuid.generate_v4()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"order"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	for index: int in 2:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.source_path = root + ".xlsx"
		source.table_name = StringName("items%d" % index)
		source.schema = _make_item_schema()
		source.schema.table_name = source.table_name
		source.parse_options = { "sheet_index": index }
		profile.sources.append(source)
	var path: String = _track_path(root + "-profile.tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	var expected: Array = []
	var options: Dictionary = { "strict": true, "write_manifest": false }
	for prefix: String in [
		"",
		"x",
		"表",
		"invalid",
		"missing",
	]:
		var data: String = sheet
		var shared: String = strings
		if prefix == "missing":
			shared = strings.replace(
				' xmlns="%s"' % uri,
				""
			)
		elif not prefix.is_empty():
			data = _prefix_xlsx_part(sheet, prefix)
			shared = _prefix_xlsx_part(strings, prefix)
			if prefix == "invalid":
				shared = shared.replace(uri, "urn:wrong")
		var _xlsx: String = _write_xlsx_with_xml_overrides(
			root + ".xlsx",
			"First",
			[],
			{
				"workbook": workbook,
				"relationships": rels,
				"worksheet": data,
				"second_sheet": data.replace(">0<", ">1<"),
				"shared_strings": shared,
			}
		)
		var previous: String = FileAccess.get_sha256(profile.output_path) if FileAccess.file_exists(profile.output_path) else ""
		var dry: Dictionary = runner.export_profile_path(
			path,
			options.merged({ "dry_run": true })
		)
		if previous.is_empty():
			assert_false(FileAccess.file_exists(profile.output_path))
		else:
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				previous
			)
		var saved: Dictionary = runner.export_profile_path(path, options)
		var valid: bool = prefix not in ["invalid", "missing"]
		assert_eq(
			GFVariantData.get_option_bool(dry, "success"),
			valid,
			str(dry.get("error"))
		)
		assert_eq(
			GFVariantData.get_option_bool(saved, "success"),
			valid,
			str(saved.get("error"))
		)
		if not valid:
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				previous
			)
			continue
		if not saved["success"]:
			continue
		var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_eq(
			db.tables.size(),
			2
		)
		var actual: Array = []
		for table: GFConfigTableResource in db.tables:
			actual.append([table.table_name, table.records])
		if prefix.is_empty():
			assert_eq(
				GFVariantData.get_option_string(
					db.tables[0].records[0],
					"name"
				),
				"pear"
			)
			assert_eq(
				GFVariantData.get_option_string(
					db.tables[1].records[0],
					"name"
				),
				"apple"
			)
			expected = actual
		else:
			assert_eq(actual, expected)


func _prefix_xlsx_part(xml: String, prefix: String) -> String:
	var body: String = xml.substr(xml.find("?>") + 2) if xml.begins_with("<?xml") else xml
	return body.replace(
		"xmlns=",
		"xmlns:%s=" % prefix
	).replace(
		"<",
		"<%s:" % prefix
	).replace(
		"<%s:/" % prefix,
		"</%s:" % prefix
	)


func test_xlsx_sheet_ids_normalize_xml_whitespace_and_check_unsigned_range() -> void:
	var workbook: String = _xlsx_workbook_xml("First").replace("</sheets>", '<sheet name="Second" sheetId="2" r:id="rId2"/></sheets>')
	var relationships: String = _xlsx_workbook_relationships_xml().replace(
		"</Relationships>",
		_worksheet_relation(2) + "</Relationships>"
	)
	var xml: String = _xlsx_sheet_xml(
		[
			PackedStringArray(["id"]),
			PackedStringArray(["1"]),
		]
	)
	var valid: Array[String] = [
		"0",
		" 000 ",
		"+0",
		"-0",
		" -00 ",
		"65534",
		"65535",
		"1",
		" 1 ",
		"&#9;1&#9;",
		"&#10;1&#13;",
		"0001",
		"+1",
		"4294967295",
	]
	var invalid: Array[String] = [
		"",
		" ",
		"+",
		"-",
		"-1",
		"-01",
		"+-0",
		"--0",
		"1 2",
		" 002 ",
		"4294967296",
		"18446744073709551617",
		"&#160;1",
		"+ 1",
	]
	var selectors: Array[Dictionary] = [
		{ "sheet_name": "First" },
		{ "sheet_index": 0 },
		{
			"sheet_names": ["First"],
		},
	]
	for raw_id: String in valid + invalid:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.source_path = _write_xlsx_with_xml_overrides(
			"user://gf-author/gf_sheet_id_%d.xlsx" % Time.get_ticks_usec(),
			"First",
			[],
			{
				"workbook": workbook.replace(
					'sheetId="1"',
					'sheetId="%s"' % raw_id
				),
				"relationships": relationships,
				"worksheet": xml,
				"second_sheet": xml,
			}
		)
		source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
		for options: Dictionary in selectors:
			source.parse_options = options
			var read_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(source)
			var result: Dictionary = GFConfigPipelineLayoutStage.new().decode_source(source, read_result)
			assert_eq(
				GFVariantData.get_option_bool(result, "success"),
				valid.has(raw_id),
				"%s / %s"
				% [raw_id, options]
			)


func test_strict_xlsx_checks_index_and_all_relationships_before_writing() -> void:
	var root: String = "user://gf-author/gf_xlsx_selection_" + GFUuid.generate_v4()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"selection"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	var path: String = _track_path(root + "-profile.tres")
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = root + ".xlsx"
	source.table_name = &"items"
	source.schema = _make_item_schema()
	profile.sources.append(source)
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	var workbook: String = _xlsx_workbook_xml("First").replace("</sheets>", '<sheet name="Second" sheetId="2" r:id="rId2"/></sheets>')
	var rels: String = _xlsx_workbook_relationships_xml().replace(
		"</Relationships>",
		_worksheet_relation(2) + "</Relationships>"
	)
	var sheet: String = _xlsx_sheet_xml(
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"apple",
					"9",
				]
			),
		]
	)
	var parts: Dictionary = {
		"workbook": workbook,
		"relationships": rels,
		"worksheet": sheet,
		"second_sheet": sheet.replace("apple", "pear"),
	}
	var extra: String = _worksheet_relation(3).replace("sheet3.xml", "sheet1.xml").replace('/worksheet"', '/chartsheet"')
	var types: String = _xlsx_content_types_xml(parts)
	var package_rels: String = _xlsx_root_relationships_xml()
	var data_rels: String = rels.replace("sheet1.xml", "sheet1.data")
	var extra_parts: Dictionary = { "xl/worksheets/sheet1.data": sheet }
	var worksheet_type: String = "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"
	var chart_type: String = worksheet_type.replace(".worksheet+", ".chartsheet+")
	var data_types: String = types.replace(
		"</Types>",
		'<Default Extension="DaTa" ContentType="%s"/></Types>' % worksheet_type
	)
	var wrong_data_types: String = data_types.replace(
		'Extension="DaTa" ContentType="%s"' % worksheet_type,
		'Extension="DaTa" ContentType="%s"' % chart_type
	)
	var valid: Array[Dictionary] = [
		{},
		{ "root_relationships": package_rels.replace("xl/workbook.xml", "/xl/workbook.xml") },
		{ "relationships": rels.replace("worksheets/sheet1.xml", "./worksheets/./sheet1.xml") },
		{
			"relationships": data_rels,
			"extra_parts": extra_parts,
			"content_types": data_types,
		},
		{
			"relationships": data_rels,
			"extra_parts": extra_parts,
			"content_types": wrong_data_types.replace("sheet1.xml", "sheet1.data"),
		},
		{
			"relationships": data_rels,
			"extra_parts": extra_parts,
			"content_types": data_types.replace("application/xml", chart_type),
		},
		{ "worksheet": sheet.replace("apple", "ap<?audit a > b ?>ple") },
		{ "workbook": workbook.replace("<sheets>", '<sheets label="a>b"><?safe?>') },
		{ "content_types": types + "<!-- 结束 -->" },
		{ "root_relationships": _xlsx_root_relationships_xml() + "<!-- 结束 -->" },
		{ "content_types": types + "<?audit > <Override/> ?>\n<!--ok--><?done?>" },
		{ "content_types": types.replace("</Types>", "</Types >") },
		{ "content_types": types.replace("<Types ", '<Types label="x>y" ') + "<!--ok-->" },
		{ "worksheet": sheet.replace("</c>", "</c >").replace("</row>", "</row\t>") },
		{ "workbook": workbook.replace("rId1", "页_1.a-2"), "relationships": rels.replace("rId1", "页_1.a-2") },
		{ "index": 0, "second_sheet": "<invalid/>" },
		{ "index": 1 },
		{ "index": 1, "relationships": rels.replace("http://schemas.openxmlformats.org/officeDocument/2006/", "http://purl.oclc.org/ooxml/officeDocument/") },
	]
	var property_rel: String = '<Relationship Id="props" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="xl/worksheets/./sheet2.xml"/>'
	var property_type: String = '<Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>'
	var invalid: Array[Dictionary] = [
		{ "relationships": rels.replace("sheet1.xml", "sheet<?hide?>1.xml") },
		{ "workbook": workbook.replace("</workbook>", "</work<?hide?>book>") },
		{ "workbook": workbook.replace("<sheet name=", "<sh<?foo?>eet name=") },
		{ "workbook": workbook.replace("<sheets>", '<sheets label="a>b<?bad?>">') },
		{ "worksheet": sheet.replace("apple", "ap&#1<?hide?>12;le") },
		{
			"relationships": data_rels,
			"extra_parts": extra_parts,
			"content_types": wrong_data_types,
		},
		{
			"relationships": data_rels,
			"extra_parts": extra_parts,
			"content_types": data_types.replace(
				"</Types>",
				'<Override PartName="/xl/worksheets/sheet1.data" ContentType="%s"/></Types>' % chart_type
			),
		},
		{ "root_relationships": package_rels.replace("xl/workbook.xml", "xl/workbook.xml/") },
		{ "root_relationships": package_rels.replace("xl/workbook.xml", "//xl/workbook.xml") },
		{ "content_types": types.trim_suffix(">") },
		{ "content_types": types.replace("</Types>", "</Type >") },
		{ "content_types": types + "<Types/>" },
		{ "content_types": types + "<!--ok-->garbage" },
		{ "content_types": types + "<?audit>" },
		{ "content_types": types + "<!--truncated>" },
		{ "content_types": types + "<!--bad--comment-->" },
		{ "content_types": types + "<?xml version='1.0'?>" },
		{
			"relationships": rels.replace(
				"</Relationships>",
				extra + "</Relationships>"
			),
		},
		{
			"relationships": rels.replace(
				_worksheet_relation(1),
				extra + _worksheet_relation(1)
			),
		},
		{ "relationships": rels.replace('/worksheet"', '\\worksheet"') },
		{ "relationships": rels.replace('/worksheet"', '//worksheet"') },
		{
			"root_relationships": _xlsx_root_relationships_xml().replace(
				"</Relationships>",
				property_rel + "</Relationships>"
			),
		},
		{
			"content_types": _xlsx_content_types_xml().replace(
				"</Types>",
				property_type + "</Types>"
			),
		},
		{ "content_types": types.replace("spreadsheetml.worksheet+xml", "spreadsheetml.chartsheet+xml") },
		{ "content_types": _xlsx_content_types_xml().replace("/content-types", "/invalid") },
		{ "root_relationships": _xlsx_root_relationships_xml().replace("/package/2006/relationships", "/invalid") },
		{ "workbook": workbook.replace('sheetId="1"', 'sheetId="1" sheetId="2"') },
		{ "workbook": workbook.replace('name="First"', 'name="First" name="Second"') },
		{ "relationships": rels.replace('Id="rId2"', 'Id="rId2" Id="rId2"') },
		{ "relationships": rels.replace('Target="worksheets/sheet1.xml"', 'Target="worksheets/sheet1.xml" Target="worksheets/sheet2.xml"') },
		{ "relationships": rels.replace('/worksheet"', '/styles"') },
		{
			"relationships": rels.replace(
				_worksheet_relation(2),
				_worksheet_relation(2).replace('/worksheet"', '/styles"')
			),
		},
		{
			"relationships": rels.replace(
				_worksheet_relation(2),
				'<Relationship Id="rId2" Target="worksheets/sheet2.xml"/>'
			),
		},
		{ "relationships": rels.replace('Id="rId2"', 'Id="rId2" TargetMode="External"') },
		{ "relationships": rels.replace("worksheets/sheet2.xml", "./workbook.xml") },
		{ "index": 1, "second_sheet": "<invalid/>" },
	]
	var bare: String = sheet.substr(sheet.find("<worksheet"))
	for prefix: String in [
		"",
		'<?xml version="1.0"?>',
		"<!-- ? -->",
	]:
		valid.append({ "worksheet": prefix + bare.replace("apple", "a<!--ok-->&#112;ple") })
		valid.append({ "worksheet": prefix + bare.replace("apple", "a<!---->p<!--x-y-->ple") + "<!--ok-->" })
		for comment: String in [
			"<!--bad--comment-->",
			"<!--bad--->",
			"<!--bad---->",
		]:
			invalid.append(
				{
					"worksheet": prefix + bare.replace(
						"apple",
						"a" + comment + "pple"
					),
				}
			)
			invalid.append({ "worksheet": prefix + bare + comment })
			invalid.append(
				{
					"workbook": workbook.replace(
						"<sheets>",
						"<sheets>" + comment
					),
				}
			)
		for split: String in [
			"a&#1<!--x-->12;ple",
			"a&#1<![CDATA[]]>12;ple",
			"A&am<!--x-->p;B",
			"A&am<![CDATA[]]>p;B",
		]:
			invalid.append({ "worksheet": prefix + bare.replace("apple", split) })
		invalid.append({ "worksheet": prefix + bare.replace('r="A1"', 'r="A<!--x-->1"') })
	for target: String in [
		"worksheets/sheet1.xml/",
		"worksheets/sheet1.xml/.",
		"worksheets/sheet1.xml/child/..",
		"worksheets//sheet1.xml",
		"//xl/worksheets/sheet1.xml",
		"worksheets\\sheet1.xml",
	]:
		invalid.append({ "relationships": rels.replace("worksheets/sheet1.xml", target) })
	for bad_id: String in [
		"a b",
		"1id",
		":id",
		"a:b",
		"rId2",
	]:
		invalid.append({ "workbook": workbook.replace("rId1", bad_id), "relationships": rels.replace("rId1", bad_id), })
	for value: Variant in [
		"oops",
		"1",
		-0.5,
		1.75,
		1.0,
		-1,
		2,
		false,
		null,
		{},
	]:
		invalid.append({ "index": value })
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var cases: Array[Dictionary] = valid + invalid
	for index: int in cases.size():
		var variant: Dictionary = cases[index]
		var xlsx: Dictionary = parts.merged(variant, true)
		source.parse_options = {}
		if xlsx.has("index"):
			source.parse_options["sheet_index"] = xlsx["index"]
		var _xlsx: String = _write_xlsx_with_xml_overrides(
			source.source_path,
			"First",
			[],
			xlsx
		)
		assert_eq(
			ResourceSaver.save(profile, path),
			OK
		)
		var before: String = FileAccess.get_sha256(profile.output_path) if FileAccess.file_exists(profile.output_path) else ""
		var dry: Dictionary = runner.export_profile_path(
			path,
			options.merged({ "dry_run": true })
		)
		var saved: Dictionary = runner.export_profile_path(path, options)
		var expected: bool = index < valid.size()
		assert_eq(
			GFVariantData.get_option_bool(dry, "success"),
			expected,
			str(variant)
		)
		assert_eq(
			GFVariantData.get_option_bool(saved, "success"),
			expected,
			str(variant)
		)
		if expected and saved["success"]:
			var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
			var item_name: String = db.tables[0].records[0].name
			assert_eq(
				item_name,
				"pear" if variant.get("index") == 1 else "apple"
			)
		else:
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				before
			)


func test_xlsx_requires_matching_part_types_before_publishing_in_both_modes() -> void:
	var root: String = "user://gf-author/gf_part_types_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"apple",
				"9",
			]
		),
	]
	var types: String = _xlsx_content_types_xml()
	var sheet: String = _xlsx_sheet_xml(rows).replace("apple", "pear")
	var role: String = "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"
	var data: Dictionary = {
		"relationships": _xlsx_workbook_relationships_xml().replace("sheet1.xml", "sheet1.data"),
		"extra_parts": { "xl/worksheets/sheet1.data": sheet },
	}
	var defaults: String = types.replace(
		"</Types>",
		'<Default Extension="DATA" ContentType="%s"/></Types>' % role
	)
	var conflict: String = defaults.replace("sheet1.xml", "sheet1.data").replace(
		'data" ContentType="%s"' % role,
		'data" ContentType="text/xml"'
	)
	var bad: Array[Dictionary] = [
		{ "omit_types": true },
		{ "content_types": '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types" label="x>y" /><!--ok-->' },
		{ "content_types": types.replace("workbook.xml", "other.xml") },
		{ "content_types": types.replace("sheet1.xml", "other.xml") },
		{ "content_types": types.replace("relationships+xml", "invalid+xml") },
		{ "content_types": types, "shared_strings": '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"/>' },
		data.merged({ "content_types": types.replace("application/xml", role) }),
		data.merged({ "content_types": conflict }),
	]
	var extension: String = '<Relationship Id="custom" Type="urn:example" Target="extra.bin"/>'
	var good: Array[Dictionary] = [
		{
			"relationships": _xlsx_workbook_relationships_xml().replace(
				"</Relationships>",
				extension + "</Relationships>"
			),
			"extra_parts": { "xl/extra.bin": "unused" },
		},
		data.merged({ "content_types": defaults }),
		data.merged({ "content_types": types.replace("sheet1.xml", "sheet1.data") }),
	]
	for strict: bool in [false, true]:
		var options: Dictionary = { "strict": strict, "write_manifest": false }
		source.source_path = _write_xlsx_with_xml_overrides(
			root + ".xlsx",
			"Items",
			rows,
			good[0]
		)
		assert_true(
			is_same(
				pipeline.export_profile(profile, options).get("success"),
				true
			)
		)
		var digest: String = FileAccess.get_sha256(profile.output_path)
		assert_false(digest.is_empty())
		for variant: Dictionary in bad + good:
			var ok: bool = good.has(variant)
			source.source_path = _write_xlsx_with_xml_overrides(
				source.source_path,
				"Items",
				rows,
				variant.merged({ "worksheet": sheet })
			)
			var before: String = FileAccess.get_sha256(profile.output_path)
			var preview: Dictionary = pipeline.export_profile(
				profile,
				options.merged({ "dry_run": true })
			)
			assert_true(
				is_same(
					preview.get("success"),
					ok
				),
				str(variant)
			)
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				before
			)
			var published: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				is_same(
					published.get("success"),
					ok
				),
				str(variant)
			)
			if not ok:
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					digest
				)
			else:
				var record: Dictionary = _load_database_resource(profile.output_path).tables[0].records[0]
				assert_true(
					is_same(
						record.get("name"),
						"pear"
					)
				)


func test_strict_xlsx_reads_only_declared_workbook_and_shared_strings() -> void:
	var root: String = "user://gf-author/gf_package_" + GFUuid.generate_v4()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"relations"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = root + ".xlsx"
	source.schema = _make_item_schema()
	source.parse_options = { "sheet_name": "Items" }
	profile.sources.append(source)
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"apple",
				"9",
			]
		),
	]
	var sheet: String = _xlsx_sheet_xml(rows)
	var rels: String = _xlsx_workbook_relationships_xml().replace(
		"</Relationships>",
		_strings_relation() + "</Relationships>"
	).replace("worksheets/sheet1.xml", "../sheets/data.xml").replace("sharedStrings.xml", "/words/strings2.xml")
	var package: String = _xlsx_root_relationships_xml().replace("xl/workbook.xml", "current/book.xml")
	var types: String = _xlsx_content_types_xml().replace("xl/workbook.xml", "current/book.xml").replace("xl/worksheets/sheet1.xml", "sheets/data.xml").replace("</Types>", '<Override PartName="/words/strings2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml"/></Types>')
	var strings: String = '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>pear</t></si></sst>'
	var shared_sheet: String = sheet.replace('t="inlineStr"><is><t>apple</t></is>', 't="s"><v>0</v>')
	var parts: Dictionary = {
		"current/book.xml": _xlsx_workbook_xml("Items"),
		"current/_rels/book.xml.rels": rels,
		"sheets/data.xml": shared_sheet,
		"words/strings2.xml": strings,
		"xl/sharedStrings.xml": strings.replace("pear", "apple"),
	}
	var variants: Array[Dictionary] = [
		{ "expect": "ap\np\nle", "sheet": sheet.replace("apple", "ap\r\np\rle") },
		{ "expect": "pe\nar", "strings": strings.replace("pear", "pe\r\nar") },
		{ "expect": "ap\nple", "sheet": sheet.replace("apple", "ap<![CDATA[\r\n]]>ple") },
		{ "expect": "ap\rple", "sheet": sheet.replace("apple", "ap&#13;ple") },
		{ "expect": "ap\nple", "sheet": sheet.replace('t="inlineStr"><is><t>apple</t></is>', 't="str"><f>"apple"</f><v>ap\r\nple</v>'), },
		{ "expect": "A&B😀", "sheet": sheet.replace("apple", "A&amp;B&#x1F600;") },
		{ "expect": "😀]]>", "strings": strings.replace("pear", "&#00000128512;]]&gt;") },
		{ "expect": "ap&#0;ple", "sheet": sheet.replace("apple", "ap<![CDATA[&#0;]]>ple") },
		{ "expect": "pear", "strings": strings.replace("pear", "pe<!--&#xD800;]]>-->ar") },
		{ "expect": "apple", "sheet": sheet.replace('r="B2"', 'r="B2" label="]]>"') },
		{ "strings": strings.replace("pear", "pe&#0;ar") },
		{ "strings": strings.replace("pear", "pe]]>ar") },
		{ "rels": rels.replace('Id="sst"', 'Id="sst&#55296;"') },
		{ "types": types.replace('<Types ', '<Types label="&#x110000;" ') },
		{ "root": package.replace('Id="rId1"', 'Id="bad&#1;"') },
		{ "expect": "ap<?audit?>ple", "sheet": sheet.replace("apple", "ap<![CDATA[<?audit?>]]>ple") },
		{ "expect": "pe<?audit?>ar", "strings": strings.replace("pear", "pe<![CDATA[<?audit?>]]>ar") },
		{ "expect": "apple", "sheet": sheet.replace("apple", "ap<!--<?ignored-->ple") },
		{ "expect": "pear" },
		{ "expect": "pear", "strings": strings.replace("pear", "pe<?audit x > y ?>ar") },
		{ "expect": "apple", "sheet": sheet.replace("apple", "ap<?audit x > hi ?>ple") },
		{
			"expect": "pear",
			"types": types.replace("<Types ", "<?audit x > y ?><Types "),
			"root": package.replace("<Relationships ", "<?audit x > y ?><Relationships "),
		},
		{ "root": package.replace("current/book.xml", "missing.xml") },
		{ "root": package.replace('Id="rId1"', 'Id="rId1" TargetMode="External"') },
		{ "root": package.replace("</Relationships>", '<Relationship Id="dup" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>') },
		{ "rels": rels.replace("strings2.xml", "missing.xml") },
		{ "rels": rels.replace("/words/strings2.xml", "../sheets/data.xml") },
		{ "rels": rels.replace("sharedStrings", "styles") },
		{
			"rels": rels.replace(
				"</Relationships>",
				_strings_relation().replace('Id="sst"', 'Id="dup"').replace("sharedStrings.xml", "/xl/sharedStrings.xml") + "</Relationships>"
			),
		},
		{ "types": types.replace("spreadsheetml.sharedStrings+xml", "spreadsheetml.styles+xml") },
		{ "sheet": sheet.replace("apple", "ap<?audit x >ple") },
		{ "strings": strings.replace("<si>", '<q:preview xmlns:q="urn:preview"><si><t>WRONG</t></si></q:preview><si>') },
		{ "strings": strings.replace("</si>", "<si><t>WRONG</t></si></si>") },
		{ "strings": strings.replace("<si>", "<si><preview><r><t>WRONG</t></r></preview>") },
		{ "expect": "pear", "strings": strings.replace("<si>", '<extLst><ext uri="urn:sample"><si><t>WRONG</t></si></ext></extLst><si>') },
	]
	for variant: Dictionary in variants:
		parts["current/_rels/book.xml.rels"] = variant.get("rels", rels)
		parts["sheets/data.xml"] = variant.get("sheet", shared_sheet)
		parts["words/strings2.xml"] = variant.get("strings", strings)
		var _xlsx: String = _write_xlsx_with_xml_overrides(
			source.source_path,
			"Items",
			rows,
			{
				"content_types": variant.get("types", types),
				"root_relationships": variant.get("root", package),
				"extra_parts": parts,
			}
		)
		var dry: Dictionary = _call_pipeline(
			&"export_profile",
			[
				profile,
				options.merged({ "dry_run": true }),
			]
		)
		var before: String = FileAccess.get_sha256(profile.output_path) if FileAccess.file_exists(profile.output_path) else ""
		var saved: Dictionary = _call_pipeline(
			&"export_profile",
			[profile, options]
		)
		assert_eq(
			GFVariantData.get_option_bool(dry, "success"),
			variant.has("expect"),
			str(
				[
					variant,
					dry.get("error"),
					dry.get("report"),
				]
			)
		)
		assert_eq(
			GFVariantData.get_option_bool(saved, "success"),
			variant.has("expect"),
			str(variant)
		)
		if variant.has("expect") and saved.success:
			var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
			var actual_name: String = db.tables[0].records[0].name
			assert_eq(
				actual_name,
				GFVariantData.get_option_string(variant, "expect")
			)
		else:
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				before
			)


func test_xlsx_non_data_tabs_keep_workbook_indices_but_cannot_supply_data() -> void:
	for kind: String in ["chartsheet", "dialogsheet"]:
		_check_non_data_tab(kind)


func _check_non_data_tab(kind: String) -> void:
	var chart: String = '<sheet name="Chart" sheetId="2" r:id="rId2"/>'
	var workbook: String = _xlsx_workbook_xml("Items").replace(
		"<sheets>",
		"<sheets>" + chart
	)
	var relation: String = _worksheet_relation(2).replace(
		'/worksheet"',
		'/%s"' % kind
	)
	var rels: String = _xlsx_workbook_relationships_xml().replace(
		"</Relationships>",
		relation + "</Relationships>"
	)
	var chart_type: String = '<Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.%s+xml"/>' % kind
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = _write_xlsx_with_xml_overrides(
		"user://gf-author/gf_chart_tabs_" + GFUuid.generate_v4() + ".xlsx",
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"apple",
					"9",
				]
			),
		],
		{
			"workbook": workbook,
			"relationships": rels,
			"content_types": _xlsx_content_types_xml().replace(
				"</Types>",
				chart_type + "</Types>"
			),
			"second_sheet": '<%s xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"/>' % kind,
		}
	)
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.table_name = &"items"
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = _trace_profile(source)
	var export_result: Dictionary = _call_pipeline(
		&"export_profile",
		[
			profile,
			{ "strict": true },
		]
	)
	assert_true(GFVariantData.get_option_bool(export_result, "success"))
	var text: String = _read_text(profile.access_output_path)
	var line: int = text.left(text.find("func get_power(")).count("\n") + 1
	var access_report: Dictionary = export_result.access_result
	var low: Dictionary = GFConfigAccessGenerator.trace_source_line(
		access_report,
		text,
		line,
		profile.sources
	)
	assert_true(GFVariantData.get_option_bool(low, "ok"))
	assert_true(low.has("sheet_index") and low.sheet_index == null)
	var actual: Dictionary = GFConfigPipeline.trace_access_line(
		profile,
		export_result,
		line
	)
	assert_true(GFVariantData.get_option_bool(actual, "ok"))
	assert_eq(
		GFVariantData.get_option_string(actual, "sheet_name"),
		"Items"
	)
	assert_eq(
		GFVariantData.get_option_int(actual, "sheet_index"),
		1
	)
	var valid: Array[Dictionary] = [
		{},
		{ "sheet_index": 1 },
		{ "sheet_name": "Items" },
		{
			"sheet_names": ["Items"],
		},
	]
	var invalid: Array[Dictionary] = [
		{ "sheet_index": 0 },
		{ "sheet_name": "Chart" },
		{
			"sheet_names": ["Items", "Chart"],
		},
	]
	for selector: Dictionary in valid + invalid:
		source.parse_options = selector
		var read: Dictionary = GFConfigPipelineReaderStage.new().read_source(source)
		var result: Dictionary = GFConfigPipelineLayoutStage.new().decode_source(
			source,
			read,
			{ "strict": true }
		)
		var success: bool = GFVariantData.get_option_bool(result, "success")
		assert_eq(
			success,
			valid.has(selector),
			str(selector)
		)
		if success:
			var sheets: Array = GFVariantData.get_option_array(result, "sheets")
			var selected: Dictionary = sheets[0]
			assert_eq(
				GFVariantData.get_option_int(selected, "sheet_index"),
				1
			)
			assert_eq(
				GFVariantData.get_option_string(selected, "sheet_name"),
				"Items"
			)
		else:
			assert_eq(
				GFVariantData.get_option_string(result, "error_kind"),
				"non_data_sheet"
			)
			assert_true(str(result.get("error")).contains("Chart"))


func test_xlsx_strict_utf8_rejects_lossy_parts_but_preserves_encoded_replacement_characters() -> void:
	var root: String = "user://gf-author/gf_sheet_bytes_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"A\ufffdB",
				"9",
			]
		),
	]
	var path: String = root + ".xlsx"
	var sheet: String = _xlsx_sheet_xml(rows)
	var bom: PackedByteArray = PackedByteArray(
		[
			0xef,
			0xbb,
			0xbf,
		]
	)
	source.source_path = _write_xlsx_with_xml_overrides(
		path,
		"Items",
		rows,
		{ "worksheet": bom + sheet.to_utf8_buffer() }
	)
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	var digest: String = FileAccess.get_sha256(profile.output_path)
	assert_false(digest.is_empty())
	var paths: Dictionary[String, String] = {
		"content_types": "[Content_Types].xml",
		"root_relationships": "_rels/.rels",
		"workbook": "xl/workbook.xml",
		"relationships": "xl/_rels/workbook.xml.rels",
		"shared_strings": "xl/sharedStrings.xml",
		"worksheet": "xl/worksheets/sheet1.xml",
	}
	var xml: Dictionary = {
		"content_types": _xlsx_content_types_xml(),
		"root_relationships": _xlsx_root_relationships_xml(),
		"workbook": _xlsx_workbook_xml("Items"),
		"relationships": _xlsx_workbook_relationships_xml(),
		"shared_strings": '<?xml version="1.0" encoding="UTF-8"?><sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>good</t></si></sst>',
		"worksheet": sheet,
	}
	var invalid: Dictionary = {
		"content_types": PackedByteArray([0x80]),
		"root_relationships": PackedByteArray(
			[
				0xf5,
				0x80,
				0x80,
				0x80,
			]
		),
		"workbook": PackedByteArray([0xc0, 0x80]),
		"relationships": PackedByteArray(
			[
				0xed,
				0xa0,
				0x80,
			]
		),
		"shared_strings": PackedByteArray([0xe4, 0xb8]),
		"worksheet": PackedByteArray([0xff]),
	}
	for key: String in xml:
		var content: String = xml[key]
		var bad: PackedByteArray = invalid[key]
		var bytes: PackedByteArray = (content + "<!--").to_utf8_buffer() + bad + "-->".to_utf8_buffer()
		if key == "worksheet":
			var parts: PackedStringArray = content.split("\ufffd")
			bytes = parts[0].to_utf8_buffer() + bad + parts[1].to_utf8_buffer()
		source.source_path = _write_xlsx_with_xml_overrides(
			path,
			"Items",
			rows,
			{ key: bytes }
		)
		_assert_xlsx_encoding_failure(
			pipeline,
			profile,
			digest,
			paths[key],
			"UTF-8"
		)
		var different: String = content.replace('encoding="UTF-8"', "encoding = 'ISO-8859-1'")
		source.source_path = _write_xlsx_with_xml_overrides(
			path,
			"Items",
			rows,
			{ key: different }
		)
		_assert_xlsx_encoding_failure(
			pipeline,
			profile,
			digest,
			paths[key],
			"ISO-8859-1"
		)

	var other: String = sheet.replace("UTF-8", "UTF-16")
	var little_endian: PackedByteArray = PackedByteArray([0xff, 0xfe]) + other.to_utf16_buffer()
	var big_endian: PackedByteArray = little_endian.duplicate()
	for pos: int in range(
		0,
		big_endian.size(),
		2
	):
		big_endian[pos] = little_endian[pos + 1]
		big_endian[pos + 1] = little_endian[pos]
	for bytes: PackedByteArray in [
		other.to_utf8_buffer(),
		little_endian,
		big_endian,
	]:
		source.source_path = _write_xlsx_with_xml_overrides(
			path,
			"Items",
			rows,
			{ "worksheet": bytes }
		)
		_assert_xlsx_encoding_failure(
			pipeline,
			profile,
			digest,
			paths["worksheet"],
			"UTF-16"
		)

	options["dry_run"] = true
	for declaration: String in [
		"",
		" encoding='uTf-8' standalone='yes'",
		' standalone="no"',
	]:
		var valid: String = sheet.replace(' encoding="UTF-8"', declaration)
		source.source_path = _write_xlsx_with_xml_overrides(
			path,
			"Items",
			rows,
			{ "worksheet": valid }
		)
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
	options["strict"] = false
	source.source_path = _write_xlsx_with_xml_overrides(
		path,
		"Items",
		rows,
		{ "worksheet": other }
	)
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(profile, options),
			"success"
		)
	)
	var database: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
	assert_not_null(database)
	if database != null:
		assert_eq(
			GFVariantData.get_option_string(
				database.tables[0].records[0],
				"name"
			),
			"A\ufffdB"
		)


func test_strict_xlsx_validates_raw_references_on_both_sides_of_every_root() -> void:
	var root: String = "user://gf-author/gf_xml_root_" + GFUuid.generate_v4()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = _make_item_schema()
	source.source_path = root + ".xlsx"
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"Apple",
				"9",
			]
		),
	]
	var declaration: String = '<?xml version="1.0" encoding="UTF-8"?>'
	var sheet: String = _xlsx_sheet_xml(rows).trim_prefix(declaration)
	var misc: String = " \r\n\t<!-- &#32; --><?note &#x20;?>"
	var bom: String = String.chr(65279)
	var legal: String = bom + misc + sheet.replace("Apple", "A&#112;ple") + misc
	var _first: String = _write_xlsx_with_xml_overrides(
		source.source_path,
		"Items",
		rows,
		{ "worksheet": legal }
	)
	var baseline: Dictionary = pipeline.export_profile(profile, options)
	assert_true(GFVariantData.get_option_bool(baseline, "success"))
	if not GFVariantData.get_option_bool(baseline, "success"):
		return
	var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
	assert_eq(
		GFVariantData.get_option_string(
			db.tables[0].records[0],
			"name"
		),
		"Apple"
	)
	var digest: String = FileAccess.get_sha256(profile.output_path)
	var pear: String = sheet.replace("Apple", "Pear")
	var parts: Dictionary = {
		"worksheet": ["xl/worksheets/sheet1.xml", pear],
		"workbook": ["xl/workbook.xml", _xlsx_workbook_xml("Items")],
		"content_types": ["[Content_Types].xml", _xlsx_content_types_xml()],
		"root_relationships": ["_rels/.rels", _xlsx_root_relationships_xml()],
		"relationships": ["xl/_rels/workbook.xml.rels", _xlsx_workbook_relationships_xml()],
		"shared_strings": ["xl/sharedStrings.xml", '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si><t>Pear</t></si></sst>',],
	}
	for key: String in parts:
		var part: String = parts[key][0]
		var xml: String = parts[key][1]
		xml = xml.trim_prefix(declaration)
		var prefix: String = "&#32;" if key == "workbook" else "&#x20;"
		var cases: Array[String] = [
			prefix + xml,
			xml + "&#32;",
			xml + bom,
		]
		if key == "worksheet":
			cases.append(declaration + misc + "&#9;" + xml)
			cases.append("<?note ok?>&#10;" + xml)
			cases.append(xml + "<?note ok?>" + bom)
			cases.append(xml + bom + "<!-- ok -->")
			cases.append(xml + "<!-- ok -->" + bom)
			cases.append(declaration + bom + xml)
			cases.append(bom + bom + xml)
		for invalid: String in cases:
			var edits: Dictionary = { "worksheet": pear }
			if key == "shared_strings":
				edits["worksheet"] = pear.replace('t="inlineStr"><is><t>Pear</t></is>', 't="s"><v>0</v>')
			edits[key] = invalid
			var _book: String = _write_xlsx_with_xml_overrides(
				source.source_path,
				"Items",
				rows,
				edits
			)
			for dry: bool in [true, false]:
				var result: Dictionary = pipeline.export_profile(
					profile,
					options.merged({ "dry_run": dry })
				)
				assert_false(
					GFVariantData.get_option_bool(result, "success"),
					part
				)
				var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
				var issues: Array = GFVariantData.get_option_array(report, "issues")
				assert_false(
					issues.is_empty(),
					part
				)
				if not issues.is_empty():
					var issue: Dictionary = issues[0]
					assert_string_contains(
						GFVariantData.get_option_string(issue, "message"),
						part
					)
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					digest,
					part
				)
			var previous: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
			assert_eq(
				GFVariantData.get_option_string(
					previous.tables[0].records[0],
					"name"
				),
				"Apple",
				part
			)


func test_xlsx_attribute_whitespace_precedes_references_and_never_overwrites_ambiguous_sheets() -> void:
	var root: String = "user://gf-author/gf_sheet_names_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"HELLO",
				"9",
			]
		),
	]
	var workbook: String = _xlsx_workbook_xml("First").replace("</sheets>", """<sheet name='Second' sheetId="2" r:id="rId2"/></sheets>""")
	var parts: Dictionary = {
		"relationships": _xlsx_workbook_relationships_xml().replace(
			"</Relationships>",
			_worksheet_relation(2) + "</Relationships>"
		),
		"second_sheet": _xlsx_sheet_xml(rows).replace("HELLO", "SECOND"),
	}
	var digest: String = ""
	var cases: Array[Array] = [
		[
			" ",
			"&#9;",
			{ "sheet_name": "Game Data" },
			true,
		],
		[
			"\t",
			"&#x9;",
			{
				"sheet_names": ["Game Data"],
			},
			true,
		],
		[
			"\n",
			"&#10;",
			{ "sheet_name": "Game Data" },
			true,
		],
		[
			"\r\n",
			"&#13;",
			{ "sheet_name": "Game Data" },
			true,
		],
		[
			"\r",
			"&#9;",
			{},
			true,
		],
		[
			"\t",
			" ",
			{ "sheet_name": "Game Data" },
			false,
		],
		[
			" ",
			"\t",
			{ "sheet_name": "Game Data" },
			false,
		],
		[
			"\n",
			" ",
			{
				"sheet_names": ["Game Data"],
			},
			false,
		],
		[
			" ",
			"\r\n",
			{ "sheet_index": 1 },
			false,
		],
		[
			"\r",
			" ",
			{},
			false,
		],
	]
	for item: Array in cases:
		parts["workbook"] = workbook.replace(
			"First",
			"Game%sData" % item[0]
		).replace(
			"Second",
			"Game%sData" % item[1]
		)
		source.source_path = _write_xlsx_with_xml_overrides(
			root + ".xlsx",
			"Items",
			rows,
			parts
		)
		source.parse_options = item[2]
		var accepted: bool = item[3]
		for dry: bool in [true, false]:
			options["dry_run"] = dry
			var result: Dictionary = pipeline.export_profile(profile, options)
			assert_eq(
				GFVariantData.get_option_bool(result, "success"),
				accepted,
				str([item, result.get("error")])
			)
		if accepted:
			digest = FileAccess.get_sha256(profile.output_path)
		else:
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				digest
			)
		var database: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_not_null(database)
		if database != null:
			assert_eq(
				GFVariantData.get_option_string(
					database.tables[0].records[0],
					"name"
				),
				"HELLO"
			)


func test_xlsx_selectors_share_one_validated_sheet_identity() -> void:
	var second: String = '<sheet name="Second" sheetId="2" r:id="rId2"/>'
	var workbook: String = _xlsx_workbook_xml("First").replace(
		"</sheets>",
		second + "</sheets>"
	)
	var relation: String = _worksheet_relation(2)
	var rels: String = _xlsx_workbook_relationships_xml().replace(
		"</Relationships>",
		relation + "</Relationships>"
	)
	var xml: String = _xlsx_sheet_xml(
		[
			PackedStringArray(["id"]),
			PackedStringArray(["1"]),
		]
	)
	var parts: Dictionary = {
		"workbook": workbook,
		"relationships": rels,
		"worksheet": xml,
		"second_sheet": xml,
	}
	var variants: Array[Dictionary] = [
		{},
		{ "workbook": workbook.replace("Second", "First") },
		{ "workbook": workbook.replace('sheetId="2"', 'sheetId="1"') },
		{ "workbook": workbook.replace('sheetId="1"', 'sheetId="0"').replace('sheetId="2"', 'sheetId=" 00 "') },
		{ "workbook": workbook.replace('sheetId="1"', 'sheetId="-00"').replace('sheetId="2"', 'sheetId="+0"') },
		{ "workbook": workbook.replace('sheetId="1"', '') },
		{ "relationships": rels.replace("sheet2.xml", "sheet1.xml") },
		{ "relationships": rels.replace("sheet2.xml", "./sheet1.xml") },
	]
	for variant: Dictionary in variants:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.source_path = _write_xlsx_with_xml_overrides(
			"user://gf-author/gf_sheet_identity_%d.xlsx" % Time.get_ticks_usec(),
			"First",
			[],
			parts.merged(variant, true)
		)
		source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
		var sheet_name: String = "First" if variant.has("workbook") else "Second"
		var selectors: Array[Dictionary] = [
			{ "sheet_name": sheet_name },
			{ "sheet_index": 1 },
			{
				"sheet_names": [sheet_name],
			},
		]
		for options: Dictionary in selectors:
			source.parse_options = options
			var read_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(source)
			var result: Dictionary = GFConfigPipelineLayoutStage.new().decode_source(source, read_result)
			var success: bool = GFVariantData.get_option_bool(result, "success")
			assert_eq(
				success,
				variant.is_empty(),
				str(options)
			)
			if variant.is_empty() and success:
				var sheets: Array = GFVariantData.get_option_array(result, "sheets")
				assert_eq(
					sheets,
					[
						{
							"sheet_name": "Second",
							"sheet_index": 1,
							"sheet_path": "xl/worksheets/sheet2.xml",
						},
					]
				)


func test_sheet_order_requires_unambiguous_relationships_and_ignores_extensions() -> void:
	var workbook: String = _xlsx_workbook_xml("Items").replace('r:id="rId1"', 'r:id="rId2"')
	var second: String = '<sheet name="Other" sheetId="2" r:id="rId1"/>'
	workbook = workbook.replace(
		"</sheets>",
		second + "</sheets>"
	)
	var relation: String = _worksheet_relation(2)
	var rels: String = _xlsx_workbook_relationships_xml().replace(
		"</Relationships>",
		relation + "</Relationships>"
	)
	var header: PackedStringArray = PackedStringArray(
		[
			"id",
			"name",
			"power",
		]
	)
	var first: String = _xlsx_sheet_xml(
		[
			header,
			PackedStringArray(
				[
					"1",
					"wrong",
					"9",
				]
			),
		]
	)
	var ext: String = '<extLst><ext uri="urn:custom" xmlns:vnd="urn:custom"><vnd:t>remark</vnd:t><vnd:row><vnd:c r="A3"><vnd:v>0</vnd:v></vnd:c></vnd:row></ext></extLst>'
	var valid: Dictionary = {
		"workbook": workbook,
		"relationships": rels,
		"worksheet": first,
		"second_sheet": first.replace("wrong", "correct").replace(
			"</worksheet>",
			ext + "</worksheet>"
		),
	}
	var variants: Array[Dictionary] = [
		{},
		{ "workbook": workbook.replace('r:id="rId2"', "") },
		{ "workbook": workbook.replace("rId2", "unknown") },
		{ "workbook": workbook.replace("rId2", "rId1") },
		{ "relationships": rels.replace('Id="rId2"', 'xmlns:z="urn:wrong" z:Id="rId2"') },
		{
			"relationships": rels.replace(
				"</Relationships>",
				relation + "</Relationships>"
			),
		},
		{ "relationships": rels.replace("sheet2.xml", "missing.xml") },
	]
	for variant: Dictionary in variants:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.source_path = _write_xlsx_with_xml_overrides(
			"user://gf-author/gf_order_%d.xlsx" % Time.get_ticks_usec(),
			"Items",
			[],
			valid.merged(variant, true)
		)
		source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
		source.schema = _make_item_schema()
		var result: Dictionary = _call_pipeline(
			&"build_table",
			[source]
		)
		var success: bool = result.success
		assert_eq(
			success,
			variant.is_empty(),
			str(result.get("error"))
		)
		if variant.is_empty() and success:
			var table: GFConfigTableResource = _get_table_from_result(result)
			assert_eq(
				table.records.size(),
				1
			)
			var item_name: String = table.records[0].name
			assert_eq(item_name, "correct")


func test_strict_xlsx_export_rejects_ambiguous_sources_and_keeps_the_last_good_resource() -> void:
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"ABC",
				"9",
			]
		),
	]
	var root: String = "user://gf-author/gf_cell_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var sheet: String = _xlsx_sheet_xml(rows).replace('t="inlineStr"><is><t>9</t></is>', 't="n"><v>9</v>')
	var plain: String = "<is><t>ABC</t></is>"
	var nested: String = '<q:label xmlns:q="urn:metadata"><![CDATA[0]]></q:label>'
	var extra: String = '<sheetData><row r="3"><c r="A3"><v>999</v></c><c r="B3" t="inlineStr"><is><t>EXTRA</t></is></c><c r="C3"><v>9</v></c></row></sheetData>'
	var wrapped: String = sheet.replace('<row r="2">', '<rPh><row r="2">').replace("</row></sheetData>", "</row></rPh></sheetData>")
	var fixtures: Array[String] = [
		sheet,
		sheet.replace("<v>9</v>", " \t\n<f>9*10</f>\r\n<v>9<!--split--><![CDATA[0]]></v> "),
		sheet.replace('t="n"><v>9</v>', 't="b">2'),
		sheet.replace('t="n"><v>9</v>', 't="b">1<v>0</v>'),
		sheet.replace('t="n"><v>9</v>', 't="b"><v>1</v>0'),
		sheet.replace("<v>9</v>", "<![CDATA[2]]>"),
		sheet.replace("<v>9</v>", "&#xA0;<v>9</v>"),
		sheet.replace("<v>9</v>", "2<extLst/>"),
		sheet.replace(
			plain,
			plain + "0"
		),
		wrapped,
		wrapped.replace('t="n"><v>9</v>', 't="s"><v>99</v>'),
		sheet.replace(plain, '<is><rPh><row r="3"/></rPh></is>'),
		sheet.replace(plain, '<is><rPh><t><c r="A3"/></t></rPh></is>'),
		sheet.replace('xmlns="http:', 'xmlns="\ufeffhttp:'),
		sheet.replace('xmlns="http:', 'xmlns="&#xFEFF;http:'),
		sheet.replace('r="B2"', 'r="\ufeffB2"'),
		sheet.replace('<row r="2">', '<row r="!bad">'),
		sheet.replace('<row r="2">', '<row r="">'),
		sheet.replace('<row r="2">', '<row r="+2">'),
		sheet.replace('<row r="2">', '<row r="02">'),
		sheet.replace('<row r="2">', '<row r="1048577">'),
		sheet.replace('r="B2"', 'r="B+2"'),
		sheet.replace('r="B2"', 'r="B02"'),
		sheet.replace('r="B2" t=', 'r="B2"t='),
		sheet.replace('r="B2"', 'r="B2" label="raw<text"'),
		sheet.replace('r="B2"', 'r="B2" 7bad="bad"'),
		sheet.replace("<sheetData>", "<7bad/><sheetData>"),
		sheet.replace("<sheetData>", "<q x='x'y='y'/><sheetData>"),
		sheet.replace('version="1.0" encoding="UTF-8"', "broken"),
		sheet.replace('version="1.0"', 'version="2.0"'),
		sheet.replace('version="1.0"', 'standalone="yes" version="1.0"'),
		sheet.replace("ABC", "A&bogus;B"),
		sheet.replace("ABC", "A&#0;B"),
		sheet.replace("ABC", "A&#xD800;B"),
		sheet.replace("ABC", "A&#57343;B"),
		sheet.replace("ABC", "A&#xFFFE;B"),
		sheet.replace("ABC", "A&#xFFFF;B"),
		sheet.replace("ABC", "A&#1114112;B"),
		sheet.replace("ABC", "A&#18446744073709551681;B"),
		sheet.replace("ABC", "A&#x000000000000000000110000;B"),
		sheet.replace("ABC", "A&#31;B"),
		sheet.replace(
			"ABC",
			"A" + String.chr(1) + "B"
		),
		sheet.replace(
			"ABC",
			"A<![CDATA[" + String.chr(31) + "]]>B"
		),
		sheet.replace("ABC", "A]]>B"),
		sheet.replace("ABC", "A<!--ok-->]]>B"),
		sheet.replace(
			"</worksheet>",
			extra + "</worksheet>"
		),
		sheet.replace(
			"</worksheet>",
			'<q:preview xmlns:q="urn:preview">' + extra + "</q:preview></worksheet>"
		),
		sheet.replace("<sheetData>", '<1:sheetData xmlns:1="http://schemas.openxmlformats.org/spreadsheetml/2006/main">').replace("</sheetData>", "</1:sheetData>"),
		sheet.replace(
			"<v>9</v>",
			"<v>9" + nested + "</v>"
		),
		sheet.replace("<v>9</v>", "<v>9<label>0</label></v>"),
		sheet.replace("<v>9</v>", "<v>9<extLst/></v>"),
		sheet.replace(
			plain,
			"<is><t>ABC" + nested + "</t></is>"
		),
		sheet.replace(
			plain,
			plain + "<is><t>XYZ</t></is>"
		),
		sheet.replace(
			plain,
			"<is/>" + plain
		),
		sheet.replace(
			plain,
			plain + "<v>XYZ</v>"
		),
		sheet.replace(
			plain,
			"<v>XYZ</v>" + plain
		),
		sheet.replace(
			plain,
			"<other>" + plain + "</other>"
		),
		sheet.replace(
			plain,
			plain + '</c><c r="B2" t="inlineStr"><is><t>XYZ</t></is>'
		),
		sheet.replace(
			plain + "</c>",
			plain + '</c><c r="B2"/>'
		),
		sheet.replace("</sheetData>", '<row r="2"><c r="B2"><v>8</v></c></row></sheetData>'),
	]
	var shared: Dictionary[int, String] = {}
	for malformed: String in [
		"ABC",
		"<![CDATA[ABC]]>",
		"<r>ABC</r>",
		"<text>ABC</text>",
		"ABC<t>XYZ</t>",
		"<r><t>ABC</t>XYZ</r>",
		"<r><rPr/></r>",
		"<t>ABC</t><t>XYZ</t>",
		"<r><t>ABC</t></r><t>XYZ</t>",
	]:
		fixtures.append(
			sheet.replace(
				plain,
				"<is>%s</is>" % malformed
			)
		)
		shared[fixtures.size()] = '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si>%s</si></sst>' % malformed
		fixtures.append(
			sheet.replace(
				't="inlineStr">' + plain,
				't="s"><v>0</v>'
			)
		)
	var expected_digest: String = ""
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for index: int in fixtures.size():
		var parts: Dictionary = { "worksheet": fixtures[index] }
		if shared.has(index):
			parts["shared_strings"] = shared[index]
		source.source_path = _write_xlsx_with_xml_overrides(
			root + "_%d.xlsx" % index,
			"Items",
			rows,
			parts
		)
		var dry: Dictionary = pipeline.export_profile(
			profile,
			options.merged({ "dry_run": true })
		)
		var saved: Dictionary = pipeline.export_profile(profile, options)
		assert_eq(
			GFVariantData.get_option_bool(dry, "success"),
			index < 2,
			fixtures[index]
		)
		assert_eq(
			GFVariantData.get_option_bool(saved, "success"),
			index < 2,
			fixtures[index]
		)
		if index < 2:
			expected_digest = FileAccess.get_sha256(profile.output_path)
		else:
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				expected_digest
			)
		var loaded: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_not_null(loaded)
		if loaded != null:
			var first: Dictionary = loaded.tables[0].records[0]
			assert_eq(
				GFVariantData.get_option_int(first, "id"),
				1
			)
			assert_eq(
				GFVariantData.get_option_string(first, "name"),
				"ABC"
			)
			assert_eq(
				GFVariantData.get_option_float(first, "power"),
				9.0 if index == 0 else 90.0
			)


func test_xlsx_optional_shared_string_requires_an_index_before_publication() -> void:
	for strict: bool in [false, true]:
		for structured: bool in [false, true]:
			_check_optional_shared_string(strict, structured)


func _check_optional_shared_string(strict: bool, structured: bool) -> void:
	var root: String = "user://gf-author/gf_optional_cell_" + GFUuid.generate_v4()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"Apple",
				"9",
			]
		),
	]
	var sheet: String = _xlsx_sheet_xml(rows)
	var original: String = '<c r="B2" t="inlineStr"><is><t>Apple</t></is></c>'
	assert_true(sheet.contains(original))
	var strings: String = '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><si/><si><t>Apple</t></si></sst>'
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = _make_item_schema()
	source.schema.columns[1].required = false
	source.schema.columns[1].allow_null = true
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "strict": strict, "write_manifest": false }
	if structured:
		source.parse_options = {
			"layout": {
				"header_rows": [1],
				"columns": [
					{
						"column": 1,
						"path": ["id"],
					},
					{
						"column": 2,
						"path": ["name"],
					},
					{
						"column": 3,
						"path": ["power"],
					},
				],
			},
		}
	var apple: String = '<c r="B2" t="s"><v>1</v></c>'
	var invalid: Array[String] = [
		'<c r="B2" t="s"/>',
		'<c r="B2" t="s"></c>',
		'<c r="B2" t="s"><v/></c>',
		'<c r="B2" t="s"><v> </v></c>',
		'<c r="B2" t="s"><v>2</v></c>',
		'<c r="B2" t="s"><v>-1</v></c>',
		'<c r="B2" t="s"><v>bad</v></c>',
	]
	var blanks: Array[String] = [
		'<c r="B2" t="s"><v>0</v></c>',
		'<c r="B2"/>',
		'<c r="B2"></c>',
		"",
	]
	var cells: Array[String] = [apple]
	for invalid_cell: String in invalid:
		cells.append(invalid_cell)
		cells.append(invalid_cell.replace(' r="B2"', ""))
	cells.append_array(blanks)
	for cell: String in cells:
		source.source_path = _write_xlsx_with_xml_overrides(
			root + ".xlsx",
			"Items",
			rows,
			{ "worksheet": sheet.replace(original, cell), "shared_strings": strings }
		)
		var valid: bool = cell == apple or cell in blanks
		var previous: String = FileAccess.get_sha256(profile.output_path) if FileAccess.file_exists(profile.output_path) else ""
		var dry: Dictionary = pipeline.export_profile(
			profile,
			options.merged({ "dry_run": true })
		)
		assert_eq(
			GFVariantData.get_option_bool(dry, "success"),
			valid,
			cell
		)
		if not previous.is_empty():
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				previous
			)
		var saved: Dictionary = pipeline.export_profile(profile, options)
		assert_eq(
			GFVariantData.get_option_bool(saved, "success"),
			valid,
			cell
		)
		if not valid:
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				previous
			)
		var loaded: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_not_null(loaded)
		if loaded != null:
			assert_eq(
				GFVariantData.get_option_string(
					loaded.tables[0].records[0],
					"name"
				),
				"" if cell in blanks else "Apple",
				cell
			)


func test_xlsx_implicit_row_follows_the_previous_logical_position() -> void:
	var root: String = "user://gf-author/gf_sparse_rows_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
	]
	var header: String = _xlsx_sheet_xml(rows).replace('<row r="1">', '<row>')
	var data: String = '<row r="7"><c r="A7"><v>1</v></c><c r="B7" t="str"><v>TEST</v></c><c r="C7"><v>9</v></c></row>'
	var last: String = '<row><c r="A8"><v>2</v></c><c r="B8" t="str"><v>SECOND</v></c><c r="C8"><v>7</v></c></row>'
	var gap: String = '<row/>' + last.replace("8", "9")
	var cases: Array[String] = [
		data + last,
		data + gap,
		data + last.replace("A8", "A3"),
		data + last + '<row r="8"/>',
		data + last.replace("C8", "A8"),
		data + '<row r="1048576"/><row/>',
	]
	for settings: Dictionary in [
		{},
		{
			"layout": {
				"header_rows": [1],
				"blank_rows": "skip",
			},
		},
	]:
		source.parse_options = settings
		var digest: String = ""
		for index: int in cases.size():
			var xml: String = header.replace(
				"</sheetData>",
				cases[index] + "</sheetData>"
			)
			source.source_path = _write_xlsx_with_xml_overrides(
				root + ".xlsx",
				"Items",
				rows,
				{ "worksheet": xml }
			)
			var result: Dictionary = pipeline.export_profile(
				profile,
				{ "strict": true, "write_manifest": false }
			)
			assert_eq(
				GFVariantData.get_option_bool(result, "success"),
				index < 2,
				str(result)
			)
			if index >= 2:
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					digest
				)
				continue
			digest = FileAccess.get_sha256(profile.output_path)
			var loaded: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
			assert_not_null(loaded)
			if loaded != null:
				var records: Array = loaded.tables[0].records
				assert_eq(
					records.size(),
					2
				)
				if records.size() == 2:
					assert_eq(
						GFVariantData.get_option_string(
							GFVariantData.as_dictionary(records[1]),
							"name"
						),
						"SECOND"
					)


func test_strict_xlsx_late_table_rejects_bad_formula_without_publishing_earlier_edits() -> void:
	var root: String = "user://gf-author/gf_late_formula_" + GFUuid.generate_v4()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"late"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"before",
				"9",
			]
		),
	]
	var base: String = _xlsx_sheet_xml(rows)
	var needle: String = '<c r="C2" t="inlineStr"><is><t>9</t></is></c>'
	assert_true(base.contains(needle))
	for key: StringName in [&"first", &"last"]:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = key
		source.schema = _make_item_schema()
		source.schema.table_name = key
		source.schema.columns[2].required = false
		source.schema.columns[2].allow_null = true
		source.schema.columns[2].default_value = 7.0
		source.source_path = _write_xlsx_with_xml_overrides(
			root + String(key) + ".xlsx",
			"Items",
			rows,
			{ "worksheet": base }
		)
		profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "strict": true, "write_manifest": false }
	for valid: String in ['<c r="C2" s="3"/>', '<c r="C2"><f>3*3</f><v>9</v></c>']:
		var _written: String = _write_xlsx_with_xml_overrides(
			profile.sources[1].source_path,
			"Items",
			rows,
			{ "worksheet": base.replace(needle, valid) }
		)
		var exported: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			is_same(
				exported["success"],
				true
			),
			str(exported)
		)
		if not exported["success"]:
			return
		var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_eq(
			GFVariantData.get_option_float(
				db.tables[1].records[0],
				"power"
			),
			9.0 if valid.contains("<f>") else 7.0
		)
	var digest: String = FileAccess.get_sha256(profile.output_path)
	var _edited: String = _write_xlsx_with_xml_overrides(
		profile.sources[0].source_path,
		"Items",
		rows,
		{ "worksheet": base.replace("before", "after") }
	)
	var _broken: String = _write_xlsx_with_xml_overrides(
		profile.sources[1].source_path,
		"Items",
		rows,
		{ "worksheet": base.replace(needle, '<c r="C2"><f>3*3</f></c>') }
	)
	for dry: bool in [true, false]:
		options["dry_run"] = dry
		var rejected: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			is_same(
				rejected["success"],
				false
			)
		)
		assert_true(
			is_same(
				rejected["report"]["issues"][0]["cell"],
				"C2"
			)
		)
		assert_eq(
			FileAccess.get_sha256(profile.output_path),
			digest
		)
		var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_eq(
			GFVariantData.get_option_string(
				db.tables[0].records[0],
				"name"
			),
			"before"
		)
		assert_eq(
			GFVariantData.get_option_float(
				db.tables[1].records[0],
				"power"
			),
			9.0
		)


func test_strict_xlsx_rejects_error_and_unknown_cell_types_before_losing_their_origin() -> void:
	var root: String = "user://gf-author/gf_native_cells_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema_options = { "typed_headers": true }
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(["id:int!", "name:string"]),
		PackedStringArray(["1", "INPUT"]),
	]
	var sheet: String = _xlsx_sheet_xml(rows)
	var target: String = '<c r="B2" t="inlineStr"><is><t>INPUT</t></is></c>'
	var digest: String = ""
	var last: String = ""
	var controls: Dictionary = {
		't="str"><f>"sword"</f><v>sword</v></c>': "sword",
		't="inlineStr"><is><t>#DIV/0!</t></is></c>': "#DIV/0!",
		't="str"><v>#N/A</v></c>': "#N/A",
		't="d"><v>2026-01-02</v></c>': "2026-01-02",
		't="d"><v>2024-02-29T23:59:59.25Z</v></c>': "2024-02-29T23:59:59.25Z",
		't="d"><v>07:03:00</v></c>': "07:03:00",
		't="n"><v>-1.2E+3</v></c>': "-1.2E+3",
		'><v>42</v></c>': "42",
	}
	var fixtures: Array = controls.keys()
	fixtures.append_array(
		[
			't="n"><value>1</value></c>',
			't="n"><V>1</V></c>',
			't="inlineStr"><text>true</text></c>',
			't="n"><f>1+0</f></c>',
			't="n"><f>1</f><v/></c>',
			't="b"><f>TRUE()</f><v> </v></c>',
			't="str"><f>""</f></c>',
			't="n"><f>1</f><f>0</f><v>1</v></c>',
			't="n"><v>1</v><f>1</f></c>',
			't="n"><f><fake/></f><v>1</v></c>',
			't="n"><f>1</f><v>#REF!</v></c>',
			't="e"><f>1/0</f><v>#DIV/0!</v></c>',
			't="e"><v>#N/A</v></c>',
			't="e"></c>',
			't="e"/>',
			't="&#101;"/>',
			't="d"><v>2025-02-29</v></c>',
			't="d"><v>12:64:30</v></c>',
			't="n"><v>2E+</v></c>',
			't="n"><v>1.2.3</v></c>',
			't="n"><v>NaN</v></c>',
			'><v>N</v></c>',
			't="typo"><v>shield</v></c>',
			't="unknown"/>',
			't=""/>',
		]
	)
	for raw: String in fixtures:
		var cell: String = '<c r="B2" ' + raw
		source.source_path = _write_xlsx_with_xml_overrides(
			root + ".xlsx",
			"Items",
			rows,
			{ "worksheet": sheet.replace(target, cell) }
		)
		for dry: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				{
					"strict": true,
					"dry_run": dry,
					"write_manifest": false,
				}
			)
			assert_eq(
				GFVariantData.get_option_bool(result, "success"),
				controls.has(raw),
				raw + str(result.get("error"))
			)
			if controls.has(raw):
				if not dry:
					digest = FileAccess.get_sha256(profile.output_path)
					last = controls[raw]
				continue
			var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
			var issues: Array = GFVariantData.get_option_array(report, "issues")
			assert_false(
				issues.is_empty(),
				raw
			)
			if not issues.is_empty():
				var issue: Dictionary = issues[0]
				assert_eq(
					GFVariantData.get_option_string(issue, "cell"),
					"B2"
				)
				assert_eq(
					GFVariantData.get_option_int(issue, "line"),
					2
				)
				assert_eq(
					GFVariantData.get_option_int(issue, "column"),
					2
				)
				assert_string_contains(
					GFVariantData.get_option_string(issue, "message"),
					"Items!B2"
				)
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				digest
			)
		var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_not_null(db)
		if db != null:
			assert_eq(
				GFVariantData.get_option_string(
					db.tables[0].records[0],
					"name"
				),
				last,
				raw
			)
		if raw.contains("shield") or raw.contains("1/0"):
			var lenient: Dictionary = pipeline.export_profile(
				profile,
				{
					"strict": false,
					"dry_run": true,
					"write_manifest": false,
				}
			)
			assert_true(GFVariantData.get_option_bool(lenient, "success"))


func test_strict_xlsx_boolean_storage_is_checked_before_header_coercion_and_publication() -> void:
	var root: String = "user://gf-author/gf_bool_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema_options = { "typed_headers": true }
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var rows: Array[PackedStringArray] = [
		PackedStringArray(["id:int!", "allow_ai:bool"]),
		PackedStringArray(["7", "INPUT"]),
	]
	var sheet: String = _xlsx_sheet_xml(rows)
	var target: String = '<c r="B2" t="inlineStr"><is><t>INPUT</t></is></c>'
	var cases: Array[Dictionary] = [
		{ "cell": 't="b"><v>1</v></c>', "expect": true },
		{ "cell": 't="b"><v>0</v></c>', "expect": false },
		{ "cell": 't="b"><v>&#49;</v></c>', "expect": true },
		{ "cell": 't="b"><v/></c>', "expect": null },
		{ "cell": 't="b"><v> </v></c>', "expect": null },
		{ "cell": 't="b"></c>', "expect": null },
		{ "cell": 't="b"/>', "expect": null },
		{ "cell": 't="n"><v>1</v></c>', "expect": true },
		{ "cell": 't="n"><v>1.0</v></c>', "expect": true },
		{ "cell": 't="n"><v>0.0</v></c>', "expect": false },
		{ "cell": 't="n"><v>1e0</v></c>', "expect": true },
		{ "cell": 't="n"><v>10e-1</v></c>', "expect": true },
		{ "cell": 't="n"><v>1.00000000000000001</v></c>', "issue": "coerce_failed" },
		{ "cell": 't="n"><v>1e-324</v></c>', "issue": "coerce_failed" },
		{ "cell": 't="n"><v>1e-999</v></c>', "issue": "parse_failed" },
		{ "cell": 't="str"><v>1.0</v></c>', "issue": "coerce_failed" },
		{ "cell": 't="n"><v>0</v></c>', "expect": false },
		{ "cell": 't="str"><v> YES </v></c>', "expect": true },
		{ "cell": 't="inlineStr"><is><t>true</t></is></c>', "expect": true },
		{ "cell": 't="str"><v>N</v></c>', "expect": false },
		{ "cell": 't="n"><v>N</v></c>', "issue": "parse_failed" },
		{ "cell": 't="d"><v>N</v></c>', "issue": "parse_failed" },
		{ "cell": 't="n"><f>1</f><v>&#89;</v></c>', "issue": "parse_failed" },
		{ "cell": 't="n"><v>2</v></c>', "issue": "coerce_failed" },
		{ "cell": 't="str"><v>perhaps</v></c>', "issue": "coerce_failed" },
	]
	for invalid: String in [
		"true",
		"false",
		"2",
		"YES",
		"01",
		"-1",
		" 1 ",
		"1<!--split-->0",
		"\ufeff0",
		"&#xFEFF;0",
		"<![CDATA[\ufeff]]>1",
		"<!--begin-->\ufeff0",
	]:
		cases.append({ "cell": 't="b"><v>%s</v></c>' % invalid, "issue": "parse_failed" })
	var digest: String = ""
	var last_published: Variant = null
	for index: int in cases.size():
		var fixture: Dictionary = cases[index]
		var cell: String = '<c r="B2" ' + GFVariantData.get_option_string(fixture, "cell")
		source.source_path = _write_xlsx_with_xml_overrides(
			root + "_%d.xlsx" % index,
			"Items",
			rows,
			{ "worksheet": sheet.replace(target, cell) }
		)
		for dry: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				options.merged({ "dry_run": dry })
			)
			assert_eq(
				GFVariantData.get_option_bool(result, "success"),
				fixture.has("expect"),
				cell
			)
			if fixture.has("issue"):
				var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
				var issues: Array = GFVariantData.get_option_array(report, "issues")
				assert_false(
					issues.is_empty(),
					cell
				)
				if not issues.is_empty():
					var issue: Dictionary = issues[0]
					assert_eq(
						GFVariantData.get_option_string(issue, "kind"),
						GFVariantData.get_option_string(fixture, "issue")
					)
					assert_eq(
						GFVariantData.get_option_string(issue, "sheet_name"),
						"Items"
					)
					assert_eq(
						GFVariantData.get_option_int(issue, "line"),
						2
					)
					assert_eq(
						GFVariantData.get_option_int(issue, "column"),
						2
					)
					if fixture.issue == "parse_failed":
						assert_eq(
							GFVariantData.get_option_string(issue, "cell"),
							"B2"
						)
						assert_true(GFVariantData.get_option_string(issue, "message").contains("Items!B2"))
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					digest
				)
		var database: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_not_null(database)
		if database == null:
			continue
		var record: Dictionary = database.tables[0].records[0]
		if fixture.has("expect"):
			digest = FileAccess.get_sha256(profile.output_path)
			last_published = fixture.expect
		assert_eq(
			record.has("allow_ai"),
			last_published != null
		)
		assert_true(
			is_same(
				record.get("allow_ai"),
				last_published
			),
			cell
		)


func test_xlsx_sparse_projection_keeps_types_with_each_physical_row() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"flags"
	source.schema_options = { "typed_headers": true }
	source.parse_options = {
		"comment_column_prefixes": ["#"],
	}
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id:int!",
				"#skip",
				"flag:bool",
			]
		),
	]
	var path: String = "user://gf-author/gf_flag_rows_" + GFUuid.generate_v4() + ".xlsx"
	var sheet: String = _xlsx_sheet_xml(rows)
	for repeated_row: bool in [false, true]:
		for text_first: bool in [false, true]:
			var first: String = '<row r="2"><c r="A2"><v>8</v></c><c r="C2" t="%s"><v>1.0</v></c></row>' % ("str" if text_first else "n")
			var n: int = 2 if repeated_row else 3
			var second: String = (
				'<row r="%d"><c r="A%d"><v>9</v></c><c r="C%d" %s</c></row>'
				% [
					n,
					n,
					n,
					't="n"><v>1.0</v>' if text_first else 't="str"><v>off</v>',
				]
			)
			var xml: String = sheet.replace(
				"</sheetData>",
				first + second + "</sheetData>"
			)
			source.source_path = _write_xlsx_with_xml_overrides(
				path,
				"Items",
				rows,
				{ "worksheet": xml }
			)
			for strict: bool in [false, true]:
				var result: Dictionary = pipeline.build_table(
					source,
					{ "strict": strict }
				)
				var valid: bool = not text_first
				if strict and repeated_row:
					valid = false
				assert_eq(
					GFVariantData.get_option_bool(result, "success"),
					valid,
					str(result)
				)
				if valid and GFVariantData.get_option_bool(result, "success"):
					var table: GFConfigTableResource = _get_table_from_result(result)
					assert_eq(
						table.records.size(),
						2
					)
					assert_true(
						is_same(
							table.records[0].get("flag"),
							true
						)
					)
					assert_true(
						is_same(
							table.records[1].get("flag"),
							false
						)
					)


func test_xlsx_blank_boolean_defaults_use_schema_types_in_flat_mapped_and_structured_rows() -> void:
	var root: String = "user://gf-author/gf_default_flag_" + GFUuid.generate_v4()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"#skip",
				"flag",
			]
		),
	]
	var cells: Array[String] = [
		'<c r="C2"/>',
		'<c r="C3" t="n"><v/></c>',
		'<c r="C4" t="b"><v/></c>',
		'<c r="C5" t="inlineStr"><is><t/></is></c>',
		'<c r="C6"><v>0.0</v></c>',
		'<c r="C7"><v>1e0</v></c>',
	]
	var body: String = ""
	for index: int in cells.size():
		var n: int = index + 2
		body += (
			'<row r="%d"><c r="A%d"><v>%d</v></c><c r="B%d"/>%s</row>'
			% [
				n,
				n,
				n,
				n,
				cells[index],
			]
		)
	var sheet: String = _xlsx_sheet_xml(rows).replace(
		"</sheetData>",
		body + "</sheetData>"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = _write_xlsx_with_xml_overrides(
		root + ".xlsx",
		"Items",
		rows,
		{ "worksheet": sheet }
	)
	source.table_name = &"flags"
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"flags"
	schema.coerce_values = true
	schema.fail_on_coerce_error = false
	var flag: GFConfigTableColumn = _make_column(&"flag", GFConfigTableColumn.ValueType.BOOL)
	flag.required = false
	flag.default_value = "true"
	schema.columns.append(_make_column(&"id", GFConfigTableColumn.ValueType.INT))
	schema.columns.append(flag)
	source.schema = schema
	source.coerce_records = true
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"flags"
	profile.sources.append(source)
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	source.parse_options = {
		"comment_column_prefixes": ["#"],
	}
	_check_default_flags(profile)
	flag.type_definition = GFConfigTypeDefinition.new()
	flag.type_definition.scalar_type = GFConfigTableColumn.ValueType.BOOL
	_check_default_flags(profile)
	source.parse_options = {
		"layout": {
			"header_rows": [1],
			"columns": [
				{
					"column": 1,
					"path": ["id"],
				},
				{
					"column": 3,
					"path": ["flag"],
				},
			],
		},
	}
	_check_default_flags(profile)


func _check_default_flags(profile: GFConfigPipelineProfile) -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for strict: bool in [false, true]:
		var options: Dictionary = { "strict": strict, "write_manifest": false }
		var dry: Dictionary = pipeline.export_profile(
			profile,
			options.merged({ "dry_run": true })
		)
		assert_true(
			GFVariantData.get_option_bool(dry, "success"),
			str(dry).left(700)
		)
		var saved: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(saved, "success"),
			str(saved).left(700)
		)
		if not GFVariantData.get_option_bool(saved, "success"):
			continue
		var flags: Array = []
		for record: Dictionary in _load_database_resource(profile.output_path).tables[0].records:
			flags.append(record.get("flag"))
		assert_eq(
			flags,
			[
				true,
				true,
				true,
				true,
				false,
				true,
			]
		)


func test_structured_typed_header_keeps_numeric_cell_and_location_through_rename() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"flags"
	source.schema_options = { "typed_headers": true }
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"flags"
	profile.sources.append(source)
	profile.output_path = _track_path("user://gf-output/gf_typed_source_" + GFUuid.generate_v4() + ".tres")
	var rows: Array[PackedStringArray] = [
		PackedStringArray(["id:int", "flag:bool"]),
		PackedStringArray(["1", "INPUT"]),
	]
	var cases: Dictionary = {
		't="n"><v>1e0</v>': "",
		't="n"><v>10e-1</v>': "",
		't="str"><v>1e0</v>': "B2",
		't="n"><v>2</v>': "B2",
	}
	for structured: bool in [false, true]:
		source.parse_options = {
			"layout": {
				"header_rows": [1],
			},
		} if structured else {}
		for cell: String in cases:
			var sheet: String = _xlsx_sheet_xml(rows).replace('t="inlineStr"><is><t>INPUT</t></is>', cell)
			var expected_cell: String = cases[cell]
			_check_structured_flag(
				profile,
				rows,
				sheet,
				expected_cell,
				true
			)


func test_xlsx_structured_boolean_uses_its_own_location_with_literal_field_names() -> void:
	var root: String = "user://gf-author/gf_flag_location_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"flags"
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"flags"
	schema.coerce_values = true
	schema.fail_on_coerce_error = true
	var flag: GFConfigTableColumn = _make_column(&"allow-ai", GFConfigTableColumn.ValueType.BOOL)
	schema.columns = [_make_column(&"id", GFConfigTableColumn.ValueType.INT), flag]
	source.schema = schema
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"flags"
	profile.sources.append(source)
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(["id", "value"]),
		PackedStringArray(["KEY", "INPUT"]),
	]
	var xml: String = _xlsx_sheet_xml(rows)
	var cases: Dictionary = {
		't="n"><v>1e0</v>': true,
		't="inlineStr"><is><t>1.0</t></is>': false,
		't="inlineStr"><is><t>on</t></is>': true,
	}
	for key: String in ["allow-ai", "flag.valid"]:
		flag.field_name = StringName(key)
		if key == "flag.valid":
			flag.type_definition = GFConfigTypeDefinition.new()
			flag.type_definition.scalar_type = GFConfigTableColumn.ValueType.BOOL
		source.parse_options = {
			"layout": {
				"header_rows": [1],
				"columns": [
					{
						"column": 1,
						"path": ["id"],
					},
					{
						"column": 2,
						"path": [key],
					},
				],
			},
		}
		for id_cell: String in ['t="n"><v>1</v>', 't="inlineStr"><is><t>1</t></is>']:
			var sheet: String = xml.replace('t="inlineStr"><is><t>KEY</t></is>', id_cell)
			for cell: String in cases:
				var accepted: bool = cases[cell]
				source.source_path = _write_xlsx_with_xml_overrides(
					root + ".xlsx",
					"Items",
					rows,
					{ "worksheet": sheet.replace('t="inlineStr"><is><t>INPUT</t></is>', cell) }
				)
				for strict: bool in [false, true]:
					var options: Dictionary = { "strict": strict, "write_manifest": false }
					var old: String = FileAccess.get_sha256(profile.output_path) if FileAccess.file_exists(profile.output_path) else ""
					var dry: Dictionary = pipeline.export_profile(
						profile,
						options.merged({ "dry_run": true })
					)
					assert_eq(
						GFVariantData.get_option_bool(dry, "success"),
						accepted,
						cell
					)
					var saved: Dictionary = pipeline.export_profile(profile, options)
					assert_eq(
						GFVariantData.get_option_bool(saved, "success"),
						accepted,
						cell
					)
					if not accepted:
						assert_eq(
							FileAccess.get_sha256(profile.output_path),
							old
						)
					var row: Dictionary = _load_database_resource(profile.output_path).tables[0].records[0]
					assert_true(
						is_same(
							row.get(key),
							true
						)
					)


func test_collection_source_preserves_typed_keys_and_reports_the_first_populated_member() -> void:
	var root: String = "user://gf-author/gf_collection_source_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"demo"
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"demo"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var names: Array[String] = ["a", "0"]
	for kind: String in ["csv", "xlsx"]:
		source.source_path = _write_collection_source(
			root,
			kind,
			"x,y\none,\n,two"
		)
		source.parse_options = {
			"layout": {
				"columns": [
					{
						"column": 1,
						"path": ["a", 0],
					},
				],
				"collections": [
					{
						"kind": "array",
						"path": names,
						"columns": [
							{ "column": 2, "path": [] },
						],
					},
				],
			},
		}
		for dry: bool in [true, false]:
			var valid: Dictionary = pipeline.export_profile(
				profile,
				options.merged({ "dry_run": dry })
			)
			assert_true(
				GFVariantData.get_option_bool(valid, "success"),
				kind
			)
			if not GFVariantData.get_option_bool(valid, "success"):
				return
		assert_eq(
			names,
			["a", "0"]
		)
		var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_eq(
			db.tables[0].records,
			[
				{
					"a": ["one"],
				},
				{
					"a": {
						"0": ["two"],
					},
				},
			]
		)
		var digest: String = FileAccess.get_sha256(profile.output_path)
		var cases: Array[Dictionary] = [
			{ "csv": "x,y,z\none,,two", "cell": "C2" },
			{
				"csv": "x,y,z\none,,two",
				"cell": "C2",
				"reverse": true,
			},
			{
				"csv": "x,one\ny,\nz,two",
				"cell": "B3",
				"layout": { "orientation": "columns" },
			},
			{
				"csv": "x,y,z,id\none,,,k\n,,two,",
				"cell": "C3",
				"layout": { "record_key_column": 4 },
			},
			{
				"csv": "x,y,z\none,,<empty>",
				"cell": "C2",
				"layout": { "empty_string_token": "<empty>" },
			},
			{ "csv": "x,y,z\none,two,", "cell": "B2" },
		]
		for sample: Dictionary in cases:
			var reverse: bool = GFVariantData.get_option_bool(sample, "reverse")
			var layout: Dictionary = GFVariantData.get_option_dictionary(sample, "layout")
			layout["columns"] = [
				{
					"column": 1,
					"path": ["a", 0] if reverse else names,
				},
			]
			layout["collections"] = [
				{
					"kind": "array",
					"path": names if reverse else ["a", 0],
					"columns": [
						{
							"column": 2,
							"path": ["b"],
						},
						{
							"column": 3,
							"path": ["c"],
						},
					],
				},
			]
			source.parse_options = { "layout": layout }
			source.source_path = _write_collection_source(
				root,
				kind,
				GFVariantData.get_option_string(sample, "csv")
			)
			for dry: bool in [true, false]:
				var result: Dictionary = pipeline.export_profile(
					profile,
					options.merged({ "dry_run": dry })
				)
				assert_false(
					GFVariantData.get_option_bool(result, "success"),
					kind
				)
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					digest
				)
				var issue: Dictionary = result["report"]["issues"][0]
				assert_eq(
					GFVariantData.get_option_string(issue, "kind"),
					"conflicting_layout_container"
				)
				assert_eq(
					GFVariantData.get_option_string(issue, "cell"),
					GFVariantData.get_option_string(sample, "cell"),
					kind
				)


func _write_collection_source(
	root: String,
	kind: String,
	csv: String
) -> String:
	if kind == "csv":
		return _write_text(
			root + ".csv",
			csv + "\n"
		)
	var rows: Array[PackedStringArray] = []
	for line: String in csv.split("\n"):
		rows.append(line.split(","))
	return _write_xlsx_with_xml_overrides(
		root + ".xlsx",
		"Items",
		rows,
		{}
	)


func test_structured_export_keeps_previous_fields_when_typed_paths_conflict() -> void:
	var root: String = "user://gf-author/gf_layout_paths_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"demo"
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"demo"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = { "strict": true, "write_manifest": false }
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"x",
				"y",
				"z",
			]
		),
		PackedStringArray(
			[
				"one",
				"two",
				"three",
			]
		),
	]
	var csv: String = _write_text(
		root + ".csv",
		"x,y,z\none,two,three\n"
	)
	var book: String = _write_xlsx_with_xml_overrides(
		root + ".xlsx",
		"Items",
		rows,
		{}
	)
	for path: String in [csv, book]:
		source.source_path = path
		var second: Dictionary = {
			"column": 2,
			"path": ["a", "1"],
		}
		source.parse_options = {
			"layout": {
				"columns": [
					{
						"column": 1,
						"path": ["a", "0"],
					},
					second,
				],
				"collections": [
					{
						"kind": "array",
						"path": ["other"],
						"columns": [
							{ "column": 3, "path": [] },
						],
					},
				],
			},
		}
		var saved: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(saved, "success"),
			str(saved.get("error"))
		)
		if not GFVariantData.get_option_bool(saved, "success"):
			continue
		var digest: String = FileAccess.get_sha256(profile.output_path)
		var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
		assert_eq(
			db.tables[0].records[0],
			{
				"a": { "0": "one", "1": "two" },
				"other": ["three"],
			}
		)
		second["path"] = ["a", 0]
		for dry: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				options.merged({ "dry_run": dry })
			)
			assert_false(
				GFVariantData.get_option_bool(result, "success"),
				path
			)
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				digest,
				path
			)


func test_structured_xlsx_validates_each_map_and_continuation_cell_before_export() -> void:
	var root: String = "user://gf-author/gf_many_sources_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"flags"
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"flags"
	schema.coerce_values = true
	schema.fail_on_coerce_error = true
	var flag: GFConfigTableColumn = _make_column(&"flag", GFConfigTableColumn.ValueType.BOOL)
	schema.columns = [_make_column(&"id", GFConfigTableColumn.ValueType.INT), flag]
	source.schema = schema
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"flags"
	profile.sources.append(source)
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	var rows: Array[PackedStringArray] = [
		PackedStringArray(["id", "flag"]),
		PackedStringArray(["1", "INPUT"]),
	]
	var xml: String = _xlsx_sheet_xml(rows)
	var value_slot: String = '<c r="B2" t="inlineStr"><is><t>INPUT</t></is></c>'
	var id: Dictionary = {
		"column": 1,
		"path": ["id"],
	}
	var layout: Dictionary = {
		"header_rows": [1],
		"record_key_column": 1,
		"columns": [
			id,
			{
				"column": 2,
				"path": ["flag"],
			},
		],
	}
	source.parse_options = { "layout": layout }
	var number: String = '<c r="B@" t="n"><v>1.0</v></c>'
	var text: String = '<c r="B@" t="inlineStr"><is><t>1.0</t></is></c>'
	for pair: Array in [
		[
			number,
			number,
			"",
		],
		[
			number,
			text,
			"B3",
		],
		[
			text,
			number,
			"B2",
		],
		[
			number.replace("1.0", "1"),
			text.replace("1.0", "1"),
			"",
		],
		[
			text.replace("1.0", "1"),
			number.replace("1.0", "1"),
			"",
		],
	]:
		var first: String = pair[0]
		var second: String = pair[1]
		var sheet: String = xml.replace(
			value_slot,
			first.replace("@", "2")
		).replace(
			"</sheetData>",
			'<row r="3">' + second.replace("@", "3") + "</row></sheetData>"
		)
		var expected_cell: String = pair[2]
		_check_structured_flag(
			profile,
			rows,
			sheet,
			expected_cell,
			true
		)
	flag.type_definition = GFConfigTypeDefinition.new()
	flag.type_definition.kind = GFConfigTypeDefinition.Kind.MAP
	flag.type_definition.map_value_type = GFConfigTypeDefinition.new()
	flag.type_definition.map_value_type.scalar_type = GFConfigTableColumn.ValueType.BOOL
	layout["columns"] = [id]
	layout["collections"] = [
		{
			"kind": "map",
			"key_column": 2,
			"path": ["flag"],
			"columns": [
				{ "column": 3, "path": [] },
			],
		},
	]
	xml = xml.replace("</row><row", '<c r="C1" t="inlineStr"><is><t>value</t></is></c></row><row')
	for key: String in ['<c r="B2"><v>7</v></c>', '<c r="B2" t="inlineStr"><is><t>7</t></is></c>']:
		for item: Array in [
			[
				'<c r="C2" t="b"><v>0</v></c>',
				"",
				false,
			],
			[
				'<c r="C2" t="inlineStr"><is><t>1.0</t></is></c>',
				"C2",
				false,
			],
			[
				'<c r="C2" t="inlineStr"><is><t>1e+</t></is></c>',
				"C2",
				false,
			],
			[
				'<c r="C2"><v>1e0</v></c>',
				"",
				true,
			],
			[
				'<c r="C2" t="inlineStr"><is><t>yes</t></is></c>',
				"",
				true,
			],
		]:
			var value: String = item[0]
			var expected_valid: bool = item[2]
			var expected_cell: String = item[1]
			_check_structured_flag(
				profile,
				rows,
				xml.replace(
					value_slot,
					key + value
				),
				expected_cell,
				expected_valid
			)
	flag.type_definition.map_key_type = GFConfigTableColumn.ValueType.INT
	var bad_key: String = '<c r="B2" t="inlineStr"><is><t>bad</t></is></c><c r="C2"><v>1</v></c>'
	_check_structured_flag(
		profile,
		rows,
		xml.replace(value_slot, bad_key),
		"B2",
		true
	)


func _check_structured_flag(
	profile: GFConfigPipelineProfile,
	rows: Array[PackedStringArray],
	sheet: String,
	failed_cell: String,
	expected: bool
) -> void:
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	profile.sources[0].source_path = _write_xlsx_with_xml_overrides(
		"user://gf-author/" + profile.output_path.get_file().get_basename() + ".xlsx",
		"Flags",
		rows,
		{ "worksheet": sheet }
	)
	for strict: bool in [true, false]:
		var old: String = FileAccess.get_sha256(profile.output_path) if FileAccess.file_exists(profile.output_path) else ""
		for dry: bool in [true, false]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				{
					"strict": strict,
					"dry_run": dry,
					"write_manifest": false,
				}
			)
			assert_eq(
				GFVariantData.get_option_bool(result, "success"),
				failed_cell.is_empty(),
				sheet
			)
			if not failed_cell.is_empty():
				var issue: Dictionary = result["report"]["issues"][0]
				assert_eq(
					GFVariantData.get_option_string(issue, "cell"),
					failed_cell
				)
			var preserve: bool = dry or not failed_cell.is_empty()
			if preserve and not old.is_empty():
				assert_eq(
					FileAccess.get_sha256(profile.output_path),
					old
				)
		if failed_cell.is_empty():
			var row: Dictionary = _load_database_resource(profile.output_path).tables[0].records[0]
			var flag: Variant = row["flag"]
			assert_true(
				is_same(
					flag["7"] if flag is Dictionary else flag,
					expected
				)
			)


func test_xlsx_keeps_native_numbers_distinct_from_text_only_for_boolean_conversion() -> void:
	var root: String = "user://gf-author/gf_native_flag_" + GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"flags"
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"flags"
	schema.coerce_values = true
	schema.fail_on_coerce_error = true
	var flag: GFConfigTableColumn = _make_column(&"flag", GFConfigTableColumn.ValueType.BOOL)
	schema.columns.append(_make_column(&"id", GFConfigTableColumn.ValueType.INT))
	schema.columns.append(flag)
	schema.columns.append(_make_column(&"amount", GFConfigTableColumn.ValueType.FLOAT))
	source.schema = schema
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"flags"
	profile.sources.append(source)
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"flag",
				"amount",
			]
		),
		PackedStringArray(
			[
				"1",
				"INPUT",
				"PRICE",
			]
		),
	]
	var xml: String = _xlsx_sheet_xml(rows).replace('t="inlineStr"><is><t>PRICE</t></is>', 't="n"><v>2.75</v>')
	var target: String = 't="inlineStr"><is><t>INPUT</t></is>'
	for structured: bool in [false, true]:
		if structured:
			flag.type_definition = GFConfigTypeDefinition.new()
			flag.type_definition.scalar_type = GFConfigTableColumn.ValueType.BOOL
			source.parse_options = {
				"layout": {
					"header_rows": [1],
					"columns": [
						{
							"column": 1,
							"path": ["id"],
						},
						{
							"column": 2,
							"path": ["flag"],
						},
						{
							"column": 3,
							"path": ["amount"],
						},
					],
				},
			}
		for strict: bool in [false, true]:
			var options: Dictionary = { "strict": strict, "write_manifest": false }
			for raw: bool in [true, false]:
				source.coerce_records = not raw
				source.source_path = _write_xlsx_with_xml_overrides(
					root + ".xlsx",
					"Items",
					rows,
					{ "worksheet": xml.replace(target, '><v>1e0</v>') }
				)
				var saved: Dictionary = pipeline.export_profile(profile, options)
				assert_true(
					is_same(
						saved.get("success"),
						true
					),
					str(saved)
				)
				if is_same(
					saved.get("success"),
					true
				):
					var record: Dictionary = _load_database_resource(profile.output_path).tables[0].records[0]
					if raw:
						assert_true(
							is_same(
								record.get("flag"),
								"1e0"
							)
						)
						assert_true(
							is_same(
								record.get("amount"),
								"2.75"
							)
						)
					else:
						assert_true(
							is_same(
								record["flag"],
								true
							)
						)
						assert_true(
							is_same(
								record.get("amount"),
								2.75
							)
						)
			source.source_path = _write_xlsx_with_xml_overrides(
				root + ".xlsx",
				"Items",
				rows,
				{ "worksheet": xml.replace(target, 't="n"><v>10e-1</v>') }
			)
			var exact: Dictionary = pipeline.export_profile(profile, options)
			assert_true(
				GFVariantData.get_option_bool(exact, "success"),
				str(exact)
			)
			var digest: String = FileAccess.get_sha256(profile.output_path)
			for cell: String in [
				't="n"><v>1e</v>',
				't="n"><v>1e+</v>',
				't="n"><v>1e-</v>',
				't="n"><v>0e+</v>',
				't="n"><v>1.00000000000000001</v>',
				't="n"><v>1e-400</v>',
				't="n"><v>2</v>',
				't="n"><v>0.5</v>',
				't="str"><v>1.0</v>',
				't="inlineStr"><is><t>1e0</t></is>',
			]:
				source.source_path = _write_xlsx_with_xml_overrides(
					root + ".xlsx",
					"Items",
					rows,
					{ "worksheet": xml.replace(target, cell) }
				)
				for dry: bool in [true, false]:
					var result: Dictionary = pipeline.export_profile(
						profile,
						options.merged({ "dry_run": dry })
					)
					assert_true(
						is_same(
							result.get("success"),
							false
						),
						cell
					)
					assert_eq(
						FileAccess.get_sha256(profile.output_path),
						digest
					)

			if not structured:
				schema.fail_on_coerce_error = false
				source.source_path = _write_xlsx_with_xml_overrides(
					root + ".xlsx",
					"Items",
					rows,
					{ "worksheet": xml.replace(target, 't="n"><v>1e+</v>') }
				)
				var fallback: Dictionary = pipeline.build_table(source, options)
				assert_eq(
					GFVariantData.get_option_bool(fallback, "success"),
					not strict
				)
				if fallback.success:
					var table: GFConfigTableResource = _get_table_from_result(fallback)
					assert_true(
						is_same(
							table.records[0].get("flag"),
							false
						)
					)
				schema.fail_on_coerce_error = true


func test_structured_boolean_token_stays_explicit_from_cells_to_disk() -> void:
	var root: String = "user://gf-author/gf_structured_flags_" + GFUuid.generate_v4()
	var flag: GFConfigTableColumn = _make_column(&"allow_ai", GFConfigTableColumn.ValueType.BOOL)
	flag.required = false
	flag.default_value = true
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.coerce_values = true
	schema.columns.append(_make_column(&"id", GFConfigTableColumn.ValueType.INT))
	schema.columns.append(flag)
	var layout: Dictionary = {
		"header_rows": [1],
		"columns": [
			{
				"column": 1,
				"path": ["id"],
			},
			{
				"column": 2,
				"path": ["allow_ai"],
			},
		],
		"empty_string_token": "<empty>",
	}
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = schema
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for extension: String in [".csv", ".xlsx"]:
		profile.output_path = _track_path("user://gf-output/" + root.get_file() + extension + ".tres")
		for override: bool in [false, true]:
			var options: Dictionary = { "strict": true, "write_manifest": false }
			schema.fail_on_coerce_error = not override
			source.parse_options = {} if override else { "layout": layout }
			if override:
				options["parse_options"] = { "layout": layout }
			var digest: String = ""
			for value: String in [
				"",
				"false",
				"<empty>",
				"bad",
			]:
				var path: String = root + extension
				if extension == ".csv":
					source.source_path = _write_text(
						path,
						"id,allow_ai\n1," + value + "\n"
					)
				else:
					var rows: Array[PackedStringArray] = [
						PackedStringArray(["id", "allow_ai"]),
						PackedStringArray(["1", value]),
					]
					source.source_path = _write_xlsx_with_xml_overrides(
						path,
						"Items",
						rows,
						{}
					)
				var accepted: bool = value in ["", "false"]
				for dry: bool in [true, false]:
					options["dry_run"] = dry
					var result: Dictionary = pipeline.export_profile(profile, options)
					assert_eq(
						GFVariantData.get_option_bool(result, "success"),
						accepted,
						str(
							[
								extension,
								override,
								value,
								result.get("error"),
							]
						)
					)
				if accepted:
					digest = FileAccess.get_sha256(profile.output_path)
				else:
					assert_eq(
						FileAccess.get_sha256(profile.output_path),
						digest
					)
				var database: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
				assert_not_null(database)
				if database != null:
					assert_true(
						is_same(
							database.tables[0].records[0]["allow_ai"],
							value.is_empty()
						)
					)


func test_boolean_fields_follow_schema_missing_defaults_and_keep_the_runtime_numeric_contract() -> void:
	var column: GFConfigTableColumn = _make_column(&"allow_ai", GFConfigTableColumn.ValueType.BOOL)
	assert_true(
		is_same(
			column.coerce_value(-7),
			true
		)
	)
	assert_true(
		is_same(
			column.coerce_value(0.5),
			true
		)
	)
	for token: String in [
		"y",
		"N",
		"perhaps",
	]:
		var runtime: Dictionary = column.try_coerce_value(token)
		assert_false(
			GFVariantData.get_option_bool(runtime, "ok"),
			token
		)
		assert_true(
			is_same(
				runtime.get("value"),
				false
			)
		)
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.coerce_values = true
	schema.fail_on_coerce_error = false
	schema.columns.append(_make_column(&"id", GFConfigTableColumn.ValueType.INT))
	schema.columns.append(column)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = schema
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var root: String = "user://gf-author/gf_flags_" + GFUuid.generate_v4()
	source.source_path = _write_text(
		root + ".csv",
		"id,allow_ai\n1,\n2,Y\n3,N\n4,on\n5,OFF\n6,yes\n7,no\n8,false\n9,True\n10,1\n11,0\n"
	)
	assert_false(
		GFVariantData.get_option_bool(
			pipeline.build_table(source),
			"success"
		)
	)
	column.required = false
	column.default_value = true
	var result: Dictionary = pipeline.build_table(source)
	assert_true(GFVariantData.get_option_bool(result, "success"))
	if result.success:
		var table: GFConfigTableResource = _get_table_from_result(result)
		var expected: Array[bool] = [
			true,
			true,
			false,
			true,
			false,
			true,
			false,
			false,
			true,
			true,
			false,
		]
		assert_eq(
			table.records.size(),
			expected.size()
		)
		for index: int in table.records.size():
			assert_true(
				is_same(
					table.records[index].get("allow_ai"),
					expected[index]
				)
			)
	for structured: bool in [false, true]:
		if structured:
			column.type_definition = GFConfigTypeDefinition.new()
			column.type_definition.scalar_type = GFConfigTableColumn.ValueType.BOOL
		for value: String in [
			"0",
			"1",
			"true",
			"false",
			"2",
			"-1",
			"0.5",
			'"unknown"',
		]:
			source.source_path = _write_text(
				root + "_%s_%d.json" % [str(structured), hash(value)],
				'[{"id":1,"allow_ai":%s}]' % value
			)
			var built: Dictionary = pipeline.build_table(
				source,
				{ "strict": true }
			)
			assert_eq(
				GFVariantData.get_option_bool(built, "success"),
				value in [
					"0",
					"1",
					"true",
					"false",
				],
				value
			)
			if value != '"unknown"':
				var ordinary: Dictionary = pipeline.build_table(source)
				assert_true(
					GFVariantData.get_option_bool(ordinary, "success"),
					value
				)
				if ordinary.success:
					var table: GFConfigTableResource = _get_table_from_result(ordinary)
					assert_true(
						is_same(
							table.records[0].get("allow_ai"),
							value not in ["0", "false"]
						)
					)
	var flags: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	flags.kind = GFConfigTypeDefinition.Kind.ARRAY
	flags.element_type = column.type_definition
	column.type_definition = flags
	column.default_value = null
	for last: int in [1, 2]:
		source.source_path = _write_text(
			root + "_nested_%d.json" % last,
			'[{"id":1,"allow_ai":["Y",false,0,%d]}]' % last
		)
		var nested: Dictionary = pipeline.build_table(
			source,
			{ "strict": true }
		)
		assert_eq(
			GFVariantData.get_option_bool(nested, "success"),
			last == 1
		)
		var ordinary: Dictionary = pipeline.build_table(source)
		assert_true(GFVariantData.get_option_bool(ordinary, "success"))
		if ordinary.success:
			var table: GFConfigTableResource = _get_table_from_result(ordinary)
			assert_eq(
				GFVariantData.get_option_array(
					table.records[0],
					"allow_ai"
				),
				[
					true,
					false,
					false,
					true,
				]
			)


func test_table_boolean_errors_honor_the_ordinary_schema_policy_only() -> void:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.coerce_values = true
	schema.columns.append(_make_column(&"id", GFConfigTableColumn.ValueType.INT))
	schema.columns.append(_make_column(&"flag", GFConfigTableColumn.ValueType.BOOL))
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = schema
	source.source_path = _write_text(
		"user://gf-author/gf_flag_%s.csv" % GFUuid.generate_v4(),
		"id,flag\n1,perhaps\n"
	)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for strict: bool in [false, true]:
		for fail_on_error: bool in [false, true]:
			schema.fail_on_coerce_error = fail_on_error
			for raw: bool in [false, true]:
				source.coerce_records = not raw
				var built: Dictionary = pipeline.build_table(
					source,
					{ "strict": strict }
				)
				assert_eq(
					GFVariantData.get_option_bool(built, "success"),
					not strict and not fail_on_error
				)
				if built.success:
					var table: GFConfigTableResource = _get_table_from_result(built)
					if raw:
						assert_true(
							is_same(
								table.records[0].get("flag"),
								"perhaps"
							)
						)
					else:
						assert_true(
							is_same(
								table.records[0].get("flag"),
								false
							)
						)


func test_boolean_validation_keeps_raw_blanks_and_checks_trailing_cell_width() -> void:
	var root: String = "user://gf-author/gf_raw_flags_" + GFUuid.generate_v4()
	var flag: GFConfigTableColumn = _make_column(&"flag", GFConfigTableColumn.ValueType.BOOL)
	flag.required = false
	flag.default_value = true
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.coerce_values = true
	schema.columns.append(_make_column(&"id", GFConfigTableColumn.ValueType.INT))
	schema.columns.append(flag)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = schema
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"items"
	profile.output_path = _track_path("user://gf-output/" + root.get_file() + ".tres")
	profile.sources.append(source)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var rows: Array[PackedStringArray] = [
		PackedStringArray(["id", "flag"]),
		PackedStringArray(["1", ""]),
	]
	var original: String = '<c r="B2" t="inlineStr"><is><t></t></is></c>'
	var sheet: String = _xlsx_sheet_xml(rows)
	assert_true(sheet.contains(original))
	var blank: String = _write_xlsx_with_xml_overrides(
		root + ".xlsx",
		"Items",
		rows,
		{ "worksheet": sheet }
	)
	var csv: String = _write_text(
		root + ".csv",
		"id,flag\n1,  \n"
	)
	source.parse_options = { "trim_cells": false }
	source.coerce_records = false
	for path: String in [csv, blank]:
		source.source_path = path
		for strict: bool in [false, true]:
			var result: Dictionary = pipeline.export_profile(
				profile,
				{ "strict": strict, "write_manifest": false }
			)
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
			if result.success:
				var db: GFConfigDatabaseResource = _load_database_resource(profile.output_path)
				var row: Dictionary = db.tables[0].records[0]
				assert_true(row.has("flag"))
				assert_true(
					is_same(
						row.get("flag"),
						"  " if path == csv else ""
					)
				)
				assert_true(
					is_same(
						row.get("id"),
						"1"
					)
				)
	source.coerce_records = true
	for cell: String in ['<c r="B2"/>', ""]:
		source.source_path = _write_xlsx_with_xml_overrides(
			root + "_%d.xlsx" % cell.length(),
			"Items",
			rows,
			{ "worksheet": sheet.replace(original, cell) }
		)
		for relaxed: bool in [false, true]:
			source.parse_options = { "strict_row_width": false } if relaxed else {}
			var built: Dictionary = pipeline.build_table(
				source,
				{ "strict": true }
			)
			assert_eq(
				GFVariantData.get_option_bool(built, "success"),
				relaxed or not cell.is_empty()
			)
			if built.success:
				var table: GFConfigTableResource = _get_table_from_result(built)
				assert_true(
					is_same(
						table.records[0].get("flag"),
						true
					)
				)
			else:
				assert_string_contains(
					str(built.get("report")),
					"row_missing_cells"
				)


func test_xlsx_content_preserves_literal_and_referenced_characters_across_markup() -> void:
	for raw: String in [
		"\ufeffA",
		"&#xFEFF;A",
		"&#65279;A",
		"<![CDATA[\ufeff]]>A",
		"<!--before-->\ufeff<?note ok?>A",
	]:
		_assert_xlsx_string_runs(
			"<t>" + raw + "</t>",
			"\ufeffA",
			raw
		)
	_assert_xlsx_string_runs("<t>A&amp;#65;<![CDATA[&amp;]]></t>", "A&#65;&amp;")


func test_xlsx_phonetic_runs_are_not_cell_text() -> void:
	var phonetic: String = '<rPh sb="0" eb="2"><t>トウキョウ</t></rPh>'
	var rich_text: String = "<r><t>東</t></r><r><t>京</t></r>"
	var uri: String = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
	for content: String in [
		"<t>東京</t>",
		" <r><rPr><b/></rPr><t>東</t></r>\n<r><t>京</t></r> ",
		"<t>東京</t>" + phonetic,
		rich_text + '<rPh sb="0" eb="1"><t>トウ</t></rPh><rPh sb="1" eb="2"><t>キョウ</t></rPh>',
		rich_text + '<x:rPh xmlns:x="%s" sb="0" eb="2"><x:t><![CDATA[トウキョウ]]></x:t></x:rPh>' % uri,
	]:
		_assert_xlsx_string_runs(content, "東京")


func test_xlsx_preserves_short_whitespace_runs_in_inline_and_shared_text() -> void:
	for spaces: String in [
		" ",
		"  ",
		"   ",
	]:
		var content: String = '<r><t>A</t></r><r><t xml:space="preserve">%s</t></r><r><t>B</t></r>' % spaces
		_assert_xlsx_string_runs(
			content,
			"A" + spaces + "B"
		)
	_assert_xlsx_string_runs('<t xml:space="preserve">東<?note ok?> <!-- gap --> <![CDATA[京]]></t>', "東  京")
	_assert_xlsx_string_runs('<r><t>A</t></r>  <r><t>&#32;</t></r><r><t>B</t></r>', "A B")


func test_xlsx_preserves_whitespace_in_cached_formula_and_shared_strings() -> void:
	for spaces: String in [
		" ",
		"  ",
		"   ",
	]:
		var text: String = "A<!--separator-->" + spaces + "<!--separator-->B"
		_assert_xlsx_string_runs(
			"<t>" + text + "</t>",
			"A" + spaces + "B",
			text
		)
	_assert_xlsx_string_runs(
		"<t>A B</t>",
		"A B",
		"A<![CDATA[]]> <!--gap-->B"
	)


func _assert_xlsx_string_runs(
	content: String,
	expected: String,
	cached: String = ""
) -> void:
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"inline",
				"9",
			]
		),
		PackedStringArray(
			[
				"2",
				"shared",
				"8",
			]
		),
		PackedStringArray(
			[
				"3",
				"next",
				"7",
			]
		),
	]
	var xml: String = _xlsx_sheet_xml(rows)
	xml = xml.replace('t="inlineStr"><is><t>shared</t></is>', 't="s"><v>0</v>')
	xml = xml.replace('t="inlineStr"><is><t>next</t></is>', 't="s"><v>1</v>')
	if not cached.is_empty():
		xml = xml.replace(
			't="inlineStr"><is><t>inline</t></is>',
			't="str"><f>"A B"</f><v>%s</v>' % cached
		)
	var uri: String = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
	var strings: String = (
		'<sst xmlns="%s"><si>%s</si><si><t>大阪</t></si></sst>'
		% [uri, content]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = _write_xlsx_with_xml_overrides(
		"user://gf-author/gf_string_runs_%s.xlsx" % GFUuid.generate_v4(),
		"Items",
		rows,
		{ "worksheet": xml.replace("<t>inline</t>", content), "shared_strings": strings }
	)
	source.table_name = &"items"
	source.schema = _make_item_schema()
	var result: Dictionary = _call_pipeline(
		&"build_table",
		[
			source,
			{ "strict": true },
		]
	)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	var table: GFConfigTableResource = _get_table_from_result(result)
	if table == null or table.records.size() != 3:
		fail_test("应读回正文和两个独立的共享字符串。")
		return
	assert_eq(
		GFVariantData.get_option_string(
			table.records[0],
			"name"
		),
		expected,
		"inlineStr" if cached.is_empty() else "str"
	)
	assert_eq(
		GFVariantData.get_option_string(
			table.records[1],
			"name"
		),
		expected,
		"sharedStrings"
	)
	assert_eq(
		GFVariantData.get_option_string(
			table.records[2],
			"name"
		),
		"大阪",
		"下一项的索引保持不变"
	)


func test_pipeline_xlsx_preserves_empty_shared_string_slots() -> void:
	var empty_encodings: PackedStringArray = PackedStringArray(
		[
			"<si/>",
			"<si></si>",
			"<si><t/></si>",
			"<si><t/> \n</si>",
		]
	)
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"empty",
				"2",
			]
		),
		PackedStringArray(
			[
				"2",
				"sentinel",
				"3",
			]
		),
	]
	var worksheet: String = _xlsx_sheet_xml(rows)
	worksheet = worksheet.replace("<c r=\"B2\" t=\"inlineStr\"><is><t>empty</t></is></c>", "<c r=\"B2\" t=\"s\"><v>0</v></c>")
	worksheet = worksheet.replace("<c r=\"B3\" t=\"inlineStr\"><is><t>sentinel</t></is></c>", "<c r=\"B3\" t=\"s\"><v>1</v></c>")
	assert_true(worksheet.contains("<c r=\"B2\" t=\"s\"><v>0</v></c>"))
	for empty_encoding: String in empty_encodings:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.source_path = _write_xlsx_with_xml_overrides(
			"user://gf-author/gf_config_pipeline_empty_shared_%d.xlsx" % Time.get_ticks_usec(),
			"Items",
			rows,
			{ "worksheet": worksheet, "shared_strings": ("<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">%s<si><t>after-empty</t></si></sst>" % empty_encoding), }
		)
		source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
		source.schema = _make_item_schema()
		var result: Dictionary = _call_pipeline(
			&"build_table",
			[source]
		)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			"合法空 shared string 必须占据自己的索引：%s，%s"
			% [empty_encoding, result.get("error", "")]
		)
		var table: GFConfigTableResource = _get_table_from_result(result)
		if table != null and table.records.size() == 2:
			assert_eq(
				GFVariantData.get_option_string(
					table.records[0],
					"name"
				),
				"",
				"索引 0 应保留为空字符串。"
			)
			assert_eq(
				GFVariantData.get_option_string(
					table.records[1],
					"name"
				),
				"after-empty",
				"空项后续索引不得前移。"
			)
		else:
			fail_test("空项夹具必须完整导入两条记录。")


func test_pipeline_xlsx_empty_shared_strings_consume_string_count_budget() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = _write_xlsx_with_xml_overrides(
		"user://gf-author/gf_config_pipeline_empty_shared_budget_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
		],
		{ "shared_strings": "<sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><si/><si/></sst>", }
	)
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = { "max_xlsx_shared_strings": 1 }

	var result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)

	assert_false(
		GFVariantData.get_option_bool(result, "success"),
		"空 shared string 也必须占用条目预算。"
	)
	assert_true(GFVariantData.get_option_string(result, "error").contains("max_xlsx_shared_strings"))


func test_pipeline_xlsx_layout_is_bound_to_reader_receipt() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_receipt_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"Potion",
					"2.5",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	var read_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(source)
	var _replacement_path: String = _write_xlsx(
		xlsx_path,
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"2",
					"Elixir",
					"7.5",
				]
			),
		]
	)
	var layout_result: Dictionary = (GFConfigPipelineLayoutStage.new().decode_source(source, read_result))

	assert_true(
		GFVariantData.get_option_bool(read_result, "success"),
		"Reader 应先取得 XLSX 编译收据。"
	)
	assert_false(
		GFVariantData.get_option_bool(layout_result, "success"),
		"XLSX 在 Reader 与 Layout 之间变化时必须 fail-closed。"
	)
	assert_true(
		GFVariantData.get_option_string(layout_result, "error").contains("changed"),
		"XLSX 身份漂移应返回明确错误。"
	)


func test_pipeline_xlsx_unlimited_file_budget_uses_framework_archive_cap() -> void:
	var layout_stage: GFConfigPipelineLayoutStage = GFConfigPipelineLayoutStage.new()
	assert_eq(
		layout_stage._resolve_xlsx_archive_file_limit(0),
		GF_BOUNDED_ZIP_SUPPORT_SCRIPT.get_absolute_max_archive_bytes(),
		"项目 unlimited sentinel 必须映射为 ZIP archive 绝对硬上限。"
	)
	assert_eq(
		layout_stage._resolve_xlsx_total_uncompressed_limit(
			{ "max_xlsx_total_uncompressed_bytes": -1 },
			0
		),
		GF_BOUNDED_ZIP_SUPPORT_SCRIPT.get_absolute_max_total_uncompressed_bytes(),
		"累计解压 unlimited sentinel 必须映射为 ZIP 绝对硬上限。"
	)
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_unlimited_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"Potion",
					"2.5",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = { "sheet_name": "Items", "max_xlsx_file_bytes": -1, }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)

	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"文档化的 -1 文件预算必须由 ZIP 层收敛到框架绝对硬上限。"
	)
	assert_not_null(table, "无限制文件预算下的合法 XLSX 应返回表资源。")


func test_pipeline_xlsx_source_respects_comment_prefix_parse_options() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_comment_options_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"#note",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"# local",
					"",
					"",
					"",
				]
			),
			PackedStringArray(
				[
					"1",
					"internal",
					"Potion",
					"2.5",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = {
		"sheet_name": "Items",
		"comment_prefixes": PackedStringArray(["#"]),
	}

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)
	var first_record: Dictionary = table.records[0] if table != null and not table.records.is_empty() else {}

	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"XLSX 注释行列选项不应破坏导表。"
	)
	assert_not_null(table, "XLSX 来源应返回表资源。")
	assert_eq(
		table.records.size(),
		1,
		"注释行不应进入表资源。"
	)
	assert_eq(
		GFVariantData.get_option_string(first_record, "name"),
		"Potion",
		"非注释列应保留。"
	)
	assert_false(
		first_record.has(&"#note"),
		"注释列不应写入表资源记录。"
	)


func test_pipeline_reports_xlsx_row_limit_exceeded() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_row_limit_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"Potion",
					"2.5",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = { "sheet_name": "Items", "max_xlsx_rows": 1, }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"超过 XLSX 行数上限时不应构建表资源。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"parse_failed"
		),
		"错误报告应包含 XLSX parse_failed。"
	)
	assert_true(
		GFVariantData.get_option_string(table_result, "error").contains("max_xlsx_rows"),
		"错误应说明行数上限。"
	)


func test_pipeline_reports_xlsx_entry_count_limit_before_reading_entries() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_entry_count_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"Potion",
					"2.5",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = { "max_xlsx_entry_count": 2, }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"超过 XLSX entry 数量上限时不应构建表资源。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"parse_failed"
		),
		"错误报告应包含 XLSX parse_failed。"
	)
	assert_true(
		GFVariantData.get_option_string(table_result, "error").contains("max_xlsx_entry_count"),
		"错误应说明 entry 数量上限。"
	)


func test_pipeline_reports_xlsx_entry_size_limit_before_reading_entries() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_entry_size_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"Potion",
					"2.5",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = { "max_xlsx_entry_bytes": 32, }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"声明解压大小超限的 XLSX entry 必须在读取前拒绝。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"parse_failed"
		),
		"entry 大小预检错误应进入 parse_failed。"
	)
	assert_true(
		GFVariantData.get_option_string(table_result, "error").contains("max_xlsx_entry_bytes"),
		"错误应说明 entry 解压大小上限。"
	)


func test_pipeline_reports_xlsx_compression_ratio_limit_before_reading_entries() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_ratio_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"PotionPotionPotionPotionPotionPotionPotionPotion",
					"2.5",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = { "max_xlsx_compression_ratio": 1, }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"异常压缩比的 XLSX 必须在读取前拒绝。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"parse_failed"
		),
		"压缩比预检错误应进入 parse_failed。"
	)
	assert_true(
		GFVariantData.get_option_string(table_result, "error").contains("max_xlsx_compression_ratio"),
		"错误应说明 XLSX 压缩比上限。"
	)


func test_pipeline_reports_xlsx_missing_header_row() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf_config_pipeline_missing_header_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(
				[
					"1",
					"Potion",
					"2.5",
				]
			),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = { "sheet_name": "Items", "header_row": 3, }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"缺失指定 header row 的 XLSX 不应被当作空表成功导入。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"parse_failed"
		),
		"错误报告应包含 XLSX parse_failed。"
	)
	assert_true(
		GFVariantData.get_option_string(table_result, "error").contains("header row is missing"),
		"错误应说明 header row 缺失。"
	)


func test_pipeline_reports_xlsx_empty_header_row() -> void:
	var xlsx_path: String = _write_xlsx(
		"user://gf-author/gf_config_pipeline_empty_header_%d.xlsx" % Time.get_ticks_usec(),
		"Items",
		[
			PackedStringArray(["", ""]),
			PackedStringArray(["1", "Potion"]),
		]
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.schema = _make_item_schema()
	source.parse_options = { "sheet_name": "Items" }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"空 header row 的 XLSX 不应生成无字段记录。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"parse_failed"
		),
		"错误报告应包含 XLSX parse_failed。"
	)
	assert_true(
		GFVariantData.get_option_string(table_result, "error").contains("header row is empty"),
		"错误应说明 header row 为空。"
	)


func test_pipeline_builds_schema_from_typed_csv_headers() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_typed_headers_%d.csv" % Time.get_ticks_usec(),
		"id:int!,name:string,power:float\n1,Potion,2.5\n2,Ether,3\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema_options = {
		"typed_headers": true,
		"id_field": &"id",
		"require_unique_id": true,
	}

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)
	var schema: GFConfigTableSchema = table.schema if table != null else null
	var id_column: GFConfigTableColumn = schema.get_column(&"id") if schema != null else null
	var power_column: GFConfigTableColumn = schema.get_column(&"power") if schema != null else null
	var first_record: Dictionary = table.records[0] if table != null and not table.records.is_empty() else {}

	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"类型化 CSV 表头应能生成 schema 并构建表资源。"
	)
	assert_not_null(schema, "类型化表头应生成表 schema。")
	assert_not_null(id_column, "类型化表头应生成 id 字段声明。")
	assert_not_null(power_column, "类型化表头应生成 power 字段声明。")
	assert_eq(
		id_column.value_type,
		GFConfigTableColumn.ValueType.INT,
		"id:int! 应声明为 int 字段。"
	)
	assert_true(id_column.required, "id:int! 应声明为必填字段。")
	assert_false(id_column.allow_null, "id:int! 应禁止 null。")
	assert_eq(
		power_column.value_type,
		GFConfigTableColumn.ValueType.FLOAT,
		"power:float 应声明为 float 字段。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_record, "id"),
		1,
		"类型化表头生成的 schema 应默认转换 CSV 字符串 ID。"
	)
	assert_eq(
		GFVariantData.get_option_float(first_record, "power"),
		2.5,
		"类型化表头生成的 schema 应默认转换 CSV 字符串数值。"
	)
	assert_false(
		first_record.has(&"id:int!"),
		"写入资源的记录字段名应清理为稳定字段名。"
	)


func test_pipeline_builds_schema_from_typed_csv_header_type_row() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_typed_header_type_row_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\nint!,string,float\n1,Potion,2.5\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema_options = {
		"typed_headers": true,
		"typed_header_type_row": true,
		"require_unique_id": true,
	}

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)
	var schema: GFConfigTableSchema = table.schema if table != null else null
	var id_column: GFConfigTableColumn = schema.get_column(&"id") if schema != null else null
	var power_column: GFConfigTableColumn = schema.get_column(&"power") if schema != null else null
	var first_record: Dictionary = table.records[0] if table != null and not table.records.is_empty() else {}

	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"独立类型行应能生成 schema 并构建表资源。"
	)
	assert_not_null(id_column, "类型行应生成 id 字段声明。")
	assert_not_null(power_column, "类型行应生成 power 字段声明。")
	assert_eq(
		id_column.value_type,
		GFConfigTableColumn.ValueType.INT,
		"类型行 int! 应声明为 int 必填字段。"
	)
	assert_true(id_column.required, "类型行 int! 应保留必填标记。")
	assert_eq(
		power_column.value_type,
		GFConfigTableColumn.ValueType.FLOAT,
		"类型行 float 应声明为 float 字段。"
	)
	assert_eq(
		table.records.size(),
		1,
		"类型行本身不应写入记录列表。"
	)
	assert_eq(
		GFVariantData.get_option_int(first_record, "id"),
		1,
		"类型行生成的 schema 应转换 CSV 字符串 ID。"
	)
	assert_eq(
		GFVariantData.get_option_float(first_record, "power"),
		2.5,
		"类型行生成的 schema 应转换 CSV 字符串数值。"
	)
	assert_eq(
		GFVariantData.get_option_string(schema.metadata, "schema_source"),
		"typed_header_type_row",
		"schema metadata 应标记类型行来源。"
	)


func test_pipeline_reports_missing_typed_csv_header_type_row() -> void:
	var csv_path: String = _write_text(
		"user://gf_config_pipeline_missing_typed_header_type_row_%d.csv" % Time.get_ticks_usec(),
		"id,name\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema_options = { "typed_headers": true, "typed_header_type_row": true, }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"启用类型行但缺少类型行时应报告错误。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"missing_typed_header_type_row"
		),
		"错误报告应包含缺少类型行。"
	)


func test_pipeline_builds_schema_from_typed_csv_header_type_row_without_data_rows() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_empty_typed_header_type_row_%d.csv" % Time.get_ticks_usec(),
		"id,name\nint!,string\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema_options = { "typed_headers": true, "typed_header_type_row": true, }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)
	var schema: GFConfigTableSchema = table.schema if table != null else null
	var id_column: GFConfigTableColumn = schema.get_column(&"id") if schema != null else null

	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"只有表头和类型行时也应能构建空表资源。"
	)
	assert_not_null(id_column, "空表 schema 应包含类型行声明的字段。")
	assert_eq(
		id_column.value_type,
		GFConfigTableColumn.ValueType.INT,
		"空表 schema 应保留类型行字段类型。"
	)
	assert_eq(
		table.records.size(),
		0,
		"类型行空表不应生成数据记录。"
	)


func test_pipeline_builds_schema_from_typed_csv_headers_without_rows() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_empty_typed_headers_%d.csv" % Time.get_ticks_usec(),
		"id:int!,name:string\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema_options = { "typed_headers": true }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var table: GFConfigTableResource = _get_table_from_result(table_result)
	var schema: GFConfigTableSchema = table.schema if table != null else null
	var id_column: GFConfigTableColumn = schema.get_column(&"id") if schema != null else null
	var record_count: int = table.records.size() if table != null else -1

	assert_true(
		GFVariantData.get_option_bool(table_result, "success"),
		"只有类型化表头的 CSV 也应能构建空表资源。"
	)
	assert_not_null(schema, "空表也应保留由表头声明生成的 schema。")
	assert_not_null(id_column, "空表 schema 应包含类型化表头字段。")
	assert_eq(
		id_column.value_type,
		GFConfigTableColumn.ValueType.INT,
		"空表 schema 应保留表头类型。"
	)
	assert_eq(
		record_count,
		0,
		"只有表头时记录列表应为空。"
	)


func test_pipeline_reports_invalid_typed_header_type() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_bad_typed_headers_%d.csv" % Time.get_ticks_usec(),
		"id:uuid\n1\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema_options = { "typed_headers": true }

	var table_result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"未知类型化表头类型不应静默导入。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"unsupported_typed_header_type"
		),
		"错误报告应包含不支持的表头类型。"
	)


func test_pipeline_profile_exports_database_resource() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_profile_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_profile_database_%d.tres" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"dev"
	profile.database_id = &"main"
	profile.version = "profile-test"
	profile.output_path = output_path
	profile.sources = [source]
	profile.build_options = {
		"metadata": { "build": "profile" },
	}
	profile.metadata = { "owner": "test" }

	var export_result: Dictionary = _call_pipeline(
		&"export_profile",
		[profile]
	)
	var database: GFConfigDatabaseResource = _get_database_from_result(export_result)
	var save_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "save_result")
	var loaded: GFConfigDatabaseResource = _load_database_resource(output_path)

	assert_true(
		GFVariantData.get_option_bool(export_result, "success"),
		"Profile 应能构建并保存数据库资源。"
	)
	assert_not_null(database, "Profile 导出结果应返回数据库资源。")
	assert_true(
		GFVariantData.get_option_bool(save_result, "success"),
		"Profile 导出应包含保存成功结果。"
	)
	assert_eq(
		database.database_id,
		&"main",
		"Profile database_id 应写入数据库资源。"
	)
	assert_eq(
		database.version,
		"profile-test",
		"Profile version 应写入数据库资源。"
	)
	assert_eq(
		GFVariantData.get_option_string(database.metadata, "build"),
		"profile",
		"build_options metadata 应写入数据库资源。"
	)
	assert_eq(
		GFVariantData.get_option_string(database.metadata, "owner"),
		"test",
		"Profile metadata 应合并写入数据库资源。"
	)
	assert_not_null(loaded, "Profile 保存后的数据库资源应能重新加载。")


func test_pipeline_profile_exports_database_json() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_profile_json_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_profile_database_%d.json" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"json"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.sources = [source]
	profile.save_options = { "include_indexes": true, "indent": "", }

	var export_result: Dictionary = _call_pipeline(
		&"export_profile",
		[profile]
	)
	var save_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "save_result")
	var loaded_data: Dictionary = _load_json_dictionary(output_path)
	var tables: Array = GFVariantData.get_option_array(loaded_data, "tables")
	var first_table: Dictionary = GFVariantData.as_dictionary(tables[0]) if not tables.is_empty() else {}

	assert_true(
		GFVariantData.get_option_bool(export_result, "success"),
		"Profile 应能导出 JSON 数据库。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(save_result, "format"),
		&"json",
		"Profile 保存结果应报告 JSON 输出格式。"
	)
	assert_eq(
		GFVariantData.get_option_string(loaded_data, "format"),
		"gf.config.database",
		"Profile JSON 导出应带稳定格式标识。"
	)
	assert_true(
		first_table.has("records_by_id"),
		"include_indexes 时 JSON 导出应包含 ID 索引。"
	)


func test_pipeline_profile_manifest_uses_canonical_output_identities() -> void:
	var suffix: int = Time.get_ticks_usec()
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_canonical_manifest_items_%d.csv" % suffix,
		"id,name,power\n1,Potion,2.5\n"
	)
	var canonical_output_path: String = "user://gf-output/gf_config_pipeline_canonical_manifest_%d/config.json" % suffix
	var canonical_access_path: String = "user://gf-output/gf_config_pipeline_canonical_manifest_%d/access.gd" % suffix
	var canonical_manifest_path: String = "%s.manifest.json" % canonical_output_path
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"canonical_manifest"
	profile.database_id = &"main"
	profile.output_path = "  user:\\\\gf-output\\gf_config_pipeline_canonical_manifest_%d/./config.json  " % suffix
	profile.access_output_path = "user:\\\\gf-output\\gf_config_pipeline_canonical_manifest_%d/./access.gd" % suffix
	profile.sources = [source]

	var export_result: Dictionary = _call_pipeline(
		&"export_profile",
		[
			profile,
			{ "dry_run": true, "write_manifest": true, },
		]
	)
	var access_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "access_result")
	var manifest_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "manifest_result")
	var manifest: Dictionary = GFVariantData.get_option_dictionary(export_result, "manifest")
	var output_entries: Array = GFVariantData.get_option_array(manifest, "output_entries")
	var database_entry: Dictionary = GFVariantData.as_dictionary(output_entries[0]) if output_entries.size() > 0 else {}
	var access_entry: Dictionary = GFVariantData.as_dictionary(output_entries[1]) if output_entries.size() > 1 else {}

	assert_true(
		GFVariantData.get_option_bool(export_result, "success"),
		"可规范化路径的 dry-run Profile 导出应成功。"
	)
	assert_eq(
		GFVariantData.get_option_string(export_result, "output_path"),
		canonical_output_path,
		"导出结果应使用 canonical database identity。"
	)
	assert_eq(
		GFVariantData.get_option_string(access_result, "path"),
		canonical_access_path,
		"访问器结果应使用 canonical identity。"
	)
	assert_eq(
		GFVariantData.get_option_string(export_result, "manifest_path"),
		canonical_manifest_path,
		"manifest 路径应使用 canonical identity。"
	)
	assert_eq(
		GFVariantData.get_option_string(manifest_result, "path"),
		canonical_manifest_path,
		"manifest writer report 应使用 canonical identity。"
	)
	assert_eq(
		GFVariantData.get_option_string(database_entry, "path"),
		canonical_output_path,
		"manifest database entry 必须绑定实际 target。"
	)
	assert_eq(
		GFVariantData.get_option_string(access_entry, "path"),
		canonical_access_path,
		"manifest access entry 必须绑定实际 target。"
	)


func test_pipeline_profile_validates_all_output_uris_before_database_preflight() -> void:
	var suffix: int = Time.get_ticks_usec()
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_path_plan_items_%d.csv" % suffix,
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _write_text(
		"user://gf-output/gf_config_pipeline_path_plan_config_%d.json" % suffix,
		"unowned\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()
	var access_profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	access_profile.input_roots = ["user://gf-author"]
	access_profile.generated_root = "user://gf-output"
	access_profile.profile_id = &"path_plan_access"
	access_profile.database_id = &"main"
	access_profile.output_path = output_path
	access_profile.access_output_path = "C:/outside/config_access.gd"
	access_profile.sources = [source]
	var manifest_profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	manifest_profile.input_roots = ["user://gf-author"]
	manifest_profile.generated_root = "user://gf-output"
	manifest_profile.profile_id = &"path_plan_manifest"
	manifest_profile.database_id = &"main"
	manifest_profile.output_path = output_path
	manifest_profile.access_output_path = "user://gf-output/gf_config_pipeline_path_plan_access_%d.gd" % suffix
	manifest_profile.sources = [source]

	var access_failure: Dictionary = _call_pipeline(
		&"export_profile",
		[
			access_profile,
			{ "dry_run": true, },
		]
	)
	var manifest_failure: Dictionary = _call_pipeline(
		&"export_profile",
		[
			manifest_profile,
			{
				"dry_run": true,
				"manifest_path": "C:/outside/config.manifest.json",
				"write_manifest": true,
			},
		]
	)
	var manifest_result: Dictionary = GFVariantData.get_option_dictionary(manifest_failure, "manifest_result")
	var access_result: Dictionary = GFVariantData.get_option_dictionary(access_failure, "access_result")
	var manifest_access_result: Dictionary = GFVariantData.get_option_dictionary(manifest_failure, "access_result")

	assert_false(
		GFVariantData.get_option_bool(access_failure, "success"),
		"非法 access URI 必须在 database writer preflight 前失败。"
	)
	assert_true(
		GFVariantData.get_option_dictionary(access_failure, "save_result").is_empty(),
		"access 路径计划失败前不得进入 database writer preflight。"
	)
	assert_eq(
		GFVariantData.get_option_int(access_result, "error_code"),
		ERR_INVALID_PARAMETER,
		"access 路径计划失败应保留结构化参数错误。"
	)
	assert_true(
		GFVariantData.get_option_string(access_failure, "error").contains("res:// 或 user://"),
		"access 失败应保留 URI 迁移提示。"
	)
	assert_false(
		GFVariantData.get_option_bool(manifest_failure, "success"),
		"非法 manifest URI 必须在 database writer preflight 前失败。"
	)
	assert_true(
		GFVariantData.get_option_dictionary(manifest_failure, "save_result").is_empty(),
		"manifest 路径计划失败前不得进入 database writer preflight。"
	)
	assert_true(
		manifest_access_result.is_empty(),
		"manifest 路径计划失败前不得进入 access writer preflight。"
	)
	assert_eq(
		GFVariantData.get_option_string(manifest_failure, "manifest_path"),
		"C:/outside/config.manifest.json",
		"manifest 路径失败应保留调用方原始身份用于诊断。"
	)
	assert_eq(
		GFVariantData.get_option_int(manifest_result, "error_code"),
		ERR_INVALID_PARAMETER,
		"manifest 路径计划失败应报告参数错误。"
	)
	assert_eq(
		_read_text(output_path),
		"unowned\n",
		"整批路径计划失败不得改写已有产物。"
	)


func test_trace_selects_workbook_sheets_from_frozen_build_evidence() -> void:
	var workbook: String = _xlsx_workbook_xml("Archive").replace("</sheets>", '<sheet name="LiveA" sheetId="2" r:id="rId2"/><sheet name="LiveB" sheetId="3" r:id="rId3"/></sheets>')
	var rels: String = _xlsx_workbook_relationships_xml().replace(
		"</Relationships>",
		_worksheet_relation(2) + _worksheet_relation(3) + "</Relationships>"
	)
	var header: PackedStringArray = PackedStringArray(
		[
			"id",
			"name",
			"power",
		]
	)
	var path: String = _write_xlsx_with_xml_overrides(
		"user://gf-author/gf_trace_sheets_%d.xlsx" % Time.get_ticks_usec(),
		"Archive",
		[
			header,
			PackedStringArray(
				[
					"1",
					"old",
					"1",
				]
			),
		],
		{
			"workbook": workbook,
			"relationships": rels,
			"second_sheet": _xlsx_sheet_xml(
				[
					header,
					PackedStringArray(
						[
							"2",
							"first",
							"2",
						]
					),
				]
			),
			"third_sheet": _xlsx_sheet_xml(
				[
					header,
					PackedStringArray(
						[
							"3",
							"second",
							"3",
						]
					),
				]
			),
		}
	)
	for mode: String in [
		"source",
		"profile",
		"override",
		"call",
		"single",
	]:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = &"items"
		source.source_path = path
		source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
		source.schema = _make_item_schema()
		var profile: GFConfigPipelineProfile = _trace_profile(source)
		var actual: Array = ["LiveB", "LiveA"]
		var effective: Dictionary = { "sheet_names": actual }
		var options: Dictionary = {}
		source.parse_options = {
			"sheet_names": ["Archive"],
		}
		match mode:
			"source":
				source.parse_options = effective
			"profile":
				source.parse_options = {}
				profile.build_options = { "parse_options": effective }
			"override":
				profile.build_options = { "parse_options": effective }
			"call":
				options = { "parse_options": effective }
			"single":
				source.parse_options = { "sheet_index": 0 }
				options = {
					"parse_options": { "sheet_index": 2 },
				}
		var location: Dictionary = _trace_exported_getter(profile, options)
		var mapped: bool = location.ok
		var sheet_name: String = location.sheet_name
		assert_true(mapped, mode)
		if mode == "single":
			var sheet_index: int = location.sheet_index
			var column: int = location.declaration.column
			assert_eq(sheet_name, "LiveB")
			assert_eq(sheet_index, 2)
			assert_eq(column, 3)
		else:
			var names: Array = location.sheet_names
			assert_eq(
				names,
				actual,
				mode
			)
			assert_eq(sheet_name, "")
			assert_true(location.has("sheet_index") and location.sheet_index == null)
			assert_false(location.has("declaration"))


func test_trace_rejects_missing_or_ambiguous_xlsx_sheet_evidence() -> void:
	var sheet: Dictionary = { "sheet_name": "Live", "sheet_index": 1 }
	for origins: Array in [
		[],
		[sheet, {}],
		[sheet, sheet],
	]:
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
			&"items",
			"user://gf-author/items.xlsx",
			&"xlsx",
			[],
			null,
			{ "sheets": origins }
		)
		var read_location: GFConfigIRReadResult = table.get_declaration_location(&"power")
		assert_true(read_location.success, read_location.error)
		var checked_location: Dictionary = read_location.value
		assert_true(checked_location.is_empty())


func test_trace_uses_physical_header_key_for_separate_type_rows() -> void:
	for separate: bool in [true, false]:
		var text: String = "id,power\nint!,float\n" if separate else "id:int!,power:float\n"
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = &"items"
		source.source_path = _write_text(
			"user://gf-author/gf_trace_type_row_%d.csv" % Time.get_ticks_usec(),
			text + "1,2.5\n"
		)
		source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
		source.schema_options = { "typed_headers": true, "typed_header_type_row": separate }
		var location: Dictionary = _trace_exported_getter(
			_trace_profile(source),
			{}
		)
		var mapped: bool = location.ok
		var field: String = location.field
		var header_line: int = location.declaration.line
		var column: int = location.declaration.column
		assert_true(mapped)
		assert_eq(field, "power")
		assert_eq(header_line, 1)
		assert_eq(column, 2)


func test_review_trace_distinguishes_literal_keys_from_nested_paths() -> void:
	for example: Dictionary in [
		{
			"csv": "id,stats,stats.hp\n,hp,\none,12,99\n",
			"field": "stats.hp",
			"getter": "get_stats_hp",
			"cell": "C1",
			"column": 3,
		},
		{
			"csv": "id,literal.dot\n,\none,kept\n",
			"field": "literal.dot",
			"getter": "get_literal_dot",
			"cell": "B1",
			"column": 2,
		},
		{
			"csv": "id,power\n,\none,12\n",
			"field": "power",
			"getter": "get_power",
			"cell": "B1",
			"column": 2,
		},
	]:
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = &"items"
		var csv: String = example.csv
		source.source_path = _write_text(
			"user://gf-author/gf_trace_literal_%d.csv" % Time.get_ticks_usec(),
			csv
		)
		source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
		source.parse_options = {
			"layout": {
				"header_rows": [1, 2],
			},
		}
		var getter: String = example.getter
		var expected_field: String = example.field
		var expected_cell: String = example.cell
		var expected_column: int = example.column
		var location: Dictionary = _trace_exported_getter(
			_trace_profile(source),
			{},
			getter
		)
		assert_true(GFVariantData.get_option_bool(location, "ok"))
		assert_eq(
			GFVariantData.get_option_string(location, "field"),
			expected_field
		)
		var declaration: Dictionary = GFVariantData.get_option_dictionary(location, "declaration")
		assert_eq(
			GFVariantData.get_option_string(declaration, "cell"),
			expected_cell
		)
		assert_eq(
			GFVariantData.get_option_int(declaration, "line"),
			1
		)
		assert_eq(
			GFVariantData.get_option_int(declaration, "column"),
			expected_column
		)
		assert_eq(
			GFVariantData.get_option_array(declaration, "field_segments"),
			[expected_field]
		)


func test_review_trace_omits_ambiguous_or_nested_only_declarations() -> void:
	var nested: Dictionary = {
		"field_segments": ["stats", "hp"],
		"cell": "B2",
	}
	var literal: Dictionary = {
		"field_segments": ["stats.hp"],
		"cell": "C1",
	}
	for fields: Dictionary in [
		{ "stats.hp": nested },
		{
			"stats.hp": nested,
			"left": literal,
			"right": literal,
		},
	]:
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
			&"items",
			"user://gf-author/items.csv",
			&"csv",
			[],
			null,
			{
				"header_location": { "fields": fields },
			}
		)
		var read_location: GFConfigIRReadResult = table.get_declaration_location(&"stats.hp")
		assert_true(read_location.success, read_location.error)
		var checked_location: Dictionary = read_location.value
		assert_false(checked_location.has("declaration"))


func _trace_profile(source: GFConfigPipelineTableSource) -> GFConfigPipelineProfile:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"access"
	profile.database_id = &"main"
	profile.output_path = _track_path("user://gf-output/gf_trace_db_%d.tres" % Time.get_ticks_usec())
	profile.access_output_path = _track_path("user://gf-output/gf_trace_accessor_%d.gd" % Time.get_ticks_usec())
	profile.access_class_name = "TraceItemsConfig"
	profile.access_options = { "include_typed_records": true }
	profile.sources = [source]
	return profile


func _trace_exported_getter(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	getter: String = "get_power"
) -> Dictionary:
	var exported: Dictionary = _call_pipeline(
		&"export_profile",
		[profile, options]
	)
	var success: bool = exported.success
	assert_true(
		success,
		str(exported.get("error", ""))
	)
	if not success:
		return {}
	var text: String = _read_text(profile.access_output_path)
	var offset: int = text.find("func %s(" % getter)
	assert_gte(offset, 0)
	return GFConfigPipeline.trace_access_line(
		profile,
		exported,
		text.left(offset).count("\n") + 1
	)


func test_pipeline_profile_exports_access_script() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_profile_access_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_profile_access_database_%d.tres" % Time.get_ticks_usec())
	var access_path: String = _track_path("user://gf-output/gf_config_pipeline_access_%d.gd" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"access"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.access_output_path = access_path
	profile.access_class_name = "ItemsConfigAccess"
	profile.access_options = { "include_typed_records": true, }
	profile.sources = [source]

	var export_result: Dictionary = _call_pipeline(
		&"export_profile",
		[profile]
	)
	var access_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "access_result")
	var access_source: String = _read_text(access_path)

	assert_true(
		GFVariantData.get_option_bool(export_result, "success"),
		"Profile 应能导出数据库并生成访问器。"
	)
	assert_true(
		GFVariantData.get_option_bool(access_result, "success"),
		"访问器生成结果应成功。"
	)
	assert_false(
		GFVariantData.get_option_bool(
			access_result,
			"skipped",
			true
		),
		"配置访问器输出路径后不应跳过生成。"
	)
	assert_eq(
		GFVariantData.get_option_string(access_result, "path"),
		access_path,
		"访问器结果应报告输出路径。"
	)
	assert_eq(
		GFVariantData.get_option_int(access_result, "schema_count"),
		1,
		"访问器结果应报告参与生成的 schema 数量。"
	)
	assert_true(
		access_source.contains("class_name ItemsConfigAccess"),
		"访问器源码应使用 Profile 配置的 class_name。"
	)
	assert_true(
		access_source.contains("static func get_items_typed_record(id: Variant, provider: Variant = null) -> ItemsRecord:"),
		"访问器源码应包含 typed record 方法。"
	)
	assert_true(
		access_source.contains("func get_power() -> float:"),
		"访问器源码应根据 schema 字段生成 typed getter。"
	)

	var constant_line: int = access_source.left(access_source.find("const ITEMS:")).count("\n") + 1
	var location: Dictionary = GFConfigAccessGenerator.trace_source_line(
		access_result,
		access_source,
		constant_line,
		profile.sources
	)
	var mapped: bool = location.ok
	var mapped_table: String = location.table
	var mapped_source: String = location.source_path
	assert_true(mapped)
	assert_eq(mapped_table, "items")
	assert_eq(mapped_source, csv_path)
	var field_line: int = access_source.left(access_source.find("func get_power(")).count("\n") + 1
	location = GFConfigAccessGenerator.trace_source_line(
		access_result,
		access_source,
		field_line,
		profile.sources
	)
	var mapped_field: String = location.field
	assert_eq(mapped_field, "power")
	var verified: Dictionary = GFConfigPipeline.trace_access_line(
		profile,
		export_result,
		field_line
	)
	var verified_ok: bool = verified.ok
	var verified_field: String = verified.field
	var declaration_column: int = verified.declaration.column
	assert_true(verified_ok)
	assert_eq(verified_field, "power")
	assert_eq(declaration_column, 3)
	var batch: Dictionary = GFConfigPipeline.trace_access_lines(
		profile,
		export_result,
		PackedInt32Array(
			[
				field_line,
				constant_line,
				1,
			]
		)
	)
	var batch_ok: bool = batch.ok
	var first_field: String = batch.locations[0].field
	var second_table: String = batch.locations[1].table
	var third_status: StringName = batch.locations[2].status
	assert_false(batch_ok)
	assert_eq(first_field, "power")
	assert_eq(second_table, "items")
	assert_eq(third_status, &"unmapped")
	for bytes: PackedByteArray in [
		access_source.to_utf8_buffer() + PackedByteArray([0, 65]),
		PackedByteArray(
			[
				239,
				187,
				191,
			]
		) + access_source.to_utf8_buffer(),
	]:
		var modified: FileAccess = FileAccess.open(access_path, FileAccess.WRITE)
		assert_true(modified.store_buffer(bytes))
		modified.close()
		var changed_status: StringName = GFConfigPipeline.trace_access_line(
			profile,
			export_result,
			field_line
		).status
		assert_eq(changed_status, &"stale")
	var _restored_access: String = _write_text(access_path, access_source)
	var changed: Dictionary = export_result.duplicate()
	changed.success = false
	var failed_export_ok: bool = GFConfigPipeline.trace_access_line(
		profile,
		changed,
		field_line
	).ok
	assert_false(failed_export_ok)
	var _modified: String = _write_text(csv_path, "id,name,power\n1,Potion,3.5\n")
	var source_status: StringName = GFConfigPipeline.trace_access_line(
		profile,
		export_result,
		field_line
	).status
	assert_eq(source_status, &"stale")
	var _restored: String = _write_text(csv_path, "id,name,power\n1,Potion,2.5\n")
	var _edited: String = _write_text(
		access_path,
		access_source.replace("power", "other")
	)
	var output_status: StringName = GFConfigPipeline.trace_access_line(
		profile,
		export_result,
		field_line
	).status
	assert_eq(output_status, &"stale")

	var compile_report: Dictionary = GF_TRANSIENT_GDSCRIPT_TEST_SUPPORT.compile_and_release(access_source.replace("class_name ItemsConfigAccess\n", ""))
	assert_eq(
		GFVariantData.get_option_int(compile_report, "compile_error"),
		OK,
		"Profile 生成的访问器源码应能编译。"
	)
	assert_eq(
		GFVariantData.get_option_array(compile_report, "cleanup_errors"),
		[],
		"Profile 动态编译测试必须释放生成脚本的内部类图。"
	)
	assert_eq(
		GFVariantData.get_option_string(compile_report, "configuration_error"),
		"",
		"Profile 动态编译测试必须使用匿名内建 GDScript 根。"
	)


func test_pipeline_access_generation_reports_complete_unicode_emission() -> void:
	var database: GFConfigDatabaseResource = GFConfigDatabaseResource.new()
	database.database_id = &"unicode_access"
	for table_name: StringName in [&"items", &"物品"]:
		var schema: GFConfigTableSchema = _make_item_schema()
		schema.table_name = table_name
		var table: GFConfigTableResource = GFConfigTableResource.new()
		table.table_name = table_name
		table.schema = schema
		table.records = [
			{
				&"id": 1,
				&"name": "Potion",
				&"power": 2.5,
			},
		]
		assert_true(
			database.register_table(table),
			"测试数据库应注册每张访问器表。"
		)
	var output_path: String = _track_path("user://gf_config_pipeline_unicode_access_%d.gd" % Time.get_ticks_usec())
	var result: Dictionary = _call_pipeline(
		&"generate_access",
		[
			database,
			output_path,
			"UnicodePipelineAccess",
			"null",
		]
	)
	var generated_source: String = _read_text(output_path)

	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		"Unicode-only 表名不得让 Pipeline 产生部分访问器。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "input_schema_count"),
		2,
		"Pipeline 应报告输入 schema 数量。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "emitted_schema_count"),
		2,
		"Pipeline 应报告实际发射数量。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "schema_count"),
		2,
		"兼容 schema_count 必须等于实际发射数量。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "skipped_schema_count"),
		0,
		"成功访问器不得静默 skip。"
	)
	assert_true(
		generated_source.contains("&\"物品\""),
		"生成访问器必须保留 Unicode 原始表名。"
	)


func test_pipeline_profile_and_source_duplicate_as_independent_resources() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = "res://data/items.csv"
	source.schema = _make_item_schema()
	source.parse_options = { "delimiter": "," }
	var source_copy: GFConfigPipelineTableSource = source.duplicate_source()
	source_copy.table_name = &"items_copy"
	source_copy.parse_options["delimiter"] = ";"
	source_copy.schema.table_name = &"items_copy"

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"dev"
	profile.sources = [source]
	profile.build_options = {
		"metadata": { "owner": "source" },
	}
	var profile_copy: GFConfigPipelineProfile = profile.duplicate_profile()
	profile_copy.profile_id = &"copy"
	profile_copy.build_options["metadata"]["owner"] = "copy"

	assert_eq(
		source.table_name,
		&"items",
		"duplicate_source 不应共享基础字段。"
	)
	assert_eq(
		GFVariantData.get_option_string(source.parse_options, "delimiter"),
		",",
		"duplicate_source 不应共享 parse_options。"
	)
	assert_eq(
		source.schema.table_name,
		&"items",
		"duplicate_source 不应共享 schema。"
	)
	assert_eq(
		profile.profile_id,
		&"dev",
		"duplicate_profile 不应共享基础字段。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(profile.build_options, "metadata"),
			"owner"
		),
		"source",
		"duplicate_profile 不应共享 build_options。"
	)


func test_source_and_profile_copy_reject_uncopyable_explicit_schema() -> void:
	var definition: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	for _index: int in range(70):
		var parent: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
		parent.kind = GFConfigTypeDefinition.Kind.ARRAY
		parent.element_type = definition
		definition = parent
	var column: GFConfigTableColumn = _make_column(&"payload", GFConfigTableColumn.ValueType.ARRAY)
	column.type_definition = definition
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.columns = [column]
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.schema = schema
	source.infer_schema = true
	var valid_source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	valid_source.table_name = &"valid"
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.sources = [valid_source, source]
	assert_null(
		source.duplicate_source(),
		"显式 Schema 复制失败不得返回可继续推断的来源。"
	)
	assert_null(
		profile.duplicate_profile(),
		"任一来源复制失败不得返回部分 Profile。"
	)
	assert_same(source.schema, schema)
	assert_same(
		profile.sources[0],
		valid_source
	)
	assert_same(
		profile.sources[1],
		source
	)
	assert_true(source.infer_schema, "失败不能通过修改作者原有推断开关来隐藏。")


func test_profile_copy_preserves_custom_resource_and_dictionary_isolation() -> void:
	var source: _CopyPayloadSource = _CopyPayloadSource.new()
	source.table_name = &"items"
	source.schema = _make_item_schema()
	source.metadata = {
		"nested": { "label": "source" },
	}
	source.extra_resource = _make_column(&"source_custom", GFConfigTableColumn.ValueType.STRING)
	source.set_meta("editor_label", "retained")
	var copied_source: GFConfigPipelineTableSource = source.duplicate_source()
	assert_true(copied_source is _CopyPayloadSource)
	if not (copied_source is _CopyPayloadSource):
		return
	var custom_source: _CopyPayloadSource = copied_source
	assert_not_same(custom_source.extra_resource, source.extra_resource)
	assert_eq(custom_source.extra_resource.field_name, &"source_custom")
	var retained_label: Variant = custom_source.get_meta("editor_label")
	var label_matches: bool = retained_label is String and retained_label == "retained"
	assert_true(label_matches)
	var profile: _CopyPayloadProfile = _CopyPayloadProfile.new()
	profile.sources = [source, null]
	profile.extra_resource = _make_column(&"custom", GFConfigTableColumn.ValueType.STRING)
	profile.extra_resource.metadata = {
		"nested": { "label": "custom" },
	}
	profile.extra_values = {
		"nested": { "label": "custom" },
	}
	profile.metadata = {
		"nested": { "label": "profile" },
	}
	var copied: GFConfigPipelineProfile = profile.duplicate_profile()
	assert_true(copied is _CopyPayloadProfile)
	if not (copied is _CopyPayloadProfile):
		return
	var custom_copy: _CopyPayloadProfile = copied
	assert_true(custom_copy.sources[0] is _CopyPayloadSource)
	if not (custom_copy.sources[0] is _CopyPayloadSource):
		return
	var profile_source: _CopyPayloadSource = custom_copy.sources[0]
	assert_not_same(profile_source.extra_resource, source.extra_resource)
	profile_source.extra_resource.field_name = &"changed"
	assert_eq(source.extra_resource.field_name, &"source_custom")
	assert_not_same(
		custom_copy.sources[0],
		source
	)
	assert_not_same(
		custom_copy.sources[0].schema,
		source.schema
	)
	assert_null(
		custom_copy.sources[1],
		"原有空来源槽位仍应保留供编辑器修复。"
	)
	assert_not_same(custom_copy.extra_resource, profile.extra_resource)
	custom_copy.sources[0].metadata["nested"]["label"] = "changed"
	custom_copy.extra_resource.metadata["nested"]["label"] = "changed"
	custom_copy.extra_values["nested"]["label"] = "changed"
	custom_copy.metadata["nested"]["label"] = "changed"
	var source_metadata_unchanged: bool = source.metadata["nested"]["label"] == "source"
	var custom_metadata_unchanged: bool = profile.extra_resource.metadata["nested"]["label"] == "custom"
	var custom_values_unchanged: bool = profile.extra_values["nested"]["label"] == "custom"
	var profile_metadata_unchanged: bool = profile.metadata["nested"]["label"] == "profile"
	assert_true(source_metadata_unchanged)
	assert_true(custom_metadata_unchanged)
	assert_true(custom_values_unchanged)
	assert_true(profile_metadata_unchanged)
	var inferred_copy: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new().duplicate_source()
	assert_not_null(inferred_copy)
	assert_null(inferred_copy.schema, "真正未声明 Schema 的来源仍允许显式推断。")
	assert_true(inferred_copy.infer_schema)


func test_pipeline_profile_uses_export_output_override() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_profile_override_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var default_output_path: String = _track_path("user://gf-output/gf_config_pipeline_profile_default_%d.tres" % Time.get_ticks_usec())
	var override_output_path: String = _track_path("user://gf-output/gf_config_pipeline_profile_override_%d.tres" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"override"
	profile.database_id = &"main"
	profile.output_path = default_output_path
	profile.sources = [source]

	var export_result: Dictionary = _call_pipeline(
		&"export_profile",
		[
			profile,
			{ "output_path": override_output_path },
		]
	)
	var default_path_exists: bool = FileAccess.file_exists(ProjectSettings.globalize_path(default_output_path))
	var loaded_override: GFConfigDatabaseResource = _load_database_resource(override_output_path)

	assert_true(
		GFVariantData.get_option_bool(export_result, "success"),
		"Profile 应允许本次导出覆盖输出路径。"
	)
	assert_eq(
		GFVariantData.get_option_string(export_result, "output_path"),
		override_output_path,
		"导出结果应报告覆盖后的输出路径。"
	)
	assert_false(default_path_exists, "覆盖输出路径时不应写入 Profile 默认路径。")
	assert_not_null(loaded_override, "覆盖输出路径应保存数据库资源。")


func test_pipeline_profile_build_options_do_not_include_runner_options() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.database_id = &"main"
	profile.build_options = {
		"metadata": { "owner": "profile" },
	}

	var build_options: Dictionary = profile.make_build_options(
		{
			"write_manifest": true,
			"manifest_path": "user://ignored.manifest.json",
			"manifest_options": { "indent": "" },
			"output_path": "user://ignored.tres",
			"database_id": &"override",
			"metadata": { "owner": "override" },
		}
	).options
	var metadata: Dictionary = GFVariantData.get_option_dictionary(build_options, "metadata")

	assert_eq(
		GFVariantData.get_option_string_name(build_options, "database_id"),
		&"override",
		"构建白名单选项仍应允许覆盖 database_id。"
	)
	assert_eq(
		GFVariantData.get_option_string(metadata, "owner"),
		"override",
		"构建白名单选项仍应允许覆盖 metadata。"
	)
	assert_false(
		build_options.has("write_manifest"),
		"runner 选项不应进入 build options。"
	)
	assert_false(
		build_options.has("manifest_path"),
		"manifest 输出路径不应进入 build options。"
	)
	assert_false(
		build_options.has("manifest_options"),
		"manifest 选项不应进入 build options。"
	)
	assert_false(
		build_options.has("output_path"),
		"保存输出路径不应进入 build options。"
	)


func test_pipeline_profile_reports_empty_sources() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"empty"

	var build_result: Dictionary = _call_pipeline(
		&"build_profile",
		[profile]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(build_result, "report")

	assert_false(
		GFVariantData.get_option_bool(build_result, "success"),
		"空来源 Profile 不应被当作成功构建。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"empty_pipeline_sources"
		),
		"空来源 Profile 应返回明确问题类型。"
	)


func test_pipeline_database_reports_empty_sources() -> void:
	var build_result: Dictionary = _call_pipeline(
		&"build_database",
		[
			[],
			{ "database_id": &"empty" },
		]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(build_result, "report")
	var database: GFConfigDatabaseResource = _get_database_from_result(build_result)

	assert_false(
		GFVariantData.get_option_bool(build_result, "success"),
		"空来源数据库不应被当作成功构建。"
	)
	assert_null(database, "失败结果只保留诊断，不交付可消费的数据库资源。")
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"empty_table_sources"
		),
		"空来源数据库应返回明确问题类型。"
	)


func test_pipeline_database_rejects_duplicate_table_sources() -> void:
	var first_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_dupe_a_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var second_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_dupe_b_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n2,Ether,3\n"
	)
	var first_source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	first_source.table_name = &"items"
	first_source.source_path = first_path
	first_source.schema = _make_item_schema()
	var second_source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	second_source.table_name = &"items"
	second_source.source_path = second_path
	second_source.schema = _make_item_schema()

	var build_result: Dictionary = _call_pipeline(
		&"build_database",
		[
			[first_source, second_source],
			{ "database_id": &"main" },
		]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(build_result, "report")
	var database: GFConfigDatabaseResource = _get_database_from_result(build_result)

	assert_false(
		GFVariantData.get_option_bool(build_result, "success"),
		"重复 table key 的来源不应静默覆盖前一个表。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"duplicate_table_source"
		),
		"报告应包含重复来源错误。"
	)
	assert_null(database, "重复来源失败不得交付部分数据库。")
	assert_true(
		build_result.get("ir") == null,
		"重复来源失败不得交付部分 IR。"
	)


func test_pipeline_save_database_rejects_gf_source_output_path_by_default() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("gf_source_output")
	var output_path: String = "res://addons/gf/tools/config_pipeline/should_not_write_config_pipeline_test.tres"

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[database, output_path]
	)

	assert_false(
		GFVariantData.get_option_bool(save_result, "success"),
		"默认不应允许导表输出写入 GF 框架源码目录。"
	)
	assert_eq(
		GFVariantData.get_option_int(save_result, "error_code"),
		ERR_INVALID_PARAMETER,
		"路径策略失败应报告参数错误。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"被路径策略拒绝的产物不应落盘。"
	)


func test_pipeline_save_database_rejects_canonicalized_gf_source_output_path() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("gf_source_output_canonical")
	var output_path: String = "res://addons/./gf/tools/config_pipeline/should_not_write_config_pipeline_test.tres"

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[database, output_path]
	)

	assert_false(
		GFVariantData.get_option_bool(save_result, "success"),
		"默认不应允许 canonicalize 后落入 GF 源码目录的输出路径。"
	)
	assert_eq(
		GFVariantData.get_option_int(save_result, "error_code"),
		ERR_INVALID_PARAMETER,
		"路径策略失败应报告参数错误。"
	)
	assert_false(
		FileAccess.file_exists("res://addons/gf/tools/config_pipeline/should_not_write_config_pipeline_test.tres"),
		"被路径策略拒绝的产物不应落盘。"
	)


func test_pipeline_public_writers_reject_bare_relative_output_uris() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("relative_output_uri")
	var save_resource_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			"build/config.tres",
			{ "dry_run": true },
		]
	)
	var save_json_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			"build/config.json",
			{ "dry_run": true },
		]
	)
	var access_result: Dictionary = _call_pipeline(
		&"generate_access",
		[
			database,
			"build/config_access.gd",
			"RelativeConfigAccess",
			"null",
			{ "dry_run": true },
		]
	)
	var manifest_result: Dictionary = (
		GFConfigPipelineArtifactManifest.new().save_manifest(
			"build/config.manifest.json",
			{},
			{ "dry_run": true }
		)
	)

	for result: Dictionary in [
		save_resource_result,
		save_json_result,
		access_result,
		manifest_result,
	]:
		assert_false(
			GFVariantData.get_option_bool(result, "success"),
			"所有公开 writer 都应拒绝裸相对输出路径。"
		)
		assert_eq(
			GFVariantData.get_option_int(result, "error_code"),
			ERR_INVALID_PARAMETER,
			"URI 域失败应统一报告参数错误。"
		)
		assert_false(
			GFVariantData.get_option_bool(result, "written"),
			"URI 域失败不得产生物理写入。"
		)
		assert_true(
			GFVariantData.get_option_string(result, "error").contains("res:// 或 user://"),
			"URI 域错误应给出可执行迁移提示。"
		)


func test_pipeline_output_results_use_the_canonical_target_identity() -> void:
	var suffix: int = Time.get_ticks_usec()
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("canonical_output_identity")
	var raw_path: String = "  user:\\\\gf_config_pipeline_identity_%d/./config.json  " % suffix
	var expected_path: String = _track_path("user://gf_config_pipeline_identity_%d/config.json" % suffix)

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			raw_path,
			{ "dry_run": true },
		]
	)
	var artifact_report: Dictionary = GFVariantData.get_option_dictionary(save_result, "artifact_report")

	assert_true(
		GFVariantData.get_option_bool(save_result, "success"),
		"可规范化的 user URI 应继续支持。"
	)
	assert_eq(
		GFVariantData.get_option_string(save_result, "path"),
		expected_path,
		"外层结果必须报告实际使用的 canonical target。"
	)
	assert_eq(
		GFVariantData.get_option_string(artifact_report, "path"),
		expected_path,
		"artifact report 必须与外层结果共享同一 target identity。"
	)


func test_pipeline_parent_output_path_opt_in_stays_inside_resource_uri_domain() -> void:
	var suffix: int = Time.get_ticks_usec()
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("parent_output_uri")
	var raw_path: String = "user://gf_config_pipeline_parent_%d/nested/../config.json" % suffix
	var expected_path: String = _track_path("user://gf_config_pipeline_parent_%d/config.json" % suffix)

	var rejected_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			raw_path,
			{ "dry_run": true },
		]
	)
	var accepted_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			raw_path,
			{ "allow_parent_output_path": true, "dry_run": true, },
		]
	)
	var artifact_report: Dictionary = GFVariantData.get_option_dictionary(accepted_result, "artifact_report")
	var root_target_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			"user://folder/..",
			{
				"allow_parent_output_path": true,
				"dry_run": true,
				"output_format": &"resource",
			},
		]
	)
	var root_uri_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			"user://",
			{ "dry_run": true, "output_format": &"resource", },
		]
	)

	assert_false(
		GFVariantData.get_option_bool(rejected_result, "success"),
		"parent segment 默认仍应拒绝。"
	)
	assert_true(
		GFVariantData.get_option_bool(accepted_result, "success"),
		"显式 opt-in 应只允许 resource URI 内的规范化。"
	)
	assert_eq(
		GFVariantData.get_option_string(accepted_result, "path"),
		expected_path,
		"opt-in 结果必须返回规范化后的 resource URI。"
	)
	assert_eq(
		GFVariantData.get_option_string(artifact_report, "path"),
		expected_path,
		"下层 writer 必须使用同一规范化 target。"
	)
	assert_false(
		GFVariantData.get_option_bool(root_target_result, "success"),
		"parent opt-in 不能把文件 target 规范化为 URI 根。"
	)
	assert_false(
		GFVariantData.get_option_bool(root_uri_result, "success"),
		"resource URI 根本身不能作为文件 target。"
	)


func test_pipeline_manifest_absolute_output_bypass_no_longer_changes_uri_domain() -> void:
	var manifest_result: Dictionary = (
		GFConfigPipelineArtifactManifest.new().save_manifest(
			"C:/outside/config.manifest.json",
			{},
			{ "allow_absolute_output_path": true, "dry_run": true, }
		)
	)

	assert_false(
		GFVariantData.get_option_bool(manifest_result, "success"),
		"旧 absolute bypass 不得授权 host filesystem 输出。"
	)
	assert_eq(
		GFVariantData.get_option_int(manifest_result, "error_code"),
		ERR_INVALID_PARAMETER,
		"absolute URI 域失败应报告参数错误。"
	)
	assert_true(
		GFVariantData.get_option_string(manifest_result, "error").contains("res:// 或 user://"),
		"错误应指向受支持的 URI 域。"
	)
	assert_false(
		GFVariantData.get_option_bool(manifest_result, "written"),
		"被拒绝的绝对路径不得写入。"
	)


func test_pipeline_output_uri_policy_rejects_malformed_and_host_paths() -> void:
	var invalid_paths: PackedStringArray = PackedStringArray(
		[
			"C:/outside/config.json",
			"C:\\outside\\config.json",
			"//server/share/config.json",
			"/tmp/config.json",
			"file://config.json",
			"uid://abc",
			"http://example.com/config.json",
			"res:/config.json",
			"RES://config.json",
			"res://folder://config.json",
			"res:////config.json",
			"user://folder/",
		]
	)

	for invalid_path: String in invalid_paths:
		var result: Dictionary = GF_CONFIG_OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
			invalid_path,
			{},
			"测试产物"
		)
		assert_false(
			GFVariantData.get_option_bool(result, "success"),
			"非法输出 URI 必须拒绝：%s" % invalid_path
		)
		assert_eq(
			GFVariantData.get_option_int(result, "error_code"),
			ERR_INVALID_PARAMETER,
			"非法输出 URI 应报告参数错误：%s" % invalid_path
		)

	var root_escape_result: Dictionary = GF_CONFIG_OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		"user://../config.json",
		{ "allow_parent_output_path": true },
		"测试产物"
	)
	assert_false(
		GFVariantData.get_option_bool(root_escape_result, "success"),
		"parent opt-in 也不得越过 resource URI 根。"
	)


func test_pipeline_gf_source_protection_uses_an_exact_path_boundary() -> void:
	var protected_result: Dictionary = GF_CONFIG_OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		"res://addons/gf/generated/config.json",
		{},
		"测试产物"
	)
	var sibling_results: Array[Dictionary] = [
		GF_CONFIG_OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
			"res://addons/gf2/generated/config.json",
			{},
			"测试产物"
		),
		GF_CONFIG_OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
			"res://addons/gf_tools/generated/config.json",
			{},
			"测试产物"
		),
	]
	var absolute_with_source_bypass: Dictionary = GF_CONFIG_OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		"C:/outside/config.json",
		{ "allow_gf_source_output": true },
		"测试产物"
	)

	assert_false(
		GFVariantData.get_option_bool(protected_result, "success"),
		"默认应保护精确 GF 源码根。"
	)
	for sibling_result: Dictionary in sibling_results:
		assert_true(
			GFVariantData.get_option_bool(sibling_result, "success"),
			"相邻目录名不得被误判为 GF 源码根。"
		)
	assert_false(
		GFVariantData.get_option_bool(absolute_with_source_bypass, "success"),
		"GF 源码 bypass 不得扩大 URI 域。"
	)


func test_pipeline_export_profile_preflights_access_before_writing_database() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_atomic_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_atomic_database_%d.tres" % Time.get_ticks_usec())
	var access_path: String = _write_text(
		"user://gf-output/gf_config_pipeline_atomic_access_%d.gd" % Time.get_ticks_usec(),
		"# existing\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"atomic"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.access_output_path = access_path
	profile.access_class_name = "AtomicConfigAccess"
	profile.access_options = { "overwrite_existing": false, }
	profile.sources = [source]

	var export_result: Dictionary = _call_pipeline(
		&"export_profile",
		[profile]
	)
	var save_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "save_result")
	var access_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "access_result")

	assert_push_warning("[GFGeneratedArtifactReport][generated_artifact_report.output_exists] Artifact operation for GFConfigAccessGenerator reported the following.\nThe target file already exists and was skipped: %s." % access_path)
	assert_false(
		GFVariantData.get_option_bool(export_result, "success"),
		"访问器预检失败应让 Profile 导出整体失败。"
	)
	assert_true(
		GFVariantData.get_option_bool(save_result, "dry_run"),
		"导出失败时 save_result 应保留预检结果而非实际写入结果。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"访问器预检失败时数据库不应提前写入。"
	)
	assert_false(
		GFVariantData.get_option_bool(access_result, "success"),
		"access_result 应报告预检失败。"
	)
	assert_eq(
		_read_text(access_path),
		"# existing\n",
		"访问器预检失败不应改写已有文件。"
	)


func test_pipeline_runner_exports_profile_from_resource_path() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_runner_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_runner_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_runner_database_%d.tres" % Time.get_ticks_usec())
	var access_path: String = _track_path("user://gf-output/gf_config_pipeline_runner_access_%d.gd" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"runner"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.access_output_path = access_path
	profile.sources = [source]
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK,
		"测试 Profile 应能保存为 .tres。"
	)

	var run_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path]
	)
	var database: GFConfigDatabaseResource = _get_database_from_result(run_result)
	var loaded: GFConfigDatabaseResource = _load_database_resource(output_path)
	var access_result: Dictionary = GFVariantData.get_option_dictionary(run_result, "access_result")

	assert_true(
		GFVariantData.get_option_bool(run_result, "success"),
		"Runner 应能从 Profile 路径导出数据库资源。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(run_result, "operation"),
		&"export",
		"Runner 应报告执行操作。"
	)
	assert_eq(
		GFVariantData.get_option_string(run_result, "profile_path"),
		profile_path,
		"Runner 应保留 Profile 路径。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(run_result, "profile_id"),
		&"runner",
		"Runner 应报告 Profile ID。"
	)
	assert_not_null(database, "Runner 应返回导出的数据库资源。")
	assert_not_null(loaded, "Runner 应保存数据库资源到 Profile output_path。")
	assert_true(
		GFVariantData.get_option_bool(access_result, "success"),
		"Runner 应透传访问器生成结果。"
	)
	assert_true(
		FileAccess.file_exists(ProjectSettings.globalize_path(access_path)),
		"Runner 应按 Profile 生成访问器脚本。"
	)


func test_pipeline_runner_writes_manifest_for_export() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_manifest_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_manifest_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_database_%d.json" % Time.get_ticks_usec())
	var manifest_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_database_%d.manifest.json" % Time.get_ticks_usec())
	_save_runner_profile(
		&"manifest",
		csv_path,
		profile_path,
		output_path
	)

	var run_result: Dictionary = _call_runner(
		&"export_profile_path",
		[
			profile_path,
			{ "write_manifest": true, "manifest_path": manifest_path, },
		]
	)
	var manifest_result: Dictionary = GFVariantData.get_option_dictionary(run_result, "manifest_result")
	var manifest_data: Dictionary = _load_json_dictionary(manifest_path)

	assert_true(
		GFVariantData.get_option_bool(run_result, "success"),
		"首次导出应成功写入产物。"
	)
	assert_true(
		FileAccess.file_exists(output_path),
		"首次导出应写入数据库 JSON。"
	)
	assert_true(
		FileAccess.file_exists(manifest_path),
		"首次导出应写入 manifest。"
	)
	assert_true(
		GFVariantData.get_option_bool(manifest_result, "success"),
		"manifest 保存结果应成功。"
	)
	assert_eq(
		GFVariantData.get_option_string(manifest_data, "format"),
		GFConfigPipelineArtifactManifest.FORMAT,
		"manifest 应包含稳定格式标识。"
	)
	assert_false(
		GFVariantData.get_option_string(manifest_data, "input_digest").is_empty(),
		"manifest 应记录输入摘要。"
	)
	assert_false(
		GFVariantData.get_option_string(manifest_data, "compiler_digest").is_empty(),
		"manifest 应记录编译器摘要。"
	)
	var compiler_fingerprint: Dictionary = GFVariantData.get_option_dictionary(manifest_data, "compiler_fingerprint")
	assert_gt(
		GFVariantData.get_option_int(compiler_fingerprint, "contract_version"),
		0,
		"编译器指纹应声明正数契约版本。"
	)
	assert_false(
		GFVariantData.get_option_array(compiler_fingerprint, "stage_entries").is_empty(),
		"编译器指纹应记录实际阶段实现。"
	)


func test_pipeline_runner_rejects_manifest_path_inside_gf_source_by_default() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_manifest_reject_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_manifest_reject_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_reject_database_%d.json" % Time.get_ticks_usec())
	var manifest_path: String = ("res://addons/./gf/tools/config_pipeline/should_not_write_config_pipeline_test.manifest.json")
	_save_runner_profile(
		&"manifest_reject",
		csv_path,
		profile_path,
		output_path
	)

	var run_result: Dictionary = _call_runner(
		&"export_profile_path",
		[
			profile_path,
			{ "write_manifest": true, "manifest_path": manifest_path, },
		]
	)
	var manifest_result: Dictionary = GFVariantData.get_option_dictionary(run_result, "manifest_result")

	assert_false(
		GFVariantData.get_option_bool(run_result, "success"),
		"manifest 路径写入 GF 源码目录时导出应失败。"
	)
	assert_false(
		GFVariantData.get_option_bool(manifest_result, "success"),
		"manifest 保存结果应报告失败。"
	)
	assert_eq(
		GFVariantData.get_option_int(manifest_result, "error_code"),
		ERR_INVALID_PARAMETER,
		"manifest 路径策略失败应报告参数错误。"
	)
	assert_false(
		FileAccess.file_exists("res://addons/gf/tools/config_pipeline/should_not_write_config_pipeline_test.manifest.json"),
		"被路径策略拒绝的 manifest 不应落盘。"
	)


func test_pipeline_runner_replaces_invalid_manifest_inside_generated_root() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_manifest_owner_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_manifest_owner_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_owner_database_%d.json" % Time.get_ticks_usec())
	var manifest_path: String = _write_text(
		"user://gf-output/gf_config_pipeline_manifest_owner_%d.manifest.json" % Time.get_ticks_usec(),
		"truncated"
	)
	_save_runner_profile(
		&"manifest_owner",
		csv_path,
		profile_path,
		output_path
	)

	var run_result: Dictionary = _call_runner(
		&"export_profile_path",
		[
			profile_path,
			{ "write_manifest": true, "manifest_path": manifest_path, },
		]
	)
	var manifest_result: Dictionary = GFVariantData.get_option_dictionary(run_result, "manifest_result")

	assert_true(GFVariantData.get_option_bool(run_result, "success"))
	assert_eq(
		GFVariantData.get_option_int(manifest_result, "error_code"),
		OK
	)
	assert_true(FileAccess.file_exists(output_path))
	assert_true(JSON.parse_string(_read_text(manifest_path)) is Dictionary)


func test_pipeline_runner_preflights_the_manifest_parent_and_rolls_back_late_obstruction() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_manifest_tx_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_manifest_tx_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_tx_database_%d.json" % Time.get_ticks_usec())
	var access_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_tx_access_%d.gd" % Time.get_ticks_usec())
	var access_uid_path: String = _track_path("%s.uid" % access_path)
	var blocking_parent: String = _write_text(
		"user://gf-output/gf_config_pipeline_manifest_tx_parent_%d" % Time.get_ticks_usec(),
		"not a directory"
	)
	var manifest_path: String = blocking_parent.path_join("artifact.manifest.json")
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"manifest_transaction"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.access_output_path = access_path
	profile.access_class_name = "ManifestTransactionAccess"
	profile.sources = [source]
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK,
		"测试 Profile 应能保存为 .tres。"
	)

	# 已存在的非目录父级在准入时就能识别，预检和正式导出都不能进入写入阶段。
	for preview: bool in [true, false]:
		var blocked: Dictionary = _call_runner(
			&"export_profile_path",
			[
				profile_path,
				{
					"write_manifest": true,
					"manifest_path": manifest_path,
					"dry_run": preview,
				},
			]
		)
		assert_false(GFVariantData.get_option_bool(blocked, "success"))
		assert_string_contains(
			GFDiagnosticMessage.raw_text(GFDiagnosticMessage.get_field(blocked, "error")),
			"export_destination_conflict"
		)
		assert_false(FileAccess.file_exists(output_path))
		assert_false(FileAccess.file_exists(access_path))
		assert_eq(
			_read_text(blocking_parent),
			"not a directory"
		)

	# 模拟事务期间才发生的路径变化，确认已落地的两个文件均会回滚。
	_ObstructManifestPipeline.Observer.saw_both_outputs = false
	var pipeline: _ObstructManifestPipeline = _ObstructManifestPipeline.new()
	pipeline.database_file = output_path
	pipeline.parent_file = _track_path(blocking_parent + "_late")
	manifest_path = pipeline.parent_file.path_join("artifact.manifest.json")
	var run_result: Dictionary = pipeline.export_profile(
		profile,
		{ "write_manifest": true, "manifest_path": manifest_path }
	)
	assert_true(_ObstructManifestPipeline.Observer.saw_both_outputs)
	var manifest_result: Dictionary = GFVariantData.get_option_dictionary(run_result, "manifest_result")

	assert_push_error("[GFGeneratedArtifactReport][generated_artifact_report.temporary_file_open_failed] Artifact operation for GFConfigPipelineArtifactManifest reported the following.\nCould not write the text artifact temporary file")
	assert_false(
		GFVariantData.get_option_bool(run_result, "success"),
		"manifest commit 失败必须让同一 operation transaction 整体失败。"
	)
	assert_false(
		GFVariantData.get_option_bool(manifest_result, "success"),
		"manifest_result 应保留最终写入失败。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"manifest commit 失败后必须回滚新数据库。"
	)
	assert_false(
		FileAccess.file_exists(access_path),
		"manifest commit 失败后必须回滚新访问器。"
	)
	assert_false(
		FileAccess.file_exists(access_uid_path),
		"批量事务中的 constituent 不得提前 scan 并留下未纳入回滚的 .gd.uid。"
	)
	assert_false(
		FileAccess.file_exists(manifest_path),
		"失败事务不得留下 manifest 半成品。"
	)


func test_pipeline_runner_fails_freshness_before_hashing_over_budget_source() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_freshness_budget_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_freshness_budget_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_freshness_budget_database_%d.json" % Time.get_ticks_usec())
	var manifest_path: String = _track_path("user://gf-output/gf_config_pipeline_freshness_budget_%d.manifest.json" % Time.get_ticks_usec())
	_save_runner_profile(
		&"freshness_budget",
		csv_path,
		profile_path,
		output_path
	)

	var run_result: Dictionary = _call_runner(
		&"export_profile_path",
		[
			profile_path,
			{
				"write_manifest": true,
				"manifest_path": manifest_path,
				"max_freshness_file_bytes": 8,
			},
		]
	)
	assert_false(
		GFVariantData.get_option_bool(run_result, "success"),
		"freshness 单文件预算超限必须直接失败。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"freshness 预算失败不得继续导出数据库。"
	)
	assert_false(
		FileAccess.file_exists(manifest_path),
		"freshness 预算失败不得写入 manifest。"
	)


func test_pipeline_runner_preserves_validation_warnings_on_fresh_export() -> void:
	var stamp: int = Time.get_ticks_usec()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = _write_text(
		"user://gf-author/gf_warning_items_%d.csv" % stamp,
		"id,name\n1,Potion\n"
	)
	source.infer_schema = false
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"warnings"
	profile.output_path = _track_path("user://gf-output/gf_warning_database_%d.json" % stamp)
	profile.sources = [source]
	var profile_path: String = _track_path("user://gf_warning_profile_%d.tres" % stamp)
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK
	)
	var options: Dictionary = {
		"write_manifest": true,
		"manifest_path": _track_path("user://gf-output/gf_warning_manifest_%d.json" % stamp),
		"validate_database": false,
	}
	var first: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	var second: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	var first_report: Dictionary = GFVariantData.get_option_dictionary(first, "report")
	var second_report: Dictionary = GFVariantData.get_option_dictionary(second, "report")
	assert_true(
		GFVariantData.get_option_bool(first, "success"),
		str(first)
	)
	assert_gt(
		GFVariantData.get_option_int(first_report, "warning_count"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(second_report, "warning_count"),
		GFVariantData.get_option_int(first_report, "warning_count")
	)
	assert_eq(
		GFVariantData.get_option_array(second_report, "issues"),
		GFVariantData.get_option_array(first_report, "issues")
	)
	var manifest_path: String = GFVariantData.get_option_string(options, "manifest_path")
	var manifest: Dictionary = _load_json_dictionary(manifest_path)
	var summary: Dictionary = GFVariantData.get_option_dictionary(manifest, "run_summary")
	var stored_report: Dictionary = GFVariantData.get_option_dictionary(summary, "report")
	stored_report["warning_count"] = 0
	stored_report["issue_count"] = 0
	summary["report"] = stored_report
	manifest["run_summary"] = summary
	var _tampered_path: String = _write_text(
		manifest_path,
		JSON.stringify(
			manifest,
			"\t",
			true
		)
	)
	var tampered_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	assert_true(GFVariantData.get_option_bool(tampered_result, "success"))
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.get_option_dictionary(tampered_result, "report"),
			"warning_count"
		),
		GFVariantData.get_option_int(first_report, "warning_count"),
		"摘要损坏时应重新验证，恢复原有诊断。"
	)
	var repaired: Dictionary = GFVariantData.get_option_dictionary(
		_load_json_dictionary(manifest_path),
		"run_summary"
	)
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.get_option_dictionary(repaired, "report"),
			"warning_count"
		),
		GFVariantData.get_option_int(first_report, "warning_count")
	)


func test_pipeline_runner_validates_output_uri_before_skip() -> void:
	var suffix: int = Time.get_ticks_usec()
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_relative_skip_items_%d.csv" % suffix,
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_relative_skip_profile_%d.tres" % suffix)
	var manifest_path: String = _track_path("user://gf-output/gf_config_pipeline_relative_skip_%d.manifest.json" % suffix)
	var relative_output_path: String = "gf_config_pipeline_relative_skip_%d.json" % suffix
	var output_path: String = _track_path("user://gf-output/%s" % relative_output_path)
	var options: Dictionary = { "write_manifest": true, "manifest_path": manifest_path, }
	_save_runner_profile(
		&"relative_skip",
		csv_path,
		profile_path,
		output_path
	)
	var published: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	assert_true(
		GFVariantData.get_option_bool(published, "success"),
		str(published)
	)
	var previous_manifest: String = FileAccess.get_sha256(manifest_path)
	var previous_database: String = FileAccess.get_sha256(output_path)
	assert_false(previous_manifest.is_empty())
	assert_false(previous_database.is_empty())

	# 旧清单与同名文件都存在时，改成相对路径仍须在复用或写入前拒绝。
	var legacy_output_path: String = _write_text(
		"res://%s" % relative_output_path,
		"{}\n"
	)

	_save_runner_profile(
		&"relative_skip",
		csv_path,
		profile_path,
		relative_output_path
	)
	var loaded_resource: Resource = ResourceLoader.load(
		profile_path,
		"Resource",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	assert_true(
		loaded_resource is GFConfigPipelineProfile,
		"测试应能加载相对输出路径 Profile。"
	)
	if not (loaded_resource is GFConfigPipelineProfile):
		return
	var profile: GFConfigPipelineProfile = loaded_resource
	var manifest_helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var rejected: Dictionary = manifest_helper.make_manifest(
		profile_path,
		profile,
		options
	)
	var scan: Dictionary = GFVariantData.get_option_dictionary(rejected, "scan_report")
	assert_false(
		GFVariantData.get_option_bool(
			scan,
			"success",
			true
		)
	)
	assert_true(GFVariantData.get_option_array(rejected, "output_entries").is_empty())
	var rejected_save: Dictionary = manifest_helper.save_manifest(manifest_path, rejected)
	assert_false(
		GFVariantData.get_option_bool(
			rejected_save,
			"success",
			true
		)
	)
	assert_eq(
		FileAccess.get_sha256(manifest_path),
		previous_manifest
	)

	var run_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)

	assert_false(
		GFVariantData.get_option_bool(run_result, "success"),
		"Runner 必须在 freshness skip 前拒绝非法输出 URI。"
	)
	assert_eq(
		GFVariantData.get_option_int(run_result, "error_code"),
		ERR_INVALID_PARAMETER,
		"Runner URI 失败应报告参数错误。"
	)
	assert_true(
		GFVariantData.get_option_string(run_result, "error").contains("res:// 或 user://"),
		"Runner 应返回 URI 迁移提示。"
	)
	assert_eq(
		FileAccess.get_sha256(manifest_path),
		previous_manifest
	)
	assert_eq(
		FileAccess.get_sha256(output_path),
		previous_database
	)
	assert_eq(
		FileAccess.get_file_as_string(legacy_output_path),
		"{}\n"
	)


func test_pipeline_runner_rebuilds_when_source_changes() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_manifest_changed_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_manifest_changed_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_changed_database_%d.json" % Time.get_ticks_usec())
	var manifest_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_changed_database_%d.manifest.json" % Time.get_ticks_usec())
	_save_runner_profile(
		&"manifest_changed",
		csv_path,
		profile_path,
		output_path
	)
	var options: Dictionary = { "write_manifest": true, "manifest_path": manifest_path, }
	var first_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	var changed_csv_path: String = _write_text(csv_path, "id,name,power\n1,Potion,4.0\n")

	var second_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)

	assert_eq(
		changed_csv_path,
		csv_path,
		"测试应覆盖同一个来源文件。"
	)
	assert_true(
		GFVariantData.get_option_bool(first_result, "success"),
		"首次导出应成功建立 manifest。"
	)
	assert_true(
		GFVariantData.get_option_bool(second_result, "success"),
		"来源变化后应重新导出成功。"
	)


func test_pipeline_runner_rebuilds_when_explicit_schema_changes() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_manifest_schema_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_manifest_schema_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_schema_database_%d.json" % Time.get_ticks_usec())
	var manifest_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_schema_database_%d.manifest.json" % Time.get_ticks_usec())
	_save_runner_profile(
		&"manifest_schema",
		csv_path,
		profile_path,
		output_path
	)
	var options: Dictionary = { "write_manifest": true, "manifest_path": manifest_path, }
	var first_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	var loaded_resource: Resource = ResourceLoader.load(
		profile_path,
		"Resource",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	assert_true(
		loaded_resource is GFConfigPipelineProfile,
		"测试应能重新加载 Profile。"
	)
	if not (loaded_resource is GFConfigPipelineProfile):
		return
	var profile: GFConfigPipelineProfile = loaded_resource
	assert_false(
		profile.sources.is_empty(),
		"测试 Profile 应包含来源。"
	)
	if profile.sources.is_empty():
		return
	var source: GFConfigPipelineTableSource = profile.sources[0]
	assert_not_null(source.schema, "测试来源应包含显式 schema。")
	if source.schema == null:
		return
	var power_column: GFConfigTableColumn = source.schema.get_column(&"power")
	assert_not_null(power_column, "测试 schema 应包含 power 字段。")
	if power_column == null:
		return
	power_column.value_type = GFConfigTableColumn.ValueType.STRING
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK,
		"修改后的测试 Profile 应能保存。"
	)

	var second_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	var database_json: Dictionary = _load_json_dictionary(output_path)
	var tables: Array = GFVariantData.get_option_array(database_json, "tables")
	var first_table: Dictionary = GFVariantData.as_dictionary(tables[0]) if not tables.is_empty() else {}
	var records: Array = GFVariantData.get_option_array(first_table, "records")
	var first_record: Dictionary = GFVariantData.as_dictionary(records[0]) if not records.is_empty() else {}
	var power_value: Variant = GFVariantData.get_option_value(first_record, "power")

	assert_true(
		GFVariantData.get_option_bool(first_result, "success"),
		"测试前置导出应成功。"
	)
	assert_true(
		GFVariantData.get_option_bool(second_result, "success"),
		"显式 schema 变化后应重新导出成功。"
	)
	assert_true(
		power_value is String,
		"重新导出的记录应使用变化后的 schema 字段类型。"
	)


func test_pipeline_runner_rebuilds_when_validator_implementation_changes() -> void:
	var suffix: int = Time.get_ticks_usec()
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_manifest_validator_items_%d.csv" % suffix,
		"id,name,power\n1,Potion,2.5\n"
	)
	var validator_path: String = _write_text(
		"user://gf_config_pipeline_manifest_validator_%d.gd" % suffix,
		"@tool\n\nextends GFConfigValidationRule\n\nfunc _validate_value(_value: Variant, _context: Dictionary, _report: Dictionary) -> void:\n\tpass\n"
	)
	var validator_script: GDScript = ResourceLoader.load(
		validator_path,
		"Script",
		ResourceLoader.CACHE_MODE_IGNORE
	) as GDScript
	assert_not_null(validator_script, "测试校验器脚本应能加载。")
	if validator_script == null:
		return
	var validator_value: Variant = validator_script.new()
	assert_true(
		validator_value is GFConfigValidationRule,
		"测试脚本应实例化为校验规则。"
	)
	if not (validator_value is GFConfigValidationRule):
		return
	var validator: GFConfigValidationRule = validator_value
	var schema: GFConfigTableSchema = _make_item_schema()
	var power_column: GFConfigTableColumn = schema.get_column(&"power")
	assert_not_null(power_column, "测试 schema 应包含 power 字段。")
	if power_column == null:
		return
	power_column.validation_rules = [validator]

	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = schema
	var profile_path: String = _track_path("user://gf_config_pipeline_manifest_validator_profile_%d.tres" % suffix)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_validator_database_%d.json" % suffix)
	var manifest_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_validator_database_%d.manifest.json" % suffix)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"manifest_validator"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.sources = [source]
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK,
		"带自定义校验器的测试 Profile 应能保存。"
	)
	var options: Dictionary = { "write_manifest": true, "manifest_path": manifest_path, }
	var first_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	var first_manifest: Dictionary = GFVariantData.get_option_dictionary(first_result, "manifest")
	var first_profile_entries: Array = GFVariantData.get_option_array(first_manifest, "profile_entries")
	assert_true(
		_has_digest_entry_path(first_profile_entries, validator_path),
		"Profile 依赖摘要应覆盖校验器实现脚本。"
	)
	var changed_validator_path: String = _write_text(validator_path, "@tool\n\nextends GFConfigValidationRule\n\nfunc _validate_value(_value: Variant, _context: Dictionary, _report: Dictionary) -> void:\n\tpass\n\n# implementation revision\n")

	var second_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)

	assert_eq(
		changed_validator_path,
		validator_path,
		"测试应覆盖同一个校验器实现文件。"
	)
	assert_true(
		GFVariantData.get_option_bool(first_result, "success"),
		"测试前置导出应成功。"
	)
	assert_true(
		GFVariantData.get_option_bool(second_result, "success"),
		"校验器实现变化后应重新导出成功。"
	)


func test_pipeline_runner_reports_missing_profile_path() -> void:
	var run_result: Dictionary = _call_runner(
		&"export_profile_path",
		[""]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(run_result, "report")

	assert_false(
		GFVariantData.get_option_bool(run_result, "success"),
		"空 Profile 路径不应导出成功。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(run_result, "operation"),
		&"export",
		"Runner 失败结果也应保留目标操作。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"missing_profile_path"
		),
		"空 Profile 路径应返回明确问题类型。"
	)


func test_pipeline_runner_rejects_plain_filesystem_profile_path() -> void:
	var resource_path: String = _write_text(
		"user://gf_config_pipeline_plain_profile_path_%d.tres" % Time.get_ticks_usec(),
		""
	)
	var plain_path: String = ProjectSettings.globalize_path(resource_path)

	var run_result: Dictionary = _call_runner(
		&"build_profile_path",
		[plain_path]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(run_result, "report")

	assert_false(
		GFVariantData.get_option_bool(run_result, "success"),
		"Runner 不应接受普通文件系统 Profile 路径。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"invalid_profile_path"
		),
		"普通文件系统路径应返回明确问题类型。"
	)


func test_pipeline_runner_rejects_non_profile_resource() -> void:
	var profile_path: String = _track_path("user://gf_config_pipeline_runner_plain_%d.tres" % Time.get_ticks_usec())
	assert_eq(
		ResourceSaver.save(
			Resource.new(),
			profile_path
		),
		OK,
		"测试 Resource 应能保存为 .tres。"
	)

	var run_result: Dictionary = _call_runner(
		&"build_profile_path",
		[profile_path]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(run_result, "report")

	assert_false(
		GFVariantData.get_option_bool(run_result, "success"),
		"普通 Resource 不应被当作导表 Profile。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(run_result, "operation"),
		&"build",
		"Runner 应保留目标构建操作。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"invalid_pipeline_profile_resource"
		),
		"无 sources 字段的 Resource 应返回明确问题类型。"
	)


func test_pipeline_command_exports_profile_dry_run_as_json_report() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_command_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_command_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_command_database_%d.tres" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"command"
	profile.database_id = &"main"
	profile.output_path = "user://gf-output/unused_profile_output.tres"
	profile.sources = [source]
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK,
		"测试 Profile 应能保存为 .tres。"
	)

	var command_result: Dictionary = _call_command(
		PackedStringArray(
			[
				"--profile",
				profile_path,
				"--operation",
				"export",
				"--output",
				output_path,
				"--dry-run",
				"--json",
				"--compact",
			]
		)
	)
	var runner_result: Dictionary = GFVariantData.get_option_dictionary(command_result, "runner_result")
	var save_result: Dictionary = GFVariantData.get_option_dictionary(runner_result, "save_result")
	var command: GF_CONFIG_PIPELINE_COMMAND_SCRIPT = GF_CONFIG_PIPELINE_COMMAND_SCRIPT.new()
	var output_text: String = command.make_output_text(command_result, false)
	var parsed_output: Variant = JSON.parse_string(output_text)

	assert_true(
		GFVariantData.get_option_bool(command_result, "success"),
		"Command 应能调用 Runner 导出 Profile。"
	)
	assert_eq(
		GFVariantData.get_option_int(command_result, "exit_code"),
		0,
		"成功命令应返回 0 exit_code。"
	)
	assert_true(
		GFVariantData.get_option_bool(command_result, "dry_run"),
		"命令报告应保留 dry_run 标记。"
	)
	assert_true(
		GFVariantData.get_option_bool(save_result, "dry_run"),
		"dry-run 应传递给 Profile 导出。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"命令 dry-run 不应写入数据库资源。"
	)
	assert_true(
		parsed_output is Dictionary,
		"JSON report 输出必须可解析为 Dictionary。"
	)


func test_pipeline_command_reports_missing_profile_argument() -> void:
	var command_result: Dictionary = _call_command(
		PackedStringArray(
			[
				"--operation",
				"export",
				"--json",
			]
		)
	)
	var command: GF_CONFIG_PIPELINE_COMMAND_SCRIPT = GF_CONFIG_PIPELINE_COMMAND_SCRIPT.new()
	var output_text: String = command.make_output_text(command_result, false)
	var parsed_output: Variant = JSON.parse_string(output_text)

	assert_false(
		GFVariantData.get_option_bool(command_result, "success"),
		"缺少 --profile 时命令不应成功。"
	)
	assert_eq(
		GFVariantData.get_option_int(command_result, "exit_code"),
		2,
		"参数错误应返回 2 exit_code。"
	)
	assert_true(
		GFVariantData.get_option_string(command_result, "error").contains("--profile"),
		"错误信息应指出缺少 --profile。"
	)
	assert_true(
		parsed_output is Dictionary,
		"参数错误也应能输出 JSON report。"
	)


func test_pipeline_database_validates_cross_table_references() -> void:
	var items_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_ref_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var owners_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_ref_owners_%d.csv" % Time.get_ticks_usec(),
		"id,item_id\n10,999\n"
	)
	var item_source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	item_source.table_name = &"items"
	item_source.source_path = items_path
	item_source.schema = _make_item_schema()
	var owner_source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	owner_source.table_name = &"owners"
	owner_source.source_path = owners_path
	owner_source.schema = _make_owner_schema()

	var build_result: Dictionary = _call_pipeline(
		&"build_database",
		[
			[item_source, owner_source],
			{ "database_id": &"main" },
		]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(build_result, "report")

	assert_false(
		GFVariantData.get_option_bool(build_result, "success"),
		"缺失跨表引用目标时数据库构建应失败。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"missing_reference"
		),
		"数据库报告应包含跨表引用缺失问题。"
	)


func test_pipeline_element_rules_keep_csv_and_json_locations_through_command_reports() -> void:
	for use_csv: bool in [true, false]:
		var sources: Array[GFConfigPipelineTableSource] = _make_array_reference_sources("element_rules", use_csv)
		var source: GFConfigPipelineTableSource = sources[1]
		source.schema.references.clear()
		var allowed: GFConfigSetValidationRule = GFConfigSetValidationRule.new()
		allowed.allowed_values = ["potion"]
		source.schema.get_column(&"item_ids").element_validation_rules = [allowed]
		var pipeline: GFConfigPipeline = GFConfigPipeline.new()
		if use_csv:
			var _configured: GFConfigPipeline = pipeline.confirm_source_keys([_ArrayCellLayoutStage]).configure_stages(
				null,
				_ArrayCellLayoutStage.new()
			)
		var result: Dictionary = pipeline.build_database([source])
		var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
		var issues: Array = GFVariantData.get_option_array(report, "issues")
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_eq(
			issues.size(),
			2 if use_csv else 1
		)
		for index: int in range(issues.size()):
			var issue: Dictionary = GFVariantData.as_dictionary(issues[index])
			assert_eq(
				GFVariantData.get_option_string(issue, "kind"),
				"set_value_not_allowed"
			)
			assert_eq(
				GFVariantData.get_option_string(issue, "source"),
				source.source_path
			)
			assert_eq(
				GFVariantData.get_option_string(issue, "row_key"),
				"bad"
			)
			assert_eq(
				GFVariantData.get_option_string_name(issue, "field"),
				&"item_ids"
			)
			assert_eq(
				_get_issue_int(issue, "element_index"),
				index + 1
			)
			if use_csv:
				assert_eq(
					_get_issue_int(issue, "line"),
					5
				)
				assert_eq(
					_get_issue_int(issue, "column"),
					4
				)
			else:
				assert_false(issue.has("line"))
				assert_false(issue.has("column"))
		var command: GF_CONFIG_PIPELINE_COMMAND_SCRIPT = GF_CONFIG_PIPELINE_COMMAND_SCRIPT.new()
		var text: String = command.make_output_text(
			{
				"json_report": true,
				"runner_result": { "report": report },
			},
			false
		)
		var decoded: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(text))
		var decoded_report: Dictionary = GFVariantData.get_option_dictionary(
			GFVariantData.get_option_dictionary(decoded, "runner_result"),
			"report"
		)
		var decoded_issues: Array = GFVariantData.get_option_array(decoded_report, "issues")
		assert_eq(
			decoded_issues.size(),
			issues.size()
		)
		if not decoded_issues.is_empty():
			var decoded_index: Variant = GFVariantData.as_dictionary(decoded_issues[0]).get("element_index")
			assert_true(
				decoded_index is int or decoded_index is float,
				"JSON 数字不得丢失或变成文本。"
			)
			assert_eq(
				GFVariantData.to_float(decoded_index),
				1.0,
				"JSON 解析为浮点仍应保留原始元素位置。"
			)


func test_pipeline_element_rule_failure_keeps_existing_artifact_unchanged() -> void:
	var sources: Array[GFConfigPipelineTableSource] = _make_array_reference_sources("element_no_publish", false)
	var source: GFConfigPipelineTableSource = sources[1]
	source.schema.references.clear()
	var allowed: GFConfigSetValidationRule = GFConfigSetValidationRule.new()
	allowed.allowed_values = ["potion"]
	source.schema.get_column(&"item_ids").element_validation_rules = [allowed]
	var original: String = "{\"previous\":true}\n"
	var path: String = _write_text(
		"user://gf-output/gf_element_previous_%d.json" % Time.get_ticks_usec(),
		original
	)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"element_failure"
	profile.sources = [source]
	profile.output_path = path
	var result: Dictionary = GFConfigPipeline.new().export_profile(
		profile,
		{ "scan_filesystem": false }
	)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		FileAccess.get_file_as_string(path),
		original
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(
				GFVariantData.get_option_dictionary(result, "report"),
				"issues"
			),
			"set_value_not_allowed"
		)
	)


func test_pipeline_array_reference_issues_keep_csv_adapter_source_positions() -> void:
	var sources: Array[GFConfigPipelineTableSource] = _make_array_reference_sources("csv_locations")
	# CSV 数组语法由项目 Layout 适配器解释，内置 CSV 继续只负责文本与真实来源位置。
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([_ArrayCellLayoutStage]).configure_stages(
		null,
		_ArrayCellLayoutStage.new()
	)
	var build_result: Dictionary = pipeline.build_database(sources)
	var report: Dictionary = GFVariantData.get_option_dictionary(build_result, "report")
	var issues: Array[Dictionary] = _get_reference_issues(report)

	assert_false(
		GFVariantData.get_option_bool(build_result, "success"),
		"数组中的坏引用应阻止数据库构建成功。"
	)
	assert_eq(
		GFVariantData.get_option_int(report, "error_count"),
		2,
		"相同坏 ID 的两个位置应分别报告，合法前缀不应误报。"
	)
	assert_eq(
		issues.size(),
		2,
		"每个缺失的数组元素应有独立 issue。"
	)
	for index: int in range(issues.size()):
		var issue: Dictionary = issues[index]
		assert_eq(
			GFVariantData.get_option_string(issue, "source"),
			sources[1].source_path,
			"来源应属于包含引用的表。"
		)
		assert_eq(
			GFVariantData.get_option_string_name(issue, "table_name"),
			&"owners",
			"问题应保留来源表名。"
		)
		assert_eq(
			GFVariantData.get_option_string(issue, "row_key"),
			"bad",
			"行标识应使用 schema 自定义主键。"
		)
		assert_eq(
			GFVariantData.get_option_string_name(issue, "field"),
			&"item_ids",
			"字段名不应拼接元素下标。"
		)
		assert_eq(
			_get_issue_int(issue, "row_index"),
			1,
			"规范记录顺序应排除注释行。"
		)
		assert_eq(
			_get_issue_int(issue, "element_index"),
			index + 1,
			"重复坏 ID 应保留各自的零基元素位置。"
		)
		assert_eq(
			GFVariantData.get_option_string(issue, "value"),
			"missing",
			"问题值应是单个坏元素。"
		)
		assert_eq(
			_get_issue_int(issue, "line"),
			5,
			"位置应包含前置多行单元格与注释行的物理行偏移。"
		)
		assert_eq(
			_get_issue_int(issue, "column"),
			4,
			"位置应保留被过滤注释列之前的物理列号。"
		)
		assert_eq(
			_get_issue_int(issue, "column_index"),
			3,
			"列索引应为物理列号的零基形式。"
		)

	var command: GF_CONFIG_PIPELINE_COMMAND_SCRIPT = GF_CONFIG_PIPELINE_COMMAND_SCRIPT.new()
	var output_text: String = command.make_output_text(
		{
			"json_report": true,
			"runner_result": { "report": report },
		},
		false
	)
	var parsed: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(output_text))
	var runner_result: Dictionary = GFVariantData.get_option_dictionary(parsed, "runner_result")
	var decoded_issues: Array[Dictionary] = _get_reference_issues(GFVariantData.get_option_dictionary(runner_result, "report"))
	assert_eq(
		decoded_issues.size(),
		2,
		"命令 JSON 输出不得丢失元素问题。"
	)
	for index: int in range(decoded_issues.size()):
		var issue: Dictionary = decoded_issues[index]
		assert_eq(
			GFVariantData.get_option_int(
				issue,
				"element_index",
				-1
			),
			index + 1,
			"JSON 输出应保留元素下标。"
		)
		assert_eq(
			GFVariantData.get_option_int(
				issue,
				"line",
				-1
			),
			5,
			"JSON 输出应保留物理来源行。"
		)
		assert_eq(
			GFVariantData.get_option_string(issue, "source"),
			sources[1].source_path,
			"JSON 输出应保留文件来源。"
		)


func test_pipeline_native_json_array_reference_does_not_invent_line_or_column() -> void:
	var sources: Array[GFConfigPipelineTableSource] = _make_array_reference_sources("json_locations", false)
	var build_result: Dictionary = GFConfigPipeline.new().build_database(sources)
	var report: Dictionary = GFVariantData.get_option_dictionary(build_result, "report")
	var issues: Array[Dictionary] = _get_reference_issues(report)

	assert_false(
		GFVariantData.get_option_bool(build_result, "success"),
		"原生 JSON 数组中的坏 ID 应使构建失败。"
	)
	assert_eq(
		issues.size(),
		1,
		"合法 JSON 数组元素不应误报。"
	)
	if issues.is_empty():
		return
	var issue: Dictionary = issues[0]
	assert_eq(
		GFVariantData.get_option_string(issue, "source"),
		sources[1].source_path,
		"JSON 引用问题仍应有来源文件。"
	)
	assert_eq(
		GFVariantData.get_option_string(issue, "row_key"),
		"bad",
		"JSON 引用问题应使用自定义主键。"
	)
	assert_eq(
		_get_issue_int(issue, "row_index"),
		0,
		"记录索引不依赖物理行信息。"
	)
	assert_eq(
		_get_issue_int(issue, "element_index"),
		1,
		"原生数组问题应保留零基元素索引。"
	)
	assert_eq(
		GFVariantData.get_option_string(issue, "value"),
		"missing",
		"问题应指向坏元素。"
	)
	assert_false(
		issue.has("line"),
		"JSON Layout 未提供物理行时不得推测行号。"
	)
	assert_false(
		issue.has("column"),
		"JSON Layout 未提供物理列时不得推测列号。"
	)
	assert_false(
		issue.has("column_index"),
		"字段顺序不能充当 JSON 物理列索引。"
	)


func test_pipeline_array_reference_failure_does_not_publish_artifacts() -> void:
	var sources: Array[GFConfigPipelineTableSource] = _make_array_reference_sources("no_publish")
	var previous_text: String = "{\"previous_artifact\":true}\n"
	var output_path: String = _write_text(
		"user://gf-output/gf_config_pipeline_array_previous_%d.json" % Time.get_ticks_usec(),
		previous_text
	)
	var access_path: String = "user://gf-output/gf_config_pipeline_array_access_%d.gd" % Time.get_ticks_usec()
	_temporary_paths.append(access_path)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"array_reference_failure"
	profile.sources = sources
	profile.output_path = output_path
	profile.access_output_path = access_path
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([_ArrayCellLayoutStage]).configure_stages(
		null,
		_ArrayCellLayoutStage.new()
	)
	var export_result: Dictionary = pipeline.export_profile(
		profile,
		{ "scan_filesystem": false }
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(export_result, "report")

	assert_false(
		GFVariantData.get_option_bool(export_result, "success"),
		"引用校验失败必须阻止发布。"
	)
	assert_eq(
		_get_reference_issues(report).size(),
		2,
		"导出结果应保留逐元素诊断。"
	)
	assert_true(
		GFVariantData.get_option_dictionary(export_result, "save_result").is_empty(),
		"失败构建不应进入数据库保存。"
	)
	assert_true(
		GFVariantData.get_option_dictionary(export_result, "access_result").is_empty(),
		"失败构建不应进入访问器生成。"
	)
	assert_eq(
		FileAccess.get_file_as_string(output_path),
		previous_text,
		"原有产物必须保持原字节。"
	)
	assert_false(
		FileAccess.file_exists(access_path),
		"不得留下部分生成的访问器。"
	)


func test_pipeline_reports_unsupported_auto_format() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = "user://items.toml"
	source.source_format = GFConfigPipelineTableSource.FORMAT_AUTO

	var table_result: Dictionary = _call_pipeline(
		&"build_table_from_text",
		[source, "id = 1"]
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(table_result, "report")

	assert_false(
		GFVariantData.get_option_bool(table_result, "success"),
		"未知扩展名不应被自动解析。"
	)
	assert_true(
		_has_issue_kind(
			GFVariantData.get_option_array(report, "issues"),
			"unsupported_source_format"
		),
		"错误报告应说明来源格式不支持。"
	)


func test_pipeline_save_database_rejects_unsupported_output_format() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("unsupported_output")
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_database_%d.gfconfig" % Time.get_ticks_usec())

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[
			database,
			output_path,
			{ "output_format": &"xml", },
		]
	)

	assert_false(
		GFVariantData.get_option_bool(save_result, "success"),
		"未知输出格式不应静默按 Resource 保存。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(save_result, "format"),
		&"xml",
		"失败结果应保留调用方请求的格式。"
	)
	assert_true(
		GFVariantData.get_option_string(save_result, "error").contains("不支持的配置数据库输出格式"),
		"失败结果应说明输出格式不支持。"
	)


func test_pipeline_runner_rejects_tampered_manifest_digest() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_manifest_tamper_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var profile_path: String = _track_path("user://gf_config_pipeline_manifest_tamper_profile_%d.tres" % Time.get_ticks_usec())
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_tamper_database_%d.json" % Time.get_ticks_usec())
	var manifest_path: String = _track_path("user://gf-output/gf_config_pipeline_manifest_tamper_database_%d.manifest.json" % Time.get_ticks_usec())
	_save_runner_profile(
		&"manifest_tamper",
		csv_path,
		profile_path,
		output_path
	)
	var options: Dictionary = { "write_manifest": true, "manifest_path": manifest_path, }
	var first_result: Dictionary = _call_runner(
		&"export_profile_path",
		[profile_path, options]
	)
	var manifest: Dictionary = _load_json_dictionary(manifest_path)
	manifest["input_digest"] = "tampered"
	var tampered_path: String = _write_text(
		manifest_path,
		JSON.stringify(
			manifest,
			"\t",
			true
		)
	)

	var load_result: Dictionary = GFConfigPipelineArtifactManifest.new().load_manifest(manifest_path)

	assert_true(
		GFVariantData.get_option_bool(first_result, "success"),
		"测试前置导出应成功。"
	)
	assert_eq(
		tampered_path,
		manifest_path,
		"测试应篡改同一个 manifest。"
	)
	assert_false(
		GFVariantData.get_option_bool(load_result, "success"),
		"manifest digest 不匹配必须在 load 边界失败。"
	)
	assert_true(
		GFVariantData.get_option_string(load_result, "error").contains("manifest_digest"),
		"失败报告应明确指出 manifest_digest 不匹配。"
	)


func test_pipeline_rejects_overwriting_unowned_outputs_by_default() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("unowned_output")
	var json_path: String = _write_text(
		"user://gf_config_pipeline_unowned_%d.json" % Time.get_ticks_usec(),
		"{\"manual\":true}\n"
	)
	var access_path: String = _write_text(
		"user://gf_config_pipeline_unowned_%d.gd" % Time.get_ticks_usec(),
		"# manual script\n"
	)

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[database, json_path]
	)
	var access_result: Dictionary = _call_pipeline(
		&"generate_access",
		[
			database,
			access_path,
			"UnownedConfigAccess",
		]
	)

	assert_false(
		GFVariantData.get_option_bool(save_result, "success"),
		"默认不得覆盖不属于 Config Pipeline 的数据库文件。"
	)
	assert_false(
		GFVariantData.get_option_bool(access_result, "success"),
		"默认不得覆盖不属于 Config Pipeline 的访问器脚本。"
	)
	assert_eq(
		_read_text(json_path),
		"{\"manual\":true}\n",
		"拒绝覆盖时必须保留原数据库文件。"
	)
	assert_eq(
		_read_text(access_path),
		"# manual script\n",
		"拒绝覆盖时必须保留原访问器脚本。"
	)


func test_pipeline_export_profile_rolls_back_database_when_access_commit_fails() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_transaction_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_transaction_database_%d.json" % Time.get_ticks_usec())
	var access_path: String = _track_path("user://gf-output/gf_config_pipeline_transaction_access_%d.gd" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"transaction"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.access_output_path = access_path
	profile.access_class_name = "TransactionConfigAccess"
	profile.sources = [source]
	_FailingAccessCommitPipeline.Observer.actual_scan_filesystem = true
	var pipeline: _FailingAccessCommitPipeline = _FailingAccessCommitPipeline.new()

	var export_result: Dictionary = pipeline.export_profile(profile)

	assert_false(
		GFVariantData.get_option_bool(export_result, "success"),
		"任一产物 commit 失败时整体导出必须失败。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"access commit 失败后必须删除本次新建的数据库产物。"
	)
	assert_false(
		FileAccess.file_exists(access_path),
		"失败的 access commit 不应留下半成品。"
	)
	assert_false(_FailingAccessCommitPipeline.Observer.actual_scan_filesystem, "批量事务必须强制访问器 constituent 禁止独立 scan。")


func test_pipeline_export_scans_only_once_after_successful_batch() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_single_scan_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_single_scan_database_%d.json" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"single_scan"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.sources = [source]
	_ScanCountingPipeline.Observer.scans = 0
	var pipeline: _ScanCountingPipeline = _ScanCountingPipeline.new()

	var export_result: Dictionary = pipeline.export_profile(
		profile,
		{ "scan_filesystem": true }
	)

	assert_true(GFVariantData.get_option_bool(export_result, "success"))
	assert_eq(
		_ScanCountingPipeline.Observer.scans,
		1,
		"整批 transaction 成功后只能触发一次 filesystem scan。"
	)


func test_pipeline_export_profile_propagates_transaction_recovery_contract() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_recovery_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_recovery_database_%d.json" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"transaction_recovery"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.sources = [source]
	var commit_stage: _RecoveryReportingCommitStage = _RecoveryReportingCommitStage.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	pipeline = pipeline.configure_stages(
		null,
		null,
		null,
		null,
		commit_stage
	)

	var export_result: Dictionary = pipeline.export_profile(profile)
	var transaction_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "transaction_result")
	var recovery_transaction: Dictionary = GFVariantData.get_option_dictionary(export_result, "recovery_transaction")

	assert_false(
		GFVariantData.get_option_bool(export_result, "success"),
		"事务 cleanup 未终结时导出不得报告成功。"
	)
	assert_eq(
		GFVariantData.get_option_string(transaction_result, "status"),
		"cleanup_failed",
		"Pipeline 必须保留 Commit Stage 的稳定终态状态。"
	)
	assert_true(
		GFVariantData.get_option_bool(export_result, "recovery_required"),
		"Pipeline 顶层结果必须透传恢复要求。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(export_result, "recovery_action"),
		GFArtifactWriteTransaction.RECOVERY_ACTION_COMPLETE,
		"Pipeline 顶层结果必须透传稳定恢复动作。"
	)
	assert_eq(
		recovery_transaction,
		GFVariantData.get_option_dictionary(transaction_result, "recovery_transaction"),
		"Pipeline 顶层恢复句柄必须与原始事务报告完全一致。"
	)
	assert_true(
		FileAccess.file_exists(output_path),
		"cleanup 故障发生在产物提交之后，不得伪装成已经回滚。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			GFConfigPipeline.recover_export(recovery_transaction),
			"ok"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			GFConfigPipeline.recover_export(recovery_transaction),
			"ok"
		)
	)


func test_pipeline_export_profile_propagates_begin_recovery_contract() -> void:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_begin_recovery_items_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_begin_recovery_database_%d.json" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"begin_recovery"
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.sources = [source]
	var commit_stage: _BeginRecoveryReportingCommitStage = _BeginRecoveryReportingCommitStage.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	pipeline = pipeline.configure_stages(
		null,
		null,
		null,
		null,
		commit_stage
	)

	var export_result: Dictionary = pipeline.export_profile(profile)
	var transaction_result: Dictionary = GFVariantData.get_option_dictionary(export_result, "transaction_result")

	assert_false(GFVariantData.get_option_bool(export_result, "success"))
	assert_true(
		GFVariantData.get_option_bool(export_result, "recovery_required"),
		"begin cleanup 未终结时 Pipeline 顶层必须保留恢复要求。"
	)
	assert_eq(
		GFVariantData.get_option_string_name(export_result, "recovery_action"),
		GFArtifactWriteTransaction.RECOVERY_ACTION_COMPLETE
	)
	assert_eq(
		GFVariantData.get_option_dictionary(export_result, "recovery_transaction"),
		GFVariantData.get_option_dictionary(transaction_result, "recovery_transaction"),
		"begin failure 的 opaque recovery handle 不得在 Pipeline 丢失。"
	)
	var handle: Dictionary = GFVariantData.get_option_dictionary(export_result, "recovery_transaction")
	assert_true(
		GFVariantData.get_option_bool(
			GFConfigPipeline.recover_export(handle),
			"ok"
		)
	)


func test_pipeline_json_export_rejects_non_finite_vector_components() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("non_finite_vector")
	database.metadata["position"] = Vector2(NAN, 1.0)
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_non_finite_%d.json" % Time.get_ticks_usec())

	var save_result: Dictionary = _call_pipeline(
		&"save_database",
		[database, output_path]
	)

	assert_false(
		GFVariantData.get_option_bool(save_result, "success"),
		"Vector/Color 分量包含非有限值时 JSON 导出必须 fail-closed。"
	)
	assert_true(
		GFVariantData.get_option_string(save_result, "error").contains("NaN") or GFVariantData.get_option_string(save_result, "error").contains("Inf"),
		"失败报告应指出非有限数。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"非有限数据不得产生 JSON 产物。"
	)


func test_pipeline_xlsx_rejects_missing_shared_string_index() -> void:
	var xlsx_path: String = _write_xlsx_with_invalid_shared_string("user://gf-author/gf_config_pipeline_bad_shared_%d.xlsx" % Time.get_ticks_usec())
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = xlsx_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX

	var result: Dictionary = _call_pipeline(
		&"build_table",
		[source]
	)

	assert_false(
		GFVariantData.get_option_bool(result, "success"),
		"缺失 sharedStrings 或越界索引不得静默转为空字符串。"
	)
	assert_true(
		GFVariantData.get_option_string(result, "error").contains("shared string"),
		"XLSX 报告应定位 shared string 索引错误。"
	)


func test_pipeline_xlsx_rejects_malformed_xml_tails_for_every_semantic_entry() -> void:
	var rows: Array[PackedStringArray] = [
		PackedStringArray(
			[
				"id",
				"name",
				"power",
			]
		),
		PackedStringArray(
			[
				"1",
				"Potion",
				"2.5",
			]
		),
	]
	var malformed_cases: Array[Dictionary] = [
		{
			"label": "sharedStrings",
			"entry": "shared_strings",
			"xml": "<?xml version=\"1.0\" encoding=\"UTF-8\"?><sst xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><si><t>unused</t></si></sst><broken",
			"expected": "xl/sharedStrings.xml",
		},
		{
			"label": "workbook",
			"entry": "workbook",
			"xml": _xlsx_workbook_xml("Items") + "<broken",
			"expected": "xl/workbook.xml",
		},
		{
			"label": "relationships",
			"entry": "relationships",
			"xml": _xlsx_workbook_relationships_xml() + "<broken",
			"expected": "xl/_rels/workbook.xml.rels",
		},
		{
			"label": "worksheet",
			"entry": "worksheet",
			"xml": _xlsx_sheet_xml(rows) + "<broken",
			"expected": "xl/worksheets/sheet1.xml",
		},
	]
	for malformed_case: Dictionary in malformed_cases:
		var override_key: String = GFVariantData.get_option_string(malformed_case, "entry")
		var overrides: Dictionary = { override_key: GFVariantData.get_option_string(malformed_case, "xml"), }
		var xlsx_path: String = _write_xlsx_with_xml_overrides(
			"user://gf-author/gf_config_pipeline_malformed_%s_%d.xlsx"
			% [GFVariantData.get_option_string(malformed_case, "label"), Time.get_ticks_usec(),],
			"Items",
			rows,
			overrides
		)
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = &"items"
		source.source_path = xlsx_path
		source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
		var result: Dictionary = _call_pipeline(
			&"build_table",
			[source]
		)
		assert_false(
			GFVariantData.get_option_bool(result, "success"),
			"%s 合法前缀后的损坏尾部必须 fail-closed。" % GFVariantData.get_option_string(malformed_case, "label")
		)
		assert_true(
			GFVariantData.get_option_string(result, "error").contains(GFVariantData.get_option_string(malformed_case, "expected")),
			"XLSX parse error 应定位损坏 entry。"
		)


func test_pipeline_command_rejects_next_option_as_missing_value() -> void:
	var command_result: Dictionary = _call_command(PackedStringArray(["--profile", "--json"]))

	assert_false(
		GFVariantData.get_option_bool(command_result, "success"),
		"需要值的 option 不得吞掉后续 option token。"
	)
	assert_true(
		GFVariantData.get_option_string(command_result, "error").contains("--profile"),
		"错误应指向缺少值的 option。"
	)


func test_pipeline_rejects_source_over_configured_byte_budget() -> void:
	var source_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_source_budget_%d.csv" % Time.get_ticks_usec(),
		"id,name,power\n1,Potion,2.5\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = source_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema = _make_item_schema()

	var result: Dictionary = _call_pipeline(
		&"build_table",
		[
			source,
			{ "max_source_file_bytes": 8 },
		]
	)

	assert_false(
		GFVariantData.get_option_bool(result, "success"),
		"超过读取预算的文本来源必须在整体读取前拒绝。"
	)
	assert_true(
		GFVariantData.get_option_string(result, "error").contains("max_source_file_bytes"),
		"预算失败报告应包含稳定 option 名。"
	)


func test_pipeline_work_budget_accumulates_across_tables_and_resets_per_build() -> void:
	var text: String = "id\n1\n"
	var first: GFConfigPipelineTableSource = _make_work_budget_source("first", text)
	var second: GFConfigPipelineTableSource = _make_work_budget_source("second", text)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var options: Dictionary = {
		"work_limits": { "max_input_bytes": text.to_utf8_buffer().size() },
		"max_validation_cells": -1,
	}
	var batch: Dictionary = pipeline.build_database(
		[first, second],
		options
	)
	var first_run: Dictionary = pipeline.build_database(
		[first],
		options
	)
	var second_run: Dictionary = pipeline.build_database(
		[first],
		options
	)
	var batch_report: Dictionary = GFVariantData.get_option_dictionary(batch, "budget_report")
	var usage: Dictionary = GFVariantData.get_option_dictionary(batch_report, "usage")
	var diagnostics: Array = GFVariantData.get_option_array(batch, "table_results")

	assert_false(
		GFVariantData.get_option_bool(batch, "success"),
		"跨表必须累计同一输入预算。"
	)
	assert_eq(
		GFVariantData.get_option_string(batch, "error_kind"),
		"config_work_input_bytes_exceeded"
	)
	assert_eq(
		GFVariantData.get_option_int(usage, "input_bytes"),
		text.to_utf8_buffer().size(),
		"文本 Reader 预检不得重复扣除解析器输入。"
	)
	assert_true(
		batch.get("database") == null,
		"失败批次不得返回第一张可用表组成的部分数据库。"
	)
	assert_true(
		batch.get("ir") == null,
		"失败批次不得返回部分 IR。"
	)
	assert_eq(
		diagnostics.size(),
		2
	)
	for diagnostic_value: Variant in diagnostics:
		var diagnostic: Dictionary = GFVariantData.as_dictionary(diagnostic_value)
		assert_false(diagnostic.has("table"))
		assert_false(diagnostic.has("ir"))
	assert_true(
		GFVariantData.get_option_bool(first_run, "success"),
		"失败后新的构建必须使用全新预算。"
	)
	assert_true(
		GFVariantData.get_option_bool(second_run, "success"),
		"复用选项字典不能复用上次已消耗会话。"
	)
	assert_false(
		options.has("work_budget"),
		"构建不得向调用方选项注入内部句柄。"
	)


func test_pipeline_rejects_invalid_work_limits_before_reading_sources() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"missing"
	source.source_path = "user://missing_work_budget_source.csv"
	var invalid_limits: Array = [
		null,
		{ "max_input_bytes": 0 },
		{ "max_work_units": -1 },
		{ "max_depth": 257 },
		{ "max_depth": 2.0 },
		{ "unknown_limit": 1 },
	]
	for limits: Variant in invalid_limits:
		var result: Dictionary = GFConfigPipeline.new().build_database(
			[source],
			{ "work_limits": limits }
		)
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_true(
			GFVariantData.get_option_string(result, "error_kind").begins_with("config_work_invalid_"),
			"非法限额应先于文件打开失败。"
		)
		assert_true(result.get("database") == null)
		assert_true(result.get("ir") == null)
	var shared: GFConfigWorkBudget = GFConfigWorkBudget.new()
	var shared_result: Dictionary = GFConfigPipeline.new().build_database(
		[source],
		{ "work_budget": shared }
	)
	assert_eq(
		GFVariantData.get_option_string(shared_result, "error_kind"),
		"config_work_invalid_options",
		"顶层构建不接受外部持久预算。"
	)
	assert_true(
		shared.is_ok(),
		"拒绝顶层句柄不得改变调用方持有的会话。"
	)


func test_pipeline_rejects_parse_option_budget_overrides() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for key: String in ["work_limits", "work_budget"]:
		var nested: Dictionary = { key: {} }
		var top_result: Dictionary = pipeline.build_table_from_text(
			source,
			"id\n1\n",
			{ "parse_options": nested }
		)
		assert_eq(
			GFVariantData.get_option_string(top_result, "error_kind"),
			"config_work_invalid_options"
		)
		source.parse_options = nested
		var source_result: Dictionary = pipeline.build_table_from_text(source, "id\n1\n")
		assert_eq(
			GFVariantData.get_option_string(source_result, "error_kind"),
			"config_work_invalid_options"
		)
		assert_true(source_result.get("table") == null)
		source.parse_options = {}


func test_pipeline_text_layout_receives_utf8_size_without_double_charging_input() -> void:
	var text: String = "\ufeffid,name\n1,猫🐈\n"
	var expected_size: int = text.to_utf8_buffer().size()
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	var layout: _ReaderSizeObservingLayoutStage = _ReaderSizeObservingLayoutStage.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var _configured: GFConfigPipeline = pipeline.configure_stages(null, layout)
	var result: Dictionary = pipeline.build_table_from_text(
		source,
		text,
		{
			"work_limits": { "max_input_bytes": expected_size },
		}
	)
	var budget_report: Dictionary = GFVariantData.get_option_dictionary(result, "budget_report")
	var usage: Dictionary = GFVariantData.get_option_dictionary(budget_report, "usage")

	assert_true(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		layout.observed_size_bytes,
		expected_size,
		"文本入口必须向自定义 Layout 提供包含 BOM 和多字节字符的真实 UTF-8 大小。"
	)
	assert_eq(
		GFVariantData.get_option_int(usage, "input_bytes"),
		expected_size,
		"合成 Reader 元数据不得再次扣除解析器负责计量的输入。"
	)


func test_pipeline_budget_failures_after_reading_preserve_source_receipts() -> void:
	var text: String = "id,name\n1,猫\n"
	var source: GFConfigPipelineTableSource = _make_work_budget_source("receipt_budget", text)
	var expected_size: int = text.to_utf8_buffer().size()
	var expected_sha256: String = FileAccess.get_sha256(source.source_path)
	for phase: String in [
		"layout",
		"admission",
		"validation_cells",
	]:
		var pipeline: GFConfigPipeline = GFConfigPipeline.new()
		var options: Dictionary = {}
		var cyclic_payload: Array = []
		match phase:
			"layout":
				var failing_layout: _ReceiptBudgetFailingLayoutStage = _ReceiptBudgetFailingLayoutStage.new()
				var _configured: GFConfigPipeline = pipeline.configure_stages(null, failing_layout)
			"admission":
				var cyclic_layout: _BudgetTestLayoutStage = _BudgetTestLayoutStage.new()
				cyclic_payload.append(cyclic_payload)
				cyclic_layout.payload = cyclic_payload
				var _configured: GFConfigPipeline = pipeline.configure_stages(null, cyclic_layout)
			"validation_cells":
				options["max_validation_cells"] = 0
		var table_result: Dictionary = pipeline.build_table(source, options)
		var database_result: Dictionary = pipeline.build_database(
			[source],
			options
		)
		cyclic_payload.clear()
		assert_false(GFVariantData.get_option_bool(table_result, "success"))
		assert_false(GFVariantData.get_option_bool(database_result, "success"))
		var diagnostics: Array = GFVariantData.get_option_array(database_result, "table_results")
		assert_eq(
			diagnostics.size(),
			1,
			phase
		)
		var failures: Array[Dictionary] = [table_result]
		if diagnostics.size() == 1:
			failures.append(GFVariantData.as_dictionary(diagnostics[0]))
		for failure: Dictionary in failures:
			var receipt: Dictionary = GFVariantData.get_option_dictionary(failure, "source_receipt")
			assert_eq(
				GFVariantData.get_option_int(receipt, "size_bytes"),
				expected_size,
				"已完成读取的字节数必须保留在失败诊断中：%s。" % phase
			)
			assert_eq(
				GFVariantData.get_option_string(receipt, "sha256"),
				expected_sha256,
				"提前失败不得丢失本次读取内容的 SHA-256：%s。" % phase
			)


func test_pipeline_materialization_failures_preserve_completed_source_receipts() -> void:
	var text: String = "id,name\n1,猫🐈\n"
	var source: GFConfigPipelineTableSource = _make_work_budget_source("receipt_materialization", text)
	var expected_size: int = text.to_utf8_buffer().size()
	var expected_sha256: String = FileAccess.get_sha256(source.source_path)
	for phase: String in ["target", "missing_ir"]:
		var pipeline: GFConfigPipeline = GFConfigPipeline.new()
		var failing_target: _ReceiptFailingTargetStage = _ReceiptFailingTargetStage.new()
		var missing_ir_validation: _ReceiptMissingIrValidationStage = _ReceiptMissingIrValidationStage.new()
		if phase == "target":
			var _configured: GFConfigPipeline = pipeline.configure_stages(
				null,
				null,
				null,
				failing_target
			)
		else:
			var _configured: GFConfigPipeline = pipeline.configure_stages(
				null,
				null,
				missing_ir_validation
			)
		var result: Dictionary = pipeline.build_table(source)
		var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
		var expected_kind: String = "injected_table_target_failure" if phase == "target" else "missing_table_ir"
		var stage_call_count: int = failing_target.call_count if phase == "target" else missing_ir_validation.call_count
		var no_table: bool = GFVariantData.get_option_value(result, "table") == null
		var no_ir: bool = GFVariantData.get_option_value(result, "ir") == null
		assert_false(GFVariantData.get_option_bool(result, "success"))
		assert_true(
			_has_issue_kind(
				GFVariantData.get_option_array(report, "issues"),
				expected_kind
			)
		)
		assert_true(no_table)
		assert_true(no_ir)
		assert_eq(stage_call_count, 1)
		var receipt: Dictionary = GFVariantData.get_option_dictionary(result, "source_receipt")
		assert_eq(
			GFVariantData.get_option_int(receipt, "size_bytes"),
			expected_size,
			"物化失败仍须保留已完成读取的字节数：%s。" % phase
		)
		assert_eq(
			GFVariantData.get_option_string(receipt, "sha256"),
			expected_sha256,
			"物化失败仍须保留已完成读取内容的 SHA-256：%s。" % phase
		)


func test_pipeline_reader_rejects_total_input_limit_before_allocating_payload() -> void:
	var source: GFConfigPipelineTableSource = _make_work_budget_source("reader", "id\n12345\n")
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.new({ "max_input_bytes": 4 })
	var result: Dictionary = GFConfigPipelineReaderStage.new().read_source(
		source,
		{ "work_budget": budget, "max_source_file_bytes": -1 }
	)
	var report: Dictionary = GFVariantData.get_option_dictionary(result, "budget_report")

	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		GFVariantData.get_option_string(result, "text"),
		""
	)
	assert_true(
		GFVariantData.get_option_dictionary(result, "source_receipt").is_empty(),
		"读取前拒绝不得生成内容收据。"
	)
	assert_eq(
		GFVariantData.get_option_string(report, "context"),
		"reader.source_bytes"
	)
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.get_option_dictionary(report, "usage"),
			"input_bytes"
		),
		0,
		"预检不扣输入字节。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "error_code"),
		ERR_OUT_OF_MEMORY
	)
	var invalid_result: Dictionary = GFConfigPipelineReaderStage.new().read_source(
		source,
		{
			"work_limits": { "max_input_bytes": 0 },
		}
	)
	assert_eq(
		GFVariantData.get_option_int(invalid_result, "error_code"),
		ERR_INVALID_PARAMETER
	)


func test_pipeline_rejects_cyclic_schema_payloads_before_cloning() -> void:
	for location: String in [
		"schema_metadata",
		"column_default",
		"column_metadata",
		"rule_metadata",
		"rule_payload",
	]:
		var schema: _BudgetCloneCountingSchema = _BudgetCloneCountingSchema.new()
		schema.table_name = &"items"
		schema.coerce_values = false
		var column: GFConfigTableColumn = _make_column(&"id", GFConfigTableColumn.ValueType.INT)
		schema.columns = [column]
		var cycle: Dictionary = {}
		cycle["self"] = cycle
		var rule: GFConfigNotDefaultValidationRule = GFConfigNotDefaultValidationRule.new()
		match location:
			"schema_metadata":
				schema.metadata = cycle
			"column_default":
				column.default_value = cycle
			"column_metadata":
				column.metadata = cycle
			"rule_metadata":
				rule.metadata = cycle
				column.validation_rules = [rule]
			"rule_payload":
				rule.default_value = cycle
				column.validation_rules = [rule]
		var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
		source.table_name = &"items"
		source.source_format = GFConfigPipelineTableSource.FORMAT_JSON
		source.schema = schema
		var result: Dictionary = GFConfigPipeline.new().build_table_from_text(source, "[{\"id\":1}]")
		cycle.clear()

		assert_eq(
			GFVariantData.get_option_string(result, "error_kind"),
			"config_work_cycle",
			location
		)
		assert_eq(
			schema.clone_count,
			0,
			"循环声明载荷必须在 duplicate_schema 前拒绝：%s。" % location
		)
		assert_true(result.get("table") == null)
		assert_true(result.get("ir") == null)


func test_pipeline_validation_admits_default_depth_in_final_records() -> void:
	var nested_default: Array = []
	for _index: int in range(5):
		nested_default = [nested_default]
	var column: GFConfigTableColumn = _make_column(&"payload", GFConfigTableColumn.ValueType.ARRAY)
	column.required = false
	column.default_value = nested_default
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.id_field = &""
	schema.coerce_values = true
	schema.columns = [column]
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_format = GFConfigPipelineTableSource.FORMAT_JSON
	source.schema = schema
	var result: Dictionary = GFConfigPipelineValidationStage.new().compile_table(
		source,
		{
			"success": true,
			"data": [{}],
		},
		{
			"work_limits": { "max_depth": 6 },
		}
	)
	var budget_report: Dictionary = GFVariantData.get_option_dictionary(result, "budget_report")

	assert_eq(
		GFVariantData.get_option_string(result, "error_kind"),
		"config_work_depth_exceeded"
	)
	assert_eq(
		GFVariantData.get_option_string(budget_report, "context"),
		"validation report data",
		"默认值嵌入记录后的额外深度必须在校验报告及 IR 复制前拒绝。"
	)
	assert_true(result.get("ir") == null)


func test_pipeline_validation_counts_converted_strings_before_ir_copy() -> void:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.id_field = &""
	schema.coerce_values = true
	schema.columns = [_make_column(&"value", GFConfigTableColumn.ValueType.STRING)]
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_format = GFConfigPipelineTableSource.FORMAT_JSON
	source.schema = schema
	var layout: Dictionary = {
		"success": true,
		"data": [
			{ "value": 1234567890123456789 },
		],
	}
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.new()
	var stage: GFConfigPipelineValidationStage = GFConfigPipelineValidationStage.new()
	var accepted: Dictionary = stage.compile_table(
		source,
		layout,
		{ "work_budget": budget }
	)
	assert_true(GFVariantData.get_option_bool(accepted, "success"))
	var value_bytes: int = GFVariantData.get_option_int(
		GFVariantData.get_option_dictionary(
			budget.get_report(),
			"usage"
		),
		"value_bytes"
	)
	var rejected: Dictionary = stage.compile_table(
		source,
		layout,
		{
			"work_limits": { "max_value_bytes": value_bytes - 1 },
		}
	)
	assert_eq(
		GFVariantData.get_option_string(rejected, "error_kind"),
		"config_work_value_bytes_exceeded"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(rejected, "budget_report"),
			"context"
		),
		"validation.final_records",
		"数值转字符串产生的新载荷必须累计到同一预算。"
	)
	assert_true(rejected.get("ir") == null)


func test_pipeline_admits_custom_layout_before_validation_copy() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_format = GFConfigPipelineTableSource.FORMAT_JSON
	var layout: _BudgetTestLayoutStage = _BudgetTestLayoutStage.new()
	var validation: _BudgetCountingValidationStage = _BudgetCountingValidationStage.new()
	var cycle: Array = []
	cycle.append(cycle)
	layout.payload = cycle
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var _configured: GFConfigPipeline = pipeline.configure_stages(
		null,
		layout,
		validation
	)
	var result: Dictionary = pipeline.build_table_from_text(source, "[]")
	cycle.clear()

	assert_eq(
		GFVariantData.get_option_string(result, "error_kind"),
		"config_work_cycle"
	)
	assert_eq(
		validation.call_count,
		0,
		"自定义 Layout 的循环数据必须在 Validation 深复制前拒绝。"
	)
	assert_true(result.get("table") == null)
	assert_true(result.get("ir") == null)


func test_pipeline_profile_admits_export_options_only_when_exporting() -> void:
	var source: GFConfigPipelineTableSource = _make_work_budget_source("profile_export_options", "id\n1\n")
	var declared_source: GFConfigPipelineTableSource = source.duplicate_source()
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = source.table_name
	schema.id_field = &"id"
	schema.coerce_values = true
	var id_column: GFConfigTableColumn = GFConfigTableColumn.new()
	id_column.field_name = &"id"
	id_column.value_type = GFConfigTableColumn.ValueType.INT
	schema.columns = [id_column]
	declared_source.schema = schema
	var output_path: String = _write_text(
		"user://gf-output/gf_config_pipeline_unused_options_%d.json" % Time.get_ticks_usec(),
		"existing artifact"
	)
	for option_name: String in ["save_options", "access_options"]:
		for use_override: bool in [false, true]:
			var profile: _BudgetExportCopyCountingProfile = _BudgetExportCopyCountingProfile.new()
			profile.sources = [source]
			profile.output_path = output_path
			var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
			target.target_id = &"client"
			target.root_tables = PackedStringArray([String(source.table_name)])
			target.visible_fields = {
				String(source.table_name): PackedStringArray(["id"]),
			}
			target.output_path = output_path
			target.access_output_path = _track_path(output_path.get_basename() + ".gd")
			target.access_class_name = "BudgetClientAccess"
			var cycle: Dictionary = {}
			cycle["self"] = cycle
			var options: Dictionary = {}
			if use_override:
				options[option_name] = cycle
			elif option_name == "save_options":
				profile.save_options = cycle
			else:
				profile.access_options = cycle
			var pipeline: GFConfigPipeline = GFConfigPipeline.new()
			var built: Dictionary = pipeline.build_profile(profile, options)
			profile.sources = [declared_source]
			profile.consumer_targets = [target]
			profile.default_consumer_target = target.target_id
			var consumer_built: Dictionary = pipeline.build_profile(profile, options)
			var exported: Dictionary = pipeline.export_profile(profile, options)
			cycle.clear()

			assert_true(
				GFVariantData.get_option_bool(built, "success"),
				"独立构建不消费导出专用选项，不应被其数据图阻断。"
			)
			assert_true(
				GFVariantData.get_option_bool(consumer_built, "success"),
				"消费目标构建同样不能复制尚未准入的导出专用数据图：%s。" % str(consumer_built.get("table_results", []))
			)
			assert_false(FileAccess.file_exists(target.access_output_path))
			assert_false(GFVariantData.get_option_bool(exported, "success"))
			var export_build: Dictionary = GFVariantData.get_option_dictionary(exported, "build_result")
			assert_eq(
				GFVariantData.get_option_string(export_build, "error_kind"),
				"config_work_cycle"
			)
			assert_eq(
				profile.save_copy_count,
				0,
				"导出必须在 make_save_options 深复制前完成准入。"
			)
			assert_eq(
				profile.access_copy_count,
				0,
				"导出必须在 make_access_options 深复制前完成准入。"
			)
			assert_eq(
				FileAccess.get_file_as_string(output_path),
				"existing artifact"
			)


func test_pipeline_export_options_share_the_build_value_budget() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.sources = [_make_work_budget_source("profile_export_budget", "id\n1\n")]
	profile.output_path = _track_path("user://gf-output/gf_config_pipeline_export_budget_%d.json" % Time.get_ticks_usec())
	profile.build_options = {
		"work_limits": { "max_value_bytes": 1048576 },
	}
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var baseline: Dictionary = pipeline.build_profile(profile)
	assert_true(GFVariantData.get_option_bool(baseline, "success"))
	var baseline_budget: Dictionary = GFVariantData.get_option_dictionary(baseline, "budget_report")
	var build_value_bytes: int = GFVariantData.get_option_int(
		GFVariantData.get_option_dictionary(baseline_budget, "usage"),
		"value_bytes"
	)
	var export_payload: String = "x".repeat(4096)
	var combined_limit: int = build_value_bytes + export_payload.length() - 1
	profile.build_options = {
		"work_limits": { "max_value_bytes": combined_limit },
	}
	profile.save_options = { "project_data": export_payload }
	var standalone: GFConfigWorkBudget = GFConfigWorkBudget.new({ "max_value_bytes": combined_limit })
	assert_true(
		standalone.admit_value(profile.save_options),
		"导出选项单独可放入额度；失败必须来自与构建工作的累计。"
	)
	var built: Dictionary = pipeline.build_profile(profile)
	var exported: Dictionary = pipeline.export_profile(profile)
	assert_true(GFVariantData.get_option_bool(built, "success"))
	assert_false(GFVariantData.get_option_bool(exported, "success"))
	var export_build: Dictionary = GFVariantData.get_option_dictionary(exported, "build_result")
	assert_eq(
		GFVariantData.get_option_string(export_build, "error_kind"),
		"config_work_value_bytes_exceeded"
	)
	assert_false(FileAccess.file_exists(profile.output_path))


func test_pipeline_profile_budget_failure_preserves_artifact_and_returns_no_database() -> void:
	var source: GFConfigPipelineTableSource = _make_work_budget_source("profile", "id\n12345\n")
	var output_path: String = _write_text(
		"user://gf-output/gf_config_pipeline_budget_output_%d.json" % Time.get_ticks_usec(),
		"existing artifact"
	)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.sources = [source]
	profile.output_path = output_path
	profile.build_options = {
		"work_limits": { "max_input_bytes": 4 },
	}
	var result: Dictionary = GFConfigPipeline.new().export_profile(profile)

	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_true(result.get("database") == null)
	assert_eq(
		FileAccess.get_file_as_string(output_path),
		"existing artifact",
		"预算失败不得进入产物写入。"
	)
	var build_result: Dictionary = GFVariantData.get_option_dictionary(result, "build_result")
	assert_eq(
		GFVariantData.get_option_string(build_result, "error_kind"),
		"config_work_input_bytes_exceeded"
	)
	var success_result: Dictionary = GFConfigPipeline.new().build_profile(
		profile,
		{
			"work_limits": { "max_input_bytes": 64 },
		}
	)
	assert_true(
		GFVariantData.get_option_bool(success_result, "success"),
		"Profile 顶层限额覆盖应进入一次新的构建会话。"
	)


func test_pipeline_profile_work_limits_match_composed_build_options() -> void:
	var source: GFConfigPipelineTableSource = _make_work_budget_source("profile_limits", "id\n1\n")
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.sources = [source]
	profile.build_options = {
		"work_limits": { "max_input_bytes": 4, "max_work_units": 100000 },
	}
	var overrides_list: Array[Dictionary] = [
		{
			"build_options": {
				"work_limits": { "max_work_units": 50000 },
			},
		},
		{
			"build_options": {
				"work_limits": { "max_input_bytes": 64 },
			},
		},
		{
			"work_limits": { "max_work_units": 50000 },
		},
		{ "work_limits": {} },
	]
	var expected_success: Array[bool] = [
		false,
		true,
		true,
		true,
	]
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	for index: int in range(overrides_list.size()):
		var overrides: Dictionary = overrides_list[index]
		var composed_options: Dictionary = profile.make_build_options(overrides).options
		var from_profile: Dictionary = pipeline.build_profile(profile, overrides)
		var from_options: Dictionary = pipeline.build_database(profile.sources, composed_options)
		assert_eq(
			GFVariantData.get_option_bool(from_profile, "success"),
			expected_success[index],
			"嵌套限额按维合并；直接 work_limits（包括空字典）整体替换。"
		)
		assert_eq(
			GFVariantData.get_option_bool(from_profile, "success"),
			GFVariantData.get_option_bool(from_options, "success")
		)
		assert_eq(
			GFVariantData.get_option_dictionary(
				GFVariantData.get_option_dictionary(from_profile, "budget_report"),
				"limits"
			),
			GFVariantData.get_option_dictionary(
				GFVariantData.get_option_dictionary(from_options, "budget_report"),
				"limits"
			),
			"两条公开构建入口必须解析出相同的有效限额。"
		)


func test_pipeline_profile_rejects_invalid_limits_in_overridden_layers() -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = "user://missing_profile_limits.csv"
	for layer_index: int in range(3):
		var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
		profile.input_roots = ["user://gf-author"]
		profile.generated_root = "user://gf-output"
		profile.sources = [source]
		profile.build_options = {
			"work_limits": { "max_input_bytes": 64 },
		}
		var overrides: Dictionary = {
			"build_options": {
				"work_limits": { "max_input_bytes": 64 },
			},
			"work_limits": { "max_input_bytes": 64 },
		}
		var invalid: Dictionary = { "max_input_bytes": 0 }
		match layer_index:
			0:
				profile.build_options["work_limits"] = invalid
			1:
				overrides["build_options"] = { "work_limits": invalid }
			2:
				overrides["work_limits"] = invalid
		var result: Dictionary = GFConfigPipeline.new().build_profile(profile, overrides)
		assert_eq(
			GFVariantData.get_option_string(result, "error_kind"),
			"config_work_invalid_limits",
			"任何层的非法限额都必须在读取文件前拒绝，即使之后被覆盖。"
		)
		assert_true(result.get("database") == null)
		assert_true(result.get("ir") == null)


func test_pipeline_rejects_statement_shaped_provider_accessor() -> void:
	var database: GFConfigDatabaseResource = _build_items_database_from_csv("provider_accessor")
	var output_path: String = _track_path("user://gf-output/gf_config_pipeline_accessor_%d.gd" % Time.get_ticks_usec())

	var result: Dictionary = _call_pipeline(
		&"generate_access",
		[
			database,
			output_path,
			"UnsafeConfigAccess",
			"null; push_error(\"unexpected\")",
		]
	)

	assert_false(
		GFVariantData.get_option_bool(result, "success"),
		"provider_accessor 必须收束为单一受信任表达式，不能包含语句分隔符。"
	)
	assert_eq(
		GFVariantData.get_option_int(result, "error_code"),
		ERR_INVALID_PARAMETER,
		"非法 accessor 应报告参数错误。"
	)
	assert_false(
		FileAccess.file_exists(output_path),
		"非法 accessor 不得生成脚本。"
	)


func test_pipeline_command_json_uses_report_codec_markers() -> void:
	var command: GF_CONFIG_PIPELINE_COMMAND_SCRIPT = GF_CONFIG_PIPELINE_COMMAND_SCRIPT.new()
	var output_text: String = command.make_output_text(
		{ "json_report": true, "not_a_number": NAN, },
		false
	)
	var parsed: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(output_text))
	var encoded_float: Dictionary = GFVariantData.get_option_dictionary(parsed, "not_a_number")
	var marker: Dictionary = GFVariantData.get_option_dictionary(encoded_float, "__gf_variant__")

	assert_eq(
		GFVariantData.get_option_string(marker, "type"),
		"Float",
		"命令报告必须复用 GFReportValueCodec 的 typed marker，不能把 NaN 降级为 null。"
	)


# --- 私有/辅助方法 ---

func _make_work_budget_source(label: String, text: String) -> GFConfigPipelineTableSource:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = StringName(label)
	source.source_path = _write_text(
		"user://gf-author/gf_config_pipeline_work_%s_%d.csv"
		% [label, Time.get_ticks_usec()],
		text
	)
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	return source


func _build_items_database_from_csv(label: String) -> GFConfigDatabaseResource:
	var csv_path: String = _write_text(
		"user://gf-author/gf_config_pipeline_%s_items_%d.csv"
		% [label, Time.get_ticks_usec()],
		"id,name,power\n1,Potion,2.5\n2,Ether,3\n"
	)
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.source_format = GFConfigPipelineTableSource.FORMAT_CSV
	source.schema = _make_item_schema()
	var build_result: Dictionary = _call_pipeline(
		&"build_database",
		[
			[source],
			{ "database_id": &"main", "version": "test", },
		]
	)
	return _get_database_from_result(build_result)


func _make_item_schema() -> GFConfigTableSchema:
	var id_column: GFConfigTableColumn = _make_column(&"id", GFConfigTableColumn.ValueType.INT)
	var name_column: GFConfigTableColumn = _make_column(&"name", GFConfigTableColumn.ValueType.STRING)
	var power_column: GFConfigTableColumn = _make_column(&"power", GFConfigTableColumn.ValueType.FLOAT)

	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.id_field = &"id"
	schema.require_unique_id = true
	schema.coerce_values = true
	schema.columns = [
		id_column,
		name_column,
		power_column,
	]
	return schema


func _make_array_reference_sources(label: String, use_csv: bool = true) -> Array[GFConfigPipelineTableSource]:
	var item_source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	item_source.table_name = &"items"
	item_source.source_path = _write_text(
		"user://gf-author/gf_config_pipeline_array_%s_items_%d.csv"
		% [label, Time.get_ticks_usec()],
		"code\npotion\n"
	)
	item_source.schema = GFConfigTableSchema.new()
	item_source.schema.table_name = &"items"
	item_source.schema.id_field = &"code"
	item_source.schema.columns = [_make_column(&"code", GFConfigTableColumn.ValueType.STRING)]
	var owner_source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	owner_source.table_name = &"owners"
	owner_source.schema = GFConfigTableSchema.new()
	owner_source.schema.table_name = &"owners"
	owner_source.schema.id_field = &"owner_key"
	owner_source.schema.columns = [
		_make_column(&"owner_key", GFConfigTableColumn.ValueType.STRING),
		_make_column(&"note", GFConfigTableColumn.ValueType.STRING),
		_make_column(&"item_ids", GFConfigTableColumn.ValueType.ARRAY),
	]
	var reference: GFConfigTableReference = GFConfigTableReference.new()
	reference.source_mode = GFConfigTableReference.SourceMode.ARRAY_ELEMENTS
	reference.source_fields = PackedStringArray(["item_ids"])
	reference.target_table_name = &"items"
	owner_source.schema.references = [reference]
	var owner_text: String = "[{\"owner_key\":\"bad\",\"note\":\"entry\",\"item_ids\":[\"potion\",\"missing\"]}]"
	var extension: String = "json"
	if use_csv:
		extension = "csv"
		owner_source.parse_options = {
			"comment_prefixes": PackedStringArray(["#"]),
		}
		owner_text = (
			"\n".join(
				[
					"owner_key,note,#ignored,item_ids",
					"keep,\"first",
					"line\",ignored,\"[\"\"potion\"\"]\"",
					"# ignored,ignored,ignored,ignored",
					"bad,entry,ignored,\"[\"\"potion\"\",\"\"missing\"\",\"\"missing\"\"]\"",
					"",
				]
			)
		)
	owner_source.source_path = _write_text(
		"user://gf-author/gf_config_pipeline_array_%s_owners_%d.%s"
		% [
			label,
			Time.get_ticks_usec(),
			extension,
		],
		owner_text
	)
	return [item_source, owner_source]


func _get_reference_issues(report: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for issue_value: Variant in GFVariantData.get_option_array(report, "issues"):
		if issue_value is Dictionary:
			var issue: Dictionary = issue_value
			if GFVariantData.get_option_string(issue, "kind") == "missing_reference":
				result.append(issue)
	return result


func _get_issue_int(issue: Dictionary, field_name: String) -> int:
	var value: Variant = GFVariantData.get_option_value(issue, field_name)
	assert_true(
		value is int,
		"问题字段 %s 必须保留真实 int 类型。" % field_name
	)
	if value is int:
		var integer: int = value
		return integer
	return -1


func _make_owner_schema() -> GFConfigTableSchema:
	var id_column: GFConfigTableColumn = _make_column(&"id", GFConfigTableColumn.ValueType.INT)
	var item_id_column: GFConfigTableColumn = _make_column(&"item_id", GFConfigTableColumn.ValueType.INT)
	var reference: GFConfigTableReference = GFConfigTableReference.new()
	reference.reference_id = &"owner_item"
	reference.source_fields = PackedStringArray(["item_id"])
	reference.target_table_name = &"items"
	reference.target_fields = PackedStringArray(["id"])
	reference.required = true

	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"owners"
	schema.id_field = &"id"
	schema.require_unique_id = true
	schema.coerce_values = true
	schema.columns = [id_column, item_id_column]
	schema.references.append(reference)
	return schema


func _save_runner_profile(
	profile_id: StringName,
	csv_path: String,
	profile_path: String,
	output_path: String
) -> void:
	var source: GFConfigPipelineTableSource = GFConfigPipelineTableSource.new()
	source.table_name = &"items"
	source.source_path = csv_path
	source.schema = _make_item_schema()

	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = profile_id
	profile.database_id = &"main"
	profile.output_path = output_path
	profile.sources = [source]
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK,
		"测试 Profile 应能保存为 .tres。"
	)


func _make_column(field_name: StringName, value_type: GFConfigTableColumn.ValueType) -> GFConfigTableColumn:
	var column: GFConfigTableColumn = GFConfigTableColumn.new()
	column.field_name = field_name
	column.value_type = value_type
	column.required = true
	column.allow_null = false
	return column


func _write_text(path: String, text: String) -> String:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file, "测试应能写入临时配置源。")
	var _store_string_result: bool = file.store_string(text)
	_temporary_paths.append(path)
	return path


func _write_xlsx(
	path: String,
	sheet_name: String,
	rows: Array[PackedStringArray]
) -> String:
	var packer: ZIPPacker = ZIPPacker.new()
	var open_result: Error = packer.open(path)
	assert_eq(
		open_result,
		OK,
		"测试应能创建 xlsx zip。"
	)
	_zip_pack_text(
		packer,
		"[Content_Types].xml",
		_xlsx_content_types_xml()
	)
	_zip_pack_text(
		packer,
		"_rels/.rels",
		_xlsx_root_relationships_xml()
	)
	_zip_pack_text(
		packer,
		"xl/workbook.xml",
		_xlsx_workbook_xml(sheet_name)
	)
	_zip_pack_text(
		packer,
		"xl/_rels/workbook.xml.rels",
		_xlsx_workbook_relationships_xml()
	)
	_zip_pack_text(
		packer,
		"xl/worksheets/sheet1.xml",
		_xlsx_sheet_xml(rows)
	)
	var close_result: Error = packer.close()
	assert_eq(
		close_result,
		OK,
		"测试应能关闭 xlsx zip。"
	)
	_temporary_paths.append(path)
	return path


func _write_xlsx_with_xml_overrides(
	path: String,
	sheet_name: String,
	rows: Array[PackedStringArray],
	overrides: Dictionary
) -> String:
	var packer: ZIPPacker = ZIPPacker.new()
	assert_eq(
		packer.open(path),
		OK,
		"测试应能创建自定义 xlsx zip。"
	)
	if not overrides.get("omit_types", false):
		_zip_pack_text(
			packer,
			"[Content_Types].xml",
			overrides.get(
				"content_types",
				_xlsx_content_types_xml(overrides)
			)
		)
	_zip_pack_text(
		packer,
		"_rels/.rels",
		GFVariantData.get_option_value(
			overrides,
			"root_relationships",
			_xlsx_root_relationships_xml()
		)
	)
	_zip_pack_text(
		packer,
		"xl/workbook.xml",
		GFVariantData.get_option_value(
			overrides,
			"workbook",
			_xlsx_workbook_xml(sheet_name)
		)
	)
	var default_rels: String = _xlsx_workbook_relationships_xml()
	if overrides.has("shared_strings"):
		default_rels = default_rels.replace(
			"</Relationships>",
			_strings_relation() + "</Relationships>"
		)
	_zip_pack_text(
		packer,
		"xl/_rels/workbook.xml.rels",
		GFVariantData.get_option_value(
			overrides,
			"relationships",
			default_rels
		)
	)
	_zip_pack_text(
		packer,
		"xl/worksheets/sheet1.xml",
		GFVariantData.get_option_value(
			overrides,
			"worksheet",
			_xlsx_sheet_xml(rows)
		)
	)
	var extra_parts: Dictionary = GFVariantData.get_option_dictionary(overrides, "extra_parts")
	for part_name: String in extra_parts:
		var content: String = extra_parts[part_name]
		_zip_pack_text(
			packer,
			part_name,
			content
		)
	if overrides.has("second_sheet"):
		var second_xml: String = overrides.second_sheet
		_zip_pack_text(
			packer,
			"xl/worksheets/sheet2.xml",
			second_xml
		)
	if overrides.has("third_sheet"):
		var third_xml: String = overrides.third_sheet
		_zip_pack_text(
			packer,
			"xl/worksheets/sheet3.xml",
			third_xml
		)
	if overrides.has("shared_strings"):
		_zip_pack_text(
			packer,
			"xl/sharedStrings.xml",
			GFVariantData.get_option_value(overrides, "shared_strings")
		)
	assert_eq(
		packer.close(),
		OK,
		"测试应能关闭自定义 xlsx zip。"
	)
	if not _temporary_paths.has(path):
		_temporary_paths.append(path)
	return path


func _write_xlsx_with_invalid_shared_string(path: String) -> String:
	var packer: ZIPPacker = ZIPPacker.new()
	assert_eq(
		packer.open(path),
		OK,
		"测试应能创建损坏 shared string 的 xlsx zip。"
	)
	_zip_pack_text(
		packer,
		"[Content_Types].xml",
		_xlsx_content_types_xml()
	)
	_zip_pack_text(
		packer,
		"_rels/.rels",
		_xlsx_root_relationships_xml()
	)
	_zip_pack_text(
		packer,
		"xl/workbook.xml",
		_xlsx_workbook_xml("items")
	)
	_zip_pack_text(
		packer,
		"xl/_rels/workbook.xml.rels",
		_xlsx_workbook_relationships_xml()
	)
	_zip_pack_text(
		packer,
		"xl/worksheets/sheet1.xml",
		"<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData><row r=\"1\"><c r=\"A1\" t=\"s\"><v>1</v></c></row></sheetData></worksheet>"
	)
	assert_eq(
		packer.close(),
		OK,
		"测试应能关闭损坏 shared string 的 xlsx zip。"
	)
	_temporary_paths.append(path)
	return path


func _assert_xlsx_encoding_failure(
	pipeline: GFConfigPipeline,
	profile: GFConfigPipelineProfile,
	digest: String,
	part: String,
	encoding: String
) -> void:
	for dry: bool in [true, false]:
		var options: Dictionary = {
			"strict": true,
			"dry_run": dry,
			"write_manifest": false,
		}
		var result: Dictionary = pipeline.export_profile(profile, options)
		assert_false(
			GFVariantData.get_option_bool(result, "success"),
			part
		)
		var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
		var issues: Array = GFVariantData.get_option_array(report, "issues")
		assert_false(
			issues.is_empty(),
			part
		)
		if not issues.is_empty():
			var message: String = GFVariantData.get_option_string(
				GFVariantData.as_dictionary(issues[0]),
				"message"
			)
			assert_string_contains(message, part)
			assert_string_contains(message, encoding)
			assert_string_contains(message, "UTF-8")
		assert_eq(
			FileAccess.get_sha256(profile.output_path),
			digest
		)


func _zip_pack_text(
	packer: ZIPPacker,
	path: String,
	text: Variant
) -> void:
	var start_result: Error = packer.start_file(path)
	assert_eq(
		start_result,
		OK,
		"测试应能写入 xlsx 条目。"
	)
	var bytes: PackedByteArray = text if text is PackedByteArray else GFVariantData.to_text(text).to_utf8_buffer()
	var write_result: Error = packer.write_file(bytes)
	assert_eq(
		write_result,
		OK,
		"测试应能写入 xlsx 条目内容。"
	)
	var close_file_result: Error = packer.close_file()
	assert_eq(
		close_file_result,
		OK,
		"测试应能关闭 xlsx 条目。"
	)


func _xlsx_content_types_xml(parts: Dictionary = {}) -> String:
	var types: String = '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
	types += '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
	types += '<Default Extension="xml" ContentType="application/xml"/>'
	var roles: Dictionary = { "workbook": "sheet.main", "worksheets/sheet1": "worksheet" }
	if parts.has("second_sheet"):
		roles["worksheets/sheet2"] = "worksheet"
	if parts.has("third_sheet"):
		roles["worksheets/sheet3"] = "worksheet"
	if parts.has("shared_strings"):
		roles["sharedStrings"] = "sharedStrings"
	for part: String in roles:
		types += (
			'<Override PartName="/xl/%s.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.%s+xml"/>'
			% [part, roles[part]]
		)
	return types + "</Types>"


func _xlsx_root_relationships_xml() -> String:
	return ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + ("<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>") + "</Relationships>")


func _xlsx_workbook_xml(sheet_name: String) -> String:
	return ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + ("<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">") + "<sheets><sheet name=\"%s\" sheetId=\"1\" r:id=\"rId1\"/></sheets>" % _xml_escape(sheet_name) + "</workbook>")


func _worksheet_relation(index: int) -> String:
	return (
		'<Relationship Id="rId%d" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet%d.xml"/>'
		% [index, index]
	)


func _strings_relation() -> String:
	return '<Relationship Id="sst" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/sharedStrings" Target="sharedStrings.xml"/>'


func _xlsx_workbook_relationships_xml() -> String:
	return ("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + _worksheet_relation(1) + "</Relationships>")


func _xlsx_sheet_xml(rows: Array[PackedStringArray]) -> String:
	var lines: PackedStringArray = PackedStringArray()
	var _header_appended: bool = lines.append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>")
	var _worksheet_appended: bool = lines.append("<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>")
	for row_index: int in range(rows.size()):
		var row: PackedStringArray = rows[row_index]
		var row_number: int = row_index + 1
		var _row_start_appended: bool = lines.append("<row r=\"%d\">" % row_number)
		for column_index: int in range(row.size()):
			var cell_ref: String = (
				"%s%d"
				% [_xlsx_column_name(column_index), row_number]
			)
			var cell_text: String = _xml_escape(row[column_index])
			var _cell_appended: bool = lines.append(
				"<c r=\"%s\" t=\"inlineStr\"><is><t>%s</t></is></c>"
				% [cell_ref, cell_text]
			)
		var _row_end_appended: bool = lines.append("</row>")
	var _worksheet_end_appended: bool = lines.append("</sheetData></worksheet>")
	return "".join(lines)


func _xlsx_column_name(column_index: int) -> String:
	var value: int = column_index + 1
	var result: String = ""
	while value > 0:
		var remainder: int = (value - 1) % 26
		result = char(65 + remainder) + result
		value = floori(float(value - 1) / 26.0)
	return result


func _xml_escape(text: String) -> String:
	return (text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&apos;"))


func _get_database_from_result(result: Dictionary) -> GFConfigDatabaseResource:
	var database_value: Variant = GFVariantData.get_option_value(result, "database")
	if database_value is GFConfigDatabaseResource:
		var database: GFConfigDatabaseResource = database_value
		return database
	return null


func _get_table_from_result(result: Dictionary) -> GFConfigTableResource:
	var table_value: Variant = GFVariantData.get_option_value(result, "table")
	if table_value is GFConfigTableResource:
		var table: GFConfigTableResource = table_value
		return table
	return null


func _load_database_resource(path: String) -> GFConfigDatabaseResource:
	var resource: Resource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	if resource is GFConfigDatabaseResource:
		var database: GFConfigDatabaseResource = resource
		return database
	return null


func _load_json_dictionary(path: String) -> Dictionary:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	assert_not_null(file, "测试应能读取 JSON 导出文件。")
	if file == null:
		return {}

	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if parsed is Dictionary:
		var data: Dictionary = parsed
		return data
	return {}


func _read_text(path: String) -> String:
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	assert_not_null(file, "测试应能读取文本文件。")
	if file == null:
		return ""
	return file.get_as_text()


func _call_pipeline(method_name: StringName, arguments: Array) -> Dictionary:
	var pipeline: Object = GFConfigPipeline.new()
	assert_not_null(pipeline, "测试应能实例化 GFConfigPipeline。")
	var result: Variant = pipeline.callv(method_name, arguments)
	if result is Dictionary:
		var data: Dictionary = result
		return data
	return {}


func _call_runner(method_name: StringName, arguments: Array) -> Dictionary:
	var runner: Object = GFConfigPipelineRunner.new()
	assert_not_null(runner, "测试应能实例化 GFConfigPipelineRunner。")
	var result: Variant = runner.callv(method_name, arguments)
	if result is Dictionary:
		var data: Dictionary = result
		return data
	return {}


func _call_command(arguments: PackedStringArray) -> Dictionary:
	var command: GF_CONFIG_PIPELINE_COMMAND_SCRIPT = GF_CONFIG_PIPELINE_COMMAND_SCRIPT.new()
	return command.run(arguments)


func _track_path(path: String) -> String:
	_temporary_paths.append(path)
	return path


func _has_digest_entry_path(entries: Array, expected_path: String) -> bool:
	for entry_value: Variant in entries:
		if GFVariantData.get_option_string(
			GFVariantData.as_dictionary(entry_value),
			"path"
		) == expected_path:
			return true
	return false


func _resign_artifact_manifest_for_test(manifest: Dictionary, include_compiler: bool = true) -> void:
	var helper: Object = GFConfigPipelineArtifactManifest.new()
	if include_compiler:
		var compiler_fingerprint: Dictionary = GFVariantData.get_option_dictionary(manifest, "compiler_fingerprint")
		var normalized_fingerprint: Dictionary = GFVariantData.as_dictionary(helper.call(&"_normalize_compiler_fingerprint", compiler_fingerprint))
		manifest["compiler_fingerprint"] = normalized_fingerprint
		manifest["compiler_digest"] = GFVariantData.to_text(helper.call(&"_manifest_fields_digest", normalized_fingerprint))
	var digest_projection: Variant = helper.call(&"_make_digest_projection", manifest)
	manifest["manifest_digest"] = GFVariantData.to_text(helper.call(&"_manifest_fields_digest", digest_projection))


func _has_issue_kind(issues: Array, kind: String) -> bool:
	for issue_value: Variant in issues:
		if issue_value is Dictionary:
			var issue: Dictionary = issue_value
			if GFVariantData.get_option_string(issue, "kind") == kind:
				return true
	return false


# --- 内部类 ---

class _CopyPayloadSource extends GFConfigPipelineTableSource:
	@export var extra_resource: GFConfigTableColumn = null


class _CopyPayloadProfile extends GFConfigPipelineProfile:
	@export var extra_resource: GFConfigTableColumn = null
	@export var extra_values: Dictionary = {}


class _BudgetExportCopyCountingProfile extends GFConfigPipelineProfile:
	var save_copy_count: int = 0
	var access_copy_count: int = 0


	func make_save_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
		save_copy_count += 1
		return super.make_save_options(overrides)


	func make_access_options(overrides: Dictionary = {}) -> GFConfigOptionsResult:
		access_copy_count += 1
		return super.make_access_options(overrides)


class _ReaderSizeObservingLayoutStage extends GFConfigPipelineLayoutStage:
	var observed_size_bytes: int = -1


	func decode_source(
		source: GFConfigPipelineTableSource,
		read_result: Dictionary,
		options: Dictionary = {}
	) -> Dictionary:
		observed_size_bytes = GFVariantData.get_option_int(
			read_result,
			"size_bytes",
			-1
		)
		return super.decode_source(
			source,
			read_result,
			options
		)


class _ReceiptBudgetFailingLayoutStage extends GFConfigPipelineLayoutStage:
	func decode_source(
		_source: GFConfigPipelineTableSource,
		_read_result: Dictionary,
		options: Dictionary = {}
	) -> Dictionary:
		var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
		var limit: int = GFVariantData.get_option_int(
			GFVariantData.get_option_dictionary(
				budget.get_report(),
				"limits"
			),
			"max_work_units"
		)
		var _consumed: bool = budget.consume_work(limit, "test.layout")
		return { "success": false }


class _CountWriter extends GFConfigPipelineTargetStage:
	const Observer = preload("fixtures/project_export_observer.gd")


	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = _HOST_PATH
		descriptor["implementation_variant"] = "test_count"
		descriptor["configuration_key"] = ""
		return descriptor


	func write_custom_format(
		database: GFConfigDatabaseResource,
		path: String,
		_format: StringName,
		options: Dictionary
	) -> Dictionary:
		Observer.custom_writes += 1
		var preview: bool = GFVariantData.get_option_bool(options, "dry_run")
		if not preview:
			var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
			if file == null:
				return { "error_code": FileAccess.get_open_error() }
			var _stored: bool = file.store_32(database.tables[0].records.size())
			file.close()
		return {
			"error_code": OK,
			"written": not preview,
			"changed": true,
			"dry_run": preview,
		}


class _ReceiptFailingTargetStage extends GFConfigPipelineTargetStage:
	var call_count: int = 0


	func materialize_table(_table_ir: GFConfigPipelineTableIR, _options: Dictionary = {}) -> Dictionary:
		call_count += 1
		return {
			"success": false,
			"error_kind": "injected_table_target_failure",
			"error": "Injected target materialization failure.",
		}


class _ReceiptMissingIrValidationStage extends GFConfigPipelineValidationStage:
	var call_count: int = 0


	func compile_table(
		source: GFConfigPipelineTableSource,
		layout_result: Dictionary,
		options: Dictionary = {}
	) -> Dictionary:
		call_count += 1
		var result: Dictionary = super.compile_table(
			source,
			layout_result,
			options
		)
		var _removed: bool = result.erase("ir")
		return result


class _BudgetCloneCountingSchema extends GFConfigTableSchema:
	var clone_count: int = 0

	func duplicate_schema(options: Dictionary = {}) -> GFConfigTableSchema:
		clone_count += 1
		return super.duplicate_schema(options)


class _BudgetTestLayoutStage extends GFConfigPipelineLayoutStage:
	var payload: Variant = null

	func decode_source(
		_source: GFConfigPipelineTableSource,
		_read_result: Dictionary,
		_options: Dictionary = {}
	) -> Dictionary:
		return {
			"success": true,
			"data": payload,
			"row_locations": [],
		}


class _BudgetCountingValidationStage extends GFConfigPipelineValidationStage:
	var call_count: int = 0

	func compile_table(
		source: GFConfigPipelineTableSource,
		layout_result: Dictionary,
		options: Dictionary = {}
	) -> Dictionary:
		call_count += 1
		return super.compile_table(
			source,
			layout_result,
			options
		)


class _ArrayCellLayoutStage extends GFConfigPipelineLayoutStage:

	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = _HOST_PATH
		return descriptor


	func decode_source(
		source: GFConfigPipelineTableSource,
		read_result: Dictionary,
		options: Dictionary = {}
	) -> Dictionary:
		var result: Dictionary = super.decode_source(
			source,
			read_result,
			options
		)
		if not GFVariantData.get_option_bool(result, "success"):
			return result
		# 仅作为项目数组单元格语法的测试适配，不改写内置 Layout 的来源映射。
		var records: Array = GFVariantData.get_option_array(result, "data")
		for record_value: Variant in records:
			if not (record_value is Dictionary):
				continue
			var record: Dictionary = record_value
			if not record.has("item_ids"):
				continue
			var cell: String = GFVariantData.get_option_string(record, "item_ids")
			var parsed: Variant = JSON.parse_string(cell)
			if parsed is Array:
				record["item_ids"] = parsed
		result["data"] = records
		return result


class _HostPipeline extends GFConfigPipeline:
	const Observer = preload("fixtures/project_export_observer.gd")

	func get_implementation_descriptor() -> Dictionary:
		return { "implementation_path": _HOST_PATH }


class _ObstructManifestPipeline extends _HostPipeline:
	var parent_file: String = ""
	var database_file: String = ""

	func generate_access(
		database: GFConfigDatabaseResource,
		output_path: String,
		access_class_name: String = "GFConfigAccess",
		provider_accessor: String = "null",
		options: Dictionary = {}
	) -> Dictionary:
		var result: Dictionary = super.generate_access(
			database,
			output_path,
			access_class_name,
			provider_accessor,
			options
		)
		if GFVariantData.get_option_bool(result, "success") and not GFVariantData.get_option_bool(options, "dry_run"):
			Observer.saw_both_outputs = FileAccess.file_exists(database_file) and FileAccess.file_exists(output_path)
			var blocker: FileAccess = FileAccess.open(parent_file, FileAccess.WRITE)
			if blocker != null:
				blocker.close()
		return result


class _FailingAccessCommitPipeline extends _HostPipeline:

	func generate_access(
		database: GFConfigDatabaseResource,
		output_path: String,
		access_class_name: String = "GFConfigAccess",
		provider_accessor: String = "null",
		options: Dictionary = {}
	) -> Dictionary:
		if GFVariantData.get_option_bool(options, "dry_run"):
			return super.generate_access(
				database,
				output_path,
				access_class_name,
				provider_accessor,
				options
			)
		Observer.actual_scan_filesystem = GFVariantData.get_option_bool(
			options,
			"scan_filesystem",
			true
		)
		return {
			"success": false,
			"path": output_path,
			"class_name": access_class_name,
			"error_code": ERR_CANT_CREATE,
			"error": "injected access commit failure",
		}


class _ScanCountingPipeline extends _HostPipeline:

	func _scan_filesystem_if_needed(scan_filesystem: bool) -> void:
		if scan_filesystem:
			Observer.scans += 1


class _HostCommitStage extends GFConfigPipelineCommitStage:
	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = super.get_stage_descriptor()
		descriptor["implementation_path"] = _HOST_PATH
		return descriptor


class _RecoveryReportingCommitStage extends _HostCommitStage:
	var cleanup_failed: bool = false


	func begin(_paths: PackedStringArray, _options: Dictionary = {}) -> Dictionary:
		return {
			"ok": true,
			"format": "gf.artifact_write.transaction",
			"state": "open",
			"transaction_token": "opaque-test-token",
		}


	func complete(transaction: Dictionary) -> Dictionary:
		if cleanup_failed:
			return { "ok": true }
		cleanup_failed = true
		return {
			"ok": false,
			"status": &"cleanup_failed",
			"restored_paths": PackedStringArray(),
			"failed_paths": PackedStringArray(),
			"issues": PackedStringArray(["injected cleanup failure"]),
			"recovery_required": true,
			"recovery_action": GFArtifactWriteTransaction.RECOVERY_ACTION_COMPLETE,
			"recovery_transaction": transaction.duplicate(true),
		}


class _BeginRecoveryReportingCommitStage extends _HostCommitStage:
	func begin(_paths: PackedStringArray, _options: Dictionary = {}) -> Dictionary:
		var recovery_transaction: Dictionary = {
			"ok": true,
			"format": "gf.artifact_write.transaction",
			"state": "open",
			"transaction_token": "opaque-begin-recovery-token",
		}
		return {
			"ok": false,
			"state": "failed",
			"issues": PackedStringArray(["injected begin cleanup failure"]),
			"recovery_required": true,
			"recovery_action": GFArtifactWriteTransaction.RECOVERY_ACTION_COMPLETE,
			"recovery_transaction": recovery_transaction,
		}


	func complete(_transaction: Dictionary) -> Dictionary:
		return { "ok": true }


func test_xlsx_export_fingerprints_the_selected_archive_reader() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.sources = [_make_work_budget_source("items", "unused")]
	profile.sources[0].schema = _make_item_schema()
	profile.output_path = _track_path("user://gf-output/reader-" + GFUuid.generate_v4() + ".json")
	var manifest_path: String = _track_path(profile.output_path + ".manifest.json")
	var source: GFConfigPipelineTableSource = profile.sources[0]
	source.source_format = GFConfigPipelineTableSource.FORMAT_XLSX
	source.parse_options = { "sheet_name": "items" }
	source.source_path = _write_xlsx(
		"user://gf-author/gf_pipeline_reader_%d.xlsx" % Time.get_ticks_usec(),
		"items",
		[
			PackedStringArray(
				[
					"id",
					"name",
					"power",
				]
			),
			PackedStringArray(
				[
					"1",
					"Potion",
					"2",
				]
			),
		]
	)
	var artifact_sha: String = ""
	var compiler_digests: Dictionary = {}
	for kind: String in [
		"file_a",
		"file_b",
		"inline_a",
		"inline_b",
		"file_a",
	]:
		var implementation: String = ('extends "res://addons/gf/extensions/archive/runtime/gf_bounded_zip_support.gd"\n' + 'static var opened: String = ""\n' + 'static func open_archive(path: String, limits: Dictionary = {}, identity: Dictionary = {}) -> Dictionary:\n' + '\topened = "%s"\n' % kind + '\treturn super.open_archive(path, limits, identity)\n')
		var reader: Script
		var file_path: String = ""
		if kind.begins_with("file"):
			file_path = _write_text(
				source.source_path.get_basename() + kind + ".gd",
				implementation
			)
			reader = ResourceLoader.load(
				file_path,
				"Script",
				ResourceLoader.CACHE_MODE_IGNORE
			) as Script
		else:
			var transient: GDScript = GDScript.new()
			transient.source_code = implementation
			assert_eq(
				transient.reload(),
				OK
			)
			reader = transient
		assert_not_null(reader)
		if reader == null:
			break
		var layout: GFConfigPipelineLayoutStage = GFConfigPipelineLayoutStage.new(reader)
		var pipe: GFConfigPipeline = GFConfigPipeline.new().configure_stages(null, layout)
		var compiled: Dictionary = pipe.export_profile(
			profile,
			{ "manifest_path": manifest_path }
		)
		assert_true(
			GFVariantData.get_option_bool(compiled, "success"),
			str(compiled.error)
		)
		if not compiled.success:
			break
		assert_eq(
			str(reader.get("opened")),
			kind
		)
		var manifest: Dictionary = compiled.manifest
		var digest: String = FileAccess.get_sha256(profile.output_path)
		if artifact_sha.is_empty():
			artifact_sha = digest
		assert_eq(digest, artifact_sha)
		var compiler_sha: String = manifest.compiler_digest
		if compiler_digests.has(kind):
			assert_eq(
				compiler_sha,
				str(compiler_digests[kind])
			)
		else:
			assert_false(compiler_sha in compiler_digests.values())
			compiler_digests[kind] = compiler_sha
		var recorded_layout: Dictionary = {}
		for stage: Dictionary in manifest.compiler_fingerprint.stage_entries:
			if stage.id == GFConfigPipelineLayoutStage.STAGE_ID:
				recorded_layout = stage
		assert_false(recorded_layout.is_empty())
		var dependencies: Array = GFVariantData.get_option_array(recorded_layout, "implementation_dependencies")
		if file_path.is_empty():
			assert_eq(
				GFVariantData.get_option_string(recorded_layout, "implementation_variant"),
				"sha256:" + implementation.sha256_text()
			)
		else:
			var backend_digest: String = ""
			for entry: Dictionary in dependencies:
				if entry.path == file_path:
					backend_digest = entry.sha256
			assert_eq(
				backend_digest,
				FileAccess.get_sha256(file_path)
			)
	assert_eq(
		compiler_digests.size(),
		4
	)


func test_export_validates_the_effective_strict_row_width_policy() -> void:
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,note\n1,Sword\n")
	source.schema = _make_item_schema()
	var note: GFConfigTableColumn = GFConfigTableColumn.new()
	note.field_name = &"note"
	note.value_type = GFConfigTableColumn.ValueType.STRING
	source.schema.columns[2] = note
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.profile_id = &"strict_cache"
	profile.sources = [source]
	var prefix: String = "user://gf-author/gf-strict-cache-" + GFUuid.generate_v4()
	profile.output_path = _track_path("user://gf-output/" + prefix.get_file() + ".json")
	var path: String = _track_path(prefix + ".tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var options: Dictionary = { "write_manifest": true, "manifest_path": _track_path(profile.output_path + ".manifest.json") }
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	assert_true(
		GFVariantData.get_option_bool(
			runner.export_profile_path(path, options),
			"success"
		)
	)
	options["strict"] = true
	var incremental: Dictionary = runner.export_profile_path(path, options)
	var full: Dictionary = runner.export_profile_path(
		path,
		options.merged(
			{ "write_manifest": false },
			true
		)
	)
	for attempt: Dictionary in [incremental, full]:
		assert_false(GFVariantData.get_option_bool(attempt, "success"))
		var issues: Array = GFVariantData.get_option_array(
			GFVariantData.get_option_dictionary(attempt, "report"),
			"issues"
		)
		assert_eq(
			issues.size(),
			1
		)
		if issues.size() == 1:
			var issue: Dictionary = issues[0]
			assert_string_contains(
				GFVariantData.get_option_string(issue, "message"),
				"row_missing_cells"
			)
			assert_eq(
				GFVariantData.get_option_int(issue, "line"),
				2
			)
			assert_eq(
				GFVariantData.get_option_int(issue, "column"),
				3
			)
	options["parse_options"] = { "strict_row_width": false }
	assert_true(
		GFVariantData.get_option_bool(
			runner.export_profile_path(path, options),
			"success"
		)
	)
	options["strict"] = false
	options["parse_options"] = { "strict_row_width": true }
	assert_false(
		GFVariantData.get_option_bool(
			runner.export_profile_path(path, options),
			"success"
		)
	)


func test_project_profile_compiles_each_consumer_once_with_project_validation() -> void:
	const ProjectProfile = preload("fixtures/project_export_profile.gd")
	const Reader = preload("fixtures/project_export_reader.gd")
	const Rule = preload("fixtures/project_export_rule.gd")
	var profile: GFConfigPipelineProfile = ProjectProfile.new()
	profile.profile_id = &"project_items"
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	source.schema.record_validation_rules = [Rule.new()]
	profile.sources = [source]
	var folder: String = "user://gf-project-export-" + GFUuid.generate_v4()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = folder
	assert_eq(
		DirAccess.make_dir_recursive_absolute(folder),
		OK
	)
	for id: String in ["client", "server"]:
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = StringName(id)
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": ["id", "name"] if id == "client" else [
				"id",
				"name",
				"power",
			],
		}
		target.output_format = &"names" if id == "client" else &"resource"
		target.output_path = _track_path(folder.path_join(id + (".txt" if id == "client" else ".tres")))
		profile.consumer_targets.append(target)
	var code_path: String = _track_path(folder.path_join("tables.js"))
	profile.consumer_targets[0].access_output_path = code_path
	var path: String = _track_path(folder + ".project.tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var args: PackedStringArray = [
		"--profile",
		path,
		"--operation",
		"export",
		"--targets",
		"client,server",
	]
	var preview: PackedStringArray = args.duplicate()
	var _added: bool = preview.append("--dry-run")
	Reader.reads = 0
	assert_true(
		GFVariantData.get_option_bool(
			_call_command(preview),
			"success"
		)
	)
	assert_eq(Reader.reads, 2)
	assert_false(FileAccess.file_exists(profile.consumer_targets[0].output_path))
	assert_false(FileAccess.file_exists(profile.consumer_targets[1].output_path))
	assert_false(FileAccess.file_exists(code_path))
	Reader.reads = 0
	var exported: Dictionary = _call_command(args)
	assert_true(
		GFVariantData.get_option_bool(exported, "success"),
		str(exported.get("error"))
	)
	assert_eq(Reader.reads, 2)
	assert_string_contains(
		FileAccess.get_file_as_string(code_path),
		"// @generated_by project.items " + code_path + "\nexport const tables = [\"items\"];"
	)
	var client: String = profile.consumer_targets[0].output_path
	var server: String = profile.consumer_targets[1].output_path
	assert_eq(
		FileAccess.get_file_as_string(client),
		"# project.names\nSword\n"
	)
	var runtime_data: GFConfigDatabaseResource = _load_database_resource(server)
	assert_not_null(runtime_data)
	if runtime_data != null:
		assert_eq(
			GFVariantData.get_option_int(
				runtime_data.tables[0].records[0],
				"id"
			),
			7
		)
		assert_eq(
			GFVariantData.get_option_float(
				runtime_data.tables[0].records[0],
				"power"
			),
			3.0
		)
	var names_hash: String = FileAccess.get_sha256(client)
	var code_hash: String = FileAccess.get_sha256(code_path)
	for ids: String in [
		"server",
		"client",
		"server,client",
	]:
		var selected: PackedStringArray = args.duplicate()
		selected[-1] = ids
		Reader.reads = 0
		var repeated: Dictionary = _call_command(selected)
		assert_true(
			GFVariantData.get_option_bool(repeated, "success"),
			str(repeated.get("error"))
		)
		assert_eq(
			Reader.reads,
			ids.split(",").size(),
			ids
		)
		assert_eq(
			FileAccess.get_sha256(client),
			names_hash,
			ids
		)
		assert_eq(
			FileAccess.get_sha256(code_path),
			code_hash,
			ids
		)
		# 文本资源的局部子资源编号由引擎分配，以实际冷读记录和投影身份核对结果。
		var fresh: GFConfigDatabaseResource = ResourceLoader.load(
			server,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		assert_not_null(fresh)
		if fresh != null and runtime_data != null:
			assert_eq(
				fresh.get_table_resource(&"items").records,
				runtime_data.get_table_resource(&"items").records,
				ids
			)
			assert_eq(
				GFVariantData.get_option_string(fresh.metadata, "consumer_target"),
				"server"
			)
	var incremental_args: PackedStringArray = args.duplicate()
	var _incremental: bool = incremental_args.append("--write-manifest")
	assert_true(
		GFVariantData.get_option_bool(
			_call_command(incremental_args),
			"success"
		)
	)
	Reader.reads = 0
	var cached: Dictionary = _call_command(incremental_args)
	assert_true(GFVariantData.get_option_bool(cached, "success"))
	assert_eq(Reader.reads, 2)
	var client_hash: String = FileAccess.get_sha256(client)
	var server_hash: String = FileAccess.get_sha256(server)
	assert_eq(
		DirAccess.remove_absolute(client),
		OK
	)
	var partial: Dictionary = _call_command(incremental_args)
	assert_true(GFVariantData.get_option_bool(partial, "success"))
	var _partial_targets: Dictionary = GFVariantData.get_option_dictionary(
		GFVariantData.get_option_dictionary(partial, "runner_result"),
		"targets"
	)
	assert_eq(
		FileAccess.get_sha256(server),
		server_hash
	)
	assert_eq(
		FileAccess.get_sha256(client),
		client_hash
	)
	var _rewritten: String = _write_text(source.source_path, "id,name,power\n7,Retired,3\n")
	var rejected: Dictionary = _call_command(args)
	assert_false(GFVariantData.get_option_bool(rejected, "success"))
	var report: Dictionary = GFVariantData.get_option_dictionary(
		GFVariantData.get_option_dictionary(rejected, "runner_result"),
		"report"
	)
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	assert_true(_has_issue_kind(issues, "project_retired_item"))
	if not issues.is_empty():
		var issue: Dictionary = issues[0]
		assert_eq(
			GFVariantData.get_option_string_name(issue, "table_name"),
			&"items"
		)
		assert_eq(
			GFVariantData.get_option_int(issue, "line"),
			2
		)
	assert_eq(
		FileAccess.get_sha256(client),
		client_hash
	)
	assert_eq(
		FileAccess.get_sha256(server),
		server_hash
	)
	assert_false(FileAccess.file_exists(folder.path_join("current.json")))
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	for file_path: String in [
		code_path,
		client,
		server,
		path,
		helper.get_default_manifest_path(client),
		helper.get_default_manifest_path(server),
	]:
		assert_eq(
			DirAccess.remove_absolute(file_path),
			OK
		)
	assert_eq(
		DirAccess.remove_absolute(folder),
		OK
	)


func test_native_values_and_target_failure_stay_in_the_project_export_directory() -> void:
	var root: String = "user://gf-native-exports-" + GFUuid.generate_v4()
	assert_eq(
		DirAccess.make_dir_recursive_absolute(root),
		OK
	)
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n1,Sword,2\n")
	source.schema = _make_item_schema()
	var bounds: GFConfigTableColumn = _make_column(&"bounds", GFConfigTableColumn.ValueType.ANY)
	bounds.required = false
	bounds.default_value = Rect2(
		1,
		2,
		3,
		4
	)
	source.schema.columns.append(bounds)
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = root
	profile.sources = [source]
	for id: String in ["client", "server"]:
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = StringName(id)
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": [
				"id",
				"name",
				"power",
				"bounds",
			],
		}
		target.output_path = root.path_join(id + ".tres")
		profile.consumer_targets.append(target)
	var pipe: GFConfigPipeline = profile.create_pipeline()
	var first: Dictionary = pipe.export_profile(profile)
	assert_true(
		GFVariantData.get_option_bool(first, "success"),
		str(first.get("error"))
	)
	for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
		var db: GFConfigDatabaseResource = _load_database_resource(target.output_path)
		assert_not_null(db)
		if db != null:
			var value: Variant = db.tables[0].records[0].get("bounds")
			assert_true(value is Rect2)
			if value is Rect2:
				var actual: Rect2 = value
				assert_eq(
					actual,
					Rect2(
						1,
						2,
						3,
						4
					)
				)
	var server: GFConfigPipelineConsumerTarget = profile.consumer_targets[1]
	var server_resource: String = server.output_path
	server.output_format = &"json"
	server.output_path = root.path_join("server.json")
	var failed: Dictionary = pipe.export_profile(profile)
	assert_false(GFVariantData.get_option_bool(failed, "success"))
	assert_eq(
		GFVariantData.get_option_string(failed, "failed_target"),
		"server"
	)
	assert_false(FileAccess.file_exists(server.output_path))
	assert_true(FileAccess.file_exists(server_resource))
	server.output_path = profile.consumer_targets[0].output_path
	assert_false(
		GFVariantData.get_option_bool(
			pipe.export_profile(profile),
			"success"
		)
	)
	assert_eq(
		DirAccess.remove_absolute(profile.consumer_targets[0].output_path),
		OK
	)
	assert_eq(
		DirAccess.remove_absolute(server_resource),
		OK
	)
	assert_eq(
		DirAccess.remove_absolute(root),
		OK
	)


func test_selectors_share_author_validation_and_project_policy() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.sources = _make_array_reference_sources("author_policy", false)
	var consumer: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	consumer.target_id = &"client"
	consumer.root_tables = ["owners"]
	consumer.visible_fields = {
		"owners": ["owner_key"],
	}
	consumer.output_path = _track_path("user://gf-output/author-policy-" + GFUuid.generate_v4() + ".tres")
	profile.consumer_targets = [consumer]
	for selector: Dictionary in [
		{ "target": "client" },
		{ "targets": "client" },
	]:
		var options: Dictionary = selector.merged({ "dry_run": true })
		var pipeline: GFConfigPipeline = profile.create_pipeline()
		var blocked: Dictionary = pipeline.export_profile(profile, options)

		assert_false(GFVariantData.get_option_bool(blocked, "success"))
		assert_true(
			_has_issue_kind(
				GFVariantData.get_option_array(
					GFVariantData.get_option_dictionary(blocked, "report"),
					"issues"
				),
				"missing_reference"
			)
		)
		options["author_validation_policy"] = "report"
		var allowed: Dictionary = pipeline.export_profile(profile, options)

		assert_true(GFVariantData.get_option_bool(allowed, "success"))
		var report: Dictionary = GFVariantData.get_option_dictionary(allowed, "report")
		assert_gt(
			GFVariantData.get_option_int(report, "warning_count"),
			0
		)
		assert_true(
			_has_issue_kind(
				GFVariantData.get_option_array(report, "issues"),
				"missing_reference"
			)
		)
		options["author_validation_policy"] = "block"
		options["validate_database"] = false
		assert_true(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		consumer.visible_fields = {
			"owners": ["owner_key", "item_ids"],
			"items": ["code"],
		}
		assert_false(
			GFVariantData.get_option_bool(
				pipeline.export_profile(profile, options),
				"success"
			)
		)
		consumer.visible_fields = {
			"owners": ["owner_key"],
		}


func test_background_custom_writer_cannot_redirect_an_unauthorized_file_to_staging() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var profile: GFConfigPipelineProfile = preload("fixtures/project_export_profile.gd").new()
	profile.sources = [_make_work_budget_source("items", "id,name,power\n7,Sword,3\n")]
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.output_path = _track_path(profile.generated_root.path_join(GFUuid.generate_v4() + ".txt"))
	profile.save_options = {
		"output_format": &"names",
		"allowed_roots": ["user://gf-output/restricted"],
	}
	var path: String = _track_path("user://" + GFUuid.generate_v4() + ".tres")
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
			]
		)
	)
	var result: Dictionary = {}
	var deadline: int = Time.get_ticks_msec() + 30000
	while result.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		result = job.poll()
	assert_false(result.is_empty())
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_false(FileAccess.file_exists(profile.output_path))
	var log_text: String = FileAccess.get_file_as_string(job.directory.path_join("worker.log"))
	assert_true(
		log_text.contains("config_pipeline.outside_allowed_roots"),
		log_text
	)
	assert_true(
		log_text.contains(profile.output_path),
		log_text
	)


func test_background_job_delivers_and_recovers_in_its_host() -> void:
	for single: bool in [false, true]:
		await _check_background_job_delivery_and_recovery(single)


func _check_background_job_delivery_and_recovery(single: bool) -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	const Session = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_session.gd")
	const Commit = preload("fixtures/project_export_commit.gd")
	var profile: GFConfigPipelineProfile = preload("fixtures/project_export_profile.gd").new()
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	profile.sources = [source]
	var folder: String = "user://config-job-owner-" + GFUuid.generate_v4()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = folder
	profile.save_options = {
		"allowed_roots": [folder],
	}
	assert_eq(
		DirAccess.make_dir_recursive_absolute(folder),
		OK
	)
	var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	target.target_id = &"client"
	target.root_tables = ["items"]
	target.visible_fields = {
		"items": ["id", "name"],
	}
	target.output_format = &"names"
	target.output_path = _track_path(folder.path_join("client.txt"))
	target.access_output_path = _track_path(folder.path_join("access.js"))
	profile.consumer_targets = [target]
	var path: String = _track_path(folder + ".profile.tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var arguments: PackedStringArray = [
		"--profile",
		path,
		"--operation",
		"export",
		"--write-manifest",
	]
	if single:
		arguments.append_array(["--target", "client"])
	assert_true(
		GFVariantData.get_option_bool(
			_call_command(arguments),
			"success"
		)
	)
	var baseline: String = FileAccess.get_sha256(target.output_path)
	var accessor_sha: String = FileAccess.get_sha256(target.access_output_path)
	var _rewritten: String = _write_text(source.source_path, "id,name,power\n7,Axe,4\n")
	var job: Job = Job.new()
	assert_true(job.start(arguments))
	var deadline: int = Time.get_ticks_msec() + 30000
	while OS.is_process_running(job.pid) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	assert_eq(
		FileAccess.get_sha256(target.output_path),
		baseline
	)
	Commit.fail_next_cleanup = true
	var result: Dictionary = job.poll()
	Commit.fail_next_cleanup = false
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		Commit.last_completion_pid,
		OS.get_process_id()
	)
	var conflicting: Job = Job.new()
	assert_true(conflicting.start(arguments))
	assert_eq(conflicting.pid, -1)
	assert_eq(
		GFVariantData.get_option_string(
			conflicting.poll(),
			"error"
		),
		"export_recovery_required"
	)
	var foreground: Session = Session.new()
	assert_true(foreground.load_profile(path))
	var before_foreground: String = FileAccess.get_sha256(target.output_path)
	var refused: Dictionary = foreground.run_operation(
		"export",
		{ "write_manifest": true }
	)
	assert_false(GFVariantData.get_option_bool(refused, "success"))
	assert_eq(
		GFVariantData.get_option_string(refused, "error"),
		"export_recovery_required"
	)
	assert_eq(
		FileAccess.get_sha256(target.output_path),
		before_foreground
	)
	var run: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
	var receipt: Dictionary = GFVariantData.get_option_dictionary(run, "export_result")
	var deliveries: Dictionary = GFVariantData.get_option_dictionary(run, "targets")
	var delivery: Dictionary = run if single else GFVariantData.get_option_dictionary(deliveries, "client")
	assert_eq(
		GFVariantData.get_option_string(result, "error"),
		"cleanup_failed"
	)
	assert_true(GFVariantData.get_option_bool(receipt, "recovery_required"))
	assert_eq(
		GFVariantData.get_option_string(receipt, "recovery_action"),
		"complete"
	)
	assert_eq(
		GFVariantData.get_option_string(run, "failed_target"),
		"client"
	)
	if not single:
		assert_false(GFVariantData.get_option_bool(delivery, "success"))
	assert_true(GFVariantData.get_option_bool(delivery, "written"))
	var copied: PackedStringArray = GFVariantData.get_option_packed_string_array(receipt, "written_paths")
	assert_has(copied, target.output_path)
	assert_false(copied.has(target.access_output_path))
	var database_report: Dictionary = GFVariantData.get_option_dictionary(delivery, "save_result")
	var accessor_report: Dictionary = GFVariantData.get_option_dictionary(delivery, "access_result")
	assert_true(GFVariantData.get_option_bool(database_report, "written"))
	assert_eq(
		GFVariantData.get_option_string(database_report, "status"),
		"written"
	)
	assert_false(GFVariantData.get_option_bool(accessor_report, "written"))
	assert_eq(
		GFVariantData.get_option_string(accessor_report, "status"),
		"unchanged"
	)
	assert_ne(
		FileAccess.get_sha256(target.output_path),
		baseline
	)
	assert_eq(
		FileAccess.get_sha256(target.access_output_path),
		accessor_sha
	)
	assert_string_contains(
		FileAccess.get_file_as_string(target.output_path),
		"Axe"
	)
	var original: Dictionary = GFVariantData.get_option_dictionary(receipt, "recovery_transaction").duplicate(true)
	Commit.fail_next_cleanup = true
	var retried: Dictionary = GFConfigPipeline.recover_export(original)
	Commit.fail_next_cleanup = false
	assert_true(GFVariantData.get_option_bool(retried, "recovery_required"))
	var _redacted: bool = retried.erase("recovery_transaction")
	retried["recovery_action"] = "rollback"
	var session: Session = Session.new()
	assert_true(session.load_profile(path))
	session.adopt_export_result(
		result,
		{},
		job._delivery.owner
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"recovery_required"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			session.get_admission_report(true),
			"success"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_admission_report(true),
			"success"
		)
	)
	assert_string_contains(
		FileAccess.get_file_as_string(target.output_path),
		"Axe"
	)
	assert_eq(
		FileAccess.get_sha256(target.output_path),
		before_foreground
	)
	var refreshed: Dictionary = _call_command(
		[
			"--profile",
			path,
			"--target",
			"client",
			"--write-manifest",
		]
	)
	assert_true(GFVariantData.get_option_bool(refreshed, "success"))
	var manifest: String = GFConfigPipelineArtifactManifest.new().get_default_manifest_path(target.output_path)
	for file: String in [
		manifest,
		target.output_path,
		target.access_output_path,
		path,
	]:
		var _file_removed: Error = DirAccess.remove_absolute(file)
	var _removed: Error = DirAccess.remove_absolute(folder)


func test_rollback_blocks_overlapping_writers_until_original_host_recovers() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	const Session = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_session.gd")
	const Commit = preload("fixtures/project_export_commit.gd")
	var folder: String = "user://config-recovery-" + GFUuid.generate_v4()
	assert_eq(
		DirAccess.make_dir_recursive_absolute(folder),
		OK
	)
	var profile: GFConfigPipelineProfile = preload("fixtures/project_export_profile.gd").new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = folder
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	profile.sources = [source]
	var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	target.target_id = &"client"
	target.root_tables = ["items"]
	target.visible_fields = {
		"items": ["id", "name"],
	}
	target.output_format = &"json"
	target.output_path = _track_path(folder.path_join("client.json"))
	profile.consumer_targets = [target]
	var path: String = _track_path(folder + ".targets.tres")
	assert_eq(
		ResourceSaver.save(profile, path),
		OK
	)
	var plain: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	plain.input_roots = ["user://gf-author"]
	plain.generated_root = folder
	plain.sources = [source]
	plain.output_path = folder.path_join("./client.json")
	var plain_path: String = _track_path(folder + ".plain.tres")
	assert_eq(
		ResourceSaver.save(plain, plain_path),
		OK
	)
	var args: PackedStringArray = [
		"--profile",
		path,
		"--operation",
		"export",
		"--write-manifest",
	]
	var manifest: String = _track_path(GFConfigPipelineArtifactManifest.new().get_default_manifest_path(target.output_path))
	assert_true(
		GFVariantData.get_option_bool(
			_call_command(args),
			"success"
		)
	)
	assert_string_contains(
		FileAccess.get_file_as_string(target.output_path),
		"Sword"
	)
	var healthy: String = FileAccess.get_sha256(target.output_path)
	var _axe: String = _write_text(source.source_path, "id,name,power\n7,Axe,4\n")
	var job: Job = Job.new()
	assert_true(job.start(args))
	var deadline: int = Time.get_ticks_msec() + 30000
	while OS.is_process_running(job.pid) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	Commit.obstruct_destination = target.output_path
	var result: Dictionary = job.poll()
	# 事务取快照后路径变成了目录，宿主应在复制前拒绝交付，并报告受阻的回滚。
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		GFVariantData.get_option_string(result, "error"),
		"rollback_preflight_failed"
	)
	Commit.obstruct_destination = ""
	var runner: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
	var recovery_report: Dictionary = GFVariantData.get_option_dictionary(runner, "export_result")
	assert_eq(
		GFVariantData.get_option_string(runner, "failed_target"),
		"client"
	)
	assert_eq(
		FileAccess.get_sha256(target.output_path + ".held"),
		healthy
	)
	assert_true(
		GFVariantData.get_option_bool(recovery_report, "recovery_required"),
		str(result.get("error"))
	)
	assert_eq(
		GFVariantData.get_option_string(recovery_report, "recovery_action"),
		"rollback"
	)
	if not DirAccess.dir_exists_absolute(target.output_path):
		return
	var retry: Dictionary = GFConfigPipeline.recover_export(GFVariantData.get_option_dictionary(recovery_report, "recovery_transaction"))
	assert_false(GFVariantData.get_option_bool(retry, "ok"))
	assert_true(GFVariantData.get_option_bool(retry, "recovery_required"))
	var _redacted: bool = retry.erase("recovery_transaction")
	assert_eq(
		DirAccess.remove_absolute(target.output_path),
		OK
	)
	assert_eq(
		DirAccess.rename_absolute(
			target.output_path + ".held",
			target.output_path
		),
		OK
	)
	var other_job: Job = Job.new()
	assert_true(other_job.start(args))
	assert_eq(other_job.pid, -1)
	assert_eq(
		GFVariantData.get_option_string(
			other_job.poll(),
			"error"
		),
		"export_recovery_required"
	)
	var _bow: String = _write_text(source.source_path, "id,name,power\n7,Bow,5\n")
	var foreground: Session = Session.new()
	assert_true(foreground.load_profile(plain_path))
	var blocked: Dictionary = foreground.run_operation("export", {})
	assert_false(GFVariantData.get_option_bool(blocked, "success"))
	assert_eq(
		GFVariantData.get_option_string(blocked, "error"),
		"export_recovery_required"
	)
	var pipeline: GFConfigPipeline = plain.create_pipeline()
	assert_eq(
		GFVariantData.get_option_string(
			pipeline.export_profile(plain),
			"error"
		),
		"export_recovery_required"
	)
	assert_eq(
		GFConfigAccessGenerator.new().save_source(manifest, "blocked"),
		ERR_BUSY
	)
	var manifest_hash: String = FileAccess.get_sha256(manifest)
	var manifest_write: Dictionary = GFConfigPipelineArtifactManifest.new().save_manifest(manifest, {})
	assert_eq(
		GFVariantData.get_option_int(manifest_write, "error_code"),
		ERR_BUSY
	)
	assert_eq(
		FileAccess.get_sha256(manifest),
		manifest_hash
	)
	var other: String = _track_path(folder.path_join("independent.json"))
	assert_true(
		GFVariantData.get_option_bool(
			pipeline.export_profile(
				plain,
				{ "output_path": other }
			),
			"success"
		)
	)
	assert_string_contains(
		FileAccess.get_file_as_string(other),
		"Bow"
	)
	assert_eq(
		FileAccess.get_sha256(target.output_path),
		healthy
	)
	assert_true(
		GFVariantData.get_option_bool(
			foreground.get_state(),
			"recovery_required"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			foreground.recover(),
			"ok"
		)
	)
	assert_eq(
		FileAccess.get_sha256(target.output_path),
		healthy
	)
	var allowed: Dictionary = foreground.run_operation("export", {})
	assert_true(
		GFVariantData.get_option_bool(allowed, "success"),
		str(allowed.get("error"))
	)
	assert_string_contains(
		FileAccess.get_file_as_string(target.output_path),
		"Bow"
	)
	for file: String in [
		other,
		manifest,
		plain_path,
		path,
		target.output_path,
	]:
		var _removed: Error = DirAccess.remove_absolute(file)
	var _folder_removed: Error = DirAccess.remove_absolute(folder)


class CountingExportDelivery extends "res://addons/gf/tools/config_pipeline/editor/gf_config_export_delivery.gd":
	var requests: int = 0


	func _request_resource_scan() -> void:
		requests += 1


func test_background_poll_only_scans_changed_project_files_when_enabled() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	profile.sources = [source]
	var folder: String = "res://tests/gf_core/generated/scan-" + GFUuid.generate_v4()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = folder
	var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	target.target_id = &"client"
	target.root_tables = ["items"]
	target.visible_fields = {
		"items": ["id", "name"],
	}
	target.output_path = _track_path(folder.path_join("client.json"))
	profile.consumer_targets = [target]
	var profile_path: String = _track_path("user://scan-profile-" + GFUuid.generate_v4() + ".tres")
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK
	)
	for phase: String in [
		"preview",
		"disabled",
		"changed",
		"unchanged",
	]:
		var arguments: PackedStringArray = [
			"--profile",
			profile_path,
			"--operation",
			"export",
		]
		if phase == "preview":
			var _added: bool = arguments.append("--dry-run")
		elif phase == "disabled":
			var _added: bool = arguments.append("--no-scan-filesystem")
		elif phase == "changed":
			var _rewritten: String = _write_text(source.source_path, "id,name,power\n7,Axe,4\n")
		var job: Job = Job.new()
		var delivery: CountingExportDelivery = CountingExportDelivery.new()
		job._delivery = delivery
		assert_true(job.start(arguments))
		var result: Dictionary = {}
		var deadline: int = Time.get_ticks_msec() + 30000
		while result.is_empty() and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
			result = job.poll()
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			phase + str(result.get("error", ""))
		)
		assert_eq(
			delivery.requests,
			1 if phase == "changed" else 0,
			phase
		)
		assert_true(
			GFVariantData.get_option_bool(
				job.poll(),
				"success"
			)
		)
		assert_eq(
			delivery.requests,
			1 if phase == "changed" else 0,
			phase + " repeated poll"
		)
	var _removed_file: Error = DirAccess.remove_absolute(target.output_path)
	var _removed_folder: Error = DirAccess.remove_absolute(folder)


func test_export_rebuilds_shared_output_for_each_effective_consumer() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	profile.sources = [source]
	profile.default_consumer_target = &"client"
	var prefix: String = "user://gf-author/consumer-cache-" + GFUuid.generate_v4()
	var shared_output: String = _track_path("user://gf-output/" + prefix.get_file() + ".json")
	var profile_path: String = _track_path(prefix + ".tres")
	var options: Dictionary = {
		"output_path": shared_output,
		"manifest_path": _track_path("user://gf-output/" + prefix.get_file() + ".manifest.json"),
		"write_manifest": true,
	}
	for id: String in ["client", "server"]:
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = StringName(id)
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": [
				"id",
				"name",
				"power",
			] if id == "server" else ["id", "name"],
		}
		target.output_format = &"json"
		target.output_path = "user://gf-output/" + prefix.get_file() + "-" + id + ".json"
		profile.consumer_targets.append(target)
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK
	)
	var helper: GFConfigPipelineArtifactManifest = GFConfigPipelineArtifactManifest.new()
	var ambiguous: Dictionary = helper.make_manifest(
		profile_path,
		profile,
		options
	)
	var scan: Dictionary = ambiguous.scan_report
	assert_false(GFVariantData.get_option_bool(scan, "success"))
	assert_eq(
		GFVariantData.get_option_string(ambiguous, "options_digest"),
		""
	)
	var digests: Dictionary[String, String] = {}
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	for selector: String in ["target", "targets"]:
		for id: String in ["server", "client"]:
			var selected: Dictionary = options.duplicate()
			if selector == "target":
				selected[selector] = id
			else:
				selected[selector] = [id]
			var exported: Dictionary = runner.export_profile_path(profile_path, selected)
			assert_true(
				GFVariantData.get_option_bool(exported, "success"),
				str(exported.get("error"))
			)
			if selector == "targets":
				var detail: Dictionary = exported.targets[id]
				assert_true(GFVariantData.get_option_bool(detail, "success"))
			var database: Dictionary = _load_json_dictionary(shared_output)
			var tables: Array = GFVariantData.get_option_array(database, "tables")
			assert_eq(
				tables.size(),
				1
			)
			if tables.size() != 1:
				return
			var table: Dictionary = tables[0]
			var expected: Dictionary = { "id": 7.0, "name": "Sword" }
			if id == "server":
				expected["power"] = 3.0
			assert_eq(
				GFVariantData.get_option_array(table, "records"),
				[expected]
			)
			var repeat: Dictionary = runner.export_profile_path(profile_path, selected)
			assert_true(GFVariantData.get_option_bool(repeat, "success"))
			if selector == "targets":
				var detail: Dictionary = repeat.targets[id]
				assert_true(GFVariantData.get_option_bool(detail, "success"))
			var query: Dictionary = helper.make_manifest(
				profile_path,
				profile,
				selected
			)
			scan = query.scan_report
			assert_true(GFVariantData.get_option_bool(scan, "success"))
			var digest: String = GFVariantData.get_option_string(query, "options_digest")
			assert_false(digest.is_empty())
			var loaded: Dictionary = helper.load_manifest(GFVariantData.get_option_string(options, "manifest_path"))
			var published: Dictionary = loaded.manifest
			assert_eq(
				digest,
				GFVariantData.get_option_string(published, "options_digest")
			)
			if not digests.has(id):
				digests[id] = digest
			assert_eq(
				digest,
				digests[id]
			)
	assert_ne(digests.client, digests.server)


func test_background_accessor_marker_and_source_keep_the_final_path_across_jobs() -> void:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var profile: GFConfigPipelineProfile = preload("fixtures/project_export_profile.gd").new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	profile.sources = [source]
	var prefix: String = "user://gf-author/access-marker-" + GFUuid.generate_v4()
	var profile_path: String = _track_path(prefix + ".tres")
	var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	target.target_id = &"client"
	target.root_tables = ["items"]
	target.visible_fields = {
		"items": ["id", "name"],
	}
	target.output_format = &"names"
	target.output_path = _track_path("user://gf-output/" + prefix.get_file() + ".txt")
	target.access_output_path = _track_path("user://gf-output/" + prefix.get_file() + ".js")
	profile.consumer_targets = [target]
	var arguments: PackedStringArray = [
		"--profile",
		profile_path,
		"--target",
		"client",
	]
	for accessor: String in [
		"SyncAccess",
		"FirstJobAccess",
		"SecondJobAccess",
	]:
		profile.access_class_name = accessor
		assert_eq(
			ResourceSaver.save(profile, profile_path),
			OK
		)
		var exported: Dictionary
		if accessor == "SyncAccess":
			exported = _call_command(arguments)
		else:
			var job: Job = Job.new()
			assert_true(job.start(arguments))
			var deadline: int = Time.get_ticks_msec() + 30000
			while exported.is_empty() and Time.get_ticks_msec() < deadline:
				await get_tree().process_frame
				exported = job.poll()
		assert_true(
			GFVariantData.get_option_bool(exported, "success"),
			str(exported.get("error"))
		)
		var text: String = FileAccess.get_file_as_string(target.access_output_path)
		assert_eq(
			text,
			"// @generated_by project.items %s\nexport const tables = [\"items\"];\n// %s at %s\n"
			% [
				target.access_output_path,
				accessor,
				target.access_output_path,
			]
		)
		if accessor == "SyncAccess":
			assert_eq(
				DirAccess.remove_absolute(target.access_output_path),
				OK
			)


func test_named_accessor_batch_rejects_duplicate_classes_before_writing() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	profile.sources = [source]
	var prefix: String = "user://gf-author/class-plan-" + GFUuid.generate_v4()
	for id: String in ["client", "server"]:
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = StringName(id)
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": ["id", "name"],
		}
		target.output_path = _track_path("user://gf-output/" + prefix.get_file() + id + ".json")
		target.access_output_path = _track_path("user://gf-output/" + prefix.get_file() + id + ".gd")
		target.access_class_name = "CommonAccess"
		profile.consumer_targets.append(target)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var receipt: Dictionary = pipeline.export_profile(
		profile,
		{ "write_manifest": true }
	)
	assert_false(GFVariantData.get_option_bool(receipt, "success"))
	assert_string_contains(
		GFVariantData.get_option_string(receipt, "error"),
		"duplicate_access_class_name"
	)
	for target: GFConfigPipelineConsumerTarget in profile.consumer_targets:
		assert_false(FileAccess.file_exists(target.output_path))
		assert_false(FileAccess.file_exists(target.access_output_path))
		assert_false(FileAccess.file_exists(target.output_path + ".manifest.json"))
	for invalid: String in [
		"",
		"bad name",
		"Node",
		"class",
	]:
		profile.consumer_targets[1].access_class_name = invalid
		assert_false(
			GFVariantData.get_option_bool(
				pipeline.export_profile(
					profile,
					{ "target": "server" }
				),
				"success"
			),
			invalid
		)


class UntrackedAccess extends GFConfigAccessGenerator:
	var setting: String = "red"
	var template_path: String

	func get_stage_descriptor() -> Dictionary:
		return {
			"implementation_path": _HOST_PATH,
			"required_implementation_dependencies": [template_path],
		}


	func build_source_with_report(
		schemas: Array,
		access_class_name: String = DEFAULT_CLASS_NAME,
		provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
		options: Dictionary = {}
	) -> Dictionary:
		var result: Dictionary = super.build_source_with_report(
			schemas,
			access_class_name,
			provider_accessor,
			options
		)
		result.source += (
			"# implementation=%s flavor=%s template=%s\n"
			% [
				get_stage_descriptor().get("implementation_variant", "unknown"),
				setting,
				FileAccess.get_file_as_string(template_path),
			]
		)
		return result


	func evidence(variant_id: String) -> Dictionary:
		return {
			"implementation_path": _HOST_PATH,
			"implementation_version": 1,
			"implementation_variant": variant_id,
			"configuration_key": setting,
			"implementation_dependencies": [template_path],
		}


class AccessA extends UntrackedAccess:
	func get_stage_descriptor() -> Dictionary:
		return evidence("A")


class AccessB extends UntrackedAccess:
	func get_stage_descriptor() -> Dictionary:
		return evidence("B")


class PartialAccess extends UntrackedAccess:
	func get_stage_descriptor() -> Dictionary:
		var descriptor: Dictionary = evidence("partial")
		var _removed: bool = descriptor.erase("configuration_key")
		return descriptor


func test_export_checks_generator_implementation_input_and_instance_configuration() -> void:
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	profile.sources = [source]
	var prefix: String = "user://gf-author/generator-proof-" + GFUuid.generate_v4()
	var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	target.target_id = &"client"
	target.root_tables = ["items"]
	target.visible_fields = {
		"items": ["id", "name"],
	}
	target.output_path = _track_path("user://gf-output/" + prefix.get_file() + ".json")
	target.access_output_path = _track_path("user://gf-output/" + prefix.get_file() + ".gd")
	target.access_class_name = "ProofClientAccess"
	profile.consumer_targets = [target]
	var template_path: String = _write_text(
		prefix + ".txt",
		"one"
	)
	var options: Dictionary = {
		"targets": ["client"],
		"write_manifest": true,
		"manifest_path": _track_path("user://gf-output/" + prefix.get_file() + ".manifest.json"),
	}
	var pipeline: GFConfigPipeline = GFConfigPipeline.new()
	var generator: UntrackedAccess = AccessA.new()
	for step: String in [
		"first",
		"repeat",
		"implementation",
		"setting",
		"dependency",
		"untracked",
		"untracked_repeat",
		"partial",
		"partial_repeat",
	]:
		if step == "implementation":
			generator = AccessB.new()
		elif step == "setting":
			generator.setting = "blue"
		elif step == "dependency":
			var _rewritten: String = _write_text(template_path, "two")
		elif step == "untracked":
			generator = UntrackedAccess.new()
		elif step == "partial":
			generator = PartialAccess.new()
		generator.template_path = template_path
		var _configured: GFConfigPipeline = pipeline.configure_stages(
			null,
			null,
			null,
			null,
			null,
			generator
		)
		var result: Dictionary = pipeline.export_profile(profile, options)
		assert_true(
			GFVariantData.get_option_bool(result, "success"),
			step + str(result.get("error"))
		)
		var expected_implementation: String = "unknown"
		if generator is AccessA:
			expected_implementation = "A"
		elif generator is AccessB:
			expected_implementation = "B"
		elif generator is PartialAccess:
			expected_implementation = "partial"
		assert_string_contains(
			FileAccess.get_file_as_string(target.access_output_path),
			"# implementation=%s flavor=%s template=%s"
			% [
				expected_implementation,
				generator.setting,
				FileAccess.get_file_as_string(template_path),
			]
		)


func test_generator_host_tracks_external_base_during_commit() -> void:
	_check_generator_host(&"outer")


func test_generator_host_requires_evidence_for_an_inner_base() -> void:
	_check_generator_host(&"undeclared")


func test_generator_host_pins_required_inner_base_during_commit() -> void:
	_check_generator_host(&"declared")


func test_generator_host_cannot_be_overwritten_by_generated_access() -> void:
	_check_generator_host(&"declared", true)
	_check_generator_host(&"undeclared", true)


func test_generator_host_rejects_a_child_claiming_its_imported_alias() -> void:
	_check_generator_host(&"self", true)


func _check_generator_host(mode: StringName, overlap: bool = false) -> void:
	const DRIFT = preload("fixtures/compiler_generator_drift.gd")
	var tag: String = GFUuid.generate_v4()
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	var profile: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	profile.sources = [source]
	profile.output_path = _write_text(
		"user://gf-output/" + tag + ".json",
		"old database"
	)
	profile.access_output_path = _write_text(
		"user://gf-output/" + tag + ".gd",
		"# old accessor"
	)
	profile.access_class_name = "TestHostAccess"
	var commit: DRIFT = DRIFT.new()
	var host_path: String = profile.access_output_path if overlap else "user://gf-author/" + tag + "-host.gd"
	var host: String = _write_text(host_path, DRIFT.HOST)
	commit.host_path = host
	var child: String = "user://gf-author/" + tag + "-child.gd"
	var alias: String = 'const BORROWED = preload("%s").Inner' % host if overlap else ""
	var dependencies: Array[String] = []
	if mode == &"declared":
		dependencies.append(host)
	elif mode == &"self":
		dependencies.append(child)
	var _written: String = _write_text(
		child,
		DRIFT.CHILD
		% [
			host,
			"" if mode == &"outer" else ".Inner",
			alias,
			child,
			JSON.stringify(dependencies),
		]
	)
	var script: GDScript = ResourceLoader.load(child)
	var generator: GFConfigAccessGenerator = script.new()
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().configure_stages(
		null,
		null,
		null,
		null,
		commit,
		generator
	)
	var verified: bool = mode == &"outer" or mode == &"declared"
	var descriptor: Dictionary = pipeline.get_stage_descriptors()[3].access_generator
	assert_eq(
		GFVariantData.get_option_bool(descriptor, "source_declared"),
		verified
	)
	var required: PackedStringArray = GFVariantData.get_option_packed_string_array(descriptor, "required_implementation_dependencies")
	assert_eq(
		required.has(host),
		verified
	)
	var check: Dictionary = pipeline.export_profile(
		profile,
		{ "dry_run": true }
	)
	assert_eq(
		GFVariantData.get_option_bool(check, "success"),
		verified and not overlap,
		str(check.get("error"))
	)
	assert_eq(
		FileAccess.get_file_as_string(host),
		DRIFT.HOST
	)
	var result: Dictionary = pipeline.export_profile(profile)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	var failure: String = "required_implementation_dependencies"
	if verified:
		failure = "compiler_dependency_in_generated_root" if overlap else "compiler_changed_during_export"
	assert_string_contains(
		GFVariantData.get_option_string(result, "error"),
		failure
	)
	assert_eq(
		FileAccess.get_file_as_string(host),
		DRIFT.HOST.replace("v1", "v2") if verified and not overlap else DRIFT.HOST
	)
	assert_eq(
		FileAccess.get_file_as_string(profile.output_path),
		"old database"
	)
	if not overlap:
		assert_eq(
			FileAccess.get_file_as_string(profile.access_output_path),
			"# old accessor"
		)


func test_compiler_host_requires_exact_registration_after_inheritance_and_rebinding() -> void:
	const Owner = preload("fixtures/compiler_host_profile.gd")
	var profile: Owner = Owner.new()
	var _configured: GFConfigPipelineProfile = _stage_host_task(profile)
	profile.access_output_path = ""
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var initial: Dictionary = pipeline.export_profile(profile)
	assert_true(GFVariantData.get_option_bool(initial, "success"))
	var previous: String = FileAccess.get_sha256(profile.output_path)
	for implementation: GDScript in [
		Owner.ChildReader,
		Owner.ChildLayout,
		Owner.ChildValidation,
	]:
		var child: RefCounted = implementation.new()
		var _changed: GFConfigPipeline = pipeline.configure_stages(
			child as GFConfigPipelineReaderStage,
			child as GFConfigPipelineLayoutStage,
			child as GFConfigPipelineValidationStage
		)
		for result: Dictionary in [
			pipeline.build_profile(profile),
			pipeline.export_profile(
				profile,
				{ "dry_run": true }
			),
			pipeline.export_profile(profile),
		]:
			assert_false(GFVariantData.get_option_bool(result, "success"))
			assert_string_contains(
				str(result.error),
				"source_key_migration_required"
			)
			assert_eq(
				FileAccess.get_sha256(profile.output_path),
				previous
			)
		var _registered: GFConfigPipeline = pipeline.confirm_source_keys([implementation])
		for result: Dictionary in [
			pipeline.build_profile(profile),
			pipeline.export_profile(
				profile,
				{ "dry_run": true }
			),
			pipeline.export_profile(profile),
		]:
			assert_true(
				GFVariantData.get_option_bool(result, "success"),
				str(result.get("error"))
			)
		previous = FileAccess.get_sha256(profile.output_path)


func test_compiler_host_confirms_the_profiles_own_classes_and_rejects_unrelated_instances() -> void:
	const OWNER = preload("fixtures/compiler_host_profile.gd")
	var profile: GFConfigPipelineProfile = _stage_host_task(OWNER.new())
	var pipeline: GFConfigPipeline = profile.create_pipeline()
	var descriptors: Array[Dictionary] = pipeline._collect_stage_descriptors(profile)
	descriptors.append(
		GFVariantData.get_option_dictionary(
			descriptors[3],
			"pipeline"
		)
	)
	descriptors.append(
		GFVariantData.get_option_dictionary(
			descriptors[3],
			"access_generator"
		)
	)
	for stage: Dictionary in descriptors:
		assert_false(GFVariantData.get_option_bool(stage, "source_declared"))
		assert_false(GFVariantData.get_option_bool(stage, "unresolved_script_host"))
		assert_has(
			GFVariantData.get_option_packed_string_array(stage, "required_implementation_dependencies"),
			OWNER.resource_path
		)
	var saved: Dictionary = pipeline.export_profile(profile)
	assert_true(
		GFVariantData.get_option_bool(saved, "success"),
		str(saved.get("error"))
	)
	var unrelated: GFConfigPipelineProfile = _stage_host_task(GFConfigPipelineProfile.new())
	var stages: Array[GFConfigPipeline] = [
		OWNER.ProjectPipeline.new(),
		GFConfigPipeline.new().confirm_source_keys([OWNER.Reader]).configure_stages(OWNER.Reader.new()),
		GFConfigPipeline.new().confirm_source_keys([OWNER.Layout]).configure_stages(
			null,
			OWNER.Layout.new()
		),
		GFConfigPipeline.new().confirm_source_keys([OWNER.Validation]).configure_stages(
			null,
			null,
			OWNER.Validation.new()
		),
		GFConfigPipeline.new().configure_stages(
			null,
			null,
			null,
			OWNER.Target.new()
		),
		GFConfigPipeline.new().configure_stages(
			null,
			null,
			null,
			null,
			OWNER.Commit.new()
		),
		GFConfigPipeline.new().configure_stages(
			null,
			null,
			null,
			null,
			null,
			OWNER.Generator.new()
		),
	]
	for stage: GFConfigPipeline in stages:
		var rejected: Dictionary = stage.export_profile(
			unrelated,
			{ "dry_run": true }
		)
		assert_false(GFVariantData.get_option_bool(rejected, "success"))
		assert_string_contains(
			GFVariantData.get_option_string(rejected, "error"),
			"required_implementation_dependencies"
		)
	unrelated.access_output_path = ""
	var no_accessor: Dictionary = stages[-1].export_profile(unrelated)
	assert_true(
		GFVariantData.get_option_bool(no_accessor, "success"),
		str(no_accessor.get("error"))
	)


func test_compiler_host_rejects_an_imported_alias_even_with_a_sample_class_in_a_string() -> void:
	const OWNER = preload("fixtures/compiler_host_profile.gd")
	var path: String = _write_text(
		"user://gf-author/alias-" + GFUuid.generate_v4() + ".gd",
		'extends GFConfigPipelineProfile\nconst Reader = preload("%s").Reader\nconst HELP = "\nclass Reader extends GFConfigPipelineReaderStage:\n    pass\n"\n' % OWNER.resource_path
	)
	var script: GDScript = ResourceLoader.load(path)
	var instance: GFConfigPipelineProfile = script.new()
	var profile: GFConfigPipelineProfile = _stage_host_task(instance)
	var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([OWNER.Reader]).configure_stages(OWNER.Reader.new())
	for preview: bool in [true, false]:
		var rejected: Dictionary = pipeline.export_profile(
			profile,
			{ "dry_run": preview }
		)
		assert_false(GFVariantData.get_option_bool(rejected, "success"))
		assert_string_contains(
			GFVariantData.get_option_string(rejected, "error"),
			"required_implementation_dependencies"
		)
	assert_false(FileAccess.file_exists(profile.output_path))


func test_compiler_host_rejects_unloaded_edits_and_pins_explicit_reader_dependencies() -> void:
	const DRIFT = preload("fixtures/compiler_generator_drift.gd")
	const HOST: String = "extends RefCounted\nclass Reader extends GFConfigPipelineReaderStage:\n\tpass\n"
	const CHILD: String = """extends "%s".Reader
func get_stage_descriptor() -> Dictionary:
	var result: Dictionary = super.get_stage_descriptor()
	result["required_implementation_dependencies"] = %s
	return result
"""
	for mode: String in [
		"missing",
		"overlap",
		"stale",
		"changed",
	]:
		var profile: GFConfigPipelineProfile = _stage_host_task(GFConfigPipelineProfile.new())
		var stem: String = "user://gf-author/" + GFUuid.generate_v4()
		var host: String = _write_text(
			profile.access_output_path if mode == "overlap" else stem + "-host.gd",
			HOST
		)
		var child: String = _write_text(
			stem + "-reader.gd",
			CHILD
			% [
				host,
				JSON.stringify([] if mode == "missing" else [host]),
			]
		)
		var reader: GDScript = ResourceLoader.load(child)
		var stage: GFConfigPipelineReaderStage = reader.new()
		var commit: DRIFT = DRIFT.new()
		commit.host_path = host
		var pipeline: GFConfigPipeline = GFConfigPipeline.new().confirm_source_keys([reader]).configure_stages(
			stage,
			null,
			null,
			null,
			commit
		)
		if mode == "stale":
			var _updated: String = _write_text(
				host,
				HOST + "# changed on disk\n"
			)
		if mode != "overlap":
			profile.access_output_path = ""
		var before: String = FileAccess.get_sha256(host)
		var preview: Dictionary = pipeline.export_profile(
			profile,
			{ "dry_run": true }
		)
		assert_eq(
			GFVariantData.get_option_bool(preview, "success"),
			mode == "changed",
			mode
		)
		var result: Dictionary = pipeline.export_profile(profile)
		assert_false(
			GFVariantData.get_option_bool(result, "success"),
			mode
		)
		assert_eq(
			FileAccess.get_sha256(host) == before,
			mode != "changed",
			mode
		)
		if mode == "changed":
			assert_string_contains(
				GFVariantData.get_option_string(result, "error"),
				"compiler_changed_during_export"
			)
		assert_false(
			FileAccess.file_exists(profile.output_path),
			mode
		)


func _stage_host_task(profile: GFConfigPipelineProfile) -> GFConfigPipelineProfile:
	profile.input_roots = ["user://gf-author"]
	profile.generated_root = "user://gf-output"
	var stem: String = profile.generated_root.path_join(GFUuid.generate_v4())
	profile.output_path = _track_path(stem + ".json")
	profile.access_output_path = _track_path(stem + ".gd")
	profile.access_class_name = "TestCompilerHost"
	var source: GFConfigPipelineTableSource = _make_work_budget_source("items", "id,name,power\n7,Sword,3\n")
	source.schema = _make_item_schema()
	profile.sources = [source]
	return profile
