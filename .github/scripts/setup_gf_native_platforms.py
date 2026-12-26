"""为 Linux 或 Apple 原生验收安装版本匹配的 Godot 编辑器与导出模板。"""
import os
from pathlib import Path
import platform
import subprocess
import sys
import zipfile

from godot_release import download, editor_for, extract, install_templates, publish_editor


def main() -> None:
    """准备当前 CI 目标使用的 Godot 编辑器及其导出模板。"""
    name, checksum = editor_for(sys.platform, platform.machine())
    directory = Path(os.environ['RUNNER_TEMP']) / 'gf-native-editor'
    directory.mkdir(exist_ok=True)
    editor = download(directory, name + '.zip', checksum)
    if sys.platform == 'darwin':
        subprocess.run(['ditto', '-x', '-k', str(editor), str(directory)], check=True)
        executable = directory / 'Godot.app/Contents/MacOS/Godot'
        data = Path.home() / 'Library/Application Support/Godot'
        templates = ['ios.zip']
    else:
        executable = directory / name
        with zipfile.ZipFile(editor) as archive:
            extract(archive, name, executable)
        executable.chmod(0o755)
        data = Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share') / 'godot'
        templates = ['linux_debug.x86_64', 'linux_release.x86_64', 'android_debug.apk', 'android_release.apk']
    install_templates(directory, data, templates)
    publish_editor(executable)


if __name__ == '__main__':
    main()
