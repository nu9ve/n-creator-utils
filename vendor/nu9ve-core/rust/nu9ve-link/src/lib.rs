//! The channel between the agents of two paired machines (nu9ve-link-v1). This crate is what both sides
//! share and what needs no TLS: the frames (§3), offer paths and files (§4), the three parts of a `fetch`
//! (§5) as a sender writes them and as the receiving agent passes them on, and the client an app uses on its
//! agent's local link socket (§6). The TLS, Bonjour and the service live in the agent.
//!
//! `data/link-examples-v1.json` holds the cases this crate and `scripts/link-examples.py` agree on.

use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::{self, Read, Seek, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

pub const CONTRACT: &str = "nu9ve-link/1";
/// §1: the Bonjour service type.
pub const SERVICE: &str = "_nu9ve-link._tcp";
/// §1: the default port.
pub const PORT: u16 = 47100;
/// §3: a request frame, at most.
pub const MAX_REQUEST: usize = 1024 * 1024;
/// §3: a reply frame, at most (an exchange record may be 16 MiB).
pub const MAX_REPLY: usize = 17 * 1024 * 1024;
/// §3: the `text` of one `exchange` page, at most (and at least one record).
pub const PAGE: usize = 8 * 1024 * 1024;
/// §4: files in one offer, at most.
pub const MAX_FILES: usize = 10_000;
/// §4: bytes of an offer path, at most.
pub const MAX_PATH: usize = 1024;
/// §4: an offer lasts this long unless the app says otherwise, and never more than `MAX_TTL`.
pub const DEFAULT_TTL: u64 = 86_400;
pub const MAX_TTL: u64 = 7 * 86_400;
/// §7: connections a sender serves at once from one peer, and in all; idle seconds before closing.
pub const PER_PEER: usize = 4;
pub const CONNECTIONS: usize = 16;
pub const IDLE_SECS: u64 = 60;

/// §2: an Ed25519 SubjectPublicKeyInfo is this prefix and the 32 key bytes.
const SPKI_PREFIX: [u8; 12] = [
    0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00,
];

/// §2: the raw public key TLS carries for a device key.
pub fn spki(public: &[u8; 32]) -> Vec<u8> {
    let mut out = SPKI_PREFIX.to_vec();
    out.extend_from_slice(public);
    out
}

/// §2: the device key in a raw public key, or `None` for anything that is not exactly an Ed25519 one.
pub fn key_of_spki(der: &[u8]) -> Option<[u8; 32]> {
    if der.len() != 44 || der[..12] != SPKI_PREFIX {
        return None;
    }
    der[12..].try_into().ok()
}

/// §1: the TXT record, and nothing more.
pub fn txt(device_id: &str, fingerprint: &str) -> Vec<(&'static str, String)> {
    vec![
        ("v", "1".to_owned()),
        ("id", device_id.to_owned()),
        ("fp", fingerprint.to_owned()),
    ]
}

/// §4: `None` when an offer path is valid, otherwise why not.
pub fn path_problem(path: &str) -> Option<&'static str> {
    if path.is_empty() || path.len() > MAX_PATH {
        return Some("length");
    }
    if path.contains('\0') || path.contains('\\') {
        return Some("forbidden_character");
    }
    if path.starts_with('/') {
        return Some("absolute");
    }
    for part in path.split('/') {
        if part.is_empty() {
            return Some("empty_segment");
        }
        if part == "." || part == ".." {
            return Some("dot_segment");
        }
    }
    None
}

