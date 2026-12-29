## GFConfigPipelineLayoutStage: Config Pipeline 的内置布局解析阶段。
##
## 把 Reader 原始载荷解码为记录、表头和来源位置，不推导 schema、不转换字段类型。
## 内置实现支持 CSV、JSON、ConfigFile 与 XLSX，格式专属细节在此阶段内收敛。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 9.0.0
class_name GFConfigPipelineLayoutStage
extends RefCounted


# --- 常量 ---

## 与导出计划共用参数合成规则。
## [br]
## @api private
const _FIELDS = preload("res://addons/gf/tools/config_pipeline/gf_config_compiler_fields.gd")

## Layout 阶段的稳定实现标识。
## [br]
## @api public
## [br]
## @since 9.0.0
const STAGE_ID: String = "gf.config.layout.builtin"

## Layout 阶段的实现版本；改变布局解析语义时递增。
## [br]
## @api public
## [br]
## @since 9.0.0
const IMPLEMENTATION_VERSION: int = 28

## 严格模式可读取的原生单元格类型。省略类型为数字，显式空类型和错误格均拒绝。
## [br]
## @api private
const _XLSX_CELL_TYPES: Array[String] = [
	"n",
	"s",
	"str",
	"inlineStr",
	"b",
	"d",
]

## XLSX 单个 ZIP 条目默认允许的压缩或解压字节数。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_ENTRY_BYTES: int = 8 * 1024 * 1024

## XLSX 整个归档默认允许的文件字节数。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_FILE_BYTES: int = 64 * 1024 * 1024

## XLSX ZIP 归档默认允许的条目数。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_ENTRY_COUNT: int = 4096

## XLSX ZIP 条目默认允许的压缩率上限。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_COMPRESSION_RATIO: int = 100

## XLSX ZIP 条目路径默认允许的最大字符数。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_PATH_LENGTH: int = 512

## XLSX ZIP 条目路径默认允许的最大目录深度。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_PATH_DEPTH: int = 32

## XLSX 工作簿默认允许读取的共享字符串数量。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_SHARED_STRINGS: int = 100000

## XLSX 工作表默认允许解析的行数。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_ROWS: int = 100000

## XLSX 工作表默认允许解析的列数。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_XLSX_COLUMNS: int = 512

## XML 1.0 第五版 [4]、[4a] 去掉冒号。OPC 关系 ID 允许非 ASCII 名称。
## [br]
## @api private
const _XML_NAME_START: String = r"A-Z_a-z\x{C0}-\x{D6}\x{D8}-\x{F6}\x{F8}-\x{2FF}\x{370}-\x{37D}\x{37F}-\x{1FFF}\x{200C}-\x{200D}\x{2070}-\x{218F}\x{2C00}-\x{2FEF}\x{3001}-\x{D7FF}\x{F900}-\x{FDCF}\x{FDF0}-\x{FFFD}\x{10000}-\x{EFFFF}"

## XML 命名空间规范中的 NCName。
## [br]
## @api private
const _XML_NCNAME: String = "[" + _XML_NAME_START + "][" + _XML_NAME_START + r"0-9.\x{B7}\x{300}-\x{36F}\x{203F}-\x{2040}-]*+"

## 支持的 Strict 与 Transitional 工作簿关系命名空间。
## [br]
## @api private
const _OFFICE_RELATIONSHIPS: Array[String] = ["http://schemas.openxmlformats.org/officeDocument/2006/relationships", "http://purl.oclc.org/ooxml/officeDocument/relationships",]

## 提供有界 XLSX ZIP 归档读取的内部支持脚本。
## [br]
## @api private
## [br]
const _ARCHIVE_READER_PATH: String = "res://addons/gf/extensions/archive/runtime/gf_bounded_zip_support.gd"


# --- 私有变量 ---

## 显式注入或首次 XLSX 请求时解析的归档读取器。
## [br]
## @api private
var _archive_reader: Script

## 首次检查 XML 命名空间前缀或工作簿关系标识时编译。
## [br]
## @api private
var _ncname_pattern: RegEx

## 原生数字只接受十进制或科学计数形式，业务列仍收到原始文本。
## [br]
## @api private
var _number_pattern: RegEx = RegEx.create_from_string(r"\A[+-]?(?:[0-9]++(?:\.[0-9]*+)?|\.[0-9]++)(?:[Ee][+-]?[0-9]++)?\z")

## 原生日历日期、时间及带时区的日期时间。日期天数另按月份检查。
## [br]
## @api private
var _date_pattern: RegEx


# --- Godot 生命周期方法 ---

# 可注入与 GF 归档读取器契约相同的实现。默认按需装载已安装的归档扩展。
func _init(archive_reader: Script = null) -> void:
	_archive_reader = archive_reader


# --- 公共方法 ---

## 解码 Reader 阶段载荷并保留格式无关的来源定位信息。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param source: 单表来源声明。
## [br]
## @param read_result: Reader 阶段结果。
## [br]
## @schema read_result: Dictionary，符合 gf.config_pipeline.reader_result@3。
## [br]
## @param options: 布局解析选项。
## [br]
## @schema options: Dictionary，可包含 work_limits 或共享 work_budget（二者互斥），以及 parse_options；解析选项覆盖 source.parse_options，但两处解析选项都不能声明 work_limits 或 work_budget。XLSX 展开单元格文本与 Reader 归档字节共同累计输入。
## [br]
## @return: Layout 阶段结果。
## [br]
## @schema return: Dictionary，包含 success、phase、data、header、header_location、row_locations、source、source_path、format、error_kind、error、error_line 和 error_column；预算失败另含 budget_report。表格返回真实表头位置，XLSX 成功时还包含实际 sheet_name 和 sheet_path。
func decode_source(
	source: GFConfigPipelineTableSource,
	read_result: Dictionary,
	options: Dictionary = {}
) -> Dictionary:
	if source == null:
		return _make_layout_failure(
			"invalid_table_source",
			GFDiagnosticMessage.create("config_pipeline.the_table_source_declaration_is_empty", "表来源声明为空。")
		)
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	var overrides: Dictionary = GFVariantData.as_dictionary(options.get("parse_options"))
	if (
		source.parse_options.has("work_limits")
		or source.parse_options.has("work_budget")
		or overrides.has("work_limits")
		or overrides.has("work_budget")
	):
		return _make_budget_failure(
			source,
			GFConfigWorkBudget.from_options({ "work_budget": null })
		)
	if not budget.admit_value(
		[source.parse_options, overrides],
		"layout.parse_options"
	):
		return _make_budget_failure(source, budget)
	var resolved_format: StringName = source.get_resolved_format()
	var source_path: String = source.source_path
	if not GFVariantData.get_option_bool(read_result, "success"):
		return _make_layout_failure(
			GFVariantData.get_option_string(
				read_result,
				"error_kind",
				"reader_failed"
			),
			GFDiagnosticMessage.get_field(read_result, "error"),
			source_path,
			resolved_format,
			GFVariantData.get_option_int(
				read_result,
				"error_code",
				ERR_CANT_OPEN
			),
			GFVariantData.get_option_dictionary(read_result, "context")
		)

	var parsed_options: GFConfigOptionsResult = _FIELDS.parse_settings(source.parse_options, options)
	if not parsed_options.success:
		return _make_layout_failure(
			"invalid_option_composition",
			parsed_options.error,
			source_path,
			resolved_format
		)
	var parse_options: Dictionary = parsed_options.options
	if GFVariantData.get_option_bool(options, "strict") and not parse_options.has("strict_row_width"):
		parse_options["strict_row_width"] = true
	if parse_options.has("layout") and not parse_options["layout"] is Dictionary:
		return _make_layout_failure(
			"invalid_structured_layout",
			GFDiagnosticMessage.create("config_pipeline.validation.invalid_layout_dictionary", "layout must be a dictionary."),
			source_path,
			resolved_format
		)
	if (
		parse_options.has("layout")
		and (
			resolved_format != GFConfigPipelineTableSource.FORMAT_CSV
			and resolved_format != GFConfigPipelineTableSource.FORMAT_XLSX
		)
	):
		return _make_layout_failure(
			"unsupported_structured_layout",
			GFDiagnosticMessage.create("config_pipeline.validation.invalid_structured_layout_source", "Structured layout requires CSV or XLSX cells."),
			source_path,
			resolved_format
		)
	parse_options["work_budget"] = budget
	if not source_path.is_empty():
		parse_options["source"] = source_path

	var source_receipt: Dictionary = GFVariantData.get_option_dictionary(read_result, "source_receipt")
	var parse_result: Dictionary = {}
	if resolved_format == GFConfigPipelineTableSource.FORMAT_XLSX:
		if GFVariantData.get_option_string(read_result, "payload_kind") != "file":
			return _make_layout_failure(
				"invalid_reader_payload",
				GFDiagnosticMessage.create("config_pipeline.the_xlsx_layout_requires_a_file_reader_payload", "XLSX Layout 需要 file Reader 载荷。"),
				source_path,
				resolved_format,
				ERR_INVALID_DATA
			)
		parse_options["strict"] = GFVariantData.get_option_bool(options, "strict")
		parse_result = _parse_xlsx_file(
			source_path,
			parse_options,
			source_receipt
		)
	else:
		if GFVariantData.get_option_string(read_result, "payload_kind") != "text":
			return _make_layout_failure(
				"invalid_reader_payload",
				GFDiagnosticMessage.create("config_pipeline.the_text_layout_requires_a_text_reader_payload", "文本 Layout 需要 text Reader 载荷。"),
				source_path,
				resolved_format,
				ERR_INVALID_DATA
			)
		var text: String = GFVariantData.get_option_string(read_result, "text")
		if resolved_format == GFConfigPipelineTableSource.FORMAT_CSV:
			parse_result = _decode_structured_csv(text, parse_options) if parse_options.has("layout") else GFConfigTableImporter.parse_csv_table(text, parse_options)
		elif resolved_format == GFConfigPipelineTableSource.FORMAT_JSON:
			parse_result = GFConfigTableImporter.parse_json_table(text, parse_options)
		elif resolved_format == GFConfigPipelineTableSource.FORMAT_CONFIG_FILE:
			parse_result = GFConfigTableImporter.parse_config_file_table(text, parse_options)
		else:
			return _make_layout_failure(
				"unsupported_source_format",
				GFDiagnosticMessage.create(
					"config_pipeline.unsupported_configuration_table_source_format",
					"不支持的配置表来源格式：%s。",
					[String(resolved_format)]
				),
				source_path,
				resolved_format,
				ERR_FILE_UNRECOGNIZED
			)
	if not budget.is_ok():
		return _make_budget_failure(source, budget)
	var result: Dictionary = _with_stage_result(
		parse_result,
		source_path,
		resolved_format
	)
	result["source_receipt"] = source_receipt.duplicate(true)
	return result


## 返回阶段实现的稳定描述，用于流水线诊断和编译指纹。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 阶段描述。
## [br]
## @schema return: Dictionary，包含 stage_id、implementation_version、implementation_dependencies、input_contract、output_contract 和 supported_formats。独立读取器文件列入依赖；内嵌或内存读取器另含 implementation_variant，用于标识所选子资源或源码摘要。
func get_stage_descriptor() -> Dictionary:
	var descriptor: Dictionary = {
		"stage_id": STAGE_ID,
		"implementation_version": IMPLEMENTATION_VERSION,
		"input_contract": "gf.config_pipeline.reader_result@3",
		"output_contract": "gf.config_pipeline.layout_result@3",
		"implementation_dependencies": [
			"res://addons/gf/tools/config_pipeline/gf_config_structured_layout.gd",
			"res://addons/gf/tools/config_pipeline/gf_config_pipeline_table_source.gd",
			"res://addons/gf/standard/utilities/config/gf_config_table_importer.gd",
			"res://addons/gf/standard/utilities/config/gf_config_work_budget.gd",
			"res://addons/gf/standard/common/gf_execution_budget.gd",
			"res://addons/gf/standard/foundation/variant/gf_variant_data.gd",
		],
		"supported_formats": [
			"csv",
			"json",
			"config_file",
			"xlsx",
		],
	}
	var dependencies: Array = descriptor.implementation_dependencies
	if _archive_reader == null:
		if ResourceLoader.exists(_ARCHIVE_READER_PATH):
			dependencies.append(_ARCHIVE_READER_PATH)
		return descriptor
	var origin: String = _archive_reader.resource_path
	if not origin.is_empty():
		origin = ProjectSettings.localize_path(origin)
	if origin.begins_with("res://") or origin.begins_with("user://"):
		dependencies.append(origin.get_slice("::", 0))
		if origin.contains("::"):
			descriptor["implementation_variant"] = origin
	elif _archive_reader.has_source_code():
		descriptor["implementation_variant"] = "sha256:" + _archive_reader.source_code.sha256_text()
	else:
		# 允许内存导表。需要可追溯指纹的调用由收集器报告来源不可用。
		descriptor["implementation_variant"] = ""
	return descriptor


# --- 私有/辅助方法 ---

## CSV 只复用已有词法解析器；结构化映射消费同一次解码的单元格与真实行号。
## [br]
## @api private
func _decode_structured_csv(text: String, options: Dictionary) -> Dictionary:
	var decoded: Dictionary = GFConfigTableImporter.decode_csv_rows(text, options)
	if not GFVariantData.get_option_bool(decoded, "success"):
		return decoded
	var rows: Array[Dictionary] = []
	var raw_rows: Array = GFVariantData.get_option_array(decoded, "rows")
	var row_numbers: PackedInt32Array = decoded["row_numbers"]
	for index: int in range(raw_rows.size()):
		var raw_row: PackedStringArray = raw_rows[index]
		var cells: Dictionary = {}
		for column: int in range(raw_row.size()):
			cells[column] = raw_row[column]
		rows.append(
			{
				"row_number": row_numbers[index],
				"logical_row": index + 1,
				"cells": cells,
			}
		)
	return GFConfigStructuredLayout.new().decode(rows, options)


## 预算失败清空布局载荷，保留首次失败的固定报告。
## [br]
## @api private
func _make_budget_failure(source: GFConfigPipelineTableSource, budget: GFConfigWorkBudget) -> Dictionary:
	var report: Dictionary = budget.get_report()
	var result: Dictionary = _make_layout_failure(
		GFVariantData.get_option_string(report, "error_kind"),
		GFDiagnosticMessage.get_field(report, "error"),
		source.source_path,
		source.get_resolved_format(),
		ERR_OUT_OF_MEMORY,
		{ "budget_report": report }
	)
	result["budget_report"] = report
	return result


