"""Read the declared engine series and string-array settings without executing project code."""

from __future__ import annotations

import re


def godot_version(source: str) -> str:
	features = string_array_setting(source, "config/features")
	return next((item for item in features if re.fullmatch(r"\d+\.\d+(?:\.\d+)?", item)), "")


def string_array_setting(source: str, setting: str) -> list[str]:
	pattern = re.compile(rf"(?m)^\s*{re.escape(setting)}\s*=\s*(?P<value>[^\r\n]+?)\s*$")
	match = pattern.search(source)
	if match is None:
		return []
	value = match.group("value")
	packed_prefix = "PackedStringArray("
	typed_prefix = "Array[String](["
	if value.startswith(packed_prefix) and value.endswith(")"):
		content = value[len(packed_prefix):-1]
	elif value.startswith(typed_prefix) and value.endswith("])"):
		content = value[len(typed_prefix):-2]
	else:
		return []
	return sorted(set(re.findall(r'"((?:[^"\\]|\\.)*)"', content)))
