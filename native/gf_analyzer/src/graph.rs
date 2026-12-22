//! v6 has separate counters for observed edges, unowned paths and advisory strings.
use crate::{
    contract::{identity, normal, portable, reserved, under, Owner, Plan},
    files::{Inventory, Source, EXTENSIONS, MAX_FILES},
    json,
    tokens::{lex, usages, Kind, Usage},
    Result, Value,
};
use std::collections::{BTreeMap as Map, BTreeSet as Set};

type Graph = Map<String, Set<String>>;
pub fn cycles(g: &Graph) -> Vec<Vec<String>> {
    // v6 bounds modules. Compute reachability using an explicit stack to avoid recursive input.
    let reachable: Map<_, _> = g
        .keys()
        .map(|root| {
            let mut seen = Set::new();
            let mut pending = vec![root];
            while let Some(id) = pending.pop() {
                if let Some(next) = g.get(id) {
                    if seen.insert(id) {
                        pending.extend(next);
                    }
                }
            }
            (root, seen)
        })
        .collect();
    let mut out = vec![];
    for (id, set) in &reachable {
        let group: Vec<_> = set
            .iter()
            .filter(|other| reachable[**other].contains(id))
            .map(|s| (*s).clone())
            .collect();
        if group.len() > 1 && group.first() == Some(id) {
            out.push(group)
        }
    }
    out
}
#[derive(Default)]
struct Sample {
    count: usize,
    data: Vec<Value>,
}
impl Sample {
    fn record(&mut self, d: Value) {
        self.count += 1;
        if self.data.len() < 100 && !self.data.contains(&d) {
            self.data.push(d)
        }
    }
    fn write(mut self, report: &mut Value, name: &str) {
        self.data.sort_by_cached_key(|v| {
            (
                field(v, "source_path"),
                v["line"].as_u64(),
                field(v, "target_path"),
                field(v, "target_module"),
            )
        });
        report[format!("{name}_count")] = json!(self.count);
        report[format!("{name}s_truncated")] = json!(self.count > self.data.len());
        report[format!("{name}s")] = Value::Array(self.data);
    }
}
fn field(v: &Value, k: &str) -> String {
    v[k].as_str().unwrap_or_default().to_owned()
}
#[derive(Default)]
struct Edge {
    count: usize,
    kinds: Set<&'static str>,
    evidence: Vec<Value>,
    truncated: bool,
}
#[derive(Default)]
struct Observations {
    edges: Map<(String, String), Edge>,
    unowned: Sample,
    owned: Sample,
    advisory: Sample,
    unresolved: Sample,
    roles: Sample,
    violations: Sample,
}
enum Target {
    Project(String),
    OutsideGraph,
}

