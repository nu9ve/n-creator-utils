//! TP-Link Kasa for the suite's lights ([`nu9ve-lights-v1`] §10). Discovery asks on UDP 9999 (the old
//! protocol, XOR with key 171) and on UDP 20002 (the new one, which says the model and the encryption).
//! Devices of the old protocol are read over TCP 9999; the ones that need KLAP are reported, with their
//! model, and not spoken to in v1.
//!
//! [`nu9ve-lights-v1`]: ../../../contracts/nu9ve-lights-v1.md

use nu9ve_lights::{Capability, Change, Error, Fixture, Protocol, Snapshot, State, Update};
use serde_json::{Map, Value, json};
use std::io::{self, Read, Write};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpStream, UdpSocket};
use std::time::{Duration, Instant};

pub const PORT: u16 = 9999;
pub const NEW_PORT: u16 = 20002;
/// The question of the new discovery: a fixed header of 16 bytes (as `python-kasa` sends it; to confirm
/// with the person's devices).
pub const NEW_QUERY: [u8; 16] = [
    0x02, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46, 0x3c, 0xb5, 0xd3,
];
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

/// One datagram of the old discovery (XOR) or the new one (16 bytes of header, then JSON).
pub fn parse_answer(bytes: &[u8], from: IpAddr) -> Option<Found> {
    if let Ok(v) = serde_json::from_slice::<Value>(&decrypt(bytes))
        && let Some(info) = v["system"]["get_sysinfo"].as_object()
    {
        let info = Value::Object(info.clone());
        let id = text(&info["deviceId"]).filter(|i| id_ok(i))?;
        return Some(Found {
            device_id: id,
            address: from,
            mac: text(&info["mac"]).or_else(|| text(&info["mic_mac"])),
            model: text(&info["model"]),
            firmware: text(&info["sw_ver"]),
            alias: text(&info["alias"]),
            kind: text(&info["mic_type"]).or_else(|| text(&info["type"])),
            encryption: None,
            sysinfo: Some(info),
        });
    }
    let v: Value = serde_json::from_slice(bytes.get(16..)?).ok()?;
    let r = &v["result"];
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
        kind: text(&r["device_type"]),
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

/// Asks on both ports and listens for `timeout`. The defaults are the broadcast address on 9999 and on
/// 20002; the tests give their own responders.
pub fn discover(
    old: &[SocketAddr],
    new: &[SocketAddr],
    timeout: Duration,
) -> io::Result<Vec<Found>> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0))?;
    socket.set_broadcast(true)?;
    let question = encrypt(SYSINFO.as_bytes());
    for t in old {
        socket.send_to(&question, t)?;
    }
    for t in new {
        socket.send_to(&NEW_QUERY, t)?;
    }
    let deadline = Instant::now() + timeout;
    let mut answers = Vec::new();
    let mut buf = [0u8; 4096];
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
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
                break;
            }
            Err(e) => return Err(e),
        }
    }
    Ok(merge(answers))
}

pub fn broadcast() -> (Vec<SocketAddr>, Vec<SocketAddr>) {
    let b = IpAddr::V4(Ipv4Addr::BROADCAST);
    (
        vec![SocketAddr::new(b, PORT)],
        vec![SocketAddr::new(b, NEW_PORT)],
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
    };
    let Some(info) = found.sysinfo.as_ref().filter(|_| found.legacy()) else {
        let mut f = base;
        if found.kind.as_deref().is_some_and(|k| k.contains("BULB")) {
            f.capabilities = vec![Capability::On];
        }
        return vec![f];
    };
    if let Some(children) = info["children"].as_array() {
        return children
            .iter()
            .filter_map(|c| {
                let child = c["id"].as_str().filter(|i| id_ok(i))?;
                // Outlet ids are sometimes only a suffix of the device id.
                let id = if child.len() <= 2 {
                    format!("{}{child}", found.device_id)
                } else {
                    child.to_owned()
                };
                Some(Fixture {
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
            mirek: temp.map(|k| (1_000_000 / k).clamp(153, 500) as u16),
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

/// The Kasa devices of this network as a protocol. Without events: `updates` reads them every [`POLL`].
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

    fn read_all(&mut self) -> Vec<Fixture> {
        let mut out = Vec::new();
        for d in &mut self.devices {
            if d.legacy() {
                match request(SocketAddr::new(d.address, self.port), SYSINFO, self.timeout) {
                    Ok(v) if v["system"]["get_sysinfo"].is_object() => {
                        d.sysinfo = Some(v["system"]["get_sysinfo"].clone());
                        out.extend(fixtures(d));
                    }
                    _ => out.extend(fixtures(d).into_iter().map(|mut f| {
                        f.reachable = false;
                        f
                    })),
                }
            } else {
                out.extend(fixtures(d));
            }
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

    fn apply(&mut self, _change: &Change) -> Result<(), Error> {
        Err(Error::unsupported(
            "Escribir un Kasa llega en L2: v1 sólo lo lee.",
        ))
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
