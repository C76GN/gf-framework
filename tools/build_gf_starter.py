"""Assemble the runnable GF Starter ZIP from the release checkout."""

from __future__ import annotations

import argparse
from pathlib import Path
import tempfile
import zipfile

import build_asset_store_package as addon_package


STARTER = addon_package.ROOT / "starters/gf"
ADDON = addon_package.ADDON_ROOT
MODULE_TOOL = "tools/project_bootstrap"


def archive_name(version: str) -> str:
	return f"gf-starter-{version}.zip"


def archive_sources() -> dict[str, Path]:
	"""Keep the first scene, tool and GF runtime independent of any installed host."""
	files = {
		name: STARTER / name for name in (
			"project.godot", "main.tscn", "README.md", "modules/.gitkeep", "shared/.gitkeep",
			"examples/counter.gd", "examples/counter.tscn",
			"addons/gf_starter/plugin.cfg", "addons/gf_starter/plugin.gd",
		)
	}
	# The read-only example shown in existing projects is the actual starter entry.
	files["main.gd"] = ADDON / MODULE_TOOL / "templates/empty.gd.txt"
	for name in (
		"plugin.cfg", "plugin.gd", "plugin.gd.uid", "LICENSE.md", "icon.png",
		"editor_text_catalogs.json", "editor_extension_text.json", "gf_builtin_tool_contributions.json",
	):
		files["addons/gf/" + name] = ADDON / name
	for directory in ("kernel", MODULE_TOOL):
		for path in addon_package.iter_package_files(ADDON / directory):
			files[path.relative_to(addon_package.ROOT).as_posix()] = path
	return files


def build_archive(output: Path) -> None:
	"""Write the same deterministic archive for local smoke tests and tagged releases."""
	output.parent.mkdir(parents=True, exist_ok=True)
	with tempfile.TemporaryDirectory(dir=output.parent) as temporary:
		candidate = Path(temporary) / output.name
		with zipfile.ZipFile(candidate, "w", compression=zipfile.ZIP_DEFLATED) as archive:
			for name, path in sorted(archive_sources().items()):
				addon_package.write_file(archive, path, name)
		candidate.replace(output)


if __name__ == "__main__":
	parser = argparse.ArgumentParser(description=__doc__)
	parser.add_argument("--output", type=Path, help="Output ZIP. Defaults to build/ in the repository.")
	args = parser.parse_args()
	output = args.output or addon_package.ROOT / "build" / archive_name(addon_package.read_plugin_version())
	build_archive(output)
	print(output.resolve())
