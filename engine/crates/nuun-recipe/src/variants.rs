//! A person's own version of a flow ([docs/features/flow-editor.md](../../../../docs/features/flow-editor.md), F1 and F2): the preset
//! it comes from (`base`), its name and what it changes. Only what the planner obeys can change, and `editable`
//! says it per block, so the app draws the choices and never decides them. A variant keeps no copy of the preset:
//! when the preset improves, the variant does too.
//!
//! `{id, base, title, defaults: {project, profile, country, city}, blocks: {<block>: {<option>: value}},
//! graph?: {nodes: [id], edges: [[from, to]]}}`. Without `graph` it goes on connected as its preset (`graph.rs`).

use crate::flows::{generate, text};
use crate::graph::{Graph, Rules, TYPE};
use nu9ve_json::{Error, Result};
use serde_json::{Map, Value, json};

/// What a variant can fill in before the person does. Never the source, never a confirmation.
pub const DEFAULTS: [&str; 4] = ["project", "profile", "country", "city"];
const MAX_TITLE: usize = 60;
const MAX_TEXT: usize = 200;

/// Flows that `plan` can build today: from a card or a Stalker session, with an archive copy.
pub fn plannable(flow: &Value) -> bool {
    let first = &flow["stages"][0][0]["id"];
    (first == "card" || first == "stalker") && blocks(flow).any(|b| b["disk"] == "archive")
}

fn blocks(flow: &Value) -> impl Iterator<Item = &Value> {
    flow["stages"]
        .as_array()
        .into_iter()
        .flatten()
        .flat_map(|stage| stage.as_array().into_iter().flatten())
}

/// Every block a flow made from this preset can have: its own, the filter by type and the steps other cards have.
/// A Stalker session always goes whole, so nothing filters it.
pub fn library(recipe: &Value, base: &Value) -> Vec<Value> {
    let mut all: Vec<Value> = blocks(base).cloned().collect();
    if !plannable(base) {
        return all;
    }
    let card = base["stages"][0][0]["id"] == "card";
    if card {
        all.push(json!({"id": TYPE, "kind": "filter", "symbol": "line.3.horizontal.decrease.circle",
            "title": "Filtro por tipo", "detail": "Qué llega a la copia para editar", "step": "automatic",
            "required": false, "disk": null, "recognizes": []}));
    }
    for (flow, step) in [("camera", "edit"), ("photos", "kyu")] {
        if (step == "kyu" && !card) || all.iter().any(|b| b["id"] == step) {
            continue;
        }
        let from = recipe["flows"].as_array().into_iter().flatten();
        let made = from
            .filter(|f| f["id"] == flow)
            .find_map(|f| generate(recipe, f).ok());
        all.extend(
            made.iter()
                .flat_map(blocks)
                .filter(|b| b["id"] == step)
                .cloned(),
        );
    }
    all
}

/// The options of a block, with the value the preset has.
fn options(flow: &Value, block: &Value) -> Map<String, Value> {
    let mut found = Map::new();
    if !plannable(flow) {
        return found;
    }
    if block["id"] == TYPE {
        for kind in ["video", "photo", "audio"] {
            found.insert(kind.into(), json!(true));
        }
        // A drone's DNG stays in the backup unless it is asked for.
        let photos = if flow["id"] == "drone" { "jpg" } else { "both" };
        found.insert("photos".into(), json!(photos));
        return found;
    }
    if block["kind"] == "copy" {
        found.insert("volume".into(), Value::Null); // null: the one chosen in Ingreso
        // Every other copy is the working one: `edición`, or the audio disk.
        if block["disk"] != "archive" {
            found.insert("off".into(), json!(false));
            found.insert("start".into(), json!("all"));
            found.insert("absent".into(), json!("defer"));
        }
    } else if block["id"] == "clean_card" {
        found.insert("off".into(), json!(false));
        found.insert("start".into(), json!(true));
    }
    found
}

fn allowed(option: &str, preset: &Value, value: &Value) -> bool {
    match option {
        "volume" => {
            value.is_null()
                || value
                    .as_str()
                    .is_some_and(|v| !v.is_empty() && v.len() <= MAX_TEXT)
        }
        "off" | "video" | "photo" | "audio" => value.is_boolean(),
        "photos" => matches!(value.as_str(), Some("both" | "jpg" | "raw")),
        // How the working copy starts in Ingreso; for the cleanup, whether it is offered already checked.
        "start" if preset.is_boolean() => value.is_boolean(),
        "start" => matches!(value.as_str(), Some("all" | "some" | "none")),
        // Without the working disk: back up now and leave the copy pending, or do not start.
        "absent" => matches!(value.as_str(), Some("defer" | "wait")),
        _ => false,
    }
}

