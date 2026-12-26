//! `nu9ve agent serve`: the agent as a background service (nu9ve-agent-v1 §4 and §5). One per machine,
//! held by a lock on `serve.lock` in the agent folder. It publishes this machine's folder when the engine
//! registry or the mounted disks change, and reads the paired machines every few minutes. At rest it waits
//! in the kernel (kqueue on macOS): no timer wakes it between those reads.

use super::{Agent, publish, read};
use serde_json::{Value, json};
use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

/// How often the paired machines are read when nothing wakes the agent before.
const EVERY: Duration = Duration::from_secs(180);
/// In QA, how often the agent looks whether its folder is still there.
const ORPHAN_CHECK: Duration = Duration::from_secs(2);
/// A change is published once things settle for this long: an engine writes its record, a disk mounts.
const SETTLE: Duration = Duration::from_millis(800);

/// The surface loop on one event longer than this is stuck (a call into the MIDI system that never returns).
#[cfg(any(target_os = "macos", windows))]
const STUCK: Duration = Duration::from_secs(20);
/// After this many refused CoreMIDI clients the agent starts again.
#[cfg(target_os = "macos")]
const CLIENT_REFUSED: u32 = 3;

/// Set when the service has to stop: a signal, or `engine_shutdown` from the suite engine.
static STOP: AtomicBool = AtomicBool::new(false);

/// `NU9VE_AGENT_EVERY_SECS` shortens the reading interval for the tests; at least one second.
fn every() -> Duration {
    std::env::var("NU9VE_AGENT_EVERY_SECS")
        .ok()
        .and_then(|s| s.parse::<u64>().ok())
        .map_or(EVERY, |s| Duration::from_secs(s.max(1)))
}

/// `agent.log` of the agent folder, when the startup cannot send stderr there.
static LOG_FILE: OnceLock<fs::File> = OnceLock::new();
/// A log this big starts again when the agent does.
const MAX_LOG: u64 = 1024 * 1024;

/// Sends [`log`] to `agent.log`, for the scheduled task of Windows; on macOS launchd does it.
pub(super) fn log_to_file() {
    let Some(dir) = super::agent_dir() else {
        return;
    };
    let path = dir.join("agent.log");
    if fs::metadata(&path).is_ok_and(|m| m.len() > MAX_LOG) {
        let _ = fs::remove_file(&path);
    }
    if let Ok(file) = fs::OpenOptions::new().create(true).append(true).open(path) {
        let _ = LOG_FILE.set(file);
    }
}

pub(super) fn log(message: &str) {
    let line = format!("{} nu9ve agent: {message}\n", nu9ve_device::now_utc());
    let _ = match LOG_FILE.get() {
        Some(mut file) => file.write_all(line.as_bytes()),
        None => io::stderr().write_all(line.as_bytes()),
    };
}

/// Whether launchd started this agent (its LaunchAgent): launchd then starts it again when it fails.
fn under_launchd() -> bool {
    std::env::var("XPC_SERVICE_NAME").is_ok_and(|n| n == super::install::LABEL)
}

/// The agent cannot go on in this process. Under launchd it exits with a failure, and launchd starts a
/// new one (`KeepAlive` with `SuccessfulExit` false); started otherwise (by hand, QA) it runs itself again
/// with the same arguments and environment. Neither waits for the threads, which may be stuck: the serve
/// lock and the sockets close with the process (all opened close-on-exec).
#[cfg(unix)]
pub(super) fn restart(reason: &str) -> ! {
    log(&format!("starting again: {reason}"));
    if !under_launchd()
        && let Ok(exe) = std::env::current_exe()
    {
        use std::os::unix::process::CommandExt;
        let e = std::process::Command::new(exe)
            .args(std::env::args_os().skip(1))
            .exec();
        log(&format!("could not run again: {e}"));
    }
    // SAFETY: ends the process at once, with no exit handlers that a stuck thread could block.
    unsafe { libc::_exit(75) }
}

