"""Host contract tests independent of the Godot executable and the GUT report parser."""

from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "tools"))
from gf_testing.evidence import discover, encode, read_stream, settle, snapshot, unexpected_diagnostics


class DiagnosticOutputTests(unittest.TestCase):
    def test_one_full_logger_match_consumes_one_rendered_copy(self):
        message = "WARNING: first\nERROR: second\n"
        record = (message + "\n   at: push_warning (engine.cpp:1)\n").encode()
        windows = record.replace(b"\n", b"\r\n").replace(b"   at:", b"     at:")
        self.assertEqual(unexpected_diagnostics([windows], [message]), [])
        self.assertEqual(unexpected_diagnostics([windows, record], [message, message]), [])
        self.assertEqual(unexpected_diagnostics([record, windows], [message]),
                         ["WARNING: first", "ERROR: second"])

    def test_shared_first_line_requires_matching_tail_and_push_origin(self):
        record = b"ERROR: shared\nactual\n   at: push_error (engine.cpp:1)\n"
        for wrong in ("ERROR: shared", "ERROR: shared\nother", "WARNING: shared\nactual"):
            self.assertEqual(unexpected_diagnostics([record], [wrong]), ["ERROR: shared"])
        self.assertEqual(unexpected_diagnostics([record.replace(b"push_error", b"other")],
                                                ["ERROR: shared\nactual"]), ["ERROR: shared"])
        self.assertEqual(unexpected_diagnostics([b"ERROR: shared\n", b"actual\n   at: push_error (engine.cpp:1)\n"],
                                                ["ERROR: shared\nactual"]), ["ERROR: shared"])

    def test_diagnostics_before_and_after_logger_survive_expected_multiline_output(self):
        stream = (b"WARNING: startup\nERROR: first\nsecond\n   at: push_error (engine.cpp:1)\n"
                  b"SCRIPT ERROR: shutdown\n")
        self.assertEqual(unexpected_diagnostics([stream], ["ERROR: first\nsecond"]),
                         ["WARNING: startup", "SCRIPT ERROR: shutdown"])


class TestingProtocolTests(unittest.TestCase):
    def setUp(self):
        self.suite = "tests/test_math.gd"
        self.keys = [f"{self.suite}::test_a", f"{self.suite}::test_b"]
        self.plan = {"run": "run", "suites": {self.suite: ["test_a", "test_b"]},
                     "policy": {"allow_skip": [], "allow_zero": []}}
        self.rows = []
        self.event("discovered", engine="fixture", suites=self.plan["suites"], selected=self.keys)
        for key in self.keys:
            self.event("start", id=key)
            self.event("result", id=key, status="passed", reason="", failures=[], expected=[],
                       clean=True, assertions=1, leaks=[], diagnostics=[], body_ms=0, cleanup_ms=0)
        self.event("end", clean=True, diagnostics=[])

    def event(self, kind, **fields):
        self.rows.append(dict(event=kind, seq=len(self.rows), run="run", plan="digest", schema=1, **fields))

    def evaluate(self):
        return settle(self.plan, "digest", self.rows, self.keys)

    def test_clean_evidence_and_duplicate_are_different(self):
        report = self.evaluate()
        self.assertEqual(report["issues"] + report["policy_errors"], [])
        self.rows[3]["id"] = self.rows[4]["id"] = self.keys[0]
        issues = self.evaluate()["issues"]
        self.assertIn("duplicate: " + self.keys[0], issues)
        self.assertIn("missing: " + self.keys[1], issues)

    def test_passed_cases_require_a_clean_terminal_event(self):
        self.rows[-1].update(clean=False, diagnostics=["disabled during finalization"])
        self.assertIn("worker: disabled during finalization", self.evaluate()["issues"])
        self.rows[-1].update(clean=True)
        self.assertIn("suite cleanup or unhandled diagnostic", self.evaluate()["issues"])
        self.rows.pop()
        self.assertIn("incomplete or extra events", self.evaluate()["issues"])

    def test_discovery_is_local_to_batch_but_checks_all_methods_in_a_selected_script(self):
        self.plan["suites"]["tests/test_private.gd"] = ["test_static"]
        self.rows[0]["suites"] = {self.suite: ["test_a", "test_b"]}
        self.assertEqual(self.evaluate()["issues"], [])
        self.rows[0]["suites"] = self.plan["suites"]
        self.assertIn("runtime discovery differs from plan", self.evaluate()["issues"])

    def test_missing_counts_are_not_zero(self):
        self.rows[2]["assertions"] = 0
        self.assertTrue(self.evaluate()["policy_errors"])
        self.plan["policy"]["allow_zero"].append(self.keys[0])
        self.assertFalse(self.evaluate()["policy_errors"])
        for value in (None, False, -1, 1.25, "1"):
            self.rows[2]["assertions"] = value
            self.assertTrue(self.evaluate()["issues"])

    def test_wrong_run_damaged_rows_and_cleanup_fail_closed(self):
        for changes in ({"seq": False}, {"run": "another"}, {"plan": "old"}, {"clean": False},
                        {"leaks": ["node"]}, {"schema": 2}, {"body_ms": float("nan")},
                        {"diagnostics": ["unexpected"]}, {"expected": ["anything"]}):
            previous = self.rows[2]
            self.rows[2] = dict(previous, **changes)
            self.assertTrue(self.evaluate()["issues"], changes)
            self.rows[2] = previous
        self.rows.pop()
        self.assertTrue(self.evaluate()["issues"])

    def test_truncated_event_preserves_interrupted_identity(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "events"
            path.write_bytes(b"".join(map(encode, self.rows[:4])) + b'{"event":"result"')
            errors = []
            self.rows = read_stream(path, errors)
            self.assertTrue(errors)
            self.assertEqual(self.evaluate()["interrupted"], self.keys[1])
            path.write_bytes(b'{"seq":0,"seq":1}\n')
            with self.assertRaises(ValueError):
                read_stream(path)

    def test_python_discovers_only_explicit_supported_suites(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            suite = root / self.suite
            suite.parent.mkdir()
            suite.write_text("func test_a():\n\tpass\nfunc test_b():\n\tpass\n")
            self.assertEqual(discover(root, snapshot(root), ""), (self.plan["suites"], self.keys))
            self.assertEqual(discover(root, snapshot(root), "test_b")[1], self.keys[1:])
            for text in ("", "func test_a():\nfunc test_a():\n", "class Other:\n\tfunc test_a():\n"):
                suite.write_text(text)
                with self.assertRaises(ValueError):
                    discover(root, snapshot(root), "")


if __name__ == "__main__":
    unittest.main()
