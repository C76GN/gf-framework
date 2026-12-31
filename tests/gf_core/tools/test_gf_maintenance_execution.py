#!/usr/bin/env python3
"""验证维护命令的执行、超时、输出证据和清理，覆盖多个执行者交接时的失败分支。"""

from __future__ import annotations

import argparse
import contextlib
import concurrent.futures
import copy
import hashlib
import inspect
import io
import json
import math
import os
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import xml.etree.ElementTree as ET
from dataclasses import FrozenInstanceError
from dataclasses import replace
from pathlib import Path
from types import ModuleType
from unittest import mock


ROOT = Path(__file__).resolve().parents[3]
TOOLS_ROOT = ROOT / "tools"
if str(ROOT) not in sys.path:
	sys.path.insert(0, str(ROOT))
if str(TOOLS_ROOT) not in sys.path:
	sys.path.insert(0, str(TOOLS_ROOT))

from gf_test_environment import patched_environment  # noqa: E402

import gdscript_lsp_diagnostics
import gf_branch_workflow
import gf_executable_resolution
import gf_godot_process
import gf_gut_lifecycle_smoke
import gf_maintenance
import gf_maintenance_commands
import gf_maintenance_rendering
import gf_mcp_server
import gf_path_security
import gf_process_authority
import gf_process_supervisor
import gf_project_layout_profile
import gf_validation_catalog
import gf_validation_contracts
import gf_validation_inputs
import gf_workspace_snapshot


def _frozen_process_environment(
	environment: dict[str, str] | None = None,
) -> gf_process_authority.FrozenProcessEnvironment:
	return gf_process_authority.FrozenProcessEnvironment.capture(
		dict(os.environ) if environment is None else environment
	)


def _frozen_process_authority(
	environment: dict[str, str] | None = None,
) -> gf_process_authority.FrozenProcessAuthority:
	return gf_process_authority.freeze_process_authority(
		_frozen_process_environment(environment),
		cwd=ROOT,
	)


_SHARED_PROCESS_AUTHORITY = _frozen_process_authority()


def _fixture_process_lease_facade(
	*,
	deadline: float | None = None,
	backend: object | None = None,
) -> gf_process_supervisor.SupervisedProcessLease:
	started_at = time.perf_counter()
	lease_deadline = started_at + 5.0 if deadline is None else deadline
	backend = mock.Mock() if backend is None else backend
	backend.command = ("fixture",)
	backend.cwd = ROOT
	backend.started_at = started_at
	backend.deadline = lease_deadline
	backend.cleanup_reserve_seconds = 1.0
	backend.operation_deadline = lease_deadline - 1.0
	backend.pid = 7319
	return gf_process_supervisor.SupervisedProcessLease._from_backend(backend)


class TestEnvironmentIsolationTests(unittest.TestCase):
	def test_empty_name_created_in_scope_does_not_escape_nested_restoration(self) -> None:
		# Inner restoration can materialize an empty variable missing on initial entry.
		program = """
import os, subprocess, sys
from gf_test_environment import patched_environment

def observe():
    child = subprocess.check_output([sys.executable, "-B", "-c",
        "import os; print(repr(os.environ.get('GIT_DIR')))"], text=True)
    git = subprocess.run(["git", "rev-parse", "--is-inside-work-tree"],
                         text=True, capture_output=True)
    print(repr(os.environ.get("GIT_DIR")), child.strip(), git.returncode, git.stdout.strip())

for delete in (False, True):
    try:
        with patched_environment({}):
            os.environ["GIT_DIR"] = ""
            with patched_environment({}):
                pass
            if delete:
                del os.environ["GIT_DIR"]
                raise RuntimeError("leave outer")
    except RuntimeError as exc:
        if str(exc) != "leave outer":
            raise
    observe()
"""
		env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
		with tempfile.TemporaryDirectory() as directory:
			subprocess.run(["git", "init", "-q", directory], env=env, check=True)
			output = subprocess.check_output(
				[sys.executable, "-B", "-c", program], cwd=directory,
				env=dict(env, PYTHONPATH=str(TOOLS_ROOT)), text=True,
			)
		self.assertEqual(output.splitlines(), ["None None 0 true"] * 2)

	def test_nested_exception_restores_what_a_real_child_inherits(self) -> None:
		# The parent provides a genuinely empty variable in the process block.
		# Reading os.environ in the patched interpreter alone misses this regression.
		program = """
import os
import subprocess
import sys
from unittest import mock
from gf_test_environment import patched_environment

def observe():
    return subprocess.check_output([
        sys.executable, "-B", "-c",
        "import os; print(repr(os.environ.get('GF_TEST_INHERITED')))"
    ], text=True).strip()

print(observe())
try:
    simulated = "nt" if os.name != "nt" else "posix"
    with mock.patch.object(os, "name", simulated), patched_environment({"GF_TEST_INHERITED": "outer"}):
        try:
            with patched_environment({"GF_TEST_INHERITED": ""}, clear=True):
                print(observe())
                raise RuntimeError("leave inner")
        finally:
            print(observe())
except RuntimeError as error:
    if str(error) != "leave inner":
        raise
print(observe())
"""
		output = subprocess.check_output(
			[sys.executable, "-B", "-c", program],
			cwd=TOOLS_ROOT,
			env=dict(os.environ, GF_TEST_INHERITED=""),
			text=True,
		)
		self.assertEqual(output.splitlines(), ["''", "''", "'outer'", "''"])

	def test_absent_empty_and_nonempty_variables_follow_both_sides_of_every_scope(self) -> None:
		# Observe the process block with no explicit subprocess env on every transition.
		program = """
import json, os, subprocess, sys
from gf_test_environment import patched_environment

keys = ["GF_CASE_ABSENT", "GF_CASE_EMPTY", "GF_CASE_TEXT"]
def read():
    return [os.environ.get(key) for key in keys]

def observe():
    command = "import json, os; print(json.dumps([os.environ.get(k) for k in " + repr(keys) + "]))"
    inherited = json.loads(subprocess.check_output([sys.executable, "-B", "-c", command]))
    print(json.dumps([read(), inherited]))

observe()
try:
    with patched_environment(dict.fromkeys(keys, "")):
        observe()
        with patched_environment({}, clear=True):
            observe()
            with patched_environment(dict.fromkeys(keys, "inside")):
                observe()
            observe()
        observe()
        raise RuntimeError("unwind")
except RuntimeError as exc:
    if str(exc) != "unwind":
        raise
observe()
"""
		env = dict(os.environ, GF_CASE_EMPTY="", GF_CASE_TEXT="before")
		env.pop("GF_CASE_ABSENT", None)
		result = subprocess.check_output(
			[sys.executable, "-B", "-c", program], cwd=TOOLS_ROOT, env=env, text=True,
		)
		initial = [None, "", "before"]
		empty = [""] * 3
		missing = [None] * 3
		states = [initial, empty, missing, ["inside"] * 3, missing, empty, initial]
		self.assertEqual([json.loads(line) for line in result.splitlines()], [[state, state] for state in states])


class BranchWorkflowTests(unittest.TestCase):
	def setUp(self) -> None:
		self.policy, issues = gf_maintenance.gf_repository_policy.load_repository_policy()
		self.assertEqual(issues, [])
		self.main = "a" * 40
		self.develop = "b" * 40
		self.head = "c" * 40
		self.versions = {
			self.main: "12.0.0",
			self.develop: "13.0.0-dev.0",
			self.head: "13.0.0-dev.0",
		}
		self.history = mock.Mock(spec=gf_branch_workflow.BranchHistory)
		self.history.branch_commit.side_effect = {"main": self.main, "develop": self.develop}.__getitem__
		self.history.find_branch_commit.return_value = self.develop
		self.history.version.side_effect = self.versions.__getitem__
		self.history.development_baseline.side_effect = lambda commit: self.baselines.get(commit)
		self.baselines = {self.develop: dict(self.policy["development_api_baseline"])}
		self.history.has_tag.return_value = False
		self.history.merge_bases.return_value = [self.main]
		self.parents = {self.develop: {self.main}, self.head: {self.main, self.develop}}
		self.history.contains.side_effect = lambda descendant, ancestor: (
			descendant == ancestor or ancestor in self.parents.get(descendant, set())
		)
		self.published_versions = {"12.0.0"}
		self.require_published = mock.Mock(side_effect=self.require_official_release)

	def require_official_release(self, version: str) -> None:
		if version not in self.published_versions:
			raise gf_branch_workflow.UnpublishedReleaseError(f"Unpublished {version}")

	def route(self, base: str, head_ref: str, version: str, *, internal: bool = True) -> str | None:
		return gf_branch_workflow.validate_pull_route(
			self.policy, self.history, base_ref=base, head_ref=head_ref,
			base_sha=self.main if base == "main" else self.develop, head_sha=self.head,
			internal=internal, merged_version=version, require_published=self.require_published,
		)

	def test_cutover_requires_release_branch_then_official_publication(self) -> None:
		self.versions[self.main] = "12.0.0-dev.0"
		self.published_versions.clear()
		self.assertIsNone(self.route("main", "fix/before-cutover", "12.0.0-dev.1"))
		self.assertIsNone(self.route("main", "release/ordinary-fork", "12.0.0-dev.1", internal=False))
		self.require_published.assert_not_called()
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "Publish 12.0.0"):
			self.route("develop", "fix/too-early", "13.0.0-dev.0")
		self.versions[self.head] = "12.0.0"
		self.history.find_branch_commit.return_value = None
		self.assertEqual(self.route("main", "release/12.0.0", "12.0.0"), "12.0.0")

		self.versions[self.main] = "12.0.0"
		self.baselines.clear()
		self.policy["development_api_baseline"]["commit"] = self.main
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "Unpublished"):
			self.route("develop", "fix/too-early", "13.0.0-dev.0")
		self.assertEqual(self.route("main", "release/12.0.0", "12.0.0"), "12.0.0")
		self.history.has_tag.return_value = True
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "tag already exists"):
			self.route("main", "release/12.0.0", "12.0.0")

	def test_develop_targets_exactly_the_next_major(self) -> None:
		self.assertIsNone(self.route("develop", "feat/next-major", "13.0.0-dev.1", internal=False))
		self.require_published.assert_not_called()
		for version in ("12.1.0-dev.0", "13.0.1-dev.0", "14.0.0-dev.0", "13.0.0"):
			with self.subTest(version=version), self.assertRaisesRegex(
				gf_branch_workflow.BranchWorkflowError, "develop must target 13.0.0",
			):
				self.route("develop", "feat/wrong-target", version)

	def test_main_routes_patch_and_major_only(self) -> None:
		self.versions[self.head] = "12.0.1"
		self.assertEqual(self.route("main", "hotfix/12.0.1", "12.0.1"), "12.0.1")
		self.history.has_tag.return_value = True
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "tag already exists"):
			self.route("main", "hotfix/12.0.1", "12.0.1")
		self.history.has_tag.return_value = False
		self.history.merge_bases.return_value = [self.develop]
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "without development ancestry"):
			self.route("main", "hotfix/12.0.1", "12.0.1")
		self.history.merge_bases.return_value = [self.main]
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "this repository"):
			self.route("main", "hotfix/12.0.1", "12.0.1", internal=False)
		for ref, version in (("fix/users", "12.0.1"), ("release/12.1.0", "12.1.0"), ("hotfix/12.0.2", "12.0.2")):
			with self.subTest(ref=ref), self.assertRaisesRegex(
				gf_branch_workflow.BranchWorkflowError, "main accepts release/13.0.0 or hotfix/12.0.1",
			):
				self.route("main", ref, version)

		self.versions[self.head] = "13.0.0"
		# 只有发布主题分支须同时包含两个长期分支的最新提交。
		self.parents[self.develop] = set()
		self.assertEqual(self.route("main", "release/13.0.0", "13.0.0"), "13.0.0")
		self.parents[self.head] = {self.main}
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "current develop tip"):
			self.route("main", "release/13.0.0", "13.0.0")
		self.parents[self.head] = {self.develop}
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "include the current main"):
			self.route("main", "release/13.0.0", "13.0.0")

	def test_develop_continues_after_patch_without_importing_main(self) -> None:
		self.versions[self.main] = "12.0.1"
		shared = "d" * 40
		self.history.merge_bases.return_value = [shared]
		self.parents[self.develop] = {shared}
		self.parents[self.head] = {self.develop, shared}
		self.assertIsNone(self.route("develop", "fix/development-fix", self.versions[self.head]))
		gf_branch_workflow.validate_branch_push(
			self.policy, self.history, "develop", self.develop, self.head, self.require_published,
		)
		self.require_published.assert_not_called()
		self.policy["development_api_baseline"] = {"tag": "12.0.1", "commit": self.main}
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "baseline is fixed"):
			self.route("develop", "fix/development-fix", self.versions[self.head])
		self.policy["development_api_baseline"] = self.baselines[self.develop]
		self.history.merge_bases.return_value = [self.main]
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "must not import"):
			self.route("develop", "fix/imported-stable", self.versions[self.head])
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "development topic branch"):
			self.route("develop", "sync/12.0.1", self.versions[self.head])

	def test_major_rollover_pins_the_release_without_merging_it(self) -> None:
		self.versions[self.main] = "13.0.0"
		self.versions[self.head] = "14.0.0-dev.0"
		shared = "d" * 40
		self.history.merge_bases.return_value = [shared]
		self.parents[self.develop] = {shared}
		self.parents[self.head] = {self.develop, shared}
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "via chore/start-14.0.0"):
			self.route("develop", "fix/before-rollover", "14.0.0-dev.0")
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "develop must target 14.0.0"):
			self.route("develop", "chore/start-14.0.0", "13.0.0-dev.0")
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "Pin the next"):
			self.route("develop", "chore/start-14.0.0", "14.0.0-dev.0")
		self.policy["development_api_baseline"] = {"tag": "13.0.0", "commit": self.main}
		with self.assertRaisesRegex(gf_branch_workflow.UnpublishedReleaseError, "Unpublished"):
			self.route("develop", "chore/start-14.0.0", "14.0.0-dev.0")
		self.published_versions.add("13.0.0")
		self.assertIsNone(self.route("develop", "chore/start-14.0.0", "14.0.0-dev.0"))
		gf_branch_workflow.validate_branch_push(
			self.policy, self.history, "develop", self.develop, self.head, self.require_published,
		)
		self.parents[self.head] = {shared}
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "preserve prior history"):
			gf_branch_workflow.validate_branch_push(
				self.policy, self.history, "develop", self.develop, self.head, self.require_published,
			)

	def test_develop_bootstrap_and_release_tag_require_the_actual_main_commit(self) -> None:
		gf_branch_workflow.validate_branch_push(
			self.policy, self.history, "develop", gf_branch_workflow.NEW_BRANCH_BEFORE_SHA,
			self.main, self.require_published,
		)
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "Create develop at the published"):
			gf_branch_workflow.validate_branch_push(
				self.policy, self.history, "develop", gf_branch_workflow.NEW_BRANCH_BEFORE_SHA,
				self.develop, self.require_published,
			)
		self.history.commit.return_value = self.main
		gf_branch_workflow.validate_release_tag(self.policy, self.history, "12.0.0")
		self.history.commit.return_value = self.head
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "current main release commit"):
			gf_branch_workflow.validate_release_tag(self.policy, self.history, "12.0.0")

	def test_recover_a_failed_tag_with_a_new_version_and_published_baseline(self) -> None:
		self.published_versions.clear()
		self.policy["abandoned_release_tags"] = {"12.0.0": self.main}
		self.versions[self.head] = "12.0.1"
		self.history.merge_bases.return_value = [self.develop]
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "without development ancestry"):
			self.route("main", "release/12.0.1", "12.0.1")
		self.history.merge_bases.return_value = [self.main]
		self.assertEqual(self.route("main", "release/12.0.1", "12.0.1"), "12.0.1")
		gf_branch_workflow.validate_branch_push(
			self.policy, self.history, "main", self.main, self.head, self.require_published,
		)
		self.published_versions.add("12.0.0")
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "official release 12.0.0 already exists"):
			self.route("main", "release/12.0.1", "12.0.1")

		failed = gf_maintenance.ApiBaselineRef("12.0.0", self.main)
		official = gf_maintenance.ApiBaselineRef("11.0.0", self.develop)
		with mock.patch.object(gf_maintenance, "read_annotated_semver_tags", return_value=(failed, official)):
			with mock.patch.object(gf_maintenance.gf_repository_policy, "load_repository_policy", return_value=(self.policy, [])):
				self.assertEqual(gf_maintenance.resolve_api_baseline_ref("12.0.1"), (official, ""))
				self.assertIsNone(gf_maintenance.resolve_api_baseline_ref("12.0.1", "12.0.0")[0])

	def test_develop_uses_its_own_abandoned_tag_history(self) -> None:
		self.baselines.clear()
		self.policy["abandoned_release_tags"] = {}
		self.history.git.return_value = '{"abandoned_release_tags": {}}'
		gf_maintenance.gf_repository_policy.audit_abandoned_tag_update(
			self.policy, self.history, "develop", self.develop,
		)
		self.history.git.assert_called_once_with("show", f"{self.develop}:.github/repository-policy.json")
		self.policy["abandoned_release_tags"] = {"12.0.1": self.main}
		with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "Only the recovery PR"):
			gf_maintenance.gf_repository_policy.audit_abandoned_tag_update(
				self.policy, self.history, "develop", self.develop,
			)

	def test_develop_protection_requires_its_own_push_on_the_shared_sha(self) -> None:
		policy_tool = gf_maintenance.gf_repository_policy
		run = {
			"display_title": policy_tool.make_full_validation_run_name(0, self.main, self.main, "main"),
			"head_branch": "main", "head_sha": self.main, "event": "push",
			"status": "completed", "conclusion": "success",
		}
		with mock.patch.object(policy_tool, "github_request", return_value={"workflow_runs": [run]}):
			with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "Full CI push run on develop"):
				policy_tool.require_development_push_ci(self.policy["repository"], "develop", self.main, "fixture")
			run["display_title"] = policy_tool.make_full_validation_run_name(0, self.main, self.main, "develop")
			run["head_branch"] = "develop"
			policy_tool.require_development_push_ci(self.policy["repository"], "develop", self.main, "fixture")

	def test_dual_protection_preflight_reaches_develop_ci_for_the_official_main_version(self) -> None:
		policy_tool = gf_maintenance.gf_repository_policy
		repository = self.policy["repository"]
		base_path = f"/repos/{repository}"
		tag_oid = "d" * 40
		self.history.git.return_value = tag_oid
		branch_data = {"commit": {"sha": self.main}}
		responses = {
			base_path: {"default_branch": "main"},
			f"{base_path}/branches/main": branch_data,
			f"{base_path}/branches/develop": branch_data,
			f"{base_path}/git/ref/tags/12.0.0": {"object": {"type": "tag", "sha": tag_oid}},
		}
		checks = {"check_runs": [{
			"name": name, "head_sha": self.main, "status": "completed", "conclusion": "success",
			"app": {"id": policy_tool.GITHUB_ACTIONS_APP_ID, "slug": "github-actions"},
		} for name in self.policy["required_status_checks"]]}

		def request(method, path, _token):
			self.assertEqual(method, "GET")
			return responses[path]

		with (
			patched_environment({"GH_TOKEN": "fixture"}),
			mock.patch.object(policy_tool, "BranchHistory", return_value=self.history),
			mock.patch.object(policy_tool, "github_request", side_effect=request),
			mock.patch.object(policy_tool, "fetch_required_check_runs", return_value=checks),
			mock.patch.object(policy_tool, "require_published_release") as published,
			mock.patch.object(policy_tool, "require_development_push_ci",
				side_effect=gf_branch_workflow.BranchWorkflowError("Missing develop push proof.")) as push_ci,
		):
			result = policy_tool.check_or_apply_remote_policy(self.policy, repository, True, include_develop=True)
		self.assertEqual(result["issues"], ["Missing develop push proof."])
		self.assertEqual(result["completed_mutations"], [])
		published.assert_called_once_with(repository, "12.0.0")
		push_ci.assert_called_once_with(repository, "develop", self.main, "fixture")

	def test_protection_head_drift_preserves_partial_write_accounting(self) -> None:
		policy_tool = gf_maintenance.gf_repository_policy
		mutations = []

		def request(method, path, _token, payload=None):
			if method == "PUT":
				payload["required_status_checks"]["contexts"] = list(self.policy["required_status_checks"])
				return payload
			self.assertEqual(method, "GET")
			return {"commit": {"sha": self.main if path.endswith("/main") else self.head}}

		with mock.patch.object(policy_tool, "github_request", side_effect=request):
			with self.assertRaisesRegex(gf_branch_workflow.BranchWorkflowError, "develop advanced"):
				policy_tool.apply_remote_policy(
					self.policy, self.policy["repository"], "fixture", mutations, include_develop=True,
					expected_branch_shas={"main": self.main, "develop": self.develop},
				)
		self.assertEqual(mutations, ["branch_protection", "development_branch_protection"])

	def test_ci_rejects_checkout_that_replaces_the_evidence_source(self) -> None:
		policy_tool = gf_maintenance.gf_repository_policy
		for file_name, verify, shard in (
			("ci.yml", lambda source: policy_tool.audit_ci_workflow(self.policy, source), "framework-checks"),
			("release.yml", policy_tool.audit_release_workflow, "release-framework-checks"),
		):
			with self.subTest(workflow=file_name):
				source = (ROOT / ".github/workflows" / file_name).read_text(encoding="utf-8")
				job = policy_tool.extract_ci_job_blocks(source)[0][shard]
				mutated_job = job.replace("          fetch-depth: 0", "          ref: refs/heads/main\n          fetch-depth: 0", 1)
				self.assertNotEqual(job, mutated_job)
				issues = verify(source.replace(job, mutated_job, 1))
				self.assertTrue(any(shard in issue and "Checkout" in issue for issue in issues), issues)


class RepositoryPolicyFileTests(unittest.TestCase):
	def test_release_gate_validates_manifest_command_without_installed_skills(self) -> None:
		policy_module = gf_maintenance.gf_repository_policy
		policy, issues = policy_module.load_repository_policy()
		self.assertEqual(issues, [])
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			for name in (
				"CONTRIBUTING.md", ".github/CODEOWNERS", ".github/PULL_REQUEST_TEMPLATE.md",
				".github/workflows/ci.yml", ".github/workflows/ci-manual.yml",
				".github/workflows/release.yml", "addons/gf/plugin.cfg",
			):
				target = root / name
				target.parent.mkdir(parents=True, exist_ok=True)
				target.write_bytes((ROOT / name).read_bytes())
			self.assertEqual(policy_module.audit_repository_files(policy, root), [])
			release = root / ".github/workflows/release.yml"
			source = release.read_text(encoding="utf-8")
			release.write_text(source.replace("--artifact-manifest ", "--unused-option "), encoding="utf-8")
			issues = policy_module.audit_repository_files(policy, root)
			self.assertTrue(
				any("Verify release metadata against built artifacts command" in issue for issue in issues),
				issues,
			)


class AssetScopeAuditTests(unittest.TestCase):
	def test_new_asset_requests_require_the_scope_argument(self):
		source = '''func run(assets: GFAssetUtility, scope: GFAssetScope) -> void:
	assets.load_async("res://missing.tres", null)
	assets.acquire_handle("res://missing_scope.tres")
	assets.acquire_handle("res://scoped.tres", scope)
	assets.load_async("res://scoped_async.tres", scope)
'''
		issues = gf_maintenance.audit_asset_lifecycle_text(source, "addons/gf/fixture.gd")
		self.assertEqual({item["target"] for item in issues}, {'"res://missing.tres"', '"res://missing_scope.tres"'})
		self.assertEqual({item["kind"] for item in issues}, {"missing_asset_scope"})

	def test_adapter_scope_positions_are_distinct_and_comments_are_not_calls(self):
		source = '''func run(assets: GFAssetUtility, resolver: GFResourceResolverUtility, registry: GFResourceRegistry, scope: GFAssetScope, other: OtherLoader) -> void:
	resolver.load_async(assets, &"good", scope)
	resolver.load_async(assets, &"bad", null)
	registry.request_entry_async(assets, &"entry", scope)
	registry.request_entry_async(assets, &"bad_entry", null)
	other.load_async("not an asset request")
	var text = "assets.acquire_handle(\\\"not code\\\")"
	# assets.acquire_handle("not code")
'''
		issues = gf_maintenance.audit_asset_lifecycle_text(source, "addons/gf/fixture.gd")
		self.assertEqual({item["target"] for item in issues}, {'&"bad"', '&"bad_entry"'})

	def test_multiline_request_and_parenthesized_null_are_checked(self):
		source = '''func run(assets: GFAssetUtility) -> void:
	assets.load_async(
		"res://missing.tres",
		(null)
	)
'''
		issues = gf_maintenance.audit_asset_lifecycle_text(source, "addons/gf/fixture.gd")
		self.assertEqual(len(issues), 1)
		self.assertEqual(issues[0]["line"], 2)

	def test_incomplete_source_is_visible_and_dynamic_types_are_not_guessed(self):
		issues = gf_maintenance.audit_asset_lifecycle_text('var broken = "unfinished', "addons/gf/fixture.gd")
		self.assertEqual(issues[0]["kind"], "asset_scope_scan_incomplete")
		self.assertEqual(gf_maintenance.audit_asset_lifecycle_text('unknown.load_async("path", null)\n', "addons/gf/fixture.gd"), [])


class OrdinaryCommandTests(unittest.TestCase):
	def test_path_hygiene_rejects_tracked_root_analysis_even_when_gitignored(self) -> None:
		clean_paths = ["ai_analysis_notes.md", "tests/fixtures/ai_analysis/example.json"]
		for tracked_entry in ("ai_analysis", "ai_analysis/reports/private.json", None):
			with self.subTest(tracked_entry=tracked_entry):
				tracked = clean_paths if tracked_entry is None else [*clean_paths, tracked_entry]
				with mock.patch.object(gf_maintenance, "read_git_paths", side_effect=[
					{"paths": tracked, "error": ""},
					{"paths": [], "error": ""},
				]):
					report = gf_maintenance.path_hygiene()
				self.assertEqual(report["ok"], tracked_entry is None)
				self.assertEqual(
					[(issue["kind"], issue["path"]) for issue in report["issues"]],
					[] if tracked_entry is None else [("tracked_ai_workspace", "ai_analysis")],
				)

	def test_described_commands_preserve_json_and_exit_behavior(self):
		parser = gf_maintenance.build_maintenance_cli_parser()
		for descriptor in gf_maintenance_commands.COMMANDS:
			for ok in (False, True):
				with self.subTest(command=descriptor.name, ok=ok):
					payload = {"ok": ok, "fixture": descriptor.action_id}
					output = io.StringIO()
					with mock.patch.object(gf_maintenance, "maintenance_in_process_adapter_registry", return_value={
						item.action_id: (lambda result=payload: result)
						for item in gf_maintenance_commands.COMMANDS
					}), contextlib.redirect_stdout(output):
						status = gf_maintenance.main(parser.parse_args(descriptor.arguments(json_output=True)), parser=parser)
					self.assertEqual(status, 0 if ok else 1)
					self.assertEqual(json.loads(output.getvalue()), payload)

	def test_missing_or_non_callable_handler_fails_before_dispatch(self):
		for adapters in ({}, {item.action_id: None for item in gf_maintenance_commands.COMMANDS}):
			with self.subTest(adapters=adapters), mock.patch.object(
				gf_maintenance, "maintenance_in_process_adapter_registry", return_value=adapters,
			), self.assertRaises(gf_validation_catalog.ValidationCatalogError):
				gf_maintenance.ordinary_command_bindings()

	def test_descriptions_have_no_execution_authority(self):
		for descriptor in gf_maintenance_commands.COMMANDS:
			self.assertEqual(set(vars(descriptor)), {"action_id", "help"})
			with self.assertRaises(FrozenInstanceError):
				descriptor.action_id = "untrusted"
		self.assertNotIn("test-only", gf_maintenance_commands.BY_ACTION["codeql_suppression_policy"].help)


class CodeQualityNativeAcceptanceTests(unittest.TestCase):
	def _acceptance_result(self, optimization: int, failure: str | None) -> tuple[int, dict]:
		path = ROOT / "tests/gf_core/tools/code_quality/run_native_acceptance.py"
		module = ModuleType("code_quality_acceptance_fixture")
		module.__file__ = str(path)
		with mock.patch.object(sys, "path", list(sys.path)):
			exec(compile(path.read_text(encoding="utf-8"), str(path), "exec", optimize=optimization), module.__dict__)
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			owned = root / "validation"
			owned.mkdir()
			for relative in (
				"addons/gf/tools/code_quality/fixture.gd",
				*(f"addons/gf/kernel/{dependency}" for dependency in module.CLI_KERNEL_FILES),
				"addons/gf/kernel/core/gf_data_value_capture.gd",
				"addons/gf/kernel/core/gf_cancellation_view.gd",
				"addons/gf/kernel/core/gf_cancellation_token.gd",
				"addons/gf/kernel/core/gf_variant_access.gd",
				"addons/gf/kernel/core/gf_report_value_codec.gd",
				"addons/gf/kernel/editor/gf_editor_workspace_ui.gd",
				"addons/gf/kernel/editor/gf_editor_background_request_task.gd",
				"addons/gf/kernel/editor/gf_editor_text.gd",
				"addons/gf/kernel/extension/gf_extension_id_validator.gd",
			):
				source = root / relative
				source.parent.mkdir(parents=True, exist_ok=True)
				source.write_text("extends RefCounted\n", encoding="utf-8")
			catalogs = (
				"addons/gf/editor_text_catalogs.json",
				"addons/gf/kernel/editor/editor_text.json",
				"addons/gf/tools/code_quality/editor/editor_text.json",
			)
			for relative in catalogs:
				source = root / relative
				source.parent.mkdir(parents=True, exist_ok=True)
				source.write_bytes((ROOT / relative).read_bytes())

			@contextlib.contextmanager
			def validation_directory(**kwargs):
				try:
					yield owned
				finally:
					if failure == "start":
						self.assertTrue(kwargs["cleanup_permitted"]())
				if failure == "cleanup":
					kwargs["cleanup_errors"].append("fixture cleanup failed")

			cases = iter((
				("clean", 0, "clean"),
				("selected-file", 2, "incomplete"),
				("project-progress", 0, "clean"),
				("missing-file-value", 2, "incomplete"),
				("unsafe-selected-file", 2, "incomplete"),
				("selection-with-help", 2, "incomplete"),
				("blocking-rule", 1, "violations"),
				("warning-only", 0, "violations"),
				("invalid-configuration", 2, "incomplete"),
				("unconfigured", 2, "unconfigured"),
				("unknown-argument", 2, "incomplete"),
				("list-rules", 0, "metadata"),
				("help", 0, "metadata"),
				("incomplete-source", 2, "incomplete"),
				("positive-control", 0, "metadata"),
				("editor-import", 0, "metadata"),
				("editor-behavior", 0, "metadata"),
			))

			def native_result(command, **kwargs):
				if failure == "start":
					raise gf_process_supervisor.SupervisedProcessStartError(FileNotFoundError("missing Godot"))
				name, exit_code, status = next(cases)
				project = kwargs["cwd"]
				log = Path(command[command.index("--log-file") + 1])
				log.write_text("", encoding="utf-8")
				report = {
					"schema_version": 1, "status": status, "files_checked": 2,
					"complete": True, "ok": True,
					"diagnostics": [{"rule": "doc_private_summary"}],
					"rules": ["doc_private_summary"], "usage": "--list-rules",
				}
				progress = ""
				if name in ("selected-file", "project-progress"):
					progress = module.PROGRESS_PREFIX + json.dumps({
						"path": "res://scripts/subject.gd", "stage": "lex", "event": "started",
						"elapsed_ms": 1.0, "stage_elapsed_ms": 0.0,
					}) + "\n"
				if name == "selected-file":
					report.update({
						"complete": False, "ok": False, "files_checked": 1,
						"coverage": {"scope": "selected", "selection_complete": True},
						"source_hashes": {"res://scripts/subject.gd": "fixture-hash"},
					})
					if failure == "selected-admission":
						report["complete"] = True
					elif failure == "missing-progress":
						progress = ""
				if name == "positive-control" and failure != "positive-control":
					(project / "autoload_executed.flag").touch()
					(project / "target_executed.flag").touch()
				if name == "editor-import":
					self.assertTrue((project / "addons/gf/kernel/core/gf_cancellation_view.gd").is_file())
					for relative in catalogs:
						self.assertEqual((project / relative).read_bytes(), (root / relative).read_bytes())
				if name == "editor-behavior":
					if failure == "editor-compile":
						log.write_text("SCRIPT ERROR: Parse Error: Could not find type GFCancellationView\n", encoding="utf-8")
					(project / "ui_result.json").write_text(
						json.dumps({"ok": failure != "editor"}), encoding="utf-8",
					)
					(project / ".gf/code_quality.json").unlink()
				if name == "clean":
					if failure == "exit":
						exit_code = 73
					elif failure == "incomplete":
						report["complete"] = False
					elif failure == "source-write":
						(project / "scripts/subject.gd").write_text("changed", encoding="utf-8")
					elif failure == "autoload":
						(project / "autoload_executed.flag").touch()
				return mock.Mock(
					return_code=exit_code, process_boundary_quiescent=failure != "process-boundary",
					timed_out=False, cancelled=False, stdout_truncated=False, stderr_truncated=False,
					stdout=module.PREFIX + json.dumps(report) + "\n", stderr=progress,
				)

			output = io.StringIO()
			with mock.patch.multiple(
				module, ROOT=root, managed_validation_directory=validation_directory,
				parallel_shard_environment=lambda *_args, **_kwargs: ({}, owned / "private"),
				resolve_godot_executable=lambda **_kwargs: str(Path(sys.executable).resolve()),
				run_supervised_process=native_result,
			), mock.patch.object(sys, "argv", [str(path), "--json"]), contextlib.redirect_stdout(output):
				exit_code = module.main()
			return exit_code, json.loads(output.getvalue())

	def test_valid_native_evidence_is_accepted_at_every_optimization_level(self) -> None:
		for optimization in (0, 1, 2):
			with self.subTest(optimization=optimization):
				exit_code, report = self._acceptance_result(optimization, None)
				self.assertEqual(exit_code, 0, report)
				self.assertTrue(report["ok"])
				self.assertEqual(len(report["cases"]), 14)

	def test_failed_native_evidence_is_rejected_at_every_optimization_level(self) -> None:
		for optimization in (0, 1, 2):
			for failure in (
				"exit", "incomplete", "source-write", "autoload", "positive-control",
				"editor", "editor-compile", "process-boundary", "cleanup", "start",
				"selected-admission", "missing-progress",
			):
				with self.subTest(optimization=optimization, failure=failure):
					exit_code, report = self._acceptance_result(optimization, failure)
					self.assertEqual(exit_code, 1, report)
					self.assertFalse(report["ok"])
					self.assertIn("error", report)
					if failure == "start":
						self.assertEqual(report["error"], "missing Godot")


class FrozenProcessAuthorityTests(unittest.TestCase):
	def test_frozen_environment_owns_source_and_returned_values_by_value(self) -> None:
		source = {"PATH": "fixture-path", "GF_AUTHORITY_MARKER": "captured"}
		frozen = _frozen_process_environment(source)
		source["GF_AUTHORITY_MARKER"] = "source-mutated"
		returned = frozen.values()
		returned["GF_AUTHORITY_MARKER"] = "returned-mutated"

		self.assertEqual(frozen.values()["GF_AUTHORITY_MARKER"], "captured")

	def test_frozen_authority_ignores_later_ambient_mutation(self) -> None:
		with patched_environment(
			{"GF_AUTHORITY_AMBIENT_MARKER": "captured"},
			clear=False,
		):
			authority = _frozen_process_authority()
			os.environ["GF_AUTHORITY_AMBIENT_MARKER"] = "ambient-mutated"

			self.assertEqual(
				authority.environment.values()["GF_AUTHORITY_AMBIENT_MARKER"],
				"captured",
			)

	def test_git_authority_is_absolute_and_scrubs_ambient_git_control(self) -> None:
		source = {
			name: value
			for name, value in os.environ.items()
			if not name.upper().startswith("GIT_")
		}
		source.update({
			"GIT_DIR": "ambient-dir",
			"GIT_WORK_TREE": "ambient-tree",
			"GIT_ARBITRARY_AUTHORITY": "ambient-custom",
			"GIT_NO_REPLACE_OBJECTS": "0",
			"GIT_OPTIONAL_LOCKS": "1",
			"GIT_CONFIG_NOSYSTEM": "0",
			"GIT_TERMINAL_PROMPT": "1",
			"LC_ALL": "ambient-locale",
			"LANG": "ambient-language",
		})
		authority = _frozen_process_authority(source)
		git_environment = authority.git.environment.values()

		self.assertTrue(Path(authority.git.executable).is_absolute())
		self.assertEqual(
			{
				name: value
				for name, value in git_environment.items()
				if name.upper().startswith("GIT_")
			},
			{
				"GIT_NO_REPLACE_OBJECTS": "1",
				"GIT_OPTIONAL_LOCKS": "0",
				"GIT_CONFIG_NOSYSTEM": "1",
				"GIT_TERMINAL_PROMPT": "0",
			},
		)
		self.assertEqual(git_environment["LC_ALL"], "C")
		self.assertEqual(git_environment["LANG"], "C")

	def test_git_authority_ignores_replacement_objects(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			repository = Path(temporary_directory)
			authority = gf_process_authority.freeze_process_authority(
				_frozen_process_environment(),
				cwd=repository,
			)
			protected_environment = authority.git.environment.values()
			unprotected_environment = dict(protected_environment)
			unprotected_environment.pop("GIT_NO_REPLACE_OBJECTS")

			def run_git(
				arguments: list[str],
				*,
				environment: dict[str, str] | None = None,
			) -> str:
				completed = subprocess.run(
					list(authority.git.command(arguments).effective),
					cwd=repository,
					env=protected_environment if environment is None else environment,
					capture_output=True,
					text=True,
					check=False,
					timeout=10.0,
				)
				self.assertEqual(completed.returncode, 0, completed.stderr)
				return completed.stdout.strip()

			run_git(["init", "--quiet"])
			run_git(["config", "user.name", "fixture"])
			run_git(["config", "user.email", "fixture@example.invalid"])
			hooks_directory = repository / "empty-hooks"
			hooks_directory.mkdir()
			run_git(["config", "commit.gpgSign", "false"])
			run_git(["config", "tag.gpgSign", "false"])
			run_git(["config", "core.useReplaceRefs", "true"])
			run_git(["config", "core.hooksPath", hooks_directory.as_posix()])
			catalog_path = repository / "catalog.txt"
			catalog_path.write_text("original\n", encoding="utf-8")
			run_git(["add", "catalog.txt"])
			run_git(["commit", "--quiet", "-m", "base"])
			base_oid = run_git(["rev-parse", "HEAD"])
			run_git(["tag", "-a", "10.0.0", base_oid, "-m", "base"])

			catalog_path.write_text("head\n", encoding="utf-8")
			run_git(["add", "catalog.txt"])
			run_git(["commit", "--quiet", "-m", "head"])
			head_oid = run_git(["rev-parse", "HEAD"])
			catalog_path.write_text("replacement\n", encoding="utf-8")
			run_git(["add", "catalog.txt"])
			replacement_tree = run_git(["write-tree"])
			replacement_oid = run_git([
				"commit-tree",
				replacement_tree,
				"-m",
				"replacement",
			])
			run_git(["replace", base_oid, replacement_oid])

			alternate_oid = run_git([
				"commit-tree",
				replacement_tree,
				"-m",
				"alternate",
			])
			run_git(["tag", "-a", "10.5.0", alternate_oid, "-m", "alternate"])
			replacement_head_oid = run_git([
				"commit-tree",
				replacement_tree,
				"-p",
				alternate_oid,
				"-m",
				"replacement head",
			])
			run_git(["replace", head_oid, replacement_head_oid])

			self.assertEqual(
				run_git(
					["show", f"{base_oid}:catalog.txt"],
					environment=unprotected_environment,
				),
				"replacement",
			)
			self.assertEqual(run_git(["show", f"{base_oid}:catalog.txt"]), "original")
			inventory_command = [
				"for-each-ref",
				"--merged=HEAD",
				"--format=%(refname:strip=2)",
				"refs/tags",
			]
			self.assertEqual(
				set(run_git(inventory_command, environment=unprotected_environment).splitlines()),
				{"10.5.0"},
			)
			self.assertEqual(set(run_git(inventory_command).splitlines()), {"10.0.0"})

	def test_active_process_context_resets_every_capability_after_failure(self) -> None:
		previous_environment = gf_process_authority.active_process_environment()
		previous_authority = gf_process_authority.active_process_authority()
		previous_git = gf_process_authority.active_git_process()

		with self.assertRaisesRegex(RuntimeError, "fixture context failure"):
			with gf_process_authority.activate_process_context(
				_SHARED_PROCESS_AUTHORITY
			):
				self.assertIs(
					gf_process_authority.active_process_environment(),
					_SHARED_PROCESS_AUTHORITY.environment,
				)
				self.assertIs(
					gf_process_authority.active_process_authority(),
					_SHARED_PROCESS_AUTHORITY,
				)
				self.assertIs(
					gf_process_authority.active_git_process(),
					_SHARED_PROCESS_AUTHORITY.git,
				)
				raise RuntimeError("fixture context failure")

		self.assertIs(
			gf_process_authority.active_process_environment(),
			previous_environment,
		)
		self.assertIs(
			gf_process_authority.active_process_authority(),
			previous_authority,
		)
		self.assertIs(gf_process_authority.active_git_process(), previous_git)

	def test_process_authority_rejects_git_from_a_different_environment(self) -> None:
		mismatched_environment = _frozen_process_environment({
			**_SHARED_PROCESS_AUTHORITY.environment.values(),
			"GF_MISMATCHED_AUTHORITY": "different",
		})
		with self.assertRaisesRegex(
			ValueError,
			"not derived from the paired process environment",
		):
			gf_process_authority.FrozenProcessAuthority(
				environment=mismatched_environment,
				git=_SHARED_PROCESS_AUTHORITY.git,
			)


class MaintenanceInvocationAuthorityTests(unittest.TestCase):
	def setUp(self) -> None:
		directory = tempfile.TemporaryDirectory()
		self.addCleanup(directory.cleanup)
		self.log_root = Path(directory.name) / "logs"
		patch = mock.patch.object(gf_maintenance, "GODOT_LOG_DIR", self.log_root)
		patch.start()
		self.addCleanup(patch.stop)

	def test_overlapping_cli_sessions_preserve_other_writers_and_failed_evidence(self) -> None:
		# Only the workload is substituted. Each child owns its CLI entry, frozen
		# environment, Catalog log path, filesystem writes and finalizer.
		worker = """
import sys
from pathlib import Path
sys.path.insert(0, str(Path.cwd() / "tools"))
import gf_maintenance as m
m.GODOT_LOG_DIR = Path(sys.argv[1])
mode = sys.argv[2]
sys.argv = ["gf_maintenance.py", "check"] + (["--keep-logs"] if mode == "keep" else [])
def work(args, **kwargs):
    if mode == "keep":
        assert m.maintenance_logs_kept_from_environment(m.gf_process_authority.active_process_environment())
    log = Path(m.godot_log_path("gut"))
    log.parent.mkdir(parents=True, exist_ok=True)
    log.write_text(mode)
    print(str(log), flush=True)
    if mode == "cancel":
        sys.stdin.readline()
        raise KeyboardInterrupt()
    return int(mode == "fail")
m.main = work
try:
    sys.exit(m.run_main_with_log_hygiene())
except KeyboardInterrupt:
    sys.exit(130)
"""
		def launch(mode: str) -> subprocess.Popen:
			env = dict(os.environ)
			env.pop(gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR, None)
			return subprocess.Popen(
				[sys.executable, "-B", "-c", worker, str(self.log_root), mode],
				cwd=ROOT, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
				text=True, encoding="utf-8", env=env,
			)

		with launch("cancel") as waiting:
			try:
				path = Path(waiting.stdout.readline().strip())
				self.assertEqual(path.read_text(), "cancel")
				foreign = self.log_root / "foreign.log"
				foreign.write_text("historical")
				for mode, status in (("success", 0), ("fail", 1), ("keep", 0)):
					with launch(mode) as other:
						output, error = other.communicate(timeout=30)
						self.assertEqual(other.returncode, status, error)
						self.assertNotEqual(Path(output.strip()), path)
					self.assertEqual(foreign.read_text(), "historical")
					self.assertEqual(path.read_text(), "cancel")
				completed = sorted(p.read_text() for p in self.log_root.glob("run-*/gut.log") if gf_maintenance.completed_log_session(p.parent))
				self.assertEqual(completed, ["fail", "keep"])
				cleanup = gf_maintenance.maintenance_log_hygiene(self.log_root, remove_all=True)
				self.assertTrue(cleanup["ok"], cleanup)
				self.assertEqual(path.read_text(), "cancel")
				_, error = waiting.communicate(input="finish", timeout=30)
				self.assertEqual(waiting.returncode, 130, error)
				self.assertEqual([p.read_text() for p in self.log_root.glob("run-*/gut.log")], ["cancel"])
			finally:
				if waiting.poll() is None:
					waiting.kill()
					waiting.communicate(timeout=10)

	def test_default_leak_report_reads_one_completed_run_and_preserves_report_paths(self) -> None:
		self.log_root.mkdir()
		legacy = self.log_root / "gut.log"
		legacy.write_text("older")
		os.utime(legacy, ns=(1, 1))
		session = gf_maintenance.MaintenanceLogSession.start(_frozen_process_environment())
		path = session.root / "gdscript_warnings.log"
		path.write_text("completed")
		self.assertFalse(session.finish(succeeded=False, keep_logs=False)["errors"])
		pending = gf_maintenance.MaintenanceLogSession.start(_frozen_process_environment())
		(pending.root / "gut.log").write_text("running")
		self.assertFalse(pending.finish(succeeded=False, keep_logs=False, process_quiet=False)["errors"])
		report = gf_maintenance.godot_exit_leak_report([])
		self.assertEqual([entry["path"] for entry in report["logs"]], [str(path), str(session.root / "gut.log")])
		self.assertEqual(report["missing_logs"], [str(session.root / "gut.log")])
		self.assertTrue(gf_maintenance.godot_exit_leak_report([str(path)])["ok"])
		preview = gf_maintenance.maintenance_log_hygiene(self.log_root, remove_all=True, dry_run=True)
		self.assertTrue(preview["ok"])
		self.assertEqual(preview["candidate_file_count"], 2)
		self.assertTrue(session.root.is_dir())
		self.assertTrue(gf_maintenance.maintenance_log_hygiene(self.log_root, remove_all=True)["ok"])
		self.assertFalse(session.root.exists())
		self.assertTrue((pending.root / "gut.log").is_file())
		self.assertEqual(pending.finish(succeeded=False, keep_logs=True)["errors"], [])
		self.assertTrue(gf_maintenance.completed_log_session(pending.root))

	def test_latest_parallel_run_collects_same_named_logs_across_shards(self) -> None:
		older = gf_maintenance.MaintenanceLogSession.start(_frozen_process_environment())
		for name in ("gut.log", "gdscript_warnings.log"):
			(older.root / name).write_text("clean")
		self.assertFalse(older.finish(succeeded=True, keep_logs=True)["errors"])
		os.utime(older.root / ".complete", ns=(1, 1))
		session = gf_maintenance.MaintenanceLogSession.start(_frozen_process_environment())
		for shard, name, content in (
			("a", "gdscript_warnings.log", "clean"),
			("a", "gut.log", "clean"),
			("b", "gut.log", "WARNING: ObjectDB instances leaked at exit"),
		):
			child = session.root / "parallel-example" / shard / ("run-" + "b" * 32)
			(child / ".complete").mkdir(parents=True, exist_ok=True)
			(child / name).write_text(content)
		self.assertFalse(session.finish(succeeded=True, keep_logs=True)["errors"])
		report = gf_maintenance.godot_exit_leak_report([])
		self.assertTrue(report["ok"] and report["has_leaks"], report)
		self.assertEqual(len(report["logs"]), 3)
		self.assertTrue(all(Path(log["path"]).is_relative_to(session.root) for log in report["logs"]))
		with mock.patch.object(sys, "argv", ["gf", "godot-exit-leak-report", "--fail-on-leaks"]), contextlib.redirect_stdout(io.StringIO()):
			self.assertEqual(gf_maintenance.run_main_with_log_hygiene(), 1)
		first_shard = session.root / "parallel-example" / "a" / ("run-" + "b" * 32)
		os.utime(first_shard / "gut.log", ns=(1, 1))
		partial = gf_maintenance.maintenance_log_hygiene(self.log_root, max_age_days=1)
		self.assertEqual(partial["removed_file_count"], 1)
		self.assertTrue((first_shard / ".complete").is_dir())
		(first_shard / "empty" / "nested").mkdir(parents=True)
		self.assertEqual(gf_maintenance.maintenance_log_hygiene(self.log_root, remove_all=True)["errors"], [])
		self.assertEqual(list(self.log_root.iterdir()), [])

	def test_incomplete_log_inventory_cannot_pass_on_older_clean_evidence(self) -> None:
		self.log_root.mkdir()
		for name in ("gdscript_warnings.log", "gut.log"):
			(self.log_root / name).write_text("clean")
		walk = os.walk
		def incomplete(root, **options):
			options["onerror"](PermissionError("unreadable shard"))
			yield from walk(root, **options)
		with mock.patch.object(os, "walk", side_effect=incomplete):
			report = gf_maintenance.godot_exit_leak_report([])
		self.assertFalse(report["ok"])
		self.assertEqual(report["missing_logs"], [])
		self.assertIn("unreadable shard", gf_maintenance.maintenance_rendering.render_godot_exit_leak_report_text(report))

	def test_explicit_cleanup_reports_unknown_writers_and_recovers_exited_writer(self) -> None:
		worker = """
import os, sys
from pathlib import Path
sys.path.insert(0, "tools")
import gf_maintenance as m
s = m.MaintenanceLogSession.start(m.FrozenProcessEnvironment.capture({}), log_root=Path(sys.argv[1]))
(s.root / "gut.log").write_text("interrupted")
print(s.root, flush=True)
sys.stdin.readline()
os._exit(23)
"""
		unknown = self.log_root / ("run-" + "c" * 32)
		unknown.mkdir(parents=True)
		(unknown / "gut.log").write_text("no writer information")
		def clean(**options: bool) -> dict:
			return gf_maintenance.workspace_log_hygiene(
				self.log_root, self.log_root.parent / "legacy", remove_all=True, **options,
			)
		with subprocess.Popen(
			[sys.executable, "-B", "-c", worker, str(self.log_root)], cwd=ROOT,
			stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True,
		) as child:
			try:
				session = Path(child.stdout.readline().strip())
				running = clean()
				self.assertEqual(set(running["skipped_sessions"]), {str(unknown), str(session)})
				self.assertIn(str(session), gf_maintenance.maintenance_rendering.render_maintenance_log_hygiene_text(running))
				self.assertTrue((session / "gut.log").is_file())
				child.communicate(input="exit\n", timeout=10)
			finally:
				if child.poll() is None:
					child.kill()
		self.assertEqual(child.returncode, 23)
		preview = clean(dry_run=True)
		self.assertEqual(preview["candidate_files"], [str(session / "gut.log")])
		self.assertTrue((session / "gut.log").is_file())
		actual = clean()
		self.assertTrue(actual["ok"], actual)
		self.assertEqual(actual["removed_files"], preview["candidate_files"])
		self.assertFalse(session.exists())
		self.assertEqual(actual["skipped_sessions"], [str(unknown)])
		self.assertTrue((unknown / "gut.log").is_file())

	def test_cli_uses_parsed_abbreviations_for_session_creation_and_retention(self) -> None:
		def work(args: argparse.Namespace, **kwargs: object) -> int:
			self.assertEqual(args.command, "check")
			self.assertTrue(args.keep_logs)
			log = Path(gf_maintenance.godot_log_path("gut"))
			self.assertNotEqual(log.parent, self.log_root)
			log.write_text("kept")
			return 0
		with mock.patch.object(sys, "argv", ["gf", "--keep", "--json-out", "build/result.json", "check"]), mock.patch.object(
			gf_maintenance, "main", side_effect=work,
		), patched_environment({gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR: "0"}):
			self.assertEqual(gf_maintenance.run_main_with_log_hygiene(), 0)
		self.assertEqual([path.read_text() for path in self.log_root.glob("run-*/gut.log")], ["kept"])

	def test_project_profile_cli_keeps_reservations_until_native_cleanup_is_confirmed(self) -> None:
		for command in ("project-profile-boundary", "project-profile-native-acceptance"):
			for quiet in (False, True):
				with self.subTest(command=command, quiet=quiet), tempfile.TemporaryDirectory() as directory:
					target = Path(directory) / "target"
					args = ["gf", command, "--json"]
					if command == "project-profile-boundary":
						target.mkdir()
						(target / "gf_project_profile.json").write_text("{}")
						args.extend(["--root", str(target)])
					log_root = Path(directory) / "logs"

					def owned_target(*, cleanup_errors, cleanup_permitted, **kwargs):
						return gf_maintenance.managed_owned_directory(
							target, cleanup_errors=cleanup_errors, cleanup_permitted=cleanup_permitted,
						)

					def fail_native(*args, **kwargs):
						log = Path(gf_maintenance.godot_log_path("layout"))
						log.write_text("native output")
						if not quiet:
							reservation = gf_godot_process.reserve_session_process(
								gf_process_authority.active_process_environment().values(),
							)
							gf_godot_process.publish_session_process(reservation, os.getpid())
						raise gf_maintenance.gf_project_layout_native.NativeExecutionError(
							"project_layout.native_unavailable", process_boundary_quiet=quiet,
						)

					output = io.StringIO()
					with (
						mock.patch.object(gf_maintenance, "GODOT_LOG_DIR", log_root),
						mock.patch.object(gf_godot_process, "SESSION_LOG_ROOT", log_root),
						mock.patch.object(gf_maintenance, "managed_validation_directory", owned_target),
						mock.patch.object(gf_maintenance, "PROJECT_PROFILE_ACCEPTANCE_GENERATED_FILES", 1),
						mock.patch.object(gf_maintenance, "run_project_layout_native", side_effect=fail_native),
						mock.patch.object(sys, "argv", args),
						contextlib.redirect_stdout(output), contextlib.redirect_stderr(io.StringIO()),
					):
						self.assertEqual(gf_maintenance.run_main_with_log_hygiene(), 1)
					report = json.loads(output.getvalue())
					boundary = report if command == "project-profile-boundary" else report["analysis"]
					self.assertIs(boundary["process_boundary_quiet"], quiet)
					session, = log_root.iterdir()
					self.assertEqual(gf_maintenance.completed_log_session(session), quiet)
					cleanup = gf_maintenance.maintenance_log_hygiene(log_root, remove_all=True)
					self.assertTrue(cleanup["ok"], cleanup)
					if quiet:
						self.assertFalse(session.exists())
					else:
						self.assertEqual(cleanup["skipped_sessions"], [session.name])
						self.assertEqual((session / "layout.log").read_text(), "native output")
						writer = session / f".writer-{os.getpid()}"
						self.assertTrue((writer / ".unconfirmed").is_dir())
						self.assertEqual(len(list(writer.glob(f"group-{os.getpid()}-launch-*"))), 1)

	def test_orphan_recovery_waits_for_child_group_and_unpublished_launch(self) -> None:
		with subprocess.Popen([sys.executable, "-B", "-c", "pass"]) as owner:
			owner.wait(timeout=10)
		token = "b" * 32
		session = self.log_root / f"run-{token}"
		writer = session / f".writer-{owner.pid}"
		writer.mkdir(parents=True)
		log = session / "gut.log"
		log.write_text("child evidence")
		environment = {gf_godot_process.LOG_SESSION_ENV: token}
		with mock.patch.object(gf_godot_process, "SESSION_LOG_ROOT", self.log_root), subprocess.Popen(
			[sys.executable, "-B", "-c", "import sys; sys.stdin.read()"],
			stdin=subprocess.PIPE, start_new_session=os.name != "nt",
		) as child:
			try:
				reservation = gf_godot_process.reserve_session_process(environment)
				gf_godot_process.publish_session_process(reservation, child.pid)
				protected = gf_maintenance.maintenance_log_hygiene(self.log_root, remove_all=True)
				self.assertEqual(protected["skipped_sessions"], [session.name])
				self.assertTrue(log.is_file())
				child.communicate(timeout=10)
				pending = gf_godot_process.reserve_session_process(environment)
				self.assertEqual(gf_maintenance.maintenance_log_hygiene(self.log_root, remove_all=True)["skipped_sessions"], [session.name])
				pending.rmdir()
			finally:
				if child.poll() is None:
					child.kill()
		self.assertTrue(gf_maintenance.maintenance_log_hygiene(self.log_root, remove_all=True)["ok"])
		self.assertFalse(session.exists())

	def test_supervisor_registers_child_before_notifying_caller(self) -> None:
		session = gf_maintenance.MaintenanceLogSession.start(_frozen_process_environment())
		writer = session.root / f".writer-{os.getpid()}"
		published = []
		with mock.patch.object(gf_godot_process, "SESSION_LOG_ROOT", self.log_root):
			result = gf_process_supervisor.run_supervised_process(
				[sys.executable, "-B", "-c", "pass"], cwd=ROOT, timeout_seconds=10,
				environment=session.environment.values(),
				process_started_callback=lambda pid: published.extend(writer.glob(f"group-{pid}-launch-*")),
			)
		self.assertTrue(result.process_boundary_quiescent)
		self.assertEqual(len(published), 1)
		(session.root / "gut.log").write_text("kept")
		self.assertEqual(session.finish(succeeded=True, keep_logs=True)["errors"], [])
		self.assertEqual(list((session.root / ".complete").iterdir()), [])

	def test_posix_recovery_requires_absence_of_the_process_group(self) -> None:
		with mock.patch.object(os, "name", "posix"), mock.patch.object(
			os, "killpg", side_effect=[None, PermissionError(), ProcessLookupError()], create=True,
		) as probe, mock.patch.object(os, "kill") as leader_probe:
			self.assertFalse(gf_maintenance._log_process_exited(321, group=True))
			self.assertFalse(gf_maintenance._log_process_exited(321, group=True))
			self.assertTrue(gf_maintenance._log_process_exited(321, group=True))
		self.assertEqual(probe.call_args_list, [mock.call(321, 0)] * 3)
		leader_probe.assert_not_called()

	def test_protected_project_check_cannot_register_writers_in_a_parent_session(self) -> None:
		parent = gf_maintenance.MaintenanceLogSession.start(_frozen_process_environment())
		def inspect(args, **_kwargs):
			values = gf_process_authority.active_process_environment().values()
			self.assertNotIn(gf_godot_process.LOG_SESSION_ENV, values)
			return 0
		with mock.patch.object(sys, "argv", ["gf", "project-profile-boundary", "--root", str(self.log_root.parent)]), mock.patch.object(
			gf_maintenance, "capture_maintenance_process_environment", return_value=parent.environment.values(),
		), mock.patch.object(gf_maintenance, "main", side_effect=inspect):
			self.assertEqual(gf_maintenance.run_main_with_log_hygiene(), 0)
		self.assertIn(gf_godot_process.LOG_SESSION_ENV, parent.environment.values())
		self.assertEqual(parent.finish(succeeded=True, keep_logs=False)["errors"], [])

	def test_new_child_launch_during_orphan_inspection_keeps_the_session(self) -> None:
		session = self.log_root / ("run-" + "d" * 32)
		writer = session / ".writer-123"
		(writer / "group-456-launch-first").mkdir(parents=True)
		(session / "gut.log").write_text("handoff")
		def exited(pid, *, group=False):
			if group:
				(writer / "launch-next").mkdir(exist_ok=True)
			return True
		with mock.patch.object(gf_maintenance, "_log_process_exited", side_effect=exited):
			report = gf_maintenance.maintenance_log_hygiene(self.log_root, remove_all=True)
		self.assertEqual(report["skipped_sessions"], [session.name])
		self.assertEqual((session / "gut.log").read_text(), "handoff")

	def test_check_service_does_not_clean_foreign_logs(self) -> None:
		self.log_root.mkdir()
		foreign = self.log_root / "other.log"

		def run(**kwargs: object) -> dict:
			frozen = gf_maintenance.freeze_maintenance_invocation_environment(kwargs["process_environment"])
			env = frozen.values()
			directory = gf_maintenance.session_log_directory(self.log_root, env)
			(directory / "gut.log").write_text("own")
			foreign.write_text("foreign")
			return {"ok": True, "results": []}

		values = dict(os.environ)
		values[gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR] = "0"
		outer_environment = gf_maintenance.FrozenProcessEnvironment.capture(values)
		outer = gf_process_authority.freeze_process_authority(outer_environment, cwd=ROOT)
		with gf_process_authority.activate_process_context(outer), mock.patch.object(
			gf_maintenance, "run_checks", side_effect=run,
		):
			self.assertTrue(gf_maintenance.run_checks_with_log_hygiene()["ok"])
			self.assertIs(gf_process_authority.active_process_authority(), outer)
		self.assertEqual(list(self.log_root.iterdir()), [foreign])

	def test_string_array_constants_stop_at_their_own_inline_or_multiline_close(self) -> None:
		for layout in (
			'["gf.kernel", "gf.standard"]',
			'[\n\t"gf.kernel",\n\t"gf.standard",\n]',
		):
			with self.subTest(layout=layout):
				source = (
					f'const EXTENSION_ALLOWED_DEPENDENCIES: Array[String] = {layout}\n'
					'const EXTENSION_ALLOWED_MANIFEST_FIELDS: Array[String] = [\n'
					'\t"id",\n\t"display_name",\n\t"dependencies",\n]\n'
				)
				self.assertEqual(
					gf_maintenance.parse_gdscript_string_array_constant(source, "EXTENSION_ALLOWED_DEPENDENCIES"),
					["gf.kernel", "gf.standard"],
				)
				self.assertEqual(
					gf_maintenance.parse_gdscript_string_array_constant(source, "EXTENSION_ALLOWED_MANIFEST_FIELDS"),
					["dependencies", "display_name", "id"],
				)

	def test_string_array_constant_balancing_preserves_literal_and_comment_boundaries(self) -> None:
		source = (
			'const EMPTY: Array[String] = []\n'
			'const TARGET: Array[String] = [\n'
			'\t"value]with[brackets", # ] "ignored"\n'
			'\t"escaped\\\"quote",\n]\n'
			'const NESTED: Array = [["not-a-direct-string"]]\n'
			'const OTHER: Array[String] = [\n\t"unrelated",\n]\n'
		)
		self.assertEqual(gf_maintenance.parse_gdscript_string_array_constant(source, "EMPTY"), [])
		self.assertEqual(
			gf_maintenance.parse_gdscript_string_array_constant(source, "TARGET"),
			['escaped"quote', "value]with[brackets"],
		)
		self.assertEqual(gf_maintenance.parse_gdscript_string_array_constant(source, "NESTED"), [])
		self.assertEqual(gf_maintenance.parse_gdscript_string_array_constant(source, "MISSING"), [])

	def test_optional_manifest_missing_proof_rejects_chain_and_leaf_races(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory).resolve()
			manifest_path = fixture_root / "manifest.json"
			with mock.patch.object(
				gf_path_security,
				"_directory_bindings_are_current",
				return_value=False,
			):
				with self.assertRaises(gf_path_security.PinnedReadError) as chain_changed:
					gf_path_security.read_optional_pinned_utf8_regular_file(
						fixture_root,
						"manifest.json",
						max_bytes=64 * 1024,
					)
			self.assertEqual(
				chain_changed.exception.rule_id,
				"path_security.chain_changed",
			)

			real_stat_path_entry = gf_path_security._stat_path_entry
			created = False

			def create_leaf_after_first_missing(
				path: Path,
				parent_descriptor: int,
			) -> os.stat_result:
				nonlocal created
				if path == manifest_path and not created:
					created = True
					manifest_path.write_text("{}", encoding="utf-8")
					raise FileNotFoundError
				return real_stat_path_entry(path, parent_descriptor)

			with mock.patch.object(
				gf_path_security,
				"_stat_path_entry",
				side_effect=create_leaf_after_first_missing,
			):
				with self.assertRaises(gf_path_security.PinnedReadError) as leaf_changed:
					gf_path_security.read_optional_pinned_utf8_regular_file(
						fixture_root,
						"manifest.json",
						max_bytes=64 * 1024,
					)
			self.assertEqual(
				leaf_changed.exception.rule_id,
				"path_security.file_changed",
			)

	def test_nested_invocation_reuses_active_environment_and_rejects_replacement(self) -> None:
		active_authority = _SHARED_PROCESS_AUTHORITY
		replacement = _frozen_process_environment({
			**active_authority.environment.values(),
			"GF_NESTED_REPLACEMENT": "forbidden",
		})
		with gf_process_authority.activate_process_context(active_authority):
			self.assertIs(
				gf_maintenance.freeze_maintenance_invocation_environment(),
				active_authority.environment,
			)
			self.assertIs(
				gf_maintenance.freeze_maintenance_invocation_environment(
					active_authority.environment
				),
				active_authority.environment,
			)
			with self.assertRaisesRegex(ValueError, "cannot replace"):
				gf_maintenance.freeze_maintenance_invocation_environment(replacement)
			with gf_process_authority.activate_process_environment(replacement):
				with self.assertRaisesRegex(RuntimeError, "do not share one identity"):
					gf_maintenance.freeze_maintenance_invocation_environment()


	def test_static_catalog_uses_constants_without_environment_or_filesystem(self) -> None:
		with mock.patch.object(
			gf_maintenance,
			"capture_maintenance_process_environment",
			side_effect=AssertionError("static Catalog must not capture ambient environment"),
		), mock.patch.object(
			gf_maintenance,
			"validation_catalog_for_root",
			return_value=mock.sentinel.static_catalog,
		) as catalog_factory:
			actual = gf_maintenance._default_validation_catalog_for_root(ROOT)

		self.assertIs(actual, mock.sentinel.static_catalog)
		catalog_factory.assert_called_once_with(ROOT)


	def test_run_checks_with_log_hygiene_reuses_one_frozen_log_policy(self) -> None:
		frozen = _frozen_process_environment({
			gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR: "yes",
		})
		check_data = {"ok": True, "results": []}
		finalization = {"errors": []}
		with mock.patch.object(
			gf_maintenance,
			"freeze_maintenance_invocation_environment",
			return_value=frozen,
		), mock.patch.object(
			gf_maintenance,
			"run_checks",
			return_value=check_data,
		) as run_checks, mock.patch.object(
			gf_maintenance.MaintenanceLogSession,
			"finish",
			return_value=finalization,
		) as finalize:
			actual = gf_maintenance.run_checks_with_log_hygiene()

		self.assertIs(actual, check_data)
		actual_environment = run_checks.call_args.kwargs["process_environment"].values()
		self.assertRegex(actual_environment.pop(gf_maintenance.LOG_SESSION_ENV), r"^[0-9a-f]{32}$")
		self.assertEqual(actual_environment, frozen.values())
		self.assertTrue(finalize.call_args.kwargs["keep_logs"])

	def test_log_finalizer_cannot_mask_primary_cleanup_debt(self) -> None:
		primary = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture primary cleanup debt",
			pid=101,
			process_tree_empty=False,
		)
		secondary = RuntimeError("fixture log finalizer failure")
		with mock.patch.object(
			gf_maintenance,
			"run_checks",
			side_effect=primary,
		), mock.patch.object(
			gf_maintenance.MaintenanceLogSession,
			"finish",
			side_effect=secondary,
		), self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gf_maintenance.run_checks_with_log_hygiene(
				process_environment=_frozen_process_environment()
			)

		self.assertIs(raised.exception, primary)
		self.assertIs(raised.exception.__context__, secondary)
		self.assertTrue(gf_process_supervisor.exception_has_cleanup_debt(raised.exception))

	def test_secondary_log_cleanup_debt_is_not_downgraded(self) -> None:
		primary = RuntimeError("fixture primary maintenance failure")
		secondary = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture secondary cleanup debt",
			pid=102,
			process_tree_empty=False,
		)
		with mock.patch.object(
			gf_maintenance,
			"run_checks",
			side_effect=primary,
		), mock.patch.object(
			gf_maintenance.MaintenanceLogSession,
			"finish",
			side_effect=secondary,
		), self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gf_maintenance.run_checks_with_log_hygiene(
				process_environment=_frozen_process_environment()
			)

		self.assertIs(raised.exception, secondary)
		self.assertIs(raised.exception.__cause__, primary)

	def test_log_policy_rejects_windows_folded_conflicts_before_log_work(self) -> None:
		frozen = _frozen_process_environment({
			gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR: "yes",
			gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR.lower(): "no",
		})
		real_environment_value = gf_executable_resolution.frozen_environment_value

		def windows_environment_value(
			environment: dict[str, str],
			name: str,
		) -> str | None:
			return real_environment_value(
				environment,
				name,
				platform_name="nt",
			)

		with mock.patch.object(
			gf_maintenance,
			"frozen_environment_value",
			side_effect=windows_environment_value,
		), mock.patch.object(
			gf_maintenance.MaintenanceLogSession,
			"start",
		) as snapshot, mock.patch.object(
			gf_maintenance,
			"run_checks",
		) as run_checks, mock.patch.object(
			gf_maintenance.MaintenanceLogSession,
			"finish",
		) as finalize:
			with self.assertRaises(
				gf_executable_resolution.EnvironmentNameAmbiguityError
			):
				gf_maintenance.run_checks_with_log_hygiene(
					process_environment=frozen
				)

		snapshot.assert_not_called()
		run_checks.assert_not_called()
		finalize.assert_not_called()

	def test_cli_argument_errors_and_help_do_not_snapshot_logs(self) -> None:
		cases = (
			(["release-status", "--version", "12.0.0-dev.0", "--json"], 2, "--artifact-manifest"),
			(["unknown-command"], 2, "invalid choice"),
			(["check", "--jobs", "not-an-integer"], 2, "invalid int value"),
			(["--help"], 0, "GF maintenance helper CLI"),
		)
		for arguments, expected_code, expected_message in cases:
			with self.subTest(arguments=arguments):
				output = io.StringIO()
				with mock.patch.object(
					sys, "argv", ["gf_maintenance.py", *arguments],
				), mock.patch.object(
					gf_maintenance, "configure_stdio",
				), mock.patch.object(
					gf_maintenance.MaintenanceLogSession, "start",
					side_effect=AssertionError("argument validation must precede log traversal"),
				) as snapshot, mock.patch.object(
					gf_maintenance.MaintenanceLogSession, "finish",
				) as finalize, mock.patch.object(
					gf_process_authority, "freeze_process_authority",
				) as authority, contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
					with self.assertRaises(SystemExit) as raised:
						gf_maintenance.run_main_with_log_hygiene()
				self.assertEqual(raised.exception.code, expected_code)
				self.assertIn(expected_message, output.getvalue())
				snapshot.assert_not_called()
				finalize.assert_not_called()
				authority.assert_not_called()

	def test_read_only_cli_parses_once_without_creating_logs(self) -> None:
		parser = gf_maintenance.build_maintenance_cli_parser()
		with mock.patch.object(
			sys, "argv", ["gf_maintenance.py", "summary", "--keep-logs", "--json"],
		), mock.patch.object(
			gf_maintenance, "configure_stdio",
		), mock.patch.object(
			gf_maintenance, "build_maintenance_cli_parser", return_value=parser,
		) as build_parser, mock.patch.object(
			parser, "parse_args", wraps=parser.parse_args,
		) as parse_args, mock.patch.object(
			gf_maintenance.MaintenanceLogSession, "start", wraps=gf_maintenance.MaintenanceLogSession.start,
		) as snapshot, mock.patch.object(
			gf_maintenance, "project_summary", return_value={"ok": True},
		) as summary, mock.patch.object(
			gf_maintenance.maintenance_rendering, "print_output",
		), mock.patch.object(
			gf_maintenance, "remove_maintenance_log_files",
		) as remove_logs:
			self.assertEqual(gf_maintenance.run_main_with_log_hygiene(), 0)
		build_parser.assert_called_once_with()
		parse_args.assert_called_once_with(["--keep-logs", "summary", "--json"])
		snapshot.assert_not_called()
		self.assertFalse(self.log_root.exists())
		summary.assert_called_once_with(include_release=False, artifact_manifest="")
		remove_logs.assert_not_called()

	def test_cli_keep_logs_uses_the_entry_frozen_environment(self) -> None:
		entry_values = {
			"PATH": os.environ.get("PATH", ""),
			gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR: "on",
		}

		def run_main(*args: object, **kwargs: object) -> int:
			active = gf_process_authority.active_process_environment()
			self.assertIsNotNone(active)
			self.assertEqual(
				active.values()[gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR],
				"on",
			)
			os.environ[gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR] = "off"
			return 0

		with mock.patch.object(
			gf_maintenance,
			"capture_maintenance_process_environment",
			return_value=entry_values,
		), mock.patch.object(
			sys,
			"argv",
			["gf_maintenance.py", "check"],
		), mock.patch.object(
			gf_maintenance,
			"main",
			side_effect=run_main,
		), mock.patch.object(
			gf_maintenance.MaintenanceLogSession,
			"finish",
			return_value={"errors": []},
		) as finalize, patched_environment({}, clear=False):
			exit_code = gf_maintenance.run_main_with_log_hygiene()

		self.assertEqual(exit_code, 0)
		self.assertTrue(finalize.call_args.kwargs["keep_logs"])

	def test_cli_log_finalizer_cannot_mask_primary_control_flow_or_hide_debt(
		self,
	) -> None:
		original_argv = ["gf_maintenance.py", "check"]
		primary = KeyboardInterrupt("fixture primary CLI interruption")
		secondary = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture CLI finalizer cleanup debt",
			pid=103,
			process_tree_empty=False,
		)
		with mock.patch.object(
			gf_maintenance,
			"capture_maintenance_process_environment",
			return_value={"PATH": os.environ.get("PATH", "")},
		), mock.patch.object(
			sys,
			"argv",
			original_argv,
		), mock.patch.object(
			gf_maintenance,
			"main",
			side_effect=primary,
		), mock.patch.object(
			gf_maintenance.MaintenanceLogSession,
			"finish",
			side_effect=secondary,
		), self.assertRaises(KeyboardInterrupt) as raised:
			gf_maintenance.run_main_with_log_hygiene()

		self.assertIs(raised.exception, primary)
		self.assertIs(raised.exception.__context__, secondary)
		self.assertTrue(gf_process_supervisor.exception_has_cleanup_debt(raised.exception))


def _remove_directory_link_fixture(path: Path) -> None:
	if not os.path.lexists(path):
		return
	if os.name == "nt":
		os.rmdir(path)
	else:
		path.unlink()


def _full_validation_plan() -> gf_validation_catalog.ValidationPlan:
	return gf_maintenance._VALIDATION_CATALOG.plan("full")


def _in_process_adapter_registry_with(
	**overrides: object,
) -> dict[str, object]:
	registry: dict[str, object] = dict(
		gf_maintenance.maintenance_in_process_adapter_registry()
	)
	registry.update(overrides)
	return registry


def _deferred_command_materializer_registry_for(
	catalog: gf_validation_catalog.ValidationCatalog,
	**overrides: object,
) -> dict[str, object]:
	registry: dict[str, object] = {
		name: (lambda _context, action_name=name: ("fixture-python", action_name))
		for name in catalog.deferred_action_names
	}
	registry.update(overrides)
	return registry


def _validation_executor_binding(
	catalog: gf_validation_catalog.ValidationCatalog,
	in_process_adapters: object,
	deferred_command_materializers: object | None = None,
) -> gf_maintenance.ValidationExecutorBinding:
	return gf_maintenance.validate_validation_executor_registries(
		catalog,
		in_process_adapters,
		(
			_deferred_command_materializer_registry_for(catalog)
			if deferred_command_materializers is None
			else deferred_command_materializers
		),
	)


def _synthetic_parallel_shard_plan(
	name: str,
	checks: tuple[str, ...],
	execution_checks: tuple[str, ...] | None = None,
) -> gf_maintenance.ParallelCheckShardPlan:
	return gf_maintenance.ParallelCheckShardPlan(
		name,
		checks,
		execution_checks if execution_checks is not None else checks,
	)


def _synthetic_full_validation_plan(
	plans: list[gf_maintenance.ParallelCheckShardPlan],
	*,
	dependencies: dict[str, tuple[str, ...]] | None = None,
) -> gf_validation_catalog.ValidationPlan:
	actions = tuple(dict.fromkeys(
		action
		for plan in plans
		for action in plan.execution_checks
	))
	return gf_validation_catalog.ValidationPlan(
		suite="full",
		requested_actions=actions,
		actions=actions,
		check_graph=gf_validation_catalog.CheckGraph(actions, dependencies or {}),
		lanes=(),
	)


def _self_test_namespace_fixture() -> dict[str, object]:
	global fixture_marker
	original_hook = globals()["fixture_hook"]
	original_marker = fixture_marker
	try:
		globals()["fixture_hook"] = lambda: "patched"
		fixture_marker = "mutated"
		return {
			"hook": fixture_hook(),
			"marker": fixture_marker,
			"module_name": __name__,
		}
	finally:
		globals()["fixture_hook"] = original_hook
		fixture_marker = original_marker


class MaintenanceSelfTestModuleTests(unittest.TestCase):
	def test_maintenance_import_keeps_large_self_test_module_lazy(self) -> None:
		completed = subprocess.run(
			[
				sys.executable,
				"-c",
				(
					"import sys; "
					f"sys.path.insert(0, {str(TOOLS_ROOT)!r}); "
					"import gf_maintenance; "
					"raise SystemExit(int('gf_maintenance_self_test' in sys.modules))"
				),
			],
			cwd=ROOT,
			capture_output=True,
			check=False,
			timeout=10.0,
		)
		self.assertEqual(
			completed.returncode,
			0,
			completed.stderr.decode("utf-8", "replace"),
		)

	def test_maintenance_self_test_delegates_the_live_runtime_module(self) -> None:
		import gf_maintenance_self_test

		expected = {"ok": True, "tests": []}
		with mock.patch.object(
			gf_maintenance_self_test,
			"run_maintenance_self_test",
			return_value=expected,
		) as runner:
			self.assertIs(gf_maintenance.maintenance_self_test(), expected)
		runner.assert_called_once_with(gf_maintenance)

	def test_white_box_runner_preserves_live_global_fixture_semantics(self) -> None:
		import gf_maintenance_self_test

		runtime = ModuleType("fixture_runtime")
		original_hook = lambda: "original"
		runtime.fixture_hook = original_hook
		runtime.fixture_marker = "original"
		result = gf_maintenance_self_test._run_in_module_namespace(
			runtime,
			_self_test_namespace_fixture,
		)

		self.assertEqual(
			result,
			{
				"hook": "patched",
				"marker": "mutated",
				"module_name": "fixture_runtime",
			},
		)
		self.assertIs(runtime.fixture_hook, original_hook)
		self.assertEqual(runtime.fixture_marker, "original")

	def test_maintenance_self_test_cli_preserves_json_and_exit_contract(self) -> None:
		for ok, expected_exit_code in ((True, 0), (False, 1)):
			payload = {
				"ok": ok,
				"root": str(ROOT),
				"test_count": 1,
				"failure_count": 0 if ok else 1,
				"tests": [{"name": "fixture", "passed": ok}],
				"failures": [] if ok else [{"name": "fixture", "passed": False}],
			}
			stdout = io.StringIO()
			with self.subTest(ok=ok), mock.patch.object(
				gf_maintenance,
				"maintenance_self_test",
				return_value=payload,
			), mock.patch.object(
				sys,
				"argv",
				["gf_maintenance.py", "maintenance-self-test", "--json"],
			), contextlib.redirect_stdout(stdout):
				exit_code = gf_maintenance.main()

			self.assertEqual(exit_code, expected_exit_code)
			self.assertEqual(
				stdout.getvalue(),
				gf_maintenance_rendering.encode_strict_json(
					payload,
					indent=2,
					trailing_newline=True,
				),
			)


class ValidationCatalogContractTests(unittest.TestCase):
	def test_mcp_exposes_the_catalog_check_and_suite_contract(self) -> None:
		catalog = gf_maintenance._VALIDATION_CATALOG
		tool = next(item for item in gf_mcp_server.list_tools() if item["name"] == "gf_run_checks")
		properties = tool["inputSchema"]["properties"]
		self.assertEqual(properties["checks"]["items"]["enum"], sorted(catalog.action_names))
		self.assertEqual(properties["suite"]["enum"], sorted(catalog.suites()))

	def test_gut_requires_clean_script_and_lifecycle_output(self) -> None:
		success = "\n".join([
			"= Run Summary", "Tests 1", "Passing Tests 1", "---- All tests passed! ----",
			gf_maintenance.GUT_LIFECYCLE_GATE_PREFIX
			+ '{"schema_version":1,"ok":true,"unhandled_warning_count":0,"orphan_count":0,'
			'"baseline_available":true,"warning_tracking_available":true,'
			'"warnings":[],"orphans":[],"details_truncated":false,"configuration_error":""}',
		])
		for output in (
			"SCRIPT ERROR: Parse Error: fixture",
			"WARNING: ObjectDB instances leaked at exit",
			"ERROR: 1 resources still in use at exit",
		):
			with self.subTest(output=output):
				result = gf_maintenance.completed_command_result(
					"gut", ["godot"], 0, success, output, [], 0.1, 1200.0, 123,
				)
				self.assertNotEqual(result.exit_code, 0)
		clean = gf_maintenance.completed_command_result(
			"gut", ["godot"], 0, success, "", [], 0.1, 1200.0, 123,
		)
		self.assertEqual(clean.exit_code, 0)

	def test_godot_import_validates_configured_log_output(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			log = Path(directory) / "import.log"
			for stdout, log_text, expected in (
				("Import complete", "Import complete", 0),
				("", "Import complete", 0),
				("Import complete", "SCRIPT ERROR: Parse Error: fixture", 1),
			):
				with self.subTest(stdout=stdout, log_text=log_text):
					log.write_text(log_text, encoding="utf-8")
					result = gf_maintenance.completed_command_result(
						"godot_import", ["godot"], 0, stdout, "", [log], 0.1, 600.0, 123,
					)
					self.assertEqual(result.exit_code, expected)

	_AUTHORITY_SNAPSHOT_SHA256 = (
		"cdaa9e6a108219a5ef6fbee7e9547b212a4a3b720c1a96b9f41ec09293ac3fc2"
	)
	_EXECUTOR_PROJECTION_SHA256 = (
		"8ec9594b6c3156e6d0f9025dbfeac4488b29f360e3b1307e97f0c65b1f1ef52c"
	)

	def test_default_catalog_matches_authority_snapshot_exactly(self) -> None:
		catalog = gf_validation_catalog.build_validation_catalog(
			self._snapshot_context()
		)
		commands = catalog.command_definitions()
		snapshot = {
			"actions": [
				[name, self._normalize_snapshot_value(commands.get(name))]
				for name in catalog.action_names
			],
			"input_specs": [
				self._normalize_snapshot_value(spec.to_dict())
				for spec in catalog.input_specs
			],
			"dependencies": [
				[name, dependencies]
				for name, dependencies in catalog.dependencies().items()
			],
			"groups": [
				[name, actions]
				for name, actions in catalog.check_groups().items()
			],
			"suites": [
				[name, actions]
				for name, actions in catalog.suites().items()
			],
			"lanes": list(catalog.parallel_full_shard_suites),
		}
		encoded = json.dumps(
			snapshot,
			sort_keys=False,
			separators=(",", ":"),
			ensure_ascii=True,
		).encode("ascii")

		self.assertEqual(
			hashlib.sha256(encoded).hexdigest(),
			self._AUTHORITY_SNAPSHOT_SHA256,
			"Catalog declarations changed from the reviewed process-authority baseline.",
		)
		self.assertEqual(
			(
				len(snapshot["actions"]),
				len(snapshot["input_specs"]),
				len(snapshot["dependencies"]),
				len(snapshot["groups"]),
				len(snapshot["suites"]),
				len(snapshot["lanes"]),
			),
			(55, 2, 5, 12, 10, 4),
		)
		self.assertEqual(
			[name for name in catalog.action_names if name not in commands],
			["release_metadata"],
		)

	def test_default_catalog_owns_exactly_the_two_affected_input_specs(self) -> None:
		catalog = gf_validation_catalog.build_validation_catalog(
			self._snapshot_context()
		)
		expected_names = (
			"public_docs_boundary",
			"public_api_boundary",
		)

		self.assertIs(type(catalog.input_specs), tuple)
		self.assertEqual(
			tuple(spec.check_name for spec in catalog.input_specs),
			expected_names,
		)
		for spec in catalog.input_specs:
			with self.subTest(action_name=spec.check_name):
				self.assertIsInstance(
					spec,
					gf_validation_contracts.CheckInputSpec,
				)
				self.assertIs(catalog.input_spec(spec.check_name), spec)
		for action_name in catalog.action_names:
			if action_name not in expected_names:
				with self.subTest(undeclared_action_name=action_name):
					self.assertIsNone(catalog.input_spec(action_name))

	def test_context_materialization_is_isolated(self) -> None:
		first = gf_validation_catalog.build_validation_catalog(
			self._context("first")
		)
		first_before = first.command_definitions()
		second = gf_validation_catalog.build_validation_catalog(
			self._context("second")
		)
		first_after = first.command_definitions()
		second_commands = second.command_definitions()

		self.assertEqual(first_after, first_before)
		self.assertEqual(
			first_before["godot_import"][3],
			"<log-first>/godot_import.log",
		)
		self.assertEqual(
			second_commands["godot_import"][3],
			"<log-second>/godot_import.log",
		)
		self.assertEqual(first_before["gut_lifecycle_smoke"][0], "<python-first>")
		self.assertEqual(second_commands["gut_lifecycle_smoke"][0], "<python-second>")
		self.assertIn("-ghook=first", first_before["gut"])
		self.assertIn("-ghook=second", second_commands["gut"])
		self.assertEqual(
			first_before["mkdocs"][-1],
			(ROOT / "first" / "ai_analysis/mkdocs_site").as_posix(),
		)
		self.assertEqual(first_before["gdscript_warnings"][5], ".")
		self.assertEqual(first_before["gdscript_warnings"][-2:], ["--editor", "--quit"])

	def test_captured_catalog_projects_only_root_bound_static_commands(self) -> None:
		source_context = self._context("source")
		catalog = gf_validation_catalog.build_validation_catalog(source_context)
		target_root = ROOT / "projected-root"
		target_log_directory = target_root / "ai_analysis" / "godot_logs"

		projected = catalog.project_static_commands(
			root=target_root,
			godot_log_directory=target_log_directory,
		)
		expected = gf_validation_catalog.build_validation_catalog(
			replace(
				source_context,
				root=target_root,
				godot_log_directory=target_log_directory,
			)
		).command_definitions()

		self.assertEqual(projected, expected)
		self.assertEqual(
			projected["gut_lifecycle_smoke"][0],
			source_context.python_executable,
		)

	def test_catalog_timeout_policy_matches_reviewed_runner_values(self) -> None:
		catalog = gf_validation_catalog.build_validation_catalog(
			self._snapshot_context()
		)
		expected_overrides = {
			"code_quality_native_acceptance": 90,
			"gut": 1800,
			"gdscript_lsp_diagnostics": 660,
			"gut_lifecycle_smoke": 360,
			"ai_developer_adapter_acceptance": 900,
			"project_bootstrap_editor_smoke": 1200,
		}

		self.assertEqual(catalog.default_timeout_seconds, 600)
		self.assertEqual(catalog.timeout_overrides(), expected_overrides)
		self.assertEqual(catalog.timeout_floor_seconds("api"), 600)
		for action_name, timeout_seconds in expected_overrides.items():
			with self.subTest(action=action_name):
				self.assertEqual(
					catalog.timeout_floor_seconds(action_name),
					timeout_seconds,
				)

	def test_scene_placement_editor_smoke_has_one_headless_integration_owner(self) -> None:
		catalog = gf_validation_catalog.build_validation_catalog(
			self._snapshot_context()
		)
		action = "scene_placement_editor_smoke"
		self.assertIn(action, catalog.action_names)
		self.assertEqual(
			catalog.command_definitions()[action],
			[
				"<python>",
				"tests/gf_core/tools/scene_placement/run_editor_smoke.py",
				"--keep-logs",
			],
		)
		self.assertIs(
			catalog.executor_kind(action),
			gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
		)
		# 运行器应当只导入自己的隔离工程，在当前工作区导入会污染测试。
		self.assertEqual(catalog.check_graph.expand([action]), [action])
		for suite in ("framework-integration", "framework", "full", "release"):
			with self.subTest(suite=suite):
				self.assertEqual(catalog.plan(suite).actions.count(action), 1)
		for suite in ("quick", "api", "docs", "framework-static", "framework-gut", "framework-lsp"):
			with self.subTest(excluded_suite=suite):
				self.assertNotIn(action, catalog.plan(suite).actions)
		plan = gf_maintenance.parallel_full_shard_plan(catalog.plan("full"))
		self.assertEqual(
			[shard.name for shard in plan if action in shard.checks],
			["framework-integration"],
		)

	def test_authoring_editor_smokes_have_one_integration_owner_and_no_draft_entry(self) -> None:
		catalog = gf_validation_catalog.build_validation_catalog(
			self._snapshot_context()
		)
		expected_commands = {
			"code_quality_native_acceptance": [
				"<python>",
				"tests/gf_core/tools/code_quality/run_native_acceptance.py",
			],
			"config_workbench_editor_smoke": [
				"<python>",
				"tests/gf_core/tools/config_pipeline/run_editor_smoke.py",
			],
			"project_bootstrap_editor_smoke": [
				"<python>",
				"tests/gf_core/tools/project_bootstrap/run_editor_smoke.py",
				"--keep-logs",
			],
		}
		expected_suites = {"framework-integration", "framework", "full", "release"}
		plan = gf_maintenance.parallel_full_shard_plan(catalog.plan("full"))
		for action, command in expected_commands.items():
			with self.subTest(action=action):
				self.assertIn(action, catalog.action_names)
				self.assertEqual(catalog.command_definitions()[action], command)
				self.assertIs(
					catalog.executor_kind(action),
					gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
				)
				# 每个原生运行器分别导入自己的隔离工程。
				self.assertEqual(catalog.check_graph.expand([action]), [action])
				self.assertEqual(
					{suite for suite in catalog.suites() if action in catalog.plan(suite).actions},
					expected_suites,
				)
				for suite in expected_suites:
					self.assertEqual(catalog.plan(suite).actions.count(action), 1)
				# 草稿使用 quick 套件，须启动原生工具的检查应留给相应的集成任务。
				for suite in ("quick", "framework-static", "framework-gut", "framework-lsp"):
					self.assertNotIn(action, catalog.plan(suite).actions)
				self.assertEqual(
					[shard.name for shard in plan if action in shard.checks],
					["framework-integration"],
				)

	def test_editor_smoke_integration_budget_fits_both_workflow_deadlines(self) -> None:
		catalog = gf_validation_catalog.build_validation_catalog(
			self._snapshot_context()
		)
		for action, floor in {
			"gf_testing_acceptance": 600,
			"code_quality_native_acceptance": 90,
			"scene_placement_editor_smoke": 600,
			"config_workbench_editor_smoke": 600,
			"project_bootstrap_editor_smoke": 1200,
		}.items():
			with self.subTest(action=action):
				self.assertIn(action, catalog.action_names)
				self.assertEqual(catalog.timeout_floor_seconds(action), floor)
				self.assertEqual(gf_maintenance.resolve_check_timeout_seconds(action, 45), floor)
				self.assertEqual(
					gf_maintenance.resolve_check_timeout_seconds(action, floor + 300),
					floor + 300,
				)
		shard = next(
			item for item in gf_maintenance.parallel_full_shard_plan(catalog.plan("full"))
			if item.name == "framework-integration"
		)
		for override in (None, 45):
			with self.subTest(override=override):
				self.assertEqual(
					gf_maintenance.parallel_shard_timeout_seconds(
						shard, override, validation_catalog=catalog,
					),
					5250,
				)
		policy = gf_maintenance.gf_repository_policy
		self.assertEqual(policy.FRAMEWORK_CI_TIMEOUT_MINUTES, {
			"framework-gut": 60,
			"framework-lsp": 15,
			"framework-static": 20,
			"framework-integration": 90,
		})
		for filename, job in (("ci.yml", "framework-checks"), ("release.yml", "release-framework-checks")):
			with self.subTest(workflow=filename):
				source = (ROOT / ".github/workflows" / filename).read_text(encoding="utf-8")
				jobs, duplicates = policy.extract_ci_job_blocks(source)
				self.assertFalse(duplicates)
				self.assertEqual(
					policy.extract_matrix_suite_scalar(jobs[job], shard.name, "timeout_minutes"),
					"90",
				)
		self.assertGreater(policy.FRAMEWORK_CI_TIMEOUT_MINUTES[shard.name] * 60, 5250)

	def test_catalog_executor_policy_matches_reviewed_runner_values(self) -> None:
		catalog = gf_validation_catalog.build_validation_catalog(
			self._snapshot_context()
		)
		expected_in_process_actions = (
			"api",
			"ai_api",
			"docs",
			"changelog_policy",
			"codeql_suppression_policy",
			"diagnostic_policy",
			"gdscript_readability",
			"public_docs_boundary",
			"public_api_boundary",
			"resource_boundary",
			"content_package_boundary",
			"asset_lifecycle_boundary",
			"project_profile_artifacts",
			"package_boundary",
			"package_closure_audit",
			"package_source_boundary",
			"package_external_command_audit",
			"core_only_smoke",
			"package_focused_gut_mapping",
			"api_since_touched",
			"path_hygiene",
			"dependency_boundary",
			"maintenance_self_test",
			"project_settings_drift",
		)
		encoded = json.dumps(
			[
				[action_name, catalog.executor_kind(action_name).value]
				for action_name in catalog.action_names
			],
			ensure_ascii=True,
			separators=(",", ":"),
		).encode("ascii")
		executor_kinds = [
			catalog.executor_kind(action_name)
			for action_name in catalog.action_names
		]

		self.assertEqual(
			hashlib.sha256(encoded).hexdigest(),
			self._EXECUTOR_PROJECTION_SHA256,
		)
		self.assertTrue(all(isinstance(kind, str) for kind in executor_kinds))
		self.assertTrue(all(str(kind) == kind.value for kind in executor_kinds))
		self.assertTrue(all(format(kind) == kind.value for kind in executor_kinds))
		self.assertTrue(all(f"{kind}" == kind.value for kind in executor_kinds))
		self.assertTrue(all(
			json.dumps(kind) == json.dumps(kind.value)
			for kind in executor_kinds
		))
		self.assertEqual(catalog.in_process_action_names, expected_in_process_actions)
		self.assertEqual(catalog.deferred_action_names, ("release_metadata",))
		self.assertEqual(
			[
				action_name
				for action_name in catalog.action_names
				if catalog.executor_kind(action_name)
				is gf_validation_catalog.ValidationExecutorKind.IN_PROCESS
			],
			list(expected_in_process_actions),
		)
		self.assertEqual(
			sum(
				catalog.executor_kind(action_name)
				is gf_validation_catalog.ValidationExecutorKind.SUBPROCESS
				for action_name in catalog.action_names
			),
			31,
		)
		self.assertEqual(
			sum(
				catalog.executor_kind(action_name)
				is gf_validation_catalog.ValidationExecutorKind.IN_PROCESS
				for action_name in catalog.plan("full").actions
			),
			23,
		)
		self.assertIs(
			catalog.executor_kind("release_metadata"),
			gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
		)

	def test_readability_gate_and_fixtures_are_required_in_every_delivery_suite(self) -> None:
		catalog = gf_validation_catalog.build_validation_catalog(self._snapshot_context())
		fixture_commands = {
			"gdscript_readability_tests": "tests/gf_core/tools/test_gf_gdscript_readability.py",
			"gdscript_list_layout_tests": "tests/gf_core/tools/test_gf_gdscript_list_layout.py",
			"gdscript_expression_layout_tests": "tests/gf_core/tools/test_gf_gdscript_expression_layout.py",
			"gdscript_layout_integrity_tests": "tests/gf_core/tools/test_gf_gdscript_layout_integrity.py",
		}
		required = {"gdscript_readability", *fixture_commands}
		self.assertTrue(required.issubset(catalog.check_group("light_boundary")))
		for suite in ("quick", "framework-static", "framework", "full", "release"):
			with self.subTest(suite=suite):
				self.assertTrue(required.issubset(catalog.plan(suite).actions))
		self.assertIs(
			catalog.executor_kind("gdscript_readability"),
			gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
		)
		for check_name, script in fixture_commands.items():
			with self.subTest(check=check_name):
				self.assertEqual(catalog.command_definitions()[check_name][1:], [script])
				self.assertIs(catalog.executor_kind(check_name), gf_validation_catalog.ValidationExecutorKind.SUBPROCESS)

	def test_readability_fixture_discovery_runs_each_test_exactly_once(self) -> None:
		suite = unittest.TestLoader().discover(
			str(ROOT / "tests/gf_core/tools"), pattern="test_gf_gdscript*.py",
		)
		def test_ids(node):
			if isinstance(node, unittest.TestSuite):
				for child in node:
					yield from test_ids(child)
			else:
				yield node.id()
		identifiers = list(test_ids(suite))
		self.assertTrue(identifiers)
		self.assertEqual(len(identifiers), len(set(identifiers)))
		self.assertEqual(
			{identifier.split(".")[0] for identifier in identifiers},
			{
				"test_gf_gdscript_readability", "test_gf_gdscript_list_layout",
				"test_gf_gdscript_expression_layout", "test_gf_gdscript_layout_integrity",
			},
		)

	def test_readability_adapter_preserves_failed_report_and_snapshot_reader(self) -> None:
		report = {"ok": False, "complete": True, "status": "violations"}
		snapshot = gf_workspace_snapshot.WorkspaceSnapshot(ROOT)
		with (
			mock.patch.object(gf_maintenance, "_ACTIVE_WORKSPACE_SNAPSHOT", snapshot),
			mock.patch.object(
				gf_maintenance.gf_gdscript_readability,
				"audit_repository",
				return_value=report,
			) as audit,
		):
			adapter = gf_maintenance.maintenance_in_process_adapter_registry()[
				"gdscript_readability"
			]
			self.assertIs(adapter(), report)
			audit.assert_called_once_with(ROOT, read_text=snapshot.read_utf8_text_strict)

	def test_generated_bootstrap_scripts_use_the_same_readability_rules(self) -> None:
		from tests.gf_core.tools.project_bootstrap import run_editor_smoke as bootstrap_smoke

		with tempfile.TemporaryDirectory() as temporary:
			project = Path(temporary)
			for relative in bootstrap_smoke.GENERATED_SCRIPTS:
				path = project / relative
				path.parent.mkdir(parents=True, exist_ok=True)
				path.write_text("extends Node\n", encoding="utf-8", newline="\n")
			self.assertTrue(bootstrap_smoke.audit_generated_scripts(project)["ok"])
			(project / bootstrap_smoke.GENERATED_SCRIPTS[0]).write_text(
				'extends Node\nvar data = { "a": 1, "b": 2, "c": 3 }\n',
				encoding="utf-8",
				newline="\n",
			)
			report = bootstrap_smoke.audit_generated_scripts(project)
			self.assertFalse(report["ok"])
			self.assertIn("dictionary_layout", {issue["rule"] for issue in report["issues"]})

	def test_missing_generated_bootstrap_script_cannot_pass(self) -> None:
		from tests.gf_core.tools.project_bootstrap import run_editor_smoke as bootstrap_smoke

		with tempfile.TemporaryDirectory() as temporary:
			report = bootstrap_smoke.audit_generated_scripts(Path(temporary))
		self.assertFalse(report["ok"])
		self.assertEqual(len(report["issues"]), len(bootstrap_smoke.GENERATED_SCRIPTS))

	def test_generated_layout_failure_blocks_bootstrap_import_and_runtime(self) -> None:
		from tests.gf_core.tools.project_bootstrap import run_editor_smoke as bootstrap_smoke

		phases: list[str] = []

		def successful_phase(name: str, *_args: object) -> dict[str, object]:
			phases.append(name)
			return {"phase": name, "ok": True}

		with tempfile.TemporaryDirectory() as temporary:
			root = Path(temporary)
			output = io.StringIO()
			with (
				mock.patch.object(bootstrap_smoke, "ROOT", root),
				mock.patch.object(sys, "argv", ["run_editor_smoke.py"]),
				mock.patch.object(bootstrap_smoke.capture, "inventory", return_value={}),
				mock.patch.object(bootstrap_smoke.capture, "copy_inventory"),
				mock.patch.object(bootstrap_smoke.path_security, "read_pinned_regular_file", return_value=b"pass"),
				mock.patch.object(bootstrap_smoke, "write_runtime_fixtures"),
				mock.patch.object(bootstrap_smoke, "write_project"),
				mock.patch.object(bootstrap_smoke, "run_phase", side_effect=successful_phase),
				mock.patch.object(bootstrap_smoke, "check_products"),
				mock.patch.object(bootstrap_smoke, "audit_generated_scripts", return_value={"ok": False}) as audit,
				mock.patch.object(gf_maintenance, "capture_maintenance_process_environment", return_value={}),
				mock.patch.object(gf_maintenance, "make_core_plugin_bootstrap_smoke_environment", return_value={}),
				mock.patch.object(gf_maintenance, "resolve_godot_executable", return_value="godot-fixture"),
				mock.patch.object(
					gf_maintenance,
					"strict_process_boundary_temporary_directory",
					return_value=contextlib.nullcontext(root / "private"),
				),
				contextlib.redirect_stdout(output),
			):
				self.assertEqual(bootstrap_smoke.main(), 1)
			audit.assert_called_once()
			self.assertEqual(phases, ["import", "editor_modules"])
			self.assertFalse(json.loads(output.getvalue())["ok"])

	def test_runner_legacy_projections_come_from_catalog(self) -> None:
		catalog = gf_maintenance._VALIDATION_CATALOG
		legacy_groups = {
			"api": gf_maintenance.API_CHECKS,
			"docs": gf_maintenance.DOCS_CHECKS,
			"light_boundary": gf_maintenance.LIGHT_BOUNDARY_CHECKS,
			"module_boundary": gf_maintenance.MODULE_BOUNDARY_CHECKS,
			"quick": gf_maintenance.QUICK_CHECKS,
			"full": gf_maintenance.FULL_CHECKS,
			"release": gf_maintenance.RELEASE_CHECKS,
			"framework_gut": gf_maintenance.FRAMEWORK_GUT_CHECKS,
			"framework_lsp": gf_maintenance.FRAMEWORK_LSP_CHECKS,
			"framework_static": gf_maintenance.FRAMEWORK_STATIC_CHECKS,
			"framework_integration": gf_maintenance.FRAMEWORK_INTEGRATION_CHECKS,
			"framework": gf_maintenance.FRAMEWORK_CHECKS,
		}

		self.assertEqual(gf_maintenance.CHECK_DEFINITIONS, catalog.command_definitions())
		self.assertEqual(gf_maintenance.VALIDATION_ACTION_NAMES, catalog.action_names)
		self.assertEqual(gf_maintenance.CHECK_DEPENDENCIES, catalog.dependencies())
		for name, actions in legacy_groups.items():
			with self.subTest(group=name):
				self.assertEqual(actions, catalog.check_group(name))
		self.assertEqual(gf_maintenance.CHECK_SUITES, catalog.suites())
		self.assertEqual(
			gf_maintenance.PARALLEL_FULL_SHARD_SUITES,
			catalog.parallel_full_shard_suites,
		)
		self.assertIs(gf_maintenance.maintenance_check_graph(), catalog.check_graph)
		self.assertEqual(catalog.check_graph.expand(["release_metadata"]), ["release_metadata"])
		self.assertNotIn("release_metadata", gf_maintenance.CHECK_DEFINITIONS)
		self.assertIsNot(gf_maintenance.CHECK_SUITES["api"], gf_maintenance.API_CHECKS)
		adapter_registry = gf_maintenance.maintenance_in_process_adapter_registry()
		materializer_registry = (
			gf_maintenance.maintenance_deferred_command_materializer_registry()
		)
		self.assertEqual(
			tuple(adapter_registry),
			catalog.in_process_action_names,
		)
		self.assertEqual(
			tuple(materializer_registry),
			catalog.deferred_action_names,
		)
		binding = gf_maintenance.validate_validation_executor_registries(
			catalog,
			adapter_registry,
			materializer_registry,
		)
		self.assertEqual(
			tuple(binding.in_process_adapters),
			catalog.in_process_action_names,
		)
		self.assertEqual(
			tuple(binding.deferred_command_materializers),
			catalog.deferred_action_names,
		)

	def test_changelog_policy_adapter_binds_breaking_waiver(self) -> None:
		for allow_breaking_api in (False, True):
			with self.subTest(allow_breaking_api=allow_breaking_api), mock.patch.object(
				gf_maintenance,
				"changelog_policy",
				return_value={"ok": True},
			) as policy:
				adapter = gf_maintenance.maintenance_in_process_adapter_registry(
					allow_breaking_api=allow_breaking_api,
				)["changelog_policy"]
				self.assertEqual(adapter(), {"ok": True})

			policy.assert_called_once_with(
				allow_breaking_api=allow_breaking_api,
			)


	def test_plan_preserves_full_closure_and_isolated_lane_occurrences(self) -> None:
		catalog = gf_maintenance._VALIDATION_CATALOG
		plan = catalog.plan("full")
		owned_actions = [
			action
			for lane in plan.lanes
			for action in lane.owned_actions
		]

		self.assertEqual(len(plan.actions), 52)
		self.assertEqual(tuple(lane.name for lane in plan.lanes), catalog.parallel_full_shard_suites)
		self.assertEqual(set(owned_actions), set(catalog.check_group("full")))
		self.assertEqual(len(owned_actions), len(set(owned_actions)))
		self.assertEqual(
			sum(len(lane.execution_actions) for lane in plan.lanes),
			53,
			"隔离 lane 必须分别执行各自的依赖 occurrence，不能按全局 action 去重。",
		)
		self.assertEqual(
			[
				lane.name
				for lane in plan.lanes
				if "godot_import" in lane.execution_actions
			],
			["framework-lsp", "framework-gut"],
		)

	def test_validation_plan_and_lanes_reject_field_rebinding(self) -> None:
		plan = gf_maintenance._VALIDATION_CATALOG.plan("full")

		with self.assertRaises(FrozenInstanceError):
			setattr(plan, "suite", "quick")
		with self.assertRaises(FrozenInstanceError):
			setattr(plan.lanes[0], "execution_actions", ())
		self.assertIsInstance(plan.requested_actions, tuple)
		self.assertIsInstance(plan.actions, tuple)
		self.assertIsInstance(plan.lanes, tuple)
		self.assertTrue(all(
			isinstance(lane.owned_actions, tuple)
			and isinstance(lane.execution_actions, tuple)
			for lane in plan.lanes
		))


	def test_serial_runner_consumes_the_effective_plan_dependencies(self) -> None:
		plan = gf_maintenance._VALIDATION_CATALOG.plan(
			"framework-gut", ["gdscript_warnings"],
		)
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}

		def succeed(
			name: str,
			command: gf_maintenance.CommandIdentity,
			timeout_seconds: float,
			_output_callback: object,
			**_kwargs: object,
		) -> gf_maintenance.CommandResult:
			return gf_maintenance.CommandResult(
				name=name,
				command=list(command.effective),
				exit_code=0,
				stdout="",
				stderr="",
				timeout_seconds=timeout_seconds,
			)

		validation_executor_binding = _validation_executor_binding(
			gf_maintenance._VALIDATION_CATALOG,
			gf_maintenance.maintenance_in_process_adapter_registry(),
		)
		process_environment = {
			gf_maintenance.GODOT_EXECUTABLE_ENV_VAR: str(
				Path(sys.executable).resolve()
			),
		}
		with mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=succeed,
		):
			report = gf_maintenance.run_checks_with_active_snapshot(
				plan,
				validation_executor_binding=validation_executor_binding,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				workspace_state=workspace_state,
				process_environment=process_environment,
			)

		self.assertTrue(report["ok"])
		results = {result["name"]: result for result in report["results"]}
		for consumer in ("gdscript_warnings",):
			with self.subTest(consumer=consumer):
				self.assertEqual(
					results[consumer]["dependencies"],
					["godot_import"],
				)
				self.assertEqual(
					set(results[consumer]["dependency_fingerprints"]),
					{"godot_import"},
				)

	def test_serial_runner_consumes_the_catalog_timeout_floor(self) -> None:
		plan = gf_maintenance._VALIDATION_CATALOG.plan("api", ["api"])
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		adapter = mock.Mock(return_value={"ok": True})
		validation_executor_binding = _validation_executor_binding(
			gf_maintenance._VALIDATION_CATALOG,
			_in_process_adapter_registry_with(api=adapter),
		)
		with mock.patch.object(
			gf_maintenance._VALIDATION_CATALOG,
			"timeout_floor_seconds",
			return_value=321,
		) as timeout_floor:
			report = gf_maintenance.run_checks_with_active_snapshot(
				plan,
				validation_executor_binding=validation_executor_binding,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				workspace_state=workspace_state,
			)

		timeout_floor.assert_called_once_with("api")
		adapter.assert_called_once_with()
		self.assertEqual(
			report["results"][0]["timeout_budget"],
			{
				"policy_seconds": 321.0,
				"requested_minimum_seconds": None,
				"suite_remaining_seconds": None,
				"effective_seconds": 321.0,
			},
		)

	def test_run_checks_keeps_assigned_timeout_while_action_budget_decreases(self) -> None:
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		clock = [10.0]

		def fingerprint(*_args: object, **_kwargs: object) -> dict[str, object]:
			clock[0] = 11.1
			return dict(workspace_state)

		with mock.patch.object(
			gf_maintenance.time,
			"perf_counter",
			side_effect=lambda: clock[0],
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=fingerprint,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=lambda: {"ok": True}
			),
		):
			report = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				suite_timeout_seconds=90,
			)

		self.assertTrue(report["ok"])
		self.assertEqual(report["suite_timeout_seconds"], 90)
		self.assertEqual(
			report["results"][0]["timeout_budget"]["suite_remaining_seconds"],
			89.0,
		)

	def test_serial_runner_can_emit_complete_output_evidence_for_parallel_parent(self) -> None:
		plan = gf_maintenance._VALIDATION_CATALOG.plan("api", ["api"])
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		adapter_payload = {"ok": True, "details": "x" * 12001}
		binding = _validation_executor_binding(
			gf_maintenance._VALIDATION_CATALOG,
			_in_process_adapter_registry_with(
				api=mock.Mock(return_value=adapter_payload)
			),
		)

		report = gf_maintenance.run_checks_with_active_snapshot(
			plan,
			validation_executor_binding=binding,
			git_process=_SHARED_PROCESS_AUTHORITY.git,
			complete_output_evidence=True,
			workspace_state=workspace_state,
		)

		result = report["results"][0]
		expected_stdout = json.dumps(adapter_payload, ensure_ascii=False)
		self.assertGreater(len(expected_stdout), 12000)
		self.assertEqual(result["stdout"], expected_stdout)
		self.assertFalse(result["stdout_truncated"])
		self.assertEqual(result["stdout_char_count"], len(expected_stdout))
		self.assertEqual(
			result["stdout_sha256"],
			hashlib.sha256(expected_stdout.encode("utf-8")).hexdigest(),
		)

	def test_check_cli_forwards_complete_output_evidence_only_when_requested(self) -> None:
		for requested in (False, True):
			argv = ["gf_maintenance.py", "check", "--check", "docs", "--json"]
			if requested:
				argv = [
					"gf_maintenance.py",
					"--json-output",
					"build/p/complete-output-fixture.json",
					"check",
					"--check",
					"docs",
					"--jobs",
					"1",
					"--internal-complete-output-evidence",
					"--json",
				]
			with self.subTest(requested=requested), mock.patch.object(
				sys,
				"argv",
				argv,
			), mock.patch.object(
				gf_maintenance,
				"run_checks",
				return_value={"ok": True, "results": []},
			) as runner, mock.patch.object(
				gf_maintenance.maintenance_rendering,
				"print_output",
			) as print_output, mock.patch.object(
				gf_maintenance,
				"write_internal_complete_output_evidence_report",
			) as complete_writer:
				exit_code = gf_maintenance.main()

			self.assertEqual(exit_code, 0)
			self.assertIs(
				runner.call_args.kwargs["complete_output_evidence"],
				requested,
			)
			if requested:
				complete_writer.assert_called_once()
				print_output.assert_not_called()
			else:
				complete_writer.assert_not_called()
				print_output.assert_called_once()

		invalid_argv = (
			[
				"gf_maintenance.py",
				"check",
				"--check",
				"docs",
				"--jobs",
				"1",
				"--internal-complete-output-evidence",
			],
			[
				"gf_maintenance.py",
				"--json-output",
				"build/p/missing-job.json",
				"check",
				"--check",
				"docs",
				"--internal-complete-output-evidence",
			],
			[
				"gf_maintenance.py",
				"--json-output",
				"build/p/missing-check.json",
				"check",
				"--jobs",
				"1",
				"--internal-complete-output-evidence",
			],
		)
		for argv in invalid_argv:
			stderr = io.StringIO()
			with self.subTest(argv=argv), mock.patch.object(
				sys,
				"argv",
				argv,
			), mock.patch.object(
				gf_maintenance,
				"run_checks",
			) as runner, contextlib.redirect_stderr(stderr), self.assertRaises(
				SystemExit,
			) as raised:
				gf_maintenance.main()
			self.assertEqual(raised.exception.code, 2)
			self.assertIn(
				"requires --json-output, --jobs 1, and at least one explicit --check",
				stderr.getvalue(),
			)
			runner.assert_not_called()

	def test_executor_registry_failure_precedes_workspace_and_action_io(self) -> None:
		with mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value={},
		) as adapter_registry, mock.patch.object(
			gf_maintenance,
			"pin_godot_executable_selection",
			side_effect=AssertionError(
				"executor setup must fail before executable resolution"
			),
		) as executable_pin, mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=AssertionError("executor setup must fail before workspace I/O"),
		) as fingerprint, mock.patch.object(
			gf_maintenance,
			"materialize_check_command",
			side_effect=AssertionError("executor setup must fail before command materialization"),
		) as command, mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=AssertionError("executor setup must fail before subprocess execution"),
		) as subprocess_runner:
			report = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				allow_breaking_api=True,
			)

		self.assertFalse(report["ok"])
		self.assertEqual(report["completed_check_count"], 0)
		self.assertEqual(report["results"][0]["name"], "validation_executor_setup")
		adapter_registry.assert_called_once_with(allow_breaking_api=True)
		executable_pin.assert_not_called()
		fingerprint.assert_not_called()
		command.assert_not_called()
		subprocess_runner.assert_not_called()

	def test_invocation_environment_snapshot_precedes_registries_and_pin_follows_closure(
		self,
	) -> None:
		events: list[str] = []
		sentinel_name = "GF_TEST_INVOCATION_ENVIRONMENT"
		real_capture = gf_maintenance.capture_maintenance_process_environment
		real_adapters = gf_maintenance.maintenance_in_process_adapter_registry
		real_materializers = (
			gf_maintenance.maintenance_deferred_command_materializer_registry
		)
		real_validator = gf_maintenance.validate_validation_executor_registries

		def capture_environment() -> dict[str, str]:
			events.append("capture")
			return real_capture()

		def construct_adapters(*, allow_breaking_api: bool = False) -> dict[str, object]:
			events.append("adapters")
			self.assertFalse(allow_breaking_api)
			active_environment = gf_process_authority.active_process_environment()
			self.assertIsNotNone(active_environment)
			self.assertEqual(
				active_environment.values()[sentinel_name],
				"captured-at-entry",
			)
			os.environ[sentinel_name] = "changed-by-registry"
			return real_adapters(allow_breaking_api=allow_breaking_api)

		def construct_materializers() -> dict[str, object]:
			events.append("materializers")
			return real_materializers()

		def validate_registries(*args: object) -> object:
			events.append("validate")
			return real_validator(*args)

		def reject_pinned_environment(
			environment: dict[str, str],
			*,
			cwd: Path,
		) -> None:
			events.append("pin")
			self.assertEqual(cwd, ROOT)
			self.assertEqual(environment[sentinel_name], "captured-at-entry")
			raise gf_executable_resolution.EnvironmentNameAmbiguityError(
				"fixture frozen environment is invalid"
			)

		with patched_environment(
			{sentinel_name: "captured-at-entry"},
		), mock.patch.object(
			gf_maintenance,
			"capture_maintenance_process_environment",
			side_effect=capture_environment,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			side_effect=construct_adapters,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_deferred_command_materializer_registry",
			side_effect=construct_materializers,
		), mock.patch.object(
			gf_maintenance,
			"validate_validation_executor_registries",
			side_effect=validate_registries,
		), mock.patch.object(
			gf_maintenance,
			"pin_godot_executable_selection",
			side_effect=reject_pinned_environment,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=AssertionError(
				"invalid frozen environment must fail before workspace I/O"
			),
		) as fingerprint:
			report = gf_maintenance.run_checks(checks=["docs"], jobs=1)

		self.assertEqual(
			events,
			["capture", "adapters", "materializers", "validate", "pin"],
		)
		self.assertFalse(report["ok"])
		self.assertEqual(report["completed_check_count"], 0)
		self.assertEqual(
			report["results"][0]["name"],
			"validation_environment_setup",
		)
		fingerprint.assert_not_called()

	def test_materializer_registry_failure_precedes_workspace_and_action_io(self) -> None:
		with mock.patch.object(
			gf_maintenance,
			"maintenance_deferred_command_materializer_registry",
			return_value={},
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=AssertionError("executor setup must fail before workspace I/O"),
		) as fingerprint, mock.patch.object(
			gf_maintenance,
			"materialize_check_command",
			side_effect=AssertionError("executor setup must fail before command materialization"),
		) as command, mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=AssertionError("executor setup must fail before subprocess execution"),
		) as subprocess_runner:
			report = gf_maintenance.run_checks(checks=["docs"], jobs=1)

		self.assertFalse(report["ok"])
		self.assertEqual(report["completed_check_count"], 0)
		self.assertEqual(report["results"][0]["name"], "validation_executor_setup")
		fingerprint.assert_not_called()
		command.assert_not_called()
		subprocess_runner.assert_not_called()

	def test_executor_registry_constructor_failure_is_bounded_before_io(self) -> None:
		class HostileRegistryError(RuntimeError):
			def __str__(self) -> str:
				raise AssertionError("arbitrary registry exceptions must not be rendered")

		class HostileCatalogRegistryError(
			gf_validation_catalog.ValidationCatalogError
		):
			def __str__(self) -> str:
				raise AssertionError("constructor errors must not inherit validator trust")

		for error in (HostileRegistryError(), HostileCatalogRegistryError()):
			with self.subTest(error_type=type(error).__name__), mock.patch.object(
				gf_maintenance,
				"maintenance_in_process_adapter_registry",
				side_effect=error,
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				side_effect=AssertionError("executor setup must fail before workspace I/O"),
			) as fingerprint, mock.patch.object(
				gf_maintenance,
				"materialize_check_command",
				side_effect=AssertionError(
					"executor setup must fail before command materialization"
				),
			) as command:
				report = gf_maintenance.run_checks(checks=["docs"], jobs=1)

			self.assertFalse(report["ok"])
			self.assertEqual(report["results"][0]["name"], "validation_executor_setup")
			self.assertEqual(
				report["results"][0]["stderr"],
				"Validation executor registries could not be constructed.",
			)
			fingerprint.assert_not_called()
			command.assert_not_called()

	def test_executor_registry_constructor_preserves_cleanup_debt_identity(self) -> None:
		debt = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture registry cleanup debt",
			pid=123,
			process_tree_empty=False,
		)
		with mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			side_effect=debt,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=AssertionError("cleanup debt must escape before workspace I/O"),
		) as fingerprint:
			with self.assertRaises(
				gf_process_supervisor.SupervisedProcessCleanupError
			) as raised:
				gf_maintenance.run_checks(checks=["docs"], jobs=1)

		self.assertIs(raised.exception, debt)
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertFalse(raised.exception.process_boundary_quiescent)
		fingerprint.assert_not_called()

	def test_run_checks_captures_one_catalog_before_registry_construction(self) -> None:
		invocation_catalog = gf_maintenance.validation_catalog_for_root(ROOT)
		invocation_environment = _frozen_process_environment()

		with mock.patch.object(
			gf_maintenance,
			"validation_catalog_for_root",
			return_value=invocation_catalog,
		) as catalog_factory, mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
		), mock.patch.object(
			gf_maintenance,
			"validate_validation_executor_registries",
			side_effect=gf_validation_catalog.ValidationCatalogError("fixture stop"),
		) as validate_registries, mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=AssertionError("executor setup must fail before workspace I/O"),
		) as fingerprint:
			report = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				process_environment=invocation_environment,
			)

		self.assertFalse(report["ok"])
		self.assertEqual(report["results"][0]["name"], "validation_executor_setup")
		catalog_factory.assert_called_once_with(ROOT)
		validate_registries.assert_called_once()
		self.assertIs(validate_registries.call_args.args[0], invocation_catalog)
		fingerprint.assert_not_called()

	def test_parallel_executor_registry_failure_precedes_workspace_io(self) -> None:
		plan = gf_maintenance._VALIDATION_CATALOG.plan("full")
		with mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value={},
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=AssertionError("executor setup must fail before workspace I/O"),
		) as fingerprint, mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"capture_workspace",
			side_effect=AssertionError("executor setup must fail before workspace capture"),
		) as capture, mock.patch.object(
			gf_maintenance,
			"run_parallel_godot_isolation_probe",
			side_effect=AssertionError("executor setup must fail before isolation probe"),
		) as isolation_probe, mock.patch.object(
			gf_maintenance,
			"run_parallel_full_checks",
			side_effect=AssertionError("executor setup must fail before shard execution"),
		) as parallel_runner:
			report = gf_maintenance.run_checks(suite="full", jobs=2)

		self.assertFalse(report["ok"])
		self.assertEqual(report["checks"], list(plan.actions))
		self.assertEqual(report["check_graph"], plan.describe_graph())
		self.assertEqual(report["results"][0]["name"], "validation_executor_setup")
		self.assertEqual(report["execution"], "parallel_shards")
		self.assertEqual(report["jobs"], 2)
		fingerprint.assert_not_called()
		capture.assert_not_called()
		isolation_probe.assert_not_called()
		parallel_runner.assert_not_called()

	def test_parallel_runner_receives_breaking_waiver(self) -> None:
		plan = gf_maintenance._VALIDATION_CATALOG.plan("full")
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		captured_workspace = gf_maintenance.CapturedWorkspace(
			source_root=ROOT,
			head=str(workspace_state["head"]),
			binary_diff=b"",
			untracked_files=(),
			workspace_fingerprint=str(workspace_state["fingerprint"]),
		)
		parallel_report = {
			"ok": True,
			"suite": "full",
			"checks": list(plan.actions),
			"completed_check_count": len(plan.actions),
			"duration_seconds": 0.0,
			"check_graph": plan.describe_graph(),
			"workspace_fingerprint": workspace_state["fingerprint"],
			"results": [],
		}
		with tempfile.TemporaryDirectory() as temporary_directory:
			parallel_root = Path(temporary_directory) / "parallel"

			@contextlib.contextmanager
			def managed_directory(**_kwargs: object):
				parallel_root.mkdir()
				yield parallel_root

			with mock.patch.object(
				gf_maintenance,
				"pin_godot_executable_selection",
			), mock.patch.object(
				gf_maintenance.gf_process_authority,
				"freeze_process_authority",
				return_value=_SHARED_PROCESS_AUTHORITY,
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value=workspace_state,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"capture_workspace",
				return_value=captured_workspace,
			), mock.patch.object(
				gf_maintenance,
				"managed_validation_directory",
				side_effect=managed_directory,
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_full_checks",
				return_value=parallel_report,
			) as parallel_runner:
				report = gf_maintenance.run_checks(
					suite="full",
					jobs=2,
					allow_breaking_api=True,
					process_environment=_SHARED_PROCESS_AUTHORITY.environment,
				)

		self.assertTrue(report["ok"])
		parallel_runner.assert_called_once()
		self.assertIs(
			parallel_runner.call_args.kwargs["allow_breaking_api"],
			True,
		)

	def test_parallel_unresolved_godot_is_structured_before_shard_dispatch(self) -> None:
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		captured_workspace = gf_maintenance.CapturedWorkspace(
			source_root=ROOT,
			head=str(workspace_state["head"]),
			binary_diff=b"",
			untracked_files=(),
			workspace_fingerprint=str(workspace_state["fingerprint"]),
		)
		with tempfile.TemporaryDirectory() as temporary_directory:
			managed_root = Path(temporary_directory)

			@contextlib.contextmanager
			def managed_directory(*, prefix: str, **_kwargs: object):
				path = managed_root / prefix.rstrip("-")
				path.mkdir()
				yield path

			with patched_environment(
				{
					"GF_GODOT_EXECUTABLE": os.fspath(managed_root / "missing-godot"),
				},
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value=workspace_state,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"capture_workspace",
				return_value=captured_workspace,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
			), mock.patch.object(
				gf_maintenance,
				"managed_validation_directory",
				side_effect=managed_directory,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"materialize_workspace",
				return_value=ROOT,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				side_effect=AssertionError(
					"unresolved Godot must fail before parallel shard dispatch"
				),
			) as run_parallel:
				report = gf_maintenance.run_checks(suite="full", jobs=2)

		self.assertFalse(report["ok"])
		self.assertEqual(report["execution"], "parallel_shards")
		self.assertEqual(report["jobs"], 2)
		self.assertEqual(report["completed_check_count"], 0)
		self.assertEqual(report["results"][0]["name"], "validation_environment_setup")
		self.assertIn(
			"Godot executable could not be resolved",
			report["results"][0]["stderr"],
		)
		run_parallel.assert_not_called()

	def test_executor_setup_advisories_fail_closed_without_collection(self) -> None:
		with mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value={},
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=AssertionError("executor setup must fail before workspace I/O"),
		), mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
		) as inventory, mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
		) as affected_analyzer:
			report = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				validation_shadow=True,
				affected=True,
			)

		self.assertEqual(report["results"][0]["name"], "validation_executor_setup")
		self.assertEqual(report["validation_shadow"]["errors"], ["shadow_internal_error"])
		self.assertEqual(report["validation_shadow"]["executed_action_count"], 0)
		self.assertEqual(report["affected_analysis"]["errors"], ["affected_internal_error"])
		self.assertEqual(report["affected_analysis"]["unknown_count"], 1)
		self.assertEqual(report["affected_analysis"]["fallback_decision"], "execute")
		inventory.assert_not_called()
		affected_analyzer.assert_not_called()

	def test_serial_dispatch_uses_catalog_executor_kind(self) -> None:
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		for executor_kind in (
			gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
			gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
		):
			with self.subTest(executor_kind=executor_kind):
				catalog = self._minimal_catalog(actions=(
					("alpha", ("python",), executor_kind),
					(
						"beta",
						None,
						gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
					),
				))
				plan = catalog.plan("suite", ["alpha"])
				adapter = mock.Mock(return_value={"ok": True})
				registry = _validation_executor_binding(
					catalog,
					{"alpha": adapter}
					if executor_kind is gf_validation_catalog.ValidationExecutorKind.IN_PROCESS
					else {},
				)
				materialized_command = [
					str(Path(sys.executable).resolve()),
					"fixture.py",
					executor_kind.value,
				]
				subprocess_result = gf_maintenance.CommandResult(
					name="alpha",
					command=materialized_command,
					exit_code=0,
					stdout="",
					stderr="",
					timeout_seconds=10.0,
				)
				with mock.patch.object(
					gf_maintenance,
					"materialize_check_command",
					return_value=materialized_command,
				) as command, mock.patch.object(
					gf_maintenance,
					"make_check_input_fingerprint",
					wraps=gf_maintenance.make_check_input_fingerprint,
				) as input_fingerprint, mock.patch.object(
					gf_maintenance,
					"run_command",
					return_value=subprocess_result,
				) as subprocess_runner:
					report = gf_maintenance.run_checks_with_active_snapshot(
						plan,
						validation_executor_binding=registry,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						workspace_state=workspace_state,
					)

				self.assertTrue(report["ok"])
				self.assertEqual(report["results"][0]["command"], materialized_command)
				command.assert_called_once_with(
					"alpha",
					validation_executor_binding=registry,
					deferred_command_context=gf_maintenance.DeferredCommandContext(
						artifact_manifest="",
						allow_breaking_api=False,
					),
				)
				self.assertEqual(input_fingerprint.call_args.args[1], materialized_command)
				self.assertEqual(input_fingerprint.call_args.args[2], materialized_command)
				if executor_kind is gf_validation_catalog.ValidationExecutorKind.IN_PROCESS:
					adapter.assert_called_once_with()
					subprocess_runner.assert_not_called()
					self.assertEqual(report["results"][0]["execution"], "in_process")
				else:
					adapter.assert_not_called()
					identity = subprocess_runner.call_args.args[1]
					self.assertIsInstance(identity, gf_maintenance.CommandIdentity)
					self.assertEqual(list(identity.declared), materialized_command)
					self.assertEqual(list(identity.effective), materialized_command)
					self.assertIn("environment", subprocess_runner.call_args.kwargs)
					self.assertEqual(report["results"][0]["execution"], "subprocess")

	def test_serial_command_materialization_uses_the_bound_catalog(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				("custom-python", "custom.py"),
				gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		adapter = mock.Mock(return_value={"ok": True})
		binding = _validation_executor_binding(
			catalog,
			{"alpha": adapter},
		)
		report = gf_maintenance.run_checks_with_active_snapshot(
			catalog.plan("suite", ["alpha"]),
			validation_executor_binding=binding,
			git_process=_SHARED_PROCESS_AUTHORITY.git,
			workspace_state={
				"schema_version": 1,
				"head": "a" * 40,
				"dirty": False,
				"untracked_file_count": 0,
				"fingerprint": "b" * 64,
			},
		)

		self.assertTrue(report["ok"])
		self.assertEqual(report["results"][0]["command"], ["custom-python", "custom.py"])
		self.assertEqual(report["results"][0]["timeout_budget"]["policy_seconds"], 15.0)
		adapter.assert_called_once_with()

	def test_serial_godot_fingerprint_and_dispatch_share_one_frozen_identity(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				("godot", "--headless"),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		binding = _validation_executor_binding(catalog, {})
		with tempfile.TemporaryDirectory() as temporary_directory:
			godot_path = Path(temporary_directory) / (
				"fixture-godot.exe" if os.name == "nt" else "fixture-godot"
			)
			godot_path.write_bytes(b"fixture")
			if os.name != "nt":
				godot_path.chmod(0o755)
			process_environment = {
				gf_maintenance.GODOT_EXECUTABLE_ENV_VAR: str(godot_path),
				"PATH": "",
				"PATHEXT": ".EXE",
			}

			def succeed(
				name: str,
				identity: gf_maintenance.CommandIdentity,
				timeout: float,
				_output: object,
				**_kwargs: object,
			) -> gf_maintenance.CommandResult:
				return gf_maintenance.CommandResult(
					name=name,
					command=list(identity.effective),
					exit_code=0,
					stdout="",
					stderr="",
					timeout_seconds=timeout,
				)

			with mock.patch.object(
				gf_maintenance,
				"make_check_input_fingerprint",
				wraps=gf_maintenance.make_check_input_fingerprint,
			) as input_fingerprint, mock.patch.object(
				gf_maintenance,
				"run_command",
				side_effect=succeed,
			) as subprocess_runner:
				report = gf_maintenance.run_checks_with_active_snapshot(
					catalog.plan("suite", ["alpha"]),
					validation_executor_binding=binding,
					git_process=_SHARED_PROCESS_AUTHORITY.git,
					workspace_state={
						"schema_version": 1,
						"head": "a" * 40,
						"dirty": False,
						"untracked_file_count": 0,
						"fingerprint": "b" * 64,
					},
					process_environment=process_environment,
				)

		declared = ["godot", "--headless"]
		effective = [str(godot_path.resolve()), "--headless"]
		self.assertTrue(report["ok"])
		self.assertEqual(report["results"][0]["command"], effective)
		self.assertEqual(input_fingerprint.call_args.args[1], declared)
		self.assertEqual(input_fingerprint.call_args.args[2], effective)
		identity = subprocess_runner.call_args.args[1]
		self.assertEqual(list(identity.declared), declared)
		self.assertEqual(list(identity.effective), effective)
		fingerprint_args = input_fingerprint.call_args.args
		original_fingerprint = report["results"][0]["input_fingerprint"]
		self.assertNotEqual(
			gf_maintenance.make_check_input_fingerprint(
				fingerprint_args[0],
				["godot", "--editor"],
				fingerprint_args[2],
				fingerprint_args[3],
				fingerprint_args[4],
				fingerprint_args[5],
			),
			original_fingerprint,
		)
		self.assertNotEqual(
			gf_maintenance.make_check_input_fingerprint(
				fingerprint_args[0],
				fingerprint_args[1],
				["C:/forged/godot.exe", "--headless"],
				fingerprint_args[3],
				fingerprint_args[4],
				fingerprint_args[5],
			),
			original_fingerprint,
		)

	def test_serial_windows_mixed_case_godot_pin_survives_rebinding(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				("godot", "--headless"),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		binding = _validation_executor_binding(catalog, {})
		with tempfile.TemporaryDirectory() as temporary_directory:
			godot_path = Path(temporary_directory) / "fixture-godot.exe"
			godot_path.write_bytes(b"fixture")
			if os.name != "nt":
				godot_path.chmod(0o755)
			mixed_name = "gF_GoDoT_ExEcUtAbLe"
			mixed_nonce_name = (
				gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT.swapcase()
			)
			mixed_path_name = (
				gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT.swapcase()
			)
			process_environment = {
				mixed_name: str(godot_path),
				mixed_nonce_name: "late-observation",
				mixed_path_name: "res://build/gut-sharding/late/provenance.json",
				"PATH": "",
				"PATHEXT": ".EXE",
			}
			original_environment = dict(process_environment)
			real_resolver = gf_godot_process.resolve_godot_executable
			real_setter = gf_executable_resolution.set_owned_environment_value
			real_remover = gf_executable_resolution.remove_owned_environment_value

			def resolve_as_windows(
				configured: str = "godot",
				*,
				environment: dict[str, str],
				cwd: Path,
				platform_name: str | None = None,
			) -> str:
				return real_resolver(
					configured,
					environment=environment,
					cwd=cwd,
					platform_name="nt",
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

			def succeed(
				name: str,
				identity: gf_maintenance.CommandIdentity,
				timeout: float,
				_output: object,
				**_kwargs: object,
			) -> gf_maintenance.CommandResult:
				return gf_maintenance.CommandResult(
					name=name,
					command=list(identity.effective),
					exit_code=0,
					stdout="",
					stderr="",
					timeout_seconds=timeout,
				)

			with mock.patch.object(
				gf_maintenance,
				"resolve_godot_executable",
				side_effect=resolve_as_windows,
			), mock.patch.object(
				gf_maintenance,
				"set_owned_environment_value",
				side_effect=set_as_windows,
			), mock.patch.object(
				gf_maintenance,
				"remove_owned_environment_value",
				side_effect=remove_as_windows,
			), mock.patch.object(
				gf_maintenance,
				"run_command",
				side_effect=succeed,
			) as subprocess_runner:
				report = gf_maintenance.run_checks_with_active_snapshot(
					catalog.plan("suite", ["alpha"]),
					validation_executor_binding=binding,
					git_process=_SHARED_PROCESS_AUTHORITY.git,
					workspace_state={
						"schema_version": 1,
						"head": "a" * 40,
						"dirty": False,
						"untracked_file_count": 0,
						"fingerprint": "b" * 64,
					},
					process_environment=process_environment,
				)

		self.assertTrue(report["ok"])
		self.assertEqual(process_environment, original_environment)
		self.assertEqual(
			report["results"][0]["command"][0],
			str(godot_path.resolve()),
		)
		dispatch_environment = subprocess_runner.call_args.kwargs["environment"]
		self.assertEqual(
			[
				key
				for key in dispatch_environment
				if key.casefold()
				== gf_maintenance.GODOT_EXECUTABLE_ENV_VAR.casefold()
			],
			[gf_maintenance.GODOT_EXECUTABLE_ENV_VAR],
		)
		self.assertEqual(
			dispatch_environment[gf_maintenance.GODOT_EXECUTABLE_ENV_VAR],
			str(godot_path.resolve()),
		)
		for scrubbed_name in (
			gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT,
			gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT,
		):
			self.assertFalse(any(
				key.casefold() == scrubbed_name.casefold()
				for key in dispatch_environment
			))

	def test_serial_windows_ambiguous_godot_pin_is_a_setup_failure(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				("python", "-c", "pass"),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		binding = _validation_executor_binding(catalog, {})
		process_environment = {
			gf_maintenance.GODOT_EXECUTABLE_ENV_VAR: "first.exe",
			"gF_GoDoT_ExEcUtAbLe": "second.exe",
			"PATH": "",
			"PATHEXT": ".EXE",
		}
		original_environment = dict(process_environment)
		real_resolver = gf_godot_process.resolve_godot_executable

		def resolve_as_windows(
			configured: str = "godot",
			*,
			environment: dict[str, str],
			cwd: Path,
			platform_name: str | None = None,
		) -> str:
			return real_resolver(
				configured,
				environment=environment,
				cwd=cwd,
				platform_name="nt",
			)

		with mock.patch.object(
			gf_maintenance,
			"resolve_godot_executable",
			side_effect=resolve_as_windows,
		), mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=AssertionError(
				"an ambiguous selection environment must fail before dispatch"
			),
		) as subprocess_runner:
			report = gf_maintenance.run_checks_with_active_snapshot(
				catalog.plan("suite", ["alpha"]),
				validation_executor_binding=binding,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				workspace_state={
					"schema_version": 1,
					"head": "a" * 40,
					"dirty": False,
					"untracked_file_count": 0,
					"fingerprint": "b" * 64,
				},
				process_environment=process_environment,
			)

		self.assertFalse(report["ok"])
		self.assertEqual(report["completed_check_count"], 0)
		self.assertEqual(
			report["results"][0]["name"],
			"validation_environment_setup",
		)
		self.assertIn(
			f"ambiguous {gf_maintenance.GODOT_EXECUTABLE_ENV_VAR}",
			report["results"][0]["stderr"],
		)
		self.assertEqual(process_environment, original_environment)
		subprocess_runner.assert_not_called()

	def test_serial_identity_environment_failure_is_a_setup_failure(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				("godot", "--headless"),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		binding = _validation_executor_binding(catalog, {})
		with mock.patch.object(
			gf_maintenance,
			"pin_godot_executable_selection",
		), mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			side_effect=gf_executable_resolution.EnvironmentNameAmbiguityError(
				"fixture command environment is invalid"
			),
		), mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=AssertionError(
				"invalid command environments must fail before dispatch"
			),
		) as subprocess_runner:
			report = gf_maintenance.run_checks_with_active_snapshot(
				catalog.plan("suite", ["alpha"]),
				validation_executor_binding=binding,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				workspace_state={
					"schema_version": 1,
					"head": "a" * 40,
					"dirty": False,
					"untracked_file_count": 0,
					"fingerprint": "b" * 64,
				},
				process_environment={"PATH": ""},
			)

		self.assertFalse(report["ok"])
		self.assertEqual(report["completed_check_count"], 0)
		self.assertEqual(
			report["results"][0]["name"],
			"validation_environment_setup",
		)
		subprocess_runner.assert_not_called()

	def test_serial_unresolved_godot_fails_before_supervisor_dispatch(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				("godot", "--headless"),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		binding = _validation_executor_binding(catalog, {})
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		with tempfile.TemporaryDirectory() as temporary_directory:
			ambient_bin = Path(temporary_directory)
			ambient_godot = ambient_bin / (
				"godot.exe" if os.name == "nt" else "godot"
			)
			ambient_godot.write_bytes(b"ambient fixture")
			if os.name != "nt":
				ambient_godot.chmod(0o755)
			process_environment = {
				"PATH": "",
				"PATHEXT": ".EXE",
				"NoDefaultCurrentDirectoryInExePath": "1",
			}
			with patched_environment(
				{"PATH": str(ambient_bin)},
				clear=True,
			), mock.patch.object(
				gf_maintenance,
				"make_check_input_fingerprint",
				wraps=gf_maintenance.make_check_input_fingerprint,
			) as input_fingerprint, mock.patch.object(
				gf_maintenance,
				"run_command",
				side_effect=AssertionError("unresolved commands must not reach the runner"),
			) as subprocess_runner, mock.patch.object(
				gf_maintenance,
				"run_supervised_process",
				side_effect=AssertionError("unresolved commands must not reach the supervisor"),
			) as supervisor:
				report = gf_maintenance.run_checks_with_active_snapshot(
					catalog.plan("suite", ["alpha"]),
					validation_executor_binding=binding,
					git_process=_SHARED_PROCESS_AUTHORITY.git,
					workspace_state=workspace_state,
					process_environment=process_environment,
				)

		result = report["results"][0]
		self.assertFalse(report["ok"])
		self.assertEqual(result["exit_code"], 127)
		self.assertEqual(result["execution"], "not_started")
		self.assertEqual(
			result["command"],
			[
				gf_maintenance.UNRESOLVED_GODOT_EXECUTABLE_SENTINEL,
				"--headless",
			],
		)
		self.assertEqual(input_fingerprint.call_args.args[1], ["godot", "--headless"])
		self.assertIsNone(input_fingerprint.call_args.args[2])
		subprocess_runner.assert_not_called()
		supervisor.assert_not_called()

	def test_serial_unresolved_generic_executable_is_not_started(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				("fixture-missing-tool", "--version"),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		binding = _validation_executor_binding(catalog, {})
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		with mock.patch.object(
			gf_maintenance,
			"make_check_input_fingerprint",
			wraps=gf_maintenance.make_check_input_fingerprint,
		) as input_fingerprint, mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=AssertionError(
				"Unresolved generic commands must not reach the runner."
			),
		) as subprocess_runner, mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			side_effect=AssertionError(
				"Unresolved generic commands must not reach the supervisor."
			),
		) as supervisor:
			report = gf_maintenance.run_checks_with_active_snapshot(
				catalog.plan("suite", ["alpha"]),
				validation_executor_binding=binding,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				workspace_state=workspace_state,
				process_environment={
					"PATH": "",
					"PATHEXT": ".EXE",
					"NoDefaultCurrentDirectoryInExePath": "1",
				},
			)

		result = report["results"][0]
		self.assertFalse(report["ok"])
		self.assertEqual(result["exit_code"], 127)
		self.assertEqual(result["execution"], "not_started")
		self.assertEqual(
			result["command"],
			[
				gf_maintenance.UNRESOLVED_EXECUTABLE_SENTINEL,
				"--version",
			],
		)
		self.assertEqual(
			input_fingerprint.call_args.args[1],
			["fixture-missing-tool", "--version"],
		)
		self.assertIsNone(input_fingerprint.call_args.args[2])
		subprocess_runner.assert_not_called()
		supervisor.assert_not_called()

	def test_deferred_materializer_runs_once_before_either_executor(self) -> None:
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		context = gf_maintenance.DeferredCommandContext(
			artifact_manifest="artifact.json",
			allow_breaking_api=True,
		)
		for executor_kind in (
			gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
			gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
		):
			with self.subTest(executor_kind=executor_kind):
				catalog = self._minimal_catalog(actions=(
					("alpha", None, executor_kind),
					(
						"beta",
						("python",),
						gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
					),
				))
				adapter = mock.Mock(return_value={"ok": True})
				fixture_python = str(Path(sys.executable).resolve())
				materializer = mock.Mock(
					return_value=(fixture_python, "alpha.py")
				)
				binding = _validation_executor_binding(
					catalog,
					{"alpha": adapter}
					if executor_kind is gf_validation_catalog.ValidationExecutorKind.IN_PROCESS
					else {},
					{"alpha": materializer},
				)
				with mock.patch.object(
					gf_maintenance,
					"make_check_input_fingerprint",
					wraps=gf_maintenance.make_check_input_fingerprint,
				) as input_fingerprint, mock.patch.object(
					gf_maintenance,
					"run_command",
					side_effect=lambda name, command, timeout, _output, **_kwargs: (
						gf_maintenance.CommandResult(
							name=name,
							command=list(command.effective),
							exit_code=0,
							stdout="",
							stderr="",
							timeout_seconds=timeout,
						)
					),
				) as subprocess_runner:
					report = gf_maintenance.run_checks_with_active_snapshot(
						catalog.plan("suite", ["alpha"]),
						validation_executor_binding=binding,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						artifact_manifest=context.artifact_manifest,
						allow_breaking_api=context.allow_breaking_api,
						workspace_state=workspace_state,
					)

				self.assertTrue(report["ok"])
				materializer.assert_called_once_with(context)
				command = report["results"][0]["command"]
				self.assertEqual(command, [fixture_python, "alpha.py"])
				self.assertNotIn(gf_maintenance.DEFERRED_COMMAND_SENTINEL, command)
				self.assertEqual(input_fingerprint.call_args.args[1], command)
				self.assertEqual(input_fingerprint.call_args.args[2], command)
				if executor_kind is gf_validation_catalog.ValidationExecutorKind.IN_PROCESS:
					adapter.assert_called_once_with()
					subprocess_runner.assert_not_called()
				else:
					adapter.assert_not_called()
					identity = subprocess_runner.call_args.args[1]
					self.assertEqual(list(identity.declared), command)
					self.assertEqual(list(identity.effective), command)

	def test_release_metadata_materializes_legacy_empty_manifest_argv(self) -> None:
		for allow_breaking_api in (False, True):
			with self.subTest(allow_breaking_api=allow_breaking_api):
				context = gf_maintenance.DeferredCommandContext(
					artifact_manifest="",
					allow_breaking_api=allow_breaking_api,
				)
				expected = (
					sys.executable,
					"tools/gf_maintenance.py",
					"release-status",
					"--json",
					"--artifact-manifest",
					"",
				)
				if allow_breaking_api:
					expected = (*expected, "--allow-breaking-api")
				self.assertEqual(
					gf_maintenance.materialize_release_metadata_command(context),
					expected,
				)

	def test_release_metadata_empty_manifest_dispatch_preserves_result(self) -> None:
		binding = gf_maintenance.validate_validation_executor_registries(
			gf_maintenance._VALIDATION_CATALOG,
			gf_maintenance.maintenance_in_process_adapter_registry(),
			gf_maintenance.maintenance_deferred_command_materializer_registry(),
		)
		structured_stdout = json.dumps({
			"ok": False,
			"issues": ["Release status requires an artifact manifest."],
		})
		declared_command = [
			sys.executable,
			"tools/gf_maintenance.py",
			"release-status",
			"--json",
			"--artifact-manifest",
			"",
		]
		effective_command = [
			str(Path(sys.executable).resolve()),
			*declared_command[1:],
		]
		with mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=lambda name, command, timeout, _output, **_kwargs: (
				gf_maintenance.CommandResult(
					name=name,
					command=list(command.effective),
					exit_code=1,
					stdout=structured_stdout,
					stderr="",
					timeout_seconds=timeout,
				)
			),
		) as subprocess_runner:
			report = gf_maintenance.run_checks_with_active_snapshot(
				gf_maintenance._VALIDATION_CATALOG.plan(
					"release",
					["release_metadata"],
				),
				validation_executor_binding=binding,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				artifact_manifest="",
				workspace_state={
					"schema_version": 1,
					"head": "a" * 40,
					"dirty": False,
					"untracked_file_count": 0,
					"fingerprint": "b" * 64,
				},
			)

		result = report["results"][0]
		self.assertFalse(report["ok"])
		self.assertEqual(result["exit_code"], 1)
		self.assertEqual(result["execution"], "subprocess")
		self.assertEqual(json.loads(result["stdout"])["ok"], False)
		self.assertEqual(result["command"], effective_command)
		identity = subprocess_runner.call_args.args[1]
		self.assertEqual(list(identity.declared), declared_command)
		self.assertEqual(list(identity.effective), effective_command)

	def test_release_status_cli_accepts_explicit_empty_manifest(self) -> None:
		payload = {
			"ok": False,
			"issues": ["Release status requires --artifact-manifest."],
		}
		stdout = io.StringIO()
		with mock.patch.object(
			gf_maintenance,
			"release_status",
			return_value=payload,
		) as release_status, mock.patch.object(
			sys,
			"argv",
			[
				"gf_maintenance.py",
				"release-status",
				"--artifact-manifest",
				"",
				"--json",
			],
		), contextlib.redirect_stdout(stdout):
			exit_code = gf_maintenance.main()

		self.assertEqual(exit_code, 1)
		self.assertEqual(json.loads(stdout.getvalue()), payload)
		release_status.assert_called_once_with(
			"",
			allow_dirty=False,
			allow_breaking_api=False,
			artifact_manifest="",
		)

	def test_invalid_deferred_materializer_never_dispatches(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				None,
				gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
			),
			(
				"beta",
				("python",),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		invalid_materializers = {
			"list": mock.Mock(return_value=["python"]),
			"empty": mock.Mock(return_value=()),
			"empty part": mock.Mock(return_value=("",)),
			"non-string": mock.Mock(return_value=(object(),)),
			"sentinel": mock.Mock(return_value=(
				gf_maintenance.DEFERRED_COMMAND_SENTINEL,
			)),
			"exception": mock.Mock(side_effect=RuntimeError("fixture failure")),
		}
		for label, materializer in invalid_materializers.items():
			with self.subTest(label=label):
				adapter = mock.Mock(return_value={"ok": True})
				binding = _validation_executor_binding(
					catalog,
					{"alpha": adapter},
					{"alpha": materializer},
				)
				report = gf_maintenance.run_checks_with_active_snapshot(
					catalog.plan("suite", ["alpha"]),
					validation_executor_binding=binding,
					git_process=_SHARED_PROCESS_AUTHORITY.git,
					workspace_state={
						"schema_version": 1,
						"head": "a" * 40,
						"dirty": False,
						"untracked_file_count": 0,
						"fingerprint": "b" * 64,
					},
				)

				self.assertFalse(report["ok"])
				result = report["results"][0]
				self.assertEqual(result["execution"], "not_started")
				self.assertEqual(result["exit_code"], 125)
				self.assertEqual(
					result["command"],
					[
						gf_maintenance.DEFERRED_COMMAND_SENTINEL,
						"in_process",
						"alpha",
					],
				)
				adapter.assert_not_called()

	def test_deferred_materializer_cleanup_debt_escapes_unchanged(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				None,
				gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
			),
			(
				"beta",
				("python",),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		debt = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture deferred materializer cleanup debt",
			pid=123,
			process_tree_empty=False,
		)
		adapter = mock.Mock(return_value={"ok": True})
		binding = _validation_executor_binding(
			catalog,
			{"alpha": adapter},
			{"alpha": mock.Mock(side_effect=debt)},
		)

		with self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gf_maintenance.run_checks_with_active_snapshot(
				catalog.plan("suite", ["alpha"]),
				validation_executor_binding=binding,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				workspace_state={
					"schema_version": 1,
					"head": "a" * 40,
					"dirty": False,
					"untracked_file_count": 0,
					"fingerprint": "b" * 64,
				},
			)

		self.assertIs(raised.exception, debt)
		adapter.assert_not_called()

	def test_deferred_materializer_cleanup_debt_cause_chain_is_not_converted(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				None,
				gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
			),
			(
				"beta",
				("python",),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		debt = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture nested deferred materializer cleanup debt",
			pid=456,
			process_tree_empty=False,
		)
		try:
			raise debt
		except gf_process_supervisor.SupervisedProcessCleanupError:
			try:
				raise gf_maintenance.DeferredCommandMaterializationError(
					"fixture deferred materializer wrapper"
				) from debt
			except gf_maintenance.DeferredCommandMaterializationError as error:
				wrapped_error = error
		adapter = mock.Mock(return_value={"ok": True})
		binding = _validation_executor_binding(
			catalog,
			{"alpha": adapter},
			{"alpha": mock.Mock(side_effect=wrapped_error)},
		)

		with self.assertRaises(
			gf_maintenance.DeferredCommandMaterializationError
		) as raised:
			gf_maintenance.run_checks_with_active_snapshot(
				catalog.plan("suite", ["alpha"]),
				validation_executor_binding=binding,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				workspace_state={
					"schema_version": 1,
					"head": "a" * 40,
					"dirty": False,
					"untracked_file_count": 0,
					"fingerprint": "b" * 64,
				},
			)

		self.assertIs(raised.exception, wrapped_error)
		self.assertIs(raised.exception.__cause__, debt)
		adapter.assert_not_called()

	def test_run_checks_preserves_deferred_materializer_cleanup_debt_chain(self) -> None:
		debt = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture public-runner deferred materializer cleanup debt",
			pid=789,
			process_tree_empty=False,
		)
		try:
			raise debt
		except gf_process_supervisor.SupervisedProcessCleanupError:
			try:
				raise gf_maintenance.DeferredCommandMaterializationError(
					"fixture public-runner deferred materializer wrapper"
				) from debt
			except gf_maintenance.DeferredCommandMaterializationError as error:
				wrapped_error = error

		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		materializer = mock.Mock(side_effect=wrapped_error)
		materializers = dict(
			gf_maintenance.maintenance_deferred_command_materializer_registry()
		)
		materializers["release_metadata"] = materializer
		fingerprint = mock.Mock(return_value=workspace_state)
		with mock.patch.object(
			gf_maintenance,
			"pin_godot_executable_selection",
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			fingerprint,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_deferred_command_materializer_registry",
			return_value=materializers,
		), mock.patch.object(
			gf_maintenance,
			"exception_has_cleanup_debt",
			wraps=gf_process_supervisor.exception_has_cleanup_debt,
		) as classify_debt, mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=AssertionError("cleanup debt must stop command dispatch"),
		) as dispatch, mock.patch.object(
			gf_maintenance,
			"make_check_setup_failure",
			side_effect=AssertionError("cleanup debt must not become a setup result"),
		) as setup_failure:
			with self.assertRaises(
				gf_maintenance.DeferredCommandMaterializationError
			) as raised:
				gf_maintenance.run_checks(
					suite="release",
					checks=["release_metadata"],
					jobs=1,
					process_environment=_SHARED_PROCESS_AUTHORITY.environment,
				)

		self.assertIs(raised.exception, wrapped_error)
		self.assertIs(raised.exception.__cause__, debt)
		self.assertEqual(classify_debt.call_count, 3)
		self.assertTrue(all(
			call.args == (wrapped_error,)
			for call in classify_debt.call_args_list
		))
		materializer.assert_called_once()
		dispatch.assert_not_called()
		setup_failure.assert_not_called()
		self.assertEqual(fingerprint.call_count, 1)

	def test_deferred_materializer_is_not_called_for_unexecuted_actions(self) -> None:
		workspace_state = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "b" * 64,
		}
		blocked_catalog = self._minimal_catalog()
		blocked_materializer = mock.Mock(return_value=("python", "beta.py"))
		blocked_binding = _validation_executor_binding(
			blocked_catalog,
			{"alpha": mock.Mock(return_value={"ok": False})},
			{"beta": blocked_materializer},
		)
		blocked_report = gf_maintenance.run_checks_with_active_snapshot(
			blocked_catalog.plan("suite", ["beta"]),
			validation_executor_binding=blocked_binding,
			git_process=_SHARED_PROCESS_AUTHORITY.git,
			workspace_state=workspace_state,
		)

		blocked_materializer.assert_not_called()
		self.assertEqual(blocked_report["results"][1]["execution"], "blocked")
		self.assertEqual(
			blocked_report["results"][1]["command"],
			[
				gf_maintenance.DEFERRED_COMMAND_SENTINEL,
				"subprocess",
				"beta",
			],
		)

		deadline_catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				None,
				gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
			),
			(
				"beta",
				("python",),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		deadline_materializer = mock.Mock(return_value=("python", "alpha.py"))
		deadline_binding = _validation_executor_binding(
			deadline_catalog,
			{"alpha": mock.Mock(return_value={"ok": True})},
			{"alpha": deadline_materializer},
		)
		deadline_report = gf_maintenance.run_checks_with_active_snapshot(
			deadline_catalog.plan("suite", ["alpha"]),
			validation_executor_binding=deadline_binding,
			git_process=_SHARED_PROCESS_AUTHORITY.git,
			suite_timeout_seconds=0,
			workspace_state=workspace_state,
		)

		deadline_materializer.assert_not_called()
		self.assertEqual(deadline_report["results"][0]["execution"], "not_started")
		self.assertEqual(
			deadline_report["results"][0]["command"],
			[
				gf_maintenance.DEFERRED_COMMAND_SENTINEL,
				"in_process",
				"alpha",
			],
		)

	def test_static_command_does_not_require_a_deferred_materializer(self) -> None:
		catalog = self._minimal_catalog(
			actions=((
				"release_metadata",
				("sentinel", "static-command"),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),),
			dependencies=(),
			check_groups=(),
			suites=(("suite", ("release_metadata",)),),
			parallel_full_shard_suites=("suite",),
			timeout_overrides=(),
		)
		binding = _validation_executor_binding(catalog, {})

		self.assertEqual(
			gf_maintenance.materialize_check_command(
				"release_metadata",
				validation_executor_binding=binding,
				deferred_command_context=gf_maintenance.DeferredCommandContext(
					artifact_manifest="fixture.json",
					allow_breaking_api=True,
				),
			),
			["sentinel", "static-command"],
		)

	def test_in_process_failure_records_the_materialized_command(self) -> None:
		materialized_command = ["fixture-python", "fixture.py", "--sentinel"]
		result = gf_maintenance.run_in_process_check(
			"docs",
			materialized_command,
			mock.Mock(side_effect=RuntimeError("fixture failure")),
			10.0,
		)

		self.assertEqual(result.exit_code, 1)
		self.assertEqual(result.command, materialized_command)
		self.assertEqual(result.execution, "in_process")

	def test_in_process_cleanup_debt_escapes_unchanged(self) -> None:
		debt = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture in-process cleanup debt",
			pid=123,
			process_tree_empty=False,
		)
		with self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gf_maintenance.run_in_process_check(
				"docs",
				["fixture-python", "fixture.py"],
				mock.Mock(side_effect=debt),
				10.0,
			)

		self.assertIs(raised.exception, debt)
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertFalse(raised.exception.process_boundary_quiescent)

	def test_invalid_parallel_jobs_return_a_structured_plan_setup_failure(self) -> None:
		plan = gf_maintenance._VALIDATION_CATALOG.plan("quick")
		for suite_timeout_seconds in (None, 0):
			with self.subTest(
				suite_timeout_seconds=suite_timeout_seconds
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				side_effect=AssertionError("invalid jobs must fail before workspace I/O"),
			) as fingerprint:
				report = gf_maintenance.run_checks(
					suite="quick",
					jobs=2,
					suite_timeout_seconds=suite_timeout_seconds,
				)

			self.assertFalse(report["ok"])
			self.assertEqual(report["suite"], "quick")
			self.assertEqual(report["checks"], list(plan.actions))
			self.assertEqual(report["check_graph"], plan.describe_graph())
			self.assertEqual(report["workspace_fingerprint"], "0" * 64)
			self.assertEqual(report["execution"], "serial")
			self.assertEqual(report["jobs"], 1)
			self.assertEqual(
				report["results"][0]["name"],
				"parallel_validation_setup",
			)
			self.assertIn(
				"Parallel check jobs are supported only",
				report["results"][0]["stderr"],
			)
			fingerprint.assert_not_called()

	def test_rejects_duplicate_declarations_and_members(self) -> None:
		input_spec = self._input_spec("alpha")
		invalid_overrides = {
			"action": {
				"actions": (
					(
						"alpha",
						("python",),
						gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
					),
					(
						"alpha",
						("other",),
						gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
					),
				),
			},
			"dependency owner": {
				"dependencies": (("beta", ("alpha",)), ("beta", ("alpha",))),
			},
			"dependency member": {
				"dependencies": (("beta", ("alpha", "alpha")),),
			},
			"group": {
				"check_groups": (("group", ("alpha",)), ("group", ("beta",))),
			},
			"group member": {
				"check_groups": (("group", ("alpha", "alpha")),),
			},
			"suite": {
				"suites": (("suite", ("alpha",)), ("suite", ("beta",))),
			},
			"suite member": {
				"suites": (("suite", ("alpha", "alpha")),),
			},
			"lane": {
				"parallel_full_shard_suites": ("suite", "suite"),
			},
			"timeout override": {
				"timeout_overrides": (("alpha", 1), ("alpha", 2)),
			},
			"input spec": {
				"input_specs": (input_spec, input_spec),
			},
		}
		for label, overrides in invalid_overrides.items():
			with self.subTest(label=label), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				self._minimal_catalog(**overrides)

	def test_rejects_unknown_references(self) -> None:
		invalid_overrides = {
			"dependency owner": {"dependencies": (("unknown", ("alpha",)),)},
			"dependency target": {"dependencies": (("beta", ("unknown",)),)},
			"group action": {"check_groups": (("group", ("unknown",)),)},
			"suite action": {"suites": (("suite", ("unknown",)),)},
			"lane suite": {"parallel_full_shard_suites": ("unknown",)},
			"timeout action": {"timeout_overrides": (("unknown", 1),)},
			"input spec action": {
				"input_specs": (self._input_spec("unknown"),),
			},
		}
		for label, overrides in invalid_overrides.items():
			with self.subTest(label=label), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				self._minimal_catalog(**overrides)
		with self.assertRaises(gf_validation_catalog.ValidationCatalogError):
			self._minimal_catalog().check_group("unknown")
		with self.assertRaises(gf_validation_catalog.ValidationCatalogError):
			self._minimal_catalog().timeout_floor_seconds("unknown")
		with self.assertRaises(gf_validation_catalog.ValidationCatalogError):
			self._minimal_catalog().executor_kind("unknown")
		with self.assertRaises(gf_validation_catalog.ValidationCatalogError):
			self._minimal_catalog().static_command("unknown")
		with self.assertRaises(gf_validation_catalog.ValidationCatalogError):
			self._minimal_catalog().input_spec("unknown")

	def test_rejects_non_contract_input_spec_values(self) -> None:
		for invalid_input_spec in (None, object(), {"check_name": "alpha"}):
			with self.subTest(
				invalid_input_spec=invalid_input_spec
			), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				self._minimal_catalog(input_specs=(invalid_input_spec,))

	def test_catalog_allows_an_explicit_all_subprocess_executor_policy(self) -> None:
		catalog = self._minimal_catalog(actions=(
			(
				"alpha",
				("python",),
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		self.assertEqual(catalog.in_process_action_names, ())
		self.assertTrue(all(
			catalog.executor_kind(action_name)
			is gf_validation_catalog.ValidationExecutorKind.SUBPROCESS
			for action_name in catalog.action_names
		))

	def test_validation_executor_registries_must_close_catalog_exactly(self) -> None:
		catalog = self._minimal_catalog()
		adapter = lambda: {"ok": True}
		adapter_replacement = lambda: {"ok": False}
		materializer = lambda _context: ("python", "beta.py")
		materializer_replacement = lambda _context: ("replacement",)
		valid_adapters = {"alpha": adapter}
		valid_materializers = {"beta": materializer}
		validated = gf_maintenance.validate_validation_executor_registries(
			catalog,
			valid_adapters,
			valid_materializers,
		)
		self.assertIs(validated.catalog, catalog)
		self.assertEqual(tuple(validated.in_process_adapters), ("alpha",))
		self.assertEqual(tuple(validated.deferred_command_materializers), ("beta",))
		valid_adapters["alpha"] = adapter_replacement
		valid_adapters.clear()
		valid_materializers["beta"] = materializer_replacement
		valid_materializers.clear()
		self.assertIs(validated.in_process_adapters["alpha"], adapter)
		self.assertIs(
			validated.deferred_command_materializers["beta"],
			materializer,
		)
		with self.assertRaises(TypeError):
			validated.in_process_adapters["alpha"] = lambda: {"ok": False}
		with self.assertRaises(TypeError):
			validated.deferred_command_materializers["beta"] = (
				lambda _context: ("replacement",)
			)

		class DriftingCallableMapping(dict[str, object]):
			def __init__(self, name: str, binding: object) -> None:
				super().__init__({name: binding})
				self.binding = binding
				self.read_count = 0

			def __getitem__(self, key: str) -> object:
				self.read_count += 1
				return self.binding if self.read_count == 1 else object()

		drifting_adapters = DriftingCallableMapping("alpha", adapter)
		drifting_materializers = DriftingCallableMapping("beta", materializer)
		drift_binding = gf_maintenance.validate_validation_executor_registries(
			catalog,
			drifting_adapters,
			drifting_materializers,
		)
		self.assertEqual(drifting_adapters.read_count, 1)
		self.assertEqual(drifting_materializers.read_count, 1)
		self.assertIs(drift_binding.in_process_adapters["alpha"], adapter)
		self.assertIs(
			drift_binding.deferred_command_materializers["beta"],
			materializer,
		)

		class DuplicateKeyMapping(dict[str, object]):
			def __iter__(self):
				return iter(("alpha", "alpha"))

		invalid_adapter_registries = {
			"missing": {},
			"extra subprocess adapter": {
				"alpha": lambda: {"ok": True},
				"beta": lambda: {"ok": True},
			},
			"non-callable": {"alpha": object()},
			"non-string key": {1: lambda: {"ok": True}},
			"not a mapping": [("alpha", lambda: {"ok": True})],
			"duplicate key iteration": DuplicateKeyMapping({"alpha": adapter}),
		}
		for label, registry in invalid_adapter_registries.items():
			with self.subTest(label=label), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				gf_maintenance.validate_validation_executor_registries(
					catalog,
					registry,
					{"beta": materializer},
				)

		invalid_materializer_registries = {
			"missing": {},
			"extra static action": {
				"alpha": lambda _context: ("alpha",),
				"beta": materializer,
			},
			"non-callable": {"beta": object()},
			"non-string key": {1: materializer},
			"not a mapping": [("beta", materializer)],
		}
		for label, registry in invalid_materializer_registries.items():
			with self.subTest(label=label), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				gf_maintenance.validate_validation_executor_registries(
					catalog,
					{"alpha": adapter},
					registry,
				)

	def test_timeout_policy_rejects_non_positive_or_non_integer_seconds(self) -> None:
		for value in (True, 0, -1, 1.0, "1"):
			with self.subTest(default=value), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				self._minimal_catalog(default_timeout_seconds=value)
			with self.subTest(override=value), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				self._minimal_catalog(timeout_overrides=(("alpha", value),))

	def test_timeout_policy_rejects_malformed_override_declarations(self) -> None:
		for declarations in (
			(["alpha", 15],),
			(("alpha",),),
			(("alpha", 15, "extra"),),
		):
			with self.subTest(declarations=declarations), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				self._minimal_catalog(timeout_overrides=declarations)

	def test_dependency_topology_is_validated_during_catalog_construction(self) -> None:
		invalid_dependencies = {
			"self cycle": (("alpha", ("alpha",)),),
			"multi action cycle": (
				("alpha", ("beta",)),
				("beta", ("alpha",)),
			),
		}
		for label, dependencies in invalid_dependencies.items():
			with self.subTest(label=label), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			) as raised:
				self._minimal_catalog(dependencies=dependencies)
			self.assertIsInstance(raised.exception.__cause__, ValueError)

	def test_distinguishes_deferred_commands_from_invalid_static_commands(self) -> None:
		catalog = self._minimal_catalog()
		self.assertEqual(catalog.action_names, ("alpha", "beta"))
		self.assertEqual(catalog.command_definitions(), {"alpha": ["python"]})
		deferred_in_process = self._minimal_catalog(actions=(
			(
				"alpha",
				None,
				gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
			),
			(
				"beta",
				None,
				gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
			),
		))
		self.assertEqual(deferred_in_process.command_definitions(), {})
		self.assertIs(
			deferred_in_process.executor_kind("alpha"),
			gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
		)

		for command in ([], (), ("",), (1,), "python"):
			with self.subTest(command=command), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				self._minimal_catalog(actions=(
					(
						"alpha",
						command,
						gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
					),
					(
						"beta",
						None,
						gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
					),
				))
		for actions in (
			(("alpha", ("python",)),),
			(("alpha", ("python",), "in_process"),),
			(("alpha", ("python",), True),),
		):
			with self.subTest(actions=actions), self.assertRaises(
				gf_validation_catalog.ValidationCatalogError
			):
				self._minimal_catalog(actions=actions)

	def test_constructor_inputs_and_accessors_are_detached(self) -> None:
		command = ["python"]
		dependencies = ["alpha"]
		group = ["alpha", "beta"]
		suite = ["alpha", "beta"]
		lanes = ["suite"]
		timeout_overrides = [("alpha", 15)]
		input_spec = self._input_spec("alpha")
		input_specs = [input_spec]
		catalog = self._minimal_catalog(
			actions=(
				(
					"alpha",
					command,
					gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
				),
				(
					"beta",
					None,
					gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
				),
			),
			dependencies=(("beta", dependencies),),
			check_groups=(("group", group),),
			suites=(("suite", suite),),
			parallel_full_shard_suites=lanes,
			timeout_overrides=timeout_overrides,
			input_specs=input_specs,
		)
		command.append("mutated")
		dependencies.append("beta")
		group.append("alpha")
		suite.append("alpha")
		lanes.append("suite")
		timeout_overrides.append(("beta", 30))
		input_specs.append(self._input_spec("beta"))

		command_copy = catalog.command_definitions()
		static_command_copy = catalog.static_command("alpha")
		dependency_copy = catalog.dependencies()
		group_copy = catalog.check_groups()
		suite_copy = catalog.suites()
		timeout_copy = catalog.timeout_overrides()
		command_copy["alpha"].append("mutated")
		assert static_command_copy is not None
		static_command_copy.append("mutated")
		dependency_copy["beta"].append("beta")
		group_copy["group"].append("alpha")
		suite_copy["suite"].append("alpha")
		timeout_copy["alpha"] = 99

		self.assertEqual(catalog.action_names, ("alpha", "beta"))
		self.assertEqual(catalog.command_definitions(), {"alpha": ["python"]})
		self.assertEqual(catalog.static_command("alpha"), ["python"])
		self.assertIsNone(catalog.static_command("beta"))
		self.assertEqual(catalog.dependencies(), {"beta": ["alpha"]})
		self.assertEqual(catalog.check_groups(), {"group": ["alpha", "beta"]})
		self.assertEqual(catalog.suites(), {"suite": ["alpha", "beta"]})
		self.assertEqual(catalog.parallel_full_shard_suites, ("suite",))
		self.assertEqual(catalog.default_timeout_seconds, 10)
		self.assertEqual(catalog.timeout_overrides(), {"alpha": 15})
		self.assertEqual(catalog.timeout_floor_seconds("alpha"), 15)
		self.assertEqual(catalog.timeout_floor_seconds("beta"), 10)
		self.assertIs(type(catalog.input_specs), tuple)
		self.assertEqual(catalog.input_specs, (input_spec,))
		self.assertIs(catalog.input_spec("alpha"), input_spec)
		self.assertIsNone(catalog.input_spec("beta"))
		self.assertEqual(catalog.in_process_action_names, ("alpha",))
		self.assertEqual(catalog.deferred_action_names, ("beta",))
		self.assertIs(
			catalog.executor_kind("alpha"),
			gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
		)
		self.assertIs(
			catalog.executor_kind("beta"),
			gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
		)

	@staticmethod
	def _snapshot_context() -> gf_validation_catalog.ValidationCatalogContext:
		return gf_validation_catalog.ValidationCatalogContext(
			python_executable="<python>",
			root=ROOT,
			godot_log_directory=Path("<log>"),
			gut_lifecycle_cli_resource_path=(
				"res://tests/gf_core/support/gf_gut_cli.gd"
			),
			gut_shard_config_disabled_argument="-gconfig=",
			gut_lifecycle_hook_arguments=(
				"-gpre_run_script=res://tests/gf_core/support/gf_gut_pre_run_hook.gd",
				"-gpost_run_script=res://tests/gf_core/support/gf_gut_post_run_hook.gd",
			),
		)

	@staticmethod
	def _context(label: str) -> gf_validation_catalog.ValidationCatalogContext:
		return gf_validation_catalog.ValidationCatalogContext(
			python_executable=f"<python-{label}>",
			root=ROOT / label,
			godot_log_directory=Path(f"<log-{label}>"),
			gut_lifecycle_cli_resource_path=f"<gut-cli-{label}>",
			gut_shard_config_disabled_argument=f"<gut-config-{label}>",
			gut_lifecycle_hook_arguments=(f"-ghook={label}",),
		)

	@staticmethod
	def _minimal_catalog(**overrides: object) -> gf_validation_catalog.ValidationCatalog:
		arguments: dict[str, object] = {
			"actions": (
				(
					"alpha",
					("python",),
					gf_validation_catalog.ValidationExecutorKind.IN_PROCESS,
				),
				(
					"beta",
					None,
					gf_validation_catalog.ValidationExecutorKind.SUBPROCESS,
				),
			),
			"dependencies": (("beta", ("alpha",)),),
			"check_groups": (("group", ("alpha", "beta")),),
			"suites": (("suite", ("alpha", "beta")),),
			"parallel_full_shard_suites": ("suite",),
			"default_timeout_seconds": 10,
			"timeout_overrides": (("alpha", 15),),
			"input_specs": (),
		}
		arguments.update(overrides)
		return gf_validation_catalog.ValidationCatalog(**arguments)

	@staticmethod
	def _input_spec(action_name: str) -> gf_validation_contracts.CheckInputSpec:
		return gf_validation_contracts.CheckInputSpec(
			check_name=action_name,
			source_rules=(
				gf_validation_contracts.PathRule("exact", "README.md"),
			),
			implementation_files=("tools/gf_maintenance.py",),
		)

	@staticmethod
	def _normalize_snapshot_value(value: object) -> object:
		if isinstance(value, str):
			return value.replace(ROOT.as_posix(), "<root>")
		if isinstance(value, list):
			return [
				ValidationCatalogContractTests._normalize_snapshot_value(item)
				for item in value
			]
		return value


class ParallelBlockedReportTests(unittest.TestCase):
	def _fixture(self, workspace: Path) -> tuple[dict[str, object], object, object, object]:
		in_process = gf_validation_catalog.ValidationExecutorKind.IN_PROCESS
		subprocess_kind = gf_validation_catalog.ValidationExecutorKind.SUBPROCESS
		actions = (
			("first", ("fixture-first",), in_process),
			("healthy", ("fixture-healthy",), in_process),
			("second", ("fixture-second",), in_process),
			("local", ("fixture-local",), in_process),
			("static", ("python", "fixture-static.py"), subprocess_kind),
			("deferred", None, subprocess_kind),
			("gut", ("python", "fixture-gut.py"), subprocess_kind),
			("downstream", ("fixture-downstream",), in_process),
		)
		catalog = gf_validation_catalog.ValidationCatalog(
			actions=actions,
			dependencies=tuple(
				(name, ("first", "healthy", "second"))
				for name in ("local", "static", "deferred", "gut")
			) + (("downstream", ("static",)),),
			check_groups=(),
			suites=(("quick", tuple(name for name, _command, _kind in actions)),),
			parallel_full_shard_suites=("quick",),
			default_timeout_seconds=10,
			timeout_overrides=(),
			input_specs=(),
		)
		adapters = {
			name: mock.Mock(return_value={"ok": name == "healthy"})
			for name, _command, kind in actions if kind is in_process
		}
		materializer = mock.Mock(side_effect=AssertionError("blocked action was materialized"))
		binding = _validation_executor_binding(catalog, adapters, {"deferred": materializer})
		plan = catalog.plan("quick")
		workspace_state = {
			"schema_version": 1, "head": "a" * 40, "dirty": False,
			"untracked_file_count": 0, "fingerprint": "b" * 64,
		}
		with mock.patch.object(gf_maintenance, "pin_godot_executable_selection"), mock.patch.object(
			gf_maintenance, "run_command", side_effect=AssertionError("blocked action was executed"),
		):
			report = gf_maintenance.run_checks_with_active_snapshot(
				plan, binding, git_process=_SHARED_PROCESS_AUTHORITY.git,
				workspace_state=workspace_state, complete_output_evidence=True,
			)
		materializer.assert_not_called()
		adapters["local"].assert_not_called()
		adapters["downstream"].assert_not_called()
		# 动作执行由测试模拟，报告仍须绑定到读取它的隔离工程。
		for result in report["results"]:
			result["cwd"] = str(workspace)
		report.update({
			"workspace": workspace_state, "execution": "serial", "jobs": 1,
			"workspace_snapshot": {name: 0 for name in gf_maintenance.PARALLEL_SHARD_SNAPSHOT_FIELDS},
		})
		identities = {}
		for name, command, kind in actions:
			declared = command or ("python", "fixture-materialized.py")
			effective = ((str(Path(sys.executable).resolve()), *declared[1:])
				if kind is subprocess_kind else declared)
			identities[name] = gf_maintenance.CommandIdentity(declared=declared, effective=effective)
		contract = gf_maintenance.ParallelShardCommandContract(identities=identities)
		runner = gf_maintenance.ParallelShardResult(
			name="fixture", command=(sys.executable, "fixture.py"), workspace=workspace,
			exit_code=1, process_exit_code=1, stdout="", stderr="", timed_out=False,
			cancelled=False, duration_seconds=0.1, pid=123, started=True,
			process_boundary_quiescent=True,
		)
		return report, catalog, contract, runner

	def _load(self, report: dict[str, object], catalog: object, contract: object, runner: object) -> tuple[object, str]:
		path = runner.workspace / "report.json"
		path.write_text(json.dumps(report, ensure_ascii=False), encoding="utf-8", newline="\n")
		return gf_maintenance.load_parallel_shard_report(
			runner, path, list(report["checks"]), report["workspace"],
			validation_catalog=catalog, expected_command_contract=contract,
			expected_check_graph=catalog.plan("quick").describe_graph(),
		)

	def test_produced_blocked_results_survive_parallel_report_loading(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			fixture = self._fixture(Path(directory))
			loaded, issue = self._load(*fixture)
		self.assertEqual(issue, "")
		self.assertIsNotNone(loaded)
		self.assertFalse(loaded["ok"])
		self.assertEqual(len(loaded["results"]), 8)
		for result in loaded["results"][3:7]:
			self.assertEqual(result["blocked_by"], ["first", "second"])
			self.assertEqual(result["execution"], "blocked")
		self.assertEqual(loaded["results"][-1]["blocked_by"], ["static"])
		self.assertNotIn("gut_lifecycle_report", loaded["results"][6])

	def test_blocked_static_command_uses_frozen_child_projection(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			report, child_catalog, contract, runner = self._fixture(Path(directory))
			authority_catalog = gf_validation_catalog.ValidationCatalog(
				actions=tuple((
					name,
					("python", "/parent/source/fixture-static.py")
					if name == "static" else child_catalog.static_command(name),
					child_catalog.executor_kind(name),
				) for name in child_catalog.action_names),
				dependencies=tuple(child_catalog.dependencies().items()),
				check_groups=(), suites=(("quick", child_catalog.action_names),),
				parallel_full_shard_suites=("quick",), default_timeout_seconds=10,
				timeout_overrides=(), input_specs=(),
			)
			self.assertNotEqual(authority_catalog.static_command("static"), report["results"][4]["command"])
			loaded, issue = self._load(report, authority_catalog, contract, runner)
			self.assertEqual(issue, "")
			self.assertIsNotNone(loaded)
			mutated = copy.deepcopy(report)
			mutated["results"][4]["command"] = list(contract.identities["static"].effective)
			self.assertIn("command", self._load(mutated, authority_catalog, contract, runner)[1])
			mutated = copy.deepcopy(report)
			mutated["results"][4]["input_fingerprint"] = "0" * 64
			self.assertIn("input_fingerprint", self._load(mutated, authority_catalog, contract, runner)[1])
			mutated = copy.deepcopy(report)
			mutated["results"][4]["dependency_fingerprints"]["first"] = "0" * 64
			self.assertIn("dependency fingerprints", self._load(mutated, authority_catalog, contract, runner)[1])

	def test_blocked_results_reject_invalid_dependency_claims(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			report, catalog, contract, runner = self._fixture(Path(directory))
			for invalid in (
				None, "first", [], ["first"], ["first", "first"], ["second", "first"],
				["unknown"], ["healthy"], [True], [1], [{}], [""], ["static"],
			):
				with self.subTest(blocked_by=invalid):
					mutated = copy.deepcopy(report)
					mutated["results"][3]["blocked_by"] = invalid
					loaded, issue = self._load(mutated, catalog, contract, runner)
					self.assertIsNone(loaded)
					self.assertIn("blocked_by", issue)
			mutated = copy.deepcopy(report)
			del mutated["results"][3]["blocked_by"]
			self.assertIn("blocked_by", self._load(mutated, catalog, contract, runner)[1])
			mutated = copy.deepcopy(report)
			mutated["results"][3]["execution"] = "in_process"
			del mutated["results"][3]["blocked_by"]
			self.assertIn("failed dependencies", self._load(mutated, catalog, contract, runner)[1])

	def test_blocked_results_reject_executed_or_successful_outcomes(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			report, catalog, contract, runner = self._fixture(Path(directory))
			for changes in (
				{"exit_code": 0}, {"exit_code": 1}, {"timed_out": True, "exit_code": 124},
				{"cancelled": True, "exit_code": 130}, {"duration_seconds": 0.1},
				{"pid": 123}, {"process_exit_code": 0}, {"streamed_output": True},
				{"gut_lifecycle_report": {}}, {"stdout": "executed"},
				{"execution": "in_process"}, {"unrecognized": []},
			):
				with self.subTest(changes=changes):
					mutated = copy.deepcopy(report)
					mutated["results"][3].update(changes)
					loaded, issue = self._load(mutated, catalog, contract, runner)
					self.assertIsNone(loaded)
					self.assertTrue(issue)
			for invalid in ([], ["first"]):
				mutated = copy.deepcopy(report)
				mutated["results"][1]["blocked_by"] = invalid
				self.assertIsNone(self._load(mutated, catalog, contract, runner)[0])


class StrictJsonBoundaryTests(unittest.TestCase):
	def test_strict_encoder_rejects_non_finite_numbers(self) -> None:
		with self.assertRaises(ValueError):
			gf_maintenance_rendering.encode_strict_json({"value": float("nan")})

	def test_internal_complete_output_writer_enforces_exact_utf8_limit_atomically(self) -> None:
		data = {"ok": True, "text": "\u754c\nfixture"}
		encoded = gf_maintenance_rendering.encode_strict_json(
			data,
			indent=2,
			trailing_newline=True,
		).encode("utf-8")
		with tempfile.TemporaryDirectory() as temporary_directory:
			path = Path(temporary_directory) / "report.json"
			gf_maintenance.write_internal_complete_output_evidence_report(
				path,
				data,
				max_utf8_bytes=len(encoded),
			)
			self.assertEqual(path.read_bytes(), encoded)
			original_bytes = path.read_bytes()
			with self.assertRaisesRegex(ValueError, "bounded UTF-8 size limit"):
				gf_maintenance.write_internal_complete_output_evidence_report(
					path,
					data,
					max_utf8_bytes=len(encoded) - 1,
				)
			self.assertEqual(path.read_bytes(), original_bytes)
			self.assertEqual(list(path.parent.iterdir()), [path])

	def test_atomic_json_writer_preserves_old_target_when_replace_fails(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			target = Path(temporary_directory) / "report.json"
			target.write_text('{"old":true}\n', encoding="utf-8")
			with mock.patch.object(
				gf_maintenance_rendering.os,
				"replace",
				side_effect=OSError("injected replace failure"),
			):
				with self.assertRaises(OSError):
					gf_maintenance_rendering.write_json_object_atomic(target, {"new": True})
			self.assertEqual(target.read_text(encoding="utf-8"), '{"old":true}\n')
			self.assertEqual(list(target.parent.glob(f".{target.name}.*.tmp")), [])

	def test_lsp_json_writers_are_strict_and_atomic(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			target = Path(temporary_directory) / "lsp.json"
			target.write_text('{"old":true}\n', encoding="utf-8")
			with self.assertRaises(ValueError):
				gdscript_lsp_diagnostics._write_json(target, {"value": float("inf")})
			self.assertEqual(target.read_text(encoding="utf-8"), '{"old":true}\n')
			gdscript_lsp_diagnostics._write_connection_audit_log(target, {"ok": True})
			self.assertEqual(json.loads(target.read_text(encoding="utf-8")), {"ok": True})


class GutLifecycleSmokeBoundaryTests(unittest.TestCase):
	def test_unresolved_godot_preserves_json_without_process_dispatch(self) -> None:
		stdout = io.StringIO()
		resolution_error = gf_maintenance.GodotExecutableResolutionError(
			"fixture unresolved"
		)
		with tempfile.TemporaryDirectory() as temporary_directory, patched_environment(
			{"PATH": "frozen-lifecycle-path"},
			clear=True,
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"LOG_ROOT",
			Path(temporary_directory),
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"resolve_godot_executable",
			side_effect=resolution_error,
		) as resolve_godot, mock.patch.object(
			gf_gut_lifecycle_smoke,
			"run_supervised_process",
			side_effect=AssertionError("unresolved Godot must not dispatch scenarios"),
		) as supervisor, mock.patch.object(
			sys,
			"argv",
			["gf_gut_lifecycle_smoke.py", "--json"],
		), contextlib.redirect_stdout(stdout):
			exit_code = gf_gut_lifecycle_smoke.main()

		payload = json.loads(stdout.getvalue())
		self.assertEqual(exit_code, 1)
		self.assertFalse(payload["ok"])
		self.assertEqual(payload["scenario_count"], len(gf_gut_lifecycle_smoke.SCENARIOS))
		self.assertEqual(payload["failure_count"], payload["scenario_count"])
		self.assertTrue(all(
			scenario["process_exit_code"] is None
			and scenario["issues"] == [
				"Godot executable could not be resolved before scenario dispatch."
			]
			for scenario in payload["scenarios"]
		))
		self.assertEqual(resolve_godot.call_count, len(gf_gut_lifecycle_smoke.SCENARIOS))
		self.assertTrue(all(
			call.args == ("godot",)
			and call.kwargs["cwd"] == ROOT
			and call.kwargs["environment"]["PATH"] == "frozen-lifecycle-path"
			for call in resolve_godot.call_args_list
		))
		supervisor.assert_not_called()

	def test_structured_no_child_start_remains_an_ordinary_scenario_failure(self) -> None:
		original = FileNotFoundError("fixture missing Godot")
		start_error = gf_maintenance.gf_process_supervisor.SupervisedProcessStartError(
			original
		)
		scenario = gf_gut_lifecycle_smoke.SCENARIOS[2]
		mixed_bootstrap_name = "gF_gUt_LiFeCyClE_bOoTsTrAp_FiXtUrE"
		base_environment = {
			"PATH": "frozen-lifecycle-path",
			"FROZEN_MARKER": "captured",
			mixed_bootstrap_name: "stale",
		}
		real_setter = gf_executable_resolution.set_owned_environment_value
		real_remover = gf_executable_resolution.remove_owned_environment_value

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

		with tempfile.TemporaryDirectory() as temporary_directory, patched_environment(
			{"PATH": "ambient-path", "AMBIENT_ONLY": "must-not-leak"},
			clear=True,
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"LOG_ROOT",
			Path(temporary_directory),
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"set_owned_environment_value",
			side_effect=set_as_windows,
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"remove_owned_environment_value",
			side_effect=remove_as_windows,
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"resolve_godot_executable",
			return_value="fixture-godot",
		) as resolve_godot, mock.patch.object(
			gf_gut_lifecycle_smoke,
			"run_supervised_process",
			side_effect=start_error,
		) as supervisor:
			result = gf_gut_lifecycle_smoke.run_scenario(
				"fixture-godot",
				scenario,
				base_environment=base_environment,
			)
		self.assertFalse(result.ok)
		self.assertIn("before a child was created", result.issues[0])
		self.assertIs(
			resolve_godot.call_args.kwargs["environment"],
			supervisor.call_args.kwargs["environment"],
		)
		dispatch_environment = supervisor.call_args.kwargs["environment"]
		self.assertEqual(dispatch_environment["PATH"], "frozen-lifecycle-path")
		self.assertEqual(dispatch_environment["FROZEN_MARKER"], "captured")
		self.assertEqual(
			dispatch_environment[
				gf_gut_lifecycle_smoke.BOOTSTRAP_FIXTURE_ENVIRONMENT
			],
			scenario.bootstrap_fixture,
		)
		self.assertEqual(
			[
				name
				for name in dispatch_environment
				if name.casefold()
				== gf_gut_lifecycle_smoke.BOOTSTRAP_FIXTURE_ENVIRONMENT.casefold()
			],
			[gf_gut_lifecycle_smoke.BOOTSTRAP_FIXTURE_ENVIRONMENT],
		)
		self.assertNotIn("AMBIENT_ONLY", dispatch_environment)
		self.assertEqual(base_environment[mixed_bootstrap_name], "stale")
		self.assertNotIn(
			gf_gut_lifecycle_smoke.BOOTSTRAP_FIXTURE_ENVIRONMENT,
			base_environment,
		)

	def test_clean_scenario_scrubs_all_windows_bootstrap_aliases(self) -> None:
		original = FileNotFoundError("fixture missing Godot")
		start_error = gf_process_supervisor.SupervisedProcessStartError(original)
		canonical_name = gf_gut_lifecycle_smoke.BOOTSTRAP_FIXTURE_ENVIRONMENT
		mixed_name = "gF_gUt_LiFeCyClE_bOoTsTrAp_FiXtUrE"
		nonce_name = gf_gut_lifecycle_smoke.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT
		path_name = gf_gut_lifecycle_smoke.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT
		base_environment = {
			"PATH": "frozen-lifecycle-path",
			canonical_name: "canonical-stale",
			mixed_name: "mixed-stale",
			nonce_name: "canonical-stale-nonce",
			"gF_gUt_ShArD_oBsErVaTiOn_NoNcE": "mixed-stale-nonce",
			path_name: "canonical-stale-path",
			"gF_gUt_ShArD_oBsErVaTiOn_PaTh": "mixed-stale-path",
		}
		base_snapshot = dict(base_environment)
		real_remover = gf_executable_resolution.remove_owned_environment_value

		def remove_as_windows(
			environment: dict[str, str],
			name: str,
			*,
			platform_name: str | None = None,
		) -> None:
			real_remover(environment, name, platform_name="nt")

		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_gut_lifecycle_smoke,
			"LOG_ROOT",
			Path(temporary_directory),
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"remove_owned_environment_value",
			side_effect=remove_as_windows,
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"resolve_godot_executable",
			return_value="fixture-godot",
		) as resolve_godot, mock.patch.object(
			gf_gut_lifecycle_smoke,
			"run_supervised_process",
			side_effect=start_error,
		) as supervisor:
			result = gf_gut_lifecycle_smoke.run_scenario(
				"fixture-godot",
				gf_gut_lifecycle_smoke.SCENARIOS[0],
				base_environment=base_environment,
			)

		self.assertFalse(result.ok)
		resolver_environment = resolve_godot.call_args.kwargs["environment"]
		self.assertIs(
			resolver_environment,
			supervisor.call_args.kwargs["environment"],
		)
		for scrubbed_name in (canonical_name, nonce_name, path_name):
			self.assertFalse(any(
				name.casefold() == scrubbed_name.casefold()
				for name in resolver_environment
			))
		self.assertEqual(base_environment, base_snapshot)

	def test_structured_start_diagnostics_ignore_hostile_string(self) -> None:
		class HostileMissing(FileNotFoundError):
			def __str__(self) -> str:
				raise SystemExit("fixture hostile start-error text")

		original = HostileMissing("fixture missing Godot")
		start_error = gf_maintenance.gf_process_supervisor.SupervisedProcessStartError(
			original
		)
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_gut_lifecycle_smoke,
			"LOG_ROOT",
			Path(temporary_directory),
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"resolve_godot_executable",
			return_value="fixture-godot",
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"run_supervised_process",
			side_effect=start_error,
		):
			result = gf_gut_lifecycle_smoke.run_scenario(
				"fixture-godot",
				gf_gut_lifecycle_smoke.SCENARIOS[0],
				base_environment={"PATH": "frozen-lifecycle-path"},
			)
		self.assertFalse(result.ok)
		self.assertIn("detail unavailable", result.issues[0])

	def test_unclassified_supervisor_failure_escapes_with_boundary_debt(self) -> None:
		original = RuntimeError("fixture supervisor failure")
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_gut_lifecycle_smoke,
			"LOG_ROOT",
			Path(temporary_directory),
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"resolve_godot_executable",
			return_value="fixture-godot",
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"run_supervised_process",
			side_effect=original,
		):
			with self.assertRaises(
				gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError
			) as raised:
				gf_gut_lifecycle_smoke.run_scenario(
					"fixture-godot",
					gf_gut_lifecycle_smoke.SCENARIOS[0],
					base_environment={"PATH": "frozen-lifecycle-path"},
				)
		self.assertIs(raised.exception.__cause__, original)

	def test_returned_unproved_scenario_boundary_is_rejected(self) -> None:
		unproved = gf_maintenance.gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=123,
			process_boundary_quiescent=False,
		)
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_gut_lifecycle_smoke,
			"LOG_ROOT",
			Path(temporary_directory),
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"resolve_godot_executable",
			return_value="fixture-godot",
		), mock.patch.object(
			gf_gut_lifecycle_smoke,
			"run_supervised_process",
			return_value=unproved,
		):
			with self.assertRaises(
				gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError
			):
				gf_gut_lifecycle_smoke.run_scenario(
					"fixture-godot",
					gf_gut_lifecycle_smoke.SCENARIOS[0],
					base_environment={"PATH": "frozen-lifecycle-path"},
				)


class ProjectLayoutProfileTests(unittest.TestCase):
	"""Transport regressions; profile semantics live in native GUT fixtures."""

	def test_snapshot_replay_binds_its_read_only_root_to_the_native_transport(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory).resolve()
			(root / "input.json").write_text("{}", encoding="utf-8")
			with mock.patch.object(gf_maintenance, "run_project_layout_native", return_value=self._report()) as runner:
				result = gf_maintenance.project_profile_boundary(root=root, snapshot_path="input.json")
			self.assertTrue(result["ok"])
			self.assertEqual(runner.call_args.args, ({"schema_version": 1, "operation": "analyze_snapshot", "snapshot_text": "{}"},))
			self.assertEqual(runner.call_args.kwargs["protected_root"], root)

	def test_quiet_native_interruption_cleans_fixture_and_keeps_logs_out_of_read_only_target(self) -> None:
		import gf_project_layout_native as native
		with tempfile.TemporaryDirectory() as directory:
			parent = Path(directory).resolve()
			trusted = parent / "trusted"
			trusted.mkdir()
			owned = parent / "owned"
			cleanup_errors: list[str] = []
			mark_target_quiet = mock.Mock()
			primary = KeyboardInterrupt("native engine interrupted")

			def temporary_directory(state):
				return gf_maintenance.managed_owned_directory(
					owned, cleanup_errors=cleanup_errors, cleanup_permitted=lambda: state["permitted"],
				)

			def interrupt(command, **kwargs):
				log = Path(command[command.index("--log-file") + 1])
				self.assertEqual(log.parent, owned / "logs")
				self.assertNotIn(gf_godot_process.LOG_SESSION_ENV, kwargs["environment"])
				kwargs["on_quiet_failure"]()
				raise primary

			with mock.patch.object(native, "_stage_trusted_source"), \
				mock.patch.object(native, "resolve_godot_executable", return_value="trusted-godot"), \
				mock.patch.object(native, "run_supervised_process_bytes", side_effect=interrupt), \
				self.assertRaises(KeyboardInterrupt) as raised:
				native.run_native_analysis({}, trusted_root=trusted, protected_root=trusted,
					environment={gf_godot_process.LOG_SESSION_ENV: "b" * 32},
					temporary_directory=temporary_directory, private_environment=lambda project, user, env: dict(env),
					on_quiet_failure=mark_target_quiet)

			self.assertIs(raised.exception, primary)
			mark_target_quiet.assert_called_once()
			self.assertFalse(owned.exists())
			self.assertFalse((trusted / "ai_analysis").exists())
			self.assertEqual(cleanup_errors, [])

	def test_failed_capture_keeps_the_report_and_cleans_a_quiet_acceptance_target(self) -> None:
		import gf_project_layout_native as native
		for quiet in (True, False):
			with self.subTest(quiet=quiet), tempfile.TemporaryDirectory() as directory:
				owned = Path(directory) / "owned"

				def temporary_directory(*, cleanup_errors, cleanup_permitted, **_options):
					return gf_maintenance.managed_owned_directory(
						owned, cleanup_errors=cleanup_errors, cleanup_permitted=cleanup_permitted,
					)

				with mock.patch.object(gf_maintenance, "managed_validation_directory", temporary_directory), \
					mock.patch.object(gf_maintenance, "PROJECT_PROFILE_ACCEPTANCE_GENERATED_FILES", 2), \
					mock.patch.object(gf_maintenance, "run_project_layout_native", side_effect=native.NativeExecutionError(
						"project_layout.native_unavailable", process_boundary_quiet=quiet,
					)) as executor:
					result = gf_maintenance.project_profile_native_acceptance()

				executor.assert_called_once()
				self.assertFalse(result["ok"])
				self.assertFalse(result["snapshot_verified"])
				self.assertEqual(result["analysis"]["issues"][0]["kind"], "project_layout.native_unavailable")
				self.assertEqual(owned.exists(), not quiet)
				self.assertEqual(bool(result["cleanup_errors"]), not quiet)

	def test_late_native_result_still_cleans_a_quiet_engine_fixture(self) -> None:
		import gf_project_layout_native as native
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory).resolve()
			owned = root / "owned"
			cleanup_errors: list[str] = []

			def temporary_directory(state: dict[str, bool]):
				return gf_maintenance.managed_owned_directory(
					owned, cleanup_errors=cleanup_errors, cleanup_permitted=lambda: state["permitted"],
				)

			with mock.patch.object(native, "RUN_TIMEOUT_SECONDS", 0.0), \
				mock.patch.object(native, "_stage_trusted_source"), \
				mock.patch.object(native, "resolve_godot_executable", return_value="trusted-godot"), \
				mock.patch.object(native, "run_supervised_process_bytes", return_value=(
					gf_process_supervisor.SupervisedBinaryProcessResult(0, b"", b"", False, 0.01, 123, cleanup_complete=True)
				)), self.assertRaises(native.NativeExecutionError) as raised:
				native.run_native_analysis({}, trusted_root=root, environment={},
					temporary_directory=temporary_directory,
					private_environment=lambda project, user, env: {})

			self.assertIsInstance(raised.exception.__cause__, TimeoutError)
			self.assertTrue(raised.exception.process_boundary_quiet)
			self.assertFalse(owned.exists())
			self.assertEqual(cleanup_errors, [])

	def _analyze(self, root: Path, executor: object, **options: object) -> dict:
		return gf_project_layout_profile.project_profile_boundary(
			root=root, native_executor=executor, **options,
		)

	def _report(self, issues: list | None = None, complete: bool = True) -> dict:
		return {"evaluation_complete": complete, "evaluation_status": "complete" if complete else "rejected",
			"issues": issues or [], "file_count": 7, "graph": {"scope": {"kind": "declared"}}}

	def test_no_profile_does_not_launch_an_engine(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			executor = mock.Mock()
			result = self._analyze(Path(directory), executor)
			self.assertTrue(result["ok"])
			self.assertFalse(result["profile_found"])
			executor.assert_not_called()

	def test_static_artifacts_bind_the_native_compiler_to_contract_bytes_without_docs(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			base = root / "addons/gf/tools/project_layout"
			contract = "{}\n"
			compiler = 'const _CANONICAL_CONTRACT_SHA256: String = "' + hashlib.sha256(contract.encode()).hexdigest() + '"\n'
			for path, content in (
				(base / "gf_project_layout_session.gd", "extends RefCounted\n"),
				(base / "gf_project_layout_profile_compiler.gd", compiler),
				(base / "cli/gf_project_layout_cli.gd", "extends SceneTree\n"),
				(base / "contracts/project_profile_v2.contract.json", contract),
			):
				path.parent.mkdir(parents=True, exist_ok=True)
				path.write_text(content, encoding="utf-8", newline="\n")
			result = gf_project_layout_profile.project_profile_artifacts(root=root)
			self.assertTrue(result["ok"], result["issues"])
			(base / "contracts/project_profile_v2.contract.json").write_text("[]\n", encoding="utf-8")
			result = gf_project_layout_profile.project_profile_artifacts(root=root)
			self.assertFalse(result["ok"])
			self.assertEqual(result["issues"][0]["kind"], "project_layout.contract_artifact_stale")

			(base / "contracts/project_profile_v2.contract.json").write_text(contract, encoding="utf-8", newline="\n")
			cli = base / "cli/gf_project_layout_cli.gd"
			cli.unlink()
			result = gf_project_layout_profile.project_profile_artifacts(root=root)
			self.assertFalse(result["ok"])
			self.assertEqual(result["issues"][0]["path"], cli.relative_to(root).as_posix())

	def test_transports_raw_text_without_a_second_profile_interpreter(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			text = '{"schema_version":2,"id":"a","id":"b"}'
			(root / "gf_project_profile.json").write_text(text, encoding="utf-8")
			executor = mock.Mock(return_value=self._report(complete=False))
			result = self._analyze(root, executor)
			request = executor.call_args.args[0]
			self.assertEqual(request["profile_text"], text)
			self.assertEqual(request["options"], {"source_root": root.as_posix()})
			self.assertFalse(result["ok"])
			self.assertEqual(result["coverage"], {"kind": "declared"})

	def test_transports_subdirectory_scope_without_overriding_native_capture_root(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			text = '{"schema_version":2,"id":"scoped","zones":[],"rules":[],"capture_scope":{"schema_version":1,"root_path":"res://game","required_roots":["src"],"excluded_roots":[{"path":"evidence","kind":"generated_evidence"}]}}'
			profile = root / "gf_project_profile.json"
			profile.write_text(text, encoding="utf-8")
			report = self._report()
			scope = {"source_root": root.as_posix(), "root_path": (root / "game").as_posix(),
				"profile_source_path": profile.as_posix(), "policy_digest": "native-owned"}
			report["graph"]["scope"] = scope
			executor = mock.Mock(return_value=report)
			result = self._analyze(root, executor)
			self.assertTrue(result["ok"])
			self.assertEqual(executor.call_args.args[0], {"schema_version": 1, "operation": "analyze",
				"profile_text": text, "profile_source_path": profile.as_posix(),
				"options": {"source_root": root.as_posix()}})
			self.assertEqual(result["coverage"], scope)

	def test_profile_byte_limit_precedes_native_dispatch(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			(root / "gf_project_profile.json").write_bytes(b"x" * (gf_project_layout_profile.PROJECT_PROFILE_MAX_BYTES + 1))
			executor = mock.Mock()
			self.assertFalse(self._analyze(root, executor)["ok"])
			executor.assert_not_called()

	def test_invalid_utf8_precedes_native_dispatch(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			(root / "gf_project_profile.json").write_bytes(b"\xff")
			executor = mock.Mock()
			self.assertFalse(self._analyze(root, executor)["ok"])
			executor.assert_not_called()

	def test_explicit_missing_profile_fails_closed(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			executor = mock.Mock()
			result = self._analyze(Path(directory), executor, profile_path="missing.json")
			self.assertFalse(result["ok"])
			executor.assert_not_called()

	def test_explicit_profile_cannot_escape_source_root(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			executor = mock.Mock()
			result = self._analyze(Path(directory), executor, profile_path="../outside.json")
			self.assertFalse(result["ok"])
			self.assertEqual(result["issues"][0]["kind"], "project_layout.profile_outside_source_root")
			executor.assert_not_called()

	def test_warning_policy_only_changes_maintenance_exit_policy(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			(root / "gf_project_profile.json").write_text("{}", encoding="utf-8")
			executor = mock.Mock(return_value=self._report([{"kind": "fixture", "severity": "warning"}]))
			self.assertTrue(self._analyze(root, executor)["ok"])
			self.assertFalse(self._analyze(root, executor, fail_on_warnings=True)["ok"])

	def test_unexpected_and_control_flow_exceptions_are_not_hidden(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			(root / "gf_project_profile.json").write_text("{}", encoding="utf-8")
			for error in (TypeError("bug"), KeyboardInterrupt()):
				with self.subTest(error=type(error).__name__), self.assertRaises(type(error)):
					self._analyze(root, mock.Mock(side_effect=error))

	def test_removed_legacy_modes_are_not_product_flags(self) -> None:
		self.assertNotIn("--profile-mode", inspect.getsource(gf_maintenance))
		for symbol in ("compile_project_profile_v1", "audit_project_profile_data", "PROFILE_MODES"):
			self.assertFalse(hasattr(gf_project_layout_profile, symbol))

	def test_transport_response_has_a_closed_finite_shape(self) -> None:
		import gf_project_layout_native as native
		valid = {"schema_version": 1, "kind": "project_layout_cli_result", "analysis": self._report()}
		self.assertEqual(native._decode_response(json.dumps(valid).encode())["analysis"], self._report())
		for payload in (b'{"schema_version":1,"schema_version":1}',
			b'{"schema_version":true,"kind":"project_layout_cli_result","analysis":{}}',
			b'{"number":1e309}', b'{"number":NaN}', b'\xff', b'[]'):
			with self.subTest(payload=payload), self.assertRaises((ValueError, OSError)):
				native._decode_response(payload)

	def test_trusted_capture_excludes_generated_python_bytecode(self) -> None:
		import gf_project_layout_native as native
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			source = root / "addons/gf"
			(source / "__pycache__").mkdir(parents=True)
			(source / "probe.gd").write_text("extends RefCounted\n", encoding="utf-8")
			(source / "__pycache__/probe.cpython.pyc").write_bytes(b"cache")
			(source / "probe.pyo").write_bytes(b"cache")
			self.assertEqual(native._source_paths(root, time.perf_counter() + 10), ["addons/gf/probe.gd"])

	def test_trusted_capture_prunes_cache_descendants_before_enumeration(self) -> None:
		import gf_project_layout_native as native
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			source = root / "addons/gf"
			cache = source / "__pycache__"
			(cache / "nested").mkdir(parents=True)
			(cache / "nested/probe.pyc").write_bytes(b"cache")
			(source / "probe.gd").write_text("extends RefCounted\n", encoding="utf-8")
			real_scandir = os.scandir

			def inspect_directory(path):
				self.assertNotIn("__pycache__", Path(path).parts)
				return real_scandir(path)

			with mock.patch.object(native.os, "scandir", side_effect=inspect_directory):
				self.assertEqual(native._source_paths(root, time.perf_counter() + 10), ["addons/gf/probe.gd"])

	def test_trusted_capture_charges_skipped_entries_against_work_limit(self) -> None:
		import gf_project_layout_native as native
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			source = root / "addons/gf"
			source.mkdir(parents=True)
			for index in range(3):
				(source / f"cache-{index}.pyc").write_bytes(b"cache")
			with mock.patch.object(native, "SOURCE_MAX_FILES", 1):
				with self.assertRaisesRegex(OSError, "project_layout.source_capture_limit"):
					native._source_paths(root, time.perf_counter() + 10)

	def test_trusted_capture_expired_deadline_precedes_enumeration(self) -> None:
		import gf_project_layout_native as native
		with mock.patch.object(native.os, "scandir") as scandir:
			with self.assertRaisesRegex(OSError, "project_layout.source_capture_deadline"):
				native._source_paths(Path.cwd(), time.perf_counter() - 1)
			scandir.assert_not_called()

	def test_native_import_and_analysis_share_one_quiet_deadline(self) -> None:
		import gf_project_layout_native as native
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			trusted = root / "trusted"
			(trusted / "addons/gf").mkdir(parents=True)
			(trusted / "addons/gf/probe.gd").write_text("extends RefCounted\n", encoding="utf-8")
			owned = root / "owned"
			owned.mkdir()
			result = gf_process_supervisor.SupervisedBinaryProcessResult(
				0, b"", b"", False, 0.01, 123, cleanup_complete=True,
			)
			commands = []
			deadlines = []

			def execute(command: list, **options: object) -> object:
				commands.append(command)
				deadlines.append(options["deadline"])
				self.assertEqual(options["environment"], {"PATH": "private"})
				if len(commands) == 2:
					(owned / "p/report.json").write_text(json.dumps({"schema_version": 1,
						"kind": "project_layout_cli_result", "analysis": self._report()}), encoding="utf-8")
				return result

			with mock.patch.object(native, "resolve_godot_executable", return_value="trusted-godot"), \
				mock.patch.object(native, "run_supervised_process_bytes", side_effect=execute), \
				mock.patch.object(native, "require_supervised_binary_quiet_boundary", return_value=result) as quiet:
				report = native.run_native_analysis({}, trusted_root=trusted,
					environment={"PATH": "frozen"},
					temporary_directory=lambda state: contextlib.nullcontext(owned),
					private_environment=lambda project, user, env: {"PATH": "private"})
			self.assertTrue(report["evaluation_complete"])
			self.assertEqual(deadlines[0], deadlines[1])
			self.assertEqual(quiet.call_count, 2)
			for command in commands:
				self.assertEqual(command[command.index("--path") + 1], str(owned / "p"))
			self.assertFalse((owned / "p/project.godot").read_text().find("autoload") >= 0)

	def test_native_truncated_output_is_not_accepted(self) -> None:
		import gf_project_layout_native as native
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory)
			(root / "addons/gf").mkdir(parents=True)
			owned = root / "owned"
			owned.mkdir()
			result = gf_process_supervisor.SupervisedBinaryProcessResult(
				0, b"", b"", False, 0.01, 123, stdout_truncated=True, cleanup_complete=True)
			with mock.patch.object(native, "resolve_godot_executable", return_value="trusted-godot"), \
				mock.patch.object(native, "run_supervised_process_bytes", return_value=result), \
				self.assertRaises(native.NativeExecutionError) as raised:
				native.run_native_analysis({}, trusted_root=root, environment={},
					temporary_directory=lambda state: contextlib.nullcontext(owned),
					private_environment=lambda project, user, env: {})
			self.assertTrue(raised.exception.process_boundary_quiet)
			self.assertEqual(raised.exception.reason, "project_layout.native_execution_failed")

	def test_native_start_failure_preserves_only_typed_quiet_cleanup_evidence(self) -> None:
		import gf_project_layout_native as native
		import shutil
		quiet_start = gf_process_supervisor.SupervisedProcessStartError(FileNotFoundError("missing engine"))
		generic = OSError("no positive child-boundary evidence")
		generic.process_boundary_quiescent = True
		cleanup_error = gf_process_supervisor.SupervisedProcessCleanupError("child boundary unknown", pid=123)
		chained_start = gf_process_supervisor.SupervisedProcessStartError(FileNotFoundError("missing engine"))
		chained_start.__cause__ = cleanup_error
		unproven_start = gf_process_supervisor.SupervisedProcessStartError(FileNotFoundError("missing engine"))
		unproven_start.process_boundary_quiescent = False
		for failure, expected_quiet in ((quiet_start, True), (generic, False), (cleanup_error, False), (chained_start, False), (unproven_start, False)):
			for failed_stage in (0, 1):
				with self.subTest(failure=type(failure).__name__, stage=failed_stage, quiet=expected_quiet), tempfile.TemporaryDirectory() as directory:
					root = Path(directory)
					(root / "addons/gf").mkdir(parents=True)
					owned = root / "owned"
					owned.mkdir()
					cleanup_admissions: list[bool] = []
					calls: list[list[str]] = []

					@contextlib.contextmanager
					def temporary_directory(state: dict[str, bool]):
						try:
							yield owned
						finally:
							cleanup_admissions.append(state["permitted"])
							if state["permitted"]:
								shutil.rmtree(owned)

					def execute(command: list[str], **_options: object) -> object:
						stage = len(calls)
						calls.append(command)
						if stage == failed_stage:
							raise failure
						return gf_process_supervisor.SupervisedBinaryProcessResult(
							0, b"", b"", False, 0.01, 123, cleanup_complete=True)

					with mock.patch.object(native, "resolve_godot_executable", return_value="trusted-godot"), \
						mock.patch.object(native, "run_supervised_process_bytes", side_effect=execute), \
						self.assertRaises(native.NativeExecutionError) as raised:
						native.run_native_analysis({}, trusted_root=root, environment={},
							temporary_directory=temporary_directory,
							private_environment=lambda project, user, env: {})
					self.assertEqual(raised.exception.reason, "project_layout.native_unavailable")
					self.assertEqual(raised.exception.process_boundary_quiet, expected_quiet)
					self.assertIs(raised.exception.__cause__, failure)
					self.assertEqual(cleanup_admissions, [expected_quiet])
					self.assertEqual(owned.exists(), not expected_quiet)
					self.assertEqual(len(calls), failed_stage + 1)

	def test_real_binary_start_failure_releases_the_owned_native_fixture(self) -> None:
		import gf_project_layout_native as native
		for failure_kind, expected_error in (("missing", FileNotFoundError), ("denied", PermissionError)):
			with self.subTest(failure=failure_kind), tempfile.TemporaryDirectory() as directory:
				root = Path(directory).resolve(strict=True)
				trusted = root / "trusted"
				(trusted / "addons/gf").mkdir(parents=True)
				(trusted / "addons/gf/probe.gd").write_text("extends RefCounted\n", encoding="utf-8")
				engine = root / f"{failure_kind}-godot.exe"
				if failure_kind == "denied":
					engine.mkdir()
				cleanup_errors: list[str] = []
				observations: list[tuple[Path, bool, bool, bool]] = []

				@contextlib.contextmanager
				def owned_directory(state: dict[str, bool]):
					with gf_maintenance.managed_validation_directory(
						prefix="gfl-start-", cleanup_errors=cleanup_errors,
						windows_max_characters=40,
						cleanup_permitted=lambda: state["permitted"],
					) as owned:
						try:
							yield owned
						finally:
							observations.append((owned, state["permitted"],
								(owned / "p/project.godot").is_file(), (owned / "p/request.json").is_file()))

				# 可执行文件在构建私有环境时即被解析，因此须替换两个选择入口。二进制所有权、输入采集、
				# 隔离工程和清理仍走真实实现。
				with mock.patch.object(native, "resolve_godot_executable", return_value=str(engine)), \
					mock.patch.object(gf_maintenance, "resolve_godot_executable", return_value=str(engine)), \
					self.assertRaises(native.NativeExecutionError) as raised:
					native.run_native_analysis({}, trusted_root=trusted,
						environment=gf_maintenance.capture_maintenance_process_environment(),
						temporary_directory=owned_directory,
						private_environment=lambda project, user, environment:
							gf_maintenance.parallel_shard_environment(
								project, user, base_environment=environment)[0])
				self.assertEqual(raised.exception.reason, "project_layout.native_unavailable")
				self.assertIs(raised.exception.process_boundary_quiet, True)
				start_error = raised.exception.__cause__
				self.assertIsInstance(start_error, gf_process_supervisor.SupervisedProcessStartError)
				self.assertIsInstance(start_error.original_error, expected_error)
				self.assertIs(start_error.__cause__, start_error.original_error)
				self.assertIs(start_error.process_boundary_quiescent, True)
				self.assertIs(start_error.started, False)
				self.assertEqual(start_error.pid, 0)
				self.assertFalse(gf_process_supervisor.exception_has_cleanup_debt(start_error))
				self.assertEqual(len(observations), 1)
				owned, cleanup_permitted, project_staged, request_staged = observations[0]
				self.assertIs(cleanup_permitted, True)
				self.assertTrue(project_staged and request_staged)
				self.assertFalse(owned.exists())
				self.assertEqual(cleanup_errors, [])

	def test_native_engine_diagnostics_reject_an_otherwise_valid_report(self) -> None:
		import gf_project_layout_native as native
		for diagnostic in (b"ERROR: native capture failed", b"WARNING: native capture incomplete"):
			for failed_stage in (0, 1):
				with self.subTest(diagnostic=diagnostic, stage=failed_stage), tempfile.TemporaryDirectory() as directory:
					root = Path(directory)
					(root / "addons/gf").mkdir(parents=True)
					owned = root / "owned"
					owned.mkdir()
					calls: list[list[str]] = []

					def execute(command: list[str], **_options: object) -> object:
						stage = len(calls)
						calls.append(command)
						if stage == 1:
							(owned / "p/report.json").write_text(json.dumps({"schema_version": 1,
								"kind": "project_layout_cli_result", "analysis": self._report()}), encoding="utf-8")
						return gf_process_supervisor.SupervisedBinaryProcessResult(
							0, b"", diagnostic if stage == failed_stage else b"", False,
							0.01, 123, cleanup_complete=True)

					with mock.patch.object(native, "resolve_godot_executable", return_value="trusted-godot"), \
						mock.patch.object(native, "run_supervised_process_bytes", side_effect=execute), \
						self.assertRaises(native.NativeExecutionError) as raised:
						native.run_native_analysis({}, trusted_root=root, environment={},
							temporary_directory=lambda state: contextlib.nullcontext(owned),
							private_environment=lambda project, user, env: {})
					self.assertEqual(raised.exception.reason, "project_layout.native_execution_failed")
					self.assertTrue(raised.exception.process_boundary_quiet)
					self.assertEqual(len(calls), failed_stage + 1)
					if failed_stage == 1:
						self.assertTrue((owned / "p/report.json").is_file())


class ProcessSupervisorPosixWatchdogTests(unittest.TestCase):
	class _SyntheticControl(BaseException):
		pass

	class _PipeHelper:
		def __init__(self) -> None:
			control_read_fd, control_write_fd = os.pipe()
			status_read_fd, status_write_fd = os.pipe()
			self.control_reader = os.fdopen(control_read_fd, "rb", buffering=0)
			self.stdin = os.fdopen(control_write_fd, "wb", buffering=0)
			self.stdout = os.fdopen(status_read_fd, "rb", buffering=0)
			self.status_writer = os.fdopen(status_write_fd, "wb", buffering=0)
			self.pid = 7319
			self.returncode: int | None = None
			self._pidfd_closed = False

		def poll(self) -> int | None:
			return self.returncode

		def close_pidfd(self) -> None:
			self._pidfd_closed = True

		def pidfd_closed(self) -> bool:
			return self._pidfd_closed

		def close_fixture(self) -> None:
			for stream in (
				self.control_reader,
				self.stdin,
				self.stdout,
				self.status_writer,
			):
				with contextlib.suppress(BaseException):
					stream.close()

	def _new_transport(
		self,
	) -> tuple[
		gf_process_supervisor._PosixWatchdogTransport,
		ProcessSupervisorPosixWatchdogTests._PipeHelper,
	]:
		helper = self._PipeHelper()
		transport = gf_process_supervisor._PosixWatchdogTransport(
			helper,  # type: ignore[arg-type]
			nonce="a" * 64,
			deadline=time.perf_counter() + 5.0,
			deadline_ns=time.monotonic_ns() + 5_000_000_000,
		)
		return transport, helper

	def test_status_eof_fails_fast_and_revokes_control_authority(self) -> None:
		transport, helper = self._new_transport()
		try:
			helper.status_writer.close()
			with self.assertRaises(
				gf_process_supervisor._PosixWatchdogProtocolError
			):
				transport.poll()
			self.assertTrue(helper.stdin.closed)
			status = transport.cleanup_status()
			self.assertFalse(status.cleanup_complete)
			self.assertEqual(status.error_type, "_PosixWatchdogProtocolError")
		finally:
			helper.close_fixture()

	def test_status_rejects_trailing_bytes_after_authenticated_quiet(self) -> None:
		transport, helper = self._new_transport()
		quiet = {
			"version": gf_process_supervisor.POSIX_WATCHDOG_PROTOCOL_VERSION,
			"nonce": "a" * 64,
			"type": "QUIET",
			"helper_pid": helper.pid,
			"server_pid": 0,
			"process_group_id": 0,
			"return_code": 0,
			"trigger": "startup_error",
			"ready": False,
			"child_created": False,
			"tree_empty": True,
			"direct_reaped": False,
			"cancelled": False,
			"error_type": "RuntimeError",
		}
		try:
			helper.status_writer.write(
				json.dumps(quiet, separators=(",", ":")).encode("ascii")
				+ b"\ntrailing"
			)
			helper.status_writer.flush()
			with self.assertRaises(
				gf_process_supervisor._PosixWatchdogProtocolError
			):
				transport.poll()
			self.assertTrue(helper.stdin.closed)
			self.assertFalse(transport.cleanup_status().cleanup_complete)
		finally:
			helper.close_fixture()

	def test_spawn_launch_rethrows_first_control_after_second_worker_starts(self) -> None:
		operation = gf_process_supervisor._PosixWatchdogSpawnOperation(
			deadline=time.perf_counter() + 5.0,
			deadline_ns=time.monotonic_ns() + 5_000_000_000,
			nonce="b" * 64,
		)
		control = self._SyntheticControl("first worker start interrupted")
		starts = 0

		class FixtureThread:
			def __init__(self, *, target: object, name: str, daemon: bool) -> None:
				_ = (target, name, daemon)

			def start(self) -> None:
				nonlocal starts
				starts += 1
				if starts == 1:
					raise control

		with mock.patch.object(
			gf_process_supervisor.threading,
			"Thread",
			FixtureThread,
		):
			with self.assertRaises(self._SyntheticControl) as raised:
				operation.launch()

		self.assertIs(raised.exception, control)
		self.assertEqual(starts, 2)

	def test_spawn_claim_lock_timeout_publishes_abandon_decision_without_blocking(
		self,
	) -> None:
		operation = gf_process_supervisor._PosixWatchdogSpawnOperation(
			deadline=time.perf_counter() + 5.0,
			deadline_ns=time.monotonic_ns() + 5_000_000_000,
			nonce="f" * 64,
		)
		operation._ready.set()
		operation._state_lock.acquire()
		try:
			deadline = time.perf_counter() + 0.05
			started = time.perf_counter()
			handoff = operation.claim_before_deadline(deadline)
			elapsed = time.perf_counter() - started
		finally:
			operation._state_lock.release()

		self.assertIsNone(handoff)
		self.assertTrue(operation._decision.is_set())
		self.assertLess(elapsed, 0.2)

	def test_ack_keeps_publication_control_over_later_ordinary_error(self) -> None:
		operation = gf_process_supervisor._PosixWatchdogSpawnOperation(
			deadline=time.perf_counter() + 5.0,
			deadline_ns=time.monotonic_ns() + 5_000_000_000,
			nonce="c" * 64,
		)
		transport = object()
		operation._transport = transport  # type: ignore[assignment]
		handoff = gf_process_supervisor._PosixWatchdogSpawnHandoff(transport)  # type: ignore[arg-type]
		slot = gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
		lease = _fixture_process_lease_facade()
		control = self._SyntheticControl("publication committed interruption")

		def checkpoint(name: str) -> None:
			if name == "process_lease_publication_committed":
				raise control
			if name == "process_lease_claim_ack_committed":
				raise RuntimeError("later ordinary acknowledgement failure")

		with mock.patch.object(
			gf_process_supervisor,
			"_process_supervision_checkpoint",
			side_effect=checkpoint,
		):
			with self.assertRaises(self._SyntheticControl) as raised:
				operation.acknowledge_claim(
					handoff,
					lease=lease,
					publication_slot=slot,
					deadline=time.perf_counter() + 5.0,
				)

		self.assertIs(raised.exception, control)
		self.assertTrue(operation.claim_acknowledged())
		self.assertIs(slot.get(), lease)

	def test_deferred_close_control_error_waits_for_quiet_then_rethrows(self) -> None:
		control = self._SyntheticControl("control close interrupted")
		wait_called = False
		quiet_status = gf_process_supervisor.SupervisedBinaryCleanupStatus(
			complete=True,
			cleanup_complete=True,
			owner_closed=True,
			process_tree_empty=True,
			pid=7319,
		)

		class FixtureTransport:
			def close_control(self) -> None:
				raise control

			def wait_quiet_and_reaped(self, _deadline: float | None) -> bool:
				nonlocal wait_called
				wait_called = True
				return True

			def cleanup_status(self) -> gf_process_supervisor.SupervisedBinaryCleanupStatus:
				return quiet_status

		operation = gf_process_supervisor._PosixWatchdogDeferredCleanupOperation(
			FixtureTransport()  # type: ignore[arg-type]
		)
		with self.assertRaises(self._SyntheticControl) as raised:
			operation.wait(1.0)

		self.assertIs(raised.exception, control)
		self.assertTrue(wait_called)

	def test_cached_quiet_never_publishes_redundant_cancel_at_reap_edge(self) -> None:
		deadline = time.perf_counter() + 5.0
		quiet_status = gf_process_supervisor.SupervisedBinaryCleanupStatus(
			complete=True,
			cleanup_complete=True,
			owner_closed=True,
			process_tree_empty=True,
			pid=7319,
		)

		class FixtureTransport:
			server_pid = 7319

			def __init__(self) -> None:
				self.wait_calls = 0
				self.cancel_calls = 0

			def quiet_payload(self) -> dict[str, object]:
				return {
					"return_code": 7,
					"trigger": "early_exit",
					"cancelled": False,
				}

			def wait_quiet_and_reaped(self, _deadline: float) -> bool:
				self.wait_calls += 1
				# 模拟截止时刻的竞争，等待返回旧状态，紧接着的快照却已经看到清理完成。
				return False

			def request_cancel(self, *, deadline: float) -> None:
				_ = deadline
				self.cancel_calls += 1
				raise AssertionError("cached QUIET must suppress redundant CANCEL")

			def close_control(self) -> None:
				return

			def cleanup_status(
				self,
			) -> gf_process_supervisor.SupervisedBinaryCleanupStatus:
				return quiet_status

		transport = FixtureTransport()
		lease = gf_process_supervisor._PosixWatchdogProcessLease(
			transport,  # type: ignore[arg-type]
			command=(sys.executable, "-c", "pass"),
			cwd=ROOT,
			started_at=time.perf_counter(),
			deadline=deadline,
		)

		result = lease.cancel_and_close(deadline=deadline)

		self.assertEqual(transport.wait_calls, 1)
		self.assertEqual(transport.cancel_calls, 0)
		self.assertEqual(result.return_code, 7)
		self.assertFalse(result.cancelled)
		self.assertTrue(result.process_boundary_quiescent)

	def test_partial_transport_cleanup_retries_all_resources_and_prefers_control(self) -> None:
		control = self._SyntheticControl("first raw control close interrupted")

		class RecoveringStream:
			def __init__(self, first_error: BaseException | None = None) -> None:
				self.closed = False
				self.first_error = first_error

			def close(self) -> None:
				if self.first_error is not None:
					error = self.first_error
					self.first_error = None
					raise error
				self.closed = True

		class RecoveringHelper:
			def __init__(self) -> None:
				self.stdin = RecoveringStream(control)
				self.stdout = RecoveringStream()
				self.pid = 7319
				self._pidfd_closed = False

			def poll(self) -> int | None:
				return 0 if self.stdin.closed else None

			def close_pidfd(self) -> None:
				self._pidfd_closed = True

			def pidfd_closed(self) -> bool:
				return self._pidfd_closed

		helper = RecoveringHelper()
		operation = gf_process_supervisor._PosixWatchdogSpawnOperation(
			deadline=time.perf_counter() + 5.0,
			deadline_ns=time.monotonic_ns() + 5_000_000_000,
			nonce="d" * 64,
		)
		status, preferred_error, _preferred_traceback = (
			operation._cleanup_failed_helper_construction(
				helper,  # type: ignore[arg-type]
				None,
				RuntimeError("ordinary transport construction failure"),
			)
		)

		self.assertTrue(status.cleanup_complete)
		self.assertTrue(helper.stdin.closed)
		self.assertTrue(helper.stdout.closed)
		self.assertTrue(helper.pidfd_closed())
		self.assertIs(preferred_error, control)

	def test_abandoned_transport_retries_finalize_and_retains_control(self) -> None:
		control = self._SyntheticControl("first finalize interrupted")
		quiet_status = gf_process_supervisor.SupervisedBinaryCleanupStatus(
			complete=True,
			cleanup_complete=True,
			owner_closed=True,
			process_tree_empty=True,
			pid=7319,
		)

		class FixtureTransport:
			def __init__(self) -> None:
				self._state_lock = threading.Lock()
				self._helper_return_code: int | None = 0
				self.finalize_calls = 0

			def request_cancel(self, *, deadline: float) -> None:
				_ = deadline

			def close_control(self) -> None:
				return

			def _pump_status_once(self, *, deadline: float, wait: bool) -> None:
				_ = (deadline, wait)

			def _try_reap_helper(self) -> None:
				return

			def finalize(self) -> bool:
				self.finalize_calls += 1
				if self.finalize_calls == 1:
					raise control
				return True

			def cleanup_status(self) -> gf_process_supervisor.SupervisedBinaryCleanupStatus:
				return quiet_status

		transport = FixtureTransport()
		operation = gf_process_supervisor._PosixWatchdogSpawnOperation(
			deadline=time.perf_counter() + 5.0,
			deadline_ns=time.monotonic_ns() + 5_000_000_000,
			nonce="e" * 64,
		)
		status, preferred_error, _preferred_traceback = (
			operation._finish_abandoned_transport(  # type: ignore[arg-type]
				transport
			)
		)

		self.assertTrue(status.cleanup_complete)
		self.assertEqual(transport.finalize_calls, 2)
		self.assertIs(preferred_error, control)


class MaintenanceTextCaptureTests(unittest.TestCase):
	def test_output_read_failure_cannot_publish_successful_capture(self) -> None:
		original_start = gf_process_supervisor.start_output_pump
		for selected_stream in ("stdout", "stderr"):
			class FailingPipe:
				def __init__(self, source: object) -> None:
					self.source = source
					self.read_count = 0

				def readline(self, *args: object) -> object:
					value = self.source.readline(*args)
					self.read_count += 1
					if self.read_count == 2:
						raise OSError("synthetic capture read failure")
					return value

				def close(self) -> None:
					self.source.close()

			def start(pipe: object, parts: list[str], callback: object, stream_name: str, *args: object, **kwargs: object) -> object:
				if stream_name == selected_stream:
					pipe = FailingPipe(pipe)
				return original_start(pipe, parts, callback, stream_name, *args, **kwargs)

			with self.subTest(stream=selected_stream), mock.patch.object(gf_process_supervisor, "start_output_pump", side_effect=start):
				result = gf_maintenance.run_command(
					"capture-read-failure", [sys.executable, "-c", f"import sys; sys.{selected_stream}.write('ready\\nlost tail\\n')"],
					10.0, environment=dict(os.environ),
				)
			self.assertNotEqual(result.exit_code, 0)
			self.assertIn("ready", getattr(result, selected_stream))
			self.assertTrue(any("capture failed" in note for note in result.notes), result.notes)

	def test_capped_streams_deliver_short_progress_lines_before_process_exit(self) -> None:
		cancel = threading.Event()
		chunks: list[str] = []
		def on_output(text: str) -> None:
			chunks.append(text)
			cancel.set()
		result = gf_process_supervisor.run_supervised_process(
			[sys.executable, "-u", "-c", "import time; print('ready', flush=True); time.sleep(30)"],
			cwd=ROOT, timeout_seconds=10.0, environment=dict(os.environ),
			max_stdout_characters=4096, max_stderr_characters=4096,
			stdout_callback=on_output, cancellation_event=cancel,
		)
		self.assertTrue(result.cancelled)
		self.assertFalse(result.timed_out)
		self.assertFalse(result.stdout_truncated)
		self.assertTrue(result.process_boundary_quiescent)
		self.assertEqual(chunks, ["ready\n"])

	def test_plain_checks_reject_output_over_budget_even_when_process_succeeds(self) -> None:
		for stream in ("stdout", "stderr"):
			for size in (64, 65):
				with self.subTest(stream=stream, size=size), mock.patch.object(
					gf_maintenance, "MAX_COMMAND_STREAM_CHARACTERS", 64, create=True,
				):
					result = gf_maintenance.run_command(
						"capture-fixture",
						[sys.executable, "-c", f"import sys; sys.{stream}.write('x' * {size})"],
						10.0,
						environment=dict(os.environ),
					)
				self.assertEqual(result.exit_code == 0, size == 64)
				self.assertLessEqual(len(getattr(result, stream)), 64)
				self.assertEqual(result.to_dict(max_output_chars=None)[f"{stream}_truncated"], size > 64)
				self.assertGreater(result.pid, 0)

	def test_parallel_checks_reject_capped_output_and_keep_quiet_boundary(self) -> None:
		parallel = gf_maintenance.gf_parallel_validation
		for stream in ("stdout", "stderr"):
			for size in (64, 65):
				with self.subTest(stream=stream, size=size), mock.patch.object(parallel, "MAX_SHARD_STREAM_CHARACTERS", 64):
					shard = parallel.ParallelShard(
						name="capture-fixture", command=(sys.executable, "-c", f"import sys; sys.{stream}.write('x' * {size})"),
						workspace=ROOT, timeout_seconds=10.0, environment=dict(os.environ),
					)
					result = parallel.run_parallel_shards([shard], max_workers=1)[0]
				self.assertEqual(result.ok, size == 64)
				self.assertLessEqual(len(getattr(result, stream)), 64)
				self.assertTrue(result.process_boundary_quiescent)

	def test_command_logs_share_one_bounded_read_budget(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			paths = [Path(directory) / f"{index}.log" for index in range(2)]
			for path in paths:
				path.write_bytes(b"x" * 40)
			with mock.patch.object(gf_maintenance, "MAX_COMMAND_LOG_BYTES", 64, create=True):
				text, errors = gf_maintenance.read_command_log_outputs(paths)
			self.assertTrue(errors)
			self.assertLessEqual(len(text), 64)
			self.assertEqual(paths[1].read_bytes(), b"x" * 40)
			paths[1].write_bytes(b"y" * 23)
			with mock.patch.object(gf_maintenance, "MAX_COMMAND_LOG_BYTES", 64):
				text, errors = gf_maintenance.read_command_log_outputs(paths)
			self.assertEqual(errors, [])
			self.assertEqual(len(text), 64)
			paths[1].write_bytes(b"y" * 24)
			with mock.patch.object(gf_maintenance, "MAX_COMMAND_LOG_BYTES", 64):
				result = gf_maintenance.completed_command_result(
					"capture-fixture", [sys.executable], 0, "All tests passed", "", paths, 0.1, 10.0, 123,
					process_notes=("Process cleanup was proven.",),
				)
			self.assertEqual(result.exit_code, 1)
			self.assertIn("Process cleanup was proven.", result.notes)
			self.assertTrue(any("could not be read" in note for note in result.notes))

	def test_supervisor_output_limit_stops_endless_producer_and_bounds_callbacks(self) -> None:
		chunks: list[str] = []
		result = gf_process_supervisor.run_supervised_process(
			[sys.executable, "-u", "-c", "import sys,time; sys.stdout.write('x' * 65); sys.stdout.flush(); time.sleep(30)"],
			cwd=ROOT, timeout_seconds=10.0, environment=dict(os.environ),
			max_stdout_characters=64, max_stderr_characters=64,
			stdout_callback=chunks.append,
		)
		self.assertTrue(result.stdout_truncated)
		self.assertTrue(result.process_boundary_quiescent)
		self.assertFalse(result.timed_out)
		self.assertLess(result.duration_seconds, 8.0)
		self.assertLessEqual(sum(map(len, chunks)), 64)


class ProcessSupervisorBinaryCaptureTests(unittest.TestCase):
	def test_binary_missing_executable_has_typed_no_child_proof(self) -> None:
		with tempfile.TemporaryDirectory(prefix="gf-binary-missing-") as directory:
			root = Path(directory)
			missing = root / "missing-executable"
			with self.assertRaises(
				gf_process_supervisor.SupervisedProcessStartError
			) as raised:
				gf_process_supervisor.run_supervised_process_bytes(
					[str(missing)], cwd=root, timeout_seconds=5.0,
					environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					max_stdout_bytes=1024, max_stderr_bytes=1024,
				)
			proof = raised.exception
			self.assertIsInstance(proof.original_error, FileNotFoundError)
			self.assertIs(proof.__cause__, proof.original_error)
			self.assertEqual(proof.args, proof.original_error.args)
			self.assertEqual(proof.return_code, 127)
			self.assertIs(proof.started, False)
			self.assertEqual(proof.pid, 0)
			self.assertIs(proof.process_boundary_quiescent, True)
			self.assertFalse(gf_process_supervisor.exception_has_cleanup_debt(proof))

	def test_binary_denied_executable_has_typed_no_child_proof(self) -> None:
		with tempfile.TemporaryDirectory(prefix="gf-binary-denied-") as directory:
			root = Path(directory)
			denied = root / "denied-executable.exe"
			denied.mkdir()
			with self.assertRaises(
				gf_process_supervisor.SupervisedProcessStartError
			) as raised:
				gf_process_supervisor.run_supervised_process_bytes(
					[str(denied)], cwd=root, timeout_seconds=5.0,
					environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					max_stdout_bytes=1024, max_stderr_bytes=1024,
				)
			proof = raised.exception
			self.assertIsInstance(proof.original_error, PermissionError)
			self.assertIs(proof.__cause__, proof.original_error)
			self.assertEqual(proof.args, proof.original_error.args)
			self.assertEqual(proof.return_code, 126)
			self.assertIs(proof.started, False)
			self.assertEqual(proof.pid, 0)
			self.assertIs(proof.process_boundary_quiescent, True)
			self.assertFalse(gf_process_supervisor.exception_has_cleanup_debt(proof))

	def test_binary_permission_error_after_real_child_creation_is_not_start_proof(self) -> None:
		primary = PermissionError("synthetic permission failure after real child creation")
		owners: list[gf_process_supervisor._ProcessTreeOwner] = []
		started_processes: list[subprocess.Popen[bytes]] = []
		original_factory = gf_process_supervisor._new_process_tree_owner

		def owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
			owner = original_factory()
			owners.append(owner)
			return owner

		def checkpoint(name: str) -> None:
			if name in {"windows_process_started", "posix_process_started"}:
				self.assertEqual(len(owners), 1)
				process = owners[0]._started_process
				self.assertIsNotNone(process)
				assert process is not None
				started_processes.append(process)
				raise primary

		with mock.patch.object(
			gf_process_supervisor, "_new_process_tree_owner", side_effect=owner_factory,
		), mock.patch.object(
			gf_process_supervisor, "_process_supervision_checkpoint", side_effect=checkpoint,
		):
			with self.assertRaises(PermissionError) as raised:
				gf_process_supervisor.run_supervised_process_bytes(
					[sys.executable, "-c", "pass"], cwd=ROOT, timeout_seconds=5.0,
					environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					max_stdout_bytes=1024, max_stderr_bytes=1024,
				)
		self.assertIs(raised.exception, primary)
		self.assertNotIsInstance(raised.exception, gf_process_supervisor.SupervisedProcessStartError)
		self.assertEqual(len(owners), 1)
		self.assertEqual(len(started_processes), 1)
		owner = owners[0]
		self.assertIs(owner._process_was_created, True)
		self.assertTrue(owner.is_closed())
		# 进程所有者关闭后可释放进程引用，POSIX 实现即采用这种方式。
		owner._started_process = None
		self.assertIsNotNone(started_processes[0].returncode)

	def test_binary_start_proof_requires_owner_history_and_no_chained_debt(self) -> None:
		for missing_fact in (
			"owner", "process", "started_process", "created", "unknown_created",
			"cleanup_failed", "owner_closed", "generic_error", "chained_debt",
		):
			with self.subTest(missing_fact=missing_fact):
				operation = gf_process_supervisor._BinarySpawnOperation(
					["unused"], cwd=ROOT, environment={},
					max_stdout_bytes=1024, max_stderr_bytes=1024,
				)
				owner = mock.Mock()
				owner._started_process = None
				owner._process_was_created = False
				owner.cleanup_failed = False
				owner.is_closed.return_value = True
				primary = FileNotFoundError("synthetic no-child candidate")
				if missing_fact == "generic_error":
					primary = OSError("synthetic generic startup error")
				elif missing_fact == "chained_debt":
					primary.__cause__ = gf_process_supervisor.SupervisedProcessCleanupError(
						"synthetic cleanup debt", pid=7319,
					)
				original_cause = primary.__cause__
				operation._owner = owner
				operation._error = primary
				operation._cleanup_complete = True
				operation._owner_closed = True
				operation._process_tree_empty = True
				operation._spawn_ready.set()
				operation._finished.set()
				if missing_fact == "owner":
					operation._owner = None
				elif missing_fact == "process":
					operation._process = mock.Mock(pid=7319)
				elif missing_fact == "started_process":
					owner._started_process = mock.Mock(pid=7319)
				elif missing_fact == "created":
					owner._process_was_created = True
				elif missing_fact == "unknown_created":
					owner._process_was_created = None
				elif missing_fact == "cleanup_failed":
					owner.cleanup_failed = True
				elif missing_fact == "owner_closed":
					owner.is_closed.return_value = False
				with self.assertRaises(OSError) as raised:
					operation.claim_before_deadline(time.perf_counter() + 5.0)
				self.assertIs(raised.exception, primary)
				self.assertIs(raised.exception.__cause__, original_cause)
				self.assertNotIsInstance(raised.exception, gf_process_supervisor.SupervisedProcessStartError)

	def test_binary_start_proof_requires_exact_terminal_quiet_fields(self) -> None:
		for field in ("complete", "cleanup_complete", "owner_closed", "process_tree_empty"):
			for value in (False, None, 1):
				with self.subTest(field=field, value=value):
					operation = gf_process_supervisor._BinarySpawnOperation(
						["unused"], cwd=ROOT, environment={},
						max_stdout_bytes=1024, max_stderr_bytes=1024,
					)
					owner = mock.Mock()
					owner._started_process = None
					owner._process_was_created = False
					owner.cleanup_failed = False
					owner.is_closed.return_value = True
					primary = FileNotFoundError("synthetic missing executable with unproven cleanup")
					operation._owner = owner
					operation._error = primary
					operation._spawn_ready.set()
					fields = {"complete": True, "cleanup_complete": True,
						"owner_closed": True, "process_tree_empty": True, "pid": 0}
					fields[field] = value
					status = gf_process_supervisor.SupervisedBinaryCleanupStatus(**fields)
					with mock.patch.object(operation, "snapshot_before_deadline", return_value=status):
						with self.assertRaises(gf_process_supervisor.SupervisedProcessCleanupError) as raised:
							operation.claim_before_deadline(time.perf_counter() + 5.0)
					self.assertIs(raised.exception.original_error, primary)
					self.assertIs(raised.exception.__cause__, primary)
					self.assertIs(raised.exception.process_boundary_quiescent, False)
					self.assertTrue(gf_process_supervisor.exception_has_cleanup_debt(raised.exception))
					self.assertNotIsInstance(raised.exception, gf_process_supervisor.SupervisedProcessStartError)

	def test_binary_spawn_worker_wraps_original_when_cleanup_is_not_quiet(self) -> None:
		primary = RuntimeError("synthetic spawn failure after possible child creation")
		dirty_status = gf_process_supervisor.SupervisedBinaryCleanupStatus(
			complete=True,
			cleanup_complete=False,
			owner_closed=True,
			process_tree_empty=False,
			pid=7319,
			notes=("synthetic process tree remained live",),
			error_type=type(primary).__name__,
		)
		deferred_handle = mock.Mock()
		with self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gf_process_supervisor._raise_binary_original_or_cleanup_debt(
				primary,
				primary.__traceback__,
				message="fixture spawn cleanup remained unproved",
				status=dirty_status,
				deferred_cleanup=deferred_handle,
			)

		self.assertIs(raised.exception.__cause__, primary)
		self.assertIs(raised.exception.original_error, primary)
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertFalse(raised.exception.process_boundary_quiescent)
		self.assertEqual(raised.exception.pid, 7319)
		self.assertEqual(raised.exception.cleanup_status, dirty_status)
		self.assertIs(raised.exception.deferred_cleanup, deferred_handle)

	def test_binary_monitor_publishes_quiet_failure_before_reraising(self) -> None:
		primary = KeyboardInterrupt("synthetic binary monitor interruption")
		on_quiet = mock.Mock()
		with mock.patch.object(gf_process_supervisor, "_prepare_binary_pipe_for_polling", side_effect=primary), \
			self.assertRaises(KeyboardInterrupt) as raised:
			gf_process_supervisor.run_supervised_process_bytes(
				[sys.executable, "-c", "pass"], cwd=ROOT, timeout_seconds=5.0,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				max_stdout_bytes=1024, max_stderr_bytes=1024, on_quiet_failure=on_quiet,
			)
		self.assertIs(raised.exception, primary)
		on_quiet.assert_called_once()

	def test_binary_monitor_preserves_primary_but_wraps_cleanup_failure(self) -> None:
		primary = RuntimeError("synthetic binary monitor failure")
		cleanup = RuntimeError("synthetic binary confirmation failure")
		original_owner_factory = gf_process_supervisor._new_process_tree_owner
		owner_holder: list[gf_process_supervisor._ProcessTreeOwner] = []
		original_close_holder: list[Callable[[float], list[str]]] = []
		on_quiet = mock.Mock()

		def failing_owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
			owner = original_owner_factory()
			owner_holder.append(owner)
			original_confirmation = owner.confirm_cleanup_after_reap_before_deadline
			original_close = owner.close_before_deadline
			original_close_holder.append(original_close)
			owner.wait_for_close_completion = (  # type: ignore[method-assign]
				lambda _timeout_seconds: False
			)

			def failing_confirmation(deadline: float) -> list[str]:
				notes = original_confirmation(deadline)
				raise cleanup

			owner.confirm_cleanup_after_reap_before_deadline = (  # type: ignore[method-assign]
				failing_confirmation
			)

			def unproved_close(_deadline: float) -> list[str]:
				return ["synthetic owner close remained unproved"]

			owner.close_before_deadline = unproved_close  # type: ignore[method-assign]
			return owner

		with mock.patch.object(
			gf_process_supervisor,
			"_new_process_tree_owner",
			side_effect=failing_owner_factory,
		), mock.patch.object(
			gf_process_supervisor,
			"_prepare_binary_pipe_for_polling",
			side_effect=primary,
		):
			with self.assertRaises(
				gf_process_supervisor.SupervisedProcessCleanupError
			) as raised:
				gf_process_supervisor.run_supervised_process_bytes(
					[sys.executable, "-c", "pass"],
					cwd=ROOT,
					timeout_seconds=5.0,
					environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					max_stdout_bytes=1024,
					max_stderr_bytes=1024,
					on_quiet_failure=on_quiet,
				)

		self.assertIs(raised.exception.__cause__, primary)
		self.assertIs(raised.exception.original_error, primary)
		self.assertFalse(raised.exception.owner_closed)
		on_quiet.assert_not_called()
		self.assertFalse(raised.exception.cleanup_complete)
		self.assertTrue(
			any("confirmation failed" in note for note in raised.exception.notes),
			raised.exception.notes,
		)
		self.assertIsNotNone(raised.exception.deferred_cleanup)
		assert raised.exception.deferred_cleanup is not None
		owner_holder[0].close_before_deadline = original_close_holder[0]  # type: ignore[method-assign]
		self.assertTrue(raised.exception.deferred_cleanup.wait(2.0))

	def test_binary_output_pipe_close_failure_is_cleanup_debt(self) -> None:
		original_owner_factory = gf_process_supervisor._new_process_tree_owner
		retained_pipes: list[object] = []

		class UnclosablePipe:
			def __init__(self, pipe: object) -> None:
				self.pipe = pipe
				self.allow_close = False

			@property
			def closed(self) -> bool:
				return bool(self.pipe.closed)  # type: ignore[attr-defined]

			def fileno(self) -> int:
				return self.pipe.fileno()  # type: ignore[attr-defined,no-any-return]

			def close(self) -> None:
				if not self.allow_close:
					raise OSError("synthetic binary pipe close failure")
				self.pipe.close()  # type: ignore[attr-defined]

		def owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
			owner = original_owner_factory()
			original_start = owner.start_bytes

			def start_with_unclosable_stdout(
				command: list[str],
				*,
				cwd: Path,
				environment: dict[str, str],
			) -> subprocess.Popen[bytes]:
				process = original_start(command, cwd=cwd, environment=environment)
				assert process.stdout is not None
				wrapped_pipe = UnclosablePipe(process.stdout)
				retained_pipes.append(wrapped_pipe)
				process.stdout = wrapped_pipe  # type: ignore[assignment]
				return process

			owner.start_bytes = start_with_unclosable_stdout  # type: ignore[method-assign]
			return owner

		try:
			with mock.patch.object(
				gf_process_supervisor,
				"_new_process_tree_owner",
				side_effect=owner_factory,
			):
				with self.assertRaises(
					gf_process_supervisor.SupervisedProcessCleanupError
				) as raised:
					gf_process_supervisor.run_supervised_process_bytes(
						[sys.executable, "-c", "pass"],
						cwd=ROOT,
						timeout_seconds=5.0,
						environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
						max_stdout_bytes=1024,
						max_stderr_bytes=1024,
					)
		finally:
			for retained_pipe in retained_pipes:
				retained_pipe.allow_close = True  # type: ignore[attr-defined]
			assert raised.exception.deferred_cleanup is not None
			try:
				raised.exception.deferred_cleanup.wait(2.0)
			except OSError:
				# 推迟清理时保留第一次关闭失败，待进程边界清理完毕再将原异常交还观察方。
				pass
			final_snapshot = raised.exception.deferred_cleanup.snapshot()
			self.assertTrue(final_snapshot.cleanup_complete, final_snapshot)

		self.assertIsInstance(raised.exception.original_error, OSError)
		self.assertTrue(raised.exception.owner_closed)
		self.assertTrue(raised.exception.process_tree_empty)
		self.assertTrue(
			any("output-pipe close failed" in note for note in raised.exception.notes),
			raised.exception.notes,
		)

	def test_text_monitor_rethrows_original_only_after_quiet_cleanup(self) -> None:
		primary = RuntimeError("synthetic text monitor failure")
		on_quiet = mock.Mock()
		with self.assertRaises(RuntimeError) as raised:
			gf_process_supervisor.run_supervised_process(
				[sys.executable, "-c", "pass"],
				cwd=ROOT,
				timeout_seconds=5.0,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				process_started_callback=lambda _pid: (_ for _ in ()).throw(primary),
				on_quiet_failure=on_quiet,
			)
		self.assertIs(raised.exception, primary)
		on_quiet.assert_called_once()

	def test_text_monitor_wraps_original_when_cleanup_fails(self) -> None:
		primary = RuntimeError("synthetic text monitor failure")
		cleanup = RuntimeError("synthetic text confirmation failure")
		original_owner_factory = gf_process_supervisor._new_process_tree_owner

		def failing_owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
			owner = original_owner_factory()
			original_confirmation = owner.confirm_cleanup_after_reap

			def failing_confirmation() -> list[str]:
				notes = original_confirmation()
				raise cleanup

			owner.confirm_cleanup_after_reap = failing_confirmation  # type: ignore[method-assign]
			return owner

		with mock.patch.object(
			gf_process_supervisor,
			"_new_process_tree_owner",
			side_effect=failing_owner_factory,
		):
			with self.assertRaises(
				gf_process_supervisor.SupervisedProcessCleanupError
			) as raised:
				gf_process_supervisor.run_supervised_process(
					[sys.executable, "-c", "pass"],
					cwd=ROOT,
					timeout_seconds=5.0,
					environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					process_started_callback=(
						lambda _pid: (_ for _ in ()).throw(primary)
					),
				)

		self.assertIs(raised.exception.__cause__, primary)
		self.assertIs(raised.exception.original_error, primary)
		self.assertTrue(raised.exception.owner_closed)
		self.assertTrue(raised.exception.direct_reaped)
		self.assertFalse(raised.exception.cleanup_complete)

	def test_binary_quiet_boundary_waits_for_final_snapshot(self) -> None:
		class DeferredOperation:
			def __init__(self, status: object) -> None:
				self.status = status
				self.waited: list[float | None] = []

			def wait(self, timeout_seconds: float | None) -> bool:
				self.waited.append(timeout_seconds)
				return True

			def snapshot(self) -> object:
				return self.status

			def snapshot_before_deadline(self, _deadline: float) -> object:
				return self.status

		status = gf_process_supervisor.SupervisedBinaryCleanupStatus(
			complete=True,
			cleanup_complete=True,
			owner_closed=True,
			process_tree_empty=True,
			pid=8123,
			notes=("deferred cleanup completed",),
		)
		operation = DeferredOperation(status)
		result = gf_process_supervisor.SupervisedBinaryProcessResult(
			return_code=0,
			stdout=b"ok",
			stderr=b"",
			timed_out=False,
			duration_seconds=0.1,
			pid=8123,
			cleanup_complete=False,
			deferred_cleanup=gf_process_supervisor.SupervisedBinaryCleanupHandle(operation),
		)

		deadline = time.perf_counter() + 0.25
		quiet_result = gf_process_supervisor.require_supervised_binary_quiet_boundary(
			result,
			deadline=deadline,
		)

		self.assertEqual(len(operation.waited), 1)
		assert operation.waited[0] is not None
		self.assertGreaterEqual(operation.waited[0], 0.0)
		self.assertLessEqual(operation.waited[0], 0.25)
		self.assertTrue(quiet_result.cleanup_complete)
		self.assertIsNone(quiet_result.deferred_cleanup)
		self.assertIn("deferred cleanup completed", quiet_result.notes)

	def test_binary_quiet_boundary_rejects_clean_result_observed_after_deadline(
		self,
	) -> None:
		result = gf_process_supervisor.SupervisedBinaryProcessResult(
			return_code=0,
			stdout=b"ok",
			stderr=b"",
			timed_out=False,
			duration_seconds=0.01,
			pid=8124,
			cleanup_complete=True,
			deferred_cleanup=None,
		)

		with self.assertRaisesRegex(TimeoutError, "original absolute deadline"):
			gf_process_supervisor.require_supervised_binary_quiet_boundary(
				result,
				deadline=time.perf_counter() - 0.001,
			)

	def test_binary_quiet_boundary_retains_deferred_owner_on_failure(self) -> None:
		class DeferredOperation:
			def wait(self, _timeout_seconds: float | None) -> bool:
				return False

			def snapshot(self) -> object:
				return gf_process_supervisor.SupervisedBinaryCleanupStatus(
					complete=False,
					cleanup_complete=False,
					owner_closed=False,
					process_tree_empty=False,
					pid=9123,
				)

		handle = gf_process_supervisor.SupervisedBinaryCleanupHandle(DeferredOperation())
		result = gf_process_supervisor.SupervisedBinaryProcessResult(
			return_code=124,
			stdout=b"",
			stderr=b"",
			timed_out=True,
			duration_seconds=0.1,
			pid=9123,
			cleanup_complete=False,
			deferred_cleanup=handle,
		)
		with self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gf_process_supervisor.require_supervised_binary_quiet_boundary(
				result,
				deadline=time.perf_counter(),
			)
		self.assertIs(raised.exception.deferred_cleanup, handle)
		self.assertTrue(
			gf_process_supervisor.exception_has_cleanup_debt(raised.exception)
		)

	def test_binary_quiet_boundary_cannot_accept_cleanup_after_original_deadline(
		self,
	) -> None:
		class LateQuietOperation:
			def __init__(self) -> None:
				self.waited: list[float | None] = []

			def wait(self, timeout_seconds: float | None) -> bool:
				self.waited.append(timeout_seconds)
				time.sleep(0.02)
				return True

			def snapshot(self) -> object:
				return gf_process_supervisor.SupervisedBinaryCleanupStatus(
					complete=True,
					cleanup_complete=True,
					owner_closed=True,
					process_tree_empty=True,
					pid=9321,
				)

		operation = LateQuietOperation()
		result = gf_process_supervisor.SupervisedBinaryProcessResult(
			return_code=124,
			stdout=b"",
			stderr=b"",
			timed_out=True,
			duration_seconds=0.1,
			pid=9321,
			cleanup_complete=False,
			deferred_cleanup=gf_process_supervisor.SupervisedBinaryCleanupHandle(
				operation
			),
		)
		started = time.monotonic()
		with self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gf_process_supervisor.require_supervised_binary_quiet_boundary(
				result,
				deadline=time.perf_counter() + 0.005,
			)
		elapsed = time.monotonic() - started

		self.assertEqual(len(operation.waited), 1)
		assert operation.waited[0] is not None
		self.assertLessEqual(operation.waited[0], 0.005)
		self.assertLess(elapsed, 0.1)
		self.assertIs(raised.exception.deferred_cleanup, result.deferred_cleanup)
		self.assertTrue(
			any("original absolute deadline" in note for note in raised.exception.notes),
			raised.exception.notes,
		)

	def test_cleanup_debt_classifier_fails_closed_for_hostile_exception(self) -> None:
		class HostileError(RuntimeError):
			def __getattribute__(self, name: str) -> object:
				if name in {"cleanup_debt", "process_boundary_quiescent"}:
					raise RuntimeError("hostile attribute access")
				return super().__getattribute__(name)

		self.assertTrue(
			gf_process_supervisor.exception_has_cleanup_debt(HostileError("fixture"))
		)
		self.assertFalse(
			gf_process_supervisor.exception_has_cleanup_debt(RuntimeError("ordinary"))
		)

	def test_binary_capture_rejects_invalid_deadlines_and_byte_limits(self) -> None:
		base_arguments = {
			"cwd": ROOT,
			"timeout_seconds": 1.0,
			"max_stdout_bytes": 1,
			"max_stderr_bytes": 1,
		}
		for timeout_seconds in (True, 0.0, -1.0, float("nan"), float("inf")):
			with self.subTest(timeout=timeout_seconds), self.assertRaises(ValueError):
				gf_process_supervisor.run_supervised_process_bytes(
					[sys.executable, "-c", "pass"],
					environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					**{**base_arguments, "timeout_seconds": timeout_seconds},
				)
		for deadline in (True, float("nan"), float("inf"), float("-inf")):
			with self.subTest(deadline=deadline), self.assertRaises(ValueError):
				gf_process_supervisor.run_supervised_process_bytes(
					[sys.executable, "-c", "pass"],
					environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					deadline=deadline,
					**base_arguments,
				)
		for field_name in ("max_stdout_bytes", "max_stderr_bytes"):
			for capture_limit in (True, 0, -1):
				with self.subTest(
					field=field_name,
					limit=capture_limit,
				), self.assertRaises(ValueError):
					gf_process_supervisor.run_supervised_process_bytes(
						[sys.executable, "-c", "pass"],
						environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
						**{**base_arguments, field_name: capture_limit},
					)

	def test_binary_capture_spawn_wait_is_bounded_by_the_absolute_deadline(self) -> None:
		spawn_entered = threading.Event()
		release_spawn = threading.Event()

		class BlockingSpawnOwner(gf_process_supervisor._ProcessTreeOwner):
			def start_bytes(
				self,
				_command: list[str],
				*,
				cwd: Path,
				environment: dict[str, str] | None,
			) -> subprocess.Popen[bytes]:
				_ = (cwd, environment)
				spawn_entered.set()
				release_spawn.wait(2.0)
				raise OSError("synthetic blocked spawn")

		owner = BlockingSpawnOwner()
		safety_release = threading.Timer(0.25, release_spawn.set)
		safety_release.start()
		started = time.monotonic()
		caller_deadline = time.perf_counter() + 0.05
		try:
			with mock.patch.object(
				gf_process_supervisor,
				"_new_process_tree_owner",
				return_value=owner,
			):
				result = gf_process_supervisor.run_supervised_process_bytes(
					[sys.executable, "-c", "pass"],
					cwd=ROOT,
					timeout_seconds=5.0,
					deadline=caller_deadline,
					environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					max_stdout_bytes=1024,
					max_stderr_bytes=1024,
				)
			elapsed = time.monotonic() - started
		finally:
			release_spawn.set()
			safety_release.join()

		self.assertTrue(spawn_entered.is_set())
		self.assertLess(elapsed, 0.15)
		self.assertTrue(result.timed_out, result.notes)
		self.assertFalse(result.cleanup_complete)
		self.assertIsNotNone(result.deferred_cleanup)
		assert result.deferred_cleanup is not None
		self.assertTrue(result.deferred_cleanup.wait(2.0))
		cleanup_status = result.deferred_cleanup.snapshot()
		self.assertTrue(cleanup_status.complete)
		self.assertTrue(cleanup_status.owner_closed)

	def test_binary_capture_expired_caller_deadline_stops_before_dispatch(self) -> None:
		with mock.patch.object(
			gf_process_supervisor,
			"_BinarySpawnOperation",
		) as spawn_operation:
			result = gf_process_supervisor.run_supervised_process_bytes(
				[sys.executable, "-c", "pass"],
				cwd=ROOT,
				timeout_seconds=5.0,
				deadline=time.perf_counter() - 1.0,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				max_stdout_bytes=1024,
				max_stderr_bytes=1024,
			)

		spawn_operation.assert_not_called()
		self.assertTrue(result.timed_out)
		self.assertEqual(result.pid, 0)
		self.assertTrue(result.cleanup_complete)
		self.assertIsNone(result.deferred_cleanup)

	@unittest.skipUnless(os.name == "nt", "Windows pipe compatibility boundary")
	def test_windows_binary_capture_does_not_require_os_set_blocking(self) -> None:
		with mock.patch.object(
			gf_process_supervisor.os,
			"set_blocking",
			side_effect=AssertionError("Windows pipe path must not use os.set_blocking"),
			create=True,
		) as set_blocking:
			result = gf_process_supervisor.run_supervised_process_bytes(
				[sys.executable, "-c", "import os; os.write(1, b'compatible')"],
				cwd=ROOT,
				timeout_seconds=5.0,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				max_stdout_bytes=1024,
				max_stderr_bytes=1024,
			)

		set_blocking.assert_not_called()
		self.assertEqual(result.stdout, b"compatible")
		self.assertTrue(result.cleanup_complete, result.notes)

	@unittest.skipUnless(os.name == "nt", "Windows suspended-start boundary")
	def test_windows_unassigned_start_retains_child_until_outer_cleanup(self) -> None:
		owner = gf_process_supervisor._WindowsJobOwner()
		process: subprocess.Popen[bytes] | None = None
		try:
			with mock.patch.object(
				gf_process_supervisor,
				"_ASSIGN_PROCESS_TO_JOB",
				return_value=False,
			):
				with self.assertRaises(OSError):
					owner.start_bytes(
						[sys.executable, "-c", "pass"],
						cwd=ROOT,
						environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
					)
			process = owner._started_process  # type: ignore[assignment]
			self.assertIsNotNone(process)
			assert process is not None
			self.assertFalse(owner._started_process_assigned_to_job)
			notes = owner.terminate_before_deadline(
				process,
				time.perf_counter() + 2.0,
			)
			self.assertTrue(owner.termination_succeeded(), notes)
			self.assertTrue(
				gf_process_supervisor._reap_direct_process_before_deadline(
					process,
					time.perf_counter() + 2.0,
					notes,
				),
				notes,
			)
			self.assertIsNotNone(process.returncode)
			notes.extend(
				owner.confirm_cleanup_after_reap_before_deadline(
					time.perf_counter() + 2.0
				)
			)
			self.assertTrue(owner.cleanup_confirmation_succeeded(), notes)
			notes.extend(owner.close_before_deadline(time.perf_counter() + 2.0))
			self.assertTrue(owner.is_closed(), notes)
			self.assertIs(
				owner._started_process,
				process,
				"returncode alone must not release the retained child identity",
			)
		finally:
			if process is not None:
				try:
					if process.returncode is None:
						process.kill()
						process.wait(timeout=2.0)
				except (OSError, subprocess.TimeoutExpired):
					pass
				for pipe in (process.stdout, process.stderr):
					if pipe is not None:
						try:
							pipe.close()
						except OSError:
							pass
			if not owner.is_closed():
				owner.close_before_deadline(time.perf_counter() + 2.0)

	@unittest.skipUnless(os.name == "nt", "Windows suspended-start boundary")
	def test_windows_startup_repeated_stdin_close_failure_is_cleanup_debt(self) -> None:
		primary = RuntimeError("synthetic failure after Windows Job assignment")
		real_stream = tempfile.TemporaryFile(mode="w+b", buffering=0)

		class UnclosableStdin:
			def __init__(self) -> None:
				self.close_count = 0

			def fileno(self) -> int:
				return real_stream.fileno()

			def write(self, payload: object) -> int:
				return real_stream.write(payload)  # type: ignore[arg-type]

			def seek(self, offset: int) -> int:
				return real_stream.seek(offset)

			def close(self) -> None:
				self.close_count += 1
				raise OSError("synthetic staged-input close failure")

		stdin_stream = UnclosableStdin()

		def checkpoint(name: str) -> None:
			if name == "windows_process_assigned":
				raise primary

		try:
			with mock.patch.object(
				gf_process_supervisor.tempfile,
				"TemporaryFile",
				return_value=stdin_stream,
			), mock.patch.object(
				gf_process_supervisor,
				"_process_supervision_checkpoint",
				side_effect=checkpoint,
			):
				with self.assertRaises(
					gf_process_supervisor.SupervisedProcessCleanupError
				) as raised:
					gf_process_supervisor.run_supervised_process(
						[sys.executable, "-c", "pass"],
						cwd=ROOT,
						timeout_seconds=5.0,
						environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
						stdin_bytes=b"fixture",
					)
		finally:
			real_stream.close()

		self.assertIs(raised.exception.original_error, primary)
		self.assertIs(raised.exception.__cause__, primary)
		self.assertGreaterEqual(stdin_stream.close_count, 2)
		self.assertTrue(raised.exception.cleanup_debt)

	def test_binary_capture_cleans_a_child_tree_that_starts_after_the_deadline(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			temporary_root = Path(temporary_directory)
			ready_path = temporary_root / "ready"
			trigger_path = temporary_root / "trigger"
			survived_path = temporary_root / "survived"
			release_spawn = threading.Event()
			spawn_entered = threading.Event()
			grandchild_code = "\n".join([
				"import time",
				"from pathlib import Path",
				f"ready = Path({str(ready_path)!r})",
				f"trigger = Path({str(trigger_path)!r})",
				f"survived = Path({str(survived_path)!r})",
				"ready.write_text('ready', encoding='utf-8')",
				"deadline = time.monotonic() + 10.0",
				"while not trigger.exists() and time.monotonic() < deadline:",
				"\ttime.sleep(0.01)",
				"if trigger.exists():",
				"\tsurvived.write_text('survived', encoding='utf-8')",
			])
			parent_code = "\n".join([
				"import subprocess, sys, time",
				(
					f"subprocess.Popen([sys.executable, '-c', {grandchild_code!r}], "
					"stdout=sys.stdout, stderr=sys.stderr)"
				),
				"time.sleep(10.0)",
			])
			original_owner_factory = gf_process_supervisor._new_process_tree_owner

			def delayed_owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
				owner = original_owner_factory()
				original_start_bytes = owner.start_bytes

				def delayed_start_bytes(
					command: list[str],
					*,
					cwd: Path,
					environment: dict[str, str] | None,
				) -> subprocess.Popen[bytes]:
					spawn_entered.set()
					release_spawn.wait(2.0)
					process = original_start_bytes(
						command,
						cwd=cwd,
						environment=environment,
					)
					ready_deadline = time.monotonic() + 2.0
					while not ready_path.exists() and time.monotonic() < ready_deadline:
						time.sleep(0.01)
					return process

				owner.start_bytes = delayed_start_bytes  # type: ignore[method-assign]
				return owner

			safety_release = threading.Timer(0.5, release_spawn.set)
			safety_release.start()
			started = time.monotonic()
			try:
				with mock.patch.object(
					gf_process_supervisor,
					"_new_process_tree_owner",
					side_effect=delayed_owner_factory,
				):
					result = gf_process_supervisor.run_supervised_process_bytes(
						[sys.executable, "-c", parent_code],
						cwd=ROOT,
						timeout_seconds=0.1,
						environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
						max_stdout_bytes=1024,
						max_stderr_bytes=1024,
					)
				elapsed = time.monotonic() - started
				release_spawn.set()
				self.assertIsNotNone(result.deferred_cleanup)
				assert result.deferred_cleanup is not None
				self.assertTrue(result.deferred_cleanup.wait(5.0))
				cleanup_status = result.deferred_cleanup.snapshot()
				trigger_path.write_text("finish", encoding="utf-8")
				observation_deadline = time.monotonic() + 0.5
				while (
					not survived_path.exists()
					and time.monotonic() < observation_deadline
				):
					time.sleep(0.01)
			finally:
				release_spawn.set()
				safety_release.join()

			self.assertTrue(spawn_entered.is_set())
			self.assertLess(elapsed, 0.25)
			self.assertTrue(result.timed_out, result.notes)
			self.assertTrue(ready_path.exists(), (cleanup_status, result.notes))
			self.assertTrue(cleanup_status.complete)
			self.assertTrue(cleanup_status.owner_closed)
			self.assertTrue(cleanup_status.process_tree_empty)
			self.assertTrue(cleanup_status.cleanup_complete, cleanup_status.notes)
			self.assertFalse(survived_path.exists())

	@unittest.skipUnless(os.name == "nt", "Windows Job Object close boundary")
	def test_windows_binary_close_wait_is_bounded_and_eventually_safe(self) -> None:
		owner = gf_process_supervisor._WindowsJobOwner()
		original_close_handle = gf_process_supervisor._CLOSE_HANDLE
		close_entered = threading.Event()
		release_close = threading.Event()

		def blocked_close_handle(handle: object) -> object:
			close_entered.set()
			release_close.wait(2.0)
			return original_close_handle(handle)

		safety_release = threading.Timer(0.25, release_close.set)
		safety_release.start()
		started = time.monotonic()
		try:
			with mock.patch.object(
				gf_process_supervisor,
				"_CLOSE_HANDLE",
				side_effect=blocked_close_handle,
			):
				notes = owner.close_before_deadline(time.perf_counter() + 0.05)
			elapsed = time.monotonic() - started
			self.assertTrue(close_entered.is_set())
			self.assertLess(elapsed, 0.15)
			self.assertFalse(owner.is_closed())
			self.assertTrue(any("deadline" in note for note in notes), notes)
			release_close.set()
			self.assertTrue(owner.wait_for_close_completion(2.0))
			self.assertTrue(owner.is_closed())
		finally:
			release_close.set()
			safety_release.join()

	def test_binary_capture_preserves_raw_bytes_and_enforces_byte_limits(self) -> None:
		result = gf_process_supervisor.run_supervised_process_bytes(
			[
				sys.executable,
				"-c",
				"import os; os.write(1, b'\\xffabcde'); os.write(2, b'\\xfeerr')",
			],
			cwd=ROOT,
			timeout_seconds=5.0,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
			max_stdout_bytes=4,
			max_stderr_bytes=16,
		)

		self.assertFalse(result.timed_out, result.notes)
		self.assertTrue(result.stdout_truncated)
		self.assertFalse(result.stderr_truncated)
		self.assertEqual(result.stdout, b"\xffabc")
		self.assertEqual(result.stderr, b"\xfeerr")
		self.assertTrue(result.cleanup_complete, result.notes)

	def test_binary_capture_clears_descendant_that_holds_output_pipes(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			temporary_root = Path(temporary_directory)
			ready_path = temporary_root / "ready"
			trigger_path = temporary_root / "trigger"
			survived_path = temporary_root / "survived"
			grandchild_code = "\n".join([
				"import time",
				"from pathlib import Path",
				f"ready = Path({str(ready_path)!r})",
				f"trigger = Path({str(trigger_path)!r})",
				f"survived = Path({str(survived_path)!r})",
				"ready.write_text('ready', encoding='utf-8')",
				"deadline = time.monotonic() + 10.0",
				"while not trigger.exists() and time.monotonic() < deadline:",
				"\ttime.sleep(0.01)",
				"if trigger.exists():",
				"\tsurvived.write_text('survived', encoding='utf-8')",
			])
			parent_code = "\n".join([
				"import subprocess, sys, time",
				"from pathlib import Path",
				f"ready = Path({str(ready_path)!r})",
				(
					f"subprocess.Popen([sys.executable, '-c', {grandchild_code!r}], "
					"stdout=sys.stdout, stderr=sys.stderr)"
				),
				"deadline = time.monotonic() + 5.0",
				"while not ready.exists() and time.monotonic() < deadline:",
				"\ttime.sleep(0.01)",
				"raise SystemExit(0 if ready.exists() else 2)",
			])

			started = time.monotonic()
			result = gf_process_supervisor.run_supervised_process_bytes(
				[sys.executable, "-c", parent_code],
				cwd=ROOT,
				timeout_seconds=5.0,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				max_stdout_bytes=1024,
				max_stderr_bytes=1024,
			)
			elapsed = time.monotonic() - started
			trigger_path.write_text("finish", encoding="utf-8")
			observation_deadline = time.monotonic() + 0.5
			while not survived_path.exists() and time.monotonic() < observation_deadline:
				time.sleep(0.01)
			ready_observed = ready_path.exists()
			survived_observed = survived_path.exists()

		self.assertLess(elapsed, 4.0)
		self.assertTrue(
			ready_observed,
			(result.stderr, result.notes),
		)
		self.assertTrue(result.output_drain_failed, result.notes)
		self.assertTrue(result.cleanup_complete, result.notes)
		self.assertFalse(survived_observed)

	def test_binary_capture_deadline_includes_direct_and_descendant_cleanup(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			temporary_root = Path(temporary_directory)
			ready_path = temporary_root / "ready"
			trigger_path = temporary_root / "trigger"
			survived_path = temporary_root / "survived"
			grandchild_code = "\n".join([
				"import time",
				"from pathlib import Path",
				f"ready = Path({str(ready_path)!r})",
				f"trigger = Path({str(trigger_path)!r})",
				f"survived = Path({str(survived_path)!r})",
				"ready.write_text('ready', encoding='utf-8')",
				"deadline = time.monotonic() + 10.0",
				"while not trigger.exists() and time.monotonic() < deadline:",
				"\ttime.sleep(0.01)",
				"if trigger.exists():",
				"\tsurvived.write_text('survived', encoding='utf-8')",
			])
			parent_code = "\n".join([
				"import subprocess, sys, time",
				"from pathlib import Path",
				f"ready = Path({str(ready_path)!r})",
				(
					f"subprocess.Popen([sys.executable, '-c', {grandchild_code!r}], "
					"stdout=sys.stdout, stderr=sys.stderr)"
				),
				"deadline = time.monotonic() + 5.0",
				"while not ready.exists() and time.monotonic() < deadline:",
				"\ttime.sleep(0.01)",
				"time.sleep(10.0)",
			])

			started = time.monotonic()
			result = gf_process_supervisor.run_supervised_process_bytes(
				[sys.executable, "-c", parent_code],
				cwd=ROOT,
				timeout_seconds=2.0,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				max_stdout_bytes=1024,
				max_stderr_bytes=1024,
			)
			elapsed = time.monotonic() - started
			trigger_path.write_text("finish", encoding="utf-8")
			observation_deadline = time.monotonic() + 0.5
			while not survived_path.exists() and time.monotonic() < observation_deadline:
				time.sleep(0.01)
			ready_observed = ready_path.exists()
			survived_observed = survived_path.exists()

		self.assertTrue(result.timed_out, result.notes)
		self.assertLessEqual(result.duration_seconds, 2.0)
		self.assertLess(elapsed, 2.25)
		self.assertTrue(
			ready_observed,
			(result.stderr, result.notes),
		)
		self.assertTrue(result.cleanup_complete, result.notes)
		self.assertFalse(survived_observed)


	def test_binary_later_close_control_supersedes_ordinary_monitor_error(self) -> None:
		ordinary_error = RuntimeError("fixture binary monitor failure")
		control_error = KeyboardInterrupt("fixture binary close interruption")
		original_owner_factory = gf_process_supervisor._new_process_tree_owner

		def owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
			owner = original_owner_factory()
			original_close = owner.close_before_deadline

			def interrupted_close(deadline: float) -> list[str]:
				original_close(deadline)
				raise control_error

			owner.close_before_deadline = interrupted_close  # type: ignore[method-assign]
			return owner

		with mock.patch.object(
			gf_process_supervisor,
			"_new_process_tree_owner",
			side_effect=owner_factory,
		), mock.patch.object(
			gf_process_supervisor,
			"_prepare_binary_pipe_for_polling",
			side_effect=ordinary_error,
		), self.assertRaises(KeyboardInterrupt) as raised:
			gf_process_supervisor.run_supervised_process_bytes(
				[sys.executable, "-c", "pass"],
				cwd=ROOT,
				timeout_seconds=5.0,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				max_stdout_bytes=1024,
				max_stderr_bytes=1024,
			)

		self.assertIs(raised.exception, control_error)

	def test_binary_spawn_launch_prefers_second_control_over_first_ordinary(
		self,
	) -> None:
		ordinary_error = RuntimeError("fixture first Thread.start failure")
		control_error = SystemExit("fixture second Thread.start interruption")
		operation = gf_process_supervisor._BinarySpawnOperation(
			[sys.executable, "-c", "pass"],
			cwd=ROOT,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
			max_stdout_bytes=1024,
			max_stderr_bytes=1024,
		)

		with mock.patch.object(
			threading.Thread,
			"start",
			side_effect=(ordinary_error, control_error),
		), self.assertRaises(SystemExit) as raised:
			operation.launch()

		self.assertIs(raised.exception, control_error)
		self.assertTrue(operation.wait(0.0))
		self.assertTrue(operation.snapshot().cleanup_complete)


class ProcessSupervisorLeaseTests(unittest.TestCase):
	def _start_sleeping_lease(
		self,
		*,
		deadline: float,
	) -> gf_process_supervisor.SupervisedProcessLease:
		publication_slot = (
			gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
		)
		lease = gf_process_supervisor.start_supervised_process_lease(
			[sys.executable, "-c", "import time; time.sleep(30)"],
			cwd=ROOT,
			deadline=deadline,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
			publication_slot=publication_slot,
		)
		self.assertIs(publication_slot.get(), lease)
		self.assertIs(type(lease), gf_process_supervisor.SupervisedProcessLease)
		return lease

	def _local_facade(
		self,
		owner: gf_process_supervisor._ProcessTreeOwner,
		process: object,
		*,
		started_at: float,
		deadline: float,
	) -> gf_process_supervisor.SupervisedProcessLease:
		backend = gf_process_supervisor._LocalSupervisedProcessLeaseBackend(
			owner,
			process,  # type: ignore[arg-type]
			command=("fixture",),
			cwd=ROOT,
			started_at=started_at,
			deadline=deadline,
		)
		return gf_process_supervisor.SupervisedProcessLease._from_backend(backend)

	def _start_local_sleeping_facade(
		self,
		*,
		deadline: float,
	) -> tuple[
		gf_process_supervisor.SupervisedProcessLease,
		gf_process_supervisor._ProcessTreeOwner,
		object,
	]:
		started_at = time.perf_counter()
		owner = gf_process_supervisor._new_process_tree_owner()
		process = owner.start_lease(
			[sys.executable, "-c", "import time; time.sleep(30)"],
			cwd=ROOT,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
		)
		return (
			self._local_facade(
				owner,
				process,
				started_at=started_at,
				deadline=deadline,
			),
			owner,
			process,
		)

	def test_public_lease_facade_closes_with_zero_byte_output_policy(self) -> None:
		deadline = time.perf_counter() + 5.0
		lease = self._start_sleeping_lease(deadline=deadline)
		lease.poll_health()
		self.assertGreater(lease.pid, 0)
		self.assertEqual(lease.deadline, deadline)
		self.assertLess(lease.operation_deadline, lease.deadline)
		self.assertGreater(lease.cleanup_reserve_seconds, 0.0)
		self.assertAlmostEqual(
			lease.operation_deadline + lease.cleanup_reserve_seconds,
			lease.deadline,
		)
		result = lease.cancel_and_close(deadline=deadline)

		self.assertEqual(result.pid, lease.pid)
		self.assertTrue(result.cancelled)
		self.assertFalse(result.timed_out, result.notes)
		self.assertTrue(result.process_boundary_quiescent, result.notes)
		self.assertEqual(result.stdout, "")
		self.assertEqual(result.stderr, "")

	def test_local_lease_backend_reports_devnull_output_policy(self) -> None:
		deadline = time.perf_counter() + 5.0
		lease, _owner, _process = self._start_local_sleeping_facade(
			deadline=deadline
		)

		result = lease.cancel_and_close(deadline=deadline)

		self.assertTrue(result.process_boundary_quiescent, result.notes)
		self.assertEqual(result.stdout, "")
		self.assertEqual(result.stderr, "")
		self.assertTrue(any("DEVNULL" in note for note in result.notes))

	def test_lease_repeat_close_after_deadline_reuses_published_quiet_result(self) -> None:
		deadline = time.perf_counter() + 0.5
		lease = self._start_sleeping_lease(deadline=deadline)
		first_result = lease.cancel_and_close(deadline=deadline)
		while time.perf_counter() <= deadline:
			time.sleep(0.005)

		second_result = lease.cancel_and_close(deadline=deadline)

		self.assertIs(second_result, first_result)
		self.assertTrue(second_result.process_boundary_quiescent)

	def test_lease_repeat_close_after_deadline_rethrows_published_control(self) -> None:
		deadline = time.perf_counter() + 0.5
		lease = self._start_sleeping_lease(deadline=deadline)
		control = KeyboardInterrupt("terminal close control")
		injected = False

		def checkpoint(name: str) -> None:
			nonlocal injected
			if name == "process_lease_close_claimed" and not injected:
				injected = True
				raise control

		with mock.patch.object(
			gf_process_supervisor,
			"_process_supervision_checkpoint",
			side_effect=checkpoint,
		), self.assertRaises(KeyboardInterrupt) as first_raised:
			lease.cancel_and_close(deadline=deadline)
		self.assertIs(first_raised.exception, control)
		while time.perf_counter() <= deadline:
			time.sleep(0.005)

		with self.assertRaises(KeyboardInterrupt) as second_raised:
			lease.cancel_and_close(deadline=deadline)

		self.assertIs(second_raised.exception, control)

	def test_lease_close_claim_interruption_still_cleans_real_child(self) -> None:
		deadline = time.perf_counter() + 5.0
		lease = self._start_sleeping_lease(deadline=deadline)
		control_error = KeyboardInterrupt("fixture close-claim interruption")
		injected = False

		def inject(checkpoint: str) -> None:
			nonlocal injected
			if checkpoint == "process_lease_close_claimed" and not injected:
				injected = True
				raise control_error

		with mock.patch.object(
			gf_process_supervisor,
			"_process_supervision_checkpoint",
			side_effect=inject,
		), self.assertRaises(KeyboardInterrupt) as raised:
			lease.cancel_and_close(deadline=deadline)

		self.assertIs(raised.exception, control_error)
		with self.assertRaises(KeyboardInterrupt) as repeated:
			lease.cancel_and_close(deadline=deadline)
		self.assertIs(repeated.exception, control_error)

	def test_lease_close_preparation_interruption_is_recovered_by_outer_choreography(
		self,
	) -> None:
		deadline = time.perf_counter() + 5.0
		lease = self._start_sleeping_lease(deadline=deadline)
		control_error = KeyboardInterrupt("fixture close preparation interruption")
		injected = False

		def inject(checkpoint: str) -> None:
			nonlocal injected
			if checkpoint == "process_lease_close_impl_entered" and not injected:
				injected = True
				raise control_error

		with mock.patch.object(
			gf_process_supervisor,
			"_process_supervision_checkpoint",
			side_effect=inject,
		), self.assertRaises(KeyboardInterrupt) as raised:
			lease.cancel_and_close(deadline=deadline)

		self.assertIs(raised.exception, control_error)
		with self.assertRaises(KeyboardInterrupt) as repeated:
			lease.cancel_and_close(deadline=deadline)
		self.assertIs(repeated.exception, control_error)

	def test_concurrent_lease_close_runs_each_cleanup_stage_once(self) -> None:
		terminate_entered = threading.Event()
		release_terminate = threading.Event()

		class CountingOwner(gf_process_supervisor._ProcessTreeOwner):
			def __init__(self) -> None:
				super().__init__()
				self.terminate_calls = 0
				self.confirm_calls = 0
				self.close_calls = 0

			def wait_for_direct_exit(self, _process: object, _timeout: float) -> bool:
				return False

			def terminate(self, _process: object) -> list[str]:
				self.terminate_calls += 1
				terminate_entered.set()
				release_terminate.wait(2.0)
				self._termination_succeeded = True
				return []

			def confirm_cleanup_after_reap(self) -> list[str]:
				self.confirm_calls += 1
				self._cleanup_confirmation_succeeded = True
				return []

			def close(self) -> list[str]:
				self.close_calls += 1
				return super().close()

		owner = CountingOwner()
		process = mock.Mock()
		process.pid = 4321
		process.returncode = None
		process.wait.side_effect = (
			lambda **_kwargs: setattr(process, "returncode", 1) or 1
		)
		deadline = time.perf_counter() + 5.0
		lease = self._local_facade(
			owner,
			process,
			started_at=time.perf_counter(),
			deadline=deadline,
		)
		results: list[gf_process_supervisor.SupervisedProcessResult] = []
		errors: list[BaseException] = []

		def close_lease() -> None:
			try:
				results.append(lease.cancel_and_close(deadline=deadline))
			except BaseException as error:
				errors.append(error)

		first = threading.Thread(target=close_lease)
		second = threading.Thread(target=close_lease)
		first.start()
		self.assertTrue(terminate_entered.wait(1.0))
		second.start()
		release_terminate.set()
		first.join(2.0)
		second.join(2.0)

		self.assertFalse(first.is_alive())
		self.assertFalse(second.is_alive())
		self.assertEqual(errors, [])
		self.assertEqual(len(results), 2)
		self.assertIs(results[0], results[1])
		self.assertEqual(owner.terminate_calls, 1)
		self.assertEqual(owner.confirm_calls, 1)
		self.assertEqual(owner.close_calls, 1)

	def test_lease_publication_slot_is_a_concurrent_compare_and_set(self) -> None:
		slot = gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
		barrier = threading.Barrier(3)
		leases = (_fixture_process_lease_facade(), _fixture_process_lease_facade())
		published: list[gf_process_supervisor.SupervisedProcessLease] = []
		errors: list[BaseException] = []

		def publish(lease: gf_process_supervisor.SupervisedProcessLease) -> None:
			barrier.wait()
			try:
				slot.publish(lease, deadline=time.perf_counter() + 2.0)
				published.append(lease)
			except BaseException as error:
				errors.append(error)

		threads = [threading.Thread(target=publish, args=(lease,)) for lease in leases]
		for thread in threads:
			thread.start()
		barrier.wait()
		for thread in threads:
			thread.join(2.0)

		self.assertEqual(len(published), 1)
		self.assertEqual(len(errors), 1)
		self.assertIsInstance(errors[0], RuntimeError)
		self.assertIs(slot.get(), published[0])

	def test_public_lease_facade_forwards_and_caches_exact_terminal_result(self) -> None:
		deadline = time.perf_counter() + 5.0
		backend = mock.Mock()
		lease = _fixture_process_lease_facade(deadline=deadline, backend=backend)
		result = gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=7319,
			process_boundary_quiescent=True,
		)
		backend.cancel_and_close.return_value = result
		slot = gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
		slot.publish(lease, deadline=deadline)

		first = lease.cancel_and_close(deadline=deadline)
		second = lease.cancel_and_close(deadline=deadline)

		self.assertIs(type(lease), gf_process_supervisor.SupervisedProcessLease)
		self.assertIs(slot.get(), lease)
		self.assertIs(first, result)
		self.assertIs(second, result)
		backend.cancel_and_close.assert_called_once_with(deadline=deadline)

	def test_public_lease_facade_wraps_claim_control_and_later_timeout_as_debt(
		self,
	) -> None:
		deadline = time.perf_counter() + 0.05
		backend = mock.Mock()
		lease = _fixture_process_lease_facade(deadline=deadline, backend=backend)
		control = ProcessSupervisorPosixWatchdogTests._SyntheticControl(
			"facade claim interrupted"
		)
		claim_calls = 0

		def fail_claim(shared_deadline: float) -> bool:
			nonlocal claim_calls
			claim_calls += 1
			if claim_calls == 1:
				raise control
			while time.perf_counter() < shared_deadline:
				time.sleep(0.001)
			raise TimeoutError("second claim exhausted the shared deadline")

		with mock.patch.object(
			lease,
			"_claim_close_before_deadline",
			side_effect=fail_claim,
		), self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			lease.cancel_and_close(deadline=deadline)

		self.assertTrue(raised.exception.cleanup_debt)
		self.assertIs(raised.exception.original_error, control)
		self.assertIs(raised.exception.__cause__, control)
		backend.cancel_and_close.assert_not_called()

	def test_publication_slot_rejects_a_raw_platform_backend(self) -> None:
		deadline = time.perf_counter() + 5.0
		raw_backend = mock.Mock(spec=gf_process_supervisor._PosixWatchdogProcessLease)
		slot = gf_process_supervisor.SupervisedProcessLeasePublicationSlot()

		with self.assertRaisesRegex(TypeError, "public lease facade"):
			slot.publish(raw_backend, deadline=deadline)

		self.assertFalse(slot.has_lease)

	def test_public_facade_consumes_terminal_event_while_publisher_lock_is_held(
		self,
	) -> None:
		deadline = time.perf_counter() - 1.0
		lease = _fixture_process_lease_facade(deadline=deadline)
		result = gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=True,
			duration_seconds=1.0,
			pid=7319,
			process_boundary_quiescent=True,
		)
		lease._close_claim_lock.acquire()
		try:
			lease._close_result = result
			lease._close_finished.set()
			actual = lease.cancel_and_close(deadline=deadline)
		finally:
			lease._close_claim_lock.release()

		self.assertIs(actual, result)

	def test_public_facade_rechecks_terminal_after_claim_timeout_before_debt(self) -> None:
		deadline = time.perf_counter() - 1.0
		lease = _fixture_process_lease_facade(deadline=deadline)
		result = gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=True,
			duration_seconds=1.0,
			pid=7319,
			process_boundary_quiescent=True,
		)
		lease._close_result = result

		class RacingTerminalEvent:
			def __init__(self) -> None:
				self.checks = 0

			def is_set(self) -> bool:
				self.checks += 1
				return self.checks >= 3

			def wait(self, timeout: float | None = None) -> bool:
				_ = timeout
				return True

		lease._close_finished = RacingTerminalEvent()  # type: ignore[assignment]
		with mock.patch.object(
			lease,
			"_claim_close_before_deadline",
			side_effect=TimeoutError("claim raced terminal publication"),
		):
			actual = lease.cancel_and_close(deadline=deadline)

		self.assertIs(actual, result)

	def test_public_facade_rechecks_terminal_after_timed_wait_returns_false(self) -> None:
		deadline = time.perf_counter() + 1.0
		lease = _fixture_process_lease_facade(deadline=deadline)
		result = gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=7319,
			process_boundary_quiescent=True,
		)
		lease._close_result = result

		class DeadlineEdgeEvent:
			def is_set(self) -> bool:
				return False

			def wait(self, timeout: float | None = None) -> bool:
				return timeout == 0.0

		lease._close_finished = DeadlineEdgeEvent()  # type: ignore[assignment]

		actual = lease._wait_for_close_owner_before_deadline(
			deadline,
			initial_error=None,
			initial_traceback=None,
		)

		self.assertIs(actual, result)

	def test_lease_reports_early_direct_child_exit_before_close(self) -> None:
		deadline = time.perf_counter() + 5.0
		publication_slot = (
			gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
		)
		lease = gf_process_supervisor.start_supervised_process_lease(
			[sys.executable, "-c", "raise SystemExit(7)"],
			cwd=ROOT,
			deadline=deadline,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
			publication_slot=publication_slot,
		)
		observation_deadline = time.perf_counter() + 2.0
		while True:
			try:
				lease.poll_health()
			except RuntimeError as error:
				self.assertIn("exited before cancellation", str(error))
				break
			if time.perf_counter() >= observation_deadline:
				self.fail("lease did not observe its early direct-child exit")
			time.sleep(0.01)

		result = lease.cancel_and_close(deadline=deadline)

		self.assertEqual(result.return_code, 7)
		self.assertFalse(result.cancelled)
		self.assertTrue(result.process_boundary_quiescent, result.notes)

	def test_lease_publication_failure_cleans_child_before_rethrow(self) -> None:
		publication_slot = (
			gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
		)
		control_error = KeyboardInterrupt("fixture publication failure")
		with mock.patch.object(
			gf_process_supervisor.SupervisedProcessLeasePublicationSlot,
			"publish",
			side_effect=control_error,
		), self.assertRaises(KeyboardInterrupt) as raised:
			gf_process_supervisor.start_supervised_process_lease(
				[sys.executable, "-c", "import time; time.sleep(30)"],
				cwd=ROOT,
				deadline=time.perf_counter() + 5.0,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				publication_slot=publication_slot,
			)

		self.assertIs(raised.exception, control_error)
		self.assertFalse(publication_slot.has_lease)

	def test_lease_cleanup_clears_owned_descendant_tree(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			temporary_root = Path(temporary_directory)
			ready_path = temporary_root / "ready"
			trigger_path = temporary_root / "trigger"
			survived_path = temporary_root / "survived"
			grandchild_code = "\n".join([
				"import time",
				"from pathlib import Path",
				f"ready = Path({str(ready_path)!r})",
				f"trigger = Path({str(trigger_path)!r})",
				f"survived = Path({str(survived_path)!r})",
				"ready.write_text('ready', encoding='utf-8')",
				"deadline = time.monotonic() + 10.0",
				"while not trigger.exists() and time.monotonic() < deadline:",
				"\ttime.sleep(0.01)",
				"if trigger.exists():",
				"\tsurvived.write_text('survived', encoding='utf-8')",
			])
			parent_code = "\n".join([
				"import subprocess, sys, time",
				(
					f"subprocess.Popen([sys.executable, '-c', {grandchild_code!r}])"
				),
				"time.sleep(30.0)",
			])
			deadline = time.perf_counter() + 5.0
			publication_slot = (
				gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
			)
			lease = gf_process_supervisor.start_supervised_process_lease(
				[sys.executable, "-c", parent_code],
				cwd=ROOT,
				deadline=deadline,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				publication_slot=publication_slot,
			)
			ready_deadline = time.perf_counter() + 2.0
			while not ready_path.exists() and time.perf_counter() < ready_deadline:
				lease.poll_health()
				time.sleep(0.01)
			self.assertTrue(ready_path.exists())

			result = lease.cancel_and_close(deadline=deadline)
			trigger_path.write_text("finish", encoding="utf-8")
			time.sleep(0.2)

			self.assertTrue(result.process_boundary_quiescent, result.notes)
			self.assertFalse(survived_path.exists())

	def test_lease_reuses_one_absolute_deadline_for_every_cleanup_stage(self) -> None:
		original_owner_factory = gf_process_supervisor._new_process_tree_owner
		observed_deadlines: list[float] = []

		def owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
			owner = original_owner_factory()
			original_terminate = owner.terminate_before_deadline
			original_confirm = owner.confirm_cleanup_after_reap_before_deadline
			original_close = owner.close_before_deadline

			def terminate(process: object, deadline: float) -> list[str]:
				observed_deadlines.append(deadline)
				return original_terminate(process, deadline)  # type: ignore[arg-type]

			def confirm(deadline: float) -> list[str]:
				observed_deadlines.append(deadline)
				return original_confirm(deadline)

			def close(deadline: float) -> list[str]:
				observed_deadlines.append(deadline)
				return original_close(deadline)

			owner.terminate_before_deadline = terminate  # type: ignore[method-assign]
			owner.confirm_cleanup_after_reap_before_deadline = confirm  # type: ignore[method-assign]
			owner.close_before_deadline = close  # type: ignore[method-assign]
			return owner

		deadline = time.perf_counter() + 5.0
		with mock.patch.object(
			gf_process_supervisor,
			"_new_process_tree_owner",
			side_effect=owner_factory,
		):
			lease, _owner, _process = self._start_local_sleeping_facade(
				deadline=deadline
			)
			result = lease.cancel_and_close(deadline=deadline)

		self.assertTrue(result.process_boundary_quiescent, result.notes)
		self.assertEqual(observed_deadlines, [deadline, deadline, deadline])
		with self.assertRaisesRegex(ValueError, "original absolute"):
			lease.cancel_and_close(deadline=deadline + 1.0)

	def test_lease_stuck_owner_close_returns_cleanup_debt_at_original_deadline(
		self,
	) -> None:
		original_owner_factory = gf_process_supervisor._new_process_tree_owner
		owner_holder: list[gf_process_supervisor._ProcessTreeOwner] = []
		original_close_holder: list[object] = []

		def owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
			owner = original_owner_factory()
			owner_holder.append(owner)
			original_close = owner.close_before_deadline
			original_close_holder.append(original_close)

			def stuck_close(deadline: float) -> list[str]:
				while not owner.is_closed():
					remaining = max(0.0, deadline - time.perf_counter())
					if remaining <= 0.0:
						break
					time.sleep(min(0.01, remaining))
				if owner.is_closed():
					return []
				owner.cleanup_failed = True
				return ["synthetic owner close reached the original deadline"]

			owner.close_before_deadline = stuck_close  # type: ignore[method-assign]
			return owner

		# 为较慢的 Windows CI 留出启动时间，注入的卡住进程仍受较短的关闭期限约束。
		deadline = time.perf_counter() + 0.5
		started = time.monotonic()
		cleanup_handle: (
			gf_process_supervisor.SupervisedBinaryCleanupHandle | None
		) = None
		try:
			with mock.patch.object(
				gf_process_supervisor,
				"_new_process_tree_owner",
				side_effect=owner_factory,
			):
				lease, _owner, _process = self._start_local_sleeping_facade(
					deadline=deadline
				)
				with self.assertRaises(
					gf_process_supervisor.SupervisedProcessCleanupError
				) as raised:
					lease.cancel_and_close(deadline=deadline)
				cleanup_handle = raised.exception.deferred_cleanup
			elapsed = time.monotonic() - started
		finally:
			if owner_holder and original_close_holder:
				original_close_holder[0](time.perf_counter() + 2.0)  # type: ignore[operator]
			if cleanup_handle is not None:
				self.assertTrue(cleanup_handle.wait(2.0))

		self.assertLess(elapsed, 0.9)
		self.assertFalse(raised.exception.owner_closed)
		self.assertIsNotNone(raised.exception.deferred_cleanup)
		self.assertTrue(raised.exception.cleanup_debt)

	def test_lease_late_but_fully_proven_cleanup_is_timeout_not_debt(self) -> None:
		class QuietLateOwner(gf_process_supervisor._ProcessTreeOwner):
			def wait_for_direct_exit(self, _process: object, _timeout: float) -> bool:
				return False

			def terminate(self, _process: object) -> list[str]:
				self._termination_succeeded = True
				return []

			def confirm_cleanup_after_reap(self) -> list[str]:
				self._cleanup_confirmation_succeeded = True
				return []

			def close_before_deadline(self, _deadline: float) -> list[str]:
				notes = self.close()
				self.deadline_late = True
				return [*notes, "synthetic late owner close"]

		owner = QuietLateOwner()
		process = mock.Mock()
		process.pid = 4321
		process.returncode = None

		def reap(*, timeout: float) -> int:
			_ = timeout
			process.returncode = 1
			return 1

		process.wait.side_effect = reap
		lease = self._local_facade(
			owner,
			process,
			started_at=90.0,
			deadline=100.0,
		)
		with mock.patch.object(
			gf_process_supervisor.time,
			"perf_counter",
			return_value=101.0,
		):
			result = lease.cancel_and_close(deadline=100.0)

		self.assertTrue(result.process_boundary_quiescent, result.notes)
		self.assertTrue(result.timed_out)
		self.assertTrue(result.cancelled)
		self.assertFalse(owner.cleanup_failed)

	def test_lease_stage_control_errors_are_rethrown_only_after_quiet_cleanup(
		self,
	) -> None:
		class QuietOwner(gf_process_supervisor._ProcessTreeOwner):
			def wait_for_direct_exit(self, _process: object, _timeout: float) -> bool:
				return False

			def terminate(self, _process: object) -> list[str]:
				self._termination_succeeded = True
				return []

			def confirm_cleanup_after_reap(self) -> list[str]:
				self._cleanup_confirmation_succeeded = True
				return []

		for phase, control_error in (
			("process_lease_before_terminate", KeyboardInterrupt("terminate")),
			("process_lease_before_reap", SystemExit("reap")),
			("process_lease_before_confirm", KeyboardInterrupt("confirm")),
			("process_lease_before_close", SystemExit("close")),
		):
			with self.subTest(phase=phase):
				owner = QuietOwner()
				process = mock.Mock()
				process.pid = 4321
				process.returncode = None

				def reap(*, timeout: float) -> int:
					_ = timeout
					process.returncode = 1
					return 1

				process.wait.side_effect = reap
				deadline = time.perf_counter() + 5.0
				lease = self._local_facade(
					owner,
					process,
					started_at=time.perf_counter(),
					deadline=deadline,
				)

				def inject(checkpoint: str) -> None:
					if checkpoint == phase:
						raise control_error

				with mock.patch.object(
					gf_process_supervisor,
					"_process_supervision_checkpoint",
					side_effect=inject,
				), self.assertRaises(type(control_error)) as raised:
					lease.cancel_and_close(deadline=deadline)
				self.assertIs(raised.exception, control_error)
				self.assertTrue(owner.is_closed())
				self.assertTrue(owner.close_succeeded())
				self.assertIsNotNone(process.returncode)

	def test_lease_control_error_with_unproved_close_becomes_cleanup_debt(self) -> None:
		class UnclosedOwner(gf_process_supervisor._ProcessTreeOwner):
			allow_close = False

			def wait_for_direct_exit(self, _process: object, _timeout: float) -> bool:
				return False

			def terminate(self, _process: object) -> list[str]:
				self._termination_succeeded = True
				return []

			def confirm_cleanup_after_reap(self) -> list[str]:
				self._cleanup_confirmation_succeeded = True
				return []

			def close_before_deadline(self, _deadline: float) -> list[str]:
				if self.allow_close:
					return self.close()
				self.cleanup_failed = True
				return ["synthetic unproved close"]

			def wait_for_close_completion(self, _timeout: float | None) -> bool:
				return False

		owner = UnclosedOwner()
		process = mock.Mock()
		process.pid = 4321
		process.returncode = None
		process.wait.side_effect = lambda **_kwargs: setattr(process, "returncode", 1) or 1
		deadline = time.perf_counter() + 5.0
		lease = self._local_facade(
			owner,
			process,
			started_at=time.perf_counter(),
			deadline=deadline,
		)
		control_error = KeyboardInterrupt("fixture control interruption")

		def inject(checkpoint: str) -> None:
			if checkpoint == "process_lease_before_close":
				raise control_error

		with mock.patch.object(
			gf_process_supervisor,
			"_process_supervision_checkpoint",
			side_effect=inject,
		), self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			lease.cancel_and_close(deadline=deadline)

		self.assertIs(raised.exception.original_error, control_error)
		self.assertIs(raised.exception.__cause__, control_error)
		self.assertFalse(raised.exception.owner_closed)
		self.assertIsNotNone(raised.exception.deferred_cleanup)
		owner.allow_close = True
		assert raised.exception.deferred_cleanup is not None
		self.assertTrue(raised.exception.deferred_cleanup.wait(2.0))

	def test_lease_later_control_error_supersedes_earlier_ordinary_cleanup_error(
		self,
	) -> None:
		ordinary_error = RuntimeError("fixture ordinary terminate failure")
		control_error = KeyboardInterrupt("fixture later close interruption")

		class QuietCloseOwner(gf_process_supervisor._ProcessTreeOwner):
			def wait_for_direct_exit(self, _process: object, _timeout: float) -> bool:
				return False

			def terminate(self, _process: object) -> list[str]:
				raise ordinary_error

			def close_before_deadline(self, _deadline: float) -> list[str]:
				self.close()
				raise control_error

			def close_terminates_tree(self) -> bool:
				return True

		owner = QuietCloseOwner()
		process = mock.Mock()
		process.pid = 4321
		process.returncode = None
		process.stdout = None
		process.stderr = None

		def reap(*, timeout: float) -> int:
			_ = timeout
			process.returncode = 1
			return 1

		process.wait.side_effect = reap
		deadline = time.perf_counter() + 5.0
		lease = self._local_facade(
			owner,
			process,
			started_at=time.perf_counter(),
			deadline=deadline,
		)
		with self.assertRaises(KeyboardInterrupt) as raised:
			lease.cancel_and_close(deadline=deadline)

		self.assertIs(raised.exception, control_error)
		self.assertIsNotNone(process.returncode)
		with self.assertRaises(KeyboardInterrupt) as repeated:
			lease.cancel_and_close(deadline=deadline)
		self.assertIs(repeated.exception, control_error)

	def test_deferred_cleanup_later_control_supersedes_worker_launch_error(
		self,
	) -> None:
		ordinary_error = RuntimeError("fixture worker launch failure")
		control_error = SystemExit("fixture deferred close interruption")

		class QuietCloseOwner(gf_process_supervisor._ProcessTreeOwner):
			def terminate(self, _process: object) -> list[str]:
				self._termination_succeeded = True
				return []

			def close_before_deadline(self, _deadline: float) -> list[str]:
				self.close()
				raise control_error

			def close_terminates_tree(self) -> bool:
				return True

		owner = QuietCloseOwner()
		process = mock.Mock()
		process.pid = 8765
		process.returncode = None
		process.stdout = None
		process.stderr = None
		process.wait.side_effect = (
			lambda **_kwargs: setattr(process, "returncode", 1) or 1
		)
		operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
			owner,
			process,
			owner_closed=False,
			process_tree_empty=False,
			direct_reaped=False,
			cleanup_confirmation_complete=False,
			notes=(),
		)
		operation._worker_launch_failed = True
		operation._record_pending_error("worker launch", ordinary_error)

		with self.assertRaises(SystemExit) as raised:
			operation.wait(2.0)

		self.assertIs(raised.exception, control_error)
		self.assertTrue(operation.snapshot().cleanup_complete)

	def test_deferred_lease_cleanup_reaps_after_kill_on_close_proof(self) -> None:
		class DeferredCloseOwner(gf_process_supervisor._ProcessTreeOwner):
			def terminate_before_deadline(
				self,
				_process: object,
				_deadline: float,
			) -> list[str]:
				return []

			def wait_for_close_completion(self, _timeout: float | None) -> bool:
				self._closed = True
				self._close_succeeded = True
				return True

			def close_terminates_tree(self) -> bool:
				return True

		owner = DeferredCloseOwner()
		process = mock.Mock()
		process.pid = 4321
		process.returncode = None

		def reap(*, timeout: float) -> int:
			_ = timeout
			process.returncode = 1
			return 1

		process.wait.side_effect = reap
		operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
			owner,
			process,
			owner_closed=False,
			process_tree_empty=False,
			direct_reaped=False,
			cleanup_confirmation_complete=False,
			notes=("fixture original deadline debt",),
		)
		operation.launch()
		handle = gf_process_supervisor.SupervisedBinaryCleanupHandle(operation)

		self.assertTrue(handle.wait(2.0))
		status = handle.snapshot()
		self.assertTrue(status.complete)
		self.assertTrue(status.cleanup_complete, status.notes)
		self.assertTrue(status.owner_closed)
		self.assertTrue(status.process_tree_empty)
		self.assertIsNotNone(process.returncode)

	def test_deferred_lease_constructor_does_not_call_hostile_owner_proof(self) -> None:
		class HostileConstructionOwner(gf_process_supervisor._ProcessTreeOwner):
			def __init__(self) -> None:
				super().__init__()
				self.constructing_operation = True

			def is_closed(self) -> bool:
				if self.constructing_operation:
					raise KeyboardInterrupt("fixture hostile construction proof")
				return super().is_closed()

			def terminate_before_deadline(
				self,
				_process: object,
				_deadline: float,
			) -> list[str]:
				return []

			def wait_for_close_completion(self, _timeout: float | None) -> bool:
				self._closed = True
				self._close_succeeded = True
				return True

			def close_terminates_tree(self) -> bool:
				return True

		owner = HostileConstructionOwner()
		process = mock.Mock()
		process.pid = 4321
		process.returncode = None
		process.wait.side_effect = lambda **_kwargs: setattr(process, "returncode", 1) or 1
		with mock.patch.object(
			gf_process_supervisor._LeaseDeferredCleanupOperation,
			"_launch_worker",
			return_value=None,
		):
			operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
				owner,
				process,
				owner_closed=False,
				process_tree_empty=False,
				direct_reaped=False,
				cleanup_confirmation_complete=False,
				notes=("fixture retained authority",),
			)
		owner.constructing_operation = False
		operation._worker_main()

		status = operation.snapshot()
		self.assertTrue(status.cleanup_complete, status.notes)
		self.assertTrue(status.owner_closed)
		self.assertTrue(status.process_tree_empty)

	def test_deferred_lease_double_worker_start_failure_is_cleaned_by_wait(self) -> None:
		owner = gf_process_supervisor._new_process_tree_owner()
		process = owner.start_lease(
			[sys.executable, "-c", "import time; time.sleep(30)"],
			cwd=ROOT,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
		)
		owner.close_before_deadline(time.perf_counter() + 2.0)
		with mock.patch.object(
			threading.Thread,
			"start",
			side_effect=(RuntimeError("first start"), RuntimeError("second start")),
		):
			operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
				owner,
				process,
				owner_closed=owner.is_closed(),
				process_tree_empty=False,
				direct_reaped=False,
				cleanup_confirmation_complete=False,
				notes=("fixture original cleanup debt",),
			)
			operation.launch()
		handle = gf_process_supervisor.SupervisedBinaryCleanupHandle(operation)

		try:
			with self.assertRaisesRegex(RuntimeError, "first start"):
				handle.wait(5.0)
			status = handle.snapshot()
			self.assertTrue(status.cleanup_complete, status.notes)
			self.assertTrue(status.owner_closed)
			self.assertTrue(status.process_tree_empty)
			self.assertIsNotNone(process.returncode)
			self.assertTrue(any("worker launch failed" in note for note in status.notes))
		finally:
			if process.returncode is None:
				process.kill()
				process.wait(timeout=2.0)

	def test_deferred_lease_worker_is_retained_non_daemon_until_quiet(self) -> None:
		release_close = threading.Event()

		class BlockingDeferredOwner(gf_process_supervisor._ProcessTreeOwner):
			def terminate_before_deadline(
				self,
				_process: object,
				_deadline: float,
			) -> list[str]:
				self._termination_succeeded = True
				return []

			def wait_for_close_completion(self, timeout: float | None) -> bool:
				release_close.wait(timeout)
				if release_close.is_set():
					self._closed = True
					self._close_succeeded = True
				return self._closed

			def confirm_cleanup_after_reap_before_deadline(
				self,
				_deadline: float,
			) -> list[str]:
				self._cleanup_confirmation_succeeded = True
				return []

		owner = BlockingDeferredOwner()
		process = mock.Mock()
		process.pid = 4321
		process.returncode = None
		process.wait.side_effect = lambda **_kwargs: setattr(process, "returncode", 1) or 1
		operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
			owner,
			process,
			owner_closed=False,
			process_tree_empty=False,
			direct_reaped=False,
			cleanup_confirmation_complete=False,
			notes=("fixture retained worker",),
		)
		operation.launch()
		handle = gf_process_supervisor.SupervisedBinaryCleanupHandle(operation)
		try:
			workers = [
				thread
				for thread in threading.enumerate()
				if thread.name == "gf-process-lease-deferred-cleanup"
			]
			self.assertTrue(workers)
			self.assertTrue(all(not thread.daemon for thread in workers))
		finally:
			release_close.set()
		self.assertTrue(handle.wait(2.0))
		self.assertTrue(handle.snapshot().cleanup_complete)

	def test_deferred_lease_cleanup_retries_until_a_later_attempt_is_quiet(self) -> None:
		class TransientOwner(gf_process_supervisor._ProcessTreeOwner):
			def __init__(self) -> None:
				super().__init__()
				self.terminate_calls = 0

			def terminate_before_deadline(
				self,
				_process: object,
				_deadline: float,
			) -> list[str]:
				self.terminate_calls += 1
				if self.terminate_calls == 1:
					raise OSError("fixture first termination failure")
				self._termination_succeeded = True
				return []

			def confirm_cleanup_after_reap_before_deadline(
				self,
				_deadline: float,
			) -> list[str]:
				self._cleanup_confirmation_succeeded = True
				return []

		owner = TransientOwner()
		process = mock.Mock()
		process.pid = 4321
		process.returncode = None
		process.wait.side_effect = (
			lambda **_kwargs: setattr(process, "returncode", 1) or 1
		)
		with mock.patch.object(
			gf_process_supervisor._LeaseDeferredCleanupOperation,
			"_launch_worker",
			return_value=None,
		):
			operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
				owner,
				process,
				owner_closed=False,
				process_tree_empty=False,
				direct_reaped=False,
				cleanup_confirmation_complete=False,
				notes=("fixture retained cleanup",),
			)
		operation._worker_main()

		status = operation.snapshot()
		self.assertGreaterEqual(owner.terminate_calls, 2)
		self.assertTrue(status.complete)
		self.assertTrue(status.cleanup_complete, status.notes)
		self.assertTrue(status.process_tree_empty)
		self.assertIsNotNone(process.returncode)

	def test_lease_launch_interruption_abandons_and_quiets_real_child(self) -> None:
		original_launch = gf_process_supervisor._BinarySpawnOperation.launch
		control_error = KeyboardInterrupt("fixture interruption after worker launch")
		started_at = time.perf_counter()
		deadline = started_at + 5.0

		def launch_then_interrupt(
			operation: gf_process_supervisor._BinarySpawnOperation,
		) -> None:
			original_launch(operation)
			raise control_error

		with mock.patch.object(
			gf_process_supervisor._BinarySpawnOperation,
			"launch",
			side_effect=launch_then_interrupt,
			autospec=True,
		), self.assertRaises(KeyboardInterrupt) as raised:
			gf_process_supervisor._start_local_supervised_process_lease(
				[sys.executable, "-c", "import time; time.sleep(30)"],
				cwd=ROOT,
				deadline=deadline,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				publication_slot=(
					gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
				),
				started_at=started_at,
			)

		self.assertIs(raised.exception, control_error)

	def test_deferred_sync_cleanup_rethrows_control_only_after_real_child_is_quiet(
		self,
	) -> None:
		owner = gf_process_supervisor._new_process_tree_owner()
		process = owner.start_lease(
			[sys.executable, "-c", "import time; time.sleep(30)"],
			cwd=ROOT,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
		)
		owner.close_before_deadline(time.perf_counter() + 2.0)
		control_error = KeyboardInterrupt("fixture deferred termination interruption")
		original_terminate = owner.terminate_before_deadline

		def terminate_then_interrupt(
			process_to_stop: object,
			deadline: float,
		) -> list[str]:
			original_terminate(process_to_stop, deadline)  # type: ignore[arg-type]
			raise control_error

		owner.terminate_before_deadline = terminate_then_interrupt  # type: ignore[method-assign]
		with mock.patch.object(
			gf_process_supervisor._LeaseDeferredCleanupOperation,
			"_launch_worker",
			return_value=None,
		):
			operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
				owner,
				process,
				owner_closed=owner.is_closed(),
				process_tree_empty=False,
				direct_reaped=False,
				cleanup_confirmation_complete=False,
				notes=("fixture original cleanup debt",),
			)
		operation._worker_launch_failed = True
		handle = gf_process_supervisor.SupervisedBinaryCleanupHandle(operation)

		try:
			with self.assertRaises(KeyboardInterrupt) as raised:
				handle.wait(5.0)
			self.assertIs(raised.exception, control_error)
			status = handle.snapshot()
			self.assertTrue(status.cleanup_complete, status.notes)
			self.assertIsNotNone(process.returncode)
		finally:
			if process.returncode is None:
				process.kill()
				process.wait(timeout=2.0)

	def test_lease_spawn_timeout_retains_worker_authority_until_cleanup(self) -> None:
		original_owner_factory = gf_process_supervisor._new_process_tree_owner
		allow_spawn = threading.Event()

		def owner_factory() -> gf_process_supervisor._ProcessTreeOwner:
			owner = original_owner_factory()
			original_start = owner.start_lease

			def blocked_start(*args: object, **kwargs: object) -> object:
				allow_spawn.wait(2.0)
				return original_start(*args, **kwargs)

			owner.start_lease = blocked_start  # type: ignore[method-assign]
			return owner

		deadline = time.perf_counter() + 0.1
		started_at = time.perf_counter()
		started = time.monotonic()
		with mock.patch.object(
			gf_process_supervisor,
			"_new_process_tree_owner",
			side_effect=owner_factory,
		), self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gf_process_supervisor._start_local_supervised_process_lease(
				[sys.executable, "-c", "import time; time.sleep(30)"],
				cwd=ROOT,
				deadline=deadline,
				environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
				publication_slot=(
					gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
				),
				started_at=started_at,
			)
		elapsed = time.monotonic() - started
		self.assertLess(elapsed, 0.5)
		self.assertIsNotNone(raised.exception.deferred_cleanup)
		spawn_workers = [
			thread
			for thread in threading.enumerate()
			if thread.name == "gf-binary-process-spawn"
		]
		self.assertTrue(spawn_workers)
		self.assertTrue(all(not thread.daemon for thread in spawn_workers))
		allow_spawn.set()
		self.assertTrue(raised.exception.deferred_cleanup.wait(3.0))
		status = raised.exception.deferred_cleanup.snapshot()
		self.assertTrue(status.cleanup_complete, status.notes)

	def test_deferred_sync_handoff_interrupt_never_runs_cleanup_twice(self) -> None:
		for phase in (
			"deferred_lease_sync_authority_released",
			"deferred_lease_sync_worker_launched",
		):
			with self.subTest(phase=phase):
				control_error = KeyboardInterrupt(f"fixture interruption at {phase}")

				class CountingOwner(gf_process_supervisor._ProcessTreeOwner):
					def __init__(self) -> None:
						super().__init__()
						self.terminate_calls = 0
						self.close_calls = 0

					def terminate(self, _process: object) -> list[str]:
						self.terminate_calls += 1
						self._termination_succeeded = True
						return []

					def confirm_cleanup_after_reap(self) -> list[str]:
						self._cleanup_confirmation_succeeded = True
						return []

					def close_before_deadline(self, _deadline: float) -> list[str]:
						self.close_calls += 1
						return self.close()

				owner = CountingOwner()
				process = mock.Mock()
				process.pid = 2468
				process.returncode = None
				process.stdout = None
				process.stderr = None
				process.wait.side_effect = (
					lambda **_kwargs: setattr(process, "returncode", 1) or 1
				)
				operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
					owner,
					process,
					owner_closed=False,
					process_tree_empty=False,
					direct_reaped=False,
					cleanup_confirmation_complete=False,
					notes=(),
				)
				operation._worker_launch_failed = True
				injected = False

				def inject(checkpoint: str) -> None:
					nonlocal injected
					if checkpoint == phase and not injected:
						injected = True
						raise control_error

				with mock.patch.object(
					gf_process_supervisor,
					"_process_supervision_checkpoint",
					side_effect=inject,
				), self.assertRaises(KeyboardInterrupt) as raised:
					operation.wait(0.0)

				self.assertIs(raised.exception, control_error)
				self.assertTrue(operation.snapshot().cleanup_complete)
				self.assertEqual(owner.terminate_calls, 1)
				self.assertEqual(owner.close_calls, 1)

	def test_deferred_launch_commit_interruption_quiets_real_child_before_rethrow(
		self,
	) -> None:
		owner = gf_process_supervisor._new_process_tree_owner()
		process = owner.start_lease(
			[sys.executable, "-c", "import time; time.sleep(30)"],
			cwd=ROOT,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
		)
		control_error = SystemExit("fixture deferred launch commit interruption")
		operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
			owner,
			process,
			owner_closed=False,
			process_tree_empty=False,
			direct_reaped=False,
			cleanup_confirmation_complete=False,
			notes=(),
		)

		def inject(checkpoint: str) -> None:
			if checkpoint == "deferred_lease_launch_committed":
				raise control_error

		try:
			with mock.patch.object(
				gf_process_supervisor,
				"_process_supervision_checkpoint",
				side_effect=inject,
			):
				operation.launch()
			with self.assertRaises(SystemExit) as raised:
				operation.wait(5.0)
			self.assertIs(raised.exception, control_error)
			self.assertTrue(operation.snapshot().cleanup_complete)
			self.assertIsNotNone(process.returncode)
		finally:
			if process.returncode is None:
				process.kill()
				process.wait(timeout=2.0)

	def test_deferred_worker_wait_retains_control_until_worker_is_quiet(self) -> None:
		close_entered = threading.Event()
		release_close = threading.Event()
		control_error = KeyboardInterrupt("fixture worker completion wait interruption")

		class BlockingOwner(gf_process_supervisor._ProcessTreeOwner):
			def terminate(self, _process: object) -> list[str]:
				self._termination_succeeded = True
				return []

			def confirm_cleanup_after_reap(self) -> list[str]:
				self._cleanup_confirmation_succeeded = True
				return []

			def close_before_deadline(self, _deadline: float) -> list[str]:
				close_entered.set()
				release_close.wait(2.0)
				return self.close()

		owner = BlockingOwner()
		process = mock.Mock()
		process.pid = 9753
		process.returncode = None
		process.stdout = None
		process.stderr = None
		process.wait.side_effect = (
			lambda **_kwargs: setattr(process, "returncode", 1) or 1
		)
		operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
			owner,
			process,
			owner_closed=False,
			process_tree_empty=False,
			direct_reaped=False,
			cleanup_confirmation_complete=False,
			notes=(),
		)
		operation.launch()
		self.assertTrue(close_entered.wait(1.0))
		original_wait = operation._finished.wait
		wait_calls = 0

		def interrupted_wait(timeout: float | None = None) -> bool:
			nonlocal wait_calls
			wait_calls += 1
			if wait_calls == 1:
				raise control_error
			return original_wait(timeout)

		release_timer = threading.Timer(0.05, release_close.set)
		release_timer.start()
		with mock.patch.object(
			operation._finished,
			"wait",
			side_effect=interrupted_wait,
		), self.assertRaises(KeyboardInterrupt) as raised:
			operation.wait(2.0)
		release_timer.join()

		self.assertIs(raised.exception, control_error)
		self.assertTrue(operation.snapshot().cleanup_complete)

	def test_lease_spawn_checkpoint_error_cleans_published_child_before_rethrow(
		self,
	) -> None:
		for phase in (
			"process_lease_spawn_published",
			"process_lease_before_claim_ack",
			"process_lease_publication_committed",
			"process_lease_claim_ack_committed",
		):
			with self.subTest(phase=phase):
				control_error = KeyboardInterrupt(
					f"fixture process lease interruption at {phase}"
				)

				def inject(checkpoint: str) -> None:
					if checkpoint == phase:
						raise control_error

				with mock.patch.object(
					gf_process_supervisor,
					"_process_supervision_checkpoint",
					side_effect=inject,
				), self.assertRaises(KeyboardInterrupt) as raised:
					gf_process_supervisor.start_supervised_process_lease(
						[sys.executable, "-c", "import time; time.sleep(30)"],
						cwd=ROOT,
						deadline=time.perf_counter() + 5.0,
						environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
						publication_slot=(
							gf_process_supervisor.SupervisedProcessLeasePublicationSlot()
						),
					)
				self.assertIs(raised.exception, control_error)


class DependencyBoundaryLexicalTests(unittest.TestCase):
	def test_dependency_audits_distinguish_code_from_comments_and_string_examples(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			kernel = root / "addons/gf/kernel"
			standard = root / "addons/gf/standard"
			extensions = root / "addons/gf/extensions"
			paths = [kernel / "fixture.gd", standard / "fixture.gd", extensions / "alpha/fixture.gd"]
			for path in paths:
				path.parent.mkdir(parents=True, exist_ok=True)
				path.write_text(
					'# Downstream Gf.call() gf.beta res://addons/gf/extensions/beta/runtime.gd\n'
					'const EXAMPLE = "Downstream Gf.call()"\n'
					'const REFLECTION_EXAMPLE = "object.call(\\\"Downstream\\\")"\n'
					'const CALLABLE_EXAMPLE = "Callable(object, \\\"Downstream\\\")"\n'
					'Callable(resolve_object("Downstream", {"items": [1, 2]}), "safe")\n'
					'Callable(existing_callable)\nconsume("Downstream")\n'
					"const BLOCK = '''Downstream\nGf.call()\n'''\n"
					'const ESCAPED = "quote: \\" Downstream Gf.call()"\n',
					encoding="utf-8",
				)
			class_roots = {"Downstream": "addons/gf/extensions/beta/runtime.gd"}
			with mock.patch.multiple(
				gf_maintenance, ROOT=root, GF_KERNEL_ROOT=kernel,
				GF_STANDARD_ROOT=standard, GF_EXTENSIONS_ROOT=extensions,
			):
				def audit() -> list[list[dict[str, object]]]:
					return [
						gf_maintenance.audit_kernel_dependency_boundary({}, class_roots, ["gf.beta"]),
						gf_maintenance.audit_standard_dependency_boundary(class_roots, ["gf.beta"]),
						gf_maintenance.audit_bundled_extension_dependency_boundary(
							class_roots, {"alpha": "gf.alpha", "beta": "gf.beta"}, ["gf.alpha", "gf.beta"],
						),
					]

				self.assertEqual(audit(), [[], [], []])
				for path in paths:
					path.write_text("var value: Downstream\n", encoding="utf-8")
				with paths[-1].open("a", encoding="utf-8") as extension_file:
					extension_file.write("Gf .call()\n")
				self.assertEqual(
					[[issue["kind"] for issue in issues] for issues in audit()],
					[
						["kernel_references_downstream_class"],
						["standard_references_extension_class"],
						["extension_references_other_extension_class", "extension_uses_global_facade"],
					],
				)
				for reflected_source in (
					'ClassDB.instantiate("Downstream")\n',
					'Callable(resolve_object({"items": [1, 2]}, "a,b"), &"Downstream")\n',
				):
					for path in paths:
						path.write_text(reflected_source, encoding="utf-8")
					self.assertEqual(
						[[issue["kind"] for issue in issues] for issues in audit()],
						[
							["kernel_references_downstream_class"],
							["standard_references_extension_class"],
							["extension_references_other_extension_class"],
						],
					)
				for path in paths:
					path.write_text(
						'const PATH = "res://addons/gf/extensions/beta/runtime.gd"\n'
						'const ID = &"gf.beta"\n',
						encoding="utf-8",
					)
				self.assertEqual(
					[[issue["kind"] for issue in issues] for issues in audit()],
					[
						["kernel_references_extension_path", "kernel_references_extension_id"],
						["standard_references_extension_path", "standard_references_extension_id"],
						["extension_references_other_extension_path", "extension_references_other_extension_id"],
					],
				)


class CorePluginBootstrapSmokeTests(unittest.TestCase):
	@staticmethod
	def _refresh_result_payload() -> dict[str, object]:
		return {
			"schema_version": 1,
			"request_count": 100,
			"accepted_requests": 100,
			"context_replaced": True,
			"old_context_revoked": True,
			"report": {
				"status": "applied", "generation": 100, "issues": [], "issues_diagnostics": {},
				"previous_status": "applied",
				"settings": {"gf/extensions/selection_mode": "explicit"},
				"installed_settings": {"gf/extensions/selection_mode": "explicit"},
			},
		}

	def test_refresh_smoke_accepts_one_complete_actual_apply_report(self) -> None:
		issues: list[dict[str, object]] = []
		gf_maintenance.validate_core_plugin_refresh_smoke_output(
			"Godot startup\nGF_CORE_PLUGIN_REFRESH_RESULT " + json.dumps(self._refresh_result_payload()) + "\n",
			issues,
		)
		self.assertEqual(issues, [])

	def test_refresh_smoke_rejects_missing_duplicate_malformed_or_ambiguous_result(self) -> None:
		payload = json.dumps(self._refresh_result_payload())
		marker = "GF_CORE_PLUGIN_REFRESH_RESULT "
		valid_line = marker + payload
		cases = {
			"missing": "[GF Framework] 已刷新 GF 编辑器贡献记录（generation=100）。",
			"duplicate": valid_line + "\n" + valid_line,
			"duplicate_malformed": valid_line + "\nGF_CORE_PLUGIN_REFRESH_RESULT",
			"embedded": "warning: " + valid_line,
			"invalid_json": marker + "{",
			"trailing_json": valid_line + " {}",
			"duplicate_key": marker + payload.replace('"generation": 100', '"generation": 99, "generation": 100'),
			"nonfinite": marker + payload.replace('"generation": 100', '"generation": NaN'),
			"oversized": marker + (" " * 16_385) + payload,
		}
		for name, log_text in cases.items():
			with self.subTest(case=name):
				issues: list[dict[str, object]] = []
				gf_maintenance.validate_core_plugin_refresh_smoke_output(log_text, issues)
				self.assertEqual([item["kind"] for item in issues], ["core_plugin_bootstrap_smoke_refresh_result_invalid"])

	def test_refresh_smoke_rejects_incomplete_or_wrong_typed_actual_result(self) -> None:
		cases = [
			("schema_version", True), ("request_count", 100.0), ("accepted_requests", 99),
			("context_replaced", 1), ("old_context_revoked", False), ("report", []),
			("report.status", "pending"), ("report.status", "partial"), ("report.status", "failed"),
			("report.generation", 99), ("report.generation", 100.0), ("report.generation", True),
			("report.previous_status", "failed"), ("report.issues", ["registration_failed"]),
			("report.issues_diagnostics", []), ("report.issues_diagnostics", {"0": {"id": "stale"}}),
			("report.settings", []), ("report.installed_settings", {}),
		]
		for field_name, value in cases:
			with self.subTest(field=field_name, value=value):
				payload = self._refresh_result_payload()
				if field_name.startswith("report."):
					payload["report"][field_name.split(".")[1]] = value
				else:
					payload[field_name] = value
				issues: list[dict[str, object]] = []
				gf_maintenance.validate_core_plugin_refresh_smoke_output("GF_CORE_PLUGIN_REFRESH_RESULT " + json.dumps(payload), issues)
				self.assertEqual(len(issues), 1)
		missing_field = self._refresh_result_payload()
		missing_field.pop("schema_version")
		extra_field = self._refresh_result_payload()
		extra_field["unexpected"] = True
		missing_report_field = self._refresh_result_payload()
		missing_report_field["report"].pop("installed_settings")
		extra_report_field = self._refresh_result_payload()
		extra_report_field["report"]["unexpected"] = True
		for payload in [missing_field, extra_field, missing_report_field, extra_report_field]:
			issues = []
			gf_maintenance.validate_core_plugin_refresh_smoke_output("GF_CORE_PLUGIN_REFRESH_RESULT " + json.dumps(payload), issues)
			self.assertEqual(len(issues), 1)
		payload = self._refresh_result_payload()
		payload["report"]["settings"] = {"enabled": True}
		payload["report"]["installed_settings"] = {"enabled": 1}
		issues = []
		gf_maintenance.validate_core_plugin_refresh_smoke_output("GF_CORE_PLUGIN_REFRESH_RESULT " + json.dumps(payload), issues)
		self.assertEqual(len(issues), 1, "JSON bool and integer settings must not compare as the same installed identity.")

	def test_refresh_scenario_rejects_old_print_only_even_with_zero_exit_code(self) -> None:
		issues: list[dict[str, object]] = []
		old_marker = "[GF Framework] 已刷新 GF 编辑器贡献记录（generation=100）。"
		completed = subprocess.CompletedProcess(["godot"], 0, stdout="GF_CORE_PLUGIN_REFRESH_RESULT " + json.dumps(self._refresh_result_payload()), stderr="")
		with tempfile.TemporaryDirectory() as temp_dir, mock.patch.object(
			gf_maintenance, "prepare_core_plugin_bootstrap_smoke_project",
		), mock.patch.object(
			gf_maintenance, "make_core_plugin_bootstrap_smoke_environment", return_value={},
		), mock.patch.object(
			gf_maintenance, "make_core_plugin_bootstrap_smoke_command", return_value=["godot"],
		), mock.patch.object(
			gf_maintenance, "_run_maintenance_subprocess_with_frozen_environment", return_value=completed,
		), mock.patch.object(gf_maintenance, "read_text_file", return_value=old_marker):
			result = gf_maintenance.run_core_plugin_bootstrap_smoke_scenario(
				Path(temp_dir), "refresh_request_burst", issues, base_environment={},
			)
		self.assertFalse(result["ok"])
		self.assertEqual([item["kind"] for item in issues], ["core_plugin_bootstrap_smoke_refresh_result_invalid"])

	def test_translation_preview_smoke_uses_a_real_display_on_linux(self) -> None:
		environment = {"PATH": "frozen-core-path"}
		with mock.patch.object(
			gf_maintenance.sys,
			"platform",
			"linux",
		), mock.patch.object(
			gf_maintenance,
			"resolve_godot_executable",
			return_value="/opt/godot",
		) as resolve_godot, mock.patch.object(
			gf_maintenance,
			"resolve_frozen_executable",
			return_value="/usr/bin/xvfb-run",
		) as resolve_wrapper:
			command = gf_maintenance.make_core_plugin_bootstrap_smoke_command(
				Path("/tmp/project"),
				Path("/tmp/godot.log"),
				"resource_preview_translation",
				environment=environment,
			)

		self.assertEqual(command[0], "/usr/bin/xvfb-run")
		self.assertIn("/opt/godot", command)
		self.assertIn("--display-driver", command)
		self.assertIn("x11", command)
		self.assertNotIn("--headless", command)
		resolve_godot.assert_called_once_with(
			environment=environment,
			cwd=ROOT,
		)
		resolve_wrapper.assert_called_once_with(
			"xvfb-run",
			environment=environment,
			cwd=ROOT,
			platform_name="posix",
		)
		self.assertIs(resolve_wrapper.call_args.kwargs["environment"], environment)

	def test_translation_preview_smoke_uses_resolved_godot_on_desktop_platforms(self) -> None:
		environment = {"PATH": "frozen-core-path"}
		for platform_name in ("darwin", "win32"):
			with self.subTest(platform=platform_name), mock.patch.object(
				gf_maintenance.sys,
				"platform",
				platform_name,
			), mock.patch.object(
				gf_maintenance,
				"resolve_godot_executable",
				return_value="/opt/godot",
			), mock.patch.object(
				gf_maintenance,
				"resolve_frozen_executable",
			) as wrapper_resolver:
				command = gf_maintenance.make_core_plugin_bootstrap_smoke_command(
					Path("/tmp/project"),
					Path("/tmp/godot.log"),
					"resource_preview_translation",
					environment=environment,
				)

			self.assertEqual(command[0], "/opt/godot")
			self.assertIn("--editor", command)
			self.assertNotIn("--headless", command)
			wrapper_resolver.assert_not_called()

	def test_translation_preview_smoke_fails_closed_without_xvfb(self) -> None:
		environment = {"PATH": "frozen-core-path"}
		with mock.patch.object(
			gf_maintenance.sys,
			"platform",
			"linux",
		), mock.patch.object(
			gf_maintenance,
			"resolve_godot_executable",
			return_value="/opt/godot",
		), mock.patch.object(
			gf_maintenance,
			"resolve_frozen_executable",
			side_effect=gf_maintenance.ExecutableResolutionError(
				"fixture unresolved wrapper"
			),
		):
			with self.assertRaises(
				gf_maintenance.CorePluginBootstrapDisplayDependencyError
			) as raised:
				gf_maintenance.make_core_plugin_bootstrap_smoke_command(
					Path("/tmp/project"),
					Path("/tmp/godot.log"),
					"resource_preview_translation",
					environment=environment,
				)
		self.assertIsInstance(
			raised.exception.__cause__,
			gf_maintenance.ExecutableResolutionError,
		)

	def test_translation_preview_smoke_reports_missing_display_dependency(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_maintenance,
			"prepare_core_plugin_bootstrap_smoke_project",
		), mock.patch.object(
			gf_maintenance,
			"make_core_plugin_bootstrap_smoke_command",
			side_effect=gf_maintenance.CorePluginBootstrapDisplayDependencyError(
				"xvfb-run missing"
			),
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			side_effect=AssertionError(
				"an unresolved wrapper must fail before supervisor dispatch"
			),
		) as supervisor:
			issues: list[dict[str, object]] = []
			result = gf_maintenance.run_core_plugin_bootstrap_smoke_scenario(
				Path(temporary_directory),
				"resource_preview_translation",
				issues,
				base_environment={"PATH": "frozen-core-path"},
			)

		self.assertFalse(result["ok"])
		self.assertEqual(
			[item["kind"] for item in issues],
			["core_plugin_bootstrap_smoke_display_dependency_missing"],
		)
		self.assertIn("display dependency", str(issues[0]["message"]))
		supervisor.assert_not_called()

	def test_translation_preview_smoke_reports_ambiguous_environment_names(
		self,
	) -> None:
		ambiguity = gf_executable_resolution.EnvironmentNameAmbiguityError(
			"Frozen Windows environment contains ambiguous APPDATA entries."
		)
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_maintenance,
			"prepare_core_plugin_bootstrap_smoke_project",
		), mock.patch.object(
			gf_maintenance,
			"make_core_plugin_bootstrap_smoke_environment",
			side_effect=ambiguity,
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			side_effect=AssertionError(
				"an ambiguous environment must fail before supervisor dispatch"
			),
		) as supervisor:
			issues: list[dict[str, object]] = []
			result = gf_maintenance.run_core_plugin_bootstrap_smoke_scenario(
				Path(temporary_directory),
				"resource_preview_translation",
				issues,
				base_environment={"APPDATA": "a", "AppData": "b"},
			)

		self.assertFalse(result["ok"])
		self.assertEqual(
			[item["kind"] for item in issues],
			["core_plugin_bootstrap_smoke_environment_invalid"],
		)
		self.assertNotEqual(
			issues[0]["kind"],
			"core_plugin_bootstrap_smoke_godot_missing",
		)
		supervisor.assert_not_called()

	def test_translation_preview_smoke_binds_posix_path_to_dispatch_cwd(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			execution_root = fixture_root / "execution"
			ambient_root = fixture_root / "ambient"
			execution_root.mkdir()
			ambient_root.mkdir()
			scenarios = (
				(
					"relative",
					"relative-bin",
					execution_root / "relative-bin" / "xvfb-run",
					ambient_root / "relative-bin" / "xvfb-run",
				),
				(
					"empty",
					":fallback-bin",
					execution_root / "xvfb-run",
					ambient_root / "xvfb-run",
				),
			)
			for _name, _path_value, execution_wrapper, ambient_wrapper in scenarios:
				for wrapper in (execution_wrapper, ambient_wrapper):
					wrapper.parent.mkdir(parents=True, exist_ok=True)
					wrapper.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
					wrapper.chmod(0o755)

			original_cwd = Path.cwd()
			try:
				os.chdir(ambient_root)
				for name, path_value, execution_wrapper, ambient_wrapper in scenarios:
					with self.subTest(path_entry=name), mock.patch.object(
						gf_maintenance,
						"ROOT",
						execution_root,
					), mock.patch.object(
						gf_maintenance.sys,
						"platform",
						"linux",
					), mock.patch.object(
						gf_maintenance,
						"resolve_godot_executable",
						return_value=str(execution_root / "godot"),
					):
						command = gf_maintenance.make_core_plugin_bootstrap_smoke_command(
							execution_root / "project",
							execution_root / "godot.log",
							"resource_preview_translation",
							environment={"PATH": path_value},
						)

					self.assertEqual(command[0], str(execution_wrapper.resolve()))
					self.assertTrue(Path(command[0]).is_absolute())
					self.assertNotEqual(command[0], str(ambient_wrapper.resolve()))
			finally:
				os.chdir(original_cwd)

	def test_translation_preview_smoke_never_falls_back_to_ambient_cwd(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			execution_root = fixture_root / "execution"
			ambient_root = fixture_root / "ambient"
			execution_root.mkdir()
			ambient_root.mkdir()
			scenarios = (
				("relative", "relative-bin", ambient_root / "relative-bin" / "xvfb-run"),
				("empty", ":fallback-bin", ambient_root / "xvfb-run"),
			)
			for _name, _path_value, ambient_wrapper in scenarios:
				ambient_wrapper.parent.mkdir(parents=True, exist_ok=True)
				ambient_wrapper.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
				ambient_wrapper.chmod(0o755)

			original_cwd = Path.cwd()
			try:
				os.chdir(ambient_root)
				for name, path_value, ambient_wrapper in scenarios:
					with self.subTest(path_entry=name), patched_environment(
						{"PATH": str(ambient_wrapper.parent)},
						clear=True,
					), mock.patch.object(
						gf_maintenance,
						"ROOT",
						execution_root,
					), mock.patch.object(
						gf_maintenance.sys,
						"platform",
						"linux",
					), mock.patch.object(
						gf_maintenance,
						"resolve_godot_executable",
						return_value=str(execution_root / "godot"),
					), mock.patch.object(
						gf_maintenance,
						"run_supervised_process",
						side_effect=AssertionError(
							"ambient fallback must fail before supervisor dispatch"
						),
					) as supervisor, self.assertRaises(
						gf_maintenance.CorePluginBootstrapDisplayDependencyError
					) as raised:
						gf_maintenance.make_core_plugin_bootstrap_smoke_command(
							execution_root / "project",
							execution_root / "godot.log",
							"resource_preview_translation",
							environment={"PATH": path_value},
						)

					self.assertIsInstance(
						raised.exception.__cause__,
						gf_maintenance.ExecutableResolutionError,
					)
					supervisor.assert_not_called()
			finally:
				os.chdir(original_cwd)

	def test_core_smoke_reuses_one_frozen_environment_for_resolution_and_dispatch(self) -> None:
		base_environment = {"PATH": "frozen-core-path", "BASE": "fixture"}
		derived_environment = dict(base_environment)
		quiet_result = gf_maintenance.gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=101,
			process_boundary_quiescent=True,
		)
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_maintenance,
			"prepare_core_plugin_bootstrap_smoke_project",
		), mock.patch.object(
			gf_maintenance,
			"make_core_plugin_bootstrap_smoke_environment",
			return_value=derived_environment,
		) as make_environment, mock.patch.object(
			gf_maintenance,
			"resolve_godot_executable",
			return_value="/fixture/godot",
		) as godot_resolver, mock.patch.object(
			gf_maintenance,
			"resolve_frozen_executable",
			return_value="/fixture/xvfb-run",
		) as wrapper_resolver, mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			side_effect=lambda command, **_kwargs: gf_maintenance.CommandIdentity(
				declared=tuple(command),
				effective=tuple(command),
			),
		) as command_resolver, mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=quiet_result,
		) as supervisor, mock.patch.object(
			gf_maintenance,
			"read_text_file",
			return_value="",
		), mock.patch.object(
			gf_maintenance,
			"validate_resource_preview_translation_smoke_output",
		), mock.patch.object(
			gf_maintenance.sys,
			"platform",
			"linux",
		):
			issues: list[dict[str, object]] = []
			result = gf_maintenance.run_core_plugin_bootstrap_smoke_scenario(
				Path(temporary_directory),
				"resource_preview_translation",
				issues,
				base_environment=base_environment,
			)

		self.assertTrue(result["ok"])
		make_environment.assert_called_once_with(
			Path(temporary_directory),
			"resource_preview_translation",
			base_environment=base_environment,
		)
		godot_environment = godot_resolver.call_args.kwargs["environment"]
		wrapper_environment = wrapper_resolver.call_args.kwargs["environment"]
		identity_environment = command_resolver.call_args.kwargs["environment"]
		dispatch_environment = supervisor.call_args.kwargs["environment"]
		self.assertIs(godot_environment, wrapper_environment)
		self.assertIs(wrapper_environment, identity_environment)
		self.assertIs(identity_environment, dispatch_environment)
		self.assertIsNot(dispatch_environment, derived_environment)
		self.assertEqual(dispatch_environment, derived_environment)
		self.assertEqual(godot_resolver.call_args.kwargs["cwd"], ROOT)
		self.assertEqual(wrapper_resolver.call_args.kwargs["cwd"], ROOT)
		self.assertEqual(wrapper_resolver.call_args.kwargs["platform_name"], "posix")
		self.assertEqual(supervisor.call_args.kwargs["cwd"], ROOT)
		dispatched_command = supervisor.call_args.args[0]
		self.assertEqual(dispatched_command[0], "/fixture/xvfb-run")
		self.assertIn("/fixture/godot", dispatched_command)

	def test_translation_preview_smoke_isolates_platform_user_directories(self) -> None:
		base_environment = {"PATH": "frozen-core-path", "FROZEN_MARKER": "captured"}
		with tempfile.TemporaryDirectory() as temporary_directory, patched_environment(
			{"PATH": "ambient-path", "AMBIENT_ONLY": "must-not-leak"},
			clear=True,
		):
			normal_environment = (
				gf_maintenance.make_core_plugin_bootstrap_smoke_environment(
					Path(temporary_directory),
					"kernel_only",
					base_environment=base_environment,
				)
			)
		self.assertEqual(normal_environment, base_environment)
		self.assertIsNot(normal_environment, base_environment)
		self.assertNotIn("AMBIENT_ONLY", normal_environment)

		platform_cases = [
			("nt", "win32", ("APPDATA", "LOCALAPPDATA", "TMPDIR", "TEMP", "TMP")),
			("posix", "darwin", ("HOME", "TMPDIR", "TEMP", "TMP")),
			(
				"posix",
				"linux",
				(
					"HOME",
					"XDG_DATA_HOME",
					"XDG_CONFIG_HOME",
					"XDG_CACHE_HOME",
					"TMPDIR",
					"TEMP",
					"TMP",
				),
			),
		]
		with tempfile.TemporaryDirectory() as temporary_directory:
			temp_root = Path(temporary_directory)
			for os_name, platform_name, isolated_fields in platform_cases:
				original_environment = dict(gf_maintenance.os.environ)
				user_home_name = (
					"gOdOt_UsEr_HoMe"
					if os_name == "nt"
					else "GODOT_USER_HOME"
				)
				base_environment = {
					"PATH": "frozen-core-path",
					user_home_name: "unsafe",
					"HOME": "frozen-home",
					"FROZEN_MARKER": "captured",
				}
				if os_name == "nt":
					base_environment.update({
						"AppData": "ambient-appdata",
						"LocalAppData": "ambient-localappdata",
						"TmpDir": "ambient-tmpdir",
						"Temp": "ambient-temp",
						"Tmp": "ambient-tmp",
						"PythonUtf8": "0",
					})
				with self.subTest(platform=platform_name), mock.patch.object(
					gf_maintenance.os,
					"name",
					os_name,
				), mock.patch.object(
					gf_maintenance.sys,
					"platform",
					platform_name,
				), patched_environment(
					{"PATH": "ambient-path", "AMBIENT_ONLY": "must-not-leak"},
					clear=True,
				):
					ambient_environment = dict(gf_maintenance.os.environ)
					environment = gf_maintenance.make_core_plugin_bootstrap_smoke_environment(
						temp_root,
						"resource_preview_translation",
						base_environment=base_environment,
					)
					self.assertEqual(dict(gf_maintenance.os.environ), ambient_environment)

				self.assertFalse(any(
					key.casefold() == "GODOT_USER_HOME".casefold()
					for key in environment
				))
				self.assertNotIn("AMBIENT_ONLY", environment)
				self.assertEqual(environment["PATH"], "frozen-core-path")
				self.assertEqual(environment["FROZEN_MARKER"], "captured")
				self.assertEqual(base_environment[user_home_name], "unsafe")
				self.assertEqual(dict(gf_maintenance.os.environ), original_environment)
				isolation_root = temp_root / "resource_preview_translation" / "user"
				prefix = f"{isolation_root}{os.sep}"
				for field_name in isolated_fields:
					self.assertTrue(
						environment[field_name].startswith(prefix),
						f"{platform_name} {field_name} should stay inside the smoke root",
					)
					if os_name == "nt":
						self.assertEqual(
							[
								key
								for key in environment
								if key.casefold() == field_name.casefold()
							],
							[field_name],
						)
				if os_name == "nt":
					self.assertEqual(
						[
							key
							for key in environment
							if key.casefold() == "PYTHONUTF8".casefold()
						],
						["PYTHONUTF8"],
					)

	def test_translation_preview_smoke_rejects_source_load_errors(self) -> None:
		clean_issues: list[dict[str, object]] = []
		gf_maintenance.validate_resource_preview_translation_smoke_output(
			"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK",
			"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK",
			"resource_preview_translation",
			clean_issues,
		)
		self.assertEqual(clean_issues, [])

		failed_issues: list[dict[str, object]] = []
		gf_maintenance.validate_resource_preview_translation_smoke_output(
			(
				"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK\n"
				"ERROR: Failed loading resource: res://preview_translation.csv"
			),
			"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK",
			"resource_preview_translation",
			failed_issues,
		)
		self.assertEqual(
			[item["kind"] for item in failed_issues],
			["core_plugin_bootstrap_smoke_resource_preview_source_loaded"],
		)

		callback_cases = [
			("", "", "missing success marker"),
			(
				"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK\n"
				"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK",
				"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK\n"
				"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK",
				"duplicate success marker",
			),
			(
				"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_FAILED: injected",
				"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK",
				"failure marker",
			),
		]
		for combined_output, log_text, case_name in callback_cases:
			with self.subTest(case=case_name):
				callback_issues: list[dict[str, object]] = []
				gf_maintenance.validate_resource_preview_translation_smoke_output(
					combined_output,
					log_text,
					"resource_preview_translation",
					callback_issues,
				)
				self.assertIn(
					"core_plugin_bootstrap_smoke_resource_preview_callback_failed",
					[item["kind"] for item in callback_issues],
				)

		null_translation_issues: list[dict[str, object]] = []
		gf_maintenance.validate_resource_preview_translation_smoke_output(
			(
				"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK\n"
				'ERROR: Parameter "p_translation" is null.'
			),
			"GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK",
			"resource_preview_translation",
			null_translation_issues,
		)
		self.assertEqual(
			[item["kind"] for item in null_translation_issues],
			["core_plugin_bootstrap_smoke_resource_preview_source_loaded"],
		)


class LspFramingBoundaryTests(unittest.TestCase):
	def test_owned_lsp_failure_retains_log_and_success_cleans_it(self) -> None:
		for outcome in ("operation_error", "diagnostics", "timeout", "success"):
			with self.subTest(outcome=outcome), tempfile.TemporaryDirectory() as directory:
				project = Path(directory).resolve()
				fixture = project / "fixture.gd"
				fixture.write_text("extends Node\n", encoding="utf-8")
				log = project / "owned.log"
				owned = mock.Mock()
				owned.has_lease = True
				owned.operation_deadline = time.perf_counter() + 10.0
				owned.command = ("C:/fixture/godot.exe",)
				owned.start.side_effect = lambda: log.write_text("owned diagnostic evidence", encoding="utf-8")
				owned.stop.return_value = gf_process_supervisor.SupervisedProcessResult(
					return_code=0, stdout="", stderr="", timed_out=False, duration_seconds=0.1,
					pid=4321, process_boundary_quiescent=True,
				)
				client = mock.Mock()
				report = {"transport": {}, "summary": {
					"timeout_count": int(outcome == "timeout"),
					"failing_diagnostic_count": int(outcome == "diagnostics"),
				}}
				argv = ["lsp", "--project-root", str(project), "--spawn-lsp", "--port", "0",
					"--include", "fixture.gd", "--log-file", str(log), "--format", "json"]
				stderr = io.StringIO()
				with (
					mock.patch.object(sys, "argv", argv),
					mock.patch.object(gdscript_lsp_diagnostics, "_reserve_local_port", return_value=49152),
					mock.patch.object(gdscript_lsp_diagnostics, "_create_owned_godot_lsp", return_value=owned),
					mock.patch.object(gdscript_lsp_diagnostics, "_connect_verified_owned_lsp_client", return_value=(client, 4321, 4321)),
					mock.patch.object(gdscript_lsp_diagnostics, "_initialize_lsp"),
					mock.patch.object(gdscript_lsp_diagnostics, "_verify_lsp_workspace", return_value=fixture.as_uri()),
					mock.patch.object(
						gdscript_lsp_diagnostics, "_wait_for_file_diagnostics",
						side_effect=RuntimeError("scan failure") if outcome == "operation_error" else None,
						return_value=[],
					),
					mock.patch.object(gdscript_lsp_diagnostics, "_make_report", return_value=report),
					contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(stderr),
				):
					code = gdscript_lsp_diagnostics.main()
				self.assertEqual(
					"Last GDScript open request: fixture.gd" in stderr.getvalue(),
					outcome == "operation_error",
				)
				self.assertEqual(code == 0, outcome == "success")
				self.assertEqual(log.exists(), outcome != "success")
				owned.stop.assert_called_once_with()

	def _make_client(self, connection: socket.socket) -> gdscript_lsp_diagnostics.LspClient:
		client = gdscript_lsp_diagnostics.LspClient.__new__(
			gdscript_lsp_diagnostics.LspClient
		)
		client._socket = connection
		client._next_id = 1
		client._receive_buffer = bytearray()
		return client

	def test_fragmented_frame_round_trips(self) -> None:
		client_socket, peer_socket = socket.socketpair()
		self.addCleanup(client_socket.close)
		self.addCleanup(peer_socket.close)
		client = self._make_client(client_socket)
		payload = b'{"jsonrpc":"2.0","id":1,"result":{}}'
		frame = b"Content-Length: %d\r\n\r\n" % len(payload) + payload
		for offset in range(0, len(frame), 3):
			peer_socket.sendall(frame[offset:offset + 3])
		message = client.receive(0.5)
		self.assertIsNotNone(message)
		self.assertEqual(message.payload["id"], 1)

	def test_duplicate_and_oversized_content_length_fail_closed(self) -> None:
		with self.assertRaises(gdscript_lsp_diagnostics.LspProtocolError):
			gdscript_lsp_diagnostics._parse_content_length(
				b"Content-Length: 2\r\nContent-Length: 2\r\n\r\n"
			)
		with self.assertRaises(gdscript_lsp_diagnostics.LspProtocolError):
			gdscript_lsp_diagnostics._parse_content_length(
				(
					"Content-Length: %d\r\n\r\n"
					% (gdscript_lsp_diagnostics.MAX_LSP_BODY_BYTES + 1)
				).encode("ascii")
			)

	def test_trickle_header_cannot_refresh_the_absolute_deadline(self) -> None:
		client_socket, peer_socket = socket.socketpair()
		self.addCleanup(client_socket.close)
		self.addCleanup(peer_socket.close)
		client = self._make_client(client_socket)

		def trickle() -> None:
			for byte in b"Content-Length: 2":
				try:
					peer_socket.sendall(bytes([byte]))
				except OSError:
					return
				time.sleep(0.02)

		thread = threading.Thread(target=trickle, daemon=True)
		thread.start()
		started = time.monotonic()
		with self.assertRaises(gdscript_lsp_diagnostics.LspProtocolError):
			client.receive(0.06)
		self.assertLess(time.monotonic() - started, 0.25)

	def test_non_object_json_rpc_body_is_rejected(self) -> None:
		client_socket, peer_socket = socket.socketpair()
		self.addCleanup(client_socket.close)
		self.addCleanup(peer_socket.close)
		client = self._make_client(client_socket)
		payload = b"[]"
		peer_socket.sendall(b"Content-Length: 2\r\n\r\n" + payload)
		with self.assertRaises(gdscript_lsp_diagnostics.LspProtocolError):
			client.receive(0.5)

	def test_tcp_listener_identity_resolves_the_kernel_owner_pid(self) -> None:
		if os.name != "nt" and not sys.platform.startswith("linux"):
			self.skipTest("authoritative TCP listener identity is Windows/Linux only")
		with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
			listener.bind(("127.0.0.1", 0))
			listener.listen()
			port = int(listener.getsockname()[1])
			self.assertEqual(
				gdscript_lsp_diagnostics._tcp_listener_pid("127.0.0.1", port),
				os.getpid(),
			)

	def test_tcp_established_connection_identity_resolves_the_server_owner_pid(self) -> None:
		if os.name != "nt" and not sys.platform.startswith("linux"):
			self.skipTest("authoritative TCP connection identity is Windows/Linux only")
		with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as listener:
			listener.bind(("127.0.0.1", 0))
			listener.listen()
			with socket.create_connection(listener.getsockname()) as client_connection:
				server_connection, _client_address = listener.accept()
				with server_connection:
					self.assertEqual(
						gdscript_lsp_diagnostics._tcp_connection_server_pid(
							client_connection
						),
						os.getpid(),
					)

	def test_owned_connection_identity_must_match_the_live_and_final_supervised_pid(self) -> None:
		result = gf_process_supervisor.SupervisedProcessResult(
			return_code=1,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=1234,
			cancelled=True,
			process_boundary_quiescent=True,
		)
		gdscript_lsp_diagnostics._verify_live_owned_connection_identity(1234, 1234)
		gdscript_lsp_diagnostics._verify_owned_connection_identity(1234, 1234, result)
		with self.assertRaisesRegex(RuntimeError, "connection_pid=4321"):
			gdscript_lsp_diagnostics._verify_live_owned_connection_identity(4321, 1234)
		with self.assertRaisesRegex(RuntimeError, "started_pid=4321"):
			gdscript_lsp_diagnostics._verify_owned_connection_identity(1234, 4321, result)

	def test_owned_connect_rejects_ambient_server_before_lsp_client_publication(self) -> None:
		owned_process = mock.Mock()
		owned_process.wait_started_pid.return_value = 1234
		owned_process.operation_deadline = time.perf_counter() + 5.0
		connection = mock.Mock()
		with mock.patch.object(
			socket,
			"create_connection",
			return_value=connection,
		), mock.patch.object(
			gdscript_lsp_diagnostics,
			"_tcp_connection_server_pid",
			return_value=4321,
		), mock.patch.object(
			gdscript_lsp_diagnostics.LspClient,
			"from_connected_socket",
		) as publish_client:
			with self.assertRaisesRegex(RuntimeError, "connection_pid=4321"):
				gdscript_lsp_diagnostics._connect_verified_owned_lsp_client(
					owned_process,
					"127.0.0.1",
					49152,
					1.0,
				)
		publish_client.assert_not_called()
		connection.close.assert_called_once_with()

	def test_owned_connect_ignores_listener_snapshot_and_proves_the_actual_socket(self) -> None:
		owned_process = mock.Mock()
		owned_process.wait_started_pid.return_value = 1234
		owned_process.operation_deadline = time.perf_counter() + 5.0
		connection = mock.Mock()
		with mock.patch.object(
			socket,
			"create_connection",
			return_value=connection,
		), mock.patch.object(
			gdscript_lsp_diagnostics,
			"_tcp_listener_pid",
			return_value=1234,
		) as listener_snapshot, mock.patch.object(
			gdscript_lsp_diagnostics,
			"_tcp_connection_server_pid",
			return_value=4321,
		):
			with self.assertRaisesRegex(RuntimeError, "connection_pid=4321"):
				gdscript_lsp_diagnostics._connect_verified_owned_lsp_client(
					owned_process,
					"127.0.0.1",
					49152,
					1.0,
				)
		listener_snapshot.assert_not_called()

	def test_windows_tcp_table_retries_one_growth_race(self) -> None:
		import ctypes

		calls: list[bool] = []

		def query(buffer: object, size_pointer: object, *_args: object) -> int:
			calls.append(buffer is None)
			size = size_pointer._obj
			if buffer is None:
				size.value = 4
				return 122
			if len(calls) == 2:
				size.value = 28
				return 122
			ctypes.memmove(buffer, b"\x00\x00\x00\x00", 4)
			size.value = 4
			return 0

		buffer, used_size = gdscript_lsp_diagnostics._query_windows_tcp_table(query, 5)
		self.assertEqual(calls, [True, False, False])
		self.assertEqual(used_size, 4)
		self.assertEqual(buffer.raw[:4], b"\x00\x00\x00\x00")

	def test_windows_tcp_native_query_obeys_operation_deadline_and_health(self) -> None:
		release_query = threading.Event()
		query_started = threading.Event()
		query_finished = threading.Event()
		worker_was_daemon: list[bool] = []
		health_checks = 0
		deadline = 0.05
		clock = mock.Mock(spec=time)
		clock.perf_counter.side_effect = lambda: deadline if query_started.is_set() else 0.0

		def query(_buffer: object, size_pointer: object, *_args: object) -> int:
			worker_was_daemon.append(threading.current_thread().daemon)
			query_started.set()
			try:
				release_query.wait()
				size_pointer._obj.value = 4
				return 122
			finally:
				query_finished.set()

		def health_check() -> None:
			nonlocal health_checks
			health_checks += 1
			if health_checks > 1:
				# 等工作线程启动后才使截止时间到期，避免测试依赖主机调度速度。
				self.assertTrue(query_started.wait(1.0))

		started_at = time.perf_counter()
		try:
			# 只替换被测工具的时钟，清理及耗时断言仍使用真实时间。
			with mock.patch.object(gdscript_lsp_diagnostics, "time", clock):
				with self.assertRaisesRegex(
					gdscript_lsp_diagnostics.TcpOwnerLookupError,
					"operation deadline",
				):
					gdscript_lsp_diagnostics._query_windows_tcp_table(
						query,
						5,
						deadline=deadline,
						health_check=health_check,
					)
			self.assertFalse(query_finished.is_set())
		finally:
			release_query.set()
			self.assertTrue(query_finished.wait(1.0))

		self.assertTrue(query_started.is_set())
		self.assertEqual(worker_was_daemon, [True])
		self.assertGreater(health_checks, 1)
		self.assertLess(time.perf_counter() - started_at, 0.5)

		# 请求进入前已经超时的情况不能启动任何查询。
		expired_query = mock.Mock()
		expired_health_check = mock.Mock()
		with mock.patch.object(gdscript_lsp_diagnostics, "time", clock):
			with self.assertRaisesRegex(
				gdscript_lsp_diagnostics.TcpOwnerLookupError,
				"operation deadline",
			):
				gdscript_lsp_diagnostics._query_windows_tcp_table(
					expired_query,
					5,
					deadline=deadline,
					health_check=expired_health_check,
				)
		expired_query.assert_not_called()
		expired_health_check.assert_called_once_with()

	def test_windows_tcp_native_query_preserves_health_and_worker_control_errors(
		self,
	) -> None:
		class NativeQueryControl(BaseException):
			pass

		release_query = threading.Event()
		query_started = threading.Event()

		def blocked_query(
			_buffer: object,
			_size_pointer: object,
			*_args: object,
		) -> int:
			query_started.set()
			release_query.wait()
			return 0

		health_error = RuntimeError("fixture owner exited during native query")

		def health_check() -> None:
			if query_started.is_set():
				raise health_error

		try:
			with self.assertRaises(RuntimeError) as raised:
				gdscript_lsp_diagnostics._query_windows_tcp_table(
					blocked_query,
					5,
					deadline=time.perf_counter() + 1.0,
					health_check=health_check,
				)
			self.assertIs(raised.exception, health_error)
		finally:
			release_query.set()

		query_control = NativeQueryControl("fixture native query control")

		def control_query(
			_buffer: object,
			_size_pointer: object,
			*_args: object,
		) -> int:
			raise query_control

		with self.assertRaises(NativeQueryControl) as raised:
			gdscript_lsp_diagnostics._query_windows_tcp_table(
				control_query,
				5,
				deadline=time.perf_counter() + 1.0,
			)
		self.assertIs(raised.exception, query_control)

	def test_windows_tcp_table_rejects_byte_and_entry_budgets(self) -> None:
		import ctypes

		def oversized_initial_query(
			_buffer: object,
			size_pointer: object,
			*_args: object,
		) -> int:
			size_pointer._obj.value = (
				gdscript_lsp_diagnostics.WINDOWS_TCP_OWNER_TABLE_MAX_BYTES + 1
			)
			return 122

		with self.assertRaisesRegex(
			gdscript_lsp_diagnostics.TcpOwnerLookupError,
			"byte budget",
		):
			gdscript_lsp_diagnostics._query_windows_tcp_table(
				oversized_initial_query,
				5,
			)

		calls = 0

		def oversized_growth_query(
			buffer: object,
			size_pointer: object,
			*_args: object,
		) -> int:
			nonlocal calls
			calls += 1
			size_pointer._obj.value = (
				4
				if buffer is None
				else gdscript_lsp_diagnostics.WINDOWS_TCP_OWNER_TABLE_MAX_BYTES + 1
			)
			return 122

		with self.assertRaisesRegex(
			gdscript_lsp_diagnostics.TcpOwnerLookupError,
			"byte budget",
		):
			gdscript_lsp_diagnostics._query_windows_tcp_table(
				oversized_growth_query,
				5,
			)
		self.assertEqual(calls, 2)

		entry_table = ctypes.create_string_buffer(4)
		entry_table.raw = (
			gdscript_lsp_diagnostics.WINDOWS_TCP_OWNER_MAX_ENTRIES + 1
		).to_bytes(4, byteorder="little")
		with self.assertRaisesRegex(
			gdscript_lsp_diagnostics.TcpOwnerLookupError,
			"entry budget",
		):
			gdscript_lsp_diagnostics._windows_tcp_table_entry_count(
				entry_table,
				4,
				24,
			)

		entry_table.raw = (1).to_bytes(4, byteorder="little")
		with self.assertRaisesRegex(RuntimeError, "truncated"):
			gdscript_lsp_diagnostics._windows_tcp_table_entry_count(
				entry_table,
				4,
				24,
			)

	def test_linux_tcp_fixture_parsing_uses_native_address_byte_order(self) -> None:
		line_template = (
			"0: {local}:82F4 {remote}:C001 01 00000000:00000000 "
			"00:00000000 00000000 1000 0 12345"
		)
		for byteorder, address in (("little", "0100007F"), ("big", "7F000001")):
			with self.subTest(byteorder=byteorder), mock.patch.object(
				sys,
				"byteorder",
				byteorder,
			):
				self.assertEqual(
					gdscript_lsp_diagnostics._linux_proc_tcp_endpoint(
						"127.0.0.1",
						33524,
					),
					f"{address}:82F4",
				)
				self.assertEqual(
					gdscript_lsp_diagnostics._linux_tcp_owner_inodes(
						[line_template.format(local=address, remote=address)],
						"127.0.0.1",
						33524,
						remote_host="127.0.0.1",
						remote_port=49153,
						state="01",
					),
					{"12345"},
				)

	def test_lsp_send_uses_remaining_absolute_deadline_not_unbounded_socket(self) -> None:
		connection = mock.Mock()
		client = gdscript_lsp_diagnostics.LspClient.from_connected_socket(connection)
		boundary = gdscript_lsp_diagnostics._LspOperationBoundary()
		clock = [100.0]

		def sendall(_payload: bytes) -> None:
			clock[0] = 103.0

		connection.sendall.side_effect = sendall
		with mock.patch.object(
			gdscript_lsp_diagnostics.time,
			"perf_counter",
			side_effect=lambda: clock[0],
		), self.assertRaisesRegex(TimeoutError, "socket write exceeded"):
			client.send(
				{"jsonrpc": "2.0", "method": "fixture"},
				deadline=102.0,
				boundary=boundary,
			)

		connection.settimeout.assert_called_once_with(2.0)
		self.assertNotIn(mock.call(None), connection.settimeout.mock_calls)

	def test_initialize_cannot_cross_owned_operation_deadline(self) -> None:
		clock = [100.0]
		owned_process = mock.Mock()
		owned_process.operation_deadline = 101.0
		client = mock.Mock()
		client.request.return_value = 1

		def receive(
			_timeout: float,
			*,
			boundary: object,
		) -> None:
			_ = boundary
			clock[0] += 0.6
			return None

		client.receive.side_effect = receive
		boundary = gdscript_lsp_diagnostics._LspOperationBoundary(owned_process)
		with mock.patch.object(
			gdscript_lsp_diagnostics.time,
			"perf_counter",
			side_effect=lambda: clock[0],
		), self.assertRaisesRegex(TimeoutError, "operation deadline"):
			gdscript_lsp_diagnostics._initialize_lsp(
				client,
				ROOT,
				60.0,
				boundary=boundary,
			)

		self.assertGreaterEqual(owned_process.raise_if_finished.call_count, 2)
		client.notify.assert_not_called()

	def test_owned_connection_rechecks_health_after_same_pid_lookup(self) -> None:
		owned_process = mock.Mock()
		owned_process.wait_started_pid.return_value = 1234
		owned_process.operation_deadline = time.perf_counter() + 5.0
		lookup_complete = False

		def health_check() -> None:
			if lookup_complete:
				raise RuntimeError("fixture child exited during owner lookup")

		def owner_lookup(*_args: object, **_kwargs: object) -> int:
			nonlocal lookup_complete
			lookup_complete = True
			return 1234

		owned_process.raise_if_finished.side_effect = health_check
		connection = mock.Mock()
		with mock.patch.object(
			socket,
			"create_connection",
			return_value=connection,
		), mock.patch.object(
			gdscript_lsp_diagnostics,
			"_tcp_connection_server_pid",
			side_effect=owner_lookup,
		), mock.patch.object(
			gdscript_lsp_diagnostics.LspClient,
			"from_connected_socket",
		) as publish_client:
			with self.assertRaisesRegex(RuntimeError, "exited during owner lookup"):
				gdscript_lsp_diagnostics._connect_verified_owned_lsp_client(
					owned_process,
					"127.0.0.1",
					49152,
					1.0,
				)

		publish_client.assert_not_called()
		connection.close.assert_called_once_with()

	def test_linux_tcp_owner_lookup_enforces_pid_and_fd_entry_budgets(self) -> None:
		table_payload = (
			b"header\n"
			b"0: 0100007F:C000 0100007F:C001 01 00000000:00000000 "
			b"00:00000000 00000000 1000 0 12345\n"
		)

		def proc_entries(path: Path) -> object:
			if str(path).replace("\\", "/") == "/proc":
				return iter((Path("/proc/123"),))
			return iter((Path("/proc/123/fd/0"),))

		for budget_name, pid_budget, fd_budget, expected in (
			("pid", 0, 10, "PID budget"),
			("fd", 1, 0, "file-descriptor budget"),
		):
			with self.subTest(budget=budget_name), mock.patch.object(
				Path,
				"open",
				return_value=io.BytesIO(table_payload),
			), mock.patch.object(
				Path,
				"iterdir",
				autospec=True,
				side_effect=proc_entries,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"LINUX_TCP_OWNER_MAX_PID_ENTRIES",
				pid_budget,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"LINUX_TCP_OWNER_MAX_FD_ENTRIES",
				fd_budget,
			), self.assertRaisesRegex(
				gdscript_lsp_diagnostics.TcpOwnerLookupError,
				expected,
			):
				gdscript_lsp_diagnostics._linux_tcp_owner_pid(
					"127.0.0.1",
					49152,
					remote_host="127.0.0.1",
					remote_port=49153,
					state="01",
					deadline=time.perf_counter() + 5.0,
				)

	def test_spawn_lsp_rejects_every_fixed_port_before_process_creation(self) -> None:
		argv = [
			"gdscript_lsp_diagnostics.py",
			"--spawn-lsp",
			"--port",
			"6005",
		]
		with mock.patch.object(sys, "argv", argv), mock.patch.object(
			gdscript_lsp_diagnostics,
			"_create_owned_godot_lsp",
		) as create_owned, contextlib.redirect_stderr(io.StringIO()):
			exit_code = gdscript_lsp_diagnostics.main()
		self.assertEqual(exit_code, 2)
		create_owned.assert_not_called()

	def test_lsp_spawn_resolves_godot_against_the_execution_workspace(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			log_path = project_root / "lsp.log"
			environment = {"PATH": "frozen-lsp-path"}
			with mock.patch.object(
				gdscript_lsp_diagnostics,
				"resolve_godot_executable",
				return_value="C:/fixture/godot.exe",
			) as resolve_godot:
				actual = gdscript_lsp_diagnostics._create_owned_godot_lsp(
					"godot",
					project_root,
					49152,
					log_path,
					environment=environment,
					timeout_seconds=600.0,
				)

		resolve_godot.assert_called_once_with(
			"godot",
			environment=environment,
			cwd=project_root,
		)
		self.assertEqual(actual.cwd, project_root)
		self.assertEqual(actual.environment, environment)
		self.assertEqual(actual.timeout_seconds, 600.0)
		self.assertEqual(actual.command[0], "C:/fixture/godot.exe")
		self.assertEqual(actual.command[actual.command.index("--lsp-port") + 1], "49152")
		self.assertEqual(actual.command[actual.command.index("--path") + 1], str(project_root))

	def test_owned_lsp_process_uses_caller_owned_lease_and_requires_quiet_close(self) -> None:
		result = gf_process_supervisor.SupervisedProcessResult(
			return_code=1,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=1234,
			cancelled=True,
			process_boundary_quiescent=True,
		)
		backend = mock.Mock()
		lease = _fixture_process_lease_facade(deadline=700.0, backend=backend)
		backend.pid = 1234
		backend.operation_deadline = 670.0
		backend.cancel_and_close.return_value = result
		process = gdscript_lsp_diagnostics._OwnedLspProcess(
			["C:/fixture/godot.exe", "--headless"],
			cwd=ROOT,
			environment={"PATH": "frozen-lsp-path"},
			timeout_seconds=600.0,
		)
		caller_thread = threading.get_ident()
		started_threads: list[int] = []

		def start_lease(*_args: object, **_kwargs: object) -> object:
			started_threads.append(threading.get_ident())
			publication_slot = _kwargs["publication_slot"]
			assert isinstance(
				publication_slot,
				gf_process_supervisor.SupervisedProcessLeasePublicationSlot,
			)
			publication_slot.publish(lease, deadline=float(_kwargs["deadline"]))
			return lease

		with mock.patch.object(
			gdscript_lsp_diagnostics.time,
			"perf_counter",
			return_value=100.0,
		), mock.patch.object(
			gf_process_supervisor,
			"start_supervised_process_lease",
			side_effect=start_lease,
		) as supervised:
			process.start()
			actual = process.stop()

		self.assertIs(actual, result)
		kwargs = supervised.call_args.kwargs
		self.assertEqual(supervised.call_args.args[0], ["C:/fixture/godot.exe", "--headless"])
		self.assertEqual(kwargs["cwd"], ROOT)
		self.assertEqual(kwargs["environment"], {"PATH": "frozen-lsp-path"})
		self.assertEqual(kwargs["deadline"], 700.0)
		self.assertEqual(process.wait_started_pid(0.0), 1234)
		self.assertEqual(started_threads, [caller_thread])
		self.assertNotIn("_thread", vars(process))
		backend.cancel_and_close.assert_called_once_with(deadline=700.0)

	def test_owned_lsp_publication_survives_api_return_interruption(self) -> None:
		process = gdscript_lsp_diagnostics._OwnedLspProcess(
			[sys.executable, "-c", "import time; time.sleep(30)"],
			cwd=ROOT,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
			timeout_seconds=5.0,
		)
		control_error = KeyboardInterrupt("fixture API return interruption")

		def inject(checkpoint: str) -> None:
			if checkpoint == "lsp_owned_process_after_lease_api_return":
				raise control_error

		with mock.patch.object(
			gf_process_supervisor,
			"_process_supervision_checkpoint",
			side_effect=inject,
		), self.assertRaises(KeyboardInterrupt) as raised:
			process.start()

		self.assertIs(raised.exception, control_error)
		self.assertTrue(process.has_lease)
		result = process.stop()
		self.assertTrue(result.process_boundary_quiescent, result.notes)
		self.assertTrue(result.cancelled)

	def test_supervisor_publishes_the_live_direct_pid_once(self) -> None:
		published_pids: list[int] = []
		result = gf_process_supervisor.run_supervised_process(
			[sys.executable, "-c", "pass"],
			cwd=ROOT,
			timeout_seconds=5.0,
			environment=dict(os.environ),
			process_started_callback=published_pids.append,
		)
		self.assertEqual(published_pids, [result.pid])
		self.assertGreater(result.pid, 0)
		self.assertEqual(result.return_code, 0)
		self.assertTrue(result.process_boundary_quiescent)

	def test_owned_lsp_process_rejects_unproved_process_tree_cleanup(self) -> None:
		result = gf_process_supervisor.SupervisedProcessResult(
			return_code=1,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=1234,
			cancelled=True,
			process_boundary_quiescent=False,
		)
		backend = mock.Mock()
		lease = _fixture_process_lease_facade(
			deadline=time.perf_counter() + 600.0,
			backend=backend,
		)
		backend.pid = 1234
		backend.cancel_and_close.return_value = result
		process = gdscript_lsp_diagnostics._OwnedLspProcess(
			["C:/fixture/godot.exe", "--headless"],
			cwd=ROOT,
			environment={},
			timeout_seconds=600.0,
		)
		with mock.patch.object(
			gf_process_supervisor,
			"start_supervised_process_lease",
			side_effect=lambda *_args, **kwargs: (
				kwargs["publication_slot"].publish(lease, deadline=kwargs["deadline"])
				or lease
			),
		):
			process.start()
			with self.assertRaisesRegex(RuntimeError, "not proven quiescent"):
				process.stop()

	def test_owned_lsp_process_surfaces_early_lease_exit(self) -> None:
		backend = mock.Mock()
		lease = _fixture_process_lease_facade(
			deadline=time.perf_counter() + 600.0,
			backend=backend,
		)
		backend.pid = 1234
		backend.poll_operation_health.side_effect = RuntimeError("fixture early exit")
		process = gdscript_lsp_diagnostics._OwnedLspProcess(
			["C:/fixture/godot.exe", "--headless"],
			cwd=ROOT,
			environment={},
			timeout_seconds=600.0,
		)
		with mock.patch.object(
			gf_process_supervisor,
			"start_supervised_process_lease",
			side_effect=lambda *_args, **kwargs: (
				kwargs["publication_slot"].publish(lease, deadline=kwargs["deadline"])
				or lease
			),
		):
			process.start()
			with self.assertRaisesRegex(RuntimeError, "became unavailable") as raised:
				process.raise_if_finished()

		self.assertIsInstance(raised.exception.__cause__, RuntimeError)
		self.assertIn("fixture early exit", str(raised.exception.__cause__))

	def test_owned_lsp_stop_rejects_quiet_early_exit_as_not_cancelled(self) -> None:
		result = gf_process_supervisor.SupervisedProcessResult(
			return_code=7,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=1234,
			cancelled=False,
			process_boundary_quiescent=True,
		)
		backend = mock.Mock()
		lease = _fixture_process_lease_facade(
			deadline=time.perf_counter() + 600.0,
			backend=backend,
		)
		backend.pid = 1234
		backend.operation_deadline = time.perf_counter() + 570.0
		backend.cancel_and_close.return_value = result
		process = gdscript_lsp_diagnostics._OwnedLspProcess(
			["C:/fixture/godot.exe", "--headless"],
			cwd=ROOT,
			environment={},
			timeout_seconds=600.0,
		)
		with mock.patch.object(
			gf_process_supervisor,
			"start_supervised_process_lease",
			side_effect=lambda *_args, **kwargs: (
				kwargs["publication_slot"].publish(lease, deadline=kwargs["deadline"])
				or lease
			),
		):
			process.start()
			with self.assertRaisesRegex(RuntimeError, "did not acknowledge") as raised:
				process.stop()

		self.assertTrue(raised.exception.process_boundary_quiescent)
		self.assertFalse(raised.exception.cleanup_debt)

	def test_no_child_lsp_start_error_is_not_replaced_by_unstarted_stop(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			owned_process = mock.Mock()
			owned_process.has_lease = False
			start_error = FileNotFoundError("fixture Godot missing")
			owned_process.start.side_effect = start_error
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), contextlib.redirect_stderr(io.StringIO()) as stderr:
				exit_code = gdscript_lsp_diagnostics.main()

		self.assertEqual(exit_code, 2)
		self.assertIn("fixture Godot missing", stderr.getvalue())
		owned_process.stop.assert_not_called()
		self.assertFalse(gf_process_supervisor.exception_has_cleanup_debt(start_error))

	def test_published_start_failure_audit_remains_invocation_owned(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			audit_path = project_root / "lsp-audit.json"
			start_error = RuntimeError("fixture interruption after lease publication")
			result = gf_process_supervisor.SupervisedProcessResult(
				return_code=1,
				stdout="",
				stderr="",
				timed_out=False,
				duration_seconds=0.1,
				pid=4321,
				cancelled=True,
				process_boundary_quiescent=True,
			)
			owned_process = mock.Mock()
			owned_process.has_lease = True
			owned_process.start.side_effect = start_error
			owned_process.stop.return_value = result
			audit_reports: list[dict[str, object]] = []
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
				"--log-file",
				str(audit_path),
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_write_connection_audit_log",
				side_effect=lambda _path, report: audit_reports.append(report),
			), contextlib.redirect_stderr(io.StringIO()):
				exit_code = gdscript_lsp_diagnostics.main()

		self.assertEqual(exit_code, 2)
		owned_process.stop.assert_called_once_with()
		self.assertEqual(len(audit_reports), 1)
		transport = audit_reports[0]["transport"]
		self.assertEqual(transport["mode"], "spawned")
		self.assertEqual(transport["authority"], "invocation_owned")
		self.assertTrue(transport["spawned_godot_lsp"])

	def test_lsp_main_prefers_quiet_cleanup_control_over_prior_operation_error(
		self,
	) -> None:
		class QuietCleanupControl(BaseException):
			pass

		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			owned_process = mock.Mock()
			owned_process.has_lease = True
			operation_error = RuntimeError("fixture LSP connect failure")
			control_error = QuietCleanupControl("fixture quiet cleanup control")
			owned_process.stop.side_effect = control_error
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_connect_verified_owned_lsp_client",
				side_effect=operation_error,
			), self.assertRaises(QuietCleanupControl) as raised:
				gdscript_lsp_diagnostics.main()

		self.assertIs(raised.exception, control_error)
		self.assertIs(raised.exception.__cause__, operation_error)
		owned_process.stop.assert_called_once_with()

	def test_lsp_main_keeps_first_operation_control_over_later_cleanup_control(
		self,
	) -> None:
		class FirstOperationControl(BaseException):
			pass

		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			owned_process = mock.Mock()
			owned_process.has_lease = True
			operation_control = FirstOperationControl("first operation control")
			cleanup_control = SystemExit("later cleanup control")
			owned_process.stop.side_effect = cleanup_control
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_connect_verified_owned_lsp_client",
				side_effect=operation_control,
			), self.assertRaises(FirstOperationControl) as raised:
				gdscript_lsp_diagnostics.main()

		self.assertIs(raised.exception, operation_control)
		owned_process.stop.assert_called_once_with()

	def test_partial_start_cleanup_debt_escapes_without_second_stop(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			owned_process = mock.Mock()
			owned_process.has_lease = False
			deferred_cleanup = mock.Mock()
			deferred_cleanup.wait.return_value = True
			cleanup_debt = gf_process_supervisor.SupervisedProcessCleanupError(
				"fixture partial-start cleanup debt",
				deferred_cleanup=deferred_cleanup,
			)
			owned_process.start.side_effect = cleanup_debt
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), self.assertRaises(
				gf_process_supervisor.SupervisedProcessCleanupError
			) as raised:
				gdscript_lsp_diagnostics.main()

		self.assertIs(raised.exception, cleanup_debt)
		self.assertIs(raised.exception.deferred_cleanup, deferred_cleanup)
		deferred_cleanup.wait.assert_called_once_with(
			gf_process_supervisor.BINARY_PROCESS_DEFERRED_CLEANUP_SECONDS
		)
		owned_process.stop.assert_not_called()

	def test_lsp_main_consumes_deferred_authority_before_rethrowing_start_debt(
		self,
	) -> None:
		owner = gf_process_supervisor._new_process_tree_owner()
		retained_process = owner.start_lease(
			[sys.executable, "-c", "import time; time.sleep(30)"],
			cwd=ROOT,
			environment=_SHARED_PROCESS_AUTHORITY.environment.values(),
		)
		owner.close_before_deadline(time.perf_counter() + 2.0)
		with mock.patch.object(
			threading.Thread,
			"start",
			side_effect=(RuntimeError("first start"), RuntimeError("second start")),
		):
			operation = gf_process_supervisor._LeaseDeferredCleanupOperation(
				owner,
				retained_process,
				owner_closed=owner.is_closed(),
				process_tree_empty=False,
				direct_reaped=False,
				cleanup_confirmation_complete=False,
				notes=("fixture partial-start cleanup debt",),
			)
			operation.launch()
		deferred_cleanup = gf_process_supervisor.SupervisedBinaryCleanupHandle(operation)
		cleanup_debt = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture retained partial-start cleanup debt",
			deferred_cleanup=deferred_cleanup,
		)

		try:
			with tempfile.TemporaryDirectory() as temporary_directory:
				project_root = Path(temporary_directory).resolve()
				(project_root / "fixture.gd").write_text(
					"extends Node\n",
					encoding="utf-8",
				)
				owned_process = mock.Mock()
				owned_process.has_lease = False
				owned_process.start.side_effect = cleanup_debt
				argv = [
					"gdscript_lsp_diagnostics.py",
					"--project-root",
					str(project_root),
					"--spawn-lsp",
					"--port",
					"0",
					"--startup-timeout",
					"1",
					"--lsp-process-timeout",
					"2",
					"--include",
					"fixture.gd",
				]
				with mock.patch.object(sys, "argv", argv), mock.patch.object(
					gdscript_lsp_diagnostics,
					"_reserve_local_port",
					return_value=49152,
				), mock.patch.object(
					gdscript_lsp_diagnostics,
					"_create_owned_godot_lsp",
					return_value=owned_process,
				), self.assertRaises(
					gf_process_supervisor.SupervisedProcessCleanupError
				) as raised:
					gdscript_lsp_diagnostics.main()

			self.assertIs(raised.exception, cleanup_debt)
			status = deferred_cleanup.snapshot()
			self.assertTrue(status.cleanup_complete, status.notes)
			self.assertTrue(status.process_tree_empty)
			self.assertIsNotNone(retained_process.returncode)
		finally:
			if retained_process.returncode is None:
				retained_process.kill()
				retained_process.wait(timeout=2.0)

	def test_quiet_late_cleanup_combination_is_not_mislabeled_as_debt(self) -> None:
		operation_error = TimeoutError("fixture operation deadline")
		cleanup_error = RuntimeError("fixture quiet but late cleanup")
		cleanup_error.cleanup_debt = False
		cleanup_error.process_boundary_quiescent = True
		combined = gdscript_lsp_diagnostics.LspOperationCleanupError(
			operation_error,
			cleanup_error,
		)

		self.assertFalse(combined.cleanup_debt)
		self.assertTrue(combined.process_boundary_quiescent)

	def test_combined_lsp_error_keeps_operation_debt_and_settles_handle_once(self) -> None:
		handle = mock.Mock()
		handle.wait.return_value = True
		operation_error = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture operation cleanup debt",
			deferred_cleanup=handle,
		)
		cleanup_error = RuntimeError("fixture quiet ordinary cleanup issue")
		cleanup_error.cleanup_debt = False
		cleanup_error.process_boundary_quiescent = True
		cleanup_error.deferred_cleanup = handle
		combined = gdscript_lsp_diagnostics.LspOperationCleanupError(
			operation_error,
			cleanup_error,
		)

		self.assertTrue(combined.cleanup_debt)
		self.assertFalse(combined.process_boundary_quiescent)
		gdscript_lsp_diagnostics._settle_deferred_cleanups_before_propagation(
			(operation_error, cleanup_error)
		)
		handle.wait.assert_called_once_with(
			gf_process_supervisor.BINARY_PROCESS_DEFERRED_CLEANUP_SECONDS
		)

	def test_lsp_settle_rethrows_control_after_quiet_deferred_cleanup(self) -> None:
		control_error = KeyboardInterrupt("fixture settle interruption")
		handle = mock.Mock()
		handle.wait.side_effect = control_error
		handle.snapshot.return_value = (
			gf_process_supervisor.SupervisedBinaryCleanupStatus(
				complete=True,
				cleanup_complete=True,
				owner_closed=True,
				process_tree_empty=True,
				pid=4321,
			)
		)
		primary = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture primary cleanup debt",
			deferred_cleanup=handle,
		)

		with self.assertRaises(KeyboardInterrupt) as raised:
			gdscript_lsp_diagnostics._settle_deferred_cleanups_before_propagation(
				(primary,)
			)
		self.assertIs(raised.exception, control_error)

	def test_lsp_settle_wraps_control_when_deferred_boundary_remains_unproved(
		self,
	) -> None:
		control_error = SystemExit("fixture unquiet settle interruption")
		handle = mock.Mock()
		handle.wait.side_effect = control_error
		handle.snapshot.return_value = (
			gf_process_supervisor.SupervisedBinaryCleanupStatus(
				complete=True,
				cleanup_complete=False,
				owner_closed=False,
				process_tree_empty=False,
				pid=4321,
			)
		)
		primary = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture primary cleanup debt",
			deferred_cleanup=handle,
		)

		with self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gdscript_lsp_diagnostics._settle_deferred_cleanups_before_propagation(
				(primary,)
			)
		self.assertIs(raised.exception.original_error, control_error)
		self.assertIs(raised.exception.__cause__, control_error)

	def test_lsp_settle_later_control_supersedes_first_ordinary_handle_error(
		self,
	) -> None:
		first_handle = mock.Mock()
		first_wait_error = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture first handle ordinary debt"
		)
		first_handle.wait.side_effect = first_wait_error
		second_handle = mock.Mock()
		control_error = KeyboardInterrupt("fixture second handle control")
		second_handle.wait.side_effect = control_error
		second_handle.snapshot.return_value = (
			gf_process_supervisor.SupervisedBinaryCleanupStatus(
				complete=True,
				cleanup_complete=True,
				owner_closed=True,
				process_tree_empty=True,
				pid=4321,
			)
		)
		first_primary = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture first primary debt",
			deferred_cleanup=first_handle,
		)
		second_primary = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture second primary debt",
			deferred_cleanup=second_handle,
		)

		with self.assertRaises(
			gf_process_supervisor.SupervisedProcessCleanupError
		) as raised:
			gdscript_lsp_diagnostics._settle_deferred_cleanups_before_propagation(
				(first_primary, second_primary)
			)

		self.assertIs(raised.exception.original_error, control_error)
		self.assertIs(raised.exception.__cause__, control_error)
		first_handle.wait.assert_called_once()
		second_handle.wait.assert_called_once()

	def test_lsp_settle_keeps_first_control_and_observes_later_handle(self) -> None:
		first_control = KeyboardInterrupt("first deferred cleanup control")
		later_control = SystemExit("later deferred cleanup control")
		quiet_status = gf_process_supervisor.SupervisedBinaryCleanupStatus(
			complete=True,
			cleanup_complete=True,
			owner_closed=True,
			process_tree_empty=True,
			pid=4321,
		)
		first_handle = mock.Mock()
		first_handle.wait.side_effect = first_control
		first_handle.snapshot.return_value = quiet_status
		later_handle = mock.Mock()
		later_handle.wait.side_effect = later_control
		later_handle.snapshot.return_value = quiet_status
		first_primary = gf_process_supervisor.SupervisedProcessCleanupError(
			"first deferred authority",
			deferred_cleanup=first_handle,
		)
		later_primary = gf_process_supervisor.SupervisedProcessCleanupError(
			"later deferred authority",
			deferred_cleanup=later_handle,
		)

		with self.assertRaises(KeyboardInterrupt) as raised:
			gdscript_lsp_diagnostics._settle_deferred_cleanups_before_propagation(
				(first_primary, later_primary)
			)

		self.assertIs(raised.exception, first_control)
		first_handle.wait.assert_called_once()
		later_handle.wait.assert_called_once()

	def test_operation_deadline_failure_closes_lease_before_blocking_report(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			result = gf_process_supervisor.SupervisedProcessResult(
				return_code=1,
				stdout="",
				stderr="",
				timed_out=False,
				duration_seconds=0.1,
				pid=4321,
				cancelled=True,
				process_boundary_quiescent=True,
			)
			owned_process = mock.Mock()
			owned_process.has_lease = True
			owned_process.operation_deadline = time.perf_counter() + 1.0
			owned_process.stop.return_value = result
			client = mock.Mock()
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
				"--output-json",
				str(project_root / "report.json"),
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_connect_verified_owned_lsp_client",
				return_value=(client, 4321, 4321),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_initialize_lsp",
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_verify_lsp_workspace",
				return_value=(project_root / "fixture.gd").as_uri(),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_scan_files",
				side_effect=TimeoutError("fixture operation deadline exhausted"),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_write_json",
			) as publish, contextlib.redirect_stderr(io.StringIO()):
				exit_code = gdscript_lsp_diagnostics.main()

		self.assertEqual(exit_code, 2)
		owned_process.stop.assert_called_once_with()
		publish.assert_not_called()

	def test_authoritative_lsp_publishes_only_after_owned_tree_is_quiet(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			output_path = project_root / "report.json"
			events: list[str] = []
			result = gf_process_supervisor.SupervisedProcessResult(
				return_code=1,
				stdout="",
				stderr="",
				timed_out=False,
				duration_seconds=0.1,
				pid=4321,
				cancelled=True,
				process_boundary_quiescent=True,
			)
			owned_process = mock.Mock()
			owned_process.command = ("C:/fixture/godot.exe", "--headless")
			owned_process.has_lease = True
			owned_process.operation_deadline = time.perf_counter() + 10.0
			owned_process.stop.side_effect = lambda: events.append("stop") or result
			client = mock.Mock()

			def publish(_path: Path, report: dict[str, object]) -> None:
				events.append("publish")
				transport = report["transport"]
				self.assertEqual(transport["authority"], "invocation_owned")
				self.assertTrue(transport["dynamic_port"])
				self.assertFalse(transport["ambient_connect_allowed"])
				self.assertTrue(transport["process_boundary_quiescent"])
				self.assertEqual(transport["server_pid"], 4321)
				self.assertEqual(transport["listener_pid"], 4321)
				self.assertTrue(transport["listener_identity_verified"])

			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
				"--output-json",
				str(output_path),
				"--format",
				"json",
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			) as create_owned, mock.patch.object(
				gdscript_lsp_diagnostics,
				"_connect_verified_owned_lsp_client",
				side_effect=lambda *_args: (
					events.append("owner_verified") or (client, 4321, 4321)
				),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"LspClient",
				return_value=client,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_initialize_lsp",
				side_effect=lambda *_args, **_kwargs: events.append("initialize"),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_verify_lsp_workspace",
				side_effect=lambda *_args, **_kwargs: (
					events.append("workspace_probe")
					or (project_root / "addons/gf/variant/gf_variant_data.gd").as_uri()
				),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_scan_files",
				side_effect=lambda *_args, **_kwargs: events.append("scan") or ([], []),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_write_json",
				side_effect=publish,
			), contextlib.redirect_stdout(io.StringIO()):
				exit_code = gdscript_lsp_diagnostics.main()

		self.assertEqual(exit_code, 0)
		self.assertEqual(
			events,
			[
				"owner_verified",
				"initialize",
				"workspace_probe",
				"scan",
				"stop",
				"publish",
			],
		)
		owned_process.start.assert_called_once_with()
		self.assertEqual(create_owned.call_args.args[2], 49152)

	def test_connect_or_spawn_fallback_reports_actual_invocation_owned_authority(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			output_path = project_root / "report.json"
			result = gf_process_supervisor.SupervisedProcessResult(
				return_code=1,
				stdout="",
				stderr="",
				timed_out=False,
				duration_seconds=0.1,
				pid=4321,
				cancelled=True,
				process_boundary_quiescent=True,
			)
			owned_process = mock.Mock()
			owned_process.command = ("C:/fixture/godot.exe", "--headless")
			owned_process.has_lease = True
			owned_process.operation_deadline = time.perf_counter() + 10.0
			owned_process.stop.return_value = result
			client = mock.Mock()
			published_reports: list[dict[str, object]] = []
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--connect-or-spawn",
				"--port",
				"6005",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
				"--output-json",
				str(output_path),
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_wait_for_port",
				return_value=False,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_connect_verified_owned_lsp_client",
				return_value=(client, 4321, 4321),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_initialize_lsp",
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_verify_lsp_workspace",
				return_value=(project_root / "fixture.gd").as_uri(),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_scan_files",
				return_value=([], []),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_write_json",
				side_effect=lambda _path, report: published_reports.append(report),
			), contextlib.redirect_stdout(io.StringIO()):
				exit_code = gdscript_lsp_diagnostics.main()

		self.assertEqual(exit_code, 0)
		self.assertEqual(len(published_reports), 1)
		transport = published_reports[0]["transport"]
		self.assertEqual(transport["authority"], "invocation_owned")
		self.assertEqual(transport["configured_port"], 6005)
		self.assertEqual(transport["port"], 49152)
		self.assertTrue(transport["dynamic_port"])
		self.assertTrue(transport["ambient_connect_allowed"])
		self.assertTrue(transport["listener_identity_verified"])
		owned_process.stop.assert_called_once_with()

	def test_authoritative_lsp_cleanup_debt_blocks_report_publication(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			owned_process = mock.Mock()
			cleanup_error = gf_process_supervisor.SupervisedProcessCleanupError(
				"fixture cleanup debt"
			)
			owned_process.stop.side_effect = cleanup_error
			client = mock.Mock()
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
				"--output-json",
				str(project_root / "report.json"),
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_connect_verified_owned_lsp_client",
				return_value=(client, 4321, 4321),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"LspClient",
				return_value=client,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_initialize_lsp",
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_verify_lsp_workspace",
				return_value=(project_root / "fixture.gd").as_uri(),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_scan_files",
				return_value=([], []),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_write_json",
			) as publish:
				with self.assertRaises(
					gf_process_supervisor.SupervisedProcessCleanupError
				) as raised:
					gdscript_lsp_diagnostics.main()
			self.assertIs(raised.exception, cleanup_error)
			publish.assert_not_called()

	def test_authoritative_lsp_double_failure_preserves_the_scan_root_cause(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			project_root = Path(temporary_directory).resolve()
			(project_root / "fixture.gd").write_text("extends Node\n", encoding="utf-8")
			owned_process = mock.Mock()
			cleanup_error = gf_process_supervisor.SupervisedProcessCleanupError(
				"fixture cleanup debt"
			)
			owned_process.stop.side_effect = cleanup_error
			client = mock.Mock()
			scan_error = gdscript_lsp_diagnostics.LspProtocolError("fixture scan root cause")
			argv = [
				"gdscript_lsp_diagnostics.py",
				"--project-root",
				str(project_root),
				"--spawn-lsp",
				"--port",
				"0",
				"--startup-timeout",
				"1",
				"--lsp-process-timeout",
				"2",
				"--include",
				"fixture.gd",
			]
			with mock.patch.object(sys, "argv", argv), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_reserve_local_port",
				return_value=49152,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_create_owned_godot_lsp",
				return_value=owned_process,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_connect_verified_owned_lsp_client",
				return_value=(client, 4321, 4321),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"LspClient",
				return_value=client,
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_initialize_lsp",
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_verify_lsp_workspace",
				return_value=(project_root / "fixture.gd").as_uri(),
			), mock.patch.object(
				gdscript_lsp_diagnostics,
				"_scan_files",
				side_effect=scan_error,
			):
				with self.assertRaises(gdscript_lsp_diagnostics.LspOperationCleanupError) as raised:
					gdscript_lsp_diagnostics.main()
		self.assertIs(raised.exception.operation_error, scan_error)
		self.assertIs(raised.exception.cleanup_error, cleanup_error)
		self.assertIs(raised.exception.__cause__, scan_error)
		self.assertIn("fixture scan root cause", str(raised.exception))
		self.assertIn("fixture cleanup debt", str(raised.exception))


class McpBoundaryTests(unittest.TestCase):
	def _tool_request(self, request_id: int, name: str, arguments: dict[str, object]) -> dict[str, object]:
		return {
			"jsonrpc": "2.0",
			"id": request_id,
			"method": "tools/call",
			"params": {"name": name, "arguments": arguments},
		}

	def test_tool_arguments_enforce_advertised_schema(self) -> None:
		too_large = gf_mcp_server.handle_message(
			self._tool_request(1, "gf_api_search", {"query": "x", "limit": 81})
		)
		self.assertEqual(too_large["error"]["code"], -32602)
		extra = gf_mcp_server.handle_message(
			self._tool_request(2, "gf_api_search", {"query": "x", "unexpected": True})
		)
		self.assertEqual(extra["error"]["code"], -32602)
		empty_checks = gf_mcp_server.handle_message(
			self._tool_request(3, "gf_run_checks", {"checks": []})
		)
		self.assertEqual(empty_checks["error"]["code"], -32602)

	def test_run_checks_schema_uses_catalog_action_names(self) -> None:
		run_checks = next(
			tool for tool in gf_mcp_server.list_tools()
			if tool["name"] == "gf_run_checks"
		)
		check_enum = run_checks["inputSchema"]["properties"]["checks"]["items"][
			"enum"
		]
		self.assertEqual(
			check_enum,
			sorted(gf_maintenance.VALIDATION_ACTION_NAMES),
		)

	def test_request_decoder_is_bounded_strict_and_object_only(self) -> None:
		with self.assertRaises(gf_mcp_server.McpRequestError):
			gf_mcp_server.decode_request_bytes(b"[]\n")
		with self.assertRaises(gf_mcp_server.McpRequestError):
			gf_mcp_server.decode_request_bytes(b'{"jsonrpc":"2.0","x":NaN}\n')
		deep_value: object = None
		for _index in range(gf_mcp_server.MAX_MCP_JSON_DEPTH + 1):
			deep_value = [deep_value]
		with self.assertRaises(gf_mcp_server.McpRequestError):
			gf_mcp_server.decode_request_bytes(
				json.dumps({"jsonrpc": "2.0", "method": "ping", "params": {"value": deep_value}}).encode("utf-8")
			)
		with self.assertRaises(gf_mcp_server.McpRequestError):
			gf_mcp_server.decode_request_bytes(
				json.dumps({
					"jsonrpc": "2.0",
					"method": "ping",
					"params": {"value": "x" * (gf_mcp_server.MAX_MCP_STRING_BYTES + 1)},
				}).encode("utf-8")
			)
		oversized = io.BytesIO(b"x" * (gf_mcp_server.MAX_MCP_REQUEST_BYTES + 1))
		with self.assertRaises(gf_mcp_server.McpRequestError):
			gf_mcp_server.read_request_bytes(oversized)

	def test_each_mcp_request_starts_with_a_fresh_api_cache(self) -> None:
		gf_maintenance._API_CACHE = None
		with mock.patch.object(gf_maintenance, "collect_api_scripts", return_value=[]) as collect:
			gf_mcp_server.handle_message(
				self._tool_request(1, "gf_api_search", {"query": "first"})
			)
			gf_mcp_server.handle_message(
				self._tool_request(2, "gf_api_search", {"query": "second"})
			)
		self.assertEqual(collect.call_count, 2)

	def test_mcp_text_serializer_rejects_non_finite_results(self) -> None:
		with self.assertRaises(ValueError):
			gf_mcp_server.tool_result({"value": float("nan")})

	def test_stdio_server_applies_validation_and_emits_strict_json(self) -> None:
		requests = b"\n".join([
			b'{"jsonrpc":"2.0","id":1,"method":"ping"}',
			b'{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"gf_api_search","arguments":{"query":"x","limit":81}}}',
		]) + b"\n"
		completed = subprocess.run(
			[sys.executable, str(TOOLS_ROOT / "gf_mcp_server.py")],
			input=requests,
			cwd=ROOT,
			capture_output=True,
			check=False,
			timeout=10.0,
		)
		self.assertEqual(completed.returncode, 0, completed.stderr.decode("utf-8"))
		responses = [json.loads(line) for line in completed.stdout.decode("utf-8").splitlines()]
		self.assertEqual(responses[0]["id"], 1)
		self.assertEqual(responses[0]["result"], {})
		self.assertEqual(responses[1]["id"], 2)
		self.assertEqual(responses[1]["error"]["code"], -32602)
		self.assertEqual(completed.stderr, b"")


class GutShardPlanIntegrationTests(unittest.TestCase):
	OBSERVATION_NONCE = "a" * 64
	INVENTORY = (
		"res://tests/gf_core/maintenance/test_alpha.gd",
		"res://tests/gf_core/kernel/test_beta.gd",
	)
	MANIFEST = {
		"schema_version": 1,
		"inventory_root": "res://tests/gf_core",
		"balancing_basis": "bootstrap_unweighted",
		"shards": [
			{
				"name": "gut-contracts",
				"role": "contracts",
				"scripts": [INVENTORY[0]],
			},
			{
				"name": "gut-lane-a",
				"role": "lane",
				"scripts": [INVENTORY[1]],
			},
		],
	}

	def _prepared_output(self) -> mock.Mock:
		invocation_directory = (
			ROOT / "build/gut-sharding" / self.OBSERVATION_NONCE
		)
		return mock.Mock(
			path=invocation_directory / "gut-authoritative.xml",
			provenance_path=(
				invocation_directory / "gut-authoritative-provenance.json"
			),
			nonce=self.OBSERVATION_NONCE,
			invocation_directory=invocation_directory,
		)

	def _manifest_patches(self) -> tuple[mock._patch, mock._patch, mock._patch]:
		return (
			mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"discover_gut_test_scripts",
				return_value=self.INVENTORY,
			),
			mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"load_and_validate_manifest",
				return_value=self.MANIFEST,
			),
			mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"canonical_digest",
				return_value="a" * 64,
			),
		)

	def _observation_report(self) -> dict[str, object]:
		return {
			"schema_version": 1,
			"observation_only": True,
			"execution_changed": False,
			"skip_count": 0,
			"reuse_count": 0,
			"shards": [
				{
					"name": "gut-contracts",
					"role": "contracts",
					"script_count": 1,
					"test_count": 2,
					"duration_seconds": 1.0,
				},
				{
					"name": "gut-lane-a",
					"role": "lane",
					"script_count": 1,
					"test_count": 2,
					"duration_seconds": 2.0,
				},
			],
		}

	def test_manifest_only_mode_never_runs_or_mutates_authoritative_gut(self) -> None:
		canonical_gut = list(gf_maintenance.CHECK_DEFINITIONS["gut"])
		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		with discover_patch, manifest_patch, digest_patch, mock.patch.object(
			gf_maintenance,
			"run_command",
		) as run_command:
			report = gf_maintenance.gut_shard_plan()
		self.assertTrue(report["ok"])
		self.assertEqual(report["mode"], "manifest_only")
		self.assertFalse(report["execution"]["performed"])
		self.assertEqual(report["execution"]["gut_run_count"], 0)
		self.assertEqual(
			[
				report["observation_policy"]["skip_count"],
				report["observation_policy"]["cache_read_count"],
				report["observation_policy"]["cache_write_count"],
				report["observation_policy"]["reuse_count"],
			],
			[0, 0, 0, 0],
		)
		self.assertEqual(gf_maintenance.CHECK_DEFINITIONS["gut"], canonical_gut)
		run_command.assert_not_called()

	def test_existing_junit_is_diagnostic_only_and_rejected_as_observation(self) -> None:
		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		junit_report = {
			"input_complete": False,
			"script_count": 2,
			"test_count": 4,
			"scripts": [],
		}
		observed_identity: tuple[int, int, int, int, int, int] | None = None
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			junit_path = fixture_root / "build/gut-sharding/existing.xml"
			junit_path.parent.mkdir(parents=True)
			junit_path.write_text("fixture", encoding="utf-8")
			observed_identity = (
				gf_maintenance.gf_gut_sharding.stable_file_identity(junit_path.lstat())
			)
			with discover_patch, manifest_patch, digest_patch, mock.patch.object(
				gf_maintenance,
				"ROOT",
				fixture_root,
			), mock.patch.object(
				gf_maintenance,
				"validate_gut_shard_junit_input_path",
				return_value=junit_path,
			), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"parse_gut_junit_xml",
				return_value=junit_report,
			) as parse_junit, mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"build_observation_report",
			) as build_observation, mock.patch.object(
				gf_maintenance,
				"run_command",
			) as run_command:
				report = gf_maintenance.gut_shard_plan(
					junit_path="build/gut-sharding/existing.xml"
				)
		self.assertFalse(report["ok"])
		self.assertEqual(report["junit"], junit_report)
		self.assertNotIn("observation", report)
		self.assertEqual(
			[item["kind"] for item in report["issues"]],
			["gut_shard_observation_junit_rejected"],
		)
		self.assertEqual(parse_junit.call_args.args, (junit_path,))
		self.assertEqual(parse_junit.call_args.kwargs["expected_scripts"], self.INVENTORY)
		self.assertEqual(
			parse_junit.call_args.kwargs["expected_file_identity"],
			observed_identity,
		)
		self.assertNotIn("trusted_unfiltered_run", parse_junit.call_args.kwargs)
		self.assertNotIn("provenance_path", parse_junit.call_args.kwargs)
		build_observation.assert_not_called()
		run_command.assert_not_called()

	def test_explicit_run_executes_import_and_authoritative_gut_once(self) -> None:
		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		canonical_gut = list(gf_maintenance.CHECK_DEFINITIONS["gut"])
		prepared_output = self._prepared_output()
		junit_output = prepared_output.path
		import_result = gf_maintenance.CommandResult(
			name="godot_import",
			command=list(gf_maintenance.CHECK_DEFINITIONS["godot_import"]),
			exit_code=0,
			stdout="",
			stderr="",
		)
		gut_result = gf_maintenance.CommandResult(
			name="gut",
			command=canonical_gut,
			exit_code=0,
			stdout="",
			stderr="",
			gut_lifecycle_report={"ok": True},
		)
		with discover_patch, manifest_patch, digest_patch, mock.patch.object(
			gf_maintenance,
			"prepare_gut_shard_junit_output",
			return_value=prepared_output,
		), mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=[import_result, gut_result],
		) as run_command, mock.patch.object(
			gf_maintenance,
			"parse_published_gut_shard_junit",
			return_value={"input_complete": True, "script_count": 2, "scripts": []},
		) as parse_junit, mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"build_observation_report",
			return_value=self._observation_report(),
		) as build_observation:
			report = gf_maintenance.gut_shard_plan(run_gut=True)
		self.assertTrue(report["ok"])
		self.assertEqual(report["execution"]["gut_run_count"], 1)
		self.assertTrue(report["execution"]["result_accepted"])
		self.assertEqual(run_command.call_count, 2)
		self.assertEqual(run_command.call_args_list[0].args[0], "godot_import")
		self.assertNotIn("environment", run_command.call_args_list[0].kwargs)
		gut_call = run_command.call_args_list[1]
		self.assertEqual(gut_call.args[0], "gut")
		self.assertEqual(
			gut_call.kwargs["environment"][
				gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT
			],
			self.OBSERVATION_NONCE,
		)
		self.assertEqual(
			gut_call.kwargs["environment"][
				gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT
			],
			(
				"res://build/gut-sharding/"
				f"{self.OBSERVATION_NONCE}/gut-authoritative-provenance.json"
			),
		)
		self.assertEqual(
			gut_call.args[1][:-1],
			gf_maintenance.gut_shard_observation_command(
				canonical_gut,
				self.OBSERVATION_NONCE,
				"gut",
			),
		)
		self.assertEqual(
			gut_call.args[1][-1:],
			[
				f"-gjunit_xml_file={junit_output.as_posix()}",
			],
		)
		self.assertEqual(
			run_command.call_args_list[1].args[2],
			gf_maintenance.GUT_SHARD_OBSERVATION_TIMEOUT_SECONDS,
		)
		self.assertEqual(gf_maintenance.CHECK_DEFINITIONS["gut"], canonical_gut)
		parse_junit.assert_called_once_with(
			prepared_output,
			self.INVENTORY,
		)
		build_observation.assert_called_once()
		self.assertTrue(report["observation_policy"]["writes_ignored_state"])
		self.assertEqual(
			report["execution"]["junit_path"],
			f"build/gut-sharding/{self.OBSERVATION_NONCE}/gut-authoritative.xml",
		)
		self.assertEqual(
			report["execution"]["provenance_path"],
			(
				f"build/gut-sharding/{self.OBSERVATION_NONCE}/"
				"gut-authoritative-provenance.json"
			),
		)

	def test_authoritative_gut_command_rejects_filtered_missing_or_duplicate_flags(self) -> None:
		canonical_gut = list(gf_maintenance.CHECK_DEFINITIONS["gut"])
		invalid_commands = {
			"filtered_script": [
				*canonical_gut,
				"-gtest=res://tests/gf_core/kernel/test_beta.gd",
			],
			"filtered_testcase": [*canonical_gut, "-gunit_test_name=test_selected"],
			"filtered_inner_class": [*canonical_gut, "-ginner_class=TestSelected"],
			"filtered_name": [*canonical_gut, "-gselect=selected"],
			"filtered_config": [
				(
					"-gconfig=res://build/gut-sharding/filtered.json"
					if argument == gf_maintenance.GUT_SHARD_CONFIG_DISABLED_ARGUMENT
					else argument
				)
				for argument in canonical_gut
			],
			"missing_recursive_flag": [
				argument
				for argument in canonical_gut
				if argument != "-ginclude_subdirs"
			],
			"missing_directory_flag": [
				argument
				for argument in canonical_gut
				if argument != gf_maintenance.GUT_SHARD_FULL_DIRECTORY_ARGUMENT
			],
			"duplicate_recursive_flag": [*canonical_gut, "-ginclude_subdirs"],
			"duplicate_directory_flag": [
				*canonical_gut,
				gf_maintenance.GUT_SHARD_FULL_DIRECTORY_ARGUMENT,
			],
			"duplicate_managed_log": [
				*canonical_gut,
				"--log-file",
				gf_maintenance.godot_log_path("duplicate"),
			],
			"preexisting_junit_flag": [
				*canonical_gut,
				"-gjunit_xml_file=build/gut-sharding/unowned.xml",
			],
		}
		for case_name, invalid_command in invalid_commands.items():
			with self.subTest(case=case_name), mock.patch.dict(
				gf_maintenance.CHECK_DEFINITIONS,
				{"gut": invalid_command},
			), self.assertRaises(ValueError):
				gf_maintenance.authoritative_gut_shard_observation_command(
					ROOT / "build/gut-sharding" / self.OBSERVATION_NONCE / "gut-authoritative.xml",
					self.OBSERVATION_NONCE,
				)

	def test_authoritative_gut_observation_environment_replaces_folded_aliases(
		self,
	) -> None:
		invocation_directory = (
			ROOT / "build/gut-sharding" / self.OBSERVATION_NONCE
		)
		output = gf_maintenance.GutShardJunitOutput(
			path=invocation_directory / "gut-authoritative.xml",
			provenance_path=(
				invocation_directory / "gut-authoritative-provenance.json"
			),
			nonce=self.OBSERVATION_NONCE,
			root=invocation_directory.parent,
			root_identity=mock.Mock(),
			invocation_directory=invocation_directory,
			invocation_identity=mock.Mock(),
		)
		real_setter = gf_executable_resolution.set_owned_environment_value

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

		ambient = {
			"FROZEN_MARKER": "captured",
			gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT.swapcase(): (
				"ambient-nonce"
			),
			gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT.swapcase(): (
				"res://ambient.json"
			),
		}
		with mock.patch.object(
			gf_maintenance.os,
			"environ",
			ambient,
		), mock.patch.object(
			gf_maintenance,
			"set_owned_environment_value",
			side_effect=set_as_windows,
		):
			environment = gf_maintenance.gut_shard_observation_environment(output)

		self.assertEqual(environment["FROZEN_MARKER"], "captured")
		for environment_name in (
			gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT,
			gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT,
		):
			self.assertEqual(
				[
					key
					for key in environment
					if key.casefold() == environment_name.casefold()
				],
				[environment_name],
			)
		self.assertEqual(
			environment[gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT],
			self.OBSERVATION_NONCE,
		)

	def test_run_command_forwards_explicit_observation_environment(self) -> None:
		environment = {
			gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT: (
				self.OBSERVATION_NONCE
			),
			gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT: (
				"res://build/gut-sharding/owned/provenance.json"
			),
		}
		process_result = mock.Mock(
			timed_out=False,
			process_boundary_quiescent=True,
			return_code=0,
			stdout="",
			stderr="",
			duration_seconds=0.1,
			pid=123,
			notes=(),
		)
		resolved_godot = str((ROOT / "resolved-godot").resolve())
		expected_result = gf_maintenance.CommandResult(
			name="gut",
			command=[resolved_godot],
			exit_code=0,
			stdout="",
			stderr="",
		)
		with mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			return_value=gf_maintenance.CommandIdentity(
				declared=("godot",),
				effective=(resolved_godot,),
			),
		) as resolve_command, mock.patch.object(
			gf_maintenance,
			"prepare_command_log_paths",
			return_value=[],
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=process_result,
		) as run_process, mock.patch.object(
			gf_maintenance,
			"completed_command_result",
			return_value=expected_result,
		):
			result = gf_maintenance.run_command(
				"gut",
				["godot"],
				1200.0,
				environment=environment,
			)

		self.assertIs(result, expected_result)
		resolve_command.assert_called_once_with(
			["godot"],
			environment=environment,
			cwd=ROOT,
		)
		resolved_environment = resolve_command.call_args.kwargs["environment"]
		dispatched_environment = run_process.call_args.kwargs["environment"]
		self.assertEqual(resolved_environment, environment)
		self.assertIsNot(resolved_environment, environment)
		self.assertIs(dispatched_environment, resolved_environment)

	def test_run_command_consumes_frozen_identity_without_resolving_again(self) -> None:
		environment = {"PATH": "fixture-path"}
		resolved_godot = str((ROOT / "fixture-godot.exe").resolve())
		identity = gf_maintenance.CommandIdentity(
			declared=("godot", "--headless"),
			effective=(resolved_godot, "--headless"),
		)
		process_result = mock.Mock(
			timed_out=False,
			process_boundary_quiescent=True,
			return_code=0,
			stdout="",
			stderr="",
			duration_seconds=0.1,
			pid=123,
			notes=(),
		)
		with mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			side_effect=AssertionError("frozen identities must not be resolved twice"),
		) as resolve_command, mock.patch.object(
			gf_maintenance,
			"prepare_command_log_paths",
			return_value=[],
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=process_result,
		) as run_process:
			result = gf_maintenance.run_command(
				"gut",
				identity,
				1200.0,
				environment=environment,
			)

		resolve_command.assert_not_called()
		self.assertEqual(result.command, list(identity.effective))
		self.assertEqual(run_process.call_args.args[0], list(identity.effective))

	def test_command_identity_resolves_generic_executable_from_frozen_path(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory).resolve()
			ambient_bin = root / "ambient"
			frozen_bin = root / "frozen"
			ambient_bin.mkdir()
			frozen_bin.mkdir()
			executable_name = "fixture-tool.exe" if os.name == "nt" else "fixture-tool"
			ambient_tool = ambient_bin / executable_name
			frozen_tool = frozen_bin / executable_name
			for executable in (ambient_tool, frozen_tool):
				executable.write_bytes(b"fixture")
				if os.name != "nt":
					executable.chmod(0o755)
			environment = {
				"PATH": str(frozen_bin),
				"PATHEXT": ".EXE",
			}
			with patched_environment(
				{"PATH": str(ambient_bin)},
				clear=True,
			):
				identity = gf_godot_process.resolve_command_identity(
					["fixture-tool", "--version"],
					environment=environment,
					cwd=root,
				)

		self.assertEqual(identity.declared, ("fixture-tool", "--version"))
		self.assertEqual(
			identity.effective,
			(str(frozen_tool.resolve()), "--version"),
		)

	def test_generic_command_resolution_rejects_folded_windows_path_ambiguity(
		self,
	) -> None:
		real_resolver = gf_executable_resolution.resolve_frozen_executable

		def resolve_as_windows(
			candidate: str,
			*,
			environment: dict[str, str],
			cwd: Path,
		) -> str:
			return real_resolver(
				candidate,
				environment=environment,
				cwd=cwd,
				platform_name="nt",
			)

		with mock.patch.object(
			gf_godot_process,
			"resolve_frozen_executable",
			side_effect=resolve_as_windows,
		), self.assertRaises(
			gf_executable_resolution.EnvironmentNameAmbiguityError
		):
			gf_godot_process.resolve_command_identity(
				["fixture-tool"],
				environment={"PATH": "first", "Path": "second"},
				cwd=ROOT,
			)

	def test_run_command_unresolved_generic_executable_is_zero_dispatch(self) -> None:
		with mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			side_effect=AssertionError(
				"Unresolved generic commands must not reach the supervisor."
			),
		) as supervisor:
			result = gf_maintenance.run_command(
				"diff",
				["fixture-missing-tool", "--check"],
				10.0,
				environment={
					"PATH": "",
					"PATHEXT": ".EXE",
					"NoDefaultCurrentDirectoryInExePath": "1",
				},
			)

		self.assertEqual(result.exit_code, 127)
		self.assertEqual(result.execution, "not_started")
		self.assertEqual(
			result.command,
			[
				gf_maintenance.UNRESOLVED_EXECUTABLE_SENTINEL,
				"--check",
			],
		)
		supervisor.assert_not_called()

	def test_godot_resolver_uses_supplied_path_and_cwd_not_ambient_path(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			ambient_bin = root / "ambient"
			frozen_bin = root / "frozen"
			ambient_bin.mkdir()
			frozen_bin.mkdir()
			executable_name = "godot.exe" if os.name == "nt" else "godot"
			ambient_godot = ambient_bin / executable_name
			frozen_godot = frozen_bin / executable_name
			for executable in (ambient_godot, frozen_godot):
				executable.write_bytes(b"fixture")
				if os.name != "nt":
					executable.chmod(0o755)
			environment = {
				"PATH": "frozen",
				"PATHEXT": ".EXE",
			}
			with patched_environment({"PATH": str(ambient_bin)}):
				resolved = gf_maintenance.resolve_godot_executable(
					environment=environment,
					cwd=root,
				)

		self.assertEqual(resolved, str(frozen_godot.resolve()))

	def test_posix_resolver_distinguishes_missing_and_empty_path(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			executable = root / "fixture-tool"
			executable.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
			executable.chmod(0o755)

			resolved = gf_executable_resolution.resolve_frozen_executable(
				"fixture-tool",
				environment={"PATH": ""},
				cwd=root,
				platform_name="posix",
			)
			with self.assertRaises(
				gf_executable_resolution.ExecutableResolutionError
			):
				gf_executable_resolution.resolve_frozen_executable(
					"fixture-tool",
					environment={},
					cwd=root,
					platform_name="posix",
				)

		self.assertEqual(resolved, str(executable.resolve()))

	def test_posix_resolver_rejects_non_executable_targets(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			executable = root / "fixture-tool"
			executable.write_bytes(b"fixture")
			with mock.patch.object(
				gf_executable_resolution.os,
				"access",
				return_value=False,
			) as access, self.assertRaises(
				gf_executable_resolution.ExecutableResolutionError
			):
				gf_executable_resolution.resolve_frozen_executable(
					"fixture-tool",
					environment={"PATH": ""},
					cwd=root,
					platform_name="posix",
				)

		access.assert_called_once_with(executable, os.X_OK)

	def test_frozen_resolver_rejects_relative_cwd_before_filesystem_io(self) -> None:
		with mock.patch.object(
			Path,
			"is_file",
			side_effect=AssertionError("relative cwd must fail before executable lookup"),
		) as is_file, self.assertRaisesRegex(ValueError, "absolute cwd"):
			gf_executable_resolution.resolve_frozen_executable(
				"fixture-tool",
				environment={"PATH": ""},
				cwd=Path("relative-cwd"),
				platform_name="posix",
			)

		is_file.assert_not_called()

	def test_windows_resolver_reads_path_and_pathext_case_insensitively(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			path_bin = root / "path-bin"
			path_bin.mkdir()
			executable = path_bin / "fixture-tool.TOOL"
			executable.write_bytes(b"fixture")

			resolved = gf_executable_resolution.resolve_frozen_executable(
				"fixture-tool",
				environment={
					"Path": str(path_bin),
					"Pathext": ".TOOL",
					"NoDefaultCurrentDirectoryInExePath": "1",
				},
				cwd=root,
				platform_name="nt",
			)

		self.assertEqual(resolved, str(executable.resolve()))

	def test_owned_environment_write_uses_target_platform_name_semantics(self) -> None:
		canonical_name = gf_maintenance.GODOT_EXECUTABLE_ENV_VAR
		mixed_name = "gF_GoDoT_ExEcUtAbLe"
		environment = {mixed_name: "old-value", "UNCHANGED": "fixture"}
		gf_executable_resolution.set_owned_environment_value(
			environment,
			canonical_name,
			"first-value",
			platform_name="nt",
		)
		gf_executable_resolution.set_owned_environment_value(
			environment,
			canonical_name,
			"second-value",
			platform_name="nt",
		)

		self.assertEqual(environment[canonical_name], "second-value")
		self.assertEqual(environment["UNCHANGED"], "fixture")
		self.assertEqual(
			[
				key
				for key in environment
				if key.casefold() == canonical_name.casefold()
			],
			[canonical_name],
		)

		ambiguous = {
			canonical_name: "canonical",
			mixed_name: "mixed",
		}
		before = dict(ambiguous)
		with self.assertRaisesRegex(
			gf_executable_resolution.EnvironmentNameAmbiguityError,
			f"ambiguous {canonical_name}",
		):
			gf_executable_resolution.set_owned_environment_value(
				ambiguous,
				canonical_name,
				"replacement",
				platform_name="nt",
			)
		self.assertEqual(ambiguous, before)

		posix_environment = {
			canonical_name: "canonical",
			mixed_name: "distinct-posix-name",
		}
		gf_executable_resolution.set_owned_environment_value(
			posix_environment,
			canonical_name,
			"replacement",
			platform_name="posix",
		)
		self.assertEqual(posix_environment[canonical_name], "replacement")
		self.assertEqual(posix_environment[mixed_name], "distinct-posix-name")

	def test_owned_environment_removal_uses_target_platform_name_semantics(
		self,
	) -> None:
		canonical_name = gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT
		mixed_name = canonical_name.swapcase()
		windows_environment = {
			canonical_name: "canonical",
			mixed_name: "mixed",
			"UNCHANGED": "fixture",
		}
		gf_executable_resolution.remove_owned_environment_value(
			windows_environment,
			canonical_name,
			platform_name="nt",
		)
		self.assertEqual(windows_environment, {"UNCHANGED": "fixture"})

		posix_environment = {
			canonical_name: "canonical",
			mixed_name: "distinct-posix-name",
		}
		gf_executable_resolution.remove_owned_environment_value(
			posix_environment,
			canonical_name,
			platform_name="posix",
		)
		self.assertNotIn(canonical_name, posix_environment)
		self.assertEqual(posix_environment[mixed_name], "distinct-posix-name")

	def test_windows_resolver_expands_dotted_bare_command_stems(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			path_bin = root / "path-bin"
			path_bin.mkdir()
			stem = "Godot_v4.5-stable_win64"
			executable = path_bin / f"{stem}.EXE"
			executable.write_bytes(b"fixture")

			resolved = gf_executable_resolution.resolve_frozen_executable(
				stem,
				environment={
					"PATH": str(path_bin),
					"PATHEXT": ".EXE",
					"NoDefaultCurrentDirectoryInExePath": "1",
				},
				cwd=root,
				platform_name="nt",
			)

		self.assertEqual(resolved, str(executable.resolve()))

	def test_windows_godot_override_name_is_case_insensitive(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			override = root / "custom-godot.exe"
			override.write_bytes(b"fixture")

			resolved = gf_maintenance.resolve_godot_executable(
				"missing-godot",
				environment={
					"gf_godot_executable": str(override),
					"Path": "",
					"Pathext": ".BAT",
					"NoDefaultCurrentDirectoryInExePath": "1",
				},
				cwd=root,
				platform_name="nt",
			)

		self.assertEqual(resolved, str(override.resolve()))

	def test_windows_godot_override_preserves_environment_ambiguity(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
		with self.assertRaises(
			gf_executable_resolution.EnvironmentNameAmbiguityError
		) as raised:
				gf_maintenance.resolve_godot_executable(
					environment={
						gf_maintenance.GODOT_EXECUTABLE_ENV_VAR: "first.exe",
						"gF_GoDoT_ExEcUtAbLe": "second.exe",
						"PATH": "",
					},
					cwd=root,
					platform_name="nt",
				)

		self.assertIsNone(raised.exception.__cause__)

	def test_windows_explicit_pins_are_exact_and_ignore_pathext(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			pinned_root = root / "pinned"
			pinned_root.mkdir()
			for relative_candidate in (
				"pinned/tool.exe",
				"pinned/tool-without-extension",
			):
				with self.subTest(candidate=relative_candidate):
					exact_target = root / relative_candidate
					exact_target.write_bytes(b"exact fixture")
					decoy = exact_target.with_name(f"{exact_target.name}.BAT")
					decoy.write_bytes(b"PATHEXT decoy")

					resolved = gf_executable_resolution.resolve_frozen_executable(
						relative_candidate,
						environment={"PATH": "", "PATHEXT": ".BAT"},
						cwd=root,
						platform_name="nt",
					)

				self.assertEqual(resolved, str(exact_target.resolve()))

	def test_resolver_rejects_candidates_without_file_names_before_io(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			Path,
			"is_file",
			side_effect=AssertionError(
				"directory-only candidates must fail before executable lookup"
			),
		) as is_file:
			root = Path(temporary_directory)
			for platform_name, candidates in (
				("posix", (".", "..", "./", "/")),
				("nt", (".", "..", ".\\", "\\", "C:\\")),
			):
				for candidate in candidates:
					with self.subTest(
						platform=platform_name,
						candidate=candidate,
					), self.assertRaises(
						gf_executable_resolution.ExecutableResolutionError
					):
						gf_executable_resolution.resolve_frozen_executable(
							candidate,
							environment={"PATH": ""},
							cwd=root,
							platform_name=platform_name,
						)

		is_file.assert_not_called()

	def test_windows_resolver_rejects_ambiguous_environment_names_before_io(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			path_bin = root / "bin"
			path_bin.mkdir()
			(path_bin / "godot.exe").write_bytes(b"decoy")
			(path_bin / "godot.cmd").write_bytes(b"decoy")
			cases = (
				(
					"PATH",
					{
						"PATH": str(path_bin),
						"Path": str(path_bin),
						"PATHEXT": ".exe",
					},
				),
				(
					"PATHEXT",
					{
						"PATH": str(path_bin),
						"PATHEXT": ".exe",
						"Pathext": ".cmd",
					},
				),
				(
					"NoDefaultCurrentDirectoryInExePath",
					{
						"PATH": str(path_bin),
						"PATHEXT": ".exe",
						"NoDefaultCurrentDirectoryInExePath": "1",
						"nodefaultcurrentdirectoryinexepath": "",
					},
				),
			)
			real_resolver = gf_godot_process.resolve_godot_executable

			def resolve_as_windows(
				configured: str = "godot",
				*,
				environment: dict[str, str],
				cwd: Path,
				platform_name: str | None = None,
			) -> str:
				return real_resolver(
					configured,
					environment=environment,
					cwd=cwd,
					platform_name="nt",
				)

			for environment_name, environment in cases:
				with self.subTest(
					environment_name=environment_name,
				), mock.patch.object(
					Path,
					"is_file",
					side_effect=AssertionError(
						"ambiguous Windows environment names must fail before executable lookup"
					),
				) as is_file, self.assertRaisesRegex(
					gf_executable_resolution.EnvironmentNameAmbiguityError,
					f"ambiguous {environment_name}",
				):
					gf_executable_resolution.resolve_frozen_executable(
						"godot",
						environment=environment,
						cwd=root,
						platform_name="nt",
					)

				is_file.assert_not_called()

				with self.subTest(
					environment_name=f"{environment_name}_dispatch",
				), mock.patch.object(
					gf_maintenance,
					"ROOT",
					root,
				), mock.patch.object(
					gf_godot_process,
					"resolve_godot_executable",
					side_effect=resolve_as_windows,
				), mock.patch.object(
					gf_maintenance,
					"run_supervised_process",
					side_effect=AssertionError(
						"ambiguous Windows environment names must fail before dispatch"
					),
				) as supervisor, self.assertRaisesRegex(
					gf_executable_resolution.EnvironmentNameAmbiguityError,
					f"ambiguous {environment_name}",
				):
					gf_maintenance.run_command(
						"gut",
						["godot", "--headless"],
						10.0,
						environment=environment,
					)

				supervisor.assert_not_called()

	def test_windows_godot_resolver_binds_bare_command_found_only_in_cwd(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			cwd_godot = root / "godot.exe"
			cwd_godot.write_bytes(b"fixture")

			resolved = gf_maintenance.resolve_godot_executable(
				environment={"PATH": "", "PATHEXT": ".exe"},
				platform_name="nt",
				cwd=root,
			)

		self.assertEqual(resolved, str(cwd_godot.resolve()))

	def test_windows_godot_resolver_honors_default_cwd_search_suppression(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			path_bin = root / "path-bin"
			path_bin.mkdir()
			cwd_godot = root / "godot.exe"
			path_godot = path_bin / "godot.exe"
			cwd_godot.write_bytes(b"cwd fixture")
			path_godot.write_bytes(b"path fixture")
			unsuppressed = gf_maintenance.resolve_godot_executable(
				environment={
					"PATH": str(path_bin),
					"PATHEXT": ".exe",
				},
				platform_name="nt",
				cwd=root,
			)
			self.assertEqual(unsuppressed, str(cwd_godot.resolve()))

			for suppression_key, suppression_value in (
				("NoDefaultCurrentDirectoryInExePath", "1"),
				("nodefaultcurrentdirectoryinexepath", "0"),
				("NODEFAULTCURRENTDIRECTORYINEXEPATH", ""),
			):
				with self.subTest(
					suppression_key=suppression_key,
					suppression_value=suppression_value,
				):
					resolved = gf_maintenance.resolve_godot_executable(
						environment={
							"PATH": str(path_bin),
							"PATHEXT": ".exe",
							suppression_key: suppression_value,
						},
						platform_name="nt",
						cwd=root,
					)

					self.assertEqual(resolved, str(path_godot.resolve()))
					pinned = gf_maintenance.resolve_godot_executable(
						"./godot.exe",
						environment={
							"PATH": str(path_bin),
							"PATHEXT": ".exe",
							suppression_key: suppression_value,
						},
						platform_name="nt",
						cwd=root,
					)
					self.assertEqual(pinned, str(cwd_godot.resolve()))

			with self.assertRaises(
				gf_maintenance.GodotExecutableResolutionError
			):
				gf_maintenance.resolve_godot_executable(
					environment={
						"PATH": "",
						"PATHEXT": ".exe",
						"NoDefaultCurrentDirectoryInExePath": "1",
					},
					platform_name="nt",
					cwd=root,
				)

	def test_windows_drive_relative_path_classification_is_host_independent(self) -> None:
		for value in (
			"C:godot.exe",
			"C:engine\\godot.exe",
			"C:",
			"C:.",
		):
			with self.subTest(value=value):
				self.assertTrue(gf_executable_resolution._is_windows_drive_relative(value))

		for value in (
			"godot.exe",
			".\\engine\\godot.exe",
			"..\\engine\\godot.exe",
			"C:\\engine\\godot.exe",
			"\\engine\\godot.exe",
			"\\\\server\\share\\godot.exe",
		):
			with self.subTest(value=value):
				self.assertFalse(gf_executable_resolution._is_windows_drive_relative(value))

		for pinned_candidate in (
			".\\engine\\godot.exe",
			"C:\\engine\\godot.exe",
		):
			with self.subTest(pinned_candidate=pinned_candidate):
				self.assertFalse(
					gf_executable_resolution._windows_search_has_drive_relative_input(
						pinned_candidate,
						{"PATH": "C:bin"},
					)
				)
		self.assertTrue(
			gf_executable_resolution._windows_search_has_drive_relative_input(
				"godot",
				{"PATH": "C:bin"},
			)
		)

	def test_windows_godot_resolver_rejects_drive_relative_candidate_before_io(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			for candidate in (
				"C:godot.exe",
				"C:engine\\godot.exe",
				"C:",
			):
				for selection_source in ("configured", "environment"):
					with self.subTest(
						candidate=candidate,
						selection_source=selection_source,
					), mock.patch.object(
						Path,
						"resolve",
						side_effect=AssertionError(
							"drive-relative candidates must fail before cwd resolution"
						),
					) as resolve, mock.patch.object(
						Path,
						"is_file",
						side_effect=AssertionError(
							"drive-relative candidates must fail before filesystem lookup"
						),
					) as is_file:
						environment = {"PATH": "", "PATHEXT": ".exe"}
						configured = candidate
						if selection_source == "environment":
							environment[gf_maintenance.GODOT_EXECUTABLE_ENV_VAR] = candidate
							configured = "godot"
						with self.assertRaises(
							gf_maintenance.GodotExecutableResolutionError
						):
							gf_maintenance.resolve_godot_executable(
								configured,
								environment=environment,
								platform_name="nt",
								cwd=root,
							)
						resolve.assert_not_called()
						is_file.assert_not_called()

	def test_windows_godot_resolver_rejects_entire_drive_relative_path_before_io(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			for suppression in ({}, {"NoDefaultCurrentDirectoryInExePath": "1"}):
				with self.subTest(suppression=suppression), mock.patch.object(
					Path,
					"resolve",
					side_effect=AssertionError(
						"an unsafe PATH must fail before cwd resolution"
					),
				) as resolve, mock.patch.object(
					Path,
					"is_file",
					side_effect=AssertionError(
						"an unsafe PATH entry must fail before any later root is searched"
					),
				) as is_file:
					environment = {
						"PATH": f"C:bin;{root / 'safe-bin'}",
						"PATHEXT": ".exe;.cmd",
						**suppression,
					}
					with self.assertRaises(
						gf_maintenance.GodotExecutableResolutionError
					):
						gf_maintenance.resolve_godot_executable(
							environment=environment,
							platform_name="nt",
							cwd=root,
						)
					resolve.assert_not_called()
					is_file.assert_not_called()

	def test_windows_drive_relative_search_rejects_before_cwd_validation(
		self,
	) -> None:
		scenarios = (
			(
				"candidate",
				"C:godot.exe",
				{"PATH": "", "PATHEXT": ".exe"},
			),
			(
				"path",
				"godot",
				{"PATH": "C:bin;safe-bin", "PATHEXT": ".exe"},
			),
		)
		for selection_source, configured, environment in scenarios:
			with self.subTest(selection_source=selection_source), mock.patch.object(
				Path,
				"is_absolute",
				side_effect=AssertionError(
					"unsafe search inputs must fail before cwd validation"
				),
			) as cwd_validation, mock.patch.object(
				Path,
				"is_file",
				side_effect=AssertionError(
					"unsafe search inputs must fail before file lookup"
				),
			) as is_file:
				with self.assertRaises(
					gf_maintenance.GodotExecutableResolutionError
				):
					gf_maintenance.resolve_godot_executable(
						configured,
						environment=environment,
						platform_name="nt",
						cwd=Path("relative-fixture-cwd"),
					)
				cwd_validation.assert_not_called()
				is_file.assert_not_called()

	def test_windows_drive_relative_selection_never_reaches_supervisor(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			execution_root = Path(temporary_directory)
			scenarios = (
				(
					"configured",
					["C:godot.exe", "--headless"],
					{"PATH": "", "PATHEXT": ".exe"},
				),
				(
					"environment",
					["godot", "--headless"],
					{
						gf_maintenance.GODOT_EXECUTABLE_ENV_VAR: "C:godot.exe",
						"PATH": "",
						"PATHEXT": ".exe",
					},
				),
				(
					"path",
					["godot", "--headless"],
					{
						"PATH": f"C:bin;{execution_root / 'safe-bin'}",
						"PATHEXT": ".exe",
					},
				),
			)
			for selection_source, command, environment in scenarios:
				with self.subTest(selection_source=selection_source), mock.patch.object(
					gf_maintenance,
					"ROOT",
					execution_root,
				), mock.patch.object(
					gf_godot_process.os,
					"name",
					"nt",
				), mock.patch.object(
					gf_godot_process,
					"looks_like_godot_executable",
					return_value=True,
				), mock.patch.object(
					gf_maintenance,
					"run_supervised_process",
					side_effect=AssertionError(
						"drive-relative selections must fail before supervisor dispatch"
					),
				) as supervisor:
					result = gf_maintenance.run_command(
						"gut",
						command,
						10.0,
						environment=environment,
					)

				self.assertEqual(result.exit_code, 127)
				self.assertEqual(result.execution, "not_started")
				self.assertEqual(
					result.command,
					[
						gf_maintenance.UNRESOLVED_GODOT_EXECUTABLE_SENTINEL,
						"--headless",
					],
				)
				supervisor.assert_not_called()

	def test_godot_resolver_does_not_fallback_from_configured_relative_path(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			path_bin = root / "path-bin"
			path_bin.mkdir()
			executable_name = "godot.exe" if os.name == "nt" else "godot"
			path_godot = path_bin / executable_name
			path_godot.write_bytes(b"fixture")
			if os.name != "nt":
				path_godot.chmod(0o755)
			configured = f".{os.sep}{executable_name}"

			with self.assertRaises(
				gf_maintenance.GodotExecutableResolutionError
			):
				gf_maintenance.resolve_godot_executable(
					configured,
					environment={"PATH": str(path_bin), "PATHEXT": ".EXE"},
					cwd=root,
				)

	def test_godot_resolver_does_not_fallback_from_environment_relative_path(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			path_bin = root / "path-bin"
			path_bin.mkdir()
			executable_name = "godot.exe" if os.name == "nt" else "godot"
			path_godot = path_bin / executable_name
			path_godot.write_bytes(b"fixture")
			if os.name != "nt":
				path_godot.chmod(0o755)
			configured = f".{os.sep}{executable_name}"

			with self.assertRaises(
				gf_maintenance.GodotExecutableResolutionError
			):
				gf_maintenance.resolve_godot_executable(
					environment={
						gf_maintenance.GODOT_EXECUTABLE_ENV_VAR: configured,
						"PATH": str(path_bin),
						"PATHEXT": ".EXE",
					},
					cwd=root,
				)

	def test_missing_relative_godot_pin_never_reaches_supervisor(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			execution_root = Path(temporary_directory)
			with mock.patch.object(
				gf_maintenance,
				"ROOT",
				execution_root,
			), mock.patch.object(
				gf_maintenance,
				"run_supervised_process",
				side_effect=AssertionError("a missing relative pin must not be dispatched"),
			) as supervisor:
				result = gf_maintenance.run_command(
					"gut",
					["./godot.exe", "--headless"],
					10.0,
					environment={"PATH": "", "PATHEXT": ".EXE"},
				)

		self.assertEqual(result.exit_code, 127)
		self.assertEqual(result.execution, "not_started")
		self.assertEqual(
			result.command,
			[
				gf_maintenance.UNRESOLVED_GODOT_EXECUTABLE_SENTINEL,
				"--headless",
			],
		)
		supervisor.assert_not_called()

	def test_malformed_godot_override_never_reaches_supervisor(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			execution_root = Path(temporary_directory)
			with mock.patch.object(
				gf_maintenance,
				"ROOT",
				execution_root,
			), mock.patch.object(
				gf_maintenance,
				"run_supervised_process",
				side_effect=AssertionError(
					"a malformed override must fail before supervisor dispatch"
				),
			) as supervisor:
				result = gf_maintenance.run_command(
					"gut",
					["godot", "--headless"],
					10.0,
					environment={
						gf_maintenance.GODOT_EXECUTABLE_ENV_VAR: ".",
						"PATH": "",
					},
				)

		self.assertEqual(result.exit_code, 127)
		self.assertEqual(result.execution, "not_started")
		self.assertEqual(
			result.command,
			[
				gf_maintenance.UNRESOLVED_GODOT_EXECUTABLE_SENTINEL,
				"--headless",
			],
		)
		supervisor.assert_not_called()

	def test_run_command_scrubs_ambient_observation_environment_by_default(self) -> None:
		resolved_godot = str(Path(sys.executable).resolve())
		process_result = mock.Mock(
			timed_out=False,
			process_boundary_quiescent=True,
			return_code=0,
			stdout="",
			stderr="",
			duration_seconds=0.1,
			pid=123,
			notes=(),
		)
		with patched_environment(
			{
				gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT: (
					self.OBSERVATION_NONCE
				),
				gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT: (
					"res://build/gut-sharding/stale/provenance.json"
				),
			},
		), mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			return_value=gf_maintenance.CommandIdentity(
				declared=("godot",),
				effective=(resolved_godot,),
			),
		) as resolve_command, mock.patch.object(
			gf_maintenance,
			"prepare_command_log_paths",
			return_value=[],
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=process_result,
		) as run_process:
			gf_maintenance.run_command("gut", ["godot"], 1200.0)

		resolved_environment = resolve_command.call_args.kwargs["environment"]
		process_environment = run_process.call_args.kwargs["environment"]
		for environment in (resolved_environment, process_environment):
			self.assertNotIn(
				gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT,
				environment,
			)
			self.assertNotIn(
				gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT,
				environment,
			)

	def test_run_command_maps_proven_start_failures_without_tracebacks(self) -> None:
		resolved_command = str(Path(sys.executable).resolve())
		cases = (
			(FileNotFoundError("fixture missing"), 127, "command not found"),
			(PermissionError("fixture denied"), 126, "failed to run command"),
		)
		for original, expected_exit, expected_message in cases:
			with self.subTest(error=type(original).__name__), mock.patch.object(
				gf_maintenance,
				"resolve_command_identity",
				return_value=gf_maintenance.CommandIdentity(
					declared=("fixture-command",),
					effective=(resolved_command,),
				),
			), mock.patch.object(
				gf_maintenance,
				"prepare_command_log_paths",
				return_value=[],
			), mock.patch.object(
				gf_maintenance,
				"run_supervised_process",
				side_effect=(
					gf_maintenance.gf_process_supervisor.SupervisedProcessStartError(
						original
					)
				),
			):
				result = gf_maintenance.run_command(
					"fixture",
					["fixture-command"],
					10.0,
				)

			self.assertEqual(result.exit_code, expected_exit)
			self.assertFalse(result.timed_out)
			self.assertFalse(result.cancelled)
			self.assertIn(expected_message, result.stderr)
			self.assertNotIn("Traceback", result.stderr)

	def test_run_command_start_diagnostics_ignore_hostile_string(self) -> None:
		class HostileMissing(FileNotFoundError):
			def __str__(self) -> str:
				raise SystemExit("fixture hostile start-error text")

		original = HostileMissing("fixture missing")
		resolved_command = str(Path(sys.executable).resolve())
		with mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			return_value=gf_maintenance.CommandIdentity(
				declared=("fixture-command",),
				effective=(resolved_command,),
			),
		), mock.patch.object(
			gf_maintenance,
			"prepare_command_log_paths",
			return_value=[],
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			side_effect=(
				gf_maintenance.gf_process_supervisor.SupervisedProcessStartError(
					original
				)
			),
		):
			result = gf_maintenance.run_command(
				"fixture",
				["fixture-command"],
				10.0,
			)

		self.assertEqual(result.exit_code, 127)
		self.assertIn("detail unavailable", result.stderr)

	def test_run_command_rejects_raw_supervisor_os_errors_without_boundary_proof(self) -> None:
		resolved_command = str(Path(sys.executable).resolve())
		for original_error in (
			FileNotFoundError("fixture unclassified missing executable"),
			PermissionError("fixture unclassified process failure"),
			RuntimeError("fixture unclassified runtime failure"),
		):
			with self.subTest(error=type(original_error).__name__), mock.patch.object(
				gf_maintenance,
				"resolve_command_identity",
				return_value=gf_maintenance.CommandIdentity(
					declared=("fixture-command",),
					effective=(resolved_command,),
				),
			), mock.patch.object(
				gf_maintenance,
				"prepare_command_log_paths",
				return_value=[],
			), mock.patch.object(
				gf_maintenance,
				"run_supervised_process",
				side_effect=original_error,
			):
				with self.assertRaises(
					gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError
				) as raised:
					gf_maintenance.run_command(
						"fixture",
						["fixture-command"],
						10.0,
					)
			self.assertIs(raised.exception.__cause__, original_error)
			self.assertTrue(raised.exception.cleanup_debt)

	def test_run_command_rejects_returned_unproved_process_boundary(self) -> None:
		process_result = gf_maintenance.gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=123,
			process_boundary_quiescent=False,
		)
		resolved_command = str(Path(sys.executable).resolve())
		with mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			return_value=gf_maintenance.CommandIdentity(
				declared=("fixture-command",),
				effective=(resolved_command,),
			),
		), mock.patch.object(
			gf_maintenance,
			"prepare_command_log_paths",
			return_value=[],
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=process_result,
		):
			with self.assertRaises(
				gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError
			) as raised:
				gf_maintenance.run_command("fixture", ["fixture-command"], 10.0)
		self.assertTrue(raised.exception.cleanup_debt)

	def test_run_command_gut_timeout_publishes_failed_lifecycle_evidence(self) -> None:
		resolved_godot = str(Path(sys.executable).resolve())
		process_result = mock.Mock(
			timed_out=True,
			process_boundary_quiescent=True,
			return_code=-1,
			stdout="partial GUT output without a lifecycle marker",
			stderr="",
			duration_seconds=600.0,
			pid=123,
			notes=("terminated supervised process tree",),
		)
		with mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			return_value=gf_maintenance.CommandIdentity(
				declared=("godot",),
				effective=(resolved_godot,),
			),
		), mock.patch.object(
			gf_maintenance,
			"prepare_command_log_paths",
			return_value=[],
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=process_result,
		):
			result = gf_maintenance.run_command("gut", ["godot"], 600.0)

		self.assertEqual(result.exit_code, 124)
		self.assertTrue(result.timed_out)
		self.assertEqual(result.process_exit_code, -1)
		self.assertIsNotNone(result.gut_lifecycle_report)
		assert result.gut_lifecycle_report is not None
		self.assertFalse(result.gut_lifecycle_report["ok"])
		self.assertEqual(result.gut_lifecycle_report["marker_count"], 0)
		self.assertEqual(
			gf_maintenance.validate_gut_lifecycle_report(
				result.gut_lifecycle_report
			),
			"",
		)
		payload = result.to_dict()
		self.assertEqual(payload["exit_code"], 124)
		self.assertTrue(payload["timed_out"])
		self.assertEqual(payload["process_exit_code"], -1)
		self.assertEqual(
			payload["gut_lifecycle_report"],
			result.gut_lifecycle_report,
		)

	def test_import_failure_stops_before_gut_and_junit_parse(self) -> None:
		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		import_failure = gf_maintenance.CommandResult(
			name="godot_import",
			command=[],
			exit_code=1,
			stdout="",
			stderr="import failed",
		)
		with discover_patch, manifest_patch, digest_patch, mock.patch.object(
			gf_maintenance,
			"prepare_gut_shard_junit_output",
			return_value=self._prepared_output(),
		), mock.patch.object(
			gf_maintenance,
			"run_command",
			return_value=import_failure,
		) as run_command, mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"parse_gut_junit_xml",
		) as parse_junit:
			report = gf_maintenance.gut_shard_plan(run_gut=True)
		self.assertFalse(report["ok"])
		self.assertEqual(run_command.call_count, 1)
		self.assertEqual(report["execution"]["gut_run_count"], 0)
		parse_junit.assert_not_called()

	def test_process_boundary_failure_remains_a_closed_observation_report(self) -> None:
		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		with discover_patch, manifest_patch, digest_patch, mock.patch.object(
			gf_maintenance,
			"prepare_gut_shard_junit_output",
			return_value=self._prepared_output(),
		), mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=gf_maintenance.WorkspaceSnapshotError(
				"fixture process-boundary cleanup was not proven"
			),
		):
			report = gf_maintenance.gut_shard_plan(run_gut=True)
		self.assertFalse(report["ok"])
		self.assertEqual(
			[item["kind"] for item in report["issues"]],
			["gut_shard_observation_failed"],
		)
		self.assertIn("process-boundary", report["issues"][0]["message"])

	def test_process_boundary_debt_escapes_observation_report(self) -> None:
		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		boundary_error = (
			gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError(
				"fixture unproved process boundary"
			)
		)
		with discover_patch, manifest_patch, digest_patch, mock.patch.object(
			gf_maintenance,
			"prepare_gut_shard_junit_output",
			return_value=self._prepared_output(),
		), mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=boundary_error,
		):
			with self.assertRaises(
				gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError
			) as raised:
				gf_maintenance.gut_shard_plan(run_gut=True)
		self.assertIs(raised.exception, boundary_error)

	def test_gut_timeout_without_published_junit_remains_a_failed_observation(self) -> None:
		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		import_result = gf_maintenance.CommandResult(
			name="godot_import",
			command=[],
			exit_code=0,
			stdout="",
			stderr="",
		)
		gut_timeout = gf_maintenance.CommandResult(
			name="gut",
			command=[],
			exit_code=124,
			stdout="",
			stderr="timed out",
			timed_out=True,
			process_exit_code=1,
			notes=["Command timed out after 600s; terminating its process tree."],
			duration_seconds=600.0,
		)
		prepared_output = self._prepared_output()
		with discover_patch, manifest_patch, digest_patch, mock.patch.object(
			gf_maintenance,
			"prepare_gut_shard_junit_output",
			return_value=prepared_output,
		), mock.patch.object(
			gf_maintenance,
			"run_command",
			side_effect=[import_result, gut_timeout],
		), mock.patch.object(
			gf_maintenance,
			"parse_published_gut_shard_junit",
			side_effect=gf_maintenance.gf_gut_sharding.GutShardingError(
				"junit_file_unreadable",
				"JUnit input cannot be inspected.",
			),
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"build_observation_report",
		) as build_observation:
			report = gf_maintenance.gut_shard_plan(run_gut=True)

		self.assertFalse(report["ok"])
		self.assertEqual(report["execution"]["gut_run_count"], 1)
		self.assertFalse(report["execution"]["result_accepted"])
		self.assertTrue(report["execution"]["gut"]["timed_out"])
		self.assertEqual(
			[item["kind"] for item in report["issues"]],
			["gut_shard_observation_gut_failed", "junit_file_unreadable"],
		)
		build_observation.assert_not_called()

	def test_gut_success_with_rejected_junit_is_not_accepted(self) -> None:
		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		command_result = gf_maintenance.CommandResult(
			name="command",
			command=[],
			exit_code=0,
			stdout="",
			stderr="",
		)
		prepared_output = self._prepared_output()
		with discover_patch, manifest_patch, digest_patch, mock.patch.object(
			gf_maintenance,
			"prepare_gut_shard_junit_output",
			return_value=prepared_output,
		), mock.patch.object(
			gf_maintenance,
			"run_command",
			return_value=command_result,
		), mock.patch.object(
			gf_maintenance,
			"parse_published_gut_shard_junit",
			return_value={"input_complete": False},
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"build_observation_report",
		) as build_observation:
			report = gf_maintenance.gut_shard_plan(run_gut=True)

		self.assertFalse(report["ok"])
		self.assertEqual(report["execution"]["gut_run_count"], 1)
		self.assertFalse(report["execution"]["result_accepted"])
		self.assertEqual(
			[item["kind"] for item in report["issues"]],
			["gut_shard_observation_junit_rejected"],
		)
		build_observation.assert_not_called()

	def test_invalid_manifest_and_rejected_junit_fail_closed(self) -> None:
		with mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"discover_gut_test_scripts",
			return_value=self.INVENTORY,
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"load_and_validate_manifest",
			side_effect=gf_maintenance.gf_gut_sharding.GutShardingError(
				"manifest_inventory_mismatch",
				"manifest inventory mismatch",
			),
		), mock.patch.object(gf_maintenance, "run_command") as run_command:
			manifest_report = gf_maintenance.gut_shard_plan()
		self.assertFalse(manifest_report["ok"])
		self.assertEqual(manifest_report["issues"][0]["kind"], "manifest_inventory_mismatch")
		run_command.assert_not_called()

		discover_patch, manifest_patch, digest_patch = self._manifest_patches()
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			junit_path = fixture_root / "build/gut-sharding/rejected.xml"
			junit_path.parent.mkdir(parents=True)
			junit_path.write_text("fixture", encoding="utf-8")
			with discover_patch, manifest_patch, digest_patch, mock.patch.object(
				gf_maintenance,
				"ROOT",
				fixture_root,
			), mock.patch.object(
				gf_maintenance,
				"validate_gut_shard_junit_input_path",
				return_value=junit_path,
			), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"parse_gut_junit_xml",
				return_value={"input_complete": False},
			), mock.patch.object(gf_maintenance, "run_command") as run_command:
				junit_report = gf_maintenance.gut_shard_plan(
					junit_path="build/gut-sharding/rejected.xml"
				)
		self.assertFalse(junit_report["ok"])
		self.assertEqual(
			junit_report["issues"][0]["kind"],
			"gut_shard_observation_junit_rejected",
		)
		run_command.assert_not_called()

	def test_junit_read_paths_are_confined_to_ignored_build_tree(self) -> None:
		with self.assertRaises(ValueError):
			gf_maintenance.validate_gut_shard_junit_input_path(
				str(ROOT.parent / "outside.xml"),
			)

	def test_run_output_uses_fresh_invocation_owned_directory_without_unlink(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			observation_root = Path(temporary_directory) / "gut-sharding"
			observation_root.mkdir()
			sentinel = observation_root / "prior-observation.xml"
			sentinel.write_text("must survive", encoding="utf-8")
			with mock.patch.object(
				gf_maintenance,
				"GUT_SHARD_OBSERVATION_ROOT",
				observation_root,
			):
				first = gf_maintenance.prepare_gut_shard_junit_output()
				second = gf_maintenance.prepare_gut_shard_junit_output()

			self.assertNotEqual(first.invocation_directory, second.invocation_directory)
			self.assertRegex(first.nonce, r"[0-9a-f]{64}\Z")
			self.assertRegex(second.nonce, r"[0-9a-f]{64}\Z")
			self.assertEqual(first.path.name, "gut-authoritative.xml")
			self.assertEqual(second.path.name, "gut-authoritative.xml")
			self.assertEqual(
				first.provenance_path.name,
				"gut-authoritative-provenance.json",
			)
			self.assertEqual(
				second.provenance_path.name,
				"gut-authoritative-provenance.json",
			)
			self.assertTrue(first.invocation_directory.is_dir())
			self.assertTrue(second.invocation_directory.is_dir())
			self.assertFalse(first.path.exists())
			self.assertFalse(second.path.exists())
			self.assertFalse(first.provenance_path.exists())
			self.assertFalse(second.provenance_path.exists())
			self.assertEqual(first.invocation_directory.parent, observation_root)
			self.assertEqual(second.invocation_directory.parent, observation_root)
			self.assertEqual(sentinel.read_text(encoding="utf-8"), "must survive")
			self.assertFalse(
				hasattr(gf_maintenance, "remove_stale_gut_shard_junit_output")
			)

	def test_run_output_creation_refuses_existing_invocation_identity(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			observation_root = Path(temporary_directory) / "gut-sharding"
			observation_root.mkdir()
			reused_nonce = "0" * 64
			(observation_root / reused_nonce).mkdir()
			with mock.patch.object(
				gf_maintenance,
				"GUT_SHARD_OBSERVATION_ROOT",
				observation_root,
			), mock.patch.object(
				gf_maintenance.secrets,
				"token_hex",
				return_value=reused_nonce,
			), self.assertRaises(FileExistsError):
				gf_maintenance.prepare_gut_shard_junit_output()

	def test_run_output_creation_rejects_observation_root_identity_change(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			observation_root = Path(temporary_directory) / "gut-sharding"
			with mock.patch.object(
				gf_maintenance,
				"GUT_SHARD_OBSERVATION_ROOT",
				observation_root,
			), mock.patch.object(
				gf_maintenance,
				"same_owned_directory_identity",
				return_value=False,
			), self.assertRaisesRegex(ValueError, "changed while preparing"):
				gf_maintenance.prepare_gut_shard_junit_output()

	def test_published_junit_revalidates_file_identity_after_parse(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			observation_root = Path(temporary_directory) / "gut-sharding"
			with mock.patch.object(
				gf_maintenance,
				"GUT_SHARD_OBSERVATION_ROOT",
				observation_root,
			):
				output = gf_maintenance.prepare_gut_shard_junit_output()
			output.path.write_text("before", encoding="utf-8")
			output.provenance_path.write_text("provenance", encoding="utf-8")

			def replace_during_parse(*_args: object, **_kwargs: object) -> dict[str, object]:
				replacement = output.path.with_name("replacement.xml")
				replacement.write_text("after payload", encoding="utf-8")
				os.replace(replacement, output.path)
				return {"input_complete": True}

			with mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"parse_gut_junit_xml",
				side_effect=replace_during_parse,
			) as parse_junit, self.assertRaisesRegex(ValueError, "changed while parsing"):
				gf_maintenance.parse_published_gut_shard_junit(output, self.INVENTORY)
			self.assertTrue(parse_junit.call_args.kwargs["trusted_unfiltered_run"])
			self.assertEqual(
				parse_junit.call_args.kwargs["provenance_path"],
				output.provenance_path,
			)
			self.assertEqual(
				parse_junit.call_args.kwargs["expected_provenance_nonce"],
				output.nonce,
			)

	def test_published_junit_revalidates_provenance_identity_after_parse(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			observation_root = Path(temporary_directory) / "gut-sharding"
			with mock.patch.object(
				gf_maintenance,
				"GUT_SHARD_OBSERVATION_ROOT",
				observation_root,
			):
				output = gf_maintenance.prepare_gut_shard_junit_output()
			output.path.write_text("junit", encoding="utf-8")
			output.provenance_path.write_text("before", encoding="utf-8")

			def replace_during_parse(*_args: object, **_kwargs: object) -> dict[str, object]:
				replacement = output.provenance_path.with_name("replacement.json")
				replacement.write_text("after payload", encoding="utf-8")
				os.replace(replacement, output.provenance_path)
				return {"input_complete": True}

			with mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"parse_gut_junit_xml",
				side_effect=replace_during_parse,
			), self.assertRaisesRegex(ValueError, "changed while parsing"):
				gf_maintenance.parse_published_gut_shard_junit(output, self.INVENTORY)

	def test_published_junit_rejects_real_root_and_invocation_replacement(self) -> None:
		for replacement_kind in ("root", "invocation"):
			with self.subTest(replacement=replacement_kind), tempfile.TemporaryDirectory() as temporary_directory:
				fixture_root = Path(temporary_directory)
				observation_root = fixture_root / "gut-sharding"
				with mock.patch.object(
					gf_maintenance,
					"GUT_SHARD_OBSERVATION_ROOT",
					observation_root,
				):
					output = gf_maintenance.prepare_gut_shard_junit_output()
				output.path.write_text("before", encoding="utf-8")
				output.provenance_path.write_text("provenance", encoding="utf-8")
				original = (
					output.root.with_name("gut-sharding-original")
					if replacement_kind == "root"
					else output.invocation_directory.with_name(
						f"{output.invocation_directory.name}-original"
					)
				)
				link = output.root if replacement_kind == "root" else output.invocation_directory
				target = fixture_root / f"replacement-{replacement_kind}"

				def replace_directory_during_parse(
					*_args: object,
					**_kwargs: object,
				) -> dict[str, object]:
					link.rename(original)
					if replacement_kind == "root":
						replacement_invocation = target / output.invocation_directory.name
						replacement_invocation.mkdir(parents=True)
						(replacement_invocation / output.path.name).write_text(
							"replacement",
							encoding="utf-8",
						)
					else:
						target.mkdir()
						(target / output.path.name).write_text(
							"replacement",
							encoding="utf-8",
						)
					gf_maintenance.create_directory_link_fixture(target, link)
					return {"input_complete": True}

				try:
					with mock.patch.object(
						gf_maintenance.gf_gut_sharding,
						"parse_gut_junit_xml",
						side_effect=replace_directory_during_parse,
					), self.assertRaises(ValueError):
						gf_maintenance.parse_published_gut_shard_junit(
							output,
							self.INVENTORY,
						)
				finally:
					_remove_directory_link_fixture(link)
					original.rename(link)

	def test_published_junit_rejects_ordinary_root_and_invocation_replacement(self) -> None:
		for replacement_kind in ("root", "invocation"):
			with self.subTest(replacement=replacement_kind), tempfile.TemporaryDirectory() as temporary_directory:
				fixture_root = Path(temporary_directory)
				observation_root = fixture_root / "gut-sharding"
				with mock.patch.object(
					gf_maintenance,
					"GUT_SHARD_OBSERVATION_ROOT",
					observation_root,
				):
					output = gf_maintenance.prepare_gut_shard_junit_output()
				output.path.write_text("before", encoding="utf-8")
				output.provenance_path.write_text("provenance", encoding="utf-8")
				replaced_path = (
					output.root
					if replacement_kind == "root"
					else output.invocation_directory
				)
				original = replaced_path.with_name(f"{replaced_path.name}-original")
				replacement = fixture_root / f"replacement-{replacement_kind}"

				def replace_directory_during_parse(
					*_args: object,
					**_kwargs: object,
				) -> dict[str, object]:
					replaced_path.rename(original)
					if replacement_kind == "root":
						replacement_output = (
							replacement / output.invocation_directory.name / output.path.name
						)
					else:
						replacement_output = replacement / output.path.name
					replacement_output.parent.mkdir(parents=True)
					replacement_output.write_text("replacement", encoding="utf-8")
					replacement.rename(replaced_path)
					return {"input_complete": True}

				with mock.patch.object(
					gf_maintenance.gf_gut_sharding,
					"parse_gut_junit_xml",
					side_effect=replace_directory_during_parse,
				), self.assertRaises(ValueError):
					gf_maintenance.parse_published_gut_shard_junit(
						output,
						self.INVENTORY,
					)

	def test_existing_junit_revalidates_file_identity_after_parse(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			path = fixture_root / "build/gut-sharding/existing.xml"
			path.parent.mkdir(parents=True)
			path.write_text("before", encoding="utf-8")

			def replace_during_parse(*_args: object, **_kwargs: object) -> dict[str, object]:
				replacement = path.with_name("replacement.xml")
				replacement.write_text("after payload", encoding="utf-8")
				os.replace(replacement, path)
				return {"input_complete": True}

			with mock.patch.object(
				gf_maintenance,
				"ROOT",
				fixture_root,
			), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"parse_gut_junit_xml",
				side_effect=replace_during_parse,
			), self.assertRaisesRegex(ValueError, "changed while parsing"):
				gf_maintenance.parse_existing_gut_shard_junit(path, self.INVENTORY)

	def test_existing_junit_rejects_real_parent_directory_replacement(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			parent = fixture_root / "build/gut-sharding"
			path = parent / "existing.xml"
			parent.mkdir(parents=True)
			path.write_text("before", encoding="utf-8")
			original = parent.with_name("gut-sharding-original")
			target = fixture_root / "replacement-parent"

			def replace_parent_during_parse(
				*_args: object,
				**_kwargs: object,
			) -> dict[str, object]:
				parent.rename(original)
				target.mkdir()
				(target / path.name).write_text("replacement", encoding="utf-8")
				gf_maintenance.create_directory_link_fixture(target, parent)
				return {"input_complete": True}

			try:
				with mock.patch.object(
					gf_maintenance,
					"ROOT",
					fixture_root,
				), mock.patch.object(
					gf_maintenance.gf_gut_sharding,
					"parse_gut_junit_xml",
					side_effect=replace_parent_during_parse,
				), self.assertRaises(ValueError):
					gf_maintenance.parse_existing_gut_shard_junit(path, self.INVENTORY)
			finally:
				_remove_directory_link_fixture(parent)
				original.rename(parent)

	def test_existing_junit_rejects_ordinary_build_and_parent_replacement(self) -> None:
		for replacement_kind in ("build", "parent"):
			with self.subTest(replacement=replacement_kind), tempfile.TemporaryDirectory() as temporary_directory:
				fixture_root = Path(temporary_directory)
				build = fixture_root / "build"
				parent = build / "gut-sharding"
				path = parent / "existing.xml"
				parent.mkdir(parents=True)
				path.write_text("before", encoding="utf-8")
				replaced_path = build if replacement_kind == "build" else parent
				original = replaced_path.with_name(f"{replaced_path.name}-original")
				replacement = fixture_root / f"replacement-{replacement_kind}"

				def replace_directory_during_parse(
					*_args: object,
					**_kwargs: object,
				) -> dict[str, object]:
					replaced_path.rename(original)
					replacement_output = (
						replacement / "gut-sharding" / path.name
						if replacement_kind == "build"
						else replacement / path.name
					)
					replacement_output.parent.mkdir(parents=True)
					replacement_output.write_text("replacement", encoding="utf-8")
					replacement.rename(replaced_path)
					return {"input_complete": True}

				with mock.patch.object(
					gf_maintenance,
					"ROOT",
					fixture_root,
				), mock.patch.object(
					gf_maintenance.gf_gut_sharding,
					"parse_gut_junit_xml",
					side_effect=replace_directory_during_parse,
				), self.assertRaises(ValueError):
					gf_maintenance.parse_existing_gut_shard_junit(
						path,
						self.INVENTORY,
					)

	def test_authoritative_gut_timeouts_have_a_thirty_minute_floor(self) -> None:
		self.assertEqual(
			gf_maintenance.resolve_gut_shard_observation_timeout_seconds(None),
			1800,
		)
		self.assertEqual(
			gf_maintenance.resolve_gut_shard_observation_timeout_seconds(30),
			1800,
		)
		self.assertEqual(
			gf_maintenance.resolve_gut_shard_observation_timeout_seconds(2100),
			2100,
		)
		self.assertEqual(
			gf_maintenance._VALIDATION_CATALOG.timeout_floor_seconds("gut"),
			1800,
		)
		self.assertEqual(
			gf_maintenance.resolve_check_timeout_seconds("gut", None),
			1800,
		)
		self.assertEqual(
			gf_maintenance.resolve_check_timeout_seconds("gut", 600),
			1800,
		)
		self.assertEqual(
			gf_maintenance.resolve_check_timeout_seconds("gut", 2100),
			2100,
		)
		framework_gut = next(
			shard
			for shard in gf_maintenance.parallel_full_shard_plan(
				_full_validation_plan()
			)
			if shard.name == "framework-gut"
		)
		self.assertEqual(
			gf_maintenance.parallel_shard_timeout_seconds(
				framework_gut,
				None,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
			),
			3420,
		)

	def test_gut_observation_timeout_consumes_the_catalog_floor(self) -> None:
		timeout_catalog = mock.Mock()
		timeout_catalog.timeout_floor_seconds.return_value = 1901

		with mock.patch.object(
			gf_maintenance,
			"_VALIDATION_CATALOG",
			timeout_catalog,
		):
			self.assertEqual(
				gf_maintenance.resolve_gut_shard_observation_timeout_seconds(None),
				1901,
			)
			self.assertEqual(
				gf_maintenance.resolve_gut_shard_observation_timeout_seconds(2100),
				2100,
			)

		timeout_catalog.timeout_floor_seconds.assert_has_calls([
			mock.call("gut"),
			mock.call("gut"),
		])

	def test_parallel_shard_timeout_consumes_each_catalog_floor(self) -> None:
		floor_by_action = {
			"godot_import": 501,
			"gut_lifecycle_smoke": 502,
			"gut": 503,
			"gdscript_warnings": 504,
		}
		timeout_catalog = mock.Mock()
		timeout_catalog.timeout_floor_seconds.side_effect = floor_by_action.__getitem__
		shard = gf_maintenance.ParallelCheckShardPlan(
			name="framework-gut",
			checks=("gut", "gut_lifecycle_smoke", "gdscript_warnings"),
			execution_checks=tuple(floor_by_action),
		)

		resolved = gf_maintenance.parallel_shard_timeout_seconds(
			shard,
			None,
			validation_catalog=timeout_catalog,
		)

		self.assertEqual(
			resolved,
			sum(floor_by_action.values())
			+ gf_maintenance.PARALLEL_SHARD_STARTUP_ALLOWANCE_SECONDS,
		)
		timeout_catalog.timeout_floor_seconds.assert_has_calls([
			mock.call(action_name)
			for action_name in floor_by_action
		])

	def test_parallel_child_supervisor_timeout_uses_the_passed_catalog(self) -> None:
		timeout_catalog = mock.Mock()
		timeout_catalog.timeout_floor_seconds.return_value = 5000
		plan = gf_maintenance.ParallelCheckShardPlan(
			name="framework-static",
			checks=("api",),
			execution_checks=("api",),
		)
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_maintenance,
			"parallel_shard_environment",
			return_value=({}, Path(temporary_directory) / "user"),
		):
			shard, _report_path = gf_maintenance.make_parallel_full_shard(
				plan,
				Path(temporary_directory),
				validation_catalog=timeout_catalog,
				private_environment_root=Path(temporary_directory) / "private",
				timeout_seconds=None,
				suite_deadline=None,
				fail_fast=False,
				allow_breaking_api=False,
			)

		self.assertEqual(
			shard.timeout_seconds,
			5000 + gf_maintenance.PARALLEL_SHARD_STARTUP_ALLOWANCE_SECONDS,
		)
		timeout_catalog.timeout_floor_seconds.assert_called_once_with("api")

	def test_renderer_exposes_diagnostic_completeness_and_duration_scope(self) -> None:
		text = gf_maintenance_rendering.render_gut_shard_plan_text({
			"ok": True,
			"mode": "existing_junit",
			"inventory_count": 1,
			"shard_count": 1,
			"manifest_path": "tests/gf_core/gut_shard_manifest.json",
			"manifest_digest": "a" * 64,
			"shards": [],
			"observation_policy": {
				"skip_count": 0,
				"cache_read_count": 0,
				"cache_write_count": 0,
				"reuse_count": 0,
			},
			"execution": {"performed": False, "result_accepted": False},
			"junit": {
				"input_complete": False,
				"completeness_basis": "script_names_only",
				"duration_scope": "testcase_only_excludes_script_lifecycle",
				"assertion_counts_complete": False,
				"assertion_count_unknown_reason": (
					"script_lifecycle_assertions_not_exported"
				),
				"script_count": 1,
				"test_count": 5,
				"assertion_count": 7,
				"lifecycle_assertion_count": 0,
				"duration_seconds": 0.5,
				"testcase_duration_seconds": 0.5,
				"status_counts": {
					"passed": 1,
					"failed": 1,
					"pending": 1,
					"no_asserts": 1,
					"skipped": 1,
				},
			},
			"issues": [],
		})

		self.assertIn(
			"statuses=passed=1, failed=1, pending=1, no_asserts=1, skipped=1",
			text,
		)
		self.assertIn(
			"policy: skips=0 cache_reads=0 cache_writes=0 reuse=0",
			text,
		)
		self.assertIn(
			"execution: performed=False result_accepted=False",
			text,
		)
		self.assertIn("input_complete=False", text)
		self.assertIn("completeness_basis=script_names_only", text)
		self.assertIn(
			"duration_scope=testcase_only_excludes_script_lifecycle",
			text,
		)
		self.assertIn("assertion_counts_complete=False", text)
		self.assertIn("lifecycle_assertion_count=0", text)
		self.assertIn(
			"assertion_count_unknown_reason=script_lifecycle_assertions_not_exported",
			text,
		)

	def test_full_synthetic_existing_junit_remains_diagnostic_only(self) -> None:
		inventory = (
			gf_maintenance.gf_gut_sharding.LIFECYCLE_CONTRACT_SCRIPT,
		)
		manifest = gf_maintenance.gf_gut_sharding._bootstrap_manifest_for_inventory(
			inventory
		)
		expected_count = len(inventory)
		root_element = ET.Element(
			"testsuites",
			{"name": "GutTests", "failures": "0", "tests": str(len(inventory))},
		)
		for script in inventory:
			junit_script = script.removeprefix("res://")
			suite = ET.SubElement(
				root_element,
				"testsuite",
				{
					"name": junit_script,
					"tests": "1",
					"failures": "0",
					"skipped": "0",
					"time": "0.001",
				},
			)
			ET.SubElement(
				suite,
				"testcase",
				{
					"name": "test_synthetic_observation",
					"assertions": "1",
					"status": "pass",
					"classname": junit_script,
					"time": "0.001",
				},
			)

		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			junit_path = fixture_root / "build/gut-sharding/full.xml"
			junit_path.parent.mkdir(parents=True)
			junit_path.write_bytes(
				b'<?xml version="1.0" encoding="UTF-8"?>\n'
				+ ET.tostring(root_element, encoding="utf-8"),
			)
			with mock.patch.object(gf_maintenance, "ROOT", fixture_root), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"discover_gut_test_scripts",
				return_value=inventory,
			), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"load_and_validate_manifest",
				return_value=manifest,
			):
				report = gf_maintenance.gut_shard_plan(junit_path=str(junit_path))

		self.assertFalse(report["ok"])
		self.assertEqual(report["mode"], "existing_junit")
		self.assertEqual(report["inventory_count"], expected_count)
		self.assertFalse(report["junit"]["input_complete"])
		self.assertEqual(report["junit"]["script_count"], expected_count)
		self.assertEqual(report["junit"]["test_count"], expected_count)
		self.assertNotIn("observation", report)
		self.assertEqual(
			[item["kind"] for item in report["issues"]],
			["gut_shard_observation_junit_rejected"],
		)


class GutShardRuntimeSourceBindingTests(unittest.TestCase):
	def test_loaded_runtime_binding_matches_current_source(self) -> None:
		digest = gf_maintenance.validate_gut_shard_runtime_source_binding(
			ROOT,
			gf_maintenance.GUT_SHARD_LOADED_RUNTIME_SOURCE_BINDING,
			deadline=time.perf_counter() + 10.0,
		)
		self.assertEqual(
			digest,
			gf_maintenance.GUT_SHARD_LOADED_RUNTIME_SOURCE_DIGEST,
		)
		self.assertEqual(
			tuple(path for path, _digest in gf_maintenance.GUT_SHARD_LOADED_RUNTIME_SOURCE_BINDING),
			tuple(path for path, _module in gf_maintenance.GUT_SHARD_RUNTIME_SOURCE_MODULES),
		)
		self.assertIn(
			("tools/gf_executable_resolution.py", "gf_executable_resolution"),
			gf_maintenance.GUT_SHARD_RUNTIME_SOURCE_MODULES,
			"Executable resolution participates in GUT command identity and must be "
			"bound into the runtime source closure.",
		)
		self.assertIn(
			("tools/gf_validation_catalog.py", "gf_validation_catalog"),
			gf_maintenance.GUT_SHARD_RUNTIME_SOURCE_MODULES,
			"Validation Catalog participates in GUT shard command planning and must be "
			"bound into the runtime source closure.",
		)
		self.assertIn(
			("tools/gf_validation_contracts.py", "gf_validation_contracts"),
			gf_maintenance.GUT_SHARD_RUNTIME_SOURCE_MODULES,
			"Catalog-owned input specs participate in GUT shard command planning and "
			"their contract module must be bound into the runtime source closure.",
		)

	def test_top_report_and_worker_request_bind_runtime_digest(self) -> None:
		report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=False)
		self.assertEqual(
			report["runtime_source_digest"],
			gf_maintenance.GUT_SHARD_LOADED_RUNTIME_SOURCE_DIGEST,
		)
		with tempfile.TemporaryDirectory() as temporary_directory:
			request = gf_maintenance.make_gut_shard_worker_request(
				{
					"name": "gut-lane-a",
					"role": "lane",
					"scripts": ["res://tests/gf_core/a/test_a.gd"],
				},
				Path(temporary_directory),
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				runtime_source_digest="4" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			)
		self.assertEqual(request["runtime_source_digest"], "4" * 64)
		self.assertEqual(
			set(request),
			gf_maintenance.gf_gut_shard_worker.REQUEST_KEYS,
		)

	def test_imported_a_rejects_captured_b_before_probe_or_worker(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			for relative_path, _module_name in gf_maintenance.GUT_SHARD_RUNTIME_SOURCE_MODULES:
				source_path = ROOT / relative_path
				target_path = fixture_root / relative_path
				target_path.parent.mkdir(parents=True, exist_ok=True)
				target_path.write_bytes(source_path.read_bytes())
			mutated_path = fixture_root / "tools/gf_gut_sharding.py"
			original = mutated_path.read_bytes()
			mutated = original.replace(b"SCHEMA_VERSION = 1", b"SCHEMA_VERSION = 2", 1)
			self.assertNotEqual(mutated, original)
			mutated_path.write_bytes(mutated)
			captured = mock.Mock(workspace_fingerprint="1" * 64)
			with mock.patch.object(
				gf_maintenance,
				"ROOT",
				fixture_root,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"capture_workspace",
				return_value=captured,
			) as capture, mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
			) as isolation_probe, mock.patch.object(
				gf_maintenance,
				"execute_gut_shard_candidate_reports",
			) as candidates:
				report = gf_maintenance.gut_shard_run()
		capture.assert_called_once()
		isolation_probe.assert_not_called()
		candidates.assert_not_called()
		self.assertFalse(report["ok"])
		self.assertEqual(report["executed_shard_count"], 0)
		self.assertIn(
			"gut_shard_runtime_source_mismatch",
			{issue["kind"] for issue in report["issues"]},
		)


class GutShardRunIntegrationTests(unittest.TestCase):
	TOP_LEVEL_FIELDS = {
		"schema_version",
		"ok",
		"mode",
		"authoritative",
		"merge_evidence",
		"workspace_fingerprint",
		"runtime_source_digest",
		"manifest_path",
		"manifest_digest",
		"inventory_digest",
		"inventory_count",
		"jobs",
		"import_timeout_seconds",
		"candidate_gut_timeout_seconds",
		"control_gut_timeout_seconds",
		"total_timeout_seconds",
		"qualify_requested",
		"candidate_eligible",
		"qualified",
		"qualification_status",
		"shard_count",
		"executed_shard_count",
		"completed_shard_count",
		"successful_shard_count",
		"failed_shard_count",
		"unreported_shard_count",
		"not_scheduled_shard_count",
		"duration_seconds",
		"isolation_probe",
		"shards",
		"aggregate",
		"control",
		"equivalence",
		"observation_policy",
		"issues",
	}
	INVENTORY = (
		gf_maintenance.gf_gut_sharding.LIFECYCLE_CONTRACT_SCRIPT,
		*tuple(
			f"res://tests/gf_core/synthetic/test_{index}.gd"
			for index in range(8)
		),
	)
	INVENTORY = tuple(sorted(INVENTORY))
	MANIFEST = gf_maintenance.gf_gut_sharding._bootstrap_manifest_for_inventory(  # noqa: SLF001
		INVENTORY
	)

	@staticmethod
	def _junit(scripts: list[str], *, duration: float = 0.1) -> dict[str, object]:
		script_reports = []
		for script_path in scripts:
			script_reports.append({
				"script": script_path,
				"duration_seconds": duration,
				"testcase_duration_seconds": duration,
				"testcase_duration_sum_seconds": duration,
				"testcase_duration_serialization_tolerance_seconds": 0.000002,
				"duration_scope": (
					gf_maintenance.gf_gut_sharding.JUNIT_LIFECYCLE_DURATION_SCOPE
				),
				"test_count": 1,
				"status_counts": {
					"passed": 1,
					"failed": 0,
					"pending": 0,
					"no_asserts": 0,
					"skipped": 0,
				},
				"failure_assertion_count": 0,
				"pending_assertion_count": 0,
				"failure_test_count_lower_bound": 0,
				"failure_test_count_upper_bound": 0,
				"assertion_count": 1,
				"lifecycle_assertion_count": 0,
				"assertion_counts_complete": True,
				"assertion_count_unknown_reason": None,
				"tests": [{
					"name": "test_fixture",
					"duration_seconds": duration,
					"status": "passed",
					"assertion_count": 1,
				}],
			})
		total_duration = gf_maintenance.gf_gut_sharding._finite_sum(  # noqa: SLF001
			(
				float(script["duration_seconds"])
				for script in script_reports
			),
			"fixture_duration_invalid",
			"Fixture duration must remain finite.",
		)
		return {
			"schema_version": 1,
			"ok": True,
			"source_format": "gut_junit_xml",
			"junit_sha256": "a" * 64,
			"provenance_sha256": "b" * 64,
			"input_complete": True,
			"completeness_basis": (
				gf_maintenance.gf_gut_sharding.JUNIT_COMPLETENESS_CONTROLLED_RUN
			),
			"script_count": len(scripts),
			"covered_script_count": len(scripts),
			"test_count": len(scripts),
			"duration_seconds": total_duration,
			"testcase_duration_seconds": total_duration,
			"duration_scope": (
				gf_maintenance.gf_gut_sharding.JUNIT_LIFECYCLE_DURATION_SCOPE
			),
			"status_counts": {
				"passed": len(scripts),
				"failed": 0,
				"pending": 0,
				"no_asserts": 0,
				"skipped": 0,
			},
			"failure_test_count": 0,
			"failure_assertion_count": 0,
			"pending_assertion_count": 0,
			"assertion_count": len(scripts),
			"lifecycle_assertion_count": 0,
			"assertion_counts_complete": True,
			"assertion_count_unknown_reason": None,
			"scripts": script_reports,
		}

	@staticmethod
	def _successful_worker_report(
		request: dict[str, object],
		junit: dict[str, object],
	) -> dict[str, object]:
		report = gf_maintenance.gf_gut_shard_worker._empty_report(request)
		report.update({
			"ok": True,
			"import_run_count": 1,
			"gut_run_count": 1,
			"import_result": {
				"ok": True,
				"exit_code": 0,
				"timed_out": False,
				"cancelled": False,
				"duration_seconds": 0.0,
			},
			"gut_result": {
				"ok": True,
				"exit_code": 0,
				"timed_out": False,
				"cancelled": False,
				"duration_seconds": 0.0,
			},
			"junit": junit,
			"junit_digest": gf_maintenance.gf_gut_shard_worker.canonical_digest(junit),
			"lifecycle_ok": True,
			"process_boundary_quiescent": True,
			"worker_cleanup_complete": True,
			"workspace_cleanup_permitted": True,
			"continuation_safe": True,
			"duration_seconds": 0.0,
		})
		return report

	@staticmethod
	def _failed_worker_report(
		request: dict[str, object],
		*,
		kind: str = "worker_import_failed",
	) -> dict[str, object]:
		report = gf_maintenance.gf_gut_shard_worker._empty_report(request)
		report["workspace_cleanup_permitted"] = True
		if kind == "worker_import_failed":
			report["import_run_count"] = 1
			report["import_result"] = {
				"ok": False,
				"exit_code": 1,
				"timed_out": False,
				"cancelled": False,
				"duration_seconds": 0.01,
			}
			report["duration_seconds"] = 0.01
			report["continuation_safe"] = True
		report["issues"].append({
			"kind": kind,
			"message": "fixture",
			"phase": "import" if kind == "worker_import_failed" else "worker",
		})
		return report

	def _candidate_worker_reports(
		self,
		workspace: Path,
		*,
		gut_timeout: int | None = None,
	) -> list[dict[str, object]]:
		manifest_digest = gf_maintenance.gf_gut_sharding.canonical_digest(self.MANIFEST)
		inventory_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
			list(self.INVENTORY)
		)
		import_timeout = gf_maintenance.resolve_check_timeout_seconds(
			"godot_import", None
		)
		resolved_gut_timeout = gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(
			gut_timeout
		)
		reports: list[dict[str, object]] = []
		for index, shard in enumerate(self.MANIFEST["shards"]):
			candidate_workspace = workspace / f"candidate-{index}"
			candidate_workspace.mkdir(exist_ok=True)
			reports.append(self._successful_worker_report(
				gf_maintenance.make_gut_shard_worker_request(
					shard,
					candidate_workspace,
					workspace_fingerprint_value="1" * 64,
					manifest_digest=manifest_digest,
					inventory_digest=inventory_digest,
					remaining_seconds=float(
						gf_maintenance.gut_shard_worker_total_timeout_seconds(
							import_timeout,
							resolved_gut_timeout,
						)
					),
					import_timeout_seconds=import_timeout,
					gut_timeout_seconds=resolved_gut_timeout,
				),
				self._junit(shard["scripts"]),
			))
		return reports

	def _control_worker_report(self, workspace: Path) -> dict[str, object]:
		control_workspace = workspace / "control"
		control_workspace.mkdir(exist_ok=True)
		import_timeout = gf_maintenance.resolve_check_timeout_seconds(
			"godot_import", None
		)
		gut_timeout = gf_maintenance.resolve_gut_shard_observation_timeout_seconds(None)
		request = gf_maintenance.make_gut_shard_worker_request(
			{
				"name": gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME,
				"role": gf_maintenance.gf_gut_shard_worker.CONTROL_ROLE,
				"scripts": list(self.INVENTORY),
			},
			control_workspace,
			workspace_fingerprint_value="1" * 64,
			manifest_digest=gf_maintenance.gf_gut_sharding.canonical_digest(
				self.MANIFEST
			),
			inventory_digest=gf_maintenance.gf_gut_sharding.canonical_digest(
				list(self.INVENTORY)
			),
			remaining_seconds=float(
				gf_maintenance.gut_shard_worker_total_timeout_seconds(
					import_timeout,
					gut_timeout,
				)
			),
			import_timeout_seconds=import_timeout,
			gut_timeout_seconds=gut_timeout,
			mode=gf_maintenance.gf_gut_shard_worker.CONTROL_MODE,
		)
		return self._successful_worker_report(
			request,
			self._junit(list(self.INVENTORY)),
		)

	def test_report_envelope_is_non_authoritative_and_has_zero_reuse(self) -> None:
		self.assertEqual(
			gf_maintenance.WINDOWS_PARALLEL_VALIDATION_ROOT_MAX_CHARACTERS,
			19,
		)
		report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=False)
		self.assertEqual(set(report), self.TOP_LEVEL_FIELDS)
		self.assertEqual(report["mode"], "sharded_observation")
		self.assertFalse(report["authoritative"])
		self.assertFalse(report["merge_evidence"])
		self.assertFalse(report["qualified"])
		self.assertEqual(report["qualification_status"], "not_requested")
		self.assertEqual(report["isolation_probe"]["probe_count"], 0)
		self.assertEqual(
			report["observation_policy"],
			{
				"affects_check_graph": False,
				"affects_suite_membership": False,
				"authoritative_result_replaced": False,
				"skip_count": 0,
				"cache_read_count": 0,
				"cache_write_count": 0,
				"reuse_count": 0,
			},
		)

	def test_timeout_override_only_raises_candidate_floor_and_parent_is_bounded(self) -> None:
		self.assertEqual(gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(None), 600)
		self.assertEqual(gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(30), 600)
		self.assertEqual(gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(900), 900)
		self.assertEqual(
			gf_maintenance.make_gut_shard_run_report(
				jobs=2,
				qualify=True,
			)["control_gut_timeout_seconds"],
			1800,
		)
		self.assertEqual(
			gf_maintenance.GUT_SHARD_RUN_WORKER_PREFLIGHT_ALLOWANCE_SECONDS,
			math.ceil(
				2 * gf_maintenance.gf_gut_sharding.INVENTORY_DEADLINE_SECONDS
			)
			+ gf_maintenance.GUT_SHARD_RUN_WORKER_NON_INVENTORY_PREFLIGHT_ALLOWANCE_SECONDS,
		)
		self.assertEqual(
			gf_maintenance.gut_shard_worker_total_timeout_seconds(600, 600),
			1320,
		)
		self.assertEqual(
			gf_maintenance.gut_shard_worker_total_timeout_seconds(600, 1200),
			1920,
		)
		self.assertEqual(
			gf_maintenance.gut_shard_run_total_timeout_seconds(
				9,
				2,
				gut_timeout_seconds=600,
				qualify=False,
			),
			6900,
		)
		self.assertEqual(
			gf_maintenance.gut_shard_run_total_timeout_seconds(
				9,
				2,
				gut_timeout_seconds=600,
				qualify=True,
			),
			9420,
		)
		overridden_report = gf_maintenance.make_gut_shard_run_report(
			jobs=2,
			qualify=True,
			gut_timeout_seconds=1500,
		)
		self.assertEqual(overridden_report["candidate_gut_timeout_seconds"], 1500)
		self.assertEqual(overridden_report["control_gut_timeout_seconds"], 1800)
		self.assertEqual(overridden_report["total_timeout_seconds"], 13920)
		self.assertEqual(
			overridden_report["total_timeout_seconds"]
			- gf_maintenance.gut_shard_run_total_timeout_seconds(
				9,
				2,
				gut_timeout_seconds=1500,
				qualify=False,
			),
			gf_maintenance.gut_shard_worker_total_timeout_seconds(600, 1800),
		)
		with self.assertRaisesRegex(ValueError, "phase timeout ceiling"):
			gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(
				gf_maintenance.gf_gut_shard_worker.MAX_PHASE_TIMEOUT_SECONDS + 1
			)
		for invalid in (-1, 0):
			with self.subTest(invalid=invalid), self.assertRaisesRegex(
				ValueError,
				"positive seconds",
			):
				gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(invalid)
			with self.assertRaisesRegex(ValueError, "positive seconds"):
				gf_maintenance.gut_shard_run(timeout_seconds=invalid)
		for invalid in (True, 1.5):
			with self.subTest(invalid=invalid), self.assertRaisesRegex(
				TypeError,
				"must be integers",
			):
				gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(invalid)
			with self.assertRaisesRegex(TypeError, "must be integers"):
				gf_maintenance.gut_shard_run(timeout_seconds=invalid)

	def test_cli_defaults_to_two_workers_and_forwards_qualification(self) -> None:
		report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=True)
		with mock.patch.object(
			sys,
			"argv",
			["gf_maintenance.py", "gut-shard-run", "--qualify", "--json"],
		), mock.patch.object(
			gf_maintenance,
			"gut_shard_run",
			return_value=report,
		) as runner, mock.patch.object(
			gf_maintenance.maintenance_rendering,
			"print_output",
		) as print_output:
			exit_code = gf_maintenance.main()
		self.assertEqual(exit_code, 1)
		runner.assert_called_once_with(jobs=2, timeout_seconds=None, qualify=True)
		print_output.assert_called_once()

	def test_cli_rejects_out_of_range_shard_timeouts_before_execution(self) -> None:
		for invalid in ("0", "7201", "not-an-integer"):
			stdout = io.StringIO()
			stderr = io.StringIO()
			with self.subTest(invalid=invalid), mock.patch.object(
				sys,
				"argv",
				["gf_maintenance.py", "gut-shard-run", "--timeout", invalid, "--json"],
			), mock.patch.object(
				gf_maintenance,
				"gut_shard_run",
			) as runner, contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(
				stderr,
			), self.assertRaises(
				SystemExit,
			) as raised:
				gf_maintenance.main()
			self.assertEqual(raised.exception.code, 2)
			runner.assert_not_called()
			self.assertEqual(stdout.getvalue(), "")
			self.assertIn("between 1 and 7200 seconds", stderr.getvalue())
			self.assertNotIn("Traceback", stderr.getvalue())

	def test_cli_shard_timeout_parser_accepts_worker_phase_bounds(self) -> None:
		for valid in ("1", "600", "7200"):
			with self.subTest(valid=valid):
				self.assertEqual(
					gf_maintenance.parse_gut_shard_run_timeout_seconds(valid),
					int(valid),
				)
		for invalid in ("0", "7201", "1.5"):
			with self.subTest(invalid=invalid), self.assertRaises(
				gf_maintenance.argparse.ArgumentTypeError,
			):
				gf_maintenance.parse_gut_shard_run_timeout_seconds(invalid)

	def test_top_level_run_captures_once_and_accepts_all_candidate_reports(self) -> None:
		captured = mock.Mock(
			workspace_fingerprint="1" * 64,
		)
		with tempfile.TemporaryDirectory() as temporary_directory:
			worker_reports = self._candidate_worker_reports(Path(temporary_directory))
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				worker_reports,
			)
			with mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"capture_workspace",
				return_value=captured,
			) as capture, mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
			), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"discover_gut_test_scripts",
				return_value=self.INVENTORY,
			) as discover_inventory, mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"load_and_validate_manifest",
				return_value=self.MANIFEST,
			), mock.patch.object(
				gf_maintenance,
				"validate_gut_shard_runtime_source_binding",
				wraps=gf_maintenance.validate_gut_shard_runtime_source_binding,
			) as runtime_binding, mock.patch.object(
				gf_maintenance,
				"managed_validation_directory",
				return_value=contextlib.nullcontext(Path(temporary_directory)),
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
				return_value={
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path",
						"user_dir",
						"data_dir",
						"config_dir",
						"cache_dir",
					],
					"private_roots": {"a": "random-a", "b": "random-b"},
				},
			) as isolation_probe, mock.patch.object(
				gf_maintenance,
				"execute_gut_shard_candidate_reports",
				return_value=(worker_reports, 9, []),
			) as candidates, mock.patch.object(
				gf_maintenance,
				"aggregate_gut_shard_candidate_reports",
				return_value=aggregate,
			):
				call_order = mock.Mock()
				call_order.attach_mock(isolation_probe, "isolation_probe")
				call_order.attach_mock(candidates, "candidates")
				report = gf_maintenance.gut_shard_run()
		self.assertTrue(report["ok"], report["issues"])
		self.assertTrue(report["candidate_eligible"])
		self.assertFalse(report["authoritative"])
		self.assertFalse(report["merge_evidence"])
		self.assertEqual(report["executed_shard_count"], 9)
		self.assertEqual(report["completed_shard_count"], 9)
		self.assertEqual(report["successful_shard_count"], 9)
		self.assertEqual(report["failed_shard_count"], 0)
		self.assertEqual(report["unreported_shard_count"], 0)
		self.assertEqual(report["not_scheduled_shard_count"], 0)
		self.assertEqual(
			report["isolation_probe"],
			{
				"ok": True,
				"probe_count": 2,
				"fields": [
					"marker_path",
					"user_dir",
					"data_dir",
					"config_dir",
					"cache_dir",
				],
			},
		)
		capture.assert_called_once()
		discover_inventory.assert_called_once_with(
			gf_maintenance.ROOT,
			deadline=capture.call_args.kwargs["deadline"],
		)
		self.assertEqual(runtime_binding.call_count, 2)
		isolation_probe.assert_called_once()
		self.assertEqual(
			[call[0] for call in call_order.mock_calls[:2]],
			["isolation_probe", "candidates"],
		)
		self.assertEqual(candidates.call_args.kwargs["jobs"], 2)
		self.assertEqual(
			candidates.call_args.kwargs["runtime_source_digest"],
			report["runtime_source_digest"],
		)
		self.assertEqual(candidates.call_args.kwargs["gut_timeout_seconds"], 600)
		self.assertIsInstance(
			candidates.call_args.kwargs["cancellation_event"],
			threading.Event,
		)
		self.assertFalse(candidates.call_args.kwargs["cancellation_event"].is_set())

	def test_isolation_probe_failure_starts_zero_candidate_workers(self) -> None:
		captured = mock.Mock(workspace_fingerprint="1" * 64)
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"capture_workspace",
			return_value=captured,
		), mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"assert_source_matches_snapshot",
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"discover_gut_test_scripts",
			return_value=self.INVENTORY,
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"load_and_validate_manifest",
			return_value=self.MANIFEST,
		), mock.patch.object(
			gf_maintenance,
			"managed_validation_directory",
			return_value=contextlib.nullcontext(Path(temporary_directory)),
		), mock.patch.object(
			gf_maintenance,
			"run_parallel_godot_isolation_probe",
			side_effect=gf_maintenance.WorkspaceSnapshotError("probe failed closed"),
		), mock.patch.object(
			gf_maintenance,
			"execute_gut_shard_candidate_reports",
		) as candidates:
			report = gf_maintenance.gut_shard_run()
		self.assertFalse(report["ok"])
		self.assertEqual(report["executed_shard_count"], 0)
		self.assertEqual(
			report["isolation_probe"],
			{
				"ok": False,
				"probe_count": 0,
				"fields": [
					"marker_path",
					"user_dir",
					"data_dir",
					"config_dir",
					"cache_dir",
				],
			},
		)
		candidates.assert_not_called()

	def test_isolation_probe_unproven_boundary_forbids_validation_root_cleanup(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parallel_root = Path(temporary_directory)
			resolved_godot = str((parallel_root / "fixture-godot").resolve())
			cleanup_state = {"permitted": True}
			results = [
				gf_maintenance.ParallelShardResult(
					name=label,
					command=(resolved_godot,),
					workspace=parallel_root / "p" / label,
					exit_code=0,
					process_exit_code=0,
					stdout="",
					stderr="",
					timed_out=False,
					cancelled=False,
					duration_seconds=0.1,
					pid=index + 1,
					started=True,
					process_boundary_quiescent=(label == "a"),
				)
				for index, label in enumerate(("a", "b"))
			]
			with mock.patch.object(
				gf_maintenance,
				"resolve_godot_executable",
				return_value=resolved_godot,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				return_value=results,
			):
				with self.assertRaisesRegex(
					gf_maintenance.WorkspaceSnapshotError,
					"process-boundary cleanup",
				):
					gf_maintenance.run_parallel_godot_isolation_probe(
						parallel_root,
						deadline=time.perf_counter() + 10.0,
						output_callback=None,
						cleanup_state=cleanup_state,
					)
			self.assertFalse(cleanup_state["permitted"])

	def test_isolation_probe_no_child_start_failure_permits_root_cleanup(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			cleanup_state = {"permitted": True}
			missing_executable = Path(temporary_directory) / "missing-godot"
			with mock.patch.object(
				gf_maintenance,
				"resolve_godot_executable",
				return_value=str(missing_executable),
			):
				with self.assertRaisesRegex(
					gf_maintenance.WorkspaceSnapshotError,
					"failed",
				):
					gf_maintenance.run_parallel_godot_isolation_probe(
						Path(temporary_directory),
						deadline=time.perf_counter() + 10.0,
						output_callback=None,
						cleanup_state=cleanup_state,
					)
			self.assertTrue(cleanup_state["permitted"])

	def test_isolation_probe_base_exception_keeps_cleanup_fail_closed(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			cleanup_state = {"permitted": True}
			resolved_godot = str(
				(Path(temporary_directory) / "fixture-godot").resolve()
			)
			with mock.patch.object(
				gf_maintenance,
				"resolve_godot_executable",
				return_value=resolved_godot,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				side_effect=KeyboardInterrupt("fixture probe interruption"),
			):
				with self.assertRaisesRegex(KeyboardInterrupt, "probe interruption"):
					gf_maintenance.run_parallel_godot_isolation_probe(
						Path(temporary_directory),
						deadline=time.perf_counter() + 10.0,
						output_callback=None,
						cleanup_state=cleanup_state,
					)
			self.assertFalse(cleanup_state["permitted"])

	def test_qualification_runs_one_original_timeout_control_after_candidates(self) -> None:
		captured = mock.Mock(workspace_fingerprint="1" * 64)
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			worker_reports = self._candidate_worker_reports(
				workspace,
				gut_timeout=900,
			)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST, self.INVENTORY, worker_reports,
			)
			control = self._control_worker_report(workspace)
			equivalence = gf_maintenance.compare_gut_shard_qualification(
				aggregate,
				control,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				candidate_reports=worker_reports,
			)
			with mock.patch.object(
				gf_maintenance.gf_parallel_validation,
			"capture_workspace",
			return_value=captured,
		), mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"assert_source_matches_snapshot",
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"discover_gut_test_scripts",
			return_value=self.INVENTORY,
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"load_and_validate_manifest",
			return_value=self.MANIFEST,
		), mock.patch.object(
			gf_maintenance,
			"managed_validation_directory",
			return_value=contextlib.nullcontext(Path(temporary_directory)),
		), mock.patch.object(
			gf_maintenance,
			"run_parallel_godot_isolation_probe",
			return_value={
				"ok": True,
				"probe_count": 2,
				"fields": [
					"marker_path",
					"user_dir",
					"data_dir",
					"config_dir",
					"cache_dir",
				],
			},
		), mock.patch.object(
			gf_maintenance,
			"execute_gut_shard_candidate_reports",
			return_value=(worker_reports, 9, []),
		), mock.patch.object(
			gf_maintenance,
			"aggregate_gut_shard_candidate_reports",
			return_value=aggregate,
		), mock.patch.object(
			gf_maintenance,
			"execute_gut_shard_control_report",
			return_value=(control, 1, []),
		) as control_runner, mock.patch.object(
			gf_maintenance,
			"compare_gut_shard_qualification",
			return_value=equivalence,
		) as compare:
				report = gf_maintenance.gut_shard_run(
				timeout_seconds=900,
				qualify=True,
			)
		self.assertTrue(report["ok"], report["issues"])
		self.assertTrue(report["qualified"])
		self.assertEqual(report["qualification_status"], "qualified")
		control_runner.assert_called_once()
		self.assertEqual(control_runner.call_args.kwargs["gut_timeout_seconds"], 1800)
		self.assertEqual(compare.call_count, 2)
		for call in compare.call_args_list:
			self.assertEqual(call.args, (report["aggregate"], control))
			self.assertEqual(call.kwargs, {
				"manifest": self.MANIFEST,
				"inventory": self.INVENTORY,
				"candidate_reports": worker_reports,
			})

	def test_comparison_exception_returns_closed_infrastructure_report(self) -> None:
		captured = mock.Mock(workspace_fingerprint="1" * 64)
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			worker_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				worker_reports,
			)
			control = self._control_worker_report(workspace)
			with mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"capture_workspace",
				return_value=captured,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
			), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"discover_gut_test_scripts",
				return_value=self.INVENTORY,
			), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"load_and_validate_manifest",
				return_value=self.MANIFEST,
			), mock.patch.object(
				gf_maintenance,
				"managed_validation_directory",
				return_value=contextlib.nullcontext(workspace),
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
				return_value={
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
			), mock.patch.object(
				gf_maintenance,
				"execute_gut_shard_candidate_reports",
				return_value=(worker_reports, len(worker_reports), []),
			), mock.patch.object(
				gf_maintenance,
				"aggregate_gut_shard_candidate_reports",
				return_value=aggregate,
			), mock.patch.object(
				gf_maintenance,
				"execute_gut_shard_control_report",
				return_value=(control, 1, []),
			), mock.patch.object(
				gf_maintenance,
				"compare_gut_shard_qualification",
				side_effect=RuntimeError("synthetic comparison failure"),
			) as compare:
				report = gf_maintenance.gut_shard_run(qualify=True)
		self.assertFalse(report["ok"])
		self.assertFalse(report["candidate_eligible"])
		self.assertFalse(report["qualified"])
		self.assertEqual(report["qualification_status"], "infrastructure_failed")
		self.assertIsNone(report["equivalence"])
		self.assertEqual(compare.call_count, 1)
		self.assertIn(
			"gut_shard_comparison_failed",
			{issue["kind"] for issue in report["issues"]},
		)

	def test_final_source_drift_revokes_candidate_and_qualification(self) -> None:
		captured = mock.Mock(workspace_fingerprint="1" * 64)
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)

			@contextlib.contextmanager
			def retained_validation_root(**kwargs: object) -> object:
				try:
					yield workspace
				finally:
					cleanup_permitted = kwargs["cleanup_permitted"]
					if not cleanup_permitted():
						kwargs["cleanup_errors"].append(
							"Retained validation root after final source drift."
						)

			worker_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST, self.INVENTORY, worker_reports,
			)
			control = self._control_worker_report(workspace)
			equivalence = gf_maintenance.compare_gut_shard_qualification(
				aggregate,
				control,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				candidate_reports=worker_reports,
			)
			with mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"capture_workspace",
				return_value=captured,
		), mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"assert_source_matches_snapshot",
			side_effect=[
				None,
				gf_maintenance.gf_parallel_validation.WorkspaceDriftError(
					"final source drift"
				),
			],
		) as source_check, mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"discover_gut_test_scripts",
			return_value=self.INVENTORY,
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"load_and_validate_manifest",
			return_value=self.MANIFEST,
		), mock.patch.object(
			gf_maintenance,
			"managed_validation_directory",
			side_effect=retained_validation_root,
		), mock.patch.object(
			gf_maintenance,
			"run_parallel_godot_isolation_probe",
			return_value={
				"ok": True,
				"probe_count": 2,
				"fields": [
					"marker_path",
					"user_dir",
					"data_dir",
					"config_dir",
					"cache_dir",
				],
			},
		), mock.patch.object(
			gf_maintenance,
			"execute_gut_shard_candidate_reports",
			return_value=(worker_reports, 9, []),
		), mock.patch.object(
			gf_maintenance,
			"aggregate_gut_shard_candidate_reports",
			return_value=aggregate,
		), mock.patch.object(
			gf_maintenance,
			"execute_gut_shard_control_report",
			return_value=(control, 1, []),
		), mock.patch.object(
			gf_maintenance,
			"compare_gut_shard_qualification",
			return_value=equivalence,
		):
				report = gf_maintenance.gut_shard_run(qualify=True)
		self.assertEqual(source_check.call_count, 2)
		self.assertFalse(report["ok"])
		self.assertFalse(report["candidate_eligible"])
		self.assertFalse(report["qualified"])
		self.assertEqual(report["qualification_status"], "cleanup_failed")
		self.assertIn("final source drift", "\n".join(
			issue["message"] for issue in report["issues"]
		))

	def test_command_is_outside_checks_suites_dependencies_and_workflows(self) -> None:
		self.assertNotIn("gut_shard_run", gf_maintenance.CHECK_DEFINITIONS)
		self.assertTrue(all(
			"gut_shard_run" not in checks
			for checks in gf_maintenance.CHECK_SUITES.values()
		))
		self.assertTrue(all(
			"gut_shard_run" not in dependencies
			for dependencies in gf_maintenance.CHECK_DEPENDENCIES.values()
		))
		for relative_path in (
			".github/workflows/ci.yml",
			".github/workflows/ci-manual.yml",
			".github/workflows/release.yml",
		):
			self.assertNotIn("gut-shard-run", (ROOT / relative_path).read_text(encoding="utf-8"))

	def test_worker_request_binds_exact_workspace_selection_and_remaining_duration(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			request = gf_maintenance.make_gut_shard_worker_request(
				{
					"name": "gut-lane-a",
					"role": "lane",
					"scripts": ["res://tests/gf_core/a/test_a.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=123.5,
				import_timeout_seconds=600,
				gut_timeout_seconds=900,
			)
		self.assertEqual(set(request), gf_maintenance.gf_gut_shard_worker.REQUEST_KEYS)
		self.assertEqual(request["workspace_path"], str(workspace.resolve()))
		self.assertEqual(request["mode"], gf_maintenance.gf_gut_shard_worker.CANDIDATE_MODE)
		self.assertEqual(request["remaining_seconds"], 123.5)
		self.assertNotIn("deadline", request)

	def test_direct_worker_failed_report_is_accepted_only_when_request_matches(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory) / "workspace"
			workspace.mkdir()
			request = gf_maintenance.make_gut_shard_worker_request(
				{
					"name": "gut-lane-a",
					"role": "lane",
					"scripts": ["res://tests/gf_core/a/test_a.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			)
			report = gf_maintenance.gf_gut_shard_worker._empty_report(request)
			report["issues"].append({
				"kind": "fixture_failure",
				"message": "fixture",
				"phase": "gut",
			})
			with mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value={"fingerprint": "1" * 64},
			):
				loaded = gf_maintenance.validate_direct_gut_shard_worker_report(
					report,
					request,
					workspace,
					git_process=_SHARED_PROCESS_AUTHORITY.git,
					expected_workspace_fingerprint="1" * 64,
					deadline=time.perf_counter() + 10.0,
				)
				self.assertEqual(loaded, report)
				with self.assertRaisesRegex(ValueError, "parent request"):
					gf_maintenance.validate_direct_gut_shard_worker_report(
						report,
						{**request, "nonce": "fe" * 32},
						workspace,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						expected_workspace_fingerprint="1" * 64,
						deadline=time.perf_counter() + 10.0,
					)

	def test_direct_worker_wave_is_parallel_ordered_and_never_nests_parallel_shards(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		with contextlib.nullcontext(temporary_owner.name) as temporary_directory:
			root = Path(temporary_directory)
			workspaces = {}
			requests = []
			for index, name in enumerate(("gut-lane-a", "gut-lane-b")):
				workspace = root / f"s{index}"
				workspace.mkdir()
				workspaces[name] = workspace
				requests.append(gf_maintenance.make_gut_shard_worker_request(
					{
						"name": name,
						"role": "lane",
						"scripts": [f"res://tests/gf_core/{name}/test_fixture.gd"],
					},
					workspace,
					workspace_fingerprint_value="1" * 64,
					manifest_digest="2" * 64,
					inventory_digest="3" * 64,
					remaining_seconds=120.0,
					import_timeout_seconds=60,
					gut_timeout_seconds=60,
				))
		barrier = threading.Barrier(2)
		second_finished = threading.Event()
		active = 0
		maximum_active = 0
		active_lock = threading.Lock()

		def run_worker(
			request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			nonlocal active, maximum_active
			with active_lock:
				active += 1
				maximum_active = max(maximum_active, active)
			try:
				barrier.wait(timeout=2.0)
				if request["shard_name"] == "gut-lane-b":
					second_finished.set()
				else:
					self.assertTrue(second_finished.wait(timeout=2.0))
				return self._successful_worker_report(
					request,
					self._junit(request["scripts"]),
				)
			finally:
				with active_lock:
					active -= 1

		with mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=run_worker,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value={"fingerprint": "1" * 64},
		), mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"run_parallel_shards",
			side_effect=AssertionError("nested worker supervisor forbidden"),
		) as nested_runner:
			reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
				requests,
				workspaces,
				expected_workspace_fingerprint="1" * 64,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				deadline=time.perf_counter() + 10.0,
				cancellation_event=threading.Event(),
			)
		self.assertEqual(issues, [])
		self.assertEqual(executed, 2)
		self.assertEqual(maximum_active, 2)
		self.assertEqual(
			[report["request"]["shard_name"] for report in reports],
			["gut-lane-a", "gut-lane-b"],
		)
		nested_runner.assert_not_called()

	def test_direct_worker_wave_deadline_sets_shared_cancellation(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		with contextlib.nullcontext(temporary_owner.name) as temporary_directory:
			workspace = Path(temporary_directory)
			request = gf_maintenance.make_gut_shard_worker_request(
				{
					"name": "gut-lane-a",
					"role": "lane",
					"scripts": ["res://tests/gf_core/a/test_a.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			)
		cancellation_event = threading.Event()

		def wait_for_cancellation(
			worker_request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			self.assertTrue(cancellation_event.wait(timeout=2.0))
			return self._failed_worker_report(worker_request, kind="worker_cancelled")

		with mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=wait_for_cancellation,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=TimeoutError("synthetic expired fingerprint deadline"),
		):
			reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
				[request],
				{"gut-lane-a": workspace},
				expected_workspace_fingerprint="1" * 64,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				deadline=time.perf_counter() + 0.02,
				cancellation_event=cancellation_event,
			)
		self.assertTrue(cancellation_event.is_set())
		self.assertEqual(executed, 1)
		self.assertEqual(reports, [])
		self.assertEqual(
			[issue["kind"] for issue in issues],
			["gut_shard_worker_wave_deadline_exhausted"],
		)

	def test_direct_worker_boundary_can_precede_peer_wave_deadline(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		root = Path(temporary_owner.name)
		workspaces: dict[str, Path] = {}
		requests: list[dict[str, object]] = []
		for index, name in enumerate(("gut-lane-a", "gut-lane-b")):
			workspace = root / f"s{index}"
			workspace.mkdir()
			workspaces[name] = workspace
			requests.append(gf_maintenance.make_gut_shard_worker_request(
				{
					"name": name,
					"role": "lane",
					"scripts": [f"res://tests/gf_core/{name}/test_fixture.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			))
		barrier = threading.Barrier(2)
		cancellation_event = threading.Event()
		cleanup_state = {"permitted": True}
		worker_deadline = time.perf_counter() + 1.0

		def run_worker(
			request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			barrier.wait(timeout=2.0)
			if request["shard_name"] == "gut-lane-b":
				self.assertTrue(cancellation_event.wait(timeout=2.0))
				while time.perf_counter() <= worker_deadline + 0.03:
					time.sleep(0.005)
			return self._successful_worker_report(
				request,
				self._junit(request["scripts"]),
			)

		def fingerprint(
			workspace: Path,
			*,
			git_process: gf_process_authority.FrozenGitProcess,
			deadline: float | None = None,
		) -> dict[str, str]:
			self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
			if workspace == workspaces["gut-lane-a"]:
				boundary_error = (
					gf_maintenance.gf_maintenance_check_graph
					.WorkspaceFingerprintProcessBoundaryError
				)
				raise boundary_error("synthetic early fingerprint boundary debt")
			raise TimeoutError("synthetic peer report validation deadline")

		with mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=run_worker,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=fingerprint,
		):
			reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
				requests,
				workspaces,
				expected_workspace_fingerprint="1" * 64,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				deadline=worker_deadline,
				cancellation_event=cancellation_event,
				cleanup_state=cleanup_state,
			)
		self.assertEqual(reports, [])
		self.assertEqual(executed, 2)
		self.assertTrue(cancellation_event.is_set())
		self.assertFalse(cleanup_state["permitted"])
		self.assertEqual(
			[issue["kind"] for issue in issues],
			[
				"gut_shard_workspace_fingerprint_boundary_unproven",
				"gut_shard_worker_wave_deadline_exhausted",
			],
		)

	def test_direct_worker_boundary_can_precede_retained_peer_deadline_debt(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		root = Path(temporary_owner.name)
		workspaces: dict[str, Path] = {}
		requests: list[dict[str, object]] = []
		for index, name in enumerate(("gut-lane-a", "gut-lane-b")):
			workspace = root / f"s{index}"
			workspace.mkdir()
			workspaces[name] = workspace
			requests.append(gf_maintenance.make_gut_shard_worker_request(
				{
					"name": name,
					"role": "lane",
					"scripts": [f"res://tests/gf_core/{name}/test_fixture.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			))
		barrier = threading.Barrier(2)
		cancellation_event = threading.Event()
		cleanup_state = {"permitted": True}
		worker_deadline = time.perf_counter() + 1.0

		def run_worker(
			request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			barrier.wait(timeout=2.0)
			if request["shard_name"] == "gut-lane-a":
				return self._successful_worker_report(
					request,
					self._junit(request["scripts"]),
				)
			self.assertTrue(cancellation_event.wait(timeout=2.0))
			while time.perf_counter() <= worker_deadline + 0.03:
				time.sleep(0.005)
			retained = self._failed_worker_report(
				request,
				kind="worker_cancelled",
			)
			retained["workspace_cleanup_permitted"] = False
			retained["continuation_safe"] = False
			return retained

		def fingerprint(
			workspace: Path,
			*,
			git_process: gf_process_authority.FrozenGitProcess,
			deadline: float | None = None,
		) -> dict[str, str]:
			self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
			self.assertEqual(workspace, workspaces["gut-lane-a"])
			boundary_error = (
				gf_maintenance.gf_maintenance_check_graph
				.WorkspaceFingerprintProcessBoundaryError
			)
			raise boundary_error("synthetic early fingerprint boundary debt")

		with mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=run_worker,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=fingerprint,
		):
			reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
				requests,
				workspaces,
				expected_workspace_fingerprint="1" * 64,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				deadline=worker_deadline,
				cancellation_event=cancellation_event,
				cleanup_state=cleanup_state,
			)
		self.assertEqual(executed, 2)
		self.assertEqual(
			[report["request"]["shard_name"] for report in reports],
			["gut-lane-b"],
		)
		self.assertFalse(cleanup_state["permitted"])
		self.assertEqual(
			[issue["kind"] for issue in issues],
			[
				"gut_shard_workspace_fingerprint_boundary_unproven",
				"gut_shard_worker_wave_deadline_exhausted",
				"gut_shard_worker_infrastructure_failed",
				"gut_shard_workspace_ownership_unproven",
			],
		)

	def test_direct_worker_exception_cancels_and_drains_its_peer(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		with contextlib.nullcontext(temporary_owner.name) as temporary_directory:
			root = Path(temporary_directory)
			workspaces = {}
			requests = []
			for index, name in enumerate(("gut-lane-a", "gut-lane-b")):
				workspace = root / f"s{index}"
				workspace.mkdir()
				workspaces[name] = workspace
				requests.append(gf_maintenance.make_gut_shard_worker_request(
					{
						"name": name,
						"role": "lane",
						"scripts": [f"res://tests/gf_core/{name}/test_fixture.gd"],
					},
					workspace,
					workspace_fingerprint_value="1" * 64,
					manifest_digest="2" * 64,
					inventory_digest="3" * 64,
					remaining_seconds=120.0,
					import_timeout_seconds=60,
					gut_timeout_seconds=60,
				))
		barrier = threading.Barrier(2)
		peer_drained = threading.Event()
		cancellation_event = threading.Event()

		def run_worker(
			request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			barrier.wait(timeout=2.0)
			if request["shard_name"] == "gut-lane-a":
				raise RuntimeError("fixture worker crash")
			self.assertTrue(cancellation_event.wait(timeout=2.0))
			peer_drained.set()
			return self._failed_worker_report(request, kind="worker_cancelled")

		with mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=run_worker,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value={"fingerprint": "1" * 64},
		):
			reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
				requests,
				workspaces,
				expected_workspace_fingerprint="1" * 64,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				deadline=time.perf_counter() + 10.0,
				cancellation_event=cancellation_event,
			)
		self.assertTrue(cancellation_event.is_set())
		self.assertTrue(peer_drained.is_set())
		self.assertEqual(executed, 2)
		self.assertEqual(len(reports), 1)
		self.assertIn("gut_shard_worker_exception", {issue["kind"] for issue in issues})

	def test_direct_worker_submit_failure_retains_exact_launched_progress(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		root = Path(temporary_owner.name)
		workspaces = {}
		requests = []
		for index, name in enumerate(("gut-lane-a", "gut-lane-b")):
			workspace = root / f"s{index}"
			workspace.mkdir()
			workspaces[name] = workspace
			requests.append(gf_maintenance.make_gut_shard_worker_request(
				{
					"name": name,
					"role": "lane",
					"scripts": [f"res://tests/gf_core/{name}/test_fixture.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			))
		original_submit = concurrent.futures.ThreadPoolExecutor.submit
		submit_count = 0

		def fail_second_submit(
			executor: concurrent.futures.ThreadPoolExecutor,
			function: object,
			*args: object,
			**kwargs: object,
		) -> concurrent.futures.Future[object]:
			nonlocal submit_count
			submit_count += 1
			if submit_count == 2:
				raise RuntimeError("fixture submit failure")
			return original_submit(executor, function, *args, **kwargs)

		def run_worker(
			request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			del cancellation_event
			return self._successful_worker_report(
				request,
				self._junit(request["scripts"]),
			)

		cancellation_event = threading.Event()
		cleanup_state = {"permitted": True}
		with mock.patch.object(
			concurrent.futures.ThreadPoolExecutor,
			"submit",
			new=fail_second_submit,
		), mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=run_worker,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value={"fingerprint": "1" * 64},
		):
			reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
				requests,
				workspaces,
				expected_workspace_fingerprint="1" * 64,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				deadline=time.perf_counter() + 10.0,
				cancellation_event=cancellation_event,
				cleanup_state=cleanup_state,
			)
		self.assertTrue(cancellation_event.is_set())
		self.assertFalse(cleanup_state["permitted"])
		self.assertEqual(executed, 1)
		self.assertEqual(len(reports), 1)
		self.assertEqual(
			{issue["kind"] for issue in issues},
			{"gut_shard_worker_schedule_failed"},
		)

	def test_base_exception_sets_cancellation_before_executor_drains_workers(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		workspace = Path(temporary_owner.name)
		request = gf_maintenance.make_gut_shard_worker_request(
			{
				"name": "gut-lane-a",
				"role": "lane",
				"scripts": ["res://tests/gf_core/a/test_a.gd"],
			},
			workspace,
			workspace_fingerprint_value="1" * 64,
			manifest_digest="2" * 64,
			inventory_digest="3" * 64,
			remaining_seconds=120.0,
			import_timeout_seconds=60,
			gut_timeout_seconds=60,
		)
		worker_started = threading.Event()
		worker_drained = threading.Event()
		cancellation_event = threading.Event()

		def run_worker(
			worker_request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			worker_started.set()
			self.assertTrue(cancellation_event.wait(timeout=2.0))
			worker_drained.set()
			return self._failed_worker_report(worker_request, kind="worker_cancelled")

		def interrupted_wait(*_args: object, **_kwargs: object) -> object:
			self.assertTrue(worker_started.wait(timeout=2.0))
			raise KeyboardInterrupt("fixture interrupt")

		with mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=run_worker,
		), mock.patch.object(
			gf_maintenance.concurrent.futures,
			"wait",
			side_effect=interrupted_wait,
		):
			with self.assertRaises(KeyboardInterrupt):
				gf_maintenance.execute_gut_shard_worker_wave(
					[request],
					{"gut-lane-a": workspace},
					expected_workspace_fingerprint="1" * 64,
					process_authority=_SHARED_PROCESS_AUTHORITY,
					deadline=time.perf_counter() + 10.0,
					cancellation_event=cancellation_event,
				)
		self.assertTrue(cancellation_event.is_set())
		self.assertTrue(worker_drained.is_set())

	def test_closed_worker_failures_continue_through_every_candidate_wave(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		parallel_root = Path(temporary_owner.name)
		captured = mock.Mock(workspace_fingerprint="1" * 64)
		cancellation_event = threading.Event()
		seen_names = []

		def materialize(
			_captured: object,
			batch_root: Path,
			shards: list[dict[str, object]],
			*,
			git_process: gf_process_authority.FrozenGitProcess,
			deadline: float,
		) -> tuple[dict[str, Path], dict[str, tuple[int, int, int]]]:
			self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
			del deadline
			result = {}
			identities = {}
			for index, shard in enumerate(shards):
				workspace = batch_root / f"fixture-{index}"
				workspace.mkdir()
				result[shard["name"]] = workspace
				identities[shard["name"]] = (
					gf_maintenance.gf_parallel_validation._owned_directory_identity(  # noqa: SLF001
						workspace.lstat()
					)
				)
			return result, identities

		def run_worker(
			request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
			expected_workspace_identity: tuple[int, int, int],
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			self.assertIsInstance(expected_workspace_identity, tuple)
			self.assertLessEqual(
				request["remaining_seconds"],
				gf_maintenance.gut_shard_worker_total_timeout_seconds(60, 60),
			)
			seen_names.append(request["shard_name"])
			return self._failed_worker_report(request)

		with mock.patch.object(
			gf_maintenance,
			"materialize_gut_shard_workspaces",
			side_effect=materialize,
		), mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=run_worker,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value={"fingerprint": "1" * 64},
		), mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"assert_source_matches_snapshot",
		), mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"run_parallel_shards",
			side_effect=AssertionError("nested worker supervisor forbidden"),
		) as nested_runner:
			reports, executed, issues = gf_maintenance.execute_gut_shard_candidate_reports(
				captured,
				self.MANIFEST,
				parallel_root,
				jobs=2,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
				deadline=time.perf_counter() + 300.0,
				cancellation_event=cancellation_event,
			)
		self.assertFalse(cancellation_event.is_set())
		self.assertEqual(issues, [])
		self.assertEqual(executed, 9)
		self.assertEqual(len(reports), 9)
		self.assertCountEqual(
			seen_names,
			[shard["name"] for shard in self.MANIFEST["shards"]],
		)
		self.assertEqual(
			[report["request"]["shard_name"] for report in reports],
			[shard["name"] for shard in self.MANIFEST["shards"]],
		)
		nested_runner.assert_not_called()

	def test_worker_local_deadline_or_phase_timeout_cancels_later_waves(self) -> None:
		for failure_mode in ("deadline", "timed_out"):
			with self.subTest(failure_mode=failure_mode), tempfile.TemporaryDirectory() as temporary_directory:
				parallel_root = Path(temporary_directory)
				captured = mock.Mock(workspace_fingerprint="1" * 64)
				cancellation_event = threading.Event()
				seen_names: list[str] = []

				def materialize(
					_captured: object,
					batch_root: Path,
					shards: list[dict[str, object]],
					*,
					git_process: gf_process_authority.FrozenGitProcess,
					deadline: float,
				) -> tuple[dict[str, Path], dict[str, tuple[int, int, int]]]:
					self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
					del deadline
					result = {}
					identities = {}
					for index, shard in enumerate(shards):
						workspace = batch_root / f"fixture-{index}"
						workspace.mkdir()
						result[shard["name"]] = workspace
						identities[shard["name"]] = (
							gf_maintenance.gf_parallel_validation._owned_directory_identity(  # noqa: SLF001
								workspace.lstat()
							)
						)
					return result, identities

				def run_worker(
					request: dict[str, object],
					*,
					cancellation_event: threading.Event,
					process_authority: gf_process_authority.FrozenProcessAuthority,
					expected_workspace_identity: tuple[int, int, int],
				) -> dict[str, object]:
					self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
					self.assertIsInstance(expected_workspace_identity, tuple)
					seen_names.append(request["shard_name"])
					if failure_mode == "deadline":
						return self._failed_worker_report(
							request,
							kind="worker_deadline_exhausted",
						)
					report = self._failed_worker_report(
						request,
						kind="worker_import_failed",
					)
					report["issues"][0]["phase"] = "import"
					report["import_run_count"] = 1
					report["import_result"] = {
						"ok": False,
						"exit_code": 124,
						"timed_out": True,
						"cancelled": False,
						"duration_seconds": 0.1,
					}
					report["continuation_safe"] = False
					report["duration_seconds"] = 0.1
					return report

				with mock.patch.object(
					gf_maintenance,
					"materialize_gut_shard_workspaces",
					side_effect=materialize,
				), mock.patch.object(
					gf_maintenance.gf_gut_shard_worker,
					"run_worker",
					side_effect=run_worker,
				), mock.patch.object(
					gf_maintenance,
					"workspace_fingerprint",
					return_value={"fingerprint": "1" * 64},
				), mock.patch.object(
					gf_maintenance.gf_parallel_validation,
					"assert_source_matches_snapshot",
					side_effect=AssertionError("later wave checkpoint must not run"),
				) as source_check:
					reports, executed, issues = gf_maintenance.execute_gut_shard_candidate_reports(
						captured,
						self.MANIFEST,
						parallel_root,
						jobs=2,
						process_authority=_SHARED_PROCESS_AUTHORITY,
						manifest_digest="2" * 64,
						inventory_digest="3" * 64,
						import_timeout_seconds=60,
						gut_timeout_seconds=60,
						deadline=time.perf_counter() + 300.0,
						cancellation_event=cancellation_event,
					)
				self.assertTrue(cancellation_event.is_set())
				self.assertEqual(executed, 2)
				self.assertEqual(len(reports), 2)
				self.assertCountEqual(
					seen_names,
					[shard["name"] for shard in self.MANIFEST["shards"][:2]],
				)
				self.assertIn(
					"gut_shard_worker_deadline_exhausted",
					{issue["kind"] for issue in issues},
				)
				source_check.assert_not_called()

	def test_candidate_source_drift_preserves_completed_wave_progress(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parallel_root = Path(temporary_directory)
			captured = mock.Mock(workspace_fingerprint="1" * 64)
			cancellation_event = threading.Event()
			cleanup_state = {"permitted": True}

			def materialize(
				_captured: object,
				batch_root: Path,
				shards: list[dict[str, object]],
				*,
				git_process: gf_process_authority.FrozenGitProcess,
				deadline: float,
			) -> tuple[dict[str, Path], dict[str, tuple[int, int, int]]]:
				self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
				del deadline
				workspaces: dict[str, Path] = {}
				identities: dict[str, tuple[int, int, int]] = {}
				for index, shard in enumerate(shards):
					workspace = batch_root / f"s{index}"
					workspace.mkdir()
					workspaces[shard["name"]] = workspace
					identities[shard["name"]] = (
						gf_maintenance.gf_parallel_validation._owned_directory_identity(  # noqa: SLF001
							workspace.lstat()
						)
					)
				return workspaces, identities

			def completed_wave(
				requests: list[dict[str, object]],
				_workspace_by_name: dict[str, Path],
				**_kwargs: object,
			) -> tuple[list[dict[str, object]], int, list[dict[str, str]]]:
				return (
					[self._failed_worker_report(request) for request in requests],
					len(requests),
					[],
				)

			with mock.patch.object(
				gf_maintenance,
				"materialize_gut_shard_workspaces",
				side_effect=materialize,
			), mock.patch.object(
				gf_maintenance,
				"execute_gut_shard_worker_wave",
				side_effect=completed_wave,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
				side_effect=gf_maintenance.gf_parallel_validation.WorkspaceDriftError(
					"synthetic source drift"
				),
			):
				reports, executed, issues = (
					gf_maintenance.execute_gut_shard_candidate_reports(
						captured,
						self.MANIFEST,
						parallel_root,
						jobs=2,
						process_authority=_SHARED_PROCESS_AUTHORITY,
						manifest_digest="2" * 64,
						inventory_digest="3" * 64,
						import_timeout_seconds=60,
						gut_timeout_seconds=60,
						deadline=time.perf_counter() + 300.0,
						cancellation_event=cancellation_event,
						cleanup_state=cleanup_state,
					)
				)
			self.assertEqual(executed, 2)
			self.assertEqual(len(reports), 2)
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])
			self.assertIn(
				"gut_shard_candidate_source_verification_failed",
				{issue["kind"] for issue in issues},
			)

	def test_candidate_batch_cleanup_failure_cancels_and_forbids_outer_cleanup(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parallel_root = Path(temporary_directory)
			captured = mock.Mock(workspace_fingerprint="1" * 64)
			cancellation_event = threading.Event()
			cleanup_state = {"permitted": True}

			def materialize(
				_captured: object,
				batch_root: Path,
				shards: list[dict[str, object]],
				*,
				git_process: gf_process_authority.FrozenGitProcess,
				deadline: float,
			) -> tuple[dict[str, Path], dict[str, tuple[int, int, int]]]:
				self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
				del deadline
				result = {}
				identities = {}
				for index, shard in enumerate(shards):
					workspace = batch_root / f"fixture-{index}"
					workspace.mkdir()
					result[shard["name"]] = workspace
					identities[shard["name"]] = (
						gf_maintenance.gf_parallel_validation._owned_directory_identity(  # noqa: SLF001
							workspace.lstat()
						)
					)
				return result, identities

			def run_worker(
				request: dict[str, object],
				*,
				cancellation_event: threading.Event,
				process_authority: gf_process_authority.FrozenProcessAuthority,
				expected_workspace_identity: tuple[int, int, int],
			) -> dict[str, object]:
				self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
				self.assertIsInstance(expected_workspace_identity, tuple)
				return self._failed_worker_report(request)

			with mock.patch.object(
				gf_maintenance,
				"materialize_gut_shard_workspaces",
				side_effect=materialize,
			), mock.patch.object(
				gf_maintenance.gf_gut_shard_worker,
				"run_worker",
				side_effect=run_worker,
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value={"fingerprint": "1" * 64},
			), mock.patch.object(
				gf_maintenance,
				"remove_owned_gut_shard_workspace_batch",
				return_value="synthetic batch cleanup failure",
			):
				reports, executed, issues = gf_maintenance.execute_gut_shard_candidate_reports(
					captured,
					self.MANIFEST,
					parallel_root,
					jobs=2,
					process_authority=_SHARED_PROCESS_AUTHORITY,
					manifest_digest="2" * 64,
					inventory_digest="3" * 64,
					import_timeout_seconds=60,
					gut_timeout_seconds=60,
					deadline=time.perf_counter() + 300.0,
					cancellation_event=cancellation_event,
					cleanup_state=cleanup_state,
				)
			self.assertEqual(executed, 2)
			self.assertEqual(len(reports), 2)
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])
			self.assertIn(
				"gut_shard_workspace_cleanup_failed",
				{issue["kind"] for issue in issues},
			)

	def test_candidate_materialization_and_nested_cleanup_failure_forbid_outer_cleanup(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			cleanup_state = {"permitted": True}
			with mock.patch.object(
				gf_maintenance,
				"materialize_gut_shard_workspaces",
				side_effect=OSError("synthetic materialization failure"),
			), mock.patch.object(
				gf_maintenance,
				"remove_managed_temporary_tree",
				return_value="synthetic nested cleanup failure",
			):
				reports, executed, issues = (
					gf_maintenance.execute_gut_shard_candidate_reports(
						mock.Mock(workspace_fingerprint="1" * 64),
						self.MANIFEST,
						Path(temporary_directory),
						jobs=2,
						process_authority=_SHARED_PROCESS_AUTHORITY,
						manifest_digest="2" * 64,
						inventory_digest="3" * 64,
						import_timeout_seconds=60,
						gut_timeout_seconds=60,
						deadline=time.perf_counter() + 30.0,
						cancellation_event=threading.Event(),
						cleanup_state=cleanup_state,
					)
				)
			self.assertEqual(reports, [])
			self.assertEqual(executed, 0)
			self.assertIn(
				"gut_shard_candidate_batch_failed",
				{issue["kind"] for issue in issues},
			)
			self.assertIn(
				"gut_shard_workspace_cleanup_failed",
				{issue["kind"] for issue in issues},
			)
			self.assertFalse(cleanup_state["permitted"])

	def test_candidate_retains_batch_when_materializer_refuses_replaced_child(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parallel_root = Path(temporary_directory)
			cleanup_state = {"permitted": True}
			cancellation_event = threading.Event()

			def reject_replaced_child(
				_captured: object,
				batch_root: Path,
				_shards: list[dict[str, object]],
				*,
				git_process: gf_process_authority.FrozenGitProcess,
				deadline: float,
			) -> dict[str, Path]:
				self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
				del deadline
				target = batch_root / "s0"
				target.mkdir()
				expected_identity = target.lstat()
				target.rename(batch_root / "original-s0")
				target.mkdir()
				(target / "replacement-marker.txt").write_text(
					"replacement",
					encoding="utf-8",
				)
				gf_maintenance.gf_parallel_validation._remove_owned_tree(  # noqa: SLF001
					target,
					expected_identity=expected_identity,
				)
				raise AssertionError("replaced child cleanup must fail closed")

			with mock.patch.object(
				gf_maintenance,
				"materialize_gut_shard_workspaces",
				side_effect=reject_replaced_child,
			):
				reports, executed, issues = (
					gf_maintenance.execute_gut_shard_candidate_reports(
						mock.Mock(workspace_fingerprint="1" * 64),
						self.MANIFEST,
						parallel_root,
						jobs=2,
						process_authority=_SHARED_PROCESS_AUTHORITY,
						manifest_digest="2" * 64,
						inventory_digest="3" * 64,
						import_timeout_seconds=60,
						gut_timeout_seconds=60,
						deadline=time.perf_counter() + 30.0,
						cancellation_event=cancellation_event,
						cleanup_state=cleanup_state,
					)
				)
			batch_root = parallel_root / "0"
			self.assertEqual(reports, [])
			self.assertEqual(executed, 0)
			self.assertIn(
				"gut_shard_candidate_batch_failed",
				{issue["kind"] for issue in issues},
			)
			self.assertTrue((batch_root / "s0" / "replacement-marker.txt").is_file())
			self.assertTrue((batch_root / "original-s0").is_dir())
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])

	def test_candidate_distinguishes_pre_yield_workspace_acquisition_failure(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parallel_root = Path(temporary_directory)
			foreign_batch = parallel_root / "0"
			foreign_batch.mkdir()
			marker = foreign_batch / "foreign-marker.txt"
			marker.write_text("retain", encoding="utf-8")
			cleanup_state = {"permitted": True}
			cancellation_event = threading.Event()
			reports, executed, issues = gf_maintenance.execute_gut_shard_candidate_reports(
				mock.Mock(workspace_fingerprint="1" * 64),
				self.MANIFEST,
				parallel_root,
				jobs=2,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
				deadline=time.perf_counter() + 30.0,
				cancellation_event=cancellation_event,
				cleanup_state=cleanup_state,
			)
			kinds = {issue["kind"] for issue in issues}
			self.assertEqual(reports, [])
			self.assertEqual(executed, 0)
			self.assertIn("gut_shard_candidate_workspace_acquisition_failed", kinds)
			self.assertNotIn("gut_shard_workspace_cleanup_failed", kinds)
			self.assertTrue(marker.is_file())
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])

	def test_unproven_process_boundary_cancels_and_retains_owned_workspace(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			workspace = root / "workspace"
			workspace.mkdir()
			request = gf_maintenance.make_gut_shard_worker_request(
				{
					"name": "gut-lane-a",
					"role": "lane",
					"scripts": ["res://tests/gf_core/a/test_a.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			)
			report = self._failed_worker_report(request)
			report["process_boundary_quiescent"] = False
			report["workspace_cleanup_permitted"] = False
			report["continuation_safe"] = False
			cancellation_event = threading.Event()
			cleanup_state = {"permitted": True}
			with mock.patch.object(
				gf_maintenance.gf_gut_shard_worker,
				"run_worker",
				return_value=report,
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				side_effect=AssertionError(
					"unproven worker boundary must forbid post-validation reads"
				),
			) as fingerprint:
				reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
					[request],
					{"gut-lane-a": workspace},
					expected_workspace_fingerprint="1" * 64,
					process_authority=_SHARED_PROCESS_AUTHORITY,
					deadline=time.perf_counter() + 10.0,
					cancellation_event=cancellation_event,
					cleanup_state=cleanup_state,
				)
			self.assertEqual(executed, 1)
			self.assertEqual(len(reports), 1)
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])
			fingerprint.assert_not_called()
			self.assertIn(
				"gut_shard_workspace_ownership_unproven",
				{issue["kind"] for issue in issues},
			)

	def test_post_validation_git_boundary_debt_is_not_protocol_rejection(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory) / "workspace"
			workspace.mkdir()
			request = gf_maintenance.make_gut_shard_worker_request(
				{
					"name": "gut-lane-a",
					"role": "lane",
					"scripts": ["res://tests/gf_core/a/test_a.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			)
			report = self._failed_worker_report(request)
			cancellation_event = threading.Event()
			cleanup_state = {"permitted": True}
			with mock.patch.object(
				gf_maintenance.gf_gut_shard_worker,
				"run_worker",
				return_value=report,
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				side_effect=(
					gf_maintenance.gf_maintenance_check_graph.
					WorkspaceFingerprintProcessBoundaryError("synthetic Git boundary debt")
				),
			):
				reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
					[request],
					{"gut-lane-a": workspace},
					expected_workspace_fingerprint="1" * 64,
					process_authority=_SHARED_PROCESS_AUTHORITY,
					deadline=time.perf_counter() + 10.0,
					cancellation_event=cancellation_event,
					cleanup_state=cleanup_state,
				)
			kinds = {issue["kind"] for issue in issues}
			self.assertEqual(executed, 1)
			self.assertEqual(reports, [])
			self.assertIn("gut_shard_workspace_fingerprint_boundary_unproven", kinds)
			self.assertNotIn("gut_shard_worker_report_rejected", kinds)
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])

	def test_worker_cleanup_debt_cancels_and_retains_owned_workspace(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			workspace = root / "workspace"
			workspace.mkdir()
			request = gf_maintenance.make_gut_shard_worker_request(
				{
					"name": "gut-lane-a",
					"role": "lane",
					"scripts": ["res://tests/gf_core/a/test_a.gd"],
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
			)
			report = self._failed_worker_report(
				request,
				kind="worker_private_environment_cleanup_failed",
			)
			report["issues"][0]["phase"] = "cleanup"
			report["worker_cleanup_complete"] = False
			cancellation_event = threading.Event()
			cleanup_state = {"permitted": True}
			with mock.patch.object(
				gf_maintenance.gf_gut_shard_worker,
				"run_worker",
				return_value=report,
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value={"fingerprint": "1" * 64},
			):
				reports, executed, issues = gf_maintenance.execute_gut_shard_worker_wave(
					[request],
					{"gut-lane-a": workspace},
					expected_workspace_fingerprint="1" * 64,
					process_authority=_SHARED_PROCESS_AUTHORITY,
					deadline=time.perf_counter() + 10.0,
					cancellation_event=cancellation_event,
					cleanup_state=cleanup_state,
				)
			self.assertEqual(executed, 1)
			self.assertEqual(len(reports), 1)
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])
			self.assertIn(
				"gut_shard_worker_cleanup_debt",
				{issue["kind"] for issue in issues},
			)

	def test_managed_owned_directory_retains_when_cleanup_is_not_proven(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			owned = Path(temporary_directory) / "owned"
			errors: list[str] = []
			with gf_maintenance.managed_owned_directory(
				owned,
				cleanup_errors=errors,
				cleanup_permitted=lambda: False,
			):
				(owned / "evidence.txt").write_text("retain", encoding="utf-8")
			self.assertTrue((owned / "evidence.txt").is_file())
			self.assertTrue(any("Retained managed directory" in error for error in errors))

	def test_managed_owned_directory_marks_only_real_cleanup_failures(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			cleanup_state = {"permitted": True}
			cleanup_failed = mock.Mock(
				side_effect=lambda: cleanup_state.__setitem__("permitted", False)
			)
			errors: list[str] = []
			success = root / "success"
			with gf_maintenance.managed_owned_directory(
				success,
				cleanup_errors=errors,
				cleanup_permitted=lambda: cleanup_state["permitted"],
				cleanup_failed=cleanup_failed,
			):
				(success / "fixture.txt").write_text("fixture", encoding="utf-8")
			self.assertFalse(success.exists())
			self.assertEqual(errors, [])
			self.assertTrue(cleanup_state["permitted"])
			cleanup_failed.assert_not_called()

			failure = root / "failure"
			with mock.patch.object(
				gf_maintenance,
				"remove_managed_temporary_tree",
				return_value="synthetic cleanup failure",
			):
				with gf_maintenance.managed_owned_directory(
					failure,
					cleanup_errors=errors,
					cleanup_permitted=lambda: cleanup_state["permitted"],
					cleanup_failed=cleanup_failed,
				):
					(failure / "fixture.txt").write_text("fixture", encoding="utf-8")
			self.assertEqual(errors, ["synthetic cleanup failure"])
			self.assertFalse(cleanup_state["permitted"])
			cleanup_failed.assert_called_once_with()

	def test_cleanup_base_exception_revokes_every_wider_owner(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			cleanup_state = {"permitted": True}
			owned = root / "owned"
			with mock.patch.object(
				gf_maintenance,
				"remove_managed_temporary_tree",
				side_effect=KeyboardInterrupt("synthetic cleanup interrupt"),
			), self.assertRaisesRegex(KeyboardInterrupt, "cleanup interrupt"):
				with gf_maintenance.managed_owned_directory(
					owned,
					cleanup_errors=[],
					cleanup_permitted=lambda: cleanup_state["permitted"],
					cleanup_started=lambda: cleanup_state.__setitem__("permitted", False),
					cleanup_succeeded=lambda: cleanup_state.__setitem__("permitted", True),
					cleanup_failed=lambda: cleanup_state.__setitem__("permitted", False),
				):
					(owned / "evidence.txt").write_text("retain", encoding="utf-8")
			self.assertFalse(cleanup_state["permitted"])
			self.assertTrue((owned / "evidence.txt").is_file())

			batch_state = {"permitted": True}
			cancellation_event = threading.Event()
			batch = root / "batch"
			with mock.patch.object(
				gf_maintenance,
				"remove_owned_gut_shard_workspace_batch",
				side_effect=SystemExit("synthetic batch cleanup interrupt"),
			), self.assertRaisesRegex(SystemExit, "batch cleanup interrupt"):
				with gf_maintenance.managed_gut_shard_workspace_batch(
					batch,
					cleanup_errors=[],
					workspace_ownership={},
					cancellation_event=cancellation_event,
					cleanup_state=batch_state,
				):
					pass
			self.assertFalse(batch_state["permitted"])
			self.assertTrue(cancellation_event.is_set())
			self.assertTrue(batch.is_dir())

	def test_exact_workspace_batch_cleanup_preflights_every_child(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			batch = Path(temporary_directory) / "batch"
			batch.mkdir()
			first = batch / "s0"
			second = batch / "s1"
			first.mkdir()
			second.mkdir()
			(first / "first.txt").write_text("first", encoding="utf-8")
			(second / "second.txt").write_text("second", encoding="utf-8")
			batch_identity = batch.lstat()
			ownership = {
				first: gf_maintenance.gf_parallel_validation._owned_directory_identity(  # noqa: SLF001
					first.lstat()
				),
				second: gf_maintenance.gf_parallel_validation._owned_directory_identity(  # noqa: SLF001
					second.lstat()
				),
			}
			second.rename(batch / "original-s1")
			second.mkdir()
			(second / "replacement.txt").write_text("replacement", encoding="utf-8")
			error = gf_maintenance.remove_owned_gut_shard_workspace_batch(
				batch,
				batch_identity,
				ownership,
			)
			self.assertIn("membership differs", error)
			self.assertTrue((first / "first.txt").is_file())
			self.assertTrue((second / "replacement.txt").is_file())
			self.assertTrue((batch / "original-s1" / "second.txt").is_file())

	def test_exact_workspace_batch_cleanup_rejects_unowned_entry_and_deletes_normal_batch(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			batch = Path(temporary_directory) / "batch"
			batch.mkdir()
			workspace = batch / "s0"
			workspace.mkdir()
			(workspace / "source.txt").write_text("source", encoding="utf-8")
			ownership = {
				workspace: gf_maintenance.gf_parallel_validation._owned_directory_identity(  # noqa: SLF001
					workspace.lstat()
				),
			}
			unexpected = batch / ".gf-gut-leftover"
			unexpected.mkdir()
			error = gf_maintenance.remove_owned_gut_shard_workspace_batch(
				batch,
				batch.lstat(),
				ownership,
			)
			self.assertIn("membership differs", error)
			self.assertTrue((workspace / "source.txt").is_file())
			self.assertTrue(unexpected.is_dir())
			unexpected.rmdir()
			self.assertEqual(
				gf_maintenance.remove_owned_gut_shard_workspace_batch(
					batch,
					batch.lstat(),
					ownership,
				),
				"",
			)
			self.assertFalse(batch.exists())

	def test_timeout_above_worker_ceiling_fails_before_capture_or_probe(self) -> None:
		with mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"capture_workspace",
		) as capture, mock.patch.object(
			gf_maintenance,
			"run_parallel_godot_isolation_probe",
		) as isolation_probe:
			with self.assertRaisesRegex(ValueError, "phase timeout ceiling"):
				gf_maintenance.gut_shard_run(
					timeout_seconds=(
						gf_maintenance.gf_gut_shard_worker.MAX_PHASE_TIMEOUT_SECONDS + 1
					),
				)
		capture.assert_not_called()
		isolation_probe.assert_not_called()

	def test_control_uses_direct_worker_without_parallel_shard_supervisor(self) -> None:
		temporary_owner = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_owner.cleanup)
		parallel_root = Path(temporary_owner.name)
		captured = mock.Mock(workspace_fingerprint="1" * 64)

		def materialize(
			_captured: object,
			destination: Path,
			*,
			git_process: gf_process_authority.FrozenGitProcess,
			deadline: float,
			verify_source: bool,
			identity_callback: object,
		) -> Path:
			self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
			del deadline
			self.assertFalse(verify_source)
			destination.mkdir()
			identity_callback(
				gf_maintenance.gf_parallel_validation._owned_directory_identity(  # noqa: SLF001
					destination.lstat()
				)
			)
			return destination

		def run_worker(
			request: dict[str, object],
			*,
			cancellation_event: threading.Event,
			process_authority: gf_process_authority.FrozenProcessAuthority,
			expected_workspace_identity: tuple[int, int, int] | None = None,
		) -> dict[str, object]:
			self.assertIs(process_authority, _SHARED_PROCESS_AUTHORITY)
			self.assertFalse(cancellation_event.is_set())
			self.assertIsNotNone(expected_workspace_identity)
			self.assertEqual(request["mode"], gf_maintenance.gf_gut_shard_worker.CONTROL_MODE)
			return self._successful_worker_report(request, self._junit(request["scripts"]))

		with mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"materialize_workspace",
			side_effect=materialize,
		), mock.patch.object(
			gf_maintenance.gf_gut_shard_worker,
			"run_worker",
			side_effect=run_worker,
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value={"fingerprint": "1" * 64},
		), mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"assert_source_matches_snapshot",
		), mock.patch.object(
			gf_maintenance.gf_parallel_validation,
			"run_parallel_shards",
			side_effect=AssertionError("nested worker supervisor forbidden"),
		) as nested_runner:
			report, executed, issues = gf_maintenance.execute_gut_shard_control_report(
				captured,
				parallel_root,
				inventory=self.INVENTORY,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
				deadline=time.perf_counter() + 300.0,
				cancellation_event=threading.Event(),
			)
		self.assertEqual(issues, [])
		self.assertEqual(executed, 1)
		self.assertIsNotNone(report)
		self.assertEqual(report["request"]["mode"], gf_maintenance.gf_gut_shard_worker.CONTROL_MODE)
		nested_runner.assert_not_called()

	def test_control_retains_root_when_materializer_refuses_replaced_child(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parallel_root = Path(temporary_directory)
			cleanup_state = {"permitted": True}
			cancellation_event = threading.Event()

			def reject_replaced_child(
				_captured: object,
				target: Path,
				*,
				git_process: gf_process_authority.FrozenGitProcess,
				deadline: float,
				verify_source: bool,
				identity_callback: object,
			) -> Path:
				self.assertIs(git_process, _SHARED_PROCESS_AUTHORITY.git)
				del deadline, identity_callback
				self.assertFalse(verify_source)
				target.mkdir()
				expected_identity = target.lstat()
				target.rename(target.parent / "original-s0")
				target.mkdir()
				(target / "replacement-marker.txt").write_text(
					"replacement",
					encoding="utf-8",
				)
				gf_maintenance.gf_parallel_validation._remove_owned_tree(  # noqa: SLF001
					target,
					expected_identity=expected_identity,
				)
				raise AssertionError("replaced child cleanup must fail closed")

			with mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"materialize_workspace",
				side_effect=reject_replaced_child,
			):
				control, executed, issues = (
					gf_maintenance.execute_gut_shard_control_report(
						mock.Mock(workspace_fingerprint="1" * 64),
						parallel_root,
						inventory=self.INVENTORY,
						process_authority=_SHARED_PROCESS_AUTHORITY,
						manifest_digest="2" * 64,
						inventory_digest="3" * 64,
						import_timeout_seconds=60,
						gut_timeout_seconds=60,
						deadline=time.perf_counter() + 30.0,
						cancellation_event=cancellation_event,
						cleanup_state=cleanup_state,
					)
				)
			control_root = parallel_root / "c"
			self.assertIsNone(control)
			self.assertEqual(executed, 0)
			self.assertIn(
				"gut_shard_control_report_rejected",
				{issue["kind"] for issue in issues},
			)
			self.assertIn(
				"gut_shard_control_cleanup_failed",
				{issue["kind"] for issue in issues},
			)
			self.assertTrue(
				(control_root / "s0" / "replacement-marker.txt").is_file()
			)
			self.assertTrue((control_root / "original-s0").is_dir())
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])

	def test_control_distinguishes_pre_yield_workspace_acquisition_failure(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parallel_root = Path(temporary_directory)
			foreign_control = parallel_root / "c"
			foreign_control.mkdir()
			marker = foreign_control / "foreign-marker.txt"
			marker.write_text("retain", encoding="utf-8")
			cleanup_state = {"permitted": True}
			cancellation_event = threading.Event()
			control, executed, issues = gf_maintenance.execute_gut_shard_control_report(
				mock.Mock(workspace_fingerprint="1" * 64),
				parallel_root,
				inventory=self.INVENTORY,
				process_authority=_SHARED_PROCESS_AUTHORITY,
				manifest_digest="2" * 64,
				inventory_digest="3" * 64,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
				deadline=time.perf_counter() + 30.0,
				cancellation_event=cancellation_event,
				cleanup_state=cleanup_state,
			)
			kinds = {issue["kind"] for issue in issues}
			self.assertIsNone(control)
			self.assertEqual(executed, 0)
			self.assertIn("gut_shard_control_workspace_acquisition_failed", kinds)
			self.assertNotIn("gut_shard_control_cleanup_failed", kinds)
			self.assertTrue(marker.is_file())
			self.assertTrue(cancellation_event.is_set())
			self.assertFalse(cleanup_state["permitted"])

	def test_candidate_aggregate_requires_all_exact_shards_and_combines_junit(self) -> None:
		inventory = tuple(
			f"res://tests/gf_core/synthetic/test_{index}.gd"
			for index in range(9)
		)
		manifest = {
			"inventory_digest": gf_maintenance.gf_gut_sharding.canonical_digest(list(inventory)),
			"shards": [
				{
					"name": name,
					"role": "contracts" if index == 0 else "lane",
					"scripts": [inventory[index]],
				}
				for index, name in enumerate(gf_maintenance.gf_gut_sharding.SHARD_NAMES)
			],
		}
		manifest_digest = gf_maintenance.gf_gut_sharding.canonical_digest(manifest)
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			reports = []
			for shard in manifest["shards"]:
				request = gf_maintenance.make_gut_shard_worker_request(
					shard,
					workspace,
					workspace_fingerprint_value="1" * 64,
					manifest_digest=manifest_digest,
					inventory_digest=manifest["inventory_digest"],
					remaining_seconds=120.0,
					import_timeout_seconds=60,
					gut_timeout_seconds=60,
				)
				reports.append(self._successful_worker_report(
					request,
					self._junit(shard["scripts"]),
				))
			with mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"validate_manifest",
				return_value=manifest,
			), mock.patch.object(
				gf_maintenance.gf_gut_sharding,
				"build_observation_report_from_script_records",
				return_value={"observation_only": True},
			):
				aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
					manifest,
					inventory,
					reports,
				)
			workspace_marker = str(workspace)
		with mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"validate_manifest",
			return_value=manifest,
		), mock.patch.object(
			gf_maintenance.gf_gut_sharding,
			"build_observation_report_from_script_records",
			return_value={"observation_only": True},
		):
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				manifest,
				inventory,
				reports,
			)
			missing = gf_maintenance.aggregate_gut_shard_candidate_reports(
				manifest,
				inventory,
				reports[:-1],
			)
		self.assertFalse(Path(workspace_marker).exists())
		self.assertTrue(aggregate["eligible"], aggregate["issues"])
		self.assertEqual(aggregate["shard_count"], 9)
		self.assertEqual(aggregate["script_count"], 9)
		self.assertEqual(aggregate["test_count"], 9)
		self.assertEqual(aggregate["assertion_count"], 9)
		self.assertFalse(missing["eligible"])

	def test_failed_worker_diagnostic_junit_never_becomes_candidate_evidence(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			reports = self._candidate_worker_reports(Path(temporary_directory))
			failed = reports[0]
			failed["ok"] = False
			failed["gut_result"] = {
				"ok": False,
				"exit_code": 1,
				"timed_out": False,
				"cancelled": False,
				"duration_seconds": 0.0,
			}
			failed["issues"] = [{
				"kind": "worker_gut_failed",
				"message": "fixture test failure",
				"phase": "gut",
			}]
			failed["continuation_safe"] = True
			validated = gf_maintenance.gf_gut_shard_worker.validate_report(failed)
			self.assertIsNotNone(validated["junit"])
			self.assertFalse(
				gf_maintenance.gut_shard_worker_report_eligible(validated)
			)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				reports,
			)
		self.assertFalse(aggregate["eligible"])
		self.assertEqual(aggregate["members"], [])
		self.assertIsNone(aggregate["semantic_result"])

	def test_qualification_ignores_duration_but_rejects_test_semantic_drift(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			candidate_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				candidate_reports,
			)
			request = gf_maintenance.make_gut_shard_worker_request(
				{
					"name": gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME,
					"role": gf_maintenance.gf_gut_shard_worker.CONTROL_ROLE,
					"scripts": list(self.INVENTORY),
				},
				workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest=aggregate["manifest_digest"],
				inventory_digest=aggregate["inventory_digest"],
				remaining_seconds=120.0,
				import_timeout_seconds=60,
				gut_timeout_seconds=60,
				mode=gf_maintenance.gf_gut_shard_worker.CONTROL_MODE,
			)
			control = self._successful_worker_report(
				request,
				self._junit(list(self.INVENTORY), duration=0.9),
			)
			equivalent = gf_maintenance.compare_gut_shard_qualification(
				aggregate,
				control,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				candidate_reports=candidate_reports,
			)
			forged = copy.deepcopy(control)
			forged["junit"]["scripts"][0]["tests"][0]["status"] = "failed"
			forged["junit"]["scripts"][0]["status_counts"] = {
				"passed": 0,
				"failed": 1,
				"pending": 0,
				"no_asserts": 0,
				"skipped": 0,
			}
			forged["junit"]["status_counts"] = {
				"passed": len(self.INVENTORY) - 1,
				"failed": 1,
				"pending": 0,
				"no_asserts": 0,
				"skipped": 0,
			}
			forged["junit"]["failure_test_count"] = 1
			forged["junit"]["failure_assertion_count"] = 1
			forged["junit"]["scripts"][0]["failure_test_count_lower_bound"] = 1
			forged["junit"]["scripts"][0]["failure_test_count_upper_bound"] = 1
			forged["junit"]["scripts"][0]["failure_assertion_count"] = 1
			forged["junit_digest"] = gf_maintenance.gf_gut_shard_worker.canonical_digest(
				forged["junit"]
			)
			workspace_marker = str(workspace)
		equivalent = gf_maintenance.compare_gut_shard_qualification(
			aggregate,
			control,
			manifest=self.MANIFEST,
			inventory=self.INVENTORY,
			candidate_reports=candidate_reports,
		)
		different = gf_maintenance.compare_gut_shard_qualification(
			aggregate,
			forged,
			manifest=self.MANIFEST,
			inventory=self.INVENTORY,
			candidate_reports=candidate_reports,
		)
		self.assertFalse(Path(workspace_marker).exists())
		self.assertTrue(equivalent["equivalent"], equivalent["issues"])
		self.assertTrue(equivalent["semantic_match"])
		self.assertFalse(different["equivalent"])
		self.assertFalse(different["semantic_match"])

	def test_qualification_rejects_partial_or_forged_candidate_aggregate(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			candidate_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				candidate_reports,
			)
			control = self._control_worker_report(workspace)

			partial = copy.deepcopy(aggregate)
			partial.pop("members")
			forged_semantic = copy.deepcopy(aggregate)
			forged_semantic["semantic_result"]["assertion_count"] += 1
			forged_count = copy.deepcopy(aggregate)
			forged_count["assertion_count"] += 1
			forged_status = copy.deepcopy(aggregate)
			forged_status["status_counts"] = {
				"passed": len(self.INVENTORY) - 1,
				"failed": 1,
				"pending": 0,
				"no_asserts": 0,
				"skipped": 0,
			}
			forged_member = copy.deepcopy(aggregate)
			forged_member["members"][0]["junit_report_digest"] = "c" * 64
			forged_member["member_evidence_digest"] = (
				gf_maintenance.gf_gut_shard_worker.canonical_digest(
					forged_member["members"]
				)
			)
			for candidate in (
				partial,
				forged_semantic,
				forged_count,
				forged_status,
				forged_member,
			):
				with self.subTest(fields=set(candidate)):
					result = gf_maintenance.compare_gut_shard_qualification(
						candidate,
						control,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						candidate_reports=candidate_reports,
					)
					self.assertFalse(result["equivalent"])
					self.assertFalse(result["candidate_eligible"])

			forged_failure = copy.deepcopy(aggregate)
			forged_script = forged_failure["scripts"][0]
			forged_script["tests"][0]["status"] = "failed"
			forged_script["status_counts"] = {
				"passed": 0,
				"failed": 1,
				"pending": 0,
				"no_asserts": 0,
				"skipped": 0,
			}
			forged_script["failure_test_count_lower_bound"] = 1
			forged_script["failure_test_count_upper_bound"] = 1
			forged_script["failure_assertion_count"] = 1
			forged_failure["status_counts"]["passed"] -= 1
			forged_failure["status_counts"]["failed"] = 1
			forged_failure["failure_test_count"] = 1
			forged_failure["failure_assertion_count"] = 1
			forged_failure["observation"] = (
				gf_maintenance.gf_gut_sharding.build_observation_report_from_script_records(
					self.MANIFEST,
					forged_failure["scripts"],
					failure_test_count=1,
				)
			)
			forged_failure["semantic_result"] = (
				gf_maintenance.gut_shard_semantic_result_from_evidence(
					forged_failure
				)
			)
			with self.assertRaisesRegex(ValueError, "only passing"):
				gf_maintenance.validate_gut_shard_candidate_aggregate(
					forged_failure,
					self.MANIFEST,
					self.INVENTORY,
					worker_reports=candidate_reports,
				)

	def test_equivalence_validator_rejects_forged_decision_booleans(self) -> None:
		valid_failure = {
			"schema_version": 1,
			"equivalent": False,
			"candidate_eligible": True,
			"control_eligible": True,
			"same_workspace": True,
			"same_manifest": True,
			"same_inventory": True,
			"semantic_match": False,
			"issues": [{
				"kind": "gut_shard_qualification_not_equivalent",
				"message": "fixture mismatch",
			}],
		}
		gf_maintenance.validate_gut_shard_equivalence_report(valid_failure)
		for mutation in (
			{**valid_failure, "equivalent": True},
			{**valid_failure, "semantic_match": "true"},
			{**valid_failure, "unexpected": False},
		):
			with self.assertRaises(ValueError):
				gf_maintenance.validate_gut_shard_equivalence_report(mutation)

	def test_top_report_validator_rejects_linked_positive_claim_mutations(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			worker_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				worker_reports,
			)
			report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=False)
			report.update({
				"ok": True,
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					self.MANIFEST
				),
				"inventory_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					list(self.INVENTORY)
				),
				"inventory_count": len(self.INVENTORY),
				"candidate_eligible": True,
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": len(worker_reports),
				"completed_shard_count": len(worker_reports),
				"successful_shard_count": len(worker_reports),
				"duration_seconds": 1.0,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": worker_reports,
				"aggregate": aggregate,
			})
			normalized = gf_maintenance.validate_gut_shard_run_report(
				report,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			self.assertTrue(normalized["ok"])
			other_reports = self._candidate_worker_reports(workspace)
			for worker_report in other_reports:
				worker_report["junit"] = self._junit(
					worker_report["request"]["scripts"],
					duration=0.9,
				)
				worker_report["junit_digest"] = (
					gf_maintenance.gf_gut_shard_worker.canonical_digest(
						worker_report["junit"]
					)
				)
			forged_independent = copy.deepcopy(report)
			forged_independent["shards"] = other_reports
			with self.assertRaisesRegex(ValueError, "not exactly derived"):
				gf_maintenance.validate_gut_shard_run_report(
					forged_independent,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			for mutate in (
				lambda value: value.__setitem__("candidate_eligible", False),
				lambda value: value.__setitem__("successful_shard_count", 8),
				lambda value: value["aggregate"].__setitem__("test_count", 100),
				lambda value: value["shards"].__setitem__(1, value["shards"][0]),
			):
				forged = copy.deepcopy(report)
				mutate(forged)
				with self.assertRaises((
					ValueError,
					gf_maintenance.gf_gut_shard_worker.GutShardWorkerError,
				)):
					gf_maintenance.validate_gut_shard_run_report(
						forged,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

	def test_top_report_validator_binds_private_workspace_and_timeout_policy(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			worker_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				worker_reports,
			)
			report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=False)
			report.update({
				"ok": True,
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					self.MANIFEST
				),
				"inventory_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					list(self.INVENTORY)
				),
				"inventory_count": len(self.INVENTORY),
				"candidate_eligible": True,
				"shard_count": len(worker_reports),
				"executed_shard_count": len(worker_reports),
				"completed_shard_count": len(worker_reports),
				"successful_shard_count": len(worker_reports),
				"duration_seconds": 1.0,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": worker_reports,
				"aggregate": aggregate,
			})
			with self.assertRaisesRegex(ValueError, "bound private context"):
				gf_maintenance.validate_gut_shard_run_report(
					report,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
				)

			duplicate_nonce = copy.deepcopy(report)
			duplicate_nonce["shards"][1]["request"]["nonce"] = (
				duplicate_nonce["shards"][0]["request"]["nonce"]
			)
			duplicate_nonce["shards"][1]["request_digest"] = (
				gf_maintenance.gf_gut_shard_worker.canonical_digest(
					duplicate_nonce["shards"][1]["request"]
				)
			)
			with self.assertRaisesRegex(ValueError, "nonces must be exact and unique"):
				gf_maintenance.validate_gut_shard_run_report(
					duplicate_nonce,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			duplicate_workspace = copy.deepcopy(report)
			duplicate_workspace["shards"][1]["request"]["workspace_path"] = (
				duplicate_workspace["shards"][0]["request"]["workspace_path"]
			)
			duplicate_workspace["shards"][1]["request_digest"] = (
				gf_maintenance.gf_gut_shard_worker.canonical_digest(
					duplicate_workspace["shards"][1]["request"]
				)
			)
			with self.assertRaisesRegex(ValueError, "non-overlapping workspaces"):
				gf_maintenance.validate_gut_shard_run_report(
					duplicate_workspace,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			forged_timeout = copy.deepcopy(report)
			forged_timeout["candidate_gut_timeout_seconds"] += 1
			with self.assertRaisesRegex(ValueError, "timeout policy"):
				gf_maintenance.validate_gut_shard_run_report(
					forged_timeout,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			forged_duration = copy.deepcopy(report)
			forged_duration["shards"][0]["duration_seconds"] = 2.0
			with self.assertRaisesRegex(ValueError, "duration cannot be shorter"):
				gf_maintenance.validate_gut_shard_run_report(
					forged_duration,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			forged_wave_duration = copy.deepcopy(report)
			for shard in forged_wave_duration["shards"]:
				shard["duration_seconds"] = 100.0
			forged_wave_duration["duration_seconds"] = 100.0
			with self.assertRaisesRegex(ValueError, "duration cannot be shorter"):
				gf_maintenance.validate_gut_shard_run_report(
					forged_wave_duration,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			for issue_kind, error_pattern in (
				("totally_fabricated", "unknown producer kind"),
				("gut_shard_run_setup_failed", "cannot follow published candidate aggregate"),
			):
				forged_failure = copy.deepcopy(report)
				forged_failure.update({
					"ok": False,
					"candidate_eligible": False,
					"issues": [{
						"kind": issue_kind,
						"message": "synthetic unrelated failure",
					}],
				})
				with self.subTest(issue_kind=issue_kind), self.assertRaisesRegex(
					ValueError,
					error_pattern,
				):
					gf_maintenance.validate_gut_shard_run_report(
						forged_failure,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			duplicate_deadline = copy.deepcopy(report)
			duplicate_deadline.update({
				"ok": False,
				"candidate_eligible": False,
				"issues": [
					{
						"kind": "gut_shard_candidate_scheduling_deadline_exhausted",
						"message": "synthetic first parent deadline",
					},
					{
						"kind": "gut_shard_candidate_scheduling_deadline_exhausted",
						"message": "synthetic second parent deadline",
					},
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained validation root",
					},
				],
			})
			with self.assertRaisesRegex(ValueError, "duplicates singleton producer"):
				gf_maintenance.validate_gut_shard_run_report(
					duplicate_deadline,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			for control_issues in (
				[
					{
						"kind": "gut_shard_control_report_missing",
						"message": "synthetic unrequested control report",
					},
				],
				[
					{
						"kind": "gut_shard_control_deadline_exhausted",
						"message": "synthetic unrequested control deadline",
					},
					{
						"kind": "gut_shard_control_cleanup_failed",
						"message": "synthetic retained control root",
					},
				],
			):
				unrequested_control = copy.deepcopy(report)
				unrequested_control.update({
					"ok": False,
					"candidate_eligible": False,
					"issues": [
						*control_issues,
						{
							"kind": "gut_shard_validation_cleanup_failed",
							"message": "synthetic retained validation root",
						},
					],
				})
				with self.subTest(control_issues=control_issues), self.assertRaisesRegex(
					ValueError,
					"Unrequested GUT shard observation retained control-stage",
				):
					gf_maintenance.validate_gut_shard_run_report(
						unrequested_control,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			for wave_kind in (
				"gut_shard_worker_wave_deadline_exhausted",
				"gut_shard_worker_wave_failed",
			):
				complete_wave_failure = copy.deepcopy(report)
				complete_wave_failure.update({
					"ok": False,
					"candidate_eligible": False,
					"issues": [
						{
							"kind": wave_kind,
							"message": "synthetic impossible complete wave failure",
						},
						{
							"kind": "gut_shard_workspace_cleanup_failed",
							"message": "synthetic retained candidate batch",
						},
						{
							"kind": "gut_shard_validation_cleanup_failed",
							"message": "synthetic retained validation root",
						},
					],
				})
				with self.subTest(wave_kind=wave_kind), self.assertRaisesRegex(
					ValueError,
					(
						"deadline lacks pending result"
						if wave_kind == "gut_shard_worker_wave_deadline_exhausted"
						else "complete.*result set"
					),
				):
					gf_maintenance.validate_gut_shard_run_report(
						complete_wave_failure,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

	def test_top_report_validator_rejects_qualified_label_without_positive_claim(self) -> None:
		report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=True)
		report.update({
			"qualification_status": "qualified",
			"duration_seconds": 0.1,
		})
		with self.assertRaisesRegex(ValueError, "qualified status"):
			gf_maintenance.validate_gut_shard_run_report(report)

	def test_top_report_validator_binds_probe_and_candidate_stop_to_aggregate_stage(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			manifest_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				self.MANIFEST
			)
			inventory_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				list(self.INVENTORY)
			)
			base = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=True)
			base.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"shard_count": len(self.MANIFEST["shards"]),
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]),
				"qualification_status": "infrastructure_failed",
				"duration_seconds": 0.1,
				"issues": [{
					"kind": "gut_shard_run_setup_failed",
					"message": "synthetic setup failure after probe publication",
				}],
			})
			probe_without_aggregate = copy.deepcopy(base)
			probe_without_aggregate["isolation_probe"] = {
				"ok": True,
				"probe_count": 2,
				"fields": [
					"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
				],
			}
			with self.assertRaisesRegex(ValueError, "isolation must publish"):
				gf_maintenance.validate_gut_shard_run_report(
					probe_without_aggregate,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			stop_before_probe = copy.deepcopy(base)
			stop_before_probe["qualification_status"] = "cleanup_failed"
			stop_before_probe["issues"] = [
				{
					"kind": "gut_shard_candidate_scheduling_deadline_exhausted",
					"message": "synthetic candidate-phase deadline before isolation",
				},
				{
					"kind": "gut_shard_validation_cleanup_failed",
					"message": "synthetic retained validation root",
				},
			]
			with self.assertRaisesRegex(ValueError, "candidate-phase stop lacks"):
				gf_maintenance.validate_gut_shard_run_report(
					stop_before_probe,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			cleanup_without_setup = copy.deepcopy(base)
			cleanup_without_setup["qualification_status"] = "cleanup_failed"
			cleanup_without_setup["issues"] = [{
				"kind": "gut_shard_validation_cleanup_failed",
				"message": "synthetic retained root without setup cause",
			}]
			with self.assertRaisesRegex(ValueError, "exact setup-stage cause"):
				gf_maintenance.validate_gut_shard_run_report(
					cleanup_without_setup,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			bound_early_runtime_mismatch = copy.deepcopy(base)
			bound_early_runtime_mismatch["issues"] = [{
				"kind": "gut_shard_runtime_source_mismatch",
				"message": "synthetic early loaded-source mismatch with bound context",
			}]
			with self.assertRaisesRegex(ValueError, "retained bound execution context"):
				gf_maintenance.validate_gut_shard_run_report(
					bound_early_runtime_mismatch,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

	def test_top_report_validator_revokes_unrequested_candidate_when_issues_exist(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			worker_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				worker_reports,
			)
			report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=False)
			report.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					self.MANIFEST
				),
				"inventory_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					list(self.INVENTORY)
				),
				"inventory_count": len(self.INVENTORY),
				"candidate_eligible": True,
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": len(worker_reports),
				"completed_shard_count": len(worker_reports),
				"successful_shard_count": len(worker_reports),
				"duration_seconds": 0.1,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": worker_reports,
				"aggregate": aggregate,
				"issues": [{
					"kind": "gut_shard_final_source_drift",
					"message": "fixture final drift",
				}],
			})
			with self.assertRaisesRegex(ValueError, "candidate eligibility is not derived"):
				gf_maintenance.validate_gut_shard_run_report(
					report,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

	def test_top_report_validator_binds_workspace_acquisition_to_exact_phase(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			manifest_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				self.MANIFEST
			)
			inventory_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				list(self.INVENTORY)
			)
			empty_aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				[],
			)
			candidate_acquisition = gf_maintenance.make_gut_shard_run_report(
				jobs=2,
				qualify=False,
			)
			candidate_acquisition.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"shard_count": len(self.MANIFEST["shards"]),
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]),
				"duration_seconds": 0.1,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"aggregate": empty_aggregate,
				"issues": [
					{
						"kind": "gut_shard_candidate_workspace_acquisition_failed",
						"message": "synthetic foreign candidate batch",
					},
					*copy.deepcopy(empty_aggregate["issues"]),
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained validation root",
					},
				],
			})
			gf_maintenance.validate_gut_shard_run_report(
				candidate_acquisition,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			for case, mutate in (
				(
					"missing_outer_cleanup",
					lambda value: value["issues"].pop(),
				),
				(
					"forged_inner_cleanup",
					lambda value: value["issues"].insert(1, {
						"kind": "gut_shard_workspace_cleanup_failed",
						"message": "synthetic impossible inner cleanup",
					}),
				),
				(
					"redundant_stop",
					lambda value: value["issues"].insert(1, {
						"kind": "gut_shard_candidate_scheduling_deadline_exhausted",
						"message": "synthetic redundant deadline",
					}),
				),
				(
					"impossible_final_source_phase",
					lambda value: value["issues"].insert(1, {
						"kind": "gut_shard_final_source_drift",
						"message": "synthetic unreachable final source drift",
					}),
				),
				(
					"unreported_worker",
					lambda value: value.update({
						"executed_shard_count": 1,
						"unreported_shard_count": 1,
						"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - 1,
					}),
				),
			):
				forged = copy.deepcopy(candidate_acquisition)
				mutate(forged)
				with self.subTest(case=case), self.assertRaises(ValueError):
					gf_maintenance.validate_gut_shard_run_report(
						forged,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			candidate_reports = self._candidate_worker_reports(workspace)
			eligible_aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				candidate_reports,
			)
			control_acquisition = gf_maintenance.make_gut_shard_run_report(
				jobs=2,
				qualify=True,
			)
			control_acquisition.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"shard_count": len(candidate_reports),
				"executed_shard_count": len(candidate_reports),
				"completed_shard_count": len(candidate_reports),
				"successful_shard_count": len(candidate_reports),
				"duration_seconds": 1.0,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": candidate_reports,
				"aggregate": eligible_aggregate,
				"qualification_status": "cleanup_failed",
				"issues": [
					{
						"kind": "gut_shard_control_workspace_acquisition_failed",
						"message": "synthetic foreign control root",
					},
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained validation root",
					},
				],
			})
			gf_maintenance.validate_gut_shard_run_report(
				control_acquisition,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			for case, extra_issue in (
				(
					"forged_inner_cleanup",
					{
						"kind": "gut_shard_control_cleanup_failed",
						"message": "synthetic impossible control cleanup",
					},
				),
				(
					"redundant_control_stop",
					{
						"kind": "gut_shard_control_report_missing",
						"message": "synthetic redundant missing report",
					},
				),
				(
					"impossible_final_source_phase",
					{
						"kind": "gut_shard_final_source_drift",
						"message": "synthetic unreachable final source drift",
					},
				),
			):
				forged = copy.deepcopy(control_acquisition)
				forged["issues"].insert(1, extra_issue)
				with self.subTest(case=case), self.assertRaises(ValueError):
					gf_maintenance.validate_gut_shard_run_report(
						forged,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

	def test_top_report_validator_enforces_terminal_status_evidence(self) -> None:
		for status, error_pattern in (
			("candidate_ineligible", "failed aggregate evidence"),
			("control_ineligible", "failed control evidence"),
			("not_equivalent", "complete mismatch evidence"),
			("cleanup_failed", "terminal priority"),
		):
			with self.subTest(status=status):
				report = gf_maintenance.make_gut_shard_run_report(
					jobs=2,
					qualify=True,
				)
				report.update({
					"qualification_status": status,
					"duration_seconds": 0.1,
				})
				with self.assertRaisesRegex(ValueError, error_pattern):
					gf_maintenance.validate_gut_shard_run_report(report)

		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			worker_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				worker_reports,
			)
			control_ineligible = gf_maintenance.make_gut_shard_run_report(
				jobs=2,
				qualify=True,
			)
			control_ineligible.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					self.MANIFEST
				),
				"inventory_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					list(self.INVENTORY)
				),
				"inventory_count": len(self.INVENTORY),
				"candidate_eligible": True,
				"qualification_status": "control_ineligible",
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": len(worker_reports),
				"completed_shard_count": len(worker_reports),
				"successful_shard_count": len(worker_reports),
				"duration_seconds": 0.1,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": worker_reports,
				"aggregate": aggregate,
				"issues": [{
					"kind": "gut_shard_control_report_missing",
					"message": "control failed before publishing a report",
				}],
			})
			normalized = gf_maintenance.validate_gut_shard_run_report(
				control_ineligible,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
		self.assertEqual(normalized["qualification_status"], "control_ineligible")
		self.assertIsNone(normalized["control"])

	def test_terminal_candidate_state_requires_every_manifest_shard_report(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			worker_reports = self._candidate_worker_reports(workspace)[:-1]
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				worker_reports,
			)
			control = self._control_worker_report(workspace)
			report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=True)
			report.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					self.MANIFEST
				),
				"inventory_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					list(self.INVENTORY)
				),
				"inventory_count": len(self.INVENTORY),
				"qualification_status": "candidate_ineligible",
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": len(worker_reports),
				"completed_shard_count": len(worker_reports),
				"successful_shard_count": len(worker_reports),
				"not_scheduled_shard_count": 1,
				"duration_seconds": 0.1,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": worker_reports,
				"aggregate": aggregate,
				"control": control,
				"issues": copy.deepcopy(aggregate["issues"]),
			})
			with self.assertRaisesRegex(ValueError, "incomplete candidate partition"):
				gf_maintenance.validate_gut_shard_run_report(
					report,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

	def test_terminal_candidate_state_rejects_infrastructure_worker_failure(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			worker_reports = self._candidate_worker_reports(workspace)
			failed_worker = self._failed_worker_report(
				worker_reports[0]["request"],
				kind="worker_deadline_exhausted",
			)
			worker_reports[0] = failed_worker
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				worker_reports,
			)
			worker_issue = failed_worker["issues"][0]
			report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=True)
			report.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					self.MANIFEST
				),
				"inventory_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
					list(self.INVENTORY)
				),
				"inventory_count": len(self.INVENTORY),
				"qualification_status": "candidate_ineligible",
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": len(worker_reports),
				"completed_shard_count": len(worker_reports),
				"successful_shard_count": len(worker_reports) - 1,
				"failed_shard_count": 1,
				"duration_seconds": 0.1,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": worker_reports,
				"aggregate": aggregate,
				"control": self._control_worker_report(workspace),
				"issues": [
					{
						"kind": worker_issue["kind"],
						"message": (
							f"{failed_worker['request']['shard_name']}: "
							f"{worker_issue['message']}"
						),
					},
					*copy.deepcopy(aggregate["issues"]),
				],
			})
			with self.assertRaisesRegex(ValueError, "derived worker orchestration debt"):
				gf_maintenance.validate_gut_shard_run_report(
					report,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

	def test_top_report_validator_binds_reports_to_scheduled_wave_prefix(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			all_reports = self._candidate_worker_reports(workspace)
			manifest_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				self.MANIFEST
			)
			inventory_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				list(self.INVENTORY)
			)

			for case, reports, executed, extra_issue in (
				(
					"all_unreported",
					[],
					len(self.MANIFEST["shards"]),
					{
						"kind": "gut_shard_worker_exception",
						"message": "synthetic fault wave",
					},
				),
				(
					"last_shard_first",
					[all_reports[-1]],
					1,
					None,
				),
				(
					"partial_second_wave_without_schedule_failure",
					all_reports[:2],
					3,
					{
						"kind": "gut_shard_worker_exception",
						"message": "synthetic result fault",
					},
				),
				(
					"final_drift_cannot_explain_an_incomplete_candidate_schedule",
					all_reports[:2],
					2,
					{
						"kind": "gut_shard_final_source_drift",
						"message": "synthetic post-candidate source drift",
					},
				),
			):
				with self.subTest(case=case):
					aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
						self.MANIFEST,
						self.INVENTORY,
						reports,
					)
					top_issues = (
						[extra_issue] if extra_issue is not None else []
					) + copy.deepcopy(aggregate["issues"])
					if case == "final_drift_cannot_explain_an_incomplete_candidate_schedule":
						top_issues = [
							*copy.deepcopy(aggregate["issues"]),
							extra_issue,
							{
								"kind": "gut_shard_validation_cleanup_failed",
								"message": "synthetic retained validation root",
							},
						]
					report = gf_maintenance.make_gut_shard_run_report(
						jobs=2,
						qualify=False,
					)
					report.update({
						"workspace_fingerprint": "1" * 64,
						"manifest_digest": manifest_digest,
						"inventory_digest": inventory_digest,
						"inventory_count": len(self.INVENTORY),
						"shard_count": len(self.MANIFEST["shards"]),
						"executed_shard_count": executed,
						"completed_shard_count": len(reports),
						"successful_shard_count": len(reports),
						"unreported_shard_count": executed - len(reports),
						"not_scheduled_shard_count": (
							len(self.MANIFEST["shards"]) - executed
						),
						"duration_seconds": 1.0,
						"isolation_probe": {
							"ok": True,
							"probe_count": 2,
							"fields": [
								"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
							],
						},
						"shards": reports,
						"aggregate": aggregate,
						"issues": top_issues,
					})
				with self.assertRaisesRegex(
					ValueError,
					"planned worker wave|scheduled wave|scheduled prefix|incomplete candidate partition|candidate infrastructure stop",
				):
					gf_maintenance.validate_gut_shard_run_report(
						report,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			empty_aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				[],
			)
			too_many_worker_exceptions = gf_maintenance.make_gut_shard_run_report(
				jobs=2,
				qualify=False,
			)
			too_many_worker_exceptions.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": 2,
				"unreported_shard_count": 2,
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - 2,
				"duration_seconds": 1.0,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"aggregate": empty_aggregate,
				"issues": [
					*[
						{
							"kind": "gut_shard_worker_exception",
							"message": f"synthetic worker exception {index}",
						}
						for index in range(3)
					],
					{
						"kind": "gut_shard_workspace_cleanup_failed",
						"message": "synthetic retained candidate batch",
					},
					*copy.deepcopy(empty_aggregate["issues"]),
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained validation root",
					},
				],
			})
			with self.assertRaisesRegex(
				ValueError,
				"worker-result failure|exceeds unreported execution",
			):
				gf_maintenance.validate_gut_shard_run_report(
					too_many_worker_exceptions,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			reachable_boundary_then_deadline = copy.deepcopy(
				too_many_worker_exceptions
			)
			reachable_boundary_then_deadline["issues"] = [
				{
					"kind": "gut_shard_workspace_fingerprint_boundary_unproven",
					"message": (
						f"{self.MANIFEST['shards'][0]['name']}: "
						"synthetic early boundary failure"
					),
				},
				{
					"kind": "gut_shard_worker_wave_deadline_exhausted",
					"message": "synthetic peer deadline",
				},
				{
					"kind": "gut_shard_workspace_cleanup_failed",
					"message": "synthetic retained candidate batch",
				},
				*copy.deepcopy(empty_aggregate["issues"]),
				{
					"kind": "gut_shard_validation_cleanup_failed",
					"message": "synthetic retained validation root",
				},
			]
			gf_maintenance.validate_gut_shard_run_report(
				reachable_boundary_then_deadline,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

			wave_deadline_with_fingerprint_boundary = copy.deepcopy(
				reachable_boundary_then_deadline
			)
			wave_deadline_with_fingerprint_boundary["issues"][:2] = list(reversed(
				wave_deadline_with_fingerprint_boundary["issues"][:2]
			))
			with self.assertRaisesRegex(
				ValueError,
				"boundary and worker-wave deadline ordering is unreachable",
			):
				gf_maintenance.validate_gut_shard_run_report(
					wave_deadline_with_fingerprint_boundary,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			boundary_deadline_then_wave_failure = copy.deepcopy(
				reachable_boundary_then_deadline
			)
			boundary_deadline_then_wave_failure["issues"].insert(2, {
				"kind": "gut_shard_worker_wave_failed",
				"message": "synthetic failure while the peer remained unresolved",
			})
			gf_maintenance.validate_gut_shard_run_report(
				boundary_deadline_then_wave_failure,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

			for label, executed, cause_issues in (
				(
					"deadline-before-schedule",
					1,
					[
						{
							"kind": "gut_shard_worker_wave_deadline_exhausted",
							"message": "synthetic impossible early deadline",
						},
						{
							"kind": "gut_shard_worker_schedule_failed",
							"message": (
								f"{self.MANIFEST['shards'][1]['name']}: "
								"synthetic late submit failure"
							),
						},
					],
				),
				(
					"wave-failed-before-deadline",
					2,
					[
						{
							"kind": "gut_shard_worker_wave_failed",
							"message": "synthetic impossible early outer failure",
						},
						{
							"kind": "gut_shard_worker_wave_deadline_exhausted",
							"message": "synthetic late deadline",
						},
					],
				),
				(
					"fingerprint-before-schedule",
					1,
					[
						{
							"kind": "gut_shard_workspace_fingerprint_boundary_unproven",
							"message": (
								f"{self.MANIFEST['shards'][0]['name']}: "
								"synthetic impossible pre-schedule result"
							),
						},
						{
							"kind": "gut_shard_worker_schedule_failed",
							"message": (
								f"{self.MANIFEST['shards'][1]['name']}: "
								"synthetic late submit failure"
							),
						},
					],
				),
				(
					"exception-before-schedule",
					1,
					[
						{
							"kind": "gut_shard_worker_exception",
							"message": (
								f"{self.MANIFEST['shards'][0]['name']}: "
								"synthetic impossible pre-schedule result"
							),
						},
						{
							"kind": "gut_shard_worker_schedule_failed",
							"message": (
								f"{self.MANIFEST['shards'][1]['name']}: "
								"synthetic late submit failure"
							),
						},
					],
				),
			):
				unreachable_wave_order = copy.deepcopy(too_many_worker_exceptions)
				unreachable_wave_order.update({
					"executed_shard_count": executed,
					"unreported_shard_count": executed,
					"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - executed,
					"issues": [
						*copy.deepcopy(cause_issues),
						{
							"kind": "gut_shard_workspace_cleanup_failed",
							"message": "synthetic retained candidate batch",
						},
						*copy.deepcopy(empty_aggregate["issues"]),
						{
							"kind": "gut_shard_validation_cleanup_failed",
							"message": "synthetic retained validation root",
						},
					],
				})
				with self.subTest(label=label), self.assertRaisesRegex(
					ValueError,
					"did not precede|did not follow",
				):
					gf_maintenance.validate_gut_shard_run_report(
						unreachable_wave_order,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			candidate_deadline_issue = {
				"kind": "gut_shard_worker_wave_deadline_exhausted",
				"message": "synthetic single-worker parent deadline",
			}
			candidate_exception_issue = {
				"kind": "gut_shard_worker_exception",
				"message": (
					f"{self.MANIFEST['shards'][0]['name']}: "
					"synthetic late worker exception"
				),
			}
			candidate_cleanup_issue = {
				"kind": "gut_shard_workspace_cleanup_failed",
				"message": "synthetic retained candidate batch",
			}
			outer_cleanup_issue = {
				"kind": "gut_shard_validation_cleanup_failed",
				"message": "synthetic retained validation root",
			}
			single_worker_deadline = gf_maintenance.make_gut_shard_run_report(
				jobs=1,
				qualify=False,
			)
			single_worker_deadline.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": 1,
				"unreported_shard_count": 1,
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - 1,
				"duration_seconds": 1.0,
				"isolation_probe": copy.deepcopy(
					too_many_worker_exceptions["isolation_probe"]
				),
				"aggregate": copy.deepcopy(empty_aggregate),
				"issues": [
					candidate_deadline_issue,
					candidate_exception_issue,
					candidate_cleanup_issue,
					*copy.deepcopy(empty_aggregate["issues"]),
					outer_cleanup_issue,
				],
			})
			gf_maintenance.validate_gut_shard_run_report(
				single_worker_deadline,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			single_worker_reverse = copy.deepcopy(single_worker_deadline)
			single_worker_reverse["issues"][:2] = list(reversed(
				single_worker_reverse["issues"][:2]
			))
			with self.assertRaisesRegex(ValueError, "single-worker result failure preceded"):
				gf_maintenance.validate_gut_shard_run_report(
					single_worker_reverse,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			partial_schedule_deadline = copy.deepcopy(too_many_worker_exceptions)
			partial_schedule_deadline.update({
				"executed_shard_count": 1,
				"unreported_shard_count": 1,
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - 1,
				"issues": [
					{
						"kind": "gut_shard_worker_schedule_failed",
						"message": (
							f"{self.MANIFEST['shards'][1]['name']}: "
							"synthetic second submit failure"
						),
					},
					candidate_deadline_issue,
					candidate_exception_issue,
					candidate_cleanup_issue,
					*copy.deepcopy(empty_aggregate["issues"]),
					outer_cleanup_issue,
				],
			})
			gf_maintenance.validate_gut_shard_run_report(
				partial_schedule_deadline,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			partial_schedule_reverse = copy.deepcopy(partial_schedule_deadline)
			partial_schedule_reverse["issues"][1:3] = list(reversed(
				partial_schedule_reverse["issues"][1:3]
			))
			with self.assertRaisesRegex(ValueError, "single-worker result failure preceded"):
				gf_maintenance.validate_gut_shard_run_report(
					partial_schedule_reverse,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			candidate_cleanup_before_causes = copy.deepcopy(partial_schedule_deadline)
			candidate_cleanup_before_causes["issues"] = [
				candidate_cleanup_before_causes["issues"][3],
				*candidate_cleanup_before_causes["issues"][:3],
				*candidate_cleanup_before_causes["issues"][4:],
			]
			with self.assertRaisesRegex(ValueError, "workspace cleanup preceded"):
				gf_maintenance.validate_gut_shard_run_report(
					candidate_cleanup_before_causes,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			aggregate_before_candidate_cleanup = copy.deepcopy(partial_schedule_deadline)
			aggregate_before_candidate_cleanup["issues"] = [
				*aggregate_before_candidate_cleanup["issues"][:3],
				*copy.deepcopy(empty_aggregate["issues"]),
				candidate_cleanup_issue,
				outer_cleanup_issue,
			]
			with self.assertRaisesRegex(ValueError, "followed its derived"):
				gf_maintenance.validate_gut_shard_run_report(
					aggregate_before_candidate_cleanup,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			outer_cleanup_before_candidate = copy.deepcopy(partial_schedule_deadline)
			outer_cleanup_before_candidate["issues"] = [
				outer_cleanup_before_candidate["issues"][-1],
				*outer_cleanup_before_candidate["issues"][:-1],
			]
			with self.assertRaisesRegex(ValueError, "validation cleanup evidence did not follow"):
				gf_maintenance.validate_gut_shard_run_report(
					outer_cleanup_before_candidate,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			outer_cleanup_before_aggregate = copy.deepcopy(partial_schedule_deadline)
			outer_cleanup_before_aggregate["issues"] = [
				*outer_cleanup_before_aggregate["issues"][:4],
				outer_cleanup_issue,
				*copy.deepcopy(empty_aggregate["issues"]),
			]
			with self.assertRaisesRegex(ValueError, "validation cleanup evidence did not follow"):
				gf_maintenance.validate_gut_shard_run_report(
					outer_cleanup_before_aggregate,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			deadline_worker = self._failed_worker_report(
				all_reports[0]["request"],
				kind="worker_deadline_exhausted",
			)
			deadline_aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				[deadline_worker],
			)
			deadline_nested_issue = {
				"kind": deadline_worker["issues"][0]["kind"],
				"message": (
					f"{deadline_worker['request']['shard_name']}: "
					f"{deadline_worker['issues'][0]['message']}"
				),
			}
			derived_deadline_issue = {
				"kind": "gut_shard_worker_deadline_exhausted",
				"message": (
					f"{deadline_worker['request']['shard_name']}: worker-local deadline "
					"or phase timeout stopped the remaining shard schedule."
				),
			}
			wave_failure_issue = {
				"kind": "gut_shard_worker_wave_failed",
				"message": "synthetic failure while draining the worker wave",
			}
			schedule_failure_issue = {
				"kind": "gut_shard_worker_schedule_failed",
				"message": (
					f"{self.MANIFEST['shards'][1]['name']}: "
					"synthetic second submit failure"
				),
			}

			def derived_worker_failure_report(
				*,
				jobs: int,
				executed: int,
				worker: dict[str, object],
				aggregate: dict[str, object],
				causes: list[dict[str, str]],
				nested_issue: dict[str, str],
			) -> dict[str, object]:
				result = gf_maintenance.make_gut_shard_run_report(
					jobs=jobs,
					qualify=False,
				)
				result.update({
					"workspace_fingerprint": "1" * 64,
					"manifest_digest": manifest_digest,
					"inventory_digest": inventory_digest,
					"inventory_count": len(self.INVENTORY),
					"shard_count": len(self.MANIFEST["shards"]),
					"executed_shard_count": executed,
					"completed_shard_count": 1,
					"failed_shard_count": 1,
					"unreported_shard_count": executed - 1,
					"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - executed,
					"duration_seconds": 1.0,
					"isolation_probe": copy.deepcopy(
						too_many_worker_exceptions["isolation_probe"]
					),
					"shards": [worker],
					"aggregate": aggregate,
					"issues": [
						*copy.deepcopy(causes),
						candidate_cleanup_issue,
						copy.deepcopy(nested_issue),
						*copy.deepcopy(aggregate["issues"]),
						outer_cleanup_issue,
					],
				})
				return result

			for label, executed, causes in (
				(
					"schedule-before-derived-result",
					1,
					[schedule_failure_issue, derived_deadline_issue],
				),
				(
					"derived-result-before-wave-failure",
					2,
					[derived_deadline_issue, wave_failure_issue],
				),
			):
				derived_order = derived_worker_failure_report(
					jobs=2,
					executed=executed,
					worker=deadline_worker,
					aggregate=deadline_aggregate,
					causes=causes,
					nested_issue=deadline_nested_issue,
				)
				with self.subTest(label=label):
					gf_maintenance.validate_gut_shard_run_report(
						derived_order,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)
					reversed_derived_order = copy.deepcopy(derived_order)
					reversed_derived_order["issues"][:2] = list(reversed(
						reversed_derived_order["issues"][:2]
					))
					with self.assertRaisesRegex(ValueError, "did not precede|did not follow"):
						gf_maintenance.validate_gut_shard_run_report(
							reversed_derived_order,
							manifest=self.MANIFEST,
							inventory=self.INVENTORY,
							expected_workspace_fingerprint="1" * 64,
							expected_validation_root=workspace,
						)

			unowned_deadline_worker = copy.deepcopy(deadline_worker)
			unowned_deadline_worker.update({
				"process_boundary_quiescent": False,
				"workspace_cleanup_permitted": False,
				"continuation_safe": False,
			})
			unowned_deadline_aggregate = (
				gf_maintenance.aggregate_gut_shard_candidate_reports(
					self.MANIFEST,
					self.INVENTORY,
					[unowned_deadline_worker],
				)
			)
			ownership_issue = {
				"kind": "gut_shard_workspace_ownership_unproven",
				"message": (
					f"{unowned_deadline_worker['request']['shard_name']}: "
					"process-boundary, workspace ownership, or worker-owned cleanup "
					"was not proven; the validation workspace must be retained."
				),
			}
			parent_deadline_issue = {
				"kind": "gut_shard_worker_wave_deadline_exhausted",
				"message": "synthetic parent deadline before retained worker evidence",
			}
			single_worker_owned_debt = derived_worker_failure_report(
				jobs=1,
				executed=1,
				worker=unowned_deadline_worker,
				aggregate=unowned_deadline_aggregate,
				causes=[
					parent_deadline_issue,
					derived_deadline_issue,
					ownership_issue,
				],
				nested_issue=deadline_nested_issue,
			)
			gf_maintenance.validate_gut_shard_run_report(
				single_worker_owned_debt,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			for label, order in (
				("result-before-parent-deadline", [1, 0, 2]),
				("ownership-before-result", [0, 2, 1]),
			):
				forged_order = copy.deepcopy(single_worker_owned_debt)
				forged_order["issues"][:3] = [
					forged_order["issues"][index] for index in order
				]
				with self.subTest(label=label), self.assertRaisesRegex(
					ValueError,
					(
						"single-worker result failure preceded|ownership debt preceded|"
						"are not adjacent"
					),
				):
					gf_maintenance.validate_gut_shard_run_report(
						forged_order,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
							expected_validation_root=workspace,
						)

			fingerprint_issue = {
				"kind": "gut_shard_workspace_fingerprint_boundary_unproven",
				"message": (
					f"{self.MANIFEST['shards'][1]['name']}: "
					"synthetic early fingerprint boundary debt"
				),
			}
			fingerprint_then_retained_peer = derived_worker_failure_report(
				jobs=2,
				executed=2,
				worker=unowned_deadline_worker,
				aggregate=unowned_deadline_aggregate,
				causes=[
					fingerprint_issue,
					parent_deadline_issue,
					derived_deadline_issue,
					ownership_issue,
				],
				nested_issue=deadline_nested_issue,
			)
			gf_maintenance.validate_gut_shard_run_report(
				fingerprint_then_retained_peer,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			surplus_wave_failure = copy.deepcopy(fingerprint_then_retained_peer)
			surplus_wave_failure["issues"].insert(4, wave_failure_issue)
			with self.assertRaisesRegex(ValueError, "does not explain unresolved"):
				gf_maintenance.validate_gut_shard_run_report(
					surplus_wave_failure,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			fingerprint_without_peer_debt = derived_worker_failure_report(
				jobs=2,
				executed=2,
				worker=deadline_worker,
				aggregate=deadline_aggregate,
				causes=[
					fingerprint_issue,
					parent_deadline_issue,
					derived_deadline_issue,
				],
				nested_issue=deadline_nested_issue,
			)
			with self.assertRaisesRegex(ValueError, "lacks retained ownership debt"):
				gf_maintenance.validate_gut_shard_run_report(
					fingerprint_without_peer_debt,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			early_exception_issue = {
				"kind": "gut_shard_worker_exception",
				"message": (
					f"{self.MANIFEST['shards'][1]['name']}: "
					"synthetic early worker exception"
				),
			}
			for label, causes in (
				(
					"owned-result-before-peer-exception",
					[derived_deadline_issue, ownership_issue, early_exception_issue],
				),
				(
					"peer-exception-before-owned-result",
					[early_exception_issue, derived_deadline_issue, ownership_issue],
				),
			):
				adjacent_owned_result = derived_worker_failure_report(
					jobs=2,
					executed=2,
					worker=unowned_deadline_worker,
					aggregate=unowned_deadline_aggregate,
					causes=causes,
					nested_issue=deadline_nested_issue,
				)
				with self.subTest(label=label):
					gf_maintenance.validate_gut_shard_run_report(
						adjacent_owned_result,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)
			interleaved_owned_result = derived_worker_failure_report(
				jobs=2,
				executed=2,
				worker=unowned_deadline_worker,
				aggregate=unowned_deadline_aggregate,
				causes=[
					derived_deadline_issue,
					early_exception_issue,
					ownership_issue,
				],
				nested_issue=deadline_nested_issue,
			)
			with self.assertRaisesRegex(ValueError, "are not adjacent"):
				gf_maintenance.validate_gut_shard_run_report(
					interleaved_owned_result,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			safe_partial_aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				[all_reports[0]],
			)
			early_exception_with_safe_peer = gf_maintenance.make_gut_shard_run_report(
				jobs=2,
				qualify=False,
			)
			early_exception_with_safe_peer.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": 2,
				"completed_shard_count": 1,
				"successful_shard_count": 1,
				"unreported_shard_count": 1,
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - 2,
				"duration_seconds": 1.0,
				"isolation_probe": copy.deepcopy(
					too_many_worker_exceptions["isolation_probe"]
				),
				"shards": [all_reports[0]],
				"aggregate": safe_partial_aggregate,
				"issues": [
					early_exception_issue,
					parent_deadline_issue,
					candidate_cleanup_issue,
					*copy.deepcopy(safe_partial_aggregate["issues"]),
					outer_cleanup_issue,
				],
			})
			with self.assertRaisesRegex(ValueError, "retained an unowned peer report"):
				gf_maintenance.validate_gut_shard_run_report(
					early_exception_with_safe_peer,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			deadline_then_late_exception = copy.deepcopy(early_exception_with_safe_peer)
			deadline_then_late_exception["issues"][:2] = list(reversed(
				deadline_then_late_exception["issues"][:2]
			))
			gf_maintenance.validate_gut_shard_run_report(
				deadline_then_late_exception,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

			early_exception_with_missing_peer = copy.deepcopy(
				reachable_boundary_then_deadline
			)
			early_exception_with_missing_peer["issues"][0] = early_exception_issue
			gf_maintenance.validate_gut_shard_run_report(
				early_exception_with_missing_peer,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

			early_exception_with_owned_peer = derived_worker_failure_report(
				jobs=2,
				executed=2,
				worker=unowned_deadline_worker,
				aggregate=unowned_deadline_aggregate,
				causes=[
					early_exception_issue,
					parent_deadline_issue,
					derived_deadline_issue,
					ownership_issue,
				],
				nested_issue=deadline_nested_issue,
			)
			gf_maintenance.validate_gut_shard_run_report(
				early_exception_with_owned_peer,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

			first_exception_issue = {
				"kind": "gut_shard_worker_exception",
				"message": (
					f"{self.MANIFEST['shards'][0]['name']}: "
					"synthetic first worker exception"
				),
			}
			all_scoped_before_deadline = copy.deepcopy(
				early_exception_with_missing_peer
			)
			all_scoped_before_deadline["issues"] = [
				first_exception_issue,
				early_exception_issue,
				parent_deadline_issue,
				candidate_cleanup_issue,
				*copy.deepcopy(empty_aggregate["issues"]),
				outer_cleanup_issue,
			]
			with self.assertRaisesRegex(ValueError, "deadline lacks pending result"):
				gf_maintenance.validate_gut_shard_run_report(
					all_scoped_before_deadline,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			for label, prefix in (
				(
					"deadline-before-both-scoped-results",
					[parent_deadline_issue, first_exception_issue, early_exception_issue],
				),
				(
					"deadline-between-scoped-results",
					[first_exception_issue, parent_deadline_issue, early_exception_issue],
				),
			):
				reachable_scoped_deadline = copy.deepcopy(
					all_scoped_before_deadline
				)
				reachable_scoped_deadline["issues"][:3] = prefix
				with self.subTest(label=label):
					gf_maintenance.validate_gut_shard_run_report(
						reachable_scoped_deadline,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			post_deadline_result_without_debt = derived_worker_failure_report(
				jobs=2,
				executed=2,
				worker=deadline_worker,
				aggregate=deadline_aggregate,
				causes=[parent_deadline_issue, derived_deadline_issue],
				nested_issue=deadline_nested_issue,
			)
			with self.assertRaisesRegex(ValueError, "result lacks ownership debt"):
				gf_maintenance.validate_gut_shard_run_report(
					post_deadline_result_without_debt,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			pre_deadline_result_without_debt = copy.deepcopy(
				post_deadline_result_without_debt
			)
			pre_deadline_result_without_debt["issues"][:2] = list(reversed(
				pre_deadline_result_without_debt["issues"][:2]
			))
			gf_maintenance.validate_gut_shard_run_report(
				pre_deadline_result_without_debt,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

			straddled_result_ownership = derived_worker_failure_report(
				jobs=2,
				executed=2,
				worker=unowned_deadline_worker,
				aggregate=unowned_deadline_aggregate,
				causes=[
					derived_deadline_issue,
					parent_deadline_issue,
					ownership_issue,
				],
				nested_issue=deadline_nested_issue,
			)
			with self.assertRaisesRegex(
				ValueError,
				"straddle its wave deadline|are not adjacent",
			):
				gf_maintenance.validate_gut_shard_run_report(
					straddled_result_ownership,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			for label, prefix in (
				(
					"result-and-ownership-before-deadline",
					[derived_deadline_issue, ownership_issue, parent_deadline_issue],
				),
				(
					"result-and-ownership-after-deadline",
					[parent_deadline_issue, derived_deadline_issue, ownership_issue],
				),
			):
				reachable_owned_deadline = copy.deepcopy(straddled_result_ownership)
				reachable_owned_deadline["issues"][:3] = prefix
				with self.subTest(label=label):
					gf_maintenance.validate_gut_shard_run_report(
						reachable_owned_deadline,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
							expected_validation_root=workspace,
					)

			two_report_owned_aggregate = (
				gf_maintenance.aggregate_gut_shard_candidate_reports(
					self.MANIFEST,
					self.INVENTORY,
					[unowned_deadline_worker, all_reports[1]],
				)
			)
			completed_owned_wave = gf_maintenance.make_gut_shard_run_report(
				jobs=2,
				qualify=False,
			)
			completed_owned_wave.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": 2,
				"completed_shard_count": 2,
				"successful_shard_count": 1,
				"failed_shard_count": 1,
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - 2,
				"duration_seconds": 1.0,
				"isolation_probe": copy.deepcopy(
					too_many_worker_exceptions["isolation_probe"]
				),
				"shards": [unowned_deadline_worker, all_reports[1]],
				"aggregate": two_report_owned_aggregate,
				"issues": [
					derived_deadline_issue,
					ownership_issue,
					parent_deadline_issue,
					candidate_cleanup_issue,
					deadline_nested_issue,
					*copy.deepcopy(two_report_owned_aggregate["issues"]),
					outer_cleanup_issue,
				],
			})
			with self.assertRaisesRegex(ValueError, "deadline lacks pending result"):
				gf_maintenance.validate_gut_shard_run_report(
					completed_owned_wave,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			deadline_then_completed_owned_wave = copy.deepcopy(completed_owned_wave)
			deadline_then_completed_owned_wave["issues"][:3] = [
				parent_deadline_issue,
				derived_deadline_issue,
				ownership_issue,
			]
			gf_maintenance.validate_gut_shard_run_report(
				deadline_then_completed_owned_wave,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

	def test_top_report_validator_binds_control_and_equivalence_to_completed_candidates(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			all_reports = self._candidate_worker_reports(workspace)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				all_reports,
			)
			control = self._control_worker_report(workspace)
			equivalence = gf_maintenance.compare_gut_shard_qualification(
				aggregate,
				control,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				candidate_reports=all_reports,
			)
			manifest_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				self.MANIFEST
			)
			inventory_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				list(self.INVENTORY)
			)
			qualified = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=True)
			qualified.update({
				"ok": True,
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"candidate_eligible": True,
				"qualified": True,
				"qualification_status": "qualified",
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": len(all_reports),
				"completed_shard_count": len(all_reports),
				"successful_shard_count": len(all_reports),
				"duration_seconds": 1.0,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": all_reports,
				"aggregate": aggregate,
				"control": control,
				"equivalence": equivalence,
			})
			gf_maintenance.validate_gut_shard_run_report(
				qualified,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

			failed_control = self._failed_worker_report(control["request"])
			for primary_kind, cleanup_scope in (
				("gut_shard_control_workspace_acquisition_failed", "outer"),
				("gut_shard_control_deadline_exhausted", "inner"),
				("gut_shard_control_report_rejected", "inner"),
				("gut_shard_control_report_missing", "none"),
			):
				retained_control = copy.deepcopy(qualified)
				cleanup_issues = []
				if cleanup_scope == "inner":
					cleanup_issues.append(
						{
							"kind": "gut_shard_control_cleanup_failed",
							"message": "synthetic retained control root",
						}
					)
				if cleanup_scope != "none":
					cleanup_issues.append(
						{
							"kind": "gut_shard_validation_cleanup_failed",
							"message": "synthetic retained validation root",
						}
					)
				retained_control.update({
					"ok": False,
					"candidate_eligible": cleanup_scope == "none",
					"qualified": False,
					"qualification_status": (
						"cleanup_failed" if cleanup_scope != "none" else "control_ineligible"
					),
					"control": copy.deepcopy(failed_control),
					"equivalence": None,
					"issues": [
						*[
							{
								"kind": issue["kind"],
								"message": issue["message"],
							}
							for issue in failed_control["issues"]
						],
						{
							"kind": primary_kind,
							"message": "synthetic primary control failure",
						},
						*cleanup_issues,
					],
				})
				with self.subTest(primary_kind=primary_kind), self.assertRaisesRegex(
					ValueError,
					"control primary failure retained a control report",
				):
					gf_maintenance.validate_gut_shard_run_report(
						retained_control,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			deadline_control = self._failed_worker_report(
				control["request"],
				kind="worker_deadline_exhausted",
			)
			derived_control_deadline_issue = {
				"kind": "gut_shard_control_worker_failed",
				"message": (
					"gut_shard_worker_deadline_exhausted: "
					f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
					"worker-local deadline or phase timeout stopped the remaining "
					"shard schedule."
				),
			}
			nested_control_deadline_issue = {
				"kind": deadline_control["issues"][0]["kind"],
				"message": deadline_control["issues"][0]["message"],
			}
			retained_deadline_control = copy.deepcopy(qualified)
			retained_deadline_control.update({
				"ok": False,
				"candidate_eligible": True,
				"qualified": False,
				"qualification_status": "control_ineligible",
				"control": deadline_control,
				"equivalence": None,
				"issues": [
					derived_control_deadline_issue,
					nested_control_deadline_issue,
				],
			})
			gf_maintenance.validate_gut_shard_run_report(
				retained_deadline_control,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			reversed_deadline_control = copy.deepcopy(retained_deadline_control)
			reversed_deadline_control["issues"].reverse()
			with self.assertRaisesRegex(ValueError, "followed its nested control evidence"):
				gf_maintenance.validate_gut_shard_run_report(
					reversed_deadline_control,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			ineligible_candidate_reports = copy.deepcopy(all_reports)
			ineligible_candidate_reports[0] = self._failed_worker_report(
				all_reports[0]["request"]
			)
			ineligible_aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				ineligible_candidate_reports,
			)
			candidate_worker_issue = ineligible_candidate_reports[0]["issues"][0]
			candidate_nested_issue = {
				"kind": candidate_worker_issue["kind"],
				"message": (
					f"{self.MANIFEST['shards'][0]['name']}: "
					f"{candidate_worker_issue['message']}"
				),
			}
			control_missing_issue = {
				"kind": "gut_shard_control_report_missing",
				"message": "synthetic missing control report",
			}
			candidate_ineligible_control_missing = copy.deepcopy(qualified)
			candidate_ineligible_control_missing.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "control_ineligible",
				"successful_shard_count": len(all_reports) - 1,
				"failed_shard_count": 1,
				"shards": ineligible_candidate_reports,
				"aggregate": ineligible_aggregate,
				"control": None,
				"equivalence": None,
				"issues": [
					candidate_nested_issue,
					*copy.deepcopy(ineligible_aggregate["issues"]),
					control_missing_issue,
				],
			})
			gf_maintenance.validate_gut_shard_run_report(
				candidate_ineligible_control_missing,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			control_before_candidate_nested = copy.deepcopy(
				candidate_ineligible_control_missing
			)
			control_before_candidate_nested["issues"] = [
				control_missing_issue,
				candidate_nested_issue,
				*copy.deepcopy(ineligible_aggregate["issues"]),
			]
			with self.assertRaisesRegex(ValueError, "preceded candidate nested evidence"):
				gf_maintenance.validate_gut_shard_run_report(
					control_before_candidate_nested,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			failed_control_nested_issue = {
				"kind": failed_control["issues"][0]["kind"],
				"message": failed_control["issues"][0]["message"],
			}
			final_drift_issue = {
				"kind": "gut_shard_final_source_drift",
				"message": "synthetic final source drift",
			}
			final_cleanup_issue = {
				"kind": "gut_shard_validation_cleanup_failed",
				"message": "synthetic retained validation root",
			}
			control_failure_then_final_drift = copy.deepcopy(qualified)
			control_failure_then_final_drift.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "cleanup_failed",
				"control": failed_control,
				"equivalence": None,
				"issues": [
					failed_control_nested_issue,
					final_drift_issue,
					final_cleanup_issue,
				],
			})
			gf_maintenance.validate_gut_shard_run_report(
				control_failure_then_final_drift,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			final_before_control_nested = copy.deepcopy(control_failure_then_final_drift)
			final_before_control_nested["issues"][:2] = list(reversed(
				final_before_control_nested["issues"][:2]
			))
			with self.assertRaisesRegex(ValueError, "final-proof evidence preceded"):
				gf_maintenance.validate_gut_shard_run_report(
					final_before_control_nested,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			legacy_control_budget = copy.deepcopy(qualified)
			legacy_control_budget["control_gut_timeout_seconds"] = 600
			legacy_control_budget["total_timeout_seconds"] = 8220
			legacy_control_request = legacy_control_budget["control"]["request"]
			legacy_control_request["gut_timeout_seconds"] = 600
			legacy_control_request["remaining_seconds"] = 1320.0
			legacy_control_budget["control"]["request_digest"] = (
				gf_maintenance.gf_gut_shard_worker.canonical_digest(
					legacy_control_request
				)
			)
			with self.assertRaisesRegex(ValueError, "timeout policy"):
				gf_maintenance.validate_gut_shard_run_report(
					legacy_control_budget,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			missing_control_stage = copy.deepcopy(qualified)
			missing_control_stage.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "cleanup_failed",
				"control": None,
				"equivalence": None,
				"issues": [
					{
						"kind": "gut_shard_final_source_drift",
						"message": "synthetic final drift without control stage",
					},
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained root",
					},
				],
			})
			with self.assertRaisesRegex(ValueError, "omitted its reached control stage"):
				gf_maintenance.validate_gut_shard_run_report(
					missing_control_stage,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			missing_equivalence = copy.deepcopy(qualified)
			missing_equivalence.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "cleanup_failed",
				"equivalence": None,
				"issues": [
					{
						"kind": "gut_shard_final_source_drift",
						"message": "synthetic final drift",
					},
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained root",
					},
				],
			})
			with self.assertRaisesRegex(ValueError, "equivalence presence"):
				gf_maintenance.validate_gut_shard_run_report(
					missing_equivalence,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			final_runtime_mismatch = copy.deepcopy(qualified)
			final_runtime_mismatch.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "infrastructure_failed",
				"issues": [{
					"kind": "gut_shard_runtime_source_mismatch",
					"message": "synthetic final loaded-source mismatch",
				}],
			})
			with self.assertRaisesRegex(ValueError, "final source-proof failure"):
				gf_maintenance.validate_gut_shard_run_report(
					final_runtime_mismatch,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			multiple_final_causes = copy.deepcopy(qualified)
			multiple_final_causes.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "cleanup_failed",
				"issues": [
					{
						"kind": "gut_shard_final_infrastructure_failed",
						"message": "synthetic final infrastructure root cause",
					},
					{
						"kind": "gut_shard_final_source_drift",
						"message": "synthetic impossible second final root cause",
					},
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained validation root",
					},
				],
			})
			with self.assertRaisesRegex(ValueError, "mutually exclusive root causes"):
				gf_maintenance.validate_gut_shard_run_report(
					multiple_final_causes,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			multiple_control_causes = copy.deepcopy(qualified)
			multiple_control_causes.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "cleanup_failed",
				"control": None,
				"equivalence": None,
				"issues": [
					{
						"kind": "gut_shard_control_deadline_exhausted",
						"message": "synthetic control deadline",
					},
					{
						"kind": "gut_shard_control_report_rejected",
						"message": "synthetic impossible second control cause",
					},
					{
						"kind": "gut_shard_control_cleanup_failed",
						"message": "synthetic retained control root",
					},
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained validation root",
					},
				],
			})
			with self.assertRaisesRegex(ValueError, "mutually exclusive primary failures"):
				gf_maintenance.validate_gut_shard_run_report(
					multiple_control_causes,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			control_primary_with_worker = copy.deepcopy(multiple_control_causes)
			control_primary_with_worker["issues"][1] = {
				"kind": "gut_shard_control_worker_failed",
				"message": (
					"gut_shard_worker_exception: "
					f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
					"synthetic worker failure"
				),
			}
			with self.assertRaisesRegex(ValueError, "cannot follow worker-wave"):
				gf_maintenance.validate_gut_shard_run_report(
					control_primary_with_worker,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			for worker_prefixes in (
				(
					"gut_shard_worker_schedule_failed",
					"gut_shard_worker_exception",
				),
				(
					"gut_shard_worker_wave_failed",
					"gut_shard_worker_exception",
				),
				(
					"gut_shard_worker_schedule_failed",
					"gut_shard_worker_wave_deadline_exhausted",
				),
				(
					"gut_shard_worker_wave_deadline_exhausted",
					"gut_shard_worker_infrastructure_failed",
				),
				(
					"gut_shard_worker_wave_deadline_exhausted",
					"gut_shard_workspace_fingerprint_boundary_unproven",
				),
			):
				impossible_control_wave = copy.deepcopy(qualified)
				worker_issues = []
				for prefix in worker_prefixes:
					detail = "synthetic single-worker failure"
					if prefix not in {
						"gut_shard_worker_wave_failed",
						"gut_shard_worker_wave_deadline_exhausted",
					}:
						detail = (
							f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
							f"{detail}"
						)
					worker_issues.append({
						"kind": "gut_shard_control_worker_failed",
						"message": f"{prefix}: {detail}",
					})
				impossible_control_wave.update({
					"ok": False,
					"candidate_eligible": False,
					"qualified": False,
					"qualification_status": "cleanup_failed",
					"control": None,
					"equivalence": None,
					"issues": [
						*worker_issues,
						{
							"kind": "gut_shard_control_cleanup_failed",
							"message": "synthetic retained control root",
						},
						{
							"kind": "gut_shard_validation_cleanup_failed",
							"message": "synthetic retained validation root",
						},
					],
				})
				with self.subTest(worker_prefixes=worker_prefixes), self.assertRaisesRegex(
					ValueError,
					"mutually exclusive single-worker causes",
				):
					gf_maintenance.validate_gut_shard_run_report(
						impossible_control_wave,
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			reachable_deadline_ownership = copy.deepcopy(impossible_control_wave)
			reachable_deadline_ownership["issues"] = [
				{
					"kind": "gut_shard_control_worker_failed",
					"message": (
						"gut_shard_worker_wave_deadline_exhausted: "
						"synthetic parent deadline"
					),
				},
				{
					"kind": "gut_shard_control_worker_failed",
					"message": (
						"gut_shard_worker_infrastructure_failed: "
						f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
						"synthetic unsafe report"
					),
				},
				{
					"kind": "gut_shard_control_worker_failed",
					"message": (
						"gut_shard_workspace_ownership_unproven: "
						f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
						"synthetic retained workspace"
					),
				},
				{
					"kind": "gut_shard_control_cleanup_failed",
					"message": "synthetic retained control root",
				},
				{
					"kind": "gut_shard_validation_cleanup_failed",
					"message": "synthetic retained validation root",
				},
			]
			validated_deadline_ownership = gf_maintenance.validate_gut_shard_run_report(
				reachable_deadline_ownership,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			self.assertEqual(
				validated_deadline_ownership["qualification_status"],
				"cleanup_failed",
			)

			def control_failure_report(
				issues: list[dict[str, str]],
			) -> dict[str, object]:
				result = copy.deepcopy(qualified)
				result.update({
					"ok": False,
					"candidate_eligible": False,
					"qualified": False,
					"qualification_status": "cleanup_failed",
					"control": None,
					"equivalence": None,
					"issues": copy.deepcopy(issues),
				})
				return result

			control_cleanup_issues = [
				{
					"kind": "gut_shard_control_cleanup_failed",
					"message": "synthetic retained control root",
				},
				{
					"kind": "gut_shard_validation_cleanup_failed",
					"message": "synthetic retained validation root",
				},
			]
			control_deadline_issue = {
				"kind": "gut_shard_control_worker_failed",
				"message": (
					"gut_shard_worker_wave_deadline_exhausted: "
					"synthetic parent deadline"
				),
			}
			control_wave_failure_issue = {
				"kind": "gut_shard_control_worker_failed",
				"message": "gut_shard_worker_wave_failed: synthetic outer wave failure",
			}
			reachable_deadline_then_wave_failure = control_failure_report([
				control_deadline_issue,
				control_wave_failure_issue,
				*control_cleanup_issues,
			])
			gf_maintenance.validate_gut_shard_run_report(
				reachable_deadline_then_wave_failure,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)

			control_exception_issue = {
				"kind": "gut_shard_control_worker_failed",
				"message": (
					"gut_shard_worker_exception: "
					f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
					"synthetic worker exception"
				),
			}
			control_rejected_issue = {
				"kind": "gut_shard_control_worker_failed",
				"message": (
					"gut_shard_worker_report_rejected: "
					f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
					"synthetic rejected report"
				),
			}
			control_infrastructure_issue = {
				"kind": "gut_shard_control_worker_failed",
				"message": (
					"gut_shard_worker_infrastructure_failed: "
					f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
					"synthetic unsafe report"
				),
			}
			control_ownership_issue = {
				"kind": "gut_shard_control_worker_failed",
				"message": (
					"gut_shard_workspace_ownership_unproven: "
					f"{gf_maintenance.gf_gut_shard_worker.CONTROL_SHARD_NAME}: "
					"synthetic retained workspace"
				),
			}
			for label, issues, expected_message in (
				(
					"wave-failure-before-deadline",
					[
						control_wave_failure_issue,
						control_deadline_issue,
						*control_cleanup_issues,
					],
					"deadline did not precede|failure did not follow",
				),
				(
					"exception-before-deadline",
					[
						control_exception_issue,
						control_deadline_issue,
						*control_cleanup_issues,
					],
					"deadline did not precede",
				),
				(
					"rejection-before-deadline",
					[
						control_rejected_issue,
						control_deadline_issue,
						*control_cleanup_issues,
					],
					"deadline did not precede",
				),
				(
					"ownership-before-result",
					[
						control_ownership_issue,
						control_infrastructure_issue,
						*control_cleanup_issues,
					],
					"ownership debt preceded",
				),
				(
					"control-cleanup-before-worker",
					[
						control_cleanup_issues[0],
						control_exception_issue,
						control_cleanup_issues[1],
					],
					"control cleanup evidence preceded",
				),
				(
					"outer-cleanup-before-worker",
					[
						control_cleanup_issues[1],
						control_exception_issue,
						control_cleanup_issues[0],
					],
					"validation cleanup evidence did not follow",
				),
				(
					"primary-after-control-cleanup",
					[
						control_cleanup_issues[0],
						{
							"kind": "gut_shard_control_report_rejected",
							"message": "synthetic rejected control",
						},
						control_cleanup_issues[1],
					],
					"control cleanup evidence preceded",
				),
				(
					"outer-cleanup-before-primary-cleanup",
					[
						{
							"kind": "gut_shard_control_report_rejected",
							"message": "synthetic rejected control",
						},
						control_cleanup_issues[1],
						control_cleanup_issues[0],
					],
					"validation cleanup evidence did not follow",
				),
			):
				with self.subTest(label=label), self.assertRaisesRegex(
					ValueError,
					expected_message,
				):
					gf_maintenance.validate_gut_shard_run_report(
						control_failure_report(issues),
						manifest=self.MANIFEST,
						inventory=self.INVENTORY,
						expected_workspace_fingerprint="1" * 64,
						expected_validation_root=workspace,
					)

			final_infrastructure_failure = copy.deepcopy(qualified)
			final_infrastructure_failure.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "infrastructure_failed",
				"issues": [{
					"kind": "gut_shard_final_infrastructure_failed",
					"message": "synthetic final proof infrastructure failure",
				}],
			})
			with self.assertRaisesRegex(ValueError, "final source-proof failure"):
				gf_maintenance.validate_gut_shard_run_report(
					final_infrastructure_failure,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			partial_reports = all_reports[:2]
			partial_aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				partial_reports,
			)
			partial_with_control = copy.deepcopy(qualified)
			partial_with_control.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "cleanup_failed",
				"executed_shard_count": 2,
				"completed_shard_count": 2,
				"successful_shard_count": 2,
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - 2,
				"shards": partial_reports,
				"aggregate": partial_aggregate,
				"equivalence": None,
				"issues": [
					{
						"kind": "gut_shard_candidate_scheduling_deadline_exhausted",
						"message": "synthetic candidate deadline",
					},
					*copy.deepcopy(partial_aggregate["issues"]),
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained candidate root",
					},
				],
			})
			with self.assertRaisesRegex(ValueError, "candidate-phase stop retained control"):
				gf_maintenance.validate_gut_shard_run_report(
					partial_with_control,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			unowned_control = self._failed_worker_report(control["request"])
			unowned_control.update({
				"process_boundary_quiescent": False,
				"workspace_cleanup_permitted": False,
				"continuation_safe": False,
			})
			forged_unowned_control = copy.deepcopy(qualified)
			forged_unowned_control.update({
				"ok": False,
				"qualified": False,
				"qualification_status": "control_ineligible",
				"control": unowned_control,
				"equivalence": None,
				"issues": [{
					"kind": issue["kind"],
					"message": issue["message"],
				} for issue in unowned_control["issues"]],
			})
			with self.assertRaisesRegex(ValueError, "control evidence retained unproven"):
				gf_maintenance.validate_gut_shard_run_report(
					forged_unowned_control,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

			failed_control = self._failed_worker_report(control["request"])
			control_retained_after_cleanup = copy.deepcopy(qualified)
			control_retained_after_cleanup.update({
				"ok": False,
				"candidate_eligible": False,
				"qualified": False,
				"qualification_status": "cleanup_failed",
				"control": failed_control,
				"equivalence": None,
				"issues": [
					{
						"kind": "gut_shard_control_cleanup_failed",
						"message": "synthetic retained control root",
					},
					*[{
						"kind": issue["kind"],
						"message": issue["message"],
					} for issue in failed_control["issues"]],
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained validation root",
					},
				],
			})
			with self.assertRaisesRegex(ValueError, "retained a control report"):
				gf_maintenance.validate_gut_shard_run_report(
					control_retained_after_cleanup,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

	def test_top_report_validator_requires_nested_failure_issue_subsequence(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory)
			candidate_workspace = workspace / "candidate-0"
			candidate_workspace.mkdir()
			manifest_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				self.MANIFEST
			)
			inventory_digest = gf_maintenance.gf_gut_sharding.canonical_digest(
				list(self.INVENTORY)
			)
			request = gf_maintenance.make_gut_shard_worker_request(
				self.MANIFEST["shards"][0],
				candidate_workspace,
				workspace_fingerprint_value="1" * 64,
				manifest_digest=manifest_digest,
				inventory_digest=inventory_digest,
				remaining_seconds=float(
					gf_maintenance.gut_shard_worker_total_timeout_seconds(
						gf_maintenance.resolve_check_timeout_seconds("godot_import", None),
						gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(None),
					)
				),
				import_timeout_seconds=gf_maintenance.resolve_check_timeout_seconds(
					"godot_import", None
				),
				gut_timeout_seconds=(
					gf_maintenance.resolve_gut_shard_run_gut_timeout_seconds(None)
				),
			)
			failed_worker = self._failed_worker_report(request)
			aggregate = gf_maintenance.aggregate_gut_shard_candidate_reports(
				self.MANIFEST,
				self.INVENTORY,
				[failed_worker],
			)
			worker_issue = failed_worker["issues"][0]
			derived_issue = {
				"kind": worker_issue["kind"],
				"message": (
					f"{request['shard_name']}: {worker_issue['message']}".rstrip()
				),
			}
			report = gf_maintenance.make_gut_shard_run_report(
				jobs=2,
				qualify=False,
			)
			report.update({
				"workspace_fingerprint": "1" * 64,
				"manifest_digest": manifest_digest,
				"inventory_digest": inventory_digest,
				"inventory_count": len(self.INVENTORY),
				"shard_count": len(self.MANIFEST["shards"]),
				"executed_shard_count": 2,
				"completed_shard_count": 1,
				"failed_shard_count": 1,
				"unreported_shard_count": 1,
				"not_scheduled_shard_count": len(self.MANIFEST["shards"]) - 2,
				"duration_seconds": 0.1,
				"isolation_probe": {
					"ok": True,
					"probe_count": 2,
					"fields": [
						"marker_path", "user_dir", "data_dir", "config_dir", "cache_dir",
					],
				},
				"shards": [failed_worker],
				"aggregate": aggregate,
				"issues": [
					{
						"kind": "gut_shard_worker_exception",
						"message": (
							f"{self.MANIFEST['shards'][1]['name']}: "
							"synthetic peer worker failure"
						),
					},
					{
						"kind": "gut_shard_workspace_cleanup_failed",
						"message": "synthetic retained candidate batch",
					},
					derived_issue,
					*copy.deepcopy(aggregate["issues"]),
					{
						"kind": "gut_shard_validation_cleanup_failed",
						"message": "synthetic retained validation root",
					},
				],
			})
			gf_maintenance.validate_gut_shard_run_report(
				report,
				manifest=self.MANIFEST,
				inventory=self.INVENTORY,
				expected_workspace_fingerprint="1" * 64,
				expected_validation_root=workspace,
			)
			early_nested_issue = copy.deepcopy(report)
			early_nested_issue["issues"][1:3] = list(reversed(
				early_nested_issue["issues"][1:3]
			))
			with self.assertRaisesRegex(ValueError, "followed its derived candidate"):
				gf_maintenance.validate_gut_shard_run_report(
					early_nested_issue,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)
			forged = copy.deepcopy(report)
			forged["issues"] = [{
				"kind": "gut_shard_unrelated_failure",
				"message": "unrelated orchestrator issue",
			}]
			with self.assertRaisesRegex(ValueError, "omit derived nested evidence"):
				gf_maintenance.validate_gut_shard_run_report(
					forged,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
					expected_validation_root=workspace,
				)

	def test_top_report_validator_binds_context_even_for_failure_reports(self) -> None:
		report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=False)
		report.update({
			"workspace_fingerprint": "1" * 64,
			"manifest_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
				self.MANIFEST
			),
			"inventory_digest": gf_maintenance.gf_gut_sharding.canonical_digest(
				list(self.INVENTORY)
			),
			"inventory_count": len(self.INVENTORY),
			"shard_count": len(self.MANIFEST["shards"]),
			"not_scheduled_shard_count": len(self.MANIFEST["shards"]),
			"duration_seconds": 0.1,
			"issues": [{
				"kind": "gut_shard_run_setup_failed",
				"message": "fixture",
			}],
		})
		gf_maintenance.validate_gut_shard_run_report(
			report,
			manifest=self.MANIFEST,
			inventory=self.INVENTORY,
			expected_workspace_fingerprint="1" * 64,
		)
		with self.assertRaisesRegex(ValueError, "requires manifest and inventory"):
			gf_maintenance.validate_gut_shard_run_report(
				report,
				expected_workspace_fingerprint="1" * 64,
			)
		for field, value in (
			("workspace_fingerprint", "2" * 64),
			("manifest_digest", "2" * 64),
			("inventory_digest", "3" * 64),
			("inventory_count", 999),
			("shard_count", 1),
			("runtime_source_digest", "4" * 64),
		):
			forged = copy.deepcopy(report)
			forged[field] = value
			if field == "shard_count":
				forged["not_scheduled_shard_count"] = value
			with self.subTest(field=field), self.assertRaises(ValueError):
				gf_maintenance.validate_gut_shard_run_report(
					forged,
					manifest=self.MANIFEST,
					inventory=self.INVENTORY,
					expected_workspace_fingerprint="1" * 64,
				)

	def test_renderer_keeps_candidate_and_evidence_status_distinct(self) -> None:
		report = gf_maintenance.make_gut_shard_run_report(jobs=2, qualify=False)
		report.update({
			"manifest_digest": "a" * 64,
			"inventory_digest": "b" * 64,
			"inventory_count": 2,
			"shard_count": 2,
		})
		text = gf_maintenance_rendering.render_gut_shard_run_text(report)
		self.assertIn("candidate_eligible=False qualified=False", text)
		self.assertIn("authoritative=False merge_evidence=False", text)
		self.assertIn(f"runtime_source={report['runtime_source_digest']}", text)
		self.assertIn("skips=0 cache_reads=0 cache_writes=0 reuse=0", text)


class WorkspaceExecutionBoundaryTests(unittest.TestCase):
	@unittest.skipUnless(os.name == "nt", "DOS path aliases are specific to Windows")
	def test_noncanonical_windows_temp_parent_is_rejected(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			parent = Path(directory).resolve()
			self.assertEqual(gf_maintenance.validation_temp_candidate_issue(parent), "")
			alias = parent.with_name(parent.name + ".")
			self.assertTrue(gf_maintenance.validation_temp_candidate_issue(alias))

	def test_materialization_deadline_before_submission_preserves_cleanup_authority(self) -> None:
		state = {"permitted": True}
		with self.assertRaises(gf_maintenance.WorkspaceDeadlineError):
			gf_maintenance.prepare_parallel_full_batch(
				0, [], ROOT, captured_workspace=mock.Mock(), git_process=_SHARED_PROCESS_AUTHORITY.git,
				expected_checks_by_shard={}, validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				timeout_seconds=None, suite_deadline=time.perf_counter() - 1.0, fail_fast=False,
				allow_breaking_api=False, base_process_environment=None, cleanup_state=state, cleanup_errors=[],
			)
		self.assertTrue(state["permitted"])

	def test_parallel_keep_logs_collects_successful_workers_before_workspace_cleanup(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			base = Path(directory)
			workspace = base / "worker"
			logs = workspace / "ai_analysis/godot_logs"
			logs.mkdir(parents=True)
			(logs / "gut.log").write_bytes(b"worker diagnostics")
			destination = base / "parent"
			destination.mkdir()
			for keep in ("0", "1"):
				with self.subTest(keep=keep):
					plan = _synthetic_parallel_shard_plan("worker", ("docs",))
					command = (str(Path(sys.executable).resolve()), "-V")
					shard = gf_maintenance.ParallelShard("worker", command, workspace, 1.0, {
						gf_maintenance.MAINTENANCE_KEEP_LOGS_ENV_VAR: keep,
					})
					result = gf_maintenance.ParallelShardResult(
						name="worker", command=command, workspace=workspace, exit_code=0, process_exit_code=0,
						stdout="", stderr="", timed_out=False, cancelled=False, duration_seconds=0.1,
						pid=123, started=True, process_boundary_quiescent=True,
					)
					prepared = gf_maintenance.PreparedParallelFullBatch(
						0, (plan,), base, (shard,), {"worker": base / "report.json"}, {"worker": {}}, [],
					)
					fingerprint = "b" * 64
					reports = {"ok": True, "results": [{"name": "docs", "exit_code": 0}]}
					cleanup = {"permitted": True}
					errors = []
					with mock.patch.object(gf_maintenance, "GODOT_LOG_DIR", destination), mock.patch.object(
						gf_maintenance.gf_parallel_validation, "run_parallel_shards", return_value=[result],
					), mock.patch.object(gf_maintenance, "load_parallel_shard_report", return_value=(reports, "")), mock.patch.object(
						gf_maintenance, "workspace_fingerprint", return_value={"fingerprint": fingerprint},
					):
						failed = gf_maintenance.execute_prepared_parallel_full_batch(
							prepared, jobs=1, suite_deadline=None, fail_fast=False, output_callback=None,
							progress_callback=None, captured_workspace=mock.Mock(workspace_fingerprint=fingerprint),
							git_process=_SHARED_PROCESS_AUTHORITY.git, validation_catalog=gf_maintenance._VALIDATION_CATALOG,
							expected_checks_by_shard={"worker": ["docs"]}, expected_check_graphs_by_shard={"worker": {}},
							cleanup_state=cleanup, occurrences={}, parallel_shard_reports=[], failed_shards=[],
							log_copy_errors=errors, shard_results=[], validation_occurrences_out=None,
						)
					self.assertEqual(failed, set())
					self.assertTrue(cleanup["permitted"], errors)
					self.assertEqual([p.read_bytes() for p in destination.rglob("gut.log")], [b"worker diagnostics"] if keep == "1" else [])

	def test_quiet_full_failure_preserves_logs_if_result_processing_is_interrupted(self) -> None:
		plan = _synthetic_parallel_shard_plan("first", ("docs",))
		command = (str(Path(sys.executable).resolve()), "-V")
		shard = gf_maintenance.ParallelShard("first", command, ROOT, 1.0, {})
		result = gf_maintenance.ParallelShardResult(
			name="first", command=command, workspace=ROOT, exit_code=1, process_exit_code=1,
			stdout="", stderr="", timed_out=False, cancelled=False, duration_seconds=0.1,
			pid=123, started=True, process_boundary_quiescent=True,
		)
		prepared = gf_maintenance.PreparedParallelFullBatch(0, (plan,), ROOT, (shard,), {}, {}, [])
		captured = mock.Mock(workspace_fingerprint="b" * 64)
		cleanup = {"permitted": True}
		interrupted = KeyboardInterrupt("result processing interrupted")

		def progress(event, _name, _duration):
			if event == "finished":
				raise interrupted

		with mock.patch.object(gf_maintenance.gf_parallel_validation, "run_parallel_shards", return_value=[result]), \
			mock.patch.object(gf_maintenance, "collect_parallel_logs", return_value=[]) as collect, \
			self.assertRaises(KeyboardInterrupt) as raised:
			gf_maintenance.execute_prepared_parallel_full_batch(
				prepared, jobs=1, suite_deadline=None, fail_fast=False, output_callback=None,
				progress_callback=progress, captured_workspace=captured, git_process=_SHARED_PROCESS_AUTHORITY.git,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG, expected_checks_by_shard={},
				expected_check_graphs_by_shard={}, cleanup_state=cleanup, occurrences={}, parallel_shard_reports=[],
				failed_shards=[], log_copy_errors=[], shard_results=[], validation_occurrences_out=None,
			)
		self.assertIs(raised.exception, interrupted)
		collect.assert_called_once_with([result], {"first"}, captured.workspace_fingerprint)
		self.assertTrue(cleanup["permitted"])

	def test_artifact_fixture_prefers_ignored_build_unless_it_would_touch_the_target(self) -> None:
		with tempfile.TemporaryDirectory() as directory:
			root = Path(directory).resolve()
			checkout = root / "checkout"
			build = checkout / "build"
			build.mkdir(parents=True)
			(build / ".gdignore").write_text("", encoding="utf-8")
			artifact_parent = build / "validation"
			fallback = root / "fallback"
			fallback.mkdir()
			with mock.patch.object(gf_maintenance, "ROOT", checkout), \
				mock.patch.object(gf_maintenance, "capture_maintenance_process_environment", return_value={
					"TMPDIR": str(checkout), "TEMP": str(fallback),
				}), \
				mock.patch.object(tempfile, "gettempdir", side_effect=AssertionError("unexpected temp file probe")), \
				mock.patch.object(gf_maintenance, "git_exit_code", return_value=0) as git:
				for protected_root, expected_parent in ((None, artifact_parent), (checkout, fallback)):
					with self.subTest(target=protected_root):
						cleanup_errors: list[str] = []
						with gf_maintenance.managed_validation_directory(
							prefix="fixture-", cleanup_errors=cleanup_errors, windows_max_characters=200,
							project_artifacts=True, protected_root=protected_root,
						) as owned:
							self.assertEqual(owned.parent, expected_parent)
							(owned / "fixture.txt").write_text("fixture", encoding="utf-8")
						self.assertFalse(owned.exists())
						self.assertEqual(cleanup_errors, [])
				git.assert_called_once_with(["check-ignore", "-q", "--", "build/validation/"])

	def test_interrupted_full_probe_releases_workspaces_after_proving_quiescence(self) -> None:
		parallel = gf_maintenance.gf_parallel_validation
		for quiet in (True, False):
			with self.subTest(quiet=quiet), tempfile.TemporaryDirectory() as directory:
				owned = Path(directory).resolve() / "owned"
				cleanup = {"permitted": True}
				cleanup_errors: list[str] = []
				started = threading.Event()
				interrupted = KeyboardInterrupt("interrupt isolation probe")

				def run_probe(*_args, **_kwargs):
					started.set()
					return gf_process_supervisor.SupervisedProcessResult(
						return_code=0, stdout="", stderr="", timed_out=False, duration_seconds=0.01,
						pid=123, process_boundary_quiescent=quiet,
					)

				def interrupt_wait(*_args, **_kwargs):
					self.assertTrue(started.wait(5.0))
					raise interrupted

				with mock.patch.object(gf_maintenance, "resolve_godot_executable", return_value=sys.executable), \
					mock.patch.object(parallel, "run_supervised_process", side_effect=run_probe), \
					mock.patch.object(concurrent.futures, "wait", side_effect=interrupt_wait), \
					self.assertRaises(KeyboardInterrupt) as raised:
					with gf_maintenance.managed_owned_directory(
						owned, cleanup_errors=cleanup_errors, cleanup_permitted=lambda: cleanup["permitted"],
					):
						lease = gf_maintenance.ParallelFullBatchLease(owned / "b0", cleanup_state=cleanup)
						try:
							gf_maintenance.run_parallel_godot_isolation_probe(
								owned, deadline=time.perf_counter() + 10.0, output_callback=None, cleanup_state=cleanup,
							)
						except KeyboardInterrupt as error:
							gf_maintenance.release_parallel_full_batch_leases([lease], error=error)
							raise

				self.assertIs(raised.exception, interrupted)
				self.assertEqual(owned.exists(), not quiet)
				self.assertEqual(bool(cleanup_errors), not quiet)

	def test_parallel_shard_freezes_and_materializes_environment_by_value(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory).resolve()
			owned_environment = {
				"PATH": "frozen-parallel-path",
				"FROZEN_MARKER": "captured",
			}
			shard = gf_maintenance.ParallelShard(
				name="environment-snapshot",
				command=(str(Path(sys.executable).resolve()), "--version"),
				workspace=workspace,
				timeout_seconds=10.0,
				environment=owned_environment,
			)
			owned_environment["FROZEN_MARKER"] = "late-owner-mutation"
			owned_environment["OWNER_ONLY"] = "must-not-leak"
			assert shard.environment is not None
			with self.assertRaises(TypeError):
				shard.environment["LATE_MUTATION"] = "blocked"  # type: ignore[index]

			quiet_result = (
				gf_maintenance.gf_process_supervisor.SupervisedProcessResult(
					return_code=0,
					stdout="",
					stderr="",
					timed_out=False,
					duration_seconds=0.1,
					pid=101,
					process_boundary_quiescent=True,
				)
			)
			with patched_environment(
				{"AMBIENT_ONLY": "must-not-leak"},
				clear=True,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_supervised_process",
				return_value=quiet_result,
			) as supervisor:
				result = gf_maintenance.gf_parallel_validation._run_parallel_shard(  # noqa: SLF001
					shard,
					gf_maintenance.gf_parallel_validation._CancellationState(),  # noqa: SLF001
					None,
					None,
				)

		self.assertTrue(result.ok)
		dispatch_environment = supervisor.call_args.kwargs["environment"]
		self.assertIsNot(dispatch_environment, owned_environment)
		self.assertIsNot(dispatch_environment, shard.environment)
		self.assertEqual(dispatch_environment, dict(shard.environment))
		self.assertEqual(dispatch_environment["FROZEN_MARKER"], "captured")
		self.assertNotIn("OWNER_ONLY", dispatch_environment)
		self.assertNotIn("AMBIENT_ONLY", dispatch_environment)
		self.assertEqual(supervisor.call_args.kwargs["cwd"], shard.workspace)
		self.assertTrue(Path(supervisor.call_args.args[0][0]).is_absolute())

	def test_parallel_command_projection_uses_captured_executor_authority(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory).resolve()
			catalog = gf_maintenance._VALIDATION_CATALOG
			resolved_executable = str(workspace / "resolved-godot")

			def resolve(
				command: list[str],
				**_kwargs: object,
			) -> gf_maintenance.CommandIdentity:
				return gf_maintenance.CommandIdentity(
					declared=tuple(command),
					effective=(resolved_executable, *command[1:]),
				)

			with mock.patch.object(
				gf_maintenance,
				"resolve_command_identity",
				side_effect=resolve,
			) as resolver:
				contract = gf_maintenance.freeze_parallel_shard_command_contract(
					["godot_import"],
					authority_catalog=catalog,
					environment={},
					workspace=workspace,
				)

			resolver.assert_called_once()
			self.assertEqual(
				contract.identities["godot_import"].effective[0],
				resolved_executable,
			)

	def test_parallel_command_contract_freezes_generic_executable_identity(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory).resolve()
			workspace = root / "workspace"
			tool_root = root / "tools"
			workspace.mkdir()
			tool_root.mkdir()
			git_name = "git.exe" if os.name == "nt" else "git"
			git_path = tool_root / git_name
			git_path.write_bytes(b"fixture")
			if os.name != "nt":
				git_path.chmod(0o755)

			contract = gf_maintenance.freeze_parallel_shard_command_contract(
				["diff"],
				authority_catalog=gf_maintenance._VALIDATION_CATALOG,
				environment={
					"PATH": str(tool_root),
					"PATHEXT": ".EXE",
				},
				workspace=workspace,
			)

		identity = contract.identities["diff"]
		self.assertEqual(identity.declared, ("git", "diff", "--check"))
		self.assertEqual(
			identity.effective,
			(str(git_path.resolve()), "diff", "--check"),
		)

	def test_parallel_windows_mixed_case_godot_pin_remains_resolvable(
		self,
	) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory).resolve()
			workspace = root / "workspace"
			workspace.mkdir()
			godot_path = root / "fixture-godot.exe"
			godot_path.write_bytes(b"fixture")
			if os.name != "nt":
				godot_path.chmod(0o755)
			mixed_name = "gF_GoDoT_ExEcUtAbLe"
			mixed_user_home = "gOdOt_UsEr_HoMe"
			base_environment = {
				mixed_name: str(godot_path),
				mixed_user_home: str(root / "ambient-user-home"),
				"PATH": "",
				"PATHEXT": ".EXE",
			}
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
			for isolated_name in isolated_names:
				base_environment[isolated_name.swapcase()] = "ambient-private-value"
			original_environment = dict(base_environment)
			real_resolver = gf_godot_process.resolve_godot_executable
			real_setter = gf_executable_resolution.set_owned_environment_value
			real_remover = gf_executable_resolution.remove_owned_environment_value

			def resolve_as_windows(
				configured: str = "godot",
				*,
				environment: dict[str, str],
				cwd: Path,
				platform_name: str | None = None,
			) -> str:
				return real_resolver(
					configured,
					environment=environment,
					cwd=cwd,
					platform_name="nt",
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
				gf_maintenance,
				"resolve_godot_executable",
				side_effect=resolve_as_windows,
			), mock.patch.object(
				gf_maintenance,
				"set_owned_environment_value",
				side_effect=set_as_windows,
			), mock.patch.object(
				gf_maintenance,
				"remove_owned_environment_value",
				side_effect=remove_as_windows,
			):
				environment, _private_root = (
					gf_maintenance.parallel_shard_environment(
						workspace,
						root / "private",
						base_environment=base_environment,
					)
				)

			self.assertEqual(base_environment, original_environment)
			self.assertFalse(any(
				key.casefold() == "GODOT_USER_HOME".casefold()
				for key in environment
			))
			for isolated_name in isolated_names:
				self.assertEqual(
					[
						key
						for key in environment
						if key.casefold() == isolated_name.casefold()
					],
					[isolated_name],
				)
				if isolated_name != "PYTHONUTF8":
					self.assertTrue(
						environment[isolated_name].startswith(str(root / "private")),
					)
			self.assertEqual(
				[
					key
					for key in environment
					if key.casefold()
					== gf_maintenance.GODOT_EXECUTABLE_ENV_VAR.casefold()
				],
				[gf_maintenance.GODOT_EXECUTABLE_ENV_VAR],
			)
			self.assertEqual(
				real_resolver(
					environment=environment,
					cwd=workspace,
					platform_name="nt",
				),
				str(godot_path.resolve()),
			)
			contract = gf_maintenance.freeze_parallel_shard_command_contract(
				["godot_import"],
				authority_catalog=gf_maintenance._VALIDATION_CATALOG,
				environment=environment,
				workspace=workspace,
			)

		self.assertEqual(
			contract.identities["godot_import"].effective[0],
			str(godot_path.resolve()),
		)

	def test_parallel_contract_ignores_tampered_external_projection_copy(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory).resolve()
			git_name = "git.exe" if os.name == "nt" else "git"
			git_path = workspace / git_name
			git_path.write_bytes(b"fixture")
			if os.name != "nt":
				git_path.chmod(0o755)
			catalog = gf_maintenance._VALIDATION_CATALOG
			external_projection = catalog.project_static_commands(
				root=workspace,
				godot_log_directory=workspace / "ai_analysis" / "godot_logs",
			)
			external_projection["diff"] = ["git", "status"]

			contract = gf_maintenance.freeze_parallel_shard_command_contract(
				["diff"],
				authority_catalog=catalog,
				environment={"PATH": "", "PATHEXT": ".EXE"},
				workspace=workspace,
			)

		self.assertNotIn(
			"projected_commands",
			inspect.signature(
				gf_maintenance.freeze_parallel_shard_command_contract
			).parameters,
		)
		self.assertEqual(
			contract.identities["diff"].declared,
			("git", "diff", "--check"),
		)
		self.assertEqual(
			contract.identities["diff"].effective[0],
			str(git_path.resolve()),
		)

	def test_parallel_supervisor_result_identity_must_match_frozen_dispatch(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			workspace = Path(temporary_directory).resolve()
			dispatched = gf_maintenance.ParallelShard(
				name="fixture",
				command=(str(Path(sys.executable).resolve()), "--timeout", "17"),
				workspace=workspace,
				timeout_seconds=18.0,
				environment={},
			)

			def result(**overrides: object) -> gf_maintenance.ParallelShardResult:
				values: dict[str, object] = {
					"name": dispatched.name,
					"command": dispatched.command,
					"workspace": dispatched.workspace,
					"exit_code": 0,
					"process_exit_code": 0,
					"stdout": "",
					"stderr": "",
					"timed_out": False,
					"cancelled": False,
					"duration_seconds": 0.1,
					"pid": 1,
					"started": True,
					"process_boundary_quiescent": True,
				}
				values.update(overrides)
				return gf_maintenance.ParallelShardResult(**values)

			valid_result = result()
			gf_maintenance.assert_parallel_shard_results_match_dispatch(
				[dispatched],
				[valid_result],
			)
			invalid_results = (
				[],
				[valid_result, valid_result],
				[result(name="forged")],
				[result(command=("python", "--timeout", "999"))],
				[result(workspace=workspace / "forged")],
			)
			for shard_results in invalid_results:
				with self.subTest(shard_results=shard_results), self.assertRaises(
					gf_maintenance.WorkspaceSnapshotError
				):
					gf_maintenance.assert_parallel_shard_results_match_dispatch(
						[dispatched],
						shard_results,
					)
			second_dispatched = gf_maintenance.ParallelShard(
				name="fixture-second",
				command=(str(Path(sys.executable).resolve()), "--timeout", "23"),
				workspace=workspace / "second",
				timeout_seconds=24.0,
				environment={},
			)
			second_result = result(
				name=second_dispatched.name,
				command=second_dispatched.command,
				workspace=second_dispatched.workspace,
			)
			with self.assertRaises(gf_maintenance.WorkspaceSnapshotError):
				gf_maintenance.assert_parallel_shard_results_match_dispatch(
					[dispatched, second_dispatched],
					[second_result, valid_result],
				)

	def test_parallel_full_schedule_separates_heavy_shards(self) -> None:
		plan = gf_maintenance.parallel_full_shard_plan(_full_validation_plan())
		plan_names = tuple(shard.name for shard in plan)
		self.assertEqual(
			plan_names,
			(
				"framework-static",
				"framework-integration",
				"framework-lsp",
				"framework-gut",
			),
		)
		self.assertEqual(
			tuple(
				tuple(shard.name for shard in batch)
				for batch in gf_maintenance.parallel_full_shard_batches(plan, 2)
			),
			(
				("framework-static", "framework-integration"),
				("framework-lsp",),
				("framework-gut",),
			),
		)
		self.assertEqual(
			tuple(
				tuple(shard.name for shard in batch)
				for batch in gf_maintenance.parallel_full_shard_batches(plan, 3)
			),
			(
				("framework-static", "framework-integration", "framework-lsp"),
				("framework-gut",),
			),
		)
		for jobs in range(1, gf_maintenance.MAX_PARALLEL_FULL_JOBS + 1):
			batches = gf_maintenance.parallel_full_shard_batches(plan, jobs)
			batch_names = tuple(
				tuple(shard.name for shard in batch)
				for batch in batches
			)
			flattened_names = tuple(
				name for batch in batch_names for name in batch
			)
			with self.subTest(jobs=jobs):
				self.assertEqual(flattened_names, plan_names)
				self.assertTrue(all(1 <= len(batch) <= jobs for batch in batches))
				self.assertEqual(
					[batch for batch in batch_names if "framework-gut" in batch],
					[("framework-gut",)],
				)
		with self.assertRaisesRegex(ValueError, "must be positive"):
			gf_maintenance.parallel_full_shard_batches(plan, 0)

	def test_parallel_full_fail_fast_marks_only_future_resource_batches(self) -> None:
		plan = [
			_synthetic_parallel_shard_plan("first", ("docs",)),
			_synthetic_parallel_shard_plan(
				"framework-gut",
				("api",),
				("docs", "api"),
			),
			_synthetic_parallel_shard_plan("last", ("ai_api",)),
		]
		validation_plan = _synthetic_full_validation_plan(
			plan,
			dependencies={"api": ("docs",)},
		)
		expected_graphs: dict[str, dict[str, object]] = {}
		frozen_contracts: dict[str, gf_maintenance.ParallelShardCommandContract] = {}
		contract_events: list[tuple[str, str]] = []
		shard_waivers: list[bool] = []

		class ExpectedStop(RuntimeError):
			pass

		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			parallel_root = root / "parallel"
			parallel_root.mkdir()
			captured = gf_maintenance.CapturedWorkspace(
				source_root=root,
				head="a" * 40,
				binary_diff=b"",
				untracked_files=(),
				workspace_fingerprint="b" * 64,
			)

			def materialize(
				_captured: object,
				batch_root: Path,
				batch_plan: list[object],
				**_kwargs: object,
			) -> dict[str, Path]:
				workspaces: dict[str, Path] = {}
				for shard_plan in batch_plan:
					workspace = batch_root / str(shard_plan.name)
					workspace.mkdir()
					workspaces[str(shard_plan.name)] = workspace
				return workspaces

			def make_shard(
				shard_plan: object,
				workspace: Path,
				**_kwargs: object,
			) -> tuple[object, Path]:
				shard_waivers.append(_kwargs["allow_breaking_api"] is True)
				return (
					gf_maintenance.ParallelShard(
						name=str(shard_plan.name),
						command=(str(Path(sys.executable).resolve()), "-V"),
						workspace=workspace,
						timeout_seconds=1.0,
						environment={},
					),
					workspace / "report.json",
				)

			def run_shards(
				shards: list[object],
				**_kwargs: object,
			) -> list[object]:
				for dispatched_shard in shards:
					self.assertIn(str(dispatched_shard.name), frozen_contracts)
					contract_events.append(("dispatch", str(dispatched_shard.name)))
				shard = shards[0]
				exit_code = 1 if shard.name == "framework-gut" else 0
				return [gf_maintenance.ParallelShardResult(
					name=str(shard.name),
					command=tuple(shard.command),
					workspace=shard.workspace,
					exit_code=exit_code,
					process_exit_code=exit_code,
					stdout="",
					stderr="",
					timed_out=False,
					cancelled=False,
					duration_seconds=0.1,
					pid=1,
					started=True,
					process_boundary_quiescent=True,
				)]

			def load_report(
				shard_result: object,
				_report_path: Path,
				expected_checks: list[str],
				*_args: object,
				**kwargs: object,
			) -> tuple[dict[str, object], str]:
				shard_name = str(shard_result.name)
				self.assertIs(
					kwargs["expected_command_contract"],
					frozen_contracts[shard_name],
				)
				contract_events.append(("load", shard_name))
				expected_graphs[str(shard_result.name)] = dict(
					kwargs["expected_check_graph"]
				)
				return ({
					"ok": shard_result.exit_code == 0,
					"results": [{
						"name": expected_checks[0],
						"exit_code": shard_result.exit_code,
						"timed_out": False,
						"cancelled": False,
						"duration_seconds": 0.1,
					}],
				}, "")

			real_freeze_contract = gf_maintenance.freeze_parallel_shard_command_contract

			def freeze_contract(
				expected_checks: list[str],
				**kwargs: object,
			) -> gf_maintenance.ParallelShardCommandContract:
				self.assertIs(
					kwargs["authority_catalog"],
					gf_maintenance._VALIDATION_CATALOG,
				)
				contract = real_freeze_contract(expected_checks, **kwargs)
				shard_name = Path(str(kwargs["workspace"])).name
				frozen_contracts[shard_name] = contract
				contract_events.append(("freeze", shard_name))
				return contract

			with mock.patch.object(
				gf_maintenance,
				"parallel_full_shard_plan",
				return_value=plan,
			), mock.patch.object(
				gf_maintenance._VALIDATION_CATALOG,
				"plan",
				side_effect=AssertionError("parallel execution must not re-plan"),
			), mock.patch.object(
				gf_maintenance,
				"expanded_check_names",
				side_effect=AssertionError("parallel execution must consume its plan"),
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
				return_value={"ok": True},
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
			), mock.patch.object(
				gf_maintenance,
				"materialize_parallel_full_workspaces",
				side_effect=materialize,
			), mock.patch.object(
				gf_maintenance,
				"validation_catalog_for_root",
				side_effect=AssertionError(
					"parallel projection must not construct a second Catalog"
				),
			), mock.patch.object(
				gf_maintenance,
				"make_parallel_full_shard",
				side_effect=make_shard,
			), mock.patch.object(
				gf_maintenance,
				"freeze_parallel_shard_command_contract",
				side_effect=freeze_contract,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				side_effect=run_shards,
			) as run_parallel, mock.patch.object(
				gf_maintenance,
				"load_parallel_shard_report",
				side_effect=load_report,
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value={"fingerprint": "b" * 64},
			), mock.patch.object(
				gf_maintenance,
				"collect_parallel_logs",
				return_value=[],
			), mock.patch.object(
				gf_maintenance,
				"append_unstarted_parallel_shards",
				side_effect=ExpectedStop("captured future batches"),
			) as append_unstarted:
				with self.assertRaises(ExpectedStop):
					gf_maintenance.run_parallel_full_checks(
						captured,
						parallel_root,
						validation_plan=validation_plan,
						validation_catalog=gf_maintenance._VALIDATION_CATALOG,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						jobs=2,
						timeout_seconds=None,
						suite_timeout_seconds=None,
						fail_fast=True,
						allow_breaking_api=True,
						progress_callback=None,
						output_callback=None,
						overall_started=time.perf_counter(),
						suite_deadline=time.perf_counter() + 10.0,
					)

		self.assertEqual(run_parallel.call_count, 2)
		self.assertEqual(shard_waivers, [True, True, True])
		first_dispatch_index = min(
			index
			for index, event in enumerate(contract_events)
			if event[0] == "dispatch"
		)
		for shard_name in ("first", "framework-gut", "last"):
			self.assertLess(
				contract_events.index(("freeze", shard_name)),
				first_dispatch_index,
			)
		for shard_name in ("first", "framework-gut"):
			self.assertLess(
				contract_events.index(("freeze", shard_name)),
				contract_events.index(("dispatch", shard_name)),
			)
			self.assertLess(
				contract_events.index(("dispatch", shard_name)),
				contract_events.index(("load", shard_name)),
			)
		self.assertEqual(
			[shard.name for shard in append_unstarted.call_args.args[0]],
			["last"],
		)
		self.assertEqual(
			expected_graphs["framework-gut"],
			validation_plan.check_graph.describe(["docs", "api"]),
		)

	def test_parallel_full_later_batch_resolution_failure_starts_nothing(
		self,
	) -> None:
		plan = [
			_synthetic_parallel_shard_plan("first", ("diff",)),
			_synthetic_parallel_shard_plan("later", ("godot_import",)),
		]
		validation_plan = _synthetic_full_validation_plan(plan)
		freeze_events: list[tuple[str, ...]] = []
		frozen_contracts: dict[
			str,
			gf_maintenance.ParallelShardCommandContract,
		] = {}
		progress_events: list[tuple[str, str, float | None]] = []
		real_freeze_contract = gf_maintenance.freeze_parallel_shard_command_contract

		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory).resolve()
			parallel_root = root / "parallel"
			tool_root = root / "tools"
			parallel_root.mkdir()
			tool_root.mkdir()
			git_name = "git.exe" if os.name == "nt" else "git"
			git_path = tool_root / git_name
			git_path.write_bytes(b"fixture")
			if os.name != "nt":
				git_path.chmod(0o755)
			captured = gf_maintenance.CapturedWorkspace(
				source_root=root,
				head="a" * 40,
				binary_diff=b"",
				untracked_files=(),
				workspace_fingerprint="b" * 64,
			)

			def materialize(
				_captured: object,
				batch_root: Path,
				batch_plan: list[object],
				**_kwargs: object,
			) -> dict[str, Path]:
				workspaces: dict[str, Path] = {}
				for shard_plan in batch_plan:
					workspace = batch_root / str(shard_plan.name)
					workspace.mkdir()
					workspaces[str(shard_plan.name)] = workspace
				return workspaces

			def make_shard(
				shard_plan: object,
				workspace: Path,
				**_kwargs: object,
			) -> tuple[object, Path]:
				return (
					gf_maintenance.ParallelShard(
						name=str(shard_plan.name),
						command=(str(Path(sys.executable).resolve()), "-V"),
						workspace=workspace,
						timeout_seconds=1.0,
						environment={
							"PATH": str(tool_root),
							"PATHEXT": ".EXE",
							"NoDefaultCurrentDirectoryInExePath": "1",
						},
					),
					workspace / "report.json",
				)

			def freeze_contract(
				expected_checks: list[str],
				**kwargs: object,
			) -> gf_maintenance.ParallelShardCommandContract:
				freeze_events.append(tuple(expected_checks))
				contract = real_freeze_contract(expected_checks, **kwargs)
				frozen_contracts[expected_checks[0]] = contract
				return contract

			with mock.patch.object(
				gf_maintenance,
				"parallel_full_shard_plan",
				return_value=plan,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
			), mock.patch.object(
				gf_maintenance,
				"materialize_parallel_full_workspaces",
				side_effect=materialize,
			), mock.patch.object(
				gf_maintenance,
				"make_parallel_full_shard",
				side_effect=make_shard,
			), mock.patch.object(
				gf_maintenance,
				"freeze_parallel_shard_command_contract",
				side_effect=freeze_contract,
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
				side_effect=AssertionError(
					"The isolation probe must remain behind global admission."
				),
			) as isolation_probe, mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				side_effect=AssertionError(
					"No shard may dispatch before every command identity resolves."
				),
			) as run_parallel:
				with self.assertRaises(gf_maintenance.ExecutableResolutionError):
					gf_maintenance.run_parallel_full_checks(
						captured,
						parallel_root,
						validation_plan=validation_plan,
						validation_catalog=gf_maintenance._VALIDATION_CATALOG,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						jobs=1,
						timeout_seconds=None,
						suite_timeout_seconds=None,
						fail_fast=False,
						allow_breaking_api=False,
						progress_callback=lambda status, name, duration: (
							progress_events.append((status, name, duration))
						),
						output_callback=None,
						overall_started=time.perf_counter(),
						suite_deadline=time.perf_counter() + 10.0,
					)

		self.assertEqual(freeze_events, [("diff",), ("godot_import",)])
		self.assertEqual(
			frozen_contracts["diff"].identities["diff"].effective[0],
			str(git_path.resolve()),
		)
		isolation_probe.assert_not_called()
		run_parallel.assert_not_called()
		self.assertEqual(progress_events, [])

	def test_parallel_workspace_materialization_drains_later_cleanup_debt(
		self,
	) -> None:
		plan = [
			_synthetic_parallel_shard_plan("ordinary", ("docs",)),
			_synthetic_parallel_shard_plan("cleanup-debt", ("api",)),
		]
		second_started = threading.Event()
		first_failed = threading.Event()
		completed: list[str] = []
		ordinary_error = ValueError("fixture ordinary materializer failure")
		debt_error = (
			gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError(
				"fixture materializer cleanup debt"
			)
		)

		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory).resolve()
			captured = gf_maintenance.CapturedWorkspace(
				source_root=root,
				head="a" * 40,
				binary_diff=b"",
				untracked_files=(),
				workspace_fingerprint="b" * 64,
			)

			def materialize(
				_captured: object,
				destination: Path,
				**_kwargs: object,
			) -> Path:
				if destination.name == "s0":
					if not second_started.wait(timeout=2.0):
						raise RuntimeError(
							"fixture sibling materializer did not start"
						)
					completed.append("ordinary")
					first_failed.set()
					raise ordinary_error
				second_started.set()
				if not first_failed.wait(timeout=2.0):
					raise RuntimeError(
						"fixture first materializer did not fail"
					)
				completed.append("cleanup-debt")
				raise debt_error

			with mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"materialize_workspace",
				side_effect=materialize,
			) as materializer, self.assertRaises(
				gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError
			) as raised:
				gf_maintenance.materialize_parallel_full_workspaces(
					captured,
					root / "parallel",
					plan,
					git_process=_SHARED_PROCESS_AUTHORITY.git,
					deadline=time.perf_counter() + 5.0,
				)

		self.assertIs(raised.exception, debt_error)
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertEqual(materializer.call_count, 2)
		self.assertEqual(completed, ["ordinary", "cleanup-debt"])
		self.assertIn(
			"Additional parallel workspace materializer failure (ordinary): ValueError",
			"\n".join(getattr(raised.exception, "__notes__", ())),
		)

	def test_parallel_workspace_submission_failure_still_drains_cleanup_debt(
		self,
	) -> None:
		plan = [
			_synthetic_parallel_shard_plan("launched", ("docs",)),
			_synthetic_parallel_shard_plan("submit-fails", ("api",)),
		]
		submission_failed = threading.Event()
		debt_error = (
			gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError(
				"fixture launched materializer cleanup debt"
			)
		)
		submit_error = RuntimeError("fixture second materializer submit failure")
		real_submit = concurrent.futures.ThreadPoolExecutor.submit
		submit_count = 0

		def fail_second_submit(
			executor: concurrent.futures.ThreadPoolExecutor,
			function: object,
			*args: object,
			**kwargs: object,
		) -> concurrent.futures.Future[object]:
			nonlocal submit_count
			submit_count += 1
			if submit_count == 2:
				submission_failed.set()
				raise submit_error
			return real_submit(executor, function, *args, **kwargs)

		def materialize(*_args: object, **_kwargs: object) -> Path:
			if not submission_failed.wait(timeout=2.0):
				raise RuntimeError("fixture submission failure was not published")
			raise debt_error

		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory).resolve()
			captured = gf_maintenance.CapturedWorkspace(
				source_root=root,
				head="a" * 40,
				binary_diff=b"",
				untracked_files=(),
				workspace_fingerprint="b" * 64,
			)
			with mock.patch.object(
				concurrent.futures.ThreadPoolExecutor,
				"submit",
				new=fail_second_submit,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"materialize_workspace",
				side_effect=materialize,
			) as materializer, self.assertRaises(
				gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError
			) as raised:
				gf_maintenance.materialize_parallel_full_workspaces(
					captured,
					root / "parallel",
					plan,
					git_process=_SHARED_PROCESS_AUTHORITY.git,
					deadline=time.perf_counter() + 5.0,
				)

		self.assertIs(raised.exception, debt_error)
		self.assertEqual(materializer.call_count, 1)
		self.assertEqual(submit_count, 2)
		self.assertIn(
			"Additional parallel workspace materializer failure "
			"(submit-fails:submit): RuntimeError",
			"\n".join(getattr(raised.exception, "__notes__", ())),
		)

	def test_parallel_full_plan_owns_full_check_set_exactly_once(self) -> None:
		plan = gf_maintenance.parallel_full_shard_plan(_full_validation_plan())
		self.assertEqual(
			tuple((shard.name, shard.checks) for shard in plan),
			(
				(
					"framework-static",
					(
						"api",
						"ai_api",
						"ai_developer_kit",
						"docs",
						"changelog_policy",
						"public_docs_boundary",
						"public_api_boundary",
						"resource_boundary",
						"content_package_boundary",
						"asset_lifecycle_boundary",
						"project_profile_artifacts",
						"package_boundary",
						"package_closure_audit",
						"package_source_boundary",
						"package_external_command_audit",
						"core_only_smoke",
						"package_focused_gut_mapping",
						"module_descriptor_tests",
						"mkdocs",
						"api_since_touched",
						"repository_policy",
						"credential_gate",
						"credential_gate_tests",
						"codeql_suppression_policy",
						"codeql_suppression_policy_tests",
						"diagnostic_policy",
						"diagnostic_policy_tests",
						"gdscript_readability",
						"gdscript_readability_tests",
						"gdscript_list_layout_tests",
						"gdscript_expression_layout_tests",
						"gdscript_layout_integrity_tests",
						"path_hygiene",
						"maintenance_self_test",
						"maintenance_execution_tests",
						"maintenance_generator_tests",
						"maintenance_test_evidence_tests",
						"dependency_boundary",
						"diff",
					),
				),
				(
					"framework-integration",
					(
						"gf_testing_acceptance",
						"code_quality_native_acceptance",
						"project_profile_native_acceptance",
						"ai_developer_adapter_acceptance",
						"core_plugin_bootstrap_smoke",
						"scene_placement_editor_smoke",
						"config_workbench_editor_smoke",
						"project_bootstrap_editor_smoke",
					),
				),
				("framework-lsp", ("gdscript_lsp_diagnostics",)),
				(
					"framework-gut",
					("gut_lifecycle_smoke", "gut", "gdscript_warnings"),
				),
			),
		)
		owned_checks = [check for shard in plan for check in shard.checks]
		self.assertEqual(set(owned_checks), set(gf_maintenance.FULL_CHECKS))
		self.assertEqual(len(owned_checks), len(set(owned_checks)))
		for shard in plan:
			with self.subTest(shard=shard.name):
				self.assertTrue(set(shard.checks).issubset(
					gf_maintenance.CHECK_SUITES[shard.name]
				))
		self.assertEqual(
			next(
				shard.name
				for shard in plan
				if "gdscript_lsp_diagnostics" in shard.checks
			),
			"framework-lsp",
		)

	def test_windows_path_budget_counts_utf16_code_units(self) -> None:
		path = r"D:\😀😀😀\gfs-xxxxxxxx"
		self.assertEqual(len(path), 19)
		self.assertEqual(gf_maintenance.windows_utf16_path_code_units(path), 22)

	def test_open_file_identity_rejects_missing_device_and_inode(self) -> None:
		missing_identity = os.stat_result(
			(0o100600, 0, 0, 1, 0, 0, 7, 0, 0, 0)
		)
		self.assertFalse(
			gf_maintenance.same_open_file_identity(
				missing_identity,
				missing_identity,
			)
		)

	@unittest.skipUnless(os.name == "nt", "Windows extended-path behavior")
	def test_parallel_failure_log_copy_supports_long_destination_leaf(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			workspace_root = fixture_root / "workspace"
			source_root = workspace_root / "ai_analysis" / "godot_logs"
			destination_containment_root = fixture_root / "destination"
			destination_root = (
				destination_containment_root
				/ ("session-" + "x" * 96)
				/ "framework-static"
			)
			source_root.mkdir(parents=True)
			destination_root.mkdir(parents=True)
			entry_name = (
				"framework_static_" + "x" * 96 + "_failure_evidence.log"
			)
			payload = b"retained failure evidence"
			(source_root / entry_name).write_bytes(payload)
			destination_path = destination_root / entry_name
			self.assertGreaterEqual(
				gf_maintenance.windows_utf16_path_code_units(destination_path),
				260,
			)
			extended_destination = "\\\\?\\" + str(destination_path)
			try:
				gf_maintenance.copy_parallel_log_tree(
					source_root,
					destination_root,
					containment_root=workspace_root,
					destination_containment_root=destination_containment_root,
					expected_destination_identity=destination_root.lstat(),
					expected_destination_containment_identity=(
						destination_containment_root.lstat()
					),
				)

				file_descriptor = os.open(extended_destination, os.O_RDONLY)
				try:
					self.assertEqual(os.read(file_descriptor, len(payload) + 1), payload)
				finally:
					os.close(file_descriptor)
			finally:
				if os.path.lexists(extended_destination):
					os.unlink(extended_destination)

	@unittest.skipUnless(os.name == "nt", "Windows extended-path behavior")
	def test_parallel_log_copy_binds_long_destination_directories(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			source = root / "source"
			destination = root / ("parallel-" + "x" * 106) / "framework-integration"
			subtree = Path("run-" + "1" * 32) / ("config-workbench-smoke-" + "2" * 64)
			(source / subtree).mkdir(parents=True)
			destination.mkdir(parents=True)
			payload = b"nested failure evidence"
			(source / subtree / "worker.log").write_bytes(payload)
			target = destination / subtree
			self.assertGreaterEqual(gf_maintenance.windows_utf16_path_code_units(target), 260)
			extended = Path(gf_maintenance.extended_length_syscall_path(target))
			try:
				gf_maintenance.copy_parallel_log_tree(
					source, destination, containment_root=root, destination_containment_root=root,
				)
				self.assertEqual((extended / "worker.log").read_bytes(), payload)
			finally:
				(extended / "worker.log").unlink(missing_ok=True)
				if extended.exists():
					extended.rmdir()
				if extended.parent.exists():
					extended.parent.rmdir()

	@unittest.skipUnless(os.name == "nt", "Windows extended-path behavior")
	def test_parallel_failure_log_copy_supports_long_source_leaf(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			fixture_root = Path(temporary_directory)
			workspace_root = fixture_root / "workspace"
			source_root = workspace_root / ("source-" + "x" * 104)
			destination_containment_root = fixture_root / "destination"
			destination_root = destination_containment_root / "framework-static"
			source_root.mkdir(parents=True)
			destination_root.mkdir(parents=True)
			entry_name = (
				"framework_static_" + "x" * 96 + "_failure_evidence.log"
			)
			payload = b"retained failure evidence"
			source_path = source_root / entry_name
			self.assertGreaterEqual(
				gf_maintenance.windows_utf16_path_code_units(source_path),
				260,
			)
			extended_source = "\\\\?\\" + str(source_path)
			file_descriptor = os.open(
				extended_source,
				os.O_CREAT | os.O_EXCL | os.O_WRONLY | getattr(os, "O_BINARY", 0),
				0o600,
			)
			with os.fdopen(file_descriptor, "wb") as source_file:
				source_file.write(payload)
			try:
				gf_maintenance.copy_parallel_log_tree(
					source_root,
					destination_root,
					containment_root=workspace_root,
					destination_containment_root=destination_containment_root,
					expected_destination_identity=destination_root.lstat(),
					expected_destination_containment_identity=(
						destination_containment_root.lstat()
					),
				)

				self.assertEqual((destination_root / entry_name).read_bytes(), payload)
			finally:
				if os.path.lexists(extended_source):
					os.unlink(extended_source)

	def test_core_plugin_smoke_retains_process_cleanup_debt_and_cleans_quiet_runs(self) -> None:
		for quiet in (False, True):
			with self.subTest(quiet=quiet), tempfile.TemporaryDirectory() as temporary_directory:
				parent = Path(temporary_directory)
				owned_roots: list[Path] = []
				original_mkdtemp = tempfile.mkdtemp
				boundary_error = gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError(
					"synthetic unproved bootstrap process boundary",
				)

				def prepare(project_root: Path, _scenario_name: str) -> None:
					project_root.mkdir(parents=True)
					(project_root / "evidence.txt").write_text("retained", encoding="utf-8")
					owned_roots.append(project_root.parent.parent)

				def command(
					_project_root: Path, log_path: Path, scenario_name: str, **_kwargs: object,
				) -> list[str]:
					return [sys.executable, str(log_path), scenario_name]

				def run(command: list[str], **_kwargs: object) -> subprocess.CompletedProcess[str]:
					if not quiet:
						raise boundary_error
					log_path = Path(command[1])
					scenario_name = command[2]
					log_text = ""
					if scenario_name == "partial_standard_manifest_missing_targets":
						log_text = "[GFPlugin][plugin.invalid_standard_contribution_manifest] state=degraded"
					elif scenario_name == "partial_standard_manifest_invalid":
						log_text = "[GFPlugin][plugin.invalid_standard_contribution_manifest] state=invalid"
					elif scenario_name == "refresh_request_burst":
						log_text = (
							"GF_CORE_PLUGIN_REFRESH_RESULT "
							+ json.dumps(CorePluginBootstrapSmokeTests._refresh_result_payload())
							+ "\n[GF Framework] 已刷新 GF 编辑器贡献记录（generation=100）。"
						)
					elif scenario_name == "resource_preview_translation":
						log_text = "GF_RESOURCE_PREVIEW_TRANSLATION_EDITOR_SMOKE_OK"
					log_path.write_text(log_text, encoding="utf-8")
					return subprocess.CompletedProcess(command, 0, stdout="", stderr="")

				with mock.patch.object(
					gf_maintenance.tempfile, "mkdtemp",
					side_effect=lambda **kwargs: original_mkdtemp(**{**kwargs, "dir": parent}),
				), mock.patch.object(
					gf_maintenance, "prepare_core_plugin_bootstrap_smoke_project", side_effect=prepare,
				), mock.patch.object(
					gf_maintenance, "make_core_plugin_bootstrap_smoke_command", side_effect=command,
				), mock.patch.object(
					gf_maintenance, "_run_maintenance_subprocess_with_frozen_environment", side_effect=run,
				) as process:
					if quiet:
						payload = gf_maintenance.core_plugin_bootstrap_smoke()
						self.assertTrue(payload["ok"], payload["issues"])
						self.assertEqual(process.call_count, payload["scenario_count"])
						self.assertTrue(owned_roots)
						self.assertTrue(all(not root.exists() for root in owned_roots))
					else:
						with self.assertRaises(type(boundary_error)) as raised:
							gf_maintenance.core_plugin_bootstrap_smoke()
						self.assertIs(raised.exception, boundary_error)
						self.assertEqual(process.call_count, 1)
						self.assertEqual(len(owned_roots), 1)
						self.assertEqual(
							(owned_roots[0] / "kernel_only/project/evidence.txt").read_text(encoding="utf-8"),
							"retained",
						)

	def test_process_boundary_temp_retains_root_until_body_proves_quiescence(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			parent = Path(temporary_directory)
			retained: Path | None = None
			with self.assertRaises(
				gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError,
			) as raised:
				with gf_maintenance.strict_process_boundary_temporary_directory(
					prefix="gf-process-boundary-fixture-",
					directory=parent,
				) as owned_root:
					retained = owned_root
					(owned_root / "must-retain.txt").write_text("retained", encoding="utf-8")
					raise gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError(
						"synthetic unproved process boundary",
						preserved_paths=(owned_root,),
					)
			self.assertIsNotNone(retained)
			assert retained is not None
			self.assertTrue(gf_maintenance.exception_has_cleanup_debt(raised.exception))
			self.assertIn(
				"Retained temporary root because process-boundary cleanup ownership was not proven",
				"\n".join(getattr(raised.exception, "__notes__", ())),
			)
			self.assertEqual(
				(retained / "must-retain.txt").read_text(encoding="utf-8"),
				"retained",
			)

	def test_retention_diagnostics_do_not_replace_hostile_primary_error(self) -> None:
		class HostileBoundaryError(
			gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError
		):
			def add_note(self, _note: str) -> None:
				raise SystemExit("fixture hostile add_note")

		with tempfile.TemporaryDirectory() as temporary_directory:
			owned_root = Path(temporary_directory) / "owned"
			owned_root.mkdir()
			primary = HostileBoundaryError(
				"synthetic unproved process boundary",
				preserved_paths=(owned_root,),
			)
			with mock.patch.object(
				gf_maintenance.tempfile,
				"mkdtemp",
				return_value=str(owned_root),
			):
				with self.assertRaises(HostileBoundaryError) as raised:
					with gf_maintenance.strict_process_boundary_temporary_directory(
						prefix="gf-process-boundary-fixture-",
					) as retained:
						(retained / "must-retain.txt").write_text(
							"retained",
							encoding="utf-8",
						)
						raise primary

			self.assertIs(raised.exception, primary)
			self.assertEqual(
				(owned_root / "must-retain.txt").read_text(encoding="utf-8"),
				"retained",
			)

	def test_cleanup_debt_classifier_has_one_shared_authority(self) -> None:
		self.assertIs(
			gf_maintenance.exception_has_cleanup_debt,
			gf_process_supervisor.exception_has_cleanup_debt,
		)

	def test_maintenance_subprocess_requires_positive_process_boundary_proof(self) -> None:
		unproved = gf_maintenance.gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=101,
			process_boundary_quiescent=False,
		)
		with mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=unproved,
		):
			with self.assertRaisesRegex(
				gf_maintenance.WorkspaceSnapshotError,
				"process-boundary cleanup was not proven",
			):
				gf_maintenance.run_maintenance_subprocess(
					[sys.executable, "-c", "pass"],
					timeout_seconds=1.0,
					process_environment=_SHARED_PROCESS_AUTHORITY.environment,
				)

	def test_maintenance_subprocess_reuses_one_frozen_environment(self) -> None:
		declared_command = [sys.executable, "-c", "pass"]
		frozen_environment = {
			"PATH": "frozen-subprocess-path",
			"FROZEN_MARKER": "captured",
		}
		quiet_result = gf_maintenance.gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=101,
			process_boundary_quiescent=True,
		)
		with patched_environment(
			{"PATH": "ambient-path", "AMBIENT_ONLY": "must-not-leak"},
			clear=True,
		), mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			return_value=gf_maintenance.CommandIdentity(
				declared=tuple(declared_command),
				effective=tuple(declared_command),
			),
		) as resolver, mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=quiet_result,
		) as supervisor:
			completed = gf_maintenance.run_maintenance_subprocess(
				declared_command,
				timeout_seconds=1.0,
				process_environment=_frozen_process_environment(frozen_environment),
			)

		resolver_environment = resolver.call_args.kwargs["environment"]
		dispatch_environment = supervisor.call_args.kwargs["environment"]
		self.assertIs(resolver_environment, dispatch_environment)
		self.assertIsNot(resolver_environment, frozen_environment)
		self.assertEqual(resolver_environment["PATH"], "frozen-subprocess-path")
		self.assertEqual(resolver_environment["FROZEN_MARKER"], "captured")
		self.assertNotIn("AMBIENT_ONLY", resolver_environment)
		self.assertEqual(frozen_environment["PATH"], "frozen-subprocess-path")
		self.assertEqual(resolver.call_args.kwargs["cwd"], gf_maintenance.ROOT)
		self.assertEqual(supervisor.call_args.kwargs["cwd"], gf_maintenance.ROOT)
		self.assertEqual(completed.returncode, 0)

	def test_maintenance_subprocess_scrubs_default_observation_authority(self) -> None:
		declared_command = [sys.executable, "-c", "pass"]
		nonce_name = gf_maintenance.GUT_SHARD_OBSERVATION_NONCE_ENVIRONMENT
		path_name = gf_maintenance.GUT_SHARD_OBSERVATION_PATH_ENVIRONMENT
		ambient_environment = {
			"PATH": "ambient-path",
			nonce_name: "canonical-stale-nonce",
			"gF_gUt_ShArD_oBsErVaTiOn_NoNcE": "mixed-stale-nonce",
			path_name: "canonical-stale-path",
			"gF_gUt_ShArD_oBsErVaTiOn_PaTh": "mixed-stale-path",
		}
		ambient_snapshot = dict(ambient_environment)
		real_remover = gf_executable_resolution.remove_owned_environment_value
		quiet_result = gf_process_supervisor.SupervisedProcessResult(
			return_code=0,
			stdout="",
			stderr="",
			timed_out=False,
			duration_seconds=0.1,
			pid=101,
			process_boundary_quiescent=True,
		)

		def remove_as_windows(
			environment: dict[str, str],
			name: str,
			*,
			platform_name: str | None = None,
		) -> None:
			real_remover(environment, name, platform_name="nt")

		with mock.patch.object(
			gf_maintenance.os,
			"environ",
			ambient_environment,
		), mock.patch.object(
			gf_maintenance,
			"remove_owned_environment_value",
			side_effect=remove_as_windows,
		), mock.patch.object(
			gf_maintenance,
			"resolve_command_identity",
			return_value=gf_maintenance.CommandIdentity(
				declared=tuple(declared_command),
				effective=tuple(declared_command),
			),
		) as resolver, mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=quiet_result,
		) as supervisor:
			process_environment = _frozen_process_environment(
				gf_maintenance.capture_maintenance_process_environment()
			)
			completed = gf_maintenance.run_maintenance_subprocess(
				declared_command,
				timeout_seconds=1.0,
				process_environment=process_environment,
			)

		resolver_environment = resolver.call_args.kwargs["environment"]
		self.assertIs(
			resolver_environment,
			supervisor.call_args.kwargs["environment"],
		)
		for scrubbed_name in (nonce_name, path_name):
			self.assertFalse(any(
				name.casefold() == scrubbed_name.casefold()
				for name in resolver_environment
			))
		self.assertEqual(ambient_environment, ambient_snapshot)
		self.assertEqual(completed.returncode, 0)

	def test_maintenance_subprocess_restores_proven_no_child_start_errors(self) -> None:
		for original_error in (
			FileNotFoundError("fixture missing executable"),
			PermissionError("fixture executable denied"),
		):
			with self.subTest(error=type(original_error).__name__), mock.patch.object(
				gf_maintenance,
				"run_supervised_process",
				side_effect=(
					gf_maintenance.gf_process_supervisor.SupervisedProcessStartError(
						original_error
					)
				),
			):
				with self.assertRaises(type(original_error)) as raised:
					gf_maintenance.run_maintenance_subprocess(
						[sys.executable, "-c", "pass"],
						timeout_seconds=1.0,
						process_environment=_SHARED_PROCESS_AUTHORITY.environment,
					)
			self.assertIs(raised.exception, original_error)

	def test_maintenance_subprocess_rejects_unproved_raw_os_errors(self) -> None:
		for original_error in (
			FileNotFoundError("fixture unproved missing executable"),
			PermissionError("fixture unproved executable denial"),
			OSError("fixture partial-start cleanup debt"),
			RuntimeError("fixture runtime cleanup debt"),
		):
			with self.subTest(error=type(original_error).__name__), mock.patch.object(
				gf_maintenance,
				"run_supervised_process",
				side_effect=original_error,
			):
				with self.assertRaises(
					gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError,
				) as raised:
					gf_maintenance.run_maintenance_subprocess(
						[sys.executable, "-c", "pass"],
						timeout_seconds=1.0,
						process_environment=_SHARED_PROCESS_AUTHORITY.environment,
					)
			self.assertIs(raised.exception.__cause__, original_error)

	def test_workspace_snapshot_keeps_only_the_current_live_identity(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			path = Path(temporary_directory) / "value.txt"
			path.write_text("a", encoding="utf-8")
			snapshot = gf_workspace_snapshot.WorkspaceSnapshot(Path(temporary_directory))
			self.assertEqual(snapshot.read_utf8_text_strict(path), "a")
			path.write_text("longer", encoding="utf-8")
			self.assertEqual(snapshot.read_utf8_text_strict(path), "longer")
			self.assertEqual(snapshot.stats()["text_entry_count"], 1)

	def test_read_only_suite_rejects_ending_workspace_drift(self) -> None:
		initial = {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "a" * 64,
		}
		ending = {**initial, "dirty": True, "fingerprint": "b" * 64}
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=[initial, ending],
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=lambda: {"ok": True}
			),
		):
			result = gf_maintenance.run_checks(checks=["docs"], jobs=1)
		self.assertFalse(result["ok"])
		self.assertIn(
			"workspace_snapshot_integrity",
			[item["name"] for item in result["results"]],
		)

	def test_plugin_cfg_uses_the_shared_containment_policy(self) -> None:
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			addon_root = root / "addons/gf"
			addon_root.mkdir(parents=True)
			(addon_root / "plugin.cfg").write_text(
				'[plugin]\nname="GF"\nscript="plugin.gd"\n',
				encoding="utf-8",
			)
			(addon_root / "plugin.gd").write_text("@tool\nextends EditorPlugin\n", encoding="utf-8")
			with mock.patch.object(gf_maintenance, "ROOT", root), mock.patch.object(
				gf_maintenance.gf_path_security,
				"path_is_inside",
				return_value=False,
			) as containment:
				report = gf_maintenance.audit_plugin_cfg()
			self.assertFalse(report["script_inside_addon"])
			containment.assert_called_once_with(addon_root, addon_root / "plugin.gd")


class ValidationShadowIntegrationTests(unittest.TestCase):
	def _workspace_state(self) -> dict[str, object]:
		return {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "a" * 64,
		}

	def _inventory(self) -> dict[str, object]:
		return {
			"schema_version": 1,
			"discovery_contract_version": 2,
			"root": "tests/gf_core",
			"capture_complete": True,
			"entry_count": 4,
			"file_count": 2,
			"method_count": 3,
			"source_bytes": 128,
			"source_manifest_sha256": "b" * 64,
			"test_list_sha256": "c" * 64,
			"inventory_sha256": "d" * 64,
			"files": [],
		}

	def test_default_check_execution_does_not_collect_shadow_inventory(self) -> None:
		workspace_state = self._workspace_state()
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value=workspace_state,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=lambda: {"ok": True}
			),
		), mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
		) as inventory:
			result = gf_maintenance.run_checks(checks=["docs"], jobs=1)
		self.assertTrue(result["ok"])
		self.assertNotIn("validation_shadow", result)
		inventory.assert_not_called()

	def test_shadow_observes_one_real_execution_but_never_reuses_it(self) -> None:
		workspace_state = self._workspace_state()
		runner = mock.Mock(return_value={"ok": True})
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value=workspace_state,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(docs=runner),
		), mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		):
			result = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				validation_shadow=True,
			)
		self.assertTrue(result["ok"])
		runner.assert_called_once_with()
		shadow = result["validation_shadow"]
		self.assertTrue(shadow["report_ok"])
		self.assertFalse(shadow["authoritative"])
		self.assertFalse(shadow["scheduling_effect"])
		self.assertFalse(shadow["reuse_permitted"])
		self.assertEqual(shadow["executed_action_count"], 1)
		self.assertEqual(shadow["execution_observation_count"], 1)
		self.assertEqual(shadow["reused_count"], 0)
		action = shadow["actions"][0]
		self.assertFalse(action["policy"]["declared"])
		material = action["shadow_evidence"]["action_key_material"]
		self.assertFalse(material["input_complete"])
		self.assertIn(
			"inventory_not_bound_to_immutable_snapshot",
			material["unknown_reasons"],
		)
		decision = action["shadow_evidence"]["acceptance_decision"]
		self.assertEqual(decision["decision"], "execute")
		self.assertEqual(decision["acceptance"], "shadow_only")
		self.assertFalse(decision["structurally_reusable_candidate"])

	def test_shadow_inventory_failure_does_not_change_suite_result(self) -> None:
		workspace_state = self._workspace_state()
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value=workspace_state,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=lambda: {"ok": True}
			),
		), mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			side_effect=RuntimeError("injected inventory failure"),
		):
			result = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				validation_shadow=True,
			)
		self.assertTrue(result["ok"])
		self.assertEqual(len(result["results"]), 1)
		shadow = result["validation_shadow"]
		self.assertFalse(shadow["report_ok"])
		self.assertEqual(
			frozenset(shadow),
			gf_maintenance.VALIDATION_SHADOW_REPORT_FIELDS,
		)
		self.assertEqual(shadow["fallback_decision"], "execute")
		self.assertEqual(shadow["reused_count"], 0)
		self.assertEqual(shadow["errors"], ["shadow_internal_error"])
		self.assertIsNone(shadow["test_inventory"])
		self.assertEqual(len(shadow["report_fingerprint"]), 64)

	def test_shadow_success_and_failure_use_the_same_exact_envelope(self) -> None:
		workspace_state = self._workspace_state()
		data = {
			"ok": True,
			"suite": "quick",
			"checks": ["docs"],
			"results": [],
		}
		with mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		):
			gf_maintenance.attach_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
			)
		success = data["validation_shadow"]
		failure = gf_maintenance.make_validation_shadow_failure_report(
			data,
			"inventory_capture_failed",
		)
		self.assertEqual(frozenset(success), frozenset(failure))
		self.assertEqual(
			frozenset(success),
			gf_maintenance.VALIDATION_SHADOW_REPORT_FIELDS,
		)

	def test_shadow_private_deadline_covers_post_inventory_report_work(self) -> None:
		workspace_state = self._workspace_state()
		data = {
			"ok": True,
			"suite": "quick",
			"checks": ["docs"],
			"results": [],
		}
		with mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		), mock.patch.object(
			gf_maintenance.time,
			"monotonic",
			side_effect=[0.0, 2.0],
		):
			with self.assertRaisesRegex(
				gf_maintenance.ValidationShadowDeadlineError,
				"deadline",
			):
				gf_maintenance.make_validation_shadow_report(
					data,
					workspace_state,
					validation_catalog=gf_maintenance._VALIDATION_CATALOG,
					shadow_deadline_seconds=1.0,
				)

	def test_advisory_deadline_translates_and_caps_the_suite_clock(self) -> None:
		with mock.patch.object(
			gf_maintenance.time,
			"monotonic",
			return_value=1_000.0,
		), mock.patch.object(
			gf_maintenance.time,
			"perf_counter",
			return_value=100.0,
		):
			self.assertEqual(
				gf_maintenance.advisory_collection_deadline(15.0, 104.0),
				1_004.0,
			)
			self.assertEqual(
				gf_maintenance.advisory_collection_deadline(15.0, None),
				1_015.0,
			)

	def test_shadow_attachment_uses_the_suite_capped_deadline(self) -> None:
		data = {"checks": ["docs"]}
		workspace_state = self._workspace_state()
		with mock.patch.object(
			gf_maintenance,
			"advisory_collection_deadline",
			return_value=123.0,
		) as deadline, mock.patch.object(
			gf_maintenance,
			"make_validation_shadow_report",
			return_value={"report_ok": True},
		) as make_report:
			gf_maintenance.attach_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				suite_deadline=50.0,
			)
		deadline.assert_called_once_with(
			gf_maintenance.VALIDATION_SHADOW_COLLECTION_TIMEOUT_SECONDS,
			50.0,
		)
		self.assertEqual(make_report.call_args.kwargs["shadow_deadline_seconds"], 123.0)

	def test_exhausted_suite_budget_makes_shadow_fail_closed_immediately(self) -> None:
		data = {"checks": ["docs"]}
		with mock.patch.object(
			gf_maintenance,
			"advisory_collection_deadline",
			return_value=10.0,
		), mock.patch.object(
			gf_maintenance.time,
			"monotonic",
			return_value=10.0,
		), mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
		) as inventory:
			gf_maintenance.attach_validation_shadow_report(
				data,
				self._workspace_state(),
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				suite_deadline=1.0,
			)
		self.assertEqual(data["validation_shadow"]["errors"], ["shadow_deadline_exceeded"])
		inventory.assert_not_called()

	def test_ordinary_dependency_pass_does_not_change_shadow_action_key(self) -> None:
		workspace_state = self._workspace_state()

		def report(dependency_fingerprint: str) -> dict[str, object]:
			data = {
				"ok": True,
				"suite": "quick",
				"checks": ["docs"],
				"results": [{
					"name": "docs",
					"command": ["python", "check.py"],
					"execution": "in_process",
					"exit_code": 0,
					"timed_out": False,
					"cancelled": False,
					"duration_seconds": 0.1,
					"dependency_fingerprints": {"api": dependency_fingerprint},
					"result_fingerprint": "e" * 64,
				}],
			}
			with mock.patch.object(
				gf_maintenance.gf_validation_test_inventory,
				"collect_test_inventory",
				return_value=self._inventory(),
			):
				return gf_maintenance.make_validation_shadow_report(
					data,
					workspace_state,
					validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				)

		first = report("1" * 64)
		second = report("2" * 64)
		first_evidence = first["actions"][0]["shadow_evidence"]
		second_evidence = second["actions"][0]["shadow_evidence"]
		self.assertEqual(first_evidence["action_key"], second_evidence["action_key"])
		self.assertEqual(
			first_evidence["action_key_material"]["dependency_artifacts"],
			{},
		)

	def test_unstarted_deferred_subprocess_is_not_labeled_in_process(self) -> None:
		workspace_state = self._workspace_state()
		data = {
			"ok": False,
			"suite": "release",
			"checks": ["release_metadata"],
			"results": [],
		}
		with mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		):
			report = gf_maintenance.make_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
			)

		command = report["actions"][0]["shadow_evidence"]["action_key_material"][
			"command"
		]
		self.assertEqual(
			command,
			[
				gf_maintenance.DEFERRED_COMMAND_SENTINEL,
				"subprocess",
				"release_metadata",
			],
		)

	def test_empty_observed_command_fails_shadow_closed(self) -> None:
		workspace_state = self._workspace_state()
		data = {
			"ok": False,
			"suite": "release",
			"checks": ["release_metadata"],
			"results": [{
				"name": "release_metadata",
				"command": [],
				"execution": "subprocess",
				"exit_code": 1,
				"timed_out": False,
				"cancelled": False,
				"duration_seconds": 0.0,
				"result_fingerprint": "e" * 64,
			}],
		}
		with mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		), self.assertRaises(ValueError):
			gf_maintenance.make_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
			)

	def test_shadow_failure_never_stringifies_untrusted_exception(self) -> None:
		class HostileError(RuntimeError):
			def __str__(self) -> str:
				raise AssertionError("exception text must not be observed")

		workspace_state = self._workspace_state()
		data = {"suite": "quick", "checks": ["docs"], "results": []}
		with mock.patch.object(
			gf_maintenance,
			"make_validation_shadow_report",
			side_effect=HostileError(),
		):
			gf_maintenance.attach_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
			)
		shadow = data["validation_shadow"]
		self.assertEqual(shadow["errors"], ["shadow_internal_error"])
		json.dumps(shadow, allow_nan=False)

	def test_shadow_attachment_preserves_cleanup_debt_identity(self) -> None:
		debt = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture shadow cleanup debt",
			pid=123,
			process_tree_empty=False,
		)
		workspace_state = self._workspace_state()
		data = {"suite": "quick", "checks": ["docs"], "results": []}
		with mock.patch.object(
			gf_maintenance,
			"make_validation_shadow_report",
			side_effect=debt,
		):
			with self.assertRaises(
				gf_process_supervisor.SupervisedProcessCleanupError
			) as raised:
				gf_maintenance.attach_validation_shadow_report(
					data,
					workspace_state,
					validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				)

		self.assertIs(raised.exception, debt)
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertFalse(raised.exception.process_boundary_quiescent)
		self.assertNotIn("validation_shadow", data)

	def test_initial_workspace_failure_gets_exact_zero_io_shadow_envelope(self) -> None:
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=gf_maintenance.gf_maintenance_check_graph.WorkspaceFingerprintSetupError(
				"fixture failure"
			),
		), mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
		) as inventory:
			result = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				validation_shadow=True,
			)
		self.assertFalse(result["ok"])
		shadow = result["validation_shadow"]
		self.assertEqual(shadow["errors"], ["workspace_fingerprint_setup_failed"])
		self.assertEqual(shadow["execution_observation_count"], 0)
		self.assertIsNone(shadow["test_inventory"])
		inventory.assert_not_called()

	def test_initial_workspace_process_control_exception_propagates(self) -> None:
		for error in (
			KeyboardInterrupt("fixture interrupt"),
			SystemExit(7),
			GeneratorExit("fixture generator exit"),
		):
			with self.subTest(error=type(error).__name__), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				side_effect=error,
			):
				with self.assertRaises(type(error)) as raised:
					gf_maintenance.run_checks(
						checks=["docs"],
						jobs=1,
						validation_shadow=True,
					)
			self.assertIs(raised.exception, error)

	def test_shadow_attaches_only_after_workspace_revalidation_and_result_freeze(self) -> None:
		workspace_state = self._workspace_state()
		events: list[str] = []

		def fingerprint(*_args: object, **_kwargs: object) -> dict[str, object]:
			events.append("workspace_fingerprint")
			return workspace_state

		def attach(
			data: dict[str, object],
			state: dict[str, object],
			**_kwargs: object,
		) -> None:
			events.append("validation_shadow")
			self.assertIs(state, workspace_state)
			self.assertEqual(data["workspace"], workspace_state)
			self.assertIn("workspace_snapshot", data)
			self.assertIn("duration_seconds", data)
			data["validation_shadow"] = {"report_ok": True}

		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=fingerprint,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=lambda: {"ok": True}
			),
		), mock.patch.object(
			gf_maintenance,
			"attach_validation_shadow_report",
			side_effect=attach,
		):
			result = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				validation_shadow=True,
			)

		self.assertTrue(result["ok"])
		self.assertEqual(
			events,
			[
				"workspace_fingerprint",
				"workspace_fingerprint",
				"validation_shadow",
			],
		)

	def test_shadow_does_not_invent_evidence_for_blocked_action(self) -> None:
		workspace_state = self._workspace_state()
		data = {
			"ok": False,
			"suite": "quick",
			"checks": ["gut"],
			"results": [{
				"name": "gut",
				"command": ["godot"],
				"execution": "blocked",
				"exit_code": 125,
				"timed_out": False,
				"cancelled": False,
				"duration_seconds": 0.0,
				"dependency_fingerprints": {},
			}],
		}
		with mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		):
			gf_maintenance.attach_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
			)
		shadow = data["validation_shadow"]
		self.assertEqual(shadow["executed_action_count"], 0)
		self.assertEqual(shadow["non_execution_action_count"], 1)
		self.assertEqual(
			shadow["actions"][0]["shadow_evidence"]["evidence"],
			[],
		)
		decision = shadow["actions"][0]["shadow_evidence"]["acceptance_decision"]
		self.assertEqual(decision["decision"], "execute")
		self.assertEqual(decision["reason_code"], "no_evidence")

	def test_parallel_occurrences_are_all_observed_and_unproved_equivalence_conflicts(self) -> None:
		workspace_state = self._workspace_state()
		data = {
			"ok": True,
			"suite": "full",
			"checks": ["godot_import"],
			"results": [{
				"name": "godot_import",
				"command": ["godot", "--editor", "--quit"],
				"parallel_occurrences": [
					{
						"shard": "gut",
						"execution": "subprocess",
						"exit_code": 0,
						"timed_out": False,
						"cancelled": False,
						"duration_seconds": 1.0,
						"result_fingerprint": "e" * 64,
					},
					{
						"shard": "lsp",
						"execution": "subprocess",
						"exit_code": 0,
						"timed_out": False,
						"cancelled": False,
						"duration_seconds": 2.0,
						"result_fingerprint": "f" * 64,
					},
				],
			}],
		}
		with mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		):
			gf_maintenance.attach_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
			)
		shadow = data["validation_shadow"]
		self.assertEqual(shadow["executed_action_count"], 1)
		self.assertEqual(shadow["execution_observation_count"], 2)
		evidence_report = shadow["actions"][0]["shadow_evidence"]
		self.assertEqual(evidence_report["execution_summary"]["executed"], 2)
		self.assertTrue(evidence_report["conflict"]["detected"])
		self.assertFalse(evidence_report["conflict"]["comparison_complete"])

	def test_parallel_public_occurrences_do_not_leak_shadow_execution_field(self) -> None:
		occurrences = [("gut", {
			"execution": "subprocess",
			"exit_code": 0,
			"timed_out": False,
			"cancelled": False,
			"duration_seconds": 1.0,
			"input_fingerprint": "e" * 64,
			"result_fingerprint": "f" * 64,
		})]
		public = gf_maintenance.serialize_parallel_occurrences(
			occurrences,
			include_execution=False,
		)
		shadow = gf_maintenance.serialize_parallel_occurrences(
			occurrences,
			include_execution=True,
		)
		self.assertNotIn("execution", public[0])
		self.assertEqual(shadow[0]["execution"], "subprocess")
		self.assertEqual(set(shadow[0]) - {"execution"}, set(public[0]))

	def test_parallel_deadline_preserves_completed_shadow_occurrences(self) -> None:
		workspace_state = self._workspace_state()
		observations: dict[str, list[dict[str, object]]] = {}
		plans = [
			_synthetic_parallel_shard_plan("first", ("docs",)),
			_synthetic_parallel_shard_plan("second", ("api",)),
		]

		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			(root / "parallel").mkdir()
			captured = gf_maintenance.CapturedWorkspace(
				source_root=root,
				head="a" * 40,
				binary_diff=b"",
				untracked_files=(),
				workspace_fingerprint=str(workspace_state["fingerprint"]),
			)

			def materialize(
				_captured: object,
				batch_root: Path,
				batch_plan: list[object],
				**_kwargs: object,
			) -> dict[str, Path]:
				workspaces: dict[str, Path] = {}
				for plan in batch_plan:
					workspace = batch_root / str(plan.name)
					workspace.mkdir()
					workspaces[str(plan.name)] = workspace
				return workspaces

			def make_shard(
				plan: object,
				workspace: Path,
				**_kwargs: object,
			) -> tuple[object, Path]:
				shard = gf_maintenance.ParallelShard(
					name=str(plan.name),
					command=(str(Path(sys.executable).resolve()), "-V"),
					workspace=workspace,
					timeout_seconds=1.0,
					environment={},
				)
				return shard, workspace / f"{plan.name}.json"

			def run_shards(shards: list[object], **_kwargs: object) -> list[object]:
				shard = shards[0]
				return [gf_maintenance.ParallelShardResult(
					name=str(shard.name),
					command=tuple(shard.command),
					workspace=shard.workspace,
					exit_code=0,
					process_exit_code=0,
					stdout="",
					stderr="",
					timed_out=False,
					cancelled=False,
					duration_seconds=1.0,
					pid=1,
					started=True,
					process_boundary_quiescent=True,
				)]

			report = {
				"ok": True,
				"results": [{
					"name": "docs",
					"execution": "subprocess",
					"exit_code": 0,
					"timed_out": False,
					"cancelled": False,
					"duration_seconds": 1.0,
					"input_fingerprint": "b" * 64,
					"result_fingerprint": "c" * 64,
				}],
			}
			with mock.patch.object(
				gf_maintenance,
				"parallel_full_shard_plan",
				return_value=plans,
			), mock.patch.object(
				gf_maintenance,
				"expanded_check_names",
				side_effect=AssertionError("parallel execution must consume its plan"),
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
				return_value={"ok": True},
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
				side_effect=[
					None,
					gf_maintenance.WorkspaceDeadlineError("injected deadline"),
				],
			), mock.patch.object(
				gf_maintenance,
				"materialize_parallel_full_workspaces",
				side_effect=materialize,
			), mock.patch.object(
				gf_maintenance,
				"make_parallel_full_shard",
				side_effect=make_shard,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				side_effect=run_shards,
			), mock.patch.object(
				gf_maintenance,
				"load_parallel_shard_report",
				return_value=(report, ""),
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value=workspace_state,
			):
				with self.assertRaises(gf_maintenance.WorkspaceDeadlineError):
					gf_maintenance.run_parallel_full_checks(
						captured,
						root / "parallel",
						validation_plan=_synthetic_full_validation_plan(plans),
						validation_catalog=gf_maintenance._VALIDATION_CATALOG,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						jobs=1,
						timeout_seconds=None,
						suite_timeout_seconds=None,
						fail_fast=False,
						allow_breaking_api=False,
						progress_callback=None,
						output_callback=None,
						overall_started=0.0,
						suite_deadline=None,
						validation_occurrences_out=observations,
					)

		self.assertEqual(len(observations["docs"]), 1)
		self.assertEqual(observations["docs"][0]["execution"], "subprocess")
		data = {
			"ok": False,
			"suite": "full",
			"checks": ["docs", "api"],
			"results": [],
		}
		with mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		):
			shadow = gf_maintenance.make_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				parallel_occurrences=observations,
			)
		self.assertEqual(shadow["execution_observation_count"], 1)

	def test_parallel_full_unproven_boundary_keeps_cleanup_fail_closed(self) -> None:
		plan = [_synthetic_parallel_shard_plan("first", ("docs",))]
		cleanup_state = {"permitted": True}
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			parallel_root = root / "parallel"
			parallel_root.mkdir()
			captured = gf_maintenance.CapturedWorkspace(
				source_root=root,
				head="a" * 40,
				binary_diff=b"",
				untracked_files=(),
				workspace_fingerprint="b" * 64,
			)

			def materialize(
				_captured: object,
				batch_root: Path,
				_batch_plan: list[object],
				**_kwargs: object,
			) -> dict[str, Path]:
				workspace = batch_root / "first"
				workspace.mkdir()
				return {"first": workspace}

			def make_shard(
				_plan: object,
				workspace: Path,
				**_kwargs: object,
			) -> tuple[object, Path]:
				return (
					gf_maintenance.ParallelShard(
						name="first",
						command=(str(Path(sys.executable).resolve()), "-V"),
						workspace=workspace,
						timeout_seconds=1.0,
						environment={},
					),
					workspace / "report.json",
				)

			def run_shards(shards: list[object], **_kwargs: object) -> list[object]:
				shard = shards[0]
				return [gf_maintenance.ParallelShardResult(
					name=str(shard.name),
					command=tuple(shard.command),
					workspace=shard.workspace,
					exit_code=0,
					process_exit_code=0,
					stdout="",
					stderr="",
					timed_out=False,
					cancelled=False,
					duration_seconds=0.1,
					pid=1,
					started=True,
					process_boundary_quiescent=False,
				)]

			with mock.patch.object(
				gf_maintenance,
				"parallel_full_shard_plan",
				return_value=plan,
			), mock.patch.object(
				gf_maintenance,
				"expanded_check_names",
				side_effect=AssertionError("parallel execution must consume its plan"),
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
				return_value={"ok": True},
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
			), mock.patch.object(
				gf_maintenance,
				"materialize_parallel_full_workspaces",
				side_effect=materialize,
			), mock.patch.object(
				gf_maintenance,
				"make_parallel_full_shard",
				side_effect=make_shard,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				side_effect=run_shards,
			), mock.patch.object(
				gf_maintenance,
				"load_parallel_shard_report",
			) as report_loader:
				with self.assertRaisesRegex(
					gf_maintenance.WorkspaceSnapshotError,
					"process-boundary cleanup",
				):
					gf_maintenance.run_parallel_full_checks(
						captured,
						parallel_root,
						validation_plan=_synthetic_full_validation_plan(plan),
						validation_catalog=gf_maintenance._VALIDATION_CATALOG,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						jobs=1,
						timeout_seconds=None,
						suite_timeout_seconds=None,
						fail_fast=False,
						allow_breaking_api=False,
						progress_callback=None,
						output_callback=None,
						overall_started=time.perf_counter(),
						suite_deadline=time.perf_counter() + 10.0,
						cleanup_state=cleanup_state,
					)
			self.assertFalse(cleanup_state["permitted"])
			report_loader.assert_not_called()

	def test_parallel_full_log_copy_failure_retains_source_batch(self) -> None:
		plan = [_synthetic_parallel_shard_plan("first", ("docs",))]
		cleanup_state = {"permitted": True}
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			parallel_root = root / "parallel"
			parallel_root.mkdir()
			captured = gf_maintenance.CapturedWorkspace(
				source_root=root,
				head="a" * 40,
				binary_diff=b"",
				untracked_files=(),
				workspace_fingerprint="b" * 64,
			)
			retained_marker: Path | None = None

			def materialize(
				_captured: object,
				batch_root: Path,
				_batch_plan: list[object],
				**_kwargs: object,
			) -> dict[str, Path]:
				nonlocal retained_marker
				workspace = batch_root / "first"
				workspace.mkdir()
				retained_marker = workspace / "must-retain.log"
				retained_marker.write_text("source evidence", encoding="utf-8")
				return {"first": workspace}

			def make_shard(
				_plan: object,
				workspace: Path,
				**_kwargs: object,
			) -> tuple[object, Path]:
				return (
					gf_maintenance.ParallelShard(
						name="first",
						command=(str(Path(sys.executable).resolve()), "-V"),
						workspace=workspace,
						timeout_seconds=1.0,
						environment={},
					),
					workspace / "report.json",
				)

			def run_shards(shards: list[object], **_kwargs: object) -> list[object]:
				shard = shards[0]
				return [gf_maintenance.ParallelShardResult(
					name=str(shard.name),
					command=tuple(shard.command),
					workspace=shard.workspace,
					exit_code=1,
					process_exit_code=1,
					stdout="",
					stderr="synthetic failure",
					timed_out=False,
					cancelled=False,
					duration_seconds=0.1,
					pid=1,
					started=True,
					process_boundary_quiescent=True,
				)]

			report = {
				"ok": False,
				"results": [{
					"name": "docs",
					"exit_code": 1,
					"timed_out": False,
					"cancelled": False,
					"duration_seconds": 0.1,
				}],
			}
			with mock.patch.object(
				gf_maintenance,
				"parallel_full_shard_plan",
				return_value=plan,
			), mock.patch.object(
				gf_maintenance,
				"expanded_check_names",
				side_effect=AssertionError("parallel execution must consume its plan"),
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
				return_value={"ok": True},
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
			), mock.patch.object(
				gf_maintenance,
				"materialize_parallel_full_workspaces",
				side_effect=materialize,
			), mock.patch.object(
				gf_maintenance,
				"make_parallel_full_shard",
				side_effect=make_shard,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				side_effect=run_shards,
			), mock.patch.object(
				gf_maintenance,
				"load_parallel_shard_report",
				return_value=(report, ""),
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value={"fingerprint": "b" * 64},
			), mock.patch.object(
				gf_maintenance,
				"collect_parallel_logs",
				return_value=["first: synthetic copy failure"],
			):
				with self.assertRaises(
					gf_maintenance.WorkspaceSnapshotError,
				) as raised:
					gf_maintenance.run_parallel_full_checks(
						captured,
						parallel_root,
						validation_plan=_synthetic_full_validation_plan(plan),
						validation_catalog=gf_maintenance._VALIDATION_CATALOG,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						jobs=1,
						timeout_seconds=None,
						suite_timeout_seconds=None,
						fail_fast=False,
						allow_breaking_api=False,
						progress_callback=None,
						output_callback=None,
						overall_started=time.perf_counter(),
						suite_deadline=time.perf_counter() + 10.0,
						cleanup_state=cleanup_state,
					)
			self.assertIn("batch cleanup failed", str(raised.exception))
			self.assertIn("first: synthetic copy failure", str(raised.exception))
			self.assertFalse(cleanup_state["permitted"])
			self.assertIsNotNone(retained_marker)
			assert retained_marker is not None
			self.assertEqual(
				retained_marker.read_text(encoding="utf-8"),
				"source evidence",
			)

	def test_parallel_full_passing_batch_cleanup_failure_keeps_its_reason(self) -> None:
		plan = [
			_synthetic_parallel_shard_plan("first", ("docs",)),
			_synthetic_parallel_shard_plan("second", ("api",)),
		]
		cleanup_state = {"permitted": True}
		with tempfile.TemporaryDirectory() as temporary_directory:
			root = Path(temporary_directory)
			parallel_root = root / "parallel"
			parallel_root.mkdir()
			captured = gf_maintenance.CapturedWorkspace(
				source_root=root,
				head="a" * 40,
				binary_diff=b"",
				untracked_files=(),
				workspace_fingerprint="b" * 64,
			)
			retained_marker: Path | None = None

			@contextlib.contextmanager
			def retained_batch(
				path: Path,
				**kwargs: object,
			) -> object:
				path.mkdir()
				try:
					yield path
				finally:
					cleanup_errors = kwargs["cleanup_errors"]
					assert isinstance(cleanup_errors, list)
					cleanup_errors.append("synthetic passing-batch cleanup failure")
					cleanup_failed = kwargs["cleanup_failed"]
					assert callable(cleanup_failed)
					cleanup_failed()

			def materialize(
				_captured: object,
				batch_root: Path,
				batch_plan: list[object],
				**_kwargs: object,
			) -> dict[str, Path]:
				nonlocal retained_marker
				workspaces: dict[str, Path] = {}
				for shard_plan in batch_plan:
					name = str(shard_plan.name)
					workspace = batch_root / name
					workspace.mkdir()
					workspaces[name] = workspace
					if name == "first":
						retained_marker = workspace / "must-retain.log"
						retained_marker.write_text("source evidence", encoding="utf-8")
				return workspaces

			def make_shard(
				shard_plan: object,
				workspace: Path,
				**_kwargs: object,
			) -> tuple[object, Path]:
				name = str(shard_plan.name)
				return (
					gf_maintenance.ParallelShard(
						name=name,
						command=(str(Path(sys.executable).resolve()), "-V"),
						workspace=workspace,
						timeout_seconds=1.0,
						environment={},
					),
					workspace / f"{name}.json",
				)

			report = {
				"ok": True,
				"results": [{
					"name": "docs",
					"exit_code": 0,
					"timed_out": False,
					"cancelled": False,
					"duration_seconds": 0.1,
				}],
			}
			shard_result = gf_maintenance.ParallelShardResult(
				name="first",
				command=(str(Path(sys.executable).resolve()), "-V"),
				workspace=parallel_root / "b0" / "first",
				exit_code=0,
				process_exit_code=0,
				stdout="",
				stderr="",
				timed_out=False,
				cancelled=False,
				duration_seconds=0.1,
				pid=1,
				started=True,
				process_boundary_quiescent=True,
			)
			with mock.patch.object(
				gf_maintenance,
				"parallel_full_shard_plan",
				return_value=plan,
			), mock.patch.object(
				gf_maintenance,
				"expanded_check_names",
				side_effect=AssertionError("parallel execution must consume its plan"),
			), mock.patch.object(
				gf_maintenance,
				"run_parallel_godot_isolation_probe",
				return_value={"ok": True},
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"assert_source_matches_snapshot",
			), mock.patch.object(
				gf_maintenance,
				"managed_owned_directory",
				side_effect=retained_batch,
			), mock.patch.object(
				gf_maintenance,
				"materialize_parallel_full_workspaces",
				side_effect=materialize,
			), mock.patch.object(
				gf_maintenance,
				"make_parallel_full_shard",
				side_effect=make_shard,
			), mock.patch.object(
				gf_maintenance.gf_parallel_validation,
				"run_parallel_shards",
				return_value=[shard_result],
			) as run_parallel, mock.patch.object(
				gf_maintenance,
				"load_parallel_shard_report",
				return_value=(report, ""),
			), mock.patch.object(
				gf_maintenance,
				"workspace_fingerprint",
				return_value={"fingerprint": "b" * 64},
			), mock.patch.object(
				gf_maintenance,
				"collect_parallel_logs",
			) as collect_logs:
				with self.assertRaises(
					gf_maintenance.WorkspaceSnapshotError,
				) as raised:
					gf_maintenance.run_parallel_full_checks(
						captured,
						parallel_root,
						validation_plan=_synthetic_full_validation_plan(plan),
						validation_catalog=gf_maintenance._VALIDATION_CATALOG,
						git_process=_SHARED_PROCESS_AUTHORITY.git,
						jobs=1,
						timeout_seconds=None,
						suite_timeout_seconds=None,
						fail_fast=False,
						allow_breaking_api=False,
						progress_callback=None,
						output_callback=None,
						overall_started=time.perf_counter(),
						suite_deadline=time.perf_counter() + 10.0,
						cleanup_state=cleanup_state,
					)
			collect_logs.assert_not_called()
			self.assertEqual(run_parallel.call_count, 1)
			self.assertTrue((parallel_root / "b1" / "second").is_dir())
			self.assertIn("synthetic passing-batch cleanup failure", str(raised.exception))
			self.assertFalse(cleanup_state["permitted"])
			self.assertIsNotNone(retained_marker)
			assert retained_marker is not None
			self.assertEqual(
				retained_marker.read_text(encoding="utf-8"),
				"source evidence",
			)

	def test_shadow_timeout_is_failed_evidence_and_never_a_reusable_candidate(self) -> None:
		workspace_state = self._workspace_state()
		data = {
			"ok": False,
			"suite": "quick",
			"checks": ["docs"],
			"results": [{
				"name": "docs",
				"command": ["python", "check.py"],
				"execution": "subprocess",
				"exit_code": 124,
				"timed_out": True,
				"cancelled": False,
				"duration_seconds": 1.0,
				"dependency_fingerprints": {},
				"result_fingerprint": "e" * 64,
			}],
		}
		with mock.patch.object(
			gf_maintenance.gf_validation_test_inventory,
			"collect_test_inventory",
			return_value=self._inventory(),
		):
			gf_maintenance.attach_validation_shadow_report(
				data,
				workspace_state,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
			)
		action = data["validation_shadow"]["actions"][0]["shadow_evidence"]
		evidence_record = action["evidence"][0]
		self.assertEqual(evidence_record["outcome"], "failed")
		self.assertTrue(evidence_record["timed_out"])
		self.assertFalse(evidence_record["structurally_reusable_candidate"])
		self.assertEqual(evidence_record["evidence_authority"], "self_asserted")
		self.assertIsNone(evidence_record["warning_count"])
		self.assertEqual(action["acceptance_decision"]["decision"], "execute")

	def test_shadow_rendering_adds_only_a_compact_summary(self) -> None:
		base = {
			"suite": "quick",
			"ok": True,
			"duration_seconds": 0.1,
			"results": [],
		}
		self.assertNotIn(
			"validation_shadow:",
			gf_maintenance_rendering.render_checks_text(base),
		)
		with_shadow = {
			**base,
			"validation_shadow": {
				"report_ok": True,
				"authoritative": False,
				"expected_action_count": 1,
				"executed_action_count": 1,
				"execution_observation_count": 1,
				"reused_count": 0,
				"collection_duration_seconds": 0.01,
				"test_inventory": {"file_count": 2, "method_count": 3},
			},
		}
		rendered = gf_maintenance_rendering.render_checks_text(with_shadow)
		self.assertIn("validation_shadow: report_ok=True", rendered)
		self.assertIn("executed=1 observations=1 reused=0", rendered)
		self.assertNotIn("action_key", rendered)

	def test_parallel_child_command_never_inherits_validation_shadow(self) -> None:
		plan = _synthetic_parallel_shard_plan("framework-static", ("docs",))
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_maintenance,
			"parallel_shard_environment",
			return_value=({}, Path(temporary_directory) / "user"),
		):
			shard, _report_path = gf_maintenance.make_parallel_full_shard(
				plan,
				Path(temporary_directory),
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				private_environment_root=Path(temporary_directory) / "private",
				timeout_seconds=None,
				suite_deadline=None,
				fail_fast=False,
				allow_breaking_api=False,
			)
		self.assertNotIn("--validation-shadow", shard.command)
		self.assertEqual(
			shard.command.count("--internal-complete-output-evidence"),
			1,
		)

	def test_parallel_child_command_binds_breaking_waiver_once(self) -> None:
		plan = _synthetic_parallel_shard_plan("framework-static", ("docs",))
		for allow_breaking_api in (False, True):
			with (
				self.subTest(allow_breaking_api=allow_breaking_api),
				tempfile.TemporaryDirectory() as temporary_directory,
				mock.patch.object(
					gf_maintenance,
					"parallel_shard_environment",
					return_value=({}, Path(temporary_directory) / "user"),
				),
			):
				shard, _report_path = gf_maintenance.make_parallel_full_shard(
					plan,
					Path(temporary_directory),
					validation_catalog=gf_maintenance._VALIDATION_CATALOG,
					private_environment_root=Path(temporary_directory) / "private",
					timeout_seconds=None,
					suite_deadline=None,
					fail_fast=False,
					allow_breaking_api=allow_breaking_api,
				)

			self.assertEqual(
				shard.command.count("--allow-breaking-api"),
				int(allow_breaking_api),
			)


class AffectedAnalysisIntegrationTests(unittest.TestCase):
	def _workspace_state(self) -> dict[str, object]:
		return {
			"schema_version": 1,
			"head": "a" * 40,
			"dirty": False,
			"untracked_file_count": 0,
			"fingerprint": "a" * 64,
		}

	def _analysis(self, base_revision: str = "HEAD") -> dict[str, object]:
		return gf_maintenance.gf_validation_inputs.make_affected_analysis_failure(
			("docs",),
			base_revision=base_revision,
			error_code="affected_internal_error",
			explain=True,
		)

	def test_default_check_execution_does_not_run_affected_analysis(self) -> None:
		workspace_state = self._workspace_state()
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value=workspace_state,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=lambda: {"ok": True}
			),
		), mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
		) as analyze:
			result = gf_maintenance.run_checks(checks=["docs"], jobs=1)
		self.assertTrue(result["ok"])
		self.assertNotIn("affected_analysis", result)
		analyze.assert_not_called()

	def test_initial_workspace_cleanup_debt_stops_before_affected_analysis(self) -> None:
		debt = (
			gf_maintenance.gf_maintenance_check_graph.WorkspaceFingerprintProcessBoundaryError(
				"fixture initial workspace cleanup debt"
			)
		)
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=debt,
		), mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
		) as analyze:
			with self.assertRaises(
				gf_maintenance.gf_maintenance_check_graph.WorkspaceFingerprintProcessBoundaryError
			) as raised:
				gf_maintenance.run_checks(
					checks=["docs"],
					jobs=1,
					affected=True,
				)

		self.assertIs(raised.exception, debt)
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertFalse(raised.exception.process_boundary_quiescent)
		analyze.assert_not_called()

	def test_affected_analysis_attaches_after_execution_and_workspace_freeze(self) -> None:
		workspace_state = self._workspace_state()
		events: list[str] = []
		invocation_catalog = gf_maintenance._VALIDATION_CATALOG
		invocation_input_specs = invocation_catalog.input_specs

		def fingerprint(*_args: object, **_kwargs: object) -> dict[str, object]:
			events.append("workspace_fingerprint")
			return workspace_state

		def runner() -> dict[str, object]:
			events.append("execute")
			gf_maintenance._VALIDATION_CATALOG = object()
			return {"ok": True}

		def analyze(*args: object, **kwargs: object) -> dict[str, object]:
			events.append("affected_analysis")
			self.assertEqual(args[:2], (gf_maintenance.ROOT, ("docs",)))
			self.assertEqual(kwargs["base_revision"], "fixture-base")
			self.assertTrue(kwargs["explain"])
			self.assertIs(
				kwargs["input_specs"],
				invocation_input_specs,
			)
			self.assertGreater(float(kwargs["deadline_seconds"]), time.monotonic())
			return self._analysis("fixture-base")

		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=fingerprint,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(docs=runner),
		), mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
			side_effect=analyze,
		), mock.patch.object(
			gf_validation_inputs,
			"DEFAULT_AFFECTED_INPUT_SPECS",
			(object(),),
			create=True,
		), mock.patch.object(
			gf_maintenance,
			"_VALIDATION_CATALOG",
			invocation_catalog,
		):
			result = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				affected=True,
				affected_base="fixture-base",
				affected_explain=True,
			)

		self.assertTrue(result["ok"])
		self.assertEqual(
			events,
			[
				"workspace_fingerprint",
				"execute",
				"workspace_fingerprint",
				"affected_analysis",
			],
		)
		analysis = result["affected_analysis"]
		self.assertFalse(analysis["authoritative"])
		self.assertFalse(analysis["scheduling_effect"])
		self.assertEqual(analysis["affected_skip_count"], 0)
		self.assertEqual(analysis["cache_read_count"], 0)
		self.assertEqual(analysis["cache_write_count"], 0)
		self.assertEqual(analysis["reused_count"], 0)

	def test_affected_attachment_uses_the_suite_capped_deadline(self) -> None:
		data = {"checks": ["docs"]}
		with mock.patch.object(
			gf_maintenance,
			"advisory_collection_deadline",
			return_value=321.0,
		) as deadline, mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
			return_value=self._analysis(),
		) as analyze:
			gf_maintenance.attach_affected_analysis_report(
				data,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				base_revision="HEAD",
				explain=True,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				suite_deadline=75.0,
			)
		deadline.assert_called_once_with(
			gf_maintenance.AFFECTED_ANALYSIS_COLLECTION_TIMEOUT_SECONDS,
			75.0,
		)
		self.assertEqual(analyze.call_args.kwargs["deadline_seconds"], 321.0)

	def test_affected_attachment_preserves_cleanup_debt_identity(self) -> None:
		debt = gf_process_supervisor.SupervisedProcessCleanupError(
			"fixture affected attachment cleanup debt",
			pid=123,
			process_tree_empty=False,
		)
		data = {"checks": ["docs"]}
		with mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
			side_effect=debt,
		):
			with self.assertRaises(
				gf_process_supervisor.SupervisedProcessCleanupError
			) as raised:
				gf_maintenance.attach_affected_analysis_report(
					data,
					validation_catalog=gf_maintenance._VALIDATION_CATALOG,
					base_revision="HEAD",
					explain=False,
					git_process=_SHARED_PROCESS_AUTHORITY.git,
				)

		self.assertIs(raised.exception, debt)
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertFalse(raised.exception.process_boundary_quiescent)
		self.assertNotIn("affected_analysis", data)

	def test_cleanup_debt_stops_serial_suite_and_retains_owned_root(self) -> None:
		workspace_state = self._workspace_state()
		temporary_parent = tempfile.TemporaryDirectory()
		self.addCleanup(temporary_parent.cleanup)
		executed_after_debt = mock.Mock(return_value={"ok": True})
		retained_roots: list[Path] = []
		debts: list[gf_process_supervisor.SupervisedProcessCleanupError] = []

		def raise_cleanup_debt() -> dict[str, object]:
			with gf_maintenance.strict_process_boundary_temporary_directory(
				prefix="gf-serial-debt-fixture-",
				directory=Path(temporary_parent.name),
			) as owned_root:
				retained_roots.append(owned_root)
				(owned_root / "must-retain.txt").write_text(
					"retained",
					encoding="utf-8",
				)
				debt = gf_process_supervisor.SupervisedProcessCleanupError(
					"fixture serial cleanup debt",
					pid=123,
					process_tree_empty=False,
				)
				debts.append(debt)
				raise debt

		fingerprint = mock.Mock(return_value=workspace_state)
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			fingerprint,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=raise_cleanup_debt,
				public_docs_boundary=executed_after_debt,
			),
		), mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
		) as analyze:
			with self.assertRaises(
				gf_process_supervisor.SupervisedProcessCleanupError
			) as raised:
				gf_maintenance.run_checks(
					checks=["docs", "public_docs_boundary"],
					jobs=1,
					affected=True,
				)

		self.assertEqual(len(debts), 1)
		self.assertIs(raised.exception, debts[0])
		self.assertTrue(raised.exception.cleanup_debt)
		self.assertFalse(raised.exception.process_boundary_quiescent)
		self.assertIn(
			"Retained temporary root because process-boundary cleanup ownership was not proven",
			"\n".join(getattr(raised.exception, "__notes__", ())),
		)
		executed_after_debt.assert_not_called()
		analyze.assert_not_called()
		self.assertEqual(fingerprint.call_count, 1)
		self.assertEqual(
			(retained_roots[0] / "must-retain.txt").read_text(encoding="utf-8"),
			"retained",
		)

	def test_exhausted_suite_budget_makes_affected_analysis_fail_closed(self) -> None:
		data = {"checks": ["docs"]}
		with mock.patch.object(
			gf_maintenance,
			"advisory_collection_deadline",
			return_value=10.0,
		), mock.patch.object(
			gf_maintenance.time,
			"monotonic",
			return_value=10.0,
		):
			gf_maintenance.attach_affected_analysis_report(
				data,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				base_revision="HEAD",
				explain=False,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
				suite_deadline=1.0,
			)
		self.assertEqual(
			data["affected_analysis"]["errors"],
			["affected_deadline_exceeded"],
		)

	def test_reported_duration_includes_both_advisory_attachments(self) -> None:
		workspace_state = self._workspace_state()
		clock = [10.0]
		shadow_deadlines: list[object] = []
		affected_deadlines: list[object] = []

		def attach_shadow(data: dict[str, object], *_args: object, **kwargs: object) -> None:
			shadow_deadlines.append(kwargs.get("suite_deadline"))
			clock[0] = 12.0
			data["validation_shadow"] = {"report_ok": True}

		def attach_affected(data: dict[str, object], **kwargs: object) -> None:
			affected_deadlines.append(kwargs.get("suite_deadline"))
			clock[0] = 15.0
			data["affected_analysis"] = self._analysis()

		with mock.patch.object(
			gf_maintenance.time,
			"perf_counter",
			side_effect=lambda: clock[0],
		), mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value=workspace_state,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=lambda: {"ok": True}
			),
		), mock.patch.object(
			gf_maintenance,
			"attach_validation_shadow_report",
			side_effect=attach_shadow,
		), mock.patch.object(
			gf_maintenance,
			"attach_affected_analysis_report",
			side_effect=attach_affected,
		):
			result = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				validation_shadow=True,
				affected=True,
				suite_timeout_seconds=10,
			)
		self.assertEqual(result["duration_seconds"], 5.0)
		self.assertEqual(shadow_deadlines, [20.0])
		self.assertEqual(affected_deadlines, [20.0])

	def test_first_affected_specs_cover_the_exact_maintenance_inputs(self) -> None:
		specs = {
			spec.check_name: spec
			for spec in gf_maintenance._VALIDATION_CATALOG.input_specs
		}
		self.assertEqual(
			set(specs),
			{
				"public_api_boundary",
				"public_docs_boundary",
			},
		)
		self.assertTrue(specs["public_docs_boundary"].matches_source_path("README.md"))
		self.assertTrue(
			specs["public_docs_boundary"].matches_source_path("docs/zh/guide.md")
		)
		self.assertFalse(
			specs["public_docs_boundary"].matches_source_path(
				"docs/zh/reference/api/classes/GF.md"
			)
		)
		self.assertTrue(
			specs["public_api_boundary"].matches_source_path("addons/gf/value.gd")
		)

	def test_affected_failure_is_unknown_execute_and_cannot_change_success(self) -> None:
		workspace_state = self._workspace_state()
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			return_value=workspace_state,
		), mock.patch.object(
			gf_maintenance,
			"maintenance_in_process_adapter_registry",
			return_value=_in_process_adapter_registry_with(
				docs=lambda: {"ok": True}
			),
		), mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
			side_effect=RuntimeError("untrusted analyzer failure"),
		):
			result = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				affected=True,
			)
		self.assertTrue(result["ok"])
		analysis = result["affected_analysis"]
		self.assertFalse(analysis["report_ok"])
		self.assertEqual(analysis["unknown_count"], 1)
		self.assertEqual(analysis["fallback_decision"], "execute")
		self.assertEqual(analysis["errors"], ["affected_internal_error"])

	def test_affected_failure_never_stringifies_analyzer_exception(self) -> None:
		class HostileError(RuntimeError):
			def __str__(self) -> str:
				raise AssertionError("exception text must not be observed")

		data = {"checks": ["docs"]}
		with mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
			side_effect=HostileError(),
		):
			gf_maintenance.attach_affected_analysis_report(
				data,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				base_revision="HEAD",
				explain=False,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
			)
		self.assertEqual(
			data["affected_analysis"]["errors"],
			["affected_internal_error"],
		)
		json.dumps(data["affected_analysis"], allow_nan=False)

	def test_malformed_affected_report_is_replaced_by_exact_fallback(self) -> None:
		data = {"checks": ["docs"]}
		with mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
			return_value={"report_ok": True, "scheduling_effect": True},
		):
			gf_maintenance.attach_affected_analysis_report(
				data,
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				base_revision="HEAD",
				explain=False,
				git_process=_SHARED_PROCESS_AUTHORITY.git,
			)
		analysis = data["affected_analysis"]
		self.assertEqual(
			frozenset(analysis),
			gf_maintenance.gf_validation_inputs.AFFECTED_ANALYSIS_REPORT_FIELDS,
		)
		self.assertFalse(analysis["report_ok"])
		self.assertFalse(analysis["scheduling_effect"])
		self.assertEqual(analysis["errors"], ["affected_internal_error"])

	def test_initial_workspace_failure_uses_zero_io_affected_fallback(self) -> None:
		with mock.patch.object(
			gf_maintenance,
			"workspace_fingerprint",
			side_effect=gf_maintenance.gf_maintenance_check_graph.WorkspaceFingerprintSetupError(
				"fixture failure"
			),
		), mock.patch.object(
			gf_maintenance.gf_validation_inputs,
			"analyze_affected_checks",
		) as analyze:
			result = gf_maintenance.run_checks(
				checks=["docs"],
				jobs=1,
				affected=True,
			)
		self.assertFalse(result["ok"])
		analysis = result["affected_analysis"]
		self.assertFalse(analysis["report_ok"])
		self.assertEqual(analysis["unknown_count"], 1)
		self.assertEqual(analysis["execute_count"], 1)
		self.assertEqual(analysis["errors"], ["affected_internal_error"])
		analyze.assert_not_called()

	def test_explain_requires_affected_before_any_check_runs(self) -> None:
		stderr = io.StringIO()
		with mock.patch.object(
			sys,
			"argv",
			[
				"gf_maintenance.py",
				"check",
				"--check",
				"docs",
				"--explain",
				"--json",
			],
		), mock.patch.object(
			gf_maintenance,
			"configure_stdio",
		) as configure_stdio, mock.patch.object(
			gf_maintenance.maintenance_rendering,
			"set_json_output_path",
		) as set_json_output_path, mock.patch.object(
			gf_maintenance,
			"run_checks",
			side_effect=AssertionError("invalid CLI must not dispatch checks"),
		) as run_checks, contextlib.redirect_stderr(stderr), self.assertRaises(
			SystemExit
		) as raised:
			gf_maintenance.main()

		self.assertEqual(raised.exception.code, 2)
		self.assertIn("--explain requires --affected", stderr.getvalue())
		configure_stdio.assert_called_once_with()
		set_json_output_path.assert_called_once_with(None)
		run_checks.assert_not_called()

	def test_affected_rendering_is_compact_and_does_not_emit_reasons(self) -> None:
		data = {
			"suite": "quick",
			"ok": True,
			"duration_seconds": 0.1,
			"results": [],
			"affected_analysis": {
				"report_ok": True,
				"authoritative": False,
				"check_count": 3,
				"affected_count": 1,
				"unaffected_count": 1,
				"unknown_count": 1,
				"execute_count": 3,
				"affected_skip_count": 0,
				"reused_count": 0,
				"checks": [{"reasons": ["secret detail"]}],
			},
		}
		rendered = gf_maintenance_rendering.render_checks_text(data)
		self.assertIn("affected_analysis: report_ok=True", rendered)
		self.assertIn("affected=1 unaffected=1 unknown=1", rendered)
		self.assertIn("execute=3 skipped=0 reused=0", rendered)
		self.assertNotIn("secret detail", rendered)

	def test_parallel_child_command_never_inherits_affected_flags(self) -> None:
		plan = _synthetic_parallel_shard_plan("framework-static", ("docs",))
		with tempfile.TemporaryDirectory() as temporary_directory, mock.patch.object(
			gf_maintenance,
			"parallel_shard_environment",
			return_value=({}, Path(temporary_directory) / "user"),
		):
			shard, _report_path = gf_maintenance.make_parallel_full_shard(
				plan,
				Path(temporary_directory),
				validation_catalog=gf_maintenance._VALIDATION_CATALOG,
				private_environment_root=Path(temporary_directory) / "private",
				timeout_seconds=None,
				suite_deadline=None,
				fail_fast=False,
				allow_breaking_api=False,
			)
		self.assertNotIn("--affected", shard.command)
		self.assertNotIn("--explain", shard.command)
		self.assertNotIn("--affected-base", shard.command)


class BinaryOutputEncodingTests(unittest.TestCase):
	@staticmethod
	def _capture(payload: bytes, *, output_stream: str = "stdout", **options: object) -> object:
		script = (
			"import sys; "
			f"data = bytes.fromhex({payload.hex()!r}); "
			f"sys.{output_stream}.buffer.write(data); sys.{output_stream}.buffer.flush()"
		)
		return gf_process_supervisor.run_supervised_process(
			[sys.executable, "-B", "-c", script],
			cwd=ROOT, timeout_seconds=5.0, environment=dict(os.environ), **options,
		)

	def test_latin1_capture_preserves_exact_bytes_and_truncates_both_streams_at_raw_limit(self) -> None:
		for payload in (
			b"plain ASCII\n",
			"🌞".encode("utf-8") * 8,
			b"\xff\xfe\0\r\n\r" + "雪🌞".encode("utf-8"),
			b"a" * 4095 + "🌞".encode("utf-8") + b"\r\n\xff",
		):
			for limit in (len(payload), len(payload) - 1):
				for stream in ("stdout", "stderr"):
					with self.subTest(size=len(payload), limit=limit, stream=stream):
						result = self._capture(
							payload, output_stream=stream, binary_output=True,
							binary_output_encoding="latin-1", text_errors="surrogateescape",
							max_stdout_characters=limit, max_stderr_characters=limit,
						)
						if limit == len(payload):
							self.assertEqual(result.return_code, 0)
						self.assertTrue(result.process_boundary_quiescent)
						self.assertFalse(result.timed_out)
						self.assertFalse(result.cancelled)
						retained = getattr(result, stream).encode("latin-1")
						self.assertEqual(retained, payload[:limit])
						self.assertLessEqual(len(retained), limit)
						self.assertEqual(getattr(result, stream + "_truncated"), len(payload) > limit)

	def test_default_utf8_capture_keeps_character_limits_and_existing_newline_behavior(self) -> None:
		# 单行样本保留完整 UTF-8 序列，避免把默认分块解码的行为混入字节保留模式的测试。
		payload = "雪🌞\n".encode("utf-8") + b"first\r\nsecond\r\0\xffend"
		for binary_output in (False, True):
			for errors in ("replace", "surrogateescape"):
				expected = payload.decode("utf-8", errors=errors)
				if not binary_output:
					expected = expected.replace("\r\n", "\n").replace("\r", "\n")
				for limit in (len(expected), len(expected) - 1):
					for stream in ("stdout", "stderr"):
						with self.subTest(binary_output=binary_output, errors=errors, limit=limit, stream=stream):
							result = self._capture(
								payload, output_stream=stream, binary_output=binary_output, text_errors=errors,
								max_stdout_characters=limit, max_stderr_characters=limit,
							)
							if limit == len(expected):
								self.assertEqual(result.return_code, 0)
							self.assertTrue(result.process_boundary_quiescent)
							self.assertFalse(result.timed_out)
							self.assertEqual(getattr(result, stream), expected[:limit])
							self.assertEqual(getattr(result, stream + "_truncated"), len(expected) > limit)

	def test_invalid_binary_encoding_is_rejected_before_spawn(self) -> None:
		for binary_output, encoding in ((False, "latin-1"), (True, "utf-16"), (True, "ascii")):
			with self.subTest(binary_output=binary_output, encoding=encoding), mock.patch.object(
				gf_process_supervisor, "_new_process_tree_owner",
			) as launch:
				with self.assertRaises(ValueError):
					self._capture(b"not launched", binary_output=binary_output, binary_output_encoding=encoding)
				launch.assert_not_called()


class ApiCatalogGitBatchTests(unittest.TestCase):
	REF = "a" * 40
	CLASS_PATH = "classes/GF Outer 雪.xml"

	@staticmethod
	def _frame(body: bytes, *, object_id: str = "b" * 40) -> bytes:
		return f"{object_id} blob {len(body)}\n".encode("ascii") + body + b"\n"

	@staticmethod
	def _result(output: bytes = b"", **overrides: object) -> mock.Mock:
		fields: dict[str, object] = {
			"stdout": output.decode("latin-1"),
			"stderr": "",
			"return_code": 0,
			"cancelled": False,
			"stdout_truncated": False,
			"stderr_truncated": False,
		}
		fields.update(overrides)
		return mock.Mock(**fields)

	@classmethod
	def _catalog(cls) -> tuple[str, dict[str, str]]:
		index = (
			'<apiCatalog schemaVersion="3" sourceDigest="fixture" '
			'classCount="2" methodCount="2" autoloadCount="1" autoloadMethodCount="1">'
			'<module id="fixture">'
			f'<class name="GFOuter" path="{cls.CLASS_PATH}" />'
			f'<class name="GFOuter.Inner" path="{cls.CLASS_PATH}" />'
			'<autoload name="Gf" path="autoloads/Gf.xml" sourcePath="addons/gf/gf.gd" '
			'packageId="gf.fixture" extends="Node" />'
			'</module></apiCatalog>'
		)
		owners = {
			cls.CLASS_PATH: (
				'<class name="GFOuter" module="fixture"><methods>'
				'<member kind="method" name="snapshot">'
				'<signature>func snapshot() -&gt; Dictionary:</signature>'
				'<tags><tag name="schema">return: outer 雪.</tag></tags>'
				'</member></methods><innerClasses>'
				'<class name="Inner" fullName="GFOuter.Inner"><methods>'
				'<member kind="method" name="snapshot">'
				'<signature>func snapshot() -&gt; Dictionary:</signature>'
				'<tags><tag name="schema">return: inner.</tag></tags>'
				'</member></methods></class></innerClasses></class>'
			),
			"autoloads/Gf.xml": (
				'<autoload name="Gf" path="addons/gf/gf.gd" module="fixture" '
				'packageId="gf.fixture" extends="Node"><methods>'
				'<member kind="method" name="get_service">'
				'<signature>func get_service() -&gt; Object:</signature>'
				'</member></methods></autoload>'
			),
		}
		return index, owners

	def _request(self, path: str, *, ref: str = REF) -> bytes:
		return f"{ref}:docs/api_catalog/{path}\n".encode("utf-8")

	def test_real_catalog_capture_enforces_byte_limit_before_parser_rejection(self) -> None:
		frame = self._frame("🌞".encode("utf-8") * 32)
		limit = len(frame) - 1
		request = self._request(self.CLASS_PATH)
		script = (
			"import sys; "
			f"assert sys.stdin.buffer.read() == bytes.fromhex({request.hex()!r}); "
			f"sys.stdout.buffer.write(bytes.fromhex({frame.hex()!r})); "
			"sys.stdout.buffer.flush()"
		)
		captured: list[tuple[object, str]] = []
		def emit_frame(_command: list[str], **kwargs: object) -> object:
			result = gf_process_supervisor.run_supervised_process(
				[sys.executable, "-B", "-c", script], **kwargs,
			)
			captured.append((result, str(kwargs.get("binary_output_encoding", "utf-8"))))
			return result
		with mock.patch.object(
			gf_maintenance, "API_BASELINE_CATALOG_BATCH_OUTPUT_MAX_BYTES", limit,
		), mock.patch.object(gf_maintenance, "run_supervised_process", side_effect=emit_frame):
			with self.assertRaises(ValueError):
				gf_maintenance._read_api_catalog_blobs_from_git(self.REF, [self.CLASS_PATH])
		self.assertEqual(len(captured), 1)
		result, encoding = captured[0]
		self.assertTrue(result.process_boundary_quiescent)
		self.assertFalse(result.timed_out)
		retained = result.stdout.encode(encoding, errors="surrogateescape")
		self.assertLessEqual(len(retained), limit, "Parser rejection must not conceal oversized retained capture.")
		self.assertEqual(retained, frame[:limit])
		self.assertTrue(result.stdout_truncated)

	def test_snapshot_preserves_owner_semantics_with_one_batch_per_catalog_stage(self) -> None:
		index, owners = self._catalog()
		expected = gf_maintenance.parse_api_catalog_snapshot(index, owners.get, "baseline")
		self.assertEqual(expected["errors"], [])
		results = [
			self._result(self._frame(index.encode("utf-8"))),
			self._result(b"".join(self._frame(text.encode("utf-8")) for text in owners.values())),
		]
		with mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", side_effect=results) as run_git:
			actual = gf_maintenance.read_api_catalog_snapshot_from_git(self.REF, label="baseline")
		self.assertEqual(actual, expected)
		self.assertEqual(run_git.call_count, 2)
		self.assertEqual(
			[call.kwargs["stdin_bytes"] for call in run_git.call_args_list],
			[self._request("index.xml"), b"".join(self._request(path) for path in owners)],
		)
		for call in run_git.call_args_list:
			self.assertEqual(call.args, (["cat-file", "--batch"],))
			self.assertTrue(call.kwargs["binary_output"])
			self.assertEqual(call.kwargs["binary_output_encoding"], "latin-1")
			self.assertEqual(call.kwargs["text_errors"], "surrogateescape")
			self.assertEqual(
				call.kwargs["max_stdout_characters"],
				gf_maintenance.API_BASELINE_CATALOG_BATCH_OUTPUT_MAX_BYTES,
			)
			self.assertEqual(
				call.kwargs["max_stderr_characters"],
				gf_maintenance.API_BASELINE_CATALOG_BATCH_STDERR_MAX_CHARS,
			)

	def test_shared_missing_empty_or_malformed_xml_keeps_each_owner_diagnostic(self) -> None:
		index, owners = self._catalog()
		for body in (None, "", "<class>", '<class name="Other" />'):
			with self.subTest(body=body):
				files = dict(owners)
				files[self.CLASS_PATH] = body or ""
				expected = gf_maintenance.parse_api_catalog_snapshot(index, files.get, "baseline")
				class_response = (
					self._request(self.CLASS_PATH)[:-1] + b" missing\n"
					if body is None else self._frame(body.encode("utf-8"))
				)
				results = [
					self._result(self._frame(index.encode("utf-8"))),
					self._result(class_response + self._frame(owners["autoloads/Gf.xml"].encode("utf-8"))),
				]
				with mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", side_effect=results) as run_git:
					actual = gf_maintenance.read_api_catalog_snapshot_from_git(self.REF, label="baseline")
				self.assertEqual(actual, expected)
				self.assertEqual(len(actual["errors"]), 2)
				self.assertEqual(run_git.call_count, 2)

	def test_unconsumed_duplicate_autoload_xml_does_not_add_parse_diagnostics(self) -> None:
		index, owners = self._catalog()
		index = index.replace('</module>', '<autoload name="Gf" path="autoloads/ignored.xml" /></module>')
		owners["autoloads/ignored.xml"] = "<broken"
		expected = gf_maintenance.parse_api_catalog_snapshot(index, owners.get, "baseline")
		results = [
			self._result(self._frame(index.encode("utf-8"))),
			self._result(b"".join(self._frame(text.encode("utf-8")) for text in owners.values())),
		]
		with mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", side_effect=results):
			actual = gf_maintenance.read_api_catalog_snapshot_from_git(self.REF, label="baseline")
		self.assertEqual(actual, expected)
		self.assertEqual(actual["errors"], ["baseline API Catalog autoload owner is duplicated: Gf."])

	def test_missing_empty_malformed_or_ownerless_index_stops_after_first_batch(self) -> None:
		for index in (None, "", "<apiCatalog>", '<apiCatalog schemaVersion="1" />'):
			with self.subTest(index=index):
				response = (
					self._request("index.xml")[:-1] + b" missing\n"
					if index is None else self._frame(index.encode("utf-8"))
				)
				expected = (
					gf_maintenance.parse_api_catalog_snapshot(index, lambda _path: "", "baseline")
					if index else {
						"classes": {}, "autoloads": {},
						"errors": ["baseline:docs/api_catalog/index.xml is missing or unreadable."],
					}
				)
				with mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", return_value=self._result(response)) as run_git:
					actual = gf_maintenance.read_api_catalog_snapshot_from_git(self.REF, label="baseline")
				self.assertEqual(actual, expected)
				run_git.assert_called_once()

	def test_batch_restores_split_utf8_bytes_before_replacement_and_newline_conversion(self) -> None:
		body = b"first\r\nsecond\rthird\n\xff" + "雪🌞".encode("utf-8") + b"\n" + b"c" * 40 + b" blob 0\n\n"
		with io.TextIOWrapper(io.BytesIO(body), encoding="utf-8", errors="replace", newline=None) as stream:
			expected = stream.read()
		for object_id in ("b" * 40, "b" * 64):
			frame = self._frame(body, object_id=object_id)
			unicode_start = frame.index("雪".encode("utf-8"))
			for chunk_size in (1, unicode_start + 1, len(frame)):
				with self.subTest(object_id_length=len(object_id), chunk_size=chunk_size):
					stdout = "".join(
						frame[offset:offset + chunk_size].decode("latin-1")
						for offset in range(0, len(frame), chunk_size)
					)
					with mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", return_value=self._result(stdout=stdout)):
						actual = gf_maintenance._read_api_catalog_blobs_from_git(self.REF, [self.CLASS_PATH])
					self.assertEqual(actual, {self.CLASS_PATH: expected})

	def test_batch_rejects_untrusted_results_and_malformed_frames(self) -> None:
		frame = self._frame(b"abc")
		header = b"b" * 40
		failures = {
			"nonzero exit": self._result(frame, return_code=1),
			"noninteger exit": self._result(frame, return_code=False),
			"cancelled": self._result(frame, cancelled=True),
			"stderr": self._result(frame, stderr="warning"),
			"stdout truncated": self._result(frame, stdout_truncated=True),
			"stderr truncated": self._result(frame, stderr_truncated=True),
			"nontext stdout": self._result(stdout=frame),
			"nontext stderr": self._result(frame, stderr=b""),
			"missing row": self._result(),
			"extra row": self._result(frame + frame),
			"extra data": self._result(frame + b"x"),
			"short header": self._result(header + b" blob 3"),
			"short body": self._result(header + b" blob 3\nab"),
			"missing delimiter": self._result(frame[:-1]),
			"wrong delimiter": self._result(frame[:-1] + b"x"),
			"nonblob": self._result(header + b" tree 3\nabc\n"),
			"invalid object": self._result(b"z" * 40 + b" blob 3\nabc\n"),
			"negative size": self._result(header + b" blob -1\n\n"),
			"nondigit size": self._result(header + b" blob 1x\n\n"),
			"noncanonical size": self._result(header + b" blob 03\nabc\n"),
			"excessive size digits": self._result(header + b" blob " + b"9" * 100 + b"\n"),
			"oversized body": self._result(header + b" blob " + str(gf_maintenance.API_BASELINE_CATALOG_BATCH_OUTPUT_MAX_BYTES + 1).encode("ascii") + b"\n"),
			"wrong missing path": self._result(self._request("other.xml")[:-1] + b" missing\n"),
		}
		for name, result in failures.items():
			with self.subTest(name=name), mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", return_value=result) as run_git:
				with self.assertRaises(ValueError):
					gf_maintenance._read_api_catalog_blobs_from_git(self.REF, [self.CLASS_PATH])
				run_git.assert_called_once()

	def test_batch_request_and_response_limits_use_bytes_and_allow_exact_boundaries(self) -> None:
		request = self._request(self.CLASS_PATH)
		frame = self._frame("雪🌞".encode("utf-8"))
		for budget_name, exact_size in (
			("API_BASELINE_CATALOG_BATCH_INPUT_MAX_BYTES", len(request)),
			("API_BASELINE_CATALOG_BATCH_OUTPUT_MAX_BYTES", len(frame)),
		):
			for limit in (exact_size, exact_size - 1):
				with self.subTest(budget=budget_name, limit=limit), mock.patch.object(gf_maintenance, budget_name, limit), mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", return_value=self._result(frame)) as run_git:
					if limit == exact_size:
						self.assertEqual(
							gf_maintenance._read_api_catalog_blobs_from_git(self.REF, [self.CLASS_PATH, self.CLASS_PATH]),
							{self.CLASS_PATH: "雪🌞"},
						)
					else:
						with self.assertRaises(ValueError):
							gf_maintenance._read_api_catalog_blobs_from_git(self.REF, [self.CLASS_PATH])
					if budget_name.endswith("INPUT_MAX_BYTES") and limit < exact_size:
						run_git.assert_not_called()
					else:
						run_git.assert_called_once()

	def test_batch_rejects_mutable_refs_and_line_protocol_injection_before_git(self) -> None:
		for ref, paths in (
			("HEAD", [self.CLASS_PATH]),
			("10.0.0", [self.CLASS_PATH]),
			(self.REF, [""]),
			(self.REF, ["classes/a\nb.xml"]),
			(self.REF, ["classes/a\rb.xml"]),
			(self.REF, ["classes/a\0b.xml"]),
		):
			with self.subTest(ref=ref, paths=paths), mock.patch.object(gf_maintenance, "run_frozen_maintenance_git") as run_git:
				with self.assertRaises(ValueError):
					gf_maintenance._read_api_catalog_blobs_from_git(ref, paths)
				run_git.assert_not_called()

	def test_snapshot_reports_transport_failure_without_partial_owners_or_fallback(self) -> None:
		index, _owners = self._catalog()
		for stage in ("index", "owners"):
			results = [] if stage == "index" else [self._result(self._frame(index.encode("utf-8")))]
			results.append(self._result(b"broken\n", stdout_truncated=True))
			with self.subTest(stage=stage), mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", side_effect=results) as run_git, mock.patch.object(gf_maintenance, "git_show_text") as legacy_reader:
				actual = gf_maintenance.read_api_catalog_snapshot_from_git(self.REF, label="baseline")
				self.assertEqual(actual["classes"], {})
				self.assertEqual(actual["autoloads"], {})
				self.assertEqual(len(actual["errors"]), 1)
				self.assertTrue(actual["errors"][0].startswith("baseline API catalog batch read failed:"))
				self.assertEqual(run_git.call_count, len(results))
				legacy_reader.assert_not_called()

	def test_snapshot_preserves_timeout_and_process_boundary_failures(self) -> None:
		for error in (
			subprocess.TimeoutExpired(["git", "cat-file", "--batch"], 30.0),
			gf_maintenance.gf_parallel_validation.WorkspaceProcessBoundaryError("not quiescent"),
		):
			with self.subTest(error=type(error).__name__), mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", side_effect=error) as run_git:
				with self.assertRaises(type(error)) as raised:
					gf_maintenance.read_api_catalog_snapshot_from_git(self.REF)
				self.assertIs(raised.exception, error)
				run_git.assert_called_once()

	def test_real_git_captured_commits_match_legacy_loading_without_cross_call_state(self) -> None:
		with tempfile.TemporaryDirectory(prefix="gf_catalog_batch_") as temporary_directory:
			repository = Path(temporary_directory)
			authority = gf_process_authority.freeze_process_authority(_frozen_process_environment(), cwd=repository)
			def run_git(arguments: list[str]) -> str:
				completed = subprocess.run(
					list(authority.git.command(arguments).effective), cwd=repository,
					env=authority.git.environment.values(), capture_output=True,
					text=True, errors="replace", check=False, timeout=10.0,
				)
				self.assertEqual(completed.returncode, 0, completed.stderr)
				return completed.stdout.strip()
			run_git(["init", "--quiet"])
			for key, value in (
				("user.name", "fixture"), ("user.email", "fixture@example.invalid"),
				("commit.gpgSign", "false"), ("core.autocrlf", "false"),
			):
				run_git(["config", key, value])
			hooks_directory = repository / "empty-hooks"
			hooks_directory.mkdir()
			run_git(["config", "core.hooksPath", hooks_directory.as_posix()])
			catalog = repository / "docs/api_catalog"
			(catalog / "classes").mkdir(parents=True)
			index = '<apiCatalog schemaVersion="1"><module id="fixture">' + f'<class name="GFOuter" path="{self.CLASS_PATH}" />' + '</module></apiCatalog>'
			(catalog / "index.xml").write_bytes(index.encode("utf-8"))
			prefix = b'<class name="GFOuter"><methods><member kind="method" name="snapshot"><signature>func snapshot() -&gt; Dictionary:</signature><tags><tag name="schema">'
			suffix = b'</tag></tags></member></methods></class>'
			body_a = prefix + b"old\r\n" + b"x" * 4095 + "雪🌞".encode("utf-8") + b"\xff\rvalue" + suffix
			body_b = prefix + b"new" + suffix
			commits = []
			for body in (body_a, body_b):
				(catalog / self.CLASS_PATH).write_bytes(body)
				run_git(["add", "docs/api_catalog"])
				run_git(["commit", "--quiet", "-m", "catalog fixture"])
				commits.append(run_git(["rev-parse", "HEAD"]))
			with mock.patch.object(gf_maintenance, "ROOT", repository), gf_process_authority.activate_process_context(authority):
				def legacy_snapshot(ref: str) -> dict[str, object]:
					return gf_maintenance.parse_api_catalog_snapshot(
						gf_maintenance.git_show_text(f"{ref}:docs/api_catalog/index.xml"),
						lambda path: gf_maintenance.git_show_text(f"{ref}:docs/api_catalog/{path}"),
						"baseline",
					)
				expected_a = legacy_snapshot(commits[0])
				expected_b = legacy_snapshot(commits[1])
				self.assertEqual(expected_a["errors"], [])
				self.assertNotEqual(expected_a, expected_b)
				with mock.patch.object(gf_maintenance, "run_frozen_maintenance_git", wraps=gf_maintenance.run_frozen_maintenance_git) as reader:
					first = gf_maintenance.read_api_catalog_snapshot_from_git(commits[0], label="baseline")
					self.assertEqual(first, expected_a)
					first["classes"].clear()
					first["errors"].append("caller mutation")
					self.assertEqual(gf_maintenance.read_api_catalog_snapshot_from_git(commits[1], label="baseline"), expected_b)
					self.assertEqual(gf_maintenance.read_api_catalog_snapshot_from_git(commits[0], label="baseline"), expected_a)
					self.assertEqual(reader.call_count, 6)
					for call, ref in zip(reader.call_args_list, (commits[0],) * 2 + (commits[1],) * 2 + (commits[0],) * 2):
						self.assertTrue(call.kwargs["stdin_bytes"].startswith(ref.encode("ascii") + b":"))


class AssetStoreFieldTests(unittest.TestCase):
	def setUp(self) -> None:
		directory = tempfile.TemporaryDirectory()
		self.addCleanup(directory.cleanup)
		self.path = Path(directory.name) / "ASSET_STORE.md"
		self.versions = "- Current release version: `1.0.0`\n- Release tag: `1.0.0`\n"
		self.enabled = "- Self disclose AI usage: `Enabled`\n"

	def test_only_the_fields_own_closed_fence_supplies_a_value(self) -> None:
		for body in (
			"- Tags:\n- Next:\n```\nBorrowed\n```",
			"- Tags:\n\nSome prose\n\n```\nBorrowed\n```",
			"- Tags:\n    ```\nIndented code\n    ```",
			"- Tags:\n```text\nUnclosed",
			"- Tags:\n```\n \t\n```\n- Next:\n```\nBorrowed\n```",
			"- Tags:\n````\nUnclosed\n```",
			"- Tags:\n```\nUnclosed\n```trailing",
			"- Tags:\n~~~\nUnclosed\n```",
			"- Tags:\n```\nUnclosed\n    ```",
			"- Tags:\n```bad`info\nNot a block\n```",
			"~~~~\n- Tags:\n```\nExample\n```\n~~~~",
			"    - Tags:\n```\nIndented marker\n```",
		):
			with self.subTest(body=body):
				self.path.write_text(self.versions + body, encoding="utf-8")
				with self.assertRaisesRegex(SystemExit, "Tags"):
					gf_maintenance.gf_release_notes.check_asset_store(self.path, "1.0.0")

	def test_real_disclosure_cannot_borrow_or_be_disabled_by_a_code_example(self) -> None:
		for following in (
			"- Next:\n```\nBorrowed\n```",
			"- Example:\n```\n- Self disclose AI usage: `Disabled`\n```",
		):
			with self.subTest(following=following):
				body = self.enabled + "- Tags:\n```\nTools\n```\n- AI disclose reason:\n" + following
				self.path.write_text(self.versions + body, encoding="utf-8")
				with self.assertRaisesRegex(SystemExit, "AI disclose reason"):
					gf_maintenance.gf_release_notes.check_asset_store(self.path, "1.0.0")

	def test_release_and_maintenance_read_the_same_closed_fences(self) -> None:
		for indent in range(4):
			with self.subTest(indent=indent):
				gap = " " * indent
				body = (
					"~~~~\n- Tags:\n```\nExample\n```\n~~~~\n"
					"- Tags:\n\n \t\n" + gap + "~~~text\nTools, Editor\n" + gap + "~~~~\t\n"
					"- AI disclose reason:\n" + gap + "````text\nExamples:\n```\n"
					"- Tags:\n~~~~\n\nReviewed.\n" + gap + "`````\n"
				)
				self.path.write_text(self.versions + self.enabled + body, encoding="utf-8")
				gf_maintenance.gf_release_notes.check_asset_store(self.path, "1.0.0")
				with mock.patch.object(gf_maintenance, "ROOT", self.path.parent):
					metadata = gf_maintenance.read_asset_store_metadata()
				self.assertEqual(metadata["tags"], ["Tools", "Editor"])
				self.assertEqual(metadata["ai_disclose_reason"], "Examples:\n```\n- Tags:\n~~~~\n\nReviewed.")

	def test_disclosure_and_tag_limits_keep_their_existing_meaning(self) -> None:
		body = "- Self disclose AI usage: `Disabled`\n- Tags:\n```\n"
		self.path.write_text(self.versions + body + "one,two,three,four,five\n```", encoding="utf-8")
		gf_maintenance.gf_release_notes.check_asset_store(self.path, "1.0.0")
		self.path.write_text(self.versions + body + "one,two,three,four,five,six\n```", encoding="utf-8")
		with self.assertRaisesRegex(SystemExit, "Tags"):
			gf_maintenance.gf_release_notes.check_asset_store(self.path, "1.0.0")


class ChangelogBaselinePolicyTests(unittest.TestCase):
	@staticmethod
	def _git_result(
		stdout: str = "",
		return_code: int = 0,
		*,
		stderr: str = "",
		stdout_truncated: bool = False,
		stderr_truncated: bool = False,
	) -> mock.Mock:
		return mock.Mock(
			stdout=stdout,
			stderr=stderr,
			return_code=return_code,
			stdout_truncated=stdout_truncated,
			stderr_truncated=stderr_truncated,
		)

	@staticmethod
	def _changed_changelog(candidate_heading: str, overview: str) -> str:
		return (
			"# 更新日志 (Changelog)\n\n"
			+ candidate_heading
			+ "\n\n**版本概述**："
			+ overview
			+ "\n\n### 🔄 机制更改 (Changed)\n\n"
			+ "- Describe one consumer-visible change.\n"
		)

	def _run_changelog_policy(
		self,
		text: str,
		*,
		version: str,
		breaking_change_count: int,
		allow_breaking_api: bool = False,
	) -> dict[str, object]:
		with tempfile.TemporaryDirectory() as temp_directory:
			changelog_path = Path(temp_directory) / "changelog.md"
			changelog_path.write_text(text, encoding="utf-8")
			with mock.patch.object(
				gf_maintenance,
				"CHANGELOG_PATH",
				changelog_path,
			), mock.patch.object(
				gf_maintenance,
				"read_plugin_version",
				return_value=version,
			), mock.patch.object(
				gf_maintenance,
				"read_extension_versions",
				return_value=[],
			), mock.patch.object(
				gf_maintenance,
				"api_baseline_diff",
				return_value={
					"ok": True,
					"base_tag": "10.0.0",
					"summary": {"breaking_change_count": breaking_change_count},
					"issues": [],
				},
			) as api_baseline:
				report = gf_maintenance.changelog_policy(
					allow_breaking_api=allow_breaking_api,
				)

			api_baseline.assert_called_once_with(
				version=version,
				enforce_version=True,
				allow_breaking=allow_breaking_api,
			)
			return report

	def test_pinned_development_baseline_can_live_outside_develop_history(self) -> None:
		policy, issues = gf_maintenance.gf_repository_policy.load_repository_policy()
		self.assertEqual(issues, [])
		tag = policy["development_api_baseline"]["tag"]
		commit = policy["development_api_baseline"]["commit"]
		target = gf_branch_workflow.next_release_versions(tag)[0]
		latest_patch = gf_branch_workflow.next_release_versions(tag)[1]
		with mock.patch.object(gf_maintenance, "run_frozen_maintenance_git") as git:
			git.return_value = self._git_result(f"{tag}\ttag\tcommit\t{commit}\n")
			ref, error = gf_maintenance.resolve_api_baseline_ref(f"{target}-dev.0")
			self.assertEqual((ref, error), (gf_maintenance.ApiBaselineRef(tag, commit), ""))
			command = git.call_args.args[0]
			self.assertEqual(command[-1], f"refs/tags/{tag}")
			self.assertNotIn("--merged=HEAD", command)
			self.assertIsNone(gf_maintenance.resolve_api_baseline_ref(f"{target}-dev.0", latest_patch)[0])
			self.assertEqual(git.call_count, 1)
			for inventory in ("", f"{tag}\tcommit\t\t\n", f"{tag}\ttag\tcommit\t{'e' * 40}\n"):
				git.return_value = self._git_result(inventory)
				self.assertIsNone(gf_maintenance.resolve_api_baseline_ref(f"{target}-dev.0")[0])

	def test_stable_candidate_can_check_the_current_main_patch(self) -> None:
		commit = "e" * 40
		with mock.patch.object(gf_maintenance, "run_frozen_maintenance_git") as git:
			git.return_value = self._git_result(f"12.0.1\ttag\tcommit\t{commit}\n")
			self.assertEqual(
				gf_maintenance.resolve_api_baseline_ref("13.0.0", "12.0.1"),
				(gf_maintenance.ApiBaselineRef("12.0.1", commit), ""),
			)
			self.assertIn("--merged=HEAD", git.call_args.args[0])

	def test_api_baseline_reads_captured_oid_for_automatic_and_explicit_tags(self) -> None:
		captured_kwargs: list[dict[str, object]] = []

		def run_git(arguments: object, **kwargs: object) -> mock.Mock:
			command = list(arguments)
			if command == [
				"for-each-ref",
				"--merged=HEAD",
				"--format=%(refname:strip=2)%09%(objecttype)%09%(*objecttype)%09%(*objectname)",
				"refs/tags",
			]:
				captured_kwargs.append(kwargs)
				return self._git_result(
					"10.2.0\tcommit\t\t\n"
					+ "10.0.0\ttag\tcommit\t" + "a" * 40 + "\n"
					+ "11.0.0\ttag\tcommit\t" + "b" * 40 + "\n"
					+ "not-semver\ttag\tcommit\t" + "c" * 40 + "\n"
				)
			raise AssertionError(f"Unexpected Git command: {command}")

		base_snapshot = {"classes": {}, "autoloads": {}, "errors": []}
		current_snapshot = {"classes": {}, "autoloads": {}, "errors": []}
		for case_name, explicit_tag in (("automatic", ""), ("explicit", "10.0.0")):
			with self.subTest(case_name=case_name), mock.patch.object(
				gf_maintenance,
				"run_frozen_maintenance_git",
				side_effect=run_git,
			), mock.patch.object(
				gf_maintenance,
				"read_api_catalog_snapshot_from_git",
				return_value=base_snapshot,
			) as read_base, mock.patch.object(
				gf_maintenance,
				"read_api_catalog_snapshot_from_workspace",
				return_value=current_snapshot,
			):
				report = gf_maintenance.api_baseline_diff(
					base_tag=explicit_tag,
					version="11.0.0-dev.0",
				)

			self.assertTrue(report["ok"], report["issues"])
			self.assertEqual(report["base_tag"], "10.0.0")
			read_base.assert_called_once_with("a" * 40, label="10.0.0")
		self.assertTrue(captured_kwargs)
		self.assertTrue(all(
			kwargs == {
				"max_stdout_characters": (
					gf_maintenance.API_BASELINE_TAG_INVENTORY_STDOUT_MAX_CHARS
				),
				"max_stderr_characters": (
					gf_maintenance.API_BASELINE_TAG_INVENTORY_STDERR_MAX_CHARS
				),
			}
			for kwargs in captured_kwargs
		))

	def test_api_baseline_recursively_peels_legacy_nested_annotated_tag(self) -> None:
		immediate_tag_oid = "d" * 40
		commit_oid = "e" * 40
		non_semver_tag_oid = "f" * 40
		batch_command = [
			"cat-file",
			"--batch-check=%(rest) %(objectname) %(objecttype)",
		]
		batch_calls = 0

		def run_git(arguments: object, **kwargs: object) -> mock.Mock:
			nonlocal batch_calls
			command = list(arguments)
			if command[0] == "for-each-ref":
				return self._git_result(
					"10.0.0\ttag\ttag\t" + immediate_tag_oid + "\n"
					+ "not-semver\ttag\ttag\t" + non_semver_tag_oid + "\n"
					+ "9.0.0\ttag\tcommit\t" + "a" * 40 + "\n"
				)
			if command == batch_command:
				batch_calls += 1
				self.assertEqual(
					kwargs,
					{
						"stdin_bytes": (
							f"{immediate_tag_oid}^{{commit}} {immediate_tag_oid}\n"
						).encode("ascii"),
						"max_stdout_characters": (
							gf_maintenance.API_BASELINE_TAG_INVENTORY_STDOUT_MAX_CHARS
						),
						"max_stderr_characters": (
							gf_maintenance.API_BASELINE_TAG_INVENTORY_STDERR_MAX_CHARS
						),
					},
				)
				return self._git_result(f"{immediate_tag_oid} {commit_oid} commit\n")
			raise AssertionError(f"Unexpected Git command: {command}")

		base_snapshot = {"classes": {}, "autoloads": {}, "errors": []}
		current_snapshot = {"classes": {}, "autoloads": {}, "errors": []}
		with mock.patch.object(
			gf_maintenance,
			"run_frozen_maintenance_git",
			side_effect=run_git,
		), mock.patch.object(
			gf_maintenance,
			"read_api_catalog_snapshot_from_git",
			return_value=base_snapshot,
		) as read_base, mock.patch.object(
			gf_maintenance,
			"read_api_catalog_snapshot_from_workspace",
			return_value=current_snapshot,
		):
			report = gf_maintenance.api_baseline_diff(version="11.0.0-dev.0")

		self.assertTrue(report["ok"], report["issues"])
		self.assertEqual(report["base_tag"], "10.0.0")
		self.assertEqual(batch_calls, 1)
		read_base.assert_called_once_with(commit_oid, label="10.0.0")

	def test_nested_api_baseline_peel_fails_closed_on_untrusted_output(self) -> None:
		object_id = "d" * 40
		commit_oid = "e" * 40
		valid_output = f"{object_id} {commit_oid} commit\n"
		cases = (
			("git failure", self._git_result(valid_output, return_code=1)),
			("git warning", self._git_result(valid_output, stderr="warning\n")),
			("truncated stdout", self._git_result(valid_output, stdout_truncated=True)),
			("truncated stderr", self._git_result(valid_output, stderr_truncated=True)),
			("missing object", self._git_result(f"{object_id}^{{commit}} missing\n")),
			("wrong echoed oid", self._git_result(f"{'c' * 40} {commit_oid} commit\n")),
			("invalid commit oid", self._git_result(f"{object_id} deadbeef commit\n")),
			("wrong object type", self._git_result(f"{object_id} {commit_oid} tag\n")),
			("missing row", self._git_result("")),
			("extra row", self._git_result(valid_output * 2)),
		)
		for case_name, batch_result in cases:
			batch_calls = 0

			def run_git(arguments: object, **_kwargs: object) -> mock.Mock:
				nonlocal batch_calls
				command = list(arguments)
				if command[0] == "for-each-ref":
					return self._git_result(
						"10.0.0\ttag\ttag\t" + object_id + "\n"
						+ "9.0.0\ttag\tcommit\t" + "a" * 40 + "\n"
					)
				if command[0] == "cat-file":
					batch_calls += 1
					return batch_result
				raise AssertionError(f"Unexpected Git command: {command}")

			with self.subTest(case_name=case_name), mock.patch.object(
				gf_maintenance,
				"run_frozen_maintenance_git",
				side_effect=run_git,
			):
				self.assertEqual(
					gf_maintenance.find_latest_semver_tag_before("11.0.0"),
					"",
				)
			self.assertEqual(batch_calls, 1)

	def test_explicit_api_baseline_rejects_lightweight_tag_before_snapshot_io(self) -> None:
		def run_git(arguments: object, **_kwargs: object) -> mock.Mock:
			command = list(arguments)
			if command == [
				"for-each-ref",
				"--merged=HEAD",
				"--format=%(refname:strip=2)%09%(objecttype)%09%(*objecttype)%09%(*objectname)",
				"refs/tags",
			]:
				return self._git_result("10.2.0\tcommit\t\t\n")
			raise AssertionError(f"Unexpected Git command: {command}")

		base_snapshot = {"classes": {}, "autoloads": {}, "errors": []}
		current_snapshot = {"classes": {}, "autoloads": {}, "errors": []}
		with mock.patch.object(
			gf_maintenance,
			"run_frozen_maintenance_git",
			side_effect=run_git,
		), mock.patch.object(
			gf_maintenance,
			"read_api_catalog_snapshot_from_git",
			return_value=base_snapshot,
		) as read_base, mock.patch.object(
			gf_maintenance,
			"read_api_catalog_snapshot_from_workspace",
			return_value=current_snapshot,
		) as read_current:
			report = gf_maintenance.api_baseline_diff(
				base_tag="10.2.0",
				version="11.0.0",
			)

		self.assertFalse(report["ok"])
		self.assertTrue(any("annotated" in issue for issue in report["issues"]))
		read_base.assert_not_called()
		read_current.assert_not_called()

	def test_explicit_api_baseline_reports_inventory_failure_before_snapshot_io(self) -> None:
		with mock.patch.object(
			gf_maintenance,
			"run_frozen_maintenance_git",
			return_value=self._git_result(
				"10.0.0\ttag\tcommit\t" + "a" * 40 + "\n",
				stderr="warning: ignoring broken ref\n",
			),
		), mock.patch.object(
			gf_maintenance,
			"read_api_catalog_snapshot_from_git",
		) as read_base, mock.patch.object(
			gf_maintenance,
			"read_api_catalog_snapshot_from_workspace",
		) as read_current:
			report = gf_maintenance.api_baseline_diff(
				base_tag="10.0.0",
				version="11.0.0",
			)

		self.assertFalse(report["ok"])
		self.assertTrue(any("complete annotated SemVer tag inventory" in issue for issue in report["issues"]))
		self.assertFalse(any("Explicit API baseline tag" in issue for issue in report["issues"]))
		read_base.assert_not_called()
		read_current.assert_not_called()

	def test_frozen_git_forwards_bounded_io_options(self) -> None:
		process_authority = mock.Mock()
		process_authority.git.command.return_value.effective = ("git.exe", "for-each-ref")
		process_authority.git.environment.values.return_value = {"PATH": "fixture"}
		process_result = mock.Mock(
			process_boundary_quiescent=True,
			timed_out=False,
		)
		with mock.patch.object(
			gf_maintenance,
			"active_or_freeze_maintenance_process_authority",
			return_value=process_authority,
		), mock.patch.object(
			gf_maintenance,
			"run_supervised_process",
			return_value=process_result,
		) as supervisor:
			result = gf_maintenance.run_frozen_maintenance_git(
				["for-each-ref"],
				stdin_bytes=b"fixture input",
				max_stdout_characters=123,
				max_stderr_characters=45,
			)

		self.assertIs(result, process_result)
		supervisor.assert_called_once_with(
			["git.exe", "for-each-ref"],
			cwd=gf_maintenance.ROOT,
			timeout_seconds=30.0,
			environment={"PATH": "fixture"},
			stdin_bytes=b"fixture input",
			binary_output=False,
			binary_output_encoding="utf-8",
			text_errors="replace",
			max_stdout_characters=123,
			max_stderr_characters=45,
		)

	def test_api_baseline_tag_inventory_fails_closed_on_untrusted_output(self) -> None:
		valid_but_untrusted = "10.0.0\ttag\tcommit\t" + "a" * 40 + "\n"
		older_valid_tag = "9.0.0\ttag\tcommit\t" + "b" * 40 + "\n"
		cases = (
			("git failure with partial output", valid_but_untrusted, 1, "", False, False),
			("git warning with partial output", valid_but_untrusted, 0, "broken ref\n", False, False),
			("malformed row", "10.0.0\ttag\tcommit\n", 0, "", False, False),
			(
				"invalid peeled oid cannot fall back",
				"10.0.0\ttag\tcommit\tdeadbeef\n" + older_valid_tag,
				0,
				"",
				False,
				False,
			),
			("truncated stdout", valid_but_untrusted, 0, "", True, False),
		)
		for case_name, stdout, return_code, stderr, stdout_truncated, stderr_truncated in cases:
			with self.subTest(case_name=case_name), mock.patch.object(
				gf_maintenance,
				"run_frozen_maintenance_git",
				return_value=self._git_result(
					stdout,
					return_code,
					stderr=stderr,
					stdout_truncated=stdout_truncated,
					stderr_truncated=stderr_truncated,
				),
			):
				self.assertEqual(
					gf_maintenance.find_latest_semver_tag_before("11.0.0"),
					"",
				)

	def test_breaking_api_requires_api_changes_and_migration_categories(self) -> None:
		changed_only = self._changed_changelog(
			"## [未发布]",
			"Describe the pending release.",
		)
		complete = (
			changed_only
			+ "\n### 🔧 API 变动说明 (API Changes)\n\n"
			+ "- Describe the breaking API contract.\n"
			+ "\n### 📘 升级指南 (Migration Guide)\n\n"
			+ "- Describe how callers migrate.\n"
		)
		api_only = (
			changed_only
			+ "\n### 🔧 API 变动说明 (API Changes)\n\n"
			+ "- Describe the breaking API contract.\n"
		)
		migration_only = (
			changed_only
			+ "\n### 📘 升级指南 (Migration Guide)\n\n"
			+ "- Describe how callers migrate.\n"
		)
		empty_api_changes = (
			changed_only
			+ "\n### 🔧 API 变动说明 (API Changes)\n\n"
			+ "<!-- Intentionally invisible. -->\n"
			+ "\n### 📘 升级指南 (Migration Guide)\n\n"
			+ "- Describe how callers migrate.\n"
		)
		reports = {
			name: self._run_changelog_policy(
				text,
				version="11.0.0-dev.0",
				breaking_change_count=1,
			)
			for name, text in {
				"missing": changed_only,
				"missing_migration": api_only,
				"missing_api": migration_only,
				"empty": empty_api_changes,
				"complete": complete,
			}.items()
		}

		self.assertFalse(reports["missing"]["ok"])
		self.assertTrue(
			any(
				"API Changes" in issue and "Migration Guide" in issue
				for issue in reports["missing"]["issues"]
			)
		)
		self.assertTrue(any(
			"missing: 📘 升级指南 (Migration Guide)" in issue
			for issue in reports["missing_migration"]["issues"]
		))
		self.assertTrue(any(
			"missing: 🔧 API 变动说明 (API Changes)" in issue
			for issue in reports["missing_api"]["issues"]
		))
		self.assertFalse(reports["empty"]["ok"])
		self.assertTrue(any(
			"must not be empty" in issue
			for issue in reports["empty"]["issues"]
		))
		self.assertTrue(reports["complete"]["ok"], reports["complete"]["issues"])

	def test_stable_breaking_api_requires_migration_categories(self) -> None:
		changed_only = self._changed_changelog(
			"## [11.0.0] - 2026-08-31",
			"Describe the stable release.",
		)
		complete = (
			changed_only
			+ "\n### 🔧 API 变动说明 (API Changes)\n\n"
			+ "- Describe the breaking API contract.\n"
			+ "\n### 📘 升级指南 (Migration Guide)\n\n"
			+ "- Describe how callers migrate.\n"
		)
		missing_report = self._run_changelog_policy(
			changed_only,
			version="11.0.0",
			breaking_change_count=1,
		)
		complete_report = self._run_changelog_policy(
			complete,
			version="11.0.0",
			breaking_change_count=1,
		)

		self.assertFalse(missing_report["ok"])
		self.assertTrue(complete_report["ok"], complete_report["issues"])

	def test_breaking_waiver_preserves_migration_categories(self) -> None:
		changed_only = self._changed_changelog(
			"## [11.0.0] - 2026-08-31",
			"Describe the waived stable release.",
		)
		complete = (
			changed_only
			+ "\n### 🔧 API 变动说明 (API Changes)\n\n"
			+ "- Document the approved baseline false positive.\n"
			+ "\n### 📘 升级指南 (Migration Guide)\n\n"
			+ "- Explain why callers require no migration.\n"
		)
		missing_report = self._run_changelog_policy(
			changed_only,
			version="11.0.0",
			breaking_change_count=1,
			allow_breaking_api=True,
		)
		complete_report = self._run_changelog_policy(
			complete,
			version="11.0.0",
			breaking_change_count=1,
			allow_breaking_api=True,
		)

		self.assertFalse(missing_report["ok"])
		self.assertTrue(any(
			"API Changes" in issue and "Migration Guide" in issue
			for issue in missing_report["issues"]
		))
		self.assertTrue(complete_report["ok"], complete_report["issues"])

	def test_release_status_forwards_breaking_changelog_requirement(self) -> None:
		plugin_audit = {
			"version": "11.0.0",
			"missing_required_fields": [],
			"script_inside_addon": True,
			"script_exists": True,
			"script_has_tool": True,
			"script_extends_editor_plugin": True,
			"script_path": "addons/gf/plugin.gd",
			"required_files": {},
		}
		asset_store = {
			"fields": {
				"Current release version": "11.0.0",
				"Release tag": "11.0.0",
				"Source code URL": "https://github.com/C76GN/gf-framework",
			},
			"tags": ["framework"],
			"ai_disclose_reason": "",
		}
		for breaking_change_count, expected_categories in (
			(1, gf_maintenance.BREAKING_API_CHANGELOG_CATEGORIES),
			(0, ()),
		):
			with self.subTest(breaking_change_count=breaking_change_count), mock.patch.object(
				gf_maintenance.gf_credential_gate,
				"run_tracked_gate",
				return_value={"ok": True, "issues": []},
			), mock.patch.multiple(
				gf_maintenance,
				audit_plugin_cfg=mock.DEFAULT,
				git_lines=mock.DEFAULT,
				git_exit_code=mock.DEFAULT,
				read_unresolved_since_markers=mock.DEFAULT,
				read_future_since_markers=mock.DEFAULT,
				api_baseline_diff=mock.DEFAULT,
				read_asset_library_fields=mock.DEFAULT,
				read_asset_library_preview_todos=mock.DEFAULT,
				read_asset_store_metadata=mock.DEFAULT,
				read_extension_versions=mock.DEFAULT,
				audit_release_changelog=mock.DEFAULT,
			) as patched:
				patched["audit_plugin_cfg"].return_value = plugin_audit
				patched["git_lines"].return_value = []
				patched["git_exit_code"].return_value = 1
				patched["read_unresolved_since_markers"].return_value = []
				patched["read_future_since_markers"].return_value = []
				patched["api_baseline_diff"].return_value = {
					"ok": True,
					"base_tag": "10.0.0",
					"summary": {"breaking_change_count": breaking_change_count},
					"issues": [],
					"diff": {},
				}
				patched["read_asset_library_fields"].return_value = {
					"Asset Version": "11.0.0",
					"Download Commit/URL": "11.0.0",
					"Icon URL": "",
				}
				patched["read_asset_library_preview_todos"].return_value = []
				patched["read_asset_store_metadata"].return_value = asset_store
				patched["read_extension_versions"].return_value = []
				patched["audit_release_changelog"].return_value = {
					"versions": ["11.0.0"],
					"sections": [],
					"issues": [],
				}

				gf_maintenance.release_status(expected_version="11.0.0")

				patched["audit_release_changelog"].assert_called_once_with(
					"11.0.0",
					required_categories=expected_categories,
				)

	def test_nonbreaking_api_does_not_require_api_migration_categories(self) -> None:
		report = self._run_changelog_policy(
			self._changed_changelog(
				"## [未发布]",
				"Describe the pending release.",
			),
			version="11.0.0-dev.0",
			breaking_change_count=0,
		)

		self.assertTrue(report["ok"], report["issues"])


class InternalModuleDescriptorInventoryTests(unittest.TestCase):
	def test_package_boundary_observes_descriptor_and_candidate_path_changes(self) -> None:
		with tempfile.TemporaryDirectory(prefix="gf_package_live_") as temporary:
			root = Path(temporary)
			(root / "packages").mkdir()
			(root / "addons/gf/kernel").mkdir(parents=True)
			(root / "addons/gf/standard").mkdir()
			kernel = {
				"schema_version": 1, "id": "gf.kernel", "kind": "kernel",
				"dependencies": [], "paths": ["addons/gf/kernel/**"],
			}
			standard = {
				"schema_version": 1, "id": "gf.standard.fixture", "kind": "standard",
				"dependencies": ["gf.kernel"], "paths": ["addons/gf/kernel/**"],
			}
			(root / "packages/kernel.json").write_text(json.dumps(kernel), encoding="utf-8")
			standard_path = root / "packages/standard.json"
			standard_path.write_text(json.dumps(standard), encoding="utf-8")
			with mock.patch.object(gf_maintenance, "ROOT", root), mock.patch.object(
				gf_maintenance, "collect_package_manifest_paths",
				return_value={"paths": ["packages/kernel.json", "packages/standard.json"], "errors": []},
			):
				before = gf_maintenance.package_boundary()
				self.assertTrue(before["ok"], before["issues"])
				(root / "addons/gf/kernel/fixture.gd").write_text("extends RefCounted\n", encoding="utf-8")
				overlap = gf_maintenance.package_boundary()
				self.assertEqual([issue["kind"] for issue in overlap["issues"]], ["package_path_overlap"] * 2)
				standard["paths"] = ["addons/gf/standard/**"]
				standard_path.write_text(json.dumps(standard), encoding="utf-8")
				after = gf_maintenance.package_boundary()
				self.assertTrue(after["ok"], after["issues"])
				self.assertEqual(before["issues"], [])
				self.assertEqual(overlap["issue_count"], 2)

	def test_scan_failures_do_not_share_mutable_gate_issue_lists(self) -> None:
		scan_errors = [{"kind": "package_manifest_scan_failed", "severity": "error"}]
		with mock.patch.object(
			gf_maintenance, "collect_package_manifest_paths",
			return_value={"paths": [], "errors": scan_errors},
		), mock.patch.object(gf_maintenance, "load_package_manifest_record") as load:
			boundary = gf_maintenance.package_boundary()
			external = gf_maintenance.package_external_command_audit()
			load.assert_not_called()
		self.assertFalse(boundary["ok"])
		self.assertFalse(external["ok"])
		self.assertNotIn("kind_counts", boundary)
		boundary["issues"].append({"kind": "caller_annotation"})
		self.assertEqual(external["issues"], scan_errors)
		self.assertEqual(len(scan_errors), 1)

	def test_deleted_tracked_descriptors_are_excluded_from_the_worktree_inventory(
		self,
	) -> None:
		def read_paths(arguments: list[str]) -> dict[str, object]:
			if "--deleted" in arguments:
				paths = ["packages/presets/retired.json"]
			elif "--cached" in arguments:
				paths = [
					"packages/gf.kernel.json",
					"packages/presets/retired.json",
				]
			else:
				paths = ["packages/tools/gf.tool.fixture.json"]
			return {"paths": paths, "error": ""}

		with mock.patch.object(
			gf_maintenance,
			"read_git_paths",
			side_effect=read_paths,
		):
			result = gf_maintenance.collect_package_manifest_paths()

		self.assertEqual(
			result,
			{
				"paths": [
					"packages/gf.kernel.json",
					"packages/tools/gf.tool.fixture.json",
				],
				"errors": [],
			},
		)


class ProjectLayoutAuditRegressionTest(unittest.TestCase):
	def test_native_semantic_fixtures_are_owned_by_gdscript(self) -> None:
		# 嵌套的必需目录、Unicode、可移植正则和预算由原生工具套件覆盖，以同一规则实现为准。
		self.assertTrue((ROOT / "tests/gf_core/tools/project_layout/test_gf_project_layout_tool_package.gd").is_file())
		self.assertFalse(hasattr(gf_project_layout_profile, "parse_project_profile_strict_json"))


class ParallelNestedLogCollectionTests(unittest.TestCase):
	def test_windows_directory_authority_requests_data_access_with_no_delete_share(self) -> None:
		import ctypes

		kernel = mock.Mock()
		kernel.CreateFileW.return_value = ctypes.c_void_p(-1).value
		windows_runtime = ModuleType("msvcrt")
		with mock.patch.dict(sys.modules, {"msvcrt": windows_runtime}), mock.patch.object(
			ctypes, "WinDLL", return_value=kernel, create=True,
		), mock.patch.object(gf_path_security, "_NATIVE_OS_NAME", "nt"):
			for directory, access, flags in (
				(True, 0x81, 0x02200000),
				(False, 0x80000080, 0x08200000),
			):
				with self.subTest(directory=directory), self.assertRaises(gf_path_security.PinnedReadError):
					gf_path_security._windows_open_descriptor(ROOT, expect_directory=directory)
				arguments = kernel.CreateFileW.call_args.args
				self.assertEqual(arguments[1], access)
				self.assertEqual(arguments[2], 3 if directory else 1)
				self.assertEqual(arguments[4], 3)
				self.assertEqual(arguments[5], flags)

	def test_parallel_log_collector_fdopen_failure_releases_file_and_directory_handles(self) -> None:
		with self._fixture() as (source, destination, arguments):
			(source / "evidence.log").write_bytes(b"original evidence")
			descriptors: list[int] = []
			original_open_chain = gf_path_security._open_directory_chain

			def track_chain(parent):
				bindings = original_open_chain(parent)
				descriptors.extend(binding[1] for binding in bindings)
				return bindings

			def reject_fdopen(descriptor, *_args, **_kwargs):
				descriptors.append(descriptor)
				raise OSError("fixture fdopen failure")

			with mock.patch.object(gf_path_security, "_open_directory_chain", side_effect=track_chain), mock.patch.object(
				gf_maintenance.os, "fdopen", side_effect=reject_fdopen,
			):
				with self.assertRaisesRegex(OSError, "fixture fdopen failure"):
					gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)
			self.assertGreater(len(descriptors), 1)
			for descriptor in descriptors:
				with self.assertRaises(OSError):
					os.fstat(descriptor)
			self.assertEqual((source / "evidence.log").read_bytes(), b"original evidence")

	def test_parallel_log_collector_default_copy_budget_preserves_more_than_retention_limit(self) -> None:
		with self._fixture() as (source, destination, arguments):
			for index in range(gf_maintenance.DEFAULT_MAINTENANCE_LOG_MAX_FILES + 1):
				(source / f"{index:02d}.log").write_bytes(b"evidence")
			gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)
			self.assertEqual(len(list(destination.iterdir())), gf_maintenance.DEFAULT_MAINTENANCE_LOG_MAX_FILES + 1)
			self.assertTrue(all(path.read_bytes() == b"evidence" for path in destination.iterdir()))

	@contextlib.contextmanager
	def _fixture(self):
		with tempfile.TemporaryDirectory() as temporary:
			root = Path(temporary)
			source = root / "workspace/ai_analysis/godot_logs"
			destination = root / "retained/framework-integration"
			source.mkdir(parents=True)
			destination.mkdir(parents=True)
			arguments = {
				"containment_root": root / "workspace",
				"destination_containment_root": destination.parent,
				"expected_destination_identity": destination.lstat(),
				"expected_destination_containment_identity": destination.parent.lstat(),
			}
			yield source, destination, arguments

	def test_parallel_log_collector_preserves_nested_reports_and_empty_directories(self) -> None:
		with self._fixture() as (source, destination, arguments):
			(source / "editor/native").mkdir(parents=True)
			(source / "editor/empty").mkdir()
			payloads = {
				"top.log": b"top-level failure",
				"editor/result.json": b'{"ok": false}',
				"editor/native/stderr.log": b"actual native diagnostic",
			}
			for relative, payload in payloads.items():
				(source / relative).write_bytes(payload)
			before = {relative: (source / relative).stat() for relative in payloads}

			gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)

			self.assertTrue((destination / "editor/empty").is_dir())
			for relative, payload in payloads.items():
				self.assertEqual((destination / relative).read_bytes(), payload)
				self.assertEqual((source / relative).read_bytes(), payload)
				self.assertTrue(gf_maintenance.same_file_identity(before[relative], (source / relative).stat()))

	def test_parallel_log_collector_file_and_byte_budgets_cover_all_directories(self) -> None:
		for limits in ({"max_files": 1}, {"max_total_bytes": 5}):
			with self.subTest(limits=limits), self._fixture() as (source, destination, arguments):
				for relative in ("first/a.log", "second/b.log"):
					path = source / relative
					path.parent.mkdir()
					path.write_bytes(b"123")
				with self.assertRaises(ValueError):
					gf_maintenance.copy_parallel_log_tree(source, destination, **arguments, **limits)
				self.assertEqual(list(destination.iterdir()), [])

	def test_parallel_log_collector_empty_directories_consume_entry_and_depth_budgets(self) -> None:
		for limits in ({"max_entries": 2}, {"max_depth": 2}):
			with self.subTest(limits=limits), self._fixture() as (source, destination, arguments):
				(source / "one/two/three").mkdir(parents=True)
				with self.assertRaises(ValueError):
					gf_maintenance.copy_parallel_log_tree(source, destination, **arguments, **limits)
				self.assertEqual(list(destination.iterdir()), [])

	def test_parallel_log_collector_limits_require_positive_integers(self) -> None:
		with self._fixture() as (source, destination, arguments):
			for name in ("max_files", "max_entries", "max_depth", "max_total_bytes"):
				for value in (True, False, 0, -1, 1.5, "4", None):
					with self.subTest(name=name, value=value), self.assertRaises(ValueError):
						gf_maintenance.copy_parallel_log_tree(source, destination, **arguments, **{name: value})
			self.assertEqual(list(destination.iterdir()), [])

	def test_parallel_log_collector_rejects_reparse_entries_before_copying(self) -> None:
		with self._fixture() as (source, destination, arguments):
			(source / "nested").mkdir()
			(source / "nested/evidence.log").write_bytes(b"original")
			original_stat = os.stat
			reparse_path = str(gf_maintenance.extended_length_syscall_path(source / "nested"))

			def reparse_stat(path, *args, **kwargs):
				metadata = original_stat(path, *args, **kwargs)
				if str(path) == reparse_path:
					return mock.Mock(st_mode=metadata.st_mode, st_file_attributes=0x0400)
				return metadata

			with mock.patch.object(gf_maintenance.os, "stat", side_effect=reparse_stat):
				with self.assertRaisesRegex(ValueError, "reparse"):
					gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)
			self.assertEqual(list(destination.iterdir()), [])
			self.assertEqual((source / "nested/evidence.log").read_bytes(), b"original")

	def test_parallel_log_collector_rejects_entries_without_ordinary_identity(self) -> None:
		for directory in (True, False):
			with self.subTest(directory=directory), self._fixture() as (source, destination, arguments):
				entry = source / "entry"
				if directory:
					entry.mkdir()
				else:
					entry.write_bytes(b"original")
				original_stat = os.stat
				unknown_path = str(gf_maintenance.extended_length_syscall_path(entry))

				def unknown_stat(path, *args, **kwargs):
					metadata = original_stat(path, *args, **kwargs)
					if str(path) == unknown_path:
						return mock.Mock(st_mode=metadata.st_mode, st_file_attributes=0, st_dev=0, st_ino=0)
					return metadata

				with mock.patch.object(gf_maintenance.os, "stat", side_effect=unknown_stat):
					with self.assertRaisesRegex(ValueError, "ordinary identity"):
						gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)
				self.assertEqual(list(destination.iterdir()), [])

	def test_parallel_log_collector_rejects_link_entries_before_reading_targets(self) -> None:
		with self._fixture() as (source, destination, arguments):
			target = source.parent / "outside.log"
			target.write_bytes(b"outside sentinel")
			try:
				os.symlink(target, source / "linked.log")
			except (OSError, NotImplementedError) as error:
				self.skipTest(f"Native symlink creation is unavailable: {error}")
			with self.assertRaisesRegex(ValueError, "links"):
				gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)
			self.assertEqual(list(destination.iterdir()), [])
			self.assertEqual(target.read_bytes(), b"outside sentinel")

	def test_parallel_log_collector_rejects_directory_replacement_after_inventory(self) -> None:
		with self._fixture() as (source, destination, arguments):
			(source / "nested").mkdir()
			(source / "nested/evidence.log").write_bytes(b"original")
			original_read = gf_maintenance.read_bounded_regular_file_under_root

			def replace_directory(*args, **kwargs):
				(source / "nested").rename(source / "retired")
				(source / "nested").mkdir()
				(source / "nested/evidence.log").write_bytes(b"replacement")
				return original_read(*args, **kwargs)

			with mock.patch.object(gf_maintenance, "read_bounded_regular_file_under_root", side_effect=replace_directory):
				with self.assertRaisesRegex(ValueError, "source directory tree changed"):
					gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)
			self.assertEqual((source / "retired/evidence.log").read_bytes(), b"original")

	def test_parallel_log_collector_rejects_destination_directory_replacement_before_write(self) -> None:
		with self._fixture() as (source, destination, arguments):
			(source / "nested").mkdir()
			(source / "nested/evidence.log").write_bytes(b"original")
			original_read = gf_maintenance.read_bounded_regular_file_under_root

			def replace_destination(*args, **kwargs):
				payload = original_read(*args, **kwargs)
				(destination / "nested").rename(destination / "retired")
				(destination / "nested").mkdir()
				return payload

			with mock.patch.object(gf_maintenance, "read_bounded_regular_file_under_root", side_effect=replace_destination):
				with self.assertRaisesRegex(ValueError, "destination directory chain changed"):
					gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)
			self.assertFalse((destination / "nested/evidence.log").exists())
			self.assertEqual((source / "nested/evidence.log").read_bytes(), b"original")

	def test_parallel_log_collector_rechecks_source_file_after_copy(self) -> None:
		with self._fixture() as (source, destination, arguments):
			path = source / "evidence.log"
			path.write_bytes(b"original")
			original_read = gf_maintenance.read_bounded_regular_file_under_root

			def mutate_after_read(*args, **kwargs):
				payload = original_read(*args, **kwargs)
				path.write_bytes(b"modified after read")
				return payload

			with mock.patch.object(gf_maintenance, "read_bounded_regular_file_under_root", side_effect=mutate_after_read):
				with self.assertRaisesRegex(ValueError, "source file changed"):
					gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)

	def test_parallel_log_collector_preserves_existing_destination_files(self) -> None:
		with self._fixture() as (source, destination, arguments):
			(source / "evidence.log").write_bytes(b"source")
			(destination / "evidence.log").write_bytes(b"existing sentinel")
			with self.assertRaises(FileExistsError):
				gf_maintenance.copy_parallel_log_tree(source, destination, **arguments)
			self.assertEqual((destination / "evidence.log").read_bytes(), b"existing sentinel")


class FailedCheckRetryTests(unittest.TestCase):
	def test_owned_lsp_handshake_has_startup_margin_without_widening_diagnostic_deadlines(self):
		command = list(gf_maintenance.CHECK_DEFINITIONS["gdscript_lsp_diagnostics"])
		for option, expected in {
			"--request-timeout": "120", "--lsp-process-timeout": "600",
			"--per-file-timeout": "3", "--max-file-timeout": "12",
			"--timeout-retries": "2", "--fail-severity": "error,warning",
		}.items():
			self.assertEqual(command[command.index(option) + 1], expected)

	def _report(self) -> dict[str, object]:
		return {
			"ok": False,
			"suite": "full",
			"checks": ["godot_import", "gut", "docs"],
			"workspace_fingerprint": "b" * 64,
			"results": [
				{"name": "godot_import", "exit_code": 0, "timed_out": False, "execution": "subprocess"},
				{"name": "gut", "exit_code": 124, "timed_out": True, "execution": "subprocess"},
				{"name": "docs", "exit_code": 0, "timed_out": False, "execution": "in_process"},
			],
		}

	@contextlib.contextmanager
	def _saved_report(self, report=None):
		with tempfile.TemporaryDirectory() as temporary:
			root = Path(temporary)
			(root / "build").mkdir()
			path = root / "build/previous.json"
			path.write_text(json.dumps(self._report() if report is None else report), encoding="utf-8")
			yield root, path

	def test_retry_executes_failed_roots_and_fresh_dependencies_without_importing_passes(self):
		with self._saved_report() as (root, path), mock.patch.object(gf_maintenance, "ROOT", root):
			with mock.patch.object(gf_maintenance, "run_checks", return_value={
				"ok": True, "suite": "quick", "checks": ["godot_import", "gut"],
				"results": [{"name": "godot_import", "exit_code": 0}, {"name": "gut", "exit_code": 0}],
			}) as execute:
				result = gf_maintenance.retry_failed_checks(str(path), timeout_seconds=2400)
			self.assertEqual(execute.call_args.kwargs["checks"], ["gut"])
			self.assertEqual(execute.call_args.kwargs["expected_workspace_fingerprint"], "b" * 64)
			self.assertEqual(execute.call_args.kwargs["timeout_seconds"], 2400)
			self.assertEqual([item["name"] for item in result["results"]], ["godot_import", "gut"])
			self.assertFalse(result["retry"]["full_suite_passed"])
			self.assertFalse(result["retry"]["merge_evidence"])
			self.assertEqual(result["retry"]["reused_count"], 0)
			self.assertEqual(json.loads(path.read_text(encoding="utf-8")), self._report())

	def test_retry_includes_missing_and_blocked_checks(self):
		report = self._report()
		report["results"] = [{"name": "gut", "exit_code": 125, "timed_out": False, "execution": "blocked"}]
		with self._saved_report(report) as (root, path), mock.patch.object(gf_maintenance, "ROOT", root):
			with mock.patch.object(gf_maintenance, "run_checks", return_value={"ok": False}) as execute:
				gf_maintenance.retry_failed_checks(str(path))
			self.assertEqual(execute.call_args.kwargs["checks"], report["checks"])

	def test_retry_rejects_invalid_or_untrustworthy_reports_before_execution(self):
		for change in ("duplicate", "unknown", "cleanup", "contradictory", "bool_exit", "invalid_fingerprint", "list_execution", "dict_execution", "release"):
			with self.subTest(change=change):
				report = self._report()
				if change == "duplicate": report["results"].append(report["results"][0])
				elif change == "unknown": report["results"][1]["name"] = "workspace_snapshot_integrity"
				elif change == "cleanup": report["cleanup_errors"] = ["cleanup debt"]
				elif change == "contradictory": report["ok"] = True
				elif change == "bool_exit": report["results"][0]["exit_code"] = False
				elif change == "invalid_fingerprint": report["workspace_fingerprint"] = ""
				elif change == "list_execution": report["results"][0]["execution"] = []
				elif change == "dict_execution": report["results"][0]["execution"] = {}
				else: report["suite"] = "release"
				with self._saved_report(report) as (root, path), mock.patch.object(gf_maintenance, "ROOT", root):
					with mock.patch.object(gf_maintenance, "run_checks") as execute:
						result = gf_maintenance.retry_failed_checks(str(path))
					self.assertFalse(result["ok"])
					execute.assert_not_called()

	def test_retry_rejects_duplicate_json_keys_and_nonfinite_values(self):
		for text in ('{"ok": false, "ok": true}', '{"duration_seconds": NaN}', '{"duration_seconds": 1e999}'):
			with self.subTest(text=text), self._saved_report() as (root, path):
				path.write_text(text, encoding="utf-8")
				with mock.patch.object(gf_maintenance, "ROOT", root), mock.patch.object(gf_maintenance, "run_checks") as execute:
					result = gf_maintenance.retry_failed_checks(str(path))
				self.assertFalse(result["ok"])
				execute.assert_not_called()

	def test_retry_refuses_changed_source_before_any_check_dispatch(self):
		with mock.patch.object(gf_maintenance, "workspace_fingerprint", return_value={"fingerprint": "c" * 64}), mock.patch.object(
			gf_maintenance, "run_checks_with_active_snapshot"
		) as execute:
			result = gf_maintenance.run_checks(checks=["docs"], jobs=1, expected_workspace_fingerprint="b" * 64)
		self.assertFalse(result["ok"])
		self.assertEqual(result["results"][0]["name"], "validation_retry_source")
		execute.assert_not_called()

	def test_retry_current_catalog_recreates_artifact_dependencies_and_ignores_old_commands(self):
		report = self._report()
		report["results"][1]["command"] = ["untrusted-command-never-executed"]
		observed = []
		resolved_engine = str(Path(sys.executable).resolve())

		def succeed(name, command, timeout_seconds, _callback, **_kwargs):
			observed.append((name, command.effective))
			return gf_maintenance.CommandResult(
				name=name, command=list(command.effective), exit_code=0,
				stdout="", stderr="", timeout_seconds=timeout_seconds,
			)

		with self._saved_report(report) as (root, path), mock.patch.object(gf_maintenance, "ROOT", root):
			with patched_environment({
				"GF_GODOT_EXECUTABLE": str(root / "missing-godot"),
			}), mock.patch.object(
				gf_maintenance, "resolve_godot_executable", return_value=resolved_engine,
			), mock.patch.object(gf_maintenance, "workspace_fingerprint", return_value={"fingerprint": "b" * 64}), mock.patch.object(
				gf_maintenance, "run_command", side_effect=succeed
			):
				result = gf_maintenance.retry_failed_checks(str(path))
		self.assertTrue(result["ok"])
		self.assertEqual([name for name, _command in observed], ["godot_import", "gut"])
		self.assertEqual([command[0] for _name, command in observed], [resolved_engine, resolved_engine])
		self.assertNotIn("untrusted-command-never-executed", str(observed))
		self.assertNotIn("docs", [item["name"] for item in result["results"]])

	def test_retry_cli_cannot_overwrite_its_input_report(self):
		parser = gf_maintenance.build_maintenance_cli_parser()
		args = parser.parse_args(["--json-output", "build/previous.json", "check-retry", "--from-report", "build/previous.json"])
		with mock.patch.object(gf_maintenance, "retry_failed_checks") as execute, contextlib.redirect_stderr(io.StringIO()):
			with self.assertRaises(SystemExit):
				gf_maintenance.main(args, parser=parser)
		execute.assert_not_called()


if __name__ == "__main__":
	unittest.main()
