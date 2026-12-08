use std::fmt::Write as _;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Span {
    Plain(String),
    Bold(String),
    Italic(String),
    Code(String),
    Strike(String),
    Link { text: String, url: String },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Block {
    Heading {
        level: u8,
        spans: Vec<Span>,
    },
    Paragraph(Vec<Span>),
    Quote(Vec<Span>),
    BulletItem {
        checked: Option<bool>,
        spans: Vec<Span>,
    },
    NumberedItem {
        num: usize,
        spans: Vec<Span>,
    },
    Code {
        lang: String,
        code: String,
    },
    Table {
        headers: Vec<String>,
        rows: Vec<Vec<String>>,
    },
    Rule,
}

pub fn parse_inline(input: &str) -> Vec<Span> {
    let chars: Vec<char> = input.chars().collect();
    let len = chars.len();
    let mut i = 0usize;
    let mut out = Vec::new();
    let mut plain = String::new();

    let flush_plain = |buf: &mut String, dest: &mut Vec<Span>| {
        if !buf.is_empty() {
            dest.push(Span::Plain(std::mem::take(buf)));
        }
    };

    while i < len {
        if chars[i] == '`' {
            if let Some(end_rel) = chars[i + 1..].iter().position(|&c| c == '`') {
                flush_plain(&mut plain, &mut out);
                let txt: String = chars[i + 1..i + 1 + end_rel].iter().collect();
                out.push(Span::Code(txt));
                i += 1 + end_rel + 1;
                continue;
            }
        }
        if i + 1 < len && chars[i] == '*' && chars[i + 1] == '*' {
            if let Some(end_idx) = find_double(&chars, i + 2, '*') {
                flush_plain(&mut plain, &mut out);
                let txt: String = chars[i + 2..end_idx].iter().collect();
                out.push(Span::Bold(txt));
                i = end_idx + 2;
                continue;
            }
        }
        if i + 1 < len && chars[i] == '~' && chars[i + 1] == '~' {
            if let Some(end_idx) = find_double(&chars, i + 2, '~') {
                flush_plain(&mut plain, &mut out);
                let txt: String = chars[i + 2..end_idx].iter().collect();
                out.push(Span::Strike(txt));
                i = end_idx + 2;
                continue;
            }
        }
        if chars[i] == '*' {
            if let Some(end_rel) = chars[i + 1..].iter().position(|&c| c == '*') {
                if end_rel > 0 {
                    flush_plain(&mut plain, &mut out);
                    let txt: String = chars[i + 1..i + 1 + end_rel].iter().collect();
                    out.push(Span::Italic(txt));
                    i += 1 + end_rel + 1;
                    continue;
                }
            }
        }
        if chars[i] == '[' {
            if let Some(close_b) = chars[i + 1..].iter().position(|&c| c == ']') {
                let b_end = i + 1 + close_b;
                if b_end + 1 < len && chars[b_end + 1] == '(' {
                    if let Some(close_p) = chars[b_end + 2..].iter().position(|&c| c == ')') {
                        flush_plain(&mut plain, &mut out);
                        let txt: String = chars[i + 1..b_end].iter().collect();
                        let url: String = chars[b_end + 2..b_end + 2 + close_p].iter().collect();
                        out.push(Span::Link { text: txt, url });
                        i = b_end + 2 + close_p + 1;
                        continue;
                    }
                }
            }
        }
        plain.push(chars[i]);
        i += 1;
    }
    flush_plain(&mut plain, &mut out);
    if out.is_empty() {
        out.push(Span::Plain(String::new()));
    }
    out
}

fn find_double(chars: &[char], start: usize, marker: char) -> Option<usize> {
    let mut j = start;
    while j + 1 < chars.len() {
        if chars[j] == marker && chars[j + 1] == marker {
            if j > start {
                return Some(j);
            }
            return None;
        }
        j += 1;
    }
    None
}

fn parse_table_row(line: &str) -> Vec<String> {
    let trimmed = line.trim().trim_start_matches('|').trim_end_matches('|');
    trimmed
        .split('|')
        .map(|cell| cell.trim().to_string())
        .collect()
}

fn is_table_sep(line: &str) -> bool {
    let t = line.trim();
    t.contains('|')
        && t.contains('-')
        && t.chars().all(|c| matches!(c, '|' | '-' | ':' | ' ' | '\t'))
}

pub fn parse_markdown(input: &str) -> Vec<Block> {
    let raw_lines: Vec<&str> = input.lines().collect();
    let mut blocks = Vec::new();
    let mut i = 0usize;

    while i < raw_lines.len() {
        let line = raw_lines[i];
        let trimmed = line.trim();

        if trimmed.is_empty() {
            i += 1;
            continue;
        }

        if let Some(after_fence) = trimmed.strip_prefix("```") {
            let lang = after_fence.trim().to_string();
            let mut code_lines = Vec::new();
            i += 1;
            while i < raw_lines.len() && !raw_lines[i].trim().starts_with("```") {
                code_lines.push(raw_lines[i]);
                i += 1;
            }
            if i < raw_lines.len() {
                i += 1;
            }
            blocks.push(Block::Code {
                lang,
                code: code_lines.join("\n"),
            });
            continue;
        }

        if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            blocks.push(Block::Rule);
            i += 1;
            continue;
        }

        if trimmed.starts_with('#') {
            let lvl = trimmed.bytes().take_while(|&b| b == b'#').count();
            if (1..=6).contains(&lvl) && trimmed[lvl..].starts_with(' ') {
                let txt = trimmed[lvl..].trim();
                blocks.push(Block::Heading {
                    level: lvl as u8,
                    spans: parse_inline(txt),
                });
                i += 1;
                continue;
            }
        }

        if trimmed.starts_with('>') {
            let mut q_lines = Vec::new();
            while i < raw_lines.len() {
                let t = raw_lines[i].trim();
                if let Some(rest) = t.strip_prefix('>') {
                    q_lines.push(rest.trim());
                    i += 1;
                } else {
                    break;
                }
            }
            blocks.push(Block::Quote(parse_inline(&q_lines.join(" "))));
            continue;
        }

        if trimmed.contains('|') && i + 1 < raw_lines.len() && is_table_sep(raw_lines[i + 1]) {
            let headers = parse_table_row(trimmed);
            i += 2;
            let mut rows = Vec::new();
            while i < raw_lines.len() {
                let rt = raw_lines[i].trim();
                if rt.is_empty() || !rt.contains('|') {
                    break;
                }
                rows.push(parse_table_row(rt));
                i += 1;
            }
            blocks.push(Block::Table { headers, rows });
            continue;
        }

        if let Some(after) = trimmed
            .strip_prefix("- ")
            .or_else(|| trimmed.strip_prefix("* "))
        {
            let (checked, body) = if let Some(r) = after.strip_prefix("[ ] ") {
                (Some(false), r)
            } else if let Some(r) = after
                .strip_prefix("[x] ")
                .or_else(|| after.strip_prefix("[X] "))
            {
                (Some(true), r)
            } else {
                (None, after)
            };
            blocks.push(Block::BulletItem {
                checked,
                spans: parse_inline(body.trim()),
            });
            i += 1;
            continue;
        }

        if let Some((num, rest)) = parse_numbered_prefix(trimmed) {
            blocks.push(Block::NumberedItem {
                num,
                spans: parse_inline(rest),
            });
            i += 1;
            continue;
        }

        let mut p_lines = vec![trimmed];
        i += 1;
        while i < raw_lines.len() {
            let nt = raw_lines[i].trim();
            if nt.is_empty()
                || nt.starts_with('#')
                || nt.starts_with("```")
                || nt.starts_with('>')
                || nt.starts_with("- ")
                || nt.starts_with("* ")
                || nt == "---"
                || parse_numbered_prefix(nt).is_some()
            {
                break;
            }
            p_lines.push(nt);
            i += 1;
        }
        blocks.push(Block::Paragraph(parse_inline(&p_lines.join(" "))));
    }

    blocks
}

