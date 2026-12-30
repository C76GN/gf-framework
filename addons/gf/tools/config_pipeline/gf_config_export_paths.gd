@tool
# 配置导出和制作宿主使用同一规则固定目标路径与写入设置。
extends RefCounted


# --- 常量 ---

## 各阶段只合成自己的参数，不借用其他阶段的可变容器。
## [br]
## @api private
const _FIELDS = preload("gf_config_compiler_fields.gd")

## 负责单个产物的 URI 准入。
## [br]
## @api private
const _OUTPUT_PATH_POLICY_SCRIPT = preload("gf_config_pipeline_output_path_policy.gd")


# --- 框架内部方法 ---

## 保留项目 Profile 的一次业务选择，并核对交付目标与请求一致。
## [br]
## @api framework_internal
## [br]
## @param profile: 项目声明。
## [br]
## @param fields: 已展开为单个目标的独占选项。
## [br]
## @return: 独立目标副本、实际选项或选择错误。
## [br]
## @schema return: Dictionary with success, target, options and error.
static func resolve_selected(profile: GFConfigPipelineProfile, fields: _FIELDS) -> Dictionary:
	if fields == null:
		return { "success": false, "error": "invalid_export_snapshot" }
	var options: Dictionary = fields.declarations.overrides
	# 扩展可以改写收到的选项，调用前先保留本次请求的目标身份。
	var has_target: bool = options.has("target")
	var requested: StringName = GFVariantData.get_option_string_name(options, "target")
	var consumer: Dictionary = profile.resolve_consumer(options).duplicate(false)
	if not GFVariantData.get_option_bool(consumer, "success"):
		return consumer
	var raw: Variant = consumer.get("target")
	var target: GFConfigPipelineConsumerTarget = raw if raw is GFConfigPipelineConsumerTarget else null
	if target != null:
		if has_target and target.target_id != requested:
			return { "success": false, "error": "invalid_consumer_target" }
		target = target.duplicate_target()
		if target == null:
			return { "success": false, "error": "invalid_consumer_target" }
		consumer["target"] = target
	elif (
		requested != &""
		or not profile.consumer_targets.is_empty()
		or consumer.get("target") != null
	):
		return { "success": false, "error": "invalid_consumer_target" }
	return consumer


## 复制选项并依次准入数据库、可选访问器和启用的 manifest 输出路径，把规范路径写回副本；在写入前统一路径身份，失败保留已完成的计划信息。
## [br]
## @api framework_internal
## [br]
## @param profile: 项目提供的目标路径和写入设置。
## [br]
## @param options: 已选消费目标的覆盖值。
## [br]
## @schema options: Dictionary with output_path, access_output_path, write_manifest and manifest_path.
## [br]
## @param manifest_helper: 清单文件名约定。
## [br]
## @param fields: 同一目标的构建、保存和访问器参数合成上下文。
## [br]
## @return: 此次交付允许写入的规范路径和捕获的写入设置。
## [br]
## @schema return: Dictionary with success, generated_root, artifacts, paths, options, save_options, access_options, manifest_path and error.
static func resolve(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	manifest_helper: GFConfigPipelineArtifactManifest,
	fields: _FIELDS = null
) -> Dictionary:
	if fields == null and profile != null:
		fields = profile._prepare_options(options)
		if fields == null:
			return { "success": false, "error": "invalid_export_snapshot" }
		options = fields.declarations.overrides
	var settings: Dictionary = _resolve_products(
		profile,
		options,
		manifest_helper,
		fields
	)
	if not GFVariantData.get_option_bool(settings, "success"):
		return settings
	var effective_options: Dictionary = settings.options
	var output_path: String = settings.output_path
	var access_output_path: String = settings.access_output_path
	var output_options: Dictionary = settings.save_options
	var access_options: Dictionary = settings.access_options
	var manifest_path: String = settings.manifest_path

	var artifacts: Dictionary = { "output_path": output_path }
	if not access_output_path.is_empty():
		artifacts["access_output_path"] = access_output_path
	if settings.write_manifest:
		artifacts["manifest_path"] = manifest_path
	var paths: PackedStringArray = PackedStringArray(artifacts.values())
	var root: String = profile.generated_root.strip_edges().replace("\\", "/").trim_suffix("/")
	var root_plan: Dictionary = _OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		root,
		{},
		"配置生成目录"
	)
	if (
		not GFVariantData.get_option_bool(root_plan, "success")
		or GFVariantData.get_option_string(root_plan, "path") != root
		or not _valid_segments(root)
	):
		return _make_output_path_plan_failure(
			"destination",
			root,
			manifest_path,
			GFDiagnosticMessage.create(
				"config_pipeline.invalid_generated_root",
				"请将 generated_root 设为 res:// 或 user:// 下的专属生成目录，当前值为 %s。",
				[root]
			),
			effective_options,
			output_path,
			access_output_path
		)
	var used: Array[String] = []
	for path: String in paths:
		if not accepts_destination(root, path):
			return _make_output_path_plan_failure(
				"destination",
				path,
				manifest_path,
				GFDiagnosticMessage.create(
					"config_pipeline.outside_generated_root",
					"产物 %s 必须位于专属生成目录 %s 内，请检查路径别名和链接。",
					[path, root]
				),
				effective_options,
				output_path,
				access_output_path
			)
		if not reserve(used, path):
			return _make_output_path_plan_failure(
				"destination",
				path,
				manifest_path,
				"duplicate_export_destination",
				effective_options,
				output_path,
				access_output_path
			)
	return {
		"generated_root": root,
		"artifacts": artifacts,
		"paths": paths,
		"save_options": output_options,
		"access_options": access_options,
		"success": true,
		"options": effective_options,
		"output_path": output_path,
		"access_output_path": access_output_path,
		"manifest_path": manifest_path,
		"artifact": "",
		"input_path": "",
		"error_code": OK,
		"error": "",
	}


