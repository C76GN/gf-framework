@tool

## GFConfigAccessGenerator: 生成静态导表访问器脚本。
##
## 默认生成结果只封装 provider 的 `get_record()` / `get_table()` 调用，
## 也可按 schema 字段声明生成可选记录包装类；生成器本身不规定项目表结构语义。
## 结构化字段只接纳正式 Schema/Column/TypeDefinition Resource，经同一类型编译器检查；
## Dictionary 或自定义 Object 声明仅支持既有非结构化列，不能导入 describe 报告。
## [br]
## @api public
## [br]
## @category tool_api
## [br]
## @since 3.17.0
## [br]
class_name GFConfigAccessGenerator
extends RefCounted


# --- 常量 ---

## 运行期标志使用可容纳异构字段的外层选项。
## [br]
## @api private
const _FIELDS = preload("gf_config_compiler_fields.gd")

## 生成产物目标路径解析器。
## [br]
## @api private
## [br]
const _GF_PROJECT_ARTIFACT_PATHS_SCRIPT = preload("res://addons/gf/kernel/core/gf_project_artifact_paths.gd")

## 默认生成输出路径。
## [br]
## @api public
## [br]
## @since 3.17.0
const DEFAULT_OUTPUT_PATH: String = _GF_PROJECT_ARTIFACT_PATHS_SCRIPT.CONFIG_ACCESS_OUTPUT_PATH

## 默认生成 class_name。
## [br]
## @api public
## [br]
## @since 3.17.0
const DEFAULT_CLASS_NAME: String = "GFConfigAccess"

## 默认 provider 获取表达式。
## [br]
## @api public
## [br]
## @since 3.17.0
const DEFAULT_PROVIDER_ACCESSOR: String = "null"

## 读取容错 schema、字段和选项值的内部访问脚本。
## [br]
## @api private
## [br]
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")

## 生成文本文件并构造产物报告的内部服务。
## [br]
## @api private
## [br]
const _GENERATED_ARTIFACT_REPORT_SCRIPT = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")

## 将正式类型编译结果发射为具有独立数据所有权的嵌套包装类。
## [br]
## @api private
const _STRUCTURED_ACCESS_EMITTER_SCRIPT = preload("res://addons/gf/tools/config_pipeline/gf_config_structured_access_emitter.gd")

## 生成 typed record 的基类名。
## [br]
## @api private
## [br]
const _RECORD_ACCESS_BASE_CLASS_NAME: String = "GFConfigRecordAccessBase"

## 未指定字段类型或类型无法映射时使用的规范类型名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_ANY: String = "any"

## 布尔字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_BOOL: String = "bool"

## 整数字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_INT: String = "int"

## 浮点数字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_FLOAT: String = "float"

## String 字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_STRING: String = "string"

## StringName 字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_STRING_NAME: String = "string_name"

## Vector2 字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_VECTOR2: String = "vector2"

## Vector2i 字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_VECTOR2I: String = "vector2i"

## Color 字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_COLOR: String = "color"

## Dictionary 字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_DICTIONARY: String = "dictionary"

## Array 字段类型的规范名。
## [br]
## @api private
## [br]
const _VALUE_TYPE_ARRAY: String = "array"


# --- 公共方法 ---

## 检查显式 GDScript 全局类型名可原样用于生成的 class_name 声明。
## [br]
## @api framework_internal
## [br]
## @param value: 项目指定的代码类型名。
## [br]
## @return 名称符合生成器标识符规则且未占用引擎内置类型名时为 true。
static func is_valid_global_class_name(value: String) -> bool:
	if (
		not _is_valid_identifier(value)
		or _is_gdscript_reserved_word(value)
		or ClassDB.class_exists(value)
		or Engine.has_singleton(value)
	):
		return false
	for type_id: int in range(TYPE_MAX):
		if type_string(type_id) == value:
			return false
	return value not in [
		"_",
		"Variant",
		"when",
		"namespace",
		"trait",
		"PI",
		"TAU",
		"INF",
		"NAN",
	]


## 声明本次导出使用的生成器、源码和实例配置，供清单追溯及交付核验。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @return 完整描述允许比较两次生成；返回空字典会重新生成。
## [br]
## @schema return: Dictionary。implementation_path:String 为独立源码或内部类的外层源码 URI；implementation_variant:String 区分同文件实现；implementation_version:int 为正整数；configuration_key:String 稳定表示影响输出的全部实例设置，无配置时为空；implementation_dependencies:Array[String] 或 PackedStringArray 列出额外输入文件，required_implementation_dependencies 同类型，列出缺失时禁止生成的文件。
func get_stage_descriptor() -> Dictionary:
	if get_script() != GFConfigAccessGenerator:
		return {}
	return {
		"implementation_path": "res://addons/gf/tools/config_pipeline/gf_config_access_generator.gd",
		"implementation_variant": "gdscript",
		"implementation_version": 2,
		"configuration_key": "",
		"implementation_dependencies": [],
	}


## 声明该输出将注册的 Godot 全局类名，供导出前校验。匿名脚本生成器应返回空数组。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param output_path: 此次访问器的最终输出路径。
## [br]
## @param access_class_name: 项目为目标指定的名称，可为空。
## [br]
## @return 该输出实际注册的类名。内置 GDScript 生成器为 .gd 输出声明一个类。
func get_global_class_names(output_path: String, access_class_name: String) -> PackedStringArray:
	return PackedStringArray([access_class_name]) if output_path.get_extension().to_lower() == "gd" else PackedStringArray()


## 返回适合输出语言的单行生成文件标记。项目可按输出扩展名选择注释语法。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param _output_path: 已规范化的访问器输出路径。
## [br]
## @return 用于生成文件和识别既有文件的非空单行前缀。
func get_artifact_marker(_output_path: String) -> String:
	return "# @generated_by gf.tool.config_pipeline"


## 返回此 GDScript 后端实际支持的源声明与生成表示。
##
## 结构包装是已接纳配置数据的类型投影，不代替运行时 schema 校验。
## 可空标量使用存在性查询及类型默认值；容器使用包装对象而非嵌套泛型声明。
## [br]
## @api public
## [br]
## @since 12.0.0
## [br]
## @return 每次调用新建的能力描述。
## [br]
## @schema return: Dictionary，包含 version、backend、structured_source_admission、legacy_dictionary_schemas、descriptor_import、kinds、struct_inheritance、containers、nullable_scalars、enum、polymorphism、ownership 和 runtime_validation。
static func get_capabilities() -> Dictionary:
	return {
		"version": 1,
		"backend": "gdscript",
		"structured_source_admission": "GFConfigTableSchema/GFConfigTableColumn/GFConfigTypeDefinition resources through GFConfigTypeCompiler",
		"legacy_dictionary_schemas": true,
		"descriptor_import": false,
		"kinds": [
			"scalar",
			"struct",
			"array",
			"map",
			"enum",
			"polymorphic",
		],
		"struct_inheritance": "generated extends",
		"containers": "named wrappers with typed element/value getters; untyped collection copies",
		"nullable_scalars": "has_field/is_null or container presence/null queries plus scalar defaults",
		"enum": "integer getters and named integer constants",
		"polymorphism": "tagged wrapper with nullable typed branch projections",
		"ownership": "record and structured wrapper snapshots; collection exports are deep copies; legacy get_value remains borrowed",
		"runtime_validation": false,
	}


## 根据 schema 列表生成访问器并写入文件。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param schemas: 带有 `table_name` 或 `table_key` 属性的 schema 列表。
## [br]
## @schema schemas: Array of Dictionary or Object schemas with table_name/table_key and optional metadata.
## [br]
## @param output_path: res:// 或 user:// 生成文件输出 URI。
## [br]
## @param overwrite_existing: 为 false 时目标已存在会返回 ERR_ALREADY_EXISTS。
## [br]
## @param access_class_name: 生成脚本的 class_name。
## [br]
## @param provider_accessor: 无显式 provider 参数时用于获取 provider 的表达式。
## [br]
## @param options: 可选生成选项，支持 method_name_style、constant_prefix、record_method_pattern、table_method_pattern、include_schema_comments、include_typed_records、typed_record_method_pattern、typed_record_class_suffix。
## [br]
## @schema options: Dictionary controlling method_name_style, constant_prefix, record_method_pattern, table_method_pattern, include_schema_comments, include_typed_records, typed_record_method_pattern, and typed_record_class_suffix.
## [br]
## @return: 未发生物理提交时返回原始错误码；物理提交已发生时返回 OK。需要区分后置失败时使用 generate_with_report() 并检查 written。
func generate(
	schemas: Array,
	output_path: String = DEFAULT_OUTPUT_PATH,
	overwrite_existing: bool = true,
	access_class_name: String = DEFAULT_CLASS_NAME,
	provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
	options: Dictionary = {}
) -> Error:
	var report: Dictionary = generate_with_report(
		schemas,
		output_path,
		access_class_name,
		provider_accessor,
		_merge_generation_save_options(options, overwrite_existing)
	)
	return _get_legacy_error_code(report)


