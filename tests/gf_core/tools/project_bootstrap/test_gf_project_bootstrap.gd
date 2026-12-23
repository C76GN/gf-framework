# 创建器的模式边界与批量发布保护。正常启动另由真实编辑器和运行时验收。
extends GutTest


# --- 常量 ---

const _GENERATOR = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_generator.gd")
const _TEMPLATES = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_templates.gd")
const _PUBLISHER = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_publisher.gd")


# --- 公共方法 ---

func test_roles_add_one_local_script_without_implicit_registration() -> void:
	var paths: Array[String] = [
		"models/score_model.gd",
		"systems/score_system.gd",
		"commands/score_command.gd",
	]
	for kind: String in [
		"model",
		"system",
		"command",
	]:
		var files: Dictionary = _TEMPLATES.files(kind, "score")
		assert_eq(
			files.size(),
			1
		)
		var path: String = files.keys()[0]
		assert_has(paths, path)
		var source: PackedByteArray = files[path]
		assert_false(source.get_string_from_utf8().contains("class_name"))
		assert_false(source.get_string_from_utf8().contains("register_"))
	assert_eq(
		_TEMPLATES.files("provider", "unknown"),
		{}
	)


func test_module_contains_only_local_entry_and_role_directories() -> void:
	var files: Dictionary = _TEMPLATES.files("module", "game")
	assert_eq(
		files.size(),
		4
	)
	assert_has(files, "game/entry.gd")
	for folder: String in _TEMPLATES.ROLES.values():
		assert_has(
			files,
			"game/" + folder + "/.gitkeep"
		)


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
		assert_false(
			_succeeded(
				_GENERATOR.create(
					"module",
					directory,
					"game"
				)
			)
		)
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


func test_preflight_blocks_the_entire_batch_for_a_late_invalid_target() -> void:
	var temp: DirAccess = DirAccess.create_temp("gf_creator")
	var root: String = temp.get_current_dir()
	for invalid: String in [
		"other/NuL.tscn",
		"con/data.gd",
		"other/../file.gd",
	]:
		var report: Dictionary = _PUBLISHER.publish(
			root,
			{ "first/script.gd": PackedByteArray(), invalid: PackedByteArray(), }
		)
		assert_false(_succeeded(report))
		assert_true(temp.get_directories().is_empty())
		assert_true(temp.get_files().is_empty())


func test_roles_can_add_subdirectories_but_never_recreate_or_adopt_a_module() -> void:
	if OS.get_name() not in ["Linux", "Windows"]:
		pending("Exclusive creation requires a supported editor host.")
		return
	for kind: String in _TEMPLATES.ROLES:
		var files: Dictionary = _TEMPLATES.files(kind, "coins")
		var role: String = files.keys()[0]
		for mode: String in [
			"stable",
			"moved",
			"replaced",
		]:
			var temp: DirAccess = DirAccess.create_temp("gf_role")
			temp.include_hidden = true
			var root: String = temp.get_current_dir()
			var module: String = "custom/features/inventory"
			var moved: String = "custom/features/bag"
			assert_eq(
				temp.make_dir_recursive(module),
				OK
			)
			var hook: Callable = func(_target: String) -> void:
				assert_false(temp.dir_exists(module.path_join(role.get_base_dir())))
				if mode == "stable":
					return
				assert_eq(
					temp.rename(module, moved),
					OK
				)
				if mode == "replaced":
					assert_eq(
						temp.make_dir(module),
						OK
					)
			var report: Dictionary = _PUBLISHER.publish_role(
				root,
				module,
				files,
				hook
			)
			assert_eq(
				str(report["status"]),
				"created" if mode == "stable" else "module_required",
				mode
			)
			assert_eq(
				temp.file_exists(module.path_join(role)),
				mode == "stable"
			)
			assert_eq(
				temp.dir_exists(module),
				mode != "moved"
			)
			assert_false(temp.dir_exists(moved.path_join(role.get_base_dir())))
			if mode == "replaced":
				assert_false(temp.dir_exists(module.path_join(role.get_base_dir())))
			assert_true(temp.get_files().is_empty())


