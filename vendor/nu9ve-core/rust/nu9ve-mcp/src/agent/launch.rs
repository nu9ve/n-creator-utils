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

/// Opens the app and, with `keys`, sends them once it is in front. Blocks: call it on a thread.
pub fn open(app: &str, bundle: &Path, url: Option<&str>, keys: Option<&str>, hidden: bool) {
    let running = pid_of(bundle).is_some();
    let status = Command::new("/usr/bin/open")
        .args(open_args(bundle, url, hidden))
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
    match status {
        Ok(s) if s.success() => {}
        Ok(s) => {
            super::serve::log(&format!("suite page: open {app}: {s}"));
            return;
        }
        Err(e) => {
            super::serve::log(&format!("suite page: open {app}: {e}"));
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
    let mut path = vec![0u8; libc::PROC_PIDPATHINFO_MAXSIZE as usize];
    pids.truncate(n as usize);
    pids.into_iter().filter(|p| *p > 0).find(|pid| {
        // SAFETY: a buffer of its own size.
        let len = unsafe { libc::proc_pidpath(*pid, path.as_mut_ptr().cast(), path.len() as u32) };
        len > 0
            && Path::new(std::str::from_utf8(&path[..len as usize]).unwrap_or(""))
                .starts_with(&inside)
    })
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
    fn this_process_is_not_inside_a_made_up_bundle() {
        assert_eq!(pid_of(Path::new("/nonexistent/Nothing.app")), None);
    }
}
