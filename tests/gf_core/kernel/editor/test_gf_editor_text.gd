extends GutTest

const FIXTURE: String = "res://tests/gf_core/kernel/editor/fixtures/editor_text_override.json"
const SETTING: String = "gf/editor/text_catalog"
const TOOL_ROOT: String = "res://tests/gf_core/kernel/editor/fixtures/star_map_tool"
const PLUGIN_SETTINGS = preload("res://addons/gf/kernel/editor/gf_plugin_project_settings.gd")
const FLAGS = preload("res://addons/gf/kernel/editor/gf_editor_flags_menu.gd")
const ACTIONS = preload("res://addons/gf/kernel/editor/gf_plugin_actions.gd")
const MENU = preload("res://addons/gf/kernel/editor/gf_plugin_menu.gd")
const DOCK_TOOLS = preload("res://addons/gf/kernel/editor/gf_plugin_dock_tools.gd")
const TASK_HOST = preload("res://addons/gf/kernel/editor/workspace/gf_workspace_task_host.gd")
const HOME = preload("res://addons/gf/kernel/editor/workspace/gf_workspace_home.gd")
const EXTENSIONS = preload("res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd")
const CAPTURE = preload("res://addons/gf/tools/project_layout/editor/gf_project_layout_editor_snapshot_builder.gd")
const WORKSPACE = preload("res://addons/gf/kernel/editor/gf_editor_workspace_dock.gd")
const PRESENTATION = preload("res://addons/gf/kernel/editor/gf_project_setting_presentation_catalog.gd")
var _had_setting: bool
var _saved_setting: Variant
var _saved_language: String


func before_each() -> void:
	_had_setting = ProjectSettings.has_setting(SETTING)
	_saved_setting = ProjectSettings.get_setting(SETTING, "")
	_saved_language = GFEditorText.get_language()
	ProjectSettings.set_setting(SETTING, FIXTURE)
	GFEditorText.reload_catalogs("fr_CA")


func after_each() -> void:
	ProjectSettings.set_setting(
		SETTING,
		_saved_setting if _had_setting else null
	)
	GFEditorText.reload_catalogs(_saved_language)


func test_full_favorites_allow_removing_one_unregistered_task_from_the_map() -> void:
	var home: HOME = HOME.new()
	add_child_autofree(home)
	for index: int in range(32):
		var _added: bool = home._favorites.append("retired_%d:open" % index)
	home.set_editor_context(GFEditorToolContext.new())
	home._toggle_favorite("guide_menu")
	assert_false(home._favorites.has("guide_menu"))
	var removed_button_id: int = 0
	for child: Node in home._list.get_children():
		if child is Button and (child as Button).text.contains("retired_0:open"):
			removed_button_id = child.get_instance_id()
			(child as Button).pressed.emit()
			break
	assert_ne(removed_button_id, 0)
	home._toggle_favorite("guide_menu")
	assert_true(home._favorites.has("guide_menu"))
	assert_eq(
		home._favorites.size(),
		32
	)
	await get_tree().process_frame
	await get_tree().process_frame
	assert_false(is_instance_id_valid(removed_button_id))


func test_character_arguments_survive_json_and_literal_percent_matches_the_log() -> void:
	var original: Dictionary = GFDiagnosticMessage.create(
		"project.tools.character",
		"Key %c",
		[65]
	)
	var restored: Dictionary = JSON.parse_string(JSON.stringify(original))
	assert_eq(
		GFEditorText.present_diagnostic(restored, "zh_CN"),
		"按键 A"
	)
	var percent: Dictionary = GFDiagnosticMessage.create("project.tools.progress", "100%%")
	assert_eq(
		GFDiagnosticMessage.raw_text(percent),
		"100%"
	)
	assert_eq(
		GFDiagnosticMessage.raw_text(GFDiagnosticMessage.create("", "100%%")),
		"100%%"
	)


