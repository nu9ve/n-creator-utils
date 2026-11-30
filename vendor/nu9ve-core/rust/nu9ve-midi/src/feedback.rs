//! Output to a controller's lights: profile v2 `feedback` (contracts/nu9ve-controller-map-v1.md §1 and §2).
//! An app asks for a light by meaning (a color, dim or bright, still or moving) and the profile says which
//! bytes draw it. [`LightBoard`] sends only what changed. Same cases as `Nu9veMIDI` in Swift
//! (`data/midi/controller-vectors-v1.json`).

use crate::{Control, Kind, Profile};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// Colors an app can ask for. A profile maps each to the closest value it has.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Color {
    Red,
    Orange,
    Yellow,
    Green,
    Cyan,
    Blue,
    Purple,
    Pink,
    White,
}

impl Color {
    pub const ALL: [Color; 9] = [
        Color::Red,
        Color::Orange,
        Color::Yellow,
        Color::Green,
        Color::Cyan,
        Color::Blue,
        Color::Purple,
        Color::Pink,
        Color::White,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Color::Red => "red",
            Color::Orange => "orange",
            Color::Yellow => "yellow",
            Color::Green => "green",
            Color::Cyan => "cyan",
            Color::Blue => "blue",
            Color::Purple => "purple",
            Color::Pink => "pink",
            Color::White => "white",
        }
    }

    pub fn from_name(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|c| c.name() == name)
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Motion {
    #[default]
    Solid,
    Flash,
    Pulse,
}

/// An exact color, `#rrggbb` on the wire (map §2). It refines a light's `color`, which stays the
/// closest of the nine.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Rgb(pub [u8; 3]);

impl Rgb {
    /// `#rrggbb`, either case; anything else is `None`.
    pub fn parse(text: &str) -> Option<Self> {
        let digits = text.strip_prefix('#')?;
        if digits.len() != 6 || !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
        let value = u32::from_str_radix(digits, 16).ok()?;
        Some(Self([(value >> 16) as u8, (value >> 8) as u8, value as u8]))
    }

    pub fn hex(self) -> String {
        let [r, g, b] = self.0;
        format!("#{r:02x}{g:02x}{b:02x}")
    }
}

/// A light by its meaning. `color: None` is off, and an off light never moves nor has an RGB.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub struct Light {
    pub color: Option<Color>,
    pub dim: bool,
    pub motion: Motion,
    pub rgb: Option<Rgb>,
}

impl Light {
    pub const OFF: Light = Light {
        color: None,
        dim: false,
        motion: Motion::Solid,
        rgb: None,
    };

    pub fn new(color: Option<Color>, dim: bool, motion: Motion) -> Self {
        Self {
            color,
            dim: color.is_some() && dim,
            motion: if color.is_some() {
                motion
            } else {
                Motion::Solid
            },
            rgb: None,
        }
    }

    /// The same light with an exact color, kept only when it is lit.
    pub fn with_rgb(self, rgb: Option<Rgb>) -> Self {
        Self {
            rgb: self.color.and(rgb),
            ..self
        }
    }

    pub fn solid(color: Color) -> Self {
        Self::new(Some(color), false, Motion::Solid)
    }

    pub fn is_off(&self) -> bool {
        self.color.is_none()
    }

    /// The default light of an action's state (nu9ve-surface-v1 §3): off dark, available dim,
    /// active bright and warning flashing orange. `color` is the action's or the mapping's.
    pub fn for_state(state: ActionState, color: Color) -> Self {
        match state {
            ActionState::Off => Self::OFF,
            ActionState::Available => Self::new(Some(color), true, Motion::Solid),
            ActionState::Active => Self::solid(color),
            ActionState::Warning => Self::new(Some(Color::Orange), false, Motion::Flash),
        }
    }
}