## 将解析器结果补齐为 Layout 阶段约定的来源、格式和错误字段。
## [br]
## @api private
## [br]
func _with_stage_result(
	parse_result: Dictionary,
	source_path: String,
	resolved_format: StringName
) -> Dictionary:
	var result: Dictionary = parse_result
	result["phase"] = "layout"
	result["source_path"] = source_path
	result["format"] = resolved_format
	if not result.has("source"):
		result["source"] = source_path
	if GFVariantData.get_option_bool(result, "success"):
		result["error_kind"] = ""
		result["error_code"] = OK
	else:
		result["error_kind"] = GFVariantData.get_option_string(
			result,
			"error_kind",
			"parse_failed"
		)
		result["error_code"] = GFVariantData.get_option_int(
			result,
			"error_code",
			ERR_PARSE_ERROR
		)
	return result


## 按文件及归档预算打开 XLSX，并以可选 Reader 收据约束文件身份；在同一会话内读取目标表，清理失败优先于任何解析结果。
## [br]
## @api private
func _parse_xlsx_file(
	path: String,
	options: Dictionary,
	source_receipt: Dictionary = {}
) -> Dictionary:
	if _get_archive_reader() == null:
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.create("config_pipeline.archive_reader_missing", "XLSX 需要 GF Archive 归档读取器。"),
			path
		)
	var file_limit: int = _get_xlsx_limit(
		options,
		"max_xlsx_file_bytes",
		_DEFAULT_MAX_XLSX_FILE_BYTES
	)
	var archive_file_limit: int = _resolve_xlsx_archive_file_limit(file_limit)
	var total_uncompressed_limit: int = _resolve_xlsx_total_uncompressed_limit(options, file_limit)
	var size_file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if size_file == null:
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.create(
				"config_pipeline.validation.xlsx_open_failed",
				"XLSX open failed: %s",
				[error_string(FileAccess.get_open_error())]
			),
			path
		)
	var file_size: int = int(size_file.get_length())
	size_file.close()
	if _is_xlsx_limit_exceeded(file_size, file_limit):
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.create("config_pipeline.validation.xlsx_file_size", "XLSX file exceeds max_xlsx_file_bytes."),
			path
		)

	var expected_identity: Dictionary = {}
	if not source_receipt.is_empty():
		expected_identity = {
			"size_bytes": GFVariantData.get_option_int(
				source_receipt,
				"size_bytes",
				-1
			),
			"sha256": GFVariantData.get_option_string(source_receipt, "sha256"),
		}
	var archive_session: Dictionary = _archive_reader.call(
		&"open_archive",
		path,
		{
			"max_archive_bytes": archive_file_limit,
			"max_entry_count": _get_xlsx_limit(
				options,
				"max_xlsx_entry_count",
				_DEFAULT_MAX_XLSX_ENTRY_COUNT
			),
			"max_entry_compressed_bytes": _get_xlsx_limit(
				options,
				"max_xlsx_entry_bytes",
				_DEFAULT_MAX_XLSX_ENTRY_BYTES
			),
			"max_entry_uncompressed_bytes": _get_xlsx_limit(
				options,
				"max_xlsx_entry_bytes",
				_DEFAULT_MAX_XLSX_ENTRY_BYTES
			),
			"max_total_uncompressed_bytes": total_uncompressed_limit,
			"max_compression_ratio": _get_xlsx_limit(
				options,
				"max_xlsx_compression_ratio",
				_DEFAULT_MAX_XLSX_COMPRESSION_RATIO
			),
			"max_path_length": _get_xlsx_limit(
				options,
				"max_xlsx_path_length",
				_DEFAULT_MAX_XLSX_PATH_LENGTH
			),
			"max_path_depth": _get_xlsx_limit(
				options,
				"max_xlsx_path_depth",
				_DEFAULT_MAX_XLSX_PATH_DEPTH
			),
		},
		expected_identity
	)
	if not GFVariantData.get_option_bool(archive_session, "ok"):
		return _make_xlsx_parse_failure(
			_xlsx_archive_session_error(archive_session),
			path
		)
	var files: PackedStringArray = _archive_reader.call(&"get_files", archive_session)
	var workbook_result: Dictionary = _read_xlsx_workbook_sheets(
		archive_session,
		files,
		options
	)
	if not GFVariantData.get_option_bool(workbook_result, "success"):
		if _close_zip_session(archive_session) != OK:
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.create("config_pipeline.validation.xlsx_cleanup", "XLSX bounded ZIP session cleanup failed."),
				path
			)
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.get_field(workbook_result, "error"),
			path
		)
	var shared_strings_result: Dictionary = _read_xlsx_shared_strings(
		archive_session,
		files,
		GFVariantData.get_option_string(workbook_result, "strings_path"),
		options
	)
	if not GFVariantData.get_option_bool(shared_strings_result, "success"):
		if _close_zip_session(archive_session) != OK:
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.create("config_pipeline.validation.xlsx_cleanup", "XLSX bounded ZIP session cleanup failed."),
				path
			)
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.get_field(shared_strings_result, "error"),
			path
		)
	var shared_strings: PackedStringArray = _get_packed_string_array_value(GFVariantData.get_option_value(shared_strings_result, "strings"))
	var workbook_sheets: Array[Dictionary] = _get_dictionary_array_value(GFVariantData.get_option_value(workbook_result, "sheets"))
	var parsed_sheets: Dictionary = _decode_xlsx_sheets(
		archive_session,
		files,
		workbook_sheets,
		shared_strings,
		options,
		path
	)
	var close_error: Error = _close_zip_session(archive_session)
	if close_error != OK:
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.create("config_pipeline.validation.xlsx_cleanup", "XLSX bounded ZIP session cleanup failed."),
			path
		)
	return parsed_sheets


## 同一有界归档会话内按显式顺序读取工作表；名称索引与选择共享预算，任一失败撤销整批记录，不跨工作表续行。
## [br]
## @api private
func _decode_xlsx_sheets(
	session: Dictionary,
	files: PackedStringArray,
	sheets: Array[Dictionary],
	shared_strings: PackedStringArray,
	options: Dictionary,
	source_path: String
) -> Dictionary:
	var selection: Dictionary = _select_xlsx_sheets(
		sheets,
		options,
		source_path
	)
	if not GFVariantData.get_option_bool(selection, "success"):
		return selection
	var selected: Array[Dictionary] = selection["sheets"]
	var result: Dictionary = {}
	var records: Array[Dictionary] = []
	var locations: Array[Dictionary] = []
	var sheet_origins: Array[Dictionary] = []
	for sheet: Dictionary in selected:
		var worksheet_path: String = GFVariantData.get_option_string(sheet, "path")
		var worksheet_result: Dictionary = _zip_read_bytes(
			session,
			files,
			worksheet_path,
			_get_xlsx_limit(
				options,
				"max_xlsx_entry_bytes",
				_DEFAULT_MAX_XLSX_ENTRY_BYTES
			)
		)
		if not GFVariantData.get_option_bool(worksheet_result, "success"):
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.get_field(worksheet_result, "error"),
				source_path
			)
		var bytes: PackedByteArray = _get_packed_byte_array_value(worksheet_result.get("bytes"))
		if bytes.is_empty():
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.create(
					"config_pipeline.validation.empty_worksheet",
					"XLSX worksheet is empty: %s.",
					[worksheet_path]
				),
				source_path
			)
		var sheet_options: Dictionary = options.duplicate()
		sheet_options["sheet_name"] = GFVariantData.get_option_string(sheet, "name")
		sheet_options["sheet_path"] = worksheet_path
		var parsed: Dictionary = _parse_xlsx_sheet(
			bytes,
			shared_strings,
			sheet_options,
			worksheet_path
		)
		if not GFVariantData.get_option_bool(parsed, "success"):
			var context: Dictionary = GFVariantData.get_option_dictionary(parsed, "context")
			context["sheet_name"] = sheet_options["sheet_name"]
			context["sheet_path"] = worksheet_path
			parsed["context"] = context
			return parsed
		if not result.is_empty() and parsed.get("header") != result.get("header"):
			return _make_layout_failure(
				"inconsistent_sheet_headers",
				GFDiagnosticMessage.create("config_pipeline.validation.inconsistent_sheet_headers", "Merged sheets must produce the same root fields."),
				source_path
			)
		result = parsed
		var sheet_records: Array[Dictionary] = _get_dictionary_array_value(parsed.get("data"))
		var sheet_locations: Array[Dictionary] = _get_dictionary_array_value(parsed.get("row_locations"))
		for index: int in range(sheet_records.size()):
			var location: Dictionary = sheet_locations[index]
			location["row_index"] = records.size()
			location["sheet_name"] = sheet_options["sheet_name"]
			location["sheet_path"] = worksheet_path
			records.append(sheet_records[index])
			locations.append(location)
		sheet_origins.append(
			{
				"sheet_name": sheet_options["sheet_name"],
				"sheet_path": worksheet_path,
				"sheet_index": sheet.get("sheet_index"),
			}
		)
	result["data"] = records
	result["row_locations"] = locations
	result["sheets"] = sheet_origins
	if selected.size() == 1:
		result["sheet_name"] = selected[0]["name"]
		result["sheet_path"] = selected[0]["path"]
	else:
		var _sheet_name_erased: bool = result.erase("sheet_name")
		var _sheet_path_erased: bool = result.erase("sheet_path")
	return result


## 将 XLSX 文件大小限制中的零值解析为 ZIP 支持脚本的绝对归档上限。
## [br]
## @api private
## [br]
func _resolve_xlsx_archive_file_limit(file_limit: int) -> int:
	if file_limit != 0:
		return file_limit
	return _get_archive_reader().call(&"get_absolute_max_archive_bytes")


## 解析 XLSX 总解压大小限制；配置为零时使用 ZIP 支持脚本的绝对上限。
## [br]
## @api private
## [br]
func _resolve_xlsx_total_uncompressed_limit(options: Dictionary, file_limit: int) -> int:
	var total_uncompressed_limit: int = _get_xlsx_limit(
		options,
		"max_xlsx_total_uncompressed_bytes",
		file_limit
	)
	if total_uncompressed_limit != 0:
		return total_uncompressed_limit
	return _get_archive_reader().call(&"get_absolute_max_total_uncompressed_bytes")


## 有界读取共享字符串 XML，将同一 si 内各 t 的文本和 CDATA 拼接为一项；缺失内容视为空表，数量或解析失败保留部分值但返回失败状态。
## [br]
## @api private
func _read_xlsx_shared_strings(
	archive_session: Dictionary,
	files: PackedStringArray,
	strings_path: String,
	options: Dictionary
) -> Dictionary:
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	var result: PackedStringArray = PackedStringArray()
	if strings_path.is_empty():
		return _make_xlsx_shared_strings_result(true, result)
	var read_result: Dictionary = _zip_read_bytes(
		archive_session,
		files,
		strings_path,
		_get_xlsx_limit(
			options,
			"max_xlsx_entry_bytes",
			_DEFAULT_MAX_XLSX_ENTRY_BYTES
		)
	)
	if not GFVariantData.get_option_bool(read_result, "success"):
		return _make_xlsx_shared_strings_result(
			false,
			result,
			GFDiagnosticMessage.get_field(read_result, "error")
		)
	var bytes: PackedByteArray = _get_packed_byte_array_value(GFVariantData.get_option_value(read_result, "bytes"))
	var parser: _XlsxDocument = _XlsxDocument.new()
	var structure_error: Variant = _open_xlsx_xml(
		parser,
		bytes,
		"sst",
		strings_path,
		budget,
		GFVariantData.get_option_bool(options, "strict")
	)
	if not GFDiagnosticMessage.raw_text(structure_error).is_empty():
		return _make_xlsx_shared_strings_result(
			false,
			result,
			structure_error
		)

	var max_shared_strings: int = _get_xlsx_limit(
		options,
		"max_xlsx_shared_strings",
		_DEFAULT_MAX_XLSX_SHARED_STRINGS
	)
	var current_text: String = ""
	var in_shared_string: bool = false
	var in_text: bool = false
	var strict: bool = GFVariantData.get_option_bool(options, "strict")
	var ignored_depth: int = 0
	var read_error: Error = OK
	while true:
		if not budget.consume_work(1, "layout.xlsx_shared_strings"):
			return _make_xlsx_shared_strings_result(
				false,
				PackedStringArray(),
				GFDiagnosticMessage.get_field(
					budget.get_report(),
					"error"
				)
			)
		read_error = parser.read_content()
		if read_error != OK:
			break
		if (
			strict
			and in_shared_string
			and ignored_depth == 0
			and not parser.accepts_string_event("si")
		):
			return _make_xlsx_shared_strings_result(
				false,
				result,
				GFDiagnosticMessage.create("config_pipeline.validation.invalid_cell_content", "An XLSX shared string must contain plain text or rich text runs.")
			)
		ignored_depth = _xlsx_ignored_depth(parser, ignored_depth)
		if ignored_depth > 0:
			continue
		var node_type: XMLParser.NodeType = parser.get_node_type()
		if in_shared_string and in_text:
			var text: String = parser.character_data()
			if not text.is_empty():
				if not budget.admit_value(text, "layout.xlsx_shared_text"):
					return _make_xlsx_shared_strings_result(
						false,
						PackedStringArray(),
						GFDiagnosticMessage.get_field(
							budget.get_report(),
							"error"
						)
					)
				current_text += text
		if node_type == XMLParser.NODE_ELEMENT:
			var node_name: String = _xlsx_local_name(parser.get_node_name())
			if node_name == "si":
				if strict and not parser.has_parents(["sst"]):
					return _make_xlsx_shared_strings_result(
						false,
						result,
						GFDiagnosticMessage.create("config_pipeline.validation.invalid_shared_item", "XLSX shared string items must be direct children of sst.")
					)
				in_shared_string = not parser.is_empty()
				in_text = false
				current_text = ""
				if parser.is_empty():
					if _is_xlsx_limit_exceeded(
						result.size() + 1,
						max_shared_strings
					):
						return _make_xlsx_shared_strings_result(
							false,
							result,
							GFDiagnosticMessage.create("config_pipeline.validation.xlsx_shared_count", "XLSX shared string count exceeds max_xlsx_shared_strings.")
						)
					var _empty_text_appended: bool = result.append("")
			elif (
				in_shared_string
				and node_name == "t"
				and parser.owner != "rPh"
			):
				if strict and not parser.text_belongs_to("si"):
					return _make_xlsx_shared_strings_result(
						false,
						result,
						GFDiagnosticMessage.create("config_pipeline.validation.invalid_cell_content", "An XLSX cell must have a single compatible value source.")
					)
				in_text = not parser.is_empty() and parser.text_belongs_to("si")
		elif node_type == XMLParser.NODE_ELEMENT_END:
			var end_name: String = _xlsx_local_name(parser.get_node_name().rstrip(" \t\r\n"))
			if end_name == "t":
				in_text = false
			elif end_name == "si":
				if _is_xlsx_limit_exceeded(
					result.size() + 1,
					max_shared_strings
				):
					return _make_xlsx_shared_strings_result(
						false,
						result,
						GFDiagnosticMessage.create("config_pipeline.validation.xlsx_shared_count", "XLSX shared string count exceeds max_xlsx_shared_strings.")
					)
				var _text_appended: bool = result.append(current_text)
				in_shared_string = false
				in_text = false
				current_text = ""
	if read_error != ERR_FILE_EOF:
		return _make_xlsx_shared_strings_result(
			false,
			result,
			GFDiagnosticMessage.create(
				"config_pipeline.validation.xlsx_shared_part",
				"XLSX %s parse failed: %s.",
				[strings_path, error_string(read_error)]
			)
		)
	return _make_xlsx_shared_strings_result(true, result)


