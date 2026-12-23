"""Pin the release inputs for the Godot project creator in a GF source checkout."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess

from gf_path_security import read_pinned_regular_file

ROOT = Path(__file__).resolve().parents[1]
ADDON = ROOT / "addons/gf"
CREATOR = "tools/project_bootstrap/"
MANIFEST = CREATOR + "starter_manifest.json"
ANCHOR = CREATOR + "gf_project_bootstrap_templates.gd"
DIGEST = re.compile(rb'(?m)^const _MANIFEST_SHA256: String = "([0-9a-f]{64})"$')
PLUGIN_FILES = (
	"plugin.cfg", "plugin.gd", "plugin.gd.uid", "LICENSE.md", "icon.png",
	"editor_text_catalogs.json", "editor_extension_text.json", "gf_builtin_tool_contributions.json",
)


def release_paths() -> list[str]:
	"""Only tracked GF source inputs may enter the release list."""
	names = subprocess.check_output(
		["git", "ls-files", "-z", "--", "kernel", CREATOR], cwd=ADDON,
	).decode("utf-8").split("\0")
	return sorted([*PLUGIN_FILES, *(
		name for name in names if name != MANIFEST and name.endswith((".gd", ".gd.uid", ".json", ".txt"))
	)])


def read_input(name: str) -> bytes:
	data = read_pinned_regular_file(ADDON, name, max_bytes=16 * 1024 * 1024)
	if not data:
		raise ValueError(f"Empty starter input: {name}")
	return data if name == "icon.png" else data.replace(b"\r\n", b"\n")


def build() -> tuple[bytes, bytes]:
	entries: dict[str, str] = {}
	anchor = read_input(ANCHOR)
	matches = list(DIGEST.finditer(anchor))
	if len(matches) != 1:
		raise ValueError("Expected one starter manifest digest constant.")
	start, end = matches[0].span(1)
	for name in release_paths():
		# Only the anchor's own digest field is zeroed to break the recursive hash.
		content = anchor[:start] + b"0" * 64 + anchor[end:] if name == ANCHOR else read_input(name)
		entries[name] = hashlib.sha256(content).hexdigest()
	payload = (json.dumps(entries, indent=2, sort_keys=True) + "\n").encode("utf-8")
	return payload, anchor[:start] + hashlib.sha256(payload).hexdigest().encode("ascii") + anchor[end:]


def main() -> int:
	parser = argparse.ArgumentParser(description=__doc__)
	parser.add_argument("--write", action="store_true", help="Update the tracked release list and its digest.")
	args = parser.parse_args()
	payload, script = build()
	if args.write:
		(ADDON / MANIFEST).write_bytes(payload)
		(ADDON / ANCHOR).write_bytes(script)
	elif read_input(MANIFEST) != payload or read_input(ANCHOR) != script:
		print("Starter inputs changed. Review the diff, run tools/gf_starter_manifest.py --write and retest both templates.")
		return 1
	print("Starter manifest SHA-256", hashlib.sha256(payload).hexdigest())
	return 0


if __name__ == "__main__":
	raise SystemExit(main())
