@tool

# 由隔离工程中的真实 EditorPlugin 生命周期验证配置贡献、窗口与用户操作。
extends EditorPlugin


# --- 常量 ---

const _DOCK_TOOLS_SCRIPT = preload("res://addons/gf/kernel/editor/gf_plugin_dock_tools.gd")
const _REGISTRY_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_contribution_registry.gd")
const _WORKSPACE_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_workspace_dock.gd")
const _MANIFEST: String = "res://addons/gf/tools/config_pipeline/editor/gf_editor_contributions.json"
const _CONFIG_DOCK_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_dock.gd")
const _PRESET_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_preset.gd")


# --- 私有变量 ---

var _tools: _DOCK_TOOLS_SCRIPT
var _assertions: int = 0


# --- Godot 生命周期方法 ---

func _enter_tree() -> void:
	GFEditorText.reload_catalogs("zh_CN")
	call_deferred("_run")


func _exit_tree() -> void:
	if _tools != null:
		_tools.cleanup(self)
		_tools = null


# --- 私有/辅助方法 ---

func _run() -> void:
	for _frame: int in range(10):
		await get_tree().process_frame
	var records: Dictionary = _REGISTRY_SCRIPT.load_manifest_records(_MANIFEST)
	var docks: Array[Dictionary] = []
	for value: Variant in GFVariantData.get_option_array(records, "dock_records"):
		docks.append(GFVariantData.as_dictionary(value))
	if not _check(
		docks.size() == 1,
		"The real contribution registry must expose one configuration page."
	):
		return
	_tools = _DOCK_TOOLS_SCRIPT.new()
	_tools.setup(self, docks)
	var tool: Control = _tools.open_workspace_page(str(docks[0]["path"]))
	if not _check(
		tool != null,
		"The configuration tool must open its own window."
	):
		return
	await get_tree().process_frame
	var window: Window = tool.get_window()
	var workspace: _WORKSPACE_SCRIPT = _find_workspace(window)
	var page_id: String = GFVariantData.get_option_string(
		docks[0],
		"source_id"
	)
	if not _check(
		workspace != null and workspace.select_page_id(page_id),
		"Native workspace must select the contributed page."
	):
		return
	await get_tree().process_frame
	var create: Button = workspace.find_child(
		"CreateSample",
		true,
		false
	)
	if not _check(
		create != null and create.is_visible_in_tree(),
		"Create sample must be visible in the native page."
	):
		return
	create.pressed.emit()
	await get_tree().process_frame
	var sample_dialog: ConfirmationDialog = _find_dialog(workspace, "创建样例（已有文件不会覆盖）")
	if not _check(
		sample_dialog != null and sample_dialog.visible,
		"Create sample must open a real confirmation dialog."
	):
		return
	var sample_fields: Array[Node] = sample_dialog.find_children(
		"*",
		"LineEdit",
		true,
		false
	)
	var sample_root: LineEdit = sample_fields[0]
	sample_root.text = "res://tests/gf_core/generated/config_workbench"
	sample_dialog.confirmed.emit()
	const SampleScan = preload("res://addons/gf/tools/config_pipeline/gf_config_resource_scan.gd")
	if not _check(
		SampleScan.is_pending(),
		"Wait for sample discovery before launching a worker."
	):
		return
	await get_tree().process_frame
	if not _check(
		FileAccess.file_exists("res://tests/gf_core/generated/config_workbench/config/build/main.tres"),
		"Sample confirmation must save the user-owned Profile."
	):
		return
	var export_button: Button = workspace.find_child(
		"Export",
		true,
		false
	)
	export_button.pressed.emit()
	var deadline: int = Time.get_ticks_msec() + 20000
	while (not FileAccess.file_exists("res://tests/gf_core/generated/config_workbench/generated/config/main.tres") and Time.get_ticks_msec() < deadline):
		await get_tree().process_frame
	if not _check(
		FileAccess.file_exists("res://tests/gf_core/generated/config_workbench/generated/config/main.tres.manifest.json"),
		"UI export must finish background preflight and commit the database plus manifest."
	):
		return
	var database: GFConfigDatabaseResource = load("res://tests/gf_core/generated/config_workbench/generated/config/main.tres")
	var provider: GFResourceConfigProvider = GFResourceConfigProvider.from_database(database)
	if not _check(
		GFVariantData.get_option_string(
			GFVariantData.as_dictionary(provider.get_record(&"items", 1)),
			"name"
		)
		== "Potion",
		"The native UI output must be readable through the runtime provider."
	):
		return
	var config_dock: _CONFIG_DOCK_SCRIPT = _find_config_dock(workspace)
	if not _check_property_labels(config_dock):
		return
	if not _run_schema_copy_regressions(config_dock):
		return
	var session: RefCounted = config_dock.get("_session")
	var draft: GFConfigPipelineProfile = session.call("get_profile")
	var saved_path: String = "res://tests/gf_core/generated/config_workbench/config/build/main.tres"
	var disk_digest: String = FileAccess.get_sha256(saved_path)
	draft.sources.append(null)
	session.call("mark_changed")
	config_dock.set("_selected_source", 1)
	config_dock.call("_refresh_profile")
	var remove_source: Button = config_dock.find_child(
		"RemoveSource",
		true,
		false
	)
	remove_source.pressed.emit()
	var admission: Dictionary = session.call("get_admission_report")
	if not _check(
		draft.sources.size() == 1 and GFVariantData.get_option_bool(admission, "success"),
		"The real Remove Source button must repair a null source slot."
	):
		return
	if not _check(
		config_dock.has_unsaved_workspace_changes() and (FileAccess.get_sha256(saved_path) == disk_digest),
		"Removing an invalid source must retain a draft without saving the Profile."
	):
		return
	var template: GFEditorValueField = config_dock._profile_form.get_node_or_null("TemplateOnly")
	if not _check(
		template != null and not draft.template_only,
		"New workbench profiles must start as publishing jobs."
	):
		return
	template.value_changed.emit(true)
	if not _check(
		draft.template_only and FileAccess.get_sha256(saved_path) == disk_digest,
		"Marking a template must only change the draft until saved."
	):
		return
	template.value_changed.emit(false)
	if not _check(
		not draft.template_only and FileAccess.get_sha256(saved_path) == disk_digest,
		"The draft must be able to publish again without replacing the saved declaration."
	):
		return
	var version: GFEditorValueField = workspace.find_child(
		"Version",
		true,
		false
	)
	version.value_changed.emit("smoke edit")
	var close_task: Button = workspace.find_child(
		"CloseTask",
		true,
		false
	)
	close_task.pressed.emit()
	var discard: ConfirmationDialog = _find_dialog(workspace, "未保存的 Profile 草稿")
	if not _check(
		discard != null and discard.visible,
		"Closing a dirty task must ask to save, discard or cancel."
	):
		return
	discard.canceled.emit()
	discard.hide()
	var status: Label = workspace.find_child(
		"Status",
		true,
		false
	)
	if not _check(
		status.text.contains("未保存草稿"),
		"Cancel must retain the working draft."
	):
		return
	close_task.pressed.emit()
	discard.confirmed.emit()
	discard.hide()
	var save: Button = workspace.find_child(
		"SaveProfile",
		true,
		false
	)
	if not _check(save.disabled, "Discard must close the task without rewriting its Profile."):
		return
	var saved: GFConfigPipelineProfile = load("res://tests/gf_core/generated/config_workbench/config/build/main.tres")
	if not _check(
		saved.version.is_empty(),
		"Unsaved edits must not escape into the user Profile."
	):
		return
	if not await _run_xlsx_wizard(workspace, export_button):
		return
	for with_baseline: bool in [false, true]:
		if not await _check_cleared_targets(config_dock, with_baseline):
			return
	if not await _check_discovered_export(config_dock):
		return
	if not await _run_lifecycle_regressions(workspace):
		return
	if not await _run_recovery_refresh(
		workspace,
		docks,
		page_id
	):
		return
	_tools.cleanup(self)
	_tools = null
	var scan_deadline: int = Time.get_ticks_msec() + 20000
	var idle_frames: int = 0
	while idle_frames < 30 and Time.get_ticks_msec() < scan_deadline:
		await get_tree().process_frame
		idle_frames = 0 if EditorInterface.get_resource_filesystem().is_scanning() else idle_frames + 1
	if not _check(
		idle_frames == 30,
		"Editor filesystem work must finish before plugin shutdown is accepted."
	):
		return
	print("GF_CONFIG_WORKBENCH_EDITOR_SMOKE_OK assertions=%d" % _assertions)
	get_tree().quit(0)