## 只在 resolve 内合成设置。未通过完整准入的部分结果不得交给扫描或写入方。
## [br]
## @api private
## [br]
## @param profile: 目标所属的任务。
## [br]
## @param options: 已选消费目标的实际参数。
## [br]
## @schema options: Dictionary with output_path, access_output_path, save_options, access_options, manifest_path and write_manifest.
## [br]
## @param manifest_helper: 清单文件名约定。
## [br]
## @param fields: 同一目标后续构建选项所用的合成上下文。
## [br]
## @return: 规范化后的路径、有效选项及路径诊断。
## [br]
## @schema return: Dictionary with options, output_path, access_output_path, save_options, access_options, manifest_path, write_manifest and success.
static func _resolve_products(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	manifest_helper: GFConfigPipelineArtifactManifest,
	fields: _FIELDS = null
) -> Dictionary:
	var manifest_layer: GFConfigOptionsResult = _FIELDS.option_layer(options, "manifest_options")
	if not manifest_layer.success:
		return manifest_layer._failure_report()
	var effective_options: Dictionary = _FIELDS.envelope(options)
	var output_path: String = profile.resolve_output_path(options) if profile != null else ""
	var output_options: Dictionary = {}
	var access_options: Dictionary = {}
	if profile != null:
		var output: GFConfigOptionsResult = profile._resolve_options(
			fields,
			"save_options",
			options
		)
		if not output.success:
			return output._failure_report()
		output_options = output.options
		var access: GFConfigOptionsResult = profile._resolve_options(
			fields,
			"access_options",
			options
		)
		if not access.success:
			return access._failure_report()
		access_options = access.options
	var output_result: Dictionary = _OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		output_path,
		output_options,
		"配置数据库"
	)
	if not GFVariantData.get_option_bool(output_result, "success"):
		return _make_output_path_plan_failure(
			"database",
			output_path,
			"",
			GFDiagnosticMessage.get_field(output_result, "error"),
			effective_options
		)
	output_path = GFVariantData.get_option_string(output_result, "path")
	effective_options["output_path"] = output_path

	var access_output_path: String = (profile.resolve_access_output_path(options) if profile != null else "")
	if not access_output_path.is_empty():
		var access_result: Dictionary = _OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
			access_output_path,
			access_options,
			"配置访问器"
		)
		if not GFVariantData.get_option_bool(access_result, "success"):
			return _make_output_path_plan_failure(
				"access",
				access_output_path,
				"",
				GFDiagnosticMessage.get_field(access_result, "error"),
				effective_options,
				output_path
			)
		access_output_path = GFVariantData.get_option_string(access_result, "path")
		effective_options["access_output_path"] = access_output_path

	var manifest_path: String = GFVariantData.get_option_string(options, "manifest_path")
	var should_use_manifest: bool = GFVariantData.get_option_bool(options, "write_manifest") or not manifest_path.is_empty()
	if manifest_path.is_empty():
		manifest_path = manifest_helper.get_default_manifest_path(output_path)
	if should_use_manifest:
		var manifest_options: Dictionary = _make_manifest_path_options(options)
		var manifest_result: Dictionary = _OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
			manifest_path,
			manifest_options,
			"manifest"
		)
		if not GFVariantData.get_option_bool(manifest_result, "success"):
			return _make_output_path_plan_failure(
				"manifest",
				manifest_path,
				manifest_path,
				GFDiagnosticMessage.get_field(manifest_result, "error"),
				effective_options,
				output_path,
				access_output_path
			)
		manifest_path = GFVariantData.get_option_string(manifest_result, "path")
		effective_options["manifest_path"] = manifest_path

	return {
		"options": effective_options,
		"output_path": output_path,
		"access_output_path": access_output_path,
		"manifest_path": manifest_path,
		"write_manifest": should_use_manifest,
		"save_options": output_options,
		"access_options": access_options,
		"success": true,
	}


