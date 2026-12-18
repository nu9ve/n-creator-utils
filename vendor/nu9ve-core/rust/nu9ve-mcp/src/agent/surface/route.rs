//! The surface without threads or sockets (nu9ve-surface-v1 §3 to §6): who owns each control, which
//! app has the page, what each light shows and which action a message is. Every input returns what to
//! do ([`Out`]); the server does it. Tables are rebuilt when an app, a map, a page or the mode changes,
//! never per message.

use super::suite_page::{self, Action as SuiteAction, Do, InstalledApp, LookView, SuitePage};
use nu9ve_midi::effect::{self, Effect, Face, Pixel, Read};
use nu9ve_midi::{
    ActionState, Argument, CatalogArgument, CatalogItem, Color, DeviceClass, DeviceMap, Discovery,
    FeedbackKind, Gesture, ItemKind, Key, Kind as KeyKind, Light, LightBoard, MapFile, Mapping,
    Message, Motion, Profile, Reader, Rgb, ZoneWhen,
};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, BTreeSet};

pub const CONTRACT: &str = "nu9ve-surface/1";
/// §4: the feature an app names in `hello` (and the agent in `welcome`) to get object arguments.
pub const OBJECT_ARGUMENTS: &str = "object_arguments";
/// §7.1: the agent understands `hidden` (an app without a window lets go of its page).
pub const HIDDEN: &str = "hidden";
/// §4.2: the device is redrawn at most this often when it leaves its mode.
pub const REDRAW_EVERY: f64 = 2.0;

/// A connection to an app.
pub type Conn = u64;
/// §12: the suite page, kept as an app of the agent's own. Connections of apps start at 1.
pub const SUITE: Conn = 0;

/// What the server has to do.
#[derive(Clone, Debug, PartialEq)]
pub enum Out {
    /// A message to an app. With a key, a newer value with the same key replaces it if not yet sent.
    Send {
        conn: Conn,
        message: Value,
        coalesce: Option<String>,
    },
    /// Close an app's connection.
    Drop(Conn),
    Open(String),
    Close(String),
    Midi(String, Vec<Vec<u8>>),
    /// §12: what the agent does itself for a press of the suite page.
    Suite(Do),
    /// A line for the agent's log.
    Log(String),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Kind {
    Trigger,
    Continuous,
}

#[derive(Clone, Debug)]
struct Item {
    kind: Kind,
    momentary: bool,
    color: Option<Color>,
}

type ActionKey = (String, Option<String>);

#[derive(Clone, Debug)]
struct App {
    name: String,
    profile_id: Option<String>,
    order: u64,
    focus: u64,
    catalog: BTreeMap<String, Item>,
    /// The catalog in the app's order, for the default logic of controller-map §7.
    ordered: Vec<CatalogItem>,
    states: BTreeMap<ActionKey, (ActionState, Option<Value>)>,
    toggles: BTreeMap<ActionKey, bool>,
    /// The devices whose page it was told it has, and whether that page is pinned.
    pages: BTreeMap<String, bool>,
    /// §4.1: its live effects, in the order it asked for them.
    effects: Vec<Live>,
    /// §4: it named `object_arguments` in `hello`: a mapping's object argument reaches it.
    objects: bool,
    /// §7.1: it closed its last window (`hidden`) and is not a page until it comes to the front again. It
    /// keeps its zones and the suite page's actions.
    hidden: bool,
}

/// An effect the agent draws: its own clock since it was asked for, and the one it replaced while they
/// fade into each other.
#[derive(Clone, Debug)]
struct Live {
    effect: Effect,
    start: f64,
    seed: u32,
    before: Option<(Effect, f64)>,
}

impl Live {
    fn ended(&self, now: f64) -> bool {
        self.effect.once && now - self.start >= self.effect.period()
    }

    fn pixels(
        &self,
        now: f64,
        face: &Face,
        capturing: bool,
        on_off: bool,
    ) -> BTreeMap<String, Pixel> {
        let t = (now - self.start).max(0.0);
        let new = effect::pixels(&self.effect, self.seed, t, face, capturing, on_off);
        match &self.before {
            Some((old, at)) if now - at < effect::FADE => effect::fade(
                &effect::pixels(old, self.seed, t, face, capturing, on_off),
                &new,
                ((now - at) / effect::FADE).clamp(0.0, 1.0),
            ),
            _ => new,
        }
    }
}

struct Device {
    id: String,
    profile: Option<Profile>,
    reader: Reader,
    board: Option<LightBoard>,
    /// The app (by connection) pinned with the page control, if any.
    pinned: Option<Conn>,
    page: Option<Conn>,
    face: Option<Face>,
    /// §4.1: the lights of the layers above the effects, and the controls no effect may paint.
    base: BTreeMap<String, Light>,
    blocked: BTreeSet<String>,
    /// §4.2: false while the device is known to be out of the mode its profile assumes.
    mode_ok: bool,
    last_redraw: Option<f64>,
    redraw_at: Option<f64>,
}

/// `suite.json` of the controllers folder (§6): what belongs to no app.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SuiteFile {
    /// (substring of the port name, control id that cycles the page, or `None` for no page control).
    pub page_controls: Vec<(String, Option<String>)>,
    /// §12: `suitePage`, when it is there and on.
    pub page: Option<SuitePage>,
}

impl SuiteFile {
    pub fn from_json(text: &str) -> Option<Self> {
        let v: Value = serde_json::from_str(text).ok()?;
        let devices = match v.get("devices") {
            None => &Vec::new(),
            Some(d) => d.as_array()?,
        };
        Some(Self {
            page: SuitePage::from_value(v.get("suitePage")),
            page_controls: devices
                .iter()
                .filter_map(|d| {
                    let control = match d.get("pageControl")? {
                        Value::Null => None,
                        Value::String(c) => Some(c.clone()),
                        _ => return None,
                    };
                    Some((d.get("match")?.as_str()?.to_owned(), control))
                })
                .collect(),
        })
    }
}

#[derive(Default)]
pub struct Surface {
    apps: BTreeMap<Conn, App>,
    /// Ports open now, by port name.
    devices: BTreeMap<String, Device>,
    /// Sources present on the system.
    present: BTreeSet<String>,
    /// Maps by (profile folder, app).
    maps: BTreeMap<(String, String), MapFile>,
    /// Controller-map §7: the map of each (app, present port) whose file has `classes`, every layer resolved.
    /// Rebuilt when an app, its catalog, a map or a port changes.
    resolved: BTreeMap<(String, String), DeviceMap>,
    /// Present sources that are not devices (a virtual port of another app, the IAC Driver): never opened
    /// for `generic` (controller-map §7.5).
    software: BTreeSet<String>,
    /// What each open port with no known profile has sent, while an app maps it by `generic`.
    discovered: BTreeMap<String, Discovery>,
    suite: SuiteFile,
    /// Apps whose recording signal is live in `recording`.
    recording: BTreeSet<String>,
    capturing: bool,
    profiles: Vec<Profile>,
    order: u64,
    focus: u64,
    serial: BTreeMap<String, u32>,
    last_devices: Value,
    /// Seconds on the server's monotonic clock, set before each input.
    now: f64,
    last_frame: f64,
    /// §12: the installed apps and their bundles (`installed/`), the looks each app of the page sees, the
    /// page of each present port, and the presses waiting for their app to connect.
    installed: BTreeMap<String, InstalledApp>,
    looks: BTreeMap<String, LookView>,
    suite_maps: BTreeMap<String, DeviceMap>,
    pending: Vec<Pending>,
}

