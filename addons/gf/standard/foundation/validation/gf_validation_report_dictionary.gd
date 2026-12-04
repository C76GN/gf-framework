## GFValidationReportDictionary: 通用校验报告字典辅助。
##
## 提供字典报告的追加、归一化、统计和严重级别提升工具，便于字典式报告
## 接入 `GFValidationIssue` / `GFValidationReport` 使用的标准字段。
## [br]
## @api public
## [br]
## @category runtime_service
## [br]
## @since 3.17.0
class_name GFValidationReportDictionary
extends RefCounted


# --- 常量 ---

## 用于静态调用问题序列化及严重级别转换的内部脚本引用。
## [br]
## @api private
## [br]
const _GF_VALIDATION_ISSUE_SCRIPT: Script = preload("res://addons/gf/standard/foundation/validation/gf_validation_issue.gd")

## 用于构造校验报告实例的内部脚本引用。
## [br]
## @api private
## [br]
const _GF_VALIDATION_REPORT_SCRIPT = preload("res://addons/gf/standard/foundation/validation/gf_validation_report.gd")

## 用于转换源码定位范围的内部脚本引用。
## [br]
## @api private
## [br]
const _GF_SOURCE_SPAN_SCRIPT = preload("res://addons/gf/standard/foundation/validation/gf_source_span.gd")


# --- 公共方法 ---

## 将任意问题转换为字典。
## [br]
## @api public
## [br]
## @param issue: GFValidationIssue 或问题字典。
## [br]
## @schema issue: Variant accepting GFValidationIssue or Dictionary issue payload.
## [br]
## @param include_empty_fields: 为 true 时包含空的可选字段。
## [br]
## @return 问题字典。
## [br]
## @schema return: Dictionary serialized issue payload.
static func issue_to_dict(issue: Variant, include_empty_fields: bool = false) -> Dictionary:
	var issue_instance: RefCounted = _get_script_instance(issue, _GF_VALIDATION_ISSUE_SCRIPT)
	if issue_instance != null:
		return _call_dictionary(
			issue_instance,
			&"to_dict",
			[include_empty_fields]
		)
	if issue is Dictionary:
		var issue_data: Dictionary = issue
		if issue_data.is_empty():
			return {}
		var normalized_issue: RefCounted = _make_validation_issue()
		if normalized_issue == null:
			return {}
		_call_void(
			normalized_issue,
			&"apply_dict",
			[issue_data]
		)
		return _call_dictionary(
			normalized_issue,
			&"to_dict",
			[include_empty_fields]
		)
	return {}


## 将报告字典转换为 GFValidationReport。
## [br]
## @api public
## [br]
## @param data: 输入字典。
## [br]
## @schema data: Dictionary report payload.
## [br]
## @return 新报告。
static func report_from_dict(data: Dictionary) -> RefCounted:
	var report: RefCounted = _make_validation_report()
	if report == null:
		return null
	_call_void(
		report,
		&"apply_dict",
		[data]
	)
	return report


## 向字典报告追加问题。
## [br]
## @api public
## [br]
## @param report: 目标报告字典。
## [br]
## @schema report: Dictionary report payload mutated in place.
## [br]
## @param severity: 严重级别，可传入 Severity、int 或字符串。
## [br]
## @schema severity: Variant accepting GFValidationIssue.Severity, int, String, or StringName.
## [br]
## @param kind: 问题类别。
## [br]
## @param message: 问题说明。
## [br]
## @schema message: String or GFDiagnosticMessage record.
## [br]
## @param fields: 附加字段，例如 key、path、row_key、metadata。
## [br]
## @schema fields: Dictionary additional issue fields.
## [br]
## @return 追加的问题字典。
## [br]
## @schema return: Dictionary appended issue payload.
static func append_issue(
	report: Dictionary,
	severity: Variant,
	kind: StringName,
	message: Variant,
	fields: Dictionary = {}
) -> Dictionary:
	var issue: Dictionary = { "severity": _severity_to_string(severity), "kind": String(kind), }
	GFDiagnosticMessage.set_field(
		issue,
		"message",
		message
	)
	for field_key: Variant in fields.keys():
		var field_name: String = GFVariantData.to_text(field_key)
		if (
			field_name == "severity"
			or field_name == "kind"
			or field_name == "message"
			or field_name == "message_diagnostic"
		):
			continue
		issue[field_key] = GFVariantData.duplicate_graph(fields[field_key])

	var issues: Array = _get_issue_array(report)
	issues.append(issue)
	return issue


