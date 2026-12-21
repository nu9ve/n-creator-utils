//! 1.1: replicas of another machine's folder (§1.1), joined with the local ones by `(app, id)` (§5.1), and the
//! one process that writes them (§3.2).

use crate::writer::{
    append_line, create_private_dir, month_for, now_rfc3339, purge, read_capped, read_dir,
    set_private, take_lock, write_index,
};
use crate::{Folder, Key, WriterError, is_app, is_uuid4, value_problem};
use nu9ve_fs::{SyncMode, atomic_write_with};
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

/// §1.1: the folder of the replicas under the root.
pub const REMOTE: &str = "_remote";
/// §3.2: the contract of `replica.json`.
pub const REPLICA_CONTRACT: &str = "nu9ve-items-replica/1";
/// `replica.json` is read up to this size.
const MAX_STATE: u64 = 64 * 1024;

/// §1.1: a space id, `^[0-9a-z]{26}$`.
pub fn is_space_id(value: &str) -> bool {
    value.len() == 26
        && value
            .bytes()
            .all(|b| b.is_ascii_digit() || b.is_ascii_lowercase())
}

/// §1.1: whether a reader reads `_remote/<space_id>/<device_id>/<app>/`.
pub fn is_replica(space_id: &str, device_id: &str, app: &str) -> bool {
    is_space_id(space_id) && is_uuid4(device_id) && is_app(app)
}

/// §5.1: the version that wins for an `(app, id)` and the folder it came from (`<app>` or
/// `_remote/<space_id>/<device_id>/<app>`).
#[derive(Clone, Debug, PartialEq)]
pub struct Winner {
    pub version: Value,
    pub from: String,
}

fn local(path: &str) -> bool {
    !path.contains('/')
}

/// §5.1: joins folders by `(app, id)`: the higher `rev` wins; with the same `rev`, the local folder and then the
/// replica first in byte order of its path. The same `rev` with other content counts as a conflict. `folders` are
/// `(path, latest versions)`. Returns the winners and the conflicts.
pub fn join(folders: &[(&str, Vec<&Value>)]) -> (BTreeMap<Key, Winner>, usize) {
    let mut order: Vec<&(&str, Vec<&Value>)> = folders.iter().collect();
    order.sort_by(|a, b| (!local(a.0), a.0.as_bytes()).cmp(&(!local(b.0), b.0.as_bytes())));
    let mut best: BTreeMap<Key, Winner> = BTreeMap::new();
    let mut conflicts = 0;
    for (path, versions) in order {
        for doc in versions {
            let key = Key {
                app: doc["app"].as_str().unwrap_or_default().into(),
                id: doc["id"].as_str().unwrap_or_default().into(),
            };
            match best.get(&key) {
                Some(seen) if doc["rev"].as_u64() <= seen.version["rev"].as_u64() => {
                    if doc["rev"] == seen.version["rev"] && **doc != seen.version {
                        conflicts += 1;
                    }
                }
                _ => {
                    best.insert(
                        key,
                        Winner {
                            version: (*doc).clone(),
                            from: (*path).to_owned(),
                        },
                    );
                }
            }
        }
    }
    (best, conflicts)
}

/// What applying a source's lines to a replica gives (§3.2).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Applied {
    /// The versions written, each with the replica's own `seq`.
    pub written: Vec<Value>,
    /// The replica's last `seq` after them.
    pub seq: u64,
    /// The highest origin `seq` among the lines, if any had one.
    pub seq_applied: Option<u64>,
    pub invalid: usize,
    pub skipped: usize,
    pub conflicts: usize,
}

fn without_seq(doc: &Value) -> Map<String, Value> {
    let mut fields = doc.as_object().cloned().unwrap_or_default();
    fields.remove("seq");
    fields
}

