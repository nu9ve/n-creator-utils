//! R3 (2026-12-08): the full catalog snapshots `backup_metadata` leaves on an archive
//! (`.ncreator/catalog-backups/<time>-<uid>.sqlite3` and its `.json` receipt): a retention policy applied each time a
//! new one is written, and listing, verification and restore of one whole snapshot.
//!
//! Retention keeps the newest [`KEEP_LAST`], plus the newest of each UTC day for [`KEEP_DAYS`] days and the newest
//! of each week (Monday to Sunday, UTC) for [`KEEP_WEEKS`] weeks. A file without a valid receipt is never touched:
//! it is not ours to judge. The snapshot just written and the one the catalog last recorded are always kept.
//! Restore verifies the snapshot (SHA-256 against its receipt, `PRAGMA integrity_check`, catalog schema 1) in a copy
//! inside the state folder, sets the current catalog (with its WAL) aside in `catalog-replaced/<time>-<uid>/`, and
//! only then puts the copy in its place. Nothing is deleted from the state folder.

use crate::catalog::{Catalog, WritableCatalog, writer_lock};
use crate::tree::{Root, absent};
use crate::volumes::Backend;
use nu9ve_json::{Error, Result, require};
use serde_json::{Value, json};
use std::collections::BTreeSet;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

pub const FOLDER: &str = ".ncreator/catalog-backups";
/// The newest snapshots kept whatever their dates: a catch-up can write several in one afternoon.
pub const KEEP_LAST: usize = 10;
/// One per day for a month: enough to undo a mistake noticed a few weeks later.
pub const KEEP_DAYS: i64 = 30;
/// One per week for a year: the human metadata (projects, tags, decisions) changes slowly.
pub const KEEP_WEEKS: i64 = 52;

const RECEIPT_LIMIT: usize = 16 * 1024;

pub fn policy() -> Value {
    json!({"keep_last": KEEP_LAST, "daily_days": KEEP_DAYS, "weekly_weeks": KEEP_WEEKS})
}

/// A snapshot with a valid receipt.
struct Snapshot {
    path: String,
    receipt: Value,
    at: i64,
}

fn seconds(created: &str) -> Option<i64> {
    nu9ve_time::DateTime::fromisoformat(&created.replace('Z', "+00:00"))?.timestamp()
}

fn hex64(value: &Value) -> bool {
    value
        .as_str()
        .is_some_and(|s| s.len() == 64 && s.bytes().all(|b| b.is_ascii_hexdigit()))
}

/// The snapshots of an archive with a receipt that names its own file, newest first.
fn listing(root: &Root) -> Result<Vec<Snapshot>> {
    let dir = match root.parent(&format!("{FOLDER}/x"), false) {
        Ok((dir, _)) => dir,
        Err(e) if absent(&e) => return Ok(Vec::new()),
        Err(e) => return Err(e),
    };
    let entries = match std::fs::read_dir(&dir) {
        Ok(entries) => entries,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(e) => return Err(nu9ve_volumes::fs::io_error(e, &dir)),
    };
    let mut found = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|e| nu9ve_volumes::fs::io_error(e, &dir))?;
        let name = entry.file_name().to_string_lossy().into_owned();
        let Some(file) = name.strip_suffix(".json") else {
            continue;
        };
        if name.starts_with('.') || !file.ends_with(".sqlite3") || file.contains('/') {
            continue;
        }
        let path = format!("{FOLDER}/{file}");
        let Ok(Some(raw)) =
            crate::tree::read_bytes(&root.path, &format!("{path}.json"), RECEIPT_LIMIT)
        else {
            continue;
        };
        let Ok(receipt) = serde_json::from_slice::<Value>(&raw) else {
            continue;
        };
        let at = receipt["created_at"].as_str().and_then(seconds);
        if receipt["schema"] == "nu9ve-catalog-backup/1"
            && receipt["path"] == path.as_str()
            && hex64(&receipt["sha256"])
            && let Some(at) = at
        {
            found.push(Snapshot { path, receipt, at });
        }
    }
    found.sort_by(|a, b| b.at.cmp(&a.at).then_with(|| b.path.cmp(&a.path)));
    Ok(found)
}

