"""Bundle exactly one host executable, dependency notices and its raw SHA-256 receipt."""

import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys


def build():
    crate = Path(__file__).resolve().parent
    repository = crate.parents[1]
    metadata = json.loads(subprocess.check_output(
        ["cargo", "metadata", "--format-version", "1", "--locked", "--offline"], cwd=crate,
    ))
    destination = Path(metadata["target_directory"]) / "distribution"
    destination.mkdir(parents=True, exist_ok=False)
    filename = "gf-analyzer.exe" if sys.platform == "win32" else "gf-analyzer"
    binary = destination / filename
    shutil.copy2(destination.parent / "release" / filename, binary)
    checksum = hashlib.sha256(binary.read_bytes()).hexdigest()
    (destination / "SHA256SUMS").write_text(f"{checksum}  {filename}\n", encoding="ascii", newline="\n")
    shutil.copyfile(repository / "LICENSE.md", destination / "LICENSE.md")
    shutil.copyfile(crate / "README.md", destination / "README.md")
    toolchain = Path(subprocess.check_output(["rustc", "--print", "sysroot"], cwd=crate, text=True).strip())
    shutil.copyfile(toolchain / "share/doc/rust/COPYRIGHT.html", destination / "RUST-STDLIB-NOTICES.html")
    notices = []
    for package in metadata["packages"]:
        if not package.get("source"):
            continue
        name, version = package["name"], package["version"]
        folder = Path(package["manifest_path"]).parent
        notices.append(f'{name} {version} ({package["license"]})\nhttps://static.crates.io/crates/{name}/{name}-{version}.crate')
        files = sorted(f for f in folder.iterdir() if f.name.startswith(("LICENSE", "COPYRIGHT", "NOTICE")) and f.is_file())
        if files:
            notices.extend(f.read_text(encoding="utf8") for f in files)
        elif name == "unicode-casefold" and version == "0.2.0":
            # This crate declares a dual license in Cargo.toml and ships no separate license files.
            notices.append("Author: Chris Wong. Apache License, Version 2.0 (included above).")
        else:
            raise ValueError(f"Review missing dependency notices for {name}")
    (destination / "THIRD_PARTY_NOTICES.txt").write_text("\n\n".join(notices), encoding="utf8", newline="\n")
    print(binary, checksum)


if __name__ == "__main__":
    build()
