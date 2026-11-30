//! data/lights-examples-v1.json, the examples of the contract, against this crate.

use nu9ve_lights::hold::Holds;
use nu9ve_lights::library::{self, Layer};
use nu9ve_lights::{Capability, State, id, queue};
use serde_json::{Value, json};
use std::collections::BTreeMap;

fn examples() -> Value {
    let path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../data/lights-examples-v1.json"
    );
    serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap()
}

fn caps(v: &Value) -> Vec<Capability> {
    v.as_array()
        .unwrap()
        .iter()
        .map(|c| Capability::parse(c.as_str().unwrap()).unwrap())
        .collect()
}

#[test]
fn ids() {
    for case in examples()["ids"].as_array().unwrap() {
        let got = id::kind(case["id"].as_str().unwrap()).map(|k| k.as_str());
        assert_eq!(got, case["kind"].as_str(), "{case}");
    }
}

#[test]
fn states() {
    for case in examples()["states"].as_array().unwrap() {
        assert_eq!(
            State::problem(&case["state"]),
            case["problem"].as_str(),
            "{case}"
        );
    }
}

#[test]
fn diffs() {
    for case in examples()["diffs"].as_array().unwrap() {
        let wanted = State::parse(&case["wanted"]).unwrap();
        let read = State::read(&case["read"]);
        let got = wanted.diff(&read, &caps(&case["capabilities"]));
        assert_eq!(got.to_json(), case["send"], "{}", case["name"]);
    }
}

fn layer(name: &str) -> Layer {
    match name {
        "suite" => Layer::Suite,
        "app" => Layer::App,
        _ => Layer::Profile,
    }
}

#[test]
fn files() {
    for case in examples()["files"].as_array().unwrap() {
        let got = library::parse(
            case["text"].as_str().unwrap().as_bytes(),
            layer(case["layer"].as_str().unwrap()),
            case["app"].as_str(),
        );
        assert_eq!(
            got.as_ref().err().copied(),
            case["problem"].as_str(),
            "{}",
            case["name"]
        );
        if let Ok(doc) = got {
            // What the agent writes reads back the same.
            let again = library::parse(
                doc.to_json().to_string().as_bytes(),
                doc.layer,
                doc.app.as_deref(),
            )
            .unwrap();
            assert_eq!(again.looks, doc.looks, "{}", case["name"]);
        }
    }
}

#[test]
fn layers() {
    for case in examples()["layers"].as_array().unwrap() {
        let doc = |key: &str, l: Layer| {
            (!case[key].is_null()).then(|| {
                library::parse(
                    case[key].to_string().as_bytes(),
                    l,
                    case[key]["app"].as_str(),
                )
                .unwrap()
            })
        };
        let (s, a, p) = (
            doc("suite", Layer::Suite),
            doc("app", Layer::App),
            doc("profile", Layer::Profile),
        );
        let view = library::resolve(s.as_ref(), a.as_ref(), p.as_ref());
        let want = &case["view"];
        assert_eq!(json!(view.favorites), want["favorites"], "{}", case["name"]);
        assert_eq!(json!(view.own), want["own"], "{}", case["name"]);
        assert_eq!(json!(view.chosen), want["chosen"], "{}", case["name"]);
        assert_eq!(json!(view.suite), want["suite"], "{}", case["name"]);
        assert_eq!(json!(view.missing), want["missing"], "{}", case["name"]);
        let layers: BTreeMap<String, Value> = view
            .looks
            .iter()
            .map(|(l, look)| (look.id.clone(), json!(l.as_str())))
            .collect();
        assert_eq!(json!(layers), want["layers"], "{}", case["name"]);
        let transitions: Vec<&str> = view.transitions.iter().map(|t| t.id.as_str()).collect();
        assert_eq!(json!(transitions), want["transitions"], "{}", case["name"]);
    }
}

#[test]
fn holds() {
    let full = [
        Capability::On,
        Capability::Brightness,
        Capability::Color,
        Capability::Temperature,
    ];
    for case in examples()["holds"].as_array().unwrap() {
        let mut reads: BTreeMap<String, State> = case["fixtures"]
            .as_object()
            .unwrap()
            .iter()
            .map(|(k, v)| (k.clone(), State::read(v)))
            .collect();
        let mut holds = Holds::default();
        for (step, want) in case["steps"]
            .as_array()
            .unwrap()
            .iter()
            .zip(case["results"].as_array().unwrap())
        {
            let mut sent = serde_json::Map::new();
            match step["do"].as_str().unwrap() {
                "set" => {
                    for (fixture, wanted) in step["states"].as_object().unwrap() {
                        let wanted = State::parse(wanted).unwrap();
                        let read = reads[fixture].clone();
                        if let Some(hold) = step["hold"].as_str() {
                            holds.take(hold, fixture, &read, Some(&wanted.only(&full)));
                        }
                        let change = wanted.diff(&read, &full);
                        if !change.is_empty() {
                            sent.insert(fixture.clone(), change.to_json());
                            reads.insert(fixture.clone(), read.merge(&change));
                        }
                    }
                }
                "by_hand" => {
                    for (fixture, state) in step["states"].as_object().unwrap() {
                        let next = reads[fixture].merge(&State::read(state));
                        reads.insert(fixture.clone(), next);
                    }
                }
                _ => {
                    let back =
                        holds.release(step["hold"].as_str().unwrap(), |f| reads.get(f).cloned());
                    for (fixture, previous) in back {
                        let change = previous.diff(&reads[&fixture], &full);
                        if !change.is_empty() {
                            sent.insert(fixture.clone(), change.to_json());
                            let next = reads[&fixture].merge(&change);
                            reads.insert(fixture, next);
                        }
                    }
                }
            }
            assert_eq!(
                Value::Object(sent),
                want["sent"],
                "{}: {step}",
                case["name"]
            );
            let got: BTreeMap<String, Value> = reads
                .iter()
                .map(|(k, v)| (k.clone(), v.to_json()))
                .collect();
            assert_eq!(json!(got), want["reads"], "{}: {step}", case["name"]);
        }
        assert!(holds.active().is_empty(), "{}", case["name"]);
    }
}

#[test]
fn queues() {
    for case in examples()["queues"].as_array().unwrap() {
        let events: Vec<(u64, String, State)> = case["events"]
            .as_array()
            .unwrap()
            .iter()
            .map(|e| {
                (
                    e["t"].as_u64().unwrap(),
                    e["target"].as_str().unwrap().to_owned(),
                    State::read(&e["state"]),
                )
            })
            .collect();
        let sent: Vec<Value> = queue::simulate(case["interval_ms"].as_u64().unwrap(), &events)
            .into_iter()
            .map(|(t, target, state)| json!({"t": t, "target": target, "state": state.to_json()}))
            .collect();
        assert_eq!(json!(sent), case["sent"], "{}", case["name"]);
    }
}

#[test]
fn builtin_transitions_match() {
    let want = &examples()["builtin_transitions"];
    let got: Vec<Value> = library::builtin_transitions()
        .iter()
        .map(|t| json!({"id": t.id, "title": t.title, "ms": t.ms}))
        .collect();
    assert_eq!(&json!(got), want);
}
