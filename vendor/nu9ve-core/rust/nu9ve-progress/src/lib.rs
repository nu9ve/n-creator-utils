//! The core of a long action's record (contracts/nu9ve-action-v1.md): the rules the first two producers
//! already shared, without their stores (docs/actions-next.md §6).
//!
//! - ids, actions and stages that follow the contract ([`valid_id`], [`valid_stage`]);
//! - a record's life: [`open`], [`apply`] (a fraction that never goes back and stops short of 100 % while it
//!   runs) and [`finish`] (100 %, no `current`, `cancellable: false`);
//! - who may start: [`may_start`] (`action_running`), [`abandoned`] and [`close_abandoned`] (a `running`
//!   record whose process died is closed as `failed`, decision of the user of 2026-11-27), [`expired`];
//! - [`Throttle`] (at most 4 writes a second, always on a new stage) and [`Heartbeat`] (moves `updated_at`
//!   every 5 s) over the app's own [`Store`], and [`Progress`], which puts them together;
//! - [`problem`] and [`step_problem`], the client's checks, the same as `scripts/action-examples.py`.
//!
//! Each app keeps its store and keys, its stage names, its `summary` texts and its threads. Knows no app.

use serde_json::{Map, Value, json};
use std::io;
use std::sync::Arc;
use std::sync::mpsc;
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

pub const CONTRACT: &str = "nu9ve-action/1";
/// §3.2, in the order they usually go.
pub const STAGES: [&str; 11] = [
    "preparing",
    "listing",
    "scanning",
    "reviewing",
    "copying",
    "verifying",
    "rendering",
    "analyzing",
    "releasing",
    "writing",
    "finishing",
];
pub const UNITS: [&str; 5] = ["bytes", "files", "items", "seconds", "work"];
/// §3.3 asks for at least every 10 s; the first producers beat every 5 s.
pub const HEARTBEAT: Duration = Duration::from_secs(5);
/// §3.3: at most 4 writes a second.
pub const THROTTLE: Duration = Duration::from_millis(250);
/// A `running` record without a beat for this long has lost its process: what the view calls «sin señal».
pub const ABANDONED_AFTER_SECONDS: f64 = 60.0;
/// How long a finished record is kept: the first producers keep it a day (§2 asks for at least 10 minutes).
pub const KEEP_SECONDS: f64 = 24.0 * 3600.0;
pub const MAX_RECORD_BYTES: usize = 256 * 1024;
pub const MAX_LOG: usize = 60;
pub const MAX_WARNINGS: usize = 20;
/// The message of [`close_abandoned`] when the app gives none.
pub const ABANDONED_MESSAGE: &str = "La acción se interrumpió: su proceso ya no está.";
const MAX_SAFE: u64 = (1 << 53) - 1;

// ---------------------------------------------------------------------------------------------- ids

/// §1: `^[a-z0-9][a-z0-9._:-]{0,127}$`.
pub fn valid_id(id: &str) -> bool {
    let b = id.as_bytes();
    (1..=128).contains(&b.len())
        && (b[0].is_ascii_lowercase() || b[0].is_ascii_digit())
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || b"._:-".contains(c))
}

/// §3.1 `action`, also a warning's or an error's `code` and a log's `kind`: `^[a-z][a-z0-9_]{0,63}$`.
pub fn valid_action(action: &str) -> bool {
    let b = action.as_bytes();
    (1..=64).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'_')
}

/// §3.2: a common stage, or `<app>.<stage>` (`^[a-z][a-z0-9-]{0,31}\.[a-z][a-z0-9_]{0,63}$`).
pub fn valid_stage(stage: &str) -> bool {
    if STAGES.contains(&stage) {
        return true;
    }
    let Some((app, own)) = stage.split_once('.') else {
        return false;
    };
    let a = app.as_bytes();
    (1..=32).contains(&a.len())
        && a[0].is_ascii_lowercase()
        && a.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
        && valid_action(own)
}

/// §2: the reply for an id the engine does not know.
pub fn unknown(progress_id: &str) -> Value {
    json!({"contract": CONTRACT, "progress_id": progress_id, "state": "unknown"})
}

fn short_text(text: &str, limit: usize) -> bool {
    let count = text.chars().count();
    count > 0 && count <= limit && !text.contains('\0')
}

fn cut(text: &str, limit: usize) -> String {
    text.chars().take(limit).collect()
}

// --------------------------------------------------------------------------------------------- time

