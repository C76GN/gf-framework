"""Shared project path, report and check status contracts."""

import json

import gf_verify_install as install
from gf_testing.evidence import invalid_number, unique_object


def require(condition, message):
    if not condition:
        raise ValueError(message)


def load(path):
    require(0 < path.stat().st_size <= 128 << 20, "empty or oversized JSON file")
    result = json.loads(path.read_bytes().decode("utf-8-sig"), object_pairs_hook=unique_object,
                        parse_constant=invalid_number)
    json.dumps(result, allow_nan=False)
    require(isinstance(result, dict), "expected JSON object")
    return result


def relative(name):
    require(isinstance(name, str), "expected a relative project path")
    name = name.removeprefix("res://")
    install.safe(name)
    return name


def verdict(errors, *, complete=True, **fields):
    status = "incomplete" if not complete else ("failed" if errors else "passed")
    return dict(status=status, ok=status == "passed", complete=complete, errors=errors, **fields)


def coverage(plan, observation):
    """A checker can complete with findings. Missing observations cannot imply a clean result."""
    def paths(seq):
        require(type(seq) is list and 0 < len(seq) <= 200000, "non-empty bounded path array required")
        items = [relative(n) for n in seq]
        require(len(set(items)) == len(items), "duplicate path")
        return set(items)
    planned = paths(plan["files"])
    actual = paths(observation["files"]) if observation.get("files") else set()
    require(isinstance(plan.get("run"), str) and plan["run"], "missing run identity")
    diagnostics = observation.get("diagnostics")
    complete = (plan["run"] == observation.get("run") and observation.get("complete") is True
                and planned == actual and type(diagnostics) is list)
    errors = [] if complete else ["unverified execution or file coverage"]
    if diagnostics:
        errors.append("diagnostics reported")
    return verdict(errors, complete=complete, missing=sorted(planned - actual), unexpected=sorted(actual - planned),
                   diagnostics=diagnostics)
