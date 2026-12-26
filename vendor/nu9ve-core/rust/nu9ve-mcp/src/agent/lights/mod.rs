//! nu9ve-lights-v1 in the agent: the only owner of this machine's bridges and lights. One thread per
//! protocol (a Hue bridge, the Kasa devices, or the fake one in QA) owns it and waits for its events;
//! the suite engine's `lights_*` methods read and change the model those threads keep up to date.
//!
//! In QA (`NU9VE_AGENT_DIR`) nothing touches the network: only `NU9VE_QA_LIGHTS` (the fake protocol of
//! nu9ve-lights) serves lights.

mod groups;
mod store;
mod write;

use super::serve::log;
use nu9ve_engine::RpcError;
use nu9ve_lights::hold::Holds;
use nu9ve_lights::library::{self, Layer};
use nu9ve_lights::queue::Queue;
use nu9ve_lights::{
    Bridge, BridgeState, Change, Error, Fixture, Protocol, Snapshot, State, Target, Update, id,
};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, VecDeque};
use std::net::{IpAddr, Ipv4Addr, SocketAddr};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

pub const CAPABILITY: &str = "lights_v1";
/// §8: the methods, and the level of each as an MCP tool (`None`: not a tool).
pub const METHODS: [(&str, Option<&str>); 12] = [
    ("lights", Some("read")),
    ("lights_events", None),
    ("lights_looks", Some("read")),
    ("lights_library", Some("read")),
    ("lights_look_set", Some("act")),
    ("lights_look_release", Some("act")),
    ("lights_set", Some("act")),
    ("lights_pair", Some("act")),
    ("lights_library_write", Some("edit")),
    ("lights_group_set", Some("edit")),
    ("lights_group_delete", Some("edit")),
    ("lights_groups_order", Some("edit")),
];
const EVENTS_KEPT: usize = 256;
const MAX_WAIT_MS: u64 = 20_000;
/// How often the network is searched again for bridges and Kasa devices (an address may change).
const DISCOVER_EVERY: Duration = Duration::from_secs(15 * 60);
/// After a search the local network refused (it happens on the first one after the binary is replaced, with
/// the permission still on), the next comes this soon, doubling while it keeps failing, up to `DISCOVER_EVERY`.
const DISCOVER_RETRY: Duration = Duration::from_secs(30);
/// How long a Kasa search listens: KL125 on Wi-Fi take 280–400 ms and miss some single questions, so the
/// questions go out twice inside it (`nu9ve_kasa::discover_from`).
const KASA_LISTEN: Duration = Duration::from_secs(5);

/// When to search again: `DISCOVER_EVERY`, or after `refused` searches in a row the local network refused,
/// 30 s, 60 s, 2 min… up to it.
fn next_search(refused: u32) -> Duration {
    if refused == 0 {
        return DISCOVER_EVERY;
    }
    DISCOVER_RETRY
        .saturating_mul(1 << (refused - 1).min(10))
        .min(DISCOVER_EVERY)
}
/// What the agent expects a fixture to show is forgotten after this long without a read that confirms
/// it (a bridge whose event never came): the next request compares against what was read.
const EXPECTED_FOR: Duration = Duration::from_secs(15);

/// One protocol's part of the model.
struct Slot {
    key: String,
    name: String,
    /// The bridge as configured, shown while the protocol cannot read it.
    bridge: Option<Bridge>,
    error: Option<Error>,
    snapshot: Snapshot,
}

/// A Hue bridge found on the network and not paired yet.
#[derive(Clone)]
struct Pending {
    bridge: Bridge,
    address: SocketAddr,
}

#[derive(Default)]
struct Model {
    revision: u64,
    events: VecDeque<(u64, Value)>,
    slots: Vec<Slot>,
    pending: Vec<Pending>,
    /// The discovery's own problem (the local network permission, §10 of the contract).
    discovery: Option<Error>,
    /// §6: the temporary looks that are on now.
    holds: Holds,
    /// §8: what each fixture should show once its commands land, and since when. Never its `state`: that
    /// is only what the devices said. Requests compare against both; `lights` shows it as `expected`.
    expected: BTreeMap<String, (State, Instant)>,
    /// The search for Hue bridges ran and could use the network.
    hue_searched: bool,
}

impl Model {
    fn event(&mut self, mut e: Value) {
        self.revision += 1;
        e["seq"] = json!(self.revision);
        self.events.push_back((self.revision, e));
        while self.events.len() > EVENTS_KEPT {
            self.events.pop_front();
        }
    }

    fn slot(&mut self, key: &str) -> Option<&mut Slot> {
        self.slots.iter_mut().find(|s| s.key == key)
    }

    fn fixtures(&self) -> impl Iterator<Item = (&Slot, &Fixture)> {
        self.slots
            .iter()
            .flat_map(|s| s.snapshot.fixtures.iter().map(move |f| (s, f)))
    }

    /// Forgets what was expected too long ago.
    fn prune(&mut self) {
        let now = Instant::now();
        self.expected
            .retain(|_, (_, at)| now.saturating_duration_since(*at) < EXPECTED_FOR);
    }

    /// What a fixture was read to show, with what is on its way merged in.
    fn shown(&self, f: &Fixture) -> State {
        match self.expected.get(&f.id) {
            Some((e, _)) => f.state.merge(e),
            None => f.state.clone(),
        }
    }

    /// The fixtures a protocol's target touches.
    fn touched(&self, key: &str, target: &Target) -> Vec<String> {
        match target {
            Target::Fixture(f) => vec![f.clone()],
            Target::Group(g) => self
                .slots
                .iter()
                .filter(|s| s.key == key)
                .flat_map(|s| &s.snapshot.groups)
                .find(|x| &x.id == g)
                .map(|x| x.members.clone())
                .unwrap_or_default(),
        }
    }

    /// A read of a fixture: its state becomes what the device said. `confirm` says the read came right
    /// after a command to it, so nothing more is expected; otherwise only what it now shows is dropped.
    fn read_state(
        &mut self,
        key: &str,
        fixture: &str,
        state: &State,
        reachable: Option<bool>,
        confirm: bool,
    ) {
        let Some(slot) = self.slot(key) else { return };
        let Some(f) = slot.snapshot.fixtures.iter_mut().find(|f| f.id == fixture) else {
            return;
        };
        let next = f.state.merge(&state.only(&f.capabilities));
        let reach = reachable.filter(|r| *r != f.reachable);
        let changed = next != f.state || reach.is_some();
        f.state = next;
        if let Some(r) = reach {
            f.reachable = r;
        }
        let now = f.state.clone();
        let done = confirm
            || self
                .expected
                .get(fixture)
                .is_some_and(|(e, _)| e.shown_in(&now));
        if done {
            self.expected.remove(fixture);
        }
        if changed {
            // §8: the color of what it shows after this read, with what is still on its way.
            let shown = match self.expected.get(fixture) {
                Some((e, _)) => now.merge(e),
                None => now,
            };
            let mut e = json!({"type": "state", "fixture": fixture, "state": state.to_json(),
                               "preview": nu9ve_lights::state::preview(&shown)});
            if let Some(r) = reach {
                e["reachable"] = json!(r);
            }
            self.event(e);
        }
    }
}

