"""Run scene placement through an isolated, supervised native editor lifecycle."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import stat
import struct
import sys
import uuid

ROOT = next(
	parent for parent in Path(__file__).resolve().parents
	if (parent / "tools/gf_maintenance.py").is_file() and (parent / "addons/gf").is_dir()
)
sys.path.insert(0, str(ROOT / "tools"))
import gf_maintenance as maintenance
import gf_path_security as path_security
import gf_process_supervisor as supervisor

FIXTURES = Path("tests/gf_core/tools/scene_placement/fixtures")
SUCCESS = "GF_SCENE_PLACEMENT_EDITOR_SMOKE_OK"
FAILURE = "GF_SCENE_PLACEMENT_EDITOR_SMOKE_FAILED"
XVFB_SWAP_WARNING = "WARNING: Could not set V-Sync mode, as changing V-Sync mode is not supported by the graphics driver."
LOG_LIMIT = 4 * 1024 * 1024
MAX_ENTRIES = 20000
MAX_FILES = 16000
MAX_DEPTH = 32
MAX_FILE_BYTES = 32 * 1024 * 1024
MAX_TOTAL_BYTES = 256 * 1024 * 1024


def require_regular(path: Path) -> None:
	identity = path.lstat()
	if stat.S_ISLNK(identity.st_mode) or (
		getattr(identity, "st_file_attributes", 0)
		& getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0)
	):
		raise RuntimeError(f"A linked source is outside the smoke boundary: {path}")
	if not (stat.S_ISDIR(identity.st_mode) or stat.S_ISREG(identity.st_mode)):
		raise RuntimeError(f"A special file is outside the smoke boundary: {path}")


def inventory(source: Path) -> dict[str, str]:
	"""记录待复制场景工具文件的身份，遇到链接或不受支持的目录项时拒绝采集。"""
	require_regular(source)
	result: dict[str, str] = {}
	pending = [(source, 0)]
	entry_count = 0
	total_bytes = 0
	while pending:
		base, depth = pending.pop()
		if path_security.path_has_reparse_component(base):
			raise RuntimeError(f"A linked directory is outside the smoke boundary: {base}")
		with os.scandir(base) as entries:
			for entry in entries:
				entry_count += 1
				if entry_count > MAX_ENTRIES:
					raise RuntimeError("Smoke source inventory exceeded its entry budget.")
				path = Path(entry.path)
				require_regular(path)
				if entry.is_dir(follow_symlinks=False):
					if depth + 1 > MAX_DEPTH:
						raise RuntimeError("Smoke source inventory exceeded its depth budget.")
					pending.append((path, depth + 1))
					continue
				if len(result) >= MAX_FILES:
					raise RuntimeError("Smoke source inventory exceeded its file budget.")
				name = path.relative_to(source).as_posix()
				payload = path_security.read_pinned_regular_file(
					source, name, max_bytes=min(MAX_FILE_BYTES, MAX_TOTAL_BYTES - total_bytes),
				)
				total_bytes += len(payload)
				result[name] = hashlib.sha256(payload).hexdigest()
	return result


def copy_inventory(source: Path, destination: Path, expected: dict[str, str]) -> None:
	"""复制预先登记的文件并复核内容，防止边复制边修改导致输入与清单不符。"""
	destination.mkdir(parents=True, exist_ok=True)
	for name, digest in expected.items():
		content = path_security.read_pinned_regular_file(source, name, max_bytes=MAX_FILE_BYTES)
		if hashlib.sha256(content).hexdigest() != digest:
			raise RuntimeError(f"Source changed before smoke capture: {source / name}")
		target = destination / name
		target.parent.mkdir(parents=True, exist_ok=True)
		target.write_bytes(content)
	if inventory(source) != expected or inventory(destination) != expected:
		raise RuntimeError("Source or captured inventory changed during smoke setup.")


def insert_nil_script(project: Path, filename: str, *, first: bool) -> None:
	"""在原生保存的单对象测试资源中重复根 script 属性，保留原始脚本引用和文件 UID。"""
	data = path_security.read_pinned_regular_file(project, filename, max_bytes=64 * 1024)
	root_type = struct.pack("<I", 9) + b"Resource\0"
	if not data.startswith(b"RSRC\0\0\0\0") or not data.endswith(b"RSRC"):
		raise ValueError(f"Expected an uncompressed little-endian resource in {filename}")
	count_offset = data.rindex(root_type) + len(root_type)
	count, script_name, variant_type, reference_type = struct.unpack_from("<4I", data, count_offset)
	if count == 0 or (variant_type, reference_type) != (24, 3):
		raise ValueError(f"Expected the external script as the first root property of {filename}")
	properties = data[count_offset + 4:-4]
	nil_script = struct.pack("<II", script_name, 1)
	properties = nil_script + properties if first else properties + nil_script
	(project / filename).write_bytes(data[:count_offset] + struct.pack("<I", count + 1) + properties + data[-4:])


def write_project(project: Path, enabled: bool, *, review_capture: bool = False) -> None:
	"""在临时工程内写入可切换插件启用状态的项目配置。"""
	plugins = (
		'"res://addons/gf/tools/scene_placement/plugin.cfg", '
		'"res://addons/scene_placement_smoke/plugin.cfg"'
	) if enabled else ""
	if review_capture:
		plugins = '"res://addons/ui_review_capture_smoke/plugin.cfg"'
	(project / "project.godot").write_text(
		'config_version=5\n\n[application]\nconfig/name="GF Scene Placement Smoke"\n\n'
		'[rendering]\nrenderer/rendering_method="gl_compatibility"\n\n'
		f"[editor_plugins]\nenabled=PackedStringArray({plugins})\n",
		encoding="utf-8", newline="\n",
	)


def run_phase(name: str, command: list[str], project: Path, environment: dict[str, str], logs: Path) -> dict[str, object]:
	"""在隔离项目中执行编辑器阶段并收集退出状态和日志问题。"""
	result = supervisor.run_supervised_process(
		command, cwd=project, timeout_seconds=180, environment=environment,
		max_stdout_characters=1024 * 1024, max_stderr_characters=1024 * 1024,
	)
	(logs / f"{name}.stdout.log").write_text(result.stdout, encoding="utf-8")
	(logs / f"{name}.stderr.log").write_text(result.stderr, encoding="utf-8")
	if result.process_boundary_quiescent is not True:
		raise maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError("The smoke process boundary was not proven quiet.")
	issues: list[str] = []
	if result.return_code != 0 or result.cancelled or result.timed_out:
		issues.append(f"Godot did not complete normally: code={result.return_code}.")
	if result.stdout_truncated or result.stderr_truncated:
		issues.append("Godot output was truncated.")
	log_text = ""
	try:
		content = path_security.read_pinned_regular_file(logs, f"{name}.godot.log", max_bytes=LOG_LIMIT)
		if not content:
			raise RuntimeError("Required Godot log is empty.")
		log_text = content.decode("utf-8", errors="strict")
	except (OSError, RuntimeError, UnicodeError) as error:
		issues.append(str(error))
	combined = "\n".join((result.stdout, result.stderr, log_text))
	if maintenance.has_godot_script_error(combined, "") or maintenance.has_gdscript_reload_warning(combined, ""):
		issues.append("Godot reported a script error or reload warning.")
	fixture_report: dict[str, object] = {}
	messages = [line.strip() for line in combined.splitlines() if "ERROR:" in line or "WARNING:" in line]
	# A single frame still renders on Xvfb without GLX swap control. Keep the driver's notice
	# in the report only when the child emitted the exact warning and its native source location.
	if name == "review_capture" and sys.platform.startswith("linux") and XVFB_SWAP_WARNING not in log_text:
		child_lines = (result.stdout + "\n" + result.stderr).splitlines()
		if messages.count(XVFB_SWAP_WARNING) == 1 and any(
			line.strip() == XVFB_SWAP_WARNING
			and following.strip().startswith("at: set_use_vsync (platform/linuxbsd/x11/gl_manager_x11.cpp:")
			for line, following in zip(child_lines, child_lines[1:])
		):
			messages.remove(XVFB_SWAP_WARNING)
			fixture_report["graphics_driver_notice"] = XVFB_SWAP_WARNING
	if messages or FAILURE in combined:
		issues.append("Godot reported an error, lifecycle warning, or failed assertion.")
		issues.extend(message[:1000] for message in list(dict.fromkeys(messages))[:4])
	# CI 可能只保留这个报告。保留首个失败断言即可定位问题，无需复制完整日志。
	failed_assertion = next((line for line in combined.splitlines() if line.startswith(FAILURE + " ")), "")
	if failed_assertion:
		issues.append(failed_assertion[:2000])
	if name == "review_capture":
		marker = "GF_UI_REVIEW_CAPTURE_OK"
		if result.stdout.count(marker) != 1 or log_text.count(marker) != 1:
			issues.append("The editor did not confirm the captured PNG and worker metadata.")
		for line in combined.splitlines():
			if line.startswith("GF_UI_REVIEW_CAPTURE_FAILED "):
				issues.append(line[:2000])
				break
	if name == "editor":
		if result.stdout.count(SUCCESS) != 1 or log_text.count(SUCCESS) != 1:
			issues.append("Expected exactly one smoke success marker in stdout and the required log.")
	elif SUCCESS in combined:
		issues.append("Smoke ran before explicit plugin activation.")
	if name == "editor" and not issues:
		try:
			stdout_marker = next(line for line in result.stdout.splitlines() if line.startswith(SUCCESS + " "))
			log_marker = next(line for line in log_text.splitlines() if line.startswith(SUCCESS + " "))
			if stdout_marker != log_marker:
				raise ValueError("Stdout and Godot log fixture evidence disagree.")
			fixture_report = json.loads(stdout_marker[len(SUCCESS) + 1:])
			if type(fixture_report.get("assertions")) is not int or fixture_report["assertions"] < 1:
				raise ValueError("Fixture success has no positive assertion count.")
			for key in (
				"native_private_directories_verified",
				"asset_browser_project_source_catalog_table_and_receiver",
				"asset_browser_freshness_and_revocation",
				"workspace_task_discovery_lazy",
				"workspace_scene_entries_and_original_gallery",
				"workspace_external_scene_entries_revoke",
				"workspace_resource_action_handoff",
				"workspace_local_input_context_menus_after_rescan",
				"workspace_binary_script_bindings",
				"workspace_saved_audio_bank_inspector",
				"workspace_native_ui",
				"workspace_tween_task_dialog",
				"workspace_onboarding_tasks",
				"workspace_context_and_window_lifecycle",
				"workspace_extension_reference_session",
				"native_undo_redo_anchor_parent_transform_save_reload",
				"native_gui_forwarded",
				"native_pointer_plane_cancel_and_confirm",
				"brush_preview_native_history_and_reload",
				"brush_scene_switch_cancels_drag",
				"continuous_independent_undo_redo_and_cancel",
				"continuous_configuration_and_parent_invalidation",
				"continuous_confirmation_reentry",
				"confirmation_failure_feedback_and_cleanup",
				"actual_editor_world_collision_surface",
				"scene_switch_cancels_stale_pointer",
				"unloaded_plugin_history_replay",
				"independent_plugin_survives_context_clear",
				"independent_plugin_survives_page_replacement",
				"independent_plugin_open_does_not_claim_ownership",
				"independent_plugin_close_then_open_preserves_child",
				"independent_plugin_explicit_close_releases_child",
				"independent_reenabled_plugin_survives_old_owner",
				"launcher_context_clear_releases_child",
				"launcher_exit_releases_child",
				"launcher_same_frame_replacement_preserves_child",
				"launcher_left_enabled_for_editor_exit",
			):
				if fixture_report.get(key) is not True:
					raise ValueError(f"Fixture did not prove required observation: {key}")
			if environment.get("GF_SCENE_PLACEMENT_SMOKE_IMAGE_DIR") and fixture_report.get("asset_browser_native_preview_generation") is not True:
				raise ValueError("Rendered fixture did not prove native thumbnail generation isolation.")
		except (StopIteration, TypeError, ValueError) as error:
			issues.append(f"Invalid structured native fixture evidence: {error}")
	return {
		"phase": name, "ok": not issues, "issues": issues,
		"return_code": result.return_code, "duration_seconds": result.duration_seconds,
		"process_boundary_quiescent": True,
		"fixture_report": fixture_report,
	}


def main() -> int:
	"""收集隔离编辑器中的放置操作与渲染证据，未取得可核验结果时返回失败。"""
	parser = argparse.ArgumentParser(description=__doc__)
	parser.add_argument("--keep-logs", action="store_true")
	parser.add_argument("--rendered", action="store_true")
	args = parser.parse_args()
	process_environment = maintenance.FrozenProcessEnvironment.capture(
		maintenance.capture_maintenance_process_environment(),
	)
	keep_logs = args.keep_logs or maintenance.maintenance_logs_kept_from_environment(process_environment)
	logs = maintenance.session_log_directory(ROOT / "ai_analysis/godot_logs", process_environment.values()) / f"scene-placement-smoke-{uuid.uuid4().hex}"
	logs.mkdir(parents=True, exist_ok=False)
	log_identity = logs.lstat()
	report: dict[str, object] = {"ok": False, "phases": [], "log_directory": str(logs)}
	try:
		gf_hashes = inventory(ROOT / "addons/gf")
		fixture_hashes = inventory(ROOT / FIXTURES)
		source_payload = json.dumps(gf_hashes, sort_keys=True)
		report["gf_source_snapshot_sha256"] = hashlib.sha256(source_payload.encode("utf-8")).hexdigest()
		(logs / "gf-source-hashes.json").write_text(source_payload + "\n", encoding="utf-8")
		with maintenance.strict_process_boundary_temporary_directory(prefix="gfsp-") as temporary:
			base = Path(temporary)
			project = base / "project"
			report["temporary_project"] = str(project)
			copy_inventory(ROOT / "addons/gf", project / "addons/gf", gf_hashes)
			copy_inventory(ROOT / FIXTURES, project / FIXTURES, fixture_hashes)
			external_tool = ROOT / "tests/gf_core/kernel/editor/fixtures/star_map_tool"
			external_hashes = inventory(external_tool)
			copy_inventory(external_tool, project / "third_party/star_map", external_hashes)
			(project / "asset_browser_material_smoke.tres").write_bytes(path_security.read_pinned_regular_file(
				project / FIXTURES, "asset_browser_material.tres", max_bytes=MAX_FILE_BYTES,
			))
			reference_fixture = (
				"unused=1\n" * 1600
				+ 'extension="res://addons/gf/extensions/action_queue/gf_extension.json"\n'
			).encode("utf-8")
			(project / "reference_session_smoke.cfg").write_bytes(reference_fixture)
			report["reference_session_fixture_sha256"] = hashlib.sha256(reference_fixture).hexdigest()
			plugin_root = project / "addons/scene_placement_smoke"
			plugin_root.mkdir(parents=True)
			(plugin_root / "gf_scene_placement_editor_smoke.gd").write_bytes(path_security.read_pinned_regular_file(
				project / FIXTURES, "gf_scene_placement_editor_smoke.gd", max_bytes=MAX_FILE_BYTES,
			))
			(plugin_root / "plugin.cfg").write_bytes(path_security.read_pinned_regular_file(
				project / FIXTURES, "gf_scene_placement_editor_smoke_plugin.cfg", max_bytes=MAX_FILE_BYTES,
			))
			environment = maintenance.make_core_plugin_bootstrap_smoke_environment(
				base, "resource_preview_translation", base_environment=process_environment.values(),
			)
			environment["GF_SCENE_PLACEMENT_SMOKE_PRIVATE_ROOT"] = str(base / "resource_preview_translation/user")
			if args.rendered:
				environment["GF_SCENE_PLACEMENT_SMOKE_IMAGE_DIR"] = str(logs)
			else:
				environment.pop("GF_SCENE_PLACEMENT_SMOKE_IMAGE_DIR", None)
			executable = maintenance.resolve_godot_executable(environment=environment, cwd=ROOT)
			common = [str(executable), "--editor", "--rendering-method", "gl_compatibility", "--audio-driver", "Dummy", "--path", str(project)]
			# Godot registers global script classes on import, before the resource-saving process starts.
			for name, base in (("输入样例基类", "GFInputContext"), ("普通样例基类", "Resource")):
				(project / f"{base}_sample.gd").write_text(f"@tool\nclass_name {name} extends {base}\n", encoding="utf-8")
			write_project(project, enabled=False)
			phases: list[dict[str, object]] = []
			report["phases"] = phases
			import_report = run_phase("import", [*common, "--headless", "--import", "--quit", "--log-file", str(logs / "import.godot.log")], project, environment, logs)
			phases.append(import_report)
			if import_report["ok"]:
				prepare = run_phase("input_samples", [
					str(executable), "--headless", "--path", str(project),
					"--log-file", str(logs / "input_samples.godot.log"),
					"--script", f"res://{FIXTURES.as_posix()}/save_local_input_contexts.gd",
				], project, environment, logs)
				phases.append(prepare)
			if phases[-1]["ok"]:
				insert_nil_script(project, "binary_script_null_first.res", first=True)
				insert_nil_script(project, "binary_script_null_last.res", first=False)
				review_plugin = project / "addons/ui_review_capture_smoke"
				review_plugin.mkdir()
				(review_plugin / "capture.gd").write_bytes(path_security.read_pinned_regular_file(
					project / FIXTURES, "gf_ui_review_capture_smoke.gd", max_bytes=MAX_FILE_BYTES,
				))
				(review_plugin / "plugin.cfg").write_text(
					'[plugin]\nname="UI Review Capture"\ndescription="Capture fixture"\nauthor="GF"\nversion="1"\nscript="capture.gd"\n', encoding="utf8",
				)
				write_project(project, enabled=False, review_capture=True)
				command = [*common, "--headless", "--log-file", str(logs / "review_capture.godot.log")]
				if sys.platform.startswith("linux"):
					xvfb = maintenance.resolve_frozen_executable("xvfb-run", environment=environment, cwd=ROOT, platform_name="posix")
					command = [xvfb, "-a", "-s", "-screen 0 1280x720x24", *command]
				review_environment = dict(environment)
				review_environment["GF_UI_REVIEW_SMOKE_EVIDENCE_DIR"] = str(logs) if keep_logs or args.rendered else ""
				capture = run_phase("review_capture", command, project, review_environment, logs)
				phases.append(capture)
				if capture["ok"] and review_environment["GF_UI_REVIEW_SMOKE_EVIDENCE_DIR"]:
					captured = path_security.read_pinned_regular_file(logs, "ui_review_worker.png", max_bytes=LOG_LIMIT)
					report["review_worker_png"] = {"path": str(logs / "ui_review_worker.png"), "sha256": hashlib.sha256(captured).hexdigest()}
			if phases[-1]["ok"]:
				write_project(project, enabled=True)
				display = "--minimized" if args.rendered else "--headless"
				editor_report = run_phase("editor", [*common, display, "--log-file", str(logs / "editor.godot.log")], project, environment, logs)
				phases.append(editor_report)
				report["source_fixtures_unchanged"] = inventory(ROOT / FIXTURES) == fixture_hashes and inventory(external_tool) == external_hashes
				report["copied_fixtures_unchanged"] = all(
					hashlib.sha256(path_security.read_pinned_regular_file(
						project / FIXTURES, name, max_bytes=MAX_FILE_BYTES,
					)).hexdigest() == expected
					for name, expected in fixture_hashes.items()
				)
				report["gf_sources_unchanged"] = inventory(ROOT / "addons/gf") == gf_hashes
				report["ok"] = all(bool(report[key]) for key in ("source_fixtures_unchanged", "copied_fixtures_unchanged", "gf_sources_unchanged")) and bool(editor_report["ok"])
				if args.rendered and report["ok"]:
					image = logs / "scene_placement_preview.png"
					image_bytes = path_security.read_pinned_regular_file(logs, image.name, max_bytes=LOG_LIMIT)
					if len(image_bytes) <= 8 or image_bytes[:8] != b"\x89PNG\r\n\x1a\n":
						raise RuntimeError("Rendered placement evidence is missing or is not a bounded PNG.")
					report["rendered_preview_image"] = str(image)
					for stem in ("workspace_home", "workspace_assets", "workspace_project_initialization", "scene_review_results"):
						workspace_image = logs / f"{stem}.png"
						workspace_bytes = path_security.read_pinned_regular_file(logs, workspace_image.name, max_bytes=LOG_LIMIT)
						if len(workspace_bytes) <= 8 or workspace_bytes[:8] != b"\x89PNG\r\n\x1a\n":
							raise RuntimeError(f"Actual Workspace evidence is missing or is not a bounded PNG: {stem}.")
						report[f"{stem}_image"] = str(workspace_image)
	except Exception as error:
		report["error"] = f"{type(error).__name__}: {error}"
		report["exception_notes"] = list(getattr(error, "__notes__", ()))
		report["ok"] = False
	(logs / "result.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
	if report["ok"] and not keep_logs and not args.rendered:
		cleanup_error = maintenance.remove_managed_temporary_tree(logs, expected_identity=log_identity)
		if cleanup_error:
			report["ok"] = False
			report["cleanup_error"] = cleanup_error
		else:
			report["logs_removed"] = True
	print(json.dumps(report, ensure_ascii=False, indent=2))
	return 0 if report["ok"] else 1


if __name__ == "__main__":
	raise SystemExit(main())
