"""Validate project bootstrap creation and generated runtime scenes in a private project.

Uses the repository's bounded source-capture helper and owned process supervisor;
it never enables the fixture in the caller's project or saves caller settings.
"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import sys
import uuid
import zipfile

ROOT = next(
	parent for parent in Path(__file__).resolve().parents
	if (parent / "tools/gf_maintenance.py").is_file() and (parent / "addons/gf").is_dir()
)
sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(ROOT / "tools"))
import gf_maintenance as maintenance
import gf_gdscript_readability as readability
import gf_path_security as path_security
import gf_process_supervisor as supervisor
import build_gf_starter
from build_gf_release_artifacts import audit_zip_matches_source

# 复用现有的有界清单采集来固定输入，仅作为本测试的准备步骤。
_SPEC = importlib.util.spec_from_file_location(
	"gf_bootstrap_smoke_capture", ROOT / "tests/gf_core/tools/scene_placement/run_editor_smoke.py",
)
assert _SPEC is not None and _SPEC.loader is not None
capture = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(capture)

FIXTURES = Path("tests/gf_core/tools/project_bootstrap/fixtures")
EDITOR_SUCCESS = "GF_PROJECT_BOOTSTRAP_EDITOR_SMOKE_OK"
RUNTIME_SUCCESS = "GF_PROJECT_BOOTSTRAP_RUNTIME_SMOKE_OK"
LOG_LIMIT = 4 * 1024 * 1024
GENERATED_SCRIPTS = (
	"custom/inventory/entry.gd",
	"modules/game/entry.gd",
	"modules/game/models/score_model.gd",
	"modules/game/systems/score_system.gd",
	"modules/game/commands/score_command.gd",
)


def audit_generated_scripts(project: Path, scripts: tuple[str, ...] = GENERATED_SCRIPTS) -> dict[str, object]:
	"""Check actual initializer output before the owned project is removed."""
	issues: list[dict[str, object]] = []
	for relative in scripts:
		try:
			payload = path_security.read_pinned_regular_file(
				project, relative, max_bytes=readability.MAX_SOURCE_BYTES,
			)
			issues.extend(readability.audit_source(relative, payload.decode("utf-8", errors="strict")))
		except (OSError, RuntimeError, ValueError, UnicodeError):
			issues.append({
				"rule": "generated_source_unreadable",
				"kind": "generated_source_unreadable",
				"path": relative,
				"line": 1,
				"column": 1,
				"message": "A required generated script could not be checked.",
				"suggestion": "Restore the generated script and rerun the owned smoke.",
			})
	return {
		"ok": not issues,
		"paths": list(scripts),
		"policy_version": readability.POLICY_VERSION,
		"issues": issues,
	}


def run_phase(
	name: str, command: list[str], project: Path, environment: dict[str, str],
	logs: Path, marker: str = "",
) -> dict[str, object]:
	"""在独立进程中执行一阶段引导测试，并记录引擎诊断、退出状态和问题。"""
	log = logs / f"{name}.godot.log"
	engine_command = list(command)
	separator = engine_command.index("--") if "--" in engine_command else len(engine_command)
	engine_command[separator:separator] = ["--log-file", str(log)]
	result = supervisor.run_supervised_process(
		engine_command, cwd=project, timeout_seconds=180,
		environment=environment, max_stdout_characters=1024 * 1024,
		max_stderr_characters=1024 * 1024,
		heartbeat_callback=lambda elapsed, pid: print(
			f"project-bootstrap {name}: {elapsed:.0f}s pid={pid}", file=sys.stderr, flush=True,
		),
	)
	(logs / f"{name}.stdout.log").write_text(result.stdout, encoding="utf-8", newline="\n")
	(logs / f"{name}.stderr.log").write_text(result.stderr, encoding="utf-8", newline="\n")
	if result.process_boundary_quiescent is not True:
		raise maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError("Smoke process boundary was not proven quiet.")
	issues: list[str] = []
	if result.return_code != 0 or result.timed_out or result.cancelled:
		issues.append(f"Godot did not complete normally: code={result.return_code}.")
	if result.stdout_truncated or result.stderr_truncated:
		issues.append("Godot output exceeded its bounded capture.")
	log_text = ""
	try:
		payload = path_security.read_pinned_regular_file(logs, log.name, max_bytes=LOG_LIMIT)
		if not payload:
			raise RuntimeError("Required Godot log is empty.")
		log_text = payload.decode("utf-8", errors="strict")
	except (OSError, RuntimeError, UnicodeError) as error:
		issues.append(str(error))
	combined = "\n".join((result.stdout, result.stderr, log_text))
	diagnostics = {
		channel: [line.strip() for line in text.splitlines() if "ERROR:" in line or "WARNING:" in line]
		for channel, text in (("stdout", result.stdout), ("stderr", result.stderr), ("godot_log", log_text))
	}
	if any(diagnostics.values()):
		issues.append("Godot reported an unexpected error or warning.")
	if maintenance.has_godot_script_error(combined, "") or maintenance.has_gdscript_reload_warning(combined, ""):
		issues.append("Godot reported a script error or reload warning.")
	if any(token in combined for token in ("GF_PROJECT_BOOTSTRAP_EDITOR_SMOKE_FAILED", "GF_PROJECT_BOOTSTRAP_RUNTIME_SMOKE_FAILED")):
		issues.append("A fixture assertion failed.")
	if marker:
		for channel in (result.stdout, log_text):
			if channel.splitlines().count(marker) != 1:
				issues.append(f"Missing or duplicated fixture marker {marker}.")
	elif EDITOR_SUCCESS in combined or RUNTIME_SUCCESS in combined:
		issues.append("A fixture ran during import instead of explicit activation.")
	return {
		"phase": name, "ok": not issues, "issues": issues, "return_code": result.return_code,
		"duration_seconds": result.duration_seconds, "process_boundary_quiescent": True,
		"diagnostics": diagnostics,
		"marker": marker,
	}


def write_project(project: Path, enabled: bool) -> None:
	"""写入临时项目配置，按 enabled 决定是否加载真实插件。"""
	plugins = '"res://addons/bootstrap_smoke/plugin.cfg"' if enabled else '"res://addons/gf/plugin.cfg"'
	(project / "project.godot").write_text(
		'config_version=5\n\n[application]\nconfig/name="GF Project Bootstrap Smoke"\nrun/main_scene.editor_runtime="res://old.tscn"\n\n'
		'[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n\n'
		'[rendering]\nrenderer/rendering_method="gl_compatibility"\n\n'
		f"[editor_plugins]\nenabled=PackedStringArray({plugins})\n",
		encoding="utf-8", newline="\n",
	)


def write_runtime_fixtures(project: Path) -> None:
	"""Seed existing files, including an active platform setting and a separate override."""
	# The host loads a valid local wrapper. A starter cannot depend on that unlisted file.
	descriptor = project / "addons/gf/plugin.cfg"
	descriptor.write_bytes(descriptor.read_bytes().replace(b'script="plugin.gd"', b'script="host_entry.gd"'))
	(project / "addons/gf/host_entry.gd").write_text('@tool\nextends "res://addons/gf/plugin.gd"\n', encoding="utf-8")
	backup = project / "addons/gf/kernel/old_copy"
	backup.mkdir()
	(backup / ".gdignore").touch()
	(backup / "model.gd").write_text("class_name GFModel\nextends RefCounted\n", encoding="utf-8")
	(backup / "local.json").write_text("{}\n", encoding="utf-8")
	(project / "addons/gf/kernel/local.json").write_text("{}\n", encoding="utf-8")
	(project / "empty").mkdir()
	(project / "ignored").mkdir()
	(project / "ignored/.gdignore").touch()
	(project / "occupied").write_text("keep", encoding="utf-8")
	(project / "old.tscn").write_text('[gd_scene format=3]\n\n[node name="Old" type="Node"]\n', encoding="utf-8")
	(project / "override.cfg").write_text('[application]\nrun/main_scene="res://old.tscn"\n', encoding="utf-8")


def check_products(project: Path, race: Path) -> None:
	"""Check the existing project's generated files before exercising the standalone download."""
	for path in (project, race):
		if list(path.rglob(".gf-stage-*")):
			raise ValueError("Unrecovered staging file.")
	if (project / ".gf/project_contract.json").exists():
		raise ValueError("Creation must not write a project contract.")
	if (project / "override.cfg").read_text(encoding="utf-8") != '[application]\nrun/main_scene="res://old.tscn"\n':
		raise ValueError("Host override changed.")
	for relative in GENERATED_SCRIPTS:
		source = path_security.read_pinned_regular_file(project, relative, max_bytes=readability.MAX_SOURCE_BYTES)
		if b"class_name" in source:
			raise ValueError("An internal script registered a global name.")


