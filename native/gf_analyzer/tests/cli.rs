//! Exercise the shipped executable with no interpreter, package manager, or engine in PATH.
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    env, fs,
    path::PathBuf,
    process::Command,
    sync::atomic::{AtomicUsize, Ordering},
};

static CASE: AtomicUsize = AtomicUsize::new(0);
struct Project {
    root: PathBuf,
    data: Value,
}
impl Project {
    fn new() -> Self {
        let root = env::temp_dir().join(format!(
            "gf-模块 {}-{}",
            std::process::id(),
            CASE.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&root).unwrap();
        for d in ["app", "game", "intent"] {
            fs::create_dir(root.join(d)).unwrap()
        }
        let data = json!({"schema_version":6, "framework":{"adapter_boundaries":[]},
        "architecture":{"path_roles":[],"owned_resources":[],"modules":[
          {"id":"app","roots":["res://app"],"allowed_dependencies":["game"],"forbidden_dependencies":[],"ownership":"project"},
          {"id":"game","roots":["res://game"],"allowed_dependencies":[],"forbidden_dependencies":[],"ownership":"project"}
        ]}});
        Self { root, data }
    }
    fn command(&self) -> Command {
        let mut cmd = Command::new(env!("CARGO_BIN_EXE_gf-analyzer"));
        cmd.env_clear().env("PATH", "");
        #[cfg(windows)]
        cmd.env("SystemRoot", env::var_os("SystemRoot").unwrap());
        cmd.current_dir(&self.root)
            .args(["check-modules", "--project-root"])
            .arg(&self.root)
            .args([
                "--contract",
                "intent/custom.json",
                "--request-id",
                "test-id",
                "--json",
            ]);
        cmd
    }
    fn check(&self, expected: i32) -> Value {
        let raw = serde_json::to_vec_pretty(&self.data).unwrap();
        let path = self.root.join("intent/custom.json");
        fs::write(&path, &raw).unwrap();
        let sha = format!("{:x}", Sha256::digest(&raw));
        let r = self
            .command()
            .args(["--expected-sha256", &sha])
            .output()
            .unwrap();
        let out: Value = serde_json::from_slice(&r.stdout).unwrap();
        assert_eq!(r.status.code(), Some(expected), "{out}");
        assert_eq!(fs::read(&path).unwrap(), raw);
        assert_eq!(out["protocol_version"], 1);
        if expected != 2 {
            assert_eq!(out["request_id"], "test-id");
            assert_eq!(out["contract_sha256"], sha);
            assert_eq!(out["contract_path"], "intent/custom.json");
            assert_eq!(out["ok"], expected == 0);
        }
        out
    }
    fn file(&self, path: &str, text: &str) {
        fs::write(self.root.join(path), text).unwrap()
    }
}
impl Drop for Project {
    fn drop(&mut self) {
        fs::remove_dir_all(&self.root).unwrap()
    }
}

#[test]
fn adapter_ids_use_the_v6_dependency_namespace() {
    let mut p = Project::new();
    p.data["framework"]["adapter_boundaries"] =
        json!([{"id":"My SDK", "project_root":"res://adapters/sdk"}]);
    let failure = p.check(2);
    assert_eq!(failure["error_code"], "invalid_contract");
    assert_eq!(failure["message"], "invalid adapter id");
    assert!(failure.get("module_dependency_analysis").is_none());
}

#[test]
fn preload_uses_the_source_directory_and_stays_in_res() {
    let mut p = Project::new();
    p.data["architecture"]["modules"][0]["allowed_dependencies"] = json!([]);
    p.data["architecture"]["modules"][0]["forbidden_dependencies"] = json!(["game"]);
    p.file("game/entry.gd", "extends RefCounted\nconst VALUE = 42\n");
    for raw in [
        "res://game/entry.gd",
        "../game/entry.gd",
        "res://app/../game/entry.gd",
        "./../game/./entry.gd",
    ] {
        p.file(
            "app/run.gd",
            &format!("extends Node\nconst Entry = preload(\"{raw}\")\n"),
        );
        let report = p.check(1);
        assert_eq!(report["issues"][0]["code"], "forbidden_module_dependency");
        let evidence = &report["module_dependency_analysis"]["edges"][0]["evidence"][0];
        assert_eq!(evidence["target_path"], "res://game/entry.gd");
        assert_eq!(evidence["symbol"], raw);
        assert_eq!(evidence["line"], 2);
        assert_eq!(evidence["kind"], "resource_load");
    }
    p.file(
        "app/run.gd",
        r#"
        var note = "../game/entry.gd"
        var other = obj.preload("../game/entry.gd")
        var dynamic = load("game/" + name)
    "#,
    );
    assert_eq!(p.check(0)["module_dependency_analysis"]["edges"], json!([]));
    p.file(
        "app/run.gd",
        r#"
        var escaped = preload("../../game/entry.gd")
        var external = preload("file://game/entry.gd")
        var absolute = preload("/game/entry.gd")
        var ordinary = load("../game/entry.gd")
    "#,
    );
    let result = p.check(1);
    assert_eq!(result["module_dependency_analysis"]["edges"], json!([]));
    assert_eq!(result["status"], "partial");
    for line in 2..=5 {
        assert!(result["issues"]
            .as_array()
            .unwrap()
            .iter()
            .any(|issue| issue["path"] == "res://app/run.gd"
                && issue["message"]
                    .as_str()
                    .unwrap()
                    .contains(&format!("run.gd:{line}."))));
    }
}

#[test]
fn equivalent_static_dependencies_keep_their_evidence_and_permission() {
    let mut p = Project::new();
    p.file("game/entry.gd", "extends RefCounted\n");
    for raw in [
        "res://game/entry.gd",
        "res://app/../game/entry.gd",
        "../game/entry.gd",
    ] {
        p.file(
            "app/view.tscn",
            &format!("[ext_resource type=\"Script\" path=\"{raw}\" id=\"1\"]\n"),
        );
        p.file(
            "app/data.tres",
            &format!("[ext_resource type=\"Script\"\n path=\"{raw}\" id=\"2\"]\n"),
        );
        p.file(
            "app/run.gd",
            &format!("const E = preload(\n ((\"{raw}\")), # )\n)\n"),
        );
        for permitted in [true, false] {
            p.data["architecture"]["modules"][0]["allowed_dependencies"] = if permitted {
                json!(["game"])
            } else {
                json!([])
            };
            let result = p.check(i32::from(!permitted));
            let edges = result["module_dependency_analysis"]["edges"]
                .as_array()
                .unwrap();
            assert_eq!(edges.len(), 1);
            assert_eq!(edges[0]["reference_count"], 3);
            assert_eq!(
                edges[0]["kinds"],
                json!(["resource_field", "resource_load"])
            );
            for e in edges[0]["evidence"].as_array().unwrap() {
                assert_eq!(e["symbol"], raw);
                assert_eq!(e["target_path"], "res://game/entry.gd");
            }
            if !permitted {
                assert_eq!(result["issues"][0]["code"], "undeclared_module_dependency");
            }
        }
    }
}

#[test]
fn fragments_cannot_become_dependency_or_ownership_evidence() {
    let mut p = Project::new();
    p.data["architecture"]["modules"][0]["allowed_dependencies"] = json!([]);
    p.data["architecture"]["modules"][0]["forbidden_dependencies"] = json!(["game"]);
    p.file(
        "app/run.gd",
        r#"
        var a = load("res://game" + suffix)
        var c = ResourceLoader.load("res://game" % value, "Script")
        var d = load(resolve(["res://game", "other"], {1: ")"}))
        var e = load(("res://game" if flag else alternative))
        var f = load("res://game".path_join(file))
    "#,
    );
    for kind in ["project", "generated"] {
        p.data["architecture"]["modules"][1]["ownership"] = json!(kind);
        let a = &p.check(0)["module_dependency_analysis"];
        assert_eq!(a["edges"], json!([]));
        assert_eq!(a["unowned_reference_count"], 0);
        assert_eq!(a["advisory_reference_count"], 5);
    }
    p.file(
        "app/run.gd",
        r#"
        var a = ResourceLoader.load((r"res://app/../game/entry.gd"), "Script")
        var b = load(resolve(preload(("../game/entry.gd"),), ")"))
        var c = load("app/../game/entry.gd")
        var d = load(("game/entry.gd"),)
    "#,
    );
    let a = &p.check(1)["module_dependency_analysis"];
    assert_eq!(a["edges"][0]["reference_count"], 4);
}

#[test]
fn decoded_literals_preserve_raw_backslashes_and_loader_base() {
    let mut p = Project::new();
    p.data["architecture"]["modules"][0]["allowed_dependencies"] = json!([]);
    p.file("game/entry.gd", "extends RefCounted\n");
    p.file(
        "app/run.gd",
        r#"
        var a = load(&"res://ga\u006de/entry.gd")
        var b = ResourceLoader.load_threaded_request((&"game/entry.gd"), "Script")
        var c = ResourceLoader.load_threaded_get(r"game\entry.gd")
        var d = preload(r"..\game\entry.gd")
        var e = preload("game/entry.gd")
        var f = load(r"res://ga\u006de/entry.gd")
    "#,
    );
    let result = p.check(1);
    let graph = &result["module_dependency_analysis"];
    assert_eq!(graph["complete"], true);
    let edge = &graph["edges"][0];
    assert_eq!(edge["reference_count"], 4);
    assert_eq!(graph["unowned_reference_count"], 1);
    assert_eq!(
        graph["unowned_references"][0]["target_path"],
        "res://ga/u006de/entry.gd"
    );
    assert_eq!(graph["unowned_references"][0]["line"], 7);
}

#[test]
fn user_data_and_project_root_do_not_imply_a_project_dependency() {
    let mut p = Project::new();
    p.data["architecture"]["path_roles"] = json!([{"role":"scan_root","path":"res://game"}]);
    p.data["architecture"]["modules"][0]["allowed_dependencies"] = json!([]);
    p.file(
        "app/run.gd",
        r#"
        var data = DirAccess.open("user://")
        var files = DirAccess.get_files_at(&"user://game")
        var folders = DirAccess.get_directories_at("user://game")
        var present = DirAccess.dir_exists_absolute("user://game")
        var entries = ResourceLoader.list_directory("user://game")
        var save = load("user://save.tres")
        var input = preload(r"user://data.tres")
        var loaded = ResourceLoader.load((&"user://game/saved.tres"))
        var request = ResourceLoader.load_threaded_request("user://save.tres")
        var delayed = ResourceLoader.load_threaded_get("user://save.tres")
        var project = DirAccess.open("res://")
    "#,
    );
    let report = p.check(0);
    let graph = &report["module_dependency_analysis"];
    assert_eq!(graph["complete"], true);
    assert_eq!(graph["path_role_reference_count"], 0);
    assert_eq!(graph["edges"], json!([]));
    assert_eq!(graph["unowned_reference_count"], 0);
    p.file("app/run.gd", r#"var data = DirAccess.open("res://game")"#);
    assert_eq!(
        p.check(1)["issues"][0]["code"],
        "undeclared_scan_root_dependency"
    );
}

#[test]
fn directory_arguments_are_scoped_and_recursive_forwarding_terminates() {
    let mut p = Project::new();
    p.data["architecture"]["path_roles"] = json!([{"role":"scan_root","path":"res://game"}]);
    p.data["architecture"]["modules"][0]["allowed_dependencies"] = json!([]);
    p.file(
        "app/run.gd",
        r#"extends Node
class View:
    func pick(path): return path
    func load(): return pick("res://game")
func pick(dir, recurse=false):
    if recurse: return pick(dir)
    return DirAccess.get_files_at(dir)
func render(store, suffix):
    store.load()
    print("res://game")
    pick("res://game" + suffix)
    return load(pick(&"res://game")[0])
"#,
    );
    let graph = &p.check(1)["module_dependency_analysis"];
    assert_eq!(graph["complete"], true);
    assert_eq!(graph["edges"], json!([]));
    assert_eq!(graph["path_role_reference_count"], 1);
    assert_eq!(graph["path_role_dependency_violations"][0]["line"], 12);
}

#[test]
fn incomplete_fixed_arguments_never_emit_a_prefix_edge() {
    let mut p = Project::new();
    p.data["architecture"]["modules"][0]["allowed_dependencies"] = json!([]);
    for expr in [
        r#"preload(&"res://game/entry.gd")"#,
        r#"load(("res://game") + ("/entry.gd"))"#,
        r#"load("res://game/\uZZZZ.gd")"#,
        r#"load(("res://game/entry.gd"])"#,
        r#"ResourceLoader.load("res://game/entry.gd", "#,
        r#"DirAccess.get_files_at("res://../game")"#,
        r#"DirAccess.open("file://game")"#,
        r#"load("user_other://save.tres")"#,
        r#"load("user://../outside.tres")"#,
        r#"preload(PATH)"#,
        r#"preload((DIR + "file.gd"))"#,
        r#"preload("res://game" + suffix)"#,
    ] {
        p.file("app/run.gd", &format!("extends Node\nvar x = {expr}\n"));
        let result = p.check(1);
        assert_eq!(result["status"], "partial", "{expr}");
        assert_eq!(result["module_dependency_analysis"]["edges"], json!([]));
        assert_eq!(
            result["issues"][0]["code"],
            "module_dependency_analysis_incomplete"
        );
        assert!(result["issues"][0]["message"]
            .as_str()
            .unwrap()
            .contains("res://app/run.gd:2."));
    }
}

#[test]
fn declared_revoked_forbidden_and_cycles() {
    let mut p = Project::new();
    p.file("game/entry.gd", "class_name GameEntry\nextends Node\n");
    p.file(
        "app/run.gd",
        "extends Node\nvar game: GameEntry\n# load('res://other/ignored')\n",
    );
    p.file(
        "app/main.tscn",
        "[ext_resource type=\"Script\" path=\"res://game/entry.gd\" id=\"1\"]\n",
    );
    p.file(
        "app/main.tres",
        "[ext_resource type=\"Script\" path=\"res://game/entry.gd\" id=\"1\"]\n",
    );
    let ok = p.check(0);
    let edge = &ok["module_dependency_analysis"]["edges"][0];
    assert_eq!(edge["reference_count"], 3);
    p.data["architecture"]["modules"][0]["allowed_dependencies"] = json!([]);
    assert_eq!(
        p.check(1)["issues"][0]["code"],
        "undeclared_module_dependency"
    );
    p.data["architecture"]["modules"][0]["forbidden_dependencies"] = json!(["game"]);
    assert_eq!(
        p.check(1)["issues"][0]["code"],
        "forbidden_module_dependency"
    );
    p.file("game/back.gd", "const X = preload('res://app/run.gd')\n");
    assert_eq!(
        p.check(1)["module_dependency_analysis"]["cycles"],
        json!([["app", "game"]])
    );
}

#[test]
fn v6_path_limits_depend_on_the_declaration() {
    let mut p = Project::new();
    let root = fs::canonicalize(&p.root).unwrap();
    for (name, is_adapter) in [("module", false), ("bridge", true)] {
        let dir = format!("{name}/{}/{}", "a".repeat(120), "b".repeat(126));
        let path = format!("res://{dir}");
        assert_eq!(path.len(), 260);
        fs::create_dir_all(root.join(&dir)).unwrap();
        fs::write(root.join(&dir).join("entry.gd"), "extends Node\n").unwrap();
        if is_adapter {
            p.data["framework"]["adapter_boundaries"] = json!([{"id":"sdk", "project_root":path}]);
        } else {
            p.data["architecture"]["modules"][0]["roots"] = json!([path]);
        }
    }
    let valid = p.check(0);
    assert_eq!(valid["status"], "complete");
    assert_eq!(valid["module_dependency_analysis"]["scanned_file_count"], 2);

    // The v6 bound counts Unicode characters, including the res:// prefix.
    let path = format!("res://{}/{}", "a".repeat(120), "b".repeat(112) + "图");
    assert_eq!(path.chars().count(), 240);
    fs::create_dir_all(root.join("a".repeat(120))).unwrap();
    fs::write(root.join(&path[6..]), "").unwrap();
    p.data["architecture"]["owned_resources"] = json!([path]);
    p.check(0);
    p.data["architecture"]["owned_resources"] = json!([format!("{path}x")]);
    p.check(2);
    p.data["architecture"]["owned_resources"] = json!([]);
    p.data["architecture"]["path_roles"] = json!([{"path":path, "role":"optional_input"}]);
    p.check(0);
    p.data["architecture"]["path_roles"][0]["path"] = json!(format!("{path}x"));
    p.check(2);
}

#[test]
fn ownership_warning_coverage_and_limits() {
    let mut p = Project::new();
    p.file(
        "app/run.gd",
        "const X=preload('res://icon.svg')\nvar hint='res://unknown/value'\n",
    );
    let warning = p.check(0);
    assert_eq!(warning["issues"][0]["severity"], "warning");
    assert_eq!(
        warning["module_dependency_analysis"]["unowned_reference_count"],
        1
    );
    p.data["architecture"]["owned_resources"] = json!(["res://icon.svg"]);
    let missing = p.check(1);
    assert_eq!(missing["status"], "partial");
    assert_eq!(
        missing["issues"][0]["code"],
        "module_dependency_analysis_incomplete"
    );
    p.file("icon.svg", "<svg/>");
    assert_eq!(
        p.check(0)["module_dependency_analysis"]["owned_resource_reference_count"],
        1
    );
    p.file("game/large.gd", &" ".repeat(2 * 1024 * 1024 + 1));
    let truncated = p.check(1);
    assert_eq!(
        truncated["module_dependency_analysis"]["oversized_file_count"],
        1
    );
    assert_eq!(truncated["module_dependency_analysis"]["truncated"], true);
    p.data["architecture"]["modules"] = json!([]);
    let unconfigured = p.check(0);
    assert_eq!(unconfigured["status"], "not_configured");
    assert_eq!(unconfigured["status_label"], "未配置");
}

#[test]
fn incomplete_and_ambiguous_sources_block() {
    let p = Project::new();
    p.file("app/a.gd", "class_name Duplicate\n");
    p.file("game/b.gd", "class_name Duplicate\n");
    assert_eq!(
        p.check(1)["module_dependency_analysis"]["ambiguous_class_name_count"],
        1
    );
    fs::write(p.root.join("game/b.gd"), [0xff, 0xfe]).unwrap();
    assert_eq!(
        p.check(1)["module_dependency_analysis"]["unreadable_file_count"],
        1
    );
    p.file("game/.gdignore", "");
    assert_eq!(
        p.check(0)["module_dependency_analysis"]["scanned_file_count"],
        1
    );
}

#[test]
fn reject_wrong_inputs_without_a_reusable_report() {
    let mut p = Project::new();
    p.check(0);
    let r = p
        .command()
        .args(["--expected-sha256", &"0".repeat(64)])
        .output()
        .unwrap();
    assert_eq!(r.status.code(), Some(2));
    let out: Value = serde_json::from_slice(&r.stdout).unwrap();
    assert!(out.get("module_dependency_analysis").is_none());
    p.file(
        "intent/custom.json",
        r#"{"schema_version":6,"schema_version":6}"#,
    );
    assert_eq!(p.command().output().unwrap().status.code(), Some(2));
    p.data["architecture"]["modules"][0]["allowed_dependencies"] = json!(["app"]);
    assert_eq!(p.check(1)["issues"][0]["code"], "module_dependency_cycle");
    p.data["architecture"]["modules"][0]["roots"] = json!(["res://app/../other"]);
    p.check(2);
    p.data["schema_version"] = json!(7);
    p.check(2);
}

#[cfg(unix)]
#[test]
fn file_links_obey_extension_filters_but_directory_links_and_markers_block() {
    use std::os::unix::fs::symlink;
    let p = Project::new();
    p.file("unused", "extends Node");
    symlink("../unused", p.root.join("app/icon.svg")).unwrap();
    let ignored = p.check(0);
    assert_eq!(ignored["status"], "complete");
    assert_eq!(
        ignored["module_dependency_analysis"]["unsafe_path_count"],
        0
    );
    symlink("../unused", p.root.join("app/a.gd")).unwrap();
    symlink("../game", p.root.join("app/folder.svg")).unwrap();
    symlink("../unused", p.root.join("app/.gdignore")).unwrap();
    let report = p.check(1);
    assert_eq!(report["status"], "partial");
    assert_eq!(report["module_dependency_analysis"]["unsafe_path_count"], 3);
    assert_eq!(
        report["module_dependency_analysis"]["scanned_file_count"],
        0
    );
}
