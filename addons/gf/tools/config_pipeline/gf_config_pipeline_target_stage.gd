## GFConfigPipelineTargetStage: Config Pipeline 的内置目标物化阶段。
##
## 只接受版本化 IR，并将其物化为 GFConfigTableResource、GFConfigDatabaseResource 或 JSON 兼容数据。
## Target 不读取来源，也不重新推导 schema 或解释项目业务语义。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 9.0.0
class_name GFConfigPipelineTargetStage
extends RefCounted


# --- 常量 ---

## Target 阶段的稳定实现标识。
## [br]
## @api public
## [br]
## @since 9.0.0
const STAGE_ID: String = "gf.config.target.godot_resource"

## Target 阶段的实现版本；改变 Resource 或 JSON 物化语义时递增。
## [br]
## @api public
## [br]
## @since 9.0.0
const IMPLEMENTATION_VERSION: int = 6

## JSON 数据库导出的格式标识。
## [br]
## @api private
## [br]
const _JSON_EXPORT_FORMAT: String = "gf.config.database"

## JSON 数据库导出的格式版本。
## [br]
## @api private
## [br]
const _JSON_EXPORT_VERSION: int = 1

## JSON 数据库导出的产物所有者标识。
## [br]
## @api private
## [br]
const _ARTIFACT_OWNER: String = "gf.tool.config_pipeline"

## JSON 中标记 Godot Variant 类型的对象键名。
## [br]
## @api private
## [br]
const _JSON_VARIANT_TYPE_KEY: String = "__gf_variant_type"

## JSON 中携带 Variant 转换值的对象键名。
## [br]
## @api private
## [br]
const _JSON_VARIANT_VALUE_KEY: String = "value"

## JSON.stringify 默认使用的缩进字符串。
## [br]
## @api private
## [br]
const _DEFAULT_JSON_INDENT: String = "\t"

## JSON 结构默认最大嵌套深度。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_JSON_DEPTH: int = 256

## JSON 结构允许配置的绝对最大嵌套深度。
## [br]
## @api private
## [br]
const _ABSOLUTE_MAX_JSON_DEPTH: int = 256

## JSON 结构默认节点预算。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_JSON_NODES: int = 100000

## JSON 结构允许配置的绝对最大节点预算。
## [br]
## @api private
## [br]
const _ABSOLUTE_MAX_JSON_NODES: int = 1000000

## JSON 导出默认估算输出字节预算。
## [br]
## @api private
## [br]
const _DEFAULT_MAX_JSON_OUTPUT_BYTES: int = 64 * 1024 * 1024

## JSON 导出允许配置的绝对估算输出字节预算。
## [br]
## @api private
## [br]
const _ABSOLUTE_MAX_JSON_OUTPUT_BYTES: int = 256 * 1024 * 1024


# --- 私有变量 ---

## 当前调用是否要求内置校验器记录规则位置。该标记不参与项目编译选项。
## [br]
## @api private
var _report_rule_source: bool = false


# --- 公共方法 ---

## 项目输出格式的写入入口。内置资源和 JSON 在标准写入器处理。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _database: 已校验、按目标裁剪的数据库。
## [br]
## @param _output_path: 通过输出路径策略的资源 URI。
## [br]
## @param output_format: 目标声明的格式名称。
## [br]
## @param _options: 本次文件写入选项。实现必须遵守 dry_run、覆盖策略和输出预算，只写声明路径。
## [br]
## @schema _options: Dictionary，可含 dry_run、allow_unowned_overwrite、overwrite_existing。
## [br]
## @return 产物写入报告。
## [br]
## @schema return: Dictionary，含 error_code、error、written、changed 和 dry_run；成功时 error_code 为 OK。
func write_custom_format(
	_database: GFConfigDatabaseResource,
	_output_path: String,
	output_format: StringName,
	_options: Dictionary
) -> Dictionary:
	var failure: Dictionary = { "error_code": ERR_UNAVAILABLE }
	GFDiagnosticMessage.set_field(
		failure,
		"error",
		GFDiagnosticMessage.create(
			"config_pipeline.unsupported_configuration_database_output_format",
			"不支持的配置数据库输出格式：%s。",
			[String(output_format)]
		)
	)
	return failure


## 将单表 IR 物化为 Godot Resource。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param table_ir: 已通过 Validation 的版本化单表 IR。
## [br]
## @param options: 目标选项。
## [br]
## @schema options: Dictionary，可包含 rebuild_indexes。
## [br]
## @return: 单表物化结果。
## [br]
## @schema return: Dictionary，包含 success、phase、table、ir、error_kind 和 error。
func materialize_table(table_ir: GFConfigPipelineTableIR, options: Dictionary = {}) -> Dictionary:
	if table_ir == null:
		return _make_table_failure(
			"invalid_table_ir",
			GFDiagnosticMessage.create("config_pipeline.there_is_no_table_ir_to_materialize", "待物化的 Table IR 为空。")
		)
	var contract: Dictionary = table_ir.validate_contract()
	if not GFVariantData.get_option_bool(contract, "success"):
		return _make_table_failure(
			"invalid_table_ir",
			GFDiagnosticMessage.get_field(contract, "error")
		)

	var read: GFConfigIRReadResult = table_ir._read_table()
	if not read.success:
		return _make_table_failure(read.error, read.error)
	var data: Dictionary = read.value
	var table: GFConfigTableResource = GFConfigTableResource.new()
	table.table_name = table_ir.get_table_name()
	table.schema = data.schema
	table.records = data.records
	table.metadata = data.metadata
	if GFVariantData.get_option_bool(
		options,
		"rebuild_indexes",
		true
	):
		var _id_index_count: int = table.rebuild_index()
		var _named_index_count: int = table.rebuild_indexes()
	return {
		"success": true,
		"phase": "target",
		"table": table,
		"ir": table_ir,
		"error_kind": "",
		"error": "",
	}


