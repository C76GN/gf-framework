# 在独立 Godot 进程中建立并保存输入资源，编辑器下一次启动时只接收磁盘文件。
extends SceneTree

const IDENTITY = preload("res://addons/gf/kernel/editor/workspace/gf_resource_script_identity.gd")


func _initialize() -> void:
	for kind: String in [
		"context",
		"plain",
		"indirect_context",
		"indirect_plain",
	]:
		if not _save_sample(kind):
			printerr("Failed to prepare local inheritance sample: " + kind)
			quit(1)
			return
	for form: String in [
		"single",
		"continued",
		"crlf",
		"semicolon",
		"tool_inline",
		"statement_tail",
		"plain_resource",
		"path_quoted",
		"path_raw",
		"path_raw_backslash",
		"path_raw_preload",
		"path_escaped",
	]:
		if not _save_declaration_sample(form):
			printerr("Failed to prepare inheritance sample: " + form)
			quit(1)
			return
	for sample: String in [
		"control",
		"null_first",
		"null_last",
	]:
		if not _save_checked(
			"res://GFInputContext_sample.gd",
			"res://binary_script_" + sample,
			["res"],
			true,
			IDENTITY.MatchResult.MATCH
		):
			printerr("Failed to save binary script sample: " + sample)
			quit(1)
			return
	quit()


func _save_sample(kind: String) -> bool:
	var directory: String = "res://local_input_sources/" + kind
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return false
	var expected: bool = kind.ends_with("context")
	var passive: IDENTITY.MatchResult = IDENTITY.MatchResult.MATCH if expected else IDENTITY.MatchResult.MISMATCH
	var base: String = "输入样例基类" if expected else "普通样例基类"
	var parent: FileAccess = FileAccess.open(
		directory.path_join("parent.gd"),
		FileAccess.WRITE
	)
	if parent == null or not parent.store_string("@tool\nextends %s\n" % base):
		return false
	parent.close()
	var types: FileAccess = FileAccess.open(
		directory.path_join("context_types.gd"),
		FileAccess.WRITE
	)
	var family: String = '@tool\nextends RefCounted; const 父类 = preload("parent.gd")\n\nclass ReviewBaseContext extends 父类:\n\tpass\n\nclass 派生类e\u0301 extends ReviewBaseContext:\n\tpass\n'
	if kind.begins_with("indirect_"):
		family = family.replace('const 父类 = preload("parent.gd")', 'const SCRIPT_PATH = "parent.gd"\nconst 父类 = preload(SCRIPT_PATH)')
		passive = IDENTITY.MatchResult.UNKNOWN
	if types == null or not types.store_string(family):
		return false
	types.close()
	var script_path: String = directory.path_join("context.gd")
	var child: FileAccess = FileAccess.open(script_path, FileAccess.WRITE)
	if child == null or not child.store_string('@tool\nextends "context_types.gd".派生类e\u0301\n'):
		return false
	child.close()
	return _save_checked(
		script_path,
		"res://input_sample_%s" % kind,
		["tres", "res"],
		expected,
		passive
	)


func _save_declaration_sample(form: String) -> bool:
	var source: String = "# The next declaration is outside this comment. \\\n@tool extends \\\n    GFInputContext; const VALUE = 1\n"
	if form == "single":
		source = "@tool\nextends GFInputContext\n"
	elif form == "semicolon":
		source = "extends GFInputContext;\n"
	elif form == "tool_inline":
		source = "@tool extends GFInputContext\n"
	elif form == "statement_tail":
		source = "extends GFInputContext; const VALUE = 1\n"
	elif form == "plain_resource":
		source = "@tool\nextends \\\n    Resource\nconst EXAMPLE = \"\"\"\nextends \\\n    GFInputContext\n\"\"\"\n"
	elif form == "crlf":
		source = source.replace("\n", "\r\n")
	elif form == "path_quoted":
		source = '@tool\nextends "res://addons/gf/standard/input/mapping/gf_input_context.gd"\n'
	elif form == "path_raw":
		source = '@tool\nextends r"res://addons/gf/standard/input/mapping/gf_input_context.gd"\n'
	elif form == "path_raw_backslash":
		source = "@tool\nextends r'.\\tool_inline.gd'\n"
	elif form == "path_raw_preload":
		# 4.8 不允许文件顶层通过本文件的常量继承。子类仍须解析带反斜杠的原始 preload 路径。
		var family: FileAccess = FileAccess.open("res://local_input_sources/raw_parent.gd", FileAccess.WRITE)
		var parent_source: String = "@tool\nextends RefCounted\nconst Base = preload(r'.\\tool_inline.gd')\nclass Context extends Base:\n\tpass\n"
		if family == null or not family.store_string(parent_source):
			return false
		family.close()
		source = '@tool\nextends "raw_parent.gd".Context\n'
	elif form == "path_escaped":
		source = '@tool\nextends "res://addons/gf/standard/input/mapping/gf_input_\\u0063ontext.gd"\n'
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
		form != "plain_resource",
		IDENTITY.MatchResult.MISMATCH if form == "plain_resource" else IDENTITY.MatchResult.MATCH,
		not form.begins_with("path_")
	)


func _save_checked(
	script_path: String,
	base_path: String,
	formats: Array[String],
	expected: bool,
	passive: IDENTITY.MatchResult,
	rewrite_saved_text: bool = true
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
		if ResourceSaver.save(resource, path) != OK:
			return false
		if (
			rewrite_saved_text
			and extension == "tres"
			and passive != IDENTITY.MatchResult.UNKNOWN
		):
			var saved: String = FileAccess.get_file_as_string(path)
			if not saved.contains("[resource]\n") or not saved.contains("\nscript = "):
				return false
			var rewritten: String = saved.replace("[resource]\n", "[resource] ; input settings\n")
			rewritten = rewritten.replace("\nscript = ", '\n"scr\\u0069pt" = ')
			if base_path == "res://input_sample_context":
				rewritten = rewritten.replace("[resource] ; input settings\n", '[ext_resource type="Script" path="res://addons/gf/standard/input/mapping/gf_input_mapping.gd" id="earlier"]\n\n[resource] ; input settings\nscript = ExtResource("earlier")\n')
			var output: FileAccess = FileAccess.open(path, FileAccess.WRITE)
			if output == null or not output.store_string(rewritten):
				return false
			output.close()
		if IDENTITY.classify(
			path,
			"Resource",
			["GFInputContext"]
		) != passive:
			return false
	return true
