@tool

extends GutTest


# --- 常量 ---

const _PRESET_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_preset.gd")
const _SESSION_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_session.gd")
const _DOCK_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_dock.gd")
const _FORM_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_schema_form.gd")
const _WORKER_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_preview_worker.gd")
const _TASK_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_background_request_task.gd")


# --- 内部类型 ---

class ActiveConfigDock extends _DOCK_SCRIPT:
	var active: bool = true

	func _has_active_context() -> bool:
		return (
			active
			and is_inside_tree()
			and not is_queued_for_deletion()
		)


	func _select_source(index: int) -> void:
		# Headless GUT 验证删除合同；原生 picker 与表单刷新由真实 EditorPlugin fixture 验收。
		_selected_source = index


class CleanupBlockingProfile extends GFConfigPipelineProfile:
	var before_serialize: Callable

	func _get_property_list() -> Array[Dictionary]:
		if before_serialize.is_valid():
			before_serialize.call()
		return []


class LegacyLocationCopyStage extends GFConfigPipelineValidationStage:
	func _duplicate_row_locations(value: Variant) -> Array:
		return GFVariantData.as_array(GFVariantData.duplicate_graph(value))


class ProjectRegexRule extends GFConfigRegexValidationRule:
	var last_message: String

	func _add_issue(
		report: Dictionary,
		context: Dictionary,
		kind: String,
		message: Variant
	) -> void:
		last_message = GFDiagnosticMessage.raw_text(message)
		super._add_issue(
			report,
			context,
			kind,
			message
		)


class ProjectDiagnosticRule extends GFConfigValidationRule:
	func _validate_value(
		value: Variant,
		context: Dictionary,
		report: Dictionary
	) -> void:
		_add_issue(
			report,
			context,
			"custom_limit",
			GFDiagnosticMessage.create(
				"studio.review:limit",
				"Project limit: %s",
				[value]
			)
		)
		_add_issue(
			report,
			context,
			"project_note",
			"数值小于允许范围。"
		)


class MutatingContextRule extends GFConfigValidationRule:
	func _validate_value(
		_value: Variant,
		context: Dictionary,
		_report: Dictionary
	) -> void:
		context["line"] = 999
		var values: Array = GFVariantData.as_array(context.get("supported_values"))
		if not values.is_empty():
			values[0] = "changed by callback"


## 在 headless 回归中进入真实工作台编辑器准入分支。
class EditorAdmissionSession extends _SESSION_SCRIPT:
	func _is_editor_context() -> bool:
		return true


# --- 私有变量 ---

var _root_path: String
var _files: Array[String] = []
var _blocked_backups: Dictionary[String, String] = {}
var _blocking_profiles: Array[CleanupBlockingProfile] = []


# --- Godot 生命周期方法 ---

func before_each() -> void:
	_root_path = "user://config_workbench_%d" % Time.get_ticks_usec()
	var _mkdir: Error = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_root_path))


func after_each() -> void:
	GFArtifactWriteTransaction._reset_test_owned_write_failures()
	_release_backup_collisions()
	_remove_tree(_root_path)
	_files.clear()


# --- 测试 ---

## Inspect 使用已保存 Profile 的同一 Command/Runner，返回结构来源且不写产物。
func test_inspect_operation_uses_saved_profile_and_emits_no_output() -> void:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!,name:string\n1,Potion\n"),
		"items",
		_root_path.path_join("generated")
	)
	var profile_path: String = _root_path.path_join("inspect.tres")
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(profile_path),
			"success"
		)
	)
	var report: Dictionary = session.run_operation("inspect", {})
	assert_true(
		GFVariantData.get_option_bool(report, "success"),
		str(report.get("error"))
	)
	var runner: Dictionary = GFVariantData.get_option_dictionary(report, "runner_result")
	var schema_report: Dictionary = GFVariantData.get_option_dictionary(runner, "schema_report")
	var report_format: Variant = schema_report.get("format")
	var table_count: Variant = schema_report.get("table_count")
	var format_matches: bool = report_format is String and report_format == "gf.config_pipeline.schema_report"
	var table_count_matches: bool = table_count is int and table_count == 1
	assert_true(
		format_matches,
		str(report_format)
	)
	assert_true(
		table_count_matches,
		str(table_count)
	)
	var tables: Array = GFVariantData.get_option_array(schema_report, "tables")
	assert_eq(
		tables.size(),
		1
	)
	if tables.size() == 1:
		var table: Dictionary = tables[0]
		var source_path: Variant = table.get("source_path")
		var source_matches: bool = source_path is String and source_path == session.get_profile().sources[0].source_path
		assert_true(
			source_matches,
			str(source_path)
		)
		assert_false(GFVariantData.get_option_dictionary(table, "source_receipt").is_empty())
	assert_false(FileAccess.file_exists(session.get_profile().output_path))
	assert_false(FileAccess.file_exists(session.get_profile().access_output_path))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(_root_path.path_join("generated"))))
	assert_false(
		GFVariantData.get_option_bool(
			session.get_state(),
			"stale"
		)
	)


## 框架报告按编辑器语言展示，项目规则提供的说明与原始结果保留作者原文。
func test_issue_rows_preserve_project_text_and_translate_explicit_records_after_report_reload() -> void:
	var dock: ActiveConfigDock = ActiveConfigDock.new()
	add_child_autofree(dock)
	var language: String = GFEditorText.get_language()
	var catalog: String = _write(
		"tool_text.json",
		JSON.stringify(
			{
				"studio.review:limit": { "en": "Project limit is %s.", "zh_CN": "项目上限为 %s。" },
			}
		)
	)
	var catalog_issues: Array[Dictionary] = GFEditorText.replace_tool_catalogs(
		[
			{ "extension_id": "studio.review", "path": catalog },
		]
	)
	assert_true(catalog_issues.is_empty())
	var project: ProjectDiagnosticRule = ProjectDiagnosticRule.new()
	var context: Dictionary = { "include_rule_source": true }
	var report: Dictionary = project.validate_value("ABC", context)
	var inherited: ProjectRegexRule = ProjectRegexRule.new()
	inherited.pattern = "("
	var inherited_report: Dictionary = inherited.validate_value("abc", context)
	assert_engine_error("missing closing parenthesis")
	var rule_script: Script = inherited.get_script()
	var regex_issue: Dictionary = inherited_report.issues[0]
	var regex_message: String = regex_issue["message"]
	assert_eq(inherited.last_message, regex_message)
	assert_eq(
		GFVariantData.get_option_string(regex_issue, "kind"),
		"regex_compile_failed"
	)
	assert_eq(
		GFVariantData.get_option_string(regex_issue, "rule_source"),
		rule_script.resource_path
	)
	var issues: Array = report["issues"]
	var direct: Dictionary = issues[0]
	var plain: Dictionary = issues[1]
	assert_eq(
		GFVariantData.get_option_string(direct, "message"),
		"Project limit: ABC"
	)
	assert_false(plain.has("message_diagnostic"))
	issues.append(regex_issue)
	var saved: String = _write(
		"validation.json",
		JSON.stringify(report)
	)
	var reread: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(saved))
	var detail: String = error_string(FAILED)
	for value: Dictionary in [report, reread]:
		var original: Dictionary = value.issues[0]
		for locale: String in ["en", "zh_CN"]:
			GFEditorText.reload_catalogs(locale)
			dock.call(
				"_show_result",
				{
					"runner_result": { "report": value },
				}
			)
			var tree: Tree = dock.find_child(
				"Issues",
				true,
				false
			)
			var row: TreeItem = tree.get_root().get_first_child()
			assert_eq(
				row.get_text(2),
				"Project limit is ABC." if locale == "en" else "项目上限为 ABC。"
			)
			row = row.get_next()
			assert_eq(
				row.get_text(2),
				"数值小于允许范围。"
			)
			row = row.get_next()
			assert_eq(
				row.get_text(2),
				"The regular expression could not be compiled: %s." % detail if locale == "en" else "正则表达式无法编译：%s。" % detail
			)
			assert_eq(
				GFVariantData.get_option_string(original, "message"),
				"Project limit: ABC"
			)
	var _cleared: Array[Dictionary] = GFEditorText.replace_tool_catalogs([])
	GFEditorText.reload_catalogs(language)


