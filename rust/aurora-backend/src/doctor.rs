use std::env;
use std::fs;
use std::path::Path;
use std::process::Command;

use crate::json::{self, JsonOut};
use crate::util::{config_dir, run_stdout, which};

struct CheckItem {
    id: &'static str,
    label: &'static str,
    status: &'static str,
    detail: String,
}

fn check_mango() -> CheckItem {
    let Some(_) = which("mango") else {
        return CheckItem {
            id: "mango-config",
            label: "MangoWC & Config",
            status: "fail",
            detail: "'mango' binary not found in PATH".to_string(),
        };
    };
    let Ok(out) = Command::new("mango").arg("-p").output() else {
        return CheckItem {
            id: "mango-config",
            label: "MangoWC & Config",
            status: "warn",
            detail: "Failed executing 'mango -p'".to_string(),
        };
    };
    if out.status.success() {
        CheckItem {
            id: "mango-config",
            label: "MangoWC & Config",
            status: "ok",
            detail: "mango -p configuration syntax valid".to_string(),
        }
    } else {
        let msg = String::from_utf8_lossy(&out.stderr)
            .lines()
            .next()
            .unwrap_or("Validation failed")
            .trim()
            .to_string();
        CheckItem {
            id: "mango-config",
            label: "MangoWC & Config",
            status: "fail",
            detail: msg,
        }
    }
}

fn check_bins(qs_dir: &Path) -> CheckItem {
    let fm = qs_dir.join("bin/aurora-fm").exists() || which("aurora-fm").is_some();
    let be = qs_dir.join("bin/aurora-backend").exists() || which("aurora-backend").is_some();
    let ed = qs_dir.join("bin/aurora-editor").exists() || which("aurora-editor").is_some();
    let pl = qs_dir.join("bin/aurora-player").exists() || which("aurora-player").is_some();
    let lk = qs_dir.join("bin/aurora-link").exists() || which("aurora-link").is_some();
    let pd = qs_dir.join("bin/aurora-powerd").exists()
        || Path::new("/usr/local/bin/aurora-powerd").exists()
        || which("aurora-powerd").is_some();

    let mut present = Vec::new();
    let mut missing = Vec::new();
    for (name, ok) in [
        ("aurora-fm", fm),
        ("aurora-backend", be),
        ("aurora-powerd", pd),
        ("aurora-editor", ed),
        ("aurora-player", pl),
        ("aurora-link", lk),
    ] {
        if ok {
            present.push(name);
        } else {
            missing.push(name);
        }
    }

    if missing.is_empty() {
        CheckItem {
            id: "aurora-bins",
            label: "Aurora Rust Backends",
            status: "ok",
            detail: "All 6 Rust backends & apps installed".to_string(),
        }
    } else if !present.is_empty() {
        CheckItem {
            id: "aurora-bins",
            label: "Aurora Rust Backends",
            status: "warn",
            detail: format!("Missing {}; run ./install.sh", missing.join(", ")),
        }
    } else {
        CheckItem {
            id: "aurora-bins",
            label: "Aurora Rust Backends",
            status: "warn",
            detail: "Missing compiled binaries in quickshell/bin; run ./install.sh".to_string(),
        }
    }
}

fn check_power_daemon() -> CheckItem {
    let sock_path = Path::new("/run/aurora-powerd.sock");
    if sock_path.exists() {
        if std::os::unix::net::UnixStream::connect(sock_path).is_ok() {
            return CheckItem {
                id: "power-daemon",
                label: "Power Daemon",
                status: "ok",
                detail: "aurora-powerd daemon socket active".to_string(),
            };
        }
        return CheckItem {
            id: "power-daemon",
            label: "Power Daemon",
            status: "warn",
            detail: "aurora-powerd socket exists but daemon is unreachable".to_string(),
        };
    }
    if which("powerprofilesctl").is_some() && run_stdout("powerprofilesctl", &["get"]).is_some() {
        return CheckItem {
            id: "power-daemon",
            label: "Power Daemon",
            status: "ok",
            detail: "power-profiles-daemon active".to_string(),
        };
    }
    if Path::new("/sys/devices/system/cpu/cpufreq/policy0/scaling_governor").exists() {
        return CheckItem {
            id: "power-daemon",
            label: "Power Daemon",
            status: "ok",
            detail: "cpufreq ready (install daemon in Settings -> System)".to_string(),
        };
    }
    CheckItem {
        id: "power-daemon",
        label: "Power Daemon",
        status: "warn",
        detail: "No cpufreq or power-profiles backend detected".to_string(),
    }
}

