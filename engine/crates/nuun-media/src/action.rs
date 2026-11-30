//! The record of a long action (`nu9ve-action-v1`, vendor/nu9ve-core/contracts/nu9ve-action-v1.md) in the catalog's
//! `metadata`, under `action-progress:<id>` (closeout, `closure-progress:<id>`).
//!
//! The rules come from the core's `nu9ve-progress` (open, apply, finish, may_start, close_abandoned, expired, the
//! throttle and the heartbeat); [`CatalogStore`] is its `Store` over the catalog. Stay here: [`within`], the
//! `closure-progress:` alias, [`common_stage`] and this engine's texts.
//!
//! An engine call is one action per `progress_id`. Its first [`ActionProgress`] opens the record (`running`), and
//! later ones in the same call, such as each collection of a conversations backup or the release after a closeout,
//! continue it without moving the bar back. [`within`] wraps the engine call and closes every action it opened with
//! the call's result: `complete` (with its warnings), `failed` or `cancelled`. While the action runs, a thread with its
//! own connection moves `updated_at` every few seconds (the heartbeat, §3.3), also during steps that report nothing.
//! A `running` record without a beat for more than a minute lost its process: it is closed as `failed` (decision of
//! the user, 2026-11-27), never replaced in silence. The closed record stays (§2) until the same id runs again or
//! [`prune`] retires it a day later.

use crate::catalog::WritableCatalog;
use crate::transfer::Meter;
use nu9ve_json::{Error, Result, require};
use nu9ve_progress::{End, Heartbeat, Measure, Start, Store, Throttle};
use rusqlite::{Connection, OptionalExtension};
use serde_json::{Value, json};
use std::cell::RefCell;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

pub use nu9ve_progress::{CONTRACT, valid_id};
pub(crate) const PREFIX: &str = "action-progress:";
pub(crate) const CLOSURE_PREFIX: &str = "closure-progress:";
/// The message of a record closed because its process is gone; this engine's texts are English.
const ABANDONED: &str = "The action stopped: its process is gone.";

/// The verb, whether it can be cancelled and whether a failure resumes where it stopped (a journaled apply) or
/// starts again (a plan), given by the step that opens the action.
#[derive(Clone, Copy)]
pub(crate) struct Action {
    pub verb: &'static str,
    pub cancellable: bool,
    pub resumable: bool,
}

impl Action {
    pub(crate) const fn new(verb: &'static str) -> Self {
        Self {
            verb,
            cancellable: false,
            resumable: true,
        }
    }

    pub(crate) const fn cancellable(verb: &'static str) -> Self {
        Self {
            verb,
            cancellable: true,
            resumable: true,
        }
    }

    /// Reviewing what an action would do: after a failure it is planned again.
    pub(crate) const fn planning(verb: &'static str) -> Self {
        Self {
            verb,
            cancellable: false,
            resumable: false,
        }
    }
}

/// §2 `action_progress`: the record of `progress_id`, or `state: unknown` when there is none.
///
/// `legacy` is the parameter of the method this one replaces (`plan_id` for the `closure_progress` alias, §2),
/// accepted alone in place of `progress_id`. Closures keep their record under `closure-progress:`, read after
/// `action-progress:`. A `running` record whose process is gone reads as the `failed` record it will be stored
/// as when the next action prunes.
pub fn progress_method(
    catalog: &crate::catalog::Catalog,
    params: &Value,
    legacy: Option<&str>,
) -> Result<Value> {
    let invalid = || Error::new("invalid_params", "action_progress takes one progress_id.");
    let fields = params.as_object().ok_or_else(invalid)?;
    let old = legacy.and_then(|name| fields.get(name));
    let id = match (fields.get("progress_id"), old, fields.len()) {
        (Some(id), None, 1) | (None, Some(id), 1) => id.as_str().ok_or_else(invalid)?,
        _ => return Err(invalid()),
    };
    require(
        valid_id(id),
        "invalid_params",
        "progress_id does not follow the nu9ve-action/1 pattern.",
    )?;
    for prefix in [PREFIX, CLOSURE_PREFIX] {
        if let Some(record) = catalog.get(&format!("{prefix}{id}"))? {
            let now = nu9ve_progress::now_utc();
            return Ok(
                nu9ve_progress::close_abandoned(&record, &now, None, Some(ABANDONED))
                    .unwrap_or(record),
            );
        }
    }
    Ok(nu9ve_progress::unknown(id))
}

/// §3.2: this engine's step names in the common vocabulary, or under `nuun.`.
pub(crate) fn common_stage(stage: &str) -> String {
    let stage = match stage {
        "preparing" | "listing" | "scanning" | "reviewing" | "copying" | "verifying"
        | "rendering" | "analyzing" | "releasing" | "writing" | "finishing" => stage.to_owned(),
        "listing_source" => "listing".to_owned(),
        "indexing_archive" => "scanning".to_owned(),
        "review_inventory" | "review_final" => "reviewing".to_owned(),
        "delivering_work" | "copying_finals" | "copying_transcripts" => "copying".to_owned(),
        "hashing_source" | "verifying_archive" => "verifying".to_owned(),
        "releasing_originals" | "cleaning" => "releasing".to_owned(),
        "complete" | "completed" | "release_complete" => "finishing".to_owned(),
        other => format!("nuun.{other}"),
    };
    // A step name outside the pattern never stops an action: it reads as a step of nüün's own.
    if nu9ve_progress::valid_stage(&stage) {
        stage
    } else {
        "nuun.step".to_owned()
    }
}

