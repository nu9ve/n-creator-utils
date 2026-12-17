//! The file work of nu9ve-items-v1: the writer of one app folder (§3) and the readers of one folder or of the
//! whole root (§4).

use crate::{CONTRACT, Folder, is_app, is_month_file, next_problem, read_folder, value_problem};
use nu9ve_fs::{LockMode, SyncMode, atomic_write_with, lock, sync_file};
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// How long a writer waits for another process of the same app to finish.
const LOCK_TIMEOUT: Duration = Duration::from_secs(5);
/// A month file is read up to this size; a bigger one is skipped (§9: compaction comes before that).
const MAX_MONTH: u64 = 512 * 1024 * 1024;

/// Why a write did not happen.
#[derive(Debug)]
pub enum WriterError {
    /// The version is not valid (§2.5), with its code.
    Invalid(String),
    /// The writer refused it (§3): `bad_rev`, `kind_changed`, `created_at_changed`, `bad_seq`, `deleted_item`.
    Refused(&'static str),
    /// No element with that id in this folder.
    Unknown(String),
    Io(io::Error),
}

impl std::fmt::Display for WriterError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Invalid(code) => write!(f, "invalid version: {code}"),
            Self::Refused(code) => write!(f, "refused: {code}"),
            Self::Unknown(id) => write!(f, "no element {id}"),
            Self::Io(error) => write!(f, "{error}"),
        }
    }
}

impl std::error::Error for WriterError {}

impl From<io::Error> for WriterError {
    fn from(error: io::Error) -> Self {
        Self::Io(error)
    }
}

/// The writer of `items/<app>/` (§3). Every write takes the folder's lock and rereads the folder first, so two
/// processes of the same app never interleave.
#[derive(Clone, Debug)]
pub struct Writer {
    dir: PathBuf,
    app: String,
}

impl Writer {
    /// The writer of `app` under the root of §1, creating the folders (`0700` on Unix).
    pub fn open(root: &Path, app: &str) -> io::Result<Self> {
        if !is_app(app) {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "bad app name"));
        }
        let dir = root.join(app);
        create_private_dir(root)?;
        create_private_dir(&dir)?;
        create_private_dir(&dir.join("log"))?;
        Ok(Self {
            dir,
            app: app.to_owned(),
        })
    }

    pub fn app(&self) -> &str {
        &self.app
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    /// The folder as it is now (§4).
    pub fn read(&self) -> Folder {
        read_dir(&self.dir, &self.app)
    }

    /// A new element of `kind`. `fields` carries the rest of §2 (`privacy`, `text`, `body`…); the writer sets
    /// `contract`, `id`, `app`, `kind`, `rev`, `seq`, `created_at`, `updated_at` and `deleted`.
    pub fn create(&self, kind: &str, fields: Map<String, Value>) -> Result<Value, WriterError> {
        let id = nu9ve_json::uid().map_err(|e| io::Error::other(e.to_string()))?;
        let now = now_rfc3339();
        let mut doc = fields;
        doc.insert("id".into(), json!(id));
        doc.insert("kind".into(), json!(kind));
        doc.insert("created_at".into(), json!(now));
        self.write(doc, None)
    }

    /// A new version of `id`: its latest version with `changes` set on top (a `null` clears an optional field).
    pub fn update(&self, id: &str, changes: Map<String, Value>) -> Result<Value, WriterError> {
        self.write(changes, Some(id))
    }

    /// Deletes `id` (§3.1): a version without content, then the purge of its earlier versions.
    pub fn delete(&self, id: &str) -> Result<Value, WriterError> {
        let mut changes = Map::new();
        for (key, value) in [
            ("deleted", json!(true)),
            ("title", Value::Null),
            ("text", Value::Null),
            ("tags", json!([])),
            ("links", json!([])),
            ("files", json!([])),
            ("refs", json!([])),
            ("source", Value::Null),
            ("body", json!({})),
        ] {
            changes.insert(key.into(), value);
        }
        self.write(changes, Some(id))
    }

    fn write(&self, fields: Map<String, Value>, id: Option<&str>) -> Result<Value, WriterError> {
        let _lock = take_lock(&self.dir)?;
        let folder = self.read();
        let last = match id {
            Some(id) => Some(
                folder
                    .items
                    .get(id)
                    .cloned()
                    .ok_or_else(|| WriterError::Unknown(id.to_owned()))?,
            ),
            None => None,
        };
        // §3: a deleted id does not come back, whatever the new version says.
        if last.as_ref().is_some_and(|l| l["deleted"] == true) {
            return Err(WriterError::Refused("deleted_item"));
        }
        let mut doc = match &last {
            Some(last) => last.as_object().cloned().unwrap_or_default(),
            None => Map::new(),
        };
        for (key, value) in fields {
            doc.insert(key, value);
        }
        let rev = last
            .as_ref()
            .and_then(|l| l["rev"].as_u64())
            .map_or(1, |r| r + 1);
        let now = now_rfc3339();
        doc.insert("contract".into(), json!(CONTRACT));
        doc.insert("app".into(), json!(self.app));
        doc.insert("rev".into(), json!(rev));
        doc.insert("seq".into(), json!(folder.seq + 1));
        doc.insert(
            "updated_at".into(),
            json!(match doc.get("created_at").and_then(Value::as_str) {
                Some(created) if id.is_none() => created.to_owned(),
                _ => now.clone(),
            }),
        );
        doc.entry("deleted").or_insert(json!(false));
        let doc = Value::Object(doc);
        if let Some(code) = value_problem(&doc) {
            return Err(WriterError::Invalid(code));
        }
        if let Some(code) = next_problem(last.as_ref(), folder.seq, &doc) {
            return Err(WriterError::Refused(code));
        }
        let line = serde_json::to_string(&doc).map_err(|e| io::Error::other(e.to_string()))?;
        if line.len() > crate::MAX_LINE {
            return Err(WriterError::Invalid("too_large".into()));
        }
        // §3: the month of the write, never going back.
        let month = month_for(&folder, &now);
        append_line(&self.dir.join("log").join(format!("{month}.ndjson")), &line)?;
        let id = doc["id"].as_str().unwrap_or_default().to_owned();
        let mut after = folder;
        after.items.insert(id.clone(), doc.clone());
        after.seq += 1;
        after.month = Some(month);
        if doc["deleted"] == true {
            purge(&self.dir, &id, after.seq)?;
        }
        // The line already counts: a failed index only makes the next reader read more of the log.
        let _ = write_index(&self.dir, &self.app, &after);
        Ok(doc)
    }
}