fn parse_numbered_prefix(line: &str) -> Option<(usize, &str)> {
    let dot_idx = line.find(". ")?;
    if dot_idx == 0 || dot_idx > 4 {
        return None;
    }
    let num = line[..dot_idx].parse::<usize>().ok()?;
    Some((num, line[dot_idx + 2..].trim()))
}

fn escape_html(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            _ => out.push(ch),
        }
    }
    out
}

fn spans_to_html(spans: &[Span], code_bg: &str, link_col: &str) -> String {
    let mut out = String::new();
    for sp in spans {
        match sp {
            Span::Plain(s) => out.push_str(&escape_html(s)),
            Span::Bold(s) => {
                let _ = write!(out, "<b>{}</b>", escape_html(s));
            }
            Span::Italic(s) => {
                let _ = write!(out, "<i>{}</i>", escape_html(s));
            }
            Span::Strike(s) => {
                let _ = write!(out, "<s>{}</s>", escape_html(s));
            }
            Span::Code(s) => {
                let _ = write!(
                    out,
                    "<code style=\"background-color:{code_bg};padding:1px 4px;\">{}</code>",
                    escape_html(s)
                );
            }
            Span::Link { text, url } => {
                let _ = write!(
                    out,
                    "<a href=\"{}\" style=\"color:{link_col};\">{}</a>",
                    escape_html(url),
                    escape_html(text)
                );
            }
        }
    }
    out
}

