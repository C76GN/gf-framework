"""为 Windows CI 安装固定版本的 Rust、Godot 编辑器和经过摘要校验的导出模板。"""
import os
from pathlib import Path
import platform
import subprocess
import sys
import tomllib
import zipfile

from godot_release import download, editor_for, extract, install_templates, publish_editor


def main() -> None:
    """安装 Windows 原生验收所需的工具链、编辑器和模板，并向后续 CI 步骤公布编辑器路径。"""
    root = Path(__file__).resolve().parents[2]
    toolchain = tomllib.loads((root / "native/gf_native/rust-toolchain.toml").read_text(encoding="utf-8"))["toolchain"]
    subprocess.run(["rustup", "toolchain", "install", toolchain["channel"], "--profile", toolchain["profile"],
                    "--component", ",".join(toolchain["components"])], check=True, timeout=600)
    directory = Path(os.environ["RUNNER_TEMP"]) / "gf-native-godot"
    directory.mkdir(exist_ok=True)
    editor, checksum = editor_for(sys.platform, platform.machine())
    with zipfile.ZipFile(download(directory, editor + ".zip", checksum)) as archive:
        extract(archive, editor, directory / editor)
    templates = [f"windows_{profile}_x86_64{suffix}.exe"
                 for profile in ("debug", "release") for suffix in ("", "_console")]
    install_templates(directory, Path(os.environ["APPDATA"]) / "Godot", templates)
    publish_editor(directory / editor)


if __name__ == "__main__":
    main()
