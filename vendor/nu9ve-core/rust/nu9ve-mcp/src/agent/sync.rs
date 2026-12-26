//! `cloud_v1` 0.12 (nu9ve-agent-v1 §5.3): when the agent asks the cloud module for a pass over the sources of other
//! devices (`nu9ve-cloud --json sync-now`), and the local notice after a pass that wrote a replica.
//!
//! There is no permanent connection. A pass runs when the agent starts (it starts at login), when the Mac wakes,
//! when the network comes back, every 15 minutes while the person uses the Mac (not idle, not in Low Power Mode),
//! and when an app asks (`cloud_sync_now`). Wake is seen without the system's notification: the monotonic clock
//! stops during sleep and the wall clock does not, so a gap between them is a sleep. The network is the set of this
//! machine's non-loopback addresses.
//!
//! Since 0.13 (§5.4) the same loop publishes the documents that waited for their turn ([`super::publish`]): one
//! thing at a time, the pass or a document, never both.

use serde_json::{Value, json};
use std::collections::BTreeSet;
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant, SystemTime};

/// How often the loop looks at the clocks, the network and the timer.
const TICK: Duration = Duration::from_secs(30);
/// A pass every this long while the person uses the Mac.
pub const EVERY: Duration = Duration::from_secs(15 * 60);
/// More than this between the wall clock and the monotonic one is a sleep.
const SLEEP_GAP: Duration = Duration::from_secs(60);
/// The notice an app listens to: a replica changed; reread. No object, no data.
pub const NOTICE: &str = "app.nu9ve.items.changed";

/// Why a pass runs, for the log and for `cloud_sync_state`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reason {
    Start,
    Wake,
    Network,
    Timer,
    Asked,
}

impl Reason {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Start => "start",
            Self::Wake => "wake",
            Self::Network => "network",
            Self::Timer => "timer",
            Self::Asked => "asked",
        }
    }
}

/// Whether the clocks say the machine slept between two looks: the wall clock moved more than the monotonic one by
/// more than [`SLEEP_GAP`]. A wall clock set back is no sleep.
pub fn slept(wall: Duration, monotonic: Duration) -> bool {
    wall > monotonic && wall - monotonic > SLEEP_GAP
}

/// Whether the addresses say the network came back or changed: a different non-empty set.
pub fn network_back(before: &BTreeSet<String>, now: &BTreeSet<String>) -> bool {
    !now.is_empty() && now != before
}

/// This machine's non-loopback addresses.
fn addresses() -> BTreeSet<String> {
    if_addrs::get_if_addrs()
        .unwrap_or_default()
        .into_iter()
        .filter(|i| !i.is_loopback() && !i.is_link_local())
        .map(|i| i.ip().to_string())
        .collect()
}

/// Whether the person is using the Mac: input in the last [`EVERY`], and not in Low Power Mode.
#[cfg(target_os = "macos")]
fn in_use() -> bool {
    let idle = std::process::Command::new("/usr/sbin/ioreg")
        .args(["-c", "IOHIDSystem", "-d", "4"])
        .output()
        .ok()
        .and_then(|o| {
            String::from_utf8_lossy(&o.stdout)
                .lines()
                .find(|l| l.contains("\"HIDIdleTime\""))
                .and_then(|l| l.rsplit('=').next())
                .and_then(|n| n.trim().parse::<u64>().ok())
        });
    let low_power = std::process::Command::new("/usr/bin/pmset")
        .arg("-g")
        .output()
        .ok()
        .is_some_and(|o| {
            String::from_utf8_lossy(&o.stdout).lines().any(|l| {
                let mut words = l.split_whitespace();
                words.next() == Some("lowpowermode") && words.next() == Some("1")
            })
        });
    idle.is_none_or(|ns| Duration::from_nanos(ns) < EVERY) && !low_power
}

/// Whether the person is using the PC: input in the last [`EVERY`], and not in Battery Saver.
#[cfg(windows)]
fn in_use() -> bool {
    super::winsys::idle().is_none_or(|t| t < EVERY) && !super::winsys::battery_saver()
}

