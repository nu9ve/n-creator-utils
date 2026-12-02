//! Reviewed, flat audio batches from Downloads to a registered work volume.
use crate::action::{Action, ActionProgress};
use crate::catalog::{Catalog, WritableCatalog, writer_lock};
use crate::transfer::{Target, Transfer, hash_file};
use crate::tree::{Root, stamp_json};
use crate::volumes::{self, Backend};
use nu9ve_json::{Error, Result, canonical, require, sha256_hex, uid};
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::Path;

pub(crate) fn text<'a>(value: &'a Value, key: &str) -> Result<&'a str> {
    value[key]
        .as_str()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| Error::new("invalid_params", format!("Choose {key}")))
}

pub(crate) fn component(name: &str) -> Result<&str> {
    require(
        !name.starts_with('.') && !name.contains(['/', '\\']) && !name.is_empty(),
        "unsafe_path",
        "Choose a folder immediately inside Downloads",
    )?;
    Ok(name)
}

fn audio(path: &Path) -> bool {
    path.extension().and_then(|x| x.to_str()).is_some_and(|x| {
        matches!(
            x.to_ascii_lowercase().as_str(),
            "mp3" | "m4a" | "aac" | "wav" | "flac" | "aif" | "aiff" | "ogg" | "opus" | "alac"
        )
    })
}

pub(crate) fn tracks(path: &Path) -> Result<Vec<String>> {
    let mut result = Vec::new();
    let iter = std::fs::read_dir(path).map_err(io)?;
    for entry in iter {
        let entry = entry.map_err(io)?;
        let name = entry
            .file_name()
            .into_string()
            .map_err(|_| Error::new("unsafe_path", "A batch contains a non-Unicode name"))?;
        if name == ".DS_Store" {
            continue;
        }
        require(
            entry.file_type().map_err(io)?.is_file() && audio(&entry.path()),
            "mixed_batch",
            "A batch must contain finished audio tracks only",
        )?;
        component(&name)?;
        result.push(name);
    }
    result.sort();
    Ok(result)
}

pub(crate) fn io(error: std::io::Error) -> Error {
    Error::new("io", error.to_string())
}

pub fn discover(user_home: &Path) -> Result<Value> {
    let downloads = user_home.join("Downloads");
    let Ok(root) = Root::open(&downloads) else {
        return Ok(json!([]));
    };
    let mut batches = Vec::new();
    for entry in std::fs::read_dir(&root.path).map_err(io)? {
        let entry = entry.map_err(io)?;
        let Some(name) = entry.file_name().to_str().map(str::to_owned) else {
            continue;
        };
        if component(&name).is_ok()
            && entry.file_type().map_err(io)?.is_dir()
            && let Ok(files) = tracks(&entry.path())
            && !files.is_empty()
        {
            batches.push(json!({"name": name, "tracks": files.len()}));
        }
    }
    batches.sort_by(|a, b| a["name"].as_str().cmp(&b["name"].as_str()));
    Ok(json!(batches))
}

pub(crate) fn fingerprint(root: &Root, path: &str) -> Result<Option<(String, Value)>> {
    let Some(before) = root.stat(path)? else {
        return Ok(None);
    };
    let stamp = stamp_json(&before);
    let file = root
        .open_read(path)?
        .ok_or_else(|| Error::new("source_changed", path))?;
    let hash = hash_file(&mut nu9ve_fs::uncached(file), |_| {})?;
    require(
        root.stat(path)?.as_ref().map(stamp_json).as_ref() == Some(&stamp),
        "source_changed",
        format!("Changed while reading: {path}"),
    )?;
    Ok(Some((hash, stamp)))
}

