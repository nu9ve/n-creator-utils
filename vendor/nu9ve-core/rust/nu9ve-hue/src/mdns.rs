//! Discovery by mDNS: one PTR question for `_hue._tcp.local` (with the unicast-response bit), and the
//! bridges that answer, with their id and model from the TXT record. No crate: a DNS message is small.

use std::collections::HashMap;
use std::io;
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::time::{Duration, Instant};

pub const SERVICE: &str = "_hue._tcp.local";
pub const MULTICAST: SocketAddr = SocketAddr::new(IpAddr::V4(Ipv4Addr::new(224, 0, 0, 251)), 5353);

const PTR: u16 = 12;
const TXT: u16 = 16;
const SRV: u16 = 33;
const A: u16 = 1;

/// A bridge that answered.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Found {
    /// The bridge id of its TXT record, lowercase (16 hex digits).
    pub bridge_id: String,
    pub model: Option<String>,
    /// The instance name, like «Hue Bridge - 1A2B3C».
    pub name: String,
    pub address: IpAddr,
    pub port: u16,
}

/// The question, as bytes.
pub fn query() -> Vec<u8> {
    let mut out = vec![0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0];
    for label in SERVICE.split('.') {
        out.push(label.len() as u8);
        out.extend_from_slice(label.as_bytes());
    }
    out.push(0);
    out.extend_from_slice(&PTR.to_be_bytes());
    // IN, with the QU bit: answer to the asking port.
    out.extend_from_slice(&0x8001u16.to_be_bytes());
    out
}

fn u16_at(b: &[u8], at: usize) -> Option<u16> {
    Some(u16::from_be_bytes([*b.get(at)?, *b.get(at + 1)?]))
}

/// A name at `at`, following compression pointers; and where the name ends in place.
fn name(b: &[u8], mut at: usize) -> Option<(String, usize)> {
    let mut labels: Vec<String> = Vec::new();
    let mut end = None;
    for _ in 0..64 {
        let len = *b.get(at)? as usize;
        if len == 0 {
            return Some((labels.join("."), end.unwrap_or(at + 1)));
        }
        if len & 0xc0 == 0xc0 {
            let pointer = (u16_at(b, at)? & 0x3fff) as usize;
            end.get_or_insert(at + 2);
            at = pointer;
            continue;
        }
        let label = b.get(at + 1..at + 1 + len)?;
        labels.push(String::from_utf8_lossy(label).into_owned());
        at += 1 + len;
    }
    None
}

#[derive(Debug, Default)]
struct Records {
    ptr: Vec<String>,
    srv: HashMap<String, (String, u16)>,
    txt: HashMap<String, HashMap<String, String>>,
    a: HashMap<String, Ipv4Addr>,
}

fn parse_into(b: &[u8], r: &mut Records) -> Option<()> {
    if b.len() < 12 || b[2] & 0x80 == 0 {
        return None; // not a response
    }
    let questions = u16_at(b, 4)?;
    let records = u16_at(b, 6)? as usize + u16_at(b, 8)? as usize + u16_at(b, 10)? as usize;
    let mut at = 12;
    for _ in 0..questions {
        at = name(b, at)?.1 + 4;
    }
    for _ in 0..records {
        let (owner, next) = name(b, at)?;
        let kind = u16_at(b, next)?;
        let len = u16_at(b, next + 8)? as usize;
        let data = next + 10;
        let rdata = b.get(data..data + len)?;
        let owner_l = owner.to_ascii_lowercase();
        match kind {
            PTR if owner_l == SERVICE => r.ptr.push(name(b, data)?.0),
            SRV if len >= 6 => {
                let port = u16_at(b, data + 4)?;
                r.srv
                    .insert(owner_l, (name(b, data + 6)?.0.to_ascii_lowercase(), port));
            }
            TXT => {
                let mut map = HashMap::new();
                let mut i = 0;
                while i < rdata.len() {
                    let n = rdata[i] as usize;
                    let entry = rdata.get(i + 1..i + 1 + n)?;
                    let text = String::from_utf8_lossy(entry);
                    if let Some((k, v)) = text.split_once('=') {
                        map.insert(k.to_ascii_lowercase(), v.to_owned());
                    }
                    i += 1 + n;
                }
                r.txt.insert(owner_l, map);
            }
            A if len == 4 => {
                r.a.insert(
                    owner_l,
                    Ipv4Addr::new(rdata[0], rdata[1], rdata[2], rdata[3]),
                );
            }
            _ => {}
        }
        at = data + len;
    }
    Some(())
}

fn bridge_id_ok(id: &str) -> bool {
    id.len() == 16 && id.bytes().all(|c| c.is_ascii_hexdigit())
}

