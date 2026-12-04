extends GutTest

const INDEX: String = "res://addons/gf/editor_text_catalogs.json"
const _ASSET_BROWSER = preload("res://addons/gf/tools/asset_browser/editor/gf_asset_browser_dock.gd")
const _SAVE_GRAPH = preload("res://addons/gf/extensions/save/editor/gf_save_graph_dock.gd")
var _letters: RegEx = RegEx.create_from_string("\\p{L}")
var _fields: RegEx = RegEx.create_from_string("%[-+0-9.*]*[sdifoxXvc%]")
var _localized_node_name: RegEx = RegEx.create_from_string(r'(?m)^\s*(?:[\w.]+\.)?name\s*=\s*(?:GFEditorText\s*\.\s*(?:text|display|report)\s*\(|"[^"\n]*(?:\p{Han}|\p{L} \p{L})[^"\n]*")')
var _literal_history_name: RegEx = RegEx.create_from_string(r'(?m)^\s*(?:[\w.]+\.)?command_name\s*=\s*"[^"\n]*\p{L}[^"\n]*"')


func test_identity_guard_recognizes_a_title_used_as_a_node_name() -> void:
	assert_not_null(_localized_node_name.search('page.name = "问题与解释"'))
	assert_not_null(_localized_node_name.search('name = GFEditorText.text("editor.example")'))
	assert_null(_localized_node_name.search('page.name = "Findings"'))
	assert_null(_localized_node_name.search('tabs.set_tab_title(index, GFEditorText.text("editor.example"))'))
	assert_not_null(_literal_history_name.search('command_name = "Place 3D Scene"'))


func test_shipped_translations_and_editor_references_are_complete() -> void:
	var catalogs: Dictionary = _object(INDEX)
	assert_false(catalogs.is_empty())
	var keys: Dictionary = {}
	var issues: PackedStringArray = []
	var format: RegEx = RegEx.create_from_string("%[-+0-9.*]*[sdifoxXvc%]")
	for path: String in catalogs.values():
		var entries: Dictionary = _object(path)
		var report_sources: Dictionary = {}
		assert_false(
			entries.is_empty(),
			path
		)
		for key: String in entries:
			var record: Dictionary = entries[key]
			var english: String = str(record.get("en", ""))
			var chinese: String = str(record.get("zh_CN", ""))
			if english.strip_edges().is_empty() or chinese.strip_edges().is_empty():
				var _issues_appended_1: bool = issues.append("%s: missing language" % key)
			if keys.has(key) or _parameters(english, format) != _parameters(chinese, format):
				var _issues_appended_2: bool = issues.append("%s: duplicate key or mismatched format" % key)
			if record.has("source"):
				var source: String = record.source
				if report_sources.has(source):
					var _issues_appended_3: bool = issues.append(
						"%s: report source already belongs to %s"
						% [key, report_sources[source]]
					)
				report_sources[source] = key
			keys[key] = true
	var ref: RegEx = RegEx.create_from_string('(?:@gf:|GFEditorText\\.text\\(\\s*")([a-z][a-z0-9_.]+)(?=")')
	var raw: RegEx = RegEx.create_from_string('(?:\\.(?:text|title|tooltip_text|placeholder_text|dialog_text|ok_button_text|cancel_button_text|prefix|suffix)\\s*=\\s*|\\.(?:add_item|add_separator)\\(\\s*|\\.set_(?:tab_title|column_title)\\(\\s*[^,\\n]+,\\s*)"([^"\\n]+)"')
	_check_directory(
		"res://addons/gf",
		keys,
		ref,
		raw,
		issues
	)
	assert_eq(
		issues,
		PackedStringArray()
	)


func test_fixed_tab_node_paths_survive_language_changes_and_duplicate_translated_titles() -> void:
	var setting: String = "gf/editor/text_catalog"
	var saved_catalog: Variant = ProjectSettings.get_setting(setting, null)
	var saved_language: String = GFEditorText.get_language()
	ProjectSettings.set_setting(setting, "res://tests/gf_core/kernel/editor/fixtures/editor_text_override.json")
	for locale: String in [
		"en",
		"zh_CN",
		"fr_CA",
	]:
		GFEditorText.reload_catalogs(locale)
		_check_dock_tabs(
			GFProjectLayoutDock.new(),
			{
				"Overview": "project_layout.overview",
				"Findings": "project_layout.findings_and_explanations",
				"ImpactSimulation": "project_layout.simulate_impact.simulate_impact",
				"ReadOnlyPlan": "project_layout.read_only_plan",
			}
		)
		_check_dock_tabs(
			_ASSET_BROWSER.new(),
			{ "Assets": "asset_browser.assets", "ResourceTables": "asset_browser.resource_table", }
		)
		_check_dock_tabs(
			GFSignalGraphDock.new(),
			{ "Connections": "standard_debug.connections", "Emissions": "standard_debug.emissions", }
		)
		_check_dock_tabs(
			_SAVE_GRAPH.new(),
			{ "AdvancedDetails": "save.advanced_details", "Payload": "save.payload", }
		)
	assert_eq(
		GFEditorText.text("project_layout.overview"),
		"Audit / détails"
	)
	assert_eq(
		GFEditorText.text("project_layout.findings_and_explanations"),
		"Audit / détails"
	)
	ProjectSettings.set_setting(setting, saved_catalog)
	GFEditorText.reload_catalogs(saved_language)


