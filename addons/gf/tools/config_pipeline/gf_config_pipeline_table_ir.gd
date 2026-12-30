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
const _SNAPSHOT = preload("gf_config_ir_snapshot.gd")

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

## 一次封存全部字段。只有独立的读会话能产生可写数据，复制 IR 本身无需重新运行 setter。
## [br]
## @api private
var _snapshot: GFConfigIRReadResult = GFConfigIRReadResult.rejected("invalid_table_ir")

## 校验表名不需要还原整个 Schema。
## [br]
## @api private
var _schema_key: StringName = &""

## 结构描述只需要记录数，不物化全部记录。
## [br]
## @api private
var _record_count: int = 0

## 声明定位只需要字段和物理列名的对应关系。
## [br]
## @api private
var _headers: Dictionary[StringName, StringName] = {}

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
	if not _snapshot.success:
		return _make_contract_failure(_snapshot.error, _snapshot.error)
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
	if (_schema_key != &"" and _schema_key != _table_name):
		return _make_contract_failure(
			"schema_table_mismatch",
			GFDiagnosticMessage.create(
				"config_pipeline.the_schema_table_name_differs_from_the_ir",
				"Table IR 的 schema 表名与 IR 表名不一致：%s != %s。",
				[String(_schema_key), String(_table_name),]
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
## @since unreleased
## [br]
## @return: 读取结果。成功时 value 为独立的规范记录数组。失败时只提供 error。
func get_records() -> GFConfigIRReadResult:
	if not _snapshot.success:
		return GFConfigIRReadResult.rejected(_snapshot.error)
	return _SNAPSHOT.read(_snapshot.value.records, "invalid_ir_records")


## 获取表结构。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 读取结果。成功时 value 为独立的 Schema 或未声明时的 null。失败时只提供 error。
func get_schema() -> GFConfigIRReadResult:
	if not _snapshot.success:
		return GFConfigIRReadResult.rejected(_snapshot.error)
	return _SNAPSHOT.read(_snapshot.value.schema, "schema_copy_failed")


## 获取来源定位映射。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 读取结果。成功时 value 为独立的来源映射字典。失败时只提供 error。
func get_source_map() -> GFConfigIRReadResult:
	if not _snapshot.success:
		return GFConfigIRReadResult.rejected(_snapshot.error)
	return _SNAPSHOT.read(_snapshot.value.source_map, "invalid_ir_source_map")


## 只读取声明位置，不复制逐行来源或记录。类型化表头按原始列名反查。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param field: 逻辑字段名。留空时只返回表头位置。
## [br]
## @return: 读取结果。成功时 value 为定位字典，未找到时为空字典。失败时只提供 error。
func get_declaration_location(field: StringName = &"") -> GFConfigIRReadResult:
	if not _snapshot.success:
		return GFConfigIRReadResult.rejected(_snapshot.error)
	var locations: GFConfigIRReadResult = _SNAPSHOT.read(_snapshot.value.locations, "invalid_ir_source_map")
	if not locations.success:
		return locations
	var context: Dictionary = locations.value
	return GFConfigIRReadResult.accepted(_location(field, context))


## 定位只还原表头和工作表信息，不访问记录、资源脚本或业务元数据。
## [br]
## @api private
func _location(field: StringName, source_map: Dictionary) -> Dictionary:
	var header: Dictionary = GFVariantData.get_option_dictionary(source_map, "header_location")
	var result: Dictionary = {
		"sheet_name": source_map.get("sheet_name", ""),
		"sheet_names": [],
		"sheet_index": null,
		"header_row": header.get("line"),
	}
	var sheets: Array = GFVariantData.get_option_array(source_map, "sheets")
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
	var keys: Dictionary = GFVariantData.get_option_dictionary(source_map, "header_keys")
	var key: StringName = keys.get(field, field)
	if not keys.has(field):
		key = _headers.get(field, field)
	var declarations: Dictionary = GFVariantData.get_option_dictionary(source_map, "declarations")
	var location: Dictionary = GFVariantData.get_option_dictionary(declarations, key)
	if not location.is_empty():
		result["declaration"] = location
	return result


## 获取表元数据。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 读取结果。成功时 value 为独立的表元数据字典。失败时只提供 error。
func get_metadata() -> GFConfigIRReadResult:
	if not _snapshot.success:
		return GFConfigIRReadResult.rejected(_snapshot.error)
	return _SNAPSHOT.read(_snapshot.value.metadata)


## 创建内容等价且不共享可变状态的 IR。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 单表 IR 副本。
func duplicate_ir() -> GFConfigPipelineTableIR:
	var copied: GFConfigPipelineTableIR = GFConfigPipelineTableIR.new()
	copied._table_name = _table_name
	copied._source_path = _source_path
	copied._source_format = _source_format
	copied._schema_origin = _schema_origin
	copied._snapshot = _snapshot
	copied._schema_key = _schema_key
	copied._headers = _headers
	copied._record_count = _record_count
	return copied


## 导出不包含完整记录载荷的稳定摘要。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return: 读取结果。成功时 value 为含 schema、source_map 和 metadata 的表描述字典。失败时只提供 error。
func describe() -> GFConfigIRReadResult:
	return _describe_structure(true)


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
	# 嵌套类型必须先通过声明编译器的深度及循环检查。原始字段共同进入复制会话，
	# 不能将各列单独复制后再尝试恢复其与记录及元数据的引用关系。
	if schema != null and schema.duplicate_schema() == null:
		table_ir._snapshot = GFConfigIRReadResult.rejected("schema_copy_failed")
		return table_ir
	var header: Dictionary = GFVariantData.get_option_dictionary(source_map, "header_location")
	var locations: Dictionary = {
		"sheet_name": source_map.get("sheet_name", ""),
		"sheets": source_map.get("sheets", []),
		"header_location": { "line": header.get("line") },
		"header_keys": source_map.get("header_keys", {}),
		"declarations": _index_declarations(source_map),
	}
	table_ir._snapshot = _SNAPSHOT.compile_fields(
		{
			"locations": locations,
			"records": records,
			"schema": schema,
			"source_map": source_map,
			"metadata": metadata,
		}
	)
	if not table_ir._snapshot.success:
		return table_ir
	table_ir._record_count = records.size()
	if schema == null:
		return table_ir
	table_ir._schema_key = schema.get_table_key()
	for column: GFConfigTableColumn in schema.columns:
		if column != null and not table_ir._headers.has(column.get_field_key()):
			var field: StringName = column.get_field_key()
			table_ir._headers[field] = GFVariantData.get_option_string_name(
				column.metadata,
				"source_header",
				field
			)
	if origin in [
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


## 物化和投影以整份视图为单位读取。投影只复制自己需要的字段，来源证据由 IR 持有。
## [br]
## @api framework_internal
func _read_table(include_metadata: bool = true) -> GFConfigIRReadResult:
	if not _snapshot.success:
		return GFConfigIRReadResult.rejected(_snapshot.error)
	var names: Array[String] = [
		"records",
		"schema",
		"source_map",
	]
	if include_metadata:
		names.append("metadata")
	var declarations: Dictionary = _snapshot.value
	return _SNAPSHOT.read_fields(declarations, names)


## 在已隔离的副本上调用 Schema 描述逻辑，不向嵌套描述借出任何资源。
## [br]
## @api framework_internal
func _describe_structure(include_metadata: bool = false) -> GFConfigIRReadResult:
	if not _snapshot.success:
		return GFConfigIRReadResult.rejected(_snapshot.error)
	var names: Array[String] = ["schema", "source_map"]
	if include_metadata:
		names.append("metadata")
	var declarations: Dictionary = _snapshot.value
	var result: GFConfigIRReadResult = _SNAPSHOT.read_fields(declarations, names)
	if not result.success:
		return result
	var data: Dictionary = result.value
	var schema: GFConfigTableSchema = data.schema
	data["schema"] = schema.describe() if schema != null else {}
	data["format"] = FORMAT
	data["format_version"] = FORMAT_VERSION
	data["table_name"] = _table_name
	data["source_path"] = _source_path
	data["source_format"] = _source_format
	data["record_count"] = _record_count
	return result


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
