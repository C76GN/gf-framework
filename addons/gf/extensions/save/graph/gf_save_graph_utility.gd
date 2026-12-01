## GFSaveGraphUtility: 通用节点存档图编排工具。
##
## 负责遍历 GFSaveScope/GFSaveSource，采集、应用和落盘存档图。具体数据结构
## 由 Source、Serializer 或项目继承类决定，Utility 本身不绑定业务字段。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFSaveGraphUtility
extends GFUtility


# --- 常量 ---

## 存档图载荷格式标识。
## [br]
## @api public
const FORMAT_ID: String = "gf_save_graph"

## 当前存档图载荷格式版本。
## [br]
## @api public
const FORMAT_VERSION: int = 1

## 独立 SaveGraph 文档使用的 schema ID。
## [br]
## @api public
## [br]
## @since 9.0.0
const DOCUMENT_SCHEMA_ID: StringName = &"gf.save_graph"

## 独立 SaveGraph 文档的当前 schema 版本。
## [br]
## @api public
## [br]
## @since 9.0.0
const DOCUMENT_SCHEMA_VERSION: int = 1

## SaveGraph 在版本化文档中的默认分区 ID。
## [br]
## @api public
## [br]
## @since 9.0.0
const DOCUMENT_SECTION_ID: StringName = &"save_graph"

## 构造 SaveGraph 验证诊断报告的脚本资源。
## [br]
## @api private
## [br]
const _GF_VALIDATION_REPORT_DICTIONARY_SCRIPT = preload("res://addons/gf/standard/foundation/validation/gf_validation_report_dictionary.gd")

## 检查 SaveGraph 载荷值能否跨持久化边界的脚本资源。
## [br]
## @api private
## [br]
const _GF_SAVE_PERSISTED_VALUE_VALIDATOR = preload("res://addons/gf/extensions/save/core/gf_save_persisted_value_validator.gd")


# --- 公共变量 ---

## 节点序列化器注册表。
## [br]
## @api public
var serializer_registry: GFNodeSerializerRegistry = GFNodeSerializerRegistry.new()

## 存档图流程步骤。按数组顺序执行，适合压缩前校验、调试标记、版本适配等通用处理。
## [br]
## @api public
var pipeline_steps: Array[GFSavePipelineStep] = []


# --- 私有变量 ---

## 按类型键登记供恢复流程使用的实体工厂。
## [br]
## @api private
## [br]
var _entity_factories: Dictionary = {}

## 可注入到 Save pipeline context 的时钟。
## [br]
## @api private
## [br]
var _clock: GFClock = null

## 记录时钟是否由构造调用显式提供。
## [br]
## @api private
## [br]
var _clock_explicit: bool = false

## 标记 scope apply 操作正在执行，以拒绝同步重入。
## [br]
## @api private
## [br]
var _apply_in_progress: bool = false


# --- Godot 生命周期方法 ---

func _init(clock: GFClock = null) -> void:
	_clock = clock if clock != null else GFClock.new()
	_clock_explicit = clock != null


# --- 公共方法 ---

## 在架构中自动采用已注册 GFTimeProvider 的底层时钟。
##
## 构造函数或 `set_clock()` 的显式注入不会被自动覆盖。
## [br]
## @api public
## [br]
## @since 9.0.0
func ready() -> void:
	if _clock_explicit:
		return
	var architecture: GFArchitecture = _get_architecture_or_null()
	if architecture == null:
		return
	var provider_value: Variant = architecture.get_utility(GFTimeProvider)
	if provider_value is GFTimeProvider:
		var provider: GFTimeProvider = provider_value
		_clock = provider.get_clock()


## 设置存档流水线诊断使用的单调时钟。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param clock: 新单调时钟。
## [br]
## @return 时钟合法并完成设置时返回 true。
func set_clock(clock: GFClock) -> bool:
	if clock == null:
		return false
	_clock = clock
	_clock_explicit = true
	return true


## 获取存档流水线诊断使用的时钟。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 当前时钟。
func get_clock() -> GFClock:
	return _clock


## 注册实体工厂。
## [br]
## @api public
## [br]
## @param factory: 实体工厂。
func register_entity_factory(factory: GFSaveEntityFactory) -> void:
	if factory == null:
		return

	var type_key: StringName = factory.get_type_key()
	if type_key == &"":
		return
	_entity_factories[type_key] = factory


## 注销实体工厂。
## [br]
## @api public
## [br]
## @param type_key: 实体类型键。
func unregister_entity_factory(type_key: StringName) -> void:
	_erase_dictionary_key(_entity_factories, type_key)


## 清空实体工厂。
## [br]
## @api public
func clear_entity_factories() -> void:
	_entity_factories.clear()


## 添加存档流程步骤。
## [br]
## @api public
## [br]
## @param step: 流程步骤。
func add_pipeline_step(step: GFSavePipelineStep) -> void:
	if step == null or pipeline_steps.has(step):
		return
	pipeline_steps.append(step)


## 移除存档流程步骤。
## [br]
## @api public
## [br]
## @param step: 流程步骤。
func remove_pipeline_step(step: GFSavePipelineStep) -> void:
	_erase_pipeline_step(step)


## 清空存档流程步骤。
## [br]
## @api public
func clear_pipeline_steps() -> void:
	pipeline_steps.clear()


## 创建存档流程上下文。
## [br]
## @api public
## [br]
## @param operation: 操作类型。
## [br]
## @param scope: 可选根 Scope。
## [br]
## @param shared: 初始共享数据。
## [br]
## @schema shared: Dictionary，流程共享数据，可由步骤写入调试标记、迁移状态或项目自定义键。
## [br]
## @return 新上下文。
func create_pipeline_context(
	operation: StringName,
	scope: GFSaveScope = null,
	shared: Dictionary = {}
) -> GFSavePipelineContext:
	var root_scope_key: StringName = _get_scope_key_for_inspection(scope) if scope != null else &""
	return GFSavePipelineContext.new(
		operation,
		root_scope_key,
		shared,
		_clock
	)


## 创建独立 SaveGraph 文档的当前 schema。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @return 要求默认 SaveGraph 分区的 schema。
func create_document_schema() -> GFSaveDocumentSchema:
	return (
		GFSaveDocumentSchema.new().configure(
			DOCUMENT_SCHEMA_ID,
			DOCUMENT_SCHEMA_VERSION,
			{ DOCUMENT_SECTION_ID: FORMAT_VERSION },
			{
				"required_sections": PackedStringArray([String(DOCUMENT_SECTION_ID)]),
				"preserved_sections": PackedStringArray(),
			}
		)
	)


## 把 Scope 图采集为可组合版本化分区。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param scope: 根 Scope。
## [br]
## @param section_id: 项目文档中的分区 ID。
## [br]
## @param context: 调用上下文字典。
## [br]
## @schema context: Dictionary accepted by gather_scope().
## [br]
## @return 分区；采集失败时返回 null。
func gather_section(
	scope: GFSaveScope,
	section_id: StringName = DOCUMENT_SECTION_ID,
	context: Dictionary = {}
) -> GFSaveSection:
	if section_id == &"":
		return null
	var payload: Dictionary = gather_scope(scope, context)
	if payload.is_empty():
		return null
	var section: GFSaveSection = (
		GFSaveSection.new().configure(
			section_id,
			FORMAT_VERSION,
			payload
		)
	)
	var validation: Dictionary = section.validate_section()
	section.mark_native_slot_payload_for_framework()
	return section if GFVariantData.get_option_bool(
		validation,
		"ok",
		false
	) else null


## 应用可组合 SaveGraph 分区。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param scope: 根 Scope。
## [br]
## @param section: SaveGraph 分区。
## [br]
## @param context: 调用上下文字典。
## [br]
## @param strict: 为 true 时缺失 Source/Scope 会记录错误。
## [br]
## @schema context: Dictionary accepted by apply_scope().
## [br]
## @return apply_scope() 结果。
## [br]
## @schema return: Dictionary with ok, applied, errors, missing, rollback_failures, atomicity_restored, and optional pipeline_trace.
func apply_section(
	scope: GFSaveScope,
	section: GFSaveSection,
	context: Dictionary = {},
	strict: bool = false
) -> Dictionary:
	if section == null:
		return _make_apply_result(
			false,
			0,
			["Save graph section is null."],
			[]
		)
	var section_validation: Dictionary = section.validate_section()
	if not GFVariantData.get_option_bool(
		section_validation,
		"ok",
		false
	):
		return _make_apply_result(
			false,
			0,
			_get_validation_error_messages(section_validation),
			[]
		)
	if section.get_schema_version() != FORMAT_VERSION:
		return _make_apply_result(
			false,
			0,
			["Save graph section version requires migration."],
			[]
		)
	var payload_value: Variant = section.get_payload()
	if not payload_value is Dictionary:
		return _make_apply_result(
			false,
			0,
			["Save graph section payload must be a Dictionary."],
			[]
		)
	var payload: Dictionary = _normalize_persisted_graph_payload(GFVariantData.as_dictionary(payload_value))
	return _apply_scope_with_projection(
		scope,
		payload,
		context,
		strict,
		section.get_storage_json_projection_for_framework()
	)


## 采集独立 SaveGraph 文档。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param scope: 根 Scope。
## [br]
## @param metadata: 可持久化文档元数据。
## [br]
## @param context: 调用上下文字典。
## [br]
## @schema metadata: Dictionary with project-defined persisted metadata.
## [br]
## @schema context: Dictionary accepted by gather_scope().
## [br]
## @return 独立文档；采集失败时返回 null。
func gather_document(
	scope: GFSaveScope,
	metadata: Dictionary = {},
	context: Dictionary = {}
) -> GFSaveDocument:
	var section: GFSaveSection = gather_section(
		scope,
		DOCUMENT_SECTION_ID,
		context
	)
	if section == null:
		return null
	var document: GFSaveDocument = (
		GFSaveDocument.new().configure(
			DOCUMENT_SCHEMA_ID,
			DOCUMENT_SCHEMA_VERSION,
			[section],
			metadata
		)
	)
	var validation: Dictionary = create_document_schema().validate_document(document, true)
	return document if GFVariantData.get_option_bool(
		validation,
		"ok",
		false
	) else null


## 应用独立 SaveGraph 文档。
## [br]
## @api public
## [br]
## @since 9.0.0
## [br]
## @param scope: 根 Scope。
## [br]
## @param document: 独立 SaveGraph 文档。
## [br]
## @param context: 调用上下文字典。
## [br]
## @param strict: 为 true 时缺失 Source/Scope 会记录错误。
## [br]
## @schema context: Dictionary accepted by apply_scope().
## [br]
## @return apply_section() 结果。
## [br]
## @schema return: Dictionary with ok, applied, errors, missing, rollback_failures, atomicity_restored, and optional pipeline_trace.
func apply_document(
	scope: GFSaveScope,
	document: GFSaveDocument,
	context: Dictionary = {},
	strict: bool = false
) -> Dictionary:
	var validation: Dictionary = create_document_schema().validate_document(document, true)
	if not GFVariantData.get_option_bool(
		validation,
		"ok",
		false
	):
		return _make_apply_result(
			false,
			0,
			_get_validation_error_messages(validation),
			[]
		)
	return apply_section(
		scope,
		document.get_section(DOCUMENT_SECTION_ID),
		context,
		strict
	)


## 检查 Scope 树的可保存结构。
## [br]
## @api public
## [br]
## @param scope: 根 Scope。
## [br]
## @param context: 调用上下文字典。
## [br]
## @schema context: Dictionary，可包含诊断调用方自定义键，不会被 Utility 写入私有状态。
## [br]
## @return 诊断报告。
## [br]
## @schema return: Dictionary，包含 ok、healthy、scope_key、计数字段、issue_counts_by_kind、summary、next_action、scopes、sources 与 issues。
func inspect_scope(scope: GFSaveScope, context: Dictionary = {}) -> Dictionary:
	var report: Dictionary = {
		"ok": true,
		"healthy": true,
		"scope_key": String(_get_scope_key_for_inspection(scope)) if scope != null else "",
		"scope_count": 0,
		"source_count": 0,
		"enabled_scope_count": 0,
		"enabled_source_count": 0,
		"error_count": 0,
		"warning_count": 0,
		"issue_counts_by_kind": {},
		"summary": "",
		"next_action": "",
		"scopes": [],
		"sources": [],
		"issues": [],
	}
	if scope == null:
		_append_diagnostic_issue(
			report,
			"error",
			"null_scope",
			"",
			"",
			"Scope is null."
		)
		report["ok"] = false
		return _finalize_diagnostic_report(report, "Save scope")

	_inspect_scope_recursive(
		scope,
		context,
		report,
		String(_get_scope_key_for_inspection(scope))
	)
	report["ok"] = _report_has_no_error_issues(report)
	return _finalize_diagnostic_report(report, "Save scope")


## 构建 Scope 健康报告。
## [br]
## @api public
## [br]
## @param scope: 根 Scope。
## [br]
## @param context: 调用上下文字典。
## [br]
## @schema context: Dictionary，可包含诊断调用方自定义键，不会被 Utility 写入私有状态。
## [br]
## @return 含 summary、next_action 与 issue 统计的诊断报告。
## [br]
## @schema return: Dictionary，结构与 inspect_scope 的返回诊断报告一致。
func build_scope_health_report(scope: GFSaveScope, context: Dictionary = {}) -> Dictionary:
	return inspect_scope(scope, context)