## 根据 schema 列表生成访问器并返回生成产物报告。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param schemas: 带有 `table_name` 或 `table_key` 属性的 schema 列表。
## [br]
## @schema schemas: Array of Dictionary or Object schemas with table_name/table_key and optional metadata.
## [br]
## @param output_path: res:// 或 user:// 生成文件输出 URI；成功报告会返回规范化后的 URI。
## [br]
## @param access_class_name: 生成脚本的 class_name。
## [br]
## @param provider_accessor: 无显式 provider 参数时用于获取 provider 的表达式。
## [br]
## @param options: 可选生成与保存选项，支持 build_source 选项、overwrite_existing、dry_run、scan_filesystem 和 metadata。
## [br]
## @schema options: Dictionary，可包含 method_name_style、constant_prefix、record_method_pattern、table_method_pattern、include_schema_comments、include_typed_records、typed_record_method_pattern、typed_record_class_suffix、overwrite_existing、dry_run、scan_filesystem 和 metadata。
## [br]
## @return: 生成产物报告。
## [br]
## @schema return: Dictionary，包含 success、path、status、error_code、error、written、changed、dry_run、size_bytes、input_schema_count、emitted_schema_count、skipped_schema_count、issues 和 metadata。成功时另含 source_map 和 source_sha256。
func generate_with_report(
	schemas: Array,
	output_path: String = DEFAULT_OUTPUT_PATH,
	access_class_name: String = DEFAULT_CLASS_NAME,
	provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
	options: Dictionary = {}
) -> Dictionary:
	var source_result: Dictionary = build_checked_source(
		schemas,
		access_class_name,
		provider_accessor,
		options
	)
	if not GFVariantData.get_option_bool(source_result, "success"):
		var failure_report: Dictionary = _GENERATED_ARTIFACT_REPORT_SCRIPT.make_report(
			output_path,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_INVALID_DATA,
			GFDiagnosticMessage.get_field(
				source_result,
				"error",
				"访问器 schema 不完整。"
			),
			{ "dry_run": GFVariantData.get_option_bool(options, "dry_run"), "metadata": GFVariantData.get_option_dictionary(options, "metadata"), }
		)
		return _with_generation_counts(failure_report, source_result)
	var source: String = source_result.source
	var report: Dictionary = save_source_with_report(
		output_path,
		source,
		options
	)
	if report.get("success", false):
		report["source_map"] = source_result.source_map
		report["source_sha256"] = source.sha256_text()
	return _with_generation_counts(report, source_result)


## 根据 schema 列表生成源码与机器可读的完整性报告。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param schemas: 带有非空 table_name 或 table_key 的 schema 列表。
## [br]
## @schema schemas: Array of Dictionary or Object schemas with table_name/table_key and optional metadata.
## [br]
## @param access_class_name: 生成脚本的 class_name。
## [br]
## @param provider_accessor: 无显式 provider 参数时用于获取 provider 的表达式。
## [br]
## @param options: 访问器命名、注释与 typed record 生成选项。
## [br]
## @schema options: Dictionary controlling method_name_style, constant_prefix, record_method_pattern, table_method_pattern, include_schema_comments, include_typed_records, typed_record_method_pattern, and typed_record_class_suffix.
## [br]
## @return: 生成结果；success 仅在每个输入 schema 都已发射时为 true。
## [br]
## @schema return: Dictionary，包含 success、source、source_map（必填数组，无映射时返回空数组。各段按一基行号升序且不重叠，包含 first、last、table 和 field）、input_schema_count、emitted_schema_count、skipped_schema_count、issues 和 error。
func build_source_with_report(
	schemas: Array,
	access_class_name: String = DEFAULT_CLASS_NAME,
	provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
	options: Dictionary = {}
) -> Dictionary:
	var issues: Array[String] = []
	var bindings: Dictionary = {}
	var emitted_schema_count: int = 0
	for schema_index: int in range(schemas.size()):
		var table_name: String = _get_schema_table_name(schemas[schema_index])
		if table_name.is_empty():
			GFDiagnosticMessage.append_record(
				issues,
				bindings,
				GFDiagnosticMessage.create(
					"config_pipeline.schema_needs_a_nonempty_table_name_or_table",
					"Schema %d 缺少非空 table_name/table_key。",
					[schema_index]
				)
			)
			continue
		emitted_schema_count += 1
	var generation_options: Dictionary = _normalize_generation_options(options)
	var records: Array[Dictionary] = _collect_schema_records(schemas, generation_options)
	var emitter: _STRUCTURED_ACCESS_EMITTER_SCRIPT = _STRUCTURED_ACCESS_EMITTER_SCRIPT.new()
	var preparation: Dictionary = emitter.prepare(records, options)
	var prior_count: int = issues.size()
	var other_bindings: Dictionary = GFVariantData.get_option_dictionary(preparation, "issues_diagnostics")
	for index: String in other_bindings:
		bindings[str(prior_count + int(index))] = other_bindings[index]
	issues.append_array(GFVariantData.get_option_packed_string_array(preparation, "issues"))
	var success: bool = issues.is_empty()
	var source_map: Array[Dictionary] = []
	var result: Dictionary = {
		"source_map": source_map,
		"success": success,
		"source": (
			_emit_source(
				records,
				access_class_name,
				provider_accessor,
				generation_options,
				emitter,
				{ "spans": source_map }
			)
			if success
			else ""
		),
		"input_schema_count": schemas.size(),
		"emitted_schema_count": emitted_schema_count,
		"skipped_schema_count": schemas.size() - emitted_schema_count,
		"issues_diagnostics": bindings,
		"issues": PackedStringArray(issues),
		"error": "" if success else "; ".join(issues),
	}
	if (
		not success
		and issues.size() == 1
		and bindings.has("0")
	):
		GFDiagnosticMessage.set_field(
			result,
			"error",
			bindings["0"]
		)
	return result


## 根据 schema 列表生成访问器源码。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param schemas: 带有 `table_name` 或 `table_key` 属性的 schema 列表。
## [br]
## @schema schemas: Array of Dictionary or Object schemas with table_name/table_key and optional metadata.
## [br]
## @param access_class_name: 生成脚本的 class_name。
## [br]
## @param provider_accessor: 无显式 provider 参数时用于获取 provider 的表达式。
## [br]
## @param options: 可选生成选项。
## [br]
## @schema options: Dictionary controlling method_name_style, constant_prefix, record_method_pattern, table_method_pattern, include_schema_comments, include_typed_records, typed_record_method_pattern, and typed_record_class_suffix.
## [br]
## @return: GDScript 源码。非空但无法直接转为 ASCII 标识符的表名会使用稳定
## SHA-256 后缀；缺少 table_name/table_key 的输入不会出现在该便利方法的结果中。
## 结构化定义无效时返回空字符串；需要验证完整发射及原因时，使用 build_source_with_report()。
func build_source(
	schemas: Array,
	access_class_name: String = DEFAULT_CLASS_NAME,
	provider_accessor: String = DEFAULT_PROVIDER_ACCESSOR,
	options: Dictionary = {}
) -> String:
	var generation_options: Dictionary = _normalize_generation_options(options)
	var records: Array[Dictionary] = _collect_schema_records(schemas, generation_options)
	var emitter: _STRUCTURED_ACCESS_EMITTER_SCRIPT = _STRUCTURED_ACCESS_EMITTER_SCRIPT.new()
	var preparation: Dictionary = emitter.prepare(records, options)
	if not GFVariantData.get_option_bool(preparation, "ok"):
		return ""
	return _emit_source(
		records,
		access_class_name,
		provider_accessor,
		generation_options,
		emitter
	)


## 保存生成源码到指定路径。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param output_path: res:// 或 user:// 生成文件输出 URI。
## [br]
## @param source: GDScript 源码。
## [br]
## @param overwrite_existing: 为 false 时目标已存在会返回 ERR_ALREADY_EXISTS。
## [br]
## @return: 未发生物理提交时返回原始错误码；物理提交已发生时返回 OK。需要区分后置失败时使用 save_source_with_report() 并检查 written。
func save_source(
	output_path: String,
	source: String,
	overwrite_existing: bool = true
) -> Error:
	var report: Dictionary = save_source_with_report(
		output_path,
		source,
		{ "overwrite_existing": overwrite_existing, }
	)
	return _get_legacy_error_code(report)


## 保存生成源码到指定路径并返回生成产物报告。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param output_path: res:// 或 user:// 生成文件输出 URI；成功报告会返回规范化后的 URI。
## [br]
## @param source: GDScript 源码。
## [br]
## @param options: 保存选项，支持 overwrite_existing、dry_run、scan_filesystem 和 metadata。
## [br]
## @schema options: Dictionary，可包含 overwrite_existing、dry_run、scan_filesystem 和 metadata。
## [br]
## @return: 生成产物报告。
## [br]
## @schema return: Dictionary，包含 success、path、status、error_code、error、written、changed、dry_run、size_bytes 和 metadata。
func save_source_with_report(
	output_path: String,
	source: String,
	options: Dictionary = {}
) -> Dictionary:
	if _FIELDS.failed(options):
		return _GENERATED_ARTIFACT_REPORT_SCRIPT.make_report(
			output_path,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_INVALID_PARAMETER,
			options.error,
			{}
		)
	var save_options: Dictionary = _FIELDS.envelope(options)
	save_options["label"] = "GFConfigAccessGenerator"
	if not GFVariantData.get_option_bool(options, "dry_run") and not preload("gf_config_export_recovery.gd").find([output_path]).is_empty():
		return _GENERATED_ARTIFACT_REPORT_SCRIPT.make_report(
			output_path,
			_GENERATED_ARTIFACT_REPORT_SCRIPT.STATUS_FAILED,
			ERR_BUSY,
			"export_recovery_required",
			save_options
		)
	return _GENERATED_ARTIFACT_REPORT_SCRIPT.save_text(
		output_path,
		source,
		save_options
	)


