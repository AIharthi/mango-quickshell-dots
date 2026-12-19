use std::collections::{BTreeMap, VecDeque};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{IpAddr, TcpListener, TcpStream, UdpSocket};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use crate::config::{LinkConfig, TrustedAudioDevice};
use crate::json::{self, JsonOut};
use crate::util::{csprng_bytes, now_unix_secs, which};

pub const STREAM_PC_TO_PHONE: u8 = 1; // 48kHz stereo 5ms (240 frames = 960B)
pub const STREAM_PHONE_MIC_TO_PC: u8 = 2; // 48kHz mono 10ms (480 frames = 960B)
pub const STREAM_PHONE_MEDIA_TO_PC: u8 = 3; // 48kHz stereo 5ms (240 frames = 960B)

pub const FLAG_STEREO: u16 = 1 << 0;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AudioHeader {
    pub stream_id: u8,
    pub session_id: u32,
    pub seq: u32,
    pub flags: u16,
    pub payload_len: u16,
}

impl AudioHeader {
    pub fn encode(&self) -> [u8; 16] {
        let mut b = [0u8; 16];
        b[0] = b'A';
        b[1] = b'L';
        b[2] = 1;
        b[3] = self.stream_id;
        b[4..8].copy_from_slice(&self.session_id.to_be_bytes());
        b[8..12].copy_from_slice(&self.seq.to_be_bytes());
        b[12..14].copy_from_slice(&self.flags.to_be_bytes());
        b[14..16].copy_from_slice(&self.payload_len.to_be_bytes());
        b
    }

    pub fn decode(pkt: &[u8]) -> Result<Self, String> {
        if pkt.len() < 16 {
            return Err("Packet shorter than 16 bytes".to_string());
        }
        if pkt[0] != b'A' || pkt[1] != b'L' || pkt[2] != 1 {
            return Err("Invalid Aurora Audio magic/version".to_string());
        }
        let stream_id = pkt[3];
        let session_id = u32::from_be_bytes([pkt[4], pkt[5], pkt[6], pkt[7]]);
        let seq = u32::from_be_bytes([pkt[8], pkt[9], pkt[10], pkt[11]]);
        let flags = u16::from_be_bytes([pkt[12], pkt[13]]);
        let payload_len = u16::from_be_bytes([pkt[14], pkt[15]]);
        if pkt.len() < 16 + payload_len as usize || payload_len as usize > 1400 {
            return Err("Invalid audio payload length".to_string());
        }
        Ok(Self {
            stream_id,
            session_id,
            seq,
            flags,
            payload_len,
        })
    }
}

pub struct JitterBuffer {
    packets: BTreeMap<u32, Vec<u8>>,
    next_seq: Option<u32>,
    target_packets: usize,
    max_packets: usize,
    primed: bool,
    last_good: Vec<u8>,
    pub dropped_packets: u64,
}

impl JitterBuffer {
    pub fn new(jitter_ms: u32, packet_ms: u32, frame_bytes: usize) -> Self {
        let target = (jitter_ms / packet_ms.max(1)).clamp(2, 16) as usize;
        Self {
            packets: BTreeMap::new(),
            next_seq: None,
            target_packets: target,
            max_packets: target * 3 + 4,
            primed: false,
            last_good: vec![0u8; frame_bytes],
            dropped_packets: 0,
        }
    }

    pub fn push(&mut self, seq: u32, pcm: Vec<u8>) {
        if let Some(expected) = self.next_seq {
            if seq.wrapping_sub(expected) > 0x8000_0000 {
                self.dropped_packets += 1;
                return;
            }
        }
        self.packets.insert(seq, pcm);
        while self.packets.len() > self.max_packets {
            if let Some(first_key) = self.packets.keys().next().copied() {
                self.packets.remove(&first_key);
                self.next_seq = Some(first_key.wrapping_add(1));
                self.dropped_packets += 1;
            }
        }
        if !self.primed && self.packets.len() >= self.target_packets {
            self.primed = true;
            if self.next_seq.is_none() {
                self.next_seq = self.packets.keys().next().copied();
            }
        }
    }

    pub fn pop(&mut self) -> Option<Vec<u8>> {
        if !self.primed {
            return None;
        }
        let expected = self.next_seq?;
        if let Some(pkt) = self.packets.remove(&expected) {
            self.next_seq = Some(expected.wrapping_add(1));
            self.last_good = pkt.clone();
            return Some(pkt);
        }
        // Concealment: gentle fade of last_good
        self.next_seq = Some(expected.wrapping_add(1));
        self.dropped_packets += 1;
        for chunk in self.last_good.as_chunks_mut::<2>().0 {
            let s = i16::from_le_bytes(*chunk);
            let faded = (s as i32 * 3 / 4) as i16;
            chunk.copy_from_slice(&faded.to_le_bytes());
        }
        if self.packets.is_empty() {
            self.primed = false;
            self.next_seq = None;
        }
        Some(self.last_good.clone())
    }
}

