use std::fs;
use std::path::Path;
use std::process::Command;

use crate::json::{self, JsonOut, JsonVal};
use crate::subtitles::find_sidecar_subtitles;
use crate::util::{display_path, which};

#[derive(Debug, Clone)]
pub struct AudioTrack {
    pub index: u64,
    pub codec: String,
    pub language: String,
    pub title: String,
}

#[derive(Debug, Clone)]
pub struct SubtitleTrack {
    pub id: String,
    pub source: String,
    pub stream_index: i64,
    pub path: String,
    pub label: String,
    pub language: String,
}

#[derive(Debug, Clone)]
pub struct ChapterInfo {
    pub title: String,
    pub start_ms: u64,
    pub end_ms: u64,
}

#[derive(Debug, Clone)]
pub struct ProbeInfo {
    pub path: String,
    pub display_path: String,
    pub name: String,
    pub dir: String,
    pub duration_ms: u64,
    pub width: u64,
    pub height: u64,
    pub fps: f64,
    pub video_codec: String,
    pub audio_codec: String,
    pub bitrate_kbps: u64,
    pub file_size: u64,
    pub audio_tracks: Vec<AudioTrack>,
    pub subtitle_tracks: Vec<SubtitleTrack>,
    pub chapters: Vec<ChapterInfo>,
    pub has_ffprobe: bool,
}

fn parse_fps_rational(raw: &str) -> f64 {
    let t = raw.trim();
    if let Some((num_s, den_s)) = t.split_once('/') {
        let num: f64 = num_s.parse().unwrap_or(0.0);
        let den: f64 = den_s.parse().unwrap_or(1.0);
        if den > 0.0 && num > 0.0 {
            return num / den;
        }
    }
    t.parse::<f64>().unwrap_or(0.0)
}

fn tag_value(obj: &JsonVal, key_ci: &str) -> String {
    let Some(tags) = obj.get("tags") else {
        return String::new();
    };
    if let JsonVal::Obj(entries) = tags {
        for (k, v) in entries {
            if k.eq_ignore_ascii_case(key_ci) {
                if let JsonVal::Str(s) = v {
                    return s.trim().to_string();
                }
            }
        }
    }
    String::new()
}

