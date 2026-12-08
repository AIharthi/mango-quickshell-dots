use std::fmt::Write as _;

use crate::markdown::{parse_markdown, Block, Span};

const PAGE_W: f64 = 612.0; // US Letter width (8.5in * 72pt)
const PAGE_H: f64 = 792.0; // US Letter height (11in * 72pt)

#[derive(Copy, Clone, PartialEq, Eq)]
enum PdfFont {
    Regular, // F1
    Bold,    // F2
    Italic,  // F3
    Mono,    // F4
}

impl PdfFont {
    fn tag(self) -> &'static str {
        match self {
            PdfFont::Regular => "/F1",
            PdfFont::Bold => "/F2",
            PdfFont::Italic => "/F3",
            PdfFont::Mono => "/F4",
        }
    }

    fn avg_width_factor(self) -> f64 {
        match self {
            PdfFont::Regular => 0.49,
            PdfFont::Bold => 0.52,
            PdfFont::Italic => 0.49,
            PdfFont::Mono => 0.60,
        }
    }
}

struct PdfPreset {
    serif: bool,
    margin: f64,
    body_size: f64,
    line_mult: f64,
    para_gap: f64,
}

fn preset_config(name: &str) -> PdfPreset {
    match name {
        "academic" => PdfPreset {
            serif: true,
            margin: 72.0, // 1.0 in
            body_size: 12.0,
            line_mult: 2.0,
            para_gap: 6.0,
        },
        "resume" => PdfPreset {
            serif: false,
            margin: 46.0, // ~0.64 in
            body_size: 10.5,
            line_mult: 1.32,
            para_gap: 4.5,
        },
        _ => PdfPreset {
            serif: false,
            margin: 60.0,
            body_size: 11.0,
            line_mult: 1.42,
            para_gap: 6.0,
        },
    }
}

#[derive(Clone)]
struct Seg {
    text: String,
    font: PdfFont,
}

fn spans_to_segs(spans: &[Span], force_bold: bool) -> Vec<Seg> {
    let mut out = Vec::new();
    for sp in spans {
        match sp {
            Span::Plain(s) => out.push(Seg {
                text: s.clone(),
                font: if force_bold {
                    PdfFont::Bold
                } else {
                    PdfFont::Regular
                },
            }),
            Span::Bold(s) => out.push(Seg {
                text: s.clone(),
                font: PdfFont::Bold,
            }),
            Span::Italic(s) => out.push(Seg {
                text: s.clone(),
                font: if force_bold {
                    PdfFont::Bold
                } else {
                    PdfFont::Italic
                },
            }),
            Span::Strike(s) => out.push(Seg {
                text: s.clone(),
                font: PdfFont::Regular,
            }),
            Span::Code(s) => out.push(Seg {
                text: s.clone(),
                font: PdfFont::Mono,
            }),
            Span::Link { text, .. } => out.push(Seg {
                text: text.clone(),
                font: if force_bold {
                    PdfFont::Bold
                } else {
                    PdfFont::Italic
                },
            }),
        }
    }
    out
}

fn to_pdf_ascii(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        let mapped = match ch {
            '\u{2018}' | '\u{2019}' => '\'',
            '\u{201C}' | '\u{201D}' => '"',
            '\u{2013}' | '\u{2014}' => '-',
            '\u{2022}' => '*',
            '\u{00A0}' => ' ',
            c if c.is_ascii() && (c >= ' ' || c == '\t') => c,
            _ => '?',
        };
        if mapped == '(' || mapped == ')' || mapped == '\\' {
            out.push('\\');
        }
        out.push(mapped);
    }
    out
}

fn char_width(ch: char, font: PdfFont, size: f64) -> f64 {
    if font == PdfFont::Mono {
        return size * 0.60;
    }
    let narrow = matches!(
        ch,
        'i' | 'l' | 'I' | '!' | '.' | ',' | ':' | ';' | '|' | '\''
    );
    let wide = matches!(ch, 'm' | 'w' | 'M' | 'W' | '@' | '%');
    let base = font.avg_width_factor();
    if narrow {
        size * (base * 0.62)
    } else if wide {
        size * (base * 1.48)
    } else if ch.is_ascii_uppercase() {
        size * (base * 1.25)
    } else {
        size * base
    }
}

fn text_width(s: &str, font: PdfFont, size: f64) -> f64 {
    s.chars().map(|c| char_width(c, font, size)).sum()
}

