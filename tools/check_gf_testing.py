"""Exercise the delivered archives outside the source checkout, including negative controls."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile
from xml.etree import ElementTree as ET

from gf_godot_process import resolve_godot_executable
from gf_process_supervisor import run_supervised_process_bytes
from gf_testing.__main__ import private_environment

from build_gf_testing import ROOT, build
from gf_testing.evidence import read_stream, settle
from gf_verify_install import archive_inventory, compare, disk_inventory


def require(condition, detail):
    if not condition:
        raise RuntimeError(str(detail))


COMPARISON_SUITES = (
    "tests/gf_core/kernel/core/test_gf_json_document_reader.gd",
    "tests/gf_core/standard/common/test_gf_execution_lane_diagnostics.gd",
    "tests/gf_core/standard/utilities/storage/test_gf_summary_catalog.gd",
    "tests/gf_core/standard/utilities/ui/test_gf_repeater_binder.gd",
    "tests/gf_core/tools/action_queue.editor/test_gf_tween_creation_intent.gd",
)


# Run intentional failures only in the private reference project. Free the live
# node after assert_clean so the process-level orphan check cannot mask its verdict.
GUT_CLEANUP_FIXTURE = """extends GutTest
const Scope = preload("res://tests/gf_core/support/gf_test_lifecycle_scope.gd")

func test_left_in_tree() -> void:
    var scope := Scope.new(get_tree())
    scope.observe_scene_changes()
    var child := Node.new()
    child.name = "LeakedSceneNode"
    get_tree().root.add_child(child)
    await scope.assert_clean(self, 1)
    child.free()

func test_cleaned() -> void:
    var scope := Scope.new(get_tree())
    scope.observe_scene_changes()
    var child := Node.new()
    get_tree().root.add_child(child)
    child.free()
    await scope.assert_clean(self, 1)
