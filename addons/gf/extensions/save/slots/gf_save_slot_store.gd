## 版本化槽位的读写用例。统一校验文档、迁移分区并生成摘要，后端按槽位提交完整记录。
## [br]
## @api public
## [br]
## @category protocol
## [br]
## @since unreleased
class_name GFSaveSlotStore
extends Resource


# --- 常量 ---

## 检查文件槽元数据与载荷能否持久化的校验脚本。
## [br]
## @api private
## [br]
const _GF_SAVE_PERSISTED_VALUE_VALIDATOR = preload("res://addons/gf/extensions/save/core/gf_save_persisted_value_validator.gd")


# --- 私有变量 ---

## 为缺失元数据更新时间提供默认 Unix 时间戳的时钟。
## [br]
## @api private
## [br]
var _clock: GFClock = GFClock.new()


# --- 公共方法 ---

## 设置缺省元数据时间戳使用的墙上时钟。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param clock: 新时钟。
## [br]
## @return 时钟合法并完成设置时返回 true。
func set_clock(clock: GFClock) -> bool:
	if clock == null:
		return false
	_clock = clock
	return true


## 获取缺省元数据时间戳使用的时钟。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 当前时钟。
func get_clock() -> GFClock:
	return _clock


## 保存版本化槽位文档和元数据。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引；必须大于等于 0。
## [br]
## @param document: 项目聚合后的版本化存档文档。
## [br]
## @param metadata: 槽位摘要元数据。
## [br]
## @return Godot 的 `Error` 结果码。
## [br]
## @schema metadata: Dictionary，通常来自 GFSaveSlotMetadata.to_dict()。
func save_slot(
	slot_index: int,
	document: GFSaveDocument,
	metadata: Dictionary = {}
) -> Error:
	if not _can_access_slot(slot_index, "save_slot"):
		return ERR_INVALID_PARAMETER
	if document == null:
		push_error("[GFSaveSlotStore][save_slot_store.missing_document] save_slot failed: document is null.")
		return ERR_INVALID_PARAMETER
	var document_validation: Dictionary = document.validate_document()
	if not GFVariantData.get_option_bool(
		document_validation,
		"ok",
		false
	):
		push_error("[GFSaveSlotStore][save_slot_store.invalid_document] save_slot failed: document is invalid.")
		return ERR_INVALID_DATA
	var document_payload: Dictionary = document.to_dict()
	if not _validate_persisted_value(
		document_payload,
		"document",
		"save_slot"
	):
		return ERR_INVALID_DATA
	if not _validate_persisted_value(
		metadata,
		"metadata",
		"save_slot"
	):
		return ERR_INVALID_DATA
	if not _metadata_matches_document(metadata, document):
		push_error("[GFSaveSlotStore][save_slot_store.metadata_schema_mismatch] save_slot failed: metadata schema does not match document.")
		return ERR_INVALID_DATA

	var snapshot: GFSaveDocument = document.duplicate_document()
	var metadata_payload: Dictionary = _make_metadata_payload(
		slot_index,
		metadata,
		snapshot
	)
	return _commit_slot(
		slot_index,
		snapshot,
		metadata_payload
	)


## 读取、迁移并校验槽位文档。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @param target_schema: 可选目标 schema；提供后要求最终版本完全匹配。
## [br]
## @param migrations: 可选迁移注册表；旧版本文档需要迁移时必须提供。
## [br]
## @param context: 项目定义的迁移上下文。
## [br]
## @schema context: Dictionary with caller-defined ephemeral migration data.
## [br]
## @return 强类型读取结果。
func load_slot(
	slot_index: int,
	target_schema: GFSaveDocumentSchema = null,
	migrations: GFSaveMigrationRegistry = null,
	context: Dictionary = {}
) -> GFSaveDocumentReadResult:
	if not _can_access_slot(slot_index, "load_slot"):
		return _make_document_read_failure(ERR_INVALID_PARAMETER, "Slot cannot be accessed.")
	return _decode_slot_document(
		_read_document(slot_index),
		target_schema,
		migrations,
		context
	)


## 读取槽位元数据。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return 槽位元数据；读取失败时为空字典。
## [br]
## @schema return: Dictionary，通常兼容 GFSaveSlotMetadata.to_dict()。
func load_slot_metadata(slot_index: int) -> Dictionary:
	if not _can_access_slot(slot_index, "load_slot_metadata"):
		return {}
	var observation: GFSaveStoreRead = _read_metadata(slot_index)
	if observation == null or observation.get_status() != GFSaveStoreRead.Status.LOADED:
		return {}
	return observation.get_payload()


## 检查槽位是否同时具备正文和摘要。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return 同时存在数据和元数据时返回 true。
func has_slot(slot_index: int) -> bool:
	if not _can_access_slot(slot_index, "has_slot"):
		return false
	return _contains_slot(slot_index)


## 删除槽位正文和摘要。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return 删除完整记录时返回 OK，缺失记录时返回 ERR_FILE_NOT_FOUND。
func delete_slot(slot_index: int) -> Error:
	if not _can_access_slot(slot_index, "delete_slot"):
		return ERR_INVALID_PARAMETER
	return _remove_slot(slot_index)


