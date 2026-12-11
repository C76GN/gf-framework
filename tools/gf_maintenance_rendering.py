#!/usr/bin/env python3
"""将同一份结构化维护结果呈现为终端文字、GitHub 注解或 UTF-8 JSON。"""

from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path
from typing import Any


_JSON_OUTPUT_PATH: Path | None = None


def set_json_output_path(path: Path | None) -> None:
	"""为 JSON 结果指定 UTF-8 文件目的地，传入 None 时恢复标准输出。"""
	global _JSON_OUTPUT_PATH
	_JSON_OUTPUT_PATH = path


def print_output(data: dict[str, Any], as_json: bool, renderer: Any) -> None:
	"""按调用方选择输出文本或严格 JSON，只有 JSON 模式使用已配置的文件目的地。"""
	if as_json:
		payload = encode_strict_json(data, indent=2, trailing_newline=True)
		if _JSON_OUTPUT_PATH is not None:
			write_utf8_json_output(_JSON_OUTPUT_PATH, payload)
		else:
			print(payload, end="")
	else:
		print(renderer(data))


def encode_strict_json(
	data: Any,
	*,
	indent: int | None = None,
	trailing_newline: bool = False,
) -> str:
	"""编码标准 JSON，拒绝 NaN 或无穷大等非有限数值。"""
	payload = json.dumps(
		data,
		ensure_ascii=False,
		indent=indent,
		allow_nan=False,
	)
	return payload + ("\n" if trailing_newline else "")


def write_json_object_atomic(path: Path, data: Any) -> None:
	"""先完成严格 JSON 序列化，成功后再原子替换目标。"""
	write_utf8_json_output(
		path,
		encode_strict_json(data, indent=2, trailing_newline=True),
	)


def write_utf8_json_output(path: Path, payload: str) -> None:
	"""将 JSON 文本以不带 BOM 的 UTF-8 原子写入目标。"""
	path.parent.mkdir(parents=True, exist_ok=True)
	temporary_path: Path | None = None
	try:
		with tempfile.NamedTemporaryFile(
			mode="w",
			encoding="utf-8",
			newline="\n",
			dir=path.parent,
			prefix=f".{path.name}.",
			suffix=".tmp",
			delete=False,
		) as temporary_file:
			temporary_path = Path(temporary_file.name)
			temporary_file.write(payload)
			temporary_file.flush()
			os.fsync(temporary_file.fileno())
		os.replace(temporary_path, path)
		temporary_path = None
	finally:
		if temporary_path is not None:
			temporary_path.unlink(missing_ok=True)


def render_summary_text(data: dict[str, Any]) -> str:
	"""汇总分支、版本和 API 规模，发布检查未执行时在文字中明确标出。"""
	release = data["release"]
	catalog = data["api_catalog"]
	release_ok = release.get("ok")
	release_state = "not-run" if release_ok == None else str(release_ok)
	lines = [
		f"root: {data['root']}",
		f"git: {data['git']['branch']} {data['git']['head']} dirty={data['git']['dirty_file_count']}",
		f"version: {release['version']} release_ok={release_state}",
		f"api: classes={catalog.get('class_count', 0)} methods={catalog.get('method_count', 0)} schema={catalog.get('schema_version', '')}",
		"checks: python tools/gf_maintenance.py check --suite full",
		"mcp: python tools/gf_mcp_server.py",
	]
	if release_ok == None:
		lines.append("release: skipped; use `python tools/gf_maintenance.py summary --release` for release diagnostics")
	elif release["issues"]:
		lines.append("release issues:")
		lines.extend(f"- {issue}" for issue in release["issues"])
	return "\n".join(lines)


def render_api_search_text(data: dict[str, Any]) -> str:
	"""列出查询范围和匹配的所有者，每项至多展示前三个匹配成员。"""
	lines = [f"query: {data['query']} scope={data['scope']} matches={data['count']}"]
	for item in data["results"]:
		lines.append(f"- {item['owner_name']} [{item['visibility']}] | {item['module']} | {item['path']}")
		for match in item["member_matches"][:3]:
			lines.append(f"  - [{match['visibility']}] {match['kind']} {match['signature']}")
	return "\n".join(lines)


def render_api_class_text(data: dict[str, Any]) -> str:
	"""显示类型的继承、路径和按种类分组的成员，维护查询同时呈现成员说明。"""
	if not data.get("found"):
		return data["message"]
	lines = [
		f"{data['owner_name']} extends {data['extends']}",
		f"scope: {data['scope']} visibility={data['visibility']} kind={data['owner_kind']}",
		f"path: {data['path']}",
		f"module: {data['module']}",
	]
	for line in data.get("summary", [])[:5]:
		lines.append(f"summary: {line}")
	for group in ("signals", "enums", "constants", "variables", "methods"):
		items = data.get(group, [])
		if not items:
			continue
		lines.append(f"{group}:")
		for item in items:
			lines.append(f"- [{item['visibility']}] {item['signature']}")
			if data["scope"] == "maintenance":
				lines.extend(f"  {line}" for line in item["docs"])
	return "\n".join(lines)


def render_api_module_text(data: dict[str, Any]) -> str:
	"""显示模块的总数与返回数，找不到模块时列出可用候选。"""
	if not data.get("found"):
		lines = [data["message"]]
		available = data.get("available_modules", [])
		if available:
			lines.append("available modules:")
			lines.extend(f"- {module}" for module in available)
		return "\n".join(lines)
	lines = [
		f"query: {data['query']} scope={data['scope']}",
		f"owners: {data['returned_owner_count']}/{data['owner_count']}",
		f"classes: {data['returned_class_count']}/{data['class_count']} truncated={data['truncated']}",
		"modules:",
	]
	for module, stats in sorted(data["matched_modules"].items()):
		lines.append(f"- {module}: classes={stats['classes']} methods={stats['methods']}")
	lines.append("owners:")
	for item in [*data["classes"], *data["scripts"]]:
		lines.append(f"- {item['owner_name']} [{item['visibility']}] extends {item['extends']} | {item['path']}")
		counts = item["member_counts"]
		lines.append(
			"  members: "
			f"signals={counts['signals']} enums={counts['enums']} constants={counts['constants']} "
			f"variables={counts['variables']} methods={counts['methods']}"
		)
		for member in item.get("members", []):
			lines.append(f"  - [{member['visibility']}] {member['signature']}")
	return "\n".join(lines)


def render_workspace_status_text(data: dict[str, Any]) -> str:
	"""按类别显示工作区变更，每类列出至多二十个路径，并附推荐检查。"""
	lines = [
		f"root: {data['root']}",
		f"git: {data['branch']} {data['head']} dirty={data['dirty_file_count']}",
		f"scope: {data.get('scope', 'worktree')}",
		f"ai_analysis_ignored: {data['ai_analysis_ignored']}",
	]
	if data.get("selected_paths"):
		lines.append("selected paths:")
		lines.extend(f"- {path}" for path in data["selected_paths"])
	for category, files in data["categories"].items():
		if not files:
			continue
		lines.append(f"{category}: {len(files)}")
		lines.extend(f"- {item['status']} {item['path']}" for item in files[:20])
		if len(files) > 20:
			lines.append(f"- ... {len(files) - 20} more")
	if data["recommended_checks"]:
		lines.append("recommended checks:")
		lines.extend(f"- {command}" for command in data["recommended_checks"])
	return "\n".join(lines)