## 根据生成时的行映射反查表和字段。拒绝修改过的源码或多个同名来源，不猜测公共帮助方法的归属。
## [br]
## @api public
## [br]
## @since unreleased
## [br]
## @param report: build_source_with_report、generate_with_report 或 GFConfigPipeline.generate_access 的成功结果。
## [br]
## @schema report: Dictionary，含 success、source_map、可选 source_line_offset 和 source 或 source_sha256。行段不含文件头，查询自动应用偏移。
## [br]
## @param source: 出错时的实际脚本文本，使用 LF 换行。
## [br]
## @param line: 从 1 开始的脚本行号。
## [br]
## @param sources: 同一构建使用的有效表来源。
## [br]
## @schema sources: Array[GFConfigPipelineTableSource]，含解析工作表所需的 parse_options。
## [br]
## @return 仅返回来源中显式配置的工作表选择器。未指定 sheet_index 时该值为 null。实际页签位置由 GFConfigPipeline.trace_access_line() 从构建证据解析。字段为空表示表级定位。
## [br]
## @schema return: Dictionary，含 ok、status，成功含 table、field、source_path、sheet_name、sheet_names、sheet_index、header_row。
static func trace_source_line(
	report: Dictionary,
	source: String,
	line: int,
	sources: Array[GFConfigPipelineTableSource]
) -> Dictionary:
	if (
		not report.get("success", false)
		or source.is_empty()
		or not report.get("source_map") is Array
	):
		return { "ok": false, "status": &"unavailable" }
	if report.get("source") != source and report.get("source_sha256") != source.sha256_text():
		return { "ok": false, "status": &"stale" }
	if line < 1 or source.get_slice(
		"\n",
		line - 1
	).strip_edges().is_empty():
		return { "ok": false, "status": &"unmapped" }
	var row: int = line - GFVariantData.get_option_int(report, "source_line_offset")
	var spans: Array = report.source_map
	var low: int = 0
	var high: int = spans.size()
	while low < high:
		var middle: int = (low + high) >> 1
		var span: Dictionary = spans[middle]
		if row < span.first:
			high = middle
			continue
		if row > span.last:
			low = middle + 1
			continue
		var found: GFConfigPipelineTableSource = null
		for candidate: GFConfigPipelineTableSource in sources:
			if candidate != null and String(candidate.get_table_key()) == span.table:
				if found != null:
					return { "ok": false, "status": &"ambiguous" }
				found = candidate
		if found == null:
			return { "ok": false, "status": &"missing_source" }
		return {
			"ok": true,
			"status": &"mapped",
			"table": span.table,
			"field": span.field,
			"source_path": found.source_path,
			"sheet_name": found.parse_options.get("sheet_name", ""),
			"sheet_names": GFVariantData.get_option_array(found.parse_options, "sheet_names").duplicate(),
			"sheet_index": found.parse_options.get("sheet_index"),
			"header_row": found.parse_options.get("header_row"),
		}
	return { "ok": false, "status": &"unmapped" }


# --- 框架内部方法 ---

## 两种写入入口统一在触碰目标文件前验证扩展生成器的成功报告。
## [br]
## @api framework_internal
## [br]
## @since unreleased
## [br]
## @param schemas: 本次生成的表。
## [br]
## @schema schemas: Array，元素为带 table_name 或 table_key 的字典或对象。
## [br]
## @param access_class_name: 访问器类名。
## [br]
## @param provider_accessor: 数据源表达式。
## [br]
## @param options: 生成选项。
## [br]
## @schema options: Dictionary，与 build_source_with_report 的生成选项相同。
## [br]
## @return 与 build_source_with_report 同结构，报告无效时标记失败。
## [br]
## @schema return: Dictionary，含 success、input_schema_count、emitted_schema_count、skipped_schema_count、issues 和 error，成功时含 source 和 source_map。
func build_checked_source(
	schemas: Array,
	access_class_name: String,
	provider_accessor: String,
	options: Dictionary
) -> Dictionary:
	var result: Dictionary = build_source_with_report(
		schemas,
		access_class_name,
		provider_accessor,
		options
	)
	if result.get("success") is bool and not result.success:
		return result
	if _valid_source_report(
		result,
		schemas.size()
	):
		# 扩展可以保留原报告并在保存时修改它，提前隔离写入所需的字段。
		var checked: Dictionary = result.duplicate()
		var source_map: Array = result.source_map
		checked.source_map = source_map.duplicate(true)
		return checked
	var failure: Dictionary = {
		"success": false,
		"input_schema_count": schemas.size(),
		"emitted_schema_count": 0,
		"skipped_schema_count": schemas.size(),
		"issues": PackedStringArray(),
	}
	GFDiagnosticMessage.set_field(
		failure,
		"error",
		GFDiagnosticMessage.create("config_pipeline.invalid_generator_report", "访问器生成报告无效，请检查源码、表数量和行映射。")
	)
	return failure


# --- 私有/辅助方法 ---

## 反查依赖有序、互不重叠的闭区间。空数组表示生成器不提供行映射。
## [br]
## @api private
static func _valid_source_report(report: Dictionary, count: int) -> bool:
	if (
		not report.get("success") is bool
		or not report.success
		or not report.get("source") is String
		or report.source == ""
		or not report.get("source_map") is Array
		or not report.get("input_schema_count") is int
		or report.input_schema_count != count
		or not report.get("emitted_schema_count") is int
		or report.emitted_schema_count != count
		or not report.get("skipped_schema_count") is int
		or report.skipped_schema_count != 0
	):
		return false
	var source: String = report.source
	var line_count: int = source.count("\n") + (0 if source.ends_with("\n") else 1)
	var previous: int = 0
	for item: Variant in report.source_map:
		if not item is Dictionary:
			return false
		var span: Dictionary = item
		if (
			not span.get("first") is int
			or not span.get("last") is int
			or span.first <= previous
			or span.last < span.first
			or span.last > line_count
			or not span.get("table") is String
			or span.table == ""
			or not span.get("field") is String
		):
			return false
		previous = span.last
	return true


## 将本次已接纳的列计划发射一次，避免报告入口重新编译类型图。
## [br]
## @api private
func _emit_source(
	records: Array[Dictionary],
	access_class_name: String,
	provider_accessor: String,
	generation_options: Dictionary,
	emitter: _STRUCTURED_ACCESS_EMITTER_SCRIPT,
	source_map: Dictionary = {}
) -> String:
	var safe_access_class_name: String = _sanitize_class_name(access_class_name, DEFAULT_CLASS_NAME)
	var builder: GFSourceBuilder = GFSourceBuilder.new()
	builder.doc("%s: 自动生成的静态导表访问器。" % safe_access_class_name)
	builder.doc()
	builder.doc("该文件由 GFConfigAccessGenerator 生成，可以提交到版本库；请不要手动编辑。")
	builder.line("class_name %s" % safe_access_class_name)
	builder.line("extends RefCounted")
	builder.blank(2)
	builder.section("常量")
	for record: Dictionary in records:
		var start: int = builder.get_line_count() + 1
		builder.line(
			"const %s: StringName = &\"%s\""
			% [_GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "constant_name"), _escape_string(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "table_name")),]
		)
		_map_lines(
			source_map,
			record,
			start,
			builder.get_line_count()
		)

	builder.blank(2)
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		generation_options,
		"include_typed_records",
		false
	):
		_append_typed_record_classes(
			builder,
			records,
			emitter,
			source_map
		)
		builder.blank()
	builder.section("公共方法")
	var used_methods: Dictionary = {}
	for record: Dictionary in records:
		var start: int = builder.get_line_count() + 1
		_append_table_accessors(
			builder,
			record,
			used_methods,
			generation_options
		)
		_map_lines(
			source_map,
			record,
			start,
			builder.get_line_count()
		)

	builder.blank()
	builder.section("私有/辅助方法")
	builder.line("static func _provider_or_null(provider: Variant = null) -> Variant:")
	builder.indent()
	builder.line("if provider != null:")
	builder.indent()
	builder.line("return provider")
	builder.dedent()
	builder.line("return %s" % provider_accessor)
	builder.dedent()
	builder.blank(2)
	builder.line("static func _get_provider_record(provider: Variant, table_name: StringName, id: Variant) -> Variant:")
	builder.indent()
	builder.line("var resolved_provider: Variant = _provider_or_null(provider)")
	builder.line("if not (resolved_provider is Object):")
	builder.indent()
	builder.line("return null")
	builder.dedent()
	builder.line("var provider_object: Object = resolved_provider")
	builder.line("if not provider_object.has_method(\"get_record\"):")
	builder.indent()
	builder.line("return null")
	builder.dedent()
	builder.line("return provider_object.call(\"get_record\", table_name, id)")
	builder.dedent()
	builder.blank(2)
	builder.line("static func _get_provider_table(provider: Variant, table_name: StringName) -> Variant:")
	builder.indent()
	builder.line("var resolved_provider: Variant = _provider_or_null(provider)")
	builder.line("if not (resolved_provider is Object):")
	builder.indent()
	builder.line("return null")
	builder.dedent()
	builder.line("var provider_object: Object = resolved_provider")
	builder.line("if not provider_object.has_method(\"get_table\"):")
	builder.indent()
	builder.line("return null")
	builder.dedent()
	builder.line("return provider_object.call(\"get_table\", table_name)")
	builder.dedent()
	return builder.build()