func _check_dock_tabs(dock: Control, expected: Dictionary) -> void:
	add_child(dock)
	var containers: Array[Node] = dock.find_children(
		"*",
		"TabContainer",
		true,
		false
	)
	assert_false(containers.is_empty())
	if not containers.is_empty():
		var tabs: TabContainer = containers[0]
		assert_eq(
			tabs.get_tab_count(),
			expected.size()
		)
		for page_id: String in expected:
			var page: Control = tabs.get_node_or_null(NodePath(page_id)) as Control
			assert_not_null(page, page_id)
			if page != null:
				var index: int = tabs.get_tab_idx_from_control(page)
				assert_eq(
					tabs.get_tab_title(index),
					GFEditorText.text(str(expected[page_id])),
					page_id
				)
	dock.free()


func _object(path: String) -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return value if value is Dictionary else {}


func _parameters(value: String, pattern: RegEx) -> PackedStringArray:
	var fields: PackedStringArray = []
	for item: RegExMatch in pattern.search_all(value):
		for _star: int in range(item.get_string().count("*")):
			var _fields_appended_4: bool = fields.append("*")
		var _fields_appended_5: bool = fields.append(item.get_string().right(1))
	return fields


func _check_directory(
	path: String,
	keys: Dictionary,
	ref: RegEx,
	raw: RegEx,
	issues: PackedStringArray
) -> void:
	for folder: String in DirAccess.get_directories_at(path):
		_check_directory(
			path.path_join(folder),
			keys,
			ref,
			raw,
			issues
		)
	for file_name: String in DirAccess.get_files_at(path):
		var filename: String = path.path_join(file_name)
		if not (file_name.ends_with(".gd") or file_name in ["gf_editor_contributions.json", "gf_tool_contribution.json"]):
			continue
		var source: String = FileAccess.get_file_as_string(filename)
		for found: RegExMatch in ref.search_all(source):
			var key: String = found.get_string(1)
			if not key.ends_with(".") and not keys.has(key):
				var _issues_appended_6: bool = issues.append(
					"%s: missing %s"
					% [filename, key]
				)
		if file_name.ends_with(".json"):
			_check_contributions(filename, issues)
			continue
		if _literal_history_name.search(source) != null:
			var _history_issue: bool = issues.append("%s: literal undo history caption" % filename)
		if not "/editor/" in filename:
			continue
		if _localized_node_name.search(source) != null:
			var _identity_issue: bool = issues.append("%s: localized node identity" % filename)
		var code: PackedStringArray = []
		for line: String in source.split("\n"):
			if not line.strip_edges().begins_with("#"):
				var _code_appended_7: bool = code.append(line)
		for literal: RegExMatch in raw.search_all("\n".join(code)):
			var value: String = literal.get_string(1)
			# Paths, machine identifiers and punctuation-only format carriers can be displayed verbatim.
			if value.begins_with("res://") or value.begins_with("uid://"):
				continue
			var has_identifier_separator: bool = value.contains("_") or value.contains(".")
			if has_identifier_separator and value.replace(".", "_").is_valid_identifier():
				continue
			var remainder: String = value.replace("\\n", "").replace("\\t", "")
			if _letters.search(
				_fields.sub(
					remainder,
					"",
					true
				)
			) != null:
				var _issues_appended_8: bool = issues.append(
					"%s: literal UI text %s"
					% [filename, value]
				)


func _check_contributions(filename: String, issues: PackedStringArray) -> void:
	var fields: Dictionary = {
		"dock_records": ["label", "short_label"],
		"template_records": ["label", "section"],
		"resource_action_records": ["title", "description"],
		"task_records": [
			"title",
			"description",
			"group",
			"keywords",
		],
	}
	var manifest: Dictionary = _object(filename)
	for kind: String in fields:
		for record: Dictionary in manifest.get(kind, []):
			for field: String in fields[kind]:
				var value: Variant = record.get(field, [])
				var values: Array = value if value is Array else [value]
				for word: String in values:
					if not word.is_empty() and not word.begins_with("@gf:"):
						var _issues_appended_9: bool = issues.append(
							"%s: literal %s.%s %s"
							% [
								filename,
								kind,
								field,
								word,
							]
						)
