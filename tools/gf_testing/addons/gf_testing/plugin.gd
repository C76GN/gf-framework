@tool
extends EditorPlugin


func _enter_tree() -> void:
	add_tool_menu_item("Run GF Testing", _start)


func _exit_tree() -> void:
	remove_tool_menu_item("Run GF Testing")


func _start() -> void:
	var python: String = OS.get_environment("GF_TESTING_PYTHON")
	if python.is_empty():
		python = "python" if OS.get_name() == "Windows" else "python3"
	var pid: int = OS.create_process(python, [
		"-m", "gf_testing", "run", "--project", ProjectSettings.globalize_path("res://"),
		"--godot", OS.get_executable_path(), "--display",
	], true)
	if pid <= 0:
		push_error("GF Testing requires Python on PATH or GF_TESTING_PYTHON")
	else:
		print("GF Testing host started, PID ", pid, ". Reports in .godot/gf-testing")
