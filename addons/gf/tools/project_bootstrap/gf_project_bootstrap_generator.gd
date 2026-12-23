@tool

# 创建器只产生新文件。项目代码、启动设置和装配顺序始终由项目持有。
extends RefCounted


# --- 常量 ---

## 固定模板。
## [br]
## @api private
const _TEMPLATES = preload("res://addons/gf/tools/project_bootstrap/gf_project_bootstrap_templates.gd")

## 排他发布器。
## [br]
## @api private
const _PUBLISHER = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_publisher.gd")


# --- 框架内部方法 ---

## 只在当前项目已经存在的模块目录新增一个脚本。
## [br]
## @api framework_internal
## [br]
## @param kind: module、model、system 或 command。
## [br]
## @param directory: 已明确选中的模块目录的 res:// 路径。
## [br]
## @param name: 创建入口必须留空。创建角色时传入功能名。
## [br]
## @return 成功时指出实际脚本，失败时指出冲突位置。
## [br]
## @schema return: Dictionary，含 ok:bool、status:String、path:String、retained:Array[String]。
static func create(
	kind: String,
	directory: String,
	name: String = ""
) -> Dictionary:
	var host: String = ProjectSettings.globalize_path("res://").replace("\\", "/").trim_suffix("/")
	var target: String = directory.replace("\\", "/").trim_suffix("/")
	var script_path: String = _TEMPLATES.ENTRY
	if kind == "module":
		# 拒绝旧版的“父目录 + 名称”。不能把旧调用的父目录当成用户选中的模块。
		if not name.is_empty():
			return _failure("invalid", name)
	else:
		if not _TEMPLATES.ROLES.has(kind):
			return _failure("invalid", kind)
		if not _PUBLISHER.valid_name(name) or RegEx.create_from_string("^[a-z][a-z0-9_]*\\z").search(name) == null:
			return _failure("invalid", name)
		script_path = str(_TEMPLATES.ROLES[kind]).path_join(name + "_" + kind + ".gd")
	if not target.begins_with("res://"):
		return _failure("invalid", target)
	var relative: String = target.trim_prefix("res://")
	if relative.get_slice("/", 0).to_lower() == "addons" or relative.is_empty():
		return _failure("invalid", target)
	for part: String in relative.split("/"):
		if not _PUBLISHER.valid_name(part) or part.begins_with("."):
			return _failure("invalid", target)
	return _PUBLISHER.publish(
		host,
		relative,
		script_path,
		_TEMPLATES.script_bytes(kind)
	)


# --- 私有/辅助方法 ---

## 输入不合法时不会发起发布。
## [br]
## @api private
static func _failure(status: String, path: String) -> Dictionary:
	return {
		"ok": false,
		"status": status,
		"path": path,
		"retained": [],
	}
