//! The protocol of §4 without sockets: the app's catalog, states and effects, what goes to the agent
//! and what the agent's messages mean. [`Client`](crate::Client) drives it; an app with its own event
//! loop can drive it too.

use crate::{CONTRACT, OBJECT_ARGUMENTS};
use nu9ve_midi::effect::EffectKind;
use nu9ve_midi::{ActionState, Argument, Color, Light, Rgb};
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Trigger,
    Continuous,
}

impl Kind {
    fn name(self) -> &'static str {
        match self {
            Kind::Trigger => "trigger",
            Kind::Continuous => "continuous",
        }
    }
}

/// One argument an action offers (`preset.select` and each preset), shown by configurators.
#[derive(Clone, Debug, PartialEq)]
pub struct Choice {
    pub value: Argument,
    pub title: String,
}

/// An action of the app's catalog (§4, interaction §1).
#[derive(Clone, Debug, PartialEq)]
pub struct Item {
    pub id: String,
    pub title: String,
    pub group: String,
    pub kind: Kind,
    pub color: Option<Color>,
    /// A trigger that sends `value` 1 on press and 0 on release (agent 0.5.2 and later).
    pub momentary: bool,
    pub arguments: Vec<Choice>,
}

impl Item {
    pub fn trigger(id: &str, title: &str, group: &str) -> Self {
        Self {
            id: id.to_owned(),
            title: title.to_owned(),
            group: group.to_owned(),
            kind: Kind::Trigger,
            color: None,
            momentary: false,
            arguments: Vec::new(),
        }
    }

    pub fn continuous(id: &str, title: &str, group: &str) -> Self {
        Self {
            kind: Kind::Continuous,
            ..Self::trigger(id, title, group)
        }
    }

    pub fn color(mut self, color: Color) -> Self {
        self.color = Some(color);
        self
    }

    pub fn momentary(mut self) -> Self {
        self.momentary = true;
        self
    }

    pub fn argument(mut self, value: impl Into<Argument>, title: &str) -> Self {
        self.arguments.push(Choice {
            value: value.into(),
            title: title.to_owned(),
        });
        self
    }

    fn json(&self) -> Value {
        let mut out =
            json!({"id":self.id,"title":self.title,"group":self.group,"kind":self.kind.name()});
        if self.momentary {
            out["momentary"] = json!(true);
        }
        if let Some(color) = self.color {
            out["color"] = json!(color.name());
        }
        if !self.arguments.is_empty() {
            out["arguments"] = self
                .arguments
                .iter()
                .map(|c| json!({"value":argument_json(&c.value),"title":c.title}))
                .collect();
        }
        out
    }
}

/// The state of one action, by argument, with the light the app asks for, if any (§3).
#[derive(Clone, Debug, PartialEq)]
pub struct State {
    pub action: String,
    pub argument: Option<Argument>,
    pub state: ActionState,
    pub light: Option<Light>,
}

impl State {
    pub fn new(action: &str, state: ActionState) -> Self {
        Self {
            action: action.to_owned(),
            argument: None,
            state,
            light: None,
        }
    }

    pub fn argument(mut self, argument: impl Into<Argument>) -> Self {
        self.argument = Some(argument.into());
        self
    }

    pub fn light(mut self, light: Light) -> Self {
        self.light = Some(light);
        self
    }

    fn key(&self) -> String {
        format!(
            "{}\u{0}{}",
            self.action,
            argument_key(self.argument.as_ref())
        )
    }

    fn has_object(&self) -> bool {
        matches!(self.argument, Some(Argument::Object(_)))
    }

    fn json(&self) -> Value {
        let mut out = json!({"action":self.action,"state":state_name(self.state)});
        if let Some(argument) = &self.argument {
            out["argument"] = argument_json(argument);
        }
        if let Some(light) = &self.light {
            let mut asked = json!({"color":light.color.map(Color::name),"dim":light.dim,
                "motion":serde_json::to_value(light.motion).unwrap_or(Value::Null)});
            // §4: `rgb` refines `color`; an agent that does not know it shows `color`.
            if let Some(rgb) = light.rgb {
                asked["rgb"] = json!(rgb.hex());
            }
            out["light"] = asked;
        }
        out
    }
}

