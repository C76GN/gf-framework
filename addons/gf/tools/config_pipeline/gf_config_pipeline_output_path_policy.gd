# Config Pipeline 输出路径的包内规范化与 URI 合同。
#
# 该策略只处理字符串身份和框架源码保护，不访问文件系统，也不承诺真实写入成功。
extends RefCounted


# --- 常量 ---

## 单文件写入与 Profile 导出拒绝同一类合成失败。
## [br]
## @api private
const _FIELDS = preload("gf_config_compiler_fields.gd")

## 提供 resource URI 规范化实现的路径工具脚本。
## [br]
## @api private
## [br]
const _GF_PATH_TOOLS = preload("res://addons/gf/kernel/core/gf_path_tools.gd")


# --- 框架内部方法 ---

## 将 Config Pipeline 输出路径解析为同一 resource URI 域内的规范身份。
##
## @api framework_internal
## [br]
## @layer tools
## [br]
## @param output_path: 待解析的输出路径。
## [br]
## @param options: 路径策略选项，可包含 allowed_roots、allow_parent_output_path 和 allow_gf_source_output。
## [br]
## @param artifact_label: 用于诊断的产物标签。
## [br]
## @schema options: Dictionary；未知字段由所属的公开入口验证，本策略只读取路径相关字段。
## [br]
## @return 闭合的路径解析结果。
## [br]
## @schema return: Dictionary，成功包含 success、path、scheme、error_code 和 error；失败额外包含 input_path。
static func resolve_output_path(
	output_path: String,
	options: Dictionary,
	artifact_label: String
) -> Dictionary:
	if _FIELDS.failed(options):
		return _make_failure(output_path, options.error)
	var raw_path: String = output_path.strip_edges().replace("\\", "/")
	if raw_path.is_empty():
		return _make_failure(
			output_path,
			GFDiagnosticMessage.create(
				"config_pipeline.output_path_is_empty",
				"%s输出路径为空。",
				[artifact_label]
			)
		)

	var scheme: StringName = _resolve_supported_scheme(raw_path)
	if scheme == &"":
		return _make_failure(
			output_path,
			GFDiagnosticMessage.create(
				"config_pipeline.output_path_must_use_res_or_user",
				"%s输出路径必须使用 res:// 或 user://：%s。",
				[artifact_label, output_path]
			)
		)
	var scheme_prefix: String = "%s://" % String(scheme)
	var body: String = raw_path.substr(scheme_prefix.length())
	if (
		body.is_empty()
		or body.begins_with("/")
		or body.ends_with("/")
		or body.contains("://")
	):
		return _make_failure(
			output_path,
			GFDiagnosticMessage.create(
				"config_pipeline.output_path_must_be_a_file_uri_under",
				"%s输出路径必须是 res:// 或 user:// 下的文件 URI：%s。",
				[artifact_label, output_path]
			)
		)

	var parent_error: Variant = _validate_parent_segments(
		body,
		GFVariantData.get_option_bool(
			options,
			"allow_parent_output_path",
			false
		),
		artifact_label,
		output_path
	)
	if not GFDiagnosticMessage.raw_text(parent_error).is_empty():
		return _make_failure(output_path, parent_error)

	var canonical_path: String = _GF_PATH_TOOLS.normalize_resource_path(raw_path)
	var canonical_body: String = (canonical_path.substr(scheme_prefix.length()) if canonical_path.begins_with(scheme_prefix) else "")
	if canonical_body.is_empty():
		return _make_failure(
			output_path,
			GFDiagnosticMessage.create(
				"config_pipeline.output_path_must_still_point_to_a_file",
				"%s输出路径规范化后必须仍指向 resource URI 根内的文件：%s。",
				[artifact_label, output_path]
			)
		)
	if (
		_is_gf_source_output_path(canonical_path)
		and not GFVariantData.get_option_bool(
			options,
			"allow_gf_source_output",
			false
		)
	):
		return _make_failure(
			output_path,
			GFDiagnosticMessage.create(
				"config_pipeline.output_path_cannot_write_into_the_gf_framework",
				"%s输出路径不能写入 GF 框架源码目录：%s。",
				[artifact_label, output_path]
			)
		)
	# 业务写入器只负责内容。路径准入在分派及后台重定向到暂存目录前完成。
	if options.has("allowed_roots") and not preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd").destination_matches(
		canonical_path,
		{ "allowed_roots": options["allowed_roots"] }
	):
		return _make_failure(
			output_path,
			GFDiagnosticMessage.create(
				"config_pipeline.outside_allowed_roots",
				"%s输出路径不在允许的目录内，请检查 allowed_roots 和路径链接：%s。",
				[artifact_label, canonical_path]
			),
			ERR_FILE_NO_PERMISSION
		)
	return {
		"success": true,
		"path": canonical_path,
		"scheme": scheme,
		"error_code": OK,
		"error": "",
	}


# --- 私有/辅助方法 ---

## 识别以 res:// 或 user:// 开头的路径方案；其他输入返回空 StringName。
## [br]
## @api private
## [br]
static func _resolve_supported_scheme(path: String) -> StringName:
	if path.begins_with("res://"):
		return &"res"
	if path.begins_with("user://"):
		return &"user"
	return &""


## 按路径片段跟踪 resource 根下的深度，拒绝未允许的 .. 和越过根目录的路径。
## [br]
## @api private
## [br]
static func _validate_parent_segments(
	body: String,
	allow_parent_output_path: bool,
	artifact_label: String,
	output_path: String
) -> Variant:
	var depth: int = 0
	for part: String in body.split("/", true):
		if part.is_empty() or part == ".":
			continue
		if part != "..":
			depth += 1
			continue
		if not allow_parent_output_path:
			return GFDiagnosticMessage.create(
				"config_pipeline.output_path_cannot_contain_a_parent_path_component",
				"%s输出路径不能包含父级片段：%s。",
				[artifact_label, output_path]
			)
		if depth <= 0:
			return GFDiagnosticMessage.create(
				"config_pipeline.output_path_cannot_escape_its_resource_uri_root",
				"%s输出路径不能越过 resource URI 根目录：%s。",
				[artifact_label, output_path]
			)
		depth -= 1
	return ""


## 忽略大小写判断路径是否等于 res://addons/gf 或位于其子目录。
## [br]
## @api private
## [br]
static func _is_gf_source_output_path(path: String) -> bool:
	var lower_path: String = path.to_lower()
	const GF_SOURCE_ROOT: String = "res://addons/gf"
	return lower_path == GF_SOURCE_ROOT or lower_path.begins_with(GF_SOURCE_ROOT + "/")


## 生成参数无效的路径策略失败结果，并保留未经规范化的输入路径。
## [br]
## @api private
## [br]
static func _make_failure(
	output_path: String,
	message: Variant,
	code: Error = ERR_INVALID_PARAMETER
) -> Dictionary:
	var message_report: Dictionary = {
		"success": false,
		"path": "",
		"input_path": output_path,
		"scheme": &"",
		"error_code": code,
	}
	GFDiagnosticMessage.set_field(
		message_report,
		"error",
		message
	)
	return message_report
