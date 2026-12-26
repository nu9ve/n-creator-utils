//! The person's versions of the flows, kept in this machine's catalog (`flow-variants`), apart from the recipe: a
//! saved recipe would freeze which cameras are recognized, and moving a node must not change any digest.
//! What a variant may say is `nuun_recipe::variants`; the plan reads it through `flow_plan`.
//!
//! `{variants: [{id, base, title, defaults, blocks, graph?, revision, updated_at, history}], active: {base: id},
//! layout: {flow: {block: [x, y]}}}`

use crate::catalog::{Catalog, WritableCatalog, writer_lock};
use nu9ve_json::{Error, Result, require, uid};
use serde_json::{Map, Value, json};
use std::path::Path;

const KEY: &str = "flow-variants";
const MAX_VARIANTS: usize = 60;
/// Earlier revisions kept per variant.
const HISTORY: usize = 10;
const FIELDS: [&str; 5] = ["base", "title", "defaults", "blocks", "graph"];

fn saved(catalog: &Catalog) -> Result<Value> {
    let kept = catalog.get(KEY)?.unwrap_or(Value::Null);
    let object = |key: &str| kept[key].as_object().cloned().unwrap_or_default();
    Ok(json!({
        "variants": kept["variants"].as_array().cloned().unwrap_or_default(),
        "active": object("active"),
        "layout": object("layout"),
    }))
}

fn position(value: &Value, id: &Value) -> Option<usize> {
    value["variants"]
        .as_array()?
        .iter()
        .position(|v| !id.is_null() && v["id"] == *id)
}

/// Presets and variants as flows, each with `active` (the one Ingreso starts with), its `layout`, and for a variant its
/// `revision` and `history`. A variant the preset no longer admits is left out and named in the second value.
pub fn flows(catalog: &Catalog, recipe: &Value) -> Result<(Value, Value)> {
    let kept = saved(catalog)?;
    let mut all = match nuun_recipe::flows(recipe)? {
        Value::Array(all) => all,
        _ => Vec::new(),
    };
    let mut broken = Vec::new();
    for own in kept["variants"].as_array().into_iter().flatten() {
        match nuun_recipe::variants::variant(recipe, own) {
            Ok(mut flow) => {
                flow["revision"] = own["revision"].clone();
                flow["blocks"] = own.get("blocks").cloned().unwrap_or(json!({}));
                // Its own connections; without them it follows its preset's.
                flow["own_graph"] = own["graph"].clone();
                flow["history"] = own["history"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|h| json!({"revision": h["revision"], "updated_at": h["updated_at"], "title": h["title"]}))
                    .collect();
                all.push(flow);
            }
            Err(_) => broken.push(
                json!({"id": own["id"], "base": own["base"], "title": own["title"],
                "problems": nuun_recipe::variants::problems(recipe, own)}),
            ),
        }
    }
    let ids: Vec<Value> = all.iter().map(|f| f["id"].clone()).collect();
    for flow in &mut all {
        let id = flow["id"].as_str().unwrap_or_default().to_owned();
        let base = flow["base"].as_str().unwrap_or(&id).to_owned();
        // A variant that was deleted or broke leaves its preset in use.
        let chosen = kept["active"].get(&base).filter(|a| ids.contains(a));
        flow["active"] = json!(chosen.map_or(id == base, |a| *a == json!(id)));
        flow["layout"] = kept["layout"].get(&id).cloned().unwrap_or(json!({}));
    }
    Ok((Value::Array(all), Value::Array(broken)))
}

/// `flow_check {flow}`: what is wrong with a draft and what its canvas can offer, without saving it.
pub fn check(home: &Path, params: &Value) -> Result<Value> {
    let recipe = nuun_recipe::effective(Catalog::open(home)?.get("recipe")?.as_ref());
    let mut answer = nuun_recipe::variants::choices(&recipe, &params["flow"]);
    answer["problems"] = json!(nuun_recipe::variants::problems(&recipe, &params["flow"]));
    Ok(answer)
}

fn change(home: &Path, edit: impl FnOnce(&Value, &mut Value) -> Result<Value>) -> Result<Value> {
    let _lock = writer_lock(home)?;
    let catalog = Catalog::open(home)?;
    let recipe = nuun_recipe::effective(catalog.get("recipe")?.as_ref());
    let mut kept = saved(&catalog)?;
    let answer = edit(&recipe, &mut kept)?;
    WritableCatalog::open(home)?.set(KEY, &kept)?;
    Ok(answer)
}

fn missing() -> Error {
    Error::new("unknown_flow", "No such flow")
}