## 校验载荷是否能匹配当前 Scope 树。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param scope: 根 Scope。
## [br]
## @param payload: 待校验载荷。
## [br]
## @param strict: 为 true 时把缺失 Source/Scope 视为错误；否则视为警告。
## [br]
## @schema payload: Dictionary，存档图载荷，包含 format、format_version、scope、sources、scopes，可选 metadata 与 pipeline_trace。
## [br]
## @return 诊断报告。
## [br]
## @schema return: Dictionary，包含 ok、healthy、scope_key、checked_source_count、checked_scope_count、missing、issues、summary 与 next_action。
func validate_payload_for_scope(
	scope: GFSaveScope,
	payload: Dictionary,
	strict: bool = false
) -> Dictionary:
	var report: Dictionary = {
		"ok": true,
		"healthy": true,
		"scope_key": String(_get_scope_key_for_inspection(scope)) if scope != null else "",
		"checked_source_count": 0,
		"checked_scope_count": 0,
		"error_count": 0,
		"warning_count": 0,
		"issue_counts_by_kind": {},
		"summary": "",
		"next_action": "",
		"missing": [],
		"issues": [],
	}
	if scope == null:
		_append_diagnostic_issue(
			report,
			"error",
			"null_scope",
			"",
			"",
			"Scope is null."
		)
		report["ok"] = false
		return _finalize_diagnostic_report(report, "Save payload")
	if payload.is_empty():
		_append_diagnostic_issue(
			report,
			"error",
			"empty_payload",
			String(_get_scope_key_for_inspection(scope)),
			_get_node_debug_path(scope),
			"Payload is empty."
		)
		report["ok"] = false
		return _finalize_diagnostic_report(report, "Save payload")

	if GFVariantData.get_option_string(payload, "format") != FORMAT_ID:
		_append_diagnostic_issue(
			report,
			"error",
			"format_mismatch",
			String(_get_scope_key_for_inspection(scope)),
			_get_node_debug_path(scope),
			"Payload format does not match GF save graph."
		)
	var format_version_value: Variant = GFVariantData.get_option_value(payload, "format_version")
	var has_integer_format_version: bool = typeof(format_version_value) == TYPE_INT
	if not has_integer_format_version or format_version_value != FORMAT_VERSION:
		var version_kind: String = ("future_format_version" if has_integer_format_version and format_version_value > FORMAT_VERSION else "unsupported_format_version")
		_append_diagnostic_issue(
			report,
			"error",
			version_kind,
			String(_get_scope_key_for_inspection(scope)),
			_get_node_debug_path(scope),
			"Payload format version must be the exact current integer version."
		)

	_validate_payload_scope_recursive(
		scope,
		payload,
		strict,
		report,
		String(_get_scope_key_for_inspection(scope))
	)
	report["ok"] = _report_has_no_error_issues(report)
	return _finalize_diagnostic_report(report, "Save payload")


## 构建载荷匹配健康报告。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param scope: 根 Scope。
## [br]
## @param payload: 待校验载荷。
## [br]
## @param strict: 为 true 时把缺失 Source/Scope 视为错误；否则视为警告。
## [br]
## @schema payload: Dictionary，存档图载荷，包含 format、format_version、scope、sources、scopes，可选 metadata 与 pipeline_trace。
## [br]
## @return 含 summary、next_action 与 issue 统计的诊断报告。
## [br]
## @schema return: Dictionary，结构与 validate_payload_for_scope 的返回诊断报告一致。
func build_payload_health_report(
	scope: GFSaveScope,
	payload: Dictionary,
	strict: bool = false
) -> Dictionary:
	return validate_payload_for_scope(
		scope,
		payload,
		strict
	)


## 采集 Scope 存档图。
## [br]
## @api public
## [br]
## @param scope: 根 Scope。
## [br]
## @param context: 调用上下文字典。
## [br]
## @schema context: Dictionary，可包含 pipeline_context、pipeline_shared、include_pipeline_trace、transactional_apply 及项目自定义键。
## [br]
## @return 存档载荷。
## [br]
## @schema return: Dictionary，存档图载荷，包含 format、format_version、scope、sources、scopes，可选 metadata 与 pipeline_trace。
func gather_scope(scope: GFSaveScope, context: Dictionary = {}) -> Dictionary:
	if scope == null or not scope._can_save_scope(context):
		return {}

	var owns_pipeline_context: bool = not _has_pipeline_context(context)
	context = _ensure_pipeline_context(
		context,
		&"gather",
		scope
	)
	var pipeline_context: GFSavePipelineContext = _get_pipeline_context(context)
	if owns_pipeline_context:
		_record_pipeline_event(
			pipeline_context,
			&"gather_started",
			scope
		)

	var scope_error_count: int = pipeline_context.errors.size()
	_run_before_gather_steps(scope, context)
	if pipeline_context.errors.size() > scope_error_count:
		return {}
	_record_pipeline_event(
		pipeline_context,
		&"gather_scope_started",
		scope
	)
	scope._before_save(context)
	if pipeline_context.errors.size() > scope_error_count:
		return {}
	var payload: Dictionary = {
		"format": FORMAT_ID,
		"format_version": FORMAT_VERSION,
		"scope": scope.describe_scope(),
		"sources": {},
		"scopes": {},
	}
	var source_payloads: Dictionary = GFVariantData.as_dictionary(payload["sources"])
	var child_payloads: Dictionary = GFVariantData.as_dictionary(payload["scopes"])

	for source: GFSaveSource in _get_sources_for_scope(scope):
		if not source._can_save_source(context):
			continue

		var reference_root_state: Dictionary = _push_reference_root_context(context, scope)
		var source_error_count: int = pipeline_context.errors.size()
		source._before_save(context)
		if pipeline_context.errors.size() > source_error_count:
			_pop_reference_root_context(context, reference_root_state)
			return {}
		var source_key: String = _make_scoped_source_key(scope, source)
		if source_payloads.has(source_key):
			var duplicate_source_error: String = ("[GFSaveGraphUtility][save_graph_utility.duplicate_source_key] gather_scope failed: duplicate Source key within the same Scope: %s." % source_key)
			push_error(duplicate_source_error)
			pipeline_context.add_error(
				duplicate_source_error,
				{ "scope_key": String(scope.get_scope_key()), "source_key": source_key, }
			)
			_pop_reference_root_context(context, reference_root_state)
			return {}
		var descriptor: Dictionary = source.describe_source(scope)
		_merge_identity_descriptor(source, descriptor)
		_record_pipeline_event(
			pipeline_context,
			&"gather_source_started",
			scope,
			source,
			"",
			{ "source_key": source_key, }
		)
		var source_data: Variant = source._gather_save_data(context, serializer_registry)
		if pipeline_context.errors.size() > source_error_count:
			_pop_reference_root_context(context, reference_root_state)
			return {}
		source_payloads[source_key] = { "descriptor": descriptor, "data": source_data, }
		_pop_reference_root_context(context, reference_root_state)
		_record_pipeline_event(
			pipeline_context,
			&"gather_source_finished",
			scope,
			source,
			"",
			{ "source_key": source_key, }
		)

	for child_scope: GFSaveScope in _get_child_scopes(scope):
		if not child_scope._can_save_scope(context):
			continue
		var child_payload: Dictionary = gather_scope(child_scope, context)
		if child_payload.is_empty():
			var child_gather_error: String = ("[GFSaveGraphUtility][save_graph_utility.child_gather_failed] gather_scope failed: child Scope gathering failed: %s." % String(child_scope.get_scope_key()))
			push_error(child_gather_error)
			pipeline_context.add_error(
				child_gather_error,
				{ "scope_key": String(scope.get_scope_key()), "child_scope_key": String(child_scope.get_scope_key()), }
			)
			return {}
		var child_key: String = String(child_scope.get_scope_key())
		if child_payloads.has(child_key):
			var duplicate_child_error: String = ("[GFSaveGraphUtility][save_graph_utility.duplicate_child_scope_key] gather_scope failed: duplicate child Scope key within the same Scope: %s." % child_key)
			push_error(duplicate_child_error)
			pipeline_context.add_error(
				duplicate_child_error,
				{ "scope_key": String(scope.get_scope_key()), "child_scope_key": child_key, }
			)
			return {}
		child_payloads[child_key] = child_payload

	scope._after_save(payload, context)
	if pipeline_context.errors.size() > scope_error_count:
		return {}
	var final_payload: Dictionary = _run_after_gather_steps(
		scope,
		payload,
		context
	)
	if pipeline_context.errors.size() > scope_error_count:
		return {}
	_record_pipeline_event(
		pipeline_context,
		&"gather_scope_finished",
		scope,
		null,
		"",
		{ "source_count": _get_dictionary_field(final_payload, "sources").size(), "scope_count": _get_dictionary_field(final_payload, "scopes").size(), }
	)
	if owns_pipeline_context:
		pipeline_context.finish()
		if GFVariantData.get_option_bool(
			context,
			"include_pipeline_trace",
			false
		):
			final_payload["pipeline_trace"] = pipeline_context.to_dict(true)
	return final_payload


## 应用 Scope 存档图。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param scope: 根 Scope。
## [br]
## @param payload: 存档载荷。
## [br]
## @param context: 调用上下文字典。
## [br]
## @param strict: 为 true 时缺失 Source/Scope 会记录错误。
## [br]
## @schema payload: Dictionary，存档图载荷，包含 format、format_version、scope、sources、scopes，可选 metadata 与 pipeline_trace。
## [br]
## @schema context: Dictionary，可包含 pipeline_context、pipeline_shared、include_pipeline_trace、transactional_apply 及项目自定义键。
## [br]
## @return 结果字典。
## [br]
## @schema return: Dictionary，包含 ok、applied、errors、missing、rollback_failures、atomicity_restored，可选 pipeline_trace。
func apply_scope(
	scope: GFSaveScope,
	payload: Dictionary,
	context: Dictionary = {},
	strict: bool = false
) -> Dictionary:
	return _apply_scope_with_projection(
		scope,
		payload,
		context,
		strict,
		{}
	)


## 采集并保存 Scope。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @param scope: 根 Scope。
## [br]
## @param metadata: 附加元信息。
## [br]
## @param context: 调用上下文字典。
## [br]
## @schema metadata: Dictionary，写入载荷 metadata 字段的项目元信息。
## [br]
## @schema context: Dictionary，可包含 pipeline_context、pipeline_shared、include_pipeline_trace 及项目自定义键。
## [br]
## @return Godot 错误码。
func save_scope(
	file_name: String,
	scope: GFSaveScope,
	metadata: Dictionary = {},
	context: Dictionary = {}
) -> Error:
	var storage: GFStorageUtility = _get_storage_utility()
	if storage == null:
		return ERR_UNCONFIGURED
	var metadata_validation: Dictionary = _GF_SAVE_PERSISTED_VALUE_VALIDATOR.validate(metadata)
	if not GFVariantData.get_option_bool(
		metadata_validation,
		"ok",
		false
	):
		_push_persisted_validation_error("payload.metadata", metadata_validation)
		return ERR_INVALID_DATA

	var document: GFSaveDocument = gather_document(
		scope,
		metadata,
		context
	)
	if document == null:
		return ERR_INVALID_DATA
	var payload: Dictionary = document.to_dict()
	var payload_validation: Dictionary = _GF_SAVE_PERSISTED_VALUE_VALIDATOR.validate(payload)
	if not GFVariantData.get_option_bool(
		payload_validation,
		"ok",
		false
	):
		_push_persisted_validation_error("payload", payload_validation)
		return ERR_INVALID_DATA
	return storage.save_data(file_name, payload)


## 从文件读取并应用 Scope。
## [br]
## @api public
## [br]
## @since 11.0.0
## [br]
## @param file_name: 目标文件名。
## [br]
## @param scope: 根 Scope。
## [br]
## @param context: 调用上下文字典。
## [br]
## @param strict: 为 true 时缺失 Source/Scope 会记录错误。
## [br]
## @schema context: Dictionary，可包含 pipeline_context、pipeline_shared、include_pipeline_trace、transactional_apply 及项目自定义键。
## [br]
## @return 结果字典。
## [br]
## @schema return: Dictionary，包含 ok、applied、errors、missing、rollback_failures、atomicity_restored，可选 pipeline_trace。
func load_scope(
	file_name: String,
	scope: GFSaveScope,
	context: Dictionary = {},
	strict: bool = false
) -> Dictionary:
	var storage: GFStorageUtility = _get_storage_utility()
	if storage == null:
		return _make_apply_result(
			false,
			0,
			["GFStorageUtility is not registered."],
			[]
		)

	var read_result: GFStorageReadResult = storage.load_data_with_json_projection_for_framework(file_name)
	if not read_result.ok or read_result.payload.is_empty():
		return _make_apply_result(
			false,
			0,
			["Save payload is empty."],
			[]
		)
	if not read_result.is_integrity_accepted():
		return _make_apply_result(
			false,
			0,
			["Save payload integrity was not accepted."],
			[]
		)
	var document_inspection: Dictionary = GFSaveDocument.inspect_dict(read_result.payload)
	if not GFVariantData.get_option_bool(
		document_inspection,
		"ok",
		false
	):
		return _make_apply_result(
			false,
			0,
			_get_validation_error_messages(document_inspection),
			[]
		)
	var document: GFSaveDocument = GFSaveDocument.from_dict(read_result.payload)
	if document == null:
		return _make_apply_result(
			false,
			0,
			["Save document could not be parsed."],
			[]
		)
	var document_validation: Dictionary = create_document_schema().validate_document(document, true)
	if not GFVariantData.get_option_bool(
		document_validation,
		"ok",
		false
	):
		return _make_apply_result(
			false,
			0,
			_get_validation_error_messages(document_validation),
			[]
		)
	var section: GFSaveSection = document.get_section(DOCUMENT_SECTION_ID)
	if section == null:
		return _make_apply_result(
			false,
			0,
			["Save graph document section is missing."],
			[]
		)
	var payload_value: Variant = section.get_payload()
	if not payload_value is Dictionary:
		return _make_apply_result(
			false,
			0,
			["Save graph document section payload must be a Dictionary."],
			[]
		)
	var payload: Dictionary = _normalize_persisted_graph_payload(GFVariantData.as_dictionary(payload_value))
	var validation_report: Dictionary = validate_payload_for_scope(
		scope,
		payload,
		strict
	)
	if not GFVariantData.get_option_bool(
		validation_report,
		"ok",
		false
	):
		return _make_apply_result(
			false,
			0,
			_get_validation_error_messages(validation_report),
			GFVariantData.to_string_array(
				GFVariantData.get_option_value(
					validation_report,
					"missing",
					[]
				)
			)
		)
	document.bind_storage_json_projection_for_framework(read_result)
	return apply_document(
		scope,
		document,
		context,
		strict
	)


# --- 私有/辅助方法 ---

## 操作状态独占可选读取投影，清除调用方伪造的片段上下文；普通 apply 不取得 Storage 来源资格。
## [br]
## @api private
func _apply_scope_with_projection(
	scope: GFSaveScope,
	payload: Dictionary,
	context: Dictionary,
	strict: bool,
	projection: Dictionary
) -> Dictionary:
	if _apply_in_progress:
		return _make_apply_result(
			false,
			0,
			["GFSaveGraphUtility apply_scope is reentrant."],
			[]
		)
	_apply_in_progress = true
	var state: ApplyOperationState = ApplyOperationState.new()
	var projection_result: Variant = projection.get("result")
	if projection_result is GFStorageReadResult:
		state.json_projection = projection_result
		state.native_projection = GFVariantData.get_option_bool(projection, "native")
	var apply_context: Dictionary = context.duplicate()
	var _erased: bool = apply_context.erase(GFNodePropertySerializer.PREPARED_PAYLOADS_CONTEXT_KEY)
	var projection_path: Array = GFVariantData.get_option_array(projection, "path")
	var result: Dictionary = _apply_scope_recursive(
		scope,
		payload,
		apply_context,
		strict,
		state,
		true,
		projection_path
	)
	_apply_in_progress = false
	return result


