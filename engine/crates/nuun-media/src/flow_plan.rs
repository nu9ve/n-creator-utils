//! A recipe flow turned into the `plan` parameters of the manual route: step 1 of the Flujos editor
//! ([product-flows.md](../../../../docs/features/product-flows.md#orden-de-implementación)).
//!
//! The flow only says which choices exist (its source, its copies, whether it cleans); the person still picks the
//! source, the project and the disks. The result goes to the same `planner::build`, so plan, digest, review and
//! `apply` do not change and the plan is byte for byte the one the manual route builds with the same choices.

use nu9ve_json::{Error, Result, require};
use serde_json::{Map, Value, json};

/// What a flow request may carry besides `flow`: the choices of the manual route, named for the flow's blocks.
const REQUEST: [&str; 12] = [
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
    // The working copy stays pending: back up now, copy when its disk is back.
    "work_decision",
    "handycam_history",
];

/// Choices the manual route takes as they are.
const PASSED: [&str; 8] = [
    "source",
    "archive",
    "project",
    "profile",
    "country",
    "city",
    "assignments",
    "handycam_history",
];

fn blocks(flow: &Value) -> impl Iterator<Item = &Value> {
    flow["stages"]
        .as_array()
        .into_iter()
        .flatten()
        .flat_map(|stage| stage.as_array().into_iter().flatten())
}

/// The options a person chose for a block (`nuun_recipe::variants`).
fn option<'a>(block: &'a Value, key: &str) -> &'a Value {
    &block["options"][key]
}

