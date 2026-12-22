"""Rebuild the v6 consumers' Unicode data from the same primitives as Kit v6.

Maintainer-only tool. The installed editor reads the checked-in table without Python.
Run with a matching Python. Installed tools ship their own copy and require no shared installation.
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


VERSION = "17.0.0"
TABLE_SHA256 = "dc8cfb928a7feaf76ec0ec397013dad90ddef9da6c19a32833c856122b7a6685"


def table_paths() -> tuple[Path, ...]:
	root = Path(__file__).resolve().parents[4] / "addons/gf/tools"
	return (
		root / "project_bootstrap/templates/modules/ownership_unicode.json",
		root / "ai_developer/knowledge/ownership_unicode.json",
	)


def check_tables() -> None:
	editor, kit = table_paths()
	installed = []
	if editor.parent.is_dir():
		installed.append(editor)
	if (kit.parents[1] / "gf_ai/ownership_unicode.py").is_file():
		installed.append(kit)
	if not installed:
		raise FileNotFoundError("Missing v6 Unicode ownership tables")
	for target in installed:
		if hashlib.sha256(target.read_bytes().strip()).hexdigest() != TABLE_SHA256:
			raise ValueError(f"Unicode {VERSION} ownership data mismatch: {target}")


if __name__ == "__main__":
	if ucd.unidata_version != VERSION:
		raise SystemExit(f"Regeneration requires Unicode {VERSION}, found {ucd.unidata_version}")
	table = generate()
	for target in table_paths():
		if target.is_file():
			target.write_bytes(table + b"\n")
	print(ucd.unidata_version, len(table), hashlib.sha256(table).hexdigest())
	check_tables()
