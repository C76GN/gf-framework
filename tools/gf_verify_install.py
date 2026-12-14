#!/usr/bin/env python3
"""Build a component lock on stdout or compare it with an installation and optional source."""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import unicodedata
import zipfile


TESTING_HOST = "gf_testing_host"
COMPONENTS = ("gf", "gf_native", "gf_testing", "gf_testing_framework", TESTING_HOST, "gut")
TESTING_HOST_FILES = (
    "gf_testing/__init__.py", "gf_testing/__main__.py", "gf_testing/evidence.py",
    "gf_executable_resolution.py", "gf_godot_process.py", "gf_process_supervisor.py",
    "gf_posix_process_watchdog.py",
)
# Python may resolve a top-level package before the matching .py module.
# Reserve each import root in the distribution, including its descendants.
HOST_IMPORT_ROOTS = frozenset(
    name.partition("/")[0].removesuffix(".py").casefold() for name in TESTING_HOST_FILES
)
# Compare the same distribution on every host, including Windows .pyw files
# and extension modules with interpreter/ABI tags before the final suffix.
PYTHON_MODULE_SUFFIXES = (".py", ".pyw", ".pyc", ".pyd", ".so")
MAX_TOTAL = 2 << 30
MAX_FILE = 512 << 20
MAX_FILES = 50000


def check(ok, message):
    if not ok:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def safe(name):
    check(isinstance(name, str) and name and not re.search(r'[<>:"\\|?*\x00-\x1f]', name), f"unsafe path: {name!r}")
    for part in name.split("/"):
        check(part and part == part.rstrip(" .") and part.casefold() != ".git"
              and not re.fullmatch(r"(?i)(con|nul|prn|aux|(?:com|lpt)[1-9\u00b9\u00b2\u00b3])(\..*)?", part),
              f"unsafe component: {name!r}")
    return unicodedata.normalize("NFC", name).casefold()


def component_prefix(component):
    # The Python host is installed outside the game, at the unpacked archive root.
    return "" if component == TESTING_HOST else "addons/" + component


def member(name, prefix):
    if prefix:
        return name.startswith(prefix + "/")
    parts = name.split("/")
    # Namespace directories can contain importable descendants without an
    # __init__.py. Ignore generated cache entries, not standalone bytecode.
    if len(parts) > 1 and parts[-2] == "__pycache__" and re.fullmatch(
        r".+\.[\w-]+(?:\.opt-\w+)?\.pyc", parts[-1]
    ):
        return False
    return parts[0].casefold() in HOST_IMPORT_ROOTS or parts[-1].casefold().endswith(PYTHON_MODULE_SUFFIXES)


def validate(files, prefix):
    check(isinstance(files, dict) and 0 < len(files) <= MAX_FILES, "empty or oversized inventory")
    seen = set()
    total = 0
    for name, item in files.items():
        key = safe(name)
        check(member(name, prefix) and key not in seen, f"unexpected or duplicate path: {name}")
        seen.add(key)
        check(isinstance(item, dict) and set(item) == {"size", "sha256", "mode", "type"}
              and item["type"] == "file" and item["mode"] in ("100644", "100755", None)
              and type(item["size"]) is int and 0 <= item["size"] <= MAX_FILE
              and re.fullmatch("[0-9a-f]{64}", item["sha256"]), f"invalid record: {name}")
        total += item["size"]
    check(total <= MAX_TOTAL, "component exceeds byte budget")
    for key in seen:
        parts = key.split("/")
        check(not any("/".join(parts[:i]) in seen for i in range(1, len(parts))), "file/directory collision")


def record(data, mode):
    return {"size": len(data), "sha256": sha(data), "mode": mode, "type": "file"}


def mode_of(bits):
    return "100755" if bits & 0o111 else "100644"


def archive_inventory(path, expected_hash, prefix):
    check(expected_hash and re.fullmatch("[0-9a-f]{64}", expected_hash), "supply a trusted SHA-256")
    check(path.stat().st_size <= MAX_TOTAL, "oversized archive")
    files, seen = {}, set()
    total = 0
    with path.open("rb") as handle:
        checksum = hashlib.sha256()
        for block in iter(lambda: handle.read(1 << 20), b""):
            checksum.update(block)
        check(checksum.hexdigest() == expected_hash, "archive SHA-256 mismatch")
        with zipfile.ZipFile(handle) as z:
            check(len(z.infolist()) <= MAX_FILES, "too many archive entries")
            for info in z.infolist():
                name = info.filename.removesuffix("/")
                key = safe(name)
                bits = info.external_attr >> 16
                check(info.orig_filename == info.filename and key not in seen, f"ambiguous zip path: {name}")
                seen.add(key)
                check(not info.flag_bits & 1 and stat.S_IFMT(bits) in (
                    0, stat.S_IFDIR if info.is_dir() else stat.S_IFREG
                ), f"unsupported archive entry: {name}")
                if info.is_dir() or not member(name, prefix):
                    continue
                total += info.file_size
                check(total <= MAX_TOTAL and info.file_size <= MAX_FILE, "archive exceeds byte budget")
                mode = mode_of(bits) if info.create_system == 3 and bits else None
                files[name] = record(z.read(info), mode)
    return files


