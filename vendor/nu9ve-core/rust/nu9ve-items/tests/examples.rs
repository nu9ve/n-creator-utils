//! nu9ve-items-v1 against data/items-examples-v1.json, case by case, and the writer on a real folder.

use nu9ve_items::{
    Writer, WriterError, directory_for, is_app, is_month_file, next_problem, problem, read_app,
    read_folder, read_root, resolve,
};
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;

fn examples() -> Value {
    let path =
        std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/items-examples-v1.json");
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

fn cases<'a>(root: &'a Value, key: &str) -> &'a Vec<Value> {
    root[key].as_array().unwrap()
}

#[test]
fn folders_follow_the_examples_on_both_systems() {
    let root = examples();
    for case in cases(&root, "folders") {
        let env = case["env"].as_object().unwrap();
        let lookup = |k: &str| env.get(k).and_then(Value::as_str).map(str::to_owned);
        let dir = directory_for(
            case["platform"] == "windows",
            &lookup,
            case["qa_root"].as_str(),
        );
        assert_eq!(
            dir.map(|d| d.to_string_lossy().into_owned()).as_deref(),
            case["dir"].as_str(),
            "{case}"
        );
    }
}

#[test]
fn only_app_folders_and_month_files_are_listed() {
    let root = examples();
    for case in cases(&root, "names") {
        let name = case["name"].as_str().unwrap();
        let got = if case["kind"] == "app" {
            is_app(name)
        } else {
            is_month_file(name)
        };
        assert_eq!(got, case["listed"].as_bool().unwrap(), "{name}");
    }
}

#[test]
fn every_version_gets_its_problem() {
    let root = examples();
    for case in cases(&root, "records") {
        let pad = "a".repeat(case["pad"].as_u64().unwrap() as usize);
        let text = case["text"].as_str().unwrap().replace("@PAD@", &pad);
        assert_eq!(
            problem(text.as_bytes()).as_deref(),
            case["problem"].as_str(),
            "{}",
            case["name"]
        );
    }
}

#[test]
fn the_writer_accepts_the_next_version_as_the_examples_say() {
    let root = examples();
    for case in cases(&root, "next") {
        let last = (!case["last"].is_null()).then_some(&case["last"]);
        let got = next_problem(last, case["last_seq"].as_u64().unwrap(), &case["new"]);
        assert_eq!(got, case["problem"].as_str(), "{}", case["name"]);
    }
}

#[test]
fn a_folder_reads_as_the_examples_say() {
    let root = examples();
    for case in cases(&root, "reads") {
        let logs: BTreeMap<String, Vec<u8>> = case["logs"]
            .as_object()
            .unwrap()
            .iter()
            .map(|(k, v)| (k.clone(), v.as_str().unwrap().as_bytes().to_vec()))
            .collect();
        let index = case["index"].as_str().map(str::as_bytes);
        let folder = read_folder(case["app"].as_str().unwrap(), index, &logs);
        let got: Vec<Value> = folder
            .versions()
            .map(|d| json!({"id": d["id"], "rev": d["rev"], "seq": d["seq"], "deleted": d["deleted"]}))
            .collect();
        assert_eq!(Value::Array(got), case["items"], "{}", case["name"]);
        assert_eq!(
            folder.invalid as u64,
            case["invalid"].as_u64().unwrap(),
            "{}",
            case["name"]
        );
        assert_eq!(
            folder.conflicts as u64,
            case["conflicts"].as_u64().unwrap(),
            "{}",
            case["name"]
        );
    }
}

#[test]
fn views_with_annotations_match_the_examples() {
    let root = examples();
    for case in cases(&root, "resolves") {
        let versions: Vec<&Value> = case["folders"]
            .as_object()
            .unwrap()
            .values()
            .flat_map(|v| v.as_array().unwrap())
            .collect();
        let got: Vec<Value> = resolve(versions)
            .into_iter()
            .map(|(v, _)| {
                json!({"app": v.app, "id": v.id, "kind": v.kind, "title": v.title, "tags": v.tags,
                       "done": v.done, "pinned": v.pinned, "project": v.project,
                       "annotated_by": v.annotated_by.iter().map(|k| json!({"app": k.app, "id": k.id})).collect::<Vec<_>>()})
            })
            .collect();
        assert_eq!(Value::Array(got), case["views"], "{}", case["name"]);
    }
}

fn fields(value: Value) -> Map<String, Value> {
    value.as_object().unwrap().clone()
}