fn wrap_segments(segs: &[Seg], size: f64, max_width: f64) -> Vec<Vec<Seg>> {
    let mut lines: Vec<Vec<Seg>> = Vec::new();
    let mut cur_line: Vec<Seg> = Vec::new();
    let mut cur_w = 0.0;

    for seg in segs {
        let mut word_start = 0usize;
        let bytes = seg.text.as_bytes();
        let mut idx = 0usize;
        while idx <= bytes.len() {
            let at_end = idx == bytes.len();
            let is_ws = !at_end && (bytes[idx] == b' ' || bytes[idx] == b'\t');
            if at_end || is_ws {
                if idx > word_start {
                    let word = &seg.text[word_start..idx];
                    let ww = text_width(word, seg.font, size);
                    if !cur_line.is_empty() && cur_w + ww > max_width {
                        lines.push(std::mem::take(&mut cur_line));
                        cur_w = 0.0;
                    }
                    push_seg(&mut cur_line, word, seg.font);
                    cur_w += ww;
                }
                if is_ws {
                    let sp_w = char_width(' ', seg.font, size);
                    if !cur_line.is_empty() && cur_w + sp_w <= max_width {
                        push_seg(&mut cur_line, " ", seg.font);
                        cur_w += sp_w;
                    }
                }
                word_start = idx + 1;
            }
            idx += 1;
        }
    }
    if !cur_line.is_empty() || lines.is_empty() {
        lines.push(cur_line);
    }
    lines
}

fn push_seg(line: &mut Vec<Seg>, text: &str, font: PdfFont) {
    if text.is_empty() {
        return;
    }
    if let Some(last) = line.last_mut() {
        if last.font == font {
            last.text.push_str(text);
            return;
        }
    }
    line.push(Seg {
        text: text.to_string(),
        font,
    });
}

struct PageBuilder {
    pages: Vec<String>,
    cur: String,
    y: f64,
    margin: f64,
}

impl PageBuilder {
    fn new(margin: f64) -> Self {
        Self {
            pages: Vec::new(),
            cur: String::with_capacity(2048),
            y: PAGE_H - margin,
            margin,
        }
    }

    fn ensure_space(&mut self, needed_h: f64) {
        if self.y - needed_h < self.margin {
            self.new_page();
        }
    }

    fn new_page(&mut self) {
        let finished = std::mem::take(&mut self.cur);
        self.pages.push(finished);
        self.y = PAGE_H - self.margin;
    }

    fn draw_line(&mut self, x: f64, y: f64, size: f64, segs: &[Seg]) {
        let mut cursor_x = x;
        for seg in segs {
            let trimmed = if cursor_x == x {
                seg.text.trim_start()
            } else {
                seg.text.as_str()
            };
            if trimmed.is_empty() {
                continue;
            }
            let esc = to_pdf_ascii(trimmed);
            let _ = writeln!(
                self.cur,
                "BT {} {size:.1} Tf {cursor_x:.2} {y:.2} Td ({esc}) Tj ET",
                seg.font.tag()
            );
            cursor_x += text_width(trimmed, seg.font, size);
        }
    }

    fn draw_rule(&mut self, x1: f64, x2: f64, y: f64, width: f64) {
        let _ = writeln!(
            self.cur,
            "q 0.72 0.72 0.76 RG {width:.2} w {x1:.2} {y:.2} m {x2:.2} {y:.2} l S Q"
        );
    }

    fn finish(mut self, draw_page_numbers: bool) -> Vec<String> {
        self.pages.push(self.cur);
        if draw_page_numbers {
            let total = self.pages.len();
            for (idx, stream) in self.pages.iter_mut().enumerate() {
                let lbl = format!("Page {} of {total}", idx + 1);
                let _ = writeln!(
                    stream,
                    "BT /F1 9.0 Tf {:.2} {:.2} Td ({}) Tj ET",
                    PAGE_W - self.margin - 56.0,
                    self.margin * 0.55,
                    to_pdf_ascii(&lbl)
                );
            }
        }
        self.pages
    }
}

