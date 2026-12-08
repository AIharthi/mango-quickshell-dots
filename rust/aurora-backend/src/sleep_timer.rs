use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU64, Ordering};
use std::thread;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use crate::json::{self, JsonOut};
use crate::services::cmd_power;
use crate::util::{
    atomic_write, current_uid, now_unix_secs, proc_uid_and_comm, runtime_dir, which,
};

static TOKEN_SEQ: AtomicU64 = AtomicU64::new(0);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SleepTimerState {
    pub active: bool,
    pub token: String,
    pub pid: u64,
    pub started_unix: i64,
    pub deadline_unix: i64,
    pub duration_sec: u64,
    pub action: String,
    pub fade_audio: bool,
    pub warned_60: bool,
    pub warned_15: bool,
}

impl Default for SleepTimerState {
    fn default() -> Self {
        Self {
            active: false,
            token: String::new(),
            pid: 0,
            started_unix: 0,
            deadline_unix: 0,
            duration_sec: 0,
            action: "poweroff".to_string(),
            fade_audio: true,
            warned_60: false,
            warned_15: false,
        }
    }
}

fn state_file_path() -> PathBuf {
    runtime_dir().join("aurora-sleep-timer.json")
}

pub fn validate_action(raw: &str) -> Result<String, String> {
    let norm = raw.trim().to_ascii_lowercase();
    match norm.as_str() {
        "poweroff" | "shutdown" | "off" => Ok("poweroff".to_string()),
        "suspend" | "sleep" => Ok("suspend".to_string()),
        "hibernate" => Ok("hibernate".to_string()),
        _ => Err("Action must be poweroff, suspend, or hibernate".to_string()),
    }
}

pub fn action_label(act: &str) -> &'static str {
    match act {
        "suspend" => "Suspend",
        "hibernate" => "Hibernate",
        _ => "Power Off",
    }
}

pub fn serialize_state(st: &SleepTimerState) -> String {
    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_bool("active", st.active);
    o.kv_str("token", &st.token);
    o.kv_u64("pid", st.pid);
    o.kv_i64("startedUnix", st.started_unix);
    o.kv_i64("deadlineUnix", st.deadline_unix);
    o.kv_u64("durationSec", st.duration_sec);
    o.kv_str("action", &st.action);
    o.kv_bool("fadeAudio", st.fade_audio);
    o.kv_bool("warned60", st.warned_60);
    o.kv_bool("warned15", st.warned_15);
    o.obj_end();
    let mut s = o.finish();
    s.push('\n');
    s
}

pub fn parse_state(raw: &str) -> Option<SleepTimerState> {
    let val = json::parse(raw).ok()?;
    let active = val.get_bool("active").unwrap_or(false);
    let token = val.get_str("token").unwrap_or("").trim().to_string();
    let pid = val.get_u64("pid").unwrap_or(0);
    let started_unix = val.get_i64("startedUnix").unwrap_or(0);
    let deadline_unix = val.get_i64("deadlineUnix").unwrap_or(0);
    let duration_sec = val.get_u64("durationSec").unwrap_or(0);
    let action = val
        .get_str("action")
        .and_then(|s| validate_action(s).ok())
        .unwrap_or_else(|| "poweroff".to_string());
    let fade_audio = val.get_bool("fadeAudio").unwrap_or(true);
    let warned_60 = val.get_bool("warned60").unwrap_or(false);
    let warned_15 = val.get_bool("warned15").unwrap_or(false);
    Some(SleepTimerState {
        active,
        token,
        pid,
        started_unix,
        deadline_unix,
        duration_sec,
        action,
        fade_audio,
        warned_60,
        warned_15,
    })
}

fn load_state_from(path: &Path) -> Option<SleepTimerState> {
    let raw = fs::read_to_string(path).ok()?;
    parse_state(&raw)
}

