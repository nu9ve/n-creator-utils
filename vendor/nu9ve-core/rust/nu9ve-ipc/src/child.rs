//! A client for an engine launched as a child that serves lines on stdin and stdout
//! (nu9ve-engine-v1 §1, §8), and a session that prefers a live engine on its socket
//! (registry §6) and falls back to the installed one (registry §10).
//!
//! The child runs `<program> <args…> serve` in its own process group, with stdin and stdout
//! piped and stderr discarded or appended to a log. Each request carries a numeric id; the
//! reply must carry the same one. A request that does not get its reply in time, a reply over
//! the size limit or one that breaks the protocol kills the whole group: the next request of a
//! [`Session`] starts another child.
//!
//! Errors never carry a path (registry §10.5): the wording for people stays with the app.

use serde_json::{Map, Value, json};
use std::ffi::OsString;
use std::fmt;
use std::io::{self, BufRead, BufReader, Read, Write};
use std::path::PathBuf;
use std::process::{ChildStdin, ChildStdout, Command, Stdio};
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender};
use std::time::{Duration, Instant};

use crate::client::{self, BUSY_RETRY_DELAYS, MAX_FRAME_BYTES};
use crate::installed::{self, Found, Launch, Missing, Serve};
use crate::registry::{self, Record};

/// The largest reply line read from a child (engine §6.1 asks for at least 16 MiB).
pub const DEFAULT_REPLY_LIMIT: usize = 64 * 1024 * 1024;
/// How long a request waits for its reply, `engine_info` included.
pub const DEFAULT_REQUEST_TIMEOUT: Duration = Duration::from_secs(120);
/// How long [`Child::close`] waits for the child to leave after closing stdin.
pub const DEFAULT_CLOSE_GRACE: Duration = Duration::from_secs(2);
/// How long a live engine has to answer `engine_info` before the session launches its own child.
pub const LIVE_PROBE_TIMEOUT: Duration = Duration::from_secs(2);
/// The `contract` of `engine_info` that [`Checks::contract`] requires.
pub const ENGINE_CONTRACT: &str = "nu9ve-engine/1";

