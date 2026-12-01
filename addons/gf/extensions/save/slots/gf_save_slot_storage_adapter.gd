## GFSaveSlotStorageAdapter: 使用 GFStorageUtility 的槽位文件适配器。
##
## 把逻辑槽位索引映射到可配置的数据/元数据文件名，并通过 GFStorageUtility
## 的通用字典事务 API 完成持久化。该类不定义项目存档字段，也不绑定 UI。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 8.0.0
class_name GFSaveSlotStorageAdapter
extends GFSaveSlotStore


# --- 常量 ---

## 把文件完整性结果转换为槽位读取观察。
## [br]
## @api private
const _FILE_READ = preload("res://addons/gf/extensions/save/document/gf_save_file_read.gd")

## 二进制槽位正文的可选物理字段，按分区保存原生载荷无法表达的 JSON 编码。
## [br]
## @api private
const _BINARY_JSON_SECTIONS: String = "_gf_slot_json_sections_v1"

## JSON 文件中按原生字典编码写入的分区。属性应用直接消费这些分区恢复后的载荷。
## [br]
## @api private
const _NATIVE_JSON_SECTIONS: String = "_gf_slot_native_sections_v1"

## 验证槽位文件名是否为合法逻辑存储路径的脚本。
## [br]
## @api private
## [br]
const _GF_STORAGE_FAMILY_STORE_SCRIPT = preload("res://addons/gf/standard/utilities/storage/gf_storage_family_store.gd")

## 默认槽位数据文件模板。
## [br]
## @api public
## [br]
## @since 8.0.0
const DEFAULT_DATA_FILE_TEMPLATE: String = "slot_{index}_data.sav"

## 默认槽位元数据文件模板。
## [br]
## @api public
## [br]
## @since 8.0.0
const DEFAULT_METADATA_FILE_TEMPLATE: String = "slot_{index}_meta.sav"


# --- 导出变量 ---

## 数据文件模板，支持 `{index}` 占位符。
## [br]
## @api public
## [br]
## @since 8.0.0
@export var data_file_template: String = DEFAULT_DATA_FILE_TEMPLATE

## 元数据文件模板，支持 `{index}` 占位符。
## [br]
## @api public
## [br]
## @since 8.0.0
@export var metadata_file_template: String = DEFAULT_METADATA_FILE_TEMPLATE


# --- 私有变量 ---

## 执行槽位文件读写的底层 Storage Utility。
## [br]
## @api private
## [br]
var _storage: GFStorageUtility = null


# --- 公共方法 ---

## 设置底层存储工具。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param storage: 底层 GFStorageUtility。
## [br]
## @param clock: 可选墙上时钟；为空时保留当前时钟。
## [br]
## @return 当前适配器。
func setup(storage: GFStorageUtility, clock: GFClock = null) -> GFSaveSlotStorageAdapter:
	_storage = storage
	if clock != null:
		var _configured_clock: bool = set_clock(clock)
	return self


## 获取底层存储工具。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @return 当前 GFStorageUtility；未配置时返回 null。
func get_storage() -> GFStorageUtility:
	return _storage


## 在摘要缺失或损坏时读取可恢复的正文。沿用 Storage 的事务恢复和目标 schema 校验，只返回文档。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @param target_schema: 必须提供的项目目标 schema。
## [br]
## @param migrations: 可选迁移注册表，迁移仅作用于返回的文档。
## [br]
## @param context: 传给迁移步骤的临时上下文。
## [br]
## @schema context: Dictionary，由调用方定义。
## [br]
## @return: 正文的读取结果。其他存储错误和不受支持的版本保留原诊断。
func recover_slot_document(
	slot_index: int,
	target_schema: GFSaveDocumentSchema,
	migrations: GFSaveMigrationRegistry = null,
	context: Dictionary = {}
) -> GFSaveDocumentReadResult:
	var read: GFSaveStoreRead
	if (
		slot_index < 0
		or target_schema == null
		or not _accept_slot(slot_index, "recover_slot_document")
	):
		read = GFSaveStoreRead.new(
			GFSaveStoreRead.Status.FAILED,
			{},
			ERR_INVALID_PARAMETER,
			"Slot recovery requires an accessible slot and a target schema."
		)
	else:
		read = _read_slot_files(slot_index, true)
	return _decode_slot_document(
		read,
		target_schema,
		migrations,
		context
	)


