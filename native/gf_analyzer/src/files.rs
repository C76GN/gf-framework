//! Bounded discovery and input identity checks. Never read files or descend through project links.
use crate::{
    contract::{identity, under, Owner, Plan},
    json, sha, Result, Value,
};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs::{self, File, Metadata},
    io::{self, Read},
    path::{Path, PathBuf},
    time::SystemTime,
};

pub const EXTENSIONS: [&str; 5] = [".gd", ".gdshader", ".gdshaderinc", ".tres", ".tscn"];
pub const MAX_FILES: usize = 20_000;
const MAX_BYTES: u64 = 128 * 1024 * 1024;
const MAX_FILE: u64 = 2 * 1024 * 1024;

#[derive(Debug, PartialEq, Eq, Clone)]
struct Stamp {
    len: u64,
    mtime: SystemTime,
    created: Option<SystemTime>,
    dir: bool,
    #[cfg(unix)]
    id: (u64, u64, i64, i64),
}
fn metadata(m: Metadata) -> io::Result<Stamp> {
    #[cfg(unix)]
    use std::os::unix::fs::MetadataExt;
    #[cfg(windows)]
    use std::os::windows::fs::MetadataExt;
    #[cfg(windows)]
    if m.file_attributes() & 0x400 != 0 {
        return Err(io::Error::other("reparse point"));
    }
    if m.is_symlink() || (!m.is_file() && !m.is_dir()) {
        return Err(io::Error::other("not a plain file or directory"));
    }
    Ok(Stamp {
        len: m.len(),
        mtime: m.modified()?,
        created: m.created().ok(),
        dir: m.is_dir(),
        #[cfg(unix)]
        id: (m.dev(), m.ino(), m.ctime(), m.ctime_nsec()),
    })
}
fn check(root: &Path, path: &Path) -> io::Result<Stamp> {
    let mut current = root.to_owned();
    let mut state = metadata(root.symlink_metadata()?)?;
    for part in path
        .strip_prefix(root)
        .map_err(io::Error::other)?
        .components()
    {
        if !matches!(part, std::path::Component::Normal(_)) {
            return Err(io::Error::other("invalid project path"));
        }
        current.push(part);
        state = metadata(current.symlink_metadata()?)?;
    }
    Ok(state)
}
pub fn read_bounded(root: &Path, path: &Path, max: u64) -> io::Result<Vec<u8>> {
    read_matching(root, path, max, None)
}

fn read_matching(
    root: &Path,
    path: &Path,
    max: u64,
    expected: Option<&Stamp>,
) -> io::Result<Vec<u8>> {
    let before = check(root, path)?;
    if expected.is_some_and(|stamp| stamp != &before) {
        return Err(io::Error::other("input changed after discovery"));
    }
    if before.dir || before.len > max {
        return Err(io::Error::other("invalid file length or type"));
    }
    let mut f = File::open(path)?;
    if metadata(f.metadata()?)? != before {
        return Err(io::Error::other("file changed before read"));
    }
    let mut bytes = Vec::with_capacity(before.len as usize + 1);
    (&mut f).take(before.len + 1).read_to_end(&mut bytes)?;
    if bytes.len() as u64 != before.len
        || metadata(f.metadata()?)? != before
        || check(root, path)? != before
    {
        return Err(io::Error::other("file changed during read"));
    }
    Ok(bytes)
}
pub struct Source {
    pub path: String,
    pub owner: String,
    pub ext: String,
    pub module: bool,
    disk_path: PathBuf,
}

impl Source {
    pub fn domain(&self) -> &'static str {
        if self
            .path
            .split('/')
            .any(|p| p.eq_ignore_ascii_case("test") || p.eq_ignore_ascii_case("tests"))
            || self
                .path
                .rsplit('/')
                .next()
                .unwrap_or("")
                .to_lowercase()
                .starts_with("test_")
        {
            "test"
        } else {
            "project"
        }
    }
}
pub struct Inventory<'a> {
    base: &'a Path,
    pinned: BTreeMap<PathBuf, Option<Stamp>>,
    pub files: Vec<Source>,
    pub bytes: u64,
    pub oversized: usize,
    pub missing: usize,
    pub unsafe_count: usize,
    pub truncated: bool,
    pub resources: Vec<Value>,
    pub roles: Vec<Value>,
    pub available: BTreeSet<String>,
}
fn resource(root: &Path, path: &Path) -> Result<String> {
    let rel = path
        .strip_prefix(root)
        .map_err(|e| e.to_string())?
        .to_str()
        .ok_or("non-UTF8 path")?;
    Ok(format!("res://{}", rel.replace('\\', "/")))
}
fn children(dir: &Path, limit: usize) -> io::Result<Vec<PathBuf>> {
    let mut paths = fs::read_dir(dir)?
        .take(limit + 1)
        .map(|e| e.map(|v| v.path()))
        .collect::<io::Result<Vec<_>>>()?;
    paths.sort_by(|a, b| a.as_os_str().cmp(b.as_os_str()));
    Ok(paths)
}