pub fn plan(home: &Path, user_home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    let name = component(text(params, "batch")?)?;
    let download = format!("Downloads/{name}");
    let source = Root::open(user_home)?;
    let (parent, _) = source.parent(&format!("{download}/placeholder"), false)?;
    let names = tracks(&parent)?;
    require(
        !names.is_empty(),
        "empty_batch",
        "Choose a batch with finished tracks",
    )?;
    let catalog = WritableCatalog::open(home)?;
    let record = catalog.volume(text(params, "work")?)?;
    require(
        record["role"] == "work",
        "invalid_role",
        "Choose a work disk",
    )?;
    let info = volumes::check(backend, &record)?;
    let source_info = backend.describe(&parent, false)?;
    require(
        volumes::independent(&source_info, &info),
        "same_physical_disk",
        "Choose an independent SSD",
    )?;
    let target = Root::open(Path::new(text(&record, "root")?))?;
    let prefix = crate::rules::relative(text(params, "folder")?)?;
    for part in prefix.split('/') {
        component(part)?;
    }
    let folder = format!("{prefix}/{name}");
    let mut by_hash = BTreeMap::new();
    let target_dir = target.path.join(&folder);
    if let Ok((dir, _)) = target.parent(&format!("{folder}/placeholder"), false) {
        for entry in std::fs::read_dir(dir).map_err(io)? {
            let entry = entry.map_err(io)?;
            if entry.file_type().map_err(io)?.is_file()
                && audio(&entry.path())
                && let Some(name) = entry.file_name().to_str()
                && let Some((hash, _)) = fingerprint(&target, &format!("{folder}/{name}"))?
            {
                by_hash
                    .entry(hash)
                    .or_insert_with(|| format!("{folder}/{name}"));
            }
        }
    } else {
        require(
            !target_dir.exists(),
            "unsafe_path",
            "Cannot open the destination folder",
        )?;
    }
    let mut files = Vec::new();
    let mut bytes = 0u64;
    let mut existing = 0;
    for track in names {
        let from = format!("{download}/{track}");
        let (hash, stamp) =
            fingerprint(&source, &from)?.ok_or_else(|| Error::new("source_changed", &from))?;
        let desired = format!("{folder}/{track}");
        let found = if let Some((at_name, _)) = fingerprint(&target, &desired)? {
            require(at_name == hash, "destination_conflict", desired.clone())?;
            Some(desired.clone())
        } else {
            by_hash.get(&hash).cloned()
        };
        if found.is_some() {
            existing += 1;
        } else {
            bytes += stamp["size"].as_u64().unwrap_or_default();
        }
        files.push(
            json!({"source":from,"target":found.unwrap_or(desired),"sha256":hash,"stamp":stamp}),
        );
    }
    require(
        info["free"].as_u64().is_none_or(|free| free >= bytes),
        "insufficient_space",
        "The work disk does not have enough free space",
    )?;
    let id = uid()?;
    let mut plan = json!({"id":id,"batch":name,"work":record["id"],"destination":target_dir,
        "folder":folder,"files":files,"copy_bytes":bytes,"existing":existing,"state":"review"});
    plan["digest"] = json!(sha256_hex(&canonical(&plan)));
    let _lock = writer_lock(home)?;
    catalog.set(&format!("download-batch:{id}"), &plan)?;
    Ok(plan)
}

