//! Pages inside an app (contract §11, a proposal): one controller, several layouts of the same app (a
//! DJ app's deck, mixer and FX; an editor's channel and master). Changing them is an action of the app's
//! own catalog, `surface.page.next`, `surface.page.previous` or `surface.page.<id>`, mapped like any
//! other; the page control of §5 still changes app.
//!
//! A page, or one mapping, may hold only with what is connected: `"when": "mixer"` shows it only if
//! something provides a mixer, `"unless": "mixer"` only if nothing does. Capabilities are the app's
//! names (a DJ controller's preset says it provides `mixer`); a list in `when` needs all of them, a list
//! in `unless` hides with any.
//!
//! Until the agent knows pages, the app resolves them: [`Pages`] says which page is shown and handles
//! the page actions, and [`PagedDeviceMap::device_map`] gives the plain map of §6 for the page shown, so
//! the app writes its `controllers/<profile>/<app>.json` again when the page changes (the agent reads it
//! again by file events).

use crate::{Item, Kind};
use nu9ve_midi::{DeviceMap, Mapping, Modes, Zone};
use serde::{Deserialize, Deserializer, Serialize};
use std::collections::BTreeSet;

pub const PAGE_NEXT: &str = "surface.page.next";
pub const PAGE_PREVIOUS: &str = "surface.page.previous";
/// `surface.page.<id>` goes to that page.
pub const PAGE_PREFIX: &str = "surface.page.";

/// A page action of the catalog, by its id.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PageAction<'a> {
    Next,
    Previous,
    Go(&'a str),
}

impl<'a> PageAction<'a> {
    pub fn parse(action: &'a str) -> Option<Self> {
        match action {
            PAGE_NEXT => Some(Self::Next),
            PAGE_PREVIOUS => Some(Self::Previous),
            _ => action
                .strip_prefix(PAGE_PREFIX)
                .filter(|id| !id.is_empty())
                .map(Self::Go),
        }
    }
}

/// The set of capabilities connected now (`mixer`).
pub type Capabilities = BTreeSet<String>;

fn one_or_many<'de, D: Deserializer<'de>>(d: D) -> Result<Vec<String>, D::Error> {
    #[derive(Deserialize)]
    #[serde(untagged)]
    enum OneOrMany {
        One(String),
        Many(Vec<String>),
    }
    Ok(match Option::<OneOrMany>::deserialize(d)? {
        None => Vec::new(),
        Some(OneOrMany::One(one)) => vec![one],
        Some(OneOrMany::Many(many)) => many,
    })
}

/// `when` and `unless` of a page or a mapping. Empty, it always holds.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Condition {
    #[serde(
        default,
        deserialize_with = "one_or_many",
        skip_serializing_if = "Vec::is_empty"
    )]
    pub when: Vec<String>,
    #[serde(
        default,
        deserialize_with = "one_or_many",
        skip_serializing_if = "Vec::is_empty"
    )]
    pub unless: Vec<String>,
}

impl Condition {
    pub fn when(capability: &str) -> Self {
        Self {
            when: vec![capability.to_owned()],
            unless: Vec::new(),
        }
    }

    pub fn unless(capability: &str) -> Self {
        Self {
            when: Vec::new(),
            unless: vec![capability.to_owned()],
        }
    }

    pub fn holds(&self, capabilities: &Capabilities) -> bool {
        self.when.iter().all(|c| capabilities.contains(c))
            && !self.unless.iter().any(|c| capabilities.contains(c))
    }
}

/// A mapping of §6 with its condition.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PagedMapping {
    #[serde(flatten)]
    pub mapping: Mapping,
    #[serde(flatten)]
    pub condition: Condition,
}

/// One page: its mappings replace the common ones of the same controls while it is shown.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Page {
    pub id: String,
    #[serde(default)]
    pub title: String,
    #[serde(flatten)]
    pub condition: Condition,
    #[serde(default)]
    pub mappings: Vec<PagedMapping>,
}

