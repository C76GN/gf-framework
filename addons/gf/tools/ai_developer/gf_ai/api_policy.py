"""Bounded project-source observations against the declared GF package policy."""

from __future__ import annotations

import os
import stat
from pathlib import Path
from typing import Any

from . import api_references, catalog, module_api
from .constants import DEFAULT_SOURCE_EXCLUSIONS, PROJECT_METADATA_DIRECTORIES
from .paths import (
	canonical_json_bytes,
	is_reserved_framework_resource_path,
	normalize_portable_resource_path,
	portable_ownership_path_identity,
	read_bounded_bytes,
	resource_path_identity,
	sha256_bytes,
)


SOURCE_DOMAINS = ("runtime", "test", "tool", "editor")
OBSERVATION_DOMAINS = (*SOURCE_DOMAINS, "unknown")
MAX_PROJECT_SCRIPTS = 20_000
MAX_SCRIPT_BYTES = 2 * 1024 * 1024
MAX_SOURCE_SCAN_BYTES = 128 * 1024 * 1024
MAX_SOURCE_SCAN_ENTRIES = 100_000
MAX_OBSERVATION_EVIDENCE = 200
MAX_ACTIONABLE_EVIDENCE = 200
MAX_ADVISORY_EVIDENCE = 100
MAX_CATALOG_ISSUES = 20


