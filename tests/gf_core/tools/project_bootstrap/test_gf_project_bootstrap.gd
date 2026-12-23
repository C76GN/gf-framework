# 入口和角色共用同一条单文件发布路径。真实页面行为另由编辑器冒烟验收。
extends GutTest


# --- 常量 ---

const _GENERATOR = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_generator.gd")
const _TEMPLATES = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_templates.gd")
const _PUBLISHER = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_publisher.gd")


# --- 公共方法 ---

func test_templates_only_return_the_requested_script() -> void:
	for kind: String in [
		"module",
		"model",
		"system",
		"command",
	]:
		var source: String = _TEMPLATES.script_bytes(kind).get_string_from_utf8()
		assert_false(source.is_empty())
		assert_false(source.contains("class_name"))
		assert_false(source.contains("register_"))
	for kind: String in [
		"provider",
		"project",
		"unknown",
	]:
		assert_true(_TEMPLATES.script_bytes(kind).is_empty())


func test_names_and_project_boundaries_apply_before_creating_directories() -> void:
	for invalid: String in [
		"NUL",
		"nul.gd",
		"nUl.gd.txt",
		"AUX",
		"lpt1",
		"com9.txt",
		"..",
		"file.",
		" ",
		"a/b",
	]:
		assert_false(
			_PUBLISHER.valid_name(invalid),
			invalid
		)
	assert_true(_PUBLISHER.valid_name("nullable.gd"))
	for directory: String in [
		"res://addons/gf",
		"res://.godot",
		"res://foo/../bar",
		"user://save",
	]:
		assert_false(_succeeded(_GENERATOR.create("module", directory)))
	assert_false(_succeeded(_GENERATOR.create("project", "res://")))
	assert_false(
		_succeeded(
			_GENERATOR.create(
				"provider",
				"res://app",
				"game"
			)
		)
	)


func test_old_parent_and_name_request_never_targets_the_parent() -> void:
	var result: Dictionary = _GENERATOR.create(
		"module",
		"res://tests",
		"inventory"
	)
	assert_eq(
		str(result["status"]),
		"invalid"
	)
	assert_false(_succeeded(_GENERATOR.create("module", "")))
	assert_false(
		_succeeded(
			_GENERATOR.create(
				"model",
				"res://tests",
				""
			)
		)
	)


func test_project_creation_stops_at_the_module_tool_boundary() -> void:
	var directory: DirAccess = DirAccess.create_temp("gf_empty")
	directory.include_hidden = true
	var result: Dictionary = _GENERATOR.create(
		"project",
		directory.get_current_dir()
	)
	assert_eq(
		str(result["status"]),
		"invalid"
	)
	assert_true(_TEMPLATES.script_bytes("project").is_empty())
	assert_true(directory.get_files().is_empty())
	assert_true(directory.get_directories().is_empty())
	assert_true(_TEMPLATES.integration_example().contains("await Gf.init()"))


func test_directory_and_target_conflicts_precede_any_write() -> void:
	var temp: DirAccess = DirAccess.create_temp("gf_invalid")
	temp.include_hidden = true
	var root: String = temp.get_current_dir()
	assert_eq(
		temp.make_dir("game"),
		OK
	)
	for bad: String in [
		"NuL.gd",
		"con/data.gd",
		"../escape.gd",
		"models/../file.gd",
		"nested/folder/file.gd",
	]:
		var result: Dictionary = _PUBLISHER.publish(
			root,
			"game",
			bad,
			"test".to_utf8_buffer()
		)
		assert_false(_succeeded(result))
	assert_true(temp.get_files().is_empty())
	assert_true(DirAccess.get_directories_at(root.path_join("game")).is_empty())
	assert_true(DirAccess.get_files_at(root.path_join("game")).is_empty())


func test_entry_and_roles_require_the_original_existing_module() -> void:
	if not _supported():
		return
	for script_path: String in [
		"entry.gd",
		"models/coins_model.gd",
		"systems/round_system.gd",
		"commands/add_command.gd",
	]:
		for mode: String in [
			"stable",
			"missing",
			"moved",
			"replaced",
		]:
			var temp: DirAccess = DirAccess.create_temp("gf_module")
			temp.include_hidden = true
			var root: String = temp.get_current_dir()
			var module: String = "custom/features/inventory"
			var moved: String = "custom/features/bag"
			var target: String = module.path_join(script_path)
			if mode != "missing":
				assert_eq(
					temp.make_dir_recursive(module),
					OK
				)
			var swap: Callable = func(phase: String, _path: String) -> void:
				if phase != "staged" or mode == "stable":
					return
				assert_true(DirAccess.get_directories_at(root.path_join(module)).is_empty())
				assert_eq(
					temp.rename(module, moved),
					OK
				)
				if mode == "replaced":
					assert_eq(
						temp.make_dir(module),
						OK
					)
					_write(
						root.path_join(module).path_join("foreign.txt"),
						"other writer"
					)
			var report: Dictionary = _PUBLISHER.publish(
				root,
				module,
				script_path,
				"test".to_utf8_buffer(),
				swap
			)
			assert_eq(
				str(report["status"]),
				"created" if mode == "stable" else "module_required",
				mode
			)
			assert_eq(
				str(report["path"]),
				root.path_join(target if mode == "stable" else module)
			)
			assert_eq(
				temp.file_exists(target),
				mode == "stable"
			)
			assert_eq(
				temp.dir_exists(module),
				mode in ["stable", "replaced"]
			)
			assert_true(temp.get_files().is_empty())
			if mode in ["moved", "replaced"]:
				assert_true(DirAccess.get_directories_at(root.path_join(moved)).is_empty())
				assert_true(DirAccess.get_files_at(root.path_join(moved)).is_empty())
			if mode == "replaced":
				assert_eq(
					FileAccess.get_file_as_string(root.path_join(module).path_join("foreign.txt")),
					"other writer"
				)
				assert_true(DirAccess.get_directories_at(root.path_join(module)).is_empty())
			elif mode == "stable":
				var folders: PackedStringArray = DirAccess.get_directories_at(root.path_join(module))
				assert_eq(
					folders.size(),
					0 if script_path == "entry.gd" else 1
				)


