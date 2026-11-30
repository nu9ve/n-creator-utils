//! Deliver verified archive members to a registered editing disk.

use crate::action::{Action, ActionProgress};
use crate::catalog::{Catalog, WritableCatalog, writer_lock};
use crate::planner::destination_path;
use crate::restore::claim_directory;
use crate::transfer::{Target, Transfer};
use crate::tree::Root;
use crate::volumes::{self, Backend};
use nu9ve_json::{Error, NAMESPACE_URL, Result, canonical, require, uuid5};
use serde_json::{Value, json};
use std::path::Path;

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or_default()
}

pub fn deliver(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    deliver_with(home, backend, params, None)
}

pub(crate) fn deliver_reviewed(home: &Path, backend: &dyn Backend, plan: &Value) -> Result<Value> {
    deliver_with(
        home,
        backend,
        plan,
        Some(plan["digest"].as_str().unwrap_or_default()),
    )
}

pub(crate) fn work_preview(
    catalog: &Catalog,
    backend: &dyn Backend,
    params: &Value,
) -> Result<Value> {
    let ids = params["asset_ids"]
        .as_array()
        .filter(|a| !a.is_empty())
        .ok_or_else(|| Error::new("empty_selection", "Select assets to deliver"))?;
    let work = catalog.volume(text(params, "work"))?;
    require(
        work["role"] == "work",
        "invalid_role",
        "Work volume required",
    )?;
    let cached = volumes::Cached::new(backend);
    let work_info = volumes::check(&cached, &work)?;
    let mut entries = Vec::new();
    for id in ids {
        let id = id
            .as_str()
            .ok_or_else(|| Error::new("unknown_asset", "Asset not found"))?;
        let asset = catalog
            .json_rows("SELECT payload FROM assets WHERE id=?", [id])?
            .into_iter()
            .next()
            .ok_or_else(|| Error::new("unknown_asset", "Asset not found"))?;
        let job = crate::reads::job(catalog, &json!({"job_id": asset["job_id"]}))?;
        let plan = &job["plan"];
        let archive = catalog.volume(text(plan, "archive_id"))?;
        let archive_info = volumes::check(&cached, &archive)?;
        require(
            volumes::independent(&archive_info, &work_info),
            "same_physical_disk",
            "Work and archive must be separate physical disks",
        )?;
        let job_id = text(plan, "id");
        let overrides = catalog
            .get(&format!("layout_override:{job_id}"))?
            .unwrap_or(Value::Null);
        let mut count = 0;
        for file in plan["files"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|file| file["unit_id"] == id)
        {
            let path = text(file, "path");
            let Some(destination) = work_path(&work, plan, &asset, path, &overrides)? else {
                continue;
            };
            let receipt = catalog
                .json_rows(
                    "SELECT payload FROM copies WHERE job_id=? AND volume_id=? AND relative_path=?",
                    [job_id, text(&archive, "id"), path],
                )?
                .into_iter()
                .next()
                .ok_or_else(|| Error::new("missing_receipt", "Archive copy is not verified"))?;
            entries.push(json!({"asset_id": id, "bytes": file["stamp"]["size"], "path": destination,
                "archive": archive["id"], "archive_identity": archive["identity"], "archive_root": archive["root"], "sha256": receipt["sha256"],
                "archive_path": receipt["destination"]}));
            count += 1;
        }
        require(count > 0, "empty_selection", "No work files to deliver")?;
    }
    let frozen = json!({"schema":"nuun-save-all-work/1","asset_ids": ids, "work": work["id"],
        "identity": work["identity"], "root": work["root"], "entries": entries});
    let digest = nu9ve_json::digest(&frozen);
    Ok(
        json!({"schema":"nuun-save-all-work/1","id":uuid5(&NAMESPACE_URL, &digest), "digest":digest,
        "asset_ids":ids,"work":work["id"],"entries":entries}),
    )
}

fn work_path(
    work: &Value,
    plan: &Value,
    asset: &Value,
    path: &str,
    overrides: &Value,
) -> Result<Option<String>> {
    let Some(destination) = destination_path(work, plan, asset, path, false)? else {
        return Ok(None);
    };
    match overrides[path]["work"].as_str().filter(|v| !v.is_empty()) {
        Some(rel) => Ok(Some(format!(
            "{}/{}",
            text(work, "prefix"),
            crate::rules::relative(rel)?
        ))),
        None => Ok(Some(destination)),
    }
}

