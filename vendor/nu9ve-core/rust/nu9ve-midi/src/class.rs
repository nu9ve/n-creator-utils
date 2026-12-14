//! Device classes, roles and the default map (contracts/nu9ve-controller-map-v1.md §7): any controller works in
//! any app without a hand-made map. Three layers, the first that maps a control wins: the app's entry for the
//! device (its factory map, and what the person edits or learns), its entry for the device's class (by role),
//! and the default logic (faders and knobs to the catalog's continuous actions in order, buttons and pads to
//! its triggers). A device without a profile is read by [`Discovery`] from what it sends. Port of
//! `MIDIClass.swift` in `Nu9veMIDI`; both pass `data/midi/class-vectors-v1.json`.

use crate::{
    Address, Argument, Color, Control, DeviceMap, Key, Kind, MapFile, Mapping, Message, Mode,
    Profile, input::Encoding,
};
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;

/// The action that leaves a control with nothing and hides it from the layers below.
pub const NONE: &str = "surface.none";
/// The id of a profile [`Discovery`] builds.
pub const DISCOVERED: &str = "discovered";

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum DeviceClass {
    /// A grid of pads with buttons around it (Launchpad, APC mini).
    Grid,
    /// A DJ controller with its own mixer: decks, channel faders, crossfader, jogs.
    Dj,
    /// A keyboard: notes, and often pitch bend, a wheel, knobs and pads.
    Keys,
    /// A bank of faders, knobs and buttons (nanoKONTROL).
    Mixer,
    /// Anything else, and the class that stands for any device in a map.
    Generic,
}

impl DeviceClass {
    pub fn name(self) -> &'static str {
        match self {
            Self::Grid => "grid",
            Self::Dj => "dj",
            Self::Keys => "keys",
            Self::Mixer => "mixer",
            Self::Generic => "generic",
        }
    }
}

/// How the default logic uses a control.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Use {
    Continuous,
    Relative,
    Trigger,
}

fn use_of(control: &Control) -> Use {
    match control.mode {
        Mode::Absolute => Use::Continuous,
        Mode::Relative { .. } => Use::Relative,
        Mode::Button => Use::Trigger,
        Mode::Auto if control.kind == Kind::Note => Use::Trigger,
        Mode::Auto => Use::Continuous,
    }
}

/// A modifier: never given an action by the default logic.
fn is_shift(control: &Control) -> bool {
    control
        .role
        .as_deref()
        .is_some_and(|r| r == "shift" || r.ends_with("-shift"))
}

/// The class a profile without `class` suggests (§7.1), in this order: a deck or a crossfader is `dj`; 16
/// buttons on the face are `grid`; pitch bend, or notes over two octaves on one channel, are `keys`; eight
/// continuous controls, or four and no fewer than buttons, are `mixer`; anything else is `generic`.
pub fn detect(profile: &Profile) -> DeviceClass {
    let primary: Vec<&Control> = profile
        .controls
        .iter()
        .filter(|c| c.mirror_of.is_none() && c.identified)
        .collect();
    if primary.iter().any(|c| {
        c.role
            .as_deref()
            .is_some_and(|r| r.starts_with("deck-") || r == "crossfader")
    }) {
        return DeviceClass::Dj;
    }
    let buttons = primary.iter().filter(|c| use_of(c) == Use::Trigger).count();
    let on_face = primary
        .iter()
        .filter(|c| use_of(c) == Use::Trigger && c.grid.is_some())
        .count();
    if on_face >= 16 {
        return DeviceClass::Grid;
    }
    let span = (0..16u8)
        .filter_map(|channel| {
            let notes = primary
                .iter()
                .filter(|c| c.kind == Kind::Note && c.key().channel == channel)
                .map(|c| c.number);
            let (lo, hi) = notes.fold((u8::MAX, 0), |(lo, hi), n| (lo.min(n), hi.max(n)));
            (lo <= hi).then(|| hi - lo)
        })
        .max()
        .unwrap_or(0);
    if primary.iter().any(|c| c.kind == Kind::PitchBend) || span >= 24 {
        return DeviceClass::Keys;
    }
    let continuous = primary.len() - buttons;
    if continuous >= 8 || (continuous >= 4 && continuous >= buttons) {
        return DeviceClass::Mixer;
    }
    DeviceClass::Generic
}

