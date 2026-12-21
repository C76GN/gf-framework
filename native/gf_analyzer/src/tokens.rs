//! Lexical observations used by v6. Deliberately no evaluation of GDScript.
#[derive(PartialEq, Debug, Clone, Copy)]
pub enum Kind {
    Name,
    Punct,
    Text,
    Raw,
    Include,
}
#[derive(Debug)]
pub struct Token {
    pub kind: Kind,
    pub value: String,
    pub line: usize,
}

pub fn lex(data: &str, ext: &str) -> Vec<Token> {
    let gd = ext == ".gd";
    let shader = matches!(ext, ".gdshader" | ".gdshaderinc");
    let mut out = Vec::new();
    let mut chars = data.char_indices().peekable();
    let mut line = 1;
    // At most one prefix scan per line, even for many consecutive literals.
    let mut shader_start = Some(0);
    while let Some((offset, c)) = chars.next() {
        let tail = &data[offset..];
        if c == '\n' {
            line += 1;
            shader_start = Some(offset + 1);
            continue;
        }
        if (!shader && (c == '#' || (!gd && c == ';'))) || (shader && tail.starts_with("//")) {
            while chars.next_if(|(_, ch)| *ch != '\n').is_some() {}
            continue;
        }
        if shader && tail.starts_with("/*") {
            shader_start = None;
            chars.next();
            while let Some((_, ch)) = chars.next() {
                if ch == '\n' {
                    line += 1
                }
                if ch == '*' && chars.next_if(|(_, v)| *v == '/').is_some() {
                    break;
                }
            }
            continue;
        }
        if c == '\'' || c == '"' {
            let raw = gd
                && data[..offset]
                    .strip_suffix('r')
                    .is_some_and(|p| !p.ends_with(word));
            let triple = !shader && (tail.starts_with("\"\"\"") || tail.starts_with("'''"));
            if triple {
                chars.next();
                chars.next();
            }
            let kind = if shader
                && shader_start
                    .take()
                    .is_some_and(|start| c == '"' && data[start..offset].trim() == "#include")
            {
                Kind::Include
            } else if raw {
                Kind::Raw
            } else {
                Kind::Text
            };
            let mut t = Token {
                kind,
                value: String::new(),
                line,
            };
            while let Some((idx, ch)) = chars.next() {
                if ch == c {
                    if !triple {
                        break;
                    }
                    if data[idx..].starts_with(&data[offset..offset + 3]) {
                        chars.next();
                        chars.next();
                        break;
                    }
                }
                if ch == '\\' {
                    if let Some((_, v)) = chars.next_if(|(_, v)| !raw || *v == c || *v == '\\') {
                        if raw {
                            t.value.push(ch);
                        }
                        if v == '\n' {
                            line += 1;
                        }
                        t.value.push(v);
                        continue;
                    }
                }
                if ch == '\n' {
                    line += 1;
                }
                t.value.push(ch);
            }
            out.push(t);
        } else if !shader && (c.is_alphabetic() || c == '_') {
            while chars.next_if(|(_, ch)| word(*ch)).is_some() {}
            let end = chars.peek().map_or(data.len(), |(i, _)| *i);
            out.push(Token {
                kind: Kind::Name,
                value: data[offset..end].to_owned(),
                line,
            });
        } else if gd && (tail.starts_with("\\\n") || tail.starts_with("\\\r\n")) {
            // Preserve the physical line count; a continuation is whitespace.
            continue;
        } else if (gd && !c.is_whitespace()) || (!shader && "[]=".contains(c)) {
            out.push(Token {
                kind: Kind::Punct,
                value: c.to_string(),
                line,
            });
        }
    }
    out
}
fn word(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}
fn is(tokens: &[Token], offset: usize, kind: Kind, value: &str) -> bool {
    tokens
        .len()
        .checked_sub(offset)
        .is_some_and(|i| tokens[i].kind == kind && tokens[i].value == value)
}
#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub enum Usage {
    String,
    Fragment,
    Preload,
    Load,
    ExternalResource,
    Include,
}

fn loader(before: &[Token]) -> Option<Usage> {
    let name = before
        .last()
        .filter(|t| t.kind == Kind::Name)?
        .value
        .as_str();
    if is(before, 2, Kind::Punct, ".") {
        return (is(before, 3, Kind::Name, "ResourceLoader")
            && !is(before, 4, Kind::Punct, ".")
            && matches!(name, "load" | "load_threaded_request" | "load_threaded_get"))
        .then_some(Usage::Load);
    }
    match name {
        "preload" => Some(Usage::Preload),
        "load" => Some(Usage::Load),
        _ => None,
    }
}

