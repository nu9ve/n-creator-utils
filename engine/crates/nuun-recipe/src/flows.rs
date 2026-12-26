//! Flow blocks generated from the recipe: the read-only first cut of the Flujos editor
//! ([docs/features/product-flows.md#orden-de-implementación](../../../../docs/features/product-flows.md)).
//!
//! The recipe's `flows` declare each flow as stages of blocks; this module validates them and fills in what the
//! recipe itself knows (card labels, devices of a category, mission flows). A flow never runs anything: plans stay
//! the only way to act, and the rules below are the ones an edited recipe could not break.

use nu9ve_json::{Error, Result, require};
use serde_json::{Map, Value, json};
use std::collections::BTreeSet;

/// Block kinds (product-flows.md «Tipo de bloque»): verifying is part of a copy, not a block.
pub const KINDS: [&str; 5] = ["source", "filter", "copy", "action", "exit"];
/// How each block happens: the legend Flujos draws.
pub const STEPS: [&str; 4] = ["automatic", "confirmed", "manual", "missing"];

fn invalid(message: String) -> Error {
    Error::new("invalid_recipe", message)
}

pub(crate) fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or_default()
}

/// Labels of the recipe entries a block's `from` names: `cards` (all, or `{"cards": [families]}`),
/// `{"devices": category}` or `missions`.
fn recognized(recipe: &Value, from: &Value, place: &str) -> Result<Vec<String>> {
    let labels = |section: &str, keep: &dyn Fn(&Value) -> bool| -> Vec<String> {
        recipe[section]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|item| keep(item))
            .map(|item| text(item, "label").to_owned())
            .filter(|label| !label.is_empty())
            .collect()
    };
    match from {
        Value::Null => Ok(Vec::new()),
        Value::String(section) if section == "cards" || section == "missions" => {
            Ok(labels(section, &|_| true))
        }
        Value::Object(map) if map.len() == 1 => {
            let (section, filter) = map.iter().next().expect("one entry");
            match (section.as_str(), filter) {
                ("cards", Value::Array(families)) => Ok(labels("cards", &|card| {
                    families.iter().any(|f| f == &card["family"])
                })),
                ("devices", Value::String(category)) => Ok(labels("devices", &|device| {
                    text(device, "category") == category
                })),
                _ => Err(invalid(format!("{place}: unknown from {from}"))),
            }
        }
        _ => Err(invalid(format!("{place}: unknown from {from}"))),
    }
}

/// One block, checked and filled: `{id, kind, symbol, title, detail, step, required, disk, recognizes}`.
fn block(recipe: &Value, item: &Value, place: &str) -> Result<Value> {
    let id = text(item, "id");
    require(
        !id.is_empty(),
        "invalid_recipe",
        format!("{place}: a block needs an id"),
    )?;
    let place = format!("{place}.{id}");
    let kind = text(item, "kind");
    require(
        KINDS.contains(&kind),
        "invalid_recipe",
        format!("{place}: unknown kind {kind:?}"),
    )?;
    let step = text(item, "step");
    require(
        STEPS.contains(&step),
        "invalid_recipe",
        format!("{place}: unknown step {step:?}"),
    )?;
    // Copying always verifies (product-flows.md «Reglas que no se pueden configurar»).
    require(
        item.get("verify") != Some(&Value::Bool(false)),
        "invalid_recipe",
        format!("{place}: a copy always verifies"),
    )?;
    let recognizes = recognized(recipe, &item["from"], &place)?;
    let title = match text(item, "title") {
        "" => recognizes.first().cloned().unwrap_or_default(),
        title => title.to_owned(),
    };
    require(
        !title.is_empty(),
        "invalid_recipe",
        format!("{place}: a block needs a title"),
    )?;
    let detail = match text(item, "detail") {
        "" => recognizes.join(" · "),
        detail => detail.to_owned(),
    };
    Ok(json!({
        "id": id, "kind": kind, "symbol": text(item, "symbol"), "title": title, "detail": detail, "step": step,
        "required": kind == "copy" && item.get("required") != Some(&Value::Bool(false)),
        "disk": item.get("disk").cloned().unwrap_or(Value::Null),
        "recognizes": recognizes,
    }))
}