/// §12.3: a press of the suite page waiting for its app to connect.
#[derive(Clone, Debug)]
struct Pending {
    app: String,
    port: String,
    control: Option<String>,
    /// The action to give it, or `None` for a `suite.app.open` (only its light waits).
    action: Option<(String, Option<Value>)>,
    device: String,
    host_ns: u64,
    until: f64,
}

fn send(conn: Conn, message: Value) -> Out {
    Out::Send {
        conn,
        message,
        coalesce: None,
    }
}

fn light_from(value: &Value) -> Option<Light> {
    let o = value.as_object()?;
    let color = match o.get("color") {
        Some(Value::Null) => None,
        Some(Value::String(c)) => Some(Color::from_name(c)?),
        _ => return None,
    };
    let motion = match o.get("motion").and_then(Value::as_str) {
        None | Some("solid") => Motion::Solid,
        Some("flash") => Motion::Flash,
        Some("pulse") => Motion::Pulse,
        _ => return None,
    };
    // §4: `rgb` refines `color`. One that is not `#rrggbb` is ignored, not the light.
    let rgb = o.get("rgb").and_then(Value::as_str).and_then(Rgb::parse);
    Some(
        Light::new(
            color,
            o.get("dim").and_then(Value::as_bool).unwrap_or(false),
            motion,
        )
        .with_rgb(rgb),
    )
}

fn state_from(text: &str) -> Option<ActionState> {
    serde_json::from_value(json!(text)).ok()
}

/// The key of an argument in the states and toggles: a text is itself; an object is its canonical JSON
/// (nu9ve-json-v1) after U+0001, a control character no catalog text starts with, so the two never meet.
fn argument_key(argument: &Argument) -> String {
    match argument {
        Argument::Text(text) => text.clone(),
        Argument::Object(o) => {
            let canonical = nu9ve_json::canonical(&Value::Object(o.clone()));
            format!("\u{1}{}", String::from_utf8_lossy(&canonical))
        }
    }
}

/// A state's argument as a key. `Err` for one to skip: an object from an app that did not name
/// `object_arguments`, or neither a text nor an object.
fn argument_of(v: &Value, objects: bool) -> Result<Option<String>, ()> {
    match v.get("argument") {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(t)) => Ok(Some(t.clone())),
        Some(Value::Object(o)) if objects => Ok(Some(argument_key(&Argument::Object(o.clone())))),
        Some(_) => Err(()),
    }
}

/// The argument a mapping sends to `app`, as its key and its value. `None`: the page does not route it
/// (an object to an app without `object_arguments`, map §3).
fn mapping_argument(mapping: &Mapping, objects: bool) -> Option<(Option<String>, Option<Value>)> {
    match &mapping.argument {
        None => Some((None, None)),
        Some(Argument::Text(t)) => Some((Some(t.clone()), Some(json!(t)))),
        Some(a @ Argument::Object(o)) if objects => {
            Some((Some(argument_key(a)), Some(Value::Object(o.clone()))))
        }
        Some(Argument::Object(_)) => None,
    }
}

fn catalog_of(v: &Value) -> BTreeMap<String, Item> {
    let mut out = BTreeMap::new();
    for item in v.as_array().into_iter().flatten() {
        let Some(id) = item.get("id").and_then(Value::as_str) else {
            continue;
        };
        let kind = match item.get("kind").and_then(Value::as_str) {
            Some("continuous") => Kind::Continuous,
            _ => Kind::Trigger,
        };
        let color = item
            .get("color")
            .and_then(Value::as_str)
            .and_then(Color::from_name);
        let momentary = item.get("momentary").and_then(Value::as_bool) == Some(true);
        out.insert(
            id.to_owned(),
            Item {
                kind,
                momentary,
                color,
            },
        );
    }
    out
}

/// The catalog in the app's order: what the default logic of controller-map §7 walks.
fn ordered_catalog(v: &Value) -> Vec<CatalogItem> {
    v.as_array()
        .into_iter()
        .flatten()
        .filter_map(|item| {
            let id = item.get("id")?.as_str()?.to_owned();
            let kind = match item.get("kind").and_then(Value::as_str) {
                Some("continuous") => ItemKind::Continuous,
                _ => ItemKind::Trigger,
            };
            let arguments = item
                .get("arguments")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
                .filter_map(|a| {
                    Some(CatalogArgument {
                        value: a.get("value")?.as_str()?.to_owned(),
                        title: None,
                    })
                })
                .collect();
            Some(CatalogItem {
                id,
                kind,
                arguments,
            })
        })
        .collect()
}

/// §4: the first message, checked. Returns the app, or why it is refused.
fn hello_app(v: &Value) -> Result<App, &'static str> {
    if v.get("type").and_then(Value::as_str) != Some("hello") {
        return Err("hello comes first");
    }
    if v.get("contract").and_then(Value::as_str) != Some(CONTRACT) {
        return Err("unsupported contract");
    }
    let name = v
        .get("app")
        .and_then(Value::as_str)
        .filter(|a| super::super::suite::valid_app(a))
        .ok_or("invalid app")?;
    if v.get("pid").and_then(Value::as_u64).is_none()
        || v.get("process_start_us").and_then(Value::as_u64).is_none()
    {
        return Err("invalid pid");
    }
    let profile_id = match v.get("profile_id") {
        None | Some(Value::Null) => None,
        Some(Value::String(p)) if nu9ve_ipc::valid_profile_id(p) => Some(p.clone()),
        _ => return Err("invalid profile_id"),
    };
    Ok(App {
        name: name.to_owned(),
        profile_id,
        order: 0,
        focus: 0,
        catalog: catalog_of(v.get("catalog").unwrap_or(&Value::Null)),
        ordered: ordered_catalog(v.get("catalog").unwrap_or(&Value::Null)),
        states: BTreeMap::new(),
        toggles: BTreeMap::new(),
        pages: BTreeMap::new(),
        effects: Vec::new(),
        objects: v
            .get("features")
            .and_then(Value::as_array)
            .is_some_and(|f| f.iter().any(|x| x.as_str() == Some(OBJECT_ARGUMENTS))),
        hidden: v.get("hidden").and_then(Value::as_bool) == Some(true),
    })
}

/// Whether a channel message is one of the profile's controls (or the LSB of one).
fn known(profile: &Profile, key: Key) -> bool {
    profile.control_by_key(key).is_some()
        || profile.controls.iter().any(|c| {
            key.kind == KeyKind::Cc
                && c.kind == KeyKind::Cc
                && c.lsb == Some(key.number)
                && c.key().channel == key.channel
        })
}

impl Surface {
    pub fn new(profiles: Vec<Profile>) -> Self {
        Self {
            profiles,
            last_devices: json!([]),
            ..Self::default()
        }
    }

