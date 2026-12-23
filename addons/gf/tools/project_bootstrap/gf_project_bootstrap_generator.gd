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

## 在空目录创建独立工程，或只向当前项目增加模块、角色脚本。
## [br]
## @api framework_internal
## [br]
## @param kind: project、module、model、system 或 command。
## [br]
## @param directory: 外部绝对空目录、模块父目录或已有模块的 res:// 路径。
## [br]
## @param name: 模块名或功能名。新工程不使用此参数。
## [br]
## @param starter: 独立项目启动模板，counter 或 empty。
## [br]
## @return 成功时指出入口文件，失败时指出冲突位置。
## [br]
## @schema return: Dictionary，含 ok:bool、status:String、path:String、retained:Array[String]。
static func create(
	kind: String,
	directory: String,
	name: String = "",
	starter: String = "counter"
) -> Dictionary:
	var host: String = ProjectSettings.globalize_path("res://").replace("\\", "/").trim_suffix("/")
	var target: String = directory.replace("\\", "/").trim_suffix("/")
	if kind == "project":
		if not _empty_external_directory(target, host):
			return _failure("empty_required", target)
		var project_files: Dictionary = _TEMPLATES.files(
			kind,
			"",
			starter
		)
		var missing: String = _TEMPLATES.startup_issue(project_files)
		if not missing.is_empty():
			return _failure("missing_source", missing)
		return _PUBLISHER.publish(target, project_files)
	if kind != "module" and not _TEMPLATES.ROLES.has(kind):
		return _failure("invalid", kind)
	if not _PUBLISHER.valid_name(name) or RegEx.create_from_string("^[a-z][a-z0-9_]*\\z").search(name) == null:
		return _failure("invalid", name)
	if not target.begins_with("res://"):
		return _failure("invalid", target)
	var relative: String = target.trim_prefix("res://")
	if relative.get_slice("/", 0).to_lower() == "addons" or relative.is_empty():
		return _failure("invalid", target)
	for part: String in relative.split("/"):
		if not _PUBLISHER.valid_name(part) or part.begins_with("."):
			return _failure("invalid", target)
	if kind != "module" and not DirAccess.dir_exists_absolute(target):
		return _failure("module_required", target)
	var sources: Dictionary = _TEMPLATES.files(kind, name)
	var files: Dictionary = {}
	for path: String in sources:
		files[relative.path_join(path)] = sources[path]
	var exclusive: String = relative.path_join(name) if kind == "module" else ""
	return _PUBLISHER.publish(
		host,
		files,
		exclusive
	)


# --- 私有/辅助方法 ---

## 仅接受宿主目录之外已存在的空目录，包括隐藏条目在内。拒绝链接路径。
## [br]
## @api private
static func _empty_external_directory(path: String, host: String) -> bool:
	if (
		not path.is_absolute_path()
		or path.contains("://")
		or path != path.simplify_path()
	):
		return false
	var directory: DirAccess = DirAccess.open(path)
	if directory == null:
		return false
	var current: String = path
	while current != current.get_base_dir():
		if directory.is_link(current) or directory.is_equivalent(current, host):
			return false
		current = current.get_base_dir()
	directory.include_hidden = true
	directory.include_navigational = false
	if directory.list_dir_begin() != OK:
		return false
	var empty: bool = directory.get_next().is_empty()
	directory.list_dir_end()
	return empty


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