def analyze_api_package_policy(
	project_root: Path,
	contract_result: dict[str, Any],
	*,
	api_index: dict[str, Any] | None = None,
	project_source: str | None = None,
	max_scripts: int = MAX_PROJECT_SCRIPTS,
	max_script_bytes: int = MAX_SCRIPT_BYTES,
	max_source_bytes: int = MAX_SOURCE_SCAN_BYTES,
	max_entries: int = MAX_SOURCE_SCAN_ENTRIES,
) -> dict[str, Any]:
	"""Map bounded exact public API tokens to package-policy observations."""
	catalog_error = ""
	if api_index is None:
		try:
			api_index = catalog.load_api_index()
		except (OSError, UnicodeDecodeError, ValueError) as exc:
			api_index = {}
			catalog_error = str(exc)
	catalog_issues = catalog.api_index_issues(api_index)
	project_version = catalog.project_framework_version(project_root)
	index_version = str(api_index.get("framework_version", ""))
	if not project_version:
		catalog_issues.append("GF Framework is not installed or addons/gf/plugin.cfg has no version.")
	elif index_version and project_version != index_version:
		catalog_issues.append(f"GF API catalog does not match installed framework: {index_version} != {project_version}.")
	if catalog_error:
		catalog_issues.insert(0, catalog_error)
	catalog_issues = list(dict.fromkeys(catalog_issues))

	contract_valid = bool(contract_result.get("ok"))
	contract_data = contract_result.get("contract", {})
	if not contract_valid or not isinstance(contract_data, dict):
		contract_data = {}
	framework = contract_data.get("framework", {})
	if not isinstance(framework, dict):
		framework = {}
	architecture = contract_data.get("architecture", {})
	if not isinstance(architecture, dict):
		architecture = {}
	usage = framework.get("package_usage", {})
	declared_allowed = _string_set(usage.get("allowed"))
	forbidden = _string_set(usage.get("forbidden"))
	allowed = set() if catalog_issues else _package_closure(declared_allowed, api_index)
	owners = {} if catalog_issues else _public_owner_records(api_index)
	excluded_root_identities = _generated_root_identities(contract_result, architecture)
	audit = module_api.ModuleApiAudit(
		project_root, contract_data, api_index, catalog_ready=not catalog_issues,
	)
	domain_roots, domain_root_states, domain_root_pins = _source_domain_roots(
		project_root,
		architecture,
		excluded_root_identities,
		audit=audit,
	)
	scan = _scan_sources(
		project_root,
		owners,
		domain_roots,
		allowed,
		forbidden,
		excluded_root_identities,
		audit=audit,
		resolver=api_references.Resolver(project_root, project_source, api_index if not catalog_issues else {}),
		max_scripts=max_scripts,
		max_script_bytes=max_script_bytes,
		max_source_bytes=max_source_bytes,
		max_entries=max_entries,
		contract_ready=contract_valid,
		policy_ready=contract_valid and not catalog_issues,
	)
	_post_roots, post_domain_root_states, post_domain_root_pins = _source_domain_roots(
		project_root,
		architecture,
		excluded_root_identities,
		audit=audit,
	)
	if domain_root_states != post_domain_root_states or domain_root_pins != post_domain_root_pins:
		post_by_root = {item["root"]: item for item in post_domain_root_states}
		for state in domain_root_states:
			post = post_by_root.get(state["root"])
			if post != state or domain_root_pins.get(state["root"]) != post_domain_root_pins.get(state["root"]):
				state["status"] = "drifted"
	root_incomplete = any(item["status"] != "ready" for item in domain_root_states)
	source_complete = bool(scan["source_scan_complete"]) and not root_incomplete
	if catalog_issues:
		status = "catalog_invalid"
	elif not contract_valid:
		status = "contract_invalid"
	elif not source_complete:
		status = "partial"
	else:
		status = "complete"

	observation_count = int(scan.pop("observation_count"))
	actionable_count = int(scan.pop("actionable_count"))
	advisory_count = int(scan.pop("advisory_count"))
	observations = [_without_order(item) for item in scan.pop("observation_evidence")]
	actionable = [_without_order(item) for item in scan.pop("actionable_evidence")]
	advisories = [_without_order(item) for item in scan.pop("advisory_evidence")]
	domain_counts = scan.pop("domain_counts")
	domain_summaries: list[dict[str, Any]] = []
	for domain in OBSERVATION_DOMAINS:
		counts = domain_counts[domain]
		domain_summaries.append({
			"domain": domain,
			"observation_count": counts["observation_count"],
			"allowed_count": counts["allowed_count"],
			"outside_policy_count": counts["outside_policy_count"],
			"forbidden_count": counts["forbidden_count"],
			"unclassified_count": counts["unclassified_count"],
			"actionable_count": counts["actionable_count"],
			"advisory_count": counts["advisory_count"],
		})

	root_states = {
		item.resource_root: _source_root_status(project_root, item.resource_root, excluded_root_identities, audited=True)
		for item in audit.plan.roots if item.owner_id in audit.rules
	} if audit.rules else {}
	identity = _catalog_identity(api_index)
	return {
		"status": status,
		"complete": status == "complete",
		"catalog": identity,
		"module_api_analysis": audit.finish(root_states),
		"catalog_issue_count": len(catalog_issues),
		"catalog_issues_truncated": len(catalog_issues) > MAX_CATALOG_ISSUES,
		"catalog_issues": catalog_issues[:MAX_CATALOG_ISSUES],
		"contract_issue_count": int(contract_result.get("error_count", 0)),
		"declared_usage_packages": sorted(declared_allowed),
		"allowed_packages": sorted(allowed),
		"forbidden_usage_packages": sorted(forbidden),
		"source_domains": domain_root_states,
		"domains": domain_summaries,
		"observation_count": observation_count,
		"observations_truncated": observation_count > len(observations),
		"observations": observations,
		"actionable_count": actionable_count,
		"actionable_observations_truncated": actionable_count > len(actionable),
		"actionable_observations": actionable,
		"advisory_count": advisory_count,
		"advisories_truncated": advisory_count > len(advisories),
		"advisories": advisories,
		**scan,
	}