## 统一构造共享字符串读取结果，并复制传入的 PackedStringArray。
## [br]
## @api private
## [br]
func _make_xlsx_shared_strings_result(
	success: bool,
	strings: PackedStringArray,
	error: Variant = ""
) -> Dictionary:
	var result: Dictionary = { "success": success, "strings": strings.duplicate() }
	GFDiagnosticMessage.set_field(
		result,
		"error",
		error
	)
	return result


## 将每个工作表与唯一的工作簿关系绑定。物理文件顺序不能代替声明顺序。
## [br]
## @api private
func _read_xlsx_workbook_sheets(
	archive_session: Dictionary,
	files: PackedStringArray,
	options: Dictionary
) -> Dictionary:
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	var max_entry_bytes: int = _get_xlsx_limit(
		options,
		"max_xlsx_entry_bytes",
		_DEFAULT_MAX_XLSX_ENTRY_BYTES
	)
	var index: Dictionary = _read_xlsx_package_index(
		archive_session,
		files,
		max_entry_bytes,
		budget,
		GFVariantData.get_option_bool(options, "strict")
	)
	if not GFVariantData.get_option_bool(index, "success"):
		return index
	var workbook_path: String = index["officeDocument"]
	var workbook_result: Dictionary = _zip_read_bytes(
		archive_session,
		files,
		workbook_path,
		max_entry_bytes
	)
	if not GFVariantData.get_option_bool(workbook_result, "success"):
		var message_report: Dictionary = { "success": false, "sheets": [], }
		GFDiagnosticMessage.set_field(
			message_report,
			"error",
			GFDiagnosticMessage.get_field(workbook_result, "error")
		)
		return message_report
	var workbook_bytes: PackedByteArray = _get_packed_byte_array_value(GFVariantData.get_option_value(workbook_result, "bytes"))
	if workbook_bytes.is_empty():
		return _xlsx_relationship_failure()

	var sheets_result: Dictionary = _parse_xlsx_workbook_sheet_entries(
		workbook_bytes,
		workbook_path,
		budget,
		GFVariantData.get_option_bool(options, "strict")
	)
	if not GFVariantData.get_option_bool(sheets_result, "success"):
		var message_report: Dictionary = { "success": false, "sheets": [], }
		GFDiagnosticMessage.set_field(
			message_report,
			"error",
			GFDiagnosticMessage.get_field(sheets_result, "error")
		)
		return message_report
	var sheets: Array[Dictionary] = _get_dictionary_array_value(GFVariantData.get_option_value(sheets_result, "sheets"))
	var relationships: Dictionary = index["relationships"]
	var used_relations: Dictionary = {}
	var used_ids: Dictionary = {}
	for sheet: Dictionary in sheets:
		var relation_id: String = GFVariantData.get_option_string(sheet, "relation_id")
		var relation: Dictionary = GFVariantData.as_dictionary(relationships.get(relation_id))
		var part_path: String = GFVariantData.get_option_string(relation, "path")
		var kind: String = GFVariantData.get_option_string(relation, "kind")
		var sheet_id: int = GFVariantData.get_option_int(
			sheet,
			"sheet_id",
			-1
		)
		if (
			used_relations.has(relation_id)
			or GFVariantData.get_option_string(sheet, "name").strip_edges().is_empty()
			or part_path.is_empty()
			or sheet_id < 0
			or used_ids.has(sheet_id)
		):
			return _xlsx_relationship_failure()
		used_relations[relation_id] = true
		used_ids[sheet_id] = true
		sheet["path"] = part_path
		sheet["kind"] = kind
	return {
		"success": true,
		"sheets": sheets,
		"strings_path": index.get("sharedStrings", ""),
		"error": "",
	}


## 按 OOXML unsignedInt 解析。零是有效编号，缺失或非法时返回 -1。
## [br]
## @api private
func _xlsx_sheet_id(raw: String) -> int:
	var digits: String = raw.lstrip(" \t\r\n").rstrip(" \t\r\n")
	var limit: int = 0 if digits.begins_with("-") else 4_294_967_295
	var start: int = 1 if digits.begins_with("-") or digits.begins_with("+") else 0
	if start == digits.length():
		return -1
	var result: int = 0
	for index: int in range(
		start,
		digits.length()
	):
		var digit: int = digits.unicode_at(index) - 48
		if digit < 0 or digit > 9:
			return -1
		result = result * 10 + digit
		if result > limit:
			return -1
	return result


## 工作表绑定失败时清空中间结果，拒绝按文件名猜测其他工作表。
## [br]
## @api private
func _xlsx_relationship_failure() -> Dictionary:
	var result: Dictionary = {
		"success": false,
		"sheets": [],
		"relationships": {},
	}
	GFDiagnosticMessage.set_field(
		result,
		"error",
		GFDiagnosticMessage.create("config_pipeline.validation.xlsx_invalid_relationship", "XLSX workbook relationships are missing, invalid or ambiguous.")
	)
	return result


## 按文档顺序收集 sheet 名称、编号和通过命名空间检查的关系标识。
## [br]
## @api private
func _parse_xlsx_workbook_sheet_entries(
	bytes: PackedByteArray,
	workbook_path: String,
	budget: GFConfigWorkBudget,
	strict: bool
) -> Dictionary:
	var result: Array[Dictionary] = []
	var parser: _XlsxDocument = _XlsxDocument.new()
	var structure_error: Variant = _open_xlsx_xml(
		parser,
		bytes,
		"workbook",
		workbook_path,
		budget,
		strict
	)
	if not GFDiagnosticMessage.raw_text(structure_error).is_empty():
		var failure: Dictionary = { "success": false, "sheets": result, }
		GFDiagnosticMessage.set_field(
			failure,
			"error",
			structure_error
		)
		return failure
	var extension_depth: int = 0
	var read_error: Error = OK
	while true:
		if not budget.consume_work(1, "layout.xlsx_workbook"):
			var failure: Dictionary = { "success": false, "sheets": [], }
			GFDiagnosticMessage.set_field(
				failure,
				"error",
				GFDiagnosticMessage.get_field(
					budget.get_report(),
					"error"
				)
			)
			return failure
		read_error = parser.read_event()
		if read_error != OK:
			break
		extension_depth = _xlsx_ignored_depth(parser, extension_depth)
		if extension_depth > 0:
			continue
		if parser.get_node_type() != XMLParser.NODE_ELEMENT:
			continue
		if _xlsx_local_name(parser.get_node_name()) != "sheet":
			continue

		var entry: Dictionary = {
			"name": _get_xml_attribute(parser, "name"),
			"sheet_index": result.size(),
			"sheet_id": _xlsx_sheet_id(_get_xml_attribute(parser, "sheetId")),
			"relation_id": _xlsx_relation_id(parser),
			"path": "",
		}
		result.append(entry)
	if read_error != ERR_FILE_EOF:
		var failure: Dictionary = { "success": false, "sheets": result, }
		GFDiagnosticMessage.set_field(
			failure,
			"error",
			GFDiagnosticMessage.create(
				"config_pipeline.validation.xlsx_workbook_xml",
				"XLSX %s parse failed: %s.",
				[workbook_path, error_string(read_error)]
			)
		)
		return failure
	return {
		"success": true,
		"sheets": result,
		"error": "",
	}


## 汇总包级关系、内容类型和工作簿关系。只读取元数据，不解压页签正文。
## [br]
## @api private
func _read_xlsx_package_index(
	session: Dictionary,
	files: PackedStringArray,
	max_bytes: int,
	budget: GFConfigWorkBudget,
	strict: bool
) -> Dictionary:
	var archive_paths: Dictionary = {}
	for entry_path: String in files:
		archive_paths[entry_path] = true
	var types: Dictionary = {}
	var index: Dictionary = {
		"success": true,
		"relationships": {},
		"types": types,
		"files": archive_paths,
		"roles": { "[content_types].xml": "metadata" },
	}
	for phase: String in [
		"types",
		"package",
		"workbook",
	]:
		var path: String = "[Content_Types].xml"
		var base: String = ""
		if phase == "package":
			path = "_rels/.rels"
		elif phase == "workbook":
			if not index.has("officeDocument"):
				return _xlsx_relationship_failure()
			base = index["officeDocument"]
			path = base.get_base_dir().path_join("_rels").path_join(base.get_file() + ".rels")
		var entry: Dictionary = _zip_read_bytes(
			session,
			files,
			path,
			max_bytes
		)
		if not GFVariantData.get_option_bool(entry, "success"):
			return entry
		if not GFVariantData.get_option_bool(entry, "exists"):
			return _xlsx_relationship_failure()
		if phase != "types" and not _xlsx_part_type_matches(
			types,
			path.to_lower(),
			"relationships"
		):
			return _xlsx_relationship_failure()
		var bytes: PackedByteArray = _get_packed_byte_array_value(entry.get("bytes"))
		var content_types: bool = path == "[Content_Types].xml"
		var root: String = "Types" if content_types else "Relationships"
		var parser: _XlsxDocument = _XlsxDocument.new()
		var error: Variant = _open_xlsx_xml(
			parser,
			bytes,
			root,
			path,
			budget,
			strict
		)
		if not GFDiagnosticMessage.raw_text(error).is_empty():
			return _xlsx_metadata_failure(error)
		var seen: Dictionary = {}
		var extension_depth: int = 0
		var read_error: Error = parser.read_event()
		while read_error == OK:
			if not budget.consume_work(1, "layout.xlsx_relationships"):
				return _xlsx_metadata_failure(
					GFDiagnosticMessage.get_field(
						budget.get_report(),
						"error"
					)
				)
			extension_depth = _xlsx_ignored_depth(parser, extension_depth)
			if parser.get_node_type() == XMLParser.NODE_ELEMENT and extension_depth == 0:
				var local: String = _xlsx_local_name(parser.get_node_name())
				if content_types and local in ["Override", "Default"]:
					if not _index_xlsx_content_type(
						parser,
						local,
						types
					):
						return _xlsx_relationship_failure()
				elif not content_types and local == "Relationship":
					if not _index_xlsx_relationship(
						parser,
						base,
						seen,
						index
					):
						return _xlsx_relationship_failure()
			read_error = parser.read_event()
		if read_error != ERR_FILE_EOF:
			return _xlsx_relationship_failure()
	return index


## 保留元数据解析或工作预算的原始诊断。
## [br]
## @api private
func _xlsx_metadata_failure(message: Variant) -> Dictionary:
	var failure: Dictionary = { "success": false }
	GFDiagnosticMessage.set_field(
		failure,
		"error",
		message
	)
	return failure


## 包中的显式部件类型优先于按扩展名声明的默认类型。
## [br]
## @api private
func _index_xlsx_content_type(
	parser: _XlsxDocument,
	local: String,
	types: Dictionary
) -> bool:
	var key: String
	if local == "Override":
		var part: String = _get_xml_attribute(parser, "PartName")
		if not part.begins_with("/"):
			return false
		key = _normalize_xlsx_relationship_target("", part).to_lower()
	else:
		var extension: String = _get_xml_attribute(parser, "Extension").to_lower()
		if (
			extension.is_empty()
			or extension.contains("/")
			or extension.contains(".")
		):
			return false
		key = "*." + extension
	var content_type: String = _get_xml_attribute(parser, "ContentType").strip_edges().to_lower()
	if (
		key.is_empty()
		or types.has(key)
		or content_type.is_empty()
	):
		return false
	types[key] = content_type
	return true


## 显式声明优先。没有覆盖时仅按部件的实际扩展名查找。
## [br]
## @api private
func _xlsx_part_type_matches(
	types: Dictionary,
	identity: String,
	kind: String
) -> bool:
	var key: String = identity if types.has(identity) else "*." + identity.get_extension()
	var content_type: String = types.get(key, "")
	if kind == "relationships":
		return content_type == "application/vnd.openxmlformats-package.relationships+xml"
	var subtype: String = "sheet.main" if kind == "officeDocument" else kind.to_lower()
	return content_type == "application/vnd.openxmlformats-officedocument.spreadsheetml.%s+xml" % subtype


## 只解释支持的完整关系 URI。其他内部部件仍占用目标，不能与已识别部件复用。
## [br]
## @api private
func _xlsx_relationship_kind(uri: String) -> String:
	for namespace_uri: String in _OFFICE_RELATIONSHIPS:
		var prefix: String = namespace_uri + "/"
		if uri.begins_with(prefix):
			var kind: String = uri.substr(prefix.length())
			if kind in [
				"officeDocument",
				"sharedStrings",
				"worksheet",
				"chartsheet",
				"dialogsheet",
			]:
				return kind
	return ""


## 关系 ID 在各自文件内唯一，部件用途在整个包内统一核对。
## [br]
## @api private
func _index_xlsx_relationship(
	parser: _XlsxDocument,
	base: String,
	seen: Dictionary,
	index: Dictionary
) -> bool:
	var relation_id: String = _get_xml_attribute(parser, "Id")
	if seen.has(relation_id) or not _valid_xlsx_ncname(relation_id):
		return false
	seen[relation_id] = true
	var relation_type: String = _get_xml_attribute(parser, "Type")
	if relation_type.is_empty() or relation_type.contains("\\"):
		return false
	var kind: String = _xlsx_relationship_kind(relation_type)
	if not kind.is_empty() and base.is_empty() != (kind == "officeDocument"):
		return false
	if parser.has_attribute("TargetMode"):
		var mode: String = _get_xml_attribute(parser, "TargetMode")
		if mode == "External":
			return kind.is_empty()
		if mode != "Internal":
			return false
	var target: String = _get_xml_attribute(parser, "Target")
	var path: String = _normalize_xlsx_relationship_target(base, target)
	if path.is_empty():
		return false
	var identity: String = path.to_lower()
	var roles: Dictionary = index["roles"]
	if roles.has(identity):
		return kind.is_empty() and roles[identity] == ""
	roles[identity] = kind
	if kind.is_empty():
		return true
	var types: Dictionary = index["types"]
	var archive_paths: Dictionary = index["files"]
	if (
		not archive_paths.has(path)
		or ("/" + identity).contains("/_rels/")
		or not _xlsx_part_type_matches(
			types,
			identity,
			kind
		)
	):
		return false
	if kind in ["officeDocument", "sharedStrings"]:
		if index.has(kind):
			return false
		index[kind] = path
	else:
		var relationships: Dictionary = index["relationships"]
		relationships[relation_id] = { "path": path, "kind": kind }
	return true


