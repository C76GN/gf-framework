@tool

# 模块和角色只读取各自的固定脚本模板，不从当前工程收集发行文件。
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

## 模块脚本与只读接入示例的发行内容，按 LF 换行核对。
## [br]
## @api private
## [br]
## @schema _DIGESTS: Dictionary，键为模板文件名 String，值为 SHA-256 摘要 String。
const _DIGESTS: Dictionary = {
	"entry.gd": "e91b8f7208accbfc1f669678f0615fdf14e38e8685a31132d30df57ac22322f7",
	"model.gd": "042eca2a28dc8447e3c1515d69c9783a09ea3166cd7741e8364e7108710a9b17",
	"system.gd": "7a432319dc95bc27f0a8b0de16869977954d910bf790de113cde8018fc50202a",
	"command.gd": "6bd26b32d61b252d7b85668b3f020575e672902b858c4ebcbe1eeee5d3eb986d",
	"empty.gd": "f9e64b11c8f8625744832d13db9d919a324932f8b03af14692a2b06c690eadf0",
}

## 模板在工程内的相对位置。
## [br]
## @api private
const _DIRECTORY: String = "addons/gf/tools/project_bootstrap/templates"


# --- 框架内部方法 ---

## 为一个模块或一个角色准备新文件。
## [br]
## @api framework_internal
## [br]
## @param kind: module 或一种脚本角色。
## [br]
## @param name: 已校验的模块或功能名。
## [br]
## @return 相对路径与文件内容，输入或模板无效时返回空字典。
## [br]
## @schema return: Dictionary，键为相对路径 String，值为 PackedByteArray。
static func files(kind: String, name: String) -> Dictionary:
	if kind == "module":
		var entry: PackedByteArray = _read_template("entry.gd")
		if entry.is_empty():
			return {}
		var result: Dictionary = { name.path_join("entry.gd"): entry }
		for folder: String in ROLES.values():
			result[name.path_join(folder).path_join(".gitkeep")] = PackedByteArray()
		return result
	if not ROLES.has(kind):
		return {}
	var content: PackedByteArray = _read_template(kind + ".gd")
	if content.is_empty():
		return {}
	var path: String = str(ROLES[kind]).path_join(name + "_" + kind + ".gd")
	return { path: content }


## 已有项目可直接查看独立工程的空启动示例，不生成任何文件。
## [br]
## @api framework_internal
## [br]
## @return 已核对的启动脚本文本，缺失或被修改时为空。
static func integration_example() -> String:
	return _read_template("empty.gd").get_string_from_utf8()


# --- 私有/辅助方法 ---

## 只从工具内的模板目录读取，内容变化时拒绝使用。
## [br]
## @api private
static func _read_template(file: String) -> PackedByteArray:
	var content: PackedByteArray = _read_source(_DIRECTORY.path_join(file + ".txt"))
	var source: String = content.get_string_from_utf8()
	if source.to_utf8_buffer() != content or source.replace("\r\n", "\n").sha256_text() != _DIGESTS[file]:
		return PackedByteArray()
	return content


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
