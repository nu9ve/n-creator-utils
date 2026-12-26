//! «Probar» in Flujos (docs/features/flow-editor.md, F3): the plan a draft gives with what is connected now, and the
//! way each group of files takes through its nodes. It builds the real plan and keeps nothing: no reviewed plan, no
//! copy, no cleanup.

use crate::catalog::Catalog;
use crate::snapshot::kind_of;
use crate::volumes::Backend;
use nu9ve_json::Result;
use nuun_recipe::graph::{Graph, TYPE, parsed};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

/// The name files get when the flow brings no project: it only shows in the example of a destination.
const PROJECT: &str = "prueba";

#[derive(Default)]
struct Group {
    files: u64,
    bytes: u64,
    example: Value,
}

/// `flow_try {flow, source, archive?, work?, project?, assignments?}`: `{groups, files, bytes, retained, pending}`. Each
/// group is `{kind, work, files, bytes, example, nodes, edges, stopped}`.
pub fn attempt(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    let catalog = Catalog::open(home)?;
    let recipe = nuun_recipe::effective(catalog.get("recipe")?.as_ref());
    let mut draft = params["flow"].clone();
    draft["id"] = json!("draft");
    let flow = nuun_recipe::variants::variant(&recipe, &draft)?;
    let graph = parsed(&flow["graph"])?;
    let blocks: Vec<&Value> = flow["stages"]
        .as_array()
        .into_iter()
        .flatten()
        .flat_map(|s| s.as_array().into_iter().flatten())
        .collect();
    let live = |fits: &dyn Fn(&Value) -> bool| {
        blocks
            .iter()
            .find(|b| b["off"] != true && fits(b))
            .and_then(|b| b["id"].as_str())
            .unwrap_or_default()
            .to_owned()
    };
    let backup = live(&|b| b["kind"] == "copy" && b["disk"] == "archive");
    let working = live(&|b| b["kind"] == "copy" && b["disk"] != "archive");

    let mut request = Map::new();
    for key in ["source", "project", "assignments"] {
        if let Some(value) = params.get(key).filter(|v| !v.is_null() && *v != "") {
            request.insert(key.to_owned(), value.clone());
        }
    }
    if flow["defaults"]["project"]
        .as_str()
        .is_none_or(str::is_empty)
    {
        request.entry("project").or_insert(json!(PROJECT));
    }
    // The disk of the flow, or the one Ingreso has when this machine does not know it.
    let disk = |id: &str, role: &str| {
        let own = blocks.iter().find(|b| b["id"] == id)?;
        let known = own["options"]["volume"].as_str();
        known
            .filter(|v| catalog.volume(v).is_ok())
            .map(|v| json!(v))
            .or_else(|| params.get(role).cloned())
            .filter(|v| !v.is_null() && *v != "")
    };
    if let Some(archive) = disk(&backup, "archive") {
        request.insert("archive".to_owned(), archive);
    }
    let own = blocks.iter().find(|b| b["id"] == working.as_str());
    let work = disk(&working, "work");
    // What is not connected is planned as pending.
    let mut pending = false;
    match &work {
        Some(work) => {
            let record = catalog.volume(work.as_str().unwrap_or_default())?;
            let waits = own.is_some_and(|b| b["options"]["absent"] == "wait");
            pending = !waits && crate::volumes::check(backend, &record).is_err();
            request.insert("work".to_owned(), work.clone());
        }
        None => {
            request.insert("confirm_archive_only".to_owned(), json!(true));
        }
    }
    if pending {
        request.insert("work_decision".to_owned(), json!("pending"));
        request.insert("confirm_archive_only".to_owned(), json!(true));
    }
    request.insert("flow".to_owned(), json!("draft"));
    let translated = crate::flow_plan::params(&json!([flow]), &Value::Object(request))?;
    let plan = crate::planner::build(&catalog, backend, &translated)?;

    let selected: BTreeMap<&str, bool> = plan["units"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|u| Some((u["id"].as_str()?, u["work_selected"] != false)))
        .collect();
    let stalker = plan["source_kind"] == "stalker";
    let mut groups: BTreeMap<(usize, bool), Group> = BTreeMap::new();
    for file in plan["files"].as_array().into_iter().flatten() {
        let path = file["path"].as_str().unwrap_or_default();
        let kind = if stalker {
            0
        } else {
            match kind_of(path) {
                Some("video") => 1,
                Some("image") => 2,
                Some("raw_image") => 3,
                Some("audio") => 4,
                _ => 5,
            }
        };
        let unit = file["unit_id"].as_str().unwrap_or_default();
        let target = &plan["layout"][path];
        let to_work =
            work.is_some() && selected.get(unit) == Some(&true) && target["work"].is_string();
        let group = groups.entry((kind, to_work)).or_default();
        group.files += 1;
        group.bytes += file["stamp"]["size"].as_u64().unwrap_or(0);
        if group.example.is_null() {
            group.example = json!({"file": path, "archive": target["archive"],
                "work": if to_work { target["work"].clone() } else { Value::Null }});
        }
    }
    let off: BTreeSet<&str> = blocks
        .iter()
        .filter(|b| b["off"] == true)
        .filter_map(|b| b["id"].as_str())
        .collect();
    let groups: Vec<Value> = groups
        .into_iter()
        .map(|((kind, to_work), group)| {
            let (nodes, edges) = way(&graph, &backup, to_work.then_some(working.as_str()), &off, &blocks);
            let name = ["session", "video", "image", "raw_image", "audio", "support"][kind];
            let stopped = !to_work && work.is_some() && graph.has(TYPE) && (1..=4).contains(&kind);
            json!({"kind": name, "work": to_work,
                "files": group.files, "bytes": group.bytes, "example": group.example, "nodes": nodes, "edges": edges,
                "stopped": if stopped { json!(TYPE) } else { Value::Null }})
        })
        .collect();
    let total = |key: &str| groups.iter().filter_map(|g| g[key].as_u64()).sum::<u64>();
    Ok(
        json!({"files": total("files"), "bytes": total("bytes"), "groups": groups, "pending": pending,
        "retained": plan["retained"].as_object().map_or(0, Map::len)}),
    )
}