/// Seconds since 1970 of an RFC 3339 UTC instant with `Z` (`2026-11-26T18:00:00.25Z`), or `None`.
pub fn instant_seconds(text: &str) -> Option<f64> {
    let b = text.as_bytes();
    let number = |range: std::ops::Range<usize>| -> Option<i64> {
        let part = b.get(range)?;
        part.iter()
            .all(u8::is_ascii_digit)
            .then(|| part.iter().fold(0, |n, d| n * 10 + i64::from(d - b'0')))
    };
    if b.len() < 20
        || b[4] != b'-'
        || b[7] != b'-'
        || b[10] != b'T'
        || b[13] != b':'
        || b[16] != b':'
        || *b.last()? != b'Z'
    {
        return None;
    }
    let (year, month, day) = (number(0..4)?, number(5..7)?, number(8..10)?);
    let (hour, minute, second) = (number(11..13)?, number(14..16)?, number(17..19)?);
    let fraction = match &b[19..b.len() - 1] {
        [] => 0.0,
        [b'.', digits @ ..]
            if (1..=9).contains(&digits.len()) && digits.iter().all(u8::is_ascii_digit) =>
        {
            std::str::from_utf8(&b[19..b.len() - 1])
                .ok()
                .and_then(|f| format!("0{f}").parse::<f64>().ok())?
        }
        _ => return None,
    };
    let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;
    let days_in_month = [
        31,
        if leap { 29 } else { 28 },
        31,
        30,
        31,
        30,
        31,
        31,
        30,
        31,
        30,
        31,
    ];
    if !(1..=12).contains(&month)
        || !(1..=days_in_month[(month - 1) as usize]).contains(&day)
        || hour > 23
        || minute > 59
        || second > 60
    {
        return None;
    }
    // Days since 1970 of a civil date (Howard Hinnant's algorithm).
    let y = if month <= 2 { year - 1 } else { year };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (month + 9) % 12;
    let doy = (153 * mp + 2) / 5 + day - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    let days = era * 146_097 + doe - 719_468;
    Some((days * 86_400 + hour * 3600 + minute * 60 + second) as f64 + fraction)
}

/// The current time as RFC 3339 UTC with `Z`, to the millisecond.
pub fn now_utc() -> String {
    let since = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default();
    utc_at(since.as_secs() as i64, since.subsec_millis())
}

/// `seconds` since 1970 plus `millis`, as RFC 3339 UTC with `Z` (no fraction when `millis` is 0).
pub fn utc_at(seconds: i64, millis: u32) -> String {
    let (days, rem) = (seconds.div_euclid(86_400), seconds.rem_euclid(86_400));
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = doy - (153 * mp + 2) / 5 + 1;
    let month = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = yoe + era * 400 + i64::from(month <= 2);
    let fraction = if millis == 0 {
        String::new()
    } else {
        format!(".{millis:03}")
    };
    format!(
        "{year:04}-{month:02}-{day:02}T{:02}:{:02}:{:02}{fraction}Z",
        rem / 3600,
        rem % 3600 / 60,
        rem % 60
    )
}

/// The later of two instants, so a clock that steps back never makes `updated_at` go back.
fn later(previous: &Value, now: &str) -> Value {
    match (
        previous.as_str().and_then(instant_seconds),
        instant_seconds(now),
    ) {
        (Some(before), Some(at)) if before > at => previous.clone(),
        _ => json!(now),
    }
}

fn age(record: &Value, now: &str) -> Option<f64> {
    Some(instant_seconds(now)? - instant_seconds(record["updated_at"].as_str()?)?)
}

// ------------------------------------------------------------------------------------------- record

/// The fraction of the whole action, or `None` with no total (an indeterminate bar).
pub fn fraction(record: &Value) -> Option<f64> {
    let total = record["overall_total"].as_u64().filter(|t| *t > 0)?;
    Some(record["overall_done"].as_u64().unwrap_or(0) as f64 / total as f64)
}

pub fn is_running(record: &Value) -> bool {
    record["contract"] == CONTRACT && record["state"] == "running"
}

/// What an action starts with (§1, §3.1).
#[derive(Clone, Debug)]
pub struct Start<'a> {
    pub progress_id: &'a str,
    pub action: &'a str,
    pub stage: &'a str,
    pub unit: &'a str,
    pub cancellable: bool,
    pub label: Option<&'a str>,
    /// The size of the whole action when it is known at the start.
    pub overall_total: Option<u64>,
    /// Only when it is known: an unknown count is left out, never written as 0.
    pub files_total: Option<u64>,
}

