//! data/midi/effect-vectors-v1.json, written by scripts/effect-vectors.py (the reference of
//! nu9ve-surface-v1 §4.1), against this crate: the same reads, regions, seeds and pixels, ±1 per channel.

use nu9ve_midi::effect::{self, Effect, Face, Read};
use nu9ve_midi::{Color, Feedback, FeedbackKind, Light, LightBoard, Profile, bundled_profiles};
use serde_json::{Value, json};
use std::collections::BTreeMap;

fn vectors() -> Value {
    let text = include_str!("../../../data/midi/effect-vectors-v1.json");
    serde_json::from_str(text).unwrap()
}

fn launchpad() -> Profile {
    bundled_profiles()
        .into_iter()
        .find(|p| p.id == "novation-launchpad-pro")
        .unwrap()
}

fn effect(v: &Value) -> Effect {
    match Effect::read(v) {
        Read::Effect(e) => e,
        other => panic!("{v}: {other:?}"),
    }
}

fn hex(px: &effect::Pixel) -> [i64; 3] {
    px.map(|c| c.round().clamp(0.0, 255.0) as i64)
}

fn parse(text: &str) -> [i64; 3] {
    let v = i64::from_str_radix(&text[1..], 16).unwrap();
    [v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff]
}

fn check(name: &str, got: &BTreeMap<String, effect::Pixel>, expect: &Value) {
    let expect = expect.as_object().unwrap();
    let lit: BTreeMap<&String, [i64; 3]> = got
        .iter()
        .map(|(c, p)| (c, hex(p)))
        .filter(|(_, p)| *p != [0, 0, 0])
        .collect();
    for (control, want) in expect {
        let want = parse(want.as_str().unwrap());
        let have = got.get(control).map_or([0, 0, 0], hex);
        assert!(
            (0..3).all(|k| (have[k] - want[k]).abs() <= 1),
            "{name}: {control} is {have:?}, expected {want:?}"
        );
    }
    for (control, have) in lit {
        assert!(
            expect.contains_key(control.as_str()) || have.iter().all(|c| *c <= 1),
            "{name}: {control} is lit {have:?} and should not be"
        );
    }
}

#[test]
fn reads_seeds_and_regions_are_the_reference() {
    let v = vectors();
    for r in v["reads"].as_array().unwrap() {
        let read = Effect::read(&r["message"]);
        match r["status"].as_str().unwrap() {
            "ok" => {
                let e = effect(&r["message"]);
                let want = &r["effect"];
                assert_eq!(e.id, want["id"].as_str().unwrap());
                assert_eq!(e.kind.name(), want["kind"].as_str().unwrap());
                assert_eq!(e.anchor.as_deref(), want["anchor"].as_str());
                assert_eq!(e.color.name(), want["color"].as_str().unwrap());
                assert_eq!(e.rgb.map(|c| c.hex()).as_deref(), want["rgb"].as_str());
                assert_eq!(e.energy, want["energy"].as_f64().unwrap());
                assert_eq!(e.level, want["level"].as_f64().unwrap());
                assert_eq!(e.once, want["once"].as_bool().unwrap());
                let region = match &e.region {
                    effect::Region::Quadrant => json!("quadrant"),
                    effect::Region::Ring => json!("ring"),
                    effect::Region::All => json!("all"),
                    effect::Region::Controls(c) => json!(c),
                };
                assert_eq!(region, want["region"], "{}", r["message"]);
            }
            "unknown" => assert_eq!(read, Read::Unknown(r["id"].as_str().unwrap().into())),
            _ => assert!(
                matches!(read, Read::Invalid(_)),
                "{}: {read:?}",
                r["message"]
            ),
        }
    }
    for (id, seed) in v["seeds"].as_object().unwrap() {
        assert_eq!(u64::from(effect::fnv1a(id)), seed.as_u64().unwrap(), "{id}");
    }
    for u in v["units"].as_array().unwrap() {
        let got = effect::unit(
            u["seed"].as_u64().unwrap() as u32,
            u["lane"].as_u64().unwrap() as u32,
            u["cycle"].as_u64().unwrap() as u32,
        );
        assert!((got - u["expect"].as_f64().unwrap()).abs() < 1e-8);
    }
    let face = Face::new(&launchpad());
    for r in v["regions"].as_array().unwrap() {
        let got = face.region_ids(&effect(&r["effect"]));
        assert_eq!(json!(got), r["expect"], "{}", r["effect"]);
    }
    assert_eq!(v["fps"], effect::FPS);
    assert_eq!(v["fade"], effect::FADE);
}

