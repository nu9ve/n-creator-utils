//! The connection to the agent (§2, §7): a framed Unix socket, or a named pipe on Windows, read on its own
//! thread, the wait for an agent that went away, and direct mode until it comes back.

use crate::frame::{self, Decoder};
use crate::{Effect, Event, GRACE, Item, LEAVE_DELAY, Session, State};
use serde_json::Value;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

#[cfg(unix)]
use unix as system;
#[cfg(windows)]
use windows as system;

pub use system::trusted;
use system::{Stream, close, connect};

/// How long a write may wait for an agent that does not read.
const WRITE_LIMIT: Duration = Duration::from_secs(1);

/// Who owns the controller now.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Mode {
    /// Connected to the agent: the app must not open the controller.
    Agent,
    /// The agent went away or released it (§7): for up to [`GRACE`] the client retries; the app waits
    /// with the controller closed.
    Waiting,
    /// No agent: the app opens the controller itself (§1, direct mode), and the client waits for the
    /// agent by events on its runtime folder.
    Direct,
}

/// What the app hears, in order, on the client's threads (and on the caller's in [`Client::start`]).
#[derive(Clone, Debug, PartialEq)]
pub enum Notice {
    /// [`Mode::Agent`] comes **before** the client connects: the app lets go of the controller in the
    /// callback (blackout, close its port), so the agent never draws on a device the app still draws.
    Mode(Mode),
    Event(Event),
}

#[derive(Clone, Debug)]
pub struct Config {
    /// `<agent folder>/runtime/surface`: the socket, or on Windows the file that names the pipe.
    pub socket: PathBuf,
    /// §7: how long to wait for an agent that went away. [`GRACE`] but in tests.
    pub grace: Duration,
}

impl Config {
    /// The socket of an agent folder ([`agent_folder`]).
    pub fn new(agent_folder: &Path) -> Self {
        Self {
            socket: agent_folder.join("runtime").join("surface"),
            grace: GRACE,
        }
    }
}

/// nu9ve-agent-v1 §1: `NU9VE_AGENT_DIR` (absolute only) or `~/Library/Application Support/nu9ve/agent` on
/// macOS and `%LOCALAPPDATA%\nu9ve\agent` on Windows.
pub fn agent_folder() -> Option<PathBuf> {
    if let Some(over) = std::env::var_os("NU9VE_AGENT_DIR") {
        let over = PathBuf::from(over);
        return over.is_absolute().then_some(over);
    }
    if cfg!(target_os = "macos") {
        let home = std::env::var_os("HOME")?;
        return Some(PathBuf::from(home).join("Library/Application Support/nu9ve/agent"));
    }
    if cfg!(windows) {
        let local = PathBuf::from(std::env::var_os("LOCALAPPDATA")?);
        return local
            .is_absolute()
            .then(|| local.join("nu9ve").join("agent"));
    }
    None
}

#[cfg(unix)]
mod unix {
    use std::io;
    use std::os::unix::fs::{FileTypeExt, MetadataExt};
    use std::path::Path;

    pub use std::os::unix::net::UnixStream as Stream;

    /// §2: a socket of this user, `0600` or tighter, never through a link.
    pub fn trusted(path: &Path) -> bool {
        let Ok(meta) = std::fs::symlink_metadata(path) else {
            return false;
        };
        meta.file_type().is_socket()
            && Some(meta.uid()) == nu9ve_ipc::current_uid()
            && meta.mode() & 0o077 == 0
    }

    pub fn connect(path: &Path) -> io::Result<Stream> {
        let stream = Stream::connect(path)?;
        stream.set_write_timeout(Some(super::WRITE_LIMIT))?;
        Ok(stream)
    }

    /// Ends the reads and writes of every clone.
    pub fn close(stream: &Stream) {
        let _ = stream.shutdown(std::net::Shutdown::Both);
    }
}

#[cfg(windows)]
mod windows {
    use serde_json::Value;
    use std::io::{self, Read};
    use std::path::Path;
    use std::time::Duration;

    pub use nu9ve_ipc::pipe::Stream;

    /// §2: every surface pipe is called like this, with 32 hex digits after it.
    const PIPE: &str = r"\\.\pipe\nu9ve-surface-";
    const MAX_FILE: u64 = 4096;
    /// How long to wait for a free instance of the pipe.
    const CONNECT_LIMIT: Duration = Duration::from_secs(1);

