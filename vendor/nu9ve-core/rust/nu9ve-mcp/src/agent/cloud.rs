//! `cloud_v1` (nu9ve-agent-v1 §5.2): the suite account of this machine, for the apps. The account lives in a
//! separate module, `nu9ve-cloud`, beside the agent's binary; the agent announces `cloud_v1` only when it is
//! there and trusted, and runs it once per request (`nu9ve-cloud --json <command>`). The module keeps its key and
//! session, and serializes its own refreshes; the agent keeps only the login in progress.
//!
//! - `cloud_state`: logged in or not, who, and this device; and the login in progress or the last one failed.
//! - `cloud_login`: starts a login in the system's browser and answers with its URL; `cloud_login_cancel` ends it.
//! - `cloud_logout`, `cloud_devices`, `cloud_device_rename`, `cloud_device_revoke`.
//! - 0.18: `cloud_licenses`, the licenses of the account, for the app that asks for its own.
//! - 0.22: `cloud_license_claim`, a license without account kept in this one; its file goes to the module's stdin.
//! - 0.12 (§5.3): the space's key (`cloud_space_*`), approving and rejecting a device with its six words, and the
//!   sources of other devices (`cloud_sync_*`). The module does the work; the agent asks it for a pass at the moments
//!   of [`super::sync`] and posts `app.nu9ve.items.changed` after a pass that wrote a replica.
//! - 0.13 (§5.4): what this machine publishes (`cloud_publish_*`, `cloud_doc_*`). The apps' folders go out in the
//!   same pass that brings the others'; a document goes out when an app gives it, at most once a minute
//!   ([`super::publish`]). One write to the cloud at a time: the pass, a document, turning one on or off.

use nu9ve_engine::RpcError;
use serde_json::{Map, Value, json};
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex, mpsc};
use std::time::{Duration, Instant};

pub const CAPABILITY: &str = "cloud_v1";
pub const METHODS: [&str; 24] = [
    "cloud_state",
    "cloud_login",
    "cloud_login_cancel",
    "cloud_logout",
    "cloud_devices",
    "cloud_device_rename",
    "cloud_device_revoke",
    "cloud_licenses",
    "cloud_license_claim",
    "cloud_space_state",
    "cloud_space_create",
    "cloud_space_create_confirm",
    "cloud_space_recover",
    "cloud_device_approve",
    "cloud_device_reject",
    "cloud_sync_state",
    "cloud_sync_set",
    "cloud_sync_now",
    "cloud_sync_forget",
    "cloud_publish_state",
    "cloud_publish_set",
    "cloud_doc_set",
    "cloud_doc_publish",
    "cloud_doc_read",
];
/// In QA only: the module to run instead of the one beside the binary.
const MODULE_OVERRIDE: &str = "NU9VE_CLOUD_BIN";
/// A request to the module, whole: it may refresh its session first (two calls to the network).
const REQUEST_TIMEOUT: Duration = Duration::from_secs(60);
/// A license file, at most.
const MAX_LICENSE: usize = 16 * 1024;
/// How long the module may take to give the login URL (it reads the server's metadata first).
const URL_TIMEOUT: Duration = Duration::from_secs(20);
/// A pass over the sources: a few small requests per source, and a rebuild may fetch a base.
const SYNC_TIMEOUT: Duration = Duration::from_secs(180);

pub fn owns(method: &str) -> bool {
    METHODS.contains(&method)
}

fn invalid(message: impl Into<String>) -> RpcError {
    RpcError::new("invalid_params", message)
}

fn module_name() -> &'static str {
    if cfg!(windows) {
        "nu9ve-cloud.exe"
    } else {
        "nu9ve-cloud"
    }
}

/// Who signed a binary (its Team ID), on macOS; `None` when unsigned or signed ad hoc.
#[cfg(target_os = "macos")]
fn team_id(path: &Path) -> Option<String> {
    let out = Command::new("/usr/bin/codesign")
        .args(["-d", "--verbose=2"])
        .arg(path)
        .stdin(Stdio::null())
        .output()
        .ok()?;
    String::from_utf8_lossy(&out.stderr)
        .lines()
        .find_map(|l| l.strip_prefix("TeamIdentifier="))
        .map(str::trim)
        .filter(|t| !t.is_empty() && *t != "not set")
        .map(str::to_owned)
}

