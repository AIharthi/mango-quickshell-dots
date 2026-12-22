use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::fs::{self, File};
use std::io::{Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use crate::distro::detect_init_and_seat;
use crate::json::{self, JsonOut, JsonVal};
use crate::util::{
    atomic_write, config_dir, home_dir, is_executable, normalize_lexical, run_stdout, which,
};

const DROPIN_PATH: &str = "/etc/sddm.conf.d/99-aurora-shell.conf";
const LEGACY_DROPIN_PATH: &str = "/etc/sddm.conf.d/99-mango-island.conf";

#[derive(Debug, Clone)]
pub struct ThemeInfo {
    pub id: String,
    pub name: String,
    pub description: String,
    pub author: String,
    pub version: String,
    pub dir: String,
    pub preview_path: String,
    pub is_aurora: bool,
    pub is_writable: bool,
    pub nix_store: bool,
}

#[derive(Debug, Clone)]
pub struct SessionInfo {
    pub id: String,
    pub name: String,
    pub session_type: String,
}

#[derive(Debug, Clone, Default)]
pub struct SddmConfigState {
    pub current_theme: String,
    pub display_server: String,
    pub numlock: String,
    pub cursor_theme: String,
    pub cursor_size: String,
    pub autologin_user: String,
    pub autologin_session: String,
}

#[derive(Debug, Clone)]
pub struct AuroraThemeConf {
    pub layout: String,
    pub bg_mode: String,
    pub scrim_opacity: f64,
    pub card_opacity: f64,
    pub show_clock: bool,
    pub show_date: bool,
    pub show_greeting: bool,
    pub custom_greeting: String,
    pub clock24h: bool,
    pub radius: u64,
    pub background: String,
}

impl Default for AuroraThemeConf {
    fn default() -> Self {
        Self {
            layout: "island".to_string(),
            bg_mode: "wallpaper".to_string(),
            scrim_opacity: 0.68,
            card_opacity: 0.84,
            show_clock: true,
            show_date: true,
            show_greeting: true,
            custom_greeting: String::new(),
            clock24h: true,
            radius: 28,
            background: String::new(),
        }
    }
}

pub fn sanitize_theme_id(raw: &str) -> Option<String> {
    let t = raw.trim();
    if t.is_empty() || t.len() > 80 || t.starts_with('-') || t.starts_with('.') || t.contains("..")
    {
        return None;
    }
    if t.bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'-'))
    {
        Some(t.to_string())
    } else {
        None
    }
}

fn sanitize_simple_token(raw: &str, max_len: usize) -> Option<String> {
    let t = raw.trim();
    if t.is_empty() || t.len() > max_len || t.starts_with('-') || t.contains("..") {
        return None;
    }
    if t.bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'.' | b'-'))
    {
        Some(t.to_string())
    } else {
        None
    }
}

fn is_nix_path(p: &Path) -> bool {
    let s = p.to_string_lossy();
    if s.starts_with("/run/current-system/") || s.starts_with("/nix/store/") {
        return true;
    }
    if let Ok(canon) = fs::canonicalize(p) {
        let cs = canon.to_string_lossy();
        if cs.starts_with("/nix/store/") || cs.starts_with("/run/current-system/") {
            return true;
        }
    }
    false
}

fn is_dir_or_conf_writable(dir: &Path, conf: &Path) -> bool {
    let check_write = |p: &Path| -> bool {
        if !p.exists() {
            return false;
        }
        if fs::OpenOptions::new().write(true).open(p).is_ok() {
            return true;
        }
        false
    };
    if is_nix_path(dir) || Path::new("/etc/NIXOS").is_file() {
        return false;
    }
    if conf.exists() && check_write(conf) {
        return true;
    }
    // Check directory writability by creating a zero-byte probe if writable
    if dir.is_dir() {
        let probe = dir.join(format!(".aurora_wprobe_{}", std::process::id()));
        if fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&probe)
            .is_ok()
        {
            let _ = fs::remove_file(&probe);
            return true;
        }
    }
    false
}

pub fn parse_ini_sections(txt: &str) -> Vec<(String, Vec<(String, String)>)> {
    let mut sections: Vec<(String, Vec<(String, String)>)> = Vec::new();
    let mut cur_idx: Option<usize> = None;

    for raw in txt.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') || line.starts_with(';') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') && line.len() >= 2 {
            let sec = line[1..line.len() - 1].trim().to_string();
            if let Some(pos) = sections
                .iter()
                .position(|(name, _)| name.eq_ignore_ascii_case(&sec))
            {
                cur_idx = Some(pos);
            } else {
                sections.push((sec, Vec::new()));
                cur_idx = Some(sections.len() - 1);
            }
            continue;
        }
        if let Some((k, v)) = line.split_once('=') {
            let key = k.trim().to_string();
            let val = v.trim().to_string();
            if key.is_empty() {
                continue;
            }
            let idx = match cur_idx {
                Some(i) => i,
                None => {
                    if let Some(pos) = sections.iter().position(|(name, _)| name.is_empty()) {
                        pos
                    } else {
                        sections.push((String::new(), Vec::new()));
                        sections.len() - 1
                    }
                }
            };
            let pairs = &mut sections[idx].1;
            if let Some(existing) = pairs
                .iter_mut()
                .find(|(ek, _)| ek.eq_ignore_ascii_case(&key))
            {
                existing.1 = val;
            } else {
                pairs.push((key, val));
            }
        }
    }
    sections
}

pub fn update_ini_text(existing: &str, section: &str, updates: &[(&str, Option<&str>)]) -> String {
    let mut sections = parse_ini_sections(existing);
    let sec_idx = if let Some(pos) = sections
        .iter()
        .position(|(name, _)| name.eq_ignore_ascii_case(section))
    {
        pos
    } else {
        sections.push((section.to_string(), Vec::new()));
        sections.len() - 1
    };

    for (key, val_opt) in updates {
        let pairs = &mut sections[sec_idx].1;
        match val_opt {
            Some(val) if !val.is_empty() => {
                if let Some(existing_pair) = pairs
                    .iter_mut()
                    .find(|(ek, _)| ek.eq_ignore_ascii_case(key))
                {
                    existing_pair.0 = (*key).to_string();
                    existing_pair.1 = (*val).to_string();
                } else {
                    pairs.push(((*key).to_string(), (*val).to_string()));
                }
            }
            _ => {
                pairs.retain(|(ek, _)| !ek.eq_ignore_ascii_case(key));
            }
        }
    }

    let mut out = String::new();
    for (sec_name, pairs) in &sections {
        if pairs.is_empty() {
            continue;
        }
        if !out.is_empty() {
            out.push('\n');
        }
        if !sec_name.is_empty() {
            out.push('[');
            out.push_str(sec_name);
            out.push_str("]\n");
        }
        for (k, v) in pairs {
            out.push_str(k);
            out.push('=');
            out.push_str(v);
            out.push('\n');
        }
    }
    out
}

pub fn parse_metadata_desktop(
    txt: &str,
    fallback_id: &str,
) -> (String, String, String, String, String) {
    let mut name = String::new();
    let mut desc = String::new();
    let mut author = String::new();
    let mut version = String::new();
    let mut screenshot = String::new();

    for raw in txt.lines() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') || line.starts_with('[') {
            continue;
        }
        let Some((k, v)) = line.split_once('=') else {
            continue;
        };
        let key = k.trim();
        let val = v.trim();
        if key == "Name" && name.is_empty() {
            name = val.to_string();
        } else if key == "Description" && desc.is_empty() {
            desc = val.to_string();
        } else if key == "Author" && author.is_empty() {
            author = val.to_string();
        } else if key == "Version" && version.is_empty() {
            version = val.to_string();
        } else if key == "Screenshot" && screenshot.is_empty() {
            screenshot = val.to_string();
        }
    }
    if name.is_empty() {
        name = fallback_id.to_string();
    }
    (name, desc, author, version, screenshot)
}