pub fn render_preview_html(md: &str, accent: &str, fg: &str, muted: &str, surface: &str) -> String {
    let blocks = parse_markdown(md);
    let mut out = String::with_capacity(md.len() * 2 + 256);
    let _ = write!(out, "<div style=\"color:{fg};line-height:1.55;\">");
    for blk in &blocks {
        match blk {
            Block::Heading { level, spans } => {
                let sz = match level {
                    1 => 20,
                    2 => 16,
                    3 => 14,
                    _ => 12,
                };
                let col = if *level <= 2 { accent } else { fg };
                let _ = write!(
                    out,
                    "<h{level} style=\"color:{col};font-size:{sz}px;margin:10px 0 5px 0;\">{}</h{level}>",
                    spans_to_html(spans, surface, accent)
                );
            }
            Block::Paragraph(spans) => {
                let _ = write!(
                    out,
                    "<p style=\"margin:0 0 8px 0;\">{}</p>",
                    spans_to_html(spans, surface, accent)
                );
            }
            Block::Quote(spans) => {
                let _ = write!(
                    out,
                    "<blockquote style=\"border-left:3px solid {accent};padding-left:10px;color:{muted};margin:6px 0;\">{}</blockquote>",
                    spans_to_html(spans, surface, accent)
                );
            }
            Block::BulletItem { checked, spans } => {
                let mark = match checked {
                    Some(true) => "&#9745; ",
                    Some(false) => "&#9744; ",
                    None => "&bull; ",
                };
                let _ = write!(
                    out,
                    "<p style=\"margin:2px 0 2px 14px;\"><span style=\"color:{accent};\">{mark}</span>{}</p>",
                    spans_to_html(spans, surface, accent)
                );
            }
            Block::NumberedItem { num, spans } => {
                let _ = write!(
                    out,
                    "<p style=\"margin:2px 0 2px 14px;\"><b style=\"color:{accent};\">{num}.</b> {}</p>",
                    spans_to_html(spans, surface, accent)
                );
            }
            Block::Code { code, .. } => {
                let _ = write!(
                    out,
                    "<pre style=\"background-color:{surface};padding:8px;margin:6px 0;font-family:monospace;\">{}</pre>",
                    escape_html(code)
                );
            }
            Block::Table { headers, rows } => {
                let _ = write!(
                    out,
                    "<table border=\"1\" cellspacing=\"0\" cellpadding=\"5\" style=\"border-color:{muted};margin:6px 0;width:100%;\"><tr>"
                );
                for h in headers {
                    let _ = write!(
                        out,
                        "<th align=\"left\" style=\"color:{accent};\">{h}</th>",
                        h = escape_html(h)
                    );
                }
                out.push_str("</tr>");
                for r in rows {
                    out.push_str("<tr>");
                    for c in r {
                        let _ = write!(out, "<td>{}</td>", escape_html(c));
                    }
                    out.push_str("</tr>");
                }
                out.push_str("</table>");
            }
            Block::Rule => {
                let _ = write!(
                    out,
                    "<hr style=\"border:none;border-top:1px solid {muted};margin:10px 0;\"/>"
                );
            }
        }
    }
    out.push_str("</div>");
    out
}