/// Which snapshots (times, newest first) the policy keeps at `now`.
pub(crate) fn keep(times: &[i64], now: i64) -> Vec<bool> {
    let today = now.div_euclid(86_400);
    let this_week = (today + 3).div_euclid(7); // 1970-01-01 was a Thursday: weeks start on Monday.
    let mut days = BTreeSet::new();
    let mut weeks = BTreeSet::new();
    times
        .iter()
        .enumerate()
        .map(|(index, at)| {
            let day = at.div_euclid(86_400);
            let week = (day + 3).div_euclid(7);
            let newest_of_day = days.insert(day);
            let newest_of_week = weeks.insert(week);
            index < KEEP_LAST
                || *at > now
                || (newest_of_day && today - day < KEEP_DAYS)
                || (newest_of_week && this_week - week < KEEP_WEEKS)
        })
        .collect()
}

/// Apply the policy on an archive root: remove what it does not keep, except `protect`.
pub(crate) fn prune(root: &Root, protect: &[&str], now: i64) -> Result<Value> {
    let snapshots = listing(root)?;
    let times: Vec<i64> = snapshots.iter().map(|s| s.at).collect();
    let mut removed = Vec::new();
    for (snapshot, kept) in snapshots.iter().zip(keep(&times, now)) {
        if kept || protect.contains(&snapshot.path.as_str()) {
            continue;
        }
        // The database first: a receipt without its file is listed nowhere and the next run removes it.
        match root.unlink(&snapshot.path, None) {
            Ok(()) => {}
            Err(e) if absent(&e) => {}
            Err(e) => return Err(e),
        }
        root.unlink(&format!("{}.json", snapshot.path), None)?;
        removed.push(snapshot.path.clone());
    }
    Ok(json!({"policy": policy(), "kept": snapshots.len() - removed.len(), "removed": removed}))
}

fn archive(catalog: &Catalog, backend: &dyn Backend, params: &Value) -> Result<(Value, Root)> {
    let name = params["archive"]
        .as_str()
        .ok_or_else(|| Error::new("invalid_params", "'archive'"))?;
    let record = catalog.volume(name)?;
    require(
        record["role"] == "archive",
        "invalid_role",
        "Catalog snapshots live on an archive disk",
    )?;
    crate::volumes::check(backend, &record)?;
    let root = Root::open(Path::new(record["root"].as_str().unwrap_or_default()))?;
    Ok((record, root))
}

fn find(root: &Root, params: &Value) -> Result<Snapshot> {
    let path = params["path"]
        .as_str()
        .ok_or_else(|| Error::new("invalid_params", "'path'"))?;
    listing(root)?
        .into_iter()
        .find(|s| s.path == path)
        .ok_or_else(|| Error::new("unknown_snapshot", "No catalog snapshot with that receipt"))
}

/// The `catalog_snapshots` method: an archive's snapshots, newest first, with the retention policy.
pub fn list(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    let catalog = Catalog::open(home)?;
    let (record, root) = archive(&catalog, backend, params)?;
    let last = catalog.get("last-metadata-backup")?.unwrap_or(Value::Null);
    let snapshots = listing(&root)?;
    let items: Vec<Value> = snapshots
        .iter()
        .map(|s| {
            let size = root.stat(&s.path).ok().flatten().map(|stamp| stamp.size);
            json!({"path": s.path, "created_at": s.receipt["created_at"], "sha256": s.receipt["sha256"],
                   "size": size, "last": last["path"] == s.path.as_str()})
        })
        .collect();
    Ok(json!({"archive": record["name"], "policy": policy(), "snapshots": items}))
}