## 生成槽位数据文件名。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return 数据文件名。
func get_data_file_name(slot_index: int) -> String:
	return _format_slot_file_name(data_file_template, slot_index)


## 生成槽位元数据文件名。
## [br]
## @api public
## [br]
## @since 8.0.0
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return 元数据文件名。
func get_metadata_file_name(slot_index: int) -> String:
	return _format_slot_file_name(metadata_file_template, slot_index)


## 构建并校验一个槽位的文件计划。
##
## 该方法不要求先配置 Storage，可供同步桥在访问任一后端前完成 portable logical identity 模板预检。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param slot_index: 槽位索引；必须大于等于 0。
## [br]
## @return: 文件计划。
## [br]
## @schema return: Dictionary，包含 ok、error、data_file_name、metadata_file_name、data_target、metadata_target。
func build_slot_file_plan(slot_index: int) -> Dictionary:
	var result: Dictionary = {
		"ok": false,
		"error": "",
		"data_file_name": "",
		"metadata_file_name": "",
		"data_target": "",
		"metadata_target": "",
	}
	if slot_index < 0:
		result["error"] = "slot_index must be at least 0; received %d" % slot_index
		return result
	if not data_file_template.contains("{index}"):
		result["error"] = "data_file_template must contain {index}"
		return result
	if not metadata_file_template.contains("{index}"):
		result["error"] = "metadata_file_template must contain {index}"
		return result

	var data_file_name: String = _format_slot_file_name(data_file_template, slot_index)
	var metadata_file_name: String = _format_slot_file_name(metadata_file_template, slot_index)
	var data_target: String = (data_file_name if _GF_STORAGE_FAMILY_STORE_SCRIPT.is_valid_logical_file_path_for_framework(data_file_name) else "")
	var metadata_target: String = (metadata_file_name if _GF_STORAGE_FAMILY_STORE_SCRIPT.is_valid_logical_file_path_for_framework(metadata_file_name) else "")
	result["data_file_name"] = data_file_name
	result["metadata_file_name"] = metadata_file_name
	result["data_target"] = data_target
	result["metadata_target"] = metadata_target
	if data_target.is_empty() or metadata_target.is_empty():
		result["error"] = "File templates do not resolve to valid storage targets"
		return result
	if data_target == metadata_target:
		result["error"] = "Data and metadata templates resolve to the same storage target: %s" % data_target
		return result
	result["ok"] = true
	return result


# --- 可重写钩子 / 虚方法 ---

## 检查后端是否就绪并接受当前槽位。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @param operation: 调用入口，用于诊断。
## [br]
## @return: 是否可访问。
func _accept_slot(slot_index: int, operation: String) -> bool:
	if _storage == null:
		push_error("[GFSaveSlotStorageAdapter][save_slot_storage_adapter.missing_storage] %s failed: storage is null." % operation)
		return false
	return _validate_file_templates(slot_index, operation)