/// The writer's lock of a folder, taken exclusively (§3). Held until the file is dropped.
pub(crate) fn take_lock(dir: &Path) -> io::Result<File> {
    let mut options = OpenOptions::new();
    options.create(true).truncate(false).write(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let lock_file = options.open(dir.join("writer.lock"))?;
    lock(&lock_file, LockMode::Exclusive, LOCK_TIMEOUT)?;
    Ok(lock_file)
}

/// §3: the month a line written now goes to, never going back from the folder's last one.
pub(crate) fn month_for(folder: &Folder, now: &str) -> String {
    match folder.month.as_deref() {
        Some(last_month) if last_month > &now[..7] => last_month.to_owned(),
        _ => now[..7].to_owned(),
    }
}

/// §3.1: rewrites each month with earlier versions of `id`, without them.
pub(crate) fn purge(dir: &Path, id: &str, tombstone_seq: u64) -> io::Result<()> {
    let log = dir.join("log");
    for entry in fs::read_dir(&log)? {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if !is_month_file(&name) || !entry.file_type()?.is_file() {
            continue;
        }
        let path = entry.path();
        let bytes = fs::read(&path)?;
        let mut kept = Vec::with_capacity(bytes.len());
        let mut changed = false;
        for line in bytes.split_inclusive(|b| *b == b'\n') {
            let content = line.strip_suffix(b"\n").unwrap_or(line);
            let earlier = serde_json::from_slice::<Value>(content)
                .ok()
                .is_some_and(|v| {
                    v["id"] == id && v["seq"].as_u64().is_some_and(|s| s < tombstone_seq)
                });
            if earlier {
                changed = true;
            } else {
                kept.extend_from_slice(line);
            }
        }
        if changed {
            atomic_write_with(&path, &kept, SyncMode::Plain)?;
            set_private(&path)?;
        }
    }
    Ok(())
}

/// §4.1: the index of a folder, written with a sibling temporary and rename.
pub(crate) fn write_index(dir: &Path, app: &str, folder: &Folder) -> io::Result<()> {
    let index = json!({
        "contract": CONTRACT,
        "app": app,
        "seq": folder.seq,
        "log_month": folder.month,
        "items": folder.items.values().collect::<Vec<_>>(),
    });
    let path = dir.join("index.json");
    let bytes = serde_json::to_vec(&index).map_err(|e| io::Error::other(e.to_string()))?;
    atomic_write_with(&path, &bytes, SyncMode::Plain)?;
    set_private(&path)
}

pub(crate) fn append_line(path: &Path, line: &str) -> io::Result<()> {
    let mut options = OpenOptions::new();
    options.create(true).append(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(path)?;
    let mut bytes = Vec::with_capacity(line.len() + 1);
    bytes.extend_from_slice(line.as_bytes());
    bytes.push(b'\n');
    file.write_all(&bytes)?;
    sync_file(&file, SyncMode::Plain)
}

pub(crate) fn create_private_dir(dir: &Path) -> io::Result<()> {
    let mut builder = fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::DirBuilderExt;
        builder.mode(0o700);
    }
    builder.create(dir)
}

pub(crate) fn set_private(path: &Path) -> io::Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(path, fs::Permissions::from_mode(0o600))?;
    }
    #[cfg(not(unix))]
    let _ = path;
    Ok(())
}