## 向字典报告追加带源码定位的问题。
## [br]
## @api public
## [br]
## @param report: 目标报告字典。
## [br]
## @schema report: Dictionary report payload mutated in place.
## [br]
## @param severity: 严重级别，可传入 Severity、int 或字符串。
## [br]
## @schema severity: Variant accepting GFValidationIssue.Severity, int, String, or StringName.
## [br]
## @param kind: 问题类别。
## [br]
## @param message: 问题说明。
## [br]
## @param source_span: GFSourceSpan 或兼容字典。
## [br]
## @schema source_span: Variant accepting GFSourceSpan or Dictionary span payload.
## [br]
## @param fields: 附加字段，例如 key、path、row_key、metadata。
## [br]
## @schema fields: Dictionary additional issue fields.
## [br]
## @return 追加的问题字典。
## [br]
## @schema return: Dictionary appended issue payload.
static func append_source_issue(
	report: Dictionary,
	severity: Variant,
	kind: StringName,
	message: String,
	source_span: Variant,
	fields: Dictionary = {}
) -> Dictionary:
	var merged_fields: Dictionary = fields.duplicate(true)
	var span_dict: Dictionary = _source_span_to_dict(source_span)
	for field_key: Variant in span_dict.keys():
		merged_fields[field_key] = GFVariantData.duplicate_graph(span_dict[field_key])
	if not span_dict.is_empty():
		merged_fields["source_span"] = span_dict.duplicate(true)
	return append_issue(
		report,
		severity,
		kind,
		message,
		merged_fields
	)


## 合并另一份字典报告的问题。target 与 source 相同，或二者共享同一个 issues Array
## 时，不重复合并 issues，避免别名输入在遍历期间放大；显式 copy_fields 仍正常复制。
## [br]
## @api public
## [br]
## @since 4.4.0
## [br]
## @param target: 目标报告字典，会被当前方法修改。
## [br]
## @param source: 来源报告字典，不会被当前方法修改。
## [br]
## @param options: 可选合并设置；copy_fields 指定需要从 source 复制到 target 的字段名。
## [br]
## @schema target: Dictionary report payload mutated in place.
## [br]
## @schema source: Dictionary report payload copied from.
## [br]
## @schema options: Dictionary may contain copy_fields as PackedStringArray or Array[String].
## [br]
## @return 同一个目标报告字典。
## [br]
## @schema return: Dictionary merged report payload.
static func merge_report(
	target: Dictionary,
	source: Dictionary,
	options: Dictionary = {}
) -> Dictionary:
	if is_same(target, source):
		return target
	var target_issues: Array = _get_issue_array(target)
	var source_issues: Array = GFVariantData.as_array(
		GFVariantData.get_option_value(
			source,
			"issues",
			[]
		)
	)
	if not is_same(target_issues, source_issues):
		for issue_variant: Variant in source_issues:
			var issue: Dictionary = issue_to_dict(issue_variant)
			if issue.is_empty():
				continue
			target_issues.append(issue)
	target["issues"] = target_issues

	for field_name: String in _to_packed_string_array(
		GFVariantData.get_option_value(
			options,
			"copy_fields",
			PackedStringArray()
		)
	):
		if not _has_text_key(source, field_name):
			continue
		target[field_name] = GFVariantData.duplicate_graph(GFVariantData.get_option_value(source, field_name))
	return target


