use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use crate::crypto::{
    aes256_cbc_decrypt, aes256_cbc_encrypt, ct_eq, decode_twos_complement, encode_twos_complement,
    hkdf_sha256, hmac_sha256, p256_ecdh, p256_generate_keypair, sha256, sha512,
};
use crate::mdns::{gen_qs_endpoint_info, parse_qs_endpoint_info};
use crate::proto::{
    decode_d2d_message, decode_generic_p256_key, decode_header_and_body, decode_offline_frame,
    decode_secure_message, decode_sharing_frame, decode_ukey2_client_finished,
    decode_ukey2_client_init, decode_ukey2_message, decode_ukey2_server_init, encode_d2d_message,
    encode_generic_p256_key, encode_header_and_body, encode_offline_connection_request,
    encode_offline_connection_response_accept, encode_offline_disconnection,
    encode_offline_keepalive, encode_offline_payload_transfer, encode_secure_message,
    encode_sharing_introduction, encode_sharing_paired_key_encryption,
    encode_sharing_paired_key_result, encode_sharing_response, encode_ukey2_alert,
    encode_ukey2_client_finished, encode_ukey2_client_init, encode_ukey2_server_init, OfflineV1,
    SharingFileMeta, SharingTextMeta, SharingV1, PAIRED_RESULT_UNABLE, PAYLOAD_CHUNK_LAST,
    PAYLOAD_PACKET_DATA, PAYLOAD_TYPE_BYTES, PAYLOAD_TYPE_FILE, RESPONSE_ACCEPT,
    SHARING_STATUS_ACCEPT, SHARING_STATUS_REJECT, SHARING_STATUS_UNSUPPORTED, UKEY2_CLIENT_FINISH,
    UKEY2_CLIENT_INIT, UKEY2_SERVER_INIT,
};
use crate::util::{
    csprng_bytes, infer_mime_and_type, now_unix_secs, sanitize_filename, unique_dest_path, which,
};

const MAX_FRAME_LEN: usize = 6 * 1024 * 1024;
const FILE_CHUNK_SIZE: usize = 512 * 1024;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ConsentDecision {
    Pending,
    Accept,
    Reject,
    Cancel,
}

#[derive(Debug, Clone)]
pub struct TransferRecord {
    pub id: String,
    pub direction: String, // "inbound" | "outbound"
    pub peer_name: String,
    pub peer_ip: String,
    pub state: String, // "handshaking" | "waiting_consent" | "transferring" | "finished" | "rejected" | "cancelled" | "failed"
    pub pin_code: String,
    pub files: Vec<String>,
    pub text_preview: String,
    pub total_bytes: u64,
    pub transferred_bytes: u64,
    pub destination: String,
    pub error: String,
    pub timestamp_unix: u64,
}

pub struct ConsentGate {
    pub lock: Mutex<ConsentDecision>,
    pub cv: Condvar,
}

impl ConsentGate {
    pub fn new() -> Self {
        Self {
            lock: Mutex::new(ConsentDecision::Pending),
            cv: Condvar::new(),
        }
    }

    pub fn decide(&self, d: ConsentDecision) {
        if let Ok(mut g) = self.lock.lock() {
            *g = d;
            self.cv.notify_all();
        }
    }
}

pub struct QuickShareHub {
    pub transfers: Mutex<Vec<TransferRecord>>,
    pub gates: Mutex<HashMap<String, Arc<ConsentGate>>>,
}

impl QuickShareHub {
    pub fn new() -> Self {
        Self {
            transfers: Mutex::new(Vec::new()),
            gates: Mutex::new(HashMap::new()),
        }
    }

    pub fn upsert(&self, rec: TransferRecord) {
        if let Ok(mut list) = self.transfers.lock() {
            if let Some(pos) = list.iter().position(|r| r.id == rec.id) {
                list[pos] = rec;
            } else {
                list.insert(0, rec);
                if list.len() > 40 {
                    list.truncate(40);
                }
            }
        }
    }

    pub fn update<F>(&self, id: &str, f: F)
    where
        F: FnOnce(&mut TransferRecord),
    {
        if let Ok(mut list) = self.transfers.lock() {
            if let Some(rec) = list.iter_mut().find(|r| r.id == id) {
                f(rec);
            }
        }
    }

    pub fn snapshot(&self) -> Vec<TransferRecord> {
        self.transfers.lock().map(|l| l.clone()).unwrap_or_default()
    }

    pub fn clear_finished(&self) {
        if let Ok(mut list) = self.transfers.lock() {
            list.retain(|r| {
                matches!(
                    r.state.as_str(),
                    "handshaking" | "waiting_consent" | "transferring"
                )
            });
        }
    }

    pub fn register_gate(&self, id: &str) -> Arc<ConsentGate> {
        let gate = Arc::new(ConsentGate::new());
        if let Ok(mut g) = self.gates.lock() {
            g.insert(id.to_string(), Arc::clone(&gate));
        }
        gate
    }

    pub fn remove_gate(&self, id: &str) {
        if let Ok(mut g) = self.gates.lock() {
            g.remove(id);
        }
    }

    pub fn decide(&self, id: &str, decision: ConsentDecision) -> bool {
        let found = self.gates.lock().ok().and_then(|g| g.get(id).cloned());
        if let Some(gate) = found {
            gate.decide(decision);
            return true;
        }
        false
    }
}

struct SessionKeys {
    encrypt_key: [u8; 32],
    send_hmac_key: [u8; 32],
    decrypt_key: [u8; 32],
    recv_hmac_key: [u8; 32],
    pin_code: String,
    send_seq: i32,
    recv_seq: i32,
}

pub fn to_four_digit_pin(auth_string: &[u8]) -> String {
    let mut hash: i32 = 0;
    let mut mult: i32 = 1;
    for &b in auth_string {
        hash = (hash + (b as i8 as i32) * mult) % 9973;
        mult = (mult * 31) % 9973;
    }
    format!("{:04}", hash.abs())
}