/// Windows has no `exec`, and its task starts the agent only at login: the agent starts another like itself and
/// ends. The new one waits for the serve lock, which goes with this process ([`ServeLock::take`]).
#[cfg(windows)]
pub(super) fn restart(reason: &str) -> ! {
    log(&format!("starting again: {reason}"));
    let next = std::env::current_exe().and_then(|exe| {
        std::process::Command::new(exe)
            .args(std::env::args_os().skip(1))
            .env(AFTER, std::process::id().to_string())
            .spawn()
    });
    if let Err(e) = next {
        log(&format!("could not run again: {e}"));
    }
    // SAFETY: this process, with no destructors: a thread stuck in a driver must not hold its end.
    unsafe {
        use windows_sys::Win32::System::Threading::{GetCurrentProcess, TerminateProcess};
        TerminateProcess(GetCurrentProcess(), 75);
    }
    std::process::exit(75)
}

/// In the environment of an agent that takes over from the one that started it: its pid.
#[cfg(windows)]
const AFTER: &str = "NU9VE_AGENT_AFTER";
/// How long the new agent waits for the old one to let the serve lock go.
#[cfg(windows)]
const TAKE_OVER: Duration = Duration::from_secs(10);

/// The lock that makes this the only agent serving from its folder. Its text says who holds it.
pub(super) struct ServeLock {
    file: fs::File,
    #[cfg(windows)]
    pid: PathBuf,
}

pub(super) fn lock_path(dir: &Path) -> PathBuf {
    dir.join("serve.lock")
}

/// Who holds the serve lock. Windows lets nobody else read a locked file, so there the pid goes beside it.
fn pid_path(dir: &Path) -> PathBuf {
    if cfg!(windows) {
        dir.join("serve.pid")
    } else {
        lock_path(dir)
    }
}

impl ServeLock {
    pub(super) fn take(dir: &Path) -> io::Result<Self> {
        fs::create_dir_all(dir)?;
        #[cfg_attr(windows, allow(unused_mut))]
        let mut file = fs::OpenOptions::new()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(lock_path(dir))?;
        #[cfg(windows)]
        if std::env::var_os(AFTER).is_some() {
            let deadline = Instant::now() + TAKE_OVER;
            while matches!(file.try_lock(), Err(fs::TryLockError::WouldBlock))
                && Instant::now() < deadline
            {
                std::thread::sleep(Duration::from_millis(50));
            }
            // Taken again below, once for both ways in.
            let _ = file.unlock();
        }
        match file.try_lock() {
            Ok(()) => {}
            Err(fs::TryLockError::WouldBlock) => {
                let holder = fs::read_to_string(pid_path(dir)).unwrap_or_default();
                return Err(io::Error::new(
                    io::ErrorKind::AlreadyExists,
                    format!(
                        "another agent is already serving here (pid {})",
                        holder.split_whitespace().next().unwrap_or("?")
                    ),
                ));
            }
            Err(fs::TryLockError::Error(e)) => return Err(e),
        }
        #[cfg(windows)]
        fs::write(pid_path(dir), format!("{}\n", std::process::id()))?;
        #[cfg(not(windows))]
        {
            file.set_len(0)?;
            writeln!(file, "{}", std::process::id())?;
        }
        Ok(Self {
            file,
            #[cfg(windows)]
            pid: pid_path(dir),
        })
    }
}

impl Drop for ServeLock {
    fn drop(&mut self) {
        #[cfg(windows)]
        let _ = fs::remove_file(&self.pid);
        #[cfg(not(windows))]
        let _ = self.file.set_len(0);
        let _ = self.file.unlock();
    }
}

/// The pid of the agent serving from `dir`, if one is.
pub(super) fn running_pid(dir: &Path) -> Option<u32> {
    let file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .open(lock_path(dir))
        .ok()?;
    match file.try_lock() {
        Ok(()) => {
            let _ = file.unlock();
            None
        }
        Err(_) => fs::read_to_string(pid_path(dir))
            .ok()?
            .split_whitespace()
            .next()?
            .parse()
            .ok(),
    }
}

/// What woke the service.
#[derive(Debug, PartialEq, Eq)]
pub(super) enum Wake {
    Changed,
    Timeout,
    Stop,
}

