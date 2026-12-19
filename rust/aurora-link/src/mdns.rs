use std::collections::HashMap;
use std::io::{BufRead, BufReader};
use std::net::{Ipv4Addr, UdpSocket};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use crate::util::{
    base64url_decode_nopad, base64url_encode_nopad, csprng_bytes, local_ipv4s, which,
};

pub const QS_MDNS_TYPE: &str = "_FC9F5ED42C8A._tcp";
pub const AUDIO_MDNS_TYPE: &str = "_aurora-audio._tcp";

#[derive(Debug, Clone)]
pub struct DiscoveredPeer {
    pub id: String,
    pub name: String,
    pub device_type: u8, // 0=unknown, 1=phone, 2=tablet, 3=laptop
    pub ip: String,
    pub port: u16,
    pub last_seen_unix: u64,
}

pub struct Advertiser {
    child: Option<Child>,
}

impl Advertiser {
    pub fn new() -> Self {
        Self { child: None }
    }

    pub fn publish(&mut self, name: &str, service_type: &str, port: u16, txt: &[String]) {
        self.stop();
        let Some(bin) = which("avahi-publish") else {
            return;
        };
        let mut cmd = Command::new(bin);
        cmd.arg("-s")
            .arg(name)
            .arg(service_type)
            .arg(port.to_string());
        for t in txt {
            cmd.arg(t);
        }
        cmd.stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        if let Ok(child) = cmd.spawn() {
            self.child = Some(child);
        }
    }

    pub fn stop(&mut self) {
        if let Some(mut c) = self.child.take() {
            let _ = c.kill();
            let _ = c.wait();
        }
    }
}

impl Drop for Advertiser {
    fn drop(&mut self) {
        self.stop();
    }
}

pub fn gen_qs_service_name(endpoint_id: [u8; 4]) -> String {
    let raw = [
        0x23,
        endpoint_id[0],
        endpoint_id[1],
        endpoint_id[2],
        endpoint_id[3],
        0xFC,
        0x9F,
        0x5E,
        0x00,
        0x00,
    ];
    base64url_encode_nopad(&raw)
}

pub fn gen_qs_endpoint_info(device_type: u8, name: &str) -> Vec<u8> {
    let mut out = Vec::with_capacity(18 + name.len());
    out.push((device_type & 0x07) << 1);
    out.extend_from_slice(&csprng_bytes(16));
    let bytes = name.as_bytes();
    let len = bytes.len().min(255);
    out.push(len as u8);
    out.extend_from_slice(&bytes[..len]);
    out
}

pub fn parse_qs_endpoint_info(raw: &[u8], fallback_host: &str) -> (u8, String) {
    if raw.is_empty() {
        return (1, clean_host(fallback_host));
    }
    let dev_type = (raw[0] >> 1) & 0x07;
    if raw.len() >= 18 {
        let name_len = raw[17] as usize;
        if name_len > 0 && 18 + name_len <= raw.len() {
            if let Ok(s) = std::str::from_utf8(&raw[18..18 + name_len]) {
                let t = s.trim();
                if !t.is_empty() {
                    return (dev_type, t.to_string());
                }
            }
        }
    }
    // Truncated 17-byte Samsung One UI endpoint_info fallback
    (dev_type, clean_host(fallback_host))
}

fn clean_host(h: &str) -> String {
    let s = h.trim().trim_end_matches(".local").trim_end_matches('.');
    if s.is_empty() {
        "Android Device".to_string()
    } else {
        s.to_string()
    }
}

