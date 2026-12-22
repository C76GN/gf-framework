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
sys.path.insert(0, str(REPO / "tests/gf_core/tools/ai_developer"))

sys.path.insert(0, str(REPO / "tests/gf_core/tools/project_bootstrap"))

from build_ownership_unicode import check_tables
from path_cases import CONSTANTS, HELPERS, LOADS, SAVE, STATIC_EXPRESSION, VARIABLE_PRELOAD, directory_cases, script
from gf_ai import catalog, dependencies, native_modules, ownership_unicode, snapshot
from v6_reference import reference_report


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
        self.assertFalse(hasattr(dependencies, "analyze_module_dependencies"))
        return snapshot.inspect_project(self.root, self.path)

    def compare(self, expected_ok=True, status="complete"):
        self.save()
        with mock.patch.object(native_modules, "run", side_effect=reference_report):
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
        del os.environ["GF_ANALYZER_LOCK"]
        report = self.inspect().validation_result()
        self.assertFalse(report["ok"])
        self.assertIn("module_analyzer_unavailable", [i["code"] for i in report["drift"]["issues"]])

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

    def check_commands(self, expected, diagnostic=None):
        native = subprocess.run([EXE, "check-modules", "--project-root", self.root,
                                 "--contract", self.path, "--json"], capture_output=True)
        body = json.loads(native.stdout)
        self.assertEqual(native.returncode, expected, body)
        if diagnostic:
            self.assertIn(diagnostic, [i["code"] for i in body["issues"]])
        for command in ("validate", "context"):
            run = subprocess.run([sys.executable, "-B", KIT / "gf_ai_project.py", command,
                                  "--project-root", self.root, "--contract", self.path], capture_output=True)
            reply = json.loads(run.stdout)
            if command == "validate":
                self.assertEqual(run.returncode, expected, reply)
            else:
                self.assertIn(run.returncode, (0, 1))
                self.assertEqual(reply["snapshot"]["project"]["module_dependency_analysis"],
                                 body["module_dependency_analysis"])
            drift = reply.get("snapshot", reply)["drift"]
            self.assertEqual(drift["ok"], not expected, drift["issues"])
            for issue in body["issues"]:
                self.assertIn(issue, drift["issues"])
        return body

    def test_actual_v6_bytes_without_numeric_coercion(self):
        self.put("gf_project_profile.json", '{"schema_version": 2}\n')
        self.put("features/game/entry.gd", "extends RefCounted\n")
        self.put("app/view.gd", 'const Entry = preload("res://features/game/entry.gd")\n')
        shared = REPO / "tests/gf_core/tools/project_bootstrap/fixtures"
        for name, valid in (("integer", True), ("decimal", False)):
            raw = (shared / f"v6_{name}.json").read_bytes()
            target = self.root / self.path
            target.write_bytes(raw)
            cli = subprocess.run([EXE, "check-modules", "--project-root", self.root, "--contract",
                                  self.path, "--expected-sha256", digest(raw), "--json"], capture_output=True)
            reply = json.loads(cli.stdout)
            self.assertEqual(cli.returncode, 0 if valid else 2, reply)
            if valid:
                self.assertEqual(reply["contract_sha256"], digest(raw))
                self.assertEqual(reply["module_dependency_analysis"]["edges"][0]["target_module"], "game")
            else:
                self.assertEqual(reply["error_code"], "invalid_contract")
            result = self.inspect().validation_result()
            self.assertEqual(result["contract"]["ok"], valid, result["contract"]["issues"])
            self.assertEqual(result["ok"], valid, result["drift"])
            self.assertEqual(target.read_bytes(), raw)

    def test_full_load_and_nested_directory_matrix(self):
        self.put("game/entry.gd", "extends RefCounted\nconst VALUE = 42\n")
        self.put("app/view.gd", script([([], expr) for expr in LOADS]))
        for allowed in (False, True):
            self.app.update(allowed_dependencies=["game"] if allowed else [],
                            forbidden_dependencies=[] if allowed else ["game"])
            self.save()
            body = self.check_commands(int(not allowed), None if allowed else "forbidden_module_dependency")
            graph = body["module_dependency_analysis"]
            self.assertTrue(graph["complete"])
            self.assertEqual(graph["edges"][0]["reference_count"], len(LOADS))
            self.assertEqual({e["target_path"] for e in graph["edges"][0]["evidence"]}, {"res://game/entry.gd"})
        self.arch["path_roles"] = [{"role": "scan_root", "path": "res://game"}]
        cases = list(directory_cases())
        source = script(cases)
        self.put("app/view.gd", source)
        expected_lines = [n for n, line in enumerate(source.splitlines(), 1) if "DirAccess." in line]
        for allowed in (False, True):
            self.app["allowed_dependencies"] = ["game"] if allowed else []
            self.save()
            body = self.check_commands(int(not allowed), None if allowed else "undeclared_scan_root_dependency")
            graph = body["module_dependency_analysis"]
            self.assertTrue(graph["complete"])
            self.assertEqual(graph["edges"], [])
            self.assertEqual([r["line"] for r in graph["path_role_references"]], expected_lines)
            violations = graph["path_role_dependency_violations"]
            self.assertEqual([r["line"] for r in violations], [] if allowed else expected_lines)

    def test_directory_usage_survives_local_wrappers_without_tracking_display_arguments(self):
        self.put("game/entry.gd", "extends RefCounted\nconst VALUE = 42\n")
        self.arch["path_roles"] = [{"role": "scan_root", "path": "res://game"}]
        self.put("app/view.gd", HELPERS)
        scans = ('var path := pick(', 'load(pick(', 'load(([self.pick(', 'load(choose("res://game", (')
        expected = [n for n, line in enumerate(HELPERS.splitlines(), 1) if any(c in line for c in scans)]
        self.assertEqual(len(expected), 5)
        for allowed in (False, True):
            self.app["allowed_dependencies"] = ["game"] if allowed else []
            self.save()
            body = self.check_commands(int(not allowed), None if allowed else "undeclared_scan_root_dependency")
            graph = body["module_dependency_analysis"]
            self.assertTrue(graph["complete"])
            self.assertEqual(graph["edges"], [])
            self.assertEqual([r["line"] for r in graph["path_role_references"]], expected)
            self.assertEqual([r["line"] for r in graph["path_role_dependency_violations"]],
                             [] if allowed else expected)

    def test_preload_names_are_never_runtime_paths(self):
        self.app.update(allowed_dependencies=[], forbidden_dependencies=["game"])
        self.save()
        for source in (CONSTANTS, VARIABLE_PRELOAD):
            self.put("app/view.gd", source)
            body = self.check_commands(1, "module_dependency_analysis_incomplete")
            graph = body["module_dependency_analysis"]
            self.assertFalse(graph["complete"])
            self.assertEqual(graph["edges"], [])
            self.assertFalse(any(i["code"] == "forbidden_module_dependency" for i in body["issues"]))
            for n, line in enumerate(source.splitlines(), 1):
                if "preload(" in line:
                    self.assertTrue(any(i["path"] == "res://app/view.gd" and f"view.gd:{n}." in i["message"]
                                        and "incomplete" in i["message"] for i in body["issues"]))

    def test_save_access_does_not_hide_project_references_in_the_same_script(self):
        self.app.update(allowed_dependencies=[], forbidden_dependencies=["game"])
        self.save()
        self.put("app/view.gd", SAVE)
        graph = self.check_commands(0)["module_dependency_analysis"]
        self.assertTrue(graph["complete"])
        self.assertEqual(graph["edges"], [])
        self.assertEqual(graph["unowned_reference_count"], 0)
        self.put("app/view.gd", SAVE + '\nconst Entry = preload("res://game/entry.gd")\n')
        for allowed in (False, True):
            self.app.update(allowed_dependencies=["game"] if allowed else [],
                            forbidden_dependencies=[] if allowed else ["game"])
            self.save()
            body = self.check_commands(int(not allowed), None if allowed else "forbidden_module_dependency")
            graph = body["module_dependency_analysis"]
            self.assertTrue(graph["complete"])
            self.assertEqual(graph["edges"][0]["reference_count"], 1)
            self.assertEqual(graph["edges"][0]["evidence"][0]["target_path"], "res://game/entry.gd")

    def test_fixed_unknown_and_dynamic_targets_are_distinct(self):
        self.app.update(allowed_dependencies=[], forbidden_dependencies=["game"])
        self.save()
        self.put("app/view.gd", 'extends Node\nvar item = load("res://game" + suffix)\n')
        graph = self.check_commands(0)["module_dependency_analysis"]
        self.assertTrue(graph["complete"])
        self.assertEqual(graph["edges"], [])
        self.put("app/view.gd", "extends Node\nconst A = " + STATIC_EXPRESSION
                 + '\nconst B = preload(("res://game") + "_ui/entry.gd")\n'
                 + 'var c = load("uid://unresolved")\n')
        body = self.check_commands(1, "module_dependency_analysis_incomplete")
        graph = body["module_dependency_analysis"]
        self.assertFalse(graph["complete"])
        self.assertEqual(graph["edges"], [])
        self.assertFalse(any(i["code"] == "forbidden_module_dependency" for i in body["issues"]))
        for line in (2, 3, 4):
            self.assertTrue(any(i["path"] == "res://app/view.gd" and f"view.gd:{line}" in i["message"]
                                and "incomplete" in i["message"] for i in body["issues"]))

    def test_pinned_unicode_even_when_host_database_differs(self):
        check_tables()
        data = ownership_unicode._tables()
        self.assertEqual(data["unicode_version"], "17.0.0")
        with mock.patch.object(ownership_unicode.unicodedata, "unidata_version", "other"):
            # NFC comes first. Singleton canonical aliases need not fold like their unnormalized spelling.
            composed = set(data["compose"].values())
            for char, folded in data["fold"].items():
                if char not in data["decompose"] or char in composed:
                    self.assertEqual(ownership_unicode.ownership_key(char), folded, char)
            for char, parts in data["decompose"].items():
                self.assertEqual(ownership_unicode.ownership_key(char),
                                 ownership_unicode.ownership_key(parts), char)

    def test_shared_scaffold_ownership_and_direct_permission(self):
        shared = REPO / "tests/gf_core/tools/project_bootstrap/fixtures/v6_module_ownership.json"
        self.game["roots"] = ["res://features/game"]
        self.put("features/game/entry.gd", "extends RefCounted\n")
        self.put("app/view.gd", 'const Entry = preload("res://features/game/entry.gd")\n')
        rows = json.loads(shared.read_bytes())
        self.assertGreaterEqual(len(rows), 14)
        for row in rows:
            with self.subTest(name=row["name"]):
                self.app["allowed_dependencies"] = ["game"] if row["allow"] else []
                self.arch["owned_resources"] = row["owned"]
                self.arch["modules"] = [self.app, self.game] + [
                    dict(module(f"extra_{i}"), roots=[root], ownership="generated")
                    for i, root in enumerate(row["roots"], 2)
                ]
                self.save()
                expected = row["issue"]
                sha = digest((self.root / self.path).read_bytes())
                run = subprocess.run([EXE, "check-modules", "--project-root", self.root,
                                      "--contract", self.path, "--expected-sha256", sha, "--json"], capture_output=True)
                cli = json.loads(run.stdout)
                self.assertEqual(cli["contract_sha256"], sha)
                self.assertEqual(run.returncode, int(bool(expected)), cli)
                result = self.inspect().validation_result()
                self.assertEqual(result["ok"], not expected, result)
                if expected:
                    self.assertIn(expected, [i["code"] for i in cli["issues"]])
                    issues = result["contract"]["issues"] + result["drift"]["issues"]
                    self.assertIn(expected, [i["code"] for i in issues])

    def test_authorization_checks_entire_path_arguments_and_resource_fields(self):
        self.game["roots"] = ["res://features/game"]
        self.put("features/game/entry.gd", "extends RefCounted\n")
        self.put("features/game/scenes/game.tscn", '[gd_scene format=3]\n[node name="Game" type="Node"]\n')
        self.put("features/game_ui/entry.gd", "extends RefCounted\n")
        self.arch["modules"].append(dict(module("ui"), roots=["res://features/game_ui"]))
        self.put("app/view.gd", "extends Node\n")
        for raw in ("res://features/game", "res://app/../features/game", "../../features/game"):
            for arg in ('"{}"', '"{}",', '(("{}"))'):
                with self.subTest(raw=raw, arg=arg):
                    path = arg.format(raw + "/entry.gd")
                    self.put("app/boot/boot.gd", f"const Entry = preload({path})\n")
                    self.put("app/boot/main.tscn",
                             f'[ext_resource type="PackedScene" path="{raw}/scenes/game.tscn" id="1"]\n')
                    for allowed in (True, False):
                        self.app["allowed_dependencies"] = ["game"] if allowed else []
                        self.save()
                        inspection = self.inspect()
                        check = inspection.validation_result()
                        self.assertEqual(check["ok"], allowed, check)
                        if not allowed:
                            self.assertIn("undeclared_module_dependency", [i["code"] for i in check["drift"]["issues"]])
                        graph = inspection.snapshot_result()["project"]["module_dependency_analysis"]
                        self.assertEqual(graph["edges"][0]["reference_count"], 2)
                        self.assertEqual({e["target_path"] for e in graph["edges"][0]["evidence"]},
                                         {"res://features/game/entry.gd", "res://features/game/scenes/game.tscn"})
        self.app.update(allowed_dependencies=["ui"], forbidden_dependencies=["game"])
        self.save()
        self.put("app/boot/main.tscn", "[gd_scene format=3]\n")
        self.put("app/boot/boot.gd", 'var suffix = "_ui/entry.gd"\nvar item = load("res://features/game" + suffix)\n')
        inspection = self.inspect()
        self.assertTrue(inspection.validation_result()["ok"])
        graph = inspection.snapshot_result()["project"]["module_dependency_analysis"]
        self.assertEqual(graph["edges"], [])
        self.assertEqual(graph["advisory_reference_count"], 1)
        self.put("app/boot/boot.gd", 'const Ui = preload("res://features/game_ui/entry.gd")\n')
        inspection = self.inspect()
        self.assertTrue(inspection.validation_result()["ok"])
        graph = inspection.snapshot_result()["project"]["module_dependency_analysis"]
        self.assertEqual(graph["edges"][0]["target_module"], "ui")

    def test_host_contract_path_and_relative_preload(self):
        self.path = ".gf/intent[pc].json"
        self.compare()
        self.app["allowed_dependencies"].clear()
        self.app["forbidden_dependencies"] = ["game"]
        self.save()
        for path in ("../game/entry.gd", "res://app/../game/entry.gd"):
            self.put("app/view.gd", f'const Entry = preload("{path}")\n')
            reply = self.inspect().snapshot_result()
            self.assertIn("forbidden_module_dependency", [i["code"] for i in reply["drift"]["issues"]])
            edge = reply["project"]["module_dependency_analysis"]["edges"][0]
            self.assertEqual(edge["evidence"][0]["target_path"], "res://game/entry.gd")

    def test_exit_two_preserves_only_recognized_failure_categories(self):
        original = subprocess.run

        def change(args, **kwargs):
            self.put(self.path, "{}")
            return original(args, **kwargs)

        with mock.patch.object(native_modules.subprocess, "run", side_effect=change):
            report = self.inspect().validation_result()
        self.assertFalse(report["ok"])
        issue = next(i for i in report["drift"]["issues"] if i["code"] == "module_analyzer_unavailable")
        self.assertIn("contract_digest_mismatch", issue["message"])
        self.assertEqual(native_modules._failure_category(b'{"error_code":"invalid_arguments"}'), "invalid_error_response")

    def test_missing_lock_blocks_an_otherwise_valid_project(self):
        del os.environ["GF_ANALYZER_LOCK"]
        with mock.patch.object(native_modules.subprocess, "run", side_effect=AssertionError("unexpected execution")):
            snapshot_data = self.inspect().snapshot_result()
        self.assertFalse(snapshot_data["drift"]["ok"])
        self.assertEqual(snapshot_data["project"]["module_dependency_analysis"]["status"], "partial")
        self.assertIn("module_analyzer_unavailable", [i["code"] for i in snapshot_data["drift"]["issues"]])

    def test_real_cli_positions_and_exit_codes(self):
        self.path = ".gf/intent[pc].json"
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