#[test]
fn every_effect_draws_the_pixels_of_the_reference() {
    let v = vectors();
    let face = Face::new(&launchpad());
    for case in v["frames"].as_array().unwrap() {
        let name = case["name"].as_str().unwrap();
        let e = effect(&case["effect"]);
        let (capturing, on_off) = (
            case["capturing"].as_bool().unwrap(),
            case["onOff"].as_bool().unwrap(),
        );
        for frame in case["frames"].as_array().unwrap() {
            let t = frame["t"].as_f64().unwrap();
            let got = effect::pixels(&e, e.seed(), t, &face, capturing, on_off);
            check(&format!("{name} at {t}"), &got, &frame["expect"]);
        }
    }
    let c = &v["composed"];
    let glow = effect(&c["effects"][0]);
    let old = effect(&c["effects"][1]);
    let new = effect(&c["replace"]);
    for frame in c["frames"].as_array().unwrap() {
        let t = frame["t"].as_f64().unwrap();
        let since = frame["sinceReplace"].as_f64().unwrap();
        // The replaced effect keeps its seed and its clock.
        let mixed = effect::fade(
            &effect::pixels(&old, old.seed(), t, &face, false, false),
            &effect::pixels(&new, new.seed(), t, &face, false, false),
            (since / effect::FADE).clamp(0.0, 1.0),
        );
        let mut out = effect::pixels(&glow, glow.seed(), t, &face, false, false);
        effect::blend(&mut out, &mixed);
        check(&format!("composed at {t}"), &out, &frame["expect"]);
    }
}

#[test]
fn a_pixel_becomes_the_light_of_each_kind_of_profile() {
    let v = vectors();
    let rgb = launchpad().feedback.unwrap();
    let palette = Feedback {
        rgb: None,
        rgb_batch: None,
        ..rgb.clone()
    };
    let on_off = Feedback {
        kind: FeedbackKind::OnOff,
        palette: BTreeMap::new(),
        ..palette.clone()
    };
    let light = |want: &Value| -> Light {
        if want.is_null() {
            return Light::OFF;
        }
        let color = Color::from_name(want["color"].as_str().unwrap());
        Light::new(
            color,
            want["dim"].as_bool().unwrap_or(false),
            nu9ve_midi::Motion::Solid,
        )
        .with_rgb(want["rgb"].as_str().and_then(nu9ve_midi::Rgb::parse))
    };
    for q in v["quantize"].as_array().unwrap() {
        let px: Vec<f64> = q["pixel"]
            .as_array()
            .unwrap()
            .iter()
            .map(|c| c.as_f64().unwrap())
            .collect();
        let px = [px[0], px[1], px[2]];
        let color = Color::from_name(q["color"].as_str().unwrap()).unwrap();
        assert_eq!(effect::quantize(px, color, &rgb), light(&q["rgb"]), "{q}");
        assert_eq!(
            effect::quantize(px, color, &palette),
            light(&q["palette"]),
            "{q}"
        );
        assert_eq!(
            effect::quantize(px, color, &on_off),
            light(&q["onOff"]),
            "{q}"
        );
    }
}

