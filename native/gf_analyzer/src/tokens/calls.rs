//! Identify call sites and argument slots in one file. This is deliberately
//! syntax-only: no evaluation of expressions or lookup in other scripts.
use super::{is, Kind, Token, Usage};
use std::collections::BTreeMap;

#[derive(Clone, Copy)]
enum Form<'a> {
    Declaration(&'a str),
    Local(&'a str),
    Path(Usage),
    Other,
}

fn form(before: &[Token]) -> Option<Form<'_>> {
    let name = before
        .last()
        .filter(|t| t.kind == Kind::Name)?
        .value
        .as_str();
    if is(before, 2, Kind::Name, "func") {
        return Some(Form::Declaration(name));
    }
    if is(before, 2, Kind::Name, "signal") || name == "func" {
        return Some(Form::Other);
    }
    if !is(before, 2, Kind::Punct, ".") {
        return match name {
            "preload" => Some(Form::Path(Usage::Preload)),
            "load" => Some(Form::Path(Usage::Load)),
            "if" | "elif" | "while" | "for" | "in" | "match" | "when" | "return" | "await"
            | "and" | "or" | "not" | "else" => None,
            _ => Some(Form::Local(name)),
        };
    }
    if is(before, 4, Kind::Punct, ".") {
        return Some(Form::Other);
    }
    let Some(receiver) = before
        .len()
        .checked_sub(3)
        .map(|i| &before[i])
        .filter(|t| t.kind == Kind::Name)
    else {
        return Some(Form::Other);
    };
    Some(match (receiver.value.as_str(), name) {
        ("ResourceLoader", "load" | "load_threaded_request" | "load_threaded_get") => {
            Form::Path(Usage::Load)
        }
        ("ResourceLoader", "list_directory")
        | ("DirAccess", "get_files_at" | "get_directories_at" | "open" | "dir_exists_absolute") => {
            Form::Path(Usage::Directory)
        }
        ("self", _) => Form::Local(name),
        _ => Form::Other,
    })
}

// Class declaration token (zero for the script), method name, positional slot.
type Slot<'a> = (usize, &'a str, usize);

struct Method<'a> {
    indent: usize,
    parameters: BTreeMap<&'a str, Slot<'a>>,
}

enum Input<'a> {
    Literal(usize),
    Parameter(Slot<'a>),
}

// Only a literal passed through a parameter consumed as a directory is scan
// evidence. Retain the input links until all declarations (in any order) are
// known. Each slot is visited at most once, including recursive wrappers.
#[derive(Default)]
struct Directories<'a> {
    classes: Vec<(usize, usize)>,
    method: Option<Method<'a>>,
    inputs: BTreeMap<Slot<'a>, Vec<Input<'a>>>,
    scans: Vec<Slot<'a>>,
}

impl<'a> Directories<'a> {
    fn statement(&mut self, t: &Token, index: usize) {
        if self.method.as_ref().is_some_and(|m| t.indent <= m.indent) {
            self.method = None;
        }
        while self
            .classes
            .pop_if(|(indent, _)| t.indent <= *indent)
            .is_some()
        {}
        if t.kind == Kind::Name && t.value == "class" {
            self.classes.push((t.indent, index + 1));
        }
    }
    fn observe(&mut self, call: &Call<'a>, end: usize, ts: &'a [Token]) {
        let (form, position, start) = (call.form, call.position, call.start);
        let class = self.classes.last().map_or(0, |&(_, id)| id);
        if let Form::Declaration(name) = form {
            if let Some(method) = &mut self.method {
                if let Some(t) = ts.get(start).filter(|t| t.kind == Kind::Name) {
                    method.parameters.insert(&t.value, (class, name, position));
                }
            }
            return;
        }
        let Some(i) = single(ts, start, end) else {
            return;
        };
        let t = &ts[i];
        let input = match t.kind {
            Kind::Text | Kind::StringName | Kind::Raw => Input::Literal(i),
            Kind::Name => {
                let Some(slot) = self
                    .method
                    .as_ref()
                    .and_then(|m| m.parameters.get(t.value.as_str()))
                else {
                    return;
                };
                Input::Parameter(*slot)
            }
            _ => return,
        };
        match form {
            Form::Path(Usage::Directory) if position == 0 => match input {
                Input::Parameter(slot) => self.scans.push(slot),
                Input::Literal(_) => (),
            },
            Form::Local(name) => self
                .inputs
                .entry((class, name, position))
                .or_default()
                .push(input),
            _ => (),
        }
    }
    fn apply(mut self, uses: &mut [Usage]) {
        while let Some(slot) = self.scans.pop() {
            for input in self.inputs.remove(&slot).unwrap_or_default() {
                match input {
                    Input::Literal(i) => uses[i] = Usage::Directory,
                    Input::Parameter(next) => self.scans.push(next),
                }
            }
        }
    }
}