## 将数据库 IR 物化为 Godot Resource，并可执行数据库级引用校验。
## 引用问题的位置从 IR 来源映射补全；来源未提供物理行列时不推测位置。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param compilation_ir: 已完成单表校验的版本化数据库 IR。
## [br]
## @param options: 目标选项。
## [br]
## @schema options: Dictionary，可包含 rebuild_indexes、validate_database 和 validate_schema。可另含consumer_target:GFConfigPipelineConsumerTarget；非空时先投影声明闭包，并强制验证目标引用。
## [br]
## @return: 数据库物化结果。
## [br]
## @schema return: Dictionary，包含 success、phase、database、report、ir、error_kind 和 error。ir为最终投影IR；不暴露未完成的部分投影。
func materialize_database(compilation_ir: GFConfigPipelineIR, options: Dictionary = {}) -> Dictionary:
	if compilation_ir == null:
		return _make_database_failure(
			"invalid_pipeline_ir",
			GFDiagnosticMessage.create("config_pipeline.there_is_no_database_ir_to_materialize", "待物化的数据库 IR 为空。")
		)
	var contract: Dictionary = compilation_ir.validate_contract()
	if not GFVariantData.get_option_bool(contract, "success"):
		return _make_database_failure(
			"invalid_pipeline_ir",
			GFDiagnosticMessage.get_field(contract, "error"),
			compilation_ir
		)
	var raw_target: Variant = options.get("consumer_target")
	if raw_target != null:
		if not raw_target is GFConfigPipelineConsumerTarget:
			return _make_database_failure(
				"invalid_consumer_target",
				GFDiagnosticMessage.create("config_pipeline.consumer_target_must_be_a_consumer_target_declaration", "consumer_target 必须是消费目标声明。")
			)
		var consumer_target: GFConfigPipelineConsumerTarget = raw_target
		var projection: Dictionary = project_database(
			compilation_ir,
			consumer_target,
			options
		)
		if not GFVariantData.get_option_bool(projection, "success"):
			return _make_database_failure(
				"consumer_projection_failed",
				GFDiagnosticMessage.get_field(projection, "error")
			)
		var projected: Variant = projection.get("ir")
		if not projected is GFConfigPipelineIR:
			return _make_database_failure(
				"consumer_projection_failed",
				GFDiagnosticMessage.create("config_pipeline.the_projection_did_not_return_a_complete_ir", "投影没有返回完整 IR。")
			)
		compilation_ir = projected

	var database: GFConfigDatabaseResource = GFConfigDatabaseResource.new()
	database.database_id = compilation_ir.get_database_id()
	database.version = compilation_ir.get_version()
	var metadata: GFConfigIRReadResult = compilation_ir.get_metadata()
	if not metadata.success:
		return _make_database_failure(
			metadata.error,
			metadata.error,
			compilation_ir
		)
	database.metadata = metadata.value
	for table_ir: GFConfigPipelineTableIR in compilation_ir.get_tables():
		var table_result: Dictionary = materialize_table(table_ir, options)
		if not GFVariantData.get_option_bool(table_result, "success"):
			return _make_database_failure(
				GFVariantData.get_option_string(
					table_result,
					"error_kind",
					"table_target_failed"
				),
				GFDiagnosticMessage.get_field(table_result, "error"),
				compilation_ir,
				database
			)
		var table_value: Variant = GFVariantData.get_option_value(table_result, "table")
		if not (table_value is GFConfigTableResource):
			return _make_database_failure(
				"invalid_table_target",
				GFDiagnosticMessage.create("config_pipeline.the_target_did_not_return_a_gfconfigtableresource", "Target 没有返回 GFConfigTableResource。"),
				compilation_ir,
				database
			)
		var table: GFConfigTableResource = table_value
		if not database.register_table(table):
			return _make_database_failure(
				"table_registration_failed",
				GFDiagnosticMessage.create(
					"config_pipeline.could_not_register_configuration_table",
					"无法注册配置表：%s。",
					[String(table.get_table_key())]
				),
				compilation_ir,
				database
			)

	var report: Dictionary = GFConfigValidationReport.new().make_report(database.database_id)
	if raw_target != null or GFVariantData.get_option_bool(
		options,
		"validate_database",
		true
	):
		var validation_options: Dictionary = { "validate_schema": GFVariantData.get_option_bool(options, "validate_schema") }
		if _report_rule_source or GFVariantData.get_option_bool(options, "include_rule_source"):
			validation_options["include_rule_source"] = true
		validation_options["__gf_require_resource_source_file"] = true
		report = database.validate_database(validation_options)
		if not _enrich_issue_source_locations(report, compilation_ir):
			return _make_database_failure(
				"invalid_ir_source_map",
				"invalid_ir_source_map",
				compilation_ir
			)
	else:
		GFConfigValidationReport.new().finalize_report(report)
	var success: bool = GFVariantData.get_option_bool(
		report,
		"ok",
		true
	)
	return {
		"success": success,
		"phase": "target",
		"database": database,
		"report": report,
		"ir": compilation_ir,
		"error_kind": "" if success else "database_validation_failed",
		"error": "" if success else "配置数据库目标校验失败。",
	}