    /// §12: the suite page's own app: last in connection order, never in front.
    fn suite_app() -> App {
        App {
            name: String::new(),
            profile_id: None,
            order: u64::MAX,
            focus: 0,
            catalog: [suite_page::OPEN, suite_page::ACTION, suite_page::LOOK]
                .into_iter()
                .map(|id| {
                    (
                        id.to_owned(),
                        Item {
                            kind: Kind::Trigger,
                            momentary: false,
                            color: None,
                        },
                    )
                })
                .collect(),
            ordered: Vec::new(),
            states: BTreeMap::new(),
            toggles: BTreeMap::new(),
            pages: BTreeMap::new(),
            effects: Vec::new(),
            objects: true,
            hidden: false,
        }
    }

    fn map_of(&self, app: &App) -> Option<&MapFile> {
        let folder = app.profile_id.as_deref().unwrap_or("_");
        self.maps
            .get(&(folder.to_owned(), app.name.clone()))
            .filter(|m| m.enabled)
    }

    /// The app's map for a port: its `match`, and with a known profile one of the profile's `ports` too.
    /// `match: "Launchpad Pro"` is in «Launchpad Pro Live Port» as well, which the profile does not list
    /// (two devices, and two sources connecting at once).
    fn device_map(&self, app: &App, port: &str) -> Option<&DeviceMap> {
        if app.name.is_empty() {
            return self.suite_maps.get(port);
        }
        let file = self.map_of(app)?;
        if !file.classes.is_empty() {
            return self.resolved.get(&(app.name.clone(), port.to_owned()));
        }
        file.devices.iter().find(|d| {
            d.matches_port(port)
                && d.profile.as_ref().is_none_or(|id| {
                    self.profiles
                        .iter()
                        .find(|p| p.id == *id)
                        .is_none_or(|p| p.matches(port))
                })
        })
    }

    /// Controller-map §7: resolves the maps with `classes` for every present port. A port with a known profile
    /// (its `ports`) takes the class of that profile. A device no profile names is mapped by an app with
    /// `generic`, with the controls it has sent so far ([`Discovery`]); a software port only by a device entry.
    fn resolve_maps(&mut self) {
        let mut resolved = BTreeMap::new();
        for app in self.apps.values() {
            let Some(file) = self.map_of(app).filter(|f| !f.classes.is_empty()) else {
                continue;
            };
            let generic = file.classes.iter().any(|c| c.class == DeviceClass::Generic);
            for port in &self.present {
                let known = self.profiles.iter().any(|p| p.matches(port));
                let has_entry = file.devices.iter().any(|d| d.matches_port(port));
                let device = !self.software.contains(port);
                if !known && !has_entry && !(generic && device) {
                    continue;
                }
                let discovered = (!known && device).then(|| {
                    self.discovered
                        .get(port)
                        .map_or_else(|| Discovery::new().profile(), Discovery::profile)
                });
                if let Some(r) = nu9ve_midi::resolve(
                    file,
                    port,
                    &self.profiles,
                    discovered.as_ref(),
                    &app.ordered,
                ) {
                    resolved.insert((app.name.clone(), port.clone()), r.device_map(port));
                }
            }
        }
        self.resolved = resolved;
        self.resolve_suite();
    }

    /// §12.2: the suite page of every present port it matches, with `fill` laid out.
    fn resolve_suite(&mut self) {
        let mut maps = BTreeMap::new();
        if let Some(page) = &self.suite.page {
            for port in &self.present {
                let Some(device) = page.devices.iter().find(|d| {
                    d.map.matches_port(port)
                        && d.map.profile.as_ref().is_none_or(|id| {
                            self.profiles
                                .iter()
                                .find(|p| p.id == *id)
                                .is_none_or(|p| p.matches(port))
                        })
                }) else {
                    continue;
                };
                maps.insert(
                    port.clone(),
                    suite_page::resolve(device, port, &self.profiles, &self.installed, &self.looks),
                );
            }
        }
        self.suite_maps = maps;
    }

    /// §12: the installed apps and the looks the page's apps see, read again when their folders change.
    pub fn set_suite_inputs(
        &mut self,
        installed: BTreeMap<String, InstalledApp>,
        looks: BTreeMap<String, LookView>,
    ) -> Vec<Out> {
        if installed == self.installed && looks == self.looks {
            return Vec::new();
        }
        self.installed = installed;
        self.looks = looks;
        self.resolve_suite();
        self.recompute()
    }

    /// The apps whose looks the suite page shows.
    pub fn look_apps(&self) -> BTreeSet<String> {
        self.suite
            .page
            .as_ref()
            .map(SuitePage::look_apps)
            .unwrap_or_default()
    }

    /// A connected app by name (the suite page is no app).
    fn conn_of(&self, name: &str) -> Option<Conn> {
        self.apps
            .iter()
            .find(|(c, a)| **c != SUITE && a.name == name)
            .map(|(c, _)| *c)
    }

    fn pending_at(&self, port: &str, control: Option<&str>) -> bool {
        self.pending
            .iter()
            .any(|p| p.port == port && p.control.as_deref() == control)
    }

    /// The action message of §4 for a press of the suite page (§12.3).
    fn suite_action(
        app: &App,
        action: &str,
        argument: Option<&Value>,
        device: &str,
        control: Option<&str>,
        host_ns: u64,
    ) -> Option<Value> {
        if !app.catalog.contains_key(action) {
            return None;
        }
        if matches!(argument, Some(Value::Object(_))) && !app.objects {
            return None;
        }
        let mut m = Map::new();
        m.insert("type".into(), json!("action"));
        m.insert("action".into(), json!(action));
        if let Some(a) = argument {
            m.insert("argument".into(), a.clone());
        }
        m.insert("device".into(), json!(device));
        m.insert("control".into(), json!(control));
        m.insert("via".into(), json!("suite"));
        m.insert("host_ns".into(), json!(host_ns));
        Some(Value::Object(m))
    }

    /// §12.2 and §12.3: a press on the suite page.
    fn suite_press(
        &mut self,
        port: &str,
        mapping: &Mapping,
        control: Option<&str>,
        host_ns: u64,
    ) -> Vec<Out> {
        let Some(action) = SuiteAction::of(mapping) else {
            return Vec::new();
        };
        let Some(device) = self.devices.get(port).map(|d| d.id.clone()) else {
            return Vec::new();
        };
        let until = self.now + suite_page::WAIT;
        let wait = |action| Pending {
            app: String::new(),
            port: port.to_owned(),
            control: control.map(str::to_owned),
            action,
            device: device.clone(),
            host_ns,
            until,
        };
        match action {
            SuiteAction::Open { app, url, keys } => {
                let Some(bundle) = self.installed.get(&app).map(|a| a.bundle.clone()) else {
                    return Vec::new();
                };
                let mut out = vec![Out::Suite(Do::Open {
                    app: app.clone(),
                    bundle,
                    url,
                    keys,
                    hidden: false,
                })];
                if self.conn_of(&app).is_none() && !self.pending_at(port, control) {
                    let mut p = wait(None);
                    p.until = self.now + suite_page::ACK;
                    p.app = app;
                    self.pending.push(p);
                    out.extend(self.recompute());
                }
                out
            }
            SuiteAction::Send {
                app,
                action,
                argument,
            } => {
                if let Some(conn) = self.conn_of(&app) {
                    return Self::suite_action(
                        &self.apps[&conn],
                        &action,
                        argument.as_ref(),
                        &device,
                        control,
                        host_ns,
                    )
                    .map(|m| vec![send(conn, m)])
                    .unwrap_or_default();
                }
                // A second press while it waits does nothing: no on and off again (§12.3).
                if self.pending_at(port, control) {
                    return Vec::new();
                }
                let Some(bundle) = self.installed.get(&app).map(|a| a.bundle.clone()) else {
                    return Vec::new();
                };
                let mut p = wait(Some((action, argument)));
                p.app = app.clone();
                self.pending.push(p);
                let mut out = vec![Out::Suite(Do::Open {
                    app,
                    bundle,
                    url: None,
                    keys: None,
                    hidden: true,
                })];
                out.extend(self.recompute());
                out
            }
            SuiteAction::Look {
                app,
                look,
                transition,
            } => {
                if !self
                    .looks
                    .get(&app)
                    .is_some_and(|v| v.colors.contains_key(&look))
                {
                    return Vec::new();
                }
                vec![Out::Suite(Do::Look {
                    app,
                    look,
                    transition,
                })]
            }
        }
    }