## 从同次读取的原始输入定位当前 Source 的 serializers；只展开结构外壳，属性 value 不提前解码。
## [br]
## @api private
func _get_prepared_serializer_payloads(
	state: ApplyOperationState,
	projection_path: Array,
	source_key: String,
	source_data: Variant
) -> Dictionary:
	if state.json_projection == null or not source_data is Dictionary:
		return {}
	var source_dictionary: Dictionary = source_data
	var native_payloads: Array = GFVariantData.as_array(source_dictionary.get("serializers"))
	var source_path: Array = projection_path + [
		"sources",
		source_key,
		"data",
	]
	var delivered_source: Dictionary = state.json_projection.payload
	for key: Variant in source_path.slice(1):
		delivered_source = GFVariantData.as_dictionary(delivered_source.get(key))
	var delivered_entries: Array = GFVariantData.as_array(delivered_source.get("serializers"))
	var prepared: Array[Dictionary] = []
	for index: int in range(native_payloads.size()):
		if index >= delivered_entries.size():
			prepared.append({})
			continue
		var entry_path: Array = source_path + ["serializers", index]
		var raw_id: Dictionary = state.json_projection.get_json_projection_value_for_framework(entry_path + ["id"])
		if raw_id.has("error"):
			return { "error": raw_id.get("error") }
		var raw_data: Dictionary = state.json_projection.get_json_projection_value_for_framework(
			entry_path + ["data"],
			not state.native_projection
		)
		if state.native_projection and GFResultDictionary.is_ok(raw_data):
			raw_data = GFVariantJsonCodec.json_compatible_to_variant_result(raw_data.get("value"))
		if not GFResultDictionary.is_ok(raw_data) and raw_data.has("error"):
			return { "error": raw_data.get("error") }
		if not GFResultDictionary.is_ok(raw_id) or not GFResultDictionary.is_ok(raw_data):
			prepared.append({})
			continue
		var decoded_id: Dictionary = GFVariantJsonCodec.json_compatible_to_variant_result(raw_id.get("value"))
		var delivered_entry: Dictionary = GFVariantData.as_dictionary(delivered_entries[index])
		prepared.append(
			{
				"id": decoded_id.get("value"),
				"data": raw_data.get("value"),
				"delivered": GFVariantData.as_dictionary(delivered_entry.get("data")).duplicate(true),
				"native": state.native_projection,
			}
		)
	return { "payloads": prepared }


## 在共享操作状态中预检并按稳定顺序应用当前 scope 的 source 与子 scope，累计缺项和错误；事务根成功时运行参与者 prepare/commit，再由根统一派发完成回调或执行回滚。
## [br]
## @api private
func _apply_scope_recursive(
	scope: GFSaveScope,
	payload: Dictionary,
	context: Dictionary,
	strict: bool,
	state: ApplyOperationState,
	is_transaction_root: bool,
	projection_path: Array = []
) -> Dictionary:
	if scope == null:
		return _make_apply_result(
			false,
			0,
			["Scope is null."],
			[]
		)
	if payload.is_empty():
		return _make_apply_result(
			false,
			0,
			["Save payload is empty."],
			[]
		)
	if not scope._can_load_scope(context):
		return _make_apply_result(
			true,
			0,
			[],
			[]
		)

	var owns_pipeline_context: bool = not _has_pipeline_context(context)
	context = _ensure_pipeline_context(
		context,
		&"apply",
		scope
	)
	var pipeline_context: GFSavePipelineContext = _get_pipeline_context(context)
	if owns_pipeline_context:
		_record_pipeline_event(
			pipeline_context,
			&"apply_started",
			scope
		)

	payload = _run_before_apply_steps(
		scope,
		payload,
		context
	)
	_record_pipeline_event(
		pipeline_context,
		&"apply_scope_started",
		scope
	)
	var applied: int = 0
	var errors: Array[String] = []
	var missing: Array[String] = []
	_append_apply_format_errors(
		payload,
		errors,
		pipeline_context
	)
	_append_apply_scope_descriptor_errors(
		scope,
		payload,
		errors,
		pipeline_context
	)
	if not errors.is_empty():
		return _finalize_apply_scope(
			scope,
			payload,
			_make_apply_result(
				false,
				applied,
				errors,
				missing
			),
			context,
			pipeline_context,
			owns_pipeline_context,
			state,
			is_transaction_root
		)
	var source_payloads: Dictionary = _get_payload_dictionary_field(
		payload,
		"sources",
		errors,
		pipeline_context,
		"invalid_sources_payload"
	)
	var child_payloads: Dictionary = _get_payload_dictionary_field(
		payload,
		"scopes",
		errors,
		pipeline_context,
		"invalid_scopes_payload"
	)
	if not errors.is_empty():
		return _finalize_apply_scope(
			scope,
			payload,
			_make_apply_result(
				false,
				applied,
				errors,
				missing
			),
			context,
			pipeline_context,
			owns_pipeline_context,
			state,
			is_transaction_root
		)

	_append_apply_preflight_errors(
		scope,
		source_payloads,
		child_payloads,
		strict,
		errors,
		missing,
		pipeline_context,
		String(_get_scope_key_for_inspection(scope))
	)
	if not errors.is_empty():
		return _finalize_apply_scope(
			scope,
			payload,
			_make_apply_result(
				false,
				applied,
				errors,
				missing
			),
			context,
			pipeline_context,
			owns_pipeline_context,
			state,
			is_transaction_root
		)

	scope._before_load(payload, context)
	var source_index: Dictionary = _index_sources_by_key_for_inspection(scope)
	var source_keys: Array = source_payloads.keys()
	source_keys.sort_custom(
		func(left: Variant, right: Variant) -> bool:
			return _compare_source_payload_keys(
				left,
				right,
				source_payloads
			)
	)
	var loaded_sources: Array[Dictionary] = []

	for source_key_variant: Variant in source_keys:
		var source_key: String = str(source_key_variant)
		if not (source_payloads[source_key_variant] is Dictionary):
			var invalid_source_error: String = "Invalid source payload: %s" % source_key
			errors.append(invalid_source_error)
			pipeline_context.add_error(
				invalid_source_error,
				{ "source_key": source_key }
			)
			continue

		var source_payload: Dictionary = GFVariantData.as_dictionary(source_payloads[source_key_variant])
		var source: GFSaveSource = _get_save_source_value(GFVariantData.get_option_value(source_index, source_key))
		if source == null:
			source = _try_create_source_from_payload(
				scope,
				source_payload,
				context,
				source_key,
				state
			)
			if source != null:
				source_index[source_key] = source

		if source == null:
			missing.append(source_key)
			if strict:
				var missing_source_error: String = "Missing source: %s" % source_key
				errors.append(missing_source_error)
				pipeline_context.add_error(
					missing_source_error,
					{ "source_key": source_key }
				)
			else:
				_record_pipeline_event(
					pipeline_context,
					&"apply_source_missing",
					scope,
					null,
					"",
					{ "source_key": source_key, },
					&"warning"
				)
			continue
		var reference_root_state: Dictionary = _push_reference_root_context(context, scope)
		if not source._can_load_source(context):
			_pop_reference_root_context(context, reference_root_state)
			continue

		var snapshot_captured: bool = _track_source_snapshot(
			context,
			source,
			state
		)
		if not snapshot_captured:
			state.snapshot_capture_failed = true
			var snapshot_error: String = "Rollback snapshot could not be captured: %s" % source_key
			errors.append(snapshot_error)
			pipeline_context.add_error(
				snapshot_error,
				{ "source_key": source_key }
			)
			_pop_reference_root_context(context, reference_root_state)
			return _finalize_apply_scope(
				scope,
				payload,
				_make_apply_result(
					false,
					applied,
					errors,
					missing
				),
				context,
				pipeline_context,
				owns_pipeline_context,
				state,
				is_transaction_root
			)
		_record_pipeline_event(
			pipeline_context,
			&"apply_source_started",
			scope,
			source,
			"",
			{ "source_key": source_key, }
		)
		var source_data: Variant = GFVariantData.get_option_value(source_payload, "data")
		var source_context: Dictionary = context.duplicate()
		source_context[GFNodePropertySerializer.PREPARED_PAYLOADS_CONTEXT_KEY] = _get_prepared_serializer_payloads(
			state,
			projection_path,
			source_key,
			source_data
		)
		var result: Dictionary = GFVariantData.as_dictionary(
			source._apply_save_data(
				source_data,
				source_context,
				serializer_registry
			)
		)
		if GFVariantData.get_option_bool(
			result,
			"ok",
			false
		):
			applied += 1
			loaded_sources.append({ "source": source, "data": GFVariantData.duplicate_graph(source_data), })
			_record_pipeline_event(
				pipeline_context,
				&"apply_source_finished",
				scope,
				source,
				"",
				{ "source_key": source_key, }
			)
		else:
			var source_errors: Array = GFVariantData.as_array(
				GFVariantData.get_option_value(
					result,
					"errors",
					[]
				)
			)
			if source_errors.is_empty():
				source_errors = [
					GFVariantData.get_option_string(
						result,
						"error",
						"Apply failed"
					),
				]
			for source_error_variant: Variant in source_errors:
				var source_error: String = (
					"%s: %s"
					% [source_key, str(source_error_variant)]
				)
				errors.append(source_error)
				pipeline_context.add_error(
					source_error,
					{ "source_key": source_key }
				)
		_pop_reference_root_context(context, reference_root_state)

	var child_scope_index: Dictionary = _index_child_scopes_for_inspection(scope)
	var child_keys: Array = child_payloads.keys()
	child_keys.sort_custom(
		func(left: Variant, right: Variant) -> bool:
			return _compare_scope_payload_keys(
				left,
				right,
				child_payloads
			)
	)
	for child_key_variant: Variant in child_keys:
		var child_key: String = str(child_key_variant)
		var child_scope: GFSaveScope = _get_save_scope_value(GFVariantData.get_option_value(child_scope_index, child_key))
		if child_scope == null:
			missing.append(child_key)
			if strict:
				var missing_scope_error: String = "Missing scope: %s" % child_key
				errors.append(missing_scope_error)
				pipeline_context.add_error(
					missing_scope_error,
					{ "scope_key": child_key }
				)
			else:
				_record_pipeline_event(
					pipeline_context,
					&"apply_scope_missing",
					scope,
					null,
					"",
					{ "scope_key": child_key, },
					&"warning"
				)
			continue

		if not (child_payloads[child_key_variant] is Dictionary):
			var invalid_child_error: String = "Invalid child scope payload: %s" % child_key
			errors.append(invalid_child_error)
			pipeline_context.add_error(
				invalid_child_error,
				{ "scope_key": child_key }
			)
			continue

		var child_payload: Dictionary = GFVariantData.as_dictionary(child_payloads[child_key_variant])
		var child_result: Dictionary = _apply_scope_recursive(
			child_scope,
			child_payload,
			context,
			strict,
			state,
			false,
			projection_path + ["scopes", child_key]
		)
		applied += GFVariantData.get_option_int(child_result, "applied")
		for error: String in GFVariantData.to_string_array(
			GFVariantData.get_option_value(
				child_result,
				"errors",
				[]
			)
		):
			errors.append(error)
		for missing_key: String in GFVariantData.to_string_array(
			GFVariantData.get_option_value(
				child_result,
				"missing",
				[]
			)
		):
			missing.append(
				"%s/%s"
				% [child_key, missing_key]
			)
		if state.snapshot_capture_failed:
			break

	if errors.is_empty() and is_transaction_root:
		_append_transaction_participant_errors(
			pipeline_context,
			context,
			&"prepare",
			errors
		)
	if errors.is_empty() and is_transaction_root:
		_append_transaction_participant_errors(
			pipeline_context,
			context,
			&"commit",
			errors
		)
	# 参与者可能在 commit 中释放本 Scope；事务仍须交付真实结果和有效目标的通知。
	var remaining_scope: GFSaveScope = scope if is_instance_valid(scope) else null
	if errors.is_empty():
		_queue_after_load_callbacks(
			state,
			loaded_sources,
			remaining_scope,
			payload
		)
	return _finalize_apply_scope(
		remaining_scope,
		payload,
		_make_apply_result(
			errors.is_empty(),
			applied,
			errors,
			missing
		),
		context,
		pipeline_context,
		owns_pipeline_context,
		state,
		is_transaction_root
	)


## 在已验证的持久化图外壳中规范 JSON 浮点格式版本；属性值及 source 数据保持原样。
## [br]
## @api private
## [br]
func _normalize_persisted_graph_payload(payload: Dictionary) -> Dictionary:
	var validation: Dictionary = _GF_SAVE_PERSISTED_VALUE_VALIDATOR.validate(payload)
	if not GFResultDictionary.is_ok(validation):
		return {}
	return _normalize_persisted_scope_versions(payload)


## 输入已通过纯数据遍历预算，故可安全递归 scopes；不进入 source 内容，也不改变直接 apply_scope 的严格契约。
## [br]
## @api private
func _normalize_persisted_scope_versions(payload: Dictionary) -> Dictionary:
	var normalized: Dictionary = payload.duplicate()
	var version_value: Variant = GFVariantData.get_option_value(payload, "format_version")
	if typeof(version_value) == TYPE_FLOAT and version_value == float(FORMAT_VERSION):
		normalized["format_version"] = FORMAT_VERSION
	var child_values: Variant = payload.get("scopes")
	if child_values is Dictionary:
		var children: Dictionary = child_values
		var normalized_children: Dictionary = children.duplicate()
		for child_key: Variant in children:
			var child: Variant = children[child_key]
			if child is Dictionary:
				var child_scope: Dictionary = child
				normalized_children[child_key] = _normalize_persisted_scope_versions(child_scope)
		normalized["scopes"] = normalized_children
	return normalized