fn theme_search_dirs() -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    let mut seen = BTreeSet::new();
    let mut push_dir = |p: PathBuf| {
        if seen.insert(p.clone()) {
            dirs.push(p);
        }
    };
    push_dir(PathBuf::from("/usr/share/sddm/themes"));
    push_dir(PathBuf::from("/usr/local/share/sddm/themes"));
    push_dir(PathBuf::from("/run/current-system/sw/share/sddm/themes"));
    if let Ok(xdg_dirs) = env::var("XDG_DATA_DIRS") {
        for part in xdg_dirs.split(':').filter(|s| !s.is_empty()) {
            push_dir(PathBuf::from(part).join("sddm/themes"));
        }
    }
    dirs
}

fn find_preview_in_theme(dir: &Path, meta_screenshot: &str) -> String {
    let mut cands: Vec<PathBuf> = Vec::new();
    if !meta_screenshot.is_empty() && !meta_screenshot.contains("..") {
        cands.push(dir.join(meta_screenshot));
    }
    for name in [
        "preview.png",
        "preview.jpg",
        "screenshot.png",
        "screenshot.jpg",
        "background.img",
        "background.png",
        "background.jpg",
        "background.jpeg",
        "background.webp",
    ] {
        cands.push(dir.join(name));
    }
    for cand in cands {
        if let Ok(meta) = fs::metadata(&cand) {
            if meta.is_file() && meta.len() > 0 {
                return cand.to_string_lossy().into_owned();
            }
        }
    }
    String::new()
}

pub fn discover_themes() -> Vec<ThemeInfo> {
    let mut by_id: BTreeMap<String, ThemeInfo> = BTreeMap::new();
    for base in theme_search_dirs() {
        let Ok(rd) = fs::read_dir(&base) else {
            continue;
        };
        let mut entries: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
        entries.sort();
        for dir in entries {
            if !dir.is_dir() {
                continue;
            }
            let Some(id) = dir.file_name().and_then(|s| s.to_str()).map(str::to_string) else {
                continue;
            };
            if by_id.contains_key(&id) {
                continue;
            }
            let has_main = dir.join("Main.qml").is_file();
            let meta_path = dir.join("metadata.desktop");
            let has_meta = meta_path.is_file();
            if !has_main && !has_meta {
                continue;
            }
            let meta_txt = fs::read_to_string(&meta_path).unwrap_or_default();
            let (name, description, author, version, screenshot) =
                parse_metadata_desktop(&meta_txt, &id);
            let preview_path = find_preview_in_theme(&dir, &screenshot);
            let conf_path = dir.join("theme.conf");
            let nix_store = is_nix_path(&dir) || Path::new("/etc/NIXOS").is_file();
            let is_writable = is_dir_or_conf_writable(&dir, &conf_path);
            let is_aurora = id == "aurora-island" || id == "mango-island";
            by_id.insert(
                id.clone(),
                ThemeInfo {
                    id,
                    name,
                    description,
                    author,
                    version,
                    dir: dir.to_string_lossy().into_owned(),
                    preview_path,
                    is_aurora,
                    is_writable,
                    nix_store,
                },
            );
        }
    }
    let mut list: Vec<ThemeInfo> = by_id.into_values().collect();
    list.sort_by(|a, b| {
        b.is_aurora
            .cmp(&a.is_aurora)
            .then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase()))
    });
    list
}

fn sddm_conf_files_in_order() -> Vec<PathBuf> {
    let mut files = Vec::new();
    let collect_dir = |dir: &Path, out: &mut Vec<PathBuf>| {
        if let Ok(rd) = fs::read_dir(dir) {
            let mut entries: Vec<PathBuf> = rd
                .flatten()
                .map(|e| e.path())
                .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("conf") && p.is_file())
                .collect();
            entries.sort();
            out.extend(entries);
        }
    };
    collect_dir(Path::new("/usr/lib/sddm/sddm.conf.d"), &mut files);
    let etc_conf = PathBuf::from("/etc/sddm.conf");
    if etc_conf.is_file() {
        files.push(etc_conf);
    }
    collect_dir(Path::new("/etc/sddm.conf.d"), &mut files);
    files
}

pub fn read_sddm_config() -> SddmConfigState {
    let mut state = SddmConfigState::default();
    for path in sddm_conf_files_in_order() {
        let Ok(txt) = fs::read_to_string(&path) else {
            continue;
        };
        for (sec, pairs) in parse_ini_sections(&txt) {
            for (k, v) in pairs {
                if sec.eq_ignore_ascii_case("Theme") {
                    if k.eq_ignore_ascii_case("Current") {
                        state.current_theme = v;
                    } else if k.eq_ignore_ascii_case("CursorTheme") {
                        state.cursor_theme = v;
                    } else if k.eq_ignore_ascii_case("CursorSize") {
                        state.cursor_size = v;
                    }
                } else if sec.eq_ignore_ascii_case("General") {
                    if k.eq_ignore_ascii_case("DisplayServer") {
                        state.display_server = v;
                    } else if k.eq_ignore_ascii_case("Numlock") {
                        state.numlock = v;
                    }
                } else if sec.eq_ignore_ascii_case("Autologin") {
                    if k.eq_ignore_ascii_case("User") {
                        state.autologin_user = v;
                    } else if k.eq_ignore_ascii_case("Session") {
                        state.autologin_session = v;
                    }
                }
            }
        }
    }
    state
}

fn discover_sessions() -> Vec<SessionInfo> {
    let mut by_id: BTreeMap<String, SessionInfo> = BTreeMap::new();
    let dirs = [
        ("/usr/share/wayland-sessions", "wayland"),
        ("/usr/local/share/wayland-sessions", "wayland"),
        ("/run/current-system/sw/share/wayland-sessions", "wayland"),
        ("/usr/share/xsessions", "x11"),
        ("/usr/local/share/xsessions", "x11"),
        ("/run/current-system/sw/share/xsessions", "x11"),
    ];
    for (dir_str, stype) in dirs {
        let Ok(rd) = fs::read_dir(dir_str) else {
            continue;
        };
        let mut files: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
        files.sort();
        for p in files {
            if p.extension().and_then(|s| s.to_str()) != Some("desktop") || !p.is_file() {
                continue;
            }
            let Some(stem) = p.file_stem().and_then(|s| s.to_str()).map(str::to_string) else {
                continue;
            };
            if by_id.contains_key(&stem) {
                continue;
            }
            let txt = fs::read_to_string(&p).unwrap_or_default();
            let mut name = stem.clone();
            let mut hidden = false;
            let mut in_entry = false;
            for raw in txt.lines() {
                let line = raw.trim();
                if line.starts_with('[') {
                    in_entry = line == "[Desktop Entry]";
                    continue;
                }
                if !in_entry {
                    continue;
                }
                if let Some((k, v)) = line.split_once('=') {
                    let key = k.trim();
                    let val = v.trim();
                    if key == "Name" && !val.is_empty() {
                        name = val.to_string();
                    } else if (key == "Hidden" || key == "NoDisplay")
                        && val.eq_ignore_ascii_case("true")
                    {
                        hidden = true;
                    }
                }
            }
            if !hidden {
                by_id.insert(
                    stem.clone(),
                    SessionInfo {
                        id: stem,
                        name,
                        session_type: stype.to_string(),
                    },
                );
            }
        }
    }
    by_id.into_values().collect()
}

