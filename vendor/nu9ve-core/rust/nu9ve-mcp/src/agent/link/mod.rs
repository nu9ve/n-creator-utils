//! nu9ve-link-v1: the channel between the agents of two paired machines. Offers published by apps
//! (`link_offer`), the TLS server that answers `hello`, `exchange`, `offers` and `fetch` to paired devices
//! only, the client side of those requests, the local link socket that passes a `fetch` on to the app that
//! asked for it, and Bonjour on macOS and Windows. Nothing here writes, deletes or runs anything on the other machine;
//! the bytes of a fetch are never stored by the agent.
//!
//! Files in the agent folder, under `link/`: `offers.json` (this machine's offers, with their roots),
//! `addresses.json` (addresses the person wrote), `seen.json` (addresses Bonjour found), `since.json` (the
//! last exchange `seq` taken from each peer), `account.json` (the peers by the account, [`account`]) and
//! `listen.json` (the port served now).

pub(super) mod account;
#[cfg(target_os = "macos")]
mod bonjour;
#[cfg(windows)]
#[path = "bonjour_windows.rs"]
mod bonjour;
mod tls;

use super::serve::log;
use super::{Agent, device_like, locked, read_json, write_json};
use nu9ve_engine::RpcError;
use nu9ve_link::{Refused, error as frame_error, ok as frame_ok, read_frame, write_frame};
use rustls::{ClientConnection, ServerConnection, StreamOwned};
use serde_json::{Map, Value, json};
use std::collections::HashMap;
use std::fs;
use std::io::{self, Read, Write};
use std::net::{TcpListener, TcpStream, ToSocketAddrs};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::Duration;

pub(super) const CAPABILITY: &str = "link_v1";
pub(super) const METHODS: [&str; 8] = [
    "link_offer",
    "link_withdraw",
    "link_offers",
    "link_peers",
    "link_address",
    "link_remote",
    "link_sync",
    "link_account",
];

const CONNECT: Duration = Duration::from_secs(4);
/// The offers of an app come one after another: the peers hear of them once, when they settle.
const SETTLE: Duration = Duration::from_secs(1);
/// The local notice of §6: what the paired machines offer, or which of them are here, may have changed. No data.
const NOTICE: &str = "app.nu9ve.link.changed";
/// Pages of one `exchange` pull, at most: 64 × 8 MiB.
const MAX_PAGES: usize = 64;

pub(super) fn owns(method: &str) -> bool {
    METHODS.contains(&method)
}

fn invalid(message: impl Into<String>) -> RpcError {
    RpcError::new("invalid_params", message)
}

fn failed(e: io::Error) -> RpcError {
    RpcError::new("internal_error", e.to_string())
}

fn refused(r: Refused) -> RpcError {
    RpcError::new(r.code, r.message)
}

/// What the link needs of the agent, without holding it: its folder, identity and key.
pub(super) struct Link {
    dir: PathBuf,
    device_id: String,
    device_file: PathBuf,
    secret: [u8; 32],
    public: [u8; 32],
    changed: Changed,
}

/// Raised when this machine's offers change; the serving agent's thread tells the peers (§3 `changed`).
#[derive(Default)]
struct Changed {
    raised: Mutex<bool>,
    wake: Condvar,
}

impl Changed {
    fn raise(&self) {
        if let Ok(mut raised) = self.raised.lock() {
            *raised = true;
        }
        self.wake.notify_all();
    }

    /// Waits for a change and lowers it. `false` when the service stopped.
    fn wait(&self, stop: &AtomicBool) -> bool {
        let Ok(raised) = self.raised.lock() else {
            return false;
        };
        let Ok(mut raised) = self
            .wake
            .wait_while(raised, |r| !*r && !stop.load(Ordering::SeqCst))
        else {
            return false;
        };
        *raised = false;
        !stop.load(Ordering::SeqCst)
    }
}

impl Link {
    pub(super) fn of(agent: &Agent) -> Self {
        Self {
            dir: agent.dir.clone(),
            device_id: agent.device_id().to_owned(),
            device_file: agent.device_file.clone(),
            secret: agent.key.secret(),
            public: agent.key.public(),
            changed: Changed::default(),
        }
    }

    /// Tells the apps of this machine to read the peers again. In QA it is counted in a file instead: the notice
    /// would reach the person's own apps.
    pub(super) fn notice(&self) {
        if super::qa() {
            let path = self.file("notices.qa.json");
            let n = read_json(&path).ok().flatten().and_then(|v| v.as_u64());
            let _ = write_json(&path, &json!(n.unwrap_or(0) + 1));
            return;
        }
        super::sync::post(NOTICE);
    }

    /// §3 `changed` to every paired machine with an address. One that is away hears nothing: its agent gives the
    /// notice itself when it wakes or comes back to the network.
    fn tell_peers(&self) {
        for id in tls::paired(&self.dir).into_keys() {
            if self.address_of(&id).is_none() {
                continue;
            }
            let told = self
                .connect(&id)
                .and_then(|mut s| Self::ask(&mut s, &json!({"v": 1, "method": "changed"})));
            // `unknown_method` is an agent from before; the others, a machine that is not here now.
            if let Err(e) = told
                && !matches!(e.code, "unreachable" | "unknown_method")
            {
                log(&format!("link: notice to {id}: {e}"));
            }
        }
    }