#[cfg(not(any(target_os = "macos", windows)))]
fn in_use() -> bool {
    true
}

/// A clock that stops while the machine sleeps: `Instant` does on macOS and Linux, and not on Windows.
#[cfg(windows)]
fn awake() -> Duration {
    super::winsys::awake()
}

#[cfg(not(windows))]
fn awake() -> Duration {
    static START: std::sync::OnceLock<Instant> = std::sync::OnceLock::new();
    START.get_or_init(Instant::now).elapsed()
}

/// Posts [`NOTICE`], without object or data.
pub fn notify() {
    post(NOTICE);
}

/// Posts a notice by its name, without object or data, by the distributed notification center.
#[cfg(target_os = "macos")]
pub fn post(name: &str) {
    use std::ffi::{CString, c_void};
    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        fn CFNotificationCenterGetDistributedCenter() -> *const c_void;
        fn CFNotificationCenterPostNotification(
            center: *const c_void,
            name: *const c_void,
            object: *const c_void,
            user_info: *const c_void,
            deliver_immediately: u8,
        );
        fn CFStringCreateWithCString(
            allocator: *const c_void,
            text: *const std::ffi::c_char,
            encoding: u32,
        ) -> *const c_void;
        fn CFRelease(cf: *const c_void);
    }
    const UTF8: u32 = 0x0800_0100;
    let Ok(name) = CString::new(name) else {
        return;
    };
    // SAFETY: a CF string we create and release; the center is a process-wide singleton not to be released.
    unsafe {
        let name = CFStringCreateWithCString(std::ptr::null(), name.as_ptr(), UTF8);
        if name.is_null() {
            return;
        }
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDistributedCenter(),
            name,
            std::ptr::null(),
            std::ptr::null(),
            1,
        );
        CFRelease(name);
    }
}

/// Windows has no notification center between processes: the notice is `notices\\<name>` in the agent folder, written
/// anew. An app watches that folder and rereads; what the file says is only so it changes.
#[cfg(windows)]
pub fn post(name: &str) {
    let Some(folder) = super::agent_dir().map(|dir| dir.join("notices")) else {
        return;
    };
    let now = format!("{}\n", nu9ve_device::now_utc());
    let posted = std::fs::create_dir_all(&folder)
        .and_then(|()| std::fs::write(folder.join(name), now.as_bytes()));
    if let Err(e) = posted {
        super::serve::log(&format!("notice {name}: {e}"));
    }
}

#[cfg(not(any(target_os = "macos", windows)))]
pub fn post(_: &str) {}

#[derive(Default)]
struct State {
    stop: bool,
    asked: bool,
    running: bool,
    last_poll_at: Option<String>,
    last_reason: Option<Reason>,
    next_poll: Option<SystemTime>,
    /// When the next waiting document goes out, and whether the loop must look at it again.
    doc_due: Option<Instant>,
    nudged: bool,
}

/// The loop's shared state, between the loop, `cloud_sync_now` and `cloud_sync_state`.
pub struct Shared {
    state: Mutex<State>,
    wake: Condvar,
}

impl Shared {
    /// `cloud_sync_now`: asks for a pass now. `false` when one is already running.
    pub fn ask(&self) -> bool {
        let Ok(mut s) = self.state.lock() else {
            return false;
        };
        if s.running {
            return false;
        }
        s.asked = true;
        self.wake.notify_all();
        true
    }

    /// A document waits until `at`: the loop publishes it then (or sooner if another was due sooner).
    pub fn due(&self, at: Instant) {
        let Ok(mut s) = self.state.lock() else {
            return;
        };
        s.doc_due = Some(s.doc_due.map_or(at, |d| d.min(at)));
        s.nudged = true;
        self.wake.notify_all();
    }

