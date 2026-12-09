//! §5.1: the suite's groups, edited one at a time by the agent (`lights_group_set`, `lights_group_delete`,
//! `lights_groups_order`), and §6.1: the recording trigger. Both read and write `suite.json` as its only
//! writer, keeping every other field of the file as it was.

use super::{Service, invalid};
use nu9ve_engine::RpcError;
use nu9ve_lights::id;
use nu9ve_lights::library::{self, Body, Layer};
use serde_json::{Map, Value, json};
use std::path::Path;

/// The hold the recording trigger takes. Its `:` is not allowed in an app's hold, so no app can take or
/// release it by mistake.
pub const RECORDING_HOLD: &str = "suite:recording";

impl Service {
    /// Reads `suite.json`, lets `change` edit it and writes it back if the result is a valid file. A file
    /// that does not parse is never overwritten.
    fn edit_suite(
        &self,
        change: impl FnOnce(&mut Map<String, Value>) -> Result<(), RpcError>,
    ) -> Result<u64, RpcError> {
        let _writing = self.library_lock.lock().unwrap_or_else(|e| e.into_inner());
        let path = self.library.join("suite.json");
        let mut doc: Map<String, Value> = match std::fs::read(&path) {
            Err(_) => json!({"contract": nu9ve_lights::CONTRACT, "layer": "suite", "looks": []})
                .as_object()
                .cloned()
                .unwrap_or_default(),
            Ok(bytes) => {
                library::parse(&bytes, Layer::Suite, None).map_err(|p| {
                    invalid(format!(
                        "El archivo de la suite no vale ({p}): no se sobrescribe."
                    ))
                })?;
                serde_json::from_slice::<Value>(&bytes)
                    .ok()
                    .and_then(|v| v.as_object().cloned())
                    .unwrap_or_default()
            }
        };
        change(&mut doc)?;
        let bytes = serde_json::to_vec(&Value::Object(doc)).map_err(|e| invalid(e.to_string()))?;
        library::parse(&bytes, Layer::Suite, None).map_err(|p| invalid(format!("group: {p}")))?;
        std::fs::create_dir_all(&self.library)
            .map_err(|e| RpcError::new("internal_error", e.to_string()))?;
        nu9ve_fs::atomic_write(&path, &bytes)
            .map_err(|e| RpcError::new("internal_error", e.to_string()))?;
        let mut revision = 0;
        self.shared.with(|m| {
            m.event(json!({"type": "library", "layer": "suite", "app": null, "profile_id": null}));
            // The inventory lists the suite's groups.
            m.event(json!({"type": "inventory"}));
            revision = m.revision;
        });
        Ok(revision)
    }

    /// `lights_group_set`: creates a group of the suite, or replaces the one with its id where it is.
    pub(super) fn group_set(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let group = args
            .get("group")
            .and_then(Value::as_object)
            .ok_or_else(|| invalid("group es {id, title, members}."))?
            .clone();
        let gid = group
            .get("id")
            .and_then(Value::as_str)
            .filter(|g| id::kind(g) == Some(id::Kind::Group))
            .ok_or_else(|| invalid("El id de un grupo de la suite es suite:group:<nombre>."))?
            .to_owned();
        if group
            .keys()
            .any(|k| !matches!(k.as_str(), "id" | "title" | "members"))
        {
            return Err(invalid("group sólo lleva id, title y members."));
        }
        let mut created = false;
        let revision = self.edit_suite(|doc| {
            let groups = doc
                .entry("groups")
                .or_insert_with(|| json!([]))
                .as_array_mut()
                .ok_or_else(|| invalid("groups es una lista."))?;
            match groups.iter_mut().find(|g| g["id"] == gid.as_str()) {
                Some(g) => *g = Value::Object(group),
                None => {
                    groups.push(Value::Object(group));
                    created = true;
                }
            }
            Ok(())
        })?;
        Ok(json!({"group": gid, "created": created, "revision": revision}))
    }

    /// `lights_group_delete`: removes a group of the suite that no look of the library uses.
    pub(super) fn group_delete(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let gid = args
            .get("group")
            .and_then(Value::as_str)
            .filter(|g| id::kind(g) == Some(id::Kind::Group))
            .ok_or_else(|| invalid("group es el id de un grupo de la suite."))?
            .to_owned();
        let users = looks_using(&self.library, &gid);
        if !users.is_empty() {
            return Err(RpcError::new(
                "in_use",
                format!("Lo usan estos looks: {}.", users.join(", ")),
            ));
        }
        let revision = self.edit_suite(|doc| {
            let groups = doc.get_mut("groups").and_then(Value::as_array_mut);
            let Some(groups) = groups.filter(|g| g.iter().any(|x| x["id"] == gid.as_str())) else {
                return Err(RpcError::new("not_found", "No hay ese grupo."));
            };
            groups.retain(|g| g["id"] != gid.as_str());
            if groups.is_empty() {
                doc.remove("groups");
            }
            Ok(())
        })?;
        Ok(json!({"group": gid, "deleted": true, "revision": revision}))
    }

