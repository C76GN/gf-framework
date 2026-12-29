## GFConfigPipelineValidationStage: Config Pipeline 的内置语义校验阶段。
##
## 把 Layout 记录规范化，解析类型化表头，推导或复制 schema，执行类型转换与完整校验。
## 只有通过语义校验的数据才会形成 GFConfigPipelineTableIR。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 9.0.0
class_name GFConfigPipelineValidationStage
extends RefCounted


# --- 常量 ---

## 与导出计划共用参数合成规则。
## [br]
## @api private
const _FIELDS = preload("res://addons/gf/tools/config_pipeline/gf_config_compiler_fields.gd")

## Validation 阶段的稳定实现标识。
## [br]
## @api public
## [br]
## @since 9.0.0
const STAGE_ID: String = "gf.config.validation.builtin"

## Validation 阶段的实现版本；改变语义校验或 IR 生成语义时递增。
## [br]
## @api public
## [br]
## @since 9.0.0
const IMPLEMENTATION_VERSION: int = 8


# --- 私有变量 ---

## 当前调用是否要求内置校验器记录规则位置。该标记不参与项目编译选项。
## [br]
## @api private
var _report_rule_source: bool = false


# --- 公共方法 ---

## 把 Layout 结果编译为通过校验的版本化单表 IR。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param source: 单表来源声明。
## [br]
## @param layout_result: Layout 阶段结果。
## [br]
## @schema layout_result: Dictionary，符合 gf.config_pipeline.layout_result@3；自定义布局也必须在深复制前完整通过预算准入。
## [br]
## @param options: 校验选项。
## [br]
## @schema options: Dictionary，可包含 work_limits 或共享 work_budget（二者互斥），以及 parse_options；解析字段覆盖 source.parse_options 并传给 schema 校验上下文，但两处解析选项均不能另设预算。
## [br]
## @return: Validation 阶段结果。
## [br]
## @schema return: Dictionary，包含 success、phase、ir、report、source_path、format、error_kind 和 error；预算失败另含 budget_report 且 ir 为 null。
func compile_table(
	source: GFConfigPipelineTableSource,
	layout_result: Dictionary,
	options: Dictionary = {}
) -> Dictionary:
	if source == null:
		return _make_compile_failure(
			&"",
			"invalid_table_source",
			GFDiagnosticMessage.create("config_pipeline.the_table_source_declaration_is_empty", "表来源声明为空。")
		)
	var table_name: StringName = source.get_table_key()
	var resolved_format: StringName = source.get_resolved_format()
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	var parse_overrides: Dictionary = GFVariantData.as_dictionary(options.get("parse_options"))
	if (
		source.parse_options.has("work_limits")
		or source.parse_options.has("work_budget")
		or parse_overrides.has("work_limits")
		or parse_overrides.has("work_budget")
	):
		return _make_budget_failure(
			source,
			GFConfigWorkBudget.from_options({ "work_budget": null })
		)
	if not budget.admit_value(
		[
			layout_result,
			source.parse_options,
			source.schema_options,
			source.metadata,
			parse_overrides,
		],
		"validation.copy_inputs"
	):
		return _make_budget_failure(source, budget)
	if table_name == &"":
		return _make_compile_failure(
			&"",
			"empty_table_name",
			GFDiagnosticMessage.create("config_pipeline.could_not_determine_the_configuration_table_name", "无法确定配置表名。"),
			source.source_path,
			resolved_format
		)
	if not GFVariantData.get_option_bool(layout_result, "success"):
		var failure_context: Dictionary = GFVariantData.get_option_dictionary(layout_result, "context")
		failure_context["source"] = source.source_path
		failure_context["line"] = GFVariantData.get_option_int(layout_result, "error_line")
		failure_context["column"] = GFVariantData.get_option_int(layout_result, "error_column")
		failure_context["actual_value"] = resolved_format
		return _make_compile_failure(
			table_name,
			GFVariantData.get_option_string(
				layout_result,
				"error_kind",
				"parse_failed"
			),
			GFDiagnosticMessage.get_field(layout_result, "error"),
			source.source_path,
			resolved_format,
			failure_context
		)

	var working_layout: Dictionary = layout_result.duplicate(false)
	working_layout["row_locations"] = _duplicate_row_locations(
		GFVariantData.get_option_value(
			layout_result,
			"row_locations",
			[]
		)
	)
	var records_result: Dictionary = _normalize_records(GFVariantData.get_option_value(working_layout, "data"))
	if not GFVariantData.get_option_bool(records_result, "success"):
		return _make_compile_failure(
			table_name,
			"invalid_table_data",
			GFDiagnosticMessage.create("config_pipeline.configuration_table_data_must_be_array_or_dictionary", "配置表数据必须是 Array[Dictionary] 或 Dictionary[String, Dictionary]。"),
			source.source_path,
			resolved_format,
			{
				"source": source.source_path,
				"actual_value": GFVariantData.get_option_string(records_result, "actual_value"),
				"expected_value": "Array[Dictionary] or Dictionary[String, Dictionary]",
			}
		)

	var records: Array[Dictionary] = _get_result_records(records_result)
	var typed_header_result: Dictionary = _apply_typed_header_schema(
		source,
		table_name,
		records,
		working_layout
	)
	if not GFVariantData.get_option_bool(
		typed_header_result,
		"success",
		true
	):
		var typed_header_context: Dictionary = GFVariantData.get_option_dictionary(typed_header_result, "context")
		typed_header_context["source"] = source.source_path
		return _make_compile_failure(
			table_name,
			GFVariantData.get_option_string(
				typed_header_result,
				"kind",
				"invalid_typed_header"
			),
			GFDiagnosticMessage.get_field(typed_header_result, "error"),
			source.source_path,
			resolved_format,
			typed_header_context
		)

	records = _get_result_records(typed_header_result)
	var declared_schema: GFConfigTableSchema = _get_schema_from_result(typed_header_result)
	var schema_to_copy: GFConfigTableSchema = source.schema if source.schema != null else declared_schema
	if not _admit_schema_copy(schema_to_copy, budget):
		return _make_budget_failure(source, budget)
	var copy_options: Dictionary = { "work_budget": budget }
	var copier: GFConfigTypeCopier = GFConfigTypeCopier.new(copy_options)
	copy_options["__gf_config_type_copier"] = copier
	var schema: GFConfigTableSchema = _resolve_schema(
		source,
		table_name,
		records,
		declared_schema,
		copy_options
	)
	if schema_to_copy != null and schema == null:
		if not budget.is_ok():
			return _make_budget_failure(source, budget)
		return {
			"success": false,
			"phase": "validation",
			"ir": null,
			"report": copier.get_report(),
			"source_path": source.source_path,
			"format": resolved_format,
			"error_kind": "schema_copy_failed",
			"error": "无法复制配置类型声明。",
		}
	if schema != null and not _admit_schema_work(
		records,
		schema,
		budget
	):
		return _make_budget_failure(source, budget)
	var validation_options: Dictionary = _FIELDS.envelope(options)
	var _removed_limits: bool = validation_options.erase("work_limits")
	validation_options["work_budget"] = budget
	var report: Dictionary = _validate_table_source(
		source,
		table_name,
		records,
		schema,
		working_layout,
		validation_options
	)
	var normalized_data: Variant = report.get("data")
	var _removed_data: bool = report.erase("data")
	if not budget.is_ok():
		return _make_budget_failure(source, budget)
	if not GFVariantData.get_option_bool(report, "ok"):
		var message_report: Dictionary = {
			"success": false,
			"phase": "validation",
			"ir": null,
			"report": report,
			"source_path": source.source_path,
			"format": resolved_format,
			"error_kind": "validation_failed",
		}
		GFDiagnosticMessage.set_field(
			message_report,
			"error",
			GFDiagnosticMessage.create(
				"config_pipeline.configuration_table_semantic_validation_failed",
				"配置表语义校验失败：%s。",
				[String(table_name)]
			)
		)
		return message_report
	if (
		schema != null
		and schema.coerce_values
		and source.coerce_records
	):
		if not (normalized_data is Array):
			return _make_compile_failure(
				table_name,
				"missing_normalized_data",
				GFDiagnosticMessage.create("config_pipeline.validation_succeeded_without_normalized_records", "校验成功但缺少规范化记录。"),
				source.source_path,
				resolved_format
			)
		var normalized_records: Array = normalized_data
		records.assign(normalized_records)
	if not budget.admit_value(records, "validation.final_records"):
		return _make_budget_failure(source, budget)

	var source_map: Dictionary = _make_source_map(working_layout)
	var table_ir: GFConfigPipelineTableIR = GFConfigPipelineTableIR.create(
		table_name,
		source.source_path,
		resolved_format,
		records,
		schema,
		source_map,
		_make_table_metadata(source, resolved_format)
	)
	var contract: Dictionary = table_ir.validate_contract()
	if not GFVariantData.get_option_bool(contract, "success"):
		return _make_compile_failure(
			table_name,
			"invalid_table_ir",
			GFDiagnosticMessage.get_field(contract, "error"),
			source.source_path,
			resolved_format
		)
	return {
		"success": true,
		"phase": "validation",
		"ir": table_ir,
		"report": report,
		"source_path": source.source_path,
		"format": resolved_format,
		"error_kind": "",
		"error": "",
	}


