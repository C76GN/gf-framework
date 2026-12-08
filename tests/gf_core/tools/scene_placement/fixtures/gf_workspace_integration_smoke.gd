@tool

# 隔离编辑器中的真实 Workspace 集成；由现有原生烟测在资源用例后等待执行。
extends RefCounted


# --- 常量 ---

const _DOCK_TOOLS_SCRIPT = preload("res://addons/gf/kernel/editor/gf_plugin_dock_tools.gd")
const _RESOURCE_IDENTITY = preload("res://addons/gf/kernel/editor/workspace/gf_resource_script_identity.gd")
const _REGISTRY_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_contribution_registry.gd")
const _CATALOG_SCRIPT = preload("res://addons/gf/kernel/editor/gf_editor_contribution_catalog.gd")
const _SETTINGS_SCRIPT = preload("res://addons/gf/kernel/extension/gf_extension_settings.gd")
const _PREFERENCES_SCRIPT = preload("res://addons/gf/kernel/editor/state/gf_editor_preferences.gd")
const _CONFIG_SESSION_SCRIPT = preload("res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_session.gd")
const _EXTENSION_DOCK_SCRIPT = preload("res://addons/gf/kernel/editor/extension/gf_extension_manager_dock.gd")
const _HOME: String = "res://addons/gf/kernel/editor/workspace/gf_workspace_home.gd"
const _ASSETS: String = "res://addons/gf/tools/asset_browser/editor/gf_asset_browser_dock.gd"
const _PLACEMENT: String = "res://addons/gf/tools/scene_placement/editor/gf_scene_placement_launcher.gd"
const _TWEEN: String = "res://addons/gf/extensions/action_queue/editor/gf_tween_authoring_dock.gd"
const _CONFIG: String = "res://addons/gf/tools/config_pipeline/editor/gf_config_workbench_dock.gd"
const _BOOTSTRAP: String = "res://addons/gf/tools/project_bootstrap/editor/gf_project_bootstrap_dock.gd"
const _ACTION: String = "gf.tool.scene_placement:scene_placement.action.select_scene"


# --- 私有变量 ---

var _tools: _DOCK_TOOLS_SCRIPT = null
var _records: Dictionary = {}
var _report: Dictionary = { "ok": true, "assertions": 0 }
var _config_draft_session: _CONFIG_SESSION_SCRIPT = null


# --- 框架内部方法 ---

func run(
	plugin: EditorPlugin,
	placement: GFScenePlacementPlugin,
	scene_path: String,
	material_path: String
) -> Dictionary:
	var old_roots: Variant = ProjectSettings.get_setting(_SETTINGS_SCRIPT.EXTERNAL_EXTENSION_ROOTS_SETTING, null)
	var old_mode: Variant = ProjectSettings.get_setting(_SETTINGS_SCRIPT.EXTENSION_SELECTION_MODE_SETTING, null)
	var old_enabled: Variant = ProjectSettings.get_setting(_SETTINGS_SCRIPT.ENABLED_EXTENSIONS_SETTING, null)
	_SETTINGS_SCRIPT.set_enabled_extension_ids(["gf.action_queue"])
	_SETTINGS_SCRIPT.clear_manifest_cache()
	_PREFERENCES_SCRIPT.set_value("startup_mode", "manual")
	_PREFERENCES_SCRIPT.set_value("selected_page", "gf.kernel.home")
	await _run_cases(
		plugin,
		placement,
		scene_path,
		material_path
	)
	if GFVariantData.get_option_bool(_report, "ok"):
		await _verify_root_plugin_refresh(
			plugin,
			scene_path,
			material_path
		)
	if _tools != null:
		_tools.cleanup(plugin)
	_tools = null
	ProjectSettings.set_setting(_SETTINGS_SCRIPT.EXTERNAL_EXTENSION_ROOTS_SETTING, old_roots)
	ProjectSettings.set_setting(_SETTINGS_SCRIPT.EXTENSION_SELECTION_MODE_SETTING, old_mode)
	ProjectSettings.set_setting(_SETTINGS_SCRIPT.ENABLED_EXTENSIONS_SETTING, old_enabled)
	_SETTINGS_SCRIPT.clear_manifest_cache()
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	return _report.duplicate(true)


# --- 私有/辅助方法 ---