/// Waits for a change in some folders, a stop or a timeout.
pub(super) use watch::Watcher;

#[cfg(target_os = "macos")]
mod watch {
    use super::{STOP, Wake};
    use std::io;
    use std::os::unix::ffi::OsStrExt;
    use std::path::PathBuf;
    use std::sync::atomic::Ordering;
    use std::time::Duration;

    const USER_IDENT: usize = 1;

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

    pub struct Watcher {
        kq: i32,
        paths: Vec<(PathBuf, Option<i32>)>,
    }

    /// Wakes a waiting [`Watcher`] from another thread.
    #[derive(Clone, Copy)]
    pub struct Stopper(i32);

    impl Stopper {
        pub fn stop(self) {
            STOP.store(true, Ordering::SeqCst);
            let trigger = event(USER_IDENT, libc::EVFILT_USER, 0, libc::NOTE_TRIGGER);
            // SAFETY: one valid kevent in, none out, on a kqueue this process owns.
            unsafe {
                libc::kevent(
                    self.0,
                    &trigger,
                    1,
                    std::ptr::null_mut(),
                    0,
                    std::ptr::null(),
                )
            };
        }
    }

    impl Watcher {
        pub fn new(paths: Vec<PathBuf>) -> io::Result<Self> {
            // SAFETY: kqueue takes no arguments; a negative result is an error.
            let kq = unsafe { libc::kqueue() };
            if kq < 0 {
                return Err(io::Error::last_os_error());
            }
            let mut watcher = Self {
                kq,
                paths: paths.into_iter().map(|p| (p, None)).collect(),
            };
            // SIGTERM (launchctl, an installer) and SIGINT stop the service through the queue.
            let mut changes = vec![event(
                USER_IDENT,
                libc::EVFILT_USER,
                libc::EV_ADD | libc::EV_CLEAR,
                0,
            )];
            for signal in [libc::SIGTERM, libc::SIGINT] {
                // SAFETY: ignoring a signal is always sound; kqueue still records it.
                unsafe { libc::signal(signal, libc::SIG_IGN) };
                changes.push(event(signal as usize, libc::EVFILT_SIGNAL, libc::EV_ADD, 0));
            }
            watcher.apply(&changes)?;
            watcher.rearm();
            Ok(watcher)
        }

        pub fn stopper(&self) -> Stopper {
            Stopper(self.kq)
        }

        fn apply(&self, changes: &[libc::kevent]) -> io::Result<()> {
            // SAFETY: `changes` is a valid slice of kevents; no events are returned.
            let rc = unsafe {
                libc::kevent(
                    self.kq,
                    changes.as_ptr(),
                    changes.len() as i32,
                    std::ptr::null_mut(),
                    0,
                    std::ptr::null(),
                )
            };
            if rc < 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(())
        }

        /// Watches the folders that exist now and are not watched yet (a QA mounts folder may come later).
        fn rearm(&mut self) {
            for i in 0..self.paths.len() {
                if self.paths[i].1.is_some() {
                    continue;
                }
                let Ok(c) = std::ffi::CString::new(self.paths[i].0.as_os_str().as_bytes()) else {
                    continue;
                };
                // SAFETY: a NUL-terminated path; O_EVTONLY opens it only for events.
                let fd = unsafe { libc::open(c.as_ptr(), libc::O_EVTONLY) };
                if fd < 0 {
                    continue;
                }
                let watch = event(
                    fd as usize,
                    libc::EVFILT_VNODE,
                    libc::EV_ADD | libc::EV_CLEAR,
                    libc::NOTE_WRITE
                        | libc::NOTE_DELETE
                        | libc::NOTE_RENAME
                        | libc::NOTE_EXTEND
                        | libc::NOTE_ATTRIB,
                );
                if self.apply(&[watch]).is_ok() {
                    self.paths[i].1 = Some(fd);
                } else {
                    // SAFETY: fd was opened above and is not used elsewhere.
                    unsafe { libc::close(fd) };
                }
            }
        }