/// `flow_save {flow: {id?, base, title, defaults, blocks}, revision?}`: a new variant, or the next revision of one. The
/// revision it was read with must still be the saved one. Reviewed plans are never touched.
pub fn save(home: &Path, params: &Value) -> Result<Value> {
    change(home, |recipe, kept| {
        let mut own = Map::new();
        for key in FIELDS {
            if let Some(value) = params["flow"].get(key).filter(|v| !v.is_null()) {
                own.insert(key.to_owned(), value.clone());
            }
        }
        let own = Value::Object(own);
        if let Some(first) = nuun_recipe::variants::problems(recipe, &own).first() {
            return Err(Error::new(
                "invalid_flow",
                format!("{} {}", first["code"], first["block"]),
            ));
        }
        let at = match &params["flow"]["id"] {
            Value::Null => None,
            id => Some(position(kept, id).ok_or_else(missing)?),
        };
        let now = nu9ve_time::now_utc();
        let mut own = own;
        own["updated_at"] = json!(now);
        let list = kept["variants"].as_array_mut().expect("a list");
        if let Some(at) = at {
            let before = list[at].clone();
            require(
                before["revision"] == params["revision"],
                "flow_changed",
                "The flow changed since it was read",
            )?;
            require(
                before["base"] == own["base"],
                "invalid_flow",
                "A flow keeps its preset",
            )?;
            let mut history = before["history"].as_array().cloned().unwrap_or_default();
            let mut old = before.clone();
            old.as_object_mut().expect("an object").remove("history");
            history.insert(0, old);
            history.truncate(HISTORY);
            own["id"] = before["id"].clone();
            own["revision"] = json!(before["revision"].as_u64().unwrap_or(0) + 1);
            own["history"] = json!(history);
            list[at] = own.clone();
        } else {
            require(
                list.len() < MAX_VARIANTS,
                "invalid_params",
                "Too many flows",
            )?;
            own["id"] = json!(format!("v-{}", uid()?));
            own["revision"] = json!(1);
            own["history"] = json!([]);
            list.push(own.clone());
        }
        Ok(json!({"id": own["id"], "revision": own["revision"]}))
    })
}

/// `flow_restore {id, revision}`: an earlier revision becomes the newest one; the one it replaces stays in the history.
pub fn restore(home: &Path, params: &Value) -> Result<Value> {
    let kept = saved(&Catalog::open(home)?)?;
    let own = &kept["variants"][position(&kept, &params["id"]).ok_or_else(missing)?];
    let mut old = own["history"]
        .as_array()
        .into_iter()
        .flatten()
        .find(|h| h["revision"] == params["revision"])
        .cloned()
        .ok_or_else(missing)?;
    old["id"] = own["id"].clone();
    save(home, &json!({"flow": old, "revision": own["revision"]}))
}

/// `flow_activate {id}`: the flow Ingreso starts with for its kind; a preset's id goes back to the preset.
pub fn activate(home: &Path, params: &Value) -> Result<Value> {
    change(home, |recipe, kept| {
        let id = params["id"].as_str().unwrap_or_default();
        if let Some(at) = position(kept, &params["id"]) {
            let own = kept["variants"][at].clone();
            nuun_recipe::variants::variant(recipe, &own)?;
            let base = own["base"].as_str().unwrap_or_default().to_owned();
            kept["active"][base] = json!(id);
        } else {
            let known = recipe["flows"]
                .as_array()
                .into_iter()
                .flatten()
                .any(|f| f["id"] == id);
            require(known, "unknown_flow", "No such flow")?;
            kept["active"]
                .as_object_mut()
                .expect("an object")
                .remove(id);
        }
        Ok(json!({"id": id}))
    })
}

/// `flow_delete {id}`: only a variant. Its preset comes back into use; plans made with it stay as they are.
pub fn delete(home: &Path, params: &Value) -> Result<Value> {
    change(home, |_, kept| {
        let at = position(kept, &params["id"]).ok_or_else(missing)?;
        kept["variants"].as_array_mut().expect("a list").remove(at);
        let id = params["id"].as_str().unwrap_or_default();
        kept["active"]
            .as_object_mut()
            .expect("an object")
            .retain(|_, v| *v != params["id"]);
        kept["layout"]
            .as_object_mut()
            .expect("an object")
            .remove(id);
        Ok(json!({"id": id}))
    })
}