## 返回阶段实现的稳定描述，用于流水线诊断和编译指纹。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return: 阶段描述。
## [br]
## @schema return: Dictionary，包含 stage_id、implementation_version、implementation_dependencies、input_contract 和 output_contract。
func get_stage_descriptor() -> Dictionary:
	return {
		"stage_id": STAGE_ID,
		"implementation_version": IMPLEMENTATION_VERSION,
		"input_contract": "gf.config_pipeline.layout_result@3",
		"output_contract": "%s@%d"
		% [GFConfigPipelineTableIR.FORMAT, GFConfigPipelineTableIR.FORMAT_VERSION],
		"implementation_dependencies": [
			"res://addons/gf/tools/config_pipeline/gf_config_pipeline_table_ir.gd",
			"res://addons/gf/tools/config_pipeline/gf_config_pipeline_table_source.gd",
			"res://addons/gf/standard/utilities/config/gf_config_table_schema.gd",
			"res://addons/gf/standard/utilities/config/gf_config_table_column.gd",
			"res://addons/gf/standard/utilities/config/gf_config_type_definition.gd",
			"res://addons/gf/standard/utilities/config/gf_config_type_compiler.gd",
			"res://addons/gf/standard/utilities/config/gf_config_type_copier.gd",
			"res://addons/gf/standard/utilities/config/gf_config_element_validation.gd",
			"res://addons/gf/standard/utilities/config/gf_config_table_index_definition.gd",
			"res://addons/gf/standard/utilities/config/gf_config_table_reference.gd",
			"res://addons/gf/standard/utilities/config/validation/gf_config_validation_rule.gd",
			"res://addons/gf/standard/utilities/config/validation/gf_config_set_validation_rule.gd",
			"res://addons/gf/standard/utilities/config/validation/gf_config_not_default_validation_rule.gd",
			"res://addons/gf/standard/utilities/config/validation/gf_config_localization_key_validation_rule.gd",
			"res://addons/gf/standard/utilities/config/validation/gf_config_resource_path_validation_rule.gd",
			"res://addons/gf/standard/utilities/config/validation/gf_config_regex_validation_rule.gd",
			"res://addons/gf/standard/utilities/config/gf_config_validation_report.gd",
			"res://addons/gf/standard/utilities/config/gf_config_work_budget.gd",
			"res://addons/gf/standard/common/gf_execution_budget.gd",
			"res://addons/gf/standard/foundation/variant/gf_variant_data.gd",
		],
	}