    fn file(&self, name: &str) -> PathBuf {
        self.dir.join("link").join(name)
    }

    fn name(&self) -> Value {
        fs::read(&self.device_file)
            .ok()
            .and_then(|bytes| {
                match nu9ve_device::state(Some(&bytes), nu9ve_device::platform_id().as_deref()) {
                    nu9ve_device::State::Ok(d) => Some(d["name"].clone()),
                    _ => None,
                }
            })
            .unwrap_or(Value::Null)
    }

    fn exchange_root(&self) -> Option<PathBuf> {
        read_json(&self.dir.join("config.json"))
            .ok()
            .flatten()
            .and_then(|c| c["exchange"].as_str().map(PathBuf::from))
    }

    // ---- offers (§4) ----------------------------------------------------------------------------------

    /// The offers in `offers.json` that have not expired.
    fn live_offers(&self) -> Vec<Value> {
        let now = nu9ve_link::utc_text(nu9ve_device::unix_now());
        read_json(&self.file("offers.json"))
            .ok()
            .flatten()
            .and_then(|v| v["offers"].as_array().cloned())
            .unwrap_or_default()
            .into_iter()
            .filter(|o| o["expires_at"].as_str().is_some_and(|t| t > now.as_str()))
            .collect()
    }

    fn offer(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let app = args
            .get("app")
            .and_then(Value::as_str)
            .filter(|a| nu9ve_link::valid_app(a))
            .ok_or_else(|| invalid("app es el nombre de una app (^[a-z][a-z0-9-]{0,31}$)."))?;
        let root = args
            .get("root")
            .and_then(Value::as_str)
            .ok_or_else(|| invalid("root es una ruta absoluta."))?;
        let root = nu9ve_link::resolve_root(Path::new(root)).map_err(refused)?;
        let ttl = match args.get("expires_in") {
            None => nu9ve_link::DEFAULT_TTL,
            Some(v) => v
                .as_u64()
                .filter(|s| (1..=nu9ve_link::MAX_TTL).contains(s))
                .ok_or_else(|| invalid("expires_in va de 1 s a 7 días."))?,
        };
        let list = args
            .get("files")
            .and_then(Value::as_array)
            .filter(|l| (1..=nu9ve_link::MAX_FILES).contains(&l.len()))
            .ok_or_else(|| invalid("files es una lista de 1 a 10 000 archivos."))?;
        let mut files = Vec::with_capacity(list.len());
        let mut seen = std::collections::HashSet::new();
        for item in list {
            let Some(entry) = item.as_object() else {
                return Err(invalid("cada archivo es {path, sha256?}."));
            };
            if entry.keys().any(|k| k != "path" && k != "sha256") {
                return Err(invalid("cada archivo es {path, sha256?}."));
            }
            let path = entry
                .get("path")
                .and_then(Value::as_str)
                .unwrap_or_default();
            if let Some(problem) = nu9ve_link::path_problem(path) {
                return Err(invalid(format!("{path}: {problem}")));
            }
            if !seen.insert(path.to_owned()) {
                return Err(invalid(format!("{path}: repetida")));
            }
            let found = nu9ve_link::locate(&root, path).map_err(|r| {
                RpcError::new(
                    if r.code == "changed" {
                        "not_found"
                    } else {
                        r.code
                    },
                    format!("{path}: {}", r.message),
                )
            })?;
            let mut file = json!({"path": path, "bytes": found.bytes, "modified": found.modified});
            if let Some(sha) = entry.get("sha256") {
                if !sha.as_str().is_some_and(nu9ve_link::valid_sha256) {
                    return Err(invalid(format!("{path}: sha256 son 64 hex en minúscula")));
                }
                file["sha256"] = sha.clone();
            }
            files.push(file);
        }
        let now = nu9ve_device::unix_now();
        let id = nu9ve_json::hex(
            &nu9ve_json::random_bytes::<16>()
                .map_err(|e| RpcError::new("internal_error", e.message))?,
        );
        let offer = json!({"app": app, "offer_id": id, "root": root, "files": files,
            "created_at": nu9ve_link::utc_text(now), "expires_at": nu9ve_link::utc_text(now + ttl as i64)});
        locked(&self.dir, || {
            let mut all = self.live_offers();
            all.push(offer.clone());
            write_json(&self.file("offers.json"), &json!({"offers": all}))
        })
        .map_err(failed)?;
        self.changed.raise();
        Ok(offer)
    }

    fn withdraw(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let id = args
            .get("offer_id")
            .and_then(Value::as_str)
            .ok_or_else(|| invalid("offer_id."))?;
        let removed = locked(&self.dir, || {
            let mut all = self.live_offers();
            let before = all.len();
            all.retain(|o| o["offer_id"] != id);
            write_json(&self.file("offers.json"), &json!({"offers": all}))?;
            Ok(before != all.len())
        })
        .map_err(failed)?;
        if removed {
            self.changed.raise();
        }
        Ok(json!({"offer_id": id, "withdrawn": removed}))
    }

    fn local_offers(&self, args: &Map<String, Value>) -> Value {
        let app = args.get("app").and_then(Value::as_str);
        let list: Vec<Value> = self
            .live_offers()
            .into_iter()
            .filter(|o| app.is_none_or(|a| o["app"] == a))
            .collect();
        json!({"offers": list})
    }

