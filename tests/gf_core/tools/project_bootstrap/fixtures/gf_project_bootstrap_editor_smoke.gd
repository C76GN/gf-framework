@tool

# 在一次性工程中实际操作工作区页面。外部空目录与宿主使用不同的项目设置。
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
	var output: String = OS.get_environment("GF_CREATOR_OUTPUT").replace("\\", "/")
	if output.is_empty() or not DirAccess.dir_exists_absolute(output):
		get_tree().quit(2)
		return
	await get_tree().process_frame
	while EditorInterface.get_resource_filesystem().is_scanning():
		await get_tree().process_frame
	var dock: _DOCK = _DOCK.new()
	dock.set_editor_context(GFEditorToolContext.from_plugin(self))
	EditorInterface.get_base_control().add_child(dock)
	_check(
		_succeeded(dock.run_workspace_task("new_project")),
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
	directory.text = output
	dock.set_editor_context(null)
	create.pressed.emit()
	_check(
		DirAccess.get_files_at(output).is_empty(),
		"retired page"
	)
	_check_incomplete_install(output)
	dock.set_editor_context(GFEditorToolContext.from_plugin(self))
	create.pressed.emit()
	_check(create.disabled, "start publish")
	dock.queue_free()
	await get_tree().process_frame
	_check(
		not is_instance_valid(dock),
		"page released while publishing"
	)
	_check(
		not FileAccess.file_exists(output.path_join("project.godot")),
		"page cleanup waited for publication"
	)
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
		FileAccess.file_exists(output.path_join("project.godot")) and label.text.contains("project.godot"),
		label.text
	)
	_check(
		not _succeeded(_GENERATOR.create("project", output)),
		"repeat project"
	)
	_check(
		not _succeeded(
			_GENERATOR.create(
				"project",
				ProjectSettings.globalize_path("res://")
			)
		),
		"host"
	)
	_check(
		not _succeeded(
			_GENERATOR.create(
				"project",
				output + "-hidden"
			)
		),
		"hidden file"
	)
	_check(
		not _succeeded(
			_GENERATOR.create(
				"project",
				output + "-nested"
			)
		),
		"existing project"
	)
	_check(
		not _succeeded(
			_GENERATOR.create(
				"project",
				ProjectSettings.globalize_path("res://empty")
			)
		),
		"nested project"
	)
	dock.free()
	_check_existing()
	_check_nested_host()
	_check_rollback(output + "-race")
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


func _check_incomplete_install(output: String) -> void:
	var source: String = "res://addons/gf/kernel/core/gf.gd"
	var held: String = source + ".held"
	_check(
		DirAccess.rename_absolute(source, held) == OK,
		"hold kernel input"
	)
	var report: Dictionary = _GENERATOR.create("project", output)
	_check(
		DirAccess.rename_absolute(held, source) == OK,
		"restore kernel input"
	)
	_check(
		str(report["status"]) == "missing_source" and str(report["path"]) == source,
		"missing startup input"
	)
	var template: String = "res://addons/gf/tools/project_bootstrap/templates/project.godot.txt"
	var original: String = FileAccess.get_file_as_string(template)
	for feature: String in [
		"windows",
		"linux",
		"custom_target",
	]:
		var override_key: String = "run/main_scene.%s=\"res://app/missing.tscn\"" % feature
		_write(
			template,
			original.replace(
				"[application]",
				"[application]\n" + override_key
			)
		)
		report = _GENERATOR.create("project", output)
		_write(template, original)
		_check(
			str(report["status"]) == "missing_source" and str(report["path"]) == "project.godot",
			"unsupported startup override " + feature
		)
	var directory: DirAccess = DirAccess.open(output)
	directory.include_hidden = true
	_check(
		directory.get_files().is_empty() and directory.get_directories().is_empty(),
		"incomplete installation wrote files"
	)


func _check_nested_host() -> void:
	var nested: String = "res://examples/other_project"
	var module: String = nested.path_join("modules/game")
	_check(
		DirAccess.make_dir_recursive_absolute(module) == OK,
		"nested module fixture"
	)
	_write(
		nested.path_join("project.godot"),
		"config_version=5\n"
	)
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
			"score"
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


func _check_existing() -> void:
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
					parent,
					invalid
				)
			),
			invalid
		)
	_check(
		not DirAccess.dir_exists_absolute(parent),
		"invalid module left files"
	)
	_check(
		_succeeded(
			_GENERATOR.create(
				"module",
				parent,
				"game"
			)
		),
		"create module"
	)
	_write(
		module.path_join("entry.gd"),
		"extends RefCounted\n# handwritten\n"
	)
	_check(
		not _succeeded(
			_GENERATOR.create(
				"module",
				parent,
				"game"
			)
		),
		"duplicate module"
	)
	for kind: String in [
		"model",
		"system",
		"command",
	]:
		_check(
			_succeeded(
				_GENERATOR.create(
					kind,
					module,
					"score"
				)
			),
			kind
		)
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
		not _succeeded(
			_GENERATOR.create(
				"module",
				"res://ignored",
				"game"
			)
		),
		"ignored"
	)
	_check(
		not _succeeded(
			_GENERATOR.create(
				"module",
				"res://occupied/nested",
				"game"
			)
		),
		"parent conflict"
	)
	_check(
		FileAccess.get_sha256(settings) == hash_before,
		"changed host settings"
	)
	_check(
		FileAccess.get_file_as_string(module.path_join("entry.gd")).contains("handwritten"),
		"entry overwritten"
	)


func _check_rollback(directory: String) -> void:
	var files: Dictionary = { "nested/one.gd": "first".to_utf8_buffer(), "nested/two.gd": "second".to_utf8_buffer(), }
	var race: Callable = func(path: String) -> void:
		if path.ends_with("two.gd"):
			_write(path, "foreign")
	var result: Dictionary = _PUBLISHER.publish(
		directory,
		files,
		"",
		race
	)
	_check(
		not _succeeded(result),
		"late conflict"
	)
	_check(
		not FileAccess.file_exists(directory.path_join("nested/one.gd")),
		"first link not rolled back"
	)
	_check(
		FileAccess.get_file_as_string(directory.path_join("nested/two.gd")) == "foreign",
		"competing writer"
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