/// Exchange §1: `^[a-z][a-z0-9-]{0,31}$`.
pub fn valid_app(name: &str) -> bool {
    let b = name.as_bytes();
    (1..=32).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

fn lower_hex(text: &str, len: usize) -> bool {
    text.len() == len
        && text
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

/// §4: 32 lower-case hex characters.
pub fn valid_offer_id(id: &str) -> bool {
    lower_hex(id, 32)
}

pub fn valid_sha256(text: &str) -> bool {
    lower_hex(text, 64)
}

fn shaped(text: &str, nanos: bool) -> bool {
    let b = text.as_bytes();
    let want = if nanos { 30 } else { 20 };
    if b.len() != want || b[want - 1] != b'Z' {
        return false;
    }
    let pattern: &[u8] = if nanos {
        b"dddd-dd-ddTdd:dd:dd.dddddddddZ"
    } else {
        b"dddd-dd-ddTdd:dd:ddZ"
    };
    b.iter().zip(pattern).all(|(c, p)| match p {
        b'd' => c.is_ascii_digit(),
        _ => c == p,
    })
}

fn natural(value: &Value) -> bool {
    value.as_u64().is_some()
}

/// §4: an offer as `offers` shows it (no root). `None` when valid, otherwise why not.
pub fn offer_problem(offer: &Value) -> Option<&'static str> {
    let Some(map) = offer.as_object() else {
        return Some("not_object");
    };
    let mut keys: Vec<&str> = map.keys().map(String::as_str).collect();
    keys.sort_unstable();
    if keys != ["app", "created_at", "expires_at", "files", "offer_id"] {
        return Some("fields");
    }
    if !map["app"].as_str().is_some_and(valid_app) {
        return Some("app");
    }
    if !map["offer_id"].as_str().is_some_and(valid_offer_id) {
        return Some("offer_id");
    }
    for field in ["created_at", "expires_at"] {
        if !map[field].as_str().is_some_and(|t| shaped(t, false)) {
            return Some(if field == "created_at" {
                "created_at"
            } else {
                "expires_at"
            });
        }
    }
    if map["expires_at"].as_str() <= map["created_at"].as_str() {
        return Some("expires_at");
    }
    let Some(files) = map["files"]
        .as_array()
        .filter(|f| (1..=MAX_FILES).contains(&f.len()))
    else {
        return Some("files");
    };
    let mut seen = std::collections::HashSet::new();
    for item in files {
        let Some(file) = item.as_object() else {
            return Some("file_fields");
        };
        let required = ["path", "bytes", "modified"];
        if !required.iter().all(|k| file.contains_key(*k))
            || file
                .keys()
                .any(|k| !required.contains(&k.as_str()) && k != "sha256")
        {
            return Some("file_fields");
        }
        let Some(path) = file["path"].as_str() else {
            return Some("path_not_text");
        };
        if let Some(problem) = path_problem(path) {
            return Some(match problem {
                "length" => "path_length",
                "forbidden_character" => "path_forbidden_character",
                "absolute" => "path_absolute",
                "empty_segment" => "path_empty_segment",
                _ => "path_dot_segment",
            });
        }
        if !seen.insert(path) {
            return Some("duplicate_path");
        }
        if !natural(&file["bytes"]) {
            return Some("bytes");
        }
        if !file["modified"].as_str().is_some_and(|t| shaped(t, true)) {
            return Some("modified");
        }
        if let Some(sha) = file.get("sha256")
            && !sha.as_str().is_some_and(valid_sha256)
        {
            return Some("sha256");
        }
    }
    None
}

/// §3: `None` when a request is well formed, otherwise the error code it gets.
pub fn request_problem(request: &Value) -> Option<&'static str> {
    let Some(map) = request.as_object() else {
        return Some("invalid_params");
    };
    if map.get("v").and_then(Value::as_u64) != Some(1) || map.get("v").is_some_and(Value::is_f64) {
        return Some("invalid_params");
    }
    let Some(method) = map.get("method").and_then(Value::as_str) else {
        return Some("invalid_params");
    };
    let (required, optional): (&[&str], &[&str]) = match method {
        "hello" | "changed" => (&[], &[]),
        "exchange" => (&["since"], &[]),
        "offers" => (&[], &["app"]),
        "fetch" => (&["offer_id", "path", "offset"], &["length"]),
        _ => return Some("unknown_method"),
    };
    let given = map.keys().filter(|k| *k != "v" && *k != "method");
    let mut count = 0;
    for key in given {
        if !required.contains(&key.as_str()) && !optional.contains(&key.as_str()) {
            return Some("invalid_params");
        }
        count += 1;
    }
    let required_given = required.iter().filter(|k| map.contains_key(**k)).count();
    if required_given != required.len() || count < required.len() {
        return Some("invalid_params");
    }
    for field in ["since", "offset", "length"] {
        if let Some(v) = map.get(field)
            && !natural(v)
        {
            return Some("invalid_params");
        }
    }
    if let Some(v) = map.get("offer_id")
        && !v.as_str().is_some_and(valid_offer_id)
    {
        return Some("invalid_params");
    }
    if let Some(v) = map.get("path")
        && v.as_str().is_none_or(|p| path_problem(p).is_some())
    {
        return Some("invalid_params");
    }
    if let Some(v) = map.get("app")
        && !v.as_str().is_some_and(valid_app)
    {
        return Some("invalid_params");
    }
    None
}