/// The module may run only if it is this user's and nobody else can change it or its folder; and, on macOS, when
/// the agent is signed by a team, only if the module is signed by the same team and its signature holds.
fn trusted(module: &Path) -> Result<(), String> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        let uid = nu9ve_ipc::current_uid();
        let check = |p: &Path, what: &str| -> Result<std::fs::Metadata, String> {
            let m = std::fs::metadata(p).map_err(|e| format!("{what}: {e}"))?;
            if Some(m.uid()) != uid || m.mode() & 0o022 != 0 {
                return Err(format!("{what} is not this user's only"));
            }
            Ok(m)
        };
        let m = check(module, "the module")?;
        if !m.is_file() || m.mode() & 0o100 == 0 {
            return Err("the module is not an executable file".into());
        }
        check(
            module.parent().unwrap_or(Path::new("/")),
            "the module's folder",
        )?;
    }
    #[cfg(target_os = "macos")]
    {
        if let Some(own) = std::env::current_exe().ok().and_then(|e| team_id(&e)) {
            if team_id(module).as_deref() != Some(own.as_str()) {
                return Err("the module is not signed by the agent's team".into());
            }
            let verified = Command::new("/usr/bin/codesign")
                .args(["--verify", "--strict"])
                .arg(module)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .is_ok_and(|s| s.success());
            if !verified {
                return Err("the module's signature does not hold".into());
            }
        }
    }
    #[cfg(windows)]
    {
        let folder = module.parent().unwrap_or(module);
        for (path, what) in [(module, "the module"), (folder, "the module's folder")] {
            if !super::winsys::only_this_user(path).map_err(|e| format!("{what}: {e}"))? {
                return Err(format!("{what} is not this user's only"));
            }
        }
        if !module.is_file() {
            return Err("the module is not an executable file".into());
        }
    }
    Ok(())
}

/// A login waiting for the browser.
struct Pending {
    child: Arc<Mutex<Child>>,
    url: String,
    since: String,
}

#[derive(Default)]
struct LoginState {
    pending: Option<Pending>,
    /// The last login that did not end well, until the next one starts.
    failed: Option<(String, String)>,
}

pub struct Service {
    module: PathBuf,
    /// In QA, the module keeps its key and session in the agent folder, never in the keychain.
    qa_dir: Option<PathBuf>,
    login: Arc<Mutex<LoginState>>,
    /// The loop that asks for passes, when this agent serves (not for a one-off `nu9ve agent call`).
    sync: Mutex<Option<Arc<super::sync::Shared>>>,
    /// This machine, as `device.json` names it: a snapshot of its projects must name it.
    device_id: String,
    /// Held while the module writes to the cloud: a pass, a document, turning a source on or off.
    writing: Mutex<()>,
    /// The documents waiting for their turn (§5.4).
    docs: Mutex<super::publish::Docs>,
    /// What the last pass published, for `cloud_sync_state`.
    last_publish: Mutex<Value>,
    /// The channel of this machine, whose peers a pass keeps.
    link: Option<super::link::Link>,
}

/// The module's error codes, as the agent gives them (§5.2).
fn mapped(code: &str, message: &str) -> RpcError {
    let code = match code {
        "not_logged_in" => "not_logged_in",
        "device_revoked" => "device_revoked",
        "network" | "timeout" => "cloud_unreachable",
        "cloud" => "cloud_error",
        "auth" => "auth_error",
        "config" => "invalid_params",
        "words_mismatch" => "words_mismatch",
        "not_pending" => "not_pending",
        "no_space" => "no_space",
        "space_locked" => "space_locked",
        "not_enabled" => "not_enabled",
        "no_device" => "no_device",
        "folder_behind" => "folder_behind",
        "missing_scope" => "missing_scope",
        "bad_license" => "bad_license",
        "already_claimed" => "already_claimed",
        "license_revoked" => "license_revoked",
        "too_large" => "invalid_params",
        _ => "cloud_module_error",
    };
    RpcError::new(code, message)
}

