"""Regression tests for the external consumer checks."""

import argparse
import contextlib
import io
import json
import hashlib
import struct
import zipfile
from unittest import mock
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from xml.etree import ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools"))
import gf_project_checks as checks
import gf_project_gut as gut
import gf_project_export as package_checks
import gf_verify_install as install


class Checks(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        self.root = Path(home.name).resolve()
        self.xml = self.root / "report.xml"
        self.name = "test_ui.gd"
        (self.root / self.name).write_text("func test_a():\n\tpass\nfunc test_b(data = []):\n\tpass\n")
        self.suites = gut.inventory(self.root, [self.name])

    def report(self, methods=("test_a", "test_b"), assertions=1):
        doc = ET.Element("testsuites", tests=str(len(methods)), failures="0")
        suite = ET.SubElement(doc, "testsuite", name=self.name, tests=str(len(methods)), failures="0", skipped="0")
        for method in methods:
            ET.SubElement(suite, "testcase", name=method, classname=self.name, status="pass", assertions=str(assertions))
        return doc

    def audit(self, doc, exceptions=()):
        self.xml.write_bytes(ET.tostring(doc))
        return gut.check_junit(self.xml, self.suites, exceptions)

    def test_gut_inventory(self):
        self.assertEqual(self.audit(self.report())["assertions"], 2)
        for methods in ((), ("test_a",), ("test_a", "test_a"), ("test_a", "test_b", "test_extra")):
            self.assertFalse(self.audit(self.report(methods))["ok"])
        bad = self.report()
        bad.set("tests", "3")
        self.assertFalse(self.audit(bad)["ok"])
        bad = self.report()
        bad[0][0].set("status", "skip")
        self.assertFalse(self.audit(bad)["ok"])
        bad = self.report()
        ET.SubElement(bad[0][0], "error")
        self.assertFalse(self.audit(bad)["ok"])

    def test_explicit_zero_only(self):
        bad = self.report()
        bad[0][0].set("assertions", "0")
        self.assertFalse(self.audit(bad)["ok"])
        self.assertTrue(self.audit(bad, [self.name + "::test_a"])["ok"])
        with self.assertRaises(ValueError):
            self.audit(bad, ["missing"])

    def test_real_gut_no_asserts_requires_exact_exemption_and_clean_result(self):
        # GUT 9.7.1 export from an empty test_zero() on Godot 4.7.2.
        doc = ET.fromstring("""<?xml version="1.0" encoding="UTF-8"?>
<testsuites name="GutTests" failures="0" tests="1" >
  <testsuite name="test_zero.gd" tests="1" failures="0" skipped="0" time="0.000144" >
      <testcase name="test_zero" assertions="0" status="no asserts" classname="test_zero.gd" time="0.000144" >
      </testcase>
  </testsuite>
</testsuites>""")
        self.suites = {"test_zero.gd": ["test_zero"]}
        allow = ["test_zero.gd::test_zero"]
        self.assertFalse(self.audit(doc)["ok"])
        self.assertTrue(self.audit(doc, allow)["ok"])
        case = doc[0][0]
        case.set("assertions", "1")
        self.assertFalse(self.audit(doc, allow)["ok"])
        case.set("assertions", "0")
        for status in ("fail", "skipped", "error", "pending"):
            case.set("status", status)
            self.assertFalse(self.audit(doc, allow)["ok"])
        case.set("status", "no asserts")
        for tag in ("error", "failure", "skipped"):
            child = ET.SubElement(case, tag)
            self.assertFalse(self.audit(doc, allow)["ok"])
            case.remove(child)
        doc[0].set("skipped", "1")
        self.assertFalse(self.audit(doc, allow)["ok"])

    def test_inline_annotation_and_literal_do_not_change_coverage(self):
        source = ('extends GutTest\nconst EXAMPLE = """\nfunc test_not_real():\n"""\n'
                  'func test_a():\n\tpass\n@warning_ignore("unused_variable") func test_b():\n\tpass\n')
        (self.root / self.name).write_text(source, encoding="utf8")
        self.assertEqual(gut.inventory(self.root, [self.name]), self.suites)
        self.assertEqual(self.audit(self.report(["test_a"]))["status"], "incomplete")

    def test_gut_expected_errors_are_exact_and_counted_per_stream(self):
        expected = ["ERROR: planned"]
        log = b"ERROR: planned\n   at: push_error (core/example.cpp:1)\n"
        self.assertEqual(gut.diagnostics([log, log], expected), [])
        for invalid in (log + log, log.replace(b"planned", b"planned suffix"),
                        log + b"SCRIPT ERROR: bad", log + b"SHADER ERROR: bad"):
            self.assertTrue(gut.diagnostics([invalid], expected))

    def test_wrong_platform_rejected_for_external_inventory(self):
        plan = self.root / "plan.json"
        report = self.root / "package.json"
        plan.write_text(json.dumps(dict(target="windows", required=["main.tscn"])))
        report.write_text(json.dumps(dict(complete=True, target="windows", entries=[dict(path="main.tscn")])))
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(checks.main(["export", "--plan", str(plan), "--report", str(report),
                                          "--target", "android"]), 2)

    def test_remap_path_must_be_unique_in_remap_section(self):
        for invalid in ('[other]\npath="res://main.scn"', 'path="res://main.scn"',
                        '[remap]\npath="res://main.scn"\npath="res://other.scn"',
                        '[remap]\n[other]\npath="res://main.scn"'):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                package_checks.parse_remap(invalid)
        self.assertEqual(package_checks.parse_remap('[remap]\r\npath="res://main.scn"\r\n'), "main.scn")

    def test_coverage(self):
        plan = {"run": "import-1", "files": ["a.gd", "b.gd"]}
        report = dict(plan, complete=True, diagnostics=[])
        self.assertTrue(checks.coverage(plan, report)["ok"])
        self.assertEqual(checks.coverage(plan, dict(report, diagnostics=["bad"]))["status"], "failed")
        for change in (dict(run="old"), dict(files=["b.gd"]), dict(complete=False)):
            self.assertEqual(checks.coverage(plan, report | change)["status"], "incomplete")

    def test_package(self):
        rules = dict(target="player", required=["res://main.tscn"], forbidden=["tools/"])
        entry = dict(path="main.tscn.remap", destination="main.scn")
        package = dict(complete=True, target="player", entries=[entry, {"path": "main.scn"}])
        self.assertTrue(checks.check_export(rules, package)["ok"])
        for entries in ([entry], [{"path": "main.scn"}], package["entries"] + [{"path": "tools/x.gd.remap", "destination": "main.scn"}]):
            self.assertFalse(checks.check_export(rules, dict(package, entries=entries))["ok"])
        with self.assertRaises(ValueError):
            checks.check_export(rules, dict(package, complete=False))

    def test_archive_readers_and_remap_integrity(self):
        package = self.root / "game.zip"
        with zipfile.ZipFile(package, "w") as archive:
            archive.writestr("main.tscn.remap", '[remap]\npath="res://main.scn"\n')
            archive.writestr("main.scn", b"data")
        rules = dict(target="web", required=["main.tscn"], sha256={"main.scn": install.sha(b"data")})
        inventory = checks.archive_inventory(package, "web")
        self.assertTrue(checks.check_export(rules, inventory)["ok"])
        self.assertFalse(checks.check_export(dict(rules, forbidden=["main.tscn"]), inventory)["ok"])
        with self.assertRaises(ValueError):
            checks.check_export(rules, dict(inventory, entries=[dict(path="main.tscn.remap")]))
        payload = b"abc"
        index = struct.pack("<II4sQQ16sI", 1, 4, b"file", 0, 3,
                            hashlib.md5(payload, usedforsecurity=False).digest(), 0)
        head = struct.pack("<4s5I2Q", b"GDPC", 4, 4, 7, 2, 2, 40, 43)
        package.write_bytes(head + payload + index)
        self.assertEqual(checks.archive_inventory(package, "win")["entries"][0]["path"], "file")
        for bad in (head + b"bad" + index, head + payload + index[:-1], head):
            package.write_bytes(bad)
            with self.assertRaises(ValueError):
                checks.archive_inventory(package, "win")

    def test_process_failure_cannot_be_masked_by_a_passing_report(self):
        (self.root / "project.godot").touch()
        (self.root / "addons/gut").mkdir(parents=True)
        (self.root / "addons/gut/gut_cmdln.gd").touch()
        args = argparse.Namespace(action="gut", project=self.root, godot="godot", script=[self.name],
                                         timeout=10, do_import=False, allow_zero=[])
        def failed(command, env, project, timeout, out, name, report):
            (out / "run.xml").write_bytes(ET.tostring(self.report()))
            (out / "gut.log").write_text("ok")
            report["errors"].append("abnormal exit")
            return b"", b""
        with mock.patch.object(gut, "execute", failed), mock.patch.object(gut, "resolve_godot_executable"):
            self.assertEqual(checks.run_gut(args)["status"], "incomplete")

    def test_install_uses_pinned_commit_and_classifies_drift(self):
        def git(*args):
            return subprocess.check_output(["git", "-C", self.root, *args]).decode().strip()
        git("init", "-q")
        git("config", "core.autocrlf", "false")
        for name in ("gf", "gut"):
            file = self.root / "addons" / name / "lib.py"
            file.parent.mkdir(parents=True)
            file.write_bytes(b"ok\n")
        git("add", "addons")
        tree = git("write-tree")
        commit = git("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit-tree", tree, "-m", "test")
        lock = self.root / "lock.json"
        pins = {name: dict(path="addons/" + name, git_tree=git("rev-parse", commit + ":addons/" + name))
                for name in ("gf", "gut")}
        generated = checks.make_pin(self.root, commit, ["gf", "gut"])
        self.assertEqual(generated["addons"], pins)
        lock.write_text(json.dumps(install.git_source(self.root, "gf", commit)))
        self.assertTrue(checks.verify_vendor(self.root, self.root, lock)["ok"])
        lock.write_text(json.dumps(generated))
        self.assertTrue(checks.verify_vendor(self.root, self.root, lock)["ok"])
        nested = self.root / "game"
        for name in ("gf", "gut"):
            new_file = nested / "addons" / name / "lib.py"
            new_file.parent.mkdir(parents=True)
            new_file.write_bytes(b"ok\n")
        result = checks.verify_vendor(nested, self.root, lock)
        self.assertFalse(result["ok"])
        self.assertFalse(result["components"]["gf"]["index"]["matches"])
        git("add", "game/addons")
        self.assertTrue(checks.verify_vendor(nested, self.root, lock)["ok"])
        file.write_bytes(b"ok\r\n")
        cache = file.parent / "__pycache__"
        cache.mkdir()
        (cache / "lib.cpython-312.pyc").write_bytes(b"cache")
        result = checks.verify_vendor(self.root, self.root, lock)
        self.assertFalse(result["ok"])
        self.assertEqual({d["detail"] for d in result["components"]["gut"]["worktree"]["differences"]},
                         {"crlf", "python_cache"})


if __name__ == "__main__":
    unittest.main()