impl<'a> Start<'a> {
    pub fn new(progress_id: &'a str, action: &'a str, stage: &'a str, unit: &'a str) -> Self {
        Self {
            progress_id,
            action,
            stage,
            unit,
            cancellable: false,
            label: None,
            overall_total: None,
            files_total: None,
        }
    }
}

/// §1 and §3: a new `running` record. `invalid_params` for a bad id, else the field that is wrong.
pub fn open(start: &Start, now: &str) -> Result<Value, &'static str> {
    if !valid_id(start.progress_id) {
        return Err("invalid_params");
    }
    if !valid_action(start.action) {
        return Err("bad_action");
    }
    if !valid_stage(start.stage) {
        return Err("bad_stage");
    }
    if !UNITS.contains(&start.unit) {
        return Err("bad_unit");
    }
    if start.label.is_some_and(|l| !short_text(l, 200)) {
        return Err("bad_label");
    }
    if instant_seconds(now).is_none() {
        return Err("bad_instant");
    }
    let mut record = json!({
        "contract": CONTRACT, "progress_id": start.progress_id, "action": start.action, "state": "running",
        "stage": start.stage, "overall_done": 0, "overall_total": start.overall_total.filter(|t| *t > 0),
        "unit": start.unit, "cancellable": start.cancellable,
        "started_at": now, "progressed_at": now, "updated_at": now,
    });
    if let Some(label) = start.label {
        record["label"] = json!(label);
    }
    if let Some(total) = start.files_total {
        record["files_done"] = json!(0);
        record["files_total"] = json!(total);
    }
    Ok(record)
}

/// One measure of a running action. `None` leaves a field as it is; for `current`, `phase` and `step`,
/// `Some(Value::Null)` takes it out.
#[derive(Clone, Debug, Default)]
pub struct Measure {
    pub done: u64,
    /// The whole action's size; `None` or 0 keeps what the record had, and `done` counts against it.
    pub total: Option<u64>,
    pub stage: Option<String>,
    pub files_done: Option<u64>,
    pub files_total: Option<u64>,
    pub current: Option<Value>,
    pub phase: Option<Value>,
    pub step: Option<Value>,
    /// The whole log, the oldest first; only the last 60 are kept.
    pub log: Option<Vec<Value>>,
}

/// §3.3: the measure into a `running` record. The fraction never goes back (a new total redistributes
/// what is pending), 100 % waits for [`finish`], and `progressed_at` moves only when the fraction (or,
/// without a total, the count) goes up. `not_running` for a finished record.
pub fn apply(record: &Value, measure: &Measure, now: &str) -> Result<Value, &'static str> {
    if !is_running(record) {
        return Err("not_running");
    }
    if instant_seconds(now).is_none() {
        return Err("bad_instant");
    }
    if let Some(stage) = &measure.stage
        && !valid_stage(stage)
    {
        return Err("bad_stage");
    }
    let mut next = record.clone();
    let before = fraction(record);
    let done_before = record["overall_done"].as_u64().unwrap_or(0);
    let mut moved = false;
    // A measure without a total measures against the record's own total, when it has one.
    let total = measure
        .total
        .filter(|t| *t > 0)
        .or_else(|| before.and(record["overall_total"].as_u64().filter(|t| *t > 0)));
    match total {
        Some(total) => {
            let floor = before.map_or(0, |f| (f * total as f64).ceil() as u64);
            let done = measure
                .done
                .max(floor)
                .min(total.saturating_sub(1))
                .min(MAX_SAFE);
            let after = done as f64 / total as f64;
            // A total too small to keep the fraction short of 100 % keeps the old measure.
            if before.is_none_or(|b| after >= b) {
                next["overall_total"] = json!(total.min(MAX_SAFE));
                next["overall_done"] = json!(done);
                moved = before.is_none_or(|b| after > b) && done > 0;
            }
        }
        None if before.is_none() => {
            let done = measure.done.max(done_before).min(MAX_SAFE);
            next["overall_done"] = json!(done);
            moved = done > done_before;
        }
        None => {}
    }
    if moved {
        next["progressed_at"] = later(&record["progressed_at"], now);
    }
    if let Some(stage) = &measure.stage {
        next["stage"] = json!(stage);
    }
    let object = next.as_object_mut().ok_or("not_running")?;
    if let Some(files_done) = measure.files_done {
        object.insert("files_done".into(), json!(files_done.min(MAX_SAFE)));
    }
    if let Some(files_total) = measure.files_total {
        object.insert("files_total".into(), json!(files_total.min(MAX_SAFE)));
    }
    if let (Some(d), Some(t)) = (
        object.get("files_done").and_then(Value::as_u64),
        object.get("files_total").and_then(Value::as_u64),
    ) && d > t
    {
        object.insert("files_total".into(), json!(d));
    }
    for (key, value) in [
        ("current", &measure.current),
        ("phase", &measure.phase),
        ("step", &measure.step),
    ] {
        match value {
            None => {}
            Some(Value::Null) => {
                object.remove(key);
            }
            Some(value) => {
                object.insert(key.into(), value.clone());
            }
        }
    }
    if let Some(log) = &measure.log {
        let skip = log.len().saturating_sub(MAX_LOG);
        object.insert("log".into(), Value::Array(log[skip..].to_vec()));
    }
    let updated = later(&record["updated_at"], now);
    object.insert("updated_at".into(), updated);
    Ok(next)
}

