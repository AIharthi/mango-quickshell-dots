// Exact wire-compatible Protobuf encoder/decoder for Android Quick Share
// (location.nearby.connections, securegcm, securemessage, sharing.nearby).

#[derive(Default)]
pub struct ProtoWriter {
    buf: Vec<u8>,
}

impl ProtoWriter {
    pub fn new() -> Self {
        Self { buf: Vec::new() }
    }

    pub fn finish(self) -> Vec<u8> {
        self.buf
    }

    pub fn write_varint(&mut self, mut v: u64) {
        loop {
            let byte = (v & 0x7f) as u8;
            v >>= 7;
            if v == 0 {
                self.buf.push(byte);
                break;
            } else {
                self.buf.push(byte | 0x80);
            }
        }
    }

    pub fn write_tag(&mut self, field: u32, wire_type: u8) {
        self.write_varint(((field as u64) << 3) | (wire_type as u64));
    }

    pub fn write_i32(&mut self, field: u32, v: i32) {
        self.write_tag(field, 0);
        self.write_varint(v as i64 as u64);
    }

    pub fn write_i64(&mut self, field: u32, v: i64) {
        self.write_tag(field, 0);
        self.write_varint(v as u64);
    }

    pub fn write_bool(&mut self, field: u32, v: bool) {
        self.write_tag(field, 0);
        self.write_varint(u64::from(v));
    }

    pub fn write_bytes(&mut self, field: u32, bytes: &[u8]) {
        self.write_tag(field, 2);
        self.write_varint(bytes.len() as u64);
        self.buf.extend_from_slice(bytes);
    }

    pub fn write_str(&mut self, field: u32, s: &str) {
        self.write_bytes(field, s.as_bytes());
    }
}

pub struct ProtoReader<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> ProtoReader<'a> {
    pub fn new(data: &'a [u8]) -> Self {
        Self { data, pos: 0 }
    }

    pub fn read_varint(&mut self) -> Result<u64, String> {
        let mut res = 0u64;
        let mut shift = 0u32;
        while self.pos < self.data.len() {
            let b = self.data[self.pos];
            self.pos += 1;
            res |= ((b & 0x7f) as u64) << shift;
            if (b & 0x80) == 0 {
                return Ok(res);
            }
            shift += 7;
            if shift >= 64 {
                return Err("Protobuf varint overflow".to_string());
            }
        }
        Err("Unexpected EOF in protobuf varint".to_string())
    }

    pub fn next_field(&mut self) -> Result<Option<(u32, u8)>, String> {
        if self.pos >= self.data.len() {
            return Ok(None);
        }
        let tag = self.read_varint()?;
        let field = (tag >> 3) as u32;
        let wire_type = (tag & 0x07) as u8;
        if field == 0 {
            return Err("Invalid protobuf field number 0".to_string());
        }
        Ok(Some((field, wire_type)))
    }

    pub fn read_bytes(&mut self) -> Result<&'a [u8], String> {
        let len = self.read_varint()? as usize;
        if self.pos + len > self.data.len() {
            return Err("Protobuf length-delimited field exceeds buffer".to_string());
        }
        let slice = &self.data[self.pos..self.pos + len];
        self.pos += len;
        Ok(slice)
    }

    pub fn skip_field(&mut self, wire_type: u8) -> Result<(), String> {
        match wire_type {
            0 => {
                let _ = self.read_varint()?;
                Ok(())
            }
            1 => {
                if self.pos + 8 > self.data.len() {
                    return Err("Protobuf 64-bit field EOF".to_string());
                }
                self.pos += 8;
                Ok(())
            }
            2 => {
                let _ = self.read_bytes()?;
                Ok(())
            }
            5 => {
                if self.pos + 4 > self.data.len() {
                    return Err("Protobuf 32-bit field EOF".to_string());
                }
                self.pos += 4;
                Ok(())
            }
            other => Err(format!("Unsupported protobuf wire type {other}")),
        }
    }
}

// ============================================================================
// Constants & Enums
// ============================================================================
pub const V1_CONNECTION_REQUEST: i32 = 1;
pub const V1_CONNECTION_RESPONSE: i32 = 2;
pub const V1_PAYLOAD_TRANSFER: i32 = 3;
pub const V1_KEEP_ALIVE: i32 = 5;
pub const V1_DISCONNECTION: i32 = 6;