    /// §12.4: the light of a control of the suite page.
    fn suite_light(&self, port: &str, control: &str, mapping: &Mapping) -> Light {
        let Some(action) = SuiteAction::of(mapping) else {
            return Light::OFF;
        };
        let color = mapping.color.unwrap_or(Color::White);
        let waiting = self.pending_at(port, Some(control));
        let flash = Light::new(Some(color), false, Motion::Flash);
        match action {
            SuiteAction::Open { app, .. } => {
                if !self.installed.contains_key(&app) {
                    Light::OFF
                } else if waiting {
                    flash
                } else if self.conn_of(&app).is_some() {
                    Light::for_state(ActionState::Active, color)
                } else {
                    Light::for_state(ActionState::Available, color)
                }
            }
            SuiteAction::Send {
                app,
                action,
                argument,
            } => {
                if waiting {
                    return flash;
                }
                let Some(conn) = self.conn_of(&app) else {
                    return if self.installed.contains_key(&app) {
                        Light::for_state(ActionState::Available, color)
                    } else {
                        Light::OFF
                    };
                };
                let a = &self.apps[&conn];
                if !a.catalog.contains_key(&action) {
                    return Light::OFF;
                }
                let key = match &argument {
                    None => None,
                    Some(Value::String(t)) => Some(t.clone()),
                    Some(Value::Object(o)) if a.objects => {
                        Some(argument_key(&Argument::Object(o.clone())))
                    }
                    Some(_) => return Light::OFF,
                };
                let (state, asked) = a
                    .states
                    .get(&(action, key))
                    .cloned()
                    .unwrap_or((ActionState::Available, None));
                match asked.as_ref().and_then(light_from) {
                    Some(light) if light.is_off() => Light::OFF,
                    Some(light) => {
                        Light::new(mapping.color.or(light.color), light.dim, light.motion)
                            .with_rgb(light.rgb.filter(|_| mapping.color.is_none()))
                    }
                    None => Light::for_state(state, color),
                }
            }
            SuiteAction::Look { app, look, .. } => {
                let Some(own) = self.looks.get(&app).and_then(|v| v.colors.get(&look)) else {
                    return Light::OFF;
                };
                let own = own.as_deref();
                let named = own.and_then(Color::from_name);
                let rgb = own.and_then(Rgb::parse);
                let base = mapping.color.or(named).unwrap_or(Color::White);
                Light::for_state(ActionState::Available, base)
                    .with_rgb(rgb.filter(|_| mapping.color.is_none()))
            }
        }
    }

    /// §8: MIDI is open only while a connected app has a map turned on.
    pub fn wants_midi(&self) -> bool {
        self.suite.page.is_some() || self.apps.values().any(|a| self.map_of(a).is_some())
    }

    pub fn needs_blink(&self) -> bool {
        self.devices
            .values()
            .any(|d| d.board.as_ref().is_some_and(LightBoard::needs_blink))
    }

    fn devices_json(&self) -> Value {
        json!(
            self.devices
                .iter()
                .map(|(port, d)| json!({"device": d.id, "profile": d.profile.as_ref().map(|p| p.id.clone()), "port": port, "mode_ok": d.mode_ok}))
                .collect::<Vec<_>>()
        )
    }

    /// The server's clock, in seconds, before each input (§4.1: effects run on it).
    pub fn set_now(&mut self, now: f64) {
        self.now = now;
    }

    /// Whether some effect shows on some device now: only then do frames run (§4.1).
    fn visible(&self) -> bool {
        self.devices.values().any(|d| {
            let (Some(page), Some(face), Some(_)) = (d.page, &d.face, &d.board) else {
                return false;
            };
            self.apps.get(&page).is_some_and(|a| {
                a.effects.iter().any(|l| {
                    !l.ended(self.now)
                        && face
                            .region_ids(&l.effect)
                            .is_some_and(|r| r.iter().any(|c| !d.blocked.contains(c)))
                })
            })
        })
    }

    /// When the server has to call [`Surface::frame`] next, on its clock: the next frame while an effect
    /// is visible, the end of a `once` effect, a redraw waiting for its 2 s. `None`: nothing runs by time.
    pub fn next_wake(&self) -> Option<f64> {
        let mut wake: Option<f64> = None;
        let mut at = |t: f64| wake = Some(wake.map_or(t, |w| w.min(t)));
        for p in &self.pending {
            at(p.until);
        }
        if self.visible() {
            at(self.last_frame + 1.0 / f64::from(effect::FPS));
        }
        for app in self.apps.values() {
            for live in app.effects.iter().filter(|l| l.effect.once) {
                at(live.start + live.effect.period());
            }
        }
        for d in self.devices.values() {
            if let Some(r) = d.redraw_at {
                at(r);
            }
        }
        wake
    }

    /// One frame at the clock's time: `once` effects that ended say `effect_done`, waiting redraws run and
    /// every device shows its effects as they are now. Frames are drawn from the clock, never queued: a
    /// late frame skips to now.
    pub fn frame(&mut self) -> Vec<Out> {
        let now = self.now;
        self.last_frame = now;
        let mut out = Vec::new();
        for (conn, app) in self.apps.iter_mut() {
            app.effects.retain(|l| {
                if l.ended(now) {
                    out.push(send(*conn, json!({"type":"effect_done","id":l.effect.id})));
                    return false;
                }
                true
            });
            for live in &mut app.effects {
                if live
                    .before
                    .as_ref()
                    .is_some_and(|(_, at)| now - at >= effect::FADE)
                {
                    live.before = None;
                }
            }
        }
        let due: Vec<String> = self
            .devices
            .iter()
            .filter(|(_, d)| d.redraw_at.is_some_and(|r| r <= now))
            .map(|(p, _)| p.clone())
            .collect();
        for port in due {
            out.extend(self.redraw(&port));
        }
        // §12.3: presses whose app did not connect in time.
        let before = self.pending.len();
        self.pending.retain(|p| {
            if p.until > now {
                return true;
            }
            if let Some((action, _)) = &p.action {
                out.push(Out::Log(format!(
                    "surface: {} did not connect within {} s; the suite page dropped {action}",
                    p.app,
                    suite_page::WAIT
                )));
            }
            false
        });
        if self.pending.len() != before {
            out.extend(self.recompute());
        }
        out.extend(self.paint_all());
        out
    }

