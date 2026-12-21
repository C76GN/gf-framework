"""Rebuild the Godot editor's Unicode data from the same primitives as Kit v6.

Maintainer-only tool. The installed editor reads the checked-in table without Python.
Regenerate with the matching Unicode version and update the pin in gf_scaffold_path_identity.gd.
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import unicodedata as ucd


def generate() -> bytes:
	fold, classes, decompose, compose = {}, {}, {}, {}
	for code in range(0x110000):
		char = chr(code)
		if char.casefold() != char:
			fold[char] = char.casefold()
		if rank := ucd.combining(char):
			classes[char] = rank
		# Hangul syllable composition is algorithmic. Compatibility mappings are excluded.
		if 0xAC00 <= code < 0xD7A4:
			continue
		raw = ucd.decomposition(char)
		if not raw or raw.startswith("<"):
			continue
		decompose[char] = ucd.normalize("NFD", char)
		pair = "".join(chr(int(part, 16)) for part in raw.split())
		if len(pair) == 2 and ucd.normalize("NFC", pair) == char:
			compose[pair] = char
	data = dict(unicode_version=ucd.unidata_version, fold=fold, classes=classes, decompose=decompose, compose=compose)
	return json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


if __name__ == "__main__":
	table = generate()
	target = Path(__file__).resolve().parents[4] / "addons/gf/tools/project_bootstrap/templates/modules/ownership_unicode.json"
	target.write_bytes(table + b"\n")
	print(ucd.unidata_version, len(table), hashlib.sha256(table).hexdigest())
