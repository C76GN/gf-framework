## GFConfigPipelineTableIR: Config Pipeline 的版本化单表中间表示。
##
## 保存布局解析与语义校验后的规范记录、schema、来源映射和元数据。
## IR 只描述可物化的数据，不负责读取来源、生成 Resource 或提交文件。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 9.0.0
class_name GFConfigPipelineTableIR
extends RefCounted


# --- 常量 ---

## 单表元数据和数据库元数据使用同一快照边界。
## [br]
## @api private
const _EVIDENCE = preload("gf_config_declaration_evidence.gd")

## 单表 IR 的稳定格式标识。
## [br]
## @api public
## [br]
## @since 9.0.0
const FORMAT: String = "gf.config_pipeline.table_ir"

## 单表 IR 的格式版本。
## [br]
## @api public
## [br]
## @since 9.0.0
const FORMAT_VERSION: int = 1


# --- 私有变量 ---

## create() 写入的稳定表名。
## [br]
## @api private
## [br]
var _table_name: StringName = &""

## create() 写入的原始来源路径，内存来源可为空。
## [br]
## @api private
## [br]
var _source_path: String = ""

## create() 写入的已解析来源格式。
## [br]
## @api private
## [br]
var _source_format: StringName = &""

## create() 经 _duplicate_records() 处理后保存的规范记录。
## [br]
## @api private
## [br]
var _records: Array[Dictionary] = []

## create() 保存的可选表结构副本；未提供 schema 时为 null。
## [br]
## @api private
## [br]
var _schema: GFConfigTableSchema = null

## 显式声明复制失败时阻止该 IR 被物化，不能把失败伪装成未提供 schema。
## [br]
## @api private
var _schema_copy_failed: bool = false

## create() 保存的来源定位字典副本。
## [br]
## @api private
## [br]
var _source_map: Dictionary = {}

## 仅索引唯一的顶层物理声明，与内部来源快照共享位置记录。
## [br]
## @api private
var _declarations: Dictionary = {}

## create() 保存的表元数据字典副本。
## [br]
## @api private
## [br]
var _metadata: Variant = {}

## 来源是编译事实。投影和检查结构不复制业务元数据，也不执行资源 setter。
## [br]
## @api private
var _schema_origin: String = "none"


# --- 公共方法 ---

## 创建单表 IR，并取得所有可变输入的副本所有权。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param table_name: 稳定表名。
## [br]
## @param source_path: 原始来源路径；内存来源可为空。
## [br]
## @param source_format: 已解析的来源格式。
## [br]
## @param records: 已规范化并完成类型转换的记录。
## [br]
## @schema records: Array[Dictionary]，每个 Dictionary 是一条规范配置记录。
## [br]
## @param schema: 已解析的表结构；可为空。
## [br]
## @param source_map: 来源定位信息。
## [br]
## @schema source_map: Dictionary，可包含 header、row_locations、source 和格式专属定位数据。
## [br]
## @param metadata: 与目标无关的表元数据。
## [br]
## @schema metadata: Dictionary，保存来源摘要和调用方附加元数据。
## [br]
## @return: 新建的单表 IR。
static func create(
	table_name: StringName,
	source_path: String,
	source_format: StringName,
	records: Array[Dictionary],
	schema: GFConfigTableSchema = null,
	source_map: Dictionary = {},
	metadata: Dictionary = {}
) -> GFConfigPipelineTableIR:
	# 手工传入的 Schema 默认为显式声明。框架的验证结果走独立的来源参数。
	var origin: String = "explicit"
	if metadata.has("schema_origin"):
		origin = GFVariantData.get_option_string(metadata, "schema_origin")
	return _create_with_origin(
		table_name,
		source_path,
		source_format,
		records,
		schema,
		source_map,
		metadata,
		origin
	)


## 校验 IR 自身的版本和结构契约。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 契约校验结果。
## [br]
## @schema return: Dictionary，包含 success、error_code、error_kind 和 error。
func validate_contract() -> Dictionary:
	if _metadata == null:
		return _make_contract_failure("invalid_ir_metadata", "invalid_ir_metadata")
	if _schema_copy_failed:
		return _make_contract_failure(
			"schema_copy_failed",
			GFDiagnosticMessage.create("config_pipeline.could_not_copy_the_explicit_schema_into_the", "Table IR 无法复制显式 schema。")
		)
	if _table_name == &"":
		return _make_contract_failure(
			"empty_table_name",
			GFDiagnosticMessage.create("config_pipeline.the_table_ir_has_no_table_name", "Table IR 的表名为空。")
		)
	if _source_format == &"":
		return _make_contract_failure(
			"empty_source_format",
			GFDiagnosticMessage.create("config_pipeline.the_table_ir_has_no_source_format", "Table IR 的来源格式为空。")
		)
	if (
		_schema != null
		and _schema.get_table_key() != &""
		and _schema.get_table_key() != _table_name
	):
		return _make_contract_failure(
			"schema_table_mismatch",
			GFDiagnosticMessage.create(
				"config_pipeline.the_schema_table_name_differs_from_the_ir",
				"Table IR 的 schema 表名与 IR 表名不一致：%s != %s。",
				[String(_schema.get_table_key()), String(_table_name),]
			)
		)
	return {
		"success": true,
		"error_code": OK,
		"error_kind": "",
		"error": "",
	}