struct Shared {
    model: Mutex<Model>,
    changed: Condvar,
}

impl Shared {
    fn lock(&self) -> MutexGuard<'_, Model> {
        self.model.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn with(&self, f: impl FnOnce(&mut Model)) {
        let mut m = self.lock();
        let before = m.revision;
        f(&mut m);
        if m.revision != before {
            self.changed.notify_all();
        }
    }

    fn set_snapshot(&self, key: &str, snapshot: Snapshot) {
        self.with(|m| {
            let Some(slot) = m.slot(key) else { return };
            let was_error = slot.error.take();
            if slot.snapshot == snapshot && was_error.is_none() {
                return;
            }
            let bridges: Vec<Value> = snapshot.bridges.iter().map(Bridge::to_json).collect();
            slot.snapshot = snapshot;
            m.event(json!({"type": "inventory"}));
            for b in bridges {
                m.event(json!({"type": "bridge", "bridge": b["id"], "bridge_state": b["state"]}));
            }
        });
    }

    fn set_error(&self, key: &str, e: &Error) {
        self.with(|m| {
            let Some(slot) = m.slot(key) else { return };
            if slot.error.as_ref() == Some(e) {
                return;
            }
            slot.error = Some(e.clone());
            let bridge = slot.bridge.as_ref().map(|b| b.id.clone());
            let state = if e.code == "needs_pairing" {
                BridgeState::NeedsPairing
            } else {
                BridgeState::Unreachable
            };
            if let Some(b) = bridge {
                m.event(json!({"type": "bridge", "bridge": b, "bridge_state": state.as_str(), "error": e.code}));
            }
        });
    }

    /// A command that could not be sent: the apps hear it (§8).
    fn failed(&self, target: &str, e: &Error) {
        log(&format!("lights: {target}: {e}"));
        self.with(|m| m.event(json!({"type": "failed", "target": target, "code": e.code})));
    }

    /// A change that will not land: nothing of it is expected any more, and a fixture the protocol says
    /// it cannot write is read-only from now on, so the next request skips it (§8).
    fn dropped(&self, key: &str, target: &Target, e: &Error) {
        self.failed(target.id(), e);
        self.with(|m| {
            let touched = m.touched(key, target);
            for f in &touched {
                m.expected.remove(f);
            }
            if matches!(e.code, "unsupported" | "needs_klap") {
                let mut marked = false;
                for f in m
                    .slots
                    .iter_mut()
                    .filter(|s| s.key == key)
                    .flat_map(|s| s.snapshot.fixtures.iter_mut())
                    .filter(|f| touched.contains(&f.id))
                {
                    f.read_only = Some(e.clone());
                    marked = true;
                }
                if marked {
                    m.event(json!({"type": "inventory"}));
                }
            }
        });
    }

    /// What a protocol read back after a change: the truth about each fixture it touched.
    fn confirmed(&self, key: &str, target: &Target, updates: Vec<Update>) {
        self.with(|m| {
            let mut read = Vec::new();
            for u in updates {
                if let Update::State {
                    fixture,
                    state,
                    reachable,
                } = u
                {
                    m.read_state(key, &fixture, &state, reachable, true);
                    read.push(fixture);
                }
            }
            // A target read back as a whole: what it did not report is not expected either.
            if !read.is_empty() {
                for f in m.touched(key, target) {
                    m.expected.remove(&f);
                }
            }
        });
    }

    fn apply_update(&self, key: &str, update: Update) {
        self.with(|m| match update {
            Update::State {
                fixture,
                state,
                reachable,
            } => m.read_state(key, &fixture, &state, reachable, false),
            Update::Bridge { bridge, state } => {
                m.event(
                    json!({"type": "bridge", "bridge": bridge, "bridge_state": state.as_str()}),
                );
            }
            Update::Inventory => {}
        });
    }
}

/// What a protocol's thread is asked to send.
#[derive(Clone, Debug)]
enum Cmd {
    Change(Change),
    Recall(String, u32),
}

#[derive(Default)]
struct Flags {
    woken: bool,
    stopped: bool,
    commands: Vec<Cmd>,
}

/// Wakes a protocol's thread: its protocol has updates, it has commands, or it has to stop.
#[derive(Default)]
struct Signal {
    flags: Mutex<Flags>,
    cond: Condvar,
}

impl Signal {
    fn wake(&self) {
        if let Ok(mut f) = self.flags.lock() {
            f.woken = true;
        }
        self.cond.notify_all();
    }

    fn stop(&self) {
        if let Ok(mut f) = self.flags.lock() {
            f.stopped = true;
        }
        self.cond.notify_all();
    }

    fn send(&self, cmd: Cmd) {
        if let Ok(mut f) = self.flags.lock() {
            f.commands.push(cmd);
        }
        self.cond.notify_all();
    }

    /// Waits until woken, given commands, stopped or `deadline`. Returns (woken, stopped, commands).
    fn wait(&self, deadline: Option<Instant>) -> (bool, bool, Vec<Cmd>) {
        let Ok(mut f) = self.flags.lock() else {
            return (false, true, Vec::new());
        };
        while !f.woken && !f.stopped && f.commands.is_empty() {
            match deadline {
                Some(d) => {
                    let left = d.saturating_duration_since(Instant::now());
                    if left.is_zero() {
                        break;
                    }
                    match self.cond.wait_timeout(f, left) {
                        Ok((g, _)) => f = g,
                        Err(_) => return (false, true, Vec::new()),
                    }
                }
                None => match self.cond.wait(f) {
                    Ok(g) => f = g,
                    Err(_) => return (false, true, Vec::new()),
                },
            }
        }
        let out = (f.woken, f.stopped, std::mem::take(&mut f.commands));
        f.woken = false;
        out
    }
}

struct Driver {
    key: String,
    signal: Arc<Signal>,
    thread: Option<JoinHandle<()>>,
}

