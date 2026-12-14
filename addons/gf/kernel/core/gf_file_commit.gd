## GFFileCommit: 为独占的本地文件写入完整字节并核实替换结果。
##
## 只适用于调用方已授权的可信目录，所有写入者须遵守同一路径的独占约定。
## 不提供跨进程条件写入、仅创建、崩溃恢复或掉电持久性保证。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since unreleased
class_name GFFileCommit
extends RefCounted


# --- 常量 ---

## 与多产物写入共用的字节和路径校验。
## [br]
## @api private
const _FILES = preload("res://addons/gf/kernel/core/gf_file_operations.gd")


# --- 公共方法 ---

## 在已存在的父目录中暂存、回读并替换文件。可从工作线程同步调用。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param path: user:// 或已授权的本地绝对路径。目标不存在时允许写入。
## [br]
## @param bytes: 最多 256 MiB，调用期间不要修改。
## [br]
## @param previous_sha256: 非空时要求原件与小写摘要一致。检查不构成原子比较交换。
## [br]
## @return state 为 committed 时内容已经核实。unknown 必须人工核对。recovery_dir 非空时保留现场。
## [br]
## @schema return: Dictionary，含 state: StringName、error: Error、recovery_dir: String。工作目录中 next 为新文件，previous 为原件副本。
static func replace(
	path: String,
	bytes: PackedByteArray,
	previous_sha256: String = ""
) -> Dictionary:
	if OS.get_name() not in [
		"Windows",
		"Linux",
		"macOS",
	]:
		return _result(&"not_committed", ERR_UNAVAILABLE)
	if (
		path.is_empty()
		or path.contains("\\")
		or path.contains("../")
		or path.ends_with("/")
		or path.get_file() == "."
		or path.get_file() == ".."
		or path.simplify_path() != path
		or bytes.size() > (256 << 20)
	):
		return _result(&"not_committed", ERR_INVALID_PARAMETER)
	var absolute: String = ProjectSettings.globalize_path(path).replace("\\", "/") if path.begins_with("user://") else path
	if (
		not _valid_components(
			absolute,
			OS.get_name() == "Windows"
		)
		or _FILES._path_has_link_component(absolute)
		or DirAccess.dir_exists_absolute(absolute)
		or not DirAccess.dir_exists_absolute(absolute.get_base_dir())
	):
		return _result(&"not_committed", ERR_FILE_BAD_PATH)
	var lock_name: String = ".gf-write-" + absolute.get_file().to_lower().sha256_text()
	var folder: String = absolute.get_base_dir().path_join(lock_name)
	var claim: Error = DirAccess.make_dir_absolute(folder)
	if claim != OK:
		return _result(&"not_committed", claim)
	var result: Dictionary = _replace_owned(
		absolute,
		bytes,
		previous_sha256,
		folder
	)
	if DirAccess.remove_absolute(folder) != OK:
		result.recovery_dir = folder
	return result


# --- 私有/辅助方法 ---

## 失败后保留不能证明归属或内容的文件，已确认提交与清理结果分别报告。
## [br]
## @api private
static func _replace_owned(
	target: String,
	bytes: PackedByteArray,
	expected: String,
	folder: String
) -> Dictionary:
	var staged: String = folder.path_join("next")
	var backup: String = folder.path_join("previous")
	var exists: bool = FileAccess.file_exists(target)
	var original: String = FileAccess.get_sha256(target) if exists else ""
	if exists and original.is_empty():
		return _result(&"not_committed", ERR_FILE_CANT_READ)
	if not expected.is_empty() and original != expected:
		return _result(&"not_committed", ERR_BUSY)
	var digest: String = _FILES._sha256_bytes(bytes)
	if digest.is_empty():
		return _result(&"not_committed", ERR_CANT_CREATE)
	var written: Error = _FILES._write_verified(
		staged,
		bytes,
		digest
	)
	if written != OK:
		return _result(&"not_committed", written)
	if exists:
		var copied: Error = DirAccess.copy_absolute(target, backup)
		if copied != OK or not _FILES._matches(backup, original):
			_remove_known(staged, digest)
			return _result(&"not_committed", ERR_FILE_CANT_WRITE)
	return _publish(
		target,
		staged,
		backup,
		digest,
		original
	)


## 提交前重新核对文件身份。原件消失时只使用已核对的副本恢复。
## [br]
## @api private
static func _publish(
	target: String,
	staged: String,
	backup: String,
	digest: String,
	original: String
) -> Dictionary:
	if (
		not _FILES._matches(staged, digest)
		or not _FILES._matches(target, original)
		or not _FILES._matches(backup, original)
	):
		return _result(&"not_committed", ERR_BUSY)
	var error: Error = DirAccess.rename_absolute(staged, target)
	if error == OK:
		if not _FILES._matches(target, digest):
			return _result(&"unknown", ERR_FILE_CORRUPT)
		_remove_known(backup, original)
		return _result(&"committed", OK)
	if (
		not original.is_empty()
		and _FILES._matches(target, "")
		and _FILES._matches(backup, original)
	):
		var _restore: Error = DirAccess.rename_absolute(backup, target)
	if not _FILES._matches(target, original):
		return _result(&"unknown", error)
	_remove_known(staged, digest)
	_remove_known(backup, original)
	return _result(&"not_committed", error)


## 不删除被交换或修改过的文件。
## [br]
## @api private
static func _remove_known(path: String, digest: String) -> void:
	if not digest.is_empty() and _FILES._matches(path, digest):
		var _removed: Error = DirAccess.remove_absolute(path)


## 独立记录提交和恢复状态。
## [br]
## @api private
static func _result(state: StringName, error: Error) -> Dictionary:
	return {
		"state": state,
		"error": error,
		"recovery_dir": "",
	}


## Windows 要求盘符，Linux 与 macOS 要求单斜线根。保留统一的保守文件名规则。
## [br]
## @api private
static func _valid_components(path: String, windows: bool) -> bool:
	if windows:
		if (
			path.length() < 4
			or path.substr(1, 2) != ":/"
			or not "ABCDEFGHIJKLMNOPQRSTUVWXYZ".contains(path.left(1).to_upper())
		):
			return false
	elif not path.begins_with("/") or path.begins_with("//"):
		return false
	for component: String in path.substr(3 if windows else 1).split("/"):
		if not _FILES._valid_component(component):
			return false
	return true
