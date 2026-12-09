//! TP-Link Kasa for the suite's lights ([`nu9ve-lights-v1`] §10). Discovery asks on UDP 9999 (the old
//! protocol, XOR with key 171) and on UDP 20002 (the new one, which says the model and the encryption).
//! Discovery asks from every IPv4 interface, so a machine on two networks finds the devices of both.
//! Devices of the old protocol are read and written over TCP 9999 (plugs, the outlets of a strip and
//! bulbs); the ones that need KLAP are reported, with their model, as read-only.
//!
//! [`nu9ve-lights-v1`]: ../../../contracts/nu9ve-lights-v1.md

use nu9ve_lights::{Capability, Change, Error, Fixture, Protocol, Snapshot, State, Target, Update};
use serde_json::{Map, Value, json};
use std::io::{self, Read, Write};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpStream, UdpSocket};
use std::time::{Duration, Instant};

pub const PORT: u16 = 9999;
pub const NEW_PORT: u16 = 20002;
/// The second port of the new discovery, asked like 20002 (as `python-kasa` does).
pub const NEW_PORT_2: u16 = 20004;
/// The first question of the new discovery: a fixed header of 16 bytes, what `python-kasa` sent before it
/// moved to [`probe_query`]. Some devices still answer only this one, so both are sent.
pub const NEW_QUERY: [u8; 16] = [
    0x02, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46, 0x3c, 0xb5, 0xd3,
];
/// The RSA public key the probe carries. A device answers with it to encrypt what only an AES device
/// needs (`encrypt_info`); discovery reads only the plain fields, so the private key was never kept.
pub const PROBE_KEY: &str = "-----BEGIN PUBLIC KEY-----\nMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEApHtyNF4gh1yfxIxO9Om6\nxUnYkaQe83NWMKGWkbSELc9aR4XYNRZXRb4oMIoR3N76v0kSEbqV2vIhv6fYYV9w\nxTl3U5VqWTELHuqaRqRZzy37rEsqtr3nhSyHYAAIIm0lWTXCwYqCVncu3BArNbS8\noMFV+JAi49BUnnCB6qWTlyvgrXhoykaUC/sHNbo5aYs88+X9rNuPJN0SM+AvHLUI\nKggOM1t/wsZKBNVLX6IuM61GwHTiZKtN9h360MG/hX8xLRYOdTbhbiaQtyAYluhI\nTQIdrfP/9LpX4DcPmhBiwR/CspYxzDUeBS4JyicpD6yVBlXhM6agJuFb+3hx7QAv\ngQIDAQAB\n-----END PUBLIC KEY-----\n";
/// The CRC field's value while the CRC is computed (TDP).
const PROBE_CRC_SEED: u32 = 0x5A6B_7C8D;

/// The probe of the new discovery that `python-kasa` sends today (TDP version 2): a 16-byte header
/// (`version` 2, `msg_type` 0, `op_code` 1, the payload's length, `flags` 17, a zero byte, `serial` and the
/// CRC-32 of the whole message, computed with [`PROBE_CRC_SEED`] in its place), then
/// `{"params":{"rsa_key":"<PEM>"}}`. Newer firmware answers this one and not [`NEW_QUERY`].
pub fn probe_query(serial: u32) -> Vec<u8> {
    let payload = json!({"params": {"rsa_key": PROBE_KEY}}).to_string();
    let size = u16::try_from(payload.len()).unwrap_or(u16::MAX);
    let mut q = Vec::with_capacity(16 + payload.len());
    q.extend_from_slice(&[2, 0, 0, 1]);
    q.extend_from_slice(&size.to_be_bytes());
    q.extend_from_slice(&[17, 0]);
    q.extend_from_slice(&serial.to_be_bytes());
    q.extend_from_slice(&PROBE_CRC_SEED.to_be_bytes());
    q.extend_from_slice(payload.as_bytes());
    let crc = crc32(&q);
    q[12..16].copy_from_slice(&crc.to_be_bytes());
    q
}

/// CRC-32 (IEEE 802.3, reflected, as zlib's `crc32`).
pub fn crc32(bytes: &[u8]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    for b in bytes {
        crc ^= u32::from(*b);
        for _ in 0..8 {
            crc = if crc & 1 == 1 {
                (crc >> 1) ^ 0xEDB8_8320
            } else {
                crc >> 1
            };
        }
    }
    !crc
}

