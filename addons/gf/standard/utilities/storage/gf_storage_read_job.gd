# 同步与异步读取共享限长读盘。异步任务独占尚未发布的结果，主线程在工作线程退出后接管。
extends RefCounted


# --- 常量 ---

## 记录文件读取失败的位置。
## [br]
## @api private
const _IO_TRACE = preload("res://addons/gf/standard/utilities/storage/gf_storage_io_trace.gd")

## 所有交付模式共享的纯数据约束。
## [br]
## @api private
const _PayloadValidator = preload("res://addons/gf/standard/utilities/storage/gf_storage_payload_validator.gd")


# --- 私有变量 ---

## 可在执行器内校验的文档版本。零表示普通读取。默认值仅在主线程合并。
## [br]
## @api private
var _direct_version: int = 0

## 工作函数是否在独立线程上运行。
## [br]
## @api private
var _threaded: bool = false

## 持有本次解码结果，移交后立即清空。
## [br]
## @api private
var _result: GFStorageReadResult

## 仅对未暴露给迁移或默认值的独占图创建。
## [br]
## @api private
var _validation: _PayloadValidator

## 启用诊断时记录各段实际执行时间，不包含等待下一帧的时间。
## [br]
## @api private
var _timings: Dictionary = {}


# --- Godot 生命周期方法 ---

## 在提交线程确定处理策略，执行过程中不读取服务的可变配置。
## [br]
## @api private
func _init(
	direct_version: int = 0,
	threaded: bool = false,
	measure: bool = false
) -> void:
	_direct_version = direct_version
	_threaded = threaded
	if measure:
		_timings = {
			"read_usec": 0,
			"decode_usec": 0,
			"validation_usec": 0,
			"validation_slices": 0,
			"max_validation_slice_usec": 0,
			"validation_on_worker": false,
		}


# --- 框架内部方法 ---

## 读盘并解码。只有线程执行器在工作函数内连续完成完整的独占图校验。
## [br]
## @api framework_internal
## [br]
## @param path: 冻结的磁盘目标。
## [br]
## @param codec_options: 本次请求的编解码与修订读取参数。
## [br]
## @return: 返回供 I/O 诊断使用的小型状态，载荷只由本任务持有。
## [br]
## @schema codec_options: 格式、完整性、读取上限与 _gf_revision_context。
## [br]
## @schema return: error_code 为读取错误，job 标记对应的本次任务。
func run(path: String, codec_options: Dictionary) -> Dictionary:
	var start: int = Time.get_ticks_usec() if not _timings.is_empty() else 0
	var bytes: PackedByteArray = read_bytes(
		path,
		GFVariantData.get_option_int(
			codec_options,
			"max_read_bytes",
			64 * 1024 * 1024
		)
	)
	if not _timings.is_empty():
		_timings["read_usec"] = Time.get_ticks_usec() - start
	if _result == null:
		_decode(bytes, codec_options)
		bytes = PackedByteArray()
	if _result.ok and _result.data_version == _direct_version:
		_validation = _PayloadValidator.new()
		if _threaded:
			var _done: bool = advance(0)
	return { "error_code": int(_result.error_code), "job": self }


## 推进独占图校验，零配额用于后台或同步排空。
## [br]
## @api framework_internal
## [br]
## @param budget_usec: 本片允许使用的微秒数。
## [br]
## @param clock: 协作配额使用的时钟，后台连续校验时不需要。
## [br]
## @return: 已经可以交给主线程结算。
func advance(budget_usec: int, clock: GFClock = null) -> bool:
	if _validation == null:
		return true
	var start: int = Time.get_ticks_usec() if not _timings.is_empty() else 0
	var finished: bool = _validation.advance(
		{ "payload": _result.payload, "metadata": _result.metadata },
		budget_usec,
		clock
	)
	if not _timings.is_empty():
		record_validation(
			_timings,
			start,
			false
		)
	return finished


## 已失去领取者时丢弃仅服务于交付的遍历，仍将读盘结果交给正常结算。
## [br]
## @api framework_internal
func discard_validation() -> void:
	_validation = null


## 核对是否执行过可复用的独占图校验。
## [br]
## @api framework_internal
## [br]
## @return: 该任务使用原始解码结果做了校验。
func has_validation() -> bool:
	return _validation != null


## 只接受已完成且通过校验的独占结果。
## [br]
## @api framework_internal
## [br]
## @return: 数据处于纯值约束内。
func is_supported() -> bool:
	return _validation != null and _validation.is_valid()


## 向结算者交出唯一的结果引用。
## [br]
## @api framework_internal
## [br]
## @return: 读取结果，未执行或已交出时为空。
func take_result() -> GFStorageReadResult:
	var result: GFStorageReadResult = _result
	_result = null
	return result


## 交付线程收回工作后使用的脱敏阶段数据。
## [br]
## @api framework_internal
## [br]
## @return: 诊断关闭时为空。
## [br]
## @schema return: read_usec、decode_usec、validation_usec、validation_slices、max_validation_slice_usec 和 validation_on_worker。
func get_timings() -> Dictionary:
	return _timings.duplicate()


