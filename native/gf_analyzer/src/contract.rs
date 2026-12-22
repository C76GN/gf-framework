use crate::{json, Result, Value};
use serde::{
    de::{Error, MapAccess, SeqAccess, Visitor},
    Deserialize, Deserializer,
};
use std::collections::{BTreeMap, BTreeSet};
use std::sync::OnceLock;
use unicode_normalization::UnicodeNormalization;

// serde_json::Value normally permits repeated keys. v6 requires a unique owner of each field.
struct Strict(Value);
impl<'de> Deserialize<'de> for Strict {
    fn deserialize<D: Deserializer<'de>>(d: D) -> std::result::Result<Self, D::Error> {
        struct Json;
        impl<'de> Visitor<'de> for Json {
            type Value = Strict;
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("JSON with unique keys")
            }
            fn visit_map<M: MapAccess<'de>>(
                self,
                mut map: M,
            ) -> std::result::Result<Strict, M::Error> {
                let mut obj = serde_json::Map::new();
                while let Some(key) = map.next_key::<String>()? {
                    if obj.contains_key(&key) {
                        return Err(M::Error::custom("duplicate JSON key"));
                    }
                    obj.insert(key, map.next_value::<Strict>()?.0);
                }
                Ok(Strict(Value::Object(obj)))
            }
            fn visit_seq<S: SeqAccess<'de>>(
                self,
                mut seq: S,
            ) -> std::result::Result<Strict, S::Error> {
                let mut items = vec![];
                while let Some(x) = seq.next_element::<Strict>()? {
                    items.push(x.0)
                }
                Ok(Strict(Value::Array(items)))
            }
            fn visit_bool<E>(self, x: bool) -> std::result::Result<Strict, E> {
                Ok(Strict(x.into()))
            }
            fn visit_str<E>(self, x: &str) -> std::result::Result<Strict, E> {
                Ok(Strict(x.into()))
            }
            fn visit_i64<E>(self, x: i64) -> std::result::Result<Strict, E> {
                Ok(Strict(x.into()))
            }
            fn visit_u64<E>(self, x: u64) -> std::result::Result<Strict, E> {
                Ok(Strict(x.into()))
            }
            fn visit_f64<E>(self, x: f64) -> std::result::Result<Strict, E> {
                Ok(Strict(x.into()))
            }
            fn visit_unit<E>(self) -> std::result::Result<Strict, E> {
                Ok(Strict(Value::Null))
            }
        }
        d.deserialize_any(Json)
    }
}
pub fn parse(bytes: &[u8]) -> Result<Value> {
    serde_json::from_slice::<Strict>(bytes)
        .map(|d| d.0)
        .map_err(|e| e.to_string())
}
pub fn normal(path: &str) -> Option<String> {
    let p = path.trim().replace('\\', "/");
    if p.strip_prefix("res://")?
        .split('/')
        .any(|s| matches!(s, "" | "." | ".."))
    {
        return None;
    }
    Some(p)
}
pub fn portable(path: &str) -> bool {
    if normal(path).as_deref() != Some(path) {
        return false;
    }
    path[6..].split('/').all(|s| {
        let stem = s.split('.').next().unwrap_or_default().to_ascii_lowercase();
        !s.ends_with([' ', '.'])
            && !s.contains(|c: char| c < ' ' || c == '\x7f' || "<>:\"|?*[]".contains(c))
            && !matches!(stem.as_str(), "aux" | "con" | "nul" | "prn")
            && !matches!(
                stem.as_bytes(),
                [b'c', b'o', b'm', b'1'..=b'9'] | [b'l', b'p', b't', b'1'..=b'9']
            )
    })
}
// The installed CLI embeds the v6 table. The Kit and wizard ship the same
// versioned data independently. Never inherit a host's lowercasing rules.
fn case_fold() -> &'static BTreeMap<char, String> {
    static FOLD: OnceLock<BTreeMap<char, String>> = OnceLock::new();
    FOLD.get_or_init(|| {
        let mut data: Value = serde_json::from_str(include_str!(
            "../../../addons/gf/tools/ai_developer/knowledge/ownership_unicode.json"
        ))
        .expect("invalid embedded ownership data");
        let (major, minor, patch) = unicode_normalization::UNICODE_VERSION;
        assert_eq!(data["unicode_version"], format!("{major}.{minor}.{patch}"));
        serde_json::from_value(data["fold"].take()).expect("invalid embedded full case folds")
    })
}