def _scan_sources(
	project_root: Path,
	owners: dict[str, dict[str, str]],
	domain_roots: tuple[tuple[str, str, int], ...],
	allowed: set[str],
	forbidden: set[str],
	excluded_root_identities: frozenset[str],
	*,
	audit: module_api.ModuleApiAudit,
	resolver: api_references.Resolver,
	max_scripts: int,
	max_script_bytes: int,
	max_source_bytes: int,
	max_entries: int,
	contract_ready: bool,
	policy_ready: bool,
) -> dict[str, Any]:
	script_count = 0
	scanned_script_count = 0
	scanned_script_bytes = 0
	source_entry_count = 0
	test_script_count = 0
	skipped_large_script_count = 0
	unreadable_script_count = 0
	unsafe_script_path_count = 0
	unsafe_directory_count = 0
	invalid_gdignore_count = 0
	ignored_directory_count = 0
	truncated = False
	truncation_reason = ""
	observation_count = 0
	actionable_count = 0
	advisory_count = 0
	observations: list[dict[str, Any]] = []
	actionable: list[dict[str, Any]] = []
	advisories: list[dict[str, Any]] = []
	domain_counts = {
		domain: {
			"observation_count": 0,
			"allowed_count": 0,
			"outside_policy_count": 0,
			"forbidden_count": 0,
			"unclassified_count": 0,
			"actionable_count": 0,
			"advisory_count": 0,
		}
		for domain in OBSERVATION_DOMAINS
	}
	runtime_classes: set[str] = set()
	test_classes: set[str] = set()
	walked_directory_pins: dict[Path, tuple[int, int, int, int, int]] = {}
	gdignore_pins: dict[Path, tuple[int, int, int, int, int]] = {}
	script_pins: dict[Path, tuple[int, int, int, int, int]] = {}
	pending_directories = [project_root]
	restricted_ancestors: set[Path] = set()

	while pending_directories and not truncated:
		current_path = pending_directories.pop()
		current_resource = _canonical_source_path(project_root, current_path)
		if current_path == project_root:
			current_resource = "res://"
		current_pin = _directory_snapshot(project_root, current_path)
		if current_pin is None:
			audit.missed(current_resource)
			unsafe_directory_count += 1
			continue
		walked_directory_pins[current_path] = current_pin
		if not current_resource:
			audit.missed(current_resource)
			unsafe_directory_count += 1
			continue
		marker = current_path / ".gdignore"
		try:
			marker.lstat()
		except FileNotFoundError:
			pass
		except OSError:
			audit.missed(current_resource)
			invalid_gdignore_count += 1
			continue
		else:
			marker_pin = _regular_snapshot(project_root, marker)
			if marker_pin is not None:
				gdignore_pins[marker] = marker_pin
				audit.ignored(current_resource)
				ignored_directory_count += 1
				continue
			audit.missed(current_resource)
			invalid_gdignore_count += 1
			continue
		entry_names: list[str] = []
		try:
			with os.scandir(current_path) as iterator:
				for entry in iterator:
					if source_entry_count >= max_entries:
						truncated = True
						truncation_reason = "entry_budget"
						break
					source_entry_count += 1
					entry_names.append(entry.name)
		except OSError:
			audit.missed(current_resource)
			unsafe_directory_count += 1
			continue
		if truncated:
			break
		entry_names.sort()
		if ".gdignore" in entry_names:
			marker_pin = _regular_snapshot(project_root, marker)
			if marker_pin is not None:
				gdignore_pins[marker] = marker_pin
				audit.ignored(current_resource)
				ignored_directory_count += 1
				continue
			audit.missed(current_resource)
			invalid_gdignore_count += 1
			continue

		safe_directories: list[str] = []
		script_names: list[str] = []
		for name in entry_names:
			candidate = current_path / name
			resource_path = _canonical_source_path(project_root, candidate)
			identity = resource_path_identity(resource_path)
			if current_path in restricted_ancestors or name.casefold() in DEFAULT_SOURCE_EXCLUSIONS:
				if not audit.source_module(resource_path):
					if not audit.contains_audited_root(identity):
						continue
					restricted_ancestors.add(candidate)
			if is_reserved_framework_resource_path(resource_path):
				continue
			if identity in excluded_root_identities:
				continue
			try:
				metadata = candidate.lstat()
			except OSError:
				audit.missed(resource_path or current_resource)
				unsafe_directory_count += 1
				continue
			if _is_link_or_reparse(candidate, metadata):
				if name.casefold().endswith(".gd"):
					script_names.append(name)
				else:
					audit.missed(resource_path or current_resource)
					unsafe_directory_count += 1
				continue
			if stat.S_ISREG(metadata.st_mode):
				if name.casefold().endswith(".gd"):
					script_names.append(name)
				continue
			# A worktree or submodule can have an ordinary .git pointer file.
			if name.casefold() in PROJECT_METADATA_DIRECTORIES:
				audit.missed(resource_path)
				continue
			if not stat.S_ISDIR(metadata.st_mode):
				if name.casefold().endswith(".gd"):
					script_names.append(name)
				continue
			if not resource_path or not identity or not _safe_directory_path(project_root, candidate):
				audit.missed(resource_path or current_resource)
				unsafe_directory_count += 1
				continue
			safe_directories.append(name)
		for name in reversed(safe_directories):
			pending_directories.append(current_path / name)

		for file_name in script_names:
			path = current_path / file_name
			source_path = _canonical_source_path(project_root, path)
			identity = resource_path_identity(source_path)
			if not source_path or not identity or is_reserved_framework_resource_path(source_path):
				audit.missed(source_path or current_resource)
				unsafe_script_path_count += 1
				continue
			if identity in excluded_root_identities:
				continue
			if script_count >= max_scripts:
				truncated = True
				truncation_reason = "script_count"
				break
			script_count += 1
			domain = _source_domain(identity, domain_roots) if contract_ready else "unknown"
			if domain == "test":
				test_script_count += 1
			before_pin = _regular_snapshot(project_root, path)
			if before_pin is None:
				audit.missed(source_path)
				unsafe_script_path_count += 1
				continue
			file_size = before_pin[3]
			if file_size > max_script_bytes:
				audit.missed(source_path)
				skipped_large_script_count += 1
				continue
			if scanned_script_bytes + file_size > max_source_bytes:
				truncated = True
				truncation_reason = "byte_budget"
				break
			scanned_script_bytes += file_size
			try:
				raw = read_bounded_bytes(path, max(file_size, 1))
			except ValueError as exc:
				audit.missed(source_path)
				if "linked or reparsed" in str(exc).casefold() or "regular file" in str(exc).casefold():
					unsafe_script_path_count += 1
				else:
					unreadable_script_count += 1
				continue
			after_pin = _regular_snapshot(project_root, path)
			if after_pin is None or after_pin != before_pin or len(raw) != file_size:
				audit.missed(source_path)
				unsafe_script_path_count += 1
				continue
			script_pins[path] = after_pin
			try:
				text = raw.decode("utf-8", errors="strict")
			except UnicodeDecodeError:
				audit.missed(source_path)
				unreadable_script_count += 1
				continue
			scanned_script_count += 1
			module = audit.begin_script(source_path)
			reader = resolver if module and audit.ready else resolver.sources
			for occurrence, reference in enumerate(reader.references(text, source_path)):
				# A conflicting binding can have the same spelling as a public owner.
				# Only a proven origin may contribute to package policy.
				owner = owners.get(reference.owner) if reference.confirmed_symbol or reference.uncertainty == "string_literal" else None
				if reference.uncertainty == "string_literal" or (owner is None and not policy_ready):
					reason = "unclassified_identifier"
					if reference.uncertainty == "string_literal":
						reason = "dynamic_api_reference" if owner is not None else "unknown_dynamic_gf_symbol"
					advisory_count += 1
					domain_counts[domain]["advisory_count"] += 1
					if len(advisories) < MAX_ADVISORY_EVIDENCE:
						advisories.append({
							"source_path": source_path, "line": reference.line, "source_domain": domain,
							"symbol": reference.symbol, "reason": reason, "_occurrence": occurrence,
						})
					continue
				if owner is None:
					audit.observe(module, source_path, reference, "", "unclassified")
					continue
				package_id = owner["package_id"]
				if not policy_ready:
					policy = "unclassified"
				elif package_id in forbidden:
					policy = "forbidden"
				elif package_id in allowed:
					policy = "allowed"
				else:
					policy = "outside_policy"
				audit.observe(module, source_path, reference, package_id, policy)
				observation_count += 1
				domain_counts[domain]["observation_count"] += 1
				domain_counts[domain][policy + "_count"] += 1
				candidate = {
					"source_path": source_path,
					"line": reference.line,
					"source_domain": domain,
					"owner_kind": owner["owner_kind"],
					"owner_name": reference.owner,
					"package_id": package_id,
					"policy": policy,
					"_occurrence": occurrence,
				}
				if len(observations) < MAX_OBSERVATION_EVIDENCE:
					observations.append(candidate)
				if policy in ("outside_policy", "forbidden"):
					actionable_count += 1
					domain_counts[domain]["actionable_count"] += 1
					if len(actionable) < MAX_ACTIONABLE_EVIDENCE:
						actionable.append(candidate)
				if owner["owner_kind"] == "class":
					if domain in ("runtime", "unknown"):
						runtime_classes.add(reference.owner)
					elif domain == "test":
						test_classes.add(reference.owner)
		if truncated:
			break

	if truncated:
		audit.missed(current_resource)
		for pending in pending_directories:
			audit.missed(_canonical_source_path(project_root, pending))

	observations.sort(key=lambda item: (
		item["source_path"], item["line"], item["_occurrence"], item["owner_kind"], item["owner_name"]
	))
	advisories.sort(key=lambda item: (
		item["source_path"], item["line"], item["_occurrence"], item["symbol"]
	))
	directory_identity_drift_count = 0
	for pins, snapshot_fn in ((walked_directory_pins, _directory_snapshot), (gdignore_pins, _regular_snapshot)):
		for path, pin in pins.items():
			if snapshot_fn(project_root, path) != pin:
				directory_identity_drift_count += 1
				directory = path.parent if path.name == ".gdignore" else path
				audit.missed(_canonical_source_path(project_root, directory) if directory != project_root else "res://")
	script_identity_drift_count = 0
	for path, pin in script_pins.items():
		if _regular_snapshot(project_root, path) != pin:
			script_identity_drift_count += 1
			audit.missed(_canonical_source_path(project_root, path))
	complete = not truncated and not any((
		skipped_large_script_count,
		unreadable_script_count,
		unsafe_script_path_count,
		unsafe_directory_count,
		invalid_gdignore_count,
		directory_identity_drift_count,
		script_identity_drift_count,
	))
	return {
		"script_count": script_count,
		"scanned_script_count": scanned_script_count,
		"scanned_script_bytes": scanned_script_bytes,
		"source_entry_count": source_entry_count,
		"test_script_count": test_script_count,
		"source_scan_truncated": truncated,
		"source_scan_truncation_reason": truncation_reason,
		"source_scan_complete": complete,
		"skipped_large_script_count": skipped_large_script_count,
		"unreadable_script_count": unreadable_script_count,
		"unsafe_script_path_count": unsafe_script_path_count,
		"unsafe_directory_count": unsafe_directory_count,
		"invalid_gdignore_count": invalid_gdignore_count,
		"ignored_directory_count": ignored_directory_count,
		"directory_identity_drift_count": directory_identity_drift_count,
		"script_identity_drift_count": script_identity_drift_count,
		"gf_api_usage": sorted(runtime_classes),
		"test_gf_api_usage": sorted(test_classes),
		"observation_count": observation_count,
		"actionable_count": actionable_count,
		"advisory_count": advisory_count,
		"observation_evidence": observations,
		"actionable_evidence": actionable,
		"advisory_evidence": advisories,
		"domain_counts": domain_counts,
	}