pub fn export_standalone_html(md: &str, title: &str, preset: &str) -> String {
    let blocks = parse_markdown(md);
    let font = if preset == "academic" {
        "'Times New Roman', Georgia, serif"
    } else {
        "'IBM Plex Sans', system-ui, -apple-system, sans-serif"
    };
    let line_h = if preset == "academic" { "2.0" } else { "1.5" };
    let mut body = String::new();
    for blk in &blocks {
        match blk {
            Block::Heading { level, spans } => {
                let _ = writeln!(
                    body,
                    "<h{level}>{}</h{level}>",
                    spans_to_html(spans, "#f1f3f5", "#1d4ed8")
                );
            }
            Block::Paragraph(spans) => {
                let _ = writeln!(
                    body,
                    "<p>{}</p>",
                    spans_to_html(spans, "#f1f3f5", "#1d4ed8")
                );
            }
            Block::Quote(spans) => {
                let _ = writeln!(
                    body,
                    "<blockquote>{}</blockquote>",
                    spans_to_html(spans, "#f1f3f5", "#1d4ed8")
                );
            }
            Block::BulletItem { checked, spans } => {
                let box_prefix = match checked {
                    Some(true) => "[x] ",
                    Some(false) => "[ ] ",
                    None => "",
                };
                let _ = writeln!(
                    body,
                    "<p class=\"li\">&bull; {box_prefix}{}</p>",
                    spans_to_html(spans, "#f1f3f5", "#1d4ed8")
                );
            }
            Block::NumberedItem { num, spans } => {
                let _ = writeln!(
                    body,
                    "<p class=\"li\">{num}. {}</p>",
                    spans_to_html(spans, "#f1f3f5", "#1d4ed8")
                );
            }
            Block::Code { code, .. } => {
                let _ = writeln!(body, "<pre><code>{}</code></pre>", escape_html(code));
            }
            Block::Table { headers, rows } => {
                body.push_str("<table><thead><tr>");
                for h in headers {
                    let _ = write!(body, "<th>{}</th>", escape_html(h));
                }
                body.push_str("</tr></thead><tbody>");
                for r in rows {
                    body.push_str("<tr>");
                    for c in r {
                        let _ = write!(body, "<td>{}</td>", escape_html(c));
                    }
                    body.push_str("</tr>");
                }
                body.push_str("</tbody></table>\n");
            }
            Block::Rule => body.push_str("<hr/>\n"),
        }
    }

    format!(
        "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\"/>\n<title>{}</title>\n<style>\nbody {{ max-width: 780px; margin: 48px auto; padding: 0 24px; font-family: {font}; font-size: 12pt; line-height: {line_h}; color: #18181b; }}\nh1 {{ font-size: 20pt; margin: 0 0 10px 0; border-bottom: 1.5px solid #d4d4d8; padding-bottom: 6px; }}\nh2 {{ font-size: 14pt; margin: 18px 0 6px 0; }}\nh3 {{ font-size: 12pt; margin: 12px 0 4px 0; }}\np {{ margin: 0 0 10px 0; }}\np.li {{ margin: 3px 0 3px 18px; }}\nblockquote {{ border-left: 3px solid #71717a; margin: 10px 0; padding-left: 12px; color: #52525b; }}\npre {{ background: #f4f4f5; padding: 12px; border-radius: 6px; overflow-x: auto; font-family: monospace; font-size: 10pt; line-height: 1.4; }}\ntable {{ border-collapse: collapse; width: 100%; margin: 12px 0; }}\nth, td {{ border: 1px solid #d4d4d8; padding: 6px 10px; text-align: left; }}\nth {{ background: #f4f4f5; }}\n@media print {{ body {{ margin: 0.75in; }} }}\n</style>\n</head>\n<body>\n{body}</body>\n</html>\n",
        escape_html(title)
    )
}

