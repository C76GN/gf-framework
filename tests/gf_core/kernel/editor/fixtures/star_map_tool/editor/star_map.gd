@tool
extends Control


func receive_workspace_resources(action_id: String, paths: PackedStringArray) -> Dictionary:
	if action_id != "inspect" or paths.size() != 1:
		return { "ok": false, "message": "Expected one scene." }
	set_meta(
		"inspected_scene",
		paths[0]
	)
	return { "ok": true, "message": paths[0] }