pub fn apply(
    home: &Path,
    user_home: &Path,
    backend: &dyn Backend,
    params: &Value,
) -> Result<Value> {
    let id = text(params, "plan_id")?;
    let key = format!("download-batch:{id}");
    let _lock = writer_lock(home)?;
    let catalog = WritableCatalog::open(home)?;
    let mut plan = catalog
        .get(&key)?
        .filter(|p| p["digest"] == params["digest"])
        .ok_or_else(|| Error::new("plan_changed", "Use the recorded reviewed plan"))?;
    if plan["state"] == "completed" {
        return Ok(plan);
    }
    let source = Root::open(user_home)?;
    let record = Catalog::open(home)?.volume(text(&plan, "work")?)?;
    volumes::check(backend, &record)?;
    let target = Root::open(Path::new(text(&record, "root")?))?;
    require(
        target.path.join(text(&plan, "folder")?) == Path::new(text(&plan, "destination")?),
        "plan_changed",
        "The work path changed since review",
    )?;
    let mut transfer = Transfer::new(home, &catalog, backend, &|_, _| Ok(()));
    let files = plan["files"].as_array().cloned().unwrap_or_default();
    // Builds before 2026-12-01 moved tracks into `~/.Trash/nuun-<id>` themselves; macOS refuses that without full disk
    // access, so the app now trashes them through the system and `released` closes the batch. A track already in
    // that old folder still counts as released.
    let trash_base = format!(".Trash/nuun-{id}");
    plan["state"] = json!("applying");
    catalog.set(&key, &plan)?;
    // nu9ve-action-v1: with the caller's `progress_id` (the app's flow run), one record for the copy and the check;
    // the release to the system Trash is the app's own step after this answer.
    let disk = text(&record, "name").unwrap_or_default().to_owned();
    let mut progress = ActionProgress::new(
        &catalog,
        params["progress_id"].as_str(),
        Action::new("copy"),
        "copying",
    )?;
    progress.meter.total = plan["copy_bytes"].as_u64().unwrap_or_default();
    progress.meter.files_total = files.len();
    let mut copied_bytes = 0u64;
    let mut ready = Vec::new();
    for file in &files {
        let from = text(file, "source")?;
        let to = text(file, "target")?;
        let expected = text(file, "sha256")?;
        progress.meter.holding(from, "Downloads", &disk, "copy");
        progress.report()?;
        let trash = format!("{trash_base}/{from}");
        let current = fingerprint(&source, from)?;
        if let Some((hash, stamp)) = current {
            require(
                hash == expected && stamp == file["stamp"],
                "source_changed",
                from,
            )?;
            ready.push((from, to, expected, stamp, trash));
        } else {
            // Gone from Downloads: fine only once its verified copy is on the work disk (released earlier, by the
            // system Trash or the old folder); otherwise the track would be lost.
            let released = fingerprint(&target, to)?.is_some_and(|(hash, _)| hash == expected)
                || fingerprint(&source, &trash)
                    .ok()
                    .flatten()
                    .is_some_and(|(hash, _)| hash == expected);
            require(released, "source_changed", from)?;
        }
        let kind = if let Some((hash, _)) = fingerprint(&target, to)? {
            require(hash == expected, "destination_conflict", to)?;
            "adopted"
        } else {
            transfer.copy_many(
                &source,
                from,
                &[Target {
                    root: &target,
                    rel: to.to_owned(),
                    record: &record,
                }],
                Some(expected),
                Some(&file["stamp"]),
            )?;
            copied_bytes += file["stamp"]["size"].as_u64().unwrap_or_default();
            "copied"
        };
        progress.meter.reach(copied_bytes);
        progress.meter.finished(kind, to, &disk);
        progress.report()?;
    }
    plan["state"] = json!("verified");
    catalog.set(&key, &plan)?;
    progress.stage = "verifying";
    progress.report()?;
    let mut release = Vec::new();
    for (from, to, expected, expected_stamp, _) in ready {
        volumes::check(backend, &record)?;
        require(
            fingerprint(&target, to)?.is_some_and(|(hash, _)| hash == expected),
            "destination_conflict",
            to,
        )?;
        require(
            source.stat(from)?.as_ref().map(stamp_json) == Some(expected_stamp),
            "source_changed",
            from,
        )?;
        // Only tracks checked right now are handed to the Trash; a newly arrived or edited one stays in Downloads.
        release.push(json!({"source": from, "path": source.path.join(from), "sha256": expected}));
    }
    plan["state"] = json!("releasing");
    plan["release"] = json!(release);
    catalog.set(&key, &plan)?;
    if release.is_empty() {
        return finish(&catalog, &key, plan, &source);
    }
    Ok(plan)
}