fn sql(error: rusqlite::Error) -> Error {
    Error::new("catalog_unavailable", error.to_string())
}

fn refused(code: &str) -> Error {
    Error::new("internal_error", format!("action record: {code}"))
}

fn read(db: &Connection, key: &str) -> Result<Option<(String, Value)>> {
    let raw: Option<String> = db
        .query_row("SELECT value FROM metadata WHERE key=?", [key], |row| {
            row.get(0)
        })
        .optional()
        .map_err(sql)?;
    Ok(raw.and_then(|text| {
        let value = serde_json::from_str(&text).ok()?;
        Some((text, value))
    }))
}

fn canonical(value: &Value) -> String {
    String::from_utf8(nu9ve_json::canonical(value)).unwrap_or_default()
}

fn write(db: &Connection, key: &str, value: &Value) -> Result<()> {
    db.execute(
        "INSERT OR REPLACE INTO metadata VALUES(?,?)",
        (key, canonical(value)),
    )
    .map_err(sql)?;
    Ok(())
}

fn io(error: Error) -> std::io::Error {
    std::io::Error::other(format!("{}: {}", error.code, error.message))
}

/// `nu9ve-progress`'s `Store` over the catalog: one row of `metadata` per record, under `prefix<id>`, with its own
/// connection so the heartbeat's thread can use it while a step writes through the catalog's.
pub(crate) struct CatalogStore {
    db: Mutex<Connection>,
    prefix: &'static str,
}

impl CatalogStore {
    pub(crate) fn open(path: &Path, prefix: &'static str, busy: Duration) -> Result<Self> {
        let db = Connection::open(path).map_err(sql)?;
        db.busy_timeout(busy).map_err(sql)?;
        Ok(Self {
            db: Mutex::new(db),
            prefix,
        })
    }

    fn with<T>(&self, run: impl FnOnce(&Connection) -> Result<T>) -> std::io::Result<T> {
        let db = self
            .db
            .lock()
            .map_err(|_| std::io::Error::other("catalog store poisoned"))?;
        run(&db).map_err(io)
    }
}

impl Store for CatalogStore {
    fn load(&self, progress_id: &str) -> std::io::Result<Option<Value>> {
        let key = format!("{}{progress_id}", self.prefix);
        self.with(|db| Ok(read(db, &key)?.map(|(_, record)| record)))
    }

    fn save(&self, progress_id: &str, record: &Value) -> std::io::Result<()> {
        let key = format!("{}{progress_id}", self.prefix);
        self.with(|db| write(db, &key, record))
    }

    /// The beat as a conditional `UPDATE`: it moves `updated_at` only if the row is still the one it read, so a
    /// step that wrote in between wins and the beat tries again at the next one.
    fn touch(&self, progress_id: &str, now: &str) -> std::io::Result<bool> {
        let key = format!("{}{progress_id}", self.prefix);
        self.with(|db| {
            let Some((before, mut record)) = read(db, &key)? else {
                return Ok(false);
            };
            if !nu9ve_progress::is_running(&record) {
                return Ok(false);
            }
            let newer = match (
                record["updated_at"]
                    .as_str()
                    .and_then(nu9ve_progress::instant_seconds),
                nu9ve_progress::instant_seconds(now),
            ) {
                (Some(then), Some(at)) => at > then,
                _ => true,
            };
            if newer {
                record["updated_at"] = json!(now);
                // Losing to a step's write (or a busy catalog) is fine: the step's write is newer.
                let _ = db.execute(
                    "UPDATE metadata SET value=? WHERE key=? AND value=?",
                    (canonical(&record), key.as_str(), before),
                );
            }
            Ok(true)
        })
    }
}

/// Close the `running` records whose process is gone as `failed`, and retire closed records a day old.
pub(crate) fn prune(db: &Connection) -> Result<()> {
    let mut statement = db
        .prepare(
            "SELECT key, value FROM metadata WHERE substr(key, 1, 16)='action-progress:' \
             OR substr(key, 1, 17)='closure-progress:'",
        )
        .map_err(sql)?;
    let rows: Vec<(String, Value)> = statement
        .query_map([], |row| {
            Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
        })
        .map_err(sql)?
        .filter_map(|row| row.ok())
        .filter_map(|(key, text)| Some((key, serde_json::from_str(&text).ok()?)))
        .collect();
    let now = nu9ve_progress::now_utc();
    for (key, record) in rows {
        if nu9ve_progress::expired(&record, &now, nu9ve_progress::KEEP_SECONDS) {
            db.execute("DELETE FROM metadata WHERE key=?", [key])
                .map_err(sql)?;
        } else if let Some(closed) =
            nu9ve_progress::close_abandoned(&record, &now, None, Some(ABANDONED))
        {
            write(db, &key, &closed)?;
        }
    }
    Ok(())
}