pub fn identity(s: &str) -> String {
    if s.is_ascii() {
        return s.to_ascii_lowercase();
    }
    let fold = case_fold();
    let mut result = String::with_capacity(s.len());
    for ch in s.nfc() {
        if let Some(mapping) = fold.get(&ch) {
            result.push_str(mapping);
        } else {
            result.push(ch);
        }
    }
    result
}
pub fn under(path: &str, root: &str) -> bool {
    path == root || path.strip_prefix(root).is_some_and(|s| s.starts_with('/'))
}
pub fn reserved(path: &str) -> bool {
    under(&identity(path), "res://addons/gf")
}
pub fn issue(code: &str, path: &str, message: String) -> Value {
    json!({"severity":"error","code":code,"path":path,"message":message})
}
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Owner {
    Module,
    Generated,
    Adapter,
}
pub struct Root {
    pub path: String,
    pub id: String,
    pub kind: Owner,
}
#[derive(Default)]
pub struct Policy {
    pub allow: BTreeSet<String>,
    pub forbid: BTreeSet<String>,
}
#[derive(Default)]
pub struct Plan {
    pub modules: BTreeMap<String, Policy>,
    pub roots: Vec<Root>,
    pub owned: Vec<String>,
    pub roles: Vec<(String, String)>,
}
fn strings(v: &Value) -> Result<Vec<String>> {
    v.as_array()
        .ok_or("expected array")?
        .iter()
        .map(|s| {
            s.as_str()
                .map(str::to_owned)
                .ok_or_else(|| "expected string".into())
        })
        .collect()
}
fn records<'a>(v: &'a Value, key: &str, max: usize) -> Result<&'a [Value]> {
    let entries = v[key].as_array().ok_or_else(|| format!("missing {key}"))?;
    if entries.len() > max {
        return Err(format!("v6 limit exceeded for {key}"));
    }
    Ok(entries)
}
fn valid_id(id: &str) -> bool {
    id.as_bytes().first().is_some_and(u8::is_ascii_lowercase)
        && id
            .bytes()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'_' | b'-'))
}
fn dependencies(v: &Value) -> Result<BTreeSet<String>> {
    let ids = strings(v)?;
    let n = ids.len();
    let set: BTreeSet<_> = ids.into_iter().collect();
    if n > 120 || n != set.len() || !set.iter().all(|id| valid_id(id)) {
        return Err("invalid v6 dependency array".into());
    }
    Ok(set)
}