# --- 私有/辅助方法 ---

## 在 duplicate_schema 之前准入已知声明载荷；只读取固定协议字段，不反射未知 Resource 属性。
## [br]
## @api private
func _admit_schema_copy(schema: GFConfigTableSchema, budget: GFConfigWorkBudget) -> bool:
	if schema == null:
		return true
	if not budget.admit_value(
		[
			schema.table_name,
			schema.id_field,
			schema.metadata,
			schema.columns,
			schema.indexes,
			schema.references,
			schema.record_validation_rules,
			schema.table_validation_rules,
		],
		"validation.schema_clone"
	):
		return false
	for column: GFConfigTableColumn in schema.columns:
		if column == null:
			continue
		if not budget.admit_value(
			[
				column.field_name,
				column.default_value,
				column.metadata,
				column.validation_rules,
				column.element_validation_rules,
			],
			"validation.column_clone"
		):
			return false
		if not _admit_rule_copies(column.validation_rules, budget) or not _admit_rule_copies(column.element_validation_rules, budget):
			return false
	for index_definition: GFConfigTableIndexDefinition in schema.indexes:
		if index_definition != null and not budget.admit_value(
			[
				index_definition.index_id,
				index_definition.field_names,
				index_definition.metadata,
			],
			"validation.index_clone"
		):
			return false
	for reference_definition: GFConfigTableReference in schema.references:
		if reference_definition != null and not budget.admit_value(
			[
				reference_definition.reference_id,
				reference_definition.source_fields,
				reference_definition.target_table_name,
				reference_definition.target_fields,
				reference_definition.metadata,
			],
			"validation.reference_clone"
		):
			return false
	return _admit_rule_copies(schema.record_validation_rules, budget) and _admit_rule_copies(schema.table_validation_rules, budget)


## 规则复制前准入基类元数据及内置规则的已知容器字段；自定义规则实现仍属于受信任代码。
## [br]
## @api private
func _admit_rule_copies(rules: Array[GFConfigValidationRule], budget: GFConfigWorkBudget) -> bool:
	for rule: GFConfigValidationRule in rules:
		if not GFConfigTypeCopier.admit_rule_copy(rule, budget):
			return false
	return budget.is_ok()


## 逐条预留已声明列、规则和索引访问量；缺省值在校验或 coercion 复制前准入，不执行项目规则。
## [br]
## @api private
func _admit_schema_work(
	records: Array[Dictionary],
	schema: GFConfigTableSchema,
	budget: GFConfigWorkBudget
) -> bool:
	if not budget.consume_work(
		schema.columns.size() + schema.table_validation_rules.size() + schema.indexes.size(),
		"validation.schema_definitions"
	):
		return false
	for index_definition: GFConfigTableIndexDefinition in schema.indexes:
		if index_definition != null and not budget.admit_value(index_definition.field_names, "validation.index_fields"):
			return false
	for record: Dictionary in records:
		if not budget.consume_work(
			1 + schema.record_validation_rules.size(),
			"validation.schema_record"
		):
			return false
		for column: GFConfigTableColumn in schema.columns:
			if not budget.consume_work(1, "validation.schema_column"):
				return false
			if column == null:
				continue
			if not budget.consume_work(
				column.validation_rules.size() + column.element_validation_rules.size(),
				"validation.schema_rules"
			):
				return false
			if (
				schema.coerce_values
				and not record.has(column.get_field_key())
				and not budget.admit_value(column.default_value, "validation.schema_default")
			):
				return false
		for index_definition: GFConfigTableIndexDefinition in schema.indexes:
			if index_definition != null and not budget.consume_work(
				index_definition.field_names.size(),
				"validation.schema_index"
			):
				return false
	return budget.is_ok()


## 将预算首次失败投影为校验报告，不构造可消费 IR。
## [br]
## @api private
func _make_budget_failure(source: GFConfigPipelineTableSource, budget: GFConfigWorkBudget) -> Dictionary:
	var report: Dictionary = budget.get_report()
	var result: Dictionary = _make_compile_failure(
		source.get_table_key(),
		GFVariantData.get_option_string(report, "error_kind"),
		GFDiagnosticMessage.get_field(report, "error"),
		source.source_path,
		source.get_resolved_format(),
		{ "budget_report": report }
	)
	result["budget_report"] = report
	return result


## 数组输入保序，字典输入按排序后的键取行；逐行深复制字典，任一非字典行使整次规范化失败。
## [br]
## @api private
func _normalize_records(table_data: Variant) -> Dictionary:
	var records: Array[Dictionary] = []
	if table_data is Array:
		var rows: Array = GFVariantData.as_array(table_data)
		for row_value: Variant in rows:
			if not (row_value is Dictionary):
				return _make_records_failure(table_data)
			var row: Dictionary = row_value
			records.append(row.duplicate(true))
		return {
			"success": true,
			"records": records,
			"actual_value": "Array",
		}

	if table_data is Dictionary:
		var table: Dictionary = GFVariantData.as_dictionary(table_data)
		var keys: Array = table.keys()
		keys.sort()
		for key: Variant in keys:
			var row_value: Variant = table[key]
			if not (row_value is Dictionary):
				return _make_records_failure(table_data)
			var row: Dictionary = row_value
			records.append(row.duplicate(true))
		return {
			"success": true,
			"records": records,
			"actual_value": "Dictionary",
		}

	return _make_records_failure(table_data)


