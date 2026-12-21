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
        } else if !shader && "().,=+%".contains(c) {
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
pub fn confidence(
    ext: &str,
    before: &[Token],
    token: &Token,
    next: Option<&Token>,
    lines: &[&str],
) -> Option<&'static str> {
    if token.kind == Kind::Include {
        return Some("shader_include");
    }
    if ext != ".gd" {
        return (is(before, 1, Kind::Punct, "=")
            && is(before, 2, Kind::Name, "path")
            && lines
                .get(token.line - 1)
                .is_some_and(|l| l.trim_start().starts_with("[ext_resource")))
        .then_some("resource_field");
    }
    let skip = usize::from(token.kind == Kind::Raw && is(before, 1, Kind::Name, "r"));
    let t = &before[..before.len() - skip];
    if t.len() < 2 || !is(t, 1, Kind::Punct, "(") || t[t.len() - 2].kind != Kind::Name {
        return None;
    }
    let name = t[t.len() - 2].value.as_str();
    if name == "preload"
        && !is(t, 3, Kind::Punct, ".")
        && next.is_some_and(|n| n.kind == Kind::Punct && n.value == ")")
    {
        return Some("preload");
    }
    let load = if is(t, 3, Kind::Punct, ".") {
        matches!(name, "load" | "load_threaded_request" | "load_threaded_get")
            && is(t, 4, Kind::Name, "ResourceLoader")
            && !is(t, 5, Kind::Punct, ".")
    } else {
        matches!(name, "load" | "preload")
    };
    load.then_some("resource_load")
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn distinguish_calls_from_advisory_strings() {
        let input="# load('skip')\r\nResourceLoader.load(r'res://one','Type')\nother.load('two')\nobj.ResourceLoader.load('three')\npreload('four')";
        let ts = lex(input, ".gd");
        let results: Vec<_> = ts
            .iter()
            .enumerate()
            .filter(|(_, t)| matches!(t.kind, Kind::Text | Kind::Raw))
            .map(|(i, t)| (t.line, confidence(".gd", &ts[..i], t, ts.get(i + 1), &[])))
            .collect();
        assert_eq!(
            results,
            vec![
                (2, Some("resource_load")),
                (2, None),
                (3, None),
                (4, None),
                (5, Some("preload"))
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
