"""Read project settings without executing project code."""

from __future__ import annotations

from collections.abc import Iterator
import json
import re


# Consume entire strings and comments so embedded headings and keys never change the section.
_RECORD = re.compile(
	r'(?m)^[ \t]*(?:\[(?P<section>[^\]\r\n"]*)\][ \t]*(?=;|\r?$)|(?P<key>[\w/]+|"(?:[^"\\\r\n]|\\.)*")[ \t]*=)'
	r'|;[^\r\n]*|"[^"\\]*(?:\\.[^"\\]*)*"'
)
_ARRAY = re.compile(r"\s*(?:(PackedStringArray)\s*\(|Array\s*\[\s*String\s*\]\s*\(\s*\[)")
_SPACE = re.compile(r"\s*(?:;[^\r\n]*\r?\n\s*)*")
_END = re.compile(r"[ \t]*(?:;[^\r\n]*)?(?:\r?\n|\Z)")


def godot_version(source: str) -> str:
	features = string_array_setting(source, "application", "config/features")
	return next((item for item in features if re.fullmatch(r"\d+\.\d+(?:\.\d+)?", item)), "")


def _assignments(source: str, section: str) -> Iterator[tuple[str, int]]:
	"""Share section and comment handling across all project.godot readers."""
	current = ""
	for match in _RECORD.finditer(source):
		if match["section"] is not None:
			current = match["section"].strip()
		elif current == section and match["key"] is not None:
			key = match["key"]
			if key.startswith('"'):
				try:
					key = json.loads(key)
				except ValueError:
					continue
			yield key, match.end()


def string_settings(source: str, section: str) -> dict[str, str | None]:
	"""Retain identical settings and distinguish an ambiguous assignment from an absent one."""
	source = source.removeprefix("\ufeff")
	decoder = json.JSONDecoder(strict=False)
	values: dict[str, str | None] = {}
	for name, start in _assignments(source, section):
		pos = _SPACE.match(source, start).end()
		value = None
		if source.startswith('"', pos):
			try:
				candidate, end = decoder.raw_decode(source, pos)
			except ValueError:
				pass
			else:
				if _END.match(source, end):
					value = candidate
		values[name] = value if values.get(name, value) == value else None
	return values


def string_array_setting(source: str, section: str, setting: str) -> list[str]:
	"""Read the last assignment in the requested project.godot section."""
	source = source.removeprefix("\ufeff")
	start = None
	for name, position in _assignments(source, section):
		if name == setting:
			start = position
	if start is None or not (prefix := _ARRAY.match(source, start)):
		return []
	end = re.compile(r"\)" if prefix[1] else r"\]\s*\)")
	decoder = json.JSONDecoder(strict=False)
	values: set[str] = set()
	pos = _SPACE.match(source, prefix.end()).end()
	while not (close := end.match(source, pos)):
		if not source.startswith('"', pos):
			return []
		try:
			value, pos = decoder.raw_decode(source, pos)
		except ValueError:
			return []
		values.add(value)
		pos = _SPACE.match(source, pos).end()
		if source.startswith(",", pos):
			pos = _SPACE.match(source, pos + 1).end()
		elif not end.match(source, pos):
			return []
	return sorted(values) if _END.match(source, close.end()) else []