func _run_recovery_refresh(
	workspace: _WORKSPACE_SCRIPT,
	docks: Array[Dictionary],
	page_id: String
) -> bool:
	const Session = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_session.gd")
	const Commit = preload("res://tests/gf_core/tools/config_pipeline/fixtures/project_export_commit.gd")
	var context: GFEditorToolContext = GFEditorToolContext.from_plugin(self)
	var dock: _CONFIG_DOCK_SCRIPT = _find_config_dock(workspace)
	var session: Session = dock.get("_session")
	var _author_dir: Error = DirAccess.make_dir_recursive_absolute("user://author")
	var source_path: String = "user://author/refresh.csv"
	var csv: FileAccess = FileAccess.open(source_path, FileAccess.WRITE)
	var _saved: bool = csv.store_string("id:int!,name:string\n1,Sword\n")
	csv.close()
	var preset: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile(
		source_path,
		"refresh",
		"user://refresh-out"
	)
	var profile: GFConfigPipelineProfile = preload("res://tests/gf_core/tools/config_pipeline/fixtures/project_export_profile.gd").new()
	profile.sources = preset.sources
	profile.input_roots = preset.input_roots.duplicate()
	profile.generated_root = preset.generated_root
	profile.output_path = "user://refresh-out/items.json"
	var path: String = "user://refresh-profile.tres"
	if not _check(
		ResourceSaver.save(profile, path) == OK and session.load_profile(path),
		"Open the ordinary foreground Profile."
	):
		return false
	dock.call("_refresh_profile")
	var export_button: Button = dock.find_child(
		"Export",
		true,
		false
	)
	export_button.pressed.emit()
	var deadline: int = Time.get_ticks_msec() + 20000
	while not FileAccess.file_exists(profile.output_path) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not _check(
		FileAccess.get_file_as_string(profile.output_path).contains("Sword"),
		"The actual Export button must create the healthy database."
	):
		return false
	csv = FileAccess.open(source_path, FileAccess.WRITE)
	_saved = csv.store_string("id:int!,name:string\n1,Bow\n")
	csv.close()
	Commit.fail_next_cleanup = true
	export_button.pressed.emit()
	deadline = Time.get_ticks_msec() + 20000
	while not GFVariantData.get_option_bool(
		session.get_state(),
		"recovery_required"
	) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	Commit.fail_next_cleanup = false
	if not _check(
		dock.has_unsaved_workspace_changes() and export_button.disabled,
		"A saved task with pending cleanup must retain its page."
	):
		return false
	workspace.setup(docks, context)
	await get_tree().process_frame
	if not _check(
		_find_config_dock(workspace) == dock and GFVariantData.get_option_bool(
			session.get_state(),
			"recovery_required"
		),
		"Reapplying contributions must preserve the live recovery page."
	):
		return false
	# 模拟页面被销毁后重新实例化。新会话没有原句柄，只能从正式冲突报告接管。
	dock.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	workspace.setup(docks, context)
	var _selected: bool = workspace.select_page_id(page_id)
	await get_tree().process_frame
	dock = _find_config_dock(workspace)
	session = dock.get("_session")
	if not _check(
		session.load_profile(path),
		"Rebuilt contribution opens the same saved Profile."
	):
		return false
	dock.call("_refresh_profile")
	export_button = dock.find_child(
		"Export",
		true,
		false
	)
	export_button.pressed.emit()
	deadline = Time.get_ticks_msec() + 20000
	while not GFVariantData.get_option_bool(
		session.get_state(),
		"recovery_required"
	) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not _check(
		export_button.disabled and GFVariantData.get_option_bool(
			session.get_state(),
			"recovery_required"
		),
		"A rebuilt contribution must expose the original recovery after a conflicting Export."
	):
		return false
	var recover_button: Button = dock.find_child(
		"RecoverTransaction",
		true,
		false
	)
	if not _check(not recover_button.disabled, "The reconstructed page must enable the recovery button."):
		return false
	recover_button.pressed.emit()
	return _check(
		not export_button.disabled
		and not GFVariantData.get_option_bool(
			session.get_state(),
			"recovery_required"
		)
		and FileAccess.get_file_as_string(profile.output_path).contains("Bow"),
		"The new contribution recovers the original transaction using the real button."
	)


