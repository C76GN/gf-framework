@tool

# 在一次性工程中实际操作工作区页面。保留宿主的启动配置和手写文件。
extends EditorPlugin


# --- 常量 ---

const _GENERATOR = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_generator.gd")
const _DOCK = preload("res://addons/gf/tools/project_bootstrap/editor/gf_project_bootstrap_dock.gd")
const _PUBLISHER = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_publisher.gd")


# --- 私有变量 ---

var _failed: bool = false


# --- Godot 回调方法 ---

func _enter_tree() -> void:
	_run.call_deferred()


# --- 私有/辅助方法 ---

func _run() -> void:
	await get_tree().process_frame
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame
	var dock: _DOCK = _DOCK.new()
	dock.set_editor_context(GFEditorToolContext.from_plugin(self))
	EditorInterface.get_base_control().add_child(dock)
	_check(
		_succeeded(dock.run_workspace_task("create_module")),
		"open task"
	)
	var directory: LineEdit = dock.find_child(
		"OutputDirectory",
		true,
		false
	)
	var create: Button = dock.find_child(
		"CreateFiles",
		true,
		false
	)
	var name_field: LineEdit = dock.find_child(
		"LocalName",
		true,
		false
	)
	_check(
		dock.find_child(
			"StartupTemplate",
			true,
			false
		) == null,
		"project template picker is still enabled"
	)
	_check(
		not _succeeded(dock.run_workspace_task("new_project")),
		"retired project action"
	)
	_check(
		directory.text.is_empty() and not name_field.visible,
		"entry requires an explicit directory and no name"
	)
	var selected: String = "res://custom/inventory"
	_check(
		DirAccess.make_dir_recursive_absolute(selected) == OK,
		"create the selected folder"
	)
	var chooser: EditorFileDialog = dock.find_children(
		"*",
		"EditorFileDialog",
		true,
		false
	)[0] as EditorFileDialog
	chooser.dir_selected.emit(selected)
	_check(
		directory.text == selected,
		"use the exact selection"
	)
	dock.set_editor_context(null)
	create.pressed.emit()
	_check(
		not FileAccess.file_exists(selected.path_join("entry.gd")),
		"retired page"
	)
	dock.set_editor_context(GFEditorToolContext.from_plugin(self))
	create.pressed.emit()
	_check(create.disabled, "module job did not start")
	dock.free()
	dock = _DOCK.new()
	dock.set_editor_context(GFEditorToolContext.from_plugin(self))
	EditorInterface.get_base_control().add_child(dock)
	create = dock.find_child(
		"CreateFiles",
		true,
		false
	)
	_check(create.disabled, "reopened page must follow the existing job")
	while create.disabled:
		await get_tree().process_frame
	var label: Label = dock.find_child(
		"CreationResult",
		true,
		false
	)
	_check(
		_created_at(label, "res://custom/inventory/entry.gd"),
		label.text
	)
	_check(
		DirAccess.get_directories_at(selected).is_empty(),
		"entry created extra folders"
	)
	await _check_existing(dock)
	_check_nested_host()
	_check_replacement(OS.get_environment("GF_CREATOR_RACE"))
	dock.free()
	for frame: int in 5:
		await get_tree().process_frame
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame
	if not _failed:
		print("GF_PROJECT_BOOTSTRAP_EDITOR_SMOKE_OK")
	get_tree().call_deferred(
		&"quit",
		1 if _failed else 0
	)


func _created_at(label: Label, target: String) -> bool:
	var absolute: String = ProjectSettings.globalize_path(target).replace("\\", "/")
	return FileAccess.file_exists(target) and label.text == GFEditorText.text("project_bootstrap.ok") + "\n" + absolute