    /// The pipe that `runtime\surface` names and the agent that serves it, if that agent still runs.
    fn endpoint(path: &Path) -> Option<(String, u32)> {
        // Never through a link.
        if !std::fs::symlink_metadata(path).ok()?.is_file() {
            return None;
        }
        let mut text = String::new();
        std::fs::File::open(path)
            .ok()?
            .take(MAX_FILE)
            .read_to_string(&mut text)
            .ok()?;
        let v: Value = serde_json::from_str(&text).ok()?;
        let pipe = v["pipe"].as_str()?;
        let pid = u32::try_from(v["pid"].as_u64()?).ok()?;
        let random = pipe.strip_prefix(PIPE)?;
        let named = random.len() == 32 && random.bytes().all(|b| b.is_ascii_hexdigit());
        let alive = nu9ve_ipc::process(pid)
            .is_some_and(|p| Some(p.start_us) == v["process_start_us"].as_u64());
        (v["contract"] == crate::CONTRACT && named && alive).then(|| (pipe.to_owned(), pid))
    }

    /// §2: the file names a pipe of an agent that still runs. That its process is this user's is checked on
    /// the pipe itself, when connecting.
    pub fn trusted(path: &Path) -> bool {
        endpoint(path).is_some()
    }

    pub fn connect(path: &Path) -> io::Result<Stream> {
        let (pipe, pid) = endpoint(path).ok_or(io::ErrorKind::NotFound)?;
        let mut stream = nu9ve_ipc::pipe::connect(&pipe, pid, CONNECT_LIMIT)
            .map_err(|e| io::Error::other(e.to_string()))?;
        stream.set_write_timeout(Some(super::WRITE_LIMIT))?;
        Ok(stream)
    }

    /// Ends the reads and writes of every clone.
    pub fn close(stream: &Stream) {
        stream.shutdown();
    }
}

type Callback = Box<dyn Fn(Notice) + Send + Sync>;

struct Inner {
    session: Session,
    stream: Option<Stream>,
    generation: u64,
    mode: Mode,
    stopped: bool,
    /// The kqueue of the direct-mode watch, to wake it on `stop`.
    #[cfg(target_os = "macos")]
    watch: Option<i32>,
    #[cfg(windows)]
    watch: Option<nu9ve_ipc::watch::Stopper>,
}

struct Shared {
    config: Config,
    inner: Mutex<Inner>,
    /// Held while a notice is decided and delivered, so notices never cross between threads.
    delivery: Mutex<()>,
    on: Callback,
}

/// The app side of the surface: one per app, for the life of its controller (§1: one connection per app).
/// Dropping it is [`Client::stop`].
pub struct Client {
    shared: Arc<Shared>,
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

fn write(stream: &mut Option<Stream>, message: &Value) {
    let (Some(s), Some(bytes)) = (stream.as_mut(), frame::encode(message)) else {
        return;
    };
    // A failed write closes nothing here: the reader sees the end and the client goes on from there.
    let _ = s.write_all(&bytes);
}

impl Shared {
    fn notify(&self, notice: Notice) {
        (self.on)(notice);
    }

    /// Sets the mode and tells the app. Call with `delivery` held.
    fn set_mode(&self, mode: Mode) {
        let changed = {
            let mut inner = lock(&self.inner);
            let changed = inner.mode != mode;
            inner.mode = mode;
            changed
        };
        if changed {
            self.notify(Notice::Mode(mode));
        }
    }

    /// Checks the socket and connects. On failure the mode goes to `fallback`, so an app that let go of
    /// the controller opens it again. Call with `delivery` held.
    fn attempt(self: &Arc<Self>, fallback: Mode) -> bool {
        if lock(&self.inner).stopped || !trusted(&self.config.socket) {
            return false;
        }
        self.set_mode(Mode::Agent);
        let stream = connect(&self.config.socket).and_then(|s| {
            let reader = s.try_clone()?;
            Ok((s, reader))
        });
        let Ok((stream, reader)) = stream else {
            self.set_mode(fallback);
            return false;
        };
        let generation = {
            let mut inner = lock(&self.inner);
            if inner.stopped {
                return false;
            }
            inner.generation += 1;
            let hello = inner.session.hello();
            inner.stream = Some(stream);
            write(&mut inner.stream, &hello);
            inner.generation
        };
        let shared = self.clone();
        std::thread::spawn(move || shared.read(reader, generation));
        true
    }