func _run_xlsx_wizard(workspace: Control, export_button: Button) -> bool:
	var packer: ZIPPacker = ZIPPacker.new()
	if not _check(
		packer.open("res://tests/gf_core/generated/config_workbench/data/config/items.xlsx") == OK,
		"XLSX source fixture must be writable."
	):
		return false
	var entries: Dictionary = {
		"[Content_Types].xml": '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/></Types>',
		"_rels/.rels": '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="doc" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
		"xl/workbook.xml": '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Balance" sheetId="1" r:id="rId1"/></sheets></workbook>',
		"xl/_rels/workbook.xml.rels": '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>',
		"xl/worksheets/sheet1.xml": '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>id:int!</t></is></c><c r="B1" t="inlineStr"><is><t>power:int</t></is></c></row><row r="2"><c r="A2"><v>1</v></c><c r="B2"><f>2+2</f><v>4</v></c></row></sheetData></worksheet>',
	}
	for path: String in entries:
		var entry_error: Error = packer.start_file(path)
		var write_error: Error = packer.write_file(GFVariantData.to_text(entries[path]).to_utf8_buffer())
		var close_error: Error = packer.close_file()
		if not _check(
			entry_error == OK
			and write_error == OK
			and close_error == OK,
			"XLSX fixture entries must be complete."
		):
			return false
	if not _check(
		packer.close() == OK,
		"XLSX archive must close successfully."
	):
		return false
	var new_profile: Button = workspace.find_child(
		"NewProfile",
		true,
		false
	)
	new_profile.pressed.emit()
	var wizard: ConfirmationDialog = _find_dialog(workspace, "新建导表任务")
	if not _check(
		wizard != null and wizard.visible,
		"New task must open the native wizard."
	):
		return false
	var fields: Array[Node] = wizard.find_children(
		"*",
		"LineEdit",
		true,
		false
	)
	if not _check(
		fields.size() == 3,
		"The initial wizard must need only source, name and output."
	):
		return false
	var source: LineEdit = fields[0]
	var database_name: LineEdit = fields[1]
	var output_root: LineEdit = fields[2]
	source.text = "res://tests/gf_core/generated/config_workbench/data/config/items.xlsx"
	database_name.text = "xlsx"
	output_root.text = "res://tests/gf_core/generated/config_workbench/generated"
	wizard.confirmed.emit()
	await get_tree().process_frame
	if not _check(
		export_button.text == "保存并导出",
		"New XLSX task must explicitly save before export."
	):
		return false
	export_button.pressed.emit()
	var dialogs: Array[Node] = workspace.find_children(
		"*",
		"FileDialog",
		true,
		false
	)
	var saver: FileDialog = dialogs[0] if not dialogs.is_empty() else null
	if not _check(
		saver != null and saver.visible,
		"Save and export must request the Profile path."
	):
		return false
	saver.file_selected.emit("res://tests/gf_core/generated/config_workbench/config/build/xlsx.tres")
	saver.hide()
	var deadline: int = Time.get_ticks_msec() + 20000
	while (not FileAccess.file_exists("res://tests/gf_core/generated/config_workbench/generated/xlsx.tres") and Time.get_ticks_msec() < deadline):
		await get_tree().process_frame
	if not _check(
		FileAccess.file_exists("res://tests/gf_core/generated/config_workbench/generated/xlsx.tres.manifest.json"),
		"XLSX wizard export must commit its manifest."
	):
		return false
	var database: GFConfigDatabaseResource = load("res://tests/gf_core/generated/config_workbench/generated/xlsx.tres")
	var provider: GFResourceConfigProvider = GFResourceConfigProvider.from_database(database)
	if not _check(
		GFVariantData.get_option_int(
			GFVariantData.as_dictionary(provider.get_record(&"items", 1)),
			"power"
		) == 4,
		"XLSX wizard output must expose the saved formula cache through Provider."
	):
		return false
	return true


