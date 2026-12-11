@tool
## 绑定到创建线程的有界只读 ZIP 快照。读取结束后在同一线程显式关闭。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @category runtime_handle
class_name GFZipSession
extends RefCounted


# --- 常量 ---

## 对同一私有快照执行归档预检、读取和关闭。
## [br]
## @api private
const _READER = preload("gf_bounded_zip_support.gd")


# --- 私有变量 ---

## 创建线程独占的读取会话。
## [br]
## @api private
var _handle: Dictionary = {}


# --- 公共方法 ---

## 校验归档和预算后打开私有快照。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param path: 本地归档路径。
## [br]
## @param limits: 归档大小、条目数、解压量与路径预算。
## [br]
## @schema limits: max_archive_bytes、max_entry_count、max_entry_compressed_bytes、max_entry_uncompressed_bytes、max_total_uncompressed_bytes、max_path_length、max_path_depth。
## [br]
## @param expected_identity: 可选输入身份。
## [br]
## @schema expected_identity: size_bytes 和 sha256。
## [br]
## @return: 打开结果。
## [br]
## @schema return: 成功返回 ok、session。失败返回 issue_code、error 和 inspection。
static func open(
	path: String,
	limits: Dictionary = {},
	expected_identity: Dictionary = {}
) -> Dictionary:
	var handle: Dictionary = _READER.open_archive(
		path,
		limits,
		expected_identity
	)
	if not handle.get("ok", false):
		var codes: PackedStringArray = handle.get(
			"issue_codes",
			PackedStringArray()
		)
		var issues: PackedStringArray = handle.get(
			"issues",
			PackedStringArray()
		)
		return {
			"ok": false,
			"issue_code": codes[0] if not codes.is_empty() else "invalid_archive",
			"error": issues[0] if not issues.is_empty() else "Could not open ZIP.",
			"inspection": handle.get("inspection", {}),
		}
	var session: GFZipSession = GFZipSession.new()
	session._handle = handle
	return { "ok": true, "session": session }


## 列出快照中的条目名。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 独立的名称数组。
func get_files() -> PackedStringArray:
	return _READER.get_files(_handle)


## 在创建线程消费一个条目。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param path: 预检通过的归档内路径。
## [br]
## @param max_bytes: 本次最大实际字节数。-1 使用会话限额，0 不启动读取，更小的负数无效。预算拒绝后可重试。
## [br]
## @return: 读取结果。
## [br]
## @schema return: ok、bytes、declared_size_bytes、actual_size_bytes、error 和 error_code。
func read_entry(path: String, max_bytes: int = -1) -> Dictionary:
	return _READER.read_entry(
		_handle,
		path,
		max_bytes
	)


## 返回中央目录预检结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 独立的诊断报告。
## [br]
## @schema return: ok、entries、issue_codes 和预算统计。
func get_inspection() -> Dictionary:
	return _READER.get_inspection(_handle)


## 在打开会话的线程关闭快照并归还容量。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 清理结果。
func close() -> Error:
	if _handle.is_empty():
		return OK
	var error: Error = _READER.close_archive(_handle)
	if error == OK:
		_handle.clear()
	return error
