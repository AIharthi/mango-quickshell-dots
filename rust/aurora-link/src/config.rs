use std::fs;
use std::path::PathBuf;

use crate::json::{self, JsonOut, JsonVal};
use crate::util::{
    atomic_write, config_dir, csprng_bytes, downloads_dir, expand_tilde_path, hostname,
};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrustedAudioDevice {
    pub id: String,
    pub name: String,
}

#[derive(Debug, Clone)]
pub struct LinkConfig {
    pub device_name: String,
    pub quick_share_enabled: bool,
    pub quick_share_visibility: String, // "visible" | "temporary" | "invisible"
    pub quick_share_auto_accept: bool,
    pub quick_share_port: u16,
    pub receive_dir: String,
    pub audio_enabled: bool,
    pub audio_ctrl_port: u16,
    pub audio_udp_port: u16,
    pub audio_require_pin: bool,
    pub audio_pin: String,
    pub audio_pc_to_phone: bool,
    pub audio_pc_to_phone_mode: String, // "virtual_sink" | "default_monitor"
    pub audio_auto_switch_sink: bool,
    pub audio_phone_mic_to_pc: bool,
    pub audio_auto_switch_source: bool,
    pub audio_phone_media_to_pc: bool,
    pub audio_jitter_ms: u32,
    pub trusted_audio_devices: Vec<TrustedAudioDevice>,
}

impl Default for LinkConfig {
    fn default() -> Self {
        Self {
            device_name: hostname(),
            quick_share_enabled: true,
            quick_share_visibility: "visible".to_string(),
            quick_share_auto_accept: false,
            quick_share_port: 48721,
            receive_dir: downloads_dir().to_string_lossy().into_owned(),
            audio_enabled: true,
            audio_ctrl_port: 48722,
            audio_udp_port: 48723,
            audio_require_pin: true,
            audio_pin: gen_six_digit_pin(),
            audio_pc_to_phone: true,
            audio_pc_to_phone_mode: "virtual_sink".to_string(),
            audio_auto_switch_sink: true,
            audio_phone_mic_to_pc: true,
            audio_auto_switch_source: false,
            audio_phone_media_to_pc: true,
            audio_jitter_ms: 25,
            trusted_audio_devices: Vec::new(),
        }
    }
}

pub fn gen_six_digit_pin() -> String {
    let b = csprng_bytes(4);
    let n = u32::from_be_bytes([b[0], b[1], b[2], b[3]]) % 1_000_000;
    format!("{n:06}")
}

pub fn config_path() -> PathBuf {
    config_dir().join("quickshell").join("aurora-link.json")
}

impl LinkConfig {
    pub fn load() -> Self {
        let path = config_path();
        let Ok(raw) = fs::read_to_string(&path) else {
            let def = Self::default();
            let _ = def.save();
            return def;
        };
        let Ok(val) = json::parse(&raw) else {
            return Self::default();
        };
        let mut cfg = Self::default();
        if let Some(s) = val.get_str("deviceName").filter(|s| !s.trim().is_empty()) {
            cfg.device_name = s.trim().to_string();
        }
        if let Some(b) = val.get_bool("quickShareEnabled") {
            cfg.quick_share_enabled = b;
        }
        if let Some(s) = val.get_str("quickShareVisibility") {
            if matches!(s, "visible" | "temporary" | "invisible") {
                cfg.quick_share_visibility = s.to_string();
            }
        }
        if let Some(b) = val.get_bool("quickShareAutoAccept") {
            cfg.quick_share_auto_accept = b;
        }
        if let Some(n) = val.get_u64("quickSharePort") {
            if (1024..=65535).contains(&n) {
                cfg.quick_share_port = n as u16;
            }
        }
        if let Some(s) = val.get_str("receiveDir").filter(|s| !s.trim().is_empty()) {
            cfg.receive_dir = s.trim().to_string();
        }
        if let Some(b) = val.get_bool("audioEnabled") {
            cfg.audio_enabled = b;
        }
        if let Some(n) = val.get_u64("audioCtrlPort") {
            if (1024..=65535).contains(&n) {
                cfg.audio_ctrl_port = n as u16;
            }
        }
        if let Some(n) = val.get_u64("audioUdpPort") {
            if (1024..=65535).contains(&n) {
                cfg.audio_udp_port = n as u16;
            }
        }
        if let Some(b) = val.get_bool("audioRequirePin") {
            cfg.audio_require_pin = b;
        }
        if let Some(s) = val.get_str("audioPin") {
            let trimmed = s.trim();
            if trimmed.len() == 6 && trimmed.bytes().all(|b| b.is_ascii_digit()) {
                cfg.audio_pin = trimmed.to_string();
            }
        }
        if let Some(b) = val.get_bool("audioPcToPhone") {
            cfg.audio_pc_to_phone = b;
        }
        if let Some(s) = val.get_str("audioPcToPhoneMode") {
            if matches!(s, "virtual_sink" | "default_monitor") {
                cfg.audio_pc_to_phone_mode = s.to_string();
            }
        }
        if let Some(b) = val.get_bool("audioAutoSwitchSink") {
            cfg.audio_auto_switch_sink = b;
        }
        if let Some(b) = val.get_bool("audioPhoneMicToPc") {
            cfg.audio_phone_mic_to_pc = b;
        }
        if let Some(b) = val.get_bool("audioAutoSwitchSource") {
            cfg.audio_auto_switch_source = b;
        }
        if let Some(b) = val.get_bool("audioPhoneMediaToPc") {
            cfg.audio_phone_media_to_pc = b;
        }
        if let Some(n) = val.get_u64("audioJitterMs") {
            cfg.audio_jitter_ms = (n as u32).clamp(10, 100);
        }
        if let Some(arr) = val.get("trustedAudioDevices").and_then(JsonVal::as_arr) {
            cfg.trusted_audio_devices.clear();
            for item in arr {
                if let (Some(id), Some(name)) = (item.get_str("id"), item.get_str("name")) {
                    if !id.trim().is_empty() {
                        cfg.trusted_audio_devices.push(TrustedAudioDevice {
                            id: id.trim().to_string(),
                            name: name.trim().to_string(),
                        });
                    }
                }
            }
        }
        cfg
    }