/// What a control without a profile has sent so far.
#[derive(Clone, Debug)]
struct Found {
    key: Key,
    count: u32,
    /// Only 0 and 127 so far.
    binary: bool,
    /// Only values a relative encoder sends: near 0 and 127 (two's complement), or near 64 (offset 64).
    twos: bool,
    offset: bool,
    last: u16,
    /// The same value twice in a row: an absolute control never does it, an encoder does.
    repeated: bool,
}

impl Found {
    fn mode(&self) -> Mode {
        match self.key.kind {
            Kind::Note => Mode::Button,
            Kind::PitchBend => Mode::Absolute,
            Kind::Cc if self.repeated && self.twos => Mode::Relative {
                encoding: Encoding::TwosComplement,
            },
            Kind::Cc if self.repeated && self.offset => Mode::Relative {
                encoding: Encoding::Offset64,
            },
            Kind::Cc if self.binary => Mode::Button,
            Kind::Cc => Mode::Absolute,
        }
    }
}

/// Bounds a live session, like the explorer: 16 × 128 × 2 + 16 keys.
const MAX_FOUND: usize = 16 * 128 * 2 + 16;

/// Builds a profile from what a device without one sends (§7.1), in the order its controls are first
/// touched: `note-1-60`, `cc-1-7`, `pitch-bend-1` (channel from 1, number in decimal). A note is a button; a
/// CC is a button while it only sends 0 and 127, a relative encoder once it repeats a value near 0 and 127
/// or near 64, and absolute otherwise. Channel pressure and the clock are not channel messages here.
#[derive(Clone, Debug, Default)]
pub struct Discovery {
    found: Vec<Found>,
}

impl Discovery {
    pub fn new() -> Self {
        Self::default()
    }

    /// Feeds one message. True when the profile changed: a new control, or one whose mode changed.
    pub fn feed(&mut self, message: Message) -> bool {
        let value = message.value;
        if let Some(found) = self.found.iter_mut().find(|f| f.key == message.key) {
            let before = found.mode();
            found.count += 1;
            found.repeated |= value == found.last;
            found.last = value;
            found.binary &= value == 0 || value == 127;
            found.twos &= (1..=15).contains(&value) || (113..=127).contains(&value);
            found.offset &= (49..=79).contains(&value) && value != 64;
            return found.mode() != before;
        }
        if self.found.len() >= MAX_FOUND {
            return false;
        }
        self.found.push(Found {
            key: message.key,
            count: 1,
            binary: value == 0 || value == 127,
            twos: (1..=15).contains(&value) || (113..=127).contains(&value),
            offset: (49..=79).contains(&value) && value != 64,
            last: value,
            repeated: false,
        });
        true
    }

    pub fn is_empty(&self) -> bool {
        self.found.is_empty()
    }

    pub fn clear(&mut self) {
        self.found.clear();
    }

    /// The profile so far: id [`DISCOVERED`], its class deduced, its controls in the order they were touched.
    pub fn profile(&self) -> Profile {
        let controls = self
            .found
            .iter()
            .map(|f| {
                let channel = f.key.channel + 1;
                let (id, label) = match f.key.kind {
                    Kind::Note => (
                        format!("note-{channel}-{}", f.key.number),
                        format!("CH {channel} · NOTE 0x{:02X}", f.key.number),
                    ),
                    Kind::Cc => (
                        format!("cc-{channel}-{}", f.key.number),
                        format!("CH {channel} · CC 0x{:02X}", f.key.number),
                    ),
                    Kind::PitchBend => (
                        format!("pitch-bend-{channel}"),
                        format!("CH {channel} · PITCH BEND"),
                    ),
                };
                Control {
                    id,
                    label,
                    kind: f.key.kind,
                    channel,
                    number: f.key.number,
                    lsb: None,
                    mode: f.mode(),
                    deadband: None,
                    verified: true,
                    identified: true,
                    evidence: None,
                    mirror_of: None,
                    lit: None,
                    grid: None,
                    role: None,
                }
            })
            .collect();
        let mut profile = Profile {
            schema_version: 1,
            id: DISCOVERED.to_owned(),
            name: String::new(),
            vendor: String::new(),
            ports: Vec::new(),
            evidence: "Discovered from what the device sent.".to_owned(),
            notes: Vec::new(),
            controls,
            feedback: None,
            layout: None,
            page_control: None,
            class: None,
        };
        profile.class = Some(detect(&profile));
        profile
    }
}