fn check_session_env() -> CheckItem {
    let w = env::var("WAYLAND_DISPLAY").unwrap_or_default();
    let d = env::var("DBUS_SESSION_BUS_ADDRESS").unwrap_or_default();
    if !w.is_empty() && !d.is_empty() {
        CheckItem {
            id: "session-env",
            label: "Wayland & D-Bus Session",
            status: "ok",
            detail: format!("Wayland ({w}) and D-Bus active"),
        }
    } else {
        CheckItem {
            id: "session-env",
            label: "Wayland & D-Bus Session",
            status: "warn",
            detail: "Missing WAYLAND_DISPLAY or DBUS_SESSION_BUS_ADDRESS".to_string(),
        }
    }
}

fn check_audio() -> CheckItem {
    if which("pactl").is_some() && run_stdout("pactl", &["info"]).is_some() {
        CheckItem {
            id: "audio",
            label: "Audio Stack (PipeWire)",
            status: "ok",
            detail: "PipeWire / PulseAudio server reachable".to_string(),
        }
    } else {
        CheckItem {
            id: "audio",
            label: "Audio Stack (PipeWire)",
            status: "warn",
            detail: "pactl not responding or PipeWire inactive".to_string(),
        }
    }
}

fn check_wallpaper() -> CheckItem {
    for (bin, args) in [("awww", ["query"]), ("swww", ["query"])] {
        if which(bin).is_some() {
            if run_stdout(bin, &args).is_some() {
                return CheckItem {
                    id: "wallpaper",
                    label: "Wallpaper Engine",
                    status: "ok",
                    detail: format!("{bin}-daemon active"),
                };
            }
            return CheckItem {
                id: "wallpaper",
                label: "Wallpaper Engine",
                status: "warn",
                detail: format!("{bin} installed but daemon is not running"),
            };
        }
    }
    CheckItem {
        id: "wallpaper",
        label: "Wallpaper Engine",
        status: "warn",
        detail: "Neither awww nor swww installed (solid colors only)".to_string(),
    }
}

fn check_theme(qs_dir: &Path) -> CheckItem {
    let colors_path = qs_dir.join("colors.json");
    let Ok(raw) = fs::read_to_string(&colors_path) else {
        return CheckItem {
            id: "theme",
            label: "Theme & Matugen Palette",
            status: "warn",
            detail: "colors.json missing; run apply-theme.sh --init".to_string(),
        };
    };
    let Ok(val) = json::parse(&raw) else {
        return CheckItem {
            id: "theme",
            label: "Theme & Matugen Palette",
            status: "fail",
            detail: "colors.json is invalid JSON".to_string(),
        };
    };
    let has_keys = val.get_str("primary").is_some() && val.get_str("surface").is_some();
    if !has_keys {
        return CheckItem {
            id: "theme",
            label: "Theme & Matugen Palette",
            status: "warn",
            detail: "colors.json missing primary/surface tokens".to_string(),
        };
    }
    let matugen_note = if which("matugen").is_some() {
        "Palette valid + matugen available"
    } else {
        "Palette valid (presets ready; matugen not installed)"
    };
    CheckItem {
        id: "theme",
        label: "Theme & Matugen Palette",
        status: "ok",
        detail: matugen_note.to_string(),
    }
}