pub fn compute_rms_level(pcm_s16le: &[u8]) -> f32 {
    if pcm_s16le.len() < 2 {
        return 0.0;
    }
    let mut sum_sq = 0.0f64;
    let mut count = 0usize;
    for chunk in pcm_s16le.as_chunks::<2>().0 {
        let s = i16::from_le_bytes(*chunk) as f64 / 32768.0;
        sum_sq += s * s;
        count += 1;
    }
    if count == 0 {
        return 0.0;
    }
    ((sum_sq / count as f64).sqrt() * 2.2).clamp(0.0, 1.0) as f32
}

#[derive(Debug, Clone, Default)]
pub struct AudioSessionSnapshot {
    pub connected: bool,
    pub device_id: String,
    pub device_name: String,
    pub peer_ip: String,
    pub rtt_ms: u64,
    pub dropped_packets: u64,
    pub level_pc_to_phone: f32,
    pub level_phone_mic: f32,
    pub level_phone_media: f32,
}

pub type TrustedAddedCb = Box<dyn Fn(&LinkConfig) + Send + Sync>;

pub struct AudioBridgeHub {
    pub snapshot: Mutex<AudioSessionSnapshot>,
    pub disconnect_flag: AtomicBool,
    pub config: Mutex<LinkConfig>,
    pub on_trusted_added: Mutex<Option<TrustedAddedCb>>,
    lvl_pc: AtomicU32,
    lvl_mic: AtomicU32,
    lvl_media: AtomicU32,
    dropped: AtomicU64,
}

impl AudioBridgeHub {
    pub fn new(cfg: LinkConfig) -> Self {
        Self {
            snapshot: Mutex::new(AudioSessionSnapshot::default()),
            disconnect_flag: AtomicBool::new(false),
            config: Mutex::new(cfg),
            on_trusted_added: Mutex::new(None),
            lvl_pc: AtomicU32::new(0),
            lvl_mic: AtomicU32::new(0),
            lvl_media: AtomicU32::new(0),
            dropped: AtomicU64::new(0),
        }
    }

    pub fn set_level(&self, stream_id: u8, level: f32) {
        let bits = level.clamp(0.0, 1.0).to_bits();
        match stream_id {
            STREAM_PC_TO_PHONE => self.lvl_pc.store(bits, Ordering::Relaxed),
            STREAM_PHONE_MIC_TO_PC => self.lvl_mic.store(bits, Ordering::Relaxed),
            STREAM_PHONE_MEDIA_TO_PC => self.lvl_media.store(bits, Ordering::Relaxed),
            _ => {}
        }
    }

    pub fn get_snapshot(&self) -> AudioSessionSnapshot {
        let mut s = self.snapshot.lock().map(|g| g.clone()).unwrap_or_default();
        if s.connected {
            s.level_pc_to_phone = f32::from_bits(self.lvl_pc.load(Ordering::Relaxed));
            s.level_phone_mic = f32::from_bits(self.lvl_mic.load(Ordering::Relaxed));
            s.level_phone_media = f32::from_bits(self.lvl_media.load(Ordering::Relaxed));
            s.dropped_packets = self.dropped.load(Ordering::Relaxed);
        }
        s
    }

    pub fn request_disconnect(&self) {
        self.disconnect_flag.store(true, Ordering::Relaxed);
    }
}

fn pick_real_hardware_sink_from_list(sinks_short: &str) -> Option<String> {
    for line in sinks_short.lines() {
        let mut cols = line.split_whitespace();
        let _id = cols.next();
        if let Some(name) = cols.next() {
            if !name.is_empty() && !name.starts_with("aurora_") {
                return Some(name.to_string());
            }
        }
    }
    None
}

fn find_real_hardware_sink() -> Option<String> {
    if let Some(def) = PipeWireGuard::get_default("get-default-sink") {
        if !def.starts_with("aurora_") {
            return Some(def);
        }
    }
    let pactl = which("pactl")?;
    let out = Command::new(pactl)
        .args(["list", "short", "sinks"])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    pick_real_hardware_sink_from_list(&String::from_utf8_lossy(&out.stdout))
}

fn cleanup_stale_aurora_modules() {
    let Some(pactl) = which("pactl") else {
        return;
    };
    if let Ok(out) = Command::new(&pactl)
        .args(["list", "short", "modules"])
        .output()
    {
        if out.status.success() {
            let txt = String::from_utf8_lossy(&out.stdout);
            let mut ids = Vec::new();
            for line in txt.lines() {
                if line.contains("aurora_wifi_speaker")
                    || line.contains("aurora_android_mic_sink")
                    || line.contains("aurora_android_mic")
                {
                    if let Some(id) = line.split_whitespace().next() {
                        if !id.is_empty() && id.bytes().all(|b| b.is_ascii_digit()) {
                            ids.push(id.to_string());
                        }
                    }
                }
            }
            for id in ids.into_iter().rev() {
                let _ = Command::new(&pactl).args(["unload-module", &id]).output();
            }
        }
    }
    let should_restore = PipeWireGuard::get_default("get-default-sink")
        .map(|s| s.starts_with("aurora_"))
        .unwrap_or(true);
    if should_restore {
        if let Some(real_sink) = find_real_hardware_sink() {
            PipeWireGuard::set_default("set-default-sink", &real_sink);
        }
    }
}