/// How an action ends (§3.4).
#[derive(Clone, Debug)]
pub enum End<'a> {
    Complete {
        summary: &'a str,
        /// `{code, message}` each, at most 20.
        warnings: Vec<Value>,
        receipt: Option<&'a str>,
    },
    Failed {
        code: &'a str,
        message: &'a str,
        resumable: bool,
        /// What was done before the error, if anything.
        summary: Option<&'a str>,
    },
    Cancelled {
        summary: Option<&'a str>,
        resumable: bool,
    },
}

fn outcome(summary: &str, warnings: Vec<Value>, receipt: Option<&str>) -> Value {
    json!({"summary": cut(summary, 500), "warnings": warnings.into_iter().take(MAX_WARNINGS).collect::<Vec<_>>(),
           "receipt": receipt})
}

/// §3.4: close a `running` record. `complete` reaches 100 % and moves `progressed_at`; every end takes
/// `current` out and leaves `cancellable: false`. `not_running` for one already closed (it never reopens).
pub fn finish(record: &Value, end: &End, now: &str) -> Result<Value, &'static str> {
    if !is_running(record) {
        return Err("not_running");
    }
    if instant_seconds(now).is_none() {
        return Err("bad_instant");
    }
    let mut next = record.clone();
    let object = next.as_object_mut().ok_or("not_running")?;
    let now_value = later(&record["updated_at"], now);
    for key in ["current", "outcome", "error", "resumable"] {
        object.remove(key);
    }
    match end {
        End::Complete {
            summary,
            warnings,
            receipt,
        } => {
            if !short_text(summary, usize::MAX) {
                return Err("bad_outcome");
            }
            object.insert("state".into(), json!("complete"));
            object.insert("stage".into(), json!("finishing"));
            if let Some(total) = record["overall_total"].as_u64().filter(|t| *t > 0) {
                object.insert("overall_done".into(), json!(total));
            }
            object.insert("progressed_at".into(), now_value.clone());
            object.insert(
                "outcome".into(),
                outcome(summary, warnings.clone(), *receipt),
            );
        }
        End::Failed {
            code,
            message,
            resumable,
            summary,
        } => {
            if !valid_action(code) || !short_text(message, usize::MAX) {
                return Err("bad_error");
            }
            object.insert("state".into(), json!("failed"));
            object.insert(
                "error".into(),
                json!({"code": code, "message": cut(message, 500)}),
            );
            object.insert("resumable".into(), json!(resumable));
            if let Some(summary) = summary.filter(|s| !s.is_empty()) {
                object.insert("outcome".into(), outcome(summary, Vec::new(), None));
            }
        }
        End::Cancelled { summary, resumable } => {
            object.insert("state".into(), json!("cancelled"));
            object.insert("resumable".into(), json!(resumable));
            if let Some(summary) = summary.filter(|s| !s.is_empty()) {
                object.insert("outcome".into(), outcome(summary, Vec::new(), None));
            }
        }
    }
    object.insert("cancellable".into(), json!(false));
    object.insert("updated_at".into(), now_value);
    Ok(next)
}

// ---------------------------------------------------------------------------------------- liveness

/// A `running` record whose process is gone: `alive` says so when the app knows (`Some(false)`: an engine
/// at start, when every running record it finds is of a dead engine), otherwise its beat is older than
/// [`ABANDONED_AFTER_SECONDS`].
pub fn abandoned(record: &Value, now: &str, alive: Option<bool>) -> bool {
    is_running(record)
        && match alive {
            Some(alive) => !alive,
            None => age(record, now).is_some_and(|age| age > ABANDONED_AFTER_SECONDS),
        }
}