fn check_init_seat() -> CheckItem {
    let (init_sys, seat_mgr, has_rc_user) = crate::distro::detect_init_and_seat();
    let has_loginctl = which("loginctl").is_some();
    match (init_sys, seat_mgr) {
        ("systemd", _) => CheckItem {
            id: "init-seat",
            label: "Init & Seat Manager",
            status: "ok",
            detail: "systemd + systemd-logind active".to_string(),
        },
        ("openrc", "elogind") => {
            let user_note = if has_rc_user { " + openrc-user" } else { "" };
            CheckItem {
                id: "init-seat",
                label: "Init & Seat Manager",
                status: "ok",
                detail: format!("OpenRC + elogind{user_note} active"),
            }
        }
        ("openrc", _) => CheckItem {
            id: "init-seat",
            label: "Init & Seat Manager",
            status: "warn",
            detail: if has_loginctl {
                "OpenRC detected; elogind runtime not verified".to_string()
            } else {
                "OpenRC without elogind/loginctl (power actions limited)".to_string()
            },
        },
        _ => CheckItem {
            id: "init-seat",
            label: "Init & Seat Manager",
            status: "warn",
            detail: "Non-systemd/OpenRC init environment".to_string(),
        },
    }
}

fn check_distro_pkg() -> CheckItem {
    let txt = fs::read_to_string("/etc/os-release").unwrap_or_default();
    let (family, pretty) = crate::distro::parse_os_release(&txt);
    match family {
        "arch" => {
            let ok = which("pacman").is_some();
            CheckItem {
                id: "distro-pkg",
                label: "Distro Profile",
                status: if ok { "ok" } else { "warn" },
                detail: format!("{pretty} (pacman)"),
            }
        }
        "fedora" => {
            let ok = which("dnf5").is_some() || which("dnf").is_some();
            CheckItem {
                id: "distro-pkg",
                label: "Distro Profile",
                status: if ok { "ok" } else { "warn" },
                detail: format!("{pretty} (dnf)"),
            }
        }
        "debian" => {
            let ok = which("apt").is_some() && Path::new("/var/lib/dpkg/status").is_file();
            CheckItem {
                id: "distro-pkg",
                label: "Distro Profile",
                status: if ok { "ok" } else { "warn" },
                detail: format!("{pretty} (apt / dpkg)"),
            }
        }
        "gentoo" => {
            let ok = which("emerge").is_some() && Path::new("/var/db/pkg").is_dir();
            CheckItem {
                id: "distro-pkg",
                label: "Distro Profile",
                status: if ok { "ok" } else { "warn" },
                detail: format!("{pretty} (Portage)"),
            }
        }
        "nixos" => {
            let ok = which("nix").is_some() && Path::new("/nix/store").is_dir();
            CheckItem {
                id: "distro-pkg",
                label: "Distro Profile",
                status: if ok { "ok" } else { "warn" },
                detail: format!("{pretty} (Nix)"),
            }
        }
        _ => CheckItem {
            id: "distro-pkg",
            label: "Distro Profile",
            status: "ok",
            detail: pretty,
        },
    }
}

fn check_capture_tools() -> CheckItem {
    let mut missing = Vec::new();
    for bin in ["grim", "slurp", "wl-copy"] {
        if which(bin).is_none() {
            missing.push(bin);
        }
    }
    if missing.is_empty() {
        let rec = if which("wf-recorder").is_some() {
            " + wf-recorder"
        } else if which("wl-screenrec").is_some() {
            " + wl-screenrec"
        } else if which("gpu-screen-recorder").is_some() {
            " + gpu-screen-recorder"
        } else {
            ""
        };
        CheckItem {
            id: "capture-tools",
            label: "Capture & Clipboard",
            status: "ok",
            detail: format!("grim, slurp, wl-copy{rec} ready"),
        }
    } else {
        CheckItem {
            id: "capture-tools",
            label: "Capture & Clipboard",
            status: "warn",
            detail: format!("Missing: {}", missing.join(", ")),
        }
    }
}

fn has_multiarch_portal(lib_dir: &Path) -> bool {
    let Ok(entries) = fs::read_dir(lib_dir) else {
        return false;
    };
    for ent in entries.flatten() {
        let name = ent.file_name();
        if !name.to_string_lossy().ends_with("-linux-gnu") {
            continue;
        }
        let base = ent.path();
        if base.join("xdg-desktop-portal").exists() || base.join("xdg-desktop-portal-wlr").exists()
        {
            return true;
        }
    }
    false
}