func test_starter_identity_is_distinct_and_only_the_directory_is_variable() -> void:
	var identities: Array[String] = []
	for starter: String in [
		"counter",
		"counter",
		"empty",
	]:
		var payload: Dictionary = _TEMPLATES.files(
			"project",
			"",
			starter
		)
		assert_eq(
			_TEMPLATES.startup_issue(payload),
			""
		)
		var raw: PackedByteArray = payload["project.godot"]
		var text: String = raw.get_string_from_utf8()
		var config: ConfigFile = ConfigFile.new()
		assert_eq(
			config.parse(text),
			OK
		)
		var identity: String = str(config.get_value("application", "config/custom_user_dir_name"))
		assert_false(identity.is_empty())
		assert_false(identities.has(identity))
		identities.append(identity)
		for altered: String in [
			text.replace(identity, "../shared"),
			text.replace(identity, "__GF_USER_DIRECTORY__"),
			text.replace("use_custom_user_dir=true", "use_custom_user_dir=false"),
			text.replace("GF Starter", "Host"),
		]:
			payload["project.godot"] = altered.to_utf8_buffer()
			assert_eq(
				_TEMPLATES.startup_issue(payload),
				"project.godot"
			)


func test_release_requires_the_verified_bytes_of_every_kind_of_input() -> void:
	var payload: Dictionary = _TEMPLATES.files("project", "")
	var kernel: String = "addons/gf/kernel/core/gf.gd"
	var creator: String = "addons/gf/tools/project_bootstrap/"
	for path: String in [
		kernel,
		kernel + ".uid",
		"addons/gf/plugin.gd",
		"addons/gf/icon.png",
		"addons/gf/editor_text_catalogs.json",
		creator + "gf_project_bootstrap_templates.gd",
		creator + "starter_manifest.json",
		creator + "templates/main.gd.txt",
	]:
		var changed: Dictionary = payload.duplicate()
		var original: PackedByteArray = payload[path]
		changed[path] = original + " ".to_utf8_buffer()
		assert_eq(
			_TEMPLATES.startup_issue(changed),
			"res://" + path
		)
	var source: PackedByteArray = payload[kernel]
	var lf: String = source.get_string_from_utf8().replace("\r\n", "\n")
	payload[kernel] = lf.replace("\n", "\r\n").to_utf8_buffer()
	assert_eq(
		_TEMPLATES.startup_issue(payload),
		""
	)


func test_startup_references_must_be_present_in_the_payload() -> void:
	var files: Dictionary = _TEMPLATES.files("project", "")
	assert_eq(
		_TEMPLATES.startup_issue(files),
		""
	)
	for path: String in [
		"addons/gf/kernel/core/gf.gd",
		"app/main.tscn",
		"addons/gf/plugin.cfg",
		"addons/gf/plugin.gd",
	]:
		var incomplete: Dictionary = files.duplicate()
		assert_true(incomplete.erase(path))
		assert_eq(
			_TEMPLATES.startup_issue(incomplete),
			"res://" + path
		)
	var original: PackedByteArray = files["project.godot"]
	var config: String = original.get_string_from_utf8()
	files["project.godot"] = config.replace("[application]", "[application]\nrun/main_scene.custom=\"res://app/missing.tscn\"").to_utf8_buffer()
	assert_eq(
		_TEMPLATES.startup_issue(files),
		"project.godot"
	)
	files["project.godot"] = config.replace("core/gf.gd", "core/other.gd").to_utf8_buffer()
	assert_eq(
		_TEMPLATES.startup_issue(files),
		"res://addons/gf/kernel/core/other.gd"
	)


func test_plugin_entry_is_checked_from_the_payload_for_both_starters() -> void:
	for starter: String in ["counter", "empty"]:
		var files: Dictionary = _TEMPLATES.files(
			"project",
			"",
			starter
		)
		assert_eq(
			_TEMPLATES.startup_issue(files),
			""
		)
		var entry: PackedByteArray = files["app/main.gd"]
		assert_eq(
			entry.get_string_from_utf8() == _TEMPLATES.integration_example(),
			starter == "empty"
		)
		for declaration: String in [
			"",
			"script=42",
			'script=""',
			'script="host_entry.gd"',
			'script="kernel/base/gf_model.gd"',
		]:
			files["addons/gf/plugin.cfg"] = ("[plugin]\n" + declaration + "\n").to_utf8_buffer()
			var issue: String = _TEMPLATES.startup_issue(files)
			assert_false(
				issue.is_empty(),
				declaration
			)
			if declaration.contains("host_entry"):
				assert_eq(issue, "res://addons/gf/host_entry.gd")
	assert_true(
		_TEMPLATES.files(
			"project",
			"",
			"unknown"
		).is_empty()
	)