/// Reads a regular file (never through a link) up to `max` bytes; `None` when it is not one or is bigger.
pub(crate) fn read_capped(path: &Path, max: u64) -> Option<Vec<u8>> {
    let meta = fs::symlink_metadata(path).ok()?;
    if !meta.file_type().is_file() || meta.len() > max {
        return None;
    }
    let mut bytes = Vec::new();
    File::open(path)
        .ok()?
        .take(max + 1)
        .read_to_end(&mut bytes)
        .ok()?;
    (bytes.len() as u64 <= max).then_some(bytes)
}

pub(crate) fn read_dir(dir: &Path, app: &str) -> Folder {
    let index = read_capped(&dir.join("index.json"), crate::MAX_INDEX as u64);
    let mut logs = BTreeMap::new();
    if let Ok(entries) = fs::read_dir(dir.join("log")) {
        for entry in entries.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if is_month_file(&name)
                && let Some(bytes) = read_capped(&entry.path(), MAX_MONTH)
            {
                logs.insert(name, bytes);
            }
        }
    }
    read_folder(app, index.as_deref(), &logs)
}

/// §4: the folder of `app` under the root of §1.
pub fn read_app(root: &Path, app: &str) -> Folder {
    read_dir(&root.join(app), app)
}

/// §4, §5 and §5.1: every app folder under the root, by app, each joined with the replicas of that app (§1.1).
/// Folders that are not app names or replicas, and links, are skipped. A joined folder keeps the `seq` and month of
/// the local folder (none without one) and adds up the invalid lines and conflicts of all, those between folders
/// too. [`read_sources`] gives each folder apart, with its replica's `replica.json`.
pub fn read_root(root: &Path) -> BTreeMap<String, Folder> {
    let sources = crate::read_sources(root);
    let mut by_app: BTreeMap<&str, Vec<&crate::Source>> = BTreeMap::new();
    for source in &sources {
        by_app.entry(source.app.as_str()).or_default().push(source);
    }
    by_app
        .into_iter()
        .map(|(app, group)| {
            let mut folder = Folder::default();
            if let Some(local) = group.iter().find(|s| s.remote.is_none()) {
                folder.seq = local.folder.seq;
                folder.month = local.folder.month.clone();
            }
            folder.invalid = group.iter().map(|s| s.folder.invalid).sum();
            folder.conflicts = group.iter().map(|s| s.folder.conflicts).sum();
            let inputs: Vec<(&str, Vec<&Value>)> = group
                .iter()
                .map(|s| (s.path.as_str(), s.folder.items.values().collect()))
                .collect();
            let (winners, conflicts) = crate::join(&inputs);
            folder.conflicts += conflicts;
            for (key, winner) in winners {
                folder.items.insert(key.id, winner.version);
            }
            (app.to_owned(), folder)
        })
        .collect()
}

/// Now as RFC 3339 in UTC with milliseconds, as §2 writes it.
pub(crate) fn now_rfc3339() -> String {
    let since = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default();
    format_rfc3339(since.as_secs() as i64, since.subsec_millis())
}

/// RFC 3339 in UTC with milliseconds from seconds since the epoch.
pub(crate) fn format_rfc3339(secs: i64, millis: u32) -> String {
    let days = secs.div_euclid(86400);
    let rem = secs.rem_euclid(86400);
    let (y, m, d) = civil_from_days(days);
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}.{millis:03}Z",
        rem / 3600,
        rem % 3600 / 60,
        rem % 60
    )
}

/// The date of a day count since 1970-01-01 (Howard Hinnant's algorithm).
fn civil_from_days(z: i64) -> (i64, i64, i64) {
    let z = z + 719468;
    let era = if z >= 0 { z } else { z - 146096 } / 146097;
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + i64::from(m <= 2), m, d)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_and_reads_back_the_same_instant() {
        for secs in [0i64, 951_782_400, 1_765_648_931, 4_102_444_800] {
            let text = format_rfc3339(secs, 7);
            assert_eq!(crate::instant(&text), Some((secs, 7_000_000)), "{text}");
        }
    }
}
