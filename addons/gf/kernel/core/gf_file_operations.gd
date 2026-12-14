# 单文件替换与多产物事务共享的文件校验原语。提交策略和恢复责任由调用方持有。
extends RefCounted


# --- 框架内部方法 ---

## 单文件与多产物事务共同使用的字节落盘边界。调用方拥有暂存路径和清理责任。
## [br]
## @api framework_internal
## [br]
## @param path: 由调用方独占的暂存路径。
## [br]
## @param bytes: 待写入的原始字节。
## [br]
## @param expected_sha256: 写入后用于回读核对的小写摘要。
## [br]
## @param progress: 回填当前调用是否已打开暂存文件，供上层判断清理责任。
## [br]
## @schema progress: Dictionary，opened 为 bool。文件未打开时不可删除已有目标。
## [br]
## @return 写入、刷新、关闭及摘要验证成功返回 OK，否则返回首次可识别的写入错误。
static func _write_verified(
	path: String,
	bytes: PackedByteArray,
	expected_sha256: String,
	progress: Dictionary = {}
) -> Error:
	progress["opened"] = false
	if _path_has_link_component(path):
		return ERR_UNAUTHORIZED
	if FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(path)):
		return ERR_ALREADY_EXISTS
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	progress["opened"] = true
	var stored: bool = file.store_buffer(bytes)
	file.flush()
	var error: Error = file.get_error()
	var position: int = file.get_position()
	file.close()
	if error != OK:
		return error
	if (
		not stored
		or position != bytes.size()
		or expected_sha256.is_empty()
		or not _matches(path, expected_sha256)
	):
		return ERR_FILE_CANT_WRITE
	return OK


## 将路径转为绝对路径并逐级检查当前组件和父目录，任一级为链接即返回 true。
## [br]
## @api framework_internal
## [br]
## @param path: 目标的资源路径或本地绝对路径。
## [br]
## @return 发现链接或无法检查已存在的父目录时为 true。
static func _path_has_link_component(path: String) -> bool:
	var current: String = _trim_trailing_separators(ProjectSettings.globalize_path(path).replace("\\", "/"))
	while not current.is_empty():
		if _path_component_is_link(current):
			return true
		var parent: String = _trim_trailing_separators(current.get_base_dir().replace("\\", "/"))
		if parent.is_empty() or parent == current:
			break
		current = parent
	return false


## 计算字节数组的 SHA-256 小写十六进制文本；上下文启动、更新失败或摘要长度异常时返回空字符串。
## [br]
## @api framework_internal
## [br]
## @param bytes: 要计算摘要的完整原始字节。
## [br]
## @return 小写十六进制摘要。哈希操作失败返回空字符串。
static func _sha256_bytes(bytes: PackedByteArray) -> String:
	var context: HashingContext = HashingContext.new()
	var start_error: Error = context.start(HashingContext.HASH_SHA256)
	if start_error != OK:
		return ""
	var update_error: Error = OK if bytes.is_empty() else context.update(bytes)
	if update_error != OK:
		return ""
	var digest: PackedByteArray = context.finish()
	return digest.hex_encode() if digest.size() == 32 else ""


## 限制组件为无控制字符的名称，拒绝空值、点目录、尾随空格或点、路径保留字符及 Windows 设备名。
## [br]
## @api framework_internal
## [br]
## @param component: 单级路径名，不含目录分隔符。
## [br]
## @return 可用作本地文件名的非保留名称返回 true。
static func _valid_component(component: String) -> bool:
	if (
		component.is_empty()
		or component == "."
		or component == ".."
		or component != component.rstrip(" .")
		or _string_has_control_character(component)
	):
		return false
	for invalid_character: String in [
		"<",
		">",
		":",
		"\"",
		"/",
		"\\",
		"|",
		"?",
		"*",
	]:
		if component.contains(invalid_character):
			return false
	var device_stem: String = component.split(".", true)[0].to_upper()
	if [
		"CON",
		"PRN",
		"AUX",
		"NUL",
	].has(device_stem):
		return false
	if device_stem.length() == 4:
		var device_prefix: String = device_stem.substr(0, 3)
		var device_number: String = device_stem.substr(3, 1)
		if (
			(
				device_prefix == "COM"
				or device_prefix == "LPT"
			)
			and (
				"123456789".contains(device_number)
				or "¹²³".contains(device_number)
			)
		):
			return false
	return true


## 空摘要表示该位置应当不存在。
## [br]
## @api framework_internal
## [br]
## @param path: 要检查的文件位置。
## [br]
## @param digest: 预期 SHA-256 或空字符串。
## [br]
## @return 路径状态与预期相同，且不包含链接。
static func _matches(path: String, digest: String) -> bool:
	if _path_has_link_component(path) or DirAccess.dir_exists_absolute(path):
		return false
	if digest.is_empty():
		return not FileAccess.file_exists(path)
	return FileAccess.get_sha256(path) == digest


# --- 私有/辅助方法 ---

## 通过父目录判断当前组件是否为链接；父目录存在但不能打开时保守返回 true。
## [br]
## @api private
static func _path_component_is_link(path: String) -> bool:
	var normalized: String = _trim_trailing_separators(path.replace("\\", "/"))
	var parent: String = normalized.get_base_dir()
	var component_name: String = normalized.get_file()
	if parent.is_empty() or component_name.is_empty():
		return false
	var directory: DirAccess = DirAccess.open(parent)
	if directory == null:
		return DirAccess.dir_exists_absolute(parent)
	return directory.is_link(component_name)


## 移除路径末尾的斜杠，但至少保留一个字符。
## [br]
## @api private
static func _trim_trailing_separators(path: String) -> String:
	var result: String = path
	while result.length() > 1 and result.ends_with("/"):
		result = result.substr(
			0,
			result.length() - 1
		)
	return result


## 检查字符串是否含有 U+0000 至 U+001F 或 U+007F 控制字符。
## [br]
## @api private
static func _string_has_control_character(value: String) -> bool:
	for index: int in range(value.length()):
		var codepoint: int = value.unicode_at(index)
		if codepoint < 32 or codepoint == 127:
			return true
	return false
