//! A recipe flow turned into the `plan` parameters of the manual route: step 1 of the Flujos editor
//! ([product-flows.md](../../../../docs/features/product-flows.md#orden-de-implementación)).
//!
//! The flow only says which choices exist (its source, its copies, whether it cleans); the person still picks the
//! source, the project and the disks. The result goes to the same `planner::build`, so plan, digest, review and
//! `apply` do not change and the plan is byte for byte the one the manual route builds with the same choices.

use nu9ve_json::{Error, Result, require};
use serde_json::{Map, Value, json};

/// What a flow request may carry besides `flow`: the choices of the manual route, named for the flow's blocks.
const REQUEST: [&str; 10] = [
    "source",
    "archive",
    "work",
    "project",
    "profile",
    "country",
    "city",
    "clean",
    "confirm_archive_only",
    "assignments",
];

/// Choices the manual route takes as they are.
const PASSED: [&str; 7] = [
    "source",
    "archive",
    "project",
    "profile",
    "country",
    "city",
    "assignments",
];

fn blocks(flow: &Value) -> impl Iterator<Item = &Value> {
    flow["stages"]
        .as_array()
        .into_iter()
        .flatten()
        .flat_map(|stage| stage.as_array().into_iter().flatten())
}

/// The `plan` parameters for `request` (`{"flow": id, ...choices}`) under the effective `recipe`.
pub fn params(recipe: &Value, request: &Value) -> Result<Value> {
    let request = request.as_object().cloned().unwrap_or_default();
    if let Some(unexpected) = request
        .keys()
        .find(|k| *k != "flow" && !REQUEST.contains(&k.as_str()))
    {
        return Err(Error::new(
            "invalid_policy",
            format!("A flow plan does not take '{unexpected}'"),
        ));
    }
    let id = request.get("flow").and_then(Value::as_str).unwrap_or("");
    let flows = nuun_recipe::flows(recipe)?;
    let flow = flows
        .as_array()
        .into_iter()
        .flatten()
        .find(|f| f["id"] == id)
        .ok_or_else(|| Error::new("unknown_flow", format!("The recipe has no flow {id:?}")))?;
    // Only flows that start at a card or a Stalker session plan through `plan` today.
    let source_kind = match flow["stages"][0][0]["id"].as_str() {
        Some("card") => "card",
        Some("stalker") => "stalker",
        _ => {
            return Err(Error::new(
                "flow_not_plannable",
                format!("Flow {id} is not planned from a card or Stalker yet"),
            ));
        }
    };
    let copies: Vec<&Value> = blocks(flow).filter(|b| b["kind"] == "copy").collect();
    require(
        copies.iter().any(|b| b["disk"] == "archive"),
        "flow_not_plannable",
        format!("Flow {id} has no archive copy"),
    )?;
    let has_work = copies.iter().any(|b| b["disk"] != "archive");
    let cleans = blocks(flow).any(|b| b["kind"] == "exit");

    let mut params = Map::new();
    for key in PASSED {
        if let Some(value) = request.get(key) {
            params.insert(key.to_owned(), value.clone());
        }
    }
    params.insert("source_kind".to_owned(), json!(source_kind));
    match request.get("work").filter(|w| !w.is_null()) {
        Some(work) => {
            require(
                has_work,
                "invalid_policy",
                format!("Flow {id} has no working copy"),
            )?;
            params.insert("work".to_owned(), work.clone());
        }
        // No working copy is the archive-only exception: the planner still asks for its confirmation.
        None => {
            params.insert("work".to_owned(), Value::Null);
            params.insert("archive_only".to_owned(), json!(true));
            params.insert(
                "confirm_archive_only".to_owned(),
                request
                    .get("confirm_archive_only")
                    .cloned()
                    .unwrap_or(json!(false)),
            );
            params.insert("work_decision".to_owned(), json!("skipped"));
        }
    }
    let clean = request.get("clean").cloned().unwrap_or(json!(false));
    require(
        clean.is_boolean(),
        "invalid_policy",
        "clean must be boolean",
    )?;
    if clean == true {
        require(
            cleans,
            "invalid_policy",
            format!("Flow {id} does not clean its source"),
        )?;
        // Stalker frees its original by the setting in Ajustes → Capturas, not by the plan's cleanup.
        require(
            source_kind == "card",
            "cleanup_not_supported",
            "Only cards support automatic cleanup",
        )?;
    }
    if source_kind == "card" {
        params.insert("cleanup".to_owned(), clean);
    }
    Ok(Value::Object(params))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::Catalog;
    use crate::photo_meta::sample;
    use crate::planner::build;
    use crate::volumes::test_backend::{Setup, setup};

    fn card() -> Setup {
        let s = setup();
        std::fs::create_dir_all(s.card.join("DCIM/100CANON")).unwrap();
        std::fs::write(
            s.card.join("DCIM/100CANON/MVI_0001.MP4"),
            sample::canon_mp4("Canon EOS Rebel SL3", "2026:10:31 23:21:13"),
        )
        .unwrap();
        s
    }

    fn base(s: &Setup) -> Value {
        json!({"source": s.card.display().to_string(), "archive": "MEDIA", "project": "intro"})
    }

    fn with(mut value: Value, extra: Value) -> Value {
        for (k, v) in extra.as_object().unwrap() {
            value[k] = v.clone();
        }
        value
    }

    fn built(s: &Setup, params: &Value) -> Result<Value> {
        build(&Catalog::open(&s.home).unwrap(), &s.backend, params)
    }

    /// The flow's plan and the manual route's plan, with the same choices.
    fn both(s: &Setup, flow: Value, manual: Value) -> (Result<Value>, Result<Value>) {
        let recipe = nuun_recipe::template();
        let request = with(with(base(s), json!({"flow": "camera"})), flow);
        let from_flow = params(&recipe, &request).and_then(|p| built(s, &p));
        (from_flow, built(s, &with(base(s), manual)))
    }

    #[test]
    fn the_camera_flow_plans_what_the_manual_route_plans() {
        let s = card();
        for (name, flow, manual) in [
            (
                "archive and work",
                json!({"work": "EDICION"}),
                json!({"work": "EDICION"}),
            ),
            (
                "archive only, confirmed",
                json!({"work": null, "confirm_archive_only": true}),
                json!({"work": null, "archive_only": true, "confirm_archive_only": true, "work_decision": "skipped"}),
            ),
            (
                "cleanup",
                json!({"work": "EDICION", "clean": true}),
                json!({"work": "EDICION", "cleanup": true}),
            ),
        ] {
            let (from_flow, manual) = both(&s, flow, manual);
            let (from_flow, manual) = (from_flow.unwrap(), manual.unwrap());
            assert_eq!(from_flow["digest"], manual["digest"], "{name}");
            assert_eq!(from_flow, manual, "{name}");
        }
        let (from_flow, _) = both(&s, json!({"work": "EDICION"}), json!({}));
        assert_eq!(from_flow.unwrap()["source_kind"], "card");
    }

    #[test]
    fn the_reviewed_plan_remembers_its_flow() {
        let s = card();
        let request = with(base(&s), json!({"flow": "camera", "work": "EDICION"}));
        let plan = crate::planner::build_plan(&s.home, &s.backend, &request).unwrap();
        let reviewed = Catalog::open(&s.home)
            .unwrap()
            .get(&format!("reviewed-plan:{}", plan["id"].as_str().unwrap()))
            .unwrap()
            .unwrap();
        assert_eq!(reviewed["digest"], plan["digest"]);
        assert_eq!(reviewed["flow"]["id"], "camera");
        assert_eq!(reviewed["flow"]["recipe"]["id"], "nu9ve-default");
        let manual = crate::planner::build_plan(
            &s.home,
            &s.backend,
            &with(base(&s), json!({"work": "EDICION"})),
        )
        .unwrap();
        assert_eq!(manual["digest"], plan["digest"]);
    }

    #[test]
    fn the_exception_still_asks_for_its_confirmation() {
        let s = card();
        let (from_flow, manual) = both(
            &s,
            json!({"work": null}),
            json!({"work": null, "archive_only": true, "work_decision": "skipped"}),
        );
        let (from_flow, manual) = (from_flow.unwrap_err(), manual.unwrap_err());
        assert_eq!(from_flow.code, "confirmation_required");
        assert_eq!(from_flow.code, manual.code);
    }

    #[test]
    fn a_flow_offers_only_its_own_choices() {
        let recipe = nuun_recipe::template();
        let code = |request: Value| params(&recipe, &request).unwrap_err().code;
        assert_eq!(code(json!({"flow": "music"})), "flow_not_plannable");
        assert_eq!(code(json!({"flow": "nope"})), "unknown_flow");
        assert_eq!(
            code(json!({"flow": "camera", "cleanup": true})),
            "invalid_policy"
        );
        assert_eq!(
            code(json!({"flow": "stalker", "work": "EDICION", "clean": true})),
            "cleanup_not_supported"
        );
        // A flow without a working copy or without an exit cannot be asked for one.
        let mut lean = recipe.clone();
        let camera = &mut lean["flows"][0]["stages"];
        camera[2].as_array_mut().unwrap().truncate(1);
        camera.as_array_mut().unwrap().remove(3);
        let code = |request: Value| params(&lean, &request).unwrap_err().code;
        assert_eq!(
            code(json!({"flow": "camera", "work": "EDICION"})),
            "invalid_policy"
        );
        assert_eq!(
            code(json!({"flow": "camera", "work": null, "clean": true})),
            "invalid_policy"
        );
        let stalker = params(&recipe, &json!({"flow": "stalker", "work": "EDICION"})).unwrap();
        assert_eq!(stalker["source_kind"], "stalker");
        assert!(stalker.get("cleanup").is_none());
    }
}