/// A verified private copy of a snapshot in the state folder: SHA-256 as its receipt says, `integrity_check` ok
/// and a catalog of schema 1. The caller removes the returned folder.
fn fetch(home: &Path, root: &Root, snapshot: &Snapshot) -> Result<PathBuf> {
    let folder = home.join(format!("catalog-snapshot-{}", nu9ve_json::uid()?));
    std::fs::create_dir_all(&folder).map_err(|e| nu9ve_volumes::fs::io_error(e, &folder))?;
    let result = (|| -> Result<PathBuf> {
        let path = folder.join("catalog.sqlite3");
        let mut source = root
            .open_read(&snapshot.path)?
            .ok_or_else(|| Error::new("unknown_snapshot", "The snapshot file is missing"))?;
        let mut target =
            std::fs::File::create_new(&path).map_err(|e| nu9ve_volumes::fs::io_error(e, &path))?;
        let sha = {
            use sha2::Digest;
            let mut hasher = sha2::Sha256::new();
            let mut buffer = vec![0u8; 1 << 20];
            loop {
                let n = source
                    .read(&mut buffer)
                    .map_err(|e| nu9ve_volumes::fs::io_error(e, &path))?;
                if n == 0 {
                    break;
                }
                hasher.update(&buffer[..n]);
                target
                    .write_all(&buffer[..n])
                    .map_err(|e| nu9ve_volumes::fs::io_error(e, &path))?;
            }
            nu9ve_json::hex(&hasher.finalize())
        };
        target
            .sync_all()
            .map_err(|e| nu9ve_volumes::fs::io_error(e, &path))?;
        drop(target);
        require(
            snapshot.receipt["sha256"] == sha.as_str(),
            "checksum_mismatch",
            "The snapshot does not match its receipt's SHA-256",
        )?;
        let db = rusqlite::Connection::open_with_flags(
            &path,
            rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY | rusqlite::OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )
        .map_err(|e| Error::new("invalid_backup", e.to_string()))?;
        let check: String = db
            .query_row("PRAGMA integrity_check", [], |r| r.get(0))
            .map_err(|e| Error::new("invalid_backup", e.to_string()))?;
        require(
            check == "ok",
            "invalid_backup",
            format!("SQLite integrity check failed: {check}"),
        )?;
        let schema: Option<String> = db
            .query_row("SELECT value FROM metadata WHERE key='schema'", [], |r| {
                r.get(0)
            })
            .map_err(|e| Error::new("invalid_backup", e.to_string()))?;
        require(
            schema.as_deref() == Some("1"),
            "invalid_backup",
            "The snapshot is not a catalog of schema 1",
        )?;
        Ok(path)
    })();
    if result.is_err() {
        let _ = std::fs::remove_dir_all(&folder);
    }
    result
}

/// The `catalog_snapshot_verify` method: SHA-256 and SQLite integrity of one snapshot, read in a private copy.
pub fn verify(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    let catalog = Catalog::open(home)?;
    let (_, root) = archive(&catalog, backend, params)?;
    drop(catalog);
    let snapshot = find(&root, params)?;
    let copy = fetch(home, &root, &snapshot)?;
    if let Some(folder) = copy.parent() {
        let _ = std::fs::remove_dir_all(folder);
    }
    Ok(
        json!({"state": "verified", "path": snapshot.path, "created_at": snapshot.receipt["created_at"],
              "sha256": snapshot.receipt["sha256"], "integrity": "ok"}),
    )
}