## 优先复制来源显式 schema，其次复制类型化表头 schema，最后按开关推断；只在候选表名为空时回填当前表名。
## [br]
## @api private
func _resolve_schema(
	source: GFConfigPipelineTableSource,
	table_name: StringName,
	records: Array[Dictionary],
	declared_schema: GFConfigTableSchema,
	copy_options: Dictionary
) -> GFConfigTableSchema:
	var source_schema: GFConfigTableSchema = source.schema
	var schema: GFConfigTableSchema = null
	if source_schema != null:
		schema = source_schema.duplicate_schema(copy_options)
	elif declared_schema != null:
		schema = declared_schema.duplicate_schema(copy_options)
	elif source.infer_schema:
		schema = GFConfigTableSchema.infer_from_records(
			table_name,
			records,
			source.schema_options
		)
	if schema != null and schema.table_name == &"":
		schema.table_name = table_name
	return schema


## 缺少 schema 时仅记录警告；否则合并来源和本次解析选项，补齐文件与行位置后分别校验定义及记录并汇总报告。
## [br]
## @api private
func _validate_table_source(
	source: GFConfigPipelineTableSource,
	table_name: StringName,
	records: Array[Dictionary],
	schema: GFConfigTableSchema,
	parse_result: Dictionary,
	options: Dictionary
) -> Dictionary:
	var report_builder: GFConfigValidationReport = GFConfigValidationReport.new()
	var report: Dictionary = report_builder.make_report(
		table_name,
		records.size()
	)
	if schema == null:
		report_builder.add_issue(
			report,
			"warning",
			"missing_schema",
			table_name,
			null,
			&"",
			GFDiagnosticMessage.create("config_pipeline.the_configuration_table_source_has_no_schema_structure", "配置表来源没有 schema，已跳过结构校验。"),
			{ "source": source.source_path }
		)
		report_builder.finalize_report(report)
		return report

	var validation_options: Dictionary = _FIELDS.parse_settings(source.parse_options, options)
	if _FIELDS.failed(validation_options):
		report_builder.add_issue(
			report,
			"error",
			"invalid_option_composition",
			table_name,
			null,
			&"",
			validation_options.error
		)
		report_builder.finalize_report(report)
		return report
	if _report_rule_source or GFVariantData.get_option_bool(options, "include_rule_source"):
		validation_options["include_rule_source"] = true
	if not source.source_path.is_empty():
		validation_options["source"] = source.source_path
	if parse_result.has("row_locations"):
		validation_options["row_locations"] = GFVariantData.get_option_value(parse_result, "row_locations")
	validation_options["work_budget"] = GFConfigWorkBudget.from_options(options)
	validation_options["__gf_table_booleans"] = &"strict" if GFVariantData.get_option_bool(options, "strict") else &"regular"
	for column: GFConfigTableColumn in schema.columns:
		if column != null and column.type_definition != null:
			validation_options["__gf_config_type_compiler"] = GFConfigTypeCompiler.new(validation_options)
			break
	report_builder.merge_report(
		report,
		schema.validate_definition(validation_options),
		false
	)
	if not GFVariantData.get_option_bool(report, "ok"):
		report_builder.finalize_report(report)
		return report
	# 结构化布局已跳过缺失单元格，记录中的空串来自显式输入。
	var validation_rows: Array[Dictionary] = records
	if (not validation_options.has("layout") and source.get_resolved_format() in [GFConfigPipelineTableSource.FORMAT_CSV, GFConfigPipelineTableSource.FORMAT_XLSX]):
		validation_rows = _rows_for_scalar_validation(
			records,
			schema,
			source.get_resolved_format() == GFConfigPipelineTableSource.FORMAT_XLSX and GFVariantData.get_option_bool(options, "strict")
		)
	validation_options["__gf_require_resource_source_file"] = true
	var table_report: Dictionary = schema.validate_table(validation_rows, validation_options)
	report_builder.merge_report(
		report,
		table_report,
		false
	)
	report_builder.finalize_report(report)
	report["data"] = table_report.get("data") if report["ok"] else null
	return report


## 只在校验视图中省略空布尔格和严格 XLSX 中可使用默认值的空数字格。按需浅复制改动的行，原记录由 coerce_records 决定是否替换。
## [br]
## @api private
func _rows_for_scalar_validation(
	records: Array[Dictionary],
	schema: GFConfigTableSchema,
	strict_xlsx: bool
) -> Array[Dictionary]:
	var result: Array[Dictionary] = records
	for column: GFConfigTableColumn in schema.columns:
		if column == null:
			continue
		var definition: GFConfigTypeDefinition = column.type_definition
		if definition != null and definition.kind != GFConfigTypeDefinition.Kind.SCALAR:
			continue
		var kind: int = definition.scalar_type if definition != null else column.value_type
		if kind != GFConfigTableColumn.ValueType.BOOL:
			if (
				not strict_xlsx
				or column.required
				or column.default_value == null
				or kind not in [GFConfigTableColumn.ValueType.INT, GFConfigTableColumn.ValueType.FLOAT]
			):
				continue
		var field: StringName = column.get_field_key()
		for index: int in records.size():
			var cell: Variant = records[index].get(field)
			if cell is String and GFVariantData.to_text(cell).strip_edges().is_empty():
				if is_same(result, records):
					result = records.duplicate()
				if is_same(
					result[index],
					records[index]
				):
					result[index] = records[index].duplicate()
				var _removed: bool = result[index].erase(field)
	return result