    /// After a frame went out: the next one is a frame away from now, so a slow output leaves room for
    /// every other event and frames are skipped, never queued (§4.1).
    pub fn frame_sent(&mut self) {
        self.last_frame = self.now;
    }

    fn paint_all(&mut self) -> Vec<Out> {
        let ports: Vec<String> = self.devices.keys().cloned().collect();
        ports.iter().filter_map(|p| self.paint(p)).collect()
    }

    /// The layers of §4.1 on one device: the page app's effects under its lights, the other apps' zones
    /// and the page control. Sends only what changed.
    fn paint(&mut self, port: &str) -> Option<Out> {
        let device = self.devices.get(port)?;
        let board = device.board.as_ref()?;
        let feedback = board.profile().feedback.as_ref()?;
        let mut lights = device.base.clone();
        if let (Some(page), Some(face)) = (device.page, &device.face)
            && let Some(app) = self.apps.get(&page)
        {
            let on_off = feedback.kind == FeedbackKind::OnOff;
            let mut drawn: BTreeMap<String, (Pixel, Color)> = BTreeMap::new();
            for live in app.effects.iter().filter(|l| !l.ended(self.now)) {
                for (control, px) in live.pixels(self.now, face, self.capturing, on_off) {
                    let slot = drawn
                        .entry(control)
                        .or_insert(([0.0; 3], live.effect.color));
                    let peak = |p: &Pixel| p.iter().copied().fold(0.0, f64::max);
                    if peak(&px) > peak(&slot.0) {
                        slot.1 = live.effect.color;
                    }
                    for (have, new) in slot.0.iter_mut().zip(px) {
                        *have = have.max(new);
                    }
                }
            }
            for (control, (px, color)) in drawn {
                if device.blocked.contains(&control) {
                    continue;
                }
                let light = effect::quantize(px, color, feedback);
                if !light.is_off() {
                    lights.insert(control, light);
                }
            }
        }
        let changed = self.devices.get_mut(port)?.board.as_mut()?.update(&lights);
        (!changed.is_empty()).then(|| Out::Midi(port.to_owned(), changed))
    }

    /// §4.2: `init`, everything off, the mode queries and the frame of now. It also counts as the mode
    /// coming back, unless the device says otherwise.
    fn redraw(&mut self, port: &str) -> Vec<Out> {
        let now = self.now;
        let Some(device) = self.devices.get_mut(port) else {
            return Vec::new();
        };
        device.last_redraw = Some(now);
        device.redraw_at = None;
        device.mode_ok = true;
        let mut out = Vec::new();
        if let Some(board) = &mut device.board {
            let mut messages = board.forget();
            if let Some(f) = &board.profile().feedback {
                messages.extend(f.mode_queries());
            }
            if !messages.is_empty() {
                out.push(Out::Midi(port.to_owned(), messages));
            }
        }
        out.extend(self.paint(port));
        out.extend(self.announce_devices());
        out
    }

    /// A redraw now, or once 2 s have passed since the last one.
    fn redraw_soon(&mut self, port: &str) -> Vec<Out> {
        let now = self.now;
        let Some(device) = self.devices.get_mut(port) else {
            return Vec::new();
        };
        match device.last_redraw {
            Some(last) if now - last < REDRAW_EVERY => {
                device.redraw_at = Some(last + REDRAW_EVERY);
                self.announce_devices()
            }
            _ => self.redraw(port),
        }
    }

    /// §4.2: the device left the mode its profile assumes.
    fn mode_lost(&mut self, port: &str) -> Vec<Out> {
        if let Some(d) = self.devices.get_mut(port) {
            d.mode_ok = false;
        }
        self.redraw_soon(port)
    }

    /// A SysEx from an open port: what the device says about its mode (§4.2).
    pub fn sysex(&mut self, port: &str, bytes: &[u8]) -> Vec<Out> {
        let Some(device) = self.devices.get(port) else {
            return Vec::new();
        };
        let status = device
            .profile
            .as_ref()
            .and_then(|p| p.feedback.as_ref())
            .and_then(|f| f.mode_status(bytes));
        match status {
            Some(true) if !device.mode_ok => self.redraw_soon(port),
            Some(false) => self.mode_lost(port),
            _ => Vec::new(),
        }
    }

    /// `devices`, to every app, when they changed.
    fn announce_devices(&mut self) -> Vec<Out> {
        let devices = self.devices_json();
        if devices == self.last_devices {
            return Vec::new();
        }
        self.last_devices = devices.clone();
        self.apps
            .keys()
            .filter(|c| **c != SUITE)
            .map(|conn| send(*conn, json!({"type":"devices","devices":devices})))
            .collect()
    }

    pub fn hello(&mut self, conn: Conn, v: &Value) -> Vec<Out> {
        let mut app = match hello_app(v) {
            Ok(app) => app,
            Err(_) => return vec![Out::Drop(conn)],
        };
        let mut out = Vec::new();
        // One connection per app: a new hello replaces the old one.
        let old: Vec<Conn> = self
            .apps
            .iter()
            .filter(|(_, a)| a.name == app.name)
            .map(|(c, _)| *c)
            .collect();
        for c in old {
            out.push(Out::Drop(c));
            self.apps.remove(&c);
        }
        self.order += 1;
        app.order = self.order;
        self.apps.insert(conn, app);
        self.apply_states(conn, v.get("states").unwrap_or(&Value::Null));
        self.resolve_maps();
        out.push(send(
            conn,
            json!({"type":"welcome","contract":CONTRACT,"agent":super::super::install::VERSION,"devices":self.devices_json(),
                "effects":effect::EffectKind::ALL.map(effect::EffectKind::name),"fps":effect::FPS,
                "features":[OBJECT_ARGUMENTS, HIDDEN]}),
        ));
        // §12.3: what the suite page kept for this app, after the welcome.
        let name = self.apps[&conn].name.clone();
        let (mine, rest) = std::mem::take(&mut self.pending)
            .into_iter()
            .partition::<Vec<_>, _>(|p| p.app == name);
        self.pending = rest;
        out.extend(self.recompute());
        for p in mine {
            let Some((action, argument)) = p.action else {
                continue;
            };
            match Self::suite_action(
                &self.apps[&conn],
                &action,
                argument.as_ref(),
                &p.device,
                p.control.as_deref(),
                p.host_ns,
            ) {
                Some(m) => out.push(send(conn, m)),
                None => out.push(Out::Log(format!(
                    "surface: {name} connected without {action} in its catalog; the suite page dropped it"
                ))),
            }
        }
        out
    }

    fn apply_states(&mut self, conn: Conn, states: &Value) {
        let Some(app) = self.apps.get_mut(&conn) else {
            return;
        };
        for s in states.as_array().into_iter().flatten() {
            let (Some(action), Some(state), Ok(argument)) = (
                s.get("action").and_then(Value::as_str),
                s.get("state").and_then(Value::as_str).and_then(state_from),
                argument_of(s, app.objects),
            ) else {
                continue;
            };
            let light = s.get("light").filter(|l| light_from(l).is_some()).cloned();
            app.states
                .insert((action.to_owned(), argument), (state, light));
        }
    }