fn single(ts: &[Token], mut start: usize, mut end: usize) -> Option<usize> {
    while end >= start + 2
        && ts[start].kind == Kind::Punct
        && ts[start].value == "("
        && ts[end - 1].kind == Kind::Punct
        && ts[end - 1].value == ")"
    {
        start += 1;
        end -= 1;
    }
    (end == start + 1).then_some(start)
}

struct Call<'a> {
    form: Form<'a>,
    depth: usize,
    position: usize,
    start: usize,
    runtime: bool,
    nested_path: bool,
    open: usize,
    path: Option<(usize, Usage)>,
}

impl Call<'_> {
    fn in_path(&self) -> bool {
        self.nested_path || self.position == 0 && matches!(self.form, Form::Path(_))
    }
    fn finish_path(&mut self, ts: &[Token], end: usize) {
        let Form::Path(usage) = self.form else { return };
        if self.position != 0 {
            return;
        }
        if let Some(i) = single(ts, self.start, end) {
            if matches!(ts[i].kind, Kind::Text | Kind::Raw)
                || ts[i].kind == Kind::StringName && usage != Usage::Preload
            {
                self.path = Some((i, usage));
                return;
            }
        }
        // preload always needs a compile-time constant. A name or a call is
        // never enough to claim its target is selected at runtime.
        if usage == Usage::Preload || !self.runtime {
            self.path = Some((self.start, Usage::Unresolved));
        }
    }
}

pub(super) fn classify(ts: &[Token], uses: &mut [Usage]) {
    let mut delimiters = Vec::new();
    let mut calls: Vec<Call> = Vec::new();
    let mut dirs = Directories::default();
    for (i, t) in ts.iter().enumerate() {
        if delimiters.is_empty() && (i == 0 || ts[i - 1].line != t.line) {
            dirs.statement(t, i);
        }
        if t.kind != Kind::Punct {
            if let Some(call) = calls.last_mut() {
                match t.kind {
                    Kind::Name => call.runtime = true,
                    Kind::Text | Kind::StringName | Kind::Raw => {
                        uses[i] = if call.in_path() {
                            Usage::Fragment
                        } else {
                            Usage::Argument
                        };
                    }
                    _ => (),
                }
            }
            continue;
        }
        match t.value.as_str() {
            "(" => {
                delimiters.push(")");
                if let Some(form) = form(&ts[..i]) {
                    if matches!(form, Form::Declaration(_)) {
                        dirs.method = Some(Method {
                            indent: ts[i - 1].indent,
                            parameters: BTreeMap::new(),
                        });
                    }
                    calls.push(Call {
                        form,
                        open: i,
                        path: None,
                        depth: delimiters.len(),
                        position: 0,
                        start: i + 1,
                        runtime: false,
                        nested_path: calls.last().is_some_and(Call::in_path),
                    });
                }
            }
            "{" => delimiters.push("}"),
            "[" => delimiters.push("]"),
            "," | ")" | "}" | "]" => {
                let depth = delimiters.len();
                let closing = t.value != ",";
                if closing && delimiters.pop() != Some(t.value.as_str()) {
                    for call in calls.drain(..) {
                        if matches!(call.form, Form::Path(_)) {
                            uses[call.open] = Usage::Unresolved
                        }
                    }
                    delimiters.clear();
                    continue;
                }
                if let Some(call) = calls.last_mut().filter(|a| a.depth == depth) {
                    call.finish_path(ts, i);
                    dirs.observe(call, i, ts);
                    if closing {
                        if let Some((index, usage)) = call.path {
                            uses[index] = usage;
                        }
                        calls.pop();
                    } else {
                        call.start = i + 1;
                        call.position += 1;
                        call.runtime = false;
                    }
                }
            }
            _ => (),
        }
    }
    for call in calls {
        if matches!(call.form, Form::Path(_)) {
            uses[call.open] = Usage::Unresolved
        }
    }
    dirs.apply(uses);
}
