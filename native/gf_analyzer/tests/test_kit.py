"""Differential tests against the locked v6 aggregate. Usage: test_kit.py /path/to/gf-analyzer."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest import mock


REPO = Path(__file__).resolve().parents[3]
KIT = REPO / "addons/gf/tools/ai_developer"
sys.path.insert(0, str(KIT))

from gf_ai import catalog, dependencies, native_modules, snapshot


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def module(name):
    return {
        "id": name, "roots": ["res://" + name], "responsibility": "Owner " + name,
        "ownership": "project", "allowed_dependencies": [], "forbidden_dependencies": [],
    }


class AggregateTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        host = Path(temp.name).resolve()
        self.root = host / "demo 工程"
        self.lock = host / "host.json"
        self.pin = dict(project_root=str(self.root), executable=str(EXE), sha256=digest(EXE.read_bytes()),
                        protocol_version=1, tool_version="0.1.0")
        self.lock.write_text(json.dumps(self.pin), encoding="utf8")
        self.put("project.godot", '[application]\nconfig/name="Fixture"\n')
        self.put("addons/gf/plugin.cfg", f'[plugin]\nversion="{catalog.catalog_framework_version()}"\n')
        self.put("addons/gf/kernel/base/gf_clock.gd", "extends RefCounted\n")
        self.path = ".gf/custom.json"
        self.contract = json.loads((KIT / "templates/gf_project_contract.json").read_bytes())
        self.app, self.game = module("app"), module("game")
        self.app["allowed_dependencies"] = ["game"]
        self.arch = self.contract["architecture"]
        self.arch["modules"] = [self.game, self.app]
        self.put("game/entry.gd", "class_name EntryPoint\nextends RefCounted\n")
        self.put("app/view.gd", "var game: EntryPoint\n")
        self.save()
        patch = mock.patch.dict(os.environ, {"GF_ANALYZER_LOCK": str(self.lock)})
        patch.start()
        self.addCleanup(patch.stop)

    def put(self, path, source):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(source.encode("utf8"))

    def save(self):
        self.put(self.path, json.dumps(self.contract, ensure_ascii=False, indent=2) + "\n")

    def inspect(self):
        with mock.patch.object(dependencies, "analyze_module_dependencies", side_effect=AssertionError("fallback")):
            return snapshot.inspect_project(self.root, self.path)

    def compare(self, expected_ok=True, status="complete"):
        self.save()
        with mock.patch.dict(os.environ):
            del os.environ["GF_ANALYZER_LOCK"]
            before = snapshot.inspect_project(self.root, self.path)
        after = self.inspect()
        self.assertEqual(before.validation_result(), after.validation_result())
        self.assertEqual(after.validation_result()["ok"], expected_ok, after.validation_result()["drift"])
        left, right = before.snapshot_result(), after.snapshot_result()
        for item in (left, right):
            item.pop("generated_at_utc")
        self.assertEqual(left, right)
        analysis = right["project"]["module_dependency_analysis"]
        self.assertEqual(analysis["status"], status)
        return analysis

    def test_v6_permissions_resource_fields_coverage_and_warning(self):
        self.put("app/view.tscn", '[ext_resource type="Script" path="res://game/entry.gd" id="1"]\n')
        self.put("app/data.tres", '[ext_resource type="Script" path="res://game/entry.gd" id="2"]\n')
        self.assertEqual(self.compare()["edges"][0]["reference_count"], 3)
        self.app["allowed_dependencies"].clear()
        self.compare(False)
        self.app["forbidden_dependencies"] = ["game"]
        self.compare(False)
        self.app["forbidden_dependencies"].clear()
        self.app["allowed_dependencies"] = ["game"]
        self.put("app/load.gd", 'const Icon=preload("res://icon.svg")\n')
        self.assertEqual(self.compare()["unowned_reference_count"], 1)
        self.arch["owned_resources"] = ["res://icon.svg"]
        self.compare(False, "partial")
        self.put("icon.svg", "<svg/>")
        self.assertEqual(self.compare()["owned_resource_reference_count"], 1)
        self.put("app/load.gd", 'var p = "res://game/maybe"\nfunc run(path): return load(path)\n')
        self.compare()
        self.arch["modules"] = []
        self.compare(True, "not_configured")

    def test_long_module_and_adapter_roots_match_v6(self):
        if os.name == "nt":
            # Use extended paths for both the Python reference and fixture cleanup.
            self.root = Path("//?/" + self.root.as_posix())
            self.pin["project_root"] = str(self.root)
            self.lock.write_text(json.dumps(self.pin), encoding="utf8")
        temp = tempfile.TemporaryDirectory(dir=self.root)
        self.addCleanup(temp.cleanup)
        parent = Path(temp.name).name + "/" + "x" * 120 + "/" + "y" * 120
        self.game["roots"].append(f"res://{parent}/module")
        self.put(f"{parent}/module/extra.gd", "extends Node\n")
        self.contract["framework"]["adapter_boundaries"] = [{
            "id": "sdk", "project_root": f"res://{parent}/bridge",
            "provider": "Host", "responsibility": "Platform gateway",
        }]
        self.put(f"{parent}/bridge/gateway.gd", "extends Node\n")
        self.assertEqual(self.compare()["scanned_file_count"], 4)

    @unittest.skipUnless(os.name == "posix", "Requires POSIX file and directory symlinks")
    def test_ignored_file_links_match_v6_without_skipping_linked_sources_or_directories(self):
        self.put("asset.svg", "<svg/>")
        self.contract["framework"]["adapter_boundaries"] = [{
            "id": "sdk", "project_root": "res://bridge",
            "provider": "Host", "responsibility": "Platform gateway",
        }]
        self.put("bridge/gateway.gd", "extends Node\n")
        (self.root / "app/icon.svg").symlink_to("../asset.svg")
        # Adapter discovery only includes .gd files, even for recognized scene extensions.
        (self.root / "bridge/example.tscn").symlink_to("../asset.svg")
        # The separate package-policy scan still blocks links. The module scan must
        # stay complete, and the aggregate must preserve the other gate's failure.
        analysis = self.compare(expected_ok=False, status="complete")
        self.assertEqual(analysis["unsafe_path_count"], 0)
        issues = self.inspect().validation_result()["drift"]["issues"]
        self.assertEqual(
            [issue["code"] for issue in issues if issue["severity"] == "error"],
            ["api_package_policy_analysis_incomplete"],
        )
        (self.root / "app/source.gd").symlink_to("../game/entry.gd")
        (self.root / "app/folder.svg").symlink_to("../game", target_is_directory=True)
        self.assertEqual(self.compare(False, "partial")["unsafe_path_count"], 2)

    def test_evidence_budget_ambiguous_classes_and_generated_targets(self):
        self.put("app/view.gd", "var game: EntryPoint\n" * 14)
        edge = self.compare()["edges"][0]
        self.assertEqual(len(edge["evidence"]), 12)
        self.assertTrue(edge["evidence_truncated"])
        self.put("app/other.gd", "class_name EntryPoint\n")
        self.compare(False, "partial")
        self.put("app/other.gd", 'var config = "res://generated/value.tres"\n')
        generated = module("generated")
        generated["ownership"] = "generated"
        self.arch["modules"].append(generated)
        self.app["allowed_dependencies"].append("generated")
        self.compare()

    def test_adapter_path_role_and_shader_inputs(self):
        self.contract["framework"]["adapter_boundaries"] = [{
            "id": "sdk", "project_root": "res://adapters/sdk",
            "provider": "Host", "responsibility": "Project-specific platform gateway",
        }]
        self.put("adapters/sdk/gateway.gd", "class_name SdkGateway\nextends RefCounted\n")
        self.put("app/view.gd", "var sdk: SdkGateway\n")
        self.compare(False)
        self.app["allowed_dependencies"].append("sdk")
        self.put("game/color.gdshaderinc", "const float A = 1.0;\n")
        self.put("app/view.gdshader", '#include "../game/color.gdshaderinc"\n')
        self.compare()
        self.arch["path_roles"] = [{"path": "res://adapters", "role": "scan_root"}]
        self.put("app/view.gd", 'var scanned = "res://adapters"\n')
        self.compare()
        self.app["allowed_dependencies"].remove("sdk")
        self.compare(False)

    def test_invalid_lock_cannot_start_or_fall_back_and_other_checks_survive(self):
        self.pin["sha256"] = "0" * 64
        self.lock.write_text(json.dumps(self.pin), encoding="utf8")
        self.put("addons/gf/plugin.cfg", '[plugin]\nversion="0.0.0"\n')
        with mock.patch.object(native_modules.subprocess, "run", side_effect=AssertionError("bad binary started")):
            result = self.inspect().validation_result()
        self.assertFalse(result["ok"])
        codes = {i["code"] for i in result["drift"]["issues"]}
        self.assertTrue({"catalog_framework_mismatch", "module_analyzer_unavailable"}.issubset(codes))
        self.put(".gf/gf-analyzer.required", "")
        del os.environ["GF_ANALYZER_LOCK"]
        self.assertFalse(self.inspect().validation_result()["ok"])

    def test_reject_stale_corrupt_incompatible_and_inconsistent_responses(self):
        original = subprocess.run
        captured = []

        def intercept(args, **kwargs):
            result = original(args, **kwargs)
            self.assertEqual(Path(args[0]), EXE)
            self.assertEqual(args[args.index("--contract") + 1], self.path)
            self.assertEqual(args[args.index("--expected-sha256") + 1], digest((self.root / self.path).read_bytes()))
            captured.append(result)
            return result

        with mock.patch.object(native_modules.subprocess, "run", side_effect=intercept):
            self.assertTrue(self.inspect().validation_result()["ok"])
        for change in ("old", "corrupt", "schema", "protocol", "version", "digest", "exit", "tool", "changed"):
            def damage(args, **kwargs):
                if change == "old":
                    return captured[0]
                result = original(args, **kwargs)
                data = json.loads(result.stdout)
                if change == "schema":
                    del data["module_dependency_analysis"]["edges"]
                if change == "protocol":
                    data["protocol_version"] = True
                if change == "version":
                    data["tool_version"] = "0.0.0"
                if change == "digest":
                    data["contract_sha256"] = "0" * 64
                if change == "changed":
                    with (self.root / self.path).open("ab") as stream:
                        stream.write(b"\n")
                if change in ("exit", "tool"):
                    result.returncode = 1 if change == "exit" else 2
                data.pop("result_sha256")
                data["result_sha256"] = digest(json.dumps(data, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode())
                result.stdout = b"{" if change == "corrupt" else json.dumps(data).encode()
                return result

            with self.subTest(change=change), mock.patch.object(native_modules.subprocess, "run", side_effect=damage):
                report = self.inspect().snapshot_result()
                self.assertFalse(report["drift"]["ok"])
                self.assertFalse(report["project"]["module_dependency_analysis"]["complete"])
                self.assertIn("module_analyzer_unavailable", [i["code"] for i in report["drift"]["issues"]])

    def test_real_cli_positions_and_exit_codes(self):
        for permitted in (True, False):
            self.app["allowed_dependencies"] = ["game"] if permitted else []
            self.save()
            for command in ("validate", "context"):
                run = subprocess.run(
                    [sys.executable, "-B", str(KIT / "gf_ai_project.py"), command, "--project-root",
                     str(self.root), "--contract", self.path], capture_output=True, check=False,
                )
                data = json.loads(run.stdout)
                self.assertEqual(run.returncode, 0 if permitted else 1, data.get("issues"))
                self.assertEqual(data["ok"], permitted)
                report = data if command == "validate" else data["snapshot"]
                self.assertEqual(report["drift"]["ok"], permitted)
                if command == "context":
                    self.assertIn("module_dependency_analysis", report["project"])


if __name__ == "__main__":
    EXE = Path(sys.argv.pop(1)).resolve(strict=True)
    unittest.main()