func _check_property_labels(dock: _CONFIG_DOCK_SCRIPT) -> bool:
	var forms: Array[Node] = [dock._profile_form, dock._source_form]
	var count: int = 0
	for form: Node in forms:
		for control: Node in form.get_children():
			if control is GFEditorValueField:
				var field: GFEditorValueField = control
				var property_name: String = str(field.name).to_snake_case()
				if not _check(
					field.show_label
					and not field.label_text.is_empty()
					and not field.label_text.begins_with("config_pipeline.")
					and field.label_text != property_name,
					"Missing property caption: " + property_name
				):
					return false
				count += 1
	var path: GFEditorValueField = dock._source_form.get_node_or_null("SourcePath")
	return _check(
		count == 21
		and path != null
		and path.label_text == GFEditorText.text("config_pipeline.profile.source_path"),
		"The 14 profile and 7 source fields must display catalog labels."
	)


func _run_schema_copy_regressions(dock: _CONFIG_DOCK_SCRIPT) -> bool:
	var sources: ItemList = dock.find_child(
		"Sources",
		true,
		false
	)
	if not _check(
		sources != null and sources.item_count > 0,
		"The native source list must contain the exported sample."
	):
		return false
	sources.select(0)
	sources.item_selected.emit(0)
	var session: RefCounted = dock.get("_session")
	var draft: GFConfigPipelineProfile = session.call("get_profile")
	var state: Dictionary = session.call("get_state")
	var profile_path: String = GFVariantData.get_option_string(state, "profile_path")
	var profile_digest: String = FileAccess.get_sha256(profile_path)
	var result: Dictionary = GFVariantData.get_option_dictionary(state, "result")
	var runner: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
	var database: GFConfigDatabaseResource = runner.get("database")
	var source: GFConfigPipelineTableSource = draft.sources[0]
	var selected_source: GFConfigPipelineTableSource = dock.call("_current_source")
	if not _check(
		selected_source == source and source.schema == null,
		"The native selection must target the sample source without an explicit schema."
	):
		return false
	if not _check(
		not GFVariantData.get_option_bool(state, "dirty")
		and not GFVariantData.get_option_bool(state, "stale")
		and GFVariantData.get_option_bool(runner, "success"),
		"Schema copy regression requires a clean draft and a fresh successful result."
	):
		return false
	var table: GFConfigTableResource = database.get_table_resource(
		source.get_table_key(),
		false
	)
	if not _check(
		table != null
		and table.schema != null
		and table == database.get_table_resource(
			source.get_table_key(),
			false
		),
		"Fault injection must borrow the accepted database table instead of modifying a detached copy."
	):
		return false
	var valid_schema: GFConfigTableSchema = table.schema
	var definition: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
	for _index: int in range(70):
		var parent: GFConfigTypeDefinition = GFConfigTypeDefinition.new()
		parent.kind = GFConfigTypeDefinition.Kind.ARRAY
		parent.element_type = definition
		definition = parent
	var column: GFConfigTableColumn = GFConfigTableColumn.new()
	column.field_name = &"payload"
	column.type_definition = definition
	var rejected_schema: GFConfigTableSchema = GFConfigTableSchema.new()
	rejected_schema.columns = [column]
	var copy_button: Button = dock.find_child(
		"CopyInferredSchema",
		true,
		false
	)
	table.schema = rejected_schema
	copy_button.pressed.emit()
	table.schema = valid_schema
	var after_copy: Dictionary = session.call("get_state")
	var status: Label = dock.get("_status")
	if not _check(
		source.schema == null
		and not GFVariantData.get_option_bool(after_copy, "dirty")
		and not GFVariantData.get_option_bool(after_copy, "stale")
		and status.text.contains("无法复制"),
		"A failed inferred-schema copy must report failure without changing the clean draft or result freshness."
	):
		return false
	copy_button.pressed.emit()
	var retained_schema: GFConfigTableSchema = source.schema
	if not _check(
		retained_schema != null and retained_schema != valid_schema,
		"A successful inferred-schema copy must install an independent draft."
	):
		return false
	dock.call("_refresh_profile")
	var picker: EditorResourcePicker = dock.find_child(
		"ExplicitSchema",
		true,
		false
	)
	picker.edited_resource = rejected_schema
	picker.resource_changed.emit(rejected_schema)
	if not _check(
		source.schema == retained_schema
		and picker.edited_resource == retained_schema
		and status.text.contains("无法复制")
		and FileAccess.get_sha256(profile_path) == profile_digest,
		"A rejected native schema selection must restore the picker and retain the prior schema and saved Profile."
	):
		return false
	picker.edited_resource = valid_schema
	picker.resource_changed.emit(valid_schema)
	if not _check(
		source.schema != null
		and source.schema != valid_schema
		and picker.edited_resource == source.schema,
		"A valid native schema selection must bind the picker to the independent accepted copy."
	):
		return false
	picker.edited_resource = null
	picker.resource_changed.emit(null)
	return _check(
		source.schema == null and picker.edited_resource == null,
		"Explicitly clearing the native schema picker must remain distinct from a failed copy."
	)


