# 只在测试工程中作为 AutoLoad 存在。由运行时正常加载主场景，不替代 Boot。
extends Node


# --- Godot 回调方法 ---

func _ready() -> void:
	_verify.call_deferred()


# --- 私有/辅助方法 ---

func _verify() -> void:
	var tree: SceneTree = get_tree()
	var project: String = ProjectSettings.globalize_path("res://").simplify_path().trim_suffix("/")
	if OS.get_environment("GF_SCAFFOLD_PANEL_ROOT") != project:
		tree.quit(2)
		return
	if tree.current_scene == null or tree.current_scene.scene_file_path != "res://app/boot/boot.tscn":
		tree.quit(7)
		return
	var events: Array[InputEvent] = InputMap.action_get_events("scaffold_jump")
	if (
		events.size() != 1
		or not events[0] is InputEventKey
		or (events[0] as InputEventKey).keycode != KEY_SPACE
	):
		tree.quit(3)
		return
	var target: String = OS.get_environment("GF_SCAFFOLD_COMPOSITION")
	var scene: PackedScene = load(target) as PackedScene
	if scene == null:
		tree.quit(5)
		return
	var assembled: Node = scene.instantiate()
	if (
		assembled == null
		or assembled.get_child_count() != 1
		or not assembled.get_node_or_null("Feature") is Button
	):
		tree.quit(6)
		return
	assembled.free()
	for frame: int in 300:
		await tree.process_frame
		if tree.current_scene == null or not tree.current_scene.has_node("Feature"):
			continue
		if tree.current_scene.scene_file_path != "res://app/boot/main.tscn":
			break
		var button: Button = tree.current_scene.get_node("Feature") as Button
		if button == null or button.text != "0":
			break
		button.grab_focus()
		for pressed: bool in [true, false]:
			var event: InputEventAction = InputEventAction.new()
			event.action = &"ui_accept"
			event.pressed = pressed
			tree.root.push_input(event, true)
			await tree.process_frame
		if button.text == "1":
			print("GF_MODULE_RESTART_OK 0 -> 1")
			tree.quit()
			return
		break
	tree.quit(4)