## 将非空 String 或 StringName 转为 StringName；空值或其他类型回退。
## [br]
## @api private
## [br]
func _get_non_empty_string_name(value: Variant, fallback: StringName = &"") -> StringName:
	if value is StringName:
		var string_name_value: StringName = value
		return fallback if string_name_value == &"" else string_name_value
	if value is String:
		var text_value: String = value
		var trimmed_value: String = text_value.strip_edges()
		return fallback if trimmed_value.is_empty() else StringName(trimmed_value)
	return fallback


## 将 NodePath、String 或 StringName 转为 NodePath。
## [br]
## @api private
## [br]
func _get_node_path_value(value: Variant) -> NodePath:
	if value is NodePath:
		return value
	if value is String or value is StringName:
		return NodePath(GFVariantData.to_text(value))
	return NodePath("")


## 将有效 Node Variant 转为 Node；类型不符或对象已失效时返回 null。
## [br]
## @api private
## [br]
func _get_node_value(value: Variant) -> Node:
	if not is_instance_valid(value):
		return null
	if value is Node:
		return value
	return null


## 将 Resource Variant 转为 Resource；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_resource_value(value: Variant) -> Resource:
	if value is Resource:
		return value
	return null


## 将 Script Variant 转为 Script；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_script_value(value: Variant) -> Script:
	if value is Script:
		return value
	return null


## 将 GFSaveSource Variant 转为 GFSaveSource；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_save_source_value(value: Variant) -> GFSaveSource:
	if typeof(value) != TYPE_OBJECT or not is_instance_valid(value):
		return null
	if value is GFSaveSource:
		return value
	return null


## 将 GFSaveScope Variant 转为 GFSaveScope；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_save_scope_value(value: Variant) -> GFSaveScope:
	if value is GFSaveScope:
		return value
	return null


## 将 GFSaveIdentity Variant 转为 GFSaveIdentity；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_save_identity_value(value: Variant) -> GFSaveIdentity:
	if value is GFSaveIdentity:
		return value
	return null


## 将 GFSaveEntityFactory Variant 转为工厂类型；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_entity_factory_value(value: Variant) -> GFSaveEntityFactory:
	if value is GFSaveEntityFactory:
		return value
	return null


## 将 GFSavePipelineContext Variant 转为上下文类型；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_pipeline_context_value(value: Variant) -> GFSavePipelineContext:
	if value is GFSavePipelineContext:
		return value
	return null


## 暂存 reference root 原值并将当前 Scope 写入上下文。
## [br]
## @api private
## [br]
func _push_reference_root_context(context: Dictionary, scope: GFSaveScope) -> Dictionary:
	var had_key: bool = context.has(GFVariantReferenceCodec.OPTION_ROOT_NODE)
	var previous_value: Variant = GFVariantData.get_option_value(context, GFVariantReferenceCodec.OPTION_ROOT_NODE)
	context[GFVariantReferenceCodec.OPTION_ROOT_NODE] = scope
	return { "had_key": had_key, "value": previous_value, }


## 按暂存记录恢复 reference root 原值，或删除本次临时键。
## [br]
## @api private
## [br]
func _pop_reference_root_context(context: Dictionary, state: Dictionary) -> void:
	if GFVariantData.get_option_bool(
		state,
		"had_key",
		false
	):
		context[GFVariantReferenceCodec.OPTION_ROOT_NODE] = GFVariantData.get_option_value(state, "value")
	else:
		var _erased_reference_root: bool = context.erase(GFVariantReferenceCodec.OPTION_ROOT_NODE)


## 将 GFStorageUtility Variant 转为存储工具类型；类型不符时返回 null。
## [br]
## @api private
## [br]
func _get_storage_utility_value(value: Variant) -> GFStorageUtility:
	if value is GFStorageUtility:
		return value
	return null


## 从字典读取指定字段并收窄为 Dictionary，否则使用回退字典。
## [br]
## @api private
## [br]
func _get_dictionary_field(
	source: Dictionary,
	key: Variant,
	fallback: Dictionary = {}
) -> Dictionary:
	return GFVariantData.as_dictionary(
		GFVariantData.get_option_value(
			source,
			key,
			fallback
		)
	)


## 通过 GFObjectPropertyTools 读取对象属性并提供回退值。
## [br]
## @api private
## [br]
func _read_object_property(
	object: Object,
	property_name: StringName,
	fallback: Variant = null
) -> Variant:
	return GFObjectPropertyTools.read_property(
		object,
		NodePath(String(property_name)),
		fallback
	)


## 将字符串追加到 PackedStringArray；追加未发生时结束处理。
## [br]
## @api private
## [br]
func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var appended: bool = target.append(value)
	if appended:
		return


## 读取指定数组字段、追加值并将数组写回字典。
## [br]
## @api private
## [br]
func _append_dictionary_array_field(
	target: Dictionary,
	field_name: String,
	value: Variant
) -> void:
	var values: Array = GFVariantData.as_array(
		GFVariantData.get_option_value(
			target,
			field_name,
			[]
		)
	)
	values.append(value)
	target[field_name] = values


## 从字典中删除指定键。
## [br]
## @api private
## [br]
func _erase_dictionary_key(target: Dictionary, key: Variant) -> void:
	var erased: bool = target.erase(key)
	if erased:
		return


## 从 pipeline step 列表删除给定步骤。
## [br]
## @api private
## [br]
func _erase_pipeline_step(step: GFSavePipelineStep) -> void:
	pipeline_steps.erase(step)


## 将阶段、Scope、Source 和载荷事件交给 pipeline context 记录。
## [br]
## @api private
## [br]
func _record_pipeline_event(
	pipeline_context: GFSavePipelineContext,
	stage: StringName,
	scope: Object = null,
	source: Object = null,
	message: String = "",
	payload: Dictionary = {},
	severity: StringName = &"info"
) -> void:
	if pipeline_context == null:
		return
	var event: GFSavePipelineEvent = pipeline_context.record_event(
		stage,
		scope,
		source,
		message,
		payload,
		severity
	)
	if event != null:
		return


## 使用 SaveGraph 诊断建议完成校验报告。
## [br]
## @api private
## [br]
func _finalize_diagnostic_report(report: Dictionary, subject: String) -> Dictionary:
	return _GF_VALIDATION_REPORT_DICTIONARY_SCRIPT.finalize_report(
		report,
		subject,
		{ "next_actions": _get_diagnostic_next_actions(), "fallback_action": "Review the first reported save graph issue before using this data.", }
	)


## 返回 SaveGraph 格式、标识和缺失成员问题的建议操作映射。
## [br]
## @api private
## [br]
func _get_diagnostic_next_actions() -> Dictionary:
	return {
		"null_scope": "Select or pass a valid GFSaveScope before running save graph diagnostics.",
		"empty_payload": "Load or gather a non-empty GF save graph payload before applying it.",
		"format_mismatch": "Use a payload generated by GFSaveGraphUtility or migrate it before applying.",
		"future_format_version": "Upgrade GF or run a project-level payload migration before applying this payload.",
		"invalid_scope_descriptor": "Fix the payload scope descriptor before applying it.",
		"scope_key_mismatch": "Apply this payload to the matching GFSaveScope or migrate the payload scope key.",
		"scope_namespace_mismatch": "Apply this payload to the matching key namespace or migrate the payload descriptor.",
		"invalid_sources_payload": "Fix the payload structure before applying it to the current scope tree.",
		"invalid_scopes_payload": "Fix the payload structure before applying it to the current scope tree.",
		"invalid_child_payload": "Fix the payload structure before applying it to the current scope tree.",
		"invalid_source_payload": "Fix each source entry so it is a Dictionary with a Dictionary data payload.",
		"invalid_source_descriptor": "Fix each source descriptor so it is a Dictionary.",
		"invalid_source_data": "Fix each source data payload so it is a Dictionary.",
		"empty_source_key": "Assign a stable source_key to every GFSaveSource.",
		"duplicate_source_key": "Rename one of the GFSaveSource source_key values inside the same scope.",
		"duplicate_scope_key": "Rename one of the child GFSaveScope scope_key values under the same parent.",
		"missing_target": "Fix the GFSaveSource target_node_path or disable the source when the target is optional.",
		"no_matching_serializer": "Register a matching serializer or assign explicit serializers for this target node type.",
		"missing_source": "Restore the missing GFSaveSource, ignore it intentionally, or provide a project migration path.",
		"missing_scope": "Restore the missing GFSaveScope, ignore it intentionally, or provide a project migration path.",
	}


## 提取报告中的 error 问题消息；没有 error 时使用报告摘要。
## [br]
## @api private
## [br]
func _get_validation_error_messages(report: Dictionary) -> Array[String]:
	var result: Array[String] = []
	for issue_variant: Variant in GFVariantData.get_option_array(report, "issues"):
		var issue: Dictionary = GFVariantData.as_dictionary(issue_variant)
		if issue.is_empty() or GFVariantData.get_option_string(issue, "severity") != "error":
			continue
		var kind: String = GFVariantData.get_option_string(
			issue,
			"kind",
			"validation_error"
		)
		var message: String = GFVariantData.get_option_string(
			issue,
			"message",
			"Invalid save payload."
		)
		result.append(
			"%s: %s"
			% [kind, message]
		)
	if result.is_empty():
		result.append(
			GFVariantData.get_option_string(
				report,
				"summary",
				"Invalid save payload."
			)
		)
	return result


## 收集当前 Scope 的 Source，并按 phase 和 source key 排序。
## [br]
## @api private
## [br]
func _get_sources_for_scope(scope: GFSaveScope) -> Array[GFSaveSource]:
	var result: Array[GFSaveSource] = []
	_collect_sources(scope, result)
	result.sort_custom(
		func(left: GFSaveSource, right: GFSaveSource) -> bool:
			if left.phase != right.phase:
				return left.phase < right.phase
			return String(left.get_source_key()) < String(right.get_source_key())
	)
	return result


## 收集任意 Node Scope 下的 Source，并按读取到的 phase 与 key 排序。
## [br]
## @api private
## [br]
func _get_sources_for_scope_for_inspection(scope: Node) -> Array[GFSaveSource]:
	var result: Array[GFSaveSource] = []
	_collect_sources_for_inspection(scope, result)
	result.sort_custom(
		func(left: GFSaveSource, right: GFSaveSource) -> bool:
			var left_phase: int = _get_int_property(
				left,
				&"phase",
				GFSaveScope.Phase.NORMAL
			)
			var right_phase: int = _get_int_property(
				right,
				&"phase",
				GFSaveScope.Phase.NORMAL
			)
			if left_phase != right_phase:
				return left_phase < right_phase
			return String(_get_source_key_for_inspection(left)) < String(_get_source_key_for_inspection(right))
	)
	return result


## 递归统计 Scope 与 Source，并追加重复键及配置问题诊断。
## [br]
## @api private
## [br]
func _inspect_scope_recursive(
	scope: GFSaveScope,
	context: Dictionary,
	report: Dictionary,
	scope_path: String
) -> void:
	report["scope_count"] = GFVariantData.get_option_int(report, "scope_count") + 1
	var can_save_scope: bool = _can_save_scope_for_inspection(scope, context)
	var can_load_scope: bool = _can_load_scope_for_inspection(scope, context)
	if can_save_scope:
		report["enabled_scope_count"] = GFVariantData.get_option_int(report, "enabled_scope_count") + 1

	var scope_key: String = String(_get_scope_key_for_inspection(scope))
	_append_dictionary_array_field(
		report,
		"scopes",
		{
			"key": scope_key,
			"path": _get_node_debug_path(scope),
			"can_save": can_save_scope,
			"can_load": can_load_scope,
			"phase": _get_int_property(
				scope,
				&"phase",
				GFSaveScope.Phase.NORMAL
			),
		}
	)

	var source_key_counts: Dictionary = {}
	for source: GFSaveSource in _get_sources_for_scope_for_inspection(scope):
		report["source_count"] = GFVariantData.get_option_int(report, "source_count") + 1
		var can_save_source: bool = _can_save_source_for_inspection(source, context)
		var can_load_source: bool = _can_load_source_for_inspection(source, context)
		if can_save_source:
			report["enabled_source_count"] = GFVariantData.get_option_int(report, "enabled_source_count") + 1

		var source_key: String = _make_scoped_source_key_for_inspection(scope, source)
		source_key_counts[source_key] = GFVariantData.get_option_int(source_key_counts, source_key) + 1
		var target: Node = _get_source_target_node_for_inspection(source)
		var serializer_ids: PackedStringArray = _get_source_serializer_ids_for_inspection(source, target)
		_append_dictionary_array_field(
			report,
			"sources",
			{
				"key": source_key,
				"path": _get_node_debug_path(source),
				"target_path": _get_node_debug_path(target),
				"can_save": can_save_source,
				"can_load": can_load_source,
				"phase": _get_int_property(
					source,
					&"phase",
					GFSaveScope.Phase.NORMAL
				),
				"serializer_ids": serializer_ids,
			}
		)

		if source_key.is_empty():
			_append_diagnostic_issue(
				report,
				"error",
				"empty_source_key",
				scope_path,
				_get_node_debug_path(source),
				"Save source key is empty."
			)
		if (
			can_save_source
			and not _get_node_path_property(source, &"target_node_path").is_empty()
			and target == null
		):
			_append_diagnostic_issue(
				report,
				"warning",
				"missing_target",
				source_key,
				_get_node_debug_path(source),
				"Save source target node is missing."
			)
		if (
			can_save_source
			and target != null
			and (
				_get_bool_property(
					source,
					&"use_registry_serializers",
					false
				)
				or not _get_resource_array_property(source, &"serializers").is_empty()
			)
			and serializer_ids.is_empty()
		):
			_append_diagnostic_issue(
				report,
				"warning",
				"no_matching_serializer",
				source_key,
				_get_node_debug_path(source),
				"No configured serializer supports the target node."
			)

	for source_key_variant: Variant in source_key_counts.keys():
		var count: int = GFVariantData.to_int(source_key_counts[source_key_variant])
		if count > 1:
			_append_diagnostic_issue(
				report,
				"error",
				"duplicate_source_key",
				str(source_key_variant),
				_get_node_debug_path(scope),
				"Duplicate save source key in the same scope."
			)

	var child_scope_key_counts: Dictionary = {}
	for child_scope: GFSaveScope in _get_child_scopes_for_inspection(scope):
		var child_key: String = String(_get_scope_key_for_inspection(child_scope))
		child_scope_key_counts[child_key] = GFVariantData.get_option_int(child_scope_key_counts, child_key) + 1
	for child_key_variant: Variant in child_scope_key_counts.keys():
		var count: int = GFVariantData.to_int(child_scope_key_counts[child_key_variant])
		if count > 1:
			_append_diagnostic_issue(
				report,
				"error",
				"duplicate_scope_key",
				str(child_key_variant),
				_get_node_debug_path(scope),
				"Duplicate child scope key in the same scope."
			)

	for child_scope: GFSaveScope in _get_child_scopes_for_inspection(scope):
		_inspect_scope_recursive(
			child_scope,
			context,
			report,
			"%s/%s"
			% [scope_path, String(_get_scope_key_for_inspection(child_scope))]
		)