func _run_lifecycle_regressions(workspace: Control) -> bool:
	var dock: _CONFIG_DOCK_SCRIPT = _find_config_dock(workspace)
	var context: GFEditorToolContext = GFEditorToolContext.from_plugin(self)
	var old_copy: Button = dock.find_child(
		"CopyInferredSchema",
		true,
		false
	)
	dock.set_editor_context(null)
	dock.set_editor_context(context)
	old_copy.pressed.emit()
	var schema_picker: EditorResourcePicker = dock.find_child(
		"ExplicitSchema",
		true,
		false
	)
	if not _check(
		schema_picker.edited_resource == null,
		"A detached copy-schema control must not modify the retained draft after rebind."
	):
		return false
	var options_field: GFEditorValueField = dock.find_child(
		"SchemaOptions",
		true,
		false
	)
	options_field.value_changed.emit(
		{
			"typed_headers": true,
			"id_field": "id",
			"require_unique_id": false,
		}
	)
	var preset_button: Button = dock.find_child(
		"ReapplyPreset",
		true,
		false
	)
	preset_button.pressed.emit()
	var preset_dialog: ConfirmationDialog = _find_dialog(dock, "预设 gf.config.basic / v1")
	dock.set_editor_context(null)
	dock.set_editor_context(context)
	preset_dialog.confirmed.emit()
	options_field = dock.find_child(
		"SchemaOptions",
		true,
		false
	)
	if not _check(
		not GFVariantData.get_option_bool(
			GFVariantData.as_dictionary(options_field.get_value()),
			"require_unique_id"
		),
		"A revoked preset dialog must not reset the retained draft."
	):
		return false
	var close_task: Button = dock.find_child(
		"CloseTask",
		true,
		false
	)
	close_task.pressed.emit()
	var discard: ConfirmationDialog = _find_dialog(dock, "未保存的 Profile 草稿")
	discard.confirmed.emit()
	discard.hide()
	var profile: GFConfigPipelineProfile = _PRESET_SCRIPT.make_profile(
		"res://tests/gf_core/generated/config_workbench/data/config/items.csv",
		"revoked",
		"res://tests/gf_core/generated/revoked_generated"
	)
	if not _check(
		ResourceSaver.save(profile, "res://tests/gf_core/generated/config_workbench/config/build/revoked.tres") == OK,
		"Revocation fixture Profile must save independently of its outputs."
	):
		return false
	var open_button: Button = dock.find_child(
		"OpenProfile",
		true,
		false
	)
	open_button.pressed.emit()
	var picker: FileDialog = _find_file_dialog(dock)
	picker.file_selected.emit("res://tests/gf_core/generated/config_workbench/config/build/revoked.tres")
	picker.hide()
	var export_button: Button = dock.find_child(
		"Export",
		true,
		false
	)
	var old_default: Button = dock.find_child(
		"SetProjectDefault",
		true,
		false
	)
	var settings_before: String = FileAccess.get_sha256("res://project.godot")
	export_button.pressed.emit()
	var cancel: Button = dock.find_child(
		"CancelPreview",
		true,
		false
	)
	if not _check(not cancel.disabled, "Export must have entered cancellable background preflight before revocation."):
		return false
	dock.set_editor_context(null)
	dock.set_editor_context(context)
	old_default.pressed.emit()
	export_button.pressed.emit()
	export_button = dock.find_child(
		"Export",
		true,
		false
	)
	var deadline: int = Time.get_ticks_msec() + 20000
	while export_button.disabled and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not _check(
		not FileAccess.file_exists(profile.output_path) and not DirAccess.dir_exists_absolute("res://tests/gf_core/generated/revoked_generated"),
		"Revoked preflight and detached Export must produce no outputs."
	):
		return false
	if not _check(
		FileAccess.get_sha256("res://project.godot") == settings_before,
		"Detached default action must not save project settings."
	):
		return false
	var sample: Button = dock.find_child(
		"CreateSample",
		true,
		false
	)
	sample.pressed.emit()
	var sample_dialog: ConfirmationDialog = _find_dialog(dock, "创建样例（已有文件不会覆盖）")
	var sample_fields: Array[Node] = sample_dialog.find_children(
		"*",
		"LineEdit",
		true,
		false
	)
	var sample_root: LineEdit = sample_fields[0]
	sample_root.text = "res://tests/gf_core/generated/revoked_sample"
	dock.set_editor_context(null)
	dock.set_editor_context(context)
	sample_dialog.confirmed.emit()
	if not _check(
		not DirAccess.dir_exists_absolute("res://tests/gf_core/generated/revoked_sample"),
		"Revoked sample confirmation must create no user files."
	):
		return false
	close_task = dock.find_child(
		"CloseTask",
		true,
		false
	)
	close_task.pressed.emit()
	var create: Button = dock.find_child(
		"NewProfile",
		true,
		false
	)
	create.pressed.emit()
	var wizard: ConfirmationDialog = _find_dialog(dock, "新建导表任务")
	var wizard_fields: Array[Node] = wizard.find_children(
		"*",
		"LineEdit",
		true,
		false
	)
	var source_field: LineEdit = wizard_fields[0]
	source_field.text = "res://tests/gf_core/generated/config_workbench/data/config/items.csv"
	wizard.confirmed.emit()
	await get_tree().process_frame
	var save: Button = dock.find_child(
		"SaveProfile",
		true,
		false
	)
	var old_version: GFEditorValueField = dock.find_child(
		"Version",
		true,
		false
	)
	save.pressed.emit()
	var old_saver: FileDialog = _find_file_dialog(dock)
	dock.set_editor_context(null)
	dock.set_editor_context(context)
	old_saver.file_selected.emit("res://tests/gf_core/generated/config_workbench/config/build/revoked-save.tres")
	old_version.value_changed.emit("late callback")
	var version: GFEditorValueField = dock.find_child(
		"Version",
		true,
		false
	)
	if not _check(
		not FileAccess.file_exists("res://tests/gf_core/generated/config_workbench/config/build/revoked-save.tres") and GFVariantData.to_text(version.get_value()).is_empty(),
		"Revoked Save dialog and old value control must preserve the draft without writing."
	):
		return false
	if not await _run_preview_freshness(dock):
		return false
	return true


