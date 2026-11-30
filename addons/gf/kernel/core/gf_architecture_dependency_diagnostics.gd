## 将生命周期计划的依赖快照转换为架构诊断报告。
## [br]
## @api framework_internal
## [br]
## @category internal_helper
## [br]
## @layer kernel/core
class_name GFArchitectureDependencyDiagnostics
extends RefCounted


# --- 常量 ---

## 安全读取内部字典和 Variant 值。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")


# --- 框架内部方法 ---

## 返回无法取得生命周期计划时的诊断结果。
## [br]
## @api framework_internal
## [br]
## @return: 带有 missing_lifecycle_plan 错误的空模块报告。
## [br]
## @schema return: Dictionary，含 module_count、modules、resolved_dependencies、missing_dependencies、issues、ok 和 next_action。
static func missing_plan() -> Dictionary:
	var report: DependencyDiagnosticsReport = DependencyDiagnosticsReport.new("Architecture dependencies")
	var _issue: Dictionary = report.add_error(&"missing_lifecycle_plan", "Architecture dependency diagnostics could not build a lifecycle plan.")
	var empty: Array[Dictionary] = []
	return report.to_dict(
		{
			"module_count": 0,
			"modules": empty,
			"resolved_dependencies": empty.duplicate(),
			"missing_dependencies": empty.duplicate(),
		},
		_get_dependency_diagnostics_report_options()
	)


## 将同一次生命周期计划的只读快照投影为可查询的依赖报告。
## [br]
## @api framework_internal
## [br]
## @param module_snapshots: 同一计划记录的全部本地模块。
## [br]
## @param dependency_records: 计划中逐项依赖的解析结果。
## [br]
## @param diagnostics: 计划编译期间收集的诊断。
## [br]
## @param diagnostics_truncated: 计划收集的诊断是否达到数量上限。
## [br]
## @return: 包含模块、依赖状态和诊断条目的报告。
## [br]
## @schema module_snapshots: Array[Dictionary]，记录 module_kind、module_key、module_script、module_instance 和 dependencies。
## [br]
## @schema dependency_records: Array[Dictionary]，记录依赖模块、脚本、状态、作用域及解析实例。
## [br]
## @schema diagnostics: Array[Dictionary]，记录 code、message 和受影响的模块与依赖。
## [br]
## @schema return: Dictionary，含 module_count、modules、resolved_dependencies、missing_dependencies、issues、ok 和 next_action。
static func from_snapshot(
	module_snapshots: Array[Dictionary],
	dependency_records: Array[Dictionary],
	diagnostics: Array[Dictionary],
	diagnostics_truncated: bool
) -> Dictionary:
	var report: DependencyDiagnosticsReport = DependencyDiagnosticsReport.new("Architecture dependencies")
	var modules: Array[Dictionary] = []
	var modules_by_key: Dictionary = {}
	var resolved_dependencies: Array[Dictionary] = []
	var missing_dependencies: Array[Dictionary] = []
	for snapshot: Dictionary in module_snapshots:
		var module_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(snapshot, "module_key")
		var module_script: Script = _get_dictionary_script(snapshot, "module_script")
		var module_instance: Object = _get_dictionary_object(snapshot, "module_instance")
		var dependency_map: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(snapshot, "dependencies")
		var module_record: Dictionary = {
			"kind": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(snapshot, "module_kind"),
			"module_key": module_key,
			"script": script_debug_key(module_script, module_instance),
			"instance": instance_debug_key(module_instance),
			"dependencies": _dependency_map_to_keys(dependency_map),
			"resolved_dependencies": [],
			"missing_dependencies": [],
		}
		modules.append(module_record)
		modules_by_key[module_key] = module_record

	for source_record: Dictionary in dependency_records:
		var dependency_record: Dictionary = _make_plan_dependency_diagnostic_record(source_record)
		var module_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(source_record, "module_key")
		var module_record: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(modules_by_key, module_key)
		if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(dependency_record, "resolved"):
			resolved_dependencies.append(dependency_record)
			if not module_record.is_empty():
				var module_resolved: Array = _GF_VARIANT_ACCESS_SCRIPT.get_option_array(module_record, "resolved_dependencies")
				module_resolved.append(dependency_record)
		else:
			missing_dependencies.append(dependency_record)
			if not module_record.is_empty():
				var module_missing: Array = _GF_VARIANT_ACCESS_SCRIPT.get_option_array(module_record, "missing_dependencies")
				module_missing.append(dependency_record)

	for diagnostic: Dictionary in diagnostics:
		_append_lifecycle_plan_dependency_issue(report, diagnostic)

	return report.to_dict(
		{
			"module_count": modules.size(),
			"modules": modules,
			"resolved_dependencies": resolved_dependencies,
			"missing_dependencies": missing_dependencies,
			"diagnostics_truncated": diagnostics_truncated,
		},
		_get_dependency_diagnostics_report_options()
	)


