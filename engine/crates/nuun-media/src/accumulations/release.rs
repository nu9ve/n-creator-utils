//! Acumulados, fase 2 (docs/features/storage-map.md#acumulados): mandar a la Papelera un grupo revisado, con recibo.
//!
//! Tres pasos, como las tandas de música (`download_batches`), porque macOS no deja al motor escribir en `~/.Trash`
//! sin acceso total al disco y la Papelera del sistema es de la app:
//!
//! 1. `storage_accumulations_release_plan {selection, ids?}`: toma un grupo de `plan.selections` del último escaneo,
//!    vuelve a medir cada ruta **ahora** y guarda el plan revisado (id y digest) en el catálogo. Nunca entra un
//!    hallazgo `manual`, ni una ruta fuera del home, una raíz de código o una biblioteca de un perfil.
//! 2. `storage_accumulations_release_check {plan_id, digest, confirmations}`: justo antes de mover, pide las
//!    confirmaciones del plan (dos si algo no se regenera) y vuelve a medir. Si algo cambió desde la revisión, no se
//!    mueve nada y hay que revisar de nuevo. Devuelve lo que la app manda a la Papelera.
//! 3. `storage_accumulations_released {plan_id, digest, trashed?}`: la app ya movió; el motor comprueba qué rutas
//!    faltan de verdad, mide el espacio con `statvfs` y guarda el recibo. Lo que siguió en su sitio queda en `kept`.
//!
//! Mandar a la Papelera no libera espacio hasta vaciarla, en el disco interno y en los externos: el recibo guarda
//! lo movido y el espacio libre antes y después, y lo dice.
use super::*;
use std::path::Component;

const KEY: &str = "accumulation-release:";
const INDEX: &str = "accumulation-releases";
const KEEP_RELEASES: usize = 40;
const SCHEMA: &str = "nuun-accumulation-release/1";

fn now_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64)
}

/// What a path holds now, by `lstat` only (the same walk as the scan). `None` when it is gone.
fn stamp_of(path: &Path) -> Option<Value> {
    let m = fs::symlink_metadata(path).ok()?;
    if m.file_type().is_symlink() {
        return Some(json!({"symlink": true}));
    }
    let mut seen = HashSet::new();
    let mut budget = MAX_ENTRIES;
    let s = measure(path, device(&m), &mut seen, &mut budget);
    Some(
        json!({"bytes_on_disk": s.on_disk, "bytes_logical": s.logical, "files": s.files,
                "last_used_at": utc(s.newest), "complete": budget > 0}),
    )
}

fn same(a: &Value, b: &Value) -> bool {
    ["bytes_on_disk", "files", "last_used_at", "symlink"]
        .iter()
        .all(|k| a[*k] == b[*k])
}

/// Only a finding inside the person's home, never the home, a code root or a profile's library (nor a folder that
/// holds one), and never through `..`.
fn check_path(path: &Path, ctx: &Context, libraries: &[Library]) -> Result<()> {
    let safe = path.is_absolute()
        && path.starts_with(&ctx.user_home)
        && path != ctx.user_home
        && !ctx.roots.iter().any(|r| r == path)
        && !path.components().any(|c| matches!(c, Component::ParentDir))
        && library_of(libraries, path).is_none()
        && !libraries.iter().any(|l| l.path.starts_with(path));
    require(
        safe,
        "unsafe_path",
        format!("nüün no mueve esta ruta: {}", path.display()),
    )
}

fn release_key(id: &str) -> String {
    format!("{KEY}{id}")
}

fn index(catalog: &Catalog) -> Result<Vec<String>> {
    Ok(catalog
        .get(INDEX)?
        .and_then(|v| v.as_array().cloned())
        .unwrap_or_default()
        .into_iter()
        .filter_map(|v| v.as_str().map(str::to_owned))
        .collect())
}

/// The releases applied since a scan, newest last: their moved paths leave that scan's findings.
pub(super) fn releases(catalog: &Catalog) -> Result<Vec<Value>> {
    let mut list = Vec::new();
    for id in index(catalog)? {
        if let Some(plan) = catalog.get(&release_key(&id))? {
            list.push(plan);
        }
    }
    Ok(list)
}