/// The state of an action of an app's catalog (nu9ve-surface-v1 §3).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ActionState {
    #[default]
    Off,
    Available,
    Active,
    Warning,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum FeedbackKind {
    /// The value is a color from `palette` (Launchpad, APC).
    Palette,
    /// One color: any light is `on`, off is 0 (DJ controllers).
    OnOff,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Feedback {
    pub kind: FeedbackKind,
    /// Every control lights unless it says `"lit": false`; otherwise only those with `"lit": true`.
    pub all_controls: bool,
    /// Hex messages sent when the device connects, for example the layout the addresses assume.
    #[serde(default, rename = "init", skip_serializing_if = "Vec::is_empty")]
    pub initialize: Vec<String>,
    /// `"red"` and `"red.dim"`; a missing dim falls back to the bright one.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub palette: BTreeMap<String, u8>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub on: Option<u8>,
    /// Templates in hex with `{number}` and `{value}`. Without them the owner blinks in software.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub flash: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pulse: Option<String>,
    /// How a still light takes an exact color. Without it, the palette's closest.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rgb: Option<RgbMessage>,
    /// Several still lights of an exact color in one message (`{number} {r} {g} {b}` per light).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rgb_batch: Option<Batch>,
    /// Several still palette lights, off ones too, in one message (`{number} {value}` per light).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub palette_batch: Option<Batch>,
    /// How to tell that the device is still in the mode its addresses assume (surface §4.2).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mode: Option<ModeCheck>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub evidence: Option<String>,
}

/// Lights packed in one message: `prefix`, then `item` for each light, then `suffix`, `max` per message.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Batch {
    pub prefix: String,
    pub item: String,
    pub suffix: String,
    pub max: u16,
}

/// What the device says about its mode, and how to ask.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ModeCheck {
    /// Templates in hex with one `{value}`, and the value of the mode the addresses assume.
    pub status: Vec<ModeStatus>,
    /// Messages in hex that ask the device for its mode.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub query: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct ModeStatus {
    pub message: String,
    pub expect: u8,
}

/// A template in hex with `{number}`, `{r}`, `{g}` and `{b}`, each channel from 0 to `max`.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct RgbMessage {
    pub message: String,
    pub max: u8,
}

const RGB_PLACEHOLDERS: [&str; 4] = ["{number}", "{r}", "{g}", "{b}"];

/// A channel from 0–255 to 0–`max`, a quarter when dim, rounding up so a lit channel never goes dark.
fn scaled(channel: u8, max: u8, dim: bool) -> u8 {
    let numerator = u32::from(channel) * u32::from(max);
    let denominator = 255 * if dim { 4 } else { 1 };
    numerator.div_ceil(denominator) as u8
}

/// Hex bytes separated by spaces: `"F0 00 20 29 F7"`.
pub fn hex_bytes(text: &str) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    for part in text.split_whitespace() {
        if part.len() > 2 {
            return None;
        }
        out.push(u8::from_str_radix(part, 16).ok()?);
    }
    (!out.is_empty()).then_some(out)
}

impl Feedback {
    pub fn validate(&self, profile: &str) -> Result<(), String> {
        if self.kind == FeedbackKind::Palette && self.palette.is_empty() {
            return Err(format!("{profile}: a palette feedback needs colors"));
        }
        for text in self
            .initialize
            .iter()
            .chain(self.flash.iter())
            .chain(self.pulse.iter())
        {
            let filled = text.replace("{number}", "00").replace("{value}", "00");
            if hex_bytes(&filled).is_none() {
                return Err(format!("{profile}: not hex bytes: {text}"));
            }
        }
        if self.palette.values().any(|v| *v > 0x7f) || self.on.is_some_and(|v| v > 0x7f) {
            return Err(format!("{profile}: light values end at 0x7F"));
        }
        for (batch, places, name) in [
            (&self.rgb_batch, &RGB_PLACEHOLDERS[..], "rgbBatch"),
            (
                &self.palette_batch,
                &["{number}", "{value}"][..],
                "paletteBatch",
            ),
        ] {
            let Some(batch) = batch else { continue };
            let item = places
                .iter()
                .fold(batch.item.clone(), |t, p| t.replace(p, "00"));
            if !places.iter().all(|p| batch.item.contains(p))
                || hex_bytes(&batch.prefix).is_none()
                || hex_bytes(&batch.suffix).is_none()
                || hex_bytes(&item).is_none()
                || !(1..=1000).contains(&batch.max)
            {
                return Err(format!(
                    "{profile}: {name} needs hex prefix, item and suffix, the item's placeholders and a max from 1 to 1000"
                ));
            }
        }
        if self.rgb_batch.is_some() && self.rgb.is_none() {
            return Err(format!("{profile}: rgbBatch needs rgb"));
        }
        if let Some(mode) = &self.mode {
            let statuses_ok = !mode.status.is_empty()
                && mode.status.iter().all(|s| {
                    s.message.matches("{value}").count() == 1
                        && hex_bytes(&s.message.replace("{value}", "00")).is_some()
                        && s.expect <= 0x7f
                });
            if !statuses_ok || mode.query.iter().any(|q| hex_bytes(q).is_none()) {
                return Err(format!(
                    "{profile}: mode needs statuses in hex with one {{value}} and an expected value, and queries in hex"
                ));
            }
        }
        if let Some(rgb) = &self.rgb {
            let filled = RGB_PLACEHOLDERS
                .iter()
                .fold(rgb.message.clone(), |text, p| text.replace(p, "00"));
            if !RGB_PLACEHOLDERS.iter().all(|p| rgb.message.contains(p))
                || hex_bytes(&filled).is_none()
                || !(1..=0x7f).contains(&rgb.max)
            {
                return Err(format!(
                    "{profile}: rgb needs a hex message with {{number}}, {{r}}, {{g}} and {{b}}, and a max from 1 to 0x7F"
                ));
            }
        }
        Ok(())
    }