## 已写入报告映射为 OK，否则委托生成产物报告服务解析 Error。
## [br]
## @api private
## [br]
func _get_legacy_error_code(report: Dictionary) -> Error:
	if GFVariantData.get_option_bool(
		report,
		"written",
		false
	):
		return OK
	return _GENERATED_ARTIFACT_REPORT_SCRIPT.get_error_code(report)


## 在 options 的 duplicate(true) 结果中覆盖 overwrite_existing。
## [br]
## @api private
## [br]
func _merge_generation_save_options(options: Dictionary, overwrite_existing: bool) -> Dictionary:
	if _FIELDS.failed(options):
		return options
	var save_options: Dictionary = _FIELDS.envelope(options)
	save_options["overwrite_existing"] = overwrite_existing
	return save_options


## 跳过无表名 schema，按表名排序后分配常量名与记录类名后缀以消除冲突；收集列及注释形成稳定的代码生成输入。
## [br]
## @api private
func _collect_schema_records(schemas: Array, options: Dictionary) -> Array[Dictionary]:
	var raw_records: Array[Dictionary] = []
	for schema_variant: Variant in schemas:
		var table_name: String = _get_schema_table_name(schema_variant)
		if table_name.is_empty():
			continue

		var table_identifier: String = _sanitize_identifier(table_name)
		if table_identifier.is_empty():
			table_identifier = _make_fallback_table_identifier(table_name)

		var metadata: Dictionary = _get_schema_metadata(schema_variant)
		raw_records.append(
			{
				"table_name": table_name,
				"table_identifier": table_identifier,
				"columns": _collect_column_records(schema_variant),
				"source_schema": schema_variant,
				"source_columns": _get_schema_columns_value(schema_variant),
				"comment": _get_schema_comment(metadata),
			}
		)

	raw_records.sort_custom(
		func(left: Dictionary, right: Dictionary) -> bool:
			return (_GF_VARIANT_ACCESS_SCRIPT.get_option_string(left, "table_name") < _GF_VARIANT_ACCESS_SCRIPT.get_option_string(right, "table_name"))
	)

	var records: Array[Dictionary] = []
	var used_constant_names: Dictionary = {}
	var used_record_class_names: Dictionary = { _RECORD_ACCESS_BASE_CLASS_NAME: true, }
	for raw_record: Dictionary in raw_records:
		var record_identifier: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(raw_record, "table_identifier")
		var class_suffix: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			options,
			"typed_record_class_suffix",
			"Record"
		)
		var method_prefix: String = _format_identifier(
			record_identifier,
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				options,
				"method_name_style",
				"snake"
			)
		)
		var constant_name: String = _make_unique_name(
			"%s%s"
			% [_GF_VARIANT_ACCESS_SCRIPT.get_option_string(options, "constant_prefix"), _to_constant_name(record_identifier),],
			used_constant_names
		)
		var record_class_name: String = _make_unique_name(
			_sanitize_class_name(
				"%s%s"
				% [_to_pascal_case(record_identifier), class_suffix],
				"ConfigRecord"
			),
			used_record_class_names
		)
		records.append(
			{
				"table_name": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(raw_record, "table_name"),
				"method_prefix": method_prefix,
				"constant_name": constant_name,
				"typed_record_class_name": record_class_name,
				"columns": _GF_VARIANT_ACCESS_SCRIPT.get_option_array(raw_record, "columns"),
				"source_schema": raw_record["source_schema"],
				"source_columns": raw_record["source_columns"],
				"comment": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(raw_record, "comment"),
			}
		)
	return records


## 用 source_result 中的输入/输出/跳过数量和 issues 补充报告副本。
## [br]
## @api private
## [br]
func _with_generation_counts(report: Dictionary, source_result: Dictionary) -> Dictionary:
	var result: Dictionary = report.duplicate(true)
	result["input_schema_count"] = GFVariantData.get_option_int(source_result, "input_schema_count")
	result["emitted_schema_count"] = GFVariantData.get_option_int(source_result, "emitted_schema_count")
	result["skipped_schema_count"] = GFVariantData.get_option_int(source_result, "skipped_schema_count")
	result["issues"] = GFVariantData.get_option_packed_string_array(source_result, "issues")
	result["issues_diagnostics"] = GFVariantData.get_option_dictionary(source_result, "issues_diagnostics").duplicate(true)
	return result


## 当表名不能产生标识符时，以其 SHA-256 前 12 位构造 table_ 前缀标识符。
## [br]
## @api private
## [br]
func _make_fallback_table_identifier(table_name: String) -> String:
	return "table_%s" % table_name.sha256_text().substr(0, 12)


## 在共享方法名集合中分配唯一名称，生成读取单条和整表的静态入口；启用类型包装时追加把字典结果交给记录类的访问器。
## [br]
## @api private
func _append_table_accessors(
	builder: GFSourceBuilder,
	record: Dictionary,
	used_methods: Dictionary,
	options: Dictionary
) -> void:
	var method_prefix: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "method_prefix")
	var constant_name: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "constant_name")
	var record_method: String = _make_unique_name(
		_format_method_pattern(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				options,
				"record_method_pattern",
				"get_{table}_record"
			),
			method_prefix
		),
		used_methods
	)
	var table_method: String = _make_unique_name(
		_format_method_pattern(
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				options,
				"table_method_pattern",
				"get_{table}_table"
			),
			method_prefix
		),
		used_methods
	)
	var include_typed_records: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"include_typed_records",
		false
	)
	var typed_record_method: String = ""
	if include_typed_records:
		typed_record_method = _make_unique_name(
			_format_method_pattern(
				_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
					options,
					"typed_record_method_pattern",
					"get_{table}_typed_record"
				),
				method_prefix
			),
			used_methods
		)

	var comment: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "comment")
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"include_schema_comments",
		true
	) and not comment.is_empty():
		builder.doc(comment)
	builder.doc("获取 `%s` 表中的单条记录。" % _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "table_name"))
	builder.line("static func %s(id: Variant, provider: Variant = null) -> Variant:" % record_method)
	builder.indent()
	builder.line("return _get_provider_record(provider, %s, id)" % constant_name)
	builder.dedent()
	builder.blank(2)
	builder.doc("获取 `%s` 整张表数据。" % _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "table_name"))
	builder.line("static func %s(provider: Variant = null) -> Variant:" % table_method)
	builder.indent()
	builder.line("return _get_provider_table(provider, %s)" % constant_name)
	builder.dedent()
	builder.blank(2)
	if include_typed_records:
		var class_name_value: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "typed_record_class_name")
		builder.doc("获取 `%s` 表中的单条记录包装；记录不存在或不是 Dictionary 时返回 null。" % _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "table_name"))
		builder.line(
			"static func %s(id: Variant, provider: Variant = null) -> %s:"
			% [typed_record_method, class_name_value]
		)
		builder.indent()
		builder.line(
			"return %s.from_variant(_get_provider_record(provider, %s, id))"
			% [class_name_value, constant_name]
		)
		builder.dedent()
		builder.blank(2)


## 先输出记录包装基类，再按已排序的记录描述输出各表包装类；类名冲突已在收集阶段解决。
## [br]
## @api private
func _append_typed_record_classes(
	builder: GFSourceBuilder,
	records: Array[Dictionary],
	emitter: _STRUCTURED_ACCESS_EMITTER_SCRIPT,
	source_map: Dictionary
) -> void:
	builder.section("内部类")
	_append_typed_record_base_class(builder)
	emitter.append_classes(builder)
	for record: Dictionary in records:
		_append_typed_record_class(
			builder,
			record,
			emitter,
			source_map
		)