/// Why a request has no data. [`ChildError::code`] is stable; the message is not for people.
#[derive(Clone, Debug, PartialEq)]
pub enum ChildError {
    /// `not_installed` (registry §10.5): no record, or the app was removed.
    NotInstalled,
    /// `engine_rejected` (registry §10.5), with the reason of §10.1 or §10.4, or `serve_frames`
    /// when the installed engine serves frames and not lines.
    Rejected(&'static str),
    /// `engine_missing` (engine §7): there is nothing to run at the program.
    EngineMissing,
    /// `startup_failed` (engine §7): the system did not start the child.
    StartupFailed(io::ErrorKind),
    /// `incompatible_engine` (engine §4), with the check that failed: `contract_mismatch`,
    /// `protocol_mismatch`, `method_missing` or `bad_engine_info`.
    Incompatible(&'static str),
    /// A live engine's socket that is not usable: `engine_unavailable`, `unsafe_endpoint` or
    /// `peer_user` (engine §7, §9).
    Unavailable(&'static str),
    /// `timeout`: no reply in time. The request may or may not have run (engine §6.3, §6.5).
    Timeout,
    /// `connection_lost`: the engine left or closed its output before replying.
    ConnectionLost,
    /// `request_too_large`: the request does not fit in 1 MiB; nothing was sent.
    RequestTooLarge,
    /// `response_too_large`: the reply is over the client's limit (engine §6.1).
    ResponseTooLarge,
    /// `invalid_response`: an invalid envelope or a reply with another id (engine §2.1).
    InvalidResponse,
    /// The engine's own error, `engine_busy` included once the retries ran out. `error` is the
    /// whole `error` object, with `reason`, `retryable` and the app's fields.
    Engine {
        code: String,
        message: String,
        error: Value,
    },
}

impl ChildError {
    pub fn code(&self) -> &str {
        match self {
            Self::NotInstalled => "not_installed",
            Self::Rejected(_) => "engine_rejected",
            Self::EngineMissing => "engine_missing",
            Self::StartupFailed(_) => "startup_failed",
            Self::Incompatible(_) => "incompatible_engine",
            Self::Unavailable(code) => code,
            Self::Timeout => "timeout",
            Self::ConnectionLost => "connection_lost",
            Self::RequestTooLarge => "request_too_large",
            Self::ResponseTooLarge => "response_too_large",
            Self::InvalidResponse => "invalid_response",
            Self::Engine { code, .. } => code,
        }
    }

    /// `details.reason` of `engine_rejected` and `incompatible_engine`.
    pub fn reason(&self) -> Option<&'static str> {
        match self {
            Self::Rejected(reason) | Self::Incompatible(reason) => Some(reason),
            _ => None,
        }
    }

    /// The suite's `{code, message}` (nu9ve-json-v1 §9).
    pub fn to_error(&self) -> nu9ve_json::Error {
        nu9ve_json::Error::new(self.code(), self.to_string())
    }

    fn from_socket(error: nu9ve_json::Error) -> Self {
        match error.code.as_str() {
            "timeout" => Self::Timeout,
            "connection_lost" => Self::ConnectionLost,
            "request_too_large" => Self::RequestTooLarge,
            "engine_unavailable" => Self::Unavailable("engine_unavailable"),
            "unsafe_endpoint" => Self::Unavailable("unsafe_endpoint"),
            "peer_user" => Self::Unavailable("peer_user"),
            _ => Self::Engine {
                error: json!({"code": error.code, "message": error.message}),
                code: error.code,
                message: error.message,
            },
        }
    }
}

impl fmt::Display for ChildError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NotInstalled => f.write_str("The app is not installed."),
            Self::Rejected(reason) => write!(f, "The installed engine was rejected ({reason})."),
            Self::EngineMissing => f.write_str("There is no engine to run."),
            Self::StartupFailed(kind) => write!(f, "The engine did not start ({kind})."),
            Self::Incompatible(reason) => write!(f, "The engine is not compatible ({reason})."),
            Self::Unavailable(code) => write!(f, "The live engine is not usable ({code})."),
            Self::Timeout => f.write_str("The engine did not answer in time."),
            Self::ConnectionLost => f.write_str("The engine closed before answering."),
            Self::RequestTooLarge => f.write_str("The request does not fit in 1 MiB."),
            Self::ResponseTooLarge => f.write_str("The engine's reply is too large."),
            Self::InvalidResponse => f.write_str("The engine broke the protocol."),
            Self::Engine { message, .. } => f.write_str(message),
        }
    }
}

impl std::error::Error for ChildError {}

impl From<ChildError> for nu9ve_json::Error {
    fn from(error: ChildError) -> Self {
        error.to_error()
    }
}

/// What to run. Apps pass their own override (a development build, QA) as a `Spawn`.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Spawn {
    pub program: PathBuf,
    /// Every argument after the program, `serve` included.
    pub args: Vec<OsString>,
    /// Added to the inherited environment.
    pub env: Vec<(OsString, OsString)>,
    pub current_dir: Option<PathBuf>,
    /// A file that receives stderr, appended; `None` discards it (engine §1: never protocol).
    pub stderr: Option<PathBuf>,
}

impl Spawn {
    /// `<program> <args…> serve`.
    pub fn serve<A: Into<OsString>>(
        program: impl Into<PathBuf>,
        args: impl IntoIterator<Item = A>,
    ) -> Self {
        let mut args: Vec<OsString> = args.into_iter().map(Into::into).collect();
        args.push("serve".into());
        Self {
            program: program.into(),
            args,
            env: Vec::new(),
            current_dir: None,
            stderr: None,
        }
    }

    /// The installed engine of registry §10.3, with the caller's `args` before its own
    /// (`serve [--profile <id>]`). An engine that serves frames is `serve_frames`.
    pub fn from_launch<A: Into<OsString>>(
        launch: &Launch,
        args: impl IntoIterator<Item = A>,
    ) -> Result<Self, ChildError> {
        if launch.serve != Serve::Lines {
            return Err(ChildError::Rejected("serve_frames"));
        }
        let mut all: Vec<OsString> = args.into_iter().map(Into::into).collect();
        all.extend(launch.args.iter().cloned());
        Ok(Self {
            program: launch.program.clone(),
            args: all,
            env: Vec::new(),
            current_dir: None,
            stderr: None,
        })
    }