def render_project_settings_drift_text(data: dict[str, Any]) -> str:
	"""分别呈现暂存和未暂存的项目设置差异，以便定位改写来源。"""
	lines = [
		(
			f"project_settings_drift: ok={data['ok']} "
			f"unstaged={data['unstaged_changed']} staged={data['staged_changed']}"
		),
	]
	for issue in data["issues"]:
		lines.append(f"- {issue}")
	if data["unstaged_diff"]:
		lines.append(indent_text(trim_text(data["unstaged_diff"], 4000), "  unstaged_diff: "))
	if data["staged_diff"]:
		lines.append(indent_text(trim_text(data["staged_diff"], 4000), "  staged_diff: "))
	return "\n".join(lines)


def render_path_hygiene_text(data: dict[str, Any]) -> str:
	"""按问题种类和路径列出跟踪清单中的路径异常。"""
	lines = [
		(
			f"path_hygiene: ok={data['ok']} "
			f"tracked={data['tracked_file_count']} "
			f"untracked={data.get('untracked_file_count', 0)} "
			f"scanned={data.get('scanned_file_count', data['tracked_file_count'])} "
			f"issues={data['issue_count']}"
		),
	]
	for issue in data["issues"]:
		lines.append(f"- {issue['kind']}: {issue.get('path', '')} {issue.get('message', '')}".rstrip())
		if issue.get("paths"):
			for path in issue["paths"]:
				lines.append(f"  path: {path}")
	return "\n".join(lines)


def render_diagnostic_policy_text(data: dict[str, Any]) -> str:
	"""列出诊断模板与转发计数，并把问题定位到源码行。"""
	lines = [
		f"diagnostic_policy: {'PASS' if data['ok'] else 'FAIL'}",
		f"scripts={data['scanned_file_count']} calls={data['native_call_count']} codes={data['diagnostic_code_count']} forwarders={data['forwarded_call_count']}",
	]
	for issue in data["issues"]:
		lines.append(f"{issue['path']}:{issue['line']}: {issue['kind']}: {issue['message']}")
	if data["issues_truncated"]:
		lines.append(f"Showing the first {len(data['issues'])} of {data['issue_count']} issues.")
	return "\n".join(lines)


def render_gdscript_readability_text(data: dict[str, Any]) -> str:
	"""按行列展示违反的排版规则及建议，同时标明扫描是否完整。"""
	lines = [
		f"gdscript_readability: {'PASS' if data['ok'] else 'FAIL'}",
		(
			f"scripts={data['scanned_file_count']} "
			f"policy={data['policy_version']} complete={data['complete']}"
		),
	]
	for issue in data["issues"]:
		lines.append(
			f"{issue['path']}:{issue['line']}:{issue['column']}: "
			f"{issue['rule']}: {issue['message']}"
		)
		lines.append(f"  fix: {issue['suggestion']}")
	return "\n".join(lines)


def render_codeql_suppression_policy_text(data: dict[str, Any]) -> str:
	"""汇总已检查的源码、CodeQL 配置及发现的抑制项。"""
	lines = [
		(
			f"codeql_suppression_policy: ok={data['ok']} "
			f"tracked={data['tracked_file_count']} "
			f"python={data['python_file_count']} "
			f"configs={data['codeql_config_file_count']} "
			f"suppressions={data['suppression_count']} "
			f"issues={data['issue_count']}"
		),
	]
	for issue in data["issues"]:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		lines.append(
			f"- {issue['kind']}: {location} {issue.get('message', '')}".rstrip()
		)
	return "\n".join(lines)


def render_api_since_touched_text(data: dict[str, Any]) -> str:
	"""列出本次变更触及的 API 版本标签问题，并报告实际扫描量。"""
	lines = [
		(
			f"api_since_touched: ok={data['ok']} "
			f"changed_gdscript={data['changed_gdscript_file_count']} "
			f"scanned={data['scanned_file_count']} "
			f"issues={data['issue_count']}"
		),
	]
	for issue in data["issues"]:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		declaration = issue.get("declaration", "")
		suffix = f" {declaration}" if declaration else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_dependency_boundary_text(data: dict[str, Any]) -> str:
	"""展示扩展清单、标准库与扩展类型的扫描数量及依赖违规。"""
	lines = [
		(
			f"dependency_boundary: ok={data['ok']} "
			f"manifests={data['manifest_count']} "
			f"extension_ids={data['extension_id_count']} "
			f"standard_classes={data['standard_class_count']} "
			f"extension_classes={data['extension_class_count']} "
			f"issues={data['issue_count']}"
		),
	]
	for issue in data["issues"]:
		details = []
		for key in ("extension_id", "field", "symbol"):
			if issue.get(key):
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {issue.get('path', '')}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_changelog_policy_text(data: dict[str, Any]) -> str:
	"""按版本段与源码行显示更新日志的发布策略问题。"""
	lines = [
		(
			f"changelog_policy: ok={data['ok']} "
			f"version={data['framework_version']} "
			f"mode={data['mode']} "
			f"release_target={data.get('release_target_version', '')} "
			f"sections={data['section_count']} "
			f"issues={data['issue_count']}"
		),
	]
	api_baseline = data.get("api_baseline", {})
	if api_baseline:
		summary = api_baseline.get("summary", {})
		lines.append(
			"- api_baseline: "
			f"ok={api_baseline.get('ok', False)} "
			f"base={api_baseline.get('base_tag', '')} "
			f"breaking={summary.get('breaking_change_count', 0)} "
			f"compatible={summary.get('compatible_change_count', 0)}"
		)
	if data.get("extension_count") is not None:
		lines.append(
			"- extensions: "
			f"count={data.get('extension_count', 0)} "
			f"mismatches={len(data.get('extension_mismatches', []))}"
		)
	for section in data["sections"]:
		lines.append(
			f"- section: line={section['line']} version={section['version']} heading={section['heading']}"
		)
	for issue in data["issues"]:
		lines.append(f"- {issue}")
	return "\n".join(lines)


