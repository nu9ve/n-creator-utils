//! §3: a state is what a light shows or should show: on, brightness (0–100), color in CIE xy, or color
//! temperature in mirek. Color and temperature are one mode: a state has one of them, never both.

use crate::protocol::Capability;
use serde_json::{Map, Value, json};

/// Brightness within this many points counts as the same.
pub const BRIGHTNESS_TOLERANCE: f64 = 0.5;
/// Each xy coordinate within this counts as the same (bridges round to four decimals).
pub const XY_TOLERANCE: f64 = 0.001;
pub const MIREK_MIN: u16 = 153;
pub const MIREK_MAX: u16 = 500;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct State {
    pub on: Option<bool>,
    pub brightness: Option<f64>,
    pub xy: Option<[f64; 2]>,
    pub mirek: Option<u16>,
}

fn number(v: &Value) -> Option<f64> {
    v.as_f64().filter(|_| v.is_number())
}

impl State {
    pub fn is_empty(&self) -> bool {
        self.on.is_none() && self.brightness.is_none() && self.xy.is_none() && self.mirek.is_none()
    }

    /// §3: `None` when `value` is a valid wanted state, otherwise why not.
    pub fn problem(value: &Value) -> Option<&'static str> {
        let Some(map) = value.as_object() else {
            return Some("not_object");
        };
        if map.is_empty() {
            return Some("empty_state");
        }
        if map
            .keys()
            .any(|k| !matches!(k.as_str(), "on" | "brightness" | "xy" | "mirek"))
        {
            return Some("unknown_field");
        }
        if map.get("on").is_some_and(|v| !v.is_boolean()) {
            return Some("bad_on");
        }
        if map
            .get("brightness")
            .is_some_and(|v| number(v).is_none_or(|b| !(0.0..=100.0).contains(&b)))
        {
            return Some("bad_brightness");
        }
        if let Some(xy) = map.get("xy") {
            let ok = xy.as_array().is_some_and(|a| {
                a.len() == 2
                    && a.iter()
                        .all(|v| number(v).is_some_and(|n| (0.0..=1.0).contains(&n)))
            });
            if !ok {
                return Some("bad_xy");
            }
        }
        if map.get("mirek").is_some_and(|v| {
            v.as_u64()
                .is_none_or(|m| !(u64::from(MIREK_MIN)..=u64::from(MIREK_MAX)).contains(&m))
        }) {
            return Some("bad_mirek");
        }
        if map.contains_key("xy") && map.contains_key("mirek") {
            return Some("color_and_temperature");
        }
        None
    }

    /// A wanted state from JSON; `Err` with the problem when it is not valid.
    pub fn parse(value: &Value) -> Result<State, &'static str> {
        if let Some(problem) = Self::problem(value) {
            return Err(problem);
        }
        Ok(Self::read(value))
    }

    /// A state from JSON, keeping what is well formed and leaving out the rest (for read states).
    pub fn read(value: &Value) -> State {
        let xy = value["xy"].as_array().and_then(|a| match a.as_slice() {
            [x, y] => Some([number(x)?, number(y)?]),
            _ => None,
        });
        State {
            on: value["on"].as_bool(),
            brightness: number(&value["brightness"]),
            xy,
            mirek: value["mirek"].as_u64().and_then(|m| u16::try_from(m).ok()),
        }
    }

    pub fn to_json(&self) -> Value {
        let mut map = Map::new();
        if let Some(on) = self.on {
            map.insert("on".into(), json!(on));
        }
        if let Some(b) = self.brightness {
            map.insert("brightness".into(), whole(b));
        }
        if let Some([x, y]) = self.xy {
            map.insert("xy".into(), json!([x, y]));
        }
        if let Some(m) = self.mirek {
            map.insert("mirek".into(), json!(m));
        }
        Value::Object(map)
    }

    /// Only what a fixture with `capabilities` can show.
    pub fn only(&self, capabilities: &[Capability]) -> State {
        let has = |c: Capability| capabilities.contains(&c);
        State {
            on: self
                .on
                .filter(|_| has(Capability::On) || has(Capability::Switch)),
            brightness: self.brightness.filter(|_| has(Capability::Brightness)),
            xy: self.xy.filter(|_| has(Capability::Color)),
            mirek: self.mirek.filter(|_| has(Capability::Temperature)),
        }
    }

    /// §3: what to send so that `read` becomes `self`, on a fixture with `capabilities`. Empty when nothing.
    /// Off is only off. Asking for color while the light shows temperature (or the other way) always sends it.
    pub fn diff(&self, read: &State, capabilities: &[Capability]) -> State {
        let wanted = self.only(capabilities);
        if wanted.on == Some(false) {
            return if read.on == Some(false) {
                State::default()
            } else {
                State {
                    on: Some(false),
                    ..State::default()
                }
            };
        }
        let mut out = State::default();
        if wanted.on == Some(true) && read.on != Some(true) {
            out.on = Some(true);
        }
        // A color/temperature write must carry brightness when it wakes a dimmable lamp.
        // Some bridges report their standby minimum as the brightness of an off lamp.
        if out.on == Some(true)
            && (wanted.xy.is_some() || wanted.mirek.is_some())
            && capabilities.contains(&Capability::Brightness)
        {
            out.brightness = Some(wanted.brightness.unwrap_or_else(|| {
                read.brightness
                    .filter(|b| (2.0..=100.0).contains(b))
                    .unwrap_or(50.0)
            }));
        } else if let Some(b) = wanted.brightness
            && read
                .brightness
                .is_none_or(|r| (b - r).abs() > BRIGHTNESS_TOLERANCE)
        {
            out.brightness = Some(b);
        }
        if let Some(xy) = wanted.xy
            && read.xy.is_none_or(|r| !same_xy(xy, r))
        {
            out.xy = Some(xy);
        }
        if let Some(m) = wanted.mirek
            && read.mirek != Some(m)
        {
            out.mirek = Some(m);
        }
        out
    }

    /// The state expected after sending `sent`: xy and mirek replace each other.
    pub fn merge(&self, sent: &State) -> State {
        let mut out = self.clone();
        if sent.xy.is_some() {
            out.mirek = None;
        }
        if sent.mirek.is_some() {
            out.xy = None;
        }
        out.on = sent.on.or(out.on);
        out.brightness = sent.brightness.or(out.brightness);
        out.xy = sent.xy.or(out.xy);
        out.mirek = sent.mirek.or(out.mirek);
        out
    }

    /// §6: `read` still shows everything in `self` (what the agent applied): nobody changed it by hand.
    pub fn shown_in(&self, read: &State) -> bool {
        if self.on == Some(false) {
            return read.on == Some(false);
        }
        self.on.is_none_or(|on| read.on == Some(on))
            && self.brightness.is_none_or(|b| {
                read.brightness
                    .is_some_and(|r| (b - r).abs() <= BRIGHTNESS_TOLERANCE)
            })
            && self
                .xy
                .is_none_or(|xy| read.xy.is_some_and(|r| same_xy(xy, r)))
            && self.mirek.is_none_or(|m| read.mirek == Some(m))
    }
}