pub const MEDIUM_WIFI_LAN: i32 = 5;
pub const RESPONSE_ACCEPT: i32 = 1;
pub const OS_LINUX: i32 = 100;

pub const PAYLOAD_PACKET_DATA: i32 = 1;
pub const PAYLOAD_TYPE_BYTES: i32 = 1;
pub const PAYLOAD_TYPE_FILE: i32 = 2;
pub const PAYLOAD_CHUNK_LAST: i32 = 1;

pub const UKEY2_ALERT: i32 = 1;
pub const UKEY2_CLIENT_INIT: i32 = 2;
pub const UKEY2_SERVER_INIT: i32 = 3;
pub const UKEY2_CLIENT_FINISH: i32 = 4;
pub const UKEY2_CIPHER_P256_SHA512: i32 = 100;
pub const PUBLIC_KEY_EC_P256: i32 = 1;

pub const SIG_HMAC_SHA256: i32 = 1;
pub const ENC_AES_256_CBC: i32 = 2;
pub const GCM_TYPE_D2D_MSG: i32 = 13;

pub const SHARING_INTRODUCTION: i32 = 1;
pub const SHARING_RESPONSE: i32 = 2;
pub const SHARING_PAIRED_KEY_ENCRYPTION: i32 = 3;
pub const SHARING_PAIRED_KEY_RESULT: i32 = 4;
pub const SHARING_CANCEL: i32 = 6;

pub const SHARING_STATUS_ACCEPT: i32 = 1;
pub const SHARING_STATUS_REJECT: i32 = 2;
pub const SHARING_STATUS_UNSUPPORTED: i32 = 4;

pub const PAIRED_RESULT_UNABLE: i32 = 3;

// ============================================================================
// Decoded Structures & Encoders
// ============================================================================
#[derive(Debug, Clone)]
#[allow(dead_code)]
pub enum OfflineV1 {
    ConnectionRequest {
        endpoint_id: String,
        endpoint_info: Vec<u8>,
    },
    ConnectionResponse {
        response: i32,
    },
    PayloadTransfer {
        packet_type: i32,
        payload_id: i64,
        payload_type: i32,
        total_size: i64,
        file_name: Option<String>,
        flags: i32,
        offset: i64,
        body: Vec<u8>,
        control_event: i32,
    },
    KeepAlive {
        ack: bool,
    },
    Disconnection,
    Other(i32),
}