/// The user's rule of 2026-11-27: a `running` record whose process died is closed as `failed`
/// (`internal_error`, not resumable), never `complete`. `None` when the record is not abandoned.
pub fn close_abandoned(
    record: &Value,
    now: &str,
    alive: Option<bool>,
    message: Option<&str>,
) -> Option<Value> {
    if !abandoned(record, now, alive) {
        return None;
    }
    finish(
        record,
        &End::Failed {
            code: "internal_error",
            message: message.unwrap_or(ABANDONED_MESSAGE),
            resumable: false,
            summary: None,
        },
        now,
    )
    .ok()
}

/// §1: whether an action may start with an id whose record is `existing`. `action_running` while the
/// record runs and its process lives; a finished or abandoned record is replaced (close the abandoned one
/// first with [`close_abandoned`] if the app keeps it).
pub fn may_start(
    existing: Option<&Value>,
    now: &str,
    alive: Option<bool>,
) -> Result<(), &'static str> {
    match existing {
        Some(record) if is_running(record) && !abandoned(record, now, alive) => {
            Err("action_running")
        }
        _ => Ok(()),
    }
}

/// A finished record older than `keep_seconds` (default [`KEEP_SECONDS`]) that the store may retire.
/// A running one never expires: it is closed first.
pub fn expired(record: &Value, now: &str, keep_seconds: f64) -> bool {
    record["contract"] == CONTRACT
        && !is_running(record)
        && age(record, now).is_some_and(|age| age > keep_seconds)
}

// ------------------------------------------------------------------------------- throttle and beat

/// §3.3: at most one write every `min` (250 ms), always on a new stage, and what was held back on
/// [`Throttle::flush`]. Mark a finished file with [`Throttle::force`].
#[derive(Debug)]
pub struct Throttle {
    min: Duration,
    last: Option<(Instant, String)>,
    held: bool,
}

impl Default for Throttle {
    fn default() -> Self {
        Self::new(THROTTLE)
    }
}

impl Throttle {
    pub fn new(min: Duration) -> Self {
        Self {
            min,
            last: None,
            held: false,
        }
    }

    /// True when this measure should be written now; false when it is held back.
    pub fn admit(&mut self, stage: &str, at: Instant) -> bool {
        if let Some((when, last)) = &self.last
            && last == stage
            && at.duration_since(*when) < self.min
        {
            self.held = true;
            return false;
        }
        self.held = false;
        self.last = Some((at, stage.to_owned()));
        true
    }

    /// The next measure goes in whatever the time (a file finished).
    pub fn force(&mut self) {
        self.last = None;
    }

    /// True once when a measure was held back since the last write: write it now (the step ends).
    pub fn flush(&mut self) -> bool {
        std::mem::take(&mut self.held)
    }
}

/// Where an app keeps its records: a row of its catalog, or a file with `nu9ve-fs`. Reads never
/// see a half record (§3.5).
pub trait Store: Send + Sync {
    fn load(&self, progress_id: &str) -> io::Result<Option<Value>>;
    fn save(&self, progress_id: &str, record: &Value) -> io::Result<()>;
    /// The beat: move `updated_at` of a running record without touching the rest. Returns false when
    /// there is nothing running to beat for. An app whose writer and beat race overrides it with a
    /// conditional write (`UPDATE … WHERE state = 'running'`).
    fn touch(&self, progress_id: &str, now: &str) -> io::Result<bool> {
        match self.load(progress_id)? {
            Some(mut record) if is_running(&record) => {
                record["updated_at"] = later(&record["updated_at"], now);
                self.save(progress_id, &record)?;
                Ok(true)
            }
            _ => Ok(false),
        }
    }
}

/// A thread that beats one action every `every` (5 s) until it is stopped, dropped, or the record is no
/// longer running.
#[derive(Debug)]
pub struct Heartbeat {
    stop: Option<mpsc::Sender<()>>,
    thread: Option<JoinHandle<()>>,
}

impl Heartbeat {
    pub fn start<S: Store + 'static>(store: Arc<S>, progress_id: String, every: Duration) -> Self {
        let (stop, wait) = mpsc::channel::<()>();
        let thread = std::thread::spawn(move || {
            while let Err(mpsc::RecvTimeoutError::Timeout) = wait.recv_timeout(every) {
                if !matches!(store.touch(&progress_id, &now_utc()), Ok(true)) {
                    break;
                }
            }
        });
        Self {
            stop: Some(stop),
            thread: Some(thread),
        }
    }

    /// Stop beating and wait for the thread.
    pub fn stop(mut self) {
        self.halt();
    }

    fn halt(&mut self) {
        drop(self.stop.take());
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

impl Drop for Heartbeat {
    fn drop(&mut self) {
        self.halt();
    }
}

/// One action, from open to end, on the app's store: the rules, the throttle and the beat together.
pub struct Progress<S: Store + 'static> {
    store: Arc<S>,
    progress_id: String,
    record: Value,
    throttle: Throttle,
    pending: Option<Measure>,
    beat: Option<Heartbeat>,
}