## 重新计算字典报告的统计字段。
## [br]
## @api public
## [br]
## @param report: 目标报告字典。
## [br]
## @schema report: Dictionary report payload mutated in place.
## [br]
## @param subject: 摘要主题；为空时使用 report.subject 或 Validation report。
## [br]
## @param options: 可选控制，支持 summary_subject_key、next_actions、fallback_action、no_action、include_info_count、warnings_as_errors、promote_warning_kinds。
## [br]
## @schema options: Dictionary controlling report finalization.
## [br]
## @return 同一个报告字典。
## [br]
## @schema return: Dictionary finalized report payload.
static func finalize_report(
	report: Dictionary,
	subject: String = "",
	options: Dictionary = {}
) -> Dictionary:
	var error_count: int = 0
	var warning_count: int = 0
	var info_count: int = 0
	var issue_counts_by_kind: Dictionary = {}
	var issues: Array = _get_issue_array(report)
	var normalized_issues: Array = []
	for issue_variant: Variant in issues:
		var issue: Dictionary = issue_to_dict(issue_variant)
		if issue.is_empty():
			continue
		normalized_issues.append(issue)

		var kind_key: String = _get_issue_kind(issue)
		issue_counts_by_kind[kind_key] = GFVariantData.get_option_int(
			issue_counts_by_kind,
			kind_key,
			0
		) + 1

		match _get_effective_severity(issue, options):
			"error":
				error_count += 1
			"warning":
				warning_count += 1
			"info":
				info_count += 1

	report["issues"] = normalized_issues
	report["error_count"] = error_count
	report["warning_count"] = warning_count
	if GFVariantData.get_option_bool(
		options,
		"include_info_count",
		report.has("info_count")
	):
		report["info_count"] = info_count
	report[GFResultDictionary.KEY_ISSUE_COUNT] = normalized_issues.size()
	report["issue_counts_by_kind"] = issue_counts_by_kind
	report[GFResultDictionary.KEY_OK] = error_count == 0
	report[GFResultDictionary.KEY_HEALTHY] = error_count == 0 and warning_count == 0

	var summary_subject: String = subject
	if summary_subject.is_empty():
		summary_subject = GFVariantData.get_option_string(report, "subject")
	GFDiagnosticMessage.set_field(
		report,
		GFResultDictionary.KEY_SUMMARY,
		GFValidationReport.summary_diagnostic(
			summary_subject,
			error_count,
			warning_count,
			GFVariantData.get_option_string(options, "summary_subject_key")
		)
	)

	var next_actions: Dictionary = GFVariantData.get_option_dictionary(options, "next_actions")
	var fallback_action: String = GFVariantData.get_option_string(
		options,
		"fallback_action",
		"Review the first reported issue."
	)
	var no_action: String = GFVariantData.get_option_string(
		options,
		"no_action",
		"No action required."
	)
	report[GFResultDictionary.KEY_NEXT_ACTION] = get_next_action(
		report,
		next_actions,
		fallback_action,
		no_action,
		options
	)
	return report


## 生成摘要文本。
## [br]
## @api public
## [br]
## @since 3.17.0
## [br]
## @param subject: 摘要主题。
## [br]
## @param error_count: 错误数量。
## [br]
## @param warning_count: 警告数量。
## [br]
## @return 摘要文本。
static func make_summary(
	subject: String,
	error_count: int,
	warning_count: int
) -> String:
	var diagnostic: Dictionary = GFValidationReport.summary_diagnostic(
		subject,
		error_count,
		warning_count
	)
	return str(diagnostic["message"])


## 获取报告下一步建议。
## [br]
## @api public
## [br]
## @param report: 报告字典。
## [br]
## @schema report: Dictionary report payload.
## [br]
## @param action_map: 按问题类别映射的建议文本。
## [br]
## @schema action_map: Dictionary keyed by issue kind with action text values.
## [br]
## @param fallback_action: 存在问题但未命中映射时返回的建议。
## [br]
## @param no_action: 没有问题时返回的建议。
## [br]
## @param options: 严重级别计算选项。
## [br]
## @schema options: Dictionary severity evaluation options.
## [br]
## @return 建议文本。
static func get_next_action(
	report: Dictionary,
	action_map: Dictionary = {},
	fallback_action: String = "Review the first reported issue.",
	no_action: String = "No action required.",
	options: Dictionary = {}
) -> String:
	var issue: Dictionary = _get_first_issue_by_priority(report, options)
	if issue.is_empty():
		return no_action

	var kind_key: String = _get_issue_kind(issue)
	if action_map.has(kind_key):
		return GFVariantData.to_text(action_map[kind_key])
	var kind_name: StringName = StringName(kind_key)
	if action_map.has(kind_name):
		return GFVariantData.to_text(action_map[kind_name])
	return fallback_action


## 检查报告是否包含错误。
## [br]
## @api public
## [br]
## @param report: 报告字典。
## [br]
## @schema report: Dictionary report payload.
## [br]
## @param options: 严重级别计算选项。
## [br]
## @schema options: Dictionary severity evaluation options.
## [br]
## @return 存在错误时返回 true。
static func has_error_issues(report: Dictionary, options: Dictionary = {}) -> bool:
	for issue_variant: Variant in _get_issue_array(report):
		var issue: Dictionary = issue_to_dict(issue_variant)
		if not issue.is_empty() and _get_effective_severity(issue, options) == "error":
			return true
	return false


