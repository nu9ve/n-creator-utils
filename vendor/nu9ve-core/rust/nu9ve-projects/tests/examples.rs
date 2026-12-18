//! nu9ve-projects-v1 in Rust against data/projects-examples-v1.json, written by the Python reference.

use nu9ve_projects::{host_service, parse, remote_key, snapshot_problem};
use serde_json::Value;
use std::path::Path;

fn examples() -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/projects-examples-v1.json");
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

#[test]
fn remotes_have_the_same_keys() {
    let examples = examples();
    for case in examples["remotes"].as_array().unwrap() {
        let got = remote_key(case["url"].as_str().unwrap());
        assert_eq!(
            got.as_ref().map(|k| k.key.as_str()),
            case["key"].as_str(),
            "{}",
            case["url"]
        );
        assert_eq!(
            got.map(|k| k.service),
            case["service"].as_str(),
            "{}",
            case["url"]
        );
    }
    for case in examples["hosts"].as_array().unwrap() {
        assert_eq!(
            host_service(case["host"].as_str().unwrap()),
            case["service"]
        );
    }
}

#[test]
fn snapshots_have_the_same_problems() {
    for case in examples()["snapshots"].as_array().unwrap() {
        let problem = snapshot_problem(case["text"].as_str().unwrap().as_bytes());
        assert_eq!(
            problem.as_ref().map(|p| p.code),
            case["problem"].as_str(),
            "{}",
            case["name"]
        );
        assert_eq!(
            problem.and_then(|p| p.at),
            case["at"].as_str().map(str::to_owned),
            "{}",
            case["name"]
        );
    }
}

#[test]
fn a_valid_snapshot_reads_into_types() {
    let examples = examples();
    let full = &examples["snapshots"][0];
    let snapshot = parse(full["text"].as_str().unwrap().as_bytes()).unwrap();
    assert_eq!(snapshot.device_name, "M1");
    assert_eq!(snapshot.code.len(), 7);
    let first = &snapshot.code[0];
    assert_eq!(first.key.as_deref(), Some("github.com/ana/notas"));
    assert_eq!(
        (first.state.as_str(), first.ahead, first.changes),
        ("ahead", 2, 3)
    );
    assert_eq!(
        first.last_commit.as_ref().unwrap().subject,
        "Índice por fecha"
    );
    // Two clones of one remote: the same key, two ids.
    assert_eq!(snapshot.code[5].key, first.key);
    assert_ne!(snapshot.code[5].id, first.id);
    assert_eq!(snapshot.code[3].key, None);
    assert_eq!(snapshot.code[2].branch, None);
    assert_eq!(snapshot.media[0].pending, 4);
    let bad = &examples["snapshots"]
        .as_array()
        .unwrap()
        .iter()
        .find(|c| !c["problem"].is_null())
        .unwrap();
    assert!(parse(bad["text"].as_str().unwrap().as_bytes()).is_err());
}