## 按声明闭包投影已验收 IR；不根据行数或当前引用值推测依赖。
##
## 顶层字段是完整值单元，结构化类型与其数据共同保留。所有引用来源字段不可见时删除该引用；
## 部分可见、目标表未授权或目标键不可见时拒绝。源表必须具备声明型 schema，不能使用样本推导。
## 全记录/全表规则已在源 IR 验收时执行，不复制到裁剪后的 schema；不导出未授权的表级元数据。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @param compilation_ir: 封存的完整作者 IR。
## [br]
## @param target: 消费目标声明，调用时捕获隔离快照。
## [br]
## @param options: 构建预算选项。
## [br]
## @schema options: Dictionary，可含 work_budget 或 work_limits；复用本次构建的 GFConfigWorkBudget。
## [br]
## @return 完整投影或失败，无部分结果。
## [br]
## @schema return: 封闭 Dictionary，success:bool、ir:GFConfigPipelineIR/null、tables:PackedStringArray（排序后的闭包）、error:String。
func project_database(
	compilation_ir: GFConfigPipelineIR,
	target: GFConfigPipelineConsumerTarget,
	options: Dictionary = {}
) -> Dictionary:
	if (
		compilation_ir == null
		or target == null
		or not GFVariantData.get_option_bool(
			compilation_ir.validate_contract(),
			"success"
		)
	):
		return _projection_failure(GFDiagnosticMessage.create("config_pipeline.projection_requires_a_sealed_ir_and_a_valid", "投影需要封存 IR 和有效消费目标。"))
	var captured: Dictionary = target.capture()
	if not GFVariantData.get_option_bool(captured, "success"):
		return _projection_failure(GFDiagnosticMessage.get_field(captured, "error"))
	var declaration: Dictionary = GFVariantData.get_option_dictionary(captured, "target")
	var fields_by_table: Dictionary = GFVariantData.get_option_dictionary(declaration, "visible_fields")
	var budget: GFConfigWorkBudget = GFConfigWorkBudget.from_options(options)
	var views: Dictionary[String, Dictionary] = {}
	var origins: Dictionary[String, String] = {}
	for table_name: String in fields_by_table:
		var table_ir: GFConfigPipelineTableIR = compilation_ir.get_table(StringName(table_name))
		if table_ir == null:
			return _projection_failure(
				GFDiagnosticMessage.create(
					"config_pipeline.table_named_in_field_grant_does_not_exist",
					"授权表不存在：%s。",
					[table_name]
				)
			)
		var read: GFConfigIRReadResult = table_ir._read_table(false)
		if not read.success:
			return _projection_failure(read.error)
		var schema: GFConfigTableSchema = read.value.schema
		var origin: String = table_ir._get_schema_origin()
		if schema == null or origin not in ["explicit", "typed_headers"]:
			return _projection_failure(
				GFDiagnosticMessage.create(
					"config_pipeline.the_consumer_target_requires_a_declared_schema",
					"消费目标要求声明型 schema：%s。",
					[table_name]
				)
			)
		var visible: PackedStringArray = fields_by_table[table_name]
		for field: String in visible:
			if not budget.consume_work(1, "target.visible_field") or schema.get_column(StringName(field)) == null:
				return _projection_failure(
					GFDiagnosticMessage.create(
						"config_pipeline.the_field_does_not_exist_or_the_projection",
						"字段不存在或投影预算耗尽：%s.%s。",
						[table_name, field]
					)
				)
		if schema.id_field != &"" and String(schema.id_field) not in visible:
			return _projection_failure(
				GFDiagnosticMessage.create(
					"config_pipeline.access_to_the_record_id_field_was_not",
					"记录 ID 字段未授权：%s。",
					[table_name]
				)
			)
		views[table_name] = read.value
		origins[table_name] = origin
	var pending: PackedStringArray = declaration["root_tables"]
	var visited: Dictionary = {}
	var cursor: int = 0
	while cursor < pending.size():
		var table_name: String = pending[cursor]
		cursor += 1
		if visited.has(table_name):
			continue
		if not views.has(table_name) or not budget.consume_work(1, "target.reference_closure"):
			return _projection_failure(
				GFDiagnosticMessage.create(
					"config_pipeline.access_to_the_referenced_table_was_not_granted",
					"引用表未授权或投影预算耗尽：%s。",
					[table_name]
				)
			)
		visited[table_name] = true
		var schema: GFConfigTableSchema = views[table_name].schema
		var visible: PackedStringArray = fields_by_table[table_name]
		for reference_definition: GFConfigTableReference in schema.references:
			if reference_definition == null or not reference_definition.is_valid_definition():
				return _projection_failure(
					GFDiagnosticMessage.create(
						"config_pipeline.invalid_reference_declaration",
						"无效引用声明：%s。",
						[table_name]
					)
				)
			var visible_count: int = _count_visible(reference_definition.source_fields, visible)
			if visible_count == 0:
				continue
			if visible_count != reference_definition.source_fields.size():
				return _projection_failure(
					GFDiagnosticMessage.create(
						"config_pipeline.only_part_of_a_composite_reference_field_was",
						"复合引用字段仅部分授权：%s。",
						[reference_definition.get_reference_id()]
					)
				)
			var target_name: String = String(reference_definition.target_table_name)
			if not views.has(target_name):
				return _projection_failure(
					GFDiagnosticMessage.create(
						"config_pipeline.access_to_the_reference_target_table_was_not",
						"引用目标表未授权：%s。",
						[target_name]
					)
				)
			var target_schema: GFConfigTableSchema = views[target_name].schema
			var target_fields: PackedStringArray = reference_definition.get_target_fields(target_schema)
			var target_visible: PackedStringArray = fields_by_table[target_name]
			if target_fields.is_empty() or _count_visible(target_fields, target_visible) != target_fields.size():
				return _projection_failure(
					GFDiagnosticMessage.create(
						"config_pipeline.the_reference_target_key_is_not_visible",
						"引用目标键不可见：%s。",
						[reference_definition.get_reference_id()]
					)
				)
			if not visited.has(target_name) and target_name not in pending:
				var _appended: bool = pending.append(target_name)
	var tables: PackedStringArray = []
	for name: String in visited:
		var _appended: bool = tables.append(name)
	tables.sort()
	var result: GFConfigPipelineIR = GFConfigPipelineIR.create(
		compilation_ir.get_database_id(),
		compilation_ir.get_version(),
		{ "consumer_target": declaration["target_id"] }
	)
	for table_name: String in tables:
		var original: GFConfigPipelineTableIR = compilation_ir.get_table(StringName(table_name))
		var visible: PackedStringArray = fields_by_table[table_name]
		var schema: GFConfigTableSchema = views[table_name].schema
		var columns: Array[GFConfigTableColumn] = []
		for column: GFConfigTableColumn in schema.columns:
			if column != null and String(column.field_name) in visible:
				columns.append(column)
		# _read_table 已交出本目标独占的视图。裁剪后是内嵌的新声明，不能再指回作者文件。
		schema.set_path_cache("")
		schema.columns = columns
		schema.allow_extra_fields = false
		schema.coerce_values = false
		schema.metadata = {}
		schema.record_validation_rules = []
		schema.table_validation_rules = []
		var indexes: Array[GFConfigTableIndexDefinition] = []
		for index: GFConfigTableIndexDefinition in schema.indexes:
			if index != null and _count_visible(index.field_names, visible) == index.field_names.size():
				indexes.append(index)
		schema.indexes = indexes
		var references: Array[GFConfigTableReference] = []
		for reference_definition: GFConfigTableReference in schema.references:
			if _count_visible(reference_definition.source_fields, visible) == reference_definition.source_fields.size():
				references.append(reference_definition)
		schema.references = references
		var rows: Array[Dictionary] = []
		for row: Dictionary in views[table_name].records:
			var projected_row: Dictionary = {}
			for field: String in visible:
				if not budget.consume_work(1, "target.project_cell"):
					return _projection_failure(GFDiagnosticMessage.create("config_pipeline.field_projection_reached_its_work_limit", "字段投影预算耗尽。"))
				if row.has(field):
					projected_row[field] = row[field]
			rows.append(projected_row)
		var projected_map: Dictionary = views[table_name].source_map
		var table: GFConfigPipelineTableIR = GFConfigPipelineTableIR._create_with_origin(
			original.get_table_name(),
			original.get_source_path(),
			original.get_source_format(),
			rows,
			schema,
			projected_map,
			{
				"consumer_target": declaration["target_id"],
				"visible_fields": visible,
				"schema_origin": origins[table_name],
			},
			origins[table_name]
		)
		if not GFVariantData.get_option_bool(
			result.add_table(table),
			"success"
		):
			return _projection_failure(GFDiagnosticMessage.create("config_pipeline.could_not_build_the_consumer_target_ir", "无法建立消费目标 IR。"))
	if not GFVariantData.get_option_bool(
		result.seal(),
		"success"
	):
		return _projection_failure(GFDiagnosticMessage.create("config_pipeline.could_not_seal_the_consumer_target_ir", "消费目标 IR 无法封存。"))
	return {
		"success": true,
		"ir": result,
		"tables": tables,
		"error": "",
	}


