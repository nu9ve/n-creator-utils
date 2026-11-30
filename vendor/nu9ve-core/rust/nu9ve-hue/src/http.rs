//! HTTPS to the bridge: TLS with the bridge's certificate pinned (§9 of the contract) and a small
//! HTTP/1.1 client over it, with keep-alive, `Content-Length` and chunked bodies, and the SSE stream.

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{CryptoProvider, verify_tls12_signature, verify_tls13_signature};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{ClientConfig, ClientConnection, DigitallySignedStruct, SignatureScheme, StreamOwned};
use sha2::{Digest, Sha256};
use std::io::{self, BufRead, BufReader, Read, Write};
use std::net::{IpAddr, SocketAddr, TcpStream};
use std::sync::{Arc, Mutex};
use std::time::Duration;

pub type Pin = [u8; 32];

/// The pin as lowercase hex, as `lights-bridges.json` keeps it.
pub fn pin_hex(pin: &Pin) -> String {
    pin.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn pin_from_hex(text: &str) -> Option<Pin> {
    if text.len() != 64 {
        return None;
    }
    let mut out = [0u8; 32];
    for (i, o) in out.iter_mut().enumerate() {
        *o = u8::from_str_radix(text.get(i * 2..i * 2 + 2)?, 16).ok()?;
    }
    Some(out)
}

pub fn fingerprint(der: &[u8]) -> Pin {
    Sha256::digest(der).into()
}

/// Accepts the bridge's certificate only if its SHA-256 is the pin. Without a pin (pairing) it accepts the
/// certificate presented and remembers its fingerprint. The handshake's signature is always verified with
/// that certificate's key: the connection is authenticated, never left unverified.
#[derive(Debug)]
struct Pinned {
    pin: Option<Pin>,
    seen: Mutex<Option<Pin>>,
    provider: Arc<CryptoProvider>,
}

impl ServerCertVerifier for Pinned {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        let got = fingerprint(end_entity);
        if let Ok(mut seen) = self.seen.lock() {
            *seen = Some(got);
        }
        match self.pin {
            Some(pin) if pin != got => Err(rustls::Error::InvalidCertificate(
                rustls::CertificateError::ApplicationVerificationFailure,
            )),
            _ => Ok(ServerCertVerified::assertion()),
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls12_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        verify_tls13_signature(
            message,
            cert,
            dss,
            &self.provider.signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.provider
            .signature_verification_algorithms
            .supported_schemes()
    }
}

#[derive(Debug)]
pub enum Failure {
    /// The bridge presented another certificate than the pinned one.
    PinMismatch,
    Io(io::Error),
    Protocol(String),
}

impl From<io::Error> for Failure {
    fn from(e: io::Error) -> Self {
        // rustls reports a verifier refusal as an I/O error that wraps its own.
        if let Some(inner) = e.get_ref()
            && let Some(rustls::Error::InvalidCertificate(
                rustls::CertificateError::ApplicationVerificationFailure,
            )) = inner.downcast_ref::<rustls::Error>()
        {
            return Failure::PinMismatch;
        }
        Failure::Io(e)
    }
}

impl Failure {
    pub fn into_error(self) -> nu9ve_lights::Error {
        match self {
            Failure::PinMismatch => nu9ve_lights::Error::new(
                "pin_mismatch",
                "El puente presentó otro certificado que el fijado al emparejar.",
            ),
            Failure::Io(e) => {
                nu9ve_lights::Error::unreachable(format!("El puente no contesta: {e}"))
            }
            Failure::Protocol(m) => nu9ve_lights::Error::new("protocol", m),
        }
    }
}

pub type Stream = StreamOwned<ClientConnection, TcpStream>;

/// Opens TLS to `addr`. Returns the stream and the fingerprint of the certificate it presented.
pub fn connect(
    addr: SocketAddr,
    pin: Option<Pin>,
    timeout: Duration,
) -> Result<(Stream, Pin), Failure> {
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let verifier = Arc::new(Pinned {
        pin,
        seen: Mutex::new(None),
        provider: provider.clone(),
    });
    let config = ClientConfig::builder_with_provider(provider)
        .with_safe_default_protocol_versions()
        .map_err(|e| Failure::Protocol(e.to_string()))?
        .dangerous()
        .with_custom_certificate_verifier(verifier.clone())
        .with_no_client_auth();
    let name = ServerName::IpAddress(addr.ip().into());
    let conn = ClientConnection::new(Arc::new(config), name)
        .map_err(|e| Failure::Protocol(e.to_string()))?;
    let tcp = TcpStream::connect_timeout(&addr, timeout)?;
    tcp.set_read_timeout(Some(timeout))?;
    tcp.set_write_timeout(Some(timeout))?;
    let _ = tcp.set_nodelay(true);
    let mut stream = StreamOwned::new(conn, tcp);
    while stream.conn.is_handshaking() {
        stream.conn.complete_io(&mut stream.sock)?;
    }
    let seen = verifier
        .seen
        .lock()
        .ok()
        .and_then(|s| *s)
        .ok_or_else(|| Failure::Protocol("sin certificado".into()))?;
    Ok((stream, seen))
}

#[derive(Debug)]
pub struct Response {
    pub status: u16,
    pub body: Vec<u8>,
}

fn head(
    method: &str,
    path: &str,
    host: &IpAddr,
    key: Option<&str>,
    body: Option<&[u8]>,
    accept: &str,
) -> Vec<u8> {
    let mut out = format!("{method} {path} HTTP/1.1\r\nHost: {host}\r\nAccept: {accept}\r\n");
    if let Some(k) = key {
        out.push_str(&format!("hue-application-key: {k}\r\n"));
    }
    if let Some(b) = body {
        out.push_str(&format!(
            "Content-Type: application/json\r\nContent-Length: {}\r\n",
            b.len()
        ));
    }
    out.push_str("\r\n");
    let mut bytes = out.into_bytes();
    if let Some(b) = body {
        bytes.extend_from_slice(b);
    }
    bytes
}

/// The status line and headers (names lowercase).
fn read_head(r: &mut impl BufRead) -> Result<(u16, Vec<(String, String)>), Failure> {
    let mut line = String::new();
    if r.read_line(&mut line)? == 0 {
        return Err(Failure::Io(io::ErrorKind::UnexpectedEof.into()));
    }
    let status = line
        .split_whitespace()
        .nth(1)
        .and_then(|s| s.parse().ok())
        .ok_or_else(|| Failure::Protocol(format!("respuesta inválida: {}", line.trim())))?;
    let mut headers = Vec::new();
    loop {
        line.clear();
        if r.read_line(&mut line)? == 0 {
            return Err(Failure::Io(io::ErrorKind::UnexpectedEof.into()));
        }
        let l = line.trim_end();
        if l.is_empty() {
            return Ok((status, headers));
        }
        if let Some((k, v)) = l.split_once(':') {
            headers.push((k.trim().to_ascii_lowercase(), v.trim().to_owned()));
        }
        if headers.len() > 64 {
            return Err(Failure::Protocol("demasiados encabezados".into()));
        }
    }
}

const MAX_BODY: usize = 8 << 20;

fn read_body(
    r: &mut impl BufRead,
    headers: &[(String, String)],
) -> Result<(Vec<u8>, bool), Failure> {
    let get = |name: &str| {
        headers
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| v.as_str())
    };
    let close = get("connection").is_some_and(|c| c.eq_ignore_ascii_case("close"));
    if get("transfer-encoding").is_some_and(|t| t.eq_ignore_ascii_case("chunked")) {
        let mut body = Vec::new();
        loop {
            let mut size = String::new();
            r.read_line(&mut size)?;
            let n = usize::from_str_radix(size.trim().split(';').next().unwrap_or(""), 16)
                .map_err(|_| Failure::Protocol("trozo inválido".into()))?;
            if body.len() + n > MAX_BODY {
                return Err(Failure::Protocol("respuesta demasiado grande".into()));
            }
            let start = body.len();
            body.resize(start + n, 0);
            r.read_exact(&mut body[start..])?;
            let mut crlf = String::new();
            r.read_line(&mut crlf)?;
            if n == 0 {
                return Ok((body, close));
            }
        }
    }
    if let Some(n) = get("content-length").and_then(|n| n.parse::<usize>().ok()) {
        if n > MAX_BODY {
            return Err(Failure::Protocol("respuesta demasiado grande".into()));
        }
        let mut body = vec![0; n];
        r.read_exact(&mut body)?;
        return Ok((body, close));
    }
    let mut body = Vec::new();
    r.take(MAX_BODY as u64).read_to_end(&mut body)?;
    Ok((body, true))
}

/// One bridge, one kept-alive connection for requests. A request on a connection that went stale is
/// retried once on a new one.
pub struct Client {
    pub addr: SocketAddr,
    pub pin: Option<Pin>,
    pub timeout: Duration,
    conn: Option<BufReader<Stream>>,
    /// The fingerprint of the certificate of the last connection.
    pub seen: Option<Pin>,
}

impl Client {
    pub fn new(addr: SocketAddr, pin: Option<Pin>) -> Self {
        Self {
            addr,
            pin,
            timeout: Duration::from_secs(4),
            conn: None,
            seen: None,
        }
    }

    pub fn request(
        &mut self,
        method: &str,
        path: &str,
        key: Option<&str>,
        body: Option<&[u8]>,
    ) -> Result<Response, Failure> {
        let request = head(method, path, &self.addr.ip(), key, body, "application/json");
        let reused = self.conn.is_some();
        match self.once(&request) {
            Err(Failure::Io(_)) if reused => {
                self.conn = None;
                self.once(&request)
            }
            other => other,
        }
    }

    fn once(&mut self, request: &[u8]) -> Result<Response, Failure> {
        if self.conn.is_none() {
            let (stream, seen) = connect(self.addr, self.pin, self.timeout)?;
            self.seen = Some(seen);
            self.conn = Some(BufReader::new(stream));
        }
        let Some(conn) = self.conn.as_mut() else {
            return Err(Failure::Protocol("sin conexión".into()));
        };
        let result = (|| {
            conn.get_mut().write_all(request)?;
            conn.get_mut().flush()?;
            let (status, headers) = read_head(conn)?;
            let (body, close) = read_body(conn, &headers)?;
            Ok((Response { status, body }, close))
        })();
        match result {
            Ok((response, close)) => {
                if close {
                    self.conn = None;
                }
                Ok(response)
            }
            Err(e) => {
                self.conn = None;
                Err(e)
            }
        }
    }
}

/// The event stream (`/eventstream/clip/v2`): yields the `data` of each event as it comes.
pub struct Events {
    reader: Box<dyn BufRead + Send>,
    // Kept across calls: a read timeout may come in the middle of a line or an event.
    line: String,
    data: String,
}

impl Events {
    pub fn open(
        addr: SocketAddr,
        pin: Pin,
        key: &str,
        read_timeout: Duration,
    ) -> Result<Events, Failure> {
        let (mut stream, _) = connect(addr, Some(pin), Duration::from_secs(4))?;
        stream.sock.set_read_timeout(Some(read_timeout))?;
        let request = head(
            "GET",
            "/eventstream/clip/v2",
            &addr.ip(),
            Some(key),
            None,
            "text/event-stream",
        );
        stream.write_all(&request)?;
        stream.flush()?;
        let mut reader = BufReader::new(stream);
        let (status, headers) = read_head(&mut reader)?;
        if status != 200 {
            return Err(Failure::Protocol(format!("eventstream: {status}")));
        }
        let chunked = headers
            .iter()
            .any(|(k, v)| k == "transfer-encoding" && v.eq_ignore_ascii_case("chunked"));
        let reader: Box<dyn BufRead + Send> = if chunked {
            Box::new(BufReader::new(Dechunk {
                inner: reader,
                left: 0,
                done: false,
            }))
        } else {
            Box::new(reader)
        };
        Ok(Events {
            reader,
            line: String::new(),
            data: String::new(),
        })
    }

    /// The next event's data. `Ok(None)` when the stream ended. A read timeout is an `Io` error with
    /// `WouldBlock` or `TimedOut`: the stream is still good.
    pub fn next_event(&mut self) -> Result<Option<String>, Failure> {
        loop {
            if self.reader.read_line(&mut self.line)? == 0 {
                return Ok(None);
            }
            if !self.line.ends_with('\n') {
                continue;
            }
            let l = std::mem::take(&mut self.line);
            let l = l.trim_end_matches(['\r', '\n']);
            if l.is_empty() {
                if !self.data.is_empty() {
                    return Ok(Some(std::mem::take(&mut self.data)));
                }
                continue;
            }
            if let Some(d) = l.strip_prefix("data:") {
                if !self.data.is_empty() {
                    self.data.push('\n');
                }
                self.data.push_str(d.strip_prefix(' ').unwrap_or(d));
                if self.data.len() > MAX_BODY {
                    return Err(Failure::Protocol("evento demasiado grande".into()));
                }
            }
        }
    }
}

/// A chunked body as a plain reader.
struct Dechunk<R: BufRead> {
    inner: R,
    left: usize,
    done: bool,
}

impl<R: BufRead> Read for Dechunk<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if self.done {
            return Ok(0);
        }
        if self.left == 0 {
            let mut size = String::new();
            loop {
                size.clear();
                if self.inner.read_line(&mut size)? == 0 {
                    self.done = true;
                    return Ok(0);
                }
                if !size.trim().is_empty() {
                    break;
                }
            }
            self.left = usize::from_str_radix(size.trim().split(';').next().unwrap_or(""), 16)
                .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "trozo inválido"))?;
            if self.left == 0 {
                self.done = true;
                return Ok(0);
            }
        }
        let n = buf.len().min(self.left);
        let got = self.inner.read(&mut buf[..n])?;
        if got == 0 {
            self.done = true;
        }
        self.left -= got;
        if self.left == 0 {
            let mut crlf = [0u8; 2];
            let _ = self.inner.read_exact(&mut crlf);
        }
        Ok(got)
    }
}