def exercise_starter(
	base: Path, project: Path, godot: str, environment: dict[str, str], logs: Path,
	phases: list[dict[str, object]], report: dict[str, object],
) -> None:
	"""Import fresh and preconfigured copies of the same distribution. The host project never supplies the runtime or its settings."""
	archive = base / "gf-starter.zip"
	build_gf_starter.build_archive(archive)
	issues = audit_zip_matches_source(archive, build_gf_starter.archive_sources(), "GF Starter")
	if issues:
		raise ValueError(issues)
	report["starter_sha256"] = hashlib.sha256(archive.read_bytes()).hexdigest()
	observer = "gf_project_bootstrap_runtime_smoke.gd"
	observer_source = path_security.read_pinned_regular_file(project / FIXTURES, observer, max_bytes=capture.MAX_FILE_BYTES)
	first = base / "first"
	identities: set[str] = set()

	def phase(name: str, target: Path, *args: str, marker: str = "") -> bool:
		command = [godot, "--headless", "--path", str(target), "--audio-driver", "Dummy", *args]
		phases.append(run_phase(name, command, target, environment, logs, marker))
		return bool(phases[-1]["ok"])

	for name in ("first", "second", "preset"):
		target = base / name
		with zipfile.ZipFile(archive) as package:
			package.extractall(target)
		if (target / ".gf").exists() or (target / "addons/gf/host_entry.gd").exists():
			raise ValueError("Standalone starter inherited a host project input.")
		if name == "first":
			scripts = ("main.gd", "examples/counter.gd", "addons/gf_starter/plugin.gd")
			readability_report = audit_generated_scripts(target, scripts)
			report["starter_readability"] = readability_report
			if not readability_report["ok"]:
				return
		settings = target / "project.godot"
		preset = 'config/custom_user_dir_name="UserChoice"'
		if name == "preset":
			config = settings.read_text(encoding="utf-8")
			settings.write_text(config.replace("[application]", "[application]\n" + preset), encoding="utf-8", newline="\n")
		if not phase("open_" + name, target, "--editor", "--import"):
			return
		config = settings.read_text(encoding="utf-8")
		if name == "preset":
			if preset not in config.splitlines() or "initialize_user_directory=true" in config:
				raise ValueError("First editor import must respect an existing save directory.")
			continue
		identity = next((line for line in config.splitlines() if line.startswith('config/custom_user_dir_name="gf_')), "")
		if not identity or identity in identities or "initialize_user_directory=true" in config:
			raise ValueError("First import did not assign a distinct persistent user directory.")
		identities.add(identity)
		# The test observer is introduced only after the actual ZIP has imported independently.
		(target / observer).write_bytes(observer_source)
		settings.write_text(config.replace("[autoload]\n", f'[autoload]\nObserver="*res://{observer}"\n'), encoding="utf-8", newline="\n")
		environment["GF_STARTER"] = name
		if not phase("restart_" + name, target, "--quit-after", "600", marker=RUNTIME_SUCCESS + " empty initialized"):
			return

	settings = first / "project.godot"
	config = settings.read_text(encoding="utf-8")
	if config.count('config/name="GF Starter"') != 1:
		raise ValueError("Missing starter display name.")
	settings.write_text(config.replace('config/name="GF Starter"', 'config/name="Renamed"'), encoding="utf-8", newline="\n")
	environment["GF_STARTER"] = "renamed"
	if not phase("reimport", first, "--editor", "--import"):
		return
	if not phase("restart_renamed", first, "--quit-after", "600", marker=RUNTIME_SUCCESS + " save preserved"):
		return

	# Verify the release kernel can load generated roles without adding any to the archive.
	for relative in GENERATED_SCRIPTS[1:]:
		target = first / relative
		target.parent.mkdir(parents=True, exist_ok=True)
		target.write_bytes(path_security.read_pinned_regular_file(project, relative, max_bytes=readability.MAX_SOURCE_BYTES))
	environment["GF_STARTER"] = "counter"
	phase("counter", first, "--scene", "res://examples/counter.tscn", "--quit-after", "600", marker=RUNTIME_SUCCESS + " 0 -> 1")


