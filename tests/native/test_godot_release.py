"""Check pinned editor assets and simulator packaging without requiring Xcode."""
import hashlib
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile


ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / ".github/scripts"))
import godot_release as release
import prepare_godot_ios_simulator as simulator
sys.path.pop(0)


class GodotReleaseTests(unittest.TestCase):
    def test_editor_and_template_pins_cover_the_same_release(self):
        action = (ROOT / ".github/actions/setup-godot/action.yml").read_text(encoding="utf-8")
        self.assertIn("    default: " + release.VERSION + "\n", action)
        self.assertIn("    default: " + release.editor_for("linux", "x86_64")[1] + "\n", action)
        for host, machine, tag in (("win32", "AMD64", "win64.exe"), ("linux", "x86_64", "linux.x86_64"),
                                   ("darwin", "arm64", "macos.arm64"), ("darwin", "x86_64", "macos.x86_64")):
            filename, digest = release.editor_for(host, machine)
            self.assertEqual(filename, f"Godot_v{release.VERSION}_{tag}")
            self.assertRegex(digest, r"^[0-9a-f]{64}$")
        with self.assertRaises(ValueError):
            release.editor_for("darwin", "unknown")

    def test_editor_must_match_the_simulator_engine_revision(self):
        with patch.object(release.subprocess, "check_output", return_value="4.8.stable.official.000000000"):
            with self.assertRaisesRegex(ValueError, "revision"):
                release.publish_editor(Path("godot"))

    def test_template_version_is_checked_before_extraction(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / "bad.tpz"
            with zipfile.ZipFile(source, "w") as archive:
                archive.writestr("templates/version.txt", "different")
                archive.writestr("templates/ios.zip", "wrong")
            with patch.object(release, "download", return_value=source):
                with self.assertRaisesRegex(ValueError, "version"):
                    release.install_templates(root, root, ["ios.zip"])
            self.assertEqual(list(root.rglob("ios.zip")), [])


class SimulatorTemplateTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.template = self.root / "original.zip"
        self.output = self.root / "published/ios.zip"
        self.merges = []
        for target, replacement in (
            ("_architectures", lambda path: set(path.read_text().split())),
            ("subprocess.run", self._lipo),
        ):
            mock = patch("prepare_godot_ios_simulator." + target, side_effect=replacement)
            mock.start()
            self.addCleanup(mock.stop)

    def _lipo(self, args, check):
        self.assertTrue(check)
        if "-create" in args:
            self.merges.append(Path(args[4]).name)
            self.assertEqual(Path(args[3]).read_bytes(), b"x86_64")
            Path(args[-1]).write_bytes(b"x86_64 arm64")
        else:
            self.assertEqual(args[3:], ["-verify_arch", "arm64", "x86_64"])
            self.assertEqual(set(Path(args[2]).read_text().split()), {"x86_64", "arm64"})

    def _source(self, missing=(), skip=None):
        with zipfile.ZipFile(self.template, "w") as archive:
            archive.writestr("device/library.a", b"device")
            for member, pair in simulator.MEMBERS.items():
                if pair != skip:
                    archive.writestr(member, "x86_64" if pair in missing else "x86_64 arm64")

    def test_complete_template_skips_all_builds_and_cache_detects_corruption(self):
        self._source()
        self.assertEqual(simulator.missing_profiles(self.template), [])
        simulator.prepare(self.template, self.root, self.output)
        self.assertEqual(self.merges, [])
        simulator.verify_cached(self.output)
        self.output.write_bytes(b"damaged")
        with self.assertRaises(ValueError):
            simulator.verify_cached(self.output)

    def test_only_the_missing_profile_and_member_are_built(self):
        self._source({("release", "libgodot_camera")})
        original = hashlib.sha256(self.template.read_bytes()).digest()
        self.assertEqual(simulator.missing_profiles(self.template), ["release"])
        lib = self.root / "libgodot_camera.ios.template_release.arm64.simulator.a"
        lib.write_bytes(b"arm64")
        simulator.prepare(self.template, self.root, self.output)
        self.assertEqual(self.merges, [lib.name])
        self.assertEqual(hashlib.sha256(self.template.read_bytes()).digest(), original)
        with zipfile.ZipFile(self.output) as result:
            self.assertEqual(result.read("device/library.a"), b"device")
        simulator.verify_cached(self.output)

    def test_bad_inputs_leave_the_previous_template_untouched(self):
        self._source()
        simulator.prepare(self.template, self.root, self.output)
        self._source(skip=("debug", "libgodot"))
        with self.assertRaises(ValueError):
            simulator.prepare(self.template, self.root, self.output)
        self._source(simulator.MEMBERS.values())
        self.assertEqual(simulator.missing_profiles(self.template), ["debug", "release"])
        (self.root / "libgodot.ios.template_debug.arm64.simulator.a").write_bytes(b"x86_64")
        with self.assertRaises(ValueError):
            simulator.prepare(self.template, self.root, self.output)
        simulator.verify_cached(self.output)