"""


def run_reference_gut(root, reference, engine):
    def flags(suites, xml):
        return ["-s", "res://tests/gf_core/support/gf_gut_cli.gd", "-gconfig=",
                "-gtest=" + ",".join("res://" + name for name in suites),
                "-gpre_run_script=res://tests/gf_core/support/gf_gut_pre_run_hook.gd",
                "-gpost_run_script=res://tests/gf_core/support/gf_gut_post_run_hook.gd",
                "-gjunit_xml_file=" + xml.as_posix(), "-gexit"]

    fixture = "tests/test_cleanup_adapter.gd"
    (reference / fixture).write_text(GUT_CLEANUP_FIXTURE, encoding="utf8")
    xml = root / "reference.xml"
    adapter_xml = root / "cleanup-adapter.xml"
    executable = resolve_godot_executable(environment=dict(os.environ, GF_GODOT_EXECUTABLE=engine), cwd=ROOT)
    for label, arguments, exit_code in (
        ("import", ["--import"], 0),
        ("cleanup-adapter", flags([fixture], adapter_xml), 1),
        ("gut", flags(COMPARISON_SUITES, xml), 0),
    ):
        args = [executable, "--headless", "--path", str(reference), "--log-file", str(root / (label + ".log"))]
        result = run_supervised_process_bytes(
            args + arguments, cwd=reference, environment=private_environment(os.environ, root / "legacy-user" / label),
            timeout_seconds=240, max_stdout_bytes=8 << 20, max_stderr_bytes=8 << 20,
        )
        (root / (label + ".out")).write_bytes(result.stdout + b"\n" + result.stderr)
        require(result.return_code == exit_code and result.cleanup_complete and not result.timed_out
                and not result.stdout_truncated and not result.stderr_truncated and not result.output_drain_failed,
                (label, result.return_code, result.stdout[-1200:], result.stderr[-1200:]))
    rows = ET.parse(adapter_xml).findall(".//testcase")
    verdicts = {case.get("name"): case.get("status") for case in rows}
    require(len(rows) == 2 and verdicts == {"test_left_in_tree": "fail", "test_cleaned": "pass"}, verdicts)
    failure = next(case for case in rows if case.get("status") == "fail")
    require("/root/LeakedSceneNode" in failure.findtext("failure", ""), ET.tostring(failure))
    print("GUT adapter verified", verdicts, flush=True)
    return ET.parse(xml).findall(".//testcase")


def compare_suites(root, project, engine, run):
    """Run the same source on both hosts. GUT is confined to the reference project."""
    reference = root / "reference"
    shutil.copytree(project / "addons/gf", reference / "addons/gf")
    shutil.copytree(ROOT / "addons/gut", reference / "addons/gut")
    shutil.copyfile(project / "project.godot", reference / "project.godot")
    support = Path("tests/gf_core/support")
    (reference / support).mkdir(parents=True)
    for filename in ("gf_gut_cli", "gf_gut_pre_run_hook", "gf_gut_post_run_hook",
                     "gf_gut_lifecycle_state", "gf_gut_lifecycle_logger", "gf_test_lifecycle_scope", "gf_cleanup_scope"):
        relative = support / (filename + ".gd")
        shutil.copyfile(ROOT / relative, reference / relative)
    hashes = {}
    for name in COMPARISON_SUITES:
        raw = (ROOT / name).read_bytes()
        hashes[name] = hashlib.sha256(raw).hexdigest()
        (reference / name).parent.mkdir(parents=True, exist_ok=True)
        (reference / name).write_bytes(raw)
        source = raw.decode("utf8")
        require(source.count("extends GutTest") == 1, name)
        header = 'extends "res://addons/gf_testing/case.gd"'
        if name.endswith("/test_gf_tween_creation_intent.gd"):
            # Reproduce the locale pinned by the reference host's pre-run hook.
            header += '\n\nfunc before_each() -> void:\n\tGFEditorText.reload_catalogs("zh_CN")'
        (project / name).parent.mkdir(parents=True, exist_ok=True)
        (project / name).write_text(source.replace("extends GutTest", header, 1), encoding="utf8", newline="\n")

    rows = run_reference_gut(root, reference, engine)
    expected = {row.attrib["classname"] + "::" + row.attrib["name"]: int(row.attrib["assertions"]) for row in rows}
    require(len(rows) == len(expected) and all(row.get("status") == "pass" for row in rows)
            and {row.get("classname") for row in rows} == set(COMPARISON_SUITES), expected)
    current, folder = run("paired GF", True)
    actual = {key: case["assertions"] for key, case in current["cases"].items() if case["status"] == "passed"}
    require(actual == expected and current["scope"] == "full", (actual, expected))
    comparison = {"ok": True, "sources": hashes, "cases": len(actual), "assertions": sum(actual.values()),
                  "report": (folder / "report.json").relative_to(root).as_posix()}
    (root / "comparison.json").write_text(json.dumps(comparison, indent=2), encoding="utf8")
    print("GF and GUT agree", len(actual), sum(actual.values()), flush=True)
    for name in COMPARISON_SUITES[1:]:
        (project / name).unlink()


def check_case_contracts(suite: Path, run) -> None:
    base = 'extends "res://addons/gf_testing/case.gd"\n'
    identity = "tests/test_example.gd::test_probe"

    def probe(label, source, ok):
        suite.write_text(base + source, encoding="utf8")
        report, _ = run(label, ok)
        return report["cases"][identity], report

    # A later hook or LIFO cleanup may restore diagnostics before case settlement.
    abort = """
    assert_true(true)
    var n: Node = null
    n.free()
    assert_true(false, "unreachable tail")
"""
    restore = """
func after_each() -> void:
    Engine.print_error_messages = true
"""
    for phase, source in (
        ("before_each", """
func before_each() -> void:
    Engine.print_error_messages = false
""" + restore + "\nfunc test_probe() -> void:" + abort),
        ("test_probe", restore + """
func test_probe() -> void:
    Engine.print_error_messages = false
""" + abort),
        ("process_frame", """
func test_probe() -> void:
    assert_true(true)
    Engine.print_error_messages = false
    await wait_frames()
    Engine.print_error_messages = true
