use std::env;
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::net::{Ipv4Addr, UdpSocket};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

static ATOMIC_TMP_SEQ: AtomicU64 = AtomicU64::new(0);

pub fn home_dir() -> PathBuf {
    env::var_os("HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/"))
}

pub fn config_dir() -> PathBuf {
    env::var_os("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".config"))
}

pub fn cache_dir() -> PathBuf {
    env::var_os("XDG_CACHE_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".cache"))
}

pub fn runtime_dir() -> PathBuf {
    env::var_os("XDG_RUNTIME_DIR")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| cache_dir().join("quickshell"))
}

pub fn downloads_dir() -> PathBuf {
    if let Some(v) = env::var_os("XDG_DOWNLOAD_DIR").filter(|v| !v.is_empty()) {
        let p = PathBuf::from(v);
        if p.is_absolute() {
            return p;
        }
    }
    let user_dirs = config_dir().join("user-dirs.dirs");
    if let Ok(raw) = fs::read_to_string(&user_dirs) {
        for line in raw.lines() {
            let trimmed = line.trim();
            if trimmed.starts_with('#') || !trimmed.starts_with("XDG_DOWNLOAD_DIR=") {
                continue;
            }
            let rhs = trimmed["XDG_DOWNLOAD_DIR=".len()..]
                .trim()
                .trim_matches('"')
                .trim_matches('\'');
            if let Some(rel) = rhs.strip_prefix("$HOME/") {
                return home_dir().join(rel);
            }
            if rhs == "$HOME" {
                return home_dir();
            }
            if rhs.starts_with('/') {
                return PathBuf::from(rhs);
            }
        }
    }
    home_dir().join("Downloads")
}

pub fn expand_tilde_path(raw: &str) -> PathBuf {
    let trimmed = raw.trim();
    if trimmed == "~" {
        return home_dir();
    }
    if let Some(rest) = trimmed.strip_prefix("~/") {
        return home_dir().join(rest);
    }
    PathBuf::from(trimmed)
}

pub fn which(bin: &str) -> Option<PathBuf> {
    if bin.is_empty() || bin.contains('/') {
        let p = PathBuf::from(bin);
        return is_exec(&p).then_some(p);
    }
    let mut search_dirs: Vec<PathBuf> = Vec::new();
    if let Some(path_var) = env::var_os("PATH") {
        search_dirs.extend(env::split_paths(&path_var));
    }
    let user = env::var("USER").unwrap_or_default();
    search_dirs.push(PathBuf::from("/run/current-system/sw/bin"));
    search_dirs.push(home_dir().join(".nix-profile/bin"));
    if !user.is_empty() {
        search_dirs.push(PathBuf::from(format!("/etc/profiles/per-user/{user}/bin")));
    }
    search_dirs.push(PathBuf::from("/usr/local/bin"));
    search_dirs.push(PathBuf::from("/usr/bin"));
    search_dirs.push(PathBuf::from("/bin"));

    for dir in search_dirs {
        let cand = dir.join(bin);
        if is_exec(&cand) {
            return Some(cand);
        }
    }
    None
}

fn is_exec(path: &Path) -> bool {
    let Ok(meta) = fs::metadata(path) else {
        return false;
    };
    meta.is_file() && (meta.permissions().mode() & 0o111) != 0
}

pub fn hostname() -> String {
    if let Ok(raw) = fs::read_to_string("/etc/hostname") {
        let s = raw.trim();
        if !s.is_empty() {
            return s.to_string();
        }
    }
    if let Ok(raw) = fs::read_to_string("/proc/sys/kernel/hostname") {
        let s = raw.trim();
        if !s.is_empty() {
            return s.to_string();
        }
    }
    if let Ok(out) = Command::new("uname").arg("-n").output() {
        if out.status.success() {
            let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
            if !s.is_empty() {
                return s;
            }
        }
    }
    "Aurora-Linux".to_string()
}

pub fn local_ipv4s() -> Vec<Ipv4Addr> {
    let mut ips: Vec<Ipv4Addr> = Vec::new();
    if let Some(ip_bin) = which("ip") {
        if let Ok(out) = Command::new(ip_bin)
            .args(["-o", "-4", "addr", "show", "up", "scope", "global"])
            .output()
        {
            if out.status.success() {
                let text = String::from_utf8_lossy(&out.stdout);
                for line in text.lines() {
                    let mut parts = line.split_whitespace();
                    while let Some(tok) = parts.next() {
                        if tok == "inet" {
                            if let Some(cidr) = parts.next() {
                                let ip_str = cidr.split('/').next().unwrap_or("");
                                if let Ok(ip) = ip_str.parse::<Ipv4Addr>() {
                                    if !ip.is_loopback() && !ips.contains(&ip) {
                                        ips.push(ip);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    if ips.is_empty() {
        if let Ok(sock) = UdpSocket::bind("0.0.0.0:0") {
            if sock.connect("8.8.8.8:80").is_ok() {
                if let Ok(addr) = sock.local_addr() {
                    if let std::net::IpAddr::V4(v4) = addr.ip() {
                        if !v4.is_loopback() {
                            ips.push(v4);
                        }
                    }
                }
            }
        }
    }
    ips
}

pub fn csprng_bytes(len: usize) -> Vec<u8> {
    let mut buf = vec![0u8; len];
    if len == 0 {
        return buf;
    }
    if let Ok(mut f) = File::open("/dev/urandom") {
        if f.read_exact(&mut buf).is_ok() {
            return buf;
        }
    }
    // Fallback PRNG seeded from monotonic time + pid if /dev/urandom is unavailable
    let mut state = now_unix_nanos() ^ ((std::process::id() as u64) << 32);
    for b in &mut buf {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        *b = (state >> 24) as u8;
    }
    buf
}

pub fn now_unix_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

pub fn now_unix_nanos() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos() as u64
}

pub fn base64url_encode_nopad(input: &[u8]) -> String {
    const TBL: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    let mut i = 0;
    while i + 3 <= input.len() {
        let n = ((input[i] as u32) << 16) | ((input[i + 1] as u32) << 8) | (input[i + 2] as u32);
        out.push(TBL[((n >> 18) & 0x3f) as usize] as char);
        out.push(TBL[((n >> 12) & 0x3f) as usize] as char);
        out.push(TBL[((n >> 6) & 0x3f) as usize] as char);
        out.push(TBL[(n & 0x3f) as usize] as char);
        i += 3;
    }
    let rem = input.len() - i;
    if rem == 1 {
        let n = (input[i] as u32) << 16;
        out.push(TBL[((n >> 18) & 0x3f) as usize] as char);
        out.push(TBL[((n >> 12) & 0x3f) as usize] as char);
    } else if rem == 2 {
        let n = ((input[i] as u32) << 16) | ((input[i + 1] as u32) << 8);
        out.push(TBL[((n >> 18) & 0x3f) as usize] as char);
        out.push(TBL[((n >> 12) & 0x3f) as usize] as char);
        out.push(TBL[((n >> 6) & 0x3f) as usize] as char);
    }
    out
}

pub fn base64url_decode_nopad(input: &str) -> Result<Vec<u8>, String> {
    let trimmed = input.trim().trim_end_matches('=');
    let mut vals: Vec<u8> = Vec::with_capacity(trimmed.len());
    for b in trimmed.bytes() {
        let v = match b {
            b'A'..=b'Z' => b - b'A',
            b'a'..=b'z' => b - b'a' + 26,
            b'0'..=b'9' => b - b'0' + 52,
            b'-' | b'+' => 62,
            b'_' | b'/' => 63,
            _ => return Err(format!("Invalid base64url byte: {b}")),
        };
        vals.push(v);
    }
    let mut out = Vec::with_capacity((vals.len() * 3) / 4);
    let mut i = 0;
    while i + 4 <= vals.len() {
        let n = ((vals[i] as u32) << 18)
            | ((vals[i + 1] as u32) << 12)
            | ((vals[i + 2] as u32) << 6)
            | (vals[i + 3] as u32);
        out.push(((n >> 16) & 0xff) as u8);
        out.push(((n >> 8) & 0xff) as u8);
        out.push((n & 0xff) as u8);
        i += 4;
    }
    let rem = vals.len() - i;
    if rem == 2 {
        let n = ((vals[i] as u32) << 18) | ((vals[i + 1] as u32) << 12);
        out.push(((n >> 16) & 0xff) as u8);
    } else if rem == 3 {
        let n =
            ((vals[i] as u32) << 18) | ((vals[i + 1] as u32) << 12) | ((vals[i + 2] as u32) << 6);
        out.push(((n >> 16) & 0xff) as u8);
        out.push(((n >> 8) & 0xff) as u8);
    } else if rem == 1 {
        return Err("Invalid base64url length".to_string());
    }
    Ok(out)
}

pub fn sanitize_filename(raw: &str) -> String {
    let base = raw
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or("")
        .trim()
        .replace('\0', "");
    if base.is_empty() || base == "." || base == ".." {
        "file.bin".to_string()
    } else {
        base
    }
}

pub fn unique_dest_path(dir: &Path, name: &str) -> PathBuf {
    let clean = sanitize_filename(name);
    let cand = dir.join(&clean);
    if !cand.exists() {
        return cand;
    }
    let (stem, ext) = match clean.rsplit_once('.') {
        Some((s, e)) if !s.is_empty() => (s.to_string(), format!(".{e}")),
        _ => (clean.clone(), String::new()),
    };
    for idx in 1..10_000 {
        let next = dir.join(format!("{stem}_{idx}{ext}"));
        if !next.exists() {
            return next;
        }
    }
    dir.join(format!("{stem}_{}{ext}", now_unix_nanos()))
}

pub fn atomic_write(path: &Path, content: &[u8], mode: u32) -> Result<(), String> {
    let Some(parent) = path.parent() else {
        return Err(format!("Path has no parent: {}", path.display()));
    };
    fs::create_dir_all(parent).map_err(|e| format!("Failed creating {}: {e}", parent.display()))?;
    let seq = ATOMIC_TMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp = parent.join(format!(
        ".{}.tmp.{}.{}",
        path.file_name().and_then(|s| s.to_str()).unwrap_or("tmp"),
        std::process::id(),
        seq
    ));
    {
        let mut f = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(mode)
            .open(&tmp)
            .map_err(|e| format!("Failed opening temp file {}: {e}", tmp.display()))?;
        f.write_all(content)
            .and_then(|_| f.sync_all())
            .map_err(|e| {
                let _ = fs::remove_file(&tmp);
                format!("Failed writing {}: {e}", tmp.display())
            })?;
    }
    fs::set_permissions(&tmp, fs::Permissions::from_mode(mode)).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!("Failed setting permissions on {}: {e}", tmp.display())
    })?;
    fs::rename(&tmp, path).map_err(|e| {
        let _ = fs::remove_file(&tmp);
        format!(
            "Failed renaming {} to {}: {e}",
            tmp.display(),
            path.display()
        )
    })
}

/// Returns (mime_type, FileMetadata::Type enum value: 0=UNKNOWN, 1=IMAGE, 2=VIDEO, 3=APP, 4=AUDIO)
pub fn infer_mime_and_type(path: &Path) -> (&'static str, i64) {
    let ext = path
        .extension()
        .and_then(|s| s.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();
    match ext.as_str() {
        "png" => ("image/png", 1),
        "jpg" | "jpeg" => ("image/jpeg", 1),
        "webp" => ("image/webp", 1),
        "gif" => ("image/gif", 1),
        "avif" => ("image/avif", 1),
        "bmp" => ("image/bmp", 1),
        "svg" => ("image/svg+xml", 1),
        "mp4" => ("video/mp4", 2),
        "mkv" => ("video/x-matroska", 2),
        "webm" => ("video/webm", 2),
        "mov" => ("video/quicktime", 2),
        "avi" => ("video/x-msvideo", 2),
        "mp3" => ("audio/mpeg", 4),
        "flac" => ("audio/flac", 4),
        "ogg" => ("audio/ogg", 4),
        "wav" => ("audio/wav", 4),
        "m4a" => ("audio/mp4", 4),
        "opus" => ("audio/opus", 4),
        "apk" => ("application/vnd.android.package-archive", 3),
        "pdf" => ("application/pdf", 0),
        "txt" | "md" => ("text/plain", 0),
        "json" => ("application/json", 0),
        "zip" => ("application/zip", 0),
        _ => ("application/octet-stream", 0),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64url_round_trip_and_sanitize() {
        for raw in [
            b"".as_slice(),
            b"a",
            b"ab",
            b"abc",
            b"\x23ABCD\xfc\x9f\x5e\x00\x00",
        ] {
            let enc = base64url_encode_nopad(raw);
            assert!(!enc.contains('='));
            let dec = base64url_decode_nopad(&enc).unwrap();
            assert_eq!(dec, raw);
        }
        assert_eq!(sanitize_filename("../../etc/passwd"), "passwd");
        assert_eq!(sanitize_filename(".."), "file.bin");
        assert_eq!(sanitize_filename("photo.png"), "photo.png");
    }
}
