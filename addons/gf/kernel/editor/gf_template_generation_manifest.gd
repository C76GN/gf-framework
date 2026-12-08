@tool

## GFTemplateGenerationManifest: 代码生成模板清单辅助。
##
## 用普通字典描述模板 ID、模板路径、输出路径、变量、要求和产物所有权，并可从 JSON
## sidecar 读取。它不绑定具体模板引擎，也不规定项目目录结构，只为生成器提供稳定、
## 可校验、可汇总并可接入 GFGeneratedArtifactReport 的计划格式。
## [br]
## @api public
## [br]
## @category editor_api
## [br]
## @since 6.0.0
## [br]
## @layer kernel/editor
class_name GFTemplateGenerationManifest
extends RefCounted


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")

## 清单有效。
## [br]
## @api public
## [br]
## @since 6.0.0
const STATUS_READY: StringName = &"ready"

## 清单缺少必要字段。
## [br]
## @api public
## [br]
## @since 6.0.0
const STATUS_INVALID: StringName = &"invalid"

## 清单 JSON 无法解析。
## [br]
## @api public
## [br]
## @since 6.0.0
const STATUS_PARSE_FAILED: StringName = &"parse_failed"

## 清单文件无法读取。
## [br]
## @api public
## [br]
## @since 6.0.0
const STATUS_LOAD_FAILED: StringName = &"load_failed"

## JSON 清单允许的最大 UTF-8 字节数。
## [br]
## @api public
## [br]
## @since 11.0.0
const MAX_JSON_BYTES: int = 1_048_576

## JSON 清单允许的最大对象/数组嵌套深度。
## [br]
## @api public
## [br]
## @since 11.0.0
const MAX_JSON_DEPTH: int = 64

## 生成产物报告脚本。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
const GFGeneratedArtifactReportBase = preload("res://addons/gf/kernel/editor/gf_generated_artifact_report.gd")

## 提供带字节数和嵌套深度限制的 JSON sidecar 读取与解析。
## [br]
## @api private
const _JSON_READER_SCRIPT = preload("res://addons/gf/kernel/core/gf_json_document_reader.gd")

## 将摘要字段转换为 JSON-safe 报告值并应用支持报告脱敏规则。
## [br]
## @api private
const _GF_REPORT_VALUE_CODEC_SCRIPT = preload("res://addons/gf/kernel/core/gf_report_value_codec.gd")

## 清单选项和记录字段的类型化读取辅助脚本。
## [br]
## @api private
const _GF_VARIANT_ACCESS_SCRIPT = preload("res://addons/gf/kernel/core/gf_variant_access.gd")


# --- 公共方法 ---

## 创建模板生成清单。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param template_id: 稳定模板 ID。
## [br]
## @param template_path: 模板资源路径。
## [br]
## @param output_path: 生成产物输出路径。
## [br]
## @param options: 清单选项，支持 generator_id、source_id、artifact_owner、variables、requirements 和 metadata。
## [br]
## @schema options: Dictionary with generator_id, source_id, artifact_owner, variables, requirements, and metadata.
## [br]
## @return 模板生成清单字典。
## [br]
## @schema return: Dictionary containing valid, status, template_id, template_path, output_path, generator_id, source_id, artifact_owner, variables, requirements, metadata, and errors.
static func make_manifest(
	template_id: StringName,
	template_path: String,
	output_path: String,
	options: Dictionary = {}
) -> Dictionary:
	var manifest: Dictionary = {
		"valid": true,
		"status": STATUS_READY,
		"template_id": template_id,
		"template_path": template_path,
		"output_path": output_path,
		"generator_id": _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(options, "generator_id"),
		"source_id": _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
			options,
			"source_id",
			template_id
		),
		"artifact_owner": _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
			options,
			"artifact_owner",
			&"generated"
		),
		"variables": _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(options, "variables"),
		"requirements": _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(options, "requirements"),
		"metadata": _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(options, "metadata"),
		"errors": [],
	}
	return validate_manifest(manifest)