## 递归检查载荷中的 Source、子 Scope 结构及当前场景匹配情况。
## [br]
## @api private
## [br]
func _validate_payload_scope_recursive(
	scope: GFSaveScope,
	payload: Dictionary,
	strict: bool,
	report: Dictionary,
	scope_path: String
) -> void:
	report["checked_scope_count"] = GFVariantData.get_option_int(report, "checked_scope_count") + 1
	var severity: String = "error" if strict else "warning"
	_append_payload_scope_descriptor_diagnostics(
		scope,
		payload,
		report,
		scope_path
	)
	_append_duplicate_key_diagnostics(
		scope,
		report,
		scope_path
	)
	var source_index: Dictionary = _index_sources_by_key_for_inspection(scope)
	var source_payload_value: Variant = GFVariantData.get_option_value(
		payload,
		"sources",
		{}
	)
	var source_payloads: Dictionary = GFVariantData.as_dictionary(source_payload_value)
	if not (source_payload_value is Dictionary):
		_append_diagnostic_issue(
			report,
			"error",
			"invalid_sources_payload",
			scope_path,
			_get_node_debug_path(scope),
			"Payload sources must be a Dictionary."
		)
		source_payloads = {}
	for source_key_variant: Variant in source_payloads.keys():
		report["checked_source_count"] = GFVariantData.get_option_int(report, "checked_source_count") + 1
		var source_key: String = str(source_key_variant)
		var source_payload_entry: Variant = source_payloads[source_key_variant]
		if not (source_payload_entry is Dictionary):
			_append_diagnostic_issue(
				report,
				"error",
				"invalid_source_payload",
				source_key,
				_get_node_debug_path(scope),
				"Payload source entry must be a Dictionary."
			)
			continue
		var source_payload: Dictionary = GFVariantData.as_dictionary(source_payload_entry)
		var source_descriptor: Variant = GFVariantData.get_option_value(
			source_payload,
			"descriptor",
			{}
		)
		if not (source_descriptor is Dictionary):
			_append_diagnostic_issue(
				report,
				"error",
				"invalid_source_descriptor",
				source_key,
				_get_node_debug_path(scope),
				"Payload source descriptor must be a Dictionary."
			)
		var source_data: Variant = GFVariantData.get_option_value(
			source_payload,
			"data",
			null
		)
		if not (source_data is Dictionary):
			_append_diagnostic_issue(
				report,
				"error",
				"invalid_source_data",
				source_key,
				_get_node_debug_path(scope),
				"Payload source data must be a Dictionary."
			)
		if not source_index.has(source_key):
			_append_dictionary_array_field(
				report,
				"missing",
				"%s:%s"
				% [scope_path, source_key]
			)
			_append_diagnostic_issue(
				report,
				severity,
				"missing_source",
				source_key,
				_get_node_debug_path(scope),
				"Payload source does not exist in the current scope."
			)

	var child_scope_index: Dictionary = _index_child_scopes_for_inspection(scope)
	var child_payloads_value: Variant = GFVariantData.get_option_value(
		payload,
		"scopes",
		{}
	)
	var child_payloads: Dictionary = GFVariantData.as_dictionary(child_payloads_value)
	if not (child_payloads_value is Dictionary):
		_append_diagnostic_issue(
			report,
			"error",
			"invalid_scopes_payload",
			scope_path,
			_get_node_debug_path(scope),
			"Payload scopes must be a Dictionary."
		)
		child_payloads = {}
	for child_key_variant: Variant in child_payloads.keys():
		var child_key: String = str(child_key_variant)
		var child_scope: GFSaveScope = _get_save_scope_value(GFVariantData.get_option_value(child_scope_index, child_key))
		if child_scope == null:
			_append_dictionary_array_field(
				report,
				"missing",
				"%s/%s"
				% [scope_path, child_key]
			)
			_append_diagnostic_issue(
				report,
				severity,
				"missing_scope",
				child_key,
				_get_node_debug_path(scope),
				"Payload child scope does not exist in the current scope."
			)
			continue

		var child_payload_value: Variant = child_payloads[child_key_variant]
		var child_payload: Dictionary = GFVariantData.as_dictionary(child_payload_value)
		if not (child_payload_value is Dictionary):
			_append_diagnostic_issue(
				report,
				"error",
				"invalid_child_payload",
				child_key,
				_get_node_debug_path(child_scope),
				"Child scope payload must be a Dictionary."
			)
			continue
		_validate_payload_scope_recursive(
			child_scope,
			child_payload,
			strict,
			report,
			"%s/%s"
			% [scope_path, child_key]
		)


## 收集当前节点下的 Source，遇到子 Scope 时停止向其内部递归。
## [br]
## @api private
## [br]
func _collect_sources(current: Node, result: Array[GFSaveSource]) -> void:
	for child: Node in current.get_children():
		if child is GFSaveScope:
			continue
		if child is GFSaveSource:
			var source: GFSaveSource = _get_save_source_value(child)
			if source != null:
				result.append(source)
		_collect_sources(child, result)


## 检查模式下收集节点子树中的 Source，遇到子 Scope 时停止递归。
## [br]
## @api private
## [br]
func _collect_sources_for_inspection(current: Node, result: Array[GFSaveSource]) -> void:
	if current == null:
		return

	for child: Node in current.get_children():
		if child is GFSaveScope:
			continue
		if child is GFSaveSource:
			var source: GFSaveSource = _get_save_source_value(child)
			if source != null:
				result.append(source)
		_collect_sources_for_inspection(child, result)


## 返回直接子节点中的 Scope，并按遍历顺序排序。
## [br]
## @api private
## [br]
func _get_child_scopes(scope: GFSaveScope) -> Array[GFSaveScope]:
	var result: Array[GFSaveScope] = []
	for child: Node in scope.get_children():
		if child is GFSaveScope:
			var child_scope: GFSaveScope = _get_save_scope_value(child)
			if child_scope != null:
				result.append(child_scope)
	result.sort_custom(_compare_scopes_for_traversal)
	return result


## 检查模式下返回节点的直接子 Scope；输入为空时返回空数组。
## [br]
## @api private
## [br]
func _get_child_scopes_for_inspection(scope: Node) -> Array[GFSaveScope]:
	var result: Array[GFSaveScope] = []
	if scope == null:
		return result

	for child: Node in scope.get_children():
		if child is GFSaveScope:
			var child_scope: GFSaveScope = _get_save_scope_value(child)
			if child_scope != null:
				result.append(child_scope)
	result.sort_custom(_compare_scopes_for_traversal)
	return result


## 建立 scoped Source key 到 Source 节点的索引。
## [br]
## @api private
## [br]
func _index_sources_by_key_for_inspection(scope: Node) -> Dictionary:
	var result: Dictionary = {}
	for source: GFSaveSource in _get_sources_for_scope_for_inspection(scope):
		result[_make_scoped_source_key_for_inspection(scope, source)] = source
	return result


## 建立直接子 Scope key 到 Scope 节点的索引。
## [br]
## @api private
## [br]
func _index_child_scopes_for_inspection(scope: Node) -> Dictionary:
	var result: Dictionary = {}
	for child_scope: GFSaveScope in _get_child_scopes_for_inspection(scope):
		result[String(_get_scope_key_for_inspection(child_scope))] = child_scope
	return result


## 统计当前 Scope 的 Source 与子 Scope 键并追加重复项诊断。
## [br]
## @api private
## [br]
func _append_duplicate_key_diagnostics(
	scope: Node,
	report: Dictionary,
	_scope_path: String
) -> void:
	var source_key_counts: Dictionary = _count_source_keys_for_inspection(scope)
	for source_key_variant: Variant in source_key_counts.keys():
		var source_key: String = str(source_key_variant)
		if GFVariantData.get_option_int(source_key_counts, source_key) > 1:
			_append_diagnostic_issue(
				report,
				"error",
				"duplicate_source_key",
				source_key,
				_get_node_debug_path(scope),
				"Duplicate save source key in the same scope."
			)

	var child_scope_key_counts: Dictionary = _count_child_scope_keys_for_inspection(scope)
	for child_key_variant: Variant in child_scope_key_counts.keys():
		var child_key: String = str(child_key_variant)
		if GFVariantData.get_option_int(child_scope_key_counts, child_key) > 1:
			_append_diagnostic_issue(
				report,
				"error",
				"duplicate_scope_key",
				child_key,
				_get_node_debug_path(scope),
				"Duplicate child scope key in the same scope."
			)


## 比较载荷中的 Scope key 与 namespace，并追加不匹配诊断。
## [br]
## @api private
## [br]
func _append_payload_scope_descriptor_diagnostics(
	scope: GFSaveScope,
	payload: Dictionary,
	report: Dictionary,
	scope_path: String
) -> void:
	var descriptor_value: Variant = GFVariantData.get_option_value(
		payload,
		"scope",
		{}
	)
	if not (descriptor_value is Dictionary):
		_append_diagnostic_issue(
			report,
			"error",
			"invalid_scope_descriptor",
			scope_path,
			_get_node_debug_path(scope),
			"Payload scope descriptor must be a Dictionary."
		)
		return
	var descriptor: Dictionary = GFVariantData.as_dictionary(descriptor_value)
	var payload_scope_key: StringName = GFVariantData.get_option_string_name(descriptor, "scope_key")
	if payload_scope_key != &"" and payload_scope_key != _get_scope_key_for_inspection(scope):
		_append_diagnostic_issue(
			report,
			"error",
			"scope_key_mismatch",
			scope_path,
			_get_node_debug_path(scope),
			"Payload scope key does not match the target scope."
		)
	var payload_namespace: StringName = GFVariantData.get_option_string_name(descriptor, "key_namespace")
	var target_namespace: String = String(
		_get_string_name_property(
			scope,
			&"key_namespace",
			&""
		)
	)
	if payload_namespace != &"" and String(payload_namespace) != target_namespace:
		_append_diagnostic_issue(
			report,
			"error",
			"scope_namespace_mismatch",
			scope_path,
			_get_node_debug_path(scope),
			"Payload key namespace does not match the target scope."
		)


## 统计当前 Scope 中各 scoped Source key 的出现次数。
## [br]
## @api private
## [br]
func _count_source_keys_for_inspection(scope: Node) -> Dictionary:
	var result: Dictionary = {}
	for source: GFSaveSource in _get_sources_for_scope_for_inspection(scope):
		var source_key: String = _make_scoped_source_key_for_inspection(scope, source)
		result[source_key] = GFVariantData.get_option_int(result, source_key) + 1
	return result


## 统计当前 Scope 下各直接子 Scope key 的出现次数。
## [br]
## @api private
## [br]
func _count_child_scope_keys_for_inspection(scope: Node) -> Dictionary:
	var result: Dictionary = {}
	for child_scope: GFSaveScope in _get_child_scopes_for_inspection(scope):
		var child_key: String = String(_get_scope_key_for_inspection(child_scope))
		result[child_key] = GFVariantData.get_option_int(result, child_key) + 1
	return result


## 检查载荷格式标识和精确整数格式版本并追加错误。
## [br]
## @api private
## [br]
func _append_apply_format_errors(
	payload: Dictionary,
	errors: Array[String],
	pipeline_context: GFSavePipelineContext
) -> void:
	if GFVariantData.get_option_string(payload, "format") != FORMAT_ID:
		var format_error: String = "Payload format does not match GF save graph."
		errors.append(format_error)
		pipeline_context.add_error(
			format_error,
			{ "kind": "format_mismatch" }
		)
	var format_version_value: Variant = GFVariantData.get_option_value(payload, "format_version")
	var has_integer_format_version: bool = typeof(format_version_value) == TYPE_INT
	if not has_integer_format_version or format_version_value != FORMAT_VERSION:
		var version_error: String = ("Payload uses a future format version newer than this utility." if has_integer_format_version and format_version_value > FORMAT_VERSION else "Payload format version must be the exact current integer version.")
		var version_kind: String = ("future_format_version" if has_integer_format_version and format_version_value > FORMAT_VERSION else "unsupported_format_version")
		errors.append(version_error)
		pipeline_context.add_error(
			version_error,
			{ "kind": version_kind }
		)


## 检查载荷 Scope descriptor 与目标 Scope 的 key 和 namespace。
## [br]
## @api private
## [br]
func _append_apply_scope_descriptor_errors(
	scope: GFSaveScope,
	payload: Dictionary,
	errors: Array[String],
	pipeline_context: GFSavePipelineContext
) -> void:
	var descriptor_value: Variant = GFVariantData.get_option_value(
		payload,
		"scope",
		{}
	)
	if not (descriptor_value is Dictionary):
		var descriptor_error: String = "Invalid save payload: scope must be a Dictionary."
		errors.append(descriptor_error)
		pipeline_context.add_error(
			descriptor_error,
			{ "kind": "invalid_scope_descriptor" }
		)
		return
	var descriptor: Dictionary = GFVariantData.as_dictionary(descriptor_value)
	var payload_scope_key: StringName = GFVariantData.get_option_string_name(descriptor, "scope_key")
	if payload_scope_key != &"" and payload_scope_key != scope.get_scope_key():
		var scope_key_error: String = ("Save payload scope key does not match target scope: %s" % String(payload_scope_key))
		errors.append(scope_key_error)
		pipeline_context.add_error(
			scope_key_error,
			{
				"kind": "scope_key_mismatch",
				"payload_scope_key": String(payload_scope_key),
				"target_scope_key": String(scope.get_scope_key()),
			}
		)
	var payload_namespace: StringName = GFVariantData.get_option_string_name(descriptor, "key_namespace")
	if payload_namespace != &"" and String(payload_namespace) != scope.get_key_prefix():
		var namespace_error: String = ("Save payload key namespace does not match target scope: %s" % String(payload_namespace))
		errors.append(namespace_error)
		pipeline_context.add_error(
			namespace_error,
			{
				"kind": "scope_namespace_mismatch",
				"payload_key_namespace": String(payload_namespace),
				"target_key_namespace": scope.get_key_prefix(),
			}
		)