/// One key per argument, the same for an object whatever the order of its keys: none, a text, or the
/// canonical JSON of an object (nu9ve-json-v1). A text never collides with an object.
pub fn argument_key(argument: Option<&Argument>) -> String {
    match argument {
        None => String::new(),
        Some(Argument::Text(t)) => format!("t:{t}"),
        Some(Argument::Object(o)) => {
            let bytes = nu9ve_json::canonical(&Value::Object(o.clone()));
            format!("o:{}", String::from_utf8_lossy(&bytes))
        }
    }
}

fn argument_json(argument: &Argument) -> Value {
    match argument {
        Argument::Text(t) => json!(t),
        Argument::Object(o) => Value::Object(o.clone()),
    }
}

fn state_name(state: ActionState) -> &'static str {
    match state {
        ActionState::Off => "off",
        ActionState::Available => "available",
        ActionState::Active => "active",
        ActionState::Warning => "warning",
    }
}

/// Where an effect draws (§4.1).
#[derive(Clone, Debug, PartialEq)]
pub enum Region {
    /// The half by columns and rows of the anchor's grid that holds the anchor.
    Quadrant,
    /// The controls one or two cells from the anchor.
    Ring,
    All,
    Controls(Vec<String>),
}

/// An effect the agent draws (§4.1): declared once, changed only when its meaning changes.
#[derive(Clone, Debug, PartialEq)]
pub struct Effect {
    pub id: String,
    pub kind: EffectKind,
    pub anchor: Option<String>,
    pub region: Region,
    pub color: Color,
    pub rgb: Option<Rgb>,
    pub energy: Option<f64>,
    pub level: Option<f64>,
    pub once: bool,
}

impl Effect {
    pub fn new(id: &str, kind: EffectKind) -> Self {
        Self {
            id: id.to_owned(),
            kind,
            anchor: None,
            region: Region::All,
            color: Color::White,
            rgb: None,
            energy: None,
            level: None,
            once: false,
        }
    }

    fn json(&self) -> Value {
        let mut out =
            json!({"type":"effect","id":self.id,"kind":self.kind.name(),"color":self.color.name()});
        out["region"] = match &self.region {
            Region::Quadrant => json!("quadrant"),
            Region::Ring => json!("ring"),
            Region::All => json!("all"),
            Region::Controls(ids) => json!(ids),
        };
        if let Some(anchor) = &self.anchor {
            out["anchor"] = json!(anchor);
        }
        if let Some(rgb) = self.rgb {
            out["rgb"] = json!(rgb.hex());
        }
        if let Some(energy) = self.energy {
            out["energy"] = json!(energy.clamp(0.0, 1.0));
        }
        if let Some(level) = self.level {
            out["level"] = json!(level.clamp(0.0, 1.0));
        }
        if self.once {
            out["once"] = json!(true);
        }
        out
    }
}

/// A device the agent has open (§4).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Device {
    pub device: String,
    pub profile: Option<String>,
    pub port: String,
    /// §4.2: false while the agent knows the device left the mode its profile assumes.
    pub mode_ok: bool,
}

/// An action from the controller, to run as if it came from the app's menu (§4).
#[derive(Clone, Debug, PartialEq)]
pub struct Action {
    pub action: String,
    /// A text, or an object when both sides named [`OBJECT_ARGUMENTS`](crate::OBJECT_ARGUMENTS).
    pub argument: Option<Argument>,
    pub value: Option<f64>,
    pub delta: Option<i64>,
    pub device: String,
    pub control: String,
    /// `page` or `zone` (§5).
    pub via: String,
    pub host_ns: u64,
}

/// What a message from the agent means to the app.
#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    Welcome {
        agent: String,
        devices: Vec<Device>,
    },
    Devices(Vec<Device>),
    /// This app gained or lost the page of a device; `pinned` with the page control (§5).
    Page {
        device: String,
        page: bool,
        pinned: bool,
    },
    Action(Action),
    /// A `once` effect ended; it is no longer in [`Session::effects`].
    EffectDone(String),
    /// The agent does not know this effect's kind; it stays, for a newer agent.
    EffectUnknown(String),
    /// §7: the agent lets go of the device (it updates or quits). The connection closes next.
    Released,
}

