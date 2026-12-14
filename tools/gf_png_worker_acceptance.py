"""Qualify the Windows streaming PNG method with concurrent workers and process peak memory."""

from __future__ import annotations

import argparse
import ctypes
from ctypes import wintypes
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zlib

from gf_godot_process import resolve_godot_executable

ROOT = Path(__file__).resolve().parents[1]


def solid_png(path: Path, side: int) -> None:
    """Write the constant RGBA reference image one row at a time."""
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    encoder = zlib.compressobj(1)
    row = bytes([0]) + bytes([17, 31, 61, 127]) * side
    with path.open("wb") as stream:
        stream.write(bytes.fromhex("89504e470d0a1a0a"))
        stream.write(chunk(b"IHDR", struct.pack(">IIBBBBB", side, side, 8, 6, 0, 0, 0)))
        for _ in range(side):
            block = encoder.compress(row)
            if block:
                stream.write(chunk(b"IDAT", block))
        stream.write(chunk(b"IDAT", encoder.flush()))
        stream.write(chunk(b"IEND", b""))


def measure(editor: Path, project: Path, image: Path) -> int:
    """Measure peak Windows working set over the complete lifetime of the four-worker process."""
    class Counters(ctypes.Structure):
        _fields_ = [("cb", wintypes.DWORD), ("faults", wintypes.DWORD),
                    ("peak", ctypes.c_size_t), ("remaining", ctypes.c_size_t * 7)]
    api = ctypes.WinDLL("psapi", use_last_error=True).GetProcessMemoryInfo
    api.argtypes = [wintypes.HANDLE, ctypes.POINTER(Counters), wintypes.DWORD]
    api.restype = wintypes.BOOL
    cmd = [editor, "--headless", "--path", project, "--script", "res://worker.gd", "--", image]
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
        try:
            data, _ = proc.communicate(timeout=120)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
            raise
        if proc.returncode or b"PNG_WORKERS_OK" not in data or b"ERROR:" in data:
            raise RuntimeError(data.decode(errors="replace"))
        counters = Counters(cb=ctypes.sizeof(Counters))
        if not api(int(proc._handle), ctypes.byref(counters), counters.cb):
            raise ctypes.WinError(ctypes.get_last_error())
        return counters.peak


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dll", type=Path, required=True)
    parser.add_argument("--godot", default="godot")
    args = parser.parse_args()
    editor = resolve_godot_executable(args.godot, environment=os.environ, cwd=ROOT)
    with tempfile.TemporaryDirectory(prefix="gf-png-workers-") as temp:
        box = Path(temp)
        project = box / "project"
        project.mkdir()
        for path in ("kernel/core/gf_variant_access.gd", "kernel/core/gf_data_value_capture.gd",
                     "kernel/core/gf_cancellation_view.gd", "kernel/core/gf_cancellation_token.gd",
                     "standard/foundation/variant/gf_variant_data.gd",
                     "standard/utilities/assets/gf_image_header.gd",
                     "standard/utilities/assets/gf_png_preview.gd"):
            rel = Path("addons/gf") / path
            (project / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / rel, project / rel)
        shutil.copyfile(ROOT / "tests/native/png_preview/acceptance.gd", project / "acceptance.gd")
        shutil.copyfile(args.dll, project / "gf_native.dll")
        shutil.copyfile(ROOT / "tests/native/png_preview/worker_memory.gd", project / "worker.gd")
        (project / "native.gdextension").write_text(
            '[configuration]\nentry_symbol="gf_native_init"\ncompatibility_minimum="4.6"\n'
            '[libraries]\nwindows.x86_64="res://gf_native.dll"\n', encoding="utf-8")
        (project / "project.godot").write_text('config_version=5\n[application]\nconfig/name="PNG Qualification"\n')
        imp = subprocess.run([editor, "--headless", "--path", project, "--import"],
                             capture_output=True, timeout=90, check=True)
        if b"ERROR:" in imp.stdout + imp.stderr:
            raise RuntimeError((imp.stdout + imp.stderr).decode(errors="replace"))
        reference = subprocess.run([editor, "--headless", "--path", project, "--script", "res://worker.gd", "--", "reference"], capture_output=True, timeout=90, check=True)
        if b"PNG_REFERENCE_OK" not in reference.stdout or b"ERROR:" in reference.stdout + reference.stderr:
            raise RuntimeError((reference.stdout + reference.stderr).decode(errors="replace"))
        peaks = []
        for side in (64, 8192):
            image = box / f"{side}.png"
            solid_png(image, side)
            peaks.append(measure(editor, project, image))
        print(f"PNG RGBA8: 4 workers, small peak={peaks[0]}, 8192x8192 peak={peaks[1]}")
        # One full frame would already cost 256 MiB. Allow headroom for engine startup variance.
        if peaks[1] - peaks[0] >= 64 * 1024 ** 2:
            raise RuntimeError("Streaming PNG workers allocated memory proportional to a complete source frame.")


if __name__ == "__main__":
    main()