struct PipeWireGuard {
    module_ids: Vec<String>,
    prev_sink: Option<String>,
    prev_source: Option<String>,
    children: Vec<Child>,
}

impl PipeWireGuard {
    fn new() -> Self {
        Self {
            module_ids: Vec::new(),
            prev_sink: None,
            prev_source: None,
            children: Vec::new(),
        }
    }

    fn load_module(&mut self, args: &[&str]) -> Option<String> {
        let pactl = which("pactl")?;
        let out = Command::new(pactl)
            .arg("load-module")
            .args(args)
            .output()
            .ok()?;
        if !out.status.success() {
            return None;
        }
        let id = String::from_utf8_lossy(&out.stdout).trim().to_string();
        if !id.is_empty() && id.bytes().all(|b| b.is_ascii_digit()) {
            self.module_ids.push(id.clone());
            return Some(id);
        }
        None
    }

    fn get_default(kind: &str) -> Option<String> {
        let pactl = which("pactl")?;
        let out = Command::new(pactl).arg(kind).output().ok()?;
        if !out.status.success() {
            return None;
        }
        let s = String::from_utf8_lossy(&out.stdout).trim().to_string();
        (!s.is_empty()).then_some(s)
    }

    fn set_default(kind: &str, target: &str) {
        if let Some(pactl) = which("pactl") {
            let _ = Command::new(pactl).args([kind, target]).output();
        }
    }

    fn setup(&mut self, cfg: &LinkConfig) -> (Option<String>, Option<String>, Option<String>) {
        // Returns (pc_capture_source_name, mic_playback_sink_name, real_speaker_sink)
        cleanup_stale_aurora_modules();
        let real_speaker_sink = find_real_hardware_sink();
        let mut cap_source = None;
        let mut mic_sink = None;

        if cfg.audio_pc_to_phone {
            if cfg.audio_pc_to_phone_mode == "virtual_sink" {
                if cfg.audio_auto_switch_sink {
                    self.prev_sink = real_speaker_sink.clone();
                }
                if self
                    .load_module(&[
                        "module-null-sink",
                        "sink_name=aurora_wifi_speaker",
                        "sink_properties=device.description=Aurora_WiFi_Speaker",
                        "rate=48000",
                        "channels=2",
                    ])
                    .is_some()
                {
                    if cfg.audio_auto_switch_sink {
                        Self::set_default("set-default-sink", "aurora_wifi_speaker");
                    }
                    cap_source = Some("aurora_wifi_speaker.monitor".to_string());
                } else {
                    cap_source = real_speaker_sink
                        .as_ref()
                        .map(|s| format!("{s}.monitor"))
                        .or_else(|| Some("@DEFAULT_MONITOR@".to_string()));
                }
            } else {
                cap_source = real_speaker_sink
                    .as_ref()
                    .map(|s| format!("{s}.monitor"))
                    .or_else(|| Some("@DEFAULT_MONITOR@".to_string()));
            }
        }

        if cfg.audio_phone_mic_to_pc {
            if cfg.audio_auto_switch_source {
                self.prev_source =
                    Self::get_default("get-default-source").filter(|s| !s.starts_with("aurora_"));
            }
            if self
                .load_module(&[
                    "module-null-sink",
                    "sink_name=aurora_android_mic_sink",
                    "sink_properties=device.description=Aurora_Android_Mic_Bridge",
                    "rate=48000",
                    "channels=1",
                ])
                .is_some()
                && self
                    .load_module(&[
                        "module-remap-source",
                        "master=aurora_android_mic_sink.monitor",
                        "source_name=aurora_android_mic",
                        "source_properties=device.description=Aurora_Android_Mic",
                    ])
                    .is_some()
            {
                if cfg.audio_auto_switch_source {
                    Self::set_default("set-default-source", "aurora_android_mic");
                }
                mic_sink = Some("aurora_android_mic_sink".to_string());
            } else if self
                .load_module(&[
                    "module-null-sink",
                    "media.class=Audio/Source/Virtual",
                    "sink_name=aurora_android_mic",
                    "sink_properties=device.description=Aurora_Android_Mic",
                    "rate=48000",
                    "channels=1",
                ])
                .is_some()
            {
                if cfg.audio_auto_switch_source {
                    Self::set_default("set-default-source", "aurora_android_mic");
                }
                mic_sink = Some("aurora_android_mic".to_string());
            }
        }

        (cap_source, mic_sink, real_speaker_sink)
    }
}

impl Drop for PipeWireGuard {
    fn drop(&mut self) {
        for mut c in self.children.drain(..) {
            let _ = c.kill();
            let _ = c.wait();
        }
        if let Some(prev) = self.prev_sink.take() {
            Self::set_default("set-default-sink", &prev);
        }
        if let Some(prev) = self.prev_source.take() {
            Self::set_default("set-default-source", &prev);
        }
        if let Some(pactl) = which("pactl") {
            for id in self.module_ids.drain(..).rev() {
                let _ = Command::new(&pactl).args(["unload-module", &id]).output();
            }
        }
    }
}