## 生成稳定的问题指纹，用于项目工具的忽略项、基线和 CI 差异比较。
## [br]
## @api public
## [br]
## @since 3.19.0
## [br]
## @param issue: GFValidationIssue 或兼容问题字典。
## [br]
## @schema issue: Variant accepting GFValidationIssue or Dictionary issue payload.
## [br]
## @param fields: 参与指纹计算的字段；为空时使用 severity、kind、path、source_path、key 和 message。
## [br]
## @return: 问题指纹；输入无效、包含运行时身份值或超过稳定遍历预算时返回空字符串。
static func make_issue_fingerprint(issue: Variant, fields: PackedStringArray = PackedStringArray()) -> String:
	var issue_data: Dictionary = issue_to_dict(issue)
	if issue_data.is_empty():
		return ""

	var selected_fields: PackedStringArray = fields.duplicate()
	if selected_fields.is_empty():
		selected_fields = PackedStringArray(
			[
				"severity",
				"kind",
				"path",
				"source_path",
				"key",
				"message",
			]
		)

	var parts: PackedStringArray = PackedStringArray()
	var fingerprint_state: Dictionary = { "node_count": 0 }
	for field_name: String in selected_fields:
		var field_value: Variant = GFVariantData.get_option_value(issue_data, field_name)
		if not _is_stable_fingerprint_value(
			field_value,
			[],
			0,
			fingerprint_state
		):
			return ""
		var encoded_field: String = _fingerprint_value(field_value)
		if encoded_field.is_empty():
			return ""
		_append_packed_string(
			parts,
			"%s=%s"
			% [field_name, encoded_field,]
		)
	return "|".join(parts)


## 返回应用忽略项和基线后的报告副本。
## [br]
## @api public
## [br]
## @param report: 输入报告字典，不会被修改。
## [br]
## @schema report: Dictionary report payload.
## [br]
## @param options: 可选过滤设置，支持 ignored_kinds、ignored_paths、ignored_path_patterns、ignored_keys、ignored_fingerprints、baseline_fingerprints、baseline_issues、fingerprint_fields、include_filter_summary。
## [br]
## @schema options: Dictionary issue filtering options.
## [br]
## @return 过滤并重新 finalize 的报告副本。
## [br]
## @schema return: Dictionary finalized report payload.
static func filter_issues(report: Dictionary, options: Dictionary = {}) -> Dictionary:
	var filtered_report: Dictionary = report.duplicate(true)
	var source_issues: Array = _get_issue_array(filtered_report)
	var retained_issues: Array = []
	var filtered_count: int = 0
	var filter_context: Dictionary = _make_filter_context(options)
	for issue_variant: Variant in source_issues:
		var issue: Dictionary = issue_to_dict(issue_variant)
		if issue.is_empty():
			continue
		if _issue_matches_filter(issue, filter_context):
			filtered_count += 1
			continue
		retained_issues.append(issue)

	filtered_report["issues"] = retained_issues
	if GFVariantData.get_option_bool(
		options,
		"include_filter_summary",
		true
	):
		filtered_report["original_issue_count"] = source_issues.size()
		filtered_report["filtered_issue_count"] = filtered_count

	var subject: String = GFVariantData.to_text(
		GFVariantData.get_option_value(
			options,
			"subject",
			GFVariantData.get_option_string(filtered_report, "subject")
		)
	)
	return finalize_report(
		filtered_report,
		subject,
		options
	)


## 将报告中的警告提升为错误。
## [br]
## @api public
## [br]
## @param report: 报告字典。
## [br]
## @schema report: Dictionary report payload mutated in place.
## [br]
## @param kinds: 为空时提升全部警告；否则只提升匹配类别。
## [br]
## @return 同一个报告字典。
## [br]
## @schema return: Dictionary report payload mutated in place.
static func promote_warnings(report: Dictionary, kinds: PackedStringArray = PackedStringArray()) -> Dictionary:
	for issue_variant: Variant in _get_issue_array(report):
		var validation_issue: RefCounted = _get_script_instance(issue_variant, _GF_VALIDATION_ISSUE_SCRIPT)
		if validation_issue != null:
			var kind_key: String = GFVariantData.to_text(validation_issue.call(&"get_kind_key"))
			if (
				GFVariantData.to_bool(validation_issue.call(&"is_warning"))
				and (
					kinds.is_empty()
					or kinds.has(kind_key)
				)
			):
				validation_issue.set(
					"severity",
					_error_severity_value()
				)
			continue
		if issue_variant is Dictionary:
			var issue: Dictionary = issue_variant
			if _severity_to_string(
				GFVariantData.get_option_value(
					issue,
					"severity",
					""
				)
			) != "warning":
				continue
			if kinds.is_empty() or kinds.has(_get_issue_kind(issue)):
				issue["severity"] = "error"
	return report