func test_inspect_localizes_invalid_consumer_in_the_workbench_issue_tree() -> void:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path
	)
	session.get_profile().default_consumer_target = &"missing"
	var path: String = _root_path.path_join("invalid_consumer.tres")
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(path),
			"success"
		)
	)
	var runner: GFConfigPipelineRunner = GFConfigPipelineRunner.new()
	var result: Dictionary = runner.inspect_profile_path(path)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	var issue: Dictionary = result.report.issues[0]
	assert_eq(
		GFVariantData.get_option_string(issue, "kind"),
		"invalid_consumer_target"
	)
	assert_eq(
		GFVariantData.get_option_string(issue, "message"),
		"消费目标声明或选择无效。"
	)
	var dock: ActiveConfigDock = add_child_autofree(ActiveConfigDock.new())
	var language: String = GFEditorText.get_language()
	GFEditorText.reload_catalogs("en")
	dock.call(
		"_show_result",
		{ "runner_result": result }
	)
	var tree: Tree = dock.find_child(
		"Issues",
		true,
		false
	)
	assert_eq(
		tree.get_root().get_first_child().get_text(2),
		"Invalid consumer target declaration or selection."
	)
	GFEditorText.reload_catalogs(language)


## 真实 Inspect 按钮遇已保存的脏草稿只解释保存前置，不改磁盘或排队执行。
func test_inspect_button_keeps_dirty_profile_bytes_and_draft_unchanged() -> void:
	var dock: ActiveConfigDock = ActiveConfigDock.new()
	add_child_autofree(dock)
	var session: _SESSION_SCRIPT = dock.get("_session")
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path.path_join("generated")
	)
	var profile_path: String = _root_path.path_join("inspect.tres")
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(profile_path),
			"success"
		)
	)
	var saved_bytes: PackedByteArray = FileAccess.get_file_as_bytes(profile_path)
	var profile: GFConfigPipelineProfile = session.get_profile()
	profile.version = "unsaved revision"
	session.mark_changed()
	dock.call("_refresh_status")
	var inspect_button: Button = dock.find_child(
		"InspectSchema",
		true,
		false
	)
	assert_false(inspect_button.disabled)
	assert_eq(inspect_button.text, "查看生效结构")
	inspect_button.pressed.emit()
	assert_eq(
		FileAccess.get_file_as_bytes(profile_path),
		saved_bytes,
		"只读 Inspect 不得隐式保存已有 Profile。"
	)
	assert_same(
		session.get_profile(),
		profile
	)
	assert_eq(profile.version, "unsaved revision")
	assert_true(dock.has_unsaved_workspace_changes())
	var active_task: Variant = dock.get("_task")
	assert_true(active_task == null)
	var continuation: Callable = dock.get("_after_save")
	assert_false(continuation.is_valid())
	var report: TextEdit = dock.get("_report")
	assert_true(report.text.contains("请先显式保存"))
	assert_false(FileAccess.file_exists(profile.output_path))
	assert_false(FileAccess.file_exists(profile.access_output_path))
	await get_tree().process_frame


## 未保存草稿的 Inspect 不弹保存对话框、不创建 Profile，也不留下保存后续接动作。
func test_inspect_button_does_not_open_save_dialog_for_an_unsaved_draft() -> void:
	var dock: ActiveConfigDock = ActiveConfigDock.new()
	add_child_autofree(dock)
	var session: _SESSION_SCRIPT = dock.get("_session")
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path.path_join("generated")
	)
	var files_before: PackedStringArray = DirAccess.get_files_at(_root_path)
	dock.call("_refresh_status")
	var inspect_button: Button = dock.find_child(
		"InspectSchema",
		true,
		false
	)
	assert_false(inspect_button.disabled)
	inspect_button.pressed.emit()
	var dialog: FileDialog = dock.get("_file_dialog")
	assert_false(dialog.visible)
	assert_eq(
		DirAccess.get_files_at(_root_path),
		files_before,
		"未保存草稿的只读检查不能创建 Profile。"
	)
	assert_eq(
		GFVariantData.get_option_string(
			session.get_state(),
			"profile_path"
		),
		""
	)
	assert_true(dock.has_unsaved_workspace_changes())
	var active_task: Variant = dock.get("_task")
	assert_true(active_task == null)
	var continuation: Callable = dock.get("_after_save")
	assert_false(continuation.is_valid())
	var report: TextEdit = dock.get("_report")
	assert_true(report.text.contains("请先显式保存"))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(_root_path.path_join("generated"))))
	await get_tree().process_frame


## 嵌套 array/map/继承/多态分支中的非 tool 规则在保存后执行前仍会被拒绝。
func test_editor_admission_rechecks_deep_non_tool_rule_before_inspect() -> void:
	var session: EditorAdmissionSession = EditorAdmissionSession.new()
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path
	)
	var rule_script: GDScript = GDScript.new()
	rule_script.source_code = "extends GFConfigValidationRule\nvar calls: int = 0\nfunc _validate_value(_value: Variant, _context: Dictionary, _report: Dictionary) -> void:\n\tcalls += 1\n"
	assert_eq(
		rule_script.reload(false),
		OK
	)
	var rule: GFConfigValidationRule = rule_script.new()
	var leaf: GFConfigTableColumn = GFConfigTableColumn.new()
	leaf.field_name = &"power"
	leaf.value_type = GFConfigTableColumn.ValueType.INT
	leaf.default_value = 1
	leaf.validation_rules.append(rule)
	var base_type: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	base_type.kind = GFConfigTypeDefinition.Kind.STRUCT
	base_type.fields = [leaf]
	var branch: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	branch.kind = GFConfigTypeDefinition.Kind.STRUCT
	branch.type_name = &"attack"
	branch.base_type = base_type
	var choice: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	choice.kind = GFConfigTypeDefinition.Kind.POLYMORPHIC
	choice.variants = [branch]
	var mapping: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	mapping.kind = GFConfigTypeDefinition.Kind.MAP
	mapping.map_value_type = choice
	var sequence: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	sequence.kind = GFConfigTypeDefinition.Kind.ARRAY
	sequence.element_type = mapping
	session.get_profile().sources[0].schema = _schema_with_type(sequence)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(_root_path.path_join("non_tool.tres")),
			"success"
		)
	)
	var admission: Dictionary = session.get_admission_report()
	assert_false(GFVariantData.get_option_bool(admission, "success"))
	assert_true(GFVariantData.get_option_string(admission, "error").contains("@tool"))
	var report: Dictionary = session.run_operation("inspect", {})
	assert_false(GFVariantData.get_option_bool(report, "success"))
	assert_true(
		GFVariantData.get_option_string(report, "error").contains("@tool"),
		"已保存任务也必须在调用 Runner 前重新准入。"
	)
	var rule_calls: Variant = rule.get(&"calls")
	var no_rule_calls: bool = rule_calls is int and rule_calls == 0
	assert_true(
		no_rule_calls,
		str(rule_calls)
	)
	leaf.validation_rules.clear()
	rule = null
	rule_script.source_code = "extends RefCounted\n"
	assert_eq(
		rule_script.reload(false),
		OK
	)


## 草稿复制保留共享嵌套类型而独立于磁盘资源；复制预算失败保留原草稿身份。
func test_structured_draft_copy_isolated_and_failed_load_keeps_previous_draft() -> void:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path
	)
	var scalar: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	scalar.scalar_type = GFConfigTableColumn.ValueType.INT
	var sequence: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	sequence.kind = GFConfigTypeDefinition.Kind.ARRAY
	sequence.element_type = scalar
	var original_schema: GFConfigTableSchema = _schema_with_type(sequence)
	var second_column: GFConfigTableColumn = GFConfigTableColumn.new()
	second_column.field_name = &"other"
	second_column.type_definition = sequence
	original_schema.columns.append(second_column)
	session.get_profile().sources[0].schema = original_schema
	var path: String = _root_path.path_join("structured.tres")
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(path),
			"success"
		)
	)
	var reader: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	assert_true(reader.load_profile(path))
	var draft_schema: GFConfigTableSchema = reader.get_profile().sources[0].schema
	assert_not_same(draft_schema, original_schema)
	assert_not_same(
		draft_schema.columns[0].type_definition,
		sequence
	)
	assert_same(
		draft_schema.columns[0].type_definition,
		draft_schema.columns[1].type_definition
	)
	var copied_sequence: GFConfigTypeDefinition = draft_schema.columns[0].type_definition
	copied_sequence.element_type.scalar_type = GFConfigTableColumn.ValueType.FLOAT
	assert_eq(scalar.scalar_type, GFConfigTableColumn.ValueType.INT)
	reader.mark_changed()
	var prior_profile: GFConfigPipelineProfile = reader.get_profile()
	var prior_state: Dictionary = reader.get_state()
	var prior_bytes: PackedByteArray = FileAccess.get_file_as_bytes(path)
	var deep_type: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	deep_type.scalar_type = GFConfigTableColumn.ValueType.INT
	for _index: int in range(70):
		var parent: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
		parent.kind = GFConfigTypeDefinition.Kind.ARRAY
		parent.element_type = deep_type
		deep_type = parent
	var excessive: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile(session.get_profile().sources[0].source_path)
	excessive.sources[0].schema = _schema_with_type(deep_type)
	var excessive_path: String = _root_path.path_join("excessive.tres")
	assert_eq(
		ResourceSaver.save(excessive, excessive_path),
		OK
	)
	assert_false(reader.load_profile(excessive_path))
	assert_same(
		reader.get_profile(),
		prior_profile
	)
	assert_same(
		reader.get_profile().sources[0].schema,
		draft_schema
	)
	var current_profile_path: Variant = reader.get_state()["profile_path"]
	var prior_profile_path: Variant = prior_state["profile_path"]
	var profile_path_matches: bool = (
		current_profile_path is String
		and prior_profile_path is String
		and current_profile_path == prior_profile_path
	)
	assert_true(
		profile_path_matches,
		str(
			current_profile_path,
			" != ",
			prior_profile_path
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			reader.get_state(),
			"dirty"
		)
	)
	var failure: Dictionary = GFVariantData.get_option_dictionary(
		reader.get_state(),
		"result"
	)
	assert_true(GFVariantData.get_option_string(failure, "error").contains("Cannot copy"))
	assert_eq(
		FileAccess.get_file_as_bytes(path),
		prior_bytes
	)
	assert_eq(
		GFVariantData.get_option_bool(
			reader.get_state(),
			"stale"
		),
		GFVariantData.get_option_bool(prior_state, "stale")
	)


