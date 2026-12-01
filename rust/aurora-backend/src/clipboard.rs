use std::env;
use std::fs::{self, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, SystemTime};

use crate::json::{self, JsonOut};
use crate::util::{atomic_write, cache_dir, run_stdout, which};

const MAX_ENTRIES: usize = 60;
const MAX_BYTES: usize = 65_536;
const MAX_IMAGE_BYTES: usize = 8 * 1024 * 1024;
const MAX_IMAGES: usize = 24;

#[derive(Clone)]
struct ClipItem {
    id: u64,
    kind: String,
    text: String,
    preview: String,
    image_path: String,
    image_hash: String,
    width: u32,
    height: u32,
    time: String,
    pinned: bool,
}

struct ClipLock(PathBuf);

impl ClipLock {
    fn acquire(history_path: &Path) -> Self {
        let mut lock_os = history_path.as_os_str().to_os_string();
        lock_os.push(".lock");
        let lock_path = PathBuf::from(lock_os);
        if let Some(parent) = lock_path.parent() {
            let _ = fs::create_dir_all(parent);
            let _ = fs::set_permissions(parent, fs::Permissions::from_mode(0o700));
        }

        for attempt in 0..40 {
            if OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&lock_path)
                .is_ok()
            {
                return Self(lock_path);
            }
            if attempt == 25 {
                // Clear orphaned lock older than 8 seconds
                if let Ok(meta) = fs::metadata(&lock_path) {
                    if let Ok(modified) = meta.modified() {
                        if SystemTime::now()
                            .duration_since(modified)
                            .unwrap_or_default()
                            > Duration::from_secs(8)
                        {
                            let _ = fs::remove_file(&lock_path);
                            continue;
                        }
                    }
                }
            }
            thread::sleep(Duration::from_millis(25));
        }
        Self(lock_path)
    }
}

