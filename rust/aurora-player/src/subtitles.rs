use std::fs;
use std::path::Path;
use std::process::Command;

use crate::json::JsonOut;
use crate::util::{is_subtitle_ext, which};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SubtitleCue {
    pub start_ms: u64,
    pub end_ms: u64,
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct SidecarSub {
    pub path: String,
    pub label: String,
    pub language: String,
}

pub fn find_sidecar_subtitles(video_path: &Path) -> Vec<SidecarSub> {
    let mut found = Vec::new();
    let Some(parent) = video_path.parent() else {
        return found;
    };
    let Some(stem) = video_path.file_stem().and_then(|s| s.to_str()) else {
        return found;
    };
    let stem_low = stem.to_ascii_lowercase();
    let Ok(entries) = fs::read_dir(parent) else {
        return found;
    };
    for entry in entries.flatten() {
        let p = entry.path();
        if !p.is_file() || !is_subtitle_ext(&p) {
            continue;
        }
        let Some(fstem) = p.file_stem().and_then(|s| s.to_str()) else {
            continue;
        };
        let fstem_low = fstem.to_ascii_lowercase();
        if fstem_low == stem_low || fstem_low.starts_with(&format!("{stem_low}.")) {
            let lang = fstem
                .strip_prefix(stem)
                .and_then(|s| s.strip_prefix('.'))
                .unwrap_or("")
                .to_string();
            let name = p
                .file_name()
                .map(|s| s.to_string_lossy().into_owned())
                .unwrap_or_default();
            let label = if lang.is_empty() {
                format!("{name} (Sidecar)")
            } else {
                format!("{lang} ({name})")
            };
            found.push(SidecarSub {
                path: p.to_string_lossy().into_owned(),
                label,
                language: lang,
            });
        }
    }
    found.sort_by_key(|a| a.label.to_ascii_lowercase());
    found
}

fn parse_timestamp_ms(raw: &str) -> Option<u64> {
    let t = raw.trim().replace(',', ".");
    let t_clean = t.split_whitespace().next()?;
    let (hms, ms_part) = if let Some((l, r)) = t_clean.split_once('.') {
        let padded = format!("{r}000");
        let ms: u64 = padded[..3].parse().ok()?;
        (l, ms)
    } else {
        (t_clean, 0)
    };
    let parts: Vec<&str> = hms.split(':').collect();
    match parts.as_slice() {
        [mm, ss] => {
            let m: u64 = mm.parse().ok()?;
            let s: u64 = ss.parse().ok()?;
            Some((m * 60 + s) * 1000 + ms_part)
        }
        [hh, mm, ss] => {
            let h: u64 = hh.parse().ok()?;
            let m: u64 = mm.parse().ok()?;
            let s: u64 = ss.parse().ok()?;
            Some((h * 3600 + m * 60 + s) * 1000 + ms_part)
        }
        _ => None,
    }
}

fn strip_html_tags(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len());
    let mut in_tag = false;
    for c in raw.chars() {
        match c {
            '<' => in_tag = true,
            '>' => in_tag = false,
            _ if !in_tag => out.push(c),
            _ => {}
        }
    }
    out.trim().to_string()
}