## 把数据库 Resource 转换为稳定、JSON 兼容的导出数据。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param database: 待导出的数据库资源。
## [br]
## @param options: JSON 目标选项。
## [br]
## @schema options: Dictionary，可包含 include_schema、include_indexes、max_depth、max_nodes 和 max_output_bytes；调用方值会被框架绝对上限约束。
## [br]
## @return: JSON 兼容导出结果。
## [br]
## @schema return: Dictionary，包含 success、data 和 error。
func make_database_export(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:
	if database == null:
		return _make_export_failure(GFDiagnosticMessage.create("config_pipeline.the_configuration_database_resource_is_empty", "配置数据库资源为空。"))

	var state: Dictionary = _make_json_state(options)
	var tables: Array[Dictionary] = []
	var table_ids: PackedStringArray = database.get_table_ids()
	for table_id: String in table_ids:
		var table_resource: GFConfigTableResource = database.get_table_resource(
			StringName(table_id),
			false
		)
		if table_resource == null:
			continue
		var table_data: Dictionary = _make_table_export(
			table_resource,
			state,
			options
		)
		if not GFVariantData.get_option_bool(
			state,
			"success",
			true
		):
			return _make_export_failure(GFDiagnosticMessage.get_field(state, "error"))
		tables.append(table_data)

	var export_data: Dictionary = {
		"format": _JSON_EXPORT_FORMAT,
		"format_version": _JSON_EXPORT_VERSION,
		"artifact_owner": _ARTIFACT_OWNER,
		"database_id": String(database.database_id),
		"version": database.version,
		"metadata": _to_json_compatible(
			database.metadata,
			state,
			0
		),
		"tables": tables,
	}
	if not GFVariantData.get_option_bool(
		state,
		"success",
		true
	):
		return _make_export_failure(GFDiagnosticMessage.get_field(state, "error"))
	return {
		"success": true,
		"data": export_data,
		"error": "",
	}


## 把数据库 Resource 序列化为稳定 JSON 文本。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param database: 待导出的数据库资源。
## [br]
## @param options: JSON 目标选项。
## [br]
## @schema options: Dictionary，可包含 include_schema、include_indexes、max_depth、max_nodes、max_output_bytes、indent 和 sort_keys；调用方值会被框架绝对上限约束。
## [br]
## @return: JSON 目标结果。
## [br]
## @schema return: Dictionary，包含 success、data、text 和 error。
func make_database_json(database: GFConfigDatabaseResource, options: Dictionary = {}) -> Dictionary:
	var export_result: Dictionary = make_database_export(database, options)
	if not GFVariantData.get_option_bool(export_result, "success"):
		var message_report: Dictionary = {
			"success": false,
			"data": {},
			"text": "",
		}
		GFDiagnosticMessage.set_field(
			message_report,
			"error",
			GFDiagnosticMessage.get_field(export_result, "error")
		)
		return message_report
	var export_data: Dictionary = GFVariantData.get_option_dictionary(export_result, "data")
	var json_text: String = JSON.stringify(
		export_data,
		GFVariantData.get_option_string(
			options,
			"indent",
			_DEFAULT_JSON_INDENT
		),
		GFVariantData.get_option_bool(
			options,
			"sort_keys",
			true
		)
	)
	var max_output_bytes: int = _resolve_json_limit(
		options,
		"max_output_bytes",
		_DEFAULT_MAX_JSON_OUTPUT_BYTES,
		_ABSOLUTE_MAX_JSON_OUTPUT_BYTES
	)
	var output_bytes: int = json_text.to_utf8_buffer().size()
	if output_bytes > max_output_bytes:
		var message_report: Dictionary = {
			"success": false,
			"data": {},
			"text": "",
		}
		GFDiagnosticMessage.set_field(
			message_report,
			"error",
			GFDiagnosticMessage.create(
				"config_pipeline.configuration_database_json_export_exceeds_max_output_bytes",
				"配置数据库 JSON 导出超过 max_output_bytes：%d > %d。",
				[output_bytes, max_output_bytes,]
			)
		)
		return message_report
	return {
		"success": true,
		"data": export_data,
		"text": json_text,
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
## @schema return: Dictionary，包含 stage_id、implementation_version、implementation_dependencies、input_contracts 和 output_contracts。
func get_stage_descriptor() -> Dictionary:
	return {
		"stage_id": STAGE_ID,
		"implementation_version": IMPLEMENTATION_VERSION,
		"implementation_dependencies": [
			"res://addons/gf/tools/config_pipeline/gf_config_pipeline_ir.gd",
			"res://addons/gf/tools/config_pipeline/gf_config_pipeline_table_ir.gd",
			"res://addons/gf/standard/utilities/config/gf_config_database_resource.gd",
			"res://addons/gf/standard/utilities/config/gf_config_table_resource.gd",
			"res://addons/gf/standard/utilities/config/gf_config_reference_resolver.gd",
			"res://addons/gf/standard/utilities/config/gf_config_table_reference.gd",
			"res://addons/gf/standard/utilities/config/gf_config_validation_report.gd",
			"res://addons/gf/standard/foundation/variant/gf_variant_data.gd",
		],
		"input_contracts": [
			"%s@%d"
			% [GFConfigPipelineTableIR.FORMAT, GFConfigPipelineTableIR.FORMAT_VERSION],
			"%s@%d"
			% [GFConfigPipelineIR.FORMAT, GFConfigPipelineIR.FORMAT_VERSION],
			"GFConfigDatabaseResource",
		],
		"output_contracts": [
			"GFConfigTableResource",
			"GFConfigDatabaseResource",
			"gf.config.database@1",
			"String",
		],
	}


# --- 私有/辅助方法 ---

## 精确字段交集，不从字段文本解释路径。
## [br]
## @api private
static func _count_visible(fields: PackedStringArray, visible: PackedStringArray) -> int:
	var count: int = 0
	for field: String in fields:
		if field in visible:
			count += 1
	return count


## 投影失败不交付任何部分 IR。
## [br]
## @api private
static func _projection_failure(message: Variant) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"ir": null,
		"tables": PackedStringArray(),
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 按表名关联编译来源映射，在原问题字典上补齐缺失的位置字段；保留问题已有的 source、line、column 和 column_index。
## [br]
## @api private
func _enrich_issue_source_locations(report: Dictionary, compilation_ir: GFConfigPipelineIR) -> bool:
	if GFVariantData.get_option_array(report, "issues").is_empty():
		return true
	var source_maps: Dictionary = {}
	for table_ir: GFConfigPipelineTableIR in compilation_ir.get_tables():
		var read: GFConfigIRReadResult = table_ir.get_source_map()
		if not read.success:
			return false
		var source_map: Dictionary = read.value
		if GFVariantData.get_option_string(source_map, "source").is_empty():
			source_map["source"] = table_ir.get_source_path()
		source_maps[table_ir.get_table_name()] = source_map

	var issues: Array = GFVariantData.get_option_array(report, "issues")
	for issue_value: Variant in issues:
		if not (issue_value is Dictionary):
			continue
		var issue: Dictionary = issue_value
		var table_name: StringName = GFVariantData.get_option_string_name(issue, "table_name")
		var source_map: Dictionary = GFVariantData.as_dictionary(GFVariantData.get_option_value(source_maps, table_name))
		var location: Dictionary = _make_issue_source_location(issue, source_map)
		for key: String in [
			"source",
			"line",
			"column",
			"column_index",
			"sheet_name",
			"sheet_path",
			"cell",
		]:
			if not issue.has(key) and location.has(key):
				issue[key] = location[key]
	report["issues"] = issues
	return true


## 先取表级位置，再按整数 row_index 的零基索引覆盖行位置，最后以字段位置覆盖；索引无效时保留表级回退。
## [br]
## @api private
func _make_issue_source_location(issue: Dictionary, source_map: Dictionary) -> Dictionary:
	var location: Dictionary = {}
	_copy_source_location(location, source_map)
	var row_index_value: Variant = GFVariantData.get_option_value(issue, "row_index")
	if not (row_index_value is int):
		return location
	var row_index: int = row_index_value
	var row_locations: Array = GFVariantData.as_array(GFVariantData.get_option_value(source_map, "row_locations"))
	if row_index < 0 or row_index >= row_locations.size():
		return location
	var row_location: Dictionary = GFVariantData.as_dictionary(row_locations[row_index])
	_copy_source_location(location, row_location)
	var field_name: StringName = GFVariantData.get_option_string_name(issue, "field")
	var fields: Dictionary = GFVariantData.as_dictionary(GFVariantData.get_option_value(row_location, "fields"))
	var field_path: String = GFVariantData.get_option_string(issue, "field_path")
	var field_key: Variant = field_name
	if not field_path.is_empty():
		field_key = field_path
	var field_location: Dictionary = GFVariantData.get_option_dictionary(fields, field_key)
	if field_location.is_empty():
		field_location = GFVariantData.get_option_dictionary(fields, field_name)
	_copy_source_location(location, field_location)
	return location


## 从来源字典复制非空 source，并仅复制满足最小值的行、列和列索引字段。
## [br]
## @api private
## [br]
func _copy_source_location(target: Dictionary, source: Dictionary) -> void:
	var source_value: Variant = GFVariantData.get_option_value(source, "source")
	if source_value is String:
		var source_path: String = source_value
		if not source_path.is_empty():
			target["source"] = source_path
	for key: String in [
		"line",
		"column",
		"column_index",
	]:
		var value: Variant = GFVariantData.get_option_value(source, key)
		if value is int:
			var position: int = value
			var minimum: int = 0 if key == "column_index" else 1
			if position >= minimum:
				target[key] = position
	for key: String in [
		"sheet_name",
		"sheet_path",
		"cell",
	]:
		var text: String = GFVariantData.get_option_string(source, key)
		if not text.is_empty():
			target[key] = text


## 生成单表 JSON 对象；schema 默认包含，两个索引字段仅在 include_indexes 为真时加入。
## [br]
## @api private
## [br]
func _make_table_export(
	table_resource: GFConfigTableResource,
	state: Dictionary,
	options: Dictionary
) -> Dictionary:
	var include_schema: bool = GFVariantData.get_option_bool(
		options,
		"include_schema",
		true
	)
	var include_indexes: bool = GFVariantData.get_option_bool(
		options,
		"include_indexes",
		false
	)
	var result: Dictionary = {
		"table_name": String(table_resource.get_table_key()),
		"metadata": _to_json_compatible(
			table_resource.metadata,
			state,
			0
		),
		"records": _to_json_compatible(
			table_resource.records,
			state,
			0
		),
	}
	if include_schema and table_resource.schema != null:
		result["schema"] = _to_json_compatible(
			table_resource.schema.describe(),
			state,
			0
		)
	if include_indexes:
		result["records_by_id"] = _to_json_compatible(
			table_resource.records_by_id,
			state,
			0
		)
		result["records_by_index"] = _to_json_compatible(
			table_resource.records_by_index,
			state,
			0
		)
	return result


## 组装单表物化失败结果，阶段固定为 target 且 table 与 ir 为空。
## [br]
## @api private
## [br]
func _make_table_failure(error_kind: String, message: Variant) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"phase": "target",
		"table": null,
		"ir": null,
		"error_kind": error_kind,
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 组装数据库物化失败结果及验证报告，并保留可选 IR 和已创建数据库。
## [br]
## @api private
## [br]
func _make_database_failure(
	error_kind: String,
	message: Variant,
	compilation_ir: GFConfigPipelineIR = null,
	database: GFConfigDatabaseResource = null
) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"phase": "target",
		"database": database,
		"report": GFConfigValidationReport.new().make_error_report(
			&"",
			error_kind,
			message
		),
		"ir": compilation_ir,
		"error_kind": error_kind,
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 组装 JSON 数据导出失败结果，data 返回空字典。
## [br]
## @api private
## [br]
func _make_export_failure(message: Variant) -> Dictionary:
	var message_report: Dictionary = { "success": false, "data": {}, }
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


## 初始化 JSON 转换状态及按绝对上限裁剪后的深度、节点和输出字节预算。
## [br]
## @api private
## [br]
func _make_json_state(options: Dictionary) -> Dictionary:
	return {
		"success": true,
		"error": "",
		"max_depth": _resolve_json_limit(
			options,
			"max_depth",
			_DEFAULT_MAX_JSON_DEPTH,
			_ABSOLUTE_MAX_JSON_DEPTH
		),
		"max_nodes": _resolve_json_limit(
			options,
			"max_nodes",
			_DEFAULT_MAX_JSON_NODES,
			_ABSOLUTE_MAX_JSON_NODES
		),
		"max_output_bytes": _resolve_json_limit(
			options,
			"max_output_bytes",
			_DEFAULT_MAX_JSON_OUTPUT_BYTES,
			_ABSOLUTE_MAX_JSON_OUTPUT_BYTES
		),
		"node_count": 0,
		"estimated_bytes": 0,
		"active_containers": [],
	}


## 在共享深度、节点和文本预算内投影受支持 Variant；向量与颜色使用带类型标记的有限分量，容器递归复制，失败通过共享状态与空值共同表达。
## [br]
## @api private
func _to_json_compatible(
	value: Variant,
	state: Dictionary,
	depth: int
) -> Variant:
	if not GFVariantData.get_option_bool(
		state,
		"success",
		true
	):
		return null
	if depth > GFVariantData.get_option_int(
		state,
		"max_depth",
		256
	):
		return _fail_json_export(
			state,
			GFDiagnosticMessage.create("config_pipeline.the_configuration_database_json_structure_exceeds_max_depth", "配置数据库 JSON 导出结构超过 max_depth。")
		)
	if not _reserve_json_nodes(state, 1):
		return null

	match typeof(value):
		TYPE_NIL:
			return null
		TYPE_BOOL:
			var bool_value: bool = value
			return bool_value
		TYPE_INT:
			var int_value: int = value
			return int_value
		TYPE_FLOAT:
			var float_value: float = value
			if is_nan(float_value) or is_inf(float_value):
				return _fail_json_export(
					state,
					GFDiagnosticMessage.create("config_pipeline.configuration_database_json_export_does_not_support_nan", "配置数据库 JSON 导出不支持 NaN 或 Inf。")
				)
			return float_value
		TYPE_STRING:
			var string_value: String = value
			if not _reserve_json_bytes(
				state,
				string_value.to_utf8_buffer().size()
			):
				return null
			return string_value
		TYPE_STRING_NAME:
			var string_name_value: StringName = value
			var string_name_text: String = String(string_name_value)
			if not _reserve_json_bytes(
				state,
				string_name_text.to_utf8_buffer().size()
			):
				return null
			return string_name_text
		TYPE_NODE_PATH:
			var node_path_value: NodePath = value
			var node_path_text: String = String(node_path_value)
			if not _reserve_json_bytes(
				state,
				node_path_text.to_utf8_buffer().size()
			):
				return null
			return node_path_text
		TYPE_VECTOR2:
			var vector_2: Vector2 = value
			if not _are_finite_floats([vector_2.x, vector_2.y]):
				return _fail_json_export(
					state,
					GFDiagnosticMessage.create("config_pipeline.configuration_database_json_export_does_not_support_a", "配置数据库 JSON 导出不支持包含 NaN 或 Inf 的 Vector2。")
				)
			return _make_json_variant(
				"Vector2",
				[vector_2.x, vector_2.y]
			)
		TYPE_VECTOR2I:
			var vector_2i: Vector2i = value
			return _make_json_variant(
				"Vector2i",
				[vector_2i.x, vector_2i.y]
			)
		TYPE_VECTOR3:
			var vector_3: Vector3 = value
			if not _are_finite_floats(
				[
					vector_3.x,
					vector_3.y,
					vector_3.z,
				]
			):
				return _fail_json_export(
					state,
					GFDiagnosticMessage.create("config_pipeline.json.vector3_nonfinite", "配置数据库 JSON 导出不支持包含 NaN 或 Inf 的 Vector3。")
				)
			return _make_json_variant(
				"Vector3",
				[
					vector_3.x,
					vector_3.y,
					vector_3.z,
				]
			)
		TYPE_VECTOR3I:
			var vector_3i: Vector3i = value
			return _make_json_variant(
				"Vector3i",
				[
					vector_3i.x,
					vector_3i.y,
					vector_3i.z,
				]
			)
		TYPE_COLOR:
			var color_value: Color = value
			if not _are_finite_floats(
				[
					color_value.r,
					color_value.g,
					color_value.b,
					color_value.a,
				]
			):
				return _fail_json_export(
					state,
					GFDiagnosticMessage.create("config_pipeline.json.color_nonfinite", "配置数据库 JSON 导出不支持包含 NaN 或 Inf 的 Color。")
				)
			return _make_json_variant(
				"Color",
				[
					color_value.r,
					color_value.g,
					color_value.b,
					color_value.a,
				]
			)
		TYPE_ARRAY:
			return _array_to_json_compatible(
				value,
				state,
				depth
			)
		TYPE_DICTIONARY:
			return _dictionary_to_json_compatible(
				value,
				state,
				depth
			)
		TYPE_PACKED_STRING_ARRAY:
			var packed_strings: PackedStringArray = value
			return _packed_string_array_to_json(packed_strings, state)
		TYPE_PACKED_INT32_ARRAY:
			var packed_int32: PackedInt32Array = value
			return _packed_int32_array_to_json(packed_int32, state)
		TYPE_PACKED_INT64_ARRAY:
			var packed_int64: PackedInt64Array = value
			return _packed_int64_array_to_json(packed_int64, state)
		TYPE_PACKED_FLOAT32_ARRAY:
			var packed_float32: PackedFloat32Array = value
			return _packed_float32_array_to_json(packed_float32, state)
		TYPE_PACKED_FLOAT64_ARRAY:
			var packed_float64: PackedFloat64Array = value
			return _packed_float64_array_to_json(packed_float64, state)

	return _fail_json_export(
		state,
		GFDiagnosticMessage.create(
			"config_pipeline.configuration_database_json_export_does_not_support_variant",
			"配置数据库 JSON 导出不支持 Variant 类型：%s。",
			[type_string(typeof(value))]
		)
	)


## 进入活动容器栈后以加一深度复制数组元素；子项失败时丢弃候选数组，并在所有已进入的退出路径弹出当前容器。
## [br]
## @api private
func _array_to_json_compatible(
	value: Variant,
	state: Dictionary,
	depth: int
) -> Array:
	var source: Array = GFVariantData.as_array(value)
	if not _enter_json_container(source, state):
		return []
	var result: Array = []
	for item: Variant in source:
		result.append(
			_to_json_compatible(
				item,
				state,
				depth + 1
			)
		)
		if not GFVariantData.get_option_bool(
			state,
			"success",
			true
		):
			_leave_json_container(state)
			return []
	_leave_json_container(state)
	return result


## 将允许的键转成 JSON 文本并递归复制值，文本键碰撞立即失败；成功或子项失败都恢复活动容器栈。
## [br]
## @api private
func _dictionary_to_json_compatible(
	value: Variant,
	state: Dictionary,
	depth: int
) -> Dictionary:
	var source: Dictionary = GFVariantData.as_dictionary(value)
	if not _enter_json_container(source, state):
		return {}
	var result: Dictionary = {}
	for key: Variant in source.keys():
		var key_text: String = _json_key_to_text(key, state)
		if not GFVariantData.get_option_bool(
			state,
			"success",
			true
		):
			_leave_json_container(state)
			return {}
		if result.has(key_text):
			var _failed_duplicate_key: Variant = _fail_json_export(
				state,
				GFDiagnosticMessage.create(
					"config_pipeline.duplicate_key_in_configuration_database_json_export",
					"配置数据库 JSON 导出遇到重复 JSON key：%s。",
					[key_text]
				)
			)
			_leave_json_container(state)
			return {}
		result[key_text] = _to_json_compatible(
			source[key],
			state,
			depth + 1
		)
		if not GFVariantData.get_option_bool(
			state,
			"success",
			true
		):
			_leave_json_container(state)
			return {}
	_leave_json_container(state)
	return result


## 将 String、StringName 或 int 字典键转成 JSON 文本键，并为字符串字节数记入预算。
## [br]
## @api private
## [br]
func _json_key_to_text(key: Variant, state: Dictionary) -> String:
	match typeof(key):
		TYPE_STRING:
			var string_key: String = key
			if not _reserve_json_bytes(
				state,
				string_key.to_utf8_buffer().size()
			):
				return ""
			return string_key
		TYPE_STRING_NAME:
			var string_name_key: StringName = key
			var string_name_text: String = String(string_name_key)
			if not _reserve_json_bytes(
				state,
				string_name_text.to_utf8_buffer().size()
			):
				return ""
			return string_name_text
		TYPE_INT:
			var int_key: int = key
			return str(int_key)
	var _failed_key_type: Variant = _fail_json_export(
		state,
		GFDiagnosticMessage.create(
			"config_pipeline.json.key_type_unsupported",
			"配置数据库 JSON 导出不支持 Dictionary key 类型：%s。",
			[type_string(typeof(key))]
		)
	)
	return ""


## 将 PackedStringArray 转成 Array，并分别预留节点数及每个字符串的 UTF-8 字节数。
## [br]
## @api private
## [br]
func _packed_string_array_to_json(values: PackedStringArray, state: Dictionary) -> Array:
	var result: Array = []
	if not _reserve_json_nodes(
		state,
		values.size()
	):
		return result
	for value: String in values:
		if not _reserve_json_bytes(
			state,
			value.to_utf8_buffer().size()
		):
			return []
		result.append(value)
	return result


## 预留与元素数相同的 JSON 节点预算后，将 PackedInt32Array 展开为 Array。
## [br]
## @api private
## [br]
func _packed_int32_array_to_json(values: PackedInt32Array, state: Dictionary) -> Array:
	var result: Array = []
	if not _reserve_json_nodes(
		state,
		values.size()
	):
		return result
	for value: int in values:
		result.append(value)
	return result


## 预留与元素数相同的 JSON 节点预算后，将 PackedInt64Array 展开为 Array。
## [br]
## @api private
## [br]
func _packed_int64_array_to_json(values: PackedInt64Array, state: Dictionary) -> Array:
	var result: Array = []
	if not _reserve_json_nodes(
		state,
		values.size()
	):
		return result
	for value: int in values:
		result.append(value)
	return result


## 预留与元素数相同的节点预算并展开 PackedFloat32Array；遇到 NaN 或 Inf 时失败。
## [br]
## @api private
## [br]
func _packed_float32_array_to_json(values: PackedFloat32Array, state: Dictionary) -> Array:
	var result: Array = []
	if not _reserve_json_nodes(
		state,
		values.size()
	):
		return result
	for value: float in values:
		if is_nan(value) or is_inf(value):
			var _failed_non_finite: Variant = _fail_json_export(
				state,
				GFDiagnosticMessage.create("config_pipeline.configuration_database_json_export_does_not_support_nan", "配置数据库 JSON 导出不支持 NaN 或 Inf。")
			)
			return []
		result.append(value)
	return result


## 预留与元素数相同的节点预算并展开 PackedFloat64Array；遇到 NaN 或 Inf 时失败。
## [br]
## @api private
## [br]
func _packed_float64_array_to_json(values: PackedFloat64Array, state: Dictionary) -> Array:
	var result: Array = []
	if not _reserve_json_nodes(
		state,
		values.size()
	):
		return result
	for value: float in values:
		if is_nan(value) or is_inf(value):
			var _failed_non_finite: Variant = _fail_json_export(
				state,
				GFDiagnosticMessage.create("config_pipeline.configuration_database_json_export_does_not_support_nan", "配置数据库 JSON 导出不支持 NaN 或 Inf。")
			)
			return []
		result.append(value)
	return result


## 使用内部类型键和值键包装一个 Variant 导出值。
## [br]
## @api private
## [br]
func _make_json_variant(type_name: String, variant_value: Variant) -> Dictionary:
	return { _JSON_VARIANT_TYPE_KEY: type_name, _JSON_VARIANT_VALUE_KEY: variant_value, }


## 仅检查数组中的 float 项；任何 NaN 或 Inf 都会使结果为 false。
## [br]
## @api private
## [br]
func _are_finite_floats(values: Array) -> bool:
	for value: Variant in values:
		if not (value is float):
			continue
		var float_value: float = value
		if is_nan(float_value) or is_inf(float_value):
			return false
	return true


## 读取整型 JSON 预算选项，并将其限制在 1 到绝对上限之间。
## [br]
## @api private
## [br]
func _resolve_json_limit(
	options: Dictionary,
	key: String,
	default_value: int,
	absolute_maximum: int
) -> int:
	var requested: int = GFVariantData.get_option_int(
		options,
		key,
		default_value
	)
	return clampi(
		requested,
		1,
		absolute_maximum
	)


## 为 JSON 状态预留节点数；负数或超出剩余预算时记录失败，否则递增 node_count。
## [br]
## @api private
## [br]
func _reserve_json_nodes(state: Dictionary, count: int) -> bool:
	if count < 0:
		var _invalid_count_failure: Variant = _fail_json_export(
			state,
			GFDiagnosticMessage.create("config_pipeline.invalid_node_count_in_the_configuration_database_json", "配置数据库 JSON 导出节点预算计数无效。")
		)
		return false
	var node_count: int = GFVariantData.get_option_int(state, "node_count")
	var max_nodes: int = GFVariantData.get_option_int(
		state,
		"max_nodes",
		_DEFAULT_MAX_JSON_NODES
	)
	if count > max_nodes - node_count:
		var _node_budget_failure: Variant = _fail_json_export(
			state,
			GFDiagnosticMessage.create("config_pipeline.the_configuration_database_json_structure_exceeds_max_nodes", "配置数据库 JSON 导出结构超过 max_nodes。")
		)
		return false
	state["node_count"] = node_count + count
	return true


## 为 JSON 状态预留估算字节数；负数或超出剩余预算时记录失败，否则递增 estimated_bytes。
## [br]
## @api private
## [br]
func _reserve_json_bytes(state: Dictionary, count: int) -> bool:
	var estimated_bytes: int = GFVariantData.get_option_int(state, "estimated_bytes")
	var max_output_bytes: int = GFVariantData.get_option_int(
		state,
		"max_output_bytes",
		_DEFAULT_MAX_JSON_OUTPUT_BYTES
	)
	if count < 0 or count > max_output_bytes - estimated_bytes:
		var _byte_budget_failure: Variant = _fail_json_export(
			state,
			GFDiagnosticMessage.create("config_pipeline.json.output_budget", "配置数据库 JSON 导出结构超过 max_output_bytes。")
		)
		return false
	state["estimated_bytes"] = estimated_bytes + count
	return true


## 把容器引用压入调用方准备的活动栈，用身份比较拒绝递归环但允许其他分支共享引用；栈类型错误写入导出失败。
## [br]
## @api private
func _enter_json_container(container: Variant, state: Dictionary) -> bool:
	var active_value: Variant = state.get("active_containers", [])
	if not active_value is Array:
		var _state_failure: Variant = _fail_json_export(
			state,
			GFDiagnosticMessage.create("config_pipeline.invalid_cycle_detection_state_during_configuration_database", "配置数据库 JSON 导出循环检测状态无效。")
		)
		return false
	var active_containers: Array = active_value
	for active_container: Variant in active_containers:
		if is_same(active_container, container):
			var _cycle_failure: Variant = _fail_json_export(
				state,
				GFDiagnosticMessage.create("config_pipeline.configuration_database_json_export_does_not_support_cyclic", "配置数据库 JSON 导出不支持循环 Array/Dictionary。")
			)
			return false
	active_containers.append(container)
	return true


## 弹出活动栈末项，与一次成功进入严格按 LIFO 配对；不按对象身份搜索，空栈或类型异常时不操作。
## [br]
## @api private
func _leave_json_container(state: Dictionary) -> void:
	var active_value: Variant = state.get("active_containers", [])
	if not active_value is Array:
		return
	var active_containers: Array = active_value
	if not active_containers.is_empty():
		var _removed_container: Variant = active_containers.pop_back()


## 仅在状态此前成功时写入首个失败标记和错误消息，并返回 null。
## [br]
## @api private
## [br]
func _fail_json_export(state: Dictionary, message: Variant) -> Variant:
	if GFVariantData.get_option_bool(
		state,
		"success",
		true
	):
		state["success"] = false
		GFDiagnosticMessage.set_field(
			state,
			"error",
			message
		)
	return null