    fn read(self: Arc<Self>, mut stream: Stream, generation: u64) {
        let mut decoder = Decoder::default();
        let mut chunk = vec![0u8; 16 * 1024];
        'read: loop {
            let n = match stream.read(&mut chunk) {
                Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                Ok(0) | Err(_) => break,
                Ok(n) => n,
            };
            decoder.push(&chunk[..n]);
            loop {
                let message = match decoder.next_frame() {
                    Ok(Some(m)) => m,
                    Ok(None) => break,
                    Err(_) => break 'read,
                };
                let _delivery = lock(&self.delivery);
                let event = {
                    let mut inner = lock(&self.inner);
                    if inner.generation != generation || inner.stopped {
                        return;
                    }
                    let (event, replies) = inner.session.receive(&message);
                    for r in &replies {
                        write(&mut inner.stream, r);
                    }
                    if event == Some(Event::Released) {
                        // §7: the agent lets go; the end of the connection comes next.
                        if let Some(s) = &inner.stream {
                            close(s);
                        }
                    }
                    event
                };
                if let Some(event) = event {
                    self.notify(Notice::Event(event));
                }
            }
        }
        // The agent sees the end when the last clone goes, on Windows; `lost` may take the whole grace.
        drop(stream);
        self.lost(generation);
    }

    /// The connection ended: wait for the agent, then direct mode.
    fn lost(self: &Arc<Self>, generation: u64) {
        {
            let _delivery = lock(&self.delivery);
            {
                let mut inner = lock(&self.inner);
                if inner.generation != generation || inner.stopped {
                    return;
                }
                inner.session.lost();
                inner.stream = None;
            }
            self.set_mode(Mode::Waiting);
        }
        let deadline = Instant::now() + self.config.grace;
        while Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(200).min(self.config.grace));
            let _delivery = lock(&self.delivery);
            {
                let inner = lock(&self.inner);
                if inner.stopped || inner.generation != generation {
                    return;
                }
            }
            if self.attempt(Mode::Waiting) {
                return;
            }
        }
        self.enter_direct(generation);
    }

    /// Direct mode, then a thread that waits for the agent.
    fn enter_direct(self: &Arc<Self>, generation: u64) {
        {
            let _delivery = lock(&self.delivery);
            {
                let inner = lock(&self.inner);
                if inner.stopped || inner.generation != generation {
                    return;
                }
            }
            self.set_mode(Mode::Direct);
        }
        let shared = self.clone();
        std::thread::spawn(move || shared.watch(generation));
    }

    /// One look for the agent from direct mode. True when connected (or stopped: nothing more to do).
    fn look(self: &Arc<Self>, generation: u64) -> bool {
        let _delivery = lock(&self.delivery);
        {
            let inner = lock(&self.inner);
            if inner.stopped || inner.generation != generation || inner.mode != Mode::Direct {
                return true;
            }
        }
        self.attempt(Mode::Direct)
    }

    /// A few short looks after a folder event: an agent before 0.3.1 makes the socket private just
    /// after creating it.
    fn looks(self: &Arc<Self>, generation: u64) -> bool {
        if self.look(generation) {
            return true;
        }
        for _ in 0..5 {
            std::thread::sleep(Duration::from_millis(100));
            if self.look(generation) {
                return true;
            }
        }
        false
    }

    #[cfg(target_os = "macos")]
    fn watch(self: Arc<Self>, generation: u64) {
        let folder = self
            .config
            .socket
            .parent()
            .map(Path::to_path_buf)
            .unwrap_or_default();
        loop {
            // The runtime folder, or the nearest folder above it that exists (the agent's folder may
            // not exist yet either).
            let Some(watched) = folder
                .ancestors()
                .find(|p| p.is_dir())
                .map(Path::to_path_buf)
            else {
                return;
            };
            let Some(kq) = kqueue::Watch::new(&watched) else {
                return;
            };
            {
                let mut inner = lock(&self.inner);
                if inner.stopped {
                    return;
                }
                inner.watch = Some(kq.fd());
            }
            let nearer = || folder.ancestors().find(|p| p.is_dir()) != Some(watched.as_path());
            // A folder below may have appeared before the watch was armed: its event is lost, so look.
            if nearer() {
                lock(&self.inner).watch = None;
                continue;
            }
            // The agent may have come back between the last attempt and the watch.
            let mut done = self.look(generation);
            while !done {
                if !kq.wait() {
                    done = true;
                    break;
                }
                if self.looks(generation) {
                    done = true;
                    break;
                }
                // A folder below the one watched may have just appeared: watch the nearest again.
                if nearer() {
                    break;
                }
            }
            lock(&self.inner).watch = None;
            drop(kq);
            if done {
                return;
            }
        }
    }

    /// The agent's file in the runtime folder, by the change notifications of the system.
    #[cfg(windows)]
    fn watch(self: Arc<Self>, generation: u64) {
        let folder = self.config.socket.parent().map(Path::to_path_buf);
        let Ok(mut watcher) =
            nu9ve_ipc::watch::Watcher::new(folder.into_iter().collect::<Vec<_>>())
        else {
            return;
        };
        {
            let mut inner = lock(&self.inner);
            if inner.stopped {
                return;
            }
            inner.watch = Some(watcher.stopper());
        }
        // The agent may have come back between the last attempt and the watch.
        let mut done = self.look(generation);
        while !done {
            done = !watcher.wait() || self.looks(generation);
        }
        lock(&self.inner).watch = None;
    }

    /// Without kqueue: a look every half second (only Linux tests; the agent serves macOS and Windows).
    #[cfg(not(any(target_os = "macos", windows)))]
    fn watch(self: Arc<Self>, generation: u64) {
        while !self.look(generation) {
            std::thread::sleep(Duration::from_millis(500));
        }
    }
}