/// §3: a frame, or `None` when the other side closed before one began. A length of 0 or over `max` is an
/// error: the connection closes.
pub fn read_frame(reader: &mut impl Read, max: usize) -> io::Result<Option<Value>> {
    let mut size = [0u8; 4];
    let mut got = 0;
    while got < 4 {
        match reader.read(&mut size[got..]) {
            Ok(0) if got == 0 => return Ok(None),
            Ok(0) => return Err(io::ErrorKind::UnexpectedEof.into()),
            Ok(n) => got += n,
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(e) => return Err(e),
        }
    }
    let size = u32::from_be_bytes(size) as usize;
    if size == 0 || size > max {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            format!("a frame of {size} bytes"),
        ));
    }
    let mut bytes = vec![0u8; size];
    reader.read_exact(&mut bytes)?;
    serde_json::from_slice(&bytes)
        .map(Some)
        .map_err(|e| io::Error::new(io::ErrorKind::InvalidData, e))
}

pub fn write_frame(writer: &mut impl Write, value: &Value) -> io::Result<()> {
    let bytes = serde_json::to_vec(value).map_err(io::Error::other)?;
    let size = u32::try_from(bytes.len()).map_err(io::Error::other)?;
    writer.write_all(&size.to_be_bytes())?;
    writer.write_all(&bytes)?;
    writer.flush()
}

pub fn ok(data: Value) -> Value {
    json!({"ok": true, "data": data})
}

pub fn error(code: &str, message: impl Into<String>) -> Value {
    json!({"ok": false, "error": {"code": code, "message": message.into()}})
}

/// Days since 1970-01-01 to a civil date (Howard Hinnant's algorithm).
fn civil(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let month = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    (yoe + era * 400 + i64::from(month <= 2), month, day)
}

/// RFC 3339 UTC to the second.
pub fn utc_text(secs: i64) -> String {
    let (y, m, d) = civil(secs.div_euclid(86_400));
    let s = secs.rem_euclid(86_400);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        s / 3600,
        s % 3600 / 60,
        s % 60
    )
}

/// §4: a modification time as an offer keeps it, RFC 3339 UTC with nanoseconds.
pub fn modified_text(time: SystemTime) -> String {
    let (secs, nanos) = match time.duration_since(UNIX_EPOCH) {
        Ok(d) => (d.as_secs() as i64, d.subsec_nanos()),
        Err(e) => {
            let d = e.duration();
            let (s, n) = (d.as_secs() as i64, d.subsec_nanos());
            if n == 0 {
                (-s, 0)
            } else {
                (-s - 1, 1_000_000_000 - n)
            }
        }
    };
    let whole = utc_text(secs);
    format!("{}.{nanos:09}Z", &whole[..whole.len() - 1])
}

/// A file of an offer, as it is now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Found {
    pub path: PathBuf,
    pub bytes: u64,
    pub modified: String,
}

/// A refusal with its §8 code.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Refused {
    pub code: &'static str,
    pub message: String,
}

