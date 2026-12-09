"""Switch all release selectors, target baselines and ID histories in one atomic replace."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import sys
import time


def _verified_file(directory, relative, expected):
    directory = directory.resolve(strict=True)
    file = (directory / relative).resolve(strict=True)
    if not file.is_relative_to(directory):
        raise ValueError("invalid artifact path")
    digest = hashlib.sha256()
    with file.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    if digest.hexdigest() != expected:
        raise ValueError("artifact digest mismatch")


def _advance_catalog(catalog, manifest, manifest_hash):
    """Construct the next catalog from verified immutable receipts under the writer lock."""
    if catalog.get("format") != "gf.config.catalog.v2":
        raise ValueError("invalid release catalog")
    targets = manifest["targets"]
    group = hashlib.sha256("\n".join(sorted(targets)).encode("utf-8")).hexdigest()
    ref = {"batch_id": manifest["batch_id"], "sha256": manifest_hash}
    catalog["groups"][group] = ref
    if len(catalog["groups"]) > 4096:
        raise ValueError("release group limit exceeded")
    if manifest["full_selection"]:
        catalog["default_group"] = group
    for name in targets:
        catalog["latest"][name] = ref
    if "registry" in manifest:
        catalog["registries"][manifest["registry_domain"]] = {**manifest["registry"], "batch_id": manifest["batch_id"]}
    return json.dumps(catalog, ensure_ascii=False, separators=(",", ":"), sort_keys=True).encode("utf-8")


def publish(root, batch_id, expected, cancel_path="", candidate_digest="", registry_path="", registry_digest="", *, outcome=None):
    if outcome is None:
        outcome = {}
    if len(batch_id) != 32 or any(c not in "0123456789abcdef" for c in batch_id):
        raise ValueError("invalid batch id")
    root = Path(root).resolve(strict=True)
    directory = root / "batches" / batch_id
    candidate = (directory / "manifest.json").resolve(strict=True)
    if candidate.parent != directory or directory.resolve(strict=True) != directory:
        raise ValueError("invalid candidate path")
    data = candidate.read_bytes()
    manifest_hash = hashlib.sha256(data).hexdigest()
    manifest = json.loads(data)
    if (candidate_digest and candidate_digest != manifest_hash) or manifest["batch_id"] != batch_id:
        raise ValueError("candidate identity changed")
    if manifest.get("format") != "gf.config.release.v2" or manifest.get("baseline_sha256") != expected:
        raise ValueError("stale or invalid candidate")
    targets = manifest["targets"]
    if not 0 < len(targets) <= 64:
        raise ValueError("invalid target count")
    for name, artifacts in targets.items():
        folder = "t-" + hashlib.sha256(name.encode("utf-8")).hexdigest()[:16] + "/"
        if "database" not in artifacts:
            raise ValueError("missing database")
        for role, receipt in artifacts.items():
            filenames = ("access.gd",) if role == "accessor" else ("database.json", "database.res", "database.tres")
            if role not in ("database", "accessor") or receipt["path"] not in [folder + file for file in filenames]:
                raise ValueError("invalid artifact receipt")
            _verified_file(directory, receipt["path"], receipt["sha256"])
    if "registry" in manifest:
        _verified_file(directory, "registry.json", manifest["registry"]["sha256"])
    current = root / "current.json"
    with (root / ".publish.lock").open("a+b") as lock:
        lock.seek(0)
        if os.name == "nt":
            import msvcrt
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        previous = current.read_bytes() if current.exists() else None
        actual = hashlib.sha256(previous).hexdigest() if previous is not None else "missing"
        if actual != expected:
            raise ValueError("stale release baseline")
        catalog = json.loads(previous) if previous is not None else {
            "format": "gf.config.catalog.v2", "default_group": "", "groups": {}, "latest": {}, "registries": {}
        }
        if registry_path:
            seed = Path(registry_path)
            if registry_digest == "missing":
                if seed.exists():
                    raise ValueError("registry source appeared")
            else:
                _verified_file(seed.parent, seed.name, registry_digest)
        pointer = root / (".current-" + batch_id + ".tmp")
        try:
            with pointer.open("xb") as dst:
                dst.write(_advance_catalog(catalog, manifest, manifest_hash))
                dst.flush()
                os.fsync(dst.fileno())
            deadline = time.monotonic() + 1.0
            while True:
                if cancel_path and Path(cancel_path).is_file():
                    raise ValueError("cancelled")
                try:
                    outcome["status"] = "unknown"
                    os.replace(pointer, current)
                    outcome["status"] = "committed"
                    break
                except PermissionError:
                    outcome["status"] = "not_committed"
                    if os.name != "nt" or time.monotonic() >= deadline:
                        raise
                    time.sleep(0.005)
        finally:
            pointer.unlink(missing_ok=True)
    return batch_id


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root")
    parser.add_argument("batch_id")
    parser.add_argument("expected")
    parser.add_argument("--cancel-path", default="")
    parser.add_argument("--manifest-sha256", dest="candidate_digest", default="")
    parser.add_argument("--registry-path", default="")
    parser.add_argument("--registry-sha256", dest="registry_digest", default="")
    args = parser.parse_args()
    receipt = {"batch_id": args.batch_id, "sha256": args.candidate_digest, "status": "not_committed"}
    try:
        publish(**vars(args), outcome=receipt)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        receipt["error"] = str(exc)
    print("GF_CONFIG_COMMIT=" + json.dumps(receipt), flush=True)
    sys.exit(0 if receipt["status"] == "committed" and "error" not in receipt else 1)