def _source_domain_roots(
	project_root: Path,
	architecture: dict[str, Any],
	excluded_root_identities: frozenset[str] = frozenset(),
	*,
	audit: module_api.ModuleApiAudit | None = None,
) -> tuple[
	tuple[tuple[str, str, int], ...],
	list[dict[str, str]],
	dict[str, tuple[int, int, int, int, int]],
]:
	declarations = architecture.get("source_domains", [])
	if not isinstance(declarations, list):
		declarations = []
	roots: list[tuple[str, str, int]] = []
	states: list[dict[str, str]] = []
	pins: dict[str, tuple[int, int, int, int, int]] = {}
	for declaration in declarations:
		if not isinstance(declaration, dict):
			continue
		root = str(declaration.get("root", ""))
		domain = str(declaration.get("domain", ""))
		identity = portable_ownership_path_identity(root)
		depth = len(root.removeprefix("res://").split("/")) if identity else 0
		roots.append((identity, domain, depth))
		status = _source_root_status(
			project_root, root, excluded_root_identities, audited=bool(audit and audit.source_module(root)),
		)
		states.append({"root": root, "domain": domain, "status": status})
		if status == "ready":
			relative = root.removeprefix("res://")
			pin = _directory_snapshot(project_root, project_root / Path(*relative.split("/")))
			if pin is not None:
				pins[root] = pin
	roots.sort(key=lambda item: (-item[2], item[0], item[1]))
	states.sort(key=lambda item: (portable_ownership_path_identity(item["root"]), item["domain"]))
	return tuple(roots), states, pins