fn derive_session_keys(
    ecdh_shared_x: &[u8; 32],
    client_init_raw: &[u8],
    server_init_raw: &[u8],
    is_server: bool,
) -> Result<SessionKeys, String> {
    let derived_secret = sha256(ecdh_shared_x);
    let mut ukey_info = Vec::with_capacity(client_init_raw.len() + server_init_raw.len());
    ukey_info.extend_from_slice(client_init_raw);
    ukey_info.extend_from_slice(server_init_raw);

    let auth_string = hkdf_sha256(b"UKEY2 v1 auth", &derived_secret, &ukey_info, 32);
    let next_secret = hkdf_sha256(b"UKEY2 v1 next", &derived_secret, &ukey_info, 32);

    let d2d_salt = sha256(b"D2D");
    let d2d_client = hkdf_sha256(&d2d_salt, &next_secret, b"client", 32);
    let d2d_server = hkdf_sha256(&d2d_salt, &next_secret, b"server", 32);

    let sm_salt = sha256(b"SecureMessage");
    let client_enc: [u8; 32] = hkdf_sha256(&sm_salt, &d2d_client, b"ENC:2", 32)
        .try_into()
        .map_err(|_| "Key length error".to_string())?;
    let client_hmac: [u8; 32] = hkdf_sha256(&sm_salt, &d2d_client, b"SIG:1", 32)
        .try_into()
        .map_err(|_| "Key length error".to_string())?;
    let server_enc: [u8; 32] = hkdf_sha256(&sm_salt, &d2d_server, b"ENC:2", 32)
        .try_into()
        .map_err(|_| "Key length error".to_string())?;
    let server_hmac: [u8; 32] = hkdf_sha256(&sm_salt, &d2d_server, b"SIG:1", 32)
        .try_into()
        .map_err(|_| "Key length error".to_string())?;

    let pin_code = to_four_digit_pin(&auth_string);
    if is_server {
        Ok(SessionKeys {
            encrypt_key: server_enc,
            send_hmac_key: server_hmac,
            decrypt_key: client_enc,
            recv_hmac_key: client_hmac,
            pin_code,
            send_seq: 0,
            recv_seq: 0,
        })
    } else {
        Ok(SessionKeys {
            encrypt_key: client_enc,
            send_hmac_key: client_hmac,
            decrypt_key: server_enc,
            recv_hmac_key: server_hmac,
            pin_code,
            send_seq: 0,
            recv_seq: 0,
        })
    }
}

fn read_frame(stream: &mut TcpStream) -> Result<Vec<u8>, String> {
    let mut len_buf = [0u8; 4];
    stream
        .read_exact(&mut len_buf)
        .map_err(|e| format!("Socket read error: {e}"))?;
    let len = u32::from_be_bytes(len_buf) as usize;
    if len == 0 || len > MAX_FRAME_LEN {
        return Err(format!("Invalid Quick Share frame length: {len}"));
    }
    let mut buf = vec![0u8; len];
    stream
        .read_exact(&mut buf)
        .map_err(|e| format!("Socket payload read error: {e}"))?;
    Ok(buf)
}

fn write_frame(stream: &mut TcpStream, data: &[u8]) -> Result<(), String> {
    let len = data.len() as u32;
    let mut out = Vec::with_capacity(4 + data.len());
    out.extend_from_slice(&len.to_be_bytes());
    out.extend_from_slice(data);
    stream
        .write_all(&out)
        .and_then(|_| stream.flush())
        .map_err(|e| format!("Socket write error: {e}"))
}

fn send_encrypted_offline(
    stream: &mut TcpStream,
    keys: &mut SessionKeys,
    offline_bytes: &[u8],
) -> Result<(), String> {
    keys.send_seq += 1;
    let d2d = encode_d2d_message(keys.send_seq, offline_bytes);
    let iv_vec = csprng_bytes(16);
    let iv: [u8; 16] = iv_vec
        .try_into()
        .map_err(|_| "IV generation failed".to_string())?;
    let ct = aes256_cbc_encrypt(&keys.encrypt_key, &iv, &d2d);
    let hb = encode_header_and_body(&iv, &ct);
    let sig = hmac_sha256(&keys.send_hmac_key, &hb);
    let sm = encode_secure_message(&hb, &sig);
    write_frame(stream, &sm)
}

fn send_encrypted_sharing(
    stream: &mut TcpStream,
    keys: &mut SessionKeys,
    sharing_bytes: &[u8],
) -> Result<(), String> {
    let id_bytes = csprng_bytes(8);
    let payload_id = i64::from_be_bytes(id_bytes.try_into().unwrap_or([1; 8]));
    let total = sharing_bytes.len() as i64;
    let f1 = encode_offline_payload_transfer(
        payload_id,
        PAYLOAD_TYPE_BYTES,
        total,
        None,
        0,
        0,
        sharing_bytes,
    );
    send_encrypted_offline(stream, keys, &f1)?;
    let f2 = encode_offline_payload_transfer(
        payload_id,
        PAYLOAD_TYPE_BYTES,
        total,
        None,
        PAYLOAD_CHUNK_LAST,
        total,
        &[],
    );
    send_encrypted_offline(stream, keys, &f2)
}

fn recv_encrypted_offline(
    stream: &mut TcpStream,
    keys: &mut SessionKeys,
) -> Result<OfflineV1, String> {
    let raw = read_frame(stream)?;
    let (hb, sig) = decode_secure_message(&raw)?;
    let expected_sig = hmac_sha256(&keys.recv_hmac_key, &hb);
    if !ct_eq(&expected_sig, &sig) {
        return Err("SecureMessage HMAC verification failed".to_string());
    }
    let (iv, ct) = decode_header_and_body(&hb)?;
    let pt = aes256_cbc_decrypt(&keys.decrypt_key, &iv, &ct)?;
    let (seq, msg) = decode_d2d_message(&pt)?;
    keys.recv_seq += 1;
    if seq != keys.recv_seq {
        return Err(format!(
            "Invalid D2D sequence number: got {seq}, expected {}",
            keys.recv_seq
        ));
    }
    decode_offline_frame(&msg)
}