func test_delivery_requires_the_original_identity_and_content_after_the_last_publish() -> void:
	if OS.get_name() not in ["Linux", "Windows"]:
		pending("Exclusive creation requires a supported editor host.")
		return
	for mode: String in [
		"unchanged",
		"moved",
		"deleted",
		"same_bytes",
		"edited",
	]:
		var temp: DirAccess = DirAccess.create_temp("gf_delivery")
		var root: String = temp.get_current_dir()
		var first: String = root.path_join("main.tscn")
		var final: String = root.path_join("project.godot")
		var moved: String = root.path_join("moved.tscn")
		var hook: Callable = func(path: String) -> void:
			if path != final or mode == "unchanged":
				return
			if mode == "deleted":
				assert_eq(
					DirAccess.remove_absolute(first),
					OK
				)
				return
			if mode != "edited":
				assert_eq(
					DirAccess.rename_absolute(first, moved),
					OK
				)
			if mode != "moved":
				var stream: FileAccess = FileAccess.open(first, FileAccess.WRITE)
				assert_true(stream.store_string("scene" if mode == "same_bytes" else "edited"))
				stream.close()
		var result: Dictionary = _PUBLISHER.publish(
			root,
			{ "main.tscn": "scene".to_utf8_buffer(), "project.godot": "project".to_utf8_buffer() },
			"",
			hook
		)
		assert_eq(
			_succeeded(result),
			mode == "unchanged",
			mode
		)
		assert_eq(
			temp.file_exists("project.godot"),
			mode == "unchanged",
			mode
		)
		if mode == "unchanged":
			assert_eq(
				str(result["status"]),
				"created"
			)
			continue
		assert_eq(
			str(result["status"]),
			"delivery_changed",
			mode
		)
		assert_eq(
			str(result["path"]),
			first
		)
		var retained: Array = result["retained"]
		assert_has(retained, first)
		if mode in ["moved", "same_bytes"]:
			assert_eq(
				FileAccess.get_file_as_string(moved),
				"scene"
			)
		if mode in ["edited", "same_bytes"]:
			assert_eq(
				FileAccess.get_file_as_string(first),
				"scene" if mode == "same_bytes" else "edited"
			)
		else:
			assert_false(temp.file_exists("main.tscn"))


func test_rollback_never_deletes_a_reused_directory_name() -> void:
	if OS.get_name() not in ["Linux", "Windows"]:
		pending("Exclusive creation requires a supported editor host.")
		return
	for replacement: String in [
		"file",
		"empty",
		"populated",
	]:
		var temp: DirAccess = DirAccess.create_temp("gf_creator")
		var root: String = temp.get_current_dir()
		var slot: String = root.path_join("game/models")
		var foreign: String = slot if replacement == "file" else slot.path_join("foreign")
		var writer: Callable = func(path: String) -> void:
			if path.ends_with("systems/.gitkeep"):
				assert_eq(
					DirAccess.make_dir_absolute(path),
					OK
				)
				return
			if path != slot.path_join(".gitkeep"):
				return
			assert_eq(
				DirAccess.remove_absolute(slot),
				OK
			)
			if replacement != "file":
				assert_eq(
					DirAccess.make_dir_absolute(slot),
					OK
				)
			if replacement != "empty":
				var stream: FileAccess = FileAccess.open(foreign, FileAccess.WRITE)
				assert_true(stream.store_string("other writer"))
				stream.close()
		var result: Dictionary = _PUBLISHER.publish(
			root,
			_TEMPLATES.files("module", "game"),
			"game",
			writer
		)
		assert_false(_succeeded(result))
		var retained: Array = result["retained"]
		assert_has(retained, slot)
		if replacement != "file":
			assert_true(DirAccess.dir_exists_absolute(slot))
		if replacement != "empty":
			assert_eq(
				FileAccess.get_file_as_string(foreign),
				"other writer"
			)
		assert_false(temp.file_exists("game/entry.gd"))


