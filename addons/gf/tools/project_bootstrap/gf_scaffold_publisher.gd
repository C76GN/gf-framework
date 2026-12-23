@tool

# 已有目录中的单文件创建。目标只在排他硬链接成功时出现，不删除项目的文件或目录。
extends RefCounted


# --- 私有变量 ---

## 已存在的宿主工程根目录。
## [br]
## @api private
var _root: String

## 本次唯一的暂存文件。
## [br]
## @api private
var _source: String

## 暂存时记录的原始文件标识，发布与清理均使用它。
## [br]
## @api private
var _identity: String

## Linux 上持有打开的文件直到复核结束，避免 inode 复用。
## [br]
## @api private
var _pin: FileAccess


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


## 在用户指定的已有模块新增一个入口或角色脚本。
## [br]
## @api framework_internal
## [br]
## @param root: 已存在的宿主工程绝对目录。
## [br]
## @param module: 已选模块相对工程根目录的路径。
## [br]
## @param script_path: 模块内的脚本名，可含一层角色子目录。
## [br]
## @param content: 当前脚本内容。
## [br]
## @param hook: 仅测试使用，在暂存和发布后接收阶段与目标路径。
## [br]
## @return 成功时指向本次交付的脚本，失败时指出阻断位置。
## [br]
## @schema return: Dictionary，含 ok:bool、status:String、path:String、retained:Array[String]。
static func publish(
	root: String,
	module: String,
	script_path: String,
	content: PackedByteArray,
	hook: Callable = Callable()
) -> Dictionary:
	return new()._create(
		root,
		module,
		script_path,
		content,
		hook
	)


# --- 私有/辅助方法 ---

## 核对已有目录和唯一目标，拒绝旧版批量写入语义。
## [br]
## @api private
func _create(
	root: String,
	module: String,
	script_path: String,
	content: PackedByteArray,
	hook: Callable
) -> Dictionary:
	_root = root
	var selected: String = root.path_join(module)
	var relative: String = module.path_join(script_path)
	var target: String = root.path_join(relative)
	if (
		module.is_empty()
		or script_path.count("/") > 1
		or not script_path.ends_with(".gd")
	):
		return _report("invalid", target)
	if content.is_empty():
		return _report("missing_source", target)
	var conflict: String = _conflict(relative)
	if not conflict.is_empty():
		return _report("conflict", conflict)
	if not DirAccess.dir_exists_absolute(selected):
		return _report("module_required", selected)
	if not _supported():
		return _report("unsupported", target)
	var module_id: String = _file_id(selected)
	if module_id.is_empty():
		return _report("module_required", selected)
	_source = _reserve()
	if _source.is_empty():
		return _report("write_failed", target)
	if not _stage(content):
		return _report(
			"write_failed",
			target,
			[_source]
		)
	if hook.is_valid():
		hook.call("staged", target)
	var report: Dictionary = _deliver(
		selected,
		module_id,
		relative,
		content
	)
	if report["ok"] and hook.is_valid():
		hook.call("published", target)
	# 只清理仍属自己的暂存名。目标名称一经发布就交由项目持有。
	var retained: Array = report["retained"]
	if not _owns(_source, content) or DirAccess.remove_absolute(_source) != OK:
		retained.append(_source)
	if (
		report["ok"]
		and (
			not _owns(target, content)
			or _file_id(selected) != module_id
		)
	):
		retained.append(target)
		return _report(
			"delivery_changed",
			target,
			retained
		)
	return report


## 已有模块本身永远不在创建范围内。只允许为角色补建一层子目录。
## [br]
## @api private
func _deliver(
	selected: String,
	module_id: String,
	relative: String,
	content: PackedByteArray
) -> Dictionary:
	var target: String = _root.path_join(relative)
	var conflict: String = _conflict(relative)
	if not conflict.is_empty():
		return _report("conflict", conflict)
	if not _owns(_source, content):
		return _report("write_failed", target)
	if not DirAccess.dir_exists_absolute(selected) or _file_id(selected) != module_id:
		return _report("module_required", selected)
	var folder: String = target.get_base_dir()
	var retained: Array[String] = []
	if folder != selected and not DirAccess.dir_exists_absolute(folder):
		if DirAccess.make_dir_absolute(folder) != OK:
			return _report("write_failed", folder)
		retained.append(folder)
		if _file_id(selected) != module_id:
			return _report(
				"module_required",
				selected,
				retained
			)
	if _publish_link(target) != 0:
		conflict = _conflict(relative)
		if not conflict.is_empty():
			return _report(
				"conflict",
				conflict,
				retained
			)
		return _report(
			"write_failed",
			target,
			retained
		)
	return _report("created", target)


## 返回唯一的用户路径和需要手动复核的位置。
## [br]
## @api private
static func _report(
	status: String,
	path: String,
	retained: Array = []
) -> Dictionary:
	return {
		"ok": status == "created",
		"status": status,
		"path": path,
		"retained": retained,
	}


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
		if part.begins_with("."):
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


## 同时核对文件标识、类型与内容。
## [br]
## @api private
func _owns(path: String, expected: PackedByteArray) -> bool:
	return (
		not _identity.is_empty()
		and _matches(path, expected)
		and _file_id(path) == _identity
	)


## 验证文件仍是普通文件且内容未改。
## [br]
## @api private
func _matches(path: String, expected: PackedByteArray) -> bool:
	return _regular_file(path) and FileAccess.get_file_as_bytes(path) == expected


## 只写入已排他预留的空文件。
## [br]
## @api private
func _stage(content: PackedByteArray) -> bool:
	if not _regular_file(_source):
		return false
	if OS.get_name() == "Linux":
		_pin = FileAccess.open(_source, FileAccess.READ)
		if _pin == null:
			return false
	_identity = _file_id(_source)
	if _identity.is_empty():
		return false
	var stream: FileAccess = FileAccess.open(_source, FileAccess.READ_WRITE)
	if stream == null or stream.get_length() != 0:
		return false
	var stored: bool = stream.store_buffer(content)
	stream.close()
	return stored and _matches(_source, content)


## 仅使用受支持的宿主能力，不引入命令解释器或回退到普通重命名。
## [br]
## @api private
static func _supported() -> bool:
	if _link_tool().is_empty() or not FileAccess.file_exists(_link_tool()):
		return false
	return (
		OS.get_name() != "Linux"
		or (
			FileAccess.file_exists("/usr/bin/mktemp")
			and FileAccess.file_exists("/usr/bin/stat")
		)
	)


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


## 最终名称只交给排他链接，不覆盖另一写入者的同名目标。
## [br]
## @api private
func _publish_link(target: String) -> int:
	var args: PackedStringArray
	match _link_tool():
		"C:/Windows/System32/fsutil.exe":
			args = PackedStringArray(
				[
					"hardlink",
					"create",
					target,
					_source,
				]
			)
			return OS.execute("C:/Windows/System32/fsutil.exe", args)
		"/usr/bin/link":
			args = PackedStringArray([_source, target])
			return OS.execute("/usr/bin/link", args)
	return -1
