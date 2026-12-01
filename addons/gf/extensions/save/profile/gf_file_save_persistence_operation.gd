# 让 Save 操作在观察者存活期间持有原生文件请求，完成时释放该引用。
extends GFSavePersistenceOperation


# --- 常量 ---

## 保留文件观察的恢复授权与编码来源。
## [br]
## @api private
const _FILE_READ = preload("res://addons/gf/extensions/save/document/gf_save_file_read.gd")


# --- 私有变量 ---

## 完成前保留底层请求，信号只弱引用本观察者。
## [br]
## @api private
var _source: GFStorageAsyncOperation


# --- Godot 生命周期方法 ---

## 接管物理请求的观察，支持同步结算和稍后完成。
## [br]
## @api private
func _init(source: GFStorageAsyncOperation, admitted: bool) -> void:
	super(
		source.get_request_id(),
		source.get_operation(),
		admitted
	)
	_source = source
	if source.is_completed():
		_on_completed()
	else:
		var _connected: Error = source.completed.connect(
			_on_completed.unbind(1),
			CONNECT_ONE_SHOT as Object.ConnectFlags
		) as Error


# --- 信号处理函数 ---

## 仅转发当前请求的物理结算，保留校验失败和重置的诊断字段。
## [br]
## @api private
func _on_completed() -> void:
	if _source == null or not _source.is_completed():
		return
	var result: GFStorageAsyncResult = _source.get_result()
	_source = null
	var code: Error = result.get_error_code() if result != null else ERR_FILE_CANT_READ
	var observation: GFSaveStoreRead = null
	var details: Dictionary = {}
	var status: GFSavePersistenceOperation.Status = GFSavePersistenceOperation.Status.SUCCEEDED if code == OK else GFSavePersistenceOperation.Status.FAILED
	match get_operation():
		GFSavePersistenceOperation.OPERATION_LOAD:
			observation = _FILE_READ.new(result.get_read_result() if result != null else null)
			code = observation.get_error_code()
			status = GFSavePersistenceOperation.Status.SUCCEEDED if code == OK else GFSavePersistenceOperation.Status.FAILED
		GFSavePersistenceOperation.OPERATION_SAVE:
			if result != null and result.get_write_failure_kind() == GFStorageAsyncResult.WriteFailureKind.PAYLOAD_INVALID:
				status = GFSavePersistenceOperation.Status.INVALID_PAYLOAD
				details = result.get_write_validation_report()
		GFSavePersistenceOperation.OPERATION_RESET:
			var reset: GFStorageFamilyResetResult = result.get_reset_result() if result != null else null
			code = reset.get_error_code() if reset != null else ERR_INVALID_DATA
			details = reset.to_dict() if reset != null else {}
			status = GFSavePersistenceOperation.Status.SUCCEEDED if reset != null and reset.is_successful() else GFSavePersistenceOperation.Status.FAILED
	var _finished: bool = finish(
		status,
		code,
		observation,
		details
	)