fn write_state_to(path: &Path, st: &SleepTimerState) -> Result<(), String> {
    let txt = serialize_state(st);
    atomic_write(path, txt.as_bytes(), 0o600)
}

fn is_watchdog_alive(pid: u64) -> bool {
    if pid <= 1 {
        return false;
    }
    let Some(my_uid) = current_uid() else {
        return false;
    };
    let Some((uid, comm)) = proc_uid_and_comm(pid) else {
        return false;
    };
    uid == my_uid && comm.starts_with("aurora-backend")
}

fn stop_watchdog_pid(pid: u64) {
    if !is_watchdog_alive(pid) {
        return;
    }
    let _ = Command::new("kill")
        .args(["-s", "TERM", "--", &pid.to_string()])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}

pub fn sanitize_active_state_at(
    path: &Path,
    now: i64,
    verify_pid: bool,
) -> Option<SleepTimerState> {
    let st = load_state_from(path)?;
    if !st.active || st.token.is_empty() || st.deadline_unix <= now {
        let _ = fs::remove_file(path);
        return None;
    }
    if verify_pid && st.pid > 0 && !is_watchdog_alive(st.pid) {
        let _ = fs::remove_file(path);
        return None;
    }
    Some(st)
}

fn send_notify(title: &str, body: &str, urgent: bool) {
    let Some(bin) = which("notify-send") else {
        return;
    };
    let urg = if urgent { "critical" } else { "normal" };
    let _ = Command::new(bin)
        .args(["-a", "Sleep Timer", "-u", urg, "-t", "5000", title, body])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
}

fn format_remaining_human(secs: i64) -> String {
    let s = secs.max(0);
    let h = s / 3600;
    let m = (s % 3600) / 60;
    let r = s % 60;
    if h > 0 && m > 0 {
        format!("{h}h {m}m")
    } else if h > 0 {
        format!("{h}h")
    } else if m > 0 {
        format!("{m}m")
    } else {
        format!("{r}s")
    }
}

fn print_status_json(st_opt: Option<&SleepTimerState>, now: i64) {
    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_bool("ok", true);
    if let Some(st) = st_opt {
        let rem = (st.deadline_unix - now).max(0) as u64;
        o.kv_bool("active", rem > 0);
        o.kv_u64("remainingSec", rem);
        o.kv_u64("durationSec", st.duration_sec);
        o.kv_i64("deadlineUnix", st.deadline_unix);
        o.kv_str("action", &st.action);
        o.kv_bool("fadeAudio", st.fade_audio);
        o.kv_u64("pid", st.pid);
    } else {
        o.kv_bool("active", false);
        o.kv_u64("remainingSec", 0);
        o.kv_u64("durationSec", 0);
        o.kv_i64("deadlineUnix", 0);
        o.kv_str("action", "poweroff");
        o.kv_bool("fadeAudio", true);
        o.kv_u64("pid", 0);
    }
    o.obj_end();
    println!("{}", o.finish());
}

fn next_token() -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let seq = TOKEN_SEQ.fetch_add(1, Ordering::Relaxed);
    format!("st_{}_{nanos}_{seq}", std::process::id())
}

fn cmd_status() -> Result<(), String> {
    let path = state_file_path();
    let now = now_unix_secs();
    let active = sanitize_active_state_at(&path, now, true);
    print_status_json(active.as_ref(), now);
    Ok(())
}