func test_int64_diagnostics_keep_exact_values_in_nested_reports_after_json_file_round_trip() -> void:
	var path: String = "user://gf_int64_report_%d.json" % Time.get_ticks_usec()
	var numbers: Array[int] = [
		9007199254740991,
		9007199254740992,
		9007199254740993,
		-9007199254740993,
		9223372036854775807,
		-9223372036854775807 - 1,
	]
	for number: int in numbers:
		var unit: Dictionary = GFDiagnosticMessage.create(
			"project.tools.unit_id",
			"Unit %d",
			[number]
		)
		var cause: Dictionary = GFDiagnosticMessage.create(
			"project.tools.unit_cause",
			"Cause: %s",
			[unit]
		)
		var raw: String = "Cause: Unit %d" % number
		var translated: String = "原因：单位 %d" % number
		assert_eq(
			GFDiagnosticMessage.raw_text(cause),
			raw
		)
		assert_eq(
			GFEditorText.present_diagnostic(cause, "zh_CN"),
			translated
		)
		for payload: String in [
			JSON.stringify(cause),
			JSON.stringify(
				cause,
				"",
				true,
				true
			),
			GFReportValueCodec.stringify_json_compatible(cause),
		]:
			var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
			assert_not_null(file)
			if file == null:
				return
			assert_true(file.store_string(payload))
			file.close()
			var restored: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(FileAccess.get_file_as_string(path)))
			assert_eq(
				GFDiagnosticMessage.raw_text(restored),
				raw
			)
			assert_eq(
				GFEditorText.present_diagnostic(restored, "en"),
				raw
			)
			assert_eq(
				GFEditorText.present_diagnostic(restored, "zh_CN"),
				translated
			)
	assert_eq(
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path)),
		OK
	)


func test_finite_large_float_keeps_its_translated_float_format() -> void:
	var number: float = 1.0e18
	var weight: Dictionary = GFDiagnosticMessage.create(
		"project.tools.weight",
		"Raw %.3f",
		[number]
	)
	var restored: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(JSON.stringify(weight)))
	for record: Dictionary in [weight, restored]:
		assert_eq(
			GFEditorText.present_diagnostic(record, "en"),
			"Weight %.3f" % number
		)
		assert_eq(
			GFEditorText.present_diagnostic(record, "zh_CN"),
			"重量 %.3f" % number
		)


func test_missing_or_damaged_float_metadata_preserves_the_nested_raw_message() -> void:
	var weight: Dictionary = GFDiagnosticMessage.create(
		"project.tools.weight",
		"Raw %.3f",
		[0.0014999999999999996]
	)
	var restored: Dictionary = JSON.parse_string(JSON.stringify(weight))
	var exact: Dictionary = restored["float_arguments"]
	var _erased: bool = restored.erase("float_arguments")
	assert_eq(
		GFEditorText.present_diagnostic(restored, "zh_CN"),
		"Raw 0.001"
	)
	for invalid: Variant in [
		{ "0": "not a hex number" },
		{ "0": "000000000000f07f" },
		{ "0": "0000000000000040" },
		{ "0": 0.0015 },
		[],
	]:
		restored["float_arguments"] = invalid
		var cause: Dictionary = GFDiagnosticMessage.create(
			"project.tools.unit_cause",
			"Cause: %s",
			[restored]
		)
		assert_eq(
			GFEditorText.present_diagnostic(cause, "zh_CN"),
			"原因：Raw 0.001"
		)
	restored["float_arguments"] = exact
	restored["arguments"] = [0.002]
	assert_eq(
		GFEditorText.present_diagnostic(restored, "zh_CN"),
		"Raw 0.001"
	)


func test_ambiguous_or_invalid_integer_preserves_affected_diagnostic_raw_text() -> void:
	var unit: Dictionary = GFDiagnosticMessage.create(
		"project.tools.unit_id",
		"Unit %d",
		[9007199254740993]
	)
	var raw: String = GFDiagnosticMessage.raw_text(unit)
	var _removed: bool = unit.erase("integer_arguments")
	var legacy: Dictionary = GFVariantData.as_dictionary(JSON.parse_string(JSON.stringify(unit)))
	assert_eq(
		GFEditorText.present_diagnostic(legacy, "zh_CN"),
		raw
	)
	var cause: Dictionary = GFDiagnosticMessage.create(
		"project.tools.unit_cause",
		"Cause: %s",
		[legacy]
	)
	assert_eq(
		GFEditorText.present_diagnostic(cause, "zh_CN"),
		"原因：" + raw
	)
	var exact_marker: Dictionary = {
		"__gf_variant__": {
			"version": 1,
			"type": "Int64",
			"value": "9007199254740993",
		},
	}
	unit["arguments"] = [exact_marker]
	assert_eq(
		GFEditorText.present_diagnostic(unit, "zh_CN"),
		"单位 9007199254740993"
	)
	for bad_marker: Dictionary in [
		{
			"__gf_variant__": {
				"version": 1,
				"type": "Int64",
				"value": "9223372036854775808",
			},
		},
		{
			"__gf_variant__": {
				"version": 1,
				"type": "Int64",
				"value": "-9223372036854775809",
			},
		},
		{
			"__gf_variant__": {
				"version": 1,
				"type": "Int64",
				"value": "01",
			},
		},
		{
			"__gf_variant__": {
				"version": 2,
				"type": "Int64",
				"value": "12",
			},
		},
	]:
		unit["arguments"] = [bad_marker]
		assert_eq(
			GFEditorText.present_diagnostic(unit, "zh_CN"),
			raw
		)
	unit["arguments"] = [12]
	unit["integer_arguments"] = { "0": "13" }
	assert_eq(
		GFEditorText.present_diagnostic(unit, "zh_CN"),
		raw
	)


