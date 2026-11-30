//! Philips Hue for the suite's lights ([`nu9ve-lights-v1`], §9): discovery by mDNS, pairing with the link
//! button, CLIP v2 reads and writes, and the SSE event stream. TLS to the bridge pins the certificate it
//! presented when it was paired; the handshake is always verified. No Entertainment (DTLS) here: L3.
//!
//! [`nu9ve-lights-v1`]: ../../../contracts/nu9ve-lights-v1.md

pub mod clip;
pub mod http;
pub mod mdns;

use http::{Client, Events, Failure, Pin};
use nu9ve_lights::{Change, Error, Notify, Protocol, Snapshot, Target, Update};
use serde_json::{Value, json};
use std::net::SocketAddr;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender, channel};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::Duration;

/// What `devicetype` says to the bridge: the bridge shows it in the Hue app's list of connected apps.
pub const DEVICE_TYPE: &str = "nu9ve#agent";

/// What the agent keeps of a paired bridge. The key is a secret: the keychain holds it, never a file.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Paired {
    pub bridge_id: String,
    pub key: String,
    /// The Entertainment key (L3), hex.
    pub client_key: Option<String>,
    pub pin: Pin,
}

/// What `GET /api/0/config` says without a key: who the bridge at an address is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Identity {
    pub bridge_id: String,
    pub model: Option<String>,
    pub name: Option<String>,
    pub firmware: Option<String>,
}

pub fn identify(addr: SocketAddr, pin: Option<Pin>) -> Result<(Identity, Pin), Error> {
    let mut c = Client::new(addr, pin);
    let r = c
        .request("GET", "/api/0/config", None, None)
        .map_err(Failure::into_error)?;
    let v: Value =
        serde_json::from_slice(&r.body).map_err(|_| Error::new("protocol", "config no es JSON"))?;
    let id = v["bridgeid"]
        .as_str()
        .map(str::to_ascii_lowercase)
        .filter(|i| i.len() == 16 && i.bytes().all(|b| b.is_ascii_hexdigit()))
        .ok_or_else(|| Error::new("protocol", "config sin bridgeid"))?;
    let text = |k: &str| v[k].as_str().map(str::to_owned);
    let seen = c
        .seen
        .ok_or_else(|| Error::new("protocol", "sin certificado"))?;
    Ok((
        Identity {
            bridge_id: id,
            model: text("modelid"),
            name: text("name"),
            firmware: text("swversion"),
        },
        seen,
    ))
}

/// Pairing: the person pressed the bridge's button (or is about to). `expected` is the bridge id the
/// discovery gave: a bridge at that address that says another id is refused. Returns the key and the pin.
pub fn pair(addr: SocketAddr, expected: &str) -> Result<Paired, Error> {
    let (identity, pin) = identify(addr, None)?;
    if identity.bridge_id != expected {
        return Err(Error::new(
            "not_found",
            "En esa dirección hay otro puente que el encontrado.",
        ));
    }
    // From here on, only that certificate.
    let mut c = Client::new(addr, Some(pin));
    let body = json!({"devicetype": DEVICE_TYPE, "generateclientkey": true}).to_string();
    let r = c
        .request("POST", "/api", None, Some(body.as_bytes()))
        .map_err(Failure::into_error)?;
    let v: Value = serde_json::from_slice(&r.body)
        .map_err(|_| Error::new("protocol", "respuesta de /api inválida"))?;
    let first = &v[0];
    if let Some(key) = first["success"]["username"].as_str() {
        return Ok(Paired {
            bridge_id: identity.bridge_id,
            key: key.to_owned(),
            client_key: first["success"]["clientkey"].as_str().map(str::to_owned),
            pin,
        });
    }
    if first["error"]["type"] == 101 {
        return Err(Error::new(
            "link_button",
            "Pulsa el botón del puente Hue y vuelve a intentar.",
        ));
    }
    Err(Error::new(
        "protocol",
        format!(
            "El puente no emparejó: {}",
            first["error"]["description"].as_str().unwrap_or("?")
        ),
    ))
}

/// A paired bridge as a protocol of the suite. It keeps one connection for requests and, while it lives,
/// a thread on the event stream that reconnects with a growing wait.
pub struct HueBridge {
    bridge_id: String,
    key: String,
    client: Mutex<Client>,
    index: clip::Index,
    events: Receiver<Result<String, Error>>,
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
    notify: Arc<Mutex<Option<Notify>>>,
}

impl HueBridge {
    pub fn new(addr: SocketAddr, paired: &Paired) -> Self {
        let (send, events) = channel();
        let stop = Arc::new(AtomicBool::new(false));
        let notify: Arc<Mutex<Option<Notify>>> = Arc::new(Mutex::new(None));
        let thread = {
            let (stop, key, pin) = (stop.clone(), paired.key.clone(), paired.pin);
            let sink = Sink {
                send,
                notify: notify.clone(),
            };
            std::thread::Builder::new()
                .name("nu9ve-hue events".into())
                .spawn(move || stream(addr, pin, &key, &stop, &sink))
                .ok()
        };
        Self {
            bridge_id: paired.bridge_id.clone(),
            key: paired.key.clone(),
            client: Mutex::new(Client::new(addr, Some(paired.pin))),
            index: clip::Index::default(),
            events,
            stop,
            thread,
            notify,
        }
    }

