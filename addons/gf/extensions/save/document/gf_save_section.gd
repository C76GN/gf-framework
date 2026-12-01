## GFSaveSection: 版本化存档分区值对象。
##
## 分区用稳定 section_id、独立 schema_version 和任意可持久化 payload
## 表达一个模块拥有的数据边界，不解释项目业务字段。
## [br]
## @api public
## [br]
## @category value_object
## [br]
## @since 9.0.0
class_name GFSaveSection
extends RefCounted


# --- 常量 ---

## 验证分区元数据与 payload 持久化安全性的脚本资源。
## [br]
## @api private
## [br]
const _GF_SAVE_PERSISTED_VALUE_VALIDATOR = preload("res://addons/gf/extensions/save/core/gf_save_persisted_value_validator.gd")

## 允许出现在规范分区字典中的字段名。
## [br]
## @api private
## [br]
const _SECTION_FIELDS: Array = [
	"section_id",
	"schema_version",
	"payload",
	"metadata",
]


# --- 私有变量 ---

## 当前分区 ID。
## [br]
## @api private
## [br]
var _section_id: StringName = &""

## 当前分区 schema 版本。
## [br]
## @api private
## [br]
var _schema_version: int = 0

## 已接受的项目分区载荷。
## [br]
## @api private
## [br]
var _payload: Variant = null

## 已接受的分区元数据。
## [br]
## @api private
## [br]
var _metadata: Dictionary = {}

## 配置时记录的 payload 持久化校验失败报告。
## [br]
## @api private
## [br]
var _payload_admission_failure: Dictionary = {}

## 配置时记录的 metadata 持久化校验失败报告。
## [br]
## @api private
## [br]
var _metadata_admission_failure: Dictionary = {}

## 由同次 Storage 读取签发的私有来源；只读输入树由 Result 共享，不进入持久化或 worker 协议。
## [br]
## @api private
var _storage_json_projection: Dictionary = {}

## 原生槽位载荷已完成物理解码，再写 JSON 时须逐层保留字典键和字面标记。
## [br]
## @api private
var _native_slot_payload: bool = false


# --- 公共方法 ---

## 配置分区并复制所有动态数据。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param section_id: 稳定分区 ID。
## [br]
## @param schema_version: 分区 schema 版本，必须大于 0。
## [br]
## @param payload: 项目定义且可持久化的分区载荷。
## [br]
## @param metadata: 项目定义且可持久化的分区元数据。
## [br]
## @schema payload: Variant accepted by GFSavePersistedValueValidator.
## [br]
## @schema metadata: Dictionary with project-defined persisted metadata.
## [br]
## @return 当前分区。
func configure(
	section_id: StringName,
	schema_version: int,
	payload: Variant,
	metadata: Dictionary = {}
) -> GFSaveSection:
	_storage_json_projection = {}
	_native_slot_payload = false
	_section_id = section_id
	_schema_version = schema_version
	_payload_admission_failure = _get_persisted_admission_failure(payload)
	_metadata_admission_failure = _get_persisted_admission_failure(metadata)
	_payload = null
	_metadata = {}
	if _payload_admission_failure.is_empty():
		var captured: Dictionary = GFVariantData.copy_value(payload)
		if captured["ok"]:
			_payload = captured["value"]
		else:
			_payload_admission_failure = captured
	if _metadata_admission_failure.is_empty():
		var captured: Dictionary = GFVariantData.copy_value(metadata)
		if captured["ok"]:
			_metadata = captured["value"]
		else:
			_metadata_admission_failure = captured
	return self


## 获取稳定分区 ID。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 分区 ID。
func get_section_id() -> StringName:
	return _section_id


## 获取分区 schema 版本。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 分区 schema 版本。
func get_schema_version() -> int:
	return _schema_version


## 获取分区载荷副本。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 深复制的项目载荷。
## [br]
## @schema return: Variant accepted by GFSavePersistedValueValidator.
func get_payload() -> Variant:
	return GFVariantData.duplicate_variant(_payload)


## 获取分区元数据副本。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 深复制的分区元数据。
## [br]
## @schema return: Dictionary with project-defined persisted metadata.
func get_metadata() -> Dictionary:
	return _metadata.duplicate(true)