fn check_portal(cfg_dir: &Path) -> CheckItem {
    let has_bin = which("xdg-desktop-portal").is_some()
        || Path::new("/run/current-system/sw/libexec/xdg-desktop-portal").exists()
        || Path::new("/run/current-system/sw/libexec/xdg-desktop-portal-wlr").exists()
        || Path::new("/usr/libexec/xdg-desktop-portal").exists()
        || Path::new("/usr/libexec/xdg-desktop-portal-wlr").exists()
        || Path::new("/usr/lib/xdg-desktop-portal-wlr").exists()
        || Path::new("/usr/lib64/xdg-desktop-portal-wlr").exists()
        || has_multiarch_portal(Path::new("/usr/lib"));
    let has_conf = cfg_dir
        .join("xdg-desktop-portal/mango-portals.conf")
        .exists();
    if has_bin && has_conf {
        CheckItem {
            id: "portal",
            label: "XDG Desktop Portals",
            status: "ok",
            detail: "Portal binary and mango-portals.conf ready".to_string(),
        }
    } else {
        CheckItem {
            id: "portal",
            label: "XDG Desktop Portals",
            status: "warn",
            detail: "Portal binary or mango-portals.conf missing".to_string(),
        }
    }
}

fn check_pam(qs_dir: &Path) -> CheckItem {
    if qs_dir.join("pam/lock").is_file() {
        CheckItem {
            id: "lock-pam",
            label: "Session Lock PAM",
            status: "ok",
            detail: "quickshell/pam/lock present".to_string(),
        }
    } else {
        CheckItem {
            id: "lock-pam",
            label: "Session Lock PAM",
            status: "warn",
            detail: "quickshell/pam/lock missing".to_string(),
        }
    }
}

fn check_sddm() -> CheckItem {
    for (name, path) in [
        ("aurora-island", "/usr/share/sddm/themes/aurora-island"),
        (
            "aurora-island",
            "/run/current-system/sw/share/sddm/themes/aurora-island",
        ),
        ("mango-island", "/usr/share/sddm/themes/mango-island"),
    ] {
        let p = Path::new(path);
        if p.join("Main.qml").is_file() {
            return CheckItem {
                id: "sddm",
                label: "SDDM Login Theme",
                status: "ok",
                detail: format!("{name} installed ({path})"),
            };
        }
    }
    CheckItem {
        id: "sddm",
        label: "SDDM Login Theme",
        status: "ok",
        detail: "Not installed (optional: ./install.sh --with-sddm)".to_string(),
    }
}

pub fn cmd_doctor() {
    let cfg = config_dir();
    let qs_dir = cfg.join("quickshell");
    let checks = vec![
        check_mango(),
        check_bins(&qs_dir),
        check_power_daemon(),
        check_session_env(),
        check_init_seat(),
        check_distro_pkg(),
        check_audio(),
        check_wallpaper(),
        check_theme(&qs_dir),
        check_portal(&cfg),
        check_capture_tools(),
        check_pam(&qs_dir),
        check_sddm(),
    ];

    let mut pass_count = 0u64;
    let mut warn_count = 0u64;
    let mut fail_count = 0u64;
    for c in &checks {
        match c.status {
            "ok" => pass_count += 1,
            "warn" => warn_count += 1,
            _ => fail_count += 1,
        }
    }
    let ok = fail_count == 0;
    let summary = format!("{pass_count} passed, {warn_count} warnings, {fail_count} failed");

    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.kv_bool("ok", ok);
    o.kv_str("summary", &summary);
    o.kv_u64("passCount", pass_count);
    o.kv_u64("warnCount", warn_count);
    o.kv_u64("failCount", fail_count);
    o.key("checks");
    o.arr_start();
    for c in checks {
        o.obj_start();
        o.kv_str("id", c.id);
        o.kv_str("label", c.label);
        o.kv_str("status", c.status);
        o.kv_str("detail", &c.detail);
        o.obj_end();
    }
    o.arr_end();
    o.obj_end();
    println!("{}", o.finish());
}