## 获取表名。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 稳定表名。
func get_table_name() -> StringName:
	return _table_name


## 获取来源路径。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 原始来源路径。
func get_source_path() -> String:
	return _source_path


## 获取已解析的来源格式。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 来源格式。
func get_source_format() -> StringName:
	return _source_format


## 获取规范记录。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 规范记录列表。
## [br]
## @schema return: Array[Dictionary]，每个 Dictionary 是一条规范配置记录。
func get_records() -> Array[Dictionary]:
	return _duplicate_records(_records)


## 获取表结构。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 表结构；未声明时返回 null。
func get_schema() -> GFConfigTableSchema:
	if _schema == null:
		return null
	return _schema.duplicate_schema()


## 获取来源定位映射。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 来源定位映射的深拷贝。
## [br]
## @schema return: Dictionary，可包含 header、row_locations、source 和格式专属定位数据。
func get_source_map() -> Dictionary:
	return _source_map.duplicate(true)


## 只读取声明位置，不复制逐行来源或记录。类型化表头按原始列名反查。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param field: 逻辑字段名。留空时只返回表头位置。
## [br]
## @return 有唯一声明时附上字段位置。结构化布局按完整的单个顶层字段匹配，保留字面点号。合并多张工作表时不猜测单元格。
## [br]
## @schema return: Dictionary，含 sheet_name、sheet_names、sheet_index、header_row 和可用时的 declaration。合并时 sheet_index 为 null，无法确认工作表时返回空字典。
func get_declaration_location(field: StringName = &"") -> Dictionary:
	var header: Dictionary = GFVariantData.get_option_dictionary(_source_map, "header_location")
	var result: Dictionary = {
		"sheet_name": _source_map.get("sheet_name", ""),
		"sheet_names": [],
		"sheet_index": null,
		"header_row": header.get("line"),
	}
	var sheets: Array = GFVariantData.get_option_array(_source_map, "sheets")
	if sheets.is_empty() and _source_format == &"xlsx":
		return {}
	if sheets.size() > 1:
		var seen: Dictionary = {}
		var names: Array = result.sheet_names
		for raw_sheet: Variant in sheets:
			var sheet: Dictionary = GFVariantData.as_dictionary(raw_sheet)
			var sheet_name: String = GFVariantData.get_option_string(sheet, "sheet_name")
			if sheet_name.is_empty() or seen.has(sheet_name):
				return {}
			seen[sheet_name] = true
			names.append(sheet_name)
		result.sheet_name = ""
		result.header_row = null
		return result
	if sheets.size() == 1:
		var sheet: Dictionary = GFVariantData.as_dictionary(sheets[0])
		result.sheet_name = GFVariantData.get_option_string(sheet, "sheet_name")
		var index: Variant = sheet.get("sheet_index")
		if index is int and index >= 0:
			result.sheet_index = index
		elif result.sheet_name == "":
			return {}
	if field == &"":
		return result
	# 独立类型行会拼出 power:float 等声明，物理表头的键仍是 power。
	var keys: Dictionary = GFVariantData.get_option_dictionary(_source_map, "header_keys")
	var key: StringName = keys.get(field, field)
	if not keys.has(field) and _schema != null:
		var column: GFConfigTableColumn = _schema.get_column(field)
		if column != null:
			key = GFVariantData.get_option_string_name(
				column.metadata,
				"source_header",
				field
			)
	var location: Dictionary = GFVariantData.get_option_dictionary(_declarations, key)
	if not location.is_empty():
		result["declaration"] = location.duplicate(true)
	return result


## 获取表元数据。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 表元数据的深拷贝。
## [br]
## @schema return: Dictionary，保存来源摘要和调用方附加元数据。
func get_metadata() -> Dictionary:
	return _EVIDENCE.metadata_view(_metadata)