/// A serial for one probe, from the clock: it only has to differ between askings.
fn probe_serial() -> u32 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |d| d.subsec_nanos() ^ (d.as_secs() as u32))
}
pub const SYSINFO: &str = r#"{"system":{"get_sysinfo":{}}}"#;
/// How often devices without events are read again.
pub const POLL: Duration = Duration::from_secs(30);

/// The old protocol's XOR: each byte with the previous ciphertext byte, starting with 171.
pub fn encrypt(plain: &[u8]) -> Vec<u8> {
    let mut key = 171u8;
    plain
        .iter()
        .map(|b| {
            key ^= b;
            key
        })
        .collect()
}

pub fn decrypt(cipher: &[u8]) -> Vec<u8> {
    let mut key = 171u8;
    cipher
        .iter()
        .map(|c| {
            let p = key ^ c;
            key = *c;
            p
        })
        .collect()
}

/// A device that answered the discovery.
#[derive(Clone, Debug, PartialEq)]
pub struct Found {
    /// The suite's native id: the device's `deviceId` (old protocol) or `device_id` (new).
    pub device_id: String,
    pub address: IpAddr,
    pub mac: Option<String>,
    pub model: Option<String>,
    pub firmware: Option<String>,
    pub alias: Option<String>,
    /// `IOT.SMARTPLUGSWITCH`, `IOT.SMARTBULB`…
    pub kind: Option<String>,
    /// `None` for the old protocol; `KLAP` or `AES` when the new discovery says so.
    pub encryption: Option<String>,
    /// The `get_sysinfo` it sent, when it speaks the old protocol.
    pub sysinfo: Option<Value>,
}

impl Found {
    pub fn needs_klap(&self) -> bool {
        self.encryption.as_deref() == Some("KLAP")
    }

    /// Speaks the old protocol, which v1 reads.
    pub fn legacy(&self) -> bool {
        self.sysinfo.is_some() && self.encryption.is_none()
    }
}

fn mac_key(mac: &str) -> String {
    mac.chars()
        .filter(char::is_ascii_hexdigit)
        .collect::<String>()
        .to_ascii_lowercase()
}

fn text(v: &Value) -> Option<String> {
    v.as_str().map(str::to_owned)
}

fn id_ok(id: &str) -> bool {
    (1..=64).contains(&id.len())
        && id
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'.' | b'_' | b'-'))
}

/// The kinds that are fixtures: lights and plugs, never a camera, a hub, a doorbell, a vacuum or a mesh node
/// that answers the same discovery. Kasa with the old protocol: `IOT.SMARTBULB`, `IOT.SMARTPLUGSWITCH` (plugs,
/// strips and dimmers), `IOT.SMARTPLUG` and `IOT.SMARTSTRIP`; with the new one, Kasa and Tapo: `SMART.KASA*` and
/// `SMART.TAPO*` ending in `BULB`, `PLUG`, `SWITCH` or `STRIP`.
pub fn fixture_kind(kind: &str) -> bool {
    match kind {
        "IOT.SMARTBULB" | "IOT.SMARTPLUGSWITCH" | "IOT.SMARTPLUG" | "IOT.SMARTSTRIP" => true,
        _ => kind
            .strip_prefix("SMART.KASA")
            .or_else(|| kind.strip_prefix("SMART.TAPO"))
            .is_some_and(|rest| ["BULB", "PLUG", "SWITCH", "STRIP"].contains(&rest)),
    }
}

/// One datagram of the old discovery (XOR) or the new one (16 bytes of header, then JSON).
pub fn parse_answer(bytes: &[u8], from: IpAddr) -> Option<Found> {
    if let Ok(v) = serde_json::from_slice::<Value>(&decrypt(bytes))
        && let Some(info) = v["system"]["get_sysinfo"].as_object()
    {
        let info = Value::Object(info.clone());
        let id = text(&info["deviceId"]).filter(|i| id_ok(i))?;
        let kind = text(&info["mic_type"]).or_else(|| text(&info["type"]));
        // A kind that says it is not a light or a plug (a camera) is left out; without one it is a fixture.
        if kind.as_deref().is_some_and(|k| !fixture_kind(k)) {
            return None;
        }
        return Some(Found {
            device_id: id,
            address: from,
            mac: text(&info["mac"]).or_else(|| text(&info["mic_mac"])),
            model: text(&info["model"]),
            firmware: text(&info["sw_ver"]),
            alias: text(&info["alias"]),
            kind,
            encryption: None,
            sysinfo: Some(info),
        });
    }
    let v: Value = serde_json::from_slice(bytes.get(16..)?).ok()?;
    let r = &v["result"];
    // Others answer on 20002 and 20004 too (Deco mesh nodes, a C200 camera since the probe): only lights and plugs.
    let kind = text(&r["device_type"]).filter(|k| fixture_kind(k))?;
    let id = text(&r["device_id"]).filter(|i| id_ok(i))?;
    let address = r["ip"]
        .as_str()
        .and_then(|i| i.parse().ok())
        .unwrap_or(from);
    Some(Found {
        device_id: id,
        address,
        mac: text(&r["mac"]),
        model: text(&r["device_model"]),
        firmware: None,
        alias: None,
        kind: Some(kind),
        encryption: text(&r["mgt_encrypt_schm"]["encrypt_type"]),
        sysinfo: None,
    })
}

