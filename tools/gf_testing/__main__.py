"""Supervise imports and Godot workers. Only this host can emit a passing report."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import re
import secrets
import sys
import tempfile

from gf_godot_process import resolve_godot_executable
from gf_process_supervisor import run_supervised_process_bytes

from . import __version__, addon_sources
from .evidence import digest, discover, encode, invalid_number, junit, read_stream, settle, snapshot, unique_object


def execute(command, env, project, timeout, out, name, report):
    result = run_supervised_process_bytes(
        command[:1] + ["--log-file", str(out / f"{name}.log")] + command[1:], cwd=project,
        timeout_seconds=timeout, environment=env, max_stdout_bytes=8 << 20, max_stderr_bytes=8 << 20,
    )
    (out / f"{name}.stdout").write_bytes(result.stdout)
    (out / f"{name}.stderr").write_bytes(result.stderr)
    evidence = {key: getattr(result, key) for key in (
        "return_code", "pid", "timed_out", "duration_seconds", "cleanup_complete",
        "stdout_truncated", "stderr_truncated", "output_drain_failed", "notes",
    )}
    report["processes"][name] = evidence
    if result.return_code or result.timed_out or not result.cleanup_complete or (
        result.output_drain_failed or result.stdout_truncated or result.stderr_truncated
    ):
        report["errors"].append(f"{name}: process, output or cleanup failure")
    # Logger coverage stops at engine shutdown. Account for engine diagnostics outside
    # the logger's lifetime and require one declared match per expected message.
    return [line for line in (result.stdout + b"\n" + result.stderr).decode("utf8", "replace").splitlines()
            if re.search(r"^(?:SCRIPT |USER |SHADER )?(?:ERROR|WARNING):", line)]


def private_environment(base, root):
    """Each engine process, including import, owns a distinct user profile."""
    env = dict(base)
    env.pop("GODOT_USER_HOME", None)
    for key, leaf in {
        "APPDATA": "a", "LOCALAPPDATA": "l", "HOME": "h", "USERPROFILE": "h",
        "XDG_DATA_HOME": "d", "XDG_CONFIG_HOME": "c", "XDG_CACHE_HOME": "k",
        "TMP": "t", "TEMP": "t", "TMPDIR": "t",
    }.items():
        directory = root / leaf
        directory.mkdir(parents=True, exist_ok=True)
        env[key] = str(directory)
    return env


def run(args, out, report, profiles):
    project = args.project.resolve(strict=True)
    env = dict(os.environ)
    env.pop("GF_MAINTENANCE_LOG_SESSION", None)
    if args.godot:
        env["GF_GODOT_EXECUTABLE"] = args.godot
    engine = resolve_godot_executable(environment=env, cwd=Path.cwd())
    if not (project / "project.godot").is_file() or not math.isfinite(args.timeout) or args.timeout <= 0:
        raise ValueError("a Godot project and a positive finite timeout are required")
    folder = Path(__file__).resolve().parent
    repository = folder.parents[1] if (folder / "addons/gf_testing").is_dir() else None
    for name, source in addon_sources(folder, repository).items():
        if source.read_bytes() != (project / "addons/gf_testing" / name).read_bytes():
            raise ValueError(f"runner version mismatch: {name}")
    sources = snapshot(project)
    suites, selected = discover(project, sources, args.filter)
    report["selected"] = selected
    policy = {"allow_skip": [], "allow_zero": [], "isolated": [], "display": []}
    config = project / "gf-testing.json"
    raw = config.read_bytes() if config.is_file() else b"{}"
    supplied = json.loads(raw.decode("utf8"), object_pairs_hook=unique_object, parse_constant=invalid_number)
    if not isinstance(supplied, dict) or supplied.keys() - policy.keys():
        raise ValueError("unknown policy")
    policy.update(supplied)
    for key, values in policy.items():
        known = suites if key in ("isolated", "display") else [f"{s}::{m}" for s in suites for m in suites[s]]
        if not isinstance(values, list) or any(not isinstance(v, str) or v not in known for v in values):
            raise ValueError(f"invalid policy: {key}")
        if len(set(values)) != len(values):
            raise ValueError(f"duplicate identity in policy: {key}")
    if not args.display and any(key.split("::")[0] in policy["display"] for key in selected):
        raise ValueError("graphical suite requires --display")
    groups = {"shared": []}
    for key in selected:
        suite = key.split("::")[0]
        groups.setdefault(suite if suite in policy["isolated"] else "shared", []).append(key)
    batches = [batch for batch in groups.values() if batch]
    assigned = [key for batch in batches for key in batch]
    if sorted(assigned) != sorted(selected) or len(set(assigned)) != len(assigned):
        raise ValueError("each selected case must belong to exactly one batch")
    with Path(engine).open("rb") as binary:
        engine_hash = hashlib.file_digest(binary, "sha256").hexdigest()
    plan = {
        "schema": 1, "run": report["run"], "version": __version__, "sources": sources, "suites": suites,
        "selected": selected, "batches": batches, "filter": args.filter, "scope": report["scope"],
        "policy": policy, "timeout": args.timeout, "display": args.display,
        "engine": engine, "engine_sha256": engine_hash,
        "profiles": profiles.as_posix(), "host": platform.platform(), "python": platform.python_version(),
    }
    payload = encode(plan)
    token = digest(payload)
    report["plan"] = token
    path = out / "plan.json"
    path.write_bytes(payload)
    cmd = [engine, "--path", str(project), "--no-header"]
    if not args.display:
        cmd.append("--headless")
    diagnostics = execute(cmd + ["--import"], private_environment(env, profiles / "import"),
                          project, args.timeout, out, "import", report)
    report["errors"].extend(diagnostics)
    if report["errors"]:
        return
    for i, batch in enumerate(batches):
        if snapshot(project) != sources or path.read_bytes() != payload:
            raise ValueError("source or plan drift")
        stream = out / f"{i}.jsonl"
        if stream.exists():
            raise ValueError("event stream already exists")
        # Put --log-file before the user arguments.
        worker = cmd + ["--script", "res://addons/gf_testing/runner.gd", "--", str(path), token, str(i)]
        profile = profiles / str(i)
        diagnostics = execute(worker, private_environment(env, profile), project, args.timeout, out, str(i), report)
        rows = read_stream(stream, report["errors"]) if stream.is_file() else []
        if rows and isinstance(rows[0], dict):
            process = report["processes"][str(i)]
            process["engine"] = rows[0].get("engine")
            actual = rows[0].get("user_dir")
            process["user_dir"] = actual
            if (not isinstance(actual, str) or not Path(actual).is_absolute()
                    or not Path(actual).resolve().is_relative_to(profile)):
                report["errors"].append(f"{i}: missing or unexpected user data directory")
        result = settle(plan, token, rows, batch)
        report["cases"].update(result["cases"])
        report["errors"].extend(result["issues"] + result["policy_errors"])
        if result["interrupted"]:
            report["interrupted"].append(result["interrupted"])
        for row in result["cases"].values():
            for match in row.get("expected", []):
                if not isinstance(match, str) or not match:
                    raise ValueError("invalid diagnostic match")
                if match in diagnostics:
                    diagnostics.remove(match)
        report["errors"].extend(diagnostics)
        if not report["processes"][str(i)]["cleanup_complete"]:
            break
    if (snapshot(project) != sources or path.read_bytes() != payload
            or (config.read_bytes() if config.is_file() else b"{}") != raw):
        raise ValueError("source, policy or plan drift")


def main() -> int:
    parser = argparse.ArgumentParser(prog="python -m gf_testing")
    parser.add_argument("action", choices=["run"])
    parser.add_argument("--project", required=True, type=Path)
    parser.add_argument("--godot")
    parser.add_argument("--timeout", default=120., type=float, help="seconds per supervised process")
    parser.add_argument("--filter", default="", help="case identity substring")
    parser.add_argument("--display", action="store_true")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    run_id = secrets.token_hex(16)
    if not (args.project / "project.godot").is_file():
        parser.error("--project must point to an existing Godot project")
    out = (args.output or args.project / ".godot/gf-testing").resolve() / run_id
    out.mkdir(parents=True, exist_ok=False)
    report = {"schema": 1, "run": run_id, "ok": False, "scope": "filtered" if args.filter else "full",
              "processes": {}, "selected": [], "cases": {}, "errors": [], "interrupted": []}
    try:
        with tempfile.TemporaryDirectory(prefix="gft-") as temp:
            run(args, out, report, Path(temp).resolve())
    except Exception as error:
        report["errors"].append(f"{type(error).__name__}: {error}")
    report["missing"] = sorted(set(report["selected"]) - report["cases"].keys())
    report["ok"] = bool(report["selected"]) and not report["errors"] and not report["missing"]
    junit(report, out / "junit.xml")
    (out / "report.json").write_bytes(encode(report))
    print(json.dumps({"ok": report["ok"], "scope": report["scope"], "report": str(out / "report.json"),
                      "completed": len(report["cases"]), "errors": report["errors"][:4]}))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