pub fn parse_aurora_theme_conf(txt: &str) -> AuroraThemeConf {
    let mut cfg = AuroraThemeConf::default();
    for (sec, pairs) in parse_ini_sections(txt) {
        if !sec.is_empty() && !sec.eq_ignore_ascii_case("General") {
            continue;
        }
        for (k, v) in pairs {
            match k.as_str() {
                "layout" if matches!(v.as_str(), "island" | "split" | "minimal") => {
                    cfg.layout = v;
                }
                "bgMode" if matches!(v.as_str(), "wallpaper" | "custom" | "solid" | "none") => {
                    cfg.bg_mode = if v == "none" { "solid".to_string() } else { v };
                }
                "scrimOpacity" => {
                    if let Ok(n) = v.parse::<f64>() {
                        cfg.scrim_opacity = n.clamp(0.15, 0.92);
                    }
                }
                "cardOpacity" => {
                    if let Ok(n) = v.parse::<f64>() {
                        cfg.card_opacity = n.clamp(0.45, 0.98);
                    }
                }
                "showClock" => cfg.show_clock = v.eq_ignore_ascii_case("true"),
                "showDate" => cfg.show_date = v.eq_ignore_ascii_case("true"),
                "showGreeting" => cfg.show_greeting = v.eq_ignore_ascii_case("true"),
                "customGreeting" => cfg.custom_greeting = v,
                "clock24h" => cfg.clock24h = v.eq_ignore_ascii_case("true"),
                "radius" => {
                    if let Ok(r) = v.parse::<u64>() {
                        cfg.radius = r.min(36);
                    }
                }
                "background" => cfg.background = v,
                _ => {}
            }
        }
    }
    cfg
}

fn find_sddm_bin() -> Option<PathBuf> {
    if let Some(p) = which("sddm") {
        return Some(p);
    }
    for cand in ["/usr/bin/sddm", "/usr/sbin/sddm", "/sbin/sddm"] {
        let p = PathBuf::from(cand);
        if is_executable(&p) {
            return Some(p);
        }
    }
    None
}

fn find_greeter_bin() -> Option<PathBuf> {
    for bin in ["sddm-greeter-qt6", "sddm-greeter"] {
        if let Some(p) = which(bin) {
            return Some(p);
        }
    }
    for cand in [
        "/usr/lib/qt6/bin/sddm-greeter-qt6",
        "/usr/lib64/qt6/bin/sddm-greeter-qt6",
        "/usr/libexec/sddm-greeter-qt6",
        "/usr/bin/sddm-greeter-qt6",
        "/usr/bin/sddm-greeter",
    ] {
        let p = PathBuf::from(cand);
        if is_executable(&p) {
            return Some(p);
        }
    }
    if let Ok(entries) = fs::read_dir("/usr/lib") {
        for ent in entries.flatten() {
            let name = ent.file_name();
            if !name.to_string_lossy().ends_with("-linux-gnu") {
                continue;
            }
            let base = ent.path();
            for rel in [
                "libexec/sddm-greeter-qt6",
                "qt6/bin/sddm-greeter-qt6",
                "libexec/sddm-greeter",
            ] {
                let p = base.join(rel);
                if is_executable(&p) {
                    return Some(p);
                }
            }
        }
    }
    None
}

fn detect_sddm_service_state(init_sys: &str) -> (bool, bool) {
    if init_sys == "systemd" && which("systemctl").is_some() {
        let enabled = run_stdout("systemctl", &["is-enabled", "sddm"])
            .map(|s| s == "enabled" || s == "static")
            .unwrap_or(false);
        let active = run_stdout("systemctl", &["is-active", "sddm"])
            .map(|s| s == "active")
            .unwrap_or(false);
        return (enabled, active);
    }
    if init_sys == "openrc" {
        let dm_conf = fs::read_to_string("/etc/conf.d/display-manager").unwrap_or_default();
        let enabled = dm_conf.contains("sddm") || Path::new("/etc/runlevels/default/sddm").exists();
        let active = run_stdout("rc-status", &["-a"])
            .map(|out| {
                out.lines().any(|l| {
                    (l.contains("display-manager") || l.contains("sddm")) && l.contains("started")
                })
            })
            .unwrap_or(false);
        return (enabled, active);
    }
    if init_sys == "runit" || (Path::new("/etc/sv").is_dir() && Path::new("/var/service").is_dir())
    {
        let enabled = Path::new("/var/service/sddm").exists();
        let active = enabled
            && run_stdout("sv", &["status", "sddm"]).is_some_and(|out| out.starts_with("run:"));
        return (enabled, active);
    }
    (false, false)
}

fn sddm_data_dir() -> PathBuf {
    env::var_os("XDG_DATA_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/share"))
}

fn read_repo_path() -> Option<PathBuf> {
    let raw = fs::read_to_string(config_dir().join("quickshell/repo-source.json")).ok()?;
    let val = json::parse(&raw).ok()?;
    let repo = val.get_str("repoPath")?.trim();
    if repo.is_empty() {
        None
    } else {
        Some(PathBuf::from(repo))
    }
}

fn find_aurora_theme_source() -> Option<PathBuf> {
    let mut cands = Vec::new();
    if let Some(repo) = read_repo_path() {
        cands.push(repo.join("system/sddm-theme/aurora-island"));
    }
    cands.push(config_dir().join("quickshell/sddm-theme/aurora-island"));
    cands.push(PathBuf::from("/usr/share/sddm/themes/aurora-island"));
    cands.push(PathBuf::from(
        "/run/current-system/sw/share/sddm/themes/aurora-island",
    ));
    cands
        .into_iter()
        .find(|d| d.join("Main.qml").is_file() && d.join("metadata.desktop").is_file())
}

fn find_aurora_font_roots() -> Vec<PathBuf> {
    let mut roots = Vec::new();
    if let Some(repo) = read_repo_path() {
        let rf = repo.join("fonts");
        if rf.is_dir() {
            roots.push(rf);
        }
    }
    let user_fonts = sddm_data_dir().join("fonts");
    if user_fonts.is_dir() {
        roots.push(user_fonts);
    }
    let sys_fonts = PathBuf::from("/usr/share/sddm/themes/aurora-island/fonts");
    if sys_fonts.is_dir() {
        roots.push(sys_fonts);
    }
    roots
}

fn collect_aurora_font_files() -> Vec<PathBuf> {
    const WANTED: &[(&str, &str)] = &[
        ("IBMPlexSans", "IBMPlexSans-Regular.ttf"),
        ("IBMPlexSans", "IBMPlexSans-Medium.ttf"),
        ("IBMPlexSans", "IBMPlexSans-SemiBold.ttf"),
        ("IBMPlexSans", "IBMPlexSans-Bold.ttf"),
        ("IBMPlexMono", "IBMPlexMono-Bold.ttf"),
        ("JetBrainsMono", "JetBrainsMono-Regular.ttf"),
        ("JetBrainsMono", "JetBrainsMono-Bold.ttf"),
        ("SymbolsNerdFont", "SymbolsNerdFont-Regular.ttf"),
    ];
    let roots = find_aurora_font_roots();
    let mut out = Vec::new();
    for (family, file) in WANTED {
        for root in &roots {
            let nested = root.join(family).join(file);
            if nested.is_file() {
                out.push(nested);
                break;
            }
            let flat = root.join(file);
            if flat.is_file() {
                out.push(flat);
                break;
            }
        }
    }
    out
}

pub fn detect_pkg_mgr_kind() -> Option<&'static str> {
    [
        "pacman",
        "dnf5",
        "dnf",
        "apt-get",
        "emerge",
        "zypper",
        "xbps-install",
    ]
    .into_iter()
    .find(|&mgr| which(mgr).is_some())
}

pub fn pkg_install_shell_snippet(mgr: &str) -> Option<&'static str> {
    match mgr {
        "pacman" => Some("pacman -S --needed --noconfirm sddm qt6-declarative qt6-svg qt6-5compat qt6-wayland"),
        "dnf5" => Some("dnf5 install -y --skip-unavailable sddm qt6-qtdeclarative qt6-qtsvg qt6-qt5compat qt6-qtwayland"),
        "dnf" => Some("dnf install -y --skip-broken sddm qt6-qtdeclarative qt6-qtsvg qt6-qt5compat qt6-qtwayland"),
        "apt-get" => Some("DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends sddm qt6-wayland qml6-module-qtquick qml6-module-qtquick-controls qml6-module-qtquick-layouts qml6-module-qtquick-window qml6-module-qt5compat-graphicaleffects qt6-svg-plugins"),
        "emerge" => Some("emerge --noreplace --autounmask=y --autounmask-write=y --autounmask-continue=y x11-misc/sddm dev-qt/qtdeclarative dev-qt/qtsvg dev-qt/qt5compat"),
        "zypper" => Some("zypper --non-interactive install --no-recommends sddm qt6-declarative-imports qt6-svg qt6-qt5compat-imports"),
        "xbps-install" => Some("xbps-install -Sy sddm qt6-declarative qt6-svg qt6-5compat"),
        _ => None,
    }
}