## 结构字段隐藏不生效的 legacy 类型控件，编辑其余字段不会丢失结构引用。
func test_schema_form_preserves_structured_definition_and_shows_effective_type_notice() -> void:
	var profile: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile("res://items.csv")
	var definition: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	definition.scalar_type = GFConfigTableColumn.ValueType.INT
	profile.sources[0].schema = _schema_with_type(definition)
	var column: GFConfigTableColumn = profile.sources[0].schema.columns[0]
	var form: _FORM_SCRIPT = _FORM_SCRIPT.new()
	add_child_autofree(form)
	form.configure(
		profile,
		profile.sources[0]
	)
	var list: ItemList = form.find_child(
		"Definitions",
		true,
		false
	)
	list.select(0)
	list.item_selected.emit(0)
	assert_null(
		form.find_child(
			"ValueType",
			true,
			false
		)
	)
	var notice: Label = form.find_child(
		"StructuredTypeNotice",
		true,
		false
	)
	assert_not_null(notice)
	if notice != null:
		assert_true(notice.text.contains("结构化类型声明"))
		assert_true(notice.text.contains("Profile Inspector"))
	var field_name: GFEditorValueField = form.find_child(
		"FieldName",
		true,
		false
	)
	field_name.value_changed.emit(&"renamed")
	assert_eq(column.field_name, &"renamed")
	assert_same(column.type_definition, definition)
	column.type_definition = null
	form.configure(
		profile,
		profile.sources[0]
	)
	list.select(0)
	list.item_selected.emit(0)
	assert_not_null(
		form.find_child(
			"ValueType",
			true,
			false
		)
	)
	assert_null(
		form.find_child(
			"StructuredTypeNotice",
			true,
			false
		)
	)
	await get_tree().process_frame


func test_preset_is_copied_and_has_explicit_unique_id() -> void:
	var first: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile("res://items.csv")
	var second: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile("res://items.csv")
	assert_true(
		GFVariantData.get_option_bool(
			first.sources[0].schema_options,
			"typed_headers"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			first.sources[0].schema_options,
			"require_unique_id"
		)
	)
	assert_true(GFVariantData.get_option_bool(first.access_options, "include_typed_records"))
	first.sources[0].schema_options["typed_headers"] = false
	assert_true(
		GFVariantData.get_option_bool(
			second.sources[0].schema_options,
			"typed_headers"
		)
	)
	assert_eq(first.access_provider_accessor, "null")
	assert_eq(
		GFVariantData.get_option_int(
			GFVariantData.get_option_dictionary(first.metadata, "gf_config_preset"),
			"preset_version"
		),
		1
	)
	var malformed: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	malformed.sources.append(null)
	assert_true(_PRESET_SCRIPT.make_read_example(malformed).contains("valid table source"))


func test_draft_save_then_export_and_cli_use_same_profile() -> void:
	var source_path: String = _write("items.csv", "id:int!,name:string\n1,Potion\n")
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		source_path,
		"inventory",
		_root_path.path_join("generated")
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			session.run_operation("build", {}),
			"success"
		)
	)
	var path: String = _root_path.path_join("profile.tres")
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(path),
			"success"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)
	var result: Dictionary = session.run_operation(
		"export",
		{ "write_manifest": true }
	)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	var profile: GFConfigPipelineProfile = session.get_profile()
	assert_true(FileAccess.file_exists(profile.output_path))
	assert_true(FileAccess.file_exists(profile.access_output_path))
	assert_true(FileAccess.file_exists(profile.output_path + ".manifest.json"))
	var provider: GFResourceConfigProvider = _make_provider(GFVariantData.get_option_dictionary(result, "runner_result").get("database"))
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(provider.get_record(&"items", 1)),
			"name"
		),
		"Potion"
	)
	var command: GFConfigPipelineCommand = GFConfigPipelineCommand.new()
	var cli: Dictionary = command.run(
		session.make_arguments(
			"export",
			{ "dry_run": true, "write_manifest": true }
		)
	)
	assert_true(GFVariantData.get_option_bool(cli, "success"))
	var reader: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	assert_true(reader.load_profile(path))
	reader.get_profile().sources[0].table_name = &"different"
	reader.mark_changed()
	assert_eq(
		session.get_profile().sources[0].table_name,
		&""
	)
	var _rewritten_3756: String = _write("items.csv", "id:int!,name:string\n1,Changed\n")
	session.refresh_freshness()
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"stale"
		)
	)


func test_draft_rejects_external_profile_change_and_existing_save_as() -> void:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path
	)
	var path: String = _root_path.path_join("profile.tres")
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(path),
			"success"
		)
	)
	var _rewritten_4274: String = _write(
		"profile.tres",
		FileAccess.get_file_as_string(path) + "\n; external edit\n"
	)
	assert_false(
		GFVariantData.get_option_bool(
			session.run_operation("export", {}),
			"success"
		)
	)
	assert_false(FileAccess.file_exists(session.get_profile().output_path))
	session.mark_changed()
	assert_false(
		GFVariantData.get_option_bool(
			session.save_profile(path),
			"success"
		)
	)
	var occupied: String = _write("occupied.tres", "user text")
	assert_false(
		GFVariantData.get_option_bool(
			session.save_profile(occupied),
			"success"
		)
	)
	assert_eq(
		FileAccess.get_file_as_string(occupied),
		"user text"
	)
	for rejected: String in [
		"res://addons/gf/workbench_test.tres",
		"res://.godot/workbench_test.tres",
		_root_path.path_join("../escaped.tres"),
		"C:/config_profile.tres",
	]:
		assert_false(
			GFVariantData.get_option_bool(
				session.save_profile(rejected),
				"success"
			),
			rejected
		)


func test_profile_save_recovery_finishes_written_revision_after_retries() -> void:
	var session: _SESSION_SCRIPT = _make_saved_session()
	var path: String = GFVariantData.get_option_string(
		session.get_state(),
		"profile_path"
	)
	session.get_profile().version = "written revision"
	session.mark_changed()
	_arm_save_cleanup_collision(session)
	var saved: Dictionary = session.save_profile()
	assert_false(GFVariantData.get_option_bool(saved, "success"))
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"recovery_required"
		)
	)
	var written_digest: String = FileAccess.get_sha256(path)
	assert_true(FileAccess.get_file_as_string(path).contains("written revision"))
	assert_false(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"recovery_required"
		)
	)
	_release_backup_collisions()
	assert_true(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			session.get_state(),
			"recovery_required"
		)
	)
	assert_false(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		),
		"完成清理必须完成这次成功写入的保存状态。"
	)
	var saved_digest: String = session.get("_saved_digest")
	assert_eq(saved_digest, written_digest)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(),
			"success"
		),
		"恢复后原路径必须可以继续显式保存。"
	)


