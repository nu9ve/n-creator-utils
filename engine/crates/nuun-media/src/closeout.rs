//! Reviewed project closeout using the shared ingest and release journals.

use crate::action::{Action, ActionProgress};
use crate::catalog::{Catalog, WritableCatalog, writer_lock};
use crate::clipper_release::Guard;
use crate::planner::{build_plan, destination_path};
use crate::reads::{closure_settings, project_record, related};
use crate::release::{self, checked_hash};
use crate::tree::{Root, stamp_json};
use crate::volumes::{self, Backend, truthy};
use crate::{editorial, transcripts};
use nu9ve_json::{Error, Result, digest, require, uid};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or_default()
}

fn param<'a>(params: &'a Value, key: &str) -> Result<&'a str> {
    params[key]
        .as_str()
        .ok_or_else(|| Error::new("internal_error", format!("'{key}'")))
}

fn settings_group(catalog: &Catalog, id: &str) -> Result<Vec<(String, Value)>> {
    let mut ids = vec![id.to_owned()];
    ids.extend(related(catalog, id)?);
    ids.into_iter()
        .map(|id| Ok((id.clone(), closure_settings(catalog, &id)?)))
        .collect()
}

fn group_digest(group: &[(String, Value)]) -> String {
    if group.len() == 1 {
        digest(&group[0].1)
    } else {
        digest(&Value::Object(group.iter().cloned().collect()))
    }
}

fn check_decisions(catalog: &Catalog, plan: &Value) -> Result<()> {
    require(
        group_digest(&settings_group(catalog, text(plan, "closure_project_id"))?)
            == plan["closure_settings_digest"],
        "plan_changed",
        "Cambió el cierre del proyecto; revisa un plan nuevo",
    )
}

pub(crate) fn validate_consent(catalog: &Catalog, plan: &Value) -> Result<()> {
    require(
        catalog
            .get(&format!("closure-consent:{}", text(plan, "id")))?
            .is_some_and(|consent| consent["digest"] == plan["digest"]),
        "confirmation_required",
        "Confirma el cierre completo desde su revisión antes de liberar",
    )?;
    check_decisions(catalog, plan)
}

pub fn plan(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    plan_with(home, backend, params, |catalog, paths| {
        release::consumers(home, catalog, paths)
    })
}

fn plan_with(
    home: &Path,
    backend: &dyn Backend,
    params: &Value,
    inspect: impl FnOnce(&Catalog, &[(String, Option<String>)]) -> Result<Value>,
) -> Result<Value> {
    if let Some(key) = params.as_object().and_then(|map| {
        map.keys().find(|key| {
            ![
                "project_id",
                "archive",
                "work",
                "release_work",
                "review_id",
                "backup_only",
                "retire_clipper",
                "trash_editor",
            ]
            .contains(&key.as_str())
        })
    }) {
        require(
            key != "progress",
            "invalid_request",
            "Progress callbacks are internal to the local service",
        )?;
        return Err(Error::new(
            "internal_error",
            format!("plan_close() got an unexpected keyword argument '{key}'"),
        ));
    }
    let project_id = param(params, "project_id")?;
    let archive = param(params, "archive")?;
    let work = param(params, "work")?;
    let release_work = params
        .get("release_work")
        .map_or(Some(true), Value::as_bool)
        .ok_or_else(|| Error::new("invalid_request", "release_work debe ser booleano"))?;
    let backup_only = params
        .get("backup_only")
        .map_or(Some(false), Value::as_bool)
        .ok_or_else(|| Error::new("invalid_request", "backup_only debe ser booleano"))?;
    let retire_clipper = params
        .get("retire_clipper")
        .map_or(Some(false), Value::as_bool)
        .ok_or_else(|| Error::new("invalid_request", "retire_clipper debe ser booleano"))?;
    require(
        !(release_work && backup_only) && (!retire_clipper || release_work),
        "invalid_request",
        "Elige un respaldo sin retiro o un cierre completo",
    )?;
    let trash_editor = params
        .get("trash_editor")
        .map_or(Some(false), Value::as_bool)
        .ok_or_else(|| Error::new("invalid_request", "trash_editor debe ser booleano"))?;
    require(
        !trash_editor || retire_clipper && cfg!(target_os = "macos"),
        "invalid_request",
        "La Papelera editorial requiere el retiro revisado de Clipper en macOS",
    )?;
    if !params["review_id"].is_null() {
        require(
            params["review_id"].as_str().is_some_and(|id| {
                crate::captures::python_uuid(id)
                    .is_some_and(|normalized| normalized == id.to_ascii_lowercase())
            }),
            "invalid_request",
            "Expected a review UUID",
        )?;
    }
    let catalog = Catalog::open(home)?;
    let progress_catalog = WritableCatalog::open(home)?;
    let mut progress = ActionProgress::closure(
        &progress_catalog,
        params["review_id"].as_str(),
        Action::planning("closeout"),
        "review_inventory",
    )?;
    progress.report()?;
    let (_, profile, title) = project_record(&catalog, project_id)?;
    let group = settings_group(&catalog, project_id)?;
    let config_digest = group_digest(&group);
    let mut titles = Map::new();
    let mut owned = Vec::new();
    for (id, settings) in &group {
        let (_, _, title) = project_record(&catalog, id)?;
        titles.insert(id.clone(), json!(title));
        for item in settings["finals"].as_array().into_iter().flatten() {
            let published = item
                .get("published")
                .map_or_else(|| truthy(&settings["published"]), truthy);
            if release_work || backup_only || published {
                owned.push((id, item, published));
            }
        }
    }
    if release_work {
        require(
            group[0].1["no_more"] == true,
            "project_incomplete",
            "Confirma que la selección contiene todas las entregas definitivas",
        )?;
        require(
            group[0].1["required"]
                .as_array()
                .into_iter()
                .flatten()
                .all(|role| owned.iter().any(|(_, item, _)| item["role"] == *role)),
            "missing_deliveries",
            "Faltan tipos de entrega requeridos",
        )?;
    } else {
        require(
            !owned.is_empty(),
            "project_incomplete",
            if backup_only {
                "Elige al menos un final para respaldar"
            } else {
                "Marca al menos un final como publicado"
            },
        )?;
    }
    let archive = catalog.volume(archive)?;
    let work = catalog.volume(work)?;
    require(
        work["role"] == "work" && archive["role"] == "archive",
        "invalid_role",
        "Elige trabajo y respaldo",
    )?;
    let source_info = volumes::check(backend, &work)?;
    let archive_info = volumes::check(backend, &archive)?;
    require(
        volumes::independent(&source_info, &archive_info),
        "same_physical_disk",
        "Trabajo y respaldo deben ser discos distintos",
    )?;
    let archive_root = Path::new(text(&archive, "root"));
    let work_root = Path::new(text(&work, "root"));
    let archive_tree = Root::open(archive_root)?;
    let mut candidates = Vec::new();
    let prefix = |volume: &Value| {
        format!(
            "{}/{profile}",
            volume["finals_prefix"].as_str().unwrap_or("002_finales")
        )
    };
    crate::projects::delivery_files(&archive_root.join(prefix(&archive)), &mut candidates);
    let mut inventory = if release_work {
        review_editorial(home, backend, &catalog, &group, &archive, &work, &title)?
    } else {
        EditorialReview::default()
    };
    let mut copies = Vec::new();
    let mut claimed = BTreeMap::new();
    for raw in &inventory.finals {
        let path = text(raw, "archive_path");
        let sha = text(raw, "sha256");
        require(
            claimed
                .insert(path.to_owned(), (sha.to_owned(), Value::Null))
                .is_none_or(|(prior, _)| prior == sha),
            "destination_conflict",
            "Dos archivos distintos llegarían al mismo destino",
        )?;
    }
    let mut originals = BTreeSet::new();
    let mut needed = 0u64;
    // Receipts stand in for hashing while a file keeps the stamp its verified copy left. A final with no receipt is
    // hashed while it is copied: applying fills its hash in from that copy's receipt (resolve_copied) and hashes the
    // archive copy again right before releasing anything.
    let archived = release::Receipts::load(&catalog, text(&archive, "id"))?;
    let worked = release::Receipts::load(&catalog, text(&work, "id"))?;
    progress.meter.files_total = owned.len();
    progress.stage = "review_final";
    for (owner, item, published) in owned {
        let volume = catalog.volume(text(item, "volume_id"))?;
        volumes::check(backend, &volume)?;
        let rel = crate::rules::relative(text(item, "path"))?;
        let tree = Root::open(Path::new(text(&volume, "root")))?;
        progress
            .meter
            .holding(rel, text(&volume, "name"), "", "verify");
        progress.report()?;
        let receipts = if volume["id"] == archive["id"] {
            &archived
        } else {
            &worked
        };
        let stamp = tree
            .stat(rel)?
            .map(|stamp| stamp_json(&stamp))
            .ok_or_else(|| Error::new("internal_error", format!("[FileNotFoundError] {rel}")))?;
        require(
            stamp == item["stamp"],
            "source_changed",
            "Un final cambió; vuelve a vincularlo",
        )?;
        let mut known = receipts.known(&tree, rel)?.map(|(sha, _)| sha);
        let hash_now = |known: &mut Option<String>| -> Result<String> {
            if let Some(sha) = known {
                return Ok(sha.clone());
            }
            let (sha, now) = checked_hash(&tree, rel)?.ok_or_else(|| {
                Error::new("internal_error", format!("[FileNotFoundError] {rel}"))
            })?;
            require(
                now == stamp,
                "source_changed",
                "Un final cambió; vuelve a vincularlo",
            )?;
            *known = Some(sha.clone());
            Ok(sha)
        };
        let mut copy_required = false;
        let keep_work = volume["role"] == "work" && (backup_only || !published);
        let mut archive_stamp = stamp.clone();
        let archive_path = if volume["role"] == "archive" {
            require(
                volume["id"] == archive["id"],
                "invalid_volume",
                "El final está en otro respaldo",
            )?;
            hash_now(&mut known)?;
            rel.to_owned()
        } else {
            require(
                volume["id"] == work["id"],
                "invalid_volume",
                "El final está en otro disco de trabajo",
            )?;
            require(
                Path::new(rel).starts_with(prefix(&work)),
                "unsafe_path",
                "Selecciona finales del mismo perfil",
            )?;
            let name = rel.rsplit('/').next().unwrap_or(rel);
            let mut existing = None;
            for candidate in candidates
                .iter()
                .filter(|path| path.file_name().is_some_and(|n| n == name))
            {
                if nu9ve_volumes::stamp(candidate)?.size
                    != stamp["size"].as_u64().unwrap_or_default()
                {
                    continue;
                }
                let path = candidate
                    .strip_prefix(archive_root)
                    .map_err(|_| Error::new("unsafe_path", "Archive path outside its root"))?
                    .to_string_lossy();
                let sha = hash_now(&mut known)?;
                if let Some((found, candidate_stamp)) = archived.hash(&archive_tree, &path)?
                    && found == sha
                {
                    archive_stamp = candidate_stamp;
                    existing = Some(path.into_owned());
                    break;
                }
            }
            let dest = if let Some(path) = existing {
                path
            } else {
                let parent = work_root
                    .join(rel)
                    .parent()
                    .map(Path::to_path_buf)
                    .ok_or_else(|| Error::new("unsafe_path", "Final has no parent"))?;
                let role = if item["role"] == "auxiliary"
                    && rel
                        .split('/')
                        .any(|p| p.to_lowercase().contains("thumbnail"))
                {
                    "thumbnail"
                } else {
                    text(item, "role")
                };
                let transfer = build_plan(
                    home,
                    backend,
                    &json!({
                        "source": parent, "archive": archive["id"], "project": titles[owner],
                        "profile": profile, "archive_only": true, "confirm_archive_only": true,
                        "work_decision": "skipped", "cleanup": false, "camera": "generic", "source_kind": "delivery",
                        "delivery_paths": [name], "finals_route": true, "finals_role": role,
                    }),
                )?;
                let dest =
                    destination_path(&archive, &transfer, &transfer["units"][0], name, true)?
                        .ok_or_else(|| Error::new("invalid_plan", "Missing finals destination"))?;
                if archive_tree.stat(&dest)?.is_some()
                    && let Some((existing, _)) = archived.hash(&archive_tree, &dest)?
                {
                    require(
                        existing == hash_now(&mut known)?,
                        "destination_conflict",
                        "Ya existe otro final distinto en el destino elegido",
                    )?;
                }
                needed += stamp["size"].as_u64().unwrap_or_default();
                copies.push(transfer);
                copy_required = true;
                archive_stamp = Value::Null;
                dest
            };
            if !keep_work {
                require(
                    originals.insert(rel),
                    "overlapping_roots",
                    "Hay carpetas superpuestas; revisa las asociaciones",
                )?;
                inventory.entries.push(json!({"path": rel, "stamp": stamp, "sha256": known, "archive_path": dest, "category": "final"}));
                inventory.replacements.insert(
                    work_root.join(rel).to_string_lossy().into_owned(),
                    Some(archive_root.join(&dest).to_string_lossy().into_owned()),
                );
            }
            dest
        };
        let claim = known
            .clone()
            .unwrap_or_else(|| format!("pending:{}:{rel}", text(&volume, "id")));
        if let Some((previous, role)) =
            claimed.insert(archive_path.clone(), (claim.clone(), item["role"].clone()))
        {
            require(
                previous == claim,
                "destination_conflict",
                "Dos archivos distintos llegarían al mismo destino",
            )?;
            require(
                role.is_null() || role == item["role"],
                "destination_conflict",
                "La misma entrega no puede contar como dos tipos distintos",
            )?;
        }
        inventory.finals.push(json!({"archive_path": archive_path, "sha256": known, "role": item["role"], "owner": owner,
            "original": {"volume_id": item["volume_id"], "path": rel}, "original_stamp": stamp,
            "copy_required": copy_required, "keep_work": keep_work, "archive_stamp": archive_stamp}));
        progress
            .meter
            .finished("verified", rel, text(&volume, "name"));
    }
    let source_info = volumes::check(backend, &work)?;
    let archive_info = volumes::check(backend, &archive)?;
    require(
        volumes::independent(&source_info, &archive_info),
        "same_physical_disk",
        "Trabajo y respaldo deben ser discos distintos",
    )?;
    require(
        needed == 0
            || archive_info["free"].as_u64().unwrap_or_default()
                >= needed + (64 * 1024 * 1024).max(needed / 20),
        "insufficient_space",
        "No hay espacio para todos los finales seleccionados",
    )?;
    require(
        release_work || backup_only || !inventory.entries.is_empty(),
        "nothing_to_release",
        "Los finales publicados elegidos ya están en el respaldo",
    )?;
    let mut paths = BTreeSet::new();
    require(
        inventory
            .entries
            .iter()
            .all(|entry| paths.insert(text(entry, "path"))),
        "overlapping_roots",
        "Hay carpetas superpuestas; revisa las asociaciones",
    )?;
    let (regenerable, transcript_plan, retirements) = if release_work {
        let roots = transcripts::clipper_roots(&work, &inventory.editors)?;
        let retirements = if retire_clipper {
            editorial::retirement_plans(home, &catalog, &work, &roots, trash_editor)?
        } else {
            Vec::new()
        };
        let (regenerable, notes) = editorial::regenerables(home, &catalog, work_root, &roots);
        inventory.retained.extend(notes);
        let transcripts =
            transcripts::plan(&catalog, backend, text(&archive, "id"), &roots, |root| {
                editorial::invoke(
                    home,
                    &catalog,
                    &["transcripts-export", &root.to_string_lossy()],
                )
            })?;
        (regenerable, transcripts, retirements)
    } else {
        (Vec::new(), Value::Null, Vec::new())
    };
    progress.stage = "inspecting_clipper";
    progress.meter.current.clear();
    progress.report()?;
    let replacements: Vec<_> = inventory
        .replacements
        .iter()
        .map(|(from, to)| (from.clone(), to.clone()))
        .collect();
    let consumers = if inventory.entries.is_empty() {
        json!({"blockers": [], "relinks": [], "dependencies": null})
    } else {
        inspect(&catalog, &replacements)?
    };
    let bytes: u64 = inventory
        .entries
        .iter()
        .filter_map(|entry| entry["stamp"]["size"].as_u64())
        .sum();
    let count = |field: &str| {
        regenerable
            .iter()
            .filter_map(|group| group[field].as_u64())
            .sum::<u64>()
    };
    let already_complete = release_work
        && inventory.entries.is_empty()
        && copies.is_empty()
        && regenerable.is_empty()
        && retirements.is_empty()
        && !truthy(&transcript_plan["files"])
        && group
            .iter()
            .map(|(id, _)| catalog.get(&format!("project-released:{id}")))
            .collect::<Result<Vec<_>>>()?
            .iter()
            .all(|value| value.as_ref().is_some_and(truthy));
    let id = uid()?;
    let mut value = json!({"schema": "nu9ve-release/1", "id": id, "created_at": nu9ve_time::now_utc(),
        "archive_id": archive["id"], "source_root": work["root"], "source_identity": source_info,
        "work_id": work["id"], "scope": work["prefix"], "project": title, "entries": inventory.entries, "preserved": inventory.preserved,
        "replacements": inventory.replacements, "replacement_checks": [], "bytes": bytes, "consumers": consumers,
        "state": "review", "cleaned": {}, "retained_editors": inventory.retained, "closure_project_id": project_id,
        "closure_settings_digest": config_digest, "closure_scopes": inventory.scopes, "closure_finals": inventory.finals, "closure_copies": copies,
        "closure_finish": release_work, "closure_inventory_checked": true,
        "closure_group": group.iter().map(|(id, _)| id).collect::<Vec<_>>(), "closure_group_titles": titles,
        "clipper_regenerable": regenerable, "clipper_files": count("files"), "clipper_bytes": count("bytes"), "clipper_cleaned": {},
        "transcripts": transcript_plan, "already_complete": already_complete});
    if backup_only {
        value["closure_backup_only"] = json!(true);
    }
    if !retirements.is_empty() {
        value["clipper_retirements"] = json!(retirements);
    }
    value["digest"] = json!(digest(&value));
    let _lock = crate::catalog::writer_lock_waiting(home)?;
    check_decisions(&Catalog::open(home)?, &value)?;
    WritableCatalog::open(home)?.set(&format!("release:{id}"), &value)?;
    Ok(value)
}