# --- 私有/辅助方法 ---

## 读取报告 issues 数组；字段不是 Array 时创建空数组并写回报告。
## [br]
## @api private
## [br]
static func _get_issue_array(report: Dictionary) -> Array:
	var issues_variant: Variant = GFVariantData.get_option_value(
		report,
		"issues",
		[]
	)
	if not (issues_variant is Array):
		var empty_issues: Array = []
		report["issues"] = empty_issues
		return empty_issues
	var issues: Array = issues_variant
	report["issues"] = issues
	return issues


## 把源码范围对象或兼容字典转换为带元数据的源码范围字典。
## [br]
## @api private
## [br]
static func _source_span_to_dict(source_span: Variant) -> Dictionary:
	var source_span_instance: RefCounted = _get_script_instance(source_span, _GF_SOURCE_SPAN_SCRIPT)
	if source_span_instance != null:
		return _call_dictionary(
			source_span_instance,
			&"to_dict",
			[false, true]
		)
	if source_span is Dictionary:
		var span: RefCounted = _make_source_span()
		if span == null:
			return {}
		var source_span_data: Dictionary = source_span
		_call_void(
			span,
			&"apply_dict",
			[source_span_data]
		)
		return _call_dictionary(
			span,
			&"to_dict",
			[false, true]
		)
	return {}


## 按 warnings_as_errors 或提升类别选项把符合条件的警告视为错误。
## [br]
## @api private
## [br]
static func _get_effective_severity(issue: Dictionary, options: Dictionary) -> String:
	var severity_name: String = _severity_to_string(
		GFVariantData.get_option_value(
			issue,
			"severity",
			"error"
		)
	)
	if severity_name == "warning":
		if GFVariantData.get_option_bool(
			options,
			"warnings_as_errors",
			false
		):
			return "error"
		if _kind_is_promoted(
			_get_issue_kind(issue),
			GFVariantData.get_option_value(
				options,
				"promote_warning_kinds",
				PackedStringArray()
			)
		):
			return "error"
	return severity_name


## 检查问题类别是否出现在 PackedStringArray 或 Array 提升列表中。
## [br]
## @api private
## [br]
static func _kind_is_promoted(kind_key: String, promoted_kinds: Variant) -> bool:
	if promoted_kinds is PackedStringArray:
		var promoted_names: PackedStringArray = promoted_kinds
		return promoted_names.has(kind_key)
	if promoted_kinds is Array:
		var promoted_values: Array = promoted_kinds
		return promoted_values.has(kind_key) or promoted_values.has(StringName(kind_key))
	return false


## 读取问题 kind 并转成文本；空值时使用 unknown。
## [br]
## @api private
## [br]
static func _get_issue_kind(issue: Dictionary) -> String:
	var kind_value: Variant = GFVariantData.get_option_value(
		issue,
		"kind",
		"unknown"
	)
	var kind_text: String = GFVariantData.to_text(kind_value)
	return kind_text if not kind_text.is_empty() else "unknown"


## 依次返回有效错误、有效警告或首个可转换的问题字典。
## [br]
## @api private
## [br]
static func _get_first_issue_by_priority(report: Dictionary, options: Dictionary) -> Dictionary:
	for issue_variant: Variant in _get_issue_array(report):
		var issue: Dictionary = issue_to_dict(issue_variant)
		if not issue.is_empty() and _get_effective_severity(issue, options) == "error":
			return issue
	for issue_variant: Variant in _get_issue_array(report):
		var issue: Dictionary = issue_to_dict(issue_variant)
		if not issue.is_empty() and _get_effective_severity(issue, options) == "warning":
			return issue
	for issue_variant: Variant in _get_issue_array(report):
		var issue: Dictionary = issue_to_dict(issue_variant)
		if not issue.is_empty():
			return issue
	return {}


