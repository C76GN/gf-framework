//! Lexical observations used by v6. Deliberately no evaluation of GDScript.
#[derive(PartialEq, Debug, Clone, Copy)]
pub enum Kind {
    Name,
    Punct,
    Text,
    Raw,
    StringName,
    Invalid,
    Include,
}
#[derive(Debug)]
pub struct Token {
    pub kind: Kind,
    pub value: String,
    pub line: usize,
    indent: usize,
}

// GDScript \u escapes use four hexadecimal digits and \U uses six.
// Never consume a non-hexadecimal delimiter while reporting a bad escape.
fn escape(code: char, chars: &mut std::iter::Peekable<std::str::CharIndices<'_>>) -> Option<char> {
    Some(match code {
        '\\' | '"' | '\'' | '/' => code,
        'a' => '\x07',
        'b' => '\x08',
        'f' => '\x0c',
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        'v' => '\x0b',
        'u' | 'U' => {
            let mut scalar = 0;
            for _ in 0..if code == 'u' { 4 } else { 6 } {
                let (_, ch) = chars.next_if(|(_, ch)| ch.is_ascii_hexdigit())?;
                scalar = scalar * 16 + ch.to_digit(16)?;
            }
            char::from_u32(scalar)?
        }
        _ => return None,
    })
}

pub fn lex(data: &str, ext: &str) -> Vec<Token> {
    let gd = ext == ".gd";
    let shader = matches!(ext, ".gdshader" | ".gdshaderinc");
    let mut out = Vec::new();
    let mut chars = data.char_indices().peekable();
    let mut line = 1;
    let mut indent = 0;
    let mut at_start = true;
    // At most one prefix scan per line, even for many consecutive literals.
    let mut shader_start = Some(0);
    while let Some((offset, c)) = chars.next() {
        let tail = &data[offset..];
        if c == '\n' {
            line += 1;
            shader_start = Some(offset + 1);
            indent = 0;
            at_start = true;
            continue;
        }
        if gd && at_start {
            if matches!(c, ' ' | '\t') {
                indent += 1;
                continue;
            }
            at_start = false;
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
            let string_name = gd && data[..offset].ends_with('&');
            if raw || string_name {
                // These prefixes are part of a literal, never a variable or operator.
                out.pop();
            }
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
            } else if string_name {
                Kind::StringName
            } else {
                Kind::Text
            };
            let mut t = Token {
                kind,
                value: String::new(),
                line,
                indent,
            };
            let mut closed = false;
            while let Some((idx, ch)) = chars.next() {
                if ch == c {
                    if !triple {
                        closed = true;
                        break;
                    }
                    if data[idx..].starts_with(&data[offset..offset + 3]) {
                        chars.next();
                        chars.next();
                        closed = true;
                        break;
                    }
                }
                if ch == '\\' {
                    if let Some((_, v)) = chars.next_if(|(_, v)| !raw || *v == c || *v == '\\') {
                        if v == '\n' {
                            line += 1;
                        }
                        if raw {
                            t.value.push(ch);
                            t.value.push(v);
                        } else if shader {
                            t.value.push(v);
                        } else if v != '\n' {
                            if let Some(decoded) = escape(v, &mut chars) {
                                t.value.push(decoded);
                            } else {
                                t.kind = Kind::Invalid;
                            }
                        }
                        continue;
                    }
                }
                if ch == '\n' {
                    line += 1;
                }
                t.value.push(ch);
            }
            if !closed {
                t.kind = Kind::Invalid;
            }
            out.push(t);
        } else if !shader && (c.is_alphabetic() || c == '_') {
            while chars.next_if(|(_, ch)| word(*ch)).is_some() {}
            let end = chars.peek().map_or(data.len(), |(i, _)| *i);
            out.push(Token {
                kind: Kind::Name,
                value: data[offset..end].to_owned(),
                line,
                indent,
            });
        } else if gd && (tail.starts_with("\\\n") || tail.starts_with("\\\r\n")) {
            // Preserve the physical line count; a continuation is whitespace.
            continue;
        } else if (gd && !c.is_whitespace()) || (!shader && "[]=".contains(c)) {
            out.push(Token {
                kind: Kind::Punct,
                value: c.to_string(),
                line,
                indent,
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
    Argument,
    Fragment,
    Unresolved,
    Directory,
    Preload,
    Load,
    ExternalResource,
    Include,
}

mod calls;

pub fn usages(ts: &[Token], ext: &str) -> Vec<Usage> {
    let mut uses = vec![Usage::String; ts.len()];
    if ext == ".gd" {
        calls::classify(ts, &mut uses);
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
            Kind::Text | Kind::Invalid
                if external
                    && is(before, 1, Kind::Punct, "=")
                    && is(before, 2, Kind::Name, "path") =>
            {
                uses[i] = if t.kind == Kind::Invalid {
                    Usage::Unresolved
                } else {
                    Usage::ExternalResource
                }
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
                (2, Usage::Argument),
                (3, Usage::Argument),
                (4, Usage::Argument),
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
