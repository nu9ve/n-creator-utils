//! §5: the library of looks, transitions and mixed groups, in three layers under `nu9ve/lights/`:
//! `suite.json`, `<app>.json` and `<profile>/<app>.json`. The agent is the only writer; apps keep ids.

use crate::id::{self, Kind};
use crate::state::State;
use serde_json::{Value, json};

pub const MAX_FILE: usize = 256 * 1024;
pub const MAX_TRANSITION_MS: u64 = 600_000;

#[derive(Clone, Debug, PartialEq)]
pub struct Transition {
    pub id: String,
    pub title: String,
    pub ms: u32,
}

/// Always there, not in any file: «Corte», «Rápida» and «Lenta».
pub fn builtin_transitions() -> Vec<Transition> {
    [
        ("cut", "Corte", 0),
        ("fast", "Rápida", 300),
        ("slow", "Lenta", 3000),
    ]
    .into_iter()
    .map(|(id, title, ms)| Transition {
        id: id.into(),
        title: title.into(),
        ms,
    })
    .collect()
}

/// The default transition of a look without one, and of a release (§6).
pub const DEFAULT_TRANSITION: &str = "fast";
pub const DEFAULT_RELEASE: &str = "slow";

#[derive(Clone, Debug, PartialEq)]
pub enum Body {
    /// A scene the bridge keeps, recalled by id.
    Scene(String),
    /// States by target, in order: a later one wins over an earlier one for the same fixture.
    States(Vec<(String, State)>),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Look {
    pub id: String,
    pub title: String,
    pub color: Option<String>,
    pub transition: Option<String>,
    pub origin: Option<String>,
    pub body: Body,
    /// The look as written, to give back to the apps.
    pub json: Value,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SuiteGroup {
    pub id: String,
    pub title: String,
    pub members: Vec<String>,
}

/// §6.1: what the agent does while this machine records (nu9ve-recording-v1): a look of the suite, the
/// transition to put it and the one to give back what each light showed.
#[derive(Clone, Debug, PartialEq)]
pub struct RecordingTrigger {
    pub look: String,
    /// An id of a transition or milliseconds; `None` is the look's own, or `fast`.
    pub transition: Option<Value>,
    /// The same for the release; `None` is `slow`.
    pub release: Option<Value>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Selection {
    pub show: Vec<String>,
    pub favorites: Vec<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Layer {
    Suite,
    App,
    Profile,
}

impl Layer {
    pub fn as_str(self) -> &'static str {
        match self {
            Layer::Suite => "suite",
            Layer::App => "app",
            Layer::Profile => "profile",
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Doc {
    pub layer: Layer,
    pub app: Option<String>,
    pub looks: Vec<Look>,
    pub transitions: Vec<Transition>,
    pub groups: Vec<SuiteGroup>,
    pub selection: Option<Selection>,
    /// Only in the suite layer (§6.1).
    pub recording: Option<RecordingTrigger>,
}

impl Doc {
    pub fn empty(layer: Layer, app: Option<&str>) -> Self {
        Doc {
            layer,
            app: app.map(str::to_owned),
            looks: Vec::new(),
            transitions: Vec::new(),
            groups: Vec::new(),
            selection: None,
            recording: None,
        }
    }
}

fn text_ok(v: &Value, longest: usize) -> bool {
    v.as_str().is_some_and(|s| {
        let n = s.chars().count();
        (1..=longest).contains(&n) && !s.chars().any(char::is_control)
    })
}

fn name(v: &Value) -> bool {
    v.as_str().is_some_and(id::name_ok)
}

fn color_ok(v: &Value) -> bool {
    v.as_str().is_some_and(|s| {
        s.len() == 7
            && s.starts_with('#')
            && s[1..]
                .bytes()
                .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
    })
}

/// A look from JSON, or its problem.
pub fn look(v: &Value) -> Result<Look, &'static str> {
    if !v.is_object() {
        return Err("bad_look");
    }
    if !name(&v["id"]) {
        return Err("bad_look_id");
    }
    if !text_ok(&v["title"], 64) {
        return Err("bad_title");
    }
    if v.get("color").is_some_and(|c| !color_ok(c)) {
        return Err("bad_color");
    }
    if v.get("transition").is_some_and(|t| !name(t)) {
        return Err("bad_transition");
    }
    if let Some(origin) = v.get("origin") {
        let ok =
            origin
                .as_str()
                .and_then(|o| o.split_once(':'))
                .is_some_and(|(layer, reference)| {
                    (layer == "suite" || id::app_ok(layer)) && id::name_ok(reference)
                });
        if !ok {
            return Err("bad_origin");
        }
    }
    let body = match (v.get("scene"), v.get("states")) {
        (Some(scene), None) => {
            let scene = scene.as_str().filter(|s| id::kind(s) == Some(Kind::Scene));
            Body::Scene(scene.ok_or("bad_scene")?.to_owned())
        }
        (None, Some(states)) => {
            let list = states
                .as_array()
                .filter(|a| (1..=64).contains(&a.len()))
                .ok_or("bad_states")?;
            let mut out = Vec::new();
            for entry in list {
                let ok = entry.as_object().is_some_and(|m| {
                    m.len() == 2 && m.contains_key("target") && m.contains_key("state")
                });
                if !ok {
                    return Err("bad_states");
                }
                let target = entry["target"]
                    .as_str()
                    .filter(|t| id::kind(t).is_some_and(Kind::is_target))
                    .ok_or("bad_target")?;
                out.push((target.to_owned(), State::parse(&entry["state"])?));
            }
            Body::States(out)
        }
        _ => return Err("scene_or_states"),
    };
    let opt = |k: &str| v[k].as_str().map(str::to_owned);
    Ok(Look {
        id: opt("id").unwrap_or_default(),
        title: opt("title").unwrap_or_default(),
        color: opt("color"),
        transition: opt("transition"),
        origin: opt("origin"),
        body,
        json: v.clone(),
    })
}

fn transition(v: &Value) -> Result<Transition, &'static str> {
    if !v.is_object() || !name(&v["id"]) {
        return Err("bad_transition");
    }
    if !text_ok(&v["title"], 64) {
        return Err("bad_title");
    }
    let ms = v["ms"]
        .as_u64()
        .filter(|ms| *ms <= MAX_TRANSITION_MS)
        .ok_or("bad_ms")?;
    let id = v["id"].as_str().unwrap_or_default();
    if builtin_transitions().iter().any(|b| b.id == id) {
        return Err("builtin_transition");
    }
    Ok(Transition {
        id: id.to_owned(),
        title: v["title"].as_str().unwrap_or_default().to_owned(),
        ms: u32::try_from(ms).map_err(|_| "bad_ms")?,
    })
}

fn group(v: &Value) -> Result<SuiteGroup, &'static str> {
    let id = v["id"]
        .as_str()
        .filter(|i| id::kind(i) == Some(Kind::Group))
        .ok_or("bad_group")?;
    if !text_ok(&v["title"], 64) {
        return Err("bad_title");
    }
    let members = v["members"]
        .as_array()
        .filter(|m| (1..=128).contains(&m.len()))
        .ok_or("bad_members")?;
    let mut out: Vec<String> = Vec::new();
    for m in members {
        let m = m
            .as_str()
            .filter(|m| id::kind(m) == Some(Kind::Fixture))
            .ok_or("bad_members")?;
        if out.iter().any(|o| o == m) {
            return Err("bad_members");
        }
        out.push(m.to_owned());
    }
    Ok(SuiteGroup {
        id: id.to_owned(),
        title: v["title"].as_str().unwrap_or_default().to_owned(),
        members: out,
    })
}

fn transition_ref(v: Option<&Value>) -> Result<Option<Value>, &'static str> {
    match v {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(t)) if id::name_ok(t) => Ok(Some(json!(t))),
        Some(n) if n.as_u64().is_some_and(|ms| ms <= MAX_TRANSITION_MS) => Ok(Some(n.clone())),
        Some(_) => Err("bad_recording"),
    }
}

/// §6.1: `{"look", "transition"?, "release"?}`, with a look that the same file has.
fn recording(v: &Value, looks: &[Look]) -> Result<RecordingTrigger, &'static str> {
    let m = v.as_object().ok_or("bad_recording")?;
    if m.keys()
        .any(|k| !matches!(k.as_str(), "look" | "transition" | "release"))
    {
        return Err("bad_recording");
    }
    let look = m
        .get("look")
        .and_then(Value::as_str)
        .filter(|l| id::name_ok(l))
        .ok_or("bad_recording")?;
    if !looks.iter().any(|l| l.id == look) {
        return Err("unknown_recording_look");
    }
    Ok(RecordingTrigger {
        look: look.to_owned(),
        transition: transition_ref(m.get("transition"))?,
        release: transition_ref(m.get("release"))?,
    })
}