## 以一次提交发布正文和摘要，失败时保留上一份完整记录。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @param document: 已验证的版本化正文。
## [br]
## @param metadata: 已验证的摘要。
## [br]
## @return: 提交结果。
## [br]
## @schema metadata: 含槽位、模式和更新时间的摘要。
func _commit_slot(
	slot_index: int,
	document: GFSaveDocument,
	metadata: Dictionary
) -> Error:
	var payload: Dictionary = document.to_dict()
	var sections: Dictionary = GFVariantData.as_dictionary(payload.get("sections"))
	var binary_projections: Dictionary = {}
	var native_sections: Array[String] = []
	var write_json: bool = _storage.file_format == GFStorageCodec.Format.JSON
	if write_json:
		if not _encode_native_json_field(payload, "metadata"):
			return ERR_INVALID_DATA
		var summary: Dictionary = GFVariantJsonCodec.encode_native_json_for_framework(metadata)
		if not GFResultDictionary.is_ok(summary):
			return ERR_INVALID_DATA
		metadata = GFVariantData.as_dictionary(summary.get("value"))
	for section: GFSaveSection in document.get_sections():
		var section_id: String = String(section.get_section_id())
		var record: Dictionary = GFVariantData.as_dictionary(sections.get(section_id))
		var source: Dictionary = section.get_storage_json_projection_for_framework()
		if write_json:
			if not _encode_native_json_field(record, "metadata"):
				return ERR_INVALID_DATA
			if section.has_native_slot_payload_for_framework():
				native_sections.append(section_id)
				if source.is_empty() and not _encode_native_json_field(record, "payload"):
					return ERR_INVALID_DATA
		if source.is_empty():
			continue
		var observed: Variant = source.get("result")
		if not observed is GFStorageReadResult:
			return ERR_INVALID_DATA
		var observation: GFStorageReadResult = observed
		var path: Array = [
			GFStorageCodec.PAYLOAD_KEY,
			"sections",
			section_id,
			"payload",
		]
		if source.get("path") != path:
			return ERR_INVALID_DATA
		var original: Dictionary = GFVariantData.as_dictionary(observation.payload.get("sections"))
		var original_record: Dictionary = GFVariantData.as_dictionary(original.get(section_id))
		if not original_record.has("payload") or not section.matches_payload_for_framework(original_record.get("payload")):
			return ERR_INVALID_DATA
		var raw: Dictionary = observation.get_json_write_projection_for_framework(
			path,
			original_record.get("payload")
		)
		if not GFResultDictionary.is_ok(raw):
			return ERR_INVALID_DATA
		if write_json:
			record["payload"] = raw.get("value")
		elif not section.matches_payload_for_framework(raw.get("value")):
			binary_projections[section_id] = {
				"payload": raw.get("value"),
				"native_sha256": _binary_payload_digest(record.get("payload")),
				"native": section.has_native_slot_payload_for_framework(),
			}
	if not binary_projections.is_empty():
		if _validated_binary_projection(sections, binary_projections).is_empty():
			return ERR_INVALID_DATA
		payload[_BINARY_JSON_SECTIONS] = binary_projections
	if not native_sections.is_empty():
		payload[_NATIVE_JSON_SECTIONS] = native_sections
	return _storage.save_data_group({ get_data_file_name(slot_index): payload, get_metadata_file_name(slot_index): metadata })


## 读取槽位正文并报告缺失和损坏。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return: 读取观察。
func _read_document(slot_index: int) -> GFSaveStoreRead:
	return _read_slot_files(slot_index, false)


## 读取槽位摘要并报告缺失和损坏。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return: 读取观察。
func _read_metadata(slot_index: int) -> GFSaveStoreRead:
	if not _storage.has_file(get_data_file_name(slot_index)):
		return null
	return _FILE_READ.new(_storage.load_data(get_metadata_file_name(slot_index)))


## 检查正文与摘要是否齐全。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return: 完整记录存在时为 true。
func _contains_slot(slot_index: int) -> bool:
	return _storage.has_file(get_data_file_name(slot_index)) and _storage.has_file(get_metadata_file_name(slot_index))


## 删除完整记录，报告缺失或残缺的槽位。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @param slot_index: 槽位索引。
## [br]
## @return: 删除结果。
func _remove_slot(slot_index: int) -> Error:
	var data_error: Error = _storage.delete_file(get_data_file_name(slot_index))
	var metadata_error: Error = _storage.delete_file(get_metadata_file_name(slot_index))
	if data_error == OK and metadata_error == OK:
		return OK
	if data_error != OK and data_error != ERR_FILE_NOT_FOUND:
		return data_error
	if metadata_error != OK and metadata_error != ERR_FILE_NOT_FOUND:
		return metadata_error
	return ERR_FILE_NOT_FOUND