/// The app's side of one agent, across connections.
#[derive(Clone, Debug)]
pub struct Session {
    app: String,
    profile_id: Option<String>,
    pid: u32,
    process_start_us: u64,
    catalog: Vec<Item>,
    states: BTreeMap<String, State>,
    effects: Vec<Effect>,
    connected: bool,
    agent: Option<String>,
    devices: Vec<Device>,
    pages: BTreeMap<String, bool>,
    effect_kinds: BTreeSet<EffectKind>,
    fps: Option<u32>,
    features: BTreeSet<String>,
    hidden: bool,
}

impl Session {
    /// `app` is the registry's name (registry §2); `profile_id` the person's profile it runs with.
    pub fn new(app: &str, profile_id: Option<&str>, catalog: Vec<Item>) -> Self {
        let pid = std::process::id();
        Self {
            app: app.to_owned(),
            profile_id: profile_id.map(str::to_owned),
            pid,
            process_start_us: nu9ve_ipc::process(pid).map_or(0, |p| p.start_us),
            catalog,
            states: BTreeMap::new(),
            effects: Vec::new(),
            connected: false,
            agent: None,
            devices: Vec::new(),
            pages: BTreeMap::new(),
            effect_kinds: BTreeSet::new(),
            fps: None,
            features: BTreeSet::new(),
            hidden: false,
        }
    }

    pub fn app(&self) -> &str {
        &self.app
    }
    pub fn catalog(&self) -> &[Item] {
        &self.catalog
    }
    pub fn is_connected(&self) -> bool {
        self.connected
    }
    /// The agent's version from its `welcome`.
    pub fn agent(&self) -> Option<&str> {
        self.agent.as_deref()
    }
    pub fn devices(&self) -> &[Device] {
        &self.devices
    }
    /// The devices whose page this app has, with whether it is pinned.
    pub fn pages(&self) -> &BTreeMap<String, bool> {
        &self.pages
    }
    /// The effects the app has on, in the order it asked for them.
    pub fn effects(&self) -> &[Effect] {
        &self.effects
    }
    /// The effects this agent draws (`effects` of its `welcome`). Empty before 0.5.0.
    pub fn effect_kinds(&self) -> &BTreeSet<EffectKind> {
        &self.effect_kinds
    }
    pub fn fps(&self) -> Option<u32> {
        self.fps
    }
    /// Whether this agent routes object arguments (§4, [`OBJECT_ARGUMENTS`]).
    pub fn object_arguments(&self) -> bool {
        self.features.contains(OBJECT_ARGUMENTS)
    }

    fn sendable(&self, state: &State) -> bool {
        !state.has_object() || self.object_arguments()
    }

    /// The first message of a new connection. A state with an object argument waits for a `welcome`
    /// that names [`OBJECT_ARGUMENTS`]: an agent without it would read it as the state without argument.
    pub fn hello(&mut self) -> Value {
        self.lost();
        self.connected = true;
        let states: Vec<Value> = self
            .states
            .values()
            .filter(|s| !s.has_object())
            .map(State::json)
            .collect();
        let mut hello = json!({"type":"hello","contract":CONTRACT,"app":self.app,"pid":self.pid,
            "process_start_us":self.process_start_us,"profile_id":self.profile_id,
            "features":[OBJECT_ARGUMENTS],
            "catalog":self.catalog.iter().map(Item::json).collect::<Vec<_>>(),"states":states});
        // An app that starts hidden (opened by the suite page for an action, §12.3) never takes the page.
        if self.hidden {
            hello["hidden"] = json!(true);
        }
        hello
    }

    /// The connection ended: what the agent said is forgotten, and a `once` effect that did not end is
    /// not replayed on the next one.
    pub fn lost(&mut self) {
        self.connected = false;
        self.agent = None;
        self.devices.clear();
        self.pages.clear();
        self.effect_kinds.clear();
        self.fps = None;
        self.features.clear();
        self.effects.retain(|e| !e.once);
    }

