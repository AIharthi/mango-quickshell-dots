use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use crate::audio_bridge::{spawn_audio_bridge, AudioBridgeHub};
use crate::config::{gen_six_digit_pin, LinkConfig};
use crate::json::{self, JsonOut};
use crate::mdns::{
    gen_qs_endpoint_info, gen_qs_service_name, run_avahi_peer_watcher, scan_quickshare_peers,
    Advertiser, DiscoveredPeer, AUDIO_MDNS_TYPE, QS_MDNS_TYPE,
};
use crate::quickshare::{
    send_outbound, spawn_quickshare_listener, ConsentDecision, InboundConfig, OutboundContent,
    QuickShareHub,
};
use crate::util::{
    base64url_encode_nopad, csprng_bytes, local_ipv4s, now_unix_secs, runtime_dir, which,
};

pub fn socket_path() -> PathBuf {
    runtime_dir().join("aurora-link.sock")
}

struct DaemonState {
    config: LinkConfig,
    endpoint_id: [u8; 4],
    qs_port: u16,
    audio_ctrl_port: u16,
    audio_udp_port: u16,
    peers: Vec<DiscoveredPeer>,
    qs_adv: Advertiser,
    audio_adv: Advertiser,
    qs_inbound_cfg: Arc<Mutex<InboundConfig>>,
}

