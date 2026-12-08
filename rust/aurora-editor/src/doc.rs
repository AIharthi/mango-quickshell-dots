use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::UNIX_EPOCH;

use crate::json::{self, JsonOut};
use crate::markdown::{export_plain_text, export_rtf, export_standalone_html};
use crate::pdf::render_pdf;
use crate::util::{atomic_write, display_path, editor_data_dir, expand_path, now_unix_secs, which};

#[derive(Clone)]
struct RecentEntry {
    path: String,
    name: String,
    opened_unix: i64,
}

fn recent_file_path() -> PathBuf {
    editor_data_dir().join("recent.json")
}

fn load_recent() -> Vec<RecentEntry> {
    let Ok(raw) = fs::read_to_string(recent_file_path()) else {
        return Vec::new();
    };
    let Ok(val) = json::parse(&raw) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    if let Some(arr) = val.get("recent").and_then(|v| v.as_arr()) {
        for it in arr {
            let Some(p) = it.get_str("path") else {
                continue;
            };
            let p_str = p.trim().to_string();
            if p_str.is_empty() || !Path::new(&p_str).is_file() {
                continue;
            }
            let name = it.get_str("name").map(str::to_string).unwrap_or_else(|| {
                Path::new(&p_str)
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("Document")
                    .to_string()
            });
            let opened = it.get_u64("openedUnix").unwrap_or(0) as i64;
            out.push(RecentEntry {
                path: p_str,
                name,
                opened_unix: opened,
            });
        }
    }
    out
}