"""),
        ("after_each", """
func test_probe() -> void:
    assert_true(true)
    defer_cleanup(func(): Engine.print_error_messages = true)

func after_each() -> void:
    Engine.print_error_messages = false
"""),
        ("cleanup callback", """
func test_probe() -> void:
    assert_true(true)
    defer_cleanup(func(): Engine.print_error_messages = true)
    defer_cleanup(func():
        Engine.print_error_messages = false
        var n: Node = null
        n.free()
    )
"""),
    ):
        case, report = probe("disabled diagnostics in " + phase, source + """
func test_must_not_run() -> void:
    assert_true(true)
""", False)
        require(case["status"] == "error" and case["assertions"] == 1
                and "Engine.print_error_messages disabled during " + phase in case["diagnostics"]
                and report["missing"] == ["tests/test_example.gd::test_must_not_run"], report)

    case, _ = probe("multiline diagnostics", r"""
func test_probe() -> void:
    expect_warning("first\nsecond")
    push_warning("first\nsecond")
    expect_error("first\nsecond")
    push_error("first\nsecond")
    expect_warning("first\nERROR: continuation\n")
    push_warning("first\nERROR: continuation\n")
""", True)
    require(case["assertions"] == len(case["expected"]) == 3 and not case["diagnostics"], case)
    case, _ = probe("extra multiline diagnostic", r"""
func test_probe() -> void:
    expect_error("first\nsecond")
    push_error("first\nsecond")
    push_error("first\nsecond")
""", False)
    require(case["diagnostics"] == ["ERROR: first\nsecond"] and case["assertions"] == 1, case)

    case, _ = probe("explicit release", """
func test_probe() -> void:
    var node := Node.new()
    expect_released(node, "node")
    node.free()
""", True)
    require(case["assertions"] == 1 and case["clean"], case)
    case, _ = probe("release after last cleanup callback", """
func test_probe() -> void:
    var held := RefCounted.new()
    expect_released(held, "captured only by cleanup")
    defer_cleanup(func() -> void:
        assert_true(is_instance_valid(held))
    )
    held = null
""", True)
    require(case["assertions"] == 2 and case["clean"], case)
    case, report = probe("automatic cleanup alone", """
func test_probe() -> void:
    track(Node.new())
""", False)
    require(case["assertions"] == 0 and case["clean"] and "zero assertions: " + identity in report["errors"], report)
    case, _ = probe("invalid release", """
func test_probe() -> void:
    expect_released(null, "invalid")
""", False)
    require(case["assertions"] == 0 and case["status"] == "failed", case)
    case, _ = probe("unreleased object", """
func test_probe() -> void:
    var held := RefCounted.new()
    Engine.set_meta("held", held)
    expect_released(held, "still held")
""", False)
    require(case["assertions"] == 1 and not case["clean"] and "still held" in str(case["leaks"]), case)


def check_autoload_fixture(suite: Path, session: Path, run) -> None:
    session.write_text("""extends Node

func _ready() -> void:
    var fixture := Node.new()
    fixture.name = "Fixture"
    add_child(fixture)
    var child := Node.new()
    child.name = "Child"
    fixture.add_child(child)
""", encoding="utf8")
    base = 'extends "res://addons/gf_testing/case.gd"\n'
    suite.write_text(base + """
var fixture: Node
var parent: Node

func before_each() -> void:
    fixture = get_node("/root/Session/Fixture")
    parent = fixture.get_parent()

func test_reattach() -> void:
    parent.remove_child(fixture)
    parent.add_child(fixture)
    assert_true(get_node("/root/Session/Fixture") == fixture)

func test_reparent() -> void:
    fixture.reparent(self)
    assert_true(fixture.get_parent() == self)

func after_each() -> void:
    if fixture.get_parent() != parent:
        fixture.reparent(parent)
    assert_true(get_node("/root/Session/Fixture") == fixture)