/// An action this thread opened in the current engine call.
struct Open {
    path: PathBuf,
    key: String,
    prefix: &'static str,
    id: String,
    resumable: bool,
    beat: Option<Heartbeat>,
}

impl Open {
    fn stop(&mut self) {
        if let Some(beat) = self.beat.take() {
            beat.stop();
        }
    }
}

impl Drop for Open {
    fn drop(&mut self) {
        self.stop();
    }
}

thread_local! {
    static OPEN: RefCell<Vec<Open>> = const { RefCell::new(Vec::new()) };
    static INGEST: RefCell<Option<String>> = const { RefCell::new(None) };
}

/// Run an ingest whose card transfer reports under `progress_id` (the job keeps its own `progress:<job>`).
pub(crate) fn with_ingest<T>(progress_id: Option<&str>, run: impl FnOnce() -> T) -> T {
    let previous =
        INGEST.with(|id| id.replace(progress_id.filter(|id| !id.is_empty()).map(str::to_owned)));
    let result = run();
    INGEST.with(|id| *id.borrow_mut() = previous);
    result
}

pub(crate) fn ingest_id() -> Option<String> {
    INGEST.with(|id| id.borrow().clone())
}

fn is_open(path: &Path, key: &str) -> bool {
    OPEN.with(|open| {
        open.borrow()
            .iter()
            .any(|item| item.path == path && item.key == key)
    })
}

/// Run one engine call; every action it opened is closed with its result. A failure to write the closing record
/// never hides the call's own answer.
pub fn within(call: impl FnOnce() -> Result<Value>) -> Result<Value> {
    let start = OPEN.with(|open| open.borrow().len());
    let result = call();
    let opened: Vec<Open> = OPEN.with(|open| open.borrow_mut().drain(start..).collect());
    for mut item in opened {
        item.stop();
        let _ = close(&item, &result);
    }
    result
}

fn human_bytes(bytes: u64) -> String {
    const UNITS: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    let mut value = bytes as f64;
    let mut unit = 0;
    while value >= 1000.0 && unit + 1 < UNITS.len() {
        value /= 1000.0;
        unit += 1;
    }
    if unit == 0 {
        format!("{bytes} B")
    } else {
        format!("{value:.1} {}", UNITS[unit])
    }
}

fn amount(record: &Value) -> String {
    let files = record["files_done"].as_u64().unwrap_or(0);
    let files = if files == 1 {
        "1 file".to_owned()
    } else {
        format!("{files} files")
    };
    match record["overall_done"].as_u64() {
        Some(bytes) if bytes > 0 && record["unit"] == "bytes" => {
            format!("{files}, {}", human_bytes(bytes))
        }
        _ => files,
    }
}

fn cut(text: &str, limit: usize) -> String {
    text.chars().take(limit).collect()
}

/// What a completed call left pending, from its answer (§3.4): changed files, a working copy or a metadata backup
/// that did not happen.
pub(crate) fn warnings(answer: &Value) -> Vec<Value> {
    let mut found = Vec::new();
    let mut changed = answer["result"]["changed_since_review"]
        .as_u64()
        .unwrap_or(0);
    for entry in answer["results"].as_array().into_iter().flatten() {
        changed += entry["result"]["changed_since_review"]
            .as_u64()
            .unwrap_or(0);
        if entry["working"]["state"] == "failed" {
            found.push(
                json!({"code": "working_copy_failed", "message": cut(&format!(
                "The working copy of {} did not happen: {}",
                entry["collection"].as_str().unwrap_or("a collection"),
                entry["working"]["message"].as_str().unwrap_or_default()), 500)}),
            );
        }
    }
    if changed > 0 {
        found.insert(0, json!({"code": "changed_during_copy", "message": format!(
            "{changed} file{} changed during the copy: {} in the next backup",
            if changed == 1 { "" } else { "s" }, if changed == 1 { "it goes" } else { "they go" })}));
    }
    if let Some(message) = answer["metadata_backup_error"].as_str() {
        found.push(json!({"code": "metadata_backup_failed",
            "message": cut(&format!("The catalog backup did not happen: {message}"), 500)}));
    }
    if answer["units_map"] == "failed" {
        found.push(json!({"code": "units_map_failed", "message": cut(&format!(
            "The missions map was not written: {}", answer["units_map_error"].as_str().unwrap_or_default()), 500)}));
    }
    found.truncate(20);
    found
}