def _source_root_status(
	project_root: Path,
	root: str,
	excluded_root_identities: frozenset[str],
	*,
	audited: bool = False,
) -> str:
	identity = portable_ownership_path_identity(root)
	if not identity or is_reserved_framework_resource_path(root):
		return "unsafe"
	parts = [part.casefold() for part in root.removeprefix("res://").split("/")]
	excluded = PROJECT_METADATA_DIRECTORIES if audited else DEFAULT_SOURCE_EXCLUSIONS
	if any(part in excluded for part in parts):
		return "excluded"
	if any(identity == generated or identity.startswith(generated + "/") for generated in excluded_root_identities):
		return "generated"
	relative = root.removeprefix("res://")
	path = project_root / Path(*relative.split("/"))
	if not path.exists():
		return "missing"
	if not path.is_dir():
		return "not_directory"
	if not _safe_directory_path(project_root, path):
		return "unsafe"
	current = path
	while True:
		marker = current / ".gdignore"
		try:
			marker.lstat()
		except FileNotFoundError:
			pass
		except OSError:
			return "unsafe"
		else:
			return "ignored" if _safe_regular_path(project_root, marker) else "unsafe"
		if current == project_root:
			break
		try:
			current = current.parent
		except OSError:
			return "unsafe"
	return "ready"


