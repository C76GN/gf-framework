//! v6 module drift diagnostics. Other contract and package checks remain in the Kit.
use crate::{
    contract::{issue, Plan},
    json, Value,
};
fn text<'a>(v: &'a Value, k: &str) -> &'a str {
    v[k].as_str().unwrap_or_default()
}
fn list(v: &Value) -> &[Value] {
    v.as_array().map(Vec::as_slice).unwrap_or_default()
}
fn joined(v: &Value) -> String {
    list(v)
        .iter()
        .filter_map(Value::as_str)
        .collect::<Vec<_>>()
        .join(", ")
}
fn quote(value: &str) -> String {
    let quote = if value.contains('\'') && !value.contains('"') {
        '"'
    } else {
        '\''
    };
    let s = value
        .replace('\\', "\\\\")
        .replace(quote, &format!("\\{quote}"))
        .replace('\n', "\\n")
        .replace('\t', "\\t")
        .replace('\r', "\\r");
    format!("{quote}{s}{quote}")
}
pub fn collect(v: &Value, p: &Plan, out: &mut Vec<Value>) {
    if v["status"] == "partial" {
        let truncated = if v["truncated"] == true {
            "True"
        } else {
            "False"
        };
        let message = format!(
            "Observed module/adapter dependency and path-role analysis is incomplete \
             (status=partial, truncated={truncated}, unreadable_files={}, missing_roots={}, \
             unsafe_paths={}, missing_owned_resources={}, unsafe_owned_resources={}, \
             partial_path_roles={}, ambiguous_classes={}).",
            v["unreadable_file_count"],
            v["missing_root_count"],
            v["unsafe_path_count"],
            v["missing_owned_resource_count"],
            v["unsafe_owned_resource_count"],
            v["partial_path_role_count"],
            v["ambiguous_class_name_count"]
        );
        out.push(issue(
            "module_dependency_analysis_incomplete",
            "$.architecture",
            message,
        ));
    }
    let violations = list(&v["path_role_dependency_violations"]);
    for e in violations {
        let path = text(e, "source_path");
        let message =
            format!(
            "Module {} uses scan root {} at {path}:{}, but covered module/adapter component {} \
             is neither self-owned nor declared in allowed_dependencies.",
            quote(text(e, "source_module")), quote(text(e,"target_path")),
            e["line"], quote(text(e,"target_module"))
        );
        out.push(issue("undeclared_scan_root_dependency", path, message));
    }
    let omitted = v["path_role_dependency_violation_count"]
        .as_u64()
        .unwrap_or(0) as usize
        - violations.len();
    if omitted > 0 {
        out.push(issue(
            "undeclared_scan_root_dependency",
            "$.architecture.path_roles",
            format!("Scan-root dependency evidence omitted {omitted} bounded observation(s)."),
        ))
    }
    for cls in list(&v["ambiguous_class_names"]) {
        out.push(issue(
            "ambiguous_project_class_name",
            cls["paths"][0].as_str().unwrap(),
            format!(
                "Project class_name {} has multiple module/adapter owners: {}.",
                quote(text(cls, "class_name")),
                joined(&cls["paths"])
            ),
        ))
    }
    for edge in list(&v["edges"]) {
        let a = text(edge, "source_module");
        let b = text(edge, "target_module");
        let policy = &p.modules[a];
        let label = if policy.forbid.contains(b) {
            "forbidden"
        } else if !policy.allow.contains(b) {
            "undeclared"
        } else {
            continue;
        };
        let e = &edge["evidence"][0];
        let path = text(e, "source_path");
        out.push(issue(
            &format!("{label}_module_dependency"),
            path,
            format!(
                "Module {} depends on {label} module/adapter target {}. Evidence: {path}:{} {} {}.",
                quote(a),
                quote(b),
                e["line"],
                text(e, "kind"),
                quote(text(e, "symbol"))
            ),
        ))
    }
    for group in list(&v["cycles"]) {
        out.push(issue(
            "observed_module_dependency_cycle",
            "$.architecture.modules",
            format!(
                "Observed module dependency cycle members: {}.",
                joined(group)
            ),
        ))
    }
    if let Some(first) = list(&v["unowned_references"]).first() {
        let path = text(first, "source_path");
        let msg=format!("Declared modules reference {} project resource path(s) outside module/adapter ownership. First evidence: {path}:{} -> {}.",v["unowned_reference_count"],first["line"],text(first,"target_path"));
        out.push(json!({"severity":"warning","code":"unowned_project_resource_reference","path":path,"message":msg}))
    }
}
