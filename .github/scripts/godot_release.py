"""Pin editor archives, export templates and simulator sources to one Godot release."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import zipfile


VERSION = "4.8-stable"
COMMIT = "6b1d9928daae3867beddb1110a99468b4b09cf34"
TEMPLATES_SHA256 = "b8469c093e25fab3b78c8e3e12474cd962550116ba363eac7bb83adc9c730c78"
EDITORS = {
    ("win32", "x86_64"): ("win64.exe", "a7e86c1dcbf8a1846f5f26c3d35a2bdd222459b5fc74c52f13f4422941e38001"),
    ("linux", "x86_64"): ("linux.x86_64", "df6cc1aa1dab73ae61bfe9607a4cbcd8e9d8312f1c2792bc7234c2c3bb3b8893"),
    ("darwin", "arm64"): ("macos.arm64", "dfeed8673bc0795672fd895cec7ec0b0a7fe11185b1bff75cfe9883af6f1868a"),
    ("darwin", "x86_64"): ("macos.x86_64", "257f25b6b488a922db01ada7bb417284d77b8655cde27bb7f52a2835db39fdde"),
}


def editor_for(system: str, architecture: str) -> tuple[str, str]:
    """Return the exact editor filename (without .zip) and archive digest for this host."""
    architecture = {"amd64": "x86_64", "aarch64": "arm64"}.get(architecture.lower(), architecture.lower())
    if (system, architecture) not in EDITORS:
        raise ValueError(f"Unsupported Godot editor host: {system}/{architecture}")
    suffix, checksum = EDITORS[system, architecture]
    return f"Godot_v{VERSION}_{suffix}", checksum


def download(directory: Path, filename: str, expected: str) -> Path:
    """下载固定版本的 Godot 产物并校验 SHA-256，摘要不符时抛出 ValueError。"""
    path = directory / filename
    url = f"https://github.com/godotengine/godot-builds/releases/download/{VERSION}/{filename}"
    subprocess.run(["curl.exe" if os.name == "nt" else "curl", "--fail", "--silent", "--show-error", "--location", "--retry", "3",
                    "--max-time", "600", "--output", str(path), url], check=True, timeout=900)
    with path.open("rb") as stream:
        if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
            raise ValueError(f"Unexpected SHA-256 for {filename}")
    return path


def extract(archive: zipfile.ZipFile, member: str, target: Path) -> None:
    """将归档中的一个已选成员按字节写入目标文件，目标目录由调用方准备。"""
    with archive.open(member) as source, target.open("wb") as output:
        shutil.copyfileobj(source, output)


def install_templates(directory: Path, data: Path, names: list[str]) -> None:
    """Install only the requested members after verifying the release archive and version."""
    version = VERSION.replace("-", ".")
    target = data / "export_templates" / version
    target.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(download(directory, f"Godot_v{VERSION}_export_templates.tpz", TEMPLATES_SHA256)) as archive:
        if archive.read("templates/version.txt").decode("utf-8").strip() != version:
            raise ValueError("Unexpected Godot template version")
        for name in [*names, "version.txt"]:
            extract(archive, "templates/" + name, target / name)


def publish_editor(executable: Path) -> None:
    """Verify the running revision before handing the editor to subsequent CI steps."""
    actual = subprocess.check_output([str(executable), "--version"], text=True, timeout=60).strip()
    if actual.split()[0] != f"{VERSION.replace('-', '.')}.official.{COMMIT[:9]}":
        raise ValueError(f"Unexpected Godot revision: {actual}")
    with Path(os.environ["GITHUB_ENV"]).open("a", encoding="utf-8") as stream:
        stream.write(f"GF_GODOT_EXECUTABLE={executable}\n")
