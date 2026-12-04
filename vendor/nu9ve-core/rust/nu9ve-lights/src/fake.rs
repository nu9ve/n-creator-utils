//! A protocol in memory, for tests and QA (§9). Devices with capabilities and states, scenes, latency,
//! failures, and changes "by hand" that it reports as updates, like an app of the brand would.
//!
//! The agent uses it in QA with `NU9VE_QA_LIGHTS=<file>.json` (the format of [`World::from_json`]). Then
//! `<file>.json.sent.ndjson` gets one line per command it received, and lines appended to
//! `<file>.json.hand.ndjson` (`{"fixture": …, "state": {…}}`) are changes by hand.

use crate::protocol::{
    Bridge, BridgeState, Capability, Change, Error, Fixture, Group, Notify, Protocol, Scene,
    Snapshot, Target, Update,
};
use crate::state::State;
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;
use std::io::Write;
use std::path::PathBuf;
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

#[derive(Default)]
pub struct World {
    pub name: String,
    pub bridges: Vec<Bridge>,
    pub fixtures: Vec<Fixture>,
    pub groups: Vec<Group>,
    pub scenes: Vec<(Scene, BTreeMap<String, State>)>,
    pub latency: Duration,
    /// The next this many calls to `apply` or `recall` fail with `unreachable`.
    pub failures: u32,
    /// Every command received: `(target id or "scene:<id>", state, transition_ms)`.
    pub sent: Vec<(String, State, u32)>,
    pending: Vec<Update>,
    notify: Option<Notify>,
}

