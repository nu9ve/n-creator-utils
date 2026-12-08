//! A small HTTP/1.1 client: one request per connection (`Connection: close`), over TCP for `http://` (a local
//! fake provider in tests) or TLS with the system's trust roots for `https://`. Reads `Content-Length`, chunked
//! and close-delimited bodies, under one deadline for the whole exchange.

use rustls::pki_types::ServerName;
use rustls::{ClientConfig, ClientConnection, RootCertStore, StreamOwned};
use std::io::{self, Read, Write};
use std::net::{TcpStream, ToSocketAddrs};
use std::sync::{Arc, OnceLock};
use std::time::{Duration, Instant};

/// At most this much response body.
pub const MAX_BODY: usize = 32 * 1024 * 1024;
const MAX_HEAD: usize = 64 * 1024;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum HttpErrorKind {
    /// The URL is not `http(s)://host[:port]/path`.
    BadUrl,
    /// Could not resolve or connect, or the TLS handshake failed: nothing was sent.
    Connect,
    /// The deadline passed.
    Timeout,
    /// The connection failed after the request was (maybe) sent.
    Io,
    /// The reply is not HTTP/1.1 as read here, or too large.
    BadResponse,
}

#[derive(Clone, Debug)]
pub struct HttpError {
    pub kind: HttpErrorKind,
    /// Whether the request may have reached the server (it was written, at least in part).
    pub sent: bool,
    pub message: String,
}

impl std::fmt::Display for HttpError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{:?}: {}", self.kind, self.message)
    }
}

impl std::error::Error for HttpError {}

fn fail(kind: HttpErrorKind, sent: bool, message: impl Into<String>) -> HttpError {
    HttpError {
        kind,
        sent,
        message: message.into(),
    }
}

fn from_io(e: &io::Error, sent: bool) -> HttpError {
    let kind = match e.kind() {
        io::ErrorKind::TimedOut | io::ErrorKind::WouldBlock => HttpErrorKind::Timeout,
        _ if !sent => HttpErrorKind::Connect,
        _ => HttpErrorKind::Io,
    };
    fail(kind, sent, e.to_string())
}

#[derive(Clone, Debug)]
pub struct Response {
    pub status: u16,
    /// Names in lowercase.
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Response {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(n, _)| n == name)
            .map(|(_, v)| v.as_str())
    }
}

#[derive(Debug, PartialEq, Eq)]
struct Url {
    tls: bool,
    host: String,
    port: u16,
    path: String,
}

fn parse_url(url: &str) -> Option<Url> {
    let (tls, rest) = if let Some(r) = url.strip_prefix("https://") {
        (true, r)
    } else {
        (false, url.strip_prefix("http://")?)
    };
    let (authority, path) = match rest.find('/') {
        Some(i) => (&rest[..i], &rest[i..]),
        None => (rest, "/"),
    };
    if authority.contains('@') || path.bytes().any(|b| b <= b' ' || b == 0x7f) {
        return None;
    }
    let (host, port) = if let Some(inner) = authority.strip_prefix('[') {
        let (h, after) = inner.split_once(']')?;
        let port = match after.strip_prefix(':') {
            Some(p) => p.parse().ok()?,
            None if after.is_empty() => None?,
            None => return None,
        };
        (h.to_owned(), port)
    } else {
        match authority.rsplit_once(':') {
            Some((h, p)) => (h.to_owned(), p.parse().ok()?),
            None => (authority.to_owned(), if tls { 443 } else { 80 }),
        }
    };
    let host_ok = !host.is_empty()
        && host
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b':'));
    host_ok.then(|| Url {
        tls,
        host,
        port,
        path: path.to_owned(),
    })
}

fn tls_config() -> Result<Arc<ClientConfig>, String> {
    static CONFIG: OnceLock<Result<Arc<ClientConfig>, String>> = OnceLock::new();
    CONFIG
        .get_or_init(|| {
            let mut roots = RootCertStore::empty();
            let found = rustls_native_certs::load_native_certs();
            for cert in found.certs {
                let _ = roots.add(cert);
            }
            if roots.is_empty() {
                return Err("no trust roots on this system".into());
            }
            let provider = Arc::new(rustls::crypto::ring::default_provider());
            let config = ClientConfig::builder_with_provider(provider)
                .with_safe_default_protocol_versions()
                .map_err(|e| e.to_string())?
                .with_root_certificates(roots)
                .with_no_client_auth();
            Ok(Arc::new(config))
        })
        .clone()
}

enum Conn {
    Plain(TcpStream),
    Tls(Box<StreamOwned<ClientConnection, TcpStream>>),
}

impl Conn {
    fn tcp(&self) -> &TcpStream {
        match self {
            Conn::Plain(s) => s,
            Conn::Tls(s) => &s.sock,
        }
    }

    /// The socket's timeouts to what is left of the deadline.
    fn until(&self, deadline: Instant) -> io::Result<()> {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err(io::Error::new(io::ErrorKind::TimedOut, "deadline"));
        }
        self.tcp().set_read_timeout(Some(left))?;
        self.tcp().set_write_timeout(Some(left))
    }
}

