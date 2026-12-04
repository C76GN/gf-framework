# 在独立 Godot 进程中建立并保存输入资源，编辑器下一次启动时只接收磁盘文件。
extends SceneTree

const IDENTITY = preload("res://addons/gf/kernel/editor/workspace/gf_resource_script_identity.gd")


func _initialize() -> void:
	for kind: String in ["context", "plain"]:
		if not _save_sample(kind):
			printerr("Failed to prepare local inheritance sample: " + kind)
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
	var script: GDScript = ResourceLoader.load(script_path, "GDScript") as GDScript
	if script == null or not script.can_instantiate():
		return false
	var resource: Resource = script.new()
	if (resource is GFInputContext) != expected:
		return false
	if resource is GFInputContext:
		var context: GFInputContext = resource
		context.context_id = &"local_input_sample"
	var path: String = "res://input_sample_%s.tres" % kind
	return ResourceSaver.save(resource, path) == OK and IDENTITY.matches(
		path,
		"Resource",
		["GFInputContext"]
	) == expected