    /// The messages that ask the device for its mode, if the profile has them.
    pub fn mode_queries(&self) -> Vec<Vec<u8>> {
        self.mode
            .iter()
            .flat_map(|m| m.query.iter())
            .filter_map(|q| hex_bytes(q))
            .collect()
    }

    /// Whether a SysEx from the device says it is in the expected mode: `None` when it is not a status.
    pub fn mode_status(&self, bytes: &[u8]) -> Option<bool> {
        for status in self.mode.iter().flat_map(|m| m.status.iter()) {
            let parts: Vec<&str> = status.message.split_whitespace().collect();
            if parts.len() != bytes.len() {
                continue;
            }
            let mut value = None;
            let same = parts.iter().zip(bytes).all(|(p, b)| {
                if *p == "{value}" {
                    value = Some(*b);
                    true
                } else {
                    u8::from_str_radix(p, 16).ok() == Some(*b)
                }
            });
            if same && let Some(v) = value {
                return Some(v == status.expect);
            }
        }
        None
    }

    /// The bytes of one light inside a batch: `(rgb batch?, item)`, or `None` if it has to go alone.
    fn batch_item(&self, control: &Control, light: &Light) -> Option<(bool, Vec<u8>)> {
        if light.motion != Motion::Solid {
            return None;
        }
        let number = control.key().number;
        if let (Some(Rgb([r, g, b])), Some(rgb)) = (light.rgb, &self.rgb) {
            let batch = self.rgb_batch.as_ref()?;
            let filled = [
                ("{number}", number),
                ("{r}", scaled(r, rgb.max, light.dim)),
                ("{g}", scaled(g, rgb.max, light.dim)),
                ("{b}", scaled(b, rgb.max, light.dim)),
            ]
            .iter()
            .fold(batch.item.clone(), |text, (p, byte)| {
                text.replace(p, &format!("{byte:02X}"))
            });
            return Some((true, hex_bytes(&filled)?));
        }
        let batch = self.palette_batch.as_ref()?;
        let filled = batch
            .item
            .replace("{number}", &format!("{number:02X}"))
            .replace("{value}", &format!("{:02X}", self.value(light)));
        Some((false, hex_bytes(&filled)?))
    }