/// One argument of a catalog action, as surface's `hello` lists it.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CatalogArgument {
    pub value: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ItemKind {
    #[default]
    Trigger,
    Continuous,
}

/// What the default logic needs of a catalog action (surface §4 `catalog`, in the app's order).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CatalogItem {
    pub id: String,
    #[serde(default)]
    pub kind: ItemKind,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub arguments: Vec<CatalogArgument>,
}

impl CatalogItem {
    pub fn trigger(id: &str) -> Self {
        Self {
            id: id.to_owned(),
            kind: ItemKind::Trigger,
            arguments: Vec::new(),
        }
    }

    pub fn continuous(id: &str) -> Self {
        Self {
            id: id.to_owned(),
            kind: ItemKind::Continuous,
            arguments: Vec::new(),
        }
    }
}

/// A mapping by role, for every device of a class.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ClassMapping {
    pub role: String,
    pub action: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub argument: Option<Argument>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub color: Option<Color>,
}

fn yes() -> bool {
    true
}

fn is_true(b: &bool) -> bool {
    *b
}

/// An app's map for a class of device (§7.3). `generic` stands for any device without an entry of its own.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ClassEntry {
    pub class: DeviceClass,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub mappings: Vec<ClassMapping>,
    /// The default logic fills what is left. On unless `false`.
    #[serde(default = "yes", skip_serializing_if = "is_true")]
    pub auto: bool,
}