pub fn decode_offline_frame(data: &[u8]) -> Result<OfflineV1, String> {
    let mut r = ProtoReader::new(data);
    let mut v1_bytes: Option<&[u8]> = None;
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (2, 2) => v1_bytes = Some(r.read_bytes()?),
            _ => r.skip_field(wt)?,
        }
    }
    let v1_raw = v1_bytes.ok_or_else(|| "Missing OfflineFrame.v1".to_string())?;
    let mut vr = ProtoReader::new(v1_raw);
    let mut ftype = 0i32;
    let mut conn_req: Option<&[u8]> = None;
    let mut conn_resp: Option<&[u8]> = None;
    let mut payload_tx: Option<&[u8]> = None;
    let mut keep_alive: Option<&[u8]> = None;

    while let Some((f, wt)) = vr.next_field()? {
        match (f, wt) {
            (1, 0) => ftype = vr.read_varint()? as i32,
            (2, 2) => conn_req = Some(vr.read_bytes()?),
            (3, 2) => conn_resp = Some(vr.read_bytes()?),
            (4, 2) => payload_tx = Some(vr.read_bytes()?),
            (6, 2) => keep_alive = Some(vr.read_bytes()?),
            _ => vr.skip_field(wt)?,
        }
    }

    match ftype {
        V1_CONNECTION_REQUEST => {
            let raw = conn_req.ok_or_else(|| "Missing connection_request".to_string())?;
            let mut cr = ProtoReader::new(raw);
            let mut endpoint_id = String::new();
            let mut endpoint_info = Vec::new();
            while let Some((f, wt)) = cr.next_field()? {
                match (f, wt) {
                    (1, 2) => endpoint_id = String::from_utf8_lossy(cr.read_bytes()?).into_owned(),
                    (6, 2) => endpoint_info = cr.read_bytes()?.to_vec(),
                    _ => cr.skip_field(wt)?,
                }
            }
            Ok(OfflineV1::ConnectionRequest {
                endpoint_id,
                endpoint_info,
            })
        }
        V1_CONNECTION_RESPONSE => {
            let raw = conn_resp.ok_or_else(|| "Missing connection_response".to_string())?;
            let mut cr = ProtoReader::new(raw);
            let mut response = 0i32;
            let mut legacy_status = 0i32;
            while let Some((f, wt)) = cr.next_field()? {
                match (f, wt) {
                    (1, 0) => legacy_status = cr.read_varint()? as i32,
                    (3, 0) => response = cr.read_varint()? as i32,
                    _ => cr.skip_field(wt)?,
                }
            }
            if response == 0 && legacy_status == 0 {
                response = RESPONSE_ACCEPT;
            }
            Ok(OfflineV1::ConnectionResponse { response })
        }
        V1_PAYLOAD_TRANSFER => {
            let raw = payload_tx.ok_or_else(|| "Missing payload_transfer".to_string())?;
            let mut pr = ProtoReader::new(raw);
            let mut packet_type = 0i32;
            let mut header_raw: Option<&[u8]> = None;
            let mut chunk_raw: Option<&[u8]> = None;
            let mut ctrl_raw: Option<&[u8]> = None;
            while let Some((f, wt)) = pr.next_field()? {
                match (f, wt) {
                    (1, 0) => packet_type = pr.read_varint()? as i32,
                    (2, 2) => header_raw = Some(pr.read_bytes()?),
                    (3, 2) => chunk_raw = Some(pr.read_bytes()?),
                    (4, 2) => ctrl_raw = Some(pr.read_bytes()?),
                    _ => pr.skip_field(wt)?,
                }
            }
            let mut payload_id = 0i64;
            let mut payload_type = 0i32;
            let mut total_size = 0i64;
            let mut file_name = None;
            if let Some(hr_bytes) = header_raw {
                let mut hr = ProtoReader::new(hr_bytes);
                while let Some((f, wt)) = hr.next_field()? {
                    match (f, wt) {
                        (1, 0) => payload_id = hr.read_varint()? as i64,
                        (2, 0) => payload_type = hr.read_varint()? as i32,
                        (3, 0) => total_size = hr.read_varint()? as i64,
                        (5, 2) => {
                            file_name = Some(String::from_utf8_lossy(hr.read_bytes()?).into_owned())
                        }
                        _ => hr.skip_field(wt)?,
                    }
                }
            }
            let mut flags = 0i32;
            let mut offset = 0i64;
            let mut body = Vec::new();
            if let Some(cr_bytes) = chunk_raw {
                let mut cr = ProtoReader::new(cr_bytes);
                while let Some((f, wt)) = cr.next_field()? {
                    match (f, wt) {
                        (1, 0) => flags = cr.read_varint()? as i32,
                        (2, 0) => offset = cr.read_varint()? as i64,
                        (3, 2) => body = cr.read_bytes()?.to_vec(),
                        _ => cr.skip_field(wt)?,
                    }
                }
            }
            let mut control_event = 0i32;
            if let Some(ct_bytes) = ctrl_raw {
                let mut ctr = ProtoReader::new(ct_bytes);
                while let Some((f, wt)) = ctr.next_field()? {
                    match (f, wt) {
                        (1, 0) => control_event = ctr.read_varint()? as i32,
                        _ => ctr.skip_field(wt)?,
                    }
                }
            }
            Ok(OfflineV1::PayloadTransfer {
                packet_type,
                payload_id,
                payload_type,
                total_size,
                file_name,
                flags,
                offset,
                body,
                control_event,
            })
        }
        V1_KEEP_ALIVE => {
            let mut ack = false;
            if let Some(ka) = keep_alive {
                let mut kr = ProtoReader::new(ka);
                while let Some((f, wt)) = kr.next_field()? {
                    match (f, wt) {
                        (1, 0) => ack = kr.read_varint()? != 0,
                        _ => kr.skip_field(wt)?,
                    }
                }
            }
            Ok(OfflineV1::KeepAlive { ack })
        }
        V1_DISCONNECTION => Ok(OfflineV1::Disconnection),
        other => Ok(OfflineV1::Other(other)),
    }
}

pub fn encode_offline_connection_request(
    endpoint_id: &str,
    endpoint_name: &str,
    endpoint_info: &[u8],
) -> Vec<u8> {
    let mut cr = ProtoWriter::new();
    cr.write_str(1, endpoint_id);
    cr.write_bytes(2, endpoint_name.as_bytes());
    cr.write_i32(5, MEDIUM_WIFI_LAN);
    cr.write_bytes(6, endpoint_info);

    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, V1_CONNECTION_REQUEST);
    v1.write_bytes(2, &cr.finish());

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