    pub fn env(mut self, key: impl Into<OsString>, value: impl Into<OsString>) -> Self {
        self.env.push((key.into(), value.into()));
        self
    }

    fn command(&self) -> io::Result<Command> {
        let mut command = Command::new(&self.program);
        command
            .args(&self.args)
            .envs(self.env.iter().map(|(k, v)| (k, v)))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped());
        match &self.stderr {
            Some(path) => {
                let log = std::fs::OpenOptions::new()
                    .create(true)
                    .append(true)
                    .open(path)?;
                command.stderr(log);
            }
            None => {
                command.stderr(Stdio::null());
            }
        }
        if let Some(dir) = &self.current_dir {
            command.current_dir(dir);
        }
        #[cfg(unix)]
        {
            use std::os::unix::process::CommandExt;
            command.process_group(0);
        }
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            // An app without a console would otherwise flash one for each engine.
            command.creation_flags(windows_sys::Win32::System::Threading::CREATE_NO_WINDOW);
        }
        Ok(command)
    }
}

/// Limits of one child.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Options {
    pub timeout: Duration,
    pub reply_limit: usize,
    pub close_grace: Duration,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            timeout: DEFAULT_REQUEST_TIMEOUT,
            reply_limit: DEFAULT_REPLY_LIMIT,
            close_grace: DEFAULT_CLOSE_GRACE,
        }
    }
}

/// What `engine_info` must say before the engine is used (engine §4).
#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct Checks {
    /// `contract` is [`ENGINE_CONTRACT`].
    pub contract: bool,
    /// `protocol` is this one.
    pub protocol: Option<String>,
    /// Each of these methods is in `ported` or `native`.
    pub methods: Vec<String>,
}

impl Checks {
    /// `Ok`, or the first check that fails as the reason of `incompatible_engine`.
    pub fn check(&self, info: &Value) -> Result<(), &'static str> {
        if !info.is_object() {
            return Err("bad_engine_info");
        }
        if self.contract && info.get("contract").and_then(Value::as_str) != Some(ENGINE_CONTRACT) {
            return Err("contract_mismatch");
        }
        if let Some(protocol) = &self.protocol
            && info.get("protocol").and_then(Value::as_str) != Some(protocol.as_str())
        {
            return Err("protocol_mismatch");
        }
        let listed = |method: &str| {
            ["ported", "native"].iter().any(|list| {
                info.get(*list)
                    .and_then(Value::as_array)
                    .is_some_and(|names| names.iter().any(|name| name == method))
            })
        };
        if !self.methods.iter().all(|method| listed(method)) {
            return Err("method_missing");
        }
        Ok(())
    }
}

enum Event {
    Line(Vec<u8>),
    TooLarge,
    Closed,
}

fn read_lines(stdout: ChildStdout, limit: usize, events: Sender<Event>) {
    let mut reader = BufReader::new(stdout);
    loop {
        let mut line = Vec::new();
        let read = (&mut reader)
            .take(limit as u64 + 1)
            .read_until(b'\n', &mut line);
        let event = match read {
            Ok(0) | Err(_) => Event::Closed,
            Ok(_) if line.last() == Some(&b'\n') => {
                line.pop();
                if line.last() == Some(&b'\r') {
                    line.pop();
                }
                if line.iter().all(u8::is_ascii_whitespace) {
                    continue;
                }
                Event::Line(line)
            }
            Ok(_) if line.len() > limit => Event::TooLarge,
            // A line cut by the end of the output: the reply did not arrive.
            Ok(_) => Event::Closed,
        };
        let last = !matches!(event, Event::Line(_));
        if events.send(event).is_err() || last {
            return;
        }
    }
}

/// An engine running as this process's child, speaking lines (engine §1).
pub struct Child {
    process: std::process::Child,
    stdin: Option<ChildStdin>,
    events: Receiver<Event>,
    next_id: u64,
    options: Options,
    info: Option<Value>,
    broken: bool,
}