fn new_transfer_id() -> String {
    let b = csprng_bytes(6);
    format!(
        "qs-{:02x}{:02x}{:02x}{:02x}{:02x}{:02x}",
        b[0], b[1], b[2], b[3], b[4], b[5]
    )
}

fn notify_user(title: &str, body: &str) {
    if let Some(bin) = which("notify-send") {
        let _ = Command::new(bin)
            .args(["-a", "Aurora Link", title, body])
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn();
    }
}

fn copy_to_clipboard(text: &str) {
    if let Some(bin) = which("wl-copy") {
        if let Ok(mut child) = Command::new(bin)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
        {
            if let Some(mut stdin) = child.stdin.take() {
                let _ = stdin.write_all(text.as_bytes());
            }
            let _ = child.wait();
        }
    }
}

// ============================================================================
// Inbound Receiver
// ============================================================================
#[derive(Clone)]
pub struct InboundConfig {
    pub receive_dir: PathBuf,
    pub auto_accept: bool,
}

pub fn handle_inbound_connection(
    mut stream: TcpStream,
    peer_ip: String,
    cfg: InboundConfig,
    hub: Arc<QuickShareHub>,
) {
    let id = new_transfer_id();
    let mut rec = TransferRecord {
        id: id.clone(),
        direction: "inbound".to_string(),
        peer_name: peer_ip.clone(),
        peer_ip: peer_ip.clone(),
        state: "handshaking".to_string(),
        pin_code: String::new(),
        files: Vec::new(),
        text_preview: String::new(),
        total_bytes: 0,
        transferred_bytes: 0,
        destination: cfg.receive_dir.to_string_lossy().into_owned(),
        error: String::new(),
        timestamp_unix: now_unix_secs(),
    };
    hub.upsert(rec.clone());

    if let Err(err) = run_inbound_session(&mut stream, &cfg, &hub, &mut rec) {
        if rec.state != "finished" && rec.state != "rejected" && rec.state != "cancelled" {
            rec.state = "failed".to_string();
            rec.error = err;
            hub.upsert(rec);
        }
    }
    hub.remove_gate(&id);
}