func test_profile_save_recovery_preserves_edits_made_while_cleanup_pending() -> void:
	var session: _SESSION_SCRIPT = _make_saved_session()
	var path: String = GFVariantData.get_option_string(
		session.get_state(),
		"profile_path"
	)
	session.get_profile().version = "written revision"
	session.mark_changed()
	_arm_save_cleanup_collision(session)
	assert_false(
		GFVariantData.get_option_bool(
			session.save_profile(),
			"success"
		)
	)
	var written_digest: String = FileAccess.get_sha256(path)
	session.get_profile().version = "later draft"
	session.mark_changed()
	_release_backup_collisions()
	assert_true(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)
	var saved_digest: String = session.get("_saved_digest")
	assert_eq(
		saved_digest,
		written_digest,
		"保存基线属于已写入版本，不能采用旧摘要或稍后草稿。"
	)
	assert_eq(
		FileAccess.get_sha256(path),
		written_digest
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(),
			"success"
		)
	)
	assert_true(FileAccess.get_file_as_string(path).contains("later draft"))
	assert_false(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)


func test_profile_save_recovery_does_not_adopt_external_disk_changes() -> void:
	var session: _SESSION_SCRIPT = _make_saved_session()
	var path: String = GFVariantData.get_option_string(
		session.get_state(),
		"profile_path"
	)
	session.get_profile().version = "written revision"
	session.mark_changed()
	_arm_save_cleanup_collision(session)
	assert_false(
		GFVariantData.get_option_bool(
			session.save_profile(),
			"success"
		)
	)
	var written_digest: String = FileAccess.get_sha256(path)
	var _external: String = _write(
		"profile.tres",
		FileAccess.get_file_as_string(path) + "\n; external change\n"
	)
	var external_digest: String = FileAccess.get_sha256(path)
	_release_backup_collisions()
	assert_true(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)
	var saved_digest: String = session.get("_saved_digest")
	assert_eq(saved_digest, written_digest)
	assert_false(
		GFVariantData.get_option_bool(
			session.save_profile(),
			"success"
		)
	)
	assert_eq(
		FileAccess.get_sha256(path),
		external_digest
	)


func test_profile_save_recovery_does_not_finalize_a_replacement_draft() -> void:
	var session: _SESSION_SCRIPT = _make_saved_session()
	session.get_profile().version = "written revision"
	session.mark_changed()
	_arm_save_cleanup_collision(session)
	assert_false(
		GFVariantData.get_option_bool(
			session.save_profile(),
			"success"
		)
	)
	session.create_profile(
		_write("other.csv", "id:int!\n2\n"),
		"other",
		_root_path
	)
	var replacement: GFConfigPipelineProfile = session.get_profile()
	_release_backup_collisions()
	assert_true(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_same(
		session.get_profile(),
		replacement
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)
	assert_eq(
		GFVariantData.get_option_string(
			session.get_state(),
			"profile_path"
		),
		""
	)
	var saved_digest: String = session.get("_saved_digest")
	assert_eq(saved_digest, "")


func test_adopted_sample_cleanup_does_not_finalize_profile_save() -> void:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path
	)
	var target: String = _write("sample.txt", "sample before")
	var transaction: Dictionary = GFArtifactWriteTransaction.begin(
		PackedStringArray([target]),
		{
			"allowed_roots": [_root_path],
		}
	)
	assert_true(GFVariantData.get_option_bool(transaction, "ok"))
	_block_backup_cleanup()
	var cleanup: Dictionary = GFArtifactWriteTransaction.complete(transaction)
	assert_true(GFVariantData.get_option_bool(cleanup, "recovery_required"))
	session.adopt_recovery_report(cleanup)
	_release_backup_collisions()
	assert_true(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)
	assert_eq(
		GFVariantData.get_option_string(
			session.get_state(),
			"profile_path"
		),
		""
	)
	var saved_digest: String = session.get("_saved_digest")
	assert_eq(saved_digest, "")


func test_adopted_rollback_restores_artifact_without_finalizing_profile_save() -> void:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path
	)
	var target: String = _write("rollback.txt", "before")
	var transaction: Dictionary = GFArtifactWriteTransaction.begin(
		PackedStringArray([target]),
		{
			"allowed_roots": [_root_path],
		}
	)
	assert_true(GFVariantData.get_option_bool(transaction, "ok"))
	var _changed: String = _write("rollback.txt", "after")
	_block_backup_cleanup()
	var rollback: Dictionary = GFArtifactWriteTransaction.rollback(transaction)
	assert_true(GFVariantData.get_option_bool(rollback, "recovery_required"))
	assert_eq(
		GFVariantData.get_option_string(rollback, "recovery_action"),
		"rollback"
	)
	session.adopt_recovery_report(rollback)
	_release_backup_collisions()
	assert_true(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_eq(
		FileAccess.get_file_as_string(target),
		"before"
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)
	assert_eq(
		GFVariantData.get_option_string(
			session.get_state(),
			"profile_path"
		),
		""
	)
	var saved_digest: String = session.get("_saved_digest")
	assert_eq(saved_digest, "")


func test_dock_null_source_clears_previous_schema_editor() -> void:
	var dock: _DOCK_SCRIPT = _DOCK_SCRIPT.new()
	add_child_autofree(dock)
	var profile: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile("res://items.csv")
	var form: _FORM_SCRIPT = dock.get("_schema_form")
	form.configure(
		profile,
		profile.sources[0]
	)
	var create: Button = form.find_child(
		"CreateSchema",
		true,
		false
	)
	assert_false(create.disabled)
	# A missing selection must revoke the old form even when no picker is built.
	dock.call("_select_source", -1)
	var selected_source: Variant = form.get("_source")
	assert_true(selected_source == null)
	create.pressed.emit()
	assert_null(profile.sources[0].schema)


func test_dock_can_remove_loaded_null_source_without_saving() -> void:
	var path: String = _root_path.path_join("invalid.tres")
	var original: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile(_write("items.csv", "id:int!\n1\n"))
	original.sources.append(null)
	assert_eq(
		ResourceSaver.save(original, path),
		OK
	)
	var digest: String = FileAccess.get_sha256(path)
	var dock: ActiveConfigDock = ActiveConfigDock.new()
	add_child_autofree(dock)
	var session: _SESSION_SCRIPT = dock.get("_session")
	assert_true(session.load_profile(path))
	dock.set("_selected_source", 1)
	dock.call("_refresh_profile")
	assert_false(
		GFVariantData.get_option_bool(
			session.get_admission_report(),
			"success"
		)
	)
	var remove: Button = dock.find_child(
		"RemoveSource",
		true,
		false
	)
	remove.pressed.emit()
	assert_eq(
		session.get_profile().sources.size(),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_admission_report(),
			"success"
		)
	)
	assert_true(dock.has_unsaved_workspace_changes())
	assert_eq(
		FileAccess.get_sha256(path),
		digest
	)
	dock.set("_selected_source", -1)
	dock.call("_remove_source")
	dock.set("_selected_source", 99)
	dock.call("_remove_source")
	assert_eq(
		session.get_profile().sources.size(),
		1
	)
	dock.active = false
	dock.set("_selected_source", 0)
	dock.call("_remove_source")
	assert_eq(
		session.get_profile().sources.size(),
		1,
		"撤销写入资格后不得删除来源。"
	)
	await get_tree().process_frame


func test_failed_save_begin_cleanup_preserves_original_save_baseline() -> void:
	var session: _SESSION_SCRIPT = _make_saved_session()
	var path: String = GFVariantData.get_option_string(
		session.get_state(),
		"profile_path"
	)
	var original_digest: String = FileAccess.get_sha256(path)
	session.get_profile().version = "unsaved revision"
	session.mark_changed()
	GFArtifactWriteTransaction._configure_test_owned_write_failures(
		1,
		0,
		2
	)
	var saved: Dictionary = session.save_profile()
	assert_false(GFVariantData.get_option_bool(saved, "success"))
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"recovery_required"
		)
	)
	GFArtifactWriteTransaction._reset_test_owned_write_failures()
	assert_true(
		GFVariantData.get_option_bool(
			session.recover(),
			"ok"
		)
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.get_state(),
			"dirty"
		)
	)
	var saved_digest: String = session.get("_saved_digest")
	assert_eq(saved_digest, original_digest)
	assert_eq(
		FileAccess.get_sha256(path),
		original_digest
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(),
			"success"
		)
	)