impl<S: Store + 'static> Progress<S> {
    /// §1: refuses `action_running`; an abandoned record is replaced. Writes the first record and starts
    /// the beat. `alive` is what the app knows of the process of an existing running record.
    pub fn open(store: Arc<S>, start: &Start, alive: Option<bool>) -> io::Result<Self> {
        Self::open_every(store, start, alive, HEARTBEAT)
    }

    /// [`Progress::open`] with another beat (tests).
    pub fn open_every(
        store: Arc<S>,
        start: &Start,
        alive: Option<bool>,
        every: Duration,
    ) -> io::Result<Self> {
        let now = now_utc();
        let refused = |code: &str| io::Error::new(io::ErrorKind::InvalidInput, code.to_owned());
        let record = open(start, &now).map_err(refused)?;
        may_start(store.load(start.progress_id)?.as_ref(), &now, alive)
            .map_err(|code| io::Error::new(io::ErrorKind::AlreadyExists, code.to_owned()))?;
        store.save(start.progress_id, &record)?;
        let beat = Heartbeat::start(store.clone(), start.progress_id.to_owned(), every);
        Ok(Self {
            store,
            progress_id: start.progress_id.to_owned(),
            record,
            throttle: Throttle::default(),
            pending: None,
            beat: Some(beat),
        })
    }

    /// The last record written.
    pub fn record(&self) -> &Value {
        &self.record
    }

    /// Write a measure, or hold it back if the throttle says so (the next one or [`Progress::finish`]
    /// writes it). `force` writes now (a file finished).
    pub fn report(&mut self, measure: Measure, force: bool) -> io::Result<()> {
        if force {
            self.throttle.force();
        }
        let stage = measure
            .stage
            .clone()
            .unwrap_or_else(|| self.record["stage"].as_str().unwrap_or_default().to_owned());
        if !self.throttle.admit(&stage, Instant::now()) {
            self.pending = Some(measure);
            return Ok(());
        }
        self.pending = None;
        self.write(&measure)
    }

    fn write(&mut self, measure: &Measure) -> io::Result<()> {
        // The beat may have moved updated_at in the store; start from there.
        let current = self
            .store
            .load(&self.progress_id)?
            .unwrap_or_else(|| self.record.clone());
        match apply(&current, measure, &now_utc()) {
            Ok(next) => {
                self.store.save(&self.progress_id, &next)?;
                self.record = next;
                Ok(())
            }
            Err("not_running") => Ok(()),
            Err(code) => Err(io::Error::new(io::ErrorKind::InvalidInput, code.to_owned())),
        }
    }

    /// Write what was held back, close the record and stop the beat.
    pub fn finish(mut self, end: &End) -> io::Result<Value> {
        if let Some(beat) = self.beat.take() {
            beat.stop();
        }
        if let Some(measure) = self.pending.take() {
            self.write(&measure)?;
        }
        let current = self
            .store
            .load(&self.progress_id)?
            .unwrap_or_else(|| self.record.clone());
        let next = finish(&current, end, &now_utc())
            .map_err(|code| io::Error::new(io::ErrorKind::InvalidInput, code.to_owned()))?;
        self.store.save(&self.progress_id, &next)?;
        Ok(next)
    }
}

// ---------------------------------------------------------------------------------- client checks

fn count_ok(value: &Value) -> bool {
    value.as_u64().is_some_and(|n| n <= MAX_SAFE)
}

fn text_field_ok(value: &Value, limit: usize) -> bool {
    value.as_str().is_some_and(|t| short_text(t, limit))
}