## 输出独立记录基类及带默认值的标量、向量和容器读取帮助方法；容器 getter 深复制容器，通用值读取仍返回存储值引用。
## [br]
## @api private
func _append_typed_record_base_class(builder: GFSourceBuilder) -> void:
	builder.doc("配置记录包装基类。")
	builder.line("class %s:" % _RECORD_ACCESS_BASE_CLASS_NAME)
	builder.indent()
	builder.line("extends RefCounted")
	builder.blank()
	builder.line("var data: Dictionary = {}")
	builder.blank(2)
	builder.line("func has_field(field_name: StringName) -> bool:")
	builder.indent()
	builder.line("return data.has(field_name) or data.has(String(field_name))")
	builder.dedent()
	builder.blank(2)
	builder.line("func is_null(field_name: StringName) -> bool:")
	builder.indent()
	builder.line("return get_value(field_name) == null")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_value(field_name: StringName, default_value: Variant = null) -> Variant:")
	builder.indent()
	builder.line("return _get_dictionary_value(data, field_name, default_value)")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_bool(field_name: StringName, default_value: bool = false) -> bool:")
	builder.indent()
	builder.line("var value: Variant = get_value(field_name, default_value)")
	builder.line("if value is bool:")
	builder.indent()
	builder.line("var bool_value: bool = value")
	builder.line("return bool_value")
	builder.dedent()
	builder.line("if value is int:")
	builder.indent()
	builder.line("var int_value: int = value")
	builder.line("return int_value != 0")
	builder.dedent()
	builder.line("if value is float:")
	builder.indent()
	builder.line("var float_value: float = value")
	builder.line("return not is_zero_approx(float_value)")
	builder.dedent()
	builder.line("if value is String or value is StringName:")
	builder.indent()
	builder.line("var text: String = str(value).strip_edges().to_lower()")
	builder.line("if text == \"true\" or text == \"1\" or text == \"yes\" or text == \"on\":")
	builder.indent()
	builder.line("return true")
	builder.dedent()
	builder.line("if text == \"false\" or text == \"0\" or text == \"no\" or text == \"off\":")
	builder.indent()
	builder.line("return false")
	builder.dedent()
	builder.dedent()
	builder.line("return default_value")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_int(field_name: StringName, default_value: int = 0) -> int:")
	builder.indent()
	builder.line("return _to_int(get_value(field_name, default_value), default_value)")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_float(field_name: StringName, default_value: float = 0.0) -> float:")
	builder.indent()
	builder.line("return _to_float(get_value(field_name, default_value), default_value)")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_string(field_name: StringName, default_value: String = \"\") -> String:")
	builder.indent()
	builder.line("var value: Variant = get_value(field_name, default_value)")
	builder.line("if value is String:")
	builder.indent()
	builder.line("var text_value: String = value")
	builder.line("return text_value")
	builder.dedent()
	builder.line("if value is StringName:")
	builder.indent()
	builder.line("var name_value: StringName = value")
	builder.line("return String(name_value)")
	builder.dedent()
	builder.line("if value == null:")
	builder.indent()
	builder.line("return default_value")
	builder.dedent()
	builder.line("return str(value)")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_string_name(field_name: StringName, default_value: StringName = &\"\") -> StringName:")
	builder.indent()
	builder.line("var value: Variant = get_value(field_name, default_value)")
	builder.line("if value is StringName:")
	builder.indent()
	builder.line("var name_value: StringName = value")
	builder.line("return name_value")
	builder.dedent()
	builder.line("if value is String:")
	builder.indent()
	builder.line("var text_value: String = value")
	builder.line("return StringName(text_value)")
	builder.dedent()
	builder.line("return default_value")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_vector2(field_name: StringName, default_value: Vector2 = Vector2.ZERO) -> Vector2:")
	builder.indent()
	builder.line("var value: Variant = get_value(field_name, default_value)")
	builder.line("if value is Vector2:")
	builder.indent()
	builder.line("var vector_value: Vector2 = value")
	builder.line("return vector_value")
	builder.dedent()
	builder.line("if value is Vector2i:")
	builder.indent()
	builder.line("var vector_2i_value: Vector2i = value")
	builder.line("return Vector2(vector_2i_value.x, vector_2i_value.y)")
	builder.dedent()
	builder.line("if value is Dictionary:")
	builder.indent()
	builder.line("var dictionary_value: Dictionary = value")
	builder.line("return Vector2(")
	builder.indent()
	builder.line("_get_dictionary_float(dictionary_value, \"x\", default_value.x),")
	builder.line("_get_dictionary_float(dictionary_value, \"y\", default_value.y)")
	builder.dedent()
	builder.line(")")
	builder.dedent()
	builder.line("if value is Array:")
	builder.indent()
	builder.line("var array_value: Array = value")
	builder.line("if array_value.size() >= 2:")
	builder.indent()
	builder.line("return Vector2(_to_float(array_value[0], default_value.x), _to_float(array_value[1], default_value.y))")
	builder.dedent()
	builder.dedent()
	builder.line("return default_value")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_vector2i(field_name: StringName, default_value: Vector2i = Vector2i.ZERO) -> Vector2i:")
	builder.indent()
	builder.line("var value: Variant = get_value(field_name, default_value)")
	builder.line("if value is Vector2i:")
	builder.indent()
	builder.line("var vector_2i_value: Vector2i = value")
	builder.line("return vector_2i_value")
	builder.dedent()
	builder.line("if value is Vector2:")
	builder.indent()
	builder.line("var vector_value: Vector2 = value")
	builder.line("return Vector2i(roundi(vector_value.x), roundi(vector_value.y))")
	builder.dedent()
	builder.line("if value is Dictionary:")
	builder.indent()
	builder.line("var dictionary_value: Dictionary = value")
	builder.line("return Vector2i(")
	builder.indent()
	builder.line("_get_dictionary_int(dictionary_value, \"x\", default_value.x),")
	builder.line("_get_dictionary_int(dictionary_value, \"y\", default_value.y)")
	builder.dedent()
	builder.line(")")
	builder.dedent()
	builder.line("if value is Array:")
	builder.indent()
	builder.line("var array_value: Array = value")
	builder.line("if array_value.size() >= 2:")
	builder.indent()
	builder.line("return Vector2i(_to_int(array_value[0], default_value.x), _to_int(array_value[1], default_value.y))")
	builder.dedent()
	builder.dedent()
	builder.line("return default_value")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_color(field_name: StringName, default_value: Color = Color.WHITE) -> Color:")
	builder.indent()
	builder.line("var value: Variant = get_value(field_name, default_value)")
	builder.line("if value is Color:")
	builder.indent()
	builder.line("var color_value: Color = value")
	builder.line("return color_value")
	builder.dedent()
	builder.line("if value is Dictionary:")
	builder.indent()
	builder.line("var dictionary_value: Dictionary = value")
	builder.line("return Color(")
	builder.indent()
	builder.line("_get_dictionary_float(dictionary_value, \"r\", default_value.r),")
	builder.line("_get_dictionary_float(dictionary_value, \"g\", default_value.g),")
	builder.line("_get_dictionary_float(dictionary_value, \"b\", default_value.b),")
	builder.line("_get_dictionary_float(dictionary_value, \"a\", default_value.a)")
	builder.dedent()
	builder.line(")")
	builder.dedent()
	builder.line("if value is Array:")
	builder.indent()
	builder.line("var array_value: Array = value")
	builder.line("if array_value.size() >= 3:")
	builder.indent()
	builder.line("var alpha: float = _to_float(array_value[3], default_value.a) if array_value.size() >= 4 else default_value.a")
	builder.line("return Color(")
	builder.indent()
	builder.line("_to_float(array_value[0], default_value.r),")
	builder.line("_to_float(array_value[1], default_value.g),")
	builder.line("_to_float(array_value[2], default_value.b),")
	builder.line("alpha")
	builder.dedent()
	builder.line(")")
	builder.dedent()
	builder.dedent()
	builder.line("if value is String or value is StringName:")
	builder.indent()
	builder.line("var text: String = str(value).strip_edges()")
	builder.line("if not text.is_empty():")
	builder.indent()
	builder.line("return Color(text)")
	builder.dedent()
	builder.dedent()
	builder.line("return default_value")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_dictionary(field_name: StringName, default_value: Dictionary = {}) -> Dictionary:")
	builder.indent()
	builder.line("var value: Variant = get_value(field_name, default_value)")
	builder.line("if value is Dictionary:")
	builder.indent()
	builder.line("var dictionary_value: Dictionary = value")
	builder.line("return dictionary_value.duplicate(true)")
	builder.dedent()
	builder.line("return default_value.duplicate(true)")
	builder.dedent()
	builder.blank(2)
	builder.line("func get_array(field_name: StringName, default_value: Array = []) -> Array:")
	builder.indent()
	builder.line("var value: Variant = get_value(field_name, default_value)")
	builder.line("if value is Array:")
	builder.indent()
	builder.line("var array_value: Array = value")
	builder.line("return array_value.duplicate(true)")
	builder.dedent()
	builder.line("return default_value.duplicate(true)")
	builder.dedent()
	builder.blank(2)
	builder.line("func _get_dictionary_value(source: Dictionary, key: Variant, default_value: Variant = null) -> Variant:")
	builder.indent()
	builder.line("if source.has(key):")
	builder.indent()
	builder.line("return source[key]")
	builder.dedent()
	builder.line("if key is StringName:")
	builder.indent()
	builder.line("var key_name: StringName = key")
	builder.line("var text_key: String = String(key_name)")
	builder.line("if source.has(text_key):")
	builder.indent()
	builder.line("return source[text_key]")
	builder.dedent()
	builder.dedent()
	builder.line("elif key is String:")
	builder.indent()
	builder.line("var key_text: String = key")
	builder.line("var name_key: StringName = StringName(key_text)")
	builder.line("if source.has(name_key):")
	builder.indent()
	builder.line("return source[name_key]")
	builder.dedent()
	builder.dedent()
	builder.line("return default_value")
	builder.dedent()
	builder.blank(2)
	builder.line("func _get_dictionary_float(source: Dictionary, key: Variant, default_value: float = 0.0) -> float:")
	builder.indent()
	builder.line("return _to_float(_get_dictionary_value(source, key, default_value), default_value)")
	builder.dedent()
	builder.blank(2)
	builder.line("func _get_dictionary_int(source: Dictionary, key: Variant, default_value: int = 0) -> int:")
	builder.indent()
	builder.line("return _to_int(_get_dictionary_value(source, key, default_value), default_value)")
	builder.dedent()
	builder.blank(2)
	builder.line("func _to_int(value: Variant, default_value: int = 0) -> int:")
	builder.indent()
	builder.line("if value is int:")
	builder.indent()
	builder.line("var int_value: int = value")
	builder.line("return int_value")
	builder.dedent()
	builder.line("if value is bool:")
	builder.indent()
	builder.line("var bool_value: bool = value")
	builder.line("return 1 if bool_value else 0")
	builder.dedent()
	builder.line("if value is float:")
	builder.indent()
	builder.line("var float_value: float = value")
	builder.line("return int(float_value)")
	builder.dedent()
	builder.line("if value is String or value is StringName:")
	builder.indent()
	builder.line("var text: String = str(value).strip_edges()")
	builder.line("if text.is_valid_int():")
	builder.indent()
	builder.line("return text.to_int()")
	builder.dedent()
	builder.dedent()
	builder.line("return default_value")
	builder.dedent()
	builder.blank(2)
	builder.line("func _to_float(value: Variant, default_value: float = 0.0) -> float:")
	builder.indent()
	builder.line("if value is float:")
	builder.indent()
	builder.line("var float_value: float = value")
	builder.line("return float_value if not is_nan(float_value) and not is_inf(float_value) else default_value")
	builder.dedent()
	builder.line("if value is int:")
	builder.indent()
	builder.line("var int_value: int = value")
	builder.line("return float(int_value)")
	builder.dedent()
	builder.line("if value is bool:")
	builder.indent()
	builder.line("var bool_value: bool = value")
	builder.line("return 1.0 if bool_value else 0.0")
	builder.dedent()
	builder.line("if value is String or value is StringName:")
	builder.indent()
	builder.line("var text: String = str(value).strip_edges()")
	builder.line("if text.is_valid_float():")
	builder.indent()
	builder.line("return text.to_float()")
	builder.dedent()
	builder.dedent()
	builder.line("return default_value")
	builder.dedent()
	builder.dedent()
	builder.blank(2)