/// The `catalog_snapshot_restore` method (`confirm: true` required): the whole catalog becomes the snapshot; the
/// current one, with its WAL, is set aside first and returned as `set_aside`.
pub fn restore(home: &Path, backend: &dyn Backend, params: &Value) -> Result<Value> {
    require(
        params["confirm"] == true,
        "confirmation_required",
        "Restoring replaces the whole catalog; confirm it explicitly",
    )?;
    let _lock = writer_lock(home)?;
    let catalog = Catalog::open(home)?;
    let (_, root) = archive(&catalog, backend, params)?;
    drop(catalog);
    let snapshot = find(&root, params)?;
    let copy = fetch(home, &root, &snapshot)?;
    let staging = copy.parent().map(Path::to_path_buf).unwrap_or_default();
    let result = (|| -> Result<Value> {
        // Fold the WAL into the main file so what is set aside is one complete database.
        {
            let current = WritableCatalog::open(home)?;
            current
                .db()
                .execute_batch("PRAGMA wal_checkpoint(TRUNCATE);")
                .map_err(|e| Error::new("catalog_unavailable", e.to_string()))?;
        }
        let stamp = nu9ve_time::now_utc().replace(':', "-");
        let aside = home
            .join("catalog-replaced")
            .join(format!("{stamp}-{}", nu9ve_json::uid()?));
        std::fs::create_dir_all(&aside).map_err(|e| nu9ve_volumes::fs::io_error(e, &aside))?;
        let names = [
            "catalog.sqlite3",
            "catalog.sqlite3-wal",
            "catalog.sqlite3-shm",
        ];
        let mut moved = Vec::new();
        for name in names {
            let from = home.join(name);
            if from.exists() {
                std::fs::rename(&from, aside.join(name))
                    .map_err(|e| nu9ve_volumes::fs::io_error(e, &from))?;
                moved.push(name);
            }
        }
        let target = home.join("catalog.sqlite3");
        if let Err(e) = std::fs::rename(&copy, &target) {
            for name in moved.iter().rev() {
                let _ = std::fs::rename(aside.join(name), home.join(name));
            }
            return Err(nu9ve_volumes::fs::io_error(e, &target));
        }
        let _ = nu9ve_volumes::fs::sync_dir(home);
        let set_aside = aside.to_string_lossy().into_owned();
        let restored = json!({"from": snapshot.path, "created_at": snapshot.receipt["created_at"],
                              "sha256": snapshot.receipt["sha256"], "set_aside": set_aside,
                              "restored_at": nu9ve_time::now_utc()});
        WritableCatalog::open(home)?.set("catalog-restored", &restored)?;
        Ok(
            json!({"state": "restored", "path": snapshot.path, "created_at": snapshot.receipt["created_at"],
                  "set_aside": set_aside}),
        )
    })();
    let _ = std::fs::remove_dir_all(&staging);
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::volumes::test_backend::{Setup, setup};

    const DAY: i64 = 86_400;

    fn backup(s: &Setup) -> Value {
        crate::units_map::backup_metadata(&s.home, &s.backend, "MEDIA").unwrap()
    }

    fn listed(s: &Setup) -> Vec<Value> {
        list(&s.home, &s.backend, &json!({"archive": "MEDIA"})).unwrap()["snapshots"]
            .as_array()
            .unwrap()
            .clone()
    }

    #[test]
    fn retention_keeps_the_last_ten_one_per_day_for_a_month_and_one_per_week_for_a_year() {
        let now = 1_765_062_000; // 2025-12-06 23:00 UTC, a Saturday.
        // Twelve today (one per hour back), then two per day for 400 days.
        let mut times: Vec<i64> = (0..12).map(|h| now - h * 3600).collect();
        for day in 1..400 {
            times.push(now - day * DAY);
            times.push(now - day * DAY - 60);
        }
        times.sort_by(|a, b| b.cmp(a));
        let kept = keep(&times, now);
        let kept_times: Vec<i64> = times
            .iter()
            .zip(&kept)
            .filter(|(_, k)| **k)
            .map(|(t, _)| *t)
            .collect();
        assert!(kept[..KEEP_LAST].iter().all(|k| *k));
        // The 11th and 12th of today are not the newest of their day: dropped.
        assert!(!kept[10] && !kept[11]);
        // Exactly one per day for the days inside the month window, never the older of a pair.
        for day in 1..KEEP_DAYS {
            assert!(kept_times.contains(&(now - day * DAY)));
            assert!(!kept_times.contains(&(now - day * DAY - 60)));
        }
        // Past a year, nothing.
        assert!(
            kept_times
                .iter()
                .all(|t| (now - t) / DAY < 7 * KEEP_WEEKS + 7)
        );
        // Between a month and a year, at most one per week.
        let weeks: Vec<i64> = kept_times
            .iter()
            .filter(|t| (now - **t) / DAY >= KEEP_DAYS)
            .map(|t| (t.div_euclid(DAY) + 3).div_euclid(7))
            .collect();
        let unique: BTreeSet<_> = weeks.iter().collect();
        assert_eq!(weeks.len(), unique.len());
        assert!(weeks.len() >= 40);
        // A future-dated snapshot (a wrong clock) is never removed.
        assert!(keep(&[now + DAY], now)[0]);
    }

    #[test]
    fn a_new_backup_prunes_by_policy_but_never_touches_foreign_files() {
        let s = setup();
        let first = backup(&s);
        let folder = s.archive.join(FOLDER);
        // Twelve old copies of it, a year and a half ago, a day apart, and a file without receipt.
        let bytes = std::fs::read(s.archive.join(first["path"].as_str().unwrap())).unwrap();
        for day in 0..12 {
            let name = format!("2024-06-{:02}T10-00-00Z-old{day}.sqlite3", day + 1);
            std::fs::write(folder.join(&name), &bytes).unwrap();
            let mut receipt = first.clone();
            receipt["path"] = json!(format!("{FOLDER}/{name}"));
            receipt["created_at"] = json!(format!("2024-06-{:02}T10:00:00Z", day + 1));
            std::fs::write(folder.join(format!("{name}.json")), receipt.to_string()).unwrap();
        }
        std::fs::write(folder.join("hecho-a-mano.sqlite3"), b"x").unwrap();
        assert_eq!(listed(&s).len(), 13);
        let second = backup(&s);
        // 14 snapshots: the 10 newest stay, the 4 oldest (past a year) leave; the two real ones stay.
        assert_eq!(second["retention"]["removed"].as_array().unwrap().len(), 4);
        let left = listed(&s);
        assert_eq!(left.len(), 10);
        assert_eq!(left[0]["path"], second["path"]);
        assert_eq!(left[0]["last"], true);
        assert!(left.iter().any(|v| v["path"] == first["path"]));
        assert!(folder.join("hecho-a-mano.sqlite3").exists());
        assert!(!folder.join("2024-06-01T10-00-00Z-old0.sqlite3").exists());
        assert!(
            !folder
                .join("2024-06-01T10-00-00Z-old0.sqlite3.json")
                .exists()
        );
    }

    #[test]
    fn verify_checks_the_hash_and_restore_sets_the_current_catalog_aside() {
        let s = setup();
        WritableCatalog::open(&s.home)
            .unwrap()
            .set("before", &json!(1))
            .unwrap();
        let snapshot = backup(&s);
        let path = snapshot["path"].as_str().unwrap().to_owned();
        WritableCatalog::open(&s.home)
            .unwrap()
            .set("after", &json!(2))
            .unwrap();
        let args = json!({"archive": "MEDIA", "path": path});
        assert_eq!(
            verify(&s.home, &s.backend, &args).unwrap()["state"],
            "verified"
        );
        assert_eq!(
            restore(&s.home, &s.backend, &args).unwrap_err().code,
            "confirmation_required"
        );
        // A busy writer refuses the restore.
        {
            let _busy = writer_lock(&s.home).unwrap();
            let mut confirmed = args.clone();
            confirmed["confirm"] = json!(true);
            assert_eq!(
                restore(&s.home, &s.backend, &confirmed).unwrap_err().code,
                "job_busy"
            );
        }
        let mut confirmed = args.clone();
        confirmed["confirm"] = json!(true);
        let restored = restore(&s.home, &s.backend, &confirmed).unwrap();
        assert_eq!(restored["state"], "restored");
        let catalog = Catalog::open(&s.home).unwrap();
        assert_eq!(catalog.get("before").unwrap(), Some(json!(1)));
        assert_eq!(catalog.get("after").unwrap(), None);
        assert_eq!(
            catalog.get("catalog-restored").unwrap().unwrap()["from"],
            path
        );
        let aside = PathBuf::from(restored["set_aside"].as_str().unwrap());
        let old = Catalog::open(&aside).unwrap();
        assert_eq!(old.get("after").unwrap(), Some(json!(2)));
        // No staging copy is left behind.
        let staging = std::fs::read_dir(&s.home)
            .unwrap()
            .flatten()
            .filter(|e| {
                e.file_name()
                    .to_string_lossy()
                    .starts_with("catalog-snapshot-")
            })
            .count();
        assert_eq!(staging, 0);

        // A snapshot whose bytes changed is refused by verify and by restore, and nothing moves.
        let file = s.archive.join(&path);
        let mut bytes = std::fs::read(&file).unwrap();
        let last = bytes.len() - 1;
        bytes[last] ^= 0xff;
        std::fs::write(&file, &bytes).unwrap();
        assert_eq!(
            verify(&s.home, &s.backend, &args).unwrap_err().code,
            "checksum_mismatch"
        );
        assert_eq!(
            restore(&s.home, &s.backend, &confirmed).unwrap_err().code,
            "checksum_mismatch"
        );
        assert_eq!(
            Catalog::open(&s.home)
                .unwrap()
                .get("catalog-restored")
                .unwrap()
                .unwrap()["from"],
            path
        );
        assert_eq!(
            verify(
                &s.home,
                &s.backend,
                &json!({"archive": "MEDIA", "path": format!("{FOLDER}/nope.sqlite3")})
            )
            .unwrap_err()
            .code,
            "unknown_snapshot"
        );
    }
}