func _run_cases(
	plugin: EditorPlugin,
	placement: GFScenePlacementPlugin,
	scene_path: String,
	material_path: String
) -> void:
	var standard: Dictionary = _REGISTRY_SCRIPT.load_manifest_report("res://addons/gf/standard/editor/gf_editor_contributions.json")
	var catalog: Dictionary = _CATALOG_SCRIPT.load_catalog_report(
		"res://addons/gf/gf_builtin_tool_contributions.json",
		GFVariantData.get_option_dictionary(standard, "records")
	)
	if not _check(
		GFVariantData.get_option_string(standard, "state") == "valid" and GFVariantData.get_option_string(catalog, "state") == "valid",
		"Workspace contribution sources did not load as valid pure data."
	):
		return
	_records = GFVariantData.get_option_dictionary(catalog, "records")
	_tools = _DOCK_TOOLS_SCRIPT.new()
	_setup(plugin)
	var context: GFEditorToolContext = _context()
	if not _check(
		context != null and context.undo_manager == plugin.get_undo_redo(),
		"Workspace did not retain the real editor Undo manager."
	):
		return
	var tasks: Array[Dictionary] = context.get_workspace_tasks()
	var actions: Array[Dictionary] = context.get_resource_actions(PackedStringArray([scene_path]))
	if not _check(
		not tasks.is_empty()
		and not actions.is_empty()
		and _tools.get_workspace_window() == null,
		"Querying tasks/actions constructed a Workspace or tool page."
	):
		return
	_report["workspace_task_discovery_lazy"] = true
	if not await _verify_scene_review(
		plugin,
		scene_path,
		material_path
	):
		return
	_tools.show_workspace()
	var window: Window = _tools.get_workspace_window()
	var workspace: Control = _workspace(window)
	window.size = window.min_size
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	var home: Control = _find_page(workspace, _HOME)
	if not _check(
		home != null
		and GFVariantData.to_int(workspace.call("get_page_count")) == 2
		and _find_page(workspace, _ASSETS) == null
		and _find_page(workspace, _PLACEMENT) == null
		and _find_page(workspace, _TWEEN) == null
		and _find_page(workspace, _CONFIG) == null
		and _find_page(workspace, _BOOTSTRAP) == null,
		"Showing Home eagerly instantiated an unrelated tool page."
	):
		return
	var search: Node = home.find_child(
		"TaskSearch",
		true,
		false
	)
	if not _check(
		search is LineEdit
		and home.get_window() == window
		and home.is_visible_in_tree()
		and home.size.x > 200.0
		and home.get_theme_default_font() != null,
		"The actual Workspace Home GUI/theme is not usable in its native Window."
	):
		return
	if not await _capture(window, "workspace_home.png"):
		return
	var asset_task: Dictionary = _find_task(tasks, _ASSETS)
	if not _check(
		not asset_task.is_empty() and _press_task(home, asset_task),
		"The native Home task button did not expose the asset workbench."
	):
		return
	var asset_page: Control = _find_page(workspace, _ASSETS)
	if not _check(
		asset_page != null,
		"The Home task did not create the registered asset page."
	):
		return
	if not await _wait_fresh(plugin, asset_page):
		return
	var grid_node: Node = asset_page.find_child(
		"AssetGrid",
		true,
		false
	)
	var menu_node: Node = asset_page.find_child(
		"ResourceActions",
		true,
		false
	)
	if not _check(
		grid_node is ItemList and menu_node is MenuButton,
		"The actual asset page does not expose its native grid and resource menu."
	):
		return
	var grid: ItemList = grid_node
	var menu: MenuButton = menu_node
	if not await _verify_local_input_menus(
		plugin,
		asset_page,
		grid,
		menu
	):
		return
	if not _verify_binary_script_bindings():
		return
	if not await _verify_query_lifecycle(
		plugin,
		asset_page.get_window(),
		workspace,
		asset_page,
		grid,
		menu,
		scene_path
	):
		return
	if not _check(
		_select_path(grid, material_path),
		"The Workspace index omitted the source material."
	):
		return
	menu.show_popup()
	var popup: PopupMenu = menu.get_popup()
	var index: int = _action_index(popup)
	if not _check(
		index >= 0
		and popup.is_item_disabled(index)
		and not popup.get_item_tooltip(index).is_empty(),
		"A non-PackedScene selection did not disable placement with a reason."
	):
		return
	popup.hide()
	if not _check(
		_select_path(grid, scene_path),
		"The Workspace index omitted the placement scene."
	):
		return
	if not await _capture(
		asset_page.get_window(),
		"workspace_assets.png"
	):
		return
	var manager: EditorUndoRedoManager = plugin.get_undo_redo()
	var edited_scene: Node = EditorInterface.get_edited_scene_root()
	var history: UndoRedo = manager.get_history_undo_redo(manager.get_object_history_id(edited_scene))
	var global_history: UndoRedo = manager.get_history_undo_redo(0)
	var scene_version: int = history.get_version()
	var global_version: int = global_history.get_version()
	var child_count: int = edited_scene.get_child_count()
	menu.show_popup()
	index = _action_index(popup)
	if not _check(
		index >= 0 and not popup.is_item_disabled(index),
		"The native resource menu did not enable the selected PackedScene action."
	):
		return
	var retired_menu_id: int = popup.get_item_id(index)
	popup.hide()
	if not _check(
		_select_path(grid, material_path),
		"Cannot change the selection for the queued-menu regression."
	):
		return
	popup.id_pressed.emit(retired_menu_id)
	if not _check(
		_find_page(workspace, _PLACEMENT) == null and history.get_version() == scene_version,
		"A queued old menu ID routed a replacement selection."
	):
		return
	if not _check(
		_select_path(grid, scene_path),
		"Cannot restore the scene selection for native routing."
	):
		return
	menu.show_popup()
	index = _action_index(popup)
	if not _check(
		index >= 0 and popup.get_item_id(index) != retired_menu_id,
		"A refreshed resource menu reused a retired item ID."
	):
		return
	var action_menu_id: int = popup.get_item_id(index)
	popup.hide()
	popup.id_pressed.emit(action_menu_id)
	await plugin.get_tree().process_frame
	if not _check(
		_find_page(workspace, _PLACEMENT) != null
		and placement.get_panel().get_source_scene().resource_path == scene_path
		and not GFVariantData.get_option_bool(
			placement.get_snapshot(),
			"active"
		),
		"Native resource-menu routing did not select the source without starting placement."
	):
		return
	if not _check(
		history.get_version() == scene_version
		and global_history.get_version() == global_version
		and edited_scene.get_child_count() == child_count,
		"Workspace navigation or source handoff wrote Undo or instantiated a scene."
	):
		return
	_report["workspace_resource_action_handoff"] = true
	_report["workspace_native_ui"] = true
	var selected_id: String = str(workspace.call("get_selected_page_id"))
	window.call("hide_workspace")
	_tools.show_workspace()
	if not _check(
		_tools.get_workspace_window() == window and str(workspace.call("get_selected_page_id")) == selected_id,
		"Hiding/reopening Workspace changed its stable selected page."
	):
		return
	var old_asset: WeakRef = weakref(asset_page)
	_setup(plugin)
	if not _check(
		context.get_workspace_tasks().is_empty()
		and not (
			GFVariantData.get_option_bool(
				context.request_resource_action(
					_ACTION,
					PackedStringArray([scene_path])
				),
				"ok"
			)
		),
		"A replaced context retained routing authority."
	):
		return
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	if not _check(
		old_asset.get_ref() == null and str(workspace.call("get_selected_page_id")) == selected_id,
		"Contribution refresh retained an old asset page or lost its stable page ID."
	):
		return
	context = _context()
	if not _check_onboarding_tasks(context, workspace):
		return
	if not await _capture(
		_tools.get_tool_window(_BOOTSTRAP),
		"workspace_project_initialization.png"
	):
		return
	if not await _verify_extension_reference_session(plugin, workspace):
		return
	var tween_task: Dictionary = _find_task(
		context.get_workspace_tasks(),
		_TWEEN,
		"new_resource"
	)
	if not _check(
		not tween_task.is_empty(),
		"The enabled Tween extension did not publish its new-resource task."
	):
		return
	var root_files: PackedStringArray = DirAccess.get_files_at("res://")
	var task_report: Dictionary = context.request_workspace_task(str(tween_task.get("source_id")))
	var dialog_node: Node = EditorInterface.get_base_control().find_child(
		"GFTweenCreateDialog",
		true,
		false
	)
	if not _check(
		GFVariantData.get_option_bool(task_report, "ok")
		and dialog_node is EditorFileDialog
		and DirAccess.get_files_at("res://") == root_files,
		"The Tween task did not open only a native creation dialog."
	):
		return
	var dialog: EditorFileDialog = dialog_node
	if not _check(dialog.visible, "Tween creation dialog is not visible."):
		return
	var dialog_ref: WeakRef = weakref(dialog)
	dialog.hide()
	_report["workspace_tween_task_dialog"] = true
	var window_ref: WeakRef = weakref(window)
	var workspace_ref: WeakRef = weakref(workspace)
	_tools.cleanup(plugin)
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	if not _check(
		window_ref.get_ref() == null
		and workspace_ref.get_ref() == null
		and dialog_ref.get_ref() == null
		and context.get_workspace_tasks().is_empty(),
		"Workspace cleanup left windows/pages/dialogs or a live routing context."
	):
		return
	_report["workspace_context_and_window_lifecycle"] = true


func _verify_extension_reference_session(plugin: EditorPlugin, workspace: Control) -> bool:
	var settings_digest: String = FileAccess.get_sha256("res://project.godot")
	var page: Control = _tools.open_workspace_page(_DOCK_TOOLS_SCRIPT.EXTENSION_MANAGER_DOCK_SCRIPT_PATH)
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	if not _check(
		page is _EXTENSION_DOCK_SCRIPT and page.is_visible_in_tree(),
		"The native Workspace did not open the actual extension manager."
	):
		return false
	var dock: _EXTENSION_DOCK_SCRIPT = page
	dock._set_all_enabled(true)
	dock._on_extension_toggled(false, "gf.action_queue")
	var scan: Button = dock._usage_scan_button
	var cancel: Button = dock._usage_cancel_button
	if not _check(
		scan != null
		and cancel != null
		and not scan.disabled
		and cancel.disabled,
		"The native extension page lacks usable scan/cancel buttons."
	):
		return false
	scan.pressed.emit()
	if not _check(
		dock._usage_task != null
		and dock._usage_report.is_empty()
		and not cancel.disabled,
		"The native scan button did not start an unpublished audit session."
	):
		return false
	var samples: Array[Dictionary] = []
	var first: Dictionary = dock._usage_task.get_progress()
	var deadline: int = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline and dock._usage_task != null:
		await plugin.get_tree().process_frame
		if dock._usage_task == null:
			break
		var progress: Dictionary = dock._usage_task.get_progress()
		if (
			GFVariantData.get_option_int(progress, "entries") > GFVariantData.get_option_int(first, "entries")
			or GFVariantData.get_option_int(progress, "scanned_bytes") > GFVariantData.get_option_int(first, "scanned_bytes")
			or GFVariantData.get_option_int(progress, "line_offset") > 0
		):
			samples.append(progress)
			break
	if not _check(
		not samples.is_empty()
		and dock._usage_task != null
		and dock._status_label.text.contains(dock._format_usage_progress(samples[0]))
		and dock._usage_report.is_empty(),
		"Native frames did not expose real audit progress before completion."
	):
		return false
	cancel.pressed.emit()
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	if not _check(
		dock._usage_task == null
		and dock._usage_report.is_empty()
		and cancel.disabled
		and not scan.disabled
		and dock._status_label.text.contains(GFEditorText.text("editor.extension_manager.reference_audit_canceled_no_results_were_published_you")),
		"Cancelling a native scan published a report or prevented rescan."
	):
		return false
	scan.pressed.emit()
	var phases: PackedStringArray = PackedStringArray()
	deadline = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline and dock._usage_task != null:
		var progress: Dictionary = dock._usage_task.get_progress()
		var phase: String = GFVariantData.get_option_string(progress, "phase")
		if not phases.has(phase):
			var _appended: bool = phases.append(phase)
			if samples.size() < 12:
				samples.append(progress)
		await plugin.get_tree().process_frame
	var reference_count: int = GFVariantData.get_option_int(dock._usage_report, "reference_count")
	var complete_status: String = GFEditorText.text("editor.extension_manager.reference_scan_complete_no_direct_references_to_disabled")
	if reference_count > 0:
		complete_status = GFEditorText.text("editor.extension_manager.reference_scan_complete_found_disabled_extension_references") % reference_count
	var evidence_found: bool = false
	for value: Variant in GFVariantData.get_option_array(dock._usage_report, "weak_references"):
		if value is Dictionary:
			var evidence: Dictionary = value
			if GFVariantData.get_option_string(evidence, "path") == "res://reference_session_smoke.cfg":
				evidence_found = true
	if not _check(
		dock._usage_task == null
		and not dock._usage_report.is_empty()
		and not GFVariantData.get_option_bool(dock._usage_report, "partial_scan")
		and evidence_found
		and phases.size() >= 2
		and dock._status_label.text.contains(complete_status)
		and FileAccess.get_sha256("res://project.godot") == settings_digest,
		"Native rescan did not finish with real fixture evidence and unchanged saved settings."
	):
		return false
	dock._refresh_extensions()
	_report["workspace_extension_reference_session"] = true
	_report["workspace_extension_reference_progress"] = samples
	_report["workspace_extension_reference_phases"] = phases
	return _check(
		_find_page(workspace, _DOCK_TOOLS_SCRIPT.EXTENSION_MANAGER_DOCK_SCRIPT_PATH) == dock,
		"Audit replaced its native page unexpectedly."
	)