fn counter_problem(value: &Value, name: &'static str) -> Option<&'static str> {
    let bad = if name == "phase" {
        "bad_phase"
    } else {
        "bad_step"
    };
    let map = value.as_object()?;
    let allowed: &[&str] = if name == "step" {
        &["index", "count", "label", "fraction"]
    } else {
        &["index", "count", "label"]
    };
    if !map.keys().all(|k| allowed.contains(&k.as_str()))
        || !["index", "count", "label"]
            .iter()
            .all(|k| map.contains_key(*k))
    {
        return Some(bad);
    }
    let (Some(index), Some(count)) = (map["index"].as_u64(), map["count"].as_u64()) else {
        return Some(bad);
    };
    if !(1 <= index && index <= count && count <= MAX_SAFE) || !text_field_ok(&map["label"], 200) {
        return Some(bad);
    }
    match map.get("fraction") {
        None | Some(Value::Null) => None,
        Some(f) => f
            .as_f64()
            .filter(|f| (0.0..=1.0).contains(f))
            .map_or(Some(bad), |_| None),
    }
}

fn counter(value: &Value, name: &'static str) -> Option<&'static str> {
    if !value.is_object() {
        return Some(if name == "phase" {
            "bad_phase"
        } else {
            "bad_step"
        });
    }
    counter_problem(value, name)
}

fn current_problem(value: &Value) -> Option<&'static str> {
    let Some(map) = value.as_object() else {
        return Some("bad_current");
    };
    let name_ok = map
        .get("name")
        .and_then(Value::as_str)
        .is_some_and(|n| short_text(n, 255) && !n.contains('/'));
    if !name_ok
        || ["from", "to", "action"]
            .iter()
            .any(|k| map.get(*k).is_some_and(|v| !v.is_string()))
        || ["file_done", "file_total"]
            .iter()
            .any(|k| map.get(*k).is_some_and(|v| !count_ok(v)))
    {
        return Some("bad_current");
    }
    if let (Some(d), Some(t)) = (
        map.get("file_done").and_then(Value::as_u64),
        map.get("file_total").and_then(Value::as_u64),
    ) && d > t
    {
        return Some("bad_current");
    }
    None
}

fn log_problem(value: &Value) -> Option<&'static str> {
    let Some(list) = value.as_array().filter(|l| l.len() <= MAX_LOG) else {
        return Some("bad_log");
    };
    let entry_ok = |entry: &Value| {
        let Some(map) = entry.as_object() else {
            return false;
        };
        map.get("at")
            .and_then(Value::as_str)
            .and_then(instant_seconds)
            .is_some()
            && map
                .get("kind")
                .and_then(Value::as_str)
                .is_some_and(valid_action)
            && map.get("name").is_some_and(Value::is_string)
            && ["target", "text"]
                .iter()
                .all(|k| map.get(*k).is_none_or(Value::is_string))
    };
    (!list.iter().all(entry_ok)).then_some("bad_log")
}

fn absolute(path: &str) -> bool {
    let b = path.as_bytes();
    path.starts_with('/')
        || (b.len() >= 3
            && b[0].is_ascii_alphabetic()
            && b[1] == b':'
            && (b[2] == b'\\' || b[2] == b'/'))
}

fn code_message_ok(value: &Value) -> bool {
    value.as_object().is_some_and(|m| {
        m.len() == 2
            && m.get("code")
                .and_then(Value::as_str)
                .is_some_and(valid_action)
            && m.get("message").is_some_and(|t| text_field_ok(t, 500))
    })
}

fn outcome_problem(value: &Value) -> Option<&'static str> {
    let Some(map) = value.as_object() else {
        return Some("bad_outcome");
    };
    if !map.get("summary").is_some_and(|s| text_field_ok(s, 500)) {
        return Some("bad_outcome");
    }
    let empty = Value::Array(Vec::new());
    let warnings = map.get("warnings").unwrap_or(&empty);
    let ok = warnings
        .as_array()
        .is_some_and(|w| w.len() <= MAX_WARNINGS && w.iter().all(code_message_ok));
    let receipt_ok = match map.get("receipt") {
        None | Some(Value::Null) => true,
        Some(r) => r.as_str().is_some_and(absolute),
    };
    (!ok || !receipt_ok).then_some("bad_outcome")
}

fn instant_of(map: &Map<String, Value>, key: &str) -> Option<f64> {
    map.get(key)?.as_str().and_then(instant_seconds)
}

