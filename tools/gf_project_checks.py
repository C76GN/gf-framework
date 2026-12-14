"""Inspect pinned dependencies and build evidence, or run selected GUT suites in a private profile."""

import argparse
import json
from pathlib import Path
import subprocess
import sys
import zipfile

from gf_project_evidence import coverage, load, require, verdict
from gf_project_export import archive_inventory, check_export
from gf_project_gut import run_gut
from gf_project_vendor import make_pin, verify_vendor


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    for name in ("junit", "gut"):
        c = commands.add_parser(name)
        c.add_argument("--project", required=True, type=Path)
        c.add_argument("--script", required=True, action="append")
        c.add_argument("--allow-zero", default=[], action="append", metavar="SCRIPT::METHOD")
        if name == "junit":
            c.add_argument("--report", type=Path, required=True)
        else:
            c.add_argument("--godot", default="godot")
            c.add_argument("--import", dest="do_import", action="store_true")
            c.add_argument("--timeout", type=float, default=180)
    c = commands.add_parser("pin")
    c.add_argument("--repo", type=Path, required=True)
    c.add_argument("--commit", required=True)
    c.add_argument("--with-gut", action="store_true")
    c = commands.add_parser("vendor")
    c.add_argument("--project", type=Path, required=True)
    c.add_argument("--repo", type=Path, required=True)
    c.add_argument("--lock", type=Path)
    for name in ("coverage", "export"):
        c = commands.add_parser(name)
        c.add_argument("--plan", type=Path, required=True)
        if name == "export":
            group = c.add_mutually_exclusive_group(required=True)
            group.add_argument("--report", type=Path)
            group.add_argument("--archive", type=Path)
            c.add_argument("--target")
        else:
            c.add_argument("--report", type=Path, required=True)
    args = parser.parse_args(argv)
    try:
        if args.action == "pin":
            result = make_pin(args.repo.resolve(strict=True), args.commit, ["gf", "gut"] if args.with_gut else ["gf"])
        elif args.action == "export":
            plan = load(args.plan)
            if args.target is not None:
                require(args.target == plan["target"], "requested target differs from policy")
            if args.archive:
                require(args.target, "specify the actual build via --target")
                observed = archive_inventory(args.archive, args.target)
            else:
                observed = load(args.report)
            result = check_export(plan, observed)
        elif args.action == "vendor":
            result = verify_vendor(args.project.resolve(strict=True), args.repo.resolve(strict=True), args.lock)
        elif args.action in ("gut", "junit"):
            result = run_gut(args)
        else:
            result = coverage(load(args.plan), load(args.report))
    except (OSError, RuntimeError, ValueError, TypeError, AttributeError, KeyError,
            subprocess.SubprocessError, zipfile.BadZipFile, EOFError, RecursionError, OverflowError) as error:
        result = verdict([str(error)], complete=False)
    print(json.dumps(result, ensure_ascii=False, allow_nan=False, sort_keys=True))
    return 0 if result["ok"] else (1 if result["complete"] else 2)


if __name__ == "__main__":
    sys.exit(main())
