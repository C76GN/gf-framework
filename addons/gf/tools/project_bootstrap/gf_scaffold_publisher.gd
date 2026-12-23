@tool

# 同卷暂存，排他创建最终名称。失败时只撤回仍指向原暂存文件且内容未改的链接。
extends RefCounted


# --- 私有变量 ---

## 这次调用的根目录及目标，路径全部相对于这个已存在的目录。
## [br]
## @api private
var _root: String

## 添加角色时必须一直存在的模块目录。根到此处的路径段不属于创建范围。
## [br]
## @api private
var _module: String = ""

## 暂存前记录的模块目录身份，防止同名新目录接管。
## [br]
## @api private
var _module_id: String = ""

## 记录创建位置用于独占判断和失败报告。目录路径不能证明身份，禁止据此删除。
## [br]
## @api private
var _created_dirs: Array[String] = []

## 暂存名称对应的原始文件标识，发布与清理共用，不能通过重新读取内容补建。
## [br]
## @api private
var _identities: Dictionary[String, String] = {}

## Linux 在最后一个链接消失后可立即复用 inode。保留只读句柄直到本批清理结束。
## [br]
## @api private
var _pins: Array[FileAccess] = []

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


## 只在已有模块下发布角色文件。保留宿主根以便核对忽略标志、链接和嵌套工程。
## [br]
## @api framework_internal
## [br]
## @param root: 当前工程绝对路径。
## [br]
## @param module: 必须已经存在的模块相对目录。
## [br]
## @param files: 模块内相对路径到文件内容。
## [br]
## @schema files: Dictionary，键为相对路径 String，值为 PackedByteArray。
## [br]
## @param hook: 仅测试时在暂存后、补建子目录前接收目标绝对路径。
## [br]
## @return 与其他创建操作相同的结果和待复核路径。
## [br]
## @schema return: Dictionary，含 ok:bool、status:String、path:String、retained:Array[String]。
static func publish_role(
	root: String,
	module: String,
	files: Dictionary,
	hook: Callable = Callable()
) -> Dictionary:
	var targets: Dictionary = {}
	for file: String in files:
		targets[module.path_join(file)] = files[file]
	return new()._create(
		root,
		targets,
		"",
		hook,
		module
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
			if parent != _root and directory.file_exists("project.godot"):
				return parent.path_join("project.godot")
			if path == target and directory.dir_exists(part):
				return path
		parent = path
	return ""


## 排他创建新模块根。共享的中间目录只登记本次成功创建的部分。
## [br]
## @api private
func _ensure_parent(relative: String, exclusive: String) -> bool:
	var path: String = _root
	var parent: String = relative.get_base_dir()
	if not _module.is_empty():
		path = _module
		parent = _root.path_join(parent).trim_prefix(_module)
	for part: String in parent.split("/", false):
		path = path.path_join(part)
		if DirAccess.dir_exists_absolute(path):
			if path == _root.path_join(exclusive) and path not in _created_dirs:
				return false
			continue
		if DirAccess.make_dir_absolute(path) != OK:
			return false
		_created_dirs.append(path)
	return true


## 在同卷排他预留普通文件。整个发布过程无需创建或删除暂存目录。
## [br]
## @api private
func _reserve() -> String:
	var prefix: String = _root.path_join(".gf-stage-")
	match _link_tool():
		"C:/Windows/System32/fsutil.exe":
			var path: String = prefix + Crypto.new().generate_random_bytes(16).hex_encode()
			var args: PackedStringArray = [
				"file",
				"createnew",
				path,
				"0",
			]
			if OS.execute("C:/Windows/System32/fsutil.exe", args) == 0:
				return path
		"/usr/bin/link":
			var output: Array = []
			var args: PackedStringArray = [prefix + "XXXXXXXXXXXXXXXX"]
			if OS.execute(
				"/usr/bin/mktemp",
				args,
				output
			) == 0 and output.size() == 1:
				var path: String = str(output[0]).trim_suffix("\n")
				if path.begins_with(prefix) and path.get_base_dir() == _root:
					return path
	return ""


## 暂存文件被替换成目录或链接时必须停止使用。
## [br]
## @api private
func _regular_file(path: String) -> bool:
	var directory: DirAccess = DirAccess.open(_root)
	return (
		directory != null
		and not directory.is_link(path)
		and FileAccess.file_exists(path)
	)


## 同卷比较文件标识。Windows 只读取十六进制编号，不依赖系统输出的语言。
## [br]
## @api private
func _file_id(path: String) -> String:
	var output: Array = []
	match _link_tool():
		"C:/Windows/System32/fsutil.exe":
			var args: PackedStringArray = [
				"file",
				"queryfileid",
				path,
			]
			if OS.execute(
				"C:/Windows/System32/fsutil.exe",
				args,
				output
			) == 0 and output.size() == 1:
				var number: RegExMatch = RegEx.create_from_string("0x[0-9a-fA-F]{32}\\z").search(str(output[0]).strip_edges())
				if number != null:
					return number.get_string()
		"/usr/bin/link":
			var args: PackedStringArray = [
				"--format=%d:%i",
				"--",
				path,
			]
			if OS.execute(
				"/usr/bin/stat",
				args,
				output
			) == 0 and output.size() == 1:
				var identity: String = str(output[0]).strip_edges()
				if RegEx.create_from_string("^[0-9]+:[0-9]+\\z").search(identity) != null:
					return identity
	return ""


## 发布、回滚和删除暂存名称都必须同时证明身份和内容。查询失败时保留现场。
## [br]
## @api private
func _owns(
	path: String,
	staged: String,
	expected: PackedByteArray
) -> bool:
	var identity: String = _identities[staged]
	return (
		not identity.is_empty()
		and _matches(path, expected)
		and _file_id(path) == identity
	)


## 验证文件仍是普通文件且内容未改。
## [br]
## @api private
func _matches(path: String, expected: PackedByteArray) -> bool:
	return _regular_file(path) and FileAccess.get_file_as_bytes(path) == expected


## 先核实实际暂存的内容。
## [br]
## @api private
func _stage(path: String, content: PackedByteArray) -> bool:
	if not _regular_file(path):
		return false
	if OS.get_name() == "Linux":
		var pin: FileAccess = FileAccess.open(path, FileAccess.READ)
		if pin == null:
			return false
		_pins.append(pin)
	var identity: String = _file_id(path)
	if identity.is_empty():
		return false
	_identities[path] = identity
	var stream: FileAccess = FileAccess.open(path, FileAccess.READ_WRITE)
	if stream == null or stream.get_length() != 0:
		return false
	var stored: bool = stream.store_buffer(content)
	stream.close()
	return stored and _matches(path, content)


## 模块移动或被替换后，不在旧位置重建，也不跟随它到新位置。
## [br]
## @api private
func _module_available(result: Dictionary) -> bool:
	if _module.is_empty():
		return true
	if (
		not _module_id.is_empty()
		and DirAccess.dir_exists_absolute(_module)
		and _file_id(_module) == _module_id
	):
		return true
	result["status"] = "module_required"
	result["path"] = _module
	return false


## 所有退出路径都收敛到同一处清理逻辑。
## [br]
## @api private
func _create(
	root: String,
	files: Dictionary,
	exclusive: String,
	hook: Callable,
	module: String = ""
) -> Dictionary:
	_root = root
	if not module.is_empty():
		_module = root.path_join(module)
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
	var missing_linux_tool: bool = (
		OS.get_name() == "Linux"
		and (
			not FileAccess.file_exists("/usr/bin/mktemp")
			or not FileAccess.file_exists("/usr/bin/stat")
		)
	)
	if (
		_link_tool().is_empty()
		or not FileAccess.file_exists(_link_tool())
		or missing_linux_tool
	):
		result["status"] = "unsupported"
		return result
	if not _module.is_empty():
		if DirAccess.dir_exists_absolute(_module):
			_module_id = _file_id(_module)
		if _module_id.is_empty():
			result["status"] = "module_required"
			result["path"] = _module
			return result
	result["status"] = "write_failed"
	var sources: Dictionary = {}
	for relative: String in files:
		result["path"] = _root.path_join(relative)
		var staged: String = _reserve()
		if staged.is_empty():
			break
		var payload: PackedByteArray = files[relative]
		if not _stage(staged, payload):
			_retained.append(staged)
			break
		sources[relative] = staged
	if sources.size() == files.size():
		_publish(
			sources,
			files,
			exclusive,
			hook,
			result
		)
	for relative: String in sources:
		var staged: String = sources[relative]
		var expected: PackedByteArray = files[relative]
		if _owns(
			staged,
			staged,
			expected
		):
			_remove(staged)
		else:
			_retained.append(staged)
	if _published.size() == files.size() and _module_available(result):
		var changed: String = _delivery_issue(files)
		if changed.is_empty():
			result["ok"] = true
			result["status"] = "created"
			return result
		result["status"] = "delivery_changed"
		result["path"] = changed
	_rollback(files)
	return result


## 只把最终名称传给排他链接操作，不用检查后重命名。
## [br]
## @api private
func _publish(
	sources: Dictionary,
	files: Dictionary,
	exclusive: String,
	hook: Callable,
	result: Dictionary
) -> void:
	for relative: String in sources:
		var path: String = _root.path_join(relative)
		result["path"] = path
		if not _module.is_empty() and hook.is_valid():
			hook.call(path)
		if not _module_available(result):
			return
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
		var conflict: String = _conflict(relative)
		if not conflict.is_empty():
			result["path"] = conflict
			return
		if _module.is_empty() and hook.is_valid():
			hook.call(path)
		if not _module_available(result):
			return
		var expected: PackedByteArray = files[relative]
		if not _owns(
			source,
			source,
			expected
		) or _publish_link(args) != 0:
			return
		_published[relative] = source


## 所有名称均发布且暂存清理结束后，才核对整批最终文件。创建过链接不能证明交付完整。
## [br]
## @api private
func _delivery_issue(files: Dictionary) -> String:
	for relative: String in files:
		var path: String = _root.path_join(relative)
		var staged: String = _published[relative]
		var expected: PackedByteArray = files[relative]
		if not _owns(
			path,
			staged,
			expected
		):
			return path
	return ""


## 仅撤回可以确认的文件链接。目录可能已被替换，交给项目核对。
## [br]
## @api private
func _rollback(files: Dictionary) -> void:
	for relative: String in _published:
		var staged: String = _published[relative]
		var expected: PackedByteArray = files[relative]
		var path: String = _root.path_join(relative)
		if staged not in _retained and _owns(
			path,
			staged,
			expected
		):
			_remove(path)
		else:
			_retained.append(path)
	for folder: String in _created_dirs:
		_retained.append(folder)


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
