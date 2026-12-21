//! Read-only GF project v6 module report. No engine, user scripts or configuration are executed.
mod contract;
mod diagnostics;
mod files;
mod graph;
mod tokens;

use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    env,
    path::{Path, PathBuf},
    process::ExitCode,
};
type Result<T> = std::result::Result<T, String>;
const PROTOCOL: u32 = 1;
const VERSION: &str = env!("CARGO_PKG_VERSION");

fn sha(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}
struct Input {
    project: PathBuf,
    contract: String,
    expected: Option<String>,
    request: String,
}
fn args() -> Result<Input> {
    let mut a = env::args_os().skip(1);
    if a.next().as_deref() != Some(std::ffi::OsStr::new("check-modules")) {
        return Err("expected: gf-analyzer check-modules --project-root DIR [--contract RELATIVE] [--expected-sha256 HEX] [--request-id ID] --json".into());
    }
    let (mut project, mut contract, mut expected, mut request) = (None, None, None, None);
    let mut json = false;
    while let Some(key) = a.next() {
        let opt = key.to_str().ok_or("invalid argument")?;
        if opt == "--json" && !json {
            json = true;
            continue;
        }
        let v = a.next().ok_or_else(|| format!("missing value for {opt}"))?;
        let s = v.to_str().ok_or("invalid argument")?.to_owned();
        match opt {
            "--project-root" if project.is_none() => project = Some(PathBuf::from(v)),
            "--contract" if contract.is_none() => contract = Some(s),
            "--expected-sha256" if expected.is_none() => expected = Some(s),
            "--request-id" if request.is_none() && s.len() <= 128 => request = Some(s),
            _ => return Err(format!("unknown or repeated option: {opt}")),
        }
    }
    let project = project.ok_or("missing --project-root")?;
    if !project.is_dir() {
        return Err("invalid project root".into());
    }
    let contract = contract.unwrap_or_else(|| ".gf/project_contract.json".into());
    // This is a host file name, not a v6 resource-ownership pattern.
    if contract.contains([':', '\\']) || contract.split('/').any(|s| matches!(s, "" | "." | "..")) {
        return Err("invalid relative contract path".into());
    }
    Ok(Input {
        project,
        contract,
        expected,
        request: request.unwrap_or_default(),
    })
}

struct Failure(&'static str, String);

fn execute(input: Input) -> std::result::Result<(Value, u8), Failure> {
    let root = std::fs::canonicalize(&input.project)
        .map_err(|e| Failure("project_unavailable", e.to_string()))?;
    let path = root.join(&input.contract);
    let bytes = read_contract(&root, &path)?;
    let digest = sha(&bytes);
    if input.expected.as_ref().is_some_and(|e| e != &digest) {
        return Err(Failure(
            "contract_digest_mismatch",
            "contract digest mismatch".into(),
        ));
    }
    let data = contract::parse(&bytes).map_err(|e| Failure("invalid_contract", e))?;
    let mut issues = vec![];
    let plan = contract::Plan::from_json(&data, &mut issues)
        .map_err(|e| Failure("invalid_contract", e))?;
    let mut inventory = files::Inventory::new(&root);
    let invalid = !issues.is_empty();
    if !invalid {
        inventory
            .collect(&plan)
            .map_err(|e| Failure("scan_failed", e))?;
    }
    let report = graph::analyze(&plan, &inventory, invalid, &mut issues)
        .map_err(|e| Failure("scan_changed", e))?;
    if read_contract(&root, &path)? != bytes {
        return Err(Failure(
            "contract_changed",
            "contract changed during analysis".into(),
        ));
    }
    inventory.verify().map_err(|e| Failure("scan_changed", e))?;
    let ok = !issues.iter().any(|i| i["severity"] == "error");
    let status = report["status"].as_str().unwrap_or_default();
    let label = match status {
        "not_configured" => "未配置",
        "complete" => "扫描完整",
        "partial" => "扫描不完整",
        "contract_invalid" => "契约无效",
        _ => return Err(Failure("report_failed", "unknown analysis status".into())),
    };
    let mut res = json!({
        "protocol_version": PROTOCOL,
        "tool_version": VERSION,
        "request_id": input.request,
        "project_root": input.project,
        "contract_path": input.contract,
        "contract_sha256": digest,
        "ok": ok,
        "status": status,
        "status_label": label,
        "module_dependency_analysis": report,
        "issues": issues
    });
    // The protocol only contains integer counts and UTF-8 strings. Hash the compact
    // sorted object before adding the checksum, so truncation or edits fail closed.
    res["result_sha256"] =
        sha(&serde_json::to_vec(&res).map_err(|e| Failure("report_failed", e.to_string()))?).into();
    Ok((res, if ok { 0 } else { 1 }))
}

fn read_contract(root: &Path, path: &Path) -> std::result::Result<Vec<u8>, Failure> {
    files::read_bounded(root, path, 1024 * 1024)
        .map_err(|e| Failure("contract_unavailable", e.to_string()))
}

fn main() -> ExitCode {
    let (result, exit) = args()
        .map_err(|e| Failure("invalid_arguments", e))
        .and_then(execute)
        .unwrap_or_else(|Failure(code, message)| {
            let failure = json!({
                "ok": false, "status": "tool_error", "protocol_version": PROTOCOL,
                "tool_version": VERSION, "error_code": code, "message": message
            });
            (failure, 2)
        });
    println!("{result}");
    ExitCode::from(exit)
}
