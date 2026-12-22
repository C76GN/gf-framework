@tool

# 只从本工具和已安装的 GF 内核复制基础文件，不读取项目业务目录。
extends RefCounted


# --- 常量 ---

## 角色到目录的固定映射。
## [br]
## @api framework_internal
## [br]
## @schema ROLES: Dictionary，键为角色名 String，值为模块内目录 String。
const ROLES: Dictionary = {
	"model": "models",
	"system": "systems",
	"command": "commands",
}

## GF 的安装根。
## [br]
## @api private
const _GF: String = "addons/gf"

## 只携带创建器与内核使用的插件文件。
## [br]
## @api private
const _PLUGIN: PackedStringArray = [
	"plugin.cfg",
	"plugin.gd",
	"plugin.gd.uid",
	"LICENSE.md",
	"icon.png",
	"editor_text_catalogs.json",
	"editor_extension_text.json",
	"gf_builtin_tool_contributions.json",
]


# --- 框架内部方法 ---

## 获取一次创建的文件清单。模板缺失时不返回部分结果。
## [br]
## @api framework_internal
## [br]
## @param kind: project、module 或一种脚本角色。
## [br]
## @param name: 模块或功能的本地名称。
## [br]
## @return 以创建目录为基准的文件内容。
## [br]
## @schema return: Dictionary，键是相对路径 String，值是 PackedByteArray，空字典表示源文件不完整。
static func files(kind: String, name: String) -> Dictionary:
	var result: Dictionary = {}
	var templates: Dictionary = {}
	if kind == "project":
		for file: String in _PLUGIN:
			if not _copy_source(
				result,
				_GF.path_join(file)
			):
				return {}
		for folder: String in ["kernel", "tools/project_bootstrap"]:
			if not _include_folder(
				result,
				_GF.path_join(folder)
			):
				return {}
		templates = {
			"app/main.gd": "main.gd",
			"app/main.tscn": "main.tscn",
			"README.md": "README.md",
			"project.godot": "project.godot",
		}
		result["modules/.gitkeep"] = PackedByteArray()
		result["shared/.gitkeep"] = PackedByteArray()
	elif kind == "module":
		templates[name.path_join("entry.gd")] = "entry.gd"
		for folder: String in ROLES.values():
			result[name.path_join(folder).path_join(".gitkeep")] = PackedByteArray()
	elif ROLES.has(kind):
		var script_path: String = str(ROLES[kind]).path_join(name + "_" + kind + ".gd")
		templates[script_path] = kind + ".gd"
	for target: String in templates:
		var template: String = "res://addons/gf/tools/project_bootstrap/templates/%s.txt" % templates[target]
		var content: PackedByteArray = FileAccess.get_file_as_bytes(template)
		if content.is_empty():
			return {}
		result[target] = content
	return result


## 在发布清单里逐项核对新工程自身的启动设置。不能通过宿主缓存或磁盘中的其他文件补齐。
## [br]
## @api framework_internal
## [br]
## @param payload: 即将发布的工程文件。
## [br]
## @schema payload: Dictionary，键是相对路径 String，值是 PackedByteArray。
## [br]
## @return 缺失的资源路径或配置项，全部就绪时为空。
static func startup_issue(payload: Dictionary) -> String:
	var config: ConfigFile = ConfigFile.new()
	var raw: PackedByteArray = payload.get(
		"project.godot",
		PackedByteArray()
	)
	if raw.is_empty() or config.parse(raw.get_string_from_utf8()) != OK:
		return "project.godot"
	var main: Variant = config.get_value(
		"application",
		"run/main_scene",
		""
	)
	if not main is String or str(main).is_empty():
		return "application/run/main_scene"
	var required: PackedStringArray = [str(main)]
	if not config.has_section_key("autoload", "Gf"):
		return "autoload/Gf"
	for key: String in config.get_section_keys("autoload"):
		var entry: Variant = config.get_value("autoload", key)
		if not entry is String:
			return "autoload/" + key
		var autoload: String = entry
		if key == "Gf" and not autoload.begins_with("*"):
			return "autoload/Gf"
		var _added: bool = required.append(autoload.trim_prefix("*"))
	var plugins: Variant = config.get_value(
		"editor_plugins",
		"enabled",
		PackedStringArray()
	)
	if not plugins is PackedStringArray or "res://addons/gf/plugin.cfg" not in plugins:
		return "editor_plugins/enabled"
	var enabled: PackedStringArray = plugins
	required.append_array(enabled)
	for resource_path: String in required:
		var path: String = resource_path.trim_prefix("res://")
		var content: PackedByteArray = payload.get(
			path,
			PackedByteArray()
		)
		if not resource_path.begins_with("res://") or content.is_empty():
			return resource_path if not resource_path.is_empty() else "project.godot"
	return ""


# --- 私有/辅助方法 ---

## 只接收内核和创建器的发行文件，拒绝沿链接带出其他目录。
## [br]
## @api private
static func _include_folder(result: Dictionary, folder: String) -> bool:
	var path: String = "res://" + folder
	var directory: DirAccess = DirAccess.open(path)
	if directory == null or directory.is_link(path):
		return false
	for file: String in directory.get_files():
		if (
			file.get_extension() in ["gd", "json"]
			or file.ends_with(".gd.uid")
			or (
				folder.ends_with("/templates")
				and file.ends_with(".txt")
			)
		):
			if directory.is_link(file) or not _copy_source(
				result,
				folder.path_join(file)
			):
				return false
	for child: String in directory.get_directories():
		if directory.is_link(child) or not _include_folder(
			result,
			folder.path_join(child)
		):
			return false
	return true


## 读取安装文件的原始字节，包括图标和脚本 UID。
## [br]
## @api private
static func _copy_source(result: Dictionary, path: String) -> bool:
	var source: String = "res://" + path
	var directory: DirAccess = DirAccess.open(source.get_base_dir())
	if directory == null or directory.is_link(source.get_file()):
		return false
	var content: PackedByteArray = FileAccess.get_file_as_bytes(source)
	if content.is_empty():
		return false
	result[path] = content
	return true
