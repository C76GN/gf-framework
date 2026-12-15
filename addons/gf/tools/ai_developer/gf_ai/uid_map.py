"""Read a Godot-produced UID map lazily. Audits never start the engine."""

from __future__ import annotations

import re
from pathlib import Path

from .paths import (
	normalize_portable_ownership_path, read_bounded_bytes, read_json_object,
	resolve_project_path, resource_path_identity, sha256_bytes,
)
from .project_settings import godot_version


_MAP = ".godot/gf_uid_map.json"
_CACHE = ".godot/uid_cache.bin"
_MAX_VERIFICATION_BYTES = 128 * 1024 * 1024


class UIDMap:
	"""Bind one export to the project, engine series and imported cache, then verify targets on demand."""

	def __init__(self, project: Path) -> None:
		self.project = project
		self._entries: dict[str, dict[str, str]] | None = None
		self._checked: dict[str, str] = {}
		self._remaining = _MAX_VERIFICATION_BYTES

	def resolve(self, uid: str) -> str:
		"""Return the verified resource path, or an empty string if evidence is missing or stale."""
		if self._entries is None:
			try:
				self._entries = self._load()
			except (OSError, ValueError):
				self._entries = {}
		if uid not in self._entries:
			return ""
		if uid not in self._checked:
			entry = self._entries[uid]
			path = entry["path"]
			try:
				for suffix, key in (("", "source"), (".uid", "uid"), (".import", "import")):
					target = resolve_project_path(self.project, path[6:] + suffix)
					actual = sha256_bytes(self._read(target)) if not suffix or target.exists() else ""
					if entry.get(key) != actual:
						raise ValueError("UID target changed")
				self._checked[uid] = path
			except (OSError, ValueError):
				self._checked[uid] = ""
		return self._checked[uid]

	def _read(self, path: Path) -> bytes:
		data = read_bounded_bytes(path, self._remaining)
		self._remaining -= len(data)
		return data

	def _load(self) -> dict[str, dict[str, str]]:
		data = read_json_object(resolve_project_path(self.project, _MAP, must_exist=True))
		if type(data.get("schema_version")) is not int or data["schema_version"] != 1:
			return {}
		project = self._read(resolve_project_path(self.project, "project.godot"))
		version = data.get("godot_version")
		if not isinstance(version, str) or not re.fullmatch(r"\d+\.\d+\.\d+", version):
			return {}
		if godot_version(project.decode("utf-8")) not in (version, version.rpartition(".")[0]):
			return {}
		if data.get("project_sha256") != sha256_bytes(project):
			return {}
		if data.get("cache_sha256") != sha256_bytes(self._read(resolve_project_path(self.project, _CACHE))):
			return {}
		entries = data.get("entries")
		if not isinstance(entries, dict):
			return {}
		result: dict[str, dict[str, str]] = {}
		seen: dict[str, str] = {}
		for uid, entry in entries.items():
			if not isinstance(entry, dict) or not re.fullmatch(r"uid://[a-z0-9]+", uid):
				continue
			path = entry.get("path")
			if not isinstance(path, str) or not normalize_portable_ownership_path(path):
				continue
			identity = resource_path_identity(path)
			if identity in seen:
				result.pop(seen[identity], None)
				continue
			seen[identity] = uid
			result[uid] = entry
		return result
