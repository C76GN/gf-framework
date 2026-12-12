"""The host owns discovery, identity, completeness checks and the final verdict."""

from __future__ import annotations

from collections import Counter, defaultdict
from collections.abc import Iterable
import hashlib
import json
import math
from pathlib import Path
import re
from xml.etree import ElementTree as ET


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def encode(value: object) -> bytes:
    return (json.dumps(value, sort_keys=True, ensure_ascii=False, allow_nan=False) + "\n").encode()


def invalid_number(token):
    raise ValueError("invalid JSON number: " + token)


def unique_object(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate JSON field")
    return result


def read_stream(path: Path, errors: list | None = None) -> list:
    if path.stat().st_size > 32 << 20:
        raise ValueError("event stream exceeds 32 MiB")
    rows = []
    with path.open("rb") as stream:
        for line in stream:
            try:
                if not line.endswith(b"\n"):
                    raise ValueError("partial event")
                rows.append(json.loads(line.decode(), object_pairs_hook=unique_object, parse_constant=invalid_number))
            except ValueError as exc:
                if errors is None:
                    raise
                errors.append(f"corrupt event after {len(rows)} complete events: {exc}")
                break
    return rows


def snapshot(root: Path) -> dict[str, str]:
    files = {}
    for path in root.rglob("*"):
        name = path.relative_to(root)
        if name.parts[0] in (".godot", ".git", ".gf-testing", "build"):
            continue
        if path.suffix not in (".gd", ".gdextension", ".tscn", ".tres", ".cfg", ".godot"):
            continue
        if not path.is_file() or not path.resolve().is_relative_to(root):
            raise ValueError(f"unsupported source: {name}")
        files[name.as_posix()] = digest(path.read_bytes())
    return files


def discover(root: Path, sources: dict, pattern: str) -> tuple[dict, list[str]]:
    suites = {}
    selected = []
    for name in sorted(sources):
        if not name.startswith("tests/") or not re.fullmatch(r"test_.*\.gd", Path(name).name):
            continue
        if "::" in name:
            raise ValueError(f"ambiguous suite path: {name}")
        raw = (root / name).read_bytes()
        if digest(raw) != sources[name]:
            raise ValueError(f"source changed: {name}")
        text = raw.decode("utf-8-sig")
        # Keep the initial grammar deliberately small. Runtime reflection independently
        # checks this list, including declarations Python might have missed.
        for line in text.splitlines():
            if re.match(r"^\s*class\s+\w+|^\s*static\s+func\s+test_|^\s+func\s+test_", line):
                raise ValueError(f"unsupported nested or static test in {name}")
        methods = re.findall(r"(?m)^func[ \t]+(test_\w+)[ \t]*\(", text)
        if not methods or len(methods) != len(set(methods)):
            raise ValueError(f"empty or duplicate test declarations: {name}")
        suites[name] = methods
        for method in methods:
            key = f"{name}::{method}"
            if pattern in key:
                selected.append(key)
    if not selected:
        raise ValueError("no tests selected")
    return suites, selected


_DIAGNOSTIC = re.compile(r"^(?:SCRIPT |USER |SHADER )?(?:ERROR|WARNING):[^\n]*", re.MULTILINE)
_PUSH_FRAME = {
    "WARNING": re.compile(r"\n[ \t]+at: push_warning \("),
    "ERROR": re.compile(r"\n[ \t]+at: push_error \("),
}


def unexpected_diagnostics(streams: Iterable[bytes], matched: Iterable[str] = ()) -> list[str]:
    """Reconcile rendered copies of Logger matches without hiding other process errors."""
    # In Godot's debug output the source frame follows the entire push_* message.
    # Require that boundary so a shorter expectation cannot swallow a longer message.
    rendered: dict[str, Counter[str]] = defaultdict(Counter)
    for message in matched:
        text = message.replace("\r\n", "\n")
        rendered[text.partition("\n")[0]][text] += 1

    errors = []
    for stream in streams:
        output = stream.decode("utf-8", "replace").replace("\r\n", "\n")
        consumed = 0
        for header in _DIAGNOSTIC.finditer(output):
            if header.start() < consumed:
                continue
            first = header.group()
            options = rendered.get(first)
            if not options:
                errors.append(first)
                continue
            frame = _PUSH_FRAME[first.partition(":")[0]]
            start = header.start()
            match = next((text for text in options
                          if output.startswith(text, start) and frame.match(output, start + len(text))), None)
            if match is None:
                errors.append(first)
                continue
            consumed = start + len(match)
            options[match] -= 1
            if not options[match]:
                del options[match]
    return errors


def _valid_result(row: dict) -> bool:
    return (
        row.get("status") in ("passed", "failed", "skipped", "error")
        and type(row.get("assertions")) is int and row["assertions"] >= 0
        and isinstance(row.get("reason"), str)
        and type(row.get("clean")) is bool
        and isinstance(row.get("expected"), list)
        and len(row["expected"]) <= row["assertions"]
        and all(isinstance(line, str) and line.startswith(("ERROR: ", "WARNING: ")) for line in row["expected"])
        and all(isinstance(row.get(field), list) and all(isinstance(s, str) for s in row[field])
                for field in ("diagnostics", "failures", "leaks", "expected"))
        and all(type(row.get(field)) in (float, int) and row[field] >= 0 and math.isfinite(row[field])
                for field in ("body_ms", "cleanup_ms"))
    )


def settle(plan: dict, token: str, rows: list, expected: list[str]) -> dict:
    """Never infer success from totals, case status alone or the engine's exit code."""
    seen = Counter()
    issues, policy, cases = [], [], {}
    order = ["discovered"]
    for key in expected:
        order.extend([("start", key), ("result", key)])
    order.append("end")
    current = None
    scripts = {key.split("::", 1)[0] for key in expected}
    declared = {name: plan["suites"][name] for name in scripts}
    for index, row in enumerate(rows):
        if (not isinstance(row, dict) or row.get("run") != plan["run"]
                or row.get("plan") != token or type(row.get("seq")) is not int
                or row["seq"] != index or row.get("schema") != 1 or type(row["schema"]) is not int):
            issues.append(f"invalid envelope at event {index}")
            continue
        kind, key = row.get("event"), row.get("id")
        event = (kind, key) if kind in ("start", "result") else kind
        if index >= len(order) or event != order[index]:
            issues.append(f"unexpected event {index}: {event}")
        if kind == "discovered":
            if not row.get("engine") or row.get("suites") != declared or row.get("selected") != expected:
                issues.append("runtime discovery differs from plan")
        elif kind == "end":
            diagnostics = row.get("diagnostics")
            if row.get("clean") is not True or diagnostics != []:
                issues.append("suite cleanup or unhandled diagnostic")
                if isinstance(diagnostics, list):
                    issues.extend(f"worker: {entry}" for entry in diagnostics if isinstance(entry, str))
        elif kind == "start" and isinstance(key, str):
            current = key
        elif kind == "result" and isinstance(key, str):
            seen[key] += 1
            if current != key or not _valid_result(row):
                issues.append(f"invalid result: {key}")
                continue
            current = None
            cases.setdefault(key, row)
            if not row["clean"] or row["leaks"] or row["diagnostics"]:
                issues.append(f"unclean case: {key}")
            if row["status"] == "skipped":
                if not row["reason"].strip() or key not in plan["policy"]["allow_skip"]:
                    policy.append(f"skip not allowed: {key}")
            elif row["status"] != "passed" or row["reason"]:
                policy.append(f"{row['status']}: {key}")
            elif not row["assertions"] and key not in plan["policy"]["allow_zero"]:
                policy.append(f"zero assertions: {key}")
            if row["failures"]:
                policy.append(f"failed assertions: {key}")
    if len(order) != len(rows):
        issues.append("incomplete or extra events")
    for key, count in seen.items():
        if count > 1:
            issues.append(f"duplicate: {key}")
    for key in expected:
        if key not in seen:
            issues.append(f"missing: {key}")
    return {"issues": issues, "policy_errors": policy, "cases": cases, "interrupted": current}


def junit(report: dict, path: Path) -> None:
    suite = ET.Element("testsuite", name="GF Testing", scope=report["scope"])
    for key in report["selected"]:
        case = report["cases"].get(key)
        name, method = key.split("::")
        node = ET.SubElement(suite, "testcase", classname=name, name=method)
        if not case:
            ET.SubElement(node, "error", message="missing or interrupted")
            continue
        node.set("time", str((case["body_ms"] + case["cleanup_ms"]) / 1000))
        if case["status"] == "skipped":
            ET.SubElement(node, "skipped", message=case["reason"])
        elif case["status"] != "passed" or case["failures"] or not case["clean"]:
            ET.SubElement(node, "failure").text = json.dumps(case, ensure_ascii=True)
    if not report["ok"]:
        node = ET.SubElement(suite, "testcase", name="run evidence")
        ET.SubElement(node, "error").text = json.dumps(report["errors"], ensure_ascii=True)
    for field, tag in (("tests", "testcase"), ("errors", "error"), ("failures", "failure"), ("skipped", "skipped")):
        suite.set(field, str(len(list(suite.iter(tag)))))
    ET.ElementTree(suite).write(path, encoding="utf-8", xml_declaration=True)