        pub fn wait(&mut self, timeout: Duration) -> Wake {
            if STOP.load(Ordering::SeqCst) {
                return Wake::Stop;
            }
            self.rearm();
            let spec = libc::timespec {
                tv_sec: timeout.as_secs() as libc::time_t,
                tv_nsec: libc::c_long::from(timeout.subsec_nanos() as i32),
            };
            let mut out = [event(0, 0, 0, 0); 8];
            // SAFETY: `out` has room for 8 events; the timeout is a valid timespec.
            let n = unsafe {
                libc::kevent(
                    self.kq,
                    std::ptr::null(),
                    0,
                    out.as_mut_ptr(),
                    out.len() as i32,
                    &spec,
                )
            };
            if n <= 0 {
                return if STOP.load(Ordering::SeqCst) {
                    Wake::Stop
                } else {
                    Wake::Timeout
                };
            }
            let mut wake = Wake::Timeout;
            for ev in &out[..n as usize] {
                match ev.filter {
                    libc::EVFILT_SIGNAL | libc::EVFILT_USER => {
                        STOP.store(true, Ordering::SeqCst);
                        return Wake::Stop;
                    }
                    libc::EVFILT_VNODE => {
                        if ev.fflags & (libc::NOTE_DELETE | libc::NOTE_RENAME) != 0 {
                            // The folder went away: close it and watch it again when it comes back.
                            for (_, fd) in &mut self.paths {
                                if *fd == Some(ev.ident as i32) {
                                    // SAFETY: the fd is ours and is forgotten right after.
                                    unsafe { libc::close(ev.ident as i32) };
                                    *fd = None;
                                }
                            }
                        }
                        wake = Wake::Changed;
                    }
                    _ => {}
                }
            }
            wake
        }
    }

    impl Drop for Watcher {
        fn drop(&mut self) {
            for (_, fd) in &self.paths {
                if let Some(fd) = fd {
                    // SAFETY: our own descriptors, closed once.
                    unsafe { libc::close(*fd) };
                }
            }
            // SAFETY: our own kqueue, closed once.
            unsafe { libc::close(self.kq) };
        }
    }
}

/// Windows tells of a change in a folder, and of a disk that comes or goes: nothing here looks by time.
#[cfg(windows)]
mod watch {
    use super::{STOP, Wake};
    use nu9ve_ipc::watch;
    use std::ffi::c_void;
    use std::io;
    use std::path::PathBuf;
    use std::ptr;
    use std::sync::atomic::Ordering;
    use std::time::{Duration, Instant};
    use windows_sys::Win32::Devices::DeviceAndDriverInstallation::{
        CM_NOTIFY_ACTION, CM_NOTIFY_EVENT_DATA, CM_NOTIFY_FILTER, CM_NOTIFY_FILTER_0,
        CM_NOTIFY_FILTER_0_0, CM_NOTIFY_FILTER_TYPE_DEVICEINTERFACE, CM_Register_Notification,
        CM_Unregister_Notification, CR_SUCCESS, HCMNOTIFICATION,
    };
    use windows_sys::core::GUID;

    /// `GUID_DEVINTERFACE_VOLUME`.
    const VOLUME: GUID = GUID::from_u128(0x53f5630d_b6bf_11d0_94f2_00a0c91efb8b);
    /// A volume gets its letter a moment after the notice: the folders are looked at again then.
    const MOUNTED: Duration = Duration::from_secs(3);

    /// The notice of the system for volumes that come and go.
    struct Volumes {
        notice: HCMNOTIFICATION,
        nudger: *mut watch::Nudger,
    }

    // SAFETY: the registration may be ended from any thread, and its context is only read by the callback.
    unsafe impl Send for Volumes {}

    unsafe extern "system" fn on_volume(
        _: HCMNOTIFICATION,
        context: *const c_void,
        _: CM_NOTIFY_ACTION,
        _: *const CM_NOTIFY_EVENT_DATA,
        _: u32,
    ) -> u32 {
        // SAFETY: the context of the registration, freed only once it is over.
        unsafe { &*context.cast::<watch::Nudger>() }.nudge();
        0
    }

