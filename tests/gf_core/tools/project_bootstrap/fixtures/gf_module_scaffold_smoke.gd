# 只在专用临时工程运行的模块骨架端到端测试。
extends SceneTree


# --- 常量 ---

const _PLANNER = preload("res://addons/gf/tools/project_bootstrap/gf_module_scaffold.gd")
const _PUBLISHER = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_publisher.gd")
const _CONTRACT: String = "res://.gf/project_contract.json"
const _TEMPLATE: String = "res://addons/gf/tools/project_bootstrap/templates/modules/compose.tscn.txt"
const _ENTRY: String = "res://features/game/scenes/game.tscn"
const _START: Dictionary = { "mode": "start" }


# --- 私有变量 ---

var _checks: int = 0
var _failed: bool = false


# --- Godot 回调方法 ---

func _initialize() -> void:
	_run.call_deferred()


# --- 私有/辅助方法 ---

func _check(value: bool, message: String) -> void:
	_checks += 1
	if not value:
		_failed = true
		push_error(message)


func _write(path: String, content: String) -> void:
	var stream: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	_check(
		stream != null,
		path
	)
	if stream != null:
		_check(
			stream.store_string(content),
			path
		)
		stream.close()


func _compete(path: String) -> void:
	_write(path, "# owned by concurrent writer")


func _replace_after_publish(path: String) -> void:
	if path.ends_with(".tscn"):
		_write("res://features/game/scripts/drift.gd", "# later project edit")


func _parse_contract(source: String) -> Dictionary:
	var result: Dictionary = GFJsonDocumentReader.parse_text(
		source,
		GFJsonDocumentReader.Root.OBJECT,
		{ "exact_integers": true, "reject_duplicate_members": true }
	)
	_check(
		is_same(
			result["ok"],
			true
		),
		"Read contract without changing numeric types"
	)
	return result["data"]


func _check_version_bytes(saved: String) -> void:
	var fixtures: String = "res://tests/gf_core/tools/project_bootstrap/fixtures"
	var valid: String = FileAccess.get_file_as_string(fixtures.path_join("v6_integer.json"))
	var decimal: String = FileAccess.get_file_as_string(fixtures.path_join("v6_decimal.json"))
	_check(
		saved == valid.replace("\r\n", "\n"),
		"Saved declaration matches the integer fixture"
	)
	var action: Dictionary = {
		"mode": "action",
		"root": "res://app",
		"id": "version_probe",
	}
	_write(_CONTRACT, valid)
	var accepted: Dictionary = _PLANNER.preview(action)
	_check(
		is_same(
			accepted["ok"],
			true
		),
		"Raw integer v6"
	)
	for rejected: String in [
		decimal,
		valid.replace('"schema_version": 6,', '"schema_version": 6e0,'),
		valid.replace('"schema_version": 6,', '"schema_version": "6",'),
	]:
		_write(_CONTRACT, rejected)
		for report: Dictionary in [_PLANNER.preview(action), _PLANNER.apply(accepted)]:
			_check(
				is_same(
					report["status"],
					"contract"
				),
				"Reject non-integer version"
			)
			_check(
				FileAccess.get_file_as_string(_CONTRACT) == rejected,
				"Preserve original bytes"
			)
			_check(
				not DirAccess.dir_exists_absolute("res://app"),
				"No output on version mismatch"
			)
	_write(_CONTRACT, saved)


func _check_policy(saved: String) -> void:
	var contract: Dictionary = _parse_contract(saved)
	var adapters: Array = contract["framework"]["adapter_boundaries"]
	adapters.append({ "id": "game", "project_root": "res://sdk" })
	_write(
		_CONTRACT,
		JSON.stringify(contract)
	)
	_check(
		is_same(
			_PLANNER.preview(_START)["status"],
			"contract"
		),
		"Ambiguous adapter"
	)
	adapters[0]["id"] = "sdk"
	var modules: Array = contract["architecture"]["modules"]
	for dependency: String in [
		"app",
		"missing",
		"game",
	]:
		modules[1]["allowed_dependencies"] = [dependency]
		_write(
			_CONTRACT,
			JSON.stringify(contract)
		)
		_check(
			is_same(
				_PLANNER.preview(_START)["status"],
				"contract"
			),
			"Invalid dependency " + dependency
		)
	modules[1]["allowed_dependencies"] = ["sdk"]
	modules.append(
		{
			"id": "third_party",
			"ownership": "generated",
			"roots": ["res://addons/plugin", "res://generated/" + "a".repeat(230)],
			"allowed_dependencies": [],
			"forbidden_dependencies": [],
		}
	)
	_write(
		_CONTRACT,
		JSON.stringify(contract)
	)
	_check(
		is_same(
			_PLANNER.preview(_START)["ok"],
			true
		),
		"Unrelated declared roots are not write targets"
	)
	modules[2]["roots"] = ["res://Addons/GF/tools"]
	_write(
		_CONTRACT,
		JSON.stringify(contract)
	)
	_check(
		is_same(
			_PLANNER.preview(_START)["status"],
			"contract"
		),
		"Reject a case alias of the GF package"
	)
	_write(_CONTRACT, saved)