func test_late_conflict_reports_the_exact_location_and_keeps_its_contents() -> void:
	if not _supported():
		return
	for slot: String in [
		"entry.gd",
		"models",
		"models/score_model.gd",
		".gdignore",
		"project.godot",
	]:
		var temp: DirAccess = DirAccess.create_temp("gf_conflict")
		temp.include_hidden = true
		var root: String = temp.get_current_dir()
		assert_eq(
			temp.make_dir("feature"),
			OK
		)
		if slot.contains("/"):
			assert_eq(
				temp.make_dir("feature/models"),
				OK
			)
		var foreign: String = root.path_join("feature").path_join(slot)
		var writer: Callable = func(phase: String, _target: String) -> void:
			if phase == "staged":
				_write(foreign, "project")
		var script_path: String = "models/score_model.gd" if slot.begins_with("models") else "entry.gd"
		var result: Dictionary = _PUBLISHER.publish(
			root,
			"feature",
			script_path,
			"ours".to_utf8_buffer(),
			writer
		)
		assert_eq(
			str(result["status"]),
			"conflict",
			slot
		)
		assert_eq(
			str(result["path"]),
			foreign
		)
		assert_eq(
			FileAccess.get_file_as_string(foreign),
			"project"
		)
		assert_true(temp.get_files().is_empty())


func test_changed_staging_file_is_neither_published_nor_deleted() -> void:
	if not _supported():
		return
	for mode: String in ["edited", "same_bytes"]:
		var temp: DirAccess = DirAccess.create_temp("gf_stage")
		temp.include_hidden = true
		var root: String = temp.get_current_dir()
		assert_eq(
			temp.make_dir("game"),
			OK
		)
		var body: String = "other writer" if mode == "edited" else "planned"
		var writer: Callable = func(phase: String, _target: String) -> void:
			if phase == "staged":
				var staged: String = root.path_join(temp.get_files()[0])
				if mode == "same_bytes":
					assert_eq(
						temp.rename(staged, "original"),
						OK
					)
				_write(staged, body)
		var report: Dictionary = _PUBLISHER.publish(
			root,
			"game",
			"entry.gd",
			"planned".to_utf8_buffer(),
			writer
		)
		assert_false(_succeeded(report))
		assert_false(temp.file_exists("game/entry.gd"))
		var retained: Array = report["retained"]
		assert_eq(
			retained.size(),
			1
		)
		for item: String in retained:
			assert_eq(
				FileAccess.get_file_as_string(item),
				body
			)


func test_changed_delivery_is_reported_without_removing_project_files() -> void:
	if not _supported():
		return
	for mode: String in [
		"edited",
		"same_bytes",
		"deleted",
		"moved",
		"module",
	]:
		var temp: DirAccess = DirAccess.create_temp("gf_delivery")
		var root: String = temp.get_current_dir()
		assert_eq(
			temp.make_dir("game"),
			OK
		)
		var writer: Callable = func(phase: String, published: String) -> void:
			if phase != "published":
				return
			match mode:
				"module":
					assert_eq(
						temp.rename("game", "moved"),
						OK
					)
					assert_eq(
						temp.make_dir("game"),
						OK
					)
					assert_eq(
						temp.rename("moved/entry.gd", "game/entry.gd"),
						OK
					)
				"deleted":
					assert_eq(
						DirAccess.remove_absolute(published),
						OK
					)
				"edited":
					_write(published, "edited")
				_:
					assert_eq(
						temp.rename("game/entry.gd", "saved"),
						OK
					)
					if mode == "same_bytes":
						_write(published, "planned")
		var report: Dictionary = _PUBLISHER.publish(
			root,
			"game",
			"entry.gd",
			"planned".to_utf8_buffer(),
			writer
		)
		var target: String = root.path_join("game/entry.gd")
		assert_eq(
			str(report["status"]),
			"delivery_changed",
			mode
		)
		assert_eq(
			str(report["path"]),
			target
		)
		var retained: Array = report["retained"]
		assert_has(retained, target)
		assert_eq(
			temp.file_exists(target),
			mode not in ["deleted", "moved"]
		)
		if temp.file_exists(target):
			assert_eq(
				FileAccess.get_file_as_string(target),
				"edited" if mode == "edited" else "planned"
			)
		if mode in ["moved", "same_bytes"]:
			assert_eq(
				FileAccess.get_file_as_string(root.path_join("saved")),
				"planned"
			)


# --- 私有/辅助方法 ---

func _supported() -> bool:
	if OS.get_name() in ["Linux", "Windows"]:
		return true
	pending("Exclusive creation requires a supported editor host.")
	return false


func _write(path: String, text: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	assert_true(file.store_string(text))
	file.close()


func _succeeded(report: Dictionary) -> bool:
	return report["ok"]