## 枚举正文和摘要均存在的槽位，每个索引只出现一次。
## [br]
## @api protected
## [br]
## @since unreleased
## [br]
## @return: 完整槽位的索引。
func _list_indices() -> Array[int]:
	if _storage == null:
		return []

	var metadata_files: PackedStringArray = _storage.list_files(
		"",
		"",
		true
	)
	var slot_indices: Array[int] = []
	for file_name: String in metadata_files:
		var slot_index: int = _parse_slot_index_from_file_name(file_name, metadata_file_template)
		if (
			slot_index < 0
			or slot_indices.has(slot_index)
			or not has_slot(slot_index)
		):
			continue
		slot_indices.append(slot_index)

	return slot_indices


# --- 私有/辅助方法 ---

## 读取同一组正文与摘要。显式恢复只豁免摘要的缺失和内容损坏。
## [br]
## @api private
func _read_slot_files(slot_index: int, recover_document: bool) -> GFSaveStoreRead:
	var document: GFSaveStoreRead = _read_slot_body(slot_index)
	if document.get_status() not in [GFSaveStoreRead.Status.LOADED, GFSaveStoreRead.Status.MISSING]:
		return document
	var observed: GFStorageReadResult = _storage.load_data(get_metadata_file_name(slot_index))
	var summary: GFSaveStoreRead = _FILE_READ.new(observed)
	if recover_document and document.get_status() == GFSaveStoreRead.Status.LOADED:
		if summary.get_status() == GFSaveStoreRead.Status.MISSING:
			return document
		if (
			observed != null
			and observed.payload_corrupt_for_framework
			and summary.requires_recovery()
		):
			return document
		if (
			observed != null
			and observed.ok
			and not observed.is_integrity_accepted()
		):
			return document
	if summary.get_status() not in [GFSaveStoreRead.Status.LOADED, GFSaveStoreRead.Status.MISSING]:
		return summary
	if document.get_status() != summary.get_status():
		return GFSaveStoreRead.new(
			GFSaveStoreRead.Status.CORRUPT,
			{},
			ERR_FILE_CORRUPT,
			"Slot document and metadata are incomplete."
		)
	return document


## 从已验收的二进制正文恢复文件层的分区编码；逻辑文档和 Storage 迁移结果仍使用原生载荷。
## [br]
## @api private
func _read_slot_body(slot_index: int) -> GFSaveStoreRead:
	var format: GFStorageCodec.Format = _storage.file_format
	var result: GFStorageReadResult = _storage.load_data_with_json_projection_for_framework(get_data_file_name(slot_index))
	if (
		result == null
		or not result.ok
		or not result.is_integrity_accepted()
	):
		return _FILE_READ.new(result)
	if format == GFStorageCodec.Format.JSON:
		return _read_json_slot_body(result)
	var sections: Dictionary = GFVariantData.as_dictionary(result.payload.get("sections"))
	var native_sections: Dictionary = {}
	for id: Variant in sections:
		native_sections[id] = true
	if not result.payload.has(_BINARY_JSON_SECTIONS):
		return _FILE_READ.new(
			result,
			null,
			native_sections
		)
	var observed: GFStorageReadResult = result.duplicate_result()
	var encoded: Variant = observed.payload.get(_BINARY_JSON_SECTIONS)
	var _removed: bool = observed.payload.erase(_BINARY_JSON_SECTIONS)
	if encoded is Dictionary:
		var encoded_sections: Dictionary = encoded
		if observed.migrated and encoded_sections.is_empty():
			return _FILE_READ.new(
				observed,
				null,
				native_sections
			)
		var defaults: Dictionary = GFVariantData.as_dictionary(result.applied_defaults_for_framework.get("sections"))
		var tree: Dictionary = _validated_binary_projection(
			sections,
			encoded_sections,
			defaults
		)
		if not tree.is_empty():
			var projection: GFStorageReadResult = observed
			if observed.migrated:
				# 原物理观察继续报告迁移；仅为精确匹配的当前分区签发逻辑投影。
				projection = GFStorageReadResult.new().configure_success(observed.payload)
			projection.capture_json_projection_for_framework(tree)
			for id: Variant in encoded_sections:
				var entry: Dictionary = GFVariantData.as_dictionary(encoded_sections[id])
				if not GFVariantData.get_option_bool(entry, "native"):
					var _erased: bool = native_sections.erase(id)
			return _FILE_READ.new(
				observed,
				projection,
				native_sections
			)
	if observed.migrated:
		return GFSaveStoreRead.new(
			GFSaveStoreRead.Status.MIGRATION_FAILED,
			{},
			ERR_INVALID_DATA,
			"Storage migration changed a section with a retained binary JSON encoding. Rebuild its property payload and remove the corresponding encoding."
		)
	return GFSaveStoreRead.new(
		GFSaveStoreRead.Status.CORRUPT,
		{},
		ERR_FILE_CORRUPT,
		"Binary slot JSON section encoding does not match the document."
	)