## 构造忽略类别、键、路径、路径模式和指纹所需的查找上下文。
## [br]
## @api private
## [br]
static func _make_filter_context(options: Dictionary) -> Dictionary:
	var fingerprint_fields: PackedStringArray = _to_packed_string_array(
		GFVariantData.get_option_value(
			options,
			"fingerprint_fields",
			PackedStringArray()
		)
	)
	return {
		"ignored_kinds": _make_string_lookup(
			GFVariantData.get_option_value(
				options,
				"ignored_kinds",
				PackedStringArray()
			)
		),
		"ignored_keys": _make_string_lookup(
			GFVariantData.get_option_value(
				options,
				"ignored_keys",
				PackedStringArray()
			)
		),
		"ignored_paths": _make_string_lookup(
			GFVariantData.get_option_value(
				options,
				"ignored_paths",
				PackedStringArray()
			)
		),
		"ignored_path_regexes": _make_path_pattern_regexes(
			GFVariantData.get_option_value(
				options,
				"ignored_path_patterns",
				PackedStringArray()
			)
		),
		"fingerprint_fields": fingerprint_fields,
		"fingerprints": _make_filter_fingerprint_lookup(options, fingerprint_fields),
	}


## 按类别、键、路径、源码路径或指纹判断问题是否命中过滤项。
## [br]
## @api private
## [br]
static func _issue_matches_filter(issue: Dictionary, filter_context: Dictionary) -> bool:
	var kind: String = _get_issue_kind(issue)
	var ignored_kinds: Dictionary = GFVariantData.get_option_dictionary(filter_context, "ignored_kinds")
	if _lookup_has_value(ignored_kinds, kind):
		return true
	var ignored_keys: Dictionary = GFVariantData.get_option_dictionary(filter_context, "ignored_keys")
	if _lookup_has_value(
		ignored_keys,
		GFVariantData.get_option_string(issue, "key")
	):
		return true

	var path: String = GFVariantData.get_option_string(issue, "path")
	var source_path: String = GFVariantData.get_option_string(issue, "source_path")
	var ignored_paths: Dictionary = GFVariantData.get_option_dictionary(filter_context, "ignored_paths")
	if _lookup_has_value(ignored_paths, path) or _lookup_has_value(ignored_paths, source_path):
		return true
	var path_regexes: Array = GFVariantData.get_option_array(filter_context, "ignored_path_regexes")
	if _path_matches_compiled_patterns(path, path_regexes):
		return true
	if _path_matches_compiled_patterns(source_path, path_regexes):
		return true

	var fingerprint_fields: PackedStringArray = GFVariantData.get_option_packed_string_array(filter_context, "fingerprint_fields")
	var issue_fingerprint: String = make_issue_fingerprint(issue, fingerprint_fields)
	var fingerprints: Dictionary = GFVariantData.get_option_dictionary(filter_context, "fingerprints")
	if _lookup_has_value(fingerprints, issue_fingerprint):
		return true
	return false


## 合并显式忽略指纹、基线指纹及基线问题生成的指纹。
## [br]
## @api private
## [br]
static func _make_filter_fingerprint_lookup(options: Dictionary, fingerprint_fields: PackedStringArray) -> Dictionary:
	var lookup: Dictionary = _make_string_lookup(
		GFVariantData.get_option_value(
			options,
			"ignored_fingerprints",
			PackedStringArray()
		)
	)
	for fingerprint: String in _to_packed_string_array(
		GFVariantData.get_option_value(
			options,
			"baseline_fingerprints",
			PackedStringArray()
		)
	):
		if not fingerprint.is_empty():
			lookup[fingerprint] = true

	var baseline_issues: Array = GFVariantData.get_option_array(options, "baseline_issues")
	for issue_variant: Variant in baseline_issues:
		var fingerprint: String = make_issue_fingerprint(issue_variant, fingerprint_fields)
		if not fingerprint.is_empty():
			lookup[fingerprint] = true
	return lookup


## 把字符串数组形式的值转换为非空字符串键查找字典。
## [br]
## @api private
## [br]
static func _make_string_lookup(value: Variant) -> Dictionary:
	var lookup: Dictionary = {}
	for item: String in _to_packed_string_array(value):
		if not item.is_empty():
			lookup[item] = true
	return lookup


## 仅当查询文本非空且查找字典含有该键时返回 true。
## [br]
## @api private
## [br]
static func _lookup_has_value(lookup: Dictionary, value: String) -> bool:
	return not value.is_empty() and lookup.has(value)


## 检查字典是否含指定字符串键或同名 StringName 键。
## [br]
## @api private
## [br]
static func _has_text_key(data: Dictionary, key: String) -> bool:
	return data.has(key) or data.has(StringName(key))