    /// `lights_groups_order`: the suite's groups in a new order, every one of them once.
    pub(super) fn groups_order(&self, args: &Map<String, Value>) -> Result<Value, RpcError> {
        let order: Vec<String> = args
            .get("order")
            .and_then(Value::as_array)
            .map(|o| {
                o.iter()
                    .filter_map(Value::as_str)
                    .map(str::to_owned)
                    .collect()
            })
            .ok_or_else(|| invalid("order es la lista de ids de los grupos de la suite."))?;
        let revision = self.edit_suite(|doc| {
            let groups = doc
                .get("groups")
                .and_then(Value::as_array)
                .cloned()
                .unwrap_or_default();
            let mut sorted: Vec<&str> = groups.iter().filter_map(|g| g["id"].as_str()).collect();
            let mut asked: Vec<&str> = order.iter().map(String::as_str).collect();
            sorted.sort_unstable();
            asked.sort_unstable();
            if sorted != asked {
                return Err(invalid(
                    "order lleva cada grupo de la suite una vez, y ninguno más.",
                ));
            }
            let next: Vec<Value> = order
                .iter()
                .filter_map(|o| groups.iter().find(|g| g["id"] == o.as_str()).cloned())
                .collect();
            doc.insert("groups".into(), Value::Array(next));
            Ok(())
        })?;
        Ok(json!({"order": order, "revision": revision}))
    }

    /// §6.1: this machine started or stopped recording. Puts the suite's recording look under its hold,
    /// or gives back what each light showed.
    pub(super) fn recording_changed(&self, capturing: bool) {
        let suite = self.read_layer(Layer::Suite, None, None).0;
        let Some(trigger) = suite.as_ref().and_then(|d| d.recording.clone()) else {
            if !capturing {
                // A trigger removed while recording still gives back what it took.
                let _ = self.release_hold(
                    RECORDING_HOLD,
                    self.ms_of(None, library::DEFAULT_RELEASE, None),
                );
            }
            return;
        };
        if capturing {
            let Some(look) = suite
                .as_ref()
                .and_then(|d| d.looks.iter().find(|l| l.id == trigger.look))
            else {
                return;
            };
            let default = look
                .transition
                .clone()
                .unwrap_or_else(|| library::DEFAULT_TRANSITION.to_owned());
            let ms = self.ms_of(trigger.transition.as_ref(), &default, suite.as_ref());
            let body: Body = look.body.clone();
            let _ = self.apply(Some(look.id.clone()), body, ms, Some(RECORDING_HOLD), None);
        } else {
            let ms = self.ms_of(
                trigger.release.as_ref(),
                library::DEFAULT_RELEASE,
                suite.as_ref(),
            );
            let _ = self.release_hold(RECORDING_HOLD, ms);
        }
    }

    /// A transition of the suite layer (an id or milliseconds) in milliseconds; `default` when absent or
    /// unknown.
    fn ms_of(&self, v: Option<&Value>, default: &str, suite: Option<&library::Doc>) -> u32 {
        let by_id = |name: &str| {
            library::builtin_transitions()
                .into_iter()
                .chain(suite.map(|d| d.transitions.clone()).unwrap_or_default())
                .find(|t| t.id == name)
                .map(|t| t.ms)
        };
        let fallback = by_id(default).unwrap_or(0);
        match v {
            Some(Value::String(t)) => by_id(t).unwrap_or(fallback),
            Some(n) => n
                .as_u64()
                .and_then(|ms| u32::try_from(ms).ok())
                .unwrap_or(fallback),
            None => fallback,
        }
    }
}

/// The looks of every layer under `dir` whose states name `group`: `<layer file>:<look id>`.
fn looks_using(dir: &Path, group: &str) -> Vec<String> {
    let mut files: Vec<(String, std::path::PathBuf)> = Vec::new();
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let path = e.path();
        if path.is_dir() {
            for f in std::fs::read_dir(&path).into_iter().flatten().flatten() {
                files.push((
                    format!(
                        "{}/{}",
                        e.file_name().to_string_lossy(),
                        f.file_name().to_string_lossy()
                    ),
                    f.path(),
                ));
            }
        } else {
            files.push((e.file_name().to_string_lossy().into_owned(), path));
        }
    }
    let mut out = Vec::new();
    for (name, path) in files {
        if path.extension().is_none_or(|x| x != "json") {
            continue;
        }
        let Some(v) = std::fs::read(&path)
            .ok()
            .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        else {
            continue;
        };
        for look in v["looks"].as_array().into_iter().flatten() {
            let uses = look["states"]
                .as_array()
                .is_some_and(|s| s.iter().any(|e| e["target"] == group));
            if uses {
                out.push(format!("{name}:{}", look["id"].as_str().unwrap_or("?")));
            }
        }
    }
    out.sort();
    out
}