fn spawn_capture_process(source: &str) -> Option<Child> {
    if let Some(parec) = which("parec") {
        if let Ok(c) = Command::new(parec)
            .args([
                "--format=s16le",
                "--rate=48000",
                "--channels=2",
                "--latency-msec=15",
                "-d",
                source,
            ])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
        {
            return Some(c);
        }
    }
    if let Some(pw) = which("pw-cat") {
        let mut args = vec![
            "--record",
            "--format",
            "s16",
            "--rate",
            "48000",
            "--channels",
            "2",
        ];
        if source == "@DEFAULT_MONITOR@" {
            args.extend_from_slice(&[
                "-P",
                "stream.capture.sink=true",
                "--target",
                "@DEFAULT_AUDIO_SINK@",
            ]);
        } else {
            args.extend_from_slice(&["--target", source]);
        }
        args.push("-");
        if let Ok(c) = Command::new(pw)
            .args(&args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
        {
            return Some(c);
        }
    }
    None
}

fn spawn_playback_process(target: Option<&str>, channels: u8, stream_name: &str) -> Option<Child> {
    let ch_str = channels.to_string();
    if let Some(pacat) = which("pacat") {
        let mut args = vec![
            "--playback".to_string(),
            "--raw".to_string(),
            "--format=s16le".to_string(),
            "--rate=48000".to_string(),
            format!("--channels={ch_str}"),
            "--latency-msec=30".to_string(),
            format!("--stream-name={stream_name}"),
            "--client-name=Aurora_Link".to_string(),
        ];
        if let Some(t) = target {
            args.push("-d".to_string());
            args.push(t.to_string());
        }
        if let Ok(c) = Command::new(pacat)
            .args(&args)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
        {
            return Some(c);
        }
    }
    if let Some(pw) = which("pw-cat") {
        let mut args = vec![
            "--playback".to_string(),
            "--raw".to_string(),
            "--format".to_string(),
            "s16".to_string(),
            "--rate".to_string(),
            "48000".to_string(),
            "--channels".to_string(),
            ch_str,
            "--latency".to_string(),
            "30ms".to_string(),
        ];
        if let Some(t) = target {
            args.push("--target".to_string());
            args.push(t.to_string());
        }
        args.push("-".to_string());
        if let Ok(c) = Command::new(pw)
            .args(&args)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
        {
            return Some(c);
        }
    }
    None
}

fn spawn_playback_stdin(
    target: Option<&str>,
    channels: u8,
    stream_name: &str,
) -> Option<(Child, ChildStdin)> {
    let mut child = spawn_playback_process(target, channels, stream_name)?;
    let Some(stdin) = child.stdin.take() else {
        let _ = child.kill();
        let _ = child.wait();
        return None;
    };
    Some((child, stdin))
}

fn stop_playback_child(slot: &mut Option<(Child, ChildStdin)>) {
    if let Some((mut child, stdin)) = slot.take() {
        drop(stdin);
        let _ = child.kill();
        let _ = child.wait();
    }
}

pub fn authenticate_hello(
    line: &str,
    cfg: &mut LinkConfig,
    session_id: u32,
    udp_port: u16,
) -> Result<(String, String, String, bool), String> {
    let val = json::parse(line).map_err(|_| "Invalid hello JSON".to_string())?;
    if val.get_str("type") != Some("hello") {
        return Err("Expected hello message".to_string());
    }
    let dev_id = val
        .get_str("deviceId")
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "Missing deviceId".to_string())?
        .to_string();
    let dev_name = val
        .get_str("deviceName")
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or("Android Device")
        .to_string();
    let pin = val.get_str("pin").unwrap_or("").trim();

    let already_trusted = cfg.trusted_audio_devices.iter().any(|d| d.id == dev_id);
    if cfg.audio_require_pin && !already_trusted && pin != cfg.audio_pin {
        return Err("Invalid pairing PIN".to_string());
    }

    let mut newly_trusted = false;
    if !already_trusted {
        cfg.trusted_audio_devices.push(TrustedAudioDevice {
            id: dev_id.clone(),
            name: dev_name.clone(),
        });
        newly_trusted = true;
    }

    let mut o = JsonOut::with_capacity(256);
    o.obj_start();
    o.kv_str("type", "welcome");
    o.kv_u64("sessionId", session_id as u64);
    o.kv_u64("udpPort", udp_port as u64);
    o.kv_str("hostName", &cfg.device_name);
    o.kv_bool("pcToPhone", cfg.audio_pc_to_phone);
    o.kv_bool("phoneMicToPc", cfg.audio_phone_mic_to_pc);
    o.kv_bool("phoneMediaToPc", cfg.audio_phone_media_to_pc);
    o.kv_u64("jitterMs", cfg.audio_jitter_ms as u64);
    o.obj_end();
    let mut welcome = o.finish();
    welcome.push('\n');
    Ok((welcome, dev_id, dev_name, newly_trusted))
}

