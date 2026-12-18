//! nu9ve-surface-v1 §12: the agent opens an installed app for the suite page, in front or hidden, with a URL
//! of its own and a keyboard shortcut once it is in front. macOS: `open` of LaunchServices, and the shortcut
//! with Quartz events, which need the Accessibility permission. Always off the surface loop: each open runs
//! on its own thread.

use super::surface::keys::{self, Keys};
use std::ffi::c_void;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{Duration, Instant};

/// How long a just opened app has to show up as a process before its shortcut is given up.
const APPEAR: Duration = Duration::from_secs(10);
/// After the app shows up (or was already running and came to the front), before its shortcut goes: its
/// windows and menus need a moment.
const SETTLE_NEW: Duration = Duration::from_millis(1500);
const SETTLE_RUNNING: Duration = Duration::from_millis(300);

/// The arguments of `/usr/bin/open` (§12.2 and §12.3): hidden and in the background with `-g -j`; with a URL,
/// opened by that app and no other.
pub fn open_args(bundle: &Path, url: Option<&str>, hidden: bool) -> Vec<String> {
    let mut args = Vec::new();
    if hidden {
        args.extend(["-g".to_owned(), "-j".to_owned()]);
    }
    args.push("-a".into());
    args.push(bundle.to_string_lossy().into_owned());
    if let Some(u) = url {
        args.push(u.to_owned());
    }
    args
}

/// How long an app has to come to the front after `open`: one that already runs only has to be activated,
/// one that starts has to launch first.
const FRONT_RUNNING: Duration = Duration::from_millis(1500);
const FRONT_NEW: Duration = Duration::from_secs(6);
const FRONT_POLL: Duration = Duration::from_millis(150);

/// What an open in front came to.
#[derive(Debug, PartialEq, Eq)]
pub enum Opened {
    /// In front after this many runs of `open` (1 or 2).
    Front(u8),
    /// `open` ran, twice, and the app never came to the front; what was in front instead, if known.
    NotFront(Option<String>),
    /// `open` failed both times; the last error.
    Failed(String),
}

/// Runs `open` and waits up to `wait` for `front` to say the app is in front; if it is not, or `open`
/// failed, once more. `open` gets the try (1 or 2). `front` returns `Ok(true)` when it is, `Err(what)`
/// with what is in front instead. macOS may refuse a background process the focus once (cooperative
/// activation) or the first `open` after a long idle may come too late: a second one is enough.
pub fn bring_to_front(
    mut open: impl FnMut(u8) -> Result<(), String>,
    mut front: impl FnMut() -> Result<(), Option<String>>,
    wait: Duration,
    poll: Duration,
) -> Opened {
    let mut last = Opened::Failed(String::new());
    for tries in 1..=2u8 {
        if let Err(e) = open(tries) {
            last = Opened::Failed(e);
            continue;
        }
        let deadline = Instant::now() + wait;
        loop {
            match front() {
                Ok(()) => return Opened::Front(tries),
                Err(other) if Instant::now() >= deadline => {
                    last = Opened::NotFront(other);
                    break;
                }
                Err(_) => std::thread::sleep(poll),
            }
        }
    }
    last
}

/// One run of `/usr/bin/open`.
fn run_open(args: &[String]) -> Result<(), String> {
    match Command::new("/usr/bin/open")
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
    {
        Ok(s) if s.success() => Ok(()),
        Ok(s) => Err(s.to_string()),
        Err(e) => Err(e.to_string()),
    }
}

/// Opens the app and, with `keys`, sends them once it is in front. Blocks: call it on a thread. Every
/// open leaves a line in the agent's log with what it came to.
pub fn open(app: &str, bundle: &Path, url: Option<&str>, keys: Option<&str>, hidden: bool) {
    let log = |m: String| super::serve::log(&format!("suite page: open {app}: {m}"));
    let running = pid_of(bundle).is_some();
    if hidden {
        match run_open(&open_args(bundle, url, true)) {
            Ok(()) => log("opened hidden".into()),
            Err(e) => log(e),
        }
        return;
    }
    let inside = std::fs::canonicalize(bundle).map(|b| b.join("Contents/MacOS"));
    let start = Instant::now();
    let opened = bring_to_front(
        // The second try only activates it: the URL went with the first one.
        |tries| run_open(&open_args(bundle, url.filter(|_| tries == 1), false)),
        || match (&inside, front_pid()) {
            (Ok(inside), Some(pid)) if runs_inside(pid, inside) => Ok(()),
            (_, pid) => Err(pid.and_then(path_of)),
        },
        if running { FRONT_RUNNING } else { FRONT_NEW },
        FRONT_POLL,
    );
    let took = start.elapsed().as_millis();
    let was = if running { "running" } else { "not running" };
    match &opened {
        Opened::Front(1) => log(format!("in front in {took} ms ({was})")),
        Opened::Front(n) => log(format!("in front after {n} opens, {took} ms ({was})")),
        Opened::NotFront(other) => log(format!(
            "opened twice but not in front after {took} ms ({was}); in front: {}",
            other.as_deref().unwrap_or("unknown")
        )),
        Opened::Failed(e) => {
            log(format!("failed twice ({was}): {e}"));
            return;
        }
    }
    let Some(keys) = keys.and_then(keys::parse) else {
        return;
    };
    if !trusted() {
        super::serve::log(&format!(
            "suite page: {app} opened without its shortcut: the agent needs the Accessibility permission"
        ));
        return;
    }
    let deadline = Instant::now() + APPEAR;
    let pid = loop {
        if let Some(pid) = pid_of(bundle) {
            break pid;
        }
        if Instant::now() >= deadline {
            super::serve::log(&format!(
                "suite page: {app} did not start; no shortcut sent"
            ));
            return;
        }
        std::thread::sleep(Duration::from_millis(100));
    };
    std::thread::sleep(if running { SETTLE_RUNNING } else { SETTLE_NEW });
    post(pid, keys);
}