/// Order rules: sources open the flow and only there; an exit (cleaning a card, freeing a copy) comes after a
/// stage with a required copy, and no required copy comes at or after it, so the exit always waits for every
/// required copy to be verified.
fn check_order(stages: &[Vec<Value>], place: &str) -> Result<()> {
    let kinds = |stage: &Vec<Value>| -> BTreeSet<String> {
        stage.iter().map(|b| text(b, "kind").to_owned()).collect()
    };
    for (index, stage) in stages.iter().enumerate() {
        let sources = stage.iter().filter(|b| b["kind"] == "source").count();
        require(
            (index == 0) == (sources == stage.len()) && (index == 0 || sources == 0),
            "invalid_recipe",
            format!("{place}: sources open the flow, and only the first stage has them"),
        )?;
    }
    let required_copy = |stage: &Vec<Value>| stage.iter().any(|b| b["required"] == true);
    if let Some(first_exit) = stages.iter().position(|s| kinds(s).contains("exit")) {
        require(
            stages[..first_exit].iter().any(required_copy),
            "invalid_recipe",
            format!("{place}: an exit needs a verified copy before it"),
        )?;
        require(
            !stages[first_exit..].iter().any(required_copy),
            "invalid_recipe",
            format!("{place}: a required copy cannot come at or after an exit"),
        )?;
    }
    Ok(())
}

/// One declared flow with its blocks generated and its order checked.
pub(crate) fn generate(recipe: &Value, flow: &Value) -> Result<Value> {
    let place = format!("flows.{}", text(flow, "id"));
    let mut blocks = BTreeSet::new();
    let mut stages = Vec::new();
    for stage in flow["stages"].as_array().into_iter().flatten() {
        let items = stage
            .as_array()
            .filter(|s| !s.is_empty())
            .ok_or_else(|| invalid(format!("{place}: a stage is a non-empty list of blocks")))?;
        let mut row = Vec::new();
        for item in items {
            let generated = block(recipe, item, &place)?;
            require(
                blocks.insert(text(&generated, "id").to_owned()),
                "invalid_recipe",
                format!("{place}: block {} is declared twice", generated["id"]),
            )?;
            row.push(generated);
        }
        stages.push(row);
    }
    require(
        !stages.is_empty(),
        "invalid_recipe",
        format!("{place}: a flow needs stages"),
    )?;
    check_order(&stages, &place)?;
    let mut generated = Map::new();
    for key in ["id", "symbol", "title", "summary"] {
        generated.insert(key.to_owned(), json!(text(flow, key)));
    }
    generated.insert("stages".to_owned(), json!(stages));
    Ok(Value::Object(generated))
}

