//! The fake protocol behaves like a bridge: commands change the devices, scenes recall, changes by hand
//! come back as updates, failures and devices away are errors.

use nu9ve_lights::fake::{FakeProtocol, Handle, World};
use nu9ve_lights::{Change, Protocol, State, Target, Update};
use serde_json::json;
use std::time::{Duration, Instant};

fn world() -> World {
    World::from_json(&json!({
        "name": "hue", "latency_ms": 5,
        "bridges": [{"id": "hue:bridge:001788fffe123456", "model": "BSB002", "state": "paired"}],
        "fixtures": [
            {"id": "hue:a", "name": "Techo", "capabilities": ["on", "brightness", "color", "temperature"],
             "room": "hue:room:sala", "state": {"on": false, "brightness": 50, "mirek": 366}},
            {"id": "hue:b", "name": "Lámpara", "capabilities": ["on", "brightness"], "room": "hue:room:sala",
             "state": {"on": true, "brightness": 20}}],
        "groups": [{"id": "hue:room:sala", "name": "Sala", "members": ["hue:a", "hue:b"], "native": true}],
        "scenes": [{"id": "hue:scene:leer", "name": "Leer", "group": "hue:room:sala",
                    "states": {"hue:a": {"on": true, "brightness": 90, "mirek": 233}}}]
    }))
    .unwrap()
}

#[test]
fn commands_scenes_and_updates() {
    let handle = Handle::new(world());
    let mut p = FakeProtocol::new(handle.clone());
    assert_eq!(p.name(), "hue");
    let snap = p.snapshot().unwrap();
    assert_eq!(snap.fixtures.len(), 2);
    assert_eq!(snap.groups[0].members, ["hue:a", "hue:b"]);

    let on = State {
        on: Some(true),
        brightness: Some(70.0),
        xy: Some([0.4, 0.4]),
        ..State::default()
    };
    p.apply(&Change {
        target: Target::Group("hue:room:sala".into()),
        state: on,
        transition_ms: 300,
    })
    .unwrap();
    let snap = p.snapshot().unwrap();
    assert_eq!(snap.fixtures[0].state.xy, Some([0.4, 0.4]));
    assert_eq!(snap.fixtures[0].state.mirek, None);
    // The lamp cannot show color: it keeps only what it can.
    assert_eq!(
        snap.fixtures[1].state,
        State {
            on: Some(true),
            brightness: Some(70.0),
            ..State::default()
        }
    );

    p.recall("hue:scene:leer", 0).unwrap();
    let ups = p.updates(Duration::from_millis(10)).unwrap();
    assert!(matches!(&ups[0], Update::State { fixture, .. } if fixture == "hue:a"));
    assert!(p.snapshot().unwrap().scenes[0].active);

    // By hand, from another thread, while the protocol waits.
    let other = handle.clone();
    let t = std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(30));
        other.with(|w| {
            w.by_hand(
                "hue:b",
                &State {
                    brightness: Some(5.0),
                    ..State::default()
                },
            )
        });
    });
    let started = Instant::now();
    let ups = p.updates(Duration::from_secs(2)).unwrap();
    t.join().unwrap();
    assert!(started.elapsed() < Duration::from_secs(1));
    assert_eq!(ups.len(), 1);
    assert!(p.updates(Duration::from_millis(10)).unwrap().is_empty());

    handle.with(|w| w.failures = 1);
    let off = State {
        on: Some(false),
        ..State::default()
    };
    let change = Change {
        target: Target::Fixture("hue:a".into()),
        state: off,
        transition_ms: 0,
    };
    assert_eq!(p.apply(&change).unwrap_err().code, "unreachable");
    p.apply(&change).unwrap();
    handle.with(|w| w.reachable("hue:b", false));
    let change = Change {
        target: Target::Fixture("hue:b".into()),
        ..change
    };
    assert_eq!(p.apply(&change).unwrap_err().code, "unreachable");
    assert_eq!(handle.with(|w| w.sent.len()), 3);
}

#[test]
fn qa_files() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("lights.json");
    std::fs::write(
        &path,
        json!({"name": "hue", "fixtures": [
        {"id": "hue:a", "name": "A", "capabilities": ["on"], "state": {"on": false}}]})
        .to_string(),
    )
    .unwrap();
    let mut p = FakeProtocol::from_file(&path).unwrap();
    let on = State {
        on: Some(true),
        ..State::default()
    };
    p.apply(&Change {
        target: Target::Fixture("hue:a".into()),
        state: on,
        transition_ms: 300,
    })
    .unwrap();
    let sent = std::fs::read_to_string(dir.path().join("lights.json.sent.ndjson")).unwrap();
    assert!(sent.contains("\"transition_ms\":300"), "{sent}");
    std::fs::write(
        dir.path().join("lights.json.hand.ndjson"),
        "{\"fixture\":\"hue:a\",\"state\":{\"on\":false}}\n",
    )
    .unwrap();
    let ups = p.updates(Duration::from_millis(500)).unwrap();
    assert_eq!(ups.len(), 1);
    assert_eq!(p.snapshot().unwrap().fixtures[0].state.on, Some(false));
    // A line is read once.
    assert!(p.updates(Duration::from_millis(100)).unwrap().is_empty());
}

#[test]
fn preview_colors() {
    use nu9ve_lights::state::preview;
    assert_eq!(
        preview(&State {
            on: Some(false),
            ..State::default()
        }),
        None
    );
    let red = preview(&State {
        xy: Some([0.675, 0.322]),
        ..State::default()
    })
    .unwrap();
    assert!(red.starts_with("#ff"), "{red}");
    let warm = preview(&State {
        mirek: Some(454),
        ..State::default()
    })
    .unwrap();
    assert!(warm.starts_with("#ff"), "{warm}");
}