impl Read for Conn {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        match self {
            Conn::Plain(s) => s.read(buf),
            // A server that closes without close_notify ends the body here as EOF; the framing decides.
            Conn::Tls(s) => match s.read(buf) {
                Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => Ok(0),
                other => other,
            },
        }
    }
}

impl Write for Conn {
    fn write(&mut self, buf: &[u8]) -> io::Result<usize> {
        match self {
            Conn::Plain(s) => s.write(buf),
            Conn::Tls(s) => s.write(buf),
        }
    }

    fn flush(&mut self) -> io::Result<()> {
        match self {
            Conn::Plain(s) => s.flush(),
            Conn::Tls(s) => s.flush(),
        }
    }
}

fn connect(url: &Url, deadline: Instant) -> Result<Conn, HttpError> {
    let addrs: Vec<_> = (url.host.as_str(), url.port)
        .to_socket_addrs()
        .map_err(|e| fail(HttpErrorKind::Connect, false, format!("{}: {e}", url.host)))?
        .collect();
    let mut last = fail(
        HttpErrorKind::Connect,
        false,
        format!("{}: no address", url.host),
    );
    for addr in addrs {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err(fail(HttpErrorKind::Timeout, false, "connect"));
        }
        match TcpStream::connect_timeout(&addr, left) {
            Ok(tcp) => {
                let _ = tcp.set_nodelay(true);
                if !url.tls {
                    return Ok(Conn::Plain(tcp));
                }
                let config = tls_config().map_err(|e| fail(HttpErrorKind::Connect, false, e))?;
                let name = ServerName::try_from(url.host.clone())
                    .map_err(|e| fail(HttpErrorKind::BadUrl, false, e.to_string()))?;
                let session = ClientConnection::new(config, name)
                    .map_err(|e| fail(HttpErrorKind::Connect, false, e.to_string()))?;
                let mut conn = Conn::Tls(Box::new(StreamOwned::new(session, tcp)));
                conn.until(deadline).map_err(|e| from_io(&e, false))?;
                if let Conn::Tls(s) = &mut conn {
                    while s.conn.is_handshaking() {
                        s.conn
                            .complete_io(&mut s.sock)
                            .map_err(|e| from_io(&e, false))?;
                    }
                }
                return Ok(conn);
            }
            Err(e) => last = from_io(&e, false),
        }
    }
    Err(last)
}

/// Reads until `\r\n\r\n`; returns the head and what came after it.
fn read_head(conn: &mut Conn, deadline: Instant) -> Result<(Vec<u8>, Vec<u8>), HttpError> {
    let mut buf = Vec::new();
    let mut chunk = [0u8; 8192];
    loop {
        if let Some(i) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            let rest = buf.split_off(i + 4);
            return Ok((buf, rest));
        }
        if buf.len() > MAX_HEAD {
            return Err(fail(HttpErrorKind::BadResponse, true, "head too large"));
        }
        conn.until(deadline).map_err(|e| from_io(&e, true))?;
        let n = conn.read(&mut chunk).map_err(|e| from_io(&e, true))?;
        if n == 0 {
            return Err(fail(HttpErrorKind::Io, true, "closed before the reply"));
        }
        buf.extend_from_slice(&chunk[..n]);
    }
}

fn parse_head(head: &[u8]) -> Result<(u16, Vec<(String, String)>), HttpError> {
    let bad = |m: &str| fail(HttpErrorKind::BadResponse, true, m.to_owned());
    let text = std::str::from_utf8(head).map_err(|_| bad("head is not UTF-8"))?;
    let mut lines = text.split("\r\n");
    let status_line = lines.next().unwrap_or_default();
    let mut parts = status_line.splitn(3, ' ');
    let version = parts.next().unwrap_or_default();
    if !version.starts_with("HTTP/1.") {
        return Err(bad("not HTTP/1.x"));
    }
    let status: u16 = parts
        .next()
        .and_then(|s| s.parse().ok())
        .filter(|s| (100..=599).contains(s))
        .ok_or_else(|| bad("no status"))?;
    let mut headers = Vec::new();
    for line in lines.filter(|l| !l.is_empty()) {
        let (name, value) = line.split_once(':').ok_or_else(|| bad("bad header"))?;
        headers.push((name.trim().to_ascii_lowercase(), value.trim().to_owned()));
    }
    Ok((status, headers))
}

/// More bytes into `buf`, or `false` at the end of the stream.
fn fill(conn: &mut Conn, buf: &mut Vec<u8>, deadline: Instant) -> Result<bool, HttpError> {
    let mut chunk = [0u8; 16384];
    conn.until(deadline).map_err(|e| from_io(&e, true))?;
    let n = conn.read(&mut chunk).map_err(|e| from_io(&e, true))?;
    buf.extend_from_slice(&chunk[..n]);
    if buf.len() > MAX_BODY + MAX_HEAD {
        return Err(fail(HttpErrorKind::BadResponse, true, "body too large"));
    }
    Ok(n > 0)
}