impl Drop for Driver {
    fn drop(&mut self) {
        self.signal.stop();
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

/// A command that failed for the network, to send again later (§7).
struct Retry {
    at: Instant,
    change: Change,
    attempts: u32,
}

const MAX_ATTEMPTS: u32 = 8;

fn retryable(e: &Error) -> bool {
    matches!(e.code, "unreachable" | "rate_limited" | "protocol")
}

/// The thread of one protocol: reads it when it says there are updates (or when it is due, if polled),
/// reads it all again after an inventory change or an error, with a growing wait, and sends what it is
/// asked through its queues (§7): one per kind of target, the latest value winning.
fn drive(mut p: Box<dyn Protocol>, key: String, shared: Arc<Shared>, signal: Arc<Signal>) {
    let waker = signal.clone();
    p.notify(Arc::new(move || waker.wake()));
    let start = Instant::now();
    let ms = |t: Instant| t.saturating_duration_since(start).as_millis() as u64;
    let interval = |t: &Target| p.interval(t).as_millis() as u64;
    let mut lights_q: Queue<Target> = Queue::new(interval(&Target::Fixture(String::new())));
    let mut groups_q: Queue<Target> = Queue::new(interval(&Target::Group(String::new())));
    let mut retries: Vec<Retry> = Vec::new();
    let mut need_snapshot = true;
    let mut retry_at: Option<Instant> = None;
    let mut backoff = Duration::from_millis(500);
    let fail = |e: &Error, retry_at: &mut Option<Instant>, backoff: &mut Duration| {
        shared.set_error(&key, e);
        *retry_at = Some(Instant::now() + *backoff);
        *backoff = (*backoff * 2).min(Duration::from_secs(30));
    };
    let (mut woken, mut commands) = (false, Vec::new());
    loop {
        if need_snapshot && retry_at.is_none_or(|t| Instant::now() >= t) {
            match p.snapshot() {
                Ok(s) => {
                    shared.set_snapshot(&key, s);
                    need_snapshot = false;
                    retry_at = None;
                    backoff = Duration::from_millis(500);
                }
                Err(e) => fail(&e, &mut retry_at, &mut backoff),
            }
        }
        let due = p.poll_at().is_some_and(|t| Instant::now() >= t);
        if woken || due {
            match p.updates(Duration::ZERO) {
                Ok(ups) => {
                    for u in ups {
                        if u == Update::Inventory {
                            need_snapshot = true;
                        } else {
                            shared.apply_update(&key, u);
                        }
                    }
                }
                Err(e) => {
                    need_snapshot = true;
                    fail(&e, &mut retry_at, &mut backoff);
                }
            }
        }
        // New commands: a target's new value replaces any retry of an older one.
        for cmd in std::mem::take(&mut commands) {
            match cmd {
                Cmd::Change(c) => {
                    retries.retain(|r| r.change.target != c.target);
                    let q = match c.target {
                        Target::Fixture(_) => &mut lights_q,
                        Target::Group(_) => &mut groups_q,
                    };
                    q.push(c.target, c.state, c.transition_ms);
                }
                Cmd::Recall(scene, ms) => {
                    if let Err(e) = p.recall(&scene, ms) {
                        shared.failed(&scene, &e);
                    }
                }
            }
        }
        let now = Instant::now();
        let (due_retries, later): (Vec<Retry>, Vec<Retry>) = std::mem::take(&mut retries)
            .into_iter()
            .partition(|r| r.at <= now);
        retries = later;
        let mut attempts_of = Vec::new();
        for r in due_retries {
            let q = match r.change.target {
                Target::Fixture(_) => &mut lights_q,
                Target::Group(_) => &mut groups_q,
            };
            if !q.contains(&r.change.target) {
                attempts_of.push((r.change.target.clone(), r.attempts));
                q.push(r.change.target, r.change.state, r.change.transition_ms);
            }
        }
        for q in [&mut lights_q, &mut groups_q] {
            while let Some((target, state, transition_ms)) = q.pop(ms(Instant::now())) {
                let change = Change {
                    target,
                    state,
                    transition_ms,
                };
                match p.apply(&change) {
                    // Read back: the model shows what the device says, never only what was sent.
                    Ok(()) => match p.confirm(&change.target) {
                        Ok(updates) => shared.confirmed(&key, &change.target, updates),
                        Err(e) => log(&format!("lights: {}: read back: {e}", change.target.id())),
                    },
                    Err(e) if retryable(&e) => {
                        let attempts = attempts_of
                            .iter()
                            .find(|(t, _)| *t == change.target)
                            .map_or(0, |(_, a)| *a)
                            + 1;
                        if attempts < MAX_ATTEMPTS {
                            let wait = Duration::from_millis(500 * (1 << (attempts - 1).min(6)))
                                .min(Duration::from_secs(30));
                            retries.push(Retry {
                                at: Instant::now() + wait,
                                change,
                                attempts,
                            });
                        } else {
                            shared.dropped(&key, &change.target, &e);
                        }
                    }
                    Err(e) => shared.dropped(&key, &change.target, &e),
                }
            }
        }
        let at = |due: Option<u64>| due.map(|d| start + Duration::from_millis(d));
        let deadline = [
            need_snapshot.then(|| retry_at.unwrap_or_else(Instant::now)),
            p.poll_at(),
            at(lights_q.due()),
            at(groups_q.due()),
            retries.iter().map(|r| r.at).min(),
        ]
        .into_iter()
        .flatten()
        .min();
        let (w, stopped, c) = signal.wait(deadline);
        if stopped {
            return;
        }
        woken = w;
        commands = c;
    }
}

/// A look's id and its pad color (nu9ve-surface-v1 §12).
#[cfg_attr(not(any(target_os = "macos", windows)), allow(dead_code))] // La superficie, que no existe en Linux.
pub type LookColor = (String, Option<String>);

pub struct Service {
    shared: Arc<Shared>,
    dir: PathBuf,
    library: PathBuf,
    /// One read-modify-write of a library file at a time (§5.1).
    library_lock: Mutex<()>,
    drivers: Mutex<Vec<Driver>>,
    stop: Arc<AtomicBool>,
    discovery: Mutex<Option<JoinHandle<()>>>,
    /// §6.1: the thread that follows the recording signal, and how to wake it to stop.
    recording: Mutex<Option<JoinHandle<()>>>,
    #[cfg(any(target_os = "macos", windows))]
    recording_stopper: Mutex<Option<super::watch::Stopper>>,
}

impl Drop for Service {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Ok(mut d) = self.drivers.lock() {
            d.clear();
        }
        if let Some(t) = self.discovery.lock().ok().and_then(|mut d| d.take()) {
            let _ = t.join();
        }
        #[cfg(any(target_os = "macos", windows))]
        if let Some(s) = self
            .recording_stopper
            .lock()
            .ok()
            .and_then(|mut s| s.take())
        {
            s.stop();
        }
        if let Some(t) = self.recording.lock().ok().and_then(|mut r| r.take()) {
            let _ = t.join();
        }
    }
}

/// nu9ve-recording-v1 §1: `NU9VE_RECORDING_DIR` (absolute), or `recording/` beside the agent folder, as the
/// surface reads it.
pub fn recording_dir(agent_dir: &Path) -> Option<PathBuf> {
    match std::env::var_os("NU9VE_RECORDING_DIR") {
        Some(d) => Some(PathBuf::from(d)).filter(|p| p.is_absolute()),
        None => Some(agent_dir.parent().unwrap_or(agent_dir).join("recording")),
    }
}

/// While something records, the signal is read again this often too: a producer that dies leaves its
/// file in `recording`, and no write says so (nu9ve-recording-v1 §4).
#[cfg(any(target_os = "macos", windows))]
const RECORDING_RECHECK: Duration = Duration::from_secs(5);
/// Where no folder change wakes the thread, how often it reads the signal: how late the light can be.
#[cfg(not(any(target_os = "macos", windows)))]
const RECORDING_POLL: Duration = Duration::from_secs(1);

/// §5: `NU9VE_LIGHTS_DIR` (absolute), or `lights/` beside the agent folder.
pub fn library_dir(agent_dir: &Path) -> PathBuf {
    std::env::var("NU9VE_LIGHTS_DIR")
        .ok()
        .map(PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| agent_dir.parent().unwrap_or(agent_dir).join("lights"))
}

impl Service {
    /// Starts serving lights, or `None` when this agent serves none (QA without a fake protocol).
    pub fn start(agent_dir: &Path) -> Option<Arc<Service>> {
        let qa = super::qa();
        let fake = std::env::var_os("NU9VE_QA_LIGHTS").map(PathBuf::from);
        if qa && fake.is_none() {
            return None;
        }
        let service = Arc::new(Service {
            shared: Arc::new(Shared {
                model: Mutex::new(Model::default()),
                changed: Condvar::new(),
            }),
            dir: agent_dir.to_path_buf(),
            library: library_dir(agent_dir),
            library_lock: Mutex::new(()),
            drivers: Mutex::new(Vec::new()),
            stop: Arc::new(AtomicBool::new(false)),
            discovery: Mutex::new(None),
            recording: Mutex::new(None),
            #[cfg(any(target_os = "macos", windows))]
            recording_stopper: Mutex::new(None),
        });
        if let Some(dir) = recording_dir(agent_dir) {
            service.follow_recording(dir);
        }
        // One fake protocol per file; several, separated as in PATH, give a house with several brands.
        if let Some(paths) = fake.filter(|_| qa) {
            for path in std::env::split_paths(&paths) {
                match nu9ve_lights::fake::FakeProtocol::from_file(&path) {
                    Ok(p) => {
                        let name = p.name().to_owned();
                        service.add(format!("qa:{name}"), &name, None, Box::new(p));
                    }
                    Err(e) => log(&format!("lights: {e}")),
                }
            }
            return Some(service);
        }
        // The bridges paired before, at their last address, at once; the discovery corrects it.
        for saved in store::bridges(agent_dir) {
            service.start_hue(&saved);
        }
        // The Kasa devices found before, too: without the local network they are listed as unreachable
        // instead of missing (§10).
        let known: Vec<nu9ve_kasa::Found> =
            store::kasa(agent_dir).into_iter().map(|(f, _)| f).collect();
        if !known.is_empty() {
            let p = nu9ve_kasa::KasaDevices::new(known, nu9ve_kasa::PORT);
            service.add("kasa".into(), "kasa", None, Box::new(p));
        }
        let weak = Arc::downgrade(&service);
        let stop = service.stop.clone();
        let thread = std::thread::Builder::new()
            .name("nu9ve lights discovery".into())
            .spawn(move || {
                let mut refused = 0;
                loop {
                    let Some(s) = weak.upgrade() else { return };
                    refused = if s.discover() { refused + 1 } else { 0 };
                    drop(s);
                    let until = Instant::now() + next_search(refused);
                    while Instant::now() < until {
                        if stop.load(Ordering::SeqCst) {
                            return;
                        }
                        std::thread::sleep(Duration::from_millis(200));
                    }
                }
            })
            .ok();
        if let Ok(mut d) = service.discovery.lock() {
            *d = thread;
        }
        Some(service)
    }