func _check_onboarding_tasks(context: GFEditorToolContext, workspace: Control) -> bool:
	var tasks: Array[Dictionary] = context.get_workspace_tasks()
	var config_task: Dictionary = _find_task(tasks, _CONFIG)
	var bootstrap_task: Dictionary = _find_task(
		tasks,
		_BOOTSTRAP,
		"new_project"
	)
	if not _check(
		not config_task.is_empty() and not bootstrap_task.is_empty(),
		"Configuration and project-initialization tasks must be contributed by their own tools."
	):
		return false
	var root_files: PackedStringArray = DirAccess.get_files_at("res://")
	var settings_digest: String = FileAccess.get_sha256("res://project.godot")
	var config_report: Dictionary = context.request_workspace_task(str(config_task.get("source_id")))
	var config_page: Control = _find_page(workspace, _CONFIG)
	if not _check(
		GFVariantData.get_option_bool(config_report, "ok")
		and config_page != null
		and config_page.is_visible_in_tree()
		and config_page.find_child(
			"NewProfile",
			true,
			false
		) is Button,
		"The configuration task did not open the real workbench with its first-use action."
	):
		return false
	var bootstrap_report: Dictionary = context.request_workspace_task(str(bootstrap_task.get("source_id")))
	var bootstrap_page: Control = _find_page(workspace, _BOOTSTRAP)
	if not _check(
		GFVariantData.get_option_bool(bootstrap_report, "ok")
		and bootstrap_page != null
		and bootstrap_page.is_visible_in_tree()
		and bootstrap_page.find_child(
			"OutputDirectory",
			true,
			false
		) is LineEdit,
		"The project-initialization task did not open the real wizard."
	):
		return false
	if not _check(
		DirAccess.get_files_at("res://") == root_files
		and FileAccess.get_sha256("res://project.godot") == settings_digest
		and not DirAccess.dir_exists_absolute("res://app")
		and not DirAccess.dir_exists_absolute("res://config"),
		"Opening onboarding tasks created default project files or saved project settings."
	):
		return false
	_report["workspace_onboarding_tasks"] = true
	return true


func _verify_root_plugin_refresh(
	plugin: EditorPlugin,
	scene_path: String,
	material_path: String
) -> void:
	_tools = null
	EditorInterface.set_plugin_enabled("gf", true)
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	var root_plugin: EditorPlugin = null
	for node: Node in plugin.get_tree().root.find_children(
		"*",
		"EditorPlugin",
		true,
		false
	):
		var script: Script = node.get_script()
		if (
			script != null
			and script.resource_path == "res://addons/gf/plugin.gd"
			and node is EditorPlugin
		):
			root_plugin = node
	if _check(
		root_plugin != null,
		"The real GF root EditorPlugin was not enabled."
	):
		await _run_root_refresh_case(
			plugin,
			root_plugin,
			scene_path,
			material_path
		)
	if _config_draft_session != null:
		_config_draft_session.clear_profile()
		_config_draft_session = null
	EditorInterface.set_plugin_enabled("gf", false)
	_tools = null
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame


func _verify_saved_audio_bank_inspector(plugin: EditorPlugin) -> bool:
	var ancestor: Node = EditorInterface.get_inspector()
	while ancestor != null and not ancestor is EditorDock:
		ancestor = ancestor.get_parent()
	if not _check(
		ancestor is EditorDock,
		"The native Inspector has no dock."
	):
		return false
	var inspector_dock: EditorDock = ancestor
	inspector_dock.make_visible()
	if not await _check_saved_audio_bank(plugin, false):
		return false
	if not await _check_saved_audio_bank(plugin, true):
		return false
	_report["workspace_saved_audio_bank_inspector"] = true
	return true


func _check_saved_audio_bank(plugin: EditorPlugin, plain_project_scripts: bool) -> bool:
	var path: String = "res://smoke_audio_bank_%s.tres" % str(plain_project_scripts)
	var bank: GFAudioBank = GFAudioBank.new()
	var clip: GFAudioClip = GFAudioClip.new()
	if plain_project_scripts:
		bank.set_script(preload("project_audio_bank.gd"))
		clip.set_script(preload("project_audio_clip.gd"))
	bank.clips = { &"": GFAudioClip.new(), &"no_source": clip }
	if not _check(
		ResourceSaver.save(bank, path) == OK,
		"Could not save the audio bank fixture."
	):
		return false
	var reopened: Resource = ResourceLoader.load(
		path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE_DEEP
	)
	if not _check(
		reopened is GFAudioBank,
		"The saved bank did not reopen in the editor."
	):
		return false
	var inspector: EditorInspector = EditorInterface.get_inspector()
	inspector.edit(reopened)
	var validate: Button
	var import_button: Button
	var deadline: int = Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		await plugin.get_tree().process_frame
		var panel: Node = inspector.find_child(
			"GFAudioBankInspector",
			true,
			false
		)
		if panel != null and inspector.get_edited_object() == reopened:
			validate = panel.find_child(
				"ValidatePlaybackSettings",
				true,
				false
			) as Button
			import_button = panel.find_child(
				"ImportClips",
				true,
				false
			) as Button
		if validate != null and import_button != null:
			break
	if not _check(
		validate != null and import_button != null,
		"The registered audio bank Inspector did not offer validation and import for %s (inspected=%s)."
		% [path, inspector.get_edited_object()]
	):
		return false
	if not _check(
		import_button.disabled == plain_project_scripts,
		"The import button did not respect the saved bank's tool mode."
	):
		return false
	validate.pressed.emit()
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	var bank_message: String = GFEditorText.text("standard_audio.audio_clip_id_is_empty")
	var clip_message: String = GFEditorText.text("standard_audio.audio_clip_has_no_stream_or_path")
	var notice: String = GFEditorText.text("standard_audio.editor_builtin_validation")
	var displayed: bool = false
	for node: Node in validate.get_parent().get_children():
		if node is Label:
			var label: Label = node
			var lines: PackedStringArray = label.tooltip_text.split("\n")
			if (
				lines.has("empty_clip_id: " + bank_message)
				and lines.has("missing_audio_source: " + clip_message)
				and lines.has("editor_builtin_validation: " + notice) == plain_project_scripts
			):
				displayed = true
	inspector.edit(null)
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	return _check(displayed, "Validating the reopened bank did not display its bank and clip diagnostics.")


