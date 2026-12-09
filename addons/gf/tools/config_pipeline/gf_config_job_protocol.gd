@tool
# 作业控制字段独立于可截断的展示明细。写入方和接收方共同验证终态。
extends RefCounted


# --- 常量 ---

## 进程间终态协议的格式身份。
## [br]
## @api private
const _FORMAT: String = "gf.config.job.v2"


# --- 框架内部方法 ---

## 从原始命令结果构造可独立验证的控制信息，有界明细只用于界面。
## [br]
## @api framework_internal
## [br]
## @param job_id: 作业目录名称。
## [br]
## @param result: 原始命令结果。
## [br]
## @schema result: success、error、operation、exit_code 和 runner_result。
## [br]
## @return: 作业终态。
## [br]
## @schema return: format、job_id、success、exit_code、published、operation、error 和 runner_result。
static func make_terminal(job_id: String, result: Dictionary) -> Dictionary:
	var summary: Dictionary = make_command_report(result)
	summary["format"] = _FORMAT
	summary["job_id"] = job_id
	summary["operation"] = summary.runner_result.operation
	return summary


## 生成批次命令的 JSON 结果；控制字段和精确计数独立于有界展示明细。
## [br]
## @api framework_internal
## [br]
## @param result: 原始命令报告。
## [br]
## @schema result: success、error、operation、exit_code 和 runner_result。
## [br]
## @return: 可直接编码为 JSON 的命令结果。
## [br]
## @schema return: success、exit_code、published、operation、error 和 runner_result。
static func make_command_report(result: Dictionary) -> Dictionary:
	var run: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
	var manifest: Dictionary = GFVariantData.get_option_dictionary(run, "manifest")
	var identity: Dictionary = {}
	for key: String in [
		"format",
		"batch_id",
		"profile_id",
		"input_digest",
		"timestamp",
		"baseline_sha256",
		"full_selection",
		"compiler_sha256",
		"target_options_sha256",
		"targets",
	]:
		if manifest.has(key):
			identity[key] = manifest[key]
	var report: Dictionary = GFVariantData.get_option_dictionary(run, "report")
	var diff: Dictionary = GFVariantData.get_option_dictionary(run, "release_diff").duplicate()
	var rows: Array = GFVariantData.get_option_array(diff, "changes")
	var displayed: Array[Dictionary] = _details(rows)
	diff["changes"] = displayed
	diff["truncated"] = GFVariantData.get_option_bool(diff, "truncated") or rows.size() > displayed.size()
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	var brief: Dictionary = {
		"success": GFVariantData.get_option_bool(result, "success"),
		"published": run.get("published", false),
		"publication_status": run.get("publication_status", "not_committed"),
		"commit_exit_code": run.get("commit_exit_code"),
		"commit_diagnostic": run.get("commit_diagnostic", ""),
		"candidate_sha256": run.get("candidate_sha256", ""),
		"operation": str(
			run.get(
				"release_action",
				result.get("operation", "")
			)
		),
		"release_action": run.get("release_action", ""),
		"manifest": identity,
		"manifest_path": run.get("manifest_path", ""),
		"candidate_path": run.get("candidate_path", ""),
		"failed_target": run.get("failed_target", ""),
		"save_result": {
			"written": GFVariantData.get_option_bool(
				GFVariantData.get_option_dictionary(run, "save_result"),
				"written"
			),
		},
		"report": {
			"warning_count": report.get("warning_count", 0),
			"error_count": report.get("error_count", 0),
			"issues": _details(issues),
			"truncated": issues.size() > 64,
		},
		"release_diff": diff,
	}
	return {
		"operation": str(result.get("operation", brief.operation)),
		"profile_path": GFVariantData.get_option_string(result, "profile_path"),
		"manifest_path": brief.manifest_path,
		"strict": GFVariantData.get_option_bool(result, "strict"),
		"changed_only": GFVariantData.get_option_bool(result, "changed_only"),
		"json_report": GFVariantData.get_option_bool(result, "json_report"),
		"pretty_output": GFVariantData.get_option_bool(result, "pretty_output"),
		"success": brief.success,
		"published": brief.published,
		"publication_status": brief.publication_status,
		"exit_code": GFVariantData.get_option_int(
			result,
			"exit_code",
			1
		),
		"error": GFDiagnosticMessage.raw_text(GFDiagnosticMessage.get_field(result, "error")).left(4096),
		"dry_run": brief.operation == "preview" or GFVariantData.get_option_bool(result, "dry_run"),
		"runner_result": brief,
	}