/// The process of the app in front, as LaunchServices sees it: `lsappinfo front`, then its pid.
fn front_pid() -> Option<i32> {
    let lsappinfo = |args: &[&str]| {
        Command::new("/usr/bin/lsappinfo")
            .args(args)
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .output()
            .ok()
            .filter(|o| o.status.success())
            .map(|o| String::from_utf8_lossy(&o.stdout).into_owned())
    };
    let front = lsappinfo(&["front"])?;
    let asn = front_asn(&front)?;
    parse_pid(&lsappinfo(&["info", "-only", "pid", asn])?)
}

/// The ASN `lsappinfo front` prints, as `ASN:0x0-0x1d01d:`.
fn front_asn(out: &str) -> Option<&str> {
    let asn = out.trim();
    asn.starts_with("ASN:").then_some(asn)
}

/// The pid of `lsappinfo info -only pid`, as `"pid"=1234`.
fn parse_pid(out: &str) -> Option<i32> {
    out.trim()
        .strip_prefix("\"pid\"=")?
        .parse()
        .ok()
        .filter(|p| *p > 0)
}

/// The executable of a process, if it runs as this user.
fn path_of(pid: i32) -> Option<String> {
    let mut path = vec![0u8; libc::PROC_PIDPATHINFO_MAXSIZE as usize];
    // SAFETY: a buffer of its own size.
    let len = unsafe { libc::proc_pidpath(pid, path.as_mut_ptr().cast(), path.len() as u32) };
    (len > 0).then(|| String::from_utf8_lossy(&path[..len as usize]).into_owned())
}

/// Whether the executable of `pid` is inside `inside` (a bundle's `Contents/MacOS`).
fn runs_inside(pid: i32, inside: &Path) -> bool {
    path_of(pid).is_some_and(|p| Path::new(&p).starts_with(inside))
}

/// The process of the app whose executable is inside `bundle`, if it runs as this user.
fn pid_of(bundle: &Path) -> Option<i32> {
    let inside: PathBuf = std::fs::canonicalize(bundle).ok()?.join("Contents/MacOS");
    let mut pids = vec![0i32; 4096];
    // SAFETY: a buffer of `pids.len()` ints, its size in bytes.
    let n = unsafe {
        libc::proc_listallpids(
            pids.as_mut_ptr().cast(),
            (pids.len() * std::mem::size_of::<i32>()) as i32,
        )
    };
    if n <= 0 {
        return None;
    }
    pids.truncate(n as usize);
    pids.into_iter()
        .filter(|p| *p > 0)
        .find(|pid| runs_inside(*pid, &inside))
}

#[link(name = "ApplicationServices", kind = "framework")]
unsafe extern "C" {
    fn AXIsProcessTrustedWithOptions(options: *const c_void) -> u8;
    static kAXTrustedCheckOptionPrompt: *const c_void;
    fn CGEventCreateKeyboardEvent(source: *const c_void, key: u16, down: bool) -> *mut c_void;
    fn CGEventSetFlags(event: *mut c_void, flags: u64);
    fn CGEventPostToPid(pid: i32, event: *mut c_void);
}

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFRelease(cf: *const c_void);
    fn CFDictionaryCreate(
        allocator: *const c_void,
        keys: *const *const c_void,
        values: *const *const c_void,
        count: isize,
        key_callbacks: *const c_void,
        value_callbacks: *const c_void,
    ) -> *const c_void;
    static kCFBooleanTrue: *const c_void;
    static kCFTypeDictionaryKeyCallBacks: u8;
    static kCFTypeDictionaryValueCallBacks: u8;
}

static ASKED: AtomicBool = AtomicBool::new(false);