func test_summary_keeps_a_project_override_and_localizes_only_framework_subjects() -> void:
	var project_report: ProjectSummary = ProjectSummary.new()
	project_report.apply_dict(GFValidationReport.new().to_dict())
	var snapshot: Dictionary = project_report.to_dict()
	var summary: String = snapshot["summary"]
	assert_eq(summary, "Validation report is healthy.")
	assert_false(snapshot.has("summary_diagnostic"))
	assert_eq(
		project_report.make_summary(),
		summary
	)
	var exported: Dictionary = project_report.to_json_compatible_dict()
	for locale: String in ["en", "zh_CN"]:
		GFEditorText.reload_catalogs(locale)
		assert_eq(
			GFEditorText.report_field(
				"",
				exported,
				"summary"
			),
			"Validation report is healthy."
		)
	project_report.summary_value = "My project text"
	var custom_summary: String = project_report.to_dict()["summary"]
	assert_eq(custom_summary, "My project text")
	project_report.summary_value = GFDiagnosticMessage.create(
		"project.tools.unit_id",
		"Unit %d",
		[12]
	)
	var project_keyed: Dictionary = project_report.to_dict()
	var project_diagnostic: Dictionary = project_keyed["summary_diagnostic"]
	assert_eq(
		GFEditorText.present_diagnostic(project_diagnostic, "zh_CN"),
		"单位 12"
	)
	var common: Dictionary = GFValidationReport.new().to_dict()
	assert_eq(
		GFEditorText.present_diagnostic(
			GFVariantData.get_option_dictionary(common, "summary_diagnostic"),
			"zh_CN"
		),
		"校验报告 校验通过。"
	)
	var custom: Dictionary = GFValidationReport.summary_diagnostic(
		"Validation report",
		0,
		0
	)
	assert_eq(
		GFEditorText.present_diagnostic(custom, "zh_CN"),
		"Validation report 校验通过。"
	)


func test_saved_catalog_can_revert_to_builtins_and_be_selected_again() -> void:
	var saved_initial: Variant = ProjectSettings.property_get_revert(SETTING)
	ProjectSettings.set_setting(SETTING, null)
	ProjectSettings.set_setting(SETTING, FIXTURE)
	PLUGIN_SETTINGS.ensure_all()
	assert_eq(
		str(ProjectSettings.get_setting(SETTING)),
		FIXTURE
	)
	assert_true(ProjectSettings.property_can_revert(SETTING))
	var revert_value: Variant = ProjectSettings.property_get_revert(SETTING)
	assert_eq(
		typeof(revert_value),
		TYPE_STRING
	)
	assert_eq(
		str(revert_value),
		""
	)
	ProjectSettings.set_setting(SETTING, revert_value)
	GFEditorText.reload_catalogs("zh_CN")
	assert_eq(
		GFEditorText.text("editor.selection.mixed_values"),
		"多个值"
	)
	assert_eq(
		GFEditorText.text("project.tools.greeting"),
		"project.tools.greeting"
	)
	ProjectSettings.set_setting(SETTING, FIXTURE)
	GFEditorText.reload_catalogs("zh_CN")
	assert_eq(
		GFEditorText.text("editor.selection.mixed_values"),
		"所选资源的值不同"
	)
	ProjectSettings.set_initial_value(SETTING, saved_initial)