def main() -> int:
	"""在临时工程中依次核验插件引导与生成场景，输出带失败阶段的报告。"""
	parser = argparse.ArgumentParser(description=__doc__)
	parser.add_argument("--keep-logs", action="store_true")
	args = parser.parse_args()
	frozen_environment = maintenance.FrozenProcessEnvironment.capture(maintenance.capture_maintenance_process_environment())
	keep_logs = args.keep_logs or maintenance.maintenance_logs_kept_from_environment(frozen_environment)
	logs = maintenance.session_log_directory(ROOT / "ai_analysis/godot_logs", frozen_environment.values()) / ("project-bootstrap-smoke-" + uuid.uuid4().hex)
	logs.mkdir(parents=True, exist_ok=False)
	log_identity = logs.lstat()
	phases: list[dict[str, object]] = []
	report: dict[str, object] = {"ok": False, "phases": phases, "log_directory": str(logs)}
	try:
		gf_hashes = capture.inventory(ROOT / "addons/gf")
		fixture_hashes = capture.inventory(ROOT / FIXTURES)
		source_payload = json.dumps({"gf": gf_hashes, "fixtures": fixture_hashes}, sort_keys=True)
		report["source_snapshot_sha256"] = hashlib.sha256(source_payload.encode("utf-8")).hexdigest()
		(logs / "source-hashes.json").write_text(source_payload + "\n", encoding="utf-8", newline="\n")
		with maintenance.strict_process_boundary_temporary_directory(prefix="gfpb-") as temporary:
			base = Path(temporary)
			project = base / "project"
			capture.copy_inventory(ROOT / "addons/gf", project / "addons/gf", gf_hashes)
			capture.copy_inventory(ROOT / FIXTURES, project / FIXTURES, fixture_hashes)
			plugin = project / "addons/bootstrap_smoke"
			plugin.mkdir(parents=True)
			for target, source in {"plugin.cfg": "gf_project_bootstrap_editor_smoke_plugin.cfg", "gf_project_bootstrap_editor_smoke.gd": "gf_project_bootstrap_editor_smoke.gd"}.items():
				(plugin / target).write_bytes(path_security.read_pinned_regular_file(project / FIXTURES, source, max_bytes=capture.MAX_FILE_BYTES))
			write_runtime_fixtures(project)
			environment = maintenance.make_core_plugin_bootstrap_smoke_environment(base, "resource_preview_translation", base_environment=frozen_environment.values())
			host_hashes = capture.inventory(project / "addons/gf")
			race = base / "race"
			race.mkdir()
			environment["GF_CREATOR_RACE"] = str(race)
			godot = maintenance.resolve_godot_executable(environment=environment, cwd=ROOT)
			common = [godot, "--headless", "--editor", "--path", str(project), "--audio-driver", "Dummy"]
			write_project(project, False)
			phases.append(run_phase("import", [*common, "--import", "--quit"], project, environment, logs))
			if phases[-1]["ok"]:
				write_project(project, True)
				phases.append(run_phase("editor_modules", common, project, environment, logs, EDITOR_SUCCESS))
			if phases[-1]["ok"]:
				check_products(project, race)
				readability_report = audit_generated_scripts(project)
				report["module_readability"] = readability_report
				if readability_report["ok"]:
					exercise_starter(base, project, godot, environment, logs, phases, report)
			report["source_fixtures_unchanged"] = capture.inventory(ROOT / FIXTURES) == fixture_hashes
			report["gf_sources_unchanged"] = capture.inventory(ROOT / "addons/gf") == gf_hashes
			report["copied_sources_unchanged"] = all(
				hashlib.sha256(path_security.read_pinned_regular_file(project / directory, name, max_bytes=capture.MAX_FILE_BYTES)).hexdigest() == digest
				for directory, hashes in ((Path("addons/gf"), host_hashes), (FIXTURES, fixture_hashes))
				for name, digest in hashes.items()
			)
			report["ok"] = (
				len(phases) == 10
				and all(phase["ok"] for phase in phases)
				and all(report[key]["ok"] for key in ("module_readability", "starter_readability"))
				and all(report[key] for key in (
					"source_fixtures_unchanged", "gf_sources_unchanged", "copied_sources_unchanged",
				))
			)
	except Exception as error:
		report["error"] = f"{type(error).__name__}: {error}"
		report["exception_notes"] = list(getattr(error, "__notes__", ()))
		report["ok"] = False
	(logs / "result.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8", newline="\n")
	if report["ok"] and not keep_logs:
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