pub fn parse_subtitles_text(raw: &str) -> Vec<SubtitleCue> {
    let clean = raw.trim_start_matches('\u{FEFF}').replace("\r\n", "\n");
    let mut cues = Vec::new();
    let blocks = clean.split("\n\n");

    for block in blocks {
        let lines: Vec<&str> = block
            .lines()
            .map(str::trim_end)
            .filter(|l| !l.trim().is_empty())
            .collect();
        if lines.is_empty() {
            continue;
        }
        if lines[0].starts_with("WEBVTT")
            || lines[0].starts_with("NOTE")
            || lines[0].starts_with("STYLE")
        {
            continue;
        }
        let Some(arrow_idx) = lines.iter().position(|l| l.contains("-->")) else {
            continue;
        };
        let timing = lines[arrow_idx];
        let Some((lhs, rhs)) = timing.split_once("-->") else {
            continue;
        };
        let Some(start_ms) = parse_timestamp_ms(lhs) else {
            continue;
        };
        let Some(end_ms) = parse_timestamp_ms(rhs) else {
            continue;
        };
        let text_lines: Vec<String> = lines[arrow_idx + 1..]
            .iter()
            .map(|l| strip_html_tags(l))
            .filter(|l| !l.is_empty())
            .collect();
        if text_lines.is_empty() {
            continue;
        }
        cues.push(SubtitleCue {
            start_ms,
            end_ms: end_ms.max(start_ms),
            text: text_lines.join("\n"),
        });
    }
    cues.sort_by_key(|c| c.start_ms);
    cues
}

pub fn load_subtitles(
    video_path: Option<&Path>,
    sidecar_path: Option<&Path>,
    stream_index: i64,
) -> Result<(Vec<SubtitleCue>, String), String> {
    if let Some(sc) = sidecar_path {
        if sc.is_file() {
            let raw = fs::read_to_string(sc).map_err(|e| format!("Read subtitle failed: {e}"))?;
            return Ok((parse_subtitles_text(&raw), "sidecar".to_string()));
        }
    }
    if stream_index >= 0 {
        if let Some(vp) = video_path {
            if let Some(ffmpeg) = which("ffmpeg") {
                let map_arg = format!("0:{stream_index}");
                if let Ok(out) = Command::new(ffmpeg)
                    .args([
                        "-v",
                        "error",
                        "-i",
                        &vp.to_string_lossy(),
                        "-map",
                        &map_arg,
                        "-f",
                        "webvtt",
                        "pipe:1",
                    ])
                    .output()
                {
                    if out.status.success() {
                        let raw = String::from_utf8_lossy(&out.stdout);
                        return Ok((parse_subtitles_text(&raw), "embedded".to_string()));
                    }
                }
            }
        }
    }
    if let Some(vp) = video_path {
        let sidecars = find_sidecar_subtitles(vp);
        if let Some(first) = sidecars.first() {
            if let Ok(raw) = fs::read_to_string(&first.path) {
                return Ok((parse_subtitles_text(&raw), "sidecar".to_string()));
            }
        }
    }
    Ok((Vec::new(), "none".to_string()))
}

pub fn cues_to_json(cues: &[SubtitleCue], source: &str) -> String {
    let mut o = JsonOut::with_capacity(2048);
    o.obj_start();
    o.kv_str("source", source);
    o.key("cues");
    o.arr_start();
    for c in cues {
        o.obj_start();
        o.kv_u64("startMs", c.start_ms);
        o.kv_u64("endMs", c.end_ms);
        o.kv_str("text", &c.text);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_srt_and_vtt_cues() {
        let srt = "1\r\n00:00:01,250 --> 00:00:04,500\r\n<i>Welcome</i> to Aurora\r\n\r\n2\r\n00:01:02,000 --> 00:01:05,100\r\nSecond line\r\n";
        let cues = parse_subtitles_text(srt);
        assert_eq!(cues.len(), 2);
        assert_eq!(cues[0].start_ms, 1250);
        assert_eq!(cues[0].end_ms, 4500);
        assert_eq!(cues[0].text, "Welcome to Aurora");
        assert_eq!(cues[1].start_ms, 62000);

        let vtt = "WEBVTT\n\n00:10.500 --> 00:12.000 align:middle\n<b>Lecture</b> Start\n";
        let v_cues = parse_subtitles_text(vtt);
        assert_eq!(v_cues.len(), 1);
        assert_eq!(v_cues[0].start_ms, 10500);
        assert_eq!(v_cues[0].end_ms, 12000);
        assert_eq!(v_cues[0].text, "Lecture Start");
    }
}
