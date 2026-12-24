"""在隔离的 Godot 编辑器实例中实际打开配置工作台，验证插件生命周期。"""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import stat
import sys
import tempfile
import uuid

ROOT = next(parent for parent in Path(__file__).resolve().parents if (parent / "tools/gf_maintenance.py").is_file())
sys.path.insert(0, str(ROOT / "tools"))
import gf_maintenance as maintenance
import gf_path_security as path_security
import gf_process_supervisor as supervisor

FIXTURES = Path("tests/gf_core/tools/config_pipeline/fixtures")
SUCCESS = "GF_CONFIG_WORKBENCH_EDITOR_SMOKE_OK"
FAILURE = "GF_CONFIG_WORKBENCH_EDITOR_SMOKE_FAILED"
MAX_FILE_BYTES = 32 * 1024 * 1024


def inventory(source: Path) -> dict[str, str]:
	"""记录源码树中文件的摘要，拒绝符号链接、过深目录及超出预算的输入。"""
	result: dict[str, str] = {}
	pending = [(source, 0)]
	total_bytes = 0
	entry_count = 0
	while pending:
		base, depth = pending.pop()
		if depth > 32 or path_security.path_has_reparse_component(base):
			raise RuntimeError("Smoke source directory violates its depth/link boundary.")
		with os.scandir(base) as entries:
			for entry in entries:
				entry_count += 1
				if entry_count > 20000:
					raise RuntimeError("Smoke source inventory exceeds its entry budget.")
				path = Path(entry.path)
				identity = path.lstat()
				if stat.S_ISLNK(identity.st_mode) or getattr(identity, "st_file_attributes", 0) & getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0):
					raise RuntimeError("Linked sources are outside the smoke boundary.")
				if stat.S_ISDIR(identity.st_mode):
					pending.append((path, depth + 1))
				elif stat.S_ISREG(identity.st_mode):
					relative = path.relative_to(source).as_posix()
					payload = path_security.read_pinned_regular_file(source, relative, max_bytes=min(MAX_FILE_BYTES, 256 * 1024 * 1024 - total_bytes))
					total_bytes += len(payload)
					result[relative] = hashlib.sha256(payload).hexdigest()
				else:
					raise RuntimeError("Special files are outside the smoke boundary.")
	return result


def copy_inventory(source: Path, destination: Path, expected: dict[str, str]) -> None:
	"""将已记录的文件复制到隔离工程，并重新核对内容是否与原清单相同。"""
	for relative, digest in expected.items():
		payload = path_security.read_pinned_regular_file(source, relative, max_bytes=MAX_FILE_BYTES)
		if hashlib.sha256(payload).hexdigest() != digest:
			raise RuntimeError("Source changed during smoke capture.")
		target = destination / relative
		target.parent.mkdir(parents=True, exist_ok=True)
		target.write_bytes(payload)
	if inventory(destination) != expected or inventory(source) != expected:
		raise RuntimeError("Smoke capture did not preserve its pinned inventory.")


def run_phase(name: str, command: list[str], project: Path, environment: dict[str, str], logs: Path) -> dict[str, object]:
	"""在独立编辑器进程中执行单个阶段，记录退出状态、日志诊断和是否具备回收工程的条件。"""
	result = supervisor.run_supervised_process(command, cwd=project, environment=environment, timeout_seconds=180, max_stdout_characters=1024 * 1024, max_stderr_characters=1024 * 1024)
	(logs / f"{name}.stdout.log").write_text(result.stdout, encoding="utf-8")
	(logs / f"{name}.stderr.log").write_text(result.stderr, encoding="utf-8")
	if result.process_boundary_quiescent is not True:
		raise maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError("Smoke process boundary is not quiescent.")
	log = path_security.read_pinned_regular_file(logs, f"{name}.godot.log", max_bytes=4 * 1024 * 1024).decode("utf-8")
	combined = "\n".join((result.stdout, result.stderr, log))
	issues = []
	if result.return_code != 0 or result.cancelled or result.timed_out or result.stdout_truncated or result.stderr_truncated or not log:
		issues.append("Godot did not provide a complete successful process/log result.")
	if maintenance.has_godot_script_error(combined, "") or maintenance.has_gdscript_reload_warning(combined, "") or any(marker in combined for marker in ("ERROR:", "WARNING:", FAILURE)):
		issues.append("Godot reported an error, warning or failed assertion.")
	if name == "editor" and (result.stdout.count(SUCCESS) != 1 or log.count(SUCCESS) != 1):
		issues.append("Native smoke success evidence is missing or duplicated.")
	if name == "commit_drift" and (result.stdout.count("GF_CONFIG_COMMIT_DRIFT_OK") != 1 or log.count("GF_CONFIG_COMMIT_DRIFT_OK") != 1):
		issues.append("The private export did not prove that helper drift was rejected.")
	if name == "import" and SUCCESS in combined:
		issues.append("Smoke executed before explicit plugin activation.")
	return {"ok": not issues, "name": name, "return_code": result.return_code, "issues": issues, "notes": list(result.notes)}