impl Refused {
    pub fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    pub fn frame(&self) -> Value {
        error(self.code, &self.message)
    }
}

impl std::fmt::Display for Refused {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

/// §4: the root of an offer, resolved. It must be an absolute folder.
pub fn resolve_root(root: &Path) -> Result<PathBuf, Refused> {
    if !root.is_absolute() {
        return Err(Refused::new(
            "invalid_params",
            "the root is an absolute path",
        ));
    }
    let resolved = fs::canonicalize(root)
        .map_err(|e| Refused::new("invalid_params", format!("the root: {e}")))?;
    if !resolved.is_dir() {
        return Err(Refused::new("invalid_params", "the root is not a folder"));
    }
    Ok(resolved)
}

/// §4: a file of an offer under its (resolved) root, as it is now: inside the root with every symbolic
/// link resolved, and a regular file. `changed` when it is gone or no longer a file.
pub fn locate(root: &Path, path: &str) -> Result<Found, Refused> {
    if let Some(problem) = path_problem(path) {
        return Err(Refused::new("invalid_params", format!("path: {problem}")));
    }
    let now_root = fs::canonicalize(root)
        .map_err(|_| Refused::new("changed", "the root of the offer is gone"))?;
    if now_root != root {
        return Err(Refused::new(
            "outside_root",
            "the root of the offer now resolves elsewhere",
        ));
    }
    let joined = root.join(path);
    let resolved =
        fs::canonicalize(&joined).map_err(|_| Refused::new("changed", "the file is gone"))?;
    if !resolved.starts_with(root) {
        return Err(Refused::new("outside_root", "the path leaves the root"));
    }
    let meta = fs::metadata(&resolved).map_err(|e| Refused::new("read_failed", e.to_string()))?;
    if !meta.is_file() {
        return Err(Refused::new("changed", "not a regular file"));
    }
    let modified = meta
        .modified()
        .map_err(|e| Refused::new("read_failed", e.to_string()))?;
    Ok(Found {
        path: resolved,
        bytes: meta.len(),
        modified: modified_text(modified),
    })
}

/// §4: the offered file (`{"path","bytes","modified","sha256"?}`) as it is now, or why it is refused.
pub fn check_offered(root: &Path, file: &Value) -> Result<Found, Refused> {
    let path = file["path"].as_str().unwrap_or_default();
    let found = locate(root, path)?;
    if Some(found.bytes) != file["bytes"].as_u64()
        || Some(found.modified.as_str()) != file["modified"].as_str()
    {
        return Err(Refused::new(
            "changed",
            "the size or the date changed since the offer",
        ));
    }
    Ok(found)
}

const CHUNK: usize = 256 * 1024;

/// §5, sender side: writes the header, the bytes and the closing of one range of an offered file. A
/// refusal is written as the header alone. An error of `out` (the receiver went away) is returned.
pub fn serve_fetch(
    root: &Path,
    file: &Value,
    offset: u64,
    length: Option<u64>,
    out: &mut impl Write,
) -> io::Result<()> {
    let found = match check_offered(root, file) {
        Ok(found) => found,
        Err(refused) => return write_frame(out, &refused.frame()),
    };
    let size = found.bytes;
    let length = length.unwrap_or_else(|| size.saturating_sub(offset));
    if offset > size || offset.checked_add(length).is_none_or(|end| end > size) {
        return write_frame(out, &error("range", "outside the file"));
    }
    let ends = offset + length == size;
    let mut reader = match fs::File::open(&found.path) {
        Ok(f) => f,
        Err(e) => return write_frame(out, &error("read_failed", e.to_string())),
    };
    // The bytes before the range are read again for the hash before the header goes out.
    let mut hasher = ends.then(Sha256::new);
    let mut buf = vec![0u8; CHUNK];
    if let Some(h) = hasher.as_mut()
        && offset > 0
    {
        let mut left = offset;
        while left > 0 {
            let want = (left as usize).min(CHUNK);
            if let Err(e) = reader.read_exact(&mut buf[..want]) {
                return write_frame(out, &error("read_failed", e.to_string()));
            }
            h.update(&buf[..want]);
            left -= want as u64;
        }
    } else if let Err(e) = reader.seek(io::SeekFrom::Start(offset)) {
        return write_frame(out, &error("read_failed", e.to_string()));
    }
    write_frame(
        out,
        &ok(json!({"bytes": size, "offset": offset, "length": length, "ends": ends})),
    )?;
    let mut left = length;
    let mut short = false;
    while left > 0 {
        let want = (left.min(CHUNK as u64)) as usize;
        let n = match reader.read(&mut buf[..want]) {
            Ok(0) | Err(_) => {
                short = true;
                0
            }
            Ok(n) => n,
        };
        if short {
            // The file shrank while it was read: the receiver still gets the bytes it was promised, and
            // the closing says the file changed.
            buf[..want].fill(0);
            out.write_all(&buf[..want])?;
            left -= want as u64;
            continue;
        }
        if let Some(h) = hasher.as_mut() {
            h.update(&buf[..n]);
        }
        out.write_all(&buf[..n])?;
        left -= n as u64;
    }
    let still = check_offered(root, file).is_ok();
    let digest = hasher.map(|h| hex(&h.finalize()));
    let wanted = file.get("sha256").and_then(Value::as_str);
    let closing = if short || !still {
        error("changed", "the file changed while it was read")
    } else if let (Some(got), Some(want)) = (digest.as_deref(), wanted)
        && got != want
    {
        error("changed", "the bytes are not the offered SHA-256")
    } else {
        ok(json!({"sha256": digest}))
    };
    write_frame(out, &closing)
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// §6, the receiving agent: passes one `fetch` reply from the peer to the app as it comes (header, bytes,
/// closing) and keeps nothing. Returns the header.
pub fn relay_fetch(peer: &mut impl Read, app: &mut impl Write) -> io::Result<Value> {
    let header = read_frame(peer, MAX_REQUEST)?.ok_or(io::ErrorKind::UnexpectedEof)?;
    relay_rest(&header, peer, app)?;
    Ok(header)
}

/// [`relay_fetch`] once the header was read: writes it, and then the bytes and the closing it announces.
pub fn relay_rest(header: &Value, peer: &mut impl Read, app: &mut impl Write) -> io::Result<()> {
    write_frame(app, header)?;
    if header["ok"] != true {
        return Ok(());
    }
    let mut left = header["data"]["length"].as_u64().unwrap_or(0);
    let mut buf = vec![0u8; CHUNK];
    while left > 0 {
        let want = (left.min(CHUNK as u64)) as usize;
        let n = peer.read(&mut buf[..want])?;
        if n == 0 {
            return Err(io::ErrorKind::UnexpectedEof.into());
        }
        app.write_all(&buf[..n])?;
        left -= n as u64;
    }
    let closing = read_frame(peer, MAX_REQUEST)?.ok_or(io::ErrorKind::UnexpectedEof)?;
    write_frame(app, &closing)
}

/// What an app gets from a `fetch` through its agent.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Fetched {
    /// The size of the whole file on the sender.
    pub file_bytes: u64,
    pub offset: u64,
    /// Bytes written to the sink.
    pub length: u64,
    /// The sender's SHA-256 of the whole file, when the range reached its end.
    pub sha256: Option<String>,
}

/// An error of a `fetch`: a §8 code, or `interrupted` when the connection ended before the closing (the app
/// resumes from what it has) and `no_agent` when the local socket does not answer.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FetchError {
    pub code: String,
    pub message: String,
    /// Bytes written to the sink before the error.
    pub written: u64,
}