/// After the app moved the released tracks to the Trash: every one must be gone from Downloads, then the empty batch
/// folder leaves too and the batch is complete. A track still there keeps the batch `releasing`, to apply again.
pub fn released(home: &Path, user_home: &Path, params: &Value) -> Result<Value> {
    let id = text(params, "plan_id")?;
    let key = format!("download-batch:{id}");
    let _lock = writer_lock(home)?;
    let catalog = WritableCatalog::open(home)?;
    let plan = catalog
        .get(&key)?
        .filter(|p| p["digest"] == params["digest"])
        .ok_or_else(|| Error::new("plan_changed", "Use the recorded reviewed plan"))?;
    if plan["state"] == "completed" {
        return Ok(plan);
    }
    require(
        plan["state"] == "releasing",
        "invalid_plan",
        "Apply the reviewed batch first",
    )?;
    let source = Root::open(user_home)?;
    let remaining: Vec<&str> = plan["release"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|item| item["source"].as_str())
        .filter(|from| source.stat(from).ok().flatten().is_some())
        .collect();
    require(
        remaining.is_empty(),
        "release_incomplete",
        format!("Still in Downloads: {}", remaining.join(", ")),
    )?;
    finish(&catalog, &key, plan, &source)
}

fn finish(catalog: &WritableCatalog, key: &str, mut plan: Value, source: &Root) -> Result<Value> {
    // An empty batch can disappear from Downloads. Concurrent arrivals make remove_dir fail safely.
    let download = format!("Downloads/{}", text(&plan, "batch")?);
    if let Ok((parent, name)) = source.parent(&download, false)
        && std::fs::remove_dir(parent.join(name)).is_ok()
    {
        source.sync_parent(&download)?;
    }
    plan["state"] = json!("completed");
    plan["released_to"] = json!("system_trash");
    catalog.set(key, &plan)?;
    Ok(plan)
}

pub fn history(home: &Path) -> Result<Value> {
    let rows = Catalog::open(home)?.json_rows(
        "SELECT CASE json_extract(value, '$.state')
             WHEN 'completed' THEN json_set(json_remove(value, '$.files'), '$.tracks',
                 json_array_length(value, '$.files')) ELSE value END
         FROM metadata WHERE key LIKE 'download-batch:%' AND json_extract(value, '$.state') != 'review'
         ORDER BY coalesce(json_extract(value, '$.archived'), 0), rowid DESC LIMIT 25",
        [],
    )?;
    Ok(json!(rows))
}

fn verify_batch(root: &Root, folder: &str, batch: &Value) -> Result<()> {
    for file in batch["files"].as_array().into_iter().flatten() {
        let name = Path::new(text(file, "target")?)
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or_else(|| Error::new("unsafe_path", "Invalid batch filename"))?;
        let expected = text(file, "sha256")?;
        let path = format!("{folder}/{name}");
        require(
            fingerprint(root, &path)?.is_some_and(|(hash, _)| hash == expected),
            "checksum_mismatch",
            format!("The reviewed track is missing or changed: {name}"),
        )?;
    }
    Ok(())
}

const ARCHIVE_PLAN: &str = "download-batch-archive:plan";

/// The music SSD's working folder (`mix`) and its copy on the active backup: one living collection
/// (2026-12-01, asked by the user). It goes one way, SSD → backup: only what is new or changed is copied and verified,
/// an older version moves to `_nuun/versions`, and nothing deleted on the SSD is deleted from the backup. Each finished
/// batch lands inside that folder, so the same run backs it up.
fn archive_source(
    catalog: &Catalog,
    backend: &dyn Backend,
    params: &Value,
) -> Result<std::path::PathBuf> {
    let work = catalog.volume(text(params, "work")?)?;
    require(work["role"] == "work", "invalid_role", "Choose a work disk")?;
    volumes::check(backend, &work)?;
    let prefix = crate::rules::relative(text(params, "work_folder")?)?;
    for part in prefix.split('/') {
        component(part)?;
    }
    let root = Root::open(Path::new(text(&work, "root")?))?;
    let (parent, _) = root
        .parent(&format!("{prefix}/placeholder"), false)
        .map_err(|_| {
            Error::new(
                "invalid_request",
                format!("Folder not found on the work disk: {prefix}"),
            )
        })?;
    Ok(parent)
}

