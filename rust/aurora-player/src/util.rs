use std::cmp::Ordering;
use std::env;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub fn home_dir() -> PathBuf {
    env::var("HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

pub fn data_dir() -> PathBuf {
    let base = env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/share"));
    base.join("aurora-player")
}

pub fn pictures_dir() -> PathBuf {
    let base = env::var("XDG_PICTURES_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join("Pictures"));
    base.join("Screenshots")
}

pub fn videos_dir() -> PathBuf {
    let base = env::var("XDG_VIDEOS_DIR")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join("Videos"));
    if base.is_dir() {
        base
    } else {
        home_dir()
    }
}

pub fn now_unix_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

pub fn expand_path(raw: &str) -> PathBuf {
    let t = raw.trim();
    if t.is_empty() {
        return videos_dir();
    }
    if t == "~" {
        return home_dir();
    }
    if let Some(rest) = t.strip_prefix("~/") {
        return home_dir().join(rest);
    }
    if let Some(rest) = t.strip_prefix("file://") {
        return PathBuf::from(rest);
    }
    PathBuf::from(t)
}

pub fn display_path(p: &Path) -> String {
    let home = home_dir();
    if let Ok(rel) = p.strip_prefix(&home) {
        let rel_str = rel.to_string_lossy();
        if rel_str.is_empty() {
            return "~".to_string();
        }
        return format!("~/{rel_str}");
    }
    p.to_string_lossy().into_owned()
}

pub fn atomic_write(path: &Path, bytes: &[u8], mode: u32) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("mkdir failed: {e}"))?;
    }
    let pid = std::process::id();
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp = path.with_extension(format!("tmp.{pid}.{nanos}"));
    {
        let mut f = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(mode)
            .open(&tmp)
            .map_err(|e| format!("create tmp failed: {e}"))?;
        f.write_all(bytes)
            .and_then(|_| f.sync_all())
            .map_err(|e| format!("write tmp failed: {e}"))?;
    }
    fs::rename(&tmp, path).map_err(|e| format!("rename failed: {e}"))
}

pub fn is_executable(path: &Path) -> bool {
    fs::metadata(path)
        .map(|m| m.is_file() && (m.permissions().mode() & 0o111 != 0))
        .unwrap_or(false)
}

pub fn which(bin: &str) -> Option<PathBuf> {
    if bin.contains('/') {
        let p = PathBuf::from(bin);
        return is_executable(&p).then_some(p);
    }
    let home = home_dir();
    let mut dirs: Vec<PathBuf> = env::var_os("PATH")
        .map(|v| env::split_paths(&v).collect())
        .unwrap_or_default();
    let user_name = env::var("USER").unwrap_or_default();
    dirs.push(home.join(".local/bin"));
    dirs.push(home.join(".nix-profile/bin"));
    if !user_name.is_empty() {
        dirs.push(PathBuf::from(format!(
            "/etc/profiles/per-user/{user_name}/bin"
        )));
    }
    dirs.push(PathBuf::from("/run/current-system/sw/bin"));
    dirs.push(PathBuf::from("/usr/local/bin"));
    dirs.push(PathBuf::from("/usr/bin"));
    for d in dirs {
        let cand = d.join(bin);
        if is_executable(&cand) {
            return Some(cand);
        }
    }
    None
}

pub fn is_video_ext(path: &Path) -> bool {
    let Some(ext) = path.extension().and_then(|e| e.to_str()) else {
        return false;
    };
    matches!(
        ext.to_ascii_lowercase().as_str(),
        "mp4"
            | "mkv"
            | "webm"
            | "mov"
            | "avi"
            | "m4v"
            | "flv"
            | "wmv"
            | "mpg"
            | "mpeg"
            | "ts"
            | "ogv"
            | "3gp"
    )
}

pub fn is_subtitle_ext(path: &Path) -> bool {
    let Some(ext) = path.extension().and_then(|e| e.to_str()) else {
        return false;
    };
    matches!(ext.to_ascii_lowercase().as_str(), "srt" | "vtt")
}

pub fn natural_cmp(a: &str, b: &str) -> Ordering {
    let ab = a.as_bytes();
    let bb = b.as_bytes();
    let (mut ia, mut ib) = (0usize, 0usize);
    while ia < ab.len() && ib < bb.len() {
        let ca = ab[ia];
        let cb = bb[ib];
        if ca.is_ascii_digit() && cb.is_ascii_digit() {
            let mut ea = ia;
            while ea < ab.len() && ab[ea].is_ascii_digit() {
                ea += 1;
            }
            let mut eb = ib;
            while eb < bb.len() && bb[eb].is_ascii_digit() {
                eb += 1;
            }
            let na: u64 = std::str::from_utf8(&ab[ia..ea])
                .ok()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
            let nb: u64 = std::str::from_utf8(&bb[ib..eb])
                .ok()
                .and_then(|s| s.parse().ok())
                .unwrap_or(0);
            if na != nb {
                return na.cmp(&nb);
            }
            let la = ea - ia;
            let lb = eb - ib;
            if la != lb {
                return la.cmp(&lb);
            }
            ia = ea;
            ib = eb;
        } else {
            let la = ca.to_ascii_lowercase();
            let lb = cb.to_ascii_lowercase();
            if la != lb {
                return la.cmp(&lb);
            }
            ia += 1;
            ib += 1;
        }
    }
    ab.len().cmp(&bb.len())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn natural_order_sorts_lectures_properly() {
        let mut names = vec![
            "Lecture 10.mp4",
            "lecture 2.mp4",
            "Lecture 1.mp4",
            "intro.mkv",
        ];
        names.sort_by(|a, b| natural_cmp(a, b));
        assert_eq!(
            names,
            vec![
                "intro.mkv",
                "Lecture 1.mp4",
                "lecture 2.mp4",
                "Lecture 10.mp4"
            ]
        );
    }

    #[test]
    fn video_and_subtitle_exts() {
        assert!(is_video_ext(Path::new("clip.MKV")));
        assert!(!is_video_ext(Path::new("notes.md")));
        assert!(is_subtitle_ext(Path::new("movie.vtt")));
        assert!(is_subtitle_ext(Path::new("movie.SRT")));
    }
}