fn is_running_as_root() -> bool {
    run_stdout("id", &["-u"]).as_deref() == Some("0")
}

fn resolve_aurora_theme_dir(themes: &[ThemeInfo]) -> Option<ThemeInfo> {
    themes
        .iter()
        .find(|t| t.id == "aurora-island")
        .or_else(|| themes.iter().find(|t| t.id == "mango-island"))
        .cloned()
}

fn print_status_json(action_msg: &str) {
    let themes = discover_themes();
    let cfg = read_sddm_config();
    let sessions = discover_sessions();
    let (init_sys, _, _) = detect_init_and_seat();
    let (service_enabled, service_active) = detect_sddm_service_state(init_sys);
    let nixos = Path::new("/etc/NIXOS").is_file();
    let sddm_bin = find_sddm_bin();
    let greeter_bin = find_greeter_bin();
    let pkg_mgr = detect_pkg_mgr_kind().unwrap_or("");
    let can_install_sddm = !nixos && !pkg_mgr.is_empty();
    let can_install_theme = !nixos && find_aurora_theme_source().is_some();
    let aurora_theme = resolve_aurora_theme_dir(&themes);

    let aurora_installed = aurora_theme.is_some();
    let aurora_writable = aurora_theme.as_ref().is_some_and(|t| t.is_writable);
    let aurora_nix_store = aurora_theme.as_ref().is_some_and(|t| t.nix_store);
    let aurora_dir = aurora_theme
        .as_ref()
        .map(|t| t.dir.clone())
        .unwrap_or_else(|| "/usr/share/sddm/themes/aurora-island".to_string());
    let aurora_id = aurora_theme
        .as_ref()
        .map(|t| t.id.clone())
        .unwrap_or_else(|| "aurora-island".to_string());
    let aurora_active = cfg.current_theme == aurora_id || cfg.current_theme == "aurora-island";

    let aurora_conf_txt =
        fs::read_to_string(Path::new(&aurora_dir).join("theme.conf")).unwrap_or_default();
    let aurora_conf = parse_aurora_theme_conf(&aurora_conf_txt);

    let mut o = JsonOut::with_capacity(4096);
    o.obj_start();
    o.kv_bool("ok", true);
    o.kv_bool("sddmInstalled", sddm_bin.is_some());
    o.kv_bool("serviceEnabled", service_enabled);
    o.kv_bool("serviceActive", service_active);
    o.kv_str("initSystem", init_sys);
    o.kv_bool("nixos", nixos);
    o.kv_bool("hasPkexec", which("pkexec").is_some());
    o.kv_bool("canPreview", greeter_bin.is_some());
    o.kv_bool("canInstallSddm", can_install_sddm);
    o.kv_bool("canInstallTheme", can_install_theme);
    o.kv_str("pkgManager", pkg_mgr);
    o.kv_str(
        "greeterBin",
        &greeter_bin
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default(),
    );

    // Backwards-compatible top-level flags (sync-sddm-theme.sh --status)
    o.kv_bool("installed", aurora_installed);
    o.kv_bool("writable", aurora_writable);
    o.kv_bool("active", aurora_active);
    o.kv_str("theme", &aurora_id);
    o.kv_bool("nixStore", aurora_nix_store);
    o.kv_str("auroraDir", &aurora_dir);

    o.kv_str("currentTheme", &cfg.current_theme);
    o.kv_str(
        "displayServer",
        if cfg.display_server.is_empty() {
            "auto"
        } else {
            &cfg.display_server
        },
    );
    o.kv_str(
        "numlock",
        if cfg.numlock.is_empty() {
            "none"
        } else {
            &cfg.numlock
        },
    );
    o.kv_str("cursorTheme", &cfg.cursor_theme);
    o.kv_str("cursorSize", &cfg.cursor_size);
    o.kv_str("autologinUser", &cfg.autologin_user);
    o.kv_str("autologinSession", &cfg.autologin_session);
    o.kv_str("actionMsg", action_msg);

    o.key("auroraConfig");
    o.obj_start();
    o.kv_str("layout", &aurora_conf.layout);
    o.kv_str("bgMode", &aurora_conf.bg_mode);
    o.kv_f64("scrimOpacity", aurora_conf.scrim_opacity, 2);
    o.kv_f64("cardOpacity", aurora_conf.card_opacity, 2);
    o.kv_bool("showClock", aurora_conf.show_clock);
    o.kv_bool("showDate", aurora_conf.show_date);
    o.kv_bool("showGreeting", aurora_conf.show_greeting);
    o.kv_str("customGreeting", &aurora_conf.custom_greeting);
    o.kv_bool("clock24h", aurora_conf.clock24h);
    o.kv_u64("radius", aurora_conf.radius);
    o.kv_str("background", &aurora_conf.background);
    o.obj_end();

    o.key("themes");
    o.arr_start();
    for t in &themes {
        o.obj_start();
        o.kv_str("id", &t.id);
        o.kv_str("name", &t.name);
        o.kv_str("description", &t.description);
        o.kv_str("author", &t.author);
        o.kv_str("version", &t.version);
        o.kv_str("dir", &t.dir);
        o.kv_str("previewPath", &t.preview_path);
        o.kv_bool("isAurora", t.is_aurora);
        o.kv_bool("isWritable", t.is_writable);
        o.kv_bool("nixStore", t.nix_store);
        o.kv_bool("isCurrent", cfg.current_theme == t.id);
        o.obj_end();
    }
    o.arr_end();

    o.key("sessions");
    o.arr_start();
    for s in &sessions {
        o.obj_start();
        o.kv_str("id", &s.id);
        o.kv_str("name", &s.name);
        o.kv_str("type", &s.session_type);
        o.obj_end();
    }
    o.arr_end();

    o.obj_end();
    println!("{}", o.finish());
}

fn print_nixos_guard(snippet: &str, msg: &str) {
    let mut o = JsonOut::new();
    o.obj_start();
    o.kv_bool("ok", false);
    o.kv_bool("nixos", true);
    o.kv_str("snippet", snippet);
    o.kv_str("error", msg);
    o.obj_end();
    println!("{}", o.finish());
}

fn write_system_dropin(content: &str, remove_legacy: bool) -> Result<(), String> {
    let dropin = Path::new(DROPIN_PATH);
    let legacy = Path::new(LEGACY_DROPIN_PATH);
    let can_direct = dropin
        .parent()
        .is_some_and(|p| p.exists() && fs::metadata(p).is_ok_and(|m| !m.permissions().readonly()))
        && fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(false)
            .open(dropin)
            .is_ok();

    if can_direct {
        atomic_write(dropin, content.as_bytes(), 0o644)?;
        if remove_legacy && legacy.exists() {
            let _ = fs::remove_file(legacy);
        }
        return Ok(());
    }

    let pkexec = which("pkexec").ok_or_else(|| {
        "Administrator privileges required (pkexec not found). Run as root or install polkit."
            .to_string()
    })?;

    let script = if remove_legacy {
        "mkdir -p /etc/sddm.conf.d && tmp=$(mktemp /etc/sddm.conf.d/.99-aurora.XXXXXX) && cat > \"$tmp\" && chmod 644 \"$tmp\" && mv -f \"$tmp\" /etc/sddm.conf.d/99-aurora-shell.conf && rm -f /etc/sddm.conf.d/99-mango-island.conf"
    } else {
        "mkdir -p /etc/sddm.conf.d && tmp=$(mktemp /etc/sddm.conf.d/.99-aurora.XXXXXX) && cat > \"$tmp\" && chmod 644 \"$tmp\" && mv -f \"$tmp\" /etc/sddm.conf.d/99-aurora-shell.conf"
    };

    let mut child = Command::new(pkexec)
        .args(["sh", "-c", script])
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Failed invoking pkexec: {e}"))?;

    if let Some(mut stdin) = child.stdin.take() {
        stdin
            .write_all(content.as_bytes())
            .map_err(|e| format!("Failed writing SDDM config to pkexec: {e}"))?;
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("Failed waiting for pkexec: {e}"))?;

    if out.status.success() {
        Ok(())
    } else {
        let code = out.status.code().unwrap_or(1);
        if code == 126 || code == 127 {
            Err("Authentication cancelled".to_string())
        } else {
            let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
            Err(if err.is_empty() {
                format!("Failed updating {DROPIN_PATH} (exit {code})")
            } else {
                err
            })
        }
    }
}

