"""Atomically publish a complete GF release under an OS-owned writer lock."""
import hashlib
import json
import os
from pathlib import Path
import sys
import time

def publish(root, batch_id, expected, cancel_path=""):
    if len(batch_id) != 32 or any(c not in "0123456789abcdef" for c in batch_id):
        raise ValueError("invalid batch id")
    root = Path(root).resolve(strict=True)
    candidate = (root / "batches" / batch_id / "manifest.json").resolve(strict=True)
    if not candidate.is_relative_to(root / "batches"):
        raise ValueError("invalid candidate path")
    data = candidate.read_bytes()
    manifest = json.loads(data)
    if manifest["batch_id"] != batch_id:
        raise ValueError("candidate identity changed")
    current = root / "current.json"
    with (root / ".publish.lock").open("a+b") as lock:
        lock.seek(0)
        if os.name == "nt":
            import msvcrt
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        actual = hashlib.sha256(current.read_bytes()).hexdigest() if current.exists() else "missing"
        if actual != expected:
            raise ValueError("stale release baseline")
        pointer = root / (".current-" + batch_id + ".tmp")
        try:
            with pointer.open("xb") as dst:
                dst.write(data)
                dst.flush()
                os.fsync(dst.fileno())
            if cancel_path and Path(cancel_path).is_file():
                raise ValueError("cancelled")
            # Windows viewers may briefly hold a non-share-delete handle. A
            # replacement either succeeds in one step or leaves current intact.
            deadline = time.monotonic() + 1.0
            while True:
                if cancel_path and Path(cancel_path).is_file():
                    raise ValueError("cancelled")
                try:
                    os.replace(pointer, current)
                    break
                except PermissionError:
                    if os.name != "nt" or time.monotonic() >= deadline:
                        raise
                    time.sleep(0.005)
        finally:
            pointer.unlink(missing_ok=True)
    return manifest["batch_id"]

if __name__ == "__main__":
    try:
        print(publish(*sys.argv[1:]))
    except (OSError, ValueError, KeyError) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