/// Joins what one device said on each port (by MAC): the new port tells the encryption, the old one the
/// rest. A device that answers the old protocol and also says KLAP keeps the old id.
pub fn merge(answers: Vec<Found>) -> Vec<Found> {
    let mut out: Vec<Found> = Vec::new();
    for a in answers {
        let same = out.iter_mut().find(|o| {
            o.device_id == a.device_id
                || matches!((&o.mac, &a.mac), (Some(x), Some(y)) if mac_key(x) == mac_key(y))
        });
        match same {
            None => out.push(a),
            Some(o) => {
                if a.sysinfo.is_some() {
                    let encryption = o.encryption.take().or(a.encryption.clone());
                    *o = Found { encryption, ..a };
                } else {
                    o.encryption = a.encryption.or(o.encryption.take());
                    o.model = o.model.take().or(a.model);
                    o.kind = o.kind.take().or(a.kind);
                }
            }
        }
    }
    out
}

/// What the agent keeps of a device it found, to list it again after a restart (as `reachable: false` until it
/// answers): everything `Found` has, the `get_sysinfo` included.
pub fn to_saved(found: &Found) -> Value {
    json!({"device_id": found.device_id, "address": found.address.to_string(), "mac": found.mac,
        "model": found.model, "firmware": found.firmware, "alias": found.alias, "kind": found.kind,
        "encryption": found.encryption, "sysinfo": found.sysinfo})
}

/// A device saved with `to_saved`; `None` if its id or address is not valid, or its kind is not a light or a
/// plug (a camera saved by an older agent is forgotten).
pub fn from_saved(v: &Value) -> Option<Found> {
    let kind = text(&v["kind"]);
    if kind.as_deref().is_some_and(|k| !fixture_kind(k)) {
        return None;
    }
    Some(Found {
        device_id: text(&v["device_id"]).filter(|i| id_ok(i))?,
        address: v["address"].as_str()?.parse().ok()?,
        mac: text(&v["mac"]),
        model: text(&v["model"]),
        firmware: text(&v["firmware"]),
        alias: text(&v["alias"]),
        kind,
        encryption: text(&v["encryption"]),
        sysinfo: v["sysinfo"].as_object().map(|o| Value::Object(o.clone())),
    })
}

/// What a discovery found, with the known devices it did not find kept after it: a device that did not answer
/// this time (it is off, or the system refused the local network) stays listed instead of disappearing.
pub fn keep_known(known: Vec<Found>, found: Vec<Found>) -> Vec<Found> {
    let mut out = merge(found);
    for k in known {
        let seen = out.iter().any(|o| {
            o.device_id == k.device_id
                || matches!((&o.mac, &k.mac), (Some(x), Some(y)) if mac_key(x) == mac_key(y))
        });
        if !seen {
            out.push(k);
        }
    }
    out
}

/// Where one socket asks: the local address it is bound to (an interface's, or unspecified) and the
/// targets on each port.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Asking {
    pub local: Ipv4Addr,
    pub old: Vec<SocketAddr>,
    pub new: Vec<SocketAddr>,
}

impl Asking {
    /// From one interface: its own broadcast address and the limited one, on both ports. A socket bound
    /// to the interface's address sends the limited broadcast out of that interface.
    pub fn interface(local: Ipv4Addr, broadcast: Ipv4Addr) -> Asking {
        let mut to = vec![IpAddr::V4(broadcast)];
        if broadcast != Ipv4Addr::BROADCAST {
            to.push(IpAddr::V4(Ipv4Addr::BROADCAST));
        }
        Asking {
            local,
            old: to.iter().map(|a| SocketAddr::new(*a, PORT)).collect(),
            new: [NEW_PORT, NEW_PORT_2]
                .iter()
                .flat_map(|p| to.iter().map(|a| SocketAddr::new(*a, *p)))
                .collect(),
        }
    }
}