## 输出继承公共包装基类的单表类；from_variant 只接受字典并深复制其容器，再按已准入列描述追加 getter。
## [br]
## @api private
func _append_typed_record_class(
	builder: GFSourceBuilder,
	record: Dictionary,
	emitter: _STRUCTURED_ACCESS_EMITTER_SCRIPT,
	source_map: Dictionary
) -> void:
	var class_name_value: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "typed_record_class_name")
	var start: int = builder.get_line_count() + 1
	builder.doc("%s 表记录包装。" % _GF_VARIANT_ACCESS_SCRIPT.get_option_string(record, "table_name"))
	builder.line("class %s:" % class_name_value)
	builder.indent()
	builder.line("extends %s" % _RECORD_ACCESS_BASE_CLASS_NAME)
	builder.blank(2)
	builder.line("static func from_variant(value: Variant) -> %s:" % class_name_value)
	builder.indent()
	builder.line("if not (value is Dictionary):")
	builder.indent()
	builder.line("return null")
	builder.dedent()
	builder.line(
		"var record: %s = %s.new()"
		% [class_name_value, class_name_value]
	)
	builder.line("var dictionary_value: Dictionary = value")
	builder.line("record.data = dictionary_value.duplicate(true)")
	builder.line("return record")
	builder.dedent()
	_map_lines(
		source_map,
		record,
		start,
		builder.get_line_count()
	)
	for column_record: Dictionary in _get_record_columns(record):
		start = builder.get_line_count() + 1
		if column_record.has("structured_node"):
			emitter.append_field_getter(builder, column_record)
		else:
			_append_typed_record_getter(builder, column_record)
		_map_lines(
			source_map,
			record,
			start,
			builder.get_line_count(),
			GFVariantData.get_option_string(column_record, "field_name")
		)
	builder.dedent()
	builder.blank(2)


## 按列描述配对返回类型、读取帮助方法和默认字面量，并转义字段名后写入无参数 getter。
## [br]
## @api private
func _append_typed_record_getter(builder: GFSourceBuilder, column_record: Dictionary) -> void:
	builder.blank(2)
	builder.doc("读取 `%s` 字段。" % String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(column_record, "field_name")))
	builder.line(
		"func %s() -> %s:"
		% [_GF_VARIANT_ACCESS_SCRIPT.get_option_string(column_record, "getter_name"), _GF_VARIANT_ACCESS_SCRIPT.get_option_string(column_record, "return_type"),]
	)
	builder.indent()
	builder.line(
		"return %s(&\"%s\", %s)"
		% [
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(column_record, "helper_name"),
			_escape_string(String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(column_record, "field_name"))),
			_GF_VARIANT_ACCESS_SCRIPT.get_option_string(column_record, "default_literal"),
		]
	)
	builder.dedent()


## 按 schema 列顺序收集非空字段，跳过无法形成标识符的名称并告警；预占基类方法名后分配唯一 getter，统一其类型和默认值描述。
## [br]
## @api private
func _collect_column_records(schema: Variant) -> Array[Dictionary]:
	var columns: Variant = _get_schema_columns_value(schema)
	if not (columns is Array):
		return []

	var column_values: Array = columns
	var records: Array[Dictionary] = []
	var used_getter_names: Dictionary = _make_reserved_typed_record_getter_names()
	for column_value: Variant in column_values:
		var field_name: StringName = _get_column_field_name(column_value)
		if field_name == &"":
			continue

		var field_identifier: String = _sanitize_identifier(String(field_name))
		if field_identifier.is_empty() and column_value is GFConfigTableColumn:
			var resource_column: GFConfigTableColumn = column_value
			if resource_column.type_definition != null:
				field_identifier = "field_%s" % String(field_name).sha256_text().substr(0, 12)
		if field_identifier.is_empty():
			push_warning("[GFConfigAccessGenerator][config_access_generator.invalid_getter_name] Field name cannot produce a valid getter and was skipped: %s." % String(field_name))
			continue

		var value_type: String = _get_column_value_type(column_value)
		var type_info: Dictionary = _get_typed_record_type_info(value_type)
		records.append(
			{
				"field_name": field_name,
				"getter_name": _make_unique_name(
					"get_%s" % field_identifier,
					used_getter_names
				),
				"value_type": value_type,
				"return_type": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
					type_info,
					"return_type",
					"Variant"
				),
				"helper_name": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
					type_info,
					"helper_name",
					"get_value"
				),
				"default_literal": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
					type_info,
					"default_literal",
					"null"
				),
			}
		)
	return records


## 从 record 的 columns 数组中保留 Dictionary 项。
## [br]
## @api private
## [br]
func _get_record_columns(record: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for column_value: Variant in _GF_VARIANT_ACCESS_SCRIPT.get_option_array(record, "columns"):
		if column_value is Dictionary:
			var column_record: Dictionary = column_value
			result.append(column_record)
	return result


## 从 Dictionary 或 Object 的 columns 字段/属性取值；缺失或不支持时返回空数组。
## [br]
## @api private
## [br]
func _get_schema_columns_value(schema: Variant) -> Variant:
	if schema == null:
		return []
	if schema is Dictionary:
		var dictionary: Dictionary = schema
		return _GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			dictionary,
			"columns",
			[]
		)
	if schema is Object:
		var object: Object = schema
		return _get_object_property_or_default(
			object,
			&"columns",
			[]
		)
	return []


## 按 field_name、name、field 的顺序读取列名，并转换为 StringName。
## [br]
## @api private
## [br]
func _get_column_field_name(column: Variant) -> StringName:
	if column == null:
		return &""
	if column is Dictionary:
		var dictionary: Dictionary = column
		var value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(dictionary, "field_name")
		if value == null:
			value = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(dictionary, "name")
		if value == null:
			value = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(dictionary, "field")
		return _GF_VARIANT_ACCESS_SCRIPT.to_string_name(value)
	if column is Object:
		var object: Object = column
		var field_name: Variant = _get_object_property_or_default(
			object,
			&"field_name",
			null
		)
		if field_name == null:
			field_name = _get_object_property_or_default(
				object,
				&"name",
				null
			)
		if field_name == null:
			field_name = _get_object_property_or_default(
				object,
				&"field",
				null
			)
		return _GF_VARIANT_ACCESS_SCRIPT.to_string_name(field_name)
	return &""