## 优先返回全局类名或脚本资源路径；缺少脚本键时回退实例脚本路径/instance id，均不可用时返回空串。
## [br]
## @api framework_internal
## [br]
## @param script_cls: 优先使用的脚本。
## [br]
## @param instance: 脚本缺失时用于定位资源或实例的可选对象。
## [br]
## @return: 脚本全局名、资源路径或实例标识。
static func script_debug_key(script_cls: Script, instance: Object = null) -> String:
	if script_cls != null:
		var global_name: StringName = script_cls.get_global_name()
		if global_name != &"":
			return String(global_name)
		if not script_cls.resource_path.is_empty():
			return script_cls.resource_path
	if instance != null:
		var instance_script: Script = _get_instance_script(instance)
		if instance_script != null and not instance_script.resource_path.is_empty():
			return instance_script.resource_path
		return "Instance:%d" % instance.get_instance_id()
	return ""


## 返回实例脚本的调试键；实例为空时为 null，缺少脚本键时使用 instance id。
## [br]
## @api framework_internal
## [br]
## @param instance: 待描述的实例。
## [br]
## @return: 实例的调试标识，空实例返回字符串 null。
static func instance_debug_key(instance: Object) -> String:
	if instance == null:
		return "null"
	var script: Script = _get_instance_script(instance)
	if script != null:
		return script_debug_key(script, instance)
	return "Instance:%d" % instance.get_instance_id()


# --- 私有/辅助方法 ---

## 从单条依赖诊断中提取模块、解析范围、实例标识和父链循环信息。
## [br]
## @api private
static func _make_plan_dependency_diagnostic_record(source: Dictionary) -> Dictionary:
	var status: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		source,
		"status",
		"invalid"
	)
	var scope: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		source,
		"scope",
		"missing"
	)
	if status == "parent_cycle":
		scope = "parent_cycle"
	var dependency_script: Script = _get_dictionary_script(source, "dependency_script")
	var resolved_instance: Object = _get_dictionary_object(source, "resolved_instance")
	var registered_script: Script = _get_dictionary_script(source, "registered_script")
	return {
		"module_kind": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(source, "module_kind"),
		"module": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(source, "module_key"),
		"kind": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(source, "dependency_kind"),
		"script": script_debug_key(dependency_script),
		"resolved": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(source, "resolved"),
		"status": status,
		"scope": scope,
		"resolved_instance": instance_debug_key(resolved_instance),
		"architecture_depth": _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
			source,
			"architecture_depth",
			-1
		),
		"resolution_kind": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(source, "resolution_kind"),
		"registered_script": script_debug_key(registered_script),
		"parent_chain_cycle_detected": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(source, "parent_chain_cycle_detected"),
		"cycle_architecture": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(source, "cycle_architecture"),
		"cycle_depth": _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
			source,
			"cycle_depth",
			-1
		),
		"cycle_start_depth": _GF_VARIANT_ACCESS_SCRIPT.get_option_int(
			source,
			"cycle_start_depth",
			-1
		),
		"reason": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(source, "reason"),
	}