/// One socket: asks its targets and listens for `timeout`. Fails only if it could send nothing.
/// When the questions go out again inside one search: some devices (KL125 on Wi-Fi) miss a single one.
pub const RESEND_AFTER: Duration = Duration::from_millis(1500);

/// Sends every question of `asking` once; fails only when none could be sent.
fn send_all(socket: &UdpSocket, asking: &Asking, question: &[u8], probe: &[u8]) -> io::Result<()> {
    let mut sent = 0;
    let mut first_error = None;
    // Each new port gets both questions: older firmware answers the fixed one, newer only the probe.
    let sends = asking
        .old
        .iter()
        .map(|t| (t, question))
        .chain(asking.new.iter().map(|t| (t, &NEW_QUERY[..])))
        .chain(asking.new.iter().map(|t| (t, probe)));
    for (to, what) in sends {
        match socket.send_to(what, to) {
            Ok(_) => sent += 1,
            Err(e) => {
                first_error.get_or_insert(e);
            }
        }
    }
    match first_error {
        Some(e) if sent == 0 => Err(e),
        _ => Ok(()),
    }
}

fn ask(asking: &Asking, timeout: Duration) -> io::Result<Vec<Found>> {
    let socket = UdpSocket::bind((asking.local, 0))?;
    socket.set_broadcast(true)?;
    let question = encrypt(SYSINFO.as_bytes());
    let probe = probe_query(probe_serial());
    send_all(&socket, asking, &question, &probe)?;
    // Asked again once, if the search lasts long enough: a second chance for a device that missed the first.
    let mut resend = (timeout > RESEND_AFTER * 2).then(|| Instant::now() + RESEND_AFTER);
    let deadline = Instant::now() + timeout;
    let mut answers = Vec::new();
    // An answer to the probe can carry `encrypt_info`: room for it.
    let mut buf = [0u8; 8192];
    loop {
        let now = Instant::now();
        if resend.is_some_and(|at| now >= at) {
            resend = None;
            // The first round got through; a failure now loses only the second chance.
            let _ = send_all(&socket, asking, &question, &probe);
        }
        let until = resend.map_or(deadline, |at| at.min(deadline));
        let left = until.saturating_duration_since(Instant::now());
        if left.is_zero() {
            if resend.is_some() {
                continue;
            }
            break;
        }
        socket.set_read_timeout(Some(left))?;
        match socket.recv_from(&mut buf) {
            Ok((n, from)) => answers.extend(parse_answer(&buf[..n], from.ip())),
            Err(e)
                if matches!(
                    e.kind(),
                    io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut
                ) =>
            {
                if resend.is_some() {
                    continue;
                }
                break;
            }
            Err(e) => return Err(e),
        }
    }
    Ok(answers)
}

/// Asks from every socket of `askings` at once and listens for `timeout`; joins what each device said.
/// Fails only when every socket failed (the local network refused, for example), with the first error.
pub fn discover_from(askings: &[Asking], timeout: Duration) -> io::Result<Vec<Found>> {
    let results: Vec<io::Result<Vec<Found>>> = std::thread::scope(|s| {
        let handles: Vec<_> = askings
            .iter()
            .map(|a| s.spawn(move || ask(a, timeout)))
            .collect();
        handles
            .into_iter()
            .map(|h| {
                h.join()
                    .unwrap_or_else(|_| Err(io::Error::other("discovery thread panicked")))
            })
            .collect()
    });
    let mut answers = Vec::new();
    let mut first_error = None;
    let mut any_ok = askings.is_empty();
    for r in results {
        match r {
            Ok(a) => {
                any_ok = true;
                answers.extend(a);
            }
            Err(e) => {
                first_error.get_or_insert(e);
            }
        }
    }
    match (any_ok, first_error) {
        (false, Some(e)) => Err(e),
        _ => Ok(merge(answers)),
    }
}

/// Asks `old` and `new` from one unbound socket (the tests' responders).
pub fn discover(
    old: &[SocketAddr],
    new: &[SocketAddr],
    timeout: Duration,
) -> io::Result<Vec<Found>> {
    discover_from(
        &[Asking {
            local: Ipv4Addr::UNSPECIFIED,
            old: old.to_vec(),
            new: new.to_vec(),
        }],
        timeout,
    )
}

/// The limited broadcast on both ports, from the default interface only. A machine on two networks
/// needs [`Asking::interface`] for each.
pub fn broadcast() -> (Vec<SocketAddr>, Vec<SocketAddr>) {
    let b = IpAddr::V4(Ipv4Addr::BROADCAST);
    (
        vec![SocketAddr::new(b, PORT)],
        vec![SocketAddr::new(b, NEW_PORT), SocketAddr::new(b, NEW_PORT_2)],
    )
}

