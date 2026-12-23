# 仅在临时副本中观察 Godot 自己选择的启动场景和真实按钮交互。
extends Node


# --- Godot 回调方法 ---

func _ready() -> void:
	_observe.call_deferred()


# --- 私有/辅助方法 ---

func _observe() -> void:
	if OS.get_environment("GF_STARTER") == "empty":
		for frame: int in 120:
			await get_tree().process_frame
			var root: Node = get_tree().current_scene
			if (
				root != null
				and root.scene_file_path == "res://app/main.tscn"
				and root.get_class() == "Node"
				and root.get_child_count() == 0
				and Gf.has_architecture()
				and Gf.get_architecture().is_inited()
			):
				print("GF_PROJECT_BOOTSTRAP_RUNTIME_SMOKE_OK empty initialized")
				get_tree().quit()
				return
		push_error("GF_PROJECT_BOOTSTRAP_RUNTIME_SMOKE_FAILED empty")
		get_tree().quit(1)
		return
	for path: String in [
		"res://modules/game/entry.gd",
		"res://modules/game/models/score_model.gd",
		"res://modules/game/systems/score_system.gd",
		"res://modules/game/commands/score_command.gd",
	]:
		var script: Script = load(path) as Script
		if script == null or not script.can_instantiate():
			push_error("GF_PROJECT_BOOTSTRAP_RUNTIME_SMOKE_FAILED " + path)
			get_tree().quit(1)
			return
	for frame: int in 120:
		await get_tree().process_frame
		var button: Button = get_tree().current_scene as Button
		if button == null or button.disabled:
			continue
		if button.scene_file_path != "res://app/main.tscn" or button.text != "0":
			break
		button.grab_focus()
		for down: bool in [true, false]:
			var event: InputEventAction = InputEventAction.new()
			event.action = &"ui_accept"
			event.pressed = down
			get_viewport().push_input(event)
			await get_tree().process_frame
		if button.text == "1":
			print("GF_PROJECT_BOOTSTRAP_RUNTIME_SMOKE_OK 0 -> 1")
			get_tree().quit()
			return
		break
	push_error("GF_PROJECT_BOOTSTRAP_RUNTIME_SMOKE_FAILED")
	get_tree().quit(1)