fn deliver_with(
    home: &Path,
    backend: &dyn Backend,
    params: &Value,
    reviewed: Option<&str>,
) -> Result<Value> {
    let ids = params["asset_ids"]
        .as_array()
        .filter(|items| !items.is_empty())
        .ok_or_else(|| Error::new("empty_selection", "Select assets to deliver"))?;
    let _lock = writer_lock(home)?;
    let reader = Catalog::open(home)?;
    if let Some(expected) = reviewed {
        let actual = work_preview(&reader, backend, params)?;
        require(
            actual["digest"] == expected,
            "plan_changed",
            "Review the editing copies again",
        )?;
    }
    let work = reader.volume(
        params["work"]
            .as_str()
            .ok_or_else(|| Error::new("internal_error", "'work'"))?,
    )?;
    require(
        work["role"] == "work",
        "invalid_role",
        "Work volume required",
    )?;
    let catalog = WritableCatalog::open(home)?;
    let hook = |_: &str, _: &Value| {
        #[cfg(target_os = "macos")]
        require(
            reviewed.is_none() || !crate::interrupt::cancelled(),
            "cancelled",
            "Editing copy paused",
        )?;
        Ok(())
    };
    let mut transfer = Transfer::new(home, &catalog, backend, &hook);
    let action = if cfg!(target_os = "macos") && reviewed.is_some() {
        Action::cancellable("copy")
    } else {
        Action::new("copy")
    };
    let mut progress = ActionProgress::new(
        &catalog,
        params["progress_id"].as_str(),
        action,
        "delivering_work",
    )?;
    let mut done = 0;
    let mut delivered = Vec::new();
    let mut assets = Vec::new();
    for id in ids {
        let id = id
            .as_str()
            .ok_or_else(|| Error::new("unknown_asset", "Asset not found"))?;
        let asset = reader
            .json_rows("SELECT payload FROM assets WHERE id=?", [id])?
            .into_iter()
            .next()
            .ok_or_else(|| Error::new("unknown_asset", "Asset not found"))?;
        let job = crate::reads::job(&reader, &json!({"job_id": asset["job_id"]}))?;
        for file in job["plan"]["files"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|file| file["unit_id"] == id)
        {
            if destination_path(&work, &job["plan"], &asset, text(file, "path"), false)?.is_some() {
                progress.meter.files_total += 1;
                progress.meter.total += 2 * file["stamp"]["size"].as_u64().unwrap_or_default();
            }
        }
        assets.push((id, asset, job));
    }
    for (id, asset, job) in assets {
        let plan = &job["plan"];
        let job_id = text(plan, "id");
        let archive = reader.volume(text(plan, "archive_id"))?;
        let archive_info = volumes::check(backend, &archive)?;
        let work_info = volumes::check(backend, &work)?;
        require(
            volumes::independent(&archive_info, &work_info),
            "same_physical_disk",
            "Work and archive must be separate physical disks",
        )?;
        let files: Vec<_> = plan["files"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|file| file["unit_id"] == id)
            .collect();
        let needed = files
            .iter()
            .filter_map(|file| file["stamp"]["size"].as_u64())
            .sum::<u64>();
        require(
            work_info["free"].as_u64().unwrap_or_default()
                >= needed.saturating_add(64 * 1024 * 1024),
            "insufficient_space",
            "Insufficient work space",
        )?;
        let source = Root::open(Path::new(text(&archive, "root")))?;
        let target = Root::open(Path::new(text(&work, "root")))?;
        let overrides = reader
            .get(&format!("layout_override:{job_id}"))?
            .unwrap_or(Value::Null);
        let mut targets = Vec::new();
        for file in files {
            let path = text(file, "path");
            if let Some(destination) = work_path(&work, plan, &asset, path, &overrides)? {
                targets.push((file, destination));
            }
        }
        require(
            !targets.is_empty(),
            "empty_selection",
            "No work files to deliver",
        )?;
        let work_id = text(&work, "id");
        if plan.get("layout").is_none() {
            let (base, _) = targets[0]
                .1
                .split_once(&format!("/{job_id}/"))
                .ok_or_else(|| Error::new("invalid_plan", "Missing work job folder"))?;
            claim_directory(
                &target,
                &format!("{base}/{job_id}"),
                &json!({"job_id": job_id, "digest": plan["digest"], "volume_id": work_id}),
            )?;
        }
        let receipt_id = uuid5(&NAMESPACE_URL, &format!("{job_id}:{work_id}:{id}"));
        let mut copies = Vec::new();
        for (file, destination) in targets {
            let path = text(file, "path");
            let prior = reader
                .json_rows(
                    "SELECT payload FROM copies WHERE job_id=? AND volume_id=? AND relative_path=?",
                    [job_id, text(&archive, "id"), path],
                )?
                .into_iter()
                .next()
                .ok_or_else(|| Error::new("missing_receipt", "Archive copy is not verified"))?;
            progress.meter.holding(
                &destination,
                text(&archive, "name"),
                text(&work, "name"),
                "copy",
            );
            progress.report()?;
            let [(sha, stamp)] = transfer
                .copy_many(
                    &source,
                    text(&prior, "destination"),
                    &[Target {
                        root: &target,
                        rel: destination.clone(),
                        record: &work,
                    }],
                    Some(text(&prior, "sha256")),
                    None,
                )?
                .try_into()
                .map_err(|_| Error::new("internal_error", "Missing verified work copy"))?;
            let copy = json!({"job_id": job_id, "volume_id": work_id, "path": path, "destination": destination,
                "sha256": sha, "bytes": file["stamp"]["size"], "verified_at": nu9ve_time::now_utc(),
                "stamp": stamp, "receipt_id": receipt_id});
            catalog
                .db()
                .execute(
                    "INSERT OR REPLACE INTO copies VALUES(?,?,?,?,?)",
                    (
                        job_id,
                        work_id,
                        path,
                        sha,
                        String::from_utf8(canonical(&copy)).unwrap_or_default(),
                    ),
                )
                .map_err(|e| Error::new("catalog_unavailable", e.to_string()))?;
            done += 2 * file["stamp"]["size"].as_u64().unwrap_or_default();
            progress.meter.reach(done);
            progress
                .meter
                .finished("copied", text(&copy, "destination"), text(&work, "name"));
            progress.report()?;
            copies.push(copy);
        }
        target.write_json(
            &format!(".ncreator/receipts/{job_id}-{id}.json"),
            &json!({"schema": "nu9ve-work-receipt/1", "receipt_id": receipt_id, "asset_id": id,
                "job_id": job_id, "files": copies, "verified_at": nu9ve_time::now_utc()}),
        )?;
        catalog
            .db()
            .execute(
                "UPDATE work SET state='ready',target=?,updated_at=? WHERE asset_id=?",
                (work_id, nu9ve_time::now_utc(), id),
            )
            .map_err(|e| Error::new("catalog_unavailable", e.to_string()))?;
        catalog.event(
            job_id,
            "work_ready",
            &json!({"asset_id": id, "volume_id": work_id}),
        )?;
        delivered.push(id);
    }
    progress.meter.current.clear();
    progress.report()?;
    Ok(json!({"delivered": delivered, "volume_id": work["id"]}))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::volumes::test_backend::setup;

    fn files_under(dir: &Path) -> Vec<std::path::PathBuf> {
        let mut found = Vec::new();
        for entry in std::fs::read_dir(dir).unwrap().flatten() {
            let path = entry.path();
            if path.is_dir() {
                found.extend(files_under(&path));
            } else {
                found.push(path);
            }
        }
        found
    }

    /// DeliveryProgressTests (tests/test_action_progress.py): one overall measure of twice the delivered bytes (read
    /// from the archive, verified on the work disk), closed at 100 % with every file counted and logged. Python also
    /// watches each report (never back, `current` from MEDIA to EDICION); here only the closed record is seen, and
    /// action.rs tests the floor that keeps a report from moving back.
    #[test]
    fn delivery_reports_one_overall_measure_with_a_log() {
        let s = setup();
        std::fs::create_dir_all(s.card.join("DCIM")).unwrap();
        std::fs::write(s.card.join("DCIM/photo.JPG"), b"photo-data").unwrap();
        std::fs::write(s.card.join("DCIM/photo.DNG"), b"raw-data").unwrap();
        let plan = crate::planner::build_plan(
            &s.home,
            &s.backend,
            &json!({"source": s.card, "archive": "MEDIA", "work": "EDICION", "project": "intro",
                    "profile": "canal-a", "archive_only": true, "confirm_archive_only": true,
                    "work_decision": "pending"}),
        )
        .unwrap();
        crate::transfer::apply(
            &s.home,
            &s.backend,
            &plan,
            plan["digest"].as_str().unwrap(),
            &|_, _| Ok(()),
        )
        .unwrap();
        let db = rusqlite::Connection::open(s.home.join("catalog.sqlite3")).unwrap();
        let pending: String = db
            .query_row(
                "SELECT asset_id FROM work WHERE state='pending' ORDER BY asset_id",
                [],
                |r| r.get(0),
            )
            .unwrap();
        let answer = crate::action::within(|| {
            deliver(
                &s.home,
                &s.backend,
                &json!({"asset_ids": [pending], "work": "EDICION", "progress_id": "deliver-1"}),
            )
        })
        .unwrap();
        assert_eq!(answer["delivered"], json!([pending]));
        let delivered: Vec<_> = files_under(&s.work)
            .into_iter()
            .filter(|p| p.extension().is_some_and(|e| e == "JPG" || e == "DNG"))
            .collect();
        assert!(!delivered.is_empty());
        let bytes: u64 = delivered
            .iter()
            .map(|p| std::fs::metadata(p).unwrap().len())
            .sum();
        let record = Catalog::open(&s.home)
            .unwrap()
            .get("action-progress:deliver-1")
            .unwrap()
            .unwrap();
        assert_eq!(record["state"], "complete");
        assert_eq!(record["action"], "copy");
        assert_eq!(record["overall_total"], json!(2 * bytes));
        assert_eq!(record["overall_done"], record["overall_total"]);
        assert_eq!(record["files_done"], record["files_total"]);
        assert_eq!(record["files_done"], json!(delivered.len()));
        let log = record["log"].as_array().unwrap();
        assert_eq!(
            log.iter().filter(|line| line["kind"] == "copied").count(),
            delivered.len()
        );
        assert!(log.iter().all(|line| line["target"] == "EDICION"));
        let state: String = db
            .query_row("SELECT state FROM work WHERE asset_id=?", [&pending], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(state, "ready");
    }
}
