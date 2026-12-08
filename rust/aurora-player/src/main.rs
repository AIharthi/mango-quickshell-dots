#![forbid(unsafe_code)]

mod json;
mod library;
mod media_ops;
mod probe;
mod subtitles;
mod util;

use std::env;
use std::fs;
use std::io::{self, BufRead, Write};
use std::path::Path;
use std::process::Command;

use json::{JsonOut, JsonVal};
use library::{
    bookmark_add, bookmark_remove, bookmarks_list_json, history_clear, history_json,
    playlist_for_file_json, resume_save, scan_folder_json,
};
use media_ops::{capture_frame, open_external_mpv};
use probe::{probe_media, probe_to_json};
use subtitles::{cues_to_json, load_subtitles};
use util::{expand_path, which};

const VERSION: &str = env!("CARGO_PKG_VERSION");

fn format_ok(id: u64, data_json: &str) -> String {
    let mut o = JsonOut::with_capacity(data_json.len() + 32);
    o.obj_start();
    o.kv_u64("id", id);
    o.kv_bool("ok", true);
    o.obj_end();
    let mut s = o.finish();
    s.pop(); // remove closing '}'
    if s.len() > 1 {
        s.push(',');
    }
    s.push_str("\"data\":");
    s.push_str(data_json);
    s.push('}');
    s
}

fn emit_ok(id: u64, data_json: &str) {
    println!("{}", format_ok(id, data_json));
    let _ = io::stdout().flush();
}

fn emit_err(id: u64, msg: &str) {
    let mut o = JsonOut::with_capacity(128);
    o.obj_start();
    o.kv_u64("id", id);
    o.kv_bool("ok", false);
    o.kv_str("error", msg);
    o.obj_end();
    println!("{}", o.finish());
    let _ = io::stdout().flush();
}

fn handle_request(val: &JsonVal) -> Result<String, String> {
    let op = val.get_str("op").ok_or("Missing op")?;
    match op {
        "ping" => Ok("{\"pong\":true}".to_string()),
        "probe" => {
            let p = expand_path(val.get_str("path").unwrap_or(""));
            let info = probe_media(&p)?;
            Ok(probe_to_json(&info))
        }
        "subtitles" => {
            let vp_raw = val.get_str("path").unwrap_or("");
            let vp = (!vp_raw.trim().is_empty()).then(|| expand_path(vp_raw));
            let sc_raw = val.get_str("sidecarPath").unwrap_or("");
            let sc = (!sc_raw.trim().is_empty()).then(|| expand_path(sc_raw));
            let stream_idx = val.get_i64("streamIndex").unwrap_or(-1);
            let (cues, src) = load_subtitles(vp.as_deref(), sc.as_deref(), stream_idx)?;
            Ok(cues_to_json(&cues, &src))
        }
        "scan_folder" => {
            let p = expand_path(val.get_str("path").unwrap_or(""));
            scan_folder_json(&p)
        }
        "playlist" => {
            let p = expand_path(val.get_str("path").unwrap_or(""));
            playlist_for_file_json(&p)
        }
        "resume_save" => {
            let p = val.get_str("path").unwrap_or("").trim();
            if p.is_empty() {
                return Err("Missing media path".to_string());
            }
            let pos = val.get_u64("positionMs").unwrap_or(0);
            let dur = val.get_u64("durationMs").unwrap_or(0);
            let title = val.get_str("title").unwrap_or("");
            resume_save(p, pos, dur, title)?;
            Ok("{\"saved\":true}".to_string())
        }
        "history" => Ok(history_json()),
        "history_clear" => {
            history_clear()?;
            Ok("{\"cleared\":true}".to_string())
        }
        "bookmarks_list" => {
            let p = val.get_str("path").unwrap_or("");
            Ok(bookmarks_list_json(p))
        }
        "bookmark_add" => {
            let p = val.get_str("path").unwrap_or("").trim();
            if p.is_empty() {
                return Err("Missing media path".to_string());
            }
            let pos = val.get_u64("positionMs").unwrap_or(0);
            let label = val.get_str("label").unwrap_or("");
            bookmark_add(p, pos, label)
        }
        "bookmark_remove" => {
            let id = val.get_str("id").unwrap_or("").trim();
            if id.is_empty() {
                return Err("Missing bookmark id".to_string());
            }
            bookmark_remove(id)?;
            Ok("{\"removed\":true}".to_string())
        }
        "capture_frame" => {
            let p = expand_path(val.get_str("path").unwrap_or(""));
            let pos = val.get_u64("positionMs").unwrap_or(0);
            let copy = val.get_bool("copyClipboard").unwrap_or(false);
            capture_frame(&p, pos, copy)
        }
        "open_mpv" => {
            let p = expand_path(val.get_str("path").unwrap_or(""));
            let pos = val.get_u64("positionMs").unwrap_or(0);
            open_external_mpv(&p, pos)?;
            Ok("{\"launched\":true}".to_string())
        }
        _ => Err(format!("Unknown op: {op}")),
    }
}