pub fn render_pdf(md: &str, preset_name: &str) -> Vec<u8> {
    let preset = preset_config(preset_name);
    let blocks = parse_markdown(md);
    let max_w = PAGE_W - preset.margin * 2.0;
    let mut pb = PageBuilder::new(preset.margin);

    for blk in &blocks {
        match blk {
            Block::Heading { level, spans } => {
                let size = match level {
                    1 => preset.body_size + 7.5,
                    2 => preset.body_size + 3.5,
                    3 => preset.body_size + 1.5,
                    _ => preset.body_size + 0.5,
                };
                let lh = size * 1.28;
                let segs = spans_to_segs(spans, true);
                let lines = wrap_segments(&segs, size, max_w);
                pb.ensure_space((lines.len() as f64) * lh + 10.0);
                pb.y -= if *level == 1 { 4.0 } else { 8.0 };
                for line in lines {
                    pb.ensure_space(lh);
                    pb.y -= lh;
                    pb.draw_line(preset.margin, pb.y + 3.0, size, &line);
                }
                if *level == 1 && preset_name == "resume" {
                    pb.y -= 2.0;
                    pb.draw_rule(preset.margin, PAGE_W - preset.margin, pb.y, 0.8);
                    pb.y -= 4.0;
                } else {
                    pb.y -= 3.0;
                }
            }
            Block::Paragraph(spans) => {
                let lh = preset.body_size * preset.line_mult;
                let segs = spans_to_segs(spans, false);
                for line in wrap_segments(&segs, preset.body_size, max_w) {
                    pb.ensure_space(lh);
                    pb.y -= lh;
                    pb.draw_line(preset.margin, pb.y + 3.0, preset.body_size, &line);
                }
                pb.y -= preset.para_gap;
            }
            Block::Quote(spans) => {
                let lh = preset.body_size * preset.line_mult;
                let indent = 18.0;
                let segs = spans_to_segs(spans, false);
                for line in wrap_segments(&segs, preset.body_size, max_w - indent) {
                    pb.ensure_space(lh);
                    pb.y -= lh;
                    pb.draw_rule(preset.margin + 6.0, preset.margin + 6.0, pb.y, 1.8);
                    pb.draw_line(preset.margin + indent, pb.y + 3.0, preset.body_size, &line);
                }
                pb.y -= preset.para_gap;
            }
            Block::BulletItem { checked, spans } => {
                let lh = preset.body_size * preset.line_mult;
                let indent = 16.0;
                let prefix = match checked {
                    Some(true) => "[x] ",
                    Some(false) => "[ ] ",
                    None => "* ",
                };
                let mut segs = vec![Seg {
                    text: prefix.to_string(),
                    font: PdfFont::Bold,
                }];
                segs.extend(spans_to_segs(spans, false));
                for (l_idx, line) in wrap_segments(&segs, preset.body_size, max_w - indent)
                    .into_iter()
                    .enumerate()
                {
                    pb.ensure_space(lh);
                    pb.y -= lh;
                    let x = preset.margin + if l_idx == 0 { 6.0 } else { indent };
                    pb.draw_line(x, pb.y + 3.0, preset.body_size, &line);
                }
                pb.y -= 2.0;
            }
            Block::NumberedItem { num, spans } => {
                let lh = preset.body_size * preset.line_mult;
                let indent = 18.0;
                let mut segs = vec![Seg {
                    text: format!("{num}. "),
                    font: PdfFont::Bold,
                }];
                segs.extend(spans_to_segs(spans, false));
                for (l_idx, line) in wrap_segments(&segs, preset.body_size, max_w - indent)
                    .into_iter()
                    .enumerate()
                {
                    pb.ensure_space(lh);
                    pb.y -= lh;
                    let x = preset.margin + if l_idx == 0 { 4.0 } else { indent };
                    pb.draw_line(x, pb.y + 3.0, preset.body_size, &line);
                }
                pb.y -= 2.0;
            }
            Block::Code { code, .. } => {
                let size = 9.5;
                let lh = 13.0;
                pb.y -= 4.0;
                for raw in code.lines() {
                    let seg = [Seg {
                        text: raw.to_string(),
                        font: PdfFont::Mono,
                    }];
                    for line in wrap_segments(&seg, size, max_w - 16.0) {
                        pb.ensure_space(lh);
                        pb.y -= lh;
                        pb.draw_line(preset.margin + 8.0, pb.y + 3.0, size, &line);
                    }
                }
                pb.y -= preset.para_gap;
            }
            Block::Table { headers, rows } => {
                let lh = preset.body_size * 1.35;
                pb.ensure_space(lh);
                pb.y -= lh;
                pb.draw_line(
                    preset.margin,
                    pb.y + 3.0,
                    preset.body_size,
                    &[Seg {
                        text: headers.join("   |   "),
                        font: PdfFont::Bold,
                    }],
                );
                pb.draw_rule(preset.margin, PAGE_W - preset.margin, pb.y, 0.5);
                for row in rows {
                    pb.ensure_space(lh);
                    pb.y -= lh;
                    pb.draw_line(
                        preset.margin,
                        pb.y + 3.0,
                        preset.body_size,
                        &[Seg {
                            text: row.join("   |   "),
                            font: PdfFont::Regular,
                        }],
                    );
                }
                pb.y -= preset.para_gap;
            }
            Block::Rule => {
                pb.ensure_space(12.0);
                pb.y -= 6.0;
                pb.draw_rule(preset.margin, PAGE_W - preset.margin, pb.y, 0.7);
                pb.y -= 8.0;
            }
        }
    }

    let streams = pb.finish(true);
    assemble_pdf_bytes(&streams, preset.serif)
}