fn cmd_set(args: &[String]) -> Result<(), String> {
    let raw_val = args.first().ok_or_else(|| {
        "Usage: sleep-timer set <minutes> [poweroff|suspend|hibernate] [--seconds] [--no-fade]"
            .to_string()
    })?;
    let amount: i64 = raw_val
        .trim()
        .parse()
        .map_err(|_| "Sleep timer duration must be an integer".to_string())?;

    let use_seconds = args.iter().any(|a| a == "--seconds");
    let fade_audio = !args.iter().any(|a| a == "--no-fade");

    let duration_sec: u64 = if use_seconds {
        if !(10..=86_400).contains(&amount) {
            return Err("Duration in seconds must be between 10 and 86400".to_string());
        }
        amount as u64
    } else {
        if !(1..=1440).contains(&amount) {
            return Err("Duration in minutes must be between 1 and 1440".to_string());
        }
        (amount as u64) * 60
    };

    let mut action = "poweroff".to_string();
    for a in &args[1..] {
        if !a.starts_with("--") {
            action = validate_action(a)?;
            break;
        }
    }

    let path = state_file_path();
    if let Some(prev) = load_state_from(&path) {
        stop_watchdog_pid(prev.pid);
    }

    let now = now_unix_secs();
    let token = next_token();
    let mut state = SleepTimerState {
        active: true,
        token: token.clone(),
        pid: 0,
        started_unix: now,
        deadline_unix: now + duration_sec as i64,
        duration_sec,
        action: action.clone(),
        fade_audio,
        warned_60: duration_sec <= 60,
        warned_15: duration_sec <= 15,
    };
    write_state_to(&path, &state)?;

    let exe = std::env::current_exe()
        .map_err(|e| format!("Failed resolving aurora-backend binary path: {e}"))?;
    let child = Command::new(exe)
        .args(["sleep-timer", "daemon", &token])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("Failed starting sleep timer watchdog: {e}"))?;

    state.pid = child.id() as u64;
    write_state_to(&path, &state)?;

    send_notify(
        "Sleep Timer Set",
        &format!(
            "Device will {} in {}.",
            action_label(&action).to_ascii_lowercase(),
            format_remaining_human(duration_sec as i64)
        ),
        false,
    );

    print_status_json(Some(&state), now);
    Ok(())
}

pub fn apply_extend_to_state(
    st: &mut SleepTimerState,
    delta_minutes: i64,
    now: i64,
) -> Result<(), String> {
    if delta_minutes == 0 {
        return Ok(());
    }
    let delta_sec = delta_minutes * 60;
    let new_deadline = st.deadline_unix + delta_sec;
    let min_deadline = now + 60;
    let clamped_deadline = new_deadline.max(min_deadline);
    let max_deadline = now + 86_400;
    let final_deadline = clamped_deadline.min(max_deadline);

    st.deadline_unix = final_deadline;
    st.duration_sec = (final_deadline - st.started_unix).max(60) as u64;
    let rem = final_deadline - now;
    if rem > 60 {
        st.warned_60 = false;
    }
    if rem > 15 {
        st.warned_15 = false;
    }
    Ok(())
}

fn cmd_extend(args: &[String]) -> Result<(), String> {
    let delta_min: i64 = args
        .first()
        .ok_or_else(|| "Usage: sleep-timer extend <minutes>".to_string())?
        .trim()
        .parse()
        .map_err(|_| "Minutes delta must be an integer".to_string())?;
    let path = state_file_path();
    let now = now_unix_secs();
    let Some(mut st) = sanitize_active_state_at(&path, now, true) else {
        return Err("No active sleep timer to extend".to_string());
    };
    apply_extend_to_state(&mut st, delta_min, now)?;
    write_state_to(&path, &st)?;
    let rem = (st.deadline_unix - now).max(0);
    send_notify(
        "Sleep Timer Updated",
        &format!(
            "{} scheduled in {}.",
            action_label(&st.action),
            format_remaining_human(rem)
        ),
        false,
    );
    print_status_json(Some(&st), now);
    Ok(())
}

fn cmd_cancel() -> Result<(), String> {
    let path = state_file_path();
    if let Some(prev) = load_state_from(&path) {
        stop_watchdog_pid(prev.pid);
    }
    let _ = fs::remove_file(&path);
    send_notify(
        "Sleep Timer Cancelled",
        "Scheduled device power action cancelled.",
        false,
    );
    print_status_json(None, now_unix_secs());
    Ok(())
}