## 按开关解析类型化表头并重映射字段；类型行模式先移除其记录和位置，后续失败不会恢复已移除的来源位置，成功后才重映射字段位置。
## [br]
## @api private
func _apply_typed_header_schema(
	source: GFConfigPipelineTableSource,
	table_name: StringName,
	records: Array[Dictionary],
	parse_result: Dictionary
) -> Dictionary:
	if not GFVariantData.get_option_bool(
		source.schema_options,
		"typed_headers",
		false
	):
		return {
			"success": true,
			"records": records,
			"schema": null,
		}

	var source_records: Array[Dictionary] = records
	var raw_fields: Array[StringName] = []
	var header_names: Array[StringName] = _collect_header_field_names(GFVariantData.get_option_value(parse_result, "header"))
	var declaration_location: Dictionary = GFVariantData.get_option_dictionary(parse_result, "header_location")
	if GFVariantData.get_option_bool(
		source.schema_options,
		"typed_header_type_row",
		false
	):
		var type_row_result: Dictionary = _collect_typed_header_type_row_field_names(parse_result, records)
		if not GFVariantData.get_option_bool(
			type_row_result,
			"success",
			true
		):
			return _locate_header_failure(type_row_result, declaration_location)
		var locations: Array = GFVariantData.get_option_array(parse_result, "row_locations")
		if not locations.is_empty():
			declaration_location = GFVariantData.as_dictionary(locations[0])
		raw_fields = _get_typed_header_field_array(type_row_result)
		source_records = _drop_first_record(records)
		_drop_first_parse_result_row_location(parse_result)
	else:
		raw_fields = _collect_typed_header_field_names(parse_result, records)

	var schema: GFConfigTableSchema = _make_typed_header_schema(table_name, source.schema_options)
	var field_name_map: Dictionary = {}
	var seen_fields: Dictionary = {}
	var header_keys: Dictionary = {}
	for field_index: int in range(raw_fields.size()):
		var raw_field_name: StringName = raw_fields[field_index]
		var location_key: StringName = (header_names[field_index] if field_index < header_names.size() else raw_field_name)
		var fields: Dictionary = GFVariantData.get_option_dictionary(declaration_location, "fields")
		var field_location: Dictionary = GFVariantData.get_option_dictionary(fields, location_key)
		if field_location.is_empty():
			field_location = GFVariantData.get_option_dictionary(
				fields,
				GFConfigTypeCompiler.format_field_path([String(location_key)])
			)
		var header_result: Dictionary = _parse_typed_header_column(raw_field_name)
		if not GFVariantData.get_option_bool(header_result, "success"):
			return _locate_header_failure(header_result, field_location)

		var column: GFConfigTableColumn = _get_column_from_result(header_result)
		if column == null:
			return _locate_header_failure(
				_make_typed_header_failure(
					"invalid_typed_header",
					GFDiagnosticMessage.create(
						"config_pipeline.invalid_typed_header_declaration",
						"类型化表头声明无效：%s。",
						[String(raw_field_name)]
					),
					raw_field_name
				),
				field_location
			)

		var field_name: StringName = column.get_field_key()
		if seen_fields.has(field_name):
			return _locate_header_failure(
				_make_typed_header_failure(
					"duplicate_typed_header_field",
					GFDiagnosticMessage.create(
						"config_pipeline.duplicate_field_in_the_typed_header",
						"类型化表头声明了重复字段：%s。",
						[String(field_name)]
					),
					raw_field_name
				),
				field_location
			)

		seen_fields[field_name] = true
		if location_key != raw_field_name:
			header_keys[field_name] = location_key
		field_name_map[location_key] = field_name
		schema.columns.append(column)
	if not header_keys.is_empty():
		parse_result["header_keys"] = header_keys
	var mapped_rows: Array = parse_result.get("row_locations", [])
	return {
		"success": true,
		"records": _remap_record_fields(
			source_records,
			field_name_map,
			mapped_rows
		),
		"schema": schema,
	}


## 优先收集解析结果中的表头字段名；没有可用表头时改从记录键收集。
## [br]
## @api private
## [br]
func _collect_typed_header_field_names(parse_result: Dictionary, records: Array[Dictionary]) -> Array[StringName]:
	var header_fields: Array[StringName] = _collect_header_field_names(GFVariantData.get_option_value(parse_result, "header"))
	if not header_fields.is_empty():
		return header_fields
	return _collect_record_field_names(records)


## 仅合并布局实际提供的声明位置，不从数据行推测表头坐标。
## [br]
## @api private
func _locate_header_failure(result: Dictionary, location: Dictionary) -> Dictionary:
	var context: Dictionary = GFVariantData.get_option_dictionary(result, "context")
	for key: String in [
		"source",
		"line",
		"column",
		"column_index",
	]:
		if location.has(key):
			context[key] = location[key]
	result["context"] = context
	return result


## 从 PackedStringArray 或 Array 表头提取去空白、去空值并去重的字段名。
## [br]
## @api private
## [br]
func _collect_header_field_names(header_value: Variant) -> Array[StringName]:
	var result: Array[StringName] = []
	var seen_fields: Dictionary = {}
	if header_value is PackedStringArray:
		var packed_header: PackedStringArray = header_value
		for column_name: String in packed_header:
			_append_header_field_name(
				result,
				seen_fields,
				column_name
			)
	elif header_value is Array:
		var header_array: Array = header_value
		for column_value: Variant in header_array:
			_append_header_field_name(
				result,
				seen_fields,
				GFVariantData.to_text(column_value)
			)
	return result