## 核对终态的作业身份、提交状态和批次身份。
## [br]
## @api framework_internal
## [br]
## @param value: 已解码的本次终态。
## [br]
## @schema value: make_terminal 返回的控制协议。
## [br]
## @param job_id: 接收端所持有的作业编号。
## [br]
## @return: 终态可交给调用方时返回 true。
static func is_valid(value: Dictionary, job_id: String) -> bool:
	if (
		not is_same(
			value.get("format"),
			_FORMAT
		)
		or not is_same(
			value.get("job_id"),
			job_id
		)
		or not value.get("runner_result") is Dictionary
	):
		return false
	if (
		not value.get("success") is bool
		or not value.has("published")
		or not value.get("publication_status") is String
		or not value.get("exit_code") is int
		or not value.get("error") is String
		or not value.get("operation") is String
	):
		return false
	var run: Dictionary = value.runner_result
	if (
		value.success != (value.exit_code == 0)
		or not is_same(
			run.get("success"),
			value.success
		)
		or not run.has("published")
		or not is_same(
			run.get("publication_status"),
			value.publication_status
		)
		or not is_same(
			run.get("published"),
			value.published
		)
		or not is_same(
			run.get("operation"),
			value.operation
		)
	):
		return false
	match value.publication_status:
		"unknown":
			var attempt: Dictionary = GFVariantData.get_option_dictionary(run, "manifest")
			var batch: String = GFVariantData.get_option_string(attempt, "batch_id")
			var sha: String = GFVariantData.get_option_string(run, "candidate_sha256")
			return (
				value.operation == "publish"
				and not value.success
				and value.published == null
				and run.get("commit_exit_code") is int
				and not GFVariantData.get_option_string(run, "candidate_path").is_empty()
				and batch.length() == 32
				and batch.is_valid_hex_number()
				and sha.length() == 64
				and sha.is_valid_hex_number()
			)
		"committed":
			if (
				not is_same(value.published, true)
				or not value.success
				or value.operation != "publish"
			):
				return false
		"not_committed":
			if not is_same(value.published, false):
				return false
		_:
			return false
	if value.success:
		if value.operation not in [
			"compile",
			"preview",
			"publish",
		]:
			return false
		var manifest: Dictionary = GFVariantData.get_option_dictionary(run, "manifest")
		var batch: String = GFVariantData.get_option_string(manifest, "batch_id")
		var digest: String = GFVariantData.get_option_string(manifest, "input_digest")
		var diff: Dictionary = GFVariantData.get_option_dictionary(run, "release_diff")
		if (
			not diff.get("targets") is Dictionary
			or not diff.has("change_count")
			or not diff.get("known_change_count") is int
		):
			return false
		return (
			batch.length() == 32
			and batch.is_valid_hex_number()
			and digest.length() == 64
			and digest.is_valid_hex_number()
			and value.published == (value.operation == "publish")
		)
	return true


# --- 私有/辅助方法 ---

## 单独限制每条诊断或差异的展示开销，控制字段和精确计数不参加脱敏。
## [br]
## @api private
static func _details(values: Array) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var options: Dictionary = GFReportValueCodec.make_redaction_options(
		GFReportValueCodec.REDACTION_PROFILE_DEBUG,
		{
			"max_total_nodes": 128,
			"max_total_bytes": 4096,
			"max_depth": 12,
			"max_collection_items": 32,
			"max_string_length": 1024,
			"encode_dictionary_keys": false,
		}
	)
	for i: int in mini(
		values.size(),
		64
	):
		result.append(
			GFReportValueCodec.to_report_dictionary(
				values[i],
				options
			)
		)
	return result