/// The `plan` parameters for `request` (`{"flow": id, ...choices}`) under `flows` (the presets and the person's variants).
/// What the request leaves out comes from the variant: its disks and its project, never a cleanup.
pub fn params(flows: &Value, request: &Value) -> Result<Value> {
    let mut request = request.as_object().cloned().unwrap_or_default();
    if let Some(unexpected) = request
        .keys()
        .find(|k| *k != "flow" && !REQUEST.contains(&k.as_str()))
    {
        return Err(Error::new(
            "invalid_policy",
            format!("A flow plan does not take '{unexpected}'"),
        ));
    }
    let id = request
        .get("flow")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_owned();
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
    let live = || blocks(flow).filter(|b| b["off"] != true);
    let archive = live()
        .find(|b| b["kind"] == "copy" && b["disk"] == "archive")
        .ok_or_else(|| {
            Error::new(
                "flow_not_plannable",
                format!("Flow {id} has no archive copy"),
            )
        })?;
    let working = live().find(|b| b["kind"] == "copy" && b["disk"] != "archive");
    let cleans = live().any(|b| b["kind"] == "exit");
    let filter = nuun_recipe::graph::filter(flow);

    for (key, value) in flow["defaults"].as_object().into_iter().flatten() {
        if !value.as_str().unwrap_or_default().is_empty() {
            request.entry(key.clone()).or_insert_with(|| value.clone());
        }
    }
    if !option(archive, "volume").is_null() {
        request
            .entry("archive")
            .or_insert_with(|| option(archive, "volume").clone());
    }
    if let Some(volume) = working
        .map(|w| option(w, "volume"))
        .filter(|v| !v.is_null())
    {
        request.entry("work").or_insert_with(|| volume.clone());
    }

    let mut params = Map::new();
    for key in PASSED {
        if let Some(value) = request.get(key) {
            params.insert(key.to_owned(), value.clone());
        }
    }
    params.insert("source_kind".to_owned(), json!(source_kind));
    let work = request.get("work").filter(|w| !w.is_null());
    let pending = request.get("work_decision") == Some(&json!("pending"));
    require(
        request.get("work_decision").is_none_or(|d| d == "pending"),
        "invalid_policy",
        "work_decision only leaves the working copy pending",
    )?;
    if let Some(work) = work {
        require(
            working.is_some(),
            "invalid_policy",
            format!("Flow {id} has no working copy"),
        )?;
        params.insert("work".to_owned(), work.clone());
        if let Some(filter) = filter {
            params.insert("work_filter".to_owned(), filter);
        }
    }
    // The person's own rule: this flow does not start without its working copy.
    require(
        (work.is_some() && !pending) || working.is_none_or(|w| option(w, "absent") != "wait"),
        "work_required",
        format!("Flow {id} waits for its working disk"),
    )?;
    if work.is_none() || pending {
        // No working copy now is the archive-only exception: the planner still asks for its confirmation.
        if work.is_none() {
            params.insert("work".to_owned(), Value::Null);
        }
        params.insert("archive_only".to_owned(), json!(true));
        params.insert(
            "confirm_archive_only".to_owned(),
            request
                .get("confirm_archive_only")
                .cloned()
                .unwrap_or(json!(false)),
        );
        params.insert(
            "work_decision".to_owned(),
            json!(if pending { "pending" } else { "skipped" }),
        );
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
        let flows = nuun_recipe::flows(&nuun_recipe::template()).unwrap();
        let request = with(with(base(s), json!({"flow": "camera"})), flow);
        let from_flow = params(&flows, &request).and_then(|p| built(s, &p));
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
        let flows = nuun_recipe::flows(&recipe).unwrap();
        let code = |request: Value| params(&flows, &request).unwrap_err().code;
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
        let lean = nuun_recipe::flows(&lean).unwrap();
        let code = |request: Value| params(&lean, &request).unwrap_err().code;
        assert_eq!(
            code(json!({"flow": "camera", "work": "EDICION"})),
            "invalid_policy"
        );
        assert_eq!(
            code(json!({"flow": "camera", "work": null, "clean": true})),
            "invalid_policy"
        );
        let stalker = params(&flows, &json!({"flow": "stalker", "work": "EDICION"})).unwrap();
        // Nothing else reaches the planner: its cleanup and the rest stay as they were by default.
        assert_eq!(
            stalker,
            json!({"source_kind": "stalker", "work": "EDICION"})
        );
    }

    /// F1: what the app sends now goes through a flow. The same choices, sent as before, give the same plan.
    #[test]
    fn every_card_flow_plans_what_the_app_planned_before() {
        let s = card();
        let app = |work: Value, archive_only: bool, decision: &str, cleanup: bool| {
            json!({"work": work, "archive_only": archive_only, "confirm_archive_only": archive_only,
                "work_decision": decision, "cleanup": cleanup, "source_kind": "card", "assignments": {}})
        };
        for flow in ["camera", "photos", "audio", "drone"] {
            for (name, choices, manual) in [
                (
                    "both",
                    json!({"work": "EDICION", "clean": false}),
                    app(json!("EDICION"), false, "ready", false),
                ),
                (
                    "cleanup",
                    json!({"work": "EDICION", "clean": true}),
                    app(json!("EDICION"), false, "ready", true),
                ),
                (
                    "archive only",
                    json!({"confirm_archive_only": true, "clean": false}),
                    app(Value::Null, true, "skipped", false),
                ),
                (
                    "pending",
                    json!({"work": "EDICION", "work_decision": "pending", "confirm_archive_only": true, "clean": true}),
                    app(json!("EDICION"), true, "pending", true),
                ),
            ] {
                let choices = with(choices, json!({"flow": flow, "assignments": {}}));
                let (from_flow, manual) = both(&s, choices, manual);
                assert_eq!(from_flow.unwrap(), manual.unwrap(), "{flow}: {name}");
            }
        }
    }

    #[test]
    fn a_variant_changes_the_real_plan() {
        let s = card();
        let plan = |blocks: Value, defaults: Value, request: Value| {
            let own =
                json!({"base": "camera", "title": "Bodas", "blocks": blocks, "defaults": defaults});
            let id =
                crate::flow_variants::save(&s.home, &json!({"flow": own})).unwrap()["id"].clone();
            let request = with(
                json!({"source": s.card.display().to_string(), "flow": id}),
                request,
            );
            crate::planner::build_plan(&s.home, &s.backend, &request)
        };
        // Its disks and its project, with nothing else said.
        let made = plan(
            json!({"archive": {"volume": "MEDIA"}, "work": {"volume": "EDICION"}}),
            json!({"project": "boda"}),
            json!({}),
        )
        .unwrap();
        assert_eq!(made["units"][0]["project"], "boda");
        assert!(made["work_id"].is_string());
        assert_eq!(made["cleanup"], false);
        // Without a working copy, none can be asked for; neither can a cleanup it does not have.
        let lean = json!({"work": {"off": true}, "clean_card": {"off": true}});
        let base = json!({"archive": "MEDIA", "project": "x"});
        let code = |r: Result<Value>| r.unwrap_err().code;
        assert_eq!(
            code(plan(
                lean.clone(),
                json!({}),
                with(base.clone(), json!({"work": "EDICION"}))
            )),
            "invalid_policy"
        );
        assert_eq!(
            code(plan(
                lean.clone(),
                json!({}),
                with(
                    base.clone(),
                    json!({"clean": true, "confirm_archive_only": true})
                )
            )),
            "invalid_policy"
        );
        let only = plan(
            lean,
            json!({}),
            with(base.clone(), json!({"confirm_archive_only": true})),
        )
        .unwrap();
        assert!(only["work_id"].is_null());
        // One that waits for its disk neither skips the copy nor leaves it pending.
        let waits = json!({"work": {"absent": "wait"}});
        for request in [
            json!({"confirm_archive_only": true}),
            json!({"work": "EDICION", "work_decision": "pending", "confirm_archive_only": true}),
        ] {
            assert_eq!(
                code(plan(waits.clone(), json!({}), with(base.clone(), request))),
                "work_required"
            );
        }
    }
}