    // ---- addresses (§1) -------------------------------------------------------------------------------

    /// Where a paired device is reached: the address the person wrote, else the one Bonjour found.
    fn address_of(&self, device: &str) -> Option<(String, &'static str)> {
        if let Some(a) = read_json(&self.file("addresses.json"))
            .ok()
            .flatten()
            .and_then(|v| v[device].as_str().map(str::to_owned))
        {
            return Some((a, "manual"));
        }
        read_json(&self.file("seen.json"))
            .ok()
            .flatten()
            .and_then(|v| v[device]["address"].as_str().map(str::to_owned))
            .map(|a| (a, "bonjour"))
    }

    fn set_address(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let device = args
            .get("device")
            .and_then(Value::as_str)
            .filter(|d| device_like(d))
            .ok_or_else(|| invalid("device es un device_id."))?;
        let address = match args.get("address") {
            None | Some(Value::Null) => None,
            Some(Value::String(a)) if !a.is_empty() && a.len() <= 255 => Some(
                if a.rsplit_once(':')
                    .is_some_and(|(_, p)| p.parse::<u16>().is_ok())
                {
                    a.clone()
                } else {
                    format!("{a}:{}", nu9ve_link::PORT)
                },
            ),
            Some(_) => return Err(invalid("address es host:puerto, o null.")),
        };
        locked(&self.dir, || {
            let path = self.file("addresses.json");
            let mut all = read_json(&path)?.unwrap_or_else(|| json!({}));
            match &address {
                Some(a) => all[device] = json!(a),
                None => {
                    if let Some(m) = all.as_object_mut() {
                        m.remove(device);
                    }
                }
            }
            write_json(&path, &all)
        })
        .map_err(failed)?;
        Ok(json!({"device": device, "address": address}))
    }

    fn peers(&self) -> Value {
        let mut ids: Vec<String> = tls::paired(&self.dir).into_keys().collect();
        ids.sort();
        let account = account::known(&self.dir);
        let list: Vec<Value> = ids
            .iter()
            .map(|id| {
                let (address, source) = self
                    .address_of(id)
                    .map_or((Value::Null, Value::Null), |(a, s)| (json!(a), json!(s)));
                let by = account.get(id);
                json!({"device_id": id, "address": address, "source": source,
                    "paired_by": if by.is_some() { "account" } else { "person" },
                    "key_thumbprint": by.map_or(Value::Null, |v| v["key_thumbprint"].clone()),
                    "name_untrusted": by.map_or(Value::Null, |v| v["name"].clone())})
            })
            .collect();
        json!({"peers": list})
    }

    // ---- the client side ------------------------------------------------------------------------------

    /// A TLS connection to a paired device, by the address it is reached at.
    fn connect(&self, device: &str) -> Result<StreamOwned<ClientConnection, TcpStream>, Refused> {
        let paired = tls::paired(&self.dir);
        let Some(key) = paired.get(device).copied() else {
            return Err(Refused::new("not_paired", "that device is not paired"));
        };
        let Some((address, _)) = self.address_of(device) else {
            return Err(Refused::new("unreachable", "no address for that device"));
        };
        let addrs: Vec<_> = address
            .to_socket_addrs()
            .map_err(|e| Refused::new("unreachable", format!("{address}: {e}")))?
            .collect();
        let mut last = format!("{address}: no address");
        let mut tcp = None;
        for addr in addrs {
            match TcpStream::connect_timeout(&addr, CONNECT) {
                Ok(s) => {
                    tcp = Some(s);
                    break;
                }
                Err(e) => last = format!("{addr}: {e}"),
            }
        }
        let Some(mut tcp) = tcp else {
            return Err(Refused::new("unreachable", last));
        };
        let idle = Some(Duration::from_secs(nu9ve_link::IDLE_SECS));
        let _ = tcp.set_read_timeout(idle);
        let _ = tcp.set_write_timeout(idle);
        let _ = tcp.set_nodelay(true);
        let config = tls::client(&self.secret, &self.public, key)
            .map_err(|e| Refused::new("refused", e.to_string()))?;
        let name = rustls::pki_types::ServerName::try_from(tls::SERVER_NAME)
            .map_err(|e| Refused::new("refused", e.to_string()))?;
        let mut conn = ClientConnection::new(config, name)
            .map_err(|e| Refused::new("refused", e.to_string()))?;
        while conn.is_handshaking() {
            conn.complete_io(&mut tcp)
                .map_err(|e| Refused::new("refused", e.to_string()))?;
        }
        Ok(StreamOwned::new(conn, tcp))
    }

    /// One request and its one-frame reply.
    fn ask(
        stream: &mut StreamOwned<ClientConnection, TcpStream>,
        request: &Value,
    ) -> Result<Value, Refused> {
        write_frame(stream, request).map_err(|e| lost(&e))?;
        let reply = read_frame(stream, nu9ve_link::MAX_REPLY)
            .map_err(|e| lost(&e))?
            .ok_or_else(|| Refused::new("refused", "the peer closed the connection"))?;
        if reply["ok"] == true {
            Ok(reply["data"].clone())
        } else {
            Err(Refused {
                code: known_code(reply["error"]["code"].as_str().unwrap_or_default()),
                message: reply["error"]["message"]
                    .as_str()
                    .unwrap_or_default()
                    .to_owned(),
            })
        }
    }

