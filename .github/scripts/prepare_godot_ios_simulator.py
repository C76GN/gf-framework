"""Inspect and complete simulator slices in a private copy of the pinned Godot iOS template."""
import argparse
import copy
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile


MEMBERS = {
    f"{name}.ios.{profile}.xcframework/ios-arm64_x86_64-simulator/{name}.a": (profile, name)
    for profile in ("debug", "release") for name in ("libgodot", "libgodot_camera")
}


def _architectures(path: Path) -> set[str]:
    """Read the actual Mach-O slices. The XCFramework directory may overstate support."""
    return set(subprocess.check_output(["xcrun", "lipo", "-archs", str(path)], text=True).split())


def _copy_member(source: zipfile.ZipFile, member: str, target: Path) -> None:
    """Copy a single unambiguous library into the private working directory."""
    if source.namelist().count(member) != 1:
        raise ValueError(f"Missing or duplicate simulator library: {member}")
    with source.open(member) as original, target.open("wb") as stream:
        shutil.copyfileobj(original, stream)


def missing_profiles(template: Path) -> list[str]:
    """Return only profiles missing arm64, refusing unexpected layouts or missing Intel support."""
    missing = set()
    with tempfile.TemporaryDirectory() as temp, zipfile.ZipFile(template) as source:
        path = Path(temp) / "original.a"
        for member, (profile, _) in MEMBERS.items():
            _copy_member(source, member, path)
            arches = _architectures(path)
            if "x86_64" not in arches:
                raise ValueError(f"Missing x86_64 simulator library: {member}")
            if "arm64" not in arches:
                missing.add(profile)
    return sorted(missing)


def _digest(path: Path) -> str:
    """Hash the complete template handed to the exporter."""
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def verify_cached(template: Path) -> None:
    """Reject damaged or incomplete cache entries before invoking the exporter."""
    checksum = template.with_suffix(".zip.sha256").read_text(encoding="ascii").strip()
    if _digest(template) != checksum or missing_profiles(template):
        raise ValueError("Invalid cached Godot iOS simulator template")


def prepare(template: Path, libraries: Path, output: Path) -> None:
    """Add only missing arm64 slices, verify every output library and publish a checksum."""
    if output.resolve() == template.resolve():
        raise ValueError("Choose a new template path for the simulator.")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as temporary, zipfile.ZipFile(template) as source:
        directory = Path(temporary)
        candidate = directory / "ios.zip"
        with zipfile.ZipFile(candidate, "w") as destination:
            for entry in source.infolist():
                with destination.open(copy.copy(entry), "w") as target:
                    if entry.filename not in MEMBERS:
                        with source.open(entry) as original:
                            shutil.copyfileobj(original, target)
                        continue
                    profile, name = MEMBERS[entry.filename]
                    path = directory / "original.a"
                    _copy_member(source, entry.filename, path)
                    arches = _architectures(path)
                    if "x86_64" not in arches:
                        raise ValueError(f"Missing x86_64 simulator library: {entry.filename}")
                    if "arm64" not in arches:
                        apple = libraries / f"{name}.ios.template_{profile}.arm64.simulator.a"
                        if _architectures(apple) != {"arm64"}:
                            raise ValueError(f"Expected an arm64 simulator library: {apple}")
                        universal = directory / "universal.a"
                        subprocess.run(["xcrun", "lipo", "-create", str(path), str(apple),
                                        "-output", str(universal)], check=True)
                        path = universal
                    subprocess.run(["xcrun", "lipo", str(path), "-verify_arch", "arm64", "x86_64"], check=True)
                    with path.open("rb") as stream:
                        shutil.copyfileobj(stream, target)
        if not set(MEMBERS).issubset(source.namelist()):
            raise ValueError("Incomplete Godot iOS simulator template")
        checksum = candidate.with_suffix(".zip.sha256")
        checksum.write_text(_digest(candidate) + "\n", encoding="ascii")
        candidate.replace(output)
        checksum.replace(output.with_suffix(".zip.sha256"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--template", required=True, type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--missing", action="store_true")
    mode.add_argument("--verify-cached", action="store_true")
    parser.add_argument("--libraries", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.missing:
        print(" ".join(missing_profiles(args.template)))
    elif args.verify_cached:
        verify_cached(args.template)
    elif args.libraries and args.output:
        prepare(args.template, args.libraries, args.output)
    else:
        parser.error("Preparing a template requires --libraries and --output.")