/// `flow_layout {id, layout: {block: [x, y]}}`: where the nodes were left, of a preset or a variant. An empty layout goes
/// back to the automatic one. It is only a drawing: it makes no revision.
pub fn layout(home: &Path, params: &Value) -> Result<Value> {
    let spots = params["layout"]
        .as_object()
        .filter(|l| l.len() <= 100)
        .ok_or_else(|| Error::new("invalid_params", "layout must be an object"))?;
    let fine = |spot: &Value| {
        spot.as_array().is_some_and(|p| {
            p.len() == 2
                && p.iter()
                    .all(|n| n.as_f64().is_some_and(|n| n.abs() <= 100_000.0))
        })
    };
    require(
        spots.values().all(fine),
        "invalid_params",
        "A node goes at [x, y]",
    )?;
    change(home, |recipe, kept| {
        let id = params["id"].as_str().unwrap_or_default();
        let known = position(kept, &params["id"]).is_some()
            || recipe["flows"]
                .as_array()
                .into_iter()
                .flatten()
                .any(|f| f["id"] == id);
        require(known, "unknown_flow", "No such flow")?;
        let all = kept["layout"].as_object_mut().expect("an object");
        if spots.is_empty() {
            all.remove(id);
        } else {
            all.insert(id.to_owned(), params["layout"].clone());
        }
        Ok(json!({"id": id}))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn all(home: &Path) -> Value {
        flows(&Catalog::open(home).unwrap(), &nuun_recipe::template())
            .unwrap()
            .0
    }

    fn of(home: &Path, id: &Value) -> Value {
        all(home)
            .as_array()
            .unwrap()
            .iter()
            .find(|f| f["id"] == *id)
            .cloned()
            .unwrap_or(Value::Null)
    }

    fn wedding() -> Value {
        json!({"base": "camera", "title": "Bodas", "blocks": {"clean_card": {"off": true}}})
    }

    #[test]
    fn a_variant_is_saved_used_and_deleted() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().canonicalize().unwrap();
        assert_eq!(of(&home, &json!("camera"))["active"], true);
        let made = save(&home, &json!({"flow": wedding()})).unwrap();
        let id = made["id"].clone();
        assert_eq!(of(&home, &id)["active"], false);
        activate(&home, &json!({"id": id})).unwrap();
        assert_eq!(
            (
                &of(&home, &id)["active"],
                &of(&home, &json!("camera"))["active"]
            ),
            (&json!(true), &json!(false))
        );
        // The other presets do not notice.
        assert_eq!(of(&home, &json!("photos"))["active"], true);
        delete(&home, &json!({"id": id})).unwrap();
        assert_eq!(of(&home, &id), Value::Null);
        assert_eq!(of(&home, &json!("camera"))["active"], true);
        assert_eq!(
            delete(&home, &json!({"id": "camera"})).unwrap_err().code,
            "unknown_flow"
        );
    }

    #[test]
    fn each_save_keeps_the_one_before() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().canonicalize().unwrap();
        let id = save(&home, &json!({"flow": wedding()})).unwrap()["id"].clone();
        let mut next = wedding();
        next["id"] = id.clone();
        next["title"] = json!("Bodas 2027");
        let stale = save(&home, &json!({"flow": next, "revision": 7})).unwrap_err();
        assert_eq!(stale.code, "flow_changed");
        save(&home, &json!({"flow": next, "revision": 1})).unwrap();
        let read = of(&home, &id);
        assert_eq!(
            (&read["title"], &read["revision"]),
            (&json!("Bodas 2027"), &json!(2))
        );
        assert_eq!(read["history"][0]["title"], "Bodas");
        restore(&home, &json!({"id": id, "revision": 1})).unwrap();
        let read = of(&home, &id);
        assert_eq!(
            (&read["title"], &read["revision"]),
            (&json!("Bodas"), &json!(3))
        );
        assert_eq!(read["history"].as_array().unwrap().len(), 2);
        // What cannot be used cannot be saved.
        let bad =
            json!({"flow": {"base": "camera", "title": "x", "blocks": {"archive": {"off": true}}}});
        assert_eq!(save(&home, &bad).unwrap_err().code, "invalid_flow");
    }

    #[test]
    fn moving_a_node_is_only_a_drawing() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().canonicalize().unwrap();
        layout(
            &home,
            &json!({"id": "camera", "layout": {"card": [10, -20.5]}}),
        )
        .unwrap();
        assert_eq!(
            of(&home, &json!("camera"))["layout"],
            json!({"card": [10, -20.5]})
        );
        layout(&home, &json!({"id": "camera", "layout": {}})).unwrap();
        assert_eq!(of(&home, &json!("camera"))["layout"], json!({}));
        for bad in [json!({"card": [1]}), json!({"card": "x"}), json!([])] {
            let e = layout(&home, &json!({"id": "camera", "layout": bad})).unwrap_err();
            assert_eq!(e.code, "invalid_params");
        }
    }

    #[test]
    fn a_variant_its_preset_no_longer_admits_leaves_the_preset_in_use() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().canonicalize().unwrap();
        WritableCatalog::open(&home)
            .unwrap()
            .set(
                KEY,
                &json!({"variants": [{"id": "v", "base": "camera", "title": "Vieja", "revision": 1,
                    "blocks": {"gone": {"off": true}}}], "active": {"camera": "v"}}),
            )
            .unwrap();
        let (all, broken) =
            flows(&Catalog::open(&home).unwrap(), &nuun_recipe::template()).unwrap();
        assert_eq!(all[0]["active"], true);
        assert_eq!(broken[0]["problems"][0]["code"], "unknown_block");
    }
}