impl std::fmt::Display for FetchError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

/// The request an app sends on the local link socket (§6).
pub fn local_request(
    device: &str,
    offer_id: &str,
    path: &str,
    offset: u64,
    length: Option<u64>,
) -> Value {
    let mut map = Map::new();
    map.insert("v".into(), json!(1));
    map.insert("device".into(), json!(device));
    map.insert("offer_id".into(), json!(offer_id));
    map.insert("path".into(), json!(path));
    map.insert("offset".into(), json!(offset));
    if let Some(length) = length {
        map.insert("length".into(), json!(length));
    }
    Value::Object(map)
}

/// §6, the app: reads one `fetch` reply (from its agent's local socket, or any stream) into `sink`.
pub fn read_fetch(stream: &mut impl Read, sink: &mut impl Write) -> Result<Fetched, FetchError> {
    let fail = |code: &str, message: String, written| FetchError {
        code: code.to_owned(),
        message,
        written,
    };
    let header = match read_frame(stream, MAX_REQUEST) {
        Ok(Some(h)) => h,
        Ok(None) => return Err(fail("interrupted", "no header".into(), 0)),
        Err(e) => return Err(fail("interrupted", e.to_string(), 0)),
    };
    if header["ok"] != true {
        return Err(fail(
            header["error"]["code"].as_str().unwrap_or("read_failed"),
            header["error"]["message"]
                .as_str()
                .unwrap_or_default()
                .to_owned(),
            0,
        ));
    }
    let data = &header["data"];
    let length = data["length"].as_u64().unwrap_or(0);
    let mut written = 0u64;
    let mut buf = vec![0u8; CHUNK];
    while written < length {
        let want = ((length - written).min(CHUNK as u64)) as usize;
        match stream.read(&mut buf[..want]) {
            Ok(0) => return Err(fail("interrupted", "cut in the middle".into(), written)),
            Ok(n) => {
                sink.write_all(&buf[..n])
                    .map_err(|e| fail("write_failed", e.to_string(), written))?;
                written += n as u64;
            }
            Err(e) if e.kind() == io::ErrorKind::Interrupted => {}
            Err(e) => return Err(fail("interrupted", e.to_string(), written)),
        }
    }
    let closing = match read_frame(stream, MAX_REQUEST) {
        Ok(Some(c)) => c,
        _ => return Err(fail("interrupted", "no closing".into(), written)),
    };
    if closing["ok"] != true {
        return Err(fail(
            closing["error"]["code"].as_str().unwrap_or("changed"),
            closing["error"]["message"]
                .as_str()
                .unwrap_or_default()
                .to_owned(),
            written,
        ));
    }
    Ok(Fetched {
        file_bytes: data["bytes"].as_u64().unwrap_or(0),
        offset: data["offset"].as_u64().unwrap_or(0),
        length: written,
        sha256: closing["data"]["sha256"].as_str().map(str::to_owned),
    })
}