""", encoding="utf8")
    restored, _ = run("restored autoload fixture", True)
    require(len(restored["cases"]) == 2 and all(case["clean"] and case["assertions"] == 2
            for case in restored["cases"].values()), restored)
    policy = session.parent / "gf-testing.json"
    name = suite.relative_to(session.parent).as_posix()
    protected = {"isolated": [name], "preserve_scene_structure": [name]}
    policy.write_text(json.dumps(protected), encoding="utf8")
    run("protected fixture restored", True)
    for action, diagnostic in (
        ("child.free()", "missing_nodes"),
        ('child.reparent(get_node("/root/Session"))', "reparented_nodes"),
    ):
        suite.write_text(base + f"""
func test_change() -> void:
    var child := get_node("/root/Session/Fixture/Child")
    {action}
    assert_true(get_node_or_null("/root/Session/Fixture/Child") == null)

func test_next() -> void:
    assert_true(get_node_or_null("/root/Session/Fixture/Child") == null)
""", encoding="utf8")
        # Suite isolation alone still shares one Autoload between the two methods.
        policy.write_text(json.dumps({"isolated": [name]}), encoding="utf8")
        unprotected, _ = run("default fixture " + diagnostic, True)
        require(len(unprotected["cases"]) == 2, unprotected)
        policy.write_text(json.dumps(protected), encoding="utf8")
        failed, _ = run("protected fixture " + diagnostic, False)
        case = failed["cases"][name + "::test_change"]
        leaks = str(case["leaks"])
        require(case["status"] == "error" and not case["clean"] and not case["failures"]
                and "/root/Session/Fixture/Child" in leaks and diagnostic in leaks
                and failed["missing"] == [name + "::test_next"], failed)
    policy.unlink()
    # An identical path must not conceal a replacement object.
    suite.write_text(base + """
func test_replacement() -> void:
    var parent := get_node("/root/Session")
    parent.get_node("Fixture").free()
    var replacement := Node.new()
    replacement.name = "Fixture"
    parent.add_child(replacement)
    assert_true(replacement.is_inside_tree())
""", encoding="utf8")
    leaked, _ = run("replaced autoload fixture", False)
    case = leaked["cases"]["tests/test_example.gd::test_replacement"]
    require(not case["clean"] and "/root/Session/Fixture" in str(case["leaks"]), leaked)


def check_autoload_exit(suite: Path, session: Path, run) -> None:
    suite.write_text("""extends "res://addons/gf_testing/case.gd"

func test_probe() -> void:
    assert_true(true)
""", encoding="utf8")
    crash = "    var n: Node = null\n    n.free()\n"
    gap = "Engine.print_error_messages disabled during finalization"
    for label, body in (
        ("normal", ""),
        ("visible error", crash),
        ("muted error", "    Engine.print_error_messages = false\n" + crash),
    ):
        session.write_text("""extends Node
func _exit_tree() -> void:
    print("EXIT_TREE_ENTERED")