fn read_chunked(
    conn: &mut Conn,
    mut buf: Vec<u8>,
    deadline: Instant,
) -> Result<Vec<u8>, HttpError> {
    let bad = |m: &str| fail(HttpErrorKind::BadResponse, true, m.to_owned());
    let mut body = Vec::new();
    loop {
        let line_end = loop {
            if let Some(i) = buf.windows(2).position(|w| w == b"\r\n") {
                break i;
            }
            if !fill(conn, &mut buf, deadline)? {
                return Err(bad("chunked body cut"));
            }
        };
        let size_text = std::str::from_utf8(&buf[..line_end]).map_err(|_| bad("chunk size"))?;
        let size_text = size_text.split(';').next().unwrap_or_default().trim();
        let size = usize::from_str_radix(size_text, 16).map_err(|_| bad("chunk size"))?;
        buf.drain(..line_end + 2);
        if size == 0 {
            return Ok(body);
        }
        if body.len() + size > MAX_BODY {
            return Err(bad("body too large"));
        }
        while buf.len() < size + 2 {
            if !fill(conn, &mut buf, deadline)? {
                return Err(bad("chunked body cut"));
            }
        }
        if &buf[size..size + 2] != b"\r\n" {
            return Err(bad("chunk without its end"));
        }
        body.extend_from_slice(&buf[..size]);
        buf.drain(..size + 2);
    }
}

/// One request. `headers` are added to `Host`, `Connection: close`, `Content-Length` and `User-Agent`.
pub fn request(
    method: &str,
    url: &str,
    headers: &[(&str, &str)],
    body: Option<&[u8]>,
    timeout: Duration,
) -> Result<Response, HttpError> {
    let deadline = Instant::now() + timeout;
    let url = parse_url(url).ok_or_else(|| fail(HttpErrorKind::BadUrl, false, url.to_owned()))?;
    let mut conn = connect(&url, deadline)?;
    let host = if url.host.contains(':') {
        format!("[{}]", url.host)
    } else {
        url.host.clone()
    };
    let default_port = if url.tls { 443 } else { 80 };
    let host = if url.port == default_port {
        host
    } else {
        format!("{host}:{}", url.port)
    };
    let mut head = format!(
        "{method} {} HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\nUser-Agent: nu9ve-models/{}\r\nAccept-Encoding: identity\r\n",
        url.path,
        env!("CARGO_PKG_VERSION")
    );
    for (name, value) in headers {
        if value.bytes().any(|b| b == b'\r' || b == b'\n') {
            return Err(fail(
                HttpErrorKind::BadUrl,
                false,
                "a header with a line break",
            ));
        }
        head.push_str(&format!("{name}: {value}\r\n"));
    }
    if let Some(b) = body {
        head.push_str(&format!("Content-Length: {}\r\n", b.len()));
    }
    head.push_str("\r\n");
    let mut out = head.into_bytes();
    if let Some(b) = body {
        out.extend_from_slice(b);
    }
    conn.until(deadline).map_err(|e| from_io(&e, false))?;
    // From the first byte written, the server may have it.
    conn.write_all(&out)
        .and_then(|()| conn.flush())
        .map_err(|e| from_io(&e, true))?;
    let (head, rest) = read_head(&mut conn, deadline)?;
    let (status, headers) = parse_head(&head)?;
    let find = |n: &str| headers.iter().find(|(k, _)| k == n).map(|(_, v)| v.clone());
    let body = if method == "HEAD" || status == 204 || status == 304 {
        Vec::new()
    } else if find("transfer-encoding").is_some_and(|t| t.to_ascii_lowercase().contains("chunked"))
    {
        read_chunked(&mut conn, rest, deadline)?
    } else if let Some(len) = find("content-length") {
        let len: usize = len
            .parse()
            .map_err(|_| fail(HttpErrorKind::BadResponse, true, "content-length"))?;
        if len > MAX_BODY {
            return Err(fail(HttpErrorKind::BadResponse, true, "body too large"));
        }
        let mut buf = rest;
        while buf.len() < len {
            if !fill(&mut conn, &mut buf, deadline)? {
                return Err(fail(HttpErrorKind::BadResponse, true, "body cut"));
            }
        }
        buf.truncate(len);
        buf
    } else {
        let mut buf = rest;
        while fill(&mut conn, &mut buf, deadline)? {}
        buf
    };
    Ok(Response {
        status,
        headers,
        body,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn urls() {
        let u = parse_url("https://openrouter.ai/api/v1/chat/completions").unwrap();
        assert_eq!(
            u,
            Url {
                tls: true,
                host: "openrouter.ai".into(),
                port: 443,
                path: "/api/v1/chat/completions".into()
            }
        );
        let u = parse_url("http://127.0.0.1:8123/v1").unwrap();
        assert_eq!((u.port, u.path.as_str(), u.tls), (8123, "/v1", false));
        assert_eq!(parse_url("http://[::1]:9/x").unwrap().host, "::1");
        assert!(parse_url("ftp://x").is_none());
        assert!(parse_url("https://user@host/").is_none());
        assert!(parse_url("https://host/a b").is_none());
    }
}