def _source_domain(
	source_identity: str,
	domain_roots: tuple[tuple[str, str, int], ...],
) -> str:
	for root_identity, domain, _depth in domain_roots:
		if source_identity == root_identity or source_identity.startswith(root_identity + "/"):
			return domain
	return "runtime"


def _generated_root_identities(
	contract_result: dict[str, Any],
	architecture: dict[str, Any],
) -> frozenset[str]:
	if not contract_result.get("ok"):
		return frozenset()
	result: set[str] = set()
	modules = architecture.get("modules", [])
	if not isinstance(modules, list):
		return frozenset()
	for module in modules:
		if not isinstance(module, dict) or module.get("ownership") != "generated":
			continue
		for root in module.get("roots", []):
			if isinstance(root, str):
				identity = portable_ownership_path_identity(root)
				if identity:
					result.add(identity)
	return frozenset(result)


def _public_owner_records(api_index: dict[str, Any]) -> dict[str, dict[str, str]]:
	result: dict[str, dict[str, str]] = {}
	for owner_kind, field in (("class", "classes"), ("autoload", "autoloads")):
		records = api_index.get(field, {})
		if not isinstance(records, dict):
			continue
		for owner_name, record in records.items():
			if not isinstance(owner_name, str) or not isinstance(record, dict):
				continue
			if record.get("visibility") != "public":
				continue
			package_id = record.get("package_id")
			if isinstance(package_id, str) and package_id:
				result[owner_name] = {
					"owner_kind": owner_kind,
					"package_id": package_id,
				}
	return result