## 去除列名首尾空白后，将非空且尚未出现的 StringName 追加到目标数组。
## [br]
## @api private
## [br]
func _append_header_field_name(
	target: Array[StringName],
	seen_fields: Dictionary,
	column_name: String
) -> void:
	var field_name: StringName = StringName(column_name.strip_edges())
	if field_name == &"" or seen_fields.has(field_name):
		return
	seen_fields[field_name] = true
	target.append(field_name)


## 按记录和各记录键的遍历顺序收集首个出现的非空字段名。
## [br]
## @api private
## [br]
func _collect_record_field_names(records: Array[Dictionary]) -> Array[StringName]:
	var result: Array[StringName] = []
	var seen_fields: Dictionary = {}
	for record: Dictionary in records:
		for field_key: Variant in record.keys():
			var field_name: StringName = GFVariantData.to_string_name(field_key)
			if field_name == &"" or seen_fields.has(field_name):
				continue
			seen_fields[field_name] = true
			result.append(field_name)
	return result


## 优先使用解析表头顺序，否则收集记录字段；将首条记录的类型文本附到字段名，空类型保留裸字段交由后续按 any 解析。
## [br]
## @api private
func _collect_typed_header_type_row_field_names(parse_result: Dictionary, records: Array[Dictionary]) -> Dictionary:
	if records.is_empty():
		return _make_typed_header_failure(
			"missing_typed_header_type_row",
			GFDiagnosticMessage.create("config_pipeline.typed_header_type_row_is_enabled_but_the", "启用了 typed_header_type_row，但配置表缺少类型行。"),
			&""
		)

	var header_fields: Array[StringName] = _collect_header_field_names(GFVariantData.get_option_value(parse_result, "header"))
	if header_fields.is_empty():
		header_fields = _collect_record_field_names(records)
	if header_fields.is_empty():
		return _make_typed_header_failure(
			"missing_typed_header_fields",
			GFDiagnosticMessage.create("config_pipeline.header.fields_required", "启用了 typed_header_type_row，但配置表缺少表头字段。"),
			&""
		)

	var type_record: Dictionary = records[0]
	var result: Array[StringName] = []
	for raw_field_name: StringName in header_fields:
		var field_text: String = String(raw_field_name).strip_edges()
		if field_text.is_empty():
			continue
		var type_text: String = (GFVariantData.to_text(_get_record_field_value(type_record, raw_field_name)).strip_edges())
		if type_text.is_empty():
			result.append(StringName(field_text))
		else:
			result.append(
				StringName(
					"%s:%s"
					% [field_text, type_text]
				)
			)
	return { "success": true, "fields": result, }


## 将结果字典的 fields 数组转为 StringName，并跳过空名称。
## [br]
## @api private
## [br]
func _get_typed_header_field_array(data: Dictionary) -> Array[StringName]:
	var result: Array[StringName] = []
	for field_value: Variant in GFVariantData.get_option_array(data, "fields"):
		var field_name: StringName = GFVariantData.to_string_name(field_value)
		if field_name != &"":
			result.append(field_name)
	return result


## 优先按 StringName 查找记录字段，再按对应 String 查找；都不存在时返回 null。
## [br]
## @api private
## [br]
func _get_record_field_value(record: Dictionary, field_name: StringName) -> Variant:
	if record.has(field_name):
		return record[field_name]
	var field_text: String = String(field_name)
	if record.has(field_text):
		return record[field_text]
	return null


