use std::cmp::Reverse;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use crate::json::{self, JsonOut};
use crate::util::{
    atomic_write, data_dir, display_path, is_video_ext, natural_cmp, now_unix_secs, videos_dir,
};

static BM_SEQ: AtomicU64 = AtomicU64::new(1);

#[derive(Debug, Clone)]
pub struct HistoryEntry {
    pub path: String,
    pub name: String,
    pub title: String,
    pub last_pos_ms: u64,
    pub duration_ms: u64,
    pub watched_unix: i64,
}

#[derive(Debug, Clone)]
pub struct BookmarkEntry {
    pub id: String,
    pub path: String,
    pub name: String,
    pub position_ms: u64,
    pub label: String,
    pub created_unix: i64,
}

#[derive(Debug, Default)]
pub struct PlayerStore {
    pub history: Vec<HistoryEntry>,
    pub bookmarks: Vec<BookmarkEntry>,
}

fn state_path() -> PathBuf {
    data_dir().join("state.json")
}

pub fn load_store_from(path: &Path) -> PlayerStore {
    let Ok(raw) = fs::read_to_string(path) else {
        return PlayerStore::default();
    };
    let Ok(val) = json::parse(&raw) else {
        return PlayerStore::default();
    };
    let mut store = PlayerStore::default();
    if let Some(arr) = val.get("history").and_then(|v| v.as_arr()) {
        for item in arr {
            let p = item.get_str("path").unwrap_or("").trim().to_string();
            if p.is_empty() {
                continue;
            }
            store.history.push(HistoryEntry {
                path: p,
                name: item.get_str("name").unwrap_or("").to_string(),
                title: item.get_str("title").unwrap_or("").to_string(),
                last_pos_ms: item.get_u64("lastPosMs").unwrap_or(0),
                duration_ms: item.get_u64("durationMs").unwrap_or(0),
                watched_unix: item.get_i64("watchedUnix").unwrap_or(0),
            });
        }
    }
    if let Some(arr) = val.get("bookmarks").and_then(|v| v.as_arr()) {
        for item in arr {
            let id = item.get_str("id").unwrap_or("").trim().to_string();
            let p = item.get_str("path").unwrap_or("").trim().to_string();
            if id.is_empty() || p.is_empty() {
                continue;
            }
            store.bookmarks.push(BookmarkEntry {
                id,
                path: p,
                name: item.get_str("name").unwrap_or("").to_string(),
                position_ms: item.get_u64("positionMs").unwrap_or(0),
                label: item.get_str("label").unwrap_or("").to_string(),
                created_unix: item.get_i64("createdUnix").unwrap_or(0),
            });
        }
    }
    store
}

pub fn save_store_to(path: &Path, store: &PlayerStore) -> Result<(), String> {
    let mut o = JsonOut::with_capacity(2048);
    o.obj_start();
    o.key("history");
    o.arr_start();
    for h in &store.history {
        o.obj_start();
        o.kv_str("path", &h.path);
        o.kv_str("name", &h.name);
        o.kv_str("title", &h.title);
        o.kv_u64("lastPosMs", h.last_pos_ms);
        o.kv_u64("durationMs", h.duration_ms);
        o.kv_i64("watchedUnix", h.watched_unix);
        o.obj_end();
    }
    o.arr_end();
    o.key("bookmarks");
    o.arr_start();
    for b in &store.bookmarks {
        o.obj_start();
        o.kv_str("id", &b.id);
        o.kv_str("path", &b.path);
        o.kv_str("name", &b.name);
        o.kv_u64("positionMs", b.position_ms);
        o.kv_str("label", &b.label);
        o.kv_i64("createdUnix", b.created_unix);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    let mut txt = o.finish();
    txt.push('\n');
    atomic_write(path, txt.as_bytes(), 0o600)
}

pub fn resume_save_at(
    store_path: &Path,
    media_path: &str,
    pos_ms: u64,
    dur_ms: u64,
    title: &str,
    now: i64,
) -> Result<(), String> {
    let mut store = load_store_from(store_path);
    store.history.retain(|h| h.path != media_path);
    let name = Path::new(media_path)
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|| media_path.to_string());
    let clean_title = if title.trim().is_empty() {
        name.clone()
    } else {
        title.trim().to_string()
    };
    store.history.insert(
        0,
        HistoryEntry {
            path: media_path.to_string(),
            name,
            title: clean_title,
            last_pos_ms: pos_ms,
            duration_ms: dur_ms,
            watched_unix: now,
        },
    );
    store.history.sort_by_key(|h| Reverse(h.watched_unix));
    store.history.truncate(40);
    save_store_to(store_path, &store)
}

