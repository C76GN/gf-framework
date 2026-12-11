"""Run one Godot storage probe with a process-local Linux file size limit."""

from __future__ import annotations

import os
from pathlib import Path
import resource
import signal
import subprocess
import sys
import tempfile


def main() -> int:
    engine, project = sys.argv[1:]
    with tempfile.TemporaryDirectory(prefix="gf-storage-write-quota-") as temporary:
        root = Path(temporary)
        env = dict(
            os.environ,
            XDG_DATA_HOME=str(root / "data"),
            XDG_CONFIG_HOME=str(root / "config"),
            XDG_CACHE_HOME=str(root / "cache"),
        )
        signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
        _, hard = resource.getrlimit(resource.RLIMIT_FSIZE)
        resource.setrlimit(resource.RLIMIT_FSIZE, (1024 * 1024, hard))
        probe = "res://tests/gf_core/fixtures/storage/write_quota_probe.gd"
        return subprocess.run(
            [engine, "--headless", "--path", project, "--log-file", str(root / "godot.log"), "-s", probe],
            env=env, restore_signals=False, timeout=90, check=False,
        ).returncode


if __name__ == "__main__":
    raise SystemExit(main())