fn assemble_pdf_bytes(page_streams: &[String], serif: bool) -> Vec<u8> {
    let (f_reg, f_bold, f_ital) = if serif {
        ("Times-Roman", "Times-Bold", "Times-Italic")
    } else {
        ("Helvetica", "Helvetica-Bold", "Helvetica-Oblique")
    };

    // Object IDs:
    // 1: Catalog, 2: Pages, 3: F1, 4: F2, 5: F3, 6: F4
    // Then for each page i: (7 + 2*i) = Page, (8 + 2*i) = Content stream
    let n_pages = page_streams.len().max(1);
    let mut objects: Vec<String> = Vec::with_capacity(6 + n_pages * 2);

    objects.push("<< /Type /Catalog /Pages 2 0 R >>".to_string());

    let kids: String = (0..n_pages)
        .map(|i| format!("{} 0 R", 7 + i * 2))
        .collect::<Vec<_>>()
        .join(" ");
    objects.push(format!(
        "<< /Type /Pages /Kids [{kids}] /Count {n_pages} >>"
    ));
    objects.push(format!(
        "<< /Type /Font /Subtype /Type1 /BaseFont /{f_reg} >>"
    ));
    objects.push(format!(
        "<< /Type /Font /Subtype /Type1 /BaseFont /{f_bold} >>"
    ));
    objects.push(format!(
        "<< /Type /Font /Subtype /Type1 /BaseFont /{f_ital} >>"
    ));
    objects.push("<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>".to_string());

    for (i, stream) in page_streams.iter().enumerate() {
        let content_id = 8 + i * 2;
        objects.push(format!(
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {PAGE_W:.0} {PAGE_H:.0}] /Resources << /Font << /F1 3 0 R /F2 4 0 R /F3 5 0 R /F4 6 0 R >> >> /Contents {content_id} 0 R >>"
        ));
        objects.push(format!(
            "<< /Length {} >>\nstream\n{stream}endstream",
            stream.len()
        ));
    }

    let mut pdf = Vec::with_capacity(8192);
    pdf.extend_from_slice(b"%PDF-1.4\n%\xE2\xE3\xCF\xD3\n");

    let mut offsets = Vec::with_capacity(objects.len());
    for (idx, body) in objects.iter().enumerate() {
        offsets.push(pdf.len());
        let obj_str = format!("{} 0 obj\n{body}\nendobj\n", idx + 1);
        pdf.extend_from_slice(obj_str.as_bytes());
    }

    let xref_pos = pdf.len();
    let total_objs = objects.len() + 1;
    let mut xref = format!("xref\n0 {total_objs}\n0000000000 65535 f \n");
    for off in offsets {
        let _ = writeln!(xref, "{off:010} 00000 n ");
    }
    let _ = write!(
        xref,
        "trailer\n<< /Size {total_objs} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n"
    );
    pdf.extend_from_slice(xref.as_bytes());
    pdf
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generates_valid_multipage_pdf() {
        let mut long_md = String::from("# Academic Research Paper\n\n");
        for i in 1..=90 {
            let _ = writeln!(
                long_md,
                "Paragraph {i}: Wayland shells combine **reactive** compositors with clean *pure-Rust* tooling (`aurora-editor`) for students and professionals.\n"
            );
        }
        let pdf = render_pdf(&long_md, "academic");
        assert!(pdf.starts_with(b"%PDF-1.4\n"));
        let txt = String::from_utf8_lossy(&pdf);
        assert!(txt.contains("xref\n"));
        let count_marker = txt
            .split("/Count ")
            .nth(1)
            .and_then(|s| s.split(|c: char| !c.is_ascii_digit()).next())
            .and_then(|d| d.parse::<usize>().ok())
            .unwrap_or(0);
        assert!(count_marker >= 2, "expected >=2 pages, got {count_marker}");
        assert!(txt.contains("%%EOF\n"));
        assert!(txt.contains("Page 1 of "));
    }
}
