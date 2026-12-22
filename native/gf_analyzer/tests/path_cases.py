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


HELPERS = '''extends SceneTree
class Store:
    func load() -> int: return 42
    func pick(label: String) -> String: return label

func _initialize() -> void:
    var store := Store.new()
    if store.load() != 42 or store.pick("res://game").length() != 10:
        quit(4)
        return
    print("res://game")
    display("res://game")
    var message := display(("res://game"))
    if message.length() != 10:
        quit(5)
        return
    var path := pick("res://game")
    var items := [
        load(path),
        load(pick("res://game")),
        ResourceLoader.load(pick("res://game")),
        load(([self.pick(("res://game"),)])[0]),
        load(choose("res://game", ("res://game"))),
        load(choose("res://game", "res://ga" + suffix())),
        load(default_path("res://game")),
    ]
    for item in items:
        if item == null or item.VALUE != 42:
            quit(6)
            return
    print("GF_HELPERS_OK ", items.size())
    quit()

func display(message: String) -> String:
    return message

func default_path(label: String) -> String:
    print(label)
    return "game/entry.gd"

func suffix() -> String: return "me"

func choose(message: String, folder: String) -> String:
    display(message)
    return pick(folder)

func pick(folder: String) -> String:
    var files := DirAccess.get_files_at(folder)
    return folder.path_join(files[0])
'''

CONSTANTS = '''extends SceneTree
const PATH = "res://game/entry.gd"
const DIR = "res://game/"
const A = preload(PATH)
const B = preload((DIR + "entry.gd"))
const C = preload("res://ga" + "me/entry.gd")
func _initialize() -> void:
    print("GF_CONST_OK ", A.VALUE, " ", B.VALUE, " ", C.VALUE)
    quit()
'''

VARIABLE_PRELOAD = '''extends SceneTree
func read(path: String):
    return preload(path)
'''

SAVE = '''extends SceneTree
func _initialize() -> void:
    var path := "user://gf_analyzer_probe.tres"
    if FileAccess.file_exists(path):
        quit(9)
        return
    var original := Resource.new()
    original.resource_name = "saved"
    if ResourceSaver.save(original, path) != OK:
        quit(10)
        return
    var by_name := load("user://gf_analyzer_probe.tres")
    var by_path := load(path)
    var by_loader := ResourceLoader.load((&"user://gf_analyzer_probe.tres"))
    var data := DirAccess.open("user://")
    var files := DirAccess.get_files_at("user://")
    var cleanup := DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    if cleanup != OK or not data or not files.has(path.get_file()):
        quit(11)
        return
    print("GF_SAVE_OK ", by_name.resource_name, " ", by_path.resource_name, " ", by_loader.resource_name)
    quit()
'''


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
        (root / "project.godot").write_text(f'config_version=5\n[application]\nconfig/name="{root.name}"\n', "utf8")
        (root / "game").mkdir()
        (root / "game/entry.gd").write_bytes(b"extends RefCounted\nconst VALUE = 42\n")
        (root / "app").mkdir()
        def engine(source, invalid=False):
            (root / "app/view.gd").write_bytes(source.encode())
            run = subprocess.run([godot, "--headless", "--path", root, "--quit-after", "120",
                                  "-s", "res://app/view.gd"], capture_output=True, timeout=90)
            output = (run.stdout + run.stderr).decode("utf8", errors="replace")
            if invalid:
                if run.returncode != 1 or "Preloaded path must be a constant string" not in output:
                    raise RuntimeError(output)
            elif run.returncode or "ERROR:" in output:
                raise RuntimeError(output)
            return output

        output = engine(script(cases))
        markers = [line for line in output.splitlines() if line.startswith("GF_PATH_OK")]
        if markers != [f"GF_PATH_OK {i} 42" for i in range(len(cases))]:
            raise RuntimeError(output)
        print(sys.platform, output.splitlines()[0], len(cases), "expressions resolved to game/entry.gd and 42")
        for source, marker in [(HELPERS, "GF_HELPERS_OK 7"), (CONSTANTS, "GF_CONST_OK 42 42 42"),
                               (SAVE, "GF_SAVE_OK saved saved saved")]:
            actual = engine(source)
            if actual.splitlines().count(marker) != 1:
                raise RuntimeError(actual)
            print(marker)
        engine(VARIABLE_PRELOAD, invalid=True)
        print("Nonconstant preload rejected by Godot")


if __name__ == "__main__":
    verify(sys.argv[1])