    pub fn save(&self) -> Result<(), String> {
        let mut o = JsonOut::with_capacity(512);
        o.obj_start();
        o.kv_str("deviceName", &self.device_name);
        o.kv_bool("quickShareEnabled", self.quick_share_enabled);
        o.kv_str("quickShareVisibility", &self.quick_share_visibility);
        o.kv_bool("quickShareAutoAccept", self.quick_share_auto_accept);
        o.kv_u64("quickSharePort", self.quick_share_port as u64);
        o.kv_str("receiveDir", &self.receive_dir);
        o.kv_bool("audioEnabled", self.audio_enabled);
        o.kv_u64("audioCtrlPort", self.audio_ctrl_port as u64);
        o.kv_u64("audioUdpPort", self.audio_udp_port as u64);
        o.kv_bool("audioRequirePin", self.audio_require_pin);
        o.kv_str("audioPin", &self.audio_pin);
        o.kv_bool("audioPcToPhone", self.audio_pc_to_phone);
        o.kv_str("audioPcToPhoneMode", &self.audio_pc_to_phone_mode);
        o.kv_bool("audioAutoSwitchSink", self.audio_auto_switch_sink);
        o.kv_bool("audioPhoneMicToPc", self.audio_phone_mic_to_pc);
        o.kv_bool("audioAutoSwitchSource", self.audio_auto_switch_source);
        o.kv_bool("audioPhoneMediaToPc", self.audio_phone_media_to_pc);
        o.kv_u64("audioJitterMs", self.audio_jitter_ms as u64);
        o.key("trustedAudioDevices");
        o.arr_start();
        for d in &self.trusted_audio_devices {
            o.obj_start();
            o.kv_str("id", &d.id);
            o.kv_str("name", &d.name);
            o.obj_end();
        }
        o.arr_end();
        o.obj_end();
        let mut s = o.finish();
        s.push('\n');
        atomic_write(&config_path(), s.as_bytes(), 0o600)
    }

    pub fn resolved_receive_dir(&self) -> PathBuf {
        let p = expand_tilde_path(&self.receive_dir);
        if p.as_os_str().is_empty() {
            downloads_dir()
        } else {
            p
        }
    }

    pub fn set_field(&mut self, key: &str, val: &str) -> Result<(), String> {
        let parse_bool = |v: &str| -> Result<bool, String> {
            match v.trim().to_ascii_lowercase().as_str() {
                "true" | "1" | "yes" | "on" => Ok(true),
                "false" | "0" | "no" | "off" => Ok(false),
                _ => Err(format!("Invalid boolean '{v}' for {key}")),
            }
        };
        match key {
            "deviceName" => {
                let t = val.trim();
                if t.is_empty() || t.len() > 64 {
                    return Err("deviceName must be 1..64 characters".to_string());
                }
                self.device_name = t.to_string();
            }
            "quickShareEnabled" => self.quick_share_enabled = parse_bool(val)?,
            "quickShareVisibility" => {
                if !matches!(val, "visible" | "temporary" | "invisible") {
                    return Err(
                        "quickShareVisibility must be visible|temporary|invisible".to_string()
                    );
                }
                self.quick_share_visibility = val.to_string();
            }
            "quickShareAutoAccept" => self.quick_share_auto_accept = parse_bool(val)?,
            "receiveDir" => {
                let p = expand_tilde_path(val);
                if p.as_os_str().is_empty() {
                    return Err("receiveDir cannot be empty".to_string());
                }
                self.receive_dir = p.to_string_lossy().into_owned();
            }
            "audioEnabled" => self.audio_enabled = parse_bool(val)?,
            "audioRequirePin" => self.audio_require_pin = parse_bool(val)?,
            "audioPcToPhone" => self.audio_pc_to_phone = parse_bool(val)?,
            "audioPcToPhoneMode" => {
                if !matches!(val, "virtual_sink" | "default_monitor") {
                    return Err(
                        "audioPcToPhoneMode must be virtual_sink|default_monitor".to_string()
                    );
                }
                self.audio_pc_to_phone_mode = val.to_string();
            }
            "audioAutoSwitchSink" => self.audio_auto_switch_sink = parse_bool(val)?,
            "audioPhoneMicToPc" => self.audio_phone_mic_to_pc = parse_bool(val)?,
            "audioAutoSwitchSource" => self.audio_auto_switch_source = parse_bool(val)?,
            "audioPhoneMediaToPc" => self.audio_phone_media_to_pc = parse_bool(val)?,
            "audioJitterMs" => {
                let n: u32 = val
                    .trim()
                    .parse()
                    .map_err(|_| format!("Invalid integer '{val}'"))?;
                self.audio_jitter_ms = n.clamp(10, 100);
            }
            other => return Err(format!("Unknown config key '{other}'")),
        }
        Ok(())
    }
}