## 递归预检 Source/子 Scope 载荷、重复键及缺失子 Scope。
## [br]
## @api private
## [br]
func _append_apply_preflight_errors(
	scope: GFSaveScope,
	source_payloads: Dictionary,
	child_payloads: Dictionary,
	strict: bool,
	errors: Array[String],
	missing: Array[String],
	pipeline_context: GFSavePipelineContext,
	scope_path: String
) -> void:
	for source_key_variant: Variant in _sorted_dictionary_keys(source_payloads):
		var source_key: String = str(source_key_variant)
		if not (source_payloads[source_key_variant] is Dictionary):
			var invalid_source_error: String = "Invalid source payload: %s" % source_key
			errors.append(invalid_source_error)
			pipeline_context.add_error(
				invalid_source_error,
				{ "source_key": source_key }
			)
			continue
		var source_payload: Dictionary = GFVariantData.as_dictionary(source_payloads[source_key_variant])
		var descriptor_value: Variant = GFVariantData.get_option_value(
			source_payload,
			"descriptor",
			{}
		)
		if not (descriptor_value is Dictionary):
			var invalid_descriptor_error: String = "Invalid source descriptor payload: %s" % source_key
			errors.append(invalid_descriptor_error)
			pipeline_context.add_error(
				invalid_descriptor_error,
				{ "source_key": source_key }
			)
		var data_value: Variant = GFVariantData.get_option_value(
			source_payload,
			"data",
			null
		)
		if not (data_value is Dictionary):
			var invalid_data_error: String = "Invalid source data payload: %s" % source_key
			errors.append(invalid_data_error)
			pipeline_context.add_error(
				invalid_data_error,
				{ "source_key": source_key }
			)

	for source_key_variant: Variant in _duplicate_keys_from_counts(_count_source_keys_for_inspection(scope)):
		var duplicate_source_key: String = str(source_key_variant)
		var duplicate_source_error: String = "Duplicate source key: %s" % duplicate_source_key
		errors.append(duplicate_source_error)
		pipeline_context.add_error(
			duplicate_source_error,
			{ "scope_key": scope_path, "source_key": duplicate_source_key, }
		)

	for child_key_variant: Variant in _duplicate_keys_from_counts(_count_child_scope_keys_for_inspection(scope)):
		var duplicate_child_key: String = str(child_key_variant)
		var duplicate_child_error: String = "Duplicate child scope key: %s" % duplicate_child_key
		errors.append(duplicate_child_error)
		pipeline_context.add_error(
			duplicate_child_error,
			{ "scope_key": scope_path, "child_scope_key": duplicate_child_key, }
		)

	var child_scope_index: Dictionary = _index_child_scopes_for_inspection(scope)
	for child_key_variant: Variant in _sorted_dictionary_keys(child_payloads):
		var child_key: String = str(child_key_variant)
		var child_payload_value: Variant = child_payloads[child_key_variant]
		if not (child_payload_value is Dictionary):
			var invalid_child_error: String = "Invalid child scope payload: %s" % child_key
			errors.append(invalid_child_error)
			pipeline_context.add_error(
				invalid_child_error,
				{ "scope_key": child_key }
			)
			continue

		var child_scope: GFSaveScope = _get_save_scope_value(GFVariantData.get_option_value(child_scope_index, child_key))
		if child_scope == null:
			missing.append(child_key)
			if strict:
				var missing_scope_error: String = "Missing scope: %s" % child_key
				errors.append(missing_scope_error)
				pipeline_context.add_error(
					missing_scope_error,
					{ "scope_key": child_key }
				)
			continue

		var child_payload: Dictionary = GFVariantData.as_dictionary(child_payload_value)
		var nested_source_payloads_value: Variant = GFVariantData.get_option_value(
			child_payload,
			"sources",
			{}
		)
		var nested_child_payloads_value: Variant = GFVariantData.get_option_value(
			child_payload,
			"scopes",
			{}
		)
		if not (nested_source_payloads_value is Dictionary):
			var invalid_nested_sources_error: String = "Invalid save payload: sources must be a Dictionary."
			errors.append(invalid_nested_sources_error)
			pipeline_context.add_error(
				invalid_nested_sources_error,
				{ "scope_key": child_key, }
			)
			continue
		if not (nested_child_payloads_value is Dictionary):
			var invalid_nested_scopes_error: String = "Invalid save payload: scopes must be a Dictionary."
			errors.append(invalid_nested_scopes_error)
			pipeline_context.add_error(
				invalid_nested_scopes_error,
				{ "scope_key": child_key, }
			)
			continue
		_append_apply_preflight_errors(
			child_scope,
			GFVariantData.as_dictionary(nested_source_payloads_value),
			GFVariantData.as_dictionary(nested_child_payloads_value),
			strict,
			errors,
			missing,
			pipeline_context,
			"%s/%s"
			% [scope_path, child_key]
		)


## 返回计数大于一的键，并按文本排序。
## [br]
## @api private
## [br]
func _duplicate_keys_from_counts(counts: Dictionary) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for key_variant: Variant in counts.keys():
		var key: String = str(key_variant)
		if GFVariantData.get_option_int(counts, key) > 1:
			var _append_key: bool = result.append(key)
	result.sort()
	return result


## 返回按字符串表示排序的字典键。
## [br]
## @api private
## [br]
func _sorted_dictionary_keys(data: Dictionary) -> Array:
	var result: Array = data.keys()
	result.sort_custom(
		func(left: Variant, right: Variant) -> bool:
			return str(left) < str(right)
	)
	return result


## 将 Scope key namespace 与 Source key 组合成稳定来源键。
## [br]
## @api private
## [br]
func _make_scoped_source_key(scope: GFSaveScope, source: GFSaveSource) -> String:
	var prefix: String = scope.get_key_prefix()
	var key: String = String(source.get_source_key())
	if prefix.is_empty():
		return key
	return (
		"%s/%s"
		% [prefix, key]
	)


## 检查模式下读取 namespace 与 Source key 并组合来源键。
## [br]
## @api private
## [br]
func _make_scoped_source_key_for_inspection(scope: Node, source: Node) -> String:
	var prefix: String = String(
		_get_string_name_property(
			scope,
			&"key_namespace",
			&""
		)
	)
	var key: String = String(_get_source_key_for_inspection(source))
	if prefix.is_empty():
		return key
	return (
		"%s/%s"
		% [prefix, key]
	)


## 检查模式下读取 Scope key；空值回退到节点名。
## [br]
## @api private
## [br]
func _get_scope_key_for_inspection(scope: Node) -> StringName:
	if scope == null:
		return &""
	return _get_string_name_property(
		scope,
		&"scope_key",
		StringName(scope.name)
	)


## 检查模式下读取 Source key；空值回退到节点名。
## [br]
## @api private
## [br]
func _get_source_key_for_inspection(source: Node) -> StringName:
	if source == null:
		return &""
	return _get_string_name_property(
		source,
		&"source_key",
		StringName(source.name)
	)


## 检查模式下按 enabled 与 save_enabled 判断 Scope 是否可保存。
## [br]
## @api private
## [br]
func _can_save_scope_for_inspection(scope: Node, _context: Dictionary = {}) -> bool:
	return (
		_get_bool_property(
			scope,
			&"enabled",
			true
		)
		and _get_bool_property(
			scope,
			&"save_enabled",
			true
		)
	)


## 检查模式下按 enabled 与 load_enabled 判断 Scope 是否可加载。
## [br]
## @api private
## [br]
func _can_load_scope_for_inspection(scope: Node, _context: Dictionary = {}) -> bool:
	return (
		_get_bool_property(
			scope,
			&"enabled",
			true
		)
		and _get_bool_property(
			scope,
			&"load_enabled",
			true
		)
	)


## 检查模式下按 enabled 与 save_enabled 判断 Source 是否可保存。
## [br]
## @api private
## [br]
func _can_save_source_for_inspection(source: Node, _context: Dictionary = {}) -> bool:
	return (
		_get_bool_property(
			source,
			&"enabled",
			true
		)
		and _get_bool_property(
			source,
			&"save_enabled",
			true
		)
	)


## 检查模式下按 enabled 与 load_enabled 判断 Source 是否可加载。
## [br]
## @api private
## [br]
func _can_load_source_for_inspection(source: Node, _context: Dictionary = {}) -> bool:
	return (
		_get_bool_property(
			source,
			&"enabled",
			true
		)
		and _get_bool_property(
			source,
			&"load_enabled",
			true
		)
	)


## 检查模式下按 target_node_path 读取目标节点，路径为空时使用父节点。
## [br]
## @api private
## [br]
func _get_source_target_node_for_inspection(source: Node) -> Node:
	if source == null:
		return null

	var target_node_path: NodePath = _get_node_path_property(source, &"target_node_path")
	if not target_node_path.is_empty():
		return source.get_node_or_null(target_node_path)
	return source.get_parent()


## 检查模式下列出支持目标节点的局部或注册表序列化器 ID。
## [br]
## @api private
## [br]
func _get_source_serializer_ids_for_inspection(source: Node, target: Node) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if source == null or target == null:
		return result

	var local_serializers: Array[Resource] = _get_resource_array_property(source, &"serializers")
	if not local_serializers.is_empty():
		for serializer: Resource in local_serializers:
			var serializer_id: StringName = _get_serializer_id_for_inspection(serializer)
			if serializer_id != &"":
				_append_packed_string(
					result,
					String(serializer_id)
				)
		return result

	if _get_bool_property(
		source,
		&"use_registry_serializers",
		false
	) and serializer_registry != null:
		for serializer: GFNodeSerializer in serializer_registry.get_serializers_for_node(target):
			if serializer != null:
				_append_packed_string(
					result,
					String(serializer.get_serializer_id())
				)
	return result


## 检查模式下依次从 serializer_id、资源路径和脚本路径读取 ID。
## [br]
## @api private
## [br]
func _get_serializer_id_for_inspection(serializer: Resource) -> StringName:
	if serializer == null:
		return &""

	var serializer_id: StringName = _get_string_name_property(
		serializer,
		&"serializer_id",
		&""
	)
	if serializer_id != &"":
		return serializer_id
	if not serializer.resource_path.is_empty():
		return StringName(serializer.resource_path)

	var script: Script = _get_script_value(serializer.get_script())
	if script != null:
		return StringName(script.resource_path)
	return &""


## 读取对象属性并按非空 StringName 规则收窄。
## [br]
## @api private
## [br]
func _get_string_name_property(
	object: Object,
	property_name: StringName,
	fallback: StringName = &""
) -> StringName:
	if object == null:
		return fallback

	var value: Variant = _read_object_property(
		object,
		property_name,
		fallback
	)
	return _get_non_empty_string_name(value, fallback)


## 读取对象属性并转换为 bool；对象为空时使用回退值。
## [br]
## @api private
## [br]
func _get_bool_property(
	object: Object,
	property_name: StringName,
	fallback: bool = false
) -> bool:
	if object == null:
		return fallback

	var value: Variant = _read_object_property(
		object,
		property_name,
		fallback
	)
	return GFVariantData.to_bool(value, fallback)


## 读取对象属性并转换为 int；对象为空时使用回退值。
## [br]
## @api private
## [br]
func _get_int_property(
	object: Object,
	property_name: StringName,
	fallback: int = 0
) -> int:
	if object == null:
		return fallback

	var value: Variant = _read_object_property(
		object,
		property_name,
		fallback
	)
	return GFVariantData.to_int(value, fallback)


## 读取对象属性并转换为 NodePath；对象为空时返回空路径。
## [br]
## @api private
## [br]
func _get_node_path_property(object: Object, property_name: StringName) -> NodePath:
	if object == null:
		return NodePath("")

	var value: Variant = _read_object_property(
		object,
		property_name,
		NodePath("")
	)
	return _get_node_path_value(value)


## 读取对象数组属性并筛选出 Resource 项。
## [br]
## @api private
## [br]
func _get_resource_array_property(object: Object, property_name: StringName) -> Array[Resource]:
	var result: Array[Resource] = []
	if object == null:
		return result

	var value: Variant = _read_object_property(
		object,
		property_name,
		[]
	)
	if not value is Array:
		return result

	for entry: Variant in GFVariantData.as_array(value):
		var resource: Resource = _get_resource_value(entry)
		if resource != null:
			result.append(resource)
	return result


## 将 Source 或其目标节点的身份描述字段合并到 Source descriptor。
## [br]
## @api private
## [br]
func _merge_identity_descriptor(source: GFSaveSource, descriptor: Dictionary) -> void:
	var identity: GFSaveIdentity = _find_identity(source)
	if identity == null:
		return

	var identity_descriptor: Dictionary = identity.describe_identity()
	for key: Variant in identity_descriptor.keys():
		descriptor[key] = identity_descriptor[key]


## 优先查找 Source 子节点，再查找目标节点子节点中的 GFSaveIdentity。
## [br]
## @api private
## [br]
func _find_identity(source: GFSaveSource) -> GFSaveIdentity:
	for child: Node in source.get_children():
		if child is GFSaveIdentity:
			return _get_save_identity_value(child)

	var target: Node = source.get_target_node()
	if target == null:
		return null
	for child: Node in target.get_children():
		if child is GFSaveIdentity:
			return _get_save_identity_value(child)
	return null


## 仅在允许工厂恢复时创建并挂接实体，记录回滚所有权；工厂通知后复核实例和期望 source key，无法匹配的实体立即移除并释放。
## [br]
## @api private
func _try_create_source_from_payload(
	scope: GFSaveScope,
	source_payload: Dictionary,
	context: Dictionary,
	expected_source_key: String,
	state: ApplyOperationState
) -> GFSaveSource:
	if scope.restore_policy != GFSaveScope.RestorePolicy.ALLOW_FACTORIES:
		return null

	var descriptor: Dictionary = _get_dictionary_field(source_payload, "descriptor")
	var type_key: StringName = _get_non_empty_string_name(GFVariantData.get_option_value(descriptor, "type_key"))
	var factory: GFSaveEntityFactory = _get_entity_factory_value(GFVariantData.get_option_value(_entity_factories, type_key))
	if factory == null:
		return null

	var entity: Node = factory._create_entity(descriptor, context)
	if entity == null:
		return null

	if entity is GFSaveSource:
		scope.add_child(entity)
		_track_created_entity(state, entity)
		factory._after_entity_created(
			entity,
			descriptor,
			context
		)
		if not is_instance_valid(entity):
			return null
		var direct_source: GFSaveSource = _get_save_source_value(entity)
		_align_factory_source_key(
			scope,
			direct_source,
			expected_source_key
		)
		if _make_scoped_source_key(scope, direct_source) != expected_source_key:
			_free_created_entity(entity)
			return null
		return direct_source
	var source: GFSaveSource = _find_first_source(entity)
	if source == null:
		_free_created_entity(entity)
		return null

	scope.add_child(entity)
	_track_created_entity(state, entity)
	factory._after_entity_created(
		entity,
		descriptor,
		context
	)
	if not is_instance_valid(entity) or not is_instance_valid(source):
		return null
	_align_factory_source_key(
		scope,
		source,
		expected_source_key
	)
	if _make_scoped_source_key(scope, source) != expected_source_key:
		_free_created_entity(entity)
		return null
	return source


