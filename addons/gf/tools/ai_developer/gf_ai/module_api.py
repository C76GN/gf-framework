"""Check direct GDScript references against each source module's public GF policy."""

from __future__ import annotations

from pathlib import Path
from typing import Any

from . import api_references, catalog, dependencies
from .paths import portable_ownership_path_identity, read_json_object, resolve_project_path, resource_path_identity


_INDEX_PATH = "addons/gf/tools/ai_developer/knowledge/api_index.json"
_SAMPLE_LIMIT = 8
_CASES = ("allowed", "violation", "unresolved")


def validate_rules(modules: list[dict[str, Any]]) -> list[dict[str, str]]:
	"""Validate user intent before interpreting source files or applying exceptions."""
	if not any("gf_api" in module for module in modules):
		return []
	names = api_references.public_symbols(catalog.load_api_index())
	issues: list[dict[str, str]] = []
	for index, module in enumerate(modules):
		if "gf_api" not in module:
			continue
		path = f"$.architecture.modules[{index}].gf_api"
		rule = module["gf_api"]
		if module["ownership"] == "generated":
			issues.append(_issue("gf_api_generated_module", path, "Generated roots do not supply audited source."))
		allowed, denied = set(rule.get("allow", [])), set(rule.get("deny", []))
		for name in sorted(allowed | denied):
			if name not in names:
				issues.append(_issue("unknown_gf_api_symbol", path, f"Unknown or inaccessible GF symbol: {name}."))
			if name in allowed and any(parent in denied for parent in _prefixes(name)):
				issues.append(_issue("gf_api_policy_overlap", path, f"Conflicting permission for {name}."))
	return issues


def _prefixes(name: str) -> list[str]:
	parts = name.split(".")
	return [".".join(parts[:end]) for end in range(1, min(3, len(parts)) + 1)]


def _issue(code: str, path: str, message: str, *, severity: str = "error") -> dict[str, str]:
	return {"severity": severity, "code": code, "path": path, "message": message}


def _installed_digest(project: Path, index: dict[str, Any]) -> str:
	"""A version string alone cannot distinguish builds of the development branch."""
	try:
		path = resolve_project_path(project, _INDEX_PATH, must_exist=True)
		installed = read_json_object(path)
		if not catalog.api_index_issues(installed) and installed.get("framework_version") == index.get("framework_version"):
			return str(installed["source_digest"])
	except (OSError, ValueError, UnicodeError):
		pass
	return ""


