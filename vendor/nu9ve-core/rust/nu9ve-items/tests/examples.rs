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

// --- 1.1: replicas, the writer of a replica and nu9ve-items-feed/1 ------------------------------------------------

use nu9ve_items::{
    ReplicaWriter, Step, base_parts, head_problem, is_replica, join, plan, read_sources,
    replica_apply, spill, take,
};

fn brief(doc: &Value) -> Value {
    json!({"id": doc["id"], "rev": doc["rev"], "seq": doc["seq"], "deleted": doc["deleted"]})
}

#[test]
fn only_well_named_replicas_are_read() {
    let root = examples();
    for case in cases(&root, "replica_paths") {
        let got = is_replica(
            case["space_id"].as_str().unwrap(),
            case["device_id"].as_str().unwrap(),
            case["app"].as_str().unwrap(),
        );
        assert_eq!(got, case["listed"].as_bool().unwrap(), "{case}");
    }
}

#[test]
fn replicas_join_the_local_folders_by_app_and_id() {
    let root = examples();
    for case in cases(&root, "joins") {
        let folders: Vec<(&str, Vec<&Value>)> = case["folders"]
            .as_array()
            .unwrap()
            .iter()
            .map(|f| {
                (
                    f["path"].as_str().unwrap(),
                    f["items"].as_array().unwrap().iter().collect(),
                )
            })
            .collect();
        let (winners, conflicts) = join(&folders);
        let got: Vec<Value> = winners
            .values()
            .map(|w| {
                json!({"app": w.version["app"], "id": w.version["id"], "rev": w.version["rev"],
                       "deleted": w.version["deleted"], "from": w.from})
            })
            .collect();
        assert_eq!(Value::from(got), case["items"], "{}", case["name"]);
        assert_eq!(
            conflicts as u64,
            case["conflicts"].as_u64().unwrap(),
            "{}",
            case["name"]
        );
    }
}

#[test]
fn the_writer_of_a_replica_follows_the_examples() {
    let root = examples();
    for case in cases(&root, "replicas") {
        let latest: BTreeMap<String, Value> = case["before"]
            .as_array()
            .unwrap()
            .iter()
            .map(|d| (d["id"].as_str().unwrap().to_owned(), d.clone()))
            .collect();
        let got = replica_apply(
            &latest,
            case["before_seq"].as_u64().unwrap(),
            case["lines"].as_array().unwrap(),
            case["device_id"].as_str().unwrap(),
            case["app"].as_str().unwrap(),
        );
        let name = case["name"].as_str().unwrap();
        let written: Vec<Value> = got.written.iter().map(brief).collect();
        assert_eq!(Value::from(written), case["written"], "{name}");
        assert_eq!(got.seq, case["seq"].as_u64().unwrap(), "{name}");
        assert_eq!(got.seq_applied, case["seq_applied"].as_u64(), "{name}");
        assert_eq!(
            got.invalid as u64,
            case["invalid"].as_u64().unwrap(),
            "{name}"
        );
        assert_eq!(
            got.skipped as u64,
            case["skipped"].as_u64().unwrap(),
            "{name}"
        );
        assert_eq!(
            got.conflicts as u64,
            case["conflicts"].as_u64().unwrap(),
            "{name}"
        );
        let mut after = latest.clone();
        for doc in &got.written {
            after.insert(doc["id"].as_str().unwrap().to_owned(), doc.clone());
        }
        let after: Vec<Value> = after.values().map(brief).collect();
        assert_eq!(Value::from(after), case["after"], "{name}");
    }
}

#[test]
fn every_head_gets_its_problem() {
    let root = examples();
    for case in cases(&root, "feed_heads") {
        let pad = "a".repeat(case["pad"].as_u64().unwrap() as usize);
        let text = case["text"].as_str().unwrap().replace("@PAD@", &pad);
        assert_eq!(
            head_problem(text.as_bytes()).as_deref(),
            case["problem"].as_str(),
            "{}",
            case["name"]
        );
    }
}

#[test]
fn a_replica_plans_and_takes_what_the_examples_say() {
    let root = examples();
    for case in cases(&root, "feed_plans") {
        let got = plan(&case["head"], case["seq_applied"].as_u64().unwrap());
        assert_eq!(got.step.as_str(), case["action"], "{}", case["name"]);
        let base = if got.step == Step::Rebuild {
            json!(got.base)
        } else {
            Value::Null
        };
        assert_eq!(base, case["base"], "{}", case["name"]);
        assert_eq!(json!(got.segments), case["segments"], "{}", case["name"]);
    }
    for case in cases(&root, "feed_takes") {
        let parts: BTreeMap<String, Vec<u8>> = case["parts"]
            .as_object()
            .unwrap()
            .iter()
            .map(|(k, v)| (k.clone(), v.as_str().unwrap().as_bytes().to_vec()))
            .collect();
        let got = take(&case["head"], case["seq_applied"].as_u64().unwrap(), &parts);
        match got {
            Ok(versions) => {
                assert!(case["problem"].is_null(), "{}", case["name"]);
                let brief: Vec<Value> = versions
                    .iter()
                    .map(|v| json!({"id": v["id"], "rev": v["rev"], "seq": v["seq"]}))
                    .collect();
                assert_eq!(Value::from(brief), case["versions"], "{}", case["name"]);
            }
            Err(()) => assert_eq!(case["problem"], "gap", "{}", case["name"]),
        }
    }
}