/// One request over TCP 9999: 4 bytes of length, big-endian, then the XOR.
pub fn request(addr: SocketAddr, body: &str, timeout: Duration) -> io::Result<Value> {
    let mut s = TcpStream::connect_timeout(&addr, timeout)?;
    s.set_read_timeout(Some(timeout))?;
    s.set_write_timeout(Some(timeout))?;
    let cipher = encrypt(body.as_bytes());
    let mut frame = (cipher.len() as u32).to_be_bytes().to_vec();
    frame.extend_from_slice(&cipher);
    s.write_all(&frame)?;
    let mut len = [0u8; 4];
    s.read_exact(&mut len)?;
    let n = u32::from_be_bytes(len) as usize;
    if n > 1 << 20 {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "respuesta demasiado grande",
        ));
    }
    let mut cipher = vec![0; n];
    s.read_exact(&mut cipher)?;
    serde_json::from_slice(&decrypt(&cipher))
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))
}

/// Hue (0–360) and saturation (0–100) at full value, as CIE xy (sRGB primaries, D65).
pub fn hs_to_xy(hue: f64, saturation: f64) -> [f64; 2] {
    let (h, s) = (
        (hue.rem_euclid(360.0)) / 60.0,
        (saturation / 100.0).clamp(0.0, 1.0),
    );
    let c = s;
    let x = c * (1.0 - (h % 2.0 - 1.0).abs());
    let m = 1.0 - c;
    let (r, g, b) = match h as u32 {
        0 => (c, x, 0.0),
        1 => (x, c, 0.0),
        2 => (0.0, c, x),
        3 => (0.0, x, c),
        4 => (x, 0.0, c),
        _ => (c, 0.0, x),
    };
    let lin = |v: f64| {
        let v = v + m;
        if v <= 0.04045 {
            v / 12.92
        } else {
            ((v + 0.055) / 1.055).powf(2.4)
        }
    };
    let (r, g, b) = (lin(r), lin(g), lin(b));
    let big_x = 0.4124 * r + 0.3576 * g + 0.1805 * b;
    let big_y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    let big_z = 0.0193 * r + 0.1192 * g + 0.9505 * b;
    let sum = big_x + big_y + big_z;
    if sum <= 0.0 {
        return [0.3127, 0.3290];
    }
    let round = |v: f64| (v * 10_000.0).round() / 10_000.0;
    [round(big_x / sum), round(big_y / sum)]
}

/// CIE xy as hue (0–359) and saturation (0–100) at full value: the inverse of [`hs_to_xy`], through the
/// sRGB primaries (colors outside sRGB are clipped).
pub fn xy_to_hs(xy: [f64; 2]) -> (u16, u8) {
    let [x, y] = xy;
    if y <= 0.0 {
        return (0, 0);
    }
    let (cx, cy, cz) = (x / y, 1.0, (1.0 - x - y) / y);
    let r = (3.2406 * cx - 1.5372 * cy - 0.4986 * cz).max(0.0);
    let g = (-0.9689 * cx + 1.8758 * cy + 0.0415 * cz).max(0.0);
    let b = (0.0557 * cx - 0.2040 * cy + 1.0570 * cz).max(0.0);
    let max = r.max(g).max(b);
    if max <= 0.0 {
        return (0, 0);
    }
    let gamma = |v: f64| {
        let v = v / max;
        if v <= 0.003_130_8 {
            12.92 * v
        } else {
            1.055 * v.powf(1.0 / 2.4) - 0.055
        }
    };
    let (r, g, b) = (gamma(r), gamma(g), gamma(b));
    let hi = r.max(g).max(b);
    let lo = r.min(g).min(b);
    let delta = hi - lo;
    let saturation = if hi <= 0.0 { 0.0 } else { delta / hi };
    let hue = if delta <= 0.0 {
        0.0
    } else if hi == r {
        60.0 * ((g - b) / delta).rem_euclid(6.0)
    } else if hi == g {
        60.0 * ((b - r) / delta + 2.0)
    } else {
        60.0 * ((r - g) / delta + 4.0)
    };
    (
        (hue.round() as u16) % 360,
        (saturation * 100.0).round().clamp(0.0, 100.0) as u8,
    )
}

