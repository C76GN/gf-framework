"""Independent host for Godot tests. No GF Runtime or GUT dependency."""

from pathlib import Path

__version__ = "0.1.0"

# The released host and packager must agree on every file of the companion addon.
ADDON_FILES = (
    "case.gd", "case.gd.uid", "runner.gd", "runner.gd.uid", "plugin.gd", "plugin.gd.uid",
    "plugin.cfg", "cleanup.gd", "cleanup.gd.uid",
)


def addon_sources(package: Path, repository: Path | None = None) -> dict[str, Path]:
    """Use the shared cleanup implementation directly when building from source."""
    base = package if repository else package.parent
    files = {name: base / "addons/gf_testing" / name for name in ADDON_FILES}
    if repository:
        for suffix in (".gd", ".gd.uid"):
            files["cleanup" + suffix] = repository / "tests/gf_core/support" / ("gf_cleanup_scope" + suffix)
    return files
