use std::fmt::Write as _;
use std::fs;
use std::path::Path;
use std::process::Command;

use crate::json::{self, JsonOut, JsonVal};
use crate::util::{atomic_write, cache_dir, normalize_lexical, now_unix_secs};

const HIT_TTL_SECS: f64 = 14.0 * 86_400.0;
const MISS_TTL_SECS: f64 = 6.0 * 3_600.0;
const TRANSIENT_TTL_SECS: f64 = 120.0;
const MAX_SIDECAR_BYTES: u64 = 524_288;

const SHA256_K: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

#[derive(Clone, Debug, PartialEq)]
pub struct LyricLine {
    pub t: f64,
    pub text: String,
}

#[derive(Clone, Debug)]
struct LyricsResult {
    found: bool,
    synced: bool,
    source: &'static str,
    lines: Vec<LyricLine>,
    plain: String,
}

impl LyricsResult {
    fn empty(source: &'static str) -> Self {
        Self {
            found: false,
            synced: false,
            source,
            lines: Vec::new(),
            plain: String::new(),
        }
    }

    fn to_json(&self, cache_meta: Option<(f64, &str, &str, bool)>) -> String {
        let mut o = JsonOut::with_capacity(512);
        o.obj_start();
        o.kv_bool("found", self.found);
        o.kv_bool("synced", self.synced);
        o.kv_str("source", self.source);
        o.key("lines");
        o.arr_start();
        for l in &self.lines {
            o.obj_start();
            o.kv_f64("t", l.t, 3);
            o.kv_str("text", &l.text);
            o.obj_end();
        }
        o.arr_end();
        o.kv_str("plain", &self.plain);
        if let Some((ts, title, artist, transient)) = cache_meta {
            o.kv_f64("_ts", ts, 3);
            o.kv_str("_title", title);
            o.kv_str("_artist", artist);
            if transient {
                o.kv_bool("_transient", true);
            }
        }
        o.obj_end();
        o.finish()
    }
}

pub fn sha256_hex(input: &[u8]) -> String {
    let mut state: [u32; 8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab,
        0x5be0cd19,
    ];
    let len_bits = (input.len() as u64).wrapping_mul(8);

    let compress = |st: &mut [u32; 8], block: &[u8; 64]| {
        let mut w = [0u32; 64];
        for (i, slot) in w.iter_mut().enumerate().take(16) {
            let off = i * 4;
            *slot =
                u32::from_be_bytes([block[off], block[off + 1], block[off + 2], block[off + 3]]);
        }
        for i in 16..64 {
            let s0 = w[i - 15].rotate_right(7) ^ w[i - 15].rotate_right(18) ^ (w[i - 15] >> 3);
            let s1 = w[i - 2].rotate_right(17) ^ w[i - 2].rotate_right(19) ^ (w[i - 2] >> 10);
            w[i] = w[i - 16]
                .wrapping_add(s0)
                .wrapping_add(w[i - 7])
                .wrapping_add(s1);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut h] = *st;
        for i in 0..64 {
            let s1 = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let ch = (e & f) ^ ((!e) & g);
            let temp1 = h
                .wrapping_add(s1)
                .wrapping_add(ch)
                .wrapping_add(SHA256_K[i])
                .wrapping_add(w[i]);
            let s0 = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let maj = (a & b) ^ (a & c) ^ (b & c);
            let temp2 = s0.wrapping_add(maj);
            h = g;
            g = f;
            f = e;
            e = d.wrapping_add(temp1);
            d = c;
            c = b;
            b = a;
            a = temp1.wrapping_add(temp2);
        }
        st[0] = st[0].wrapping_add(a);
        st[1] = st[1].wrapping_add(b);
        st[2] = st[2].wrapping_add(c);
        st[3] = st[3].wrapping_add(d);
        st[4] = st[4].wrapping_add(e);
        st[5] = st[5].wrapping_add(f);
        st[6] = st[6].wrapping_add(g);
        st[7] = st[7].wrapping_add(h);
    };

    let mut rem = input;
    while rem.len() >= 64 {
        let mut block = [0u8; 64];
        block.copy_from_slice(&rem[..64]);
        compress(&mut state, &block);
        rem = &rem[64..];
    }

    let mut tail = [0u8; 64];
    tail[..rem.len()].copy_from_slice(rem);
    tail[rem.len()] = 0x80;
    if rem.len() >= 56 {
        compress(&mut state, &tail);
        tail = [0u8; 64];
    }
    tail[56..64].copy_from_slice(&len_bits.to_be_bytes());
    compress(&mut state, &tail);

    let mut out = String::with_capacity(64);
    for word in state {
        let _ = write!(out, "{word:08x}");
    }
    out
}