pub fn encode_offline_connection_response_accept() -> Vec<u8> {
    let mut os_info = ProtoWriter::new();
    os_info.write_i32(1, OS_LINUX);

    let mut cr = ProtoWriter::new();
    cr.write_i32(3, RESPONSE_ACCEPT);
    cr.write_bytes(4, &os_info.finish());

    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, V1_CONNECTION_RESPONSE);
    v1.write_bytes(3, &cr.finish());

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

pub fn encode_offline_keepalive(ack: bool) -> Vec<u8> {
    let mut ka = ProtoWriter::new();
    ka.write_bool(1, ack);

    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, V1_KEEP_ALIVE);
    v1.write_bytes(6, &ka.finish());

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

pub fn encode_offline_disconnection() -> Vec<u8> {
    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, V1_DISCONNECTION);
    v1.write_bytes(7, &[]);

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

pub fn encode_offline_payload_transfer(
    payload_id: i64,
    payload_type: i32,
    total_size: i64,
    file_name: Option<&str>,
    flags: i32,
    offset: i64,
    body: &[u8],
) -> Vec<u8> {
    let mut hdr = ProtoWriter::new();
    hdr.write_i64(1, payload_id);
    hdr.write_i32(2, payload_type);
    hdr.write_i64(3, total_size);
    hdr.write_bool(4, false);
    if let Some(name) = file_name {
        hdr.write_str(5, name);
    }

    let mut chunk = ProtoWriter::new();
    chunk.write_i32(1, flags);
    chunk.write_i64(2, offset);
    chunk.write_bytes(3, body);

    let mut pt = ProtoWriter::new();
    pt.write_i32(1, PAYLOAD_PACKET_DATA);
    pt.write_bytes(2, &hdr.finish());
    pt.write_bytes(3, &chunk.finish());

    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, V1_PAYLOAD_TRANSFER);
    v1.write_bytes(4, &pt.finish());

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

// ============================================================================
// UKEY2 & GenericPublicKey
// ============================================================================
pub fn encode_generic_p256_key(x_twos: &[u8], y_twos: &[u8]) -> Vec<u8> {
    let mut ec = ProtoWriter::new();
    ec.write_bytes(1, x_twos);
    ec.write_bytes(2, y_twos);

    let mut gpk = ProtoWriter::new();
    gpk.write_i32(1, PUBLIC_KEY_EC_P256);
    gpk.write_bytes(2, &ec.finish());
    gpk.finish()
}

pub fn decode_generic_p256_key(data: &[u8]) -> Result<(Vec<u8>, Vec<u8>), String> {
    let mut r = ProtoReader::new(data);
    let mut key_type = 0i32;
    let mut ec_raw: Option<&[u8]> = None;
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (1, 0) => key_type = r.read_varint()? as i32,
            (2, 2) => ec_raw = Some(r.read_bytes()?),
            _ => r.skip_field(wt)?,
        }
    }
    if key_type != PUBLIC_KEY_EC_P256 {
        return Err(format!("Unsupported GenericPublicKey type {key_type}"));
    }
    let ec = ec_raw.ok_or_else(|| "Missing ec_p256_public_key".to_string())?;
    let mut er = ProtoReader::new(ec);
    let mut x = Vec::new();
    let mut y = Vec::new();
    while let Some((f, wt)) = er.next_field()? {
        match (f, wt) {
            (1, 2) => x = er.read_bytes()?.to_vec(),
            (2, 2) => y = er.read_bytes()?.to_vec(),
            _ => er.skip_field(wt)?,
        }
    }
    Ok((x, y))
}

pub fn encode_ukey2_message(msg_type: i32, msg_data: &[u8]) -> Vec<u8> {
    let mut w = ProtoWriter::new();
    w.write_i32(1, msg_type);
    w.write_bytes(2, msg_data);
    w.finish()
}

pub fn decode_ukey2_message(data: &[u8]) -> Result<(i32, Vec<u8>), String> {
    let mut r = ProtoReader::new(data);
    let mut msg_type = 0i32;
    let mut msg_data = Vec::new();
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (1, 0) => msg_type = r.read_varint()? as i32,
            (2, 2) => msg_data = r.read_bytes()?.to_vec(),
            _ => r.skip_field(wt)?,
        }
    }
    Ok((msg_type, msg_data))
}

