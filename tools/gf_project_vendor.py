"""Project-specific pin formats adapted to the common component verifier."""

import re

import gf_verify_install as install
from gf_project_evidence import load, relative, require, verdict


def make_pin(repo, commit, components):
    """Make an explicit, portable source lock. The caller chooses its destination."""
    require("gf" in components and len(set(components)) == len(components), "select gf once")
    pins = {}
    for component in components:
        require(component in install.COMPONENTS and component != install.TESTING_HOST, "unsupported component")
        path = "addons/" + component
        install.git_source(repo, component, commit)
        tree = install.git(repo, "rev-parse", commit + ":" + path).decode().strip()
        pins[component] = {"path": path, "git_tree": tree}
    return verdict([], source_commit=commit, addons=pins)


def verify_vendor(root, repo, lock_path):
    """Resolve project-native pins. Never use a moving HEAD or rewrite an installation."""
    if lock_path is None:
        matches = [root / n for n in (".gf/vendor.lock.json", "GF_REVISION", "docs/framework_source.json",
                                      "FRAMEWORK_VERSION.txt") if (root / n).is_file()]
        require(len(matches) == 1, "select one source record with --lock")
        lock_path = matches[0]
    if lock_path.name in ("GF_REVISION", "FRAMEWORK_VERSION.txt"):
        hashes = re.findall(r"\b[0-9a-f]{40}\b", lock_path.read_text("utf-8-sig"))
        require(len(hashes) == 1, "expected one full commit")
        lock = {"source_commit": hashes[0]}
    else:
        lock = load(lock_path)
    resolved = None
    if "component" in lock:
        require(lock.get("schema") == 1 and lock.get("component") == "gf", "unsupported component lock")
        commit = lock["source"]["commit"]
        resolved = install.git_source(repo, "gf", commit)
        require(resolved == lock, "component lock mismatch")
        lock = {"source_commit": commit}
    commit = lock.get("source_commit", lock.get("commit", ""))
    require(re.fullmatch(r"[a-f0-9]{40}", commit), "invalid commit")
    components = lock.get("addons", {"gf": {"git_tree": lock.get("source_git_tree"),
                                             "path": lock.get("source_path", "addons/gf")}})
    require(isinstance(components, dict) and "gf" in components, "missing gf component")
    reports = {}
    errors = []
    for component, pin in components.items():
        prefix = "addons/" + component
        require(component in install.COMPONENTS and component != install.TESTING_HOST
                and pin.get("path") == prefix, f"unsupported component path: {component}")
        tree = install.git(repo, "rev-parse", commit + ":" + prefix).decode().strip()
        tree_matches = pin.get("git_tree") == tree or ("addons" not in lock and "source_git_tree" not in lock)
        if not tree_matches:
            errors.append(f"{component}: tree mismatch")
        source = resolved if resolved is not None else install.git_source(repo, component, commit)
        expected = source["files"]
        if component == "gf":
            if "files" in lock:
                by_path = {prefix + "/" + relative(e["path"]): e["sha256"] for e in lock["files"]}
                require(len(by_path) == len(lock["files"]) and
                        by_path == {k: e["sha256"] for k, e in expected.items()}, "source manifest mismatch")
            if "vendor_tree_sha256" in lock:
                records = "".join(n[len(prefix)+1:] + "\t" + expected[n]["sha256"] + "\n" for n in sorted(expected))
                require(install.sha(records.encode()) == lock["vendor_tree_sha256"]
                        and lock["vendor_file_count"] == len(expected), "vendor digest mismatch")
        origin = "verified" if tree_matches else "mismatch"
        comparison = install.compare_installation(root, component, expected, origin)
        actual = comparison["worktree"]
        for diff in actual["differences"]:
            name = diff["path"]
            if diff["reason"] == "bytes":
                content = (root / name).read_bytes()
                if install.sha(content.replace(b"\r\n", b"\n")) == expected[name]["sha256"]:
                    diff["detail"] = "crlf"
            elif diff["reason"] == "extra":
                cache = re.fullmatch(r"(.+)/__pycache__/(\w+)\.cpython-\d+(?:\.opt-\d+)?\.pyc", name)
                if cache and cache[1] + "/" + cache[2] + ".py" in expected:
                    diff["detail"] = "python_cache"
        if tree_matches and not comparison["ok"]:
            errors.append(f"{component}: installation mismatch")
        actual["mode_unverified_count"] = len(actual.pop("mode_unverified"))
        reports[component] = dict(tree=tree, **comparison)
    return verdict(errors, source_commit=commit, components=reports, scope="pinned_content")