    /// The app's states now. Only those that changed are sent, and only while connected.
    pub fn update(&mut self, next: impl IntoIterator<Item = State>) -> Option<Value> {
        let mut changed = Vec::new();
        for s in next {
            let key = s.key();
            if self.states.get(&key) != Some(&s) {
                if self.sendable(&s) {
                    changed.push(s.json());
                }
                self.states.insert(key, s);
            }
        }
        (self.connected && !changed.is_empty()).then(|| json!({"type":"states","states":changed}))
    }

    /// The whole catalog again, for example when presets change.
    pub fn set_catalog(&mut self, items: Vec<Item>) -> Option<Value> {
        if items == self.catalog {
            return None;
        }
        self.catalog = items;
        self.connected.then(|| {
            json!({"type":"catalog","catalog":self.catalog.iter().map(Item::json).collect::<Vec<_>>()})
        })
    }

    /// Puts an effect on, or replaces the one with its id. Kept either way and sent again on every new
    /// connection; sent only to an agent that draws its kind.
    pub fn effect(&mut self, effect: Effect) -> Option<Value> {
        match self.effects.iter_mut().find(|e| e.id == effect.id) {
            Some(e) if *e == effect => return None,
            Some(e) => *e = effect.clone(),
            None => self.effects.push(effect.clone()),
        }
        (self.connected && self.effect_kinds.contains(&effect.kind)).then(|| effect.json())
    }

    pub fn stop_effect(&mut self, id: &str) -> Option<Value> {
        let i = self.effects.iter().position(|e| e.id == id)?;
        let gone = self.effects.remove(i);
        (self.connected && self.effect_kinds.contains(&gone.kind))
            .then(|| json!({"type":"effect_stop","id":id}))
    }

    pub fn stop_all_effects(&mut self) -> Vec<Value> {
        let ids: Vec<String> = self.effects.iter().map(|e| e.id.clone()).collect();
        ids.iter().filter_map(|id| self.stop_effect(id)).collect()
    }

    /// §7.1: whether the app has no window open, as it last said with [`Session::set_hidden`].
    pub fn hidden(&self) -> bool {
        self.hidden
    }

    /// §7.1: the app closed its last window (`true`) and stays in the menu bar or the tray, or opened one
    /// (`false`). While hidden the agent gives its page to another app or to the suite page; the app keeps
    /// its zones and the suite page's actions. The message to send now, if connected and it changed; it is
    /// said again in the next `hello`. An agent before 0.9.0 ignores it. Coming to the front ends it in the
    /// agent: call `set_hidden(false)` when a window opens, before [`Session::focus`].
    pub fn set_hidden(&mut self, hidden: bool) -> Option<Value> {
        if hidden == self.hidden {
            return None;
        }
        self.hidden = hidden;
        self.connected
            .then(|| json!({"type":"hidden","hidden":hidden}))
    }

    /// The app came to the front: the page follows it (§5).
    pub fn focus(&self) -> Option<Value> {
        self.connected
            .then(|| json!({"type":"focus","active":true}))
    }

    /// §7.1, leaving: every action of the catalog and every state the app sent goes `off` with no light
    /// of its own, and every effect stops. Then, after [`LEAVE_DELAY`](crate::LEAVE_DELAY), [`bye`].
    pub fn leave(&mut self) -> Vec<Value> {
        let mut off: BTreeMap<String, State> = BTreeMap::new();
        for item in &self.catalog {
            if item.arguments.is_empty() {
                let s = State::new(&item.id, ActionState::Off);
                off.insert(s.key(), s);
            }
            for choice in &item.arguments {
                let s = State::new(&item.id, ActionState::Off).argument(choice.value.clone());
                off.insert(s.key(), s);
            }
        }
        for s in self.states.values() {
            let mut o = State::new(&s.action, ActionState::Off);
            o.argument = s.argument.clone();
            off.insert(o.key(), o);
        }
        let mut out: Vec<Value> = self.update(off.into_values()).into_iter().collect();
        out.extend(self.stop_all_effects());
        out
    }