func test_enabled_tool_catalog_can_be_overridden_reset_disabled_and_reenabled() -> void:
	var manifest: GFExtensionManifest = GFExtensionManifest.from_json_file(TOOL_ROOT.path_join("gf_extension.json"))
	var records: Array[Dictionary] = GFExtensionSelectionDiscovery.get_tool_contribution_records(
		"editor_text_catalog_paths",
		[manifest],
		["studio.star_map"]
	)
	assert_eq(
		records,
		[
			{ "path": TOOL_ROOT.path_join("editor/text.json"), "extension_id": "studio.star_map", },
		]
	)
	assert_true(GFEditorText.replace_tool_catalogs(records).is_empty())
	assert_eq(
		GFEditorText.text("studio.star_map:validate", "zh_CN"),
		"检查地图"
	)
	assert_eq(
		GFEditorText.text("studio.star_map:stars", "zh_CN") % 3,
		"星体数 3"
	)
	ProjectSettings.set_setting(SETTING, "")
	GFEditorText.reload_catalogs("zh_CN")
	assert_eq(
		GFEditorText.text("studio.star_map:validate"),
		"校验星图"
	)
	assert_eq(
		GFEditorText.text("studio.star_map:validate", "fr_CA"),
		"Validate star map"
	)
	ProjectSettings.set_setting(SETTING, FIXTURE)
	var disabled: Array[Dictionary] = GFExtensionSelectionDiscovery.get_tool_contribution_records(
		"editor_text_catalog_paths",
		[manifest],
		[]
	)
	assert_true(disabled.is_empty())
	assert_true(GFEditorText.replace_tool_catalogs(disabled).is_empty())
	assert_eq(
		GFEditorText.text("studio.star_map:validate", "en"),
		"studio.star_map:validate"
	)
	assert_eq(
		GFEditorText.text("project.tools.greeting", "en"),
		"Selected: %s"
	)
	assert_true(GFEditorText.replace_tool_catalogs(records).is_empty())
	assert_eq(
		GFEditorText.display("@gf:studio.star_map:validate", "en"),
		"Check map"
	)
	var _cleared: Array[Dictionary] = GFEditorText.replace_tool_catalogs([])


func test_tool_catalog_conflicts_identify_sources_and_keep_unrelated_keys() -> void:
	var base: Dictionary = { "extension_id": "studio.star_map", "path": TOOL_ROOT.path_join("editor/text.json"), }
	var conflict: Dictionary = { "extension_id": "studio.star_map", "path": TOOL_ROOT.path_join("editor/conflicts.json"), }
	var records: Array[Dictionary] = [base, conflict]
	for _iteration: int in 2:
		var issues: Array[String] = GFDiagnosticMessage.messages(GFEditorText.replace_tool_catalogs(records))
		assert_eq(
			issues.size(),
			3
		)
		var detail: String = "\n".join(issues)
		assert_string_contains(detail, "Duplicate editor text key studio.star_map:validate for studio.star_map")
		assert_string_contains(
			detail,
			str(base.path)
		)
		assert_string_contains(
			detail,
			str(conflict.path)
		)
		assert_string_contains(detail, "studio.other:validate")
		assert_string_contains(detail, "studio.star_map:missing")
		assert_eq(
			GFEditorText.text("studio.star_map:validate", "en"),
			"studio.star_map:validate"
		)
		assert_eq(
			GFEditorText.text("studio.star_map:preview", "en"),
			"Preview"
		)
		records.reverse()
	var other: Dictionary = { "extension_id": "studio.other", "path": conflict.path, }
	var rejected: Array[String] = GFDiagnosticMessage.messages(GFEditorText.replace_tool_catalogs([base, other]))
	assert_string_contains(
		"\n".join(rejected),
		"studio.star_map:validate in %s for studio.other" % str(other.path)
	)
	assert_eq(
		GFEditorText.text("studio.star_map:validate", "zh_CN"),
		"检查地图"
	)
	assert_eq(
		GFEditorText.text("studio.other:validate", "en"),
		"Validate orbit"
	)
	var _cleared: Array[Dictionary] = GFEditorText.replace_tool_catalogs([])


func test_duplicate_json_member_rejects_that_tool_catalog() -> void:
	var path: String = "user://gf_tool_text_duplicate_%d.json" % Time.get_ticks_usec()
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_not_null(file)
	if file == null:
		return
	var _stored: bool = file.store_string('{"studio.star_map:validate":{"en":"First","en":"Second"}}')
	file.close()
	var record: Dictionary = { "extension_id": "studio.star_map", "path": path, }
	var issues: Array[String] = GFDiagnosticMessage.messages(GFEditorText.replace_tool_catalogs([record]))
	var _removed: Error = DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	assert_eq(
		issues,
		["Cannot read editor text catalog for studio.star_map at %s (duplicate_member)." % path]
	)
	assert_eq(
		GFEditorText.text("studio.star_map:validate", "en"),
		"studio.star_map:validate"
	)