/// The module's answer: its `data`, or its error.
fn envelope(stdout: &str) -> Result<Value, RpcError> {
    let v: Value = serde_json::from_str(stdout.trim()).map_err(|_| {
        RpcError::new(
            "cloud_module_error",
            "El módulo de la nube no respondió con JSON.",
        )
    })?;
    if v["ok"] == true {
        return Ok(v.get("data").cloned().unwrap_or(Value::Null));
    }
    Err(mapped(
        v["error"]["code"].as_str().unwrap_or(""),
        v["error"]["message"].as_str().unwrap_or(""),
    ))
}

fn text<'a>(args: &'a Map<String, Value>, key: &str) -> Result<Option<&'a str>, RpcError> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s)),
        Some(_) => Err(invalid(format!("{key} es texto."))),
    }
}

/// The six words an app showed for a device's fingerprint (nu9ve-words-v1 §3): six short words, as shown.
fn six_words(args: &Map<String, Value>) -> Result<Vec<String>, RpcError> {
    let words: Option<Vec<String>> = args.get("words").and_then(Value::as_array).and_then(|a| {
        a.iter()
            .map(|w| {
                w.as_str()
                    .filter(|w| (1..=32).contains(&w.chars().count()))
                    .map(str::to_owned)
            })
            .collect()
    });
    words
        .filter(|w| w.len() == 6)
        .ok_or_else(|| invalid("words son las seis palabras que la app mostró."))
}

fn is_uuid4(value: &str) -> bool {
    let b = value.as_bytes();
    b.len() == 36
        && b.iter().enumerate().all(|(i, c)| match i {
            8 | 13 | 18 | 23 => *c == b'-',
            _ => c.is_ascii_digit() || (b'a'..=b'f').contains(c),
        })
        && b[14] == b'4'
        && matches!(b[19], b'8' | b'9' | b'a' | b'b')
}

fn is_app(value: &str) -> bool {
    let b = value.as_bytes();
    (1..=32).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

/// The least time between two publications of one document: a minute, or in QA `NU9VE_CLOUD_DOC_EVERY_MS`.
fn doc_every(qa: bool) -> Duration {
    std::env::var("NU9VE_CLOUD_DOC_EVERY_MS")
        .ok()
        .filter(|_| qa)
        .and_then(|ms| ms.parse().ok())
        .map_or(super::publish::DOC_EVERY, Duration::from_millis)
}

fn doc_arg(args: &Map<String, Value>) -> Result<&str, RpcError> {
    text(args, "doc")?
        .filter(|d| super::publish::is_doc(d))
        .ok_or_else(|| invalid("doc es <nombre>/<versión>, como nu9ve-projects-snapshot/1."))
}

fn flag(args: &Map<String, Value>, key: &str) -> Result<Option<bool>, RpcError> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::Bool(b)) => Ok(Some(*b)),
        Some(_) => Err(invalid(format!("{key} es true o false."))),
    }
}

fn lock<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
}