#[cfg(target_os = "macos")]
mod kqueue {
    use std::ffi::CString;
    use std::os::unix::ffi::OsStrExt;
    use std::path::Path;

    const WAKE: usize = 1;

    pub struct Watch {
        kq: i32,
        dir: i32,
    }

    fn event(ident: usize, filter: i16, flags: u16, fflags: u32) -> libc::kevent {
        libc::kevent {
            ident,
            filter,
            flags,
            fflags,
            data: 0,
            udata: std::ptr::null_mut(),
        }
    }

    /// Triggers the user event of a kqueue: its `wait` returns false.
    pub fn wake(kq: i32) {
        let e = event(WAKE, libc::EVFILT_USER, 0, libc::NOTE_TRIGGER);
        // SAFETY: one change on a kqueue of ours; no events out.
        unsafe { libc::kevent(kq, &e, 1, std::ptr::null_mut(), 0, std::ptr::null()) };
    }

    impl Watch {
        pub fn new(dir: &Path) -> Option<Self> {
            let path = CString::new(dir.as_os_str().as_bytes()).ok()?;
            // SAFETY: a NUL-terminated path; the descriptor is ours and closed on drop.
            let dir = unsafe { libc::open(path.as_ptr(), libc::O_EVTONLY) };
            if dir < 0 {
                return None;
            }
            // SAFETY: no arguments.
            let kq = unsafe { libc::kqueue() };
            if kq < 0 {
                // SAFETY: ours, closed once.
                unsafe { libc::close(dir) };
                return None;
            }
            let changes = [
                event(
                    dir as usize,
                    libc::EVFILT_VNODE,
                    libc::EV_ADD | libc::EV_CLEAR,
                    libc::NOTE_WRITE | libc::NOTE_RENAME | libc::NOTE_DELETE,
                ),
                event(WAKE, libc::EVFILT_USER, libc::EV_ADD | libc::EV_CLEAR, 0),
            ];
            // SAFETY: two changes on our kqueue; no events out.
            let rc = unsafe {
                libc::kevent(
                    kq,
                    changes.as_ptr(),
                    2,
                    std::ptr::null_mut(),
                    0,
                    std::ptr::null(),
                )
            };
            let watch = Self { kq, dir };
            (rc == 0).then_some(watch)
        }

        pub fn fd(&self) -> i32 {
            self.kq
        }

        /// Sleeps until the folder changes (true) or [`wake`] (false). No timeout: nothing runs by time.
        pub fn wait(&self) -> bool {
            loop {
                let mut out = event(0, 0, 0, 0);
                // SAFETY: room for one event out.
                let n = unsafe {
                    libc::kevent(self.kq, std::ptr::null(), 0, &mut out, 1, std::ptr::null())
                };
                if n < 0 {
                    if std::io::Error::last_os_error().kind() == std::io::ErrorKind::Interrupted {
                        continue;
                    }
                    return false;
                }
                if n == 1 {
                    return out.filter != libc::EVFILT_USER;
                }
            }
        }
    }

    impl Drop for Watch {
        fn drop(&mut self) {
            // SAFETY: both ours, closed once.
            unsafe {
                libc::close(self.kq);
                libc::close(self.dir);
            }
        }
    }
}