func test_rollback_preserves_replacements_even_when_the_payload_is_identical() -> void:
	if OS.get_name() not in ["Linux", "Windows"]:
		pending("Exclusive creation requires a supported editor host.")
		return
	for mode: String in [
		"target-same",
		"stage-different",
		"stage-same",
		"before-publish",
	]:
		var temp: DirAccess = DirAccess.create_temp("gf_creator")
		temp.include_hidden = true
		var root: String = temp.get_current_dir()
		var first: String = root.path_join("first.txt")
		var saved: String = root.path_join("original")
		var replacement: Array[String] = []
		var content: String = "changed" if mode == "stage-different" else "first"
		var writer: Callable = func(path: String) -> void:
			if (path == first) != (mode == "before-publish"):
				return
			for file: String in temp.get_files():
				if not file.begins_with(".gf-stage-"):
					continue
				var stage: String = root.path_join(file)
				if FileAccess.get_file_as_string(stage) != "first":
					continue
				var slot: String = first if mode == "target-same" else stage
				assert_eq(
					DirAccess.rename_absolute(slot, saved),
					OK
				)
				var stream: FileAccess = FileAccess.open(slot, FileAccess.WRITE)
				assert_true(stream.store_string(content))
				stream.close()
				assert_false(temp.is_equivalent(saved, slot))
				replacement.append(slot)
				break
			if path != first:
				var competitor: FileAccess = FileAccess.open(path, FileAccess.WRITE)
				assert_true(competitor.store_string("other writer"))
				competitor.close()
		var result: Dictionary = _PUBLISHER.publish(
			root,
			{ "first.txt": "first".to_utf8_buffer(), "second.txt": "second".to_utf8_buffer() },
			"",
			writer
		)
		assert_false(
			_succeeded(result),
			mode
		)
		assert_eq(
			replacement.size(),
			1,
			mode
		)
		var retained: Array = result["retained"]
		for slot: String in replacement:
			assert_has(
				retained,
				slot,
				mode
			)
			assert_true(
				FileAccess.file_exists(slot),
				mode
			)
			if FileAccess.file_exists(slot):
				assert_eq(
					FileAccess.get_file_as_string(slot),
					content,
					mode
				)
		if mode == "before-publish":
			assert_false(temp.file_exists("first.txt"))
		else:
			assert_eq(
				FileAccess.get_file_as_string(root.path_join("second.txt")),
				"other writer"
			)


func test_changed_staging_files_are_not_published_or_deleted() -> void:
	if OS.get_name() not in ["Linux", "Windows"]:
		pending("Exclusive creation requires a supported editor host.")
		return
	var temp: DirAccess = DirAccess.create_temp("gf_creator")
	temp.include_hidden = true
	var root: String = temp.get_current_dir()
	var writer: Callable = func(_path: String) -> void:
		for file: String in temp.get_files():
			if file.begins_with(".gf-stage-"):
				var stream: FileAccess = FileAccess.open(
					root.path_join(file),
					FileAccess.WRITE
				)
				assert_true(stream.store_string("other writer"))
				stream.close()
	var result: Dictionary = _PUBLISHER.publish(
		root,
		{ "target.gd": "planned".to_utf8_buffer(), },
		"",
		writer
	)
	assert_false(_succeeded(result))
	assert_false(temp.file_exists("target.gd"))
	var retained: Array = result["retained"]
	assert_eq(
		retained.size(),
		1
	)
	for path: String in retained:
		assert_eq(
			FileAccess.get_file_as_string(path),
			"other writer"
		)


func test_late_write_failure_preserves_a_concurrent_edit() -> void:
	if OS.get_name() not in ["Linux", "Windows"]:
		pending("Exclusive creation requires a supported editor host.")
		return
	var temp: DirAccess = DirAccess.create_temp("gf_creator")
	var root: String = temp.get_current_dir()
	var files: Dictionary = { "one.txt": "first".to_utf8_buffer(), "two.txt": "second".to_utf8_buffer(), }
	var hook: Callable = func(path: String) -> void:
		if path.ends_with("two.txt"):
			var stream: FileAccess = FileAccess.open(
				root.path_join("one.txt"),
				FileAccess.WRITE
			)
			assert_true(stream.store_string("edited"))
			stream.close()
			assert_eq(
				DirAccess.make_dir_absolute(path),
				OK
			)
	var result: Dictionary = _PUBLISHER.publish(
		root,
		files,
		"",
		hook
	)
	assert_false(_succeeded(result))
	var retained: Array = result["retained"]
	assert_has(
		retained,
		root.path_join("one.txt")
	)
	assert_eq(
		FileAccess.get_file_as_string(root.path_join("one.txt")),
		"edited"
	)
	assert_true(temp.dir_exists("two.txt"))


# --- 私有/辅助方法 ---

func _succeeded(report: Dictionary) -> bool:
	return report["ok"]