## 把 PackedStringArray、Array、String 或 StringName 转为字符串数组。
## [br]
## @api private
## [br]
static func _to_packed_string_array(value: Variant) -> PackedStringArray:
	if value is PackedStringArray:
		var packed_value: PackedStringArray = value
		return packed_value.duplicate()
	var result: PackedStringArray = PackedStringArray()
	if value is Array:
		var values: Array = value
		for item: Variant in values:
			var text: String = GFVariantData.to_text(item)
			if not text.is_empty():
				_append_packed_string(result, text)
	elif value is String or value is StringName:
		var text: String = GFVariantData.to_text(value)
		if not text.is_empty():
			_append_packed_string(result, text)
	return result


## 将路径与给定 glob 模式编译后逐一匹配。
## [br]
## @api private
## [br]
static func _path_matches_patterns(path: String, patterns: Variant) -> bool:
	if path.is_empty():
		return false
	return _path_matches_compiled_patterns(
		path,
		_make_path_pattern_regexes(patterns)
	)


## 把非空 glob 模式转为带首尾锚点的正则，跳过编译失败项。
## [br]
## @api private
## [br]
static func _make_path_pattern_regexes(patterns: Variant) -> Array[RegEx]:
	var regexes: Array[RegEx] = []
	for pattern: String in _to_packed_string_array(patterns):
		if pattern.is_empty():
			continue
		var regex: RegEx = RegEx.new()
		if regex.compile("^%s$" % _glob_to_regex(pattern)) != OK:
			continue
		regexes.append(regex)
	return regexes


## 对非空路径逐一搜索有效 RegEx 并在首个匹配时返回 true。
## [br]
## @api private
## [br]
static func _path_matches_compiled_patterns(path: String, regexes: Array) -> bool:
	if path.is_empty():
		return false
	for regex_variant: Variant in regexes:
		if regex_variant is RegEx:
			var regex: RegEx = regex_variant
			if regex.search(path) != null:
				return true
	return false


## 将单星号转换为不跨斜线匹配、双星号转换为任意文本，并转义正则元字符。
## [br]
## @api private
## [br]
static func _glob_to_regex(pattern: String) -> String:
	var result: String = ""
	var index: int = 0
	while index < pattern.length():
		var character: String = pattern.substr(index, 1)
		if character == "*":
			if index + 1 < pattern.length() and pattern.substr(
				index + 1,
				1
			) == "*":
				result += ".*"
				index += 2
			else:
				result += "[^/]*"
				index += 1
			continue
		if character == "?":
			result += "."
		elif "\\.+^$()[]{}|".contains(character):
			result += "\\%s" % character
		else:
			result += character
		index += 1
	return result


## 仅序列化完整的 JSON 兼容编码；预算或类型失败返回空，不能用降级标记匹配基线。
## [br]
## @api private
## [br]
static func _fingerprint_value(value: Variant) -> String:
	var encoded: Dictionary = GFVariantJsonCodec.variant_to_json_compatible_result(
		value,
		{ "unsupported": "null", }
	)
	if not GFVariantData.get_option_bool(encoded, "ok"):
		return ""
	return JSON.stringify(
		GFVariantData.get_option_value(encoded, "value"),
		"",
		true
	)