    impl Volumes {
        fn new(nudger: watch::Nudger) -> Option<Self> {
            let nudger = Box::into_raw(Box::new(nudger));
            let filter = CM_NOTIFY_FILTER {
                cbSize: size_of::<CM_NOTIFY_FILTER>() as u32,
                FilterType: CM_NOTIFY_FILTER_TYPE_DEVICEINTERFACE,
                u: CM_NOTIFY_FILTER_0 {
                    DeviceInterface: CM_NOTIFY_FILTER_0_0 { ClassGuid: VOLUME },
                },
                ..CM_NOTIFY_FILTER::default()
            };
            let mut notice: HCMNOTIFICATION = ptr::null_mut();
            // SAFETY: a filled filter and a context that lives until the registration is over.
            let status = unsafe {
                CM_Register_Notification(&filter, nudger.cast(), Some(on_volume), &mut notice)
            };
            if status != CR_SUCCESS {
                // SAFETY: never handed to a live registration.
                drop(unsafe { Box::from_raw(nudger) });
                return None;
            }
            Some(Self { notice, nudger })
        }
    }

    impl Drop for Volumes {
        fn drop(&mut self) {
            // SAFETY: our registration; ending it waits for a callback in flight, and then its context goes.
            unsafe {
                CM_Unregister_Notification(self.notice);
                drop(Box::from_raw(self.nudger));
            }
        }
    }

    pub struct Watcher {
        // Before the folders: its callback wakes them.
        volumes: Option<Volumes>,
        folders: watch::Watcher,
        again: Option<Instant>,
    }

    #[derive(Clone)]
    pub struct Stopper(watch::Stopper);

    impl Stopper {
        pub fn stop(&self) {
            STOP.store(true, Ordering::SeqCst);
            self.0.clone().stop();
        }
    }

    impl Watcher {
        pub fn new(paths: Vec<PathBuf>) -> io::Result<Self> {
            let folders = watch::Watcher::new(paths)?;
            let volumes = Volumes::new(folders.nudger());
            if volumes.is_none() {
                super::log("no notice of disks: they are read every so often");
            }
            Ok(Self {
                volumes,
                folders,
                again: None,
            })
        }

        pub fn stopper(&self) -> Stopper {
            Stopper(self.folders.stopper())
        }

        pub fn wait(&mut self, timeout: Duration) -> Wake {
            if STOP.load(Ordering::SeqCst) {
                return Wake::Stop;
            }
            let now = Instant::now();
            let again = self.again.map(|at| at.saturating_duration_since(now));
            let sooner = again.filter(|left| *left <= timeout);
            match self.folders.wait_for(Some(sooner.unwrap_or(timeout))) {
                watch::Wait::Stopped => Wake::Stop,
                watch::Wait::Changed => Wake::Changed,
                watch::Wait::Nudged => {
                    self.again = self.volumes.as_ref().map(|_| Instant::now() + MOUNTED);
                    Wake::Changed
                }
                watch::Wait::Timeout if sooner.is_some() => {
                    self.again = None;
                    Wake::Changed
                }
                watch::Wait::Timeout => Wake::Timeout,
            }
        }
    }
}

/// Other systems compare a listing of the folders every two seconds; [`Stopper::stop`] wakes them at once.
#[cfg(not(any(target_os = "macos", windows)))]
mod watch {
    use super::{STOP, Wake};
    use std::io;
    use std::path::PathBuf;
    use std::sync::atomic::Ordering;
    use std::sync::{Condvar, Mutex, PoisonError};
    use std::time::{Duration, Instant, SystemTime};

    const POLL: Duration = Duration::from_secs(2);
    static ASLEEP: Mutex<()> = Mutex::new(());
    static BELL: Condvar = Condvar::new();

    pub struct Watcher {
        paths: Vec<PathBuf>,
        last: Vec<(String, Option<SystemTime>)>,
    }

    #[derive(Clone, Copy)]
    pub struct Stopper;