func test_preset_reapply_is_explicit_and_preserves_nonmanaged_values() -> void:
	var profile: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile("res://items.csv")
	profile.sources[0].schema_options = { "typed_headers": false, "custom": 42 }
	profile.access_options["custom"] = true
	profile.output_path = "res://my/database.tres"
	var explicit_schema: GFConfigTableSchema = GFConfigTableSchema.new()
	explicit_schema.id_field = &"custom_id"
	profile.sources[0].schema = explicit_schema
	assert_gt(
		_PRESET_SCRIPT.describe_changes(profile).size(),
		0
	)
	assert_false(
		GFVariantData.get_option_bool(
			profile.sources[0].schema_options,
			"typed_headers"
		)
	)
	_PRESET_SCRIPT.apply_managed_values(profile)
	assert_true(
		GFVariantData.get_option_bool(
			profile.sources[0].schema_options,
			"typed_headers"
		)
	)
	assert_eq(
		GFVariantData.get_option_int(
			profile.sources[0].schema_options,
			"custom"
		),
		42
	)
	assert_true(GFVariantData.get_option_bool(profile.access_options, "custom"))
	assert_eq(profile.output_path, "res://my/database.tres")
	assert_same(
		profile.sources[0].schema,
		explicit_schema
	)
	assert_eq(explicit_schema.id_field, &"custom_id")


func test_dry_run_does_not_create_output_directory() -> void:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path.path_join("absent/generated")
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(_root_path.path_join("profile.tres")),
			"success"
		)
	)
	var result: Dictionary = session.run_operation(
		"export",
		{ "dry_run": true, "write_manifest": true }
	)
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result)
	)
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(_root_path.path_join("absent"))))


## Inspect 的真实 warning 只使严格命令失败，页面不能把只读完成描述为已写文件。
func test_inspect_strict_warning_reports_read_only_completion() -> void:
	var dock: ActiveConfigDock = ActiveConfigDock.new()
	add_child_autofree(dock)
	var session: _SESSION_SCRIPT = dock.get("_session")
	session.create_profile(
		_write("items.csv", "id\n1\n"),
		"items",
		_root_path.path_join("generated")
	)
	var profile: GFConfigPipelineProfile = session.get_profile()
	var source: GFConfigPipelineTableSource = profile.sources[0]
	source.schema_options.clear()
	source.infer_schema = false
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	schema.coerce_values = true
	var column: GFConfigTableColumn = GFConfigTableColumn.new()
	column.field_name = &"id"
	column.value_type = GFConfigTableColumn.ValueType.INT
	var rule: GFConfigRangeValidationRule = GFConfigRangeValidationRule.new()
	rule.has_minimum = true
	rule.minimum = 2.0
	rule.severity = GFConfigValidationRule.IssueSeverity.WARNING
	column.validation_rules.append(rule)
	schema.columns.append(column)
	source.schema = schema
	var profile_path: String = _root_path.path_join("inspect_warning.tres")
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(profile_path),
			"success"
		)
	)
	var saved_bytes: PackedByteArray = FileAccess.get_file_as_bytes(profile_path)
	var result: Dictionary = session.run_operation(
		"inspect",
		{ "strict": true }
	)
	var runner: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
	var validation: Dictionary = GFVariantData.get_option_dictionary(runner, "report")
	assert_eq(
		GFVariantData.get_option_string(
			_first_issue(runner),
			"rule_source"
		),
		"res://addons/gf/standard/utilities/config/validation/gf_config_range_validation_rule.gd"
	)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		GFVariantData.get_option_int(result, "exit_code"),
		1
	)
	assert_true(
		GFVariantData.get_option_bool(runner, "success"),
		str(result)
	)
	assert_gt(
		GFVariantData.get_option_int(validation, "warning_count"),
		0
	)
	assert_eq(
		GFVariantData.get_option_int(validation, "error_count"),
		0
	)
	assert_false(GFVariantData.get_option_dictionary(runner, "schema_report").is_empty())
	var report: TextEdit = dock.get("_report")
	report.text = GFConfigPipelineCommand.new().make_output_text(result)
	dock.call("_show_result", result)
	assert_true(report.text.begins_with("结构检查已完成；严格质量检查未通过，本次未写入文件。\n"))
	assert_false(report.text.contains("文件操作已完成"))
	assert_eq(
		FileAccess.get_file_as_bytes(profile_path),
		saved_bytes
	)
	assert_false(dock.has_unsaved_workspace_changes())
	assert_false(FileAccess.file_exists(profile.output_path))
	assert_false(FileAccess.file_exists(profile.access_output_path))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(_root_path.path_join("generated"))))
	await get_tree().process_frame


## 严格预览和发布共用同一写前门禁，已发布字节保持不变。
func test_strict_failure_preserves_existing_artifact() -> void:
	var dock: ActiveConfigDock = ActiveConfigDock.new()
	add_child_autofree(dock)
	var session: _SESSION_SCRIPT = dock.get("_session")
	session.create_profile(
		_write("items.csv", "id,name\n1,Potion\n"),
		"items",
		_root_path.path_join("generated")
	)
	var profile: GFConfigPipelineProfile = session.get_profile()
	profile.sources[0].infer_schema = false
	profile.sources[0].schema_options.clear()
	profile.access_output_path = ""
	profile.build_options["validate_database"] = false
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(_root_path.path_join("profile.tres")),
			"success"
		)
	)
	var preview: Dictionary = session.run_operation(
		"export",
		{ "strict": true, "dry_run": true }
	)
	var preview_runner: Dictionary = GFVariantData.get_option_dictionary(preview, "runner_result")
	assert_false(GFVariantData.get_option_bool(preview, "success"))
	assert_false(
		GFVariantData.get_option_bool(preview_runner, "success"),
		str(preview)
	)
	assert_false(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(preview_runner, "save_result"),
			"written"
		)
	)
	var report: TextEdit = dock.get("_report")
	report.text = GFConfigPipelineCommand.new().make_output_text(preview)
	dock.call("_show_result", preview)
	assert_true(report.text.begins_with("严格质量检查未通过；本次未写入文件。\n"))
	assert_false(report.text.contains("文件操作已完成"))
	assert_false(FileAccess.file_exists(profile.output_path))
	var baseline: Dictionary = session.run_operation("export", {})
	assert_true(
		GFVariantData.get_option_bool(baseline, "success"),
		str(baseline)
	)
	var baseline_bytes: PackedByteArray = FileAccess.get_file_as_bytes(profile.output_path)
	var result: Dictionary = session.run_operation(
		"export",
		{ "strict": true }
	)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		GFVariantData.get_option_int(result, "exit_code"),
		1
	)
	assert_false(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(result, "runner_result"),
			"success"
		),
		str(result)
	)
	assert_false(
		GFVariantData.get_option_bool(
			GFVariantData.get_option_dictionary(
				GFVariantData.get_option_dictionary(result, "runner_result"),
				"save_result"
			),
			"written"
		)
	)
	assert_eq(
		FileAccess.get_file_as_bytes(profile.output_path),
		baseline_bytes
	)
	report.text = GFConfigPipelineCommand.new().make_output_text(result)
	dock.call("_show_result", result)
	assert_true(report.text.begins_with("严格质量检查未通过；本次未写入文件。\n"))
	await get_tree().process_frame


func test_xlsx_preview_sheet_cached_formula_and_typed_header_location() -> void:
	var path: String = _write_xlsx("power:float")
	var options: Dictionary = { "sheet_name": "Balance", "header_row": 2 }
	var preview: Dictionary = (
		_WORKER_SCRIPT.new().run_request(
			{
				"source_path": path,
				"parse_options": options,
				"source_format": "xlsx",
				"table_name": "items",
			}
		)
	)
	assert_true(
		GFVariantData.get_option_bool(preview, "success"),
		str(preview)
	)
	assert_eq(
		GFVariantData.get_option_string(preview, "sheet_name"),
		"Balance"
	)
	assert_eq(
		str(preview["data"][0]["power:float"]),
		"4"
	)
	var source: GFConfigPipelineTableSource = _PRESET_SCRIPT.make_profile(path).sources[0]
	source.parse_options = options
	assert_true(
		GFVariantData.get_option_bool(
			GFConfigPipeline.new().build_table(source),
			"success"
		)
	)
	var profile: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile(
		path,
		"xlsx",
		_root_path.path_join("generated")
	)
	profile.sources[0].parse_options = options
	var exported: Dictionary = GFConfigPipeline.new().export_profile(profile)
	assert_true(
		GFVariantData.get_option_bool(exported, "success"),
		str(exported)
	)
	var provider: GFResourceConfigProvider = _make_provider(exported.get("database"))
	assert_eq(
		GFVariantData.get_option_float(
			GFVariantData.as_dictionary(provider.get_record(&"items", 1)),
			"power"
		),
		4.0
	)
	var _rewritten_8555: String = _write_xlsx("power:unknown")
	var failed: Dictionary = GFConfigPipeline.new().build_table(source)
	assert_false(GFVariantData.get_option_bool(failed, "success"))
	assert_eq(
		GFVariantData.get_option_int(
			_first_issue(failed),
			"line"
		),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(
			_first_issue(failed),
			"column"
		),
		2
	)


