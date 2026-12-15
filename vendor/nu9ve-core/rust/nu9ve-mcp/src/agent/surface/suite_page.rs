//! nu9ve-surface-v1 §12: the suite page, read from `suitePage` of `controllers/suite.json`. Its actions are the
//! agent's own: open an installed app, send an action to an app (opening it hidden when it is closed) and set
//! a look. Pure: what to read, what each mapping means and how `fill` lays out the rest.

use nu9ve_midi::{Argument, Color, DeviceMap, Mapping, Profile};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::path::PathBuf;

pub const OPEN: &str = "suite.app.open";
pub const ACTION: &str = "suite.app.action";
pub const LOOK: &str = "suite.lights.look";
/// §12.3: how long a pressed action waits for its app to connect, in seconds.
pub const WAIT: f64 = 20.0;
/// §12.4: how long the control of a `suite.app.open` flashes after a press, in seconds: an app without a map
/// never connects, so its light cannot wait for it.
pub const ACK: f64 = 3.0;

/// An installed app the page can open (registry §10): its bundle and its own color, if it declares one.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InstalledApp {
    pub bundle: PathBuf,
    pub color: Option<Color>,
}

/// One device of the suite page: a map v1 entry and how to fill what it leaves free.
#[derive(Clone, Debug, PartialEq)]
pub struct PageDevice {
    pub map: DeviceMap,
    pub fill: Vec<Fill>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Fill {
    /// The installed apps no mapping opens: those of `order` first, in that order, then the rest in
    /// alphabetical order.
    Apps {
        order: Vec<String>,
        controls: Vec<String>,
    },
    /// The favorite looks of each app of `from`, in that order.
    Looks {
        from: Vec<String>,
        controls: Vec<String>,
    },
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct SuitePage {
    pub devices: Vec<PageDevice>,
}

fn strings(v: Option<&Value>) -> Option<Vec<String>> {
    v?.as_array()?
        .iter()
        .map(|s| s.as_str().map(str::to_owned))
        .collect()
}

fn fill_of(v: &Value) -> Option<Fill> {
    let controls = strings(v.get("controls"))?;
    match v.get("with")?.as_str()? {
        "apps" => Some(Fill::Apps {
            order: match v.get("order") {
                None => Vec::new(),
                o => strings(o)?,
            },
            controls,
        }),
        "looks" => Some(Fill::Looks {
            from: strings(v.get("from"))?,
            controls,
        }),
        _ => None,
    }
}

impl SuitePage {
    /// `suitePage`, or `None` when it is absent, off or not an object. A device that does not read is
    /// skipped, and so is a `fill` entry.
    pub fn from_value(v: Option<&Value>) -> Option<Self> {
        let o = v?.as_object()?;
        if o.get("enabled").and_then(Value::as_bool) == Some(false) {
            return None;
        }
        let devices = o
            .get("devices")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter_map(|d| {
                let mut entry = d.as_object()?.clone();
                let fill = entry.remove("fill");
                // The page has no zones nor modes: it is never in front of an app's zone (§12.1).
                entry.remove("zones");
                entry.remove("modes");
                let map: DeviceMap = serde_json::from_value(Value::Object(entry)).ok()?;
                let fill = fill
                    .as_ref()
                    .and_then(Value::as_array)
                    .into_iter()
                    .flatten()
                    .filter_map(fill_of)
                    .collect();
                Some(PageDevice { map, fill })
            })
            .collect();
        Some(Self { devices })
    }

    /// The apps whose looks the page shows: the agent reads their view of the lights library.
    pub fn look_apps(&self) -> BTreeSet<String> {
        let mut apps = BTreeSet::new();
        for d in &self.devices {
            for m in &d.map.mappings {
                if let Some(Action::Look { app, .. }) = Action::of(m) {
                    apps.insert(app);
                }
            }
            for f in &d.fill {
                if let Fill::Looks { from, .. } = f {
                    apps.extend(from.iter().filter(|a| valid_app(a)).cloned());
                }
            }
        }
        apps
    }
}

fn valid_app(name: &str) -> bool {
    super::super::suite::valid_app(name)
}

/// §12.2: a URL of the app's own scheme, never `file`, `http` nor `https`.
pub fn valid_url(url: &str) -> bool {
    if url.is_empty() || url.len() > 2048 || url.chars().any(|c| c.is_control() || c == ' ') {
        return false;
    }
    let Some((scheme, rest)) = url.split_once(':') else {
        return false;
    };
    let mut chars = scheme.chars();
    chars.next().is_some_and(|c| c.is_ascii_alphabetic())
        && chars.all(|c| c.is_ascii_alphanumeric() || "+.-".contains(c))
        && !rest.is_empty()
        && !["file", "http", "https"].contains(&scheme.to_ascii_lowercase().as_str())
}

/// What a mapping of the suite page does. `None`: another action or an argument outside its table, which
/// the agent ignores (the control stays dark).
#[derive(Clone, Debug, PartialEq)]
pub enum Action {
    Open {
        app: String,
        url: Option<String>,
        keys: Option<String>,
    },
    Send {
        app: String,
        action: String,
        argument: Option<Value>,
    },
    Look {
        app: String,
        look: String,
        transition: Option<Value>,
    },
}

impl Action {
    pub fn of(mapping: &Mapping) -> Option<Self> {
        let Some(Argument::Object(a)) = &mapping.argument else {
            return None;
        };
        let text = |k: &str| a.get(k).and_then(Value::as_str);
        let app = text("app").filter(|a| valid_app(a))?.to_owned();
        let allowed = |keys: &[&str]| a.keys().all(|k| keys.contains(&k.as_str()));
        match mapping.action.as_str() {
            OPEN if allowed(&["app", "url", "keys"]) => {
                let url = match a.get("url") {
                    None => None,
                    Some(Value::String(u)) if valid_url(u) => Some(u.clone()),
                    Some(_) => return None,
                };
                let keys = match a.get("keys") {
                    None => None,
                    Some(Value::String(k)) if super::keys::parse(k).is_some() => Some(k.clone()),
                    Some(_) => return None,
                };
                Some(Self::Open { app, url, keys })
            }
            ACTION if allowed(&["app", "action", "argument"]) => {
                let action = text("action").filter(|s| !s.is_empty() && s.len() <= 128)?;
                let argument = match a.get("argument") {
                    None | Some(Value::Null) => None,
                    Some(v @ (Value::String(_) | Value::Object(_))) => Some(v.clone()),
                    Some(_) => return None,
                };
                Some(Self::Send {
                    app,
                    action: action.to_owned(),
                    argument,
                })
            }
            LOOK if allowed(&["app", "look", "transition"]) => {
                let look = text("look").filter(|s| !s.is_empty())?.to_owned();
                let transition = match a.get("transition") {
                    None => None,
                    Some(v @ Value::String(_)) => Some(v.clone()),
                    Some(v @ Value::Number(n)) if n.as_u64().is_some_and(|ms| ms <= 600_000) => {
                        Some(v.clone())
                    }
                    Some(_) => return None,
                };
                Some(Self::Look {
                    app,
                    look,
                    transition,
                })
            }
            _ => None,
        }
    }

    pub fn app(&self) -> &str {
        match self {
            Self::Open { app, .. } | Self::Send { app, .. } | Self::Look { app, .. } => app,
        }
    }
}

/// A look as an app sees it in the lights library (lights §5): its favorites, in order, and every look it can
/// use with its pad color.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LookView {
    pub favorites: Vec<String>,
    pub colors: BTreeMap<String, Option<String>>,
}

/// What the agent does for a press of the suite page.
#[derive(Clone, Debug, PartialEq)]
pub enum Do {
    /// Opens an installed app: in front (`suite.app.open`), or hidden and in the background to give it an
    /// action when it connects (§12.3). `keys` go once it is in front.
    Open {
        app: String,
        bundle: PathBuf,
        url: Option<String>,
        keys: Option<String>,
        hidden: bool,
    },
    Look {
        app: String,
        look: String,
        transition: Option<Value>,
    },
}

/// An action of the page and its argument, before it has a control.
type Laid = (&'static str, Map<String, Value>);

fn mapping(control: &str, action: &str, argument: Map<String, Value>) -> Option<Mapping> {
    serde_json::from_value(json!({"control": control, "action": action, "argument": argument})).ok()
}

/// §12.2: the page of one port. The explicit mappings that read, then `fill` on the controls none of them
/// uses. Without a `profile`, the first profile that knows the port, so the page has lights.
pub fn resolve(
    device: &PageDevice,
    port: &str,
    profiles: &[Profile],
    installed: &BTreeMap<String, InstalledApp>,
    looks: &BTreeMap<String, LookView>,
) -> DeviceMap {
    let mut map = device.map.clone();
    if map.profile.is_none() {
        map.profile = profiles
            .iter()
            .find(|p| p.matches(port))
            .map(|p| p.id.clone());
    }
    map.mappings.retain(|m| Action::of(m).is_some());
    let mut used: BTreeSet<String> = map
        .mappings
        .iter()
        .filter_map(|m| m.control.clone())
        .collect();
    let actions: Vec<Action> = map.mappings.iter().filter_map(Action::of).collect();
    let mut opened: BTreeSet<String> = actions
        .iter()
        .filter_map(|a| match a {
            Action::Open { app, .. } => Some(app.clone()),
            _ => None,
        })
        .collect();
    let mut placed: BTreeSet<String> = actions
        .iter()
        .filter_map(|a| match a {
            Action::Look { look, .. } => Some(look.clone()),
            _ => None,
        })
        .collect();
    for fill in &device.fill {
        let (controls, items): (&Vec<String>, Vec<Laid>) = match fill {
            Fill::Apps { order, controls } => {
                let mut apps: Vec<&String> = Vec::new();
                for app in order.iter().chain(installed.keys()) {
                    if installed.contains_key(app) && !opened.contains(app) && !apps.contains(&app)
                    {
                        apps.push(app);
                    }
                }
                let items = apps
                    .into_iter()
                    .map(|app| {
                        let mut a = Map::new();
                        a.insert("app".into(), json!(app));
                        (OPEN, a)
                    })
                    .collect();
                (controls, items)
            }
            Fill::Looks { from, controls } => {
                let mut items = Vec::new();
                for app in from {
                    for look in looks
                        .get(app)
                        .map(|v| v.favorites.as_slice())
                        .unwrap_or(&[])
                    {
                        if placed.contains(look)
                            || items.iter().any(|(_, a): &Laid| a["look"] == *look)
                        {
                            continue;
                        }
                        let mut a = Map::new();
                        a.insert("app".into(), json!(app));
                        a.insert("look".into(), json!(look));
                        items.push((LOOK, a));
                    }
                }
                (controls, items)
            }
        };
        let free = controls
            .iter()
            .filter(|c| !used.contains(*c))
            .cloned()
            .collect::<Vec<_>>();
        for (control, (action, argument)) in free.into_iter().zip(items) {
            if let Some(m) = mapping(&control, action, argument) {
                match Action::of(&m) {
                    Some(Action::Open { app, .. }) => {
                        opened.insert(app);
                    }
                    Some(Action::Look { look, .. }) => {
                        placed.insert(look);
                    }
                    _ => {}
                }
                used.insert(control);
                map.mappings.push(m);
            }
        }
    }
    // §12.4: an app's control without its own color takes the app's (registry §10.1), so each app is told
    // apart on the page.
    for m in &mut map.mappings {
        if m.color.is_none()
            && let Some(Action::Open { app, .. }) = Action::of(m)
        {
            m.color = installed.get(&app).and_then(|a| a.color);
        }
    }
    map
}

#[cfg(test)]
mod tests {
    use super::*;

    fn m(v: Value) -> Mapping {
        serde_json::from_value(v).unwrap()
    }

    #[test]
    fn each_action_reads_its_own_argument_only() {
        assert_eq!(
            Action::of(&m(
                json!({"control":"left-1","action":OPEN,"argument":{"app":"demo"}})
            )),
            Some(Action::Open {
                app: "demo".into(),
                url: None,
                keys: None
            })
        );
        assert!(Action::of(&m(json!({"control":"left-1","action":OPEN,"argument":{"app":"demo","url":"demo://x","keys":"⌘⇧9"}}))).is_some());
        for bad in [
            json!({"control":"a","action":OPEN,"argument":{"app":"Demo"}}),
            json!({"control":"a","action":OPEN,"argument":{"app":"demo","url":"https://x.y"}}),
            json!({"control":"a","action":OPEN,"argument":{"app":"demo","url":"file:///etc"}}),
            json!({"control":"a","action":OPEN,"argument":{"app":"demo","keys":"hyper+k"}}),
            json!({"control":"a","action":OPEN,"argument":{"app":"demo","extra":1}}),
            json!({"control":"a","action":OPEN,"argument":"demo"}),
            json!({"control":"a","action":ACTION,"argument":{"app":"demo"}}),
            json!({"control":"a","action":ACTION,"argument":{"app":"demo","action":"x","argument":3}}),
            json!({"control":"a","action":LOOK,"argument":{"app":"demo","look":"x","transition":700000}}),
            json!({"control":"a","action":"suite.other","argument":{"app":"demo"}}),
        ] {
            assert_eq!(Action::of(&m(bad.clone())), None, "{bad}");
        }
    }

    #[test]
    fn fill_lays_apps_and_looks_on_the_free_controls() {
        let page = SuitePage::from_value(Some(&json!({"devices":[{"match":"Launchpad Pro","mappings":[
            {"control":"left-1","action":OPEN,"argument":{"app":"zeta"}},
            {"control":"pad-1-1","action":LOOK,"argument":{"app":"one","look":"warm"}},
            {"control":"left-3","action":"nonsense"}],
            "fill":[{"with":"apps","controls":["left-1","left-2","left-3"]},
                    {"with":"looks","from":["one","two"],"controls":["pad-1-1","pad-1-2","pad-1-3","pad-1-4"]}]}]})))
        .unwrap();
        assert_eq!(page.look_apps(), ["one", "two"].map(String::from).into());
        let installed = ["alpha", "beta", "zeta", "gamma"]
            .map(|a| {
                (
                    a.to_owned(),
                    InstalledApp {
                        bundle: PathBuf::from(format!("/Applications/{a}.app")),
                        color: (a == "beta").then_some(Color::Pink),
                    },
                )
            })
            .into();
        let view = |f: &[&str]| LookView {
            favorites: f.iter().map(|s| s.to_string()).collect(),
            colors: BTreeMap::new(),
        };
        let looks = [
            ("one".to_owned(), view(&["warm", "cold"])),
            ("two".to_owned(), view(&["cold", "night"])),
        ]
        .into();
        let map = resolve(
            &page.devices[0],
            "Launchpad Pro Standalone Port",
            &[],
            &installed,
            &looks,
        );
        let laid: Vec<(String, String)> = map
            .mappings
            .iter()
            .map(|m| {
                let a = Action::of(m).unwrap();
                let what = match a {
                    Action::Open { app, .. } => app,
                    Action::Look { look, .. } => look,
                    Action::Send { action, .. } => action,
                };
                (m.control.clone().unwrap(), what)
            })
            .collect();
        assert_eq!(
            laid,
            [
                ("left-1", "zeta"),
                ("pad-1-1", "warm"),
                ("left-2", "alpha"),
                ("left-3", "beta"),
                ("pad-1-2", "cold"),
                ("pad-1-3", "night")
            ]
            .map(|(c, w)| (c.to_owned(), w.to_owned()))
        );
        // §12.4: an app's control takes the app's own color; one without stays without.
        let color = |c: &str| {
            map.mappings
                .iter()
                .find(|m| m.control.as_deref() == Some(c))
                .and_then(|m| m.color)
        };
        assert_eq!(color("left-3"), Some(Color::Pink));
        assert_eq!(color("left-2"), None);
    }

    #[test]
    fn fill_puts_the_apps_of_order_first_then_the_rest_alphabetically() {
        let page = SuitePage::from_value(Some(
            &json!({"devices":[{"match":"Launchpad Pro","mappings":[
            {"control":"left-1","action":OPEN,"argument":{"app":"beta"}}],
            "fill":[{"with":"apps","order":["zeta","missing","beta","gamma","zeta"],
                     "controls":["left-1","left-2","left-3","left-4","bottom-1"]}]}]}),
        ))
        .unwrap();
        let installed = ["alpha", "beta", "delta", "gamma", "zeta"]
            .map(|a| {
                (
                    a.to_owned(),
                    InstalledApp {
                        bundle: PathBuf::from(format!("/Applications/{a}.app")),
                        color: None,
                    },
                )
            })
            .into();
        let map = resolve(
            &page.devices[0],
            "Launchpad Pro",
            &[],
            &installed,
            &BTreeMap::new(),
        );
        let laid: Vec<(String, String)> = map
            .mappings
            .iter()
            .map(|m| match Action::of(m).unwrap() {
                Action::Open { app, .. } => (m.control.clone().unwrap(), app),
                other => panic!("{other:?}"),
            })
            .collect();
        // An app of `order` that is not installed, already opened by a mapping or repeated is skipped.
        assert_eq!(
            laid,
            [
                ("left-1", "beta"),
                ("left-2", "zeta"),
                ("left-3", "gamma"),
                ("left-4", "alpha"),
                ("bottom-1", "delta")
            ]
            .map(|(c, w)| (c.to_owned(), w.to_owned()))
        );
        // An `order` that is not a list of names drops its fill entry, like any fill that does not read.
        let bad = SuitePage::from_value(Some(&json!({"devices":[{"match":"Launchpad Pro",
            "fill":[{"with":"apps","order":"zeta","controls":["left-1"]}]}]})))
        .unwrap();
        assert!(bad.devices[0].fill.is_empty());
    }

    #[test]
    fn an_absent_or_switched_off_page_is_none() {
        assert_eq!(SuitePage::from_value(None), None);
        assert_eq!(
            SuitePage::from_value(Some(&json!({"enabled":false,"devices":[]}))),
            None
        );
        assert_eq!(SuitePage::from_value(Some(&json!(3))), None);
    }
}