/// The color temperatures (kelvin) a bulb model can show, as `python-kasa` lists them.
pub fn kelvin_range(model: Option<&str>) -> (u16, u16) {
    let m = model.unwrap_or("");
    if m.starts_with("KL120") {
        (2700, 6500)
    } else if m.starts_with("KL125") || m.starts_with("KL135") {
        (2500, 6500)
    } else {
        (2500, 9000)
    }
}

/// Why a device cannot be written in v1, if it cannot.
pub fn read_only(found: &Found) -> Option<Error> {
    if found.needs_klap() {
        Some(Error::new(
            "needs_klap",
            "Este Kasa usa KLAP: el agente todavía no sabe escribirlo.",
        ))
    } else if !found.legacy() {
        Some(Error::unsupported(
            "Este Kasa no habla el protocolo antiguo: el agente no sabe escribirlo.",
        ))
    } else {
        None
    }
}

/// The outlets of a strip: the full id of each (the device id and the outlet's, when the device gives
/// only a suffix) and its entry of `children`.
pub fn outlets(found: &Found) -> Vec<(String, Value)> {
    let Some(children) = found
        .sysinfo
        .as_ref()
        .and_then(|i| i["children"].as_array())
    else {
        return Vec::new();
    };
    children
        .iter()
        .filter_map(|c| {
            let child = c["id"].as_str().filter(|i| id_ok(i))?;
            let id = if child.len() <= 2 {
                format!("{}{child}", found.device_id)
            } else {
                child.to_owned()
            };
            Some((id, c.clone()))
        })
        .collect()
}

/// The fixtures of one device: itself, or each outlet of a strip (`children`).
pub fn fixtures(found: &Found) -> Vec<Fixture> {
    let mut extra = Map::new();
    extra.insert("needs_klap".into(), json!(found.needs_klap()));
    if let Some(e) = &found.encryption {
        extra.insert("encryption".into(), json!(e));
    }
    let base = Fixture {
        id: format!("kasa:{}", found.device_id),
        brand: "kasa".into(),
        model: found.model.clone(),
        firmware: found.firmware.clone(),
        name: found
            .alias
            .clone()
            .unwrap_or_else(|| found.model.clone().unwrap_or_default()),
        capabilities: vec![Capability::Switch],
        room: None,
        bridge: None,
        reachable: found.legacy(),
        state: State::default(),
        extra,
        read_only: read_only(found),
    };
    let Some(info) = found.sysinfo.as_ref().filter(|_| found.legacy()) else {
        let mut f = base;
        if found.kind.as_deref().is_some_and(|k| k.contains("BULB")) {
            f.capabilities = vec![Capability::On];
        }
        return vec![f];
    };
    if info["children"].is_array() {
        return outlets(found)
            .into_iter()
            .map(|(id, c)| Fixture {
                id: format!("kasa:{id}"),
                name: c["alias"]
                    .as_str()
                    .map_or_else(|| base.name.clone(), str::to_owned),
                state: State {
                    on: c["state"].as_u64().map(|s| s == 1),
                    ..State::default()
                },
                ..base.clone()
            })
            .collect();
    }
    let mut f = base;
    if let Some(light) = info["light_state"].as_object() {
        let is = |k: &str| info[k].as_u64() == Some(1);
        f.capabilities = vec![Capability::On];
        if is("is_dimmable") {
            f.capabilities.push(Capability::Brightness);
        }
        if is("is_color") {
            f.capabilities.push(Capability::Color);
        }
        if is("is_variable_color_temp") {
            f.capabilities.push(Capability::Temperature);
        }
        let on = light.get("on_off").and_then(Value::as_u64) == Some(1);
        // Off, the values are under dft_on_state.
        let shown = if on {
            Value::Object(light.clone())
        } else {
            light.get("dft_on_state").cloned().unwrap_or(Value::Null)
        };
        let temp = shown["color_temp"].as_u64().filter(|k| *k > 0);
        f.state = State {
            on: Some(on),
            brightness: shown["brightness"].as_f64(),
            mirek: temp.map(|k| (1_000_000.0 / k as f64).round().clamp(153.0, 500.0) as u16),
            xy: if temp.is_none() && is("is_color") {
                shown["hue"]
                    .as_f64()
                    .zip(shown["saturation"].as_f64())
                    .map(|(h, s)| hs_to_xy(h, s))
            } else {
                None
            },
        };
    } else {
        f.state.on = info["relay_state"].as_u64().map(|s| s == 1);
    }
    vec![f]
}