impl Child {
    /// Start the child without asking it anything.
    pub fn spawn(spawn: &Spawn, options: Options) -> Result<Self, ChildError> {
        let mut command = spawn
            .command()
            .map_err(|e| ChildError::StartupFailed(e.kind()))?;
        let mut process = command.spawn().map_err(|e| match e.kind() {
            io::ErrorKind::NotFound => ChildError::EngineMissing,
            kind => ChildError::StartupFailed(kind),
        })?;
        let (Some(stdin), Some(stdout)) = (process.stdin.take(), process.stdout.take()) else {
            let _ = process.kill();
            let _ = process.wait();
            return Err(ChildError::StartupFailed(io::ErrorKind::BrokenPipe));
        };
        let (sender, events) = mpsc::channel();
        let limit = options.reply_limit;
        let reader = std::thread::Builder::new()
            .name("nu9ve-ipc-child".into())
            .spawn(move || read_lines(stdout, limit, sender));
        let mut child = Self {
            process,
            stdin: Some(stdin),
            events,
            next_id: 1,
            options,
            info: None,
            broken: false,
        };
        if let Err(e) = reader {
            child.kill();
            return Err(ChildError::StartupFailed(e.kind()));
        }
        Ok(child)
    }

    /// Start the child, ask `engine_info` first and check it. A child that fails is closed.
    pub fn open(spawn: &Spawn, options: Options, checks: &Checks) -> Result<Self, ChildError> {
        let mut child = Self::spawn(spawn, options)?;
        let info = child.request("engine_info", None)?;
        if let Err(reason) = checks.check(&info) {
            child.close();
            return Err(ChildError::Incompatible(reason));
        }
        child.info = Some(info);
        Ok(child)
    }

    /// The `engine_info` that [`Child::open`] checked.
    pub fn engine_info(&self) -> Option<&Value> {
        self.info.as_ref()
    }

    pub fn id(&self) -> u32 {
        self.process.id()
    }

    /// `false` after a timeout, a lost connection or a protocol error: the process is gone.
    pub fn is_usable(&self) -> bool {
        !self.broken
    }

    /// [`Child::request_with`] with no key and the default timeout.
    pub fn request(&mut self, method: &str, params: Option<Value>) -> Result<Value, ChildError> {
        self.request_with(method, params, None, self.options.timeout)
    }

    /// Send one request and wait for the reply with its id. `params` must be an object or `None`.
    pub fn request_with(
        &mut self,
        method: &str,
        params: Option<Value>,
        idempotency_key: Option<&str>,
        timeout: Duration,
    ) -> Result<Value, ChildError> {
        if self.broken {
            return Err(ChildError::ConnectionLost);
        }
        let id = self.next_id;
        self.next_id += 1;
        let mut message = json!({"id": id, "method": method});
        if let Some(params) = params {
            message["params"] = params;
        }
        if let Some(key) = idempotency_key {
            message["idempotency_key"] = json!(key);
        }
        let mut line = serde_json::to_vec(&message).map_err(|_| ChildError::InvalidResponse)?;
        if line.len() > MAX_FRAME_BYTES {
            return Err(ChildError::RequestTooLarge);
        }
        line.push(b'\n');
        let sent = match self.stdin.as_mut() {
            Some(stdin) => stdin.write_all(&line).and_then(|()| stdin.flush()),
            None => Err(io::ErrorKind::BrokenPipe.into()),
        };
        if sent.is_err() {
            return Err(self.fail(ChildError::ConnectionLost));
        }
        let deadline = Instant::now() + timeout;
        let bytes = match self
            .events
            .recv_timeout(deadline.saturating_duration_since(Instant::now()))
        {
            Ok(Event::Line(bytes)) => bytes,
            Ok(Event::TooLarge) => return Err(self.fail(ChildError::ResponseTooLarge)),
            Ok(Event::Closed) | Err(RecvTimeoutError::Disconnected) => {
                return Err(self.fail(ChildError::ConnectionLost));
            }
            Err(RecvTimeoutError::Timeout) => return Err(self.fail(ChildError::Timeout)),
        };
        match parse_reply(&bytes, id) {
            Err(ChildError::InvalidResponse) => Err(self.fail(ChildError::InvalidResponse)),
            other => other,
        }
    }

    /// Close stdin, wait the grace period for the child to leave, then kill its group.
    pub fn close(mut self) {
        self.shutdown();
    }

    fn fail(&mut self, error: ChildError) -> ChildError {
        self.kill();
        error
    }