## 物化只接受完整字典。复制失败返回 null，任何业务键值都不能代表失败状态。
## [br]
## @api framework_internal
func _materialize_metadata() -> Variant:
	return _EVIDENCE.copy_metadata(_metadata)


## 创建内容等价且不共享可变状态的 IR。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 单表 IR 副本。
func duplicate_ir() -> GFConfigPipelineTableIR:
	var copied: GFConfigPipelineTableIR = _create_with_origin(
		_table_name,
		_source_path,
		_source_format,
		_records,
		_schema,
		_source_map,
		GFVariantData.as_dictionary(_metadata),
		_schema_origin
	)
	if _metadata == null:
		copied._metadata = null
	copied._schema_copy_failed = copied._schema_copy_failed or _schema_copy_failed
	return copied


## 导出不包含完整记录载荷的稳定摘要。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: IR 摘要。
## [br]
## @schema return: Dictionary，包含 format、format_version、table_name、source_path、source_format、record_count、schema、source_map 和 metadata。
func describe() -> Dictionary:
	var result: Dictionary = _describe_structure()
	result["metadata"] = get_metadata()
	return result


# --- 框架内部方法 ---

## 来源由创建者显式传入，和可写的业务元数据副本分开保存。
## [br]
## @api framework_internal
## [br]
## @schema records: Array of normalized Dictionary rows.
## @schema source_map: Dictionary with row_locations, header_location and fields.
## @schema metadata: Dictionary with source information and user data.
static func _create_with_origin(
	table_name: StringName,
	source_path: String,
	source_format: StringName,
	records: Array[Dictionary],
	schema: GFConfigTableSchema,
	source_map: Dictionary,
	metadata: Dictionary,
	origin: String
) -> GFConfigPipelineTableIR:
	var table_ir: GFConfigPipelineTableIR = GFConfigPipelineTableIR.new()
	table_ir._table_name = table_name
	table_ir._source_path = source_path
	table_ir._source_format = source_format
	table_ir._records = _duplicate_records(records)
	table_ir._schema = schema.duplicate_schema() if schema != null else null
	table_ir._schema_copy_failed = schema != null and table_ir._schema == null
	table_ir._source_map = source_map.duplicate(true)
	table_ir._declarations = _index_declarations(table_ir._source_map)
	table_ir._metadata = _EVIDENCE.copy_metadata(metadata)
	if table_ir._schema != null and origin in [
		"explicit",
		"typed_headers",
		"inferred",
	]:
		table_ir._schema_origin = origin
	return table_ir


## 在表创建时固定的 Schema 来源。授权与写出必须使用同一值。
## [br]
## @api framework_internal
func _get_schema_origin() -> String:
	return _schema_origin


## 结构检查只读取已编译的声明，不请求可写的元数据副本。
## [br]
## @api framework_internal
func _describe_structure() -> Dictionary:
	return {
		"format": FORMAT,
		"format_version": FORMAT_VERSION,
		"table_name": _table_name,
		"source_path": _source_path,
		"source_format": _source_format,
		"record_count": _records.size(),
		"schema": _schema.describe() if _schema != null else {},
		"source_map": _source_map.duplicate(true),
	}


# --- 私有/辅助方法 ---

## 结构化布局的 fields 键只用于展示。精确单段才代表顶层字段，重复声明不猜测位置。
## [br]
## @api private
static func _index_declarations(source_map: Dictionary) -> Dictionary:
	var header: Dictionary = GFVariantData.get_option_dictionary(source_map, "header_location")
	var fields: Dictionary = GFVariantData.get_option_dictionary(header, "fields")
	var indexed: Dictionary = {}
	var structured: bool = false
	for label: Variant in fields:
		var location: Dictionary = GFVariantData.as_dictionary(fields[label])
		if not location.has("field_segments"):
			continue
		structured = true
		var segments: Array = GFVariantData.get_option_array(location, "field_segments")
		if segments.size() != 1 or not segments[0] is String:
			continue
		var field_name: String = segments[0]
		indexed[field_name] = {} if indexed.has(field_name) else location
	return indexed if structured else fields


## 按输入顺序为每条记录调用 Dictionary.duplicate(true)，并返回新数组。
## [br]
## @api private
## [br]
static func _duplicate_records(records: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for record: Dictionary in records:
		result.append(record.duplicate(true))
	return result


## 构造 Table IR 契约校验失败结果，错误码固定为 ERR_INVALID_DATA。
## [br]
## @api private
## [br]
func _make_contract_failure(error_kind: String, message: Variant) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"error_code": ERR_INVALID_DATA,
		"error_kind": error_kind,
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report