def git(root, *args, data=None):
    env = {k: v for k, v in os.environ.items() if not k.upper().startswith("GIT_")}
    env.update(GIT_OPTIONAL_LOCKS="0", GIT_NO_REPLACE_OBJECTS="1", GIT_NO_LAZY_FETCH="1", GIT_TERMINAL_PROMPT="0")
    return subprocess.run(["git", "--no-optional-locks", "-C", str(root), *args], input=data,
                          capture_output=True, check=True, env=env, timeout=90).stdout


def git_inventory(root, prefix, commit=None):
    if commit:
        check(re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", commit), "full commit id required")
        check(git(root, "cat-file", "-t", commit).strip() == b"commit", "not a commit")
        entries = git(root, "ls-tree", "-r", "-z", commit, "--", prefix or ".")
    else:
        entries = git(root, "ls-files", "-s", "-z", "--", prefix or ".")
    pending = {}
    for entry in entries.split(b"\0"):
        if not entry:
            continue
        header, path = entry.split(b"\t", 1)
        name = path.decode()
        mode, second, third = header.decode().split()
        check(mode in ("100644", "100755") and name not in pending, f"unsupported Git entry: {name}")
        if not prefix and not member(name, prefix):
            continue
        safe(name)
        check(second == "blob" if commit else third == "0", f"unmerged or non-blob: {name}")
        pending[name] = (mode, third if commit else second)
    check(len(pending) <= MAX_FILES, "too many Git files")
    if not pending:
        return {}
    batch = "".join(oid + "\n" for _, oid in pending.values()).encode()
    sizes = git(root, "cat-file", "--batch-check", data=batch).splitlines()
    check(len(sizes) == len(pending), "incomplete blob metadata")
    lengths = [int(row.split()[2]) for row in sizes]
    check(max(lengths) <= MAX_FILE and sum(lengths) <= MAX_TOTAL, "blob budget exceeded")
    result = {}
    stream = io.BytesIO(git(root, "cat-file", "--batch", data=batch))
    for (name, (mode, oid)), length in zip(pending.items(), lengths):
        check(stream.readline().split() == [oid.encode(), b"blob", str(length).encode()], "unexpected blob header")
        data = stream.read(length)
        check(len(data) == length and stream.read(1) == b"\n", "incomplete blob")
        result[name] = record(data, mode)
    check(not stream.read(1), "unexpected trailing Git data")
    return result


def disk_inventory(root, prefix):
    files = {}
    pending = [root / prefix]
    total = 0
    for parent in ((root / "addons", root / prefix) if prefix else (root,)):
        check(not linked(parent), f"linked parent: {parent}")
        if not parent.exists():
            return {}
    visited = 0
    while pending:
        for path in pending.pop().iterdir():
            name = path.relative_to(root).as_posix()
            if not prefix:
                if name.casefold() == ".git":
                    continue
                visited += 1
                check(visited <= MAX_FILES, "too many host entries")
            safe(name)
            check(not linked(path), f"link or reparse point: {name}")
            if path.is_dir():
                pending.append(path)
                continue
            if not member(name, prefix):
                continue
            before = path.stat()
            total += before.st_size
            check(stat.S_ISREG(before.st_mode) and before.st_size <= MAX_FILE and total <= MAX_TOTAL
                  and len(files) < MAX_FILES, f"unsupported or oversized file: {name}")
            entry = record(path.read_bytes(), None if os.name == "nt" else mode_of(before.st_mode))
            after = path.stat()
            check((before.st_ino, before.st_size, before.st_mtime_ns) ==
                  (after.st_ino, entry["size"], after.st_mtime_ns), f"changed during read: {name}")
            files[name] = entry
    if files:
        validate(files, prefix)
    return files


def linked(path):
    return path.is_symlink() or (os.name == "nt" and os.path.lexists(path)
                                 and path.lstat().st_file_attributes & stat.FILE_ATTRIBUTE_REPARSE_POINT)


def compare(expected, actual):
    changes, unverified = [], []
    for name in sorted(set(expected) | set(actual)):
        if name not in expected or name not in actual:
            changes.append({"path": name, "reason": "extra" if name in actual else "missing"})
            continue
        a, b = expected[name], actual[name]
        if a["sha256"] != b["sha256"] or a["size"] != b["size"]:
            changes.append({"path": name, "reason": "bytes"})
        if None in (a["mode"], b["mode"]):
            unverified.append(name)
        elif a["mode"] != b["mode"]:
            changes.append({"path": name, "reason": "mode"})
    return {"matches": not changes, "file_count": len(actual), "differences": changes, "mode_unverified": unverified}


def git_source(repo, component, commit):
    """Normalize commit-based pins once for all supported project lock formats."""
    prefix = component_prefix(component)
    files = git_inventory(repo, prefix, commit)
    validate(files, prefix)
    if component == TESTING_HOST:
        check(set(files) == set(TESTING_HOST_FILES), "unexpected or incomplete testing host distribution")
    return {"schema": 1, "component": component, "source": {"commit": commit}, "files": files}


def source(args, component):
    prefix = component_prefix(component)
    if args.archive is not None:
        check(not args.commit, "archive and Git options cannot be mixed")
        files = archive_inventory(args.archive, args.sha256, prefix)
        anchor = {"archive_sha256": args.sha256}
    elif args.repo is not None:
        check(args.commit and not args.sha256, "Git requires --commit only")
        return git_source(args.repo, component, args.commit)
    else:
        raise ValueError("choose --archive with --sha256 or --repo with --commit")
    validate(files, prefix)
    if component == TESTING_HOST:
        check(set(files) == set(TESTING_HOST_FILES), "unexpected or incomplete testing host distribution")
    return {"schema": 1, "component": component, "source": anchor, "files": files}


def strict_object(pairs):
    result = dict(pairs)
    check(len(result) == len(pairs), "duplicate lock field")
    return result


def compare_installation(root, component, files, origin):
    """Compare a resolved component against disk and the owning repository, including nested games."""
    prefix = component_prefix(component)
    disk = disk_inventory(root, prefix)
    report = {"schema": 1, "component": component, "source": origin, "worktree": compare(files, disk),
              "index": None, "unstaged": None, "index_status": "not_applicable"}
    if component in ("gf_testing", TESTING_HOST):
        report["scope"] = "python_host_only" if component == TESTING_HOST else "godot_addon_only"
    if any(os.path.lexists(p / ".git") for p in (root, *root.parents)):
        index = git_inventory(root, prefix)
        report.update(index=compare(files, index), unstaged=compare(index, disk), index_status="checked")
    report["ok"] = (report["worktree"]["matches"] and origin != "mismatch"
                    and all(report[key] is None or report[key]["matches"] for key in ("index", "unstaged")))
    return report


def verify(args):
    root = args.project.resolve(strict=True)
    lock = json.loads(args.lock.read_bytes(), object_pairs_hook=strict_object)
    check(isinstance(lock, dict) and set(lock) == {"component", "source", "schema", "files"}
          and type(lock["schema"]) is int and lock["schema"] == 1 and lock["component"] in COMPONENTS,
          "unsupported lock format")
    component = lock["component"]
    prefix = component_prefix(component)
    files = lock["files"]
    validate(files, prefix)
    if component == TESTING_HOST:
        check(set(files) == set(TESTING_HOST_FILES), "unsupported testing host layout")
    checked = bool(args.archive or args.repo or args.sha256 or args.commit)
    origin = "unverified"
    if checked:
        origin = "verified" if lock == source(args, component) else "mismatch"
    report = compare_installation(root, component, files, origin)
    if args.require_source and origin != "verified":
        report["ok"] = False
    return report


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for action in ("inventory", "verify"):
        cmd = commands.add_parser(action)
        sources = cmd.add_mutually_exclusive_group()
        sources.add_argument("--archive", type=Path)
        sources.add_argument("--repo", type=Path)
        cmd.add_argument("--sha256")
        cmd.add_argument("--commit")
        if action == "inventory":
            cmd.add_argument("--component", required=True, choices=COMPONENTS)
        else:
            cmd.add_argument("--project", type=Path, required=True)
            cmd.add_argument("--lock", type=Path, required=True)
            cmd.add_argument("--require-source", action="store_true")
    args = parser.parse_args(argv)
    try:
        result = source(args, args.component) if args.action == "inventory" else verify(args)
        print(json.dumps(result, sort_keys=True))
        return 0 if result.get("ok", True) else 1
    except (OSError, ValueError, TypeError, subprocess.SubprocessError, zipfile.BadZipFile, RuntimeError) as exc:
        print(json.dumps({"ok": False, "error": str(exc)}))
        return 2


if __name__ == "__main__":
    sys.exit(main())