## 枚举现有槽位摘要。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 槽位摘要数组。
## [br]
## @schema return: Array[Dictionary]，每项包含 slot_index、slot_id、metadata，以及来自 metadata.updated_at_unix 的领域更新时间 modified_time: int；它不是文件系统 mtime。
func list_slots() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var slot_indices: Array[int] = _list_indices()
	slot_indices.sort()
	for slot_index: int in slot_indices:
		var observation: GFSaveStoreRead = _read_metadata(slot_index)
		if observation == null or observation.get_status() != GFSaveStoreRead.Status.LOADED:
			continue
		var metadata: Dictionary = observation.get_payload()
		result.append(
			{
				"slot_index": slot_index,
				"slot_id": GFVariantData.get_option_string_name(
					metadata,
					"slot_id",
					StringName(str(slot_index))
				),
				"metadata": metadata,
				"modified_time": GFVariantData.get_option_int(metadata, "updated_at_unix"),
			}
		)
	return result


# --- 可重写钩子 / 虚方法 ---

## 按普通读档的检查顺序解析正文，执行可选迁移并绑定同一次读取的来源。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param read_result: 后端对本次读取的观察。
## [br]
## @param target_schema: 可选目标 schema。
## [br]
## @param migrations: 可选迁移注册表。
## [br]
## @param context: 传给迁移步骤的临时上下文。
## [br]
## @schema context: Dictionary，由调用方定义。
## [br]
## @return: 包含文档或具体失败原因的读取结果。
func _decode_slot_document(
	read_result: GFSaveStoreRead,
	target_schema: GFSaveDocumentSchema,
	migrations: GFSaveMigrationRegistry,
	context: Dictionary
) -> GFSaveDocumentReadResult:
	if read_result == null:
		return _make_document_read_failure(ERR_FILE_CANT_READ, "Slot store returned no observation.")
	if read_result.get_status() != GFSaveStoreRead.Status.LOADED:
		return _make_document_read_failure(
			read_result.get_error_code(),
			read_result.get_error(),
			read_result
		)
	var payload: Dictionary = read_result.get_payload()
	var inspection: Dictionary = GFSaveDocument.inspect_dict(payload)
	if not GFVariantData.get_option_bool(
		inspection,
		"ok",
		false
	):
		return _make_document_read_failure(
			ERR_FILE_CORRUPT,
			_get_first_validation_message(inspection, "Save document is malformed."),
			read_result,
			inspection
		)
	var document: GFSaveDocument = GFSaveDocument.from_dict(payload)
	if document == null:
		return _make_document_read_failure(
			ERR_FILE_CORRUPT,
			"Save document could not be parsed.",
			read_result,
			inspection
		)
	if target_schema == null:
		read_result.bind_document_projection_for_framework(document)
		return _make_document_read_success(
			document,
			read_result,
			null,
			inspection
		)
	var migration_result: GFSaveMigrationResult = null
	if migrations != null:
		migration_result = migrations.migrate(
			document,
			target_schema,
			context
		)
		if not migration_result.is_successful():
			return _make_document_read_failure(
				migration_result.get_error_code(),
				migration_result.get_error(),
				read_result,
				{},
				migration_result
			)
		document = migration_result.get_document()
	var validation: Dictionary = target_schema.validate_document(document, true)
	if not GFVariantData.get_option_bool(
		validation,
		"ok",
		false
	):
		return _make_document_read_failure(
			ERR_INVALID_DATA,
			_get_first_validation_message(validation, "Save document does not match the target schema."),
			read_result,
			validation,
			migration_result
		)
	read_result.bind_document_projection_for_framework(document)
	return _make_document_read_success(
		document,
		read_result,
		migration_result,
		validation
	)


## 检查后端是否就绪并接受当前槽位。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param _slot_index: 槽位索引。
## [br]
## @param _operation: 调用入口，用于诊断。
## [br]
## @return: 是否可访问。
func _accept_slot(_slot_index: int, _operation: String) -> bool:
	return true


## 以一次提交发布正文和摘要，失败时保留上一份完整记录。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param _slot_index: 槽位索引。
## [br]
## @param _document: 已验证的版本化正文。
## [br]
## @param _metadata: 已验证的摘要。
## [br]
## @return: 提交结果。
## [br]
## @schema _metadata: 含槽位、模式和更新时间的摘要。
func _commit_slot(
	_slot_index: int,
	_document: GFSaveDocument,
	_metadata: Dictionary
) -> Error:
	return ERR_UNAVAILABLE


## 读取槽位正文并报告缺失和损坏。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param _slot_index: 槽位索引。
## [br]
## @return: 读取观察。
func _read_document(_slot_index: int) -> GFSaveStoreRead:
	return null


## 读取槽位摘要并报告缺失和损坏。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param _slot_index: 槽位索引。
## [br]
## @return: 读取观察。
func _read_metadata(_slot_index: int) -> GFSaveStoreRead:
	return null