func _check_ignored(plan: Dictionary, path: String) -> void:
	_check(
		DirAccess.make_dir_recursive_absolute(path.get_base_dir()) == OK,
		"Prepare ignored directory"
	)
	_write(path, "")
	var request: Dictionary = plan["request"]
	var refused: Dictionary = _PLANNER.preview(request)
	_check(
		is_same(
			refused.get("path"),
			path
		),
		"Report exact ignore marker"
	)
	_check(
		is_same(
			_PLANNER.preview(request)["status"],
			"ignored"
		),
		"Reject ignored path"
	)
	_check(
		is_same(
			_PLANNER.apply(plan)["status"],
			"ignored"
		),
		"Recheck ignored path"
	)
	for target: String in plan["files"]:
		_check(
			not FileAccess.file_exists(target),
			"No partial publish on ignored path"
		)
	_check(
		DirAccess.remove_absolute(path) == OK,
		"Remove disposable marker"
	)


func _check_ownership(saved: String) -> void:
	var cases: Array = JSON.parse_string(FileAccess.get_file_as_string("res://tests/gf_core/tools/project_bootstrap/fixtures/v6_module_ownership.json"))
	var entry: String = "res://features/game/entry.gd"
	_check(
		DirAccess.make_dir_recursive_absolute(entry.get_base_dir()) == OK,
		"Prepare public entry"
	)
	_write(entry, "extends RefCounted\n")
	_check(
		cases.size() >= 14,
		"Shared ownership cases"
	)
	for row: Dictionary in cases:
		var contract: Dictionary = _parse_contract(saved)
		var modules: Array = contract["architecture"]["modules"]
		modules[0]["allowed_dependencies"] = ["game"] if is_same(
			row["allow"],
			true
		) else []
		contract["architecture"]["owned_resources"] = row["owned"]
		var game: Dictionary = modules[1]
		for path: String in row["roots"]:
			var owner: Dictionary = game.duplicate(true)
			owner["id"] = "extra_" + str(modules.size())
			owner["ownership"] = "generated"
			owner["roots"] = [path]
			modules.append(owner)
		_write(
			_CONTRACT,
			JSON.stringify(contract)
		)
		var label: String = row["name"]
		var target: String = "res://app/scripts/" + label + ".gd"
		var wire: Dictionary = {
			"mode": "wire",
			"root": "res://app",
			"entry": entry,
			"id": label,
		}
		var plan: Dictionary = _PLANNER.preview(wire)
		var initial: Dictionary = _PLANNER.preview(_START)
		var permitted: bool = is_same(
			row["issue"],
			""
		)
		_check(
			is_same(
				plan["ok"],
				permitted
			) and is_same(
				initial["ok"],
				permitted
			),
			label
		)
		if permitted:
			_check(
				is_same(
					_PLANNER.apply(plan)["status"],
					"created"
				),
				"Wire " + label
			)
		else:
			var expected: String = "contract" if is_same(
				row["allow"],
				true
			) else "denied"
			_check(
				is_same(
					plan["status"],
					expected
				),
				"Refuse " + label
			)
			_check(
				not FileAccess.file_exists(target),
				"No denied script " + label
			)
		_check(
			not FileAccess.file_exists("res://app/boot/boot.gd"),
			"No partial starter " + label
		)
	_write(_CONTRACT, saved)


func _check_target_names() -> void:
	var request: Dictionary = {
		"mode": "action",
		"root": "res://features/game",
		"id": "normal",
	}
	var plan: Dictionary = _PLANNER.preview(request)
	_check(
		is_same(
			plan["ok"],
			true
		),
		"Valid action name"
	)
	for id: String in [
		"nul",
		"NuL",
		"NUL",
		"con",
		"com1",
		"lpt9",
	]:
		request["id"] = id
		var stale: Dictionary = plan.duplicate(true)
		stale["request"] = request
		for result: Dictionary in [_PLANNER.preview(request), _PLANNER.apply(stale)]:
			var written: Array = result["written"]
			_check(
				is_same(
					result["ok"],
					false
				) and written.is_empty(),
				"Refuse device name " + id
			)
		for extension: String in [
			".gd",
			".tscn",
			".part.tres",
		]:
			var target: String = "res://features/game/scripts/" + id + extension
			_check(
				not _PUBLISHER.safe_target(target),
				"Reject reserved stem " + target
			)
	var invalid: Dictionary = { "res://features/game/scripts/normal.gd": "extends Node", "res://features/game/scenes/NuL.tscn": "reserved" }
	var published: Dictionary = _PUBLISHER.publish(invalid)
	var output: Array = published["written"]
	_check(
		is_same(
			published["ok"],
			false
		) and output.is_empty(),
		"Validate all names before publishing the first file"
	)
	_check(
		not DirAccess.dir_exists_absolute("res://features"),
		"No rejected target or sibling was published"
	)