    /// The messages that draw these lights, packed with the profile's batches when two or more fit one.
    pub fn messages_batched(&self, lights: &[(&Control, Light)]) -> Vec<Vec<u8>> {
        let mut out = Vec::new();
        let mut packs: [Vec<(&Control, Light, Vec<u8>)>; 2] = [Vec::new(), Vec::new()];
        for (control, light) in lights {
            match self.batch_item(control, light) {
                Some((rgb, item)) => packs[usize::from(rgb)].push((control, *light, item)),
                None => out.extend(self.messages(control, light, true)),
            }
        }
        for (pack, batch) in packs
            .into_iter()
            .zip([&self.palette_batch, &self.rgb_batch])
        {
            let Some(batch) = batch.as_ref().filter(|_| pack.len() >= 2) else {
                for (control, light, _) in pack {
                    out.extend(self.messages(control, &light, true));
                }
                continue;
            };
            let (Some(prefix), Some(suffix)) = (hex_bytes(&batch.prefix), hex_bytes(&batch.suffix))
            else {
                continue;
            };
            for chunk in pack.chunks(usize::from(batch.max)) {
                if chunk.len() == 1 {
                    out.extend(self.messages(chunk[0].0, &chunk[0].1, true));
                    continue;
                }
                let mut message = prefix.clone();
                for (_, _, item) in chunk {
                    message.extend_from_slice(item);
                }
                message.extend_from_slice(&suffix);
                out.push(message);
            }
        }
        out
    }

    pub fn init_messages(&self) -> Vec<Vec<u8>> {
        self.initialize
            .iter()
            .filter_map(|t| hex_bytes(t))
            .collect()
    }

    /// Whether this light needs its owner to switch it on and off over time.
    pub fn blinks_in_software(&self, light: &Light) -> bool {
        match light.motion {
            Motion::Solid => false,
            Motion::Flash => self.flash.is_none(),
            Motion::Pulse => self.pulse.is_none(),
        }
    }

    /// The value that draws a still light.
    pub fn value(&self, light: &Light) -> u8 {
        let Some(color) = light.color else { return 0 };
        match self.kind {
            FeedbackKind::OnOff => self.on.unwrap_or(0x7f),
            FeedbackKind::Palette => {
                let dim = light
                    .dim
                    .then(|| self.palette.get(&format!("{}.dim", color.name())))
                    .flatten();
                dim.or_else(|| self.palette.get(color.name()))
                    .or_else(|| self.palette.get("white"))
                    .copied()
                    .unwrap_or(0x7f)
            }
        }
    }

    /// The messages that draw `light` on `control`. `phase` is the software blink: on or off.
    pub fn messages(&self, control: &Control, light: &Light, phase: bool) -> Vec<Vec<u8>> {
        let key = control.key();
        let status = if key.kind == Kind::Cc { 0xb0 } else { 0x90 } | key.channel;
        let value = self.value(light);
        let still = vec![status, key.number, value];
        let template = match light.motion {
            Motion::Solid => {
                let (Some(Rgb([r, g, b])), Some(rgb)) = (light.rgb, &self.rgb) else {
                    return vec![still];
                };
                let filled = [
                    ("{number}", key.number),
                    ("{r}", scaled(r, rgb.max, light.dim)),
                    ("{g}", scaled(g, rgb.max, light.dim)),
                    ("{b}", scaled(b, rgb.max, light.dim)),
                ]
                .iter()
                .fold(rgb.message.clone(), |text, (p, byte)| {
                    text.replace(p, &format!("{byte:02X}"))
                });
                return hex_bytes(&filled).map_or(vec![still], |m| vec![m]);
            }
            Motion::Flash => &self.flash,
            Motion::Pulse => &self.pulse,
        };
        let Some(template) = template else {
            return vec![if phase {
                still
            } else {
                vec![status, key.number, 0]
            }];
        };
        let filled = template
            .replace("{number}", &format!("{:02X}", key.number))
            .replace("{value}", &format!("{value:02X}"));
        match hex_bytes(&filled) {
            Some(animated) => vec![still, animated],
            None => vec![still],
        }
    }
}

/// What the controller shows now. It sends only what changed, everything after a reconnect, and the
/// software blink for profiles that cannot blink by themselves. Control ids → lights.
#[derive(Clone, Debug)]
pub struct LightBoard {
    profile: Profile,
    sent: BTreeMap<String, Light>,
    wanted: BTreeMap<String, Light>,
    batched: bool,
}

impl LightBoard {
    pub fn new(profile: Profile) -> Self {
        Self {
            profile,
            sent: BTreeMap::new(),
            wanted: BTreeMap::new(),
            batched: false,
        }
    }

    /// Packs still lights with the profile's `rgbBatch` and `paletteBatch` when two or more change at
    /// once (map §1). Off by default: the messages are then exactly one per light.
    pub fn with_batches(mut self, on: bool) -> Self {
        self.batched = on;
        self
    }