    /// A message after `hello`. Unknown types are ignored (§4).
    pub fn message(&mut self, conn: Conn, v: &Value) -> Vec<Out> {
        if !self.apps.contains_key(&conn) {
            return vec![Out::Drop(conn)];
        }
        match v.get("type").and_then(Value::as_str) {
            Some("states") => {
                self.apply_states(conn, v.get("states").unwrap_or(&Value::Null));
                self.recompute()
            }
            Some("catalog") => {
                if let Some(app) = self.apps.get_mut(&conn) {
                    app.catalog = catalog_of(v.get("catalog").unwrap_or(&Value::Null));
                    app.ordered = ordered_catalog(v.get("catalog").unwrap_or(&Value::Null));
                }
                self.resolve_maps();
                self.recompute()
            }
            Some("focus") => {
                if v.get("active").and_then(Value::as_bool) == Some(true) {
                    self.focus += 1;
                    let focus = self.focus;
                    if let Some(app) = self.apps.get_mut(&conn) {
                        app.focus = focus;
                        // In front means it has a window again (§7.1).
                        app.hidden = false;
                    }
                }
                self.recompute()
            }
            Some("hidden") => {
                let Some(hidden) = v.get("hidden").and_then(Value::as_bool) else {
                    return Vec::new();
                };
                match self.apps.get_mut(&conn) {
                    Some(app) if app.hidden != hidden => app.hidden = hidden,
                    _ => return Vec::new(),
                }
                self.recompute()
            }
            Some("effect") => match Effect::read(v) {
                Read::Effect(e) => {
                    let now = self.now;
                    let Some(app) = self.apps.get_mut(&conn) else {
                        return Vec::new();
                    };
                    match app.effects.iter_mut().find(|l| l.effect.id == e.id) {
                        // §4.1: a live id is replaced without a cut, on the same clock; a `once` one
                        // draws its cycle from now.
                        Some(live) => {
                            let old = std::mem::replace(&mut live.effect, e);
                            if live.effect.once {
                                live.start = now;
                            }
                            live.before = Some((old, now));
                        }
                        None => app.effects.push(Live {
                            seed: e.seed(),
                            effect: e,
                            start: now,
                            before: None,
                        }),
                    }
                    self.paint_all()
                }
                Read::Unknown(id) => vec![send(conn, json!({"type":"effect_unknown","id":id}))],
                Read::Invalid(_) => Vec::new(),
            },
            Some("effect_stop") => {
                let Some(id) = v.get("id").and_then(Value::as_str) else {
                    return Vec::new();
                };
                let Some(app) = self.apps.get_mut(&conn) else {
                    return Vec::new();
                };
                let before = app.effects.len();
                app.effects.retain(|l| l.effect.id != id);
                if app.effects.len() == before {
                    return Vec::new();
                }
                self.paint_all()
            }
            Some("bye") => {
                let mut out = self.disconnect(conn);
                out.push(Out::Drop(conn));
                out
            }
            _ => Vec::new(),
        }
    }

    pub fn disconnect(&mut self, conn: Conn) -> Vec<Out> {
        if self.apps.remove(&conn).is_none() {
            return Vec::new();
        }
        for d in self.devices.values_mut() {
            if d.pinned == Some(conn) {
                d.pinned = None;
            }
            if d.page == Some(conn) {
                d.page = None;
            }
        }
        self.resolve_maps();
        self.recompute()
    }

    pub fn set_maps(
        &mut self,
        maps: BTreeMap<(String, String), MapFile>,
        suite: SuiteFile,
    ) -> Vec<Out> {
        if maps == self.maps && suite == self.suite {
            return Vec::new();
        }
        self.maps = maps;
        self.suite = suite;
        if self.suite.page.is_some() {
            self.apps.entry(SUITE).or_insert_with(Self::suite_app);
        } else if self.apps.remove(&SUITE).is_some() {
            self.pending.clear();
            for d in self.devices.values_mut() {
                if d.pinned == Some(SUITE) {
                    d.pinned = None;
                }
                if d.page == Some(SUITE) {
                    d.page = None;
                }
            }
        }
        self.resolve_maps();
        self.recompute()
    }

    pub fn set_recording(&mut self, recording: BTreeSet<String>, capturing: bool) -> Vec<Out> {
        if recording == self.recording && capturing == self.capturing {
            return Vec::new();
        }
        self.recording = recording;
        self.capturing = capturing;
        self.recompute()
    }

    pub fn port_connected(&mut self, name: &str) -> Vec<Out> {
        self.source_connected(name, true)
    }

    /// A source appeared: `device` is false for a virtual port of another app or the IAC Driver
    /// ([`nu9ve_midi::MidiSystem::is_device`]), which `generic` never opens.
    pub fn source_connected(&mut self, name: &str, device: bool) -> Vec<Out> {
        self.present.insert(name.to_owned());
        if device {
            self.software.remove(name);
        } else {
            self.software.insert(name.to_owned());
        }
        self.resolve_maps();
        self.recompute()
    }

    pub fn port_gone(&mut self, name: &str) -> Vec<Out> {
        self.present.remove(name);
        self.software.remove(name);
        self.discovered.remove(name);
        self.devices.remove(name);
        self.resolve_maps();
        let mut out = self.recompute();
        // It is gone: nothing to darken, only to tell.
        out.retain(|o| !matches!(o, Out::Midi(p, _) | Out::Close(p) if p == name));
        out
    }

    /// The MIDI system closed (no app with a map left): every device is forgotten.
    pub fn midi_closed(&mut self) {
        self.present.clear();
        self.software.clear();
        self.discovered.clear();
        self.devices.clear();
        self.resolved.clear();
    }

    /// Apps that have a map for `port`, in connection order.
    fn apps_for(&self, port: &str) -> Vec<Conn> {
        let mut apps: Vec<(u64, Conn)> = self
            .apps
            .iter()
            .filter(|(_, a)| self.device_map(a, port).is_some())
            .map(|(c, a)| (a.order, *c))
            .collect();
        apps.sort();
        apps.into_iter().map(|(_, c)| c).collect()
    }

    /// Apps that can have the page of `port` (§5): those with a map for it that are not hidden (§7.1), in
    /// connection order. The suite page is last.
    fn page_apps(&self, port: &str) -> Vec<Conn> {
        let mut apps = self.apps_for(port);
        apps.retain(|c| !self.apps[c].hidden);
        apps
    }

    /// §5: the pinned app, else the app most recently in front, else the first connected.
    fn page_for(&self, port: &str, pinned: Option<Conn>) -> Option<Conn> {
        let apps = self.page_apps(port);
        if let Some(p) = pinned.filter(|p| apps.contains(p)) {
            return Some(p);
        }
        apps.iter()
            .copied()
            .max_by_key(|c| (self.apps[c].focus, std::cmp::Reverse(self.apps[c].order)))
    }

    /// §5: `suite.json` first (a control, or `null` for none), else the profile's `pageControl`.
    fn page_control(&self, port: &str) -> Option<&str> {
        let lower = port.to_lowercase();
        if let Some((_, control)) = self
            .suite
            .page_controls
            .iter()
            .find(|(m, _)| lower.contains(&m.to_lowercase()))
        {
            return control.as_deref();
        }
        self.devices
            .get(port)?
            .profile
            .as_ref()?
            .page_control
            .as_deref()
    }