## 恢复从原生槽位转入 JSON 的分区。其余分区继续使用原始 JSON 属性编码。
## [br]
## @api private
func _read_json_slot_body(result: GFStorageReadResult) -> GFSaveStoreRead:
	if not result.payload.has(_NATIVE_JSON_SECTIONS):
		return _finish_json_slot_read(result, {})
	var ids: Variant = result.payload.get(_NATIVE_JSON_SECTIONS)
	var sections: Dictionary = GFVariantData.as_dictionary(result.payload.get("sections"))
	var native_sections: Dictionary = {}
	if ids is Array:
		var names: Array = ids
		for id: Variant in names:
			if (
				not id is String
				or native_sections.has(id)
				or not sections.has(id)
			):
				break
			native_sections[id] = true
		if (
			names.size() == native_sections.size()
			and (
				not names.is_empty()
				or result.migrated
			)
		):
			return _finish_json_slot_read(result, native_sections)
	return GFSaveStoreRead.new(
		GFSaveStoreRead.Status.CORRUPT,
		{},
		ERR_FILE_CORRUPT,
		"Invalid native section list in JSON slot."
	)


## 比较迁移前交付的分区与迁移后的逻辑文档，只有原生值和编码模式均相同的分区能重用原始 JSON。
## [br]
## @api private
func _finish_json_slot_read(result: GFStorageReadResult, native_sections: Dictionary) -> GFSaveStoreRead:
	var prior: GFStorageReadResult = result.get_json_input_before_migration_for_framework()
	if prior != null:
		var original_ids: Array = GFVariantData.get_option_array(prior.payload, _NATIVE_JSON_SECTIONS)
		prior.payload = GFVariantData.deep_merge_defaults(prior.payload, result.applied_defaults_for_framework)
		var sections: Dictionary = GFVariantData.as_dictionary(prior.payload.get("sections"))
		for id: Variant in sections.keys():
			if original_ids.has(id) != native_sections.has(id):
				var _removed: bool = sections.erase(id)
	var observed: GFStorageReadResult = result.duplicate_result()
	var _erased: bool = observed.payload.erase(_NATIVE_JSON_SECTIONS)
	return _FILE_READ.new(
		observed,
		prior,
		native_sections
	)


## 以有类型的字典条目写入原生字段，保留任意嵌套键及字面标记。
## [br]
## @api private
func _encode_native_json_field(record: Dictionary, field: String) -> bool:
	var value: Variant = record.get(field)
	var encoded: Dictionary = GFVariantJsonCodec.encode_native_json_for_framework(value)
	if not GFResultDictionary.is_ok(encoded):
		return false
	record[field] = encoded.get("value")
	return true