impl World {
    /// `{"name", "latency_ms", "bridges": [{id, model, name, state}], "fixtures": [{id, name, model,
    /// capabilities, room, bridge, reachable, state}], "groups": [{id, name, members, native}],
    /// "scenes": [{id, name, group, states: {fixture: state}}]}`.
    pub fn from_json(v: &Value) -> Result<World, String> {
        let name = v["name"].as_str().unwrap_or("fake").to_owned();
        let text = |x: &Value| x.as_str().map(str::to_owned);
        let mut world = World {
            name: name.clone(),
            latency: Duration::from_millis(v["latency_ms"].as_u64().unwrap_or(0)),
            ..World::default()
        };
        for b in v["bridges"].as_array().into_iter().flatten() {
            let state = match b["state"].as_str() {
                Some("needs_pairing") => BridgeState::NeedsPairing,
                Some("unreachable") => BridgeState::Unreachable,
                _ => BridgeState::Paired,
            };
            world.bridges.push(Bridge {
                id: text(&b["id"]).ok_or("bridge without id")?,
                brand: name.clone(),
                model: text(&b["model"]),
                name: text(&b["name"]),
                firmware: text(&b["firmware"]),
                state,
            });
        }
        for f in v["fixtures"].as_array().into_iter().flatten() {
            let id = text(&f["id"]).ok_or("fixture without id")?;
            if crate::id::kind(&id) != Some(crate::id::Kind::Fixture) {
                return Err(format!("{id} is not a fixture id"));
            }
            let capabilities = f["capabilities"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(|c| c.as_str().and_then(Capability::parse))
                .collect();
            world.fixtures.push(Fixture {
                id,
                brand: name.clone(),
                model: text(&f["model"]),
                firmware: text(&f["firmware"]),
                name: text(&f["name"]).unwrap_or_default(),
                capabilities,
                room: text(&f["room"]),
                bridge: text(&f["bridge"]),
                reachable: f["reachable"].as_bool().unwrap_or(true),
                state: State::read(&f["state"]),
                extra: Map::new(),
                read_only: f["read_only"].as_object().map(|r| {
                    let code = match r.get("code").and_then(Value::as_str) {
                        Some("needs_klap") => "needs_klap",
                        _ => "unsupported",
                    };
                    Error::new(code, r.get("message").and_then(Value::as_str).unwrap_or(""))
                }),
            });
        }
        for g in v["groups"].as_array().into_iter().flatten() {
            world.groups.push(Group {
                id: text(&g["id"]).ok_or("group without id")?,
                name: text(&g["name"]).unwrap_or_default(),
                members: g["members"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(&text)
                    .collect(),
                native: g["native"].as_bool().unwrap_or(false),
            });
        }
        for s in v["scenes"].as_array().into_iter().flatten() {
            let states = s["states"]
                .as_object()
                .into_iter()
                .flatten()
                .map(|(k, v)| (k.clone(), State::read(v)))
                .collect();
            world.scenes.push((
                Scene {
                    id: text(&s["id"]).ok_or("scene without id")?,
                    name: text(&s["name"]).unwrap_or_default(),
                    group: text(&s["group"]),
                    active: false,
                },
                states,
            ));
        }
        Ok(world)
    }

    fn set(&mut self, fixture: &str, state: &State) {
        if let Some(f) = self.fixtures.iter_mut().find(|f| f.id == fixture) {
            let only = state.only(&f.capabilities);
            f.state = f.state.merge(&only);
        }
    }

    /// A change by hand: the device shows it and reports it as an update.
    pub fn by_hand(&mut self, fixture: &str, state: &State) {
        self.set(fixture, state);
        self.pending.push(Update::State {
            fixture: fixture.to_owned(),
            state: state.clone(),
            reachable: None,
        });
    }

    /// A device goes away or comes back.
    pub fn reachable(&mut self, fixture: &str, reachable: bool) {
        if let Some(f) = self.fixtures.iter_mut().find(|f| f.id == fixture) {
            f.reachable = reachable;
        }
        self.pending.push(Update::State {
            fixture: fixture.to_owned(),
            state: State::default(),
            reachable: Some(reachable),
        });
    }
}

/// The shared world: the test keeps one handle and gives the protocol another.
#[derive(Clone, Default)]
pub struct Handle(Arc<(Mutex<World>, Condvar)>);

impl Handle {
    pub fn new(world: World) -> Self {
        Handle(Arc::new((Mutex::new(world), Condvar::new())))
    }

    pub fn with<R>(&self, f: impl FnOnce(&mut World) -> R) -> R {
        let mut w = self.0.0.lock().unwrap_or_else(|e| e.into_inner());
        let out = f(&mut w);
        let notify = (!w.pending.is_empty()).then(|| w.notify.clone()).flatten();
        drop(w);
        self.0.1.notify_all();
        if let Some(n) = notify {
            n();
        }
        out
    }
}

pub struct FakeProtocol {
    name: String,
    world: Handle,
    /// QA files: commands out, changes by hand in.
    files: Option<(PathBuf, PathBuf, usize)>,
    /// With QA files, when to read the file of changes by hand again.
    next_poll: Option<Instant>,
}

impl FakeProtocol {
    pub fn new(world: Handle) -> Self {
        let name = world.with(|w| w.name.clone());
        Self {
            name,
            world,
            files: None,
            next_poll: None,
        }
    }

    /// The QA protocol of `NU9VE_QA_LIGHTS`.
    pub fn from_file(path: &std::path::Path) -> Result<Self, String> {
        let bytes = std::fs::read(path).map_err(|e| format!("{}: {e}", path.display()))?;
        let v: Value = serde_json::from_slice(&bytes).map_err(|e| e.to_string())?;
        let mut sent = path.as_os_str().to_owned();
        sent.push(".sent.ndjson");
        let mut hand = path.as_os_str().to_owned();
        hand.push(".hand.ndjson");
        let world = World::from_json(&v)?;
        Ok(Self {
            name: world.name.clone(),
            world: Handle::new(world),
            files: Some((PathBuf::from(sent), PathBuf::from(hand), 0)),
            next_poll: Some(Instant::now()),
        })
    }

    pub fn handle(&self) -> Handle {
        self.world.clone()
    }

    fn record(&self, target: &str, state: &State, ms: u32) {
        if let Some((sent, _, _)) = &self.files {
            let line = json!({"target": target, "state": state.to_json(), "transition_ms": ms});
            if let Ok(mut f) = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(sent)
            {
                // One write, so a reader never sees half a line.
                let _ = f.write_all(format!("{line}\n").as_bytes());
            }
        }
    }

    fn read_hand(&mut self) {
        let Some((_, hand, seen)) = &mut self.files else {
            return;
        };
        let Ok(text) = std::fs::read_to_string(&*hand) else {
            return;
        };
        // Only whole lines: one being written now is read the next time.
        let whole = text.rfind('\n').map_or("", |end| &text[..=end]);
        let lines: Vec<&str> = whole.lines().collect();
        let new: Vec<Value> = lines[(*seen).min(lines.len())..]
            .iter()
            .filter_map(|l| serde_json::from_str(l).ok())
            .collect();
        *seen = lines.len();
        self.world.with(|w| {
            for v in new {
                if let Some(f) = v["fixture"].as_str() {
                    w.by_hand(f, &State::read(&v["state"]));
                }
            }
        });
    }

    fn fail(&self) -> Result<(), Error> {
        let (latency, failing) = self.world.with(|w| {
            let failing = w.failures > 0;
            w.failures = w.failures.saturating_sub(1);
            (w.latency, failing)
        });
        std::thread::sleep(latency);
        if failing {
            return Err(Error::unreachable("El aparato de prueba no contesta."));
        }
        Ok(())
    }
}

impl Protocol for FakeProtocol {
    fn name(&self) -> &str {
        &self.name
    }

    fn snapshot(&mut self) -> Result<Snapshot, Error> {
        self.world.with(|w| {
            Ok(Snapshot {
                bridges: w.bridges.clone(),
                fixtures: w.fixtures.clone(),
                groups: w.groups.clone(),
                scenes: w.scenes.iter().map(|(s, _)| s.clone()).collect(),
            })
        })
    }

    fn apply(&mut self, change: &Change) -> Result<(), Error> {
        self.fail()?;
        self.world.with(|w| {
            let members: Vec<String> = match &change.target {
                Target::Fixture(id) => vec![id.clone()],
                Target::Group(id) => w
                    .groups
                    .iter()
                    .find(|g| &g.id == id)
                    .map(|g| g.members.clone())
                    .ok_or_else(|| Error::new("not_found", "No hay ese grupo."))?,
            };
            if let Some(e) = members.iter().find_map(|m| {
                w.fixtures
                    .iter()
                    .find(|f| &f.id == m)
                    .and_then(|f| f.read_only.clone())
            }) {
                return Err(e);
            }
            if let Some(m) = members
                .iter()
                .find(|m| !w.fixtures.iter().any(|f| &f.id == *m && f.reachable))
            {
                return Err(Error::unreachable(format!("{m} no está al alcance.")));
            }
            w.sent.push((
                change.target.id().to_owned(),
                change.state.clone(),
                change.transition_ms,
            ));
            for m in members {
                w.set(&m, &change.state);
            }
            Ok(())
        })?;
        self.record(change.target.id(), &change.state, change.transition_ms);
        Ok(())
    }

    /// What the devices of `target` show now, read back like a protocol without events would.
    fn confirm(&mut self, target: &Target) -> Result<Vec<Update>, Error> {
        self.world.with(|w| {
            let members: Vec<String> = match target {
                Target::Fixture(id) => vec![id.clone()],
                Target::Group(id) => w
                    .groups
                    .iter()
                    .find(|g| &g.id == id)
                    .map(|g| g.members.clone())
                    .unwrap_or_default(),
            };
            Ok(members
                .iter()
                .filter_map(|m| w.fixtures.iter().find(|f| &f.id == m))
                .map(|f| Update::State {
                    fixture: f.id.clone(),
                    state: f.state.clone(),
                    reachable: Some(f.reachable),
                })
                .collect())
        })
    }

    fn recall(&mut self, scene: &str, transition_ms: u32) -> Result<(), Error> {
        self.fail()?;
        self.record(&format!("scene:{scene}"), &State::default(), transition_ms);
        self.world.with(|w| {
            let states = w
                .scenes
                .iter()
                .find(|(s, _)| s.id == scene)
                .map(|(_, states)| states.clone())
                .ok_or_else(|| Error::new("not_found", "No hay esa escena."))?;
            w.sent
                .push((format!("scene:{scene}"), State::default(), transition_ms));
            for (s, _) in &mut w.scenes {
                s.active = s.id == scene;
            }
            for (fixture, state) in states {
                w.set(&fixture, &state);
                w.pending.push(Update::State {
                    fixture,
                    state,
                    reachable: None,
                });
            }
            Ok(())
        })
    }

    fn notify(&mut self, notify: Notify) {
        self.world.with(|w| w.notify = Some(notify));
    }

    /// With QA files, the file of changes by hand is read every 50 ms.
    fn poll_at(&self) -> Option<Instant> {
        self.next_poll
    }

    fn updates(&mut self, wait: Duration) -> Result<Vec<Update>, Error> {
        let deadline = Instant::now() + wait;
        loop {
            self.read_hand();
            if self.next_poll.is_some() {
                self.next_poll = Some(Instant::now() + Duration::from_millis(50));
            }
            let (lock, cvar) = &*self.world.0;
            let mut w = lock.lock().unwrap_or_else(|e| e.into_inner());
            if !w.pending.is_empty() {
                return Ok(std::mem::take(&mut w.pending));
            }
            let left = deadline.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return Ok(Vec::new());
            }
            // With QA files, look at them again at least every 50 ms.
            let step = if self.files.is_some() {
                left.min(Duration::from_millis(50))
            } else {
                left
            };
            let _ = cvar.wait_timeout(w, step);
        }
    }
}