def _package_closure(package_ids: set[str], api_index: dict[str, Any]) -> set[str]:
	package_records = {
		str(item.get("id")): item
		for item in api_index.get("packages", [])
		if isinstance(item, dict) and isinstance(item.get("id"), str)
	}
	closure: set[str] = set()
	pending = sorted(package_ids, reverse=True)
	while pending:
		package_id = pending.pop()
		if package_id in closure:
			continue
		closure.add(package_id)
		record = package_records.get(package_id, {})
		dependencies_value = record.get("dependencies", []) if isinstance(record, dict) else []
		dependencies = sorted(_string_set(dependencies_value), reverse=True)
		pending.extend(dependencies)
	return closure


def _catalog_identity(api_index: dict[str, Any]) -> dict[str, Any]:
	return {
		"schema_version": api_index.get("schema_version", 0),
		"catalog_version": str(api_index.get("catalog_version", "")),
		"source_digest": str(api_index.get("source_digest", "")),
	}


def _canonical_source_path(project_root: Path, path: Path) -> str:
	try:
		relative = path.relative_to(project_root)
	except ValueError:
		return ""
	if not relative.parts:
		return "res://project.godot"
	return normalize_portable_resource_path("res://" + "/".join(relative.parts))


def _safe_directory_path(project_root: Path, path: Path) -> bool:
	return _directory_snapshot(project_root, path) is not None


def _directory_snapshot(
	project_root: Path,
	path: Path,
) -> tuple[int, int, int, int, int] | None:
	try:
		metadata = path.lstat()
		if not stat.S_ISDIR(metadata.st_mode) or _is_link_or_reparse(path, metadata):
			return None
		path.resolve(strict=True).relative_to(project_root.resolve(strict=True))
	except (OSError, ValueError):
		return None
	return _identity_snapshot(metadata)


def _safe_regular_path(project_root: Path, path: Path) -> bool:
	return _regular_snapshot(project_root, path) is not None


def _regular_snapshot(
	project_root: Path,
	path: Path,
) -> tuple[int, int, int, int, int] | None:
	try:
		metadata = path.lstat()
		if not stat.S_ISREG(metadata.st_mode) or _is_link_or_reparse(path, metadata):
			return None
		path.resolve(strict=True).relative_to(project_root.resolve(strict=True))
	except (OSError, ValueError):
		return None
	return _identity_snapshot(metadata)


def _identity_snapshot(metadata: os.stat_result) -> tuple[int, int, int, int, int]:
	return (
		int(metadata.st_dev),
		int(metadata.st_ino),
		int(metadata.st_mode),
		int(metadata.st_size),
		int(metadata.st_mtime_ns),
	)


def _is_link_or_reparse(path: Path, metadata: os.stat_result) -> bool:
	if path.is_symlink():
		return True
	reparse_flag = getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0)
	return bool(reparse_flag and getattr(metadata, "st_file_attributes", 0) & reparse_flag)


def _string_set(value: Any) -> set[str]:
	return {str(item) for item in value if isinstance(item, str) and item} if isinstance(value, list) else set()


def _without_order(item: dict[str, Any]) -> dict[str, Any]:
	return {key: value for key, value in item.items() if key != "_occurrence"}


def canonical_api_index_digest(api_index: dict[str, Any]) -> str:
	"""Return the version-2 source digest; useful to maintain strict fixtures."""
	payload = {key: value for key, value in api_index.items() if key != "source_digest"}
	return sha256_bytes(canonical_json_bytes(payload))