## 校验分区身份、版本和持久化安全性。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 结构化校验报告。
## [br]
## @schema return: GFValidationReportDictionary-compatible report with issues, counts, summary, and next_actions.
func validate_section() -> Dictionary:
	var report: Dictionary = { "issues": [] }
	if _section_id == &"":
		var _missing_id_issue: Variant = GFValidationReportDictionary.append_issue(
			report,
			"error",
			&"missing_section_id",
			"Section id is required.",
			{ "path": "section_id" }
		)
	if _schema_version <= 0:
		var _version_issue: Variant = GFValidationReportDictionary.append_issue(
			report,
			"error",
			&"invalid_section_version",
			"Section schema version must be positive.",
			{ "path": "schema_version", "version": _schema_version }
		)
	_append_persisted_value_issue(
		report,
		_payload,
		"payload",
		&"invalid_section_payload",
		_payload_admission_failure
	)
	_append_persisted_value_issue(
		report,
		_metadata,
		"metadata",
		&"invalid_section_metadata",
		_metadata_admission_failure
	)
	return GFValidationReportDictionary.finalize_report(
		report,
		"Save section",
		{
			"include_issue_count": true,
			"next_actions": _get_validation_next_actions(),
			"fallback_action": "Review the first save section issue.",
			"no_action": "Save section is valid.",
		}
	)


## 转换为规范持久化字典。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 分区字典；捕获失败时返回空字典。
## [br]
## @schema return: Dictionary with section_id, schema_version, payload, and metadata.
func to_dict() -> Dictionary:
	if not _payload_admission_failure.is_empty() or not _metadata_admission_failure.is_empty():
		return {}
	return {
		"section_id": _section_id,
		"schema_version": _schema_version,
		"payload": GFVariantData.duplicate_variant(_payload),
		"metadata": _metadata.duplicate(true),
	}


## 创建隔离副本。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 分区副本。
func duplicate_section() -> GFSaveSection:
	var copy: GFSaveSection = GFSaveSection.new().configure(
		_section_id,
		_schema_version,
		_payload,
		_metadata
	)
	copy._storage_json_projection = _storage_json_projection.duplicate()
	copy._native_slot_payload = _native_slot_payload
	if not _payload_admission_failure.is_empty():
		copy._payload_admission_failure = _payload_admission_failure.duplicate(true)
	if not _metadata_admission_failure.is_empty():
		copy._metadata_admission_failure = _metadata_admission_failure.duplicate(true)
	return copy


# --- 框架内部方法 ---

## 绑定已证明与当前 payload 一致的同次 Storage 输入；重新 configure 会清除来源，普通字典转换不保存它。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @param read_result: 同次已验证读取；为空或已迁移时清除来源。
## [br]
## @param path: 从物理 Storage 文档到当前 section payload 的路径。
## [br]
## @schema path: Array，元素为 String、StringName 或 int；仅保存只读的小路径副本。
## [br]
## @param native: 原生槽位的物理 JSON 比属性片段多一层字典转义。
func bind_storage_json_projection_for_framework(
	read_result: GFStorageReadResult,
	path: Array,
	native: bool = false
) -> void:
	_storage_json_projection = {}
	_native_slot_payload = native
	if (
		read_result == null
		or not read_result.ok
		or read_result.migrated
	):
		return
	if not read_result.is_integrity_accepted():
		return
	if not GFResultDictionary.is_ok(read_result.get_json_projection_value_for_framework(path)):
		return
	var immutable_path: Array = path.duplicate()
	immutable_path.make_read_only()
	_storage_json_projection = {
		"result": read_result,
		"path": immutable_path,
		"native": native,
	}


## 提供只读来源的浅副本；框架消费者只能定位输入，不得修改 Result 或其来源。
## [br]
## @api framework_internal
## [br]
## @since 12.0.0
## [br]
## @return: 内部来源记录或无来源时的空字典；不复制共享的原始 JSON 树。
## [br]
## @schema return: Dictionary，可包含 result: GFStorageReadResult、path: Array 和 native: bool。
func get_storage_json_projection_for_framework() -> Dictionary:
	return _storage_json_projection.duplicate()