    fn device_arg(args: &Map<String, Value>) -> Result<&str, RpcError> {
        args.get("device")
            .and_then(Value::as_str)
            .filter(|d| device_like(d))
            .ok_or_else(|| invalid("device es un device_id."))
    }

    /// `hello` and `offers` of a peer. What comes from it is observed text (§7).
    fn remote(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let device = Self::device_arg(args)?;
        let mut stream = self.connect(device).map_err(refused)?;
        let hello = Self::ask(&mut stream, &json!({"v": 1, "method": "hello"})).map_err(refused)?;
        let mut request = json!({"v": 1, "method": "offers"});
        if let Some(app) = args.get("app") {
            request["app"] = app.clone();
        }
        let offers = Self::ask(&mut stream, &request).map_err(refused)?;
        let offers: Vec<Value> = offers["offers"]
            .as_array()
            .cloned()
            .unwrap_or_default()
            .into_iter()
            .filter(|o| nu9ve_link::offer_problem(o).is_none())
            .collect();
        Ok(json!({"device_id": device, "hello_untrusted": hello, "offers_untrusted": offers}))
    }

    /// §3 `exchange`: takes the records of a peer newer than the last taken, into this machine's copy of
    /// the exchange folder (`devices/<peer>/`). The caller reads them with the usual rules.
    pub(super) fn pull_exchange(&self, device: &str) -> Result<Value, Refused> {
        let root = self
            .exchange_root()
            .ok_or_else(|| Refused::new("invalid_params", "no exchange folder here"))?;
        let folder = root.join("devices").join(device);
        let since_file = self.file("since.json");
        let mut since = if folder.join("device.json").is_file() {
            read_json(&since_file)
                .ok()
                .flatten()
                .and_then(|v| v[device].as_u64())
                .unwrap_or(0)
        } else {
            0
        };
        let mut stream = self.connect(device)?;
        let mut taken = 0usize;
        for _ in 0..MAX_PAGES {
            let page = Self::ask(
                &mut stream,
                &json!({"v": 1, "method": "exchange", "since": since}),
            )?;
            if page["device_id"] != device {
                return Err(Refused::new("refused", "the page is of another device"));
            }
            let items = page["items"].as_array().cloned().unwrap_or_default();
            taken += store_items(&folder, device, &items)
                .map_err(|e| Refused::new("read_failed", e.to_string()))?;
            if let Some(max) = items.iter().filter_map(|i| i["seq"].as_u64()).max() {
                since = since.max(max);
            }
            if page["more"] != true || items.is_empty() {
                break;
            }
        }
        locked(&self.dir, || {
            let mut all = read_json(&since_file)?.unwrap_or_else(|| json!({}));
            all[device] = json!(since);
            write_json(&since_file, &all)
        })
        .map_err(|e| Refused::new("read_failed", e.to_string()))?;
        Ok(json!({"device_id": device, "records": taken, "since": since}))
    }

    /// `pull_exchange` of every paired device with an address. Errors are logged, never fatal.
    pub(super) fn pull_all(&self) -> Vec<Value> {
        if self.exchange_root().is_none() {
            return Vec::new();
        }
        let mut out = Vec::new();
        for id in tls::paired(&self.dir).into_keys() {
            if self.address_of(&id).is_none() {
                continue;
            }
            match self.pull_exchange(&id) {
                Ok(v) => out.push(v),
                Err(e) => log(&format!("link exchange from {id}: {e}")),
            }
        }
        out
    }

    // ---- the server side (§3) -------------------------------------------------------------------------

    fn hello(&self) -> Value {
        let mut apps = Map::new();
        for offer in self.live_offers() {
            if let Some(app) = offer["app"].as_str() {
                let n = apps.get(app).and_then(Value::as_u64).unwrap_or(0);
                apps.insert(app.to_owned(), json!(n + 1));
            }
        }
        json!({"link": nu9ve_link::CONTRACT, "device_id": self.device_id, "name": self.name(),
            "agent_version": super::install::VERSION, "apps": apps})
    }

    fn offers_shown(&self, app: Option<&str>) -> Value {
        let list: Vec<Value> = self
            .live_offers()
            .into_iter()
            .filter(|o| app.is_none_or(|a| o["app"] == a))
            .map(|mut o| {
                if let Some(m) = o.as_object_mut() {
                    m.remove("root");
                }
                o
            })
            .collect();
        json!({"offers": list})
    }