func test_project_overrides_one_key_in_both_multi_selection_controls() -> void:
	var field: GFEditorValueField = GFEditorValueField.new()
	add_child_autofree(field)
	field.configure(
		{
			"name": "mode",
			"type": TYPE_INT,
			"hint": PROPERTY_HINT_ENUM,
			"hint_string": "Project One:11,Project Two:18",
		},
		11
	)
	assert_true(field.show_mixed_enum())
	var options: OptionButton = field.find_children(
		"*",
		"OptionButton",
		true,
		false
	)[0]
	assert_eq(options.text, "Valeurs du projet")
	assert_false(options.can_auto_translate())
	assert_eq(options.selected, -1)
	assert_eq(
		options.get_item_text(0),
		"Project One"
	)
	var flags: FLAGS = FLAGS.new("Project One:1,Project Two:2")
	add_child_autofree(flags)
	flags.set_masks(0, 1)
	assert_eq(flags.text, "Valeurs du projet")
	assert_eq(
		flags.get_popup().get_item_text(0),
		"Sélection partielle · Project One"
	)
	options.select(1)
	options.item_selected.emit(1)
	var stored_value: int = field.get_value()
	assert_eq(stored_value, 18)


func test_flags_summary_uses_the_active_language_and_project_separator() -> void:
	var flags: FLAGS = FLAGS.new("Read:1,Write:2")
	add_child_autofree(flags)
	var summaries: Dictionary[String, String] = {
		"en": "Read, Write",
		"zh_CN": "Read、Write",
		"fr_CA": "Read · Write",
	}
	for locale: String in summaries:
		GFEditorText.reload_catalogs(locale)
		flags.set_masks(3, 3)
		assert_eq(
			flags.text,
			summaries[locale]
		)


func test_language_fallback_and_format_contract_are_independent_per_key() -> void:
	assert_eq(
		GFEditorText.text("editor.selection.mixed_values", "sr_Latn_RS"),
		"Više vrednosti"
	)
	assert_eq(
		GFEditorText.text("editor.selection.mixed_values", "en"),
		"Multiple values"
	)
	assert_eq(
		GFEditorText.text("editor.selection.mixed_values", "zh_CN"),
		"所选资源的值不同"
	)
	assert_eq(
		GFEditorText.text("editor.selection.mixed_values", "ja"),
		"Multiple values"
	)
	assert_eq(
		GFEditorText.text("editor.common.cancel", "zh_CN"),
		"取消"
	)
	assert_eq(
		GFEditorText.text("editor.common.cancel", "en"),
		"Dismiss"
	)
	assert_eq(
		GFEditorText.text("editor.selection.undeclared_bits", "zh_CN") % 8,
		"未声明位 8"
	)
	assert_eq(
		GFEditorText.text("editor.selection.undeclared_bits", "fr"),
		GFEditorText.text("editor.selection.undeclared_bits", "en")
	)
	assert_eq(
		GFEditorText.text("project.tools.greeting") % "人物/été",
		"Sélection : 人物/été"
	)
	assert_eq(
		GFEditorText.text("project.unknown"),
		"project.unknown"
	)


func test_contribution_projection_preserves_project_data_and_unmarked_text() -> void:
	var source: Dictionary = {
		"source_id": "example.task",
		"title": "@gf:editor.selection.mixed_values",
		"description": "多个值",
		"keywords": ["@gf:editor.common.cancel", "My keyword"],
	}
	var presented: Dictionary = GFEditorText.present_record(source)
	assert_eq(
		str(presented.title),
		"Valeurs du projet"
	)
	assert_eq(
		str(presented.description),
		"多个值"
	)
	assert_eq(
		str(presented.source_id),
		str(source.source_id)
	)
	var translated_keywords: Array = presented.keywords
	assert_eq(
		translated_keywords,
		["Dismiss", "My keyword"]
	)
	assert_eq(
		str(source.keywords[0]),
		"@gf:editor.common.cancel"
	)
	var original_keywords: Array = source.keywords
	var packed: Dictionary = { "keywords": PackedStringArray(original_keywords) }
	var translated_packed: PackedStringArray = GFEditorText.present_record(packed).keywords
	assert_eq(
		translated_packed,
		PackedStringArray(["Dismiss", "My keyword"])
	)
	assert_eq(
		str(packed.keywords[0]),
		"@gf:editor.common.cancel"
	)