    impl Stopper {
        pub fn stop(self) {
            let _asleep = ASLEEP.lock().unwrap_or_else(PoisonError::into_inner);
            STOP.store(true, Ordering::SeqCst);
            BELL.notify_all();
        }
    }

    #[cfg(unix)]
    extern "C" fn on_signal(_: libc::c_int) {
        STOP.store(true, Ordering::SeqCst);
    }

    impl Watcher {
        pub fn new(paths: Vec<PathBuf>) -> io::Result<Self> {
            #[cfg(unix)]
            for signal in [libc::SIGTERM, libc::SIGINT] {
                // SAFETY: the handler only stores to an atomic, which is async-signal-safe.
                unsafe { libc::signal(signal, on_signal as *const () as libc::sighandler_t) };
            }
            let mut watcher = Self {
                paths,
                last: Vec::new(),
            };
            watcher.last = watcher.listing();
            Ok(watcher)
        }

        pub fn stopper(&self) -> Stopper {
            Stopper
        }

        fn listing(&self) -> Vec<(String, Option<SystemTime>)> {
            let mut out = Vec::new();
            for path in &self.paths {
                if let Ok(entries) = std::fs::read_dir(path) {
                    for e in entries.flatten() {
                        let modified = e.metadata().ok().and_then(|m| m.modified().ok());
                        out.push((e.path().to_string_lossy().into_owned(), modified));
                    }
                }
            }
            out.sort();
            out
        }

        pub fn wait(&mut self, timeout: Duration) -> Wake {
            let deadline = Instant::now() + timeout;
            loop {
                if STOP.load(Ordering::SeqCst) {
                    return Wake::Stop;
                }
                let now = Instant::now();
                if now >= deadline {
                    return Wake::Timeout;
                }
                {
                    let asleep = ASLEEP.lock().unwrap_or_else(PoisonError::into_inner);
                    if !STOP.load(Ordering::SeqCst) {
                        let _ = BELL.wait_timeout(asleep, POLL.min(deadline - now));
                    }
                }
                if STOP.load(Ordering::SeqCst) {
                    return Wake::Stop;
                }
                let listing = self.listing();
                if listing != self.last {
                    self.last = listing;
                    return Wake::Changed;
                }
            }
        }
    }
}

pub(super) use watch::Stopper;

/// The folders whose changes make the agent publish: the engine registry and the mounted disks.
fn watched() -> Vec<PathBuf> {
    let mut paths = Vec::new();
    if let Some(dir) = nu9ve_ipc::default_dir() {
        paths.push(dir);
    }
    match std::env::var("NU9VE_VOLUMES_DIR") {
        Ok(over) => paths.push(over.into()),
        // On Windows a disk has a letter, not a folder.
        Err(_) if cfg!(windows) => {}
        Err(_) => paths.push("/Volumes".into()),
    }
    paths
}

/// One pass of the service: publish, and also read when it is time. Errors are logged, never fatal:
/// a missing exchange folder or an engine that does not answer must not stop the agent.
fn cycle(agent: &Mutex<Agent>, reading: bool) {
    let Ok(mut agent) = agent.lock() else {
        return;
    };
    agent.refresh();
    let agent = &*agent;
    if agent.exchange().is_err() {
        return;
    }
    match publish(agent) {
        Ok(out) if out["written"].as_array().is_some_and(|w| !w.is_empty()) => {
            log(&format!("published {}", out["written"]));
        }
        Ok(_) => {}
        Err(e) => log(&format!("publish: {e}")),
    }
    if reading {
        match read(agent) {
            Ok(_) => {
                let pass = super::trade::pass(agent);
                if pass.as_object().is_some_and(|m| {
                    m.values()
                        .any(|v| v.as_array().is_none_or(|l| !l.is_empty()))
                }) {
                    log(&format!("trade {pass}"));
                }
            }
            Err(e) => log(&format!("read: {e}")),
        }
    }
}

#[cfg(any(target_os = "macos", windows))]
type SurfaceServer = Option<super::surface::Server>;
#[cfg(not(any(target_os = "macos", windows)))]
type SurfaceServer = ();