## 从完整来源键移除 Scope namespace 后写入 Source.source_key。
## [br]
## @api private
## [br]
func _align_factory_source_key(
	scope: GFSaveScope,
	source: GFSaveSource,
	expected_source_key: String
) -> void:
	if (
		scope == null
		or source == null
		or expected_source_key.is_empty()
	):
		return
	var prefix: String = scope.get_key_prefix()
	var local_key: String = expected_source_key
	if not prefix.is_empty():
		var prefix_text: String = "%s/" % prefix
		if expected_source_key.begins_with(prefix_text):
			local_key = expected_source_key.substr(prefix_text.length())
	if local_key.is_empty():
		return
	source.source_key = StringName(local_key)


## 深度优先返回实体节点子树中遇到的第一个 GFSaveSource。
## [br]
## @api private
## [br]
func _find_first_source(root: Node) -> GFSaveSource:
	for child: Node in root.get_children():
		if child is GFSaveSource:
			return _get_save_source_value(child)
		var nested: GFSaveSource = _find_first_source(child)
		if nested != null:
			return nested
	return null


## 从 Source payload descriptor 读取 phase；格式不符时回退到普通阶段。
## [br]
## @api private
## [br]
func _source_payload_phase(source_payload_variant: Variant) -> int:
	if not (source_payload_variant is Dictionary):
		return 0

	var source_payload: Dictionary = GFVariantData.as_dictionary(source_payload_variant)
	var descriptor: Dictionary = _get_dictionary_field(source_payload, "descriptor")
	return GFVariantData.get_option_int(
		descriptor,
		"phase",
		GFSaveScope.Phase.NORMAL
	)


## 从 Scope payload descriptor 读取 phase；格式不符时回退到普通阶段。
## [br]
## @api private
## [br]
func _scope_payload_phase(scope_payload_variant: Variant) -> int:
	if not (scope_payload_variant is Dictionary):
		return GFSaveScope.Phase.NORMAL

	var scope_payload: Dictionary = GFVariantData.as_dictionary(scope_payload_variant)
	var descriptor: Dictionary = _get_dictionary_field(scope_payload, "scope")
	return GFVariantData.get_option_int(
		descriptor,
		"phase",
		GFSaveScope.Phase.NORMAL
	)


## 按 Source payload phase、再按键文本比较排序顺序。
## [br]
## @api private
## [br]
func _compare_source_payload_keys(
	left: Variant,
	right: Variant,
	source_payloads: Dictionary
) -> bool:
	var left_phase: int = _source_payload_phase(GFVariantData.get_option_value(source_payloads, left))
	var right_phase: int = _source_payload_phase(GFVariantData.get_option_value(source_payloads, right))
	if left_phase != right_phase:
		return left_phase < right_phase
	return str(left) < str(right)


## 按子 Scope payload phase、再按键文本比较排序顺序。
## [br]
## @api private
## [br]
func _compare_scope_payload_keys(
	left: Variant,
	right: Variant,
	child_payloads: Dictionary
) -> bool:
	var left_phase: int = _scope_payload_phase(GFVariantData.get_option_value(child_payloads, left))
	var right_phase: int = _scope_payload_phase(GFVariantData.get_option_value(child_payloads, right))
	if left_phase != right_phase:
		return left_phase < right_phase
	return str(left) < str(right)


## 按读取到的 phase、再按 Scope key 比较遍历顺序。
## [br]
## @api private
## [br]
func _compare_scopes_for_traversal(left: GFSaveScope, right: GFSaveScope) -> bool:
	var left_phase: int = _get_int_property(
		left,
		&"phase",
		GFSaveScope.Phase.NORMAL
	)
	var right_phase: int = _get_int_property(
		right,
		&"phase",
		GFSaveScope.Phase.NORMAL
	)
	if left_phase != right_phase:
		return left_phase < right_phase
	return String(_get_scope_key_for_inspection(left)) < String(_get_scope_key_for_inspection(right))


## 构造 Apply 结果并初始化回滚失败和原子恢复状态字段。
## [br]
## @api private
## [br]
func _make_apply_result(
	ok: bool,
	applied: int,
	errors: Array[String],
	missing: Array[String]
) -> Dictionary:
	return {
		"ok": ok,
		"applied": applied,
		"errors": errors,
		"missing": missing,
		"rollback_failures": [],
		"atomicity_restored": true,
	}


## 读取 Dictionary 载荷字段；类型不符时追加错误并返回空字典。
## [br]
## @api private
## [br]
func _get_payload_dictionary_field(
	payload: Dictionary,
	field_name: String,
	errors: Array[String],
	pipeline_context: GFSavePipelineContext,
	issue_kind: String
) -> Dictionary:
	var value: Variant = GFVariantData.get_option_value(
		payload,
		field_name,
		{}
	)
	if value is Dictionary:
		return GFVariantData.as_dictionary(value)

	var error: String = "Invalid save payload: %s must be a Dictionary." % field_name
	errors.append(error)
	pipeline_context.add_error(
		error,
		{ "kind": issue_kind }
	)
	return {}


## 记录已完成的 Scope，并按需把本次拥有的 Pipeline Context 导出到根结果。
## [br]
## @api private
## [br]
func _finish_apply_scope(
	scope: GFSaveScope,
	result: Dictionary,
	context: Dictionary,
	pipeline_context: GFSavePipelineContext,
	owns_pipeline_context: bool
) -> Dictionary:
	_record_pipeline_event(
		pipeline_context,
		&"apply_scope_finished",
		scope,
		null,
		"",
		{
			"applied": GFVariantData.get_option_int(result, "applied"),
			"error_count": GFVariantData.get_option_array(result, "errors").size(),
			"missing_count": GFVariantData.get_option_array(result, "missing").size(),
		}
	)
	if owns_pipeline_context:
		pipeline_context.finish()
		if GFVariantData.get_option_bool(
			context,
			"include_pipeline_trace",
			false
		):
			result["pipeline_trace"] = pipeline_context.to_dict(true)
	return result


## 仅由事务根按结果执行回滚或派发已排队的 after-load 回调；失败回滚顺序为参与者、既有 source、新建实体，回滚失败单独附在最终报告中。
## [br]
## @api private
func _finalize_apply_scope(
	scope: GFSaveScope,
	payload: Dictionary,
	result: Dictionary,
	context: Dictionary,
	pipeline_context: GFSavePipelineContext,
	owns_pipeline_context: bool,
	state: ApplyOperationState,
	is_transaction_root: bool
) -> Dictionary:
	if not pipeline_steps.is_empty() and is_instance_valid(scope):
		state.after_apply_observers.append(
			_run_after_apply_steps.bind(
				weakref(scope),
				payload,
				result,
				context
			)
		)
	var should_rollback: bool = (
		GFVariantData.get_option_bool(
			context,
			"transactional_apply",
			true
		)
		and not GFVariantData.get_option_bool(
			result,
			"ok",
			false
		)
	)
	if should_rollback and is_transaction_root:
		_rollback_transaction_participants(
			pipeline_context,
			context,
			state
		)
		_rollback_source_snapshots(
			context,
			pipeline_context,
			state
		)
		_rollback_created_entities(state)
	if is_transaction_root:
		if GFVariantData.get_option_bool(
			result,
			"ok",
			false
		):
			_dispatch_after_load_callbacks(state, context)
		else:
			_clear_after_load_callbacks(state)
		result["rollback_failures"] = state.rollback_failures.duplicate(true)
		result["atomicity_restored"] = state.rollback_failures.is_empty()
		for observer: Callable in state.after_apply_observers:
			var _ignored: Variant = observer.call()
		pipeline_context.clear_transaction_participants()

	return _finish_apply_scope(
		scope if is_instance_valid(scope) else null,
		result,
		context,
		pipeline_context,
		owns_pipeline_context
	)


## 将已加载 Source 与当前 Scope 的 after-load 调用数据加入事务状态。
## [br]
## @api private
## [br]
func _queue_after_load_callbacks(
	state: ApplyOperationState,
	loaded_sources: Array[Dictionary],
	scope: GFSaveScope,
	payload: Dictionary
) -> void:
	for loaded_source_entry: Dictionary in loaded_sources:
		var loaded_source: GFSaveSource = _get_save_source_value(GFVariantData.get_option_value(loaded_source_entry, "source"))
		if loaded_source == null or not is_instance_valid(loaded_source):
			continue
		state.after_load_callbacks.append(
			{
				"kind": &"source",
				"target": loaded_source,
				"data": GFVariantData.duplicate_graph(GFVariantData.get_option_value(loaded_source_entry, "data")),
			}
		)
	if scope != null and is_instance_valid(scope):
		state.after_load_callbacks.append(
			{
				"kind": &"scope",
				"target": scope,
				"data": GFVariantData.duplicate_graph(payload),
			}
		)


## 先复制并清空待通知队列，再按记录种类调用仍有效的 source/scope，避免同一队列在回调重入时重复消费。
## [br]
## @api private
func _dispatch_after_load_callbacks(state: ApplyOperationState, context: Dictionary) -> void:
	var callbacks: Array[Dictionary] = state.after_load_callbacks.duplicate()
	state.after_load_callbacks.clear()
	for callback: Dictionary in callbacks:
		var target_value: Variant = GFVariantData.get_option_value(callback, "target")
		if typeof(target_value) != TYPE_OBJECT or not is_instance_valid(target_value):
			continue
		var target: Object = target_value
		var data: Variant = GFVariantData.get_option_value(callback, "data")
		match GFVariantData.get_option_string_name(callback, "kind"):
			&"source":
				if target is GFSaveSource:
					var source: GFSaveSource = target
					source._after_load(data, context)
			&"scope":
				if target is GFSaveScope and data is Dictionary:
					var callback_scope: GFSaveScope = target
					callback_scope._after_load(
						GFVariantData.as_dictionary(data),
						context
					)


## 清空事务状态中的 after-load 回调队列。
## [br]
## @api private
## [br]
func _clear_after_load_callbacks(state: ApplyOperationState) -> void:
	state.after_load_callbacks.clear()


## 按参与者列表运行指定事务阶段；成功记事件，失败逐项追加带参与者和阶段信息的错误，不在首个失败处中止遍历。
## [br]
## @api private
func _append_transaction_participant_errors(
	pipeline_context: GFSavePipelineContext,
	context: Dictionary,
	stage: StringName,
	errors: Array[String]
) -> void:
	if pipeline_context == null:
		return

	var participants: Array[GFSaveTransactionParticipant] = pipeline_context.get_transaction_participants()
	for participant: GFSaveTransactionParticipant in participants:
		if participant == null:
			continue
		var result: Dictionary = _run_transaction_participant_stage(
			participant,
			context,
			stage
		)
		if GFVariantData.get_option_bool(
			result,
			"ok",
			false
		):
			_record_pipeline_event(
				pipeline_context,
				_transaction_stage_to_event(stage),
				null,
				null,
				"",
				{ "participant_id": String(participant.participant_id), }
			)
			continue

		var participant_errors: Array[String] = GFVariantData.to_string_array(
			GFVariantData.get_option_value(
				result,
				"errors",
				[]
			)
		)
		if participant_errors.is_empty():
			participant_errors.append("Save transaction participant failed.")
		for participant_error: String in participant_errors:
			var message: String = (
				"%s %s failed: %s"
				% [
					_get_transaction_participant_label(participant),
					String(stage),
					participant_error,
				]
			)
			errors.append(message)
			pipeline_context.add_error(
				message,
				{ "participant_id": String(participant.participant_id), "stage": String(stage), }
			)


## 按登记逆序调用参与者 rollback，继续收集所有失败到操作状态和 pipeline；成功与失败均不在此清除参与者列表。
## [br]
## @api private
func _rollback_transaction_participants(
	pipeline_context: GFSavePipelineContext,
	context: Dictionary,
	state: ApplyOperationState
) -> void:
	if pipeline_context == null:
		return

	var participants: Array[GFSaveTransactionParticipant] = pipeline_context.get_transaction_participants()
	for index: int in range(
		participants.size() - 1,
		-1,
		-1
	):
		var participant: GFSaveTransactionParticipant = participants[index]
		if participant == null:
			continue
		var result: Dictionary = participant.rollback(context)
		if GFVariantData.get_option_bool(
			result,
			"ok",
			false
		):
			_record_pipeline_event(
				pipeline_context,
				&"transaction_participant_rolled_back",
				null,
				null,
				"",
				{ "participant_id": String(participant.participant_id), }
			)
			continue

		var participant_errors: Array[String] = GFVariantData.to_string_array(
			GFVariantData.get_option_value(
				result,
				"errors",
				[]
			)
		)
		if participant_errors.is_empty():
			participant_errors.append("Save transaction participant rollback failed.")
		for participant_error: String in participant_errors:
			var rollback_message: String = (
				"%s rollback failed: %s"
				% [_get_transaction_participant_label(participant), participant_error,]
			)
			state.rollback_failures.append(
				{
					"kind": &"transaction_participant",
					"participant_id": participant.participant_id,
					"error": participant_error,
				}
			)
			pipeline_context.add_error(
				rollback_message,
				{ "participant_id": String(participant.participant_id), "stage": "rollback", }
			)


## 按阶段名称调用事务参与者的 prepare 或 commit 方法。
## [br]
## @api private
## [br]
func _run_transaction_participant_stage(
	participant: GFSaveTransactionParticipant,
	context: Dictionary,
	stage: StringName
) -> Dictionary:
	match stage:
		&"prepare":
			return participant.prepare(context)
		&"commit":
			return participant.commit(context)
		_:
			return participant.make_result(
				false,
				["Unknown transaction participant stage: %s" % String(stage)]
			)


