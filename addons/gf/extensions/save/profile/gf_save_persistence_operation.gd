## 一次 Profile 持久化请求。请求有唯一标识，完成状态在通知观察者前固定，超时观察与物理提交分别处理。
## [br]
## @api public
## [br]
## @category runtime_handle
## [br]
## @since unreleased
class_name GFSavePersistenceOperation
extends RefCounted


# --- 信号 ---

## 请求首次完成时发出，订阅者可直接读取该操作的最终结果。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param operation: 已完成的请求。
signal completed(operation: GFSavePersistenceOperation)


# --- 枚举 ---

## 提交或读取的最终状态。未知写入由调用方在获得新证据前隔离。
## [br]
## @api public
## [br]
## @since unreleased
enum Status {
	## 后端仍在处理，或这次写入仍可能稍后发布。
	PENDING,
	## 后端已确认本次读取、写入或重置成功。
	SUCCEEDED,
	## 后端已确定本次操作失败。
	FAILED,
	## 写入被拒绝，验证细节可用于定位无效分区。
	INVALID_PAYLOAD,
	## 本次写入已停止发布，但后端无法确认此前是否成功写入。
	OUTCOME_UNKNOWN,
}


# --- 常量 ---

## 标识写入请求。
## [br]
## @api public
## [br]
## @since unreleased
const OPERATION_SAVE: StringName = &"save"

## 标识读取请求。
## [br]
## @api public
## [br]
## @since unreleased
const OPERATION_LOAD: StringName = &"load"

## 标识恢复重置请求。
## [br]
## @api public
## [br]
## @since unreleased
const OPERATION_RESET: StringName = &"reset"


# --- 私有变量 ---

## 由后端分配，在活跃和迟到的请求之间保持唯一。
## [br]
## @api private
var _request_id: int

## 创建后类型固定，用于识别读取、写入或恢复。
## [br]
## @api private
var _operation: StringName

## 记录后端是否已接纳可能产生副作用的请求。
## [br]
## @api private
var _admitted: bool

## 首次完成后锁定状态。
## [br]
## @api private
var _status: Status = Status.PENDING

## 只有成功完成的操作携带 OK。
## [br]
## @api private
var _error_code: Error = ERR_BUSY

## 读取成功或失败时保留后端观察。
## [br]
## @api private
var _read: GFSaveStoreRead

## 携带写入校验或恢复诊断，在完成时快照。
## [br]
## @api private
var _details: Dictionary = {}


# --- Godot 生命周期方法 ---

## 创建待完成的后端操作。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param request_id: 后端分配的正数标识。
## [br]
## @param operation: OPERATION_SAVE、OPERATION_LOAD 或 OPERATION_RESET。
## [br]
## @param admitted: 是否已经接纳底层操作。
func _init(
	request_id: int,
	operation: StringName,
	admitted: bool = true
) -> void:
	_request_id = request_id
	_operation = operation
	_admitted = admitted


# --- 公共方法 ---

## 获取请求唯一标识。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 请求唯一标识。
func get_request_id() -> int:
	return _request_id


## 获取请求类型。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 请求类型。
func get_operation() -> StringName:
	return _operation


## 获取后端接纳状态。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 后端接纳状态。
func was_admitted() -> bool:
	return _admitted


## 获取当前完成状态。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 当前完成状态。
func get_status() -> Status:
	return _status


## 获取请求是否已完成。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 请求是否已完成。
func is_completed() -> bool:
	return _status != Status.PENDING


## 获取提交或读取是否成功。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 提交或读取是否成功。
func is_successful() -> bool:
	return _status == Status.SUCCEEDED


## 获取请求错误码。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 请求错误码。
func get_error_code() -> Error:
	return _error_code


## 获取读取观察。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 读取观察。
func get_read_result() -> GFSaveStoreRead:
	return _read


## 取出后端的独立诊断副本。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 诊断快照。
## [br]
## @schema return: 无诊断为空，有效载荷拒绝或重置时包含该操作的诊断字段。
func get_details() -> Dictionary:
	return _details.duplicate(true)


## 发布一次最终结果。读取操作的状态应与读取观察一致。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## 在主线程发布终态。工作线程可通过 finish.call_deferred() 交付结算；直接从工作线程调用返回 false。
## [br]
## @param status: 待发布的终态。
## [br]
## @param code: 成功为 OK，失败为具体原因。
## [br]
## @param observation: 读取操作必填。
## [br]
## @param details: 校验或恢复诊断。
## [br]
## @return: 首次有效发布返回 true。
## [br]
## @schema details: 项目诊断，写入校验报告可含失败路径。
func finish(
	status: Status,
	code: Error,
	observation: GFSaveStoreRead = null,
	details: Dictionary = {}
) -> bool:
	if not Thread.is_main_thread():
		return false
	var write_only: bool = status in [Status.INVALID_PAYLOAD, Status.OUTCOME_UNKNOWN]
	var requires_admission: bool = status in [Status.SUCCEEDED, Status.OUTCOME_UNKNOWN]
	var wrong_kind: bool = write_only and _operation != OPERATION_SAVE
	var denied: bool = requires_admission and not _admitted
	var recognized_kind: bool = _operation in [
		OPERATION_SAVE,
		OPERATION_LOAD,
		OPERATION_RESET,
	]
	if (
		is_completed()
		or _request_id <= 0
		or status <= Status.PENDING
		or status > Status.OUTCOME_UNKNOWN
		or not recognized_kind
		or (status == Status.SUCCEEDED) != (code == OK)
		or wrong_kind
		or denied
	):
		return false
	if _operation == OPERATION_LOAD:
		if (
			observation == null
			or (observation.get_status() == GFSaveStoreRead.Status.LOADED) != (code == OK)
			or observation.get_error_code() != code
		):
			return false
	elif observation != null:
		return false
	_status = status
	_error_code = code
	_read = observation
	_details = details.duplicate(true)
	completed.emit(self)
	return true