/// The request of the old protocol that makes `native` (the device, or one outlet of a strip) show
/// `state`: `set_relay_state` for a plug, with `context.child_ids` for an outlet, and
/// `transition_light_state` for a bulb. `Err` when the device cannot show any of it.
pub fn command(
    found: &Found,
    native: &str,
    state: &State,
    transition_ms: u32,
) -> Result<Value, Error> {
    if let Some(e) = read_only(found) {
        return Err(e);
    }
    let info = found.sysinfo.as_ref().unwrap_or(&Value::Null);
    if let Some(light) = info["light_state"].as_object() {
        if native != found.device_id {
            return Err(Error::new("not_found", "Ese foco no tiene salidas."));
        }
        let mut ls = Map::new();
        ls.insert("transition_period".into(), json!(transition_ms));
        if state.on == Some(false) {
            ls.insert("on_off".into(), json!(0));
            ls.insert("ignore_default".into(), json!(1));
            return Ok(
                json!({"smartlife.iot.smartbulb.lightingservice": {"transition_light_state": ls}}),
            );
        }
        // Without `on`, it stays as it is: brightness alone does not turn on a light (§3).
        let was_on = light.get("on_off").and_then(Value::as_u64) == Some(1);
        let on = state.on.unwrap_or(was_on);
        ls.insert("on_off".into(), json!(u8::from(on)));
        // Kasa color and temperature writes use ignore_default. Keep the active or saved
        // level explicitly: otherwise a bulb can apply its minimum brightness.
        let brightness = state.brightness.or_else(|| {
            if !on
                || info["is_dimmable"].as_u64() != Some(1)
                || (state.xy.is_none() && state.mirek.is_none())
            {
                return None;
            }
            let reported = if was_on {
                light.get("brightness")
            } else {
                light
                    .get("dft_on_state")
                    .and_then(|saved| saved.get("brightness"))
            };
            Some(
                reported
                    .and_then(Value::as_f64)
                    .filter(|b| *b > 0.0)
                    .unwrap_or(50.0),
            )
        });
        if let Some(b) = brightness {
            ls.insert(
                "brightness".into(),
                json!(b.round().clamp(1.0, 100.0) as u8),
            );
        }
        if let Some(m) = state.mirek {
            let (lo, hi) = kelvin_range(found.model.as_deref());
            let k = (1_000_000.0 / f64::from(m))
                .round()
                .clamp(f64::from(lo), f64::from(hi));
            ls.insert("color_temp".into(), json!(k as u16));
        } else if let Some(xy) = state.xy {
            let (hue, saturation) = xy_to_hs(xy);
            ls.insert("color_temp".into(), json!(0));
            ls.insert("hue".into(), json!(hue));
            ls.insert("saturation".into(), json!(saturation));
        }
        // Turning on with nothing else brings back what it showed last; anything else is exact.
        let only_on = state.brightness.is_none() && state.mirek.is_none() && state.xy.is_none();
        ls.insert("ignore_default".into(), json!(u8::from(!(on && only_on))));
        return Ok(
            json!({"smartlife.iot.smartbulb.lightingservice": {"transition_light_state": ls}}),
        );
    }
    let on = state
        .on
        .ok_or_else(|| Error::unsupported("Un enchufe sólo prende y apaga."))?;
    let relay = json!({"system": {"set_relay_state": {"state": u8::from(on)}}});
    if native == found.device_id && !info["children"].is_array() {
        return Ok(relay);
    }
    if !outlets(found).iter().any(|(id, _)| id == native) {
        return Err(Error::new("not_found", "Esa regleta no tiene esa salida."));
    }
    let mut out = relay;
    out["context"] = json!({"child_ids": [native]});
    Ok(out)
}

/// The first `err_code` that is not 0 in an answer, with its message.
pub fn refusal(answer: &Value) -> Option<(i64, String)> {
    match answer {
        Value::Object(map) => {
            if let Some(code) = map.get("err_code").and_then(Value::as_i64)
                && code != 0
            {
                let msg = map
                    .get("err_msg")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_owned();
                return Some((code, msg));
            }
            map.values().find_map(refusal)
        }
        _ => None,
    }
}

/// The Kasa devices of this network as a protocol. Without events: `updates` reads them every [`POLL`],
/// and after each change [`Protocol::confirm`] reads back the device it went to.
pub struct KasaDevices {
    devices: Vec<Found>,
    port: u16,
    timeout: Duration,
    last: Vec<Fixture>,
    next_read: Instant,
    pub poll: Duration,
}