fn record_recent(abs_path: &Path) {
    let abs_str = abs_path.to_string_lossy().into_owned();
    let name = abs_path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("Document")
        .to_string();
    let mut entries = load_recent();
    entries.retain(|e| e.path != abs_str);
    entries.insert(
        0,
        RecentEntry {
            path: abs_str,
            name,
            opened_unix: now_unix_secs(),
        },
    );
    if entries.len() > 20 {
        entries.truncate(20);
    }
    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.key("recent");
    o.arr_start();
    for e in &entries {
        o.obj_start();
        o.kv_str("path", &e.path);
        o.kv_str("name", &e.name);
        o.kv_i64("openedUnix", e.opened_unix);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    let mut s = o.finish();
    s.push('\n');
    let _ = atomic_write(&recent_file_path(), s.as_bytes(), 0o600);
}

pub fn recent_list_json() -> String {
    let entries = load_recent();
    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.key("recent");
    o.arr_start();
    for e in &entries {
        o.obj_start();
        o.kv_str("path", &e.path);
        o.kv_str("displayPath", &display_path(Path::new(&e.path)));
        o.kv_str("name", &e.name);
        o.kv_i64("openedUnix", e.opened_unix);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}

pub fn open_file_json(raw_path: &str) -> Result<String, String> {
    let abs = expand_path(raw_path);
    if !abs.is_file() {
        return Err(format!("File not found: {}", abs.display()));
    }
    let meta = fs::metadata(&abs).map_err(|e| format!("Failed reading file metadata: {e}"))?;
    if meta.len() > 5 * 1024 * 1024 {
        return Err("File is larger than 5 MB limit".to_string());
    }
    let bytes = fs::read(&abs).map_err(|e| format!("Failed reading file: {e}"))?;
    let content = String::from_utf8(bytes)
        .map_err(|_| "Binary or non-UTF8 file cannot be opened as text".to_string())?;
    record_recent(&abs);
    let name = abs
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("Document");
    let mut o = JsonOut::with_capacity(content.len() + 256);
    o.obj_start();
    o.kv_str("path", &abs.to_string_lossy());
    o.kv_str("displayPath", &display_path(&abs));
    o.kv_str("name", name);
    o.kv_u64("size", meta.len());
    o.kv_str("content", &content);
    o.obj_end();
    Ok(o.finish())
}

pub fn save_file_json(raw_path: &str, content: &str) -> Result<String, String> {
    let trimmed = raw_path.trim();
    if trimmed.is_empty() {
        return Err("Target path cannot be empty".to_string());
    }
    let abs = expand_path(trimmed);
    atomic_write(&abs, content.as_bytes(), 0o644)?;
    record_recent(&abs);
    let name = abs
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("Document");
    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_str("path", &abs.to_string_lossy());
    o.kv_str("displayPath", &display_path(&abs));
    o.kv_str("name", name);
    o.kv_u64("bytes", content.len() as u64);
    o.obj_end();
    Ok(o.finish())
}

pub fn list_dir_json(raw_dir: &str) -> Result<String, String> {
    let dir = expand_path(if raw_dir.trim().is_empty() {
        "~/Documents"
    } else {
        raw_dir
    });
    let target = if dir.is_dir() { dir } else { expand_path("~") };
    let rd = fs::read_dir(&target).map_err(|e| format!("Cannot read {}: {e}", target.display()))?;
    let mut dirs = Vec::new();
    let mut files = Vec::new();
    for ent in rd.flatten() {
        let name = ent.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let p = ent.path();
        let Ok(meta) = ent.metadata() else {
            continue;
        };
        if meta.is_dir() {
            dirs.push((name, p.to_string_lossy().into_owned()));
        } else if meta.is_file() {
            let ext = p
                .extension()
                .and_then(|s| s.to_str())
                .unwrap_or("")
                .to_ascii_lowercase();
            let text_ok = matches!(
                ext.as_str(),
                "" | "md"
                    | "markdown"
                    | "txt"
                    | "tex"
                    | "rst"
                    | "org"
                    | "csv"
                    | "json"
                    | "toml"
                    | "yaml"
                    | "yml"
                    | "rs"
                    | "py"
                    | "js"
                    | "ts"
                    | "sh"
                    | "conf"
                    | "log"
            );
            if text_ok {
                files.push((name, p.to_string_lossy().into_owned(), meta.len()));
            }
        }
    }
    dirs.sort_by_key(|a| a.0.to_lowercase());
    files.sort_by_key(|a| a.0.to_lowercase());

    let parent = target
        .parent()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default();

    let mut o = JsonOut::with_capacity(2048);
    o.obj_start();
    o.kv_str("path", &target.to_string_lossy());
    o.kv_str("displayPath", &display_path(&target));
    o.kv_str("parent", &parent);
    o.key("entries");
    o.arr_start();
    for (name, p) in dirs {
        o.obj_start();
        o.kv_str("name", &name);
        o.kv_str("path", &p);
        o.kv_bool("isDir", true);
        o.kv_u64("size", 0);
        o.obj_end();
    }
    for (name, p, sz) in files {
        o.obj_start();
        o.kv_str("name", &name);
        o.kv_str("path", &p);
        o.kv_bool("isDir", false);
        o.kv_u64("size", sz);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    Ok(o.finish())
}

pub fn export_document(
    format: &str,
    content: &str,
    title: &str,
    out_path_raw: &str,
    preset: &str,
) -> Result<String, String> {
    let trimmed = out_path_raw.trim();
    if trimmed.is_empty() {
        return Err("Target export path cannot be empty".to_string());
    }
    let abs = expand_path(trimmed);
    let fmt = format.trim().to_ascii_lowercase();
    let bytes: Vec<u8> = match fmt.as_str() {
        "pdf" => render_pdf(content, preset),
        "rtf" => export_rtf(content, preset).into_bytes(),
        "html" | "htm" => export_standalone_html(content, title, preset).into_bytes(),
        "txt" | "text" => export_plain_text(content).into_bytes(),
        other => return Err(format!("Unsupported export format '{other}'")),
    };
    let size = bytes.len() as u64;
    atomic_write(&abs, &bytes, 0o644)?;
    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_str("format", &fmt);
    o.kv_str("path", &abs.to_string_lossy());
    o.kv_str("displayPath", &display_path(&abs));
    o.kv_u64("bytes", size);
    o.obj_end();
    Ok(o.finish())
}

pub fn autosave_write(
    draft_id: &str,
    title: &str,
    path: &str,
    content: &str,
) -> Result<String, String> {
    let clean_id: String = draft_id
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
        .take(48)
        .collect();
    if clean_id.is_empty() {
        return Err("Invalid draft id".to_string());
    }
    let dir = editor_data_dir().join("autosave");
    let dst = dir.join(format!("{clean_id}.json"));
    let mut o = JsonOut::with_capacity(content.len() + 128);
    o.obj_start();
    o.kv_str("id", &clean_id);
    o.kv_str("title", title);
    o.kv_str("path", path);
    o.kv_i64("savedUnix", now_unix_secs());
    o.kv_str("content", content);
    o.obj_end();
    let raw = o.finish();
    atomic_write(&dst, raw.as_bytes(), 0o600)?;
    Ok("{\"saved\":true}".to_string())
}

pub fn autosave_list_json() -> String {
    let dir = editor_data_dir().join("autosave");
    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.key("drafts");
    o.arr_start();
    if let Ok(rd) = fs::read_dir(&dir) {
        let mut items: Vec<(i64, String, String, String, String)> = Vec::new();
        for ent in rd.flatten() {
            let p = ent.path();
            if p.extension().and_then(|s| s.to_str()) != Some("json") {
                continue;
            }
            let Ok(raw) = fs::read_to_string(&p) else {
                continue;
            };
            let Ok(val) = json::parse(&raw) else {
                continue;
            };
            let id = val.get_str("id").unwrap_or("").to_string();
            let title = val.get_str("title").unwrap_or("Draft").to_string();
            let path = val.get_str("path").unwrap_or("").to_string();
            let content = val.get_str("content").unwrap_or("").to_string();
            let mtime = ent
                .metadata()
                .ok()
                .and_then(|m| m.modified().ok())
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0);
            if !id.is_empty() && !content.trim().is_empty() {
                items.push((mtime, id, title, path, content));
            }
        }
        items.sort_by_key(|a| std::cmp::Reverse(a.0));
        for (ts, id, title, path, content) in items.into_iter().take(10) {
            o.obj_start();
            o.kv_str("id", &id);
            o.kv_str("title", &title);
            o.kv_str("path", &path);
            o.kv_i64("savedUnix", ts);
            o.kv_str("content", &content);
            o.obj_end();
        }
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}

pub fn spellcheck_json(text: &str) -> String {
    let bin = which("hunspell").or_else(|| which("aspell"));
    let Some(checker) = bin else {
        return "{\"available\":false,\"misspelled\":[]}".to_string();
    };
    let is_hunspell = checker
        .file_name()
        .and_then(|s| s.to_str())
        .is_some_and(|n| n.contains("hunspell"));
    let args = if is_hunspell {
        vec!["-a"]
    } else {
        vec!["pipe"]
    };
    let Ok(mut child) = Command::new(&checker)
        .args(&args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    else {
        return "{\"available\":false,\"misspelled\":[]}".to_string();
    };

    if let Some(mut stdin) = child.stdin.take() {
        for line in text.lines().take(2000) {
            let clean = line.trim_start_matches('!');
            let _ = writeln!(stdin, "^{clean}");
        }
    }
    let Ok(out) = child.wait_with_output() else {
        return "{\"available\":false,\"misspelled\":[]}".to_string();
    };
    let stdout = String::from_utf8_lossy(&out.stdout);
    let mut issues: Vec<(String, Vec<String>)> = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for line in stdout.lines() {
        if let Some(rest) = line.strip_prefix("& ") {
            if let Some((head, suggs_raw)) = rest.split_once(": ") {
                let word = head.split_whitespace().next().unwrap_or("").to_string();
                if !word.is_empty() && seen.insert(word.clone()) {
                    let suggs: Vec<String> = suggs_raw
                        .split(',')
                        .map(|s| s.trim().to_string())
                        .filter(|s| !s.is_empty())
                        .take(5)
                        .collect();
                    issues.push((word, suggs));
                }
            }
        } else if let Some(rest) = line.strip_prefix("# ") {
            let word = rest.split_whitespace().next().unwrap_or("").to_string();
            if !word.is_empty() && seen.insert(word.clone()) {
                issues.push((word, Vec::new()));
            }
        }
        if issues.len() >= 100 {
            break;
        }
    }
    let mut o = JsonOut::with_capacity(512);
    o.obj_start();
    o.kv_bool("available", true);
    o.key("misspelled");
    o.arr_start();
    for (w, sgs) in issues {
        o.obj_start();
        o.kv_str("word", &w);
        o.key("suggestions");
        o.arr_start();
        for s in sgs {
            o.str(&s);
        }
        o.arr_end();
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}