    /// §6.1: follows the recording signal in `dir` and tells `recording_changed` each time capturing
    /// starts or stops. By the events of the folder on macOS and Windows (nothing polls while nothing
    /// records); elsewhere it reads the folder every second.
    fn follow_recording(self: &Arc<Self>, dir: PathBuf) {
        let weak = Arc::downgrade(self);
        let stop = self.stop.clone();
        #[cfg(any(target_os = "macos", windows))]
        let watcher = super::watch::Watcher::new(vec![dir.clone()]).ok();
        #[cfg(any(target_os = "macos", windows))]
        if let (Some(w), Ok(mut s)) = (&watcher, self.recording_stopper.lock()) {
            *s = Some(w.stopper());
        }
        let thread = std::thread::Builder::new()
            .name("nu9ve lights recording".into())
            .spawn(move || {
                #[cfg(any(target_os = "macos", windows))]
                let mut watcher = watcher;
                let mut capturing = false;
                loop {
                    if stop.load(Ordering::SeqCst) {
                        return;
                    }
                    let now = nu9ve_recording::read_dir(&dir).capturing;
                    if now != capturing {
                        capturing = now;
                        let Some(s) = weak.upgrade() else { return };
                        s.recording_changed(now);
                    }
                    #[cfg(any(target_os = "macos", windows))]
                    let poll = if capturing {
                        RECORDING_RECHECK
                    } else {
                        Duration::from_secs(2)
                    };
                    #[cfg(not(any(target_os = "macos", windows)))]
                    let poll = RECORDING_POLL;
                    #[cfg(any(target_os = "macos", windows))]
                    if let Some(w) = watcher.as_mut() {
                        if w.wait_for(capturing.then_some(RECORDING_RECHECK))
                            == super::watch::Wait::Stopped
                        {
                            return;
                        }
                        continue;
                    }
                    let until = Instant::now() + poll;
                    while Instant::now() < until {
                        if stop.load(Ordering::SeqCst) {
                            return;
                        }
                        std::thread::sleep(Duration::from_millis(200));
                    }
                }
            })
            .ok();
        if let Ok(mut r) = self.recording.lock() {
            *r = thread;
        }
    }

    fn add(&self, key: String, name: &str, bridge: Option<Bridge>, p: Box<dyn Protocol>) {
        let Ok(mut drivers) = self.drivers.lock() else {
            return;
        };
        drivers.retain(|d| d.key != key);
        self.shared.with(|m| {
            m.slots.retain(|s| s.key != key);
            m.slots.push(Slot {
                key: key.clone(),
                name: name.to_owned(),
                bridge,
                error: None,
                snapshot: Snapshot::default(),
            });
        });
        let signal = Arc::new(Signal::default());
        let (shared, s, k) = (self.shared.clone(), signal.clone(), key.clone());
        let thread = std::thread::Builder::new()
            .name(format!("nu9ve lights {key}"))
            .spawn(move || drive(p, k, shared, s))
            .ok();
        drivers.push(Driver {
            key,
            signal,
            thread,
        });
    }

    fn has_driver(&self, key: &str) -> bool {
        self.drivers
            .lock()
            .is_ok_and(|d| d.iter().any(|x| x.key == key))
    }