fn fade_audio_step() {
    if let Some(pactl) = which("pactl") {
        let _ = Command::new(pactl)
            .args(["set-sink-volume", "@DEFAULT_SINK@", "-15%"])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .status();
    }
}

fn cmd_daemon(args: &[String]) -> Result<(), String> {
    let token = args
        .first()
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "Usage: sleep-timer daemon <token>".to_string())?;
    let path = state_file_path();

    loop {
        let Some(mut st) = load_state_from(&path) else {
            return Ok(());
        };
        if !st.active || st.token != token {
            return Ok(());
        }
        let now = now_unix_secs();
        let rem = st.deadline_unix - now;

        if rem <= 0 {
            let act = st.action.clone();
            let _ = fs::remove_file(&path);
            let _ = cmd_power(&[act]);
            return Ok(());
        }

        if rem <= 60 && !st.warned_60 {
            st.warned_60 = true;
            let _ = write_state_to(&path, &st);
            send_notify(
                &format!("{} in 1 Minute", action_label(&st.action)),
                "Open the Power menu or Settings to extend or cancel.",
                false,
            );
        }

        if rem <= 15 && !st.warned_15 {
            st.warned_15 = true;
            let _ = write_state_to(&path, &st);
            send_notify(
                &format!("{} in {rem}s", action_label(&st.action)),
                "Your device will power off momentarily.",
                true,
            );
        }

        if st.fade_audio && rem <= 10 && rem % 3 == 0 {
            fade_audio_step();
        }

        thread::sleep(Duration::from_secs(1));
    }
}

pub fn cmd_sleep_timer(args: &[String]) -> Result<(), String> {
    let sub = args.first().map(String::as_str).unwrap_or("status");
    let rest = if args.len() > 1 { &args[1..] } else { &[] };
    match sub {
        "status" => cmd_status(),
        "set" => cmd_set(rest),
        "extend" => cmd_extend(rest),
        "cancel" => cmd_cancel(),
        "daemon" => cmd_daemon(rest),
        other => Err(format!("Unknown sleep-timer subcommand '{other}'")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn action_validation_and_labels() {
        assert_eq!(validate_action("poweroff").unwrap(), "poweroff");
        assert_eq!(validate_action("shutdown").unwrap(), "poweroff");
        assert_eq!(validate_action("suspend").unwrap(), "suspend");
        assert_eq!(validate_action("hibernate").unwrap(), "hibernate");
        assert!(validate_action("reboot").is_err());
        assert_eq!(action_label("poweroff"), "Power Off");
        assert_eq!(action_label("suspend"), "Suspend");
    }

    #[test]
    fn state_roundtrip_extend_and_expiry_cleanup() {
        let mut st = SleepTimerState {
            active: true,
            token: "st_test_1".to_string(),
            pid: 0,
            started_unix: 1000,
            deadline_unix: 2800,
            duration_sec: 1800,
            action: "poweroff".to_string(),
            fade_audio: true,
            warned_60: false,
            warned_15: false,
        };
        let raw = serialize_state(&st);
        let parsed = parse_state(&raw).expect("parse sleep state");
        assert_eq!(parsed, st);

        apply_extend_to_state(&mut st, 15, 2770).expect("extend");
        assert_eq!(st.deadline_unix, 3700);
        assert_eq!(st.duration_sec, 2700);

        // Extending negatively clamps to >= 60s remaining
        apply_extend_to_state(&mut st, -500, 2800).expect("clamp");
        assert_eq!(st.deadline_unix, 2860);

        let tmp = std::env::temp_dir().join(format!("aurora_st_test_{}.json", std::process::id()));
        write_state_to(&tmp, &st).expect("write");
        assert!(sanitize_active_state_at(&tmp, 2850, false).is_some());
        assert!(sanitize_active_state_at(&tmp, 2900, false).is_none());
        assert!(!tmp.exists());
    }
}