    fn kill(&mut self) {
        self.broken = true;
        self.stdin = None;
        if matches!(self.process.try_wait(), Ok(None)) {
            #[cfg(unix)]
            if let Ok(group) = libc::pid_t::try_from(self.process.id()) {
                // SAFETY: kill has no memory preconditions; the group is the child's own, and the
                // unreaped leader keeps its id from being reused.
                unsafe { libc::kill(-group, libc::SIGKILL) };
            }
            let _ = self.process.kill();
        }
        let _ = self.process.wait();
    }

    fn shutdown(&mut self) {
        if self.broken {
            return;
        }
        self.stdin = None;
        let deadline = Instant::now() + self.options.close_grace;
        while Instant::now() < deadline {
            if !matches!(self.process.try_wait(), Ok(None)) {
                break;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        self.kill();
    }
}

impl Drop for Child {
    fn drop(&mut self) {
        self.shutdown();
    }
}

fn valid_code(code: &str) -> bool {
    (1..=64).contains(&code.len()) && code.bytes().all(|b| b.is_ascii_lowercase() || b == b'_')
}

/// The `{id, ok, data | error}` envelope of engine §3, for the request with `id`.
fn parse_reply(bytes: &[u8], id: u64) -> Result<Value, ChildError> {
    let Ok(Value::Object(mut reply)) = serde_json::from_slice::<Value>(bytes) else {
        return Err(ChildError::InvalidResponse);
    };
    let same_id = reply
        .get("id")
        .is_some_and(|got| got.is_u64() && got.as_u64() == Some(id));
    if !same_id {
        return Err(ChildError::InvalidResponse);
    }
    match (
        reply.get("ok"),
        reply.contains_key("data"),
        reply.get("error"),
    ) {
        (Some(Value::Bool(true)), true, None) => Ok(reply.remove("data").unwrap_or(Value::Null)),
        (Some(Value::Bool(false)), false, Some(Value::Object(error))) => {
            let error: &Map<String, Value> = error;
            let code = error.get("code").and_then(Value::as_str);
            let message = error.get("message").and_then(Value::as_str);
            match (code, message) {
                (Some(code), Some(message)) if valid_code(code) => Err(ChildError::Engine {
                    code: code.to_owned(),
                    message: message.to_owned(),
                    error: Value::Object(error.clone()),
                }),
                _ => Err(ChildError::InvalidResponse),
            }
        }
        _ => Err(ChildError::InvalidResponse),
    }
}

/// The engine of an installed app (registry §10).
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct App {
    pub app: String,
    pub profile_id: Option<String>,
    /// The registry folder. `None` never talks to a live engine: the caller turns live routing off,
    /// for example when its child must use a state folder of its own.
    pub engines: Option<PathBuf>,
    /// The folder of installed apps.
    pub installed: Option<PathBuf>,
    /// Added before the installed command line (`serve [--profile <id>]`).
    pub args: Vec<OsString>,
    /// Added to the child's environment.
    pub env: Vec<(OsString, OsString)>,
    pub stderr: Option<PathBuf>,
}

impl App {
    /// The app in the default folders (`registry::default_dir`, `installed::default_dir`).
    pub fn new(app: &str) -> Self {
        Self {
            app: app.to_owned(),
            profile_id: None,
            engines: registry::default_dir(),
            installed: installed::default_dir(),
            args: Vec::new(),
            env: Vec::new(),
            stderr: None,
        }
    }

    /// Always launch the child, even when the app has a live engine.
    pub fn without_live(mut self) -> Self {
        self.engines = None;
        self
    }
}

/// Who a [`Session`] talks to.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum Target {
    /// This command, always as a child: an explicit override (development, QA).
    Command(Spawn),
    /// The live engine of the app if it passes the checks, else its installed engine as a child.
    App(App),
}

/// Where the open session sends its requests.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum RouteKind {
    Live,
    Child,
}

enum Route {
    Live { record: Box<Record>, info: Value },
    Child(Child),
}

/// One engine for a whole session: opened on the first request and reused. When the child dies
/// or the live engine stops answering, the next request opens again (engine §8).
pub struct Session {
    target: Target,
    options: Options,
    checks: Checks,
    busy_delays: Vec<Duration>,
    route: Option<Route>,
}