    /// A paired bridge, with its keys from the keychain. Without them it is a bridge to pair again.
    fn start_hue(&self, saved: &Saved) -> bool {
        let (Ok(ip), Some(pin)) = (
            saved.address.parse::<IpAddr>(),
            nu9ve_hue::http::pin_from_hex(&saved.pin),
        ) else {
            return false;
        };
        let secret = match store::secret(&self.dir, &saved.id) {
            Ok(Some(s)) => s,
            Ok(None) => return false,
            Err(e) => {
                log(&format!("lights: {}: {e}", saved.id));
                return false;
            }
        };
        let Some(key) = secret["key"].as_str() else {
            return false;
        };
        let native = saved.id.trim_start_matches("hue:bridge:").to_owned();
        let paired = nu9ve_hue::Paired {
            bridge_id: native,
            key: key.to_owned(),
            client_key: secret["client_key"].as_str().map(str::to_owned),
            pin,
        };
        let bridge = Bridge {
            id: saved.id.clone(),
            brand: "hue".into(),
            model: saved.model.clone(),
            name: saved.name.clone(),
            firmware: None,
            state: BridgeState::Paired,
        };
        let p = nu9ve_hue::HueBridge::new(SocketAddr::new(ip, saved.port), &paired);
        self.add(saved.id.clone(), "hue", Some(bridge), Box::new(p));
        true
    }

    /// Searches every network this machine is on for Hue bridges and Kasa devices. True when the system
    /// refused the local network.
    fn discover(&self) -> bool {
        let mut problem = None;
        let interfaces = interfaces();
        let mut locals: Vec<Ipv4Addr> = interfaces.iter().map(|(ip, _)| *ip).collect();
        if locals.is_empty() {
            locals.push(Ipv4Addr::UNSPECIFIED);
        }
        match nu9ve_hue::mdns::discover_on(
            &locals,
            &[nu9ve_hue::mdns::MULTICAST],
            Duration::from_secs(3),
        ) {
            Ok(found) => {
                let saved = store::bridges(&self.dir);
                let mut pending = Vec::new();
                for f in found {
                    let id = format!("hue:bridge:{}", f.bridge_id);
                    if let Some(s) = saved.iter().find(|s| s.id == id) {
                        let moved = s.address != f.address.to_string() || s.port != f.port;
                        if moved {
                            let next = Saved {
                                address: f.address.to_string(),
                                port: f.port,
                                ..s.clone()
                            };
                            let _ = store::save(&self.dir, &next);
                        }
                        if moved || !self.has_driver(&id) {
                            let next = store::bridges(&self.dir);
                            if let Some(s) = next.iter().find(|s| s.id == id)
                                && self.start_hue(s)
                            {
                                continue;
                            }
                        } else {
                            continue;
                        }
                    }
                    pending.push(Pending {
                        bridge: Bridge {
                            id,
                            brand: "hue".into(),
                            model: f.model.clone(),
                            name: Some(f.name.clone()),
                            firmware: None,
                            state: BridgeState::NeedsPairing,
                        },
                        address: SocketAddr::new(f.address, f.port),
                    });
                }
                self.shared.with(|m| {
                    let before: Vec<String> =
                        m.pending.iter().map(|p| p.bridge.id.clone()).collect();
                    let after: Vec<String> = pending.iter().map(|p| p.bridge.id.clone()).collect();
                    m.pending = pending;
                    let first = !m.hue_searched;
                    m.hue_searched = true;
                    if before != after || first {
                        m.event(json!({"type": "inventory"}));
                    }
                });
            }
            Err(e) => problem = Some(network_problem(&e)),
        }
        let askings: Vec<nu9ve_kasa::Asking> = if interfaces.is_empty() {
            let (old, new) = nu9ve_kasa::broadcast();
            vec![nu9ve_kasa::Asking {
                local: Ipv4Addr::UNSPECIFIED,
                old,
                new,
            }]
        } else {
            interfaces
                .iter()
                .map(|(ip, b)| nu9ve_kasa::Asking::interface(*ip, *b))
                .collect()
        };
        match nu9ve_kasa::discover_from(&askings, KASA_LISTEN) {
            Ok(found) if !found.is_empty() => self.kasa_found(found),
            Ok(_) => {}
            Err(e) => problem = problem.or(Some(network_problem(&e))),
        }
        let refused = problem.as_ref().is_some_and(|e| e.code == "local_network");
        self.shared.with(|m| {
            if m.discovery != problem {
                m.discovery = problem;
                m.event(json!({"type": "inventory"}));
            }
        });
        refused
    }
}

use store::Saved;

impl Service {
    /// Joins what a Kasa discovery found with the devices known before, saves them, and starts the protocol
    /// again only if a device was added or moved: one that did not answer this time stays listed (§10).
    fn kasa_found(&self, found: Vec<nu9ve_kasa::Found>) {
        let now = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |d| d.as_secs());
        let before = store::kasa(&self.dir);
        let known: Vec<nu9ve_kasa::Found> = before.iter().map(|(f, _)| f.clone()).collect();
        let found_ids: Vec<String> = nu9ve_kasa::merge(found.clone())
            .into_iter()
            .map(|f| f.device_id)
            .collect();
        let all = nu9ve_kasa::keep_known(known, found);
        let dated: Vec<(nu9ve_kasa::Found, u64)> = all
            .into_iter()
            .map(|f| {
                let seen = if found_ids.contains(&f.device_id) {
                    now
                } else {
                    before
                        .iter()
                        .find(|(b, _)| b.device_id == f.device_id)
                        .map_or(now, |(_, s)| *s)
                };
                (f, seen)
            })
            .collect();
        let kept = match store::save_kasa(&self.dir, dated.clone(), now) {
            Ok(kept) => kept,
            Err(e) => {
                log(&format!("lights: no se guardaron los Kasa: {e}"));
                dated
            }
        };
        let place = |l: &[(nu9ve_kasa::Found, u64)]| -> Vec<(String, IpAddr)> {
            l.iter()
                .map(|(f, _)| (f.device_id.clone(), f.address))
                .collect()
        };
        let running = self.shared.lock().slots.iter().any(|s| s.key == "kasa");
        if !running || place(&kept) != place(&before) {
            let devices = kept.into_iter().map(|(f, _)| f).collect();
            let p = nu9ve_kasa::KasaDevices::new(devices, nu9ve_kasa::PORT);
            self.add("kasa".into(), "kasa", None, Box::new(p));
        }
    }
}