## 返回从索引 1 开始的记录数组，保留其余记录值的原有引用。
## [br]
## @api private
## [br]
func _drop_first_record(records: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for index: int in range(
		1,
		records.size()
	):
		result.append(records[index])
	return result


## 若 parse_result.row_locations 是非空数组，则移除首项并写回该字段。
## [br]
## @api private
## [br]
func _drop_first_parse_result_row_location(parse_result: Dictionary) -> void:
	var row_locations_value: Variant = GFVariantData.get_option_value(
		parse_result,
		"row_locations",
		[]
	)
	if not (row_locations_value is Array):
		return
	var row_locations: Array = row_locations_value
	if row_locations.is_empty():
		return
	row_locations.remove_at(0)
	parse_result["row_locations"] = row_locations


## 根据 schema_options 创建类型化表头 schema，并写入默认值和表头来源元数据。
## [br]
## @api private
## [br]
func _make_typed_header_schema(table_name: StringName, schema_options: Dictionary) -> GFConfigTableSchema:
	var schema: GFConfigTableSchema = GFConfigTableSchema.new()
	schema.table_name = table_name
	schema.id_field = GFVariantData.get_option_string_name(
		schema_options,
		"id_field",
		&"id"
	)
	schema.allow_extra_fields = GFVariantData.get_option_bool(
		schema_options,
		"allow_extra_fields",
		false
	)
	schema.coerce_values = GFVariantData.get_option_bool(
		schema_options,
		"coerce_values",
		true
	)
	schema.fail_on_coerce_error = GFVariantData.get_option_bool(
		schema_options,
		"fail_on_coerce_error",
		true
	)
	schema.require_unique_id = GFVariantData.get_option_bool(
		schema_options,
		"require_unique_id",
		false
	)
	var uses_type_row: bool = GFVariantData.get_option_bool(
		schema_options,
		"typed_header_type_row",
		false
	)
	schema.metadata = { "schema_source": "typed_header_type_row" if uses_type_row else "typed_headers", "header_syntax": "gf.typed_header_type_row.v1" if uses_type_row else "gf.typed_headers.v1", }
	return schema


## 以最后一个冒号拆分字段和类型并剥离尾部标记；无类型默认 any，任意必填标记最终禁止 null，不支持的类型返回字段诊断。
## [br]
## @api private
func _parse_typed_header_column(raw_field_name: StringName) -> Dictionary:
	var raw_text: String = String(raw_field_name).strip_edges()
	if raw_text.is_empty():
		return _make_typed_header_failure(
			"empty_typed_header",
			GFDiagnosticMessage.create("config_pipeline.a_typed_header_field_name_is_empty", "类型化表头字段名为空。"),
			raw_field_name
		)

	var separator_index: int = raw_text.rfind(":")
	var field_text: String = raw_text
	var type_text: String = "any"
	if separator_index >= 0:
		field_text = raw_text.substr(0, separator_index).strip_edges()
		type_text = raw_text.substr(separator_index + 1).strip_edges().to_lower()

	var markers: Dictionary = _strip_typed_header_markers(field_text, type_text)
	field_text = GFVariantData.get_option_string(markers, "field_text")
	type_text = GFVariantData.get_option_string(
		markers,
		"type_text",
		"any"
	)
	if field_text.is_empty():
		return _make_typed_header_failure(
			"empty_typed_header_field",
			GFDiagnosticMessage.create(
				"config_pipeline.empty_typed_header_field_name",
				"类型化表头字段名为空：%s。",
				[raw_text]
			),
			raw_field_name
		)

	var column: GFConfigTableColumn = GFConfigTableColumn.new()
	column.field_name = StringName(field_text)
	column.required = GFVariantData.get_option_bool(markers, "required")
	column.allow_null = GFVariantData.get_option_bool(
		markers,
		"allow_null",
		true
	) and not column.required
	column.metadata = { "source_header": raw_text }
	if not _assign_typed_header_value_type(column, type_text):
		return _make_typed_header_failure(
			"unsupported_typed_header_type",
			GFDiagnosticMessage.create(
				"config_pipeline.typed_header_field_uses_an_unsupported_type",
				"类型化表头字段 %s 使用了不支持的类型：%s。",
				[field_text, type_text]
			),
			raw_field_name
		)

	return {
		"success": true,
		"column": column,
		"error": "",
	}


## 先从字段尾部再从类型尾部逐个剥离 ! 和 ?；出现 ! 后 required 保持为真，allow_null 随扫描更新，调用方最终用 required 收紧空值许可。
## [br]
## @api private
func _strip_typed_header_markers(field_text: String, type_text: String) -> Dictionary:
	var required: bool = false
	var allow_null: bool = true
	while field_text.ends_with("!") or field_text.ends_with("?"):
		if field_text.ends_with("!"):
			required = true
			allow_null = false
		else:
			allow_null = true
		field_text = field_text.substr(
			0,
			field_text.length() - 1
		).strip_edges()
	while type_text.ends_with("!") or type_text.ends_with("?"):
		if type_text.ends_with("!"):
			required = true
			allow_null = false
		else:
			allow_null = true
		type_text = type_text.substr(
			0,
			type_text.length() - 1
		).strip_edges()
	if type_text.is_empty():
		type_text = "any"
	return {
		"field_text": field_text,
		"type_text": type_text,
		"required": required,
		"allow_null": allow_null,
	}


## 将内置类型别名映射到列 ValueType；无法识别的文本返回 false。
## [br]
## @api private
## [br]
func _assign_typed_header_value_type(column: GFConfigTableColumn, type_text: String) -> bool:
	match type_text:
		"", "any", "variant":
			column.value_type = GFConfigTableColumn.ValueType.ANY
		"bool", "boolean":
			column.value_type = GFConfigTableColumn.ValueType.BOOL
		"int", "integer":
			column.value_type = GFConfigTableColumn.ValueType.INT
		"float", "double", "number":
			column.value_type = GFConfigTableColumn.ValueType.FLOAT
		"string", "str":
			column.value_type = GFConfigTableColumn.ValueType.STRING
		"string_name", "stringname", "name":
			column.value_type = GFConfigTableColumn.ValueType.STRING_NAME
		"vector2", "vec2":
			column.value_type = GFConfigTableColumn.ValueType.VECTOR2
		"vector2i", "vec2i":
			column.value_type = GFConfigTableColumn.ValueType.VECTOR2I
		"color", "colour":
			column.value_type = GFConfigTableColumn.ValueType.COLOR
		"dictionary", "dict", "object":
			column.value_type = GFConfigTableColumn.ValueType.DICTIONARY
		"array", "list":
			column.value_type = GFConfigTableColumn.ValueType.ARRAY
		_:
			return false
	return true


## 每行按同一字段映射变换值及各角色的位置。空单元格也有来源，不能只遍历有值的键。
## [br]
## @api private
func _remap_record_fields(
	records: Array[Dictionary],
	field_name_map: Dictionary,
	locations: Array
) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for index: int in range(records.size()):
		var record: Dictionary = records[index]
		var remapped: Dictionary = {}
		for field_key: Variant in record:
			var name: StringName = GFVariantData.to_string_name(field_key)
			var target: StringName = field_name_map.get(name, name)
			if target != &"":
				remapped[target] = GFVariantData.duplicate_graph(record[field_key])
		result.append(remapped)
		if index >= locations.size():
			continue
		var row: Dictionary = locations[index]
		for role: String in ["fields", "map_keys"]:
			if not row.has(role):
				continue
			var fields: Dictionary = row[role]
			var sources: Dictionary = {}
			for key: Variant in fields:
				var source: Dictionary = fields[key]
				var path: Array = source.get("field_segments", [])
				var root: StringName = GFVariantData.to_string_name(key if path.is_empty() else path[0])
				var target: StringName = field_name_map.get(root, root)
				if path.is_empty():
					sources[target] = source
				else:
					var renamed: Dictionary = _rename_source_root(source, target)
					sources[renamed["field_path"]] = renamed
			row[role] = sources
	return result


## 只替换结构化路径的根段，不把含标点的字面字段拆成嵌套键。续行各自保留物理位置和类型。
## [br]
## @api private
func _rename_source_root(source: Dictionary, target: StringName) -> Dictionary:
	var renamed: Dictionary = source.duplicate()
	var original_segments: Array = source["field_segments"]
	var path: Array = original_segments.duplicate()
	path[0] = String(target)
	renamed["field_segments"] = path
	renamed["field_path"] = GFConfigTypeCompiler.format_field_path(path)
	if source.has("additional_sources"):
		var additional: Array = []
		for entry: Dictionary in source["additional_sources"]:
			additional.append(_rename_source_root(entry, target))
		renamed["additional_sources"] = additional
	return renamed


## 生成类型化表头失败结果，并附带字段名及支持的类型别名列表。
## [br]
## @api private
## [br]
func _make_typed_header_failure(
	kind: String,
	message: Variant,
	raw_field_name: StringName
) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"kind": kind,
		"context": {
			"field": raw_field_name,
			"actual_value": String(raw_field_name),
			"supported_values": PackedStringArray(
				[
					"any",
					"bool",
					"int",
					"float",
					"string",
					"string_name",
					"vector2",
					"vector2i",
					"color",
					"dictionary",
					"array",
				]
			),
		},
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 从来源元数据的深拷贝构造表元数据，并写入来源路径与解析格式。
## [br]
## @api private
## [br]
func _make_table_metadata(source: GFConfigPipelineTableSource, resolved_format: StringName) -> Dictionary:
	var result: Dictionary = source.metadata.duplicate(true)
	result["source_path"] = source.source_path
	result["source_format"] = resolved_format
	var schema_origin: String = "none"
	if source.schema != null:
		schema_origin = "explicit"
	elif GFVariantData.get_option_bool(source.schema_options, "typed_headers"):
		schema_origin = "typed_headers"
	elif source.infer_schema:
		schema_origin = "inferred"
	result["schema_origin"] = schema_origin
	return result


## 生成来源映射，保留物理表头、工作表和逐字段位置；不从转换后的数据重新猜测来源。
## [br]
## @api private
## [br]
func _make_source_map(layout_result: Dictionary) -> Dictionary:
	var result: Dictionary = {
		"source": GFVariantData.get_option_string(layout_result, "source"),
		"row_locations": _duplicate_row_locations(
			GFVariantData.get_option_value(
				layout_result,
				"row_locations",
				[]
			)
		),
	}
	for key: String in [
		"header",
		"header_location",
		"header_keys",
		"sections",
		"sheet_name",
		"sheet_path",
		"sheets",
	]:
		if layout_result.has(key):
			result[key] = GFVariantData.duplicate_graph(layout_result[key])
	return result


## 复制布局位置，沿用 Table IR 来源映射的原生深复制合同，避免通用引用映射扫描整表。
## [br]
## @api private
func _duplicate_row_locations(value: Variant) -> Array:
	if not value is Array:
		return []
	var locations: Array = value
	return locations.duplicate(true)


## 生成 Validation 失败结果；深复制上下文，按需补入 source 并创建错误报告。
## [br]
## @api private
## [br]
func _make_compile_failure(
	table_name: StringName,
	kind: String,
	message: Variant,
	source_path: String = "",
	resolved_format: StringName = &"",
	context: Dictionary = {}
) -> Dictionary:
	var failure_context: Dictionary = context.duplicate(true)
	if not source_path.is_empty():
		failure_context["source"] = source_path
	var report: Dictionary = (
		GFConfigValidationReport.new().make_error_report(
			table_name,
			kind,
			message,
			failure_context
		)
	)
	var message_report: Dictionary = {
		"success": false,
		"phase": "validation",
		"ir": null,
		"report": report,
		"source_path": source_path,
		"format": resolved_format,
		"error_kind": kind,
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 返回记录载荷类型无效的结果，并以 type_string() 标出实际 Variant 类型。
## [br]
## @api private
## [br]
func _make_records_failure(table_data: Variant) -> Dictionary:
	return {
		"success": false,
		"records": [],
		"actual_value": type_string(typeof(table_data)),
	}


## 从结果的 records 数组中筛选 Dictionary 项；缺失或非数组时返回空数组。
## [br]
## @api private
## [br]
func _get_result_records(result: Dictionary) -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	var raw_records: Variant = GFVariantData.get_option_value(
		result,
		"records",
		[]
	)
	if not (raw_records is Array):
		return records
	var raw_array: Array = raw_records
	for row_value: Variant in raw_array:
		if row_value is Dictionary:
			var row: Dictionary = row_value
			records.append(row)
	return records


## 仅当结果中的 schema 值为 GFConfigTableSchema 时返回该对象。
## [br]
## @api private
## [br]
func _get_schema_from_result(result: Dictionary) -> GFConfigTableSchema:
	var schema_value: Variant = GFVariantData.get_option_value(result, "schema")
	if schema_value is GFConfigTableSchema:
		var schema: GFConfigTableSchema = schema_value
		return schema
	return null


## 仅当结果中的 column 值为 GFConfigTableColumn 时返回该对象。
## [br]
## @api private
## [br]
func _get_column_from_result(result: Dictionary) -> GFConfigTableColumn:
	var column_value: Variant = GFVariantData.get_option_value(result, "column")
	if column_value is GFConfigTableColumn:
		var column: GFConfigTableColumn = column_value
		return column
	return null