/// A whole number as an integer, as Python and the apps write it.
fn whole(n: f64) -> Value {
    if n.fract() == 0.0 && n.abs() < 1e15 {
        json!(n as i64)
    } else {
        json!(n)
    }
}

fn same_xy(a: [f64; 2], b: [f64; 2]) -> bool {
    (a[0] - b[0]).abs() <= XY_TOLERANCE && (a[1] - b[1]).abs() <= XY_TOLERANCE
}

/// An approximate sRGB color of a state, for a pad's LED or a preview: `#rrggbb`, or `None` when off or
/// unknown. Temperature goes through a blackbody approximation, xy through the sRGB matrix.
pub fn preview(state: &State) -> Option<String> {
    if state.on == Some(false) {
        return None;
    }
    let (r, g, b) = if let Some([x, y]) = state.xy {
        if y <= 0.0 {
            return None;
        }
        let (cx, cy, cz) = (x / y, 1.0, (1.0 - x - y) / y);
        let lin = |v: f64| v.max(0.0);
        let r = lin(3.2406 * cx - 1.5372 * cy - 0.4986 * cz);
        let g = lin(-0.9689 * cx + 1.8758 * cy + 0.0415 * cz);
        let b = lin(0.0557 * cx - 0.2040 * cy + 1.0570 * cz);
        let max = r.max(g).max(b).max(f64::EPSILON);
        (r / max, g / max, b / max)
    } else if let Some(m) = state.mirek {
        let k = 1_000_000.0 / f64::from(m) / 100.0;
        let r = if k <= 66.0 {
            1.0
        } else {
            (329.698_727_446 * (k - 60.0).powf(-0.133_204_759_2) / 255.0).clamp(0.0, 1.0)
        };
        let g = if k <= 66.0 {
            ((99.470_802_586_1 * k.ln() - 161.119_568_166_1) / 255.0).clamp(0.0, 1.0)
        } else {
            (288.122_169_528_3 * (k - 60.0).powf(-0.075_514_849_2) / 255.0).clamp(0.0, 1.0)
        };
        let b = if k >= 66.0 {
            1.0
        } else if k <= 19.0 {
            0.0
        } else {
            ((138.517_731_223_1 * (k - 10.0).ln() - 305.044_792_730_7) / 255.0).clamp(0.0, 1.0)
        };
        (r, g, b)
    } else if state.on == Some(true) {
        (1.0, 1.0, 1.0)
    } else {
        return None;
    };
    let gamma = |v: f64| {
        let c = if v <= 0.003_130_8 {
            12.92 * v
        } else {
            1.055 * v.powf(1.0 / 2.4) - 0.055
        };
        (c.clamp(0.0, 1.0) * 255.0).round() as u8
    };
    Some(format!("#{:02x}{:02x}{:02x}", gamma(r), gamma(g), gamma(b)))
}