/// §6, the app: one `fetch` on a connection to the agent's local link: the socket of `link.socket`, or on Windows the
/// pipe of that name, which `nu9ve_ipc::pipe::connect` opens and checks.
pub fn fetch_on(
    stream: &mut (impl Read + Write),
    device: &str,
    offer_id: &str,
    path: &str,
    offset: u64,
    length: Option<u64>,
    sink: &mut impl Write,
) -> Result<Fetched, FetchError> {
    write_frame(
        stream,
        &local_request(device, offer_id, path, offset, length),
    )
    .map_err(|e| no_agent(&e))?;
    read_fetch(stream, sink)
}

fn no_agent(e: &io::Error) -> FetchError {
    FetchError {
        code: "no_agent".into(),
        message: e.to_string(),
        written: 0,
    }
}

/// [`fetch_on`] through the socket at `link.socket` of the agent's registry record.
#[cfg(unix)]
pub fn fetch(
    socket: &Path,
    device: &str,
    offer_id: &str,
    path: &str,
    offset: u64,
    length: Option<u64>,
    sink: &mut impl Write,
) -> Result<Fetched, FetchError> {
    let mut stream = std::os::unix::net::UnixStream::connect(socket).map_err(|e| no_agent(&e))?;
    fetch_on(&mut stream, device, offer_id, path, offset, length, sink)
}