## 以单次 JSON 遍历预算校验整组编码，逐分区核对原生值和同版本读取补入的默认字段。
## [br]
## @api private
func _validated_binary_projection(
	sections: Dictionary,
	encoded_sections: Dictionary,
	defaults: Dictionary = {}
) -> Dictionary:
	if encoded_sections.is_empty():
		return {}
	var tree: Dictionary = {
		GFStorageCodec.PAYLOAD_KEY: { "sections": encoded_sections },
	}
	var decoded: Dictionary = GFVariantJsonCodec.json_compatible_to_variant_result(tree)
	if not GFResultDictionary.is_ok(decoded):
		return {}
	var document: Dictionary = GFVariantData.as_dictionary(decoded.get("value"))
	var payload: Dictionary = GFVariantData.as_dictionary(document.get(GFStorageCodec.PAYLOAD_KEY))
	var decoded_sections: Dictionary = GFVariantData.as_dictionary(payload.get("sections"))
	for id: Variant in encoded_sections:
		var wire_entry: Dictionary = GFVariantData.as_dictionary(encoded_sections[id])
		var record: Dictionary = GFVariantData.as_dictionary(sections.get(id))
		if (
			not id is String
			or wire_entry.size() != 3
			or not wire_entry.get("native") is bool
			or not wire_entry.has("payload")
			or not record.has("payload")
		):
			return {}
		var digest: String = GFVariantData.get_option_string(wire_entry, "native_sha256")
		if digest.length() != 64 or not digest.is_valid_hex_number():
			return {}
		var entry: Dictionary = GFVariantData.as_dictionary(decoded_sections.get(id))
		var base_value: Variant = record.get("payload")
		if defaults.has(id):
			var section_defaults: Dictionary = GFVariantData.as_dictionary(defaults.get(id))
			base_value = _without_added_defaults(
				base_value,
				entry.get("payload"),
				section_defaults.get("payload")
			)
			entry = GFVariantData.deep_merge_defaults(entry, section_defaults)
		if digest != _binary_payload_digest(base_value):
			return {}
		if not GFVariantJsonCodec.matches_json_delivery_for_framework(
			entry.get("payload"),
			record.get("payload")
		):
			return {}
	return tree


## 只剥离本次读取新补的字典字段，已有字段保持原生值和键类型，供原存档摘要验算。
## [br]
## @api private
func _without_added_defaults(
	value: Variant,
	original: Variant,
	defaults: Variant
) -> Variant:
	if (
		not value is Dictionary
		or not original is Dictionary
		or not defaults is Dictionary
	):
		return value
	var current: Dictionary = value
	var fields: Dictionary = original
	var additions: Dictionary = defaults
	var base: Dictionary = current.duplicate()
	for key: Variant in additions:
		if not current.has(key):
			continue
		if fields.has(key):
			base[key] = _without_added_defaults(
				current[key],
				fields[key],
				additions[key]
			)
		else:
			var _erased: bool = base.erase(key)
	return base


## 分区摘要包含键和值的 Variant 类型，用于识别底层版本迁移后仍逐字节相同的分区。
## [br]
## @api private
func _binary_payload_digest(value: Variant) -> String:
	return GFStorageCodec.new().calculate_checksum(
		{ "payload": value },
		GFStorageCodec.Format.BINARY
	)


## 构建槽位文件计划；失败时按 operation 记录模板错误。
## [br]
## @api private
## [br]
func _validate_file_templates(slot_index: int, operation: String) -> bool:
	var plan: Dictionary = build_slot_file_plan(slot_index)
	if GFVariantData.get_option_bool(
		plan,
		"ok",
		false
	):
		return true
	push_error(
		"[GFSaveSlotStorageAdapter][save_slot_storage_adapter.invalid_file_templates] %s failed: invalid file templates (%s)."
		% [
			operation,
			GFVariantData.get_option_string(
				plan,
				"error",
				"File templates are invalid"
			),
		]
	)
	return false


## 将文件模板中的 `{index}` 替换为十进制槽位索引。
## [br]
## @api private
## [br]
func _format_slot_file_name(template: String, slot_index: int) -> String:
	return template.replace(
		"{index}",
		str(slot_index)
	)


## 按模板首个 `{index}` 两侧的前后缀提取整数文本。
## [br]
## @api private
## [br]
func _parse_slot_index_from_file_name(file_name: String, template: String) -> int:
	var marker: String = "{index}"
	var marker_index: int = template.find(marker)
	if marker_index < 0:
		return -1
	var prefix: String = template.substr(0, marker_index)
	var suffix: String = template.substr(marker_index + marker.length())
	if not file_name.begins_with(prefix) or not file_name.ends_with(suffix):
		return -1
	var index_text: String = file_name.trim_prefix(prefix).trim_suffix(suffix)
	if not index_text.is_valid_int():
		return -1
	return index_text.to_int()