## 从字典创建模板生成清单。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param data: 清单字段。
## [br]
## @param defaults: 默认字段，data 会覆盖 defaults。
## [br]
## @schema data: Dictionary manifest fields.
## [br]
## @schema defaults: Dictionary default manifest fields.
## [br]
## @return 模板生成清单字典。
## [br]
## @schema return: Dictionary containing valid, status, template_id, template_path, output_path, generator_id, source_id, artifact_owner, variables, requirements, metadata, and errors.
static func from_dictionary(data: Dictionary, defaults: Dictionary = {}) -> Dictionary:
	var merged: Dictionary = defaults.duplicate(true)
	var _merge_result: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.merge_dictionary(
		merged,
		data,
		true,
		true
	)
	return make_manifest(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(merged, "template_id"),
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(merged, "template_path"),
		_GF_VARIANT_ACCESS_SCRIPT.get_option_string(merged, "output_path"),
		{
			"generator_id": _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(merged, "generator_id"),
			"source_id": _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(merged, "source_id"),
			"artifact_owner": _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
				merged,
				"artifact_owner",
				&"generated"
			),
			"variables": _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(merged, "variables"),
			"requirements": _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(merged, "requirements"),
			"metadata": _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(merged, "metadata"),
		}
	)


## 从 JSON 文本创建模板生成清单。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param text: JSON 文本。
## [br]
## @param defaults: 默认字段。
## [br]
## @schema defaults: Dictionary default manifest fields.
## [br]
## @return 模板生成清单字典。
## [br]
## @schema return: Dictionary containing valid, status, fields, and errors.
static func from_json_text(text: String, defaults: Dictionary = {}) -> Dictionary:
	var parse_result: Dictionary = _JSON_READER_SCRIPT.parse_text(
		text,
		_JSON_READER_SCRIPT.Root.OBJECT,
		{ "max_bytes": MAX_JSON_BYTES, "max_depth": MAX_JSON_DEPTH }
	)
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		parse_result,
		"ok",
		false
	):
		return _make_invalid_manifest(
			STATUS_PARSE_FAILED,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.template_generation_manifest.invalid_manifest_json",
				"清单 JSON 无效：%s",
				[(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(parse_result, "error"))]
			),
			defaults
		)
	var data: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(parse_result, "data")
	return from_dictionary(data, defaults)


## 从 JSON sidecar 文件创建模板生成清单。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param sidecar_path: JSON sidecar 路径。
## [br]
## @param defaults: 默认字段。
## [br]
## @schema defaults: Dictionary default manifest fields.
## [br]
## @return 模板生成清单字典。
## [br]
## @schema return: Dictionary containing valid, status, fields, sidecar_path, and errors.
static func load_sidecar(sidecar_path: String, defaults: Dictionary = {}) -> Dictionary:
	if sidecar_path.is_empty():
		return _make_invalid_manifest(
			STATUS_LOAD_FAILED,
			"sidecar 路径为空。",
			defaults
		)
	if not FileAccess.file_exists(sidecar_path):
		return _make_invalid_manifest(
			STATUS_LOAD_FAILED,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.template_generation_manifest.sidecar_file_does_not_exist",
				"sidecar 文件不存在：%s。",
				[sidecar_path]
			),
			defaults
		)

	var read_result: Dictionary = _JSON_READER_SCRIPT.read_file(
		sidecar_path,
		_JSON_READER_SCRIPT.Root.OBJECT,
		{ "max_bytes": MAX_JSON_BYTES, "max_depth": MAX_JSON_DEPTH }
	)
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		read_result,
		"ok",
		false
	):
		var error_kind: StringName = _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(read_result, "error_kind")
		var failure_status: StringName = (
			STATUS_PARSE_FAILED
			if (
				error_kind == &"parse_failed"
				or error_kind == &"invalid_root_type"
				or error_kind == &"nesting_too_deep"
			)
			else STATUS_LOAD_FAILED
		)
		return _make_invalid_manifest(
			failure_status,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.template_generation_manifest.invalid_sidecar_file",
				"sidecar 文件无效：%s",
				[(_GF_VARIANT_ACCESS_SCRIPT.get_option_string(read_result, "error"))]
			),
			defaults
		)
	var manifest: Dictionary = from_dictionary(
		_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(read_result, "data"),
		defaults
	)
	manifest["sidecar_path"] = sidecar_path
	return manifest