## 判断槽位交付的原生载荷是否需要在 JSON 文件中保留完整字典表示。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @return: 文件来源确认载荷使用原生表示时为 true。
func has_native_slot_payload_for_framework() -> bool:
	return _native_slot_payload


## 标记本次采集或迁移交付的原生载荷。属性序列化器写入的片段已完成自己的编码。
## [br]
## @api framework_internal
## [br]
## @since unreleased
func mark_native_slot_payload_for_framework() -> void:
	_storage_json_projection = {}
	_native_slot_payload = true


## 比较持久化载荷的值和 Variant 类型，决定是否可以沿用已有分区的原始编码。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param value: 同次读取或搬运时的候选载荷。
## [br]
## @schema value: Variant，已经通过持久化验收的分区值。
## [br]
## @return: 值、容器和键类型均相同时为 true。
func matches_payload_for_framework(value: Variant) -> bool:
	if typeof(value) != typeof(_payload):
		return false
	if not (value is Array or value is Dictionary):
		return value == _payload
	if value == _payload and var_to_bytes(value) == var_to_bytes(_payload):
		return true
	return _same_persisted_value(_payload, value)


## 保留另一份同内容分区的只读来源，供槽位间搬运已解码数据。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param source: 原始分区。
## [br]
## @return: 成功保留来源时为 true。
func inherit_matching_projection_for_framework(source: GFSaveSection) -> bool:
	if source == null:
		return false
	if (source._storage_json_projection.is_empty() or not matches_payload_for_framework(source._payload)):
		if source._native_slot_payload:
			mark_native_slot_payload_for_framework()
			return true
		return false
	_storage_json_projection = source._storage_json_projection
	_native_slot_payload = source._native_slot_payload
	return true


## 为受控 Storage 交接创建只读 section 记录。
##
## 该方法不复制内部 payload。调用方只能在当前 Save Profile 独占写入期间把记录
## 交给只读 Storage worker，不得修改或长期保留其中的嵌套引用。
## [br]
## @api framework_internal
## [br]
## @since 11.0.0
## [br]
## @return 规范 section 记录。
## [br]
## @schema return: Dictionary with section_id, schema_version, payload, and metadata.
func get_transfer_record_for_framework() -> Dictionary:
	return {
		"section_id": _section_id,
		"schema_version": _schema_version,
		"payload": _payload,
		"metadata": _metadata,
	}


## 从持久化字典创建分区。
##
## 该方法执行严格边界检查，不修补非法字段或忽略未知字段。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param data: 分区字典。
## [br]
## @schema data: Dictionary with section_id, schema_version, payload, and metadata.
## [br]
## @return 新分区；输入不规范时返回 null。
static func from_dict(data: Dictionary) -> GFSaveSection:
	if data.size() != _SECTION_FIELDS.size():
		return null
	for field_name: String in _SECTION_FIELDS:
		if not data.has(field_name):
			return null
	var section_id_value: Variant = GFVariantData.get_option_value(data, "section_id")
	if (
		(
			typeof(section_id_value) != TYPE_STRING
			and typeof(section_id_value) != TYPE_STRING_NAME
		)
		or GFVariantData.to_text(section_id_value).is_empty()
	):
		return null
	var schema_version_value: Variant = GFVariantData.get_option_value(data, "schema_version")
	if (not GFVariantData.is_exact_integer(schema_version_value) or GFVariantData.to_exact_int(schema_version_value) <= 0):
		return null
	var metadata_value: Variant = GFVariantData.get_option_value(data, "metadata")
	if not metadata_value is Dictionary:
		return null
	var payload_validation: Dictionary = _GF_SAVE_PERSISTED_VALUE_VALIDATOR.validate(GFVariantData.get_option_value(data, "payload"))
	if not GFVariantData.get_option_bool(
		payload_validation,
		"ok",
		false
	):
		return null
	var metadata_validation: Dictionary = _GF_SAVE_PERSISTED_VALUE_VALIDATOR.validate(metadata_value)
	if not GFVariantData.get_option_bool(
		metadata_validation,
		"ok",
		false
	):
		return null
	var section: GFSaveSection = GFSaveSection.new().configure(
		GFVariantData.to_string_name(section_id_value),
		GFVariantData.to_exact_int(schema_version_value),
		GFVariantData.get_option_value(data, "payload"),
		GFVariantData.as_dictionary(metadata_value)
	)
	if not section._payload_admission_failure.is_empty() or not section._metadata_admission_failure.is_empty():
		return null
	return section


