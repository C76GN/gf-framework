"""Fault controls for the standalone, read-only component verifier."""

import argparse
import hashlib
import json
from pathlib import Path
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile, ZipInfo

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools"))
import gf_verify_install as install


class InstallTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.project = self.root / "project"
        self.script = self.project / "addons/gf/test.gd"
        self.script.parent.mkdir(parents=True)
        self.script.write_bytes(b"one\n")
        self.archive = self.root / "package.zip"
        with ZipFile(self.archive, "w") as stream:
            stream.writestr("addons/gf/test.gd", b"one\n")
            stream.writestr("addons/gut/test.gd", b"other")
        self.args = argparse.Namespace(
            project=self.project, archive=self.archive, commit=None, repo=None,
            sha256=hashlib.sha256(self.archive.read_bytes()).hexdigest(),
            require_source=True, lock=self.root / "lock.json",
        )
        self.save()

    def save(self):
        lock = install.source(self.args, "gf")
        self.args.lock.write_text(json.dumps(lock), encoding="utf8")

    def test_offline_and_unverified_source_are_distinct(self):
        report = install.verify(self.args)
        self.assertTrue(report["ok"])
        self.assertEqual(report["index_status"], "not_applicable")
        self.args.archive = self.args.sha256 = None
        report = install.verify(self.args)
        self.assertEqual(report["source"], "unverified")
        self.assertFalse(report["ok"])
        self.assertTrue(report["worktree"]["matches"])
        self.args.require_source = False
        self.assertTrue(install.verify(self.args)["ok"])

    def test_staged_upgrade_unstaged_drift_and_untracked_extras(self):
        def git(*args):
            return subprocess.check_output(["git", "-C", self.project, "-c", "core.autocrlf=false", *args])
        git("init", "-q")
        git("add", "addons")
        git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
            "-c", "commit.gpgsign=false", "commit", "-q", "-m", "fixture")
        self.args.repo, self.args.commit = self.project, git("rev-parse", "HEAD").decode().strip()
        self.args.archive = self.args.sha256 = None
        self.save()
        self.assertTrue(install.verify(self.args)["ok"])
        self.script.write_bytes(b"two\n")
        git("add", "addons")
        self.script.write_bytes(b"one\n")
        index = self.project / ".git/index"
        before = (index.stat().st_mtime_ns, index.read_bytes())
        report = install.verify(self.args)
        self.assertFalse(report["index"]["matches"])
        self.assertTrue(report["worktree"]["matches"])
        self.assertFalse(report["unstaged"]["matches"])
        self.assertEqual(before, (index.stat().st_mtime_ns, index.read_bytes()))
        git("add", "addons")
        self.script.write_bytes(b"one\r\n")
        self.assertFalse(install.verify(self.args)["ok"])
        self.script.unlink()
        (self.script.parent / "extra").write_bytes(b"drift")
        report = install.verify(self.args)
        self.assertEqual({d["reason"] for d in report["worktree"]["differences"]}, {"extra", "missing"})

    def test_independent_anchor_and_exact_filename(self):
        self.args.sha256 = "0" * 64
        with self.assertRaises(ValueError):
            install.verify(self.args)
        self.args.sha256 = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        lock = json.loads(self.args.lock.read_bytes())
        lock["source"]["archive_sha256"] = "0" * 64
        self.args.lock.write_text(json.dumps(lock))
        self.assertEqual(install.verify(self.args)["source"], "mismatch")

    def test_testing_host_and_addon_are_independent_parts_of_one_archive(self):
        from build_gf_testing import build
        core, _ = build(self.root / "packages")
        expected_sources = {
            "gf_testing/__init__.py", "gf_testing/__main__.py", "gf_testing/evidence.py",
            "gf_godot_process.py", "gf_executable_resolution.py", "gf_process_supervisor.py",
            "gf_posix_process_watchdog.py",
        }
        self.args.project = self.root / "host"
        self.args.archive = core
        self.args.sha256 = hashlib.sha256(core.read_bytes()).hexdigest()
        with ZipFile(core) as archive:
            archive.extractall(self.args.project)
        host = install.source(self.args, "gf_testing_host")
        plugin = install.source(self.args, "gf_testing")
        self.assertEqual(host["source"], plugin["source"])
        self.assertEqual(set(host["files"]), expected_sources)

        def verify(lock):
            self.args.lock.write_text(json.dumps(lock), encoding="utf8")
            return install.verify(self.args)

        self.assertTrue(verify(host)["ok"])
        self.assertTrue(verify(plugin)["ok"])
        source = self.args.project / "gf_testing/evidence.py"
        original = source.read_bytes()
        source.write_bytes(b"# modified host")
        self.assertFalse(verify(host)["ok"])
        self.assertTrue(verify(plugin)["ok"])
        source.write_bytes(original)
        (self.args.project / "addons/gf_testing/runner.gd").write_bytes(b"# modified runner")
        self.assertTrue(verify(host)["ok"])
        self.assertFalse(verify(plugin)["ok"])
        (self.args.project / "gf_testing/unexpected.py").write_text("pass")
        self.assertFalse(verify(host)["ok"])

    def test_host_verifier_reports_packages_shadowing_host_and_standard_modules(self):
        from build_gf_testing import build

        archive, _ = build(self.root / "packages")
        host = self.root / "host"
        with ZipFile(archive) as bundle:
            bundle.extractall(host)
        tool = [sys.executable, "-B", install.__file__]
        origin = ["--archive", archive, "--sha256", hashlib.sha256(archive.read_bytes()).hexdigest()]
        lock = self.root / "host.lock.json"
        lock.write_bytes(subprocess.check_output(tool + ["inventory", "--component", install.TESTING_HOST, *origin]))

        def verify(expected):
            result = subprocess.run(tool + ["verify", "--project", host, "--lock", lock, "--require-source", *origin],
                                    capture_output=True)
            self.assertEqual(result.returncode, expected, result.stdout)
            report = json.loads(result.stdout)
            self.assertEqual(report["source"], "verified")
            return report

        def help_command():
            env = dict(os.environ)
            env.pop("PYTHONPATH", None)
            return subprocess.run([sys.executable, "-B", "-m", "gf_testing", "--help"], cwd=host, env=env,
                                  capture_output=True, timeout=30)

        self.assertTrue(verify(0)["ok"])
        self.assertEqual(help_command().returncode, 0)
        for name in ("gf_godot_process/__init__.py", "argparse/__init__.py", "argparse.py"):
            with self.subTest(name=name):
                shadow = host / name
                shadow.parent.mkdir(exist_ok=True)
                shadow.write_bytes(b"stale = True\n")
                try:
                    broken = help_command()
                    self.assertNotEqual(broken.returncode, 0)
                    self.assertIn(Path(name).parts[0].split(".")[0].encode(), broken.stderr)
                    report = verify(1)
                    self.assertFalse(report["ok"])
                    self.assertEqual(report["worktree"]["differences"], [{"path": name, "reason": "extra"}])
                finally:
                    shadow.unlink()
        self.assertTrue(verify(0)["ok"])
        self.assertEqual(help_command().returncode, 0)

    def test_host_package_roots_match_on_disk_in_git_and_in_archives(self):
        from build_gf_testing import build

        self.args.archive, _ = build(self.root / "packages")
        self.args.project = host = self.root / "host"
        with ZipFile(self.args.archive) as bundle:
            bundle.extractall(host)
        self.args.sha256 = hashlib.sha256(self.args.archive.read_bytes()).hexdigest()
        lock = install.source(self.args, install.TESTING_HOST)
        self.args.lock.write_text(json.dumps(lock), encoding="utf8")

        def git(*args):
            return subprocess.check_output(["git", "-C", host, "-c", "core.autocrlf=false", *args])

        for name in ("argparse/readme.txt", "namespace/resources/data.json", "gf_testing/__pycache__/case.cpython-312.pyc"):
            (host / name).parent.mkdir(parents=True, exist_ok=True)
            (host / name).write_bytes(b"data")
        git("init", "-q")
        git("add", "-f", ".")
        self.assertTrue(install.verify(self.args)["ok"])
        paths = [Path(name).stem + "/__init__.py" for name in lock["files"] if "/" not in name]
        paths += [
            "argparse/__init__.py", "win/__init__.pyw", "other/__init__.pyc", "native/__init__.abi3.so",
            "namespace/worker.py", "namespace/tools/fast.cp312-win_amd64.pyd", "namespace/worker.pyc",
        ]
        for name in paths:
            (host / name).parent.mkdir(parents=True, exist_ok=True)
            (host / name).write_bytes(b"# stale package\n")
        report = install.verify(self.args)
        self.assertTrue(report["index"]["matches"])
        self.assertEqual({d["path"] for d in report["worktree"]["differences"]}, set(paths))
        git("add", "-f", ".")
        report = install.verify(self.args)
        self.assertEqual(report["worktree"]["differences"], report["index"]["differences"])
        self.assertTrue(report["unstaged"]["matches"])
        git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
            "-c", "commit.gpgsign=false", "commit", "-q", "-m", "fixture")
        with ZipFile(self.args.archive, "a") as bundle:
            for name in paths:
                bundle.write(host / name, name)
        self.args.sha256 = hashlib.sha256(self.args.archive.read_bytes()).hexdigest()
        with self.assertRaisesRegex(ValueError, "unexpected or incomplete testing host"):
            install.source(self.args, install.TESTING_HOST)
        self.assertEqual(set(install.archive_inventory(self.args.archive, self.args.sha256, "")),
                         set(lock["files"]) | set(paths))
        self.args.archive = self.args.sha256 = None
        self.args.repo, self.args.commit = host, git("rev-parse", "HEAD").decode().strip()
        self.assertEqual(set(install.git_inventory(host, "", self.args.commit)), set(lock["files"]) | set(paths))
        with self.assertRaisesRegex(ValueError, "unexpected or incomplete testing host"):
            install.source(self.args, install.TESTING_HOST)

    def test_testing_package_excludes_local_scratch_scripts(self):
        from unittest.mock import patch
        import build_gf_testing as builder
        import shutil
        copy = self.root / "candidate"
        shutil.copytree(builder.PACKAGE, copy)
        (copy / "notes.py").write_text("pass")
        (copy / "addons/gf_testing/debug.gd").write_text("extends Node")
        with patch.object(builder, "PACKAGE", copy):
            core, _ = builder.build(self.root / "output")
        with ZipFile(core) as archive:
            self.assertNotIn("gf_testing/notes.py", archive.namelist())
            self.assertNotIn("addons/gf_testing/debug.gd", archive.namelist())

    def test_unsafe_or_ambiguous_zip(self):
        for name in ("../gf", "addons/gf/con.txt", "addons/gf/LPT\u00b2.txt", "addons/gf/TEST.gd", "C:/temp",
                     "addons/gf/a\\b", "addons/gf/symlink", "addons/gf/test.gd/child"):
            with self.subTest(name=name):
                with ZipFile(self.archive, "w") as stream:
                    stream.writestr("addons/gf/test.gd", b"one\n")
                    info = ZipInfo(name)
                    if name.endswith("/symlink"):
                        info.external_attr = stat.S_IFLNK << 16
                    stream.writestr(info, b"bad")
                if "\\" in name:
                    # ZipInfo normalizes separators while writing on Windows.
                    self.archive.write_bytes(self.archive.read_bytes().replace(b"addons/gf/a/b", name.encode()))
                self.args.sha256 = hashlib.sha256(self.archive.read_bytes()).hexdigest()
                with self.assertRaises(ValueError):
                    self.save()


if __name__ == "__main__":
    unittest.main()