## 从列记录的 value_type/type/gdscript_type 中读取类型并归一化。
## [br]
## @api private
## [br]
func _get_column_value_type(column: Variant) -> String:
	if column == null:
		return _VALUE_TYPE_ANY
	if column is Dictionary:
		var dictionary: Dictionary = column
		var value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(dictionary, "value_type")
		if value == null:
			value = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(dictionary, "type")
		if value == null:
			value = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(dictionary, "gdscript_type")
		return _normalize_column_value_type(value)
	if column is Object:
		var object: Object = column
		var value_type: Variant = _get_object_property_or_default(
			object,
			&"value_type",
			null
		)
		if value_type == null:
			value_type = _get_object_property_or_default(
				object,
				&"type",
				null
			)
		return _normalize_column_value_type(value_type)
	return _VALUE_TYPE_ANY


## 将受支持的文本别名或 Variant 类型索引归一为内部类型名，未知值回退到 any。
## [br]
## @api private
## [br]
func _normalize_column_value_type(value: Variant) -> String:
	if value is String or value is StringName:
		var text: String = _GF_VARIANT_ACCESS_SCRIPT.to_text(value).strip_edges().to_lower()
		text = text.replace("-", "_").replace(" ", "_")
		match text:
			"", "any", "variant":
				return _VALUE_TYPE_ANY
			"bool", "boolean":
				return _VALUE_TYPE_BOOL
			"int", "integer":
				return _VALUE_TYPE_INT
			"float", "number", "double":
				return _VALUE_TYPE_FLOAT
			"string":
				return _VALUE_TYPE_STRING
			"stringname", "string_name":
				return _VALUE_TYPE_STRING_NAME
			"vector2":
				return _VALUE_TYPE_VECTOR2
			"vector2i":
				return _VALUE_TYPE_VECTOR2I
			"color", "colour":
				return _VALUE_TYPE_COLOR
			"dictionary", "dict":
				return _VALUE_TYPE_DICTIONARY
			"array":
				return _VALUE_TYPE_ARRAY
			_:
				return _VALUE_TYPE_ANY
	if value is int:
		var type_index: int = value
		match type_index:
			1:
				return _VALUE_TYPE_BOOL
			2:
				return _VALUE_TYPE_INT
			3:
				return _VALUE_TYPE_FLOAT
			4:
				return _VALUE_TYPE_STRING
			5:
				return _VALUE_TYPE_STRING_NAME
			6:
				return _VALUE_TYPE_VECTOR2
			7:
				return _VALUE_TYPE_VECTOR2I
			8:
				return _VALUE_TYPE_COLOR
			9:
				return _VALUE_TYPE_DICTIONARY
			10:
				return _VALUE_TYPE_ARRAY
			_:
				return _VALUE_TYPE_ANY
	return _VALUE_TYPE_ANY


## 返回类型对应的 getter 返回类型、访问 helper 和默认字面量；未知类型用 Variant。
## [br]
## @api private
## [br]
func _get_typed_record_type_info(value_type: String) -> Dictionary:
	match value_type:
		_VALUE_TYPE_BOOL:
			return {
				"return_type": "bool",
				"helper_name": "get_bool",
				"default_literal": "false",
			}
		_VALUE_TYPE_INT:
			return {
				"return_type": "int",
				"helper_name": "get_int",
				"default_literal": "0",
			}
		_VALUE_TYPE_FLOAT:
			return {
				"return_type": "float",
				"helper_name": "get_float",
				"default_literal": "0.0",
			}
		_VALUE_TYPE_STRING:
			return {
				"return_type": "String",
				"helper_name": "get_string",
				"default_literal": "\"\"",
			}
		_VALUE_TYPE_STRING_NAME:
			return {
				"return_type": "StringName",
				"helper_name": "get_string_name",
				"default_literal": "&\"\"",
			}
		_VALUE_TYPE_VECTOR2:
			return {
				"return_type": "Vector2",
				"helper_name": "get_vector2",
				"default_literal": "Vector2.ZERO",
			}
		_VALUE_TYPE_VECTOR2I:
			return {
				"return_type": "Vector2i",
				"helper_name": "get_vector2i",
				"default_literal": "Vector2i.ZERO",
			}
		_VALUE_TYPE_COLOR:
			return {
				"return_type": "Color",
				"helper_name": "get_color",
				"default_literal": "Color.WHITE",
			}
		_VALUE_TYPE_DICTIONARY:
			return {
				"return_type": "Dictionary",
				"helper_name": "get_dictionary",
				"default_literal": "{}",
			}
		_VALUE_TYPE_ARRAY:
			return {
				"return_type": "Array",
				"helper_name": "get_array",
				"default_literal": "[]",
			}
		_:
			return {
				"return_type": "Variant",
				"helper_name": "get_value",
				"default_literal": "null",
			}


## 将输入切为小写 ASCII 字母/数字片段并以下划线连接，数字开头时加 table_。
## [br]
## @api private
## [br]
func _sanitize_identifier(value: String) -> String:
	var parts: PackedStringArray = PackedStringArray()
	var current: String = ""
	for index: int in range(value.length()):
		var character: String = value.substr(index, 1).to_lower()
		if _is_identifier_part(character):
			current += character
		elif not current.is_empty():
			_append_packed_string(parts, current)
			current = ""
	if not current.is_empty():
		_append_packed_string(parts, current)
	if parts.is_empty():
		return ""

	var result: String = "_".join(parts)
	if result.substr(0, 1).is_valid_int():
		result = "table_" + result
	return result


## 只投影支持的生成选项并清理前缀与类名后缀；非法命名风格回退 snake，空方法模式回退默认模式。
## [br]
## @api private
func _normalize_generation_options(options: Dictionary) -> Dictionary:
	var typed_record_class_suffix: String = _sanitize_record_class_suffix(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			options,
			"typed_record_class_suffix",
			"Record"
		)
	)
	var result: Dictionary = {
		"method_name_style": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			options,
			"method_name_style",
			"snake"
		).to_lower(),
		"constant_prefix": _sanitize_constant_prefix(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(options, "constant_prefix")),
		"record_method_pattern": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			options,
			"record_method_pattern",
			"get_{table}_record"
		),
		"table_method_pattern": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			options,
			"table_method_pattern",
			"get_{table}_table"
		),
		"include_schema_comments": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"include_schema_comments",
			true
		),
		"include_typed_records": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"include_typed_records",
			false
		),
		"typed_record_method_pattern": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			options,
			"typed_record_method_pattern",
			"get_{table}_typed_record"
		),
		"typed_record_class_suffix": typed_record_class_suffix,
	}
	if not (
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(result, "method_name_style") in [
			"snake",
			"camel",
			"pascal",
		]
	):
		result["method_name_style"] = "snake"
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_string(result, "record_method_pattern").is_empty():
		result["record_method_pattern"] = "get_{table}_record"
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_string(result, "table_method_pattern").is_empty():
		result["table_method_pattern"] = "get_{table}_table"
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_string(result, "typed_record_method_pattern").is_empty():
		result["typed_record_method_pattern"] = "get_{table}_typed_record"
	return result


## 将 record 类名后缀转换为 PascalCase；无法生成时返回 Record。
## [br]
## @api private
## [br]
func _sanitize_record_class_suffix(value: String) -> String:
	var sanitized: String = _sanitize_identifier(value)
	if sanitized.is_empty():
		return "Record"
	return _to_pascal_case(sanitized)


## 清理常量前缀并转成大写；非空有效值以一个下划线结尾。
## [br]
## @api private
## [br]
func _sanitize_constant_prefix(value: String) -> String:
	if value.is_empty():
		return ""
	var sanitized: String = _sanitize_identifier(value).to_upper()
	return "%s_" % sanitized if not sanitized.is_empty() and not sanitized.ends_with("_") else sanitized


## 根据 camel 或 pascal 风格转换标识符，其他风格保留原值。
## [br]
## @api private
## [br]
func _format_identifier(identifier: String, style: String) -> String:
	match style:
		"camel":
			return _to_camel_case(identifier)
		"pascal":
			return _to_pascal_case(identifier)
		_:
			return identifier


## 替换 pattern 中的 {table} 并清理方法名；空结果回退到 get_<table>。
## [br]
## @api private
## [br]
func _format_method_pattern(pattern: String, table_token: String) -> String:
	var method_name: String = pattern.replace("{table}", table_token)
	method_name = _sanitize_generated_method_name(method_name)
	if method_name.is_empty():
		return _sanitize_generated_method_name("get_%s" % table_token)
	return method_name


## 返回未占用名称；冲突时依次尝试 base_name_2、base_name_3 等并登记结果。
## [br]
## @api private
## [br]
func _make_unique_name(base_name: String, used_names: Dictionary) -> String:
	var candidate: String = base_name
	var suffix_index: int = 2
	while used_names.has(candidate):
		candidate = (
			"%s_%d"
			% [base_name, suffix_index]
		)
		suffix_index += 1
	used_names[candidate] = true
	return candidate