/// This machine's IPv4 interfaces that are up and reach a network: each with its broadcast address. Not
/// the loopback, link-local addresses or point-to-point links (a VPN), which have no lights.
fn interfaces() -> Vec<(Ipv4Addr, Ipv4Addr)> {
    let mut out: Vec<(Ipv4Addr, Ipv4Addr)> = Vec::new();
    for i in if_addrs::get_if_addrs().unwrap_or_default() {
        if !i.is_oper_up() || i.is_loopback() {
            continue;
        }
        let if_addrs::IfAddr::V4(a) = i.addr else {
            continue;
        };
        if a.ip.is_loopback() || a.ip.is_link_local() || a.prefixlen >= 31 {
            continue;
        }
        let broadcast = a
            .broadcast
            .unwrap_or_else(|| Ipv4Addr::from(u32::from(a.ip) | !u32::from(a.netmask)));
        if !out.iter().any(|(ip, _)| *ip == a.ip) {
            out.push((a.ip, broadcast));
        }
    }
    out
}

/// A refusal of the local network (macOS 15 without the permission) said in the person's words.
fn network_problem(e: &std::io::Error) -> Error {
    // EHOSTUNREACH and ENETUNREACH on macOS when the local network is not allowed; EPERM/EACCES too.
    let refused = matches!(e.raw_os_error(), Some(1 | 13 | 51 | 65))
        || e.kind() == std::io::ErrorKind::PermissionDenied;
    if refused {
        Error::new(
            "local_network",
            "El sistema no deja al agente usar la red local: Ajustes del Sistema → Privacidad y seguridad → Red local → nu9ve.",
        )
    } else {
        Error::unreachable(format!("No se pudo buscar en la red: {e}"))
    }
}

fn invalid(message: impl Into<String>) -> RpcError {
    RpcError::new("invalid_params", message)
}

fn lights_error(e: &Error) -> RpcError {
    RpcError::new(e.code, e.message.clone())
}

impl Service {
    /// §2: everything the agent knows.
    fn inventory(&self) -> Value {
        let suite = self.read_layer(Layer::Suite, None, None).0;
        let mut m = self.shared.lock();
        m.prune();
        let mut bridges: Vec<Value> = Vec::new();
        let mut protocols = Vec::new();
        for s in &m.slots {
            let mut p =
                json!({"name": s.name, "state": if s.error.is_some() { "error" } else { "ok" }});
            if let Some(e) = &s.error {
                p["error"] = json!({"code": e.code, "message": e.message});
            }
            protocols.push(p);
            let shown: Vec<Bridge> = match (&s.error, &s.bridge) {
                (Some(e), Some(b)) => vec![Bridge {
                    state: if e.code == "needs_pairing" {
                        BridgeState::NeedsPairing
                    } else {
                        BridgeState::Unreachable
                    },
                    ..b.clone()
                }],
                (None, Some(b)) if s.snapshot.bridges.is_empty() => vec![b.clone()],
                _ => s.snapshot.bridges.clone(),
            };
            bridges.extend(shown.iter().map(Bridge::to_json));
        }
        for p in &m.pending {
            if !bridges.iter().any(|b| b["id"] == p.bridge.id.as_str()) {
                bridges.push(p.bridge.to_json());
            }
        }
        // Hue with no bridge paired yet: searching, and what it found waits in `bridges` to be paired.
        if m.hue_searched && !m.slots.iter().any(|s| s.name == "hue") {
            protocols.push(json!({"name": "hue", "state": "ok"}));
        }
        if let Some(e) = &m.discovery {
            protocols.push(json!({"name": "discovery", "state": "error", "error": {"code": e.code, "message": e.message}}));
        }
        let fixtures: Vec<Value> = m
            .fixtures()
            .map(|(s, f)| {
                let mut v = f.to_json();
                if s.error.is_some() {
                    v["reachable"] = json!(false);
                }
                if let Some((e, _)) = m.expected.get(&f.id) {
                    v["expected"] = e.to_json();
                }
                v
            })
            .collect();
        let mut groups: Vec<Value> = m
            .slots
            .iter()
            .flat_map(|s| s.snapshot.groups.iter().map(nu9ve_lights::Group::to_json))
            .collect();
        for g in suite.iter().flat_map(|d| &d.groups) {
            groups.push(json!({"id": g.id, "name": g.title, "members": g.members}));
        }
        let scenes: Vec<Value> = m
            .slots
            .iter()
            .flat_map(|s| s.snapshot.scenes.iter().map(nu9ve_lights::Scene::to_json))
            .collect();
        json!({"contract": nu9ve_lights::CONTRACT, "revision": m.revision, "bridges": bridges,
            "fixtures": fixtures, "groups": groups, "scenes": scenes, "holds": m.holds.active(),
            "protocols": protocols})
    }

    /// §8: waits up to `wait_ms` for a revision after `after`.
    fn events(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let after = args
            .get("after")
            .map_or(Some(0), Value::as_u64)
            .ok_or_else(|| invalid("after es un entero."))?;
        let wait = args
            .get("wait_ms")
            .map_or(Some(0), Value::as_u64)
            .filter(|w| *w <= MAX_WAIT_MS)
            .ok_or_else(|| invalid("wait_ms va de 0 a 20000."))?;
        let deadline = Instant::now() + Duration::from_millis(wait);
        let mut m = self.shared.lock();
        while m.revision <= after {
            let left = deadline.saturating_duration_since(Instant::now());
            if left.is_zero() {
                break;
            }
            m = match self.shared.changed.wait_timeout(m, left) {
                Ok((g, _)) => g,
                Err(e) => e.into_inner().0,
            };
        }
        let oldest = m.events.front().map_or(m.revision + 1, |e| e.0);
        let reset = after > m.revision || (after + 1 < oldest && after < m.revision);
        let events: Vec<Value> = if reset {
            Vec::new()
        } else {
            m.events
                .iter()
                .filter(|(seq, _)| *seq > after)
                .map(|(_, e)| e.clone())
                .collect()
        };
        Ok(json!({"revision": m.revision, "reset": reset, "events": events}))
    }

    fn layer_path(
        &self,
        layer: Layer,
        app: Option<&str>,
        profile: Option<&str>,
    ) -> Option<PathBuf> {
        match layer {
            Layer::Suite => Some(self.library.join("suite.json")),
            Layer::App => Some(self.library.join(format!("{}.json", app?))),
            Layer::Profile => Some(self.library.join(profile?).join(format!("{}.json", app?))),
        }
    }

    /// A layer's file: the document (if valid) and its problem (if any). A missing file has neither.
    fn read_layer(
        &self,
        layer: Layer,
        app: Option<&str>,
        profile: Option<&str>,
    ) -> (Option<library::Doc>, Option<&'static str>, Option<Value>) {
        let Some(path) = self.layer_path(layer, app, profile) else {
            return (None, None, None);
        };
        let Ok(bytes) = std::fs::read(&path) else {
            return (None, None, None);
        };
        match library::parse(&bytes, layer, app) {
            Ok(doc) => {
                let raw = serde_json::from_slice(&bytes).ok();
                (Some(doc), None, raw)
            }
            Err(p) => (None, Some(p), None),
        }
    }