#[derive(Default)]
struct EditorialReview {
    entries: Vec<Value>,
    finals: Vec<Value>,
    replacements: BTreeMap<String, Option<String>>,
    preserved: BTreeSet<String>,
    editors: Vec<String>,
    scopes: Vec<Value>,
    retained: Vec<String>,
}

fn review_editorial(
    home: &Path,
    backend: &dyn Backend,
    catalog: &Catalog,
    group: &[(String, Value)],
    archive: &Value,
    work: &Value,
    title: &str,
) -> Result<EditorialReview> {
    let work_root = Path::new(text(work, "root"));
    let origin = Root::open(work_root)?;
    let target = Root::open(Path::new(text(archive, "root")))?;
    let all_assets = crate::reads::library(catalog, &json!({}))?;
    let mut assets = Vec::new();
    let mut raw_scopes = Vec::new();
    let mut review = EditorialReview::default();
    let profiles = catalog.get("creative-profiles")?.unwrap_or(Value::Null);
    for (id, _) in group {
        let (_, profile, title) = project_record(catalog, id)?;
        let fallback = format!("{profile}_raw");
        let raw_dir = profiles[&profile]["raw_dir"].as_str().unwrap_or(&fallback);
        let mut raw = BTreeSet::new();
        for asset in all_assets
            .iter()
            .filter(|asset| asset["project_id"] == *id && asset["kind"] != "delivery")
        {
            let job_id = text(asset, "job_id");
            let job = crate::reads::job(catalog, &json!({"job_id": job_id}))?;
            let profile = text(asset, "profile");
            let default_route = format!("{profile}_raw");
            let route = job["plan"]["profile_routes"][profile]
                .as_str()
                .unwrap_or(&default_route);
            let depth = text(work, "prefix").split('/').count() + route.split('/').count() + 1;
            for copy in catalog.json_rows(
                "SELECT payload FROM copies WHERE job_id=? AND volume_id=?",
                (job_id, text(work, "id")),
            )? {
                if asset["paths"]
                    .as_array()
                    .is_some_and(|paths| paths.contains(&copy["path"]))
                {
                    let parts: Vec<_> = crate::rules::relative(text(&copy, "destination"))?
                        .split('/')
                        .collect();
                    if parts.len() > depth {
                        raw.insert(parts[..depth].join("/"));
                    }
                }
            }
            assets.push((asset, job));
        }
        let mut titles = BTreeSet::from([title]);
        let aliases = catalog.json_rows(
            "SELECT json_quote(alias) FROM project_aliases WHERE project_id=?",
            [id],
        )?;
        titles.extend(aliases.iter().filter_map(Value::as_str).map(str::to_owned));
        raw.extend(
            titles
                .iter()
                .map(|title| format!("{}/{raw_dir}/{title}", text(work, "prefix"))),
        );
        for scope in raw {
            if !raw_scopes.contains(&scope) {
                raw_scopes.push(scope);
            }
        }
        for editor in transcripts::editor_roots(catalog, id, work)? {
            if !review.editors.contains(&editor) {
                review.editors.push(editor);
            }
        }
    }
    require(
        !assets.is_empty(),
        "missing_sources",
        "Este proyecto no tiene fuentes catalogadas; adopta/verifica sus raws antes de liberar",
    )?;
    for scope in raw_scopes {
        review.scopes.push(json!({"kind": "raw", "path": scope}));
        let (selected, kept) = match release::selected_files(&origin, &scope, false) {
            Ok(found) => found,
            Err(error)
                if nu9ve_volumes::fs::python_exception(&error) == Some("FileNotFoundError") =>
            {
                continue;
            }
            Err(error) => return Err(error),
        };
        review.preserved.extend(kept);
        if !selected.is_empty() {
            let raw = release::raw_closeout_plan(
                home,
                backend,
                &json!({
                    "archive": archive["id"], "work": work["id"], "path": scope, "project": title,
                }),
            )?;
            review.entries.extend(
                raw["entries"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .cloned()
                    .map(|mut entry| {
                        entry["category"] = json!("raw");
                        entry
                    }),
            );
            review.replacements.extend(release::replacements(&raw));
        }
    }
    let mut verified: BTreeMap<(String, String), Value> = review
        .entries
        .iter()
        .map(|entry| {
            (
                (
                    text(entry, "archive_path").to_owned(),
                    text(entry, "sha256").to_owned(),
                ),
                Value::Null,
            )
        })
        .collect();
    for (asset, job) in assets {
        require(
            !matches!(
                text(&job, "state"),
                "copying" | "cleaning_source" | "paused" | "failed" | "backup_verified"
            ),
            "open_job",
            "Hay una operación de fuentes pendiente",
        )?;
        for original in asset["paths"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(Value::as_str)
        {
            let copy = catalog
                .json_rows(
                    "SELECT payload FROM copies WHERE job_id=? AND volume_id=? AND relative_path=?",
                    (text(asset, "job_id"), text(archive, "id"), original),
                )?
                .into_iter()
                .next()
                .ok_or_else(|| {
                    Error::new(
                        "missing_receipt",
                        "Falta respaldo registrado de una fuente del proyecto",
                    )
                })?;
            let path = text(&copy, "destination");
            let sha = text(&copy, "sha256");
            let stamp = match verified.entry((path.to_owned(), sha.to_owned())) {
                std::collections::btree_map::Entry::Occupied(entry) => entry.into_mut(),
                std::collections::btree_map::Entry::Vacant(entry) => {
                    // The receipt's own stamp vouches for the copy it verified; a copy that moved or was touched
                    // since is hashed. Applying hashes every archive copy again before releasing anything.
                    let current = target.stat(path)?.map(|stamp| stamp_json(&stamp));
                    let stamp = if current.is_some() && current.as_ref() == Some(&copy["stamp"]) {
                        copy["stamp"].clone()
                    } else {
                        checked_hash(&target, path)?
                            .filter(|(found, _)| found == sha)
                            .ok_or_else(|| {
                                Error::new("checksum_mismatch", "Respaldo raw alterado")
                            })?
                            .1
                    };
                    entry.insert(stamp)
                }
            };
            let mut final_ = json!({"archive_path": path, "sha256": sha, "role": "source"});
            if !stamp.is_null() {
                final_["archive_stamp"] = stamp.clone();
            }
            review.finals.push(final_);
        }
    }
    for editor in &review.editors {
        let renders = format!("{editor}/renders");
        review
            .scopes
            .push(json!({"kind": "discard", "path": renders}));
        for path in editorial::folder_files(&origin, &renders)? {
            // Renders are discarded, not backed up: their stamp is enough to know they are the reviewed files.
            let stamp = origin
                .stat(&path)?
                .map(|stamp| stamp_json(&stamp))
                .ok_or_else(|| {
                    Error::new(
                        "source_changed",
                        format!("Release source is missing: {path}"),
                    )
                })?;
            review
                .entries
                .push(json!({"path": path, "stamp": stamp, "sha256": null,
                "archive_path": null, "category": "intermediate"}));
            review
                .replacements
                .insert(work_root.join(&path).to_string_lossy().into_owned(), None);
        }
        if work_root.join(editor).is_dir() {
            review.retained.push(format!(
                "{editor} (editable, Final Cut y contenido fuera de renders se conservan)"
            ));
        }
    }
    Ok(review)
}

pub(crate) fn inventory(tree: &Root, plan: &Value) -> Result<(BTreeSet<String>, BTreeSet<String>)> {
    let mut found = BTreeSet::new();
    let mut preserved = BTreeSet::new();
    for scope in plan["closure_scopes"].as_array().into_iter().flatten() {
        let path = text(scope, "path");
        if scope["kind"] == "raw" {
            match release::selected_files(tree, path, false) {
                Ok((paths, kept)) => {
                    found.extend(paths);
                    preserved.extend(kept);
                }
                Err(error)
                    if nu9ve_volumes::fs::python_exception(&error) == Some("FileNotFoundError") => {
                }
                Err(error) => return Err(error),
            }
        } else {
            found.extend(editorial::folder_files(tree, path)?);
        }
    }
    for entry in plan["entries"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|entry| entry["category"] == "final")
    {
        let path = text(entry, "path");
        if tree.stat(path)?.is_some() {
            found.insert(path.to_owned());
        }
    }
    Ok((found, preserved))
}

pub fn apply(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    apply_with(home, backend, params, || Guard::acquire(home))
}

fn apply_with(
    home: &Path,
    backend: &dyn Backend,
    params: &Value,
    acquire: impl Fn() -> Result<Guard>,
) -> Result<Value> {
    let catalog = Catalog::open(home)?;
    let mut plan = release::stored_plan(&catalog, params)?;
    let id = text(&plan, "id").to_owned();
    let project = text(&plan, "closure_project_id").to_owned();
    require(
        !project.is_empty(),
        "invalid_plan",
        "No es un plan de cierre",
    )?;
    validate_shape(&plan)?;
    if plan["state"] == "completed" {
        editorial::cleanup(home, &mut plan)?;
        trash_editors(home, backend, &mut plan, &acquire)?;
        plan["closure_settings"] = closure_settings(&catalog, &project)?;
        return Ok(plan);
    }
    require(
        params["confirm_discard"] == true,
        "confirmation_required",
        "Confirma el plan revisado antes de completar",
    )?;
    let progress_catalog = WritableCatalog::open(home)?;
    let mut progress = ActionProgress::closure(
        &progress_catalog,
        Some(&id),
        Action::new("closeout"),
        "revalidating_source",
    )?;
    progress.report()?;
    {
        let _lock = writer_lock(home)?;
        check_decisions(&Catalog::open(home)?, &plan)?;
        WritableCatalog::open(home)?.set(
            &format!("closure-consent:{id}"),
            &json!({"digest": plan["digest"], "confirmed_at": nu9ve_time::now_utc()}),
        )?;
    }
    release::check_source(backend, &plan)?;
    let origin = Root::open(Path::new(text(&plan, "source_root")))?;
    release::validate_remaining(&origin, &plan)?;
    let copies = plan["closure_copies"].clone();
    let decisions = json!({"closure_project_id": plan["closure_project_id"],
        "closure_settings_digest": plan["closure_settings_digest"]});
    let mut copy_finals = || -> Result<()> {
        for copy in copies.as_array().into_iter().flatten() {
            progress.stage = "copying_finals";
            progress.report()?;
            let _lock = writer_lock(home)?;
            check_decisions(&Catalog::open(home)?, &decisions)?;
            let catalog = WritableCatalog::open(home)?;
            crate::transfer::Transfer::new(home, &catalog, backend, &|_, _| Ok(()))
                .apply(copy, text(copy, "digest"))?;
        }
        Ok(())
    };
    let retire = truthy(&plan["clipper_retirements"]);
    if retire {
        copy_finals()?;
        plan = resolve_copied(home, params)?;
        let archive = catalog.volume(text(&plan, "archive_id"))?;
        volumes::check(backend, &archive)?;
        let target = Root::open(Path::new(text(&archive, "root")))?;
        verify_finals(&target, &origin, &plan, false)?;
        editorial::retire(home, backend, &plan)?;
    }
    let guard = if plan["entries"]
        .as_array()
        .is_some_and(|entries| !entries.is_empty())
    {
        Some(acquire()?)
    } else {
        None
    };
    let paths = release::replacements(&plan);
    let inspect = |paths: &[(String, Option<String>)]| match &guard {
        Some(guard) => guard.inspect(paths),
        None => Ok(json!({"blockers": [], "relinks": [], "dependencies": null})),
    };
    let consumers = inspect(&paths)?;
    let blockers = consumers["blockers"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .collect::<Vec<_>>();
    require(
        blockers.is_empty(),
        "dependencies_blocked",
        blockers.join("; "),
    )?;
    if !retire {
        copy_finals()?;
    }
    drop(copy_finals);
    plan = resolve_copied(home, params)?;
    if truthy(&consumers["relinks"])
        || catalog
            .get(&format!("release-relink-intent:{id}"))?
            .as_ref()
            .is_some_and(truthy)
    {
        progress.stage = "relinking";
        progress.report()?;
        let guard = guard
            .as_ref()
            .ok_or_else(|| Error::new("invalid_plan", "Missing Clipper exclusion"))?;
        release::relink_with(home, backend, params, guard)?;
    }
    if truthy(&plan["transcripts"]["files"]) {
        progress.stage = "copying_transcripts";
        progress.report()?;
        let result = transcripts::copy(home, backend, &plan["transcripts"], &id, None)?;
        let _lock = writer_lock(home)?;
        let mut stored = release::stored_plan(&catalog, params)?;
        if stored["transcripts_result"].is_null() {
            stored["transcripts_result"] = result;
            WritableCatalog::open(home)?.set(&format!("release:{id}"), &stored)?;
        }
    }
    drop(progress);
    let mut result = release::apply_reviewed(home, backend, params, inspect, &|_, _| Ok(()), true)?;
    drop(guard);
    editorial::cleanup(home, &mut result)?;
    trash_editors(home, backend, &mut result, &acquire)?;
    result["closure_settings"] = closure_settings(&Catalog::open(home)?, &project)?;
    Ok(result)
}

/// Fills in the hash of each final the plan left to be hashed while copying, from the verified receipt of its copy.
///
/// The source must still carry the stamp it had when the plan was reviewed; its archive copy is hashed again by
/// verify_finals before anything is released.
fn resolve_copied(home: &Path, params: &Value) -> Result<Value> {
    let _lock = writer_lock(home)?;
    let catalog = Catalog::open(home)?;
    let mut plan = release::stored_plan(&catalog, params)?;
    let pending: Vec<usize> = plan["closure_finals"]
        .as_array()
        .into_iter()
        .flatten()
        .enumerate()
        .filter(|(_, final_)| final_["sha256"].is_null())
        .map(|(index, _)| index)
        .collect();
    if pending.is_empty() {
        return Ok(plan);
    }
    let origin = Root::open(Path::new(text(&plan, "source_root")))?;
    let mut receipts = Vec::new();
    for copy in plan["closure_copies"].as_array().into_iter().flatten() {
        receipts.extend(catalog.json_rows(
            "SELECT payload FROM copies WHERE job_id=? AND volume_id=?",
            (text(copy, "id"), text(&plan, "archive_id")),
        )?);
    }
    for index in pending {
        let final_ = &plan["closure_finals"][index];
        require(
            final_["copy_required"] == true && final_["original"]["volume_id"] == plan["work_id"],
            "invalid_plan",
            "Un final sin huella no tiene copia en el plan",
        )?;
        let path = text(&final_["original"], "path").to_owned();
        let sha = receipts
            .iter()
            .find(|receipt| receipt["destination"] == final_["archive_path"])
            .and_then(|receipt| receipt["sha256"].as_str())
            .ok_or_else(|| {
                Error::new(
                    "missing_receipt",
                    format!("Falta el recibo de la copia del final {path}"),
                )
            })?
            .to_owned();
        require(
            origin
                .stat(&path)?
                .is_some_and(|stamp| stamp_json(&stamp) == final_["original_stamp"]),
            "source_changed",
            "Un final cambió mientras se copiaba; revisa un plan nuevo",
        )?;
        plan["closure_finals"][index]["sha256"] = json!(sha);
        for entry in plan["entries"].as_array_mut().into_iter().flatten() {
            if entry["category"] == "final" && entry["path"] == path.as_str() {
                entry["sha256"] = json!(sha);
            }
        }
    }
    WritableCatalog::open(home)?.set(&format!("release:{}", text(&plan, "id")), &plan)?;
    Ok(plan)
}

fn trash_editors(
    home: &Path,
    backend: &dyn Backend,
    plan: &mut Value,
    acquire: &impl Fn() -> Result<Guard>,
) -> Result<()> {
    if !plan["clipper_retirements"]
        .as_array()
        .into_iter()
        .flatten()
        .any(|item| item["trash"].is_object())
    {
        return Ok(());
    }
    #[cfg(target_os = "macos")]
    return editorial::trash_retired_folders(home, backend, plan, &acquire()?);
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (home, backend, acquire);
        Err(Error::new(
            "platform_unavailable",
            "La Papelera editorial requiere macOS",
        ))
    }
}

pub(crate) fn validate_shape(plan: &Value) -> Result<()> {
    require(
        !plan["entries"]
            .as_array()
            .into_iter()
            .flatten()
            .any(|entry| entry["origin"] == "clipper_cache"),
        "plan_changed",
        "Este plan es anterior a la lista de regenerables de Clipper; revisa un plan nuevo",
    )?;
    require(
        plan["closure_inventory_checked"] == true,
        "plan_changed",
        "Revisa un plan nuevo antes de completar el cierre",
    )?;
    let full = plan["closure_finish"] == true;
    let backup_only = plan["closure_backup_only"] == true;
    let scopes = plan["closure_scopes"].as_array();
    let entries = plan["entries"].as_array();
    let finals = plan["closure_finals"].as_array();
    let in_scope = |entry: &Value, kind: &str| {
        scopes.into_iter().flatten().any(|scope| {
            scope["kind"] == kind
                && text(entry, "path").starts_with(&format!("{}/", text(scope, "path")))
        })
    };
    require(
        plan["closure_finish"].is_boolean()
            && plan["preserved"]
                .as_array()
                .is_some_and(|p| full || p.is_empty())
            && plan["closure_group"]
                .as_array()
                .is_some_and(|group| !group.is_empty())
            && plan["closure_copies"].is_array()
            && scopes.is_some_and(|scopes| {
                (full || scopes.is_empty())
                    && scopes.iter().all(|scope| {
                        matches!(scope["kind"].as_str(), Some("raw" | "discard"))
                            && crate::rules::relative(text(scope, "path")).is_ok()
                            && text(scope, "path").starts_with(&format!("{}/", text(plan, "scope")))
                    })
            })
            && entries.is_some_and(|entries| {
                (full || backup_only || !entries.is_empty())
                    && (!backup_only || entries.is_empty())
                    && entries.iter().all(|entry| match text(entry, "category") {
                        "raw" => {
                            full && in_scope(entry, "raw") && entry["archive_path"].is_string()
                        }
                        "intermediate" => {
                            full && in_scope(entry, "discard")
                                && entry["archive_path"].is_null()
                                && entry["origin"].is_null()
                        }
                        "final" => finals.is_some_and(|finals| {
                            finals.iter().any(|final_| {
                                final_["keep_work"] == false
                                    && final_["original"]["volume_id"] == plan["work_id"]
                                    && final_["original"]["path"] == entry["path"]
                                    && final_["original_stamp"] == entry["stamp"]
                                    && final_["archive_path"] == entry["archive_path"]
                                    && final_["sha256"] == entry["sha256"]
                            })
                        }),
                        _ => false,
                    })
            })
            && finals.is_some()
            && (!backup_only
                || !full
                    && finals.is_some_and(|items| {
                        !items.is_empty()
                            && items.iter().all(|item| {
                                item["original"]["volume_id"] != plan["work_id"]
                                    || item["keep_work"] == true
                            })
                    }))
            && (full || !truthy(&plan["clipper_retirements"]))
            && (full || !truthy(&plan["clipper_regenerable"]) && !truthy(&plan["transcripts"])),
        "invalid_plan",
        "El plan no contiene las asociaciones y ámbitos revisados",
    )
}

pub(crate) fn verify_finals(
    target: &Root,
    origin: &Root,
    plan: &Value,
    transcripts_ready: bool,
) -> Result<Vec<Value>> {
    let mut guards = Vec::new();
    let mut verified = BTreeMap::new();
    let raw_entries = plan["entries"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|entry| entry["category"] == "raw");
    let transcript_entries = plan["transcripts"]["entries"]
        .as_array()
        .filter(|_| transcripts_ready)
        .into_iter()
        .flatten();
    for final_ in plan["closure_finals"]
        .as_array()
        .into_iter()
        .flatten()
        .chain(raw_entries)
        .chain(transcript_entries)
    {
        if truthy(&final_["keep_work"]) {
            require(
                origin
                    .stat(text(&final_["original"], "path"))?
                    .is_some_and(|stamp| stamp_json(&stamp) == final_["original_stamp"]),
                "source_changed",
                "Una entrega conservada cambió; revisa un plan nuevo",
            )?;
        }
        let path = final_["archive_path"]
            .as_str()
            .unwrap_or_else(|| text(final_, "target"));
        let sha = text(final_, "sha256");
        let stamp = match verified.entry((path, sha)) {
            std::collections::btree_map::Entry::Occupied(entry) => entry.into_mut(),
            std::collections::btree_map::Entry::Vacant(entry) => {
                let (_, stamp) = checked_hash(target, path)?
                    .filter(|(found, _)| found == sha)
                    .ok_or_else(|| {
                        Error::new(
                            "checksum_mismatch",
                            format!("Final sin respaldo íntegro: {path}"),
                        )
                    })?;
                entry.insert(stamp)
            }
        };
        let mut guard = final_.clone();
        guard["archive_path"] = json!(path);
        guard["stamp"] = stamp.clone();
        guards.push(guard);
    }
    Ok(guards)
}

/// `verify_finals` for a step after the release already hashed them: a backup that keeps the exact stamp its copy or
/// review left (size, mtime, ctime, inode) with the same hash is not read again; anything else is hashed as before.
/// Moving editorial folders to the Trash re-read every final and sat with no progress near 99 % (2026-12-07).
#[cfg(target_os = "macos")]
pub(crate) fn verify_finals_by_stamp(
    catalog: &Catalog,
    target: &Root,
    origin: &Root,
    plan: &Value,
) -> Result<()> {
    let receipts = release::Receipts::load(catalog, text(plan, "archive_id"))?;
    let mut rest = plan.clone();
    let mut unknown = Vec::new();
    for final_ in plan["closure_finals"].as_array().into_iter().flatten() {
        let path = final_["archive_path"].as_str().unwrap_or_default();
        let stamp = target.stat(path)?.map(|stamp| stamp_json(&stamp));
        let unchanged = !path.is_empty()
            && stamp.is_some()
            && (final_["archive_stamp"].is_object()
                && stamp.as_ref() == Some(&final_["archive_stamp"])
                || receipts
                    .known(target, path)?
                    .is_some_and(|(sha, _)| final_["sha256"] == sha.as_str()));
        if !unchanged {
            unknown.push(final_.clone());
            continue;
        }
        if truthy(&final_["keep_work"]) {
            require(
                origin
                    .stat(text(&final_["original"], "path"))?
                    .is_some_and(|stamp| stamp_json(&stamp) == final_["original_stamp"]),
                "source_changed",
                "Una entrega conservada cambió; revisa un plan nuevo",
            )?;
        }
    }
    rest["closure_finals"] = json!(unknown);
    verify_finals(target, origin, &rest, false).map(|_| ())
}

pub(crate) fn watch_finals(target: &Root, guards: &mut [Value]) -> Result<()> {
    for guard in guards {
        let path = text(guard, "archive_path");
        if target
            .stat(path)?
            .is_some_and(|stamp| stamp_json(&stamp) == guard["stamp"])
        {
            continue;
        }
        let (_, stamp) = checked_hash(target, path)?
            .filter(|(sha, _)| guard["sha256"] == *sha)
            .ok_or_else(|| {
                Error::new("checksum_mismatch", "Project backup changed during release")
            })?;
        guard["stamp"] = stamp;
    }
    Ok(())
}

pub(crate) fn save_final_locations(
    reader: &Catalog,
    writer: &WritableCatalog,
    plan: &Value,
    guards: &[Value],
) -> Result<()> {
    let replacements: BTreeMap<_, _> = guards
        .iter()
        .filter(|guard| guard["original"].is_object() && !truthy(&guard["keep_work"]))
        .map(|guard| {
            (
                (
                    text(&guard["original"], "volume_id"),
                    text(&guard["original"], "path"),
                ),
                guard,
            )
        })
        .collect();
    for id in plan["closure_group"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
    {
        let mut config = closure_settings(reader, id)?;
        let mut seen = BTreeSet::new();
        let mut finals = Vec::new();
        for mut item in config["finals"].as_array().cloned().unwrap_or_default() {
            let guard = replacements
                .get(&(text(&item, "volume_id"), text(&item, "path")))
                .copied();
            if let Some(guard) = guard {
                item["volume_id"] = plan["archive_id"].clone();
                item["path"] = guard["archive_path"].clone();
                item["stamp"] = guard["stamp"].clone();
            }
            if seen.insert((
                text(&item, "volume_id").to_owned(),
                text(&item, "path").to_owned(),
            )) {
                finals.push(item);
            }
        }
        config["finals"] = json!(finals);
        config["updated_at"] = json!(nu9ve_time::now_utc());
        writer.set(&format!("project-closure:{id}"), &config)?;
        if plan["closure_finish"] == true {
            let now = nu9ve_time::now_utc();
            writer.set(
                &format!("project-state:{id}"),
                &json!({"state": "finished", "updated_at": now}),
            )?;
            writer.set(
                &format!("project-released:{id}"),
                &json!({
                    "plan_id": plan["id"], "bytes": plan["bytes"], "updated_at": now,
                }),
            )?;
        }
    }
    Ok(())
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use crate::volumes::test_backend::{Setup, setup};
    use std::os::unix::fs::PermissionsExt;

    const PUBLISHED: &str = "002_finales/general/intro/main.mov";
    const UNPUBLISHED: &str = "002_finales/general/intro/preview.mov";

    fn fixture() -> Setup {
        let s = setup();
        for (root, path, bytes) in [
            (&s.work, PUBLISHED, b"published".as_slice()),
            (&s.work, UNPUBLISHED, b"preview".as_slice()),
        ] {
            let file = root.join(path);
            std::fs::create_dir_all(file.parent().unwrap()).unwrap();
            std::fs::write(file, bytes).unwrap();
        }
        let catalog = WritableCatalog::open(&s.home).unwrap();
        catalog
            .db()
            .execute("INSERT INTO projects VALUES('p1','general','intro')", [])
            .unwrap();
        crate::settings::closure_save(&s.home, Some(&s.backend), &json!({
            "project_id": "p1", "required": ["horizontal"], "no_more": true, "published": false,
            "finals": [{"volume_id": "EDICION", "path": PUBLISHED, "role": "horizontal", "published": true},
                       {"volume_id": "EDICION", "path": UNPUBLISHED, "role": "auxiliary", "published": false}],
        })).unwrap();
        let clipper = s.home.join("clipper");
        std::fs::write(&clipper, r#"#!/bin/sh
printf '%s\n' '{"schema":"clipper-library-deps/1","capabilities":["media-release-lock/1"],"offline_projects":[],"projects":[]}'
"#).unwrap();
        std::fs::set_permissions(&clipper, std::fs::Permissions::from_mode(0o700)).unwrap();
        catalog.set("clipper-executable", &json!(clipper)).unwrap();
        s
    }

    fn review(s: &Setup) -> Value {
        let review_id = "11111111-1111-4111-8111-111111111111";
        let plan = crate::action::within(|| {
            plan_with(
                &s.home,
                &s.backend,
                &json!({
                    "project_id": "p1", "archive": "MEDIA", "work": "EDICION", "release_work": false,
                    "review_id": review_id,
                }),
                |catalog, paths| {
                    assert_eq!(paths.len(), 1);
                    let progress = catalog
                        .get(&format!("closure-progress:{review_id}"))?
                        .unwrap();
                    assert_eq!(progress["stage"], "nuun.inspecting_clipper");
                    Ok(json!({"blockers": [], "relinks": [], "dependencies": null}))
                },
            )
        })
        .unwrap();
        let action = Catalog::open(&s.home)
            .unwrap()
            .get(&format!("closure-progress:{review_id}"))
            .unwrap()
            .unwrap();
        assert_eq!(
            (action["action"].as_str(), action["state"].as_str()),
            (Some("closeout"), Some("complete"))
        );
        plan
    }

    fn run(s: &Setup, args: &Value) -> Result<Value> {
        crate::action::within(|| {
            apply_with(&s.home, &s.backend, args, || {
                Guard::acquire_at(&s.home, s.home.join("home"))
            })
        })
    }

    const RAW: &str = "001_proyectos/general_raw/intro/clip.mov";
    const ARCHIVE_RAW: &str = "001_raw/2026/11/clip.mov";
    const RENDER: &str = "001_proyectos/general/intro/renders/cache.mov";
    const CLIPPER: &str = "001_proyectos/general/intro/clipper";

    fn put(root: &Path, rel: &str, data: &[u8]) {
        let path = root.join(rel);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, data).unwrap();
    }

    fn editorial_fixture() -> Setup {
        let s = fixture();
        let transcript_rel = format!("{CLIPPER}/transcripts/clip.srt");
        for (root, rel, body) in [
            (&s.work, RAW, b"raw".as_slice()),
            (&s.archive, ARCHIVE_RAW, b"raw"),
            (&s.archive, PUBLISHED, b"published"),
            (&s.archive, UNPUBLISHED, b"preview"),
            (&s.work, RENDER, b"render"),
            (
                &s.work,
                "001_proyectos/general/intro/renders/Keep.fcpbundle/project.json",
                b"editable",
            ),
            (&s.work, &format!("{CLIPPER}/clipper-project.json"), b"{}"),
            (&s.work, &transcript_rel, b"transcript"),
        ] {
            put(root, rel, body);
        }
        let writer = WritableCatalog::open(&s.home).unwrap();
        let db = writer.db();
        let sha = checked_hash(&Root::open(&s.archive).unwrap(), ARCHIVE_RAW)
            .unwrap()
            .unwrap()
            .0;
        db.execute(
            "INSERT INTO project_aliases VALUES('general','intro','p1')",
            [],
        )
        .unwrap();
        db.execute(
            "INSERT INTO jobs VALUES('j1','digest','{\"files\":[]}', 'completed',NULL,'t','t')",
            [],
        )
        .unwrap();
        let asset = json!({"id":"a1","kind":"file","job_id":"j1","project_id":"p1","profile":"general","paths":["clip.mov"]});
        db.execute(
            "INSERT INTO assets VALUES('a1','j1',?)",
            [asset.to_string()],
        )
        .unwrap();
        db.execute("INSERT INTO work VALUES('a1','ready','id-EDICION','t')", [])
            .unwrap();
        db.execute(
            "INSERT INTO members(job_id,relative_path,sha256) VALUES('j1','clip.mov',?)",
            [&sha],
        )
        .unwrap();
        for (id, dest) in [("id-MEDIA", ARCHIVE_RAW), ("id-EDICION", RAW)] {
            db.execute(
                "INSERT INTO copies VALUES('j1',?,'clip.mov',?,?)",
                (
                    id,
                    &sha,
                    json!({"path":"clip.mov","destination":dest,"sha256":sha}).to_string(),
                ),
            )
            .unwrap();
        }
        let project_root = s.work.join(CLIPPER);
        let digest = "d".repeat(64);
        let cleanup = json!({"schema":"clipper-regenerable-files/1","project_root":project_root,
            "project_state":"active","inventory_complete":true,"digest":digest,"entries":[],
            "categories":[{"id":"logs","default_selected":true,"files":0,"bytes":0}]});
        let (transcript_sha, mut stamp) =
            checked_hash(&Root::open(&s.work).unwrap(), &transcript_rel)
                .unwrap()
                .unwrap();
        stamp["device"] = json!(1);
        let export = json!({"schema":"clipper-transcript-export/1","project_root":project_root,"digest":"a".repeat(64),
            "entries":[{"path":s.work.join(&transcript_rel),"format":"srt","sha256":transcript_sha,"bytes":stamp["size"],
                "stamp":stamp,"source":{"path":s.work.join(RAW),"asset_id":"a1","member_sha256":sha}}]});
        let ack = json!({"schema":"clipper-regenerable-cleanup/1","plan_digest":digest,"categories":["logs"],
            "deleted_files":0,"deleted_bytes":0,"skipped":[]});
        let deps = json!({"schema":"clipper-library-deps/1","capabilities":["media-release-lock/1"],
            "offline_projects":[],"projects":[]});
        let clipper = s.home.join("clipper");
        std::fs::write(&clipper, format!(r#"#!/bin/sh
set -eu
case "$2" in
deps) printf '%s\n' '{deps}' ;;
cleanup-plan) cat <<'JSON'
{cleanup}
JSON
;;
transcripts-export) cat <<'JSON'
{export}
JSON
;;
cleanup)
[ -f '{}/retry-cleanup' ]
[ "$3" = --plan ] && [ -f "$4" ] && [ "$5" = --digest ] && [ "$6" = '{digest}' ] && [ "$7" = --category ] && [ "$8" = logs ]
printf '%s\n' '{ack}' ;;
*) exit 9 ;;
esac
"#, s.home.display())).unwrap();
        s
    }

    fn full_review(s: &Setup) -> Value {
        plan_with(
            &s.home,
            &s.backend,
            &json!({"project_id":"p1","archive":"MEDIA","work":"EDICION"}),
            |_, _| Ok(json!({"blockers":[],"relinks":[],"dependencies":null})),
        )
        .unwrap()
    }

    #[test]
    fn editorial_closeout_rechecks_scopes_and_transcripts_then_retries_clipper_cleanup() {
        let s = editorial_fixture();
        let plan = full_review(&s);
        assert_eq!(plan["closure_finish"], true);
        assert_eq!(plan["entries"].as_array().unwrap().len(), 3);
        assert_eq!(plan["transcripts"]["files"], 1);
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        let arrival = "001_proyectos/general/intro/renders/new.mov";
        put(&s.work, arrival, b"new");
        assert_eq!(run(&s, &args).unwrap_err().code, "source_changed");
        std::fs::remove_file(s.work.join(arrival)).unwrap();
        assert!(s.work.join(RAW).exists() && s.work.join(RENDER).exists());
        let first = run(&s, &args).unwrap();
        assert_eq!(first["state"], "completed");
        assert_eq!(first["transcripts_result"]["copied"], 1);
        let clipper = s.work.join(CLIPPER);
        let clipper = clipper.to_str().unwrap();
        assert!(first["clipper_cleaned"][clipper]["error"].is_string());
        assert!(
            !s.work.join(RAW).exists()
                && !s.work.join(RENDER).exists()
                && !s.work.join(PUBLISHED).exists()
        );
        assert!(s.work.join(UNPUBLISHED).exists());
        assert!(
            s.work
                .join("001_proyectos/general/intro/renders/Keep.fcpbundle/project.json")
                .exists()
        );
        assert!(
            s.work
                .join(format!("{CLIPPER}/transcripts/clip.srt"))
                .exists()
        );
        assert_eq!(
            std::fs::read(
                s.archive
                    .join("004_datos/clipper/transcripts/2026/11/clip/clip.srt")
            )
            .unwrap(),
            b"transcript"
        );
        let catalog = Catalog::open(&s.home).unwrap();
        assert_eq!(
            catalog.get("project-state:p1").unwrap().unwrap()["state"],
            "finished"
        );
        put(&s.home, "retry-cleanup", b"");
        let retried = run(&s, &args).unwrap();
        assert!(retried["clipper_cleaned"][clipper]["error"].is_null());
        assert_eq!(retried["clipper_cleaned"][clipper]["skipped_count"], 0);
    }

    #[test]
    fn editorial_closeout_stops_for_changed_transcript_or_archive_before_any_release() {
        let s = editorial_fixture();
        let plan = full_review(&s);
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        put(
            &s.work,
            &format!("{CLIPPER}/transcripts/clip.srt"),
            b"changed",
        );
        assert_eq!(run(&s, &args).unwrap_err().code, "source_changed");
        assert!(
            s.work.join(RAW).exists()
                && s.work.join(RENDER).exists()
                && s.work.join(PUBLISHED).exists()
        );
        let s = editorial_fixture();
        let plan = full_review(&s);
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        put(&s.archive, ARCHIVE_RAW, b"bad");
        assert_eq!(run(&s, &args).unwrap_err().code, "checksum_mismatch");
        assert!(
            s.work.join(RAW).exists()
                && s.work.join(RENDER).exists()
                && s.work.join(PUBLISHED).exists()
        );
    }

    #[test]
    fn editorial_closeout_finishes_linked_projects_and_reports_an_empty_repeat_review() {
        let s = editorial_fixture();
        std::fs::remove_dir_all(s.work.join(CLIPPER)).unwrap();
        let writer = WritableCatalog::open(&s.home).unwrap();
        writer
            .db()
            .execute("INSERT INTO projects VALUES('p2','general','linked')", [])
            .unwrap();
        crate::settings::closure_link(&s.home, &json!({"project_id":"p1","other_id":"p2"}))
            .unwrap();
        let render = "001_proyectos/general/linked/renders/linked.mov";
        put(&s.work, render, b"linked render");
        let plan = full_review(&s);
        assert_eq!(plan["closure_group"], json!(["p1", "p2"]));
        assert!(
            plan["entries"]
                .as_array()
                .unwrap()
                .iter()
                .any(|entry| entry["path"] == render)
        );
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        assert_eq!(run(&s, &args).unwrap()["state"], "completed");
        assert!(!s.work.join(render).exists());
        assert_eq!(
            writer.get("project-state:p2").unwrap().unwrap()["state"],
            "finished"
        );
        let repeat = full_review(&s);
        assert_eq!(repeat["already_complete"], true);
        assert_eq!(repeat["entries"], json!([]));
        let args = json!({"plan_id":repeat["id"],"digest":repeat["digest"],"confirm_discard":true});
        let result = apply_with(&s.home, &s.backend, &args, || {
            panic!("no Clipper lock needed")
        })
        .unwrap();
        assert_eq!(result["state"], "completed");
    }

    #[test]
    fn backup_only_verifies_unpublished_deliveries_and_leaves_the_project_open() {
        let s = fixture();
        let plan = plan(
            &s.home,
            &s.backend,
            &json!({"project_id":"p1","archive":"MEDIA",
            "work":"EDICION","release_work":false,"backup_only":true}),
        )
        .unwrap();
        assert_eq!(plan["entries"], json!([]));
        assert_eq!(plan["closure_copies"].as_array().unwrap().len(), 2);
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        let done = apply_with(&s.home, &s.backend, &args, || {
            panic!("backup-only does not need release exclusion")
        })
        .unwrap();
        assert_eq!(done["state"], "completed");
        for final_ in done["closure_finals"].as_array().unwrap() {
            let original = s.work.join(text(&final_["original"], "path"));
            let copy = s.archive.join(text(final_, "archive_path"));
            assert_eq!(
                std::fs::read(original).unwrap(),
                std::fs::read(copy).unwrap()
            );
        }
        assert!(
            Catalog::open(&s.home)
                .unwrap()
                .get("project-released:p1")
                .unwrap()
                .is_none()
        );
    }

    #[test]
    fn verified_editor_snapshot_precedes_the_public_retirement() {
        exercise_retirement(false);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn retired_work_folder_moves_to_trash_only_after_closeout() {
        exercise_retirement(true);
    }

    fn exercise_retirement(trash: bool) {
        let s = editorial_fixture();
        let root = s.work.join(CLIPPER);
        let operation = "11111111-2222-4333-8444-555555555555";
        let digest = "b".repeat(64);
        let backup = s.archive.join(format!(
            "004_datos/clipper/proyectos/{operation}/clipper-project.json"
        ));
        let document = json!({"schema":"clipper-project-retirement/1","action":"retire_editor_only",
            "project_root":root,"manifest_sha256":nu9ve_json::sha256_hex(b"{}"),"operation_id":operation,"digest":digest});
        let mut receipt = document.clone();
        receipt["status"] = json!("retired");
        let retire = format!(
            r#"retire-plan) cat <<'JSON'
{document}
JSON
;;
retire)
[ -f '{backup}' ] && [ -f '{pending}' ] && [ -f '{raw}' ]
mv '{active}' '{retired}'
printf '%s\n' '{receipt}' ;;
"#,
            backup = backup.display(),
            pending = s.work.join(UNPUBLISHED).display(),
            raw = s.work.join(RAW).display(),
            active = root.join("clipper-project.json").display(),
            retired = root.join("clipper-retired-project.json").display()
        );
        patch_clipper(&s, "*) exit 9 ;;", &format!("{retire}*) exit 9 ;;"));
        let params = json!({"project_id":"p1","archive":"MEDIA","work":"EDICION",
            "retire_clipper":true,"trash_editor":trash});
        if trash {
            assert_eq!(
                plan(&s.home, &s.backend, &params).unwrap_err().code,
                "editor_folder_protected"
            );
            std::fs::remove_dir_all(
                s.work
                    .join("001_proyectos/general/intro/renders/Keep.fcpbundle"),
            )
            .unwrap();
            put(&s.home, "retry-cleanup", b"");
        }
        let plan = plan(&s.home, &s.backend, &params).unwrap();
        assert_eq!(plan["clipper_retirements"].as_array().unwrap().len(), 1);
        assert!(!backup.exists());
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        let result = run(&s, &args).unwrap();
        assert_eq!(result["state"], "completed");
        assert_eq!(std::fs::read(backup).unwrap(), b"{}");
        if trash {
            let retired = &result["clipper_trashed"][0];
            assert!(!root.parent().unwrap().exists());
            assert!(
                s.work
                    .join(text(retired, "path"))
                    .join("clipper/clipper-retired-project.json")
                    .is_file()
            );
        } else {
            assert!(root.join("clipper-retired-project.json").is_file());
        }
        assert!(s.work.join(UNPUBLISHED).is_file());
        assert!(!s.work.join(RAW).exists());
        assert!(!s.work.join(RENDER).exists());
        assert_eq!(run(&s, &args).unwrap()["state"], "completed");
    }

    #[test]
    fn published_closeout_copies_verifies_and_reassigns_only_the_reviewed_final() {
        let s = fixture();
        let plan = review(&s);
        assert_eq!(plan["closure_copies"].as_array().unwrap().len(), 1);
        let path = text(&plan["entries"][0], "archive_path");
        let mut args = json!({"plan_id": plan["id"], "digest": plan["digest"]});
        assert_eq!(run(&s, &args).unwrap_err().code, "confirmation_required");
        args["confirm_discard"] = json!(true);
        let done = run(&s, &args).unwrap();
        assert_eq!(done["state"], "completed");
        assert_eq!(
            done["closure_settings"]["finals"][0]["volume_id"],
            plan["archive_id"]
        );
        assert_eq!(done["closure_settings"]["finals"][0]["path"], path);
        assert_eq!(done["closure_settings"]["finals"][1]["path"], UNPUBLISHED);
        assert_eq!(std::fs::read(s.archive.join(path)).unwrap(), b"published");
        assert!(!s.work.join(PUBLISHED).exists());
        assert!(s.work.join(UNPUBLISHED).exists());
        assert_eq!(run(&s, &args).unwrap(), done);
        let catalog = Catalog::open(&s.home).unwrap();
        assert!(catalog.get("project-released:p1").unwrap().is_none());
        let action = catalog
            .get(&format!("closure-progress:{}", text(&plan, "id")))
            .unwrap()
            .unwrap();
        assert_eq!(
            (action["action"].as_str(), action["state"].as_str()),
            (Some("closeout"), Some("complete"))
        );
    }

    fn unreadable(path: &Path, locked: bool) {
        let mode = if locked { 0o000 } else { 0o644 };
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).unwrap();
    }

    #[test]
    fn planning_reads_no_final_and_applying_takes_its_hash_from_the_copy() {
        let s = fixture();
        // A final without a receipt is only statted while planning: its hash stays open until it is copied.
        let plan = review(&s);
        assert_eq!(plan["closure_copies"].as_array().unwrap().len(), 1);
        assert!(plan["entries"][0]["sha256"].is_null());
        let published = plan["closure_finals"]
            .as_array()
            .unwrap()
            .iter()
            .find(|f| f["original"]["path"] == PUBLISHED)
            .unwrap();
        assert!(published["sha256"].is_null());
        let args =
            json!({"plan_id": plan["id"], "digest": plan["digest"], "confirm_discard": true});
        let done = run(&s, &args).unwrap();
        assert_eq!(done["state"], "completed");
        assert!(!s.work.join(PUBLISHED).exists());
        let sha = checked_hash(
            &Root::open(&s.archive).unwrap(),
            text(&plan["entries"][0], "archive_path"),
        )
        .unwrap()
        .unwrap()
        .0;
        let stored = Catalog::open(&s.home)
            .unwrap()
            .get(&format!("release:{}", text(&plan, "id")))
            .unwrap()
            .unwrap();
        assert_eq!(stored["entries"][0]["sha256"], sha);
        assert_eq!(stored["digest"], plan["digest"]);
    }

    #[test]
    fn a_final_changed_after_planning_is_never_released() {
        let s = fixture();
        let plan = review(&s);
        assert!(plan["entries"][0]["sha256"].is_null());
        std::fs::write(s.work.join(PUBLISHED), b"edited after the review").unwrap();
        let args =
            json!({"plan_id": plan["id"], "digest": plan["digest"], "confirm_discard": true});
        assert!(run(&s, &args).is_err());
        assert_eq!(
            std::fs::read(s.work.join(PUBLISHED)).unwrap(),
            b"edited after the review"
        );
    }

    #[test]
    fn editorial_planning_trusts_stamped_receipts_and_renders_by_stamp() {
        let s = editorial_fixture();
        let writer = WritableCatalog::open(&s.home).unwrap();
        let sha = checked_hash(&Root::open(&s.archive).unwrap(), ARCHIVE_RAW)
            .unwrap()
            .unwrap()
            .0;
        // Neither raw copy nor the render can be read while planning (locked before their stamps are taken: a
        // permission change moves ctime, which is part of the stamp).
        for path in [
            s.work.join(RAW),
            s.archive.join(ARCHIVE_RAW),
            s.work.join(RENDER),
        ] {
            unreadable(&path, true);
        }
        for (id, root, dest) in [
            ("id-MEDIA", &s.archive, ARCHIVE_RAW),
            ("id-EDICION", &s.work, RAW),
        ] {
            let stamp = stamp_json(&Root::open(root).unwrap().stat(dest).unwrap().unwrap());
            writer
                .db()
                .execute(
                    "UPDATE copies SET payload=? WHERE job_id='j1' AND volume_id=?",
                    (
                        json!({"path":"clip.mov","destination":dest,"sha256":sha,"stamp":stamp})
                            .to_string(),
                        id,
                    ),
                )
                .unwrap();
        }
        let plan = full_review(&s);
        unreadable(&s.archive.join(ARCHIVE_RAW), false);
        let render = plan["entries"]
            .as_array()
            .unwrap()
            .iter()
            .find(|entry| entry["path"] == RENDER)
            .unwrap();
        assert!(render["sha256"].is_null());
        // Applying hashes the archive copy, never the sources it releases.
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        let done = run(&s, &args).unwrap();
        assert_eq!(done["state"], "completed");
        assert!(!s.work.join(RAW).exists());
        assert!(!s.work.join(RENDER).exists());
    }

    #[test]
    fn a_receipt_whose_copy_was_touched_is_hashed_again() {
        let s = editorial_fixture();
        let (sha, stamp) = checked_hash(&Root::open(&s.archive).unwrap(), ARCHIVE_RAW)
            .unwrap()
            .unwrap();
        WritableCatalog::open(&s.home)
            .unwrap()
            .db()
            .execute(
                "UPDATE copies SET payload=? WHERE job_id='j1' AND volume_id='id-MEDIA'",
                [
                    json!({"path":"clip.mov","destination":ARCHIVE_RAW,"sha256":sha,"stamp":stamp})
                        .to_string(),
                ],
            )
            .unwrap();
        std::fs::write(s.archive.join(ARCHIVE_RAW), b"rot").unwrap();
        let error = plan_with(
            &s.home,
            &s.backend,
            &json!({"project_id":"p1","archive":"MEDIA","work":"EDICION"}),
            |_, _| Ok(json!({"blockers":[],"relinks":[],"dependencies":null})),
        )
        .unwrap_err();
        // The stale receipt is not trusted: the copy is hashed, does not match, and nothing is released.
        assert_eq!(error.code, "not_covered");
        assert!(s.work.join(RAW).exists());
    }

    #[test]
    #[ignore = "needs tests/fixtures/engine-golden (frozen in git since F5 g)"]
    fn published_closeout_matches_python() {
        let s = fixture();
        let path = s.archive.join(PUBLISHED);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, b"published").unwrap();
        let plan = review(&s);
        let args =
            json!({"plan_id": plan["id"], "digest": plan["digest"], "confirm_discard": true});
        let result = run(&s, &args).unwrap();
        matches_python(&s, "closeout", [(plan, "plan"), (result, "applied")]);
    }

    #[test]
    #[ignore = "needs tests/fixtures/engine-golden (frozen in git since F5 g)"]
    fn editorial_closeout_matches_python() {
        let s = editorial_fixture();
        std::fs::remove_dir_all(s.work.join(CLIPPER)).unwrap();
        let plan = full_review(&s);
        let id = text(&plan, "id");
        let args = json!({"plan_id": id, "digest": plan["digest"], "confirm_discard": true});
        let result = run(&s, &args).unwrap();
        let catalog = Catalog::open(&s.home).unwrap();
        let mut released = catalog.get("project-released:p1").unwrap().unwrap();
        released["plan_id"] = json!("<ID>");
        let work = catalog
            .db()
            .unwrap()
            .query_row("SELECT state FROM work WHERE asset_id='a1'", [], |row| {
                row.get::<_, String>(0)
            })
            .unwrap();
        let terminal = json!({"state": catalog.get("project-state:p1").unwrap(), "release": released, "work": work});
        matches_python(
            &s,
            "editorial_closeout",
            [(plan, "plan"), (result, "applied"), (terminal, "terminal")],
        );
    }

    fn matches_python<'a>(
        s: &Setup,
        case: &str,
        values: impl IntoIterator<Item = (Value, &'a str)>,
    ) {
        let path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../tests/fixtures/engine-golden/recipe.json");
        let golden: Value = serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap();
        fn visit(value: &mut Value) {
            match value {
                Value::Object(fields) => {
                    for key in [
                        "created_at",
                        "updated_at",
                        "closure_settings_digest",
                        "digest",
                        "metadata_backup",
                    ] {
                        fields.remove(key);
                    }
                    for (key, v) in fields {
                        if ["inode", "ctime_ns", "mtime_ns", "root_inode", "device"]
                            .contains(&key.as_str())
                        {
                            *v = json!(format!("<{}>", key.to_uppercase()));
                        } else {
                            visit(v);
                        }
                    }
                }
                Value::Array(items) => items.iter_mut().for_each(visit),
                _ => {}
            }
        }
        for (mut value, key) in values {
            value.as_object_mut().unwrap().remove("id");
            visit(&mut value);
            let root = s.archive.parent().unwrap().to_string_lossy();
            let normalized: Value = serde_json::from_str(
                &value
                    .to_string()
                    .replace(root.as_ref(), "<ROOT>")
                    .replace("id-MEDIA", "MEDIA")
                    .replace("id-EDICION", "EDICION"),
            )
            .unwrap();
            // Since fafe0b7 (2026-12-06) the plan checks renders it will discard by stamp and no longer hashes
            // them; Python hashed every entry.
            fn unhashed(value: &mut Value) {
                match value {
                    Value::Object(fields) => {
                        if fields.get("category") == Some(&json!("intermediate")) {
                            fields.insert("sha256".into(), Value::Null);
                        }
                        fields.values_mut().for_each(unhashed);
                    }
                    Value::Array(items) => items.iter_mut().for_each(unhashed),
                    _ => {}
                }
            }
            let mut expected = golden[case][key].clone();
            unhashed(&mut expected);
            assert_eq!(normalized, expected, "{case}: {key}");
        }
    }

    #[test]
    fn published_closeout_recovers_interruption_after_unlink() {
        let s = fixture();
        let path = s.archive.join(PUBLISHED);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, b"published").unwrap();
        let plan = review(&s);
        let id = text(&plan, "id");
        let args = json!({"plan_id": id, "digest": plan["digest"], "confirm_discard": true});
        let writer = WritableCatalog::open(&s.home).unwrap();
        writer
            .set(
                &format!("closure-consent:{id}"),
                &json!({"digest": plan["digest"]}),
            )
            .unwrap();
        let interrupted = release::apply_reviewed(
            &s.home,
            &s.backend,
            &args,
            |_| Ok(json!({"blockers": [], "relinks": []})),
            &|stage, _| {
                require(
                    stage != "after_unlink",
                    "fixture_interrupted",
                    "Interrupted after unlink",
                )
            },
            true,
        )
        .unwrap_err();
        assert_eq!(interrupted.code, "fixture_interrupted");
        assert!(!s.work.join(PUBLISHED).exists());
        assert_eq!(
            writer.get(&format!("release:{id}")).unwrap().unwrap()["cleaned"][PUBLISHED],
            "intent"
        );
        let done = run(&s, &args).unwrap();
        assert_eq!(done["state"], "completed");
        assert_eq!(
            done["closure_settings"]["finals"][0]["volume_id"],
            plan["archive_id"]
        );
        assert_eq!(done["cleaned"][PUBLISHED], "done");
        assert!(s.work.join(UNPUBLISHED).exists());
    }

    /// 7 dic: five closeouts released their files and then failed to record the closeout («database is locked»).
    /// Resuming the same reviewed plan, as the app's «Reanudar» and «Poner al día» do, finishes it with the
    /// published final already gone from the work disk.
    #[test]
    fn a_closeout_that_failed_after_releasing_everything_resumes_to_completed() {
        let s = fixture();
        let path = s.archive.join(PUBLISHED);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, b"published").unwrap();
        let plan = review(&s);
        let id = text(&plan, "id");
        let args = json!({"plan_id": id, "digest": plan["digest"], "confirm_discard": true});
        let writer = WritableCatalog::open(&s.home).unwrap();
        writer
            .set(
                &format!("closure-consent:{id}"),
                &json!({"digest": plan["digest"]}),
            )
            .unwrap();
        let interrupted = release::apply_reviewed(
            &s.home,
            &s.backend,
            &args,
            |_| Ok(json!({"blockers": [], "relinks": []})),
            &|stage, _| {
                require(
                    stage != "before_complete",
                    "fixture_interrupted",
                    "Interrupted before recording",
                )
            },
            true,
        )
        .unwrap_err();
        assert_eq!(interrupted.code, "fixture_interrupted");
        let stuck = writer.get(&format!("release:{id}")).unwrap().unwrap();
        assert_eq!(stuck["state"], "applying");
        assert_eq!(stuck["cleaned"][PUBLISHED], "done");
        assert!(!s.work.join(PUBLISHED).exists());
        let done = run(&s, &args).unwrap();
        assert_eq!(done["state"], "completed");
        assert_eq!(done["cleaned"][PUBLISHED], "done");
        assert_eq!(
            done["closure_settings"]["finals"][0]["volume_id"],
            plan["archive_id"]
        );
        assert!(s.work.join(UNPUBLISHED).exists());
        assert_eq!(std::fs::read(&path).unwrap(), b"published");
    }

    #[test]
    fn published_closeout_stops_for_corruption_and_changed_decisions() {
        let s = fixture();
        let path = s.archive.join(PUBLISHED);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, b"published").unwrap();
        let plan = review(&s);
        assert!(plan["closure_copies"].as_array().unwrap().is_empty());
        let args =
            json!({"plan_id": plan["id"], "digest": plan["digest"], "confirm_discard": true});
        std::fs::write(&path, b"corrupted").unwrap();
        assert_eq!(run(&s, &args).unwrap_err().code, "checksum_mismatch");
        assert!(s.work.join(PUBLISHED).exists());
        let reader = Catalog::open(&s.home).unwrap();
        let mut settings = closure_settings(&reader, "p1").unwrap();
        settings["no_more"] = json!(false);
        WritableCatalog::open(&s.home)
            .unwrap()
            .set("project-closure:p1", &settings)
            .unwrap();
        assert_eq!(run(&s, &args).unwrap_err().code, "plan_changed");
        assert!(s.work.join(PUBLISHED).exists());
    }

    /// Edits the fake Clipper of `editorial_fixture` in place (it is a shell script in the state folder).
    fn patch_clipper(s: &Setup, from: &str, to: &str) {
        let path = s.home.join("clipper");
        let script = std::fs::read_to_string(&path).unwrap();
        assert!(script.contains(from), "fake Clipper has no {from:?}");
        std::fs::write(path, script.replacen(from, to, 1)).unwrap();
    }

    /// Makes one fake Clipper subcommand fail, as an offline or unknown Clipper would.
    fn fail_clipper(s: &Setup, command: &str) {
        patch_clipper(
            s,
            "set -eu\n",
            &format!("set -eu\n[ \"$2\" != {command} ] || exit 3\n"),
        );
    }

    /// Records every fake Clipper subcommand in `<state>/calls`.
    fn log_clipper(s: &Setup) {
        let log = s.home.join("calls");
        patch_clipper(
            s,
            "set -eu\n",
            &format!("set -eu\nprintf '%s\\n' \"$2\" >> '{}'\n", log.display()),
        );
    }

    fn clipper_calls(s: &Setup) -> Vec<String> {
        std::fs::read_to_string(s.home.join("calls"))
            .unwrap_or_default()
            .lines()
            .map(str::to_owned)
            .collect()
    }

    fn editorial_work_kept(s: &Setup) {
        assert!(s.work.join(RAW).exists(), "raw kept");
        assert!(s.work.join(RENDER).exists(), "intermediate kept");
        assert!(s.work.join(PUBLISHED).exists(), "published final kept");
        assert!(s.work.join(UNPUBLISHED).exists(), "unpublished final kept");
        assert!(
            s.work
                .join("001_proyectos/general/intro/renders/Keep.fcpbundle/project.json")
                .exists()
        );
        assert_eq!(std::fs::read(s.archive.join(ARCHIVE_RAW)).unwrap(), b"raw");
    }

    #[test]
    fn closeout_keeps_all_work_when_clipper_dependencies_are_unknown_or_a_volume_is_offline() {
        // test_unknown_dependencies_and_offline_volumes_retain_work
        let mut s = editorial_fixture();
        std::fs::remove_dir_all(s.work.join(CLIPPER)).unwrap();
        let plan = full_review(&s);
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        fail_clipper(&s, "deps");
        let error = run(&s, &args).unwrap_err();
        assert_eq!(error.code, "clipper_failed", "{}", error.message);
        editorial_work_kept(&s);
        patch_clipper(&s, "[ \"$2\" != deps ] || exit 3\n", "");
        s.backend
            .offline
            .insert(crate::volumes::normalize(&s.archive));
        assert_eq!(run(&s, &args).unwrap_err().code, "volume_offline");
        editorial_work_kept(&s);
        assert!(
            Catalog::open(&s.home)
                .unwrap()
                .get("project-released:p1")
                .unwrap()
                .is_none()
        );
    }

    #[test]
    fn closeout_corruption_of_a_backup_during_release_blocks_every_discard() {
        // test_corruption_during_release_blocks_intermediate_discard
        let s = editorial_fixture();
        std::fs::remove_dir_all(s.work.join(CLIPPER)).unwrap();
        let plan = full_review(&s);
        let id = text(&plan, "id");
        let args = json!({"plan_id": id, "digest": plan["digest"], "confirm_discard": true});
        WritableCatalog::open(&s.home)
            .unwrap()
            .set(
                &format!("closure-consent:{id}"),
                &json!({"digest": plan["digest"]}),
            )
            .unwrap();
        let fired = std::cell::Cell::new(false);
        let archived_final = s.archive.join(PUBLISHED);
        let error = release::apply_reviewed(
            &s.home,
            &s.backend,
            &args,
            |_| Ok(json!({"blockers": [], "relinks": []})),
            &|stage, _| {
                if stage == "before_unlink" && !fired.replace(true) {
                    // Same size, different bytes: only a fresh hash can tell.
                    std::fs::write(&archived_final, b"xxxxxxxxx").unwrap();
                }
                Ok(())
            },
            true,
        )
        .unwrap_err();
        assert!(fired.get(), "the release reached its first unlink");
        assert_eq!(error.code, "checksum_mismatch", "{}", error.message);
        editorial_work_kept(&s);
        let stored = Catalog::open(&s.home)
            .unwrap()
            .get(&format!("release:{id}"))
            .unwrap()
            .unwrap();
        assert_eq!(stored["cleaned"], json!({}), "nothing journaled as deleted");
    }

    #[test]
    fn closeout_stops_when_an_unpublished_work_copy_changed_after_review() {
        // test_changed_unpublished_work_copy_blocks_other_removals
        let s = editorial_fixture();
        let plan = full_review(&s);
        assert!(
            plan["closure_finals"]
                .as_array()
                .unwrap()
                .iter()
                .any(|f| f["keep_work"] == true && f["original"]["path"] == UNPUBLISHED)
        );
        assert!(plan["closure_copies"].as_array().unwrap().is_empty());
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        std::fs::write(s.work.join(UNPUBLISHED), b"new version").unwrap();
        let error = run(&s, &args).unwrap_err();
        assert_eq!(error.code, "source_changed");
        assert!(
            error.message.contains("conservada cambió"),
            "{}",
            error.message
        );
        editorial_work_kept(&s);
        assert_eq!(
            std::fs::read(s.work.join(UNPUBLISHED)).unwrap(),
            b"new version"
        );
    }

    #[test]
    fn closeout_link_change_after_review_invalidates_the_plan() {
        // test_link_change_after_review_invalidates_the_plan
        let s = editorial_fixture();
        std::fs::remove_dir_all(s.work.join(CLIPPER)).unwrap();
        WritableCatalog::open(&s.home)
            .unwrap()
            .db()
            .execute("INSERT INTO projects VALUES('p2','general','linked')", [])
            .unwrap();
        crate::settings::closure_link(&s.home, &json!({"project_id":"p1","other_id":"p2"}))
            .unwrap();
        let render = "001_proyectos/general/linked/renders/linked.mov";
        put(&s.work, render, b"linked render");
        let plan = full_review(&s);
        assert_eq!(plan["closure_group"], json!(["p1", "p2"]));
        crate::settings::closure_link(
            &s.home,
            &json!({"project_id":"p1","other_id":"p2","linked":false}),
        )
        .unwrap();
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        assert_eq!(run(&s, &args).unwrap_err().code, "plan_changed");
        assert!(s.work.join(render).exists());
        editorial_work_kept(&s);
    }

    #[test]
    fn closeout_discards_clipper_regenerables_only_with_a_complete_matching_answer() {
        // test_clipper_regenerables_need_a_complete_matching_answer
        type Break = fn(&Setup);
        let cases: [(&str, Break); 5] = [
            ("not preselected", |s| {
                patch_clipper(
                    s,
                    r#""default_selected":true"#,
                    r#""default_selected":false"#,
                )
            }),
            ("incomplete", |s| {
                patch_clipper(
                    s,
                    r#""inventory_complete":true"#,
                    r#""inventory_complete":false"#,
                )
            }),
            ("other folder", |s| {
                // The cleanup-plan answer is the script's first document with a project_root.
                patch_clipper(s, r#""project_root":""#, r#""project_root":"/elsewhere"#)
            }),
            ("bad schema", |s| {
                patch_clipper(
                    s,
                    "clipper-regenerable-files/1",
                    "clipper-regenerable-files/2",
                )
            }),
            ("unknown Clipper", |s| fail_clipper(s, "cleanup-plan")),
        ];
        let cache = format!("{CLIPPER}/cache/stalker/abc.wav");
        for (name, break_answer) in cases {
            let s = editorial_fixture();
            put(&s.work, &cache, b"extracted audio");
            break_answer(&s);
            log_clipper(&s);
            let plan = full_review(&s);
            assert_eq!(plan["clipper_regenerable"], json!([]), "{name}");
            assert!(
                plan["retained_editors"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .filter_map(Value::as_str)
                    .any(|note| note.starts_with(&format!("{CLIPPER}:"))),
                "{name}: {}",
                plan["retained_editors"]
            );
            let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
            let done = run(&s, &args).unwrap();
            assert_eq!(done["state"], "completed", "{name}");
            assert_eq!(done["clipper_cleaned"], json!({}), "{name}");
            assert!(
                !clipper_calls(&s).iter().any(|call| call == "cleanup"),
                "{name}: Clipper was never asked to delete"
            );
            for kept in [
                cache.clone(),
                format!("{CLIPPER}/clipper-project.json"),
                format!("{CLIPPER}/transcripts/clip.srt"),
            ] {
                assert!(s.work.join(&kept).exists(), "{name}: {kept}");
            }
        }
    }

    #[test]
    fn closeout_after_raws_were_already_released_discards_the_rest_without_error() {
        // test_already_released_raws_do_not_block_remaining_intermediates
        let s = editorial_fixture();
        std::fs::remove_dir_all(s.work.join(CLIPPER)).unwrap();
        let raw = release::plan_release(
            &s.home,
            &s.backend,
            &json!({"archive":"MEDIA","work":"EDICION","path":"001_proyectos/general_raw/intro","project":"intro"}),
        )
        .unwrap();
        let raw_args = json!({"plan_id": raw["id"], "digest": raw["digest"]});
        let released = release::apply_reviewed(
            &s.home,
            &s.backend,
            &raw_args,
            |_| Ok(json!({"blockers": [], "relinks": []})),
            &|_, _| Ok(()),
            false,
        )
        .unwrap();
        assert_eq!(released["state"], "completed");
        assert!(!s.work.join(RAW).exists());
        let plan = full_review(&s);
        assert!(
            plan["entries"]
                .as_array()
                .unwrap()
                .iter()
                .all(|entry| entry["category"] != "raw")
        );
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        assert_eq!(run(&s, &args).unwrap()["state"], "completed");
        assert!(!s.work.join(RENDER).exists());
        assert!(s.work.join(UNPUBLISHED).exists());
        assert!(
            s.work
                .join("001_proyectos/general/intro/renders/Keep.fcpbundle/project.json")
                .exists()
        );
        assert_eq!(std::fs::read(s.archive.join(ARCHIVE_RAW)).unwrap(), b"raw");
        assert_eq!(
            std::fs::read(s.archive.join(PUBLISHED)).unwrap(),
            b"published"
        );
    }

    #[test]
    fn closeout_without_release_keeps_stamped_backups_and_stops_when_one_changes() {
        // test_apply_without_release_watches_reviewed_stamps_instead_of_rehashing, observable outcome only:
        // Rust's verify_finals hashes every backup again on apply (slower, not less safe).
        let s = editorial_fixture();
        std::fs::remove_dir_all(s.work.join(CLIPPER)).unwrap();
        let first = full_review(&s);
        let args = json!({"plan_id":first["id"],"digest":first["digest"],"confirm_discard":true});
        assert_eq!(run(&s, &args).unwrap()["state"], "completed");
        let plan = full_review(&s);
        assert_eq!(
            (&plan["entries"], &plan["closure_copies"]),
            (&json!([]), &json!([]))
        );
        assert!(
            plan["closure_finals"]
                .as_array()
                .unwrap()
                .iter()
                .all(|f| f["archive_stamp"].is_object()),
            "the review stamped every backup copy"
        );
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        assert_eq!(run(&s, &args).unwrap()["state"], "completed");
        assert!(s.work.join(UNPUBLISHED).exists());
        let plan = full_review(&s);
        let args = json!({"plan_id":plan["id"],"digest":plan["digest"],"confirm_discard":true});
        std::fs::write(s.archive.join(PUBLISHED), b"tampered!").unwrap();
        let error = run(&s, &args).unwrap_err();
        assert_eq!(error.code, "checksum_mismatch");
        assert!(error.message.contains("íntegro"), "{}", error.message);
        assert!(s.work.join(UNPUBLISHED).exists());
        assert_eq!(
            std::fs::read(s.archive.join(UNPUBLISHED)).unwrap(),
            b"preview"
        );
    }
}