fn ids(v: &Value) -> Result<Vec<String>, &'static str> {
    let list = v
        .as_array()
        .filter(|a| a.len() <= 256)
        .ok_or("bad_selection")?;
    let mut out: Vec<String> = Vec::new();
    for i in list {
        let i = i
            .as_str()
            .filter(|i| id::name_ok(i))
            .ok_or("bad_selection")?;
        if out.iter().any(|o| o == i) {
            return Err("bad_selection");
        }
        out.push(i.to_owned());
    }
    Ok(out)
}

/// §5: a library file of `layer` (for an app or a profile, of `app`), or its problem.
pub fn parse(text: &[u8], layer: Layer, app: Option<&str>) -> Result<Doc, &'static str> {
    if text.len() > MAX_FILE {
        return Err("too_large");
    }
    let v: Value = serde_json::from_slice(text).map_err(|_| "not_json")?;
    let Some(map) = v.as_object() else {
        return Err("not_object");
    };
    if v["contract"] != crate::CONTRACT {
        return Err("unknown_contract");
    }
    if v["layer"] != layer.as_str() {
        return Err("bad_layer");
    }
    if layer != Layer::Suite && v["app"].as_str() != app {
        return Err("bad_app");
    }
    let allowed: &[&str] = match layer {
        Layer::Suite => &[
            "contract",
            "layer",
            "looks",
            "transitions",
            "groups",
            "recording",
        ],
        _ => &[
            "contract",
            "layer",
            "looks",
            "transitions",
            "app",
            "selection",
        ],
    };
    if map.keys().any(|k| !allowed.contains(&k.as_str())) {
        return Err("unknown_field");
    }
    let empty = json!([]);
    let looks = map
        .get("looks")
        .unwrap_or(&empty)
        .as_array()
        .filter(|l| l.len() <= 256)
        .ok_or("bad_looks")?;
    let looks: Vec<Look> = looks.iter().map(look).collect::<Result<_, _>>()?;
    for (i, l) in looks.iter().enumerate() {
        if looks[..i].iter().any(|o| o.id == l.id) {
            return Err("duplicate_look");
        }
    }
    let transitions = map
        .get("transitions")
        .unwrap_or(&empty)
        .as_array()
        .filter(|l| l.len() <= 64)
        .ok_or("bad_transitions")?;
    let transitions: Vec<Transition> = transitions
        .iter()
        .map(transition)
        .collect::<Result<_, _>>()?;
    for (i, t) in transitions.iter().enumerate() {
        if transitions[..i].iter().any(|o| o.id == t.id) {
            return Err("duplicate_transition");
        }
    }
    let groups = match map.get("groups") {
        None => Vec::new(),
        Some(Value::Array(g)) => g.iter().map(group).collect::<Result<_, _>>()?,
        Some(_) => return Err("bad_group"),
    };
    for (i, g) in groups.iter().enumerate() {
        if groups[..i].iter().any(|o| o.id == g.id) {
            return Err("duplicate_group");
        }
    }
    let recording = match map.get("recording") {
        None | Some(Value::Null) => None,
        Some(r) => Some(recording(r, &looks)?),
    };
    let selection = match map.get("selection") {
        None => None,
        Some(s) => {
            let m = s.as_object().ok_or("bad_selection")?;
            if m.keys().any(|k| k != "show" && k != "favorites") {
                return Err("bad_selection");
            }
            Some(Selection {
                show: ids(m.get("show").unwrap_or(&empty))?,
                favorites: ids(m.get("favorites").unwrap_or(&empty))?,
            })
        }
    };
    Ok(Doc {
        layer,
        app: v["app"].as_str().map(str::to_owned),
        looks,
        transitions,
        groups,
        selection,
        recording,
    })
}

