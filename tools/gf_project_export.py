"""Validate a final package or its extracted inventory without executing its contents."""

import hashlib
import os
import re
import stat
import struct
import zipfile

import gf_verify_install as install
from gf_project_evidence import relative, require, verdict


def parse_remap(text):
    """Read the unambiguous single-target subset of Godot's remap format."""
    section, destination = None, None
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith((";", "#")):
            continue
        if line.startswith("["):
            require(line == "[remap]" and section is None, "unsupported or repeated remap section")
            section = "remap"
            continue
        match = re.fullmatch(r'path[ \t]*=[ \t]*"(res://[^"\\]+)"(?:[ \t]*;.*)?', line)
        require(section == "remap" and match and destination is None, "invalid or ambiguous resource redirect")
        destination = relative(match[1])
    require(destination is not None, "unresolved resource redirect")
    return destination


def _archive_entry(name, stream, size, md5=None):
    """Hash singly, with a bounded read for small Godot resource redirects."""
    path = relative(name)
    redirect = path.endswith(".remap")
    require(not redirect or size <= 1 << 20, "oversized resource redirect")
    digest = hashlib.sha256()
    check = hashlib.md5(usedforsecurity=False) if md5 is not None else None
    content = bytearray()
    while size:
        chunk = stream.read(min(1 << 20, size))
        require(chunk, f"short read: {path}")
        size -= len(chunk)
        digest.update(chunk)
        if check is not None:
            check.update(chunk)
        if redirect:
            content.extend(chunk)
    if check is not None:
        require(check.digest() == md5, f"damaged PCK entry: {path}")
    result = {"path": path, "sha256": digest.hexdigest()}
    if redirect:
        result["destination"] = parse_remap(content.decode("utf-8-sig"))
    return result


def _pck_entries(stream, length):
    """Only standalone, unencrypted Godot v4 packs with a trailing directory."""
    def unpack(fmt):
        data = stream.read(struct.calcsize(fmt))
        require(len(data) == struct.calcsize(fmt), "truncated PCK")
        return struct.unpack(fmt, data)

    magic, version, major, _, _, flags, base, directory = unpack("<4s5I2Q")
    require((magic, version, major, flags) == (b"GDPC", 4, 4, 2)
            and 40 <= base <= directory < length, "unsupported PCK header")
    stream.seek(directory)
    count, = unpack("<I")
    require(0 < count <= 200000 and length - directory <= 128 << 20, "invalid PCK directory")
    index = []
    for _ in range(count):
        n, = unpack("<I")
        require(0 < n <= 4096, "invalid PCK path")
        path = stream.read(n).rstrip(b"\0").decode("utf8")
        offset, size, checksum, attributes = unpack("<QQ16sI")
        require(not attributes and base + offset + size <= directory, f"invalid PCK entry: {path}")
        index.append((base + offset, size, path, checksum))
    entries = []
    end = base
    for start, size, name, checksum in sorted(index):
        require(start >= end, "overlapping PCK entries")
        stream.seek(start)
        entries.append(_archive_entry(name, stream, size, checksum))
        end = start + size
    return entries


def archive_inventory(path, target):
    """Inspect the release itself without extracting or executing any of its files."""
    with path.open("rb") as stream:
        before = os.fstat(stream.fileno())
        require(0 < before.st_size <= 8 << 30, "invalid package size")
        if stream.read(4) == b"GDPC":
            stream.seek(0)
            entries = _pck_entries(stream, before.st_size)
        else:
            with zipfile.ZipFile(stream) as archive:
                files = archive.infolist()
                require(0 < len(files) <= 200000 and sum(f.file_size for f in files) <= 8 << 30,
                        "ZIP exceeds file or byte budget")
                entries = []
                for f in files:
                    require(not stat.S_ISLNK(f.external_attr >> 16) and f.filename == f.orig_filename,
                            "unsupported ZIP link or name")
                    if not f.is_dir():
                        with archive.open(f) as data:
                            entries.append(_archive_entry(f.filename, data, f.file_size))
        after = path.stat()
        require(os.path.samestat(before, after) and before.st_mtime_ns == after.st_mtime_ns
                and before.st_size == after.st_size, "package changed during check")
    return dict(target=target, complete=True, entries=entries)


def check_export(policy, inventory_data):
    """Check the extracted final package inventory, preserving both physical and remapped paths."""
    target = policy["target"]
    require(isinstance(target, str) and target and inventory_data["target"] == target, "wrong target")
    entries = inventory_data["entries"]
    require(inventory_data.get("complete") is True and type(entries) is list and entries,
            "incomplete package inventory")
    files, logical, aliases = {}, {}, set()
    for entry in entries:
        path = relative(entry["path"])
        canonical = install.safe(path)
        require(canonical not in aliases, f"ambiguous entry: {path}")
        aliases.add(canonical)
        files[path] = entry
        key = path.removesuffix(".remap")
        logical.setdefault(key, []).append(path)
    required = policy["required"]
    blocked = policy.get("forbidden", [])
    require(type(required) is list and type(blocked) is list and (required or blocked), "empty export policy")
    missing = sorted({relative(x) for x in required} - (set(files) | set(logical)))
    forbidden = set()
    for raw in blocked:
        prefix = relative(raw.removesuffix("/"))
        for key, names in logical.items():
            if key == prefix or key.startswith(prefix + "/") or prefix in names:
                forbidden.update(names)
    errors = []
    for name, entry in files.items():
        if name.endswith(".remap"):
            require("destination" in entry, f"unverified remap: {name}")
            destination = relative(entry["destination"])
            if destination not in files or destination.endswith(".remap"):
                errors.append("missing or chained remap destination: " + name)
    for name, digest in policy.get("sha256", {}).items():
        if not re.fullmatch("[0-9a-f]{64}", digest) or files.get(relative(name), {}).get("sha256") != digest:
            errors.append("hash mismatch: " + name)
    if missing or forbidden:
        errors.append("package contents differ from policy")
    return verdict(errors, target=target, entries=len(files), missing=missing, forbidden=sorted(forbidden))