// Accept one complete literal, with any number of grouping parentheses.
// Never evaluate expressions, or upgrade a prefix to a confirmed dependency.
fn single_literal(ts: &[Token], mut start: usize, mut end: usize) -> Option<usize> {
    while end >= start + 2
        && ts[start].kind == Kind::Punct
        && ts[start].value == "("
        && ts[end - 1].kind == Kind::Punct
        && ts[end - 1].value == ")"
    {
        start += 1;
        end -= 1;
    }
    match &ts[start..end] {
        [t] if t.kind == Kind::Text => Some(start),
        [r, t] if r.kind == Kind::Name && r.value == "r" && t.kind == Kind::Raw => Some(start + 1),
        _ => None,
    }
}

struct Frame {
    start: usize,
    close: &'static str,
    loader: Option<Usage>,
    first_comma: Option<usize>,
    outer_path: bool,
}

// Only a comma at the call's own depth terminates the path argument. Classify
// nested calls independently and require their closing delimiter, even at EOF.
fn script_usages(ts: &[Token], uses: &mut [Usage]) {
    let mut stack: Vec<Frame> = Vec::new();
    let mut in_path = false;
    for (i, token) in ts.iter().enumerate() {
        if token.kind != Kind::Punct {
            if in_path && matches!(token.kind, Kind::Text | Kind::Raw) {
                uses[i] = Usage::Fragment;
            }
            continue;
        }
        match token.value.as_str() {
            "(" | "{" | "[" => {
                let (close, loader) = match token.value.as_str() {
                    "(" => (")", loader(&ts[..i])),
                    "{" => ("}", None),
                    _ => ("]", None),
                };
                stack.push(Frame {
                    start: i + 1,
                    close,
                    loader,
                    first_comma: None,
                    outer_path: in_path,
                });
                in_path |= loader.is_some();
            }
            "," => {
                if let Some(frame) = stack.last_mut() {
                    frame.first_comma.get_or_insert(i);
                    in_path = frame.outer_path;
                }
            }
            ")" | "}" | "]" => {
                let Some(frame) = stack.pop() else { continue };
                in_path = frame.outer_path;
                if frame.close != token.value {
                    stack.clear();
                    in_path = false;
                    continue;
                }
                if let Some(usage) = frame.loader {
                    let end = frame.first_comma.unwrap_or(i);
                    if let Some(index) = single_literal(ts, frame.start, end) {
                        uses[index] = usage;
                    }
                }
            }
            _ => (),
        }
    }
}

pub fn usages(ts: &[Token], ext: &str) -> Vec<Usage> {
    let mut uses = vec![Usage::String; ts.len()];
    if ext == ".gd" {
        script_usages(ts, &mut uses);
        return uses;
    }
    let mut external = false;
    for (i, t) in ts.iter().enumerate() {
        let before = &ts[..i];
        match t.kind {
            Kind::Include => uses[i] = Usage::Include,
            Kind::Punct if matches!(t.value.as_str(), "[" | "]") => external = false,
            Kind::Name if t.value == "ext_resource" && is(before, 1, Kind::Punct, "[") => {
                external = true;
            }
            Kind::Text
                if external
                    && is(before, 1, Kind::Punct, "=")
                    && is(before, 2, Kind::Name, "path") =>
            {
                uses[i] = Usage::ExternalResource
            }
            _ => (),
        }
    }
    uses
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn distinguish_calls_from_advisory_strings() {
        let input="# load('skip')\r\nResourceLoader.load(r'res://one','Type')\nother.load('two')\nobj.ResourceLoader.load('three')\npreload('four')";
        let ts = lex(input, ".gd");
        let uses = usages(&ts, ".gd");
        let results: Vec<_> = ts
            .iter()
            .enumerate()
            .filter(|(_, t)| matches!(t.kind, Kind::Text | Kind::Raw))
            .map(|(i, t)| (t.line, uses[i]))
            .collect();
        assert_eq!(
            results,
            vec![
                (2, Usage::Load),
                (2, Usage::String),
                (3, Usage::String),
                (4, Usage::String),
                (5, Usage::Preload)
            ]
        );
    }
    #[test]
    fn long_shader_line_only_has_one_directive_prefix() {
        let input = format!(
            "{}{}\n  #include \"ok\" \"not-an-include\"\n",
            " ".repeat(131072),
            "\"x\"".repeat(43690)
        );
        let ts = lex(&input, ".gdshaderinc");
        let includes: Vec<_> = ts.iter().filter(|t| t.kind == Kind::Include).collect();
        assert_eq!(includes.len(), 1);
        assert_eq!(includes[0].value, "ok");
    }
    #[test]
    fn shader_comments_and_relative_includes() {
        let ts = lex(
            "/*\n#include \"skip\"\n*/\n  #include \"../shared/a.gdshaderinc\" // ignore",
            ".gdshader",
        );
        assert_eq!(ts.len(), 1);
        assert_eq!(ts[0].kind, Kind::Include);
        assert_eq!(ts[0].line, 4);
    }
}
