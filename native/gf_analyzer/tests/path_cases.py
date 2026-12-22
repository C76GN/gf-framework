"""Host evidence for the exact scripts used in the native and Kit tests."""

from pathlib import Path
import subprocess
import sys
import tempfile


LOADS = [
    'load("res://game/entry.gd")',
    'load("game/entry.gd")',
    'load((&"res://game/entry.gd"),)',
    'ResourceLoader.load(&"res://game/entry.gd")',
    'ResourceLoader.load((&"game/entry.gd"), "Script")',
    'preload(("../game/entry.gd"),)',
    r'preload(r"..\game\entry.gd")',
    r'load(r"game\entry.gd")',
    r'load("game\\entry.gd")',
    r'load("res://ga\u006de/entry.gd")',
    r'load(&"res://ga\U00006de/entry.gd")',
    r'preload("../ga\u006de/entry.gd")',
]
STATIC_EXPRESSION = 'preload(("res://ga") + ("me/entry.gd"))'


def directory_cases():
    for arg in ('"res://game"', '&"res://game"', 'r"res://game"', r'"res://ga\u006de"'):
        call = f'DirAccess.get_files_at(({arg}))'
        yield [f'var files := {call}'], 'load("game/%s" % files[0])'
        yield [], f'load("game/%s" % {call}[0])'
        yield [], f'ResourceLoader.load(("game/" + ({call})[0]))'
        yield [], f'load("game/%s" % [{{"entries": {call}}}][0]["entries"][0])'


def script(cases):
    lines = ["extends SceneTree", "func _initialize() -> void:"]
    for i, (prelude, expression) in enumerate(cases):
        lines.append("\tif true:")
        lines.extend("\t\t" + line for line in prelude)
        lines.extend([
            f"\t\tvar item: Script = {expression}",
            '\t\tif item == null or item.VALUE != 42 or item.resource_path != "res://game/entry.gd":',
            "\t\t\tquit(2)",
            "\t\t\treturn",
            f'\t\tprint("GF_PATH_OK {i} ", item.VALUE)',
        ])
    return "\n".join([*lines, "\tquit()", ""])


def verify(godot):
    cases = [([], expr) for expr in LOADS] + list(directory_cases()) + [([], STATIC_EXPRESSION)]
    with tempfile.TemporaryDirectory(prefix="gf-godot-paths-") as temp:
        root = Path(temp)
        (root / "project.godot").write_bytes(b'config_version=5\n[application]\nconfig/name="Paths"\n')
        (root / "game").mkdir()
        (root / "game/entry.gd").write_bytes(b"extends RefCounted\nconst VALUE = 42\n")
        (root / "app").mkdir()
        (root / "app/view.gd").write_bytes(script(cases).encode())
        run = subprocess.run([godot, "--headless", "--path", root, "--quit-after", "120",
                              "-s", "res://app/view.gd"], capture_output=True, timeout=90)
        output = (run.stdout + run.stderr).decode("utf8", errors="replace")
        markers = [line for line in output.splitlines() if line.startswith("GF_PATH_OK")]
        if run.returncode or "ERROR:" in output or markers != [f"GF_PATH_OK {i} 42" for i in range(len(cases))]:
            raise RuntimeError(output)
        print(sys.platform, output.splitlines()[0], len(cases), "expressions resolved to game/entry.gd and 42")


if __name__ == "__main__":
    verify(sys.argv[1])