impl Client {
    /// Connects if the agent is there; otherwise the app is in [`Mode::Direct`] and the client waits
    /// for the agent. The first notice, a mode, arrives before `start` returns, on this thread.
    pub fn start(
        config: Config,
        session: Session,
        on: impl Fn(Notice) + Send + Sync + 'static,
    ) -> Self {
        let shared = Arc::new(Shared {
            config,
            inner: Mutex::new(Inner {
                session,
                stream: None,
                generation: 0,
                // Neither agent nor direct until the first notice.
                mode: Mode::Waiting,
                stopped: false,
                #[cfg(any(target_os = "macos", windows))]
                watch: None,
            }),
            delivery: Mutex::new(()),
            on: Box::new(on),
        });
        let connected = {
            let _delivery = lock(&shared.delivery);
            shared.attempt(Mode::Direct)
        };
        if !connected {
            shared.enter_direct(0);
        }
        Self { shared }
    }

    pub fn mode(&self) -> Mode {
        lock(&self.shared.inner).mode
    }

    /// Reads the session: devices, pages, effects, what the agent supports.
    pub fn session<T>(&self, read: impl FnOnce(&Session) -> T) -> T {
        read(&lock(&self.shared.inner).session)
    }

    fn send(&self, change: impl FnOnce(&mut Session) -> Vec<Value>) {
        let mut inner = lock(&self.shared.inner);
        let messages = change(&mut inner.session);
        for m in &messages {
            write(&mut inner.stream, m);
        }
    }

    /// The app's states now: only those that changed are sent.
    pub fn update(&self, states: impl IntoIterator<Item = State>) {
        self.send(|s| s.update(states).into_iter().collect());
    }

    pub fn set_catalog(&self, items: Vec<Item>) {
        self.send(|s| s.set_catalog(items).into_iter().collect());
    }

    pub fn effect(&self, effect: Effect) {
        self.send(|s| s.effect(effect).into_iter().collect());
    }

    pub fn stop_effect(&self, id: &str) {
        self.send(|s| s.stop_effect(id).into_iter().collect());
    }

    pub fn stop_all_effects(&self) {
        self.send(Session::stop_all_effects);
    }

    /// The app came to the front (§5); the agent redraws its page. It is no longer hidden (§7.1): the agent
    /// ends that with `focus` too, so nothing else is sent.
    pub fn focus(&self) {
        self.send(|s| {
            let _ = s.set_hidden(false);
            s.focus().into_iter().collect()
        });
    }

    /// §7.1: the app closed its last window (`true`) or opened one (`false`); see [`Session::set_hidden`].
    pub fn set_hidden(&self, hidden: bool) {
        self.send(|s| s.set_hidden(hidden).into_iter().collect());
    }

    /// §7.1, leaving with the agent: every action off, every effect out, `delay` (use [`LEAVE_DELAY`])
    /// for the agent to draw that, then `bye` and [`stop`](Self::stop). Blocks for `delay` only when
    /// connected. In direct mode the app does its own blackout; this only stops the client.
    pub fn leave(&self, delay: Duration) {
        let connected = {
            let mut inner = lock(&self.shared.inner);
            let connected = inner.stream.is_some() && inner.mode == Mode::Agent && !inner.stopped;
            if connected {
                let messages = inner.session.leave();
                for m in &messages {
                    write(&mut inner.stream, m);
                }
            }
            connected
        };
        if connected {
            std::thread::sleep(delay);
        }
        self.stop();
    }

    /// [`leave`](Self::leave) with [`LEAVE_DELAY`].
    pub fn leave_now(&self) {
        self.leave(LEAVE_DELAY);
    }

    /// `bye` if connected, then nothing more: no retry, no watch, no notice.
    pub fn stop(&self) {
        let mut inner = lock(&self.shared.inner);
        if inner.stopped {
            return;
        }
        inner.stopped = true;
        let bye = inner.session.bye();
        write(&mut inner.stream, &bye);
        if let Some(s) = inner.stream.take() {
            close(&s);
        }
        inner.session.lost();
        #[cfg(target_os = "macos")]
        if let Some(kq) = inner.watch.take() {
            kqueue::wake(kq);
        }
        #[cfg(windows)]
        if let Some(watch) = inner.watch.take() {
            watch.stop();
        }
    }
}

impl Drop for Client {
    fn drop(&mut self) {
        self.stop();
    }
}