    fn view(&self, args: &Map<String, Value>) -> Result<library::View, RpcError> {
        let (app, profile) = app_profile(args)?;
        let app = app.ok_or_else(|| invalid("Falta app."))?;
        let suite = self.read_layer(Layer::Suite, None, None).0;
        let own = self.read_layer(Layer::App, Some(app), None).0;
        let prof = profile.and_then(|p| self.read_layer(Layer::Profile, Some(app), Some(p)).0);
        Ok(library::resolve(
            suite.as_ref(),
            own.as_ref(),
            prof.as_ref(),
        ))
    }

    /// nu9ve-surface-v1 §12: an app's favorite looks, in order, and every look it can use with its pad
    /// color. `None` for an app name that is not valid.
    #[cfg_attr(not(any(target_os = "macos", windows)), allow(dead_code))]
    pub fn look_view(&self, app: &str) -> Option<(Vec<String>, Vec<LookColor>)> {
        let mut args = Map::new();
        args.insert("app".into(), json!(app));
        let view = self.view(&args).ok()?;
        let looks = view
            .looks
            .iter()
            .map(|(_, l)| (l.id.clone(), l.color.clone()))
            .collect();
        Some((view.favorites, looks))
    }

    fn library(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let layer = layer_of(args)?;
        let (app, profile) = app_profile(args)?;
        check_layer_args(layer, app, profile)?;
        let (_, problem, raw) = self.read_layer(layer, app, profile);
        Ok(
            json!({"layer": layer.as_str(), "app": app, "profile_id": profile, "document": raw, "problem": problem}),
        )
    }

    /// §9: pairs a bridge found on the network; the person pressed its button.
    fn pair(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let bridge = args
            .get("bridge")
            .and_then(Value::as_str)
            .filter(|b| id::kind(b) == Some(id::Kind::Bridge) && b.starts_with("hue:"))
            .ok_or_else(|| invalid("bridge es el id de un puente Hue (hue:bridge:…)."))?;
        let pending = {
            let m = self.shared.lock();
            m.pending.iter().find(|p| p.bridge.id == bridge).cloned()
        };
        let pending = match pending {
            Some(p) => p,
            None => {
                // A paired one that forgot the key can be paired again at its last address.
                let saved = store::bridges(&self.dir)
                    .into_iter()
                    .find(|s| s.id == bridge);
                let addr = saved
                    .as_ref()
                    .and_then(|s| Some(SocketAddr::new(s.address.parse().ok()?, s.port)))
                    .ok_or_else(|| {
                        RpcError::new("not_found", "No se encontró ese puente en la red.")
                    })?;
                Pending {
                    bridge: Bridge {
                        id: bridge.to_owned(),
                        brand: "hue".into(),
                        model: saved.as_ref().and_then(|s| s.model.clone()),
                        name: saved.as_ref().and_then(|s| s.name.clone()),
                        firmware: None,
                        state: BridgeState::NeedsPairing,
                    },
                    address: addr,
                }
            }
        };
        let native = bridge.trim_start_matches("hue:bridge:");
        let paired = nu9ve_hue::pair(pending.address, native).map_err(|e| lights_error(&e))?;
        let secret = json!({"key": paired.key, "client_key": paired.client_key});
        store::store_secret(&self.dir, bridge, &secret)
            .map_err(|e| RpcError::new("internal_error", e.to_string()))?;
        let saved = Saved {
            id: bridge.to_owned(),
            address: pending.address.ip().to_string(),
            port: pending.address.port(),
            pin: nu9ve_hue::http::pin_hex(&paired.pin),
            name: pending.bridge.name.clone(),
            model: pending.bridge.model.clone(),
        };
        store::save(&self.dir, &saved)
            .map_err(|e| RpcError::new("internal_error", e.to_string()))?;
        self.shared.with(|m| {
            m.pending.retain(|p| p.bridge.id != bridge);
            m.event(json!({"type": "bridge", "bridge": bridge, "bridge_state": "paired"}));
        });
        self.start_hue(&saved);
        Ok(json!({"bridge": bridge, "state": "paired"}))
    }

    /// A method by name, as an app calls it.
    pub fn method(&self, method: &str, args: &Map<String, Value>) -> Result<Value, RpcError> {
        match method {
            "lights" => Ok(self.inventory()),
            "lights_events" => self.events(args),
            "lights_looks" => self.view(args).map(|v| v.to_json()),
            "lights_library" => self.library(args),
            "lights_pair" => self.pair(args),
            "lights_set" => self.set(args),
            "lights_look_set" => self.look_set(args),
            "lights_look_release" => self.release(args),
            "lights_library_write" => self.library_write(args),
            "lights_group_set" => self.group_set(args),
            "lights_group_delete" => self.group_delete(args),
            "lights_groups_order" => self.groups_order(args),
            _ => Err(RpcError::new("not_found", "No hay ese método.")),
        }
    }

    /// The same as an MCP tool, with its level's grant (MCP v1 §3).
    pub fn call(
        &self,
        tool: &str,
        args: &Map<String, Value>,
        agent: &str,
        grant: Option<&str>,
    ) -> Result<Value, RpcError> {
        let Some((_, Some(level))) = METHODS.iter().find(|(m, _)| *m == tool) else {
            return Err(RpcError::new("not_found", "No hay esa herramienta."));
        };
        if *level != "read" && grant != Some(level) {
            return Err(RpcError::new(
                "permission_denied",
                "Esta herramienta pide el permiso de su nivel en la sesión.",
            ));
        }
        let out = self.method(tool, args)?;
        if *level != "read" {
            let line = json!({"at": nu9ve_device::now_utc(), "agent": agent, "tool": tool,
                "arguments": Value::Object(args.clone()), "result": out});
            let appended = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(self.dir.join("changes.ndjson"))
                .and_then(|mut f| {
                    std::io::Write::write_all(&mut f, format!("{line}\n").as_bytes())
                });
            if let Err(e) = appended {
                log(&format!("changes log: {e}"));
            }
        }
        Ok(out)
    }
}

fn layer_of(args: &Map<String, Value>) -> Result<Layer, RpcError> {
    match args.get("layer").and_then(Value::as_str) {
        Some("suite") => Ok(Layer::Suite),
        Some("app") => Ok(Layer::App),
        Some("profile") => Ok(Layer::Profile),
        _ => Err(invalid("layer es suite, app o profile.")),
    }
}

fn app_profile(args: &Map<String, Value>) -> Result<(Option<&str>, Option<&str>), RpcError> {
    let app = match args.get("app") {
        None | Some(Value::Null) => None,
        Some(v) => Some(
            v.as_str()
                .filter(|a| id::app_ok(a))
                .ok_or_else(|| invalid("app no es válida."))?,
        ),
    };
    let profile = match args.get("profile_id") {
        None | Some(Value::Null) => None,
        Some(v) => Some(
            v.as_str()
                .filter(|p| id::profile_ok(p))
                .ok_or_else(|| invalid("profile_id no es válido."))?,
        ),
    };
    Ok((app, profile))
}