## 校验模板生成清单。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param manifest: 待校验清单。
## [br]
## @schema manifest: Dictionary manifest fields.
## [br]
## @return 校验后的清单副本。
## [br]
## @schema return: Dictionary containing valid, status, and errors.
static func validate_manifest(manifest: Dictionary) -> Dictionary:
	var result: Dictionary = manifest.duplicate(true)
	var errors: Array[String] = []
	var bindings: Dictionary = {}
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(result, "template_id") == &"":
		errors.append("template_id 不能为空。")
	var template_path: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(result, "template_path")
	var output_path: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(result, "output_path")
	if template_path.strip_edges().is_empty():
		errors.append("template_path 不能为空。")
	else:
		_append_manifest_path_errors(
			"template_path",
			template_path,
			errors,
			bindings
		)
		result["template_path"] = _normalize_manifest_path(template_path)
	if output_path.strip_edges().is_empty():
		errors.append("output_path 不能为空。")
	else:
		_append_manifest_path_errors(
			"output_path",
			output_path,
			errors,
			bindings
		)
		result["output_path"] = _normalize_manifest_path(output_path)

	result["errors"] = errors
	result["errors_diagnostics"] = bindings
	result["valid"] = errors.is_empty()
	result["status"] = STATUS_READY if errors.is_empty() else STATUS_INVALID
	return result


## 从清单生成 GFGeneratedArtifactReport 保存选项。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param manifest: 模板生成清单。
## [br]
## @param extra_options: 额外保存选项，会覆盖清单派生字段。
## [br]
## @schema manifest: Dictionary returned by make_manifest().
## [br]
## @schema extra_options: Dictionary GFGeneratedArtifactReport.save_text() options.
## [br]
## @return 保存选项字典。
## [br]
## @schema return: Dictionary with artifact_owner, generator_id, source_id, metadata, and caller extra options.
static func make_artifact_options(manifest: Dictionary, extra_options: Dictionary = {}) -> Dictionary:
	var manifest_metadata: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(manifest, "metadata")
	var metadata_payload: Dictionary = manifest_metadata.duplicate(true)
	metadata_payload["template_id"] = String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(manifest, "template_id"))
	metadata_payload["template_path"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(manifest, "template_path")
	metadata_payload["variables"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(manifest, "variables")
	metadata_payload["requirements"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(manifest, "requirements")

	var result: Dictionary = {
		"artifact_owner": _GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(
			manifest,
			"artifact_owner",
			&"generated"
		),
		"generator_id": String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(manifest, "generator_id")),
		"source_id": String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(manifest, "source_id")),
		"metadata": metadata_payload,
	}
	var _merge_options_result: Dictionary = _GF_VARIANT_ACCESS_SCRIPT.merge_dictionary(
		result,
		extra_options,
		true,
		true
	)
	return result


## 按清单保存文本产物。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param manifest: 模板生成清单。
## [br]
## @param text: 要保存的文本。
## [br]
## @param options: 额外保存选项。
## [br]
## @schema manifest: Dictionary returned by make_manifest().
## [br]
## @schema options: Dictionary GFGeneratedArtifactReport.save_text() options.
## [br]
## @return 生成产物报告。
## [br]
## @schema return: Dictionary returned by GFGeneratedArtifactReport.save_text().
static func save_text_from_manifest(
	manifest: Dictionary,
	text: String,
	options: Dictionary = {}
) -> Dictionary:
	var checked: Dictionary = validate_manifest(manifest)
	var output_path: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(checked, "output_path")
	if not _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		checked,
		"valid",
		false
	):
		return GFGeneratedArtifactReportBase.make_report(
			output_path,
			GFGeneratedArtifactReportBase.STATUS_FAILED,
			ERR_INVALID_DATA,
			"; ".join(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(checked, "errors")),
			make_artifact_options(checked, options)
		)
	return GFGeneratedArtifactReportBase.save_text(
		output_path,
		text,
		make_artifact_options(checked, options)
	)