    /// One page of this machine's exchange records newer than `since`, in `seq` order.
    fn exchange_page(&self, since: u64) -> Value {
        let mut items: Vec<(u64, String, String)> = Vec::new();
        if let Some(root) = self.exchange_root() {
            let folder = root.join("devices").join(&self.device_id);
            for file in super::files_of(&folder) {
                let Some(bytes) = super::read_capped(&folder.join(&file), nu9ve_exchange::MAX_JSON)
                else {
                    continue;
                };
                let lines: Vec<&[u8]> = if file.ends_with(".ndjson") {
                    bytes
                        .split(|b| *b == b'\n')
                        .filter(|l| !l.is_empty())
                        .collect()
                } else {
                    vec![bytes.as_slice()]
                };
                for line in lines {
                    let Ok(text) = std::str::from_utf8(line) else {
                        continue;
                    };
                    let seq = serde_json::from_str::<Value>(text)
                        .ok()
                        .and_then(|r| r["seq"].as_u64());
                    if let Some(seq) = seq.filter(|s| *s > since) {
                        items.push((seq, file.clone(), text.trim_end().to_owned()));
                    }
                }
            }
        }
        items.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
        let mut page = Vec::new();
        let mut size = 0usize;
        let mut more = false;
        for (seq, path, text) in items {
            if !page.is_empty() && size + text.len() > nu9ve_link::PAGE {
                more = true;
                break;
            }
            size += text.len();
            page.push(json!({"path": path, "seq": seq, "text": text}));
        }
        let last = read_json(&self.dir.join("state.json"))
            .ok()
            .flatten()
            .and_then(|s| s["seq"].as_u64())
            .unwrap_or(0);
        json!({"device_id": self.device_id, "last_seq": last, "items": page, "more": more})
    }

    /// Answers the requests of one authenticated peer until it closes or goes idle.
    fn serve_peer<S: Read + Write>(&self, stream: &mut S) -> io::Result<()> {
        while let Some(request) = read_frame(stream, nu9ve_link::MAX_REQUEST)? {
            if let Some(code) = nu9ve_link::request_problem(&request) {
                write_frame(stream, &frame_error(code, "see nu9ve-link-v1 §3"))?;
                continue;
            }
            match request["method"].as_str().unwrap_or_default() {
                "hello" => write_frame(stream, &frame_ok(self.hello()))?,
                "changed" => {
                    self.notice();
                    write_frame(stream, &frame_ok(json!({})))?;
                }
                "offers" => write_frame(
                    stream,
                    &frame_ok(self.offers_shown(request["app"].as_str())),
                )?,
                "exchange" => write_frame(
                    stream,
                    &frame_ok(self.exchange_page(request["since"].as_u64().unwrap_or(0))),
                )?,
                _ => {
                    let id = request["offer_id"].as_str().unwrap_or_default();
                    let path = request["path"].as_str().unwrap_or_default();
                    let offer = self.live_offers().into_iter().find(|o| o["offer_id"] == id);
                    let file = offer.as_ref().and_then(|o| {
                        o["files"]
                            .as_array()?
                            .iter()
                            .find(|f| f["path"] == path)
                            .cloned()
                    });
                    match (offer, file) {
                        (Some(offer), Some(file)) => nu9ve_link::serve_fetch(
                            Path::new(offer["root"].as_str().unwrap_or_default()),
                            &file,
                            request["offset"].as_u64().unwrap_or(0),
                            request["length"].as_u64(),
                            stream,
                        )?,
                        _ => write_frame(
                            stream,
                            &frame_error("not_offered", "not in a live offer of this machine"),
                        )?,
                    }
                }
            }
        }
        Ok(())
    }
}

/// An error on a connection after the handshake. In TLS 1.3 the client ends its handshake before the server
/// checks the client's key, so a server that does not take this device answers the first request with an
/// alert: that is `refused`, like a failed handshake. Anything else lost the peer.
fn lost(e: &io::Error) -> Refused {
    let tls = e
        .get_ref()
        .is_some_and(|inner| inner.downcast_ref::<rustls::Error>().is_some());
    Refused::new(if tls { "refused" } else { "unreachable" }, e.to_string())
}

/// A §8 code as this side names it; anything else a peer says is `refused`.
fn known_code(code: &str) -> &'static str {
    const CODES: [&str; 10] = [
        "unknown_method",
        "invalid_params",
        "not_offered",
        "outside_root",
        "changed",
        "range",
        "read_failed",
        "not_paired",
        "unreachable",
        "refused",
    ];
    CODES.into_iter().find(|c| *c == code).unwrap_or("refused")
}

/// Writes the records of a page into `folder` (this machine's copy of the peer's folder): a `.json` when
/// its `seq` is newer than the one there, the lines of an `.ndjson` merged by `seq`. Only file names of
/// exchange §1 and records of that device. Returns how many records were new.
fn store_items(folder: &Path, device: &str, items: &[Value]) -> io::Result<usize> {
    let mut lines: HashMap<String, Vec<(u64, String)>> = HashMap::new();
    let mut taken = 0;
    for item in items {
        let (Some(path), Some(seq), Some(text)) = (
            item["path"].as_str(),
            item["seq"].as_u64(),
            item["text"].as_str(),
        ) else {
            continue;
        };
        if !exchange_path(path) || text.contains('\n') {
            continue;
        }
        let Ok(record) = serde_json::from_str::<Value>(text) else {
            continue;
        };
        if record["device_id"] != device || record["seq"].as_u64() != Some(seq) {
            continue;
        }
        if path.ends_with(".ndjson") {
            lines
                .entry(path.to_owned())
                .or_default()
                .push((seq, text.to_owned()));
            continue;
        }
        let target = folder.join(path);
        let current = super::read_capped(&target, nu9ve_exchange::MAX_JSON)
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
            .and_then(|r| r["seq"].as_u64());
        if current.is_some_and(|c| c >= seq) {
            continue;
        }
        if let Some(parent) = target.parent() {
            fs::create_dir_all(parent)?;
        }
        nu9ve_fs::atomic_write_with(&target, text.as_bytes(), nu9ve_fs::SyncMode::Plain)?;
        taken += 1;
    }
    for (path, new) in lines {
        let target = folder.join(&path);
        let mut all: Vec<(u64, String)> = super::read_capped(&target, nu9ve_exchange::MAX_JSON)
            .map(|b| {
                b.split(|c| *c == b'\n')
                    .filter_map(|l| {
                        let text = std::str::from_utf8(l).ok()?;
                        let seq = serde_json::from_str::<Value>(text).ok()?["seq"].as_u64()?;
                        Some((seq, text.to_owned()))
                    })
                    .collect()
            })
            .unwrap_or_default();
        for (seq, text) in new {
            if !all.iter().any(|(s, _)| *s == seq) {
                all.push((seq, text));
                taken += 1;
            }
        }
        all.sort_by_key(|(s, _)| *s);
        let mut bytes = Vec::new();
        for (_, text) in all {
            bytes.extend_from_slice(text.as_bytes());
            bytes.push(b'\n');
        }
        if let Some(parent) = target.parent() {
            fs::create_dir_all(parent)?;
        }
        nu9ve_fs::atomic_write_with(&target, &bytes, nu9ve_fs::SyncMode::Plain)?;
    }
    Ok(taken)
}