    fn draw(&self, feedback: &Feedback, lights: &[(&Control, Light)]) -> Vec<Vec<u8>> {
        if self.batched {
            return feedback.messages_batched(lights);
        }
        lights
            .iter()
            .flat_map(|(c, l)| feedback.messages(c, l, true))
            .collect()
    }

    pub fn profile(&self) -> &Profile {
        &self.profile
    }

    /// Messages that take the controller from what was sent to `lights`. Lit controls missing from
    /// `lights` are switched off.
    pub fn update(&mut self, lights: &BTreeMap<String, Light>) -> Vec<Vec<u8>> {
        let Some(feedback) = &self.profile.feedback else {
            return Vec::new();
        };
        let mut changed = Vec::new();
        for control in &self.profile.controls {
            if !self.profile.is_lit(control) {
                continue;
            }
            let light = lights.get(&control.id).copied().unwrap_or(Light::OFF);
            self.wanted.insert(control.id.clone(), light);
            let before = self.sent.get(&control.id).copied();
            if before == Some(light) {
                continue;
            }
            // Off never needs to be sent to a light that was never lit.
            if !(light.is_off() && before.is_none()) {
                changed.push((control, light));
            }
            self.sent.insert(control.id.clone(), light);
        }
        self.draw(feedback, &changed)
    }

    /// After a (re)connect the device may show anything, from another app or from before: `init`,
    /// every light off, then what is wanted.
    pub fn forget(&mut self) -> Vec<Vec<u8>> {
        let Some(feedback) = &self.profile.feedback else {
            return Vec::new();
        };
        let mut out = feedback.init_messages();
        self.sent.clear();
        let lit: Vec<(&Control, Light)> = self
            .profile
            .controls
            .iter()
            .filter(|c| self.profile.is_lit(c))
            .map(|c| (c, Light::OFF))
            .collect();
        out.extend(self.draw(feedback, &lit));
        for (control, _) in &lit {
            self.sent.insert(control.id.clone(), Light::OFF);
        }
        let wanted = std::mem::take(&mut self.wanted);
        out.extend(self.update(&wanted));
        out
    }

    /// The next software blink step, only for the lights that need it.
    pub fn blink(&self, phase: bool) -> Vec<Vec<u8>> {
        let Some(feedback) = &self.profile.feedback else {
            return Vec::new();
        };
        let mut out = Vec::new();
        for control in &self.profile.controls {
            if let Some(light) = self.sent.get(&control.id)
                && feedback.blinks_in_software(light)
            {
                out.extend(feedback.messages(control, light, phase));
            }
        }
        out
    }

    /// Whether a timer has to run: only while something blinks in software.
    pub fn needs_blink(&self) -> bool {
        self.profile
            .feedback
            .as_ref()
            .is_some_and(|f| self.sent.values().any(|l| f.blinks_in_software(l)))
    }

    /// Everything that was lit goes off, when the owner lets go of the controller.
    /// Every lit control off, whatever was sent, in one frame (batched when the board batches). For the
    /// last frame before a port closes: a light this board did not know it had lit (an effect's last frame
    /// that went out late, a frame the device missed) goes dark too.
    pub fn blackout(&mut self) -> Vec<Vec<u8>> {
        let Some(feedback) = &self.profile.feedback else {
            return Vec::new();
        };
        let lit: Vec<(&Control, Light)> = self
            .profile
            .controls
            .iter()
            .filter(|c| self.profile.is_lit(c))
            .map(|c| (c, Light::OFF))
            .collect();
        let out = self.draw(feedback, &lit);
        self.sent.clear();
        self.wanted.clear();
        out
    }

    pub fn darken(&mut self) -> Vec<Vec<u8>> {
        let Some(feedback) = &self.profile.feedback else {
            return Vec::new();
        };
        let mut out = Vec::new();
        for control in &self.profile.controls {
            if self.sent.get(&control.id).is_some_and(|l| !l.is_off()) {
                out.extend(feedback.messages(control, &Light::OFF, true));
            }
        }
        self.sent.clear();
        self.wanted.clear();
        out
    }
}