fn cmd_set_theme(args: &[String]) -> Result<(), String> {
    let raw = args
        .first()
        .ok_or_else(|| "Usage: aurora-backend sddm set-theme <theme-id>".to_string())?;
    let theme_id = sanitize_theme_id(raw).ok_or_else(|| "Invalid SDDM theme ID".to_string())?;
    let themes = discover_themes();
    if !themes.iter().any(|t| t.id == theme_id) {
        return Err(format!("SDDM theme '{theme_id}' is not installed"));
    }
    if Path::new("/etc/NIXOS").is_file() {
        print_nixos_guard(
            &format!("services.displayManager.sddm.theme = \"{theme_id}\";"),
            "NixOS manages /etc/sddm.conf.d declaratively. Add this option to configuration.nix and rebuild:",
        );
        return Ok(());
    }
    let existing = fs::read_to_string(DROPIN_PATH).unwrap_or_default();
    let updated = update_ini_text(&existing, "Theme", &[("Current", Some(&theme_id))]);
    write_system_dropin(&updated, true)?;
    print_status_json(&format!("Active SDDM theme set to '{theme_id}'"));
    Ok(())
}

pub fn normalize_config_key(raw: &str) -> String {
    raw.trim().to_ascii_lowercase()
}

fn cmd_set_config(args: &[String]) -> Result<(), String> {
    if args.len() < 2 {
        return Err("Usage: aurora-backend sddm set-config <key> <value>".to_string());
    }
    let raw_key = args[0].trim();
    let key = normalize_config_key(raw_key);
    let val = args[1].trim();
    if Path::new("/etc/NIXOS").is_file() {
        let snippet = match key.as_str() {
            "numlock" => format!(
                "services.displayManager.sddm.autoNumlock = {};",
                val == "on"
            ),
            "displayserver" => format!(
                "services.displayManager.sddm.wayland.enable = {};",
                val != "x11"
            ),
            "autologinuser" if !val.is_empty() => format!(
                "services.displayManager.autoLogin = {{ enable = true; user = \"{val}\"; }};"
            ),
            "autologinuser" => "services.displayManager.autoLogin.enable = false;".to_string(),
            _ => "services.displayManager.sddm.enable = true;".to_string(),
        };
        print_nixos_guard(
            &snippet,
            "NixOS manages SDDM system configuration declaratively:",
        );
        return Ok(());
    }

    let existing = fs::read_to_string(DROPIN_PATH).unwrap_or_default();
    let updated = match key.as_str() {
        "numlock" => {
            if !matches!(val, "on" | "off" | "none") {
                return Err("numlock must be 'on', 'off', or 'none'".to_string());
            }
            update_ini_text(&existing, "General", &[("Numlock", Some(val))])
        }
        "displayserver" => {
            if !matches!(val, "wayland" | "x11" | "auto") {
                return Err("displayServer must be 'wayland', 'x11', or 'auto'".to_string());
            }
            let opt = if val == "auto" { None } else { Some(val) };
            update_ini_text(&existing, "General", &[("DisplayServer", opt)])
        }
        "cursortheme" => {
            if val.is_empty() {
                update_ini_text(&existing, "Theme", &[("CursorTheme", None)])
            } else {
                let clean = sanitize_simple_token(val, 80)
                    .ok_or_else(|| "Invalid cursorTheme name".to_string())?;
                update_ini_text(&existing, "Theme", &[("CursorTheme", Some(&clean))])
            }
        }
        "cursorsize" => {
            let n: u64 = val
                .parse()
                .map_err(|_| "cursorSize must be a number".to_string())?;
            let clamped = n.clamp(16, 64).to_string();
            update_ini_text(&existing, "Theme", &[("CursorSize", Some(&clamped))])
        }
        "autologinuser" => {
            if val.is_empty() {
                update_ini_text(&existing, "Autologin", &[("User", None), ("Session", None)])
            } else {
                let user = sanitize_simple_token(val, 48)
                    .ok_or_else(|| "Invalid username for autologin".to_string())?;
                update_ini_text(&existing, "Autologin", &[("User", Some(&user))])
            }
        }
        "autologinsession" => {
            if val.is_empty() {
                update_ini_text(&existing, "Autologin", &[("Session", None)])
            } else {
                let sess = sanitize_simple_token(val, 80)
                    .ok_or_else(|| "Invalid session identifier".to_string())?;
                update_ini_text(&existing, "Autologin", &[("Session", Some(&sess))])
            }
        }
        _ => return Err(format!("Unsupported SDDM config key '{raw_key}'")),
    };

    write_system_dropin(&updated, false)?;
    print_status_json(&format!("Updated SDDM {raw_key}"));
    Ok(())
}

fn cmd_preview(args: &[String]) -> Result<(), String> {
    let themes = discover_themes();
    let cfg = read_sddm_config();
    let target_id = if let Some(raw) = args.first().filter(|s| !s.trim().is_empty()) {
        sanitize_theme_id(raw).ok_or_else(|| "Invalid SDDM theme ID".to_string())?
    } else if !cfg.current_theme.is_empty() {
        cfg.current_theme
    } else {
        "aurora-island".to_string()
    };

    let theme = themes
        .iter()
        .find(|t| t.id == target_id)
        .ok_or_else(|| format!("SDDM theme '{target_id}' not found"))?;
    let greeter = find_greeter_bin()
        .ok_or_else(|| "Neither sddm-greeter-qt6 nor sddm-greeter is installed".to_string())?;

    Command::new(&greeter)
        .args(["--test-mode", "--theme", &theme.dir])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("Failed launching SDDM preview: {e}"))?;

    let mut o = JsonOut::new();
    o.obj_start();
    o.kv_bool("ok", true);
    o.kv_str("theme", &theme.id);
    o.obj_end();
    println!("{}", o.finish());
    Ok(())
}

fn cmd_enable_service() -> Result<(), String> {
    if Path::new("/etc/NIXOS").is_file() {
        print_nixos_guard(
            "programs.aurora-shell.sddm.enable = true;",
            "Enable SDDM declaratively in NixOS:",
        );
        return Ok(());
    }
    let (init_sys, _, _) = detect_init_and_seat();
    let run_priv = |args: &[&str]| -> Result<(), String> {
        let mut cmd = if is_running_as_root() {
            let mut c = Command::new(args[0]);
            c.args(&args[1..]);
            c
        } else if let Some(pk) = which("pkexec") {
            let mut c = Command::new(pk);
            c.args(args);
            c
        } else {
            return Err("pkexec unavailable to enable SDDM service".to_string());
        };
        let out = cmd
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .output()
            .map_err(|e| format!("Failed invoking {}: {e}", args[0]))?;
        if out.status.success() {
            Ok(())
        } else {
            let code = out.status.code().unwrap_or(1);
            if code == 126 || code == 127 {
                return Err("Authentication cancelled".to_string());
            }
            let msg = String::from_utf8_lossy(&out.stderr).trim().to_string();
            Err(if msg.is_empty() {
                "Failed enabling SDDM service".to_string()
            } else {
                msg
            })
        }
    };

    if init_sys == "systemd" {
        if Path::new("/etc/X11/default-display-manager").exists()
            || Path::new("/etc/debian_version").exists()
        {
            run_priv(&[
                "sh",
                "-c",
                "sddm_bin=$(command -v sddm || echo /usr/bin/sddm) && mkdir -p /etc/X11 && printf '%s\\n' \"$sddm_bin\" > /etc/X11/default-display-manager && systemctl enable --force sddm",
            ])?;
        } else {
            run_priv(&["systemctl", "enable", "--force", "sddm"])?;
        }
    } else if init_sys == "openrc" {
        run_priv(&[
            "sh",
            "-c",
            "if [ -f /etc/conf.d/display-manager ] && grep -q '^DISPLAYMANAGER=' /etc/conf.d/display-manager; then sed -i 's/^DISPLAYMANAGER=.*/DISPLAYMANAGER=\"sddm\"/' /etc/conf.d/display-manager; else mkdir -p /etc/conf.d && printf 'DISPLAYMANAGER=\"sddm\"\\n' >> /etc/conf.d/display-manager; fi && if [ -x /etc/init.d/display-manager ]; then rc-update add display-manager default; elif [ -x /etc/init.d/sddm ]; then rc-update add sddm default; fi",
        ])?;
    } else if init_sys == "runit"
        || (Path::new("/etc/sv/sddm").is_dir() && Path::new("/var/service").is_dir())
    {
        run_priv(&["ln", "-sfn", "/etc/sv/sddm", "/var/service/sddm"])?;
    } else {
        return Err("Unsupported init system for automatic SDDM activation".to_string());
    }
    print_status_json("Enabled SDDM display manager service");
    Ok(())
}