## 按工作簿中的记录选择，保留同一行的名称、声明序号和文件路径。
## [br]
## @api private
func _select_xlsx_sheets(
	sheets: Array[Dictionary],
	options: Dictionary,
	source_path: String
) -> Dictionary:
	var names: Array = []
	if options.has("sheet_names"):
		if (
			options.has("sheet_name")
			or options.has("sheet_index")
			or not options["sheet_names"] is Array
		):
			return _make_layout_failure(
				"invalid_sheet_selection",
				GFDiagnosticMessage.create("config_pipeline.validation.invalid_sheet_selection", "sheet_names must be an array and cannot combine with sheet_name or sheet_index."),
				source_path
			)
		names = options["sheet_names"]
	else:
		var raw_index: Variant = options.get("sheet_index", 0)
		var raw_name: Variant = options.get("sheet_name", "")
		var valid_name: bool = raw_name is String or raw_name is StringName
		if not raw_index is int or not valid_name:
			return _make_layout_failure(
				"invalid_sheet_selection",
				GFDiagnosticMessage.create("config_pipeline.validation.invalid_sheet_selector", "sheet_index must be an integer and sheet_name must be a string."),
				source_path
			)
		var index: int = raw_index
		if index < 0 or index >= sheets.size():
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.create("config_pipeline.validation.missing_xlsx_sheet", "XLSX sheet not found."),
				source_path
			)
		var name: String = str(raw_name)
		if name.is_empty():
			if not options.has("sheet_index"):
				# 默认选择第一个数据页，显式索引始终指向工作簿的原始页签。
				for sheet: Dictionary in sheets:
					if sheet["kind"] == "worksheet":
						index = sheet["sheet_index"]
						break
			name = GFVariantData.get_option_string(
				sheets[index],
				"name"
			)
		names.append(name)
	if names.is_empty():
		return _make_layout_failure(
			"invalid_sheet_selection",
			GFDiagnosticMessage.create("config_pipeline.validation.empty_sheet_selection", "sheet_names cannot be empty."),
			source_path
		)

	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	var by_name: Dictionary = {}
	for sheet: Dictionary in sheets:
		if not budget.consume_work(1, "layout.xlsx_sheet_name_index"):
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.get_field(
					budget.get_report(),
					"error"
				),
				source_path
			)
		var name: String = GFVariantData.get_option_string(sheet, "name")
		# 保留歧义，未选中的同名表不影响其他唯一名称。
		by_name[name] = {} if by_name.has(name) else sheet

	var selected: Array[Dictionary] = []
	var seen: Dictionary = {}
	for value: Variant in names:
		if not budget.consume_work(1, "layout.xlsx_sheet_selection"):
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.get_field(
					budget.get_report(),
					"error"
				),
				source_path
			)
		if (
			not value is String
			or value == ""
			or seen.has(value)
		):
			return _make_layout_failure(
				"invalid_sheet_selection",
				GFDiagnosticMessage.create("config_pipeline.validation.invalid_sheet_names", "sheet_names must contain unique non-empty strings."),
				source_path
			)
		seen[value] = true
		var match_record: Dictionary = GFVariantData.as_dictionary(by_name.get(value))
		if match_record.is_empty():
			return _make_layout_failure(
				"invalid_sheet_selection",
				GFDiagnosticMessage.create(
					"config_pipeline.validation.ambiguous_sheet",
					"A selected sheet is missing or ambiguous: %s.",
					[value]
				),
				source_path
			)
		if match_record["kind"] != "worksheet":
			return _make_layout_failure(
				"non_data_sheet",
				GFDiagnosticMessage.create(
					"config_pipeline.validation.non_data_sheet",
					"XLSX tab '%s' is not a data worksheet.",
					[value]
				),
				source_path
			)
		selected.append(match_record)
	return { "success": true, "sheets": selected }


## 把 v 和 inlineStr 文本收集为稀疏单元格；结构化模式拒绝非法或重复坐标并保留合并区域，平表保持原有读取约定。
## [br]
## @api private
func _parse_xlsx_sheet(
	bytes: PackedByteArray,
	shared_strings: PackedStringArray,
	options: Dictionary,
	entry_path: String
) -> Dictionary:
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	var parser: _XlsxDocument = _XlsxDocument.new()
	var structure_error: Variant = _open_xlsx_xml(
		parser,
		bytes,
		"worksheet",
		entry_path,
		budget,
		GFVariantData.get_option_bool(options, "strict")
	)
	if not GFDiagnosticMessage.raw_text(structure_error).is_empty():
		return _make_xlsx_parse_failure(
			structure_error,
			GFVariantData.get_option_string(options, "source")
		)
	var rows: Array[Dictionary] = []
	var merged_ranges: Array[Dictionary] = []
	var structured: bool = options.has("layout")
	var max_rows: int = _get_xlsx_limit(
		options,
		"max_xlsx_rows",
		_DEFAULT_MAX_XLSX_ROWS
	)
	var max_columns: int = _get_xlsx_limit(
		options,
		"max_xlsx_columns",
		_DEFAULT_MAX_XLSX_COLUMNS
	)
	var current_cells: Dictionary = {}
	var current_types: Dictionary[int, int] = {}
	var current_refs: Dictionary[int, String] = {}
	var current_row_number: int = 0
	var current_cell_ref: String = ""
	var current_cell_type: String = ""
	var current_cell_value: String = ""
	var resolved_input_bytes: int = 0
	var in_cell: bool = false
	var strict: bool = GFVariantData.get_option_bool(options, "strict")
	var value_source: String = ""
	var has_formula: bool = false
	var seen_rows: Dictionary[int, bool] = {}
	var seen_sheet_data: bool = false
	var in_value: bool = false
	var in_inline_text: bool = false

	var ignored_depth: int = 0
	var read_error: Error = OK
	while true:
		if not budget.consume_work(1, "layout.xlsx_sheet"):
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.get_field(
					budget.get_report(),
					"error"
				),
				GFVariantData.get_option_string(options, "source")
			)
		read_error = parser.read_content()
		if read_error != OK:
			break
		# 字符在下一标签到达时交付，进入忽略子树或离开当前单元格前先核对归属。
		if (
			strict
			and in_cell
			and ignored_depth == 0
			and not parser.accepts_cell_event(value_source)
		):
			return _invalid_xlsx_cell(
				options,
				current_cell_ref,
				current_row_number
			)
		if (
			strict
			and (
				in_value
				or in_inline_text
			)
			and parser.get_node_type() == XMLParser.NODE_ELEMENT
		):
			return _invalid_xlsx_cell(
				options,
				current_cell_ref,
				current_row_number
			)
		ignored_depth = _xlsx_ignored_depth(parser, ignored_depth)
		if ignored_depth > 0:
			continue
		var node_type: XMLParser.NodeType = parser.get_node_type()
		if in_inline_text or in_value:
			current_cell_value += parser.character_data()
		if node_type == XMLParser.NODE_ELEMENT:
			var node_name: String = _xlsx_local_name(parser.get_node_name())
			if strict and node_name == "sheetData":
				if seen_sheet_data or not parser.has_parents(["worksheet"]):
					return _make_xlsx_parse_failure(
						GFDiagnosticMessage.create("config_pipeline.validation.invalid_sheet_data", "XLSX sheetData must occur once directly under worksheet."),
						GFVariantData.get_option_string(options, "source")
					)
				seen_sheet_data = true
			elif node_name == "row":
				# 缺省行号延续上一逻辑行。显式空串仍须校验，空行也占用一个位置。
				var next_row: int = current_row_number + 1
				var row_reference: String = _get_xml_attribute(parser, "r")
				if structured or strict:
					current_row_number = _xlsx_row_number(row_reference) if parser.has_attribute("r") else next_row
					if current_row_number == 0 or current_row_number > 1048576:
						return _make_xlsx_parse_failure(
							GFDiagnosticMessage.create("config_pipeline.validation.invalid_sheet_row_reference", "XLSX row references must be decimal integers from 1 to 1048576 without leading zeros."),
							GFVariantData.get_option_string(options, "source"),
							next_row,
							1
						)
				else:
					current_row_number = _parse_positive_int(row_reference, next_row)
				current_cells = {}
				current_types = {}
				current_refs = {}
				if strict:
					if seen_rows.has(current_row_number) or not parser.has_parents(["worksheet", "sheetData"]):
						return _make_xlsx_parse_failure(
							GFDiagnosticMessage.create("config_pipeline.validation.invalid_sheet_rows", "XLSX rows must be unique children of sheetData."),
							GFVariantData.get_option_string(options, "source"),
							current_row_number,
							1
						)
					seen_rows[current_row_number] = true
				if structured:
					if parser.is_empty():
						if _is_xlsx_limit_exceeded(
							rows.size() + 1,
							max_rows
						):
							return _make_xlsx_parse_failure(
								GFDiagnosticMessage.create("config_pipeline.validation.xlsx_row_count", "XLSX row count exceeds max_xlsx_rows."),
								GFVariantData.get_option_string(options, "source")
							)
						rows.append({ "row_number": current_row_number, "cells": {} })
			elif node_name == "c":
				in_cell = not parser.is_empty()
				value_source = ""
				has_formula = false
				current_cell_ref = _get_xml_attribute(parser, "r")
				current_cell_type = _get_xml_attribute(parser, "t")
				current_cell_value = ""
				if structured or strict:
					var coordinate: Vector2i = _parse_xlsx_coordinate(current_cell_ref)
					if (
						not parser.has_parents(
							[
								"worksheet",
								"sheetData",
								"row",
							]
						)
						or coordinate.x != current_row_number
						or coordinate.y <= 0
						or current_cells.has(coordinate.y - 1)
						or _is_xlsx_limit_exceeded(coordinate.y, max_columns)
					):
						return _make_xlsx_parse_failure(
							GFDiagnosticMessage.create("config_pipeline.validation.invalid_row_cells", "XLSX requires unique cells within the declared row and column limits."),
							GFVariantData.get_option_string(options, "source"),
							current_row_number,
							coordinate.y
						)
					if (
						strict
						and parser.has_attribute("t")
						and current_cell_type not in _XLSX_CELL_TYPES
					):
						var sheet: String = GFVariantData.get_option_string(options, "sheet_name")
						var diagnostic: Dictionary
						if current_cell_type == "e":
							diagnostic = GFDiagnosticMessage.create(
								"config_pipeline.validation.xlsx_cell_error",
								"XLSX %s!%s contains a native error cell.",
								[sheet, current_cell_ref]
							)
						else:
							diagnostic = GFDiagnosticMessage.create(
								"config_pipeline.validation.xlsx_cell_type",
								"XLSX %s!%s has an unknown cell type '%s'.",
								[
									sheet,
									current_cell_ref,
									current_cell_type.left(64),
								]
							)
						return _xlsx_cell_failure(
							diagnostic,
							options,
							current_cell_ref,
							coordinate.x,
							coordinate.y
						)
				# 自闭合单元格没有独立的结束事件，所有布局和模式都走同一个值解析入口。
				if parser.is_empty():
					node_type = XMLParser.NODE_ELEMENT_END
			elif node_name == "f" and in_cell:
				var invalid_formula: bool = (
					parser.owner != "c"
					or has_formula
					or not value_source.is_empty()
					or current_cell_type == "inlineStr"
				)
				if strict and invalid_formula:
					return _invalid_xlsx_cell(
						options,
						current_cell_ref,
						current_row_number
					)
				has_formula = true
			elif node_name in ["v", "is"]:
				# 空节点也占用来源。一次值内的注释、CDATA 和多段文本不产生新来源。
				if (
					strict
					and (
						not in_cell
						or not parser.has_parents(
							[
								"worksheet",
								"sheetData",
								"row",
								"c",
							]
						)
						or not value_source.is_empty()
						or (node_name == "is") != (current_cell_type == "inlineStr")
					)
				):
					return _invalid_xlsx_cell(
						options,
						current_cell_ref,
						current_row_number
					)
				value_source = node_name
				in_value = (
					in_cell
					and node_name == "v"
					and not parser.is_empty()
				)
			elif (
				in_cell
				and node_name == "t"
				and parser.owner != "rPh"
			):
				var compatible: bool = (
					current_cell_type == "inlineStr"
					and value_source == "is"
					and parser.text_belongs_to("is")
				)
				if strict and not compatible:
					return _invalid_xlsx_cell(
						options,
						current_cell_ref,
						current_row_number
					)
				in_inline_text = compatible and not parser.is_empty()
			elif structured and node_name == "mergeCell":
				if strict and not parser.has_parents(["worksheet", "mergeCells"]):
					return _make_xlsx_parse_failure(
						GFDiagnosticMessage.create("config_pipeline.validation.invalid_merge_parent", "XLSX mergeCell must occur under worksheet/mergeCells."),
						GFVariantData.get_option_string(options, "source")
					)
				var merge_ref: String = _get_xml_attribute(parser, "ref")
				var range_result: Dictionary = _parse_xlsx_merge_range(merge_ref)
				if range_result.is_empty():
					return _make_xlsx_parse_failure(
						GFDiagnosticMessage.create(
							"config_pipeline.validation.invalid_merged_range",
							"Invalid XLSX merged range: %s.",
							[merge_ref]
						),
						GFVariantData.get_option_string(options, "source")
					)
				merged_ranges.append(range_result)
		if node_type == XMLParser.NODE_ELEMENT_END:
			var end_name: String = _xlsx_local_name(parser.get_node_name().rstrip(" \t\r\n"))
			if end_name == "v":
				in_value = false
			elif end_name == "t":
				in_inline_text = false
			elif end_name == "c":
				var column_index: int = _xlsx_column_index_from_cell_ref(current_cell_ref)
				if structured:
					var coordinate: Vector2i = _parse_xlsx_coordinate(current_cell_ref)
					if (
						coordinate.x != current_row_number
						or coordinate.y != column_index + 1
						or current_cells.has(column_index)
					):
						return _make_xlsx_parse_failure(
							GFDiagnosticMessage.create("config_pipeline.validation.invalid_cell_references", "Structured XLSX requires unique cells with exact row and column references."),
							GFVariantData.get_option_string(options, "source"),
							current_row_number,
							column_index + 1
						)
				if _is_xlsx_limit_exceeded(
					column_index + 1,
					max_columns
				):
					return _make_xlsx_parse_failure(
						GFDiagnosticMessage.create("config_pipeline.validation.xlsx_column_count", "XLSX column count exceeds max_xlsx_columns."),
						GFVariantData.get_option_string(options, "source"),
						current_row_number,
						column_index + 1
					)
				# 空字符串公式可以明确缓存空文本。其他公式必须有可读取的物理值。
				if strict and has_formula:
					var missing: bool = current_cell_type != "str" and current_cell_value.strip_edges().is_empty()
					if value_source != "v" or missing:
						return _invalid_xlsx_cell(
							options,
							current_cell_ref,
							current_row_number
						)
				var cell_result: Dictionary = _resolve_xlsx_cell_value(
					current_cell_value,
					current_cell_type,
					shared_strings,
					current_cell_ref,
					options
				)
				if not GFVariantData.get_option_bool(cell_result, "success"):
					return _xlsx_cell_failure(
						GFDiagnosticMessage.get_field(cell_result, "error"),
						options,
						current_cell_ref,
						current_row_number,
						column_index + 1
					)
				# 坐标只决定是否写入行。不能定位的单元格也必须先通过值校验。
				if column_index >= 0:
					var cell_value: String = GFVariantData.get_option_string(cell_result, "value")
					if not budget.admit_value(cell_value, "layout.xlsx_cell"):
						return _make_xlsx_parse_failure(
							GFDiagnosticMessage.get_field(
								budget.get_report(),
								"error"
							),
							GFVariantData.get_option_string(options, "source")
						)
					var cell_input_bytes: int = _get_xlsx_text_input_bytes(cell_value, budget)
					# 预检全部物理单元格；同坐标覆盖与空白裁剪不得减少已经解析的输入。
					if cell_input_bytes < 0 or not budget.check_input_bytes(
						resolved_input_bytes + cell_input_bytes,
						"layout.xlsx_cell_input"
					):
						return _make_xlsx_parse_failure(
							GFDiagnosticMessage.get_field(
								budget.get_report(),
								"error"
							),
							GFVariantData.get_option_string(options, "source")
						)
					resolved_input_bytes += cell_input_bytes
					current_cells[column_index] = cell_value
					if not current_cell_ref.is_empty():
						current_refs[column_index] = current_cell_ref
					match current_cell_type:
						"", "n":
							# 严格模式已在缓存校验中检查整串语法。普通模式把非法原文交给 Schema 决定失败策略。
							var valid_number: bool = strict or _number_pattern.search(current_cell_value.strip_edges()) != null
							current_types[column_index] = TYPE_FLOAT if valid_number else TYPE_NIL
						"b":
							current_types[column_index] = TYPE_BOOL if current_cell_value in ["0", "1"] else TYPE_NIL
						"s", "str", "inlineStr":
							current_types[column_index] = TYPE_STRING
						_:
							current_types[column_index] = TYPE_NIL
				in_cell = false
				in_value = false
				in_inline_text = false
			elif end_name == "row":
				if _is_xlsx_limit_exceeded(
					rows.size() + 1,
					max_rows
				):
					return _make_xlsx_parse_failure(
						GFDiagnosticMessage.create("config_pipeline.validation.xlsx_row_count", "XLSX row count exceeds max_xlsx_rows."),
						GFVariantData.get_option_string(options, "source"),
						current_row_number,
						1
					)
				# 行号只用于诊断。每个实际读取的行独立携带值和来源，即使行号重复。
				rows.append(
					{
						"row_number": current_row_number,
						"cells": current_cells,
						"cell_types": current_types,
						"cell_refs": current_refs,
					}
				)
				current_cells = {}
				current_types = {}
				current_refs = {}

	if read_error != ERR_FILE_EOF:
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.create(
				"config_pipeline.validation.xlsx_parse_part_failed",
				"XLSX %s parse failed: %s.",
				[entry_path, error_string(read_error)]
			),
			GFVariantData.get_option_string(options, "source"),
			current_row_number,
			1
		)
	return _xlsx_rows_to_parse_result(
		rows,
		options,
		resolved_input_bytes,
		merged_ranges
	)


