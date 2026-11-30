//! Effects the owner of a controller draws (nu9ve-surface-v1 §4.1): an app declares one once and the owner
//! draws its frames. Each built-in effect is a pure function of the seconds since it was asked for, a seed
//! (FNV-1a 32 of its id), its parameters and the controller's face. Nothing else is random. The reference is
//! `scripts/effect-vectors.py`; `data/midi/effect-vectors-v1.json` holds the shared cases.

use crate::{Color, Feedback, FeedbackKind, Kind, Light, Motion, Profile, Rgb};
use serde_json::Value;
use std::collections::BTreeMap;
use std::f64::consts::PI;

/// Frames per second, at most (`fps` of `welcome`).
pub const FPS: u32 = 30;
/// A replaced effect fades into the new one in this many seconds.
pub const FADE: f64 = 0.3;
/// While a recording captures: brightness and energy are multiplied by these.
pub const CAPTURING_BRIGHTNESS: f64 = 0.5;
pub const CAPTURING_ENERGY: f64 = 0.25;
/// A palette pixel at least this bright is the bright color; at least `DIM`, the `.dim` one.
pub const BRIGHT: f64 = 0.5;
pub const DIM: f64 = 0.15;
const MAX_REGION: usize = 128;
const ENERGY: f64 = 0.5;
/// `sweep`: a bar every this many rows; one cycle moves them this far, so the cycle has no seam.
const SWEEP_GAP: f64 = 4.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum EffectKind {
    Breathe,
    Particles,
    Converge,
    Glow,
    Burst,
    Finish,
    /// Bars across the rows, moving away from the anchor's row (surface §4.1, since 2026-11-30).
    Sweep,
}

impl EffectKind {
    pub const ALL: [EffectKind; 7] = [
        EffectKind::Breathe,
        EffectKind::Particles,
        EffectKind::Converge,
        EffectKind::Glow,
        EffectKind::Burst,
        EffectKind::Finish,
        EffectKind::Sweep,
    ];