/// §3 as a client checks the data of an `action_progress` reply for `progress_id`: `None` when valid,
/// otherwise why not. The same codes and order as `scripts/action-examples.py`.
pub fn problem(record: &Value, progress_id: &str) -> Option<&'static str> {
    let Some(map) = record.as_object() else {
        return Some("not_an_object");
    };
    if serde_json::to_vec(record).map_or(true, |b| b.len() > MAX_RECORD_BYTES) {
        return Some("too_large");
    }
    if map.get("contract").and_then(Value::as_str) != Some(CONTRACT) {
        return Some("bad_contract");
    }
    if map.get("progress_id").and_then(Value::as_str) != Some(progress_id) {
        return Some("other_progress_id");
    }
    let state = map.get("state").and_then(Value::as_str).unwrap_or_default();
    if state == "unknown" {
        let only = map.len() == 3;
        return (!only).then_some("unknown_with_fields");
    }
    if !["running", "complete", "failed", "cancelled"].contains(&state) {
        return Some("bad_state");
    }
    if !map
        .get("action")
        .and_then(Value::as_str)
        .is_some_and(valid_action)
    {
        return Some("bad_action");
    }
    if map.get("label").is_some_and(|l| !text_field_ok(l, 200)) {
        return Some("bad_label");
    }
    if !map
        .get("stage")
        .and_then(Value::as_str)
        .is_some_and(valid_stage)
    {
        return Some("bad_stage");
    }
    for name in ["phase", "step"] {
        if let Some(value) = map.get(name)
            && let Some(problem) = counter(value, name)
        {
            return Some(problem);
        }
    }
    let done = map.get("overall_done");
    if !done.is_some_and(count_ok) {
        return Some("bad_overall");
    }
    let total = match map.get("overall_total") {
        None => return Some("bad_overall"),
        Some(Value::Null) => None,
        Some(t) if count_ok(t) => t.as_u64(),
        Some(_) => return Some("bad_overall"),
    };
    let done = done.and_then(Value::as_u64).unwrap_or(0);
    if let Some(total) = total.filter(|t| *t > 0)
        && done > total
    {
        return Some("done_over_total");
    }
    if !map
        .get("unit")
        .and_then(Value::as_str)
        .is_some_and(|u| UNITS.contains(&u))
    {
        return Some("bad_unit");
    }
    if ["files_done", "files_total"]
        .iter()
        .any(|k| map.get(*k).is_some_and(|v| !count_ok(v)))
    {
        return Some("bad_files");
    }
    if let (Some(d), Some(t)) = (
        map.get("files_done").and_then(Value::as_u64),
        map.get("files_total").and_then(Value::as_u64),
    ) && d > t
    {
        return Some("bad_files");
    }
    if let Some(problem) = map.get("current").and_then(current_problem) {
        return Some(problem);
    }
    if let Some(problem) = map.get("log").and_then(log_problem) {
        return Some(problem);
    }
    let Some(cancellable) = map.get("cancellable").and_then(Value::as_bool) else {
        return Some("bad_cancellable");
    };
    let (Some(started), Some(progressed), Some(updated)) = (
        instant_of(map, "started_at"),
        instant_of(map, "progressed_at"),
        instant_of(map, "updated_at"),
    ) else {
        return Some("bad_instant");
    };
    if !(started <= progressed && progressed <= updated) {
        return Some("instants_out_of_order");
    }
    let full = total.is_some_and(|t| t > 0 && done == t);
    if state == "running" {
        if full {
            return Some("full_while_running");
        }
        if ["outcome", "error", "resumable"]
            .iter()
            .any(|k| map.contains_key(*k))
        {
            return Some("closing_while_running");
        }
        return None;
    }
    let working = map
        .get("current")
        .is_some_and(|c| !c.is_null() && c.as_object().is_none_or(|o| !o.is_empty()));
    if cancellable || working {
        return Some("still_working_after_end");
    }
    if let Some(problem) = map.get("outcome").and_then(outcome_problem) {
        return Some(problem);
    }
    if state == "complete" {
        if !map.contains_key("outcome") {
            return Some("complete_without_outcome");
        }
        if map.contains_key("error") || map.contains_key("resumable") {
            return Some("error_on_complete");
        }
        if total.is_some_and(|t| t > 0 && done != t) {
            return Some("complete_not_full");
        }
        return None;
    }
    if !map.get("resumable").is_some_and(Value::is_boolean) {
        return Some("bad_resumable");
    }
    if state == "failed" {
        if !map.get("error").is_some_and(code_message_ok) {
            return Some("bad_error");
        }
    } else if map.contains_key("error") {
        return Some("error_on_cancelled");
    }
    None
}

/// §3.3 and §3.4 between two valid records of the same action, read in this order.
pub fn step_problem(before: &Value, after: &Value) -> Option<&'static str> {
    if before["state"] == "unknown" || after["state"] == "unknown" {
        return None;
    }
    if after["started_at"] != before["started_at"] {
        return None; // another action with the same id (§1)
    }
    if before["state"] != "running" && after["state"] == "running" {
        return Some("running_after_end");
    }
    let at = |r: &Value| r["updated_at"].as_str().and_then(instant_seconds);
    if let (Some(b), Some(a)) = (at(before), at(after))
        && a < b
    {
        return Some("updated_went_back");
    }
    if let (Some(b), Some(a)) = (fraction(before), fraction(after))
        && a < b
    {
        return Some("fraction_went_back");
    }
    None
}