## 将稀疏单元格展开为行数组，同时传递物理行号；补计被覆盖或裁剪的输入字节，保留文本由通用行导入器计量，避免重复收费。
## [br]
## @api private
func _xlsx_rows_to_parse_result(
	rows: Array[Dictionary],
	options: Dictionary,
	resolved_input_bytes: int,
	merged_ranges: Array[Dictionary] = []
) -> Dictionary:
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	if options.has("layout"):
		if not budget.consume_input_bytes(resolved_input_bytes, "layout.xlsx_structured_input"):
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.get_field(
					budget.get_report(),
					"error"
				),
				GFVariantData.get_option_string(options, "source")
			)
		return GFConfigStructuredLayout.new().decode(
			rows,
			options,
			merged_ranges
		)
	var trim_cells: bool = GFVariantData.get_option_bool(
		options,
		"trim_cells",
		true
	)
	var parsed_rows: Array[PackedStringArray] = []
	var row_numbers: PackedInt32Array = PackedInt32Array()
	var retained_input_bytes: int = 0
	for row_info: Dictionary in rows:
		var row_number: int = GFVariantData.get_option_int(row_info, "row_number")
		var cells: Dictionary = GFVariantData.get_option_dictionary(row_info, "cells")
		var row_width: int = 0
		for column_value: Variant in cells:
			row_width = maxi(
				row_width,
				GFVariantData.to_int(column_value) + 1
			)
		if not budget.consume_work(row_width, "layout.xlsx_row_expansion"):
			return _make_xlsx_parse_failure(
				GFDiagnosticMessage.get_field(
					budget.get_report(),
					"error"
				),
				GFVariantData.get_option_string(options, "source")
			)
		var parsed_row: PackedStringArray = _xlsx_cells_to_row(cells, trim_cells)
		for cell: String in parsed_row:
			var cell_input_bytes: int = _get_xlsx_text_input_bytes(cell, budget)
			if cell_input_bytes < 0:
				return _make_xlsx_parse_failure(
					GFDiagnosticMessage.get_field(
						budget.get_report(),
						"error"
					),
					GFVariantData.get_option_string(options, "source")
				)
			retained_input_bytes += cell_input_bytes
		parsed_rows.append(parsed_row)
		var _row_number_appended: bool = row_numbers.append(row_number)

	# 填洞只增加空串，覆盖与裁剪只移除字节；完整物理输入不得小于保留文本。
	if retained_input_bytes > resolved_input_bytes:
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.create("config_pipeline.validation.xlsx_cell_text_bytes", "XLSX retained cell text exceeds resolved input bytes."),
			GFVariantData.get_option_string(options, "source")
		)
	if not budget.consume_input_bytes(
		resolved_input_bytes - retained_input_bytes,
		"layout.xlsx_removed_cell_input"
	):
		return _make_xlsx_parse_failure(
			GFDiagnosticMessage.get_field(
				budget.get_report(),
				"error"
			),
			GFVariantData.get_option_string(options, "source")
		)
	var row_options: Dictionary = options.duplicate(true)
	row_options["row_numbers"] = row_numbers
	row_options["require_header"] = true
	row_options["reject_empty_header"] = true
	row_options["error_prefix"] = "XLSX"
	return GFConfigTableImporter.parse_projected_rows(
		parsed_rows,
		row_options,
		rows
	)


## 合并坐标只接受明确有限的 A1:B2 形式；不把整行整列或公式当作矩形。
## [br]
## @api private
func _parse_xlsx_merge_range(text: String) -> Dictionary:
	var parts: PackedStringArray = text.split(":", true)
	if parts.size() != 2:
		return {}
	var first: Vector2i = _parse_xlsx_coordinate(parts[0])
	var last: Vector2i = _parse_xlsx_coordinate(parts[1])
	if (
		first.x <= 0
		or last.x < first.x
		or first.y <= 0
		or last.y < first.y
	):
		return {}
	return {
		"first_row": first.x,
		"last_row": last.x,
		"first_column": first.y,
		"last_column": last.y,
	}


## 在算术前按 Excel 的物理行列上限检查字符，避免超长地址溢出后别名到已有单元格。
## [br]
## @api private
func _parse_xlsx_coordinate(text: String) -> Vector2i:
	if text.length() < 2 or text.length() > 10:
		return Vector2i.ZERO
	var column: int = 0
	var index: int = 0
	while index < text.length():
		var code: int = text.unicode_at(index)
		if code < 65 or code > 90:
			break
		column = column * 26 + code - 64
		if column > 16384:
			return Vector2i.ZERO
		index += 1
	if column <= 0 or index == text.length():
		return Vector2i.ZERO
	var row: int = _xlsx_row_number(text.substr(index))
	return Vector2i(row, column) if row > 0 else Vector2i.ZERO


## 行号与单元格坐标使用同一套 ASCII 十进制语法，越界或非法时返回零。
## [br]
## @api private
func _xlsx_row_number(text: String) -> int:
	if (
		text.is_empty()
		or text.length() > 7
		or text.begins_with("0")
	):
		return 0
	var row: int = 0
	for index: int in text.length():
		var digit: int = text.unicode_at(index) - 48
		if digit < 0 or digit > 9:
			return 0
		row = row * 10 + digit
	return row if row <= 1048576 else 0


## 按 Unicode 码点累计 UTF-8 字节，避免创建完整编码副本；每 1024 个字符消耗一个工作单位，失败返回负数。
## [br]
## @api private
func _get_xlsx_text_input_bytes(text: String, budget: GFConfigWorkBudget) -> int:
	var byte_count: int = 0
	for index: int in range(text.length()):
		if index % 1024 == 0 and not budget.consume_work(1, "layout.xlsx_cell_text_scan"):
			return -1
		var code: int = text.unicode_at(index)
		if code <= 0x7f:
			byte_count += 1
		elif code <= 0x7ff:
			byte_count += 2
		elif code <= 0xffff:
			byte_count += 3
		else:
			byte_count += 4
	return byte_count


## 将按零起始列索引存储的单元格字典展开为行；缺失列为空串，并可裁剪边缘空白。
## [br]
## @api private
## [br]
func _xlsx_cells_to_row(cells: Dictionary, trim_cells: bool) -> PackedStringArray:
	var max_column_index: int = -1
	for key: Variant in cells.keys():
		if key is int:
			var column_index: int = key
			max_column_index = maxi(max_column_index, column_index)

	var result: PackedStringArray = PackedStringArray()
	for column_index: int in range(max_column_index + 1):
		var text: String = GFVariantData.to_text(
			GFVariantData.get_option_value(
				cells,
				column_index,
				""
			)
		)
		var _cell_appended: bool = result.append(text.strip_edges() if trim_cells else text)
	return result


## 类型声明与值解码失败均保留工作表内的原始单元格坐标。
## [br]
## @api private
func _xlsx_cell_failure(
	diagnostic: Variant,
	options: Dictionary,
	cell: String,
	row: int,
	column: int
) -> Dictionary:
	var failure: Dictionary = _make_xlsx_parse_failure(
		diagnostic,
		GFVariantData.get_option_string(options, "source"),
		row,
		column
	)
	failure["context"] = { "cell": cell }
	return failure


## 严格导入在物理坐标仍可用时拒绝错误结构或不可读取的公式缓存。
## [br]
## @api private
func _invalid_xlsx_cell(
	options: Dictionary,
	cell: String,
	row: int
) -> Dictionary:
	return _xlsx_cell_failure(
		GFDiagnosticMessage.create(
			"config_pipeline.validation.xlsx_cell_content",
			"XLSX %s!%s has an invalid cell structure or a missing formula result.",
			[GFVariantData.get_option_string(options, "sheet_name"), cell]
		),
		options,
		cell,
		row,
		_xlsx_column_index_from_cell_ref(cell) + 1
	)


## 按日历检查日期部分。纯时间允许小数秒，不把数值序列号猜成日期。
## [br]
## @api private
func _valid_xlsx_date(text: String) -> bool:
	if _date_pattern == null:
		var date: String = r"([0-9]{4})-([0-9]{2})-([0-9]{2})"
		var clock: String = r"(?:[01][0-9]|2[0-3]):[0-5][0-9](?::[0-5][0-9](?:\.[0-9]++)?)?"
		var zone: String = r"(?:Z|[+-](?:(?:0[0-9]|1[0-3]):[0-5][0-9]|14:00))?"
		_date_pattern = RegEx.create_from_string(r"\A(?:" + date + "(?:T" + clock + ")?|" + clock + ")" + zone + r"\z")
	var parts: RegExMatch = _date_pattern.search(text)
	if parts == null:
		return false
	if parts.get_string(1).is_empty():
		return true
	var year: int = parts.get_string(1).to_int()
	var month: int = parts.get_string(2).to_int()
	var day: int = parts.get_string(3).to_int()
	if (
		year == 0
		or month < 1
		or month > 12
		or day < 1
	):
		return false
	var days: int = 30 if month in [
		4,
		6,
		9,
		11,
	] else 31
	if month == 2:
		var leap: bool = (
			year % 4 == 0
			and (
				year % 100 != 0
				or year % 400 == 0
			)
		)
		days = 29 if leap else 28
	return day <= days


## 类型缺省等同于数字。只在原生值仍可定位到工作表和单元格时校验。
## [br]
## @api private
func _valid_xlsx_cache(cell_type: String, text: String) -> bool:
	if text.is_empty():
		return true
	match cell_type:
		"", "n":
			if _number_pattern.search(text) == null:
				return false
			# Godot 4.7 在指数绝对值超过 511 时先发出警告再截断。拒绝截断后的缓存值。
			var marker: int = text.findn("e")
			if marker >= 0:
				var magnitude: String = text.substr(marker + 1).trim_prefix("+").trim_prefix("-").lstrip("0")
				if magnitude.length() > 3 or magnitude.to_int() > 511:
					return false
			return is_finite(text.to_float())
		"d":
			return _valid_xlsx_date(text)
	return true