fn thumbprint(args: &Map<String, Value>) -> Result<Option<&str>, RpcError> {
    let t = text(args, "key_thumbprint")?;
    if let Some(t) = t
        && !(t.len() == 43
            && t.bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_'))
    {
        return Err(invalid("key_thumbprint no es una huella de llave."));
    }
    Ok(t)
}

impl Service {
    /// The module beside this binary (or `NU9VE_CLOUD_BIN` in QA), if it is there and trusted.
    pub fn find(agent_dir: &Path, device_id: &str) -> Option<Self> {
        let qa = super::qa();
        let module = match std::env::var_os(MODULE_OVERRIDE).filter(|_| qa) {
            Some(p) => PathBuf::from(p),
            None => std::env::current_exe()
                .ok()?
                .canonicalize()
                .ok()?
                .with_file_name(module_name()),
        };
        if !module.exists() {
            return None;
        }
        if let Err(why) = trusted(&module) {
            super::serve::log(&format!(
                "cloud_v1 off: {} not trusted: {why}",
                module.display()
            ));
            return None;
        }
        Some(Self {
            module,
            qa_dir: qa.then(|| agent_dir.join("cloud")),
            login: Arc::new(Mutex::new(LoginState::default())),
            sync: Mutex::new(None),
            device_id: device_id.to_owned(),
            writing: Mutex::new(()),
            docs: Mutex::new(super::publish::Docs::new(doc_every(qa))),
            last_publish: Mutex::new(json!({"published": [], "publish_error": null})),
            link: None,
        })
    }

    /// With the channel of this machine, a pass also keeps its peers by the account (nu9ve-link-v1 §2.1).
    pub fn with_link(mut self, link: super::link::Link) -> Self {
        self.link = Some(link);
        self
    }

    /// The machines of the account as peers, and this one's name. The caller holds `writing`.
    fn peers(&self, why: super::sync::Reason) {
        let Some(link) = &self.link else { return };
        let changed = super::link::account::pass(link, &|args, input| {
            self.run_for(args, input, REQUEST_TIMEOUT)
        });
        // After a sleep or on another network, what the peers offer may have changed without a notice.
        if changed
            || matches!(
                why,
                super::sync::Reason::Wake | super::sync::Reason::Network
            )
        {
            link.notice();
        }
    }

    /// Asks for a pass soon, when the agent serves.
    pub fn ask(&self) {
        if let Some(shared) = lock(&self.sync).clone() {
            shared.ask();
        }
    }

    /// Starts the loop that asks the module for a pass (§5.3), for the agent that serves. Dropping it stops it.
    pub fn start_sync(self: &Arc<Self>) -> super::sync::Loop {
        let me = Arc::downgrade(self);
        let flusher = Arc::downgrade(self);
        let looped = super::sync::start(
            move |why| me.upgrade().and_then(|s| s.pass(why)),
            || {
                // In QA the notice would reach the person's own apps.
                if !super::qa() {
                    super::sync::notify();
                }
            },
            move || flusher.upgrade().and_then(|s| s.flush()),
        );
        if let Ok(mut slot) = self.sync.lock() {
            *slot = Some(looped.shared());
        }
        looped
    }

    /// One pass: `sync-now`. How many replicas changed, or `None` when it did not run (no session, no key, no
    /// network); the reason goes to the log.
    fn pass(&self, why: super::sync::Reason) -> Option<u64> {
        let _writing = lock(&self.writing);
        let synced = self.run_for(&["sync-now", "--reason", why.as_str()], None, SYNC_TIMEOUT);
        self.peers(why);
        match synced {
            Ok(data) => {
                *lock(&self.last_publish) = json!({
                    "published": data.get("published").cloned().unwrap_or_else(|| json!([])),
                    "publish_error": data.get("publish_error").cloned().unwrap_or(Value::Null),
                });
                data["changed"].as_u64()
            }
            Err(e) => {
                let code = e.error().code.to_string();
                if !matches!(code.as_str(), "not_logged_in" | "no_space" | "space_locked") {
                    super::serve::log(&format!("cloud sync ({}): {code}", why.as_str()));
                }
                None
            }
        }
    }

    /// The documents whose turn came go out, one at a time; says when the next one does. One the cloud did not
    /// take for lack of network waits another minute; one the module refused (turned off meanwhile) is dropped.
    fn flush(&self) -> Option<Instant> {
        let now = Instant::now();
        let due = lock(&self.docs).due(now);
        for (doc, bytes) in due {
            let result = {
                let _writing = lock(&self.writing);
                self.run_for(&["doc-publish", &doc], Some(&bytes), REQUEST_TIMEOUT)
            };
            let mut docs = lock(&self.docs);
            match result {
                Ok(_) => docs.sent(&doc, Instant::now()),
                Err(e) if e.error().code == "cloud_unreachable" => {
                    let at = Instant::now() + docs.every();
                    docs.keep(&doc, &bytes, at)
                }
                Err(e) => super::serve::log(&format!("cloud doc {doc}: {}", e.error().code)),
            }
        }
        lock(&self.docs).next()
    }

    /// `cloud_doc_publish`: checks the document, and publishes it now or when its minute ends.
    fn publish_doc(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let doc = doc_arg(args)?;
        let document = args
            .get("document")
            .filter(|d| !d.is_null())
            .ok_or_else(|| invalid("Falta document."))?;
        let bytes = serde_json::to_vec(document)
            .map_err(|e| RpcError::new("internal_error", e.to_string()))?;
        if let Some(problem) = super::publish::doc_problem(doc, &bytes, &self.device_id) {
            return Err(invalid(problem));
        }
        let shared = lock(&self.sync).clone();
        let now = Instant::now();
        // A one-off call, without the serving agent's loop: it goes out now.
        let Some(shared) = shared else {
            return self
                .run_for(&["doc-publish", doc], Some(&bytes), REQUEST_TIMEOUT)
                .map(|mut v| {
                    v["waiting"] = json!(false);
                    v
                });
        };
        let decision = lock(&self.docs).offer(doc, &bytes, now);
        let wait_until = match decision {
            super::publish::Decision::Now => match self.writing.try_lock() {
                Ok(writing) => {
                    let result = self.run_for(&["doc-publish", doc], Some(&bytes), REQUEST_TIMEOUT);
                    drop(writing);
                    return match result {
                        Ok(mut v) => {
                            if v["published"] == true {
                                lock(&self.docs).sent(doc, Instant::now());
                            }
                            v["waiting"] = json!(false);
                            Ok(v)
                        }
                        Err(e) => {
                            // No network: it goes out again in a minute (or with the next pass).
                            if e.error().code == "cloud_unreachable" {
                                let mut docs = lock(&self.docs);
                                let at = Instant::now() + docs.every();
                                docs.keep(doc, &bytes, at);
                                drop(docs);
                                shared.due(at);
                            }
                            Err(e)
                        }
                    };
                }
                // A pass or another document is writing: this one goes out right after.
                Err(_) => {
                    lock(&self.docs).keep(doc, &bytes, now);
                    now
                }
            },
            super::publish::Decision::Wait(at) => at,
        };
        // It waits: only if the person turned it on (the module's list, without network).
        let state = self.run(&["publish-state"])?;
        let entry = state["docs"]
            .as_array()
            .and_then(|docs| docs.iter().find(|d| d["doc"] == doc))
            .cloned();
        let Some(entry) = entry else {
            lock(&self.docs).drop_pending(doc);
            return Err(RpcError::new(
                "not_enabled",
                "Esta máquina no publica ese documento.",
            ));
        };
        shared.due(wait_until);
        let due_at = lock(&self.docs).due_at(doc, Instant::now());
        Ok(
            json!({"doc": doc, "published": false, "version": entry["version"],
            "waiting": true, "due_at": due_at}),
        )
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut c = Command::new(&self.module);
        c.arg("--json").args(args).stdin(Stdio::null());
        // An agent without a console would open one for each request.
        #[cfg(windows)]
        std::os::windows::process::CommandExt::creation_flags(
            &mut c,
            windows_sys::Win32::System::Threading::CREATE_NO_WINDOW,
        );
        if let Some(dir) = &self.qa_dir
            && std::env::var_os("NU9VE_CLOUD_DIR").is_none()
        {
            c.env("NU9VE_CLOUD_DIR", dir);
        }
        c
    }

    /// One request to the module, waited for.
    fn run(&self, args: &[&str]) -> Result<Value, RpcError> {
        self.run_for(args, None, REQUEST_TIMEOUT)
    }

    /// One request with `input` on its standard input: what must not go in its arguments (words), as JSON.
    fn run_with(&self, args: &[&str], input: &Value) -> Result<Value, RpcError> {
        let mut bytes = serde_json::to_vec(input).unwrap_or_default();
        bytes.push(b'\n');
        self.run_for(args, Some(&bytes), REQUEST_TIMEOUT)
    }

    fn run_for(
        &self,
        args: &[&str],
        input: Option<&[u8]>,
        timeout: Duration,
    ) -> Result<Value, RpcError> {
        let unavailable = |e: std::io::Error| {
            RpcError::new(
                "cloud_module_error",
                format!("No se pudo correr el módulo de la nube: {e}"),
            )
        };
        let mut command = self.command(args);
        if input.is_some() {
            command.stdin(Stdio::piped());
        }
        let mut child = command
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(unavailable)?;
        if let (Some(input), Some(mut stdin)) = (input, child.stdin.take()) {
            use std::io::Write;
            // A module that does not read it fails on its own; the pipe closes when dropped.
            let _ = stdin.write_all(input);
        }
        let mut stdout = child.stdout.take().ok_or_else(|| {
            RpcError::new(
                "cloud_module_error",
                "El módulo de la nube no tiene salida.",
            )
        })?;
        let reader = std::thread::spawn(move || {
            let mut out = String::new();
            let _ = stdout.read_to_string(&mut out);
            out
        });
        let deadline = Instant::now() + timeout;
        loop {
            match child.try_wait() {
                Ok(Some(_)) => break,
                Ok(None) if Instant::now() < deadline => {
                    std::thread::sleep(Duration::from_millis(20))
                }
                _ => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(RpcError::new(
                        "cloud_unreachable",
                        "La nube no respondió a tiempo.",
                    ));
                }
            }
        }
        envelope(&reader.join().unwrap_or_default())
    }

    pub fn method(&self, method: &str, args: &Map<String, Value>) -> Result<Value, RpcError> {
        match method {
            "cloud_state" => self.state(),
            "cloud_login" => self.start_login(args),
            "cloud_login_cancel" => Ok(json!({"cancelled": self.cancel()})),
            "cloud_logout" => {
                self.cancel();
                let answer = self.run(&["logout"]).map(|_| json!({"logged_in": false}))?;
                if let Some(link) = &self.link
                    && super::link::account::signed_out(link)
                {
                    link.notice();
                }
                Ok(answer)
            }
            "cloud_devices" => self.run(&["devices"]),
            "cloud_device_rename" => {
                let name = text(args, "name")?.ok_or_else(|| invalid("Falta name."))?;
                match thumbprint(args)? {
                    Some(t) => self.run(&["rename", t, name]),
                    None => self.run(&["rename", name]),
                }
            }
            "cloud_device_revoke" => {
                let t = thumbprint(args)?.ok_or_else(|| invalid("Falta key_thumbprint."))?;
                let answer = self.run(&["revoke", t])?;
                self.ask();
                Ok(answer)
            }
            "cloud_licenses" => match text(args, "product")? {
                Some(p) if is_app(p) => self.run(&["licenses", p]),
                Some(_) => Err(invalid("product es el nombre de una app.")),
                None => self.run(&["licenses"]),
            },
            "cloud_license_claim" => {
                let file = text(args, "file")?
                    .filter(|f| !f.trim().is_empty() && f.len() <= MAX_LICENSE)
                    .ok_or_else(|| invalid("file es el texto de una licencia."))?;
                self.run_for(&["license-claim"], Some(file.as_bytes()), REQUEST_TIMEOUT)
            }
            "cloud_space_state" => self.run(&["space-state"]),
            "cloud_space_create" => self.run(&["space-create"]),
            "cloud_space_create_confirm" => {
                let token = text(args, "token")?
                    .filter(|t| {
                        (1..=128).contains(&t.len())
                            && t.bytes()
                                .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
                    })
                    .ok_or_else(|| invalid("Falta token."))?;
                self.run(&["space-create-confirm", token])
            }
            "cloud_space_recover" => {
                let words = text(args, "words")?
                    .filter(|w| !w.trim().is_empty() && w.len() <= 4096)
                    .ok_or_else(|| invalid("Faltan las 24 palabras."))?;
                self.run_with(&["space-recover"], &json!({"words": words}))
            }
            "cloud_device_approve" => {
                let t = thumbprint(args)?.ok_or_else(|| invalid("Falta key_thumbprint."))?;
                let words = six_words(args)?;
                let answer = self.run_with(&["device-approve", t], &json!({"words": words}))?;
                self.ask();
                Ok(answer)
            }
            "cloud_device_reject" => {
                let t = thumbprint(args)?.ok_or_else(|| invalid("Falta key_thumbprint."))?;
                self.run(&["device-reject", t])
            }
            "cloud_sync_state" => {
                let mut state = self.run(&["sync-state"])?;
                let schedule = match self.sync.lock().ok().and_then(|s| s.clone()) {
                    Some(shared) => shared.view(),
                    None => json!({"last_poll_at": null, "next_poll_at": null}),
                };
                let published = lock(&self.last_publish).clone();
                if let Some(state) = state.as_object_mut() {
                    for extra in [&schedule, &published] {
                        for (key, value) in extra.as_object().into_iter().flatten() {
                            state.insert(key.clone(), value.clone());
                        }
                    }
                }
                Ok(state)
            }
            "cloud_sync_set" => {
                let on = match args.get("enabled") {
                    Some(Value::Bool(b)) => *b,
                    _ => return Err(invalid("enabled es true o false.")),
                };
                let answer = self.run(&["sync-set", if on { "on" } else { "off" }])?;
                if on && let Some(shared) = self.sync.lock().ok().and_then(|s| s.clone()) {
                    shared.ask();
                }
                Ok(answer)
            }
            "cloud_sync_now" => match self.sync.lock().ok().and_then(|s| s.clone()) {
                Some(shared) => Ok(json!({"started": shared.ask()})),
                // A one-off call, without the serving agent's loop: the pass runs here.
                None => {
                    let changed = self.pass(super::sync::Reason::Asked);
                    if changed.is_some_and(|n| n > 0) && !super::qa() {
                        super::sync::notify();
                    }
                    Ok(json!({"started": true}))
                }
            },
            "cloud_sync_forget" => {
                let device = text(args, "device_id")?
                    .filter(|d| is_uuid4(d))
                    .ok_or_else(|| invalid("device_id es el UUID de un dispositivo."))?;
                let app = text(args, "app")?
                    .filter(|a| is_app(a))
                    .ok_or_else(|| invalid("app es el nombre de una app."))?;
                self.run(&["sync-forget", device, app])
            }
            "cloud_publish_state" => {
                let mut state = self.run(&["publish-state"])?;
                lock(&self.docs).annotate(&mut state, Instant::now());
                Ok(state)
            }
            "cloud_publish_set" => {
                let app = text(args, "app")?
                    .filter(|a| is_app(a))
                    .ok_or_else(|| invalid("app es el nombre de una app."))?;
                let on =
                    flag(args, "enabled")?.ok_or_else(|| invalid("enabled es true o false."))?;
                let history = flag(args, "history")?;
                if !on && history.is_some() {
                    return Err(invalid("history va sólo al activar."));
                }
                let answer = {
                    let _writing = lock(&self.writing);
                    match (on, history) {
                        (true, Some(true)) => {
                            self.run(&["publish-set", app, "on", "--with-history"])
                        }
                        (true, _) => self.run(&["publish-set", app, "on"]),
                        (false, _) => self.run(&["publish-set", app, "off"]),
                    }?
                };
                // The first head goes out with the next pass: ask for it now.
                if on && let Some(shared) = lock(&self.sync).clone() {
                    shared.ask();
                }
                Ok(answer)
            }
            "cloud_doc_set" => {
                let doc = doc_arg(args)?;
                let on =
                    flag(args, "enabled")?.ok_or_else(|| invalid("enabled es true o false."))?;
                let answer = {
                    let _writing = lock(&self.writing);
                    self.run(&["doc-set", doc, if on { "on" } else { "off" }])?
                };
                if !on {
                    lock(&self.docs).drop_pending(doc);
                }
                Ok(answer)
            }
            "cloud_doc_publish" => self.publish_doc(args),
            "cloud_doc_read" => {
                let doc = doc_arg(args)?;
                self.run(&["doc-read", doc])
            }
            _ => Err(RpcError::new("unknown_method", "No hay ese método.")),
        }
    }

    fn login_view(&self) -> Value {
        let Ok(state) = self.login.lock() else {
            return Value::Null;
        };
        match (&state.pending, &state.failed) {
            (Some(p), _) => json!({"state": "waiting", "url": p.url, "since": p.since}),
            (None, Some((code, message))) => {
                json!({"state": "failed", "code": code, "message": message})
            }
            (None, None) => Value::Null,
        }
    }

    fn state(&self) -> Result<Value, RpcError> {
        let status = self.run(&["status"]);
        let login = self.login_view();
        match status {
            Ok(me) => Ok(json!({
                "logged_in": true, "principal": me["principal"], "scopes": me["scopes"],
                "device": me["device"], "login": login,
            })),
            Err(e) if e.error().code == "not_logged_in" => {
                Ok(json!({"logged_in": false, "login": login}))
            }
            Err(e) if e.error().code == "device_revoked" => {
                Ok(json!({"logged_in": false, "revoked": true, "login": login}))
            }
            Err(e) => Err(e),
        }
    }

    /// Kills the login in progress, if any.
    fn cancel(&self) -> bool {
        let Ok(mut state) = self.login.lock() else {
            return false;
        };
        match state.pending.take() {
            Some(p) => {
                if let Ok(mut c) = p.child.lock() {
                    let _ = c.kill();
                }
                true
            }
            None => false,
        }
    }

    fn start_login(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let name = text(args, "device_name")?;
        let open = match args.get("open_browser") {
            None | Some(Value::Null) => true,
            Some(Value::Bool(b)) => *b,
            Some(_) => return Err(invalid("open_browser es true o false.")),
        };
        let restart = args.get("restart") == Some(&Value::Bool(true));
        let claim = flag(args, "claim")? == Some(true);
        let mut state = self
            .login
            .lock()
            .map_err(|_| RpcError::new("internal_error", "login lock"))?;
        if let Some(p) = &state.pending {
            let running = p
                .child
                .lock()
                .is_ok_and(|mut c| matches!(c.try_wait(), Ok(None)));
            if running && !restart {
                return Ok(json!({"state": "waiting", "url": p.url, "since": p.since}));
            }
            if let Ok(mut c) = p.child.lock() {
                let _ = c.kill();
            }
            state.pending = None;
        }
        state.failed = None;

        let mut words = vec!["login"];
        if !open {
            words.push("--no-open");
        }
        if claim {
            words.push("--claim");
        }
        if let Some(n) = name {
            words.extend(["--name", n]);
        }
        let mut child = self
            .command(&words)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| {
                RpcError::new(
                    "cloud_module_error",
                    format!("No se pudo correr el módulo de la nube: {e}"),
                )
            })?;
        let (stdout, stderr) = (child.stdout.take(), child.stderr.take());
        let child = Arc::new(Mutex::new(child));

        // The URL comes as one JSON line on stderr; the end, as the module's answer on stdout. Whichever comes
        // first answers this request. The end is sent before touching the shared state, which this request holds
        // until it has stored the pending login.
        enum Event {
            Url(String),
            Done(Result<Value, RpcError>),
        }
        let (tx, rx) = mpsc::channel::<Event>();
        if let Some(err) = stderr {
            let tx = tx.clone();
            std::thread::spawn(move || {
                for line in BufReader::new(err).lines().map_while(Result::ok) {
                    if let Some(url) = serde_json::from_str::<Value>(&line)
                        .ok()
                        .and_then(|v| v["login_url"].as_str().map(str::to_owned))
                    {
                        let _ = tx.send(Event::Url(url));
                    }
                }
            });
        }
        {
            let (child, shared) = (child.clone(), self.login.clone());
            std::thread::spawn(move || {
                let mut out = String::new();
                if let Some(mut s) = stdout {
                    let _ = s.read_to_string(&mut out);
                }
                while let Ok(Ok(None)) = child.lock().map(|mut c| c.try_wait()) {
                    std::thread::sleep(Duration::from_millis(50));
                }
                let result = envelope(&out);
                let failed = result
                    .as_ref()
                    .err()
                    .map(|e| (e.error().code.to_string(), e.error().message.to_string()));
                let _ = tx.send(Event::Done(result));
                if let Ok(mut s) = shared.lock()
                    && s.pending
                        .as_ref()
                        .is_some_and(|p| Arc::ptr_eq(&p.child, &child))
                {
                    s.pending = None;
                    s.failed = failed;
                }
            });
        }
        match rx.recv_timeout(URL_TIMEOUT) {
            Ok(Event::Url(url)) => {
                let since = nu9ve_device::now_utc();
                state.pending = Some(Pending {
                    child,
                    url: url.clone(),
                    since: since.clone(),
                });
                Ok(json!({"state": "waiting", "url": url, "since": since}))
            }
            // The module ended before the browser: no network, a bad server, a bad name.
            Ok(Event::Done(result)) => Err(result.err().unwrap_or_else(|| {
                RpcError::new("cloud_module_error", "El módulo terminó sin dar la URL.")
            })),
            Err(_) => {
                if let Ok(mut c) = child.lock() {
                    let _ = c.kill();
                }
                Err(RpcError::new(
                    "cloud_unreachable",
                    "No se pudo empezar a entrar.",
                ))
            }
        }
    }
}