// os.walk classifies directory links before v6 filters file names. On Unix a
// link's own metadata has no target type, so query only that type for ignored names.
#[cfg(not(windows))]
fn directory_link(path: &Path, _: &Metadata) -> bool {
    path.is_dir()
}
#[cfg(windows)]
fn directory_link(_: &Path, link: &Metadata) -> bool {
    use std::os::windows::fs::FileTypeExt;
    link.file_type().is_symlink_dir()
}

impl<'a> Inventory<'a> {
    pub fn new(base: &'a Path) -> Self {
        Self {
            base,
            pinned: BTreeMap::new(),
            files: vec![],
            bytes: 0,
            oversized: 0,
            missing: 0,
            unsafe_count: 0,
            truncated: false,
            resources: vec![],
            roles: vec![],
            available: BTreeSet::new(),
        }
    }
    fn inspect(&mut self, p: &Path) -> io::Result<Stamp> {
        let result = check(self.base, p);
        if result.is_ok()
            || result
                .as_ref()
                .is_err_and(|e| e.kind() == io::ErrorKind::NotFound)
        {
            self.pinned
                .entry(p.to_owned())
                .or_insert_with(|| result.as_ref().ok().cloned());
        }
        result
    }
    pub fn verify(&self) -> Result<()> {
        for (p, expected) in &self.pinned {
            let state = check(self.base, p);
            if matches!((&state,expected),(Err(e),None) if e.kind()==io::ErrorKind::NotFound) {
                continue;
            }
            if !matches!((&state,expected),(Ok(s),Some(old)) if s==old) {
                return Err(format!("input changed: {}", p.display()));
            }
        }
        Ok(())
    }
    // A snapshot owns only the bounded file currently being inspected. Neither
    // the inventory nor its class index may keep source text or token buffers.
    pub fn read_source(&self, file: &Source) -> io::Result<String> {
        let expected = self.pinned.get(&file.disk_path).and_then(Option::as_ref);
        let bytes = read_matching(self.base, &file.disk_path, MAX_FILE, expected)?;
        String::from_utf8(bytes).map_err(io::Error::other)
    }
    pub fn verified_source(&self, file: &Source, digest: &str) -> Result<String> {
        let text = self
            .read_source(file)
            .map_err(|e| format!("{}: {e}", file.path))?;
        if sha(text.as_bytes()) != digest {
            return Err(format!("source changed: {}", file.path));
        }
        Ok(text)
    }
    pub fn collect(&mut self, plan: &Plan) -> Result<()> {
        for name in &plan.owned {
            let p = self.base.join(&name[6..]);
            let status = match self.inspect(&p) {
                Ok(m) if !m.dir => {
                    self.available.insert(name.clone());
                    "available"
                }
                Err(e) if e.kind() == io::ErrorKind::NotFound => "missing",
                _ => "unsafe",
            };
            self.resources.push(json!({"path":name,"status":status}));
        }
        for r in &plan.roots {
            let root = self.base.join(&r.path[6..]);
            match self.inspect(&root) {
                Err(e) if e.kind() == io::ErrorKind::NotFound => {
                    if r.kind != Owner::Generated {
                        self.missing += 1
                    }
                    continue;
                }
                Err(_) => {
                    self.unsafe_count += 1;
                    continue;
                }
                Ok(m) if !m.dir => {
                    if r.kind == Owner::Generated {
                        self.unsafe_count += 1
                    } else {
                        self.missing += 1
                    }
                    continue;
                }
                _ => (),
            }
            if r.kind == Owner::Generated {
                continue;
            }
            let mut stack = vec![root];
            while let Some(dir) = stack.pop() {
                let Ok(paths) = children(&dir, 1_000_000) else {
                    self.unsafe_count += 1;
                    continue;
                };
                if paths.len() > 1_000_000 {
                    return Err("directory discovery budget exceeded".into());
                }
                let marker = dir.join(".gdignore");
                if paths.contains(&marker) && self.inspect(&marker).is_ok_and(|m| !m.dir) {
                    continue;
                }
                let mut sub = Vec::new();
                for p in paths {
                    let name = p
                        .file_name()
                        .and_then(|n| n.to_str())
                        .ok_or("non-UTF8 file name")?;
                    if matches!(
                        name,
                        ".git" | ".godot" | ".import" | "__pycache__" | "node_modules"
                    ) {
                        continue;
                    }
                    let ext = p
                        .extension()
                        .and_then(|e| e.to_str())
                        .map(|s| format!(".{}", s.to_lowercase()))
                        .unwrap_or_default();
                    let relevant = EXTENSIONS.contains(&ext.as_str())
                        && (r.kind == Owner::Module || ext == ".gd");
                    let Ok(m) = p.symlink_metadata() else {
                        self.unsafe_count += 1;
                        continue;
                    };
                    if m.is_dir() {
                        if self.inspect(&p).is_ok() {
                            sub.push(p)
                        } else {
                            self.unsafe_count += 1
                        }
                        continue;
                    }
                    if m.is_symlink() {
                        if relevant || name == ".gdignore" || directory_link(&p, &m) {
                            self.unsafe_count += 1;
                        }
                        continue;
                    }
                    if !relevant {
                        continue;
                    }
                    let Ok(stamp) = self.inspect(&p) else {
                        self.unsafe_count += 1;
                        continue;
                    };
                    if stamp.len > MAX_FILE {
                        self.truncated = true;
                        self.oversized += 1;
                        continue;
                    }
                    if self.files.len() >= MAX_FILES || self.bytes + stamp.len > MAX_BYTES {
                        self.truncated = true;
                        break;
                    }
                    self.bytes += stamp.len;
                    self.files.push(Source {
                        path: resource(self.base, &p)?,
                        owner: r.id.clone(),
                        ext,
                        module: r.kind == Owner::Module,
                        disk_path: p,
                    });
                }
                if self.full() {
                    break;
                }
                stack.extend(sub.into_iter().rev());
            }
            if self.full() {
                break;
            }
        }
        self.files.sort_by_cached_key(|f| {
            let mut s = f.path.clone();
            if cfg!(windows) {
                s = s.to_lowercase()
            }
            s.split('/').map(str::to_owned).collect::<Vec<_>>()
        });
        self.collect_roles(plan)
    }
    fn full(&self) -> bool {
        self.truncated && (self.files.len() >= MAX_FILES || self.bytes >= MAX_BYTES)
    }
    fn collect_roles(&mut self, plan: &Plan) -> Result<()> {
        let mut remaining = MAX_FILES;
        let mut bytes = MAX_BYTES;
        for (name, role) in &plan.roles {
            let path = self.base.join(&name[6..]);
            let m = self.inspect(&path);
            let exists = path.symlink_metadata().is_ok();
            let mut covered = BTreeSet::new();
            let mut complete = true;
            let scan = role == "scan_root";
            match m {
                Err(e) if e.kind() == io::ErrorKind::NotFound => {
                    complete = role == "optional_input"
                }
                Ok(stamp) if (stamp.dir && role != "optional_input") || (!stamp.dir && !scan) => {
                    if stamp.dir {
                        if let Some(owner) = plan.owner(name) {
                            covered.insert(owner.id.clone());
                        }
                        if scan {
                            let id = identity(name);
                            for r in &plan.roots {
                                if under(&identity(&r.path), &id) {
                                    covered.insert(r.id.clone());
                                }
                            }
                        }
                        let mut stack = vec![path];
                        'tree: while let Some(dir) = stack.pop() {
                            let Ok(paths) = children(&dir, remaining) else {
                                complete = false;
                                self.unsafe_count += 1;
                                continue;
                            };
                            if paths.len() > remaining {
                                remaining = 0;
                                self.truncated = true;
                                complete = false;
                                break;
                            }
                            remaining -= paths.len();
                            for p in paths {
                                let Ok(s) = self.inspect(&p) else {
                                    complete = false;
                                    self.unsafe_count += 1;
                                    continue;
                                };
                                if scan {
                                    if let Some(r) = plan.owner(&resource(self.base, &p)?) {
                                        covered.insert(r.id.clone());
                                    } else {
                                        self.unsafe_count += 1;
                                        complete = false
                                    }
                                }
                                if s.dir {
                                    stack.push(p)
                                } else if s.len > bytes {
                                    bytes = 0;
                                    self.truncated = true;
                                    complete = false;
                                    break 'tree;
                                } else {
                                    bytes -= s.len
                                }
                            }
                        }
                    }
                }
                _ => {
                    self.unsafe_count += 1;
                    complete = false
                }
            }
            self.roles.push(json!({"path":name,"role":role,"exists":exists,"status":if complete{"complete"}else{"partial"},"covered_modules":covered}));
        }
        self.roles
            .sort_by_cached_key(|r| r["path"].as_str().unwrap().to_string());
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn changed_between_passes_even_with_same_length_and_mtime() {
        let root = std::env::temp_dir().join(format!("gf-two-pass-{}", std::process::id()));
        fs::create_dir(&root).unwrap();
        let inv = Inventory::new(&root);
        let src = Source {
            owner: "app".into(),
            ext: ".gd".into(),
            module: true,
            path: "res://run.gd".into(),
            disk_path: root.join("run.gd"),
        };
        fs::write(&src.disk_path, "class_name First\n").unwrap();
        let original = src.disk_path.metadata().unwrap().modified().unwrap();
        let digest = sha(inv.read_source(&src).unwrap().as_bytes());
        assert!(inv.verified_source(&src, &digest).is_ok());
        fs::write(&src.disk_path, "class_name Other\n").unwrap();
        File::options()
            .write(true)
            .open(&src.disk_path)
            .unwrap()
            .set_modified(original)
            .unwrap();
        let err = inv.verified_source(&src, &digest).unwrap_err();
        assert!(err.contains("source changed"), "{err}");
        fs::remove_file(&src.disk_path).unwrap();
        fs::remove_dir(&root).unwrap();
    }
}