func _run_preview_freshness(dock: _CONFIG_DOCK_SCRIPT) -> bool:
	var preview: Button = dock.find_child(
		"PreviewSource",
		true,
		false
	)
	var status: Label = dock.find_child(
		"PreviewStatus",
		true,
		false
	)
	dock.set_process(false)
	preview.pressed.emit()
	var task_value: Variant = dock.get("_task")
	if not (task_value is GFEditorBackgroundRequestTask):
		return _check(false, "Preview must own a background task.")
	var task: GFEditorBackgroundRequestTask = task_value
	var deadline: int = Time.get_ticks_msec() + 20000
	while task.is_running() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not _check(
		not task.is_running(),
		"The worker must finish reading before the source is changed."
	):
		return false
	var file: FileAccess = FileAccess.open("res://tests/gf_core/generated/config_workbench/data/config/items.csv", FileAccess.WRITE)
	var _stored: bool = file.store_string("id:int!,name:string\n1,Changed\n")
	file.close()
	dock.set_process(true)
	await get_tree().process_frame
	await get_tree().process_frame
	if not _check(
		status.text.contains("预览已过期"),
		"A receipt mismatch must reject the worker result before showing it as current."
	):
		return false
	preview.pressed.emit()
	deadline = Time.get_ticks_msec() + 20000
	while not status.text.begins_with("共 1 行") and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	if not _check(
		status.text.begins_with("共 1 行"),
		"A matching preview receipt must be displayed."
	):
		return false
	file = FileAccess.open("res://tests/gf_core/generated/config_workbench/data/config/items.csv", FileAccess.WRITE)
	_stored = file.store_string("id:int!,name:string\n1,ChangedAgain\n2,Second\n")
	file.close()
	deadline = Time.get_ticks_msec() + 5000
	while not status.text.contains("预览已过期") and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	return _check(
		status.text.contains("预览已过期"),
		"Successful preview freshness must expire independently of any Runner result."
	)


func _find_file_dialog(node: Node) -> FileDialog:
	var dialogs: Array[Node] = node.find_children(
		"*",
		"FileDialog",
		true,
		false
	)
	var dialog: FileDialog = dialogs[0] if not dialogs.is_empty() else null
	return dialog


func _find_config_dock(node: Node) -> _CONFIG_DOCK_SCRIPT:
	if node is _CONFIG_DOCK_SCRIPT:
		var dock: _CONFIG_DOCK_SCRIPT = node
		return dock
	for child: Node in node.get_children():
		var found: _CONFIG_DOCK_SCRIPT = _find_config_dock(child)
		if found != null:
			return found
	return null


func _find_workspace(node: Node) -> _WORKSPACE_SCRIPT:
	if node is _WORKSPACE_SCRIPT:
		var workspace: _WORKSPACE_SCRIPT = node
		return workspace
	for child: Node in node.get_children():
		var found: _WORKSPACE_SCRIPT = _find_workspace(child)
		if found != null:
			return found
	return null


func _find_dialog(node: Node, title: String) -> ConfirmationDialog:
	if node is ConfirmationDialog:
		var dialog: ConfirmationDialog = node
		if dialog.title == title:
			return dialog
	for child: Node in node.get_children():
		var found: ConfirmationDialog = _find_dialog(child, title)
		if found != null:
			return found
	return null


func _check(condition: bool, message: String) -> bool:
	if not condition:
		print("GF_CONFIG_WORKBENCH_EDITOR_SMOKE_FAILED " + message)
		get_tree().quit(1)
		return false
	_assertions += 1
	return true