    /// What `cloud_sync_state` adds to the module's answer.
    pub fn view(&self) -> Value {
        let Ok(s) = self.state.lock() else {
            return json!({});
        };
        json!({
            "last_poll_at": s.last_poll_at,
            "next_poll_at": s.next_poll.map(rfc3339),
            "running": s.running,
            "last_reason": s.last_reason.map(Reason::as_str),
        })
    }
}

fn rfc3339(at: SystemTime) -> String {
    let since = at
        .duration_since(SystemTime::UNIX_EPOCH)
        .unwrap_or_default();
    let secs = since.as_secs() as i64;
    let (days, rem) = (secs.div_euclid(86400), secs.rem_euclid(86400));
    // Howard Hinnant's civil_from_days.
    let z = days + 719468;
    let era = z.div_euclid(146097);
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        rem / 3600,
        rem % 3600 / 60,
        rem % 60
    )
}

/// The loop's thread; dropping it stops the loop after the pass in course, if any.
pub struct Loop {
    shared: Arc<Shared>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl Loop {
    pub fn shared(&self) -> Arc<Shared> {
        self.shared.clone()
    }
}

impl Drop for Loop {
    fn drop(&mut self) {
        if let Ok(mut s) = self.shared.state.lock() {
            s.stop = true;
        }
        self.shared.wake.notify_all();
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

/// Starts the loop. `pass` runs one pass and says how many replicas it changed; `post` is the notice; `flush`
/// publishes the documents whose turn came and says when the next one goes out.
pub fn start(
    pass: impl Fn(Reason) -> Option<u64> + Send + 'static,
    post: impl Fn() + Send + 'static,
    flush: impl Fn() -> Option<Instant> + Send + 'static,
) -> Loop {
    let shared = Arc::new(Shared {
        state: Mutex::new(State::default()),
        wake: Condvar::new(),
    });
    let inner = shared.clone();
    let thread = std::thread::Builder::new()
        .name("cloud-sync".into())
        .spawn(move || run(&inner, pass, post, flush))
        .ok();
    Loop { shared, thread }
}

fn run(
    shared: &Shared,
    pass: impl Fn(Reason) -> Option<u64>,
    post: impl Fn(),
    flush: impl Fn() -> Option<Instant>,
) {
    let mut reason = Some(Reason::Start);
    let mut wall = SystemTime::now();
    let mut mono = awake();
    let mut net = addresses();
    let mut due = Instant::now() + EVERY;
    loop {
        if let Some(why) = reason.take() {
            if let Ok(mut s) = shared.state.lock() {
                s.running = true;
                s.asked = false;
            }
            let changed = pass(why);
            if changed.is_some_and(|n| n > 0) {
                post();
            }
            // A document whose turn came during the pass goes out after it.
            let next = flush();
            if let Ok(mut s) = shared.state.lock()
                && let Some(next) = next
            {
                s.doc_due = Some(s.doc_due.map_or(next, |d| d.min(next)));
            }
            due = Instant::now() + EVERY;
            if let Ok(mut s) = shared.state.lock() {
                s.running = false;
                s.last_poll_at = Some(rfc3339(SystemTime::now()));
                s.last_reason = Some(why);
                s.next_poll = Some(SystemTime::now() + EVERY);
            }
        }
        let Ok(mut guard) = shared.state.lock() else {
            return;
        };
        guard.nudged = false;
        let wait = guard.doc_due.map_or(TICK, |at| {
            at.saturating_duration_since(Instant::now()).min(TICK)
        });
        let Ok((mut guard, _)) = shared
            .wake
            .wait_timeout_while(guard, wait, |s| !s.stop && !s.asked && !s.nudged)
        else {
            return;
        };
        if guard.stop {
            return;
        }
        let asked = guard.asked;
        let doc_due = guard.doc_due.is_some_and(|at| at <= Instant::now());
        if doc_due {
            guard.doc_due = None;
        }
        drop(guard);
        if doc_due {
            let next = flush();
            if let Ok(mut s) = shared.state.lock()
                && let Some(next) = next
            {
                s.doc_due = Some(s.doc_due.map_or(next, |d| d.min(next)));
            }
        }
        let (now_wall, now_mono) = (SystemTime::now(), awake());
        let gap_wall = now_wall.duration_since(wall).unwrap_or_default();
        let gap_mono = now_mono.saturating_sub(mono);
        (wall, mono) = (now_wall, now_mono);
        let now_net = addresses();
        let back = network_back(&net, &now_net);
        net = now_net;
        reason = if asked {
            Some(Reason::Asked)
        } else if slept(gap_wall, gap_mono) {
            Some(Reason::Wake)
        } else if back {
            Some(Reason::Network)
        } else if Instant::now() >= due {
            // Not in use: look again in a while without a pass.
            if in_use() {
                Some(Reason::Timer)
            } else {
                due = Instant::now() + TICK * 2;
                None
            }
        } else {
            None
        };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_gap_between_the_clocks_is_a_sleep() {
        let s = Duration::from_secs;
        assert!(!slept(s(30), s(30)));
        assert!(!slept(s(85), s(30)));
        assert!(slept(s(3600), s(30)));
        // A wall clock set back is no sleep.
        assert!(!slept(s(0), s(30)));
    }

    #[test]
    fn the_network_comes_back_with_a_new_address() {
        let set = |a: &[&str]| a.iter().map(|s| s.to_string()).collect::<BTreeSet<_>>();
        assert!(network_back(&set(&[]), &set(&["192.168.1.9"])));
        assert!(network_back(&set(&["192.168.1.9"]), &set(&["10.0.0.4"])));
        assert!(!network_back(
            &set(&["192.168.1.9"]),
            &set(&["192.168.1.9"])
        ));
        assert!(!network_back(&set(&["192.168.1.9"]), &set(&[])));
    }

    #[test]
    fn dates_are_rfc3339() {
        assert_eq!(rfc3339(SystemTime::UNIX_EPOCH), "1970-01-01T00:00:00Z");
        assert_eq!(
            rfc3339(SystemTime::UNIX_EPOCH + Duration::from_secs(1_765_648_931)),
            "2025-12-13T18:02:11Z"
        );
    }

    #[test]
    fn a_waiting_document_goes_out_at_its_time_without_a_pass() {
        let flushed = Arc::new(Mutex::new(Vec::new()));
        let f = flushed.clone();
        let lp = start(
            |_| Some(0),
            || {},
            move || {
                f.lock().unwrap().push(Instant::now());
                None
            },
        );
        let shared = lp.shared();
        let deadline = Instant::now() + Duration::from_secs(5);
        // The flush after the first pass.
        while flushed.lock().unwrap().is_empty() && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(10));
        }
        let at = Instant::now() + Duration::from_millis(300);
        shared.due(at);
        while flushed.lock().unwrap().len() < 2 && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(10));
        }
        drop(lp);
        let flushed = flushed.lock().unwrap();
        assert_eq!(flushed.len(), 2);
        assert!(flushed[1] >= at);
    }

    #[test]
    fn a_pass_runs_at_start_and_when_asked_and_posts_when_something_changed() {
        let calls = Arc::new(Mutex::new(Vec::new()));
        let posts = Arc::new(Mutex::new(0));
        let (c, p) = (calls.clone(), posts.clone());
        let lp = start(
            move |why| {
                c.lock().unwrap().push(why);
                Some(if why == Reason::Asked { 1 } else { 0 })
            },
            move || *p.lock().unwrap() += 1,
            || None,
        );
        let shared = lp.shared();
        let deadline = Instant::now() + Duration::from_secs(5);
        while calls.lock().unwrap().is_empty() && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(10));
        }
        while !shared.ask() && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(10));
        }
        while calls.lock().unwrap().len() < 2 && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(10));
        }
        drop(lp);
        assert_eq!(*calls.lock().unwrap(), [Reason::Start, Reason::Asked]);
        assert_eq!(*posts.lock().unwrap(), 1);
        assert!(shared.view()["last_poll_at"].is_string());
    }
}