## 解析 XLSX 单元格文本。验证共享字符串索引，严格模式同时检查原生布尔值。空值留给 Schema。
## [br]
## @api private
## [br]
func _resolve_xlsx_cell_value(
	raw_value: String,
	cell_type: String,
	shared_strings: PackedStringArray,
	cell_ref: String,
	options: Dictionary
) -> Dictionary:
	var text: String = raw_value.strip_edges()
	var strict: bool = GFVariantData.get_option_bool(options, "strict")
	if strict and not _valid_xlsx_cache(cell_type, text):
		var failure: Dictionary = { "success": false, "value": "" }
		GFDiagnosticMessage.set_field(
			failure,
			"error",
			GFDiagnosticMessage.create(
				"config_pipeline.validation.xlsx_native_value",
				"XLSX %s!%s has an invalid cached value for native type '%s'.",
				[
					GFVariantData.get_option_string(options, "sheet_name"),
					cell_ref,
					"n" if cell_type.is_empty() else cell_type,
				]
			)
		)
		return failure
	if cell_type == "s":
		if not text.is_valid_int():
			var failure: Dictionary = { "success": false, "value": "", }
			GFDiagnosticMessage.set_field(
				failure,
				"error",
				GFDiagnosticMessage.create(
					"config_pipeline.validation.xlsx_string_index",
					"XLSX shared string index is invalid: %s.",
					[text]
				)
			)
			return failure
		var shared_index: int = text.to_int()
		if shared_index < 0 or shared_index >= shared_strings.size():
			var failure: Dictionary = { "success": false, "value": "", }
			GFDiagnosticMessage.set_field(
				failure,
				"error",
				GFDiagnosticMessage.create(
					"config_pipeline.validation.xlsx_string_range",
					"XLSX shared string index is out of range: %d.",
					[shared_index]
				)
			)
			return failure
		return {
			"success": true,
			"value": shared_strings[shared_index],
			"error": "",
		}
	if cell_type == "b":
		if text.is_empty():
			return {
				"success": true,
				"value": "",
				"error": "",
			}
		if raw_value == "0" or raw_value == "1":
			return {
				"success": true,
				"value": "true" if raw_value == "1" else "false",
				"error": "",
			}
		# 宽松读取保留原文，交由字段声明决定能否转换。
		if strict:
			var failure: Dictionary = { "success": false, "value": "" }
			GFDiagnosticMessage.set_field(
				failure,
				"error",
				GFDiagnosticMessage.create(
					"config_pipeline.validation.xlsx_boolean",
					"XLSX %s!%s requires 0 or 1 for a native boolean.",
					[GFVariantData.get_option_string(options, "sheet_name"), cell_ref]
				)
			)
			return failure
	return {
		"success": true,
		"value": raw_value,
		"error": "",
	}


## 从单元格引用开头的字母列名计算零起始列索引；没有字母时返回 -1。
## [br]
## @api private
## [br]
func _xlsx_column_index_from_cell_ref(cell_ref: String) -> int:
	var result: int = 0
	var has_letters: bool = false
	for index: int in range(cell_ref.length()):
		var character: String = cell_ref.substr(index, 1).to_upper()
		var code: int = character.unicode_at(0)
		if code < 65 or code > 90:
			break
		result = result * 26 + code - 64
		has_letters = true
	return result - 1 if has_letters else -1


## 解析正整数文本；有效整数至少返回 1，无效文本返回调用方给定的回退值。
## [br]
## @api private
## [br]
func _parse_positive_int(text: String, fallback_value: int) -> int:
	if text.is_valid_int():
		return maxi(
			text.to_int(),
			1
		)
	return fallback_value


## 从有界 ZIP 会话读取指定条目，并以统一字典返回存在状态、字节或错误文本。
## [br]
## @api private
## [br]
func _zip_read_bytes(
	archive_session: Dictionary,
	files: PackedStringArray,
	path: String,
	max_bytes: int
) -> Dictionary:
	if not _zip_has_file(files, path):
		return {
			"success": true,
			"exists": false,
			"bytes": PackedByteArray(),
			"error": "",
		}
	var read_result: Dictionary = _archive_reader.call(
		&"read_entry",
		archive_session,
		path,
		max_bytes
	)
	if not GFVariantData.get_option_bool(read_result, "ok"):
		var failure: Dictionary = {
			"success": false,
			"exists": true,
			"bytes": PackedByteArray(),
		}
		GFDiagnosticMessage.set_field(
			failure,
			"error",
			GFDiagnosticMessage.create(
				"config_pipeline.validation.xlsx_entry_read",
				"XLSX entry read failed: %s (%s)",
				[path, GFDiagnosticMessage.get_field(read_result, "error"),]
			)
		)
		return failure
	return {
		"success": true,
		"exists": true,
		"bytes": _get_packed_byte_array_value(GFVariantData.get_option_value(read_result, "bytes")),
		"error": "",
	}


## 检查非空归档路径是否列在 ZIP 文件清单中。
## [br]
## @api private
## [br]
func _zip_has_file(files: PackedStringArray, path: String) -> bool:
	if path.is_empty():
		return false
	return files.has(path)


## 将归档会话关闭操作转交给有界 ZIP 支持脚本。
## [br]
## @api private
## [br]
func _close_zip_session(archive_session: Dictionary) -> Error:
	return _archive_reader.call(&"close_archive", archive_session)


## 先验证目标具有部件路径的结构，再根据包根或来源目录解析点段。
## [br]
## @api private
func _normalize_xlsx_relationship_target(base_path: String, target: String) -> String:
	# 在折叠点段前区分部件、目录和网络路径，绝不把目录或空段映射为现有文件。
	if (
		target.strip_edges().is_empty()
		or target.contains("//")
		or target.contains("\\")
		or target.contains(":")
		or target.contains("#")
		or target.contains("?")
		or target.get_file() in [
			"",
			".",
			"..",
		]
	):
		return ""
	var stack: PackedStringArray = PackedStringArray()
	if not target.begins_with("/") and not base_path.is_empty():
		stack = base_path.get_base_dir().split("/", false)
	var parts: PackedStringArray = target.trim_prefix("/").split("/")
	for part: String in parts:
		if part == ".":
			continue
		if part == "..":
			if stack.is_empty():
				return ""
			stack.remove_at(stack.size() - 1)
			continue
		var _part_appended: bool = stack.append(part)
	return "/".join(stack)


## 按名称读取 XML 当前元素的属性；未找到时返回空串。
## [br]
## @api private
## [br]
func _get_xml_attribute(parser: _XlsxDocument, attribute_name: String) -> String:
	for attribute_index: int in range(parser.get_attribute_count()):
		if parser.get_attribute_name(attribute_index) == attribute_name:
			return parser.attribute_value(attribute_index)
	return ""


## 结构预检已按作用域核对元素及关系属性，内容解析只取局部名。
## [br]
## @api private
func _xlsx_local_name(qualified: String) -> String:
	return qualified.get_slice(
		":",
		qualified.get_slice_count(":") - 1
	)


## 关系属性不继承默认命名空间。预检保证只有一种合法拼写。
## [br]
## @api private
func _xlsx_relation_id(parser: _XlsxDocument) -> String:
	for index: int in range(parser.get_attribute_count()):
		var key: String = parser.get_attribute_name(index)
		if not key.begins_with("xmlns:") and _xlsx_local_name(key) == "id":
			return parser.attribute_value(index)
	return ""


## 关系标识和命名空间前缀都使用不含冒号的 XML 名称。
## [br]
## @api private
func _valid_xlsx_ncname(value: String) -> bool:
	if _ncname_pattern == null:
		_ncname_pattern = RegEx.create_from_string(r"\A" + _XML_NCNAME + r"\z")
	return _ncname_pattern.search(value) != null


## 仅保存本层发生的绑定变动，空元素也必须在本次读取后恢复父级作用域。
## [br]
## @api private
func _xlsx_bind_namespaces(
	parser: _XlsxDocument,
	bindings: Dictionary,
	previous: Dictionary
) -> bool:
	for index: int in range(parser.get_attribute_count()):
		var key: String = parser.get_attribute_name(index)
		if key != "xmlns" and not key.begins_with("xmlns:"):
			continue
		var prefix: String = "" if key == "xmlns" else key.substr(6)
		var uri: String = parser.attribute_value(index)
		if (
			previous.has(prefix)
			or (
				key != "xmlns"
				and not _valid_xlsx_ncname(prefix)
			)
			or prefix == "xmlns"
			or uri == "http://www.w3.org/2000/xmlns/"
		):
			return false
		var missing: bool = prefix.is_empty() or uri.is_empty()
		if key != "xmlns" and missing:
			return false
		if (prefix == "xml") != (uri == "http://www.w3.org/XML/1998/namespace"):
			return false
		previous[prefix] = bindings.get(prefix)
		bindings[prefix] = uri
	return true


## 离开元素时撤回本层新增的前缀并还原被遮蔽的映射。
## [br]
## @api private
func _xlsx_restore_namespaces(bindings: Dictionary, previous: Dictionary) -> void:
	for prefix: String in previous:
		if previous[prefix] == null:
			var _removed: bool = bindings.erase(prefix)
		else:
			bindings[prefix] = previous[prefix]


## 核验限定名。关系属性必须显式绑定到 Office 关系命名空间。
## [br]
## @api private
func _xlsx_names_valid(
	parser: _XlsxDocument,
	bindings: Dictionary,
	document_uri: String,
	is_root: bool,
	extension: bool
) -> bool:
	var qualified: String = parser.get_node_name()
	var parts: PackedStringArray = qualified.split(":")
	if parts.size() > 2 or parts.has(""):
		return false
	var prefix: String = parts[0] if parts.size() == 2 else ""
	if not bindings.has(prefix):
		return false
	var local: String = parts[-1]
	var core: bool = local in [
		"extLst",
		"sheets",
		"sheet",
		"Relationship",
		"Override",
		"Default",
		"si",
		"r",
		"rPh",
		"t",
		"sheetData",
		"row",
		"c",
		"is",
		"v",
		"mergeCells",
		"mergeCell",
	]
	var check_uri: bool = is_root or core
	if check_uri and not extension:
		if bindings[prefix] != document_uri:
			return false
	var has_id: bool = false
	var attributes: Dictionary[String, bool] = {}
	for index: int in range(parser.get_attribute_count()):
		var key: String = parser.get_attribute_name(index)
		if key == "xmlns" or key.begins_with("xmlns:"):
			continue
		var names: PackedStringArray = key.split(":")
		if names.size() > 2 or names.has(""):
			return false
		if names.size() == 2 and not bindings.has(names[0]):
			return false
		# 默认命名空间不作用于属性。不同前缀也可能指向同一个展开名。
		var uri: String = bindings[names[0]] if names.size() == 2 else ""
		var expanded: String = uri + "\n" + names[-1]
		if attributes.has(expanded):
			return false
		attributes[expanded] = true
		if extension:
			continue
		if local != "sheet" or names[-1] != "id":
			continue
		if has_id:
			return false
		has_id = true
		if names.size() == 1:
			return false
		elif bindings[names[0]] not in _OFFICE_RELATIONSHIPS:
			return false
	if local == "sheet" and not extension:
		return has_id
	return true


## 只跳过扩展内容。注音中的标签仍参与完整结构检查。
## [br]
## @api private
func _xlsx_ignored_depth(parser: _XlsxDocument, depth: int) -> int:
	if parser.get_node_type() == XMLParser.NODE_ELEMENT_END:
		return maxi(
			0,
			depth - 1
		)
	if parser.get_node_type() != XMLParser.NODE_ELEMENT or parser.is_empty():
		return depth
	if depth > 0:
		return depth + 1
	return int(_xlsx_local_name(parser.get_node_name()) == "extLst")


## 找到解析器报告的根结束标签或空元素的右边界。偏移量按 UTF-8 字节计算，可能包含前导空白。
## [br]
## @api private
func _xlsx_root_end(bytes: PackedByteArray, parser: _XlsxDocument) -> int:
	var offset: int = parser.get_node_offset()
	if parser.get_node_type() == XMLParser.NODE_ELEMENT_END:
		return bytes.find(62, offset) + 1
	# 空根的属性值可以包含 >，跳过成对的引号。
	while offset < bytes.size():
		var current: int = bytes[offset]
		if current == 34 or current == 39:
			offset = bytes.find(
				current,
				offset + 1
			)
			if offset == -1:
				return 0
		elif current == 62:
			return offset + 1 if offset > 0 and bytes[offset - 1] == 47 else 0
		offset += 1
	return 0


## 标签名和属性名使用同一套限定名语法。属性之间至少一个空白，值必须有成对的引号。
## [br]
## @api private
func _xlsx_tag_pattern(strict: bool) -> RegEx:
	if not strict:
		return RegEx.create_from_string(r"""\G<(?:[^'"<>]++|'[^']*+'|"[^"]*+")*+>""")
	var qualified_name: String = _XML_NCNAME + "(?::" + _XML_NCNAME + ")?"
	var space: String = r"[ \t\n]"
	var equals: String = space + "*+=" + space + "*+"
	var quoted: String = r"""(?:"[^"<]*+"|'[^'<]*+')"""
	var attribute: String = space + "++" + qualified_name + equals + quoted
	var opening: String = qualified_name + "(?:" + attribute + ")*+" + space + "*+/?"
	var closing: String = "/" + qualified_name + space + "*+"
	return RegEx.create_from_string(r"\G<(?:" + opening + "|" + closing + ")>")


## 声明只允许出现在文档开头，按 XML 声明的顺序读取版本、编码和独立标志。
## [br]
## @api private
func _xlsx_declaration_pattern() -> RegEx:
	var space: String = r"[ \t\n]"
	var equals: String = space + "*+=" + space + "*+"
	var version: String = space + "++version" + equals + r"""(['"])1\.[0-9]++\1"""
	var encoding: String = space + "++encoding" + equals + r"""(['"])(?<encoding>[a-zA-Z][a-zA-Z0-9._-]*+)\2"""
	var standalone: String = space + "++standalone" + equals + r"""(['"])(?:yes|no)\4"""
	return RegEx.create_from_string(r"\A<\?xml" + version + "(?:" + encoding + ")?(?:" + standalone + ")?" + space + r"*+\?>")


## 数字字符引用的原始码点必须属于 XML 允许的字符范围。
## [br]
## @api private
func _xlsx_character_reference_end(
	xml: String,
	offset: int,
	pattern: RegEx
) -> int:
	var character_ref: RegExMatch = pattern.search(xml, offset)
	if character_ref == null:
		return -1
	var hex: String = character_ref.get_string(1)
	var code: int = character_ref.get_string(2).to_int() if hex.is_empty() else hex.hex_to_int()
	var lower_bmp: bool = code >= 0x20 and code <= 0xd7ff
	var upper_bmp: bool = code >= 0xe000 and code <= 0xfffd
	var supplementary: bool = code >= 0x10000 and code <= 0x10ffff
	if (
		code in [
			9,
			10,
			13,
		]
		or lower_bmp
		or upper_bmp
		or supplementary
	):
		return character_ref.get_end()
	return -1