/// The recipe's flows with their blocks generated and validated, for Flujos (`recipe` read, `flows`). Each block says
/// what a variant may change in it (`variants`).
pub fn flows(recipe: &Value) -> Result<Value> {
    let mut seen = BTreeSet::new();
    let mut out = Vec::new();
    for flow in recipe["flows"].as_array().into_iter().flatten() {
        let id = text(flow, "id");
        require(!id.is_empty(), "invalid_recipe", "A flow needs an id")?;
        require(
            seen.insert(id.to_owned()),
            "invalid_recipe",
            format!("Flow {id} is declared twice"),
        )?;
        out.push(crate::variants::preset(recipe, generate(recipe, flow)?));
    }
    Ok(Value::Array(out))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::template;

    fn flow<'a>(all: &'a Value, id: &str) -> &'a Value {
        all.as_array()
            .unwrap()
            .iter()
            .find(|f| f["id"] == id)
            .unwrap()
    }

    fn block_in<'a>(flow: &'a Value, id: &str) -> &'a Value {
        flow["stages"]
            .as_array()
            .unwrap()
            .iter()
            .flat_map(|s| s.as_array().unwrap())
            .find(|b| b["id"] == id)
            .unwrap()
    }

    #[test]
    fn the_template_flows_are_valid_and_filled_from_the_recipe() {
        let all = flows(&template()).unwrap();
        let ids: Vec<&str> = all
            .as_array()
            .unwrap()
            .iter()
            .map(|f| text(f, "id"))
            .collect();
        assert_eq!(
            ids,
            [
                "camera",
                "stalker",
                "finals",
                "music",
                "conversations",
                "workcopy",
                "photos",
                "audio",
                "drone",
                "living"
            ]
        );
        let camera = flow(&all, "camera");
        assert_eq!(block_in(camera, "card")["recognizes"][1], "Sony");
        assert_eq!(block_in(camera, "archive")["required"], true);
        assert_eq!(block_in(camera, "work")["required"], false);
        assert_eq!(block_in(camera, "work")["disk"], "work");
        // The H6 card's own label names the audio flow's source.
        let audio = block_in(flow(&all, "audio"), "card");
        assert_eq!(audio["title"], "Zoom H6");
        assert_eq!(audio["detail"], "Tarjeta de audio");
        let drone = flow(&all, "drone");
        assert_eq!(
            block_in(drone, "device")["recognizes"],
            json!(["DJI Mavic Air 2"])
        );
        assert_eq!(block_in(drone, "mission")["detail"], "Misiones de subaereo");
    }

    #[test]
    fn a_new_device_shows_in_its_flow_as_data() {
        let mut recipe = template();
        recipe["devices"].as_array_mut().unwrap().push(
            json!({"make": "DJI", "model": "FC8482", "category": "dji-drone", "source": "MINI4PRO", "label": "DJI Mini 4 Pro"}),
        );
        let all = flows(&recipe).unwrap();
        assert_eq!(
            block_in(flow(&all, "drone"), "device")["recognizes"],
            json!(["DJI Mavic Air 2", "DJI Mini 4 Pro"])
        );
    }

    fn rejected(edit: impl FnOnce(&mut Value)) -> String {
        let mut recipe = template();
        edit(&mut recipe);
        let error = flows(&recipe).unwrap_err();
        assert_eq!(error.code, "invalid_recipe");
        error.message
    }

    #[test]
    fn an_exit_waits_for_every_required_copy() {
        // Cleaning the card before the copies.
        let message = rejected(|r| {
            let stages = r["flows"][0]["stages"].as_array_mut().unwrap();
            let exit = stages.remove(3);
            stages.insert(1, exit);
        });
        assert_eq!(
            message,
            "flows.camera: an exit needs a verified copy before it"
        );
        // The editing copy made required after the card is cleaned.
        let message = rejected(|r| {
            let stages = r["flows"][3]["stages"].as_array_mut().unwrap();
            stages[3][1]["required"] = json!(true);
        });
        assert_eq!(
            message,
            "flows.music: a required copy cannot come at or after an exit"
        );
        let message = rejected(|r| r["flows"][0]["stages"][2][0]["verify"] = json!(false));
        assert_eq!(message, "flows.camera.archive: a copy always verifies");
    }

    #[test]
    fn unknown_pieces_are_rejected() {
        let message = rejected(|r| r["flows"][0]["stages"][1][0]["kind"] = json!("script"));
        assert_eq!(message, "flows.camera.assign: unknown kind \"script\"");
        let message = rejected(|r| r["flows"][0]["stages"][1][0]["kind"] = json!("source"));
        assert_eq!(
            message,
            "flows.camera: sources open the flow, and only the first stage has them"
        );
        let message = rejected(|r| r["flows"][8]["stages"][1][0]["from"] = json!({"lenses": "x"}));
        assert_eq!(
            message,
            "flows.drone.device: unknown from {\"lenses\":\"x\"}"
        );
        let message = rejected(|r| {
            let copy = r["flows"][0].clone();
            r["flows"].as_array_mut().unwrap().push(copy);
        });
        assert_eq!(message, "Flow camera is declared twice");
    }
}