func _check_nested_host() -> void:
	var nested: String = "res://examples/other_project"
	var module: String = nested.path_join("modules/game")
	_check(
		DirAccess.make_dir_recursive_absolute(module) == OK,
		"nested module fixture"
	)
	var marker: String = nested.path_join("project.godot")
	_write(marker, "config_version=5\n")
	for kind: String in [
		"module",
		"model",
		"system",
		"command",
	]:
		var parent: String = nested.path_join("extra/modules") if kind == "module" else module
		var result: Dictionary = _GENERATOR.create(
			kind,
			parent,
			"" if kind == "module" else "score"
		)
		_check(
			str(result["status"]) == "conflict" and str(result["path"]).ends_with("other_project/project.godot"),
			"nested project " + kind
		)
	_check(
		not DirAccess.dir_exists_absolute(nested.path_join("extra")),
		"nested module parent created"
	)
	_check(
		DirAccess.get_directories_at(module).is_empty() and DirAccess.get_files_at(module).is_empty(),
		"nested role created"
	)
	# 下一轮会重新导入同一宿主，仅清理本用例创建且未被修改的嵌套工程标记。
	if FileAccess.get_file_as_string(marker) == "config_version=5\n":
		_check(
			DirAccess.remove_absolute(marker) == OK,
			"remove nested fixture marker"
		)
	else:
		_check(false, "nested project settings changed")


func _check_existing(dock: _DOCK) -> void:
	var settings: String = "res://project.godot"
	var config: String = FileAccess.get_file_as_string(settings)
	_write(
		settings,
		config + "\n[custom]\nkeep_me=true\n"
	)
	var hash_before: String = FileAccess.get_sha256(settings)
	var parent: String = "res://modules"
	var module: String = parent.path_join("game")
	for invalid: String in [
		"nul",
		"NUL",
		"NuL",
		"con",
		"lpt1",
		"../x",
		"a/b",
	]:
		_check(
			not _succeeded(
				_GENERATOR.create(
					"module",
					parent.path_join(invalid)
				)
			),
			invalid
		)
	_check(
		not DirAccess.dir_exists_absolute(parent),
		"invalid module left files"
	)
	var kinds: OptionButton = dock.find_child(
		"CreationKind",
		true,
		false
	)
	var button: Button = dock.find_child(
		"CreateFiles",
		true,
		false
	)
	var field: LineEdit = dock.find_child(
		"OutputDirectory",
		true,
		false
	)
	var identifier: LineEdit = dock.find_child(
		"LocalName",
		true,
		false
	)
	var example: TextEdit = dock.find_child(
		"IntegrationExample",
		true,
		false
	)
	var result_label: Label = dock.find_child(
		"CreationResult",
		true,
		false
	)
	field.text = "res://custom/inventory"
	kinds.select(1)
	kinds.item_selected.emit(1)
	_check(
		field.text.is_empty(),
		"entry selection carried over to role"
	)
	identifier.text = "score"
	button.pressed.emit()
	_check(
		not button.disabled and DirAccess.get_directories_at("res://custom/inventory").is_empty(),
		"missing selection should not start a job"
	)
	field.text = "res://custom/inventory"
	kinds.select(0)
	kinds.item_selected.emit(0)
	_check(
		field.text.is_empty(),
		"role selection carried over to entry"
	)
	field.text = "res://custom"
	kinds.select(4)
	kinds.item_selected.emit(4)
	_check(
		field.text.is_empty(),
		"integration kept an output location"
	)
	_check(
		example.visible and not example.editable,
		"read-only integration"
	)
	_check(
		example.text.contains("await Gf.init()"),
		"missing example"
	)
	_check(
		not button.visible and not field.is_visible_in_tree(),
		"guidance showed creation controls"
	)
	identifier.text = "game"
	field.text = parent
	button.pressed.emit()
	_check(
		not button.disabled and not DirAccess.dir_exists_absolute(parent),
		"guidance started a job"
	)
	_check(
		DirAccess.make_dir_recursive_absolute(module) == OK,
		"project prepares module"
	)
	_check(
		not _succeeded(
			_GENERATOR.create(
				"module",
				parent,
				"game"
			)
		),
		"accepted retired form"
	)
	_check(
		not FileAccess.file_exists(parent.path_join("entry.gd")),
		"old call wrote into parent"
	)
	var roles: PackedStringArray = [
		"module",
		"model",
		"system",
		"command",
	]
	for index: int in roles.size():
		kinds.select(index)
		kinds.item_selected.emit(index)
		if index < 2:
			_check(
				field.text.is_empty(),
				"directory implied by mode " + roles[index]
			)
			field.text = module
		else:
			_check(
				field.text == module,
				"role switch lost the selected module"
			)
		_check(
			identifier.visible == (index != 0),
			"unexpected name field"
		)
		identifier.text = "stale" if index == 0 else "score"
		button.pressed.emit()
		_check(
			button.disabled,
			"creation blocked the main thread " + roles[index]
		)
		while button.disabled:
			await get_tree().process_frame
		var relative: String = "entry.gd"
		if index != 0:
			relative = (
				"%ss/score_%s.gd"
				% [roles[index], roles[index]]
			)
		_check(
			_created_at(
				result_label,
				module.path_join(relative)
			),
			"wrong file or result path " + result_label.text
		)
		_check(
			DirAccess.get_directories_at(module).size() == index,
			"unexpected role folders"
		)
		await get_tree().process_frame
		while EditorInterface.get_resource_filesystem().is_scanning():
			await get_tree().process_frame
	_write(
		module.path_join("entry.gd"),
		"extends RefCounted\n# handwritten\n"
	)
	_check(
		not _succeeded(_GENERATOR.create("module", module)),
		"duplicate module"
	)
	for kind: String in [
		"model",
		"system",
		"command",
	]:
		_check(
			not _succeeded(
				_GENERATOR.create(
					kind,
					module,
					"score"
				)
			),
			"repeat " + kind
		)
	_check(
		not _succeeded(
			_GENERATOR.create(
				"model",
				"res://missing",
				"score"
			)
		),
		"missing module"
	)
	_check(
		not _succeeded(_GENERATOR.create("module", "res://ignored")),
		"ignored"
	)
	_check(
		not _succeeded(_GENERATOR.create("module", "res://occupied/nested")),
		"parent conflict"
	)
	var legacy: String = "res://custom/legacy"
	_check(
		DirAccess.make_dir_absolute(legacy) == OK,
		"existing project folder"
	)
	_check(
		_succeeded(
			_GENERATOR.create(
				"model",
				legacy,
				"coins"
			)
		),
		"role without entry"
	)
	_check(
		not FileAccess.file_exists(legacy.path_join("entry.gd")),
		"legacy module was forced to have an entry"
	)
	_check(
		FileAccess.get_sha256(settings) == hash_before,
		"changed host settings"
	)
	_check(
		FileAccess.get_file_as_string(module.path_join("entry.gd")).contains("handwritten"),
		"entry overwritten"
	)


