#!/usr/bin/env python3
"""验证项目侧 AI 工具从契约、快照到 CLI 和 MCP 的可观察行为，以及写入项目的边界。"""

from __future__ import annotations

import copy
import contextlib
import hashlib
import io
import json
import os
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from typing import Any
from unittest import mock


ROOT = Path(__file__).resolve().parents[4]
ADDON_ROOT = ROOT / "addons/gf/tools/ai_developer"
TOOLS_ROOT = ROOT / "tools"
FIXTURE_PATH = Path(__file__).with_name("fixtures") / "evaluation_cases.json"
ISSUE_96_FIXTURE_ROOT = Path(__file__).with_name("fixtures") / "issue_96"
ISSUE_96_CONTRACT_FIXTURE_PATH = ISSUE_96_FIXTURE_ROOT / "project_contract_v3.json"
ISSUE_96_ANALYSIS_FIXTURE_PATH = ISSUE_96_FIXTURE_ROOT / "module_dependency_analysis_v6.json"
ISSUE_121_FIXTURE_ROOT = Path(__file__).with_name("fixtures") / "issue_121"
ISSUE_121_CONTRACT_FIXTURE_PATH = ISSUE_121_FIXTURE_ROOT / "project_contract_v4.json"
ISSUE_121_ANALYSIS_FIXTURE_PATH = ISSUE_121_FIXTURE_ROOT / "api_package_policy_analysis_v7.json"
ISSUE_122_FIXTURE_ROOT = Path(__file__).with_name("fixtures") / "issue_122"
ISSUE_122_CONTRACT_FIXTURE_PATH = ISSUE_122_FIXTURE_ROOT / "project_contract_v5.json"
ISSUE_122_ANALYSIS_FIXTURE_PATH = ISSUE_122_FIXTURE_ROOT / "documentation_reference_analysis_v8.json"
sys.path.insert(0, str(ADDON_ROOT))
sys.path.insert(0, str(TOOLS_ROOT))

from gf_ai import adapters, api_policy, api_references, catalog, cli, context_bundle, contract as contract_module, dependencies, documentation, feedback, mcp, migration, paths, schema, snapshot  # noqa: E402
from gf_ai.constants import (  # noqa: E402
	ARTIFACT_POLICY_PATH,
	CONTRACT_SCHEMA_VERSION,
	DEFAULT_CONTRACT_PATH,
	PROJECT_ARTIFACT_PATHS,
	SCHEMA_ROOT,
	SNAPSHOT_SCHEMA_VERSION,
	TOOL_VERSION,
)
from gf_ai.contract import initialize_contract, load_contract, validate_contract_data  # noqa: E402
from gf_ai.paths import read_json_object, resolve_project_path  # noqa: E402
from gf_ai.schema import validate_schema_definition, validate_schema_file  # noqa: E402
import build_gf_ai_developer_kit  # noqa: E402
from gdscript_api_parser import scan_gdscript_structure  # noqa: E402
from gf_maintenance import create_directory_link_fixture  # noqa: E402
from gf_review_hotspots import analyze_source  # noqa: E402


def _legacy_package_policy(data: dict[str, Any]) -> None:
	"""Build historical fixtures explicitly; production never accepts mixed schemas."""
	framework = data["framework"]
	presence = framework.pop("package_presence")
	usage = framework.pop("package_usage")
	framework["required_packages"] = presence["required"]
	framework["optional_packages"] = [item for item in usage["allowed"] if item not in presence["required"]]
	framework["forbidden_packages"] = sorted(set(presence["forbidden"]) | set(usage["forbidden"]))


class GFAIValidationPerformanceTests(unittest.TestCase):
	def test_json_unicode_scalar_validation_preserves_boundary_and_nested_rejections(self):
		for value in ("\ud800", "\udfff", "prefix\ud900suffix", "\ud83d\ude00"):
			for document in ({"nested": [value]}, {value: "value"}):
				with self.subTest(document=repr(document)), self.assertRaises(ValueError):
					paths._validate_json_unicode_scalars(document)
			for document in ({"nested": [value]}, {value: "value"}):
				if value == "\ud83d\ude00":
					continue  # JSON 会把合法的一对代理项解码为一个 Unicode 标量。
				with self.subTest(json=repr(document)), self.assertRaises(ValueError):
					paths.strict_json_loads(json.dumps(document))
		valid = {"text": "\ud7ff\ue000\U0001f600中文"}
		self.assertEqual(paths.strict_json_loads(json.dumps(valid)), valid)
		self.assertEqual(paths.strict_json_loads('"\\ud83d\\ude00"'), "\U0001f600")

	@unittest.skipUnless(os.name == "nt", "Windows native identity checks")
	def test_windows_identity_queries_reuse_abi_but_never_cache_observations(self):
		import msvcrt
		binding = build_gf_ai_developer_kit._windows_file_information_api
		binding.cache_clear()
		self.addCleanup(binding.cache_clear)
		api, _structure = binding()
		with tempfile.TemporaryDirectory() as temporary:
			path = Path(temporary) / "file.txt"
			path.write_bytes(b"fixture")
			with path.open("rb") as source:
				handle = msvcrt.get_osfhandle(source.fileno())
				with mock.patch.object(api, "GetFileInformationByHandle", wraps=api.GetFileInformationByHandle) as information:
					with mock.patch.object(api, "GetFinalPathNameByHandleW", wraps=api.GetFinalPathNameByHandleW) as final_path:
						for _index in range(2):
							self.assertTrue(build_gf_ai_developer_kit._windows_handle_matches_path(handle, path, expect_directory=False))
						self.assertFalse(build_gf_ai_developer_kit._windows_handle_matches_path(handle, path.with_name("other.txt"), expect_directory=False))
						self.assertFalse(build_gf_ai_developer_kit._windows_handle_matches_path(handle, path, expect_directory=True))
						self.assertEqual(information.call_count, 4)
						self.assertEqual(final_path.call_count, 3)
			self.assertFalse(build_gf_ai_developer_kit._windows_handle_matches_path(handle, path, expect_directory=False))
			self.assertEqual(binding.cache_info().misses, 1)

	@unittest.skipUnless(os.name == "nt", "Windows native identity checks")
	def test_windows_path_representations_preserve_native_identity_rejections(self):
		api, _structure = build_gf_ai_developer_kit._windows_file_information_api()
		cases = (
			("drive", True, 0x10, "\\\\?\\C:\\owned\\child", "c:/owned/child", None, True, 1),
			("unc", True, 0x10, "\\\\?\\UNC\\host\\share\\child", "\\\\host\\share\\child", None, True, 1),
			("mixed_dots", True, 0x10, "\\\\?\\C:\\owned\\.\\child\\", "c:/owned/child/", None, True, 1),
			("different_path", True, 0x10, "\\\\?\\C:\\owned\\child", "c:/owned/other", None, False, 1),
			("information_failure", False, 0x10, "unused", "c:/owned/child", None, False, 0),
			("reparse", True, 0x410, "unused", "c:/owned/child", None, False, 0),
			("wrong_kind", True, 0, "unused", "c:/owned/child", None, False, 0),
			("path_failure", True, 0x10, "", "c:/owned/child", 0, False, 1),
			("path_capacity", True, 0x10, "unused", "c:/owned/child", 32768, False, 1),
		)
		for name, information_ok, attributes, final_raw, expected, length, accepted, path_calls in cases:
			def information(_handle, pointer):
				pointer._obj.dwFileAttributes = attributes
				return information_ok

			def final_path(_handle, buffer, _capacity, _flags):
				buffer.value = final_raw
				return len(final_raw) if length is None else length

			for path in (expected, Path(expected)):
				with self.subTest(case=name, representation=type(path).__name__), mock.patch.object(
					api, "GetFileInformationByHandle", side_effect=information,
				) as information_query, mock.patch.object(
					api, "GetFinalPathNameByHandleW", side_effect=final_path,
				) as path_query:
					self.assertEqual(
						build_gf_ai_developer_kit._windows_handle_matches_path(
							123, path, expect_directory=True,
						),
						accepted,
					)
					self.assertEqual(information_query.call_count, 1)
					self.assertEqual(path_query.call_count, path_calls)

	@unittest.skipUnless(os.name == "nt", "Windows native identity checks")
	def test_windows_owned_copy_rechecks_registered_sibling_before_writing(self):
		with tempfile.TemporaryDirectory(prefix="gf-ai-sibling-identity-") as temporary:
			root = Path(temporary)
			sibling = root / "sibling"
			active = root / "active"
			with build_gf_ai_developer_kit._private_owned_root(root):
				binding = build_gf_ai_developer_kit._validated_private_root_for(root)
				binding.ensure_directory(sibling)
				binding.ensure_directory(active)
				sibling_handle = binding._windows_directories[
					build_gf_ai_developer_kit._windows_path_key(sibling)
				]
				api, _structure = build_gf_ai_developer_kit._windows_file_information_api()
				real_final_path = api.GetFinalPathNameByHandleW
				observed_sibling: list[int] = []

				def drifted_final_path(handle, buffer, capacity, flags):
					if handle.value == sibling_handle:
						observed_sibling.append(handle.value)
						buffer.value = str(root / "changed-sibling")
						return len(buffer.value)
					return real_final_path(handle, buffer, capacity, flags)

				with mock.patch.object(
					api, "GetFinalPathNameByHandleW", side_effect=drifted_final_path,
				), self.assertRaisesRegex(ValueError, "identity changed"):
					build_gf_ai_developer_kit._write_owned_target_bytes(
						active / "payload.bin", b"ordinary", root,
					)
				self.assertTrue(observed_sibling)
				self.assertFalse((active / "payload.bin").exists())
				binding.verify()


class GFAIDeveloperKitTest(unittest.TestCase):
	def setUp(self) -> None:
		self._temporary = tempfile.TemporaryDirectory(prefix="gf-ai-kit-test-")
		self.project_root = Path(self._temporary.name)
		(self.project_root / "project.godot").write_text(
			'[application]\nconfig/name="GF AI Test"\nconfig/features=PackedStringArray("4.5")\n',
			encoding="utf-8",
		)
		framework_version = catalog.catalog_framework_version()
		(self.project_root / "addons/gf").mkdir(parents=True)
		plugin_source = f'[plugin]\nname="GF"\nversion="{framework_version}"\n'
		plugin_path = self.project_root / "addons/gf/plugin.cfg"
		plugin_path.write_text(plugin_source, encoding="utf-8")
		plugin_payload = plugin_source.encode("utf-8")
		(self.project_root / ".gf").mkdir()
		(self.project_root / ".gf/packages.lock.json").write_text(
			json.dumps({
				"schema_version": 1,
				"framework_version": framework_version,
				"installed": {
					"gf.kernel": {
						"version": framework_version,
						"kind": "kernel",
						"reason": ["bundled"],
						"required_by": [],
						"paths": ["addons/gf/plugin.cfg"],
						"archive": "gf.kernel.zip",
						"sha256": "0" * 64,
						"files": ["addons/gf/plugin.cfg"],
						"file_metadata": {
							"addons/gf/plugin.cfg": {
								"sha256": hashlib.sha256(plugin_payload).hexdigest(),
								"size_bytes": len(plugin_payload),
							},
						},
					},
				},
			}),
			encoding="utf-8",
		)
		result = initialize_contract(self.project_root)
		self.assertTrue(result["ok"], result)
		# 大部分用例需要已审阅的架构要求，初始化本身另有不带这项预设的测试。
		fixture_contract = result["contract"]
		fixture_contract["framework"]["capability_requirements"] = [{
			"id": "architecture", "decision_state": "confirmed", "owner": "project",
			"recipes": ["composition-root"],
			"acceptance": ["Project services have explicit composition and lifetime owners."], "notes": "",
		}]
		(self.project_root / DEFAULT_CONTRACT_PATH).write_text(json.dumps(fixture_contract), encoding="utf-8")

	def tearDown(self) -> None:
		self._temporary.cleanup()

	def test_initial_contract_does_not_confirm_unreviewed_architecture(self) -> None:
		fresh_project = self.project_root / "fresh_project"
		fresh_project.mkdir()
		result = initialize_contract(fresh_project)
		self.assertTrue(result["created"])
		self.assertEqual(result["contract"]["framework"]["capability_requirements"], [])
		selected = result["contract"]
		selected["framework"]["capability_requirements"] = [{
			"id": "architecture", "decision_state": "confirmed", "owner": "project",
			"recipes": ["composition-root"], "acceptance": ["Project owns service lifetime."], "notes": "Reviewed by project.",
		}]
		selected_path = fresh_project / DEFAULT_CONTRACT_PATH
		selected_path.write_text(json.dumps(selected), encoding="utf-8")
		before = selected_path.read_bytes()
		repeated = initialize_contract(fresh_project)
		self.assertFalse(repeated["created"])
		self.assertEqual(selected_path.read_bytes(), before)
		self.assertEqual(repeated["contract"]["framework"]["capability_requirements"], selected["framework"]["capability_requirements"])

	def test_recipe_readiness_requires_observed_dependency_payload(self) -> None:
		readiness = catalog.recipe_package_readiness(["platform-storage-adapter"], {"gf.kernel", "gf.extension.save"})
		self.assertFalse(readiness["satisfied"])
		self.assertEqual(readiness["missing_all_of"], ["gf.standard.storage"])
		self.assertNotIn("gf.standard.storage", readiness["available_packages"])
		complete = catalog.recipe_package_readiness(["platform-storage-adapter"], {"gf.kernel", "gf.extension.save", "gf.standard.storage"})
		self.assertTrue(complete["satisfied"])

	def test_snapshot_preserves_file_created_or_replaced_during_scan(self) -> None:
		output_relative = ".gf/concurrent_snapshot.json"
		output = self.project_root / output_relative
		original_build = snapshot.build_snapshot
		for initial_snapshot in (False, True):
			with self.subTest(initial_snapshot=initial_snapshot):
				if initial_snapshot:
					paths.atomic_write_json(output, original_build(self.project_root))
				user_data = b'{"project_owned": "edited during scan"}\n'

				def edit_during_build(*args: Any, **kwargs: Any) -> dict[str, Any]:
					result = original_build(*args, **kwargs)
					output.write_bytes(user_data)
					return result

				with mock.patch.object(snapshot, "build_snapshot", side_effect=edit_during_build):
					with self.assertRaisesRegex(ValueError, "changed"):
						snapshot.write_snapshot(self.project_root, output_relative_path=output_relative)
				self.assertEqual(output.read_bytes(), user_data)

	def _load_platform_adapter_profile(self) -> dict[str, Any]:
		profile_path = (
			build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT
			/ "compatibility_profile.json"
		)
		return json.loads(profile_path.read_text(encoding="utf-8"))

	def _validate_platform_adapter_profile(
		self,
		profile: dict[str, Any],
	) -> list[str]:
		with tempfile.TemporaryDirectory(prefix="gf-ai-native-profile-case-") as temporary:
			copied_template_root = Path(temporary) / "platform"
			shutil.copytree(
				build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT,
				copied_template_root,
			)
			(copied_template_root / "compatibility_profile.json").write_text(
				json.dumps(profile, ensure_ascii=False, indent=2) + "\n",
				encoding="utf-8",
			)
			return build_gf_ai_developer_kit.validate_platform_adapter_templates(
				copied_template_root
			)

	def _top_level_gdscript_function_code(self, source: str, name: str) -> str:
		"""Extract structural code without relying on neighboring declaration order."""
		structural_lines, _starts_in_multiline = scan_gdscript_structure(source.splitlines())
		report = analyze_source(source, "storage_backend.gd.txt")
		self.assertEqual(report["status"], "complete", report["issues"])
		matches = [
			row for row in report["functions"]
			if row["name"] == name
			and structural_lines[row["start_line"] - 1] == (
				structural_lines[row["start_line"] - 1].lstrip(" \t")
			)
		]
		self.assertEqual(len(matches), 1, f"Expected one top-level function: {name}")
		function = matches[0]
		return "\n".join(structural_lines[function["start_line"] - 1:function["end_line"]])

	def test_package_presence_and_usage_are_independent_closed_axes(self) -> None:
		path = self.project_root / DEFAULT_CONTRACT_PATH
		data = json.loads(path.read_text(encoding="utf-8"))
		data["schema_version"] = 7
		framework = data["framework"]
		for field in ("required_packages", "optional_packages", "forbidden_packages"):
			framework.pop(field, None)
		framework["package_presence"] = {"required": ["gf.kernel"], "forbidden": []}
		framework["package_usage"] = {"allowed": ["gf.kernel"], "forbidden": ["gf.tool.project_layout"]}
		self.assertFalse([issue for issue in validate_contract_data(data, self.project_root) if issue["severity"] == "error"])
		path.write_text(json.dumps(data), encoding="utf-8")
		package_report = catalog.installed_package_report(self.project_root)
		package_report["packages"].append("gf.tool.project_layout")
		with mock.patch.object(catalog, "installed_package_report", return_value=package_report):
			report = snapshot.build_snapshot(self.project_root)
		self.assertNotIn("forbidden_payload_present", {issue["code"] for issue in report["drift"]["issues"]})
		(self.project_root / "main.gd").write_text("extends Node\nvar value := GFProjectLayoutAnalyzer.new()\n", encoding="utf-8")
		analysis = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))
		self.assertEqual(analysis["observations"][0]["policy"], "forbidden")
		framework["package_presence"]["forbidden"] = ["gf.tool.project_layout"]
		path.write_text(json.dumps(data), encoding="utf-8")
		with mock.patch.object(catalog, "installed_package_report", return_value=package_report):
			report = snapshot.build_snapshot(self.project_root)
		self.assertIn("forbidden_payload_present", {issue["code"] for issue in report["drift"]["issues"]})
		framework["package_usage"]["allowed"].append("gf.tool.project_layout")
		issues = validate_contract_data(data, self.project_root)
		self.assertIn("package_usage_overlap", {issue["code"] for issue in issues})
		self.assertTrue(any(issue["path"].startswith("$.framework.package_usage") for issue in issues))

	def test_v5_migration_preserves_both_old_forbidden_meanings(self) -> None:
		path = self.project_root / DEFAULT_CONTRACT_PATH
		legacy = json.loads(path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 5
		framework = legacy["framework"]
		framework.pop("package_presence", None)
		framework.pop("package_usage", None)
		framework.update(required_packages=["gf.kernel"], optional_packages=["gf.standard.settings"], forbidden_packages=["gf.tool.project_layout"])
		path.write_text(json.dumps(legacy), encoding="utf-8")
		original = path.read_bytes()
		self.assertTrue(load_contract(self.project_root)["migration_required"])
		plan = migration.plan_contract_migration(self.project_root)
		self.assertEqual(plan["status"], "ready", plan)
		self.assertEqual(plan["candidate"]["framework"]["package_presence"], {"required": ["gf.kernel"], "forbidden": ["gf.tool.project_layout"]})
		self.assertEqual(plan["candidate"]["framework"]["package_usage"], {"allowed": ["gf.kernel", "gf.standard.settings"], "forbidden": ["gf.tool.project_layout"]})
		self.assertEqual(plan["candidate"]["decisions"], legacy["decisions"])
		self.assertEqual(path.read_bytes(), original)

	def test_package_axes_reject_mixed_legacy_unknown_and_overlapping_fields(self) -> None:
		path = self.project_root / DEFAULT_CONTRACT_PATH
		base = json.loads(path.read_text(encoding="utf-8"))
		for axis, positive in (("package_presence", "required"), ("package_usage", "allowed")):
			for kind in ("unknown", "duplicate", "overlap"):
				with self.subTest(axis=axis, kind=kind):
					candidate = copy.deepcopy(base)
					policy = candidate["framework"][axis]
					if kind == "unknown":
						policy["unexpected"] = []
					elif kind == "duplicate":
						policy[positive].append("gf.kernel")
					else:
						policy["forbidden"] = ["gf.kernel"]
					issues = validate_contract_data(candidate, self.project_root)
					self.assertTrue(any(issue["severity"] == "error" and issue["path"].startswith("$.framework." + axis) for issue in issues))
		for field in ("required_packages", "optional_packages", "forbidden_packages"):
			candidate = copy.deepcopy(base)
			candidate["framework"][field] = []
			self.assertTrue(any(issue["code"] == "unknown_field" and issue["path"] == "$.framework." + field for issue in validate_contract_data(candidate, self.project_root)))

	def test_v5_migration_rejects_predeclared_axes_and_invalid_legacy_lists(self) -> None:
		path = self.project_root / DEFAULT_CONTRACT_PATH
		base = json.loads(path.read_text(encoding="utf-8"))
		_legacy_package_policy(base)
		base["schema_version"] = 5
		for field, value in (
			("package_presence", {"required": ["gf.kernel"], "forbidden": []}),
			("package_usage", {"allowed": ["gf.kernel"], "forbidden": []}),
			("required_packages", ["gf.kernel", "gf.kernel"]),
			("optional_packages", ["gf.kernel"]),
			("forbidden_packages", ["gf.kernel"]),
			("optional_packages", [{}]),
		):
			with self.subTest(field=field, value=value):
				legacy = copy.deepcopy(base)
				legacy["framework"][field] = value
				path.write_text(json.dumps(legacy), encoding="utf-8")
				before = path.read_bytes()
				plan = migration.plan_contract_migration(self.project_root)
				self.assertEqual(plan["status"], "blocked")
				self.assertIn("invalid_legacy_package_policy", {issue["code"] for issue in plan["issues"]})
				self.assertEqual(path.read_bytes(), before)

	def test_artifact_policy_is_shared_and_contract_defaults_to_project_state_root(self) -> None:
		policy = json.loads(ARTIFACT_POLICY_PATH.read_text(encoding="utf-8"))

		self.assertEqual(policy["paths"], PROJECT_ARTIFACT_PATHS)
		self.assertEqual(DEFAULT_CONTRACT_PATH, ".gf/project_contract.json")
		self.assertTrue((self.project_root / DEFAULT_CONTRACT_PATH).is_file())
		self.assertFalse((self.project_root / "gf_project_contract.json").exists())

	def test_prerequisite_invalid_contract_keeps_evidence_without_policy_cascades(self) -> None:
		contract_path = self.project_root / DEFAULT_CONTRACT_PATH
		original = json.loads(contract_path.read_text(encoding="utf-8"))
		(self.project_root / "observed.gd").write_text(
			"extends Node\nvar known := GFArchitecture.new()\nvar outside := GFProjectLayoutAnalyzer.new()\n",
			encoding="utf-8",
		)
		for case in ("long_rule", "unknown_field", "unknown_package", "duplicate_check"):
			with self.subTest(case=case):
				candidate = copy.deepcopy(original)
				if case == "long_rule":
					candidate["architecture"]["global_rules"] = ["x" * 401]
				elif case == "unknown_field":
					candidate["unexpected"] = True
				elif case == "unknown_package":
					candidate["framework"]["package_presence"]["required"] = ["gf.unknown"]
				else:
					candidate["verification"]["checks"] *= 2
				contract_path.write_text(json.dumps(candidate), encoding="utf-8")
				report = snapshot.project_context(self.project_root)
				analysis = report["snapshot"]["project"]["api_package_policy_analysis"]
				self.assertFalse(report["ok"])
				self.assertEqual(analysis["status"], "contract_invalid")
				self.assertEqual(analysis["actionable_count"], 0)
				self.assertEqual(analysis["actionable_observations"], [])
				self.assertEqual(analysis["observation_count"], 2)
				self.assertEqual({item["policy"] for item in analysis["observations"]}, {"unclassified"})
				self.assertEqual({item["source_domain"] for item in analysis["observations"]}, {"unknown"})
				codes = {item["code"] for item in report["snapshot"]["drift"]["issues"]}
				self.assertNotIn("undeclared_gf_api_package_reference", codes)
				self.assertNotIn("api_package_policy_analysis_incomplete", codes)
				self.assertNotIn("documentation_reference_analysis_incomplete", codes)
				self.assertEqual(validate_schema_file(report["snapshot"], SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_prerequisite_context_consumes_one_captured_contract_generation(self) -> None:
		captured = load_contract(self.project_root)
		contract_path = self.project_root / DEFAULT_CONTRACT_PATH
		def capture_then_change(*_args: object) -> dict[str, Any]:
			contract_path.write_text('{"changed": true}', encoding="utf-8")
			return captured
		with mock.patch.object(snapshot, "load_contract", side_effect=capture_then_change) as loader:
			report = snapshot.project_context(self.project_root)
		self.assertEqual(loader.call_count, 1)
		self.assertTrue(report["contract"]["ok"])
		self.assertTrue(report["snapshot"]["contract"]["valid"])
		self.assertEqual(report["contract"]["sha256"], report["snapshot"]["contract"]["sha256"])

	def test_validation_transports_consume_one_contract_generation(self) -> None:
		contract_path = self.project_root / DEFAULT_CONTRACT_PATH
		original = contract_path.read_bytes()
		expected = snapshot.project_context(self.project_root)
		read_json = contract_module.read_json_object
		for transport in ("cli", "mcp"):
			with self.subTest(transport=transport):
				contract_path.write_bytes(original)
				reads: list[str] = []
				def capture_then_change(path: Path, **kwargs: Any) -> dict[str, Any]:
					data = read_json(path, **kwargs)
					if path == contract_path:
						reads.append(str(path))
						contract_path.write_text('{"changed": true}', encoding="utf-8")
					return data
				with mock.patch.object(contract_module, "read_json_object", side_effect=capture_then_change):
					if transport == "cli":
						output = io.StringIO()
						with contextlib.redirect_stdout(output):
							cli.main(["validate", "--project-root", str(self.project_root)])
						result = json.loads(output.getvalue())
					else:
						response = mcp.handle_message({
							"jsonrpc": "2.0", "id": 1, "method": "tools/call",
							"params": {"name": "gf_contract_validate", "arguments": {"project_root": str(self.project_root)}},
						})
						result = response["result"]["structuredContent"]
				self.assertEqual(len(reads), 1)
				self.assertEqual(result["contract"], expected["contract"])
				self.assertEqual(result["drift"], expected["snapshot"]["drift"])
				self.assertEqual(result["ok"], expected["ok"])

	def test_prerequisite_unreadable_or_missing_contract_does_not_invent_policy(self) -> None:
		contract_path = self.project_root / DEFAULT_CONTRACT_PATH
		(self.project_root / "observed.gd").write_text(
			"extends Node\nvar value := GFProjectLayoutAnalyzer.new()\n", encoding="utf-8",
		)
		for raw in (b"{", b"\xff", None):
			with self.subTest(raw=raw):
				if raw is None:
					contract_path.unlink()
				else:
					contract_path.write_bytes(raw)
				report = snapshot.project_context(self.project_root)
				analysis = report["snapshot"]["project"]["api_package_policy_analysis"]
				self.assertFalse(report["ok"])
				self.assertEqual(analysis["status"], "contract_invalid")
				self.assertEqual(analysis["actionable_count"], 0)
				self.assertEqual(analysis["observations"][0]["policy"], "unclassified")
				self.assertEqual(analysis["observations"][0]["source_domain"], "unknown")
				self.assertEqual(report["snapshot"]["framework"]["capability_readiness"], [])
				self.assertEqual(validate_schema_file(report["snapshot"], SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_inspection_projections_do_not_share_mutable_data(self) -> None:
		inspection = snapshot.inspect_project(self.project_root)
		expected = inspection.validation_result()
		contract = inspection.contract_result()
		contract["contract"]["framework"].clear()
		observed = inspection.snapshot_result()
		observed["drift"]["issues"].append({"code": "caller_edit"})
		result = inspection.validation_result()
		result["contract"]["issues"].append({"code": "another_edit"})
		self.assertEqual(inspection.validation_result(), expected)
		self.assertEqual(inspection.contract_result()["sha256"], inspection.snapshot_result()["contract"]["sha256"])

	def test_prerequisite_partial_keeps_verified_real_policy_violation(self) -> None:
		(self.project_root / "a.gd").write_text(
			"extends Node\nvar value := GFProjectLayoutAnalyzer.new()\n", encoding="utf-8",
		)
		(self.project_root / "z.gd").write_text("extends Node\n", encoding="utf-8")
		with mock.patch.object(snapshot, "_MAX_PROJECT_SCRIPTS", 1):
			report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["api_package_policy_analysis"]
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["actionable_count"], 1)
		self.assertEqual(analysis["actionable_observations"][0]["source_path"], "res://a.gd")
		codes = {item["code"] for item in report["drift"]["issues"]}
		self.assertIn("undeclared_gf_api_package_reference", codes)
		self.assertIn("api_package_policy_analysis_incomplete", codes)

	def test_prerequisite_catalog_invalid_retains_only_unclassified_lexical_evidence(self) -> None:
		(self.project_root / "observed.gd").write_text(
			"extends Node\nvar value := GFProjectLayoutAnalyzer.new()\n", encoding="utf-8",
		)
		index = copy.deepcopy(catalog.load_api_index())
		index["source_digest"] = "0" * 64
		analysis = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root), api_index=index)
		self.assertEqual(analysis["status"], "catalog_invalid")
		self.assertEqual(analysis["actionable_count"], 0)
		self.assertEqual(analysis["observations"], [])
		self.assertEqual(analysis["advisory_count"], 1)
		self.assertEqual(analysis["advisories"][0]["reason"], "unclassified_identifier")
		(self.project_root / "addons/gf/plugin.cfg").write_text('[plugin]\nversion="99.0.0"\n', encoding="utf-8")
		analysis = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))
		self.assertEqual(analysis["status"], "catalog_invalid")
		self.assertEqual(analysis["actionable_count"], 0)

	def test_prerequisite_invalid_package_state_does_not_infer_package_absence(self) -> None:
		(self.project_root / ".gf/packages.lock.json").write_text('{"invalid": true}', encoding="utf-8")
		(self.project_root / "observed.gd").write_text(
			"extends Node\nvar value := GFProjectLayoutAnalyzer.new()\n", encoding="utf-8",
		)
		report = snapshot.build_snapshot(self.project_root)
		self.assertFalse(report["framework"]["package_state"]["valid"])
		self.assertEqual(report["framework"]["capability_readiness"], [])
		codes = {item["code"] for item in report["drift"]["issues"]}
		self.assertIn("package_state_invalid", codes)
		self.assertNotIn("required_package_missing", codes)
		self.assertNotIn("required_capability_unavailable", codes)
		self.assertIn("undeclared_gf_api_package_reference", codes)

	def test_verification_capacity_is_flat_finite_and_reports_actual_limit(self) -> None:
		base = load_contract(self.project_root)["contract"]
		check = base["verification"]["checks"][0]
		for count in (1, 80, 81, 128, 256, 257):
			with self.subTest(count=count):
				candidate = copy.deepcopy(base)
				candidate["verification"]["checks"] = [
					{**copy.deepcopy(check), "id": f"check_{index}"} for index in range(count)
				]
				issues = validate_contract_data(candidate, self.project_root)
				self.assertEqual(any(item["severity"] == "error" for item in issues), count == 257)
				if count == 257:
					issue = next(item for item in issues if item["code"] == "max_items")
					self.assertEqual(issue["path"], "$.verification.checks")
					self.assertIn("actual=257", issue["message"])
					self.assertIn("limit=256", issue["message"])
		candidate["verification"]["checks"][0]["group"] = "hidden"
		self.assertTrue(any(item["code"] == "max_items" for item in validate_contract_data(candidate, self.project_root)))
		candidate["verification"]["checks"] = candidate["verification"]["checks"][:256]
		self.assertTrue(any(item["code"] == "unknown_field" for item in validate_contract_data(candidate, self.project_root)))

	def test_verification_total_argv_exact_limit_and_plus_one(self) -> None:
		base = load_contract(self.project_root)["contract"]
		check = base["verification"]["checks"][0]
		base["verification"]["checks"] = [
			{**copy.deepcopy(check), "id": f"check_{index}", "argv": ["x"] * 64}
			for index in range(64)
		]
		self.assertFalse(any(item["severity"] == "error" for item in validate_contract_data(base, self.project_root)))
		base["verification"]["checks"].append({**copy.deepcopy(check), "id": "one_more", "argv": ["x"]})
		issues = validate_contract_data(base, self.project_root)
		issue = next(item for item in issues if item["code"] == "verification_argv_limit")
		self.assertIn("actual=4097", issue["message"])
		self.assertIn("limit=4096", issue["message"])

	def test_verification_compact_utf8_byte_budget_exact_limit_and_plus_one(self) -> None:
		base = load_contract(self.project_root)["contract"]
		check = base["verification"]["checks"][0]
		base["verification"]["checks"] = [
			{**copy.deepcopy(check), "id": f"check_{index}", "argv": ["界" * 80] * 64}
			for index in range(16)
		]
		remaining = contract_module.MAX_VERIFICATION_BYTES - len(paths.canonical_json_bytes(base["verification"]))
		self.assertGreater(remaining, 0)
		for descriptor in base["verification"]["checks"]:
			for index, argument in enumerate(descriptor["argv"]):
				added = min(remaining, 300 - len(argument))
				descriptor["argv"][index] += "x" * added
				remaining -= added
		self.assertEqual(remaining, 0)
		self.assertEqual(len(paths.canonical_json_bytes(base["verification"])), 256 * 1024)
		self.assertFalse(any(item["severity"] == "error" for item in validate_contract_data(base, self.project_root)))
		base["verification"]["checks"][-1]["argv"][-1] += "x"
		issue = next(item for item in validate_contract_data(base, self.project_root) if item["code"] == "verification_bytes_limit")
		self.assertIn("actual=262145", issue["message"])
		self.assertIn("limit=262144", issue["message"])

	def test_contract_structure_work_and_issue_limits_fail_closed(self) -> None:
		base = load_contract(self.project_root)["contract"]
		deep: Any = None
		for _ in range(34):
			deep = [deep]
		base["unexpected"] = deep
		issues = validate_contract_data(base, self.project_root)
		self.assertEqual(issues[-1]["code"], "validation_depth_limit")
		base["unexpected"] = [0] * 50_001
		self.assertEqual(validate_contract_data(base, self.project_root)[-1]["code"], "validation_node_limit")
		base.pop("unexpected")
		with mock.patch.object(contract_module, "CONTRACT_VALIDATION_LIMITS", schema.ValidationLimits(max_work_steps=10)):
			self.assertEqual(validate_contract_data(base, self.project_root)[-1]["code"], "validation_work_limit")
		for index in range(100):
			base[f"unknown_{index}"] = True
		issues = validate_contract_data(base, self.project_root)
		self.assertEqual(len(issues), 100)
		self.assertEqual(issues[-1]["code"], "validation_issue_limit")
		self.assertTrue(all(item["severity"] == "error" for item in issues))

	def test_contract_rule_limit_remains_400_with_actionable_guidance(self) -> None:
		base = load_contract(self.project_root)["contract"]
		base["architecture"]["global_rules"] = ["x" * 400]
		self.assertFalse(any(item["severity"] == "error" for item in validate_contract_data(base, self.project_root)))
		base["architecture"]["global_rules"] = ["x" * 401]
		issue = next(item for item in validate_contract_data(base, self.project_root) if item["code"] == "max_length")
		self.assertIn("actual=401", issue["message"])
		self.assertIn("limit=400", issue["message"])
		self.assertIn("project document", issue["message"])

	def test_contract_physical_byte_limit_remains_one_mib(self) -> None:
		contract_path = self.project_root / DEFAULT_CONTRACT_PATH
		raw = contract_path.read_bytes()
		exact = raw + b" " * (contract_module.MAX_CONTRACT_BYTES - len(raw))
		contract_path.write_bytes(exact)
		self.assertTrue(load_contract(self.project_root)["ok"])
		contract_path.write_bytes(exact + b" ")
		result = load_contract(self.project_root)
		self.assertFalse(result["ok"])
		self.assertEqual(result["issues"][0]["code"], "invalid_contract_json")
		self.assertIn("actual=1048577", result["issues"][0]["message"])
		self.assertIn("limit=1048576", result["issues"][0]["message"])

	def test_schema_bounded_equality_and_overlong_arrays_do_not_hide_failures(self) -> None:
		limits = schema.ValidationLimits(max_work_steps=30)
		shape = {"type": "array", "uniqueItems": True, "items": {"type": "object"}}
		value = [{"value": index} for index in range(10)]
		self.assertEqual(schema.validate_schema(value, shape, limits=limits)[-1]["code"], "validation_work_limit")
		self.assertEqual(schema.validate_schema([1, True], {"type": "array", "uniqueItems": True}), [])
		self.assertTrue(any(item["code"] == "duplicate_item" for item in schema.validate_schema([1, 1.0], {"type": "array", "uniqueItems": True})))
		issues = schema.validate_schema([{}] * 257, {"type": "array", "maxItems": 256, "items": {"type": "integer"}}, limits=schema.ValidationLimits())
		self.assertEqual([item["code"] for item in issues], ["max_items"])

	def test_contract_rejects_unknown_fields_and_path_escape(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["project"]["accidental_convention"] = True
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		result = load_contract(self.project_root)

		self.assertFalse(result["ok"])
		self.assertTrue(any("accidental_convention" in item["path"] for item in result["issues"]))
		with self.assertRaises(ValueError):
			resolve_project_path(self.project_root, "../outside.json")

	def test_strict_json_rejects_duplicate_non_finite_and_parser_recursion(self) -> None:
		path = self.project_root / "strict.json"
		path.write_text('{"value": 1, "value": 2}', encoding="utf-8")
		with self.assertRaisesRegex(ValueError, "Duplicate JSON object key"):
			read_json_object(path)
		path.write_text('{"value": NaN}', encoding="utf-8")
		with self.assertRaisesRegex(ValueError, "Non-finite JSON number"):
			read_json_object(path)
		path.write_text('{"value": 1}', encoding="utf-8")
		with mock.patch.object(
			paths.json,
			"loads",
			side_effect=RecursionError("maximum JSON nesting exceeded"),
		):
			with self.assertRaisesRegex(ValueError, "JSON file is unreadable"):
				read_json_object(path)

	def test_schema_definition_rejects_keywords_the_validator_does_not_implement(self) -> None:
		issues = validate_schema_definition({"type": "string", "format": "uri"})

		self.assertEqual(issues[0]["code"], "unsupported_schema_keyword")

	def test_contract_rejects_unknown_packages_and_module_cycles(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["package_usage"]["allowed"] = list(dict.fromkeys(contract["framework"]["package_presence"]["required"] + ["gf.standard.not_real"]))
		contract["architecture"]["modules"] = [
			{
				"id": "first",
				"responsibility": "First module",
				"roots": ["res://first"],
				"allowed_dependencies": ["second"],
				"forbidden_dependencies": [],
				"ownership": "project",
			},
			{
				"id": "second",
				"responsibility": "Second module",
				"roots": ["res://second"],
				"allowed_dependencies": ["first"],
				"forbidden_dependencies": [],
				"ownership": "project",
			},
		]
		contract_path.write_text(json.dumps(contract), encoding="utf-8")

		result = load_contract(self.project_root)
		codes = {item["code"] for item in result["issues"]}

		self.assertFalse(result["ok"])
		self.assertIn("unknown_package", codes)
		self.assertIn("module_dependency_cycle", codes)

	def test_contract_requires_capability_package_owner_and_advertised_recipe(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["capability_requirements"].append({
			"id": "storage-save",
			"decision_state": "confirmed",
			"owner": "missing_owner",
			"recipes": ["ui-screen-flow"],
			"acceptance": [],
			"notes": "",
		})
		contract_path.write_text(json.dumps(contract), encoding="utf-8")

		result = load_contract(self.project_root)
		codes = {item["code"] for item in result["issues"]}

		self.assertFalse(result["ok"])
		self.assertIn("unknown_capability_owner", codes)
		self.assertIn("capability_package_not_required", codes)
		self.assertIn("capability_recipe_mismatch", codes)

	def test_contract_migration_is_dry_run_first_hash_bound_and_atomic(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		current = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy = dict(current)
		legacy["schema_version"] = 1
		_legacy_package_policy(legacy)
		legacy["architecture"] = dict(current["architecture"])
		legacy["architecture"].pop("path_roles")
		legacy["architecture"].pop("source_domains")
		legacy["architecture"].pop("documentation_roots")
		legacy["framework"] = dict(current["framework"])
		legacy["framework"]["required_capabilities"] = [
			item["id"] for item in current["framework"]["capability_requirements"]
		]
		del legacy["framework"]["capability_requirements"]
		contract_path.write_text(json.dumps(legacy, ensure_ascii=False), encoding="utf-8")
		original_bytes = contract_path.read_bytes()

		loaded = load_contract(self.project_root)
		plan = migration.plan_contract_migration(self.project_root)

		self.assertFalse(loaded["ok"])
		self.assertTrue(loaded["migration_required"])
		self.assertEqual(loaded["schema_version"], 1)
		self.assertIn("contract_migration_required", {item["code"] for item in loaded["issues"]})
		self.assertTrue(plan["ok"], plan)
		self.assertEqual(plan["status"], "ready")
		self.assertEqual(plan["source"]["schema_version"], 1)
		self.assertEqual(plan["target"]["schema_version"], CONTRACT_SCHEMA_VERSION)
		self.assertEqual(plan["candidate"]["schema_version"], CONTRACT_SCHEMA_VERSION)
		self.assertIn("capability_requirements", plan["candidate"]["framework"])
		self.assertNotIn("required_capabilities", plan["candidate"]["framework"])
		self.assertEqual(contract_path.read_bytes(), original_bytes)

		stale = migration.apply_contract_migration(self.project_root, "0" * 64)
		self.assertFalse(stale["ok"])
		self.assertEqual(stale["issues"][0]["code"], "migration_plan_changed")
		self.assertEqual(contract_path.read_bytes(), original_bytes)
		approval_required = migration.apply_contract_migration(self.project_root, plan["plan_sha256"])
		self.assertFalse(approval_required["ok"])
		self.assertEqual(approval_required["issues"][0]["code"], "human_approval_required")
		self.assertEqual(contract_path.read_bytes(), original_bytes)

		applied = migration.apply_contract_migration(
			self.project_root,
			plan["plan_sha256"],
			human_approved=True,
		)
		self.assertTrue(applied["ok"], applied)
		self.assertEqual(applied["status"], "applied")
		migrated_contract = json.loads(contract_path.read_text(encoding="utf-8"))
		self.assertEqual(migrated_contract["schema_version"], CONTRACT_SCHEMA_VERSION)
		self.assertEqual(
			migrated_contract["framework"]["capability_requirements"][0]["decision_state"],
			"pending_review",
		)
		self.assertTrue(load_contract(self.project_root)["ok"])
		migrated_snapshot = snapshot.build_snapshot(self.project_root)
		self.assertFalse(migrated_snapshot["drift"]["ok"])
		self.assertIn(
			"capability_requirement_pending_review",
			{item["code"] for item in migrated_snapshot["drift"]["issues"]},
		)
		self.assertEqual(migration.plan_contract_migration(self.project_root)["status"], "up_to_date")

	def test_contract_and_migration_reject_a_linked_contract_path(self) -> None:
		real_root = self.project_root / "contract-real"
		real_root.mkdir()
		(real_root / "project_contract.json").write_bytes(
			(self.project_root / ".gf/project_contract.json").read_bytes()
		)
		linked_root = self.project_root / "contract-link"
		create_directory_link_fixture(real_root, linked_root)

		loaded = load_contract(self.project_root, "contract-link/project_contract.json")
		plan = migration.plan_contract_migration(self.project_root, "contract-link/project_contract.json")

		self.assertFalse(loaded["ok"])
		self.assertIn("unsafe_contract_path", {item["code"] for item in loaded["issues"]})
		self.assertFalse(plan["ok"])
		self.assertEqual(plan["issues"][0]["code"], "unsafe_contract_path")

	def test_issue_96_contract_v2_migration_initializes_closed_path_roles(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		legacy = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 2
		_legacy_package_policy(legacy)
		legacy["architecture"].pop("path_roles")
		legacy["architecture"].pop("source_domains")
		legacy["architecture"].pop("documentation_roots")
		contract_path.write_text(json.dumps(legacy, ensure_ascii=False), encoding="utf-8")
		original_bytes = contract_path.read_bytes()

		loaded = load_contract(self.project_root)
		plan = migration.plan_contract_migration(self.project_root)

		self.assertFalse(loaded["ok"])
		self.assertTrue(loaded["migration_required"])
		self.assertTrue(loaded["migration_available"])
		self.assertEqual(loaded["schema_version"], 2)
		self.assertTrue(plan["ok"], plan)
		self.assertEqual(plan["status"], "ready")
		self.assertEqual(plan["migration_id"], "project-contract-v2-to-v7")
		self.assertEqual(
			[item["code"] for item in plan["changes"]],
			[
				"path_roles_initialized",
				"source_domains_initialized",
				"declare_source_domain_roots",
				"documentation_roots_initialized",
				"declare_documentation_roots",
				"package_policy_axes_separated",
				"module_gf_api_opt_in",
			],
		)
		self.assertEqual(plan["candidate"]["architecture"]["path_roles"], [])
		self.assertEqual(plan["candidate"]["architecture"]["source_domains"], [])
		self.assertEqual(plan["candidate"]["architecture"]["documentation_roots"], [])
		self.assertEqual(contract_path.read_bytes(), original_bytes)

		applied = migration.apply_contract_migration(
			self.project_root,
			plan["plan_sha256"],
			human_approved=True,
		)

		self.assertTrue(applied["ok"], applied)
		migrated_contract = json.loads(contract_path.read_text(encoding="utf-8"))
		self.assertEqual(migrated_contract["schema_version"], 7)
		self.assertEqual(migrated_contract["architecture"]["path_roles"], [])
		self.assertEqual(migrated_contract["architecture"]["source_domains"], [])
		self.assertEqual(migrated_contract["architecture"]["documentation_roots"], [])
		self.assertTrue(load_contract(self.project_root)["ok"])

	def test_issue_96_contract_migration_rejects_legacy_path_roles_without_writing(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		legacy = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 2
		_legacy_package_policy(legacy)
		legacy["architecture"].pop("source_domains")
		legacy["architecture"].pop("documentation_roots")
		legacy["architecture"]["path_roles"] = [{
			"path": "res://config/local.override.json",
			"role": "optional_input",
		}]
		contract_path.write_text(json.dumps(legacy, ensure_ascii=False), encoding="utf-8")
		original_bytes = contract_path.read_bytes()

		plan = migration.plan_contract_migration(self.project_root)
		blocked_apply = migration.apply_contract_migration(
			self.project_root,
			"0" * 64,
			human_approved=True,
		)

		expected_issue = {
			"severity": "error",
			"code": "invalid_legacy_path_roles",
			"path": "$.architecture.path_roles",
			"message": "Legacy contract schemas must not predeclare schema v3 path_roles.",
		}
		self.assertFalse(plan["ok"])
		self.assertEqual(plan["status"], "blocked")
		self.assertEqual(plan["issues"], [expected_issue])
		self.assertFalse(blocked_apply["ok"])
		self.assertEqual(blocked_apply["issues"], [expected_issue])
		self.assertEqual(contract_path.read_bytes(), original_bytes)

	def test_contract_migration_rejects_invalid_or_unsupported_sources_without_writing(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		legacy = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 1
		_legacy_package_policy(legacy)
		legacy["architecture"].pop("path_roles")
		legacy["architecture"].pop("source_domains")
		legacy["architecture"].pop("documentation_roots")
		legacy["framework"]["required_capabilities"] = ["architecture", "architecture"]
		del legacy["framework"]["capability_requirements"]
		contract_path.write_text(json.dumps(legacy), encoding="utf-8")
		legacy_bytes = contract_path.read_bytes()

		invalid = migration.plan_contract_migration(self.project_root)
		blocked_apply = migration.apply_contract_migration(self.project_root, "0" * 64)

		self.assertFalse(invalid["ok"])
		self.assertEqual(invalid["issues"][0]["code"], "duplicate_legacy_capability")
		self.assertFalse(blocked_apply["ok"])
		self.assertEqual(contract_path.read_bytes(), legacy_bytes)

		legacy["schema_version"] = CONTRACT_SCHEMA_VERSION + 1
		contract_path.write_text(json.dumps(legacy), encoding="utf-8")
		future_bytes = contract_path.read_bytes()
		unsupported = migration.plan_contract_migration(self.project_root)

		self.assertFalse(unsupported["ok"])
		self.assertEqual(unsupported["issues"][0]["code"], "unsupported_contract_migration")
		self.assertEqual(contract_path.read_bytes(), future_bytes)

	def test_contract_migration_plan_binds_the_reviewed_target(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		legacy = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 1
		_legacy_package_policy(legacy)
		legacy["architecture"].pop("path_roles")
		legacy["architecture"].pop("source_domains")
		legacy["architecture"].pop("documentation_roots")
		legacy["framework"]["required_capabilities"] = [
			item["id"] for item in legacy["framework"].pop("capability_requirements")
		]
		contract_path.write_text(json.dumps(legacy), encoding="utf-8")
		original_bytes = contract_path.read_bytes()
		plan = migration.plan_contract_migration(self.project_root)
		real_migrate = migration._migrate_v1_to_v2

		def changed_migration(source: dict[str, object]) -> tuple[dict[str, object], list[dict[str, str]]]:
			candidate, issues = real_migrate(source)
			candidate["project"]["summary"] = "A different but schema-valid migration target."
			return candidate, issues

		with mock.patch.object(migration, "_migrate_v1_to_v2", side_effect=changed_migration):
			blocked = migration.apply_contract_migration(self.project_root, plan["plan_sha256"])

		self.assertFalse(blocked["ok"])
		self.assertEqual(blocked["issues"][0]["code"], "migration_plan_changed")
		self.assertEqual(contract_path.read_bytes(), original_bytes)

	def test_contract_migration_plan_binds_the_contract_path(self) -> None:
		current = json.loads((self.project_root / ".gf/project_contract.json").read_text(encoding="utf-8"))
		current["schema_version"] = 1
		_legacy_package_policy(current)
		current["architecture"].pop("path_roles")
		current["architecture"].pop("source_domains")
		current["architecture"].pop("documentation_roots")
		current["framework"]["required_capabilities"] = [
			item["id"] for item in current["framework"].pop("capability_requirements")
		]
		for name in ("first.json", "second.json"):
			(self.project_root / ".gf" / name).write_text(json.dumps(current), encoding="utf-8")
		plan = migration.plan_contract_migration(self.project_root, ".gf/first.json")

		blocked = migration.apply_contract_migration(
			self.project_root,
			plan["plan_sha256"],
			".gf/second.json",
			human_approved=True,
		)

		self.assertFalse(blocked["ok"])
		self.assertEqual(blocked["issues"][0]["code"], "migration_plan_changed")
		self.assertEqual(json.loads((self.project_root / ".gf/second.json").read_text(encoding="utf-8"))["schema_version"], 1)

	def test_contract_migration_validates_current_contract_and_rejects_apply_without_pending_plan(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["project"]["summary"] = ""
		contract_path.write_text(json.dumps(contract), encoding="utf-8")

		invalid_current = migration.plan_contract_migration(self.project_root)
		invalid_authorization = migration.apply_contract_migration(self.project_root, "not-a-hash")

		self.assertFalse(invalid_current["ok"])
		self.assertEqual(invalid_current["issues"][0]["code"], "min_length")
		self.assertFalse(invalid_authorization["ok"])
		self.assertEqual(invalid_authorization["issues"][0]["code"], "invalid_expected_plan_sha256")

		contract["project"]["summary"] = "Valid current contract."
		contract_path.write_text(json.dumps(contract), encoding="utf-8")
		no_pending = migration.apply_contract_migration(self.project_root, "0" * 64)

		self.assertFalse(no_pending["ok"])
		self.assertEqual(no_pending["issues"][0]["code"], "no_pending_contract_migration")

	def test_atomic_compare_exchange_rejects_a_changed_source_and_reparse_parent(self) -> None:
		path = self.project_root / ".gf/compare.json"
		path.write_text('{"value": 1}', encoding="utf-8")
		expected_sha256 = paths.sha256_json({"value": 1})
		with mock.patch.object(
			paths,
			"_json_sha256_at_path",
			side_effect=[expected_sha256, paths.sha256_json({"value": 2})],
		):
			with self.assertRaisesRegex(paths.CompareExchangeError, "changed during compare-exchange"):
				paths.atomic_compare_exchange_json(path, expected_sha256, {"value": 3})

		real_root = self.project_root / "write-real"
		real_root.mkdir()
		linked_root = self.project_root / "write-link"
		create_directory_link_fixture(real_root, linked_root)
		with self.assertRaisesRegex(ValueError, "linked or reparsed"):
			paths.atomic_write_json(linked_root / "blocked.json", {"blocked": True})

	def test_cli_contract_migration_round_trip_uses_reviewed_hash(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		legacy = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 1
		_legacy_package_policy(legacy)
		legacy["architecture"].pop("path_roles")
		legacy["architecture"].pop("source_domains")
		legacy["architecture"].pop("documentation_roots")
		legacy["framework"]["required_capabilities"] = [
			item["id"] for item in legacy["framework"].pop("capability_requirements")
		]
		contract_path.write_text(json.dumps(legacy), encoding="utf-8")
		cli = ADDON_ROOT / "gf_ai_project.py"

		planned = subprocess.run(
			[sys.executable, str(cli), "contract-migration-plan", "--project-root", str(self.project_root)],
			capture_output=True,
			text=True,
			encoding="utf-8",
			timeout=30,
			check=False,
		)
		plan = json.loads(planned.stdout)
		self.assertEqual(planned.returncode, 0, planned.stderr)
		self.assertEqual(plan["status"], "ready")

		applied = subprocess.run(
			[
				sys.executable,
				str(cli),
				"contract-migrate",
				"--project-root",
				str(self.project_root),
				"--expected-plan-sha256",
				plan["plan_sha256"],
			],
			capture_output=True,
			text=True,
			encoding="utf-8",
			timeout=30,
			check=False,
		)

		blocked = json.loads(applied.stdout)
		self.assertEqual(applied.returncode, 1, applied.stderr)
		self.assertEqual(blocked["issues"][0]["code"], "interactive_approval_required")
		self.assertEqual(json.loads(contract_path.read_text(encoding="utf-8"))["schema_version"], 1)
		core_applied = migration.apply_contract_migration(
			self.project_root,
			plan["plan_sha256"],
			human_approved=True,
		)
		self.assertTrue(core_applied["ok"], core_applied)
		self.assertEqual(json.loads(contract_path.read_text(encoding="utf-8"))["schema_version"], CONTRACT_SCHEMA_VERSION)

	def test_context_bundle_plan_and_export_are_content_bound_and_schema_valid(self) -> None:
		(self.project_root / "scripts").mkdir()
		(self.project_root / "scripts/player.gd").write_bytes("extends Node\nvar icon := \"🧭\"\n".encode("utf-8"))
		project_source = (self.project_root / "project.godot").read_text(encoding="utf-8")
		(self.project_root / "project.godot").write_text(
			project_source + '\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n',
			encoding="utf-8",
		)

		plan = context_bundle.plan_context_bundle(
			self.project_root,
			["scripts/player.gd"],
			["rendering/renderer/rendering_method"],
		)

		self.assertTrue(plan["ok"], plan)
		self.assertEqual(plan["generator_version"], TOOL_VERSION)
		self.assertNotIn("content", plan["files"][0])
		self.assertNotIn("serialized_value", plan["settings"][0])
		self.assertEqual(plan, context_bundle.plan_context_bundle(
			self.project_root,
			["scripts/player.gd"],
			["rendering/renderer/rendering_method"],
		))
		exported = context_bundle.export_context_bundle(
			self.project_root,
			["scripts/player.gd"],
			["rendering/renderer/rendering_method"],
			plan["plan_sha256"],
			human_approved=True,
		)
		self.assertTrue(exported["ok"], exported)
		bundle_path = self.project_root / exported["output"]
		bundle = json.loads(bundle_path.read_text(encoding="utf-8"))
		self.assertEqual(bundle["files"][0]["content"], "extends Node\nvar icon := \"🧭\"\n")
		self.assertEqual(bundle["settings"][0]["serialized_value"], '"gl_compatibility"')
		self.assertTrue(bundle["untrusted_content"])
		self.assertEqual(
			validate_schema_file(bundle, ADDON_ROOT / "schemas/editor_context_bundle.schema.json"),
			[],
		)

	def test_context_bundle_captures_complete_multiline_project_setting(self) -> None:
		project_source = (self.project_root / "project.godot").read_text(encoding="utf-8")
		(self.project_root / "project.godot").write_text(
			project_source
			+ (
				"\n[debug]\n"
				"gdscript/warnings/directory_rules={\n"
				'"res://addons/gf": 1,\n'
				'"res://addons/gut": 0,\n'
				'"marker": "};#"\n'
				"}\n"
			),
			encoding="utf-8",
		)
		setting_name = "debug/gdscript/warnings/directory_rules"
		plan = context_bundle.plan_context_bundle(self.project_root, [], [setting_name])

		exported = context_bundle.export_context_bundle(
			self.project_root,
			[],
			[setting_name],
			plan["plan_sha256"],
			human_approved=True,
		)
		bundle = json.loads((self.project_root / exported["output"]).read_text(encoding="utf-8"))

		self.assertEqual(
			bundle["settings"][0]["serialized_value"],
			'{\n"res://addons/gf": 1,\n"res://addons/gut": 0,\n"marker": "};#"\n}',
		)

	def test_context_bundle_excludes_setting_comments_from_export_and_plan_hash(self) -> None:
		project_source = (self.project_root / "project.godot").read_text(encoding="utf-8")
		setting_source = (
			"\n[debug]\n"
			"commented={ ; opening comment\n"
			'"literal": "#; keep", ; inline comment\n'
			"# comment-only line\n"
			'"value": 1 # hash comment\n'
			"} ; closing comment\n"
		)
		(self.project_root / "project.godot").write_text(
			project_source + setting_source,
			encoding="utf-8",
		)
		setting_name = "debug/commented"
		first_plan = context_bundle.plan_context_bundle(self.project_root, [], [setting_name])

		(self.project_root / "project.godot").write_text(
			project_source
			+ setting_source.replace("opening comment", "changed opening comment")
			.replace("inline comment", "changed inline comment")
			.replace("comment-only line", "changed comment-only line")
			.replace("hash comment", "changed hash comment")
			.replace("closing comment", "changed closing comment"),
			encoding="utf-8",
		)
		second_plan = context_bundle.plan_context_bundle(self.project_root, [], [setting_name])
		self.assertEqual(first_plan["plan_sha256"], second_plan["plan_sha256"])
		exported = context_bundle.export_context_bundle(
			self.project_root,
			[],
			[setting_name],
			first_plan["plan_sha256"],
			human_approved=True,
		)
		self.assertTrue(exported["ok"], exported)
		bundle = json.loads((self.project_root / exported["output"]).read_text(encoding="utf-8"))

		self.assertEqual(
			bundle["settings"][0]["serialized_value"],
			'{\n"literal": "#; keep",\n"value": 1\n}',
		)

	def test_context_bundle_rejects_incomplete_project_setting(self) -> None:
		project_source = (self.project_root / "project.godot").read_text(encoding="utf-8")
		(self.project_root / "project.godot").write_text(
			project_source + '\n[debug]\nbroken={\n"value": 1\n',
			encoding="utf-8",
		)

		with self.assertRaisesRegex(ValueError, "setting value is incomplete"):
			context_bundle.plan_context_bundle(self.project_root, [], ["debug/broken"])

	def test_context_bundle_refuses_stale_unsafe_binary_and_self_inputs(self) -> None:
		(self.project_root / "selected.txt").write_text("before", encoding="utf-8")
		plan = context_bundle.plan_context_bundle(self.project_root, ["selected.txt"], [])
		(self.project_root / "selected.txt").write_text("after", encoding="utf-8")

		stale = context_bundle.export_context_bundle(
			self.project_root,
			["selected.txt"],
			[],
			plan["plan_sha256"],
			human_approved=True,
		)

		self.assertFalse(stale["ok"])
		self.assertEqual(stale["status"], "stale")
		self.assertFalse((self.project_root / ".gf/ai/context" / f"{plan['plan_sha256']}.json").exists())
		(self.project_root / "binary.dat").write_bytes(b"\xff\x00")
		with self.assertRaisesRegex(ValueError, "valid UTF-8"):
			context_bundle.plan_context_bundle(self.project_root, ["binary.dat"], [])
		with self.assertRaisesRegex(ValueError, "unsafe or non-portable"):
			context_bundle.plan_context_bundle(self.project_root, ["../outside.txt"], [])
		with self.assertRaisesRegex(ValueError, "output files cannot be selected"):
			context_bundle.plan_context_bundle(
				self.project_root,
				[".gf/ai/context/already.json"],
				[],
			)
		with self.assertRaisesRegex(ValueError, "output files cannot be selected"):
			context_bundle.plan_context_bundle(
				self.project_root,
				[".GF/AI/CONTEXT/already.json"],
				[],
			)

	def test_context_bundle_rejects_case_collisions_missing_settings_and_links(self) -> None:
		(self.project_root / "Case.txt").write_text("case", encoding="utf-8")
		with self.assertRaisesRegex(ValueError, "case-colliding"):
			context_bundle.plan_context_bundle(self.project_root, ["Case.txt", "case.txt"], [])
		with self.assertRaisesRegex(ValueError, "were not found"):
			context_bundle.plan_context_bundle(self.project_root, [], ["application/missing"])
		real_root = self.project_root / "context-real"
		real_root.mkdir()
		(real_root / "linked.txt").write_text("linked", encoding="utf-8")
		linked_root = self.project_root / "context-link"
		create_directory_link_fixture(real_root, linked_root)
		with self.assertRaisesRegex(ValueError, "filesystem link"):
			context_bundle.plan_context_bundle(self.project_root, ["context-link/linked.txt"], [])

	def test_context_bundle_cli_requires_the_exact_interactive_phrase(self) -> None:
		plan_sha256 = "b" * 64
		plan = {"plan_sha256": plan_sha256, "files": [], "settings": [], "total_bytes": 0}
		with (
			mock.patch("sys.stdin.isatty", return_value=True),
			mock.patch("sys.stdout.isatty", return_value=True),
			mock.patch("builtins.input", return_value=f"EXPORT {plan_sha256}"),
			mock.patch("sys.stderr", io.StringIO()),
		):
			self.assertTrue(cli._confirm_context_export(plan, plan_sha256))
		with (
			mock.patch("sys.stdin.isatty", return_value=True),
			mock.patch("sys.stdout.isatty", return_value=True),
			mock.patch("builtins.input", return_value=plan_sha256),
			mock.patch("sys.stderr", io.StringIO()),
		):
			self.assertFalse(cli._confirm_context_export(plan, plan_sha256))

	def test_cli_contract_migrate_rejects_when_contract_is_current(self) -> None:
		cli = ADDON_ROOT / "gf_ai_project.py"

		completed = subprocess.run(
			[
				sys.executable,
				str(cli),
				"contract-migrate",
				"--project-root",
				str(self.project_root),
				"--expected-plan-sha256",
				"0" * 64,
			],
			capture_output=True,
			text=True,
			encoding="utf-8",
			timeout=30,
			check=False,
		)

		result = json.loads(completed.stdout)
		self.assertEqual(completed.returncode, 1, completed.stderr)
		self.assertFalse(result["ok"])
		self.assertEqual(result["issues"][0]["code"], "no_pending_contract_migration")

	def test_cli_contract_migration_requires_the_exact_interactive_phrase(self) -> None:
		plan_sha256 = "a" * 64
		plan = {"plan_sha256": plan_sha256, "candidate": {"schema_version": CONTRACT_SCHEMA_VERSION}}
		with (
			mock.patch("sys.stdin.isatty", return_value=True),
			mock.patch("sys.stdout.isatty", return_value=True),
			mock.patch("builtins.input", return_value=f"MIGRATE {plan_sha256}"),
			mock.patch("sys.stderr", io.StringIO()),
		):
			self.assertTrue(cli._confirm_contract_migration(plan, plan_sha256))
		with (
			mock.patch("sys.stdin.isatty", return_value=True),
			mock.patch("sys.stdout.isatty", return_value=True),
			mock.patch("builtins.input", return_value=plan_sha256),
			mock.patch("sys.stderr", io.StringIO()),
		):
			self.assertFalse(cli._confirm_contract_migration(plan, plan_sha256))

	def test_contract_rejects_ambiguous_component_ids_and_ownership_roots(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["modules"] = [
			{
				"id": "platform",
				"responsibility": "Project platform facade",
				"roots": ["res://features"],
				"allowed_dependencies": [],
				"forbidden_dependencies": [],
				"ownership": "project",
			},
			{
				"id": "ui",
				"responsibility": "Project UI",
				"roots": ["res://features/ui"],
				"allowed_dependencies": [],
				"forbidden_dependencies": [],
				"ownership": "project",
			},
		]
		contract["framework"]["adapter_boundaries"] = [
			{
				"id": "platform",
				"provider": "example",
				"project_root": "res://adapters/example",
				"responsibility": "External provider integration",
			}
		]
		contract_path.write_text(json.dumps(contract), encoding="utf-8")

		result = load_contract(self.project_root)
		codes = {item["code"] for item in result["issues"]}

		self.assertFalse(result["ok"])
		self.assertIn("ambiguous_component_id", codes)
		self.assertIn("ownership_root_overlap", codes)

	def test_contract_rejects_unsafe_paths_and_legacy_shell_commands(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["verification"]["required_paths"] = ["../outside.txt"]
		contract_path.write_text(json.dumps(contract), encoding="utf-8")

		unsafe = load_contract(self.project_root)
		self.assertIn("unsafe_project_path", {item["code"] for item in unsafe["issues"]})

		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["verification"] = {
			"commands": ["godot --headless --editor --quit"],
			"required_paths": ["project.godot"],
		}
		contract_path.write_text(json.dumps(contract), encoding="utf-8")
		legacy = load_contract(self.project_root)

		self.assertFalse(legacy["ok"])
		self.assertTrue(any(item["path"] == "$.verification.commands" for item in legacy["issues"]))

	def test_snapshot_reports_declared_and_observed_drift(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["package_presence"]["required"].append("gf.standard.storage")
		contract["architecture"]["modules"] = [
			{
				"id": "gameplay",
				"responsibility": "Project gameplay",
				"roots": ["res://features/gameplay"],
				"allowed_dependencies": [],
				"forbidden_dependencies": [],
				"ownership": "project",
			}
		]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		report = snapshot.build_snapshot(self.project_root)
		codes = {item["code"] for item in report["drift"]["issues"]}

		self.assertFalse(report["drift"]["ok"])
		self.assertIn("required_package_missing", codes)
		self.assertIn("declared_module_root_missing", codes)
		self.assertEqual(
			validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_snapshot_reports_versioned_capability_readiness_without_inferring_intent(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["package_presence"]["required"].append("gf.extension.save")
		contract["framework"]["capability_requirements"].append({
			"id": "storage-save",
			"decision_state": "confirmed",
			"owner": "project",
			"recipes": ["save-profile"],
			"acceptance": ["Interrupted writes preserve the previous committed generation."],
			"notes": "",
		})
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		report = snapshot.build_snapshot(self.project_root)
		readiness = {item["id"]: item for item in report["framework"]["capability_readiness"]}

		self.assertEqual(report["schema_version"], SNAPSHOT_SCHEMA_VERSION)
		self.assertEqual(report["generator_version"], TOOL_VERSION)
		self.assertEqual(report["contract"]["schema_version"], CONTRACT_SCHEMA_VERSION)
		self.assertFalse(report["contract"]["migration_required"])
		self.assertEqual(readiness["architecture"]["status"], "available_unobserved")
		self.assertEqual(readiness["storage-save"]["status"], "unavailable")
		self.assertEqual(readiness["storage-save"]["owner"], "project")
		self.assertEqual(readiness["storage-save"]["recipes"], ["save-profile"])
		self.assertEqual(readiness["storage-save"]["acceptance_count"], 1)
		self.assertIn("gf.extension.save", readiness["storage-save"]["missing_recipe_all_of_packages"])
		self.assertIn("required_capability_unavailable", {item["code"] for item in report["drift"]["issues"]})
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_capability_readiness_bounds_recipe_package_and_class_evidence(self) -> None:
		class_names = [f"GFStress{index}" for index in range(100)]
		package_ids = [f"gf.test.package_{index}" for index in range(50)]
		api_index = {
			"classes": {
				class_name: {"package_id": package_ids[index % len(package_ids)]}
				for index, class_name in enumerate(class_names)
			}
		}
		contract_data = {
			"framework": {
				"capability_requirements": [{
					"id": "stress",
					"decision_state": "confirmed",
					"owner": "project",
					"recipes": ["stress-recipe"],
					"acceptance": [],
					"notes": "",
				}],
			}
		}
		with (
			mock.patch.object(catalog, "capability_records_by_id", return_value={
				"stress": {"packages": ["gf.kernel"], "primary_classes": class_names},
			}),
			mock.patch.object(catalog, "recipe_records_by_id", return_value={
				"stress-recipe": {
					"primary_classes": class_names,
					"package_requirements": {"all_of": package_ids, "any_of": []},
				},
			}),
			mock.patch.object(catalog, "load_api_index", return_value=api_index),
		):
			readiness = snapshot._build_capability_readiness(
				{"ok": True},
				contract_data,
				["gf.kernel", *package_ids],
				{"gf_api_usage": class_names, "source_scan_complete": True},
			)[0]

		self.assertEqual(readiness["recipe_all_of_package_count"], 50)
		self.assertEqual(len(readiness["recipe_all_of_packages"]), 40)
		self.assertTrue(readiness["recipe_all_of_packages_truncated"])
		self.assertEqual(readiness["observed_class_count"], 100)
		self.assertEqual(len(readiness["observed_classes"]), 80)
		self.assertTrue(readiness["observed_classes_truncated"])

	def test_provider_backend_recipe_accepts_one_explicit_provider_package(self) -> None:
		contract_data = {
			"framework": {
				"capability_requirements": [{
					"id": "audio",
					"decision_state": "confirmed",
					"owner": "project",
					"recipes": ["provider-backend"],
					"acceptance": ["Audio provider failures map to a stable project-facing result."],
					"notes": "",
				}],
			}
		}

		readiness = snapshot._build_capability_readiness(
			{"ok": True},
			contract_data,
			["gf.standard.audio"],
			{"gf_api_usage": [], "source_scan_complete": True},
		)[0]

		self.assertEqual(readiness["status"], "available_unobserved")
		self.assertEqual(readiness["recipe_all_of_packages"], [])
		self.assertEqual(
			readiness["recipe_any_of_package_groups"],
			[["gf.extension.network", "gf.standard.audio", "gf.standard.storage"]],
		)
		self.assertEqual(readiness["unsatisfied_recipe_any_of_package_groups"], [])

	def test_new_recipe_package_readiness_matches_declared_requirements(self) -> None:
		render_group = [["gf.extension.feedback", "gf.standard.assets", "gf.standard.display"]]
		artifact_packages = [
			"gf.extension.content_package",
			"gf.standard.debug",
			"gf.standard.spatial",
		]
		cases = [
			{
				"recipe_id": "bounded-runtime-work",
				"available": ["gf.standard.base"],
				"satisfied": True,
				"all_of": ["gf.standard.base"],
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "bounded-runtime-work",
				"available": ["gf.kernel"],
				"satisfied": False,
				"all_of": ["gf.standard.base"],
				"missing_all_of": ["gf.standard.base"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "undoable-command-history",
				"available": ["gf.standard.storage"],
				"satisfied": True,
				"all_of": ["gf.standard.storage"],
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "undoable-command-history",
				"available": ["gf.standard.base"],
				"satisfied": False,
				"all_of": ["gf.standard.storage"],
				"missing_all_of": ["gf.standard.storage"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "scalable-ui-collection",
				"available": ["gf.standard.ui"],
				"satisfied": True,
				"all_of": ["gf.standard.ui"],
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "scalable-ui-collection",
				"available": ["gf.standard.ui.state"],
				"satisfied": False,
				"all_of": ["gf.standard.ui"],
				"missing_all_of": ["gf.standard.ui"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "scalable-ui-collection",
				"available": ["gf.kernel"],
				"satisfied": False,
				"all_of": ["gf.standard.ui"],
				"missing_all_of": ["gf.standard.ui"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			*[
				{
					"recipe_id": "render-feedback-orchestration",
					"available": [package_id],
					"satisfied": True,
					"all_of": [],
					"missing_all_of": [],
					"any_of": render_group,
					"unsatisfied_any_of": [],
				}
				for package_id in (
					"gf.standard.display",
					"gf.standard.assets",
					"gf.extension.feedback",
				)
			],
			{
				"recipe_id": "render-feedback-orchestration",
				"available": ["gf.standard.base"],
				"satisfied": False,
				"all_of": [],
				"missing_all_of": [],
				"any_of": render_group,
				"unsatisfied_any_of": render_group,
			},
			{
				"recipe_id": "external-artifact-export",
				"available": artifact_packages,
				"satisfied": True,
				"all_of": artifact_packages,
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "external-artifact-export",
				"available": [
					"gf.extension.content_package",
					"gf.standard.spatial",
				],
				"satisfied": False,
				"all_of": artifact_packages,
				"missing_all_of": ["gf.standard.debug"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "periodic-environment-presentation",
				"available": ["gf.standard.display"],
				"satisfied": True,
				"all_of": ["gf.standard.display"],
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "periodic-environment-presentation",
				"available": ["gf.standard.base"],
				"satisfied": False,
				"all_of": ["gf.standard.display"],
				"missing_all_of": ["gf.standard.display"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "headless-health-probe",
				"available": ["gf.extension.network"],
				"satisfied": True,
				"all_of": ["gf.extension.network"],
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "headless-health-probe",
				"available": ["gf.standard.debug"],
				"satisfied": False,
				"all_of": ["gf.extension.network"],
				"missing_all_of": ["gf.extension.network"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "physics-backend-adapter",
				"available": ["gf.standard.base"],
				"satisfied": False,
				"all_of": ["gf.standard.diagnostics"],
				"missing_all_of": ["gf.standard.diagnostics"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "physics-backend-adapter",
				"available": ["gf.standard.diagnostics"],
				"satisfied": True,
				"all_of": ["gf.standard.diagnostics"],
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "achievement-composition",
				"available": [
					"gf.extension.domain",
					"gf.extension.save",
					"gf.standard.assets",
					"gf.standard.platform",
				],
				"satisfied": True,
				"all_of": [
					"gf.extension.domain",
					"gf.extension.save",
					"gf.standard.assets",
					"gf.standard.platform",
				],
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "achievement-composition",
				"available": [
					"gf.extension.domain",
					"gf.extension.save",
					"gf.standard.assets",
				],
				"satisfied": False,
				"all_of": [
					"gf.extension.domain",
					"gf.extension.save",
					"gf.standard.assets",
					"gf.standard.platform",
				],
				"missing_all_of": ["gf.standard.platform"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "environment-query-composition",
				"available": [
					"gf.extension.decision",
					"gf.standard.diagnostics",
					"gf.standard.spatial",
				],
				"satisfied": True,
				"all_of": [
					"gf.extension.decision",
					"gf.standard.diagnostics",
					"gf.standard.spatial",
				],
				"missing_all_of": [],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
			{
				"recipe_id": "environment-query-composition",
				"available": [
					"gf.extension.decision",
					"gf.standard.spatial",
				],
				"satisfied": False,
				"all_of": [
					"gf.extension.decision",
					"gf.standard.diagnostics",
					"gf.standard.spatial",
				],
				"missing_all_of": ["gf.standard.diagnostics"],
				"any_of": [],
				"unsatisfied_any_of": [],
			},
		]

		for case in cases:
			with self.subTest(recipe_id=case["recipe_id"], available=case["available"]):
				readiness = catalog.recipe_package_readiness(
					[case["recipe_id"]],
					case["available"],
				)
				for field in (
					"satisfied",
					"all_of",
					"missing_all_of",
					"any_of",
					"unsatisfied_any_of",
				):
					self.assertEqual(readiness[field], case[field], readiness)

	def test_snapshot_uses_canonical_lockfile_and_exact_editor_plugin_section(self) -> None:
		project_source = (
			'[application]\nconfig/name="res://addons/gf/plugin.cfg"\n\n'
			'[editor_plugins]\nenabled=PackedStringArray("res://addons/gf/plugin.cfg")\n'
			'[not_gf]\nextensions/enabled=PackedStringArray("gf.extension.wrong")\n'
			'[gf]\nextensions/enabled=Array[String](["gf.save", "gf.action_queue"])\n'
		)
		(self.project_root / "project.godot").write_text(project_source, encoding="utf-8")

		report = snapshot.build_snapshot(self.project_root)

		self.assertEqual(report["framework"]["packages"], ["gf.kernel"])
		self.assertEqual(report["framework"]["package_state"]["source"], "lockfile")
		self.assertTrue(report["framework"]["package_state"]["valid"])
		self.assertTrue(report["framework"]["plugin_enabled"])
		self.assertTrue(report["framework"]["catalog_matches_framework"])
		self.assertEqual(report["framework"]["extensions"], ["gf.action_queue", "gf.save"])
		lockfile_path = self.project_root / ".gf/packages.lock.json"
		lockfile = json.loads(lockfile_path.read_text(encoding="utf-8"))
		lockfile.pop("framework_version")
		lockfile_path.write_text(json.dumps(lockfile), encoding="utf-8")
		invalid_lockfile = catalog.installed_package_report(self.project_root)
		self.assertFalse(invalid_lockfile["valid"])
		self.assertIn("framework_version", invalid_lockfile["issues"][0])
		self.assertEqual(invalid_lockfile["packages"], [])

	def test_package_lockfile_requires_the_formal_closed_entry_schema(self) -> None:
		lockfile_path = self.project_root / ".gf/packages.lock.json"
		baseline = json.loads(lockfile_path.read_text(encoding="utf-8"))
		cases: dict[str, dict[str, Any]] = {}

		boolean_schema = copy.deepcopy(baseline)
		boolean_schema["schema_version"] = True
		cases["boolean_schema"] = boolean_schema
		unknown_root = copy.deepcopy(baseline)
		unknown_root["legacy_hint"] = True
		cases["unknown_root"] = unknown_root
		empty_entry = copy.deepcopy(baseline)
		empty_entry["installed"]["gf.kernel"] = {}
		cases["empty_entry"] = empty_entry
		wrong_version = copy.deepcopy(baseline)
		wrong_version["installed"]["gf.kernel"]["version"] = "0.0.0"
		cases["wrong_version"] = wrong_version
		unknown_entry_field = copy.deepcopy(baseline)
		unknown_entry_field["installed"]["gf.kernel"]["legacy_hint"] = "trusted"
		cases["unknown_entry_field"] = unknown_entry_field
		missing_metadata = copy.deepcopy(baseline)
		missing_metadata["installed"]["gf.kernel"].pop("file_metadata")
		cases["missing_metadata"] = missing_metadata
		boolean_size = copy.deepcopy(baseline)
		boolean_size["installed"]["gf.kernel"]["file_metadata"]["addons/gf/plugin.cfg"][
			"size_bytes"
		] = True
		cases["boolean_size"] = boolean_size

		for name, lockfile in cases.items():
			with self.subTest(name=name):
				lockfile_path.write_text(json.dumps(lockfile), encoding="utf-8")
				report = catalog.installed_package_report(self.project_root)
				self.assertFalse(report["valid"], report)
				self.assertEqual(report["packages"], [], report)
				self.assertFalse(catalog.package_by_id("gf.kernel", 1, self.project_root)["installed"])

	def test_invalid_package_lockfile_never_populates_snapshot_readiness_facts(self) -> None:
		lockfile_path = self.project_root / ".gf/packages.lock.json"
		lockfile = json.loads(lockfile_path.read_text(encoding="utf-8"))
		lockfile["installed"]["gf.kernel"]["version"] = "0.0.0"
		lockfile_path.write_text(json.dumps(lockfile), encoding="utf-8")

		report = snapshot.build_snapshot(self.project_root)

		self.assertFalse(report["framework"]["package_state"]["valid"])
		self.assertEqual(report["framework"]["packages"], [])
		for readiness in report["framework"]["capability_readiness"]:
			self.assertEqual(readiness["installed_catalog_packages"], [], readiness)

	def test_package_lockfile_must_include_transitive_dependencies(self) -> None:
		lockfile_path = self.project_root / ".gf/packages.lock.json"
		lockfile = json.loads(lockfile_path.read_text(encoding="utf-8"))
		lockfile["installed"]["gf.extension.save"] = {"version": catalog.catalog_framework_version()}
		lockfile_path.write_text(json.dumps(lockfile), encoding="utf-8")

		report = catalog.installed_package_report(self.project_root)

		self.assertFalse(report["valid"])
		self.assertIn(
			"gf.standard.storage",
			"\n".join(report["issues"]),
		)

	def test_snapshot_source_scan_prunes_framework_and_reports_budget_truncation(self) -> None:
		source_root = self.project_root / "src"
		source_root.mkdir()
		(source_root / "a.gd").write_text(
			'extends Node\nvar value := GFArchitecture.new()\n'
			'# GFSettingsUtility must not count from a comment.\n'
			'var label := "GFStorageUtility"\n',
			encoding="utf-8",
		)
		(source_root / "b.gd").write_text("extends Node\n", encoding="utf-8")
		(self.project_root / "addons/gf/ignored.gd").write_text("class_name GFShouldNotBeScanned\n", encoding="utf-8")

		with mock.patch.object(snapshot, "_MAX_PROJECT_SCRIPTS", 1):
			report = snapshot.build_snapshot(self.project_root)

		self.assertEqual(report["project"]["script_count"], 1)
		self.assertEqual(report["project"]["scanned_script_count"], 1)
		self.assertTrue(report["project"]["source_scan_truncated"])
		self.assertEqual(report["project"]["source_scan_truncation_reason"], "script_count")
		self.assertFalse(report["project"]["source_scan_complete"])
		self.assertIn("GFArchitecture", report["project"]["gf_api_usage"])
		self.assertNotIn("GFSettingsUtility", report["project"]["gf_api_usage"])
		self.assertNotIn("GFStorageUtility", report["project"]["gf_api_usage"])

	def test_snapshot_source_scan_has_a_total_byte_budget(self) -> None:
		source_root = self.project_root / "src"
		source_root.mkdir()
		(source_root / "a.gd").write_text("extends Node\nvar first := GFArchitecture.new()\n", encoding="utf-8")
		(source_root / "b.gd").write_text("extends Node\nvar second := GFStorageUtility.new()\n", encoding="utf-8")
		first_size = (source_root / "a.gd").stat().st_size

		with mock.patch.object(snapshot, "_MAX_SOURCE_SCAN_BYTES", first_size):
			report = snapshot.build_snapshot(self.project_root)

		self.assertTrue(report["project"]["source_scan_truncated"])
		self.assertEqual(report["project"]["source_scan_truncation_reason"], "byte_budget")
		self.assertEqual(report["project"]["scanned_script_count"], 1)
		self.assertEqual(report["project"]["scanned_script_bytes"], first_size)
		self.assertEqual(report["project"]["gf_api_usage"], ["GFArchitecture"])
		self.assertFalse(report["project"]["source_scan_complete"])

	def test_snapshot_source_scan_separates_tests_and_fails_closed_on_skipped_sources(self) -> None:
		source_root = self.project_root / "src"
		test_root = self.project_root / "Tests"
		source_root.mkdir()
		test_root.mkdir()
		(source_root / "large.gd").write_text(
			"extends Node\nvar architecture := GFArchitecture.new()\n" + ("# padding\n" * 20),
			encoding="utf-8",
		)
		(test_root / "test_architecture.gd").write_text(
			"extends Node\nvar architecture := GFArchitecture.new()\n",
			encoding="utf-8",
		)
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["source_domains"] = [{"root": "res://Tests", "domain": "test"}]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		with mock.patch.object(snapshot, "_MAX_SCRIPT_BYTES", 80):
			report = snapshot.build_snapshot(self.project_root)

		readiness = {item["id"]: item for item in report["framework"]["capability_readiness"]}
		self.assertEqual(report["project"]["script_count"], 2)
		self.assertEqual(report["project"]["scanned_script_count"], 1)
		self.assertEqual(report["project"]["test_script_count"], 1)
		self.assertEqual(report["project"]["skipped_large_script_count"], 1)
		self.assertFalse(report["project"]["source_scan_complete"])
		self.assertEqual(report["project"]["gf_api_usage"], [])
		self.assertEqual(report["project"]["test_gf_api_usage"], ["GFArchitecture"])
		self.assertEqual(readiness["architecture"]["status"], "evidence_incomplete")

	def test_issue_121_contract_v3_migration_initializes_closed_source_domains(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		legacy = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 3
		_legacy_package_policy(legacy)
		legacy["architecture"].pop("source_domains", None)
		legacy["architecture"].pop("documentation_roots", None)
		contract_path.write_text(json.dumps(legacy, ensure_ascii=False), encoding="utf-8")

		plan = migration.plan_contract_migration(self.project_root)

		self.assertTrue(plan["ok"], plan)
		self.assertEqual(plan["migration_id"], "project-contract-v3-to-v7")
		self.assertEqual(plan["candidate"]["architecture"]["source_domains"], [])
		self.assertEqual(plan["candidate"]["architecture"]["documentation_roots"], [])
		self.assertIn("source_domains_initialized", {item["code"] for item in plan["changes"]})
		self.assertIn("documentation_roots_initialized", {item["code"] for item in plan["changes"]})
		self.assertIn("declare_source_domain_roots", {item["code"] for item in plan["changes"]})
		self.assertIn("unmatched", " ".join(item["message"] for item in plan["changes"]).casefold())
		applied = migration.apply_contract_migration(
			self.project_root,
			plan["plan_sha256"],
			human_approved=True,
		)
		self.assertTrue(applied["ok"], applied)
		self.assertEqual(applied["status"], "applied")
		self.assertEqual(
			json.loads(contract_path.read_text(encoding="utf-8")),
			plan["candidate"],
		)

		legacy["architecture"]["source_domains"] = []
		contract_path.write_text(json.dumps(legacy, ensure_ascii=False), encoding="utf-8")
		blocked = migration.plan_contract_migration(self.project_root)
		self.assertFalse(blocked["ok"])
		self.assertEqual(blocked["issues"][0]["code"], "invalid_legacy_source_domains")

	def test_issue_121_source_domains_are_closed_portable_and_deepest_match_wins(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["source_domains"] = [
			{"root": "res://src", "domain": "runtime"},
			{"root": "res://src/tests", "domain": "test"},
			{"root": "res://src/tools", "domain": "tool"},
			{"root": "res://src/tools/editor", "domain": "editor"},
			{"root": "res://src/tools/editor/runtime", "domain": "runtime"},
		]
		for root in ("src", "src/tests", "src/tools", "src/tools/editor", "src/tools/editor/runtime"):
			(self.project_root / root).mkdir(parents=True, exist_ok=True)
		self.assertFalse(any(
			item["severity"] == "error"
			for item in validate_contract_data(contract, self.project_root)
		))

		for source_path, expected_domain in (
			("src/main.gd", "runtime"),
			("src/tests/case.gd", "test"),
			("src/tools/build.gd", "tool"),
			("src/tools/editor/dock.gd", "editor"),
			("src/tools/editor/runtime/preview.gd", "runtime"),
			("unmatched.gd", "runtime"),
		):
			path = self.project_root / source_path
			path.parent.mkdir(parents=True, exist_ok=True)
			path.write_text("extends Node\nvar value := GFArchitecture.new()\n", encoding="utf-8")
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
		analysis = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))
		observed = {(item["source_path"], item["source_domain"]) for item in analysis["observations"]}
		for source_path, expected_domain in (
			("res://src/main.gd", "runtime"),
			("res://src/tests/case.gd", "test"),
			("res://src/tools/build.gd", "tool"),
			("res://src/tools/editor/dock.gd", "editor"),
			("res://src/tools/editor/runtime/preview.gd", "runtime"),
			("res://unmatched.gd", "runtime"),
		):
			self.assertIn((source_path, expected_domain), observed)

		contract["architecture"]["source_domains"].append({"root": "res://SRC", "domain": "test"})
		issues = validate_contract_data(contract, self.project_root)
		self.assertIn("duplicate_source_domain_root", {item["code"] for item in issues})
		contract["architecture"]["source_domains"][-1] = {"root": "res://addons/GF", "domain": "test"}
		issues = validate_contract_data(contract, self.project_root)
		self.assertIn("reserved_source_domain_root", {item["code"] for item in issues})
		contract["architecture"]["source_domains"][-1] = {"root": "res://src/build/generated", "domain": "test"}
		issues = validate_contract_data(contract, self.project_root)
		self.assertIn("excluded_source_domain_root", {item["code"] for item in issues})
		prevalidated = {"ok": True, "contract": contract, "error_count": 0}
		excluded = api_policy.analyze_api_package_policy(self.project_root, prevalidated)
		self.assertEqual(
			next(item for item in excluded["source_domains"] if item["root"] == "res://src/build/generated")["status"],
			"excluded",
		)
		self.assertEqual(excluded["status"], "partial")

		contract["architecture"]["modules"] = [self._module(
			"generated_reports",
			ownership="generated",
			root="res://generated/reports",
		)]
		contract["architecture"]["source_domains"][-1] = {
			"root": "res://generated/reports/preview",
			"domain": "editor",
		}
		issues = validate_contract_data(contract, self.project_root)
		self.assertIn("generated_source_domain_root", {item["code"] for item in issues})
		generated = api_policy.analyze_api_package_policy(
			self.project_root,
			{"ok": True, "contract": contract, "error_count": 0},
		)
		self.assertEqual(
			next(item for item in generated["source_domains"] if item["root"] == "res://generated/reports/preview")["status"],
			"generated",
		)
		self.assertEqual(generated["status"], "partial")

	def _audit_fixture(self, source: str, rule: dict[str, Any]) -> dict[str, Any]:
		path = self.project_root / DEFAULT_CONTRACT_PATH
		data = read_json_object(path)
		data["architecture"]["modules"] = [
			self._module("app"), {**self._module("pure"), "gf_api": rule},
		]
		for name in ("app", "pure"):
			(self.project_root / "features" / name).mkdir(parents=True, exist_ok=True)
		(self.project_root / "features/pure/value.gd").write_text(source, encoding="utf-8")
		index = self.project_root / "addons/gf/tools/ai_developer/knowledge/api_index.json"
		index.parent.mkdir(parents=True, exist_ok=True)
		shutil.copyfile(ADDON_ROOT / "knowledge/api_index.json", index)
		path.write_text(json.dumps(data), encoding="utf-8")
		return data

	def test_module_api_disabled_and_v6_migration_never_guess_gf_permissions(self) -> None:
		self.assertEqual(snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"], {
			"enabled": False, "complete": False, "modules": [], "installed_digest": "",
		})
		path = self.project_root / DEFAULT_CONTRACT_PATH
		data = read_json_object(path)
		data["schema_version"] = 6
		path.write_text(json.dumps(data), encoding="utf-8")
		plan = migration.plan_contract_migration(self.project_root)
		self.assertTrue(plan["ok"], plan)
		self.assertEqual(plan["candidate"]["schema_version"], 7)
		data["architecture"]["modules"] = [self._module("pure", forbidden=["gf"])]
		path.write_text(json.dumps(data), encoding="utf-8")
		blocked = migration.plan_contract_migration(self.project_root)
		self.assertFalse(blocked["ok"])
		self.assertIn("module_gf_dependency_removed", {i["code"] for i in blocked["issues"]})
		self.assertEqual(read_json_object(path), data)

	def test_module_api_checks_the_201st_reference_before_sampling(self) -> None:
		self._audit_fixture("extends Node\nfunc read():\n\treturn Gf.get_architecture()\n", {"default": "deny"})
		(self.project_root / "features/app/boot.gd").write_text(
			"extends Node\n" + "".join(f"func read_{n}():\n\treturn Gf.get_architecture()\n" for n in range(200)),
			encoding="utf-8",
		)
		report = snapshot.build_snapshot(self.project_root)
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])
		packages = report["project"]["api_package_policy_analysis"]
		self.assertEqual(packages["observation_count"], 201)
		self.assertTrue(packages["observations_truncated"])
		self.assertEqual(packages["actionable_count"], 0)
		analysis = report["project"]["module_api_analysis"]
		self.assertTrue(analysis["complete"])
		self.assertEqual([m["module"] for m in analysis["modules"]], ["pure"])
		self.assertEqual(analysis["modules"][0]["violation"], [{
			"source_path": "res://features/pure/value.gd", "line": 3, "symbol": "Gf.get_architecture",
			"package_id": "gf.kernel", "reason": "default_deny",
		}])
		self.assertFalse(report["drift"]["ok"])
		self.assertIn("module_gf_api_violation", {item["code"] for item in report["drift"]["issues"]})

	def test_module_api_exact_static_and_enum_exceptions_do_not_expand_to_owner(self) -> None:
		source = (
			"extends RefCounted\nfunc read(bytes, obj):\n"
			"\tvar label := \"Gf\" # Gf.get_architecture()\n\tvar other = obj.Gf\n"
			"\treturn GFJsonDocumentReader.parse_bytes(bytes, GFJsonDocumentReader.Root.OBJECT)\n"
		)
		self._audit_fixture(source, {"default": "deny", "allow": [
			"GFJsonDocumentReader.parse_bytes", "GFJsonDocumentReader.Root.OBJECT",
		]})
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"])
		self.assertEqual(stats["allowed_count"], 2)
		self.assertEqual(stats["violation_count"], 0)
		self.assertTrue(report["drift"]["ok"], report["drift"])
		(self.project_root / "features/pure/value.gd").write_text(
			source.replace("parse_bytes", "parse_text").replace("Root.OBJECT", "Root.ARRAY"), encoding="utf-8",
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual(stats["violation_count"], 2)

	def test_module_api_distinguishes_incomplete_from_violations_and_caps_samples(self) -> None:
		self._audit_fixture(
			"extends Node\nfunc read(which):\n" + "\tGf.get_architecture()\n" * 15 + "\tGf.call(which)\n",
			{"default": "allow", "deny": ["Gf"]},
		)
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertFalse(stats["complete"])
		self.assertEqual(stats["violation_count"], 16)
		self.assertEqual(stats["unresolved_count"], 1)
		self.assertTrue(stats["evidence_truncated"])
		self.assertEqual(len(stats["violation"]), 8)
		self.assertEqual(stats["unresolved"][0]["reason"], "dynamic_member")
		self.assertTrue({"module_gf_api_incomplete", "module_gf_api_violation"} <= {i["code"] for i in report["drift"]["issues"]})
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_module_api_report_mode_preserves_unresolved_evidence_in_both_transports(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc run(path="res://ordinary.tres"):\n' + '\tload(path).resource_name\n' * 10,
			{"default": "allow", "deny": ["Gf"], "mode": "report"},
		)
		output = io.StringIO()
		with contextlib.redirect_stdout(output):
			self.assertEqual(cli.main(["validate", "--project-root", str(self.project_root)]), 0)
		result = json.loads(output.getvalue())
		response = mcp.handle_message({
			"jsonrpc": "2.0", "id": 1, "method": "tools/call",
			"params": {"name": "gf_contract_validate", "arguments": {"project_root": str(self.project_root)}},
		})
		self.assertEqual(response["result"]["structuredContent"], result)
		self.assertTrue(result["ok"], result["drift"])
		analysis = result["module_api_analysis"]
		self.assertFalse(analysis["complete"])
		stats = analysis["modules"][0]
		self.assertEqual((stats["mode"], stats["status"]), ("report", "passed_with_unresolved"))
		self.assertFalse(stats["complete"])
		self.assertEqual((stats["allowed_count"], stats["violation_count"], stats["unresolved_count"]), (0, 0, 10))
		self.assertTrue(stats["evidence_truncated"])
		self.assertEqual([hit["reason"] for hit in stats["unresolved"]], ["dynamic_path"] * 8)
		self.assertEqual([i["severity"] for i in result["drift"]["issues"] if i["code"] == "module_gf_api_unresolved"], ["warning"] * 8)

	def test_module_api_report_mode_never_relaxes_other_modules_or_confirmed_violations(self) -> None:
		source = 'extends Node\nfunc read(path): return load(path)\n'
		data = self._audit_fixture(source, {"default": "allow", "mode": "report", "deny": ["Gf"]})
		app, _pure = data["architecture"]["modules"]
		app["gf_api"] = {"default": "allow"}
		path = self.project_root / DEFAULT_CONTRACT_PATH
		path.write_text(json.dumps(data), encoding="utf-8")
		(self.project_root / "features/app/main.gd").write_text(source, encoding="utf-8")
		result = snapshot.inspect_project(self.project_root).validation_result()
		self.assertFalse(result["ok"])
		self.assertEqual([(s["module"], s["mode"], s["status"]) for s in result["module_api_analysis"]["modules"]], [
			("app", "strict", "blocked"), ("pure", "report", "passed_with_unresolved"),
		])
		(self.project_root / "features/app/main.gd").write_text("extends Node\n", encoding="utf-8")
		(self.project_root / "features/pure/value.gd").write_text(source + 'func test(): return Gf.has_architecture()\n', encoding="utf-8")
		result = snapshot.inspect_project(self.project_root).validation_result()
		self.assertFalse(result["ok"])
		app_stats, pure_stats = result["module_api_analysis"]["modules"]
		self.assertEqual(app_stats["status"], "passed")
		self.assertEqual(pure_stats["status"], "blocked")
		self.assertFalse(pure_stats["complete"])
		self.assertEqual(pure_stats["violation"][0]["reason"], "deny:Gf")
		self.assertEqual(pure_stats["unresolved"][0]["reason"], "dynamic_path")
		errors = {i["code"] for i in result["drift"]["issues"] if i["severity"] == "error"}
		self.assertIn("module_gf_api_violation", errors)
		self.assertNotIn("module_gf_api_unresolved", errors)

	def test_module_api_unknown_member_never_bypasses_a_known_owner_ban(self) -> None:
		source = 'extends Node\nfunc read(method): return Gf.call(method)\n'
		for rule, reason in (
			({"default": "allow", "deny": ["Gf"]}, "deny:Gf"),
			({"default": "deny"}, "default_deny"),
			({"default": "deny", "allow": ["Gf.has_architecture"]}, ""),
			({"default": "allow", "deny": ["Gf.has_architecture"]}, ""),
		):
			self._audit_fixture(source, {**rule, "mode": "report"})
			result = snapshot.inspect_project(self.project_root).validation_result()
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(result["ok"], not reason, stats)
			self.assertFalse(stats["complete"])
			self.assertEqual(stats["allowed_count"], 0)
			self.assertEqual([i["reason"] for i in stats["unresolved"]], ["dynamic_member"])
			self.assertEqual([(i["symbol"], i["reason"]) for i in stats["violation"]], [("Gf", reason)] if reason else [])

	def test_module_api_mode_requires_valid_intent_and_real_coverage(self) -> None:
		self._audit_fixture("extends Node\n", {"default": "allow", "mode": "ignore"})
		self.assertFalse(load_contract(self.project_root)["ok"])
		for mode in ("strict", "report"):
			self._audit_fixture("extends Node\n", {"default": "allow", "mode": mode})
			(self.project_root / "addons/gf/tools/ai_developer/knowledge/api_index.json").unlink()
			result = snapshot.inspect_project(self.project_root).validation_result()
			self.assertFalse(result["ok"])
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(stats["status"], "blocked")
			self.assertIn("catalog_mismatch", stats["coverage_issues"])
			self.assertIn("module_gf_api_incomplete", {i["code"] for i in result["drift"]["issues"] if i["severity"] == "error"})

	def test_module_api_unknown_target_blocks_validation_even_without_a_violation(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc read(key):\n\treturn Gf.get(key)\n', {"default": "allow"},
		)
		inspection = snapshot.inspect_project(self.project_root)
		stats = inspection.snapshot_result()["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual(stats["violation_count"], 0)
		self.assertEqual(stats["unresolved_count"], 1)
		self.assertFalse(inspection.validation_result()["ok"])

	def test_module_api_recognizes_configured_autoload_and_rejects_package_override(self) -> None:
		data = self._audit_fixture(
			'extends Node\nfunc read():\n\tvar a = get_node("/root/Gf")\n\treturn GFVariantData.has_exact_fields({}, [])\n',
			{"default": "deny", "allow": ["GFVariantData.has_exact_fields"]},
		)
		data["framework"]["package_usage"]["forbidden"] = ["gf.standard.base"]
		(self.project_root / DEFAULT_CONTRACT_PATH).write_text(json.dumps(data), encoding="utf-8")
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as target:
			target.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([item["reason"] for item in stats["violation"]], ["default_deny", "package_usage"])
		self.assertFalse(report["drift"]["ok"])

	def test_module_api_missing_evidence_never_passes(self) -> None:
		self._audit_fixture("extends Node\n", {"default": "deny"})
		contract = load_contract(self.project_root)
		partial = api_policy.analyze_api_package_policy(self.project_root, contract, max_script_bytes=1)
		stats = partial["module_api_analysis"]["modules"][0]
		self.assertFalse(stats["complete"])
		self.assertIn("source_scan_incomplete", stats["coverage_issues"])
		installed = self.project_root / "addons/gf/tools/ai_developer/knowledge/api_index.json"
		index = read_json_object(installed)
		index["classes"]["GFVariantData"]["summary"] += " edited"
		index["source_digest"] = api_policy.canonical_api_index_digest(index)
		installed.write_text(json.dumps(index), encoding="utf-8")
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertIn("catalog_mismatch", stats["coverage_issues"])
		self.assertFalse(report["drift"]["ok"])

	def test_module_api_unresolved_member_preserves_package_policy_and_local_shadows(self) -> None:
		data = self._audit_fixture(
			'extends Node\nfunc read(Gf):\n\treturn Gf.get_architecture()\n'
			'func other():\n\treturn GFVariantData["has_exact_fields"]\n',
			{"default": "deny"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["symbol"], i["reason"]) for i in stats["violation"]], [("GFVariantData", "package_usage")])
		self.assertEqual([item["reason"] for item in stats["unresolved"]], ["dynamic_member"])
		data["architecture"]["modules"][1]["gf_api"].update({"allow": ["GFVariantData.has_exact_fields"], "mode": "report"})
		for allowed in (False, True):
			if allowed:
				data["framework"]["package_usage"]["allowed"].append("gf.standard.base")
			(self.project_root / DEFAULT_CONTRACT_PATH).write_text(json.dumps(data), encoding="utf-8")
			result = snapshot.inspect_project(self.project_root).validation_result()
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(result["ok"], allowed)
			self.assertEqual(stats["violation_count"], 0 if allowed else 1)
			self.assertEqual(stats["allowed_count"], 0)
			self.assertEqual([item["reason"] for item in stats["unresolved"]], ["dynamic_member"])

	def test_module_api_ignores_ordinary_paths_but_checks_raw_preload_and_missing_roots(self) -> None:
		self._audit_fixture(
			'extends Node\nconst NOTE = "res://addons/gf/kernel/core/gf.gd"\n'
			'const SERVICE = preload(r"res://addons/gf/kernel/core/gf.gd")\n',
			{"default": "deny"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual(stats["violation_count"], 1)
		self.assertEqual(stats["violation"][0]["line"], 3)
		(self.project_root / "features/pure/.gdignore").touch()
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertFalse(stats["complete"])
		self.assertEqual(stats["ignored_directories"], 1)
		self.assertEqual(stats["violation_count"], 0)
		self.assertIn("root_unavailable:res://features/pure", stats["coverage_issues"])

	def test_module_api_resolves_equivalent_access_forms_and_local_aliases(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc read():\n'
			'\tGf.get_architecture()\n\t(Gf).get_architecture()\n'
			'\tget_node("/root/Gf").get_architecture()\n\t$"/root/Gf".get_architecture()\n'
			'\tvar svc := Gf\n\tvar other = (svc)\n\tother.get_architecture()\n'
			'\tget_node_or_null(^"/root/Gf").get_architecture()\n'
			'\tpreload("res://addons/gf/kernel/core/gf_json_document_reader.gd").parse_text("", 0)\n'
			'\tvar via_path := self.get_node(NodePath("/root/Gf"))\n\tvia_path.get_architecture()\n',
			{"default": "allow", "deny": ["Gf.get_architecture", "GFJsonDocumentReader.parse_text"]},
		)
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as target:
			target.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["symbol"], i["line"]) for i in stats["violation"]], [
			("Gf.get_architecture", line) for line in (3, 4, 5, 6, 9, 10)
		] + [("GFJsonDocumentReader.parse_text", 11), ("Gf.get_architecture", 13)])
		self.assertEqual(stats["unresolved_count"], 0)
		self.assertFalse(report["drift"]["ok"])

	def test_module_api_dot_literal_never_suppresses_package_or_module_evidence(self) -> None:
		data = self._audit_fixture(
			'extends Node\nfunc read(obj):\n\tvar value = obj.GFVariantData\n'
			'\tvar dot = "."\n\tGFVariantData.has_exact_fields({}, [])\n',
			{"default": "allow"},
		)
		data["framework"]["package_usage"]["forbidden"] = ["gf.standard.base"]
		for enabled in (True, False):
			if not enabled:
				del data["architecture"]["modules"][1]["gf_api"]
			(self.project_root / DEFAULT_CONTRACT_PATH).write_text(json.dumps(data), encoding="utf-8")
			report = snapshot.build_snapshot(self.project_root)
			result = report["project"]["api_package_policy_analysis"]
			self.assertEqual([x["line"] for x in result["actionable_observations"]], [5])
			self.assertFalse(report["drift"]["ok"])
			if enabled:
				stats = report["project"]["module_api_analysis"]["modules"][0]
				self.assertEqual([x["line"] for x in stats["violation"]], [5])

	def test_module_api_portable_identity_cannot_silently_skip_a_root(self) -> None:
		data = self._audit_fixture("extends Node\nfunc read():\n\treturn Gf.get_architecture()\n", {"default": "deny"})
		data["architecture"]["modules"][1]["roots"] = ["res://features/Pure"]
		(self.project_root / DEFAULT_CONTRACT_PATH).write_text(json.dumps(data), encoding="utf-8")
		result = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))
		stats = result["module_api_analysis"]["modules"][0]
		self.assertEqual(stats["scanned_scripts"], 1)
		self.assertEqual(stats["violation_count"], 1)
		plan = dependencies.TargetOwnershipPlan([self._module("core", root="res://Café")])
		self.assertEqual(plan.owner_of("res://CAFE\u0301/entry.gd"), "core")
		self.assertEqual(plan.owner_of("res://Caféteria/entry.gd"), "")

	def test_module_api_tracks_coverage_per_root_even_when_the_package_scan_is_partial(self) -> None:
		self._audit_fixture("extends Node\n", {"default": "deny"})
		(self.project_root / "features/app/big.gd").write_text("#" * 200, encoding="utf-8")
		contract = load_contract(self.project_root)
		result = api_policy.analyze_api_package_policy(self.project_root, contract, max_script_bytes=100)
		self.assertFalse(result["complete"])
		self.assertTrue(result["module_api_analysis"]["complete"])
		self.assertEqual(result["module_api_analysis"]["modules"][0]["coverage_issues"], [])
		cut = api_policy.analyze_api_package_policy(self.project_root, contract, max_scripts=1)
		self.assertFalse(cut["module_api_analysis"]["complete"])
		(self.project_root / "features/app/big.gd").unlink()
		(self.project_root / "features/zzz").mkdir()
		(self.project_root / "features/zzz/later.gd").write_text("extends Node\n", encoding="utf-8")
		later = api_policy.analyze_api_package_policy(self.project_root, contract, max_scripts=1)
		self.assertTrue(later["module_api_analysis"]["complete"])
		self.assertFalse(later["complete"])

	def test_module_api_respects_local_scopes_and_reassignment(self) -> None:
		self._audit_fixture(
			'extends Node\nconst GFX = 4\nfunc local(Gf):\n\treturn Gf.get_architecture() + GFX\n'
			'func global_use():\n\treturn Gf.get_architecture()\n'
			'func bound(other):\n\tvar service = Gf\n\tservice = other\n\treturn service.get_architecture()\n',
			{"default": "allow", "deny": ["Gf.get_architecture"]},
		)
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([x["line"] for x in stats["violation"]], [6])
		self.assertEqual(stats["unresolved_count"], 0)
		self.assertEqual(report["project"]["api_package_policy_analysis"]["observation_count"], 2)

	def test_module_api_reports_ambiguous_alias_after_conditional_rebinding(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc read(other, condition):\n'
			'\tvar service = Gf\n\tif condition:\n\t\tservice = other\n'
			'\t\tservice.get_architecture()\n\tservice.get_architecture()\n'
			'\tservice = Gf\n\tservice.get_architecture()\n',
			{"default": "allow", "deny": ["Gf.get_architecture"]},
		)
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(7, "ambiguous_alias")])
		self.assertEqual([i["line"] for i in stats["violation"]], [9])
		self.assertFalse(report["drift"]["ok"])

	def test_module_api_script_inheritance_matches_class_inheritance(self) -> None:
		self._audit_fixture('extends GFCommand\n', {"default": "deny"})
		path = self.project_root / "features/pure/value.gd"
		for base in ("GFCommand", '"res://addons/gf/kernel/base/gf_command.gd"', 'r"res://addons/gf/kernel/base/gf_command.gd"'):
			path.write_text(f'extends {base}\n', encoding="utf-8")
			report = snapshot.build_snapshot(self.project_root)
			stats = report["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual([hit["symbol"] for hit in stats["violation"]], ["GFCommand"], base)
			self.assertEqual(report["project"]["api_package_policy_analysis"]["observation_count"], 1)
			self.assertFalse(report["drift"]["ok"])
		path.write_text('extends "res://addons/gf/not_indexed.gd"\n', encoding="utf-8")
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([hit["reason"] for hit in stats["unresolved"]], ["unresolved_framework_path"])
		self.assertFalse(stats["complete"])

	def test_module_api_explicit_roots_override_incidental_directory_names(self) -> None:
		data = self._audit_fixture("extends RefCounted\n", {"default": "deny"})
		source = 'extends RefCounted\nfunc query():\n\treturn Gf.get_architecture()\n'
		paths = ("features/pure/build", "features/pure/site", "features/pure/node_modules", "build/owned")
		data["architecture"]["modules"][1]["roots"].append("res://build/owned")
		data["architecture"]["source_domains"] = [{"root": "res://build/owned", "domain": "runtime"}]
		(self.project_root / DEFAULT_CONTRACT_PATH).write_text(json.dumps(data), encoding="utf-8")
		for name in (*paths, "build/other"):
			folder = self.project_root / name
			folder.mkdir(parents=True, exist_ok=True)
			(folder / "probe.gd").write_text(source, encoding="utf-8")
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		package = report["project"]["api_package_policy_analysis"]
		self.assertTrue(package["complete"], package["source_domains"])
		self.assertEqual(package["observation_count"], 4)
		self.assertEqual(report["project"]["module_dependency_analysis"]["scanned_file_count"], 5)
		self.assertEqual(stats["scanned_scripts"], 5)
		self.assertEqual({hit["source_path"] for hit in stats["violation"]}, {f"res://{p}/probe.gd" for p in paths})
		self.assertTrue(stats["complete"], stats)
		self.assertFalse(report["drift"]["ok"])
		(self.project_root / paths[0] / ".gdignore").touch()
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual((stats["ignored_directories"], stats["violation_count"]), (1, 3))

	def _write_uid_export(self, targets: dict[str, Path]) -> Path:
		folder = self.project_root / ".godot"
		folder.mkdir(exist_ok=True)
		cache = folder / "uid_cache.bin"
		cache.write_bytes(b"imported")

		def digest(path: Path) -> str:
			return hashlib.sha256(path.read_bytes()).hexdigest() if path.exists() else ""

		path = folder / "gf_uid_map.json"
		path.write_text(json.dumps({
			"schema_version": 1, "godot_version": "4.5.1",
			"project_sha256": digest(self.project_root / "project.godot"),
			"cache_sha256": digest(cache),
			"entries": {
				uid: {
					"path": "res://" + target.relative_to(self.project_root).as_posix(),
					"source": digest(target),
					"uid": digest(Path(str(target) + ".uid")),
					"import": digest(Path(str(target) + ".import")),
				} for uid, target in targets.items()
			},
		}), encoding="utf-8")
		return path

	def test_module_api_uid_version_uses_only_application_features(self) -> None:
		self._audit_fixture('extends Node\nconst P = preload("uid://plain")\n', {"default": "deny"})
		target = self.project_root / "features/pure/plain.gd"
		target.write_text("extends RefCounted\n", encoding="utf-8")
		target.with_suffix(".gd.uid").write_text("uid://plain\n", encoding="utf-8")
		project = self.project_root / "project.godot"
		for config, version in (
			('PackedStringArray("4.5") ; "4.0" ignored', "4.5"),
			('PackedStringArray(\n "4.5.1", ; "4.0"\n "GL Compatibility"\n)', "4.5.1"),
			('Array[String]([\n"4.5", "a;b"\n])', "4.5"),
			('PackedStringArray("4.5.2")', "4.5.2"),
			('PackedStringArray("4.6")', "4.6"),
			('PackedStringArray("GL Compatibility")', ""),
			('PackedStringArray("4.5"', ""),
		):
			with self.subTest(config=config):
				project.write_text(
					'[other]\nconfig/features=PackedStringArray("4.5")\n[application]\n'
					f'config/features={config}\n[editor_plugins]\nconfig/features=PackedStringArray("4.3")\n',
					encoding="utf-8",
				)
				self._write_uid_export({"uid://plain": target})
				self.assertEqual(snapshot.read_project_godot_version(self.project_root), version)
				stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
				self.assertEqual(stats["complete"], version in ("4.5", "4.5.1"), stats)
				self.assertEqual(stats["violation_count"], 0)
				if not stats["complete"]:
					self.assertEqual([hit["reason"] for hit in stats["unresolved"]], ["unresolved_resource_uid"])

	def test_module_api_rejects_stale_or_ambiguous_uid_exports(self) -> None:
		self._audit_fixture('extends Node\nconst P = preload("uid://plain")\n', {"default": "deny"})
		target = self.project_root / "features/pure/plain.gd"
		target.write_text("extends RefCounted\n", encoding="utf-8")
		uid = target.with_suffix(".gd.uid")
		uid.write_text("uid://plain\n", encoding="utf-8")
		export = self._write_uid_export({"uid://plain": target})
		data = read_json_object(export)

		def reasons() -> list[str]:
			scan = api_references.Resolver(self.project_root, None, {})
			return [r.uncertainty for r in scan.references('preload("uid://plain")', "res://value.gd")]

		self.assertEqual(reasons(), [])
		for path in (target, uid, export.parent / "uid_cache.bin", self.project_root / "project.godot"):
			content = path.read_bytes()
			path.write_bytes(content + b"\n")
			self.assertEqual(reasons(), ["unresolved_resource_uid"], path)
			path.write_bytes(content)
		entry = data["entries"]["uid://plain"]
		for invalid in (
			{"schema_version": True}, {"godot_version": "4.6.0"},
			{"entries": {"uid://plain": None}},
			{"entries": {"uid://plain": entry, "uid://duplicate": entry}},
			{"entries": {"uid://plain": {**entry, "path": "res://../plain.gd"}}},
			{"entries": {"uid://plain": {**entry, "path": "res://features/pure/./plain.gd"}}},
		):
			export.write_text(json.dumps({**data, **invalid}), encoding="utf-8")
			self.assertEqual(reasons(), ["unresolved_resource_uid"], invalid)
		export.write_text(json.dumps(data).replace('"uid://plain":', '"uid://plain":null,"uid://plain":'), encoding="utf-8")
		self.assertEqual(reasons(), ["unresolved_resource_uid"])
		export.unlink()
		self.assertEqual(reasons(), ["unresolved_resource_uid"])

	def test_module_api_consumes_engine_export_for_scripts_scenes_and_imports(self) -> None:
		engine = os.getenv("GF_GODOT_EXECUTABLE") or shutil.which("godot") or shutil.which("godot.windows.opt.tools.64.exe")
		if not engine:
			self.skipTest("Godot is unavailable for the UID round trip")
		self._audit_fixture("extends RefCounted\n", {"default": "deny"})
		project = self.project_root / "project.godot"
		project.write_text(
			'config_version=5\n[other]\nconfig/features=PackedStringArray("4.3")\n'
			'[application]\nconfig/features=PackedStringArray(\n"4.7",\n"GL Compatibility"\n) ; engine series\n',
			encoding="utf-8",
		)
		module = self.project_root / "features/pure"
		(module / "plain.gd").write_text("extends RefCounted\n", encoding="utf-8")
		(self.project_root / "demo.tscn").write_text(
			'[gd_scene format=3 uid="uid://brbk4oij6x8a8"]\n[node name="Root" type="Node"]\n', encoding="utf-8",
		)
		shutil.copyfile(ROOT / "icon.svg", self.project_root / "icon.svg")
		shutil.copyfile(ROOT / "icon.svg", self.project_root / "tile[0].svg")
		script = "addons/gf/kernel/base/gf_command.gd"
		target = self.project_root / script
		target.parent.mkdir(parents=True)
		target.write_text("extends RefCounted\n", encoding="utf-8")
		def run_godot(*args: str) -> None:
			run = subprocess.run(
				[engine, "--headless", "--path", str(self.project_root), *args],
				capture_output=True, timeout=90, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
			)
			self.assertEqual(run.returncode, 0, run.stderr)

		exporter = str(ADDON_ROOT / "gf_ai/export_uid_map.gd")
		run_godot("--import")
		run_godot("--editor", "--script", exporter)
		data = read_json_object(self.project_root / ".godot/gf_uid_map.json")
		uids = {value["path"]: key for key, value in data["entries"].items() if value}
		names = ["features/pure/plain.gd", "demo.tscn", "icon.svg", script, "tile[0].svg"]
		self.assertFalse(paths.normalize_portable_ownership_path("res://tile[0].svg"))
		uid = uids["res://tile[0].svg"]
		(self.project_root / "check.gd").write_text(
			'extends SceneTree\nfunc _init():\n\tvar resource = load("res://tile[0].svg")\n'
			f'\tquit(0 if resource is Texture2D and is_same(resource, load("{uid}")) else 1)\n', encoding="utf-8",
		)
		run_godot("--script", "res://check.gd", "--quit-after", "3")
		source = "extends Node\n" + "".join(
			f'const P{i} = preload("{uids["res://" + name]}")\n' for i, name in enumerate(names)
		)
		(module / "value.gd").write_text(source, encoding="utf-8")
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]], [(5, "GFCommand")])
		shutil.copyfile(module / "plain.gd", module / "copy.gd")
		shutil.copyfile(module / "plain.gd.uid", module / "copy.gd.uid")
		run_godot("--editor", "--script", exporter)
		updated = read_json_object(self.project_root / ".godot/gf_uid_map.json")
		self.assertIsNone(updated["entries"][uids["res://features/pure/plain.gd"]])
		(self.project_root / "icon.svg.import").unlink()
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([hit["line"] for hit in stats["unresolved"]], [2, 4])
		self.assertEqual(stats["violation_count"], 1)

	def test_module_api_accepts_only_an_installed_autoload_uid(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc read():\n\treturn get_node("/root/Gf").get_architecture()\n',
			{"default": "allow"},
		)
		target = self.project_root / "addons/gf/kernel/core/gf.gd"
		target.parent.mkdir(parents=True, exist_ok=True)
		target.write_text("extends Node\n", encoding="utf-8")
		uid = target.with_suffix(".gd.uid")
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*uid://dftf1eh06apl0"\n')
		uid.write_text("uid://dftf1eh06apl0\n", encoding="utf-8")
		self._write_uid_export({"uid://dftf1eh06apl0": target})
		for value in ("uid://dftf1eh06apl0", "uid://other", ""):
			uid.write_text(value + "\n", encoding="utf-8")
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual(stats["complete"], value == "uid://dftf1eh06apl0", stats)
			self.assertEqual(stats["allowed_count"], int(stats["complete"]))
		uid.write_text("uid://dftf1eh06apl0\n", encoding="utf-8")
		target.unlink()
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual(stats["unresolved"][0]["reason"], "autoload_path")

	def test_module_api_grouped_lookups_and_forward_loads_match_the_engine(self) -> None:
		source = Path(__file__).with_name("module_access.gd.txt").read_text(encoding="utf-8")
		self._audit_fixture(source, {"default": "allow", "deny": ["GFJsonDocumentReader.parse_text", "Gf.has_architecture"]})
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		result = snapshot.build_snapshot(self.project_root)
		stats = result["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([hit["symbol"] for hit in stats["violation"]], ["GFJsonDocumentReader.parse_text"] * 7 + ["Gf.has_architecture"])
		self.assertEqual([hit["symbol"] for hit in stats["allowed"]], ["GFJsonDocumentReader"])
		self.assertTrue(stats["complete"], stats)
		self.assertFalse(result["drift"]["ok"])

	def test_module_api_member_sources_are_independent_of_order_and_local_shadowing(self) -> None:
		fields = (
			'var native = (ResourceLoader)\nvar loader = native\n'
			'var reader = ((self.loader)).load(((self).PATH))\n'
			'const PATH = &"res://addons/gf/kernel/core/gf_json_document_reader.gd"\n'
			'var alias = self.reader\nvar direct = GFJsonDocumentReader\n'
		)
		methods = (
			'func read(reader, other):\n\treader.parse_text("{}", 0)\n\tother.reader.parse_text("{}", 0)\n'
			'\tself.reader.parse_text("{}", 0)\n\t((self).alias).parse_text("{}", 0)\n'
			'\tself.direct.parse_text("{}", 0)\n\tvar local = self.reader\n\tlocal.parse_text("{}", 0)\n'
		)
		for source in (fields + methods, methods + fields):
			self._audit_fixture("extends RefCounted\n" + source, {"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]})
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual([hit["symbol"] for hit in stats["violation"]], ["GFJsonDocumentReader.parse_text"] * 4)
			self.assertEqual(stats["allowed_count"], 4)
			self.assertTrue(stats["complete"], stats)

	def test_module_api_declared_node_type_and_gf_origin_survive_independently(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		self._audit_fixture(
			'extends Node\nfunc read(other):\n'
			'\tvar service: Node = Gf\n\tservice.has_architecture()\n'
			'\tservice.get_node("/root/Gf").has_architecture()\n'
			'\tself.field.has_architecture()\n\tfield.get_node("/root/Gf").has_architecture()\n'
			'\tservice = other\n\tservice.get_node("/root/Gf").has_architecture()\n'
			'\tself.field = other\n\tfield.get_node("/root/Gf").has_architecture()\n'
			'\t(Gf as Node).has_architecture()\n\tvar cast = (Gf as Node)\n\tcast.has_architecture()\n'
			'var field: Node = Gf\n',
			{"default": "allow", "deny": ["Gf.has_architecture"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
			(line, "Gf.has_architecture") for line in (4, 5, 6, 7, 9, 11, 12, 14)
		])

	def test_module_api_local_namespace_constants_resolve_across_scopes_without_shadow_leaks(self) -> None:
		source = (
			'extends RefCounted\nconst Forward = Services.Tools.Reader\n'
			'func read():\n\tForward.parse_text("{}", 0)\n'
			'\t(Services.Tools.Reader).parse_text("{}", 0)\n'
			'\tvar local = Services.Tools.Reader\n\tlocal.parse_text("{}", 0)\n'
			'func shadow(Services): return Services.Tools.Reader.parse_text("{}", 0)\n'
			'class Services:\n\tclass Tools:\n\t\tconst Reader = preload(PATH)\n'
			'const PATH = "res://addons/gf/kernel/core/gf_json_document_reader.gd"\n'
		)
		self._audit_fixture(source, {"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]})
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([i["line"] for i in stats["violation"]], [4, 5, 7])

	def test_module_api_tracks_static_members_on_known_scripts_and_constructed_instances(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc read():\n'
			'\t(GFJsonDocumentReader as GDScript).parse_text("{}", 0)\n'
			'\tvar instance = GFJsonDocumentReader.new()\n\tinstance.parse_text("{}", 0)\n'
			'\t(GFJsonDocumentReader.new()).parse_text("{}", 0)\n'
			'\tself.reader.parse_text("{}", 0)\n'
			'\tpreload("res://addons/gf/kernel/core/gf_json_document_reader.gd").new().parse_text("{}", 0)\n'
			'\tOther.new().parse_text("{}", 0)\n'
			'var reader = GFJsonDocumentReader.new()\nclass Other:\n\tstatic func parse_text(_s, _n): return {}\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([i["line"] for i in stats["violation"]], [3, 5, 6, 7, 8])

	def test_module_api_inherited_static_calls_stop_at_nearest_local_override(self) -> None:
		for base in ("GFJsonDocumentReader", '"res://addons/gf/kernel/core/gf_json_document_reader.gd"'):
			self._audit_fixture(
				f'extends RefCounted\nclass Base extends {base}:\n'
				'\tstatic func read(): return parse_text("{}", 0)\n'
				'class Child extends Base:\n\tpass\nclass Local extends Child:\n'
				'\tstatic func parse_text(_s: String, _n: Root, _o: Dictionary = {}) -> Dictionary: return {}\n'
				'\tstatic func read_base(): return super.parse_text("{}", 0)\n'
				'class Derived extends Local:\n\tpass\nfunc read():\n'
				'\tChild.parse_text("{}", 0)\n\tChild.new().parse_text("{}", 0)\n'
				'\tLocal.parse_text("{}", 0)\n\tDerived.new().parse_text("{}", 0)\n',
				{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
			)
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertTrue(stats["complete"], stats)
			self.assertEqual([i["line"] for i in stats["violation"]], [3, 8, 12, 13])

	def test_module_api_class_name_and_casts_preserve_local_overrides(self) -> None:
		self._audit_fixture(
			'class_name ProjectReader\nextends GFJsonDocumentReader\n'
			'class Inherited extends ProjectReader:\n\tpass\nclass Local extends Inherited:\n'
			'\tstatic func parse_text(_s: String, _n: Root, _o: Dictionary = {}) -> Dictionary: return {}\n'
			'class Derived extends Local:\n\tpass\nfunc read():\n'
			'\tProjectReader.parse_text("{}", 0)\n'
			'\t(Inherited.new() as GFJsonDocumentReader).parse_text("{}", 0)\n'
			'\t(Derived.new() as GFJsonDocumentReader).parse_text("{}", 0)\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([i["line"] for i in stats["violation"]], [10, 11])

	def test_module_api_uncertain_cast_preserves_evidence_and_respects_mode(self) -> None:
		for mode in ("strict", "report"):
			self._audit_fixture(
				'extends Node\nfunc read(): return (Gf as Custom).has_architecture()\nclass Custom extends Node:\n\tpass\n'
				'func choose(flag): return (Gf if flag else null).has_architecture()\n',
				{"default": "allow", "deny": ["Gf.has_architecture"], "mode": mode},
			)
			result = snapshot.inspect_project(self.project_root).validation_result()
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(result["ok"], mode == "report")
			self.assertFalse(stats["complete"])
			self.assertEqual(stats["violation_count"], 0)
			self.assertEqual([(i["symbol"], i["reason"]) for i in stats["unresolved"]], [
				("Gf", "unresolved_cast"), ("Gf", "conditional_receiver"),
			])

	def test_module_api_git_pointer_is_a_regular_file_but_skipped_directories_still_block(self) -> None:
		pointer = self.project_root / "features/pure/.git"
		for mode in ("strict", "report"):
			self._audit_fixture("extends Node\nfunc read(): return 42\n", {"default": "deny", "mode": mode})
			pointer.write_text("gitdir: ../../.git/modules/pure\n", encoding="utf-8")
			result = snapshot.inspect_project(self.project_root).validation_result()
			stats = result["module_api_analysis"]["modules"][0]
			self.assertTrue(result["ok"], result["drift"])
			self.assertEqual((stats["status"], stats["scanned_scripts"], stats["coverage_issues"]), ("passed", 1, []))
			pointer.unlink()
			pointer.mkdir()
			result = snapshot.inspect_project(self.project_root).validation_result()
			stats = result["module_api_analysis"]["modules"][0]
			self.assertFalse(result["ok"])
			self.assertIn("source_scan_incomplete", stats["coverage_issues"])
			pointer.rmdir()

	def test_module_api_enum_receivers_match_the_engine(self) -> None:
		source = Path(__file__).with_name("module_enums.gd.txt").read_text(encoding="utf-8")
		value = "GFJsonDocumentReader.Root.OBJECT"
		self._audit_fixture(source, {"default": "allow", "deny": [value]})
		output = io.StringIO()
		with contextlib.redirect_stdout(output):
			self.assertEqual(cli.main(["validate", "--project-root", str(self.project_root)]), 1)
		stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
		self.assertEqual(stats["status"], "blocked")
		self.assertFalse(stats["complete"])
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [(n, value) for n in range(9, 16)])
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(16, "dynamic_member"), (17, "dynamic_member")])

	def test_module_api_enum_dynamic_access_checks_the_longest_known_prefix(self) -> None:
		enum = "GFJsonDocumentReader.Root"
		source = (
			'extends RefCounted\nfunc read(key):\n'
			'\tGFJsonDocumentReader.Root[key]\n\tGFJsonDocumentReader.Root.get("OBJECT")\n'
			'\t(GFJsonDocumentReader.Root)["OBJ" + key]\n'
		)
		for rule, status, reason in (
			({"default": "allow", "deny": [enum + ".OBJECT"]}, "blocked", ""),
			({"default": "allow", "deny": [enum + ".OBJECT"], "mode": "report"}, "passed_with_unresolved", ""),
			({"default": "allow", "deny": [enum], "mode": "report"}, "blocked", "deny:" + enum),
			({"default": "deny", "allow": [enum + ".OBJECT"], "mode": "report"}, "passed_with_unresolved", ""),
			({"default": "deny", "allow": ["GFJsonDocumentReader.parse_text"], "mode": "report"}, "blocked", "default_deny"),
		):
			with self.subTest(rule=rule):
				self._audit_fixture(source, rule)
				output = io.StringIO()
				with contextlib.redirect_stdout(output):
					exit_code = cli.main(["validate", "--project-root", str(self.project_root)])
				self.assertEqual(exit_code, int(status == "blocked"))
				result = json.loads(output.getvalue())
				stats = result["module_api_analysis"]["modules"][0]
				self.assertEqual(stats["status"], status)
				self.assertFalse(stats["complete"])
				self.assertEqual(stats["allowed_count"], 0)
				self.assertEqual([i["reason"] for i in stats["unresolved"]], ["dynamic_member"] * 3)
				self.assertEqual([(i["symbol"], i["reason"]) for i in stats["violation"]], [(enum, reason)] * (3 if reason else 0))
				severity = "warning" if rule.get("mode") == "report" else "error"
				self.assertEqual([i["severity"] for i in result["drift"]["issues"] if i["code"] == "module_gf_api_unresolved"], [severity] * 3)

	def test_module_api_enum_aliases_preserve_constants_and_local_shadowing(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nconst Alias = Child.Roots\nclass Child extends Base:\n\tpass\n'
			'class Base:\n\tconst Roots = GFJsonDocumentReader.Root\n\tconst KEY = "OBJECT"\n'
			'func read():\n\tvar roots = Alias\n\troots[&"OBJECT"]\n\t(Child.Roots)[Child.KEY]\n'
			'\tpreload("res://addons/gf/kernel/core/gf_json_document_reader.gd").Root[("OBJECT")]\n'
			'\t(roots).ARRAY\nfunc shadow(Alias): return Alias.OBJECT\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.Root.OBJECT"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([i["line"] for i in stats["violation"]], [10, 11, 12])
		self.assertEqual(stats["allowed"][-1]["symbol"], "GFJsonDocumentReader.Root.ARRAY")

	def test_module_api_node_path_receivers_match_the_engine(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		source = Path(__file__).with_name("module_node_paths.gd.txt").read_text(encoding="utf-8")
		member = "Gf.has_architecture"
		local = "extends Node\nfunc local_nodes():" + source.split("func local_nodes():")[1].split("func direct()")[0]
		for script, denied, expected in (
			(source, member, 9),
			(source.replace("# C:\\", ""), member, 9),
			(local, "Gf", 0),
			(local + "func child(): return $Parent/%Gf\n", "Gf", 0),
			('extends Node\nfunc format_svc(): return "%s" % Gf\n', "Gf", 1),
			('extends Node\nfunc absolute(): return $"/root/Gf".has_architecture()\n', member, 1),
		):
			with self.subTest(script=script, denied=denied):
				self._audit_fixture(script, {"default": "allow", "deny": [denied]})
				output = io.StringIO()
				with contextlib.redirect_stdout(output):
					code = cli.main(["validate", "--project-root", str(self.project_root)])
				result = json.loads(output.getvalue())
				stats = result["module_api_analysis"]["modules"][0]
				self.assertEqual((code, result["ok"]), (int(expected > 0), expected == 0))
				self.assertTrue(stats["complete"], stats)
				self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (expected, 0))
				self.assertTrue(all(i["symbol"] == denied for i in stats["violation"]))
				if not expected:
					self.assertEqual(stats["allowed_count"], 0)

	def test_module_api_string_constants_cross_scopes_without_freezing_mutable_values(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		self._audit_fixture(
			'extends Node\nconst PATH = ^"/root/Gf"\n'
			'func lookup():\n\tconst FIRST = (PATH)\n\tconst NEXT = FIRST\n'
			'\tvar path = NEXT\n\tpath = "Gf"\n\tget_node(path)\n'
			'\treturn [get_node(NEXT), get_node(NEXT).has_architecture()]\n',
			{"default": "allow", "deny": ["Gf"]},
		)
		stats = snapshot.inspect_project(self.project_root).validation_result()["module_api_analysis"]["modules"][0]
		self.assertFalse(stats["complete"])
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(8, "dynamic_path")])
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
			(9, "Gf"), (9, "Gf.has_architecture"),
		])

	def test_module_api_receiver_identity_matches_the_engine(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		source = Path(__file__).with_name("module_receiver_identity.gd.txt").read_text(encoding="utf-8")
		method = "GFJsonDocumentReader.parse_text"
		for mode in ("strict", "report"):
			for script, denied, lines in (
				(source.partition("func fields()")[0], ["Gf"], [18, 25, 26, 27, 28, 29]),
				(source, ["Gf.has_architecture", method], [37, 38, 39, 40, 64, 87]),
				(source.partition("func dispatch()")[0], [method], []),
			):
				self._audit_fixture(script, {"default": "allow", "deny": denied, "mode": mode})
				output = io.StringIO()
				with contextlib.redirect_stdout(output):
					code = cli.main(["validate", "--project-root", str(self.project_root)])
				result = json.loads(output.getvalue())
				stats = result["module_api_analysis"]["modules"][0]
				self.assertEqual([hit["line"] for hit in stats["violation"]], lines)
				unresolved = [] if denied == ["Gf"] else [
					(45, "get_node", "dynamic_path"),
					(49, method, "uncertain_dispatch"),
					(53, method, "uncertain_dispatch"),
					*([(111, method, "uncertain_dispatch")] if script == source else []),
				]
				self.assertEqual([(i["line"], i["symbol"], i["reason"]) for i in stats["unresolved"]], unresolved)
				self.assertEqual(stats["complete"], not unresolved)
				blocked = bool(lines) or mode == "strict"
				self.assertEqual((code, result["ok"]), (int(blocked), not blocked))
				self.assertEqual(stats["status"], "blocked" if blocked else "passed_with_unresolved")

	def test_module_api_node_identity_and_native_branches_match_godot(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		source = Path(__file__).with_name("module_node_identity.gd.txt").read_text(encoding="utf-8")
		# Keep each group below the evidence sample limit so each expression's line is checked.
		nodes, subname_nodes, methods, subname_methods, native = source.split("\n\n\nfunc ", 5)[1:]
		for body, symbol, count in (
			(nodes, "Gf", 8),
			(subname_nodes, "Gf", 6),
			(methods, "Gf.has_architecture", 8),
			(subname_methods, "Gf.has_architecture", 6),
			(native, "Gf", 0),
		):
			script = "extends Node\nfunc " + body + "\n"
			self._audit_fixture(script, {"default": "allow", "deny": [symbol], "mode": "strict"})
			output = io.StringIO()
			with contextlib.redirect_stdout(output):
				code = cli.main(["validate", "--project-root", str(self.project_root)])
			stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
			self.assertEqual(code, int(count > 0))
			self.assertEqual(stats["status"], "blocked" if count else "passed")
			self.assertEqual((stats["violation_count"], stats["unresolved_count"], stats["complete"]), (count, 0, True))
			self.assertEqual([hit["symbol"] for hit in stats["violation"]], [symbol] * count)
			self.assertEqual([hit["line"] for hit in stats["violation"]], [
				line for line, text in enumerate(script.splitlines(), 1) if text.startswith("\t\t") and count
			])

	def test_module_api_array_callback_bindings_match_runtime_and_policy_modes(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		symbol = "Gf.has_architecture"
		source = Path(__file__).with_name("module_array_callbacks.gd.txt").read_text(encoding="utf-8")
		prefix, framework = source.split("func framework()", 1)
		_, unrelated = framework.split("func unrelated()", 1)
		resolver = api_references.Resolver(self.project_root, None, read_json_object(ADDON_ROOT / "knowledge/api_index.json"))
		calls = [i for i, line in enumerate(source.splitlines(), 1) if ".has_architecture()" in line]
		actual = [
			next(n for n in calls if n >= ref.line) for ref in resolver.references(source, "res://features/pure/value.gd")
			if ref.confirmed_symbol == symbol
		]
		self.assertEqual(actual, calls[:34])
		self.assertEqual(len(calls), 50)
		for script, count in ((source, 34), (prefix + "func unrelated()" + unrelated, 0)):
			for mode in ("strict", "report"):
				self._audit_fixture(script, {"mode": mode, "default": "allow", "deny": [symbol]})
				output = io.StringIO()
				with contextlib.redirect_stdout(output):
					code = cli.main(["validate", "--project-root", str(self.project_root)])
				stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
				self.assertEqual(code, int(count > 0), stats)
				self.assertEqual((stats["violation_count"], stats["unresolved_count"], stats["complete"]), (count, 0, True))
				self.assertEqual(stats["status"], "blocked" if count else "passed")

	def test_module_api_container_operations_keep_uncertainty_without_tainting_metadata(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		for expression, unresolved in (
			('Callable(Gf, object).call()', True),
			('Callable((Gf), (object)).callv([])', True),
			('Callable(([Gf, self].front)(), object).call()', True),
			('Callable(self, object).call()', False),
			('Callable(([Gf, self].back)(), object).call()', False),
			('get_node.callv(object).has_architecture()', True),
			('(get_node.callv).callv([object]).has_architecture()', True),
			('Callable(self, &"get_node").callv(object).has_architecture()', True),
			('get_node.bindv(object).call().has_architecture()', True),
			('([self, Gf].get).callv(([0])).has_architecture()', False),
			('((get_node_or_null)).callv((object)).has_architecture()', True),
			('(get_node_and_resource).callv(object)[0].has_architecture()', True),
			('factory(get_node).call("/root/Gf").has_architecture()', False),
			('(get_node).callv((["/root/Local"])).has_architecture()', False),
			('[self, Gf].map(func(x): return {"service": x})[offset].service.has_architecture()', True),
			('[self, Gf].map(func(x): return {"service": x}).filter(predicate)[0].service.has_architecture()', True),
			('[self, Gf].map(func(x): return {"service": [x]}).front().service.back().has_architecture()', False),
			('get_node_and_resource(^"/root/Gf")[offset].has_architecture()', True),
			('get_node_and_resource(^"/root/Gf")[1].has_architecture()', False),
			('get_node_and_resource(^"/root/Gf").back().has_architecture()', False),
			('get_node_and_resource(^"/root/Gf").slice(1).front().has_architecture()', False),
			("[self].map(func(x): return x if offset else Gf).front().has_architecture()", True),
			("[Gf].map(func(x): return self if offset else x).front().has_architecture()", True),
			("[self].map(func(x): var alias = Gf; return alias)[0].has_architecture()", True),
			("[self].map(func(x): var alias = Gf; return alias).size()", False),
			("[self].map(func(x): return [Gf].map(func(y): var z = y; return z)[0])[0].has_architecture()", True),
			("[self].map(func(x): return [self].map(func(y): var z = y; return Gf)[0])[0].has_architecture()", True),
			("[self].map(func(x): return [Gf].filter(func(y): return offset)[0])[0].has_architecture()", True),
			("[self].map(func(x): return Gf if offset else [self].map(func(y): var z = y; return z)[0])[0].has_architecture()", True),
			("[self, Gf].map(func(x): return [self].map(func(y): return x)[0])[0].has_architecture()", False),
			("[Gf].map(func(x): return [self].map(func(x): return x)[0])[0].has_architecture()", False),
			("[self].map(func(x): return [self].map(func(y): var z = y; return z)[0])[0].has_architecture()", False),
			("[self].map(func(x): var Gf = x; return Gf)[0].has_architecture()", False),
			("[Gf].map(func(x): return self).front().has_architecture()", False),
			("[Gf, self].slice(offset).front().has_architecture()", True),
			("([Gf] + object)[offset].has_architecture()", True),
			("(object + [Gf]).back().has_architecture()", True),
			("([self] + object).back().has_architecture()", False),
			("[Gf].slice.callv(object).front().has_architecture()", True),
			("[self, Gf].filter(predicate).duplicate()[0].has_architecture()", True),
			("[Gf].map(predicate).back().has_architecture()", True),
			("[Gf].any(predicate)", True),
			("[Gf].any.callv(object)", True),
			("[Gf].any(func(x): return predicate([x]))", True),
			("[self].any.callv(object)", False),
			("[Gf].find_custom(func(x): return x.has_architecture(), offset)", True),
			("[Gf].find_custom(func(x): return x.has_architecture(), -1)", False),
			("[Gf].filter(func(x): return offset).any(func(x): return x.has_architecture())", True),
			# Both the unknown predicate and the subsequent consumer can independently use Gf.
			("[Gf].filter(predicate).any(func(x): return x.has_architecture())", 2),
			("[Gf].sort_custom(predicate)", False),
			("[Gf].reduce(predicate)", False),
			("[Gf, self].reduce(func(a, x): return a.has_architecture(), object)", True),
			("[Gf, self].reduce(func(a, x): return a, object).has_architecture()", True),
			("[Gf].reduce(func(a, x): return self, object).has_architecture()", True),
			("[self].reduce(func(a, x): return self, object).has_architecture()", False),
			("[self, Gf].map(func(x): return [x][0])[0].has_architecture()", False),
			("[self].reduce(func(a, x): var local = a; return local.has_architecture(), [Gf].front())", True),
			("[self].bsearch_custom(Gf, func(x, y): var local = y; return local.has_architecture())", True),
			("[].reduce(func(a, x): var local = a; return local.has_architecture(), Gf)", False),
			("object.reduce(func(a, x): var local = a; return local.has_architecture(), Gf)", False),
			("[Gf].map(func(x): return predicate(x as Node))[0].has_architecture()", True),
			("[Gf, self].rfind_custom(func(x): return x.has_architecture())", True),
			("[Gf].any(func(x): return predicate(x))", True),
			("[self].any(func(x): return predicate(x))", False),
			("[self].any(predicate)", False),
			("[Gf].map(func(x): return predicate(x))[0].has_architecture()", True),
			("[self].map(func(x): return predicate(x))[0].has_architecture()", False),
			("[Gf].any(func(x): var local = x; return local.has_architecture())", True),
			("[self].any(func(x): var local = x; return local.has_architecture())", False),
			("[Gf].unknown_transform(func(x): return x.has_architecture())", True),
			("[self].unknown_transform(func(x): return x.has_architecture())", False),
			("[self, Gf].map(func(x): return (x as Node) if offset else self)[1].has_architecture()", True),
			("[self].bsearch_custom(Gf, func(x, y): return x.has_architecture(), offset)", True),
			("[self].bsearch_custom(Gf, func(x, y): return x.has_architecture())", False),
			("[Gf].map(func(x): return self).any(func(x): return x.has_architecture())", False),
			("[Gf].all(func(_x): return true)", False),
			("[Gf].find_custom(func(x): return x.has_architecture(), 1)", False),
			("[self, Gf].reduce(func(a, x): return a).has_architecture()", False),
			("[self, Gf].any(func(x): return x.has_architecture())", True),
			("[self, Gf].reduce(predicate).has_architecture()", True),
			("{ Gf: offset }.find_key(0).has_architecture()", True),
			("{ 1: self }.merged({ 1: Gf }, offset).get(1).has_architecture()", True),
			("{ offset: self, 1: Gf }.values().front().has_architecture()", True),
			("[Gf].unknown_transform().front().has_architecture()", True),
			("[self].filter(predicate).front().has_architecture()", False),
			("[Gf].duplicate().size()", False),
			("{ Gf: 1 }.keys().has(self)", False),
			("object.duplicate([Gf])[0].has_architecture()", False),
		):
			source = f"extends Node\nfunc run(offset, predicate, object): return {expression}\n"
			for mode in ("strict", "report"):
				with self.subTest(expression=expression, mode=mode):
					self._audit_fixture(source, {"mode": mode, "default": "allow", "deny": ["Gf.has_architecture"]})
					stats = snapshot.inspect_project(self.project_root).validation_result()["module_api_analysis"]["modules"][0]
					self.assertEqual(stats["complete"], not unresolved, stats)
					self.assertEqual(stats["violation_count"], 0)
					self.assertEqual(stats["unresolved_count"], int(unresolved), stats)
					if unresolved:
						self.assertEqual(stats["status"], "blocked" if mode == "strict" else "passed_with_unresolved")

	def test_module_api_immediate_literal_selections_and_both_conditional_arms(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		member = "Gf.has_architecture"
		source = Path(__file__).with_name("module_literal_receivers.gd.txt").read_text(encoding="utf-8")
		index = read_json_object(ADDON_ROOT / "knowledge/api_index.json")
		resolver = api_references.Resolver(self.project_root, None, index)
		common, *bodies = source.rsplit("\n\n\nfunc ", 4)
		expected = (("exact", 111, 0), ("unrelated", 0, 0), ("branches", 0, 20), ("dynamic", 0, 6))
		for body, (function, denied, uncertain) in zip(bodies, expected, strict=True):
			name = body.split("(")[0]
			script = common + "\n\n\nfunc " + body + "\n"
			# CLI samples are capped. Check every call, including receivers split over several lines.
			calls = [n for n, line in enumerate(script.splitlines(), 1) if "has_architecture" in line and not line.startswith("func ")]
			refs = resolver.references(script, "res://features/pure/value.gd")
			actual = [next(n for n in calls if n >= ref.line) for ref in refs if ref.confirmed_symbol == member]
			self.assertEqual(actual, calls if denied else [], name)
			for mode in ("strict", "report"):
				with self.subTest(function=name, mode=mode):
					self.assertEqual(name, function)
					self._audit_fixture(script, {"default": "allow", "deny": [member], "mode": mode})
					output = io.StringIO()
					with contextlib.redirect_stdout(output):
						code = cli.main(["validate", "--project-root", str(self.project_root)])
					stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
					blocked = denied > 0 or (uncertain > 0 and mode == "strict")
					self.assertEqual(code, int(blocked), stats)
					self.assertEqual(stats["complete"], not uncertain, stats)
					self.assertEqual(stats["status"], "blocked" if blocked else "passed_with_unresolved" if uncertain else "passed")
					self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (denied, uncertain), stats)
					for hit in stats["violation"]:
						self.assertEqual(hit["symbol"], member)
					if uncertain:
						reason = "conditional_receiver" if name == "branches" else "dynamic_index"
						self.assertIn(("Gf", reason), [(hit["symbol"], hit["reason"]) for hit in stats["unresolved"]])

	def test_module_api_grouped_receivers_and_relative_paths_match_godot(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		source = Path(__file__).with_name("module_receiver_boundaries.gd.txt").read_text(encoding="utf-8")
		branches, loaded, parents, children = source.split("\n\n\nfunc ")[1:]
		for body, denied, count, unresolved in (
			(branches, "Gf.has_architecture", 5, 0),
			(loaded, "Gf", 1, 0),
			(parents, "Gf", 0, 4),
			(children, "Gf", 0, 0),
		):
			for mode in ("strict", "report"):
				with self.subTest(function=body.split("(")[0], mode=mode):
					self._audit_fixture("extends Node\nfunc " + body + "\n", {"default": "allow", "deny": [denied], "mode": mode})
					output = io.StringIO()
					with contextlib.redirect_stdout(output):
						code = cli.main(["validate", "--project-root", str(self.project_root)])
					stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
					blocked = count > 0 or (unresolved > 0 and mode == "strict")
					self.assertEqual(code, int(blocked), stats)
					self.assertEqual(stats["status"], "blocked" if blocked else "passed_with_unresolved" if unresolved else "passed")
					self.assertEqual((stats["violation_count"], stats["unresolved_count"], stats["complete"]), (count, unresolved, not unresolved))
					self.assertEqual([i["symbol"] for i in stats["violation"]], [denied] * count)
					self.assertEqual([(i["symbol"], i["reason"]) for i in stats["unresolved"]], [("Gf", "autoload_path")] * unresolved)

	def test_module_api_current_getter_reads_match_bindings_and_overridable_parameters(self) -> None:
		member = "Gf.has_architecture"
		source = Path(__file__).with_name("module_receiver_sources.gd.txt").read_text(encoding="utf-8")
		header, optional = source.split("func optional(")
		for mode in ("strict", "report"):
			rule = {"default": "allow", "deny": [member], "mode": mode}
			self._audit_fixture(header, rule)
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertTrue(stats["complete"])
			self.assertEqual(stats["status"], "blocked")
			self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
				(line, member) for line, text in enumerate(header.splitlines(), 1)
				if "indirect.has_architecture" in text or "receiver.has_architecture" in text
			])
			for params in ("receiver: Node = Gf", "receiver = Gf", "n = [1, 2], receiver = (Gf), other = 0"):
				script = "extends Node\nfunc optional(" + optional.replace("receiver: Node = Gf", params)
				self._audit_fixture(script, rule)
				stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
				self.assertEqual(stats["status"], "blocked" if mode == "strict" else "passed_with_unresolved")
				self.assertEqual((stats["complete"], stats["violation_count"]), (False, 0))
				self.assertEqual([(i["symbol"], i["reason"]) for i in stats["unresolved"]], [(member, "overridable_default")])

	def test_module_api_current_node_reads_and_writes_share_receiver_resolution(self) -> None:
		member = "Gf.has_architecture"
		for receiver in (
			"self", "(self as Node)", 'get_node(".")', 'get_node_or_null(^".:prop")',
			'$"."', '(get_node("./.") as Node)', 'self.get_node(".").get_node(".")', "alias",
		):
			for field in (".service", '["service"]'):
				for write in (True, False):
					target = receiver + field
					lines = ["extends Node", "var service = " + ("self" if write else "Gf"),
						"func run():", "\tvar alias = self"]
					if write:
						lines.append("\t" + target + " = Gf")
					lines.append("\treturn " + ("service" if write else target) + ".has_architecture()")
					self._audit_fixture("\n".join(lines), {"default": "allow", "deny": [member]})
					stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
					self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (1, 0), lines)

	def test_module_api_field_dependency_work_tracks_receiver_size(self) -> None:
		resolver = api_references.Resolver(self.project_root, None, {})
		work: list[int] = []
		for n in (200, 400, 800):
			fields = "".join(f"var field{i} = {i}\n" for i in range(n))
			expr = ", ".join(f"self.field{i}" for i in range(n))
			with mock.patch.object(resolver, "_initializer", wraps=resolver._initializer) as lookup:
				list(resolver.references(f"extends Node\n{fields}var items = [{expr}]\n", "res://fields.gd"))
				# Count tokens actually sent to the expression resolver. Timing is machine-dependent.
				work.append(sum(len(call.args[0]) for call in lookup.call_args_list))
			self.assertGreaterEqual(work[-1], 4 * n)
			self.assertLessEqual(work[-1], 8 * n)
		self.assertLessEqual(work[-1], 5 * work[0])

	def test_module_api_current_node_field_dependencies_survive_declaration_order(self) -> None:
		for receiver in ('get_node(".")', '(self as Node)', '$"."', 'self.get_node(".")'):
			source = (
				f'extends Node\n@onready var service = {receiver}.backing\nvar backing = Gf\n'
				'func run(): return service.has_architecture()\n'
			)
			self._audit_fixture(source, {"default": "allow", "deny": ["Gf.has_architecture"]})
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (1, 0), source)

	def test_module_api_assignment_flow_matches_the_engine_and_cli(self) -> None:
		source = Path(__file__).with_name("module_assignment_flow.gd.txt").read_text(encoding="utf-8")
		member = "Gf.has_architecture"
		for mode in ("strict", "report"):
			self._audit_fixture(source, {"mode": mode, "default": "allow", "deny": [member]})
			output = io.StringIO()
			with contextlib.redirect_stdout(output):
				code = cli.main(["validate", "--project-root", str(self.project_root)])
			result = json.loads(output.getvalue())
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(code, 1)
			self.assertFalse(result["ok"])
			self.assertFalse(stats["complete"])
			self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
				(line, member) for line in (19, 19, 35, 37, 41)
			])
			self.assertEqual({(i["symbol"], i["reason"]) for i in stats["unresolved"]}, {("selected", "ambiguous_alias")})

	def test_module_api_setters_share_destination_resolution_with_direct_writes(self) -> None:
		rule = {"default": "allow", "deny": ["Gf.has_architecture"]}
		header = "extends Node\nconst KEY = &\"active\"\nvar active = self\n"
		for target in (
			"active", "self.active", 'self["active"]', 'self[&"active"]', "(self as Node)[KEY]",
			'get_node(".").active', 'get_node_or_null(".:tag")[KEY]', '$".".active',
		):
			source = (
				header + f"var service:\n\tset(v): {target} = v\n\tget: return active\n"
				"func run():\n\tvar active = self\n\tservice = Gf\n\tself.active.has_architecture()\n"
				"\tservice.has_architecture()\n\tservice = self\n\treturn service.has_architecture()\n"
			)
			self._audit_fixture(source, rule)
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertTrue(stats["complete"], (target, stats))
			self.assertEqual([i["line"] for i in stats["violation"]], [10, 11], target)
		for setter in (
			"var service: set = store\nfunc store(v): self[KEY] = v",
			"var intermediate:\n\tset(v): active = v\nvar service:\n\tset(v): intermediate = v",
		):
			self._audit_fixture(header + setter + "\nfunc run(): service = Gf; return active.has_architecture()\n", rule)
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (1, 0), setter)

	def test_module_api_setter_locals_and_dynamic_destinations_keep_their_own_scope(self) -> None:
		header = "extends Node\nvar key = 'active'\nvar active = self\n"
		for write, reason in (
			("var service:\n\tset(v): var me = self; me.active = v\nfunc run(): service = Gf", "ambiguous_alias"),
			("var service:\n\tset(v): var active = self; active = v\nfunc run(): service = Gf", ""),
			("var service:\n\tset(v): self[key] = v\nfunc run(): service = Gf", "dynamic_member"),
			("func run(): self[key] = Gf", "dynamic_member"),
			("func run(): self[key] = self", ""),
		):
			for mode in ("strict", "report"):
				rule = {"mode": mode, "default": "allow", "deny": ["Gf.has_architecture"]}
				self._audit_fixture(header + write + "; return active.has_architecture()\n", rule)
				result = snapshot.inspect_project(self.project_root).validation_result()
				stats = result["module_api_analysis"]["modules"][0]
				self.assertEqual([i["reason"] for i in stats["unresolved"]], [reason] if reason else [], write)
				self.assertEqual(stats["complete"], not reason)
				self.assertEqual(result["ok"], not reason or mode == "report")

	def test_module_api_branch_exit_joins_final_alias_without_losing_nested_writes(self) -> None:
		for mode in ("strict", "report"):
			rule = {"mode": mode, "default": "allow", "deny": ["Gf.has_architecture"]}
			for field in (True, False):
				header = "extends Node\n" + ("var s\n" if field else "") + "func run(enabled, fallback):\n"
				if not field:
					header += "\tvar s = null\n"
				for branch in (
					"if enabled:\n\t\ts = fallback\n\t\tif s == null: s = Gf",
					"if enabled: s = null; s = Gf",
					"if enabled:\n\t\tif fallback: s = Gf\n\t\telse: s = null",
					"while enabled:\n\t\ts = null\n\t\ts = Gf\n\t\tbreak",
				):
					self._audit_fixture(header + "\t" + branch + "\n\treturn s.has_architecture()\n", rule)
					result = snapshot.inspect_project(self.project_root).validation_result()
					stats = result["module_api_analysis"]["modules"][0]
					self.assertEqual(result["ok"], mode == "report", branch)
					self.assertEqual(stats["status"], "blocked" if mode == "strict" else "passed_with_unresolved")
					self.assertFalse(stats["complete"])
					self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (0, 1), branch)
				# An unconditional overwrite in the same suite kills the earlier binding.
				self._audit_fixture(header + "\tif enabled: s = Gf; s = null\n\treturn s\n", rule)
				stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
				self.assertTrue(stats["complete"])

	def test_module_api_opaque_stores_and_other_instances_do_not_prove_receiver_identity(self) -> None:
		for mode in ("strict", "report"):
			rule = {"mode": mode, "default": "allow", "deny": ["Gf.has_architecture"]}
			self._audit_fixture(
				"extends Node\nvar active = self\nvar service:\n\tset(v): print(v); active = v\n\tget: return active\n"
				"class Parent:\n\tvar service = Gf\nclass Child extends Parent:\n\tpass\n"
				"func run():\n\tservice = Gf\n\tactive.has_architecture()\n\tservice.has_architecture()\n"
				'\tChild.new().service.has_architecture()\n\tChild.new()["service"].has_architecture()\n',
				rule,
			)
			result = snapshot.inspect_project(self.project_root).validation_result()
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(result["ok"], mode == "report")
			self.assertFalse(stats["complete"])
			self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (0, 4))

	def test_module_api_setter_storage_is_distinct_from_the_supplied_argument(self) -> None:
		member = "Gf.has_architecture"
		for setter, arg, violations, unresolved in (
			("service = Gf", "self", 1, 0), ("self.service = self", "Gf", 0, 0),
			("service = value", "Gf", 1, 0), ("service = value", "self", 0, 0),
			("service = Gf; service = self", "self", 0, 1), ("pass", "Gf", 0, 1),
			("backing = Gf", "self", 1, 0), ("backing = self", "Gf", 0, 0),
		):
			getter = "\n\tget: return backing" if setter.startswith("backing") else ""
			source = (
				"extends Node\nvar backing: Node\nvar service: Node:\n"
				f"\tset(value): {setter}{getter}\nfunc run():\n\tvar backing = self\n"
				f"\t(self as Node).service = {arg}\n\treturn service.has_architecture()\n"
			)
			for mode in ("strict", "report"):
				self._audit_fixture(source, {"default": "allow", "mode": mode, "deny": [member]})
				stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
				self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (violations, unresolved), source)

	def test_module_api_getters_distinguish_caller_locals_and_conditional_writes(self) -> None:
		member = "Gf.has_architecture"
		header = (
			"extends Node\nclass Local:\n\tfunc has_architecture(): return 777\n"
			"var backing = Gf\nvar service:\n\tget: return self.backing\nfunc test(flag):\n"
		)
		for body, count, unresolved in (
			("backing = Local.new()", 0, 0),
			("var backing = Local.new()", 1, 0),
			("if flag: self.backing = Local.new()", 0, 1),
		):
			self._audit_fixture(header + "\t" + body + "\n\treturn service.has_architecture()\n", {"default": "allow", "deny": [member]})
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (count, unresolved))
		self._audit_fixture(
			"extends Node\nfunc run():\n\tmatch Gf:\n\t\tvar value when value.has_architecture(): return value.has_architecture()\n",
			{"default": "allow", "deny": [member]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (2, 0))

	def test_module_api_autoload_key_equivalence_and_conflicts_apply_to_both_lookups(self) -> None:
		project = self.project_root / "project.godot"
		original = project.read_text(encoding="utf-8")
		value = '"*res://addons/gf/kernel/core/gf.gd"'
		entry = "Service=" + value
		script = (
			'extends Node\nfunc run():\n\tService.has_architecture()\n'
			'\tget_node("/root/Service").has_architecture()\n'
			'func local(Service): return Service.has_architecture()\n'
		)
		for records, confirmed in (
			('"Service" = ' + value, True),
			(r'"Ser\u0076ice"=' + value, True),
			(entry + "\n" + entry, True),
			(entry + '\n[autoload]\n"Service"=' + value + ' ; same', True),
			(entry + '\n"Service"="*res://project.gd"', False),
			('Service=42\n' + entry, False),
			('"Service"=unexpected', False),
		):
			project.write_text(original + "\n[autoload]\n" + records + "\n", encoding="utf-8")
			for mode in ("strict", "report"):
				with self.subTest(records=records, mode=mode):
					self._audit_fixture(script, {"default": "allow", "deny": ["Gf"], "mode": mode})
					stats = snapshot.inspect_project(self.project_root).validation_result()["module_api_analysis"]["modules"][0]
					self.assertEqual(stats["complete"], confirmed)
					self.assertEqual(stats["status"], "blocked" if confirmed or mode == "strict" else "passed_with_unresolved")
					self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (2, 0) if confirmed else (0, 2))
					self.assertEqual([item["reason"] for item in stats["unresolved"]], [] if confirmed else ["autoload_path"] * 2)

	def test_module_api_branch_identity_is_distinct_from_framework_provenance(self) -> None:
		header = (
			"extends Node\nclass A: var id = 1\nclass B: var id = 2\n"
			"class ServiceHolder: var service = Gf\nfunc run(flag = true):\n"
		)
		for first, second, access, uncertain in (
			("A.new()", "B.new()", ".id", False),
			("A.new()", "A.new()", ".id", False),
			("null", "B.new()", " != null", False),
			("A.new()", "null", ".id", False),
			("self", "Gf", ".has_architecture()", True),
			("A.new()", "Gf", ".has_architecture()", True),
			("ServiceHolder.new()", "A.new()", ".service.has_architecture()", True),
		):
			script = header + f"\tvar item = {first}\n\tif flag: item = {second}\n\treturn item{access}\n"
			for mode in ("strict", "report"):
				with self.subTest(first=first, second=second, mode=mode):
					self._audit_fixture(script, {"default": "allow", "deny": ["Gf.has_architecture"], "mode": mode})
					stats = snapshot.inspect_project(self.project_root).validation_result()["module_api_analysis"]["modules"][0]
					self.assertEqual(stats["complete"], not uncertain)
					self.assertEqual(stats["violation_count"], 0)
					self.assertEqual([item["reason"] for item in stats["unresolved"]], ["ambiguous_alias"] if uncertain else [])

	def test_module_api_copy_constructors_and_random_element_lookup_keep_literal_receivers(self) -> None:
		for expression, denied, unresolved in (
			("Array([Gf])[0]", 1, 0),
			("Array(Array([Gf])).front()", 1, 0),
			('Dictionary({"service": Gf}).service', 1, 0),
			("[Gf].pick_random()", 1, 0),
			("[self, Gf].pick_random()", 0, 1),
			("[self].pick_random()", 0, 0),
			("obj.Array([Gf])[0]", 0, 0),
		):
			script = f"extends Node\nfunc run(obj): return {expression}.has_architecture()\n"
			self._audit_fixture(script, {"default": "allow", "deny": ["Gf.has_architecture"], "mode": "strict"})
			stats = snapshot.inspect_project(self.project_root).validation_result()["module_api_analysis"]["modules"][0]
			self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (denied, unresolved), expression)

	def test_module_api_autoload_settings_use_quoted_config_records(self) -> None:
		project = self.project_root / "project.godot"
		original = project.read_text(encoding="utf-8")
		binding = 'Gf="*res://addons/gf/kernel/core/gf.gd"'
		script = 'extends Node\nfunc test(): return get_node("/root/Gf").has_architecture()\n'
		for record, confirmed in (
			("[autoload]\n" + binding, True),
			("[autoload] ; section\n" + binding, True),
			("[autoload]\n    " + binding + " ; global services", True),
			('[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd;other"', False),
			('[autoload]\n' + binding + '\nGf="*res://local.gd"', False),
			('[application]\ncomment="text\n[autoload]\nGf=invalid\n"\n[autoload]\n' + binding, True),
		):
			for mode in ("strict", "report"):
				project.write_text(original + "\n" + record + "\n", encoding="utf-8")
				self._audit_fixture(script, {"default": "allow", "deny": ["Gf.has_architecture"], "mode": mode})
				stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
				self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (int(confirmed), int(not confirmed)), record)
				self.assertEqual(stats["status"], "blocked" if confirmed or mode == "strict" else "passed_with_unresolved")

	def test_module_api_maps_configured_names_to_catalog_owners_by_script_or_verified_uid(self) -> None:
		project = self.project_root / "project.godot"
		original = project.read_text(encoding="utf-8")
		target = self.project_root / "addons/gf/kernel/core/gf.gd"
		target.parent.mkdir(parents=True, exist_ok=True)
		target.write_text("extends Node\n", encoding="utf-8")
		uid = "uid://dftf1eh06apl0"
		sidecar = target.with_suffix(".gd.uid")
		sidecar.write_text(uid + "\n", encoding="utf-8")
		source = (
			'extends Node\nfunc run():\n\tService.has_architecture()\n'
			'\tget_node("/root/Service").has_architecture()\n'
			'\tget_tree().root.get_node("Other").has_architecture()\n'
			'func local(Service):\n\tService.has_architecture()\n'
		)
		for path in ("res://addons/gf/kernel/core/gf.gd", uid):
			project.write_text(original + f'\n[autoload]\nService="*{path}"\nOther="{path}"\n', encoding="utf-8")
			self._write_uid_export({uid: target})
			for mode in ("strict", "report"):
				self._audit_fixture(source, {"default": "allow", "deny": ["Gf"], "mode": mode})
				output = io.StringIO()
				with contextlib.redirect_stdout(output):
					code = cli.main(["validate", "--project-root", str(self.project_root)])
				stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
				self.assertEqual((code, stats["status"], stats["complete"]), (1, "blocked", True))
				self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]],
					[(line, "Gf.has_architecture") for line in (3, 4, 5)])
		sidecar.write_text("uid://other\n", encoding="utf-8")
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual((stats["complete"], stats["unresolved_count"], stats["violation_count"]), (False, 3, 0))

	def test_module_api_native_property_access_preserves_uncertainty_and_receiver_identity(self) -> None:
		for mode in ("strict", "report"):
			source = (
				'extends Node\nvar service = self\nfunc has_architecture(): return true\n'
				'func run(key, other):\n\tother.set("service", Gf)\n\tself.service.has_architecture()\n'
				'\tset("service", self)\n\tget("service").has_architecture()\n'
				'\tset(key, Gf)\n\tself.get(key).has_architecture()\n'
				'\tset_indexed(^"service:nested", Gf)\n\tget_indexed(^"service:nested").has_architecture()\n'
			)
			self._audit_fixture(source, {"default": "allow", "deny": ["Gf.has_architecture"], "mode": mode})
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual(stats["status"], "blocked" if mode == "strict" else "passed_with_unresolved")
			self.assertEqual((stats["complete"], stats["violation_count"]), (False, 0))
			self.assertEqual([(hit["line"], hit["reason"]) for hit in stats["unresolved"]],
				[(line, "dynamic_member") for line in (9, 10, 11, 12)])

	def test_module_api_field_casts_and_direct_getters_match_godot(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		source = Path(__file__).with_name("module_property_receivers.gd.txt").read_text(encoding="utf-8")
		member = "Gf.has_architecture"
		expected = [
			(i, member) for i, line in enumerate(source.splitlines(), 1)
			if ".has_architecture()" in line and "replaced" not in line
		]
		self.assertEqual(len(expected), 16)
		for mode in ("strict", "report"):
			self._audit_fixture(source, {"default": "allow", "deny": [member], "mode": mode})
			output = io.StringIO()
			with contextlib.redirect_stdout(output):
				code = cli.main(["validate", "--project-root", str(self.project_root)])
			stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
			self.assertEqual((code, stats["status"], stats["complete"]), (1, "blocked", True))
			self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (len(expected), 0))
			self.assertTrue(stats["evidence_truncated"])
			self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]], expected[:8])

	def test_module_api_resolves_the_receiver_before_interpreting_immediate_calls(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		member = "Gf.create_architecture"
		header = (
			'extends Node\nconst METHOD = &"create_architecture"\nvar service = Gf\n'
			'func create_architecture(): return 789\nfunc run(method):\n'
		)
		# Verify every result before report sampling, including nested or callback-delivered values.
		expressions = (
			'call("get_node", "/root/Gf").create_architecture()',
			'callv("get_node", ["/root/Gf"]).create_architecture()',
			'self.call("get_node", "/root/Gf").call(METHOD)',
			'service.call(METHOD)', 'self.service.call("create_architecture")',
			'self.service.callv(METHOD, [])', 'Callable(self.service, "create_architecture").call()',
			'{"service": Gf}.service.call(METHOD)', '{"get_node": Gf}.get_node.call(METHOD)',
			'([Gf].front()).callv(METHOD, [])', 'self["service"].call(METHOD)',
			'get("service").call(METHOD)', '(self.service.create_architecture).call()',
			'[Gf].map(func(v): return v.call(METHOD))',
		)
		source = header + "".join("\t" + expr + "\n" for expr in expressions)
		resolver = api_references.Resolver(self.project_root, None, read_json_object(ADDON_ROOT / "knowledge/api_index.json"))
		hits = list(resolver.references(source, "res://features/pure/value.gd"))
		self.assertFalse([hit for hit in hits if hit.uncertainty])
		self.assertEqual([hit.line for hit in hits if hit.symbol == member], list(range(6, 6 + len(expressions))))
		dynamic = header + '\tservice.call(method)\n\tself.service.callv(method, [])\n\t{"service": Gf}.service.call(method)\n'
		for mode in ("strict", "report"):
			rule = {"default": "allow", "deny": [member], "mode": mode}
			for script, denied, unresolved in ((source, len(expressions), 0), (dynamic, 0, 3)):
				self._audit_fixture(script, rule)
				output = io.StringIO()
				with contextlib.redirect_stdout(output):
					code = cli.main(["validate", "--project-root", str(self.project_root)])
				stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
				self.assertEqual((code, stats["complete"]), (int(bool(denied) or mode == "strict"), not unresolved))
				self.assertEqual((stats["violation_count"], stats["unresolved_count"]), (denied, unresolved))

	def test_module_api_project_autoload_shadows_catalog_default_for_symbols_and_paths(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://local.gd"\nService="*res://addons/gf/kernel/core/gf.gd"\n')
		(self.project_root / "local.gd").write_text('extends Node\nfunc create_architecture(): return 789\n', encoding="utf-8")
		for mode in ("strict", "report"):
			self._audit_fixture(
				'extends Node\nfunc run(method):\n\tGf.create_architecture()\n\tget_node("/root/Gf").call(method)\n'
				'\t$"/root/Gf".create_architecture()\n\tService.create_architecture()\n'
				'\tget_node("/root/Service").call("create_architecture")\n',
				{"default": "allow", "deny": ["Gf"], "mode": mode},
			)
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertTrue(stats["complete"], stats)
			self.assertEqual([item["line"] for item in stats["violation"]], [6, 7])

	def test_module_api_local_getters_and_named_accessors_preserve_return_provenance(self) -> None:
		source = (
			'extends Node\nvar score: int:\n\tget: return 42\nvar ticks: int:\n\tget: return score * 2\n'
			'var empty: Array:\n\tget: return []\nvar state\nvar players:\n\tget: return state.players\n'
			'var text = Gf:\n\tget: return "service"\nvar local: get = value\nfunc value(): return 7\n'
			'var service: get = fetch\nfunc fetch(): return Gf\nvar direct:\n\tget: return Gf\n'
			'func run():\n\tprint(score, ticks, empty.size(), players, text, local)\n'
			'\tservice.has_architecture()\n\tself.direct.call("has_architecture")\n'
		)
		for mode in ("strict", "report"):
			self._audit_fixture(source, {"default": "allow", "deny": ["Gf.has_architecture"], "mode": mode})
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertTrue(stats["complete"], stats)
			self.assertEqual([hit["line"] for hit in stats["violation"]], [21, 22])

	def test_module_api_opaque_getters_keep_reads_unresolved_in_both_modes(self) -> None:
		for declaration in (
			"var service = Gf:\n\tget: return fetch()",
			"var service = Gf:\n\tget:\n\t\tvar result = fetch()\n\t\treturn result",
			"var service:\n\tget:\n\t\tif enabled: return Gf\n\t\treturn self",
			"var service:\n\tget: return Gf if enabled else self",
		):
			source = (
				"extends Node\n" + declaration + "\nfunc fetch(): return Gf\n"
				"func run():\n\treturn service.has_architecture()\n"
			)
			for mode in ("strict", "report"):
				with self.subTest(mode=mode, declaration=declaration):
					self._audit_fixture(source, {"default": "allow", "deny": ["Gf.has_architecture"], "mode": mode})
					stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
					self.assertEqual(stats["status"], "blocked" if mode == "strict" else "passed_with_unresolved")
					self.assertEqual((stats["complete"], stats["violation_count"], stats["unresolved_count"]), (False, 0, 1))
					self.assertEqual(stats["unresolved"][0]["reason"], "ambiguous_alias")

	def test_module_api_node_subnames_do_not_change_traversal_or_imply_a_current_node(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		member = "Gf.has_architecture"
		self._audit_fixture(
			'extends Node\nconst HERE = ^".:prop"\nvar service = Gf.get_node(HERE)\n'
			'func run():\n\tservice.get_node_or_null(".:path/../Gf").has_architecture()\n'
			'\tGf.get_node_or_null("child:prop").has_architecture()\n'
			'\tGf.get_node_or_null("").has_architecture()\n'
			'\tGf.get_node_or_null(":").has_architecture()\n'
			'\tget_node("child:/root/Gf").has_architecture()\n'
			'\tget_node("../Gf:prop").has_architecture()\n'
			'\tGf.get_node_or_null(".::bad").has_architecture()\n'
			'\tget_node_or_null("/root/Gf:p::q").has_architecture()\n',
			{"default": "allow", "deny": [member]},
		)
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [(5, member)])
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(10, "autoload_path")])
		self.assertFalse(report["drift"]["ok"])

	def test_module_api_current_node_aliases_survive_field_and_local_initializers(self) -> None:
		member = "Gf.has_architecture"
		self._audit_fixture(
			'extends Node\nvar service = Gf.get_node(".")\n'
			'func run(flag):\n\tvar local = service.get_node_or_null("./.")\n'
			'\tservice.has_architecture()\n\tlocal.has_architecture()\n'
			'\tif flag: local = Node.new()\n\tlocal.has_architecture()\n',
			{"default": "allow", "deny": [member]},
		)
		stats = snapshot.inspect_project(self.project_root).validation_result()["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [(5, member), (6, member)])
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(8, "ambiguous_alias")])

	def test_module_api_grouped_scene_roots_and_opaque_receivers(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		source = Path(__file__).with_name("module_receiver_identity.gd.txt").read_text(encoding="utf-8")
		self._audit_fixture(
			"extends Node\n" + source[source.index("func tree_paths"):source.index("class Proxy")]
			+ 'func read(other):\n\tGf.get_tree().root.get_node_or_null("Other")\n'
			+ '\treturn (other.get_tree().root).get_node("Gf")\n',
			{"default": "allow", "deny": ["Gf"], "mode": "report"},
		)
		stats = snapshot.inspect_project(self.project_root).validation_result()["module_api_analysis"]["modules"][0]
		self.assertEqual([i["line"] for i in stats["violation"]], [6, 7, 8, 9, 10, 15])
		self.assertEqual([i["reason"] for i in stats["unresolved"]], ["unknown_receiver"])
		self.assertFalse(stats["complete"])

	def test_module_api_only_proven_self_aliases_share_field_writes(self) -> None:
		self._audit_fixture(
			'extends Node\nvar service = null\nfunc run(other):\n\tvar me = self\n'
			'\tme["service"] = Gf\n\tself.service.has_architecture()\n'
			'\tme.service = other\n\tself["service"].has_architecture()\n'
			'\tself.service = Gf\n\tme = other\n\tme.service.has_architecture()\n'
			'\treturn service.has_architecture()\n',
			{"default": "allow", "deny": ["Gf.has_architecture"]},
		)
		stats = snapshot.inspect_project(self.project_root).validation_result()["module_api_analysis"]["modules"][0]
		self.assertEqual([i["line"] for i in stats["violation"]], [6, 12])
		self.assertTrue(stats["complete"], stats)

	def test_module_api_dynamic_node_paths_respect_mode_and_project_methods(self) -> None:
		for mode in ("strict", "report"):
			self._audit_fixture(
				'extends Node\nclass Local:\n\tfunc get_node(_path): return null\n'
				'func run(path: NodePath, button: Button):\n\tvar p = ^"/root/Gf"\n'
				'\tget_node(path)\n\tget_node_or_null(p)\n\tbutton.get_node(path)\n'
				'\tget_node("Gf")\n\tLocal.new().get_node(path)\n\tget_node("sibling/" + str(path))\n',
				{"default": "allow", "deny": ["Gf"], "mode": mode},
			)
			result = snapshot.inspect_project(self.project_root).validation_result()
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(result["ok"], mode == "report")
			self.assertFalse(stats["complete"])
			self.assertEqual(stats["violation_count"], 0)
			self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [
				(line, "dynamic_path") for line in (6, 7, 8, 11)
			])

	def test_module_api_argument_lambdas_and_typed_dispatch_match_the_engine(self) -> None:
		source = Path(__file__).with_name("module_dispatch.gd.txt").read_text(encoding="utf-8")
		member = "GFJsonDocumentReader.parse_text"
		self._audit_fixture(source, {"default": "allow", "deny": [member]})
		output = io.StringIO()
		with contextlib.redirect_stdout(output):
			code = cli.main(["validate", "--project-root", str(self.project_root)])
		stats = json.loads(output.getvalue())["module_api_analysis"]["modules"][0]
		self.assertEqual(code, 1)
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
			(line, member) for line in (32, 37, 45, 64, 65, 98)
		])
		self.assertEqual([(i["line"], i["symbol"], i["reason"]) for i in stats["unresolved"]], [
			*((line, member, "uncertain_dispatch") for line in (17, 21, 25)),
			(54, "reader", "ambiguous_alias"),
			*((line, member, "uncertain_dispatch") for line in (79, 80, 81, 82)),
		])

	def test_module_api_declared_receiver_is_not_a_proven_static_dispatch(self) -> None:
		member = "GFJsonDocumentReader.parse_text"
		for mode in ("strict", "report"):
			self._audit_fixture(
				'extends RefCounted\nvar field: GFJsonDocumentReader\n'
				'func read(reader: GFJsonDocumentReader, other):\n'
				'\tvar alias = reader\n\talias.parse_text("{}", 0)\n'
				'\tfield.parse_text("{}", 0)\n'
				'\tvar local: GFJsonDocumentReader = other\n\tlocal.parse_text("{}", 0)\n'
				'\tvar source = other.get_reader() as GFJsonDocumentReader\n\tsource.parse_text("{}", 0)\n'
				'\tfrom_field.parse_text("{}", 0)\n\treturn (other as GFJsonDocumentReader).parse_text("{}", 0)\n'
				'var from_field = get_reader() as GFJsonDocumentReader\nfunc get_reader(): return null\n',
				{"default": "allow", "deny": [member], "mode": mode},
			)
			result = snapshot.inspect_project(self.project_root).validation_result()
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(result["ok"], mode == "report")
			self.assertEqual(stats["status"], "blocked" if mode == "strict" else "passed_with_unresolved")
			self.assertFalse(stats["complete"])
			self.assertEqual(stats["violation_count"], 0)
			self.assertEqual([(i["line"], i["symbol"], i["reason"]) for i in stats["unresolved"]], [
				(line, member, "uncertain_dispatch") for line in (5, 6, 8, 10, 11, 12)
			])

	def test_module_api_inheritance_and_lambda_captures_match_the_engine(self) -> None:
		source = Path(__file__).with_name("module_scopes.gd.txt").read_text(encoding="utf-8")
		member = "GFJsonDocumentReader.parse_text"
		for denied in (False, True):
			self._audit_fixture(source, {"default": "allow", "deny": [member] if denied else []})
			output = io.StringIO()
			with contextlib.redirect_stdout(output):
				code = cli.main(["validate", "--project-root", str(self.project_root)])
			result = json.loads(output.getvalue())
			stats = result["module_api_analysis"]["modules"][0]
			self.assertEqual(code, int(denied))
			self.assertEqual(result["ok"], not denied)
			self.assertTrue(stats["complete"], stats)
			hits = stats["violation" if denied else "allowed"]
			self.assertEqual([hit["line"] for hit in hits if hit["symbol"] == member], [14, 18, 35, 43])

	def test_module_api_inherited_constants_precede_outer_names_and_feed_forward_aliases(self) -> None:
		source = (
			'extends RefCounted\nconst Reader = Local\nconst Forward = Child.Reader\n'
			'class Child extends Middle:\n\tconst Alias = Reader\n'
			'\tstatic func read():\n\t\tReader.parse_text("{}", 0)\n\t\tAlias.parse_text("{}", 0)\n'
			'\tstatic func shadow():\n\t\tvar Reader = Local\n\t\tReader.parse_text("{}", 0)\n'
			'class Middle extends Base:\n\tpass\nclass Base:\n'
			'\tconst Reader = preload("res://addons/gf/kernel/core/gf_json_document_reader.gd")\n'
			'class Local:\n\tstatic func parse_text(_s, _n): return {}\n'
			'func test(): return Forward.parse_text("{}", 0)\n'
		)
		self._audit_fixture(source, {"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]})
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([hit["line"] for hit in stats["violation"]], [7, 8, 18])

	def test_module_api_inherited_paths_and_constant_base_aliases_resolve_before_use(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nconst Parent = Base\nclass Child extends Parent:\n'
			'\tconst Reader = preload(PATH)\n\tstatic func read(): return Reader.parse_text("{}", 0)\n'
			'class Base:\n\tconst PATH = "res://addons/gf/kernel/core/gf_json_document_reader.gd"\n'
			'func read(): return preload(Child.PATH).parse_text("{}", 0)\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([hit["line"] for hit in stats["violation"]], [5, 8])

	def test_module_api_nearest_declaration_wins_even_while_editing_a_conflicting_class(self) -> None:
		# Godot rejects redeclaring an inherited constant. Check lexical precedence on an incomplete edit.
		self._audit_fixture(
			'extends RefCounted\nclass Base:\n\tconst Reader = GFJsonDocumentReader\n'
			'class Child extends Base:\n\tconst Reader = Local\nclass Derived extends Child:\n'
			'\tstatic func read(): return Reader.parse_text("{}", 0)\n'
			'class Local:\n\tstatic func parse_text(_s, _n): return {}\n'
			'func read(): return Base.Reader.parse_text("{}", 0)\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([hit["line"] for hit in stats["violation"]], [10])

	def test_module_api_nested_captures_keep_local_writes_and_branch_merges_inside_the_lambda(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc run():\n\tvar reader = GFJsonDocumentReader\n'
			'\tvar outer = func(flag):\n\t\tvar inner = func(): reader = null\n'
			'\t\tinner.call()\n\t\treader.parse_text("{}", 0)\n'
			'\t\tif flag: reader = null\n\t\treader.parse_text("{}", 0)\n'
			'\touter.call(false)\n\treturn reader.parse_text("{}", 0)\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([hit["line"] for hit in stats["violation"]], [7, 11])
		self.assertEqual([(hit["line"], hit["reason"]) for hit in stats["unresolved"]], [(9, "ambiguous_alias")])

	def test_module_api_lambda_can_rebind_a_local_but_still_mutate_a_shared_field(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nvar field = GFJsonDocumentReader\nfunc run():\n'
			'\tvar reader = null\n\tvar write = func():\n\t\treader = GFJsonDocumentReader\n'
			'\t\treader.parse_text("{}", 0)\n\t\tself.field = null\n'
			'\twrite.call()\n\tif reader: reader.parse_text("{}", 0)\n\tif field: field.parse_text("{}", 0)\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([hit["line"] for hit in stats["violation"]], [7])
		self.assertEqual({item["symbol"] for item in stats["unresolved"]}, {"field"})

	def test_module_api_literal_source_names_keep_ownership_and_per_module_coverage(self) -> None:
		data = self._audit_fixture("extends Node\n", {"default": "deny"})
		app, pure = data["architecture"]["modules"]
		app["gf_api"] = {"default": "allow"}
		contract = self.project_root / DEFAULT_CONTRACT_PATH
		contract.write_text(json.dumps(data), encoding="utf-8")
		root = self.project_root / "features/pure"
		(root / "part[0]").mkdir()
		(root / "value.gd").rename(root / "value[0].gd")
		nested = root / "part[0]/value.gd"
		nested.write_text("extends Node\n", encoding="utf-8")
		result = snapshot.inspect_project(self.project_root).validation_result()
		self.assertTrue(result["ok"], result["drift"])
		self.assertEqual(result["module_api_analysis"]["modules"][1]["scanned_scripts"], 2)
		for path in (nested, root / "value[0].gd"):
			path.write_text("extends Node\nfunc run(): return Gf.has_architecture()\n", encoding="utf-8")
		result = snapshot.inspect_project(self.project_root).validation_result()
		stats = result["module_api_analysis"]["modules"][1]
		self.assertFalse(result["ok"])
		self.assertTrue(stats["complete"])
		self.assertEqual({item["source_path"] for item in stats["violation"]}, {
			"res://features/pure/part[0]/value.gd", "res://features/pure/value[0].gd",
		})
		cut = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root), max_script_bytes=16)
		app_stats, pure_stats = cut["module_api_analysis"]["modules"]
		self.assertTrue(app_stats["complete"])
		self.assertIn("source_scan_incomplete", pure_stats["coverage_issues"])
		pure["roots"] = ["res://features/pure/part[0]"]
		contract.write_text(json.dumps(data), encoding="utf-8")
		self.assertFalse(load_contract(self.project_root)["ok"])

	def test_module_api_rebinds_self_and_bare_members_in_the_same_method_only(self) -> None:
		call = '.load("res://addons/gf/kernel/core/gf_json_document_reader.gd").parse_text("{}", 0)'
		local = 'class Local:\n\tfunc load(_path): return self\n\tfunc parse_text(_text, _n): return {}\n'
		for initial, replacement, changed in (("null", "ResourceLoader", True), ("ResourceLoader", "Local.new()", False)):
			source = f"extends RefCounted\n{local}var loader = {initial}\n"
			expected = []
			for index, lhs in enumerate(("loader", "self.loader", "(self).loader")):
				source += f"func change_{index}():\n\t{lhs} = {replacement}\n"
				for rhs in ("loader", "self.loader"):
					source += f"\t{rhs}{call}\n"
					if changed:
						expected.append(source.count("\n"))
			source += f"func untouched(): return self.loader{call}\n"
			if not changed:
				expected.append(source.count("\n"))
			self._audit_fixture(source, {"default": "deny"})
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertTrue(stats["complete"], stats)
			self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
				(line, "GFJsonDocumentReader.parse_text") for line in expected
			])

	def test_module_api_field_writes_respect_shadows_and_conditional_flow(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nvar reader = null\nfunc write(reader, other, flag):\n'
			'\tself.reader = GFJsonDocumentReader\n\treader.parse_text("{}", 0)\n'
			'\tother.reader = null\n\tself.reader.parse_text("{}", 0)\n'
			'\tif flag:\n\t\tself.reader = other\n\tself.reader.parse_text("{}", 0)\n'
			'\tself.reader = other\n\tself.reader.parse_text("{}", 0)\n'
			'func untouched(): return reader.parse_text("{}", 0)\n',
			{"default": "deny"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
			(4, "GFJsonDocumentReader"), (7, "GFJsonDocumentReader.parse_text"),
		])
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(10, "ambiguous_alias")])

	def test_module_api_field_types_precede_methods_and_local_class_definitions(self) -> None:
		fields = 'var target: Node\nvar button: Button = null\nvar ui: UI\nvar local: Local\nvar other: Object\n'
		method = (
			'func read():\n\ttarget.get_node("/root/Gf").has_architecture()\n'
			'\tself.target.get_node("/root/Gf").has_architecture()\n'
			'\tbutton.get_node("/root/Gf").has_architecture()\n'
			'\tself.ui.get_node_or_null("/root/Gf").has_architecture()\n'
			'\tlocal.get_node("/root/Gf")\n\tother.get_node("/root/Gf")\n'
		)
		classes = 'class UI extends Node:\n\tpass\nclass Local:\n\tfunc get_node(_path): return null\n'
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		for source in (fields + method, method + fields):
			self._audit_fixture("extends Node\n" + source + classes, {"default": "allow"})
			stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual([i["symbol"] for i in stats["allowed"]], ["Gf.has_architecture"] * 4)
			self.assertEqual([i["reason"] for i in stats["unresolved"]], ["unknown_receiver"])

	def test_module_api_uses_declared_and_initialized_receivers_for_member_rules(self) -> None:
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		self._audit_fixture(
			'extends Node\n@onready var first = get_node("/root/Gf")\nvar alias = null\n'
			'func read(injected):\n\tfirst.has_architecture()\n\tself.second.has_architecture()\n'
			'\tself.target = injected\n\talias = (self.target)\n\tself.alias.get_node("/root/Gf").has_architecture()\n'
			'@onready var second = $"/root/Gf"\nvar target: Node\nclass Inner:\n'
			'\tfunc read(): return node.get_node("/root/Gf").has_architecture()\n'
			'\tvar node: UI\nclass UI extends Node:\n\tpass\n',
			{"default": "allow", "deny": ["Gf.has_architecture"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([i["symbol"] for i in stats["allowed"]], ["Gf", "Gf"])
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
			(line, "Gf.has_architecture") for line in (5, 6, 9, 13)
		])

	def test_module_api_grouped_node_receivers_preserve_uncertainty(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc read(other, button: Button):\n'
			'\t((self)).get_node("/root/Gf").has_architecture()\n'
			'\t(((button))).get_node_or_null((NodePath(("/root/./Gf")))).has_architecture()\n'
			'\t((other)).get_node("/root/Gf").has_architecture()\n'
			'\t((other.button)).get_node("/root/Gf").has_architecture()\n'
			'\t((other.proxy(self))).get_node("/root/Gf").has_architecture()\n'
			'\t((Local.new())).get_node("/root/Gf").has_architecture()\n'
			'class Local:\n\tfunc get_node(_path): return self\n\tfunc has_architecture(): return true\n',
			{"default": "allow"},
		)
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([i["line"] for i in stats["allowed"]], [3, 4])
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(n, "unknown_receiver") for n in (5, 6, 7)])

	def test_module_api_decodes_gdscript_literals_and_follows_only_constant_paths(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc run():\n'
			'\tload("res://addons/\\u0067f/kernel/base/gf_command.gd")\n'
			'\tload("res://addons/\\U000067f/kernel/base/gf_command.gd")\n'
			'\tload("res://addons/\\\ngf/kernel/base/gf_command.gd")\n'
			'\tpreload((PATH))\n\tconst LOCAL = r"res://icon.svg"\n\tResourceLoader.load(LOCAL)\n'
			'\tload(variable)\nfunc shadow(PATH): return load(PATH)\n'
			'const PATH = ("res://addons/gf/kernel/base/gf_command.gd")\nvar variable = PATH\n'
			'func typed():\n\tload(self.PATH)\n\tload(StringName(PATH))\n'
			'\tload(^"res://addons/gf/kernel/base/gf_command.gd")\n',
			{"default": "deny"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
			(n, "GFCommand") for n in (3, 4, 5, 7, 15, 16, 17)
		])
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(10, "dynamic_path"), (11, "dynamic_path")])

	def test_module_api_field_cycles_do_not_hide_independent_references(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc read():\n\tunknown.parse_text("{}", 0)\n\tknown.parse_text("{}", 0)\n'
			'var unknown = cycle\nvar cycle = unknown\nvar known = GFJsonDocumentReader\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertFalse(stats["complete"])
		self.assertEqual(stats["unresolved"][0]["reason"], "ambiguous_alias")
		self.assertEqual([hit["line"] for hit in stats["violation"]], [4])

	def test_module_api_unknown_native_loads_only_block_opted_in_modules(self) -> None:
		source = (
			'extends RefCounted\nfunc read(path):\n\tload(path).parse_text("{}", 0)\n'
			'\tResourceLoader.load((path), "GDScript")\n\tvar loader = ResourceLoader\n'
			'\tloader.load_threaded_request("res://assets/" + path)\n\tloader.load_threaded_get(path)\n'
			'\tload(("res://local.gd"))\n\tload(&"res://local.gd")\n'
			'func local(ResourceLoader, path):\n\tResourceLoader.load(path)\n\tself.load(path)\n'
			'func load(_path): return null\n'
		)
		self._audit_fixture(source, {"default": "allow"})
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(hit["line"], hit["reason"]) for hit in stats["unresolved"]], [(n, "dynamic_path") for n in (3, 4, 6, 7)])
		self.assertEqual(stats["violation_count"], 0)
		self.assertFalse(stats["complete"])
		self.assertFalse(report["drift"]["ok"])
		self.assertEqual(report["project"]["api_package_policy_analysis"]["observation_count"], 0)
		(self.project_root / "features/pure/value.gd").rename(self.project_root / "features/app/value.gd")
		clear = snapshot.build_snapshot(self.project_root)
		self.assertTrue(clear["project"]["module_api_analysis"]["complete"])
		self.assertTrue(clear["drift"]["ok"], clear["drift"])

	def test_module_api_loader_base_depends_on_call_form(self) -> None:
		script = "addons/gf/kernel/core/gf_json_document_reader.gd"
		self._audit_fixture(
			'extends Node\nfunc run():\n'
			f'\tload("{script}").parse_text("{{}}", 0)\n'
			f'\tResourceLoader.load("{script}").parse_text("{{}}", 0)\n'
			f'\tpreload("../../{script}").parse_text("{{}}", 0)\n'
			f'\tpreload("{script}")\n\tload("features/pure/{script}")\n'
			f'\tvar loader = ResourceLoader\n\tloader.load("./{script}").parse_text("{{}}", 0)\n',
			{"default": "deny"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]], [
			(line, "GFJsonDocumentReader.parse_text") for line in (3, 4, 5, 9)
		])

	def test_module_api_resolves_class_initializers_before_method_bodies(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc read():\n\tReader.parse_text("{}", 0)\n\tOther.parse_text("{}", 0)\n'
			'\tDirect.parse_text("{}", 0)\nfunc shadow(Reader): return Reader.parse_text("{}", 0)\n'
			'const Reader = (Source)\nconst Source = Middle\nconst Middle = (preload("../../addons/gf/kernel/core/gf_json_document_reader.gd"))\n'
			'var Other = ((GFJsonDocumentReader))\nvar Direct = load("addons/gf/kernel/core/gf_json_document_reader.gd")\n'
			'class Local:\n\tfunc read(): return Reader.parse_text("{}", 0)\n\tvar Reader = LocalReader.new()\n'
			'class LocalReader:\n\tfunc parse_text(_text, _n): return 42\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertTrue(stats["complete"], stats)
		self.assertEqual([hit["line"] for hit in stats["violation"]], [3, 4, 5])
		self.assertEqual(stats["allowed_count"], 5)

	def test_module_api_unresolved_class_aliases_cannot_disappear(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc read(): return Reader.parse_text("{}", 0)\n'
			'var Reader = Source\nvar Source = load("uid://missing")\n',
			{"default": "allow"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertFalse(stats["complete"])
		self.assertEqual([hit["line"] for hit in stats["unresolved"]], [2, 3, 4])

	def test_module_api_node_paths_and_native_subclasses(self) -> None:
		self._audit_fixture(
			'extends Node2D\nfunc read(button: Button, obj):\n'
			'\tget_node("/root//Gf").has_architecture()\n'
			'\tself.get_node_or_null(^"/root/./Gf").has_architecture()\n'
			'\tbutton.get_node(NodePath("//root/Gf/")).has_architecture()\n'
			'\t$"/root/./Gf".has_architecture()\n'
			'\tobj.get_node("/root//Gf").has_architecture()\n'
			'\tget_node("/root/other/../Gf").has_architecture()\n'
			'class UI extends Control:\n\tfunc read(): return get_node("/root/Gf").has_architecture()\n',
			{"default": "allow"},
		)
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["allowed"]], [
			(line, "Gf.has_architecture") for line in (3, 4, 5, 6, 10)
		])
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [
			(7, "unknown_receiver"), (8, "autoload_path"),
		])

	def test_module_api_loader_options_keep_literal_path_and_receiver(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc read(path):\n'
			'\tResourceLoader.load("res://addons/gf/kernel/base/gf_command.gd", "GDScript").new()\n'
			'\tResourceLoader.load(\n\t\t"res://addons/gf/kernel/core/gf_json_document_reader.gd",\n'
			'\t\tstr("GDScript"), ResourceLoader.CACHE_MODE_REUSE\n\t).parse_text("", 0)\n'
			'\tResourceLoader.load("res://addons/gf/" + path, "GDScript")\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([x["symbol"] for x in stats["allowed"]], ["GFCommand"])
		self.assertEqual([x["symbol"] for x in stats["violation"]], ["GFJsonDocumentReader.parse_text"])
		self.assertEqual([x["reason"] for x in stats["unresolved"]], ["dynamic_path"])

	def test_module_api_inline_parameter_bindings_end_with_their_function(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc run(GFCommand): return GFCommand + 1\n'
			'func test():\n\tvar add_one = func(GFCommand): return GFCommand + 1\n'
			'\tvar mapped = [1].map(func(GFCommand): return GFCommand + 1)\n'
			'\treturn [add_one.call(41), mapped, GFCommand.new()]\n'
			'func typed(GFCommand: GFCommand): return GFCommand\n',
			{"default": "deny"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(x["line"], x["symbol"]) for x in stats["violation"]], [(6, "GFCommand"), (7, "GFCommand")])
		self.assertTrue(stats["complete"])

	def test_module_api_inherited_enum_uses_the_referenced_class_package(self) -> None:
		name = "GFActionExecution.Status.SUCCEEDED"
		data = self._audit_fixture(f"extends Node\nfunc get_status(): return {name}\n", {"default": "deny", "allow": [name]})
		path = self.project_root / DEFAULT_CONTRACT_PATH
		data["framework"]["package_usage"]["allowed"].append("gf.extension.action_queue")
		path.write_text(json.dumps(data), encoding="utf-8")
		contract = load_contract(self.project_root)
		self.assertTrue(contract["ok"], contract["issues"])
		result = api_policy.analyze_api_package_policy(self.project_root, contract)
		stats = result["module_api_analysis"]["modules"][0]
		self.assertEqual([(x["symbol"], x["package_id"]) for x in stats["allowed"]], [(name, "gf.extension.action_queue")])
		data["framework"]["package_usage"]["allowed"].remove("gf.extension.action_queue")
		path.write_text(json.dumps(data), encoding="utf-8")
		result = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))
		self.assertEqual(result["module_api_analysis"]["modules"][0]["violation"][0]["reason"], "package_usage")

	def test_module_api_inherited_members_respect_nearest_declaration(self) -> None:
		classes = {
			"GFParent": {"visibility": "public", "members": [
				{"kind": "func", "name": "factory", "static": True, "visibility": "public"},
				{"kind": "const", "name": "LIMIT", "visibility": "public"},
				{"kind": "const", "name": "HIDDEN", "visibility": "public"},
				{"kind": "enum", "name": "Status", "values": ["OLD"], "visibility": "public"},
				{"kind": "func", "name": "instance", "visibility": "public"},
			]},
			"GFChild": {"extends": "GFParent", "visibility": "public", "members": [
				{"kind": "const", "name": "HIDDEN", "visibility": "private"},
				{"kind": "enum", "name": "Status", "values": ["NEW"], "visibility": "public"},
			]},
			"GFLeaf": {"extends": "GFChild", "visibility": "public", "members": []},
		}
		symbols = api_references.public_symbols({"classes": classes})
		self.assertEqual(
			{name for name in symbols if name.startswith("GFLeaf.")},
			{"GFLeaf.factory", "GFLeaf.LIMIT", "GFLeaf.Status", "GFLeaf.Status.NEW"},
		)

	def test_module_api_inline_suites_keep_locals_and_parameters_inside_their_block(self) -> None:
		lines = [
			"extends RefCounted",
			"func test():",
			"\tif false: var GFJsonDocumentReader = null",
			'\tvar parsed = GFJsonDocumentReader.parse_text("{}", 0)',
			"\tif false:",
			"\t\tvar GFJsonDocumentReader = null",
			'\tparsed = GFJsonDocumentReader.parse_text("{}", 0)',
			"\tfor GFJsonDocumentReader in [41]: print(GFJsonDocumentReader + 1)",
			"\tfor GFJsonDocumentReader in [41]:",
			"\t\tprint(GFJsonDocumentReader + 1)",
			"func inline_read(GFJsonDocumentReader): var n = 1; return GFJsonDocumentReader + n",
			"func block_read(GFJsonDocumentReader):",
			"\tvar n = 1",
			"\treturn GFJsonDocumentReader + n",
			"func read(): var GFJsonDocumentReader = 41; return GFJsonDocumentReader + 1",
			'func final_read(): return GFJsonDocumentReader.parse_text("{}", 0)',
		]
		self._audit_fixture("\n".join(lines) + "\n", {"default": "deny"})
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]], [
			(line, "GFJsonDocumentReader.parse_text") for line in (4, 7, 16)
		])
		self.assertTrue(stats["complete"])
		self.assertFalse(report["drift"]["ok"])

	def test_module_api_match_bindings_end_before_the_next_arm(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc read(value):\n\tmatch value:\n'
			'\t\t[var GFJsonDocumentReader] when GFJsonDocumentReader > 0:\n'
			'\t\t\treturn GFJsonDocumentReader + 1\n'
			'\t\t{"x": var GFJsonDocumentReader}: return GFJsonDocumentReader\n'
			'\t\t_:\n\t\t\treturn GFJsonDocumentReader.parse_text("{}", 0)\n',
			{"default": "deny"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]], [(8, "GFJsonDocumentReader.parse_text")])
		self.assertTrue(stats["complete"])

	def test_module_api_distinguishes_builtin_load_from_resource_loader(self) -> None:
		path = "res://addons/gf/kernel/base/gf_command.gd"
		self._audit_fixture(
			'extends RefCounted\nfunc local(ResourceLoader):\n'
			f'\treturn ResourceLoader.load("{path}")\n'
			f'func inline_loader(ResourceLoader): var n = 1; return ResourceLoader.load("{path}") + n\n'
			f'func global_loader(): return ResourceLoader.load("{path}", "GDScript")\n'
			f'func direct(load): return load("{path}")\n'
			f'func grouped(): return (ResourceLoader).load("{path}")\n'
			f'func shadowed(ResourceLoader): return (ResourceLoader).load("{path}")\n'
			f'func alias(): var loader = ResourceLoader; return loader.load("{path}")\n',
			{"default": "deny"},
		)
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]], [(line, "GFCommand") for line in (5, 6, 7, 9)])
		self.assertTrue(stats["complete"])
		self.assertEqual(report["project"]["api_package_policy_analysis"]["observation_count"], 4)

	def test_module_api_bindings_match_the_engine(self) -> None:
		source = Path(__file__).with_name("module_bindings.gd.txt").read_text(encoding="utf-8")
		self._audit_fixture(source, {"default": "deny"})
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]], [
			(10, "GFCommand"), (56, "GFCommand"), (76, "GFJsonDocumentReader.parse_text"),
		])
		self.assertTrue(stats["complete"], stats)
		self.assertEqual(report["project"]["api_package_policy_analysis"]["observation_count"], 3)

	def test_module_api_requires_evidence_for_node_lookups(self) -> None:
		self._audit_fixture(
			'extends Node\nfunc run(other, node: Node):\n'
			'\tvar local = Custom.new()\n\tlocal.get_node("/root/Gf").get_architecture()\n'
			'\tother.get_node("/root/Gf").get_architecture()\n'
			'\tnode.get_node_or_null("/root/Gf").get_architecture()\n'
			'\tself.get_node("/root/Gf").get_architecture()\n'
			'class Custom:\n\tfunc get_node(_path): return self\n\tfunc get_architecture(): return 42\n',
			{"default": "allow", "deny": ["Gf.get_architecture"]},
		)
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://addons/gf/kernel/core/gf.gd"\n')
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["reason"]) for i in stats["unresolved"]], [(5, "unknown_receiver")])
		self.assertEqual([i["line"] for i in stats["violation"]], [6, 7])
		self.assertFalse(stats["complete"])
		self.assertEqual(report["project"]["api_package_policy_analysis"]["observation_count"], 2)

	def test_module_api_multiline_lambda_and_forward_framework_alias(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc run():\n\tvar a = [1].map(func(v):\n'
			'\t\tvar GFCommand = v\n\t\treturn GFCommand\n\t)\n'
			'\tvar b = [2].map(func(v): var Gf = v; return [Gf].map(func(n): var GFCommand = n; return GFCommand))\n'
			'\treturn [a, b, reader.parse_text("{}", 0).ok]\nvar reader = GFJsonDocumentReader\n',
			{"default": "allow", "deny": ["GFJsonDocumentReader.parse_text"]},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [(8, "GFJsonDocumentReader.parse_text")])
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["allowed"]], [(9, "GFJsonDocumentReader")])
		self.assertTrue(stats["complete"])

	def test_module_api_lambda_bindings_and_literal_keys_preserve_real_expressions(self) -> None:
		self._audit_fixture(
			'extends RefCounted\nfunc run():\n'
			'\tvar a = [1].map(func(n): var GFCommand = n; return GFCommand)\n'
			'\tvar b = [func(): var Gf = 1; return Gf, func(): return Gf.get_architecture()]\n'
			'\tvar c = {Gf = Gf.get_architecture(), GFCommand = GFCommand.new()}\n'
			'\treturn {GFCommand: a, "b": b, "c": c}\n',
			{"default": "deny"},
		)
		stats = snapshot.build_snapshot(self.project_root)["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(i["line"], i["symbol"]) for i in stats["violation"]], [
			(4, "Gf.get_architecture"), (5, "Gf.get_architecture"), (5, "GFCommand"), (6, "GFCommand"),
		])
		self.assertTrue(stats["complete"])

	def test_module_api_normalizes_equivalent_load_paths_and_installed_uids(self) -> None:
		script = "addons/gf/kernel/core/gf_json_document_reader.gd"
		uid = (ROOT / (script + ".uid")).read_text(encoding="utf-8").strip()
		paths_to_load = (
			"res://" + script, "../../" + script, uid, "res://addons/./gf/kernel/core/gf_json_document_reader.gd",
			"res://addons/gf/../gf/kernel/core/gf_json_document_reader.gd",
		)
		source = "extends Node\nfunc read():\n" + "".join(
			f'\tpreload("{path}").parse_text("{{}}", 0)\n' for path in paths_to_load
		)
		data = self._audit_fixture(source, {"default": "deny"})
		target = self.project_root / script
		target.parent.mkdir(parents=True, exist_ok=True)
		for file in (script, script + ".uid"):
			shutil.copyfile(ROOT / file, self.project_root / file)
		self._write_uid_export({uid: target})
		symbol = "GFJsonDocumentReader.parse_text"
		for case, allow in (("violation", []), ("allowed", [symbol])):
			data["architecture"]["modules"][1]["gf_api"]["allow"] = allow
			(self.project_root / DEFAULT_CONTRACT_PATH).write_text(json.dumps(data), encoding="utf-8")
			report = snapshot.build_snapshot(self.project_root)
			stats = report["project"]["module_api_analysis"]["modules"][0]
			self.assertEqual([(x["line"], x["symbol"]) for x in stats[case]], [(n, symbol) for n in range(3, 8)])
			self.assertEqual(report["project"]["api_package_policy_analysis"]["observation_count"], 5)
			self.assertTrue(stats["complete"])
			self.assertEqual(report["drift"]["ok"], bool(allow))
		target.unlink()
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([hit["line"] for hit in stats["unresolved"]], [5])
		self.assertFalse(stats["complete"])
		self.assertFalse(report["drift"]["ok"])

	def test_module_api_static_paths_are_scoped_to_source_and_ambiguous_uids_block(self) -> None:
		self._audit_fixture(
			'extends "../../addons/gf/kernel/base/gf_command.gd"\n'
			'func run():\n'
			'\tResourceLoader.load("addons/./gf/kernel/base/gf_command.gd", "GDScript")\n'
			'\tpreload("uid://duplicate")\n\tload("uid://missing")\n'
			'\tload("res://addons/./gf/" + name)\n\tload("local.gd")\n',
			{"default": "deny"},
		)
		for script in ("addons/gf/kernel/base/gf_command.gd", "addons/gf/kernel/core/gf_json_document_reader.gd"):
			target = self.project_root / script
			target.parent.mkdir(parents=True, exist_ok=True)
			target.write_text("extends RefCounted\n", encoding="utf-8")
			target.with_suffix(".gd.uid").write_text("uid://duplicate\n", encoding="utf-8")
		report = snapshot.build_snapshot(self.project_root)
		stats = report["project"]["module_api_analysis"]["modules"][0]
		self.assertEqual([(hit["line"], hit["symbol"]) for hit in stats["violation"]], [(1, "GFCommand"), (3, "GFCommand")])
		self.assertEqual([hit["line"] for hit in stats["unresolved"]], [4, 5, 6])
		self.assertFalse(stats["complete"])

	def test_module_api_rule_diagnostics(self) -> None:
		data = self._audit_fixture("", {"default": "allow"})
		module = data["architecture"]["modules"][1]
		for extra, code in (
			({"allow": ["GFJsonDocumentReader.unknown"]}, "unknown_gf_api_symbol"),
			({"allow": ["GFJsonDocumentReader.Root.MISSING"]}, "unknown_gf_api_symbol"),
			({"allow": ["Gf.get_architecture"], "deny": ["Gf"]}, "gf_api_policy_overlap"),
		):
			module["gf_api"] = {"default": "deny", **extra}
			self.assertIn(code, {i["code"] for i in validate_contract_data(data, self.project_root)})
		module["ownership"] = "generated"
		self.assertIn("gf_api_generated_module", {i["code"] for i in validate_contract_data(data, self.project_root)})

	def test_package_sources_share_bindings_without_member_or_callback_analysis(self) -> None:
		resource = "res://addons/gf/standard/foundation/variant/gf_variant_data.gd"
		with (self.project_root / "project.godot").open("a", encoding="utf-8") as stream:
			stream.write('\n[autoload]\nGf="*res://local.gd"\nService="*res://addons/gf/kernel/core/gf.gd"\n')
		script = (
			'extends Node\nconst PATH = "' + resource + '"\n'
			'func local(GFVariantData): return GFVariantData.has_exact_fields({}, [])\n'
			'func run():\n\tprint(PATH, Gf, get_node("/root/Gf"))\n'
			'\tGFVariantData.has_exact_fields({}, [])\n'
			'\tpreload("' + resource + '").has_exact_fields({}, [])\n'
			'\tResourceLoader.load(PATH)\n\tService.create_architecture()\n'
			'\tcall("get_node", "/root/Service").create_architecture()\n'
			'\t[1, 2].map(func(n): return n + 1)\n'
		)
		data = self._audit_fixture(script, {"default": "allow"})
		contract = self.project_root / DEFAULT_CONTRACT_PATH
		def observed() -> list[tuple[int, str, str]]:
			analysis = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))
			self.assertTrue(analysis["complete"])
			return [(i["line"], i["owner_name"], i["policy"]) for i in analysis["observations"]]
		expected = [(n, "GFVariantData", "outside_policy") for n in (6, 7, 8)] + [(n, "Gf", "allowed") for n in (9, 10)]
		self.assertEqual(observed(), expected)
		del data["architecture"]["modules"][1]["gf_api"]
		contract.write_text(json.dumps(data), encoding="utf-8")
		with (
			mock.patch.object(api_references, "selections", side_effect=AssertionError("deep container flow")),
			mock.patch.object(api_references, "public_symbols", side_effect=AssertionError("member index")),
			mock.patch.object(api_references.Resolver, "_member", side_effect=AssertionError("member lookup")),
		):
			self.assertEqual(observed(), expected)

	def test_issue_121_package_policy_maps_exact_classes_and_autoloads_without_install_state(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["package_presence"]["required"] = ["gf.kernel", "gf.standard.settings"]
		contract["framework"]["package_usage"]["allowed"] = list(dict.fromkeys(contract["framework"]["package_presence"]["required"] + ["gf.standard.settings.storage"]))
		contract["framework"]["package_usage"]["forbidden"] = ["gf.tool.project_layout"]
		contract["architecture"]["source_domains"] = [
			{"root": "res://tests", "domain": "test"},
			{"root": "res://tools", "domain": "tool"},
			{"root": "res://tools/editor", "domain": "editor"},
		]
		for root in ("runtime", "tests", "tools", "tools/editor"):
			(self.project_root / root).mkdir(parents=True, exist_ok=True)
		(self.project_root / "runtime/main.gd").write_text(
			"extends Node\nvar a := GFSettingsUtility.new()\nvar b := GFActivationTransaction.new()\nvar c := Gf\n",
			encoding="utf-8",
		)
		(self.project_root / "tests/case.gd").write_text(
			"extends Node\nvar optional := GFStorageSettingsStoreUtility.new()\n",
			encoding="utf-8",
		)
		(self.project_root / "tools/build.gd").write_text(
			"extends Node\nvar outside := GFAssetCatalog.new()\n",
			encoding="utf-8",
		)
		(self.project_root / "tools/editor/dock.gd").write_text(
			"extends Node\nvar forbidden := GFProjectLayoutAnalyzer.new()\n",
			encoding="utf-8",
		)
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		without_lock = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))
		(self.project_root / ".gf/packages.lock.json").unlink()
		(self.project_root / "addons/gf/vendor_complete.gd").write_text(
			"class_name GFProjectLayoutAnalyzer\n",
			encoding="utf-8",
		)
		with_vendoring = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))

		self.assertEqual(without_lock, with_vendoring)
		self.assertEqual(without_lock["status"], "complete")
		self.assertTrue(without_lock["complete"])
		by_name = {item["owner_name"]: item for item in without_lock["observations"]}
		self.assertEqual(by_name["GFSettingsUtility"]["policy"], "allowed")
		self.assertEqual(by_name["GFActivationTransaction"]["policy"], "allowed")
		self.assertEqual(by_name["GFStorageSettingsStoreUtility"]["policy"], "allowed")
		self.assertEqual(by_name["Gf"]["owner_kind"], "autoload")
		self.assertEqual(by_name["GFAssetCatalog"]["policy"], "outside_policy")
		self.assertEqual(by_name["GFProjectLayoutAnalyzer"]["policy"], "forbidden")
		self.assertEqual(without_lock["actionable_count"], 2)
		self.assertEqual(
			[item["domain"] for item in without_lock["domains"]],
			["runtime", "test", "tool", "editor", "unknown"],
		)

	def test_issue_121_dynamic_references_are_advisory_and_violations_survive_observation_budget(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["package_presence"]["required"] = ["gf.kernel"]
		contract["framework"]["package_usage"]["allowed"] = list(dict.fromkeys(contract["framework"]["package_presence"]["required"] + []))
		contract["framework"]["package_usage"]["forbidden"] = ["gf.tool.project_layout"]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
		(self.project_root / "policy.gd").write_text(
			"extends Node\n"
			"# GFProjectLayoutAnalyzer is only a comment.\n"
			"var a := GFArchitecture.new()\n"
			"var b := GFArchitecture.new()\n"
			"var dynamic_name := \"GFProjectLayoutAnalyzer\"\n"
			"var unknown_dynamic := \"GFNotInCatalog\"\n"
			"var forbidden := GFProjectLayoutAnalyzer.new()\n",
			encoding="utf-8",
		)

		with mock.patch.object(api_policy, "MAX_OBSERVATION_EVIDENCE", 1):
			analysis = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))

		self.assertEqual(analysis["observation_count"], 3)
		self.assertTrue(analysis["observations_truncated"])
		self.assertEqual(analysis["actionable_count"], 1)
		self.assertEqual(analysis["actionable_observations"][0]["owner_name"], "GFProjectLayoutAnalyzer")
		self.assertEqual(analysis["advisory_count"], 2)
		self.assertEqual(analysis["advisories"][0]["reason"], "dynamic_api_reference")
		self.assertEqual(analysis["advisories"][1]["reason"], "unknown_dynamic_gf_symbol")

	def test_issue_121_gdignore_other_addons_and_fail_closed_inputs(self) -> None:
		contract_result = load_contract(self.project_root)
		(self.project_root / "addons/custom").mkdir(parents=True)
		(self.project_root / "addons/custom/plugin.gd").write_text(
			"extends Node\nvar value := GFArchitecture.new()\n",
			encoding="utf-8",
		)
		(self.project_root / "ignored").mkdir()
		(self.project_root / "ignored/.gdignore").write_text("", encoding="utf-8")
		(self.project_root / "ignored/not_project.gd").write_text(
			"var value := GFProjectLayoutAnalyzer.new()\n",
			encoding="utf-8",
		)
		(self.project_root / "broken.gd").write_bytes(b"\xff")

		analysis = api_policy.analyze_api_package_policy(self.project_root, contract_result)

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["ignored_directory_count"], 1)
		self.assertGreaterEqual(analysis["unreadable_script_count"], 1)
		self.assertIn("res://addons/custom/plugin.gd", {item["source_path"] for item in analysis["observations"]})
		self.assertNotIn("GFProjectLayoutAnalyzer", {item["owner_name"] for item in analysis["observations"]})

	def test_issue_121_catalog_cycle_and_digest_failure_are_catalog_invalid(self) -> None:
		api_index = copy.deepcopy(catalog.load_api_index())
		packages = {item["id"]: item for item in api_index["packages"]}
		packages["gf.kernel"]["dependencies"] = ["gf.standard.base"]
		payload = {key: value for key, value in api_index.items() if key != "source_digest"}
		api_index["source_digest"] = paths.sha256_bytes(paths.canonical_json_bytes(payload))

		cycle = api_policy.analyze_api_package_policy(
			self.project_root,
			load_contract(self.project_root),
			api_index=api_index,
		)
		self.assertEqual(cycle["status"], "catalog_invalid")
		self.assertGreater(cycle["catalog_issue_count"], 0)

		api_index = copy.deepcopy(catalog.load_api_index())
		api_index["source_digest"] = "0" * 64
		digest = api_policy.analyze_api_package_policy(
			self.project_root,
			load_contract(self.project_root),
			api_index=api_index,
		)
		self.assertEqual(digest["status"], "catalog_invalid")

		api_index = copy.deepcopy(catalog.load_api_index())
		api_index["catalog_version"] = "2.0.1"
		api_index["source_digest"] = api_policy.canonical_api_index_digest(api_index)
		version = api_policy.analyze_api_package_policy(
			self.project_root,
			load_contract(self.project_root),
			api_index=api_index,
		)
		self.assertEqual(version["status"], "catalog_invalid")

		api_index = copy.deepcopy(catalog.load_api_index())
		api_index["autoloads"]["Gf"]["package_id"] = ""
		api_index["source_digest"] = api_policy.canonical_api_index_digest(api_index)
		owner = api_policy.analyze_api_package_policy(
			self.project_root,
			load_contract(self.project_root),
			api_index=api_index,
		)
		self.assertEqual(owner["status"], "catalog_invalid")

		with mock.patch.object(catalog, "load_api_index", side_effect=ValueError("broken catalog")):
			report = snapshot.build_snapshot(self.project_root)
		self.assertEqual(
			report["project"]["api_package_policy_analysis"]["status"],
			"catalog_invalid",
		)
		self.assertFalse(report["project"]["api_package_policy_analysis"]["complete"])
		self.assertFalse(report["drift"]["ok"])
		self.assertEqual(
			validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_issue_121_forbidden_precedes_the_allowed_transitive_closure(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["package_presence"]["required"] = ["gf.kernel", "gf.standard.settings"]
		contract["framework"]["package_usage"]["allowed"] = list(dict.fromkeys(contract["framework"]["package_presence"]["required"] + []))
		contract["framework"]["package_usage"]["forbidden"] = ["gf.standard.storage"]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
		(self.project_root / "forbidden.gd").write_text(
			"extends Node\nvar history := GFCommandHistoryUtility.new()\n",
			encoding="utf-8",
		)

		analysis = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))

		self.assertIn("gf.standard.storage", analysis["allowed_packages"])
		self.assertEqual(analysis["actionable_count"], 1)
		self.assertEqual(analysis["actionable_observations"][0]["policy"], "forbidden")

	def test_issue_121_source_domain_root_states_fail_closed_without_invalidating_intent(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		(self.project_root / "not-a-directory").write_text("file\n", encoding="utf-8")
		outside = self.project_root.parent / f"{self.project_root.name}-linked-domain"
		outside.mkdir(exist_ok=True)
		linked = self.project_root / "linked-domain"
		create_directory_link_fixture(outside, linked)
		try:
			contract["architecture"]["source_domains"] = [
				{"root": "res://missing-domain", "domain": "test"},
				{"root": "res://not-a-directory", "domain": "tool"},
				{"root": "res://linked-domain", "domain": "editor"},
			]
			contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
			contract_result = load_contract(self.project_root)
			analysis = api_policy.analyze_api_package_policy(self.project_root, contract_result)
		finally:
			if linked.exists() or linked.is_symlink():
				linked.unlink() if linked.is_symlink() else os.rmdir(linked)
			outside.rmdir()

		self.assertTrue(contract_result["ok"], contract_result)
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(
			{item["root"]: item["status"] for item in analysis["source_domains"]},
			{
				"res://linked-domain": "unsafe",
				"res://missing-domain": "missing",
				"res://not-a-directory": "not_directory",
			},
		)

	def test_issue_121_each_source_budget_and_read_identity_failure_is_partial(self) -> None:
		(self.project_root / "a.gd").write_text(
			"extends Node\nvar a := GFArchitecture.new()\n",
			encoding="utf-8",
		)
		(self.project_root / "b.gd").write_text(
			"extends Node\nvar b := GFArchitecture.new()\n",
			encoding="utf-8",
		)
		contract_result = load_contract(self.project_root)
		first_size = (self.project_root / "a.gd").stat().st_size

		count_limited = api_policy.analyze_api_package_policy(
			self.project_root, contract_result, max_scripts=1,
		)
		single_limited = api_policy.analyze_api_package_policy(
			self.project_root, contract_result, max_script_bytes=first_size - 1,
		)
		total_limited = api_policy.analyze_api_package_policy(
			self.project_root, contract_result, max_source_bytes=first_size,
		)
		with mock.patch.object(
			api_policy,
			"read_bounded_bytes",
			side_effect=ValueError("File identity changed while it was read."),
		):
			identity_drift = api_policy.analyze_api_package_policy(self.project_root, contract_result)

		self.assertEqual(count_limited["status"], "partial")
		self.assertEqual(count_limited["source_scan_truncation_reason"], "script_count")
		self.assertEqual(single_limited["status"], "partial")
		self.assertEqual(single_limited["skipped_large_script_count"], 2)
		self.assertEqual(total_limited["status"], "partial")
		self.assertEqual(total_limited["source_scan_truncation_reason"], "byte_budget")
		self.assertEqual(identity_drift["status"], "partial")
		self.assertEqual(identity_drift["unreadable_script_count"], 2)

	def test_issue_121_source_domain_identity_drift_is_partial(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		(self.project_root / "tests").mkdir()
		contract["architecture"]["source_domains"] = [{"root": "res://tests", "domain": "test"}]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
		contract_result = load_contract(self.project_root)
		roots, states, pins = api_policy._source_domain_roots(self.project_root, contract["architecture"])
		drifted_pins = dict(pins)
		drifted_pins["res://tests"] = (0, 0, 0, 0, 0)

		with mock.patch.object(
			api_policy,
			"_source_domain_roots",
			side_effect=[(roots, copy.deepcopy(states), pins), (roots, copy.deepcopy(states), drifted_pins)],
		):
			analysis = api_policy.analyze_api_package_policy(self.project_root, contract_result)

		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["source_domains"][0]["status"], "drifted")

	def test_issue_121_domain_observations_remain_independent_and_deterministic(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["source_domains"] = [
			{"root": "res://domains/test", "domain": "test"},
			{"root": "res://domains/tool", "domain": "tool"},
			{"root": "res://domains/editor", "domain": "editor"},
		]
		for domain in ("runtime", "test", "tool", "editor"):
			path = self.project_root / f"domains/{domain}/same.gd"
			path.parent.mkdir(parents=True, exist_ok=True)
			path.write_text("extends Node\nvar value := GFArchitecture.new()\n", encoding="utf-8")
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		first = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))
		second = api_policy.analyze_api_package_policy(self.project_root, load_contract(self.project_root))

		self.assertEqual(first, second)
		self.assertEqual(first["observation_count"], 4)
		self.assertEqual(
			{item["source_domain"] for item in first["observations"]},
			{"runtime", "test", "tool", "editor"},
		)
		self.assertEqual([item["observation_count"] for item in first["domains"]], [1, 1, 1, 1, 0])

	def test_issue_121_api_policy_remains_closed_in_snapshot_v8(self) -> None:
		(self.project_root / "violation.gd").write_text(
			"extends Node\nvar value := GFProjectLayoutAnalyzer.new()\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)

		self.assertEqual(TOOL_VERSION, "11.0.0")
		self.assertEqual(CONTRACT_SCHEMA_VERSION, 7)
		self.assertEqual(SNAPSHOT_SCHEMA_VERSION, 11)
		self.assertEqual(report["schema_version"], 11)
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])
		codes = {item["code"] for item in report["drift"]["issues"]}
		self.assertIn("undeclared_gf_api_package_reference", codes)
		self.assertFalse(report["drift"]["ok"])

		contract_path = self.project_root / ".gf/project_contract.json"
		invalid_contract = json.loads(contract_path.read_text(encoding="utf-8"))
		invalid_contract["framework"]["package_presence"]["required"] = ["not-a-gf-package"]
		invalid_contract["architecture"]["source_domains"] = [
			{"root": "not-a-resource-path", "domain": "unknown"},
		]
		contract_path.write_text(json.dumps(invalid_contract, ensure_ascii=False), encoding="utf-8")
		invalid_report = snapshot.build_snapshot(self.project_root)
		invalid_analysis = invalid_report["project"]["api_package_policy_analysis"]
		self.assertEqual(invalid_analysis["status"], "contract_invalid")
		self.assertEqual(invalid_analysis["declared_usage_packages"], [])
		self.assertEqual(invalid_analysis["source_domains"], [])
		self.assertEqual(
			validate_schema_file(invalid_report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_issue_121_v4_contract_and_v7_analysis_fixtures_are_hash_frozen(self) -> None:
		contract = json.loads(ISSUE_121_CONTRACT_FIXTURE_PATH.read_text(encoding="utf-8"))
		analysis = json.loads(ISSUE_121_ANALYSIS_FIXTURE_PATH.read_text(encoding="utf-8"))
		report = snapshot.build_snapshot(self.project_root)
		self.assertIn("source_entry_count", report["project"])
		self.assertIn("script_identity_drift_count", report["project"])
		self.assertIn("source_entry_count", report["project"]["api_package_policy_analysis"])
		self.assertIn("script_identity_drift_count", report["project"]["api_package_policy_analysis"])
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])
		report["project"]["api_package_policy_analysis"] = analysis

		legacy_schema_issues = validate_schema_file(contract, SCHEMA_ROOT / "project_contract.schema.json")
		self.assertIn("const_mismatch", {item["code"] for item in legacy_schema_issues})
		self.assertIn("missing_required", {item["code"] for item in legacy_schema_issues})
		# 保留旧版样本的原始字节，以验证 v9 会拒绝旧的领域结构。
		snapshot_issues = validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json")
		self.assertTrue(any(item["code"] == "min_items" and item["path"].endswith(".domains") for item in snapshot_issues))
		self.assertTrue(any(item["code"] == "missing_required" and item["path"].endswith(".unclassified_count") for item in snapshot_issues))
		self.assertEqual(
			paths.sha256_json(contract),
			"b595d39e90cca3d868e583c422aea37c527c015881273eb67ec663ab77504c10",
		)
		self.assertEqual(
			paths.sha256_json(analysis),
			"72dedffcb5d3522a63c90111d22117bfa531d27949a33b1db7e27b8c4c7a05e8",
		)
		contract_path = self.project_root / ".gf/project_contract.json"
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
		plan = migration.plan_contract_migration(self.project_root)
		self.assertTrue(plan["ok"], plan)
		self.assertEqual(plan["migration_id"], "project-contract-v4-to-v7")
		self.assertEqual(plan["candidate"]["architecture"]["documentation_roots"], [])

	def test_issue_122_contract_v4_migration_initializes_documentation_roots_and_is_cas_bound(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		legacy = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 4
		_legacy_package_policy(legacy)
		legacy["architecture"].pop("documentation_roots", None)
		contract_path.write_text(json.dumps(legacy, ensure_ascii=False), encoding="utf-8")
		original_bytes = contract_path.read_bytes()

		plan = migration.plan_contract_migration(self.project_root)

		self.assertTrue(plan["ok"], plan)
		self.assertEqual(plan["migration_id"], "project-contract-v4-to-v7")
		self.assertEqual(plan["candidate"]["architecture"]["documentation_roots"], [])
		self.assertIn("documentation_roots_initialized", {item["code"] for item in plan["changes"]})
		self.assertEqual(contract_path.read_bytes(), original_bytes)
		with mock.patch.object(
			migration,
			"atomic_compare_exchange_json",
			side_effect=paths.CompareExchangeError("Project contract changed during compare-exchange."),
		):
			blocked = migration.apply_contract_migration(
				self.project_root,
				plan["plan_sha256"],
				human_approved=True,
			)
		self.assertFalse(blocked["ok"])
		self.assertEqual(blocked["issues"][0]["code"], "contract_source_changed")
		self.assertEqual(contract_path.read_bytes(), original_bytes)

		applied = migration.apply_contract_migration(
			self.project_root,
			plan["plan_sha256"],
			human_approved=True,
		)
		self.assertTrue(applied["ok"], applied)
		self.assertEqual(applied["status"], "applied")
		self.assertEqual(json.loads(contract_path.read_text(encoding="utf-8")), plan["candidate"])

		legacy["architecture"]["documentation_roots"] = []
		contract_path.write_text(json.dumps(legacy, ensure_ascii=False), encoding="utf-8")
		invalid = migration.plan_contract_migration(self.project_root)
		self.assertFalse(invalid["ok"])
		self.assertEqual(invalid["issues"][0]["code"], "invalid_legacy_documentation_roots")

	def test_issue_122_documentation_roots_are_closed_portable_and_non_generated(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		(self.project_root / "docs/architecture").mkdir(parents=True)
		contract["architecture"]["documentation_roots"] = ["res://docs/architecture"]
		self.assertFalse(any(
			item["severity"] == "error"
			for item in validate_contract_data(contract, self.project_root)
		))

		fixtures: list[tuple[str, dict[str, Any], str]] = []
		duplicate = copy.deepcopy(contract)
		duplicate["architecture"]["documentation_roots"].append("res://DOCS/architecture")
		fixtures.append(("duplicate", duplicate, "duplicate_documentation_root"))
		ancestor = copy.deepcopy(contract)
		ancestor["architecture"]["documentation_roots"].append("res://docs")
		fixtures.append(("ancestor", ancestor, "documentation_root_overlap"))
		unicode_ancestor = copy.deepcopy(contract)
		unicode_ancestor["architecture"]["documentation_roots"] = [
			"res://do\u0301cs",
			"res://d\u00f3cs/guide",
		]
		fixtures.append(("unicode-ancestor", unicode_ancestor, "documentation_root_overlap"))
		reserved = copy.deepcopy(contract)
		reserved["architecture"]["documentation_roots"] = ["res://Addons/GF/docs"]
		fixtures.append(("reserved", reserved, "reserved_documentation_root"))
		excluded = copy.deepcopy(contract)
		excluded["architecture"]["documentation_roots"] = ["res://docs/build/guides"]
		fixtures.append(("excluded", excluded, "excluded_documentation_root"))
		noncanonical = copy.deepcopy(contract)
		noncanonical["architecture"]["documentation_roots"] = ["res://docs/../docs"]
		fixtures.append(("noncanonical", noncanonical, "non_canonical_documentation_root"))
		generated = copy.deepcopy(contract)
		generated["architecture"]["modules"] = [self._module(
			"generated_docs",
			ownership="generated",
			root="res://generated/docs",
		)]
		generated["architecture"]["documentation_roots"] = ["res://generated/docs/reference"]
		fixtures.append(("generated", generated, "generated_documentation_root"))
		generated_descendant = copy.deepcopy(contract)
		generated_descendant["architecture"]["modules"] = [self._module(
			"generated_docs",
			ownership="generated",
			root="res://docs/generated-reference",
		)]
		generated_descendant["architecture"]["documentation_roots"] = ["res://docs"]
		fixtures.append(("generated-descendant", generated_descendant, "generated_documentation_root"))

		for label, candidate, expected_code in fixtures:
			with self.subTest(label=label):
				issues = validate_contract_data(candidate, self.project_root)
				self.assertIn(expected_code, {item["code"] for item in issues})

	def test_issue_122_markdown_code_is_high_confidence_and_prose_is_only_advisory(self) -> None:
		doc_root = self.project_root / "docs/architecture"
		doc_root.mkdir(parents=True)
		guide = doc_root / "guide.md"
		guide.write_text(
			"GFArchitecture.fail_on_missing_declared_dependencies is stale prose.\n"
			"ProjectArchitecture.member is project-owned prose.\n"
			"`ProjectArchitecture.member`\n"
			"`前GFArchitecture后`\n"
			"`GFArchitecture.strict_dependency_lookup`\n"
			"`GFArchitecture.fail_on_missing_declared_dependencies`\n"
			"`GFNotInCatalog`\n"
			"`Gf.create_architecture`\n"
			"\\`GFArchitecture.fail_on_missing_declared_dependencies\\`\n"
			"    GFArchitecture.fail_on_missing_declared_dependencies\n"
			"`GFArchitecture.fail_on_missing_declared_dependencies remains unclosed\n"
			"```gdscript\n"
			"var architecture: GFArchitecture\n"
			"GFArchitecture.fail_on_missing_declared_dependencies\n"
			"```\n"
			"~~~~gdscript\n"
			"Gf.create_architecture()\n"
			"~~~\n"
			"~~~~\n",
			encoding="utf-8",
		)
		self._set_documentation_roots(["res://docs/architecture"])
		guide_bytes = guide.read_bytes()

		analysis = documentation.analyze_documentation_references(
			self.project_root,
			load_contract(self.project_root),
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(guide.read_bytes(), guide_bytes)
		self.assertTrue(analysis["complete"])
		self.assertEqual(analysis["reference_count"], 7)
		self.assertEqual(analysis["actionable_count"], 3)
		self.assertEqual(analysis["advisory_count"], 4)
		self.assertEqual(
			{item["status"] for item in analysis["actionable_references"]},
			{"unknown_owner", "unknown_member"},
		)
		self.assertIn(
			("GFArchitecture", "strict_dependency_lookup", "current"),
			{
				(item["owner_name"], item["member_name"], item["status"])
				for item in analysis["references"]
			},
		)
		self.assertIn(
			("Gf", "create_architecture", "current"),
			{
				(item["owner_name"], item["member_name"], item["status"])
				for item in analysis["references"]
			},
		)
		self.assertEqual(
			{item["context"] for item in analysis["references"]},
			{"fenced_code", "inline_code"},
		)
		self.assertTrue(all(item["source_path"] == "res://docs/architecture/guide.md" for item in analysis["references"]))
		self.assertTrue(all(item["line"] >= 1 and item["column"] >= 1 for item in analysis["references"]))
		self.assertTrue(all(item["end_column"] > item["column"] for item in analysis["references"]))
		self.assertTrue(all(item["reason"] == "prose_api_reference" for item in analysis["advisories"]))
		for item in [*analysis["references"], *analysis["advisories"]]:
			self.assertTrue({"text", "excerpt", "context_text", "line_text"}.isdisjoint(item))
		cr_items = list(documentation._markdown_reference_items(
			"heading\r`GFArchitecture`\r",
			"res://docs/architecture/cr.md",
			documentation._public_owner_records(catalog.load_api_index()),
		))
		self.assertEqual(
			(cr_items[0]["evidence"]["line"], cr_items[0]["evidence"]["column"]),
			(2, 2),
		)
		boundary_items = list(documentation._markdown_reference_items(
			"` GFNotInCatalog prose\n```gdscript\nGFArchitecture\n```\nend `",
			"res://docs/architecture/boundary.md",
			documentation._public_owner_records(catalog.load_api_index()),
		))
		self.assertEqual([item["kind"] for item in boundary_items], ["advisory", "reference"])
		self.assertEqual(boundary_items[1]["evidence"]["context"], "fenced_code")
		cross_block_items = list(documentation._markdown_reference_items(
			"` GFNotInCatalog\n\nDifferent paragraph `",
			"res://docs/architecture/cross-block.md",
			documentation._public_owner_records(catalog.load_api_index()),
		))
		self.assertEqual([item["kind"] for item in cross_block_items], ["advisory"])
		self.assertEqual(cross_block_items[0]["evidence"]["reason"], "prose_api_reference")

	def test_issue_122_commonmark_container_fences_are_high_confidence_and_bounded(self) -> None:
		owners = documentation._public_owner_records(catalog.load_api_index())
		for newline in ("\n", "\r", "\r\n"):
			with self.subTest(newline=ascii(newline)):
				text = newline.join((
					"> ```gdscript",
					"> GFNotInCatalogQuote",
					"> ```",
					"GFOutsideClosedQuote",
					"- ~~~gdscript",
					"  GFNotInCatalogList",
					"  ~~~",
					"GFOutsideClosedList",
					"> - ```gdscript",
					">   GFNotInCatalogNested",
					">   ```",
					"> ```gdscript",
					"GFOutsideQuoteContainer",
					"- ```gdscript",
					"GFOutsideListContainer",
					"",
				))
				items = list(documentation._markdown_reference_items(
					text,
					"res://docs/architecture/containers.md",
					owners,
				))

				references = [item["evidence"] for item in items if item["kind"] == "reference"]
				advisories = [item["evidence"] for item in items if item["kind"] == "advisory"]
				self.assertEqual(
					[item["symbol"] for item in references],
					[
						"GFNotInCatalogQuote",
						"GFNotInCatalogList",
						"GFNotInCatalogNested",
					],
				)
				self.assertTrue(all(item["context"] == "fenced_code" for item in references))
				self.assertTrue(all(item["status"] == "unknown_owner" for item in references))
				self.assertEqual(
					[item["symbol"] for item in advisories],
					[
						"GFOutsideClosedQuote",
						"GFOutsideClosedList",
						"GFOutsideQuoteContainer",
						"GFOutsideListContainer",
					],
				)
				self.assertTrue(all(item["reason"] == "prose_api_reference" for item in advisories))

	def test_issue_122_builtin_class_constructor_is_current_but_autoload_constructor_is_not(self) -> None:
		items = list(documentation._markdown_reference_items(
			(
				"`GFArchitecture.new()` "
				"`Gf.new()` "
				"`GFArchitecture.not_a_real_member()`"
			),
			"res://docs/architecture/constructors.md",
			documentation._public_owner_records(catalog.load_api_index()),
		))
		references = [item["evidence"] for item in items if item["kind"] == "reference"]

		self.assertEqual(
			[
				(item["owner_kind"], item["owner_name"], item["member_name"], item["status"])
				for item in references
			],
			[
				("class", "GFArchitecture", "new", "current"),
				("autoload", "Gf", "new", "unknown_member"),
				("class", "GFArchitecture", "not_a_real_member", "unknown_member"),
			],
		)

	def test_issue_122_html_comments_never_create_code_evidence(self) -> None:
		owners = documentation._public_owner_records(catalog.load_api_index())
		for newline in ("\n", "\r", "\r\n"):
			with self.subTest(newline=ascii(newline)):
				text = newline.join((
					"<!-- `GFNotInCatalogSameLine` --> `GFArchitecture`",
					"\\<!-- `GFNotInCatalogEscapedComment` -->",
					"<!--> `GFNotInCatalogAfterShortComment`",
					"<!---> `GFNotInCatalogAfterShortDashComment`",
					"<!--",
					"`GFNotInCatalogInlineComment`",
					"```gdscript",
					"GFNotInCatalogCommentFence",
					"```",
					"--> `GFNotInCatalogAfterMultilineComment`",
					"```text",
					"<!-- GFNotInCatalogLiteralComment -->",
					"```",
					"`<!-- GFNotInCatalogLiteralInline -->`",
					"<!--",
					"```gdscript",
					"GFNotInCatalogUnclosedComment",
					"",
				))
				items = list(documentation._markdown_reference_items(
					text,
					"res://docs/architecture/comments.md",
					owners,
				))

				references = [item["evidence"] for item in items if item["kind"] == "reference"]
				self.assertEqual(
					[item["symbol"] for item in references],
					[
						"GFArchitecture",
						"GFNotInCatalogEscapedComment",
						"GFNotInCatalogAfterShortComment",
						"GFNotInCatalogAfterShortDashComment",
						"GFNotInCatalogAfterMultilineComment",
						"GFNotInCatalogLiteralComment",
						"GFNotInCatalogLiteralInline",
					],
				)
				self.assertEqual(
					[item["context"] for item in references],
					[
						"inline_code",
						"inline_code",
						"inline_code",
						"inline_code",
						"inline_code",
						"fenced_code",
						"inline_code",
					],
				)
				observed_symbols = {
					item["evidence"]["symbol"]
					for item in items
				}
				self.assertTrue({
					"GFNotInCatalogSameLine",
					"GFNotInCatalogInlineComment",
					"GFNotInCatalogCommentFence",
					"GFNotInCatalogUnclosedComment",
				}.isdisjoint(observed_symbols))

	def test_issue_122_scans_only_declared_roots_and_empty_roots_are_not_configured(self) -> None:
		declared = self.project_root / "docs/declared"
		undeclared = self.project_root / "docs/private"
		declared.mkdir(parents=True)
		undeclared.mkdir(parents=True)
		(declared / ".gdignore").write_text("", encoding="utf-8")
		(declared / "guide.md").write_text("`GFArchitecture.strict_dependency_lookup`\n", encoding="utf-8")
		(declared / "nested").mkdir()
		(declared / "nested/.gdignore").write_text("", encoding="utf-8")
		(declared / "nested/current.md").write_text("`Gf.create_architecture`\n", encoding="utf-8")
		(undeclared / "notes.md").write_text(
			"`GFArchitecture.fail_on_missing_declared_dependencies`\n",
			encoding="utf-8",
		)
		self._set_documentation_roots(["res://docs/declared"])

		analysis = documentation.analyze_documentation_references(
			self.project_root,
			load_contract(self.project_root),
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["reference_count"], 2)
		self.assertEqual(analysis["actionable_count"], 0)
		self.assertEqual(
			{item["source_path"] for item in analysis["references"]},
			{
				"res://docs/declared/guide.md",
				"res://docs/declared/nested/current.md",
			},
		)

		self._set_documentation_roots([])
		not_configured = documentation.analyze_documentation_references(
			self.project_root,
			load_contract(self.project_root),
		)
		report = snapshot.build_snapshot(self.project_root)
		self.assertEqual(not_configured["status"], "not_configured")
		self.assertFalse(not_configured["complete"])
		self.assertEqual(not_configured["reference_count"], 0)
		self.assertNotIn(
			"documentation_reference_analysis_incomplete",
			{item["code"] for item in report["drift"]["issues"]},
		)

	def test_issue_122_nested_excluded_directory_is_not_silently_omitted(self) -> None:
		docs = self.project_root / "docs"
		(docs / "build").mkdir(parents=True)
		(docs / "guide.md").write_text("`GFArchitecture`\n", encoding="utf-8")
		(docs / "build/generated.md").write_text("`GFNotInCatalog`\n", encoding="utf-8")
		self._set_documentation_roots(["res://docs"])

		analysis = documentation.analyze_documentation_references(
			self.project_root,
			load_contract(self.project_root),
		)

		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["unsafe_directory_count"], 1)
		self.assertEqual(analysis["reference_count"], 1)
		self.assertEqual(analysis["actionable_count"], 0)

	def test_issue_122_project_addon_docs_are_scanned_but_reserved_gf_docs_are_not(self) -> None:
		custom_docs = self.project_root / "addons/custom/docs"
		custom_docs.mkdir(parents=True)
		(custom_docs / "guide.md").write_text("`GFArchitecture`\n", encoding="utf-8")
		(self.project_root / "addons/gf/private.md").write_text(
			"`GFNotInCatalog`\n",
			encoding="utf-8",
		)
		self._set_documentation_roots(["res://addons"])

		analysis = documentation.analyze_documentation_references(
			self.project_root,
			load_contract(self.project_root),
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["reference_count"], 1)
		self.assertEqual(analysis["actionable_count"], 0)
		self.assertEqual(analysis["references"][0]["source_path"], "res://addons/custom/docs/guide.md")

	def test_issue_122_root_link_utf8_budget_and_identity_failures_are_partial(self) -> None:
		(self.project_root / "not-a-directory").write_text("file\n", encoding="utf-8")
		outside = self.project_root.parent / f"{self.project_root.name}-linked-docs"
		outside.mkdir(exist_ok=True)
		linked = self.project_root / "linked-docs"
		create_directory_link_fixture(outside, linked)
		try:
			self._set_documentation_roots([
				"res://missing-docs",
				"res://not-a-directory",
				"res://linked-docs",
			])
			contract_result = load_contract(self.project_root)
			root_analysis = documentation.analyze_documentation_references(
				self.project_root,
				contract_result,
			)
		finally:
			if linked.exists() or linked.is_symlink():
				linked.unlink() if linked.is_symlink() else os.rmdir(linked)
			outside.rmdir()

		self.assertTrue(contract_result["ok"], contract_result)
		self.assertEqual(root_analysis["status"], "partial")
		self.assertEqual(
			{item["root"]: item["status"] for item in root_analysis["documentation_roots"]},
			{
				"res://linked-docs": "unsafe",
				"res://missing-docs": "missing",
				"res://not-a-directory": "not_directory",
			},
		)
		root_drift_codes = {
			item["code"] for item in snapshot._documentation_reference_drift_issues(root_analysis)
		}
		self.assertIn("documentation_reference_analysis_incomplete", root_drift_codes)
		self.assertTrue(
			{
				"documentation_root_missing",
				"documentation_root_not_directory",
				"documentation_root_unsafe",
			}.issubset(root_drift_codes),
		)

		docs = self.project_root / "docs"
		docs.mkdir()
		(docs / "a.md").write_text("`GFArchitecture`\n", encoding="utf-8")
		(docs / "b.md").write_bytes(b"\xff")
		self._set_documentation_roots(["res://docs"])
		invalid_utf8 = documentation.analyze_documentation_references(
			self.project_root,
			load_contract(self.project_root),
		)
		self.assertEqual(invalid_utf8["status"], "partial")
		self.assertEqual(invalid_utf8["unreadable_file_count"], 1)
		self.assertEqual(
			invalid_utf8["scanned_file_bytes"],
			(docs / "a.md").stat().st_size + (docs / "b.md").stat().st_size,
		)

		(docs / "b.md").write_text("`GFArchitecture`\n", encoding="utf-8")
		contract_result = load_contract(self.project_root)
		first_size = (docs / "a.md").stat().st_size
		count_limited = documentation.analyze_documentation_references(
			self.project_root, contract_result, max_files=1,
		)
		single_limited = documentation.analyze_documentation_references(
			self.project_root, contract_result, max_file_bytes=first_size - 1,
		)
		total_limited = documentation.analyze_documentation_references(
			self.project_root, contract_result, max_total_bytes=first_size,
		)
		entry_limited = documentation.analyze_documentation_references(
			self.project_root, contract_result, max_entries=1,
		)
		with mock.patch.object(
			documentation,
			"read_bounded_bytes",
			side_effect=ValueError("File identity changed while it was read."),
		):
			read_drift = documentation.analyze_documentation_references(
				self.project_root,
				contract_result,
			)
		self.assertEqual(count_limited["scan_truncation_reason"], "file_count")
		self.assertEqual(count_limited["status"], "partial")
		self.assertEqual(single_limited["skipped_large_file_count"], 2)
		self.assertEqual(single_limited["status"], "partial")
		self.assertEqual(total_limited["scan_truncation_reason"], "byte_budget")
		self.assertEqual(total_limited["status"], "partial")
		self.assertEqual(entry_limited["entry_count"], 1)
		self.assertEqual(entry_limited["scan_truncation_reason"], "entry_count")
		self.assertEqual(entry_limited["status"], "partial")
		self.assertEqual(read_drift["unreadable_file_count"], 2)
		self.assertEqual(read_drift["status"], "partial")

	def test_issue_122_surrogateescaped_markdown_paths_are_partial_and_snapshot_total(self) -> None:
		surrogate_name = "unsafe-\udcff.md"
		docs = self.project_root / "docs"
		self.assertEqual(
			documentation._canonical_resource_path(self.project_root, docs / surrogate_name),
			"",
		)
		docs.mkdir()
		placeholder = docs / "unsafe.md"
		placeholder.write_text("`GFNotInCatalog`\n", encoding="utf-8")
		self._set_documentation_roots(["res://docs"])
		canonical_resource_path = documentation._canonical_resource_path

		def reject_placeholder(project_root: Path, path: Path) -> str:
			if path == placeholder:
				return ""
			return canonical_resource_path(project_root, path)

		with mock.patch.object(
			documentation,
			"_canonical_resource_path",
			side_effect=reject_placeholder,
		):
			report = snapshot.build_snapshot(self.project_root)
		self._assert_issue_122_unsafe_path_snapshot(report)

		if os.name != "posix":
			return

		placeholder.unlink()
		raw_path = os.fsencode(docs) + b"/unsafe-\xff.md"
		file_descriptor = os.open(raw_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
		try:
			os.write(file_descriptor, b"`GFNotInCatalog`\n")
		finally:
			os.close(file_descriptor)
		report = snapshot.build_snapshot(self.project_root)
		self._assert_issue_122_unsafe_path_snapshot(report)

	def test_issue_122_surrogateescaped_documentation_root_is_invalid_and_snapshot_total(self) -> None:
		contract_path = self.project_root / DEFAULT_CONTRACT_PATH
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["documentation_roots"] = ["res://docs/\udcff"]

		direct_issues = validate_contract_data(contract, self.project_root)
		self.assertIn(
			("non_canonical_documentation_root", "$.architecture.documentation_roots[0]"),
			{(item["code"], item["path"]) for item in direct_issues},
		)

		# 用 JSON 转义表示孤立代理码位，让测试源码本身保持合法 UTF-8，并在各平台上产生同一输入。
		contract_path.write_text(json.dumps(contract, ensure_ascii=True), encoding="utf-8")
		contract_result = load_contract(self.project_root)
		self.assertFalse(contract_result["ok"])
		self.assertEqual(contract_result["contract"], {})
		self.assertEqual(contract_result["issues"][0]["code"], "invalid_contract_json")

		written = snapshot.write_snapshot(
			self.project_root,
			output_relative_path=".gf/surrogate-root-snapshot.json",
		)
		self.assertFalse(written["ok"])
		self.assertTrue(paths.canonical_json_bytes(written))
		self.assertEqual(
			validate_schema_file(written["snapshot"], SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)
		self.assertEqual(
			read_json_object(self.project_root / ".gf/surrogate-root-snapshot.json"),
			written["snapshot"],
		)

	def _assert_issue_122_unsafe_path_snapshot(self, report: dict[str, Any]) -> None:
		analysis = report["project"]["documentation_reference_analysis"]

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["file_count"], 1)
		self.assertEqual(analysis["unsafe_file_path_count"], 1)
		self.assertEqual(analysis["reference_count"], 0)
		self.assertTrue(paths.canonical_json_bytes(report))
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_issue_122_nested_link_and_root_identity_drift_are_partial(self) -> None:
		docs = self.project_root / "docs"
		docs.mkdir()
		(docs / "GUIDE.MD").write_text("`GFArchitecture`\n", encoding="utf-8")
		outside = self.project_root.parent / f"{self.project_root.name}-nested-linked-docs"
		outside.mkdir(exist_ok=True)
		(outside / "private.md").write_text("`GFNotInCatalog`\n", encoding="utf-8")
		linked = docs / "linked"
		create_directory_link_fixture(outside, linked)
		try:
			self._set_documentation_roots(["res://docs"])
			contract_result = load_contract(self.project_root)
			link_analysis = documentation.analyze_documentation_references(
				self.project_root,
				contract_result,
			)
		finally:
			if linked.exists() or linked.is_symlink():
				linked.unlink() if linked.is_symlink() else os.rmdir(linked)
			(outside / "private.md").unlink()
			outside.rmdir()

		self.assertEqual(link_analysis["status"], "partial")
		self.assertEqual(link_analysis["unsafe_directory_count"], 1)
		self.assertEqual(link_analysis["reference_count"], 1)
		self.assertEqual(link_analysis["references"][0]["source_path"], "res://docs/GUIDE.MD")
		directory_pin = documentation._directory_snapshot(self.project_root, docs)
		self.assertIsNotNone(directory_pin)
		with mock.patch.object(
			documentation,
			"_directory_snapshot",
			side_effect=[directory_pin, directory_pin, (0, 0, 0, 0, 0)],
		):
			directory_drift = documentation._scan_documentation(
				self.project_root,
				(("res://docs", docs),),
				documentation._public_owner_records(catalog.load_api_index()),
				max_files=documentation.MAX_DOCUMENT_FILES,
				max_file_bytes=documentation.MAX_DOCUMENT_BYTES,
				max_total_bytes=documentation.MAX_DOCUMENT_SCAN_BYTES,
			)
		self.assertFalse(directory_drift["scan_complete"])
		self.assertEqual(directory_drift["directory_identity_drift_count"], 1)

		inside_target = docs / "real/subdir"
		inside_target.mkdir(parents=True)
		inside_link = docs / "inside-link"
		create_directory_link_fixture(docs / "real", inside_link)
		try:
			self._set_documentation_roots(["res://docs/inside-link/subdir"])
			linked_component = documentation.analyze_documentation_references(
				self.project_root,
				load_contract(self.project_root),
			)
		finally:
			if inside_link.exists() or inside_link.is_symlink():
				inside_link.unlink() if inside_link.is_symlink() else os.rmdir(inside_link)

		self.assertEqual(linked_component["status"], "partial")
		self.assertEqual(linked_component["documentation_roots"][0]["status"], "unsafe")
		self._set_documentation_roots(["res://docs"])
		contract_result = load_contract(self.project_root)

		roots, states, pins = documentation._documentation_roots(
			self.project_root,
			contract_result["contract"]["architecture"],
		)
		drifted_pins = dict(pins)
		drifted_pins["res://docs"] = (0, 0, 0, 0, 0)
		with mock.patch.object(
			documentation,
			"_documentation_roots",
			side_effect=[
				(roots, copy.deepcopy(states), pins),
				(roots, copy.deepcopy(states), drifted_pins),
			],
		):
			drift_analysis = documentation.analyze_documentation_references(
				self.project_root,
				contract_result,
			)

		self.assertEqual(drift_analysis["status"], "partial")
		self.assertEqual(drift_analysis["documentation_roots"][0]["status"], "drifted")

	def test_issue_122_markdown_links_share_file_budget_and_snapshot_bounds(self) -> None:
		docs = self.project_root / "docs"
		docs.mkdir()
		outside = self.project_root.parent / f"{self.project_root.name}-markdown-link-targets"
		(outside / "a").mkdir(parents=True)
		(outside / "b").mkdir()
		links = (docs / "a.md", docs / "b.md")
		create_directory_link_fixture(outside / "a", links[0])
		create_directory_link_fixture(outside / "b", links[1])
		try:
			self._set_documentation_roots(["res://docs"])
			analysis = documentation.analyze_documentation_references(
				self.project_root,
				load_contract(self.project_root),
				max_files=1,
			)
			report = snapshot.build_snapshot(self.project_root)
			report["project"]["documentation_reference_analysis"] = analysis
		finally:
			for link in links:
				if link.exists() or link.is_symlink():
					link.unlink() if link.is_symlink() else os.rmdir(link)
			shutil.rmtree(outside)

		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["entry_count"], 2)
		self.assertEqual(analysis["file_count"], 1)
		self.assertEqual(analysis["unsafe_file_path_count"], 1)
		self.assertLessEqual(analysis["unsafe_file_path_count"], analysis["file_count"])
		self.assertEqual(analysis["scan_truncation_reason"], "file_count")
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_issue_122_entry_budget_uses_one_enumeration_only_sentinel(self) -> None:
		kept = mock.Mock()
		kept.name = "kept.md"
		sentinel = mock.MagicMock()
		type(sentinel).name = mock.PropertyMock(
			side_effect=AssertionError("the sentinel name must not be retained or sorted")
		)
		with mock.patch.object(documentation.os, "scandir") as scandir:
			scandir.return_value.__enter__.return_value = iter((kept, sentinel))
			names, truncated, failed = documentation._bounded_directory_entry_names(
				self.project_root,
				1,
			)

		self.assertEqual(names, ("kept.md",))
		self.assertTrue(truncated)
		self.assertFalse(failed)

	def test_issue_122_actionable_and_advisory_evidence_are_independently_bounded(self) -> None:
		docs = self.project_root / "docs"
		docs.mkdir()
		(docs / "b.md").write_text(
			"`GFNotInCatalogTwo`\n"
			"GFNotInCatalogFour prose\n",
			encoding="utf-8",
		)
		(docs / "a.md").write_text(
			"`GFArchitecture`\n"
			"`GFNotInCatalogOne`\n"
			"GFNotInCatalogThree prose\n",
			encoding="utf-8",
		)
		self._set_documentation_roots(["res://docs"])
		contract_result = load_contract(self.project_root)
		with (
			mock.patch.object(documentation, "MAX_REFERENCE_EVIDENCE", 1),
			mock.patch.object(documentation, "MAX_ACTIONABLE_EVIDENCE", 1),
			mock.patch.object(documentation, "MAX_ADVISORY_EVIDENCE", 1),
		):
			first = documentation.analyze_documentation_references(self.project_root, contract_result)
			second = documentation.analyze_documentation_references(self.project_root, contract_result)

		self.assertEqual(first, second)
		self.assertEqual(first["reference_count"], 3)
		self.assertTrue(first["references_truncated"])
		self.assertEqual(len(first["references"]), 1)
		self.assertEqual(first["actionable_count"], 2)
		self.assertTrue(first["actionable_references_truncated"])
		self.assertEqual(len(first["actionable_references"]), 1)
		self.assertEqual(first["actionable_references"][0]["owner_name"], "GFNotInCatalogOne")
		self.assertEqual(first["advisory_count"], 2)
		self.assertTrue(first["advisories_truncated"])
		self.assertEqual(len(first["advisories"]), 1)
		drift_codes = {
			item["code"] for item in snapshot._documentation_reference_drift_issues(first)
		}
		self.assertIn("documentation_gf_reference_evidence_truncated", drift_codes)

	def test_issue_122_invalid_or_mismatched_catalog_never_derives_clean_evidence(self) -> None:
		docs = self.project_root / "docs"
		docs.mkdir()
		(docs / "guide.md").write_text("`GFArchitecture.strict_dependency_lookup`\n", encoding="utf-8")
		self._set_documentation_roots(["res://docs"])
		contract_result = load_contract(self.project_root)

		invalid_index = copy.deepcopy(catalog.load_api_index())
		invalid_index["source_digest"] = "0" * 64
		invalid = documentation.analyze_documentation_references(
			self.project_root,
			contract_result,
			api_index=invalid_index,
		)
		self.assertEqual(invalid["status"], "catalog_invalid")
		self.assertFalse(invalid["complete"])
		self.assertEqual(invalid["reference_count"], 0)
		with mock.patch.object(catalog, "load_api_index", side_effect=ValueError("catalog unavailable")):
			unavailable = documentation.analyze_documentation_references(
				self.project_root,
				contract_result,
			)
		self.assertEqual(unavailable["status"], "catalog_invalid")
		self.assertFalse(unavailable["complete"])
		self.assertEqual(unavailable["reference_count"], 0)

		incomplete_index = copy.deepcopy(catalog.load_api_index())
		incomplete_index["classes"]["GFArchitecture"]["members"][0].pop("name")
		payload = {key: value for key, value in incomplete_index.items() if key != "source_digest"}
		incomplete_index["source_digest"] = paths.sha256_bytes(paths.canonical_json_bytes(payload))
		incomplete = documentation.analyze_documentation_references(
			self.project_root,
			contract_result,
			api_index=incomplete_index,
		)
		self.assertEqual(incomplete["status"], "catalog_invalid")
		self.assertEqual(incomplete["reference_count"], 0)

		malformed_cases = {
			"null-dependencies": ("package", "dependencies", None),
			"integer-dependencies": ("package", "dependencies", 1),
			"non-string-dependency": ("package", "dependencies", [{}]),
			"unhashable-owner-package": ("class", "package_id", []),
		}
		for label, (record_kind, field, value) in malformed_cases.items():
			with self.subTest(label=label):
				malformed_index = copy.deepcopy(catalog.load_api_index())
				if record_kind == "package":
					malformed_index["packages"][0][field] = value
				else:
					first_class = next(iter(malformed_index["classes"].values()))
					first_class[field] = value
				payload = {
					key: item for key, item in malformed_index.items()
					if key != "source_digest"
				}
				malformed_index["source_digest"] = paths.sha256_bytes(
					paths.canonical_json_bytes(payload)
				)
				malformed = documentation.analyze_documentation_references(
					self.project_root,
					contract_result,
					api_index=malformed_index,
				)
				self.assertEqual(malformed["status"], "catalog_invalid")
				self.assertFalse(malformed["complete"])
				self.assertEqual(malformed["reference_count"], 0)
				malformed_report = snapshot.build_snapshot(self.project_root)
				malformed_report["project"]["documentation_reference_analysis"] = malformed
				self.assertEqual(
					validate_schema_file(
						malformed_report,
						SCHEMA_ROOT / "project_snapshot.schema.json",
					),
					[],
				)

		cyclic_index = copy.deepcopy(catalog.load_api_index())
		cyclic_index["classes"]["GFSystem"]["extends"] = "GFActionQueueSystem"
		payload = {key: value for key, value in cyclic_index.items() if key != "source_digest"}
		cyclic_index["source_digest"] = paths.sha256_bytes(paths.canonical_json_bytes(payload))
		cyclic = documentation.analyze_documentation_references(
			self.project_root,
			contract_result,
			api_index=cyclic_index,
		)
		self.assertEqual(cyclic["status"], "catalog_invalid")
		self.assertEqual(cyclic["reference_count"], 0)

		wrong_type_index = copy.deepcopy(catalog.load_api_index())
		wrong_type_index["schema_version"] = "2"
		payload = {key: value for key, value in wrong_type_index.items() if key != "source_digest"}
		wrong_type_index["source_digest"] = paths.sha256_bytes(paths.canonical_json_bytes(payload))
		wrong_type = documentation.analyze_documentation_references(
			self.project_root,
			contract_result,
			api_index=wrong_type_index,
		)
		self.assertEqual(wrong_type["status"], "catalog_invalid")
		self.assertEqual(wrong_type["catalog"]["schema_version"], 0)
		report = snapshot.build_snapshot(self.project_root)
		report["project"]["documentation_reference_analysis"] = wrong_type
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

		plugin_path = self.project_root / "addons/gf/plugin.cfg"
		plugin_path.write_text('[plugin]\nname="GF"\nversion="0.0.0"\n', encoding="utf-8")
		mismatched = documentation.analyze_documentation_references(
			self.project_root,
			contract_result,
		)
		self.assertEqual(mismatched["status"], "catalog_invalid")
		self.assertFalse(mismatched["catalog"]["matches_project"])
		self.assertEqual(mismatched["reference_count"], 0)

		deep_cycle_index = copy.deepcopy(catalog.load_api_index())
		chain_ids = [f"gf.test.deep.{index:04d}" for index in range(1_100)]
		deep_cycle_index["packages"].extend(
			{
				"id": package_id,
				"dependencies": [chain_ids[(index + 1) % len(chain_ids)]],
			}
			for index, package_id in enumerate(chain_ids)
		)
		deep_cycle_index["package_count"] = len(deep_cycle_index["packages"])
		payload = {key: value for key, value in deep_cycle_index.items() if key != "source_digest"}
		deep_cycle_index["source_digest"] = paths.sha256_bytes(paths.canonical_json_bytes(payload))
		deep_cycle = documentation.analyze_documentation_references(
			self.project_root,
			contract_result,
			api_index=deep_cycle_index,
		)
		self.assertEqual(deep_cycle["status"], "catalog_invalid")
		self.assertEqual(deep_cycle["reference_count"], 0)
		self.assertTrue(any("cycle" in item for item in deep_cycle["catalog_issues"]))

	def test_issue_122_inherited_public_members_are_current_catalog_references(self) -> None:
		docs = self.project_root / "docs"
		docs.mkdir()
		(docs / "guide.md").write_text("`GFAsyncScope.cancel_requested`\n", encoding="utf-8")
		self._set_documentation_roots(["res://docs"])

		analysis = documentation.analyze_documentation_references(
			self.project_root,
			load_contract(self.project_root),
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["actionable_count"], 0)
		self.assertEqual(analysis["references"][0]["status"], "current")

	def test_issue_122_snapshot_v8_schema_drift_and_fixtures_are_closed(self) -> None:
		docs = self.project_root / "docs"
		docs.mkdir()
		(docs / "guide.md").write_text(
			"`GFArchitecture.fail_on_missing_declared_dependencies`\n"
			"`GFNotInCatalog`\n"
			"GFNotInCatalog appears in prose.\n",
			encoding="utf-8",
		)
		self._set_documentation_roots(["res://docs"])

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["documentation_reference_analysis"]
		codes = {item["code"] for item in report["drift"]["issues"]}
		self.assertEqual(TOOL_VERSION, "11.0.0")
		self.assertEqual(CONTRACT_SCHEMA_VERSION, 7)
		self.assertEqual(SNAPSHOT_SCHEMA_VERSION, 11)
		self.assertEqual(report["schema_version"], 11)
		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["actionable_count"], 2)
		self.assertEqual(analysis["advisory_count"], 1)
		self.assertIn("stale_gf_api_member_reference", codes)
		self.assertIn("stale_gf_api_owner_reference", codes)
		self.assertIn("documentation_gf_reference_advisory", codes)
		self.assertFalse(report["drift"]["ok"])
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

		contract = json.loads(ISSUE_122_CONTRACT_FIXTURE_PATH.read_text(encoding="utf-8"))
		fixture_analysis = json.loads(ISSUE_122_ANALYSIS_FIXTURE_PATH.read_text(encoding="utf-8"))
		fixture_report = snapshot.build_snapshot(self.project_root)
		fixture_report["project"]["documentation_reference_analysis"] = fixture_analysis
		self.assertIn("const_mismatch", {item["code"] for item in validate_schema_file(contract, SCHEMA_ROOT / "project_contract.schema.json")})
		self.assertEqual(validate_schema_file(fixture_report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])
		snapshot_schema = json.loads(
			(SCHEMA_ROOT / "project_snapshot.schema.json").read_text(encoding="utf-8")
		)
		analysis_properties = snapshot_schema["properties"]["project"]["properties"][
			"documentation_reference_analysis"
		]["properties"]
		self.assertEqual(analysis_properties["documentation_roots"]["maxItems"], 100)
		self.assertEqual(analysis_properties["entry_count"]["maximum"], 100_000)
		self.assertEqual(analysis_properties["unsafe_file_path_count"]["maximum"], 10_000)
		self.assertEqual(analysis_properties["unsafe_directory_count"]["maximum"], 100_100)
		self.assertEqual(analysis_properties["directory_identity_drift_count"]["maximum"], 100_100)
		self.assertEqual(
			paths.sha256_json(contract),
			"2ceefb40593416c8f49561bc7b0af76a8b0949a12c616b0cb09e4703fe094c64",
		)
		self.assertEqual(
			paths.sha256_json(fixture_analysis),
			"4ae0fa1900b4d6d4679a349fbe66d0af1144d1c0e334b4c6fa55ad36a160cafa",
		)

	def test_module_dependency_analysis_accepts_declared_class_and_resource_edges(self) -> None:
		self._set_modules([
			self._module("core", allowed=["shared"]),
			self._module("shared"),
		])
		shared_root = self.project_root / "features/shared"
		(shared_root / "shared_type.gd").write_text(
			"class_name SharedType\nextends RefCounted\n",
			encoding="utf-8",
		)
		(shared_root / "data.tres").write_text("[gd_resource format=3]\n", encoding="utf-8")
		(self.project_root / "features/core/use_shared.gd").write_text(
			'extends Node\nvar value: SharedType\nconst DATA = preload("res://features/shared/data.tres")\n',
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual(analysis["edges"][0]["source_module"], "core")
		self.assertEqual(analysis["edges"][0]["target_module"], "shared")
		self.assertEqual(analysis["edges"][0]["kinds"], ["class_name", "resource_load"])
		self.assertNotIn("undeclared_module_dependency", {item["code"] for item in report["drift"]["issues"]})
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_module_dependency_analysis_accepts_absent_generated_output_targets(self) -> None:
		generated_root = "res://generated/reports"
		self._set_modules([
			self._module("tools", allowed=["generated_reports"]),
			self._module(
				"generated_reports",
				ownership="generated",
				root=generated_root,
			),
		])
		(self.project_root / "generated/reports").rmdir()
		(self.project_root / "features/tools/write_reports.gd").write_text(
			"extends Node\n"
			'const REPORT := "res://generated/reports/daily/report.json"\n'
			'const SCREENSHOT := "res://generated/reports/screenshots/frame.png"\n'
			'const ADJACENT := "res://generated/reports-other/report.json"\n',
			encoding="utf-8",
		)

		contract_result = load_contract(self.project_root)
		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]
		edge = analysis["edges"][0]
		drift_codes = {item["code"] for item in report["drift"]["issues"]}
		module_counts = {
			item["module_id"]: item
			for item in analysis["module_file_counts"]
		}

		self.assertTrue(contract_result["ok"], contract_result)
		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertEqual(analysis["missing_root_count"], 0)
		self.assertEqual(analysis["scanned_file_count"], 1)
		self.assertEqual(module_counts["generated_reports"]["file_count"], 0)
		self.assertEqual(module_counts["generated_reports"]["class_name_count"], 0)
		self.assertEqual(edge["source_module"], "tools")
		self.assertEqual(edge["target_module"], "generated_reports")
		self.assertEqual(edge["reference_count"], 2)
		self.assertEqual(edge["kinds"], ["generated_output"])
		self.assertFalse(edge["evidence_truncated"])
		self.assertEqual(
			[item["target_path"] for item in edge["evidence"]],
			[
				"res://generated/reports/daily/report.json",
				"res://generated/reports/screenshots/frame.png",
			],
		)
		self.assertTrue(all(item["kind"] == "generated_output" for item in edge["evidence"]))
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(
			analysis["advisory_reference_count"],
			1,
		)
		self.assertEqual(
			analysis["advisory_references"][0]["target_path"],
			"res://generated/reports-other/report.json",
		)
		self.assertNotIn(
			"module_dependency_analysis_incomplete",
			drift_codes,
		)
		self.assertNotIn("declared_module_root_missing", drift_codes)
		self.assertTrue(report["drift"]["ok"], report["drift"])
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

		with mock.patch.object(dependencies, "MAX_EDGE_EVIDENCE", 1):
			bounded_report = snapshot.build_snapshot(self.project_root)
		bounded_edge = bounded_report["project"]["module_dependency_analysis"]["edges"][0]

		self.assertEqual(bounded_edge["reference_count"], 2)
		self.assertEqual(len(bounded_edge["evidence"]), 1)
		self.assertTrue(bounded_edge["evidence_truncated"])
		self.assertEqual(
			validate_schema_file(bounded_report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_generated_output_edges_keep_dependency_policy_precedence(self) -> None:
		generated_module = self._module(
			"generated_reports",
			ownership="generated",
			root="res://generated/reports",
		)
		self._set_modules([self._module("tools"), generated_module])
		(self.project_root / "features/tools/write_reports.gd").write_text(
			"extends Node\n"
			'const REPORT := "res://generated/reports/daily/report.json"\n',
			encoding="utf-8",
		)
		fixtures = (
			("undeclared", self._module("tools"), "undeclared_module_dependency"),
			(
				"forbidden",
				self._module("tools", forbidden=["generated_reports"]),
				"forbidden_module_dependency",
			),
			(
				"allowed",
				self._module("tools", allowed=["generated_reports"]),
				"",
			),
		)
		for name, source_module, expected_code in fixtures:
			with self.subTest(name=name):
				self._set_modules([source_module, generated_module])

				report = snapshot.build_snapshot(self.project_root)
				analysis = report["project"]["module_dependency_analysis"]
				drift_codes = {item["code"] for item in report["drift"]["issues"]}

				self.assertEqual(len(analysis["edges"]), 1)
				self.assertEqual(analysis["edges"][0]["kinds"], ["generated_output"])
				self.assertEqual(
					analysis["edges"][0]["target_module"],
					"generated_reports",
				)
				if expected_code:
					self.assertIn(expected_code, drift_codes)
				else:
					self.assertNotIn("forbidden_module_dependency", drift_codes)
					self.assertNotIn("undeclared_module_dependency", drift_codes)
				if name == "forbidden":
					self.assertNotIn("undeclared_module_dependency", drift_codes)

	def test_absent_generated_output_root_rejects_a_linked_existing_prefix(self) -> None:
		generated_root = "res://generated/reports"
		modules = [
			self._module("tools", allowed=["generated_reports"]),
			self._module(
				"generated_reports",
				ownership="generated",
				root=generated_root,
			),
		]
		self._set_modules(modules)
		generated_parent = self.project_root / "generated"
		(generated_parent / "reports").rmdir()
		generated_parent.rmdir()
		linked_target = self.project_root / "generated-link-target"
		linked_target.mkdir()
		create_directory_link_fixture(linked_target, generated_parent)
		contract = {
			"architecture": {"modules": modules, "owned_resources": []},
			"framework": {"adapter_boundaries": []},
		}

		try:
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				contract,
				contract_valid=True,
			)
		finally:
			if os.path.lexists(generated_parent):
				if os.name == "nt":
					generated_parent.rmdir()
				else:
					generated_parent.unlink()

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["unsafe_path_count"], 1)
		self.assertEqual(analysis["missing_root_count"], 0)
		self.assertEqual(analysis["edges"], [])

	def test_module_dependency_analysis_does_not_scan_present_generated_output_roots(self) -> None:
		generated_root = "res://generated/reports"
		self._set_modules([
			self._module("tools", allowed=["generated_reports"]),
			self._module(
				"generated_reports",
				ownership="generated",
				root=generated_root,
			),
		])
		(self.project_root / "features/tools/write_reports.gd").write_text(
			"class_name ToolReportWriter\n"
			"extends Node\n"
			'const REPORT := "res://generated/reports/ignored/nested/report.json"\n',
			encoding="utf-8",
		)
		generated_path = self.project_root / "generated/reports"
		(generated_path / "generated_type.gd").write_text(
			"class_name ToolReportWriter\n"
			"extends RefCounted\n"
			"var architecture := GFArchitecture.new()\n",
			encoding="utf-8",
		)
		(generated_path / "data.tres").write_text("[gd_resource format=3]\n", encoding="utf-8")
		ignored_path = generated_path / "ignored"
		ignored_path.mkdir()
		(ignored_path / ".gdignore").write_text("", encoding="utf-8")
		(ignored_path / "hidden.gd").write_text(
			"class_name HiddenGeneratedType\n"
			"extends RefCounted\n"
			"var writer: ToolReportWriter\n"
			'const SOURCE := "res://features/tools/write_reports.gd"\n',
			encoding="utf-8",
		)
		ignored_nested_path = ignored_path / "nested"
		ignored_nested_path.mkdir()
		(ignored_nested_path / "report.json").write_text("{}\n", encoding="utf-8")

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]
		module_counts = {
			item["module_id"]: item
			for item in analysis["module_file_counts"]
		}

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["scanned_file_count"], 1)
		self.assertEqual(report["project"]["script_count"], 1)
		self.assertEqual(report["project"]["scanned_script_count"], 1)
		self.assertEqual(report["project"]["gf_api_usage"], [])
		self.assertEqual(analysis["ambiguous_class_name_count"], 0)
		self.assertEqual(module_counts["tools"]["file_count"], 1)
		self.assertEqual(module_counts["tools"]["class_name_count"], 1)
		self.assertEqual(module_counts["generated_reports"]["file_count"], 0)
		self.assertEqual(module_counts["generated_reports"]["class_name_count"], 0)
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual(analysis["edges"][0]["source_module"], "tools")
		self.assertEqual(analysis["edges"][0]["target_module"], "generated_reports")
		self.assertEqual(analysis["edges"][0]["kinds"], ["generated_output"])
		self.assertEqual(
			analysis["edges"][0]["evidence"][0]["target_path"],
			"res://generated/reports/ignored/nested/report.json",
		)
		self.assertEqual(analysis["cycles"], [])
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_generated_output_file_root_never_consumes_source_scan_budget(self) -> None:
		generated_root = "res://generated/output.gd"
		self._set_modules([
			self._module("tools"),
			self._module(
				"generated_output",
				ownership="generated",
				root=generated_root,
			),
		])
		(self.project_root / "features/tools/main.gd").write_text(
			"extends Node\n",
			encoding="utf-8",
		)
		generated_path = self.project_root / "generated/output.gd"
		generated_path.rmdir()
		generated_path.write_text(
			"extends Node\nvar architecture := GFArchitecture.new()\n",
			encoding="utf-8",
		)

		contract_result = load_contract(self.project_root)
		with mock.patch.object(snapshot, "_MAX_PROJECT_SCRIPTS", 1):
			report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertTrue(contract_result["ok"], contract_result)
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["unsafe_path_count"], 1)
		self.assertEqual(report["project"]["script_count"], 1)
		self.assertEqual(report["project"]["scanned_script_count"], 1)
		self.assertFalse(report["project"]["source_scan_truncated"])
		self.assertEqual(report["project"]["gf_api_usage"], [])

	def test_invalid_contract_cannot_hide_generated_source_scan_evidence(self) -> None:
		generated_module = self._module(
			"generated_reports",
			ownership="generated",
			root="res://generated/reports",
		)
		self._set_modules([
			self._module("tools", allowed=["missing_module"]),
			generated_module,
		])
		(self.project_root / "features/tools/main.gd").write_text(
			"extends Node\n",
			encoding="utf-8",
		)
		(self.project_root / "generated/reports/poison.gd").write_text(
			"extends Node\nvar architecture := GFArchitecture.new()\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)

		self.assertFalse(report["contract"]["valid"])
		self.assertEqual(
			report["project"]["module_dependency_analysis"]["status"],
			"contract_invalid",
		)
		self.assertEqual(report["project"]["script_count"], 2)
		self.assertEqual(report["project"]["scanned_script_count"], 2)
		self.assertIn("GFArchitecture", report["project"]["gf_api_usage"])

	def test_architecture_external_adapter_modules_remain_source_scanned(self) -> None:
		self._set_modules([
			self._module("bridge", allowed=["shared"], ownership="external_adapter"),
			self._module("shared"),
		])
		(self.project_root / "features/shared/shared_type.gd").write_text(
			"class_name SharedAdapterInput\nextends RefCounted\n",
			encoding="utf-8",
		)
		(self.project_root / "features/bridge/client.gd").write_text(
			"class_name ProjectExternalAdapter\n"
			"extends RefCounted\n"
			"var input: SharedAdapterInput\n"
			"var architecture := GFArchitecture.new()\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]
		module_counts = {
			item["module_id"]: item
			for item in analysis["module_file_counts"]
		}

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["scanned_file_count"], 2)
		self.assertEqual(report["project"]["script_count"], 2)
		self.assertEqual(report["project"]["scanned_script_count"], 2)
		self.assertIn("GFArchitecture", report["project"]["gf_api_usage"])
		self.assertEqual(module_counts["bridge"]["file_count"], 1)
		self.assertEqual(module_counts["bridge"]["class_name_count"], 1)
		self.assertEqual(analysis["edges"][0]["source_module"], "bridge")
		self.assertEqual(analysis["edges"][0]["target_module"], "shared")
		self.assertEqual(analysis["edges"][0]["kinds"], ["class_name"])
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_generated_module_roots_keep_ownership_safety_limits(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		base_contract = json.loads(contract_path.read_text(encoding="utf-8"))
		fixtures = {
			"non_canonical": (
				[
					self._module("generated_traversal", ownership="generated", root="res://generated/../reports"),
				],
				"non_canonical_ownership_root",
			),
			"overlap": (
				[
					self._module("generated_parent", ownership="generated", root="res://generated/reports"),
					self._module("generated_child", ownership="generated", root="res://generated/reports/daily"),
				],
				"ownership_root_overlap",
			),
			"reserved": (
				[
					self._module("generated_framework", ownership="generated", root="res://Addons/GF/generated"),
				],
				"framework_ownership_root",
			),
			"root_count": (
				[{
					**self._module("generated_many", ownership="generated"),
					"roots": [f"res://generated/output_{index:02d}" for index in range(21)],
				}],
				"max_items",
			),
		}
		for name, (modules, expected_code) in fixtures.items():
			with self.subTest(name=name):
				contract = copy.deepcopy(base_contract)
				contract["architecture"]["modules"] = modules
				contract_path.write_text(
					json.dumps(contract, ensure_ascii=False),
					encoding="utf-8",
				)

				result = load_contract(self.project_root)

				self.assertFalse(result["ok"])
				self.assertIn(expected_code, {item["code"] for item in result["issues"]})

	def test_module_dependency_analysis_accepts_adapter_targets_without_emitting_adapter_source_edges(
		self,
	) -> None:
		self._set_modules([self._module("core", allowed=["platform_adapter"])])
		self._set_adapter_boundaries([self._adapter("platform_adapter")])
		adapter_root = self.project_root / "adapters/platform_adapter"
		adapter_root.mkdir(parents=True)
		(adapter_root / "client.gd").write_text(
			"class_name PlatformAdapterClient\n"
			"extends RefCounted\n"
			"var project_type: CoreProjectType\n",
			encoding="utf-8",
		)
		(adapter_root / "settings.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/use_adapter.gd").write_text(
			"class_name CoreProjectType\n"
			"extends Node\n"
			"var client: PlatformAdapterClient\n"
			'const SETTINGS = preload("res://adapters/platform_adapter/settings.tres")\n',
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]
		drift_codes = {item["code"] for item in report["drift"]["issues"]}

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(
			analysis["edges"],
			[{
				"source_module": "core",
				"target_module": "platform_adapter",
				"reference_count": 2,
				"kinds": ["class_name", "resource_load"],
				"evidence_truncated": False,
				"evidence": [
					{
						"source_path": "res://features/core/use_adapter.gd",
						"target_path": "res://adapters/platform_adapter/client.gd",
						"kind": "class_name",
						"symbol": "PlatformAdapterClient",
						"line": 3,
					},
					{
						"source_path": "res://features/core/use_adapter.gd",
						"target_path": "res://adapters/platform_adapter/settings.tres",
						"kind": "resource_load",
						"symbol": "res://adapters/platform_adapter/settings.tres",
						"line": 4,
					},
				],
			}],
		)
		self.assertEqual(analysis["cycles"], [])
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertNotIn("undeclared_module_dependency", drift_codes)
		self.assertNotIn("unowned_project_resource_reference", drift_codes)
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_module_dependency_analysis_enforces_adapter_dependency_policy(self) -> None:
		self._set_modules([self._module("core")])
		self._set_adapter_boundaries([self._adapter("platform_adapter")])
		adapter_root = self.project_root / "adapters/platform_adapter"
		adapter_root.mkdir(parents=True)
		(adapter_root / "client.gd").write_text(
			"class_name PlatformAdapterClient\nextends RefCounted\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/use_adapter.gd").write_text(
			"extends Node\nvar client: PlatformAdapterClient\n",
			encoding="utf-8",
		)

		undeclared_report = snapshot.build_snapshot(self.project_root)
		undeclared_codes = {item["code"] for item in undeclared_report["drift"]["issues"]}
		undeclared_analysis = undeclared_report["project"]["module_dependency_analysis"]

		self.assertEqual(undeclared_analysis["edges"][0]["target_module"], "platform_adapter")
		self.assertEqual(undeclared_analysis["unowned_reference_count"], 0)
		self.assertIn("undeclared_module_dependency", undeclared_codes)
		self.assertNotIn("unowned_project_resource_reference", undeclared_codes)

		self._set_modules([self._module("core", forbidden=["platform_adapter"])])
		forbidden_report = snapshot.build_snapshot(self.project_root)
		forbidden_codes = {item["code"] for item in forbidden_report["drift"]["issues"]}

		self.assertIn("forbidden_module_dependency", forbidden_codes)
		self.assertNotIn("undeclared_module_dependency", forbidden_codes)

		self._set_modules([self._module("core", allowed=["platform_adapter"])])
		allowed_report = snapshot.build_snapshot(self.project_root)
		allowed_codes = {item["code"] for item in allowed_report["drift"]["issues"]}

		self.assertNotIn("forbidden_module_dependency", allowed_codes)
		self.assertNotIn("undeclared_module_dependency", allowed_codes)

	def test_dependency_namespace_rejects_reserved_module_and_adapter_ids(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		base_contract = json.loads(contract_path.read_text(encoding="utf-8"))
		for component_kind in ("module", "adapter"):
			for reserved_id in ("gf", "godot"):
				with self.subTest(component_kind=component_kind, reserved_id=reserved_id):
					contract = copy.deepcopy(base_contract)
					modules = [self._module(reserved_id)] if component_kind == "module" else []
					adapters = [self._adapter(reserved_id)] if component_kind == "adapter" else []
					contract["architecture"]["modules"] = modules
					contract["framework"]["adapter_boundaries"] = adapters
					contract_path.write_text(
						json.dumps(contract, ensure_ascii=False),
						encoding="utf-8",
					)

					result = load_contract(self.project_root)
					plan = dependencies.TargetOwnershipPlan(modules, adapters)
					reserved_issues = [
						item for item in result["issues"]
						if item["code"] == "reserved_dependency_id"
					]

					self.assertFalse(result["ok"])
					self.assertEqual(
						[item["path"] for item in reserved_issues],
						[
							"$.architecture.modules[0].id"
							if component_kind == "module"
							else "$.framework.adapter_boundaries[0].id"
						],
					)
					self.assertEqual(plan.unsafe_path_count, 1)
					self.assertEqual(plan.roots, ())
					self.assertEqual(plan.module_ids, frozenset())

	def test_target_ownership_plan_rejects_duplicate_dependency_ids(self) -> None:
		fixtures = {
			"duplicate_module": (
				[self._module("shared"), self._module("shared")],
				[],
				frozenset({"shared"}),
			),
			"duplicate_adapter": (
				[],
				[self._adapter("shared"), self._adapter("shared")],
				frozenset(),
			),
			"module_adapter_collision": (
				[self._module("shared")],
				[self._adapter("shared")],
				frozenset({"shared"}),
			),
		}
		for name, (modules, adapters, expected_module_ids) in fixtures.items():
			with self.subTest(name=name):
				plan = dependencies.TargetOwnershipPlan(modules, adapters)

				self.assertEqual(plan.unsafe_path_count, 1)
				self.assertEqual(plan.roots, ())
				self.assertEqual(plan.module_ids, expected_module_ids)

	def test_module_dependency_analysis_keeps_adapter_roots_fail_closed(self) -> None:
		self._set_modules([self._module("core", allowed=["missing_adapter"])])
		self._set_adapter_boundaries([self._adapter("missing_adapter")])

		missing_report = snapshot.build_snapshot(self.project_root)
		missing_analysis = missing_report["project"]["module_dependency_analysis"]

		self.assertEqual(missing_analysis["status"], "partial")
		self.assertFalse(missing_analysis["complete"])
		self.assertEqual(missing_analysis["missing_root_count"], 1)
		self.assertIn(
			"module_dependency_analysis_incomplete",
			{item["code"] for item in missing_report["drift"]["issues"]},
		)

		unsafe_contract = {
			"architecture": {
				"modules": [self._module("core", allowed=["unsafe_adapter"])],
				"owned_resources": [],
			},
			"framework": {
				"adapter_boundaries": [{
					**self._adapter("unsafe_adapter"),
					"project_root": "res://Addons/GF",
				}],
			},
		}
		unsafe_analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			unsafe_contract,
			contract_valid=True,
		)

		self.assertEqual(unsafe_analysis["status"], "partial")
		self.assertFalse(unsafe_analysis["complete"])
		self.assertEqual(unsafe_analysis["unsafe_path_count"], 1)

		overlap_contract = {
			"architecture": {
				"modules": [self._module("core", allowed=["overlap_adapter"])],
				"owned_resources": [],
			},
			"framework": {
				"adapter_boundaries": [{
					**self._adapter("overlap_adapter"),
					"project_root": "res://features/core/adapter",
				}],
			},
		}
		overlap_analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			overlap_contract,
			contract_valid=True,
		)

		self.assertEqual(overlap_analysis["status"], "partial")
		self.assertFalse(overlap_analysis["complete"])
		self.assertEqual(overlap_analysis["unsafe_path_count"], 1)
		self.assertEqual(overlap_analysis["scanned_file_count"], 0)
		self.assertEqual(
			dependencies.TargetOwnershipPlan(
				overlap_contract["architecture"]["modules"],
				overlap_contract["framework"]["adapter_boundaries"],
			).owner_of("res://features/core/adapter/client.gd"),
			"",
		)

	def test_module_dependency_analysis_adapter_resources_do_not_consume_scan_budget(
		self,
	) -> None:
		self._set_modules([self._module("core", allowed=["platform_adapter"])])
		self._set_adapter_boundaries([self._adapter("platform_adapter")])
		adapter_root = self.project_root / "adapters/platform_adapter"
		adapter_root.mkdir(parents=True)
		(adapter_root / "large.tres").write_text("x" * 256, encoding="utf-8")
		(self.project_root / "features/core/source.gd").write_text(
			"extends Node\n",
			encoding="utf-8",
		)

		with mock.patch.object(dependencies, "MAX_DEPENDENCY_FILE_BYTES", 32):
			report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["scanned_file_count"], 1)
		self.assertEqual(analysis["oversized_file_count"], 0)

		(adapter_root / "large.gd").write_text("x" * 256, encoding="utf-8")
		with mock.patch.object(dependencies, "MAX_DEPENDENCY_FILE_BYTES", 32):
			oversized_report = snapshot.build_snapshot(self.project_root)
			oversized_analysis = oversized_report["project"]["module_dependency_analysis"]

		self.assertEqual(oversized_analysis["status"], "partial")
		self.assertFalse(oversized_analysis["complete"])
		self.assertTrue(oversized_analysis["truncated"])
		self.assertEqual(oversized_analysis["oversized_file_count"], 1)

	def test_module_dependency_analysis_records_adapter_descendant_walk_errors(self) -> None:
		module = self._module("core", allowed=["platform_adapter"])
		adapter = self._adapter("platform_adapter")
		self._set_modules([module])
		self._set_adapter_boundaries([adapter])
		adapter_root = self.project_root / "adapters/platform_adapter"
		blocked_root = adapter_root / "blocked"
		blocked_root.mkdir(parents=True)
		(blocked_root / "client.gd").write_text(
			"class_name BlockedAdapterClient\nextends RefCounted\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/use_adapter.gd").write_text(
			"extends Node\nvar client: BlockedAdapterClient\n",
			encoding="utf-8",
		)
		contract = {
			"architecture": {"modules": [module], "owned_resources": []},
			"framework": {"adapter_boundaries": [adapter]},
		}
		real_scandir = os.scandir

		def fail_blocked_scandir(path: object) -> os.ScandirIterator:
			if Path(os.fspath(path)) == blocked_root:
				raise PermissionError(
					13,
					"simulated descendant enumeration failure",
					os.fspath(path),
				)
			return real_scandir(path)

		with mock.patch.object(dependencies.os, "scandir", side_effect=fail_blocked_scandir):
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				contract,
				contract_valid=True,
			)

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["unsafe_path_count"], 1)
		self.assertEqual(analysis["scanned_file_count"], 1)
		self.assertEqual(analysis["edges"], [])

	def test_module_dependency_analysis_honors_adapter_root_gdignore(self) -> None:
		self._set_modules([self._module("core", allowed=["platform_adapter"])])
		self._set_adapter_boundaries([self._adapter("platform_adapter")])
		adapter_root = self.project_root / "adapters/platform_adapter"
		adapter_root.mkdir(parents=True)
		(adapter_root / ".gdignore").write_text("", encoding="utf-8")
		(adapter_root / "client.gd").write_text(
			"class_name IgnoredAdapterClient\nextends RefCounted\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/use_adapter.gd").write_text(
			"extends Node\nvar client: IgnoredAdapterClient\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["scanned_file_count"], 1)
		self.assertEqual(analysis["edges"], [])
		self.assertNotIn(
			"undeclared_module_dependency",
			{item["code"] for item in report["drift"]["issues"]},
		)

	def test_module_dependency_analysis_rejects_broken_gdignore_marker(self) -> None:
		module = self._module("core")
		self._set_modules([module])
		module_root = self.project_root / "features/core"
		(module_root / "visible.gd").write_text(
			"extends Node\n",
			encoding="utf-8",
		)
		marker_target = self.project_root / "gdignore-target"
		marker_target.mkdir()
		marker_path = module_root / ".gdignore"
		create_directory_link_fixture(marker_target, marker_path)
		marker_target.rmdir()
		self.assertTrue(os.path.lexists(marker_path))
		self.assertFalse(marker_path.exists())

		contract = {
			"architecture": {"modules": [module], "owned_resources": []},
			"framework": {"adapter_boundaries": []},
		}

		try:
			if os.name == "nt":
				# Windows 把失效的 junction 留在 directory_names 中。
				# 这里用 POSIX 的 file_names 分类呈现它的重解析身份。
				with mock.patch.object(
					dependencies.os,
					"walk",
					return_value=[(
						os.fspath(module_root),
						[],
						[".gdignore", "visible.gd"],
					)],
				):
					analysis = dependencies.analyze_module_dependencies(
						self.project_root,
						contract,
						contract_valid=True,
					)
			else:
				analysis = dependencies.analyze_module_dependencies(
					self.project_root,
					contract,
					contract_valid=True,
				)
		finally:
			if os.path.lexists(marker_path):
				if os.name == "nt":
					marker_path.rmdir()
				else:
					marker_path.unlink()

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["unsafe_path_count"], 1)
		self.assertEqual(analysis["scanned_file_count"], 1)

	def test_module_dependency_analysis_honors_adapter_descendant_gdignore(self) -> None:
		self._set_modules([self._module("core", allowed=["platform_adapter"])])
		self._set_adapter_boundaries([self._adapter("platform_adapter")])
		adapter_root = self.project_root / "adapters/platform_adapter"
		ignored_root = adapter_root / "ignored"
		ignored_root.mkdir(parents=True)
		(adapter_root / "visible.gd").write_text(
			"class_name VisibleAdapterClient\nextends RefCounted\n",
			encoding="utf-8",
		)
		(ignored_root / ".gdignore").write_text("", encoding="utf-8")
		(ignored_root / "hidden.gd").write_text(
			"class_name HiddenAdapterClient\nextends RefCounted\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/use_adapter.gd").write_text(
			"extends Node\n"
			"var visible: VisibleAdapterClient\n"
			"var hidden: HiddenAdapterClient\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["scanned_file_count"], 2)
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual(analysis["edges"][0]["target_module"], "platform_adapter")
		self.assertEqual(analysis["edges"][0]["reference_count"], 1)
		self.assertEqual(
			analysis["edges"][0]["evidence"][0]["symbol"],
			"VisibleAdapterClient",
		)

	def test_module_dependency_analysis_honors_module_descendant_gdignore(self) -> None:
		self._set_modules([self._module("core", allowed=["platform_adapter"])])
		self._set_adapter_boundaries([self._adapter("platform_adapter")])
		adapter_root = self.project_root / "adapters/platform_adapter"
		adapter_root.mkdir(parents=True)
		(adapter_root / "client.gd").write_text(
			"class_name PlatformAdapterClient\nextends RefCounted\n",
			encoding="utf-8",
		)
		module_root = self.project_root / "features/core"
		ignored_root = module_root / "ignored"
		ignored_root.mkdir()
		(ignored_root / ".gdignore").write_text("", encoding="utf-8")
		(ignored_root / "ignored_source.gd").write_text(
			"extends Node\nvar client: PlatformAdapterClient\n",
			encoding="utf-8",
		)
		(module_root / "visible_source.gd").write_text(
			"extends Node\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["scanned_file_count"], 2)
		self.assertEqual(analysis["module_file_counts"][0]["file_count"], 1)
		self.assertEqual(analysis["edges"], [])

	def test_module_dependency_analysis_honors_module_root_gdignore(self) -> None:
		self._set_modules([self._module("core", allowed=["platform_adapter"])])
		self._set_adapter_boundaries([self._adapter("platform_adapter")])
		adapter_root = self.project_root / "adapters/platform_adapter"
		adapter_root.mkdir(parents=True)
		(adapter_root / "client.gd").write_text(
			"class_name PlatformAdapterClient\nextends RefCounted\n",
			encoding="utf-8",
		)
		module_root = self.project_root / "features/core"
		(module_root / ".gdignore").write_text("", encoding="utf-8")
		(module_root / "ignored_source.gd").write_text(
			"extends Node\nvar client: PlatformAdapterClient\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["scanned_file_count"], 1)
		self.assertEqual(analysis["module_file_counts"][0]["file_count"], 0)
		self.assertEqual(analysis["edges"], [])

	def test_module_dependency_analysis_preserves_unowned_evidence_with_adapters(self) -> None:
		self._set_modules([self._module("core", allowed=["platform_adapter"])])
		self._set_adapter_boundaries([self._adapter("platform_adapter")])
		(self.project_root / "adapters/platform_adapter").mkdir(parents=True)
		(self.project_root / "features/core/unowned.gd").write_text(
			'extends Node\nconst DATA = preload("res://outside/data.tres")\n',
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["unowned_reference_count"], 1)
		self.assertEqual(
			analysis["unowned_references"],
			[{
				"source_path": "res://features/core/unowned.gd",
				"target_path": "res://outside/data.tres",
				"line": 2,
			}],
		)
		self.assertIn(
			"unowned_project_resource_reference",
			{item["code"] for item in report["drift"]["issues"]},
		)

		(self.project_root / "features/core/unowned.gd").write_text(
			"extends Node\n"
			'const FIRST = preload("res://outside/first.tres")\n'
			'const SECOND = preload("res://outside/second.tres")\n',
			encoding="utf-8",
		)
		with mock.patch.object(dependencies, "MAX_UNOWNED_REFERENCE_EVIDENCE", 1):
			bounded_report = snapshot.build_snapshot(self.project_root)
			bounded_analysis = bounded_report["project"]["module_dependency_analysis"]

		self.assertEqual(bounded_analysis["unowned_reference_count"], 2)
		self.assertEqual(len(bounded_analysis["unowned_references"]), 1)
		self.assertTrue(bounded_analysis["unowned_references_truncated"])

	def test_module_dependency_analysis_preserves_literal_resource_path_characters(self) -> None:
		self._set_modules([
			self._module("core", allowed=["shared"]),
			self._module("shared"),
		])
		(self.project_root / "features/shared/[data].tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/use_shared.gd").write_text(
			'extends Node\nconst DATA = preload("res://features/shared/[data].tres")\n',
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual(analysis["edges"][0]["source_module"], "core")
		self.assertEqual(analysis["edges"][0]["target_module"], "shared")
		self.assertEqual(analysis["edges"][0]["kinds"], ["resource_load"])
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_module_dependency_analysis_ignores_bare_resource_root(self) -> None:
		self._set_modules([self._module("core")])
		(self.project_root / "features/core/scan_root.gd").write_text(
			'extends Node\nconst SCAN_ROOT := "res://"\n',
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(analysis["unowned_references"], [])
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_module_dependency_analysis_ignores_case_equivalent_reserved_framework_paths(
		self,
	) -> None:
		self._set_modules([self._module("core")])
		(self.project_root / "features/core/framework_paths.gd").write_text(
			"extends Node\n"
			"const FRAMEWORK_PATHS := [\n"
			'\t"res://addons/gf",\n'
			'\t"res://ADDONS/GF",\n'
			'\t"res://addons/gf/plugin.cfg",\n'
			'\t"res://AdDoNs/Gf/plugin.cfg",\n'
			"]\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(analysis["unowned_references"], [])
		self.assertNotIn(
			"unowned_project_resource_reference",
			{item["code"] for item in report["drift"]["issues"]},
		)
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_module_dependency_analysis_accepts_auditable_owned_resource_references(self) -> None:
		self._set_modules([self._module("core")])
		(self.project_root / "export_presets.cfg").write_text("[preset.0]\n", encoding="utf-8")
		self._set_owned_resources(["res://project.godot", "res://export_presets.cfg"])
		(self.project_root / "features/core/project_metadata.gd").write_text(
			'extends Node\nconst PROJECT_FILE := "res://project.godot"\n'
			'const EXPORT_PRESETS := "res://export_presets.cfg"\n',
			encoding="utf-8",
		)

		contract_result = load_contract(self.project_root)
		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]
		drift_codes = {item["code"] for item in report["drift"]["issues"]}

		self.assertTrue(contract_result["ok"], contract_result)
		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["declared_owned_resource_count"], 2)
		self.assertEqual(analysis["missing_owned_resource_count"], 0)
		self.assertEqual(analysis["unsafe_owned_resource_count"], 0)
		self.assertEqual(
			analysis["owned_resources"],
			[
				{"path": "res://export_presets.cfg", "status": "available"},
				{"path": "res://project.godot", "status": "available"},
			],
		)
		self.assertEqual(analysis["owned_resource_reference_count"], 2)
		self.assertFalse(analysis["owned_resource_references_truncated"])
		self.assertEqual(
			analysis["owned_resource_references"],
			[
				{
					"source_path": "res://features/core/project_metadata.gd",
					"target_path": "res://project.godot",
					"line": 2,
				},
				{
					"source_path": "res://features/core/project_metadata.gd",
					"target_path": "res://export_presets.cfg",
					"line": 3,
				},
			],
		)
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(analysis["edges"], [])
		self.assertNotIn("unowned_project_resource_reference", drift_codes)
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

		with mock.patch.object(dependencies, "MAX_OWNED_RESOURCE_REFERENCE_EVIDENCE", 1):
			bounded_analysis = snapshot.build_snapshot(self.project_root)["project"]["module_dependency_analysis"]
		self.assertEqual(bounded_analysis["owned_resource_reference_count"], 2)
		self.assertEqual(len(bounded_analysis["owned_resource_references"]), 1)
		self.assertTrue(bounded_analysis["owned_resource_references_truncated"])

	def test_module_dependency_analysis_fails_closed_for_invalid_owned_resources(self) -> None:
		self._set_modules([self._module("core")])
		(self.project_root / "governance").mkdir()
		(self.project_root / "features/core/project_metadata.gd").write_text(
			'extends Node\nconst MISSING := "res://missing.cfg"\n',
			encoding="utf-8",
		)
		self._set_owned_resources(["res://missing.cfg", "res://governance"])

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["missing_owned_resource_count"], 1)
		self.assertEqual(analysis["unsafe_owned_resource_count"], 1)
		self.assertEqual(
			analysis["owned_resources"],
			[
				{"path": "res://governance", "status": "unsafe"},
				{"path": "res://missing.cfg", "status": "missing"},
			],
		)
		self.assertEqual(analysis["owned_resource_reference_count"], 0)
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(analysis["advisory_reference_count"], 1)
		self.assertEqual(
			analysis["advisory_references"][0]["target_path"],
			"res://missing.cfg",
		)
		self.assertIn("module_dependency_analysis_incomplete", {item["code"] for item in report["drift"]["issues"]})
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

	def test_contract_rejects_bare_or_overlapping_owned_resources(self) -> None:
		self._set_modules([self._module("core")])
		self._set_owned_resources(["res://"])

		bare_result = load_contract(self.project_root)

		self.assertFalse(bare_result["ok"])
		self.assertTrue(any("owned_resources" in item["path"] for item in bare_result["issues"]))

		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["owned_resources"] = []
		contract["architecture"]["modules"][0]["roots"] = ["res://"]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
		bare_module_result = load_contract(self.project_root)

		self.assertFalse(bare_module_result["ok"])
		self.assertTrue(any(".roots[0]" in item["path"] for item in bare_module_result["issues"]))

		self._set_modules([self._module("core")])
		self._set_owned_resources(["res://governance//rules.cfg"])
		non_canonical_result = load_contract(self.project_root)

		self.assertFalse(non_canonical_result["ok"])
		self.assertIn("non_canonical_owned_resource_path", {item["code"] for item in non_canonical_result["issues"]})

		self._set_owned_resources(["res://governance/line\nbreak.cfg"])
		control_character_result = load_contract(self.project_root)
		control_character_snapshot = snapshot.build_snapshot(self.project_root)

		self.assertFalse(control_character_result["ok"])
		self.assertTrue(any("owned_resources" in item["path"] for item in control_character_result["issues"]))
		self.assertEqual(
			validate_schema_file(control_character_snapshot, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

		self._set_owned_resources(["res://Addons/GF/project.godot"])
		framework_result = load_contract(self.project_root)

		self.assertFalse(framework_result["ok"])
		self.assertIn("framework_owned_resource", {item["code"] for item in framework_result["issues"]})

		for unsafe_alias in (
			"res://governance/*.cfg",
			"res://governance/?.cfg",
			"res://governance/[rules].cfg",
			"res://addons./gf/plugin.cfg",
			"res://addons/gf./plugin.cfg",
			"res://addons/gf/plugin.cfg.",
			"res://governance/data:stream",
			"res://CON/settings.cfg",
		):
			with self.subTest(unsafe_alias=unsafe_alias):
				self._set_owned_resources([unsafe_alias])
				alias_result = load_contract(self.project_root)
				self.assertFalse(alias_result["ok"])
				self.assertTrue(
					{item["code"] for item in alias_result["issues"]}.intersection({
						"non_canonical_owned_resource_path",
						"pattern_mismatch",
					}),
				)

		self._set_owned_resources(["res://features/core/settings.cfg"])
		overlap_result = load_contract(self.project_root)

		self.assertFalse(overlap_result["ok"])
		self.assertIn("ownership_resource_overlap", {item["code"] for item in overlap_result["issues"]})

	def test_contract_rejects_owned_resources_and_adapter_roots_through_linked_parent(self) -> None:
		self._set_modules([self._module("core")])
		real_root = self.project_root / "governance-real"
		real_root.mkdir()
		(real_root / "rules.cfg").write_text("[rules]\n", encoding="utf-8")
		linked_root = self.project_root / "governance-link"
		create_directory_link_fixture(real_root, linked_root)
		self._set_owned_resources(["res://governance-link/rules.cfg"])

		owned_resource_result = load_contract(self.project_root)
		report = snapshot.build_snapshot(self.project_root)

		self.assertFalse(owned_resource_result["ok"])
		self.assertIn("unsafe_project_path", {item["code"] for item in owned_resource_result["issues"]})
		self.assertEqual(report["project"]["module_dependency_analysis"]["status"], "contract_invalid")
		self.assertEqual(validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"), [])

		self._set_owned_resources(["res://governance-real/rules.cfg"])
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["adapter_boundaries"] = [{
			"id": "governance_adapter",
			"provider": "test",
			"project_root": "res://governance-link",
			"responsibility": "Test linked adapter boundary",
		}]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		adapter_result = load_contract(self.project_root)

		self.assertFalse(adapter_result["ok"])
		self.assertIn("unsafe_project_path", {item["code"] for item in adapter_result["issues"]})

	def test_contract_rejects_nonportable_or_reserved_ownership_roots(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		for unsafe_root, expected_code in (
			("res://Addons/GF", "framework_ownership_root"),
			("res://addons./gf", "non_canonical_ownership_root"),
			("res://addons/gf.", "non_canonical_ownership_root"),
			("res://CON", "non_canonical_ownership_root"),
		):
			with self.subTest(unsafe_root=unsafe_root):
				contract = json.loads(contract_path.read_text(encoding="utf-8"))
				contract["architecture"]["modules"] = [{
					**self._module("unsafe"),
					"roots": [unsafe_root],
				}]
				contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

				result = load_contract(self.project_root)
				report = snapshot.build_snapshot(self.project_root)

				self.assertFalse(result["ok"])
				self.assertIn(expected_code, {item["code"] for item in result["issues"]})
				self.assertEqual(report["project"]["module_dependency_analysis"]["status"], "contract_invalid")

		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["modules"] = []
		contract["framework"]["adapter_boundaries"] = [{
			"id": "unsafe_adapter",
			"provider": "test",
			"project_root": "res://Addons/GF",
			"responsibility": "Must not alias the framework boundary",
		}]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		adapter_result = load_contract(self.project_root)
		self.assertFalse(adapter_result["ok"])
		self.assertIn("framework_ownership_root", {item["code"] for item in adapter_result["issues"]})

	def test_portable_ownership_path_identity_normalizes_case_and_unicode(self) -> None:
		composed = "res://adapters/platform/Café/Provider.gdextension"
		decomposed = "res://adapters/platform/cafe\u0301/provider.gdextension"

		self.assertEqual(
			paths.portable_ownership_path_identity(composed),
			paths.portable_ownership_path_identity(decomposed),
		)
		self.assertEqual(
			paths.portable_ownership_path_identity("res://adapters/../provider"),
			"",
		)

	def test_dependency_core_rejects_reserved_framework_root_when_contract_is_prevalidated(self) -> None:
		(self.project_root / "addons/gf/unsafe.gd").write_text(
			"extends Node\n",
			encoding="utf-8",
		)
		unsafe_module = {
			**self._module("unsafe"),
			"roots": ["res://Addons/GF"],
		}
		contract_data = {
			"architecture": {
				"modules": [unsafe_module],
				"owned_resources": [],
			},
		}

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			contract_data,
			contract_valid=True,
		)

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["scanned_file_count"], 0)
		self.assertEqual(analysis["unsafe_path_count"], 1)
		self.assertEqual(
			dependencies.TargetOwnershipPlan([unsafe_module]).owner_of("res://Addons/GF/unsafe.gd"),
			"",
		)

	def test_module_dependency_analysis_keeps_missing_module_roots_fail_closed(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["modules"] = [self._module("missing")]
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

		analysis = snapshot.build_snapshot(self.project_root)["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["missing_root_count"], 1)

	def test_module_dependency_analysis_enforces_forbidden_before_undeclared_edges(self) -> None:
		self._set_modules([
			self._module("core", forbidden=["shared"]),
			self._module("shared"),
		])
		(self.project_root / "features/shared/shared_type.gd").write_text(
			"class_name SharedType\nextends RefCounted\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/use_shared.gd").write_text(
			"extends Node\nvar value: SharedType\n",
			encoding="utf-8",
		)

		forbidden_report = snapshot.build_snapshot(self.project_root)
		forbidden_codes = {item["code"] for item in forbidden_report["drift"]["issues"]}
		self.assertIn("forbidden_module_dependency", forbidden_codes)
		self.assertNotIn("undeclared_module_dependency", forbidden_codes)

		self._set_modules([self._module("core"), self._module("shared")])
		undeclared_report = snapshot.build_snapshot(self.project_root)
		undeclared_issues = [
			item for item in undeclared_report["drift"]["issues"]
			if item["code"] == "undeclared_module_dependency"
		]
		self.assertEqual(len(undeclared_issues), 1)
		self.assertIn("res://features/core/use_shared.gd:2", undeclared_issues[0]["message"])

	def test_module_dependency_analysis_ignores_comments_and_ordinary_strings(self) -> None:
		self._set_modules([self._module("core"), self._module("shared")])
		(self.project_root / "features/shared/shared_type.gd").write_text(
			"class_name SharedType\nextends RefCounted\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/no_dependency.gd").write_text(
			'# SharedType\nvar label := "SharedType"\n',
			encoding="utf-8",
		)

		analysis = snapshot.build_snapshot(self.project_root)["project"]["module_dependency_analysis"]

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["edges"], [])

	def test_module_dependency_analysis_reports_observed_cycles_and_ambiguous_classes(self) -> None:
		self._set_modules([self._module("first"), self._module("second")])
		(self.project_root / "features/first/first_type.gd").write_text(
			"class_name FirstType\nextends RefCounted\nvar peer: SecondType\n",
			encoding="utf-8",
		)
		(self.project_root / "features/second/second_type.gd").write_text(
			"class_name SecondType\nextends RefCounted\nvar peer: FirstType\n",
			encoding="utf-8",
		)

		cycle_report = snapshot.build_snapshot(self.project_root)
		self.assertEqual(
			cycle_report["project"]["module_dependency_analysis"]["cycles"],
			[["first", "second"]],
		)
		self.assertIn("observed_module_dependency_cycle", {item["code"] for item in cycle_report["drift"]["issues"]})

		(self.project_root / "features/first/duplicate.gd").write_text(
			"class_name SecondType\nextends RefCounted\n",
			encoding="utf-8",
		)
		ambiguous_report = snapshot.build_snapshot(self.project_root)
		analysis = ambiguous_report["project"]["module_dependency_analysis"]
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["ambiguous_class_name_count"], 1)
		self.assertIn("ambiguous_project_class_name", {item["code"] for item in ambiguous_report["drift"]["issues"]})

	def test_cycle_diagnostic_reports_members_without_implying_unobserved_edges(self) -> None:
		self._set_modules([self._module(name) for name in ("a", "b", "c")])
		for source, target in (("a", "c"), ("c", "b"), ("b", "a")):
			(self.project_root / f"features/{source}/item.gd").write_text(
				f'extends Node\nfunc sample():\n\treturn load("res://features/{target}/item.gd")\n', encoding="utf-8",
			)
		for cyclic in (True, False):
			with self.subTest(cyclic=cyclic):
				if not cyclic:
					(self.project_root / "features/b/item.gd").write_text("extends Node\n", encoding="utf-8")
				report = snapshot.build_snapshot(self.project_root)
				graph = report["project"]["module_dependency_analysis"]
				self.assertTrue(graph["complete"])
				edges = {(edge["source_module"], edge["target_module"]) for edge in graph["edges"]}
				self.assertEqual(edges, {("a", "c"), ("c", "b")} | ({("b", "a")} if cyclic else set()))
				self.assertEqual(graph["cycles"], [["a", "b", "c"]] if cyclic else [])
				messages = [item["message"] for item in report["drift"]["issues"] if item["code"] == "observed_module_dependency_cycle"]
				self.assertEqual(messages, ["Observed module dependency cycle members: a, b, c."] if cyclic else [])

	def test_issue_96_dependency_budget_truncation_is_partial(self) -> None:
		self._set_modules([self._module("core"), self._module("shared")])
		(self.project_root / "features/core/a.gd").write_text("extends Node\n", encoding="utf-8")
		(self.project_root / "features/shared/b.gd").write_text("extends Node\n", encoding="utf-8")

		with mock.patch.object(dependencies, "MAX_DEPENDENCY_FILES", 1):
			report = snapshot.build_snapshot(self.project_root)

		analysis = report["project"]["module_dependency_analysis"]
		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertTrue(analysis["truncated"])
		self.assertIn("module_dependency_analysis_incomplete", {item["code"] for item in report["drift"]["issues"]})
		self.assertEqual(
			validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_issue_96_declared_generated_output_file_literal_remains_high_confidence(self) -> None:
		modules = [
			self._module("tools", allowed=["generated_report"]),
			self._module(
				"generated_report",
				ownership="generated",
				root="res://generated/report.json",
			),
		]
		tools_root = self.project_root / "features/tools"
		tools_root.mkdir(parents=True)
		(tools_root / "writer.gd").write_text(
			"extends Node\n"
			'const OUTPUT := "res://generated/report.json"\n'
			'const ADJACENT := "res://generated/report.json.bak"\n',
			encoding="utf-8",
		)

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(modules, []),
			contract_valid=True,
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual(analysis["edges"][0]["source_module"], "tools")
		self.assertEqual(analysis["edges"][0]["target_module"], "generated_report")
		self.assertEqual(analysis["edges"][0]["kinds"], ["generated_output"])
		self.assertEqual(analysis["edges"][0]["reference_count"], 1)
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(analysis["advisory_reference_count"], 1)
		self.assertEqual(
			analysis["advisory_references"][0]["target_path"],
			"res://generated/report.json.bak",
		)

	def test_issue_122_protocol_versions_are_frozen(self) -> None:
		self.assertEqual(
			(TOOL_VERSION, SNAPSHOT_SCHEMA_VERSION, CONTRACT_SCHEMA_VERSION),
			("11.0.0", 11, 7),
		)

	def test_issue_122_schema_identifiers_and_closed_protocol_enums_are_frozen(self) -> None:
		contract_schema = read_json_object(SCHEMA_ROOT / "project_contract.schema.json")
		snapshot_schema = read_json_object(SCHEMA_ROOT / "project_snapshot.schema.json")

		self.assertEqual(
			(contract_schema["$id"], contract_schema["properties"]["schema_version"]["const"]),
			("https://gf-framework.dev/schemas/project-contract-v7.json", 7),
		)
		self.assertEqual(
			(snapshot_schema["$id"], snapshot_schema["properties"]["schema_version"]["const"]),
			("https://gf-framework.dev/schemas/project-snapshot-v11.json", 11),
		)
		self.assertEqual(
			snapshot_schema["properties"]["contract"]["properties"]
			["current_schema_version"]["const"],
			7,
		)
		path_role_schema = (
			contract_schema["properties"]["architecture"]["properties"]["path_roles"]
			["items"]
		)
		source_domain_schema = (
			contract_schema["properties"]["architecture"]["properties"]["source_domains"]
			["items"]
		)
		analysis_schema = (
			snapshot_schema["properties"]["project"]["properties"]
			["module_dependency_analysis"]
		)
		api_policy_schema = (
			snapshot_schema["properties"]["project"]["properties"]
			["api_package_policy_analysis"]
		)
		documentation_schema = (
			snapshot_schema["properties"]["project"]["properties"]
			["documentation_reference_analysis"]
		)
		self.assertEqual(
			set(path_role_schema["properties"]["role"]["enum"]),
			{"scan_root", "test_fixture", "optional_input"},
		)
		self.assertEqual(
			set(source_domain_schema["properties"]["domain"]["enum"]),
			{"runtime", "test", "tool", "editor"},
		)
		self.assertEqual(
			set(api_policy_schema["properties"]["status"]["enum"]),
			{"contract_invalid", "catalog_invalid", "complete", "partial"},
		)
		self.assertEqual(
			set(documentation_schema["properties"]["status"]["enum"]),
			{"contract_invalid", "catalog_invalid", "not_configured", "complete", "partial"},
		)
		self.assertEqual(
			set(documentation_schema["properties"]["scan_truncation_reason"]["enum"]),
			{"", "entry_count", "file_count", "byte_budget"},
		)
		self.assertEqual(
			set(
				documentation_schema["properties"]["actionable_references"]["items"]
				["properties"]["status"]["enum"]
			),
			{"unknown_owner", "unknown_member"},
		)
		self.assertEqual(
			set(
				api_policy_schema["properties"]["actionable_observations"]["items"]
				["properties"]["policy"]["enum"]
			),
			{"outside_policy", "forbidden"},
		)
		self.assertEqual(
			set(analysis_schema["properties"]["status"]["enum"]),
			{"not_configured", "contract_invalid", "complete", "partial"},
		)
		self.assertEqual(
			set(
				analysis_schema["properties"]["advisory_references"]["items"]
				["properties"]["source_domain"]["enum"]
			),
			{"project", "test"},
		)
		self.assertEqual(
			set(
				analysis_schema["properties"]["path_role_references"]["items"]
				["properties"]["source_domain"]["enum"]
			),
			{"project", "test"},
		)
		self.assertEqual(
			analysis_schema["properties"]["path_roles"]["items"]["properties"]
			["covered_modules"]["maxItems"],
			160,
		)
		self.assertEqual(
			set(
				analysis_schema["properties"]["edges"]["items"]["properties"]
				["kinds"]["items"]["enum"]
			),
			{
				"class_name",
				"resource_load",
				"resource_field",
				"shader_include",
				"generated_output",
			},
		)

	def test_issue_96_fixture_shapes_and_canonical_hashes_are_stable(self) -> None:
		contract = json.loads(ISSUE_96_CONTRACT_FIXTURE_PATH.read_text(encoding="utf-8"))
		analysis = json.loads(ISSUE_96_ANALYSIS_FIXTURE_PATH.read_text(encoding="utf-8"))
		path_roles = contract["architecture"]["path_roles"]
		expected_analysis_fields = {
			"status",
			"complete",
			"truncated",
			"supported_extensions",
			"scanned_file_count",
			"scanned_byte_count",
			"oversized_file_count",
			"unreadable_file_count",
			"missing_root_count",
			"unsafe_path_count",
			"declared_owned_resource_count",
			"missing_owned_resource_count",
			"unsafe_owned_resource_count",
			"owned_resources",
			"owned_resource_reference_count",
			"owned_resource_references_truncated",
			"owned_resource_references",
			"declared_path_role_count",
			"partial_path_role_count",
			"path_roles",
			"path_role_reference_count",
			"path_role_references_truncated",
			"path_role_references",
			"path_role_dependency_violation_count",
			"path_role_dependency_violations_truncated",
			"path_role_dependency_violations",
			"advisory_reference_count",
			"advisory_references_truncated",
			"advisory_references",
			"unowned_reference_count",
			"unowned_references_truncated",
			"unowned_references",
			"module_file_counts",
			"ambiguous_class_name_count",
			"ambiguous_class_names_truncated",
			"ambiguous_class_names",
			"edges",
			"cycles",
		}

		self.assertEqual(contract["schema_version"], 3)
		self.assertEqual(
			contract["framework"]["adapter_boundaries"],
			[{
				"id": "platform_adapter",
				"provider": "fixture",
				"project_root": "res://features/platform_adapter",
				"responsibility": "Issue #96 Adapter coverage fixture.",
			}],
		)
		self.assertEqual(
			path_roles,
			[
				{"path": "res://features", "role": "scan_root"},
				{"path": "res://tests/fixtures", "role": "test_fixture"},
				{"path": "res://config/local.override.json", "role": "optional_input"},
			],
		)
		self.assertTrue(all(set(item) == {"path", "role"} for item in path_roles))
		self.assertEqual(set(analysis), expected_analysis_fields)
		self.assertEqual(
			{item["role"] for item in analysis["path_roles"]},
			{"scan_root", "test_fixture", "optional_input"},
		)
		scan_root_record = next(
			item for item in analysis["path_roles"] if item["role"] == "scan_root"
		)
		self.assertEqual(
			scan_root_record["covered_modules"],
			["core", "platform_adapter", "shared"],
		)
		self.assertTrue(
			all(
				set(item) == {"path", "role", "status", "exists", "covered_modules"}
				for item in analysis["path_roles"]
			),
		)
		self.assertTrue(
			all(
				set(item) == {"source_path", "target_path", "source_domain", "role", "line"}
				for item in analysis["path_role_references"]
			),
		)
		self.assertTrue(
			all(
				set(item) == {"source_path", "target_path", "source_domain", "line"}
				for item in analysis["advisory_references"]
			),
		)
		self.assertTrue(
			all(
				set(item) == {
					"source_path",
					"source_module",
					"target_path",
					"target_module",
					"line",
				}
				for item in analysis["path_role_dependency_violations"]
			),
		)
		self.assertEqual(
			paths.sha256_json(contract),
			"88fc9b137f8f16781d2f1686ade03e19e92830fd66a14c5718c320c3c39fcce0",
		)
		self.assertEqual(
			paths.sha256_json(analysis),
			"995801eb1ced29b037407768db7e60e2adb9a88f2e79184b91d75d3514d0725d",
		)

	def test_issue_96_v3_contract_requires_migration_while_v6_analysis_remains_embeddable(self) -> None:
		contract = json.loads(ISSUE_96_CONTRACT_FIXTURE_PATH.read_text(encoding="utf-8"))
		analysis = json.loads(ISSUE_96_ANALYSIS_FIXTURE_PATH.read_text(encoding="utf-8"))
		report = snapshot.build_snapshot(self.project_root)
		report["project"]["module_dependency_analysis"] = analysis

		with self.subTest(fixture="contract_v3"):
			issues = validate_schema_file(contract, SCHEMA_ROOT / "project_contract.schema.json")
			self.assertIn("const_mismatch", {item["code"] for item in issues})
			self.assertIn("missing_required", {item["code"] for item in issues})
		with self.subTest(fixture="snapshot_v6"):
			self.assertEqual(
				validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"),
				[],
			)

	def test_issue_96_schemas_keep_roles_and_source_domains_closed(self) -> None:
		contract = json.loads(ISSUE_96_CONTRACT_FIXTURE_PATH.read_text(encoding="utf-8"))
		unknown_role = copy.deepcopy(contract)
		unknown_role["architecture"]["path_roles"][0]["role"] = "ignore"
		role_metadata = copy.deepcopy(contract)
		role_metadata["architecture"]["path_roles"][0]["glob"] = "**/*.gd"

		unknown_role_issues = validate_schema_file(
			unknown_role,
			SCHEMA_ROOT / "project_contract.schema.json",
		)
		metadata_issues = validate_schema_file(
			role_metadata,
			SCHEMA_ROOT / "project_contract.schema.json",
		)

		self.assertIn(
			("enum_mismatch", "$.architecture.path_roles[0].role"),
			{(item["code"], item["path"]) for item in unknown_role_issues},
		)
		self.assertIn(
			("unknown_field", "$.architecture.path_roles[0].glob"),
			{(item["code"], item["path"]) for item in metadata_issues},
		)

		analysis = json.loads(ISSUE_96_ANALYSIS_FIXTURE_PATH.read_text(encoding="utf-8"))
		analysis["advisory_references"][0]["source_domain"] = "runtime"
		report = snapshot.build_snapshot(self.project_root)
		report["schema_version"] = 6
		report["generator_version"] = "6.0.0"
		report["contract"]["current_schema_version"] = 3
		report["project"]["module_dependency_analysis"] = analysis
		domain_issues = validate_schema_file(
			report,
			SCHEMA_ROOT / "project_snapshot.schema.json",
		)

		self.assertIn(
			(
				"enum_mismatch",
				"$.project.module_dependency_analysis.advisory_references[0].source_domain",
			),
			{(item["code"], item["path"]) for item in domain_issues},
		)

	def test_issue_96_contract_rejects_noncanonical_reserved_or_overlapping_path_roles(self) -> None:
		base = json.loads(ISSUE_96_CONTRACT_FIXTURE_PATH.read_text(encoding="utf-8"))
		framework = base["framework"]
		required = framework.pop("required_packages")
		optional = framework.pop("optional_packages")
		forbidden = framework.pop("forbidden_packages")
		framework["package_presence"] = {"required": required, "forbidden": forbidden}
		framework["package_usage"] = {"allowed": sorted(set(required) | set(optional)), "forbidden": forbidden.copy()}
		base["schema_version"] = CONTRACT_SCHEMA_VERSION
		base["architecture"]["source_domains"] = []
		base["architecture"]["documentation_roots"] = []
		for relative in (
			"features/core",
			"features/platform_adapter",
			"features/shared",
			"tests/verification",
			"tests/fixtures",
		):
			(self.project_root / relative).mkdir(parents=True, exist_ok=True)

		base_issues = validate_contract_data(base, self.project_root)
		self.assertEqual(
			[item for item in base_issues if item["severity"] == "error"],
			[],
			base_issues,
		)

		fixtures: list[tuple[str, dict[str, Any], str, str]] = []
		duplicate = copy.deepcopy(base)
		duplicate["architecture"]["path_roles"].append(
			copy.deepcopy(duplicate["architecture"]["path_roles"][0])
		)
		fixtures.append(("exact_duplicate", duplicate, "duplicate_item", "$.architecture.path_roles"))
		same_path = copy.deepcopy(base)
		same_path["architecture"]["path_roles"].append({
			"path": "res://features",
			"role": "test_fixture",
		})
		fixtures.append(("same_path", same_path, "path_role_overlap", "$.architecture.path_roles"))
		portable_alias = copy.deepcopy(base)
		portable_alias["architecture"]["path_roles"].append({
			"path": "res://FEATURES",
			"role": "scan_root",
		})
		fixtures.append(("portable_alias", portable_alias, "path_role_overlap", "$.architecture.path_roles"))
		unicode_alias = copy.deepcopy(base)
		unicode_alias["architecture"]["path_roles"][1]["path"] = "res://tests/Café"
		unicode_alias["architecture"]["path_roles"].append({
			"path": "res://tests/cafe\u0301",
			"role": "scan_root",
		})
		fixtures.append(("unicode_alias", unicode_alias, "path_role_overlap", "$.architecture.path_roles"))
		ancestor = copy.deepcopy(base)
		ancestor["architecture"]["path_roles"].append({
			"path": "res://tests",
			"role": "scan_root",
		})
		fixtures.append(("ancestor", ancestor, "path_role_overlap", "$.architecture.path_roles"))
		traversal = copy.deepcopy(base)
		traversal["architecture"]["path_roles"][0]["path"] = "res://features/../features"
		fixtures.append((
			"traversal",
			traversal,
			"non_canonical_path_role_path",
			"$.architecture.path_roles[0].path",
		))
		reserved = copy.deepcopy(base)
		reserved["architecture"]["path_roles"][0]["path"] = "res://Addons/GF"
		fixtures.append((
			"reserved",
			reserved,
			"framework_path_role",
			"$.architecture.path_roles[0].path",
		))
		wildcard = copy.deepcopy(base)
		wildcard["architecture"]["path_roles"][0]["path"] = "res://features/*.gd"
		fixtures.append((
			"wildcard",
			wildcard,
			"non_canonical_path_role_path",
			"$.architecture.path_roles[0].path",
		))

		for name, candidate, expected_code, expected_path in fixtures:
			with self.subTest(name=name):
				issues = validate_contract_data(candidate, self.project_root)
				self.assertIn(
					(expected_code, expected_path),
					{(item["code"], item["path"]) for item in issues},
					issues,
				)

	def test_issue_96_known_resource_apis_and_resource_fields_are_high_confidence(self) -> None:
		modules = [
			self._module("core", allowed=["shared"]),
			self._module("shared"),
		]
		self._set_modules(modules)
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/main.gd").write_text(
			"extends Node\n"
			'const PRELOADED = preload("res://features/shared/data.tres")\n'
			'var loaded = load("res://features/shared/data.tres")\n'
			'var direct = ResourceLoader.load("res://features/shared/data.tres")\n'
			'var request = ResourceLoader.load_threaded_request("res://features/shared/data.tres")\n'
			'var threaded = ResourceLoader.load_threaded_get("res://features/shared/data.tres")\n'
			'var custom = custom_loader.load("res://features/shared/data.tres")\n'
			'const LABEL := "res://features/shared/advisory.tres"\n'
			'const HELP := "res://docs/help.txt"\n',
			encoding="utf-8",
		)
		(self.project_root / "features/core/scene.tscn").write_text(
			"[gd_scene load_steps=2 format=3]\n"
			'[ext_resource type="Resource" path="res://features/shared/data.tres" id="1"]\n'
			'[node name="Core" type="Node"]\n'
			'metadata/advisory = "res://docs/scene-note.txt"\n',
			encoding="utf-8",
		)
		contract = self._issue_96_dependency_contract(modules, [])

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			contract,
			contract_valid=True,
		)
		edge = analysis["edges"][0]

		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual((edge["source_module"], edge["target_module"]), ("core", "shared"))
		self.assertEqual(edge["reference_count"], 6)
		self.assertEqual(edge["kinds"], ["resource_field", "resource_load"])
		self.assertEqual(
			[item["kind"] for item in edge["evidence"]].count("resource_load"),
			5,
		)
		self.assertEqual(
			[item["kind"] for item in edge["evidence"]].count("resource_field"),
			1,
		)
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(analysis["advisory_reference_count"], 4)
		self.assertEqual(
			[item["target_path"] for item in analysis["advisory_references"]],
			[
				"res://features/shared/data.tres",
				"res://features/shared/advisory.tres",
				"res://docs/help.txt",
				"res://docs/scene-note.txt",
			],
		)
		self.assertTrue(
			all(item["source_domain"] == "project" for item in analysis["advisory_references"])
		)

	def test_issue_96_shader_includes_are_high_confidence_only_for_exact_directives(self) -> None:
		self._set_modules([
			self._module("core", allowed=["shared"]),
			self._module("shared"),
		])
		shared_root = self.project_root / "features/shared"
		for name in ("common.gdshaderinc", "nested.gdshaderinc"):
			(shared_root / name).write_text("#define GF_SHARED 1\n", encoding="utf-8")
		(self.project_root / "features/core/effect.gdshader").write_text(
			"shader_type canvas_item;\n"
			'  #include  "res://features/shared/common.gdshaderinc"\n'
			'// #include "res://features/shared/commented.gdshaderinc"\n'
			'/* #include "res://features/shared/block-commented.gdshaderinc" */\n'
			'#define GF_PATH "res://features/shared/macro-value.gdshaderinc"\n'
			'#include_suffix "res://features/shared/not-an-include.gdshaderinc"\n'
			"#include 'res://features/shared/single-quoted.gdshaderinc'\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/bridge.gdshaderinc").write_text(
			'#include "res://features/shared/nested.gdshaderinc"\n',
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]
		edge = analysis["edges"][0]

		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual((edge["source_module"], edge["target_module"]), ("core", "shared"))
		self.assertEqual(edge["reference_count"], 2)
		self.assertEqual(edge["kinds"], ["shader_include"])
		self.assertEqual(
			[
				(item["source_path"], item["target_path"], item["kind"])
				for item in edge["evidence"]
			],
			[
				(
					"res://features/core/bridge.gdshaderinc",
					"res://features/shared/nested.gdshaderinc",
					"shader_include",
				),
				(
					"res://features/core/effect.gdshader",
					"res://features/shared/common.gdshaderinc",
					"shader_include",
				),
			],
		)
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(
			[item["target_path"] for item in analysis["advisory_references"]],
			[
				"res://features/shared/macro-value.gdshaderinc",
				"res://features/shared/not-an-include.gdshaderinc",
				"res://features/shared/single-quoted.gdshaderinc",
			],
		)
		self.assertTrue(report["drift"]["ok"], report["drift"])
		self.assertEqual(
			validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_issue_96_shader_include_edges_enforce_module_dependency_policy(self) -> None:
		self._set_modules([self._module("core"), self._module("shared")])
		(self.project_root / "features/shared/policy.gdshaderinc").write_text(
			"#define GF_POLICY 1\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/policy.gdshader").write_text(
			"shader_type canvas_item;\n"
			'#include "res://features/shared/policy.gdshaderinc"\n',
			encoding="utf-8",
		)
		cases = (
			("allowed", self._module("core", allowed=["shared"]), ""),
			("undeclared", self._module("core"), "undeclared_module_dependency"),
			(
				"forbidden",
				self._module("core", forbidden=["shared"]),
				"forbidden_module_dependency",
			),
		)

		for name, core_module, expected_code in cases:
			with self.subTest(name=name):
				self._set_modules([core_module, self._module("shared")])
				report = snapshot.build_snapshot(self.project_root)
				analysis = report["project"]["module_dependency_analysis"]
				drift_codes = {item["code"] for item in report["drift"]["issues"]}

				self.assertEqual(analysis["edges"][0]["kinds"], ["shader_include"])
				self.assertEqual(analysis["edges"][0]["reference_count"], 1)
				if expected_code:
					self.assertIn(expected_code, drift_codes)
				else:
					self.assertNotIn("undeclared_module_dependency", drift_codes)
					self.assertNotIn("forbidden_module_dependency", drift_codes)
				if name == "forbidden":
					self.assertNotIn("undeclared_module_dependency", drift_codes)

	def test_issue_96_advisory_strings_do_not_enter_dependency_closure_or_fail_clean(self) -> None:
		self._set_modules([self._module("core"), self._module("shared")])
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "features/core/labels.gd").write_text(
			"extends Node\n"
			'const SHARED_LABEL := "res://features/shared/data.tres"\n'
			'const HELP_LABEL := "res://docs/help.txt"\n',
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]
		drift_codes = {item["code"] for item in report["drift"]["issues"]}

		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertEqual(analysis["edges"], [])
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(analysis["advisory_reference_count"], 2)
		self.assertNotIn("undeclared_module_dependency", drift_codes)
		self.assertNotIn("unowned_project_resource_reference", drift_codes)
		self.assertTrue(report["drift"]["ok"], report["drift"])
		self.assertEqual(
			validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_issue_96_reserved_framework_references_stay_out_of_all_project_observations(self) -> None:
		modules = [self._module("core")]
		self._set_modules(modules)
		(self.project_root / "features/core/framework_paths.gd").write_text(
			"extends Node\n"
			'const ROOT = preload("res://addons/gf")\n'
			'var plugin = load("res://ADDONS/GF/plugin.cfg")\n'
			'var catalog = ResourceLoader.load("res://AdDoNs/Gf/knowledge/api_index.json")\n'
			'const ORDINARY := "res://addons/gf/plugin.cfg"\n',
			encoding="utf-8",
		)

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(modules, []),
			contract_valid=True,
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["edges"], [])
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertIn("advisory_reference_count", analysis)
		self.assertIn("path_role_reference_count", analysis)
		self.assertEqual(analysis["advisory_reference_count"], 0)
		self.assertEqual(analysis["path_role_reference_count"], 0)

	def test_issue_96_scan_root_requires_an_existing_directory_with_closed_ownership(self) -> None:
		modules = [
			self._module("core"),
			self._module("shared"),
			self._module("verification", allowed=["core", "shared"], root="res://tests/verification"),
		]
		self._set_modules(modules)
		(self.project_root / "features/core/main.gd").write_text("extends Node\n", encoding="utf-8")
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "tests/verification/test_scan.gd").write_text(
			'extends Node\nconst ROOT := "res://features"\n',
			encoding="utf-8",
		)
		contract = self._issue_96_dependency_contract(
			modules,
			[{"path": "res://features", "role": "scan_root"}],
		)

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			contract,
			contract_valid=True,
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertIn("path_roles", analysis)
		self.assertIn("path_role_references", analysis)
		self.assertEqual(
			analysis["path_roles"],
			[{
				"path": "res://features",
				"role": "scan_root",
				"status": "complete",
				"exists": True,
				"covered_modules": ["core", "shared"],
			}],
		)
		self.assertEqual(
			analysis["path_role_references"],
			[{
				"source_path": "res://tests/verification/test_scan.gd",
				"target_path": "res://features",
				"source_domain": "test",
				"role": "scan_root",
				"line": 2,
			}],
		)
		self.assertEqual(analysis["advisory_reference_count"], 0)
		self.assertEqual(analysis["edges"], [])
		self.assertEqual(analysis["path_role_dependency_violation_count"], 0)
		self.assertEqual(analysis["path_role_dependency_violations"], [])

		missing = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(
				modules,
				[{"path": "res://missing-scan-root", "role": "scan_root"}],
			),
			contract_valid=True,
		)
		self.assertEqual(missing["status"], "partial")
		self.assertFalse(missing["complete"])
		self.assertFalse(missing["path_roles"][0]["exists"])
		self.assertEqual(missing["path_roles"][0]["status"], "partial")

		(self.project_root / "scan-root.txt").write_text("not a directory\n", encoding="utf-8")
		wrong_kind = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(
				modules,
				[{"path": "res://scan-root.txt", "role": "scan_root"}],
			),
			contract_valid=True,
		)
		self.assertEqual(wrong_kind["status"], "partial")
		self.assertFalse(wrong_kind["complete"])

		orphan_root = self.project_root / "features/orphan"
		orphan_root.mkdir()
		(orphan_root / "unowned.json").write_text("{}\n", encoding="utf-8")
		orphan = dependencies.analyze_module_dependencies(
			self.project_root,
			contract,
			contract_valid=True,
		)
		self.assertEqual(orphan["status"], "partial")
		self.assertFalse(orphan["complete"])
		self.assertEqual(orphan["partial_path_role_count"], 1)
		self.assertEqual(orphan["path_roles"][0]["status"], "partial")

	def test_issue_96_scan_root_requires_allowed_covered_modules_with_bounded_evidence(self) -> None:
		modules = [
			self._module("core"),
			self._module("shared"),
			self._module("verification", root="res://tests/verification"),
		]
		self._set_modules(modules)
		adapter = self._adapter("platform_adapter")
		adapter["project_root"] = "res://features/platform_adapter"
		self._set_adapter_boundaries([adapter])
		(self.project_root / "features/core/main.gd").write_text("extends Node\n", encoding="utf-8")
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		adapter_root = self.project_root / "features/platform_adapter"
		adapter_root.mkdir(parents=True)
		(adapter_root / "client.gd").write_text("extends RefCounted\n", encoding="utf-8")
		(self.project_root / "tests/verification/test_scan.gd").write_text(
			'extends Node\nconst ROOT := "res://features"\n',
			encoding="utf-8",
		)
		path_roles = [{"path": "res://features", "role": "scan_root"}]
		contract = self._issue_96_dependency_contract(modules, path_roles)
		contract["framework"]["adapter_boundaries"] = [adapter]
		allowed_modules = [
			self._module("core"),
			self._module("shared"),
			self._module(
				"verification",
				allowed=["core", "platform_adapter", "shared"],
				root="res://tests/verification",
			),
		]
		allowed_contract = self._issue_96_dependency_contract(allowed_modules, path_roles)
		allowed_contract["framework"]["adapter_boundaries"] = [adapter]
		allowed_analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			allowed_contract,
			contract_valid=True,
		)

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			contract,
			contract_valid=True,
		)

		self.assertEqual(allowed_analysis["status"], "complete")
		self.assertEqual(
			allowed_analysis["path_roles"][0]["covered_modules"],
			["core", "platform_adapter", "shared"],
		)
		self.assertEqual(allowed_analysis["path_role_dependency_violation_count"], 0)
		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertEqual(analysis["edges"], [])
		self.assertEqual(analysis["path_role_reference_count"], 1)
		self.assertEqual(
			analysis["path_roles"][0]["covered_modules"],
			["core", "platform_adapter", "shared"],
		)
		self.assertEqual(analysis["path_role_dependency_violation_count"], 3)
		self.assertFalse(analysis["path_role_dependency_violations_truncated"])
		self.assertEqual(
			analysis["path_role_dependency_violations"],
			[
				{
					"source_path": "res://tests/verification/test_scan.gd",
					"source_module": "verification",
					"target_path": "res://features",
					"target_module": "core",
					"line": 2,
				},
				{
					"source_path": "res://tests/verification/test_scan.gd",
					"source_module": "verification",
					"target_path": "res://features",
					"target_module": "platform_adapter",
					"line": 2,
				},
				{
					"source_path": "res://tests/verification/test_scan.gd",
					"source_module": "verification",
					"target_path": "res://features",
					"target_module": "shared",
					"line": 2,
				},
			],
		)
		contract_path = self.project_root / ".gf/project_contract.json"
		project_contract = json.loads(contract_path.read_text(encoding="utf-8"))
		project_contract["architecture"]["path_roles"] = path_roles
		contract_path.write_text(
			json.dumps(project_contract, ensure_ascii=False),
			encoding="utf-8",
		)

		with mock.patch.object(
			dependencies,
			"MAX_PATH_ROLE_DEPENDENCY_VIOLATION_EVIDENCE",
			1,
		):
			bounded = dependencies.analyze_module_dependencies(
				self.project_root,
				contract,
				contract_valid=True,
			)
			bounded_report = snapshot.build_snapshot(self.project_root)
		self.assertEqual(bounded["path_role_dependency_violation_count"], 3)
		self.assertTrue(bounded["path_role_dependency_violations_truncated"])
		self.assertEqual(len(bounded["path_role_dependency_violations"]), 1)
		self.assertEqual(
			bounded["path_role_dependency_violations"][0]["target_module"],
			"core",
		)
		bounded_drift_issues = [
			item
			for item in bounded_report["drift"]["issues"]
			if item["code"] == "undeclared_scan_root_dependency"
		]
		self.assertFalse(bounded_report["drift"]["ok"])
		self.assertEqual(len(bounded_drift_issues), 2)
		self.assertEqual(
			validate_schema_file(bounded_report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

		report = snapshot.build_snapshot(self.project_root)
		drift_issues = [
			item
			for item in report["drift"]["issues"]
			if item["code"] == "undeclared_scan_root_dependency"
		]

		self.assertEqual(report["project"]["module_dependency_analysis"]["status"], "complete")
		self.assertFalse(report["drift"]["ok"])
		self.assertEqual(len(drift_issues), 3)
		self.assertTrue(all(item["severity"] == "error" for item in drift_issues))
		self.assertEqual(
			validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_issue_96_scan_root_descendant_link_is_partial(self) -> None:
		modules = [self._module("core"), self._module("shared")]
		self._set_modules(modules)
		(self.project_root / "features/core/main.gd").write_text("extends Node\n", encoding="utf-8")
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		real_root = self.project_root / "scan-link-target"
		real_root.mkdir()
		(real_root / "unowned.json").write_text("{}\n", encoding="utf-8")
		linked_root = self.project_root / "features/linked"
		create_directory_link_fixture(real_root, linked_root)
		try:
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(
					modules,
					[{"path": "res://features", "role": "scan_root"}],
				),
				contract_valid=True,
			)
		finally:
			if os.path.lexists(linked_root):
				if os.name == "nt":
					linked_root.rmdir()
				else:
					linked_root.unlink()

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["path_roles"][0]["status"], "partial")

	def test_issue_96_test_fixture_only_suppresses_advisory_test_domain_references(self) -> None:
		modules = [
			self._module("core"),
			self._module("verification", root="res://tests/verification"),
		]
		self._set_modules(modules)
		fixture_root = self.project_root / "tests/fixtures"
		fixture_root.mkdir(parents=True)
		(fixture_root / "sample.json").write_text("{}\n", encoding="utf-8")
		(self.project_root / "features/core/main.gd").write_text(
			'extends Node\nconst FIXTURE := "res://tests/fixtures/sample.json"\n',
			encoding="utf-8",
		)
		(self.project_root / "tests/verification/test_fixture.gd").write_text(
			"extends Node\n"
			'const FIXTURE := "res://tests/fixtures/sample.json"\n'
			'var loaded = load("res://tests/fixtures/sample.json")\n',
			encoding="utf-8",
		)
		contract = self._issue_96_dependency_contract(
			modules,
			[{"path": "res://tests/fixtures", "role": "test_fixture"}],
		)

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			contract,
			contract_valid=True,
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertIn("path_role_reference_count", analysis)
		self.assertIn("advisory_reference_count", analysis)
		self.assertEqual(analysis["path_role_reference_count"], 1)
		self.assertEqual(
			analysis["path_role_references"][0],
			{
				"source_path": "res://tests/verification/test_fixture.gd",
				"target_path": "res://tests/fixtures/sample.json",
				"source_domain": "test",
				"role": "test_fixture",
				"line": 2,
			},
		)
		self.assertEqual(analysis["advisory_reference_count"], 1)
		self.assertEqual(analysis["advisory_references"][0]["source_domain"], "project")
		self.assertEqual(analysis["unowned_reference_count"], 1)
		self.assertEqual(
			analysis["unowned_references"][0]["source_path"],
			"res://tests/verification/test_fixture.gd",
		)
		self.assertEqual(analysis["unowned_references"][0]["line"], 3)

		(fixture_root / "sample.json").unlink()
		fixture_root.rmdir()
		missing = dependencies.analyze_module_dependencies(
			self.project_root,
			contract,
			contract_valid=True,
		)
		self.assertEqual(missing["status"], "partial")
		self.assertFalse(missing["complete"])
		self.assertEqual(missing["path_roles"][0]["status"], "partial")

	def test_issue_96_optional_input_is_exact_and_may_be_missing(self) -> None:
		modules = [self._module("core")]
		self._set_modules(modules)
		(self.project_root / "features/core/settings.gd").write_text(
			"extends Node\n"
			'const OPTIONAL := "res://config/local.override.json"\n'
			'const SIBLING := "res://config/local.override.json.bak"\n'
			'const DESCENDANT := "res://config/local.override.json/child"\n'
			'var loaded = load("res://config/local.override.json")\n',
			encoding="utf-8",
		)
		contract = self._issue_96_dependency_contract(
			modules,
			[{"path": "res://config/local.override.json", "role": "optional_input"}],
		)

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			contract,
			contract_valid=True,
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertIn("path_roles", analysis)
		self.assertIn("path_role_references", analysis)
		self.assertIn("advisory_references", analysis)
		self.assertEqual(
			analysis["path_roles"],
			[{
				"path": "res://config/local.override.json",
				"role": "optional_input",
				"status": "complete",
				"exists": False,
				"covered_modules": [],
			}],
		)
		self.assertEqual(analysis["path_role_reference_count"], 1)
		self.assertEqual(analysis["path_role_references"][0]["line"], 2)
		self.assertEqual(
			[item["target_path"] for item in analysis["advisory_references"]],
			[
				"res://config/local.override.json.bak",
				"res://config/local.override.json/child",
			],
		)
		self.assertEqual(analysis["unowned_reference_count"], 1)
		self.assertEqual(analysis["unowned_references"][0]["line"], 5)

		optional_path = self.project_root / "config/local.override.json"
		optional_path.mkdir(parents=True)
		wrong_kind = dependencies.analyze_module_dependencies(
			self.project_root,
			contract,
			contract_valid=True,
		)
		self.assertEqual(wrong_kind["status"], "partial")
		self.assertFalse(wrong_kind["complete"])
		self.assertEqual(wrong_kind["path_roles"][0]["status"], "partial")

	def test_issue_96_reserved_path_role_is_partial_even_when_prevalidated(self) -> None:
		modules = [self._module("core")]
		self._set_modules(modules)
		(self.project_root / "features/core/main.gd").write_text("extends Node\n", encoding="utf-8")
		reserved = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(
				modules,
				[{"path": "res://Addons/GF", "role": "scan_root"}],
			),
			contract_valid=True,
		)

		self.assertEqual(reserved["status"], "partial")
		self.assertFalse(reserved["complete"])
		self.assertEqual(reserved["path_roles"][0]["status"], "partial")

	def test_issue_96_linked_path_role_is_partial_even_when_prevalidated(self) -> None:
		modules = [self._module("core")]
		self._set_modules(modules)
		(self.project_root / "features/core/main.gd").write_text("extends Node\n", encoding="utf-8")

		real_root = self.project_root / "fixture-real"
		real_root.mkdir()
		(real_root / "sample.json").write_text("{}\n", encoding="utf-8")
		linked_parent = self.project_root / "tests"
		linked_parent.mkdir()
		linked_root = linked_parent / "fixtures"
		create_directory_link_fixture(real_root, linked_root)
		try:
			linked = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(
					modules,
					[{"path": "res://tests/fixtures", "role": "test_fixture"}],
				),
				contract_valid=True,
			)
		finally:
			if os.path.lexists(linked_root):
				if os.name == "nt":
					linked_root.rmdir()
				else:
					linked_root.unlink()

		self.assertEqual(linked["status"], "partial")
		self.assertFalse(linked["complete"])
		self.assertEqual(linked["path_roles"][0]["status"], "partial")

	def test_issue_96_strict_utf8_failure_is_partial(self) -> None:
		modules = [self._module("core")]
		self._set_modules(modules)
		(self.project_root / "features/core/invalid.gd").write_bytes(b"extends Node\n# \xff\n")

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(modules, []),
			contract_valid=True,
		)

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["unreadable_file_count"], 1)

	def test_issue_96_input_identity_race_is_partial(self) -> None:
		modules = [self._module("core")]
		self._set_modules(modules)
		race_path = self.project_root / "features/core/race.gd"
		race_path.write_text("extends Node\n# issue-96-race-marker\n", encoding="utf-8")
		real_lex = dependencies.lex_gdscript
		mutated = False

		def mutate_during_analysis(source: str) -> list[dependencies.SourceToken]:
			nonlocal mutated
			if not mutated and "issue-96-race-marker" in source:
				mutated = True
				race_path.write_text(
					'extends Node\nconst LATE = load("res://unowned/late.tres")\n',
					encoding="utf-8",
				)
			return real_lex(source)

		with mock.patch.object(dependencies, "lex_gdscript", side_effect=mutate_during_analysis):
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(modules, []),
				contract_valid=True,
			)

		self.assertTrue(mutated)
		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])

	def test_issue_96_partial_path_role_analysis_never_reports_clean_snapshot(self) -> None:
		contract = json.loads(ISSUE_96_CONTRACT_FIXTURE_PATH.read_text(encoding="utf-8"))
		framework = contract["framework"]
		required = framework.pop("required_packages")
		optional = framework.pop("optional_packages")
		forbidden = framework.pop("forbidden_packages")
		framework["package_presence"] = {"required": required, "forbidden": forbidden}
		framework["package_usage"] = {"allowed": sorted(set(required) | set(optional)), "forbidden": forbidden.copy()}
		contract["schema_version"] = CONTRACT_SCHEMA_VERSION
		contract["architecture"]["source_domains"] = [
			{"root": "res://tests", "domain": "test"},
		]
		contract["architecture"]["documentation_roots"] = []
		for relative in (
			"features/core",
			"features/shared",
			"features/orphan",
			"tests/verification",
			"tests/fixtures",
		):
			(self.project_root / relative).mkdir(parents=True, exist_ok=True)
		(self.project_root / "features/core/main.gd").write_text(
			'extends Node\nconst ROOT := "res://features"\n',
			encoding="utf-8",
		)
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "features/orphan/unowned.json").write_text("{}\n", encoding="utf-8")
		(self.project_root / "tests/verification/test_scan.gd").write_text(
			'extends Node\nconst FIXTURE := "res://tests/fixtures/sample.json"\n',
			encoding="utf-8",
		)
		(self.project_root / "tests/fixtures/sample.json").write_text("{}\n", encoding="utf-8")
		contract_path = self.project_root / ".gf/project_contract.json"
		contract_path.write_text(
			json.dumps(contract, ensure_ascii=False, indent=2) + "\n",
			encoding="utf-8",
		)

		report = snapshot.build_snapshot(self.project_root)
		analysis = report["project"]["module_dependency_analysis"]

		self.assertTrue(report["contract"]["valid"], report["contract"])
		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["partial_path_role_count"], 1)
		self.assertFalse(report["drift"]["ok"])
		self.assertIn(
			"module_dependency_analysis_incomplete",
			{item["code"] for item in report["drift"]["issues"]},
		)
		self.assertEqual(
			validate_schema_file(report, SCHEMA_ROOT / "project_snapshot.schema.json"),
			[],
		)

	def test_catalog_queries_fail_closed_when_kit_version_differs_from_project(self) -> None:
		(self.project_root / "addons/gf/plugin.cfg").write_text(
			'[plugin]\nname="GF"\nversion="999.0.0"\n',
			encoding="utf-8",
		)

		result = catalog.api_search("GFArchitecture", 10, self.project_root)

		self.assertFalse(result["ok"])
		self.assertIn("does not match", result["issues"][0])

	def test_generated_api_index_exposes_gf_as_an_autoload_owner(self) -> None:
		api_index = build_gf_ai_developer_kit.render_api_index()

		self.assertEqual(api_index["schema_version"], 3)
		self.assertEqual(api_index["catalog_version"], "3.0.0")
		self.assertEqual(api_index["autoload_count"], 1)
		self.assertNotIn("Gf", api_index["classes"])
		self.assertIn("Gf", api_index["autoloads"])
		gf_owner = api_index["autoloads"]["Gf"]
		self.assertEqual(gf_owner["owner_kind"], "autoload")
		self.assertEqual(gf_owner["package_id"], "gf.kernel")
		self.assertEqual(gf_owner["path"], "addons/gf/kernel/core/gf.gd")
		gf_api_owner = next(
			owner
			for owner in build_gf_ai_developer_kit.collect_api_owners(
				ROOT / "addons/gf",
				ROOT,
			)
			if owner.name == "Gf"
		)
		self.assertEqual(
			{(member["kind"], member["name"]) for member in gf_owner["members"]},
			{
				(build_gf_ai_developer_kit._member_kind(member), member.name)
				for member in [
					*gf_api_owner.script.signals,
					*gf_api_owner.script.enums,
					*gf_api_owner.script.constants,
					*gf_api_owner.script.properties,
					*gf_api_owner.script.methods,
				]
			},
		)
		self.assertEqual(catalog._api_index_issues(api_index), [])

		wrong_kind = copy.deepcopy(api_index)
		wrong_kind["autoloads"]["Gf"]["owner_kind"] = "class"
		wrong_payload = {key: value for key, value in wrong_kind.items() if key != "source_digest"}
		wrong_kind["source_digest"] = paths.sha256_bytes(paths.canonical_json_bytes(wrong_payload))
		self.assertTrue(any(
			"autoload record owner_kind is invalid: Gf" in issue
			for issue in catalog._api_index_issues(wrong_kind)
		))

	def test_api_search_finds_autoload_without_widening_api_class(self) -> None:
		api_index = build_gf_ai_developer_kit.render_api_index()
		knowledge_root = self.project_root / "knowledge"
		knowledge_root.mkdir()
		(knowledge_root / "api_index.json").write_text(
			json.dumps(api_index),
			encoding="utf-8",
		)

		with mock.patch.object(catalog, "KNOWLEDGE_ROOT", knowledge_root):
			search = catalog.api_search("Gf", 10, self.project_root)
			class_lookup = catalog.api_class("Gf", True, self.project_root)

		self.assertTrue(search["ok"], search)
		gf_result = next(item for item in search["results"] if item["owner_name"] == "Gf")
		self.assertEqual(gf_result["owner_kind"], "autoload")
		self.assertEqual(gf_result["class_name"], "")
		self.assertFalse(class_lookup["ok"], class_lookup)
		cli_help = " ".join(cli._make_parser().format_help().split())
		self.assertIn("API owners (classes and controlled AutoLoads)", cli_help)
		api_search_tool = next(item for item in mcp.list_tools() if item["name"] == "gf_api_search")
		self.assertIn("API owners (classes and controlled AutoLoads)", api_search_tool["description"])

	def test_catalog_runtime_rejects_structural_and_digest_corruption(self) -> None:
		knowledge_root = self.project_root / "knowledge"
		knowledge_root.mkdir()
		api_index = json.loads((ADDON_ROOT / "knowledge/api_index.json").read_text(encoding="utf-8"))
		api_index["source_digest"] = "0" * 64
		(knowledge_root / "api_index.json").write_text(json.dumps(api_index), encoding="utf-8")
		capabilities = json.loads((ADDON_ROOT / "knowledge/capabilities.json").read_text(encoding="utf-8"))
		capabilities["unexpected"] = True
		(knowledge_root / "capabilities.json").write_text(json.dumps(capabilities), encoding="utf-8")

		with mock.patch.object(catalog, "KNOWLEDGE_ROOT", knowledge_root):
			with self.assertRaisesRegex(ValueError, "source_digest"):
				catalog.load_api_index()
			with self.assertRaisesRegex(ValueError, "Field is not part of the schema"):
				catalog.load_capabilities()

		valid_api_index = json.loads((ADDON_ROOT / "knowledge/api_index.json").read_text(encoding="utf-8"))
		valid_capabilities = json.loads((ADDON_ROOT / "knowledge/capabilities.json").read_text(encoding="utf-8"))
		mismatched_recipes = json.loads((ADDON_ROOT / "knowledge/recipes.json").read_text(encoding="utf-8"))
		mismatched_recipes["catalog_version"] = "9.9.9"
		(knowledge_root / "api_index.json").write_text(json.dumps(valid_api_index), encoding="utf-8")
		(knowledge_root / "capabilities.json").write_text(json.dumps(valid_capabilities), encoding="utf-8")
		(knowledge_root / "recipes.json").write_text(json.dumps(mismatched_recipes), encoding="utf-8")

		with mock.patch.object(catalog, "KNOWLEDGE_ROOT", knowledge_root):
			with self.assertRaisesRegex(ValueError, "catalog_version must match"):
				catalog.load_recipes()

	def test_catalog_cross_references_classes_packages_recipes_and_owners(self) -> None:
		api_index = json.loads((ADDON_ROOT / "knowledge/api_index.json").read_text(encoding="utf-8"))
		capabilities = json.loads((ADDON_ROOT / "knowledge/capabilities.json").read_text(encoding="utf-8"))
		recipes = json.loads((ADDON_ROOT / "knowledge/recipes.json").read_text(encoding="utf-8"))

		self.assertEqual(catalog.catalog_reference_issues(api_index, capabilities, recipes), [])

		unknown_class = copy.deepcopy(capabilities)
		unknown_class["capabilities"][0]["primary_classes"].append("GFMissingCatalogClass")
		self.assertTrue(any(
			"unknown class: GFMissingCatalogClass" in issue
			for issue in catalog.catalog_reference_issues(api_index, unknown_class, recipes)
		))
		autoload_as_class = copy.deepcopy(capabilities)
		autoload_as_class["capabilities"][0]["primary_classes"].append("Gf")
		self.assertTrue(any(
			"unknown class: Gf" in issue
			for issue in catalog.catalog_reference_issues(api_index, autoload_as_class, recipes)
		))

		unknown_package = copy.deepcopy(capabilities)
		unknown_package["capabilities"][0]["packages"].append("gf.unknown")
		self.assertTrue(any(
			"unknown package: gf.unknown" in issue
			for issue in catalog.catalog_reference_issues(api_index, unknown_package, recipes)
		))

		unknown_recipe = copy.deepcopy(capabilities)
		unknown_recipe["capabilities"][0]["recipes"].append("unknown-recipe")
		self.assertTrue(any(
			"unknown recipe: unknown-recipe" in issue
			for issue in catalog.catalog_reference_issues(api_index, unknown_recipe, recipes)
		))

		invalid_capability_owner = copy.deepcopy(capabilities)
		ui_navigation = next(
			item for item in invalid_capability_owner["capabilities"]
			if item["id"] == "ui-navigation"
		)
		ui_navigation["packages"] = ["gf.kernel"]
		self.assertTrue(any(
			"primary class GFUIUtility is owned by gf.standard.ui" in issue
			for issue in catalog.catalog_reference_issues(api_index, invalid_capability_owner, recipes)
		))

		invalid_recipe_owner = copy.deepcopy(recipes)
		owned_resource_load = next(
			item for item in invalid_recipe_owner["recipes"]
			if item["id"] == "owned-resource-load"
		)
		owned_resource_load["package_requirements"] = {"all_of": ["gf.kernel"], "any_of": []}
		self.assertTrue(any(
			"primary class GFAssetUtility is owned by gf.standard.assets" in issue
			for issue in catalog.catalog_reference_issues(api_index, capabilities, invalid_recipe_owner)
		))

		mismatched_version = copy.deepcopy(recipes)
		mismatched_version["catalog_version"] = "9.9.9"
		self.assertTrue(any(
			"catalog_version must match" in issue
			for issue in catalog.catalog_reference_issues(api_index, capabilities, mismatched_version)
		))

		fixture = json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))
		missing_members = copy.deepcopy(api_index)
		required_members_by_class: dict[str, set[str]] = {}
		for case in fixture["catalog_api_requirements"]:
			required_members_by_class.setdefault(case["class_name"], set()).update(case["members"])
		for class_name, required_members in required_members_by_class.items():
			self.assertIn(class_name, missing_members["classes"])
			class_members = missing_members["classes"][class_name]["members"]
			missing_members["classes"][class_name]["members"] = [
				member
				for member in class_members
				if member.get("name") not in required_members
			]
		missing_member_issues = catalog.catalog_reference_issues(
			missing_members,
			capabilities,
			recipes,
		)
		for case in fixture["catalog_api_requirements"]:
			label = "Capability" if case["catalog"] == "capability" else "Recipe"
			for member_name in case["members"]:
				self.assertIn(
					f"{label} {case['record_id']} requires an unknown API member: "
					f"{case['class_name']}.{member_name}.",
					missing_member_issues,
				)

	def test_catalog_exposes_bounded_module_and_package_context(self) -> None:
		module = catalog.api_module("kernel", 3, self.project_root)
		package = catalog.package_by_id("gf.kernel", 3, self.project_root)
		invalid_limit = catalog.api_search("GFArchitecture", True, self.project_root)
		oversized_query = catalog.capability_search("x" * 501, 10, self.project_root)

		self.assertTrue(module["ok"], module)
		self.assertEqual(module["module"], "kernel")
		self.assertGreater(module["class_count"], len(module["classes"]))
		self.assertTrue(module["truncated"])
		self.assertIn("GFArchitecture", [item["class_name"] for item in module["classes"]])
		self.assertTrue(package["ok"], package)
		self.assertTrue(package["installed"])
		self.assertEqual(package["package_state"]["source"], "lockfile")
		self.assertGreater(package["class_count"], len(package["classes"]))
		self.assertTrue(package["truncated"])
		self.assertFalse(invalid_limit["ok"])
		self.assertIn("integer", invalid_limit["issues"][0])
		self.assertFalse(oversized_query["ok"])
		self.assertIn("500", oversized_query["issues"][0])

	def test_agent_install_is_reversible_and_refuses_drifted_owned_files(self) -> None:
		project_kit_root = self.project_root / "addons/gf/tools/ai_developer"
		project_kit_root.mkdir(parents=True)
		(project_kit_root / "gf_ai_project.py").write_text("# project kit marker\n", encoding="utf-8")
		agents_path = self.project_root / "AGENTS.md"
		agents_path.write_text("# Project-owned instructions\n", encoding="utf-8")
		cursor_rules_root = self.project_root / ".cursor/rules"
		cursor_rules_root.mkdir(parents=True)
		installed = adapters.install_agents(self.project_root, ["agents", "codex", "cursor"])

		self.assertTrue(installed["ok"], installed)
		self.assertEqual(adapters.agent_status(self.project_root)["installed"], ["agents", "codex", "cursor"])
		cursor_path = self.project_root / ".cursor/rules/gf-framework.mdc"
		cursor_path.write_text(cursor_path.read_text(encoding="utf-8") + "project edit\n", encoding="utf-8")
		blocked = adapters.uninstall_agents(self.project_root, ["cursor"])
		self.assertFalse(blocked["ok"])
		self.assertTrue(cursor_path.is_file())
		blocked_update = adapters.install_agents(self.project_root, ["cursor"])
		self.assertFalse(blocked_update["ok"])
		approved_update = adapters.install_agents(self.project_root, ["cursor"], replace_drifted=True)
		self.assertTrue(approved_update["ok"], approved_update)
		removed_cursor = adapters.uninstall_agents(self.project_root, ["cursor"])
		self.assertTrue(removed_cursor["ok"], removed_cursor)
		self.assertFalse(cursor_path.exists())
		self.assertTrue(cursor_rules_root.is_dir())

		removed = adapters.uninstall_agents(self.project_root, ["agents", "codex"])
		self.assertTrue(removed["ok"], removed)
		self.assertEqual(agents_path.read_text(encoding="utf-8"), "# Project-owned instructions\n")

	def test_snapshot_refuses_to_overwrite_project_owned_files(self) -> None:
		for relative in (".gf/project_contract.json", "project.godot", ".gf/packages.lock.json"):
			with self.subTest(relative=relative):
				path = self.project_root / relative
				before = path.read_bytes()
				with self.assertRaises(ValueError):
					snapshot.write_snapshot(self.project_root, output_relative_path=relative)
				self.assertEqual(path.read_bytes(), before)
		custom = ".gf/custom_snapshot.json"
		snapshot.write_snapshot(self.project_root, output_relative_path=custom)
		snapshot.write_snapshot(self.project_root, output_relative_path=custom)
		before = (self.project_root / custom).read_bytes()
		with self.assertRaises(ValueError):
			snapshot.write_snapshot(self.project_root, contract_relative_path=custom, output_relative_path=custom)
		self.assertEqual((self.project_root / custom).read_bytes(), before)

	def test_agent_operations_reject_edits_between_status_and_planning(self) -> None:
		for action in (adapters.install_agents, adapters.uninstall_agents):
			with self.subTest(action=action.__name__):
				self.assertTrue(adapters.install_agents(self.project_root, ["cursor"], replace_drifted=True)["ok"])
				cursor_path = self.project_root / ".cursor/rules/gf-framework.mdc"
				original_status = adapters.agent_status
				user_edit = b"project-owned concurrent edit\n"

				def edit_after_status(*args: Any, **kwargs: Any) -> dict[str, Any]:
					result = original_status(*args, **kwargs)
					cursor_path.write_bytes(user_edit)
					return result

				with mock.patch.object(adapters, "agent_status", side_effect=edit_after_status):
					result = action(self.project_root, ["cursor"])
				self.assertFalse(result["ok"], result)
				self.assertEqual(cursor_path.read_bytes(), user_edit)

	def test_feedback_rechecks_contract_after_duplicate_lookup(self) -> None:
		for change in ("revoke", "summary"):
			with self.subTest(change=change):
				self._enable_network_feedback()
				draft = feedback.draft_feedback(self.project_root, self._framework_bug_candidate())["draft"]
				commands: list[list[str]] = []

				def runner(command: list[str], **_kwargs: Any) -> subprocess.CompletedProcess[str]:
					commands.append(command)
					contract_path = self.project_root / ".gf/project_contract.json"
					contract_data = json.loads(contract_path.read_text(encoding="utf-8"))
					if change == "revoke":
						contract_data["feedback"]["allow_network_submission"] = False
					else:
						contract_data["project"]["summary"] = "Edited during duplicate lookup"
					contract_path.write_text(json.dumps(contract_data), encoding="utf-8")
					return subprocess.CompletedProcess(command, 0, stdout="[]", stderr="")

				with mock.patch.object(feedback.shutil, "which", return_value="gh"):
					result = feedback.submit_issue(self.project_root, draft, draft["submission_sha256"], runner=runner, human_approved=True)
				self.assertFalse(result["ok"], result)
				self.assertEqual([command[1:3] for command in commands], [["issue", "list"]])

	def test_agent_install_rolls_back_exact_bytes_and_reports_restore_failures(self) -> None:
		agents_path = self.project_root / "AGENTS.md"
		original = b"# Project-owned instructions\r\n"
		agents_path.write_bytes(original)
		real_write = adapters.atomic_write_text

		def fail_cursor_write(path: Path, content: str) -> None:
			if path.name == "gf-framework.mdc":
				raise OSError("simulated cursor write failure")
			real_write(path, content)

		with mock.patch.object(adapters, "atomic_write_text", side_effect=fail_cursor_write):
			result = adapters.install_agents(self.project_root, ["agents", "cursor"])

		self.assertFalse(result["ok"])
		self.assertEqual(agents_path.read_bytes(), original)
		self.assertFalse((self.project_root / ".cursor/rules/gf-framework.mdc").exists())

		agents_path.write_text("modified\n", encoding="utf-8")
		with mock.patch.object(adapters, "atomic_write_bytes", side_effect=OSError("rollback denied")):
			rollback_issues = adapters._restore_files({agents_path: original})
		self.assertEqual(len(rollback_issues), 1)
		self.assertIn("rollback failed", rollback_issues[0])

	def test_standalone_adapter_does_not_install_a_broken_project_codex_skill(self) -> None:
		default_install = adapters.install_agents(self.project_root, [])
		explicit_codex = adapters.install_agents(self.project_root, ["codex"])

		self.assertTrue(default_install["ok"], default_install)
		self.assertEqual(default_install["targets"], ["agents"])
		self.assertFalse((self.project_root / ".codex/skills/gf-project-development/SKILL.md").exists())
		self.assertFalse(explicit_codex["ok"])
		self.assertIn("standalone plugin", explicit_codex["issues"][0])

	def test_agent_adapter_rejects_duplicate_managed_blocks(self) -> None:
		from gf_ai.constants import MANAGED_BLOCK_END, MANAGED_BLOCK_START

		path = self.project_root / "AGENTS.md"
		path.write_text(
			f"{MANAGED_BLOCK_START}\nfirst\n{MANAGED_BLOCK_END}\n"
			f"{MANAGED_BLOCK_START}\nsecond\n{MANAGED_BLOCK_END}\n",
			encoding="utf-8",
		)
		status = adapters.agent_status(self.project_root)

		self.assertIn("agents", status["drifted"])
		self.assertFalse(adapters.install_agents(self.project_root, ["agents"])["ok"])

	def test_agent_managed_block_preserves_all_project_owned_bytes(self) -> None:
		agents_path = self.project_root / "AGENTS.md"
		original = b"\n# Project heading  \r\n    indented code\r\n\n"
		agents_path.write_bytes(original)

		installed = adapters.install_agents(self.project_root, ["agents"])
		self.assertTrue(installed["ok"], installed)
		installed_payload = agents_path.read_bytes()
		self.assertTrue(installed_payload.startswith(original + b"\n\n"))
		removed = adapters.uninstall_agents(self.project_root, ["agents"])

		self.assertTrue(removed["ok"], removed)
		self.assertEqual(agents_path.read_bytes(), original)

	def test_agent_managed_block_splice_keeps_prefix_and_suffix_exact(self) -> None:
		from gf_ai.constants import MANAGED_BLOCK_END, MANAGED_BLOCK_START

		prefix = "\n# Project heading  \r\n"
		suffix = "\n    indented code\r\n\n"
		existing = f"{prefix}{MANAGED_BLOCK_START}\nold\n{MANAGED_BLOCK_END}{suffix}"

		replaced = adapters._replace_managed_block(existing, adapters._managed_block())

		self.assertTrue(replaced.startswith(prefix))
		self.assertTrue(replaced.endswith(suffix))
		self.assertEqual(adapters._remove_managed_block(replaced), prefix + suffix)

	def test_agent_install_rejects_a_target_changed_after_planning(self) -> None:
		agents_path = self.project_root / "AGENTS.md"
		agents_path.write_bytes(b"reviewed source\n")
		concurrent_payload = b"concurrent user edit\n"
		real_commit = adapters._commit_agent_operations

		def mutate_before_commit(
			project_root: Path,
			operations: list[dict[str, Any]],
			read_budget: Any,
			**kwargs: Any,
		) -> dict[str, Any]:
			agents_path.write_bytes(concurrent_payload)
			return real_commit(project_root, operations, read_budget, **kwargs)

		with mock.patch.object(adapters, "_commit_agent_operations", side_effect=mutate_before_commit):
			result = adapters.install_agents(self.project_root, ["agents"])

		self.assertFalse(result["ok"], result)
		self.assertIn("changed after planning", "\n".join(result["issues"]))
		self.assertEqual(agents_path.read_bytes(), concurrent_payload)

	def test_agent_targets_are_bounded_per_file_and_per_invocation(self) -> None:
		agents_path = self.project_root / "AGENTS.md"
		agents_path.write_bytes(b"123456789")
		with mock.patch.object(adapters, "_AGENT_TARGET_MAX_BYTES", 8):
			status = adapters.agent_status(self.project_root)
			install = adapters.install_agents(self.project_root, ["agents"], replace_drifted=True)
		self.assertIn("agents", status["drifted"])
		self.assertTrue(status["issues"])
		self.assertFalse(install["ok"], install)
		self.assertEqual(agents_path.read_bytes(), b"123456789")

		agents_path.write_bytes(b"123456")
		(self.project_root / "CLAUDE.md").write_bytes(b"abcdef")
		with (
			mock.patch.object(adapters, "_AGENT_TARGET_MAX_BYTES", 10),
			mock.patch.object(adapters, "_AGENT_INVOCATION_MAX_BYTES", 10),
		):
			aggregate_status = adapters.agent_status(self.project_root)
		self.assertIn("claude", aggregate_status["drifted"])
		self.assertTrue(aggregate_status["issues"])

	def test_agent_adapter_rejects_a_project_internal_directory_alias(self) -> None:
		real_cursor_root = self.project_root / "shared-cursor"
		(real_cursor_root / "rules").mkdir(parents=True)
		target = real_cursor_root / "rules/gf-framework.mdc"
		original = b"project-owned target\n"
		target.write_bytes(original)
		create_directory_link_fixture(real_cursor_root, self.project_root / ".cursor")

		with self.assertRaisesRegex(ValueError, "filesystem link"):
			resolve_project_path(self.project_root, ".cursor/rules/gf-framework.mdc")
		install = adapters.install_agents(
			self.project_root,
			["cursor"],
			replace_drifted=True,
		)
		uninstall = adapters.uninstall_agents(self.project_root, ["cursor"])

		self.assertFalse(install["ok"], install)
		self.assertFalse(uninstall["ok"], uninstall)
		self.assertEqual(target.read_bytes(), original)

	def test_feedback_draft_uses_contract_intent_independently_of_example_location(self) -> None:
		candidate = self._framework_bug_candidate()
		candidate.update(
			title="Expose source rows",
			expected="Optional row indices.",
			actual="The documented duration only.",
			requested_change="Return source rows on request.",
			intent="proposed_capability",
			contract_reference="",
		)
		example = "Summarize two archives with different slowest rows."
		for in_steps in (True, False):
			candidate["reproduction_steps"] = [example] if in_steps else []
			candidate["evidence"] = [] if in_steps else [{"kind": "minimal_reproduction", "text": example}]
			draft = feedback.draft_feedback(self.project_root, candidate, write=False)
			self.assertTrue(draft["ok"], draft)
			self.assertEqual(draft["draft"]["payload"]["title"], "[Feature] Expose source rows")
		del candidate["intent"]
		self.assertEqual(feedback.analyze_candidate(self.project_root, candidate)["classification"], "uncertain")
		candidate["intent"] = "contract_violation"
		self.assertFalse(feedback.draft_feedback(self.project_root, candidate, write=False)["ok"])
		candidate = self._framework_bug_candidate()
		draft = feedback.draft_feedback(self.project_root, candidate, write=False)
		self.assertEqual(draft["draft"]["payload"]["title"], "[Bug] Operation completes twice")
		self.assertIn(candidate["contract_reference"], draft["draft"]["payload"]["body"])
		candidate["reproduction_steps"] = []
		candidate["evidence"] = [{"kind": "minimal_reproduction", "text": example}]
		evidence_only = feedback.draft_feedback(self.project_root, candidate, write=False)
		body = evidence_only["draft"]["payload"]["body"]
		self.assertIn("## Reproduction\n\nSee the minimal reproduction", body)
		self.assertIn(example, body)
		for steps, evidence in [(["  "], []), ([], [{"kind": "minimal_reproduction", "text": "  "}])]:
			candidate.update(reproduction_steps=steps, evidence=evidence)
			self.assertEqual(feedback.analyze_candidate(self.project_root, candidate)["classification"], "uncertain")
			self.assertFalse(feedback.draft_feedback(self.project_root, candidate, write=False)["ok"])
		candidate["intent"] = "invalid"
		self.assertEqual(feedback.analyze_candidate(self.project_root, candidate)["classification"], "invalid")

	def test_feedback_complete_environment_needs_no_snapshot_or_metadata_reads(self) -> None:
		candidate = self._framework_bug_candidate()
		candidate["environment"]["gf_version"] = "12.0.0-dev.0"
		original = copy.deepcopy(candidate)
		with (
			mock.patch.object(snapshot, "build_snapshot", side_effect=AssertionError("Unexpected project scan")),
			mock.patch.object(catalog, "project_framework_version", side_effect=AssertionError("Unexpected version read")),
			mock.patch.object(catalog, "installed_package_report", side_effect=AssertionError("Unexpected package read")),
			mock.patch.object(snapshot, "_read_project_source", side_effect=AssertionError("Unexpected project read")),
		):
			analysis = feedback.analyze_candidate(self.project_root, candidate)
			drafted = feedback.draft_feedback(self.project_root, candidate, write=False)
		self.assertTrue(analysis["ok"], analysis)
		self.assertTrue(drafted["ok"], drafted)
		self.assertEqual(analysis["candidate"]["environment"], original["environment"])
		self.assertEqual(drafted["analysis"]["candidate"]["environment"], original["environment"])
		self.assertEqual(candidate, original)

	def test_feedback_enriches_only_missing_environment_metadata(self) -> None:
		for field in ("gf_version", "godot_version", "packages"):
			with self.subTest(field=field):
				candidate = self._framework_bug_candidate()
				candidate["environment"] = {
					"gf_version": "caller-version", "godot_version": "caller-engine",
					"platform": "caller-platform", "packages": ["gf.tool.ai_developer"],
				}
				candidate["environment"][field] = [] if field == "packages" else ""
				original = copy.deepcopy(candidate)
				with (
					mock.patch.object(snapshot, "build_snapshot", side_effect=AssertionError("Unexpected project scan")),
					mock.patch.object(catalog, "project_framework_version", wraps=catalog.project_framework_version) as version,
					mock.patch.object(catalog, "installed_package_report", return_value={"valid": True, "packages": ["gf.kernel"]}) as packages,
					mock.patch.object(snapshot, "_read_project_source", wraps=snapshot._read_project_source) as project,
				):
					result = feedback.draft_feedback(self.project_root, candidate, write=False)
				self.assertTrue(result["ok"], result)
				environment = result["analysis"]["candidate"]["environment"]
				self.assertTrue(environment[field])
				for supplied in original["environment"]:
					if supplied != field:
						self.assertEqual(environment[supplied], original["environment"][supplied])
				self.assertEqual(version.call_count, int(field == "gf_version"))
				self.assertEqual(packages.call_count, int(field == "packages"))
				self.assertEqual(project.call_count, int(field == "godot_version"))
				self.assertEqual(candidate, original)

	def test_feedback_missing_environment_uses_real_metadata_without_source_analysis(self) -> None:
		candidate = self._framework_bug_candidate()
		candidate["environment"].update({"gf_version": "", "godot_version": "", "packages": []})
		original = copy.deepcopy(candidate)
		with mock.patch.object(snapshot, "build_snapshot", side_effect=AssertionError("Unexpected project scan")):
			result = feedback.draft_feedback(self.project_root, candidate, write=False)
		self.assertTrue(result["ok"], result)
		self.assertEqual(result["analysis"]["candidate"]["environment"], {
			"gf_version": catalog.catalog_framework_version(), "godot_version": "4.5",
			"platform": "Windows", "packages": ["gf.kernel"],
		})
		self.assertEqual(candidate, original)

	def test_feedback_invalid_package_metadata_preserves_empty_fallback(self) -> None:
		candidate = self._framework_bug_candidate()
		candidate["environment"]["gf_version"] = "caller-version"
		del candidate["environment"]["packages"]
		with (
			mock.patch.object(snapshot, "build_snapshot", side_effect=AssertionError("Unexpected project scan")),
			mock.patch.object(catalog, "installed_package_report", return_value={"valid": False, "packages": []}),
		):
			result = feedback.draft_feedback(self.project_root, candidate, write=False)
		self.assertTrue(result["ok"], result)
		self.assertEqual(result["analysis"]["candidate"]["environment"]["packages"], [])
		self.assertNotIn("packages", candidate["environment"])

	def test_feedback_metadata_failure_keeps_validation_and_other_fields(self) -> None:
		candidate = self._framework_bug_candidate()
		candidate["environment"]["godot_version"] = ""
		with (
			mock.patch.object(snapshot, "build_snapshot", side_effect=AssertionError("Unexpected project scan")),
			mock.patch.object(snapshot, "_read_project_source", side_effect=ValueError("Unreadable project metadata")),
		):
			result = feedback.analyze_candidate(self.project_root, candidate)
		self.assertTrue(result["ok"], result)
		self.assertEqual(result["candidate"]["environment"]["godot_version"], "")
		self.assertEqual(result["candidate"]["environment"]["gf_version"], catalog.catalog_framework_version())
		candidate["environment"]["gf_version"] = "caller-version"
		candidate["environment"]["godot_version"] = "caller-engine"
		candidate["environment"]["packages"] = "invalid-packages"
		self.assertFalse(feedback.analyze_candidate(self.project_root, candidate)["ok"])
		candidate["environment"]["packages"] = ["gf.kernel"]
		(self.project_root / ".gf/project_contract.json").write_text("{}", encoding="utf-8")
		self.assertFalse(feedback.draft_feedback(self.project_root, candidate, write=False)["ok"])

	def test_feedback_is_redacted_bound_to_contract_and_human_gated(self) -> None:
		self._enable_network_feedback()
		candidate = self._framework_bug_candidate()
		candidate["actual"] += f" at {self.project_root} token=secret123456"
		# gf-credential-gate: allow-next=credential.assignment reason=feedback-redaction-fixture
		candidate["evidence"] = [{"kind": "observation", "text": "password=secret123456"}]

		draft_result = feedback.draft_feedback(self.project_root, candidate)
		self.assertTrue(draft_result["ok"], draft_result)
		draft = draft_result["draft"]
		body = draft["payload"]["body"]
		self.assertIn("<project>", body)
		self.assertIn("<redacted-secret>", body)
		self.assertNotIn("secret123456", body)
		prepared = feedback.prepare_submission(self.project_root, draft)
		self.assertTrue(prepared["ready"], prepared)
		blocked = feedback.submit_issue(
			self.project_root,
			draft,
			prepared["confirmation_sha256"],
		)
		self.assertFalse(blocked["ok"])
		self.assertIn("Interactive human approval", blocked["issues"][0])

		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["project"]["summary"] = "Changed after approval"
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
		self.assertFalse(feedback.prepare_submission(self.project_root, draft)["ready"])

	def test_feedback_policy_rejects_unapproved_source_and_log_evidence(self) -> None:
		candidate = self._framework_bug_candidate()
		candidate["evidence"] = [{"kind": "source_snippet", "text": "private project code"}]
		source_result = feedback.analyze_candidate(self.project_root, candidate)
		candidate["evidence"] = [{"kind": "log_excerpt", "text": "private runtime log"}]
		log_result = feedback.analyze_candidate(self.project_root, candidate)

		self.assertFalse(source_result["ok"])
		self.assertEqual(source_result["issues"][0]["code"], "source_snippet_not_allowed")
		self.assertFalse(log_result["ok"])
		self.assertEqual(log_result["issues"][0]["code"], "log_excerpt_not_allowed")

	def test_mcp_does_not_expose_public_issue_submission(self) -> None:
		names = {item["name"] for item in mcp.list_tools()}
		self.assertIn("gf_feedback_draft", names)
		self.assertIn("gf_issue_check_duplicates", names)
		self.assertIn("gf_api_module", names)
		self.assertIn("gf_package", names)
		self.assertIn("gf_contract_migration_plan", names)
		self.assertNotIn("gf_contract_migrate", names)
		self.assertNotIn("gf_issue_submit", names)
		tools_by_name = {item["name"]: item for item in mcp.list_tools()}
		self.assertTrue(tools_by_name["gf_contract_migration_plan"]["annotations"]["readOnlyHint"])
		self.assertTrue(all(
			item["annotations"]["destructiveHint"] is False
			for item in mcp.list_tools()
		))

	def test_mcp_validates_tool_arguments_before_dispatch(self) -> None:
		valid = mcp.handle_message({
			"jsonrpc": "2.0",
			"id": 1,
			"method": "tools/call",
			"params": {
				"name": "gf_package",
				"arguments": {
					"project_root": str(self.project_root),
					"package_id": "gf.kernel",
					"limit": 2,
				},
			},
		})
		invalid = mcp.handle_message({
			"jsonrpc": "2.0",
			"id": 2,
			"method": "tools/call",
			"params": {
				"name": "gf_api_module",
				"arguments": {
					"project_root": str(self.project_root),
					"module_name": "kernel",
					"limit": True,
					"unexpected": "blocked",
				},
			},
		})

		self.assertTrue(valid["result"]["structuredContent"]["ok"], valid)
		self.assertEqual(len(valid["result"]["structuredContent"]["classes"]), 2)
		self.assertEqual(invalid["error"]["code"], -32602)

	def test_mcp_contract_migration_is_plan_only(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		legacy = json.loads(contract_path.read_text(encoding="utf-8"))
		legacy["schema_version"] = 1
		_legacy_package_policy(legacy)
		legacy["architecture"].pop("path_roles")
		legacy["architecture"].pop("source_domains")
		legacy["architecture"].pop("documentation_roots")
		legacy["framework"]["required_capabilities"] = [
			item["id"] for item in legacy["framework"].pop("capability_requirements")
		]
		contract_path.write_text(json.dumps(legacy), encoding="utf-8")
		plan_response = mcp.handle_message({
			"jsonrpc": "2.0",
			"id": 10,
			"method": "tools/call",
			"params": {
				"name": "gf_contract_migration_plan",
				"arguments": {"project_root": str(self.project_root)},
			},
		})
		plan = plan_response["result"]["structuredContent"]

		apply_response = mcp.handle_message({
			"jsonrpc": "2.0",
			"id": 11,
			"method": "tools/call",
			"params": {
				"name": "gf_contract_migrate",
				"arguments": {
					"project_root": str(self.project_root),
					"expected_plan_sha256": plan["plan_sha256"],
				},
			},
		})

		self.assertEqual(plan["status"], "ready")
		self.assertEqual(apply_response["error"]["code"], -32602)
		self.assertEqual(json.loads(contract_path.read_text(encoding="utf-8"))["schema_version"], 1)

	def test_cli_argument_errors_preserve_the_json_output_contract(self) -> None:
		completed = subprocess.run(
			[
				sys.executable,
				str(ADDON_ROOT / "gf_ai_project.py"),
				"contract-migrate",
				"--project-root",
				str(self.project_root),
			],
			capture_output=True,
			text=True,
			encoding="utf-8",
			timeout=30,
			check=False,
		)

		payload = json.loads(completed.stdout)
		self.assertEqual(completed.returncode, 1)
		self.assertEqual(payload["issues"][0]["code"], "invalid_arguments")
		self.assertIn("--expected-plan-sha256", payload["issues"][0]["message"])

	def test_mcp_does_not_expose_unexpected_internal_failures(self) -> None:
		request = {
			"jsonrpc": "2.0",
			"id": 7,
			"method": "tools/call",
			"params": {
				"name": "gf_agent_status",
				"arguments": {"project_root": str(self.project_root)},
			},
		}
		stderr = io.StringIO()
		with mock.patch.object(mcp, "resolve_project_root", side_effect=AssertionError("sensitive invariant detail")):
			with mock.patch("sys.stderr", stderr):
				response = mcp.handle_message(request)

		result = response["result"]["structuredContent"]
		self.assertFalse(result["ok"])
		self.assertEqual(result["issues"], [mcp.INTERNAL_ERROR_MESSAGE])
		self.assertNotIn("sensitive invariant detail", json.dumps(response))
		self.assertIn("sensitive invariant detail", stderr.getvalue())

	def test_mcp_initialize_uses_server_protocol_and_rejects_invalid_json_rpc(self) -> None:
		response = mcp.handle_message({
			"jsonrpc": "2.0",
			"id": 1,
			"method": "initialize",
			"params": {"protocolVersion": "2099-01-01"},
		})
		invalid = mcp.handle_message({"id": 2, "method": "ping"})
		invalid_params = mcp.handle_message({"jsonrpc": "2.0", "id": 3, "method": "ping", "params": []})
		invalid_id = mcp.handle_message({"jsonrpc": "2.0", "id": {}, "method": "ping"})

		self.assertEqual(response["result"]["protocolVersion"], mcp.PROTOCOL_VERSION)
		self.assertEqual(invalid["error"]["code"], -32600)
		self.assertEqual(invalid_params["error"]["code"], -32602)
		self.assertEqual(invalid_id["error"]["code"], -32600)

	def test_versioned_evaluation_cases(self) -> None:
		fixture = json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))
		api_index = catalog.load_api_index()
		catalogs = {
			"capability": (catalog.load_capabilities(), "capabilities"),
			"recipe": (catalog.load_recipes(), "recipes"),
		}
		for case in fixture["catalog_api_requirements"]:
			with self.subTest(
				catalog=case["catalog"],
				record_id=case["record_id"],
				class_name=case["class_name"],
			):
				self.assertIn(case["catalog"], catalogs)
				data, record_key = catalogs[case["catalog"]]
				records = {
					item["id"]: item
					for item in data[record_key]
					if isinstance(item, dict) and isinstance(item.get("id"), str)
				}
				self.assertIn(case["record_id"], records)
				record = records[case["record_id"]]
				declared_members = {
					requirement["class_name"]: set(requirement["members"])
					for requirement in record.get("required_api_members", [])
					if (
						isinstance(requirement, dict)
						and isinstance(requirement.get("class_name"), str)
						and isinstance(requirement.get("members"), list)
					)
				}
				expected_members = set(case["members"])
				self.assertIn(case["class_name"], declared_members)
				self.assertTrue(
					expected_members.issubset(declared_members[case["class_name"]]),
					(case, declared_members),
				)
				self.assertIn(case["class_name"], api_index["classes"])
				api_members = {
					member["name"]
					for member in api_index["classes"][case["class_name"]]["members"]
					if isinstance(member, dict) and isinstance(member.get("name"), str)
				}
				self.assertTrue(expected_members.issubset(api_members), (case, api_members))
		for case in fixture["feedback_cases"]:
			with self.subTest(case=case["id"]):
				result = feedback.analyze_candidate(self.project_root, case["candidate"])
				self.assertEqual(result["classification"], case["classification"])
				self.assertEqual(result["eligible_for_official_issue"], case["eligible"])
		for case in fixture["capability_queries"]:
			with self.subTest(query=case["query"]):
				result = catalog.capability_search(case["query"], 10, self.project_root)
				self.assertTrue(result["ok"], result)
				self.assertEqual(result["issues"], [])
				self.assertTrue(result["results"], result)
				self.assertEqual(result["catalog_version"], fixture["catalog_version"])
				self.assertEqual(result["results"][0]["id"], case["expected_id"], result)
		for case in fixture["recipe_cases"]:
			with self.subTest(recipe=case["recipe_id"]):
				result = catalog.recipe_by_id(case["recipe_id"], self.project_root)
				self.assertTrue(result["ok"], result)
				self.assertIn(case["expected_class"], result["primary_classes"])
				if "expected_step_fragment" in case:
					self.assertTrue(any(
						case["expected_step_fragment"] in step
						for step in result["steps"]
					), result)
		for case in fixture["api_queries"]:
			with self.subTest(query=case["query"]):
				result = catalog.api_search(case["query"], 10, self.project_root)
				self.assertTrue(result["ok"], result)
				self.assertEqual(result["issues"], [])
				self.assertTrue(result["results"], result)
				self.assertEqual(result["results"][0]["class_name"], case["expected_class"], result)
		for case in fixture["module_queries"]:
			with self.subTest(module=case["module"]):
				result = catalog.api_module(case["module"], 200, self.project_root)
				self.assertIn(case["expected_class"], [item["class_name"] for item in result["classes"]])
		for case in fixture["package_queries"]:
			with self.subTest(package=case["package_id"]):
				result = catalog.package_by_id(case["package_id"], 200, self.project_root)
				self.assertIn(case["expected_class"], result["classes"])

	def test_background_work_advertises_cpu_recipe_and_required_packages(self) -> None:
		capability = catalog.capability_by_id("background-work", self.project_root)
		self.assertTrue(capability["ok"], capability)
		self.assertEqual(capability["packages"], ["gf.standard.assets"])
		self.assertIn("GFBackgroundWorkUtility", capability["primary_classes"])
		recipe_id = "pure-data-cpu-job"
		self.assertIn(recipe_id, capability["recipes"])
		required = {"gf.standard.assets", "gf.standard.base"}
		ready = catalog.recipe_package_readiness([recipe_id], required)
		self.assertTrue(ready["satisfied"], ready)
		for missing in sorted(required):
			with self.subTest(missing=missing):
				incomplete = catalog.recipe_package_readiness([recipe_id], required - {missing})
				self.assertEqual(incomplete["missing_all_of"], [missing])

	def test_capability_search_does_not_match_inside_unrelated_words(self) -> None:
		result = catalog.capability_search("build", 30, self.project_root)
		self.assertTrue(result["ok"], result)
		result_ids = {item["id"] for item in result["results"]}
		self.assertNotIn("ui-navigation", result_ids)
		self.assertNotIn("ui-scalability", result_ids)

	def test_capability_search_prioritizes_exact_primary_class(self) -> None:
		capabilities = catalog.load_capabilities()["capabilities"]
		owners_by_class: dict[str, set[str]] = {}
		for capability in capabilities:
			for class_name in capability["primary_classes"]:
				owners_by_class.setdefault(class_name, set()).add(capability["id"])

		for class_name, owner_ids in owners_by_class.items():
			with self.subTest(class_name=class_name):
				result = catalog.capability_search(class_name, 10, self.project_root)
				self.assertTrue(result["ok"], result)
				self.assertTrue(result["results"], result)
				self.assertIn(result["results"][0]["id"], owner_ids, result)
				self.assertEqual(result["results"][0]["score"], 100, result)

	def test_capability_search_ignores_stop_word_only_queries(self) -> None:
		for query in ("and", "in", "the and"):
			with self.subTest(query=query):
				result = catalog.capability_search(query, 30, self.project_root)
				self.assertTrue(result["ok"], result)
				self.assertEqual(result["issues"], [])
				self.assertEqual(result["results"], [])

	def test_generated_catalog_and_plugin_archive_are_current_and_deterministic(self) -> None:
		source_audit = build_gf_ai_developer_kit.check_source()
		self.assertTrue(source_audit["ok"], source_audit)
		expected = build_gf_ai_developer_kit.render_api_index_text()
		actual = (ADDON_ROOT / "knowledge/api_index.json").read_text(encoding="utf-8")
		self.assertEqual(actual, expected)
		with tempfile.TemporaryDirectory(prefix="gf-ai-plugin-test-") as temporary:
			first = Path(temporary) / "first.zip"
			second = Path(temporary) / "second.zip"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(first, version)
			build_gf_ai_developer_kit.build_plugin_archive(second, version)
			self.assertEqual(first.read_bytes(), second.read_bytes())
			audit = build_gf_ai_developer_kit.audit_plugin_archive(first, version)
			self.assertTrue(audit["ok"], audit)
			with zipfile.ZipFile(first, "a") as archive:
				archive.writestr("unexpected.txt", "unexpected")
			self.assertFalse(build_gf_ai_developer_kit.audit_plugin_archive(first, version)["ok"])

	def test_storage_save_function_extraction_ignores_order_and_comment_decoys(self) -> None:
		validation_call = "ProjectStorageValueLimits.validate_payload("
		public_save = (
			"func save_data(storage_key, data, metadata):\n"
			"\t# ProjectStorageValueLimits.validate_payload(data)\n"
			'\tvar label = "ProjectStorageValueLimits.validate_payload(data)"\n'
			"\tProjectStorageValueLimits.validate_payload(data)\n"
			"\treturn _save_validated_data(storage_key, data, metadata)\n"
		)
		hook_save = (
			"## func _save_data(): ProjectStorageValueLimits.validate_payload(data)\n"
			"func _save_data(\n\tstorage_key, data, metadata\n):\n"
			"\tProjectStorageValueLimits.validate_payload(data)\n"
			"\treturn _save_validated_data(storage_key, data, metadata)\n"
		)
		load_data = (
			"func _load_data(storage_key):\n"
			"\treturn ProjectStorageValueLimits.validate_payload(storage_key)\n"
		)
		validated_save = (
			"func _save_validated_data(storage_key, data, metadata):\n"
			"\t# ProjectStorageValueLimits.validate_payload(data)\n"
			'\tvar label = """\nfunc _save_data():\n'
			'ProjectStorageValueLimits.validate_payload(data)\n"""\n'
			"\treturn _provider.write_record_atomic(storage_key, data, metadata)\n"
		)
		nested = (
			"class Nested:\n"
			"\tfunc _save_data():\n"
			"\t\tProjectStorageValueLimits.validate_payload(null)\n"
		)
		for functions in (
			(public_save, hook_save, load_data, validated_save),
			(validated_save, load_data, hook_save, public_save),
		):
			with self.subTest(first_function=functions[0].splitlines()[0]):
				source = "\n\n".join((*functions, nested))
				for name in ("save_data", "_save_data"):
					code = self._top_level_gdscript_function_code(source, name)
					self.assertEqual(code.count(validation_call), 1)
					self.assertIn("return _save_validated_data(storage_key, data, metadata)", code)
				code = self._top_level_gdscript_function_code(source, "_save_validated_data")
				self.assertNotIn(validation_call, code)
				self.assertIn("return _provider.write_record_atomic(storage_key, data, metadata)", code)

	def test_storage_backend_templates_are_validated_and_packaged(self) -> None:
		self.assertEqual(
			build_gf_ai_developer_kit.validate_storage_backend_templates(),
			[],
		)
		template_root = build_gf_ai_developer_kit.STORAGE_BACKEND_TEMPLATE_ROOT
		expected_files = {
			"README.md",
			"storage_backend.gd.txt",
			"storage_backend_conformance.gd.txt",
			"storage_backend_contract_test.gd.txt",
			"storage_provider.gd.txt",
			"storage_provider_factory.gd.txt",
			"storage_provider_fault_driver.gd.txt",
			"storage_value_limits.gd.txt",
		}
		self.assertEqual(
			{path.name for path in template_root.iterdir() if path.is_file()},
			expected_files,
		)
		readme_text = (template_root / "README.md").read_text(encoding="utf-8")
		backend_text = (template_root / "storage_backend.gd.txt").read_text(
			encoding="utf-8"
		)
		contract_test_text = (
			template_root / "storage_backend_contract_test.gd.txt"
		).read_text(encoding="utf-8")
		conformance_text = (
			template_root / "storage_backend_conformance.gd.txt"
		).read_text(encoding="utf-8")
		fault_driver_text = (
			template_root / "storage_provider_fault_driver.gd.txt"
		).read_text(encoding="utf-8")
		value_limits_text = (
			template_root / "storage_value_limits.gd.txt"
		).read_text(encoding="utf-8")
		for fragment in (
			"protocol mismatch",
			"guarantee atomic replacement",
			"logical storage key",
			"`write_options.expected_revision`",
			"`write_options.create_if_absent`",
			"bounded opaque non-empty String token",
			"closed schemas",
			"synchronous protocol",
			"cancellation: false",
		):
			self.assertIn(fragment, readme_text)
		for fragment in (
			"extends GFStorageBackend",
			"func save_data(",
			"func _save_validated_data(",
			"candidate_provider.get_protocol_version() != PROTOCOL_VERSION",
			"post_initialize_capabilities != pre_initialize_capabilities",
			"_provider.write_record_atomic(",
			"ProjectStorageValueLimits.validate_payload(",
			"provider_error_code == int(OK)",
			"func _map_provider_error(",
			"\"cancellation\": false",
			"\"sync\": false",
		):
			self.assertIn(fragment, backend_text)
		public_save = self._top_level_gdscript_function_code(backend_text, "save_data")
		hook_save = self._top_level_gdscript_function_code(backend_text, "_save_data")
		validated_save = self._top_level_gdscript_function_code(backend_text, "_save_validated_data")
		self.assertEqual(public_save.count("ProjectStorageValueLimits.validate_payload("), 1)
		self.assertEqual(hook_save.count("ProjectStorageValueLimits.validate_payload("), 1)
		self.assertNotIn("ProjectStorageValueLimits.validate_payload(", validated_save)
		self.assertIn("return _save_validated_data(\n\t\tstorage_key,\n\t\tdata,\n\t\tmetadata\n\t)", public_save)
		self.assertIn("return _save_validated_data(\n\t\tstorage_key,\n\t\tdata,\n\t\tmetadata\n\t)", hook_save)
		for fragment in (
			"extends ProjectStorageBackendConformance",
			"class MemoryStorageProviderFactory extends ProjectStorageProviderFactory",
			"class MemoryStorageFaultDriver extends ProjectStorageProviderFaultDriver",
			"test_enforces_write_read_and_list_budgets",
			"test_atomic_faults_and_opaque_revision_conditions_preserve_state",
			"test_normalizes_unknown_errors_and_redacts_malformed_results",
			"test_defensive_copies_and_idempotent_shutdown",
			"fail_next_failed_read_with_ok",
			"_assert_list_budget_covers_complete_response",
			"for storage_key_value: Variant in _records:",
			"response_validation",
		):
			self.assertTrue(
				fragment in contract_test_text,
				"Storage contract fixture is missing a required behavior.",
			)
		factory_section = contract_test_text.index("# --- 框架内部方法（测试协作） ---")
		factory_method = contract_test_text.index("func _create_provider_factory(")
		helper_section = contract_test_text.index("# --- 私有/辅助方法 ---")
		self.assertLess(
			factory_section,
			factory_method,
			"Storage fixture factory must follow its internal collaboration section.",
		)
		self.assertLess(
			factory_method,
			helper_section,
			"Storage fixture helpers must follow the provider factory contract.",
		)
		self.assertIn("FAULT_FAILED_READ_WITH_OK", fault_driver_text)
		self.assertTrue(
			"FAULT_FAILED_READ_WITH_OK" in conformance_text,
			"Storage conformance is missing the failed-with-OK fault.",
		)
		self.assertIn(
			"value.length() > maximum_string_bytes",
			value_limits_text,
		)
		length_cap_index = value_limits_text.find(
			"value.length() > maximum_string_bytes"
		)
		utf8_allocation_index = value_limits_text.find(
			"var utf8_size: int = value.to_utf8_buffer().size()"
		)
		self.assertTrue(
			0 <= length_cap_index < utf8_allocation_index,
			"Storage String length must be capped before UTF-8 allocation.",
		)
		self.assertFalse(
			"assert_eq(" in conformance_text,
			"Storage conformance must not render compared boundary values.",
		)
		self.assertFalse(
			"assert_ne(" in conformance_text,
			"Storage conformance must not render compared boundary values.",
		)
		self.assertFalse(
			"assert_not_null(" in conformance_text,
			"Storage conformance must not stringify Provider fixtures.",
		)
		self.assertFalse(
			"fail_test(" in contract_test_text,
			"Storage contract fixture must not contain a placeholder failure.",
		)
		self.assertFalse(
			"Replace this sentinel" in contract_test_text,
			"Storage contract fixture must be directly executable.",
		)

		with tempfile.TemporaryDirectory(prefix="gf-ai-storage-template-copy-") as temporary:
			project_adapter_root = (
				Path(temporary) / "res/adapters/storage/sample"
			)
			project_adapter_root.mkdir(parents=True)
			copy_map = {
				path.name: path.name.removesuffix(".txt")
				for path in template_root.glob("*.gd.txt")
			}
			for source_name, target_name in copy_map.items():
				shutil.copyfile(
					template_root / source_name,
					project_adapter_root / target_name,
				)
			self.assertEqual(
				{path.name for path in project_adapter_root.iterdir()},
				set(copy_map.values()),
			)
			self.assertEqual(
				(project_adapter_root / "storage_backend.gd").read_text(
					encoding="utf-8"
				),
				backend_text,
			)

		with tempfile.TemporaryDirectory(prefix="gf-ai-storage-template-archive-") as temporary:
			archive_path = Path(temporary) / "kit.zip"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(archive_path, version)
			audit = build_gf_ai_developer_kit.audit_plugin_archive(
				archive_path,
				version,
			)
			self.assertTrue(audit["ok"], audit)
			with zipfile.ZipFile(archive_path, "r") as archive:
				for file_name in expected_files:
					entry_name = f"templates/adapters/storage/{file_name}"
					self.assertIn(entry_name, archive.namelist())
					self.assertTrue(
						archive.read(entry_name)
						== (template_root / file_name).read_bytes(),
						"Archived storage template bytes must match their source.",
					)

	def test_storage_backend_acceptance_fails_closed_without_godot(self) -> None:
		missing_engine = self.project_root / "missing-godot.exe"
		self.assertFalse(missing_engine.exists())
		resolution_cwd_existed = False

		def unresolved_engine(
			configured: str,
			*,
			environment: dict[str, str],
			cwd: Path,
		) -> str:
			del configured, environment
			nonlocal resolution_cwd_existed
			resolution_cwd_existed = cwd.is_dir()
			return str(missing_engine)

		with (
			mock.patch.dict(
				build_gf_ai_developer_kit.os.environ,
				{"GF_GODOT_EXECUTABLE": ""},
				clear=False,
			),
			mock.patch.object(
				build_gf_ai_developer_kit,
				"validate_storage_backend_templates",
				return_value=[],
			),
			mock.patch.object(
				build_gf_ai_developer_kit,
				"populate_storage_backend_template_acceptance_project",
			) as prepare_project,
			mock.patch.object(
				build_gf_ai_developer_kit,
				"resolve_godot_executable",
				side_effect=unresolved_engine,
			),
			mock.patch.object(
				build_gf_ai_developer_kit,
				"_run_storage_acceptance_process",
				side_effect=AssertionError(
					"Unresolved storage acceptance engines must not dispatch."
				),
			) as process_runner,
		):
			acceptance = (
				build_gf_ai_developer_kit
				.run_storage_backend_template_acceptance()
			)

		self.assertFalse(acceptance["ok"], acceptance)
		self.assertEqual(acceptance["phase"], "engine_resolution")
		self.assertTrue(resolution_cwd_existed)
		prepare_project.assert_not_called()
		process_runner.assert_not_called()

	def test_storage_acceptance_boundary_debt_propagates_with_retained_root(self) -> None:
		raw_error = RuntimeError("fixture boundary debt")
		expected_root = self.project_root / "retained-boundary-session"
		expected_root.mkdir()

		class FixtureFinalizer:
			def detach(self) -> None:
				pass

		class FixtureTemporaryDirectory:
			name = str(expected_root)
			_finalizer = FixtureFinalizer()

			def cleanup(self) -> None:
				shutil.rmtree(expected_root)

		with mock.patch.object(
				build_gf_ai_developer_kit.tempfile,
				"TemporaryDirectory",
				return_value=FixtureTemporaryDirectory(),
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"validate_storage_backend_templates",
				return_value=[],
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"resolve_storage_backend_acceptance_engine",
				return_value="fixture-godot",
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"populate_storage_backend_template_acceptance_project",
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"run_supervised_process",
				side_effect=raw_error,
			):
			with self.assertRaises(
				build_gf_ai_developer_kit.WorkspaceProcessBoundaryError
			) as raised:
				build_gf_ai_developer_kit.run_storage_backend_template_acceptance()
		self.assertIs(raised.exception.__cause__, raw_error)
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertEqual(raised.exception.preserved_paths, (expected_root,))
		self.assertTrue(expected_root.is_dir())

	def test_storage_acceptance_preprocess_debt_overrides_cleanup_authorization(self) -> None:
		for wrapped in (False, True):
			with self.subTest(wrapped=wrapped):
				root = self.project_root / f"retained-preprocess-debt-{wrapped}"
				root.mkdir()
				marker = root / "retained-marker.txt"
				marker.write_text("retained", encoding="utf-8")

				class FixtureFinalizer:
					def detach(self) -> None:
						pass

				class FixtureTemporaryDirectory:
					name = str(root)
					_finalizer = FixtureFinalizer()

					def cleanup(self) -> None:
						shutil.rmtree(root)

				debt = build_gf_ai_developer_kit.WorkspaceProcessBoundaryError(
					"fixture preprocess debt",
					preserved_paths=(root,),
				)
				primary: BaseException = debt
				if wrapped:
					try:
						raise debt
					except build_gf_ai_developer_kit.WorkspaceProcessBoundaryError as cause:
						try:
							raise ValueError("fixture wrapped preprocess debt") from cause
						except ValueError as wrapper:
							primary = wrapper

				with mock.patch.object(
					build_gf_ai_developer_kit.tempfile,
					"TemporaryDirectory",
					return_value=FixtureTemporaryDirectory(),
				), mock.patch.object(
					build_gf_ai_developer_kit,
					"validate_storage_backend_templates",
					return_value=[],
				), mock.patch.object(
					build_gf_ai_developer_kit,
					"resolve_storage_backend_acceptance_engine",
					return_value="fixture-godot",
				), mock.patch.object(
					build_gf_ai_developer_kit,
					"populate_storage_backend_template_acceptance_project",
					side_effect=primary,
				):
					observed: BaseException | None = None
					try:
						build_gf_ai_developer_kit.run_storage_backend_template_acceptance()
					except BaseException as error:
						observed = error
				self.assertIs(observed, primary)
				self.assertEqual(marker.read_text(encoding="utf-8"), "retained")

	def test_storage_acceptance_process_classifies_start_and_boundary_results(self) -> None:
		original = FileNotFoundError("fixture missing Godot")
		state = {"permitted": True}
		with mock.patch.object(
			build_gf_ai_developer_kit,
			"run_supervised_process",
			side_effect=(
				build_gf_ai_developer_kit.SupervisedProcessStartError(original)
			),
		):
			with self.assertRaises(FileNotFoundError) as raised:
				build_gf_ai_developer_kit._run_storage_acceptance_process(
					["fixture"],
					cwd=self.project_root,
					environment={},
					cleanup_state=state,
				)
		self.assertIs(raised.exception, original)
		self.assertTrue(state["permitted"])
		self.assertTrue(original.process_boundary_quiescent)

		unproved = build_gf_ai_developer_kit.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=123,
			process_boundary_quiescent=False,
		)
		state = {"permitted": True}
		with mock.patch.object(
			build_gf_ai_developer_kit,
			"run_supervised_process",
			return_value=unproved,
		):
			with self.assertRaises(
				build_gf_ai_developer_kit.WorkspaceProcessBoundaryError
			):
				build_gf_ai_developer_kit._run_storage_acceptance_process(
					["fixture"],
					cwd=self.project_root,
					environment={},
					cleanup_state=state,
				)
		self.assertFalse(state["permitted"])

	def test_storage_acceptance_start_proof_ignores_hostile_marker_setter(self) -> None:
		class HostileMissing(FileNotFoundError):
			def __setattr__(self, name: str, value: object) -> None:
				if name == "process_boundary_quiescent":
					raise SystemExit("fixture hostile quiescence setter")
				super().__setattr__(name, value)

		original = HostileMissing("fixture missing Godot")
		state = {"permitted": True}
		with mock.patch.object(
			build_gf_ai_developer_kit,
			"run_supervised_process",
			side_effect=(
				build_gf_ai_developer_kit.SupervisedProcessStartError(original)
			),
		):
			observed: BaseException | None = None
			try:
				build_gf_ai_developer_kit._run_storage_acceptance_process(
					["fixture"],
					cwd=self.project_root,
					environment={},
					cleanup_state=state,
				)
			except BaseException as error:
				observed = error
		self.assertIs(observed, original)
		self.assertTrue(state["permitted"])

	def test_storage_acceptance_root_preserves_primary_when_cleanup_fails(self) -> None:
		class FixtureFinalizer:
			def detach(self) -> None:
				pass

		class FailingTemporaryDirectory:
			def __init__(self, root: Path) -> None:
				self.name = str(root)
				self._finalizer = FixtureFinalizer()

			def cleanup(self) -> None:
				raise OSError("fixture cleanup failure")

		root = self.project_root / "retained-acceptance"
		root.mkdir()
		owner = FailingTemporaryDirectory(root)
		injected = KeyboardInterrupt("fixture interrupt")
		with mock.patch.object(
			build_gf_ai_developer_kit.tempfile,
			"TemporaryDirectory",
			return_value=owner,
		):
			with self.assertRaises(KeyboardInterrupt) as raised:
				with build_gf_ai_developer_kit._storage_acceptance_temporary_root(
					prefix="fixture-"
				):
					raise injected
		self.assertIs(raised.exception, injected)
		self.assertTrue(injected.cleanup_debt)
		self.assertEqual(injected.preserved_paths, (root,))
		self.assertTrue(root.is_dir())

	def test_storage_acceptance_root_refuses_replaced_cleanup_target(self) -> None:
		with tempfile.TemporaryDirectory(dir=self.project_root) as holder:
			owner = tempfile.TemporaryDirectory(dir=holder)
			root = Path(owner.name)
			original_root = Path(holder) / "original-owned-root"
			replacement_marker = root / "replacement-marker.txt"
			with mock.patch.object(
				build_gf_ai_developer_kit.tempfile,
				"TemporaryDirectory",
				return_value=owner,
			):
				with self.assertRaises(
					build_gf_ai_developer_kit.WorkspaceProcessBoundaryError
				) as raised:
					with build_gf_ai_developer_kit._storage_acceptance_temporary_root(
						prefix="fixture-"
					) as (session_root, cleanup_state):
						self.assertEqual(session_root, root)
						root.rename(original_root)
						root.mkdir()
						replacement_marker.write_text("replacement", encoding="utf-8")
						cleanup_state["permitted"] = True
			self.assertTrue(raised.exception.cleanup_debt)
			self.assertFalse(raised.exception.process_boundary_quiescent)
			self.assertEqual(raised.exception.preserved_paths, (root,))
			self.assertTrue(original_root.is_dir())
			self.assertEqual(
				replacement_marker.read_text(encoding="utf-8"),
				"replacement",
			)

	def test_storage_acceptance_root_treats_missing_owner_as_cleanup_debt(self) -> None:
		with tempfile.TemporaryDirectory(dir=self.project_root) as holder:
			owner = tempfile.TemporaryDirectory(dir=holder)
			root = Path(owner.name)
			moved_root = Path(holder) / "moved-owned-root"
			marker = root / "owned-marker.txt"
			marker.write_text("owned", encoding="utf-8")
			with mock.patch.object(
				build_gf_ai_developer_kit.tempfile,
				"TemporaryDirectory",
				return_value=owner,
			):
				with self.assertRaises(
					build_gf_ai_developer_kit.WorkspaceProcessBoundaryError
				) as raised:
					with build_gf_ai_developer_kit._storage_acceptance_temporary_root(
						prefix="fixture-"
					) as (_session_root, cleanup_state):
						root.rename(moved_root)
						cleanup_state["permitted"] = True
			self.assertTrue(raised.exception.cleanup_debt)
			self.assertFalse(raised.exception.process_boundary_quiescent)
			self.assertFalse(root.exists())
			self.assertEqual(
				(moved_root / marker.name).read_text(encoding="utf-8"),
				"owned",
			)

	def test_storage_acceptance_quiescence_probe_cannot_replace_control(self) -> None:
		class HostileInterrupt(KeyboardInterrupt):
			def __getattribute__(self, name: str) -> object:
				if name == "process_boundary_quiescent":
					raise SystemExit("fixture hostile quiescence getter")
				return super().__getattribute__(name)

		with tempfile.TemporaryDirectory(dir=self.project_root) as holder:
			owner = tempfile.TemporaryDirectory(dir=holder)
			root = Path(owner.name)
			primary = HostileInterrupt("fixture interrupt")
			with mock.patch.object(
				build_gf_ai_developer_kit.tempfile,
				"TemporaryDirectory",
				return_value=owner,
			):
				observed: BaseException | None = None
				try:
					with build_gf_ai_developer_kit._storage_acceptance_temporary_root(
						prefix="fixture-"
					) as (_session_root, cleanup_state):
						cleanup_state["permitted"] = False
						raise primary
				except BaseException as error:
					observed = error
			self.assertIs(observed, primary)
			self.assertTrue(root.is_dir())
			self.assertTrue(primary.cleanup_debt)

	def test_storage_acceptance_context_does_not_dispatch_hostile_traceback(self) -> None:
		class HostileInterrupt(KeyboardInterrupt):
			@property
			def __traceback__(self) -> object:
				return object()

		with tempfile.TemporaryDirectory(dir=self.project_root) as holder:
			owner = tempfile.TemporaryDirectory(dir=holder)
			root = Path(owner.name)
			primary = HostileInterrupt("fixture hostile traceback")
			with mock.patch.object(
				build_gf_ai_developer_kit.tempfile,
				"TemporaryDirectory",
				return_value=owner,
			):
				observed: BaseException | None = None
				try:
					with build_gf_ai_developer_kit._storage_acceptance_temporary_root(
						prefix="fixture-"
					) as (_session_root, cleanup_state):
						cleanup_state["permitted"] = False
						raise primary
				except BaseException as error:
					observed = error
			self.assertIs(observed, primary)
			self.assertTrue(root.is_dir())
			self.assertTrue(primary.cleanup_debt)

	def test_storage_acceptance_detach_interruption_cleans_owned_root(self) -> None:
		with tempfile.TemporaryDirectory(dir=self.project_root) as holder:
			owner = tempfile.TemporaryDirectory(dir=holder)
			root = Path(owner.name)
			actual_finalizer = owner._finalizer
			primary = KeyboardInterrupt("fixture detach interruption")

			class InterruptingFinalizer:
				def __init__(self) -> None:
					self.calls = 0

				def detach(self) -> object:
					self.calls += 1
					result = actual_finalizer.detach()
					if self.calls == 1:
						raise primary
					return result

			owner._finalizer = InterruptingFinalizer()
			with mock.patch.object(
				build_gf_ai_developer_kit.tempfile,
				"TemporaryDirectory",
				return_value=owner,
			):
				observed: BaseException | None = None
				try:
					with build_gf_ai_developer_kit._storage_acceptance_temporary_root(
						prefix="fixture-"
					):
						self.fail("Detach interruption must prevent context entry.")
				except BaseException as error:
					observed = error
			self.assertIs(observed, primary)
			self.assertFalse(root.exists())
			self.assertFalse(hasattr(primary, "cleanup_debt"))

	def test_storage_acceptance_suppressed_context_debt_retains_root(self) -> None:
		root = self.project_root / "retained-suppressed-context-debt"
		root.mkdir()
		marker = root / "retained-marker.txt"
		marker.write_text("retained", encoding="utf-8")

		class FixtureFinalizer:
			def detach(self) -> None:
				pass

		class FixtureTemporaryDirectory:
			name = str(root)
			_finalizer = FixtureFinalizer()

			def cleanup(self) -> None:
				shutil.rmtree(root)

		debt = build_gf_ai_developer_kit.WorkspaceProcessBoundaryError(
			"fixture suppressed context debt",
			preserved_paths=(root,),
		)
		try:
			raise debt
		except build_gf_ai_developer_kit.WorkspaceProcessBoundaryError:
			try:
				raise ValueError("fixture wrapper") from None
			except ValueError as wrapper:
				primary = wrapper

		with mock.patch.object(
			build_gf_ai_developer_kit.tempfile,
			"TemporaryDirectory",
			return_value=FixtureTemporaryDirectory(),
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"validate_storage_backend_templates",
			return_value=[],
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"resolve_storage_backend_acceptance_engine",
			return_value="fixture-godot",
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"populate_storage_backend_template_acceptance_project",
			side_effect=primary,
		):
			observed: BaseException | None = None
			try:
				build_gf_ai_developer_kit.run_storage_backend_template_acceptance()
			except BaseException as error:
				observed = error
		self.assertIs(observed, primary)
		self.assertEqual(marker.read_text(encoding="utf-8"), "retained")

	def test_storage_debt_probe_rejects_hidden_context_descriptor(self) -> None:
		class HostileWrapper(ValueError):
			@property
			def __context__(self) -> None:
				return None

		debt = build_gf_ai_developer_kit.WorkspaceProcessBoundaryError(
			"fixture hidden cleanup debt"
		)
		try:
			raise debt
		except build_gf_ai_developer_kit.WorkspaceProcessBoundaryError:
			try:
				raise HostileWrapper("fixture wrapper") from None
			except HostileWrapper as wrapper:
				primary = wrapper

		self.assertIsNone(
			build_gf_ai_developer_kit._storage_acceptance_cleanup_debt_state(
				primary
			)
		)

	def test_storage_acceptance_cleanup_control_preserves_exact_identity(self) -> None:
		with tempfile.TemporaryDirectory(dir=self.project_root) as holder:
			owner = tempfile.TemporaryDirectory(dir=holder)
			root = Path(owner.name)
			initial_chain = (
				build_gf_ai_developer_kit._snapshot_absolute_directory_chain(root)
			)
			primary = KeyboardInterrupt("fixture cleanup interrupt")
			with mock.patch.object(
				build_gf_ai_developer_kit.tempfile,
				"TemporaryDirectory",
				return_value=owner,
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"_snapshot_absolute_directory_chain",
				side_effect=(initial_chain, primary),
			):
				observed: BaseException | None = None
				try:
					with build_gf_ai_developer_kit._storage_acceptance_temporary_root(
						prefix="fixture-"
					):
						pass
				except BaseException as error:
					observed = error
			self.assertIs(observed, primary)
			self.assertTrue(root.is_dir())
			self.assertTrue(primary.cleanup_debt)

	def test_storage_acceptance_public_boundary_preserves_cleanup_failure_debt(self) -> None:
		class FixtureFinalizer:
			def detach(self) -> None:
				pass

		class FailingTemporaryDirectory:
			def __init__(self, root: Path) -> None:
				self.name = str(root)
				self._finalizer = FixtureFinalizer()

			def cleanup(self) -> None:
				raise OSError("fixture cleanup failure")

		root = self.project_root / "retained-public-acceptance"
		root.mkdir()
		primary = ValueError("fixture preparation failure")
		with mock.patch.object(
			build_gf_ai_developer_kit.tempfile,
			"TemporaryDirectory",
			return_value=FailingTemporaryDirectory(root),
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"validate_storage_backend_templates",
			return_value=[],
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"resolve_storage_backend_acceptance_engine",
			return_value="fixture-godot",
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"populate_storage_backend_template_acceptance_project",
			side_effect=primary,
		):
			with self.assertRaises(ValueError) as raised:
				build_gf_ai_developer_kit.run_storage_backend_template_acceptance()
		self.assertIs(raised.exception, primary)
		self.assertTrue(primary.cleanup_debt)
		self.assertEqual(primary.preserved_paths, (root,))
		self.assertTrue(root.is_dir())

	def test_storage_acceptance_public_debt_probe_does_not_replace_primary(self) -> None:
		class HostileValueError(ValueError):
			def __getattribute__(self, name: str) -> object:
				if name == "cleanup_debt":
					raise SystemExit("fixture hostile cleanup-debt getter")
				return super().__getattribute__(name)

		primary = HostileValueError("fixture preparation failure")
		with mock.patch.object(
			build_gf_ai_developer_kit,
			"validate_storage_backend_templates",
			return_value=[],
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"resolve_storage_backend_acceptance_engine",
			return_value="fixture-godot",
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"populate_storage_backend_template_acceptance_project",
			side_effect=primary,
		):
			observed: BaseException | None = None
			try:
				build_gf_ai_developer_kit.run_storage_backend_template_acceptance()
			except BaseException as error:
				observed = error
		self.assertIs(observed, primary)

	def test_storage_backend_acceptance_uses_shared_godot_resolver(self) -> None:
		configured = "D:/fixture/godot.exe"
		mixed_name = "gF_GoDoT_ExEcUtAbLe"
		environment = {
			"PATH": "frozen-storage-path",
			mixed_name: configured,
		}
		real_reader = build_gf_ai_developer_kit.frozen_environment_value

		def read_as_windows(
			source: dict[str, str],
			name: str,
			*,
			platform_name: str | None = None,
		) -> str | None:
			return real_reader(source, name, platform_name="nt")

		with tempfile.TemporaryDirectory() as temporary_directory:
			resolution_cwd = Path(temporary_directory) / "project"
			resolution_cwd.mkdir()
			resolved_path = Path(temporary_directory) / "godot.windows.opt.tools.64.exe"
			resolved_path.write_bytes(b"fixture")
			resolved = str(resolved_path)
			with (
				mock.patch.object(
					build_gf_ai_developer_kit,
					"frozen_environment_value",
					side_effect=read_as_windows,
				),
				mock.patch.object(
					build_gf_ai_developer_kit,
					"resolve_godot_executable",
					return_value=resolved,
				) as resolve_godot,
			):
				engine = (
					build_gf_ai_developer_kit
					.resolve_storage_backend_acceptance_engine(
						environment=environment,
						cwd=resolution_cwd,
					)
				)

		self.assertEqual(engine, resolved)
		resolve_godot.assert_called_once()
		self.assertEqual(resolve_godot.call_args.args, (configured,))
		self.assertIs(resolve_godot.call_args.kwargs["environment"], environment)
		self.assertEqual(
			resolve_godot.call_args.kwargs["cwd"],
			resolution_cwd,
		)
		self.assertEqual(environment, {
			"PATH": "frozen-storage-path",
			mixed_name: configured,
		})

	def test_storage_backend_acceptance_binds_relative_engine_to_project_cwd(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			project_root = root / "project"
			engine_root = project_root / "engine"
			path_root = root / "path"
			engine_root.mkdir(parents=True)
			path_root.mkdir()
			project_engine = engine_root / "godot.exe"
			path_engine = path_root / "godot.exe"
			for executable in (project_engine, path_engine):
				executable.write_bytes(b"fixture")
				executable.chmod(0o700)

			engine = (
				build_gf_ai_developer_kit
				.resolve_storage_backend_acceptance_engine(
					environment={
						"PATH": str(path_root),
						build_gf_ai_developer_kit.GODOT_EXECUTABLE_ENV_VAR:
						"engine/godot.exe",
					},
					cwd=project_root,
				)
			)

			self.assertEqual(Path(engine), project_engine.resolve())

	def test_storage_acceptance_public_entry_creates_cwd_before_relative_resolution(
		self,
	) -> None:
		lifecycle_payload = {
			"schema_version": 1,
			"ok": True,
			"baseline_available": True,
			"warning_tracking_available": True,
			"unhandled_warning_count": 0,
			"orphan_count": 0,
			"warnings": [],
			"orphans": [],
			"details_truncated": False,
			"configuration_error": "",
		}
		gut_output = "\n".join((
			"Passing Tests 8",
			"---- All tests passed! ----",
			"GF_TEST_LIFECYCLE_GATE="
			+ json.dumps(lifecycle_payload, separators=(",", ":")),
		))
		with tempfile.TemporaryDirectory() as temporary_directory:
			session_root = Path(temporary_directory) / "session"
			session_root.mkdir()
			engine_root = session_root / "engine"
			engine_root.mkdir()
			engine = engine_root / "godot.exe"
			engine.write_bytes(b"fixture")
			engine.chmod(0o700)
			project_root = session_root / "project"
			cleanup_state = {"permitted": True}
			events: list[str] = []
			resolved_environment: dict[str, str] | None = None
			active_binding: object | None = None
			real_resolver = (
				build_gf_ai_developer_kit
				.resolve_storage_backend_acceptance_engine
			)

			@contextlib.contextmanager
			def fixed_temporary_root(
				*,
				prefix: str,
			) -> Any:
				del prefix
				yield session_root, cleanup_state

			def resolve_engine(
				*,
				environment: dict[str, str],
				cwd: Path,
			) -> str:
				nonlocal active_binding, resolved_environment
				self.assertEqual(cwd, project_root)
				self.assertTrue(cwd.is_dir())
				self.assertEqual(list(cwd.iterdir()), [])
				active_binding = (
					build_gf_ai_developer_kit
					._registered_owned_binding_for(session_root)
				)
				self.assertIsNotNone(active_binding)
				events.append("resolve")
				resolved_environment = environment
				return real_resolver(environment=environment, cwd=cwd)

			def populate_project(cwd: Path, *, owner_root: Path) -> None:
				self.assertEqual(cwd, project_root)
				self.assertEqual(owner_root, session_root)
				self.assertTrue(cwd.is_dir())
				self.assertEqual(list(cwd.iterdir()), [])
				self.assertIs(
					build_gf_ai_developer_kit
					._registered_owned_binding_for(session_root),
					active_binding,
				)
				events.append("populate")

			def run_process(
				command: list[str],
				*,
				cwd: Path,
				environment: dict[str, str],
				cleanup_state: dict[str, bool],
			) -> build_gf_ai_developer_kit.SupervisedProcessResult:
				self.assertEqual(cwd, project_root)
				self.assertEqual(command[0], str(engine.resolve()))
				self.assertIs(environment, resolved_environment)
				self.assertIs(cleanup_state, cleanup_state_fixture)
				self.assertIs(
					build_gf_ai_developer_kit
					._registered_owned_binding_for(session_root),
					active_binding,
				)
				phase = "gut" if "-s" in command else "import"
				events.append(phase)
				output = gut_output if phase == "gut" else "fixture import complete"
				log_path = Path(command[command.index("--log-file") + 1])
				log_path.write_text(output, encoding="utf-8")
				return build_gf_ai_developer_kit.SupervisedProcessResult(
					return_code=0,
					stdout=output,
					stderr="",
					timed_out=False,
					duration_seconds=0.01,
					pid=123,
					process_boundary_quiescent=True,
				)

			cleanup_state_fixture = cleanup_state
			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_storage_acceptance_temporary_root",
				side_effect=fixed_temporary_root,
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"validate_storage_backend_templates",
				return_value=[],
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"resolve_storage_backend_acceptance_engine",
				side_effect=resolve_engine,
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"populate_storage_backend_template_acceptance_project",
				side_effect=populate_project,
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"_run_storage_acceptance_process",
				side_effect=run_process,
			):
				acceptance = (
					build_gf_ai_developer_kit
					.run_storage_backend_template_acceptance(
						"../engine/godot.exe"
					)
				)

		self.assertTrue(acceptance["ok"], acceptance)
		self.assertEqual(events, ["resolve", "populate", "import", "gut"])
		self.assertIsNone(
			build_gf_ai_developer_kit._registered_owned_binding_for(session_root)
		)

	def test_storage_acceptance_population_rejects_nonempty_project_root(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			session_root = Path(temporary_directory)
			project_root = session_root / "project"
			project_root.mkdir()
			marker = project_root / "existing.txt"
			with build_gf_ai_developer_kit._private_owned_root(session_root):
				build_gf_ai_developer_kit._ensure_owned_directory_tree(
					session_root,
					project_root,
				)
				marker.write_text("owned", encoding="utf-8")
				with self.assertRaisesRegex(
					FileExistsError,
					"existing empty directory",
				):
					(
						build_gf_ai_developer_kit
						.populate_storage_backend_template_acceptance_project(
							project_root,
							owner_root=session_root,
						)
					)
			self.assertEqual(marker.read_text(encoding="utf-8"), "owned")

	def test_storage_acceptance_public_entry_rejects_nonempty_cwd_before_resolution(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			session_root = Path(temporary_directory) / "session"
			session_root.mkdir()
			project_root = session_root / "project"
			project_root.mkdir()
			marker = project_root / "existing.txt"
			marker.write_text("owned", encoding="utf-8")
			cleanup_state = {"permitted": True}

			@contextlib.contextmanager
			def fixed_temporary_root(*, prefix: str) -> Any:
				del prefix
				yield session_root, cleanup_state

			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_storage_acceptance_temporary_root",
				side_effect=fixed_temporary_root,
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"validate_storage_backend_templates",
				return_value=[],
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"resolve_storage_backend_acceptance_engine",
			) as resolver, mock.patch.object(
				build_gf_ai_developer_kit,
				"populate_storage_backend_template_acceptance_project",
			) as populate, mock.patch.object(
				build_gf_ai_developer_kit,
				"_run_storage_acceptance_process",
			) as process:
				report = (
					build_gf_ai_developer_kit
					.run_storage_backend_template_acceptance("missing-godot")
				)
				marker_text = marker.read_text(encoding="utf-8")

		self.assertFalse(report["ok"])
		self.assertEqual(report["phase"], "environment")
		resolver.assert_not_called()
		populate.assert_not_called()
		process.assert_not_called()
		self.assertEqual(marker_text, "owned")

	def test_storage_acceptance_revalidates_empty_cwd_before_unresolved_return(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			session_root = Path(temporary_directory) / "session"
			session_root.mkdir()
			project_root = session_root / "project"
			cleanup_state = {"permitted": True}
			marker = project_root / "resolver-created.txt"

			@contextlib.contextmanager
			def fixed_temporary_root(*, prefix: str) -> Any:
				del prefix
				yield session_root, cleanup_state

			def mutate_then_miss(
				*,
				environment: dict[str, str],
				cwd: Path,
			) -> str:
				del environment
				self.assertEqual(cwd, project_root)
				marker.write_text("late", encoding="utf-8")
				return ""

			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_storage_acceptance_temporary_root",
				side_effect=fixed_temporary_root,
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"validate_storage_backend_templates",
				return_value=[],
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"resolve_storage_backend_acceptance_engine",
				side_effect=mutate_then_miss,
			) as resolver, mock.patch.object(
				build_gf_ai_developer_kit,
				"populate_storage_backend_template_acceptance_project",
			) as populate, mock.patch.object(
				build_gf_ai_developer_kit,
				"_run_storage_acceptance_process",
			) as process:
				report = (
					build_gf_ai_developer_kit
					.run_storage_backend_template_acceptance("missing-godot")
				)
				marker_text = marker.read_text(encoding="utf-8")

		self.assertFalse(report["ok"])
		self.assertEqual(report["phase"], "environment")
		resolver.assert_called_once()
		populate.assert_not_called()
		process.assert_not_called()
		self.assertEqual(marker_text, "late")

	def test_storage_acceptance_private_environment_identity_drift_starts_nothing(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			session_root = Path(temporary_directory) / "session"
			session_root.mkdir()
			cleanup_state = {"permitted": True}
			replacement_outcome: list[str] = []

			@contextlib.contextmanager
			def fixed_temporary_root(*, prefix: str) -> Any:
				del prefix
				yield session_root, cleanup_state

			def replace_private_directory(
				*,
				environment: dict[str, str],
				cwd: Path,
			) -> str:
				del cwd
				active_name = (
					"APPDATA"
					if os.name == "nt"
					else "HOME"
					if sys.platform == "darwin"
					else "XDG_DATA_HOME"
				)
				private_path = Path(environment[active_name])
				displaced = private_path.with_name(private_path.name + "-old")
				try:
					private_path.rename(displaced)
				except OSError as error:
					replacement_outcome.append("blocked")
					raise ValueError(
						"Pinned private environment directory replacement was blocked."
					) from error
				private_path.mkdir()
				replacement_outcome.append("replaced")
				return str(session_root / "fixture-godot")

			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_storage_acceptance_temporary_root",
				side_effect=fixed_temporary_root,
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"validate_storage_backend_templates",
				return_value=[],
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"resolve_storage_backend_acceptance_engine",
				side_effect=replace_private_directory,
			), mock.patch.object(
				build_gf_ai_developer_kit,
				"populate_storage_backend_template_acceptance_project",
			) as populate, mock.patch.object(
				build_gf_ai_developer_kit,
				"_run_storage_acceptance_process",
			) as process:
				report = (
					build_gf_ai_developer_kit
					.run_storage_backend_template_acceptance("fixture-godot")
				)

		self.assertFalse(report["ok"])
		self.assertEqual(report["phase"], "environment")
		self.assertEqual(len(replacement_outcome), 1)
		populate.assert_not_called()
		process.assert_not_called()
		if replacement_outcome == ["replaced"]:
			self.assertFalse(cleanup_state["permitted"])

	def test_storage_acceptance_population_does_not_create_unpinned_project(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			session_root = Path(temporary_directory)
			project_root = session_root / "project"
			with build_gf_ai_developer_kit._private_owned_root(session_root):
				with self.assertRaisesRegex(
					ValueError,
					"created and pinned",
				):
					(
						build_gf_ai_developer_kit
						.populate_storage_backend_template_acceptance_project(
							project_root,
							owner_root=session_root,
						)
					)
			self.assertFalse(project_root.exists())

	def test_storage_backend_acceptance_skips_unresolved_bare_candidate(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			resolution_cwd = Path(temporary_directory) / "project"
			resolution_cwd.mkdir()
			resolved_path = Path(temporary_directory) / "godot4"
			resolved_path.write_bytes(b"fixture")
			resolution_error = (
				build_gf_ai_developer_kit.GodotExecutableResolutionError(
					"fixture unresolved"
				)
			)
			with mock.patch.object(
				build_gf_ai_developer_kit,
				"resolve_godot_executable",
				side_effect=(resolution_error, str(resolved_path)),
			) as resolve_godot:
				engine = (
					build_gf_ai_developer_kit
					.resolve_storage_backend_acceptance_engine(
						environment={},
						cwd=resolution_cwd,
					)
				)

		self.assertEqual(engine, str(resolved_path))
		self.assertEqual(
			[call.args[0] for call in resolve_godot.call_args_list],
			["godot", "godot4"],
		)

	def test_storage_acceptance_reuses_one_invocation_environment(self) -> None:
		explicit_engine = self.project_root / "explicit-godot.exe"
		environment_engine = self.project_root / "environment-godot.exe"
		for executable in (explicit_engine, environment_engine):
			executable.write_bytes(b"fixture")
			executable.chmod(0o700)
		real_resolver = build_gf_ai_developer_kit.resolve_godot_executable
		real_setter = build_gf_ai_developer_kit.set_owned_environment_value
		real_remover = build_gf_ai_developer_kit.remove_owned_environment_value
		resolved_candidate = ""
		resolved_environment: dict[str, str] | None = None
		resolved_cwd: Path | None = None
		mixed_name = "gF_GoDoT_ExEcUtAbLe"
		mixed_user_home = "gOdOt_UsEr_HoMe"
		if os.name == "nt":
			isolated_names = (
				"APPDATA",
				"LOCALAPPDATA",
				"TMPDIR",
				"TEMP",
				"TMP",
				"PYTHONUTF8",
			)
		elif sys.platform == "darwin":
			isolated_names = (
				"HOME",
				"TMPDIR",
				"TEMP",
				"TMP",
				"PYTHONUTF8",
			)
		else:
			isolated_names = (
				"HOME",
				"XDG_DATA_HOME",
				"XDG_CONFIG_HOME",
				"XDG_CACHE_HOME",
				"TMPDIR",
				"TEMP",
				"TMP",
				"PYTHONUTF8",
			)
		ambient_environment = {
			"PATH": "frozen-storage-path",
			"FROZEN_MARKER": "captured",
			mixed_name: str(environment_engine),
			mixed_user_home: "ambient-user-home",
		}
		for isolated_name in isolated_names:
			ambient_environment[isolated_name.swapcase()] = "ambient-private-value"

		def resolve_candidate(
			configured: str,
			*,
			environment: dict[str, str],
			cwd: Path,
		) -> str:
			nonlocal resolved_candidate, resolved_environment, resolved_cwd
			resolved_candidate = configured
			resolved_environment = environment
			resolved_cwd = cwd
			build_gf_ai_developer_kit.os.environ["AMBIENT_ONLY"] = "late-mutation"
			return real_resolver(
				configured,
				environment=environment,
				cwd=cwd,
			)

		def set_as_windows(
			environment: dict[str, str],
			name: str,
			value: str,
			*,
			platform_name: str | None = None,
		) -> None:
			real_setter(
				environment,
				name,
				value,
				platform_name="nt",
			)

		def remove_as_windows(
			environment: dict[str, str],
			name: str,
			*,
			platform_name: str | None = None,
		) -> None:
			real_remover(
				environment,
				name,
				platform_name="nt",
			)

		with mock.patch.object(
			build_gf_ai_developer_kit.os,
			"environ",
			ambient_environment,
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"validate_storage_backend_templates",
			return_value=[],
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"resolve_godot_executable",
			side_effect=resolve_candidate,
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"set_owned_environment_value",
			side_effect=set_as_windows,
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"remove_owned_environment_value",
			side_effect=remove_as_windows,
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"populate_storage_backend_template_acceptance_project",
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"_run_storage_acceptance_process",
			side_effect=FileNotFoundError("fixture stop after environment capture"),
		) as process_runner:
			acceptance = (
				build_gf_ai_developer_kit
				.run_storage_backend_template_acceptance(str(explicit_engine))
			)

		self.assertFalse(acceptance["ok"])
		self.assertEqual(acceptance["phase"], "environment")
		self.assertIsNotNone(resolved_environment)
		self.assertIsNotNone(resolved_cwd)
		assert resolved_environment is not None
		assert resolved_cwd is not None
		self.assertEqual(resolved_candidate, str(explicit_engine))
		self.assertEqual(resolved_environment["PATH"], "frozen-storage-path")
		self.assertEqual(resolved_environment["FROZEN_MARKER"], "captured")
		self.assertEqual(
			resolved_environment[
				build_gf_ai_developer_kit.GODOT_EXECUTABLE_ENV_VAR
			],
			str(explicit_engine),
		)
		self.assertEqual(
			[
				key
				for key in resolved_environment
				if key.casefold()
				== build_gf_ai_developer_kit.GODOT_EXECUTABLE_ENV_VAR.casefold()
			],
			[build_gf_ai_developer_kit.GODOT_EXECUTABLE_ENV_VAR],
		)
		self.assertFalse(any(
			key.casefold() == "GODOT_USER_HOME".casefold()
			for key in resolved_environment
		))
		for isolated_name in isolated_names:
			self.assertEqual(
				[
					key
					for key in resolved_environment
					if key.casefold() == isolated_name.casefold()
				],
				[isolated_name],
			)
			if isolated_name != "PYTHONUTF8":
				self.assertTrue(
					Path(resolved_environment[isolated_name]).is_relative_to(
						resolved_cwd.parent
					),
				)
		self.assertNotIn("AMBIENT_ONLY", resolved_environment)
		process_environment = process_runner.call_args.kwargs["environment"]
		process_cwd = process_runner.call_args.kwargs["cwd"]
		process_command = process_runner.call_args.args[0]
		self.assertIs(process_environment, resolved_environment)
		self.assertEqual(process_cwd, resolved_cwd)
		self.assertEqual(process_command[0], str(explicit_engine.resolve()))
		self.assertEqual(process_environment["PATH"], "frozen-storage-path")
		self.assertEqual(process_environment["FROZEN_MARKER"], "captured")
		self.assertNotIn("AMBIENT_ONLY", process_environment)

	def test_storage_acceptance_scrubs_stale_observation_authority(self) -> None:
		explicit_engine = self.project_root / "explicit-observation-godot.exe"
		explicit_engine.write_bytes(b"fixture")
		explicit_engine.chmod(0o700)
		nonce_name, path_name = (
			build_gf_ai_developer_kit
			._STORAGE_ACCEPTANCE_OBSERVATION_ENVIRONMENT_NAMES
		)
		ambient_environment = {
			"PATH": "frozen-storage-path",
			nonce_name: "canonical-stale-nonce",
			"gF_gUt_ShArD_oBsErVaTiOn_NoNcE": "mixed-stale-nonce",
			path_name: "canonical-stale-path",
			"gF_gUt_ShArD_oBsErVaTiOn_PaTh": "mixed-stale-path",
		}
		ambient_snapshot = dict(ambient_environment)
		real_setter = build_gf_ai_developer_kit.set_owned_environment_value
		real_remover = build_gf_ai_developer_kit.remove_owned_environment_value
		process_environments: list[dict[str, str]] = []

		def set_as_windows(
			environment: dict[str, str],
			name: str,
			value: str,
			*,
			platform_name: str | None = None,
		) -> None:
			real_setter(environment, name, value, platform_name="nt")

		def remove_as_windows(
			environment: dict[str, str],
			name: str,
			*,
			platform_name: str | None = None,
		) -> None:
			real_remover(environment, name, platform_name="nt")

		lifecycle_payload = {
			"schema_version": 1,
			"ok": True,
			"baseline_available": True,
			"warning_tracking_available": True,
			"unhandled_warning_count": 0,
			"orphan_count": 0,
			"warnings": [],
			"orphans": [],
			"details_truncated": False,
			"configuration_error": "",
		}
		gut_output = "\n".join((
			"Passing Tests 8",
			"---- All tests passed! ----",
			"GF_TEST_LIFECYCLE_GATE="
			+ json.dumps(lifecycle_payload, separators=(",", ":")),
		))

		def run_process(
			command: list[str],
			*,
			cwd: Path,
			environment: dict[str, str],
			cleanup_state: dict[str, bool],
		) -> build_gf_ai_developer_kit.SupervisedProcessResult:
			del cwd, cleanup_state
			process_environments.append(environment)
			output = gut_output if "-s" in command else "fixture import complete"
			log_path = Path(command[command.index("--log-file") + 1])
			log_path.write_text(output, encoding="utf-8")
			return build_gf_ai_developer_kit.SupervisedProcessResult(
				return_code=0,
				stdout=output,
				stderr="",
				timed_out=False,
				duration_seconds=0.01,
				pid=123,
				process_boundary_quiescent=True,
			)

		with mock.patch.object(
			build_gf_ai_developer_kit.os,
			"environ",
			ambient_environment,
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"validate_storage_backend_templates",
			return_value=[],
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"resolve_godot_executable",
			return_value=str(explicit_engine.resolve()),
		) as resolve_godot, mock.patch.object(
			build_gf_ai_developer_kit,
			"set_owned_environment_value",
			side_effect=set_as_windows,
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"remove_owned_environment_value",
			side_effect=remove_as_windows,
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"populate_storage_backend_template_acceptance_project",
		), mock.patch.object(
			build_gf_ai_developer_kit,
			"_run_storage_acceptance_process",
			side_effect=run_process,
		):
			acceptance = (
				build_gf_ai_developer_kit
				.run_storage_backend_template_acceptance(str(explicit_engine))
			)

		self.assertTrue(acceptance["ok"], acceptance)
		self.assertEqual(len(process_environments), 2)
		resolver_environment = resolve_godot.call_args.kwargs["environment"]
		self.assertTrue(all(
			environment is resolver_environment
			for environment in process_environments
		))
		for environment in (resolver_environment, *process_environments):
			for owned_name in (nonce_name, path_name):
				self.assertFalse(any(
					key.casefold() == owned_name.casefold()
					for key in environment
				))
		self.assertEqual(ambient_environment, ambient_snapshot)

	def test_storage_backend_acceptance_has_an_explicit_cli_action(self) -> None:
		expected = {
			"ok": True,
			"phase": "complete",
			"passing_tests": 8,
			"lifecycle_ok": True,
		}
		with (
			mock.patch.object(build_gf_ai_developer_kit, "configure_stdio"),
			mock.patch.object(
				build_gf_ai_developer_kit,
				"run_storage_backend_template_acceptance",
				return_value=expected,
			) as acceptance,
			mock.patch.object(
				build_gf_ai_developer_kit,
				"print_result",
			) as print_result,
		):
			exit_code = build_gf_ai_developer_kit.main([
				"--storage-backend-acceptance",
				"--json",
			])

		self.assertEqual(exit_code, 0)
		acceptance.assert_called_once_with()
		print_result.assert_called_once_with(expected, True)

	def test_storage_acceptance_lifecycle_marker_is_closed_and_leak_free(
		self,
	) -> None:
		marker = {
			"schema_version": 1,
			"ok": True,
			"baseline_available": True,
			"warning_tracking_available": True,
			"unhandled_warning_count": 0,
			"orphan_count": 0,
			"warnings": [],
			"orphans": [],
			"details_truncated": False,
			"configuration_error": "",
		}

		def encode(payload: object) -> str:
			return (
				"GF_TEST_LIFECYCLE_GATE="
				+ json.dumps(payload, separators=(",", ":"))
			)

		clean_output = encode(marker)
		self.assertTrue(
			build_gf_ai_developer_kit
			._storage_acceptance_lifecycle_ok(clean_output)
		)
		malformed_markers = [
			{**marker, "unexpected": "field"},
			{**marker, "schema_version": True},
			{**marker, "unhandled_warning_count": False},
			{**marker, "details_truncated": 0},
			{**marker, "ok": False},
			{**marker, "warnings": [{}]},
		]
		for malformed in malformed_markers:
			self.assertFalse(
				build_gf_ai_developer_kit
				._storage_acceptance_lifecycle_ok(encode(malformed)),
				malformed,
			)
		for exit_leak in (
			"WARNING: ObjectDB instances leaked at exit.",
			"ERROR: 1 RID allocations of type 'Dummy' were leaked at exit.",
			"ERROR: 1 resource still in use at exit.",
		):
			self.assertFalse(
				build_gf_ai_developer_kit
				._storage_acceptance_lifecycle_ok(
					f"{clean_output}\n{exit_leak}"
				),
				exit_leak,
			)

	def test_storage_backend_template_validation_fails_closed(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-template-validation-"
		) as temporary:
			copied_template_root = Path(temporary) / "storage"
			shutil.copytree(
				build_gf_ai_developer_kit.STORAGE_BACKEND_TEMPLATE_ROOT,
				copied_template_root,
			)
			contract_test_path = (
				copied_template_root / "storage_backend_contract_test.gd.txt"
			)
			contract_test_path.write_text(
				"extends GutTest\n\nfunc test_placeholder() -> void:\n\tfail_test(\"todo\")\n",
				encoding="utf-8",
			)

			issues = build_gf_ai_developer_kit.validate_storage_backend_templates(
				copied_template_root
			)

			self.assertTrue(
				any(
					"missing required contract text" in issue
					for issue in issues
				),
				issues,
			)
			self.assertTrue(
				any(
					"without a placeholder sentinel" in issue
					for issue in issues
				),
				issues,
			)

	def test_storage_backend_template_validation_rejects_linked_source(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-template-link-"
		) as temporary:
			temporary_root = Path(temporary)
			copied_template_root = temporary_root / "storage"
			shutil.copytree(
				build_gf_ai_developer_kit.STORAGE_BACKEND_TEMPLATE_ROOT,
				copied_template_root,
			)
			outside = temporary_root / "outside.txt"
			outside.write_text("outside", encoding="utf-8")
			linked_template = copied_template_root / "storage_backend.gd.txt"
			linked_template.unlink()
			try:
				os.symlink(outside, linked_template)
			except OSError as exc:
				self.skipTest(f"Symbolic links are unavailable: {type(exc).__name__}")

			issues = build_gf_ai_developer_kit.validate_storage_backend_templates(
				copied_template_root
			)

			self.assertTrue(
				any("owned-file boundary" in issue for issue in issues),
				issues,
			)

	def test_storage_backend_template_validation_rejects_linked_parent(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-template-parent-link-"
		) as temporary:
			temporary_root = Path(temporary)
			outside_root = temporary_root / "outside-storage"
			shutil.copytree(
				build_gf_ai_developer_kit.STORAGE_BACKEND_TEMPLATE_ROOT,
				outside_root,
			)
			linked_root = temporary_root / "linked-storage"
			try:
				create_directory_link_fixture(outside_root, linked_root)
			except OSError as exc:
				self.skipTest(
					"Directory link fixtures are unavailable: "
					f"{type(exc).__name__}"
				)
			try:
				issues = (
					build_gf_ai_developer_kit
					.validate_storage_backend_templates(linked_root)
				)
			finally:
				if os.path.lexists(linked_root):
					if os.name == "nt":
						linked_root.rmdir()
					else:
						linked_root.unlink()

			self.assertTrue(
				any("owned-file boundary" in issue for issue in issues),
				issues,
			)

	def test_storage_backend_template_validation_redacts_unexpected_names(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-template-name-redaction-"
		) as temporary:
			template_root = Path(temporary) / "storage"
			shutil.copytree(
				build_gf_ai_developer_kit.STORAGE_BACKEND_TEMPLATE_ROOT,
				template_root,
			)
			synthetic_secret = "ghp_" + "Ab9" * 16
			(template_root / f"api_key={synthetic_secret}.txt").write_text(
				"ordinary",
				encoding="utf-8",
			)

			issues = build_gf_ai_developer_kit.validate_storage_backend_templates(
				template_root
			)
			rendered = json.dumps(issues, ensure_ascii=False)

			self.assertIn(
				"Storage backend template has unexpected files (count=1).",
				issues,
			)
			self.assertNotIn(synthetic_secret, rendered)

	def test_storage_owned_read_rejects_open_time_replacement(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-template-read-race-"
		) as temporary:
			owner_root = Path(temporary)
			source = owner_root / "source.txt"
			replacement = owner_root / "replacement.txt"
			source.write_bytes(b"safe-source")
			replacement.write_bytes(b"other-source")
			real_open = os.open
			replaced = False

			def replace_before_open(
				path: str | bytes | os.PathLike[str] | os.PathLike[bytes],
				flags: int,
				mode: int = 0o777,
			) -> int:
				nonlocal replaced
				if not replaced and Path(path) == source:
					replaced = True
					os.replace(replacement, source)
				return real_open(path, flags, mode)

			with mock.patch.object(
				build_gf_ai_developer_kit.os,
				"open",
				side_effect=replace_before_open,
			):
				with self.assertRaisesRegex(ValueError, "identity changed"):
					build_gf_ai_developer_kit._read_owned_bytes(
						source,
						owner_root,
						1024,
					)

	def test_storage_owned_read_rejects_parent_identity_drift(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-template-parent-race-"
		) as temporary:
			owner_root = Path(temporary)
			source = owner_root / "source.txt"
			race_sentinel = "synthetic-parent-race-value"
			source.write_text(race_sentinel, encoding="utf-8")
			real_snapshot = (
				build_gf_ai_developer_kit
				._snapshot_owned_directory_chain
			)
			snapshot_count = 0

			def drift_after_open(
				root: Path,
				directory: Path,
			) -> tuple[tuple[Path, os.stat_result], ...]:
				nonlocal snapshot_count
				snapshot_count += 1
				snapshot = real_snapshot(root, directory)
				if snapshot_count < 3:
					return snapshot
				parent_path, parent_stat = snapshot[-1]
				drifted_stat = mock.Mock(
					st_dev=parent_stat.st_dev,
					st_ino=parent_stat.st_ino + 1,
					st_mode=parent_stat.st_mode,
					st_file_attributes=int(
						getattr(parent_stat, "st_file_attributes", 0)
					),
				)
				return (*snapshot[:-1], (parent_path, drifted_stat))

			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_snapshot_owned_directory_chain",
				side_effect=drift_after_open,
			):
				with self.assertRaises(ValueError) as raised:
					build_gf_ai_developer_kit._read_owned_bytes(
						source,
						owner_root,
						1024,
					)

			self.assertFalse(
				race_sentinel in str(raised.exception),
				"Owned-read failure disclosed synthetic fixture content.",
			)

	def test_storage_owned_copy_uses_exclusive_target_creation(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-template-copy-race-"
		) as temporary:
			temporary_root = Path(temporary)
			source_root = temporary_root / "source"
			target_root = temporary_root / "target"
			source_root.mkdir()
			target_root.mkdir()
			source = source_root / "source.txt"
			target = target_root / "target.txt"
			source.write_bytes(b"ordinary")
			target.write_bytes(b"occupied")

			with build_gf_ai_developer_kit._private_owned_root(temporary_root):
				with self.assertRaises(FileExistsError):
					build_gf_ai_developer_kit._copy_owned_regular_file(
						source,
						target,
						source_root,
						1024,
						target_root,
					)
			self.assertEqual(target.read_bytes(), b"occupied")

	def test_private_owned_root_does_not_dispatch_hostile_traceback(self) -> None:
		class HostileInterrupt(KeyboardInterrupt):
			@property
			def __traceback__(self) -> object:
				return object()

		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-private-root-control-"
		) as temporary:
			private_root = Path(temporary)
			primary = HostileInterrupt("fixture hostile traceback")
			observed: BaseException | None = None
			try:
				with build_gf_ai_developer_kit._private_owned_root(private_root):
					raise primary
			except BaseException as error:
				observed = error
			self.assertIs(observed, primary)
			self.assertNotIn(
				Path(os.path.abspath(private_root)),
				build_gf_ai_developer_kit._PRIVATE_OWNED_ROOTS,
			)

	def test_private_owned_root_registration_close_failure_retains_binding(
		self,
	) -> None:
		primary = KeyboardInterrupt("fixture post-registration interruption")
		cleanup_error = OSError("fixture binding close failure")

		class StoreThenRaise(dict[Path, object]):
			def __setitem__(self, key: Path, value: object) -> None:
				super().__setitem__(key, value)
				raise primary

		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-private-registration-"
		) as temporary:
			private_root = Path(temporary)
			absolute_root = Path(os.path.abspath(private_root))
			registry = StoreThenRaise()
			real_close = build_gf_ai_developer_kit._OwnedRootBinding.close

			def close_then_fail(binding: object) -> None:
				real_close(binding)  # type: ignore[arg-type]
				raise cleanup_error

			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_PRIVATE_OWNED_ROOTS",
				registry,
			), mock.patch.object(
				build_gf_ai_developer_kit._OwnedRootBinding,
				"close",
				autospec=True,
				side_effect=close_then_fail,
			):
				with self.assertRaises(KeyboardInterrupt) as raised:
					with build_gf_ai_developer_kit._private_owned_root(private_root):
						self.fail("Registration interruption must prevent entry.")

			self.assertIs(raised.exception, primary)
			self.assertIn(absolute_root, registry)
			self.assertTrue(primary.cleanup_debt)
			self.assertFalse(primary.process_boundary_quiescent)
			self.assertEqual(primary.preserved_paths, (absolute_root,))
			self.assertIs(primary.cleanup_error, cleanup_error)

	def test_owned_root_binding_close_failure_is_sticky(self) -> None:
		binding = object.__new__(build_gf_ai_developer_kit._OwnedRootBinding)
		binding.root = Path("fixture-owned-root")
		binding._closed = False
		binding._close_error = None
		binding._root_chain = ()
		binding._posix_directories = {(): 987654}
		binding._windows_directories = {}
		cleanup_error = OSError("fixture descriptor close failure")

		with mock.patch.object(
			build_gf_ai_developer_kit.os,
			"close",
			side_effect=cleanup_error,
		) as close_descriptor:
			with self.assertRaises(OSError) as first:
				binding.close()
			with self.assertRaises(OSError) as second:
				binding.close()

		self.assertIs(first.exception, cleanup_error)
		self.assertIs(second.exception, cleanup_error)
		self.assertEqual(close_descriptor.call_count, 1)
		self.assertFalse(binding._closed)
		self.assertIs(binding._close_error, cleanup_error)
		self.assertEqual(binding._posix_directories, {(): 987654})

	def test_owned_root_binding_does_not_retry_ambiguous_closed_descriptor(
		self,
	) -> None:
		interruption = KeyboardInterrupt("fixture post-close interruption")

		class InterruptingMapping(dict[tuple[str, ...], int]):
			def pop(
				self,
				key: tuple[str, ...],
				default: object = None,
			) -> int:
				raise interruption

		binding = object.__new__(build_gf_ai_developer_kit._OwnedRootBinding)
		binding.root = Path("fixture-owned-root")
		binding._closed = False
		binding._close_error = None
		binding._root_chain = ()
		binding._posix_directories = InterruptingMapping({(): 987654})
		binding._windows_directories = {}

		with mock.patch.object(
			build_gf_ai_developer_kit.os,
			"close",
		) as close_descriptor:
			with self.assertRaises(KeyboardInterrupt) as first:
				binding.close()
			with self.assertRaises(KeyboardInterrupt) as second:
				binding.close()

		self.assertIs(first.exception, interruption)
		self.assertIs(second.exception, interruption)
		self.assertIs(binding._close_error, interruption)
		self.assertEqual(close_descriptor.call_count, 1)
		self.assertEqual(binding._posix_directories, {(): 987654})

	def test_owned_root_binding_exit_preserves_control_and_debt(self) -> None:
		binding = object.__new__(build_gf_ai_developer_kit._OwnedRootBinding)
		binding.root = Path("fixture-owned-root")
		binding._closed = False
		binding._close_error = None
		binding._root_chain = ()
		binding._posix_directories = {(): 987654}
		binding._windows_directories = {}
		primary = KeyboardInterrupt("fixture body interruption")
		cleanup_error = OSError("fixture descriptor close failure")

		observed: BaseException | None = None
		with mock.patch.object(
			build_gf_ai_developer_kit.os,
			"close",
			side_effect=cleanup_error,
		):
			try:
				with binding:
					raise primary
			except BaseException as error:
				observed = error

		self.assertIs(observed, primary)
		self.assertTrue(primary.cleanup_debt)
		self.assertFalse(primary.process_boundary_quiescent)
		self.assertEqual(primary.preserved_paths, (binding.root,))
		self.assertIs(primary.cleanup_error, cleanup_error)

	@unittest.skipUnless(os.name == "nt", "Windows CloseHandle is unavailable.")
	def test_owned_root_binding_windows_close_failure_is_sticky(self) -> None:
		class CloseHandle:
			argtypes: object = None
			restype: object = None

			def __init__(self) -> None:
				self.call_count = 0

			def __call__(self, _handle: object) -> int:
				self.call_count += 1
				return 0

		close_handle = CloseHandle()
		kernel32 = mock.Mock(CloseHandle=close_handle)
		binding = object.__new__(build_gf_ai_developer_kit._OwnedRootBinding)
		binding.root = Path("fixture-owned-root")
		binding._closed = False
		binding._close_error = None
		binding._root_chain = ()
		binding._posix_directories = {}
		binding._windows_directories = {"fixture-owned-root": 987654}

		with mock.patch("ctypes.WinDLL", return_value=kernel32), mock.patch(
			"ctypes.get_last_error",
			return_value=6,
		):
			with self.assertRaises(OSError) as first:
				binding.close()
			with self.assertRaises(OSError) as second:
				binding.close()

		self.assertIs(second.exception, first.exception)
		self.assertEqual(close_handle.call_count, 1)
		self.assertFalse(binding._closed)
		self.assertIs(binding._close_error, first.exception)
		self.assertEqual(
			binding._windows_directories,
			{"fixture-owned-root": 987654},
		)

	def test_private_owned_root_close_failure_preserves_control_and_debt(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-private-root-cleanup-"
		) as temporary:
			private_root = Path(temporary)
			primary = KeyboardInterrupt("fixture body interruption")
			cleanup_error = OSError("fixture binding close failure")
			real_close = build_gf_ai_developer_kit._OwnedRootBinding.close

			def close_then_fail(binding: object) -> None:
				real_close(binding)  # type: ignore[arg-type]
				raise cleanup_error

			absolute_root = Path(os.path.abspath(private_root))
			try:
				with mock.patch.object(
					build_gf_ai_developer_kit._OwnedRootBinding,
					"close",
					autospec=True,
					side_effect=close_then_fail,
				):
					observed: BaseException | None = None
					try:
						with build_gf_ai_developer_kit._private_owned_root(private_root):
							raise primary
					except BaseException as error:
						observed = error
				self.assertIn(
					absolute_root,
					build_gf_ai_developer_kit._PRIVATE_OWNED_ROOTS,
				)
			finally:
				build_gf_ai_developer_kit._PRIVATE_OWNED_ROOTS.pop(
					absolute_root,
					None,
				)
			self.assertIs(observed, primary)
			self.assertTrue(primary.cleanup_debt)
			self.assertFalse(primary.process_boundary_quiescent)
			self.assertEqual(primary.preserved_paths, (private_root,))
			self.assertIs(primary.cleanup_error, cleanup_error)

	def test_owned_target_descriptor_does_not_dispatch_hostile_traceback(self) -> None:
		class HostileInterrupt(KeyboardInterrupt):
			@property
			def __traceback__(self) -> object:
				return object()

		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-target-control-"
		) as temporary:
			private_root = Path(temporary)
			target = private_root / "payload.bin"
			primary = HostileInterrupt("fixture hostile traceback")
			observed: BaseException | None = None
			with build_gf_ai_developer_kit._private_owned_root(private_root):
				with mock.patch.object(
					build_gf_ai_developer_kit,
					"_write_all_file_descriptor",
					side_effect=primary,
				):
					try:
						build_gf_ai_developer_kit._write_owned_target_bytes(
							target,
							b"fixture",
							private_root,
						)
					except BaseException as error:
						observed = error
			self.assertIs(observed, primary)

	@unittest.skipUnless(
		build_gf_ai_developer_kit._supports_secure_directory_descriptors(),
		"Secure directory-relative descriptors are unavailable.",
	)
	def test_owned_directory_descriptor_does_not_dispatch_hostile_traceback(
		self,
	) -> None:
		class HostileInterrupt(KeyboardInterrupt):
			@property
			def __traceback__(self) -> object:
				return object()

		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-directory-control-"
		) as temporary:
			private_root = Path(temporary)
			primary = HostileInterrupt("fixture hostile traceback")
			observed: BaseException | None = None
			try:
				with build_gf_ai_developer_kit._open_owned_directory_descriptor(
					private_root,
					private_root,
					create=False,
				):
					raise primary
			except BaseException as error:
				observed = error
			self.assertIs(observed, primary)

	@unittest.skipUnless(
		os.name == "nt",
		"Windows directory HANDLE pinning is platform-specific.",
	)
	def test_storage_owned_target_blocks_or_detects_parent_path_exchange(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-target-parent-drift-"
		) as temporary:
			private_root = Path(temporary)
			target_parent = private_root / "target"
			target_parent.mkdir()
			target = target_parent / "payload.bin"
			moved_parent = private_root / "moved-target"
			synthetic_secret = b"synthetic-target-value-that-must-not-escape"

			with build_gf_ai_developer_kit._private_owned_root(private_root):
				binding = (
					build_gf_ai_developer_kit
					._validated_private_root_for(target_parent)
				)
				binding.ensure_directory(target_parent)
				try:
					os.replace(target_parent, moved_parent)
				except OSError:
					build_gf_ai_developer_kit._write_owned_target_bytes(
						target,
						synthetic_secret,
						private_root,
					)
					self.assertEqual(target.read_bytes(), synthetic_secret)
				else:
					with self.assertRaisesRegex(
						ValueError,
						"identity changed",
					):
						binding.verify()
					with self.assertRaisesRegex(
						ValueError,
						"identity changed",
					):
						build_gf_ai_developer_kit._write_owned_target_bytes(
							target,
							synthetic_secret,
							private_root,
						)
					self.assertFalse(
						(moved_parent / target.name).exists()
					)

	def test_storage_owned_target_rejects_linked_parent(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-target-linked-parent-"
		) as temporary:
			private_root = Path(temporary)
			outside_root = private_root / "outside"
			outside_root.mkdir()
			linked_parent = private_root / "linked"
			try:
				create_directory_link_fixture(outside_root, linked_parent)
			except OSError as exc:
				self.skipTest(
					"Directory link fixtures are unavailable: "
					f"{type(exc).__name__}"
				)
			target = linked_parent / "payload.bin"
			try:
				with build_gf_ai_developer_kit._private_owned_root(private_root):
					with self.assertRaisesRegex(
						ValueError,
						"link or reparse|identity changed|unavailable",
					):
						build_gf_ai_developer_kit._write_owned_target_bytes(
							target,
							b"ordinary",
							private_root,
						)
			finally:
				if os.path.lexists(linked_parent):
					if os.name == "nt":
						linked_parent.rmdir()
					else:
						linked_parent.unlink()
			self.assertFalse((outside_root / "payload.bin").exists())

	def test_storage_owned_target_requires_private_root_without_dir_fd(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-target-private-root-"
		) as temporary:
			private_root = Path(temporary)
			target = private_root / "payload.bin"
			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_supports_secure_directory_descriptors",
				return_value=False,
			):
				with self.assertRaisesRegex(
					ValueError,
					"process-created private root",
				):
					build_gf_ai_developer_kit._write_owned_target_bytes(
						target,
						b"ordinary",
						private_root,
					)
			self.assertFalse(target.exists())

	def test_owned_directory_descriptor_closes_next_fd_when_fstat_fails(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-owned-directory-fstat-"
		) as temporary:
			owner_root = Path(temporary)
			root_metadata = os.lstat(owner_root)

			def controlled_fstat(file_descriptor: int) -> os.stat_result:
				if file_descriptor == 100:
					return root_metadata
				if file_descriptor == 102:
					raise OSError("simulated next-directory fstat failure")
				raise AssertionError(f"Unexpected descriptor: {file_descriptor}")

			with (
				mock.patch.object(
					build_gf_ai_developer_kit,
					"_supports_secure_directory_descriptors",
					return_value=True,
				),
				mock.patch.object(
					build_gf_ai_developer_kit.os,
					"open",
					side_effect=(100, 102),
				),
				mock.patch.object(
					build_gf_ai_developer_kit.os,
					"dup",
					return_value=101,
				),
				mock.patch.object(
					build_gf_ai_developer_kit.os,
					"fstat",
					side_effect=controlled_fstat,
				),
				mock.patch.object(
					build_gf_ai_developer_kit.os,
					"close",
				) as close_descriptor,
			):
				with self.assertRaisesRegex(
					OSError,
					"simulated next-directory fstat failure",
				):
					with (
						build_gf_ai_developer_kit
						._open_owned_directory_descriptor(
							owner_root,
							owner_root / "child",
							create=False,
						)
					):
						self.fail("Descriptor context must not be entered.")

			self.assertEqual(
				close_descriptor.call_args_list,
				[mock.call(102), mock.call(101), mock.call(100)],
			)

	def test_storage_acceptance_failure_does_not_echo_runtime_lines(self) -> None:
		synthetic_secret = "synthetic-provider-value-that-must-not-escape"
		result = build_gf_ai_developer_kit._storage_acceptance_failure(
			"gut",
			1,
			"SCRIPT ERROR: api_key=" + synthetic_secret,
		)

		self.assertFalse(
			synthetic_secret in json.dumps(result, ensure_ascii=False),
			"Storage acceptance failure output disclosed synthetic fixture content.",
		)
		self.assertEqual(
			result["diagnostics"],
			["Storage acceptance reported a script error."],
		)

	def test_storage_acceptance_rejects_missing_and_oversized_logs(self) -> None:
		result = build_gf_ai_developer_kit.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.0,
			pid=1,
		)
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-storage-template-log-"
		) as temporary:
			log_path = Path(temporary) / "acceptance.log"
			with self.assertRaises((OSError, ValueError)):
				build_gf_ai_developer_kit._combined_storage_acceptance_output(
					result,
					log_path,
				)
			log_path.write_bytes(
				b"x"
				* (
					build_gf_ai_developer_kit
					.STORAGE_ACCEPTANCE_LOG_BYTE_LIMIT
					+ 1
				)
			)
			with self.assertRaises(ValueError):
				build_gf_ai_developer_kit._combined_storage_acceptance_output(
					result,
					log_path,
				)

	def test_storage_acceptance_supervisor_bounds_both_output_streams(self) -> None:
		result = build_gf_ai_developer_kit.run_supervised_process(
			[
				sys.executable,
				"-c",
				(
					"import sys; "
					"sys.stdout.write('o' * 4096); "
					"sys.stderr.write('e' * 4096)"
				),
			],
			cwd=ROOT,
			timeout_seconds=30.0,
			environment=dict(os.environ),
			max_stdout_characters=64,
			max_stderr_characters=64,
		)

		self.assertEqual(result.return_code, 0)
		self.assertFalse(result.timed_out)
		self.assertTrue(result.stdout_truncated)
		self.assertTrue(result.stderr_truncated)
		self.assertLessEqual(len(result.stdout), 64)
		self.assertLessEqual(len(result.stderr), 64)

	def test_storage_owned_path_rejects_windows_reparse_attribute(self) -> None:
		fake_stat = mock.Mock(
			st_mode=0o100644,
			st_file_attributes=0x400,
		)
		with mock.patch.object(
			build_gf_ai_developer_kit.os,
			"lstat",
			return_value=fake_stat,
		):
			self.assertTrue(
				build_gf_ai_developer_kit._path_is_link_or_reparse(
					Path("synthetic")
				)
			)

	def test_platform_adapter_template_calls_accept_structural_whitespace(self) -> None:
		methods_by_template = {
			"platform_adapter.gd.txt": ("_release_request", "_succeed_request"),
			"lobby_backend.gd.txt": ("_release_operation", "_succeed_operation"),
		}
		for separator in ("\n\t\t\t", "\n\t\t\t# First argument remains the operation handle.\n\t\t\t"):
			with self.subTest(separator=separator), tempfile.TemporaryDirectory(prefix="gf-ai-template-call-layout-") as temporary:
				copied_root = Path(temporary) / "platform"
				shutil.copytree(build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT, copied_root)
				for relative_path, methods in methods_by_template.items():
					path = copied_root / relative_path
					text = path.read_text(encoding="utf-8")
					for method in methods:
						text = re.sub(rf"\b{method}\s*\(\s*handle\b", method + " (" + separator + "handle", text)
					path.write_text(text, encoding="utf-8")
				self.assertEqual(build_gf_ai_developer_kit.validate_platform_adapter_templates(copied_root), [])

	def test_platform_adapter_template_calls_reject_decoys_and_incomplete_handle_arguments(self) -> None:
		methods_by_template = {
			"platform_adapter.gd.txt": ("_release_request", "_succeed_request"),
			"lobby_backend.gd.txt": ("_release_operation", "_succeed_operation"),
		}
		for relative_path, methods in methods_by_template.items():
			for method in methods:
				for decoy in (
					f"# {method}(handle)\n",
					f'var decoy = "{method}(handle)"\n',
					f"{method}(handle_suffix)\n",
					f"{method}(handle.member)\n",
					f"{method}(handle + other)\n",
				):
					with self.subTest(method=method, decoy=decoy), tempfile.TemporaryDirectory(prefix="gf-ai-template-call-decoy-") as temporary:
						copied_root = Path(temporary) / "platform"
						shutil.copytree(build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT, copied_root)
						path = copied_root / relative_path
						text = path.read_text(encoding="utf-8").replace(method, "_removed_contract_call")
						path.write_text(text + "\n" + decoy, encoding="utf-8")
						issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(copied_root)
						self.assertTrue(any("missing required contract text" in issue and method in issue for issue in issues), issues)

	def test_platform_adapter_templates_are_strictly_validated(self) -> None:
		self.assertEqual(build_gf_ai_developer_kit.validate_platform_adapter_templates(), [])
		template_root = build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT
		readme_text = (template_root / "README.md").read_text(encoding="utf-8")
		contract_test_text = (template_root / "adapter_contract_test.gd.txt").read_text(
			encoding="utf-8"
		)
		platform_adapter_text = (template_root / "platform_adapter.gd.txt").read_text(
			encoding="utf-8"
		)
		lobby_backend_text = (template_root / "lobby_backend.gd.txt").read_text(
			encoding="utf-8"
		)
		profile = json.loads(
			(template_root / "compatibility_profile.json").read_text(encoding="utf-8")
		)
		self.assertEqual(
			validate_schema_file(
				profile,
				build_gf_ai_developer_kit.PLATFORM_ADAPTER_PROFILE_SCHEMA_PATH,
			),
			[],
		)
		self.assertEqual(profile["godot_version"], "4.7.0")
		self.assertEqual(
			profile["framework_version"],
			build_gf_ai_developer_kit.read_plugin_version(),
		)
		for heading in (
			"## Native mode and fail-closed probing",
			"## Native artifact matrix",
			"## Threading and callback pump",
			"## Shutdown and cancellation",
			"## Permissions and sensitive data",
			"## Reproducible supply chain",
			"## Editor and export boundary",
		):
			self.assertIn(heading, readme_text)
		self.assertIn("test_native_adapter_acceptance_matrix", contract_test_text)
		self.assertIn(
			"Replace this sentinel with the native Adapter acceptance matrix.",
			contract_test_text,
		)
		self.assertIn("main-thread pump", platform_adapter_text)
		self.assertIn("main-thread pump", lobby_backend_text)
		self.assertIn("bounded timeout", platform_adapter_text)
		self.assertIn("bounded timeout", lobby_backend_text)

		native_boundary = profile["metadata"]["native_boundary"]
		self.assertIn(native_boundary["mode"], ("script_only", "optional", "required"))
		availability_probe = native_boundary["availability_probe"]
		self.assertIn(availability_probe["kind"], ("class_db", "resource"))
		self.assertTrue(availability_probe["side_effect_free"])
		if availability_probe["kind"] == "class_db":
			self.assertIn("class_name", availability_probe)
		else:
			self.assertIn("resource_path", availability_probe)
		self.assertIn("call_thread", native_boundary)
		self.assertIn("callback_thread", native_boundary)
		self.assertIn("callback_pump", native_boundary)
		self.assertGreater(native_boundary["shutdown_timeout_msec"], 0)
		self.assertIn("permissions", native_boundary)
		self.assertIn("editor_only", native_boundary)
		self.assertIn("dependency_lock_path", native_boundary)
		self.assertIn("offline_rebuild_verified", native_boundary)

		artifacts = profile["artifacts"]
		descriptor_artifacts = [
			item for item in artifacts if item.get("kind") == "gdextension_descriptor"
		]
		native_libraries = [
			item for item in artifacts if item.get("kind") == "native_library"
		]
		self.assertEqual(len(descriptor_artifacts), 1)
		self.assertGreaterEqual(len(native_libraries), 2)
		descriptor = descriptor_artifacts[0]
		self.assertEqual(descriptor["path"], native_boundary["descriptor_path"])
		self.assertIn("minimum_godot_version", descriptor["metadata"])
		self.assertIn("reloadable", descriptor["metadata"])
		target_tuples = set()
		for artifact in native_libraries:
			metadata = artifact["metadata"]
			target_tuple = (
				metadata["platform"],
				metadata["architecture"],
				metadata["build_configuration"],
			)
			self.assertNotIn(target_tuple, target_tuples)
			target_tuples.add(target_tuple)
			self.assertIn(metadata["export_scope"], ("editor", "runtime"))
			self.assertIn("source_version", metadata)
			self.assertIn("license_id", metadata)
			self.assertIn("sha256", artifact)
			self.assertIn("size_bytes", artifact)
		declared_export_targets = {
			(
				item["platform"],
				item["architecture"],
				item["build_configuration"],
			)
			for item in native_boundary["export_targets"]
		}
		self.assertEqual(target_tuples, declared_export_targets)

		native_dependencies = profile["metadata"]["native_dependencies"]
		self.assertTrue(native_dependencies)
		for dependency in native_dependencies:
			self.assertIn("version", dependency)
			self.assertIn("source", dependency)
			self.assertIn("sha256", dependency)
			self.assertIn("license_id", dependency)

		with tempfile.TemporaryDirectory(prefix="gf-ai-native-profile-test-") as temporary:
			copied_template_root = Path(temporary) / "platform"
			shutil.copytree(
				build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT,
				copied_template_root,
			)
			copied_profile_path = copied_template_root / "compatibility_profile.json"
			resource_profile = json.loads(copied_profile_path.read_text(encoding="utf-8"))
			resource_probe = resource_profile["metadata"]["native_boundary"]["availability_probe"]
			resource_probe["kind"] = "resource"
			resource_probe.pop("class_name")
			resource_probe["resource_path"] = resource_profile["metadata"]["native_boundary"][
				"descriptor_path"
			]
			copied_profile_path.write_text(
				json.dumps(resource_profile, ensure_ascii=False, indent=2) + "\n",
				encoding="utf-8",
			)
			self.assertEqual(
				build_gf_ai_developer_kit.validate_platform_adapter_templates(
					copied_template_root
				),
				[],
			)

			resource_probe.pop("resource_path")
			copied_profile_path.write_text(
				json.dumps(resource_profile, ensure_ascii=False, indent=2) + "\n",
				encoding="utf-8",
			)
			issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
				copied_template_root
			)
			self.assertTrue(
				any("resource_path" in issue for issue in issues),
				issues,
			)

			script_only_profile = json.loads(
				(template_root / "compatibility_profile.json").read_text(encoding="utf-8")
			)
			script_only_profile["metadata"]["native_boundary"]["mode"] = "script_only"
			copied_profile_path.write_text(
				json.dumps(script_only_profile, ensure_ascii=False, indent=2) + "\n",
				encoding="utf-8",
			)
			issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
				copied_template_root
			)
			self.assertTrue(
				any("script_only native mode" in issue for issue in issues),
				issues,
			)

			invalid_hash_profile = json.loads(
				(template_root / "compatibility_profile.json").read_text(encoding="utf-8")
			)
			invalid_hash_profile["artifacts"][0]["sha256"] = "not-a-digest"
			copied_profile_path.write_text(
				json.dumps(invalid_hash_profile, ensure_ascii=False, indent=2) + "\n",
				encoding="utf-8",
			)
			issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
				copied_template_root
			)
			self.assertTrue(any("sha256" in issue for issue in issues), issues)

			invalid_path_profile = json.loads(
				(template_root / "compatibility_profile.json").read_text(encoding="utf-8")
			)
			invalid_path_profile["artifacts"][0][
				"path"
			] = "res://adapters/platform/../outside.gdextension"
			invalid_path_profile["metadata"]["native_boundary"][
				"descriptor_path"
			] = "res://adapters/platform/../outside.gdextension"
			copied_profile_path.write_text(
				json.dumps(invalid_path_profile, ensure_ascii=False, indent=2) + "\n",
				encoding="utf-8",
			)
			issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
				copied_template_root
			)
			self.assertTrue(
				any("canonical cross-platform" in issue for issue in issues),
				issues,
			)

		with tempfile.TemporaryDirectory(prefix="gf-ai-adapter-template-") as temporary:
			copied_template_root = Path(temporary) / "platform"
			shutil.copytree(
				build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT,
				copied_template_root,
			)
			(copied_template_root / "platform_adapter.gd.txt").write_text(
				"extends RefCounted\n",
				encoding="utf-8",
			)
			issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
				copied_template_root
			)
			self.assertTrue(
				any("platform_adapter.gd.txt" in issue for issue in issues),
				issues,
			)

			(copied_template_root / "compatibility_profile.json").write_text(
				'{"profile_id":"broken","godot_version":NaN}',
				encoding="utf-8",
			)
			issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
				copied_template_root
			)
			self.assertTrue(
				any("compatibility profile is invalid" in issue for issue in issues),
				issues,
			)

	def test_platform_adapter_template_validation_uses_the_owned_file_boundary(self) -> None:
		with tempfile.TemporaryDirectory(prefix="gf-ai-platform-owned-source-") as temporary:
			root = Path(temporary)
			copied_template_root = root / "platform"
			shutil.copytree(
				build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT,
				copied_template_root,
			)
			(copied_template_root / "unexpected.txt").write_text("unexpected\n", encoding="utf-8")
			issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
				copied_template_root
			)
			self.assertTrue(any("unexpected files" in issue for issue in issues), issues)

			(copied_template_root / "unexpected.txt").unlink()
			(copied_template_root / "platform_adapter.gd.txt").write_bytes(b"x" * 33)
			with mock.patch.object(build_gf_ai_developer_kit, "ADAPTER_TEMPLATE_BYTE_LIMIT", 32):
				issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
					copied_template_root
				)
			self.assertTrue(any("owned-file boundary" in issue for issue in issues), issues)

			real_template_root = root / "real-platform"
			shutil.copytree(
				build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT,
				real_template_root,
			)
			linked_template_root = root / "linked-platform"
			create_directory_link_fixture(real_template_root, linked_template_root)
			issues = build_gf_ai_developer_kit.validate_platform_adapter_templates(
				linked_template_root
			)
			self.assertTrue(any("owned-file boundary" in issue for issue in issues), issues)

	def test_platform_native_profile_rejects_non_scalar_mode_without_crashing(self) -> None:
		for invalid_mode in ([], {}):
			with self.subTest(invalid_mode=invalid_mode):
				profile = self._load_platform_adapter_profile()
				profile["metadata"]["native_boundary"]["mode"] = invalid_mode

				issues = self._validate_platform_adapter_profile(profile)

				self.assertTrue(
					any("native_boundary.mode" in issue for issue in issues),
					issues,
				)

	def test_platform_native_profile_schema_rejects_malformed_shapes_without_crashing(
		self,
	) -> None:
		oversized_version = f"{'9' * 5000}.0.0"
		mutations = (
			(
				"artifacts[0].kind",
				lambda profile: profile["artifacts"][0].__setitem__("kind", []),
			),
			(
				"artifacts[0].metadata.export_scope",
				lambda profile: profile["artifacts"][0]["metadata"].__setitem__(
					"export_scope",
					{},
				),
			),
			(
				"metadata.native_boundary.availability_probe.kind",
				lambda profile: profile["metadata"]["native_boundary"][
					"availability_probe"
				].__setitem__("kind", []),
			),
			(
				"metadata.native_boundary.call_thread",
				lambda profile: profile["metadata"]["native_boundary"].__setitem__(
					"call_thread",
					[],
				),
			),
			(
				"artifacts[1].metadata.source_id",
				lambda profile: profile["artifacts"][1]["metadata"].__setitem__(
					"source_id",
					[],
				),
			),
			(
				"metadata",
				lambda profile: profile.__setitem__("metadata", []),
			),
			(
				"packages",
				lambda profile: profile.__setitem__("packages", None),
			),
			(
				"godot_version",
				lambda profile: profile.__setitem__(
					"godot_version",
					oversized_version,
				),
			),
			(
				"artifacts[0].metadata.minimum_godot_version",
				lambda profile: profile["artifacts"][0]["metadata"].__setitem__(
					"minimum_godot_version",
					oversized_version,
				),
			),
			(
				"contract_versions",
				lambda profile: profile["metadata"]["contract_versions"].__setitem__(
					"gf.test.contract",
					oversized_version,
				),
			),
		)
		for expected_path, mutate in mutations:
			with self.subTest(expected_path=expected_path):
				profile = self._load_platform_adapter_profile()
				mutate(profile)

				issues = self._validate_platform_adapter_profile(profile)

				self.assertTrue(
					any(expected_path in issue for issue in issues),
					issues,
				)
		self.assertIsNone(
			build_gf_ai_developer_kit._parse_exact_semver(oversized_version)
		)

	def test_ai_kit_source_check_reports_invalid_platform_profile_without_crashing(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(prefix="gf-ai-native-profile-source-") as temporary:
			copied_template_root = Path(temporary) / "platform"
			shutil.copytree(
				build_gf_ai_developer_kit.PLATFORM_ADAPTER_TEMPLATE_ROOT,
				copied_template_root,
			)
			profile_path = copied_template_root / "compatibility_profile.json"
			profile = json.loads(profile_path.read_text(encoding="utf-8"))
			profile["metadata"]["native_boundary"]["mode"] = []
			profile_path.write_text(
				json.dumps(profile, ensure_ascii=False, indent=2) + "\n",
				encoding="utf-8",
			)
			api_index = json.loads(
				(build_gf_ai_developer_kit.API_INDEX_PATH).read_text(encoding="utf-8")
			)
			with mock.patch.object(
				build_gf_ai_developer_kit,
				"PLATFORM_ADAPTER_TEMPLATE_ROOT",
				copied_template_root,
			):
				result = build_gf_ai_developer_kit.check_source(api_index)

		self.assertFalse(result["ok"], result)
		self.assertTrue(
			any("native_boundary.mode" in issue for issue in result["issues"]),
			result,
		)

	def test_platform_native_profile_binds_resource_probe_to_descriptor(self) -> None:
		valid_resource_profile = self._load_platform_adapter_profile()
		valid_resource_boundary = valid_resource_profile["metadata"]["native_boundary"]
		valid_resource_probe = valid_resource_boundary["availability_probe"]
		valid_resource_probe["kind"] = "resource"
		valid_resource_probe.pop("class_name")
		valid_resource_probe["resource_path"] = valid_resource_boundary["descriptor_path"]
		self.assertEqual(
			self._validate_platform_adapter_profile(valid_resource_profile),
			[],
		)

		for resource_path in (
			"res://icon.svg",
			self._load_platform_adapter_profile()["artifacts"][1]["path"],
		):
			with self.subTest(resource_path=resource_path):
				profile = self._load_platform_adapter_profile()
				probe = profile["metadata"]["native_boundary"]["availability_probe"]
				probe["kind"] = "resource"
				probe.pop("class_name")
				probe["resource_path"] = resource_path

				issues = self._validate_platform_adapter_profile(profile)

				self.assertTrue(
					any(
						"resource_path must match the descriptor artifact" in issue
						for issue in issues
					),
					issues,
				)

		script_only_profile = self._load_platform_adapter_profile()
		script_only_boundary = script_only_profile["metadata"]["native_boundary"]
		script_only_boundary["mode"] = "script_only"
		script_only_boundary.pop("descriptor_path")
		script_only_boundary.pop("dependency_lock_path")
		script_only_boundary["export_targets"] = []
		script_only_profile["artifacts"] = []
		script_only_profile["metadata"]["native_dependencies"] = []
		self.assertEqual(
			self._validate_platform_adapter_profile(script_only_profile),
			[],
		)
		for field_name, field_value in (
			(
				"descriptor_path",
				"res://adapters/platform/sample/native/sample.gdextension",
			),
			(
				"dependency_lock_path",
				"res://adapters/platform/sample/native/dependencies.lock.json",
			),
		):
			with self.subTest(script_only_native_path=field_name):
				script_only_boundary[field_name] = field_value
				issues = self._validate_platform_adapter_profile(script_only_profile)
				self.assertTrue(
					any(
						f"script_only native mode must not declare {field_name}" in issue
						for issue in issues
					),
					issues,
				)
				script_only_boundary.pop(field_name)

		script_only_probe = script_only_boundary["availability_probe"]
		script_only_probe["kind"] = "resource"
		script_only_probe.pop("class_name")
		script_only_probe["resource_path"] = "res://adapters/platform/sample/probe.tres"
		script_only_issues = self._validate_platform_adapter_profile(script_only_profile)
		self.assertTrue(
			any("invalid in script_only mode" in issue for issue in script_only_issues),
			script_only_issues,
		)

	def test_platform_native_profile_requires_runtime_scope_for_runtime_adapter(self) -> None:
		for native_mode in ("required", "optional"):
			valid_runtime_profile = self._load_platform_adapter_profile()
			valid_runtime_profile["metadata"]["native_boundary"]["mode"] = native_mode
			self.assertEqual(
				self._validate_platform_adapter_profile(valid_runtime_profile),
				[],
			)
			for artifact_index, artifact in enumerate(valid_runtime_profile["artifacts"]):
				with self.subTest(
					native_mode=native_mode,
					runtime_artifact=artifact["id"],
				):
					profile = self._load_platform_adapter_profile()
					profile["metadata"]["native_boundary"]["mode"] = native_mode
					profile["artifacts"][artifact_index]["metadata"][
						"export_scope"
					] = "editor"

					issues = self._validate_platform_adapter_profile(profile)

					self.assertTrue(
						any(
							artifact["id"] in issue
							and "for a non-editor-only adapter" in issue
							for issue in issues
						),
						issues,
					)

		valid_editor_profile = self._load_platform_adapter_profile()
		valid_editor_profile["metadata"]["native_boundary"]["editor_only"] = True
		for artifact in valid_editor_profile["artifacts"]:
			artifact["metadata"]["export_scope"] = "editor"
		self.assertEqual(
			self._validate_platform_adapter_profile(valid_editor_profile),
			[],
		)
		for artifact_index, artifact in enumerate(valid_editor_profile["artifacts"]):
			with self.subTest(editor_artifact=artifact["id"]):
				profile = self._load_platform_adapter_profile()
				profile["metadata"]["native_boundary"]["editor_only"] = True
				for candidate in profile["artifacts"]:
					candidate["metadata"]["export_scope"] = "editor"
				profile["artifacts"][artifact_index]["metadata"][
					"export_scope"
				] = "runtime"

				issues = self._validate_platform_adapter_profile(profile)

				self.assertTrue(
					any(
						artifact["id"] in issue
						and "for an editor-only adapter" in issue
						for issue in issues
					),
					issues,
				)

	def test_platform_native_profile_rejects_descriptor_above_target_godot(self) -> None:
		for target_version, minimum_version in (
			("4.5.0", "4.6.0"),
			("4.9.0", "4.10.0"),
			("4.5.0", "5.0.0"),
		):
			with self.subTest(
				target_version=target_version,
				minimum_version=minimum_version,
			):
				profile = self._load_platform_adapter_profile()
				profile["godot_version"] = target_version
				profile["artifacts"][0]["metadata"][
					"minimum_godot_version"
				] = minimum_version

				issues = self._validate_platform_adapter_profile(profile)

				self.assertTrue(
					any("exceeds target Godot version" in issue for issue in issues),
					issues,
				)

		for target_version, minimum_version in (
			("4.7.0", "4.7.0"),
			("4.10.0", "4.9.99"),
			("10.0.0", "9.99.99"),
		):
			with self.subTest(
				valid_target_version=target_version,
				valid_minimum_version=minimum_version,
			):
				profile = self._load_platform_adapter_profile()
				profile["godot_version"] = target_version
				profile["artifacts"][0]["metadata"][
					"minimum_godot_version"
				] = minimum_version
				self.assertEqual(
					self._validate_platform_adapter_profile(profile),
					[],
				)

	def test_platform_native_profile_tracks_framework_version_exactly(self) -> None:
		profile = self._load_platform_adapter_profile()
		current_version = build_gf_ai_developer_kit.read_plugin_version()
		profile["framework_version"] = (
			"0.0.1" if current_version == "0.0.0" else "0.0.0"
		)

		issues = self._validate_platform_adapter_profile(profile)

		self.assertTrue(
			any("must match the GF Framework version" in issue for issue in issues),
			issues,
		)

	def test_platform_native_profile_deduplicates_paths_case_insensitively(self) -> None:
		for first_path, duplicate_path in (
			(
				"res://adapters/platform/sample/bin/provider.dll",
				"res://adapters/platform/sample/bin/PROVIDER.DLL",
			),
			(
				"res://adapters/platform/sample/bin/café.dll",
				"res://adapters/platform/sample/bin/cafe\u0301.dll",
			),
		):
			with self.subTest(first_path=first_path, duplicate_path=duplicate_path):
				profile = self._load_platform_adapter_profile()
				profile["artifacts"][1]["path"] = first_path
				profile["artifacts"][2]["path"] = duplicate_path

				issues = self._validate_platform_adapter_profile(profile)

				self.assertTrue(
					any("path is duplicated" in issue for issue in issues),
					issues,
				)

	def test_platform_native_profile_cross_checks_library_provenance(self) -> None:
		for field_name, invalid_value in (
			("source_version", "contradictory-version"),
			("license_id", "contradictory-license"),
		):
			with self.subTest(field_name=field_name):
				profile = self._load_platform_adapter_profile()
				profile["artifacts"][1]["metadata"][field_name] = invalid_value

				issues = self._validate_platform_adapter_profile(profile)

				self.assertTrue(
					any(
						f"{field_name} must match native dependency" in issue
						for issue in issues
					),
					issues,
				)

	def test_platform_native_profile_requires_gdextension_descriptor_path(self) -> None:
		for invalid_suffix in (".txt", ".GDEXTENSION", ".gdextension.json", ""):
			with self.subTest(invalid_suffix=invalid_suffix):
				profile = self._load_platform_adapter_profile()
				invalid_descriptor_path = (
					"res://adapters/platform/sample/not_a_descriptor" + invalid_suffix
				)
				profile["artifacts"][0]["path"] = invalid_descriptor_path
				profile["metadata"]["native_boundary"][
					"descriptor_path"
				] = invalid_descriptor_path

				issues = self._validate_platform_adapter_profile(profile)

				self.assertTrue(
					any("must use a .gdextension path" in issue for issue in issues),
					issues,
				)

	def test_plugin_builder_reads_only_owned_source_files(self) -> None:
		with tempfile.TemporaryDirectory(prefix="gf-ai-owned-source-") as temporary:
			root = Path(temporary)
			owner_root = root / "owner"
			owner_root.mkdir()
			owned = owner_root / "owned.txt"
			outside = root / "outside.txt"
			owned.write_bytes(b"owned")
			outside.write_bytes(b"outside")

			self.assertEqual(
				build_gf_ai_developer_kit._read_owned_source(owned, owner_root),
				b"owned",
			)
			with self.assertRaisesRegex(ValueError, "escapes its owned root"):
				build_gf_ai_developer_kit._read_owned_source(outside, owner_root)

	def test_plugin_source_traversal_enforces_every_global_budget(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-source-budget-"
		) as temporary:
			source_root = Path(temporary) / "source"
			source_root.mkdir()
			(source_root / "first.txt").write_bytes(b"12")
			(source_root / "second.txt").write_bytes(b"34")
			(source_root / "nested").mkdir()

			with self.assertRaisesRegex(ValueError, "file-count budget"):
				build_gf_ai_developer_kit._bounded_owned_tree_files(
					source_root,
					source_root,
					build_gf_ai_developer_kit.PluginSourceBudget(),
					build_gf_ai_developer_kit.PluginSourceLimits(
						max_directories=8,
						max_files=1,
						max_single_file_bytes=16,
						max_total_bytes=32,
					),
				)
			with self.assertRaisesRegex(ValueError, "total-byte budget"):
				build_gf_ai_developer_kit._bounded_owned_tree_files(
					source_root,
					source_root,
					build_gf_ai_developer_kit.PluginSourceBudget(),
					build_gf_ai_developer_kit.PluginSourceLimits(
						max_directories=8,
						max_files=8,
						max_single_file_bytes=16,
						max_total_bytes=3,
					),
				)
			with self.assertRaisesRegex(ValueError, "directory budget"):
				build_gf_ai_developer_kit._bounded_owned_tree_files(
					source_root,
					source_root,
					build_gf_ai_developer_kit.PluginSourceBudget(),
					build_gf_ai_developer_kit.PluginSourceLimits(
						max_directories=1,
						max_files=8,
						max_single_file_bytes=16,
						max_total_bytes=32,
					),
				)

	def test_plugin_source_traversal_rejects_linked_entries(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-source-link-"
		) as temporary:
			temporary_root = Path(temporary)
			source_root = temporary_root / "source"
			source_root.mkdir()
			outside = temporary_root / "outside.txt"
			outside.write_bytes(b"outside")
			linked = source_root / "linked.txt"
			try:
				os.symlink(outside, linked)
			except OSError as exc:
				self.skipTest(f"Symbolic links are unavailable: {type(exc).__name__}")

			with self.assertRaisesRegex(ValueError, "link or reparse"):
				build_gf_ai_developer_kit._bounded_owned_tree_files(
					source_root,
					source_root,
					build_gf_ai_developer_kit.PluginSourceBudget(),
					build_gf_ai_developer_kit.PluginSourceLimits(),
				)

	def test_plugin_source_actual_reads_share_the_enumeration_budget(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-source-growth-"
		) as temporary:
			source_root = Path(temporary) / "source"
			source_root.mkdir()
			(source_root / "first.txt").write_bytes(b"12")
			(source_root / "second.txt").write_bytes(b"34")
			limits = build_gf_ai_developer_kit.PluginSourceLimits(
				max_directories=4,
				max_files=4,
				max_single_file_bytes=8,
				max_total_bytes=10,
			)
			budget = build_gf_ai_developer_kit.PluginSourceBudget()
			files = build_gf_ai_developer_kit._bounded_owned_tree_files(
				source_root,
				source_root,
				budget,
				limits,
			)
			for path in files:
				path.write_bytes(b"123456")
			work_budget = build_gf_ai_developer_kit.PluginWorkBudget()
			work_limits = build_gf_ai_developer_kit.PluginWorkLimits()

			self.assertEqual(
				build_gf_ai_developer_kit._read_budgeted_plugin_source(
					files[0],
					source_root,
					budget,
					limits,
					work_budget,
					work_limits,
					already_consumed=True,
				),
				b"123456",
			)
			with self.assertRaisesRegex(ValueError, "actual-read budget"):
				build_gf_ai_developer_kit._read_budgeted_plugin_source(
					files[1],
					source_root,
					budget,
					limits,
					work_budget,
					work_limits,
					already_consumed=True,
				)

	def test_plugin_source_blocks_case_variant_internal_directories(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-source-blocked-case-"
		) as temporary:
			source_root = Path(temporary) / "source"
			blocked_root = source_root / ".GIT"
			blocked_root.mkdir(parents=True)
			(blocked_root / "credential.txt").write_bytes(b"ordinary")
			visible = source_root / "visible.txt"
			visible.write_bytes(b"ordinary")

			files = build_gf_ai_developer_kit._bounded_owned_tree_files(
				source_root,
				source_root,
				build_gf_ai_developer_kit.PluginSourceBudget(),
				build_gf_ai_developer_kit.PluginSourceLimits(),
			)

			self.assertEqual(files, [visible])

	def test_plugin_work_budget_counts_repeated_logical_reads(self) -> None:
		budget = build_gf_ai_developer_kit.PluginWorkBudget()
		limits = build_gf_ai_developer_kit.PluginWorkLimits(
			max_total_io_bytes=6,
		)
		stream = build_gf_ai_developer_kit._BudgetedBinaryIO(
			io.BytesIO(b"1234"),
			budget,
			limits,
			logical_size=4,
		)

		self.assertEqual(stream.read(), b"1234")
		stream.seek(0)
		with self.assertRaisesRegex(
			ValueError,
			"ai_kit.work.io_budget_exceeded",
		):
			stream.read(3)
		self.assertEqual(budget.io_bytes, 4)

	def test_plugin_archive_paths_use_portable_identities(self) -> None:
		for raw_path in (
			"folder/NUL.txt",
			"folder/name. ",
			"folder/value:stream",
			"folder/.GIT/config",
			"folder/e\u0301.txt",
		):
			with self.subTest(raw_path=raw_path):
				with self.assertRaises(ValueError):
					build_gf_ai_developer_kit._normalized_plugin_archive_path(
						raw_path
					)

	def test_plugin_archive_rejects_invalid_explicit_expected_version(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-version-"
		) as temporary:
			archive_path = Path(temporary) / "kit.zip"
			for invalid_version in (
				"not-semver",
				"01.2.3",
				"1.2.3-alpha..1",
			):
				with self.subTest(invalid_version=invalid_version):
					with mock.patch.object(
						build_gf_ai_developer_kit,
						"_read_owned_bytes",
					) as controlled_read:
						result = (
							build_gf_ai_developer_kit.audit_plugin_archive(
								archive_path,
								invalid_version,
							)
						)

					self.assertFalse(result["ok"])
					self.assertEqual(result["version"], "")
					self.assertEqual(
						result["issues"],
						[
							"ai_kit.archive.expected_version_invalid archive"
						],
					)
					controlled_read.assert_not_called()

	def test_validate_only_cli_rejects_invalid_version_before_archive_read(
		self,
	) -> None:
		with (
			mock.patch.object(build_gf_ai_developer_kit, "configure_stdio"),
			mock.patch.object(
				build_gf_ai_developer_kit,
				"_read_owned_bytes",
			) as controlled_read,
			mock.patch.object(
				build_gf_ai_developer_kit,
				"print_result",
			) as print_result,
		):
			exit_code = build_gf_ai_developer_kit.main([
				"--validate-only",
				"--version",
				"not-semver",
				"--output",
				"build/validation/nonexistent-ai-kit.zip",
				"--json",
			])

		self.assertEqual(exit_code, 1)
		controlled_read.assert_not_called()
		result = print_result.call_args.args[0]
		self.assertEqual(result["version"], "")
		self.assertEqual(
			result["issues"],
			["ai_kit.archive.expected_version_invalid archive"],
		)

	def test_plugin_archive_rejects_portable_duplicates_and_prefixes_before_reads(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-portable-conflict-"
		) as temporary:
			for case_name, entry_names, expected_rule in (
				(
					"casefold",
					("Folder/Entry.txt", "folder/entry.TXT"),
					"ai_kit.archive.entry_duplicate ",
				),
				(
					"prefix",
					("folder", "folder/entry.txt"),
					"ai_kit.archive.path_prefix_conflict ",
				),
			):
				with self.subTest(case_name=case_name):
					archive_path = Path(temporary) / f"{case_name}.zip"
					with zipfile.ZipFile(
						archive_path,
						"w",
						compression=zipfile.ZIP_DEFLATED,
					) as archive:
						for entry_name in entry_names:
							info = zipfile.ZipInfo(
								entry_name,
								date_time=(1980, 1, 1, 0, 0, 0),
							)
							info.create_system = 3
							info.compress_type = zipfile.ZIP_DEFLATED
							info.external_attr = 0o644 << 16
							archive.writestr(info, b"ordinary")
					with mock.patch.object(
						build_gf_ai_developer_kit,
						"_read_bounded_plugin_archive_entry",
					) as controlled_read:
						result = (
							build_gf_ai_developer_kit
							.audit_plugin_archive(archive_path)
						)

					self.assertFalse(result["ok"])
					self.assertTrue(
						any(
							issue.startswith(expected_rule)
							for issue in result["issues"]
						),
						result,
					)
					controlled_read.assert_not_called()

	def test_plugin_archive_preflight_blocks_budget_bombs_before_entry_reads(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-archive-bomb-"
		) as temporary:
			archive_path = Path(temporary) / "bomb.zip"
			info = zipfile.ZipInfo("payload.txt", date_time=(1980, 1, 1, 0, 0, 0))
			info.create_system = 3
			info.compress_type = zipfile.ZIP_DEFLATED
			info.external_attr = 0o644 << 16
			with zipfile.ZipFile(
				archive_path,
				"w",
				compression=zipfile.ZIP_DEFLATED,
			) as archive:
				archive.writestr(info, b"A" * (1024 * 1024))

			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_read_bounded_plugin_archive_entry",
			) as controlled_read:
				result = build_gf_ai_developer_kit.audit_plugin_archive(
					archive_path
				)

			self.assertFalse(result["ok"])
			self.assertTrue(
				any(
					issue.startswith(
						"ai_kit.archive.compression_ratio_exceeded "
					)
					for issue in result["issues"]
				),
				result,
			)
			controlled_read.assert_not_called()

	def test_plugin_archive_entry_count_is_bounded_before_zipfile_parsing(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-entry-budget-"
		) as temporary:
			archive_path = Path(temporary) / "kit.zip"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(
				archive_path,
				version,
			)
			with (
				mock.patch.object(
					build_gf_ai_developer_kit,
					"PLUGIN_ARCHIVE_ENTRY_LIMIT",
					1,
				),
				mock.patch.object(
					build_gf_ai_developer_kit.zipfile,
					"ZipFile",
				) as zip_file,
			):
				result = build_gf_ai_developer_kit.audit_plugin_archive(
					archive_path,
					version,
				)

			self.assertFalse(result["ok"])
			self.assertEqual(
				result["issues"],
				["ai_kit.archive.entry_count_exceeded archive"],
			)
			zip_file.assert_not_called()

	def test_plugin_archive_actual_io_budget_fails_before_zipfile_parsing(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-io-budget-"
		) as temporary:
			archive_path = Path(temporary) / "kit.zip"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(
				archive_path,
				version,
			)
			archive_size = archive_path.stat().st_size
			with mock.patch.object(
				build_gf_ai_developer_kit.zipfile,
				"ZipFile",
			) as zip_file:
				result = build_gf_ai_developer_kit.audit_plugin_archive(
					archive_path,
					version,
					work_limits=(
						build_gf_ai_developer_kit.PluginWorkLimits(
							max_total_io_bytes=archive_size - 1,
						)
					),
				)

			self.assertFalse(result["ok"])
			self.assertEqual(
				result["issues"],
				["ai_kit.work.io_budget_exceeded archive"],
			)
			zip_file.assert_not_called()

	def test_plugin_archive_secret_shaped_entry_is_never_echoed(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-entry-redaction-"
		) as temporary:
			archive_path = Path(temporary) / "kit.zip"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(
				archive_path,
				version,
			)
			secret = "ghp_" + "Ab9" * 16
			info = zipfile.ZipInfo(
				f"zz-api_key={secret}.txt",
				date_time=(1980, 1, 1, 0, 0, 0),
			)
			info.create_system = 3
			info.compress_type = zipfile.ZIP_DEFLATED
			info.external_attr = 0o644 << 16
			with zipfile.ZipFile(
				archive_path,
				"a",
				compression=zipfile.ZIP_DEFLATED,
			) as archive:
				archive.writestr(info, b"ordinary")

			with mock.patch.object(
				build_gf_ai_developer_kit,
				"_read_bounded_plugin_archive_entry",
			) as controlled_read:
				result = build_gf_ai_developer_kit.audit_plugin_archive(
					archive_path,
					version,
				)
			rendered = json.dumps(result, ensure_ascii=False)

			self.assertFalse(result["ok"])
			self.assertTrue(
				any(
					issue.startswith("ai_kit.archive.unexpected_entry ")
					for issue in result["issues"]
				),
				result,
			)
			self.assertFalse(
				secret in rendered,
				"Plugin archive diagnostics disclosed an entry credential.",
			)
			controlled_read.assert_not_called()

	def test_plugin_archive_rejects_comment_before_zip_parsing_without_disclosure(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-comment-redaction-"
		) as temporary:
			archive_path = Path(temporary) / "kit.zip"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(
				archive_path,
				version,
			)
			secret = "ghp_" + "Ab9" * 16
			with zipfile.ZipFile(archive_path, "a") as archive:
				archive.comment = f"api_key={secret}".encode("utf-8")

			with mock.patch.object(
				build_gf_ai_developer_kit.zipfile,
				"ZipFile",
			) as zip_file:
				result = build_gf_ai_developer_kit.audit_plugin_archive(
					archive_path,
					version,
				)

			self.assertFalse(result["ok"])
			self.assertEqual(
				result["issues"],
				["ai_kit.archive.comment_forbidden archive"],
			)
			self.assertNotIn(secret, json.dumps(result, ensure_ascii=False))
			zip_file.assert_not_called()

	def test_plugin_archive_rejects_unreferenced_leading_payload_before_zip_parsing(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-leading-payload-"
		) as temporary:
			archive_path = Path(temporary) / "kit.zip"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(
				archive_path,
				version,
			)
			archive_payload = bytearray(archive_path.read_bytes())
			eocd_offset = archive_payload.rfind(b"PK\x05\x06")
			eocd = struct.unpack_from(
				"<4s4H2LH",
				archive_payload,
				eocd_offset,
			)
			central_size = eocd[5]
			central_offset = eocd[6]
			# 用固定的合成标记检查处理损坏归档时是否泄露了标记内容。
			synthetic_canary = b"api_key=ghp_" + b"Ab9" * 16
			prefixed = bytearray(synthetic_canary + archive_payload)
			cursor = central_offset + len(synthetic_canary)
			central_end = cursor + central_size
			while cursor < central_end:
				self.assertEqual(prefixed[cursor:cursor + 4], b"PK\x01\x02")
				local_offset = struct.unpack_from(
					"<L",
					prefixed,
					cursor + 42,
				)[0]
				struct.pack_into(
					"<L",
					prefixed,
					cursor + 42,
					local_offset + len(synthetic_canary),
				)
				name_size, extra_size, comment_size = struct.unpack_from(
					"<3H",
					prefixed,
					cursor + 28,
				)
				cursor += 46 + name_size + extra_size + comment_size
			struct.pack_into(
				"<L",
				prefixed,
				eocd_offset + len(synthetic_canary) + 16,
				central_offset + len(synthetic_canary),
			)
			archive_path.write_bytes(prefixed)

			with mock.patch.object(
				build_gf_ai_developer_kit.zipfile,
				"ZipFile",
			) as zip_file:
				result = build_gf_ai_developer_kit.audit_plugin_archive(
					archive_path,
					version,
				)

			self.assertEqual(
				result["issues"],
				["ai_kit.archive.layout_invalid archive"],
			)
			self.assertNotIn(
				synthetic_canary.decode("utf-8"),
				json.dumps(result, ensure_ascii=False),
			)
			zip_file.assert_not_called()

	def test_plugin_archive_rejects_unreferenced_internal_gap_before_zip_parsing(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-internal-gap-"
		) as temporary:
			archive_path = Path(temporary) / "kit.zip"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(
				archive_path,
				version,
			)
			archive_payload = bytearray(archive_path.read_bytes())
			eocd_offset = archive_payload.rfind(b"PK\x05\x06")
			central_offset = struct.unpack_from(
				"<L",
				archive_payload,
				eocd_offset + 16,
			)[0]
			# 用固定的合成标记检查处理损坏归档时是否泄露了标记内容。
			synthetic_canary = b"api_key=ghp_" + b"Ab9" * 16
			gapped = bytearray(
				archive_payload[:central_offset]
				+ synthetic_canary
				+ archive_payload[central_offset:]
			)
			struct.pack_into(
				"<L",
				gapped,
				eocd_offset + len(synthetic_canary) + 16,
				central_offset + len(synthetic_canary),
			)
			archive_path.write_bytes(gapped)

			with mock.patch.object(
				build_gf_ai_developer_kit.zipfile,
				"ZipFile",
			) as zip_file:
				result = build_gf_ai_developer_kit.audit_plugin_archive(
					archive_path,
					version,
				)

			self.assertEqual(
				result["issues"],
				["ai_kit.archive.layout_invalid archive"],
			)
			self.assertNotIn(
				synthetic_canary.decode("utf-8"),
				json.dumps(result, ensure_ascii=False),
			)
			zip_file.assert_not_called()

	def test_plugin_builder_rejects_linked_output_parent(self) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-output-link-"
		) as temporary:
			temporary_root = Path(temporary)
			outside_root = temporary_root / "outside"
			outside_root.mkdir()
			linked_root = temporary_root / "linked"
			try:
				create_directory_link_fixture(outside_root, linked_root)
			except OSError as exc:
				self.skipTest(
					"Directory link fixtures are unavailable: "
					f"{type(exc).__name__}"
				)
			try:
				with self.assertRaisesRegex(
					ValueError,
					"link or reparse",
				):
					build_gf_ai_developer_kit.build_plugin_archive(
						linked_root / "kit.zip",
						build_gf_ai_developer_kit.read_plugin_version(),
					)
			finally:
				if os.path.lexists(linked_root):
					if os.name == "nt":
						linked_root.rmdir()
					else:
						linked_root.unlink()
			self.assertFalse((outside_root / "kit.zip").exists())

	def test_plugin_builder_preserves_archive_when_output_budget_fails(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-output-budget-"
		) as temporary:
			output = Path(temporary) / "gf-ai-developer-kit.zip"
			output.write_bytes(b"last-known-good")
			with self.assertRaisesRegex(
				ValueError,
				"ai_kit.work.output_budget_exceeded",
			):
				build_gf_ai_developer_kit.build_plugin_archive(
					output,
					build_gf_ai_developer_kit.read_plugin_version(),
					work_limits=(
						build_gf_ai_developer_kit.PluginWorkLimits(
							max_output_bytes=1,
						)
					),
				)

			self.assertEqual(output.read_bytes(), b"last-known-good")

	def test_plugin_builder_replaces_existing_archive_through_bound_target(
		self,
	) -> None:
		with tempfile.TemporaryDirectory(
			prefix="gf-ai-plugin-bound-publish-"
		) as temporary:
			output = Path(temporary) / "gf-ai-developer-kit.zip"
			output.write_bytes(b"last-known-good")
			version = build_gf_ai_developer_kit.read_plugin_version()

			build_gf_ai_developer_kit.build_plugin_archive(output, version)

			result = build_gf_ai_developer_kit.audit_plugin_archive(
				output,
				version,
			)
			self.assertTrue(result["ok"], result)
			self.assertFalse(
				any(
					path.name.endswith(".tmp")
					for path in output.parent.iterdir()
				)
			)

	def test_plugin_builder_preserves_existing_archive_when_zip_creation_fails(self) -> None:
		with tempfile.TemporaryDirectory(prefix="gf-ai-atomic-archive-") as temporary:
			output = Path(temporary) / "gf-ai-developer-kit.zip"
			output.write_bytes(b"last-known-good")
			with mock.patch.object(
				build_gf_ai_developer_kit.zipfile,
				"ZipFile",
				side_effect=OSError("simulated zip failure"),
			):
				with self.assertRaisesRegex(OSError, "simulated zip failure"):
					build_gf_ai_developer_kit.build_plugin_archive(
						output,
						build_gf_ai_developer_kit.read_plugin_version(),
					)

			self.assertEqual(output.read_bytes(), b"last-known-good")

	def test_standalone_plugin_runtime_resolves_bundled_data(self) -> None:
		with tempfile.TemporaryDirectory(prefix="gf-ai-plugin-runtime-") as temporary:
			archive_path = Path(temporary) / "plugin.zip"
			plugin_root = Path(temporary) / "plugin"
			version = build_gf_ai_developer_kit.read_plugin_version()
			build_gf_ai_developer_kit.build_plugin_archive(archive_path, version)
			with zipfile.ZipFile(archive_path, "r") as archive:
				archive.extractall(plugin_root)
			completed = subprocess.run(
				[
					sys.executable,
					str(plugin_root / "runtime/gf_ai_project.py"),
					"context",
					"--project-root",
					str(self.project_root),
				],
				capture_output=True,
				text=True,
				encoding="utf-8",
				timeout=30,
				check=False,
			)

			self.assertEqual(completed.returncode, 0, completed.stderr)
			payload = json.loads(completed.stdout)
			self.assertTrue(payload["ok"], payload)
			self.assertEqual(
				payload["snapshot"]["framework"]["catalog_framework_version"],
				version,
			)
			mcp_request = json.dumps({
				"jsonrpc": "2.0",
				"id": 1,
				"method": "initialize",
				"params": {"protocolVersion": "2099-01-01"},
			}) + "\n"
			mcp_completed = subprocess.run(
				[sys.executable, str(plugin_root / "runtime/gf_ai_mcp_server.py")],
				input=mcp_request,
				capture_output=True,
				text=True,
				encoding="utf-8",
				timeout=30,
				check=False,
			)
			self.assertEqual(mcp_completed.returncode, 0, mcp_completed.stderr)
			mcp_payload = json.loads(mcp_completed.stdout)
			self.assertEqual(mcp_payload["result"]["protocolVersion"], mcp.PROTOCOL_VERSION)

	def test_cli_submission_refuses_non_interactive_input(self) -> None:
		prepared = {"confirmation_sha256": "a" * 64}
		with mock.patch.object(sys, "stdin", io.StringIO()), mock.patch.object(sys, "stdout", io.StringIO()):
			from gf_ai.cli import _confirm_submission

			with self.assertRaises(ValueError):
				_confirm_submission(prepared, "a" * 64)

	def test_review_163_relative_shader_include_resolves_against_source_directory(self) -> None:
		modules = [self._module("renderer"), self._module("shared")]
		self._set_modules(modules)
		shader_path = self.project_root / "features/renderer/materials/main.gdshader"
		shader_path.parent.mkdir(parents=True)
		shader_path.write_text(
			'#include "../../shared/includes/common.gdshaderinc"\nshader_type canvas_item;\n',
			encoding="utf-8",
		)
		include_path = self.project_root / "features/shared/includes/common.gdshaderinc"
		include_path.parent.mkdir(parents=True)
		include_path.write_text("#define COMMON 1\n", encoding="utf-8")
		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(modules, []),
			contract_valid=True,
		)
		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["edges"][0]["source_module"], "renderer")
		self.assertEqual(analysis["edges"][0]["target_module"], "shared")
		self.assertEqual(analysis["edges"][0]["kinds"], ["shader_include"])
		self.assertEqual(
			analysis["edges"][0]["evidence"][0]["target_path"],
			"res://features/shared/includes/common.gdshaderinc",
		)

	def test_review_163_raw_load_and_preload_literals_remain_high_confidence(self) -> None:
		modules = [self._module("consumer"), self._module("shared")]
		self._set_modules(modules)
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "features/consumer/main.gd").write_text(
			'extends Node\nvar first = load(r"res://features/shared/data.tres")\n'
			'var second = preload(r"res://features/shared/data.tres")\n',
			encoding="utf-8",
		)
		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(modules, []),
			contract_valid=True,
		)
		self.assertEqual(analysis["edges"][0]["kinds"], ["resource_load"])
		self.assertEqual(analysis["edges"][0]["reference_count"], 2)
		self.assertEqual(analysis["advisory_reference_count"], 0)

	def test_review_163_scan_root_covers_absent_generated_module_roots(self) -> None:
		modules = [
			self._module("generated_reports", ownership="generated", root="res://generated/reports"),
			self._module("verification", root="res://tests/verification"),
		]
		(self.project_root / "generated").mkdir()
		(self.project_root / "tests/verification").mkdir(parents=True)
		(self.project_root / "tests/verification/test_scan.gd").write_text(
			'extends Node\nconst ROOT := "res://generated"\n',
			encoding="utf-8",
		)
		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(
				modules,
				[{"path": "res://generated", "role": "scan_root"}],
			),
			contract_valid=True,
		)
		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(analysis["path_roles"][0]["covered_modules"], ["generated_reports"])
		self.assertEqual(analysis["path_role_dependency_violation_count"], 1)

	def test_review_163_path_role_matching_does_not_repair_literal_spelling(self) -> None:
		modules = [
			self._module("core"),
			self._module("verification", root="res://tests/verification"),
		]
		self._set_modules(modules)
		(self.project_root / "features/core/main.gd").write_text("extends Node\n", encoding="utf-8")
		(self.project_root / "tests/verification/test_scan.gd").write_text(
			'extends Node\nconst LABEL := " res://features "\n',
			encoding="utf-8",
		)
		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(
				modules,
				[{"path": "res://features", "role": "scan_root"}],
			),
			contract_valid=True,
		)
		self.assertEqual(analysis["path_role_reference_count"], 0)
		self.assertEqual(analysis["path_role_dependency_violation_count"], 0)
		self.assertEqual(analysis["advisory_reference_count"], 1)

	def test_review_163_path_role_root_replacement_is_rejected_inside_traversal(self) -> None:
		modules = [self._module("core")]
		self._set_modules(modules)
		role_root = self.project_root / "features"
		backup_root = self.project_root / "features-original"
		external_root = self.project_root / "external-role-target"
		(external_root / "core").mkdir(parents=True)
		(external_root / "core/payload.gd").write_text("extends Node\n", encoding="utf-8")
		real_safe_path = dependencies._safe_path
		replaced = False
		def replace_after_initial_validation(root: Path, path: Path, *, directory: bool) -> bool:
			nonlocal replaced
			result = real_safe_path(root, path, directory=directory)
			if result and path == role_root and directory and not replaced:
				replaced = True
				role_root.rename(backup_root)
				create_directory_link_fixture(external_root, role_root)
			return result
		try:
			with mock.patch.object(dependencies, "_safe_path", side_effect=replace_after_initial_validation):
				analysis = dependencies.analyze_module_dependencies(
					self.project_root,
					self._issue_96_dependency_contract(
						modules,
						[{"path": "res://features", "role": "scan_root"}],
					),
					contract_valid=True,
				)
		finally:
			if os.path.lexists(role_root):
				role_root.rmdir() if os.name == "nt" else role_root.unlink()
			if backup_root.exists():
				backup_root.rename(role_root)
		self.assertTrue(replaced)
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["path_roles"][0]["status"], "partial")

	def test_review_163_dependency_analysis_does_not_retain_all_token_batches(self) -> None:
		modules = [self._module("core")]
		self._set_modules(modules)
		for index in range(6):
			(self.project_root / f"features/core/source_{index}.gd").write_text(
				f"extends Node\nclass_name ReviewTokenClass{index}\n",
				encoding="utf-8",
			)
		real_lex = dependencies.lex_gdscript
		live_batches = 0
		peak_batches = 0
		class TokenBatch(list[dependencies.SourceToken]):
			def __init__(self, values: list[dependencies.SourceToken]) -> None:
				nonlocal live_batches, peak_batches
				super().__init__(values)
				live_batches += 1
				peak_batches = max(peak_batches, live_batches)
			def __del__(self) -> None:
				nonlocal live_batches
				live_batches -= 1
		def tracked_lex(source: str) -> list[dependencies.SourceToken]:
			return TokenBatch(real_lex(source))
		with mock.patch.object(dependencies, "lex_gdscript", side_effect=tracked_lex):
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(modules, []),
				contract_valid=True,
			)
		self.assertEqual(analysis["status"], "complete")
		self.assertLessEqual(peak_batches, 1)
		self.assertEqual(live_batches, 0)

	def test_review_163_path_role_traversals_share_one_entry_budget(self) -> None:
		modules = [self._module("first"), self._module("second")]
		self._set_modules(modules)
		(self.project_root / "features/first/main.gd").write_text("extends Node\n", encoding="utf-8")
		(self.project_root / "features/second/main.gd").write_text("extends Node\n", encoding="utf-8")
		with mock.patch.object(dependencies, "MAX_DEPENDENCY_FILES", 1):
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(
					modules,
					[
						{"path": "res://features/first", "role": "scan_root"},
						{"path": "res://features/second", "role": "scan_root"},
					],
				),
				contract_valid=True,
			)
		self.assertTrue(analysis["truncated"])
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual([item["status"] for item in analysis["path_roles"]], ["complete", "partial"])

	def test_review_163_path_role_failed_enumeration_keeps_consumed_entry_budget(self) -> None:
		modules = [self._module("first"), self._module("second")]
		self._set_modules(modules)
		first_root = self.project_root / "features/first"
		(first_root / "payload.txt").write_text("first\n", encoding="utf-8")
		(self.project_root / "features/second/payload.txt").write_text("second\n", encoding="utf-8")
		real_scan = dependencies._scandir_pinned_directory
		failed_after_enumeration = False
		def fail_first_scan_after_enumeration(path: Path, *args: object, **kwargs: object) -> object:
			nonlocal failed_after_enumeration
			result = real_scan(path, *args, **kwargs)
			if path == first_root and not failed_after_enumeration:
				failed_after_enumeration = True
				raise OSError("directory identity drifted after enumeration")
			return result
		with (
			mock.patch.object(dependencies, "MAX_DEPENDENCY_FILES", 1),
			mock.patch.object(
				dependencies,
				"_scandir_pinned_directory",
				side_effect=fail_first_scan_after_enumeration,
			),
		):
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(
					modules,
					[
						{"path": "res://features/first", "role": "scan_root"},
						{"path": "res://features/second", "role": "scan_root"},
					],
				),
				contract_valid=True,
			)
		self.assertTrue(failed_after_enumeration)
		self.assertTrue(analysis["truncated"])
		self.assertEqual(
			[item["status"] for item in analysis["path_roles"]],
			["partial", "partial"],
		)

	def test_review_163_collection_pin_rejects_same_size_source_replacement(self) -> None:
		modules = [self._module("consumer"), self._module("shared")]
		self._set_modules(modules)
		shared_source = "class_name SharedType\nextends RefCounted\n"
		shared_path = self.project_root / "features/shared/shared_type.gd"
		shared_path.write_text(
			shared_source,
			encoding="utf-8",
		)
		consumer_path = self.project_root / "features/consumer/main.gd"
		mutated_source = "extends Node\nvar value: SharedType\n"
		original_source = "extends Node\n#" + ("x" * (len(mutated_source) - len("extends Node\n#\n"))) + "\n"
		self.assertEqual(len(original_source.encode("utf-8")), len(mutated_source.encode("utf-8")))
		consumer_path.write_text(original_source, encoding="utf-8")
		replacement_path = self.project_root / "same-size-replacement.tmp"
		real_collect = dependencies._collect_target_files
		replaced = False
		def collect_then_replace(project_root: Path, plan: dependencies.TargetOwnershipPlan) -> dict[str, object]:
			nonlocal replaced
			result = real_collect(project_root, plan)
			replacement_path.write_text(mutated_source, encoding="utf-8")
			os.replace(replacement_path, consumer_path)
			replaced = True
			return result
		with mock.patch.object(dependencies, "_collect_target_files", side_effect=collect_then_replace):
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(modules, []),
				contract_valid=True,
			)
		self.assertTrue(replaced)
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["edges"], [])

	def test_review_163_collection_pin_rejects_growth_beyond_source_budget(self) -> None:
		modules = [self._module("consumer"), self._module("shared")]
		self._set_modules(modules)
		shared_source = "class_name SharedType\nextends RefCounted\n"
		shared_path = self.project_root / "features/shared/shared_type.gd"
		shared_path.write_text(
			shared_source,
			encoding="utf-8",
		)
		consumer_path = self.project_root / "features/consumer/main.gd"
		original_source = "extends Node\n"
		consumer_path.write_text(original_source, encoding="utf-8")
		mutated_source = "extends Node\n" + ("# padding\n" * 20) + "var value: SharedType\n"
		captured_budget = consumer_path.stat().st_size + shared_path.stat().st_size
		real_collect = dependencies._collect_target_files
		grew_after_collection = False
		def collect_then_grow(project_root: Path, plan: dependencies.TargetOwnershipPlan) -> dict[str, object]:
			nonlocal grew_after_collection
			result = real_collect(project_root, plan)
			consumer_path.write_text(mutated_source, encoding="utf-8")
			grew_after_collection = True
			return result
		with (
			mock.patch.object(dependencies, "MAX_DEPENDENCY_BYTES", captured_budget),
			mock.patch.object(dependencies, "_collect_target_files", side_effect=collect_then_grow),
		):
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(modules, []),
				contract_valid=True,
			)
		self.assertTrue(grew_after_collection)
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["scanned_byte_count"], captured_budget)
		self.assertEqual(analysis["edges"], [])

	def test_review_164_invalid_utf8_still_consumes_source_byte_budget(self) -> None:
		invalid = b"extends Node\n# \xff\n"
		(self.project_root / "invalid.gd").write_bytes(invalid)
		analysis = api_policy.analyze_api_package_policy(
			self.project_root,
			load_contract(self.project_root),
		)
		self.assertEqual(analysis["unreadable_script_count"], 1)
		self.assertEqual(analysis["scanned_script_bytes"], len(invalid))
		self.assertEqual(analysis["status"], "partial")

	def test_review_164_failed_read_consumes_budget_before_next_script(self) -> None:
		payload = b"extends Node\n"
		(self.project_root / "first.gd").write_bytes(payload)
		(self.project_root / "second.gd").write_bytes(payload)
		real_read = api_policy.read_bounded_bytes
		read_calls: list[str] = []
		read_limits: list[int] = []
		def read_then_fail(path: Path, max_bytes: int) -> bytes:
			read_calls.append(path.name)
			read_limits.append(max_bytes)
			real_read(path, max_bytes)
			raise ValueError("script identity drifted after bounded read")
		with mock.patch.object(api_policy, "read_bounded_bytes", side_effect=read_then_fail):
			analysis = api_policy.analyze_api_package_policy(
				self.project_root,
				load_contract(self.project_root),
				max_source_bytes=len(payload),
			)
		self.assertEqual(read_calls, ["first.gd"])
		self.assertEqual(read_limits, [len(payload)])
		self.assertEqual(analysis["scanned_script_bytes"], len(payload))
		self.assertEqual(analysis["unreadable_script_count"], 1)
		self.assertTrue(analysis["source_scan_truncated"])
		self.assertEqual(analysis["source_scan_truncation_reason"], "byte_budget")

	def test_review_164_observation_evidence_is_bounded_during_scanning(self) -> None:
		(self.project_root / "many.gd").write_text(
			"extends Node\n" + "\n".join("var value_%d := Gf" % index for index in range(20)) + "\n",
			encoding="utf-8",
		)
		with (
			mock.patch.object(api_policy, "MAX_OBSERVATION_EVIDENCE", 1),
			mock.patch.object(api_policy, "MAX_ACTIONABLE_EVIDENCE", 1),
			mock.patch.object(api_policy, "_without_order", wraps=api_policy._without_order) as strip_order,
		):
			analysis = api_policy.analyze_api_package_policy(
				self.project_root,
				load_contract(self.project_root),
			)
		self.assertEqual(analysis["observation_count"], 20)
		self.assertTrue(analysis["observations_truncated"])
		self.assertEqual(len(analysis["observations"]), 1)
		self.assertLessEqual(strip_order.call_count, 2)

	def test_review_164_script_identity_is_rechecked_before_complete(self) -> None:
		script_path = self.project_root / "race.gd"
		script_path.write_text("extends Node\nvar allowed := Gf\n", encoding="utf-8")
		real_lex = dependencies.lex_gdscript
		mutated = False
		def mutate_after_read(source: str) -> list[dependencies.SourceToken]:
			nonlocal mutated
			if not mutated and "var allowed" in source:
				mutated = True
				script_path.write_text(
					"extends Node\nvar forbidden := GFProjectLayoutAnalyzer.new()\n",
					encoding="utf-8",
				)
			return real_lex(source)
		with mock.patch.object(dependencies, "lex_gdscript", side_effect=mutate_after_read):
			analysis = api_policy.analyze_api_package_policy(
				self.project_root,
				load_contract(self.project_root),
			)
		self.assertTrue(mutated)
		self.assertEqual(analysis["status"], "partial")
		self.assertEqual(analysis["script_identity_drift_count"], 1)

	def test_review_164_test_scripts_are_counted_before_read_attempts(self) -> None:
		test_root = self.project_root / "tests"
		test_root.mkdir()
		(test_root / "oversized.gd").write_text("extends Node\n" + "# padding\n" * 20, encoding="utf-8")
		(test_root / "invalid.gd").write_bytes(b"extends Node\n# \xff\n")
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["source_domains"] = [{"root": "res://tests", "domain": "test"}]
		contract_path.write_text(json.dumps(contract), encoding="utf-8")
		analysis = api_policy.analyze_api_package_policy(
			self.project_root,
			load_contract(self.project_root),
			max_script_bytes=32,
		)
		self.assertEqual(analysis["script_count"], 2)
		self.assertEqual(analysis["test_script_count"], 2)
		self.assertEqual(analysis["scanned_script_count"], 0)
		self.assertEqual(analysis["skipped_large_script_count"], 1)
		self.assertEqual(analysis["unreadable_script_count"], 1)

	def test_review_164_source_tree_has_an_independent_entry_budget(self) -> None:
		for index in range(4):
			(self.project_root / f"empty/tree_{index}/leaf").mkdir(parents=True)
		analysis = api_policy.analyze_api_package_policy(
			self.project_root,
			load_contract(self.project_root),
			max_entries=3,
		)
		self.assertEqual(analysis["status"], "partial")
		self.assertTrue(analysis["source_scan_truncated"])
		self.assertEqual(analysis["source_scan_truncation_reason"], "entry_budget")
		self.assertLessEqual(analysis["source_entry_count"], 3)

	def test_review_164_api_catalog_rejects_nonpublic_owner_visibility(self) -> None:
		baseline = build_gf_ai_developer_kit.render_api_index()
		for invalid_visibility in ("private", None, 7):
			with self.subTest(visibility=invalid_visibility):
				api_index = copy.deepcopy(baseline)
				api_index["autoloads"]["Gf"]["visibility"] = invalid_visibility
				payload = {key: value for key, value in api_index.items() if key != "source_digest"}
				api_index["source_digest"] = paths.sha256_bytes(paths.canonical_json_bytes(payload))
				analysis = api_policy.analyze_api_package_policy(
					self.project_root,
					load_contract(self.project_root),
					api_index=api_index,
				)
				self.assertEqual(analysis["status"], "catalog_invalid")
				self.assertTrue(any("visibility" in issue for issue in analysis["catalog_issues"]))

	def test_review_170_gdignore_prunes_before_descendant_entry_budget(self) -> None:
		ignored_root = self.project_root / "z_ignored"
		ignored_root.mkdir()
		(ignored_root / ".gdignore").write_text("", encoding="utf-8")
		(ignored_root / "generated.gd").write_text("extends Node\n", encoding="utf-8")
		(ignored_root / "payload.txt").write_text("generated\n", encoding="utf-8")
		(self.project_root / "visible.gd").write_text("extends Node\n", encoding="utf-8")
		root_entry_count = sum(1 for _entry in os.scandir(self.project_root))

		analysis = api_policy.analyze_api_package_policy(
			self.project_root,
			load_contract(self.project_root),
			max_entries=root_entry_count + 1,
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertEqual(analysis["ignored_directory_count"], 1)
		self.assertFalse(analysis["source_scan_truncated"])
		self.assertEqual(analysis["script_count"], 1)
		self.assertEqual(analysis["scanned_script_count"], 1)
		self.assertEqual(analysis["source_entry_count"], root_entry_count + 1)

	def test_review_170_unrelated_non_script_special_file_is_ignored(self) -> None:
		special_path = self.project_root / "runtime.pipe"
		special_path.write_text("placeholder\n", encoding="utf-8")
		(self.project_root / "main.gd").write_text("extends Node\n", encoding="utf-8")
		real_lstat = Path.lstat
		def lstat_with_special_file(path: Path, *args: object, **kwargs: object) -> Any:
			metadata = real_lstat(path, *args, **kwargs)
			if path != special_path:
				return metadata
			special_metadata = mock.Mock()
			special_metadata.st_mode = stat.S_IFIFO | 0o600
			special_metadata.st_file_attributes = int(
				getattr(metadata, "st_file_attributes", 0) or 0
			)
			return special_metadata

		with mock.patch.object(Path, "lstat", autospec=True, side_effect=lstat_with_special_file):
			analysis = api_policy.analyze_api_package_policy(
				self.project_root,
				load_contract(self.project_root),
			)

		self.assertEqual(analysis["status"], "complete")
		self.assertTrue(analysis["complete"])
		self.assertEqual(analysis["unsafe_directory_count"], 0)
		self.assertEqual(analysis["script_count"], 1)
		self.assertEqual(analysis["scanned_script_count"], 1)

	def test_review_170_gd_shaped_special_file_remains_unsafe(self) -> None:
		special_path = self.project_root / "poison.GD"
		special_path.write_text("extends Node\n", encoding="utf-8")
		real_lstat = Path.lstat
		def lstat_with_special_file(path: Path, *args: object, **kwargs: object) -> Any:
			metadata = real_lstat(path, *args, **kwargs)
			if path != special_path:
				return metadata
			special_metadata = mock.Mock()
			special_metadata.st_mode = stat.S_IFIFO | 0o600
			special_metadata.st_file_attributes = int(
				getattr(metadata, "st_file_attributes", 0) or 0
			)
			return special_metadata

		with mock.patch.object(Path, "lstat", autospec=True, side_effect=lstat_with_special_file):
			analysis = api_policy.analyze_api_package_policy(
				self.project_root,
				load_contract(self.project_root),
			)

		self.assertEqual(analysis["status"], "partial")
		self.assertFalse(analysis["complete"])
		self.assertEqual(analysis["unsafe_script_path_count"], 1)
		self.assertEqual(analysis["script_count"], 1)
		self.assertEqual(analysis["scanned_script_count"], 0)

	def test_review_170_class_discovery_does_not_lex_non_gd_twice(self) -> None:
		modules = [self._module("consumer", allowed=["shared"]), self._module("shared")]
		self._set_modules(modules)
		(self.project_root / "features/consumer/main.gd").write_text(
			"extends Node\n",
			encoding="utf-8",
		)
		for name in ("material.tres", "scene.tscn"):
			(self.project_root / f"features/consumer/{name}").write_text(
				'[ext_resource type="Resource" path="res://features/shared/data.tres" id="1"]\n',
				encoding="utf-8",
			)
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "features/consumer/main.gdshader").write_text(
			'#include "res://features/shared/common.gdshaderinc"\n',
			encoding="utf-8",
		)
		(self.project_root / "features/shared/common.gdshaderinc").write_text(
			"#define COMMON 1\n",
			encoding="utf-8",
		)
		expected_resource_lexes = 3
		expected_shader_lexes = 2
		with (
			mock.patch.object(
				dependencies,
				"lex_resource_text",
				wraps=dependencies.lex_resource_text,
			) as resource_lex,
			mock.patch.object(
				dependencies,
				"lex_shader_text",
				wraps=dependencies.lex_shader_text,
			) as shader_lex,
		):
			analysis = dependencies.analyze_module_dependencies(
				self.project_root,
				self._issue_96_dependency_contract(modules, []),
				contract_valid=True,
			)

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(resource_lex.call_count, expected_resource_lexes)
		self.assertEqual(shader_lex.call_count, expected_shader_lexes)
		self.assertEqual(analysis["edges"][0]["source_module"], "consumer")
		self.assertEqual(analysis["edges"][0]["target_module"], "shared")
		self.assertEqual(analysis["edges"][0]["kinds"], ["resource_field", "shader_include"])

	def test_review_170_shader_lexer_uses_bounded_line_prefix_work(self) -> None:
		class BoundedPrefixSource(str):
			def rfind(
				self,
				substring: str,
				start: int = 0,
				end: int | None = None,
			) -> int:
				if substring == "\n" and start == 0:
					raise AssertionError("shader lexing rescanned a growing line prefix")
				if end is None:
					return super().rfind(substring, start)
				return super().rfind(substring, start, end)

			def __getitem__(self, key: int | slice) -> str:
				if isinstance(key, slice):
					start, stop, step = key.indices(len(self))
					if step == 1 and stop - start > 32:
						raise AssertionError("shader lexing copied a growing line prefix")
				return super().__getitem__(key)

		ordinary_line = " ".join('"value"' for _index in range(256))
		source = BoundedPrefixSource(
			ordinary_line
			+ '\n  #include   "res://features/shared/common.gdshaderinc"\n'
			+ '#define LABEL "res://features/shared/not-an-include.tres"\n'
		)

		tokens = dependencies.lex_shader_text(source)
		include_tokens = [token for token in tokens if token.kind == "shader_include"]

		self.assertEqual(len(include_tokens), 1)
		self.assertEqual(
			include_tokens[0].value,
			"res://features/shared/common.gdshaderinc",
		)

	def test_review_170_raw_load_literals_preserve_backslash_separators(self) -> None:
		modules = [self._module("consumer", allowed=["shared"]), self._module("shared")]
		self._set_modules(modules)
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		(self.project_root / "features/consumer/main.gd").write_text(
			'extends Node\nvar first = load(r"res://features\\shared\\data.tres")\n'
			'var second = ResourceLoader.load(r"res://features\\shared\\data.tres")\n',
			encoding="utf-8",
		)

		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(modules, []),
			contract_valid=True,
		)

		self.assertEqual(analysis["status"], "complete")
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual(analysis["edges"][0]["source_module"], "consumer")
		self.assertEqual(analysis["edges"][0]["target_module"], "shared")
		self.assertEqual(analysis["edges"][0]["kinds"], ["resource_load"])
		self.assertEqual(analysis["edges"][0]["reference_count"], 2)
		self.assertEqual(analysis["unowned_reference_count"], 0)
		self.assertEqual(analysis["advisory_reference_count"], 0)

	def test_review_170_raw_escaped_quote_does_not_swallow_following_load(self) -> None:
		modules = [self._module("consumer", allowed=["shared"]), self._module("shared")]
		self._set_modules(modules)
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		source = (
			"extends Node\n"
			r'var ordinary = "prefix\"suffix"' + "\n"
			r'var label = r"prefix\"suffix"' + "\n"
			'var value = load("res://features/shared/data.tres")\n'
		)
		(self.project_root / "features/consumer/main.gd").write_text(source, encoding="utf-8")

		tokens = dependencies.lex_gdscript(source)
		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(modules, []),
			contract_valid=True,
		)

		self.assertEqual(next(token.value for token in tokens if token.raw), r'prefix\"suffix')
		self.assertIn('prefix"suffix', [token.value for token in tokens if not token.raw])
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual(analysis["edges"][0]["kinds"], ["resource_load"])
		self.assertEqual(analysis["edges"][0]["reference_count"], 1)

	def test_review_170_raw_triple_escaped_delimiter_preserves_following_load(self) -> None:
		modules = [self._module("consumer", allowed=["shared"]), self._module("shared")]
		self._set_modules(modules)
		(self.project_root / "features/shared/data.tres").write_text(
			"[gd_resource format=3]\n",
			encoding="utf-8",
		)
		source = (
			"extends Node\n"
			r'var label = r"""prefix\"""suffix"""' + "\n"
			'var value = load("res://features/shared/data.tres")\n'
		)
		(self.project_root / "features/consumer/main.gd").write_text(source, encoding="utf-8")

		tokens = dependencies.lex_gdscript(source)
		analysis = dependencies.analyze_module_dependencies(
			self.project_root,
			self._issue_96_dependency_contract(modules, []),
			contract_valid=True,
		)

		self.assertEqual(next(token.value for token in tokens if token.raw), r'prefix\"""suffix')
		self.assertEqual(len(analysis["edges"]), 1)
		self.assertEqual(analysis["edges"][0]["kinds"], ["resource_load"])
		self.assertEqual(analysis["edges"][0]["reference_count"], 1)

	def test_review_170_raw_backslash_runs_preserve_delimiter_parity(self) -> None:
		resource_path = "res://features/shared/data.tres"
		cases = (
			(
				"single_even",
				'r"single_even' + ("\\" * 2) + '"',
				"single_even" + ("\\" * 2),
			),
			(
				"single_odd",
				'r"single_odd' + ("\\" * 3) + '"quoted"',
				"single_odd" + ("\\" * 3) + '"quoted',
			),
			(
				"triple_even",
				'r"""triple_even' + ("\\" * 2) + '"""',
				"triple_even" + ("\\" * 2),
			),
			(
				"triple_odd",
				'r"""triple_odd' + ("\\" * 3) + '"""quoted"""',
				"triple_odd" + ("\\" * 3) + '"""quoted',
			),
		)
		for label, literal, expected_value in cases:
			with self.subTest(case=label):
				source = (
					"extends Node\nvar label = " + literal + "\n"
					f'var value = load("{resource_path}")\n'
				)
				tokens = dependencies.lex_gdscript(source)
				raw_token = next(token for token in tokens if token.raw)
				load_index = next(
					index
					for index, token in enumerate(tokens)
					if token.kind == "string" and token.value == resource_path
				)

				self.assertEqual(raw_token.value, expected_value)
				self.assertEqual(
					dependencies.gdscript_string_reference_kind(tokens, load_index),
					"resource_load",
				)

	def _enable_network_feedback(self) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["feedback"]["allow_network_submission"] = True
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

	def _set_modules(self, modules: list[dict[str, object]]) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["modules"] = modules
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")
		for module in modules:
			for root in module["roots"]:
				(self.project_root / str(root).removeprefix("res://")).mkdir(parents=True, exist_ok=True)

	def _set_adapter_boundaries(self, adapters: list[dict[str, object]]) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["framework"]["adapter_boundaries"] = adapters
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

	def _set_owned_resources(self, paths: list[str]) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["owned_resources"] = paths
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

	def _set_documentation_roots(self, roots: list[str]) -> None:
		contract_path = self.project_root / ".gf/project_contract.json"
		contract = json.loads(contract_path.read_text(encoding="utf-8"))
		contract["architecture"]["documentation_roots"] = roots
		contract_path.write_text(json.dumps(contract, ensure_ascii=False), encoding="utf-8")

	@staticmethod
	def _issue_96_dependency_contract(
		modules: list[dict[str, object]],
		path_roles: list[dict[str, str]],
	) -> dict[str, object]:
		return {
			"architecture": {
				"modules": modules,
				"owned_resources": [],
				"path_roles": path_roles,
			},
			"framework": {"adapter_boundaries": []},
		}

	@staticmethod
	def _module(
		module_id: str,
		*,
		allowed: list[str] | None = None,
		forbidden: list[str] | None = None,
		ownership: str = "project",
		root: str = "",
	) -> dict[str, object]:
		return {
			"id": module_id,
			"responsibility": f"{module_id} test module",
			"roots": [root or f"res://features/{module_id}"],
			"allowed_dependencies": list(allowed or []),
			"forbidden_dependencies": list(forbidden or []),
			"ownership": ownership,
		}

	@staticmethod
	def _adapter(adapter_id: str) -> dict[str, object]:
		return {
			"id": adapter_id,
			"provider": "test",
			"project_root": f"res://adapters/{adapter_id}",
			"responsibility": f"{adapter_id} test adapter",
		}

	@staticmethod
	def _framework_bug_candidate() -> dict[str, object]:
		return {
			"schema_version": 1,
			"title": "Operation completes twice",
			"intent": "contract_violation",
			"contract_reference": "The operation lifecycle guarantees one terminal callback.",
			"summary": "A minimal project observes two terminal callbacks.",
			"expected": "One terminal callback.",
			"actual": "Two terminal callbacks.",
			"reproduction_steps": ["Start and cancel one operation."],
			"evidence": [],
			"environment": {
				"godot_version": "4.5",
				"gf_version": "",
				"platform": "Windows",
				"packages": ["gf.kernel"],
			},
			"suspected_scope": "framework",
			"requested_change": "",
			"impact": "high",
			"workaround": "",
		}


if __name__ == "__main__":
	unittest.main(verbosity=2)