/// CoreMIDI. A client it refuses for a reason other than the server starting is refused for ever in this
/// process (-2 on the M1): after a few, the agent starts again.
#[cfg(target_os = "macos")]
fn midi() -> super::surface::MidiFactory {
    use nu9ve_midi::coremidi::{CoreMidi, SERVER_STARTING, client_status};
    let mut refused = 0;
    Box::new(move |sink| match CoreMidi::new("nu9ve agent", sink) {
        Ok(midi) => Ok(Box::new(midi) as Box<dyn nu9ve_midi::MidiSystem>),
        Err(e) => {
            if client_status(&e).is_some_and(|s| !SERVER_STARTING.contains(&s)) {
                refused += 1;
                if refused >= CLIENT_REFUSED {
                    restart(&format!("{e}, {refused} times in this process"));
                }
            }
            Err(e)
        }
    })
}

/// WinMM.
#[cfg(windows)]
fn midi() -> super::surface::MidiFactory {
    Box::new(|sink| {
        let midi = nu9ve_midi::winmm::WinMidi::new("nu9ve agent", sink)?;
        Ok(Box::new(midi) as Box<dyn nu9ve_midi::MidiSystem>)
    })
}

/// The surface socket, with the MIDI of this system. If it cannot be served the agent goes on without it:
/// apps then open their controller directly (surface §1).
#[cfg(any(target_os = "macos", windows))]
fn start_surface(dir: &Path, lights: Option<Arc<super::lights::Service>>) -> SurfaceServer {
    use super::surface::{Do, LookView};
    let (socket, controllers, recording) = super::surface::paths(dir);
    let config = super::surface::Config {
        socket,
        controllers,
        recording,
        midi: midi(),
        stuck: Some(super::surface::Stuck {
            after: STUCK,
            then: Box::new(|why| restart(why)),
        }),
        // nu9ve-surface-v1 §12: the suite page opens installed apps and sets looks.
        installed: nu9ve_ipc::installed::default_dir(),
        lights: lights.as_ref().map(|_| super::lights::library_dir(dir)),
        looks: lights.clone().map(|service| {
            Box::new(move |app: &str| {
                service.look_view(app).map(|(favorites, looks)| LookView {
                    favorites,
                    colors: looks.into_iter().collect(),
                })
            }) as super::surface::LooksFn
        }),
        suite: Some(Box::new(move |what: Do| {
            let lights = lights.clone();
            // Never on the surface loop: `open` and a look can take a while.
            std::thread::spawn(move || match what {
                Do::Open {
                    app,
                    bundle,
                    url,
                    keys,
                    hidden,
                } => super::launch::open(&app, &bundle, url.as_deref(), keys.as_deref(), hidden),
                Do::Look {
                    app,
                    look,
                    transition,
                } => {
                    let Some(service) = lights else { return };
                    let mut args = serde_json::Map::new();
                    args.insert("app".into(), json!(app));
                    args.insert("look".into(), json!(look));
                    if let Some(t) = transition {
                        args.insert("transition".into(), t);
                    }
                    if let Err(e) = service.method("lights_look_set", &args) {
                        log(&format!("suite page: look {look} of {app}: {}", e.error()));
                    }
                }
            });
        })),
    };
    match super::surface::Server::start(config) {
        Ok(server) => Some(server),
        Err(e) => {
            log(&format!("surface: not served: {e}"));
            None
        }
    }
}

/// What the engine says as `surface.socket` (surface §2).
#[cfg(any(target_os = "macos", windows))]
fn surface_address(surface: &SurfaceServer) -> Option<String> {
    surface.as_ref().map(super::surface::Server::address)
}

#[cfg(not(any(target_os = "macos", windows)))]
fn start_surface(_: &Path, _: Option<Arc<super::lights::Service>>) -> SurfaceServer {}

#[cfg(not(any(target_os = "macos", windows)))]
fn surface_address(_: &SurfaceServer) -> Option<String> {
    None
}

/// Ends what the speech service runs when the agent stops.
struct Stopped(Option<Arc<super::speech::Service>>);

impl Drop for Stopped {
    fn drop(&mut self) {
        if let Some(speech) = &self.0 {
            speech.stop();
        }
    }
}