pub fn encode_ukey2_client_init(random32: &[u8], commitment_sha512: &[u8]) -> Vec<u8> {
    let mut cc = ProtoWriter::new();
    cc.write_i32(1, UKEY2_CIPHER_P256_SHA512);
    cc.write_bytes(2, commitment_sha512);

    let mut ci = ProtoWriter::new();
    ci.write_i32(1, 1);
    ci.write_bytes(2, random32);
    ci.write_bytes(3, &cc.finish());
    ci.write_str(4, "AES_256_CBC-HMAC_SHA256");

    encode_ukey2_message(UKEY2_CLIENT_INIT, &ci.finish())
}

pub fn decode_ukey2_client_init(data: &[u8]) -> Result<(Vec<u8>, String), String> {
    let mut r = ProtoReader::new(data);
    let mut version = 0i32;
    let mut random_len = 0usize;
    let mut p256_commitment: Option<Vec<u8>> = None;
    let mut next_proto = String::new();

    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (1, 0) => version = r.read_varint()? as i32,
            (2, 2) => random_len = r.read_bytes()?.len(),
            (3, 2) => {
                let cc_raw = r.read_bytes()?;
                let mut cr = ProtoReader::new(cc_raw);
                let mut cipher = 0i32;
                let mut comm = Vec::new();
                while let Some((cf, cwt)) = cr.next_field()? {
                    match (cf, cwt) {
                        (1, 0) => cipher = cr.read_varint()? as i32,
                        (2, 2) => comm = cr.read_bytes()?.to_vec(),
                        _ => cr.skip_field(cwt)?,
                    }
                }
                if cipher == UKEY2_CIPHER_P256_SHA512 {
                    p256_commitment = Some(comm);
                }
            }
            (4, 2) => next_proto = String::from_utf8_lossy(r.read_bytes()?).into_owned(),
            _ => r.skip_field(wt)?,
        }
    }
    if version != 1 {
        return Err(format!("Unsupported UKEY2 version {version}"));
    }
    if random_len != 32 {
        return Err(format!("Invalid UKEY2 random length {random_len}"));
    }
    let commitment = p256_commitment.ok_or_else(|| "No P256_SHA512 commitment".to_string())?;
    Ok((commitment, next_proto))
}

pub fn encode_ukey2_server_init(random32: &[u8], gpk_bytes: &[u8]) -> Vec<u8> {
    let mut si = ProtoWriter::new();
    si.write_i32(1, 1);
    si.write_bytes(2, random32);
    si.write_i32(3, UKEY2_CIPHER_P256_SHA512);
    si.write_bytes(4, gpk_bytes);
    encode_ukey2_message(UKEY2_SERVER_INIT, &si.finish())
}

pub fn decode_ukey2_server_init(data: &[u8]) -> Result<Vec<u8>, String> {
    let mut r = ProtoReader::new(data);
    let mut version = 0i32;
    let mut random_len = 0usize;
    let mut cipher = 0i32;
    let mut pub_key = Vec::new();
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (1, 0) => version = r.read_varint()? as i32,
            (2, 2) => random_len = r.read_bytes()?.len(),
            (3, 0) => cipher = r.read_varint()? as i32,
            (4, 2) => pub_key = r.read_bytes()?.to_vec(),
            _ => r.skip_field(wt)?,
        }
    }
    if version != 1 || random_len != 32 || cipher != UKEY2_CIPHER_P256_SHA512 {
        return Err("Invalid Ukey2ServerInit parameters".to_string());
    }
    Ok(pub_key)
}

pub fn encode_ukey2_client_finished(gpk_bytes: &[u8]) -> Vec<u8> {
    let mut cf = ProtoWriter::new();
    cf.write_bytes(1, gpk_bytes);
    encode_ukey2_message(UKEY2_CLIENT_FINISH, &cf.finish())
}

pub fn decode_ukey2_client_finished(data: &[u8]) -> Result<Vec<u8>, String> {
    let mut r = ProtoReader::new(data);
    let mut pub_key = Vec::new();
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (1, 2) => pub_key = r.read_bytes()?.to_vec(),
            _ => r.skip_field(wt)?,
        }
    }
    if pub_key.is_empty() {
        return Err("Missing public_key in Ukey2ClientFinished".to_string());
    }
    Ok(pub_key)
}

pub fn encode_ukey2_alert(alert_type: i32) -> Vec<u8> {
    let mut al = ProtoWriter::new();
    al.write_i32(1, alert_type);
    encode_ukey2_message(UKEY2_ALERT, &al.finish())
}

