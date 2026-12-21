"""Compare fresh CLI processes on Windows. No changes to the real project."""

import argparse
import ctypes as c
import hashlib
import json
from pathlib import Path
from statistics import median
import subprocess
import sys
import tempfile
import time


MIB = 1024 ** 2
CONTRACT = ".gf/project_contract.json"
KIT10 = """
import json, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from gf_ai.dependencies import analyze_module_dependencies
root = Path(sys.argv[2])
data = json.loads((root / ".gf/project_contract.json").read_bytes())
print(json.dumps(analyze_module_dependencies(root, data, contract_valid=True)))
"""


class ProcessMemoryCounters(c.Structure):
    _fields_ = [("cb", c.c_uint32), ("faults", c.c_uint32),
                ("peak_working_set", c.c_size_t), ("rest", c.c_size_t * 7)]


def measure(command):
    read = c.WinDLL("kernel32", use_last_error=True).K32GetProcessMemoryInfo
    read.argtypes = [c.c_void_p, c.POINTER(ProcessMemoryCounters), c.c_uint32]
    read.restype = c.c_int
    counters = ProcessMemoryCounters()
    counters.cb = c.sizeof(counters)
    start = time.perf_counter_ns()
    with subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
        stdout, stderr = child.communicate()
        elapsed = (time.perf_counter_ns() - start) / 1_000_000
        if not read(int(child._handle), c.byref(counters), counters.cb):
            raise c.WinError(c.get_last_error())
        if child.returncode or stderr:
            raise RuntimeError((child.returncode, stdout[:500], stderr[:500]))
    return json.loads(stdout), counters.peak_working_set / MIB, elapsed


def sample(args, root, count=None):
    commands = {name: [exe, "check-modules", "--project-root", root, "--json"]
                for name, exe in (("before", args.before), ("after", args.after))}
    if args.kit10:
        commands["kit10"] = [sys.executable, "-B", "-X", "utf8", "-c", KIT10, args.kit10, root]
    samples = {name: [] for name in commands}
    observed = {}
    names = list(commands)
    for i in range(3):
        for name in names[i % len(names):] + names[:i % len(names)]:
            data, peak, ms = measure(commands[name])
            graph = data if name == "kit10" else data["module_dependency_analysis"]
            if not graph["complete"] or graph["status"] != "complete":
                raise RuntimeError(graph["status"])
            if count and (graph["scanned_file_count"], graph["scanned_byte_count"]) != (count, count * MIB):
                raise RuntimeError("unexpected coverage")
            observed[name] = dict(status=graph["status"], files=graph["scanned_file_count"],
                                  bytes=graph["scanned_byte_count"], edges=len(graph["edges"]),
                                  advisory=graph["advisory_reference_count"], issues=data.get("issues"))
            if name != "kit10" and data != observed.setdefault("native_result", data):
                raise RuntimeError("native reports differ")
            samples[name].append((peak, ms))
    for name in commands:
        values = samples[name]
        yield dict(case=count or "project", tool=name, exit=0, **observed[name],
                   median_peak_mib=round(median(x for x, _ in values), 2),
                   median_wall_ms=round(median(y for _, y in values), 2), samples=values)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("before", "after", "project", "kit10"):
        parser.add_argument("--" + key, type=Path, required=key != "kit10")
    args = parser.parse_args()
    meta = {key: hashlib.sha256(path.read_bytes()).hexdigest()
            for key, path in (("before", args.before), ("after", args.after),
                              ("contract", args.project / CONTRACT))}
    records = []
    with tempfile.TemporaryDirectory(prefix="gf-bench-") as tmp:
        root = Path(tmp).resolve()
        (root / "app").mkdir()
        (root / CONTRACT).parent.mkdir()
        module = dict(id="app", roots=["res://app"], ownership="project", allowed_dependencies=[],
                      forbidden_dependencies=[], responsibility="Shader benchmark")
        contract = dict(schema_version=6, framework=dict(adapter_boundaries=[]),
                        architecture=dict(modules=[module], owned_resources=[], path_roles=[]))
        (root / CONTRACT).write_bytes(json.dumps(contract).encode())
        shader = b"shader_type canvas_item;\n//".ljust(MIB - 1, b"x") + b"\n"
        files = 0
        for count in (4, 64, 120):
            while files < count:
                (root / "app" / f"sample_{files:03d}.gdshader").write_bytes(shader)
                files += 1
            records.extend(sample(args, root, count))
    records.extend(sample(args, args.project.resolve(strict=True)))
    print(json.dumps(dict(sha256=meta, results=records), indent=2))


if __name__ == "__main__":
    main()