fn parse_time_tag_at(s: &str, start: usize) -> Option<(usize, f64)> {
    let bytes = s.as_bytes();
    if *bytes.get(start)? != b'[' {
        return None;
    }
    let close_rel = s[start + 1..].find(']')?;
    let close = start + 1 + close_rel;
    let inner = &s[start + 1..close];
    if inner.is_empty() {
        return None;
    }

    // Check optional decimal separator (., ,, or :) for subseconds at the tail
    let mut parts_iter = inner.split(':');
    let first = parts_iter.next()?;
    let second = parts_iter.next()?;
    let third = parts_iter.next();
    if parts_iter.next().is_some() {
        return None;
    }

    let (hrs, mins, sec_str, frac_str): (u64, u64, &str, &str) = match third {
        None => {
            if !first.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let m = first.parse::<u64>().ok()?;
            if let Some((sec_s, frac_s)) = second.split_once('.').or_else(|| second.split_once(','))
            {
                (0, m, sec_s, frac_s)
            } else {
                (0, m, second, "")
            }
        }
        Some(t_part) => {
            if let Some((sec_s, frac_s)) = t_part.split_once('.').or_else(|| t_part.split_once(','))
            {
                if !first.bytes().all(|b| b.is_ascii_digit())
                    || !second.bytes().all(|b| b.is_ascii_digit())
                {
                    return None;
                }
                (
                    first.parse::<u64>().ok()?,
                    second.parse::<u64>().ok()?,
                    sec_s,
                    frac_s,
                )
            } else if first.bytes().all(|b| b.is_ascii_digit())
                && (1..=3).contains(&second.len())
                && second.len() == 2
                && (1..=3).contains(&t_part.len())
                && t_part.bytes().all(|b| b.is_ascii_digit())
            {
                // Matches Python fallback: [mm:ss:cc]
                (0, first.parse::<u64>().ok()?, second, t_part)
            } else {
                return None;
            }
        }
    };

    if !(1..=3).contains(&mins.to_string().len())
        || sec_str.len() != 2
        || !sec_str.bytes().all(|b| b.is_ascii_digit())
    {
        return None;
    }
    if !frac_str.is_empty()
        && (!(1..=3).contains(&frac_str.len()) || !frac_str.bytes().all(|b| b.is_ascii_digit()))
    {
        return None;
    }
    let secs = sec_str.parse::<u64>().ok()?;
    let frac = if frac_str.is_empty() {
        0.0
    } else {
        let v = frac_str.parse::<f64>().ok()?;
        match frac_str.len() {
            1 => v * 0.1,
            2 => v * 0.01,
            _ => v * 0.001,
        }
    };
    let total = (hrs as f64) * 3600.0 + (mins as f64) * 60.0 + (secs as f64) + frac;
    Some((close + 1, total))
}

fn parse_offset_ms(line: &str) -> Option<i64> {
    let trimmed = line.trim();
    let inner = trimmed.strip_prefix('[')?.strip_suffix(']')?;
    let (k, v) = inner.split_once(':')?;
    if !k.trim().eq_ignore_ascii_case("offset") {
        return None;
    }
    v.trim().parse::<i64>().ok()
}