func _check_cleared_targets(dock: _CONFIG_DOCK_SCRIPT, with_baseline: bool) -> bool:
	var folder: String = "user://selection-" + str(with_baseline)
	var _made: Error = DirAccess.make_dir_recursive_absolute(folder.path_join("source"))
	var path: String = folder.path_join("source/items.csv")
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	var _stored: bool = file.store_string("id:int!,name:string\n1,Potion\n")
	file.close()
	var session: RefCounted = dock.get("_session")
	session.call(
		"create_profile",
		path,
		"items",
		folder.path_join("generated")
	)
	var profile: GFConfigPipelineProfile = session.call("get_profile")
	for id: String in ["client", "server"]:
		var consumer: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
		consumer.target_id = StringName(id)
		consumer.root_tables = ["items"]
		consumer.visible_fields = {
			"items": ["id", "name"],
		}
		consumer.output_path = profile.generated_root.path_join(id + ".json")
		profile.consumer_targets.append(consumer)
	var saved: Dictionary = session.call(
		"save_profile",
		folder.path_join("batch.tres")
	)
	if not _check(
		GFVariantData.get_option_bool(saved, "success"),
		"Save selection test Profile"
	):
		return false
	if with_baseline:
		var previous: Dictionary = GFConfigPipeline.new().export_profile(profile)
		if not _check(
			GFVariantData.get_option_bool(previous, "success"),
			"Export previous full selection"
		):
			return false
	file = FileAccess.open(path, FileAccess.WRITE)
	_stored = file.store_string("id:int!,name:string\n1,Elixir\n")
	file.close()
	dock.call("_refresh_profile")
	await get_tree().process_frame
	var targets: LineEdit = dock.find_child(
		"ExportTargets",
		true,
		false
	)
	var export_button: Button = dock.find_child(
		"Export",
		true,
		false
	) as Button
	targets.text = "client"
	var dry_run: Button = dock.find_child(
		"DryRun",
		true,
		false
	) as Button
	var client_path: String = profile.generated_root.path_join("client.json")
	var before: String = FileAccess.get_sha256(client_path) if FileAccess.file_exists(client_path) else ""
	dry_run.pressed.emit()
	var preview: Dictionary = await _selection_result(dock, session)
	if not _check(
		GFVariantData.get_option_bool(preview, "success") and GFVariantData.get_option_bool(preview, "dry_run"),
		"Preview the selected consumer in an isolated worker " + str(preview.get("error", "")) + " " + str(preview.get("log", ""))
	):
		return false
	var after: String = FileAccess.get_sha256(client_path) if FileAccess.file_exists(client_path) else ""
	if not _check(
		before == after and not FileAccess.file_exists("user://runtime_autoload_started"),
		"Dry-run preserves the destination and does not start game autoloads"
	):
		return false
	export_button.pressed.emit()
	var subset: Dictionary = await _selection_result(dock, session)
	if not _check(
		GFVariantData.get_option_bool(subset, "success"),
		"Export a selected consumer"
	):
		return false
	targets.clear()
	export_button.pressed.emit()
	var full: Dictionary = await _selection_result(dock, session)
	if not _check(
		GFVariantData.get_option_bool(full, "success"),
		"Export all consumers after clearing the selection"
	):
		return false
	var artifacts: ItemList = dock.find_child(
		"Artifacts",
		true,
		false
	) as ItemList
	if not _check(
		not FileAccess.file_exists("user://runtime_autoload_started"),
		"Authoring workers must leave project runtime autoloads dormant"
	):
		return false
	var artifact_paths: Array[String] = []
	for index: int in artifacts.item_count:
		artifact_paths.append(GFVariantData.to_text(artifacts.get_item_metadata(index)))
	for id: String in ["client", "server"]:
		if not _check(
			artifact_paths.has(profile.generated_root.path_join(id + ".json")),
			"Show the exported path for " + id
		):
			return false
		if not _check(
			FileAccess.get_file_as_string(profile.generated_root.path_join(id + ".json")).contains("Elixir"),
			"Read the latest exported data for " + id
		):
			return false
	return true


func _selection_result(dock: _CONFIG_DOCK_SCRIPT, session: RefCounted) -> Dictionary:
	var deadline: int = Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		if not GFVariantData.to_bool(dock.get("_busy")) and dock.get("_export_job") == null:
			var state: Dictionary = session.call("get_state")
			return GFVariantData.get_option_dictionary(state, "result")
	return {}


func _check_resource_uid(profile: GFConfigPipelineProfile, extension: String) -> bool:
	const Job = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_background_job.gd")
	var isolated: GFConfigPipelineProfile = GFConfigPipelineProfile.new()
	isolated.generated_root = "res://generated/uid-regression"
	isolated.input_roots = profile.input_roots.duplicate()
	isolated.sources = profile.sources
	var target: GFConfigPipelineConsumerTarget = profile.consumer_targets[0].duplicate_target()
	target.output_path = "res://generated/uid-regression/database." + extension
	target.access_output_path = ""
	target.access_class_name = ""
	isolated.consumer_targets = [target]
	var path: String = "user://uid-profile.tres"
	if not _check(
		ResourceSaver.save(isolated, path) == OK,
		"Save named UID fixture"
	):
		return false
	var sync: Dictionary = GFConfigPipelineRunner.new().export_profile_path(
		path,
		{ "target": "client" }
	)
	if not _check(
		GFVariantData.get_option_bool(sync, "success"),
		"Editor produces the original resource"
	):
		return false
	if extension == "res":
		var assigned: int = ResourceUID.create_id()
		if not _check(
			ResourceSaver.set_uid(target.output_path, assigned) == OK and ResourceLoader.get_resource_uid(target.output_path) == assigned,
			"Use an existing UID independent of the binary resource path"
		):
			return false
	var uid: int = ResourceLoader.get_resource_uid(target.output_path)
	if not _check(
		uid != ResourceUID.INVALID_ID,
		"Godot assigned the original UID"
	):
		return false
	var arguments: PackedStringArray = [
		"--profile",
		path,
		"--operation",
		"export",
		"--target",
		"client",
		"--write-manifest",
	]
	const Scan = preload("res://addons/gf/tools/config_pipeline/gf_config_resource_scan.gd")
	Scan.request()
	var cancelled: Job = Job.new()
	if not _check(
		Scan.is_pending()
		and cancelled.start(arguments)
		and cancelled.poll().is_empty()
		and cancelled.pid == -1,
		"Keep the worker pending during resource discovery"
	):
		return false
	cancelled.cancel()
	var job: Job = Job.new()
	if not _check(
		job.start(arguments)
		and job.poll().is_empty()
		and job.pid == -1,
		"Queue independent UID worker during resource discovery"
	):
		return false
	var result: Dictionary = job.poll()
	var deadline: int = Time.get_ticks_msec() + 30000
	while result.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		result = job.poll()
	var cancellation: Dictionary = cancelled.poll()
	if not _check(
		GFVariantData.get_option_string(cancellation, "error") == "cancelled" and cancelled.pid == -1,
		"Cancelled worker cannot launch after discovery"
	):
		return false
	if not _check(
		GFVariantData.get_option_bool(result, "success"),
		"Deliver the staged resource: " + str(result.get("error"))
	):
		return false
	if not _check(
		ResourceLoader.get_resource_uid(target.output_path) == uid,
		"The unchanged input retains its editor-assigned UID"
	):
		return false
	var manifest: Dictionary = GFJsonDocumentReader.read_file(
		target.output_path + ".manifest.json",
		GFJsonDocumentReader.Root.OBJECT
	)
	var entries: Array = GFVariantData.get_option_array(
		GFVariantData.get_option_dictionary(manifest, "data"),
		"output_entries"
	)
	if not _check(
		entries.size() == 1,
		"Manifest records the single database"
	):
		return false
	var entry: Dictionary = GFVariantData.as_dictionary(entries[0])
	if not _check(
		GFVariantData.get_option_string(entry, "sha256") == FileAccess.get_sha256(target.output_path),
		"Manifest identifies the installed resource bytes"
	):
		return false
	var receipt: FileAccess = FileAccess.open(
		"user://original-" + extension + "-uid.txt",
		FileAccess.WRITE
	)
	if not _check(
		receipt != null and receipt.store_string(ResourceUID.id_to_text(uid)),
		"Record the original UID for the next process"
	):
		return false
	receipt.close()
	return true


