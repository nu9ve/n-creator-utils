//! The protocol of §4 without sockets.

use nu9ve_surface::{
    ActionState, Argument, Color, Effect, EffectKind, Event, Item, Light, Motion, Rgb, Session,
    State, argument_key,
};
use serde_json::{Value, json};

fn object(v: Value) -> Argument {
    match v {
        Value::Object(o) => Argument::Object(o),
        _ => unreachable!(),
    }
}

fn session() -> Session {
    Session::new(
        "grid",
        None,
        vec![
            Item::trigger("deck.play_pause", "Play", "Deck").color(Color::Green),
            Item::trigger("preset.select", "Preset", "Presets").argument("a", "A"),
            Item::continuous("mixer.crossfader", "Crossfader", "Mixer").momentary(),
        ],
    )
}

fn welcome(features: Value) -> Value {
    json!({"type":"welcome","contract":"nu9ve-surface/1","agent":"0.6.1",
        "devices":[{"device":"lp-1","profile":"novation-launchpad-pro","port":"Launchpad Pro"}],
        "effects":["breathe","glow"],"fps":30,"features":features})
}

#[test]
fn hello_names_the_app_its_catalog_and_object_arguments() {
    let mut s = session();
    s.update([State::new("deck.play_pause", ActionState::Active)]);
    let hello = s.hello();
    assert_eq!(hello["type"], "hello");
    assert_eq!(hello["contract"], "nu9ve-surface/1");
    assert_eq!(hello["app"], "grid");
    assert_eq!(hello["pid"], std::process::id());
    assert!(hello["process_start_us"].as_u64().unwrap() > 0);
    assert_eq!(hello["profile_id"], Value::Null);
    assert_eq!(hello["features"], json!(["object_arguments"]));
    assert_eq!(
        hello["catalog"][0],
        json!({"id":"deck.play_pause","title":"Play","group":"Deck","kind":"trigger","color":"green"})
    );
    assert_eq!(
        hello["catalog"][1]["arguments"],
        json!([{"value":"a","title":"A"}])
    );
    assert_eq!(hello["catalog"][2]["kind"], "continuous");
    assert_eq!(hello["catalog"][2]["momentary"], true);
    assert_eq!(
        hello["states"],
        json!([{"action":"deck.play_pause","state":"active"}])
    );
}

#[test]
fn only_changes_are_sent_and_nothing_while_disconnected() {
    let mut s = session();
    assert_eq!(
        s.update([State::new("deck.play_pause", ActionState::Active)]),
        None
    );
    s.hello();
    assert_eq!(
        s.update([State::new("deck.play_pause", ActionState::Active)]),
        None
    );
    let light = Light::new(Some(Color::Blue), true, Motion::Pulse).with_rgb(Rgb::parse("#2040ff"));
    let m = s
        .update([
            State::new("deck.play_pause", ActionState::Active),
            State::new("preset.select", ActionState::Warning)
                .argument("a")
                .light(light),
        ])
        .unwrap();
    assert_eq!(
        m,
        json!({"type":"states","states":[{"action":"preset.select","argument":"a","state":"warning",
            "light":{"color":"blue","dim":true,"motion":"pulse","rgb":"#2040ff"}}]})
    );
    assert_eq!(s.focus(), Some(json!({"type":"focus","active":true})));
    s.lost();
    assert_eq!(s.focus(), None);
}