/// Paths moved to the Trash by a release closed after `since` (the scan's time).
pub(super) fn released_since(list: &[Value], since: &str) -> HashSet<String> {
    list.iter()
        .filter(|p| {
            p["receipt"]["released_at"]
                .as_str()
                .is_some_and(|t| t >= since)
        })
        .flat_map(|p| {
            p["receipt"]["moved"]
                .as_array()
                .cloned()
                .unwrap_or_default()
        })
        .filter_map(|e| e["path"].as_str().map(str::to_owned))
        .collect()
}

/// A short view of the last releases for the sheet: when, what, how much, and what stayed.
pub(super) fn recent(list: &[Value]) -> Value {
    json!(
        list.iter()
            .rev()
            .filter(|p| p["receipt"].is_object())
            .take(5)
            .map(
                |p| json!({"id": p["id"], "selection": p["selection"], "state": p["state"],
                        "released_at": p["receipt"]["released_at"],
                        "moved": p["receipt"]["moved"].as_array().map_or(0, Vec::len),
                        "moved_bytes": p["receipt"]["moved_bytes"],
                        "kept": p["receipt"]["kept"].as_array().map_or(0, Vec::len)})
            )
            .collect::<Vec<_>>()
    )
}

/// The free space of each volume the entries live on, now.
fn volumes_of(entries: &[Value]) -> Value {
    let mut seen: BTreeMap<String, Value> = BTreeMap::new();
    for e in entries {
        let path = Path::new(e["path"].as_str().unwrap_or("/"));
        let mount = mount_point(path).unwrap_or_else(|| "/".to_owned());
        if seen.contains_key(&mount) {
            continue;
        }
        let free = space(path).map_or(0, |(_, free)| free);
        seen.insert(
            mount.clone(),
            json!({"mount": mount, "internal": internal(&mount), "free_bytes": free}),
        );
    }
    json!(seen.into_values().collect::<Vec<_>>())
}

/// `storage_accumulations_release_plan`.
pub fn plan(home: &Path, user_home: &Path, isolated: bool, params: &Value) -> Result<Value> {
    let settings = settings_of(&Catalog::open(home)?)?;
    let (profiles, _) =
        crate::suite_profiles::load(crate::suite_profiles::file(isolated).as_deref());
    let ctx = Context::new(user_home.to_path_buf(), &settings, profiles);
    plan_with(home, &ctx, params, now_secs())
}

