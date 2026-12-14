//! data/midi/class-vectors-v1.json: classes, discovery and the resolved layers (controller-map §7). This crate is
//! the reference: `NU9VE_WRITE_CLASS_VECTORS=1` writes `expected`; Nu9veMIDI passes the same file.

use nu9ve_midi::{CatalogItem, Discovery, MapFile, Message, Profile, bundled_profiles, resolve};
use serde_json::{Value, json};
use std::path::PathBuf;

fn path() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../data/midi/class-vectors-v1.json")
}

fn message(hex: &str) -> Message {
    let bytes: Vec<u8> = hex
        .split_whitespace()
        .map(|b| u8::from_str_radix(b, 16).unwrap())
        .collect();
    Message::parse(&bytes).unwrap()
}

fn discover(messages: &Value) -> Profile {
    let mut d = Discovery::new();
    for m in messages.as_array().unwrap() {
        d.feed(message(m.as_str().unwrap()));
    }
    d.profile()
}

fn bundled(name: &str) -> Profile {
    let text = std::fs::read_to_string(
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(format!("../../data/midi/{name}.json")),
    )
    .unwrap();
    Profile::from_json(&text).unwrap()
}

#[test]
fn class_vectors() {
    let mut v: Value = serde_json::from_str(&std::fs::read_to_string(path()).unwrap()).unwrap();
    let profiles = bundled_profiles();
    let mut got: Vec<(&str, usize, Value)> = Vec::new();
    for (i, case) in v["detect"].as_array().unwrap().iter().enumerate() {
        let profile = bundled(case["profile"].as_str().unwrap());
        let mut bare = profile.clone();
        bare.class = None;
        let out = json!({"class": profile.device_class(), "detected": bare.device_class()});
        got.push(("detect", i, out));
    }
    for (i, case) in v["discovery"].as_array().unwrap().iter().enumerate() {
        let p = discover(&case["messages"]);
        let controls: Vec<Value> = p
            .controls
            .iter()
            .map(|c| json!({"id": c.id, "label": c.label, "mode": c.mode}))
            .collect();
        got.push((
            "discovery",
            i,
            json!({"class": p.class, "controls": controls}),
        ));
    }
    for (i, case) in v["resolve"].as_array().unwrap().iter().enumerate() {
        let file: MapFile = serde_json::from_value(case["map"].clone()).unwrap();
        let catalog: Vec<CatalogItem> = serde_json::from_value(case["catalog"].clone()).unwrap();
        let discovered = case.get("discovered").map(discover);
        let port = case["port"].as_str().unwrap();
        let out = match resolve(&file, port, &profiles, discovered.as_ref(), &catalog) {
            None => Value::Null,
            Some(r) => json!({
                "class": r.class,
                "profile": r.profile,
                "mappings": r.mappings,
                "deviceMap": r.device_map(port),
            }),
        };
        got.push(("resolve", i, out));
    }
    let write = std::env::var_os("NU9VE_WRITE_CLASS_VECTORS").is_some();
    let mut failures = Vec::new();
    for (section, i, out) in got {
        let case = &mut v[section][i];
        if write {
            case["expected"] = out;
        } else if case["expected"] != out {
            failures.push(format!(
                "{}: expected {}\n got {}",
                case.get("name").or(case.get("profile")).unwrap(),
                case["expected"],
                out
            ));
        }
    }
    if write {
        std::fs::write(
            path(),
            serde_json::to_string_pretty(&v)
                .unwrap()
                .replace("\\u00a7", "§")
                + "\n",
        )
        .unwrap();
    }
    assert!(failures.is_empty(), "{}", failures.join("\n"));
}
