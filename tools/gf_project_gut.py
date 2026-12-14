"""Run named consumer suites, then reconcile process evidence and GUT XML."""

from collections import Counter
import math
import os
from pathlib import Path
import re
import tempfile

import gf_verify_install as install
from gf_godot_process import resolve_godot_executable
from gf_gut_sharding import parse_nonnegative_integer, read_gut_junit_tree
from gf_project_evidence import load, relative, require, verdict
from gf_testing.__main__ import execute, private_environment
from gf_testing.evidence import unexpected_diagnostics
from gf_validation_test_inventory import discover_gdscript_tests


def diagnostics(streams, expected):
    """Reconcile full push_error messages separately for each rendered copy."""
    errors = []
    for stream in streams:
        clean = re.sub(rb"\x1b\[[0-9;]*m", b"", stream).replace(b"\r\r\n", b"\n")
        unexpected = unexpected_diagnostics([clean], expected)
        for line in unexpected + [s for s in clean.decode("utf8", "replace").splitlines()
                                  if s.strip().startswith(("Parse Error:", "[GUT ERROR]"))]:
            if not line.partition(":")[0].endswith("WARNING") and line[:500] not in errors:
                errors.append(line[:500])
                if len(errors) == 16:
                    return errors
    return errors


def inventory(project, scripts):
    """Only explicitly named, flat GUT suites. Parameterized calls aggregate by method."""
    out = {}
    for script in scripts:
        name = relative(script)
        path = project / name
        require(name.endswith(".gd") and name not in out and "," not in name
                and path.resolve(strict=True).is_relative_to(project), f"invalid or repeated suite: {name}")
        require(path.stat().st_size <= 8 << 20, f"oversized suite: {name}")
        text = path.read_text("utf-8-sig")
        methods = discover_gdscript_tests(text, name)
        require(all("." not in method for method in methods), f"nested GUT suites require a project runner: {name}")
        require(methods and len(methods) == len(set(methods)), f"empty or duplicate test names in {name}")
        out[name] = methods
    require(out, "select one or more test scripts")
    return out


def count(node, key, default=None):
    value = node.get(key, default)
    return parse_nonnegative_integer(value, f"invalid_{node.tag}_{key}")


def check_junit(path, suites, allow_zero=()):
    expected = {f"{name}::{case}" for name, cases in suites.items() for case in cases}
    require(expected and set(allow_zero) <= expected, "empty inventory or unmatched assertion exception")
    root, _ = read_gut_junit_tree(path, require_declaration=False)
    errors, discovered, assertions = [], [], 0
    seen, failed_cases = set(), []
    for suite in root:
        name = suite.get("name", "")
        require(suite.tag == "testsuite" and name in suites and name not in seen, f"unexpected suite: {name}")
        seen.add(name)
        if count(suite, "tests") != len(suite):
            errors.append(f"suite count mismatch: {name}")
        for case in suite:
            require(case.tag == "testcase" and case.get("classname") == name, f"wrong case owner: {name}")
            key = name + "::" + case.get("name", "")
            discovered.append(key)
            n = count(case, "assertions")
            zero_allowed = n == 0 and key in allow_zero
            status = case.get("status")
            if len(case) or not (status == "pass" or (status == "no asserts" and zero_allowed)):
                errors.append("not passed: " + key)
                if case.get("status") == "fail" and case.find("failure") is not None:
                    failed_cases.append(key)
            if not n and not zero_allowed:
                errors.append("zero assertions: " + key)
            assertions += n
    if count(root, "tests") != len(discovered):
        errors.append("root count mismatch")
    for node in [root, *root]:
        if count(node, "failures") or count(node, "skipped", "0") or count(node, "errors", "0"):
            errors.append(f"nonzero failure/skip/error total: {node.get('name')}")
    repeated = sorted(k for k, n in Counter(discovered).items() if n > 1)
    missing = sorted(expected - set(discovered))
    unexpected = sorted(set(discovered) - expected)
    if repeated or missing or unexpected or set(suites) != seen:
        errors.append("case inventory mismatch")
    return verdict(errors, complete=not missing and set(suites) == seen, tests=len(discovered),
                   assertions=assertions, missing=missing, unexpected=unexpected, duplicate=repeated,
                   scope="selected_scripts", scripts=sorted(suites), failed_cases=failed_cases)


def run_gut(args):
    root = args.project.resolve(strict=True)
    suites = inventory(root, args.script)
    if args.action == "junit":
        return dict(check_junit(args.report, suites, args.allow_zero), evidence="report_only")
    require((root / "project.godot").is_file() and (root / "addons/gut/gut_cmdln.gd").is_file(),
            "missing project or GUT")
    require(math.isfinite(args.timeout) and args.timeout > 0, "invalid timeout")
    engine = resolve_godot_executable(args.godot, environment=dict(os.environ), cwd=Path.cwd())
    before = {n: install.sha((root / n).read_bytes()) for n in suites}
    process = {"errors": [], "processes": {}}
    with tempfile.TemporaryDirectory(prefix="gf-gut-") as folder:
        base = Path(folder)
        xml = base / "run.xml"
        hook = base / "gf_project_gut_hook.gd"
        hook.write_bytes(Path(__file__).with_name(hook.name + ".txt").read_bytes())
        cmd = [engine, "--headless", "--path", str(root)]
        phases = [("import", ["--import"])] if args.do_import else []
        phases.append(("gut", ["-s", "res://addons/gut/gut_cmdln.gd", "-gconfig=", "-gexit",
                               "-gpost_run_script=" + hook.as_posix(),
                               "-gtest=" + ",".join("res://" + n for n in suites),
                               "-gjunit_xml_file=" + xml.as_posix()]))
        for phase, flags in phases:
            env = private_environment(os.environ, base / ("profile_" + phase))
            env.pop("GF_MAINTENANCE_LOG_SESSION", None)
            stdout, stderr = execute(cmd + flags, env, root, args.timeout, base, phase, process)
            log = base / (phase + ".log")
            require(log.is_file() and not log.is_symlink() and 0 < log.stat().st_size <= 32 << 20,
                    f"missing or invalid native {phase} log")
            # GUT deliberately exits 1 on assertion failures. Only reconcile that exact
            # supervised result after proving the report contains real failed tests.
            evidence = process["processes"].get(phase, {})
            if (phase == "gut" and evidence.get("return_code") == 1 and evidence.get("cleanup_complete")
                    and not any(evidence[k] for k in ("timed_out", "output_drain_failed",
                                                      "stdout_truncated", "stderr_truncated"))
                    and process["errors"] == ["gut: process, output or cleanup failure"] and xml.is_file()):
                failed = check_junit(xml, suites, args.allow_zero)
                if failed["failed_cases"]:
                    process["errors"].clear()
            expected = []
            if phase == "gut" and not process["errors"]:
                receipt = base / "handled.json"
                require(receipt.is_file() and not receipt.is_symlink() and receipt.stat().st_size <= 8 << 20,
                        "missing GUT diagnostic receipt")
                expected = load(receipt).get("handled")
                require(type(expected) is list and all(isinstance(item, str) and item.startswith("ERROR: ")
                                                      for item in expected), "invalid GUT diagnostic receipt")
            process["errors"].extend(diagnostics([stdout, stderr, log.read_bytes()], expected))
            if process["errors"]:
                return verdict(process["errors"], complete=False, processes=process["processes"], phase=phase)
        require(suites == inventory(root, args.script)
                and before == {n: install.sha((root / n).read_bytes()) for n in suites}, "suite changed during run")
        return dict(check_junit(xml, suites, args.allow_zero), evidence="supervised", processes=process["processes"])
