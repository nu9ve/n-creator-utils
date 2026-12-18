//! nüün's side of the channel between agents (nu9ve-link-v1 §6): the methods of the suite agent's `suite` engine
//! (`link_offer`, `link_offers`, `link_withdraw`, `link_peers`, `link_remote`, `app_publish`) and the bytes of a
//! `fetch` through the agent's local link socket, with `nu9ve_link::fetch`.
//!
//! The agent never writes here: it hands the bytes to this engine, which writes its `.ncpartial`, reads it back
//! and compares with the sender's SHA-256 (transfer.rs). Tests put a fake agent in place with [`with_agent`].

use nu9ve_json::{Error, Result};
use serde_json::{Value, json};
use std::cell::RefCell;
use std::io::Write;
use std::path::PathBuf;
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

/// The app name nüün publishes its offers and its exchange records under.
pub const APP: &str = "nuun";

/// The local agent, as nüün uses it.
pub trait Agent {
    /// One method of the agent's `suite` engine; its `data`, or its error as it came.
    fn call(&self, method: &str, params: Value) -> Result<Value>;
    /// One `fetch` of an offered file of `device`, from `offset` to its end, into `sink` (nu9ve-link-v1 §5–§6).
    fn fetch(
        &self,
        device: &str,
        offer_id: &str,
        path: &str,
        offset: u64,
        sink: &mut dyn Write,
    ) -> std::result::Result<nu9ve_link::Fetched, nu9ve_link::FetchError>;
}

static ISOLATED: AtomicBool = AtomicBool::new(false);

/// QA (`--state-dir`, the sandbox): the person's agent is reached only with an explicit `NU9VE_ENGINES_DIR`.
pub fn set_isolated(isolated: bool) {
    ISOLATED.store(isolated, Ordering::Relaxed);
}

thread_local! {
    static OVERRIDE: RefCell<Option<Rc<dyn Agent>>> = const { RefCell::new(None) };
}

/// Runs `body` with `agent` as the local agent of this thread (tests, and two engines in one process).
pub fn with_agent<T>(agent: Rc<dyn Agent>, body: impl FnOnce() -> T) -> T {
    struct Reset(Option<Rc<dyn Agent>>);
    impl Drop for Reset {
        fn drop(&mut self) {
            OVERRIDE.with(|o| *o.borrow_mut() = self.0.take());
        }
    }
    let previous = OVERRIDE.with(|o| o.borrow_mut().replace(agent));
    let _reset = Reset(previous);
    body()
}

/// The local agent: the one [`with_agent`] put in place, or the suite agent of this user when it runs.
pub fn agent<T>(body: impl FnOnce(&dyn Agent) -> Result<T>) -> Result<T> {
    if let Some(agent) = OVERRIDE.with(|o| o.borrow().clone()) {
        return body(agent.as_ref());
    }
    let suite = Suite::find()?;
    body(&suite)
}

/// The suite agent of this user, by its registry record (nu9ve-registry-v1).
pub struct Suite {
    record: nu9ve_ipc::Record,
}

const TIMEOUT: Duration = Duration::from_secs(30);

fn no_agent() -> Error {
    Error::new(
        "no_agent",
        "El agente de la suite no corre en esta Mac: hace falta para ver y traer lo de otra Mac",
    )
}

impl Suite {
    pub fn find() -> Result<Self> {
        if ISOLATED.load(Ordering::Relaxed) && std::env::var_os(nu9ve_ipc::ENV_DIR).is_none() {
            return Err(no_agent());
        }
        let dir = nu9ve_ipc::default_dir().ok_or_else(no_agent)?;
        match nu9ve_ipc::read_entry(&dir, "suite") {
            Ok(Some(nu9ve_ipc::Entry {
                state: nu9ve_ipc::State::Live(record),
                ..
            })) if record.capabilities.iter().any(|c| c == "link_v1") => Ok(Suite { record }),
            Ok(Some(nu9ve_ipc::Entry {
                state: nu9ve_ipc::State::Live(_),
                ..
            })) => Err(Error::new(
                "agent_outdated",
                "El agente de la suite no tiene el canal entre Macs (link_v1, desde la versión 0.13.0)",
            )),
            _ => Err(no_agent()),
        }
    }