fn serve_loop() {
    let mut ready = JsonOut::with_capacity(64);
    ready.obj_start();
    ready.kv_str("event", "ready");
    ready.kv_str("version", VERSION);
    ready.obj_end();
    println!("{}", ready.finish());
    let _ = io::stdout().flush();

    let stdin = io::stdin();
    for line in stdin.lock().lines() {
        let Ok(raw) = line else {
            break;
        };
        let t = raw.trim();
        if t.is_empty() {
            continue;
        }
        let Ok(val) = json::parse(t) else {
            emit_err(0, "Invalid request JSON");
            continue;
        };
        let id = val.get_u64("id").unwrap_or(0);
        match handle_request(&val) {
            Ok(data) => emit_ok(id, &data),
            Err(err) => emit_err(id, &err),
        }
    }
}

fn open_in_quickshell(target_arg: &str) -> Result<(), String> {
    let resolved = if target_arg.trim().is_empty() {
        String::new()
    } else {
        let p = expand_path(target_arg);
        fs::canonicalize(&p)
            .unwrap_or(p)
            .to_string_lossy()
            .into_owned()
    };

    if let Some(qs) = which("qs") {
        let status = Command::new(qs)
            .args(["ipc", "call", "island", "openPlayer", &resolved])
            .status();
        if status.map(|s| s.success()).unwrap_or(false) {
            return Ok(());
        }
    }
    if !resolved.is_empty() {
        if let Ok(()) = open_external_mpv(Path::new(&resolved), 0) {
            return Ok(());
        }
    }
    Err(
        "Quickshell IPC unavailable (is Aurora Shell running?) and mpv fallback failed."
            .to_string(),
    )
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("serve") => serve_loop(),
        Some("version") | Some("--version") | Some("-V") => {
            let mut o = JsonOut::with_capacity(64);
            o.obj_start();
            o.kv_bool("ok", true);
            o.kv_str("name", "aurora-player");
            o.kv_str("version", VERSION);
            o.obj_end();
            println!("{}", o.finish());
        }
        Some("probe") => {
            let Some(raw) = args.get(1) else {
                eprintln!("Usage: aurora-player probe <file>");
                std::process::exit(1);
            };
            match probe_media(&expand_path(raw)) {
                Ok(info) => println!("{}", probe_to_json(&info)),
                Err(e) => {
                    eprintln!("aurora-player: {e}");
                    std::process::exit(1);
                }
            }
        }
        Some("subtitles") => {
            let Some(raw) = args.get(1) else {
                eprintln!("Usage: aurora-player subtitles <file> [streamIndex]");
                std::process::exit(1);
            };
            let idx = args
                .get(2)
                .and_then(|s| s.parse::<i64>().ok())
                .unwrap_or(-1);
            let p = expand_path(raw);
            match load_subtitles(Some(&p), None, idx) {
                Ok((cues, src)) => println!("{}", cues_to_json(&cues, &src)),
                Err(e) => {
                    eprintln!("aurora-player: {e}");
                    std::process::exit(1);
                }
            }
        }
        Some("--help") | Some("-h") | Some("help") => {
            println!("aurora-player {VERSION} - Aurora Video Player backend");
            println!("Usage:");
            println!("  aurora-player [file]           Open Aurora Video Player (or play file)");
            println!("  aurora-player serve            Run NDJSON IPC loop on stdin/stdout");
            println!("  aurora-player probe <file>     Inspect video metadata & tracks as JSON");
            println!("  aurora-player subtitles <file> [idx]  Extract SRT/VTT cues as JSON");
            println!("  aurora-player version          Print version JSON");
        }
        Some(path_arg) => {
            if let Err(e) = open_in_quickshell(path_arg) {
                eprintln!("aurora-player: {e}");
                std::process::exit(1);
            }
        }
        None => {
            if let Err(e) = open_in_quickshell("") {
                eprintln!("aurora-player: {e}");
                std::process::exit(1);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn format_ok_produces_valid_json() {
        let raw = format_ok(7, "{\"pong\":true}");
        let parsed = json::parse(&raw).expect("valid reply JSON");
        assert_eq!(parsed.get_u64("id"), Some(7));
        assert_eq!(parsed.get_bool("ok"), Some(true));
        assert_eq!(
            parsed.get("data").and_then(|d| d.get_bool("pong")),
            Some(true)
        );
    }
}