func _check_blocked_parent(startup: Dictionary) -> void:
	var folder: String = "res://features/game/scenes"
	var action: Dictionary = {
		"mode": "action",
		"root": "res://features/game",
		"id": "score",
	}
	var score: Dictionary = _PLANNER.preview(action)
	_check(
		is_same(
			score["ok"],
			true
		),
		"Clean action preview"
	)
	_write(folder, "existing project file")
	for plan: Dictionary in [score, startup]:
		var request: Dictionary = plan["request"]
		for report: Dictionary in [_PLANNER.preview(request), _PLANNER.apply(plan)]:
			_check(
				is_same(
					report["status"],
					"conflict"
				) and is_same(
					report["path"],
					folder
				),
				"File in parent path"
			)
			var written: Array = report["written"]
			_check(
				written.is_empty(),
				"No partial publication"
			)
		for path: String in plan["files"]:
			_check(
				not FileAccess.file_exists(path),
				"No sibling after conflict"
			)
	_check(
		FileAccess.get_file_as_string(folder) == "existing project file",
		"Parent kept"
	)
	_check(
		DirAccess.remove_absolute(folder) == OK,
		"Remove disposable file"
	)
	_check_ignored(
		score,
		folder.path_join(".gdignore")
	)


func _run() -> void:
	var location: String = ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	if OS.get_environment("GF_SCAFFOLD_DISPOSABLE_ROOT") != location or FileAccess.file_exists(_CONTRACT):
		quit(4)
		return
	var declare: Dictionary = _PLANNER.preview({ "mode": "declare" })
	_check_ignored(declare, "res://.gf/.gdignore")
	var draft_text: String = declare["files"][_CONTRACT]
	var draft: Dictionary = _parse_contract(draft_text)
	var allowed: Array = draft["architecture"]["modules"][0]["allowed_dependencies"]
	_check(
		allowed.is_empty(),
		"Implicit permission"
	)
	_check(
		not FileAccess.file_exists(_CONTRACT),
		"Preview wrote the contract"
	)
	var result: Dictionary = _PLANNER.apply(_PLANNER.preview({ "mode": "declare", "grant": true }))
	_check(
		is_same(
			result["ok"],
			true
		),
		"Save initial declaration"
	)
	var saved: String = FileAccess.get_file_as_string(_CONTRACT)
	_check_version_bytes(saved)
	_check_target_names()
	var startup: Dictionary = _PLANNER.preview(_START)
	_check(
		is_same(
			startup["ok"],
			true
		),
		"Start preview"
	)
	_write(
		_CONTRACT,
		JSON.stringify(draft)
	)
	_check(
		is_same(
			_PLANNER.apply(startup)["status"],
			"denied"
		),
		"Revoked app → game"
	)
	_write(_CONTRACT, saved)
	var content: String = FileAccess.get_file_as_string(_TEMPLATE)
	var contract: Dictionary = _parse_contract(saved)
	var modules: Array = contract["architecture"]["modules"]
	modules.append(
		{
			"id": "shared",
			"roots": ["res://shared"],
			"ownership": "project",
			"allowed_dependencies": [],
			"forbidden_dependencies": [],
		}
	)
	modules[1]["allowed_dependencies"] = ["shared"]
	_write(
		_CONTRACT,
		JSON.stringify(contract)
	)
	_write(
		_TEMPLATE,
		content + '\n[ext_resource type="Theme" path="res://shared/theme.tres" id="2"]\n'
	)
	_check(
		is_same(
			_PLANNER.preview(_START)["status"],
			"denied"
		),
		"Transitive theme reference"
	)
	_check(
		is_same(
			_PLANNER.apply(startup)["ok"],
			false
		),
		"Stale template"
	)
	_check(
		not DirAccess.dir_exists_absolute("res://app"),
		"Rejected plan created app"
	)
	_check(
		not DirAccess.dir_exists_absolute("res://features"),
		"Rejected plan created features"
	)
	_write(_TEMPLATE, content)
	_write(_CONTRACT, saved)
	_check_policy(saved)
	_check_ownership(saved)
	_check_blocked_parent(startup)
	_check_ignored(startup, "res://app/boot/.gdignore")
	_check_ignored(startup, "res://features/.gdignore")
	var launched: Dictionary = _PLANNER.apply(_PLANNER.preview(_START))
	_check(
		is_same(
			launched["ok"],
			true
		),
		"Apply the playable project"
	)
	_check(
		is_same(
			_PLANNER.preview(_START)["ok"],
			false
		),
		"Running again must not reassemble"
	)
	var extra: Dictionary = {
		"mode": "action",
		"root": "res://features/game",
		"id": "score",
	}
	_check(
		is_same(
			_PLANNER.apply(_PLANNER.preview(extra))["ok"],
			true
		),
		"Feature in the same module"
	)
	_check(
		FileAccess.get_file_as_string(_CONTRACT) == saved,
		"Contract changed during generation"
	)
	var local: String = "res://features/game/scripts/score.gd"
	_write(
		local,
		FileAccess.get_file_as_string(local) + "\n# project\n"
	)
	_check(
		is_same(
			_PLANNER.preview(extra)["ok"],
			false
		),
		"Handwritten file"
	)
	_check(
		FileAccess.get_file_as_string(local).ends_with("# project\n"),
		"Handwritten content lost"
	)
	var wire: Dictionary = {
		"mode": "wire",
		"root": "res://app",
		"id": "switch_game",
		"entry": _ENTRY,
	}
	var confirmed: Dictionary = _PLANNER.preview(wire)
	_check_ignored(confirmed, "res://features/game/.gdignore")
	_check(
		is_same(
			confirmed["ok"],
			true
		),
		"Confirm a public scene"
	)
	var original: String = FileAccess.get_file_as_string(_ENTRY)
	_write(
		_ENTRY,
		original + "\n"
	)
	_check(
		is_same(
			_PLANNER.apply(confirmed)["status"],
			"stale"
		),
		"Changed entry"
	)
	_write(_ENTRY, original)
	var target: String = "res://app/scenes/switch_game.tscn"
	var made: Error = DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	_check(
		made == OK,
		"Prepare a conflicting destination"
	)
	_write(target, "project file")
	_check(
		is_same(
			_PLANNER.apply(confirmed)["status"],
			"conflict"
		),
		"Conflict after preview"
	)
	_check(
		FileAccess.get_file_as_string(target) == "project file",
		"Existing scene replaced"
	)
	wire["entry"] = ""
	_check(
		is_same(
			_PLANNER.preview(wire)["status"],
			"manual"
		),
		"No guessed entry"
	)
	extra["id"] = "race"
	var race: Dictionary = _PLANNER.apply(
		_PLANNER.preview(extra),
		_compete
	)
	_check(
		is_same(
			race["status"],
			"write_failed"
		),
		"Last moment conflict"
	)
	var collision: String = "res://features/game/scripts/race.gd"
	_check(
		FileAccess.get_file_as_string(collision) == "# owned by concurrent writer",
		"Overwritten concurrent file"
	)
	_check(
		not FileAccess.file_exists("res://features/game/scenes/race.tscn"),
		"Published after conflict"
	)
	extra["id"] = "drift"
	var drift: Dictionary = _PLANNER.apply(
		_PLANNER.preview(extra),
		_replace_after_publish
	)
	var written: Array = drift["written"]
	_check(
		is_same(
			drift["status"],
			"import_failed"
		),
		"Changed content must block verification"
	)
	_check(
		written.size() == 2,
		"Report the published files"
	)
	_check(
		FileAccess.get_file_as_string("res://features/game/scripts/drift.gd") == "# later project edit",
		"No rollback over a concurrent edit"
	)
	if _failed:
		quit(5)
		return
	var scene: String = ProjectSettings.get_setting("application/run/main_scene")
	_check(
		change_scene_to_file(scene) == OK,
		"Boot scene"
	)
	for index: int in 300:
		await process_frame
		if current_scene == null or not current_scene.has_node("Feature"):
			continue
		var button: Button = current_scene.get_node("Feature") as Button
		_check(
			button != null and button.text == "0",
			"Initial interaction"
		)
		button.grab_focus()
		for pressed: bool in [true, false]:
			var event: InputEventAction = InputEventAction.new()
			event.action = &"ui_accept"
			event.pressed = pressed
			root.push_input(event, true)
			await process_frame
		_check(
			button.text == "1",
			"0 to 1"
		)
		if not _failed:
			print("GF_MODULE_SCAFFOLD_OK ", _checks)
			quit()
			return
		break
	quit(6)