    pub fn bye(&self) -> Value {
        json!({"type":"bye"})
    }

    /// A message from the agent: what it means, and what to send back (effects and object-argument
    /// states replayed after `welcome`). Unknown types and malformed messages mean nothing (§4).
    pub fn receive(&mut self, message: &Value) -> (Option<Event>, Vec<Value>) {
        let text = |key: &str| message.get(key).and_then(Value::as_str).map(str::to_owned);
        match message.get("type").and_then(Value::as_str) {
            Some("welcome") => {
                self.devices = devices_of(message);
                self.agent = text("agent");
                self.effect_kinds = message
                    .get("effects")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
                    .filter_map(EffectKind::from_name)
                    .collect();
                self.fps = message
                    .get("fps")
                    .and_then(Value::as_u64)
                    .and_then(|f| u32::try_from(f).ok());
                self.features = message
                    .get("features")
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                    .filter_map(Value::as_str)
                    .map(str::to_owned)
                    .collect();
                let mut replies = Vec::new();
                if self.object_arguments() {
                    let objects: Vec<Value> = self
                        .states
                        .values()
                        .filter(|s| s.has_object())
                        .map(State::json)
                        .collect();
                    if !objects.is_empty() {
                        replies.push(json!({"type":"states","states":objects}));
                    }
                }
                replies.extend(
                    self.effects
                        .iter()
                        .filter(|e| self.effect_kinds.contains(&e.kind))
                        .map(Effect::json),
                );
                let event = Event::Welcome {
                    agent: self.agent.clone().unwrap_or_default(),
                    devices: self.devices.clone(),
                };
                (Some(event), replies)
            }
            Some("devices") => {
                self.devices = devices_of(message);
                (Some(Event::Devices(self.devices.clone())), Vec::new())
            }
            Some("page") => {
                let (Some(device), Some(page)) =
                    (text("device"), message.get("page").and_then(Value::as_bool))
                else {
                    return (None, Vec::new());
                };
                let pinned = page && message.get("pinned").and_then(Value::as_bool) == Some(true);
                if page {
                    self.pages.insert(device.clone(), pinned);
                } else {
                    self.pages.remove(&device);
                }
                (
                    Some(Event::Page {
                        device,
                        page,
                        pinned,
                    }),
                    Vec::new(),
                )
            }
            Some("action") => {
                let Some(action) = text("action") else {
                    return (None, Vec::new());
                };
                let argument = match message.get("argument") {
                    Some(Value::String(t)) => Some(Argument::Text(t.clone())),
                    Some(Value::Object(o)) => Some(Argument::Object(o.clone())),
                    _ => None,
                };
                let action = Action {
                    action,
                    argument,
                    value: message.get("value").and_then(Value::as_f64),
                    delta: message.get("delta").and_then(Value::as_i64),
                    device: text("device").unwrap_or_default(),
                    control: text("control").unwrap_or_default(),
                    via: text("via").unwrap_or_else(|| "page".into()),
                    host_ns: message.get("host_ns").and_then(Value::as_u64).unwrap_or(0),
                };
                (Some(Event::Action(action)), Vec::new())
            }
            Some("effect_done") => match text("id") {
                Some(id) => {
                    self.effects.retain(|e| !(e.id == id && e.once));
                    (Some(Event::EffectDone(id)), Vec::new())
                }
                None => (None, Vec::new()),
            },
            Some("effect_unknown") => (text("id").map(Event::EffectUnknown), Vec::new()),
            Some("released") => (Some(Event::Released), Vec::new()),
            _ => (None, Vec::new()),
        }
    }
}

fn devices_of(message: &Value) -> Vec<Device> {
    message
        .get("devices")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|d| {
            Some(Device {
                device: d.get("device")?.as_str()?.to_owned(),
                profile: d.get("profile").and_then(Value::as_str).map(str::to_owned),
                port: d.get("port")?.as_str()?.to_owned(),
                mode_ok: d.get("mode_ok").and_then(Value::as_bool).unwrap_or(true),
            })
        })
        .collect()
}
