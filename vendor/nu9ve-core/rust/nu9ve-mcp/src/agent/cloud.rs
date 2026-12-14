//! `cloud_v1` (nu9ve-agent-v1 §5.2): the suite account of this machine, for the apps. The account lives in a
//! separate module, `nu9ve-cloud`, beside the agent's binary; the agent announces `cloud_v1` only when it is
//! there and trusted, and runs it once per request (`nu9ve-cloud --json <command>`). The module keeps its key and
//! session, and serializes its own refreshes; the agent keeps only the login in progress.
//!
//! - `cloud_state`: logged in or not, who, and this device; and the login in progress or the last one failed.
//! - `cloud_login`: starts a login in the system's browser and answers with its URL; `cloud_login_cancel` ends it.
//! - `cloud_logout`, `cloud_devices`, `cloud_device_rename`, `cloud_device_revoke`.

use nu9ve_engine::RpcError;
use serde_json::{Map, Value, json};
use std::io::{BufRead, BufReader, Read};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex, mpsc};
use std::time::{Duration, Instant};

pub const CAPABILITY: &str = "cloud_v1";
pub const METHODS: [&str; 7] = [
    "cloud_state",
    "cloud_login",
    "cloud_login_cancel",
    "cloud_logout",
    "cloud_devices",
    "cloud_device_rename",
    "cloud_device_revoke",
];
/// In QA only: the module to run instead of the one beside the binary.
const MODULE_OVERRIDE: &str = "NU9VE_CLOUD_BIN";
/// A request to the module, whole: it may refresh its session first (two calls to the network).
const REQUEST_TIMEOUT: Duration = Duration::from_secs(60);
/// How long the module may take to give the login URL (it reads the server's metadata first).
const URL_TIMEOUT: Duration = Duration::from_secs(20);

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
    #[cfg(not(any(unix, target_os = "macos")))]
    let _ = module;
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
    pub fn find(agent_dir: &Path) -> Option<Self> {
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
        })
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut c = Command::new(&self.module);
        c.arg("--json").args(args).stdin(Stdio::null());
        if let Some(dir) = &self.qa_dir
            && std::env::var_os("NU9VE_CLOUD_DIR").is_none()
        {
            c.env("NU9VE_CLOUD_DIR", dir);
        }
        c
    }

    /// One request to the module, waited for.
    fn run(&self, args: &[&str]) -> Result<Value, RpcError> {
        let unavailable = |e: std::io::Error| {
            RpcError::new(
                "cloud_module_error",
                format!("No se pudo correr el módulo de la nube: {e}"),
            )
        };
        let mut child = self
            .command(args)
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(unavailable)?;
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
        let deadline = Instant::now() + REQUEST_TIMEOUT;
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
                self.run(&["logout"]).map(|_| json!({"logged_in": false}))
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
                self.run(&["revoke", t])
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