    /// Who owns a control now, and how: an active zone first (the recording app wins, then the first
    /// connected), else the page.
    fn owner(&self, port: &str, control: Option<&str>) -> Option<(Conn, &'static str)> {
        let device = self.devices.get(port)?;
        if let Some(control) = control {
            let mut zones: Vec<(bool, u64, Conn)> = Vec::new();
            for (conn, app) in &self.apps {
                let Some(map) = self.device_map(app, port) else {
                    continue;
                };
                let recording = self.recording.contains(&app.name);
                let active = map.zones.iter().any(|z| {
                    (z.when == ZoneWhen::Always || (z.when == ZoneWhen::Recording && recording))
                        && z.controls.iter().any(|c| c == control)
                });
                if active {
                    zones.push((!recording, app.order, *conn));
                }
            }
            if let Some((_, _, conn)) = zones.into_iter().min() {
                return Some((conn, "zone"));
            }
        }
        device.page.map(|c| (c, "page"))
    }

    fn mapping_for(
        &self,
        conn: Conn,
        port: &str,
        control: Option<&str>,
        key: Key,
    ) -> Option<Mapping> {
        let map = self.device_map(self.apps.get(&conn)?, port)?;
        let mappings = map.effective(self.capturing);
        map.mapping(&mappings, control, key).cloned()
    }

    fn light_for(&self, port: &str, control: &nu9ve_midi::Control) -> Light {
        if self.page_control(port) == Some(control.id.as_str()) {
            let pinned = self.devices.get(port).is_some_and(|d| d.pinned.is_some());
            return Light::new(Some(Color::White), !pinned, Motion::Solid);
        }
        let Some((conn, _)) = self.owner(port, Some(&control.id)) else {
            return Light::OFF;
        };
        let Some(mapping) = self.mapping_for(conn, port, Some(&control.id), control.key()) else {
            return Light::OFF;
        };
        if conn == SUITE {
            return self.suite_light(port, &control.id, &mapping);
        }
        let app = &self.apps[&conn];
        let Some(item) = app.catalog.get(&mapping.action) else {
            // Unknown action: kept in the map, shown unavailable (map §3), dark here.
            return Light::OFF;
        };
        // An object argument is for an app that named `object_arguments`; for any other it is kept in the
        // map, not routed by the page (map §3).
        let Some((argument, _)) = mapping_argument(&mapping, app.objects) else {
            return Light::OFF;
        };
        let key = (mapping.action.clone(), argument);
        let (state, asked) = app
            .states
            .get(&key)
            .cloned()
            .unwrap_or((ActionState::Available, None));
        let color = mapping.color.or(item.color).unwrap_or(Color::White);
        // The app may ask for its own light; a mapping's color still wins (map §2).
        match asked.as_ref().and_then(light_from) {
            Some(light) if light.is_off() => Light::OFF,
            // A mapping's color also replaces the app's exact one.
            Some(light) => Light::new(mapping.color.or(light.color), light.dim, light.motion)
                .with_rgb(light.rgb.filter(|_| mapping.color.is_none())),
            None => Light::for_state(state, color),
        }
    }

    /// Rebuilds devices, pages and lights from the apps, maps, ports and mode.
    fn recompute(&mut self) -> Vec<Out> {
        let mut out = Vec::new();
        // Devices: the present ports some connected app maps.
        let wanted: Vec<String> = self
            .present
            .iter()
            .filter(|p| self.apps.values().any(|a| self.device_map(a, p).is_some()))
            .cloned()
            .collect();
        let gone: Vec<String> = self
            .devices
            .keys()
            .filter(|p| !wanted.contains(p))
            .cloned()
            .collect();
        for port in gone {
            if let Some(mut d) = self.devices.remove(&port) {
                // No app maps it any more (the last one left): a whole frame off, effects included,
                // before the port closes.
                if let Some(board) = &mut d.board {
                    let off = board.blackout();
                    if !off.is_empty() {
                        out.push(Out::Midi(port.clone(), off));
                    }
                }
                out.push(Out::Close(port.clone()));
            }
            for app in self.apps.values_mut() {
                app.pages.remove(&port);
            }
            // No app maps it any more: what it taught is forgotten (§7.5, only while an app maps it).
            self.discovered.remove(&port);
        }
        for port in &wanted {
            if self.devices.contains_key(port) {
                continue;
            }
            let profile_id = self
                .apps_for(port)
                .first()
                .and_then(|c| self.device_map(&self.apps[c], port))
                .and_then(|m| m.profile.clone());
            let profile =
                profile_id.and_then(|id| self.profiles.iter().find(|p| p.id == id).cloned());
            let base = profile
                .as_ref()
                .map_or("midi", |p| p.id.as_str())
                .to_owned();
            let n = self.serial.entry(base.clone()).or_insert(0);
            *n += 1;
            let id = format!("{base}-{n}");
            let board = profile
                .clone()
                .filter(|p| p.feedback.is_some())
                .map(|p| LightBoard::new(p).with_batches(true));
            let face = board.as_ref().map(|b| Face::new(b.profile()));
            out.push(Out::Open(port.clone()));
            self.devices.insert(
                port.clone(),
                Device {
                    id,
                    // A device without a known profile reads with what it has taught so far (§7.1).
                    reader: Reader::new(
                        profile
                            .clone()
                            .or_else(|| self.discovered.get(port.as_str()).map(Discovery::profile)),
                    ),
                    profile,
                    board,
                    pinned: None,
                    page: None,
                    face,
                    base: BTreeMap::new(),
                    blocked: BTreeSet::new(),
                    mode_ok: true,
                    last_redraw: Some(self.now),
                    redraw_at: None,
                },
            );
            // Connect (map §1): init and every light off, and the mode queries (§4.2); the lights and the
            // frame of now come below.
            if let Some(board) = self.devices.get_mut(port).and_then(|d| d.board.as_mut()) {
                let mut fresh = board.forget();
                if let Some(f) = &board.profile().feedback {
                    fresh.extend(f.mode_queries());
                }
                if !fresh.is_empty() {
                    out.push(Out::Midi(port.clone(), fresh));
                }
            }
        }
        // Pages.
        let ports: Vec<String> = self.devices.keys().cloned().collect();
        for port in &ports {
            let pinned = self.devices[port].pinned;
            let page = self.page_for(port, pinned);
            let device = self.devices.get_mut(port).unwrap();
            if device.pinned.is_some() && device.pinned != page {
                device.pinned = None;
            }
            device.page = page;
            let id = device.id.clone();
            let is_pinned = device.pinned.is_some();
            for (conn, app) in self.apps.iter_mut().filter(|(c, _)| **c != SUITE) {
                let has = page == Some(*conn);
                let now = has.then_some(is_pinned);
                if now != app.pages.get(port).copied() {
                    match now {
                        Some(p) => app.pages.insert(port.clone(), p),
                        None => app.pages.remove(port),
                    };
                    // `pinned`: the page was pinned with the page control and `focus` does not move it (§5).
                    out.push(send(
                        *conn,
                        json!({"type":"page","page":has,"pinned":has && is_pinned,"device":id}),
                    ));
                }
            }
        }
        // Lights: the layers above the effects, then the effects under them (§4.1), only what changed.
        for port in &ports {
            let Some(profile) = self.devices[port]
                .board
                .as_ref()
                .map(|b| b.profile().clone())
            else {
                continue;
            };
            let page = self.devices[port].page;
            let page_control = self.page_control(port).map(str::to_owned);
            let mut base = BTreeMap::new();
            let mut blocked = BTreeSet::new();
            for control in profile.controls.iter().filter(|c| profile.is_lit(c)) {
                let light = self.light_for(port, control);
                // Another app's zone is never painted by an effect, even dark.
                let zone = matches!(self.owner(port, Some(&control.id)),
                    Some((conn, "zone")) if Some(conn) != page);
                if !light.is_off() || zone || page_control.as_deref() == Some(control.id.as_str()) {
                    blocked.insert(control.id.clone());
                }
                if !light.is_off() {
                    base.insert(control.id.clone(), light);
                }
            }
            let device = self.devices.get_mut(port).unwrap();
            device.base = base;
            device.blocked = blocked;
            out.extend(self.paint(port));
        }
        out.extend(self.announce_devices());
        out
    }