// ============================================================================
// SecureMessage & DeviceToDeviceMessage
// ============================================================================
pub fn encode_d2d_message(seq: i32, payload: &[u8]) -> Vec<u8> {
    let mut w = ProtoWriter::new();
    w.write_bytes(1, payload);
    w.write_i32(2, seq);
    w.finish()
}

pub fn decode_d2d_message(data: &[u8]) -> Result<(i32, Vec<u8>), String> {
    let mut r = ProtoReader::new(data);
    let mut seq = 0i32;
    let mut msg = Vec::new();
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (1, 2) => msg = r.read_bytes()?.to_vec(),
            (2, 0) => seq = r.read_varint()? as i32,
            _ => r.skip_field(wt)?,
        }
    }
    Ok((seq, msg))
}

pub fn encode_header_and_body(iv16: &[u8; 16], ciphertext: &[u8]) -> Vec<u8> {
    let mut gcm = ProtoWriter::new();
    gcm.write_i32(1, GCM_TYPE_D2D_MSG);
    gcm.write_i32(2, 1);

    let mut hdr = ProtoWriter::new();
    hdr.write_i32(1, SIG_HMAC_SHA256);
    hdr.write_i32(2, ENC_AES_256_CBC);
    hdr.write_bytes(5, iv16);
    hdr.write_bytes(6, &gcm.finish());

    let mut hb = ProtoWriter::new();
    hb.write_bytes(1, &hdr.finish());
    hb.write_bytes(2, ciphertext);
    hb.finish()
}

pub fn encode_secure_message(header_and_body: &[u8], signature: &[u8]) -> Vec<u8> {
    let mut sm = ProtoWriter::new();
    sm.write_bytes(1, header_and_body);
    sm.write_bytes(2, signature);
    sm.finish()
}

pub fn decode_secure_message(data: &[u8]) -> Result<(Vec<u8>, Vec<u8>), String> {
    let mut r = ProtoReader::new(data);
    let mut hb = Vec::new();
    let mut sig = Vec::new();
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (1, 2) => hb = r.read_bytes()?.to_vec(),
            (2, 2) => sig = r.read_bytes()?.to_vec(),
            _ => r.skip_field(wt)?,
        }
    }
    if hb.is_empty() || sig.is_empty() {
        return Err("Missing SecureMessage fields".to_string());
    }
    Ok((hb, sig))
}

pub fn decode_header_and_body(data: &[u8]) -> Result<([u8; 16], Vec<u8>), String> {
    let mut r = ProtoReader::new(data);
    let mut hdr_raw: Option<&[u8]> = None;
    let mut body = Vec::new();
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (1, 2) => hdr_raw = Some(r.read_bytes()?),
            (2, 2) => body = r.read_bytes()?.to_vec(),
            _ => r.skip_field(wt)?,
        }
    }
    let hdr = hdr_raw.ok_or_else(|| "Missing Header in HeaderAndBody".to_string())?;
    let mut hr = ProtoReader::new(hdr);
    let mut iv_vec = Vec::new();
    while let Some((f, wt)) = hr.next_field()? {
        match (f, wt) {
            (5, 2) => iv_vec = hr.read_bytes()?.to_vec(),
            _ => hr.skip_field(wt)?,
        }
    }
    let iv: [u8; 16] = iv_vec
        .try_into()
        .map_err(|_| "Invalid IV length in SecureMessage Header".to_string())?;
    Ok((iv, body))
}

// ============================================================================
// sharing.nearby.Frame
// ============================================================================
#[derive(Debug, Clone)]
pub struct SharingFileMeta {
    pub name: String,
    pub file_type: i32,
    pub payload_id: i64,
    pub size: i64,
    pub mime_type: String,
}

#[derive(Debug, Clone)]
pub struct SharingTextMeta {
    pub title: String,
    pub text_type: i32,
    pub payload_id: i64,
    pub size: i64,
}

#[derive(Debug, Clone)]
pub struct SharingWifiMeta {
    pub ssid: String,
    pub payload_id: i64,
}

#[derive(Debug, Clone)]
#[allow(dead_code)]
pub enum SharingV1 {
    Introduction {
        files: Vec<SharingFileMeta>,
        texts: Vec<SharingTextMeta>,
        wifis: Vec<SharingWifiMeta>,
    },
    Response {
        status: i32,
    },
    PairedKeyEncryption,
    PairedKeyResult {
        status: i32,
    },
    Cancel,
    Other(i32),
}