#[test]
fn the_writer_of_a_source_spills_its_tail_and_cuts_its_base() {
    let root = examples();
    let lines = |v: &Value| -> Vec<String> {
        v.as_array()
            .unwrap()
            .iter()
            .map(|n| "a".repeat(n.as_u64().unwrap() as usize))
            .collect()
    };
    for case in cases(&root, "feed_spills") {
        let (tail, segment) = spill(lines(&case["tail"]), lines(&case["new"]));
        assert_eq!(
            tail.len() as u64,
            case["kept"].as_u64().unwrap(),
            "{}",
            case["name"]
        );
        assert_eq!(
            segment.len() as u64,
            case["segment"].as_u64().unwrap(),
            "{}",
            case["name"]
        );
    }
    for case in cases(&root, "base_parts") {
        assert_eq!(
            json!(base_parts(&lines(&case["sizes"]))),
            case["parts"],
            "{}",
            case["name"]
        );
    }
}

const SPACE: &str = "k7q2m9x4b8c1d5f6g0h3j7n2p4";
const PHONE: &str = "8a1f2b3c-4d5e-4f60-8a71-b2c3d4e5f607";

fn phone_note(id: &str, rev: u64, seq: u64, text: &str) -> Value {
    json!({"contract": "nu9ve-items/1", "id": id, "app": "example-app", "kind": "note", "rev": rev, "seq": seq,
           "created_at": "2026-12-16T18:02:11Z", "updated_at": "2026-12-16T18:02:11Z", "device_id": PHONE,
           "deleted": false, "privacy": "personal", "text": text, "tags": ["source:mobile"],
           "body": {"input": "typed"}})
}

#[test]
fn a_replica_on_disk_is_written_read_rebuilt_and_joined() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let a = "3f1c9a2e-7b4d-4e8f-9a1b-2c3d4e5f6a7b";
    let b = "7e6d5c4b-3a29-4180-9f7e-6d5c4b3a2918";
    let writer_info = json!({"key_thumbprint": "Xv3c0aW9e6mJ2bq8T5rUoYzN1hK4pLs7dFgQwE0iMnA",
                             "name": "iPhone", "platform": "ios"});
    let mut cursor = Map::new();
    cursor.insert("ref_version".into(), json!(3));

    // A local folder of the same app, with its own element under the same id as the phone's.
    let local = Writer::open(root, "example-app").unwrap();
    let mut fields = Map::new();
    fields.insert("privacy".into(), json!("personal"));
    fields.insert("text".into(), json!("mía"));
    fields.insert("body".into(), json!({"input": "typed"}));
    let mine = local.create("note", fields).unwrap();

    let replica = ReplicaWriter::open(root, SPACE, PHONE, "example-app").unwrap();
    let got = replica
        .apply(
            &[
                phone_note(a, 1, 1, "Comprar cuerdas"),
                phone_note(b, 1, 2, "Afinar"),
            ],
            &writer_info,
            &cursor,
        )
        .unwrap();
    assert_eq!(got.written.len(), 2);
    assert_eq!(got.seq_applied, Some(2));
    // Applying the same lines again writes nothing.
    let again = replica
        .apply(
            &[phone_note(a, 1, 1, "Comprar cuerdas")],
            &writer_info,
            &cursor,
        )
        .unwrap();
    assert_eq!((again.written.len(), again.skipped), (0, 1));
    let state = replica.state().unwrap();
    assert_eq!(state["seq_applied"], 2);
    assert_eq!(state["ref_version"], 3);
    assert_eq!(state["writer"]["name"], "iPhone");

    // A deletion purges the earlier versions of the replica.
    replica
        .apply(
            &[{
                let mut d = phone_note(a, 2, 3, "");
                d["deleted"] = json!(true);
                d["text"] = Value::Null;
                d["tags"] = json!([]);
                d["body"] = json!({});
                d
            }],
            &writer_info,
            &cursor,
        )
        .unwrap();
    let log = std::fs::read_to_string(
        std::fs::read_dir(replica.dir().join("log"))
            .unwrap()
            .next()
            .unwrap()
            .unwrap()
            .path(),
    )
    .unwrap();
    assert!(!log.contains("Comprar cuerdas"));

    // The root joins the replica into the app's folder; `_remote` is never an app.
    let folders = read_root(root);
    assert_eq!(folders.keys().collect::<Vec<_>>(), ["example-app"]);
    let joined = &folders["example-app"];
    assert_eq!(joined.items[b]["text"], "Afinar");
    assert_eq!(joined.items[a]["deleted"], true);
    assert_eq!(joined.items[mine["id"].as_str().unwrap()]["text"], "mía");
    assert_eq!(joined.seq, 1, "the local folder's seq");
    let views = resolve(joined.items.values());
    assert_eq!(views.len(), 2);

    let sources = read_sources(root);
    assert_eq!(sources.len(), 2);
    assert!(sources[1].remote.as_ref().unwrap().state.is_some());

    // A rebuild writes it whole again from a base, with rev jumping.
    let rebuilt = replica
        .rebuild(
            &[phone_note(b, 4, 9, "Afinar el bajo")],
            &writer_info,
            &cursor,
        )
        .unwrap();
    assert_eq!(rebuilt.seq, 1);
    let folder = replica.read();
    assert_eq!(folder.items.len(), 1);
    assert_eq!(folder.items[b]["rev"], 4);
    assert_eq!(replica.state().unwrap()["seq_applied"], 9);
    let leftovers: Vec<_> = std::fs::read_dir(replica.dir().parent().unwrap())
        .unwrap()
        .map(|e| e.unwrap().file_name())
        .collect();
    assert_eq!(leftovers, ["example-app"]);

    replica.forget().unwrap();
    assert_eq!(read_root(root)["example-app"].items.len(), 1);
}