fn files_identical(a: &Path, b: &Path) -> bool {
    let (Ok(mut fa), Ok(mut fb)) = (File::open(a), File::open(b)) else {
        return false;
    };
    let (Ok(ma), Ok(mb)) = (fa.metadata(), fb.metadata()) else {
        return false;
    };
    if ma.len() != mb.len() || ma.len() == 0 {
        return false;
    }
    let mut bufa = [0u8; 32768];
    let mut bufb = [0u8; 32768];
    loop {
        let na = fa.read(&mut bufa).unwrap_or(0);
        let nb = fb.read(&mut bufb).unwrap_or(0);
        if na != nb {
            return false;
        }
        if na == 0 {
            return true;
        }
        if bufa[..na] != bufb[..nb] {
            return false;
        }
    }
}

fn copy_bg_safe(src: &Path, dst: &Path) -> Result<(), String> {
    if files_identical(src, dst) {
        return Ok(());
    }
    let data = fs::read(src).map_err(|e| format!("Failed reading background image: {e}"))?;
    if let Some(parent) = dst.parent() {
        let probe = parent.join(format!(".tmp_bg_p_{}", std::process::id()));
        if fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&probe)
            .is_ok()
        {
            let _ = fs::remove_file(&probe);
            return atomic_write(dst, &data, 0o644);
        }
    }
    if dst.exists() {
        let mut f = fs::OpenOptions::new()
            .write(true)
            .truncate(true)
            .open(dst)
            .map_err(|e| format!("Cannot write SDDM background: {e}"))?;
        f.write_all(&data)
            .map_err(|e| format!("Failed writing SDDM background: {e}"))?;
        return Ok(());
    }
    Err("SDDM theme directory is not writable".to_string())
}

fn write_conf_safe(dst: &Path, content: &str) -> Result<(), String> {
    if let Some(parent) = dst.parent() {
        let probe = parent.join(format!(".tmp_c_p_{}", std::process::id()));
        if fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&probe)
            .is_ok()
        {
            let _ = fs::remove_file(&probe);
            return atomic_write(dst, content.as_bytes(), 0o644);
        }
    }
    if dst.exists() {
        let mut f = fs::OpenOptions::new()
            .write(true)
            .truncate(true)
            .open(dst)
            .map_err(|e| format!("Cannot write {}: {e}", dst.display()))?;
        f.write_all(content.as_bytes())
            .map_err(|e| format!("Failed writing {}: {e}", dst.display()))?;
        let _ = fs::set_permissions(dst, fs::Permissions::from_mode(0o644));
        return Ok(());
    }
    Err("SDDM theme directory is not writable".to_string())
}

fn read_json_obj(path: &Path) -> JsonVal {
    fs::read_to_string(path)
        .ok()
        .and_then(|raw| json::parse(&raw).ok())
        .unwrap_or(JsonVal::Null)
}

fn expand_raw_file_path(raw: &str) -> Option<PathBuf> {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed.contains('\0') {
        return None;
    }
    let home = crate::util::home_dir();
    let cand = if let Some(rest) = trimmed.strip_prefix("~/") {
        home.join(rest)
    } else if let Some(rest) = trimmed.strip_prefix("$HOME/") {
        home.join(rest)
    } else {
        PathBuf::from(trimmed)
    };
    let norm = normalize_lexical(&cand);
    if norm.is_file() {
        Some(norm)
    } else {
        None
    }
}

pub fn render_aurora_theme_conf(colors: &JsonVal, prefs: &JsonVal, bg_value: &str) -> String {
    let jstr = |val: &JsonVal, key: &str, fb: &str| -> String {
        val.get_str(key)
            .map(|s| s.trim())
            .filter(|s| !s.is_empty())
            .unwrap_or(fb)
            .to_string()
    };
    let font = jstr(prefs, "uiFontFamily", "IBM Plex Sans").replace(['\n', '\r'], " ");
    let mono_font = jstr(prefs, "monoFontFamily", "IBM Plex Mono").replace(['\n', '\r'], " ");
    let clock24h = prefs.get_bool("clock24h").unwrap_or(true);
    let reduced = prefs.get_bool("reducedMotion").unwrap_or(false);
    let is_dark = colors.get_bool("isDark").unwrap_or(true);
    let radius_scale = prefs.get_f64("uiRadiusScale").unwrap_or(1.0);
    let radius = ((28.0 * radius_scale).round() as i64).clamp(0, 36);

    let layout_raw = jstr(prefs, "sddmLayout", "island");
    let layout = if matches!(layout_raw.as_str(), "island" | "split" | "minimal") {
        layout_raw
    } else {
        "island".to_string()
    };
    let bg_mode_raw = jstr(prefs, "sddmBgMode", "wallpaper").to_ascii_lowercase();
    let bg_mode = if bg_mode_raw == "none" {
        "solid".to_string()
    } else if matches!(bg_mode_raw.as_str(), "wallpaper" | "custom" | "solid") {
        bg_mode_raw
    } else {
        "wallpaper".to_string()
    };
    let scrim_op = prefs
        .get_f64("sddmScrimOpacity")
        .unwrap_or(0.68)
        .clamp(0.15, 0.92);
    let card_op = prefs
        .get_f64("sddmCardOpacity")
        .unwrap_or(0.84)
        .clamp(0.45, 0.98);
    let show_clock = prefs.get_bool("sddmShowClock").unwrap_or(true);
    let show_date = prefs.get_bool("sddmShowDate").unwrap_or(true);
    let show_greeting = prefs.get_bool("sddmShowGreeting").unwrap_or(true);
    let custom_greeting = prefs
        .get_str("sddmCustomGreeting")
        .unwrap_or("")
        .trim()
        .replace(['\n', '\r'], " ");

    let lines = [
        "[General]".to_string(),
        format!("background={bg_value}"),
        format!("bgMode={bg_mode}"),
        format!("layout={layout}"),
        format!("scrimOpacity={scrim_op:.2}"),
        format!("cardOpacity={card_op:.2}"),
        format!("showClock={show_clock}"),
        format!("showDate={show_date}"),
        format!("showGreeting={show_greeting}"),
        format!("customGreeting={custom_greeting}"),
        format!("font={font}"),
        format!("monoFont={mono_font}"),
        "iconFont=Symbols Nerd Font".to_string(),
        format!("clock24h={clock24h}"),
        format!("isDark={is_dark}"),
        format!("reducedMotion={reduced}"),
        format!("radius={radius}"),
        format!("primary={}", jstr(colors, "primary", "#cba6f7")),
        format!("onPrimary={}", jstr(colors, "onPrimary", "#11111b")),
        format!("secondary={}", jstr(colors, "secondary", "#89b4fa")),
        format!("surface={}", jstr(colors, "surface", "#1e1e2e")),
        format!(
            "surfaceLowest={}",
            jstr(colors, "surfaceContainerLowest", "#11111b")
        ),
        format!("cardBg={}", jstr(colors, "surfaceContainerHigh", "#313244")),
        format!("fgSurface={}", jstr(colors, "onSurface", "#cdd6f4")),
        format!(
            "fgSurfaceVariant={}",
            jstr(colors, "onSurfaceVariant", "#a6adc8")
        ),
        format!("outline={}", jstr(colors, "outline", "#6c7086")),
        format!(
            "outlineVariant={}",
            jstr(colors, "outlineVariant", "#313244")
        ),
        format!("error={}", jstr(colors, "error", "#f38ba8")),
        format!("onError={}", jstr(colors, "onError", "#11111b")),
        format!("success={}", jstr(colors, "success", "#a6e3a1")),
        format!("warning={}", jstr(colors, "warning", "#f9e2af")),
        String::new(),
    ];
    lines.join("\n")
}