## 将 prepare 或 commit 阶段映射为对应的 pipeline 事件名。
## [br]
## @api private
## [br]
func _transaction_stage_to_event(stage: StringName) -> StringName:
	match stage:
		&"prepare":
			return &"transaction_participant_prepared"
		&"commit":
			return &"transaction_participant_committed"
		_:
			return &"transaction_participant_stage_finished"


## 根据事务参与者 ID 构造错误标签。
## [br]
## @api private
## [br]
func _get_transaction_participant_label(participant: GFSaveTransactionParticipant) -> String:
	if participant == null:
		return "Save transaction participant"
	if participant.participant_id != &"":
		return "Save transaction participant %s" % String(participant.participant_id)
	return "Save transaction participant"


## 为既有 Source 捕获可恢复旧值和引用根；新增流程错误或非字典结果必须在 mutation 前失败，合法空字典仍可作为快照。
## [br]
## @api private
func _track_source_snapshot(
	context: Dictionary,
	source: GFSaveSource,
	state: ApplyOperationState
) -> bool:
	if (
		not GFVariantData.get_option_bool(
			context,
			"transactional_apply",
			true
		)
		or source == null
		or not is_instance_valid(source)
		or _source_snapshot_exists(state, source)
		or _is_created_entity_or_descendant(state, source)
	):
		return true

	var pipeline_context: GFSavePipelineContext = _get_pipeline_context(context)
	var preceding_error_count: int = pipeline_context.errors.size() if pipeline_context != null else 0
	var snapshot_data: Variant = source._gather_save_data(context, serializer_registry)
	if not snapshot_data is Dictionary:
		return false
	if pipeline_context != null and pipeline_context.errors.size() > preceding_error_count:
		return false
	state.source_snapshots.append(
		{
			"source": source,
			"source_key": source.get_source_key(),
			"data": GFVariantData.duplicate_graph(snapshot_data),
			"reference_root": context.get(GFVariantReferenceCodec.OPTION_ROOT_NODE),
		}
	)
	return true


## 检查事务状态是否已包含指定 Source 对象的快照。
## [br]
## @api private
## [br]
func _source_snapshot_exists(state: ApplyOperationState, source: GFSaveSource) -> bool:
	for snapshot: Dictionary in state.source_snapshots:
		var snapshot_source: GFSaveSource = _get_save_source_value(GFVariantData.get_option_value(snapshot, "source"))
		if snapshot_source == source:
			return true
	return false


## 逆序恢复捕获的 source 数据，并在浅复制上下文中恢复各自引用根；无效 source 或应用失败均计入 rollback_failures，最后清空快照列表。
## [br]
## @api private
func _rollback_source_snapshots(
	context: Dictionary,
	pipeline_context: GFSavePipelineContext,
	state: ApplyOperationState
) -> void:
	for index: int in range(
		state.source_snapshots.size() - 1,
		-1,
		-1
	):
		var snapshot: Dictionary = state.source_snapshots[index]
		var source: GFSaveSource = _get_save_source_value(GFVariantData.get_option_value(snapshot, "source"))
		var source_key: StringName = GFVariantData.get_option_string_name(snapshot, "source_key")
		if source == null or not is_instance_valid(source):
			state.rollback_failures.append(
				{
					"kind": &"source",
					"source_key": source_key,
					"error": "Source became invalid before rollback.",
				}
			)
			continue
		var snapshot_data: Variant = GFVariantData.get_option_value(snapshot, "data")
		var rollback_context: Dictionary = context.duplicate()
		rollback_context[GFVariantReferenceCodec.OPTION_ROOT_NODE] = snapshot.get("reference_root")
		var result: Dictionary = GFVariantData.as_dictionary(
			source._apply_save_data(
				snapshot_data,
				rollback_context,
				serializer_registry
			)
		)
		if not GFVariantData.get_option_bool(
			result,
			"ok",
			false
		):
			var rollback_error: String = "Source rollback failed: %s" % String(source_key)
			state.rollback_failures.append(
				{
					"kind": &"source",
					"source_key": source_key,
					"error": rollback_error,
					"errors": GFVariantData.to_string_array(
						GFVariantData.get_option_value(
							result,
							"errors",
							[]
						)
					),
				}
			)
			pipeline_context.add_error(
				rollback_error,
				{ "source_key": String(source_key), }
			)
	state.source_snapshots.clear()


## 将尚未登记的恢复实体加入事务创建列表。
## [br]
## @api private
## [br]
func _track_created_entity(state: ApplyOperationState, entity: Node) -> void:
	if not state.created_entities.has(entity):
		state.created_entities.append(entity)


## 逆序释放本次创建且仍有效的实体，完成后清空创建记录。
## [br]
## @api private
func _rollback_created_entities(state: ApplyOperationState) -> void:
	for index: int in range(
		state.created_entities.size() - 1,
		-1,
		-1
	):
		var entity: Node = state.created_entities[index]
		if not is_instance_valid(entity):
			continue
		_free_created_entity(entity)
	state.created_entities.clear()


## 检查节点是否为事务创建实体或其后代节点。
## [br]
## @api private
## [br]
func _is_created_entity_or_descendant(state: ApplyOperationState, node: Node) -> bool:
	if node == null:
		return false
	for entity: Node in state.created_entities:
		if not is_instance_valid(entity):
			continue
		if entity == node or entity.is_ancestor_of(node):
			return true
	return false


## 将仍有效的实体从父节点移除后立即 free；仅用于本轮拥有的创建实体。
## [br]
## @api private
func _free_created_entity(entity: Node) -> void:
	if not is_instance_valid(entity):
		return

	var parent: Node = entity.get_parent()
	if parent != null:
		parent.remove_child(entity)
	entity.free()


## 若上下文没有 PipelineContext，则复制上下文并创建一个新的流程上下文。
## [br]
## @api private
## [br]
func _ensure_pipeline_context(
	context: Dictionary,
	operation: StringName,
	scope: GFSaveScope
) -> Dictionary:
	if _has_pipeline_context(context):
		return context

	var result: Dictionary = context.duplicate()
	var shared: Dictionary = _get_dictionary_field(result, "pipeline_shared")
	result["pipeline_context"] = create_pipeline_context(
		operation,
		scope,
		shared
	)
	return result


## 检查调用上下文是否含有 GFSavePipelineContext。
## [br]
## @api private
## [br]
func _has_pipeline_context(context: Dictionary) -> bool:
	return GFVariantData.get_option_value(context, "pipeline_context") is GFSavePipelineContext


## 从调用上下文读取 GFSavePipelineContext。
## [br]
## @api private
## [br]
func _get_pipeline_context(context: Dictionary) -> GFSavePipelineContext:
	return _get_pipeline_context_value(GFVariantData.get_option_value(context, "pipeline_context"))


## 按 pipeline_steps 顺序执行启用步骤的 before-gather 钩子。
## [br]
## @api private
## [br]
func _run_before_gather_steps(scope: GFSaveScope, context: Dictionary) -> void:
	for step: GFSavePipelineStep in pipeline_steps:
		if step != null and step.enabled:
			_record_pipeline_step_event(
				context,
				&"before_gather_step",
				scope,
				step
			)
			step._before_gather_scope(scope, context)


## 按 pipeline_steps 顺序执行 after-gather 钩子并传递 Dictionary 结果。
## [br]
## @api private
## [br]
func _run_after_gather_steps(
	scope: GFSaveScope,
	payload: Dictionary,
	context: Dictionary
) -> Dictionary:
	var result: Dictionary = payload
	for step: GFSavePipelineStep in pipeline_steps:
		if step == null or not step.enabled:
			continue
		_record_pipeline_step_event(
			context,
			&"after_gather_step",
			scope,
			step
		)
		var next_payload: Variant = step._after_gather_scope(
			scope,
			result,
			context
		)
		if next_payload is Dictionary:
			result = GFVariantData.as_dictionary(next_payload)
	return result


## 按 pipeline_steps 顺序执行 before-apply 钩子并传递 Dictionary 结果。
## [br]
## @api private
## [br]
func _run_before_apply_steps(
	scope: GFSaveScope,
	payload: Dictionary,
	context: Dictionary
) -> Dictionary:
	var result: Dictionary = payload
	for step: GFSavePipelineStep in pipeline_steps:
		if step == null or not step.enabled:
			continue
		_record_pipeline_step_event(
			context,
			&"before_apply_step",
			scope,
			step
		)
		var next_payload: Variant = step._before_apply_scope(
			scope,
			result,
			context
		)
		if next_payload is Dictionary:
			result = GFVariantData.as_dictionary(next_payload)
	return result


## 根事务收尾后通知仍然存在的 Scope。每步读取独立的结果和载荷副本，诊断写入共享 Pipeline Context。
## [br]
## @api private
## [br]
func _run_after_apply_steps(
	scope_ref: WeakRef,
	payload: Dictionary,
	result: Dictionary,
	context: Dictionary
) -> void:
	for step: GFSavePipelineStep in pipeline_steps:
		var scope_value: Variant = scope_ref.get_ref()
		if not scope_value is GFSaveScope:
			return
		var scope: GFSaveScope = scope_value
		if step == null or not step.enabled:
			continue
		_record_pipeline_step_event(
			context,
			&"after_apply_step",
			scope,
			step
		)
		var _ignored: Variant = step._after_apply_scope(
			scope,
			payload.duplicate(true),
			result.duplicate(true),
			context.duplicate()
		)


## 读取 pipeline step 脚本路径并记录该步骤阶段事件。
## [br]
## @api private
## [br]
func _record_pipeline_step_event(
	context: Dictionary,
	stage: StringName,
	scope: GFSaveScope,
	step: GFSavePipelineStep
) -> void:
	var pipeline_context: GFSavePipelineContext = _get_pipeline_context(context)
	if pipeline_context == null:
		return
	var step_script: Script = _get_script_value(step.get_script())
	_record_pipeline_event(
		pipeline_context,
		stage,
		scope,
		null,
		"",
		{ "step_id": step.step_id, "step_script": step_script.resource_path if step_script != null else "", }
	)


## 获取本地架构中的 GFStorageUtility。
## [br]
## @api private
## [br]
func _get_storage_utility() -> GFStorageUtility:
	return _get_storage_utility_value(get_utility(GFStorageUtility))


## 将不可持久化值的路径和错误内容写入 Godot 错误日志。
## [br]
## @api private
## [br]
func _push_persisted_validation_error(label: String, report: Dictionary) -> void:
	push_error(
		"[GFSaveGraphUtility][save_graph_utility.unpersistable_value] save_scope failed: %s at %s cannot be persisted: %s."
		% [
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


## 获取支持目标节点的局部序列化器 ID，或启用时获取注册表 ID。
## [br]
## @api private
## [br]
func _get_source_serializer_ids(source: GFSaveSource, target: Node) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if target == null:
		return result

	if not source.serializers.is_empty():
		for serializer: GFNodeSerializer in source.serializers:
			if serializer != null and serializer.supports_node(target):
				_append_packed_string(
					result,
					String(serializer.get_serializer_id())
				)
		return result

	if source.use_registry_serializers and serializer_registry != null:
		for serializer: GFNodeSerializer in serializer_registry.get_serializers_for_node(target):
			if serializer != null:
				_append_packed_string(
					result,
					String(serializer.get_serializer_id())
				)
	return result


## 使用验证报告脚本追加带 key 与 path 的诊断问题。
## [br]
## @api private
## [br]
func _append_diagnostic_issue(
	report: Dictionary,
	severity: String,
	kind: String,
	key: String,
	path: String,
	message: String
) -> void:
	var issue: Dictionary = _GF_VALIDATION_REPORT_DICTIONARY_SCRIPT.append_issue(
		report,
		severity,
		StringName(kind),
		message,
		{ "key": key, "path": path, }
	)
	if not issue.is_empty():
		return


## 检查报告中是否没有 severity 为 error 的问题。
## [br]
## @api private
## [br]
func _report_has_no_error_issues(report: Dictionary) -> bool:
	for issue_variant: Variant in GFVariantData.get_option_array(report, "issues"):
		var issue: Dictionary = GFVariantData.as_dictionary(issue_variant)
		if not issue.is_empty() and GFVariantData.get_option_string(issue, "severity") == "error":
			return false
	return true


## 获取节点在 SceneTree 中的路径；不在树中时使用节点名。
## [br]
## @api private
## [br]
func _get_node_debug_path(node: Node) -> String:
	if node == null:
		return ""
	if node.is_inside_tree():
		return String(node.get_path())
	return node.name


# --- 内部类 ---

## 单次应用事务持有的回滚状态。
## [br]
## @api framework_internal
class ApplyOperationState extends RefCounted:
	## 同次同步读取保留的只读输入投影；未从 Storage 加载的 apply 不持有该结果。
	## [br]
	## @api framework_internal
	var json_projection: GFStorageReadResult = null

	## 原生槽位的物理 JSON 会再转义一层属性片段中的字典。
	## [br]
	## @api framework_internal
	var native_projection: bool = false

	## 回滚捕获失败后逐层停止后续兄弟 Scope mutation；普通 apply 失败不设置此状态。
	## [br]
	## @api framework_internal
	var snapshot_capture_failed: bool = false

	## 本次事务创建、失败时需要释放的实体。
	## [br]
	## @api framework_internal
	## [br]
	## @schema created_entities: Array[Node] containing entities created by the active apply transaction.
	var created_entities: Array[Node] = []

	## 应用前捕获的 Source 状态快照。
	## [br]
	## @api framework_internal
	## [br]
	## @schema source_snapshots: Array[Dictionary] with source and snapshot entries used for rollback.
	var source_snapshots: Array[Dictionary] = []

	## 成功提交后执行的 after-load 回调记录。
	## [br]
	## @api framework_internal
	## [br]
	## @schema after_load_callbacks: Array[Dictionary] with callback owner and invocation data.
	var after_load_callbacks: Array[Dictionary] = []

	## 按子 Scope 在先的顺序登记观察回调，直到根事务完成提交或回滚才派发。
	## [br]
	## @api framework_internal
	var after_apply_observers: Array[Callable] = []

	## 回滚阶段产生的结构化失败记录。
	## [br]
	## @api framework_internal
	## [br]
	## @schema rollback_failures: Array[Dictionary] describing each rollback failure.
	var rollback_failures: Array[Dictionary] = []
