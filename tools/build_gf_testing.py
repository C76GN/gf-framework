"""Build separate test-host and optional GF-adapter archives from tracked source paths."""

from __future__ import annotations

import argparse
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

from gf_testing import __version__, addon_sources
from gf_verify_install import TESTING_HOST_FILES

TOOLS = Path(__file__).resolve().parent
PACKAGE = TOOLS / "gf_testing"
ROOT = TOOLS.parent


def build(output: Path) -> tuple[Path, Path]:
    output.mkdir(exist_ok=True, parents=True)
    core = output / f"gf-testing-{__version__}.zip"
    extension = output / f"gf-testing-framework-{__version__}.zip"
    files = {
        name: PACKAGE / name.split("/", 1)[1] if "/" in name else TOOLS / name
        for name in TESTING_HOST_FILES
    }
    for name, source in addon_sources(PACKAGE, ROOT).items():
        files["addons/gf_testing/" + name] = source
    files["LICENSE"] = ROOT / "LICENSE.md"
    for name in ("project.godot", "tests/test_example.gd"):
        files["example/" + name] = PACKAGE / "example" / name
    for name in ("README.md", "CHANGELOG.md"):
        files[name] = PACKAGE / name
    adapter = "addons/gf_testing_framework/lifecycle.gd"
    adapter_files = {name: PACKAGE / name for name in (adapter, adapter + ".uid")}
    adapter_files["LICENSE"] = ROOT / "LICENSE.md"
    for destination, members in ((core, files), (extension, adapter_files)):
        with ZipFile(destination, "w") as archive:
            for name, source in sorted(members.items()):
                archive.writestr(ZipInfo(name), source.read_bytes(), compress_type=ZIP_DEFLATED)
    return core, extension


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT / "build/gf-testing")
    for artifact in build(parser.parse_args().output):
        print(artifact)