## 清理生成的方法标识符，处理数字开头和 GDScript 保留字。
## [br]
## @api private
## [br]
func _sanitize_generated_method_name(value: String) -> String:
	var result: String = ""
	var previous_was_separator: bool = false
	for index: int in range(value.length()):
		var character: String = value.substr(index, 1)
		if _is_identifier_part(character.to_lower()) or character == "_":
			result += character
			previous_was_separator = false
		elif not previous_was_separator:
			result += "_"
			previous_was_separator = true
	while result.contains("__"):
		result = result.replace("__", "_")
	result = result.strip_edges().trim_prefix("_").trim_suffix("_")
	if result.is_empty():
		return ""
	if result.substr(0, 1).is_valid_int():
		result = "method_" + result
	if _is_gdscript_reserved_word(result):
		result = "method_" + result
	return result


## 优先保留有效非保留类名，否则从输入或 fallback 生成 PascalCase 名称。
## [br]
## @api private
## [br]
func _sanitize_class_name(value: String, fallback: String) -> String:
	var trimmed: String = value.strip_edges()
	if _is_valid_identifier(trimmed) and not _is_gdscript_reserved_word(trimmed):
		return trimmed

	var sanitized: String = _sanitize_identifier(trimmed)
	if sanitized.is_empty():
		sanitized = _sanitize_identifier(fallback)
	var result: String = _to_pascal_case(sanitized)
	if result.is_empty():
		return fallback
	if _is_gdscript_reserved_word(result):
		result = "Generated%s" % result
	return result


## 将下划线分段首字母大写后拼接为 PascalCase。
## [br]
## @api private
## [br]
func _to_pascal_case(identifier: String) -> String:
	var parts: PackedStringArray = identifier.split("_", false)
	var result: String = ""
	for part: String in parts:
		if part.is_empty():
			continue
		result += part.substr(0, 1).to_upper() + part.substr(1)
	return result


## 先生成 PascalCase，再将首字母转小写；空结果时返回输入。
## [br]
## @api private
## [br]
func _to_camel_case(identifier: String) -> String:
	var pascal: String = _to_pascal_case(identifier)
	if pascal.is_empty():
		return identifier
	return pascal.substr(0, 1).to_lower() + pascal.substr(1)


## 从 Dictionary 或 Object 读取 table_name，缺少时回退到 table_key。
## [br]
## @api private
## [br]
func _get_schema_table_name(schema: Variant) -> String:
	if schema == null:
		return ""
	if schema is Dictionary:
		var dictionary: Dictionary = schema
		if dictionary.has("table_name"):
			return _GF_VARIANT_ACCESS_SCRIPT.get_option_string(dictionary, "table_name")
		if dictionary.has("table_key"):
			return _GF_VARIANT_ACCESS_SCRIPT.get_option_string(dictionary, "table_key")
		return ""
	if schema is Object:
		var object: Object = schema
		var table_name: String = _GF_VARIANT_ACCESS_SCRIPT.to_text(
			_get_object_property_or_default(
				object,
				&"table_name",
				""
			)
		)
		if not table_name.is_empty():
			return table_name
		return _GF_VARIANT_ACCESS_SCRIPT.to_text(
			_get_object_property_or_default(
				object,
				&"table_key",
				""
			)
		)
	return ""


## 从字典或对象属性读取 metadata 并深复制字典容器；非字典返回空映射，嵌套 Object 的身份不因此隔离。
## [br]
## @api private
func _get_schema_metadata(schema: Variant) -> Dictionary:
	if schema == null:
		return {}
	if schema is Dictionary:
		var dictionary: Dictionary = schema
		var metadata: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(
			dictionary,
			"metadata",
			{}
		)
		if metadata is Dictionary:
			var metadata_dictionary: Dictionary = metadata
			return metadata_dictionary.duplicate(true)
		return {}
	if schema is Object:
		var object: Object = schema
		var metadata_variant: Variant = _get_object_property_or_default(
			object,
			&"metadata",
			{}
		)
		if metadata_variant is Dictionary:
			var metadata_dictionary: Dictionary = metadata_variant
			return metadata_dictionary.duplicate(true)
		return {}
	return {}


## 优先读取 metadata.comment，缺少时读取 description。
## [br]
## @api private
## [br]
func _get_schema_comment(metadata: Dictionary) -> String:
	if metadata.has("comment"):
		return _GF_VARIANT_ACCESS_SCRIPT.get_option_string(metadata, "comment")
	if metadata.has("description"):
		return _GF_VARIANT_ACCESS_SCRIPT.get_option_string(metadata, "description")
	return ""


## 仅在 property_list 找到同名属性时读取其索引值，否则返回 default_value。
## [br]
## @api private
## [br]
func _get_object_property_or_default(
	object: Object,
	property_name: StringName,
	default_value: Variant
) -> Variant:
	for property: Dictionary in object.get_property_list():
		if _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(property, "name") == property_name:
			return object.get_indexed(NodePath(String(property_name)))
	return default_value


## 将标识符整体转为大写常量名。
## [br]
## @api private
## [br]
func _to_constant_name(identifier: String) -> String:
	return identifier.to_upper()


## 判断单字符是否为 ASCII 字母（调用方先转小写）或数字；下划线不在此集合内。
## [br]
## @api private
## [br]
func _is_identifier_part(character: String) -> bool:
	if character.length() != 1:
		return false

	var code: int = character.unicode_at(0)
	return (
		(
			code >= 97
			and code <= 122
		)
		or (
			code >= 48
			and code <= 57
		)
	)


## 验证非空 ASCII 标识符：首位为字母或下划线，后续可含数字。
## [br]
## @api private
## [br]
static func _is_valid_identifier(value: String) -> bool:
	if value.is_empty():
		return false

	for index: int in range(value.length()):
		var character: String = value.substr(index, 1)
		var code: int = character.to_lower().unicode_at(0)
		var is_letter: bool = code >= 97 and code <= 122
		var is_digit: bool = code >= 48 and code <= 57
		var is_underscore: bool = character == "_"
		if index == 0:
			if not (is_letter or is_underscore):
				return false
		elif not (
			is_letter
			or is_digit
			or is_underscore
		):
			return false
	return true


## 按当前固定关键字表判断输入是否为 GDScript 保留字。
## [br]
## @api private
## [br]
static func _is_gdscript_reserved_word(value: String) -> bool:
	match value.to_lower():
		"and", \
		"as", \
		"assert", \
		"await", \
		"break", \
		"breakpoint", \
		"class", \
		"class_name", \
		"const", \
		"continue", \
		"elif", \
		"else", \
		"enum", \
		"extends", \
		"false", \
		"for", \
		"func", \
		"if", \
		"in", \
		"is", \
		"match", \
		"not", \
		"null", \
		"or", \
		"pass", \
		"preload", \
		"return", \
		"self", \
		"signal", \
		"static", \
		"super", \
		"true", \
		"var", \
		"void", \
		"while", \
		"yield":
			return true
		_:
			return false


## 返回 typed record getter 生成时需要避开的 Object 方法名集合。
## [br]
## @api private
## [br]
func _make_reserved_typed_record_getter_names() -> Dictionary:
	return {
		"call": true,
		"call_deferred": true,
		"callv": true,
		"connect": true,
		"disconnect": true,
		"emit_signal": true,
		"free": true,
		"get": true,
		"get_array": true,
		"get_bool": true,
		"get_class": true,
		"get_color": true,
		"get_dictionary": true,
		"get_float": true,
		"get_int": true,
		"get_instance_id": true,
		"get_meta": true,
		"get_property_list": true,
		"get_script": true,
		"get_signal_list": true,
		"get_string": true,
		"get_string_name": true,
		"get_value": true,
		"get_vector2": true,
		"get_vector2i": true,
		"has_method": true,
		"has_meta": true,
		"has_signal": true,
		"is_class": true,
		"is_connected": true,
		"is_queued_for_deletion": true,
		"notify_property_list_changed": true,
		"property_list_changed": true,
		"set": true,
		"set_deferred": true,
		"set_meta": true,
		"set_script": true,
		"to_string": true,
	}


## 转义反斜线和双引号，供生成的 GDScript 字符串字面量使用。
## [br]
## @api private
## [br]
func _escape_string(value: String) -> String:
	return value.replace("\\", "\\\\").replace("\"", "\\\"")


## 将 value 写入 FileAccess；store_string 的返回标志由此 helper 丢弃。
## [br]
## @api private
## [br]
func _store_file_string(file: FileAccess, value: String) -> void:
	var _stored: bool = file.store_string(value)


## 将 value 追加到 PackedStringArray；append 的返回标志由此 helper 丢弃。
## [br]
## @api private
## [br]
func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var _appended: bool = target.append(value)


## 在发射点记录闭区间，避免回读源码或依赖注释、命名样式。
## [br]
## @api private
static func _map_lines(
	source_map: Dictionary,
	record: Dictionary,
	start: int,
	end: int,
	field: String = ""
) -> void:
	if end >= start and not source_map.is_empty():
		var spans: Array[Dictionary] = source_map.spans
		spans.append(
			{
				"first": start,
				"last": end,
				"table": GFVariantData.get_option_string(record, "table_name"),
				"field": field,
			}
		)