/// The bridges in some responses, each with the address it came from (used when it gives no A record).
pub fn parse(responses: &[(Vec<u8>, IpAddr)]) -> Vec<Found> {
    let mut out: Vec<Found> = Vec::new();
    for (bytes, from) in responses {
        let mut r = Records::default();
        if parse_into(bytes, &mut r).is_none() {
            continue;
        }
        let mut instances = r.ptr.clone();
        // Some responders send only SRV and TXT for the instance.
        for k in r.txt.keys() {
            if k.ends_with(SERVICE) && !instances.iter().any(|i| i.eq_ignore_ascii_case(k)) {
                instances.push(k.clone());
            }
        }
        for instance in instances {
            let key = instance.to_ascii_lowercase();
            let Some(txt) = r.txt.get(&key) else { continue };
            let Some(id) = txt.get("bridgeid").map(|i| i.to_ascii_lowercase()) else {
                continue;
            };
            if !bridge_id_ok(&id) || out.iter().any(|f| f.bridge_id == id) {
                continue;
            }
            let (address, port) = match r.srv.get(&key) {
                Some((host, port)) => (r.a.get(host).map_or(*from, |a| IpAddr::V4(*a)), *port),
                None => (*from, 443),
            };
            let label = instance
                .strip_suffix(&format!(".{SERVICE}"))
                .unwrap_or(&instance)
                .to_owned();
            out.push(Found {
                bridge_id: id,
                model: txt.get("modelid").cloned(),
                name: label,
                address,
                port,
            });
        }
    }
    out
}

/// Asks `targets` (the mDNS group, or a test responder) from the default interface and listens for
/// `timeout`.
pub fn discover(targets: &[SocketAddr], timeout: Duration) -> io::Result<Vec<Found>> {
    discover_on(&[Ipv4Addr::UNSPECIFIED], targets, timeout)
}

/// One socket bound to `local`, whose multicast leaves through that interface.
fn socket_on(local: Ipv4Addr) -> io::Result<UdpSocket> {
    use socket2::{Domain, Protocol, Socket, Type};
    let s = Socket::new(Domain::IPV4, Type::DGRAM, Some(Protocol::UDP))?;
    s.bind(&SocketAddr::new(IpAddr::V4(local), 0).into())?;
    if !local.is_unspecified() {
        s.set_multicast_if_v4(&local)?;
    }
    let _ = s.set_multicast_ttl_v4(255);
    Ok(s.into())
}

/// The datagrams one interface heard, each with the address it came from.
type Heard = Vec<(Vec<u8>, IpAddr)>;

fn ask(local: Ipv4Addr, targets: &[SocketAddr], timeout: Duration) -> io::Result<Heard> {
    let socket = socket_on(local)?;
    let q = query();
    for t in targets {
        socket.send_to(&q, t)?;
    }
    let deadline = Instant::now() + timeout;
    let mut responses = Vec::new();
    let mut buf = [0u8; 9000];
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            break;
        }
        socket.set_read_timeout(Some(left))?;
        match socket.recv_from(&mut buf) {
            Ok((n, from)) => responses.push((buf[..n].to_vec(), from.ip())),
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
    Ok(responses)
}

/// Asks `targets` out of each interface of `locals` (their IPv4 addresses) at once and listens for
/// `timeout`. Fails only when every interface failed, with the first error.
pub fn discover_on(
    locals: &[Ipv4Addr],
    targets: &[SocketAddr],
    timeout: Duration,
) -> io::Result<Vec<Found>> {
    let results: Vec<io::Result<Heard>> = std::thread::scope(|s| {
        let handles: Vec<_> = locals
            .iter()
            .map(|l| s.spawn(move || ask(*l, targets, timeout)))
            .collect();
        handles
            .into_iter()
            .map(|h| {
                h.join()
                    .unwrap_or_else(|_| Err(io::Error::other("mDNS thread panicked")))
            })
            .collect()
    });
    let mut responses = Vec::new();
    let mut first_error = None;
    let mut any_ok = locals.is_empty();
    for r in results {
        match r {
            Ok(mut x) => {
                any_ok = true;
                responses.append(&mut x);
            }
            Err(e) => {
                first_error.get_or_insert(e);
            }
        }
    }
    match (any_ok, first_error) {
        (false, Some(e)) => Err(e),
        _ => Ok(parse(&responses)),
    }
}

/// A response as a bridge sends it, for the tests' responder.
pub fn response(instance: &str, bridge_id: &str, model: &str, ip: Ipv4Addr, port: u16) -> Vec<u8> {
    fn put_name(out: &mut Vec<u8>, n: &str) {
        for label in n.split('.') {
            out.push(label.len() as u8);
            out.extend_from_slice(label.as_bytes());
        }
        out.push(0);
    }
    fn record(out: &mut Vec<u8>, owner: &str, kind: u16, data: &[u8]) {
        put_name(out, owner);
        out.extend_from_slice(&kind.to_be_bytes());
        out.extend_from_slice(&1u16.to_be_bytes());
        out.extend_from_slice(&120u32.to_be_bytes());
        out.extend_from_slice(&(data.len() as u16).to_be_bytes());
        out.extend_from_slice(data);
    }
    let full = format!("{instance}.{SERVICE}");
    let host = format!("{bridge_id}.local");
    let mut out = vec![0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 3];
    let mut ptr = Vec::new();
    put_name(&mut ptr, &full);
    record(&mut out, SERVICE, PTR, &ptr);
    let mut srv = vec![0, 0, 0, 0];
    srv.extend_from_slice(&port.to_be_bytes());
    put_name(&mut srv, &host);
    record(&mut out, &full, SRV, &srv);
    let mut txt = Vec::new();
    for entry in [format!("bridgeid={bridge_id}"), format!("modelid={model}")] {
        txt.push(entry.len() as u8);
        txt.extend_from_slice(entry.as_bytes());
    }
    record(&mut out, &full, TXT, &txt);
    record(&mut out, &host, A, &ip.octets());
    out
}
