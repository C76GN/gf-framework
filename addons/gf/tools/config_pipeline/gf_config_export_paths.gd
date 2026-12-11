@tool
# 配置导出和制作宿主使用同一规则固定目标路径与写入设置。
extends RefCounted


# --- 常量 ---

## 负责单个产物的 URI 准入。
## [br]
## @api private
const _OUTPUT_PATH_POLICY_SCRIPT = preload("gf_config_pipeline_output_path_policy.gd")


# --- 框架内部方法 ---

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
## @return: 此次交付允许写入的规范路径和捕获的写入设置。
## [br]
## @schema return: Dictionary with success, paths, options, save_options, access_options, manifest_path and error.
static func resolve(
	profile: GFConfigPipelineProfile,
	options: Dictionary,
	manifest_helper: GFConfigPipelineArtifactManifest
) -> Dictionary:
	var effective_options: Dictionary = options.duplicate(true)
	var output_path: String = profile.resolve_output_path(options) if profile != null else ""
	var output_options: Dictionary = profile.make_save_options(options).duplicate(true) if profile != null else {}
	var access_options: Dictionary = profile.make_access_options(options).duplicate(true) if profile != null else {}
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
	if manifest_path.is_empty():
		manifest_path = manifest_helper.get_default_manifest_path(output_path)
	var should_use_manifest: bool = (GFVariantData.get_option_bool(options, "write_manifest") or not GFVariantData.get_option_string(options, "manifest_path").is_empty())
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

	var paths: PackedStringArray = [output_path]
	if not access_output_path.is_empty():
		var _added_access: bool = paths.append(access_output_path)
	if should_use_manifest:
		var _added_manifest: bool = paths.append(manifest_path)
	var used: Array[String] = []
	for path: String in paths:
		var key: String = ProjectSettings.globalize_path(path).replace("\\", "/").simplify_path().to_lower()
		for other: String in used:
			if (
				key == other
				or key.begins_with(other + "/")
				or other.begins_with(key + "/")
			):
				return _make_output_path_plan_failure(
					"destination",
					path,
					manifest_path,
					"duplicate_export_destination",
					effective_options,
					output_path,
					access_output_path
				)
		used.append(key)
	return {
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
	var result: Dictionary = (GFVariantData.get_option_dictionary(options, "manifest_options").duplicate(true))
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
		"options": effective_options.duplicate(true),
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