impl Session {
    pub fn new(target: Target, options: Options, checks: Checks) -> Self {
        Self {
            target,
            options,
            checks,
            busy_delays: BUSY_RETRY_DELAYS.to_vec(),
            route: None,
        }
    }

    /// The waits before resending to a live engine after `engine_busy` (default [`BUSY_RETRY_DELAYS`]).
    pub fn with_busy_delays(mut self, delays: &[Duration]) -> Self {
        self.busy_delays = delays.to_vec();
        self
    }

    /// Open now instead of on the first request. Does nothing when already open.
    pub fn open(&mut self) -> Result<RouteKind, ChildError> {
        if let Some(route) = self.route() {
            return Ok(route);
        }
        let route = match &self.target {
            Target::Command(spawn) => Route::Child(Child::open(spawn, self.options, &self.checks)?),
            Target::App(app) => self.open_app(app)?,
        };
        self.route = Some(route);
        Ok(self.route().unwrap_or(RouteKind::Child))
    }

    fn open_app(&self, app: &App) -> Result<Route, ChildError> {
        let profile = app.profile_id.as_deref();
        if let Ok(Found::Live(record)) =
            installed::find(app.engines.as_deref(), None, &app.app, profile)
            && let Ok(info) =
                client::request(&record, "engine_info", None, None, LIVE_PROBE_TIMEOUT)
            && self.checks.check(&info).is_ok()
        {
            return Ok(Route::Live { record, info });
        }
        let launch = match installed::find(None, app.installed.as_deref(), &app.app, profile) {
            Ok(Found::Installed(launch)) => launch,
            Ok(Found::Live(_)) | Err(Missing::NotInstalled) => {
                return Err(ChildError::NotInstalled);
            }
            Err(missing) => {
                return Err(ChildError::Rejected(missing.reason().unwrap_or("unknown")));
            }
        };
        let mut spawn = Spawn::from_launch(&launch, app.args.iter().cloned())?;
        spawn.env.clone_from(&app.env);
        spawn.stderr.clone_from(&app.stderr);
        Ok(Route::Child(Child::open(
            &spawn,
            self.options,
            &self.checks,
        )?))
    }

    /// Where requests go now, `None` before opening or after the engine was lost.
    pub fn route(&self) -> Option<RouteKind> {
        match self.route {
            None => None,
            Some(Route::Live { .. }) => Some(RouteKind::Live),
            Some(Route::Child(_)) => Some(RouteKind::Child),
        }
    }

    /// The checked `engine_info` of the open engine.
    pub fn engine_info(&self) -> Option<&Value> {
        match &self.route {
            None => None,
            Some(Route::Live { info, .. }) => Some(info),
            Some(Route::Child(child)) => child.engine_info(),
        }
    }

    /// [`Session::request_with`] with no key and the default timeout.
    pub fn request(&mut self, method: &str, params: Option<Value>) -> Result<Value, ChildError> {
        self.request_with(method, params, None, self.options.timeout)
    }

    /// Open if needed and send. A live engine gets the request again after `engine_busy`
    /// (engine §6.5). Nothing is resent after a timeout or a lost connection: a write may have run.
    pub fn request_with(
        &mut self,
        method: &str,
        params: Option<Value>,
        idempotency_key: Option<&str>,
        timeout: Duration,
    ) -> Result<Value, ChildError> {
        self.open()?;
        let result = match &mut self.route {
            Some(Route::Live { record, .. }) => client::request_retrying_busy(
                record,
                method,
                params,
                idempotency_key,
                timeout,
                &self.busy_delays,
            )
            .map_err(ChildError::from_socket),
            Some(Route::Child(child)) => {
                child.request_with(method, params, idempotency_key, timeout)
            }
            None => Err(ChildError::ConnectionLost),
        };
        let lost = match &self.route {
            Some(Route::Live { .. }) => matches!(
                result,
                Err(ChildError::ConnectionLost | ChildError::Unavailable(_))
            ),
            Some(Route::Child(child)) => !child.is_usable(),
            None => false,
        };
        if lost {
            self.route = None;
        }
        result
    }

    /// Close the child, if there is one ([`Child::close`]). The next request opens again.
    pub fn close(&mut self) {
        if let Some(Route::Child(child)) = self.route.take() {
            child.close();
        }
    }
}