class ModuleApiAudit:
	"""Fold bounded evidence from the package scan before its presentation limits."""

	def __init__(
		self, project: Path, contract: dict[str, Any], index: dict[str, Any], *, catalog_ready: bool,
	) -> None:
		modules = contract.get("architecture", {}).get("modules", [])
		self.rules = {
			m["id"]: {key: set(m["gf_api"].get(key, [])) for key in ("allow", "deny")}
			| {
				"default": m["gf_api"]["default"], "mode": m["gf_api"].get("mode", "strict"),
				"owners_with_exceptions": {name.partition(".")[0] for name in m["gf_api"].get("allow", [])},
			}
			for m in modules if "gf_api" in m
		}
		self.modules: dict[str, dict[str, Any]] = {}
		self.digest = ""
		self.ready = False
		if not self.rules:
			return
		self.plan = dependencies.TargetOwnershipPlan(modules, contract["framework"].get("adapter_boundaries", []))
		self.digest = _installed_digest(project, index) if catalog_ready else ""
		self.ready = bool(self.digest and self.digest == index.get("source_digest"))
		self.roots = {
			portable_ownership_path_identity(r.resource_root): r.owner_id
			for r in self.plan.roots if r.owner_id in self.rules
		}
		self.incomplete: set[str] = set()
		for module_id in sorted(self.rules):
			stats: dict[str, Any] = {
				"module": module_id, "mode": self.rules[module_id]["mode"],
				"scanned_scripts": 0, "ignored_directories": 0,
				"coverage_issues": [], "evidence_truncated": False,
			}
			for case in _CASES:
				stats[case + "_count"] = 0
				stats[case] = []
			self.modules[module_id] = stats

	def source_module(self, path: str) -> str:
		if not self.rules:
			return ""
		owner = self.plan.ownership_of(path)
		return owner.owner_id if owner and owner.source_module and owner.owner_id in self.rules else ""

	def contains_audited_root(self, identity: str) -> bool:
		"""Allow traversing a normally skipped ancestor only towards an opted-in root."""
		return bool(self.rules and identity) and any(root.startswith(identity + "/") for root in self.roots)

	def ignored(self, path: str) -> None:
		module = self.source_module(path)
		if module:
			self.modules[module]["ignored_directories"] += 1

	def missed(self, path: str) -> None:
		"""A missed ancestor affects its descendants, never a completed sibling root."""
		if not self.rules:
			return
		identity = resource_path_identity(path)
		if not identity:
			self.incomplete.update(self.rules)
			return
		module = self.source_module(path)
		if module:
			self.incomplete.add(module)
		else:
			self.incomplete.update(name for root, name in self.roots.items() if root.startswith(identity + "/"))

	def begin_script(self, path: str) -> str:
		module = self.source_module(path)
		if module:
			self.modules[module]["scanned_scripts"] += 1
		return module

	def observe(
		self, module: str, path: str, reference: api_references.Reference, package: str, package_policy: str,
	) -> None:
		if not module or not self.ready:
			return
		stats = self.modules[module]
		rule = self.rules[module]
		name = reference.confirmed_symbol
		if reference.uncertainty:
			self._record(stats, path, reference, package, "unresolved", reference.symbol, reference.uncertainty)
			if not name:
				return
		denied = next((part for part in _prefixes(name) if part in rule["deny"]), "")
		if package_policy != "allowed":
			case, reason = "violation", "package_usage"
		elif denied:
			case, reason = "violation", "deny:" + denied
		elif reference.uncertainty:
			# A permitted target is possible. Never count an unresolved reference as allowed.
			if rule["default"] == "allow" or name in rule["allow"] or name in rule["owners_with_exceptions"]:
				return
			case, reason = "violation", "default_deny"
		elif name in rule["allow"]:
			case, reason = "allowed", "allow:" + name
		elif rule["default"] == "allow":
			case, reason = "allowed", "default_allow"
		else:
			case, reason = "violation", "default_deny"
		self._record(stats, path, reference, package, case, name, reason)

	@staticmethod
	def _record(
		stats: dict[str, Any], path: str, reference: api_references.Reference, package: str,
		case: str, name: str, reason: str,
	) -> None:
		stats[case + "_count"] += 1
		if len(stats[case]) < _SAMPLE_LIMIT:
			stats[case].append({
				"source_path": path, "line": reference.line, "symbol": name[:256],
				"package_id": package, "reason": reason,
			})
		else:
			stats["evidence_truncated"] = True

	def finish(self, root_states: dict[str, str]) -> dict[str, Any]:
		for module, stats in self.modules.items():
			issues = stats["coverage_issues"]
			if not self.ready:
				issues.append("catalog_mismatch")
			if module in self.incomplete:
				issues.append("source_scan_incomplete")
			if self.plan.unsafe_path_count or self.plan.missing_root_count:
				issues.append("invalid_ownership")
			for root in self.plan.roots:
				if root.owner_id == module and root_states.get(root.resource_root) != "ready":
					issues.append("root_unavailable:" + root.resource_root)
			stats["complete"] = not issues and not stats["unresolved_count"]
			if issues or stats["violation_count"] or (stats["unresolved_count"] and stats["mode"] == "strict"):
				stats["status"] = "blocked"
			elif stats["unresolved_count"]:
				stats["status"] = "passed_with_unresolved"
			else:
				stats["status"] = "passed"
		return {
			"enabled": bool(self.rules), "installed_digest": self.digest,
			"complete": bool(self.rules) and all(s["complete"] for s in self.modules.values()),
			"modules": list(self.modules.values()),
		}


def drift_issues(analysis: dict[str, Any]) -> list[dict[str, str]]:
	"""A coverage failure and confirmed violations can coexist."""
	issues: list[dict[str, str]] = []
	for stats in analysis["modules"]:
		module = stats["module"]
		unresolved_severity = "warning" if stats["mode"] == "report" else "error"
		for case in ("violation", "unresolved"):
			for hit in stats[case]:
				issues.append(_issue(
					"module_gf_api_" + case, hit["source_path"],
					f"{module}: {hit['symbol']} at {hit['source_path']}:{hit['line']} ({hit['reason']}).",
					severity=unresolved_severity if case == "unresolved" else "error",
				))
		if not stats["complete"]:
			issues.append(_issue(
				"module_gf_api_incomplete", "$.architecture.modules",
				f"{module} ({stats['status']}): {stats['unresolved_count']} unresolved reference(s), "
				f"coverage: {stats['coverage_issues']}.",
				severity="error" if stats["coverage_issues"] else unresolved_severity,
			))
	return issues