func test_sample_is_create_only_and_exports_readable_records() -> void:
	var created: Dictionary = _PRESET_SCRIPT.create_sample(_root_path)
	assert_true(
		GFVariantData.get_option_bool(created, "ok"),
		str(created)
	)
	var source_path: String = _root_path.path_join("data/config/items.csv")
	var baseline: String = FileAccess.get_sha256(source_path)
	assert_false(
		GFVariantData.get_option_bool(
			_PRESET_SCRIPT.create_sample(_root_path),
			"ok"
		)
	)
	assert_eq(
		FileAccess.get_sha256(source_path),
		baseline
	)
	var result: Dictionary = (GFConfigPipelineRunner.new().export_profile_path(GFVariantData.get_option_string(created, "profile_path")))
	assert_true(
		GFVariantData.get_option_bool(result, "success"),
		str(result.get("error"))
	)
	var provider: GFResourceConfigProvider = _make_provider(result.get("database"))
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(provider.get_record(&"items", 1)),
			"name"
		),
		"Potion"
	)
	assert_true(FileAccess.file_exists(GFVariantData.get_option_string(created, "scene_path")))
	var scene: PackedScene = load(GFVariantData.get_option_string(created, "scene_path"))
	var label: Label = scene.instantiate()
	add_child_autofree(label)
	assert_true(label.text.contains("Potion"))


func test_typed_header_error_uses_physical_header_and_original_column() -> void:
	var source: GFConfigPipelineTableSource = _PRESET_SCRIPT.make_profile("res://items.csv").sources[0]
	source.parse_options = {
		"header_row": 2,
		"comment_column_prefixes": ["#"],
	}
	var result: Dictionary = (GFConfigPipeline.new().build_table_from_text(source, "note\n#note,id:int!,power:unknown\na,1,2\n"))
	assert_false(GFVariantData.get_option_bool(result, "success"))
	var issue: Dictionary = result["report"]["issues"][0]
	assert_eq(
		GFVariantData.get_option_int(issue, "line"),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(issue, "column"),
		3
	)
	assert_eq(
		GFVariantData.get_option_string_name(issue, "field"),
		&"power:unknown"
	)


func test_type_row_error_preserves_physical_row_after_comment_filtering() -> void:
	var source: GFConfigPipelineTableSource = _PRESET_SCRIPT.make_profile("res://items.csv").sources[0]
	source.schema_options["typed_header_type_row"] = true
	source.parse_options = {
		"comment_row_prefixes": ["#"],
	}
	var result: Dictionary = (GFConfigPipeline.new().build_table_from_text(source, "id,power\n#comment\nint!,unknown\n1,2\n"))
	assert_false(GFVariantData.get_option_bool(result, "success"))
	var issue: Dictionary = result["report"]["issues"][0]
	assert_eq(
		GFVariantData.get_option_int(issue, "line"),
		3
	)
	assert_eq(
		GFVariantData.get_option_int(issue, "column"),
		2
	)


func test_preset_rejects_duplicate_ids_after_conversion() -> void:
	var source: GFConfigPipelineTableSource = _PRESET_SCRIPT.make_profile("res://items.csv").sources[0]
	var result: Dictionary = (GFConfigPipeline.new().build_table_from_text(source, "id:int!,name:string\n01,First\n1,Second\n"))
	assert_false(GFVariantData.get_option_bool(result, "success"))
	var issues: Array = result["report"]["issues"]
	assert_true(
		issues.any(
			func(issue: Dictionary) -> bool:
				return issue.get("kind") == "duplicate_id" and issue.get("line") == 3,
		)
	)


func test_location_copy_matches_previous_report_and_preserves_layout_input() -> void:
	var path: String = _write("items.csv", "id:int!,power:float\n1,2.5\n1,3.0\n")
	var source: GFConfigPipelineTableSource = _PRESET_SCRIPT.make_profile(path).sources[0]
	var layout: Dictionary = (
		GFConfigPipelineLayoutStage.new().decode_source(
			source,
			GFConfigPipelineReaderStage.new().read_source(source)
		)
	)
	var before: Dictionary = layout.duplicate(true)
	var expected: Dictionary = LegacyLocationCopyStage.new().compile_table(source, layout)
	var actual: Dictionary = GFConfigPipelineValidationStage.new().compile_table(source, layout)
	var equal_reports: bool = actual.get("report") == expected.get("report")
	var input_unchanged: bool = layout == before
	assert_true(equal_reports)
	assert_true(input_unchanged)
	assert_eq(
		GFVariantData.get_option_int(
			_first_issue(actual),
			"line"
		),
		3
	)


func test_internal_row_view_does_not_expose_caller_context_to_rules() -> void:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.require_unique_id = true
	var column: GFConfigTableColumn = GFConfigTableColumn.new()
	column.field_name = &"id"
	column.value_type = GFConfigTableColumn.ValueType.INT
	column.validation_rules.append(MutatingContextRule.new())
	schema.columns.append(column)
	var options: Dictionary = {
		"supported_values": ["original"],
		"row_locations": [
			{
				"line": 2,
				"fields": {
					"id": { "column": 1 },
				},
			},
			{
				"line": 3,
				"fields": {
					"id": { "column": 1 },
				},
			},
		],
	}
	var before: Dictionary = options.duplicate(true)
	var report: Dictionary = schema.validate_table(
		[
			{ "id": 1 },
			{ "id": 1 },
		],
		options
	)
	var unchanged: bool = options == before
	assert_true(unchanged)
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	var duplicate_issue: Dictionary = GFVariantData.as_dictionary(issues[0])
	assert_eq(
		GFVariantData.get_option_int(duplicate_issue, "line"),
		3
	)
	assert_eq(
		GFVariantData.get_option_int(duplicate_issue, "column"),
		1
	)


func test_schema_form_edits_draft_column_index_and_reference() -> void:
	var profile: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile("res://items.csv")
	var form: _FORM_SCRIPT = _FORM_SCRIPT.new()
	add_child_autofree(form)
	form.configure(
		profile,
		profile.sources[0]
	)
	var create: Button = form.find_child(
		"CreateSchema",
		true,
		false
	)
	create.pressed.emit()
	var add: Button = form.find_child(
		"AddDefinition",
		true,
		false
	)
	add.pressed.emit()
	assert_eq(
		profile.sources[0].schema.columns.size(),
		1
	)
	var name_field: GFEditorValueField = form.find_child(
		"FieldName",
		true,
		false
	)
	name_field.value_changed.emit(&"id")
	assert_eq(
		profile.sources[0].schema.columns[0].field_name,
		&"id"
	)
	var section: OptionButton = form.find_child(
		"SchemaSection",
		true,
		false
	)
	section.select(1)
	section.item_selected.emit(1)
	add.pressed.emit()
	assert_eq(
		profile.sources[0].schema.indexes.size(),
		1
	)
	profile.sources[0].schema.columns.append(null)
	section.select(2)
	section.item_selected.emit(2)
	add.pressed.emit()
	assert_eq(
		profile.sources[0].schema.references.size(),
		1
	)
	assert_not_null(
		form.find_child(
			"TargetTable",
			true,
			false
		)
	)
	await get_tree().process_frame


func test_dock_exposes_complete_workflow_without_writing_settings() -> void:
	var before: Variant = ProjectSettings.get_setting("gf/config_pipeline/default_profile_path", null)
	var dock: VBoxContainer = _DOCK_SCRIPT.new()
	add_child_autofree(dock)
	for control_name: String in [
		"NewProfile",
		"CreateSample",
		"SaveProfile",
		"Sources",
		"SchemaEditor",
		"DataPreview",
		"Validate",
		"DryRun",
		"Export",
		"RegisterIDs",
		"PublishWithIDs",
		"Compile",
		"ReleaseDiff",
		"Publish",
		"CopyCli",
		"ReadExample",
		"RecoverTransaction",
	]:
		assert_not_null(
			dock.find_child(
				control_name,
				true,
				false
			),
			control_name
		)
	for button_name: String in [
		"Compile",
		"ReleaseDiff",
		"Publish",
	]:
		var button: Button = dock.find_child(
			button_name,
			true,
			false
		) as Button
		assert_false(
			button.text.strip_edges().is_empty(),
			button_name
		)
	var setting_unchanged: bool = ProjectSettings.get_setting("gf/config_pipeline/default_profile_path", null) == before
	assert_true(setting_unchanged)


