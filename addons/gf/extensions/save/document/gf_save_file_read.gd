# 将文件读取的完整性、错误与原始 JSON 投影封装在 Save 的读取边界内。
extends GFSaveStoreRead


# --- 私有变量 ---

## 保留本次读取的原始观察，文件恢复凭据和精确 JSON 数值绑定到它。
## [br]
## @api private
var _observed: GFStorageReadResult


# --- Godot 生命周期方法 ---

## 复制并分类物理读取结果，保存精确投影与恢复所需的观察身份。
## [br]
## @api private
func _init(observed: GFStorageReadResult) -> void:
	if observed == null:
		super(
			Status.FAILED,
			{},
			ERR_FILE_CANT_READ,
			"Storage returned no observation."
		)
		return
	_observed = observed.duplicate_result()
	var status: Status = Status.LOADED
	if not observed.ok:
		match observed.failure_kind:
			GFStorageReadResult.FailureKind.FUTURE_VERSION:
				status = Status.FUTURE_VERSION
			GFStorageReadResult.FailureKind.MIGRATION_FAILED:
				status = Status.MIGRATION_FAILED
			GFStorageReadResult.FailureKind.NOT_FOUND:
				status = Status.MISSING
			GFStorageReadResult.FailureKind.CORRUPT:
				status = Status.CORRUPT
			_:
				status = Status.FAILED if observed.is_integrity_accepted() else Status.CORRUPT
	elif not observed.is_integrity_accepted():
		status = Status.CORRUPT
	var invalid_integrity: bool = observed.ok and status == Status.CORRUPT
	super(
		status,
		observed.payload,
		ERR_FILE_CORRUPT if invalid_integrity else observed.error_code,
		"Save document integrity was not accepted." if invalid_integrity else observed.error,
		not observed.ok and observed.failure_kind == GFStorageReadResult.FailureKind.CORRUPT
	)


# --- 框架内部方法 ---

## 仅从当前文件观察绑定原始 JSON 投影。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param document: 待绑定的已校验文档。
func bind_document_projection_for_framework(document: GFSaveDocument) -> void:
	document.bind_storage_json_projection_for_framework(_observed)


## 返回恢复所需的文件观察副本。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @return: 来自这次读取的观察。
func get_file_observation_for_framework() -> GFStorageReadResult:
	return _observed.duplicate_result() if _observed != null else null