enum SyncOutcome {
    Synced,
    NixSkipped,
    Skipped(&'static str),
}

fn sync_aurora_theme_files(force: bool) -> Result<SyncOutcome, String> {
    if Path::new("/etc/NIXOS").is_file() {
        return Ok(SyncOutcome::NixSkipped);
    }
    let themes = discover_themes();
    let Some(aurora) = resolve_aurora_theme_dir(&themes) else {
        return Ok(SyncOutcome::Skipped("aurora-island not installed"));
    };
    if aurora.nix_store || !aurora.is_writable {
        return Ok(SyncOutcome::Skipped("theme directory not writable"));
    }

    let qs_dir = config_dir().join("quickshell");
    let colors = read_json_obj(&qs_dir.join("colors.json"));
    let state = read_json_obj(&qs_dir.join("theme-state.json"));
    let prefs = read_json_obj(&qs_dir.join("shell-prefs.json"));

    let auto_sync = prefs.get_bool("sddmAutoSync").unwrap_or(true);
    if !force && !auto_sync {
        return Ok(SyncOutcome::Skipped("sddmAutoSync disabled"));
    }

    let theme_dir = Path::new(&aurora.dir);
    let bg_dst = theme_dir.join("background.img");
    let bg_mode = prefs
        .get_str("sddmBgMode")
        .unwrap_or("wallpaper")
        .trim()
        .to_ascii_lowercase();

    let bg_value = match bg_mode.as_str() {
        "none" | "solid" => String::new(),
        "custom" => {
            let custom_raw = prefs.get_str("sddmCustomBg").unwrap_or("");
            if let Some(src) = expand_raw_file_path(custom_raw) {
                let _ = copy_bg_safe(&src, &bg_dst);
                if bg_dst.is_file() && fs::metadata(&bg_dst).is_ok_and(|m| m.len() > 0) {
                    "background.img".to_string()
                } else {
                    String::new()
                }
            } else {
                String::new()
            }
        }
        _ => {
            let wp_raw = state.get_str("wallpaper").unwrap_or("");
            if let Some(src) = expand_raw_file_path(wp_raw) {
                let _ = copy_bg_safe(&src, &bg_dst);
            }
            if bg_dst.is_file() && fs::metadata(&bg_dst).is_ok_and(|m| m.len() > 0) {
                "background.img".to_string()
            } else {
                String::new()
            }
        }
    };

    let conf_txt = render_aurora_theme_conf(&colors, &prefs, &bg_value);
    write_conf_safe(&theme_dir.join("theme.conf"), &conf_txt)?;
    Ok(SyncOutcome::Synced)
}

fn cmd_sync(args: &[String]) -> Result<(), String> {
    let force = args.iter().any(|a| a == "--force");
    match sync_aurora_theme_files(force)? {
        SyncOutcome::NixSkipped => {
            println!("{{\"ok\":true,\"skipped\":true,\"nixos\":true}}");
        }
        SyncOutcome::Skipped(reason) => {
            let mut o = JsonOut::new();
            o.obj_start();
            o.kv_bool("ok", true);
            o.kv_bool("skipped", true);
            o.kv_str("reason", reason);
            o.obj_end();
            println!("{}", o.finish());
        }
        SyncOutcome::Synced => {
            print_status_json("Synced Aurora Island SDDM theme");
        }
    }
    Ok(())
}

fn cmd_install(install_pkg_and_enable: bool) -> Result<(), String> {
    if Path::new("/etc/NIXOS").is_file() {
        print_nixos_guard(
            "programs.aurora-shell.sddm.enable = true;\n# Or manually:\nservices.displayManager.sddm = {\n  enable = true;\n  wayland.enable = true;\n  theme = \"aurora-island\";\n};",
            "NixOS manages SDDM packages and /usr/share/sddm/themes declaratively:",
        );
        return Ok(());
    }

    let raw_user = env::var("SUDO_USER")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .or_else(|| env::var("USER").ok().filter(|s| !s.trim().is_empty()))
        .or_else(|| run_stdout("id", &["-un"]))
        .unwrap_or_default();
    let target_user = sanitize_simple_token(&raw_user, 48)
        .ok_or_else(|| "Unable to determine valid target username".to_string())?;

    let need_pkg = install_pkg_and_enable && find_sddm_bin().is_none();
    let pkg_snippet = if need_pkg {
        let mgr = detect_pkg_mgr_kind().ok_or_else(|| {
            "Supported package manager not detected; install 'sddm' manually, then click 'Install / Repair Theme Only'.".to_string()
        })?;
        pkg_install_shell_snippet(mgr).unwrap_or("true")
    } else {
        "true"
    };

    let theme_src = find_aurora_theme_source();
    if !install_pkg_and_enable && theme_src.is_none() {
        return Err(
            "Aurora Island theme source files not found in repo or ~/.config/quickshell/sddm-theme"
                .to_string(),
        );
    }

    let font_files = collect_aurora_font_files();
    let existing = fs::read_to_string(DROPIN_PATH).unwrap_or_default();
    let updated_dropin = update_ini_text(&existing, "Theme", &[("Current", Some("aurora-island"))]);

    let script = format!(
        r#"set -eu
target_user="$1"
theme_src="$2"
enable_svc="$3"
shift 3

{pkg_snippet}

if [ -n "$theme_src" ] && [ -d "$theme_src" ]; then
  dst="/usr/share/sddm/themes/aurora-island"
  mkdir -p "$dst/fonts"
  src_real="$(readlink -f "$theme_src" 2>/dev/null || echo "$theme_src")"
  dst_real="$(readlink -f "$dst" 2>/dev/null || echo "$dst")"
  for f in metadata.desktop Main.qml; do
    if [ -f "$theme_src/$f" ]; then
      if [ "$src_real" != "$dst_real" ]; then
        install -Dm644 "$theme_src/$f" "$dst/$f"
      else
        chmod 644 "$dst/$f"
      fi
    fi
  done
  if [ ! -f "$dst/theme.conf" ]; then
    if [ -f "$theme_src/theme.conf" ]; then
      install -Dm644 "$theme_src/theme.conf" "$dst/theme.conf"
    else
      touch "$dst/theme.conf"
    fi
  fi
  for fp in "$@"; do
    if [ -n "$fp" ] && [ -f "$fp" ]; then
      bn="$(basename "$fp")"
      fp_real="$(readlink -f "$fp" 2>/dev/null || echo "$fp")"
      out_real="$(readlink -f "$dst/fonts/$bn" 2>/dev/null || echo "$dst/fonts/$bn")"
      if [ "$fp_real" != "$out_real" ]; then
        install -Dm644 "$fp" "$dst/fonts/$bn"
      fi
    fi
  done
  touch "$dst/background.img"
  chmod 644 "$dst/theme.conf" "$dst/background.img"
  chown "$target_user" "$dst/theme.conf" "$dst/background.img"
fi

mkdir -p /etc/sddm.conf.d
tmp="$(mktemp /etc/sddm.conf.d/.99-aurora.XXXXXX)"
cat > "$tmp"
chmod 644 "$tmp"
mv -f "$tmp" /etc/sddm.conf.d/99-aurora-shell.conf
rm -f /etc/sddm.conf.d/99-mango-island.conf

if [ "$enable_svc" = "1" ]; then
  if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    systemctl enable --force sddm
  elif command -v rc-update >/dev/null 2>&1; then
    if [ -f /etc/conf.d/display-manager ] && grep -q '^DISPLAYMANAGER=' /etc/conf.d/display-manager; then
      sed -i 's/^DISPLAYMANAGER=.*/DISPLAYMANAGER="sddm"/' /etc/conf.d/display-manager
    else
      mkdir -p /etc/conf.d
      printf 'DISPLAYMANAGER="sddm"\n' >> /etc/conf.d/display-manager
    fi
    if [ -x /etc/init.d/display-manager ]; then
      rc-update add display-manager default
    elif [ -x /etc/init.d/sddm ]; then
      rc-update add sddm default
    fi
  elif [ -d /etc/sv/sddm ] && [ -d /var/service ]; then
    ln -sfn /etc/sv/sddm /var/service/sddm
  fi
fi
"#
    );

    let mut args_vec: Vec<String> = Vec::new();
    let program: PathBuf;
    if is_running_as_root() {
        program = PathBuf::from("sh");
    } else if let Some(pk) = which("pkexec") {
        program = pk;
        args_vec.push("sh".to_string());
    } else {
        return Err(
            "Administrator privileges required (pkexec not found). Run as root or install polkit."
                .to_string(),
        );
    }

    args_vec.push("-c".to_string());
    args_vec.push(script);
    args_vec.push("aurora-sddm-install".to_string());
    args_vec.push(target_user);
    args_vec.push(
        theme_src
            .as_ref()
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default(),
    );
    args_vec.push(if install_pkg_and_enable { "1" } else { "0" }.to_string());
    for fp in &font_files {
        args_vec.push(fp.to_string_lossy().into_owned());
    }

    let mut child = Command::new(&program)
        .args(&args_vec)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("Failed launching SDDM installer: {e}"))?;