func _check_discovered_export(dock: _CONFIG_DOCK_SCRIPT) -> bool:
	var session: RefCounted = dock.get("_session")
	var source: String = "user://selection-false/source/items.csv"
	session.call(
		"create_profile",
		source,
		"items",
		"res://generated/workbench-discovery"
	)
	var profile: GFConfigPipelineProfile = session.call("get_profile")
	var target: GFConfigPipelineConsumerTarget = GFConfigPipelineConsumerTarget.new()
	target.target_id = &"client"
	target.root_tables = ["items"]
	target.visible_fields = {
		"items": ["id", "name"],
	}
	var folder: String = profile.generated_root
	target.output_path = folder.path_join("client.tres")
	target.output_format = &"resource"
	target.access_output_path = folder.path_join("access.gd")
	target.access_class_name = "GFWorkbenchDiscoveredAccess"
	var server: GFConfigPipelineConsumerTarget = target.duplicate_target()
	server.target_id = &"server"
	server.output_path = folder.path_join("server.tres")
	server.access_output_path = folder.path_join("server_access.gd")
	server.access_class_name = "GFWorkbenchDiscoveredServerAccess"
	profile.consumer_targets = [target, server]
	var saved: Dictionary = session.call("save_profile", "user://selection-false/discovery.tres")
	if not _check(
		GFVariantData.get_option_bool(saved, "success"),
		"Save new discovery Profile"
	):
		return false
	for extension: String in ["tres", "res"]:
		if not await _check_resource_uid(profile, extension):
			return false
	dock.call("_refresh_profile")
	await get_tree().process_frame
	var filesystem: EditorFileSystem = EditorInterface.get_resource_filesystem()
	if not _check(
		not DirAccess.dir_exists_absolute(folder) and filesystem.get_filesystem_path(folder) == null,
		"Discovery fixture starts with a new directory"
	):
		return false
	var button: Button = dock.find_child(
		"Export",
		true,
		false
	) as Button
	button.pressed.emit()
	var result: Dictionary = await _selection_result(dock, session)
	if not _check(
		GFVariantData.get_option_bool(result, "success"),
		"Workbench delivers new client resource and script"
	):
		return false
	var deadline: int = Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline:
		if (
			not filesystem.is_scanning()
			and filesystem.get_filesystem_path(folder) != null
			and not filesystem.get_file_type(target.output_path).is_empty()
		):
			var registered: Dictionary = {}
			for entry: Dictionary in ProjectSettings.get_global_class_list():
				registered[entry.get("class")] = entry.get("path")
			if registered.get(target.access_class_name) == target.access_output_path and registered.get(server.access_class_name) == server.access_output_path:
				for consumer: GFConfigPipelineConsumerTarget in profile.consumer_targets:
					if not _check(
						filesystem.get_file_type(consumer.access_output_path) == "GDScript",
						"Register generated " + consumer.access_class_name
					):
						return false
				var selector: OptionButton = dock.find_child(
					"ConsumerTarget",
					true,
					false
				) as OptionButton
				var targets: LineEdit = dock.find_child(
					"ExportTargets",
					true,
					false
				) as LineEdit
				targets.text = ""
				for index: int in selector.item_count:
					if selector.get_item_metadata(index) == "client":
						selector.select(index)
				button.pressed.emit()
				var single: Dictionary = await _selection_result(dock, session)
				if not _check(
					GFVariantData.get_option_bool(single, "success") and GFVariantData.get_option_dictionary(single, "runner_result").has("manifest_result"),
					"Single client export completes"
				):
					return false
				var artifacts: ItemList = dock.find_child(
					"Artifacts",
					true,
					false
				) as ItemList
				var listed: PackedStringArray = []
				for index: int in artifacts.item_count:
					var path: String = str(artifacts.get_item_metadata(index))
					if not _check(
						FileAccess.file_exists(path),
						"Listed artifact exists at " + path
					):
						return false
					var _added: bool = listed.append(path)
				return _check(
					listed.has(target.output_path + ".manifest.json"),
					"Open the installed single-target manifest from the artifact list"
				)
		await get_tree().process_frame
	return _check(false, "Timed out waiting for workbench resource discovery")
