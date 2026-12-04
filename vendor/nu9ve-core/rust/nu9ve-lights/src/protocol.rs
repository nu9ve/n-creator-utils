//! What a protocol reports (§2) and the trait every protocol crate implements. The domain knows no
//! protocol: the agent holds one `Box<dyn Protocol>` per bridge (or per family of devices) and drives it.

use crate::state::State;
use serde_json::{Value, json};
use std::fmt;
use std::sync::Arc;
use std::time::{Duration, Instant};

/// What a protocol calls when it has updates waiting, so its owner calls [`Protocol::updates`] then and
/// nothing has to poll. It must be cheap and must not block.
pub type Notify = Arc<dyn Fn() + Send + Sync>;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Capability {
    On,
    Brightness,
    Color,
    Temperature,
    Gradient,
    Switch,
}

impl Capability {
    pub const ALL: [Capability; 6] = [
        Capability::On,
        Capability::Brightness,
        Capability::Color,
        Capability::Temperature,
        Capability::Gradient,
        Capability::Switch,
    ];

    pub fn as_str(self) -> &'static str {
        match self {
            Capability::On => "on",
            Capability::Brightness => "brightness",
            Capability::Color => "color",
            Capability::Temperature => "temperature",
            Capability::Gradient => "gradient",
            Capability::Switch => "switch",
        }
    }

    pub fn parse(text: &str) -> Option<Capability> {
        Capability::ALL.into_iter().find(|c| c.as_str() == text)
    }
}

/// §2: a bridge (or a device that is its own bridge) and whether the agent can talk to it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BridgeState {
    Paired,
    NeedsPairing,
    Unreachable,
}