impl KasaDevices {
    /// `port` is 9999 except in tests.
    pub fn new(devices: Vec<Found>, port: u16) -> Self {
        Self {
            devices,
            port,
            timeout: Duration::from_secs(2),
            last: Vec::new(),
            next_read: Instant::now() + POLL,
            poll: POLL,
        }
    }

    pub fn devices(&self) -> &[Found] {
        &self.devices
    }

    /// The device of a fixture id (`kasa:<native>`): itself or the strip one of whose outlets it is.
    fn locate(&self, fixture: &str) -> Option<(usize, String)> {
        let native = fixture.strip_prefix("kasa:")?;
        self.devices
            .iter()
            .position(|d| d.device_id == native || outlets(d).iter().any(|(id, _)| id == native))
            .map(|i| (i, native.to_owned()))
    }

    /// Reads one device again: its fixtures as they are, unreachable when it does not answer.
    fn read_one(&mut self, i: usize) -> Vec<Fixture> {
        let (port, timeout) = (self.port, self.timeout);
        let d = &mut self.devices[i];
        if !d.legacy() {
            return fixtures(d);
        }
        match request(SocketAddr::new(d.address, port), SYSINFO, timeout) {
            Ok(v) if v["system"]["get_sysinfo"].is_object() => {
                d.sysinfo = Some(v["system"]["get_sysinfo"].clone());
                fixtures(d)
            }
            _ => fixtures(d)
                .into_iter()
                .map(|mut f| {
                    f.reachable = false;
                    f
                })
                .collect(),
        }
    }

    fn read_all(&mut self) -> Vec<Fixture> {
        let mut out = Vec::new();
        for i in 0..self.devices.len() {
            out.extend(self.read_one(i));
        }
        self.next_read = Instant::now() + self.poll;
        out
    }
}

impl Protocol for KasaDevices {
    fn name(&self) -> &str {
        "kasa"
    }

    fn snapshot(&mut self) -> Result<Snapshot, Error> {
        self.last = self.read_all();
        Ok(Snapshot {
            fixtures: self.last.clone(),
            ..Snapshot::default()
        })
    }

    fn poll_at(&self) -> Option<Instant> {
        Some(self.next_read)
    }

    fn apply(&mut self, change: &Change) -> Result<(), Error> {
        let Target::Fixture(fixture) = &change.target else {
            return Err(Error::unsupported("Los Kasa no tienen grupos propios."));
        };
        let (i, native) = self
            .locate(fixture)
            .ok_or_else(|| Error::new("not_found", "No hay ese Kasa."))?;
        let d = &self.devices[i];
        let body = command(d, &native, &change.state, change.transition_ms)?;
        let answer = request(
            SocketAddr::new(d.address, self.port),
            &body.to_string(),
            self.timeout,
        )
        .map_err(|e| Error::unreachable(format!("El Kasa no contesta: {e}")))?;
        if let Some((code, msg)) = refusal(&answer) {
            return Err(Error::new(
                "rejected",
                format!("El Kasa rechazó el cambio (err_code {code}): {msg}"),
            ));
        }
        Ok(())
    }

    fn confirm(&mut self, target: &Target) -> Result<Vec<Update>, Error> {
        let Some((i, _)) = self.locate(target.id()) else {
            return Ok(Vec::new());
        };
        let now = self.read_one(i);
        let mut out = Vec::new();
        for f in now {
            out.push(Update::State {
                fixture: f.id.clone(),
                state: f.state.clone(),
                reachable: Some(f.reachable),
            });
            match self.last.iter_mut().find(|l| l.id == f.id) {
                Some(l) => *l = f,
                None => self.last.push(f),
            }
        }
        Ok(out)
    }

    fn updates(&mut self, wait: Duration) -> Result<Vec<Update>, Error> {
        let left = self.next_read.saturating_duration_since(Instant::now());
        if left > wait {
            std::thread::sleep(wait);
            return Ok(Vec::new());
        }
        std::thread::sleep(left);
        let now = self.read_all();
        let mut out = Vec::new();
        for f in &now {
            let before = self.last.iter().find(|l| l.id == f.id);
            let state_changed = before.is_none_or(|b| b.state != f.state);
            let reach_changed = before.is_none_or(|b| b.reachable != f.reachable);
            if state_changed || reach_changed {
                out.push(Update::State {
                    fixture: f.id.clone(),
                    state: f.state.clone(),
                    reachable: reach_changed.then_some(f.reachable),
                });
            }
        }
        self.last = now;
        Ok(out)
    }

    fn interval(&self, _: &nu9ve_lights::Target) -> Duration {
        Duration::from_millis(200)
    }
}