pub fn probe_media(path: &Path) -> Result<ProbeInfo, String> {
    if !path.is_file() {
        return Err(format!("Media file not found: {}", path.display()));
    }
    let meta = fs::metadata(path).map_err(|e| format!("stat failed: {e}"))?;
    let abs = fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let name = abs
        .file_name()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_default();
    let dir = abs
        .parent()
        .map(|p| p.to_string_lossy().into_owned())
        .unwrap_or_default();

    let mut info = ProbeInfo {
        path: abs.to_string_lossy().into_owned(),
        display_path: display_path(&abs),
        name,
        dir,
        duration_ms: 0,
        width: 0,
        height: 0,
        fps: 0.0,
        video_codec: String::new(),
        audio_codec: String::new(),
        bitrate_kbps: 0,
        file_size: meta.len(),
        audio_tracks: Vec::new(),
        subtitle_tracks: Vec::new(),
        chapters: Vec::new(),
        has_ffprobe: false,
    };

    for (idx, sc) in find_sidecar_subtitles(&abs).into_iter().enumerate() {
        info.subtitle_tracks.push(SubtitleTrack {
            id: format!("sidecar:{idx}"),
            source: "sidecar".to_string(),
            stream_index: -1,
            path: sc.path,
            label: sc.label,
            language: sc.language,
        });
    }

    let Some(ffprobe) = which("ffprobe") else {
        return Ok(info);
    };
    info.has_ffprobe = true;

    let Ok(out) = Command::new(ffprobe)
        .args([
            "-v",
            "quiet",
            "-print_format",
            "json",
            "-show_format",
            "-show_streams",
            "-show_chapters",
            &info.path,
        ])
        .output()
    else {
        return Ok(info);
    };

    if !out.status.success() {
        return Ok(info);
    }

    let raw_json = String::from_utf8_lossy(&out.stdout);
    let Ok(parsed) = json::parse(&raw_json) else {
        return Ok(info);
    };

    if let Some(fmt) = parsed.get("format") {
        if let Some(dur_s) = fmt.get_str("duration") {
            if let Ok(sec) = dur_s.parse::<f64>() {
                if sec.is_finite() && sec > 0.0 {
                    info.duration_ms = (sec * 1000.0) as u64;
                }
            }
        }
        if let Some(br_s) = fmt.get_str("bit_rate") {
            if let Ok(bps) = br_s.parse::<u64>() {
                info.bitrate_kbps = bps / 1000;
            }
        }
    }

    if let Some(streams) = parsed.get("streams").and_then(|v| v.as_arr()) {
        for s in streams {
            let kind = s.get_str("codec_type").unwrap_or("");
            let idx = s.get_u64("index").unwrap_or(0);
            let codec = s.get_str("codec_name").unwrap_or("").to_string();
            let lang = tag_value(s, "language");
            let title = tag_value(s, "title");

            match kind {
                "video" if info.video_codec.is_empty() => {
                    info.video_codec = codec;
                    info.width = s.get_u64("width").unwrap_or(0);
                    info.height = s.get_u64("height").unwrap_or(0);
                    let fr = s
                        .get_str("avg_frame_rate")
                        .filter(|v| *v != "0/0")
                        .or_else(|| s.get_str("r_frame_rate"))
                        .unwrap_or("0");
                    info.fps = parse_fps_rational(fr);
                }
                "audio" => {
                    if info.audio_codec.is_empty() {
                        info.audio_codec = codec.clone();
                    }
                    info.audio_tracks.push(AudioTrack {
                        index: idx,
                        codec,
                        language: lang,
                        title,
                    });
                }
                "subtitle" => {
                    let lbl = if !title.is_empty() && !lang.is_empty() {
                        format!("{title} ({lang})")
                    } else if !title.is_empty() {
                        title
                    } else if !lang.is_empty() {
                        format!("Track #{idx} ({lang})")
                    } else {
                        format!("Embedded #{idx} ({codec})")
                    };
                    info.subtitle_tracks.push(SubtitleTrack {
                        id: format!("emb:{idx}"),
                        source: "embedded".to_string(),
                        stream_index: idx as i64,
                        path: info.path.clone(),
                        label: lbl,
                        language: lang,
                    });
                }
                _ => {}
            }
        }
    }

    if let Some(chaps) = parsed.get("chapters").and_then(|v| v.as_arr()) {
        for (i, c) in chaps.iter().enumerate() {
            let start_s = c
                .get_str("start_time")
                .and_then(|s| s.parse::<f64>().ok())
                .unwrap_or(0.0);
            let end_s = c
                .get_str("end_time")
                .and_then(|s| s.parse::<f64>().ok())
                .unwrap_or(start_s);
            let mut title = tag_value(c, "title");
            if title.is_empty() {
                title = format!("Chapter {}", i + 1);
            }
            info.chapters.push(ChapterInfo {
                title,
                start_ms: (start_s.max(0.0) * 1000.0) as u64,
                end_ms: (end_s.max(0.0) * 1000.0) as u64,
            });
        }
    }

    Ok(info)
}

pub fn probe_to_json(info: &ProbeInfo) -> String {
    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.kv_str("path", &info.path);
    o.kv_str("displayPath", &info.display_path);
    o.kv_str("name", &info.name);
    o.kv_str("dir", &info.dir);
    o.kv_u64("durationMs", info.duration_ms);
    o.kv_u64("width", info.width);
    o.kv_u64("height", info.height);
    o.kv_f64("fps", info.fps);
    o.kv_str("videoCodec", &info.video_codec);
    o.kv_str("audioCodec", &info.audio_codec);
    o.kv_u64("bitrateKbps", info.bitrate_kbps);
    o.kv_u64("fileSize", info.file_size);
    o.kv_bool("hasFfprobe", info.has_ffprobe);

    o.key("audioTracks");
    o.arr_start();
    for a in &info.audio_tracks {
        o.obj_start();
        o.kv_u64("index", a.index);
        o.kv_str("codec", &a.codec);
        o.kv_str("language", &a.language);
        o.kv_str("title", &a.title);
        o.obj_end();
    }
    o.arr_end();

    o.key("subtitleTracks");
    o.arr_start();
    for s in &info.subtitle_tracks {
        o.obj_start();
        o.kv_str("id", &s.id);
        o.kv_str("source", &s.source);
        o.kv_i64("streamIndex", s.stream_index);
        o.kv_str("path", &s.path);
        o.kv_str("label", &s.label);
        o.kv_str("language", &s.language);
        o.obj_end();
    }
    o.arr_end();

    o.key("chapters");
    o.arr_start();
    for c in &info.chapters {
        o.obj_start();
        o.kv_str("title", &c.title);
        o.kv_u64("startMs", c.start_ms);
        o.kv_u64("endMs", c.end_ms);
        o.obj_end();
    }
    o.arr_end();

    o.obj_end();
    o.finish()
}