    fn socket(&self) -> std::result::Result<PathBuf, nu9ve_link::FetchError> {
        let info =
            nu9ve_ipc::request(&self.record, "engine_info", None, None, TIMEOUT).map_err(|e| {
                nu9ve_link::FetchError {
                    code: "no_agent".into(),
                    message: e.message,
                    written: 0,
                }
            })?;
        info["link"]["socket"]
            .as_str()
            .map(PathBuf::from)
            .ok_or_else(|| nu9ve_link::FetchError {
                code: "no_agent".into(),
                message: "the agent serves no link socket".into(),
                written: 0,
            })
    }
}

impl Agent for Suite {
    fn call(&self, method: &str, params: Value) -> Result<Value> {
        nu9ve_ipc::request(&self.record, method, Some(params), None, TIMEOUT)
    }

    #[cfg(unix)]
    fn fetch(
        &self,
        device: &str,
        offer_id: &str,
        path: &str,
        offset: u64,
        sink: &mut dyn Write,
    ) -> std::result::Result<nu9ve_link::Fetched, nu9ve_link::FetchError> {
        let socket = self.socket()?;
        nu9ve_link::fetch(
            &socket,
            device,
            offer_id,
            path,
            offset,
            None,
            &mut &mut *sink,
        )
    }

    #[cfg(not(unix))]
    fn fetch(
        &self,
        _: &str,
        _: &str,
        _: &str,
        _: u64,
        _: &mut dyn Write,
    ) -> std::result::Result<nu9ve_link::Fetched, nu9ve_link::FetchError> {
        let _ = self.socket()?;
        Err(nu9ve_link::FetchError {
            code: "not_ported".into(),
            message: "the link socket is a named pipe on Windows, not tested yet".into(),
            written: 0,
        })
    }
}

/// A whole small file of an offer (a Stalker manifest): its bytes and the sender's SHA-256.
pub fn fetch_small(
    agent: &dyn Agent,
    device: &str,
    offer_id: &str,
    path: &str,
    max: u64,
) -> Result<(Vec<u8>, String)> {
    let mut bytes = Vec::new();
    let mut capped = Capped {
        out: &mut bytes,
        max,
    };
    let fetched = agent
        .fetch(device, offer_id, path, 0, &mut capped)
        .map_err(fetch_error)?;
    let sha = fetched
        .sha256
        .ok_or_else(|| Error::new("source_changed", "The other Mac did not close the file"))?;
    let local = nu9ve_json::sha256_hex(&bytes);
    nu9ve_json::require(
        local == sha,
        "checksum_mismatch",
        format!("{path}: the bytes are not the other Mac's SHA-256"),
    )?;
    Ok((bytes, sha))
}

struct Capped<'a> {
    out: &'a mut Vec<u8>,
    max: u64,
}

impl Write for Capped<'_> {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        if self.out.len() as u64 + buf.len() as u64 > self.max {
            return Err(std::io::Error::other("too large"));
        }
        self.out.extend_from_slice(buf);
        Ok(buf.len())
    }

    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

/// A `fetch` error as an engine error. A peer that cannot be reached (or a cut) says so in the person's words.
pub fn fetch_error(error: nu9ve_link::FetchError) -> Error {
    let code = match error.code.as_str() {
        "no_agent" => "no_agent",
        "not_paired" | "unreachable" | "refused" | "interrupted" => "peer_unreachable",
        "changed" | "not_offered" | "outside_root" => "source_changed",
        other => return Error::new(other, error.message),
    };
    let message = match code {
        "no_agent" => no_agent().message,
        "peer_unreachable" => format!(
            "La otra Mac no responde por la red local ({})",
            error.message
        ),
        _ => format!(
            "La sesión cambió en la otra Mac desde la oferta: hay que volver a revisarla ({})",
            error.message
        ),
    };
    Error::new(code, message)
}

/// The offers of one paired device for nüün, as `link_remote` brings them (data of that machine, untrusted).
pub fn remote_offers(agent: &dyn Agent, device: &str) -> Result<(Value, Vec<Value>)> {
    let data = agent.call("link_remote", json!({"device": device, "app": APP}))?;
    let offers = data["offers_untrusted"]
        .as_array()
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .filter(|o| o["app"] == APP && nu9ve_link::offer_problem(o).is_none())
        .collect();
    Ok((data["hello_untrusted"].clone(), offers))
}