def main() -> int:
	"""在私有编辑器工程中分阶段验证配置工作台，并按各阶段结果返回退出状态。"""
	logs = maintenance.session_log_directory(ROOT / "ai_analysis/godot_logs", os.environ) / ("config-workbench-smoke-" + uuid.uuid4().hex)
	logs.mkdir(parents=True, exist_ok=False)
	report: dict[str, object] = {"ok": False, "log_directory": str(logs), "phases": []}
	try:
		framework = inventory(ROOT / "addons/gf")
		fixtures = inventory(ROOT / FIXTURES)
		(logs / "source-hashes.json").write_text(json.dumps({"framework": framework, "fixtures": fixtures}, sort_keys=True), encoding="utf-8")
		with maintenance.strict_process_boundary_temporary_directory(prefix="gfcw-") as temporary:
			base = Path(temporary)
			project = base / "project"
			copy_inventory(ROOT / "addons/gf", project / "addons/gf", framework)
			copy_inventory(ROOT / FIXTURES, project / FIXTURES, fixtures)
			plugin = project / "addons/config_smoke"
			plugin.mkdir(parents=True)
			for source_name, target_name in [("gf_config_workbench_editor_smoke.gd", "gf_config_workbench_editor_smoke.gd"), ("gf_config_workbench_editor_smoke_plugin.cfg", "plugin.cfg")]:
				(plugin / target_name).write_bytes(path_security.read_pinned_regular_file(project / FIXTURES, source_name, max_bytes=MAX_FILE_BYTES))
			environment = maintenance.make_core_plugin_bootstrap_smoke_environment(base, "resource_preview_translation", base_environment=maintenance.capture_maintenance_process_environment())
			executable = maintenance.resolve_godot_executable(environment=environment, cwd=ROOT)
			common = [str(executable), "--headless", "--editor", "--audio-driver", "Dummy", "--path", str(project)]
			# Windows 的临时目录与作业哈希会叠加路径长度。配置仍写到本次测试独占的用户目录。
			project_text = (
				'config_version=5\n'
				'\n'
				'[application]\n'
				'config/name="GF Config Workbench Smoke"\n'
				'config/use_custom_user_dir=true\n'
				'config/custom_user_dir_name="cfg"\n'
				'\n'
				'[autoload]\n'
				'GFExportSmokeRuntime="*res://tests/gf_core/tools/config_pipeline/fixtures/project_export_autoload_probe.gd"\n'
				'\n'
				'[editor_plugins]\n'
				'enabled=PackedStringArray(%s)\n'
			)
			(project / "project.godot").write_text(project_text % "", encoding="utf-8")
			phases: list[dict[str, object]] = []
			report["phases"] = phases
			phase = run_phase("import", [*common, "--import", "--quit", "--log-file", str(logs / "import.godot.log")], project, environment, logs)
			phases.append(phase)
			if phase["ok"]:
				(project / "project.godot").write_text(project_text % '"res://addons/config_smoke/plugin.cfg"', encoding="utf-8")
				phases.append(run_phase("editor", [*common, "--log-file", str(logs / "editor.godot.log")], project, environment, logs))
				if phases[-1]["ok"]:
					for label, filename in (("parse_client", "access.gd"), ("parse_server", "server_access.gd")):
						command = [str(executable), "--headless", "--path", str(project), "--log-file", str(logs / f"{label}.godot.log"), "--check-only", "-s", f"res://generated/workbench-discovery/{filename}"]
						phases.append(run_phase(label, command, project, environment, logs))
				if all(phase["ok"] for phase in phases):
					(project / "project.godot").write_text(project_text % "", encoding="utf-8")
					phases.append(run_phase("rescan", [*common, "--import", "--quit", "--log-file", str(logs / "rescan.godot.log")], project, environment, logs))
					if phases[-1]["ok"]:
						command = [str(executable), "--headless", "--path", str(project), "--log-file", str(logs / "load_uid.godot.log"), "-s", "res://" + (FIXTURES / "verify_exported_resource_uid.gd").as_posix()]
						phases.append(run_phase("load_uid", command, project, environment, logs))
				if all(phase["ok"] for phase in phases):
					# 仅在最后一轮进程中改动私有副本，原始源码清单仍须通过复核。
					environment["GF_CONFIG_SMOKE_PROJECT"] = str(project)
					command = [str(executable), "--headless", "--path", str(project), "--log-file", str(logs / "commit_drift.godot.log"), "-s", "res://" + (FIXTURES / "verify_commit_dependency_drift.gd").as_posix()]
					phases.append(run_phase("commit_drift", command, project, environment, logs))
				report["source_unchanged"] = inventory(ROOT / "addons/gf") == framework and inventory(ROOT / FIXTURES) == fixtures
				report["ok"] = report["source_unchanged"] and all(phase["ok"] for phase in phases)
	except Exception as error:
		report["error"] = f"{type(error).__name__}: {error}"
	(logs / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
	print(json.dumps(report, ensure_ascii=False, indent=2))
	return 0 if report["ok"] else 1


if __name__ == "__main__":
	raise SystemExit(main())