fn strip_inline_word_tags(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut i = 0;
    let bytes = s.as_bytes();
    while i < bytes.len() {
        if bytes[i] == b'<' {
            if let Some(rel_end) = s[i + 1..].find('>') {
                let candidate = &s[i + 1..i + 1 + rel_end];
                let bracketed = format!("[{candidate}]");
                if parse_time_tag_at(&bracketed, 0).is_some() {
                    i += 1 + rel_end + 1;
                    continue;
                }
            }
        }
        let ch = s[i..].chars().next().unwrap_or('\0');
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

pub fn parse_lrc(raw_text: &str) -> Vec<LyricLine> {
    if raw_text.is_empty() {
        return Vec::new();
    }
    let mut offset_ms: i64 = 0;
    let mut raw_entries: Vec<(f64, String)> = Vec::new();

    for raw_line in raw_text.lines() {
        let line = raw_line.trim();
        if line.is_empty() {
            continue;
        }
        if let Some(off) = parse_offset_ms(line) {
            offset_ms = off;
            continue;
        }

        let mut tags: Vec<f64> = Vec::new();
        let mut clean_buf = String::with_capacity(line.len());
        let mut idx = 0;
        while idx < line.len() {
            if line.as_bytes()[idx] == b'[' {
                if let Some((next_idx, t_sec)) = parse_time_tag_at(line, idx) {
                    tags.push(t_sec);
                    idx = next_idx;
                    continue;
                }
            }
            let ch = line[idx..].chars().next().unwrap_or('\0');
            clean_buf.push(ch);
            idx += ch.len_utf8();
        }

        if tags.is_empty() {
            continue;
        }
        let lyric_text = strip_inline_word_tags(clean_buf.trim()).trim().to_string();
        if lyric_text.is_empty() {
            continue;
        }
        for t in tags {
            raw_entries.push((t, lyric_text.clone()));
        }
    }

    let shift_sec = (offset_ms as f64) / 1000.0;
    let mut lines: Vec<LyricLine> = raw_entries
        .into_iter()
        .map(|(t_sec, text)| {
            let adjusted = (t_sec - shift_sec).max(0.0);
            let rounded = (adjusted * 1000.0).round() / 1000.0;
            LyricLine { t: rounded, text }
        })
        .collect();
    lines.sort_by(|a, b| a.t.total_cmp(&b.t));
    lines
}

fn percent_decode(raw: &str) -> String {
    let bytes = raw.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            let h1 = (bytes[i + 1] as char).to_digit(16);
            let h2 = (bytes[i + 2] as char).to_digit(16);
            if let (Some(a), Some(b)) = (h1, h2) {
                out.push(((a << 4) | b) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn try_local_sidecar(url_str: &str) -> Option<LyricsResult> {
    if !url_str.starts_with("file://") {
        return None;
    }
    let after_scheme = &url_str["file://".len()..];
    let raw_path_part = after_scheme
        .strip_prefix("localhost")
        .filter(|s| s.starts_with('/'))
        .unwrap_or(after_scheme);
    let path_only = raw_path_part
        .split(['?', '#'])
        .next()
        .unwrap_or(raw_path_part);
    let decoded = percent_decode(path_only);
    if decoded.is_empty() || decoded.contains('\0') {
        return None;
    }
    let norm = normalize_lexical(Path::new(&decoded));
    let norm_s = norm.to_string_lossy();
    let stem = if let Some(dot_idx) = norm.file_name().and_then(|n| n.to_str()).and_then(|n| {
        let p = n.rfind('.')?;
        (p > 0).then_some(p)
    }) {
        let dir = norm.parent().unwrap_or_else(|| Path::new(""));
        let fname = norm.file_name().unwrap().to_string_lossy();
        dir.join(&fname[..dot_idx]).to_string_lossy().into_owned()
    } else {
        norm_s.into_owned()
    };

    for ext in [".lrc", ".LRC", ".txt"] {
        let cand_path = format!("{stem}{ext}");
        let cand = Path::new(&cand_path);
        let Ok(meta) = fs::metadata(cand) else {
            continue;
        };
        if !meta.is_file() || meta.len() > MAX_SIDECAR_BYTES {
            continue;
        }
        let Ok(raw_bytes) = fs::read(cand) else {
            continue;
        };
        let content = String::from_utf8_lossy(&raw_bytes);
        if ext.eq_ignore_ascii_case(".lrc") {
            let parsed = parse_lrc(&content);
            if !parsed.is_empty() {
                let plain = parsed
                    .iter()
                    .map(|l| l.text.as_str())
                    .collect::<Vec<_>>()
                    .join("\n");
                return Some(LyricsResult {
                    found: true,
                    synced: true,
                    source: "local",
                    lines: parsed,
                    plain,
                });
            }
        }
        let plain_clean = content.trim().to_string();
        if !plain_clean.is_empty() {
            return Some(LyricsResult {
                found: true,
                synced: false,
                source: "local",
                lines: Vec::new(),
                plain: plain_clean,
            });
        }
    }
    None
}

fn normalize_key_part(val: &str) -> String {
    val.split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase()
}

fn is_noise_suffix_tag(inner_raw: &str) -> bool {
    let lower = inner_raw
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_ascii_lowercase();
    if matches!(
        lower.as_str(),
        "official music video"
            | "official lyric video"
            | "official visualizer"
            | "official video"
            | "official audio"
            | "music video"
            | "lyric video"
            | "lyrics"
            | "lyric"
            | "audio"
            | "video"
            | "visualizer"
            | "hd"
            | "4k"
            | "explicit"
            | "clean"
            | "remastered"
    ) {
        return true;
    }
    if let Some(rest) = lower.strip_prefix("remastered ") {
        return rest.len() == 4 && rest.bytes().all(|b| b.is_ascii_digit());
    }
    false
}

pub fn clean_title_for_search(title: &str) -> String {
    let mut cleaned = title.trim().to_string();
    for _ in 0..3 {
        let trimmed = cleaned.trim_end();
        let (open_ch, close_ch) = if trimmed.ends_with(')') {
            ('(', ')')
        } else if trimmed.ends_with(']') {
            ('[', ']')
        } else {
            break;
        };
        let without_close = &trimmed[..trimmed.len() - close_ch.len_utf8()];
        let Some(open_idx) = without_close.rfind(open_ch) else {
            break;
        };
        let inner = &without_close[open_idx + open_ch.len_utf8()..];
        if !is_noise_suffix_tag(inner) {
            break;
        }
        let next = without_close[..open_idx].trim().to_string();
        if next.is_empty() || next == cleaned {
            break;
        }
        cleaned = next;
    }
    cleaned
}

fn url_encode_component(val: &str) -> String {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let mut out = String::with_capacity(val.len());
    for &b in val.as_bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else if b == b' ' {
            out.push('+');
        } else {
            out.push('%');
            out.push(HEX[(b >> 4) as usize] as char);
            out.push(HEX[(b & 0x0F) as usize] as char);
        }
    }
    out
}

fn encode_query(params: &[(&str, &str)]) -> String {
    params
        .iter()
        .map(|(k, v)| format!("{}={}", url_encode_component(k), url_encode_component(v)))
        .collect::<Vec<_>>()
        .join("&")
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
enum HttpErr {
    ClientMiss,
    Transient,
}

fn curl_get_json(url: &str) -> Result<JsonVal, HttpErr> {
    let out = Command::new("curl")
        .args([
            "-sS",
            "--max-time",
            "4",
            "-w",
            "\n%{http_code}",
            "-H",
            "User-Agent: Aurora-Shell/2.1 (https://github.com)",
            "-H",
            "Accept: application/json",
            url,
        ])
        .output()
        .map_err(|_| HttpErr::Transient)?;
    if !out.status.success() {
        return Err(HttpErr::Transient);
    }
    let text = String::from_utf8_lossy(&out.stdout);
    let trimmed_end = text.trim_end_matches(['\r', '\n']);
    let Some((body, code_str)) = trimmed_end.rsplit_once('\n') else {
        return Err(HttpErr::Transient);
    };
    let code = code_str.trim().parse::<u16>().unwrap_or(0);
    if !(200..300).contains(&code) {
        return if code == 400 || code == 404 {
            Err(HttpErr::ClientMiss)
        } else {
            Err(HttpErr::Transient)
        };
    }
    json::parse(body).map_err(|_| HttpErr::Transient)
}

fn extract_lrclib_entry(entry: &JsonVal) -> Option<LyricsResult> {
    if !matches!(entry, JsonVal::Obj(_)) || entry.get_bool("instrumental").unwrap_or(false) {
        return None;
    }
    let synced_raw = entry.get_str("syncedLyrics").unwrap_or("");
    let plain_raw = entry
        .get_str("plainLyrics")
        .unwrap_or("")
        .trim()
        .to_string();
    let parsed = parse_lrc(synced_raw);
    if !parsed.is_empty() {
        let plain = if plain_raw.is_empty() {
            parsed
                .iter()
                .map(|l| l.text.as_str())
                .collect::<Vec<_>>()
                .join("\n")
        } else {
            plain_raw
        };
        return Some(LyricsResult {
            found: true,
            synced: true,
            source: "lrclib",
            lines: parsed,
            plain,
        });
    }
    if !plain_raw.is_empty() {
        return Some(LyricsResult {
            found: true,
            synced: false,
            source: "lrclib",
            lines: Vec::new(),
            plain: plain_raw,
        });
    }
    None
}

fn score_lrclib_hit(entry: &JsonVal, duration: f64) -> (u8, f64) {
    if !matches!(entry, JsonVal::Obj(_)) || entry.get_bool("instrumental").unwrap_or(false) {
        return (0, -999_999.0);
    }
    let has_synced = entry.get_str("syncedLyrics").is_some_and(|s| !s.is_empty());
    let has_plain = entry
        .get_str("plainLyrics")
        .is_some_and(|s| !s.trim().is_empty());
    let tier = if has_synced {
        2
    } else if has_plain {
        1
    } else {
        return (0, -999_999.0);
    };
    if duration > 5.0 {
        if let Some(dur) = entry.get_f64("duration") {
            return (tier, -(dur - duration).abs());
        }
    }
    (tier, 0.0)
}

pub fn pick_best_lrclib_hit(results: &[JsonVal], duration: f64) -> Option<&JsonVal> {
    let mut best: Option<&JsonVal> = None;
    let mut best_score = (0u8, -999_999.0f64);
    for entry in results {
        let sc = score_lrclib_hit(entry, duration);
        if sc.0 == 0 {
            continue;
        }
        if best.is_none() || sc.0 > best_score.0 || (sc.0 == best_score.0 && sc.1 > best_score.1) {
            best = Some(entry);
            best_score = sc;
        }
    }
    best
}

fn query_lrclib(
    title: &str,
    artist: &str,
    album: &str,
    duration: f64,
) -> (Option<LyricsResult>, bool) {
    let mut transient_err = false;
    let dur_str = if duration > 5.0 {
        Some((duration.round() as i64).to_string())
    } else {
        None
    };

    if !artist.is_empty() {
        let mut params: Vec<(&str, &str)> = vec![("track_name", title), ("artist_name", artist)];
        if !album.is_empty() {
            params.push(("album_name", album));
        }
        if let Some(d) = dur_str.as_deref() {
            params.push(("duration", d));
        }
        let get_url = format!("https://lrclib.net/api/get?{}", encode_query(&params));
        match curl_get_json(&get_url) {
            Ok(item) => {
                if let Some(res) = extract_lrclib_entry(&item) {
                    return (Some(res), false);
                }
            }
            Err(HttpErr::ClientMiss) => {}
            Err(HttpErr::Transient) => transient_err = true,
        }
    }

    let search_title = clean_title_for_search(title);
    let mut search_params: Vec<(&str, &str)> = vec![("track_name", search_title.as_str())];
    if !artist.is_empty() {
        search_params.push(("artist_name", artist));
    }
    let search_url = format!(
        "https://lrclib.net/api/search?{}",
        encode_query(&search_params)
    );
    let results = match curl_get_json(&search_url) {
        Ok(v) => v,
        Err(HttpErr::ClientMiss) => return (None, transient_err),
        Err(HttpErr::Transient) => return (None, true),
    };
    let Some(arr) = results.as_arr() else {
        return (None, transient_err);
    };
    let Some(best) = pick_best_lrclib_hit(arr, duration) else {
        return (None, false);
    };
    (extract_lrclib_entry(best), false)
}

struct CliArgs {
    title: String,
    artist: String,
    album: String,
    duration: f64,
    url: String,
    offline: bool,
}

fn parse_cli_args(argv: &[String]) -> CliArgs {
    let mut out = CliArgs {
        title: String::new(),
        artist: String::new(),
        album: String::new(),
        duration: 0.0,
        url: String::new(),
        offline: false,
    };
    let mut i = 0;
    while i < argv.len() {
        let tok = argv[i].as_str();
        if tok == "--" {
            break;
        }
        if tok == "--offline" {
            out.offline = true;
            i += 1;
        } else if tok == "--title" && i + 1 < argv.len() {
            out.title = argv[i + 1].clone();
            i += 2;
        } else if let Some(v) = tok.strip_prefix("--title=") {
            out.title = v.to_string();
            i += 1;
        } else if tok == "--artist" && i + 1 < argv.len() {
            out.artist = argv[i + 1].clone();
            i += 2;
        } else if let Some(v) = tok.strip_prefix("--artist=") {
            out.artist = v.to_string();
            i += 1;
        } else if tok == "--album" && i + 1 < argv.len() {
            out.album = argv[i + 1].clone();
            i += 2;
        } else if let Some(v) = tok.strip_prefix("--album=") {
            out.album = v.to_string();
            i += 1;
        } else if tok == "--duration" && i + 1 < argv.len() {
            out.duration = argv[i + 1].parse::<f64>().unwrap_or(0.0);
            i += 2;
        } else if let Some(v) = tok.strip_prefix("--duration=") {
            out.duration = v.parse::<f64>().unwrap_or(0.0);
            i += 1;
        } else if tok == "--url" && i + 1 < argv.len() {
            out.url = argv[i + 1].clone();
            i += 2;
        } else if let Some(v) = tok.strip_prefix("--url=") {
            out.url = v.to_string();
            i += 1;
        } else {
            i += 1;
        }
    }
    out
}

pub fn cmd_lyrics(args: &[String]) -> Result<(), String> {
    let parsed = parse_cli_args(args);
    let title = parsed.title.trim().to_string();
    let artist = parsed.artist.trim().to_string();
    let album = parsed.album.trim().to_string();

    if title.is_empty() {
        println!("{}", LyricsResult::empty("none").to_json(None));
        return Ok(());
    }

    if let Some(local) = try_local_sidecar(&parsed.url) {
        println!("{}", local.to_json(None));
        return Ok(());
    }

    let cache_dir = cache_dir().join("quickshell").join("lyrics");
    let cache_key = format!(
        "{}|{}",
        normalize_key_part(&artist),
        normalize_key_part(&title)
    );
    let digest = sha256_hex(cache_key.as_bytes());
    let cache_path = cache_dir.join(format!("{digest}.json"));

    let now_secs = now_unix_secs() as f64;
    if let Ok(raw_cache) = fs::read_to_string(&cache_path) {
        if let Ok(cv) = json::parse(&raw_cache) {
            let ts = cv.get_f64("_ts").unwrap_or(0.0);
            let found = cv.get_bool("found").unwrap_or(false);
            let transient = cv.get_bool("_transient").unwrap_or(false);
            let ttl = if found {
                HIT_TTL_SECS
            } else if transient {
                TRANSIENT_TTL_SECS
            } else {
                MISS_TTL_SECS
            };
            if (now_secs - ts) < ttl && (found || !parsed.offline) {
                let cached_lines: Vec<LyricLine> = cv
                    .get("lines")
                    .and_then(JsonVal::as_arr)
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|item| {
                                let t = item.get_f64("t")?;
                                let text = item.get_str("text")?.to_string();
                                Some(LyricLine { t, text })
                            })
                            .collect()
                    })
                    .unwrap_or_default();
                let res = LyricsResult {
                    found,
                    synced: cv.get_bool("synced").unwrap_or(false),
                    source: if found { "cache" } else { "none" },
                    lines: cached_lines,
                    plain: cv.get_str("plain").unwrap_or("").to_string(),
                };
                println!("{}", res.to_json(None));
                return Ok(());
            }
        }
    }

    if parsed.offline {
        println!("{}", LyricsResult::empty("none").to_json(None));
        return Ok(());
    }

    let (fetched, transient_err) = query_lrclib(&title, &artist, &album, parsed.duration);
    let result = fetched.unwrap_or_else(|| LyricsResult::empty("none"));

    let mut cache_str = result.to_json(Some((
        now_secs,
        &title,
        &artist,
        transient_err && !result.found,
    )));
    cache_str.push('\n');
    let _ = atomic_write(&cache_path, cache_str.as_bytes(), 0o600);

    println!("{}", result.to_json(None));
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::UNIX_EPOCH;

    #[test]
    fn nist_sha256_vector_matches() {
        assert_eq!(
            sha256_hex(b"abc"),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }

    #[test]
    fn parses_lrc_multi_tag_offset_and_inline_words() {
        let raw = "\
[ar:Tester]
[offset:500]
[00:12.50][00:45.00]Chorus <00:12.80>line
[00:05.25]Intro line
";
        let lines = parse_lrc(raw);
        assert_eq!(lines.len(), 3);
        assert_eq!(lines[0].t, 4.75);
        assert_eq!(lines[0].text, "Intro line");
        assert_eq!(lines[1].t, 12.0);
        assert_eq!(lines[1].text, "Chorus line");
        assert_eq!(lines[2].t, 44.5);
        assert_eq!(lines[2].text, "Chorus line");
    }

    #[test]
    fn cleans_search_titles_and_reads_local_sidecar() {
        assert_eq!(
            clean_title_for_search("Track Name (Official Music Video) [HD]"),
            "Track Name"
        );
        assert_eq!(
            clean_title_for_search("Classic Song [Remastered 2024]"),
            "Classic Song"
        );

        let ts = std::time::SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let dir = std::env::temp_dir().join(format!("aurora_lyrics_test_{ts}"));
        fs::create_dir_all(&dir).expect("mkdir");
        let audio = dir.join("my song.flac");
        let lrc = dir.join("my song.lrc");
        fs::write(&lrc, "[00:01.20]Hello world\n").expect("write lrc");
        let url = format!(
            "file://{}",
            crate::util::percent_encode_path(&audio.to_string_lossy())
        );
        let sidecar = try_local_sidecar(&url).expect("sidecar");
        assert!(sidecar.found);
        assert!(sidecar.synced);
        assert_eq!(sidecar.source, "local");
        assert_eq!(sidecar.lines.len(), 1);
        assert_eq!(sidecar.lines[0].text, "Hello world");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn scores_and_selects_best_lrclib_hit() {
        let arr = json::parse(
            r#"[
                {"instrumental": false, "plainLyrics": "Plain", "duration": 200},
                {"instrumental": true, "syncedLyrics": "[00:01.00]Skip", "duration": 200},
                {"instrumental": false, "syncedLyrics": "[00:01.00]Far", "duration": 250},
                {"instrumental": false, "syncedLyrics": "[00:01.00]Near", "duration": 202}
            ]"#,
        )
        .unwrap();
        let best = pick_best_lrclib_hit(arr.as_arr().unwrap(), 200.0).unwrap();
        assert_eq!(best.get_str("syncedLyrics"), Some("[00:01.00]Near"));
    }
}