## 汇总多份模板生成清单。
## [br]
## @api public
## [br]
## @since 6.0.0
## [br]
## @param manifests: 清单数组。
## [br]
## @param options: 汇总选项，支持 include_manifests 和 metadata；metadata 与可选 manifests 会在返回摘要中编码为 JSON-safe 值。
## [br]
## @schema manifests: Array[Dictionary] template generation manifests.
## [br]
## @schema options: Dictionary with include_manifests and metadata; metadata may contain arbitrary Variant values and is encoded with GFReportValueCodec in the returned summary.
## [br]
## @return 清单摘要。
## [br]
## @schema return: JSON-safe Dictionary containing valid, manifest_count, valid_count, invalid_count, template_ids, output_paths, errors, metadata, and optional manifests.
static func summarize_manifests(manifests: Array[Dictionary], options: Dictionary = {}) -> Dictionary:
	var valid_count: int = 0
	var invalid_count: int = 0
	var template_ids: PackedStringArray = PackedStringArray()
	var output_paths: PackedStringArray = PackedStringArray()
	var errors: Array[Dictionary] = []
	var checked_manifests: Array[Dictionary] = []

	for manifest: Dictionary in manifests:
		var checked: Dictionary = validate_manifest(manifest)
		checked_manifests.append(checked)
		var template_id: String = String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(checked, "template_id"))
		var output_path: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(checked, "output_path")
		if not template_id.is_empty():
			var _append_template_id: bool = template_ids.append(template_id)
		if not output_path.is_empty():
			var _append_output_path: bool = output_paths.append(output_path)

		if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			checked,
			"valid",
			false
		):
			valid_count += 1
		else:
			invalid_count += 1
			errors.append(
				{
					"template_id": template_id,
					"output_path": output_path,
					"errors": _GF_VARIANT_ACCESS_SCRIPT.get_option_array(checked, "errors"),
				}
			)

	var summary: Dictionary = {
		"valid": invalid_count == 0,
		"manifest_count": manifests.size(),
		"valid_count": valid_count,
		"invalid_count": invalid_count,
		"template_ids": _packed_to_array(template_ids),
		"output_paths": _packed_to_array(output_paths),
		"errors": errors,
		"metadata": _to_report_dictionary(_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(options, "metadata")),
	}
	if _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
		options,
		"include_manifests",
		false
	):
		summary["manifests"] = _to_manifest_report_array(checked_manifests)
	return summary


# --- 私有/辅助方法 ---

## 将每份清单转换为单份报告字典，并保留输入顺序。
## [br]
## @api private
static func _to_manifest_report_array(manifests: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for manifest: Dictionary in manifests:
		result.append(_to_manifest_report_dictionary(manifest))
	return result


## 组装稳定清单报告字段；状态/所有权为空时分别回退为 invalid/generated。
## Dictionary 字段经报告 codec 转换，存在时额外包含 sidecar_path。
## [br]
## @api private
static func _to_manifest_report_dictionary(manifest: Dictionary) -> Dictionary:
	var status_text: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(manifest, "status")
	if status_text.is_empty():
		status_text = String(STATUS_INVALID)
	var artifact_owner: String = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(
		manifest,
		"artifact_owner",
		"generated"
	)
	if artifact_owner.is_empty():
		artifact_owner = "generated"
	var result: Dictionary = {
		"valid": _GF_VARIANT_ACCESS_SCRIPT.get_option_bool(
			manifest,
			"valid",
			false
		),
		"status": status_text,
		"template_id": String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(manifest, "template_id")),
		"template_path": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(manifest, "template_path"),
		"output_path": _GF_VARIANT_ACCESS_SCRIPT.get_option_string(manifest, "output_path"),
		"generator_id": String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(manifest, "generator_id")),
		"source_id": String(_GF_VARIANT_ACCESS_SCRIPT.get_option_string_name(manifest, "source_id")),
		"artifact_owner": artifact_owner,
		"variables": _to_report_dictionary(_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(manifest, "variables")),
		"requirements": _to_report_dictionary(_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(manifest, "requirements")),
		"metadata": _to_report_dictionary(_GF_VARIANT_ACCESS_SCRIPT.get_option_dictionary(manifest, "metadata")),
		"errors": _GF_VARIANT_ACCESS_SCRIPT.get_option_string_array(manifest, "errors"),
	}
	if manifest.has("sidecar_path"):
		result["sidecar_path"] = _GF_VARIANT_ACCESS_SCRIPT.get_option_string(manifest, "sidecar_path")
	return result


