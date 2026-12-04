# 在独立 Godot 进程中建立并保存输入资源，编辑器下一次启动时只接收磁盘文件。
extends SceneTree

const IDENTITY = preload("res://addons/gf/kernel/editor/workspace/gf_resource_script_identity.gd")


func _initialize() -> void:
	for kind: String in ["context", "plain"]:
		if not _save_sample(kind):
			printerr("Failed to prepare local inheritance sample: " + kind)
			quit(1)
			return
	for form: String in [
		"single",
		"continued",
		"crlf",
		"plain_resource",
	]:
		if not _save_continued_sample(form):
			printerr("Failed to prepare continuation sample: " + form)
			quit(1)
			return
	quit()


func _save_sample(kind: String) -> bool:
	var directory: String = "res://local_input_sources/" + kind
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return false
	var expected: bool = kind == "context"
	var base: String = "GFInputContext" if expected else "Resource"
	var types: FileAccess = FileAccess.open(
		directory.path_join("context_types.gd"),
		FileAccess.WRITE
	)
	if types == null or not types.store_string("@tool\nextends RefCounted\n\nclass ReviewBaseContext extends %s:\n\tpass\n\nclass ReviewDerivedContext extends ReviewBaseContext:\n\tpass\n" % base):
		return false
	types.close()
	var script_path: String = directory.path_join("context.gd")
	var child: FileAccess = FileAccess.open(script_path, FileAccess.WRITE)
	if child == null or not child.store_string('@tool\nextends "context_types.gd".ReviewDerivedContext\n'):
		return false
	child.close()
	return _save_checked(
		script_path,
		"res://input_sample_%s" % kind,
		["tres"],
		expected
	)


func _save_continued_sample(form: String) -> bool:
	var source: String = "@tool\n# The next declaration is outside this comment. \\\nextends \\\n    GFInputContext\n"
	if form == "single":
		source = "@tool\nextends GFInputContext\n"
	elif form == "plain_resource":
		source = "@tool\nextends \\\n    Resource\nconst EXAMPLE = \"\"\"\nextends \\\n    GFInputContext\n\"\"\"\n"
	elif form == "crlf":
		source = source.replace("\n", "\r\n")
	var base_path: String = "res://local_input_sources/" + form
	var script_path: String = base_path + ".gd"
	var file: FileAccess = FileAccess.open(script_path, FileAccess.WRITE)
	if file == null or not file.store_buffer(source.to_utf8_buffer()):
		return false
	file.close()
	return _save_checked(
		script_path,
		"res://input_sample_" + form,
		["tres", "res"],
		form != "plain_resource"
	)


func _save_checked(
	script_path: String,
	base_path: String,
	formats: Array[String],
	expected: bool
) -> bool:
	var script: GDScript = ResourceLoader.load(script_path, "GDScript") as GDScript
	if script == null or not script.can_instantiate():
		return false
	var resource: Resource = script.new()
	if (resource is GFInputContext) != expected:
		return false
	if resource is GFInputContext:
		var context: GFInputContext = resource
		context.context_id = StringName(base_path.get_file())
	for extension: String in formats:
		var path: String = base_path + "." + extension
		if ResourceSaver.save(resource, path) != OK or IDENTITY.matches(
			path,
			"Resource",
			["GFInputContext"]
		) != expected:
			return false
	return true