# --- 私有/辅助方法 ---

## 比较已验收的原生载荷，保留容器的类型声明及数组次序。
## [br]
## @api private
static func _same_persisted_value(left: Variant, right: Variant) -> bool:
	if typeof(left) != typeof(right):
		return false
	if left is Dictionary:
		var first: Dictionary = left
		var second: Dictionary = right
		if first.size() != second.size() or not first.is_same_typed(second):
			return false
		return _same_persisted_entries(first, second)
	if left is Array:
		var first: Array = left
		var second: Array = right
		if first.size() != second.size() or not first.is_same_typed(second):
			return false
		for index: int in range(first.size()):
			if not _same_persisted_value(
				first[index],
				second[index]
			):
				return false
		return true
	return left == right and var_to_bytes(left) == var_to_bytes(right)


## 普通键可直接查找。容器键的内部字典换序还会改变 Godot 哈希，必要时配对尚未使用的条目。
## [br]
## @api private
static func _same_persisted_entries(left: Dictionary, right: Dictionary) -> bool:
	var remaining: Dictionary = {}
	for key: Variant in right:
		remaining[key] = key
	for key: Variant in left:
		if remaining.has(key):
			var actual: Variant = remaining[key]
			if _same_persisted_value(key, actual) and _same_persisted_value(
				left[key],
				right[actual]
			):
				var _erased: bool = remaining.erase(actual)
				continue
		if not (key is Dictionary or key is Array):
			return false
		var matched_key: Variant = null
		for candidate: Variant in remaining:
			if _same_persisted_value(key, candidate) and _same_persisted_value(
				left[key],
				right[candidate]
			):
				matched_key = candidate
				break
		if matched_key == null:
			return false
		var _removed: bool = remaining.erase(matched_key)
	return true


## 将持久化值校验失败追加为带分区字段路径的报告项。
## [br]
## @api private
## [br]
func _append_persisted_value_issue(
	report: Dictionary,
	value: Variant,
	field_path: String,
	issue_kind: StringName,
	admission_failure: Dictionary = {}
) -> void:
	var validation: Dictionary = (admission_failure if not admission_failure.is_empty() else _GF_SAVE_PERSISTED_VALUE_VALIDATOR.validate(value))
	if GFVariantData.get_option_bool(
		validation,
		"ok",
		false
	):
		return
	var nested_path: String = GFVariantData.get_option_string(
		validation,
		"path",
		"$"
	)
	var _persisted_issue: Variant = GFValidationReportDictionary.append_issue(
		report,
		"error",
		issue_kind,
		GFVariantData.get_option_string(
			validation,
			"error",
			"Value cannot be persisted."
		),
		{
			"path": "%s%s"
			% [field_path, nested_path.trim_prefix("$")],
			"value_type": GFVariantData.get_option_string(validation, "value_type"),
		}
	)


## 返回持久化值验证失败报告；通过时返回空字典。
## [br]
## @api private
## [br]
func _get_persisted_admission_failure(value: Variant) -> Dictionary:
	var validation: Dictionary = _GF_SAVE_PERSISTED_VALUE_VALIDATOR.validate(value)
	return {} if GFVariantData.get_option_bool(
		validation,
		"ok",
		false
	) else validation


## 返回分区校验问题对应的后续操作建议。
## [br]
## @api private
## [br]
func _get_validation_next_actions() -> Dictionary:
	return {
		"missing_section_id": "Assign a stable section_id owned by one project module.",
		"invalid_section_version": "Use a positive section schema version.",
		"invalid_section_payload": "Convert the section payload to persisted-safe values.",
		"invalid_section_metadata": "Convert section metadata to persisted-safe values.",
	}