## 对所有声明使用与交付相同的路径规范化。此处只保留文件位置，实际写入权限仍由目标选项决定。
## [br]
## @api framework_internal
## [br]
## @param value: 原始声明的产物 URI。
## [br]
## @return: 可定位的文件路径。未设置或不属于资源域时为空。
static func reserved_path(value: String) -> String:
	if value.is_empty():
		return ""
	var result: Dictionary = _OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		value,
		{ "allow_parent_output_path": true, "allow_gf_source_output": true },
		"配置产物"
	)
	return GFVariantData.get_option_string(result, "path")


## 在计划和提交时都验证目录边界，防止别名、重解析点或同名前缀绕过生成范围。
## [br]
## @api framework_internal
## [br]
## @param root: 已规范化的生成目录。
## [br]
## @param path: 计划写入的资源路径。
## [br]
## @return: 仅允许生成目录内的普通路径。
static func accepts_destination(root: String, path: String) -> bool:
	if not path.begins_with(root + "/") or not _valid_segments(path):
		return false
	var checked: Dictionary = _OUTPUT_PATH_POLICY_SCRIPT.resolve_output_path(
		path,
		{},
		"配置产物"
	)
	if GFVariantData.get_option_string(checked, "path") != path or not GFVariantData.get_option_bool(checked, "success"):
		return false
	return preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd").destination_matches(
		path,
		{
			"allowed_roots": PackedStringArray([root]),
		}
	)


## 在单目标、多目标和跨任务规划中统一拒绝重复产物及文件与父目录冲突。
## [br]
## @api framework_internal
## [br]
## @param used: 已占用的规范路径，成功时加入本路径。
## [br]
## @param path: 当前产物路径。
## [br]
## @return: 该路径是否独占。
static func reserve(used: Array[String], path: String) -> bool:
	var key: String = ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path().to_lower()
	for other: String in used:
		if (
			key == other
			or key.begins_with(other + "/")
			or other.begins_with(key + "/")
		):
			return false
	used.append(key)
	return true


## 拒绝可形成路径别名的无效分段。
## [br]
## @api private
static func _valid_segments(path: String) -> bool:
	for segment: String in path.trim_prefix("res://").trim_prefix("user://").split("/"):
		if not segment.is_valid_filename() or segment.ends_with("."):
			return false
	return true