fn rtf_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '\\' => out.push_str("\\\\"),
            '{' => out.push_str("\\{"),
            '}' => out.push_str("\\}"),
            '\n' => out.push_str("\\line "),
            c if (c as u32) < 128 => out.push(c),
            c => {
                let code = c as u32;
                let signed = if code <= 32767 {
                    code as i32
                } else if code <= 65535 {
                    (code as i32) - 65536
                } else {
                    63
                };
                let _ = write!(out, "\\u{signed}?");
            }
        }
    }
    out
}

fn spans_to_rtf(spans: &[Span]) -> String {
    let mut out = String::new();
    for sp in spans {
        match sp {
            Span::Plain(s) => out.push_str(&rtf_escape(s)),
            Span::Bold(s) => {
                let _ = write!(out, "\\b {}\\b0 ", rtf_escape(s));
            }
            Span::Italic(s) => {
                let _ = write!(out, "\\i {}\\i0 ", rtf_escape(s));
            }
            Span::Strike(s) => {
                let _ = write!(out, "\\strike {}\\strike0 ", rtf_escape(s));
            }
            Span::Code(s) => {
                let _ = write!(out, "\\f1 {}\\f0 ", rtf_escape(s));
            }
            Span::Link { text, url } => {
                let _ = write!(out, "{} ({})", rtf_escape(text), rtf_escape(url));
            }
        }
    }
    out
}

pub fn export_rtf(md: &str, preset: &str) -> String {
    let blocks = parse_markdown(md);
    let font_decl = if preset == "academic" {
        "{\\fonttbl{\\f0 Times New Roman;}{\\f1 Courier New;}}"
    } else {
        "{\\fonttbl{\\f0 Arial;}{\\f1 Courier New;}}"
    };
    let line_spacing = if preset == "academic" {
        "\\sl480\\slmult1"
    } else {
        "\\sl276\\slmult1"
    };
    let base_fs = if preset == "resume" { 21 } else { 24 }; // half-points

    let mut out =
        format!("{{\\rtf1\\ansi\\deff0{font_decl}\\margl1440\\margr1440\\margt1440\\margb1440\n");
    for blk in &blocks {
        match blk {
            Block::Heading { level, spans } => {
                let fs = match level {
                    1 => 36,
                    2 => 28,
                    _ => 24,
                };
                let _ = writeln!(
                    out,
                    "\\pard\\sa140\\sb180\\b\\fs{fs} {}\\b0\\fs{base_fs}\\par",
                    spans_to_rtf(spans)
                );
            }
            Block::Paragraph(spans) => {
                let _ = writeln!(
                    out,
                    "\\pard{line_spacing}\\sa160\\fs{base_fs} {}\\par",
                    spans_to_rtf(spans)
                );
            }
            Block::Quote(spans) => {
                let _ = writeln!(
                    out,
                    "\\pard\\li720{line_spacing}\\sa140\\i\\fs{base_fs} {}\\i0\\par",
                    spans_to_rtf(spans)
                );
            }
            Block::BulletItem { checked, spans } => {
                let box_str = match checked {
                    Some(true) => "[x] ",
                    Some(false) => "[ ] ",
                    None => "",
                };
                let _ = writeln!(
                    out,
                    "\\pard\\li360\\sa80\\fs{base_fs} \\bullet  {box_str}{}\\par",
                    spans_to_rtf(spans)
                );
            }
            Block::NumberedItem { num, spans } => {
                let _ = writeln!(
                    out,
                    "\\pard\\li360\\sa80\\fs{base_fs} {num}. {}\\par",
                    spans_to_rtf(spans)
                );
            }
            Block::Code { code, .. } => {
                let _ = writeln!(
                    out,
                    "\\pard\\li360\\sa140\\f1\\fs20 {}\\f0\\fs{base_fs}\\par",
                    rtf_escape(code)
                );
            }
            Block::Table { headers, rows } => {
                let _ = writeln!(
                    out,
                    "\\pard\\sa60\\b\\fs{base_fs} {}\\b0\\par",
                    rtf_escape(&headers.join("  |  "))
                );
                for r in rows {
                    let _ = writeln!(
                        out,
                        "\\pard\\sa60\\fs{base_fs} {}\\par",
                        rtf_escape(&r.join("  |  "))
                    );
                }
            }
            Block::Rule => {
                out.push_str("\\pard\\brdrb\\brdrs\\brdrw10\\sa140\\par\n");
            }
        }
    }
    out.push('}');
    out
}