## 首个连续双连字符必须属于结束标记，正文中也不能以单个连字符紧邻结束标记。
## [br]
## @api private
func _xlsx_comment_end(xml: String, offset: int) -> int:
	if xml.substr(offset, 4) != "<!--":
		return -1
	var end: int = xml.find(
		"--",
		offset + 4
	)
	if end < 0 or xml.substr(end, 3) != "-->":
		return -1
	return end + 3


## 报告 GF 当前不支持的 XML 编码及归档内路径。
## [br]
## @api private
func _xlsx_unsupported_encoding(entry_path: String, encoding: String) -> Dictionary:
	return GFDiagnosticMessage.create(
		"config_pipeline.validation.xlsx_unsupported_encoding",
		"GF strict XLSX import does not yet support %s in %s. Only UTF-8 is supported.",
		[encoding.left(64), entry_path]
	)


## 结构校验与数据读取共用规范化后的字节。按完整词法单元前进，避免把引号、注释、
## CDATA 和处理指令里的内容再次当作标记。字符引用在此阶段仍是原文。
## [br]
## @api private
func _prepare_xlsx_xml(
	document: _XlsxDocument,
	bytes: PackedByteArray,
	entry_path: String,
	budget: GFConfigWorkBudget,
	strict: bool
) -> Variant:
	if strict:
		# OPC 也允许 UTF-16。GF 的严格读取器目前只解码 UTF-8。
		if bytes.size() >= 2 and bytes.decode_u16(0) in [0xfeff, 0xfffe]:
			return _xlsx_unsupported_encoding(entry_path, "UTF-16")
		if not GFUtf8.is_decodable_text(bytes):
			return GFDiagnosticMessage.create(
				"config_pipeline.validation.xlsx_invalid_utf8",
				"GF strict XLSX import requires valid UTF-8 XML without NUL bytes in %s.",
				[entry_path]
			)
	elif bytes.has(0):
		return PackedByteArray()
	var xml: String = bytes.get_string_from_utf8()
	var forbidden: RegEx = RegEx.create_from_string(r"[\x01-\x08\x0b\x0c\x0e-\x1f\x{fffe}\x{ffff}]")
	if forbidden.search(xml) != null:
		return PackedByteArray()
	var normalize_lines: bool = strict and xml.contains("\r")
	if normalize_lines:
		xml = xml.replace("\r\n", "\n").replace("\r", "\n")
	var entity: String = r"&(?!(?:amp|lt|gt|apos|quot);)"
	var marker: RegEx = RegEx.create_from_string(r"<!--|<!\[CDATA\[|<\?|<|\]\]>|" + entity)
	var entity_pattern: RegEx = RegEx.create_from_string(entity)
	var character_ref: RegEx = RegEx.create_from_string(r"\G&#(?:x0*+([1-9a-fA-F][0-9a-fA-F]{0,5})|0*+([1-9][0-9]{0,6}));")
	var instruction: RegEx = RegEx.create_from_string(r"\G<\?(?!(?i:xml)(?=[ \t\r\n?]))" + _XML_NCNAME + r"(?=[ \t\r\n]|\?>)")
	var tag: RegEx = _xlsx_tag_pattern(strict)
	var pieces: PackedStringArray = PackedStringArray()
	var body: PackedStringArray = PackedStringArray()
	var text_start: int = 0
	# 在同一份已解码的文档上判断根外间隔。仅识别完整标签的边界，
	# 名称、嵌套和命名空间仍由结构读取器核对。
	var outside_text: RegEx = RegEx.create_from_string(r"[^ \t\r\n]")
	var depth: int = 0
	var root_closed: bool = false
	var start: int = 0
	var position: int = 0
	while position < xml.length():
		var token: RegExMatch = marker.search(xml, position)
		var offset: int = token.get_start() if token != null else xml.length()
		var opening: String = token.get_string() if token != null else ""
		if strict and depth == 0:
			var invalid_text: bool = offset > position and outside_text.search(
				xml,
				position,
				offset
			) != null
			var second_root: bool = root_closed and opening == "<"
			if (
				invalid_text
				or second_root
				or opening in ["&", "<![CDATA["]
			):
				return GFDiagnosticMessage.create(
					"config_pipeline.validation.xlsx_xml_text",
					"XLSX %s parse failed: text outside root element.",
					[entry_path]
				)
			if root_closed:
				var work: int = int(offset > position) + int(opening == "<!--")
				if work > 0 and not budget.consume_work(work, "layout.xlsx_xml_structure"):
					return PackedByteArray()
		if token == null:
			break
		if opening == "]]>":
			return PackedByteArray()
		if opening == "&":
			position = _xlsx_character_reference_end(
				xml,
				offset,
				character_ref
			)
			if position < 0:
				return PackedByteArray()
			continue
		# 字符引用已经通过校验。只对普通字符数据解码一次，保留 CDATA 中的字面内容。
		if offset > text_start:
			var _text: bool = body.append(
				xml.substr(
					text_start,
					offset - text_start
				).xml_unescape()
			)
		if opening == "<":
			var element: RegExMatch = tag.search(xml, offset)
			if element == null:
				return PackedByteArray()
			position = element.get_end()
			var ref: RegExMatch = entity_pattern.search(
				xml,
				offset,
				position
			)
			while ref != null:
				var next: int = _xlsx_character_reference_end(
					xml,
					ref.get_start(),
					character_ref
				)
				if next < 0:
					return PackedByteArray()
				ref = entity_pattern.search(
					xml,
					next,
					position
				)
			# 先取得本标签的工作额度，再分配原文值。结构读取只需另计非标签事件。
			if not budget.consume_work(1, "layout.xlsx_xml_structure"):
				return PackedByteArray()
			if strict:
				if xml[offset + 1] == "/":
					depth -= 1
				elif xml[position - 2] != "/":
					depth += 1
				root_closed = depth == 0
			document.add_tag(
				element.get_string(),
				"".join(body)
			)
			body.clear()
			text_start = position
			continue
		if opening == "<!--":
			position = _xlsx_comment_end(xml, offset)
			text_start = position
			if position < 0:
				return PackedByteArray()
			continue
		var closing: String = "]]>" if opening == "<![CDATA[" else "?>"
		var end: int = xml.find(
			closing,
			token.get_end()
		)
		if end == -1:
			return PackedByteArray()
		position = end + closing.length()
		text_start = position
		if opening == "<![CDATA[":
			var _literal: bool = body.append(
				xml.substr(
					token.get_end(),
					end - token.get_end()
				)
			)
			continue
		if (
			offset == 0
			and xml.begins_with("<?xml")
			and " \t\r\n".contains(xml.substr(5, 1))
		):
			if strict:
				var declaration: RegExMatch = _xlsx_declaration_pattern().search(xml)
				if declaration == null:
					return PackedByteArray()
				var encoding: String = declaration.get_string("encoding")
				if not encoding.is_empty() and encoding.to_upper() != "UTF-8":
					return _xlsx_unsupported_encoding(entry_path, encoding)
			continue
		if instruction.search(xml, offset) == null or not budget.consume_work(1, "layout.xlsx_xml_structure"):
			return PackedByteArray()
		var _kept: bool = pieces.append(
			xml.substr(
				start,
				offset - start
			)
		)
		start = position
	if pieces.is_empty():
		return xml.to_utf8_buffer() if normalize_lines else bytes
	var _last: bool = pieces.append(xml.substr(start))
	return "".join(pieces).to_utf8_buffer()


## 宽松模式沿用处理指令移除后的尾部检查。严格模式已在完整文档中核对根前和根后。
## [br]
## @api private
func _xlsx_valid_epilog(tail: String, budget: GFConfigWorkBudget) -> bool:
	var whitespace: RegEx = RegEx.create_from_string(r"\G[ \t\r\n]++")
	var position: int = 0
	while position < tail.length():
		if not budget.consume_work(1, "layout.xlsx_xml_structure"):
			return false
		var token: RegExMatch = whitespace.search(tail, position)
		position = token.get_end() if token != null else _xlsx_comment_end(tail, position)
		if position < 0:
			return false
	return true


## 核对根的展开名、原始标签配对以及根外内容。只把已验证到根结束处的字节交给第二遍语义读取。
## [br]
## @api private
func _open_xlsx_xml(
	document: _XlsxDocument,
	bytes: PackedByteArray,
	expected_root: String,
	entry_path: String,
	budget: GFConfigWorkBudget,
	strict: bool
) -> Variant:
	if not budget.admit_value(bytes, "layout.xlsx_xml"):
		return GFDiagnosticMessage.get_field(
			budget.get_report(),
			"error"
		)
	var prepared: Variant = _prepare_xlsx_xml(
		document,
		bytes,
		entry_path,
		budget,
		strict
	)
	if not prepared is PackedByteArray:
		return prepared
	bytes = prepared
	if not budget.is_ok():
		return GFDiagnosticMessage.get_field(
			budget.get_report(),
			"error"
		)
	if bytes.is_empty():
		return GFDiagnosticMessage.create(
			"config_pipeline.validation.xlsx_xml_incomplete",
			"XLSX %s parse failed: incomplete XML document.",
			[entry_path]
		)
	var parser: _XlsxDocument = document
	var open_error: Error = parser.open_buffer(bytes)
	if open_error != OK:
		return GFDiagnosticMessage.create(
			"config_pipeline.validation.xlsx_parse_part_failed",
			"XLSX %s parse failed: %s.",
			[entry_path, error_string(open_error),]
		)
	var element_stack: PackedStringArray = PackedStringArray()
	var document_uri: String = ""
	var bindings: Dictionary = { "": "", "xml": "http://www.w3.org/XML/1998/namespace" }
	var scopes: Array[Dictionary] = []
	var root_closed: bool = false
	var extension_depth: int = 0
	var read_error: Error = OK
	while not root_closed:
		read_error = parser.read_event()
		if read_error != OK:
			break
		if (parser.get_node_type() not in [XMLParser.NODE_ELEMENT, XMLParser.NODE_ELEMENT_END] and not budget.consume_work(1, "layout.xlsx_xml_structure")):
			return GFDiagnosticMessage.get_field(
				budget.get_report(),
				"error"
			)
		var in_extension: bool = extension_depth > 0
		extension_depth = _xlsx_ignored_depth(parser, extension_depth)
		var node_type: XMLParser.NodeType = parser.get_node_type()
		if node_type == XMLParser.NODE_ELEMENT:
			var node_name: String = parser.get_node_name()
			var previous: Dictionary = {}
			var valid: bool = _xlsx_bind_namespaces(
				parser,
				bindings,
				previous
			)
			if element_stack.is_empty():
				if not parser.character_data().strip_edges().is_empty():
					return GFDiagnosticMessage.create(
						"config_pipeline.validation.xlsx_xml_text",
						"XLSX %s parse failed: text outside root element.",
						[entry_path]
					)
				var prefix: String = node_name.get_slice(":", 0) if node_name.contains(":") else ""
				document_uri = GFVariantData.get_option_string(bindings, prefix)
				if expected_root == "Types":
					valid = valid and document_uri in ["http://schemas.openxmlformats.org/package/2006/content-types", "http://purl.oclc.org/ooxml/package/content-types",]
				elif expected_root == "Relationships":
					valid = valid and document_uri in ["http://schemas.openxmlformats.org/package/2006/relationships", "http://purl.oclc.org/ooxml/package/relationships",]
				else:
					valid = valid and document_uri in ["http://schemas.openxmlformats.org/spreadsheetml/2006/main", "http://purl.oclc.org/ooxml/spreadsheetml/main",]
				if _xlsx_local_name(node_name) != expected_root:
					return GFDiagnosticMessage.create(
						"config_pipeline.validation.xlsx_xml_root_name",
						"XLSX %s parse failed: expected root %s, got %s.",
						[
							entry_path,
							expected_root,
							node_name,
						]
					)
			if not in_extension:
				var local: String = _xlsx_local_name(node_name)
				if strict and expected_root in ["worksheet", "sst"]:
					var parent: String = "" if element_stack.is_empty() else _xlsx_local_name(element_stack[-1])
					if local == "rPh":
						valid = valid and parent == ("si" if expected_root == "sst" else "is")
					if parent == "rPh":
						valid = valid and local == "t"
					if (
						parent == "t"
						and element_stack.size() >= 2
						and _xlsx_local_name(element_stack[-2]) == "rPh"
					):
						valid = false
				if expected_root == "workbook" and local == "sheet":
					valid = (
						valid
						and element_stack.size() == 2
						and _xlsx_local_name(element_stack[-1]) == "sheets"
					)
				if expected_root == "Types" and local in ["Default", "Override"]:
					valid = valid and element_stack.size() == 1
				if expected_root == "Relationships" and local == "Relationship":
					valid = valid and element_stack.size() == 1
			if not valid or not _xlsx_names_valid(
				parser,
				bindings,
				document_uri,
				element_stack.is_empty(),
				in_extension
			):
				return GFDiagnosticMessage.create(
					"config_pipeline.validation.xlsx_xml_namespace",
					"XLSX %s parse failed: invalid namespace, attribute or element placement on %s.",
					[entry_path, node_name]
				)
			if not budget.check_depth(
				element_stack.size(),
				"layout.xlsx_xml_depth"
			):
				return GFDiagnosticMessage.get_field(
					budget.get_report(),
					"error"
				)
			if not parser.is_empty():
				var _element_appended: bool = element_stack.append(node_name)
				scopes.append(previous)
			else:
				_xlsx_restore_namespaces(bindings, previous)
				if element_stack.is_empty():
					root_closed = true
		elif node_type == XMLParser.NODE_ELEMENT_END:
			var end_name: String = parser.get_node_name().rstrip(" \t\r\n")
			if (element_stack.is_empty() or element_stack[element_stack.size() - 1] != end_name):
				return GFDiagnosticMessage.create(
					"config_pipeline.validation.xlsx_xml_end_tag",
					"XLSX %s parse failed: mismatched closing element %s.",
					[entry_path, end_name,]
				)
			element_stack.remove_at(element_stack.size() - 1)
			var closed_scope: Dictionary = scopes.pop_back()
			_xlsx_restore_namespaces(bindings, closed_scope)
			if element_stack.is_empty():
				root_closed = true
		elif node_type == XMLParser.NODE_CDATA:
			if element_stack.is_empty():
				return GFDiagnosticMessage.create(
					"config_pipeline.validation.xlsx_xml_text",
					"XLSX %s parse failed: text outside root element.",
					[entry_path]
				)
	if not root_closed:
		return GFDiagnosticMessage.create(
			"config_pipeline.validation.xlsx_xml_incomplete",
			"XLSX %s parse failed: incomplete XML document.",
			[entry_path]
		)
	var end: int = _xlsx_root_end(bytes, parser)
	var valid_end: bool = end > 0
	if (
		not strict
		and valid_end
		and end < bytes.size()
	):
		valid_end = _xlsx_valid_epilog(
			bytes.slice(end).get_string_from_utf8(),
			budget
		)
	if not valid_end:
		if not budget.is_ok():
			return GFDiagnosticMessage.get_field(
				budget.get_report(),
				"error"
			)
		return GFDiagnosticMessage.create(
			"config_pipeline.validation.xlsx_xml_trailing",
			"XLSX %s parse failed: trailing or truncated XML content.",
			[entry_path]
		)
	open_error = document.reopen(bytes if end == bytes.size() else bytes.slice(0, end))
	if open_error != OK:
		return GFDiagnosticMessage.create(
			"config_pipeline.validation.xlsx_parse_part_failed",
			"XLSX %s parse failed: %s.",
			[entry_path, error_string(open_error)]
		)
	return ""