/// What files that end in these copies go through, from the source to the last step after them.
fn way(
    graph: &Graph,
    backup: &str,
    working: Option<&str>,
    off: &BTreeSet<&str>,
    blocks: &[&Value],
) -> (Vec<String>, Vec<(String, String)>) {
    let mut through = BTreeSet::new();
    for copy in std::iter::once(backup).chain(working) {
        through.extend(graph.before(copy));
        through.insert(copy.to_owned());
    }
    // After the copies the way is one for all: the cleanup and what the person does later.
    for copy in std::iter::once(backup).chain(working) {
        through.extend(graph.after(copy));
    }
    let skipped = |id: &String| {
        let copy = blocks.iter().any(|b| b["id"] == *id && b["kind"] == "copy");
        off.contains(id.as_str()) || (copy && id != backup && working != Some(id.as_str()))
    };
    through.retain(|id| !skipped(id));
    let nodes: Vec<String> = graph
        .nodes
        .iter()
        .filter(|n| through.contains(*n))
        .cloned()
        .collect();
    let edges = graph
        .edges
        .iter()
        .filter(|(a, b)| through.contains(a) && through.contains(b))
        .cloned()
        .collect();
    (nodes, edges)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::photo_meta::sample;
    use crate::volumes::test_backend::{Setup, setup};

    /// A card with a clip, a JPG with its RAW, and a WAV.
    fn mixed() -> Setup {
        let s = setup();
        let dir = s.card.join("DCIM/100CANON");
        std::fs::create_dir_all(&dir).unwrap();
        let (model, when) = ("Canon EOS Rebel SL3", "2026:10:31 23:21:13");
        std::fs::write(dir.join("MVI_0001.MP4"), sample::canon_mp4(model, when)).unwrap();
        std::fs::write(
            dir.join("IMG_0002.JPG"),
            sample::jpeg("Canon", model, when, None),
        )
        .unwrap();
        std::fs::write(dir.join("IMG_0002.CR3"), sample::tiff("Canon", model, when)).unwrap();
        std::fs::write(dir.join("REC_0003.WAV"), b"RIFF0000WAVE").unwrap();
        s
    }

    fn draft(filter: Value) -> Value {
        json!({"base": "camera", "title": "Sólo video", "blocks": {"type": filter}, "graph": {
            "nodes": ["card", "assign", "archive", "work", "clean_card", "edit", "type"],
            "edges": [["card", "assign"], ["assign", "archive"], ["assign", "type"], ["type", "work"],
                ["archive", "clean_card"], ["work", "clean_card"], ["clean_card", "edit"]]}})
    }

    fn request(s: &Setup, flow: Value) -> Value {
        json!({"flow": flow, "source": s.card.display().to_string(), "archive": "MEDIA", "work": "EDICION"})
    }

    /// The files that reach the working copy, by group.
    fn to_work(tried: &Value) -> Vec<String> {
        tried["groups"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|g| g["work"] == true)
            .map(|g| g["kind"].as_str().unwrap().to_owned())
            .collect()
    }

    #[test]
    fn a_filter_rules_only_the_copy_for_editing() {
        let s = mixed();
        let off = |kinds: &[&str], photos: &str| {
            let mut own = json!({"photos": photos});
            for kind in kinds {
                own[*kind] = json!(false);
            }
            draft(own)
        };
        for (flow, wanted) in [
            (off(&["photo", "audio"], "both"), vec!["video"]),
            (off(&["video", "audio"], "both"), vec!["image", "raw_image"]),
            (off(&["video", "audio"], "jpg"), vec!["image"]),
            (off(&["audio"], "raw"), vec!["video", "raw_image"]),
            (
                off(&[], "both"),
                vec!["video", "image", "raw_image", "audio"],
            ),
        ] {
            let tried = attempt(&s.home, &s.backend, &request(&s, flow)).unwrap();
            assert_eq!(to_work(&tried), wanted);
            // The backup always gets the four of them.
            assert_eq!(tried["files"], 4);
            for group in tried["groups"].as_array().unwrap() {
                assert!(group["example"]["archive"].is_string());
                let nodes = group["nodes"].as_array().unwrap();
                assert!(nodes.contains(&json!("archive")) && nodes.contains(&json!("clean_card")));
                let reaches = group["work"] == true;
                assert_eq!(nodes.contains(&json!("work")), reaches);
                assert_eq!(
                    group["stopped"],
                    if reaches { Value::Null } else { json!("type") }
                );
            }
        }
    }

    #[test]
    fn trying_keeps_nothing_and_says_what_it_would_not_do() {
        let s = mixed();
        let before = Catalog::open(&s.home)
            .unwrap()
            .json_rows(
                "SELECT value FROM metadata WHERE key LIKE 'reviewed-plan:%'",
                [],
            )
            .unwrap()
            .len();
        attempt(&s.home, &s.backend, &request(&s, draft(json!({})))).unwrap();
        let after = Catalog::open(&s.home)
            .unwrap()
            .json_rows(
                "SELECT value FROM metadata WHERE key LIKE 'reviewed-plan:%'",
                [],
            )
            .unwrap()
            .len();
        assert_eq!(before, after);
        let code = |flow: Value| {
            attempt(&s.home, &s.backend, &request(&s, flow))
                .unwrap_err()
                .code
        };
        // The disks of the flow go before the ones of Ingreso.
        let mut own = draft(json!({}));
        own["blocks"]["archive"] = json!({"volume": "MEDIA"});
        let mut other = request(&s, own);
        other["archive"] = json!("nope");
        assert!(attempt(&s.home, &s.backend, &other).is_ok());
        // A broken graph is not tried, nor saved.
        let mut early = draft(json!({}));
        early["graph"]["edges"].as_array_mut().unwrap().remove(5);
        assert_eq!(code(early.clone()), "invalid_flow");
        let saved = crate::flow_variants::save(&s.home, &json!({"flow": early}));
        assert_eq!(saved.unwrap_err().code, "invalid_flow");
        // Only audio, on a card whose audio was left out.
        std::fs::remove_file(s.card.join("DCIM/100CANON/REC_0003.WAV")).unwrap();
        assert_eq!(
            code(draft(json!({"video": false, "photo": false}))),
            "work_filter_empty"
        );
    }

    #[test]
    fn the_filter_stays_in_the_reviewed_plan_and_a_hand_pick_wins() {
        let s = mixed();
        let flow = draft(json!({"photo": false, "audio": false}));
        let id = crate::flow_variants::save(&s.home, &json!({"flow": flow})).unwrap()["id"].clone();
        let plan = |flow: &Value, assignments: Value| {
            let request = json!({"flow": flow, "source": s.card.display().to_string(), "archive": "MEDIA",
                "work": "EDICION", "project": "boda", "assignments": assignments});
            crate::planner::build_plan(&s.home, &s.backend, &request).unwrap()
        };
        let copied = |plan: &Value| -> Vec<String> {
            let rows = plan["preview"].as_array().unwrap().iter();
            let mut all: Vec<String> = rows
                .filter(|r| r["work_path"].is_string())
                .map(|r| {
                    r["source"]
                        .as_str()
                        .unwrap()
                        .rsplit('/')
                        .next()
                        .unwrap()
                        .to_owned()
                })
                .collect();
            all.sort();
            all
        };
        let made = plan(&id, json!({}));
        assert_eq!(copied(&made), ["MVI_0001.MP4"]);
        assert_eq!(made["preview"].as_array().unwrap().len(), 4);
        assert_eq!(
            made["work_filter"],
            json!({"kinds": ["video"], "photos": "both"})
        );
        let audio = "DCIM/100CANON/REC_0003.WAV";
        let picked = plan(&id, json!({audio: {"work": true}}));
        assert_eq!(copied(&picked), ["MVI_0001.MP4", "REC_0003.WAV"]);
        // The preset's plan says nothing of a filter: it stays as it was.
        let preset = plan(&json!("camera"), json!({}));
        assert!(preset.get("work_filter").is_none() && copied(&preset).len() == 4);
        // A plan already reviewed does not change when its flow does.
        let kept = |id: &Value| {
            Catalog::open(&s.home)
                .unwrap()
                .get(&format!("reviewed-plan:{}", id.as_str().unwrap()))
                .unwrap()
        };
        let reviewed = kept(&made["id"]);
        let mut next = draft(json!({"video": false}));
        next["id"] = id.clone();
        crate::flow_variants::save(&s.home, &json!({"flow": next, "revision": 1})).unwrap();
        assert_eq!(kept(&made["id"]), reviewed);
        assert_ne!(plan(&id, json!({}))["digest"], made["digest"]);
    }
}