fn close(item: &Open, result: &Result<Value>) -> Result<()> {
    let store = CatalogStore::open(&item.path, item.prefix, Duration::from_secs(15))?;
    let Some(record) = store.load(&item.id).map_err(|e| refused(&e.to_string()))? else {
        return Ok(());
    };
    if !nu9ve_progress::is_running(&record) {
        return Ok(());
    }
    let did = record["files_done"].as_u64().unwrap_or(0) > 0;
    let now = nu9ve_progress::now_utc();
    let closed = match result {
        Ok(answer) => {
            // The summary counts what the close reaches: the whole action.
            let mut whole = record.clone();
            if let Some(total) = record["overall_total"].as_u64().filter(|t| *t > 0) {
                whole["overall_done"] = json!(total);
            }
            let summary = format!("Done: {}.", amount(&whole));
            nu9ve_progress::finish(
                &record,
                &End::Complete {
                    summary: &summary,
                    warnings: warnings(answer),
                    receipt: None,
                },
                &now,
            )
        }
        Err(error) if error.code == "cancelled" => {
            let summary = if did {
                format!("Cancelled after {}.", amount(&record))
            } else {
                "Cancelled before any file was done.".to_owned()
            };
            nu9ve_progress::finish(
                &record,
                &End::Cancelled {
                    summary: Some(&summary),
                    resumable: item.resumable,
                },
                &now,
            )
        }
        Err(error) => {
            let summary = did.then(|| format!("Done before the error: {}.", amount(&record)));
            let failed = |code: &str| {
                nu9ve_progress::finish(
                    &record,
                    &End::Failed {
                        code,
                        message: if error.message.is_empty() {
                            "The action failed."
                        } else {
                            &error.message
                        },
                        resumable: item.resumable,
                        summary: summary.as_deref(),
                    },
                    &now,
                )
            };
            // A code outside the contract's pattern still closes the record.
            failed(&error.code).or_else(|_| failed("internal_error"))
        }
    }
    .map_err(refused)?;
    store
        .save(&item.id, &closed)
        .map_err(|e| refused(&e.to_string()))
}

impl Meter {
    /// This step's measure for `nu9ve-progress`: the counts it knows, its file and its log. An unknown file count
    /// is left out, never written as 0.
    pub(crate) fn measure(&self, stage: &str) -> Measure {
        let files_total = (self.files_total > 0).then_some(self.files_total as u64);
        Measure {
            done: self.done(),
            total: (self.total > 0).then_some(self.total),
            stage: Some(common_stage(stage)),
            files_done: (files_total.is_some() || self.files_done > 0)
                .then_some(self.files_done as u64),
            files_total,
            current: Some(if self.current.is_empty() {
                Value::Null
            } else {
                Value::Object(self.current.clone())
            }),
            phase: None,
            step: None,
            log: Some(self.log.clone()),
        }
    }
}

/// One step's view of an action: it opens the record when this call has not, otherwise it continues it.
pub(crate) struct ActionProgress<'a> {
    catalog: &'a WritableCatalog,
    key: Option<String>,
    pub(crate) meter: Meter,
    pub(crate) stage: &'static str,
    closure: bool,
    throttle: Throttle,
    /// The files finished at the last write: a newly finished one always goes in (`Throttle::force`).
    files_written: usize,
}

impl<'a> ActionProgress<'a> {
    pub(crate) fn new(
        catalog: &'a WritableCatalog,
        id: Option<&str>,
        action: Action,
        stage: &'static str,
    ) -> Result<Self> {
        Self::with_prefix(catalog, id, action, stage, false)
    }

    /// A closeout's record, read by `closure_progress` (it also counts `nuun_released_files`).
    pub(crate) fn closure(
        catalog: &'a WritableCatalog,
        id: Option<&str>,
        action: Action,
        stage: &'static str,
    ) -> Result<Self> {
        Self::with_prefix(catalog, id, action, stage, true)
    }

    fn with_prefix(
        catalog: &'a WritableCatalog,
        id: Option<&str>,
        action: Action,
        stage: &'static str,
        closure: bool,
    ) -> Result<Self> {
        let id = id.filter(|id| !id.is_empty());
        let prefix = if closure { CLOSURE_PREFIX } else { PREFIX };
        let mut progress = Self {
            catalog,
            key: id.map(|id| format!("{prefix}{id}")),
            meter: Meter::default(),
            stage,
            closure,
            throttle: Throttle::default(),
            files_written: 0,
        };
        if let (Some(id), Some(key)) = (id, progress.key.clone()) {
            progress.open(id, &key, prefix, action)?;
        }
        Ok(progress)
    }

    fn open(&mut self, id: &str, key: &str, prefix: &'static str, action: Action) -> Result<()> {
        let db = self.catalog.db();
        let path = PathBuf::from(db.path().unwrap_or_default());
        if is_open(&path, key) {
            // A later step of the same action: the log goes on where the previous step left it.
            if let Some((_, record)) = read(db, key)? {
                self.meter.log = record["log"].as_array().cloned().unwrap_or_default();
            }
            return Ok(());
        }
        require(
            valid_id(id),
            "invalid_params",
            "'progress_id' must match ^[a-z0-9][a-z0-9._:-]{0,127}$",
        )?;
        let now = nu9ve_progress::now_utc();
        let existing = read(db, key)?.map(|(_, record)| record);
        if nu9ve_progress::may_start(existing.as_ref(), &now, None).is_err() {
            return Err(Error::new(
                "action_running",
                format!("An action with progress_id {id} is still running"),
            ));
        }
        // An abandoned record is closed as failed (prune) before this action takes its id.
        prune(db)?;
        let stage = common_stage(self.stage);
        let mut start = Start::new(id, action.verb, &stage, "bytes");
        start.cancellable = action.cancellable;
        let mut record = nu9ve_progress::open(&start, &now).map_err(refused)?;
        if self.closure {
            record["nuun_released_files"] = json!(0);
        }
        write(db, key, &record)?;
        let store = CatalogStore::open(&path, prefix, Duration::from_secs(1))?;
        let beat = Heartbeat::start(Arc::new(store), id.to_owned(), nu9ve_progress::HEARTBEAT);
        OPEN.with(|open| {
            open.borrow_mut().push(Open {
                path,
                key: key.to_owned(),
                prefix,
                id: id.to_owned(),
                resumable: action.resumable,
                beat: Some(beat),
            })
        });
        Ok(())
    }