## 检查正文与摘要是否齐全。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param _slot_index: 槽位索引。
## [br]
## @return: 完整记录存在时为 true。
func _contains_slot(_slot_index: int) -> bool:
	return false


## 删除完整记录，报告缺失或残缺的槽位。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param _slot_index: 槽位索引。
## [br]
## @return: 删除结果。
func _remove_slot(_slot_index: int) -> Error:
	return ERR_UNAVAILABLE


## 枚举正文和摘要均存在的槽位，每个索引只出现一次。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @return: 完整槽位的索引。
func _list_indices() -> Array[int]:
	return []


# --- 私有/辅助方法 ---

## 先校验公共索引，再由后端校验访问条件。
## [br]
## @api private
## [br]
func _can_access_slot(slot_index: int, operation: String) -> bool:
	if slot_index < 0:
		push_error(
			"[GFSaveSlotStore][save_slot_store.invalid_slot_index] %s failed: slot_index must be at least 0; received %d."
			% [operation, slot_index]
		)
		return false
	return _accept_slot(slot_index, operation)


## 使用 Save 持久化值校验器检查数据并报告失败路径与原因。
## [br]
## @api private
## [br]
func _validate_persisted_value(
	value: Variant,
	label: String,
	operation: String
) -> bool:
	var report: Dictionary = _GF_SAVE_PERSISTED_VALUE_VALIDATOR.validate(value)
	if GFVariantData.get_option_bool(
		report,
		"ok",
		false
	):
		return true
	push_error(
		"[GFSaveSlotStore][save_slot_store.unpersistable_value] %s failed: %s at %s cannot be persisted: %s."
		% [
			operation,
			label,
			GFVariantData.get_option_string(
				report,
				"path",
				"$"
			),
			GFVariantData.get_option_string(
				report,
				"error",
				"invalid_value"
			),
		]
	)
	return false


## 复制元数据并补入槽位标识、缺省更新时间和文档 schema 信息。
## [br]
## @api private
## [br]
func _make_metadata_payload(
	slot_index: int,
	metadata: Dictionary,
	document: GFSaveDocument
) -> Dictionary:
	var payload: Dictionary = metadata.duplicate(true)
	if not payload.has("slot_index"):
		payload["slot_index"] = slot_index
	if not payload.has("slot_id"):
		payload["slot_id"] = StringName(str(slot_index))
	if not payload.has("updated_at_unix"):
		payload["updated_at_unix"] = _clock.get_unix_time_seconds()
	payload["schema_id"] = document.get_schema_id()
	payload["schema_version"] = document.get_schema_version()
	return payload


## metadata 未声明 schema ID 时接受，否则同时比较文档 schema ID 与版本。
## [br]
## @api private
## [br]
func _metadata_matches_document(metadata: Dictionary, document: GFSaveDocument) -> bool:
	var metadata_schema_id: StringName = GFVariantData.get_option_string_name(metadata, "schema_id")
	if metadata_schema_id == &"":
		return true
	return (metadata_schema_id == document.get_schema_id() and GFVariantData.get_option_int(metadata, "schema_version") == document.get_schema_version())


## 构造成功读取结果；迁移结果表明已迁移时使用 migrated 状态。
## [br]
## @api private
## [br]
func _make_document_read_success(
	document: GFSaveDocument,
	storage_result: GFSaveStoreRead,
	migration_result: GFSaveMigrationResult,
	validation_report: Dictionary
) -> GFSaveDocumentReadResult:
	var result: GFSaveDocumentReadResult = GFSaveDocumentReadResult.new()
	var status: StringName = GFSaveDocumentReadResult.STATUS_LOADED
	if migration_result != null and migration_result.was_migrated():
		status = GFSaveDocumentReadResult.STATUS_MIGRATED
	result._gf_configure(
		status,
		document,
		storage_result,
		migration_result,
		validation_report,
		OK,
		""
	)
	return result


## 构造 failed 状态读取结果并附上 Storage、校验与迁移信息。
## [br]
## @api private
## [br]
func _make_document_read_failure(
	error_code: Error,
	error: String,
	storage_result: GFSaveStoreRead = null,
	validation_report: Dictionary = {},
	migration_result: GFSaveMigrationResult = null
) -> GFSaveDocumentReadResult:
	var result: GFSaveDocumentReadResult = GFSaveDocumentReadResult.new()
	result._gf_configure(
		GFSaveDocumentReadResult.STATUS_FAILED,
		null,
		storage_result,
		migration_result,
		validation_report,
		error_code,
		error
	)
	return result


## 返回报告第一条 issue 的消息；无 issue 时使用 fallback。
## [br]
## @api private
## [br]
func _get_first_validation_message(report: Dictionary, fallback: String) -> String:
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	if issues.is_empty():
		return fallback
	var first_issue: Dictionary = GFVariantData.as_dictionary(issues[0])
	return GFVariantData.get_option_string(
		first_issue,
		"message",
		fallback
	)