/// The preset's flow with `off`, `options` and `editable` on every block, and `plannable` on the flow.
fn dress(mut flow: Value, chosen: &Value) -> Value {
    let whole = flow.clone();
    let flow_plans = plannable(&whole);
    flow["plannable"] = json!(flow_plans);
    for stage in flow["stages"].as_array_mut().into_iter().flatten() {
        for block in stage.as_array_mut().into_iter().flatten() {
            let mut own = options(&whole, block);
            let editable: Vec<String> = own.keys().cloned().collect();
            for (key, value) in &mut own {
                if let Some(mine) = chosen[text(block, "id")].get(key) {
                    *value = mine.clone();
                }
            }
            let off = own.get("off") == Some(&json!(true));
            if own.get("absent") == Some(&json!("wait")) && !off {
                block["required"] = json!(true);
            }
            block["off"] = json!(off);
            block["editable"] = json!(editable);
            block["options"] = Value::Object(own);
            block["removable"] = json!(flow_plans && Rules::removable(block));
        }
    }
    flow
}

/// A preset as Flujos draws it: its connections, and in `library` every block a version of it can have.
pub(crate) fn preset(recipe: &Value, flow: Value) -> Value {
    let graph = Graph::of(&flow).json();
    let mut all = flow.clone();
    // The source goes first, which is what says that a flow plans.
    all["stages"] = json!([library(recipe, &flow)]);
    let mut made = dress(flow, &Value::Null);
    made["graph"] = graph;
    if made["plannable"] == true {
        made["library"] = dress(all, &Value::Null)["stages"][0].clone();
    }
    made
}

fn problem(block: &str, code: &str) -> Value {
    json!({"block": block, "code": code})
}

fn base_of<'a>(recipe: &'a Value, variant: &Value) -> Option<&'a Value> {
    recipe["flows"]
        .as_array()?
        .iter()
        .find(|f| !text(variant, "base").is_empty() && f["id"] == variant["base"])
}

/// Everything wrong with a variant, as `{block, code}`; empty when it can be saved and used.
pub fn problems(recipe: &Value, variant: &Value) -> Vec<Value> {
    let Some(raw) = base_of(recipe, variant) else {
        return vec![problem("", "unknown_base")];
    };
    let Ok(base) = generate(recipe, raw) else {
        return vec![problem("", "invalid_base")];
    };
    let mut found = Vec::new();
    if !plannable(&base) {
        return vec![problem("", "not_editable")];
    }
    let title = text(variant, "title").trim().chars().count();
    if title == 0 {
        found.push(problem("", "no_title"));
    } else if title > MAX_TITLE {
        found.push(problem("", "long_title"));
    }
    if let Some(defaults) = variant.get("defaults").filter(|d| !d.is_null()) {
        let valid = defaults.as_object().is_some_and(|d| {
            d.iter().all(|(k, v)| {
                DEFAULTS.contains(&k.as_str()) && v.as_str().is_some_and(|v| v.len() <= MAX_TEXT)
            })
        });
        if !valid {
            found.push(problem("", "invalid_defaults"));
        }
    }
    let library = library(recipe, &base);
    if let Some(own) = variant.get("graph").filter(|g| !g.is_null()) {
        let Some(graph) = Graph::parse(own) else {
            return vec![problem("", "invalid_graph")];
        };
        found.extend(Rules::new(&base, &library).problems(&graph));
    }
    let empty = Map::new();
    let chosen = match variant.get("blocks") {
        None | Some(Value::Null) => &empty,
        Some(Value::Object(map)) => map,
        Some(_) => return vec![problem("", "invalid_blocks")],
    };
    for (id, values) in chosen {
        let Some(block) = library.iter().find(|b| b["id"] == *id) else {
            found.push(problem(id, "unknown_block"));
            continue;
        };
        let own = options(&base, block);
        let Some(values) = values.as_object() else {
            found.push(problem(id, "invalid_option"));
            continue;
        };
        for (option, value) in values {
            match own.get(option) {
                None => found.push(problem(id, "not_editable")),
                Some(preset) if !allowed(option, preset, value) => {
                    found.push(problem(id, "invalid_option"));
                }
                Some(_) => {}
            }
        }
        if ["video", "photo", "audio"]
            .iter()
            .all(|kind| values.get(*kind) == Some(&json!(false)))
        {
            found.push(problem(id, "passes_nothing"));
        }
        // Not to start without the working disk, and to start without a working copy, cannot both be.
        if values.get("absent") == Some(&json!("wait"))
            && values.get("start") == Some(&json!("none"))
            && values.get("off") != Some(&json!(true))
        {
            found.push(problem(id, "waits_for_nothing"));
        }
    }
    found
}