func test_unknown_report_text_and_game_language_are_preserved() -> void:
	var game_language: String = TranslationServer.get_locale()
	GFEditorText.reload_catalogs("en")
	assert_eq(
		TranslationServer.get_locale(),
		game_language
	)
	assert_eq(
		GFEditorText.report("editor", "清单 JSON 无效：res://项目/été.json"),
		"清单 JSON 无效：res://项目/été.json"
	)
	assert_eq(
		GFEditorText.report("editor", "/项目/unknown(999)"),
		"/项目/unknown(999)"
	)


func test_about_dialog_uses_the_same_contact_templates_as_plain_text() -> void:
	var dock: WORKSPACE = WORKSPACE.new()
	add_child_autofree(dock)
	dock.show_about_dialog()
	var body: RichTextLabel = dock.find_child(
		"AboutText",
		true,
		false
	) as RichTextLabel
	assert_not_null(body)
	if body != null:
		for contact: String in [
			"Courriel [GF]",
			"Messagerie / 微信",
			"Compte QQ",
		]:
			assert_string_contains(
				body.get_parsed_text(),
				contact
			)
			assert_string_contains(
				dock.get_about_text(),
				contact
			)
		assert_string_contains(
			body.text,
			"[url=mailto:" + WORKSPACE.CONTACT_EMAIL + "]"
		)


func test_project_setting_translations_prefer_matching_script_before_other_variants() -> void:
	var catalog: PRESENTATION = PRESENTATION.new()
	var labels: Dictionary = {
		"en": "English",
		"sr_Cyrl": "Ћирилица",
		"sr_Latn": "Latinica",
	}
	catalog.configure(
		[
			{
				"name": "example/mode",
				"editor_labels": labels,
				"editor_descriptions": labels,
				"editor_enum_labels": { "mode": labels },
			},
		]
	)
	var result: Dictionary = catalog.get_presentation("example/mode", "sr-Latn-RS")
	assert_eq(
		str(result.get("label")),
		"Latinica"
	)
	assert_eq(
		str(result.get("description")),
		"Latinica"
	)
	assert_eq(
		GFVariantData.get_option_dictionary(result, "enum_labels"),
		{ "mode": "Latinica" }
	)


func test_overridden_menu_groups_and_implicit_tasks_do_not_interpret_rendered_text_again() -> void:
	var actions: ACTIONS = ACTIONS.new()
	actions._setup_menu_actions(
		[
			{
				"source_id": "test.first",
				"type": "Example",
				"label": "@gf:project.tools.literal",
				"section": "@gf:project.tools.caption_a",
				"menu_id": 5147,
			},
			{
				"source_id": "test.second",
				"type": "Second",
				"label": "@gf:project.tools.literal",
				"section": "@gf:project.tools.caption_b",
				"menu_id": 5148,
			},
		]
	)
	var records: Array = actions.get_menu_entries().filter(
		func(record: Dictionary) -> bool:
			return record.get("id") in [5147, 5148]
	)
	assert_eq(
		records.size(),
		2
	)
	var menu: MENU = MENU.new()
	menu._menu = PopupMenu.new()
	add_child_autofree(menu._menu)
	menu._populate_menu(records)
	assert_eq(menu._menu.item_count, 4)
	for index: int in [0, 2]:
		assert_true(menu._menu.is_item_separator(index))
		assert_eq(
			menu._menu.get_item_text(index),
			"Identique"
		)
		assert_eq(
			menu._menu.get_item_text(index + 1),
			"@gf:editor.common.cancel"
		)
	var tools: DOCK_TOOLS = DOCK_TOOLS.new()
	var extension: Dictionary = {
		"extension_id": "example.tool",
		"path": "res://addons/example/dock.gd",
		"display_name": "@gf:project.tools.literal",
	}
	assert_eq(
		tools._get_extension_dock_label(
			extension,
			str(extension.path),
			1
		),
		"@gf:editor.common.cancel"
	)
	extension.display_name = "Custom tool"
	assert_eq(
		tools._get_extension_dock_label(
			extension,
			str(extension.path),
			1
		),
		"Custom tool"
	)
	var path: String = "res://tests/gf_core/kernel/editor/fixtures/gf_workspace_passive_page.gd"
	tools.set_standard_dock_records(
		[
			{
				"source_id": "test.page",
				"path": path,
				"label": "@gf:project.tools.literal",
			},
		]
	)
	tools._dock_records = tools._collect_core_dock_records()
	var tasks: Array[Dictionary] = []
	tools._append_page_tasks(tasks)
	var host: TASK_HOST = TASK_HOST.new()
	host.configure(
		tasks,
		[],
		tools._dock_records,
		self
	)
	var matched: Array = host.get_workspace_tasks().filter(
		func(task: Dictionary) -> bool:
			return task.get("source_id") == "test.page.open"
	)
	assert_eq(
		matched.size(),
		1
	)
	if not matched.is_empty():
		var task: Dictionary = matched[0]
		assert_eq(
			str(task.title),
			"@gf:editor.common.cancel"
		)


