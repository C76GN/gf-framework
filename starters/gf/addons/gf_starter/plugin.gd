@tool

# This editor plugin belongs to the blank project only. It is not installed with GF.
extends EditorPlugin


# --- 常量 ---

const _PENDING: String = "gf_starter/initialize_user_directory"
const _DIRECTORY: String = "application/config/custom_user_dir_name"


# --- Godot 回调方法 ---

func _enter_tree() -> void:
	if not ProjectSettings.get_setting(_PENDING, false):
		return
	var directory: String = ProjectSettings.get_setting(_DIRECTORY, "")
	if directory.is_empty():
		var random_bytes: PackedByteArray = Crypto.new().generate_random_bytes(16)
		if random_bytes.size() != 16:
			push_error("GF Starter could not allocate a save directory.")
			return
		ProjectSettings.set_setting(
			_DIRECTORY,
			"gf_" + random_bytes.hex_encode()
		)
	ProjectSettings.clear(_PENDING)
	if ProjectSettings.save() != OK:
		ProjectSettings.set_setting(_PENDING, true)
		ProjectSettings.set_setting(_DIRECTORY, directory)
		push_error("GF Starter could not save the user directory. Check project.godot and reopen the project.")