fn hexes(messages: &[Vec<u8>]) -> Vec<String> {
    messages
        .iter()
        .map(|m| {
            m.iter()
                .map(|b| format!("{b:02X}"))
                .collect::<Vec<_>>()
                .join(" ")
        })
        .collect()
}

#[test]
fn a_batched_board_packs_still_lights_and_leaves_one_alone() {
    let profile = launchpad();
    let mut board = LightBoard::new(profile.clone()).with_batches(true);
    // Connect: init, then all 96 lights off in one palette message.
    let fresh = hexes(&board.forget());
    assert_eq!(fresh.len(), 2, "{fresh:?}");
    assert_eq!(fresh[0], "F0 00 20 29 02 10 2C 03 F7");
    assert!(fresh[1].starts_with("F0 00 20 29 02 10 0A 5B 00 5C 00"));
    assert_eq!(fresh[1].split(' ').count(), 7 + 96 * 2 + 1);

    // One light: its usual message.
    let one = BTreeMap::from([("pad-1-1".to_owned(), Light::solid(Color::Green))]);
    assert_eq!(hexes(&board.update(&one)), ["90 51 15"]);

    // Two exact colors, a palette one and a pulse: one RGB message, the palette one with the first light
    // going off in one palette message, and the pulse as always.
    let exact = |c| Light::solid(Color::Cyan).with_rgb(Some(nu9ve_midi::Rgb(c)));
    let many = BTreeMap::from([
        ("pad-1-7".to_owned(), exact([0x40, 0xa9, 0xf5])),
        ("pad-1-8".to_owned(), exact([0xff, 0xff, 0xff])),
        ("pad-2-8".to_owned(), Light::solid(Color::Red)),
        (
            "top-1".to_owned(),
            Light::new(Some(Color::Blue), false, nu9ve_midi::Motion::Pulse),
        ),
    ]);
    let sent = hexes(&board.update(&many));
    assert_eq!(
        sent,
        [
            "B0 5B 2D",
            "F0 00 20 29 02 10 28 5B 2D F7",
            "F0 00 20 29 02 10 0A 51 00 4E 05 F7",
            "F0 00 20 29 02 10 0B 57 10 2A 3D 58 3F 3F 3F F7",
        ],
        "{sent:?}"
    );

    // Unbatched, the same board sends one message per light, as before.
    let mut plain = LightBoard::new(profile);
    assert_eq!(plain.forget().len(), 1 + 96);
}

#[test]
fn the_launchpad_says_its_mode_by_sysex() {
    let feedback = launchpad().feedback.unwrap();
    let programmer = [0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x2f, 0x03, 0xf7];
    let note = [0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x2f, 0x00, 0xf7];
    let live = [0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x2d, 0x00, 0xf7];
    assert_eq!(feedback.mode_status(&programmer), Some(true));
    assert_eq!(feedback.mode_status(&note), Some(false));
    assert_eq!(feedback.mode_status(&live), Some(false));
    assert_eq!(
        feedback.mode_status(&[0xf0, 0x7e, 0x7f, 0x06, 0x02, 0xf7]),
        None
    );
    assert_eq!(
        hexes(&feedback.mode_queries()),
        ["F0 00 20 29 02 10 2D F7", "F0 00 20 29 02 10 2F F7"]
    );
}

#[test]
fn batches_and_mode_are_checked() {
    let mut p = launchpad();
    let fb = p.feedback.as_mut().unwrap();
    fb.palette_batch.as_mut().unwrap().item = "{number}".into();
    assert!(p.validate().is_err(), "a palette item needs {{value}}");
    let mut p = launchpad();
    p.feedback.as_mut().unwrap().rgb = None;
    assert!(p.validate().is_err(), "rgbBatch needs rgb");
    let mut p = launchpad();
    p.feedback.as_mut().unwrap().mode.as_mut().unwrap().status[0].message = "F0 2D F7".into();
    assert!(p.validate().is_err(), "a status needs {{value}}");
}