fn run_inbound_session(
    stream: &mut TcpStream,
    cfg: &InboundConfig,
    hub: &Arc<QuickShareHub>,
    rec: &mut TransferRecord,
) -> Result<(), String> {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(30)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(30)));

    // 1. Offline ConnectionRequest
    let req_bytes = read_frame(stream)?;
    match decode_offline_frame(&req_bytes)? {
        OfflineV1::ConnectionRequest { endpoint_info, .. } => {
            let (_, name) = parse_qs_endpoint_info(&endpoint_info, &rec.peer_ip);
            rec.peer_name = name;
            hub.upsert(rec.clone());
        }
        _ => return Err("Expected ConnectionRequest".to_string()),
    }

    // 2. UKEY2 ClientInit -> ServerInit -> ClientFinished
    let client_init_raw = read_frame(stream)?;
    let (mt, md) = decode_ukey2_message(&client_init_raw)?;
    if mt != UKEY2_CLIENT_INIT {
        let _ = write_frame(stream, &encode_ukey2_alert(3));
        return Err("Expected Ukey2ClientInit".to_string());
    }
    let (commitment, next_proto) = decode_ukey2_client_init(&md)?;
    if next_proto != "AES_256_CBC-HMAC_SHA256" {
        let _ = write_frame(stream, &encode_ukey2_alert(103));
        return Err(format!("Unsupported next_protocol '{next_proto}'"));
    }

    let (priv_key, pub_x, pub_y) = p256_generate_keypair();
    let gpk = encode_generic_p256_key(
        &encode_twos_complement(&pub_x),
        &encode_twos_complement(&pub_y),
    );
    let rand32 = csprng_bytes(32);
    let server_init_raw = encode_ukey2_server_init(&rand32, &gpk);
    write_frame(stream, &server_init_raw)?;

    let client_finish_raw = read_frame(stream)?;
    let (fmt, fmd) = decode_ukey2_message(&client_finish_raw)?;
    if fmt != UKEY2_CLIENT_FINISH {
        let _ = write_frame(stream, &encode_ukey2_alert(3));
        return Err("Expected Ukey2ClientFinished".to_string());
    }
    if !ct_eq(&sha512(&client_finish_raw), &commitment) {
        return Err("UKEY2 commitment verification failed".to_string());
    }
    let peer_gpk_bytes = decode_ukey2_client_finished(&fmd)?;
    let (px_raw, py_raw) = decode_generic_p256_key(&peer_gpk_bytes)?;
    let peer_x = decode_twos_complement(&px_raw)?;
    let peer_y = decode_twos_complement(&py_raw)?;
    let shared_x = p256_ecdh(&priv_key, &peer_x, &peer_y)?;
    let mut keys = derive_session_keys(&shared_x, &client_init_raw, &server_init_raw, true)?;
    rec.pin_code = keys.pin_code.clone();
    hub.upsert(rec.clone());

    // 3. Offline ConnectionResponse
    let peer_resp_raw = read_frame(stream)?;
    match decode_offline_frame(&peer_resp_raw)? {
        OfflineV1::ConnectionResponse { .. } => {}
        _ => return Err("Expected Offline ConnectionResponse".to_string()),
    }
    write_frame(stream, &encode_offline_connection_response_accept())?;

    // 4. Encrypted PairedKeyEncryption -> PairedKeyResult
    let paired_enc = encode_sharing_paired_key_encryption(&csprng_bytes(72), &csprng_bytes(6));
    send_encrypted_sharing(stream, &mut keys, &paired_enc)?;

    let mut bytes_bufs: HashMap<i64, Vec<u8>> = HashMap::new();
    let mut paired_enc_done = false;
    let mut paired_res_done = false;

    let (files_meta, texts_meta, wifis_meta) = loop {
        match recv_encrypted_offline(stream, &mut keys)? {
            OfflineV1::KeepAlive { ack } => {
                if !ack {
                    send_encrypted_offline(stream, &mut keys, &encode_offline_keepalive(true))?;
                }
            }
            OfflineV1::Disconnection => return Err("Peer disconnected during setup".to_string()),
            OfflineV1::PayloadTransfer {
                payload_id,
                payload_type,
                flags,
                offset,
                body,
                ..
            } if payload_type == PAYLOAD_TYPE_BYTES => {
                let buf = bytes_bufs.entry(payload_id).or_default();
                if offset as usize != buf.len() {
                    return Err("Unexpected byte payload offset".to_string());
                }
                if !body.is_empty() {
                    buf.extend_from_slice(&body);
                }
                if (flags & PAYLOAD_CHUNK_LAST) != 0 {
                    let full = bytes_bufs.remove(&payload_id).unwrap_or_default();
                    match decode_sharing_frame(&full)? {
                        SharingV1::PairedKeyEncryption => {
                            paired_enc_done = true;
                            let res = encode_sharing_paired_key_result(PAIRED_RESULT_UNABLE);
                            send_encrypted_sharing(stream, &mut keys, &res)?;
                        }
                        SharingV1::PairedKeyResult { .. } if paired_enc_done => {
                            paired_res_done = true;
                        }
                        SharingV1::Introduction {
                            files,
                            texts,
                            wifis,
                        } if paired_res_done => {
                            break (files, texts, wifis);
                        }
                        SharingV1::Cancel => {
                            rec.state = "cancelled".to_string();
                            hub.upsert(rec.clone());
                            let _ = send_encrypted_offline(
                                stream,
                                &mut keys,
                                &encode_offline_disconnection(),
                            );
                            return Ok(());
                        }
                        _ => {}
                    }
                }
            }
            _ => {}
        }
    };

    // 5. Consent Gate
    struct FileTarget {
        final_path: PathBuf,
        part_path: PathBuf,
        total_size: i64,
        written: i64,
        file: Option<File>,
    }

    let mut file_targets: HashMap<i64, FileTarget> = HashMap::new();
    let mut text_target_id: Option<(i64, String, bool)> = None; // (payload_id, label, is_wifi)

    if !files_meta.is_empty() {
        fs::create_dir_all(&cfg.receive_dir)
            .map_err(|e| format!("Failed creating receive dir: {e}"))?;
        let mut total_bytes = 0u64;
        let mut names = Vec::with_capacity(files_meta.len());
        for fm in &files_meta {
            let clean = sanitize_filename(&fm.name);
            let final_path = unique_dest_path(&cfg.receive_dir, &clean);
            let part_name = format!(
                ".{}.aurorapart",
                final_path
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("file")
            );
            let part_path = cfg.receive_dir.join(part_name);
            names.push(clean);
            total_bytes += fm.size.max(0) as u64;
            file_targets.insert(
                fm.payload_id,
                FileTarget {
                    final_path,
                    part_path,
                    total_size: fm.size,
                    written: 0,
                    file: None,
                },
            );
        }
        rec.files = names;
        rec.total_bytes = total_bytes;
    } else if let Some(tm) = texts_meta.first() {
        rec.text_preview = tm.title.clone();
        rec.total_bytes = tm.size.max(0) as u64;
        text_target_id = Some((tm.payload_id, tm.title.clone(), false));
    } else if let Some(wm) = wifis_meta.first() {
        rec.text_preview = format!("Wi-Fi: {}", wm.ssid);
        text_target_id = Some((wm.payload_id, wm.ssid.clone(), true));
    } else {
        send_encrypted_sharing(
            stream,
            &mut keys,
            &encode_sharing_response(SHARING_STATUS_UNSUPPORTED),
        )?;
        rec.state = "rejected".to_string();
        hub.upsert(rec.clone());
        return Ok(());
    }

    if !cfg.auto_accept {
        rec.state = "waiting_consent".to_string();
        hub.upsert(rec.clone());
        let summary = if !rec.files.is_empty() {
            format!(
                "{} wants to send {} file(s) (PIN {})",
                rec.peer_name,
                rec.files.len(),
                rec.pin_code
            )
        } else {
            format!(
                "{} wants to share text (PIN {})",
                rec.peer_name, rec.pin_code
            )
        };
        notify_user("Quick Share Incoming", &summary);

        let gate = hub.register_gate(&rec.id);
        let _ = stream.set_read_timeout(Some(Duration::from_millis(250)));
        let deadline = Instant::now() + Duration::from_secs(90);
        let decision = loop {
            {
                let g = gate.lock.lock().map_err(|_| "Gate poisoned".to_string())?;
                if *g != ConsentDecision::Pending {
                    break g.clone();
                }
            }
            if Instant::now() >= deadline {
                break ConsentDecision::Reject;
            }
            // Service keepalives/cancel while waiting for user click
            match read_frame(stream) {
                Ok(raw) => {
                    if let Ok((hb, sig)) = decode_secure_message(&raw) {
                        if ct_eq(&hmac_sha256(&keys.recv_hmac_key, &hb), &sig) {
                            if let Ok((iv, ct)) = decode_header_and_body(&hb) {
                                if let Ok(pt) = aes256_cbc_decrypt(&keys.decrypt_key, &iv, &ct) {
                                    if let Ok((seq, msg)) = decode_d2d_message(&pt) {
                                        keys.recv_seq += 1;
                                        if seq == keys.recv_seq {
                                            match decode_offline_frame(&msg) {
                                                Ok(OfflineV1::KeepAlive { .. }) => {
                                                    let _ = send_encrypted_offline(
                                                        stream,
                                                        &mut keys,
                                                        &encode_offline_keepalive(true),
                                                    );
                                                }
                                                Ok(OfflineV1::Disconnection) => {
                                                    break ConsentDecision::Cancel;
                                                }
                                                _ => {}
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                Err(_) => {
                    std::thread::sleep(Duration::from_millis(80));
                }
            }
        };
        let _ = stream.set_read_timeout(Some(Duration::from_secs(30)));

        match decision {
            ConsentDecision::Accept => {}
            ConsentDecision::Reject => {
                rec.state = "rejected".to_string();
                hub.upsert(rec.clone());
                let _ = send_encrypted_sharing(
                    stream,
                    &mut keys,
                    &encode_sharing_response(SHARING_STATUS_REJECT),
                );
                return Ok(());
            }
            ConsentDecision::Cancel | ConsentDecision::Pending => {
                rec.state = "cancelled".to_string();
                hub.upsert(rec.clone());
                let _ = send_encrypted_offline(stream, &mut keys, &encode_offline_disconnection());
                return Ok(());
            }
        }
    }

    // Create partial files before accepting
    for ft in file_targets.values_mut() {
        let f = File::create(&ft.part_path)
            .map_err(|e| format!("Failed creating {}: {e}", ft.part_path.display()))?;
        ft.file = Some(f);
    }

    rec.state = "transferring".to_string();
    hub.upsert(rec.clone());
    send_encrypted_sharing(
        stream,
        &mut keys,
        &encode_sharing_response(SHARING_STATUS_ACCEPT),
    )?;

    // 6. Receive File / Text Payloads
    loop {
        match recv_encrypted_offline(stream, &mut keys)? {
            OfflineV1::KeepAlive { ack } => {
                if !ack {
                    send_encrypted_offline(stream, &mut keys, &encode_offline_keepalive(true))?;
                }
            }
            OfflineV1::Disconnection => break,
            OfflineV1::PayloadTransfer {
                packet_type,
                payload_id,
                payload_type,
                flags,
                offset,
                body,
                ..
            } if packet_type == PAYLOAD_PACKET_DATA => {
                if payload_type == PAYLOAD_TYPE_BYTES {
                    let buf = bytes_bufs.entry(payload_id).or_default();
                    if offset as usize != buf.len() {
                        return Err("Invalid byte payload offset".to_string());
                    }
                    if !body.is_empty() {
                        buf.extend_from_slice(&body);
                    }
                    if (flags & PAYLOAD_CHUNK_LAST) != 0 {
                        let full = bytes_bufs.remove(&payload_id).unwrap_or_default();
                        if let Some((tid, label, is_wifi)) = &text_target_id {
                            if *tid == payload_id {
                                let text_val = String::from_utf8_lossy(&full).into_owned();
                                let formatted = if *is_wifi {
                                    format!("{label}: {text_val}")
                                } else {
                                    text_val.clone()
                                };
                                copy_to_clipboard(&formatted);
                                rec.text_preview = formatted;
                                rec.transferred_bytes = rec.total_bytes;
                                rec.state = "finished".to_string();
                                hub.upsert(rec.clone());
                                notify_user("Quick Share Received", &rec.text_preview);
                                let _ = send_encrypted_offline(
                                    stream,
                                    &mut keys,
                                    &encode_offline_disconnection(),
                                );
                                return Ok(());
                            }
                        } else if let Ok(SharingV1::Cancel) = decode_sharing_frame(&full) {
                            for ft in file_targets.values() {
                                let _ = fs::remove_file(&ft.part_path);
                            }
                            rec.state = "cancelled".to_string();
                            hub.upsert(rec.clone());
                            return Ok(());
                        }
                    }
                } else if payload_type == PAYLOAD_TYPE_FILE {
                    let Some(ft) = file_targets.get_mut(&payload_id) else {
                        return Err(format!("Unknown file payload_id {payload_id}"));
                    };
                    if offset != ft.written {
                        return Err(format!(
                            "Invalid file offset {offset}, expected {}",
                            ft.written
                        ));
                    }
                    if !body.is_empty() {
                        if ft.written + body.len() as i64 > ft.total_size {
                            return Err("File payload exceeded declared size".to_string());
                        }
                        if let Some(f) = ft.file.as_mut() {
                            f.write_all(&body)
                                .map_err(|e| format!("Failed writing file chunk: {e}"))?;
                        }
                        ft.written += body.len() as i64;
                        rec.transferred_bytes += body.len() as u64;
                        hub.update(&rec.id, |r| {
                            r.transferred_bytes = rec.transferred_bytes;
                        });
                    }
                    if (flags & PAYLOAD_CHUNK_LAST) != 0 {
                        if let Some(mut finished) = file_targets.remove(&payload_id) {
                            if let Some(mut f) = finished.file.take() {
                                let _ = f.flush();
                            }
                            fs::rename(&finished.part_path, &finished.final_path).map_err(|e| {
                                format!("Failed finalizing {}: {e}", finished.final_path.display())
                            })?;
                        }
                        if file_targets.is_empty() {
                            rec.state = "finished".to_string();
                            hub.upsert(rec.clone());
                            notify_user(
                                "Quick Share Received",
                                &format!(
                                    "Saved {} file(s) from {} to {}",
                                    rec.files.len(),
                                    rec.peer_name,
                                    rec.destination
                                ),
                            );
                            let _ = send_encrypted_offline(
                                stream,
                                &mut keys,
                                &encode_offline_disconnection(),
                            );
                            return Ok(());
                        }
                    }
                }
            }
            _ => {}
        }
    }

    if file_targets.is_empty() && rec.state == "transferring" {
        rec.state = "finished".to_string();
        hub.upsert(rec.clone());
    }
    Ok(())
}

// ============================================================================
// Outbound Sender
// ============================================================================
pub enum OutboundContent {
    Files(Vec<PathBuf>),
    Text(String),
}

pub fn send_outbound(
    endpoint_id: [u8; 4],
    local_name: &str,
    peer_ip: &str,
    peer_port: u16,
    peer_name: &str,
    content: OutboundContent,
    hub: Arc<QuickShareHub>,
) -> Result<String, String> {
    let id = new_transfer_id();
    let (file_names, total_bytes) = match &content {
        OutboundContent::Files(paths) => {
            let mut names = Vec::with_capacity(paths.len());
            let mut sum = 0u64;
            for p in paths {
                let meta =
                    fs::metadata(p).map_err(|e| format!("Cannot read {}: {e}", p.display()))?;
                if !meta.is_file() {
                    return Err(format!("Not a regular file: {}", p.display()));
                }
                names.push(
                    p.file_name()
                        .and_then(|s| s.to_str())
                        .unwrap_or("file")
                        .to_string(),
                );
                sum += meta.len();
            }
            if names.is_empty() {
                return Err("No files specified".to_string());
            }
            (names, sum)
        }
        OutboundContent::Text(t) => (Vec::new(), t.len() as u64),
    };

    let mut rec = TransferRecord {
        id: id.clone(),
        direction: "outbound".to_string(),
        peer_name: peer_name.to_string(),
        peer_ip: peer_ip.to_string(),
        state: "handshaking".to_string(),
        pin_code: String::new(),
        files: file_names,
        text_preview: match &content {
            OutboundContent::Text(t) => t.chars().take(120).collect(),
            OutboundContent::Files(_) => String::new(),
        },
        total_bytes,
        transferred_bytes: 0,
        destination: String::new(),
        error: String::new(),
        timestamp_unix: now_unix_secs(),
    };
    hub.upsert(rec.clone());

    let addr = format!("{peer_ip}:{peer_port}");
    let mut stream = TcpStream::connect_timeout(
        &addr
            .parse()
            .map_err(|e| format!("Invalid target {addr}: {e}"))?,
        Duration::from_secs(8),
    )
    .map_err(|e| {
        rec.state = "failed".to_string();
        rec.error = format!("Connect failed: {e}");
        hub.upsert(rec.clone());
        rec.error.clone()
    })?;

    if let Err(err) = run_outbound_session(
        &mut stream,
        endpoint_id,
        local_name,
        content,
        &hub,
        &mut rec,
    ) {
        if rec.state != "finished" && rec.state != "rejected" && rec.state != "cancelled" {
            rec.state = "failed".to_string();
            rec.error = err.clone();
            hub.upsert(rec);
        }
        return Err(err);
    }
    Ok(id)
}

fn run_outbound_session(
    stream: &mut TcpStream,
    endpoint_id: [u8; 4],
    local_name: &str,
    content: OutboundContent,
    hub: &Arc<QuickShareHub>,
    rec: &mut TransferRecord,
) -> Result<(), String> {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(60)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(30)));

    // 1. ConnectionRequest
    let ep_id_str = String::from_utf8_lossy(&endpoint_id).into_owned();
    let ep_info = gen_qs_endpoint_info(3, local_name);
    let conn_req = encode_offline_connection_request(&ep_id_str, local_name, &ep_info);
    write_frame(stream, &conn_req)?;

    // 2. UKEY2 ClientInit
    let (priv_key, pub_x, pub_y) = p256_generate_keypair();
    let gpk = encode_generic_p256_key(
        &encode_twos_complement(&pub_x),
        &encode_twos_complement(&pub_y),
    );
    let client_finish_raw = encode_ukey2_client_finished(&gpk);
    let commitment = sha512(&client_finish_raw);
    let client_init_raw = encode_ukey2_client_init(&csprng_bytes(32), &commitment);
    write_frame(stream, &client_init_raw)?;

    // 3. UKEY2 ServerInit
    let server_init_raw = read_frame(stream)?;
    let (smt, smd) = decode_ukey2_message(&server_init_raw)?;
    if smt != UKEY2_SERVER_INIT {
        let _ = write_frame(stream, &encode_ukey2_alert(3));
        return Err("Expected Ukey2ServerInit".to_string());
    }
    let server_gpk = decode_ukey2_server_init(&smd)?;
    let (sx_raw, sy_raw) = decode_generic_p256_key(&server_gpk)?;
    let server_x = decode_twos_complement(&sx_raw)?;
    let server_y = decode_twos_complement(&sy_raw)?;
    let shared_x = p256_ecdh(&priv_key, &server_x, &server_y)?;
    let mut keys = derive_session_keys(&shared_x, &client_init_raw, &server_init_raw, false)?;
    rec.pin_code = keys.pin_code.clone();
    hub.upsert(rec.clone());

    // 4. ClientFinish + Offline ConnectionResponse(Accept)
    write_frame(stream, &client_finish_raw)?;
    write_frame(stream, &encode_offline_connection_response_accept())?;

    let peer_resp_raw = read_frame(stream)?;
    match decode_offline_frame(&peer_resp_raw)? {
        OfflineV1::ConnectionResponse { response } if response == RESPONSE_ACCEPT => {}
        _ => return Err("Remote device rejected offline connection".to_string()),
    }

    // 5. Encrypted PairedKeyEncryption -> PairedKeyResult -> Introduction
    let paired_enc = encode_sharing_paired_key_encryption(&csprng_bytes(72), &csprng_bytes(6));
    send_encrypted_sharing(stream, &mut keys, &paired_enc)?;

    let mut bytes_bufs: HashMap<i64, Vec<u8>> = HashMap::new();
    let mut paired_enc_done = false;

    loop {
        match recv_encrypted_offline(stream, &mut keys)? {
            OfflineV1::KeepAlive { ack } => {
                if !ack {
                    send_encrypted_offline(stream, &mut keys, &encode_offline_keepalive(true))?;
                }
            }
            OfflineV1::Disconnection => return Err("Peer disconnected during pairing".to_string()),
            OfflineV1::PayloadTransfer {
                payload_id,
                payload_type,
                flags,
                offset,
                body,
                ..
            } if payload_type == PAYLOAD_TYPE_BYTES => {
                let buf = bytes_bufs.entry(payload_id).or_default();
                if offset as usize != buf.len() {
                    return Err("Invalid byte payload offset".to_string());
                }
                if !body.is_empty() {
                    buf.extend_from_slice(&body);
                }
                if (flags & PAYLOAD_CHUNK_LAST) != 0 {
                    let full = bytes_bufs.remove(&payload_id).unwrap_or_default();
                    match decode_sharing_frame(&full)? {
                        SharingV1::PairedKeyEncryption => {
                            paired_enc_done = true;
                            let res = encode_sharing_paired_key_result(PAIRED_RESULT_UNABLE);
                            send_encrypted_sharing(stream, &mut keys, &res)?;
                        }
                        SharingV1::PairedKeyResult { .. } if paired_enc_done => {
                            break;
                        }
                        SharingV1::Cancel => {
                            rec.state = "cancelled".to_string();
                            hub.upsert(rec.clone());
                            return Ok(());
                        }
                        _ => {}
                    }
                }
            }
            _ => {}
        }
    }

    // Build IntroductionFrame
    struct OutFile {
        payload_id: i64,
        path: PathBuf,
        name: String,
        size: i64,
    }
    let mut out_files = Vec::new();
    let mut out_text: Option<(i64, Vec<u8>)> = None;

    let intro_bytes = match content {
        OutboundContent::Files(paths) => {
            let mut metas = Vec::with_capacity(paths.len());
            for p in paths {
                let meta = fs::metadata(&p).map_err(|e| format!("Stat failed: {e}"))?;
                let size = meta.len() as i64;
                let name = p
                    .file_name()
                    .and_then(|s| s.to_str())
                    .unwrap_or("file.bin")
                    .to_string();
                let (mime, ftype) = infer_mime_and_type(&p);
                let pid_bytes = csprng_bytes(8);
                let payload_id = i64::from_be_bytes(pid_bytes.try_into().unwrap_or([2; 8]));
                metas.push(SharingFileMeta {
                    name: name.clone(),
                    file_type: ftype as i32,
                    payload_id,
                    size,
                    mime_type: mime.to_string(),
                });
                out_files.push(OutFile {
                    payload_id,
                    path: p,
                    name,
                    size,
                });
            }
            encode_sharing_introduction(&metas, &[])
        }
        OutboundContent::Text(txt) => {
            let pid_bytes = csprng_bytes(8);
            let payload_id = i64::from_be_bytes(pid_bytes.try_into().unwrap_or([3; 8]));
            let bytes = txt.into_bytes();
            let title = String::from_utf8_lossy(&bytes[..bytes.len().min(64)]).into_owned();
            let tm = SharingTextMeta {
                title,
                text_type: 1,
                payload_id,
                size: bytes.len() as i64,
            };
            out_text = Some((payload_id, bytes));
            encode_sharing_introduction(&[], &[tm])
        }
    };

    rec.state = "waiting_consent".to_string();
    hub.upsert(rec.clone());
    send_encrypted_sharing(stream, &mut keys, &intro_bytes)?;

    // Wait for recipient Accept / Reject
    loop {
        match recv_encrypted_offline(stream, &mut keys)? {
            OfflineV1::KeepAlive { ack } => {
                if !ack {
                    send_encrypted_offline(stream, &mut keys, &encode_offline_keepalive(true))?;
                }
            }
            OfflineV1::Disconnection => {
                rec.state = "cancelled".to_string();
                hub.upsert(rec.clone());
                return Ok(());
            }
            OfflineV1::PayloadTransfer {
                payload_id,
                payload_type,
                flags,
                offset,
                body,
                ..
            } if payload_type == PAYLOAD_TYPE_BYTES => {
                let buf = bytes_bufs.entry(payload_id).or_default();
                if offset as usize != buf.len() {
                    return Err("Invalid byte payload offset".to_string());
                }
                if !body.is_empty() {
                    buf.extend_from_slice(&body);
                }
                if (flags & PAYLOAD_CHUNK_LAST) != 0 {
                    let full = bytes_bufs.remove(&payload_id).unwrap_or_default();
                    match decode_sharing_frame(&full)? {
                        SharingV1::Response { status } => {
                            if status == SHARING_STATUS_ACCEPT {
                                break;
                            }
                            rec.state = "rejected".to_string();
                            hub.upsert(rec.clone());
                            let _ = send_encrypted_offline(
                                stream,
                                &mut keys,
                                &encode_offline_disconnection(),
                            );
                            return Ok(());
                        }
                        SharingV1::Cancel => {
                            rec.state = "cancelled".to_string();
                            hub.upsert(rec.clone());
                            return Ok(());
                        }
                        _ => {}
                    }
                }
            }
            _ => {}
        }
    }

    // Stream payloads
    rec.state = "transferring".to_string();
    hub.upsert(rec.clone());

    if let Some((pid, bytes)) = out_text {
        let total = bytes.len() as i64;
        let f1 =
            encode_offline_payload_transfer(pid, PAYLOAD_TYPE_BYTES, total, None, 0, 0, &bytes);
        send_encrypted_offline(stream, &mut keys, &f1)?;
        let f2 = encode_offline_payload_transfer(
            pid,
            PAYLOAD_TYPE_BYTES,
            total,
            None,
            PAYLOAD_CHUNK_LAST,
            total,
            &[],
        );
        send_encrypted_offline(stream, &mut keys, &f2)?;
        rec.transferred_bytes = rec.total_bytes;
    } else {
        let mut buf = vec![0u8; FILE_CHUNK_SIZE];
        for of in out_files {
            let mut file = File::open(&of.path)
                .map_err(|e| format!("Failed opening {}: {e}", of.path.display()))?;
            let mut offset = 0i64;
            loop {
                let n = file
                    .read(&mut buf)
                    .map_err(|e| format!("Failed reading {}: {e}", of.path.display()))?;
                if n == 0 {
                    break;
                }
                let frame = encode_offline_payload_transfer(
                    of.payload_id,
                    PAYLOAD_TYPE_FILE,
                    of.size,
                    Some(&of.name),
                    0,
                    offset,
                    &buf[..n],
                );
                send_encrypted_offline(stream, &mut keys, &frame)?;
                offset += n as i64;
                rec.transferred_bytes += n as u64;
                hub.update(&rec.id, |r| {
                    r.transferred_bytes = rec.transferred_bytes;
                });
            }
            let last = encode_offline_payload_transfer(
                of.payload_id,
                PAYLOAD_TYPE_FILE,
                of.size,
                Some(&of.name),
                PAYLOAD_CHUNK_LAST,
                offset,
                &[],
            );
            send_encrypted_offline(stream, &mut keys, &last)?;
        }
    }

    rec.state = "finished".to_string();
    hub.upsert(rec.clone());
    let _ = send_encrypted_offline(stream, &mut keys, &encode_offline_disconnection());
    Ok(())
}

pub fn spawn_quickshare_listener(
    port: u16,
    cfg: Arc<Mutex<InboundConfig>>,
    hub: Arc<QuickShareHub>,
) -> Result<(u16, Arc<std::sync::atomic::AtomicBool>), String> {
    let listener = TcpListener::bind(("0.0.0.0", port))
        .or_else(|_| TcpListener::bind(("0.0.0.0", 0)))
        .map_err(|e| format!("Failed binding Quick Share TCP listener: {e}"))?;
    let actual_port = listener
        .local_addr()
        .map_err(|e| format!("local_addr failed: {e}"))?
        .port();
    let _ = listener.set_nonblocking(true);
    let stop_flag = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let flag_clone = Arc::clone(&stop_flag);

    std::thread::spawn(move || {
        while !flag_clone.load(std::sync::atomic::Ordering::Relaxed) {
            match listener.accept() {
                Ok((stream, addr)) => {
                    let _ = stream.set_nonblocking(false);
                    let cur_cfg = cfg.lock().map(|g| g.clone()).unwrap_or(InboundConfig {
                        receive_dir: PathBuf::from("/tmp"),
                        auto_accept: false,
                    });
                    let hub_c = Arc::clone(&hub);
                    let ip = addr.ip().to_string();
                    std::thread::spawn(move || {
                        handle_inbound_connection(stream, ip, cur_cfg, hub_c);
                    });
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

    Ok((actual_port, stop_flag))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::util::now_unix_nanos;

    fn temp_dir(tag: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!("aurora_qs_{tag}_{}", now_unix_nanos()));
        fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn quickshare_loopback_multi_file_and_zero_byte_and_reject() {
        let recv_dir = temp_dir("recv");
        let src_dir = temp_dir("src");

        let big_file = src_dir.join("big.bin");
        let mut big_data = vec![0u8; 600_000];
        for (i, b) in big_data.iter_mut().enumerate() {
            *b = ((i * 31 + 7) & 0xff) as u8;
        }
        fs::write(&big_file, &big_data).unwrap();

        let empty_file = src_dir.join("empty.txt");
        fs::write(&empty_file, b"").unwrap();

        let hub_rx = Arc::new(QuickShareHub::new());
        let hub_tx = Arc::new(QuickShareHub::new());
        let cfg = Arc::new(Mutex::new(InboundConfig {
            receive_dir: recv_dir.clone(),
            auto_accept: true,
        }));
        let (port, stop) = spawn_quickshare_listener(0, cfg, Arc::clone(&hub_rx)).unwrap();

        let tx_id = send_outbound(
            *b"AU01",
            "Aurora-Test",
            "127.0.0.1",
            port,
            "Receiver",
            OutboundContent::Files(vec![big_file.clone(), empty_file.clone()]),
            Arc::clone(&hub_tx),
        )
        .unwrap();

        // Wait for receiver thread to finish decrypting and renaming
        for _ in 0..200 {
            if hub_rx.snapshot().iter().any(|r| r.state == "finished") {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }

        let rx_snap = hub_rx.snapshot();
        let tx_snap = hub_tx.snapshot();
        assert_eq!(tx_snap[0].id, tx_id);
        assert_eq!(tx_snap[0].state, "finished");
        assert_eq!(rx_snap[0].state, "finished");
        assert_eq!(tx_snap[0].pin_code, rx_snap[0].pin_code);
        assert_eq!(tx_snap[0].pin_code.len(), 4);

        let rx_big = fs::read(recv_dir.join("big.bin")).unwrap();
        assert_eq!(sha256(&rx_big), sha256(&big_data));
        let rx_empty = fs::read(recv_dir.join("empty.txt")).unwrap();
        assert!(rx_empty.is_empty());

        // Test reject flow
        let cfg_reject = Arc::new(Mutex::new(InboundConfig {
            receive_dir: recv_dir.clone(),
            auto_accept: false,
        }));
        let (port2, stop2) = spawn_quickshare_listener(0, cfg_reject, Arc::clone(&hub_rx)).unwrap();
        let hub_rx_clone = Arc::clone(&hub_rx);
        std::thread::spawn(move || {
            for _ in 0..80 {
                let snap = hub_rx_clone.snapshot();
                if let Some(pending) = snap.iter().find(|r| r.state == "waiting_consent") {
                    hub_rx_clone.decide(&pending.id, ConsentDecision::Reject);
                    break;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
        });
        send_outbound(
            *b"AU02",
            "Aurora-Test",
            "127.0.0.1",
            port2,
            "Receiver",
            OutboundContent::Text("hello".to_string()),
            Arc::clone(&hub_tx),
        )
        .unwrap();
        assert_eq!(hub_tx.snapshot()[0].state, "rejected");

        stop.store(true, std::sync::atomic::Ordering::Relaxed);
        stop2.store(true, std::sync::atomic::Ordering::Relaxed);
        let _ = fs::remove_dir_all(&recv_dir);
        let _ = fs::remove_dir_all(&src_dir);
    }
}