    /// Write this step's measure into the action's record: at most 4 times a second (§3.3), always on a new
    /// stage or a finished file, and what was held back when the step ends. The fraction never goes back, and
    /// 100 % waits for the close.
    pub(crate) fn report(&mut self) -> Result<()> {
        if self.key.is_none() {
            return Ok(());
        }
        if self.meter.files_done > self.files_written {
            self.throttle.force();
        }
        let stage = common_stage(self.stage);
        if !self.throttle.admit(&stage, Instant::now()) {
            return Ok(());
        }
        self.write()
    }

    fn write(&mut self) -> Result<()> {
        let Some(key) = &self.key else {
            return Ok(());
        };
        let db = self.catalog.db();
        let Some((_, record)) = read(db, key)? else {
            return Ok(());
        };
        let now = nu9ve_progress::now_utc();
        let mut next = match nu9ve_progress::apply(&record, &self.meter.measure(self.stage), &now) {
            Ok(next) => next,
            Err("not_running") => return Ok(()),
            Err(code) => return Err(refused(code)),
        };
        if self.closure {
            let released = if matches!(
                self.stage,
                "releasing_originals" | "metadata_backup_after" | "release_complete"
            ) {
                self.meter.files_done
            } else {
                0
            };
            next["nuun_released_files"] = json!(released);
        }
        write(db, key, &next)?;
        self.files_written = self.meter.files_done;
        Ok(())
    }
}

