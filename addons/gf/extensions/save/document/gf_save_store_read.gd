## 存档后端对一次读取的观察。正文和错误分类在返回后固定，调用方可独立修改取出的正文副本。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since unreleased
class_name GFSaveStoreRead
extends RefCounted


# --- 枚举 ---

## 按存档用例可采取的动作区分后端读取结果。
## [br]
## @api public
## [br]
## @since unreleased
enum Status {
	## 完整性检查通过，get_payload() 返回独立的正文。
	LOADED,
	## 指定目标没有持久化记录。
	MISSING,
	## 记录残缺、结构损坏或未通过完整性检查。
	CORRUPT,
	## 记录由更新版本写入，当前后端无法读取。
	FUTURE_VERSION,
	## 已有记录的存储格式迁移失败。
	MIGRATION_FAILED,
	## 后端因其他错误无法完成读取。
	FAILED,
}


# --- 私有变量 ---

## 保存读取时的状态，用于缺档与损坏恢复决策。
## [br]
## @api private
var _status: Status

## 持有后端交付时的正文快照。
## [br]
## @api private
var _payload: Dictionary

## 保存读取失败的原因码。
## [br]
## @api private
var _error_code: Error

## 保存后端提供的可读错误说明。
## [br]
## @api private
var _error: String

## 区分需要后端原子清理的结构损坏与可重新解析的文档错误。
## [br]
## @api private
var _requires_recovery: bool


# --- Godot 生命周期方法 ---

## 捕获一次读取，成功时复制正文，失败时只保留诊断。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param status: 读取或恢复分类。
## [br]
## @param data: 已通过完整性检查的存档正文。
## [br]
## @param code: 失败原因。
## [br]
## @param message: 供调用方显示的诊断。
## [br]
## @param recovery_required: 损坏观察是否需要后端签发一次性恢复凭据。
## [br]
## @schema data: 项目存档或槽位摘要字段。
func _init(
	status: Status = Status.FAILED,
	data: Dictionary = {},
	code: Error = FAILED,
	message: String = "",
	recovery_required: bool = false
) -> void:
	_status = status
	_payload = data.duplicate(true) if status == Status.LOADED else {}
	_error_code = code
	if status == Status.LOADED:
		_error_code = OK
	elif code == OK:
		_error_code = FAILED
	_error = message
	_requires_recovery = status == Status.CORRUPT and recovery_required


# --- 公共方法 ---

## 返回本次观察对应的存档状态。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 读取状态。
func get_status() -> Status:
	return _status


## 判断覆盖损坏数据前是否需要验证并重置原存储记录。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 后端需要签发一次性重置凭据时为 true。
func requires_recovery() -> bool:
	return _requires_recovery


## 取出独立的正文快照。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 成功时返回正文。
## [br]
## @schema return: 项目存档或槽位摘要字段。
func get_payload() -> Dictionary:
	return _payload.duplicate(true)


## 获取本次读取的错误码。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 成功时为 OK。
func get_error_code() -> Error:
	return _error_code


## 获取本次失败的诊断信息。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 可读错误信息。
func get_error() -> String:
	return _error


## 生成可记录的读取报告。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param include_payload: 是否复制正文。
## [br]
## @return: 读取报告。
## [br]
## @schema return: 含 ok、status、error_code、error 以及可选 payload。
func to_dict(include_payload: bool = true) -> Dictionary:
	var report: Dictionary = {
		"ok": _status == Status.LOADED,
		"status": _status,
		"error_code": _error_code,
		"error": _error,
	}
	if include_payload:
		report["payload"] = get_payload()
	return report


# --- 框架内部方法 ---

## 为通过底层编码读取的文档绑定精确数值投影。直接提供原生值的后端沿用正文。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param _document: 已校验的文档。
func bind_document_projection_for_framework(_document: GFSaveDocument) -> void:
	pass
