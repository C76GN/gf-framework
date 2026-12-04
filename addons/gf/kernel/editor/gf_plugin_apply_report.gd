@tool

# 编辑器贡献应用结果：在页面重建之间保留请求身份与实际安装结果。
extends RefCounted


# --- 常量 ---

## 直接读取内核诊断协议，支持工作区启动时生成报告。
## [br]
## @api private
const _DIAGNOSTIC_MESSAGE_SCRIPT = preload("res://addons/gf/kernel/core/gf_diagnostic_message.gd")


# --- 私有变量 ---

## 最新请求或完成结果，所有对外读取返回深复制。
## [br]
## @api private
var _report: Dictionary = {
	"status": "pending",
	"generation": 0,
	"settings": {},
	"issues": [],
	"issues_diagnostics": {},
}

## 最近完整或部分安装的实际设置快照。
## [br]
## @api private
var _installed_settings: Dictionary = {}


# --- 框架内部方法 ---

## 将贡献发现报告中的失败或降级转换为应用问题；可选贡献正常缺席不算降级。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param reports: standard 与工具贡献发现报告。
## [br]
## @schema reports: Array[Dictionary]，每项包含 ok、可选 partial 与 state。
## [br]
## @return: 每份不完整报告对应一个 contribution_records_incomplete 原因。
## [br]
## @schema return: Array of GFDiagnosticMessage records.
static func collect_discovery_issues(reports: Array[Dictionary]) -> Array[Dictionary]:
	var issues: Array[Dictionary] = []
	for report: Dictionary in reports:
		if (
			report.get("ok", false) != true
			or report.get("partial", false) == true
			or report.get("state", "") == "degraded"
		):
			issues.append(_DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.apply.contribution_records_incomplete", "contribution_records_incomplete"))
	return issues


## 登记最新请求；旧代完成不能覆盖新请求。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param generation: 刷新状态机请求代次。
## [br]
## @param settings: 本次请求对应的设置副本。
## [br]
## @schema settings: Dictionary of extension ProjectSettings names to saved values.
func request(generation: int, settings: Dictionary) -> void:
	_report = {
		"status": "pending",
		"generation": generation,
		"settings": settings.duplicate(true),
		"issues": [],
		"issues_diagnostics": {},
	}


## 核对应用前的设置身份，避免将扫描期间发生的新设置当成原请求。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param generation: 正在安装的代次。
## [br]
## @param settings: 即将安装的设置快照。
## [br]
## @schema settings: Dictionary of extension ProjectSettings names to values.
## [br]
## @return: 请求代次和设置完全匹配时返回 true。
func accepts(generation: int, settings: Dictionary) -> bool:
	return (
		_report["status"] == "pending"
		and _report["generation"] == generation
		and _report["settings"] == settings
	)


## 记录实际安装结果；有跳过或失败贡献时只能报告部分应用。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param generation: 完成代次。
## [br]
## @param settings: 安装时捕获的设置快照。
## [br]
## @param issues: 发现或安装阶段未能应用的原因。
## [br]
## @schema issues: Array of GFDiagnosticMessage records.
## [br]
## @schema settings: Dictionary of extension ProjectSettings names to values.
func complete(
	generation: int,
	settings: Dictionary,
	issues: Array[Dictionary]
) -> void:
	_installed_settings = settings.duplicate(true)
	if not accepts(generation, settings):
		return
	_report["status"] = "applied" if issues.is_empty() else "partial"
	var messages: Array[String] = []
	var bindings: Dictionary = {}
	for issue: Dictionary in issues:
		_DIAGNOSTIC_MESSAGE_SCRIPT.append_record(
			messages,
			bindings,
			issue
		)
	_report["issues"] = messages
	_report["issues_diagnostics"] = bindings


## 记录本次未能执行安装的原因，不宣称已恢复旧贡献。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param generation: 失败代次。
## [br]
## @param reason: 非空失败原因。
func fail(generation: int, reason: String) -> void:
	if _report["generation"] != generation:
		return
	_report["status"] = "failed"
	_report["issues"] = [reason]
	_report["issues_diagnostics"] = {
		"0": _DIAGNOSTIC_MESSAGE_SCRIPT.create(
			"editor.apply." + reason,
			reason
		),
	}


## 获取结果；设置已再次改变时显示待应用，保留上次结果供诊断。
## [br]
## @api framework_internal
## [br]
## @layer kernel/editor
## [br]
## @param settings: 当前设置快照。
## [br]
## @schema settings: Dictionary of extension ProjectSettings names to values.
## [br]
## @return: 独立结果副本。
## [br]
## @schema return: Dictionary with status (pending/applied/partial/failed), generation: int, settings: Dictionary, installed_settings: Dictionary, issues: Array[String], issues_diagnostics:Dictionary keyed by decimal list index, and previous_status:String.
func get_report(settings: Dictionary) -> Dictionary:
	var result: Dictionary = _report.duplicate(true)
	result["installed_settings"] = _installed_settings.duplicate(true)
	result["previous_status"] = result["status"]
	if result["settings"] != settings:
		result["status"] = "pending"
		result["issues"] = ["settings_changed"]
		result["issues_diagnostics"] = { "0": _DIAGNOSTIC_MESSAGE_SCRIPT.create("editor.apply.settings_changed", "settings_changed") }
	return result
