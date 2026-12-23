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

## 固定的编辑器插件入口。发行清单与启动核验使用同一相对路径。
## [br]
## @api private
const _PLUGIN_ENTRY: String = "plugin.gd"

## 经发行验收的文件清单。创建器不遍历宿主安装目录。
## [br]
## @api private
const _MANIFEST: String = "addons/gf/tools/project_bootstrap/starter_manifest.json"

## 由 tools/gf_starter_manifest.py 固定。计算本脚本自身摘要时只将此值归零。
## [br]
## @api private
const _MANIFEST_SHA256: String = "9a4b0d40275a675696414351069f698457eb4a7d01a3358287d3e775b6757e94"

## 仅新工程创建时替换。显示名和磁盘路径不参与持久存档身份。
## [br]
## @api private
const _USER_DIRECTORY: String = "__GF_USER_DIRECTORY__"

## 模板在工程内的相对位置。
## [br]
## @api private
const _DIRECTORY: String = "addons/gf/tools/project_bootstrap/templates"


# --- 框架内部方法 ---

## 读取本次所需的发行文件。独立工程保留缺失位置，交给 startup_issue 在发布前统一诊断。
## [br]
## @api framework_internal
## [br]
## @param kind: project、module 或一种脚本角色。
## [br]
## @param name: 模块或功能的本地名称。
## [br]
## @param starter: 新工程的启动模板，counter 或 empty。
## [br]
## @return 以创建目录为基准的文件内容。
## [br]
## @schema return: Dictionary，键是相对路径 String，值是 PackedByteArray，工程输入中空内容表示缺失，角色或模块模板不完整时返回空字典。
static func files(
	kind: String,
	name: String,
	starter: String = "counter"
) -> Dictionary:
	var result: Dictionary = {}
	var templates: Dictionary = {}
	if kind == "project":
		if starter not in ["counter", "empty"]:
			return {}
		var main: String = "main" if starter == "counter" else "empty"
		var manifest: PackedByteArray = _read_source(_MANIFEST)
		result[_MANIFEST] = manifest
		var entries: Dictionary = _verified_manifest(manifest)
		if entries.is_empty():
			return result
		for file: String in entries:
			var path: String = _GF.path_join(file)
			result[path] = _read_source(path)
		templates = {
			"app/main.gd": main + ".gd",
			"app/main.tscn": main + ".tscn",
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
		var template: String = templates[target]
		if kind == "project":
			var source: PackedByteArray = result.get(
				_DIRECTORY.path_join(template + ".txt"),
				PackedByteArray()
			)
			if target == "project.godot":
				var identity: String = "gf_" + Crypto.new().generate_random_bytes(16).hex_encode()
				result[target] = _project_settings(source, identity)
			else:
				result[target] = source
		else:
			var content: PackedByteArray = _read_template(template)
			if content.is_empty():
				return {}
			result[target] = content
	return result


## 已有项目可直接查看独立工程的空启动示例，不生成任何文件。
## [br]
## @api framework_internal
## [br]
## @return 已核对的启动脚本文本，缺失或被修改时为空。
static func integration_example() -> String:
	return _read_template("empty.gd").get_string_from_utf8()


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
	var manifest: PackedByteArray = payload.get(
		_MANIFEST,
		PackedByteArray()
	)
	var entries: Dictionary = _verified_manifest(manifest)
	if entries.is_empty():
		return "res://" + _MANIFEST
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
	for descriptor: String in enabled:
		var issue: String = _plugin_issue(payload, descriptor)
		if not issue.is_empty():
			return issue
	for resource_path: String in required:
		var path: String = resource_path.trim_prefix("res://")
		var content: PackedByteArray = payload.get(
			path,
			PackedByteArray()
		)
		if not resource_path.begins_with("res://") or content.is_empty():
			return resource_path if not resource_path.is_empty() else "project.godot"
	var identity: Variant = config.get_value(
		"application",
		"config/custom_user_dir_name",
		""
	)
	var template: PackedByteArray = payload.get(
		_DIRECTORY.path_join("project.godot.txt"),
		PackedByteArray()
	)
	if (
		not identity is String
		or not is_same(
			config.get_value(
				"application",
				"config/use_custom_user_dir",
				false
			),
			true
		)
		or raw != _project_settings(
			template,
			str(identity)
		)
	):
		return "project.godot"
	for file: String in entries:
		var path: String = _GF.path_join(file)
		var content: PackedByteArray = payload.get(
			path,
			PackedByteArray()
		)
		if not _matches_release(
			path,
			content,
			entries
		):
			return "project.godot" if path == _DIRECTORY.path_join("project.godot.txt") else "res://" + path
	return ""


# --- 私有/辅助方法 ---

## 插件描述文件与其脚本属于同一份发布快照，不向宿主查找替代入口。
## [br]
## @api private
static func _plugin_issue(payload: Dictionary, descriptor: String) -> String:
	var config: ConfigFile = ConfigFile.new()
	var bytes: PackedByteArray = payload.get(
		descriptor.trim_prefix("res://"),
		PackedByteArray()
	)
	if (
		not descriptor.begins_with("res://")
		or bytes.is_empty()
		or config.parse(bytes.get_string_from_utf8()) != OK
	):
		return descriptor if not descriptor.is_empty() else "editor_plugins/enabled"
	var entry: Variant = config.get_value(
		"plugin",
		"script",
		""
	)
	if not entry is String or str(entry).is_empty():
		return descriptor
	var script_path: String = descriptor.get_base_dir().path_join(str(entry))
	var script: PackedByteArray = payload.get(
		script_path.trim_prefix("res://"),
		PackedByteArray()
	)
	if entry != _PLUGIN_ENTRY or script.is_empty():
		return script_path
	return ""


## 使用同一固定模板生成和核对配置。只允许一个本地目录名发生变化。
## [br]
## @api private
static func _project_settings(source: PackedByteArray, identity: String) -> PackedByteArray:
	if RegEx.create_from_string("^gf_[0-9a-f]{32}\\z").search(identity) == null:
		return PackedByteArray()
	return source.get_string_from_utf8().replace(_USER_DIRECTORY, identity).to_utf8_buffer()


## 先验证清单自身，再使用其中的相对路径。禁止从正在运行的宿主重新推导清单。
## [br]
## @api private
static func _verified_manifest(raw: PackedByteArray) -> Dictionary:
	var text: String = raw.get_string_from_utf8()
	if text.to_utf8_buffer() != raw or text.replace("\r\n", "\n").sha256_text() != _MANIFEST_SHA256:
		return {}
	var entries: Variant = JSON.parse_string(text)
	return entries if entries is Dictionary else {}


## 摘要仅覆盖实际将要复制的字节。允许文本的 CRLF 检出差异，图标按二进制处理。
## [br]
## @api private
static func _matches_release(
	path: String,
	content: PackedByteArray,
	entries: Dictionary
) -> bool:
	if content.is_empty():
		return false
	var expected: String = entries.get(
		path.trim_prefix(_GF + "/"),
		""
	)
	if path == _GF.path_join("icon.png"):
		var hash_context: HashingContext = HashingContext.new()
		if hash_context.start(HashingContext.HASH_SHA256) != OK or hash_context.update(content) != OK:
			return false
		return hash_context.finish().hex_encode() == expected
	var text: String = content.get_string_from_utf8()
	if text.to_utf8_buffer() != content:
		return false
	if path == _DIRECTORY.get_base_dir().path_join("gf_project_bootstrap_templates.gd"):
		var pin: String = 'const _MANIFEST_SHA256: String = "%s"' % _MANIFEST_SHA256
		if text.count(pin) != 1:
			return false
		text = text.replace(
			_MANIFEST_SHA256,
			"0".repeat(64)
		)
	return text.replace("\r\n", "\n").sha256_text() == expected


## 已有工程仅核对当前生成所需的模板，不要求项目内核与发行版本一致。
## [br]
## @api private
static func _read_template(file: String) -> PackedByteArray:
	var entries: Dictionary = _verified_manifest(_read_source(_MANIFEST))
	var path: String = _DIRECTORY.path_join(file + ".txt")
	var content: PackedByteArray = _read_source(path)
	return content if _matches_release(
		path,
		content,
		entries
	) else PackedByteArray()


## 逐级确认发行文件没有被链接、忽略标志或嵌套工程替换。
## [br]
## @api private
static func _read_source(path: String) -> PackedByteArray:
	var current: String = "res://"
	for part: String in path.split("/"):
		var directory: DirAccess = DirAccess.open(current)
		if directory == null or directory.is_link(part):
			return PackedByteArray()
		if directory.file_exists(".gdignore"):
			return PackedByteArray()
		if current != "res://" and directory.file_exists("project.godot"):
			return PackedByteArray()
		current = current.path_join(part)
	if not FileAccess.file_exists(current):
		return PackedByteArray()
	return FileAccess.get_file_as_bytes(current)