func test_dock_reports_unsaved_profile_for_workspace_refresh_without_saving_on_revoke() -> void:
	var dock: _DOCK_SCRIPT = _DOCK_SCRIPT.new()
	add_child_autofree(dock)
	assert_true(
		dock.has_method("has_unsaved_workspace_changes"),
		"工作区刷新前必须能够发现配置草稿。"
	)
	if not dock.has_method("has_unsaved_workspace_changes"):
		return
	var session_value: Variant = dock.get("_session")
	assert_true(session_value is _SESSION_SCRIPT)
	if not (session_value is _SESSION_SCRIPT):
		return
	var session: _SESSION_SCRIPT = session_value
	assert_false(dock.has_unsaved_workspace_changes())
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"retained",
		_root_path.path_join("generated")
	)
	assert_true(dock.has_unsaved_workspace_changes())
	var path: String = _root_path.path_join("profile.tres")
	assert_false(
		FileAccess.file_exists(path),
		"发现草稿不应保存 Profile。"
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(path),
			"success"
		)
	)
	assert_false(dock.has_unsaved_workspace_changes())
	var saved_digest: String = FileAccess.get_sha256(path)
	var profile: GFConfigPipelineProfile = session.get_profile()
	profile.version = "unsaved revision"
	session.mark_changed()
	dock.set_editor_context(null)
	assert_same(
		session.get_profile(),
		profile
	)
	assert_true(dock.has_unsaved_workspace_changes())
	assert_eq(
		FileAccess.get_sha256(path),
		saved_digest,
		"撤销上下文只保留内存草稿，不隐式保存。"
	)
	session.clear_profile()
	assert_false(dock.has_unsaved_workspace_changes())
	await get_tree().process_frame


func test_preview_worker_is_pure_bounded_and_cancellable() -> void:
	var path: String = _write("items.csv", "id:int!,name:string\n1,Potion\n")
	var request: Dictionary = {
		"generation": 7,
		"source_path": path,
		"source_format": "csv",
		"table_name": "items",
		"parse_options": {},
	}
	var task: GFEditorBackgroundRequestTask = _TASK_SCRIPT.new()
	var _configured: GFEditorBackgroundRequestTask = task.configure(
		_WORKER_SCRIPT.new(),
		request
	)
	assert_eq(
		task.start(),
		OK
	)
	while task.is_running():
		await get_tree().process_frame
	var result: Dictionary = task.wait_to_finish()
	assert_true(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		GFVariantData.get_option_int(result, "generation"),
		7
	)
	assert_eq(
		GFVariantData.to_text(result["data"][0]["name:string"]),
		"Potion"
	)
	assert_eq(
		GFVariantData.get_option_string(
			GFVariantData.get_option_dictionary(result, "source_receipt"),
			"sha256"
		),
		FileAccess.get_sha256(path)
	)
	var cancelled: _WORKER_SCRIPT = _WORKER_SCRIPT.new()
	cancelled.cancel()
	assert_true(
		GFVariantData.get_option_bool(
			cancelled.run_request(request),
			"cancelled"
		)
	)


func test_background_preflight_rejects_over_budget_and_counts_keyed_json() -> void:
	var rows: Dictionary = {}
	for index: int in range(2001):
		rows[str(index)] = { "id": index, "value": index }
	var path: String = _write(
		"items.json",
		JSON.stringify(rows)
	)
	var source: Dictionary = {
		"source_path": path,
		"source_format": "json",
		"table_name": "items",
		"parse_options": {},
	}
	var preview: Dictionary = _WORKER_SCRIPT.new().run_request(source)
	assert_eq(
		GFVariantData.get_option_int(preview, "record_count"),
		2001
	)
	assert_eq(
		GFVariantData.get_option_array(preview, "data").size(),
		100
	)
	var preflight: Dictionary = (
		_WORKER_SCRIPT.new().run_request(
			{
				"generation": 3,
				"sources": [source],
			}
		)
	)
	assert_false(GFVariantData.get_option_bool(preflight, "success"))
	assert_eq(
		GFVariantData.get_option_int(preflight, "generation"),
		3
	)


func test_actual_pipeline_budget_is_cumulative_and_cli_rejects_before_writing() -> void:
	var first: GFConfigPipelineTableSource = (_PRESET_SCRIPT.make_profile(_write("a.csv", "id:int!,name:string\n1,A\n")).sources[0])
	var second: GFConfigPipelineTableSource = (_PRESET_SCRIPT.make_profile(_write("b.csv", "id:int!,name:string\n1,B\n")).sources[0])
	var result: Dictionary = GFConfigPipeline.new().build_database(
		[first, second],
		{ "max_validation_cells": 3 }
	)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	assert_eq(
		GFVariantData.get_option_string(
			_first_issue(result),
			"kind"
		),
		"validation_cell_budget_exceeded"
	)
	var profile: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile(
		first.source_path,
		"budget",
		_root_path.path_join("generated")
	)
	profile.sources.append(second)
	var profile_path: String = _root_path.path_join("profile.tres")
	assert_eq(
		ResourceSaver.save(profile, profile_path),
		OK
	)
	var command: GFConfigPipelineCommand = GFConfigPipelineCommand.new()
	var cli: Dictionary = command.run(
		[
			"--profile",
			profile_path,
			"--max-validation-cells",
			"3",
			"--max-source-bytes",
			"200",
		]
	)
	assert_false(GFVariantData.get_option_bool(cli, "success"))
	assert_false(FileAccess.file_exists(profile.output_path))
	assert_false(
		GFVariantData.get_option_bool(
			command.run(
				[
					"--profile",
					profile_path,
					"--max-validation-cells",
					"bad",
				]
			),
			"success"
		)
	)


func test_reference_form_survives_save_and_reports_missing_target_location() -> void:
	var source_path: String = _write("items.csv", "id,owner\n1,99\n")
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		source_path,
		"references",
		_root_path.path_join("generated")
	)
	var profile: GFConfigPipelineProfile = session.get_profile()
	var source: GFConfigPipelineTableSource = profile.sources[0]
	source.schema_options["typed_headers"] = false
	source.schema = GFConfigTableSchema.new()
	source.schema.coerce_values = true
	for field_name: StringName in [&"id", &"owner"]:
		var column: GFConfigTableColumn = GFConfigTableColumn.new()
		column.field_name = field_name
		column.value_type = GFConfigTableColumn.ValueType.INT
		source.schema.columns.append(column)
	var target: GFConfigPipelineTableSource = (_PRESET_SCRIPT.make_profile(_write("owners.csv", "id:int!\n2\n")).sources[0])
	profile.sources.append(target)
	var form: _FORM_SCRIPT = _FORM_SCRIPT.new()
	add_child_autofree(form)
	form.configure(profile, source)
	var section: OptionButton = form.find_child(
		"SchemaSection",
		true,
		false
	)
	section.select(2)
	section.item_selected.emit(2)
	var add: Button = form.find_child(
		"AddDefinition",
		true,
		false
	)
	add.pressed.emit()
	var fields: GFEditorValueField = form.find_child(
		"SourceFields",
		true,
		false
	)
	fields.value_changed.emit("owner")
	var target_picker: OptionButton = form.find_child(
		"TargetTable",
		true,
		false
	)
	target_picker.select(2)
	target_picker.item_selected.emit(2)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(_root_path.path_join("references.tres")),
			"success"
		)
	)
	var reopened: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	assert_true(reopened.load_profile(_root_path.path_join("references.tres")))
	assert_eq(
		reopened.get_profile().sources[0].schema.references[0].source_fields,
		PackedStringArray(["owner"])
	)
	assert_eq(
		reopened.get_profile().sources[0].schema.references[0].target_table_name,
		&"owners"
	)
	var result: Dictionary = reopened.run_operation("build", {})
	assert_false(GFVariantData.get_option_bool(result, "success"))
	var issue: Dictionary = _first_issue(GFVariantData.get_option_dictionary(result, "runner_result"))
	assert_eq(
		GFVariantData.get_option_string(issue, "kind"),
		"missing_reference"
	)
	assert_eq(
		GFVariantData.get_option_string(issue, "source"),
		source_path
	)
	assert_eq(
		GFVariantData.get_option_int(issue, "line"),
		2
	)
	assert_eq(
		GFVariantData.get_option_int(issue, "column"),
		2
	)
	assert_false(FileAccess.file_exists(profile.output_path))
	await get_tree().process_frame


