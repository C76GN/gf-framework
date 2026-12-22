@tool

# 只发布新文件。由文件系统的硬链接创建操作排他占用最终名称。
extends RefCounted


# --- 常量 ---

## 声明与新建文件使用同一套跨平台名称约束。
## [br]
## @api private
const _IDENTITY = preload("res://addons/gf/tools/project_bootstrap/gf_scaffold_path_identity.gd")


# --- 框架内部方法 ---

## 校验渲染后的完整文件名（含扩展名）和父目录，保留对已有资源引用的原有支持。
## [br]
## @api framework_internal
## [br]
## @param path: 本次生成的实际目标路径。
## [br]
## @return 符合可移植路径规则且可安全写入时为 true。
static func safe_target(path: String) -> bool:
	return safe_path(path) and not _IDENTITY.ownership_key(path).is_empty()


## 按路径逐段拒绝链接与平台别名，允许尚未建立的项目子目录。
## [br]
## @api framework_internal
## [br]
## @param path: 待检查的项目资源绝对路径。
## [br]
## @return 路径可在项目业务目录中使用且无已知链接或别名风险时为 true。
static func safe_path(path: String) -> bool:
	if not path.begins_with("res://") or path.length() > 240:
		return false
	var parts: PackedStringArray = path.trim_prefix("res://").split("/")
	if parts[0].to_lower() in [
		"addons",
		".godot",
		".git",
	]:
		return false
	var parent: String = "res://"
	for part: String in parts:
		if (
			not part.is_valid_filename()
			or part in [".", ".."]
			or part != part.strip_edges()
			or part.ends_with(".")
			or part.contains("'")
		):
			return false
		var folder: DirAccess = DirAccess.open(parent)
		if folder != null and folder.is_link(part):
			return false
		parent = parent.path_join(part)
	return true


## 定位已被占用的目标名或本应为目录的普通文件。只检查，不建目录。
## [br]
## @api framework_internal
## [br]
## @param path: 已经校验的项目文件路径。
## [br]
## @return 实际冲突路径，无冲突返回空字符串。
static func conflict_at(path: String) -> String:
	if DirAccess.dir_exists_absolute(path):
		return path
	var current: String = path
	while current.begins_with("res://") and current != "res://":
		if FileAccess.file_exists(current):
			return current
		current = current.get_base_dir()
	return ""


## 按 v6 扫描器的跳过目录和 Godot 忽略标记检查目标的全部父目录。
## [br]
## @api framework_internal
## [br]
## @param path: 已经校验的项目文件路径。
## [br]
## @return 实际被排除的目录或标记文件路径，未被忽略返回空字符串。
static func ignored_at(path: String) -> String:
	var directory: String = path.get_base_dir()
	while directory.begins_with("res://"):
		if directory.get_file() in [
			".git",
			".godot",
			".import",
			"__pycache__",
			"node_modules",
		]:
			return directory
		var marker: String = directory.path_join(".gdignore")
		if FileAccess.file_exists(marker):
			return marker
		if directory == "res://":
			break
		directory = directory.get_base_dir()
	return ""


## 不回删已公开的路径，部分失败时交还准确的文件与暂存物清单。
## [br]
## @api framework_internal
## [br]
## @param files: 本次计划要新增的文件。
## [br]
## @schema files: Dictionary，键为 res:// 路径 String，值为渲染后的 UTF-8 文本 String。
## [br]
## @param hook: 每次发布前接收目标路径 String 的可选测试回调。生产调用留空。
## [br]
## @return 本次发布的结果。失败时保留已成功创建的内容。
## [br]
## @schema return: Dictionary，含 ok:bool、status:String、path:String、written:Array 和 retained:Array。后两项列出已发布及尚未清理的路径。
static func publish(files: Dictionary, hook: Callable = Callable()) -> Dictionary:
	var written: Array[String] = []
	var retained: Array[String] = []
	var report: Dictionary = {
		"ok": false,
		"status": "write_failed",
		"written": written,
		"retained": retained,
		"path": "",
	}
	for target: String in files:
		if not safe_target(target):
			report["path"] = target
			return report
	var tool: String = _link_tool()
	if tool.is_empty() or not FileAccess.file_exists(tool):
		report["status"] = "unsupported"
		return report
	for path: String in files:
		report["path"] = path
		if not safe_path(path):
			return report
		var folder: String = path.get_base_dir()
		if DirAccess.make_dir_recursive_absolute(folder) != OK or not safe_path(path):
			return report
		var temp: String = folder.path_join(".gf-stage-" + Crypto.new().generate_random_bytes(16).hex_encode())
		if DirAccess.make_dir_absolute(temp) != OK:
			return report
		var staged: String = temp.path_join("payload")
		var result: Error = _install(
			path,
			str(files[path]),
			staged,
			hook
		)
		if FileAccess.file_exists(staged) and DirAccess.remove_absolute(staged) != OK:
			retained.append(staged)
		if DirAccess.remove_absolute(temp) != OK:
			retained.append(temp)
		if result != OK:
			return report
		written.append(path)
	report["ok"] = true
	report["path"] = ""
	report["status"] = "published"
	return report


# --- 私有/辅助方法 ---

## 返回系统的单目标链接命令。缺失时拒绝发布，不降级到重命名。
## [br]
## @api private
static func _link_tool() -> String:
	if not OS.has_feature("editor"):
		return ""
	if OS.get_name() == "Windows":
		var system: String = OS.get_environment("SystemRoot").replace("\\", "/")
		if system.to_lower() == "c:/windows":
			return "C:/Windows/System32/fsutil.exe"
	elif OS.get_name() == "Linux":
		return "/usr/bin/link"
	return ""


## 使用绝对路径和独立参数，不搜索 PATH，不经过 shell。只允许上一步确认的宿主命令。
## [br]
## @api private
static func _publish_link(args: PackedStringArray) -> int:
	match _link_tool():
		"C:/Windows/System32/fsutil.exe":
			return OS.execute("C:/Windows/System32/fsutil.exe", args)
		"/usr/bin/link":
			return OS.execute("/usr/bin/link", args)
	return -1


## 在独占的同卷暂存目录内写入，最终名称只传给拒绝覆盖的链接操作。
## [br]
## @api private
static func _install(
	path: String,
	content: String,
	staged: String,
	hook: Callable
) -> Error:
	var stream: FileAccess = FileAccess.open(staged, FileAccess.WRITE)
	if stream == null:
		return FileAccess.get_open_error()
	var stored: bool = stream.store_buffer(content.to_utf8_buffer())
	stream.close()
	if not stored or FileAccess.get_sha256(staged) != content.sha256_text():
		return ERR_FILE_CANT_WRITE
	var target: String = ProjectSettings.globalize_path(path)
	var source: String = ProjectSettings.globalize_path(staged)
	var args: PackedStringArray = PackedStringArray([source, target])
	if OS.get_name() == "Windows":
		args = PackedStringArray(
			[
				"hardlink",
				"create",
				target,
				source,
			]
		)
	if hook.is_valid():
		hook.call(path)
	if not safe_path(path):
		return ERR_INVALID_PARAMETER
	if not ignored_at(path).is_empty():
		return ERR_INVALID_PARAMETER
	if _publish_link(args) != 0:
		return ERR_CANT_CREATE
	return OK
