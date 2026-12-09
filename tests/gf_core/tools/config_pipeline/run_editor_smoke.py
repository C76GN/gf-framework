"""在隔离的 Godot 编辑器实例中实际打开配置工作台，验证插件生命周期。"""

from __future__ import annotations

import hashlib
import io
import json
import os
from pathlib import Path
import runpy
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest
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
PUBLISHER = ROOT / "addons/gf/tools/config_pipeline/commit_release.py"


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
	if name == "import" and SUCCESS in combined:
		issues.append("Smoke executed before explicit plugin activation.")
	return {"ok": not issues, "name": name, "return_code": result.return_code, "issues": issues, "notes": list(result.notes)}


class ReleaseCommitTests(unittest.TestCase):
	"""在独立宿主进程中验证同一配置发布根的竞争、退出与读取一致性。"""
	def setUp(self):
		temp = tempfile.TemporaryDirectory()
		self.addCleanup(temp.cleanup)
		self.root = Path(temp.name)
		self.limits = {"max_bytes": 16384, "max_nodes": 4096, "max_depth": 32, "max_string_chars": 4096}
		self.publisher = self.root / "commit_release.py"
		self.publisher.write_bytes(PUBLISHER.read_bytes())
		self.current = self.root / "current.json"
		self.first = self.make_batch()
		subprocess.run(self.command(self.first, "missing"), check=True, capture_output=True, timeout=15)
		self.baseline = hashlib.sha256(self.current.read_bytes()).hexdigest()

	def make_batch(self, names=("client", "server")):
		batch = uuid.uuid4().hex
		folder = self.root / "batches" / batch
		folder.mkdir(parents=True)
		targets = {}
		for target in names:
			payload = f"{target}/{batch}".encode()
			relative = "t-" + hashlib.sha256(target.encode()).hexdigest()[:16] + "/database.json"
			file = folder / relative
			file.parent.mkdir()
			file.write_bytes(payload)
			targets[target] = {"database": {"path": relative, "sha256": hashlib.sha256(payload).hexdigest()}}
		manifest = {
			"format": "gf.config.release.v2", "batch_id": batch, "targets": targets, "full_selection": True,
			"baseline_sha256": getattr(self, "baseline", "missing"),
		}
		(folder / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
		return batch

	def command(self, batch, base):
		return [sys.executable, str(self.publisher), str(self.root), batch, base,
			*(f"--{name.replace('_', '-')}={value}" for name, value in self.limits.items())]

	def checked_read(self):
		for attempt in range(9):
			try:
				catalog = json.loads(self.current.read_bytes())
				break
			except PermissionError:
				if attempt == 8:
					raise
				time.sleep(0.002)
		ref = catalog["groups"][catalog["default_group"]]
		folder = self.root / "batches" / ref["batch_id"]
		data = (folder / "manifest.json").read_bytes()
		self.assertEqual(hashlib.sha256(data).hexdigest(), ref["sha256"])
		manifest = json.loads(data)
		for name, artifacts in manifest["targets"].items():
			self.assertEqual(catalog["latest"][name], ref)
			receipt = artifacts["database"]
			self.assertEqual(hashlib.sha256((folder / receipt["path"]).read_bytes()).hexdigest(), receipt["sha256"])
		return manifest["batch_id"]

	def test_catalog_byte_limit_precedes_switch_and_counts_encoded_bytes(self):
		original = self.current.read_bytes()
		names = ("手机", "工具")
		batch = self.make_batch(names)
		manifest = self.root / "batches" / batch / "manifest.json"
		digest = hashlib.sha256(manifest.read_bytes()).hexdigest()
		ref = {"batch_id": batch, "sha256": digest}
		catalog = json.loads(original)
		group = hashlib.sha256("\n".join(sorted(names)).encode()).hexdigest()
		catalog["groups"][group] = ref
		catalog["default_group"] = group
		catalog["latest"].update(dict.fromkeys(names, ref))
		payload = json.dumps(catalog, ensure_ascii=False, separators=(",", ":"), sort_keys=True).encode()
		self.assertLess(max(len(original), manifest.stat().st_size), len(payload) - 1)
		for limit, status in ((len(payload) - 1, "not_committed"), (len(payload), "committed")):
			self.limits["max_bytes"] = limit
			cmd = [*self.command(batch, self.baseline), "--manifest-sha256=" + digest]
			run = subprocess.run(cmd, capture_output=True, text=True, timeout=15)
			receipt = json.loads(run.stdout.removeprefix("GF_CONFIG_COMMIT="))
			self.assertEqual((receipt["batch_id"], receipt["sha256"], receipt["status"]), (batch, digest, status))
			if status == "not_committed":
				self.assertNotEqual(run.returncode, 0)
				self.assertIn("max_bytes", receipt["error"])
				self.assertEqual(self.current.read_bytes(), original)
				self.assertEqual(self.checked_read(), self.first)
			else:
				self.assertEqual(run.returncode, 0)
				self.assertEqual(self.current.read_bytes(), payload)
				self.assertEqual(self.checked_read(), batch)

	def test_metadata_shape_limits_count_containers_keys_and_unicode_codepoints(self):
		validate = runpy.run_path(str(self.publisher))["_decode_metadata"]
		data = '{"猫":[["🙂x"]]}'.encode()
		exact = dict(max_bytes=len(data), max_nodes=5, max_depth=3, max_string_chars=2)
		self.assertEqual(validate(data, exact), {"猫": [["🙂x"]]})
		for key in exact:
			with self.subTest(dimension=key), self.assertRaisesRegex(ValueError, key):
				validate(data, {**exact, key: exact[key] - 1})

	def test_competing_publishers_expose_only_complete_batches(self):
		batches = [self.make_batch() for _ in range(4)]
		stop = threading.Event()
		ready = threading.Event()
		observed = set()
		failures = []

		def observe():
			try:
				while not stop.is_set():
					observed.add(self.checked_read())
					ready.set()
			except Exception as error:
				failures.append(error)

		reader = threading.Thread(target=observe)
		reader.start()
		try:
			self.assertTrue(ready.wait(5))
			writers = []
			try:
				for batch in batches:
					writers.append(subprocess.Popen(
						self.command(batch, self.baseline), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
					))
				codes = [writer.wait(timeout=15) for writer in writers]
			finally:
				for writer in writers:
					if writer.poll() is None:
						writer.kill()
						writer.wait()
		finally:
			stop.set()
			reader.join(5)
		self.assertFalse(reader.is_alive())
		self.assertEqual(failures, [])
		self.assertEqual(codes.count(0), 1)
		winner = batches[codes.index(0)]
		self.assertEqual(self.checked_read(), winner)
		self.assertLessEqual(observed, {self.first, winner})

	def test_process_termination_before_switch_preserves_previous_batch(self):
		ready = self.root / "ready"
		hold_before_replace = """
import importlib.util, json, sys, time
from pathlib import Path
spec = importlib.util.spec_from_file_location("release", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
def hold(*args):
    Path(sys.argv[5]).touch()
    time.sleep(60)
module.os.replace = hold
module.publish(*sys.argv[2:5], limits=json.loads(sys.argv[6]))
"""
		writer = subprocess.Popen([sys.executable, "-B", "-c", hold_before_replace, str(self.publisher),
			str(self.root), self.make_batch(), self.baseline, str(ready), json.dumps(self.limits)])
		try:
			deadline = time.monotonic() + 10
			while not ready.exists() and writer.poll() is None and time.monotonic() < deadline:
				time.sleep(0.01)
			self.assertTrue(ready.exists())
		finally:
			if writer.poll() is None:
				writer.kill()
			writer.wait(timeout=5)
		self.assertEqual(self.checked_read(), self.first)
		following = self.make_batch()
		subprocess.run(self.command(following, self.baseline), check=True, capture_output=True, timeout=15)
		self.assertEqual(self.checked_read(), following)

	def test_terminated_writer_after_switch_leaves_its_verified_batch_readable(self):
		batch = self.make_batch()
		ready = self.root / "switched"
		wait_to_acknowledge = """
import json, runpy, sys, time
from pathlib import Path
publish = runpy.run_path(sys.argv[1])["publish"]
publish(*sys.argv[2:5], limits=json.loads(sys.argv[6]))
Path(sys.argv[5]).touch()
time.sleep(60)
"""
		writer = subprocess.Popen([sys.executable, "-B", "-c", wait_to_acknowledge, str(self.publisher),
			str(self.root), batch, self.baseline, str(ready), json.dumps(self.limits)])
		try:
			deadline = time.monotonic() + 10
			while not ready.exists() and writer.poll() is None and time.monotonic() < deadline:
				time.sleep(0.01)
			self.assertTrue(ready.exists())
			self.assertEqual(self.checked_read(), batch)
		finally:
			if writer.poll() is None:
				writer.kill()
			writer.wait(timeout=5)
		self.assertEqual(self.checked_read(), batch)

	def test_stale_writer_receipt_identifies_the_rejected_candidate(self):
		batch = self.make_batch()
		digest = hashlib.sha256((self.root / "batches" / batch / "manifest.json").read_bytes()).hexdigest()
		result = subprocess.run([*self.command(batch, "missing"), "--manifest-sha256=" + digest],
			capture_output=True, text=True, timeout=15)
		self.assertNotEqual(result.returncode, 0)
		self.assertTrue(result.stdout.startswith("GF_CONFIG_COMMIT="))
		receipt = json.loads(result.stdout.removeprefix("GF_CONFIG_COMMIT="))
		self.assertEqual((receipt["status"], receipt["batch_id"], receipt["sha256"]), ("not_committed", batch, digest))
		self.assertEqual(self.checked_read(), self.first)


def run_release_commit_phase(logs: Path) -> dict[str, object]:
	"""保存发布竞争与提交确认场景的测试结果，汇入配置工作台的集成报告。"""
	output = io.StringIO()
	suite = unittest.defaultTestLoader.loadTestsFromTestCase(ReleaseCommitTests)
	result = unittest.TextTestRunner(stream=output, verbosity=2).run(suite)
	(logs / "release-commit.log").write_text(output.getvalue(), encoding="utf-8")
	return {"name": "release_commit", "tests_run": result.testsRun, "ok": result.testsRun > 0 and result.wasSuccessful()}


def main() -> int:
	"""在私有编辑器工程中分阶段验证配置工作台，并按各阶段结果返回退出状态。"""
	logs = ROOT / "ai_analysis/godot_logs" / ("config-workbench-smoke-" + uuid.uuid4().hex)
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
			project_text = 'config_version=5\n\n[application]\nconfig/name="GF Config Workbench Smoke"\n\n[editor_plugins]\nenabled=PackedStringArray(%s)\n'
			(project / "project.godot").write_text(project_text % "", encoding="utf-8")
			phases: list[dict[str, object]] = [run_release_commit_phase(logs)]
			report["phases"] = phases
			phase = run_phase("import", [*common, "--import", "--quit", "--log-file", str(logs / "import.godot.log")], project, environment, logs)
			phases.append(phase)
			if phase["ok"]:
				(project / "project.godot").write_text(project_text % '"res://addons/config_smoke/plugin.cfg"', encoding="utf-8")
				phases.append(run_phase("editor", [*common, "--log-file", str(logs / "editor.godot.log")], project, environment, logs))
				report["source_unchanged"] = inventory(ROOT / "addons/gf") == framework and inventory(ROOT / FIXTURES) == fixtures
				report["ok"] = report["source_unchanged"] and all(phase["ok"] for phase in phases)
	except Exception as error:
		report["error"] = f"{type(error).__name__}: {error}"
	(logs / "report.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
	print(json.dumps(report, ensure_ascii=False, indent=2))
	return 0 if report["ok"] else 1


if __name__ == "__main__":
	raise SystemExit(main())