/// Exchange §1: the files a machine's folder may hold.
fn exchange_path(path: &str) -> bool {
    if super::OWN_FILES.contains(&path) {
        return true;
    }
    if let Some(app) = path
        .strip_prefix("catalog/")
        .and_then(|f| f.strip_suffix(".json"))
    {
        return super::suite::valid_app(app);
    }
    if let Some(rest) = path.strip_prefix("apps/")
        && let Some((app, name)) = rest.split_once('/')
    {
        return super::suite::valid_app(app)
            && (super::trade::app_file(name, ".json") || super::trade::app_file(name, ".ndjson"));
    }
    false
}

/// A link method, as an app calls it. `link_sync` returns what it pulled; the caller reads it after.
pub(super) fn method(
    link: &Link,
    name: &str,
    args: &Map<String, Value>,
) -> Result<Value, RpcError> {
    match name {
        "link_offer" => link.offer(args),
        "link_withdraw" => link.withdraw(args),
        "link_offers" => Ok(link.local_offers(args)),
        "link_peers" => Ok(link.peers()),
        "link_address" => link.set_address(args),
        "link_remote" => link.remote(args),
        "link_sync" => match args.get("device") {
            Some(_) => {
                let device = Link::device_arg(args)?;
                link.pull_exchange(device)
                    .map(|v| json!({"pulled": [v]}))
                    .map_err(refused)
            }
            None => Ok(json!({"pulled": link.pull_all()})),
        },
        "link_account" => account::method(link, args),
        _ => Err(RpcError::new("unknown_method", "No hay ese método.")),
    }
}

// ---- the service -------------------------------------------------------------------------------------

/// The link while the agent serves: the TLS listener, the local link socket and Bonjour. Dropping it
/// stops accepting.
pub(super) struct Service {
    pub(super) link: Arc<Link>,
    pub(super) port: u16,
    /// The path of the socket, or the name of the pipe on Windows.
    pub(super) socket: Option<String>,
    stop: Arc<AtomicBool>,
    #[cfg(windows)]
    _local: Option<nu9ve_ipc::pipe::StreamServer>,
    #[cfg(any(target_os = "macos", windows))]
    _bonjour: Option<bonjour::Bonjour>,
}

impl Drop for Service {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        self.link.changed.wake.notify_all();
        if cfg!(unix)
            && let Some(s) = &self.socket
        {
            let _ = fs::remove_file(s);
        }
        let _ = fs::remove_file(self.link.file("listen.json"));
    }
}

/// Where the listener binds: `NU9VE_LINK_BIND` (`host:port`), else every interface on the §1 port; in QA,
/// only 127.0.0.1 on a free port.
fn bind_address() -> String {
    if let Ok(over) = std::env::var("NU9VE_LINK_BIND") {
        return over;
    }
    if super::qa() {
        "127.0.0.1:0".into()
    } else {
        format!("0.0.0.0:{}", nu9ve_link::PORT)
    }
}

/// Bonjour runs out of QA, and in QA only when `NU9VE_LINK_BONJOUR=1`; `NU9VE_LINK_BONJOUR=0` turns it off.
#[cfg(any(target_os = "macos", windows))]
fn bonjour_on() -> bool {
    match std::env::var("NU9VE_LINK_BONJOUR").as_deref() {
        Ok("1") => true,
        Ok("0") => false,
        _ => !super::qa(),
    }
}

/// §1: a device that Bonjour found, kept by its host name and port if it is paired and announces the fingerprint
/// paired for it. Whether it is that device.
#[cfg(any(target_os = "macos", windows))]
fn note(
    link: &Link,
    name: &str,
    host: &str,
    port: u16,
    id: Option<&str>,
    fingerprint: Option<&str>,
) -> bool {
    let Some(key) = tls::paired(&link.dir).get(name).copied() else {
        return false;
    };
    if id != Some(name) || fingerprint != Some(&nu9ve_exchange::fingerprint(&key)) {
        return false;
    }
    let address = format!("{host}:{port}");
    let path = link.file("seen.json");
    let saved = locked(&link.dir, || {
        let mut all = read_json(&path)?.unwrap_or_else(|| json!({}));
        if all[name]["address"] == address.as_str() {
            return Ok(false);
        }
        all[name] = json!({"address": address, "at": nu9ve_device::now_utc()});
        write_json(&path, &all).map(|()| true)
    });
    if let Ok(true) = saved {
        log(&format!("link: {name} is at {address}"));
    }
    true
}