pub fn resume_save(media_path: &str, pos_ms: u64, dur_ms: u64, title: &str) -> Result<(), String> {
    resume_save_at(
        &state_path(),
        media_path,
        pos_ms,
        dur_ms,
        title,
        now_unix_secs(),
    )
}

pub fn history_json() -> String {
    let store = load_store_from(&state_path());
    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.key("items");
    o.arr_start();
    for h in &store.history {
        o.obj_start();
        o.kv_str("path", &h.path);
        o.kv_str("displayPath", &display_path(Path::new(&h.path)));
        o.kv_str("name", &h.name);
        o.kv_str("title", &h.title);
        o.kv_u64("lastPosMs", h.last_pos_ms);
        o.kv_u64("durationMs", h.duration_ms);
        o.kv_i64("watchedUnix", h.watched_unix);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}

pub fn history_clear() -> Result<(), String> {
    let p = state_path();
    let mut store = load_store_from(&p);
    store.history.clear();
    save_store_to(&p, &store)
}

pub fn bookmarks_list_json(filter_path: &str) -> String {
    let store = load_store_from(&state_path());
    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.key("bookmarks");
    o.arr_start();
    for b in &store.bookmarks {
        if !filter_path.is_empty() && b.path != filter_path {
            continue;
        }
        o.obj_start();
        o.kv_str("id", &b.id);
        o.kv_str("path", &b.path);
        o.kv_str("name", &b.name);
        o.kv_u64("positionMs", b.position_ms);
        o.kv_str("label", &b.label);
        o.kv_i64("createdUnix", b.created_unix);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    o.finish()
}

pub fn bookmark_add_at(
    store_path: &Path,
    media_path: &str,
    pos_ms: u64,
    label: &str,
    now: i64,
) -> Result<BookmarkEntry, String> {
    let mut store = load_store_from(store_path);
    let seq = BM_SEQ.fetch_add(1, Ordering::Relaxed);
    let id = format!("bm_{}_{seq}_{}", std::process::id(), now);
    let name = Path::new(media_path)
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let clean_label = if label.trim().is_empty() {
        let sec = pos_ms / 1000;
        format!("Bookmark at {:02}:{:02}", sec / 60, sec % 60)
    } else {
        label.trim().to_string()
    };
    let entry = BookmarkEntry {
        id,
        path: media_path.to_string(),
        name,
        position_ms: pos_ms,
        label: clean_label,
        created_unix: now,
    };
    store.bookmarks.push(entry.clone());
    store.bookmarks.sort_by_key(|b| b.position_ms);
    save_store_to(store_path, &store)?;
    Ok(entry)
}

pub fn bookmark_add(media_path: &str, pos_ms: u64, label: &str) -> Result<String, String> {
    let entry = bookmark_add_at(&state_path(), media_path, pos_ms, label, now_unix_secs())?;
    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.key("bookmark");
    o.obj_start();
    o.kv_str("id", &entry.id);
    o.kv_str("path", &entry.path);
    o.kv_str("name", &entry.name);
    o.kv_u64("positionMs", entry.position_ms);
    o.kv_str("label", &entry.label);
    o.kv_i64("createdUnix", entry.created_unix);
    o.obj_end();
    o.obj_end();
    Ok(o.finish())
}

pub fn bookmark_remove(id: &str) -> Result<(), String> {
    let p = state_path();
    let mut store = load_store_from(&p);
    store.bookmarks.retain(|b| b.id != id);
    save_store_to(&p, &store)
}

pub fn scan_folder_json(raw_dir: &Path) -> Result<String, String> {
    let target = if raw_dir.is_dir() {
        raw_dir.to_path_buf()
    } else {
        videos_dir()
    };
    let canon = fs::canonicalize(&target).unwrap_or(target);
    let rd = fs::read_dir(&canon).map_err(|e| format!("read_dir failed: {e}"))?;

    let mut dirs: Vec<(String, String)> = Vec::new();
    let mut videos: Vec<(String, String, u64, String)> = Vec::new();
    for entry in rd.flatten() {
        let p = entry.path();
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let Ok(meta) = fs::metadata(&p) else {
            continue;
        };
        if meta.is_dir() {
            dirs.push((name, p.to_string_lossy().into_owned()));
        } else if meta.is_file() && is_video_ext(&p) {
            let ext = p
                .extension()
                .map(|e| e.to_string_lossy().to_ascii_lowercase())
                .unwrap_or_default();
            videos.push((name, p.to_string_lossy().into_owned(), meta.len(), ext));
        }
    }
    dirs.sort_by(|a, b| natural_cmp(&a.0, &b.0));
    videos.sort_by(|a, b| natural_cmp(&a.0, &b.0));

    let parent = canon
        .parent()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default();

    let mut o = JsonOut::with_capacity(2048);
    o.obj_start();
    o.kv_str("path", &canon.to_string_lossy());
    o.kv_str("displayPath", &display_path(&canon));
    o.kv_str("parent", &parent);

    o.key("dirs");
    o.arr_start();
    for (name, p) in &dirs {
        o.obj_start();
        o.kv_str("name", name);
        o.kv_str("path", p);
        o.obj_end();
    }
    o.arr_end();

    o.key("videos");
    o.arr_start();
    for (name, p, size, ext) in &videos {
        o.obj_start();
        o.kv_str("name", name);
        o.kv_str("path", p);
        o.kv_str("displayPath", &display_path(Path::new(p)));
        o.kv_u64("size", *size);
        o.kv_str("ext", ext);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    Ok(o.finish())
}

pub fn playlist_for_file_json(file_path: &Path) -> Result<String, String> {
    let abs = fs::canonicalize(file_path).unwrap_or_else(|_| file_path.to_path_buf());
    let dir = abs.parent().unwrap_or_else(|| Path::new("/"));
    let rd = fs::read_dir(dir).map_err(|e| format!("read_dir failed: {e}"))?;
    let mut items: Vec<(String, String, u64, String)> = Vec::new();
    for entry in rd.flatten() {
        let p = entry.path();
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.starts_with('.') {
            continue;
        }
        let Ok(meta) = fs::metadata(&p) else {
            continue;
        };
        if meta.is_file() && is_video_ext(&p) {
            let ext = p
                .extension()
                .map(|e| e.to_string_lossy().to_ascii_lowercase())
                .unwrap_or_default();
            let cpath = fs::canonicalize(&p)
                .unwrap_or(p)
                .to_string_lossy()
                .into_owned();
            items.push((name, cpath, meta.len(), ext));
        }
    }
    items.sort_by(|a, b| natural_cmp(&a.0, &b.0));

    let abs_str = abs.to_string_lossy();
    let cur_idx = items
        .iter()
        .position(|(_, p, _, _)| p == abs_str.as_ref())
        .map(|i| i as i64)
        .unwrap_or(-1);

    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.kv_str("dir", &dir.to_string_lossy());
    o.kv_i64("currentIndex", cur_idx);
    o.key("items");
    o.arr_start();
    for (name, p, size, ext) in &items {
        o.obj_start();
        o.kv_str("name", name);
        o.kv_str("path", p);
        o.kv_str("displayPath", &display_path(Path::new(p)));
        o.kv_u64("size", *size);
        o.kv_str("ext", ext);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    Ok(o.finish())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::env;

    #[test]
    fn history_and_bookmarks_persist_cleanly() {
        let tmp = env::temp_dir().join(format!("aurora_player_test_{}.json", std::process::id()));
        let _ = fs::remove_file(&tmp);

        resume_save_at(&tmp, "/tmp/lec1.mp4", 42_000, 180_000, "Lecture 1", 1000).unwrap();
        let bm = bookmark_add_at(&tmp, "/tmp/lec1.mp4", 15_000, "Key Theorem", 1010).unwrap();
        let store = load_store_from(&tmp);
        assert_eq!(store.history.len(), 1);
        assert_eq!(store.history[0].last_pos_ms, 42_000);
        assert_eq!(store.bookmarks.len(), 1);
        assert_eq!(store.bookmarks[0].id, bm.id);
        assert_eq!(store.bookmarks[0].label, "Key Theorem");

        let _ = fs::remove_file(&tmp);
    }
}