pub fn unescape_avahi(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'\\' && i + 3 < bytes.len() {
            let d0 = bytes[i + 1];
            let d1 = bytes[i + 2];
            let d2 = bytes[i + 3];
            if d0.is_ascii_digit() && d1.is_ascii_digit() && d2.is_ascii_digit() {
                let val = (d0 - b'0') as u16 * 100 + (d1 - b'0') as u16 * 10 + (d2 - b'0') as u16;
                if val <= 255 {
                    out.push(val as u8);
                    i += 4;
                    continue;
                }
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// Scans Quick Share peers on the local network using `avahi-browse -r -p -k -t`
/// with pure-Rust UDP multicast fallback if Avahi is unavailable.
pub fn scan_quickshare_peers(
    own_endpoint_id: [u8; 4],
    now_unix: u64,
) -> Result<Vec<DiscoveredPeer>, String> {
    let own_ips = local_ipv4s();
    let own_service = gen_qs_service_name(own_endpoint_id);

    if let Some(bin) = which("avahi-browse") {
        let mut peers: HashMap<String, DiscoveredPeer> = HashMap::new();
        let out = Command::new(bin)
            .args(["-r", "-p", "-k", "-t", QS_MDNS_TYPE])
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output()
            .map_err(|e| format!("Failed running avahi-browse: {e}"))?;
        let text = String::from_utf8_lossy(&out.stdout);
        for line in text.lines() {
            if !line.starts_with("=;") {
                continue;
            }
            let cols: Vec<&str> = line.split(';').collect();
            if cols.len() < 10 {
                continue;
            }
            let proto = cols[2];
            if proto != "IPv4" {
                continue;
            }
            let instance = unescape_avahi(cols[3]);
            if instance == own_service {
                continue;
            }
            let host = unescape_avahi(cols[6]);
            let ip_str = cols[7].trim();
            let Ok(ip) = ip_str.parse::<Ipv4Addr>() else {
                continue;
            };
            if own_ips.contains(&ip) || ip.is_loopback() {
                continue;
            }
            let Ok(port) = cols[8].trim().parse::<u16>() else {
                continue;
            };
            if port == 0 {
                continue;
            }
            let txt_raw = cols[9..].join(";");
            let mut dev_type = 1u8;
            let mut dev_name = clean_host(&host);
            for tok in split_avahi_txt(&txt_raw) {
                if let Some(val) = tok.strip_prefix("n=") {
                    if let Ok(decoded) = base64url_decode_nopad(val) {
                        let (dt, dn) = parse_qs_endpoint_info(&decoded, &host);
                        dev_type = dt;
                        dev_name = dn;
                    }
                }
            }
            peers.insert(
                instance.clone(),
                DiscoveredPeer {
                    id: instance,
                    name: dev_name,
                    device_type: dev_type,
                    ip: ip_str.to_string(),
                    port,
                    last_seen_unix: now_unix,
                },
            );
        }
        return Ok(peers.into_values().collect());
    }

    // Pure-Rust mDNS PTR query fallback (224.0.0.251:5353)
    udp_mdns_scan_quickshare(&own_ips, &own_service, now_unix)
}

fn split_avahi_txt(raw: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut in_quotes = false;
    for ch in raw.chars() {
        match ch {
            '"' => {
                if in_quotes {
                    if !cur.is_empty() {
                        out.push(std::mem::take(&mut cur));
                    }
                    in_quotes = false;
                } else {
                    in_quotes = true;
                }
            }
            ' ' | '\t' if !in_quotes => {
                if !cur.is_empty() {
                    out.push(std::mem::take(&mut cur));
                }
            }
            _ => cur.push(ch),
        }
    }
    if !cur.is_empty() {
        out.push(cur);
    }
    out
}

fn encode_dns_name(name: &str) -> Vec<u8> {
    let mut out = Vec::new();
    for label in name.trim_end_matches('.').split('.') {
        if !label.is_empty() && label.len() < 64 {
            out.push(label.len() as u8);
            out.extend_from_slice(label.as_bytes());
        }
    }
    out.push(0);
    out
}

fn read_dns_name(pkt: &[u8], mut offset: usize) -> Result<(String, usize), String> {
    let mut labels = Vec::new();
    let mut jumped = false;
    let mut end_offset = 0;
    let mut hops = 0;
    while offset < pkt.len() {
        let len = pkt[offset];
        if len == 0 {
            if !jumped {
                end_offset = offset + 1;
            }
            return Ok((labels.join("."), end_offset));
        }
        if (len & 0xc0) == 0xc0 {
            if offset + 1 >= pkt.len() {
                return Err("Truncated DNS pointer".to_string());
            }
            let ptr = (((len & 0x3f) as usize) << 8) | (pkt[offset + 1] as usize);
            if !jumped {
                end_offset = offset + 2;
            }
            jumped = true;
            offset = ptr;
            hops += 1;
            if hops > 16 {
                return Err("DNS pointer loop".to_string());
            }
            continue;
        }
        let l = len as usize;
        if offset + 1 + l > pkt.len() {
            return Err("Truncated DNS label".to_string());
        }
        labels.push(String::from_utf8_lossy(&pkt[offset + 1..offset + 1 + l]).into_owned());
        offset += 1 + l;
    }
    Err("Unterminated DNS name".to_string())
}

fn udp_mdns_scan_quickshare(
    own_ips: &[Ipv4Addr],
    own_service: &str,
    now_unix: u64,
) -> Result<Vec<DiscoveredPeer>, String> {
    let sock = UdpSocket::bind("0.0.0.0:0").map_err(|e| format!("UDP bind failed: {e}"))?;
    let _ = sock.set_read_timeout(Some(Duration::from_millis(350)));
    let _ = sock.join_multicast_v4(&Ipv4Addr::new(224, 0, 0, 251), &Ipv4Addr::UNSPECIFIED);

    let mut q = vec![
        0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ];
    q.extend_from_slice(&encode_dns_name("_FC9F5ED42C8A._tcp.local."));
    q.extend_from_slice(&[0x00, 0x0c, 0x00, 0x01]); // PTR, IN
    let _ = sock.send_to(&q, "224.0.0.251:5353");

    let mut srvs: HashMap<String, (u16, String)> = HashMap::new();
    let mut txts: HashMap<String, Vec<u8>> = HashMap::new();
    let mut hosts: HashMap<String, Ipv4Addr> = HashMap::new();
    let mut buf = [0u8; 4096];
    let deadline = Instant::now() + Duration::from_millis(1200);
    while Instant::now() < deadline {
        let Ok((n, _)) = sock.recv_from(&mut buf) else {
            continue;
        };
        let pkt = &buf[..n];
        if pkt.len() < 12 {
            continue;
        }
        let qd = u16::from_be_bytes([pkt[4], pkt[5]]) as usize;
        let an = u16::from_be_bytes([pkt[6], pkt[7]]) as usize;
        let ns = u16::from_be_bytes([pkt[8], pkt[9]]) as usize;
        let ar = u16::from_be_bytes([pkt[10], pkt[11]]) as usize;
        let mut pos = 12usize;
        for _ in 0..qd {
            let Ok((_, next)) = read_dns_name(pkt, pos) else {
                pos = pkt.len();
                break;
            };
            pos = (next + 4).min(pkt.len());
        }
        for _ in 0..(an + ns + ar) {
            let Ok((rname, next)) = read_dns_name(pkt, pos) else {
                break;
            };
            if next + 10 > pkt.len() {
                break;
            }
            let rtype = u16::from_be_bytes([pkt[next], pkt[next + 1]]);
            let rdlen = u16::from_be_bytes([pkt[next + 8], pkt[next + 9]]) as usize;
            let rdata_start = next + 10;
            if rdata_start + rdlen > pkt.len() {
                break;
            }
            let rdata = &pkt[rdata_start..rdata_start + rdlen];
            pos = rdata_start + rdlen;
            match rtype {
                1 if rdlen == 4 => {
                    hosts.insert(
                        rname.to_ascii_lowercase(),
                        Ipv4Addr::new(rdata[0], rdata[1], rdata[2], rdata[3]),
                    );
                }
                33 if rdlen >= 6 => {
                    let port = u16::from_be_bytes([rdata[4], rdata[5]]);
                    if let Ok((target, _)) = read_dns_name(pkt, rdata_start + 6) {
                        srvs.insert(rname, (port, target));
                    }
                }
                16 => {
                    let mut tp = 0;
                    while tp < rdata.len() {
                        let tl = rdata[tp] as usize;
                        tp += 1;
                        if tp + tl > rdata.len() {
                            break;
                        }
                        if let Ok(kv) = std::str::from_utf8(&rdata[tp..tp + tl]) {
                            if let Some(val) = kv.strip_prefix("n=") {
                                if let Ok(dec) = base64url_decode_nopad(val) {
                                    txts.insert(rname.clone(), dec);
                                }
                            }
                        }
                        tp += tl;
                    }
                }
                _ => {}
            }
        }
    }

    let mut out = Vec::new();
    for (svc_full, (port, target)) in srvs {
        let instance = svc_full
            .split("._FC9F5ED42C8A")
            .next()
            .unwrap_or(&svc_full)
            .to_string();
        if instance == own_service || port == 0 {
            continue;
        }
        let Some(ip) = hosts.get(&target.to_ascii_lowercase()).copied() else {
            continue;
        };
        if own_ips.contains(&ip) || ip.is_loopback() {
            continue;
        }
        let (dt, dn) = txts
            .get(&svc_full)
            .map(|raw| parse_qs_endpoint_info(raw, &target))
            .unwrap_or_else(|| (1, clean_host(&target)));
        out.push(DiscoveredPeer {
            id: instance,
            name: dn,
            device_type: dt,
            ip: ip.to_string(),
            port,
            last_seen_unix: now_unix,
        });
    }
    Ok(out)
}

/// Keeps a background `avahi-browse` watcher when available, updating shared peer map.
pub fn run_avahi_peer_watcher<F>(own_endpoint_id: [u8; 4], mut on_peers: F)
where
    F: FnMut(Vec<DiscoveredPeer>),
{
    let Some(bin) = which("avahi-browse") else {
        return;
    };
    let own_service = gen_qs_service_name(own_endpoint_id);
    loop {
        let Ok(mut child) = Command::new(&bin)
            .args(["-r", "-p", "-k", QS_MDNS_TYPE])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
        else {
            std::thread::sleep(Duration::from_secs(5));
            continue;
        };
        if let Some(stdout) = child.stdout.take() {
            let reader = BufReader::new(stdout);
            let mut map: HashMap<String, DiscoveredPeer> = HashMap::new();
            for line in reader.lines().map_while(Result::ok) {
                if line.starts_with("-;") {
                    let cols: Vec<&str> = line.split(';').collect();
                    if cols.len() >= 4 {
                        let instance = unescape_avahi(cols[3]);
                        if map.remove(&instance).is_some() {
                            on_peers(map.values().cloned().collect());
                        }
                    }
                    continue;
                }
                if !line.starts_with("=;") {
                    continue;
                }
                let cols: Vec<&str> = line.split(';').collect();
                if cols.len() < 10 || cols[2] != "IPv4" {
                    continue;
                }
                let instance = unescape_avahi(cols[3]);
                if instance == own_service {
                    continue;
                }
                let host = unescape_avahi(cols[6]);
                let ip_str = cols[7].trim();
                let Ok(ip) = ip_str.parse::<Ipv4Addr>() else {
                    continue;
                };
                if local_ipv4s().contains(&ip) || ip.is_loopback() {
                    continue;
                }
                let Ok(port) = cols[8].trim().parse::<u16>() else {
                    continue;
                };
                if port == 0 {
                    continue;
                }
                let txt_raw = cols[9..].join(";");
                let mut dev_type = 1u8;
                let mut dev_name = clean_host(&host);
                for tok in split_avahi_txt(&txt_raw) {
                    if let Some(val) = tok.strip_prefix("n=") {
                        if let Ok(decoded) = base64url_decode_nopad(val) {
                            let (dt, dn) = parse_qs_endpoint_info(&decoded, &host);
                            dev_type = dt;
                            dev_name = dn;
                        }
                    }
                }
                map.insert(
                    instance.clone(),
                    DiscoveredPeer {
                        id: instance,
                        name: dev_name,
                        device_type: dev_type,
                        ip: ip_str.to_string(),
                        port,
                        last_seen_unix: crate::util::now_unix_secs(),
                    },
                );
                on_peers(map.values().cloned().collect());
            }
        }
        let _ = child.wait();
        std::thread::sleep(Duration::from_secs(3));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn endpoint_info_gen_and_parse_handles_full_and_samsung_truncated() {
        let ep = gen_qs_endpoint_info(3, "Aurora-PC");
        let (dt, name) = parse_qs_endpoint_info(&ep, "fallback.local");
        assert_eq!(dt, 3);
        assert_eq!(name, "Aurora-PC");

        // 17-byte truncated payload (1 header + 16 random bytes)
        let mut trunc = vec![1u8 << 1];
        trunc.extend_from_slice(&[0u8; 16]);
        let (dt2, name2) = parse_qs_endpoint_info(&trunc, "Galaxy-S24.local");
        assert_eq!(dt2, 1);
        assert_eq!(name2, "Galaxy-S24");
    }

    #[test]
    fn qs_service_name_format() {
        let name = gen_qs_service_name(*b"AB12");
        let dec = base64url_decode_nopad(&name).unwrap();
        assert_eq!(dec.len(), 10);
        assert_eq!(dec[0], 0x23);
        assert_eq!(&dec[1..5], b"AB12");
        assert_eq!(&dec[5..8], &[0xFC, 0x9F, 0x5E]);
    }
}