/// When the list of pairs was last written.
#[cfg(any(target_os = "macos", windows))]
fn pairs_at(link: &Link) -> Option<std::time::SystemTime> {
    fs::metadata(link.dir.join("paired.json"))
        .and_then(|m| m.modified())
        .ok()
}

/// Counts of the connections served now, in all and by peer (§7).
#[derive(Default)]
struct Slots {
    all: AtomicUsize,
    by_peer: Mutex<HashMap<String, usize>>,
}

impl Slots {
    fn take_peer(&self, id: &str) -> bool {
        let Ok(mut map) = self.by_peer.lock() else {
            return false;
        };
        let n = map.entry(id.to_owned()).or_insert(0);
        if *n >= nu9ve_link::PER_PEER {
            return false;
        }
        *n += 1;
        true
    }

    fn give_peer(&self, id: &str) {
        if let Ok(mut map) = self.by_peer.lock()
            && let Some(n) = map.get_mut(id)
        {
            *n = n.saturating_sub(1);
        }
    }
}

fn accept_one(link: &Link, config: Arc<rustls::ServerConfig>, mut tcp: TcpStream, slots: &Slots) {
    let idle = Some(Duration::from_secs(nu9ve_link::IDLE_SECS));
    let _ = tcp.set_read_timeout(idle);
    let _ = tcp.set_write_timeout(idle);
    let _ = tcp.set_nodelay(true);
    let Ok(mut conn) = ServerConnection::new(config) else {
        return;
    };
    while conn.is_handshaking() {
        if let Err(e) = conn.complete_io(&mut tcp) {
            log(&format!("link: refused {:?}: {e}", tcp.peer_addr().ok()));
            return;
        }
    }
    let Some(peer) = conn
        .peer_certificates()
        .and_then(|c| c.first())
        .and_then(|c| tls::device_of(&link.dir, c.as_ref()))
    else {
        return;
    };
    if !slots.take_peer(&peer) {
        return;
    }
    let mut stream = StreamOwned::new(conn, tcp);
    if let Err(e) = link.serve_peer(&mut stream)
        && !matches!(
            e.kind(),
            io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut | io::ErrorKind::BrokenPipe
        )
    {
        log(&format!("link: {peer}: {e}"));
    }
    stream.conn.send_close_notify();
    let _ = stream.flush();
    slots.give_peer(&peer);
}

#[cfg(unix)]
type Local = std::os::unix::net::UnixStream;
#[cfg(windows)]
type Local = nu9ve_ipc::pipe::Stream;

/// §6: one request of an app on the local link socket, passed on to the peer as it comes.
#[cfg(any(unix, windows))]
fn local_one(link: &Link, mut app: Local) {
    let _ = app.set_read_timeout(Some(Duration::from_secs(10)));
    let request = match read_frame(&mut app, nu9ve_link::MAX_REQUEST) {
        Ok(Some(r)) => r,
        _ => return,
    };
    let _ = app.set_read_timeout(None);
    let device = request["device"].as_str().filter(|d| device_like(d));
    let fetch = {
        let mut f = request.clone();
        if let Some(m) = f.as_object_mut() {
            m.remove("device");
        }
        f["method"] = json!("fetch");
        f
    };
    let (Some(device), None) = (device, nu9ve_link::request_problem(&fetch)) else {
        let _ = write_frame(
            &mut app,
            &frame_error(
                "invalid_params",
                "{v, device, offer_id, path, offset, length?}",
            ),
        );
        return;
    };
    let mut peer = match link.connect(device) {
        Ok(p) => p,
        Err(r) => {
            let _ = write_frame(&mut app, &r.frame());
            return;
        }
    };
    let header = write_frame(&mut peer, &fetch).and_then(|()| {
        read_frame(&mut peer, nu9ve_link::MAX_REQUEST)?
            .ok_or_else(|| io::ErrorKind::UnexpectedEof.into())
    });
    let header = match header {
        Ok(h) => h,
        Err(e) => {
            let _ = write_frame(&mut app, &lost(&e).frame());
            return;
        }
    };
    // The app reading slowly holds the peer: nothing is buffered beyond a chunk.
    if let Err(e) = nu9ve_link::relay_rest(&header, &mut peer, &mut app) {
        log(&format!("link: fetch from {device} cut: {e}"));
    }
}

#[cfg(target_os = "macos")]
fn same_user(stream: &std::os::unix::net::UnixStream) -> bool {
    use std::os::unix::io::AsRawFd;
    let (mut uid, mut gid) = (0, 0);
    // SAFETY: a connected socket of ours and two out pointers.
    let rc = unsafe { libc::getpeereid(stream.as_raw_fd(), &mut uid, &mut gid) };
    // SAFETY: no arguments.
    rc == 0 && uid == unsafe { libc::geteuid() }
}

/// Elsewhere the guard is the socket's mode and its private folder (`getpeereid` is not in glibc).
#[cfg(all(unix, not(target_os = "macos")))]
fn same_user(_: &std::os::unix::net::UnixStream) -> bool {
    true
}