## 将 plan 诊断转换为 DependencyDiagnosticsReport 条目，并把内部字段放入 metadata。
## [br]
## @api private
static func _append_lifecycle_plan_dependency_issue(report: DependencyDiagnosticsReport, diagnostic: Dictionary) -> void:
	var source_code: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		diagnostic,
		"code",
		"invalid_dependency_resolution"
	)
	var dependency_kind: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(diagnostic, "dependency_kind")
	var public_code: StringName = StringName(source_code)
	if source_code == "missing_dependency":
		public_code = StringName("missing_%s_dependency" % _dependency_kind_to_singular(dependency_kind))
	elif source_code == "parent_dependency_cycle":
		public_code = &"dependency_parent_chain_cycle"
	var metadata: Dictionary = diagnostic.duplicate(true)
	for field_name: String in [
		"code",
		"severity",
		"module_key",
		"dependency_key",
		"message",
	]:
		var _removed_field: bool = metadata.erase(field_name)
	var _issue: Dictionary = report.add_error(
		public_code,
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			diagnostic,
			"message",
			"Architecture lifecycle dependency plan is invalid."
		),
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(diagnostic, "module_key"),
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(diagnostic, "dependency_key"),
		metadata
	)


## 生成 dependency diagnostics 报告使用的隐藏字段、后续动作和回退说明选项。
## [br]
## @api private
static func _get_dependency_diagnostics_report_options() -> Dictionary:
	return {
		"include_subject": false,
		"include_metadata": false,
		"include_info_count": false,
		"include_issue_count": false,
		"next_actions": _get_dependency_diagnostics_next_actions(),
		"fallback_action": "Review the first reported architecture dependency issue.",
	}


## 从依赖映射读取指定类别的 Array；字段不是 Array 时返回空数组。
## [br]
## @api private
static func _get_dependency_script_array(dependencies: Dictionary, dependency_kind: String) -> Array:
	var raw_value: Variant = _GF_VARIANT_ACCESS_SCRIPT.get_option_value(
		dependencies,
		dependency_kind,
		[]
	)
	if raw_value is Array:
		var dependency_scripts: Array = raw_value
		return dependency_scripts
	return []


## 将各类依赖脚本列表转换为可读调试键，并保留 models/systems/utilities/factories 四类键。
## [br]
## @api private
static func _dependency_map_to_keys(dependencies: Dictionary) -> Dictionary:
	return {
		"models": _script_array_to_debug_keys(_get_dependency_script_array(dependencies, "models")),
		"systems": _script_array_to_debug_keys(_get_dependency_script_array(dependencies, "systems")),
		"utilities": _script_array_to_debug_keys(_get_dependency_script_array(dependencies, "utilities")),
		"factories": _script_array_to_debug_keys(_get_dependency_script_array(dependencies, "factories")),
	}


## 忽略非 Script 项，收集脚本调试键并排序后返回。
## [br]
## @api private
static func _script_array_to_debug_keys(scripts: Array) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	for script_variant: Variant in scripts:
		if not script_variant is Script:
			continue
		var script: Script = script_variant
		var _added: bool = result.append(script_debug_key(script))
	result.sort()
	return result


## 将已知复数依赖类别转换为单数名称，未知类别统一返回 dependency。
## [br]
## @api private
static func _dependency_kind_to_singular(dependency_kind: String) -> String:
	match dependency_kind:
		"models":
			return "model"
		"systems":
			return "system"
		"utilities":
			return "utility"
		"factories":
			return "factory"
		_:
			return "dependency"


## 返回依赖诊断 issue kind 到建议修复动作的静态映射。
## [br]
## @api private
static func _get_dependency_diagnostics_next_actions() -> Dictionary:
	return {
		"missing_model_dependency": "Register the required Model locally or in an allowed parent architecture.",
		"missing_system_dependency": "Register the required System locally or in an allowed parent architecture.",
		"missing_utility_dependency": "Register the required Utility locally or in an allowed parent architecture.",
		"missing_factory_dependency": "Register the required factory before the dependent module requests it.",
		"stale_alias_dependency": "Repair or remove the stale local alias before resolving the dependency.",
		"ambiguous_dependency": "Register an explicit alias that selects one local implementation.",
		"dependency_parent_chain_cycle": "Repair the architecture parent chain before compiling lifecycle dependencies.",
		"dependency_cycle": "Remove the local lifecycle dependency cycle.",
		"invalid_dependency_hook_return": "Return Array[Script] from the typed dependency hook.",
		"invalid_dependency_type": "Declared dependencies should contain only Script values.",
		"invalid_dependency_resolution": "Repair the dependency resolver contract before initialization.",
	}