impl DaemonState {
    fn sync_mdns(&mut self) {
        if self.config.quick_share_enabled && self.config.quick_share_visibility != "invisible" {
            let svc_name = gen_qs_service_name(self.endpoint_id);
            let ep_info = gen_qs_endpoint_info(3, &self.config.device_name);
            let txt = vec![format!("n={}", base64url_encode_nopad(&ep_info))];
            self.qs_adv
                .publish(&svc_name, QS_MDNS_TYPE, self.qs_port, &txt);
        } else {
            self.qs_adv.stop();
        }

        if self.config.audio_enabled {
            let txt = vec![
                format!("name={}", self.config.device_name),
                "ver=1".to_string(),
                format!("udp={}", self.audio_udp_port),
                format!(
                    "pin={}",
                    if self.config.audio_require_pin {
                        "1"
                    } else {
                        "0"
                    }
                ),
            ];
            self.audio_adv.publish(
                &self.config.device_name,
                AUDIO_MDNS_TYPE,
                self.audio_ctrl_port,
                &txt,
            );
        } else {
            self.audio_adv.stop();
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FirewallStatus {
    pub backend: String,
    pub active: bool,
    pub open: bool,
    pub missing_ports: Vec<String>,
}

fn is_systemd_unit_active(unit: &str) -> bool {
    let Some(systemctl) = which("systemctl") else {
        return false;
    };
    Command::new(systemctl)
        .args(["is-active", "--quiet", unit])
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

pub fn parse_ufw_user_rules(
    rules_txt: &str,
    qs_port: u16,
    audio_ctrl_port: u16,
    audio_udp_port: u16,
) -> Vec<String> {
    let required = [
        ("tcp", qs_port, format!("{qs_port}/tcp")),
        ("tcp", audio_ctrl_port, format!("{audio_ctrl_port}/tcp")),
        ("udp", audio_udp_port, format!("{audio_udp_port}/udp")),
    ];
    let mut allowed: Vec<(String, u16)> = Vec::new();
    for line in rules_txt.lines() {
        let trimmed = line.trim();
        let Some(rest) = trimmed.strip_prefix("### tuple ### ") else {
            continue;
        };
        let parts: Vec<&str> = rest.split_whitespace().collect();
        if parts.len() < 3 || parts[0] != "allow" {
            continue;
        }
        let proto = parts[1].to_ascii_lowercase();
        if let Ok(port) = parts[2].parse::<u16>() {
            allowed.push((proto, port));
        }
    }
    let mut missing = Vec::new();
    for (req_proto, req_port, label) in required {
        let found = allowed
            .iter()
            .any(|(p, pt)| *pt == req_port && (p == req_proto || p == "any"));
        if !found {
            missing.push(label);
        }
    }
    missing
}

pub fn detect_firewall_status(
    qs_port: u16,
    audio_ctrl_port: u16,
    audio_udp_port: u16,
) -> FirewallStatus {
    let ufw_conf_enabled = fs::read_to_string("/etc/ufw/ufw.conf")
        .map(|raw| raw.lines().any(|l| l.trim() == "ENABLED=yes"))
        .unwrap_or(false);
    if which("ufw").is_some() && (ufw_conf_enabled || is_systemd_unit_active("ufw")) {
        let missing = if let Ok(rules) = fs::read_to_string("/etc/ufw/user.rules") {
            parse_ufw_user_rules(&rules, qs_port, audio_ctrl_port, audio_udp_port)
        } else {
            vec![
                format!("{qs_port}/tcp"),
                format!("{audio_ctrl_port}/tcp"),
                format!("{audio_udp_port}/udp"),
            ]
        };
        return FirewallStatus {
            backend: "ufw".to_string(),
            active: true,
            open: missing.is_empty(),
            missing_ports: missing,
        };
    }

    if is_systemd_unit_active("firewalld") {
        let mut zones_txt = String::new();
        if let Ok(rd) = fs::read_dir(Path::new("/etc/firewalld/zones")) {
            for ent in rd.flatten() {
                if ent.path().extension().and_then(|s| s.to_str()) == Some("xml") {
                    if let Ok(content) = fs::read_to_string(ent.path()) {
                        zones_txt.push_str(&content);
                    }
                }
            }
        }
        let mut missing = Vec::new();
        for (proto, port) in [
            ("tcp", qs_port),
            ("tcp", audio_ctrl_port),
            ("udp", audio_udp_port),
        ] {
            let needle = format!("protocol=\"{proto}\" port=\"{port}\"");
            let needle2 = format!("port=\"{port}\" protocol=\"{proto}\"");
            if !zones_txt.contains(&needle) && !zones_txt.contains(&needle2) {
                missing.push(format!("{port}/{proto}"));
            }
        }
        return FirewallStatus {
            backend: "firewalld".to_string(),
            active: true,
            open: missing.is_empty(),
            missing_ports: missing,
        };
    }

    FirewallStatus {
        backend: "none".to_string(),
        active: false,
        open: true,
        missing_ports: Vec::new(),
    }
}

fn write_firewall_json(o: &mut JsonOut, fw: &FirewallStatus) {
    o.kv_str("firewallBackend", &fw.backend);
    o.kv_bool("firewallActive", fw.active);
    o.kv_bool("firewallOpen", fw.open);
    o.key("firewallMissingPorts");
    o.arr_start();
    for p in &fw.missing_ports {
        o.str(p);
    }
    o.arr_end();
}

fn serialize_status(
    st: &DaemonState,
    qs_hub: &QuickShareHub,
    audio_hub: &AudioBridgeHub,
) -> String {
    let ips = local_ipv4s();
    let audio = audio_hub.get_snapshot();
    let transfers = qs_hub.snapshot();
    let has_avahi = which("avahi-publish").is_some() && which("avahi-browse").is_some();
    let has_pactl = which("pactl").is_some();
    let fw = detect_firewall_status(st.qs_port, st.audio_ctrl_port, st.audio_udp_port);

    let mut o = JsonOut::with_capacity(2048);
    o.obj_start();
    o.kv_bool("ok", true);
    o.kv_bool("daemonRunning", true);
    o.kv_str("deviceName", &st.config.device_name);
    o.kv_bool("hasAvahi", has_avahi);
    o.kv_bool("hasPactl", has_pactl);
    write_firewall_json(&mut o, &fw);

    o.key("localIps");
    o.arr_start();
    for ip in &ips {
        o.str(&ip.to_string());
    }
    o.arr_end();

    o.kv_bool("quickShareEnabled", st.config.quick_share_enabled);
    o.kv_str("quickShareVisibility", &st.config.quick_share_visibility);
    o.kv_bool("quickShareAutoAccept", st.config.quick_share_auto_accept);
    o.kv_u64("quickSharePort", st.qs_port as u64);
    o.kv_str("receiveDir", &st.config.receive_dir);

    o.kv_bool("audioEnabled", st.config.audio_enabled);
    o.kv_u64("audioCtrlPort", st.audio_ctrl_port as u64);
    o.kv_u64("audioUdpPort", st.audio_udp_port as u64);
    o.kv_bool("audioRequirePin", st.config.audio_require_pin);
    o.kv_str("audioPin", &st.config.audio_pin);
    o.kv_bool("audioPcToPhone", st.config.audio_pc_to_phone);
    o.kv_str("audioPcToPhoneMode", &st.config.audio_pc_to_phone_mode);
    o.kv_bool("audioAutoSwitchSink", st.config.audio_auto_switch_sink);
    o.kv_bool("audioPhoneMicToPc", st.config.audio_phone_mic_to_pc);
    o.kv_bool("audioAutoSwitchSource", st.config.audio_auto_switch_source);
    o.kv_bool("audioPhoneMediaToPc", st.config.audio_phone_media_to_pc);
    o.kv_u64("audioJitterMs", st.config.audio_jitter_ms as u64);

    o.key("audioSession");
    o.obj_start();
    o.kv_bool("connected", audio.connected);
    o.kv_str("deviceId", &audio.device_id);
    o.kv_str("deviceName", &audio.device_name);
    o.kv_str("peerIp", &audio.peer_ip);
    o.kv_u64("rttMs", audio.rtt_ms);
    o.kv_u64("droppedPackets", audio.dropped_packets);
    o.kv_f64("levelPcToPhone", audio.level_pc_to_phone as f64, 3);
    o.kv_f64("levelPhoneMic", audio.level_phone_mic as f64, 3);
    o.kv_f64("levelPhoneMedia", audio.level_phone_media as f64, 3);
    o.obj_end();

    o.key("trustedAudioDevices");
    o.arr_start();
    for d in &st.config.trusted_audio_devices {
        o.obj_start();
        o.kv_str("id", &d.id);
        o.kv_str("name", &d.name);
        o.obj_end();
    }
    o.arr_end();

    o.key("peers");
    o.arr_start();
    for p in &st.peers {
        o.obj_start();
        o.kv_str("id", &p.id);
        o.kv_str("name", &p.name);
        o.kv_u64("deviceType", p.device_type as u64);
        o.kv_str("ip", &p.ip);
        o.kv_u64("port", p.port as u64);
        o.kv_u64("lastSeen", p.last_seen_unix);
        o.obj_end();
    }
    o.arr_end();

    o.key("transfers");
    o.arr_start();
    for t in &transfers {
        o.obj_start();
        o.kv_str("id", &t.id);
        o.kv_str("direction", &t.direction);
        o.kv_str("peerName", &t.peer_name);
        o.kv_str("peerIp", &t.peer_ip);
        o.kv_str("state", &t.state);
        o.kv_str("pinCode", &t.pin_code);
        o.key("files");
        o.arr_start();
        for f in &t.files {
            o.str(f);
        }
        o.arr_end();
        o.kv_str("textPreview", &t.text_preview);
        o.kv_u64("totalBytes", t.total_bytes);
        o.kv_u64("transferredBytes", t.transferred_bytes);
        o.kv_str("destination", &t.destination);
        o.kv_str("error", &t.error);
        o.kv_u64("timestamp", t.timestamp_unix);
        o.obj_end();
    }
    o.arr_end();

    o.obj_end();
    o.finish()
}

pub fn offline_status_json() -> String {
    let cfg = LinkConfig::load();
    let ips = local_ipv4s();
    let mut o = JsonOut::with_capacity(1024);
    o.obj_start();
    o.kv_bool("ok", true);
    o.kv_bool("daemonRunning", false);
    o.kv_str("deviceName", &cfg.device_name);
    o.kv_bool(
        "hasAvahi",
        which("avahi-publish").is_some() && which("avahi-browse").is_some(),
    );
    o.kv_bool("hasPactl", which("pactl").is_some());
    let fw = detect_firewall_status(
        cfg.quick_share_port,
        cfg.audio_ctrl_port,
        cfg.audio_udp_port,
    );
    write_firewall_json(&mut o, &fw);
    o.key("localIps");
    o.arr_start();
    for ip in &ips {
        o.str(&ip.to_string());
    }
    o.arr_end();
    o.kv_bool("quickShareEnabled", cfg.quick_share_enabled);
    o.kv_str("quickShareVisibility", &cfg.quick_share_visibility);
    o.kv_bool("quickShareAutoAccept", cfg.quick_share_auto_accept);
    o.kv_u64("quickSharePort", cfg.quick_share_port as u64);
    o.kv_str("receiveDir", &cfg.receive_dir);
    o.kv_bool("audioEnabled", cfg.audio_enabled);
    o.kv_u64("audioCtrlPort", cfg.audio_ctrl_port as u64);
    o.kv_u64("audioUdpPort", cfg.audio_udp_port as u64);
    o.kv_bool("audioRequirePin", cfg.audio_require_pin);
    o.kv_str("audioPin", &cfg.audio_pin);
    o.kv_bool("audioPcToPhone", cfg.audio_pc_to_phone);
    o.kv_str("audioPcToPhoneMode", &cfg.audio_pc_to_phone_mode);
    o.kv_bool("audioAutoSwitchSink", cfg.audio_auto_switch_sink);
    o.kv_bool("audioPhoneMicToPc", cfg.audio_phone_mic_to_pc);
    o.kv_bool("audioAutoSwitchSource", cfg.audio_auto_switch_source);
    o.kv_bool("audioPhoneMediaToPc", cfg.audio_phone_media_to_pc);
    o.kv_u64("audioJitterMs", cfg.audio_jitter_ms as u64);
    o.key("audioSession");
    o.obj_start();
    o.kv_bool("connected", false);
    o.obj_end();
    o.key("trustedAudioDevices");
    o.arr_start();
    for d in &cfg.trusted_audio_devices {
        o.obj_start();
        o.kv_str("id", &d.id);
        o.kv_str("name", &d.name);
        o.obj_end();
    }
    o.arr_end();
    o.key("peers");
    o.arr_start();
    o.arr_end();
    o.key("transfers");
    o.arr_start();
    o.arr_end();
    o.obj_end();
    o.finish()
}

fn err_json(msg: &str) -> String {
    let mut o = JsonOut::with_capacity(128);
    o.obj_start();
    o.kv_bool("ok", false);
    o.kv_str("error", msg);
    o.obj_end();
    o.finish()
}

fn resolve_peer_target(
    target: &str,
    peers: &[DiscoveredPeer],
) -> Result<(String, u16, String), String> {
    if let Some((ip, port_s)) = target.rsplit_once(':') {
        if let Ok(port) = port_s.parse::<u16>() {
            return Ok((ip.to_string(), port, ip.to_string()));
        }
    }
    if let Some(p) = peers
        .iter()
        .find(|p| p.id == target || p.ip == target || p.name.eq_ignore_ascii_case(target))
    {
        return Ok((p.ip.clone(), p.port, p.name.clone()));
    }
    Err(format!(
        "Unknown peer '{target}'; scan first or pass ip:port"
    ))
}

fn handle_ipc_request(
    raw: &str,
    shared: &Arc<Mutex<DaemonState>>,
    qs_hub: &Arc<QuickShareHub>,
    audio_hub: &Arc<AudioBridgeHub>,
    stop_flag: &Arc<AtomicBool>,
) -> String {
    let Ok(val) = json::parse(raw) else {
        return err_json("Invalid IPC JSON");
    };
    let Some(cmd) = val.get_str("cmd") else {
        return err_json("Missing cmd");
    };

    match cmd {
        "status" => {
            let Ok(st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            serialize_status(&st, qs_hub, audio_hub)
        }
        "stop" => {
            stop_flag.store(true, Ordering::Relaxed);
            "{\"ok\":true,\"stopped\":true}".to_string()
        }
        "config" => {
            let Some(key) = val.get_str("key") else {
                return err_json("Missing config key");
            };
            let Some(cval) = val.get_str("val") else {
                return err_json("Missing config value");
            };
            let Ok(mut st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            if let Err(e) = st.config.set_field(key, cval) {
                return err_json(&e);
            }
            let _ = st.config.save();
            if let Ok(mut icfg) = st.qs_inbound_cfg.lock() {
                icfg.receive_dir = st.config.resolved_receive_dir();
                icfg.auto_accept = st.config.quick_share_auto_accept;
            }
            if let Ok(mut acfg) = audio_hub.config.lock() {
                *acfg = st.config.clone();
            }
            st.sync_mdns();
            serialize_status(&st, qs_hub, audio_hub)
        }
        "regen-pin" => {
            let Ok(mut st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            st.config.audio_pin = gen_six_digit_pin();
            let _ = st.config.save();
            if let Ok(mut acfg) = audio_hub.config.lock() {
                acfg.audio_pin = st.config.audio_pin.clone();
            }
            serialize_status(&st, qs_hub, audio_hub)
        }
        "unpair" => {
            let Some(dev_id) = val.get_str("id") else {
                return err_json("Missing device id");
            };
            let Ok(mut st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            st.config.trusted_audio_devices.retain(|d| d.id != dev_id);
            let _ = st.config.save();
            if let Ok(mut acfg) = audio_hub.config.lock() {
                acfg.trusted_audio_devices = st.config.trusted_audio_devices.clone();
            }
            serialize_status(&st, qs_hub, audio_hub)
        }
        "disconnect-audio" => {
            audio_hub.request_disconnect();
            let Ok(st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            serialize_status(&st, qs_hub, audio_hub)
        }
        "scan" => {
            let ep = match shared.lock() {
                Ok(st) => st.endpoint_id,
                Err(_) => return err_json("Daemon state poisoned"),
            };
            match scan_quickshare_peers(ep, now_unix_secs()) {
                Ok(found) => {
                    let Ok(mut st) = shared.lock() else {
                        return err_json("Daemon state poisoned");
                    };
                    st.peers = found;
                    serialize_status(&st, qs_hub, audio_hub)
                }
                Err(e) => err_json(&e),
            }
        }
        "accept" | "reject" | "cancel" => {
            let Some(id) = val.get_str("id") else {
                return err_json("Missing transfer id");
            };
            let dec = match cmd {
                "accept" => ConsentDecision::Accept,
                "reject" => ConsentDecision::Reject,
                _ => ConsentDecision::Cancel,
            };
            if !qs_hub.decide(id, dec) {
                return err_json("Transfer is not awaiting consent");
            }
            let Ok(st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            serialize_status(&st, qs_hub, audio_hub)
        }
        "clear-history" => {
            qs_hub.clear_finished();
            let Ok(st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            serialize_status(&st, qs_hub, audio_hub)
        }
        "send" => {
            let Some(target) = val.get_str("target") else {
                return err_json("Missing target");
            };
            let Some(arr) = val.get("files").and_then(json::JsonVal::as_arr) else {
                return err_json("Missing files array");
            };
            let mut paths = Vec::new();
            for item in arr {
                if let json::JsonVal::Str(s) = item {
                    paths.push(PathBuf::from(s));
                }
            }
            let (ep, dev_name, ip, port, peer_name) = {
                let Ok(st) = shared.lock() else {
                    return err_json("Daemon state poisoned");
                };
                let (ip, port, name) = match resolve_peer_target(target, &st.peers) {
                    Ok(v) => v,
                    Err(e) => return err_json(&e),
                };
                (
                    st.endpoint_id,
                    st.config.device_name.clone(),
                    ip,
                    port,
                    name,
                )
            };
            let hub_c = Arc::clone(qs_hub);
            std::thread::spawn(move || {
                let _ = send_outbound(
                    ep,
                    &dev_name,
                    &ip,
                    port,
                    &peer_name,
                    OutboundContent::Files(paths),
                    hub_c,
                );
            });
            let Ok(st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            serialize_status(&st, qs_hub, audio_hub)
        }
        "send-text" => {
            let Some(target) = val.get_str("target") else {
                return err_json("Missing target");
            };
            let Some(text) = val.get_str("text") else {
                return err_json("Missing text");
            };
            let text_owned = text.to_string();
            let (ep, dev_name, ip, port, peer_name) = {
                let Ok(st) = shared.lock() else {
                    return err_json("Daemon state poisoned");
                };
                let (ip, port, name) = match resolve_peer_target(target, &st.peers) {
                    Ok(v) => v,
                    Err(e) => return err_json(&e),
                };
                (
                    st.endpoint_id,
                    st.config.device_name.clone(),
                    ip,
                    port,
                    name,
                )
            };
            let hub_c = Arc::clone(qs_hub);
            std::thread::spawn(move || {
                let _ = send_outbound(
                    ep,
                    &dev_name,
                    &ip,
                    port,
                    &peer_name,
                    OutboundContent::Text(text_owned),
                    hub_c,
                );
            });
            let Ok(st) = shared.lock() else {
                return err_json("Daemon state poisoned");
            };
            serialize_status(&st, qs_hub, audio_hub)
        }
        other => err_json(&format!("Unknown daemon command '{other}'")),
    }
}

pub fn run_daemon() -> Result<(), String> {
    let sock = socket_path();
    if let Some(parent) = sock.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Failed creating runtime dir: {e}"))?;
    }
    if sock.exists() {
        if send_ipc(&sock, "{\"cmd\":\"status\"}").is_ok() {
            return Err("aurora-link daemon is already running".to_string());
        }
        let _ = fs::remove_file(&sock);
    }

    let listener =
        UnixListener::bind(&sock).map_err(|e| format!("Failed binding {}: {e}", sock.display()))?;
    let _ = fs::set_permissions(&sock, fs::Permissions::from_mode(0o600));
    let _ = listener.set_nonblocking(true);

    let cfg = LinkConfig::load();
    let ep_bytes = csprng_bytes(4);
    let mut endpoint_id = *b"AU01";
    for (i, b) in ep_bytes.iter().enumerate() {
        const ALNUM: &[u8] = b"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ";
        endpoint_id[i] = ALNUM[(*b as usize) % ALNUM.len()];
    }

    let qs_hub = Arc::new(QuickShareHub::new());
    let qs_inbound_cfg = Arc::new(Mutex::new(InboundConfig {
        receive_dir: cfg.resolved_receive_dir(),
        auto_accept: cfg.quick_share_auto_accept,
    }));
    let (qs_port, qs_stop) = spawn_quickshare_listener(
        cfg.quick_share_port,
        Arc::clone(&qs_inbound_cfg),
        Arc::clone(&qs_hub),
    )?;

    let audio_hub = Arc::new(AudioBridgeHub::new(cfg.clone()));
    let (audio_ctrl_port, audio_udp_port, audio_stop) = spawn_audio_bridge(
        cfg.audio_ctrl_port,
        cfg.audio_udp_port,
        Arc::clone(&audio_hub),
    )?;

    let mut initial_state = DaemonState {
        config: cfg,
        endpoint_id,
        qs_port,
        audio_ctrl_port,
        audio_udp_port,
        peers: Vec::new(),
        qs_adv: Advertiser::new(),
        audio_adv: Advertiser::new(),
        qs_inbound_cfg,
    };
    initial_state.sync_mdns();
    let shared = Arc::new(Mutex::new(initial_state));

    // Sync newly paired audio devices back into DaemonState + disk
    let shared_for_cb = Arc::clone(&shared);
    if let Ok(mut cb) = audio_hub.on_trusted_added.lock() {
        *cb = Some(Box::new(move |new_cfg| {
            let _ = new_cfg.save();
            if let Ok(mut st) = shared_for_cb.lock() {
                st.config.trusted_audio_devices = new_cfg.trusted_audio_devices.clone();
            }
        }));
    }

    // Background Avahi peer watcher
    let shared_for_peers = Arc::clone(&shared);
    std::thread::spawn(move || {
        run_avahi_peer_watcher(endpoint_id, move |list| {
            if let Ok(mut st) = shared_for_peers.lock() {
                st.peers = list;
            }
        });
    });

    let stop_flag = Arc::new(AtomicBool::new(false));
    while !stop_flag.load(Ordering::Relaxed) {
        match listener.accept() {
            Ok((stream, _)) => {
                let _ = stream.set_nonblocking(false);
                let sh = Arc::clone(&shared);
                let qh = Arc::clone(&qs_hub);
                let ah = Arc::clone(&audio_hub);
                let sf = Arc::clone(&stop_flag);
                std::thread::spawn(move || {
                    let _ = stream.set_read_timeout(Some(Duration::from_secs(3)));
                    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
                    let Ok(mut writer) = stream.try_clone() else {
                        return;
                    };
                    let mut reader = BufReader::new(stream.take(16384));
                    let mut line = String::new();
                    if reader.read_line(&mut line).unwrap_or(0) > 0 {
                        let resp = handle_ipc_request(&line, &sh, &qh, &ah, &sf);
                        let _ = writer.write_all(resp.as_bytes());
                        let _ = writer.write_all(b"\n");
                        let _ = writer.flush();
                    }
                });
            }
            Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                std::thread::sleep(Duration::from_millis(50));
            }
            Err(_) => {
                std::thread::sleep(Duration::from_millis(120));
            }
        }
    }

    qs_stop.store(true, Ordering::Relaxed);
    audio_stop.store(true, Ordering::Relaxed);
    if let Ok(mut st) = shared.lock() {
        st.qs_adv.stop();
        st.audio_adv.stop();
    }
    let _ = fs::remove_file(&sock);
    Ok(())
}

pub fn send_ipc(sock: &PathBuf, json_req: &str) -> Result<String, String> {
    let mut stream = UnixStream::connect(sock)
        .map_err(|e| format!("Failed connecting to {}: {e}", sock.display()))?;
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));
    stream
        .write_all(json_req.as_bytes())
        .and_then(|_| stream.write_all(b"\n"))
        .and_then(|_| stream.flush())
        .map_err(|e| format!("Failed writing IPC request: {e}"))?;
    let mut reader = BufReader::new(stream);
    let mut resp = String::new();
    reader
        .read_line(&mut resp)
        .map_err(|e| format!("Failed reading IPC response: {e}"))?;
    let t = resp.trim().to_string();
    if t.is_empty() {
        Err("Empty IPC response".to_string())
    } else {
        Ok(t)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_ufw_user_rules_tuples() {
        let sample = "\
### tuple ### allow tcp 53317 0.0.0.0/0 any 0.0.0.0/0 in
### tuple ### allow tcp 48721 0.0.0.0/0 any 0.0.0.0/0 in
### tuple ### allow udp 48723 0.0.0.0/0 any 0.0.0.0/0 in
";
        let missing = parse_ufw_user_rules(sample, 48721, 48722, 48723);
        assert_eq!(missing, vec!["48722/tcp"]);

        let full = "\
### tuple ### allow tcp 48721 0.0.0.0/0 any 0.0.0.0/0 in
### tuple ### allow tcp 48722 0.0.0.0/0 any 0.0.0.0/0 in
### tuple ### allow udp 48723 0.0.0.0/0 any 0.0.0.0/0 in
";
        assert!(parse_ufw_user_rules(full, 48721, 48722, 48723).is_empty());
    }
}