""" + body + '    print("EXIT_TREE_FINISHED")\n', encoding="utf8")
        normal = label == "normal"
        report, folder = run("autoload exit " + label, normal)
        output = (folder / "0.stdout").read_bytes() + (folder / "0.stderr").read_bytes()
        require(b"EXIT_TREE_ENTERED" in output and (b"EXIT_TREE_FINISHED" in output) == normal, output)
        require((b"SCRIPT ERROR:" in output) == (label == "visible error"), output)
        require(report["cases"]["tests/test_example.gd::test_probe"]["status"] == "passed", report)
        end = read_stream(folder / "0.jsonl")[-1]
        require(end["event"] == "end" and end["clean"] is normal, end)
        if label == "muted error":
            require(gap in end["diagnostics"] and "worker: " + gap in report["errors"], report)


def check(root: Path, engine: str, include_gf: bool) -> None:
    core, extension = build(root)
    host = root / "host"
    with ZipFile(core) as archive:
        archive.extractall(host)
    project = host / "example"
    shutil.copytree(host / "addons", project / "addons")
    suite = project / "tests/test_example.gd"
    example = suite.read_text(encoding="utf8")
    expected = ["tests/test_example.gd::test_" + name for name in ("collection", "signal", "diagnostic")]

    def run(label, ok, *extra):
        environment = dict(os.environ)
        environment.pop("PYTHONPATH", None)
        result = subprocess.run(
            [sys.executable, "-B", "-m", "gf_testing", "run", "--godot", engine,
             "--project", str(project), *extra], cwd=host, env=environment, capture_output=True,
        )
        require(result.returncode == (0 if ok else 1), (label, result.stdout, result.stderr))
        path = Path(json.loads(result.stdout)["report"])
        report = json.loads(path.read_bytes())
        require(report["ok"] is ok and (path.parent / "junit.xml").is_file(), report)
        print(label, "verified", len(report["cases"]), report["errors"][:2], flush=True)
        return report, path.parent

    def check_install(archive, component):
        prefix = "addons/" + component
        expected_files = archive_inventory(archive, hashlib.sha256(archive.read_bytes()).hexdigest(), prefix)
        result = compare(expected_files, disk_inventory(project, prefix))
        require(result["matches"], result)

    good, output = run("standalone", True)
    check_install(core, "gf_testing")
    expected_host = archive_inventory(core, hashlib.sha256(core.read_bytes()).hexdigest(), "")
    require(compare(expected_host, disk_inventory(host, ""))["matches"], "testing host drift")
    require(good["selected"] == expected, good)
    plan = json.loads((output / "plan.json").read_bytes())
    stream = read_stream(output / "0.jsonl")
    for mutation in ("stale", "duplicate", "late", "missing", "null", "unreported", "unknown"):
        rows = [dict(row) for row in stream]
        if mutation == "duplicate":
            rows[3]["id"] = rows[4]["id"] = expected[0]
        elif mutation == "stale":
            rows[-1]["plan"] = "old"
        elif mutation == "late":
            rows.append(rows[-1])
        elif mutation == "missing":
            rows.pop()
        elif mutation == "null":
            rows[2]["assertions"] = None
        elif mutation == "unknown":
            rows[1]["schema"] = 2
        else:
            rows[2]["clean"] = False
        issues = settle(plan, good["plan"], rows, expected)["issues"]
        require(issues, mutation)
        if mutation == "duplicate":
            require("duplicate: " + expected[0] in issues and "missing: " + expected[1] in issues, issues)
    filtered, _ = run("filtered", True, "--filter", "signal")
    require(filtered["scope"] == "filtered" and filtered["selected"] == expected[1:2], filtered)

    check_case_contracts(suite, run)

    for label, body, marker in [
        ("syntax", "var x =", "invalid"),
        ("failure", "assert_true(false)", "failed:"),
        ("zero", "pass", "zero assertions"),
        ("skip", 'skip("not available")', "skip not allowed"),
        ("warning", 'push_warning("unexpected")\n\tassert_true(true)', "unclean case"),
        ("twice", 'expect_warning("once")\n\tpush_warning("once")\n\tpush_warning("once")', "unclean case"),
        ("orphan", "var orphan := Node.new()\n\tassert_not_null(orphan)", "unclean case"),
        ("cleanup", 'defer_cleanup(func(): push_error("cleanup"))\n\tassert_true(true)', "unclean case"),
        ("early", "get_tree().quit(0)\n\tawait wait_frames(10)", "missing:"),
        ("abrupt", "OS.kill(OS.get_process_id())", "missing:"),
        ("hung", "while true:\n\t\tawait wait_frames()", "missing:"),
        ("empty", "", "empty or duplicate"),
    ]:
        source = 'extends "res://addons/gf_testing/case.gd"\n'
        if body:
            source += "\nfunc test_control() -> void:\n\t" + body + "\n"
        suite.write_text(source, encoding="utf8")
        report, _ = run(label, False, "--timeout", "12" if label == "hung" else "60")
        if label == "syntax":
            require(not report["cases"], report)
        else:
            require(any(marker in error for error in report["errors"]), report)
        if label == "abrupt":
            process = report["processes"]["0"]
            require(not process["timed_out"] and process["cleanup_complete"] and report["interrupted"], report)
        if label == "hung":
            process = report["processes"]["0"]
            require(process["timed_out"] and process["cleanup_complete"] and report["interrupted"], report)
    suite.write_text(example, encoding="utf8")
    policy = project / "gf-testing.json"
    policy.write_text(json.dumps({"display": ["tests/test_example.gd"]}), encoding="utf8")
    graphical, _ = run("display required", False)
    require(not graphical["processes"] and "--display" in graphical["errors"][0], graphical)
    second = project / "tests/test_second.gd"
    second.write_text('extends "res://addons/gf_testing/case.gd"\n\nfunc test_isolated() -> void:\n    skip("optional fixture")\n', encoding="utf8")
    policy.write_text(json.dumps({"isolated": ["tests/test_second.gd"],
                                  "allow_skip": ["tests/test_second.gd::test_isolated"]}), encoding="utf8")
    isolated, _ = run("isolated", True)
    require(len(isolated["processes"]) == 3, isolated)
    # An independent suite must not even run its static initializer in another batch.
    base = 'extends "res://addons/gf_testing/case.gd"\n'
    suite.write_text(base + '''
func test_shared() -> void:
    assert_false(ProjectSettings.has_setting("review/private"))
    assert_false(FileAccess.file_exists("user://marker"))
    var file = FileAccess.open("user://marker", FileAccess.WRITE)
    file.store_string("owned")
    file.close()
''', encoding="utf8")
    second.write_text(base + '''
static func _static_init() -> void:
    ProjectSettings.set_setting("review/private", true)
func test_private() -> void:
    assert_true(ProjectSettings.has_setting("review/private"))
    assert_false(FileAccess.file_exists("user://marker"))
    var file = FileAccess.open("user://marker", FileAccess.WRITE)
    file.store_string("private")
    file.close()
''', encoding="utf8")
    policy.write_text(json.dumps({"isolated": ["tests/test_second.gd"]}), encoding="utf8")
    paired, first_output = run("batch isolation", True)
    shared, _ = run("filter shared", True, "--filter", "test_shared")
    single, _ = run("filter private", True, "--filter", "test_private")
    policy.write_text(json.dumps({"isolated": ["tests/test_example.gd"]}), encoding="utf8")
    reverse, second_output = run("opposite batch order", True)
    first_batches = json.loads((first_output / "plan.json").read_bytes())["batches"]
    second_batches = json.loads((second_output / "plan.json").read_bytes())["batches"]
    require(len(first_batches) == 2 and first_batches == second_batches[::-1], second_batches)
    homes = [proc["user_dir"] for sample in (paired, shared, single, reverse)
             for key, proc in sample["processes"].items() if key != "import"]
    require(len(set(homes)) == 6 and not any(Path(p).exists() for p in homes), homes)
    for raw in ('{"allow_skip":[], "allow_skip":["tests/test_example.gd::test_shared"]}',
                '{"preserve_scene_structure":["tests/test_second.gd::test_isolated"]}',
                '{"display":["tests/test_second.gd","tests/test_second.gd"]}', '{"allow_zero":[NaN]}'):
        policy.write_text(raw, encoding="utf8")
        invalid, _ = run("invalid policy", False)
        require(not invalid["processes"] and invalid["errors"], invalid)
    policy.unlink()
    second.unlink()
    settings = project / "project.godot"
    original = settings.read_text(encoding="utf8")
    session = project / "session.gd"
    session.write_text("extends Node\n", encoding="utf8")
    settings.write_text(original + '\n[autoload]\nSession="*res://session.gd"\n', encoding="utf8")
    suite.write_text(base + '''
func test_leak() -> void:
    var parent = get_node("/root/Session")
    var child = Node.new()
    child.name = "forgotten"
    parent.add_child(child)
    assert_true(child.is_inside_tree())

func test_must_not_run() -> void:
    assert_true(true)
''', encoding="utf8")
    leaked, _ = run("autoload leak", False)
    case_id = "tests/test_example.gd::test_leak"
    require(set(leaked["cases"]) == {case_id}
            and "/root/Session/forgotten" in str(leaked["cases"][case_id]["leaks"])
            and leaked["missing"] == ["tests/test_example.gd::test_must_not_run"], leaked)
    suite.write_text(suite.read_text(encoding="utf8").replace("child = Node.new()", "child = track(Node.new())"),
                     encoding="utf8")
    run("tracked child", True)
    check_autoload_fixture(suite, session, run)
    check_autoload_exit(suite, session, run)
    # An expected message cannot consume another copy emitted during shutdown.
    session.write_text(r"""extends Node