    pub fn name(self) -> &'static str {
        match self {
            EffectKind::Breathe => "breathe",
            EffectKind::Particles => "particles",
            EffectKind::Converge => "converge",
            EffectKind::Glow => "glow",
            EffectKind::Burst => "burst",
            EffectKind::Finish => "finish",
            EffectKind::Sweep => "sweep",
        }
    }

    pub fn from_name(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|k| k.name() == name)
    }

    fn default_level(self) -> f64 {
        match self {
            EffectKind::Breathe => 0.6,
            EffectKind::Glow => 0.35,
            _ => 1.0,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Region {
    /// The half by columns and the half by rows of the anchor's grid that holds the anchor.
    Quadrant,
    /// The controls one or two cells from the anchor, without it.
    Ring,
    All,
    Controls(Vec<String>),
}

/// An effect as an app asked for it, with its defaults filled in.
#[derive(Clone, Debug, PartialEq)]
pub struct Effect {
    pub id: String,
    pub kind: EffectKind,
    pub anchor: Option<String>,
    pub region: Region,
    pub color: Color,
    pub rgb: Option<Rgb>,
    pub energy: f64,
    pub level: f64,
    pub once: bool,
}

/// What an `effect` message is (§4.1).
#[derive(Clone, Debug, PartialEq)]
pub enum Read {
    Effect(Effect),
    /// A valid id with a kind the owner does not know: it answers `effect_unknown`.
    Unknown(String),
    /// Ignored, with no answer.
    Invalid(&'static str),
}

fn valid_id(id: &str) -> bool {
    (1..=64).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

fn unit_number(v: Option<&Value>) -> Option<f64> {
    v.and_then(Value::as_f64)
        .filter(|x| x.is_finite())
        .map(|x| x.clamp(0.0, 1.0))
}

impl Effect {
    pub fn read(v: &Value) -> Read {
        if v.get("type").and_then(Value::as_str) != Some("effect") {
            return Read::Invalid("not an effect");
        }
        let Some(id) = v.get("id").and_then(Value::as_str).filter(|i| valid_id(i)) else {
            return Read::Invalid("id");
        };
        let Some(kind) = v
            .get("kind")
            .and_then(Value::as_str)
            .and_then(EffectKind::from_name)
        else {
            return Read::Unknown(id.to_owned());
        };
        let region = match v.get("region") {
            None => Region::All,
            Some(Value::String(r)) => match r.as_str() {
                "quadrant" => Region::Quadrant,
                "ring" => Region::Ring,
                "all" => Region::All,
                _ => return Read::Invalid("region"),
            },
            Some(Value::Array(list)) => {
                if list.is_empty() || list.len() > MAX_REGION {
                    return Read::Invalid("region");
                }
                let mut ids: Vec<String> = Vec::new();
                for c in list {
                    match c.as_str().filter(|c| !c.is_empty()) {
                        Some(c) if ids.iter().any(|i| i == c) => {}
                        Some(c) => ids.push(c.to_owned()),
                        None => return Read::Invalid("region"),
                    }
                }
                Region::Controls(ids)
            }
            Some(_) => return Read::Invalid("region"),
        };
        let anchor = match v.get("anchor") {
            None | Some(Value::Null) => None,
            Some(Value::String(a)) if !a.is_empty() => Some(a.clone()),
            Some(_) => return Read::Invalid("anchor"),
        };
        if matches!(region, Region::Quadrant | Region::Ring) && anchor.is_none() {
            return Read::Invalid("anchor");
        }
        let color = match v.get("color") {
            None => Color::White,
            Some(c) => match c.as_str().and_then(Color::from_name) {
                Some(c) => c,
                None => return Read::Invalid("color"),
            },
        };
        Read::Effect(Effect {
            id: id.to_owned(),
            kind,
            anchor,
            region,
            color,
            rgb: v.get("rgb").and_then(Value::as_str).and_then(Rgb::parse),
            energy: unit_number(v.get("energy")).unwrap_or(ENERGY),
            level: unit_number(v.get("level")).unwrap_or(kind.default_level()),
            once: v.get("once").and_then(Value::as_bool) == Some(true),
        })
    }

    /// One cycle, in seconds: `once` ends after it.
    pub fn period(&self) -> f64 {
        match self.kind {
            EffectKind::Breathe => 4.0,
            EffectKind::Particles => 1.8 - self.energy,
            EffectKind::Converge => 2.4,
            EffectKind::Glow => 3.0,
            EffectKind::Burst => 0.7,
            EffectKind::Finish => 1.4,
            EffectKind::Sweep => 2.0,
        }
    }

    pub fn seed(&self) -> u32 {
        fnv1a(&self.id)
    }

    /// The exact color it draws: `rgb`, or the named color as an exact one.
    pub fn base(&self) -> [u8; 3] {
        self.rgb.map_or_else(|| named(self.color), |r| r.0)
    }
}

/// The nine colors of map §2 as exact colors, for an effect without `rgb`.
pub fn named(color: Color) -> [u8; 3] {
    match color {
        Color::Red => [255, 0, 0],
        Color::Orange => [255, 128, 0],
        Color::Yellow => [255, 255, 0],
        Color::Green => [0, 255, 0],
        Color::Cyan => [0, 255, 255],
        Color::Blue => [0, 0, 255],
        Color::Purple => [128, 0, 255],
        Color::Pink => [255, 0, 160],
        Color::White => [255, 255, 255],
    }
}

pub fn fnv1a(text: &str) -> u32 {
    text.bytes().fold(0x811c_9dc5, |h: u32, b| {
        (h ^ u32::from(b)).wrapping_mul(0x0100_0193)
    })
}

fn mix(mut x: u32) -> u32 {
    x ^= x >> 16;
    x = x.wrapping_mul(0x7feb_352d);
    x ^= x >> 15;
    x = x.wrapping_mul(0x846c_a68b);
    x ^ (x >> 16)
}

/// A number in [0, 1) from the seed, a lane and a cycle.
pub fn unit(seed: u32, lane: u32, cycle: u32) -> f64 {
    let inner = mix(lane.wrapping_mul(0x9e37_79b9) ^ mix(cycle));
    f64::from(mix(seed ^ inner)) / 4_294_967_296.0
}

struct Spot {
    id: String,
    x: f64,
    y: f64,
    kind: Kind,
    channel: u8,
}

/// The lit controls of a profile that have a place on its face, in profile order.
pub struct Face {
    spots: Vec<Spot>,
}

impl Face {
    pub fn new(profile: &Profile) -> Self {
        let spots = profile
            .controls
            .iter()
            .filter(|c| profile.is_lit(c))
            .filter_map(|c| {
                let [x, y] = c.grid?;
                Some(Spot {
                    id: c.id.clone(),
                    x: f64::from(x),
                    y: f64::from(y),
                    kind: c.kind,
                    channel: c.channel,
                })
            })
            .collect();
        Self { spots }
    }

    fn spot(&self, id: &str) -> Option<usize> {
        self.spots.iter().position(|s| s.id == id)
    }

    /// The controls the effect may draw on, by index, or `None` when its anchor is not on this face.
    fn region(&self, effect: &Effect) -> Option<Vec<usize>> {
        let anchor = match &effect.anchor {
            Some(a) => Some(self.spot(a)?),
            None => None,
        };
        let all = 0..self.spots.len();
        Some(match (&effect.region, anchor) {
            (Region::Controls(ids), _) => {
                all.filter(|i| ids.contains(&self.spots[*i].id)).collect()
            }
            (Region::All, _) => all.collect(),
            (Region::Ring, Some(a)) => {
                let (ax, ay) = (self.spots[a].x, self.spots[a].y);
                all.filter(|i| {
                    let s = &self.spots[*i];
                    *i != a && (s.x - ax).abs().max((s.y - ay).abs()) <= 2.0
                })
                .collect()
            }
            (Region::Quadrant, Some(a)) => {
                let anchor = &self.spots[a];
                let same = |s: &Spot| s.kind == anchor.kind && s.channel == anchor.channel;
                let grid: Vec<&Spot> = self.spots.iter().filter(|s| same(s)).collect();
                let lo_hi = |f: fn(&Spot) -> f64| {
                    grid.iter().fold((f64::MAX, f64::MIN), |(lo, hi), s| {
                        (lo.min(f(s)), hi.max(f(s)))
                    })
                };
                let (x0, x1) = lo_hi(|s| s.x);
                let (y0, y1) = lo_hi(|s| s.y);
                let (mx, my) = ((x0 + x1) / 2.0, (y0 + y1) / 2.0);
                let (right, bottom) = (anchor.x > mx, anchor.y > my);
                all.filter(|i| {
                    let s = &self.spots[*i];
                    same(s) && (s.x > mx) == right && (s.y > my) == bottom
                })
                .collect()
            }
            (Region::Quadrant | Region::Ring, None) => return None,
        })
    }

    /// The ids the effect may draw on, in profile order; `None` when its anchor is not on this face.
    pub fn region_ids(&self, effect: &Effect) -> Option<Vec<String>> {
        Some(
            self.region(effect)?
                .into_iter()
                .map(|i| self.spots[i].id.clone())
                .collect(),
        )
    }
}

fn falloff(d: f64, width: f64) -> f64 {
    (1.0 - d / width).max(0.0)
}

/// How bright each control of the region is, 0–1, `t` seconds after the effect started. `capturing` dims
/// it (§4.1); `on_off` is a profile that only shows on or off.
pub fn intensities(
    effect: &Effect,
    seed: u32,
    t: f64,
    face: &Face,
    capturing: bool,
    on_off: bool,
) -> BTreeMap<String, f64> {
    let Some(region) = face.region(effect).filter(|r| !r.is_empty()) else {
        return BTreeMap::new();
    };
    let mut kind = effect.kind;
    if on_off {
        kind = match kind {
            EffectKind::Particles | EffectKind::Converge | EffectKind::Glow => EffectKind::Breathe,
            EffectKind::Burst => EffectKind::Finish,
            k => k,
        };
    }
    let energy = effect.energy * if capturing { CAPTURING_ENERGY } else { 1.0 };
    let level = effect.level;
    let spots = &face.spots;
    let (ax, ay) = match effect.anchor.as_deref().and_then(|a| face.spot(a)) {
        Some(a) => (spots[a].x, spots[a].y),
        None => {
            let fold = |f: fn(&Spot) -> f64| {
                region.iter().fold((f64::MAX, f64::MIN), |(lo, hi), i| {
                    (lo.min(f(&spots[*i])), hi.max(f(&spots[*i])))
                })
            };
            let (x0, x1) = fold(|s| s.x);
            let (y0, y1) = fold(|s| s.y);
            ((x0 + x1) / 2.0, (y0 + y1) / 2.0)
        }
    };
    let dist: Vec<f64> = region
        .iter()
        .map(|i| (spots[*i].x - ax).hypot(spots[*i].y - ay))
        .collect();
    let reach = dist.iter().copied().fold(1.0, f64::max);
    let mut out: Vec<f64> = match kind {
        EffectKind::Breathe => {
            let floor = 0.1 * level;
            let i = floor + (level - floor) * (0.5 - 0.5 * (2.0 * PI * t / 4.0).cos());
            vec![i; region.len()]
        }
        EffectKind::Glow => dist
            .iter()
            .map(|d| level * (0.8 + 0.2 * (2.0 * PI * (t / 3.0 - d / 8.0)).sin()))
            .collect(),
        EffectKind::Particles | EffectKind::Converge => {
            // Each lane flies toward (particles) or from (converge) a control of the region, so every
            // spark is seen wherever the anchor sits in it.
            let mut targets: Vec<usize> = (0..region.len()).filter(|k| dist[*k] > 0.0).collect();
            let angle_of = |k: usize| (spots[region[k]].y - ay).atan2(spots[region[k]].x - ax);
            targets.sort_by(|a, b| {
                (angle_of(*a), dist[*a])
                    .partial_cmp(&(angle_of(*b), dist[*b]))
                    .unwrap_or(std::cmp::Ordering::Equal)
            });
            let particles = kind == EffectKind::Particles;
            let lanes = if particles {
                (energy * 8.0 - 1e-9).ceil().max(0.0) as u32
            } else {
                ((energy * 8.0 - 1e-9).ceil() as u32).max(4)
            };
            let p = if particles { 1.8 - energy } else { 2.4 };
            let mut out = vec![0.0f64; region.len()];
            let n = targets.len();
            for j in 0..if n == 0 { 0 } else { lanes } {
                let (u, target, jitter) = if particles {
                    let tau = t + unit(seed, j, 0xffff) * p;
                    let k = (tau / p).floor();
                    let u = tau / p - k;
                    let k = k as i64 as u32;
                    let pick = ((unit(seed, j, k) * n as f64).floor() as usize).min(n - 1);
                    (u, targets[pick], (unit(seed, j, k ^ 0x5bd1) - 0.5) * 0.5)
                } else {
                    let tau = t + f64::from(j) / f64::from(lanes) * p;
                    let k = (tau / p).floor();
                    let u = tau / p - k;
                    let pick = (((f64::from(j) + unit(seed, j, 0) * 0.5) / f64::from(lanes)
                        * n as f64)
                        .floor() as usize)
                        .min(n - 1);
                    (u, targets[pick], 0.0)
                };
                let (tx, ty) = (spots[region[target]].x - ax, spots[region[target]].y - ay);
                let angle = ty.atan2(tx) + jitter;
                let length = tx.hypot(ty) + 1.0;
                let mut points: Vec<(f64, f64, f64)> = Vec::with_capacity(2);
                if particles {
                    let r = u * length;
                    points.push((r, 1.0 - u * u, 1.0));
                    if r >= 1.0 {
                        points.push((r - 1.0, 0.4 * (1.0 - u * u), 1.0));
                    }
                } else {
                    points.push(((1.0 - u) * length, 0.3 + 0.7 * u, 1.0));
                }
                for (r, b, width) in points {
                    let (qx, qy) = (ax + r * angle.cos(), ay + r * angle.sin());
                    for (k, i) in region.iter().enumerate() {
                        let e = (spots[*i].x - qx).hypot(spots[*i].y - qy);
                        out[k] = out[k].max(b * falloff(e, width));
                    }
                }
            }
            out.into_iter().map(|i| level * i).collect()
        }
        EffectKind::Burst => {
            let u = (t / 0.7) % 1.0;
            let r = u * (reach + 1.0);
            dist.iter()
                .map(|d| level * (1.0 - u) * falloff((d - r).abs(), 1.0))
                .collect()
        }
        EffectKind::Finish => {
            let u = (t / 1.4) % 1.0;
            if u < 0.7 {
                let front = reach * (1.0 - u / 0.7);
                dist.iter()
                    .map(|d| level * falloff((d - front).abs(), 1.5))
                    .collect()
            } else {
                let v = (u - 0.7) / 0.3;
                dist.iter()
                    .map(|d| if *d < 0.5 { level * (1.0 - v) } else { 0.0 })
                    .collect()
            }
        }
        EffectKind::Sweep => {
            // Bars across the rows of the region that move away from the anchor's row (or from its first
            // row), a bar every SWEEP_GAP rows, each with a dimmer row behind it.
            let y0 = match effect.anchor.as_deref().and_then(|a| face.spot(a)) {
                Some(a) => spots[a].y,
                None => region.iter().map(|i| spots[*i].y).fold(f64::MAX, f64::min),
            };
            let u = (t / 2.0) % 1.0;
            region
                .iter()
                .map(|i| {
                    let w = (u * SWEEP_GAP - (spots[*i].y - y0).abs()).rem_euclid(SWEEP_GAP);
                    level * (1.0 - w / 2.0).max(0.0)
                })
                .collect()
        }
    };
    if capturing {
        out.iter_mut().for_each(|i| *i *= CAPTURING_BRIGHTNESS);
    }
    region
        .iter()
        .zip(out)
        .map(|(i, v)| (spots[*i].id.clone(), v.clamp(0.0, 1.0)))
        .collect()
}

/// A color with channels 0–255, before the profile draws it.
pub type Pixel = [f64; 3];

/// The lit pixels of an effect at `t`.
pub fn pixels(
    effect: &Effect,
    seed: u32,
    t: f64,
    face: &Face,
    capturing: bool,
    on_off: bool,
) -> BTreeMap<String, Pixel> {
    let base = effect.base().map(f64::from);
    intensities(effect, seed, t, face, capturing, on_off)
        .into_iter()
        .filter(|(_, i)| *i > 0.0)
        .map(|(c, i)| (c, base.map(|ch| ch * i)))
        .collect()
}

/// Another effect on the same controls: the brightest of each channel (lighten).
pub fn blend(into: &mut BTreeMap<String, Pixel>, layer: &BTreeMap<String, Pixel>) {
    for (c, px) in layer {
        let old = into.entry(c.clone()).or_insert([0.0; 3]);
        for k in 0..3 {
            old[k] = old[k].max(px[k]);
        }
    }
}

/// A replaced effect: the old one fades out while the new one fades in, `a` from 0 to 1.
pub fn fade(
    old: &BTreeMap<String, Pixel>,
    new: &BTreeMap<String, Pixel>,
    a: f64,
) -> BTreeMap<String, Pixel> {
    let mut out = BTreeMap::new();
    for c in old.keys().chain(new.keys()) {
        let o = old.get(c).copied().unwrap_or([0.0; 3]);
        let n = new.get(c).copied().unwrap_or([0.0; 3]);
        out.insert(c.clone(), [0, 1, 2].map(|k| o[k] * (1.0 - a) + n[k] * a));
    }
    out
}

/// A pixel → the light the profile draws (map §1 and §2): an exact color with `rgb`, else the palette's
/// `color` or its `.dim`; on an on/off profile, on from half brightness.
pub fn quantize(px: Pixel, color: Color, feedback: &Feedback) -> Light {
    let level = px.iter().copied().fold(0.0, f64::max) / 255.0;
    let lit = |dim: bool| Light::new(Some(color), dim, Motion::Solid);
    if feedback.kind == FeedbackKind::OnOff {
        return if level >= BRIGHT {
            lit(false)
        } else {
            Light::OFF
        };
    }
    if let Some(rgb) = &feedback.rgb {
        let max = f64::from(rgb.max);
        let levels = px.map(|ch| (ch / 255.0 * max).round_ties_even().clamp(0.0, max) as u32);
        if levels.iter().all(|l| *l == 0) {
            return Light::OFF;
        }
        // The largest 0–255 value the profile scales back to the same level: frames that look the same
        // on the device compare equal, and nothing is sent again.
        let exact = levels.map(|l| (l * 255 / u32::from(rgb.max)) as u8);
        return lit(false).with_rgb(Some(Rgb(exact)));
    }
    if level >= BRIGHT {
        lit(false)
    } else if level >= DIM {
        lit(true)
    } else {
        Light::OFF
    }
}