## 从显式格式或目标扩展名确定数据库格式，供存储与宿主交付使用。
## [br]
## @api framework_internal
## [br]
## @param output_path: 最终数据库路径。
## [br]
## @param options: 已解析的数据库保存选项。
## [br]
## @schema options: output_format 可显式指定格式，auto 使用扩展名。
## [br]
## @return: 实际输出格式。
static func database_format(output_path: String, options: Dictionary) -> StringName:
	var configured: StringName = GFVariantData.get_option_string_name(
		options,
		"output_format",
		&"auto"
	)
	if configured != &"" and configured != &"auto":
		return configured
	return &"json" if output_path.get_extension().to_lower() == "json" else &"resource"


# --- 私有/辅助方法 ---

## 深复制嵌套 manifest_options，并仅在其未设置对应键时继承两个顶层路径许可选项。
## [br]
## @api private
## [br]
static func _make_manifest_path_options(options: Dictionary) -> Dictionary:
	var result: Dictionary = _FIELDS.envelope(_FIELDS.declared_options(options, "manifest_options"))
	for key: String in PackedStringArray(["allow_gf_source_output", "allow_parent_output_path",]):
		if options.has(key) and not result.has(key):
			result[key] = options[key]
	return result


## 组装输出路径计划失败结果，并深复制当前有效选项。
## [br]
## @api private
## [br]
static func _make_output_path_plan_failure(
	artifact: String,
	input_path: String,
	manifest_path: String,
	message: Variant,
	effective_options: Dictionary,
	output_path: String = "",
	access_output_path: String = ""
) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"options": _FIELDS.options(effective_options),
		"output_path": output_path,
		"access_output_path": access_output_path,
		"manifest_path": manifest_path,
		"artifact": artifact,
		"input_path": input_path,
		"error_code": ERR_INVALID_PARAMETER,
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report


# --- 内部类 ---

## 导出与独立清单查询共用一次选择器展开。展开不执行 Profile 的业务选择。
## [br]
## @api framework_internal
class Selection extends RefCounted:
	var grouped: bool
	var ids: PackedStringArray = []
	var error: String = ""
	var shared: Dictionary


	func _init(profile: GFConfigPipelineProfile, options: Dictionary) -> void:
		var all_targets: bool = not options.has("target") and not profile.consumer_targets.is_empty()
		grouped = options.has("targets") or all_targets
		shared = _FIELDS.envelope(options)
		var _removed: bool = shared.erase("targets")
		if not grouped:
			# 没有声明消费目标时，空 ID 代表 Profile 自身的产物。
			var _added: bool = ids.append(GFVariantData.get_option_string(options, "target"))
			return
		error = "invalid_export_targets"
		var requested: Variant = options.get("targets")
		if (
			options.has("target")
			or profile.consumer_targets.is_empty()
			or profile.consumer_targets.size() > 64
		):
			return
		if not options.has("targets"):
			for declaration: GFConfigPipelineConsumerTarget in profile.consumer_targets:
				if declaration == null:
					return
				var _added: bool = ids.append(String(declaration.target_id))
		elif (
			requested is String
			or requested is PackedStringArray
			or requested is Array
		):
			var values: Array = []
			if requested is String:
				var selector: String = requested
				if selector.length() > 64 * 257:
					return
				values = Array(selector.split(",", true))
			elif requested is PackedStringArray:
				var packed: PackedStringArray = requested
				if packed.size() > 64:
					return
				values = Array(packed)
			else:
				values = GFVariantData.as_array(requested)
			if values.is_empty() or values.size() > 64:
				return
			for raw: Variant in values:
				if not raw is String and not raw is StringName:
					return
				var target_id: String = GFVariantData.to_text(raw).strip_edges()
				if target_id.is_empty() or ids.has(target_id):
					return
				var _added: bool = ids.append(target_id)
		else:
			return
		if (
			ids.size() > 1
			and (
				options.has("output_path")
				or options.has("access_output_path")
				or options.has("manifest_path")
			)
		):
			error = "ambiguous_target_output_override"
			return
		error = ""


	# 输入凭据由任务核对，不参与业务选项和清单摘要。
	func options_for(target_id: String = "") -> Dictionary:
		var selected: Dictionary = _FIELDS.envelope(shared)
		var _removed: bool = selected.erase("expected_input_digest")
		if grouped:
			selected["target"] = target_id
		return selected