def render_public_docs_boundary_text(data: dict[str, Any]) -> str:
	"""将公开手册暴露内部内容的问题按类型列出。"""
	lines = [
		(
			f"public_docs_boundary: ok={data['ok']} "
			f"files={data['file_count']} "
			f"issues={data['issue_count']}"
		),
	]
	for issue in data["issues"]:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		symbol = issue.get("symbol", "")
		suffix = f" ({symbol})" if symbol else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_public_api_boundary_text(data: dict[str, Any]) -> str:
	"""显示公开 API 边界扫描的文件量及具体违规。"""
	lines = [
		(
			f"public_api_boundary: ok={data['ok']} "
			f"files={data['file_count']} "
			f"issues={data['issue_count']}"
		),
	]
	for issue in data["issues"]:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		symbol = issue.get("symbol", "")
		suffix = f" ({symbol})" if symbol else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def format_counter_summary(items: list[dict[str, Any]], limit: int = 8) -> str:
	parts: list[str] = []
	for item in items[:limit]:
		parts.append(f"{item.get('key', '')}={item.get('count', 0)}")
	if len(items) > limit:
		parts.append(f"...+{len(items) - limit}")
	return ", ".join(parts)


def render_resource_boundary_text(data: dict[str, Any]) -> str:
	"""从资源引用检查报告生成摘要，并呈现所选的定位信息。"""
	lines = [
		(
			f"resource_boundary: ok={data['ok']} "
			f"report_only={data.get('report_only', True)} "
			f"files={data['file_count']} "
			f"issues={data['issue_count']} "
			f"warnings={data.get('warning_count', 0)} "
			f"info={data.get('info_count', 0)} "
			f"observations={data.get('observation_count', 0)}"
		),
	]
	kind_summary = format_counter_summary(data.get("issue_kind_counts", []))
	extension_summary = format_counter_summary(data.get("target_extension_counts", []))
	source_kind_summary = format_counter_summary(data.get("source_kind_counts", []))
	source_package_summary = format_counter_summary(data.get("source_package_counts", []))
	target_package_summary = format_counter_summary(data.get("target_package_counts", []))
	source_target_package_summary = format_counter_summary(data.get("source_target_package_counts", []))
	observation_kind_summary = format_counter_summary(data.get("observation_kind_counts", []))
	observation_extension_summary = format_counter_summary(data.get("observation_target_extension_counts", []))
	observation_source_kind_summary = format_counter_summary(data.get("observation_source_kind_counts", []))
	observation_source_package_summary = format_counter_summary(data.get("observation_source_package_counts", []))
	observation_target_package_summary = format_counter_summary(data.get("observation_target_package_counts", []))
	observation_source_target_package_summary = format_counter_summary(data.get("observation_source_target_package_counts", []))
	if kind_summary:
		lines.append(f"kinds: {kind_summary}")
	if extension_summary:
		lines.append(f"target_extensions: {extension_summary}")
	if source_kind_summary:
		lines.append(f"source_kinds: {source_kind_summary}")
	if source_package_summary:
		lines.append(f"source_packages: {source_package_summary}")
	if target_package_summary:
		lines.append(f"target_packages: {target_package_summary}")
	if source_target_package_summary:
		lines.append(f"source_target_packages: {source_target_package_summary}")
	if observation_kind_summary:
		lines.append(f"observation_kinds: {observation_kind_summary}")
	if observation_extension_summary:
		lines.append(f"observation_target_extensions: {observation_extension_summary}")
	if observation_source_kind_summary:
		lines.append(f"observation_source_kinds: {observation_source_kind_summary}")
	if observation_source_package_summary:
		lines.append(f"observation_source_packages: {observation_source_package_summary}")
	if observation_target_package_summary:
		lines.append(f"observation_target_packages: {observation_target_package_summary}")
	if observation_source_target_package_summary:
		lines.append(f"observation_source_target_packages: {observation_source_target_package_summary}")
	warning_issues = [issue for issue in data["issues"] if issue.get("severity") == "warning"]
	info_issues = [issue for issue in data["issues"] if issue.get("severity") != "warning"]
	display_limit = 12
	display_issues = [*warning_issues[:display_limit]]
	if len(display_issues) < display_limit:
		display_issues.extend(info_issues[:display_limit - len(display_issues)])
	for issue in display_issues:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		target = issue.get("target", "")
		callee = issue.get("callee", "")
		severity = issue.get("severity", "")
		source_kind = issue.get("source_kind", "")
		source_package = issue.get("source_package", "")
		target_package = issue.get("target_package", "")
		details = []
		if severity:
			details.append(f"severity={severity}")
		if callee:
			details.append(f"callee={callee}")
		if source_kind:
			details.append(f"source_kind={source_kind}")
		if source_package:
			details.append(f"source_package={source_package}")
		if target_package:
			details.append(f"target_package={target_package}")
		if target:
			details.append(f"target={target}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	if len(data["issues"]) > len(display_issues):
		lines.append(f"... {len(data['issues']) - len(display_issues)} more issue(s) omitted from text output; use --json for the full report.")
	if data.get("observation_count", 0) > 0:
		lines.append("Observations are summarized separately; pass --include-observations --json for full records.")
	return "\n".join(lines)


def render_content_package_boundary_text(data: dict[str, Any]) -> str:
	"""汇总内容包、清单及资源数，并呈现资源归属问题。"""
	lines = [
		(
			f"content_package_boundary: ok={data['ok']} "
			f"manifests={data['manifest_count']} "
			f"packages={data['package_count']} "
			f"resources={data['resource_count']} "
			f"issues={data['issue_count']}"
		),
	]
	kind_summary = format_counter_summary(data.get("issue_kind_counts", []))
	if kind_summary:
		lines.append(f"kinds: {kind_summary}")
	for issue in data["issues"]:
		location = issue.get("path", "")
		details = []
		for key in ("field", "row_index", "row_key", "actual_value"):
			if key in issue:
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_asset_lifecycle_boundary_text(data: dict[str, Any]) -> str:
	"""展示资源生命周期规则涉及的文件数及问题位置。"""
	lines = [
		(
			f"asset_lifecycle_boundary: ok={data['ok']} "
			f"report_only={data.get('report_only', True)} "
			f"files={data['file_count']} "
			f"issues={data['issue_count']} "
			f"warnings={data.get('warning_count', 0)} "
			f"info={data.get('info_count', 0)}"
		),
	]
	kind_summary = format_counter_summary(data.get("issue_kind_counts", []))
	if kind_summary:
		lines.append(f"kinds: {kind_summary}")
	for issue in data["issues"]:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		details = []
		for key in ("severity", "callee", "target"):
			if issue.get(key):
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_project_profile_boundary_text(data: dict[str, Any]) -> str:
	"""把项目布局配置检查的结论与问题整理为终端文本。"""
	lines = [
		(
			f"project_profile_boundary: ok={data['ok']} "
f"executor={data.get('executor', 'godot_gdscript')} "
			f"profile_found={data.get('profile_found', False)} "
			f"profile={data.get('profile_path', '')} "
			f"files={data.get('file_count', 0)} "
			f"issues={data['issue_count']} "
			f"errors={data.get('error_count', 0)} "
			f"warnings={data.get('warning_count', 0)} "
			f"info={data.get('info_count', 0)}"
		),
	]
	kind_summary = format_counter_summary(data.get("issue_kind_counts", []))
	if kind_summary:
		lines.append(f"kinds: {kind_summary}")
	for issue in data["issues"]:
		location = issue.get("path", "")
		details = []
		for key in ("severity", "rule_id", "zone_id", "field", "actual_value", "expected_value"):
			if issue.get(key):
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	lines.extend(data.get("cleanup_errors", ()))
	return "\n".join(lines)


def render_package_boundary_text(data: dict[str, Any]) -> str:
	"""按模块清单、包与源码路径汇总归属检查。"""
	lines = [
		(
			f"package_boundary: ok={data['ok']} "
			f"manifests={data['manifest_count']} "
			f"packages={data['package_count']} "
			f"paths={data['path_count']} "
			f"issues={data['issue_count']}"
		),
	]
	kind_counts = format_counter_summary(data.get("kind_counts", []))
	issue_counts = format_counter_summary(data.get("issue_kind_counts", []))
	if kind_counts:
		lines.append(f"package_kinds: {kind_counts}")
	if issue_counts:
		lines.append(f"issue_kinds: {issue_counts}")
	for issue in data["issues"]:
		location = issue.get("path", "")
		details = []
		for key in ("field", "row_index", "row_key", "actual_value", "expected_value"):
			if key in issue:
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_package_closure_audit_text(data: dict[str, Any]) -> str:
	"""按严重程度汇总模块依赖闭包中的错误、警告及信息项。"""
	lines = [
		(
			f"package_closure_audit: ok={data['ok']} "
			f"packages={data['package_count']} "
			f"closures={data['closure_count']} "
			f"errors={data['error_count']} "
			f"warnings={data['warning_count']} "
			f"info={data['info_count']}"
		),
	]
	kind_counts = format_counter_summary(data.get("kind_counts", []))
	severity_counts = format_counter_summary(data.get("severity_counts", []))
	if kind_counts:
		lines.append(f"package_kinds: {kind_counts}")
	if severity_counts:
		lines.append(f"severity: {severity_counts}")
	visible_closures = [
		row
		for row in data.get("closures", [])
		if (
			row.get("kind") == "preset"
			or
			(
				row.get("kind") == "extension"
				and int(row.get("closure_count", 0)) > data.get("extension_total_warning_threshold", 8)
			)
		)
	]
	for row in visible_closures[:8]:
		lines.append(
			f"- closure: {row.get('package_id')} "
			f"kind={row.get('kind')} "
			f"total={row.get('closure_count')} "
			f"standard={row.get('standard_count')} "
			f"extension={row.get('extension_count')} "
			f"payload_files={row.get('payload_file_count', 0)} "
			f"payload_gdscript={row.get('payload_gdscript_count', 0)} "
			f"payload_bytes={row.get('payload_size_bytes', 0)}"
		)
	for fan_in in data.get("standard_fan_in", [])[:8]:
		lines.append(
			f"- fan_in: {fan_in.get('package_id')} "
			f"dependents={fan_in.get('dependent_count')}"
		)
	for issue in data["issues"]:
		location = issue.get("path", "")
		details = []
		for key in ("severity", "row_key", "actual_value", "expected_value"):
			if key in issue:
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_package_source_boundary_text(data: dict[str, Any]) -> str:
	"""展示模块源码归属扫描的文件数与跨边界问题。"""
	lines = [
		(
			f"package_source_boundary: ok={data['ok']} "
			f"packages={data['package_count']} "
			f"source_files={data['source_file_count']} "
			f"distribution_files={data.get('distribution_file_count', 0)} "
			f"issues={data['issue_count']}"
		),
	]
	issue_counts = format_counter_summary(data.get("issue_kind_counts", []))
	if issue_counts:
		lines.append(f"issue_kinds: {issue_counts}")
	for issue in data["issues"]:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		details = []
		for key in ("row_key", "symbol", "target", "expected_value"):
			if issue.get(key):
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_package_external_command_audit_text(data: dict[str, Any]) -> str:
	"""显示外部命令审计摘要，并仅展开显示上限内的问题。"""
	lines = [
		(
			f"package_external_command_audit: ok={data['ok']} "
			f"report_only={data.get('report_only', True)} "
			f"packages={data.get('package_count', 0)} "
			f"source_files={data['source_file_count']} "
			f"issues={data['issue_count']} "
			f"errors={data.get('error_count', 0)} "
			f"warnings={data.get('warning_count', 0)} "
			f"info={data.get('info_count', 0)}"
		),
	]
	kind_summary = format_counter_summary(data.get("issue_kind_counts", []))
	api_summary = format_counter_summary(data.get("api_counts", []))
	command_summary = format_counter_summary(data.get("command_counts", []))
	if kind_summary:
		lines.append(f"kinds: {kind_summary}")
	if api_summary:
		lines.append(f"apis: {api_summary}")
	if command_summary:
		lines.append(f"commands: {command_summary}")
	display_limit = 16
	for issue in data["issues"][:display_limit]:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		details = []
		for key in ("severity", "row_key", "api", "command"):
			if issue.get(key):
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	if len(data["issues"]) > display_limit:
		lines.append(f"... {len(data['issues']) - display_limit} more issue(s) omitted from text output; use --json for the full report.")
	return "\n".join(lines)


def render_core_only_smoke_text(data: dict[str, Any]) -> str:
	"""显示仅安装内核时发现的标准库依赖及检查结果。"""
	lines = [
		(
			f"core_only_smoke: ok={data['ok']} "
			f"files={data['file_count']} "
			f"standard_classes={data['standard_class_count']} "
			f"issues={data['issue_count']}"
		),
	]
	issue_counts = format_counter_summary(data.get("issue_kind_counts", []))
	if issue_counts:
		lines.append(f"issue_kinds: {issue_counts}")
	for issue in data["issues"]:
		location = f"{issue.get('path', '')}:{issue.get('line', '')}".rstrip(":")
		details = []
		for key in ("symbol", "field", "actual_value"):
			if issue.get(key):
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_core_plugin_bootstrap_smoke_text(data: dict[str, Any]) -> str:
	"""按实际插件启动场景汇总验收结果与问题。"""
	lines = [
		(
			f"core_plugin_bootstrap_smoke: ok={data['ok']} "
			f"scenarios={data['scenario_count']} "
			f"issues={data['issue_count']}"
		),
	]
	for scenario in data["scenarios"]:
		lines.append(
			f"- {scenario.get('name', '')}: "
			f"ok={scenario.get('ok', False)} "
			f"return_code={scenario.get('return_code', -1)}"
		)
	issue_counts = format_counter_summary(data.get("issue_kind_counts", []))
	if issue_counts:
		lines.append(f"issue_kinds: {issue_counts}")
	for issue in data["issues"]:
		location = issue.get("path", "")
		details = []
		for key in ("row_key", "actual_value"):
			if issue.get(key):
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_package_focused_gut_mapping_text(data: dict[str, Any]) -> str:
	"""汇总模块至定向 GUT 测试的映射及异常。"""
	lines = [
		(
			f"package_focused_gut_mapping: ok={data['ok']} "
			f"packages={data.get('package_count', 0)} "
			f"mapped={data.get('mapped_package_count', 0)} "
			f"tests={data.get('test_count', 0)} "
			f"issues={data['issue_count']}"
		),
		f"mapping: {data.get('mapping_path', '')}",
	]
	issue_counts = format_counter_summary(data.get("issue_kind_counts", []))
	if issue_counts:
		lines.append(f"issue_kinds: {issue_counts}")
	for issue in data["issues"]:
		location = issue.get("path", "")
		details = []
		for key in ("row_key", "row_index", "field", "actual_value", "expected_value"):
			if issue.get(key) != None and issue.get(key) != "":
				details.append(f"{key}={issue[key]}")
		suffix = f" ({', '.join(details)})" if details else ""
		lines.append(f"- {issue['kind']}: {location}{suffix} {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_gut_shard_plan_text(data: dict[str, Any]) -> str:
	"""列出分片的脚本与测试数量，并呈现用于分片比较的计时观察。"""
	lines = [
		(
			f"gut_shard_plan: ok={data['ok']} mode={data['mode']} "
			f"scripts={data['inventory_count']} shards={data['shard_count']} "
			f"issues={len(data['issues'])}"
		),
		f"manifest: {data['manifest_path']} digest={data.get('manifest_digest', '')}",
	]
	observation_policy = data.get("observation_policy", {})
	lines.append(
		"policy: "
		f"skips={observation_policy.get('skip_count', 0)} "
		f"cache_reads={observation_policy.get('cache_read_count', 0)} "
		f"cache_writes={observation_policy.get('cache_write_count', 0)} "
		f"reuse={observation_policy.get('reuse_count', 0)}"
	)
	for shard in data.get("shards", []):
		shard_line = (
			f"- {shard['name']}: role={shard['role']} scripts={shard['script_count']}"
		)
		if "test_count" in shard:
			shard_line += f" tests={shard['test_count']}"
		if "duration_seconds" in shard:
			shard_line += f" duration={float(shard['duration_seconds']):.3f}s"
		if "testcase_duration_seconds" in shard:
			shard_line += (
				f" testcase_duration={float(shard['testcase_duration_seconds']):.3f}s"
			)
		if "duration_scope" in shard:
			shard_line += f" duration_scope={shard['duration_scope']}"
		if "lifecycle_assertion_count" in shard:
			shard_line += (
				f" lifecycle_assertions={shard['lifecycle_assertion_count']}"
			)
		status_counts = shard.get("status_counts")
		if isinstance(status_counts, dict):
			shard_line += " statuses=" + ", ".join(
				f"{status}={status_counts.get(status, 0)}"
				for status in ("passed", "failed", "pending", "no_asserts", "skipped")
			)
		lines.append(shard_line)
	execution = data.get("execution", {})
	lines.append(
		f"execution: performed={execution.get('performed', False)} "
		f"result_accepted={execution.get('result_accepted', False)}"
	)
	if execution.get("performed"):
		for phase in ("import", "gut"):
			phase_report = execution.get(phase)
			if isinstance(phase_report, dict):
				lines.append(
					f"{phase}: exit={phase_report.get('exit_code', 1)} "
					f"duration={phase_report.get('duration_seconds', 0.0):.3f}s"
				)
	junit = data.get("junit")
	if isinstance(junit, dict):
		junit_parts = [f"input_complete={junit.get('input_complete', False)}"]
		for key in (
			"completeness_basis",
			"duration_scope",
			"assertion_counts_complete",
		):
			if key in junit:
				junit_parts.append(f"{key}={junit[key]}")
		for key in (
			"script_count",
			"covered_script_count",
			"test_count",
			"assertion_count",
			"lifecycle_assertion_count",
			"failure_test_count",
			"failure_assertion_count",
			"pending_assertion_count",
		):
			if key in junit:
				junit_parts.append(f"{key}={junit[key]}")
		for key in ("duration_seconds", "testcase_duration_seconds"):
			if key in junit:
				junit_parts.append(f"{key}={float(junit[key]):.3f}")
		unknown_reason = junit.get("assertion_count_unknown_reason")
		if unknown_reason:
			junit_parts.append(f"assertion_count_unknown_reason={unknown_reason}")
		status_counts = junit.get("status_counts")
		if isinstance(status_counts, dict):
			junit_parts.append(
				"statuses=" + ", ".join(
					f"{status}={status_counts.get(status, 0)}"
					for status in ("passed", "failed", "pending", "no_asserts", "skipped")
				)
			)
		lines.append("junit: " + " ".join(junit_parts))
	for issue in data["issues"]:
		lines.append(f"- {issue['kind']}: {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_gut_shard_run_text(data: dict[str, Any]) -> str:
	"""分别报告分片完成、失败、未报告和未调度的数量，以及与对照结果的核对状态。"""
	lines = [
		(
			f"gut_shard_run: ok={data['ok']} candidate_eligible={data['candidate_eligible']} "
			f"qualified={data['qualified']} qualification={data['qualification_status']} "
			f"jobs={data['jobs']} executed={data['executed_shard_count']}/{data['shard_count']} "
			f"completed={data['completed_shard_count']} successful={data['successful_shard_count']} "
			f"failed={data['failed_shard_count']} unreported={data['unreported_shard_count']} "
			f"not_scheduled={data['not_scheduled_shard_count']} issues={len(data['issues'])}"
		),
		(
			f"manifest: {data['manifest_path']} digest={data.get('manifest_digest', '')} "
			f"inventory={data.get('inventory_count', 0)}:{data.get('inventory_digest', '')} "
			f"runtime_source={data.get('runtime_source_digest', '')}"
		),
		(
			f"evidence: authoritative={data['authoritative']} "
			f"merge_evidence={data['merge_evidence']} "
			f"workspace={data.get('workspace_fingerprint', '')}"
		),
	]
	policy = data.get("observation_policy", {})
	lines.append(
		"policy: "
		f"skips={policy.get('skip_count', 0)} "
		f"cache_reads={policy.get('cache_read_count', 0)} "
		f"cache_writes={policy.get('cache_write_count', 0)} "
		f"reuse={policy.get('reuse_count', 0)}"
	)
	isolation_probe = data.get("isolation_probe", {})
	lines.append(
		f"isolation_probe: ok={isolation_probe.get('ok', False)} "
		f"probes={isolation_probe.get('probe_count', 0)} "
		f"fields={','.join(isolation_probe.get('fields', []))}"
	)
	for shard in data.get("shards", []):
		request = shard.get("request", {}) if isinstance(shard, dict) else {}
		name = request.get("shard_name", shard.get("name", ""))
		lines.append(
			f"- {name}: ok={shard.get('ok', False)} "
			f"scripts={shard.get('selection_count', 0)} "
			f"import_runs={shard.get('import_run_count', 0)} "
			f"gut_runs={shard.get('gut_run_count', 0)} "
			f"duration={float(shard.get('duration_seconds', 0.0)):.3f}s"
		)
	if isinstance(data.get("control"), dict):
		control = data["control"]
		lines.append(
			f"control: ok={control.get('ok', False)} "
			f"scripts={control.get('selection_count', 0)} "
			f"duration={float(control.get('duration_seconds', 0.0)):.3f}s"
		)
	if isinstance(data.get("equivalence"), dict):
		lines.append(
			f"equivalence: equivalent={data['equivalence'].get('equivalent', False)}"
		)
	for issue in data["issues"]:
		lines.append(f"- {issue['kind']}: {issue.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_maintenance_self_test_text(data: dict[str, Any]) -> str:
	"""显示自测总数和失败的具名用例。"""
	lines = [
		(
			f"maintenance_self_test: ok={data['ok']} "
			f"tests={data['test_count']} "
			f"failures={data['failure_count']}"
		),
	]
	for failure in data["failures"]:
		lines.append(f"- {failure['name']}: {failure.get('message', '')}".rstrip())
	return "\n".join(lines)


def render_maintenance_log_hygiene_text(data: dict[str, Any]) -> str:
	"""显示日志清理的候选、保留、实际删除数量及字节数，区分预演与执行。"""
	lines = [
		(
			f"maintenance_log_hygiene: ok={data['ok']} dry_run={data['dry_run']} "
			f"all={data['remove_all']}"
		),
		(
			f"files: before={data['before_file_count']} candidates={data['candidate_file_count']} "
			f"removed={data['removed_file_count']} retained={data['retained_file_count']}"
		),
		(
			f"bytes: before={data['before_bytes']} candidates={data['candidate_bytes']} "
			f"removed={data['removed_bytes']} retained={data['retained_bytes']}"
		),
	]
	if data["reason_counts"]:
		lines.append(
			"reasons: "
			+ ", ".join(
				f"{reason}={count}" for reason, count in sorted(data["reason_counts"].items())
			)
		)
	for session in data.get("skipped_sessions", []):
		lines.append(f"- reserved or unconfirmed session: {session}")
	for error in data["errors"]:
		lines.append(f"- error: {error}")
	return "\n".join(lines)


def render_godot_exit_leak_report_text(data: dict[str, Any]) -> str:
	"""汇总退出日志中的实例、RID、资源路径与缺失日志。"""
	lines = [
		f"godot_exit_leak_report: ok={data['ok']} has_leaks={data['has_leaks']} logs={len(data['logs'])}",
		(
			"summary: "
			f"objectdb={data['objectdb_warning_count']} "
			f"resource_summaries={data['resource_summary_count']} "
			f"resource_total={data['resource_summary_total']} "
			f"resource_paths={data['resource_still_in_use_count']} "
			f"rid_total={data['rid_allocation_total']} "
			f"leaked_instances={data['leaked_instance_total']}"
		),
	]
	if data["missing_logs"]:
		lines.append("missing logs:")
		lines.extend(f"- {path}" for path in data["missing_logs"])
	lines.extend(f"- scan error: {error}" for error in data.get("scan_errors", []))
	if data["rid_allocations"]:
		lines.append("rid allocations:")
		lines.extend(f"- {item['key']}: {item['count']}" for item in data["rid_allocations"][:12])
	if data["leaked_instance_types"]:
		lines.append("leaked instance types:")
		lines.extend(f"- {item['key']}: {item['count']}" for item in data["leaked_instance_types"][:12])
	if data["resource_type_counts"]:
		lines.append("resource types:")
		lines.extend(f"- {item['key']}: {item['count']}" for item in data["resource_type_counts"][:12])
	if data["resource_path_prefix_counts"]:
		lines.append("resource path prefixes:")
		lines.extend(f"- {item['key']}: {item['count']}" for item in data["resource_path_prefix_counts"][:12])
	if data["warning_lines"]:
		lines.append("warning lines:")
		lines.extend(f"- {line}" for line in data["warning_lines"][:12])
	return "\n".join(lines)


def print_check_progress(event: str, name: str, duration_seconds: float | None) -> None:
	"""通过进度输出通道公布检查名、事件和可用的耗时信息。"""
	if event == "started":
		print(f"[gf-maintenance] starting {name}", file=sys.stderr, flush=True)
		return
	duration_text = f" in {duration_seconds:.2f}s" if duration_seconds is not None else ""
	print(f"[gf-maintenance] finished {name}{duration_text}", file=sys.stderr, flush=True)


def print_check_output(name: str, stream: str, text: str) -> None:
	"""把检查产生的输出连同检查名及流名发给进度消费者。"""
	if stream == "heartbeat":
		print(f"[gf-maintenance] {name}: {text}", file=sys.stderr, flush=True)
		return
	for line in text.rstrip("\r\n").splitlines():
		print(f"[gf-maintenance][{name}][{stream}] {line}", file=sys.stderr, flush=True)


def render_checks_text(data: dict[str, Any]) -> str:
	"""呈现整个套件的逐项状态、退出码和问题，保留汇总判定。"""
	lines = [
		f"suite: {data['suite']} ok={data['ok']} duration={data.get('duration_seconds', 0.0):.2f}s"
	]
	for error in data.get("errors", []):
		lines.append(f"error: {error}")
	retry = data.get("retry")
	if isinstance(retry, dict):
		lines.append(
			"focused retry: historical PASS results are informational; "
			"this result is not a new Full run or merge evidence."
		)
		lines.append(f"source report: {retry.get('source_report', '')}")
	shadow_summary = render_validation_shadow_summary(data)
	if shadow_summary:
		lines.append(shadow_summary)
	affected_summary = render_affected_analysis_summary(data)
	if affected_summary:
		lines.append(affected_summary)
	for result in data["results"]:
		lines.append(
			f"- {result['name']}: exit={result['exit_code']} "
			f"timeout={result.get('timed_out', False)} "
			f"duration={result.get('duration_seconds', 0.0):.2f}s "
			f"execution={result.get('execution', 'subprocess')}"
		)
		stdout = result.get("stdout", "").strip()
		stderr = result.get("stderr", "").strip()
		if stdout and (not result.get("streamed_output") or result.get("exit_code", 1) != 0):
			lines.append(indent_text(trim_text(stdout, 1200), "  stdout: "))
		if stderr and (not result.get("streamed_output") or result.get("exit_code", 1) != 0):
			lines.append(indent_text(trim_text(stderr, 1200), "  stderr: "))
		for stream_name in ("stdout", "stderr"):
			truncation_notice = render_command_output_truncation_notice(result, stream_name)
			if truncation_notice:
				lines.append(f"  {truncation_notice}")
		release = result.get("release_status")
		if release and release["issues"]:
			lines.extend(f"  issue: {issue}" for issue in release["issues"])
	return "\n".join(lines)


def render_failed_checks_text(data: dict[str, Any]) -> str:
	"""只展开需要调查的检查结果，以便从整套报告定位失败。"""
	failed_results = failed_check_results(data)
	lines = [
		(
			f"suite: {data['suite']} ok={data['ok']} "
			f"checks={len(data['results'])} failed={len(failed_results)} "
			f"duration={data.get('duration_seconds', 0.0):.2f}s"
		)
	]
	shadow_summary = render_validation_shadow_summary(data)
	if shadow_summary:
		lines.append(shadow_summary)
	affected_summary = render_affected_analysis_summary(data)
	if affected_summary:
		lines.append(affected_summary)
	if not failed_results:
		lines.append("all checks passed")
		return "\n".join(lines)
	lines.append("failed checks:")
	for result in failed_results:
		lines.append(
			f"- {result['name']}: exit={result.get('exit_code')} "
			f"timeout={result.get('timed_out', False)} "
			f"duration={result.get('duration_seconds', 0.0):.2f}s "
			f"execution={result.get('execution', 'subprocess')}"
		)
		command = result.get("command")
		if command:
			lines.append(f"  command: {' '.join(str(part) for part in command)}")
		for note in result.get("notes", []) or []:
			lines.append(f"  note: {note}")
		release = result.get("release_status")
		if release and release.get("issues"):
			lines.extend(f"  issue: {issue}" for issue in release["issues"])
		stdout = result.get("stdout", "").strip()
		stderr = result.get("stderr", "").strip()
		if stdout:
			lines.append(indent_text(trim_text(stdout, 4000), "  stdout_tail: "))
		if stderr:
			lines.append(indent_text(trim_text(stderr, 4000), "  stderr_tail: "))
		for stream_name in ("stdout", "stderr"):
			truncation_notice = render_command_output_truncation_notice(result, stream_name)
			if truncation_notice:
				lines.append(f"  {truncation_notice}")
	return "\n".join(lines)


def render_validation_shadow_summary(data: dict[str, Any]) -> str:
	shadow = data.get("validation_shadow")
	if not isinstance(shadow, dict):
		return ""
	inventory = shadow.get("test_inventory")
	inventory_files = inventory.get("file_count", 0) if isinstance(inventory, dict) else 0
	inventory_methods = inventory.get("method_count", 0) if isinstance(inventory, dict) else 0
	return (
		"validation_shadow: "
		f"report_ok={shadow.get('report_ok', False)} "
		f"authoritative={shadow.get('authoritative', False)} "
		f"actions={shadow.get('expected_action_count', 0)} "
		f"executed={shadow.get('executed_action_count', 0)} "
		f"observations={shadow.get('execution_observation_count', 0)} "
		f"reused={shadow.get('reused_count', 0)} "
		f"inventory_files={inventory_files} inventory_methods={inventory_methods} "
		f"collection={shadow.get('collection_duration_seconds', 0.0):.2f}s"
	)


def render_affected_analysis_summary(data: dict[str, Any]) -> str:
	affected = data.get("affected_analysis")
	if not isinstance(affected, dict):
		return ""
	return (
		"affected_analysis: "
		f"report_ok={affected.get('report_ok', False)} "
		f"authoritative={affected.get('authoritative', False)} "
		f"checks={affected.get('check_count', 0)} "
		f"affected={affected.get('affected_count', 0)} "
		f"unaffected={affected.get('unaffected_count', 0)} "
		f"unknown={affected.get('unknown_count', 0)} "
		f"execute={affected.get('execute_count', 0)} "
		f"skipped={affected.get('affected_skip_count', 0)} "
		f"reused={affected.get('reused_count', 0)}"
	)


def failed_check_results(data: dict[str, Any]) -> list[dict[str, Any]]:
	return [
		result
		for result in data["results"]
		if result.get("exit_code", 1) != 0 or result.get("timed_out", False)
	]


def print_github_check_annotations(data: dict[str, Any]) -> None:
	"""把失败检查转为能被 GitHub Actions 识别的工作流注解。"""
	for result in failed_check_results(data):
		name = str(result.get("name", "unknown"))
		title = github_workflow_command_escape_property(f"GF check failed: {name}")
		message = github_workflow_command_escape_data(render_failed_check_annotation(result))
		print(f"::error title={title}::{message}")


def render_failed_check_annotation(result: dict[str, Any]) -> str:
	lines = [
		(
			f"{result.get('name', 'unknown')} failed "
			f"exit={result.get('exit_code')} timeout={result.get('timed_out', False)}"
		)
	]
	command = result.get("command")
	if command:
		lines.append(f"command: {' '.join(str(part) for part in command)}")
	for note in result.get("notes", []) or []:
		lines.append(f"note: {note}")
	release = result.get("release_status")
	if release and release.get("issues"):
		lines.extend(f"issue: {issue}" for issue in release["issues"])
	stdout = result.get("stdout", "").strip()
	stderr = result.get("stderr", "").strip()
	if stdout:
		lines.append("stdout_tail:")
		lines.append(trim_text(stdout, 3000))
	if stderr:
		lines.append("stderr_tail:")
		lines.append(trim_text(stderr, 3000))
	for stream_name in ("stdout", "stderr"):
		truncation_notice = render_command_output_truncation_notice(result, stream_name)
		if truncation_notice:
			lines.append(truncation_notice)
	return "\n".join(lines)


def render_command_output_truncation_notice(
	result: dict[str, Any],
	stream_name: str,
) -> str:
	if result.get(f"{stream_name}_truncated") is not True:
		return ""
	stream_tail = result.get(stream_name, "")
	retained_char_count = len(stream_tail) if isinstance(stream_tail, str) else 0
	return (
		f"{stream_name}_truncated: true "
		f"original_chars={result.get(f'{stream_name}_char_count', '?')} "
		f"original_utf8_bytes={result.get(f'{stream_name}_utf8_byte_count', '?')} "
		f"machine_tail_chars={retained_char_count} "
		f"sha256={result.get(f'{stream_name}_sha256', '?')}"
	)


def github_workflow_command_escape_data(value: str) -> str:
	return value.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def github_workflow_command_escape_property(value: str) -> str:
	return github_workflow_command_escape_data(value).replace(":", "%3A").replace(",", "%2C")


def render_release_status_text(data: dict[str, Any]) -> str:
	"""将框架版本、标签身份及扩展版本不一致项整理为发布状态摘要。"""
	lines = [f"version: {data['version']} ok={data['ok']}"]
	lines.append(f"plugin: {data['plugin_version']}")
	lines.append(
		"worktree: "
		f"dirty={data.get('worktree_dirty', False)} "
		f"changed={data.get('dirty_file_count', 0)} "
		f"allow_dirty={data.get('allow_dirty', False)}"
	)
	lines.append(
		"compatibility: "
		f"allow_breaking_api={data.get('allow_breaking_api', False)}"
	)
	lines.append(
		"since: "
		f"unresolved={data.get('unresolved_since_count', 0)} "
		f"future={data.get('future_since_count', 0)}"
	)
	api_diff = data.get("api_baseline_diff", {})
	api_diff_summary = api_diff.get("summary", {})
	if api_diff_summary:
		lines.append(
			"api_baseline: "
			f"base={api_diff.get('base_tag', '')} "
			f"breaking={api_diff_summary.get('breaking_change_count', 0)} "
			f"compatible={api_diff_summary.get('compatible_change_count', 0)} "
			f"added_classes={api_diff_summary.get('added_classes', 0)} "
			f"signature_changes={api_diff_summary.get('signature_changes', 0)} "
			f"breaking_signatures={api_diff_summary.get('breaking_signature_changes', 0)} "
			f"compatible_signatures={api_diff_summary.get('compatible_signature_changes', 0)} "
			f"schema_changes={api_diff_summary.get('schema_changes', 0)} "
			f"breaking_schemas={api_diff_summary.get('breaking_schema_changes', 0)} "
			f"compatible_schemas={api_diff_summary.get('compatible_schema_changes', 0)} "
			f"removed_members={api_diff_summary.get('removed_members', 0)} "
			f"breaking_allowed={api_diff_summary.get('breaking_allowed', False)} "
			f"compatible_allowed={api_diff_summary.get('compatible_allowed', False)}"
		)
	asset_library = data.get("asset_library", {})
	lines.append(
		"asset_library: "
		f"version={asset_library.get('Asset Version', '')} "
		f"download={asset_library.get('Download Commit/URL', '')} "
		f"preview_todos={len(data.get('asset_library_preview_todos', []))}"
	)
	asset_store = data.get("asset_store", {})
	asset_store_fields = asset_store.get("fields", {})
	lines.append(
		"asset_store: "
		f"version={asset_store_fields.get('Current release version', '')} "
		f"tag={asset_store_fields.get('Release tag', '')} "
		f"tags={len(asset_store.get('tags', []))}"
	)
	lines.append(f"extensions: {data['extension_count']} mismatches={len(data['extension_mismatches'])}")
	package_archive = data.get("package_archive", {})
	lines.append(
		"archive: "
		f"skipped={package_archive.get('skipped', False)} "
		f"missing_rules={len(package_archive.get('missing_export_ignore_rules', []))} "
		f"blocked_dirs={len(package_archive.get('blocked_package_dirs', []))} "
		f"asset_store_package_issues={len(package_archive.get('asset_store_package', {}).get('issues', []))}"
	)
	lines.append(f"tag: exists={data['tag_exists']} points_at_head={data['tag_points_at_head']}")
	if data["issues"]:
		lines.append("issues:")
		lines.extend(f"- {issue}" for issue in data["issues"])
	return "\n".join(lines)


def render_api_baseline_diff_text(data: dict[str, Any]) -> str:
	"""按变更种类展示公开 API 与基线的差异和对应问题。"""
	summary = data.get("summary", {})
	lines = [
		(
			f"api_baseline_diff: ok={data['ok']} "
			f"base={data.get('base_tag', '')} "
			f"version={data.get('version', '')} "
			f"enforce={data.get('enforce_version', False)}"
		),
		(
			"summary: "
			f"added_classes={summary.get('added_classes', 0)} "
			f"removed_classes={summary.get('removed_classes', 0)} "
			f"added_members={summary.get('added_members', 0)} "
			f"removed_members={summary.get('removed_members', 0)} "
			f"signature_changes={summary.get('signature_changes', 0)} "
			f"breaking_signatures={summary.get('breaking_signature_changes', 0)} "
			f"compatible_signatures={summary.get('compatible_signature_changes', 0)} "
			f"schema_changes={summary.get('schema_changes', 0)} "
			f"breaking_schemas={summary.get('breaking_schema_changes', 0)} "
			f"compatible_schemas={summary.get('compatible_schema_changes', 0)} "
			f"extends_changes={summary.get('extends_changes', 0)} "
			f"breaking={summary.get('breaking_change_count', 0)} "
			f"compatible={summary.get('compatible_change_count', 0)} "
			f"breaking_allowed={summary.get('breaking_allowed', False)} "
			f"compatible_allowed={summary.get('compatible_allowed', False)}"
		),
	]
	for issue in data.get("issues", []):
		lines.append(f"- issue: {issue}")
	diff = data.get("diff", {})
	for group in (
		"added_classes",
		"removed_classes",
		"removed_members",
		"breaking_signature_changes",
		"compatible_signature_changes",
		"breaking_schema_changes",
		"compatible_schema_changes",
		"extends_changes",
	):
		items = diff.get(group, [])
		if not items:
			continue
		lines.append(f"{group}:")
		for item in items[:20]:
			lines.append(f"- {format_api_diff_item(group, item)}")
		if len(items) > 20:
			lines.append(f"- ... {len(items) - 20} more")
	return "\n".join(lines)


def format_api_diff_item(group: str, item: dict[str, Any]) -> str:
	if group in {"added_classes", "removed_classes"}:
		return f"{item.get('name', '')} | {item.get('module', '')} | {item.get('source_path', '')}"
	if group in {"signature_changes", "breaking_signature_changes", "compatible_signature_changes"}:
		compatibility = item.get("compatibility", "")
		suffix = f" [{compatibility}]" if compatibility else ""
		return (
			f"{item.get('class', '')}.{item.get('name', '')}: "
			f"{item.get('old_signature', '')} -> {item.get('new_signature', '')}"
			f"{suffix}"
		)
	if group in {"schema_changes", "breaking_schema_changes", "compatible_schema_changes"}:
		compatibility = item.get("compatibility", "")
		suffix = f" [{compatibility}]" if compatibility else ""
		return (
			f"{item.get('class', '')}.{item.get('name', '')}: "
			f"{item.get('old_schema', [])} -> {item.get('new_schema', [])}"
			f"{suffix}"
		)
	if group == "extends_changes":
		return (
			f"{item.get('class', '')}: "
			f"{item.get('old_extends', '')} -> {item.get('new_extends', '')}"
		)
	return f"{item.get('class', '')}.{item.get('name', '')} | {item.get('signature', '')}"


def render_api_index_text(data: dict[str, Any]) -> str:
	"""列出查询范围内的模块、类型和方法数量，保留可见性统计。"""
	lines = [
		f"source: {data['source_root']}",
		f"scope: {data['scope']}",
		f"files: {data['file_count']}",
		f"classes: {data['class_count']}",
		f"public methods: {data['public_method_count']}",
		f"selected methods: {data['method_count']}",
		"declared method visibilities: " + ", ".join(
			f"{visibility}={count}" for visibility, count in data["method_counts_by_visibility"].items()
		),
		"modules:",
	]
	for module, stats in sorted(data["modules"].items()):
		lines.append(f"- {module}: classes={stats['classes']} methods={stats['methods']}")
	return "\n".join(lines)


def trim_text(text: str, max_chars: int) -> str:
	"""在正数上限内返回文本末尾。未超长时原样返回，以便保留命令结束时的诊断。"""
	if len(text) <= max_chars:
		return text
	return text[-max_chars:]


def indent_text(text: str, prefix: str) -> str:
	lines = text.splitlines()
	if not lines:
		return prefix
	return prefix + ("\n" + " " * len(prefix)).join(lines)