func test_empty_keyword_arrays_do_not_match_a_bracket_search() -> void:
	var home: HOME = HOME.new()
	add_child_autofree(home)
	home._tasks = [
		{
			"source_id": "test.empty",
			"title": "Empty",
			"keywords": [],
			"available": true,
		},
		{
			"source_id": "test.brackets",
			"title": "Brackets",
			"keywords": ["[]"],
			"available": true,
		},
	]
	home._search.text = "[]"
	home._rebuild()
	var matched: Array[String] = []
	for node: Node in home._list.find_children(
		"*",
		"Button",
		true,
		false
	):
		var button: Button = node as Button
		if button.text.ends_with(" · Brackets") or button.text.ends_with(" · Empty"):
			matched.append(button.text.get_slice(" · ", 1))
	assert_eq(
		matched,
		["Brackets"]
	)


func test_layout_details_translate_messages_and_keep_original_evidence_and_reports() -> void:
	GFEditorText.reload_catalogs("en")
	var dock: GFProjectLayoutDock = GFProjectLayoutDock.new()
	add_child_autofree(dock)
	var step: String = "核对观察证据与所选 profile 是否属于同一项目范围。"
	var message: String = "已记录的引用依赖此路径；移动或删除前必须审查引用改写。"
	var explanation: Dictionary = {
		"observation": "项目结构缺少必需目录：演示/app。",
		"implication": "该问题阻止当前结构通过所选 profile；应先核对证据和 profile 权威。",
		"next_steps": [step],
		"evidence": [
			{ "path": step },
		],
	}
	GFDiagnosticMessage.set_field(
		explanation,
		"observation",
		GFDiagnosticMessage.create(
			"project_layout.required_project_directory_missing",
			"项目结构缺少必需目录：%s。",
			["演示/app"]
		)
	)
	var original: Dictionary = explanation.duplicate(true)
	dock._adopt_query_result(
		{ "explanation": explanation },
		"explain_finding"
	)
	var shown: Dictionary = JSON.parse_string(dock._finding_details.text)
	var expected: Dictionary = original.duplicate()
	expected["observation"] = "Required project directory missing: 演示/app."
	expected["implication"] = GFEditorText.report(
		"project_layout",
		str(original.implication)
	)
	expected["next_steps"] = ["Verify that the observed evidence and the selected profile cover the same project scope."]
	assert_eq(shown, expected)
	assert_eq(explanation, original)
	var impact: Dictionary = {
		"blockers": [
			{ "path": step, "message": message },
		],
	}
	var raw: Dictionary = impact.duplicate(true)
	var expected_impact: Dictionary = impact.duplicate(true)
	expected_impact.blockers[0].message = GFEditorText.report("project_layout", message)
	dock._adopt_query_result(
		{ "impact": impact },
		"analyze_change_impact"
	)
	var displayed_impact: Dictionary = JSON.parse_string(dock._impact_output.text)
	var original_impact: Dictionary = dock.get_last_result().impact
	assert_eq(displayed_impact, expected_impact)
	assert_eq(original_impact, raw)
	dock._last_plan = impact
	dock._render_results()
	var displayed_plan: Dictionary = JSON.parse_string(dock._plan_output.text)
	var original_plan: Dictionary = dock.get_last_result().plan
	assert_eq(displayed_plan, expected_impact)
	assert_eq(original_plan, raw)