## 使用支持报告脱敏选项将输入字典转换为报告字典。
## [br]
## @api private
static func _to_report_dictionary(value: Dictionary) -> Dictionary:
	return _GF_REPORT_VALUE_CODEC_SCRIPT.to_report_dictionary(
		value,
		_make_report_codec_options()
	)


## 创建支持报告 codec 选项，并将路径脱敏模式设为 basename。
## [br]
## @api private
static func _make_report_codec_options() -> Dictionary:
	return _GF_REPORT_VALUE_CODEC_SCRIPT.make_redaction_options(
		_GF_REPORT_VALUE_CODEC_SCRIPT.REDACTION_PROFILE_SUPPORT,
		{ "path_redaction": "basename" }
	)


## 将 PackedStringArray 的各项复制到普通 Array 并保持顺序。
## [br]
## @api private
static func _packed_to_array(values: PackedStringArray) -> Array:
	var result: Array = []
	for value: String in values:
		result.append(value)
	return result


## 检查规范化路径的协议、嵌套协议、本地绝对路径形式和父目录路径段。
## 每项不满足条件时向 errors 追加字段名对应的错误文本。
## [br]
## @api private
static func _append_manifest_path_errors(
	field_name: String,
	path: String,
	errors: Array[String],
	bindings: Dictionary
) -> void:
	var normalized: String = _normalize_manifest_path(path)
	if not (normalized.begins_with("res://") or normalized.begins_with("user://")):
		_DIAGNOSTIC_MESSAGE_SCRIPT.append_record(
			errors,
			bindings,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.template_generation_manifest.must_use_a_res_or_user_path",
				"%s 必须使用 res:// 或 user:// 路径。",
				[field_name]
			)
		)
		return
	var path_body: String = normalized.trim_prefix("res://").trim_prefix("user://")
	if path_body.contains("://"):
		_DIAGNOSTIC_MESSAGE_SCRIPT.append_record(
			errors,
			bindings,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.template_generation_manifest.contains_an_unsupported_nested_path_scheme",
				"%s 包含不支持的嵌套路径协议。",
				[field_name]
			)
		)
		return
	if path_body.contains(":\\") or path_body.contains(":/"):
		_DIAGNOSTIC_MESSAGE_SCRIPT.append_record(
			errors,
			bindings,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.template_generation_manifest.cannot_use_an_absolute_local_path",
				"%s 不能使用本地绝对路径。",
				[field_name]
			)
		)
		return
	if _path_has_parent_segment(path_body):
		_DIAGNOSTIC_MESSAGE_SCRIPT.append_record(
			errors,
			bindings,
			_DIAGNOSTIC_MESSAGE_SCRIPT.create(
				"editor.template_generation_manifest.cannot_contain_a_path_component",
				"%s 不能包含 .. 路径段。",
				[field_name]
			)
		)


## 修剪路径首尾空白并将反斜线统一替换为正斜线。
## [br]
## @api private
static func _normalize_manifest_path(path: String) -> String:
	return path.strip_edges().replace("\\", "/")


## 按正斜线拆分路径，仅当某个完整路径段等于 .. 时返回 true。
## [br]
## @api private
static func _path_has_parent_segment(path: String) -> bool:
	for part: String in path.split("/", false):
		if part == "..":
			return true
	return false


## 从默认字段派生或创建空清单，再覆盖无效状态和单条错误说明。
## [br]
## @api private
static func _make_invalid_manifest(
	status: StringName,
	message: Variant,
	defaults: Dictionary = {}
) -> Dictionary:
	var manifest: Dictionary = from_dictionary(defaults) if not defaults.is_empty() else make_manifest(
		&"",
		"",
		""
	)
	manifest["valid"] = false
	manifest["status"] = status
	manifest["errors"] = [_DIAGNOSTIC_MESSAGE_SCRIPT.raw_text(message)]
	manifest["errors_diagnostics"] = { "0": message } if _DIAGNOSTIC_MESSAGE_SCRIPT.is_record(message) else {}
	return manifest