/// Batches verified on the SSD whose tracks are now in the backup, by hash, become `archived`.
fn mark_archived(
    home: &Path,
    backend: &dyn Backend,
    source: &Path,
    archive: &str,
    folder: &str,
) -> Result<Vec<String>> {
    let catalog = Catalog::open(home)?;
    let volume = catalog.volume(archive)?;
    volumes::check(backend, &volume)?;
    let root = Root::open(Path::new(text(&volume, "root")?))?;
    let rows = catalog.json_rows(
        "SELECT json_object('key', key, 'batch', json(value)) FROM metadata WHERE key LIKE 'download-batch:%'
         AND json_extract(value, '$.state') = 'completed' AND coalesce(json_extract(value, '$.archived'), 0) = 0",
        [],
    )?;
    let mut marked = Vec::new();
    for row in rows {
        let (key, batch) = (text(&row, "key")?, &row["batch"]);
        let Ok(relative) = Path::new(text(batch, "destination")?).strip_prefix(source) else {
            continue;
        };
        let Some(relative) = relative.to_str() else {
            continue;
        };
        let at = if relative.is_empty() {
            folder.to_owned()
        } else {
            format!("{folder}/{relative}")
        };
        if verify_batch(&root, &at, batch).is_err() {
            continue;
        }
        let _lock = writer_lock(home)?;
        let writer = WritableCatalog::open(home)?;
        let Some(mut current) = writer.get(key)? else {
            continue;
        };
        current["archived"] = json!(true);
        current["archived_to"] = json!({"volume": volume["id"], "folder": at});
        writer.set(key, &current)?;
        marked.push(text(batch, "batch")?.to_owned());
    }
    Ok(marked)
}

/// Plans the backup of the whole working folder. Nothing new or changed: no plan is stored (it has no `digest`), and the
/// batches already in the backup are marked. A backup interrupted while applying is returned to finish it.
pub fn archive_plan(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    let catalog = Catalog::open(home)?;
    if let Some(id) = catalog
        .get(ARCHIVE_PLAN)?
        .and_then(|v| v.as_str().map(str::to_owned))
        && let Some(existing) = catalog.get(&format!("living-plan:{id}"))?
        && existing["state"] == "applying"
    {
        return Ok(existing);
    }
    let source = archive_source(&catalog, backend, params)?;
    let folder = crate::rules::relative(text(params, "folder")?)?;
    let name = Path::new(text(params, "work_folder")?)
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("mix")
        .to_owned();
    let mut plan = crate::living::plan(
        home,
        backend,
        &json!({"source": source, "folder": folder, "archive": text(params, "archive")?,
            "name": name, "batch_managed": true}),
    )?;
    if plan["digest"].is_null() {
        plan["archived"] = json!(mark_archived(
            home,
            backend,
            &source,
            text(params, "archive")?,
            folder
        )?);
        return Ok(plan);
    }
    let _lock = writer_lock(home)?;
    WritableCatalog::open(home)?.set(ARCHIVE_PLAN, &plan["id"])?;
    Ok(plan)
}

