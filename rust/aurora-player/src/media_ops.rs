use std::fs;
use std::io::Write;
use std::path::Path;
use std::process::{Command, Stdio};

use crate::json::JsonOut;
use crate::util::{display_path, now_unix_secs, pictures_dir, which};

pub fn capture_frame(
    video_path: &Path,
    position_ms: u64,
    copy_clipboard: bool,
) -> Result<String, String> {
    if !video_path.is_file() {
        return Err("Video file not found".to_string());
    }
    let Some(ffmpeg) = which("ffmpeg") else {
        return Err("ffmpeg is not installed; install ffmpeg to capture video frames".to_string());
    };
    let out_dir = pictures_dir();
    fs::create_dir_all(&out_dir).map_err(|e| format!("mkdir Screenshots failed: {e}"))?;
    let ts = now_unix_secs();
    let out_path = out_dir.join(format!("aurora-frame-{ts}.png"));
    let sec = (position_ms as f64) / 1000.0;
    let sec_arg = format!("{sec:.3}");

    let status = Command::new(ffmpeg)
        .args([
            "-v",
            "error",
            "-ss",
            &sec_arg,
            "-i",
            &video_path.to_string_lossy(),
            "-frames:v",
            "1",
            "-y",
            &out_path.to_string_lossy(),
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("Failed to invoke ffmpeg: {e}"))?;

    if !status.status.success() || !out_path.is_file() {
        let err = String::from_utf8_lossy(&status.stderr);
        return Err(format!("ffmpeg frame capture failed: {}", err.trim()));
    }

    let mut copied = false;
    if copy_clipboard {
        if let Some(wl_copy) = which("wl-copy") {
            if let Ok(bytes) = fs::read(&out_path) {
                if let Ok(mut child) = Command::new(wl_copy)
                    .args(["--type", "image/png"])
                    .stdin(Stdio::piped())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .spawn()
                {
                    if let Some(mut stdin) = child.stdin.take() {
                        let _ = stdin.write_all(&bytes);
                    }
                    copied = child.wait().map(|s| s.success()).unwrap_or(false);
                }
            }
        }
    }

    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_str("path", &out_path.to_string_lossy());
    o.kv_str("displayPath", &display_path(&out_path));
    o.kv_bool("copied", copied);
    o.obj_end();
    Ok(o.finish())
}

pub fn open_external_mpv(video_path: &Path, position_ms: u64) -> Result<(), String> {
    if !video_path.is_file() {
        return Err("Video file not found".to_string());
    }
    let Some(mpv) = which("mpv") else {
        return Err("mpv is not installed; install mpv for external fallback playback".to_string());
    };
    let sec = (position_ms as f64) / 1000.0;
    let start_arg = format!("--start={sec:.1}");
    Command::new(mpv)
        .args([
            "--force-window=yes",
            &start_arg,
            "--",
            &video_path.to_string_lossy(),
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("Failed to launch mpv: {e}"))?;
    Ok(())
}