## 同步与异步共用的物理读取。只接收完整的非空文档，失败结果由 take_result 取走。
## [br]
## @api framework_internal
## [br]
## @param path: 已解析并确认归属的物理文件路径。
## [br]
## @param read_limit: 本次读取的最大字节数。
## [br]
## @param report_errors: 同步入口记录打开和短读错误，异步入口只返回诊断。
## [br]
## @return: 成功时为文件全部字节，失败时为空。
func read_bytes(
	path: String,
	read_limit: int,
	report_errors: bool = false
) -> PackedByteArray:
	if path.is_empty():
		return _read_failure(
			"Storage path is invalid",
			ERR_INVALID_PARAMETER,
			GFStorageReadResult.FailureKind.INVALID_REQUEST
		)
	if not FileAccess.file_exists(path):
		return _read_failure(
			"File not found",
			ERR_FILE_NOT_FOUND,
			GFStorageReadResult.FailureKind.NOT_FOUND
		)

	var file: FileAccess = _IO_TRACE.open(path, FileAccess.READ)
	if file == null:
		var open_error: Error = FileAccess.get_open_error()
		if report_errors:
			push_error(
				"[GFStorageUtility][storage_utility.file_open_read_failed] Cannot read file: %s, error code: %s."
				% [path, open_error]
			)
		return _read_failure(
			"File open failed: %s" % error_string(open_error),
			open_error if report_errors else ERR_FILE_CANT_OPEN,
			GFStorageReadResult.FailureKind.IO_FAILED
		)
	var expected_length: int = file.get_length()
	if read_limit <= 0:
		file.close()
		return _read_failure(
			"Read byte limit must be positive",
			ERR_INVALID_PARAMETER,
			GFStorageReadResult.FailureKind.INVALID_REQUEST
		)
	if expected_length > read_limit:
		file.close()
		return _read_failure(
			"File exceeds max_read_bytes",
			ERR_OUT_OF_MEMORY,
			GFStorageReadResult.FailureKind.LIMIT_EXCEEDED
		)
	if expected_length <= 0:
		file.close()
		return _read_failure(
			"File is empty",
			ERR_FILE_CORRUPT,
			GFStorageReadResult.FailureKind.CORRUPT
		)
	var bytes: PackedByteArray = file.get_buffer(expected_length)
	var read_error: Error = file.get_error()
	file.close()
	if (
		bytes.size() != expected_length
		or (
			read_error != OK
			and read_error != ERR_FILE_EOF
		)
	):
		var reported: Error = read_error if read_error not in [OK, ERR_FILE_EOF] else ERR_FILE_CANT_READ
		if report_errors:
			push_error(
				"[GFStorageUtility][storage_utility.file_read_incomplete] Cannot read the complete file: %s, error code: %s."
				% [path, reported]
			)
		return _read_failure(
			"File read failed: %s" % error_string(reported),
			reported,
			GFStorageReadResult.FailureKind.IO_FAILED
		)
	return bytes


## 统一记录独占图的切片和变换后不可暂停的最终校验。两段互不计入对方的统计。
## [br]
## @api framework_internal
## [br]
## @param metrics: 已启用计时的本次请求记录。
## [br]
## @param start_usec: 当前片或最终校验的开始时间。
## [br]
## @param final_graph: 是否在主线程检查变换后结果。
## [br]
## @schema metrics: 原始图的 validation_usec、validation_slices、max_validation_slice_usec、validation_on_worker，以及变换后图的 final_validation_usec。
static func record_validation(
	metrics: Dictionary,
	start_usec: int,
	final_graph: bool
) -> void:
	var elapsed: int = Time.get_ticks_usec() - start_usec
	if final_graph:
		metrics["final_validation_usec"] = elapsed
		return
	metrics["validation_usec"] += elapsed
	metrics["validation_slices"] += 1
	metrics["validation_on_worker"] = not Thread.is_main_thread()
	metrics["max_validation_slice_usec"] = maxi(
		elapsed,
		GFVariantData.get_option_int(metrics, "max_validation_slice_usec")
	)


## 将文件准备或修订读取失败映射到一致的读取错误分类。
## [br]
## @api framework_internal
## [br]
## @param error: 读取失败时的错误码。
## [br]
## @return: 对应读取结果的失败类别。
static func classify_failure(error: Error) -> GFStorageReadResult.FailureKind:
	match error:
		OK:
			return GFStorageReadResult.FailureKind.NONE
		ERR_INVALID_PARAMETER:
			return GFStorageReadResult.FailureKind.INVALID_REQUEST
		ERR_FILE_NOT_FOUND:
			return GFStorageReadResult.FailureKind.NOT_FOUND
		ERR_FILE_CORRUPT:
			return GFStorageReadResult.FailureKind.CORRUPT
		ERR_UNAVAILABLE:
			return GFStorageReadResult.FailureKind.UNAVAILABLE
		_:
			return GFStorageReadResult.FailureKind.IO_FAILED


# --- 私有/辅助方法 ---

## 记录带分类的失败并阻止后续解码。
## [br]
## @api private
func _read_failure(
	message: String,
	error: Error,
	kind: GFStorageReadResult.FailureKind
) -> PackedByteArray:
	_result = GFStorageReadResult.new().configure_failure(
		message,
		error,
		{},
		GFStorageReadResult.IntegrityStatus.NOT_CHECKED,
		0,
		kind
	)
	return PackedByteArray()


## 读取本次修订并由 codec 校验物理文档，保留原始结果供后续迁移或独占交付。
## [br]
## @api private
func _decode(bytes: PackedByteArray, codec_options: Dictionary) -> void:
	var start: int = Time.get_ticks_usec() if not _timings.is_empty() else 0
	var revision: GFStorageRevisionResult = GFStorageRevisionStore.read_for_framework(GFVariantData.get_option_dictionary(codec_options, "_gf_revision_context"))
	if revision.get_status() in [GFStorageRevisionResult.Status.AVAILABLE, GFStorageRevisionResult.Status.UNSUPPORTED]:
		_result = GFStorageCodec.new().decode(bytes, codec_options)
		_result.capture_revision_for_framework(revision)
	else:
		var _empty: PackedByteArray = _read_failure(
			"Committed revision could not be read",
			revision.get_error_code(),
			classify_failure(revision.get_error_code())
		)
	if not _timings.is_empty():
		_timings["decode_usec"] = Time.get_ticks_usec() - start
