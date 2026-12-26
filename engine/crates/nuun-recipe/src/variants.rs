//! A person's own version of a flow ([docs/features/flow-editor.md](../../../../docs/features/flow-editor.md), F1 and F2): the preset
//! it comes from (`base`), its name and what it changes. Only what the planner obeys can change, and `editable`
//! says it per block, so the app draws the choices and never decides them. A variant keeps no copy of the preset:
//! when the preset improves, the variant does too.
//!
//! `{id, base, title, defaults: {project, profile, country, city}, blocks: {<block>: {<option>: value}}}`

use crate::flows::{generate, text};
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

/// The options of a block, with the value the preset has.
fn options(flow: &Value, block: &Value) -> Map<String, Value> {
    let mut found = Map::new();
    if !plannable(flow) {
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
        "off" => value.is_boolean(),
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
    flow["plannable"] = json!(plannable(&whole));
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
        }
    }
    flow
}

/// A preset as Flujos draws it.
pub(crate) fn preset(flow: Value) -> Value {
    dress(flow, &Value::Null)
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
    let empty = Map::new();
    let chosen = match variant.get("blocks") {
        None | Some(Value::Null) => &empty,
        Some(Value::Object(map)) => map,
        Some(_) => return vec![problem("", "invalid_blocks")],
    };
    for (id, values) in chosen {
        let Some(block) = blocks(&base).find(|b| b["id"] == *id) else {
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
    let mut flow = dress(generate(recipe, raw)?, &variant["blocks"]);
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