/// §3.2, pure: what the writer of a replica of `(device_id, app)` writes from the source's `lines` (in their
/// origin order), given the replica's latest versions by id and its last `seq`.
pub fn replica_apply(
    latest: &BTreeMap<String, Value>,
    seq: u64,
    lines: &[Value],
    device_id: &str,
    app: &str,
) -> Applied {
    let mut latest = latest.clone();
    let mut out = Applied {
        seq,
        ..Applied::default()
    };
    for line in lines {
        if let Some(origin) = line.get("seq").and_then(Value::as_u64) {
            out.seq_applied = Some(out.seq_applied.map_or(origin, |s| s.max(origin)));
        }
        if value_problem(line).is_some() || line["app"] != app || line["device_id"] != device_id {
            out.invalid += 1;
            continue;
        }
        let id = line["id"].as_str().unwrap_or_default().to_owned();
        if let Some(seen) = latest.get(&id) {
            if line["kind"] != seen["kind"] || line["created_at"] != seen["created_at"] {
                out.invalid += 1;
                continue;
            }
            if seen["deleted"] == true || line["rev"].as_u64() < seen["rev"].as_u64() {
                out.skipped += 1;
                continue;
            }
            if line["rev"] == seen["rev"] {
                if without_seq(line) == without_seq(seen) {
                    out.skipped += 1;
                    continue;
                }
                out.conflicts += 1;
            }
        }
        out.seq += 1;
        let mut doc = line.clone();
        doc["seq"] = json!(out.seq);
        latest.insert(id, doc.clone());
        out.written.push(doc);
    }
    out
}

/// A replica's place under `_remote/` and its `replica.json`, if it has a valid one.
#[derive(Clone, Debug, PartialEq)]
pub struct Remote {
    pub space_id: String,
    pub device_id: String,
    pub state: Option<Value>,
}

/// One folder under the root: an app's own (`remote` is `None`) or a replica.
#[derive(Clone, Debug, PartialEq)]
pub struct Source {
    /// `<app>` or `_remote/<space_id>/<device_id>/<app>`, with `/` on every system.
    pub path: String,
    pub app: String,
    pub dir: PathBuf,
    pub folder: Folder,
    pub remote: Option<Remote>,
}

fn dirs(path: &Path) -> Vec<(String, PathBuf)> {
    let mut out: Vec<(String, PathBuf)> = fs::read_dir(path)
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| e.file_type().is_ok_and(|t| t.is_dir()))
        .map(|e| (e.file_name().to_string_lossy().into_owned(), e.path()))
        .collect();
    out.sort();
    out
}

fn read_state(dir: &Path, space_id: &str, device_id: &str, app: &str) -> Option<Value> {
    let bytes = read_capped(&dir.join("replica.json"), MAX_STATE)?;
    let state: Value = serde_json::from_slice(&bytes).ok()?;
    (state["contract"] == REPLICA_CONTRACT
        && state["space_id"] == space_id
        && state["device_id"] == device_id
        && state["app"] == app)
        .then_some(state)
}

/// §1.1: every folder under the root, the apps' own first and then the replicas, each in byte order of its path.
/// Names that are not app names, space ids or UUID 4, and links, are skipped.
pub fn read_sources(root: &Path) -> Vec<Source> {
    let mut sources = Vec::new();
    for (name, dir) in dirs(root) {
        if is_app(&name) {
            sources.push(Source {
                path: name.clone(),
                folder: read_dir(&dir, &name),
                app: name,
                dir,
                remote: None,
            });
        }
    }
    for (space_id, space_dir) in dirs(&root.join(REMOTE)) {
        if !is_space_id(&space_id) {
            continue;
        }
        for (device_id, device_dir) in dirs(&space_dir) {
            if !is_uuid4(&device_id) {
                continue;
            }
            for (app, dir) in dirs(&device_dir) {
                if !is_app(&app) {
                    continue;
                }
                sources.push(Source {
                    path: format!("{REMOTE}/{space_id}/{device_id}/{app}"),
                    folder: read_dir(&dir, &app),
                    remote: Some(Remote {
                        state: read_state(&dir, &space_id, &device_id, &app),
                        space_id: space_id.clone(),
                        device_id: device_id.clone(),
                    }),
                    app,
                    dir,
                });
            }
        }
    }
    sources
}