/// Applies the reviewed backup, then marks every batch whose tracks the backup now holds.
pub fn archive_apply(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    let id = text(params, "plan_id")?;
    let plan = Catalog::open(home)?
        .get(&format!("living-plan:{id}"))?
        .filter(|p| p["digest"] == params["digest"])
        .ok_or_else(|| Error::new("plan_changed", "Use the reviewed backup plan"))?;
    let (source, archive) = (
        text(&plan, "source")?.to_owned(),
        text(&plan, "archive_id")?.to_owned(),
    );
    // A completed managed plan keeps only its summary; the folder is read before applying.
    let folder = plan["folder"].as_str().map(str::to_owned);
    // The caller's `progress_id` (the app's flow run) names the living backup's record; without it, the plan id.
    let mut done = crate::living::apply(
        home,
        backend,
        &json!({"plan_id": id, "digest": params["digest"], "progress_id": params["progress_id"]}),
    )?;
    let folder = match folder {
        Some(folder) => folder,
        None => return Ok(done),
    };
    done["archived"] = json!(mark_archived(
        home,
        backend,
        Path::new(&source),
        &archive,
        &folder
    )?);
    done["folder"] = json!(folder);
    Ok(done)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::volumes::test_backend::setup;

    /// What the app does with the system Trash: the released tracks leave Downloads.
    fn to_trash(s: &crate::volumes::test_backend::Setup, applied: &Value) -> Vec<Vec<u8>> {
        let bin = s.card.join("Trash");
        std::fs::create_dir_all(&bin).unwrap();
        let mut moved = Vec::new();
        for item in applied["release"].as_array().unwrap() {
            let path = Path::new(item["path"].as_str().unwrap());
            moved.push(std::fs::read(path).unwrap());
            std::fs::rename(path, bin.join(path.file_name().unwrap())).unwrap();
        }
        moved
    }

    fn progress(s: &crate::volumes::test_backend::Setup, id: &str) -> Value {
        crate::action::progress_method(
            &Catalog::open(&s.home).unwrap(),
            &json!({"progress_id": id}),
            None,
        )
        .unwrap()
    }

    fn review(s: &crate::volumes::test_backend::Setup) -> Value {
        plan(
            &s.home,
            &s.card,
            &s.backend,
            &json!({"batch":"set","work":"EDICION","folder":"mix"}),
        )
        .unwrap()
    }

    #[test]
    fn adopts_a_renamed_track_copies_the_rest_and_archives_from_work_after_trash() {
        let s = setup();
        let downloads = Root::open(&s.card).unwrap();
        downloads
            .write_bytes("Downloads/set/original.mp3", b"first", false)
            .unwrap();
        downloads
            .write_bytes("Downloads/set/new.flac", b"second", false)
            .unwrap();
        let work = Root::open(&s.work).unwrap();
        work.write_bytes("mix/set/renamed.mp3", b"first", false)
            .unwrap();
        assert_eq!(
            discover(&s.card).unwrap(),
            json!([{"name":"set","tracks":2}])
        );
        let reviewed = review(&s);
        assert_eq!(reviewed["existing"], 1);
        assert_eq!(reviewed["copy_bytes"], 6);
        let params = json!({"plan_id":reviewed["id"],"digest":reviewed["digest"]});
        // The flow run's `progress_id`: one record for the copy and the check, closed with the call.
        let verified = crate::action::within(|| {
            apply(
                &s.home,
                &s.card,
                &s.backend,
                &json!({"plan_id":reviewed["id"],"digest":reviewed["digest"],"progress_id":"tanda-1"}),
            )
        })
        .unwrap();
        assert_eq!(verified["state"], "releasing");
        let record = progress(&s, "tanda-1");
        assert_eq!(record["state"], "complete", "{record}");
        assert_eq!(record["action"], "copy");
        assert_eq!(record["overall_total"], 6);
        assert_eq!(record["files_done"], 2);
        let kinds: Vec<_> = record["log"]
            .as_array()
            .unwrap()
            .iter()
            .map(|l| l["kind"].clone())
            .collect();
        assert!(
            kinds.contains(&json!("copied")) && kinds.contains(&json!("adopted")),
            "{kinds:?}"
        );
        assert!(!s.work.join("mix/set/original.mp3").exists());
        assert_eq!(
            std::fs::read(s.work.join("mix/set/new.flac")).unwrap(),
            b"second"
        );
        assert_eq!(
            released(&s.home, &s.card, &params).unwrap_err().code,
            "release_incomplete"
        );
        let mut moved = to_trash(&s, &verified);
        moved.sort();
        assert_eq!(moved, vec![b"first".to_vec(), b"second".to_vec()]);
        let applied = released(&s.home, &s.card, &params).unwrap();
        assert_eq!(applied["state"], "completed");
        assert!(!s.card.join("Downloads/set").exists());
        assert_eq!(
            apply(&s.home, &s.card, &s.backend, &params).unwrap(),
            applied
        );
        // Something else edited on the SSD rides along: the backup is the whole working folder.
        work.write_bytes("mix/otra/edit.wav", b"edit", false)
            .unwrap();
        // Names with `:` (Finder shows `/`) keep their name on the SSD and are backed up with `_`; one whose new name
        // is already taken stays on the SSD, listed.
        std::fs::create_dir_all(s.work.join("mix/lucho/Ambient Dance:L")).unwrap();
        std::fs::write(s.work.join("mix/lucho/Ambient Dance:L/x.mp3"), b"x").unwrap();
        std::fs::write(s.work.join("mix/lucho/a:b.mp3"), b"y").unwrap();
        std::fs::write(s.work.join("mix/lucho/c:d.mp3"), b"z").unwrap();
        std::fs::write(s.work.join("mix/lucho/c_d.mp3"), b"w").unwrap();
        let backup = archive_plan(
            &s.home,
            &s.backend,
            &json!({"work":"EDICION","work_folder":"mix","archive":"MEDIA","folder":"003_curado/mix"}),
        )
        .unwrap();
        assert_eq!(backup["new"].as_array().unwrap().len(), 6);
        assert_eq!(backup["renamed_count"], 3);
        assert_eq!(backup["unsupported"], json!(["lucho/c_d.mp3"]));
        let archived = crate::action::within(|| {
            archive_apply(
                &s.home,
                &s.backend,
                &json!({"plan_id":backup["id"], "digest":backup["digest"], "progress_id":"mix-1"}),
            )
        })
        .unwrap();
        assert_eq!(archived["archived"], json!(["set"]));
        // The living backup reports under the caller's id, not the plan's.
        let record = progress(&s, "mix-1");
        assert_eq!(record["state"], "complete", "{record}");
        assert_eq!(record["files_done"], 6);
        assert!(
            Catalog::open(&s.home)
                .unwrap()
                .get(&format!(
                    "action-progress:{}",
                    backup["id"].as_str().unwrap()
                ))
                .unwrap()
                .is_none()
        );
        assert_eq!(
            std::fs::read(s.archive.join("003_curado/mix/set/renamed.mp3")).unwrap(),
            b"first"
        );
        assert_eq!(
            std::fs::read(s.archive.join("003_curado/mix/otra/edit.wav")).unwrap(),
            b"edit"
        );
        assert_eq!(
            std::fs::read(s.archive.join("003_curado/mix/lucho/Ambient Dance_L/x.mp3")).unwrap(),
            b"x"
        );
        assert!(s.work.join("mix/lucho/a:b.mp3").is_file());
        assert!(s.archive.join("003_curado/mix/lucho/a_b.mp3").is_file());
        assert_eq!(
            std::fs::read(s.archive.join("003_curado/mix/lucho/Ambient Dance_L/x.mp3")).unwrap(),
            b"x"
        );
        assert!(s.work.join("mix/lucho/a:b.mp3").is_file());
        assert!(s.archive.join("003_curado/mix/lucho/a_b.mp3").is_file());
        assert_eq!(history(&s.home).unwrap()[0]["archived"], true);
        assert_eq!(history(&s.home).unwrap()[0]["tracks"], 2);
        // A second pass with nothing new stores no plan; a deletion on the SSD never reaches the backup.
        std::fs::remove_file(s.work.join("mix/otra/edit.wav")).unwrap();
        let again = archive_plan(
            &s.home,
            &s.backend,
            &json!({"work":"EDICION","work_folder":"mix","archive":"MEDIA","folder":"003_curado/mix"}),
        )
        .unwrap();
        assert!(
            again["digest"].is_null(),
            "{}",
            json!([again["new"], again["changed"]])
        );
        assert_eq!(again["gone_count"], 1);
        assert!(s.archive.join("003_curado/mix/otra/edit.wav").is_file());
        assert_eq!(history(&s.home).unwrap().as_array().unwrap().len(), 1);
    }

    #[test]
    fn destination_changed_after_review_keeps_every_track_in_downloads() {
        let s = setup();
        let downloads = Root::open(&s.card).unwrap();
        downloads
            .write_bytes("Downloads/set/a.mp3", b"first", false)
            .unwrap();
        downloads
            .write_bytes("Downloads/set/b.flac", b"second", false)
            .unwrap();
        let reviewed = review(&s);
        Root::open(&s.work)
            .unwrap()
            .write_bytes("mix/set/b.flac", b"conflict", false)
            .unwrap();
        let params = json!({"plan_id":reviewed["id"],"digest":reviewed["digest"]});
        assert_eq!(
            apply(&s.home, &s.card, &s.backend, &params)
                .unwrap_err()
                .code,
            "destination_conflict"
        );
        assert!(s.card.join("Downloads/set/a.mp3").is_file());
        assert!(s.card.join("Downloads/set/b.flac").is_file());
        assert!(!s.card.join(".Trash").exists());
    }

    #[test]
    fn retry_finishes_a_batch_after_only_some_tracks_reached_the_trash() {
        let s = setup();
        let downloads = Root::open(&s.card).unwrap();
        let work = Root::open(&s.work).unwrap();
        for (name, bytes) in [("a.mp3", b"one"), ("b.mp3", b"two")] {
            downloads
                .write_bytes(&format!("Downloads/set/{name}"), bytes, false)
                .unwrap();
            work.write_bytes(&format!("mix/set/{name}"), bytes, false)
                .unwrap();
        }
        let reviewed = review(&s);
        let id = reviewed["id"].as_str().unwrap();
        let trash = format!(".Trash/nuun-{id}/Downloads/set/a.mp3");
        downloads.parent(&trash, true).unwrap();
        downloads.rename_new("Downloads/set/a.mp3", &trash).unwrap();
        let params = json!({"plan_id":id,"digest":reviewed["digest"]});

        let verified = apply(&s.home, &s.card, &s.backend, &params).unwrap();
        assert_eq!(verified["state"], "releasing");
        // Only the track still in Downloads is handed over; the one in the old folder stays where it is.
        assert_eq!(to_trash(&s, &verified), vec![b"two".to_vec()]);
        assert_eq!(std::fs::read(s.card.join(&trash)).unwrap(), b"one");
        assert_eq!(
            released(&s.home, &s.card, &params).unwrap()["state"],
            "completed"
        );
        assert!(!s.card.join("Downloads/set").exists());
    }

    #[test]
    fn a_track_already_in_the_system_trash_resumes_from_its_verified_copy() {
        let s = setup();
        let downloads = Root::open(&s.card).unwrap();
        for (name, bytes) in [("a.mp3", b"one"), ("b.mp3", b"two")] {
            downloads
                .write_bytes(&format!("Downloads/set/{name}"), bytes, false)
                .unwrap();
        }
        let reviewed = review(&s);
        let params = json!({"plan_id":reviewed["id"],"digest":reviewed["digest"]});
        let verified = apply(&s.home, &s.card, &s.backend, &params).unwrap();
        // The app trashed one track and stopped before reporting it.
        let first = Path::new(verified["release"][0]["path"].as_str().unwrap()).to_path_buf();
        std::fs::remove_file(&first).unwrap();
        let again = apply(&s.home, &s.card, &s.backend, &params).unwrap();
        assert_eq!(again["release"].as_array().unwrap().len(), 1);
        to_trash(&s, &again);
        assert_eq!(
            released(&s.home, &s.card, &params).unwrap()["state"],
            "completed"
        );
    }
}