#[test]
fn the_writer_creates_updates_deletes_and_purges() {
    let tmp = tempfile::tempdir().unwrap();
    let writer = Writer::open(tmp.path(), "example-app").unwrap();
    let note = writer
        .create(
            "note",
            fields(json!({"privacy": "personal", "text": "secreto", "body": {"input": "typed"}})),
        )
        .unwrap();
    let id = note["id"].as_str().unwrap().to_owned();
    assert_eq!(
        (note["rev"].as_u64(), note["seq"].as_u64()),
        (Some(1), Some(1))
    );
    assert_eq!(note["created_at"], note["updated_at"]);

    let second = writer
        .update(&id, fields(json!({"tags": ["voz"]})))
        .unwrap();
    assert_eq!(
        (second["rev"].as_u64(), second["seq"].as_u64()),
        (Some(2), Some(2))
    );
    assert_eq!(second["text"], "secreto");

    let other = writer
        .create(
            "idea",
            fields(json!({"privacy": "personal", "title": "otra", "body": {}})),
        )
        .unwrap();
    assert_eq!(other["seq"].as_u64(), Some(3));

    // A reader that only sees the log gets the same as one that uses the index.
    std::fs::remove_file(tmp.path().join("example-app/index.json")).unwrap();
    let folder = read_app(tmp.path(), "example-app");
    assert_eq!(folder.items.len(), 2);
    assert_eq!(folder.items[&id]["rev"].as_u64(), Some(2));

    let gone = writer.delete(&id).unwrap();
    assert_eq!(gone["deleted"], true);
    let log = std::fs::read_dir(tmp.path().join("example-app/log"))
        .unwrap()
        .map(|e| std::fs::read_to_string(e.unwrap().path()).unwrap())
        .collect::<String>();
    assert!(!log.contains("secreto"), "the purge leaves no text behind");
    assert_eq!(log.lines().count(), 2, "the tombstone and the idea");

    assert!(matches!(
        writer.update(&id, fields(json!({"text": "vuelve"}))),
        Err(WriterError::Refused("deleted_item"))
    ));
    assert!(matches!(
        writer.update("6f0c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f", Map::new()),
        Err(WriterError::Unknown(_))
    ));
    assert!(matches!(
        writer.create("note", fields(json!({"privacy": "personal", "body": {}}))),
        Err(WriterError::Invalid(code)) if code == "bad_body"
    ));

    let all = read_root(tmp.path());
    let views = resolve(all.values().flat_map(|f| f.versions()));
    assert_eq!(views.len(), 1, "the deleted note is not shown");
    assert_eq!(views[0].0.title.as_deref(), Some("otra"));
}

#[test]
fn an_annotation_from_another_app_shows_in_the_view() {
    let tmp = tempfile::tempdir().unwrap();
    let notes = Writer::open(tmp.path(), "example-app").unwrap();
    let note = notes
        .create(
            "note",
            fields(json!({"privacy": "personal", "text": "hola", "body": {"input": "typed"}})),
        )
        .unwrap();
    let organizer = Writer::open(tmp.path(), "organizer").unwrap();
    organizer
        .create(
            "annotation",
            fields(json!({"privacy": "personal",
                "refs": [{"rel": "annotates", "target": {"app": "example-app", "kind": "note", "id": note["id"]}}],
                "body": {"set": {"done": true, "tags_add": ["revisar"]}}})),
        )
        .unwrap();
    let all = read_root(tmp.path());
    let views = resolve(all.values().flat_map(|f| f.versions()));
    assert_eq!(views.len(), 1);
    assert!(views[0].0.done);
    assert_eq!(views[0].0.tags, ["revisar"]);
}

#[cfg(unix)]
#[test]
fn folders_and_files_are_private() {
    use std::os::unix::fs::PermissionsExt;
    let tmp = tempfile::tempdir().unwrap();
    let writer = Writer::open(tmp.path(), "example-app").unwrap();
    writer
        .create("idea", fields(json!({"privacy": "personal", "body": {}})))
        .unwrap();
    let mode = |p: &std::path::Path| std::fs::metadata(p).unwrap().permissions().mode() & 0o777;
    assert_eq!(mode(writer.dir()), 0o700);
    assert_eq!(mode(&writer.dir().join("index.json")), 0o600);
    let month = std::fs::read_dir(writer.dir().join("log"))
        .unwrap()
        .next()
        .unwrap()
        .unwrap()
        .path();
    assert_eq!(mode(&month), 0o600);
}