impl Drop for ActionProgress<'_> {
    /// The step ends before the close: the measure the throttle held back goes in now.
    fn drop(&mut self) {
        if self.throttle.flush() {
            let _ = self.write();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn catalog() -> (tempfile::TempDir, WritableCatalog) {
        let dir = tempfile::tempdir().unwrap();
        let catalog = WritableCatalog::open(dir.path()).unwrap();
        (dir, catalog)
    }

    fn record(catalog: &WritableCatalog, key: &str) -> Value {
        catalog.get(key).unwrap().unwrap()
    }

    #[test]
    fn ids_follow_the_contract_pattern() {
        for id in [
            "a",
            "conversations-now",
            "ingreso-2026-11-26-1",
            "x:y.z_w",
            "0f3c",
        ] {
            assert!(valid_id(id), "{id}");
        }
        for id in ["", "A", "-a", "a b", "ñ", &"a".repeat(129)] {
            assert!(!valid_id(id), "{id}");
        }
    }

    #[test]
    fn the_reader_serves_records_closures_and_unknown_ids() {
        let (dir, writable) = catalog();
        writable
            .set("action-progress:a-1", &json!({"state": "running"}))
            .unwrap();
        writable
            .set("closure-progress:p-1", &json!({"state": "complete"}))
            .unwrap();
        let catalog = crate::catalog::Catalog::open(dir.path()).unwrap();
        let read = |params: Value, legacy| progress_method(&catalog, &params, legacy);
        assert_eq!(
            read(json!({"progress_id": "a-1"}), None).unwrap()["state"],
            "running"
        );
        assert_eq!(
            read(json!({"plan_id": "p-1"}), Some("plan_id")).unwrap()["state"],
            "complete"
        );
        assert_eq!(
            read(json!({"progress_id": "p-1"}), None).unwrap()["state"],
            "complete"
        );
        assert_eq!(
            read(json!({"progress_id": "nope"}), None).unwrap(),
            json!({"contract": CONTRACT, "progress_id": "nope", "state": "unknown"})
        );
        for params in [
            json!({}),
            json!([]),
            json!({"id": "a-1"}),
            json!({"progress_id": "a-1", "id": "a-1"}),
            json!({"progress_id": "a-1", "verbose": true}),
            json!({"plan_id": "p-1"}),
            json!({"progress_id": "A-1"}),
            json!({"progress_id": 7}),
        ] {
            assert_eq!(
                read(params.clone(), None).unwrap_err().code,
                "invalid_params",
                "{params}"
            );
        }
    }

    #[test]
    fn stages_are_common_or_prefixed() {
        assert_eq!(common_stage("listing_source"), "listing");
        assert_eq!(common_stage("verifying_archive"), "verifying");
        assert_eq!(common_stage("release_complete"), "finishing");
        assert_eq!(common_stage("relinking"), "nuun.relinking");
        assert_eq!(
            common_stage("metadata_backup_after"),
            "nuun.metadata_backup_after"
        );
    }

    #[test]
    fn a_call_opens_measures_and_closes_its_action() {
        let (_dir, catalog) = catalog();
        let key = "action-progress:copy-1";
        let answer = within(|| {
            let mut progress =
                ActionProgress::new(&catalog, Some("copy-1"), Action::new("copy"), "preparing")?;
            let opened = record(&catalog, key);
            assert_eq!(opened["contract"], CONTRACT);
            assert_eq!(opened["state"], "running");
            assert_eq!(opened["overall_total"], Value::Null);
            assert_eq!(opened["started_at"], opened["progressed_at"]);
            progress.meter.total = 100;
            progress.meter.files_total = 2;
            progress.stage = "copying";
            progress.meter.holding("a/one.mp4", "CARD", "MEDIA", "copy");
            progress.meter.reach(100);
            progress.meter.finished("copied", "a/one.mp4", "MEDIA");
            progress.report()?;
            let running = record(&catalog, key);
            // 100 % only arrives with the close.
            assert_eq!(running["overall_done"], 99);
            assert_eq!(running["stage"], "copying");
            assert_eq!(running["current"]["name"], "one.mp4");
            assert_eq!(running["log"][0]["kind"], "copied");
            // A second step of the same call continues the record without moving the bar back.
            let mut later =
                ActionProgress::new(&catalog, Some("copy-1"), Action::new("other"), "copying")?;
            later.meter.total = 1000;
            later.meter.files_total = 2;
            later.meter.files_done = 1;
            later.meter.reach(10);
            later.stage = "verifying";
            later.report()?;
            let continued = record(&catalog, key);
            assert_eq!(continued["action"], "copy");
            assert_eq!(continued["overall_done"], 990);
            assert_eq!(continued["log"].as_array().unwrap().len(), 1);
            Ok(json!({"result": {"changed_since_review": 2}}))
        })
        .unwrap();
        assert_eq!(answer["result"]["changed_since_review"], 2);
        let closed = record(&catalog, key);
        assert_eq!(closed["state"], "complete");
        assert_eq!(closed["overall_done"], 1000);
        assert_eq!(closed["cancellable"], false);
        assert!(closed.get("current").is_none());
        assert_eq!(
            closed["outcome"]["warnings"][0]["code"],
            "changed_during_copy"
        );
        assert_eq!(closed["outcome"]["summary"], "Done: 1 file, 1.0 KB.");
    }

    #[test]
    fn failures_and_cancellations_close_with_what_was_done() {
        let (_dir, catalog) = catalog();
        let failed = within(|| {
            let mut progress =
                ActionProgress::new(&catalog, Some("f"), Action::new("backup"), "copying")?;
            progress.meter.total = 10;
            progress.meter.reach(5);
            progress.meter.finished("copied", "x", "MEDIA");
            progress.report()?;
            Err(Error::new("checksum_mismatch", "The copy did not verify"))
        });
        assert_eq!(failed.unwrap_err().code, "checksum_mismatch");
        let record_f = record(&catalog, "action-progress:f");
        assert_eq!(record_f["state"], "failed");
        assert_eq!(record_f["error"]["code"], "checksum_mismatch");
        assert_eq!(record_f["resumable"], true);
        assert_eq!(
            record_f["outcome"]["summary"],
            "Done before the error: 1 file, 5 B."
        );
        let _ = within(|| {
            ActionProgress::new(
                &catalog,
                Some("c"),
                Action::cancellable("ingest"),
                "copying",
            )?;
            Err(Error::new("cancelled", "Operation paused"))
        });
        let _ = within(|| {
            ActionProgress::new(
                &catalog,
                Some("p"),
                Action::planning("copy"),
                "listing_source",
            )?;
            Err(Error::new("volume_offline", "Destination offline"))
        });
        assert_eq!(record(&catalog, "action-progress:p")["resumable"], false);
        let record_c = record(&catalog, "action-progress:c");
        assert_eq!(record_c["state"], "cancelled");
        assert_eq!(record_c["cancellable"], false);
        assert!(record_c.get("error").is_none());
    }

    #[test]
    fn a_running_id_is_refused_and_a_finished_one_is_reused() {
        let (_dir, catalog) = catalog();
        within(|| {
            ActionProgress::new(&catalog, Some("r"), Action::new("copy"), "copying")?;
            Ok(json!({}))
        })
        .unwrap();
        // Another process still running this id (a fresh heartbeat).
        let mut record_r = record(&catalog, "action-progress:r");
        record_r["state"] = json!("running");
        record_r["updated_at"] = json!(nu9ve_time::now_utc());
        catalog.set("action-progress:r", &record_r).unwrap();
        let refused = within(|| {
            ActionProgress::new(&catalog, Some("r"), Action::new("copy"), "copying")?;
            Ok(json!({}))
        });
        assert_eq!(refused.unwrap_err().code, "action_running");
        // Its process is gone (old heartbeat): the new action replaces it.
        record_r["updated_at"] = json!("2026-01-01T00:00:00Z");
        catalog.set("action-progress:r", &record_r).unwrap();
        within(|| {
            ActionProgress::new(&catalog, Some("r"), Action::new("backup"), "copying")?;
            Ok(json!({}))
        })
        .unwrap();
        assert_eq!(record(&catalog, "action-progress:r")["action"], "backup");
        assert_eq!(record(&catalog, "action-progress:r")["state"], "complete");
        let invalid = within(|| {
            ActionProgress::new(&catalog, Some("Bad Id"), Action::new("copy"), "copying")?;
            Ok(json!({}))
        });
        assert_eq!(invalid.unwrap_err().code, "invalid_params");
    }

    #[test]
    fn a_running_record_without_a_beat_closes_as_failed() {
        let (dir, catalog) = catalog();
        let lost = json!({"contract": CONTRACT, "progress_id": "lost", "action": "copy", "state": "running",
            "stage": "copying", "overall_done": 4, "overall_total": 10, "unit": "bytes", "cancellable": true,
            "current": {"name": "C0001.MP4"}, "started_at": "2026-11-29T10:00:00Z",
            "progressed_at": "2026-11-29T10:00:00Z", "updated_at": "2026-11-29T10:00:00Z"});
        catalog.set("action-progress:lost", &lost).unwrap();
        // The reader already says what it is: failed, not resumable, nothing working.
        let reader = crate::catalog::Catalog::open(dir.path()).unwrap();
        let read = progress_method(&reader, &json!({"progress_id": "lost"}), None).unwrap();
        assert_eq!(read["state"], "failed");
        assert_eq!(read["error"]["code"], "internal_error");
        assert_eq!(read["error"]["message"], ABANDONED);
        assert_eq!(read["resumable"], false);
        assert_eq!(read["cancellable"], false);
        assert!(read.get("current").is_none());
        assert_eq!(nu9ve_progress::problem(&read, "lost"), None);
        // The next action's prune stores it so, instead of replacing it in silence or retiring it a day later.
        prune(catalog.db()).unwrap();
        assert_eq!(record(&catalog, "action-progress:lost")["state"], "failed");
        // A record with a fresh beat is not touched.
        let mut alive = lost.clone();
        alive["progress_id"] = json!("alive");
        alive["updated_at"] = json!(nu9ve_progress::now_utc());
        catalog.set("action-progress:alive", &alive).unwrap();
        prune(catalog.db()).unwrap();
        assert_eq!(
            record(&catalog, "action-progress:alive")["state"],
            "running"
        );
    }

    #[test]
    fn open_leaves_out_counts_it_does_not_know_and_complete_moves_progressed_at() {
        let (_dir, catalog) = catalog();
        within(|| {
            ActionProgress::new(&catalog, Some("n"), Action::new("copy"), "listing_source")?;
            let opened = record(&catalog, "action-progress:n");
            assert!(opened.get("files_total").is_none(), "{opened}");
            assert!(opened.get("files_done").is_none(), "{opened}");
            let mut early = opened.clone();
            for key in ["started_at", "progressed_at", "updated_at"] {
                early[key] = json!("2026-11-29T10:00:00Z");
            }
            catalog.set("action-progress:n", &early).unwrap();
            Ok(json!({}))
        })
        .unwrap();
        let closed = record(&catalog, "action-progress:n");
        assert_eq!(closed["state"], "complete");
        assert_ne!(closed["progressed_at"], "2026-11-29T10:00:00Z");
        assert_eq!(nu9ve_progress::problem(&closed, "n"), None);
    }

    #[test]
    fn a_finished_file_is_written_past_the_throttle() {
        let (_dir, catalog) = catalog();
        within(|| {
            let mut progress =
                ActionProgress::new(&catalog, Some("t"), Action::new("copy"), "copying")?;
            progress.meter.total = 100;
            progress.meter.files_total = 3;
            progress.meter.reach(10);
            progress.report()?;
            // Same stage, within 250 ms: held back.
            progress.meter.reach(20);
            progress.report()?;
            assert_eq!(record(&catalog, "action-progress:t")["overall_done"], 10);
            // A file finished: it goes in now.
            progress.meter.finished("copied", "a/one.mp4", "MEDIA");
            progress.report()?;
            let written = record(&catalog, "action-progress:t");
            assert_eq!(written["overall_done"], 20);
            assert_eq!(written["files_done"], 1);
            Ok(json!({}))
        })
        .unwrap();
    }

    #[test]
    fn the_heartbeat_moves_updated_at_while_a_step_says_nothing() {
        let (_dir, catalog) = catalog();
        within(|| {
            ActionProgress::new(&catalog, Some("h"), Action::new("copy"), "copying")?;
            let mut stale = record(&catalog, "action-progress:h");
            stale["updated_at"] = json!("2026-01-01T00:00:00Z");
            catalog.set("action-progress:h", &stale).unwrap();
            std::thread::sleep(nu9ve_progress::HEARTBEAT + Duration::from_millis(600));
            let beaten = record(&catalog, "action-progress:h");
            assert_ne!(beaten["updated_at"], "2026-01-01T00:00:00Z");
            assert_eq!(beaten["progressed_at"], beaten["started_at"]);
            Ok(json!({}))
        })
        .unwrap();
    }

    #[test]
    fn closed_records_a_day_old_are_pruned() {
        let (_dir, catalog) = catalog();
        catalog
            .set(
                "action-progress:old",
                &json!({"contract": CONTRACT, "state": "complete", "updated_at": "2026-01-01T00:00:00Z"}),
            )
            .unwrap();
        catalog
            .set("action-progress:legacy", &json!({"stage": "copying"}))
            .unwrap();
        prune(catalog.db()).unwrap();
        assert!(catalog.get("action-progress:old").unwrap().is_none());
        assert!(catalog.get("action-progress:legacy").unwrap().is_some());
    }

    /// The records this engine writes, with their instants fixed, for the app's test that reads them with the
    /// core's Swift reader (`engineRecordsPassTheCoreReader`). `NUUN_UPDATE_FIXTURES=1` writes the file again.
    #[test]
    fn engine_records_fixture() {
        let (_dir, catalog) = catalog();
        let mut records = Vec::new();
        let mut keep = |name: &str, key: &str, catalog: &WritableCatalog| {
            records.push(json!({"name": name, "record": fixed(record(catalog, key))}));
        };
        let _ = within(|| {
            let mut progress = ActionProgress::new(
                &catalog,
                Some("copy-1"),
                Action::cancellable("ingest"),
                "copying",
            )?;
            progress.meter.total = 4_000;
            progress.meter.files_total = 2;
            progress
                .meter
                .holding("A/C0001.MP4", "CARD", "MEDIA", "copy");
            progress.meter.reach(1_500);
            progress.meter.finished("copied", "A/C0001.MP4", "MEDIA");
            progress
                .meter
                .holding("A/C0002.MP4", "CARD", "MEDIA", "copy");
            progress.report()?;
            keep("running", "action-progress:copy-1", &catalog);
            Ok(json!({"result": {"changed_since_review": 1}}))
        });
        keep(
            "complete with a warning",
            "action-progress:copy-1",
            &catalog,
        );
        let _ = within(|| {
            let mut progress = ActionProgress::new(
                &catalog,
                Some("f-1"),
                Action::new("backup"),
                "copying_transcripts",
            )?;
            progress.meter.total = 10;
            progress.meter.reach(5);
            progress.report()?;
            Err(Error::new("checksum_mismatch", "The copy did not verify"))
        });
        keep("failed", "action-progress:f-1", &catalog);
        let _ = within(|| {
            ActionProgress::new(
                &catalog,
                Some("c-1"),
                Action::planning("copy"),
                "listing_source",
            )?;
            Err(Error::new("cancelled", "Operation paused"))
        });
        keep("cancelled before any file", "action-progress:c-1", &catalog);
        let _ = within(|| {
            let mut progress = ActionProgress::closure(
                &catalog,
                Some("plan-1"),
                Action::new("closeout"),
                "releasing_originals",
            )?;
            progress.meter.total = 100;
            progress.meter.files_total = 3;
            progress
                .meter
                .finished("released", "renders/final.mov", "EDICION");
            progress.meter.reach(40);
            progress.report()?;
            keep("closure releasing", "closure-progress:plan-1", &catalog);
            Ok(json!({}))
        });
        let text = serde_json::to_string_pretty(&json!({
            "note": "Written by engine_records_fixture in engine/crates/nuun-media/src/action.rs.",
            "records": records,
        }))
        .unwrap()
            + "\n";
        let path = Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../../native/Nuun/Tests/NuunCoreTests/Fixtures/engine-action-records.json");
        if std::env::var_os("NUUN_UPDATE_FIXTURES").is_some() {
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(&path, &text).unwrap();
        }
        assert_eq!(
            std::fs::read_to_string(&path).unwrap_or_default(),
            text,
            "run with NUUN_UPDATE_FIXTURES=1 to write {}",
            path.display()
        );
    }

    /// The record with fixed instants, after checking that each one is RFC 3339 UTC with `Z`.
    fn fixed(mut record: Value) -> Value {
        fn instant(text: &Value) -> bool {
            let text = text.as_str().unwrap_or("");
            let bytes = text.as_bytes();
            text.len() >= 20
                && text.ends_with('Z')
                && bytes[4] == b'-'
                && bytes[10] == b'T'
                && nu9ve_time::DateTime::fromisoformat(&text.replace('Z', "+00:00")).is_some()
        }
        for (key, value) in [
            ("started_at", "2026-11-27T10:00:00Z"),
            ("progressed_at", "2026-11-27T10:00:01Z"),
            ("updated_at", "2026-11-27T10:00:02Z"),
        ] {
            assert!(instant(&record[key]), "{key}: {}", record[key]);
            record[key] = json!(value);
        }
        // `get_mut`: indexing a missing key would add `"log": null` to a record that has no log.
        if let Some(log) = record.get_mut("log").and_then(Value::as_array_mut) {
            for line in log {
                assert!(instant(&line["at"]), "log: {line}");
                line["at"] = json!("2026-11-27T10:00:01Z");
            }
        }
        record
    }
}