func _run_root_refresh_case(
	plugin: EditorPlugin,
	root_plugin: EditorPlugin,
	scene_path: String,
	material_path: String
) -> void:
	if not await _verify_saved_audio_bank_inspector(plugin):
		return
	var tools_value: Variant = root_plugin.get("_dock_tools")
	if not _check(
		tools_value is _DOCK_TOOLS_SCRIPT,
		"The real root plugin did not initialize its Workspace host."
	):
		return
	_tools = tools_value
	var config_page: Control = _tools.open_workspace_page(_CONFIG)
	var config_session_value: Variant = config_page.get("_session") if config_page != null else null
	if not _check(
		config_session_value is _CONFIG_SESSION_SCRIPT,
		"The real root did not expose the configuration workbench session."
	):
		return
	_config_draft_session = config_session_value
	_config_draft_session.create_profile(
		"res://tests/gf_core/tools/config_pipeline/fixtures/items.csv",
		"review_dirty_config",
		"res://generated/config"
	)
	var config_profile: GFConfigPipelineProfile = _config_draft_session.get_profile()
	config_profile.version = "review-draft"
	_config_draft_session.mark_changed()
	var config_reference: WeakRef = weakref(config_page)
	var page: Control = _tools.open_workspace_page(_ASSETS)
	if (
		not _check(
			page != null,
			"The real root plugin could not open Asset Browser."
		)
		or not await _wait_fresh(plugin, page)
	):
		return
	var grid: ItemList = page.find_child(
		"AssetGrid",
		true,
		false
	)
	if not _check(
		_select_path(grid, material_path),
		"The real root index omitted the source resource."
	):
		return
	var _opened: Variant = page.call("_open_tables")
	var table: GFResourceTableEditor = null
	for child: Node in page.find_children(
		"*",
		"",
		true,
		false
	):
		if child is GFResourceTableEditor:
			table = child
	if not _check(
		table != null and table.get_resources().size() == 1,
		"The real root page did not create a source table."
	):
		return
	var resource: Resource = table.get_resources()[0]
	var original: float = GFVariantData.to_float(resource.get("roughness"))
	var edited: float = 0.75 if not is_equal_approx(original, 0.75) else 0.25
	var before_disk: String = FileAccess.get_sha256(material_path)
	var changed: Dictionary = _edit_roughness(table, edited)
	if not _check(
		GFVariantData.get_option_bool(changed, "ok") and FileAccess.get_sha256(material_path) == before_disk,
		"The dirty-table edit must not save implicitly: %s / disk_equal=%s"
		% [JSON.stringify(changed), FileAccess.get_sha256(material_path) == before_disk]
	):
		return
	var old_page: WeakRef = weakref(page)
	var old_context: GFEditorToolContext = _context()
	var _requested: Variant = root_plugin.call("_on_editor_contributions_refresh_requested")
	var deadline: int = Time.get_ticks_msec() + 15000
	while _context() == old_context and Time.get_ticks_msec() < deadline:
		await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	if not _check(
		_context() != old_context and old_context.get_workspace_tasks().is_empty(),
		"The real root contribution refresh did not revoke its old context."
	):
		return
	page = _tools.open_workspace_page(_ASSETS)
	var source_draft_retained: bool = (
		old_page.get_ref() != null
		and page == old_page.get_ref()
		and is_instance_valid(table)
	)
	if not _check(source_draft_retained, "The real root contribution refresh discarded an unsaved source table."):
		return
	var config_draft_retained: bool = (
		config_reference.get_ref() != null
		and config_reference.get_ref() == _find_page(page, _CONFIG)
		and _config_draft_session.get_profile() == config_profile
		and config_profile.version == "review-draft"
	)
	if not _check(config_draft_retained, "Real contribution refresh discarded the unsaved Config profile or its instance."):
		return
	if not await _wait_fresh(plugin, page):
		return
	if not _check(
		FileAccess.get_sha256(material_path) == before_disk,
		"Retaining a dirty page must not save implicitly."
	):
		return
	var tables_value: Variant = page.get("_tables")
	if not _check(
		tables_value is Control,
		"The retained page lost its table owner."
	):
		return
	var tables: Control = tables_value
	var baseline_still_dirty: bool = tables.call("has_unsaved_changes") == true
	if not _check(baseline_still_dirty, "Refresh replaced the dirty fingerprint with a new saved baseline."):
		return
	var workspace: Control = _workspace(page.get_window())
	var remaining: Array[Dictionary] = []
	var records_value: Variant = workspace.get("_dock_records")
	if records_value is Array:
		var current_records: Array = records_value
		for value: Variant in current_records:
			if value is Dictionary:
				var record: Dictionary = value
				if record.get("path") != _ASSETS:
					remaining.append(record)
	# 注入撤销后的贡献快照，随后由真正根插件刷新恢复正式贡献。
	var _revoked: Variant = workspace.call(
		"setup",
		remaining,
		_context()
	)
	var _context_reset: Variant = workspace.call(
		"set_editor_context",
		_context()
	)
	var notice: Label = workspace.find_child(
		"WorkspaceDraftNotice",
		true,
		false
	)
	var revoked_draft_readonly: bool = (
		page.is_inside_tree()
		and page.get("_context") == null
		and _tools.open_workspace_page(_ASSETS) == null
		and notice != null
		and notice.visible
		and tables.call("has_unsaved_changes") == true
	)
	if not _check(revoked_draft_readonly, "The revoked contribution did not retain a visible read-only draft with routing denied."):
		return
	var _rejected_save: Variant = tables.call("_save_resources")
	var revoked_actions_denied: bool = (FileAccess.get_sha256(material_path) == before_disk and page.call("get_selected_resource_paths") == PackedStringArray())
	if not _check(revoked_actions_denied, "A revoked draft saved or exposed actionable resources."):
		return
	if not await _capture(
		page.get_window(),
		"workspace_draft_readonly.png"
	):
		return
	old_context = _context()
	var _restore_requested: Variant = root_plugin.call("_on_editor_contributions_refresh_requested")
	deadline = Time.get_ticks_msec() + 15000
	while _context() == old_context and Time.get_ticks_msec() < deadline:
		await plugin.get_tree().process_frame
	page = _tools.open_workspace_page(_ASSETS)
	var source_draft_restored: bool = (
		page == old_page.get_ref()
		and page.get("_context") == _context()
		and not notice.visible
	)
	if (not _check(source_draft_restored, "Restoring the exact contribution did not rebind the original draft.") or not await _wait_fresh(plugin, page)):
		return
	var _saved: Variant = tables.call("_save_resources")
	var disk: Resource = ResourceLoader.load(
		material_path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	var pending_edit_saved: bool = (
		disk != null
		and is_equal_approx(
			GFVariantData.to_float(disk.get("roughness")),
			edited
		)
		and tables.call("has_unsaved_changes") == false
	)
	if not _check(pending_edit_saved, "Explicit save after contribution refresh skipped the pending resource edit."):
		return
	var manager: EditorUndoRedoManager = root_plugin.get_undo_redo()
	var history: UndoRedo = manager.get_history_undo_redo(manager.get_object_history_id(resource))
	var undone: bool = history.undo()
	disk = ResourceLoader.load(
		material_path,
		"",
		ResourceLoader.CACHE_MODE_IGNORE
	)
	var undo_kept_disk_separate: bool = (
		undone
		and is_equal_approx(
			GFVariantData.to_float(resource.get("roughness")),
			original
		)
		and tables.call("has_unsaved_changes") == true
		and is_equal_approx(
			GFVariantData.to_float(disk.get("roughness")),
			edited
		)
	)
	if not _check(undo_kept_disk_separate, "Native Undo after retained-table save did not preserve separate memory/disk state."):
		return
	var _redone: bool = history.redo()
	if not _check_onboarding_tasks(
		_context(),
		workspace
	):
		return
	page = _tools.open_workspace_page(_ASSETS)
	if (
		not await _wait_fresh(plugin, page)
		or not _check(
			_select_path(grid, scene_path),
			"The refreshed asset source omitted the PackedScene."
		)
	):
		return
	var menu: MenuButton = page.find_child(
		"ResourceActions",
		true,
		false
	)
	menu.show_popup()
	var popup: PopupMenu = menu.get_popup()
	var action_index: int = _action_index(popup)
	if not _check(
		action_index >= 0 and not popup.is_item_disabled(action_index),
		"Real root refresh lost the native asset resource menu action."
	):
		return
	var action_menu_id: int = popup.get_item_id(action_index)
	popup.hide()
	popup.id_pressed.emit(action_menu_id)
	if not _check(
		_find_page(workspace, _PLACEMENT) != null,
		"The native asset menu did not hand off after real root refresh."
	):
		return
	var routed: Dictionary = _context().request_resource_action(
		_ACTION,
		PackedStringArray([scene_path])
	)
	if not _check(
		GFVariantData.get_option_bool(routed, "ok") and GFVariantData.get_option_string(routed, "status") == "source_selected",
		"Real root refresh lost the resource action or its receiver status."
	):
		return
	var message: String = GFVariantData.get_option_string(routed, "message")
	if not _check(
		not message.is_empty() and message != GFVariantData.get_option_string(routed, "status"),
		"The actual source-selection receiver must provide readable UI feedback, not its status code."
	):
		return
	_report["workspace_root_refresh_preserves_resource_draft"] = true
	_report["workspace_root_refresh_preserves_config_draft"] = true
	_report["workspace_revoked_draft_readonly_and_restored"] = true
	_report["workspace_root_refresh_preserves_tasks_and_actions"] = true
	await _verify_external_entries(
		plugin,
		root_plugin,
		scene_path
	)


func _edit_roughness(table: GFResourceTableEditor, value: float) -> Dictionary:
	var tree: Tree = table.find_child(
		"ResourceTree",
		true,
		false
	)
	var picker: OptionButton = table.find_child(
		"MultiPropertyPicker",
		true,
		false
	)
	if tree == null or picker == null:
		return { "ok": false, "status": "missing_table_controls" }
	var row: TreeItem = tree.get_root().get_first_child()
	row.select(0)
	tree.multi_selected.emit(
		row,
		0,
		true
	)
	for index: int in range(picker.item_count):
		if picker.get_item_text(index) == "roughness":
			picker.select(index)
			picker.item_selected.emit(index)
	var component: Node = table.find_child(
		"Component_value",
		true,
		false
	)
	if component != null:
		for child: Node in component.get_children():
			if child is SpinBox:
				var spin: SpinBox = child
				spin.value = value
				return table.apply_selected_property()
	return { "ok": false, "status": "missing_roughness_component" }


func _setup(plugin: EditorPlugin) -> void:
	_tools.setup(
		plugin,
		_record_array("dock_records"),
		_record_array("task_records"),
		_record_array("resource_action_records")
	)


func _record_array(key: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for value: Variant in GFVariantData.get_option_array(_records, key):
		if value is Dictionary:
			result.append(value)
	return result


func _context() -> GFEditorToolContext:
	var value: Variant = _tools.get("_editor_context")
	return value if value is GFEditorToolContext else null


func _workspace(window: Window) -> Control:
	var value: Variant = window.call("get_workspace")
	return value if value is Control else null


func _verify_external_entries(
	plugin: EditorPlugin,
	root_plugin: EditorPlugin,
	scene_path: String
) -> void:
	const ID: String = "studio.star_map:inspect_scene"
	const PATH: String = "res://third_party/star_map/editor/star_map.gd"
	_SETTINGS_SCRIPT.set_external_extension_roots(["res://third_party"])
	_SETTINGS_SCRIPT.set_enabled_extension_ids(
		[
			"gf.action_queue",
			"studio.star_map",
			"gf.save",
		]
	)
	if not await _refresh_entries(plugin, root_plugin):
		return
	if not await _verify_scene_tree_targets(plugin, scene_path):
		return
	var positions: RefCounted = _tools.get_entry_points()
	var selection: PackedStringArray = [scene_path]
	for location: String in ["filesystem", "scene_tabs"]:
		var choices: Array = positions.call(
			"entries_at",
			location,
			selection
		)
		var title: String = GFEditorText.text("studio.star_map:validate")
		if not _check(
			title != "studio.star_map:validate" and choices.any(
				func(row: Dictionary) -> bool:
					return row["action_id"] == ID and row["title"] == title,
			),
			"External manifest did not install its localized scene action in " + location
		):
			return
	var previous_workspace: Window = _tools.get_workspace_window()
	var _invoked: Variant = positions.call(
		"activate_entry",
		"filesystem",
		ID,
		selection
	)
	var window: Window = _tools.get_tool_window(PATH)
	if not _check(
		window != null
		and window.visible
		and _tools.get_workspace_window() == previous_workspace,
		"An external tool required a workspace page."
	):
		return
	var content: Control = _find_page(
		_workspace(window),
		PATH
	)
	if not _check(
		content != null and str(content.get_meta("inspected_scene", "")) == scene_path,
		"External tool received a different scene."
	):
		return
	_SETTINGS_SCRIPT.set_enabled_extension_ids(["gf.action_queue"])
	if not await _refresh_entries(plugin, root_plugin):
		return
	for location: String in ["filesystem", "scene_tabs"]:
		var choices: Array = _tools.get_entry_points().entries_at(location, selection)
		if not _check(
			not choices.any(
				func(row: Dictionary) -> bool:
					return row["action_id"] == ID,
			),
			"Disabled external action remained visible."
		):
			return
	var inactive: Array[Dictionary] = _context().get_tool_map()
	if not _check(
		inactive.any(
			func(row: Dictionary) -> bool:
				return (
					row["source_id"] == ID
					and row["title"] == "Star Map"
					and not row["available"]
				),
		),
		"A disabled external tool exposed a raw translation key on the map."
	):
		return
	var _stale: Variant = positions.call(
		"activate_entry",
		"scene_tabs",
		ID,
		selection
	)
	_report["workspace_external_scene_entries_revoke"] = _check(
		_tools.get_tool_window(PATH) == null,
		"A stale entry reopened the disabled tool."
	)


func _verify_scene_tree_targets(plugin: EditorPlugin, other_scene: String) -> bool:
	var first: Node = EditorInterface.get_edited_scene_root()
	var first_path: String = first.scene_file_path
	var tasks: Array[Dictionary] = []
	for record: Dictionary in _context().get_workspace_tasks():
		var locations: Array = record.get("placements", [])
		if record["available"] and locations.has("scene_tree"):
			tasks.append(record)
	if not _check(
		tasks.size() == 3 and first_path != other_scene,
		"The three scene inspectors require distinct targets."
	):
		return false
	var windows: Dictionary[String, Window] = {}
	for scene: String in [
		first_path,
		other_scene,
		first_path,
	]:
		EditorInterface.open_scene_from_path(scene)
		await plugin.get_tree().process_frame
		var root: Node = EditorInterface.get_edited_scene_root()
		if not _check(
			root != null and root.scene_file_path == scene,
			"The scene fixture did not switch targets."
		):
			return false
		for task: Dictionary in tasks:
			var path: String = str(task["page_path"])
			_tools.get_entry_points().activate_entry(
				"scene_tree",
				str(task["source_id"])
			)
			var window: Window = _tools.get_tool_window(path)
			var previous: Window = windows.get(path, window)
			if not _check(
				window != null and previous == window,
				"The scene inspector lost its standalone window."
			):
				return false
			windows[path] = window
			var view: Control = _find_page(
				_workspace(window),
				path
			)
			var target: WeakRef = view.get("_root_ref")
			var observed: Variant = target.get_ref() if target != null else null
			if not _check(
				is_same(observed, root),
				"Reopening a scene inspector retained its previous scene: " + path
			):
				return false
			window.hide()
	return true


func _refresh_entries(plugin: EditorPlugin, root_plugin: EditorPlugin) -> bool:
	var old: GFEditorToolContext = _context()
	var _requested: Variant = root_plugin.call("_on_editor_contributions_refresh_requested")
	var deadline: int = Time.get_ticks_msec() + 15000
	while old == _context() and Time.get_ticks_msec() < deadline:
		await plugin.get_tree().process_frame
	return _check(
		old != _context(),
		"Editor contribution refresh did not apply the external tool selection."
	)


func _verify_scene_review(
	plugin: EditorPlugin,
	scene_path: String,
	material_path: String
) -> bool:
	var path: String = "res://addons/gf/tools/ui_review/editor/gf_ui_review_dock.gd"
	var action: String = "gf.tool.ui_review:ui_review.action.compare_scene"
	var native: RefCounted = _tools.get_entry_points()
	var selection: PackedStringArray = [scene_path]
	for location: String in ["filesystem", "scene_tabs"]:
		var entries: Array = native.call(
			"entries_at",
			location,
			selection
		)
		if not _check(
			entries.any(
				func(row: Dictionary) -> bool:
					return row["action_id"] == action,
			),
			"Missing native scene entry: " + location
		):
			return false
	var incompatible: Array = native.call(
		"entries_at",
		"filesystem",
		PackedStringArray([material_path])
	)
	if not _check(
		not incompatible.any(
			func(row: Dictionary) -> bool:
				return row["action_id"] == action,
		),
		"A material advertised a scene comparison."
	):
		return false
	var edited: Node = EditorInterface.get_edited_scene_root()
	var _activated: Variant = native.call(
		"activate_entry",
		"scene_tabs",
		action,
		selection
	)
	var window: Window = _tools.get_tool_window(path)
	if not _check(
		window != null
		and window.visible
		and _tools.get_workspace_window() == null,
		"Scene comparison opened the workspace or failed to open its own window."
	):
		return false
	var review: Control = _find_page(
		_workspace(window),
		path
	)
	var picker: EditorResourcePicker = review.get("_fixture")
	if not _check(
		edited != null
		and edited.scene_file_path != scene_path
		and picker.edited_resource.resource_path == scene_path
		and GFVariantData.to_int(review.get("_pid")) <= 0,
		"The clicked scene was replaced by the active scene or started a job."
	):
		return false
	var folder: String = OS.get_user_data_dir().path_join("entry-review")
	if not _check(
		DirAccess.make_dir_recursive_absolute(folder) == OK,
		"Could not create the fixture image directory."
	):
		return false
	var sample: Image = Image.create_empty(
		320,
		180,
		false,
		Image.FORMAT_RGBA8
	)
	sample.fill(Color.DARK_BLUE)
	if not _check(
		sample.save_png(folder.path_join("original.png")) == OK,
		"Could not save original PNG."
	):
		return false
	var results: Array[Dictionary] = []
	for index: int in 24:
		results.append({ "image": "original.png", "index": index })
		var metadata: FileAccess = FileAccess.open(
			folder.path_join("case_%03d.json" % index),
			FileAccess.WRITE
		)
		var _saved: bool = metadata.store_string(
			JSON.stringify(
				{
					"case": {
						"width": 320,
						"height": 180,
						"locale": "en",
						"scale": 100 + index,
					},
				}
			)
		)
		metadata.close()
	var report: FileAccess = FileAccess.open(
		folder.path_join("report.json"),
		FileAccess.WRITE
	)
	var _written: bool = report.store_string(JSON.stringify({ "message": "", "results": results }))
	report.close()
	review.set("_folder", folder)
	var _processed: Variant = review.call("_process", 0.0)
	window.size = window.min_size
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	var scroll: ScrollContainer = review.find_child(
		"ReviewScroll",
		true,
		false
	) as ScrollContainer
	var gallery: Control = review.find_child(
		"ReviewResults",
		true,
		false
	) as Control
	var buttons: Array[Node] = gallery.find_children(
		"*",
		"TextureButton",
		true,
		false
	)
	if not _check(
		buttons.size() == 24 and scroll.get_v_scroll_bar().max_value > scroll.get_v_scroll_bar().page,
		"Twenty-four results must create a scrollable gallery."
	):
		return false
	scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
	await plugin.get_tree().process_frame
	var last: TextureButton = buttons.back()
	if not _check(
		scroll.get_global_rect().intersects(last.get_global_rect()) and scroll.scroll_vertical > 0,
		"The last thumbnail cannot be reached."
	):
		return false
	var offset: int = scroll.scroll_vertical
	if not await _capture(window, "scene_review_results.png"):
		return false
	last.pressed.emit()
	var viewer: AcceptDialog = review.find_child(
		"ReviewOriginal",
		true,
		false
	) as AcceptDialog
	if not _check(
		viewer != null and viewer.visible,
		"A thumbnail did not open its original image."
	):
		return false
	var picture: TextureRect = viewer.find_child(
		"OriginalPixels",
		true,
		false
	) as TextureRect
	var actual: CheckButton = viewer.find_child(
		"OriginalSize",
		true,
		false
	) as CheckButton
	if not _check(
		picture.texture.get_size() == Vector2(320, 180) and picture.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_CENTERED,
		"Fit preview must read the 320 x 180 original PNG, got %s." % picture.texture.get_size()
	):
		return false
	actual.button_pressed = true
	if not _check(
		picture.stretch_mode == TextureRect.STRETCH_KEEP_CENTERED and picture.custom_minimum_size == Vector2(320, 180),
		"One-to-one mode must preserve the original pixels, got %s." % picture.custom_minimum_size
	):
		return false
	viewer.hide()
	await plugin.get_tree().process_frame
	if not _check(
		scroll.scroll_vertical == offset,
		"Closing the original lost the gallery scroll position."
	):
		return false
	last.pressed.emit()
	var previous_image: AcceptDialog = review.find_child(
		"ReviewOriginal",
		true,
		false
	) as AcceptDialog
	var cases: Array[Dictionary] = [
		{ "width": 320, "height": 180 },
	]
	var _prompt: Variant = review.call(
		"_confirm_save",
		scene_path,
		cases,
		false
	)
	var old_prompt: ConfirmationDialog = review.get("_save_confirmation")
	var _redirect: Variant = native.call(
		"activate_entry",
		"filesystem",
		action,
		PackedStringArray([edited.scene_file_path])
	)
	old_prompt.confirmed.emit()
	if not _check(
		not old_prompt.visible
		and not previous_image.visible
		and picker.edited_resource.resource_path == edited.scene_file_path
		and gallery.get_child_count() == 0
		and str(review.get("_folder")).is_empty()
		and GFVariantData.to_int(review.get("_pid")) <= 0,
		"A new scene retained old results or authorized an old save confirmation."
	):
		return false
	window.hide()
	_report["workspace_scene_entries_and_original_gallery"] = true
	return true


func _find_page(workspace: Control, path: String) -> Control:
	var tool_window: Window = _tools.get_tool_window(path)
	if tool_window != null:
		workspace = _workspace(tool_window)
	for node: Node in workspace.find_children(
		"*",
		"Control",
		true,
		false
	):
		var script: Script = node.get_script()
		if (
			script != null
			and script.resource_path == path
			and node is Control
		):
			return node
	return null


func _find_task(
	tasks: Array[Dictionary],
	path: String,
	action: String = ""
) -> Dictionary:
	for task: Dictionary in tasks:
		if task.get("page_path") == path and str(task.get("action_id", "")) == action:
			return task
	return {}


func _press_task(home: Control, task: Dictionary) -> bool:
	var title: String = str(task.get("title", ""))
	for node: Node in home.find_children(
		"*",
		"Button",
		true,
		false
	):
		if node is Button:
			var button: Button = node
			if button.text.ends_with(" · " + title):
				button.pressed.emit()
				return true
	return false


func _select_path(grid: ItemList, path: String) -> bool:
	grid.deselect_all()
	for index: int in range(grid.item_count):
		if grid.get_item_metadata(index) == path:
			grid.select(index)
			grid.multi_selected.emit(index, true)
			return true
	return false


func _action_index(popup: PopupMenu, action: String = _ACTION) -> int:
	for index: int in range(popup.item_count):
		if popup.get_item_metadata(index) == action:
			return index
	return -1


func _verify_binary_script_bindings() -> bool:
	for sample: String in [
		"control",
		"null_first",
		"null_last",
	]:
		var path: String = "res://binary_script_%s.res" % sample
		var expected: bool = sample != "null_last"
		var native: Resource = ResourceLoader.load(
			path,
			"",
			ResourceLoader.CACHE_MODE_IGNORE_DEEP
		)
		if not _check(
			native != null and (native is GFInputContext) == expected,
			"Unexpected native root type in " + path
		):
			return false
		var classification: _RESOURCE_IDENTITY.MatchResult = _RESOURCE_IDENTITY.classify(
			path,
			"Resource",
			["GFInputContext"]
		)
		if not _check(
			classification == (_RESOURCE_IDENTITY.MatchResult.MATCH if expected else _RESOURCE_IDENTITY.MatchResult.MISMATCH),
			"Passive root type disagrees with Godot in " + path
		):
			return false
		var dock: GFInputMappingDock = GFInputMappingDock.new()
		var error: Error = dock.load_context_path(path)
		dock.free()
		if not _check(
			error == (OK if expected else ERR_INVALID_DATA),
			"Input panel disagrees with Godot in " + path
		):
			return false
		for location: String in ["filesystem", "asset_browser"]:
			var actions: Array[Dictionary] = _tools.get_entry_points().entries_at(
				location,
				PackedStringArray([path])
			)
			var count: int = 0
			for action: Dictionary in actions:
				if action["action_id"] == "gf.standard.input.editor:input.action.open_input":
					count += 1
			if not _check(
				count == int(expected),
				location + " returned the wrong number of input actions for " + path
			):
				return false
	_report["workspace_binary_script_bindings"] = true
	return true


func _verify_local_input_menus(
	plugin: EditorPlugin,
	page: Control,
	grid: ItemList,
	menu: MenuButton
) -> bool:
	var search: LineEdit = page.find_child(
		"AssetSearch",
		true,
		false
	) as LineEdit
	var filesystem: EditorFileSystem = EditorInterface.get_resource_filesystem()
	var input_page: String = "res://addons/gf/standard/input/editor/gf_input_mapping_dock.gd"
	var title: String = GFEditorText.text("editor.tool_map.open_input")
	var old_search: String = search.text
	search.text = "input_sample"
	search.text_changed.emit(search.text)
	for attempt: int in range(2):
		if attempt == 1:
			var witness: String = "res://input_rescan_witness.tres"
			var file: FileAccess = FileAccess.open(witness, FileAccess.WRITE)
			if not _check(
				file != null and file.store_string('[gd_resource type="Gradient" format=3]\n[resource]\n'),
				"Cannot write the rescan witness."
			):
				return false
			file.close()
			filesystem.scan()
			var deadline: int = Time.get_ticks_msec() + 10000
			while Time.get_ticks_msec() < deadline:
				if not filesystem.is_scanning() and filesystem.get_file_type(witness) == "Gradient":
					break
				await plugin.get_tree().process_frame
			if not _check(
				filesystem.get_file_type(witness) == "Gradient" and not filesystem.is_scanning(),
				"Resource menus were not checked against a completed filesystem rescan."
			):
				return false
		for form: String in [
			"single",
			"continued",
			"crlf",
			"semicolon",
			"tool_inline",
			"statement_tail",
			"plain_resource",
			"path_quoted",
			"path_raw",
			"path_raw_backslash",
			"path_raw_preload",
			"path_escaped",
		]:
			for extension: String in ["tres", "res"]:
				var sample_path: String = (
					"res://input_sample_%s.%s"
					% [form, extension]
				)
				var found: bool = false
				for action: Dictionary in _context().get_resource_actions(PackedStringArray([sample_path])):
					if action["action_id"] == "gf.standard.input.editor:input.action.open_input":
						found = true
						if not _check(
							GFVariantData.get_option_bool(action, "available") == (form != "plain_resource"),
							"Input action disagrees with Godot's type for " + sample_path
						):
							return false
						break
				if not _check(
					found,
					"Input action missing for " + sample_path
				):
					return false
		var sample_format: String = "tres" if attempt == 0 else "res"
		var input_path: String = "res://input_sample_context." + sample_format
		var plain_path: String = "res://input_sample_plain." + sample_format
		var matching_paths: Array[String] = [
			input_path,
			"res://input_sample_continued." + sample_format,
			"res://input_sample_path_quoted." + sample_format,
			"res://input_sample_path_raw." + sample_format,
			"res://input_sample_path_raw_backslash." + sample_format,
			"res://input_sample_path_raw_preload." + sample_format,
			"res://input_sample_path_escaped." + sample_format,
		]
		var indirect_path: String = "res://input_sample_indirect_context." + sample_format
		var indirect_plain: String = "res://input_sample_indirect_plain." + sample_format
		for location: String in ["filesystem", "asset_browser"]:
			if not await _wait_fresh(plugin, page):
				return false
			for path: String in [
				plain_path,
				indirect_path,
				indirect_plain,
			] + matching_paths:
				var expected: bool = path in matching_paths
				var popup: PopupMenu
				var index: int = -1
				if location == "filesystem":
					popup = await _filesystem_popup(plugin, path)
					if not _check(
						popup != null,
						"Godot did not open the FileSystem context menu for " + path
					):
						return false
					for item: int in range(popup.item_count):
						if popup.get_item_text(item) == title:
							index = item
							break
				else:
					if not _check(
						_select_path(grid, path),
						"The Asset Browser grid omitted " + path
					):
						return false
					menu.show_popup()
					popup = menu.get_popup()
					index = _action_index(popup, "gf.standard.input.editor:input.action.open_input")
					if not _check(
						index >= 0,
						"The Asset Browser omitted its input action for " + path
					):
						return false
				var correct_state: bool = index >= 0 and not popup.is_item_disabled(index)
				if not expected:
					correct_state = index < 0 if location == "filesystem" else popup.is_item_disabled(index)
				if not _check(
					correct_state,
					"%s gave the wrong input action for %s (index %d)."
					% [
						location,
						path,
						index,
					]
				):
					return false
				if expected:
					var item_id: int = popup.get_item_id(index)
					popup.id_pressed.emit(item_id)
				popup.hide()
				if not expected:
					continue
				var window: Window = _tools.get_tool_window(input_page)
				if not _check(
					window != null and window.visible,
					location + " did not open the input panel."
				):
					return false
				var active_page: Control = _find_page(
					_workspace(window),
					input_page
				)
				if not active_page is GFInputMappingDock:
					return _check(
						false,
						location + " did not open the input mapping dock."
					)
				var panel: GFInputMappingDock = active_page
				var report: Dictionary = panel.get_last_report()
				var contexts: Array = GFVariantData.get_option_array(report, "contexts")
				if not _check(
					contexts.size() == 1,
					location + " did not inspect a single input resource."
				):
					return false
				var loaded: Dictionary = GFVariantData.as_dictionary(contexts[0])
				if not _check(
					GFVariantData.get_option_string(loaded, "resource_path") == path,
					location + " did not open the selected file " + path
				):
					return false
				if not _check(
					GFVariantData.get_option_string_name(report, "context_id") == StringName(path.get_file().get_basename()),
					location + " did not hand " + path + " to the input panel."
				):
					return false
				if location == "asset_browser" and path == input_path:
					if not _check(
						panel.load_context_path(indirect_path) == OK,
						"Explicit loading did not accept " + indirect_path
					):
						return false
					if not _check(
						panel.load_context_path(indirect_plain) == ERR_INVALID_DATA,
						"Explicit loading accepted a resource of the wrong type: " + indirect_plain
					):
						return false
					if not _check(
						GFVariantData.get_option_string_name(
							panel.get_last_report(),
							"context_id"
						) == &"input_sample_indirect_context",
						"The input panel lost its last valid context."
					):
						return false
				panel.set_input_context(null)
				window.hide()
	search.text = old_search
	search.text_changed.emit(search.text)
	_report["workspace_local_input_context_menus_after_rescan"] = true
	return await _wait_fresh(plugin, page)


func _filesystem_popup(plugin: EditorPlugin, path: String) -> PopupMenu:
	var dock: FileSystemDock = EditorInterface.get_file_system_dock()
	dock.navigate_to_path(path)
	await plugin.get_tree().process_frame
	for node: Node in dock.find_children(
		"*",
		"Tree",
		true,
		false
	):
		var tree: Tree = node as Tree
		var selected: TreeItem = tree.get_selected()
		if (
			tree.is_visible_in_tree()
			and selected != null
			and selected.get_metadata(0) == path
		):
			tree.item_mouse_selected.emit(Vector2.ONE, MOUSE_BUTTON_RIGHT)
			break
	for node: Node in dock.find_children(
		"*",
		"ItemList",
		true,
		false
	):
		var files: ItemList = node as ItemList
		for selected: int in files.get_selected_items():
			if files.is_visible_in_tree() and files.get_item_metadata(selected) == path:
				files.item_clicked.emit(
					selected,
					Vector2.ONE,
					MOUSE_BUTTON_RIGHT
				)
				break
	for node: Node in dock.get_children():
		if node is PopupMenu and (node as PopupMenu).visible:
			return node as PopupMenu
	return null


func _verify_query_lifecycle(
	plugin: EditorPlugin,
	window: Window,
	workspace: Control,
	page: Control,
	grid: ItemList,
	menu: MenuButton,
	scene_path: String
) -> bool:
	var search_node: Node = page.find_child(
		"AssetSearch",
		true,
		false
	)
	if not _check(
		search_node is LineEdit and _select_path(grid, scene_path),
		"Query lifecycle requires a real search field and old scene selection."
	):
		return false
	var search: LineEdit = search_node
	menu.show_popup()
	var popup: PopupMenu = menu.get_popup()
	var action_index: int = _action_index(popup)
	if not _check(
		action_index >= 0,
		"Query lifecycle requires an old open action menu."
	):
		return false
	var old_action_id: int = popup.get_item_id(action_index)
	search.text = "unmatchablequartz"
	search.text_changed.emit(search.text)
	var pending: Dictionary = GFVariantData.as_dictionary(page.call("get_snapshot"))
	popup.id_pressed.emit(old_action_id)
	var _old_open: Variant = page.call("_open_selected")
	var drag: Variant = grid.call("_get_drag_data", Vector2.ZERO)
	if not _check(
		GFVariantData.get_option_bool(pending, "query_pending")
		and not popup.visible
		and menu.disabled
		and GFVariantData.get_option_packed_string_array(pending, "selected_paths").is_empty()
		and drag == null
		and _find_page(workspace, _PLACEMENT) == null,
		"Pending input permitted a retired menu/button/drag resource action."
	):
		return false
	window.hide()
	await plugin.get_tree().process_frame
	await plugin.get_tree().process_frame
	var hidden: Dictionary = GFVariantData.as_dictionary(page.call("get_snapshot"))
	if not _check(
		not window.visible
		and not GFVariantData.get_option_bool(hidden, "query_pending")
		and not GFVariantData.get_option_bool(hidden, "page_ready")
		and GFVariantData.get_option_bool(hidden, "stale"),
		"Hiding the actual Workspace Window did not cancel its resource query."
	):
		return false
	var _opened: Control = _tools.open_workspace_page(_ASSETS)
	if not await _wait_fresh(plugin, page):
		return false
	if not _check(
		grid.item_count == 0
		and menu.disabled
		and (
			GFVariantData.get_option_packed_string_array(
				GFVariantData.as_dictionary(page.call("get_snapshot")),
				"selected_paths"
			).is_empty()
		),
		"A no-match query restored old results or resource actions."
	):
		return false
	search.text = "outdated"
	search.text_changed.emit(search.text)
	search.text = ""
	search.text_changed.emit(search.text)
	if not await _wait_fresh(plugin, page):
		return false
	if not _check(
		_select_path(grid, scene_path) and not menu.disabled,
		"Replacing pending input did not restore the latest complete page."
	):
		return false
	if not await _verify_worker_generation_retirement(
		plugin,
		page,
		search
	):
		return false
	_report["workspace_query_cancellation_and_window_hide"] = true
	return true


func _verify_worker_generation_retirement(
	plugin: EditorPlugin,
	page: Control,
	search: LineEdit
) -> bool:
	var model_value: Variant = page.get("_model")
	if not _check(
		model_value is GFAssetBrowserModel,
		"Worker regression requires the real asset page model."
	):
		return false
	var model: GFAssetBrowserModel = model_value
	var catalog: GFAssetCatalog = GFAssetCatalog.new()
	for index: int in range(2048):
		catalog.entries.append(
			GFAssetCatalogEntry.new().configure(
				StringName("worker_%04d" % index),
				"",
				{
					"title": "Hero %02d"
					% [index % 7],
				}
			)
		)
	var replacement: Dictionary = model.replace_catalog(catalog)
	if not _check(
		GFVariantData.get_option_bool(replacement, "ok"),
		"Worker regression catalog was rejected."
	):
		return false
	search.text = "hero"
	search.text_changed.emit(search.text)
	var deadline: int = Time.get_ticks_msec() + 15000
	var snapshot: Dictionary = {}
	while Time.get_ticks_msec() < deadline:
		snapshot = GFVariantData.as_dictionary(page.call("get_snapshot"))
		if (
			(
				GFVariantData.get_option_string(
					GFVariantData.get_option_dictionary(snapshot, "query_progress"),
					"worker_phase"
				)
			)
			== "score"
		):
			break
		await plugin.get_tree().process_frame
	if not _check(
		GFVariantData.get_option_int(snapshot, "worker_count") == 1,
		"Worker regression did not enter active scoring."
	):
		return false
	var _changed: Dictionary = model.set_query("revoked_generation")
	var _processed: Variant = page.call("_process", 0.016)
	snapshot = GFVariantData.as_dictionary(page.call("get_snapshot"))
	if not _check(
		not GFVariantData.get_option_bool(snapshot, "query_pending") and GFVariantData.get_option_int(snapshot, "worker_count") == 1,
		"Model generation revocation lost the owned worker before retirement."
	):
		return false
	while (
		GFVariantData.get_option_int(
			GFVariantData.as_dictionary(page.call("get_snapshot")),
			"worker_count"
		) != 0
		and Time.get_ticks_msec() < deadline
	):
		await plugin.get_tree().process_frame
	if not _check(
		GFVariantData.get_option_int(
			GFVariantData.as_dictionary(page.call("get_snapshot")),
			"worker_count"
		) == 0,
		"Retired worker was not joined by the native page."
	):
		return false
	search.text = ""
	search.text_changed.emit(search.text)
	var _refreshed: Variant = page.call("_refresh")
	_report["workspace_worker_generation_retired"] = true
	return await _wait_fresh(plugin, page)


func _wait_fresh(plugin: EditorPlugin, page: Control) -> bool:
	var deadline: int = Time.get_ticks_msec() + 10000
	while Time.get_ticks_msec() < deadline:
		var value: Variant = page.call("get_snapshot")
		if value is Dictionary:
			var snapshot: Dictionary = value
			if (
				snapshot.get("stale") == false
				and snapshot.get("query_pending") == false
				and snapshot.get("page_ready") == true
			):
				return true
		await plugin.get_tree().process_frame
	return _check(false, "Workspace asset index did not become fresh within its deadline.")


func _capture(window: Window, filename: String) -> bool:
	var directory: String = OS.get_environment("GF_SCENE_PLACEMENT_SMOKE_IMAGE_DIR")
	if directory.is_empty():
		return true
	await window.get_tree().process_frame
	await window.get_tree().process_frame
	var frame: Image = window.get_texture().get_image()
	if not _check(
		frame != null and not frame.is_empty(),
		"The actual Workspace Window did not render an image."
	):
		return false
	var path: String = directory.path_join(filename)
	if not _check(
		frame.save_png(path) == OK,
		"Cannot save the actual Workspace image."
	):
		return false
	_report[filename.get_basename() + "_image"] = path
	return true


func _check(condition: bool, message: String) -> bool:
	_report["assertions"] = GFVariantData.get_option_int(_report, "assertions") + 1
	if not condition:
		_report["ok"] = false
		_report["message"] = message
	return condition