fn check_layer_args(
    layer: Layer,
    app: Option<&str>,
    profile: Option<&str>,
) -> Result<(), RpcError> {
    match (layer, app, profile) {
        (Layer::Suite, None, None)
        | (Layer::App, Some(_), None)
        | (Layer::Profile, Some(_), Some(_)) => Ok(()),
        _ => Err(invalid(
            "suite no lleva app; app lleva app; profile lleva app y profile_id.",
        )),
    }
}

/// The MCP tools (§8), to add to the suite engine's.
pub fn tools() -> Vec<Value> {
    let none = json!({"type": "object", "properties": {}, "additionalProperties": false});
    let app = json!({"type": "string", "pattern": "^[a-z][a-z0-9-]{0,31}$"});
    let profile = json!({"type": "string", "pattern": "^[a-z0-9][a-z0-9-]{0,31}$"});
    vec![
        json!({"name": "lights", "title": "Luces", "level": "read",
            "description": "Los puentes, luces y enchufes de esta casa que maneja el agente: qué muestra cada uno (encendido, brillo, color), si está al alcance, sus habitaciones y grupos, las escenas del puente, las retenciones activas y el estado de cada protocolo. Los nombres los puso la persona en la app de cada marca.",
            "input_schema": none}),
        json!({"name": "lights_looks", "title": "Looks de una app", "level": "read",
            "description": "Los looks (estados de luz con nombre) que ve una app en un perfil: favoritos, los suyos, los elegidos de la suite y los demás de la suite, con las transiciones.",
            "input_schema": {"type": "object", "properties": {"app": app, "profile_id": profile}, "required": ["app"], "additionalProperties": false}}),
        json!({"name": "lights_library", "title": "Archivo de looks", "level": "read",
            "description": "El archivo de una capa de la biblioteca de luces (suite, app o perfil) tal cual, o por qué no vale.",
            "input_schema": {"type": "object", "properties": {"layer": {"enum": ["suite", "app", "profile"]}, "app": app, "profile_id": profile}, "required": ["layer"], "additionalProperties": false}}),
        json!({"name": "lights_look_set", "title": "Poner un look", "level": "act",
            "description": "Pone un look de la biblioteca (por su id, como lo ve la app) o una escena del puente (scene), con una transición (cut, fast, slow, otra de la app, o milisegundos). Con hold, es temporal: lights_look_release lo deshace y devuelve lo que había.",
            "input_schema": {"type": "object", "properties": {"app": app, "profile_id": profile, "look": {"type": "string"}, "scene": {"type": "string"}, "transition": {"type": ["string", "integer"]}, "hold": {"type": "string"}}, "additionalProperties": false}}),
        json!({"name": "lights_look_release", "title": "Soltar un look temporal", "level": "act",
            "description": "Suelta una retención: cada luz vuelve a lo que mostraba antes, salvo las que la persona cambió a mano mientras tanto.",
            "input_schema": {"type": "object", "properties": {"hold": {"type": "string"}, "transition": {"type": ["string", "integer"]}}, "required": ["hold"], "additionalProperties": false}}),
        json!({"name": "lights_set", "title": "Cambiar una luz o un grupo", "level": "act",
            "description": "Pone un aparato, una habitación, una zona o un grupo de la suite en un estado: on, brightness (0-100), xy o mirek (153-500), con transición.",
            "input_schema": {"type": "object", "properties": {"target": {"type": "string"}, "state": {"type": "object"}, "transition": {"type": ["string", "integer"]}, "hold": {"type": "string"}, "app": app}, "required": ["target", "state"], "additionalProperties": false}}),
        json!({"name": "lights_library_write", "title": "Guardar looks", "level": "edit",
            "description": "Escribe entero el archivo de una capa de la biblioteca de luces (suite, app o perfil). Se deshace escribiendo el anterior, que da lights_library.",
            "input_schema": {"type": "object", "properties": {"layer": {"enum": ["suite", "app", "profile"]}, "app": app, "profile_id": profile, "document": {"type": "object"}}, "required": ["layer", "document"], "additionalProperties": false}}),
        json!({"name": "lights_group_set", "title": "Guardar un grupo de luces", "level": "edit",
            "description": "Crea un grupo de la suite (suite:group:<nombre>) con su título y sus aparatos, de cualquier marca, o reemplaza el que tiene ese id, en su lugar. Se deshace con lights_group_delete o volviendo a guardar el anterior.",
            "input_schema": {"type": "object", "properties": {"group": {"type": "object", "properties": {"id": {"type": "string", "pattern": "^suite:group:[a-z0-9][a-z0-9-]{0,47}$"}, "title": {"type": "string"}, "members": {"type": "array", "items": {"type": "string"}}}, "required": ["id", "title", "members"], "additionalProperties": false}}, "required": ["group"], "additionalProperties": false}}),
        json!({"name": "lights_group_delete", "title": "Borrar un grupo de luces", "level": "edit",
            "description": "Borra un grupo de la suite que ningún look usa; si alguno lo usa, responde in_use con sus nombres.",
            "input_schema": {"type": "object", "properties": {"group": {"type": "string"}}, "required": ["group"], "additionalProperties": false}}),
        json!({"name": "lights_groups_order", "title": "Ordenar los grupos de luces", "level": "edit",
            "description": "Pone los grupos de la suite en el orden dado: cada uno una vez.",
            "input_schema": {"type": "object", "properties": {"order": {"type": "array", "items": {"type": "string"}}}, "required": ["order"], "additionalProperties": false}}),
        json!({"name": "lights_pair", "title": "Emparejar un puente Hue", "level": "act",
            "description": "Empareja un puente Hue encontrado en la red. La persona tiene que pulsar el botón del puente antes; si no, responde link_button y se puede reintentar.",
            "input_schema": {"type": "object", "properties": {"bridge": {"type": "string", "pattern": "^hue:bridge:[A-Za-z0-9._-]{1,64}$"}}, "required": ["bridge"], "additionalProperties": false}}),
    ]
}

/// Whether a method or tool name is one of the lights'.
pub fn owns(method: &str) -> bool {
    METHODS.iter().any(|(m, _)| *m == method)
}

/// The method names, for `engine_info`.
pub fn method_names() -> impl Iterator<Item = &'static str> {
    METHODS.iter().map(|(m, _)| *m)
}

#[cfg(test)]
mod search_tests {
    use super::*;

    #[test]
    fn a_refused_search_is_retried_soon_and_backs_off() {
        let secs: Vec<u64> = (0..8).map(|n| next_search(n).as_secs()).collect();
        assert_eq!(secs, [900, 30, 60, 120, 240, 480, 900, 900]);
        assert_eq!(next_search(u32::MAX), DISCOVER_EVERY);
    }
}