pub fn decode_sharing_frame(data: &[u8]) -> Result<SharingV1, String> {
    let mut r = ProtoReader::new(data);
    let mut v1_raw: Option<&[u8]> = None;
    while let Some((f, wt)) = r.next_field()? {
        match (f, wt) {
            (2, 2) => v1_raw = Some(r.read_bytes()?),
            _ => r.skip_field(wt)?,
        }
    }
    let v1 = v1_raw.ok_or_else(|| "Missing sharing.nearby.Frame.v1".to_string())?;
    let mut vr = ProtoReader::new(v1);
    let mut ftype = 0i32;
    let mut intro_raw: Option<&[u8]> = None;
    let mut resp_raw: Option<&[u8]> = None;
    let mut pkr_raw: Option<&[u8]> = None;
    while let Some((f, wt)) = vr.next_field()? {
        match (f, wt) {
            (1, 0) => ftype = vr.read_varint()? as i32,
            (2, 2) => intro_raw = Some(vr.read_bytes()?),
            (3, 2) => resp_raw = Some(vr.read_bytes()?),
            (5, 2) => pkr_raw = Some(vr.read_bytes()?),
            _ => vr.skip_field(wt)?,
        }
    }

    match ftype {
        SHARING_INTRODUCTION => {
            let raw = intro_raw.ok_or_else(|| "Missing introduction".to_string())?;
            let mut ir = ProtoReader::new(raw);
            let mut files = Vec::new();
            let mut texts = Vec::new();
            let mut wifis = Vec::new();
            while let Some((f, wt)) = ir.next_field()? {
                match (f, wt) {
                    (1, 2) => {
                        let fm_raw = ir.read_bytes()?;
                        let mut fr = ProtoReader::new(fm_raw);
                        let mut fm = SharingFileMeta {
                            name: String::new(),
                            file_type: 0,
                            payload_id: 0,
                            size: 0,
                            mime_type: "application/octet-stream".to_string(),
                        };
                        while let Some((ff, fwt)) = fr.next_field()? {
                            match (ff, fwt) {
                                (1, 2) => {
                                    fm.name = String::from_utf8_lossy(fr.read_bytes()?).into_owned()
                                }
                                (2, 0) => fm.file_type = fr.read_varint()? as i32,
                                (3, 0) => fm.payload_id = fr.read_varint()? as i64,
                                (4, 0) => fm.size = fr.read_varint()? as i64,
                                (5, 2) => {
                                    fm.mime_type =
                                        String::from_utf8_lossy(fr.read_bytes()?).into_owned()
                                }
                                _ => fr.skip_field(fwt)?,
                            }
                        }
                        files.push(fm);
                    }
                    (2, 2) => {
                        let tm_raw = ir.read_bytes()?;
                        let mut tr = ProtoReader::new(tm_raw);
                        let mut tm = SharingTextMeta {
                            title: String::new(),
                            text_type: 0,
                            payload_id: 0,
                            size: 0,
                        };
                        while let Some((tf, twt)) = tr.next_field()? {
                            match (tf, twt) {
                                (2, 2) => {
                                    tm.title =
                                        String::from_utf8_lossy(tr.read_bytes()?).into_owned()
                                }
                                (3, 0) => tm.text_type = tr.read_varint()? as i32,
                                (4, 0) => tm.payload_id = tr.read_varint()? as i64,
                                (5, 0) => tm.size = tr.read_varint()? as i64,
                                _ => tr.skip_field(twt)?,
                            }
                        }
                        texts.push(tm);
                    }
                    (4, 2) => {
                        let wm_raw = ir.read_bytes()?;
                        let mut wr = ProtoReader::new(wm_raw);
                        let mut wm = SharingWifiMeta {
                            ssid: String::new(),
                            payload_id: 0,
                        };
                        while let Some((wf, wwt)) = wr.next_field()? {
                            match (wf, wwt) {
                                (2, 2) => {
                                    wm.ssid = String::from_utf8_lossy(wr.read_bytes()?).into_owned()
                                }
                                (4, 0) => wm.payload_id = wr.read_varint()? as i64,
                                _ => wr.skip_field(wwt)?,
                            }
                        }
                        wifis.push(wm);
                    }
                    _ => ir.skip_field(wt)?,
                }
            }
            Ok(SharingV1::Introduction {
                files,
                texts,
                wifis,
            })
        }
        SHARING_RESPONSE => {
            let mut status = 0i32;
            if let Some(raw) = resp_raw {
                let mut rr = ProtoReader::new(raw);
                while let Some((f, wt)) = rr.next_field()? {
                    match (f, wt) {
                        (1, 0) => status = rr.read_varint()? as i32,
                        _ => rr.skip_field(wt)?,
                    }
                }
            }
            Ok(SharingV1::Response { status })
        }
        SHARING_PAIRED_KEY_ENCRYPTION => Ok(SharingV1::PairedKeyEncryption),
        SHARING_PAIRED_KEY_RESULT => {
            let mut status = 0i32;
            if let Some(raw) = pkr_raw {
                let mut pr = ProtoReader::new(raw);
                while let Some((f, wt)) = pr.next_field()? {
                    match (f, wt) {
                        (1, 0) => status = pr.read_varint()? as i32,
                        _ => pr.skip_field(wt)?,
                    }
                }
            }
            Ok(SharingV1::PairedKeyResult { status })
        }
        SHARING_CANCEL => Ok(SharingV1::Cancel),
        other => Ok(SharingV1::Other(other)),
    }
}

