@tool
# 作业控制字段独立于可截断的展示明细。写入方和接收方共同验证终态。
extends RefCounted


# --- 常量 ---

## 框架私有的后台作业树。与作者目录、生成目录及编译依赖互斥。
## [br]
## @api framework_internal
const JOBS_ROOT: String = "user://gf-config/jobs"

## 进程间终态协议的格式身份。
## [br]
## @api private
const _FORMAT: String = "gf.config.export_job.v4"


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
## @schema return: format、job_id、success、exit_code、operation、error 和 runner_result。
static func make_terminal(job_id: String, result: Dictionary) -> Dictionary:
	var summary: Dictionary = make_command_report(result)
	# 工作进程只完成暂存。真实交付的产物路径与状态由宿主生成。
	if not GFVariantData.get_option_bool(summary, "dry_run"):
		var runner: Dictionary = summary.runner_result
		for key: String in [
			"save_result",
			"access_result",
			"manifest_result",
		]:
			var _removed: bool = runner.erase(key)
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
## @schema return: success、exit_code、operation、error 和 runner_result。
static func make_command_report(result: Dictionary) -> Dictionary:
	var run: Dictionary = GFVariantData.get_option_dictionary(result, "runner_result")
	var report: Dictionary = GFVariantData.get_option_dictionary(run, "report").duplicate(false)
	var issues: Array = GFVariantData.get_option_array(report, "issues")
	report["issue_count"] = issues.size()
	report["issues"] = _issue_details(issues)
	var brief: Dictionary = {
		"operation": str(result.get("operation", "export")),
		"report": report,
		"dry_run": GFVariantData.get_option_bool(result, "dry_run"),
		"targets": GFVariantData.get_option_dictionary(run, "targets"),
		"failed_target": run.get("failed_target", ""),
		"export_result": {
			"strict_blocked": GFVariantData.get_option_bool(
				GFVariantData.get_option_dictionary(run, "export_result"),
				"strict_blocked"
			),
		},
	}
	for key: String in [
		"save_result",
		"access_result",
		"manifest_result",
	]:
		var artifact: Dictionary = GFVariantData.get_option_dictionary(run, key)
		if not artifact.is_empty():
			brief[key] = {
				"path": artifact.get("path", ""),
				"output_path": artifact.get(
					"output_path",
					artifact.get("path", "")
				),
				"written": artifact.get("written", false),
				"success": artifact.get("success", false),
			}
	return {
		"success": GFVariantData.get_option_bool(result, "success"),
		"exit_code": GFVariantData.get_option_int(
			result,
			"exit_code",
			1
		),
		"operation": brief.operation,
		"error": GFDiagnosticMessage.raw_text(GFDiagnosticMessage.get_field(result, "error")).left(4096),
		"dry_run": GFVariantData.get_option_bool(result, "dry_run"),
		"runner_result": brief,
	}


## 核对终态的作业身份、退出码和导出结果。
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
	return (
		value.get("format") == _FORMAT
		and value.get("job_id") == job_id
		and value.get("operation") == "export"
		and value.get("runner_result") is Dictionary
		and value.get("success") is bool
		and value.get("exit_code") is int
		and value.success == (value.exit_code == 0)
	)


# --- 私有/辅助方法 ---

## 单独限制每条诊断的展示开销，控制字段和精确计数不参加脱敏。
## [br]
## @api private
static func _issue_details(values: Array) -> Array[Dictionary]:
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
		var issue: Dictionary = GFVariantData.as_dictionary(values[i]).duplicate(false)
		# 标识符按 JSON 字符串传递，row_key、值和结构化消息参数沿用报告编码。
		for key: String in [
			"table_name",
			"field",
			"target_id",
			"field_path",
			"source",
			"sheet_name",
			"sheet_path",
			"cell",
			"rule_id",
			"locale",
			"message_key",
			"parameter",
		]:
			if issue.get(key) is StringName:
				issue[key] = str(issue[key])
		result.append(GFReportValueCodec.to_report_dictionary(issue, options))
	return result