pub fn spawn_audio_bridge(
    ctrl_port: u16,
    udp_port: u16,
    hub: Arc<AudioBridgeHub>,
) -> Result<(u16, u16, Arc<AtomicBool>), String> {
    cleanup_stale_aurora_modules();
    let tcp_listener = TcpListener::bind(("0.0.0.0", ctrl_port))
        .or_else(|_| TcpListener::bind(("0.0.0.0", 0)))
        .map_err(|e| format!("Failed binding audio TCP listener: {e}"))?;
    let actual_ctrl = tcp_listener
        .local_addr()
        .map_err(|e| format!("TCP local_addr failed: {e}"))?
        .port();
    let _ = tcp_listener.set_nonblocking(true);

    let udp_sock = UdpSocket::bind(("0.0.0.0", udp_port))
        .or_else(|_| UdpSocket::bind(("0.0.0.0", 0)))
        .map_err(|e| format!("Failed binding audio UDP socket: {e}"))?;
    let actual_udp = udp_sock
        .local_addr()
        .map_err(|e| format!("UDP local_addr failed: {e}"))?
        .port();
    let _ = udp_sock.set_read_timeout(Some(Duration::from_millis(4)));

    let stop_flag = Arc::new(AtomicBool::new(false));
    let stop_clone = Arc::clone(&stop_flag);

    std::thread::spawn(move || {
        while !stop_clone.load(Ordering::Relaxed) {
            match tcp_listener.accept() {
                Ok((stream, addr)) => {
                    let _ = stream.set_nonblocking(false);
                    run_audio_session(stream, addr.ip(), &udp_sock, actual_udp, &hub, &stop_clone);
                }
                Err(ref e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                    std::thread::sleep(Duration::from_millis(60));
                }
                Err(_) => {
                    std::thread::sleep(Duration::from_millis(120));
                }
            }
        }
    });

    Ok((actual_ctrl, actual_udp, stop_flag))
}