/// Which layer a control's action came from: the configurator says «aprendido», «de la clase» or «por omisión».
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Layer {
    Device,
    Class,
    Auto,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Resolved {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub control: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key: Option<Address>,
    pub action: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub argument: Option<Argument>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub color: Option<Color>,
    pub layer: Layer,
}

/// An app's map for one port, every layer resolved.
#[derive(Clone, Debug, PartialEq)]
pub struct Resolution {
    pub class: DeviceClass,
    /// The profile used: the device entry's, the first known one whose `ports` match, or [`DISCOVERED`].
    pub profile: Option<String>,
    /// Every control with an action, `surface.none` included, in layer order.
    pub mappings: Vec<Resolved>,
    /// The device entry's zones and modes, kept as they are.
    pub entry: Option<DeviceMap>,
}

impl Resolution {
    /// The plain map of surface §6 for this port: what the agent and a reader in direct mode use. A
    /// discovered profile's controls go by address, since no reader knows their ids.
    pub fn device_map(&self, port: &str) -> DeviceMap {
        let mut map = self.entry.clone().unwrap_or(DeviceMap {
            matches: port.to_owned(),
            profile: None,
            mappings: Vec::new(),
            zones: Vec::new(),
            modes: None,
        });
        map.profile = self.profile.clone().filter(|p| p != DISCOVERED);
        map.mappings = self
            .mappings
            .iter()
            .filter(|m| m.action != NONE)
            .map(|m| Mapping {
                control: m.control.clone(),
                key: m.key,
                action: m.action.clone(),
                argument: m.argument.clone(),
                color: m.color,
            })
            .collect();
        map
    }
}

fn address(control: &Control) -> Address {
    Address {
        kind: control.kind,
        channel: control.channel,
        number: control.number,
    }
}

/// An app's map for a port, every layer resolved (§7.3). `profiles` are the known ones (the bundled ones);
/// `discovered`, what [`Discovery`] built for this port, if it has no known profile. `catalog` is the app's,
/// in its order. `None` when the app does not map this port.
///
/// Without `classes` in the file, only its device entry counts, exactly as before §7.
pub fn resolve(
    file: &MapFile,
    port: &str,
    profiles: &[Profile],
    discovered: Option<&Profile>,
    catalog: &[CatalogItem],
) -> Option<Resolution> {
    if !file.enabled {
        return None;
    }
    let known = |id: &str| profiles.iter().find(|p| p.id == id);
    let entry = file.devices.iter().find(|d| {
        d.matches_port(port)
            && d.profile
                .as_deref()
                .is_none_or(|id| known(id).is_none_or(|p| p.matches(port)))
    });
    let profile = match entry {
        Some(d) => match d.profile.as_deref() {
            Some(id) => known(id),
            None => discovered,
        },
        None => profiles.iter().find(|p| p.matches(port)).or(discovered),
    };
    let class = profile.map_or(DeviceClass::Generic, Profile::device_class);
    let class_entry = file.classes.iter().find(|c| c.class == class).or_else(|| {
        file.classes
            .iter()
            .find(|c| c.class == DeviceClass::Generic)
    });
    if entry.is_none() && class_entry.is_none() {
        return None;
    }
    let by_key = profile.is_some_and(|p| p.id == DISCOVERED);
    let at = |c: &Control| {
        if by_key {
            (None, Some(address(c)))
        } else {
            (Some(c.id.clone()), None)
        }
    };
    let mut out: Vec<Resolved> = Vec::new();
    let mut taken_controls: BTreeSet<String> = BTreeSet::new();
    let mut taken_keys: BTreeSet<Key> = BTreeSet::new();
    let mut used: BTreeSet<(String, Option<String>)> = BTreeSet::new();
    let argument_text = |a: &Option<Argument>| -> Option<String> {
        a.as_ref().map(|a| match a {
            Argument::Text(t) => t.clone(),
            Argument::Object(o) => serde_json::Value::Object(o.clone()).to_string(),
        })
    };
    // Layer 1: the device entry. A repeated control keeps the first (map §3).
    for m in entry.map(|d| d.mappings.as_slice()).unwrap_or_default() {
        let fresh = match (&m.control, &m.key) {
            (Some(c), _) => {
                // A discovered device's controls go by address; an id from the profile is also its address.
                if let Some(control) = profile.and_then(|p| p.control(c)) {
                    taken_keys.insert(control.key());
                }
                taken_controls.insert(c.clone())
            }
            (None, Some(k)) => {
                if let Some(control) = profile.and_then(|p| p.control_by_key(k.key())) {
                    taken_controls.insert(control.id.clone());
                }
                taken_keys.insert(k.key())
            }
            (None, None) => false,
        };
        if !fresh {
            continue;
        }
        used.insert((m.action.clone(), argument_text(&m.argument)));
        out.push(Resolved {
            control: m.control.clone(),
            key: m.key,
            action: m.action.clone(),
            argument: m.argument.clone(),
            color: m.color,
            layer: Layer::Device,
        });
    }
    let (Some(class_entry), Some(profile)) = (class_entry, profile) else {
        return Some(Resolution {
            class,
            profile: profile.map(|p| p.id.clone()),
            mappings: out,
            entry: entry.cloned(),
        });
    };
    let free = |c: &Control, tc: &BTreeSet<String>, tk: &BTreeSet<Key>| {
        !tc.contains(&c.id) && !tk.contains(&c.key())
    };
    // Layer 2: the class entry, by role.
    for m in &class_entry.mappings {
        let Some(control) = profile.control_by_role(&m.role) else {
            continue;
        };
        if !free(control, &taken_controls, &taken_keys) {
            continue;
        }
        taken_controls.insert(control.id.clone());
        taken_keys.insert(control.key());
        used.insert((m.action.clone(), argument_text(&m.argument)));
        let (control_id, key) = at(control);
        out.push(Resolved {
            control: control_id,
            key,
            action: m.action.clone(),
            argument: m.argument.clone(),
            color: m.color,
            layer: Layer::Class,
        });
    }
    // Layer 3: the default logic.
    if class_entry.auto {
        let mut order: Vec<&Control> = profile
            .controls
            .iter()
            .filter(|c| {
                c.mirror_of.is_none()
                    && c.identified
                    && !is_shift(c)
                    && profile.page_control.as_deref() != Some(c.id.as_str())
                    && free(c, &taken_controls, &taken_keys)
            })
            .collect();
        if class == DeviceClass::Grid {
            // The pads first, in the profile's order; then the buttons around them.
            order.sort_by_key(|c| !c.role.as_deref().is_some_and(|r| r.starts_with("pad-")));
        }
        let continuous: Vec<&CatalogItem> = catalog
            .iter()
            .filter(|i| i.kind == ItemKind::Continuous && !i.id.starts_with("surface."))
            .filter(|i| !used.contains(&(i.id.clone(), None)))
            .collect();
        let triggers: Vec<(String, Option<String>)> = catalog
            .iter()
            .filter(|i| i.kind == ItemKind::Trigger && !i.id.starts_with("surface."))
            .flat_map(|i| {
                if i.arguments.is_empty() {
                    vec![(i.id.clone(), None)]
                } else {
                    i.arguments
                        .iter()
                        .map(|a| (i.id.clone(), Some(a.value.clone())))
                        .collect()
                }
            })
            .filter(|t| !used.contains(t))
            .collect();
        let (mut next_continuous, mut next_relative, mut next_trigger) = (0, 0, 0);
        for control in order {
            let (action, argument) = match use_of(control) {
                Use::Continuous => {
                    let Some(item) = continuous.get(next_continuous) else {
                        continue;
                    };
                    next_continuous += 1;
                    (item.id.clone(), None)
                }
                Use::Relative => {
                    let Some(item) = continuous.get(next_relative) else {
                        continue;
                    };
                    next_relative += 1;
                    (item.id.clone(), None)
                }
                Use::Trigger => {
                    let Some((id, argument)) = triggers.get(next_trigger) else {
                        continue;
                    };
                    next_trigger += 1;
                    (id.clone(), argument.clone().map(Argument::Text))
                }
            };
            let (control_id, key) = at(control);
            out.push(Resolved {
                control: control_id,
                key,
                action,
                argument,
                color: None,
                layer: Layer::Auto,
            });
        }
    }
    Some(Resolution {
        class,
        profile: Some(profile.id.clone()),
        mappings: out,
        entry: entry.cloned(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::bundled_profiles;

    fn message(bytes: &[u8]) -> Message {
        Message::parse(bytes).unwrap()
    }

    #[test]
    fn the_bundled_profiles_say_their_class_and_their_controls_agree() {
        for profile in bundled_profiles() {
            let said = profile.class.expect("every bundled profile says its class");
            let mut bare = profile.clone();
            bare.class = None;
            assert_eq!(detect(&bare), said, "{}", profile.id);
        }
    }

    #[test]
    fn discovery_reads_buttons_faders_and_encoders() {
        let mut d = Discovery::new();
        assert!(d.feed(message(&[0x90, 60, 100])));
        assert!(!d.feed(message(&[0x80, 60, 0])));
        assert!(d.feed(message(&[0xB0, 20, 127])));
        assert!(!d.feed(message(&[0xB0, 20, 0])));
        assert!(d.feed(message(&[0xB0, 7, 0])));
        assert!(d.feed(message(&[0xB0, 7, 12])), "a third value is a fader");
        d.feed(message(&[0xB0, 16, 1]));
        assert!(
            d.feed(message(&[0xB0, 16, 1])),
            "a repeat near 0 is an encoder"
        );
        let p = d.profile();
        let modes: Vec<(&str, Mode)> = p.controls.iter().map(|c| (c.id.as_str(), c.mode)).collect();
        assert_eq!(
            modes,
            [
                ("note-1-60", Mode::Button),
                ("cc-1-20", Mode::Button),
                ("cc-1-7", Mode::Absolute),
                (
                    "cc-1-16",
                    Mode::Relative {
                        encoding: Encoding::TwosComplement
                    }
                ),
            ]
        );
        assert_eq!(p.class, Some(DeviceClass::Generic));
    }

    #[test]
    fn a_map_without_classes_reads_as_before() {
        let file = MapFile::from_json(include_str!(
            "../../../data/midi/controller-map-example-v1.json"
        ))
        .unwrap();
        let profiles = bundled_profiles();
        let r = resolve(&file, "Launchpad Pro Standalone Port", &profiles, None, &[]).unwrap();
        let entry = file.device("Launchpad Pro Standalone Port").unwrap();
        assert_eq!(r.device_map("x"), *entry);
        assert!(resolve(&file, "nanoKONTROL2 SLIDER/KNOB", &profiles, None, &[]).is_none());
    }
}