## 构造 XLSX 解析失败结果，并保留来源以及可选的行列位置。
## [br]
## @api private
## [br]
func _make_xlsx_parse_failure(
	message: Variant,
	source: String,
	line: int = 0,
	column: int = 0
) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"data": null,
		"row_locations": [],
		"error_line": line,
		"error_column": column,
		"source": source,
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 读取 XLSX 整数限制选项；缺少键时用默认值，存在时将值钳制到非负范围。
## [br]
## @api private
## [br]
func _get_xlsx_limit(
	options: Dictionary,
	key: String,
	default_value: int
) -> int:
	if not options.has(key):
		return default_value
	return maxi(
		GFVariantData.get_option_int(
			options,
			key,
			default_value
		),
		0
	)


## 仅当限制为正数且当前值大于限制时判定超限；零表示不在此处限制。
## [br]
## @api private
## [br]
func _is_xlsx_limit_exceeded(value: int, limit: int) -> bool:
	return limit > 0 and value > limit


## 先把来源身份变化映射为收据失效，再按固定预算错误优先级生成 XLSX 提示；其他预检错误取首项，缺失诊断时给出通用失败说明。
## [br]
## @api private
func _xlsx_archive_session_error(archive_session: Dictionary) -> Dictionary:
	var direct_codes: PackedStringArray = _get_packed_string_array_value(GFVariantData.get_option_value(archive_session, "issue_codes"))
	if direct_codes.has("archive_identity_mismatch"):
		return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_receipt_changed", "XLSX source changed after Reader produced its compilation receipt.")
	var inspection: Dictionary = GFVariantData.get_option_dictionary(archive_session, "inspection")
	var codes: PackedStringArray = _get_packed_string_array_value(GFVariantData.get_option_value(inspection, "issue_codes"))
	if codes.has("archive_size_limit"):
		return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_file_size", "XLSX file exceeds max_xlsx_file_bytes.")
	if codes.has("entry_count_limit"):
		return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_zip_entries", "XLSX archive exceeds max_xlsx_entry_count.")
	if codes.has("entry_size_limit"):
		return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_zip_entry_size", "XLSX archive entry exceeds max_xlsx_entry_bytes.")
	if codes.has("total_size_limit"):
		return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_zip_total_bytes", "XLSX archive exceeds max_xlsx_total_uncompressed_bytes.")
	if codes.has("compression_ratio_limit"):
		return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_zip_ratio", "XLSX archive exceeds max_xlsx_compression_ratio.")
	if codes.has("path_length_limit"):
		return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_zip_path_length", "XLSX archive entry exceeds max_xlsx_path_length.")
	if codes.has("path_depth_limit"):
		return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_zip_path_depth", "XLSX archive entry exceeds max_xlsx_path_depth.")
	var issues: PackedStringArray = _get_packed_string_array_value(GFVariantData.get_option_value(inspection, "issues"))
	if not issues.is_empty():
		return GFDiagnosticMessage.create(
			"config_pipeline.validation.xlsx_zip_preflight_reason",
			"XLSX archive preflight failed: %s",
			[issues[0]]
		)
	return GFDiagnosticMessage.create("config_pipeline.validation.xlsx_zip_preflight", "XLSX archive preflight failed.")


## 仅在 Variant 是 PackedByteArray 时取回数组，否则返回空数组。
## [br]
## @api private
## [br]
func _get_packed_byte_array_value(value: Variant) -> PackedByteArray:
	if value is PackedByteArray:
		var array_value: PackedByteArray = value
		return array_value
	return PackedByteArray()


## 仅在 Variant 是 PackedStringArray 时取回数组，否则返回空数组。
## [br]
## @api private
## [br]
func _get_packed_string_array_value(value: Variant) -> PackedStringArray:
	if value is PackedStringArray:
		var array_value: PackedStringArray = value
		return array_value
	return PackedStringArray()


## 从 Variant 数组中筛出 Dictionary 项；非数组输入返回空结果。
## [br]
## @api private
## [br]
func _get_dictionary_array_value(value: Variant) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not value is Array:
		return result
	var array_value: Array = value
	for item_value: Variant in array_value:
		if item_value is Dictionary:
			var item: Dictionary = item_value
			result.append(item)
	return result


## 构造 Layout 阶段失败结果，并深复制可选上下文。
## [br]
## @api private
## [br]
func _make_layout_failure(
	error_kind: String,
	message: Variant,
	source_path: String = "",
	resolved_format: StringName = &"",
	error_code: int = ERR_INVALID_DATA,
	context: Dictionary = {}
) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"phase": "layout",
		"data": null,
		"header": PackedStringArray(),
		"row_locations": [],
		"source": source_path,
		"source_path": source_path,
		"format": resolved_format,
		"error_kind": error_kind,
		"error_code": error_code,
		"error_line": 0,
		"error_column": 0,
		"context": context.duplicate(true),
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 按需取得归档后端，CSV 闭包可独立安装。
## [br]
## @api private
func _get_archive_reader() -> Script:
	if _archive_reader == null and ResourceLoader.exists(_ARCHIVE_READER_PATH):
		_archive_reader = load(_ARCHIVE_READER_PATH) as Script
	return _archive_reader


# --- 内部类 ---

## 词法扫描保留原文值。XMLParser 只提供元素结构，预检与读取按同一标签顺序消费。
## [br]
## @api private
class _XlsxDocument extends XMLParser:


	# --- 公共变量 ---

	## 当前事件之前仍打开的直接父节点，结束标记前的短空白也归它。
	## [br]
	## @api framework_internal
	var owner: String = ""


	# --- 私有变量 ---

	## 每个标签先保存前一段字符数据，再按声明顺序保存全部属性值。
	## [br]
	## @api private
	var _values: PackedStringArray = PackedStringArray()

	## 每个标签对应的值区间右端，便于检查解析器的属性数。
	## [br]
	## @api private
	var _ends: PackedInt32Array = PackedInt32Array()

	## 下一个结构标签的序号，不随注释和文本事件个数变化。
	## [br]
	## @api private
	var _next_tag: int = 0

	## 当前标签之前的字符数据下标，非标签事件使用负数。
	## [br]
	## @api private
	var _current: int = -1

	## 已验证标签中的成对引号。属性值不能跨越右引号。
	## [br]
	## @api private
	var _quoted: RegEx = RegEx.create_from_string(r"""(?:"[^"]*+"|'[^']*+')""")

	## 工作表及共享字符串使用同一条元素路径，不把空节点压栈。
	## [br]
	## @api private
	var _path: PackedStringArray = PackedStringArray()

	## 识别富文本的 r/t 路径。
	## [br]
	## @api private
	var _container: String = ""

	## 每个字符串独立选择普通文本或一组富文本段。
	## [br]
	## @api private
	var _text_kind: String = ""

	## 富文本段必须有一个 t，可在之前声明格式。
	## [br]
	## @api private
	var _run_child: String = ""


	# --- 框架内部方法 ---

	## 在整份 XML 完成换行规范化后、解析引用前折叠属性中的字面空白。
	## [br]
	## @api framework_internal
	## [br]
	## @param raw: 已检查词法和字符引用的完整标签。
	## [br]
	## @param body: 自上一标签结束以来的完整正文。
	func add_tag(raw: String, body: String) -> void:
		var _body: bool = _values.append(body)
		for quoted: RegExMatch in _quoted.search_all(raw):
			var text: String = quoted.get_string()
			var value: String = text.substr(
				1,
				text.length() - 2
			)
			value = value.replace("\r\n", " ").replace("\r", " ").replace("\n", " ").replace("\t", " ")
			var _attribute: bool = _values.append(value.xml_unescape())
		var _end: bool = _ends.append(_values.size())


	## 用预检过的结构重新读取，复用词法扫描保留的原值。
	## [br]
	## @api framework_internal
	## [br]
	## @param bytes: 截至根元素结束的 XML 字节。
	## [br]
	## @return 引擎重新打开缓冲的结果。
	func reopen(bytes: PackedByteArray) -> Error:
		_next_tag = 0
		_current = -1
		return open_buffer(bytes)


	## 每次结构事件必须对应一次词法扫描，属性数量也要一致。
	## [br]
	## @api framework_internal
	## [br]
	## @return 结构读取状态或标签错位错误。
	func read_event() -> Error:
		_current = -1
		var status: Error = read()
		if status != OK:
			return status
		var kind: XMLParser.NodeType = get_node_type()
		if kind != XMLParser.NODE_ELEMENT and kind != XMLParser.NODE_ELEMENT_END:
			return OK
		if _next_tag >= _ends.size():
			return ERR_PARSE_ERROR
		_current = 0 if _next_tag == 0 else _ends[_next_tag - 1]
		var attributes: int = get_attribute_count() if kind == XMLParser.NODE_ELEMENT else 0
		if _current + 1 + attributes != _ends[_next_tag]:
			return ERR_PARSE_ERROR
		_next_tag += 1
		return OK


	## 根据引擎给出的属性顺序读取已规范化的原值。
	## [br]
	## @api framework_internal
	## [br]
	## @param index: 当前起始标签中的属性下标。
	## [br]
	## @return 仅解码一次的属性值。
	func attribute_value(index: int) -> String:
		return _values[_current + 1 + index]


	## 读取已完成结构预检的 XML，记录本事件的字符归属。
	## [br]
	## @api framework_internal
	## [br]
	## @return XML 读取状态。
	func read_content() -> Error:
		var status: Error = read_event()
		if status != OK:
			return status
		owner = _path[-1] if not _path.is_empty() else ""
		_container = _path[-2] if _path.size() >= 2 else ""
		if get_node_type() == XMLParser.NODE_ELEMENT and not is_empty():
			var qualified: String = get_node_name()
			var _added: bool = _path.append(
				qualified.get_slice(
					":",
					qualified.get_slice_count(":") - 1
				)
			)
		elif get_node_type() == XMLParser.NODE_ELEMENT_END:
			_path.remove_at(_path.size() - 1)
		return OK


	## 仅用于开始标签。空元素没有入栈，两种形式都核对从根到父级的完整路径。
	## [br]
	## @api framework_internal
	## [br]
	## @param expected: 从根开始的父级路径。
	## [br]
	## @return 整条路径是否精确匹配。
	func has_parents(expected: PackedStringArray) -> bool:
		if _path.size() != expected.size() + int(not is_empty()):
			return false
		for index: int in expected.size():
			if _path[index] != expected[index]:
				return false
		return true


	## 检查单元格直属的字符和内联正文，保留公式与缓存值各自的规则。
	## [br]
	## @api framework_internal
	## [br]
	## @param source: 当前单元格的取值标签。
	## [br]
	## @return 当前事件是否符合内容规则。
	func accepts_cell_event(source: String) -> bool:
		if owner == "f":
			return get_node_type() != XMLParser.NODE_ELEMENT
		if owner == "c":
			if not character_data().lstrip(" \t\r\n").is_empty():
				return false
			if get_node_type() == XMLParser.NODE_ELEMENT:
				var tag: String = get_node_name().get_slice(
					":",
					get_node_name().get_slice_count(":") - 1
				)
				return tag in [
					"f",
					"v",
					"is",
					"extLst",
				]
			return true
		return source != "is" or accepts_string_event("is")


	## is 与 si 使用相同的正文规则。先查上一段字符的归属，再接收当前标签。
	## [br]
	## @api framework_internal
	## [br]
	## @param root: 内联或共享字符串节点。
	## [br]
	## @return 字符和正文结构是否有效。
	func accepts_string_event(root: String) -> bool:
		var run: bool = owner == "r" and _container == root
		if owner != root and not run:
			return owner != "t" or get_node_type() != XMLParser.NODE_ELEMENT
		if not character_data().lstrip(" \t\r\n").is_empty():
			return false
		if get_node_type() == XMLParser.NODE_ELEMENT_END:
			if run:
				return _run_child == "t"
			_text_kind = ""
			return true
		if get_node_type() != XMLParser.NODE_ELEMENT:
			return true
		var tag: String = get_node_name().get_slice(
			":",
			get_node_name().get_slice_count(":") - 1
		)
		if run:
			if tag == "rPr" and not _run_child.is_empty():
				return false
			if tag != "t" and tag != "rPr":
				return false
			if _run_child == "t":
				return false
			_run_child = tag
			return true
		if tag in [
			"phoneticPr",
			"rPh",
			"extLst",
		]:
			return true
		if (
			tag == "r"
			and _text_kind != "t"
			and not is_empty()
		):
			_text_kind = tag
			_run_child = ""
			return true
		if tag == "t" and _text_kind.is_empty():
			_text_kind = tag
			return true
		return false


	## 只有直接文本和富文本片段可以提供字符串内容。
	## [br]
	## @api framework_internal
	## [br]
	## @param root: 内联或共享字符串节点。
	## [br]
	## @return 当前 t 元素是否位于正文路径。
	func text_belongs_to(root: String) -> bool:
		return (
			owner == root
			or (
				owner == "r"
				and _container == root
			)
		)


	## 正文在下一个标签到达时一次交付，保留短空白、字面字符和引用。
	## [br]
	## @api framework_internal
	## [br]
	## @return 当前标签之前的完整正文。其余事件返回空字符串。
	func character_data() -> String:
		return _values[_current] if _current >= 0 else ""