fn run_audio_session(
    mut tcp: TcpStream,
    peer_ip: IpAddr,
    udp: &UdpSocket,
    udp_port: u16,
    hub: &Arc<AudioBridgeHub>,
    daemon_stop: &Arc<AtomicBool>,
) {
    let _ = tcp.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = tcp.set_write_timeout(Some(Duration::from_secs(5)));

    let mut reader = BufReader::new(match tcp.try_clone() {
        Ok(s) => s,
        Err(_) => return,
    });
    let mut hello_line = String::new();
    if reader.read_line(&mut hello_line).unwrap_or(0) == 0 {
        return;
    }

    let sid_b = csprng_bytes(4);
    let session_id = u32::from_be_bytes([sid_b[0], sid_b[1], sid_b[2], sid_b[3]]).max(1);

    let (welcome, dev_id, dev_name, cfg_snapshot) = {
        let Ok(mut cfg) = hub.config.lock() else {
            return;
        };
        match authenticate_hello(&hello_line, &mut cfg, session_id, udp_port) {
            Ok((w, id, name, newly)) => {
                if newly {
                    if let Ok(cb) = hub.on_trusted_added.lock() {
                        if let Some(f) = cb.as_ref() {
                            f(&cfg);
                        }
                    }
                }
                (w, id, name, cfg.clone())
            }
            Err(err) => {
                let mut o = JsonOut::with_capacity(128);
                o.obj_start();
                o.kv_str("type", "error");
                o.kv_str("error", &err);
                o.obj_end();
                let mut s = o.finish();
                s.push('\n');
                let _ = tcp.write_all(s.as_bytes());
                return;
            }
        }
    };

    if tcp.write_all(welcome.as_bytes()).is_err() {
        return;
    }
    let _ = tcp.flush();

    hub.disconnect_flag.store(false, Ordering::Relaxed);
    hub.dropped.store(0, Ordering::Relaxed);
    if let Ok(mut snap) = hub.snapshot.lock() {
        *snap = AudioSessionSnapshot {
            connected: true,
            device_id: dev_id,
            device_name: dev_name,
            peer_ip: peer_ip.to_string(),
            rtt_ms: 0,
            dropped_packets: 0,
            level_pc_to_phone: 0.0,
            level_phone_mic: 0.0,
            level_phone_media: 0.0,
        };
    }

    let mut pw_guard = PipeWireGuard::new();
    let (cap_source, mic_sink, real_speaker_sink) = pw_guard.setup(&cfg_snapshot);

    let session_stop = Arc::new(AtomicBool::new(false));
    let phone_udp_port = Arc::new(AtomicU32::new(0));
    let session_pc_to_phone = Arc::new(AtomicBool::new(cfg_snapshot.audio_pc_to_phone));
    let session_mic_to_pc = Arc::new(AtomicBool::new(cfg_snapshot.audio_phone_mic_to_pc));
    let session_media_to_pc = Arc::new(AtomicBool::new(cfg_snapshot.audio_phone_media_to_pc));

    // Thread 1: PC Output -> Phone (Stream 1)
    let tx_handle = if let Some(src) = cap_source {
        let udp_tx = udp.try_clone().ok();
        let stop_tx = Arc::clone(&session_stop);
        let dstop_tx = Arc::clone(daemon_stop);
        let hub_tx = Arc::clone(hub);
        let port_tx = Arc::clone(&phone_udp_port);
        let sess_pc_tx = Arc::clone(&session_pc_to_phone);
        Some(std::thread::spawn(move || {
            let Some(sock) = udp_tx else { return };
            let Some(mut cap) = spawn_capture_process(&src) else {
                return;
            };
            let Some(mut stdout) = cap.stdout.take() else {
                let _ = cap.kill();
                return;
            };
            let mut pcm = [0u8; 960]; // 240 frames * 2ch * 2B = 5ms @ 48kHz
            let mut seq = 0u32;
            while !stop_tx.load(Ordering::Relaxed) && !dstop_tx.load(Ordering::Relaxed) {
                if stdout.read_exact(&mut pcm).is_err() {
                    break;
                }
                let target_port = port_tx.load(Ordering::Relaxed) as u16;
                if target_port == 0 {
                    continue;
                }
                let pc_enabled = hub_tx
                    .config
                    .lock()
                    .map(|c| c.audio_pc_to_phone)
                    .unwrap_or(true);
                if !pc_enabled || !sess_pc_tx.load(Ordering::Relaxed) {
                    hub_tx.set_level(STREAM_PC_TO_PHONE, 0.0);
                    continue;
                }
                let lvl = compute_rms_level(&pcm);
                hub_tx.set_level(STREAM_PC_TO_PHONE, lvl);
                let hdr = AudioHeader {
                    stream_id: STREAM_PC_TO_PHONE,
                    session_id,
                    seq,
                    flags: FLAG_STEREO,
                    payload_len: pcm.len() as u16,
                }
                .encode();
                seq = seq.wrapping_add(1);
                let mut pkt = [0u8; 16 + 960];
                pkt[..16].copy_from_slice(&hdr);
                pkt[16..].copy_from_slice(&pcm);
                let _ = sock.send_to(&pkt, (peer_ip, target_port));
            }
            let _ = cap.kill();
            let _ = cap.wait();
        }))
    } else {
        None
    };

    // Thread 2: UDP Receiver (Phone Mic Stream 2 + Phone Media Stream 3)
    let rx_handle = if let Ok(udp_rx) = udp.try_clone() {
        let stop_rx = Arc::clone(&session_stop);
        let dstop_rx = Arc::clone(daemon_stop);
        let hub_rx = Arc::clone(hub);
        let port_rx = Arc::clone(&phone_udp_port);
        let jitter_ms = cfg_snapshot.audio_jitter_ms;
        Some(std::thread::spawn(move || {
            let mut jb_mic = JitterBuffer::new(jitter_ms, 10, 960);
            let mut jb_media = JitterBuffer::new(jitter_ms, 5, 960);
            let mut buf = [0u8; 2048];
            let mut last_mic_drain = Instant::now();
            let mut last_media_drain = Instant::now();
            let mut mic_child: Option<(Child, ChildStdin)> = None;
            let mut media_child: Option<(Child, ChildStdin)> = None;
            let mut last_mic_pkt: Option<Instant> = None;
            let mut last_media_pkt: Option<Instant> = None;
            let mut last_mic_spawn_try: Option<Instant> = None;
            let mut last_media_spawn_try: Option<Instant> = None;

            while !stop_rx.load(Ordering::Relaxed) && !dstop_rx.load(Ordering::Relaxed) {
                if let Ok((n, src_addr)) = udp_rx.recv_from(&mut buf) {
                    if src_addr.ip() == peer_ip {
                        if port_rx.load(Ordering::Relaxed) == 0 {
                            port_rx.store(src_addr.port() as u32, Ordering::Relaxed);
                        }
                        if let Ok(hdr) = AudioHeader::decode(&buf[..n]) {
                            if hdr.session_id == session_id {
                                let payload = buf[16..16 + hdr.payload_len as usize].to_vec();
                                let (allow_mic, allow_media) = hub_rx
                                    .config
                                    .lock()
                                    .map(|c| (c.audio_phone_mic_to_pc, c.audio_phone_media_to_pc))
                                    .unwrap_or((true, true));
                                match hdr.stream_id {
                                    STREAM_PHONE_MIC_TO_PC if allow_mic => {
                                        last_mic_pkt = Some(Instant::now());
                                        hub_rx.set_level(
                                            STREAM_PHONE_MIC_TO_PC,
                                            compute_rms_level(&payload),
                                        );
                                        jb_mic.push(hdr.seq, payload);
                                    }
                                    STREAM_PHONE_MEDIA_TO_PC if allow_media => {
                                        last_media_pkt = Some(Instant::now());
                                        hub_rx.set_level(
                                            STREAM_PHONE_MEDIA_TO_PC,
                                            compute_rms_level(&payload),
                                        );
                                        jb_media.push(hdr.seq, payload);
                                    }
                                    _ => {}
                                }
                            }
                        }
                    }
                }

                let (allow_mic, allow_media) = hub_rx
                    .config
                    .lock()
                    .map(|c| (c.audio_phone_mic_to_pc, c.audio_phone_media_to_pc))
                    .unwrap_or((true, true));

                if mic_child.is_some()
                    && (!allow_mic
                        || last_mic_pkt
                            .map(|t| t.elapsed() > Duration::from_secs(2))
                            .unwrap_or(true))
                {
                    stop_playback_child(&mut mic_child);
                    hub_rx.set_level(STREAM_PHONE_MIC_TO_PC, 0.0);
                }

                if media_child.is_some()
                    && (!allow_media
                        || last_media_pkt
                            .map(|t| t.elapsed() > Duration::from_secs(2))
                            .unwrap_or(true))
                {
                    stop_playback_child(&mut media_child);
                    hub_rx.set_level(STREAM_PHONE_MEDIA_TO_PC, 0.0);
                }

                if last_mic_drain.elapsed() >= Duration::from_millis(10) {
                    let catchup = usize::from(jb_mic.packets.len() > jb_mic.target_packets + 3);
                    for _ in 0..(1 + catchup) {
                        let Some(pcm) = jb_mic.pop() else {
                            break;
                        };
                        if allow_mic && mic_child.is_none() {
                            let can_try = last_mic_spawn_try
                                .map(|t| t.elapsed() >= Duration::from_secs(1))
                                .unwrap_or(true);
                            if can_try {
                                last_mic_spawn_try = Some(Instant::now());
                                if let Some(sink) = mic_sink.as_deref() {
                                    mic_child =
                                        spawn_playback_stdin(Some(sink), 1, "Aurora_Android_Mic");
                                }
                            }
                        }
                        if let Some((_, w)) = mic_child.as_mut() {
                            if w.write_all(&pcm).is_err() {
                                stop_playback_child(&mut mic_child);
                            }
                        }
                    }
                    last_mic_drain = Instant::now();
                }

                if last_media_drain.elapsed() >= Duration::from_millis(5) {
                    let catchup = usize::from(jb_media.packets.len() > jb_media.target_packets + 3);
                    for _ in 0..(1 + catchup) {
                        let Some(pcm) = jb_media.pop() else {
                            break;
                        };
                        if allow_media && media_child.is_none() {
                            let can_try = last_media_spawn_try
                                .map(|t| t.elapsed() >= Duration::from_secs(1))
                                .unwrap_or(true);
                            if can_try {
                                last_media_spawn_try = Some(Instant::now());
                                let target =
                                    find_real_hardware_sink().or_else(|| real_speaker_sink.clone());
                                media_child = spawn_playback_stdin(
                                    target.as_deref(),
                                    2,
                                    "Aurora_Android_Audio",
                                );
                            }
                        }
                        if let Some((_, w)) = media_child.as_mut() {
                            if w.write_all(&pcm).is_err() {
                                stop_playback_child(&mut media_child);
                            }
                        }
                    }
                    last_media_drain = Instant::now();
                }

                hub_rx.dropped.store(
                    jb_mic.dropped_packets + jb_media.dropped_packets,
                    Ordering::Relaxed,
                );
            }

            stop_playback_child(&mut mic_child);
            stop_playback_child(&mut media_child);
        }))
    } else {
        None
    };

    // Main thread: TCP control loop (keepalive pings + config updates)
    let _ = tcp.set_read_timeout(Some(Duration::from_millis(250)));
    let mut last_rx = Instant::now();
    let mut last_ping = Instant::now();
    let mut pending_pings: VecDeque<(u64, Instant)> = VecDeque::new();
    let mut line = String::new();

    while !daemon_stop.load(Ordering::Relaxed) && !hub.disconnect_flag.load(Ordering::Relaxed) {
        if last_rx.elapsed() > Duration::from_secs(8) {
            break;
        }
        if last_ping.elapsed() >= Duration::from_secs(2) {
            let ts = now_unix_secs();
            pending_pings.push_back((ts, Instant::now()));
            let mut o = JsonOut::with_capacity(64);
            o.obj_start();
            o.kv_str("type", "ping");
            o.kv_u64("ts", ts);
            o.obj_end();
            let mut s = o.finish();
            s.push('\n');
            if tcp.write_all(s.as_bytes()).is_err() {
                break;
            }
            last_ping = Instant::now();
        }

        line.clear();
        match reader.read_line(&mut line) {
            Ok(0) => break,
            Ok(_) => {
                last_rx = Instant::now();
                if let Ok(v) = json::parse(&line) {
                    match v.get_str("type") {
                        Some("ping") => {
                            let ts = v.get_u64("ts").unwrap_or(0);
                            let mut o = JsonOut::with_capacity(64);
                            o.obj_start();
                            o.kv_str("type", "pong");
                            o.kv_u64("ts", ts);
                            o.obj_end();
                            let mut s = o.finish();
                            s.push('\n');
                            let _ = tcp.write_all(s.as_bytes());
                        }
                        Some("pong") => {
                            if let Some((_, sent_at)) = pending_pings.pop_front() {
                                let rtt = sent_at.elapsed().as_millis() as u64;
                                if let Ok(mut snap) = hub.snapshot.lock() {
                                    snap.rtt_ms = rtt;
                                }
                            }
                        }
                        Some("udp_port") => {
                            if let Some(p) = v.get_u64("port") {
                                if (1..=65535).contains(&p) {
                                    phone_udp_port.store(p as u32, Ordering::Relaxed);
                                }
                            }
                        }
                        Some("config") => {
                            if let Some(b) = v.get_bool("pcToPhone") {
                                session_pc_to_phone.store(b, Ordering::Relaxed);
                            }
                            if let Some(b) = v.get_bool("phoneMicToPc") {
                                session_mic_to_pc.store(b, Ordering::Relaxed);
                            }
                            if let Some(b) = v.get_bool("phoneMediaToPc") {
                                session_media_to_pc.store(b, Ordering::Relaxed);
                            }
                        }
                        Some("bye") => break,
                        _ => {}
                    }
                }
            }
            Err(_) => {}
        }
    }

    let _ = tcp.write_all(b"{\"type\":\"bye\"}\n");
    session_stop.store(true, Ordering::Relaxed);
    if let Some(h) = tx_handle {
        let _ = h.join();
    }
    if let Some(h) = rx_handle {
        let _ = h.join();
    }
    hub.set_level(STREAM_PC_TO_PHONE, 0.0);
    hub.set_level(STREAM_PHONE_MIC_TO_PC, 0.0);
    hub.set_level(STREAM_PHONE_MEDIA_TO_PC, 0.0);
    if let Ok(mut snap) = hub.snapshot.lock() {
        *snap = AudioSessionSnapshot::default();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn audio_header_round_trip() {
        let hdr = AudioHeader {
            stream_id: STREAM_PHONE_MIC_TO_PC,
            session_id: 0x12345678,
            seq: 99,
            flags: FLAG_STEREO,
            payload_len: 960,
        };
        let enc = hdr.encode();
        let mut pkt = enc.to_vec();
        pkt.extend_from_slice(&[0u8; 960]);
        let dec = AudioHeader::decode(&pkt).unwrap();
        assert_eq!(dec, hdr);
    }

    #[test]
    fn jitter_buffer_orders_and_conceals() {
        let mut jb = JitterBuffer::new(25, 10, 4);
        jb.push(0, vec![10, 0, 10, 0]);
        assert!(jb.pop().is_none()); // Not primed yet (target=2)
        jb.push(2, vec![20, 0, 20, 0]);
        assert_eq!(jb.pop().unwrap(), vec![10, 0, 10, 0]);
        // Seq 1 missing -> concealment
        let concealed = jb.pop().unwrap();
        assert_eq!(concealed.len(), 4);
        assert_eq!(jb.dropped_packets, 1);
        assert_eq!(jb.pop().unwrap(), vec![20, 0, 20, 0]);
    }

    #[test]
    fn tcp_hello_pin_and_trusted_device_loopback() {
        let mut cfg = LinkConfig {
            audio_require_pin: true,
            audio_pin: "123456".to_string(),
            ..LinkConfig::default()
        };

        // Wrong PIN rejected
        let bad = r#"{"type":"hello","deviceId":"dev1","deviceName":"Pixel","pin":"000000"}"#;
        assert!(authenticate_hello(bad, &mut cfg, 42, 48723).is_err());

        // Right PIN accepted and device added to trusted list
        let good = r#"{"type":"hello","deviceId":"dev1","deviceName":"Pixel","pin":"123456"}"#;
        let (welcome, id, name, newly) = authenticate_hello(good, &mut cfg, 42, 48723).unwrap();
        assert!(welcome.contains("\"welcome\""));
        assert_eq!(id, "dev1");
        assert_eq!(name, "Pixel");
        assert!(newly);

        // Subsequent reconnect without PIN succeeds because dev1 is trusted
        let reconnect = r#"{"type":"hello","deviceId":"dev1","deviceName":"Pixel","pin":""}"#;
        let (_, _, _, newly2) = authenticate_hello(reconnect, &mut cfg, 43, 48723).unwrap();
        assert!(!newly2);
    }

    #[test]
    fn pick_real_hardware_sink_skips_aurora_virtual_sinks() {
        let sinks = "\
162\taurora_wifi_speaker\tPipeWire\tfloat32le 2ch 48000Hz\tIDLE
163\taurora_android_mic_sink\tPipeWire\tfloat32le 1ch 48000Hz\tSUSPENDED
57\talsa_output.pci-0000_00_1f.3.analog-stereo\tPipeWire\ts32le 2ch 48000Hz\tSUSPENDED
";
        assert_eq!(
            pick_real_hardware_sink_from_list(sinks).as_deref(),
            Some("alsa_output.pci-0000_00_1f.3.analog-stereo")
        );
    }
}