/// What the canvas can offer for a draft: `{targets, additions, removals}` (`graph.rs`). Empty while its graph has a
/// step nobody knows or goes around.
pub fn choices(recipe: &Value, variant: &Value) -> Value {
    let offered = || {
        let base = generate(recipe, base_of(recipe, variant)?).ok()?;
        let graph = match variant.get("graph").filter(|g| !g.is_null()) {
            Some(own) => Graph::parse(own)?,
            None => Graph::of(&base),
        };
        let library = library(recipe, &base);
        let rules = Rules::new(&base, &library);
        let lost = ["unknown_block", "missing_step", "goes_around"];
        let fine = plannable(&base)
            && rules
                .problems(&graph)
                .iter()
                .all(|p| !lost.contains(&text(p, "code")));
        fine.then(|| {
            json!({"targets": rules.targets(&graph), "additions": rules.additions(&graph),
                "removals": rules.removals(&graph)})
        })
    };
    offered().unwrap_or(json!({"targets": {}, "additions": [], "removals": {}}))
}

/// The variant as a flow with its blocks, for Flujos and for the plan.
pub fn variant(recipe: &Value, variant: &Value) -> Result<Value> {
    if let Some(first) = problems(recipe, variant).first() {
        return Err(Error::new(
            "invalid_flow",
            format!(
                "Flow {}: {} {}",
                text(variant, "title"),
                text(first, "code"),
                text(first, "block")
            ),
        ));
    }
    let raw = base_of(recipe, variant).expect("checked");
    let mut flow = generate(recipe, raw)?;
    let mut graph = Graph::of(&flow);
    if let Some(own) = variant.get("graph").filter(|g| !g.is_null()) {
        graph = crate::graph::parsed(own)?;
        let library = library(recipe, &flow);
        let block = |id: &String| library.iter().find(|b| b["id"] == *id).cloned();
        flow["stages"] = graph
            .columns()
            .iter()
            .map(|column| column.iter().filter_map(block).collect::<Value>())
            .collect();
    }
    let mut flow = dress(flow, &variant["blocks"]);
    flow["graph"] = graph.json();
    flow["base"] = variant["base"].clone();
    flow["id"] = variant["id"].clone();
    flow["title"] = json!(text(variant, "title").trim());
    flow["defaults"] = variant.get("defaults").cloned().unwrap_or(json!({}));
    Ok(flow)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{flows, template};

    fn wedding(blocks: Value) -> Value {
        json!({"id": "v1", "base": "camera", "title": "Bodas", "blocks": blocks})
    }

    fn block<'a>(flow: &'a Value, id: &str) -> &'a Value {
        blocks(flow).find(|b| b["id"] == id).unwrap()
    }

    #[test]
    fn a_preset_says_what_can_change_in_each_block() {
        let all = flows(&template()).unwrap();
        let camera = &all[0];
        assert_eq!(camera["plannable"], true);
        assert_eq!(block(camera, "archive")["editable"], json!(["volume"]));
        assert_eq!(
            block(camera, "work")["options"],
            json!({"volume": null, "off": false, "start": "all", "absent": "defer"})
        );
        assert_eq!(
            block(camera, "clean_card")["options"],
            json!({"off": false, "start": true})
        );
        assert_eq!(block(camera, "assign")["editable"], json!([]));
        let music = all
            .as_array()
            .unwrap()
            .iter()
            .find(|f| f["id"] == "music")
            .unwrap();
        assert_eq!(music["plannable"], false);
        assert!(blocks(music).all(|b| b["editable"] == json!([])));
    }

    #[test]
    fn a_variant_with_its_own_connections_is_drawn_and_filters() {
        let recipe = template();
        let nodes = json!(["card", "assign", "archive", "type", "work", "kyu"]);
        let edges = json!([
            ["card", "assign"],
            ["assign", "archive"],
            ["assign", "type"],
            ["type", "work"],
            ["work", "kyu"]
        ]);
        let mut own = wedding(json!({"type": {"photo": false}}));
        own["graph"] = json!({"nodes": nodes, "edges": edges});
        let made = variant(&recipe, &own).unwrap();
        assert_eq!(made["stages"][0][0]["id"], "card");
        assert_eq!(made["stages"][3][0]["id"], "work");
        assert_eq!(made["graph"]["edges"], edges);
        assert_eq!(
            crate::graph::filter(&made).unwrap(),
            json!({"kinds": ["video", "audio"], "photos": "both"})
        );
        assert!(blocks(&made).all(|b| b["id"] != "clean_card"));
        // Turned off, there is nothing to filter; and one that lets nothing through is refused.
        own["blocks"]["work"] = json!({"off": true});
        assert!(crate::graph::filter(&variant(&recipe, &own).unwrap()).is_none());
        own["blocks"]["type"] = json!({"photo": false, "video": false, "audio": false});
        assert_eq!(problems(&recipe, &own)[0]["code"], "passes_nothing");
        own["graph"] = json!({"nodes": ["card"], "edges": [["card", "x"]]});
        assert_eq!(problems(&recipe, &own)[0]["code"], "invalid_graph");
        // The presets say what they could have, without having it.
        let all = flows(&recipe).unwrap();
        let ids = |of: &Value| -> Vec<String> {
            of["library"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|b| text(b, "id").to_owned())
                .collect()
        };
        assert!(
            ids(&all[0]).contains(&TYPE.to_owned()) && ids(&all[0]).contains(&"kyu".to_owned())
        );
        assert!(!ids(&all[1]).contains(&TYPE.to_owned()));
        assert!(all[2].get("library").is_none());
    }

    #[test]
    fn a_variant_changes_only_its_own_blocks() {
        let recipe = template();
        let made = variant(
            &recipe,
            &wedding(
                json!({"work": {"absent": "wait", "volume": "ssd"}, "clean_card": {"off": true}}),
            ),
        )
        .unwrap();
        assert_eq!(
            (&made["id"], &made["base"], &made["title"]),
            (&json!("v1"), &json!("camera"), &json!("Bodas"))
        );
        assert_eq!(block(&made, "work")["required"], true);
        assert_eq!(block(&made, "work")["options"]["volume"], "ssd");
        assert_eq!(block(&made, "clean_card")["off"], true);
        assert_eq!(block(&made, "archive")["off"], false);
        // The preset stays as it was.
        assert_eq!(
            block(&flows(&recipe).unwrap()[0], "work")["required"],
            false
        );
    }

    #[test]
    fn what_a_variant_cannot_do_is_named_with_its_block() {
        let recipe = template();
        let codes = |v: Value| -> Vec<(String, String)> {
            problems(&recipe, &v)
                .iter()
                .map(|p| (text(p, "block").to_owned(), text(p, "code").to_owned()))
                .collect()
        };
        let one = |block: &str, code: &str| vec![(block.to_owned(), code.to_owned())];
        assert!(codes(wedding(json!({}))).is_empty());
        // The backup cannot be turned off, and copying always verifies.
        assert_eq!(
            codes(wedding(json!({"archive": {"off": true}}))),
            one("archive", "not_editable")
        );
        assert_eq!(
            codes(wedding(json!({"archive": {"verify": false}}))),
            one("archive", "not_editable")
        );
        assert_eq!(
            codes(wedding(json!({"clean_card": {"start": "all"}}))),
            one("clean_card", "invalid_option")
        );
        assert_eq!(
            codes(wedding(json!({"nope": {"off": true}}))),
            one("nope", "unknown_block")
        );
        assert_eq!(
            codes(wedding(
                json!({"work": {"absent": "wait", "start": "none"}})
            )),
            one("work", "waits_for_nothing")
        );
        assert_eq!(
            codes(json!({"id": "v", "base": "camera", "title": " "})),
            one("", "no_title")
        );
        assert_eq!(
            codes(json!({"id": "v", "base": "music", "title": "x"})),
            one("", "not_editable")
        );
        assert_eq!(
            codes(json!({"id": "v", "base": "nope", "title": "x"})),
            one("", "unknown_base")
        );
        assert_eq!(
            codes(
                json!({"id": "v", "base": "camera", "title": "x", "defaults": {"source": "/Volumes/SD"}})
            ),
            one("", "invalid_defaults")
        );
    }
}