func _check_replacement(directory: String) -> void:
	var parent: DirAccess = DirAccess.open(directory)
	_check(
		parent.make_dir("inventory") == OK,
		"prepare module"
	)
	var original: String = directory.path_join("inventory")
	var marker: String = original.path_join("foreign.txt")
	var replace: Callable = func(phase: String, _path: String) -> void:
		if phase == "staged":
			_check(
				parent.rename("inventory", "bag") == OK,
				"move module"
			)
			_check(
				parent.make_dir("inventory") == OK,
				"replace module"
			)
			_write(marker, "other writer")
	var result: Dictionary = _PUBLISHER.publish(
		directory,
		"inventory",
		"entry.gd",
		"extends RefCounted".to_utf8_buffer(),
		replace
	)
	_check(
		str(result["status"]) == "module_required" and str(result["path"]) == original,
		"replacement reported as created"
	)
	_check(
		not parent.file_exists("bag/entry.gd") and not parent.file_exists("inventory/entry.gd"),
		"unexpected entry"
	)
	_check(
		DirAccess.get_directories_at(original).is_empty(),
		"wrote into a replacement"
	)
	_check(
		FileAccess.get_file_as_string(marker) == "other writer",
		"lost project data"
	)


func _write(path: String, text: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	_check(
		file.store_string(text),
		"write fixture"
	)
	file.close()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		push_error("GF_PROJECT_BOOTSTRAP_EDITOR_SMOKE_FAILED " + message)


func _succeeded(report: Dictionary) -> bool:
	return report["ok"]
