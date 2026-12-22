"""v6 ownership uses Unicode 17 NFC followed by full case folding."""

from __future__ import annotations

import functools
import json
from pathlib import Path
import unicodedata


_VERSION = "17.0.0"


@functools.cache
def _tables() -> dict:
	data = json.loads((Path(__file__).resolve().parents[1] / "knowledge/ownership_unicode.json").read_bytes())
	if data["unicode_version"] != _VERSION:
		raise ValueError("Unexpected Unicode version for v6 ownership")
	return data


def _pair(left: str, right: str, compose: dict[str, str]) -> str | None:
	# Hangul L + V and LV + T are algorithmic in Unicode normalization.
	lead, vowel = ord(left) - 0x1100, ord(right) - 0x1161
	if 0 <= lead < 19 and 0 <= vowel < 21:
		return chr(0xAC00 + (lead * 21 + vowel) * 28)
	syllable, tail = ord(left) - 0xAC00, ord(right) - 0x11A7
	if 0 <= syllable < 11172 and syllable % 28 == 0 and 1 <= tail < 28:
		return chr(ord(left) + tail)
	return compose.get(left + right)


def _nfc(value: str, data: dict) -> str:
	"""Normalize with the shipped database when the interpreter has another UCD."""
	classes, decomposition = data["classes"], data["decompose"]
	ordered, marks = [], []
	for ch in value:
		for part in decomposition.get(ch, ch):
			if classes.get(part, 0):
				marks.append(part)
			else:
				ordered.extend(sorted(marks, key=classes.__getitem__))
				marks.clear()
				ordered.append(part)
	ordered.extend(sorted(marks, key=classes.__getitem__))
	output = []
	starter, previous = -1, 0
	for part in ordered:
		rank = classes.get(part, 0)
		if starter >= 0 and (not previous or previous < rank):
			pair = _pair(output[starter], part, data["compose"])
			if pair:
				output[starter] = pair
				continue
		if not rank:
			starter = len(output)
		output.append(part)
		previous = rank
	return "".join(output)


def ownership_key(value: str) -> str:
	"""Use one version for both identity operations, also on older Kit hosts."""
	if value.isascii() or unicodedata.unidata_version == _VERSION:
		return unicodedata.normalize("NFC", value).casefold()
	data = _tables()
	fold = data["fold"]
	return "".join(fold.get(ch, ch) for ch in _nfc(value, data))