impl BridgeState {
    pub fn as_str(self) -> &'static str {
        match self {
            BridgeState::Paired => "paired",
            BridgeState::NeedsPairing => "needs_pairing",
            BridgeState::Unreachable => "unreachable",
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Bridge {
    /// `<protocol>:bridge:<native>`.
    pub id: String,
    pub brand: String,
    pub model: Option<String>,
    pub name: Option<String>,
    pub firmware: Option<String>,
    pub state: BridgeState,
}

impl Bridge {
    pub fn to_json(&self) -> Value {
        json!({"id": self.id, "brand": self.brand, "model": self.model, "name": self.name,
            "firmware": self.firmware, "state": self.state.as_str()})
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Fixture {
    /// `<protocol>:<native>`: stable, never an address.
    pub id: String,
    pub brand: String,
    pub model: Option<String>,
    pub firmware: Option<String>,
    pub name: String,
    pub capabilities: Vec<Capability>,
    /// The room it is in, as a group id, if the protocol says.
    pub room: Option<String>,
    pub bridge: Option<String>,
    pub reachable: bool,
    /// What it shows now, as last read.
    pub state: State,
    /// Protocol details that are not the suite's (for example `needs_klap` on a Kasa device).
    pub extra: serde_json::Map<String, Value>,
    /// Why the agent cannot write it now (a Kasa that needs KLAP), or `None` when it can. A request for
    /// it is `skipped` with this reason, and nothing about it is sent or expected (§8).
    pub read_only: Option<Error>,
}

impl Fixture {
    pub fn to_json(&self) -> Value {
        let mut v = json!({"id": self.id, "brand": self.brand, "model": self.model,
            "firmware": self.firmware, "name": self.name,
            "capabilities": self.capabilities.iter().map(|c| c.as_str()).collect::<Vec<_>>(),
            "room": self.room, "bridge": self.bridge, "reachable": self.reachable,
            "state": self.state.to_json(), "preview": crate::state::preview(&self.state),
            "writable": self.read_only.is_none()});
        if let Some(e) = &self.read_only {
            v["read_only"] = json!({"code": e.code, "message": e.message});
        }
        for (k, x) in &self.extra {
            v[k] = x.clone();
        }
        v
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Group {
    /// `<protocol>:room:<native>`, `<protocol>:zone:<native>` or `suite:group:<native>`.
    pub id: String,
    pub name: String,
    pub members: Vec<String>,
    /// Whether the protocol can set the whole group in one command (Hue's grouped light).
    pub native: bool,
}

impl Group {
    pub fn to_json(&self) -> Value {
        json!({"id": self.id, "name": self.name, "members": self.members})
    }
}

/// A scene the protocol keeps itself (Hue's), recalled by id.
#[derive(Clone, Debug, PartialEq)]
pub struct Scene {
    /// `<protocol>:scene:<native>`.
    pub id: String,
    pub name: String,
    /// The group it is for.
    pub group: Option<String>,
    pub active: bool,
}

impl Scene {
    pub fn to_json(&self) -> Value {
        json!({"id": self.id, "name": self.name, "group": self.group, "active": self.active})
    }
}

/// Everything a protocol knows right now.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Snapshot {
    pub bridges: Vec<Bridge>,
    pub fixtures: Vec<Fixture>,
    pub groups: Vec<Group>,
    pub scenes: Vec<Scene>,
}

/// A change the devices reported by themselves (an app of the brand, a switch, a light that came back).
#[derive(Clone, Debug, PartialEq)]
pub enum Update {
    /// Only the fields that changed; `reachable` when it did.
    State {
        fixture: String,
        state: State,
        reachable: Option<bool>,
    },
    Bridge {
        bridge: String,
        state: BridgeState,
    },
    /// Something was added, removed or renamed: read the snapshot again.
    Inventory,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum Target {
    Fixture(String),
    /// A group the protocol sets in one command ([`Group::native`]).
    Group(String),
}

impl Target {
    pub fn id(&self) -> &str {
        match self {
            Target::Fixture(id) | Target::Group(id) => id,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Change {
    pub target: Target,
    pub state: State,
    pub transition_ms: u32,
}

/// §8: the errors of the contract. `code` is one of its codes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Error {
    pub code: &'static str,
    pub message: String,
}

impl Error {
    pub fn new(code: &'static str, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    pub fn unreachable(message: impl Into<String>) -> Self {
        Self::new("unreachable", message)
    }

    pub fn unsupported(message: impl Into<String>) -> Self {
        Self::new("unsupported", message)
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for Error {}

/// One bridge, or one family of devices that are their own bridge. Every call may block on the network
/// for at most a few seconds; the agent calls them from the protocol's own thread, never from a request.
pub trait Protocol: Send {
    /// `hue`, `kasa`…: the first part of every id it reports.
    fn name(&self) -> &str;

    /// Everything it knows now. Reads the devices.
    fn snapshot(&mut self) -> Result<Snapshot, Error>;

    /// Sends one change. On success the devices are expected to show `change.state` merged in, but the
    /// agent publishes it as their state only once [`Protocol::confirm`] or an update says so.
    fn apply(&mut self, change: &Change) -> Result<(), Error>;

    /// Reads back what `target` shows after a change was applied, as updates with the whole state of
    /// each fixture it touched. The agent takes them as the truth and drops what it expected. Empty when
    /// the protocol confirms by itself, with its events (Hue's stream).
    fn confirm(&mut self, target: &Target) -> Result<Vec<Update>, Error> {
        let _ = target;
        Ok(Vec::new())
    }

    /// Recalls one of its own scenes.
    fn recall(&mut self, scene: &str, transition_ms: u32) -> Result<(), Error> {
        let _ = (scene, transition_ms);
        Err(Error::unsupported(
            "Este protocolo no tiene escenas propias.",
        ))
    }

    /// Waits up to `wait` for changes the devices report by themselves. Empty when none came. A protocol
    /// without events (one that must be polled) reads its devices when [`Protocol::poll_at`] is due.
    fn updates(&mut self, wait: Duration) -> Result<Vec<Update>, Error>;

    /// Gives the protocol what to call when updates come by themselves (an event stream). A protocol
    /// without events ignores it and says when to read it with [`Protocol::poll_at`].
    fn notify(&mut self, notify: Notify) {
        let _ = notify;
    }

    /// When its owner should call `updates` even without a notification: a protocol that is polled.
    fn poll_at(&self) -> Option<Instant> {
        None
    }

    /// §7: the least time between two commands to `target`.
    fn interval(&self, target: &Target) -> Duration {
        match target {
            Target::Fixture(_) => Duration::from_millis(100),
            Target::Group(_) => Duration::from_millis(1000),
        }
    }
}