pub fn export_plain_text(md: &str) -> String {
    let blocks = parse_markdown(md);
    let mut out = String::new();
    let collect_spans = |spans: &[Span]| -> String {
        let mut s = String::new();
        for sp in spans {
            match sp {
                Span::Plain(t)
                | Span::Bold(t)
                | Span::Italic(t)
                | Span::Code(t)
                | Span::Strike(t) => s.push_str(t),
                Span::Link { text, url } => {
                    let _ = write!(s, "{text} ({url})");
                }
            }
        }
        s
    };
    for blk in &blocks {
        match blk {
            Block::Heading { spans, .. } => {
                let t = collect_spans(spans);
                out.push_str(&t);
                out.push_str("\n\n");
            }
            Block::Paragraph(spans) | Block::Quote(spans) => {
                out.push_str(&collect_spans(spans));
                out.push_str("\n\n");
            }
            Block::BulletItem { checked, spans } => {
                let mark = match checked {
                    Some(true) => "[x] ",
                    Some(false) => "[ ] ",
                    None => "- ",
                };
                out.push_str(mark);
                out.push_str(&collect_spans(spans));
                out.push('\n');
            }
            Block::NumberedItem { num, spans } => {
                let _ = writeln!(out, "{num}. {}", collect_spans(spans));
            }
            Block::Code { code, .. } => {
                out.push_str(code);
                out.push_str("\n\n");
            }
            Block::Table { headers, rows } => {
                out.push_str(&headers.join(" | "));
                out.push('\n');
                for r in rows {
                    out.push_str(&r.join(" | "));
                    out.push('\n');
                }
                out.push('\n');
            }
            Block::Rule => out.push_str("----------------------------------------\n\n"),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_blocks_and_exports_formats() {
        let md = "# Resume\n\nBuilt **fast** tools in *Rust* with `std`.\n\n- Bullet one\n- [x] Done\n\n| A | B |\n| - | - |\n| 1 | 2 |\n";
        let html = export_standalone_html(md, "Resume", "resume");
        assert!(html.contains("<h1>Resume</h1>"));
        assert!(html.contains("<b>fast</b>"));
        assert!(html.contains("<table>"));

        let rtf = export_rtf(md, "academic");
        assert!(rtf.starts_with("{\\rtf1"));
        assert!(rtf.contains("\\b fast\\b0"));
        assert!(rtf.ends_with('}'));

        let plain = export_plain_text(md);
        assert!(plain.contains("Built fast tools in Rust with std."));
    }
}