func test_validation_reports_remain_stable_and_failure_panels_render_the_active_language() -> void:
	var action: GFEditorActionDefinition = GFEditorActionDefinition.new()
	action.enabled = false
	var registry: GFEditorCommandRegistry = GFEditorCommandRegistry.new()
	var options: GFEditorToolOptionSchema = GFEditorToolOptionSchema.new()
	var manifest: GFExtensionManifest = GFExtensionManifest.new()
	var manager: EXTENSIONS = EXTENSIONS.new()
	add_child_autofree(manager)
	var dock: GFProjectLayoutDock = GFProjectLayoutDock.new()
	add_child_autofree(dock)
	var expected: Array = []
	for language: String in ["zh_CN", "en"]:
		GFEditorText.reload_catalogs(language)
		manager.set_editor_context(GFEditorToolContext.new())
		assert_string_contains(
			manager._apply_status_label.text,
			GFEditorText.text("editor.apply.refresh_host_unavailable")
		)
		var capture: CAPTURE = CAPTURE.new()
		assert_eq(
			capture.begin("relative/source"),
			ERR_INVALID_PARAMETER
		)
		var progress: Dictionary = capture.get_progress()
		var capture_issue: Dictionary = progress.issues[0]
		var reports: Array = [
			action.get_invocation_report(),
			registry.invoke_action(&"missing"),
			options.validate_values({ "unknown_key": 1 }),
			manifest.get_validation_errors(),
			progress,
		]
		if expected.is_empty():
			expected = reports.duplicate(true)
		else:
			assert_eq(reports, expected)
		assert_eq(
			str(reports[0].message),
			"动作已禁用。"
		)
		assert_has(
			manifest.get_validation_errors(),
			"version is required"
		)
		manager._show_manifest_details(manifest)
		assert_string_contains(
			manager._details_output.text,
			"必须填写 version。" if language == "zh_CN" else "version is required."
		)
		dock._render_capture_failure(progress)
		assert_string_contains(
			dock._overview_output.text,
			GFEditorText.report(
				"project_layout",
				str(capture_issue.message)
			)
		)
		var original_progress: Dictionary = expected[4]
		assert_eq(
			capture.get_progress(),
			original_progress
		)
		assert_eq(
			capture.make_snapshot(),
			{}
		)


func test_catalog_conflict_preserves_both_paths_in_the_extension_manager() -> void:
	var root: String = "user://gf_catalog_%d" % Time.get_ticks_usec()
	var folder: String = root.path_join("tools and defaults")
	assert_eq(
		DirAccess.make_dir_recursive_absolute(folder),
		OK
	)
	var left: String = folder.path_join("a.json")
	var right: String = root.path_join("settings and names.json")
	var records: Array[Dictionary] = []
	for path: String in [left, right]:
		var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
		assert_not_null(file)
		assert_true(file.store_string('{"studio.star_map:test":{"en":"Test"}}'))
		file.close()
		records.append({ "extension_id": "studio.star_map", "path": path })
	var issues: Array[Dictionary] = GFEditorText.replace_tool_catalogs(records)
	assert_eq(
		issues.size(),
		1
	)
	var issue: Dictionary = issues[0]
	assert_eq(
		str(issue["id"]),
		"editor.catalog.duplicate_key"
	)
	assert_eq(
		GFVariantData.get_option_array(issue, "arguments"),
		[
			"studio.star_map:test",
			"studio.star_map",
			left,
			right,
		]
	)
	var host: ApplyHost = ApplyHost.new()
	host.result = {
		"status": "partial",
		"generation": 1,
		"issues": GFDiagnosticMessage.messages(issues),
		"issues_diagnostics": { "0": issue },
	}
	var context: GFEditorToolContext = GFEditorToolContext.new()
	context.bind_contribution_refresh_host(host)
	var manager: EXTENSIONS = EXTENSIONS.new()
	add_child_autofree(manager)
	for locale: String in ["zh_CN", "en"]:
		GFEditorText.reload_catalogs(locale)
		manager.set_editor_context(context)
		var separator: String = " 和 " if locale == "zh_CN" else " and "
		assert_string_contains(
			manager._apply_status_label.text,
			left + separator + right
		)
	assert_true(str(issue["message"]).contains(left + " and " + right))
	var _cleared: Array[Dictionary] = GFEditorText.replace_tool_catalogs([])
	for path: String in [
		left,
		right,
		folder,
		root,
	]:
		assert_eq(
			DirAccess.remove_absolute(path),
			OK
		)


func test_malformed_override_keeps_the_usable_settings_tooltip() -> void:
	var catalog: PRESENTATION = PRESENTATION.new()
	assert_eq(
		catalog._make_tooltip(
			"Help",
			"gf/test",
			"en"
		),
		"Help\n\nProject setting: gf/test"
	)


class ProjectSummary:
	extends GFValidationReport

	var summary_value: Variant = "Validation report is healthy."

	func _make_summary_value(_subject_override: String, _subject_key: String) -> Variant:
		return summary_value


class ApplyHost extends RefCounted:
	var result: Dictionary

	func get_editor_contribution_apply_report() -> Dictionary:
		return result