func test_source_growth_after_preflight_is_rejected_before_export() -> void:
	var source_path: String = _write("growing.csv", "id:int!,value:int\n1,1\n")
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		source_path,
		"growth",
		_root_path.path_join("generated")
	)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(_root_path.path_join("growth.tres")),
			"success"
		)
	)
	var preflight: Dictionary = (
		_WORKER_SCRIPT.new().run_request(
			{
				"generation": 1,
				"sources": [
					{
						"source_path": source_path,
						"source_format": "csv",
						"table_name": "growing",
						"parse_options": {},
					},
				],
			}
		)
	)
	assert_true(GFVariantData.get_option_bool(preflight, "success"))
	var lines: PackedStringArray = ["id:int!,value:int"]
	for row: int in range(2001):
		var _appended: bool = lines.append(
			"%d,%d"
			% [row, row]
		)
	var _rewritten: String = _write(
		"growing.csv",
		"\n".join(lines)
	)
	var result: Dictionary = session.run_operation(
		"export",
		{ "write_manifest": true }
	)
	assert_false(GFVariantData.get_option_bool(result, "success"))
	var issue: Dictionary = _first_issue(GFVariantData.get_option_dictionary(result, "runner_result"))
	assert_eq(
		GFVariantData.get_option_string(issue, "kind"),
		"validation_cell_budget_exceeded"
	)
	assert_false(FileAccess.file_exists(session.get_profile().output_path))
	assert_false(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(_root_path.path_join("generated"))))


# --- 私有/辅助方法 ---

## 构造显式结构字段 Schema，避免推断路径掩盖类型图复制。
func _schema_with_type(definition: GFConfigTypeDefinition) -> GFConfigTableSchema:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = &"items"
	var column: GFConfigTableColumn = GFConfigTableColumn.new()
	column.field_name = &"payload"
	column.type_definition = definition
	schema.columns = [column]
	return schema


func _make_saved_session() -> _SESSION_SCRIPT:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!\n1\n"),
		"items",
		_root_path
	)
	var profile: CleanupBlockingProfile = CleanupBlockingProfile.new()
	profile.sources.assign(session.get_profile().sources)
	session.set("_profile", profile)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(_root_path.path_join("profile.tres")),
			"success"
		)
	)
	return session


func _arm_save_cleanup_collision(session: _SESSION_SCRIPT) -> void:
	var profile: CleanupBlockingProfile = session.get_profile()
	profile.before_serialize = _block_backup_cleanup
	_blocking_profiles.append(profile)


func _block_backup_cleanup() -> void:
	var directory: DirAccess = DirAccess.open(_root_path)
	directory.include_hidden = true
	for file_name: String in directory.get_files():
		if not file_name.begins_with(".gf-artifact-backup-") or file_name.ends_with(".held"):
			continue
		var path: String = _root_path.path_join(file_name)
		var held: String = path + ".held"
		if _blocked_backups.has(path):
			continue
		assert_eq(
			DirAccess.rename_absolute(path, held),
			OK
		)
		assert_eq(
			DirAccess.make_dir_absolute(path),
			OK
		)
		_blocked_backups[path] = held


func _release_backup_collisions() -> void:
	for profile: CleanupBlockingProfile in _blocking_profiles:
		profile.before_serialize = Callable()
	_blocking_profiles.clear()
	for path: String in _blocked_backups:
		assert_eq(
			DirAccess.remove_absolute(path),
			OK
		)
		assert_eq(
			DirAccess.rename_absolute(
				_blocked_backups[path],
				path
			),
			OK
		)
	_blocked_backups.clear()


func _make_provider(value: Variant) -> GFResourceConfigProvider:
	if value is GFConfigDatabaseResource:
		var database: GFConfigDatabaseResource = value
		return GFResourceConfigProvider.from_database(database)
	return null


func _first_issue(result: Dictionary) -> Dictionary:
	var report: Dictionary = GFVariantData.get_option_dictionary(result, "report")
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	return GFVariantData.as_dictionary(issues[0]) if not issues.is_empty() else {}


func _write(file_name: String, text: String) -> String:
	var path: String = _root_path.path_join(file_name)
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	var _stored: bool = file.store_string(text)
	file.close()
	_files.append(path)
	return path


func _write_xlsx(power_header: String) -> String:
	var path: String = _root_path.path_join("items.xlsx")
	var packer: ZIPPacker = ZIPPacker.new()
	assert_eq(
		packer.open(path),
		OK
	)
	var entries: Dictionary = {
		"xl/workbook.xml": '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Balance" sheetId="1" r:id="rId1"/></sheets></workbook>',
		"xl/_rels/workbook.xml.rels": '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
		"xl/worksheets/sheet1.xml": ('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>Notes</t></is></c></row><row r="2"><c r="A2" t="inlineStr"><is><t>id:int!</t></is></c><c r="B2" t="inlineStr"><is><t>%s</t></is></c></row><row r="3"><c r="A3"><v>1</v></c><c r="B3"><f>2+2</f><v>4</v></c></row></sheetData></worksheet>' % power_header),
	}
	for entry_path: String in entries:
		assert_eq(
			packer.start_file(entry_path),
			OK
		)
		assert_eq(
			packer.write_file(GFVariantData.to_text(entries[entry_path]).to_utf8_buffer()),
			OK
		)
		assert_eq(
			packer.close_file(),
			OK
		)
	assert_eq(
		packer.close(),
		OK
	)
	return path


func _remove_tree(path: String) -> void:
	var directory: DirAccess = DirAccess.open(path)
	if directory == null:
		return
	for file_name: String in directory.get_files():
		var _remove_file: Error = directory.remove(file_name)
	for directory_name: String in directory.get_directories():
		_remove_tree(path.path_join(directory_name))
	var _remove_directory: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_workbench_publishes_the_reviewed_candidate_for_the_same_selection() -> void:
	var session: _SESSION_SCRIPT = _SESSION_SCRIPT.new()
	session.create_profile(
		_write("items.csv", "id:int!,name:string\n1,Potion\n"),
		"items",
		_root_path.path_join("generated")
	)
	var profile: GFConfigPipelineProfile = session.get_profile()
	profile.release_root = _root_path.path_join("releases")
	for consumer: String in ["client", "server"]:
		var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		target.target_id = StringName(consumer)
		target.root_tables = ["items"]
		target.visible_fields = {
			"items": ["id", "name"],
		}
		target.output_path = _root_path.path_join(consumer + ".json")
		profile.consumer_targets.append(target)
	assert_true(
		GFVariantData.get_option_bool(
			session.save_profile(_root_path.path_join("batch.tres")),
			"success"
		)
	)
	var compiled: Dictionary = session.run_operation(
		"compile",
		{ "targets": "client" }
	)
	assert_true(
		GFVariantData.get_option_bool(compiled, "success"),
		str(compiled.get("error"))
	)
	if not compiled.success:
		return
	var batch: String = compiled.runner_result.manifest.batch_id
	var current: String = compiled.runner_result.manifest_path
	assert_false(FileAccess.file_exists(current))
	assert_false("--candidate-batch" in session.make_arguments("publish", {}))
	var args: PackedStringArray = session.make_arguments(
		"publish",
		{ "targets": "client" }
	)
	assert_true("--candidate-batch" in args and batch in args)
	assert_false("--max-validation-cells" in args)
	assert_false("--max-source-bytes" in args)
	var explicit: PackedStringArray = session.make_arguments(
		"publish",
		{ "write_manifest": true, "targets": "client" }
	)
	assert_true("--write-manifest" in explicit)
	var invalid: Dictionary = GFConfigPipelineCommand.new().run(explicit)
	assert_false(GFVariantData.get_option_bool(invalid, "success"))
	assert_string_contains(
		str(invalid.error),
		"candidate_option_not_allowed"
	)
	session.adopt_release_result(
		compiled,
		session.capture_release_inputs()
	)
	assert_false(
		"--candidate-batch" in session.make_arguments(
			"publish",
			{ "targets": "other" }
		)
	)
	var published: Dictionary = session.run_operation(
		"publish",
		{ "targets": "client" }
	)
	assert_true(
		GFVariantData.get_option_bool(published, "success"),
		str(published.get("error"))
	)
	if published.success:
		assert_eq(
			str(
				GFConfigRelease.pin(
					current,
					["client"]
				).get_identity().batch_id
			),
			batch
		)