/// The writer of one replica (§3.2): the one process of the machine that brings a source; never an app.
#[derive(Clone, Debug)]
pub struct ReplicaWriter {
    dir: PathBuf,
    space_id: String,
    device_id: String,
    app: String,
}

impl ReplicaWriter {
    /// The writer of `_remote/<space_id>/<device_id>/<app>/` under the root of §1, creating its folders.
    pub fn open(root: &Path, space_id: &str, device_id: &str, app: &str) -> io::Result<Self> {
        if !is_replica(space_id, device_id, app) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "not a replica's place",
            ));
        }
        let dir = root.join(REMOTE).join(space_id).join(device_id).join(app);
        create_private_dir(root)?;
        create_private_dir(&dir.join("log"))?;
        Ok(Self {
            dir,
            space_id: space_id.into(),
            device_id: device_id.into(),
            app: app.into(),
        })
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    /// The replica as it is now (§4).
    pub fn read(&self) -> Folder {
        read_dir(&self.dir, &self.app)
    }

    /// Its `replica.json`, if valid.
    pub fn state(&self) -> Option<Value> {
        read_state(&self.dir, &self.space_id, &self.device_id, &self.app)
    }

    /// §3.2: applies the source's `lines` (in their origin order), then rewrites `replica.json` with `writer` (the
    /// head's), the `extra` fields of the transport (its cursor) and the counts.
    pub fn apply(
        &self,
        lines: &[Value],
        writer: &Value,
        extra: &Map<String, Value>,
    ) -> Result<Applied, WriterError> {
        let _lock = take_lock(&self.dir)?;
        let before = self.state();
        let folder = self.read();
        let applied = write_lines(&self.dir, &self.app, folder, lines, &self.device_id)?;
        self.write_state(before.as_ref(), &applied, writer, extra)?;
        Ok(applied)
    }

    /// §3.2 and §10.3: writes the whole replica again from `versions` (the base's, by id, then the lines after it)
    /// beside the old one, and swaps them with rename.
    pub fn rebuild(
        &self,
        versions: &[Value],
        writer: &Value,
        extra: &Map<String, Value>,
    ) -> Result<Applied, WriterError> {
        let lock = take_lock(&self.dir)?;
        let before = self.state();
        let unique = nu9ve_json::uid().map_err(|e| io::Error::other(e.to_string()))?;
        let parent = self.dir.parent().unwrap_or(Path::new("."));
        let fresh = parent.join(format!("{}.rebuild-{unique}", self.app));
        create_private_dir(&fresh.join("log"))?;
        let built = (|| {
            let applied = write_lines(
                &fresh,
                &self.app,
                Folder::default(),
                versions,
                &self.device_id,
            )?;
            let mut previous = before.clone();
            if let Some(Value::Object(state)) = previous.as_mut() {
                state.remove("seq_applied");
            }
            write_state_at(
                &fresh,
                self.fields(),
                previous.as_ref(),
                &applied,
                writer,
                extra,
            )?;
            Ok::<_, WriterError>(applied)
        })();
        let applied = match built {
            Ok(applied) => applied,
            Err(e) => {
                let _ = fs::remove_dir_all(&fresh);
                return Err(e);
            }
        };
        let old = parent.join(format!("{}.old-{unique}", self.app));
        // Windows does not rename a folder with a file open inside, and the lock is one: it is let go just
        // before the swap. The replica has a single writer (§3.2), and a swap that fails leaves the old folder.
        #[cfg(windows)]
        drop(lock);
        if let Err(e) = fs::rename(&self.dir, &old) {
            let _ = fs::remove_dir_all(&fresh);
            return Err(e.into());
        }
        if let Err(e) = fs::rename(&fresh, &self.dir) {
            let _ = fs::rename(&old, &self.dir);
            return Err(e.into());
        }
        let _ = fs::remove_dir_all(&old);
        #[cfg(not(windows))]
        drop(lock);
        Ok(applied)
    }

    /// Removes this replica and its cursor; the source stays where it came from.
    pub fn forget(self) -> io::Result<()> {
        match fs::remove_dir_all(&self.dir) {
            Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e),
            _ => Ok(()),
        }
    }

    fn fields(&self) -> [(&'static str, &str); 3] {
        [
            ("space_id", &self.space_id),
            ("device_id", &self.device_id),
            ("app", &self.app),
        ]
    }

    fn write_state(
        &self,
        before: Option<&Value>,
        applied: &Applied,
        writer: &Value,
        extra: &Map<String, Value>,
    ) -> io::Result<()> {
        write_state_at(&self.dir, self.fields(), before, applied, writer, extra)
    }
}