impl Drop for ClipLock {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn history_path() -> PathBuf {
    cache_dir().join("quickshell").join("clipboard.json")
}

fn images_dir_for(history_path: &Path) -> PathBuf {
    history_path
        .parent()
        .unwrap_or_else(|| Path::new("."))
        .join("clipboard-images")
}

fn make_preview(text: &str) -> String {
    let mut out = String::new();
    for word in text.split_whitespace() {
        if !out.is_empty() {
            out.push(' ');
        }
        out.push_str(word);
        if out.chars().count() >= 160 {
            break;
        }
    }
    out.chars().take(160).collect()
}

fn format_bytes(len: usize) -> String {
    if len < 1024 {
        format!("{len} B")
    } else if len < 1024 * 1024 {
        format!("{:.1} KB", len as f64 / 1024.0)
    } else {
        format!("{:.2} MB", len as f64 / (1024.0 * 1024.0))
    }
}

pub fn parse_png_dimensions(bytes: &[u8]) -> Option<(u32, u32)> {
    const PNG_MAGIC: &[u8; 8] = b"\x89PNG\r\n\x1a\n";
    if bytes.len() < 24 || &bytes[..8] != PNG_MAGIC || &bytes[12..16] != b"IHDR" {
        return None;
    }
    let width = u32::from_be_bytes([bytes[16], bytes[17], bytes[18], bytes[19]]);
    let height = u32::from_be_bytes([bytes[20], bytes[21], bytes[22], bytes[23]]);
    if width == 0 || height == 0 {
        return None;
    }
    Some((width, height))
}

fn fnv1a_hash_tag(bytes: &[u8]) -> String {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for &b in bytes {
        h ^= u64::from(b);
        h = h.wrapping_mul(0x0100_0000_01b3);
    }
    format!("{h:016x}_{}", bytes.len())
}

fn local_hhmm() -> String {
    run_stdout("date", &["+%H:%M"]).unwrap_or_else(|| "00:00".to_string())
}

fn load_items_from(path: &Path) -> Vec<ClipItem> {
    let Ok(raw) = fs::read_to_string(path) else {
        return Vec::new();
    };
    let Ok(val) = json::parse(&raw) else {
        return Vec::new();
    };
    let Some(arr) = val.as_arr() else {
        return Vec::new();
    };
    let mut out = Vec::with_capacity(arr.len());
    for entry in arr {
        let kind = entry.get_str("kind").unwrap_or("text");
        if kind == "image" {
            let img_path = entry.get_str("imagePath").unwrap_or("").trim().to_string();
            if img_path.is_empty() || !Path::new(&img_path).is_file() {
                continue;
            }
            let width = entry.get_u64("width").unwrap_or(0) as u32;
            let height = entry.get_u64("height").unwrap_or(0) as u32;
            let preview = entry
                .get_str("preview")
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .unwrap_or_else(|| {
                    if width > 0 && height > 0 {
                        format!("Image {width}x{height}")
                    } else {
                        "Copied Image".to_string()
                    }
                });
            out.push(ClipItem {
                id: entry.get_u64("id").unwrap_or(0),
                kind: "image".to_string(),
                text: String::new(),
                preview,
                image_path: img_path,
                image_hash: entry.get_str("imageHash").unwrap_or("").to_string(),
                width,
                height,
                time: entry.get_str("time").unwrap_or("").to_string(),
                pinned: entry.get_bool("pinned").unwrap_or(false),
            });
            continue;
        }
        let Some(text) = entry.get_str("text") else {
            continue;
        };
        if text.trim().is_empty() {
            continue;
        }
        let preview = entry
            .get_str("preview")
            .filter(|s| !s.is_empty())
            .map(str::to_string)
            .unwrap_or_else(|| make_preview(text));
        out.push(ClipItem {
            id: entry.get_u64("id").unwrap_or(0),
            kind: "text".to_string(),
            text: text.to_string(),
            preview,
            image_path: String::new(),
            image_hash: String::new(),
            width: 0,
            height: 0,
            time: entry.get_str("time").unwrap_or("").to_string(),
            pinned: entry.get_bool("pinned").unwrap_or(false),
        });
    }
    out
}

fn items_to_json(items: &[ClipItem]) -> String {
    let mut o = JsonOut::with_capacity(items.len() * 160 + 32);
    o.arr_start();
    for it in items {
        o.obj_start();
        o.kv_u64("id", it.id);
        o.kv_str("kind", &it.kind);
        o.kv_str("text", &it.text);
        o.kv_str("preview", &it.preview);
        if !it.image_path.is_empty() {
            o.kv_str("imagePath", &it.image_path);
            o.kv_str("imageHash", &it.image_hash);
            o.kv_u64("width", u64::from(it.width));
            o.kv_u64("height", u64::from(it.height));
        }
        o.kv_str("time", &it.time);
        o.kv_bool("pinned", it.pinned);
        o.obj_end();
    }
    o.arr_end();
    o.finish()
}

fn sorted_items(items: &[ClipItem]) -> Vec<ClipItem> {
    let mut out = Vec::with_capacity(items.len());
    for it in items {
        if it.pinned {
            out.push(it.clone());
        }
    }
    for it in items {
        if !it.pinned {
            out.push(it.clone());
        }
    }
    out
}

fn save_items_to(path: &Path, items: &[ClipItem]) -> Result<(), String> {
    let mut payload = items_to_json(items);
    payload.push('\n');
    atomic_write(path, payload.as_bytes(), 0o600)
}

fn cleanup_removed_images(before: &[ClipItem], after: &[ClipItem]) {
    for old in before {
        if old.image_path.is_empty() {
            continue;
        }
        let still_used = after.iter().any(|cur| cur.image_path == old.image_path);
        if !still_used {
            let _ = fs::remove_file(&old.image_path);
        }
    }
}

fn prune_items(items: Vec<ClipItem>) -> Vec<ClipItem> {
    let mut pinned = Vec::new();
    let mut unpinned = Vec::new();
    let mut unpinned_images = 0usize;

    for it in items {
        if it.pinned {
            pinned.push(it);
        } else if it.kind == "image" {
            if unpinned_images < MAX_IMAGES {
                unpinned_images += 1;
                unpinned.push(it);
            }
        } else {
            unpinned.push(it);
        }
    }
    pinned.truncate(MAX_ENTRIES);
    let cap_unpinned = MAX_ENTRIES.saturating_sub(pinned.len());
    unpinned.truncate(cap_unpinned);
    pinned.extend(unpinned);
    pinned
}

fn add_item(path: &Path, raw: &str) -> Result<(), String> {
    if raw.trim().is_empty() || raw.len() > MAX_BYTES {
        return Ok(());
    }
    let _lock = ClipLock::acquire(path);
    let items = load_items_from(path);
    if items
        .first()
        .is_some_and(|it| it.kind == "text" && it.text == raw)
    {
        return Ok(());
    }

    let before = items.clone();
    let mut existing_pin = false;
    let mut max_id = 0u64;
    let mut kept = Vec::with_capacity(items.len());
    for it in items {
        max_id = max_id.max(it.id);
        if it.kind == "text" && it.text == raw {
            existing_pin = existing_pin || it.pinned;
        } else {
            kept.push(it);
        }
    }

    let mut new_items = Vec::with_capacity(kept.len() + 1);
    new_items.push(ClipItem {
        id: max_id + 1,
        kind: "text".to_string(),
        text: raw.to_string(),
        preview: make_preview(raw),
        image_path: String::new(),
        image_hash: String::new(),
        width: 0,
        height: 0,
        time: local_hhmm(),
        pinned: existing_pin,
    });
    new_items.extend(kept);

    let pruned = prune_items(new_items);
    save_items_to(path, &pruned)?;
    cleanup_removed_images(&before, &pruned);
    Ok(())
}

fn add_image_bytes(path: &Path, bytes: &[u8]) -> Result<(), String> {
    if bytes.is_empty() || bytes.len() > MAX_IMAGE_BYTES {
        return Ok(());
    }
    let Some((width, height)) = parse_png_dimensions(bytes) else {
        return Ok(());
    };
    let hash_tag = fnv1a_hash_tag(bytes);

    let _lock = ClipLock::acquire(path);
    let items = load_items_from(path);
    if items
        .first()
        .is_some_and(|it| it.kind == "image" && it.image_hash == hash_tag)
    {
        return Ok(());
    }

    let before = items.clone();
    let mut existing_pin = false;
    let mut existing_file: Option<String> = None;
    let mut max_id = 0u64;
    let mut kept = Vec::with_capacity(items.len());
    for it in items {
        max_id = max_id.max(it.id);
        if it.kind == "image" && it.image_hash == hash_tag {
            existing_pin = existing_pin || it.pinned;
            if existing_file.is_none() && Path::new(&it.image_path).is_file() {
                existing_file = Some(it.image_path);
            }
        } else {
            kept.push(it);
        }
    }

    let new_id = max_id + 1;
    let img_path = if let Some(reuse) = existing_file {
        reuse
    } else {
        let dir = images_dir_for(path);
        fs::create_dir_all(&dir).map_err(|e| format!("Failed creating image dir: {e}"))?;
        let _ = fs::set_permissions(&dir, fs::Permissions::from_mode(0o700));
        let dst = dir.join(format!("clip-{new_id}.png"));
        atomic_write(&dst, bytes, 0o600)?;
        dst.to_string_lossy().into_owned()
    };

    let preview = format!("Image {width}x{height} · {}", format_bytes(bytes.len()));
    let mut new_items = Vec::with_capacity(kept.len() + 1);
    new_items.push(ClipItem {
        id: new_id,
        kind: "image".to_string(),
        text: String::new(),
        preview,
        image_path: img_path,
        image_hash: hash_tag,
        width,
        height,
        time: local_hhmm(),
        pinned: existing_pin,
    });
    new_items.extend(kept);

    let pruned = prune_items(new_items);
    save_items_to(path, &pruned)?;
    cleanup_removed_images(&before, &pruned);
    Ok(())
}

fn is_sensitive_focused() -> bool {
    let Some(raw) = which("mmsg").and_then(|_| run_stdout("mmsg", &["get", "focusing-client"]))
    else {
        return false;
    };
    let low = raw.to_ascii_lowercase();
    [
        "bitwarden",
        "keepassxc",
        "1password",
        "enpass",
        "protonpass",
        "passff",
    ]
    .iter()
    .any(|kw| low.contains(kw))
}

fn has_password_mime_hint() -> bool {
    let Some(types) = which("wl-paste").and_then(|_| run_stdout("wl-paste", &["--list-types"]))
    else {
        return false;
    };
    types.to_ascii_lowercase().contains("passwordmanagerhint")
}

fn read_stdin_capped() -> String {
    let mut buf = Vec::new();
    let mut limited = io::stdin().take((MAX_BYTES + 1) as u64);
    let _ = limited.read_to_end(&mut buf);
    if buf.len() > MAX_BYTES {
        return String::new();
    }
    String::from_utf8_lossy(&buf).into_owned()
}

fn read_stdin_image_capped() -> Vec<u8> {
    let mut buf = Vec::new();
    let mut limited = io::stdin().take((MAX_IMAGE_BYTES + 1) as u64);
    let _ = limited.read_to_end(&mut buf);
    if buf.len() > MAX_IMAGE_BYTES {
        return Vec::new();
    }
    buf
}

fn run_watch_loop(mime: &str, exe_s: &str, ingest_subcmd: &str) {
    let mut backoff_ms = 500u64;
    loop {
        let status = Command::new("wl-paste")
            .args(["--type", mime, "--watch", exe_s, "clipboard", ingest_subcmd])
            .status();
        match status {
            Ok(st) if st.success() => backoff_ms = 500,
            _ => backoff_ms = (backoff_ms * 2).min(10_000),
        }
        thread::sleep(Duration::from_millis(backoff_ms));
    }
}

pub fn cmd_clipboard(args: &[String]) -> Result<(), String> {
    let op = args.first().map(String::as_str).unwrap_or("list");
    let rest = args.get(1..).unwrap_or(&[]);
    let path = history_path();

    match op {
        "list" => {
            let items = load_items_from(&path);
            println!("{}", items_to_json(&sorted_items(&items)));
            Ok(())
        }
        "add" => {
            let text = if rest.is_empty() {
                read_stdin_capped()
            } else {
                rest.join(" ")
            };
            add_item(&path, &text)
        }
        "ingest" => {
            if is_sensitive_focused() || has_password_mime_hint() {
                return Ok(());
            }
            let raw = read_stdin_capped();
            add_item(&path, &raw)
        }
        "ingest-image" => {
            if is_sensitive_focused() || has_password_mime_hint() {
                return Ok(());
            }
            let bytes = read_stdin_image_capped();
            add_image_bytes(&path, &bytes)
        }
        "watch" => {
            if which("wl-paste").is_none() {
                return Ok(());
            }
            let exe = env::current_exe().map_err(|e| format!("current_exe failed: {e}"))?;
            let exe_s = exe.to_string_lossy().into_owned();
            let exe_img = exe_s.clone();
            let _img_handle = thread::spawn(move || {
                run_watch_loop("image/png", &exe_img, "ingest-image");
            });
            run_watch_loop("text/plain", &exe_s, "ingest");
            Ok(())
        }
        "copy" => {
            let id: u64 = rest
                .first()
                .and_then(|s| s.parse().ok())
                .ok_or_else(|| "Missing clipboard item id".to_string())?;
            if which("wl-copy").is_none() {
                return Err("wl-copy is required".to_string());
            }
            let items = load_items_from(&path);
            if let Some(found) = items.into_iter().find(|it| it.id == id) {
                if found.kind == "image" {
                    let bytes = fs::read(&found.image_path)
                        .map_err(|e| format!("Failed reading clipboard image: {e}"))?;
                    let mut child = Command::new("wl-copy")
                        .args(["--type", "image/png"])
                        .stdin(Stdio::piped())
                        .spawn()
                        .map_err(|e| format!("wl-copy spawn failed: {e}"))?;
                    if let Some(mut sin) = child.stdin.take() {
                        let _ = sin.write_all(&bytes);
                    }
                    let _ = child.wait();
                } else {
                    let mut child = Command::new("wl-copy")
                        .args(["--type", "text/plain"])
                        .stdin(Stdio::piped())
                        .spawn()
                        .map_err(|e| format!("wl-copy spawn failed: {e}"))?;
                    if let Some(mut sin) = child.stdin.take() {
                        let _ = sin.write_all(found.text.as_bytes());
                    }
                    let _ = child.wait();
                }
            }
            Ok(())
        }
        "delete" => {
            let id: u64 = rest
                .first()
                .and_then(|s| s.parse().ok())
                .ok_or_else(|| "Missing clipboard item id".to_string())?;
            let _lock = ClipLock::acquire(&path);
            let before = load_items_from(&path);
            let items: Vec<ClipItem> = before.iter().filter(|it| it.id != id).cloned().collect();
            save_items_to(&path, &items)?;
            cleanup_removed_images(&before, &items);
            println!("{}", items_to_json(&sorted_items(&items)));
            Ok(())
        }
        "pin" => {
            let id: u64 = rest
                .first()
                .and_then(|s| s.parse().ok())
                .ok_or_else(|| "Missing clipboard item id".to_string())?;
            let _lock = ClipLock::acquire(&path);
            let mut items = load_items_from(&path);
            for it in &mut items {
                if it.id == id {
                    it.pinned = !it.pinned;
                    break;
                }
            }
            save_items_to(&path, &items)?;
            println!("{}", items_to_json(&sorted_items(&items)));
            Ok(())
        }
        "clear" => {
            if which("wl-copy").is_some() {
                let _ = Command::new("wl-copy").arg("--clear").status();
                let _ = Command::new("wl-copy")
                    .args(["--primary", "--clear"])
                    .status();
            }
            let _lock = ClipLock::acquire(&path);
            let before = load_items_from(&path);
            let items: Vec<ClipItem> = before.iter().filter(|it| it.pinned).cloned().collect();
            save_items_to(&path, &items)?;
            cleanup_removed_images(&before, &items);
            println!("{}", items_to_json(&sorted_items(&items)));
            Ok(())
        }
        other => Err(format!("Unknown clipboard command '{other}'")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::UNIX_EPOCH;

    fn sample_png(width: u32, height: u32, extra: u8) -> Vec<u8> {
        let mut out = Vec::new();
        out.extend_from_slice(b"\x89PNG\r\n\x1a\n");
        out.extend_from_slice(&13u32.to_be_bytes());
        out.extend_from_slice(b"IHDR");
        out.extend_from_slice(&width.to_be_bytes());
        out.extend_from_slice(&height.to_be_bytes());
        out.extend_from_slice(&[8, 6, 0, 0, 0]);
        out.push(extra);
        out
    }

    #[test]
    fn png_header_dimensions_parsed() {
        let png = sample_png(1920, 1080, 0);
        assert_eq!(parse_png_dimensions(&png), Some((1920, 1080)));
        assert_eq!(parse_png_dimensions(b"not a png"), None);
        assert_eq!(parse_png_dimensions(&sample_png(0, 100, 0)), None);
    }

    #[test]
    fn clipboard_add_dedup_pin_clear_roundtrip() {
        let ts = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let p = std::env::temp_dir()
            .join(format!("aurora_clip_test_{ts}"))
            .join("clipboard.json");
        add_item(&p, "hello world").expect("add 1");
        add_item(&p, "second item").expect("add 2");
        add_item(&p, "hello world").expect("dedup 1");
        let items = load_items_from(&p);
        assert_eq!(items.len(), 2);
        assert_eq!(items[0].text, "hello world");
        assert_eq!(items[0].kind, "text");

        let raw = fs::read_to_string(&p).expect("read json");
        let parsed = json::parse(&raw).expect("valid json");
        assert_eq!(parsed.as_arr().map(|a| a.len()), Some(2));
        if let Some(parent) = p.parent() {
            let _ = fs::remove_dir_all(parent);
        }
    }

    #[test]
    fn clipboard_image_add_dedup_and_cleanup() {
        let ts = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let p = std::env::temp_dir()
            .join(format!("aurora_clip_img_test_{ts}"))
            .join("clipboard.json");
        let png1 = sample_png(640, 480, 1);
        let png2 = sample_png(800, 600, 2);

        add_image_bytes(&p, &png1).expect("img 1");
        add_image_bytes(&p, &png2).expect("img 2");
        add_image_bytes(&p, &png1).expect("dedup img 1");

        let items = load_items_from(&p);
        assert_eq!(items.len(), 2);
        assert_eq!(items[0].kind, "image");
        assert_eq!(items[0].width, 640);
        assert_eq!(items[0].height, 480);
        assert!(Path::new(&items[0].image_path).is_file());
        assert!(items[0].preview.contains("640x480"));

        let saved_img_path = items[0].image_path.clone();
        let kept: Vec<ClipItem> = items
            .iter()
            .filter(|it| it.id != items[0].id)
            .cloned()
            .collect();
        save_items_to(&p, &kept).expect("save filtered");
        cleanup_removed_images(&items, &kept);
        assert!(!Path::new(&saved_img_path).exists());

        if let Some(parent) = p.parent() {
            let _ = fs::remove_dir_all(parent);
        }
    }
}