func _exit_tree() -> void:
    push_warning("outside\nlogger")
""", encoding="utf8")
    suite.write_text(base + r"""
func test_late() -> void:
    expect_warning("outside\nlogger")
    push_warning("outside\nlogger")
""", encoding="utf8")
    late_report, _ = run("warning at shutdown", False)
    late_case = late_report["cases"]["tests/test_example.gd::test_late"]
    require(late_case["status"] == "passed" and "WARNING: outside" in late_report["errors"], late_report)
    settings.write_text(original, encoding="utf8")
    session.unlink()
    if not include_gf:
        return
    suite.unlink()
    # Compare the exact source body without maintaining a second test suite.
    shutil.copytree(ROOT / "addons/gf", project / "addons/gf")
    with ZipFile(extension) as archive:
        archive.extractall(project)
    name = "tests/gf_core/kernel/core/test_gf_json_document_reader.gd"
    target = project / name
    target.parent.mkdir(parents=True)
    compare_suites(root, project, engine, run)
    legacy = (ROOT / name).read_text(encoding="utf8")
    migrated = legacy.replace("extends GutTest", 'extends "res://addons/gf_testing/case.gd"', 1)
    target.write_text(migrated, encoding="utf8")
    expected = [name + "::" + m for m in re.findall(r"(?m)^func (test_\w+)\(", legacy)]
    report, _ = run("GF JSON", True)
    require(report["selected"] == expected and set(report["cases"]) == set(expected), report)
    target.write_text(migrated.replace('assert_eq(memory_source_path, "")',
                                       'assert_eq(memory_source_path, "intentional failure")', 1), encoding="utf8")
    failed, _ = run("GF JSON mutation", False)
    mutated_case = name + "::test_bytes_and_file_share_encoding_budgets_and_digest"
    require([key for key, row in failed["cases"].items() if row["status"] == "failed"] == [mutated_case], failed)
    target.write_text('''extends "res://addons/gf_testing/case.gd"

const Lifecycle = preload("res://addons/gf_testing_framework/lifecycle.gd")

func test_close() -> void:
    var architecture := GFArchitecture.new()
    Lifecycle.expect_disposed(self, architecture)
    expect_released(architecture, "architecture released")
    architecture.dispose()
    architecture = null

func test_system_release() -> void:
    var system := GFSystem.new()
    Lifecycle.expect_system_released(self, system)
    system = null
''', encoding="utf8")
    adapter, _ = run("GF adapter", True)
    require(adapter["cases"][name + "::test_close"]["assertions"] == 2, adapter)
    require(adapter["cases"][name + "::test_system_release"]["assertions"] == 1, adapter)
    check_install(extension, "gf_testing_framework")
    target.write_text(target.read_text(encoding="utf8").replace("    architecture.dispose()", ""), encoding="utf8")
    failed, _ = run("GF missing dispose", False)
    require(any("failed:" in error for error in failed["errors"]), failed)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=os.getenv("GF_GODOT_EXECUTABLE", "godot"))
    parser.add_argument("--with-gf", action="store_true")
    parser.add_argument("--keep", type=Path)
    args = parser.parse_args()
    if args.keep:
        args.keep.mkdir(parents=True, exist_ok=False)
        check(args.keep.resolve(), args.godot, args.with_gf)
    else:
        with tempfile.TemporaryDirectory() as directory:
            check(Path(directory), args.godot, args.with_gf)