    /// A channel message from an open port: the actions it makes (§4).
    pub fn midi(&mut self, port: &str, bytes: [u8; 3], host_ns: u64) -> Vec<Out> {
        let Some(message) = Message::parse(&bytes) else {
            return Vec::new();
        };
        let Some(device) = self.devices.get_mut(port) else {
            return Vec::new();
        };
        // §4.2: a note or a CC of no control says the device left its mode. No action while it is out.
        if let Some(profile) = device
            .profile
            .as_ref()
            .filter(|p| p.feedback.as_ref().is_some_and(|f| f.mode.is_some()))
            && message.key.kind != KeyKind::PitchBend
            && !known(profile, message.key)
        {
            return self.mode_lost(port);
        }
        if !device.mode_ok {
            return Vec::new();
        }
        // Controller-map §7.1: a device without a known profile learns its controls as they are touched; a new
        // control, or one whose mode changed, maps again before this message is read.
        let mut out = Vec::new();
        if device.profile.is_none()
            && !self.software.contains(port)
            && !self.profiles.iter().any(|p| p.matches(port))
            && self
                .discovered
                .entry(port.to_owned())
                .or_default()
                .feed(message)
        {
            let profile = self.discovered[port].profile();
            if let Some(device) = self.devices.get_mut(port) {
                device.reader = Reader::new(Some(profile));
            }
            self.resolve_maps();
            out.extend(self.recompute());
        }
        let Some(device) = self.devices.get_mut(port) else {
            return out;
        };
        let readings = device.reader.read(message, host_ns / 1_000_000);
        let id = device.id.clone();
        for reading in readings {
            let control = reading.control.as_deref();
            if control.is_some() && control == self.page_control(port) {
                if reading.gesture == Gesture::Press {
                    out.extend(self.cycle_page(port));
                }
                continue;
            }
            let Some((conn, via)) = self.owner(port, control) else {
                continue;
            };
            let Some(mapping) = self.mapping_for(conn, port, control, reading.key) else {
                continue;
            };
            if conn == SUITE {
                if reading.gesture == Gesture::Press {
                    // Every press on the suite page leaves a line, so a lost one can be told apart from
                    // an app that did not come to the front.
                    out.push(Out::Log(format!(
                        "suite page: press {} on {port}: {}",
                        control.unwrap_or("?"),
                        mapping.action
                    )));
                    out.extend(self.suite_press(port, &mapping, control, host_ns));
                }
                continue;
            }
            let app = self.apps.get_mut(&conn).unwrap();
            let Some(item) = app.catalog.get(&mapping.action).cloned() else {
                continue;
            };
            // An object goes only to an app that named `object_arguments` (§4); otherwise the page does
            // not route it (map §3).
            let Some((argument_key, argument)) = mapping_argument(&mapping, app.objects) else {
                continue;
            };
            let mut message = Map::new();
            message.insert("type".into(), json!("action"));
            message.insert("action".into(), json!(mapping.action));
            if let Some(argument) = argument {
                message.insert("argument".into(), argument);
            }
            let mut coalesce = None;
            match (item.kind, reading.gesture) {
                (Kind::Trigger, gesture @ (Gesture::Press | Gesture::Release))
                    if item.momentary =>
                {
                    message.insert(
                        "value".into(),
                        json!(if gesture == Gesture::Press { 1.0 } else { 0.0 }),
                    );
                }
                (Kind::Trigger, Gesture::Press) => {}
                (Kind::Continuous, Gesture::Press) => {
                    let key = (mapping.action.clone(), argument_key.clone());
                    let on = !app.toggles.get(&key).copied().unwrap_or(false);
                    app.toggles.insert(key, on);
                    message.insert("value".into(), json!(if on { 1.0 } else { 0.0 }));
                }
                (Kind::Continuous, Gesture::Value(x)) => {
                    message.insert("value".into(), json!(x));
                    coalesce = Some(format!("{}\u{0}{}", mapping.action, control.unwrap_or("")));
                }
                (Kind::Continuous, Gesture::Step(d)) => {
                    message.insert("delta".into(), json!(d));
                }
                _ => continue,
            }
            message.insert("device".into(), json!(id));
            message.insert(
                "control".into(),
                control.map_or_else(|| json!(reading.key.label()), |c| json!(c)),
            );
            message.insert("via".into(), json!(via));
            message.insert("host_ns".into(), json!(host_ns));
            out.push(Out::Send {
                conn,
                message: Value::Object(message),
                coalesce,
            });
        }
        out
    }

    /// The page control (§5): each press pins the next app with a map; past the last one, the page
    /// follows the front again.
    fn cycle_page(&mut self, port: &str) -> Vec<Out> {
        let apps = self.page_apps(port);
        let Some(device) = self.devices.get(port) else {
            return Vec::new();
        };
        let after = |c: Option<Conn>| {
            c.and_then(|c| apps.iter().position(|a| *a == c))
                .map_or(0, |i| i + 1)
        };
        let next = match device.pinned {
            // From the front: the app after the one with the page, or the first.
            None => apps.get(after(device.page)).or(apps.first()).copied(),
            Some(p) => apps.get(after(Some(p))).copied(),
        };
        self.devices.get_mut(port).unwrap().pinned = next;
        self.recompute()
    }

    /// The software blink of every device that needs it.
    pub fn blink(&mut self, phase: bool) -> Vec<Out> {
        self.devices
            .iter()
            .filter_map(|(port, d)| {
                let b = d.board.as_ref()?.blink(phase);
                (!b.is_empty()).then(|| Out::Midi(port.clone(), b))
            })
            .collect()
    }

    /// §7: before stopping or updating, every light off and `released` to every app.
    pub fn release(&mut self) -> Vec<Out> {
        let mut out = Vec::new();
        for (port, d) in &mut self.devices {
            if let Some(board) = &mut d.board {
                let off = board.blackout();
                if !off.is_empty() {
                    out.push(Out::Midi(port.clone(), off));
                }
            }
            out.push(Out::Close(port.clone()));
        }
        self.devices.clear();
        for conn in self.apps.keys().filter(|c| **c != SUITE) {
            out.push(send(*conn, json!({"type":"released"})));
        }
        out
    }
}