    if let Some(mut stdin) = child.stdin.take() {
        stdin
            .write_all(updated_dropin.as_bytes())
            .map_err(|e| format!("Failed writing SDDM configuration: {e}"))?;
    }

    let out = child
        .wait_with_output()
        .map_err(|e| format!("Failed waiting for SDDM installer: {e}"))?;

    if !out.status.success() {
        let code = out.status.code().unwrap_or(1);
        if code == 126 || code == 127 {
            return Err("Authentication cancelled".to_string());
        }
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(if err.is_empty() {
            format!("SDDM installation failed (exit {code})")
        } else {
            err
        });
    }

    let _ = sync_aurora_theme_files(true);
    let msg = if install_pkg_and_enable {
        "Installed SDDM & Aurora Island theme and enabled SDDM service"
    } else {
        "Installed Aurora Island theme & live sync permissions"
    };
    print_status_json(msg);
    Ok(())
}

pub fn cmd_sddm(args: &[String]) -> Result<(), String> {
    let sub = args.first().map(String::as_str).unwrap_or("status");
    let rest = if args.len() > 1 { &args[1..] } else { &[] };
    match sub {
        "status" => {
            print_status_json("");
            Ok(())
        }
        "set-theme" => cmd_set_theme(rest),
        "set-config" => cmd_set_config(rest),
        "sync" => cmd_sync(rest),
        "preview" => cmd_preview(rest),
        "enable-service" => cmd_enable_service(),
        "install" => cmd_install(true),
        "install-theme" => cmd_install(false),
        other => Err(format!("Unknown sddm subcommand '{other}'")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn theme_id_validation() {
        assert_eq!(
            sanitize_theme_id("aurora-island"),
            Some("aurora-island".to_string())
        );
        assert_eq!(
            sanitize_theme_id("breeze_6.2"),
            Some("breeze_6.2".to_string())
        );
        assert_eq!(sanitize_theme_id("../evil"), None);
        assert_eq!(sanitize_theme_id("-flag"), None);
        assert_eq!(sanitize_theme_id("a/b"), None);
        assert_eq!(sanitize_theme_id("bad theme"), None);
    }

    #[test]
    fn ini_merge_and_metadata_parsing() {
        let base = "[General]\nNumlock=on\n\n[Theme]\nCurrent=breeze\n";
        let merged = update_ini_text(
            base,
            "Theme",
            &[
                ("Current", Some("aurora-island")),
                ("CursorTheme", Some("Bibata")),
            ],
        );
        assert!(merged.contains("[General]"));
        assert!(merged.contains("Numlock=on"));
        assert!(merged.contains("Current=aurora-island"));
        assert!(merged.contains("CursorTheme=Bibata"));
        assert!(!merged.contains("Current=breeze"));

        let cleared = update_ini_text(&merged, "Theme", &[("CursorTheme", None)]);
        assert!(!cleared.contains("CursorTheme"));

        let meta = "[SddmGreeterTheme]\nName=Aurora Island\nDescription=Synced login\nAuthor=AIharthi\nVersion=2.1\nScreenshot=preview.png\n";
        let (n, d, a, v, s) = parse_metadata_desktop(meta, "fallback");
        assert_eq!(n, "Aurora Island");
        assert_eq!(d, "Synced login");
        assert_eq!(a, "AIharthi");
        assert_eq!(v, "2.1");
        assert_eq!(s, "preview.png");
    }

    #[test]
    fn theme_conf_generation_and_parse() {
        let colors = json::parse(r##"{"isDark":true,"primary":"#89b4fa","onPrimary":"#11111b"}"##)
            .expect("colors json");
        let prefs = json::parse(
            r#"{"uiFontFamily":"IBM Plex Sans","sddmLayout":"split","sddmBgMode":"custom","sddmScrimOpacity":0.55,"sddmCardOpacity":0.90,"sddmShowDate":false,"sddmCustomGreeting":"Welcome Back"}"#,
        )
        .expect("prefs json");
        let txt = render_aurora_theme_conf(&colors, &prefs, "background.img");
        let parsed = parse_aurora_theme_conf(&txt);
        assert_eq!(parsed.layout, "split");
        assert_eq!(parsed.bg_mode, "custom");
        assert!((parsed.scrim_opacity - 0.55).abs() < 0.01);
        assert!((parsed.card_opacity - 0.90).abs() < 0.01);
        assert!(!parsed.show_date);
        assert_eq!(parsed.custom_greeting, "Welcome Back");
        assert_eq!(parsed.background, "background.img");

        let solid_prefs = json::parse(r#"{"sddmBgMode":"solid"}"#).expect("solid prefs");
        let solid_txt = render_aurora_theme_conf(&colors, &solid_prefs, "");
        assert_eq!(parse_aurora_theme_conf(&solid_txt).bg_mode, "solid");

        let none_prefs = json::parse(r#"{"sddmBgMode":"none"}"#).expect("none prefs");
        let none_txt = render_aurora_theme_conf(&colors, &none_prefs, "");
        assert_eq!(parse_aurora_theme_conf(&none_txt).bg_mode, "solid");
    }

    #[test]
    fn pkg_snippets_and_config_key_normalization() {
        for mgr in [
            "pacman",
            "dnf5",
            "dnf",
            "apt-get",
            "emerge",
            "zypper",
            "xbps-install",
        ] {
            let snip = pkg_install_shell_snippet(mgr).expect("known pkg mgr snippet");
            assert!(snip.contains("sddm"));
        }
        assert!(pkg_install_shell_snippet("unknown-mgr").is_none());

        assert_eq!(normalize_config_key("DisplayServer"), "displayserver");
        assert_eq!(normalize_config_key("displayServer"), "displayserver");
        assert_eq!(normalize_config_key("Numlock"), "numlock");
        assert_eq!(normalize_config_key("AutologinUser"), "autologinuser");
        assert_eq!(normalize_config_key("autologinSession"), "autologinsession");
    }
}