/// §1.1: removes every replica of a space this machine leaves. They are copies.
pub fn forget_space(root: &Path, space_id: &str) -> io::Result<()> {
    if !is_space_id(space_id) {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "not a space id",
        ));
    }
    match fs::remove_dir_all(root.join(REMOTE).join(space_id)) {
        Err(e) if e.kind() != io::ErrorKind::NotFound => Err(e),
        _ => Ok(()),
    }
}

/// Applies `lines` to the folder at `dir` (already locked) and writes them, the purges and the index.
fn write_lines(
    dir: &Path,
    app: &str,
    mut folder: Folder,
    lines: &[Value],
    device_id: &str,
) -> Result<Applied, WriterError> {
    let applied = replica_apply(&folder.items, folder.seq, lines, device_id, app);
    if applied.written.is_empty() {
        return Ok(applied);
    }
    let now = now_rfc3339();
    let month = month_for(&folder, &now);
    let mut text = Vec::with_capacity(applied.written.len());
    for doc in &applied.written {
        let line = serde_json::to_string(doc).map_err(|e| io::Error::other(e.to_string()))?;
        if line.len() > crate::MAX_LINE {
            return Err(WriterError::Invalid("too_large".into()));
        }
        text.push(line);
    }
    append_line(
        &dir.join("log").join(format!("{month}.ndjson")),
        &text.join("\n"),
    )?;
    for doc in &applied.written {
        let id = doc["id"].as_str().unwrap_or_default().to_owned();
        folder.items.insert(id, doc.clone());
    }
    // §3.1: a deletion purges the earlier versions of its id, also those written in this same batch.
    for doc in applied.written.iter().filter(|d| d["deleted"] == true) {
        purge(
            dir,
            doc["id"].as_str().unwrap_or_default(),
            doc["seq"].as_u64().unwrap_or(0),
        )?;
    }
    folder.seq = applied.seq;
    folder.month = Some(month);
    let _ = write_index(dir, app, &folder);
    Ok(applied)
}

fn write_state_at(
    dir: &Path,
    place: [(&'static str, &str); 3],
    before: Option<&Value>,
    applied: &Applied,
    writer: &Value,
    extra: &Map<String, Value>,
) -> io::Result<()> {
    let mut state = extra.clone();
    for (key, value) in place {
        state.insert(key.into(), json!(value));
    }
    let previous = |key: &str| before.and_then(|b| b[key].as_u64());
    let seq_applied = match (previous("seq_applied"), applied.seq_applied) {
        (Some(a), Some(b)) => a.max(b),
        (a, b) => a.or(b).unwrap_or(0),
    };
    state.insert("contract".into(), json!(REPLICA_CONTRACT));
    state.insert("seq_applied".into(), json!(seq_applied));
    state.insert("writer".into(), writer.clone());
    state.insert(
        "conflicts".into(),
        json!(previous("conflicts").unwrap_or(0) + applied.conflicts as u64),
    );
    state.insert("updated_at".into(), json!(now_rfc3339()));
    let path = dir.join("replica.json");
    let bytes =
        serde_json::to_vec(&Value::Object(state)).map_err(|e| io::Error::other(e.to_string()))?;
    atomic_write_with(&path, &bytes, SyncMode::Plain)?;
    set_private(&path)
}
