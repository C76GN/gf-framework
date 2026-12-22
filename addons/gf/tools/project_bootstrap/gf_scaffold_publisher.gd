@tool

# 同卷暂存，排他创建最终名称。失败时只撤回仍指向原暂存文件且内容未改的链接。
extends RefCounted


# --- 私有变量 ---

## 这次调用的根目录及目标，路径全部相对于这个已存在的目录。
## [br]
## @api private
var _root: String

## 只有本次实际创建的目录才有清理资格。
## [br]
## @api private
var _created_dirs: Array[String] = []

## 已发布路径及其对应的暂存文件。
## [br]
## @api private
var _published: Dictionary = {}

## 失败后需要项目手动复核的位置。
## [br]
## @api private
var _retained: Array[String] = []


# --- 框架内部方法 ---

## 对每个目录段和最终文件名应用相同的可移植名称限制。
## [br]
## @api framework_internal
## [br]
## @param part: 单个路径段。
## [br]
## @return 名称可以原样用于创建时返回 true。
static func valid_name(part: String) -> bool:
	if (
		not part.is_valid_filename()
		or part != part.strip_edges()
		or part.ends_with(".")
	):
		return false
	var reserved: RegEx = RegEx.create_from_string("(?i)^(aux|con|nul|prn|com[1-9¹²³]|lpt[1-9¹²³]) *(\\.|\\z)|[\\x00-\\x1f\\x7f]")
	return reserved.search(part) == null


## 预检整批文件，成功暂存后才逐一发布。每次调用独立持有回滚记录。
## [br]
## @api framework_internal
## [br]
## @param root: 已存在的绝对目录。
## [br]
## @param files: 本次全部文件。
## [br]
## @schema files: Dictionary，键是相对路径 String，值是 PackedByteArray。
## [br]
## @param exclusive: 新模块必须独占的相对目录，其他模式留空。
## [br]
## @param hook: 仅测试时在发布前接收目标绝对路径。
## [br]
## @return 整批结果，失败时包含阻断路径和需人工复核的位置。
## [br]
## @schema return: Dictionary，含 ok:bool、status:String、path:String、retained:Array[String]。
static func publish(
	root: String,
	files: Dictionary,
	exclusive: String = "",
	hook: Callable = Callable()
) -> Dictionary:
	return new()._create(
		root,
		files,
		exclusive,
		hook
	)


# --- 私有/辅助方法 ---

## 校验所有父目录，拒绝忽略标志、链接、路径别名和已知冲突。
## [br]
## @api private
func _conflict(relative: String) -> String:
	var parent: String = _root
	var target: String = _root.path_join(relative)
	for part: String in relative.split("/"):
		var path: String = parent.path_join(part)
		if not valid_name(part):
			return path
		if part.begins_with(".") and part != ".gitkeep":
			return path
		if DirAccess.dir_exists_absolute(parent):
			var directory: DirAccess = DirAccess.open(parent)
			if (
				directory == null
				or directory.is_link(part)
				or directory.file_exists(part)
			):
				return path
			if directory.file_exists(".gdignore"):
				return parent.path_join(".gdignore")
			if path == target and directory.dir_exists(part):
				return path
		parent = path
	return ""


## 排他创建新模块根。共享的中间目录只登记本次成功创建的部分。
## [br]
## @api private
func _ensure_parent(relative: String, exclusive: String) -> bool:
	var path: String = _root
	for part: String in relative.get_base_dir().split("/", false):
		path = path.path_join(part)
		if DirAccess.dir_exists_absolute(path):
			if path == _root.path_join(exclusive) and path not in _created_dirs:
				return false
			continue
		if DirAccess.make_dir_absolute(path) != OK:
			return false
		_created_dirs.append(path)
	return true


## 暂存目录中的每个文件都使用内部序号。先核实实际写入的内容。
## [br]
## @api private
func _stage(path: String, content: PackedByteArray) -> bool:
	var stream: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if stream == null:
		return false
	var stored: bool = stream.store_buffer(content)
	stream.close()
	return (
		stored
		and FileAccess.file_exists(path)
		and FileAccess.get_file_as_bytes(path) == content
	)


## 所有退出路径都收敛到同一处清理逻辑。
## [br]
## @api private
func _create(
	root: String,
	files: Dictionary,
	exclusive: String,
	hook: Callable
) -> Dictionary:
	_root = root
	var result: Dictionary = {
		"ok": false,
		"status": "conflict",
		"path": _root,
		"retained": _retained,
	}
	if files.is_empty():
		result["status"] = "missing_source"
		return result
	if not DirAccess.dir_exists_absolute(_root):
		return result
	for relative: String in files:
		var conflict: String = _conflict(relative)
		if not conflict.is_empty():
			result["path"] = conflict
			return result
	if not exclusive.is_empty() and DirAccess.dir_exists_absolute(_root.path_join(exclusive)):
		result["path"] = _root.path_join(exclusive)
		return result
	if _link_tool().is_empty() or not FileAccess.file_exists(_link_tool()):
		result["status"] = "unsupported"
		return result
	var temp: String = _root.path_join(".gf-stage-" + Crypto.new().generate_random_bytes(16).hex_encode())
	result["status"] = "write_failed"
	if DirAccess.make_dir_absolute(temp) != OK:
		return result
	var sources: Dictionary = {}
	for relative: String in files:
		var staged: String = temp.path_join(str(sources.size()))
		result["path"] = _root.path_join(relative)
		var payload: PackedByteArray = files[relative]
		if not _stage(staged, payload):
			if FileAccess.file_exists(staged):
				_remove(staged)
			break
		sources[relative] = staged
	if sources.size() == files.size():
		_publish(
			sources,
			exclusive,
			hook,
			result
		)
	if not result["ok"]:
		_rollback(files)
	for staged: String in sources.values():
		if FileAccess.file_exists(staged):
			_remove(staged)
	_remove(temp)
	return result


## 只把最终名称传给排他链接操作，不用检查后重命名。
## [br]
## @api private
func _publish(
	sources: Dictionary,
	exclusive: String,
	hook: Callable,
	result: Dictionary
) -> void:
	for relative: String in sources:
		var path: String = _root.path_join(relative)
		result["path"] = path
		if not _conflict(relative).is_empty() or not _ensure_parent(relative, exclusive):
			return
		var source: String = sources[relative]
		var args: PackedStringArray = PackedStringArray([source, path])
		if OS.get_name() == "Windows":
			args = PackedStringArray(
				[
					"hardlink",
					"create",
					path,
					source,
				]
			)
		if not _conflict(relative).is_empty():
			return
		if hook.is_valid():
			hook.call(path)
		if _publish_link(args) != 0:
			return
		_published[relative] = source
	result["ok"] = true
	result["status"] = "created"


## 其他进程替换或改写的文件均留给项目处理。只移除空目录。
## [br]
## @api private
func _rollback(files: Dictionary) -> void:
	var directory: DirAccess = DirAccess.open(_root)
	for relative: String in _published:
		var staged: String = _published[relative]
		var path: String = _root.path_join(relative)
		if (
			directory != null
			and not directory.is_link(relative)
			and directory.is_equivalent(path, staged)
			and FileAccess.get_file_as_bytes(path) == files[relative]
		):
			_remove(path)
		else:
			_retained.append(path)
	_created_dirs.reverse()
	for folder: String in _created_dirs:
		_remove(folder)


## 只尝试单路径移除，失败时保留准确位置。
## [br]
## @api private
func _remove(path: String) -> void:
	if DirAccess.remove_absolute(path) != OK:
		_retained.append(path)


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