/// A device's map with pages: the shape the proposal adds to §6 (`pages`), and conditions on mappings.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PagedDeviceMap {
    #[serde(rename = "match")]
    pub matches: String,
    pub profile: Option<String>,
    /// The mappings of every page.
    #[serde(default)]
    pub mappings: Vec<PagedMapping>,
    #[serde(default)]
    pub pages: Vec<Page>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub zones: Vec<Zone>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub modes: Option<Modes>,
}

fn same(a: &Mapping, b: &Mapping) -> bool {
    (a.control.is_some() && a.control == b.control) || (a.key.is_some() && a.key == b.key)
}

impl PagedDeviceMap {
    /// The pages shown with these capabilities, in order.
    pub fn shown(&self, capabilities: &Capabilities) -> Vec<&Page> {
        self.pages
            .iter()
            .filter(|p| p.condition.holds(capabilities))
            .collect()
    }

    /// The plain map of §6 for one page (none: only the common mappings): the common mappings that hold,
    /// with those of the page that hold in place of the same controls. A page that is not shown adds
    /// nothing. This is what the agent reads today.
    pub fn device_map(&self, page: Option<&str>, capabilities: &Capabilities) -> DeviceMap {
        let page: Vec<&Mapping> = self
            .pages
            .iter()
            .filter(|p| Some(p.id.as_str()) == page && p.condition.holds(capabilities))
            .flat_map(|p| &p.mappings)
            .filter(|m| m.condition.holds(capabilities))
            .map(|m| &m.mapping)
            .collect();
        let mappings = self
            .mappings
            .iter()
            .filter(|m| m.condition.holds(capabilities))
            .map(|m| &m.mapping)
            .filter(|m| !page.iter().any(|p| same(m, p)))
            .chain(page.iter().copied())
            .cloned()
            .collect();
        DeviceMap {
            matches: self.matches.clone(),
            profile: self.profile.clone(),
            mappings,
            zones: self.zones.clone(),
            modes: self.modes.clone(),
        }
    }
}

/// Which page is shown, and the page actions. A page that goes away while shown gives way to the first
/// one shown; next and previous wrap around the pages shown.
#[derive(Clone, Debug, Default)]
pub struct Pages {
    pages: Vec<(String, Condition)>,
    capabilities: Capabilities,
    current: Option<String>,
}

impl Pages {
    pub fn new(pages: impl IntoIterator<Item = (String, Condition)>) -> Self {
        let mut out = Self {
            pages: pages.into_iter().collect(),
            capabilities: Capabilities::new(),
            current: None,
        };
        out.current = out.shown().first().map(|s| (*s).to_owned());
        out
    }

    pub fn of(map: &PagedDeviceMap) -> Self {
        Self::new(
            map.pages
                .iter()
                .map(|p| (p.id.clone(), p.condition.clone())),
        )
    }

    pub fn shown(&self) -> Vec<&str> {
        self.pages
            .iter()
            .filter(|(_, c)| c.holds(&self.capabilities))
            .map(|(id, _)| id.as_str())
            .collect()
    }

    pub fn current(&self) -> Option<&str> {
        self.current.as_deref()
    }

    pub fn capabilities(&self) -> &Capabilities {
        &self.capabilities
    }

    /// What is connected changed. True if the page shown changed (the one shown went away, or there was
    /// none and now there is).
    pub fn set_capabilities(&mut self, capabilities: Capabilities) -> bool {
        self.capabilities = capabilities;
        let shown = self.shown();
        let keep = self
            .current
            .as_deref()
            .filter(|c| shown.contains(c))
            .map(str::to_owned);
        let next = keep.or_else(|| shown.first().map(|s| (*s).to_owned()));
        let changed = next != self.current;
        self.current = next;
        changed
    }

    /// Goes to a page shown. True if it changed.
    pub fn go(&mut self, id: &str) -> bool {
        if !self.shown().contains(&id) || self.current.as_deref() == Some(id) {
            return false;
        }
        self.current = Some(id.to_owned());
        true
    }