    fn call(&self, method: &str, path: &str, body: Option<&Value>) -> Result<Value, Error> {
        let bytes = body.map(Value::to_string);
        let mut c = self
            .client
            .lock()
            .map_err(|_| Error::new("protocol", "cliente"))?;
        let r = c
            .request(
                method,
                path,
                Some(&self.key),
                bytes.as_deref().map(str::as_bytes),
            )
            .map_err(Failure::into_error)?;
        let v: Value = serde_json::from_slice(&r.body).unwrap_or(Value::Null);
        match r.status {
            200..=299 => Ok(v),
            401 | 403 => Err(Error::new(
                "needs_pairing",
                "El puente ya no acepta la clave: hay que emparejar de nuevo.",
            )),
            404 => Err(Error::new("not_found", "El puente no tiene ese recurso.")),
            429 | 503 => Err(Error::new("rate_limited", "El puente pide ir más lento.")),
            s => Err(Error::new(
                "protocol",
                format!(
                    "El puente respondió {s}: {}",
                    v["errors"][0]["description"].as_str().unwrap_or("")
                ),
            )),
        }
    }
}

impl Drop for HueBridge {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

/// Where the event thread puts what it reads, and whom it wakes.
struct Sink {
    send: Sender<Result<String, Error>>,
    notify: Arc<Mutex<Option<Notify>>>,
}

impl Sink {
    fn send(&self, item: Result<String, Error>) -> Result<(), ()> {
        self.send.send(item).map_err(|_| ())?;
        let notify = self.notify.lock().ok().and_then(|n| n.clone());
        if let Some(n) = notify {
            n();
        }
        Ok(())
    }
}

/// The event stream's thread: each event's data, or an error once per failed connection.
fn stream(addr: SocketAddr, pin: Pin, key: &str, stop: &AtomicBool, send: &Sink) {
    let mut wait = Duration::from_millis(500);
    let mut first = true;
    while !stop.load(Ordering::SeqCst) {
        match Events::open(addr, pin, key, Duration::from_millis(500)) {
            Ok(mut events) => {
                wait = Duration::from_millis(500);
                // After a gap, read everything again: changes may have been missed.
                if !first
                    && send
                        .send(Ok("[{\"type\":\"resync\",\"data\":[{}]}]".into()))
                        .is_err()
                {
                    return;
                }
                first = false;
                loop {
                    if stop.load(Ordering::SeqCst) {
                        return;
                    }
                    match events.next_event() {
                        Ok(Some(data)) => {
                            if send.send(Ok(data)).is_err() {
                                return;
                            }
                        }
                        Ok(None) => break,
                        Err(Failure::Io(e))
                            if matches!(
                                e.kind(),
                                std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut
                            ) => {}
                        Err(e) => {
                            let _ = send.send(Err(e.into_error()));
                            break;
                        }
                    }
                }
            }
            Err(e) => {
                if send.send(Err(e.into_error())).is_err() {
                    return;
                }
            }
        }
        // Wait, in short steps so a stop is quick.
        let mut left = wait;
        while !left.is_zero() && !stop.load(Ordering::SeqCst) {
            let step = left.min(Duration::from_millis(100));
            std::thread::sleep(step);
            left -= step;
        }
        wait = (wait * 2).min(Duration::from_secs(30));
    }
}

impl Protocol for HueBridge {
    fn name(&self) -> &str {
        "hue"
    }

    fn snapshot(&mut self) -> Result<Snapshot, Error> {
        let mut resources = clip::Resources::new();
        for t in clip::TYPES {
            let v = self.call("GET", &format!("/clip/v2/resource/{t}"), None)?;
            resources.insert(
                t.to_owned(),
                v["data"].as_array().cloned().unwrap_or_default(),
            );
        }
        let (snap, index) = clip::snapshot(&self.bridge_id, &resources);
        self.index = index;
        Ok(snap)
    }

    fn apply(&mut self, change: &Change) -> Result<(), Error> {
        let path = match &change.target {
            Target::Fixture(id) => {
                let native = id
                    .strip_prefix("hue:")
                    .ok_or_else(|| Error::new("not_found", "No es una luz de Hue."))?;
                format!("/clip/v2/resource/light/{native}")
            }
            Target::Group(id) => {
                let native =
                    self.index.grouped_light.get(id).ok_or_else(|| {
                        Error::new("not_found", "Ese grupo no se pone de una vez.")
                    })?;
                format!("/clip/v2/resource/grouped_light/{native}")
            }
        };
        self.call(
            "PUT",
            &path,
            Some(&clip::body(&change.state, change.transition_ms)),
        )
        .map(|_| ())
    }

    fn recall(&mut self, scene: &str, transition_ms: u32) -> Result<(), Error> {
        let native = scene
            .strip_prefix("hue:scene:")
            .ok_or_else(|| Error::new("not_found", "No es una escena de Hue."))?;
        self.call(
            "PUT",
            &format!("/clip/v2/resource/scene/{native}"),
            Some(&clip::recall(transition_ms)),
        )
        .map(|_| ())
    }

    fn notify(&mut self, notify: Notify) {
        if let Ok(mut n) = self.notify.lock() {
            *n = Some(notify);
        }
    }

    fn updates(&mut self, wait: Duration) -> Result<Vec<Update>, Error> {
        let mut out = Vec::new();
        let mut next = self.events.recv_timeout(wait);
        loop {
            match next {
                Ok(Ok(data)) => out.extend(clip::updates(&data, &self.index)),
                Ok(Err(e)) => {
                    if out.is_empty() {
                        return Err(e);
                    }
                    break;
                }
                Err(RecvTimeoutError::Timeout) => break,
                Err(RecvTimeoutError::Disconnected) => {
                    return Err(Error::unreachable("El hilo de eventos del puente terminó."));
                }
            }
            next = self.events.try_recv().map_err(|e| match e {
                std::sync::mpsc::TryRecvError::Empty => RecvTimeoutError::Timeout,
                std::sync::mpsc::TryRecvError::Disconnected => RecvTimeoutError::Disconnected,
            });
        }
        Ok(out)
    }
}