#[cfg(unix)]
fn serve_local(link: Arc<Link>, stop: Arc<AtomicBool>) -> io::Result<PathBuf> {
    use std::os::unix::fs::PermissionsExt;
    use std::os::unix::net::UnixListener;
    let socket = super::suite::socket_named(&link.dir, "link.sock")?;
    let _ = fs::remove_file(&socket);
    let listener = UnixListener::bind(&socket)?;
    fs::set_permissions(&socket, fs::Permissions::from_mode(0o600))?;
    std::thread::Builder::new()
        .name("nu9ve link local".into())
        .spawn(move || {
            for app in listener.incoming() {
                if stop.load(Ordering::SeqCst) {
                    break;
                }
                // Only this user: the socket is 0600, and the other end is checked as the surface does.
                let Ok(app) = app else { continue };
                if !same_user(&app) {
                    continue;
                }
                let link = link.clone();
                let _ = std::thread::Builder::new()
                    .name("nu9ve link fetch".into())
                    .spawn(move || local_one(&link, app));
            }
        })?;
    Ok(socket)
}

/// §6 on Windows: a named pipe with a new name on every start, which `engine_info` gives. Only this user's processes
/// get through.
#[cfg(windows)]
fn serve_local(link: Arc<Link>) -> Result<nu9ve_ipc::pipe::StreamServer, impl std::fmt::Display> {
    nu9ve_ipc::pipe::StreamServer::start("nu9ve-link", move |app| {
        let link = link.clone();
        let _ = std::thread::Builder::new()
            .name("nu9ve link fetch".into())
            .spawn(move || local_one(&link, app));
    })
}

/// Starts the listener, the local socket and Bonjour. Without a listener there is no link, and the agent
/// goes on without it.
pub(super) fn start(agent: &Agent) -> Option<Service> {
    let link = Arc::new(Link::of(agent));
    let config = match tls::server(&link.dir, &link.secret, &link.public) {
        Ok(c) => c,
        Err(e) => {
            log(&format!("link: no TLS: {e}"));
            return None;
        }
    };
    let wanted = bind_address();
    let listener = match TcpListener::bind(&wanted) {
        Ok(l) => l,
        Err(e) => {
            // The §1 port is taken: any free port, which Bonjour announces.
            log(&format!("link: cannot listen on {wanted}: {e}"));
            let host = wanted
                .rsplit_once(':')
                .map_or("0.0.0.0", |(h, _)| h)
                .to_owned();
            TcpListener::bind(format!("{host}:0")).ok()?
        }
    };
    let port = listener.local_addr().ok()?.port();
    let stop = Arc::new(AtomicBool::new(false));
    let slots = Arc::new(Slots::default());
    {
        let (link, stop) = (link.clone(), stop.clone());
        std::thread::Builder::new()
            .name("nu9ve link".into())
            .spawn(move || {
                for tcp in listener.incoming() {
                    if stop.load(Ordering::SeqCst) {
                        break;
                    }
                    let Ok(tcp) = tcp else { continue };
                    if slots.all.fetch_add(1, Ordering::SeqCst) >= nu9ve_link::CONNECTIONS {
                        slots.all.fetch_sub(1, Ordering::SeqCst);
                        continue;
                    }
                    let (link, config, held) = (link.clone(), config.clone(), slots.clone());
                    let spawned = std::thread::Builder::new()
                        .name("nu9ve link peer".into())
                        .spawn(move || {
                            accept_one(&link, config, tcp, &held);
                            held.all.fetch_sub(1, Ordering::SeqCst);
                        });
                    if spawned.is_err() {
                        slots.all.fetch_sub(1, Ordering::SeqCst);
                    }
                }
            })
            .ok()?;
    }
    #[cfg(unix)]
    let socket = match serve_local(link.clone(), stop.clone()) {
        Ok(s) => Some(s.to_string_lossy().into_owned()),
        Err(e) => {
            log(&format!("link: no local socket: {e}"));
            None
        }
    };
    #[cfg(windows)]
    let local = serve_local(link.clone())
        .map_err(|e| log(&format!("link: no local pipe: {e}")))
        .ok();
    #[cfg(windows)]
    let socket = local.as_ref().map(|l| l.name().to_owned());
    #[cfg(not(any(unix, windows)))]
    let socket = None;
    {
        let (link, stop) = (link.clone(), stop.clone());
        let _ = std::thread::Builder::new()
            .name("nu9ve link notice".into())
            .spawn(move || {
                while link.changed.wait(&stop) {
                    std::thread::sleep(SETTLE);
                    // What came meanwhile goes in this notice.
                    if let Ok(mut raised) = link.changed.raised.lock() {
                        *raised = false;
                    }
                    link.tell_peers();
                }
            });
    }
    let _ = write_json(&link.file("listen.json"), &json!({"port": port}));
    log(&format!("link: listening on port {port}"));
    #[cfg(any(target_os = "macos", windows))]
    let bonjour = bonjour_on()
        .then(|| bonjour::Bonjour::start(link.clone(), port, stop.clone()))
        .flatten();
    Some(Service {
        link,
        port,
        socket,
        stop,
        #[cfg(windows)]
        _local: local,
        #[cfg(any(target_os = "macos", windows))]
        _bonjour: bonjour,
    })
}