// Declared cycles use the contract validator's ordered DFS paths, including the
// closing vertex. Observed cycles use components and deliberately omit that vertex.
fn declared_cycles(plan: &Plan, errors: &mut Vec<Value>) {
    fn visit(
        id: &str,
        plan: &Plan,
        seen: &mut BTreeSet<String>,
        stack: &mut Vec<String>,
        errors: &mut Vec<Value>,
    ) {
        if !seen.insert(id.to_string()) {
            return;
        }
        stack.push(id.to_string());
        for next in &plan.modules[id].allow {
            if let Some(i) = stack.iter().position(|s| s == next) {
                errors.push(issue(
                    "module_dependency_cycle",
                    "$.architecture.modules",
                    format!(
                        "Project module dependency cycle: {} -> {next}.",
                        stack[i..].join(" -> ")
                    ),
                ))
            } else if plan.modules.contains_key(next) {
                visit(next, plan, seen, stack, errors)
            }
        }
        stack.pop();
    }
    let mut seen = BTreeSet::new();
    let mut stack = Vec::new();
    for id in plan.modules.keys() {
        visit(id, plan, &mut seen, &mut stack, errors)
    }
}
impl Plan {
    pub fn owner(&self, path: &str) -> Option<&Root> {
        self.roots.iter().find(|r| under(path, &r.path))
    }
    pub fn from_json(d: &Value, errors: &mut Vec<Value>) -> Result<Self> {
        if d["schema_version"] != 6 {
            return Err("expected a v6 project contract".into());
        }
        let a = &d["architecture"];
        let mods = records(a, "modules", 120)?;
        let mut ids = BTreeSet::from(["gf".to_string(), "godot".to_string()]);
        let mut p = Plan::default();
        for m in mods {
            let id = m["id"]
                .as_str()
                .filter(|s| valid_id(s))
                .ok_or("missing module id")?
                .to_owned();
            if !ids.insert(id.clone()) {
                return Err("reserved or duplicate module id".into());
            }
            let kind = match m["ownership"].as_str() {
                Some("generated") => Owner::Generated,
                Some("project") => Owner::Module,
                Some("external_adapter") => Owner::Module,
                _ => return Err("invalid module ownership".into()),
            };
            let roots = strings(&m["roots"])?;
            if roots.is_empty() || roots.len() > 20 {
                return Err("invalid module root count".into());
            }
            for path in roots {
                p.roots.push(Root {
                    path,
                    id: id.clone(),
                    kind,
                })
            }
            let allow = dependencies(&m["allowed_dependencies"])?;
            let forbid = dependencies(&m["forbidden_dependencies"])?;
            p.modules.insert(id, Policy { allow, forbid });
        }
        for adapter in records(&d["framework"], "adapter_boundaries", 40)? {
            let id = adapter["id"]
                .as_str()
                .filter(|s| valid_id(s))
                .ok_or("invalid adapter id")?
                .to_string();
            if !ids.insert(id.clone()) {
                return Err("duplicate adapter id".into());
            }
            let path = adapter["project_root"]
                .as_str()
                .ok_or("missing adapter root")?
                .to_string();
            p.roots.push(Root {
                path,
                id,
                kind: Owner::Adapter,
            });
        }
        for (i, m) in mods.iter().enumerate() {
            let key = format!("$.architecture.modules[{i}]");
            let policy = &p.modules[m["id"].as_str().unwrap()];
            for id in policy.allow.intersection(&policy.forbid) {
                errors.push(issue(
                    "dependency_policy_overlap",
                    &key,
                    format!("Dependency {id} is both allowed and forbidden."),
                ))
            }
            for id in policy
                .allow
                .union(&policy.forbid)
                .filter(|id| !ids.contains(*id))
            {
                errors.push(issue(
                    "unknown_module_dependency",
                    &key,
                    format!(
                        "Dependency target is not a declared module, adapter, gf, or godot: {id}."
                    ),
                ))
            }
        }
        if let Some(v) = a.get("owned_resources") {
            p.owned = strings(v)?;
            p.owned.sort();
            if p.owned.len() > 100 || p.owned.windows(2).any(|w| w[0] == w[1]) {
                return Err("invalid v6 owned resources".into());
            }
        }
        let mut role_paths = BTreeSet::new();
        for obj in records(a, "path_roles", 100)? {
            let path = obj["path"].as_str().ok_or("invalid role path")?;
            let role = obj["role"].as_str().ok_or("missing role")?;
            if !matches!(role, "scan_root" | "optional_input" | "test_fixture") {
                return Err("invalid path role".into());
            }
            if !role_paths.insert(identity(path)) {
                errors.push(issue(
                    "path_role_overlap",
                    "$.architecture.path_roles",
                    "Duplicate role path.".into(),
                ))
            }
            p.roles.push((path.into(), role.into()))
        }
        // v6 limits exact resource and role paths, but not module or adapter roots.
        for path in p.owned.iter().chain(p.roles.iter().map(|(r, _)| r)) {
            if path.chars().count() > 240 {
                return Err(format!("invalid resource path: {path}"));
            }
        }
        p.roots.sort_by(|a, b| a.path.cmp(&b.path));
        let mut roots = BTreeSet::new();
        for path in p
            .roots
            .iter()
            .map(|r| &r.path)
            .chain(&p.owned)
            .chain(p.roles.iter().map(|(r, _)| r))
        {
            if !portable(path) || reserved(path) {
                return Err(format!("invalid resource path: {path}"));
            }
        }
        for r in &p.roots {
            if !roots.insert(identity(&r.path)) {
                errors.push(issue(
                    "ownership_root_overlap",
                    &r.path,
                    "Duplicate root.".into(),
                ))
            }
        }
        for (set, code) in [
            (&roots, "ownership_root_overlap"),
            (&role_paths, "path_role_overlap"),
        ] {
            for s in set {
                if s.match_indices('/').any(|(i, _)| set.contains(&s[..i])) {
                    errors.push(issue(code, s, "Overlapping roots.".into()))
                }
            }
        }
        for path in &p.owned {
            let key = identity(path);
            if roots.iter().any(|r| under(&key, r) || under(r, &key)) {
                errors.push(issue(
                    "ownership_resource_overlap",
                    path,
                    "Resource overlaps a component root.".into(),
                ))
            }
        }
        declared_cycles(&p, errors);
        Ok(p)
    }
}