impl Doc {
    /// The file as the agent writes it.
    pub fn to_json(&self) -> Value {
        let mut v = json!({"contract": crate::CONTRACT, "layer": self.layer.as_str()});
        if let Some(app) = &self.app {
            v["app"] = json!(app);
        }
        v["looks"] = Value::Array(self.looks.iter().map(|l| l.json.clone()).collect());
        if !self.transitions.is_empty() {
            v["transitions"] = Value::Array(
                self.transitions
                    .iter()
                    .map(|t| json!({"id": t.id, "title": t.title, "ms": t.ms}))
                    .collect(),
            );
        }
        if self.layer == Layer::Suite && !self.groups.is_empty() {
            v["groups"] = Value::Array(
                self.groups
                    .iter()
                    .map(|g| json!({"id": g.id, "title": g.title, "members": g.members}))
                    .collect(),
            );
        }
        if let Some(s) = &self.selection {
            v["selection"] = json!({"show": s.show, "favorites": s.favorites});
        }
        if let Some(r) = self
            .recording
            .as_ref()
            .filter(|_| self.layer == Layer::Suite)
        {
            let mut t = json!({"look": r.look});
            if let Some(x) = &r.transition {
                t["transition"] = x.clone();
            }
            if let Some(x) = &r.release {
                t["release"] = x.clone();
            }
            v["recording"] = t;
        }
        v
    }
}

