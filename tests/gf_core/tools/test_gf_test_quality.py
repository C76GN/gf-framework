#!/usr/bin/env python3
"""Exercise test admission using real files and an isolated Git base."""

from __future__ import annotations

import contextlib
import io
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))

import gf_test_quality as quality
from gf_validation_test_inventory import TestInventoryInputError


class TestQualityTests(unittest.TestCase):
	def test_gut_ignores_examples_and_dynamic_conditions_but_sees_utility_functions(self):
		source = '''# assert_false(false)
const CODE = """assert_true(true)
func test_documentation():
	pass
"""
func _check(value):
	assert_true(true if value else false)
	assert_false(false == value)
	assert_eq("assert_true(true)", value)
	self.assert_false(
		false, # no observation
		"looks good"
	)
'''
		self.assertEqual(quality.findings(source, "test_ui.gd"), [("_check", "literal-success", 10)])

	def test_empty_test_does_not_include_delegating_or_pending_tests(self):
		source = """func test_empty() -> void:
	# Placeholder
	pass

func test_delegate():
	await _check()

func test_platform():
	pending("needs a window")
"""
		self.assertEqual(quality.findings(source, "test_a.gd"), [("test_empty", "empty-test", 1)])

	def test_python_scope_uses_real_syntax(self):
		source = '''class Example:
    async def test_missing(self):
        """docstring"""
        pass
    def test_result(self):
        self.assertTrue(success)
        self.assertFalse(False)
        assert True
        other.assertTrue(True)
'''
		self.assertEqual(quality.findings(source, "test_a.py"), [
			("Example.test_missing", "empty-test", 2),
			("Example.test_result", "literal-success", 7),
			("Example.test_result", "literal-success", 8),
		])

	def test_one_existing_occurrence_cannot_hide_another_or_move_between_functions(self):
		old = quality.Finding("test_one", "literal-success", 3)
		second = old._replace(line=8)
		other = old._replace(function="test_two")
		self.assertEqual(quality.new_findings([old._replace(line=6), second, other], [old]), [second, other])

	def test_pull_request_checkout_uses_the_event_base_even_when_head_already_contains_the_change(self):
		with tempfile.TemporaryDirectory() as directory:
			event = Path(directory, "event.json")
			event.write_text(json.dumps({"pull_request": {"base": {"sha": "b" * 40}}}), encoding="utf-8")
			env = {"GITHUB_EVENT_NAME": "pull_request", "GITHUB_EVENT_PATH": str(event)}
			with mock.patch.object(quality.os, "environ", env):
				self.assertEqual(quality.comparison_ref(), "b" * 40)
				event.write_text("{}", encoding="utf-8")
				with self.assertRaises(KeyError):
					quality.comparison_ref()

	def test_git_base_accepts_repair_and_rejects_committed_regression_and_new_file(self):
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory).resolve()
			tests = root / "tests/gf_core"
			tests.mkdir(parents=True)

			def git(*args):
				return subprocess.check_output(["git", *args], cwd=root, text=True).strip()

			def commit():
				git("add", "tests")
				git("-c", "user.name=GF", "-c", "user.email=gf@example.invalid",
					"-c", "commit.gpgSign=false", "commit", "-qm", "fixture")
				return git("rev-parse", "HEAD")

			git("init", "-q")
			path = tests / "test_old.gd"
			path.write_text("extends GutTest\nfunc test_order():\n\tassert_true(true)\n", encoding="utf-8")
			base = commit()
			output = io.StringIO()
			with contextlib.redirect_stdout(output):
				self.assertEqual(quality.audit(root, base), 0)
				self.assertEqual(quality.audit(root, None), 1)
				path.write_text("extends GutTest\nfunc test_order():\n\tassert_true(ready)\n", encoding="utf-8")
				fixed = commit()
				self.assertEqual(quality.audit(root, base), 0)
				path.write_text("extends GutTest\nfunc test_order():\n\tassert_true(true)\n", encoding="utf-8")
				commit()
				self.assertEqual(quality.audit(root, fixed), 1)
				(tests / "test_new.py").write_text("def test_new(): pass\n", encoding="utf-8")
				self.assertEqual(quality.audit(root, base), 1)
			self.assertIn("test_new.py:1", output.getvalue())
			self.assertIn("test_old.gd:3", output.getvalue())

	def test_shadowed_python_test_is_not_counted_as_two_cases(self):
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory).resolve()
			tests = root / "tests/gf_core"
			tests.mkdir(parents=True)
			(tests / "test_new.py").write_text("def test_new(): assert ok\n" * 2, encoding="utf-8")
			with self.assertRaisesRegex(TestInventoryInputError, "duplicate_test_id"):
				quality.audit(root, None)


if __name__ == "__main__":
	unittest.main()