/// Runs until a signal or `engine_shutdown`. Returns why it stopped.
pub(super) fn serve(agent: Agent) -> io::Result<Value> {
    let _lock = ServeLock::take(&agent.dir)?;
    let mut watcher = Watcher::new(watched())?;
    log(&format!(
        "serving {} (pid {}, {})",
        agent.device_id(),
        std::process::id(),
        if under_launchd() {
            "started by launchd"
        } else if LOG_FILE.get().is_some() {
            "started by the scheduled task"
        } else {
            "started by hand"
        }
    ));
    // nu9ve-lights-v1: its threads stop when it is dropped, after the engine and the surface stop. First,
    // because the surface's suite page sets looks (surface §12).
    let lights = super::lights::Service::start(&agent.dir);
    // nu9ve-surface-v1: dropped on every way out, which darkens the controller and tells the apps (§7).
    // En Linux la superficie es `()`.
    #[cfg_attr(not(any(target_os = "macos", windows)), allow(clippy::let_unit_value))]
    let surface = start_surface(&agent.dir, lights.clone());
    let surface_at = surface_address(&surface);
    // A QA agent whose test went away without stopping it (its temporary folder deleted) stops too.
    let qa_dir = super::qa().then(|| agent.dir.clone());
    // nu9ve-usage-v1: model calls and their usage entries, served without the agent's lock.
    let models = super::models::Service::new(&agent.dir, agent.device_id()).map(Arc::new);
    // nu9ve-speech-v1: what is heavy, one at a time. Its programs end with the agent, on every way out.
    let speech = super::speech::Service::start(&agent.dir).map(Arc::new);
    let _speaking = Stopped(speech.clone());
    // nu9ve-agent-v1 §5.2: the account, only when the cloud module is beside this binary and trusted.
    let cloud = super::cloud::Service::find(&agent.dir, agent.device_id())
        .map(|c| Arc::new(c.with_link(super::link::Link::of(&agent))));
    // §5.3: the passes over the sources of other devices, at start, on wake, when the network comes back, every
    // 15 minutes of use and when an app asks. Stops when dropped, on every way out.
    let _sync = cloud.as_ref().map(super::cloud::Service::start_sync);
    // nu9ve-link-v1: the channel to the paired machines. Stops accepting when dropped.
    let link = super::link::start(&agent);
    let agent = Arc::new(Mutex::new(agent));
    let _engine = super::suite::start(
        agent.clone(),
        watcher.stopper(),
        surface_at,
        super::suite::Services {
            lights,
            models,
            speech,
            cloud,
        },
        link.as_ref()
            .map(|l| (l.link.clone(), l.socket.clone(), l.port)),
    )?;
    let every = every();
    // The exchange records of the reachable peers come by the link before each reading.
    let pull = || {
        if let Some(l) = &link {
            l.link.pull_all();
        }
    };
    pull();
    cycle(&agent, true);
    let mut next_read = Instant::now() + every;
    loop {
        let mut left = next_read.saturating_duration_since(Instant::now());
        if qa_dir.is_some() {
            left = left.min(ORPHAN_CHECK);
        }
        match watcher.wait(left) {
            Wake::Stop => break,
            Wake::Changed => {
                // Let the change settle: an engine writes its record, a disk mounts with several events.
                loop {
                    match watcher.wait(SETTLE) {
                        Wake::Changed => continue,
                        Wake::Timeout => break,
                        Wake::Stop => {
                            log("stopping");
                            return Ok(json!({"stopped": true}));
                        }
                    }
                }
                cycle(&agent, false);
            }
            Wake::Timeout => {
                if Instant::now() >= next_read {
                    pull();
                    cycle(&agent, true);
                    next_read = Instant::now() + every;
                }
            }
        }
        if let Some(dir) = &qa_dir
            && !dir.exists()
        {
            log("the agent folder is gone: stopping");
            break;
        }
    }
    if STOP.load(Ordering::SeqCst) {
        log("stopping");
    }
    Ok(json!({"stopped": true}))
}