#[test]
fn object_arguments_wait_for_an_agent_that_routes_them() {
    let hot_cue = object(json!({"slot":1,"deck":"a"}));
    let same = object(json!({"deck":"a","slot":1}));
    assert_eq!(argument_key(Some(&hot_cue)), argument_key(Some(&same)));
    assert_ne!(
        argument_key(Some(&Argument::Text(r#"{"deck":"a","slot":1}"#.into()))),
        argument_key(Some(&same))
    );

    // An agent without the feature never hears them: it would read the state without argument.
    let mut old = session();
    old.update([State::new("deck.hot_cue", ActionState::Active).argument(hot_cue.clone())]);
    assert_eq!(old.hello()["states"], json!([]));
    let (_, replies) = old.receive(&welcome(json!([])));
    assert!(replies.iter().all(|r| r["type"] != "states"));
    assert!(!old.object_arguments());
    assert_eq!(
        old.update([State::new("deck.hot_cue", ActionState::Available).argument(same.clone())]),
        None
    );

    // One that names it gets them right after its welcome, and every change after.
    let mut s = session();
    s.update([State::new("deck.hot_cue", ActionState::Active).argument(hot_cue)]);
    s.hello();
    let (_, replies) = s.receive(&welcome(json!(["object_arguments"])));
    assert!(s.object_arguments());
    assert_eq!(
        replies[0],
        json!({"type":"states","states":[{"action":"deck.hot_cue","argument":{"deck":"a","slot":1},"state":"active"}]})
    );
    // The same object with its keys in another order is the same state.
    assert_eq!(
        s.update([State::new("deck.hot_cue", ActionState::Active).argument(same)]),
        None
    );
    let (event, _) = s.receive(
        &json!({"type":"action","action":"deck.hot_cue","argument":{"deck":"b","slot":2},
        "device":"lp-1","control":"pad-1-2","via":"page","host_ns":7}),
    );
    let Some(Event::Action(a)) = event else {
        panic!()
    };
    assert_eq!(a.argument, Some(object(json!({"deck":"b","slot":2}))));
    assert_eq!(
        (a.control.as_str(), a.via.as_str(), a.host_ns),
        ("pad-1-2", "page", 7)
    );
}

#[test]
fn welcome_replays_the_effects_this_agent_draws_and_a_lost_moment_is_dropped() {
    let mut s = session();
    let mut glow = Effect::new("glow", EffectKind::Glow);
    glow.level = Some(1.5);
    s.effect(glow.clone());
    s.effect(Effect::new("sweep", EffectKind::Sweep));
    let mut moment = Effect::new("done", EffectKind::Burst);
    moment.once = true;
    s.effect(moment);
    s.hello();
    let (event, replies) = s.receive(&welcome(json!([])));
    assert!(
        matches!(event, Some(Event::Welcome { ref agent, ref devices }) if agent == "0.6.1" && devices[0].mode_ok)
    );
    assert_eq!(s.fps(), Some(30));
    // Glow is drawn (clamped); sweep and burst are not in this agent's list.
    assert_eq!(
        replies,
        [
            json!({"type":"effect","id":"glow","kind":"glow","color":"white","region":"all","level":1.0})
        ]
    );
    assert_eq!(s.effect(glow), None, "the same effect again sends nothing");
    assert_eq!(
        s.stop_effect("sweep"),
        None,
        "not drawn here, nothing to stop"
    );
    s.lost();
    assert_eq!(
        s.effects()
            .iter()
            .map(|e| e.id.as_str())
            .collect::<Vec<_>>(),
        ["glow"]
    );
}

#[test]
fn leaving_turns_every_action_off_and_stops_every_effect() {
    let mut s = session();
    s.update([
        State::new("deck.play_pause", ActionState::Active).light(Light::solid(Color::Red)),
        State::new("deck.hot_cue", ActionState::Active).argument(object(json!({"deck":"a"}))),
    ]);
    s.effect(Effect::new("glow", EffectKind::Glow));
    s.hello();
    s.receive(&welcome(json!(["object_arguments"])));
    let out = s.leave();
    assert_eq!(out.len(), 2);
    let states = out[0]["states"].as_array().unwrap();
    assert!(
        states
            .iter()
            .all(|x| x["state"] == "off" && x.get("light").is_none())
    );
    let names: Vec<String> = states
        .iter()
        .map(|x| {
            format!(
                "{}{}",
                x["action"].as_str().unwrap(),
                x.get("argument").map_or(String::new(), |a| a.to_string())
            )
        })
        .collect();
    assert!(names.contains(&"deck.play_pause".to_owned()));
    assert!(names.contains(&r#"deck.hot_cue{"deck":"a"}"#.to_owned()));
    assert!(names.contains(&r#"preset.select"a""#.to_owned()));
    assert!(names.contains(&"mixer.crossfader".to_owned()));
    assert_eq!(out[1], json!({"type":"effect_stop","id":"glow"}));
    assert_eq!(s.bye(), json!({"type":"bye"}));
}

#[test]
fn pages_devices_and_unknown_messages() {
    let mut s = session();
    s.hello();
    let (e, _) = s.receive(&json!({"type":"page","page":true,"pinned":true,"device":"lp-1"}));
    assert_eq!(
        e,
        Some(Event::Page {
            device: "lp-1".into(),
            page: true,
            pinned: true
        })
    );
    assert_eq!(s.pages().get("lp-1"), Some(&true));
    s.receive(&json!({"type":"page","page":false,"pinned":true,"device":"lp-1"}));
    assert!(s.pages().is_empty());
    let (e, _) = s.receive(&json!({"type":"devices","devices":[{"device":"lp-1","profile":null,"port":"X","mode_ok":false},{"port":"no id"}]}));
    let Some(Event::Devices(d)) = e else { panic!() };
    assert_eq!(d.len(), 1);
    assert!(!d[0].mode_ok);
    assert_eq!(s.receive(&json!({"type":"something_new"})).0, None);
    assert_eq!(s.receive(&json!({"type":"action"})).0, None);
    assert_eq!(
        s.receive(&json!({"type":"released"})).0,
        Some(Event::Released)
    );
    let (e, _) = s.receive(&json!({"type":"effect_unknown","id":"beat"}));
    assert_eq!(e, Some(Event::EffectUnknown("beat".into())));
}

#[test]
fn hidden_is_sent_once_while_connected_and_said_again_in_hello() {
    let mut s = session();
    // Hidden before it connects: nothing to send, and `hello` says it.
    assert_eq!(s.set_hidden(true), None);
    assert!(s.hidden());
    assert_eq!(s.hello()["hidden"], true);
    assert_eq!(s.set_hidden(true), None, "no change, nothing");
    assert_eq!(
        s.set_hidden(false),
        Some(json!({"type":"hidden","hidden":false}))
    );
    assert!(s.hello().get("hidden").is_none());
}
