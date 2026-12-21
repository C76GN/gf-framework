"""Pinned GF module analyzer client. Never execute a project-provided binary or search PATH."""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
from typing import Any

from .constants import SCHEMA_ROOT
from .contract import MAX_CONTRACT_BYTES, contract_path
from .paths import read_bounded_bytes, read_json_object, strict_json_loads
from .schema import validate_schema


_VERSION = "0.1.0"
_PROTOCOL = 1
_MAX_BINARY_BYTES = 64 * 1024 * 1024
_MAX_OUTPUT_BYTES = 128 * 1024 * 1024


def _digest(raw: bytes) -> str:
	return hashlib.sha256(raw).hexdigest()


def _external(raw: object, root: Path) -> Path:
	if not isinstance(raw, str) or not Path(raw).is_absolute():
		raise ValueError("GF analyzer requires absolute paths from a trusted host lock.")
	path = Path(raw)
	if path.resolve().is_relative_to(root):
		raise ValueError("GF analyzer lock and executable must be outside the inspected project.")
	return path


def selected(project_root: Path) -> bool:
	"""Select once per inspection. A missing mandatory host lock must block the scan."""
	return "GF_ANALYZER_LOCK" in os.environ or os.path.lexists(project_root / ".gf/gf-analyzer.required")


def selection(project_root: Path) -> Path:
	"""A migrated project may require the host selection, but cannot choose a program to execute."""
	requested = os.environ.get("GF_ANALYZER_LOCK")
	if requested is None:
		raise ValueError("GF_ANALYZER_LOCK is required by this project.")
	return _external(requested, project_root.resolve())


def _verify_pin(lock: Path, root: Path) -> tuple[Path, str]:
	pin = read_json_object(lock, max_bytes=16 * 1024)
	if (
		set(pin) != {"project_root", "executable", "sha256", "tool_version", "protocol_version"}
		or pin["project_root"] != str(root)
		or pin["tool_version"] != _VERSION
		or type(pin["protocol_version"]) is not int or pin["protocol_version"] != _PROTOCOL
	):
		raise ValueError("GF analyzer lock does not match this project, version or protocol.")
	binary = _external(pin["executable"], root)
	if os.name == "nt" and binary.suffix.lower() != ".exe":
		raise ValueError("GF analyzer requires a Windows executable.")
	digest = _digest(read_bounded_bytes(binary, _MAX_BINARY_BYTES))
	if pin["sha256"] != digest:
		raise ValueError("GF analyzer artifact digest mismatch.")
	return binary, digest


def _check_reply(
	raw: bytes, code: int, expected: dict[str, Any], data: dict[str, Any],
) -> dict[str, Any]:
	if code not in (0, 1) or len(raw) > _MAX_OUTPUT_BYTES:
		raise ValueError(f"GF analyzer could not produce a trusted report (exit {code}).")
	reply = strict_json_loads(raw.decode("utf-8"))
	if not isinstance(reply, dict) or set(reply) != set(expected) | {
		"result_sha256", "ok", "status", "status_label", "module_dependency_analysis", "issues",
	}:
		raise ValueError("Unexpected GF analyzer response fields.")
	checksum = reply.pop("result_sha256")
	canonical = json.dumps(reply, ensure_ascii=False, sort_keys=True, separators=(",", ":"), allow_nan=False)
	if checksum != _digest(canonical.encode("utf-8")):
		raise ValueError("Damaged GF analyzer response.")
	if any(type(reply[k]) is not type(v) or reply[k] != v for k, v in expected.items()):
		raise ValueError("Stale GF analyzer response or mismatched input, version or protocol.")
	report = reply["module_dependency_analysis"]
	schema = read_json_object(SCHEMA_ROOT / "project_snapshot.schema.json")
	module_schema = schema["properties"]["project"]["properties"]["module_dependency_analysis"]
	if validate_schema(report, module_schema):
		raise ValueError("Malformed GF module observations.")
	status = report["status"]
	labels = {"not_configured": "未配置", "complete": "扫描完整", "partial": "扫描不完整"}
	modules = data["architecture"]["modules"]
	issues = reply["issues"]
	if not isinstance(issues, list) or any(
		not isinstance(item, dict) or set(item) != {"code", "path", "message", "severity"}
		or item["severity"] not in ("warning", "error")
		or not all(isinstance(v, str) and v for v in item.values()) for item in issues
	):
		raise ValueError("Malformed GF analyzer diagnostics.")
	blocking = any(item["severity"] == "error" for item in issues)
	incomplete = any(item["code"] == "module_dependency_analysis_incomplete" for item in issues)
	if (
		status != reply["status"] or status not in labels or reply["status_label"] != labels[status]
		or report["complete"] != (status != "partial")
		or status == "not_configured" and modules or status == "complete" and not modules
		or (status == "partial") != incomplete or incomplete and not blocking
		or report["truncated"] and status != "partial"
		or reply["ok"] is not (not blocking) or code != int(blocking)
		or sorted(m["id"] for m in modules) != sorted(m["module_id"] for m in report["module_file_counts"])
	):
		raise ValueError("Inconsistent GF analyzer status, diagnostics or exit code.")
	return reply


def run(
	lock: Path, project_root: Path, relative: str, captured: bytes, data: dict[str, Any],
) -> dict[str, Any]:
	"""Run exactly one read-only check for the parsed contract. Never retry via Python."""
	root = project_root.resolve()
	relative = contract_path(root, relative).relative_to(root).as_posix()
	expected = {
		"protocol_version": _PROTOCOL, "tool_version": _VERSION, "project_root": str(root),
		"contract_path": relative, "contract_sha256": _digest(captured), "request_id": secrets.token_hex(16),
	}
	binary, digest = _verify_pin(lock, root)
	try:
		result = subprocess.run(
			[str(binary), "check-modules", "--project-root", str(root), "--contract", relative,
			 "--expected-sha256", expected["contract_sha256"], "--request-id", expected["request_id"], "--json"],
			cwd=binary.parent, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
			timeout=120, check=False, shell=False,
		)
	except subprocess.TimeoutExpired as exc:
		raise ValueError("GF analyzer timed out.") from exc
	reply = _check_reply(result.stdout, result.returncode, expected, data)
	if _verify_pin(lock, root) != (binary, digest):
		raise ValueError("GF analyzer selection changed during inspection.")
	if read_bounded_bytes(contract_path(root, relative), MAX_CONTRACT_BYTES) != captured:
		raise ValueError("GF contract changed during inspection.")
	return reply