/// §12.2: whether the agent may send keys. The first time in this process it asks the system, which shows
/// the person where to grant it.
fn trusted() -> bool {
    if ASKED.swap(true, Ordering::SeqCst) {
        // SAFETY: no options.
        return unsafe { AXIsProcessTrustedWithOptions(std::ptr::null()) } != 0;
    }
    // SAFETY: a dictionary of one CF key and one CF boolean, released after the call.
    unsafe {
        let keys = [kAXTrustedCheckOptionPrompt];
        let values = [kCFBooleanTrue];
        let options = CFDictionaryCreate(
            std::ptr::null(),
            keys.as_ptr(),
            values.as_ptr(),
            1,
            (&raw const kCFTypeDictionaryKeyCallBacks).cast(),
            (&raw const kCFTypeDictionaryValueCallBacks).cast(),
        );
        let ok = AXIsProcessTrustedWithOptions(options) != 0;
        if !options.is_null() {
            CFRelease(options);
        }
        ok
    }
}

/// The shortcut, down and up, to that process only.
fn post(pid: i32, keys: Keys) {
    for down in [true, false] {
        // SAFETY: an event we create, post and release.
        unsafe {
            let event = CGEventCreateKeyboardEvent(std::ptr::null(), keys.code, down);
            if event.is_null() {
                return;
            }
            CGEventSetFlags(event, keys.flags);
            CGEventPostToPid(pid, event);
            CFRelease(event);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn open_runs_hidden_or_with_a_url_by_that_app() {
        let b = Path::new("/Applications/Demo.app");
        assert_eq!(open_args(b, None, false), ["-a", "/Applications/Demo.app"]);
        assert_eq!(
            open_args(b, None, true),
            ["-g", "-j", "-a", "/Applications/Demo.app"]
        );
        assert_eq!(
            open_args(b, Some("demo://controls"), false),
            ["-a", "/Applications/Demo.app", "demo://controls"]
        );
    }

    #[test]
    fn lsappinfo_answers_are_read() {
        assert_eq!(front_asn("ASN:0x0-0x1d01d:\n"), Some("ASN:0x0-0x1d01d:"));
        assert_eq!(front_asn(""), None);
        assert_eq!(parse_pid("\"pid\"=78620\n"), Some(78620));
        assert_eq!(parse_pid("\"pid\"=[ NULL ]"), None);
        assert_eq!(parse_pid(""), None);
    }

    const NOW: Duration = Duration::ZERO;
    const POLL: Duration = Duration::from_millis(1);

    #[test]
    fn an_app_in_front_at_once_is_opened_once() {
        let mut opens = Vec::new();
        let got = bring_to_front(
            |t| {
                opens.push(t);
                Ok(())
            },
            || Ok(()),
            NOW,
            POLL,
        );
        assert_eq!(got, Opened::Front(1));
        assert_eq!(opens, [1]);
    }

    #[test]
    fn an_app_that_comes_late_is_waited_for() {
        let mut asked = 0;
        let got = bring_to_front(
            |_| Ok(()),
            || {
                asked += 1;
                if asked < 3 { Err(None) } else { Ok(()) }
            },
            Duration::from_secs(5),
            POLL,
        );
        assert_eq!(got, Opened::Front(1));
    }

    #[test]
    fn an_app_not_in_front_is_opened_once_more() {
        let mut opens = Vec::new();
        let front = std::cell::Cell::new(false);
        let got = bring_to_front(
            |t| {
                opens.push(t);
                front.set(t == 2);
                Ok(())
            },
            || {
                if front.get() {
                    Ok(())
                } else {
                    Err(Some("/Other.app".into()))
                }
            },
            NOW,
            POLL,
        );
        assert_eq!(got, Opened::Front(2));
        assert_eq!(opens, [1, 2]);
    }

    #[test]
    fn never_in_front_says_what_was_and_stops_at_two() {
        let mut opens = 0;
        let got = bring_to_front(
            |_| {
                opens += 1;
                Ok(())
            },
            || Err(Some("/Other.app".into())),
            NOW,
            POLL,
        );
        assert_eq!(got, Opened::NotFront(Some("/Other.app".into())));
        assert_eq!(opens, 2);
    }

    #[test]
    fn a_failed_open_is_tried_once_more() {
        let got = bring_to_front(
            |t| if t == 1 { Err("exit 1".into()) } else { Ok(()) },
            || Ok(()),
            NOW,
            POLL,
        );
        assert_eq!(got, Opened::Front(2));
        let got = bring_to_front(|t| Err(format!("exit {t}")), || Ok(()), NOW, POLL);
        assert_eq!(got, Opened::Failed("exit 2".into()));
    }

    #[test]
    fn this_process_is_not_inside_a_made_up_bundle() {
        assert_eq!(pid_of(Path::new("/nonexistent/Nothing.app")), None);
    }
}