pub fn encode_sharing_paired_key_encryption(signed_data: &[u8], secret_id_hash: &[u8]) -> Vec<u8> {
    let mut pke = ProtoWriter::new();
    pke.write_bytes(1, signed_data);
    pke.write_bytes(2, secret_id_hash);

    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, SHARING_PAIRED_KEY_ENCRYPTION);
    v1.write_bytes(4, &pke.finish());

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

pub fn encode_sharing_paired_key_result(status: i32) -> Vec<u8> {
    let mut pkr = ProtoWriter::new();
    pkr.write_i32(1, status);

    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, SHARING_PAIRED_KEY_RESULT);
    v1.write_bytes(5, &pkr.finish());

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

pub fn encode_sharing_response(status: i32) -> Vec<u8> {
    let mut cr = ProtoWriter::new();
    cr.write_i32(1, status);

    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, SHARING_RESPONSE);
    v1.write_bytes(3, &cr.finish());

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

pub fn encode_sharing_introduction(
    files: &[SharingFileMeta],
    texts: &[SharingTextMeta],
) -> Vec<u8> {
    let mut intro = ProtoWriter::new();
    for f in files {
        let mut fm = ProtoWriter::new();
        fm.write_str(1, &f.name);
        fm.write_i32(2, f.file_type);
        fm.write_i64(3, f.payload_id);
        fm.write_i64(4, f.size);
        fm.write_str(5, &f.mime_type);
        intro.write_bytes(1, &fm.finish());
    }
    for t in texts {
        let mut tm = ProtoWriter::new();
        tm.write_str(2, &t.title);
        tm.write_i32(3, t.text_type);
        tm.write_i64(4, t.payload_id);
        tm.write_i64(5, t.size);
        intro.write_bytes(2, &tm.finish());
    }

    let mut v1 = ProtoWriter::new();
    v1.write_i32(1, SHARING_INTRODUCTION);
    v1.write_bytes(2, &intro.finish());

    let mut top = ProtoWriter::new();
    top.write_i32(1, 1);
    top.write_bytes(2, &v1.finish());
    top.finish()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn offline_and_sharing_round_trip() {
        let frame = encode_offline_connection_request("AB12", "aurora", &[6, 1, 2, 3]);
        match decode_offline_frame(&frame).unwrap() {
            OfflineV1::ConnectionRequest {
                endpoint_id,
                endpoint_info,
            } => {
                assert_eq!(endpoint_id, "AB12");
                assert_eq!(endpoint_info, vec![6, 1, 2, 3]);
            }
            other => panic!("Unexpected: {other:?}"),
        }

        let intro = encode_sharing_introduction(
            &[SharingFileMeta {
                name: "test.png".to_string(),
                file_type: 1,
                payload_id: 42,
                size: 1234,
                mime_type: "image/png".to_string(),
            }],
            &[],
        );
        match decode_sharing_frame(&intro).unwrap() {
            SharingV1::Introduction { files, .. } => {
                assert_eq!(files.len(), 1);
                assert_eq!(files[0].name, "test.png");
                assert_eq!(files[0].payload_id, 42);
                assert_eq!(files[0].size, 1234);
            }
            other => panic!("Unexpected: {other:?}"),
        }
    }
}
