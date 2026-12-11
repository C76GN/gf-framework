# 把操作期间的物理 I/O 错误交回发起者。同线程重入时只写最内层的作用域。
extends RefCounted


# --- 私有变量 ---

## 保护各线程的作用域栈。
## [br]
## @api private
static var _lock: Mutex = Mutex.new()

## 线程编号映射到嵌套操作序列，结束最外层操作后移除。
## [br]
## @api private
static var _stacks: Dictionary = {}


# --- 框架内部方法 ---

## 建立绑定到当前线程和存储物理根的一次诊断范围。
## [br]
## @api framework_internal
## [br]
## @param root: 本次操作允许记录的存储根。
static func begin(root: String) -> void:
	var thread: int = OS.get_thread_caller_id()
	_lock.lock()
	if not _stacks.has(thread):
		_stacks[thread] = []
	var stack: Array = _stacks[thread]
	stack.append({ "root": ProjectSettings.globalize_path(root).replace("\\", "/").trim_suffix("/"), "errors": {} })
	_lock.unlock()


## 读取当前操作与所给错误对应的底层诊断。
## [br]
## @api framework_internal
## [br]
## @param error: 存储调用返回的错误码。
## [br]
## @return: 匹配的诊断副本或空字典。
## [br]
## @schema return: 包含 operation、member、error_code、reason 和 UTF-16 路径长度。
static func current(error: Error) -> Dictionary:
	_lock.lock()
	var stack: Array = _stacks.get(
		OS.get_thread_caller_id(),
		[]
	)
	var result: Dictionary = {}
	if not stack.is_empty():
		var scope: Dictionary = stack.back()
		var errors: Dictionary = scope.errors
		result = errors.get(error, {})
	_lock.unlock()
	return result.duplicate()


## 弹出当前操作的诊断范围。
## [br]
## @api framework_internal
static func end() -> void:
	var thread: int = OS.get_thread_caller_id()
	_lock.lock()
	var stack: Array = _stacks[thread]
	stack.pop_back()
	if stack.is_empty():
		var _removed: bool = _stacks.erase(thread)
	_lock.unlock()


## 打开存储成员，并在失败时记录文件操作和 Godot 原始错误。
## [br]
## @api framework_internal
## [br]
## @param path: 实际打开的成员。
## [br]
## @param mode: Godot 的文件访问模式。
## [br]
## @return: 文件句柄，失败时为 null。
static func open(path: String, mode: FileAccess.ModeFlags) -> FileAccess:
	var file: FileAccess = FileAccess.open(path, mode)
	if file == null:
		_record(
			path,
			&"open_read" if mode == FileAccess.READ else &"open_write",
			FileAccess.get_open_error()
		)
	return file


## 写入字节并刷新，在下一次文件操作前捕获失败步骤的错误。
## [br]
## @api framework_internal
## [br]
## @param file: 已成功打开的存储文件，关闭仍由调用者负责。
## [br]
## @param bytes: 本次写入的字节。
## [br]
## @return: 成功时为 OK，否则为写入或刷新错误。
static func write_buffer(file: FileAccess, bytes: PackedByteArray) -> Error:
	return _finish_write(
		file,
		file.store_buffer(bytes)
	)


## 写入文本并刷新，与字节写入共用错误归因。
## [br]
## @api framework_internal
## [br]
## @param file: 已成功打开的存储文件。
## [br]
## @param value: 本次写入的文本。
## [br]
## @return: 成功时为 OK，否则为写入或刷新错误。
static func write_string(file: FileAccess, value: String) -> Error:
	return _finish_write(
		file,
		file.store_string(value)
	)


## 打开目录，并保留底层目录错误。
## [br]
## @api framework_internal
## [br]
## @param path: 实际读取的目录。
## [br]
## @return: 目录句柄，失败时为 null。
static func open_directory(path: String) -> DirAccess:
	var directory: DirAccess = DirAccess.open(path)
	if directory == null:
		_record(
			path,
			&"open_directory",
			DirAccess.get_open_error(),
			ERR_FILE_CANT_OPEN
		)
	return directory


## 创建存储目录并记录失败位置。
## [br]
## @api framework_internal
## [br]
## @param path: 要创建的物理目录。
## [br]
## @return: 目录操作的原始错误码。
static func mkdir(path: String) -> Error:
	var error: Error = DirAccess.make_dir_recursive_absolute(path)
	if error != OK:
		_record(
			path,
			&"create_directory",
			error
		)
	return error


## 替换存储成员，失败时记录目标成员。
## [br]
## @api framework_internal
## [br]
## @param source: 原成员路径。
## [br]
## @param destination: 提交后的成员路径。
## [br]
## @return: 重命名操作的原始错误码。
static func rename(source: String, destination: String) -> Error:
	var error: Error = DirAccess.rename_absolute(source, destination)
	if error != OK:
		_record(
			destination,
			&"replace",
			error
		)
	return error


# --- 私有/辅助方法 ---

## 分别检查 store 和 flush，保留先发生的失败及成员身份。
## [br]
## @api private
static func _finish_write(file: FileAccess, stored: bool) -> Error:
	var error: Error = file.get_error()
	if not stored or error != OK:
		if error == OK:
			error = ERR_FILE_CANT_WRITE
		_record(
			file.get_path_absolute(),
			&"write",
			error
		)
		return error
	file.flush()
	error = file.get_error()
	if error != OK:
		_record(
			file.get_path_absolute(),
			&"flush",
			error
		)
	return error


## 将底层错误与对外返回码关联，仅保存成员类别和物理长度。
## [br]
## @api private
static func _record(
	path: String,
	operation: StringName,
	error: Error,
	reported: Error = OK
) -> void:
	_lock.lock()
	var stack: Array = _stacks.get(
		OS.get_thread_caller_id(),
		[]
	)
	if not stack.is_empty():
		var scope: Dictionary = stack.back()
		var root: String = scope.root
		var physical: String = ProjectSettings.globalize_path(path).replace("\\", "/")
		if physical == root or physical.begins_with(root + "/"):
			var member: String = "layout"
			var relative: String = physical.trim_prefix(root)
			if relative.contains("/catalog/"):
				member = "catalog"
			elif relative.contains("/families/"):
				member = "family"
				for prefix: String in [
					"owner",
					"committed-state",
					"payload",
					"candidate",
					"backup",
					"transaction",
					"resource-stage",
				]:
					if physical.get_file().begins_with(prefix + "."):
						member = prefix
						break
			scope.errors[reported if reported != OK else error] = {
				"reason": &"filesystem_error",
				"operation": operation,
				"member": member,
				"error_code": error,
				"root_utf16_units": root.to_utf16_buffer().size() >> 1,
				"path_utf16_units": physical.to_utf16_buffer().size() >> 1,
			}
	_lock.unlock()