pub fn plan_with(home: &Path, ctx: &Context, params: &Value, now: i64) -> Result<Value> {
    require(
        params
            .as_object()
            .is_some_and(|p| p.keys().all(|k| k == "selection" || k == "ids")),
        "invalid_params",
        "Only selection and ids are accepted",
    )?;
    let selection = params["selection"]
        .as_str()
        .ok_or_else(|| Error::new("invalid_params", "selection is required"))?;
    let (scan_id, path) = scans(home)
        .pop()
        .ok_or_else(|| Error::new("no_scan", "Escanea antes de revisar un grupo"))?;
    let scan = read_json(&path)
        .ok_or_else(|| Error::new("no_scan", "El último escaneo no se puede leer"))?;
    let catalog = Catalog::open(home)?;
    let gone_already = released_since(
        &releases(&catalog)?,
        scan["scanned_at"].as_str().unwrap_or_default(),
    );
    let rows: Vec<Value> = scan["findings"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|r| !gone_already.contains(r["path"].as_str().unwrap_or_default()))
        .cloned()
        .collect();
    let selections = super::plan_at(&rows, now)["selections"].clone();
    let group = selections
        .as_array()
        .into_iter()
        .flatten()
        .find(|s| s["id"] == selection)
        .ok_or_else(|| Error::new("invalid_params", format!("Unknown selection: {selection}")))?;
    let offered: Vec<&str> = group["ids"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .collect();
    let ids: Vec<&str> = match params.get("ids") {
        None => offered.clone(),
        Some(list) => {
            let list: Vec<&str> = list
                .as_array()
                .ok_or_else(|| Error::new("invalid_params", "ids must be a list"))?
                .iter()
                .map(|v| {
                    v.as_str()
                        .ok_or_else(|| Error::new("invalid_params", "ids must be strings"))
                })
                .collect::<Result<_>>()?;
            require(
                list.iter().all(|id| offered.contains(id)),
                "invalid_params",
                "Every id must belong to the selection",
            )?;
            list
        }
    };
    require(
        !ids.is_empty(),
        "nothing_to_release",
        "Este grupo no tiene nada que mandar a la Papelera",
    )?;
    let libraries = libraries_of(ctx);
    let mut entries = Vec::new();
    let mut gone = Vec::new();
    for id in ids {
        let row = rows
            .iter()
            .find(|r| r["id"] == id)
            .ok_or_else(|| Error::new("invalid_params", format!("Unknown finding: {id}")))?;
        require(
            row["action"] == "trash",
            "manual_only",
            format!("{} se limpia a mano, nunca a la Papelera", row["label"]),
        )?;
        let path = PathBuf::from(row["path"].as_str().unwrap_or_default());
        check_path(&path, ctx, &libraries)?;
        let Some(stamp) = stamp_of(&path) else {
            gone.push(json!({"id": id, "path": path}));
            continue;
        };
        require(
            stamp["symlink"] != true,
            "unsafe_path",
            format!("Ahora es un enlace: {}", path.display()),
        )?;
        let changed = stamp["bytes_on_disk"] != row["bytes_on_disk"]
            || stamp["last_used_at"] != row["last_used_at"];
        entries.push(json!({"id": id, "path": path, "rule": row["rule"], "kind": row["kind"],
            "label": row["label"], "regenerates": row["regenerates"], "cost": row["cost"],
            "cost_note": row["cost_note"], "confirmations": row["confirmations"], "volume": row["volume"],
            "project": row["project"], "stamp": stamp, "changed_since_scan": changed}));
    }
    require(
        !entries.is_empty(),
        "nothing_to_release",
        "Todo lo del grupo ya no está en su sitio; vuelve a escanear",
    )?;
    let bytes: u64 = entries
        .iter()
        .filter_map(|e| e["stamp"]["bytes_on_disk"].as_u64())
        .sum();
    let confirmations = entries
        .iter()
        .filter_map(|e| e["confirmations"].as_u64())
        .max()
        .unwrap_or(1);
    let not_regenerable = entries.iter().filter(|e| e["regenerates"] != "yes").count();
    let id = nu9ve_json::uid()?;
    let mut value = json!({"schema": SCHEMA, "id": id, "created_at": nu9ve_profiles::utc_at(now),
        "scan_id": scan_id, "selection": selection, "destination": "trash", "entries": entries, "gone": gone,
        "bytes": bytes, "confirmations": confirmations, "not_regenerable": not_regenerable,
        "changed_since_scan": entries.iter().filter(|e| e["changed_since_scan"] == true).count(),
        "state": "review"});
    value["digest"] = json!(nu9ve_json::digest(&value));
    let _lock = writer_lock(home)?;
    let writer = WritableCatalog::open(home)?;
    writer.set(&release_key(&id), &value)?;
    let mut list = index(&catalog)?;
    list.push(id);
    if list.len() > KEEP_RELEASES {
        list.drain(..list.len() - KEEP_RELEASES);
    }
    writer.set(INDEX, &json!(list))?;
    Ok(value)
}

fn stored(writer: &WritableCatalog, params: &Value) -> Result<(String, Value)> {
    let id = params["plan_id"]
        .as_str()
        .ok_or_else(|| Error::new("invalid_params", "plan_id is required"))?;
    let key = release_key(id);
    let plan = writer
        .get(&key)?
        .filter(|p| p["digest"] == params["digest"])
        .ok_or_else(|| Error::new("plan_changed", "Usa el plan revisado"))?;
    Ok((key, plan))
}

/// `storage_accumulations_release_check`: the confirmations, and every path measured again right before moving.
pub fn check(home: &Path, params: &Value) -> Result<Value> {
    let _lock = writer_lock(home)?;
    let writer = WritableCatalog::open(home)?;
    let (key, mut plan) = stored(&writer, params)?;
    if plan["receipt"].is_object() {
        return Ok(plan);
    }
    let needed = plan["confirmations"].as_u64().unwrap_or(1);
    require(
        params["confirmations"].as_u64().unwrap_or(0) >= needed,
        "confirmation_required",
        format!("Este plan pide {needed} confirmaciones"),
    )?;
    let entries = plan["entries"].as_array().cloned().unwrap_or_default();
    let mut release = Vec::new();
    let mut changed = Vec::new();
    let mut gone = plan["gone"].as_array().cloned().unwrap_or_default();
    for entry in &entries {
        let path = Path::new(entry["path"].as_str().unwrap_or_default());
        match stamp_of(path) {
            None => gone.push(json!({"id": entry["id"], "path": entry["path"]})),
            Some(now) if same(&now, &entry["stamp"]) => release.push(entry.clone()),
            Some(_) => changed.push(path.display().to_string()),
        }
    }
    require(
        changed.is_empty(),
        "source_changed",
        format!(
            "Cambió desde la revisión: {}. No se movió nada; revisa el grupo de nuevo.",
            changed.join(", ")
        ),
    )?;
    plan["volumes_before"] = volumes_of(&release);
    plan["release"] = json!(release);
    plan["gone"] = json!(gone);
    plan["checked_at"] = json!(nu9ve_profiles::utc_at(now_secs()));
    plan["state"] = json!("releasing");
    writer.set(&key, &plan)?;
    Ok(plan)
}

/// `storage_accumulations_released`: what really left, the space before and after, and the receipt.
pub fn released(home: &Path, params: &Value) -> Result<Value> {
    let _lock = writer_lock(home)?;
    let writer = WritableCatalog::open(home)?;
    let (key, mut plan) = stored(&writer, params)?;
    if plan["receipt"].is_object() {
        return Ok(plan);
    }
    require(
        plan["state"] == "releasing",
        "plan_changed",
        "Comprueba el plan antes de cerrarlo",
    )?;
    let trashed: HashMap<String, Value> = params["trashed"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|t| Some((t["path"].as_str()?.to_owned(), t["trash_path"].clone())))
        .collect();
    let mut moved = Vec::new();
    let mut kept = Vec::new();
    for entry in plan["release"].as_array().cloned().unwrap_or_default() {
        let path = entry["path"].as_str().unwrap_or_default().to_owned();
        if fs::symlink_metadata(&path).is_ok() {
            kept.push(json!({"id": entry["id"], "path": path}));
        } else {
            moved.push(
                json!({"id": entry["id"], "path": path, "kind": entry["kind"],
                "bytes_on_disk": entry["stamp"]["bytes_on_disk"],
                "trash_path": trashed.get(&path).cloned().unwrap_or(Value::Null)}),
            );
        }
    }
    let moved_bytes: u64 = moved
        .iter()
        .filter_map(|m| m["bytes_on_disk"].as_u64())
        .sum();
    let after = volumes_of(&plan["release"].as_array().cloned().unwrap_or_default());
    let volumes: Vec<Value> = after
        .as_array()
        .into_iter()
        .flatten()
        .map(|a| {
            let before = plan["volumes_before"]
                .as_array()
                .into_iter()
                .flatten()
                .find(|b| b["mount"] == a["mount"])
                .and_then(|b| b["free_bytes"].as_u64())
                .unwrap_or(0);
            let now = a["free_bytes"].as_u64().unwrap_or(0);
            json!({"mount": a["mount"], "internal": a["internal"], "free_before": before, "free_after": now,
                   "freed_bytes": now as i64 - before as i64})
        })
        .collect();
    plan["receipt"] = json!({"released_at": nu9ve_profiles::utc_at(now_secs()), "moved": moved,
        "moved_bytes": moved_bytes, "kept": kept, "volumes": volumes, "frees_when": "trash_emptied"});
    plan["state"] = json!(if kept.is_empty() {
        "completed"
    } else {
        "partial"
    });
    writer.set(&key, &plan)?;
    Ok(plan)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::accumulations::tests::{fixture, profiles, touch};

    const DAY: i64 = 86_400;

    struct Setup {
        _dir: tempfile::TempDir,
        user: PathBuf,
        nuun: PathBuf,
        ctx: Context,
        /// Later than the fixture's files by more than `IN_USE_DAYS`: nothing is in use.
        later: i64,
    }

    fn setup() -> Setup {
        let (dir, user) = fixture();
        let nuun = dir.path().canonicalize().unwrap().join("media");
        crate::catalog::fixture::create(&nuun);
        let settings = settings_of(&Catalog::open(&nuun).unwrap()).unwrap();
        let ctx = Context::new(user.clone(), &settings, Some(profiles(&user)));
        scan_with(&nuun, &ctx, &settings).unwrap();
        Setup {
            _dir: dir,
            user,
            nuun,
            ctx,
            later: now_secs() + 30 * DAY,
        }
    }

    fn id_of(s: &Setup, path: &str) -> String {
        let scan = read(&s.nuun).unwrap();
        let path = s.user.join(path);
        scan["findings"]
            .as_array()
            .unwrap()
            .iter()
            .find(|r| r["path"] == json!(path))
            .unwrap_or_else(|| panic!("no finding at {}", path.display()))["id"]
            .as_str()
            .unwrap()
            .to_owned()
    }

    fn reviewed(plan: &Value) -> Value {
        json!({"plan_id": plan["id"], "digest": plan["digest"]})
    }

    fn with(mut params: Value, key: &str, value: Value) -> Value {
        params[key] = value;
        params
    }

    /// What the app does with `release`: `FileManager.trashItem`. Here, gone is gone.
    fn trash(plan: &Value) -> Value {
        let mut trashed = Vec::new();
        for entry in plan["release"].as_array().unwrap() {
            let path = entry["path"].as_str().unwrap();
            fs::remove_dir_all(path).unwrap();
            trashed.push(json!({"path": path, "trash_path": format!("/Trash/{}", Path::new(path).file_name().unwrap().to_string_lossy())}));
        }
        json!(trashed)
    }

    #[test]
    fn a_reviewed_group_goes_to_the_trash_with_a_receipt() {
        let s = setup();
        let plan = plan_with(
            &s.nuun,
            &s.ctx,
            &json!({"selection": "regenerable_caches"}),
            s.later,
        )
        .unwrap();
        assert_eq!(plan["state"], "review");
        assert_eq!(plan["confirmations"], 1);
        let paths: Vec<&str> = plan["entries"]
            .as_array()
            .unwrap()
            .iter()
            .map(|e| e["path"].as_str().unwrap())
            .collect();
        assert!(
            paths.iter().any(|p| p.ends_with("web/node_modules")),
            "{paths:?}"
        );
        // A profile's library is live data and git is manual: never in a release.
        assert!(
            !paths
                .iter()
                .any(|p| p.contains("lib-canal-a") || p.ends_with(".git")),
            "{paths:?}"
        );
        let bytes = plan["bytes"].as_u64().unwrap();
        assert!(bytes > 0);

        let checked = check(&s.nuun, &with(reviewed(&plan), "confirmations", json!(1))).unwrap();
        assert_eq!(checked["state"], "releasing");
        assert_eq!(checked["release"].as_array().unwrap().len(), paths.len());
        let trashed = trash(&checked);
        let done = released(&s.nuun, &with(reviewed(&plan), "trashed", trashed)).unwrap();
        assert_eq!(done["state"], "completed");
        assert_eq!(done["receipt"]["moved_bytes"].as_u64(), Some(bytes));
        assert_eq!(done["receipt"]["frees_when"], "trash_emptied");
        assert!(
            done["receipt"]["moved"][0]["trash_path"]
                .as_str()
                .unwrap()
                .starts_with("/Trash/")
        );
        assert!(
            done["receipt"]["volumes"]
                .as_array()
                .is_some_and(|v| !v.is_empty())
        );
        // Closing twice changes nothing.
        assert_eq!(released(&s.nuun, &reviewed(&plan)).unwrap(), done);

        // The scan no longer lists what left, and the sheet sees the receipt.
        let after = read(&s.nuun).unwrap();
        let listed: Vec<&str> = after["findings"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r["path"].as_str().unwrap())
            .collect();
        assert!(paths.iter().all(|p| !listed.contains(p)));
        assert_eq!(after["releases"][0]["moved"], paths.len());
        assert_eq!(after["releases"][0]["state"], "completed");
        // The same group again: nothing left to send.
        let again = plan_with(
            &s.nuun,
            &s.ctx,
            &json!({"selection": "regenerable_caches"}),
            s.later,
        );
        assert_eq!(again.unwrap_err().code, "nothing_to_release");
    }

    #[test]
    fn a_change_after_review_moves_nothing() {
        let s = setup();
        let id = id_of(&s, "code/web/node_modules");
        let plan = plan_with(
            &s.nuun,
            &s.ctx,
            &json!({"selection": "everything", "ids": [id]}),
            s.later,
        )
        .unwrap();
        touch(&s.user.join("code/web/node_modules/b/new.js"), 4096);
        let err = check(&s.nuun, &with(reviewed(&plan), "confirmations", json!(1))).unwrap_err();
        assert_eq!(err.code, "source_changed");
        assert!(s.user.join("code/web/node_modules/a/index.js").exists());
        // The plan stays in review: closing it is refused.
        assert_eq!(
            released(&s.nuun, &reviewed(&plan)).unwrap_err().code,
            "plan_changed"
        );
        // Another digest is another plan.
        let forged = json!({"plan_id": plan["id"], "digest": "0", "confirmations": 1});
        assert_eq!(check(&s.nuun, &forged).unwrap_err().code, "plan_changed");
    }

    #[test]
    fn backups_that_do_not_come_back_need_two_confirmations() {
        let s = setup();
        let id = id_of(
            &s,
            "Library/Application Support/nove-update-backups/2026-11-24",
        );
        let plan = plan_with(
            &s.nuun,
            &s.ctx,
            &json!({"selection": "everything", "ids": [id]}),
            s.later,
        )
        .unwrap();
        assert_eq!(plan["confirmations"], 2);
        assert_eq!(plan["not_regenerable"], 1);
        let once = check(&s.nuun, &with(reviewed(&plan), "confirmations", json!(1))).unwrap_err();
        assert_eq!(once.code, "confirmation_required");
        let twice = check(&s.nuun, &with(reviewed(&plan), "confirmations", json!(2))).unwrap();
        assert_eq!(twice["state"], "releasing");
    }

    #[test]
    fn what_stays_in_place_makes_a_partial_receipt() {
        let s = setup();
        let web = id_of(&s, "code/web/node_modules");
        let venv = id_of(&s, "code/py/.venv");
        let plan = plan_with(
            &s.nuun,
            &s.ctx,
            &json!({"selection": "everything", "ids": [web, venv]}),
            s.later,
        )
        .unwrap();
        check(&s.nuun, &with(reviewed(&plan), "confirmations", json!(1))).unwrap();
        fs::remove_dir_all(s.user.join("code/web/node_modules")).unwrap();
        let done = released(&s.nuun, &reviewed(&plan)).unwrap();
        assert_eq!(done["state"], "partial");
        assert_eq!(done["receipt"]["moved"].as_array().unwrap().len(), 1);
        assert_eq!(
            done["receipt"]["kept"][0]["path"],
            json!(s.user.join("code/py/.venv"))
        );
        // Only what left is gone from the findings.
        let listed = read(&s.nuun).unwrap()["findings"].to_string();
        assert!(listed.contains(".venv") && !listed.contains("web/node_modules"));
    }

    #[cfg(unix)]
    #[test]
    fn only_findings_of_the_group_and_never_unsafe_paths() {
        let s = setup();
        let bad = plan_with(
            &s.nuun,
            &s.ctx,
            &json!({"selection": "everything", "ids": ["nope"]}),
            s.later,
        );
        assert_eq!(bad.unwrap_err().code, "invalid_params");
        let unknown = plan_with(&s.nuun, &s.ctx, &json!({"selection": "all_of_it"}), s.later);
        assert_eq!(unknown.unwrap_err().code, "invalid_params");
        let extra = plan_with(
            &s.nuun,
            &s.ctx,
            &json!({"selection": "everything", "force": true}),
            s.later,
        );
        assert_eq!(extra.unwrap_err().code, "invalid_params");
        // A finding that became a link after the scan is never followed nor moved.
        let id = id_of(&s, "code/py/.venv");
        fs::remove_dir_all(s.user.join("code/py/.venv")).unwrap();
        std::os::unix::fs::symlink(s.user.join("code/web"), s.user.join("code/py/.venv")).unwrap();
        let link = plan_with(
            &s.nuun,
            &s.ctx,
            &json!({"selection": "everything", "ids": [id]}),
            s.later,
        );
        assert_eq!(link.unwrap_err().code, "unsafe_path");
        // And the home itself is never one.
        let libraries = libraries_of(&s.ctx);
        assert_eq!(
            check_path(&s.user, &s.ctx, &libraries).unwrap_err().code,
            "unsafe_path"
        );
        assert_eq!(
            check_path(&s.user.join("code"), &s.ctx, &libraries)
                .unwrap_err()
                .code,
            "unsafe_path"
        );
        assert_eq!(
            check_path(
                &s.user.join("code/lib-canal-a/node_modules"),
                &s.ctx,
                &libraries
            )
            .unwrap_err()
            .code,
            "unsafe_path"
        );
    }

    #[test]
    fn without_a_scan_there_is_nothing_to_review() {
        let (dir, user) = fixture();
        let nuun = dir.path().canonicalize().unwrap().join("media");
        crate::catalog::fixture::create(&nuun);
        let ctx = Context::new(user, &json!({}), None);
        let err =
            plan_with(&nuun, &ctx, &json!({"selection": "everything"}), now_secs()).unwrap_err();
        assert_eq!(err.code, "no_scan");
    }
}