## 从快照字段读取模块脚本。
## [br]
## @api private
static func _get_dictionary_script(source: Dictionary, key: String) -> Script:
	var value: Variant = source.get(key)
	return value if value is Script else null


## 从快照字段读取仍有效的对象。
## [br]
## @api private
static func _get_dictionary_object(source: Dictionary, key: String) -> Object:
	var value: Variant = source.get(key)
	return value if value is Object and is_instance_valid(value) else null


## 读取实例上的脚本以生成报告标识。
## [br]
## @api private
static func _get_instance_script(instance: Object) -> Script:
	var value: Variant = instance.get_script()
	return value if value is Script else null


# --- 内部类 ---

## DependencyDiagnosticsReport: 架构依赖诊断报告构建器。
## [br]
## @api framework_internal
## [br]
## @layer kernel/core
class DependencyDiagnosticsReport:
	extends RefCounted


	# --- 常量 ---


	# --- 公共变量 ---

	## 诊断报告主体名称。
	## [br]
	## @api framework_internal
	var subject: String = ""

	## 诊断条目列表。
	## [br]
	## @api framework_internal
	## [br]
	## @schema issues: Array of Dictionary dependency diagnostic entries.
	var issues: Array[Dictionary] = []


	# --- Godot 生命周期方法 ---

	## 保存报告主体名称，后续摘要在空名称时使用默认主体。
	## [br]
	## @api private
	func _init(p_subject: String = "") -> void:
		subject = p_subject


	# --- 框架内部方法 ---

	## 添加一个 warning 级别的依赖诊断条目。
	## [br]
	## @api framework_internal
	## [br]
	## @param kind: 诊断类型。
	## [br]
	## @param message: 面向维护者的诊断说明。
	## [br]
	## @param key: 可选的关联键，例如脚本类、别名或设置名。
	## [br]
	## @schema key: Variant diagnostic key stored unchanged when present.
	## [br]
	## @param path: 可选的关联资源路径。
	## [br]
	## @param metadata: 可选的附加诊断数据。
	## [br]
	## @schema metadata: Dictionary copied into the metadata field when not empty.
	## [br]
	## @return 新增的诊断条目。
	## [br]
	## @schema return: Dictionary issue entry appended to issues.
	func add_warning(
		kind: StringName,
		message: String,
		key: Variant = null,
		path: String = "",
		metadata: Dictionary = {}
	) -> Dictionary:
		return _add_issue(
			"warning",
			kind,
			message,
			key,
			path,
			metadata
		)


	## 添加一个 error 级别的依赖诊断条目。
	## [br]
	## @api framework_internal
	## [br]
	## @param kind: 诊断类型。
	## [br]
	## @param message: 面向维护者的诊断说明。
	## [br]
	## @param key: 可选的关联键，例如脚本类、别名或设置名。
	## [br]
	## @schema key: Variant diagnostic key stored unchanged when present.
	## [br]
	## @param path: 可选的关联资源路径。
	## [br]
	## @param metadata: 可选的附加诊断数据。
	## [br]
	## @schema metadata: Dictionary copied into the metadata field when not empty.
	## [br]
	## @return 新增的诊断条目。
	## [br]
	## @schema return: Dictionary issue entry appended to issues.
	func add_error(
		kind: StringName,
		message: String,
		key: Variant = null,
		path: String = "",
		metadata: Dictionary = {}
	) -> Dictionary:
		return _add_issue(
			"error",
			kind,
			message,
			key,
			path,
			metadata
		)


	## 汇总诊断条目并转换为可序列化字典。
	## [br]
	## @api framework_internal
	## [br]
	## @param additional_fields: 合并到结果中的额外字段。
	## [br]
	## @schema additional_fields: Dictionary copied into the output before summary fields are added.
	## [br]
	## @param options: 可选输出控制项，例如 include_info_count、include_issue_count、next_action。
	## [br]
	## @schema options: Dictionary controlling summary fields and next action text.
	## [br]
	## @return 诊断报告字典。
	## [br]
	## @schema return: Dictionary containing ok, healthy, counts, summary, next_action, and issues.
	func to_dict(additional_fields: Dictionary = {}, options: Dictionary = {}) -> Dictionary:
		var result: Dictionary = additional_fields.duplicate(true)
		var error_count: int = 0
		var warning_count: int = 0
		var info_count: int = 0
		var issue_counts_by_kind: Dictionary = {}
		for issue: Dictionary in issues:
			var severity: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				issue,
				"severity",
				"error"
			)
			match severity:
				"error":
					error_count += 1
				"warning":
					warning_count += 1
				"info":
					info_count += 1

			var kind_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				issue,
				"kind",
				"unknown"
			)
			issue_counts_by_kind[kind_key] = (
				_GF_VARIANT_ACCESS_SCRIPT.get_option_int(
					issue_counts_by_kind,
					kind_key,
					0
				)
				+ 1
			)

		var include_info_count: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"include_info_count",
			true
		)
		var include_issue_count: bool = _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			options,
			"include_issue_count",
			true
		)
		result["ok"] = error_count == 0
		result["healthy"] = error_count == 0 and warning_count == 0
		result["error_count"] = error_count
		result["warning_count"] = warning_count
		if include_info_count:
			result["info_count"] = info_count
		if include_issue_count:
			result["issue_count"] = issues.size()
		result["issue_counts_by_kind"] = issue_counts_by_kind
		result["summary"] = _make_summary(error_count, warning_count)
		result["next_action"] = _get_next_action(options)
		result["issues"] = issues.duplicate(true)
		return result


	# --- 私有/辅助方法 ---

	## 构造并追加诊断条目；key 保留原值，非空 metadata 深复制，返回的是列表中同一个条目字典。
	## [br]
	## @api private
	func _add_issue(
		severity: String,
		kind: StringName,
		message: String,
		key: Variant,
		path: String,
		metadata: Dictionary
	) -> Dictionary:
		var issue: Dictionary = {
			"severity": severity,
			"kind": String(kind),
			"message": message,
		}
		if key != null:
			issue["key"] = key
		if not path.is_empty():
			issue["path"] = path
		if not metadata.is_empty():
			issue["metadata"] = metadata.duplicate(true)
		issues.append(issue)
		return issue


	## 按错误优先、其次警告的顺序生成主体摘要，空主体使用默认名称。
	## [br]
	## @api private
	func _make_summary(error_count: int, warning_count: int) -> String:
		var label: String = subject
		if label.is_empty():
			label = "Validation report"
		if error_count > 0:
			return (
				"%s has %d error(s) and %d warning(s)."
				% [
					label,
					error_count,
					warning_count,
				]
			)
		if warning_count > 0:
			return (
				"%s has %d warning(s)."
				% [label, warning_count]
			)
		return "%s is healthy." % label


	## 优先选最高严重性问题对应的行动，兼容 String 和 StringName 键；无问题返回 no_action。
	## [br]
	## @api private
	func _get_next_action(options: Dictionary) -> String:
		var next_actions: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(
			options,
			"next_actions",
			{}
		)
		var fallback_action: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			options,
			"fallback_action",
			"Review the first reported issue."
		)
		var no_action: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			options,
			"no_action",
			"No action required."
		)
		var issue: Dictionary = _get_first_issue_by_priority()
		if issue.is_empty():
			return no_action
		var kind_key: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
			issue,
			"kind",
			"unknown"
		)
		if next_actions.has(kind_key):
			return _GF_VARIANT_ACCESS_SCRIPT.to_text(next_actions[kind_key])
		var kind_name: StringName = StringName(kind_key)
		if next_actions.has(kind_name):
			return _GF_VARIANT_ACCESS_SCRIPT.to_text(next_actions[kind_name])
		return fallback_action


	## 优先返回首个 error，其次首个 warning，再取首条其他问题；无问题返回空字典。
	## [br]
	## @api private
	func _get_first_issue_by_priority() -> Dictionary:
		for issue: Dictionary in issues:
			if _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				issue,
				"severity",
				""
			) == "error":
				return issue
		for issue: Dictionary in issues:
			if _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
				issue,
				"severity",
				""
			) == "warning":
				return issue
		if not issues.is_empty():
			return issues[0]
		return {}