    fn step(&mut self, step: isize) -> bool {
        let shown = self.shown();
        if shown.is_empty() {
            return false;
        }
        let at = self
            .current
            .as_deref()
            .and_then(|c| shown.iter().position(|s| *s == c))
            .map_or(-1, |i| i as isize);
        let next = shown[(at + step).rem_euclid(shown.len() as isize) as usize].to_owned();
        let changed = self.current.as_deref() != Some(next.as_str());
        self.current = Some(next);
        changed
    }

    /// A page action of the catalog. `None` if `action` is not one; else whether the page changed.
    pub fn act(&mut self, action: &str) -> Option<bool> {
        Some(match PageAction::parse(action)? {
            PageAction::Next => self.step(1),
            PageAction::Previous => self.step(-1),
            PageAction::Go(id) => self.go(id),
        })
    }

    /// The catalog items of the page actions, with the app's titles: next, previous and one per page.
    pub fn items(
        &self,
        group: &str,
        next: &str,
        previous: &str,
        titles: &[(&str, &str)],
    ) -> Vec<Item> {
        let mut out = vec![
            Item::trigger(PAGE_NEXT, next, group),
            Item::trigger(PAGE_PREVIOUS, previous, group),
        ];
        for (id, _) in &self.pages {
            let title = titles
                .iter()
                .find(|(i, _)| i == id)
                .map_or(id.as_str(), |(_, t)| t);
            out.push(Item {
                kind: Kind::Trigger,
                ..Item::trigger(&format!("{PAGE_PREFIX}{id}"), title, group)
            });
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn caps(names: &[&str]) -> Capabilities {
        names.iter().map(|s| (*s).to_owned()).collect()
    }

    fn grid() -> PagedDeviceMap {
        serde_json::from_value(json!({
            "match": "Launchpad Pro", "profile": "novation-launchpad-pro",
            "mappings": [
                {"control":"top-7","action":"surface.page.previous"},
                {"control":"top-8","action":"surface.page.next"},
                {"control":"bottom-1","action":"mixer.crossfader","argument":{"value":0.0},"unless":"mixer"},
                {"control":"bottom-1","action":"fx.beat_on","argument":{"unit":"a"},"when":"mixer"}
            ],
            "pages": [
                {"id":"deck","title":"Deck","unless":"mixer","mappings":[
                    {"control":"pad-1-1","action":"deck.play_pause","argument":{"deck":"a"}}]},
                {"id":"pads","title":"Pads","when":["mixer"],"mappings":[
                    {"control":"pad-1-1","action":"deck.hot_cue","argument":{"deck":"a","slot":1}},
                    {"control":"top-8","action":"sampler.trigger","argument":{"sample":1},"unless":"mixer"}]},
                {"id":"fx","title":"FX","mappings":[
                    {"key":{"kind":"note","channel":1,"number":"0x30"},"action":"fx.beat_on"}]}
            ]
        }))
        .unwrap()
    }

    #[test]
    fn conditions_read_one_or_many_and_hold_by_capability() {
        let c: Condition =
            serde_json::from_value(json!({"when":"mixer","unless":["a","b"]})).unwrap();
        assert_eq!(c.when, ["mixer"]);
        assert!(c.holds(&caps(&["mixer"])));
        assert!(!c.holds(&caps(&["mixer", "b"])));
        assert!(!c.holds(&caps(&[])));
        assert!(Condition::default().holds(&caps(&["anything"])));
        assert_eq!(
            serde_json::to_value(Condition::unless("mixer")).unwrap(),
            json!({"unless":["mixer"]})
        );
    }

    #[test]
    fn the_setup_decides_the_pages_and_a_gone_page_gives_way_to_the_first() {
        let map = grid();
        let mut pages = Pages::of(&map);
        assert_eq!(pages.shown(), ["deck", "fx"]);
        assert_eq!(pages.current(), Some("deck"));
        assert!(pages.set_capabilities(caps(&["mixer"])));
        assert_eq!(pages.shown(), ["pads", "fx"]);
        assert_eq!(pages.current(), Some("pads"));
        assert_eq!(pages.act(PAGE_NEXT), Some(true));
        assert_eq!(pages.current(), Some("fx"));
        // Unplugging the mixer keeps a page that is still shown.
        assert!(!pages.set_capabilities(caps(&[])));
        assert_eq!(pages.current(), Some("fx"));
    }

    #[test]
    fn next_and_previous_wrap_and_go_needs_a_page_shown() {
        let mut pages = Pages::of(&grid());
        assert_eq!(pages.act(PAGE_PREVIOUS), Some(true));
        assert_eq!(pages.current(), Some("fx"));
        assert_eq!(pages.act(PAGE_NEXT), Some(true));
        assert_eq!(pages.current(), Some("deck"));
        assert_eq!(
            pages.act("surface.page.pads"),
            Some(false),
            "not shown alone"
        );
        assert_eq!(pages.act("surface.page.fx"), Some(true));
        assert_eq!(pages.act("surface.page.fx"), Some(false));
        assert_eq!(pages.act("deck.play_pause"), None);
        assert_eq!(pages.act("surface.page."), None);
        let empty = &mut Pages::new([]);
        assert_eq!(empty.act(PAGE_NEXT), Some(false));
        assert_eq!(empty.current(), None);
    }

    #[test]
    fn the_plain_map_has_the_page_over_the_common_mappings_that_hold() {
        let map = grid();
        let alone = map.device_map(Some("deck"), &caps(&[]));
        let by = |m: &DeviceMap, control: &str| {
            m.mappings
                .iter()
                .find(|x| x.control.as_deref() == Some(control))
                .map(|x| (x.action.clone(), x.argument.clone()))
        };
        assert_eq!(by(&alone, "pad-1-1").unwrap().0, "deck.play_pause");
        assert_eq!(by(&alone, "bottom-1").unwrap().0, "mixer.crossfader");
        assert_eq!(alone.mappings.len(), 4);

        let mixer = map.device_map(Some("pads"), &caps(&["mixer"]));
        let (action, argument) = by(&mixer, "pad-1-1").unwrap();
        assert_eq!(action, "deck.hot_cue");
        assert_eq!(
            serde_json::to_value(argument).unwrap(),
            json!({"deck":"a","slot":1})
        );
        assert_eq!(by(&mixer, "bottom-1").unwrap().0, "fx.beat_on");
        // A page mapping that does not hold leaves the common one.
        assert_eq!(by(&mixer, "top-8").unwrap().0, PAGE_NEXT);

        // A page not shown adds nothing; a raw address replaces by address.
        assert!(by(&map.device_map(Some("pads"), &caps(&[])), "pad-1-1").is_none());
        let fx = map.device_map(Some("fx"), &caps(&[]));
        assert!(
            fx.mappings
                .iter()
                .any(|m| m.key.is_some() && m.action == "fx.beat_on")
        );
        // The plain map reads back as a map of §6.
        let file = json!({"schemaVersion":1,"enabled":true,"devices":[serde_json::to_value(&fx).unwrap()]});
        assert!(nu9ve_midi::MapFile::from_json(&file.to_string()).is_ok());
    }

    #[test]
    fn page_items_name_every_page() {
        let pages = Pages::of(&grid());
        let items = pages.items("Páginas", "Siguiente", "Anterior", &[("deck", "Deck")]);
        let ids: Vec<&str> = items.iter().map(|i| i.id.as_str()).collect();
        assert_eq!(
            ids,
            [
                PAGE_NEXT,
                PAGE_PREVIOUS,
                "surface.page.deck",
                "surface.page.pads",
                "surface.page.fx"
            ]
        );
        assert_eq!(items[2].title, "Deck");
        assert_eq!(items[3].title, "pads");
    }
}