fn resolve_literal(source: &str, raw: &str, usage: Usage) -> Option<Target> {
    if !matches!(
        usage,
        Usage::Preload | Usage::Load | Usage::Directory | Usage::ExternalResource | Usage::Include
    ) {
        return normal(raw).map(Target::Project);
    }
    // Resolve the namespace and the full path together. A different scheme
    // or a traversal above either root is still an unresolved fixed path.
    let path = raw.replace('\\', "/");
    let user = matches!(usage, Usage::Preload | Usage::Load | Usage::Directory)
        && path.starts_with("user://");
    let relative = !user && !path.starts_with("res://");
    let scheme = if user { "user://" } else { "res://" };
    let raw = path.strip_prefix(scheme).unwrap_or(&path);
    if !relative && raw.is_empty() && (user || usage == Usage::Directory) {
        return Some(Target::OutsideGraph);
    }
    if raw.contains(':') {
        return None;
    }
    if raw.is_empty()
        || raw.trim() != raw
        || raw.chars().any(char::is_control)
        || raw.starts_with('/')
    {
        return None;
    }
    let mut parts: Vec<_> = if relative
        && matches!(
            usage,
            Usage::Preload | Usage::ExternalResource | Usage::Include
        ) {
        let mut parts: Vec<_> = source.strip_prefix("res://")?.split('/').collect();
        parts.pop();
        parts
    } else {
        vec![]
    };
    for p in raw.split('/') {
        match p {
            "" | "." => (),
            ".." => {
                parts.pop()?;
            }
            _ => parts.push(p),
        }
    }
    if user {
        return Some(Target::OutsideGraph);
    }
    normal(&format!("res://{}", parts.join("/"))).map(Target::Project)
}
impl Observations {
    fn edge(
        &mut self,
        file: &Source,
        owner: &str,
        target: &str,
        kind: &'static str,
        symbol: &str,
        line: usize,
    ) {
        if file.owner == owner {
            return;
        }
        let rec = self
            .edges
            .entry((file.owner.clone(), owner.into()))
            .or_default();
        rec.count += 1;
        rec.kinds.insert(kind);
        let obs = json!({"source_path":file.path,"target_path":target,"kind":kind,"symbol":symbol,"line":line});
        if !rec.evidence.contains(&obs) {
            if rec.evidence.len() < 12 {
                rec.evidence.push(obs)
            } else {
                rec.truncated = true
            }
        }
    }
    fn incomplete(&mut self, file: &Source, line: usize) {
        self.unresolved
            .record(json!({"source_path":file.path,"line":line}));
    }
    fn literal(
        &mut self,
        plan: &Plan,
        inv: &Inventory,
        file: &Source,
        raw: &str,
        line: usize,
        usage: Usage,
    ) {
        let kind = match usage {
            Usage::Preload | Usage::Load => Some("resource_load"),
            Usage::ExternalResource => Some("resource_field"),
            Usage::Include => Some("shader_include"),
            Usage::String | Usage::Argument | Usage::Fragment | Usage::Directory => None,
            Usage::Unresolved => return self.incomplete(file, line),
        };
        let path = match resolve_literal(&file.path, raw, usage) {
            Some(Target::Project(path)) => path,
            Some(Target::OutsideGraph) => return,
            None => {
                if kind.is_some() || usage == Usage::Directory {
                    self.incomplete(file, line);
                }
                return;
            }
        };
        let raw = if matches!(usage, Usage::Include | Usage::Directory) {
            &path
        } else {
            raw
        };
        if reserved(&path) {
            return;
        }
        let mut evidence = json!({"source_path":file.path,"target_path":path,"line":line});
        if usage == Usage::Fragment {
            // Even if this fragment happens to equal a generated output or a
            // scan root, the expression is not evidence of accessing that path.
            evidence["source_domain"] = json!(file.domain());
            self.advisory.record(evidence);
            return;
        }
        let owner = plan.owner(&path);
        if let Some(kind) = kind {
            if let Some(r) = owner {
                self.edge(file, &r.id, &path, kind, raw, line)
            } else if inv.available.contains(&path) {
                self.owned.record(evidence)
            } else {
                self.unowned.record(evidence)
            }
            return;
        }
        if let Some(r) = owner.filter(|r| r.kind == Owner::Generated) {
            self.edge(file, &r.id, &path, "generated_output", raw, line);
            return;
        }
        if !inv.roles.is_empty() && portable(raw) {
            let key = identity(raw);
            for role in inv.roles.iter().filter(|v| v["status"] == "complete") {
                // Ordinary call arguments can carry display text. Only a
                // confirmed directory slot can turn one into a scan.
                if usage == Usage::Argument && role["role"] == "scan_root" {
                    continue;
                }
                let role_key = identity(role["path"].as_str().unwrap());
                let matches = if role["role"] == "test_fixture" {
                    file.domain() == "test" && under(&key, &role_key)
                } else {
                    key == role_key
                };
                if !matches {
                    continue;
                }
                evidence["source_domain"] = json!(file.domain());
                evidence["role"] = role["role"].clone();
                self.roles.record(evidence);
                if role["role"] == "scan_root" {
                    for target in role["covered_modules"].as_array().unwrap() {
                        let target = target.as_str().unwrap();
                        if target != file.owner && !plan.modules[&file.owner].allow.contains(target)
                        {
                            self.violations.record(json!({
                                "source_path": file.path, "source_module": file.owner,
                                "target_path": path, "target_module": target, "line": line
                            }))
                        }
                    }
                }
                return;
            }
        }
        if inv.available.contains(&path) {
            self.owned.record(evidence)
        } else {
            evidence["source_domain"] = json!(file.domain());
            self.advisory.record(evidence)
        }
    }
    fn write(self, report: &mut Value, plan: &Plan) {
        let mut graph: Graph = plan
            .modules
            .keys()
            .map(|id| (id.clone(), Set::new()))
            .collect();
        let mut edges = vec![];
        for ((src, dst), mut rec) in self.edges {
            graph.get_mut(&src).unwrap().insert(dst.clone());
            rec.evidence.sort_by_cached_key(|v| {
                (
                    field(v, "source_path"),
                    v["line"].as_u64(),
                    field(v, "kind"),
                    field(v, "symbol"),
                )
            });
            edges.push(json!({"source_module":src,"target_module":dst,"reference_count":rec.count,"kinds":rec.kinds,
                "evidence_truncated":rec.truncated,"evidence":rec.evidence}));
        }
        report["edges"] = Value::Array(edges);
        report["cycles"] = json!(cycles(&graph));
        self.owned.write(report, "owned_resource_reference");
        self.roles.write(report, "path_role_reference");
        self.violations
            .write(report, "path_role_dependency_violation");
        self.advisory.write(report, "advisory_reference");
        self.unowned.write(report, "unowned_reference");
    }
}
pub fn analyze(
    plan: &Plan,
    inv: &Inventory,
    invalid: bool,
    issues: &mut Vec<Value>,
) -> Result<Value> {
    let mut definitions: Map<String, Vec<&Source>> = Map::new();
    let mut files: Map<&str, usize> = Map::new();
    let mut symbols: Map<&str, Set<String>> = Map::new();
    let mut count = 0;
    let mut truncated = inv.truncated;
    // The class index must be complete before the first cross-file lookup.
    // The second pass below also serves as the content verification pass.
    let mut sources = Vec::with_capacity(inv.files.len());
    for file in &inv.files {
        *files.entry(&file.owner).or_default() += 1;
        let Ok(text) = inv.read_source(file) else {
            continue;
        };
        sources.push((file, crate::sha(text.as_bytes())));
        if file.ext != ".gd" {
            continue;
        }
        let tokens = lex(&text, ".gd");
        let mut seen = Set::new();
        for w in tokens.windows(2) {
            if w[0].kind == Kind::Name
                && w[0].value == "class_name"
                && w[1].kind == Kind::Name
                && seen.insert(&w[1].value)
            {
                if count >= MAX_FILES {
                    truncated = true;
                    break;
                }
                count += 1;
                definitions
                    .entry(w[1].value.clone())
                    .or_default()
                    .push(file);
                symbols
                    .entry(&file.owner)
                    .or_default()
                    .insert(w[1].value.clone());
            }
        }
    }
    let mut obs = Observations::default();
    let unreadable = inv.files.len() - sources.len();
    for (file, digest) in sources {
        let text = inv.verified_source(file, &digest)?;
        if !file.module {
            continue;
        }
        let ts = lex(&text, &file.ext);
        for (t, usage) in ts.iter().zip(usages(&ts, &file.ext)) {
            match t.kind {
                _ if usage == Usage::Unresolved => obs.incomplete(file, t.line),
                Kind::Name if file.ext == ".gd" => {
                    if let Some([target]) = definitions.get(&t.value).map(Vec::as_slice) {
                        obs.edge(
                            file,
                            &target.owner,
                            &target.path,
                            "class_name",
                            &t.value,
                            t.line,
                        );
                    }
                }
                Kind::Text | Kind::Raw | Kind::StringName | Kind::Include => {
                    obs.literal(plan, inv, file, &t.value, t.line, usage)
                }
                _ => (),
            }
        }
    }
    let mut ambiguous = Sample::default();
    for (name, defs) in definitions {
        if defs.len() > 1 {
            ambiguous.record(
                json!({"class_name":name,"paths":defs.iter().map(|x|&x.path).collect::<Set<_>>()}),
            )
        }
    }
    let module_counts: Vec<_> = plan
        .modules
        .keys()
        .map(|m| {
            json!({"module_id":m,
        "file_count":files.get(m.as_str()).copied().unwrap_or(0),
        "class_name_count":symbols.get(m.as_str()).map_or(0,Set::len)})
        })
        .collect();
    let missing = inv
        .resources
        .iter()
        .filter(|r| r["status"] == "missing")
        .count();
    let unsafe_owned = inv
        .resources
        .iter()
        .filter(|r| r["status"] == "unsafe")
        .count();
    let partial = inv
        .roles
        .iter()
        .filter(|r| r["status"] == "partial")
        .count();
    let complete = !invalid
        && obs.unresolved.count == 0
        && !truncated
        && unreadable
            + inv.missing
            + inv.unsafe_count
            + missing
            + unsafe_owned
            + partial
            + ambiguous.count
            == 0;
    let status = if invalid {
        "contract_invalid"
    } else if !complete {
        "partial"
    } else if plan.modules.is_empty() {
        "not_configured"
    } else {
        "complete"
    };
    let mut report = json!({
        "status": status,
        "complete": complete,
        "truncated": truncated,
        "supported_extensions": EXTENSIONS,
        "scanned_file_count": inv.files.len(),
        "scanned_byte_count": inv.bytes,
        "oversized_file_count": inv.oversized,
        "unreadable_file_count": unreadable,
        "missing_root_count": inv.missing,
        "unsafe_path_count": inv.unsafe_count,
        "declared_owned_resource_count": inv.resources.len(),
        "missing_owned_resource_count": missing,
        "unsafe_owned_resource_count": unsafe_owned,
        "owned_resources": inv.resources,
        "declared_path_role_count": inv.roles.len(),
        "partial_path_role_count": partial,
        "path_roles": inv.roles,
        "module_file_counts": module_counts,
        "ambiguous_class_name_count": ambiguous.count,
        "ambiguous_class_names_truncated": ambiguous.count > ambiguous.data.len(),
        "ambiguous_class_names": ambiguous.data
    });
    for site in &obs.unresolved.data {
        let path = site["source_path"].as_str().unwrap();
        let line = &site["line"];
        issues.push(crate::contract::issue(
            "module_dependency_analysis_incomplete",
            path,
            format!("Module check incomplete at {path}:{line}. Cannot resolve the fixed path argument to a project resource."),
        ));
    }
    obs.write(&mut report, plan);
    if !invalid {
        crate::diagnostics::collect(&report, plan, issues)
    }
    Ok(report)
}