## 递归检查允许用于指纹的值类型，并限制深度和节点数以避免无界遍历。
## [br]
## @api private
## [br]
static func _is_stable_fingerprint_value(
	value: Variant,
	active_containers: Array,
	depth: int,
	state: Dictionary
) -> bool:
	const MAX_FINGERPRINT_DEPTH: int = 64
	const MAX_FINGERPRINT_NODES: int = 16_384
	if depth > MAX_FINGERPRINT_DEPTH:
		return false
	var node_count: int = GFVariantData.get_option_int(state, "node_count") + 1
	if node_count > MAX_FINGERPRINT_NODES:
		return false
	state["node_count"] = node_count

	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
			return true
		TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_VECTOR4, TYPE_VECTOR4I:
			return true
		TYPE_RECT2, TYPE_RECT2I, TYPE_COLOR, TYPE_PLANE, TYPE_QUATERNION, TYPE_AABB, TYPE_BASIS:
			return true
		TYPE_TRANSFORM2D, TYPE_TRANSFORM3D:
			return true
		TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY:
			return true
		TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY:
			return true
		TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_COLOR_ARRAY:
			return true
		TYPE_PACKED_VECTOR4_ARRAY:
			return true
		TYPE_ARRAY:
			if _fingerprint_active_contains(active_containers, value):
				return true
			active_containers.append(value)
			var array_value: Array = value
			for item: Variant in array_value:
				if not _is_stable_fingerprint_value(
					item,
					active_containers,
					depth + 1,
					state
				):
					var _removed_unstable_array: Variant = active_containers.pop_back()
					return false
			var _removed_stable_array: Variant = active_containers.pop_back()
			return true
		TYPE_DICTIONARY:
			if _fingerprint_active_contains(active_containers, value):
				return true
			active_containers.append(value)
			var dictionary_value: Dictionary = value
			for key: Variant in dictionary_value.keys():
				if not _is_stable_fingerprint_value(
					key,
					active_containers,
					depth + 1,
					state
				):
					var _removed_unstable_dictionary_key: Variant = active_containers.pop_back()
					return false
				if not _is_stable_fingerprint_value(
					dictionary_value[key],
					active_containers,
					depth + 1,
					state
				):
					var _removed_unstable_dictionary_value: Variant = active_containers.pop_back()
					return false
			var _removed_stable_dictionary: Variant = active_containers.pop_back()
			return true
	return false


## 按实例身份检查容器是否已在当前递归路径中。
## [br]
## @api private
## [br]
static func _fingerprint_active_contains(active_containers: Array, value: Variant) -> bool:
	for active_value: Variant in active_containers:
		if is_same(active_value, value):
			return true
	return false


## 仅当对象继承自指定脚本且为 RefCounted 时返回该实例。
## [br]
## @api private
## [br]
static func _get_script_instance(value: Variant, expected_script: Script) -> RefCounted:
	if not (value is RefCounted):
		return null
	var instance: RefCounted = value
	if _script_matches(instance, expected_script):
		return instance
	return null


## 沿脚本继承链检查是否包含指定基脚本。
## [br]
## @api private
## [br]
static func _script_matches(instance: Object, expected_script: Script) -> bool:
	var script_value: Variant = instance.get_script()
	if not (script_value is Script):
		return false
	var current_script: Script = script_value
	while current_script != null:
		if current_script == expected_script:
			return true
		current_script = current_script.get_base_script()
	return false


## 创建新的 GFValidationIssue 实例。
## [br]
## @api private
## [br]
static func _make_validation_issue() -> RefCounted:
	return GFValidationIssue.new()


## 创建新的 GFValidationReport 实例。
## [br]
## @api private
## [br]
static func _make_validation_report() -> RefCounted:
	return GFValidationReport.new()


## 创建新的 GFSourceSpan 实例。
## [br]
## @api private
## [br]
static func _make_source_span() -> RefCounted:
	return GFSourceSpan.new()


## 对非空实例调用指定方法并把结果规范化为字典。
## [br]
## @api private
## [br]
static func _call_dictionary(
	instance: RefCounted,
	method_name: StringName,
	arguments: Array = []
) -> Dictionary:
	if instance == null:
		return {}
	var result: Variant = instance.callv(method_name, arguments)
	return GFVariantData.as_dictionary(result)


## 对非空实例调用指定方法并忽略返回值。
## [br]
## @api private
## [br]
static func _call_void(
	instance: RefCounted,
	method_name: StringName,
	arguments: Array = []
) -> void:
	if instance == null:
		return
	var _result: Variant = instance.callv(method_name, arguments)


## 通过问题脚本转换严重级别为文本，无法得到文本时使用 error。
## [br]
## @api private
## [br]
static func _severity_to_string(value: Variant) -> String:
	var severity_value: Variant = _GF_VALIDATION_ISSUE_SCRIPT.call(&"severity_to_string", value)
	var severity_name: String = GFVariantData.to_text(severity_value, "error")
	return severity_name if not severity_name.is_empty() else "error"


## 通过问题脚本归一化 error 严重级别并返回整数值。
## [br]
## @api private
## [br]
static func _error_severity_value() -> int:
	var severity_value: Variant = _GF_VALIDATION_ISSUE_SCRIPT.call(&"normalize_severity", "error")
	return GFVariantData.to_int(severity_value, 2)


## 向 PackedStringArray 追加一段文本。
## [br]
## @api private
## [br]
static func _append_packed_string(target: PackedStringArray, value: String) -> void:
	var appended: bool = target.append(value)
	if appended:
		return