/// What an app shows in a profile (§5), and how it finds a look by id.
#[derive(Clone, Debug, PartialEq)]
pub struct View {
    pub favorites: Vec<String>,
    pub own: Vec<String>,
    pub chosen: Vec<String>,
    pub suite: Vec<String>,
    pub missing: Vec<String>,
    /// Every look the app can use, by id, with the layer it comes from (`suite` or `app`).
    pub looks: Vec<(Layer, Look)>,
    pub transitions: Vec<Transition>,
}

impl View {
    pub fn look(&self, id: &str) -> Option<&Look> {
        self.looks.iter().find(|(_, l)| l.id == id).map(|(_, l)| l)
    }

    pub fn transition(&self, id: &str) -> Option<&Transition> {
        self.transitions.iter().find(|t| t.id == id)
    }

    pub fn to_json(&self) -> Value {
        let looks: Vec<Value> = self
            .looks
            .iter()
            .map(|(layer, l)| {
                let mut v = l.json.clone();
                v["layer"] = json!(layer.as_str());
                v
            })
            .collect();
        json!({"favorites": self.favorites, "own": self.own, "chosen": self.chosen,
            "suite": self.suite, "missing": self.missing, "looks": looks,
            "transitions": self.transitions.iter().map(|t| json!({"id": t.id, "title": t.title, "ms": t.ms})).collect::<Vec<_>>()})
    }
}

/// §5: the app's own looks (the profile's replace them by id and add theirs after), its selection (the
/// profile's replaces it whole), and the suite's. Unknown ids in a selection are left out and listed.
pub fn resolve(suite: Option<&Doc>, app: Option<&Doc>, profile: Option<&Doc>) -> View {
    let suite_looks: Vec<Look> = suite.map(|s| s.looks.clone()).unwrap_or_default();
    let mut own: Vec<Look> = app.map(|a| a.looks.clone()).unwrap_or_default();
    for l in profile.map(|p| p.looks.as_slice()).unwrap_or_default() {
        match own.iter_mut().find(|o| o.id == l.id) {
            Some(o) => *o = l.clone(),
            None => own.push(l.clone()),
        }
    }
    let selection = profile
        .and_then(|p| p.selection.clone())
        .or_else(|| app.and_then(|a| a.selection.clone()))
        .unwrap_or_default();
    let mut looks: Vec<(Layer, Look)> = suite_looks
        .iter()
        .filter(|s| !own.iter().any(|o| o.id == s.id))
        .map(|l| (Layer::Suite, l.clone()))
        .collect();
    looks.extend(own.iter().map(|l| (Layer::App, l.clone())));
    let layer_of = |id: &str| looks.iter().find(|(_, l)| l.id == id).map(|(k, _)| *k);
    let mut missing: Vec<String> = selection
        .favorites
        .iter()
        .chain(&selection.show)
        .filter(|i| layer_of(i).is_none())
        .cloned()
        .collect();
    missing.sort();
    missing.dedup();
    let favorites: Vec<String> = selection
        .favorites
        .iter()
        .filter(|i| layer_of(i).is_some())
        .cloned()
        .collect();
    let chosen: Vec<String> = selection
        .show
        .iter()
        .filter(|i| layer_of(i) == Some(Layer::Suite) && !favorites.contains(i))
        .cloned()
        .collect();
    let rest: Vec<String> = suite_looks
        .iter()
        .map(|l| l.id.clone())
        .filter(|i| {
            !favorites.contains(i) && !chosen.contains(i) && !own.iter().any(|o| &o.id == i)
        })
        .collect();
    let mut transitions = builtin_transitions();
    transitions.extend(suite.map(|s| s.transitions.clone()).unwrap_or_default());
    for t in app
        .map(|a| a.transitions.as_slice())
        .unwrap_or_default()
        .iter()
        .chain(
            profile
                .map(|p| p.transitions.as_slice())
                .unwrap_or_default(),
        )
    {
        transitions.retain(|x| x.id != t.id);
        transitions.push(t.clone());
    }
    View {
        favorites: favorites.clone(),
        own: own
            .iter()
            .map(|l| l.id.clone())
            .filter(|i| !favorites.contains(i))
            .collect(),
        chosen,
        suite: rest,
        missing,
        looks,
        transitions,
    }
}
