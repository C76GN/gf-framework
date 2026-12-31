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

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools"))

import gf_test_quality as quality
from gf_validation_test_inventory import TestInventoryInputError


class TestQualityTests(unittest.TestCase):
	def test_gut_static_suites_and_balanced_literal_arguments(self):
		source = """extends GutTest
static func test_empty(): pass
func test_check():
	self.assert_true(((true)), "reason")
	assert_false( (
		(false)
	))
	assert_true((true) and flag)
	assert_false(((false) if flag else true))
	assert_true((true == flag))
	assert_false(call(false))
"""
		self.assertCountEqual(quality.findings(source, "test_demo.gd"), [
			quality.Finding("test_empty", "empty-test", 2),
			quality.Finding("test_check", "literal-success", 4),
			quality.Finding("test_check", "literal-success", 5),
		])

	def test_unittest_expr_keyword_obeys_the_same_rule_as_positional_arguments(self):
		source = """def test_checks(self):
	self.assertTrue(msg="reason", expr=True)
	self.assertFalse(expr=False)
	self.assertFalse(expr=condition, msg=False)
	self.assertTrue(expr=False)
	self.assertTrue(condition, msg=True)
"""
		self.assertEqual(quality.findings(source, "test_demo.py"), [
			quality.Finding("test_checks", "literal-success", 2),
			quality.Finding("test_checks", "literal-success", 3),
		])

	def test_only_prs_get_an_implicit_debt_allowance(self):
		for event in ("push", "workflow_dispatch", "release", ""):
			with self.subTest(event=event):
				self.assertIsNone(quality.comparison_ref({"GITHUB_EVENT_NAME": event}))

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

	def test_pass_only_uses_the_same_declarations_as_gut_across_layouts(self):
		for newline in ("\n", "\r\n"):
			for body in (" pass", " pass;", "\n\t# only a placeholder\n\tpass", "\n\tpass; pass"):
				for nested in (False, True):
					with self.subTest(newline=newline, body=body, nested=nested):
						method = '@warning_ignore("unused_parameter") func test_apply(\n\tdata = {"x": Vector2(1, 2)}\n) -> void:' + body
						if nested:
							method = "class TestShop extends GutTest:\n\t" + method.replace("\n", "\n\t")
						method += "\n\nfunc _next(): check()\n"
						qualified = "TestShop.test_apply" if nested else "test_apply"
						self.assertEqual(quality.findings(method.replace("\n", newline), "test_shop.gd"),
							[(qualified, "empty-test", 2 if nested else 1)])

	def test_inherited_test_is_collected_but_delegation_is_not_empty(self):
		source = """class Parent extends GutTest:
	func test_inherited(): pass
class TestChild extends Parent:
	func test_delegates():
		pass
		await _verify()
	func test_platform(): pass; pending("no display")
	func _verify():
		assert_true(true)
	func test_empty(): pass
"""
		self.assertCountEqual(quality.findings(source, "test_child.gd"), [
			("TestChild.test_inherited", "empty-test", 2),
			("TestChild._verify", "literal-success", 9), ("TestChild.test_empty", "empty-test", 10)
		])

	def test_paths_aliases_overrides_and_siblings_use_the_collecting_suite(self):
		source = """extends GutTest
const Suite = preload("res://addons/gut/test.gd")
class TestPath extends "res://addons/gut/test.gd":
	func test_cost(): pass
class Shared extends Suite:
	func test_cost(): pass
class TestFirst extends Shared:
	func test_cost(): assert_eq(4, 2 + 2)
class TestSecond extends Shared:
	func helper(): pass
class TestThird extends TestSecond:
	func helper(): pass
class TestData extends RefCounted:
	func test_cost(): pass
"""
		self.assertCountEqual(quality.findings(source, "test_shop.gd"), [
			("TestPath.test_cost", "empty-test", 4),
			("TestFirst.test_cost", "empty-test", 6),
			("TestSecond.test_cost", "empty-test", 6),
			("TestThird.test_cost", "empty-test", 6),
		])

	def test_top_level_suite_replacement_hides_different_unittest_methods(self):
		source = """import unittest
class Store(unittest.TestCase):
	def testBudget(self): self.fail('budget')
class Store(unittest.TestCase):
	def testBuy(self): self.assertEqual(4, 2 + 2)
"""
		self.assertEqual(quality.findings(source, "test_store.py"), [("Store", "shadowed-test-class", 4)])
		distinct = source.replace("class Store(", "class Prices(", 1)
		self.assertEqual(quality.findings(distinct, "test_store.py"), [])

	def test_git_base_does_not_transfer_existing_debt_between_named_gut_classes(self):
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory).resolve()
			tests = root / "tests/gf_core"
			tests.mkdir(parents=True)
			path = tests / "test_swap.gd"
			template = """extends GutTest
class TestShop extends GutTest:
	func test_apply(): assert_true(%s)

class TestBattle:
	extends GutTest
	func test_apply(): assert_true(%s)
"""
			def git(*args):
				return subprocess.check_output(["git", *args], cwd=root, text=True).strip()

			git("init", "-q")
			path.write_text(template % ("true", "is_inside_tree()"), encoding="utf-8")
			git("add", "tests")
			git("-c", "user.name=GF", "-c", "user.email=gf@example.invalid", "-c", "commit.gpgSign=false",
				"commit", "-qm", "baseline")
			base = git("rev-parse", "HEAD")
			event = root / "event.json"
			event.write_text(json.dumps({"pull_request": {"base": {"sha": base}}}), encoding="utf-8")
			env = {"GITHUB_EVENT_NAME": "pull_request", "GITHUB_EVENT_PATH": str(event)}
			path.write_text("\n" + template % ("true", "is_inside_tree()"), encoding="utf-8")
			self.assertEqual(quality.audit(root, base), 0)
			path.write_text(template % ("is_inside_tree()", "true"), encoding="utf-8")
			from_event = quality.comparison_ref(env)
			for reference in (base, from_event, None):
				output = io.StringIO()
				with contextlib.redirect_stdout(output):
					self.assertEqual(quality.audit(root, reference), 1)
				self.assertIn("test_swap.gd:7: TestBattle.test_apply: literal-success", output.getvalue())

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
			self.assertEqual(quality.comparison_ref(env), "b" * 40)
			event.write_text("{}", encoding="utf-8")
			with self.assertRaises(KeyError):
				quality.comparison_ref(env)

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

	def test_unittest_method_prefix_matches_loader_and_detects_shadowing(self):
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory).resolve()
			tests = root / "tests/gf_core"
			tests.mkdir(parents=True)
			path = tests / "testSave.py"
			subprocess.run(["git", "init", "-q"], cwd=root, check=True)
			base = subprocess.check_output(["git", "write-tree"], cwd=root, text=True).strip()
			for name in ("test", "testSave", "test_save", "test2", "helper"):
				case = type("Save", (unittest.TestCase,), {name: lambda self: None})
				expected = unittest.TestLoader().getTestCaseNames(case)
				source = f"import unittest\nclass Save(unittest.TestCase):\n    def {name}(self): pass\n"
				path.write_text(source, encoding="utf-8")
				for ref in (None, base):
					with self.subTest(name=name, ref=ref), contextlib.redirect_stdout(io.StringIO()):
						self.assertEqual(quality.audit(root, ref), int(bool(expected)))
				if expected:
					path.write_text(source + f"    def {name}(self): self.fail()\n", encoding="utf-8")
					with self.assertRaisesRegex(TestInventoryInputError, "duplicate_test_id"):
						quality.audit(root, base)
			path.write_text("def testing_helper(): pass\n", encoding="utf-8")
			self.assertEqual(quality.audit(root, None), 0)

	def test_visible_gut_override_is_rejected_in_both_audit_modes(self):
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory).resolve()
			tests = root / "tests/gf_core"
			tests.mkdir(parents=True)
			path = tests / "test_price.gd"
			subprocess.run(["git", "init", "-q"], cwd=root, check=True)
			base = subprocess.check_output(["git", "write-tree"], cwd=root, text=True).strip()
			path.write_text(
				"extends GutTest\nclass Base extends GutTest:\n\tfunc test_cost(): fail_test('base')\n"
				"class TestChild extends Base:\n\tfunc test_cost(): assert_eq(4, 2 + 2)\n",
				encoding="utf-8",
			)
			for comparison in (base, None):
				with self.assertRaisesRegex(TestInventoryInputError, "duplicate_test_id"):
					quality.audit(root, comparison)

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
