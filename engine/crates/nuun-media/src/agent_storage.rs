//! Python `media/agent_storage.py`: `storage_collections`, the space held by folders that are not media,
//! starting with the agents' (`~/.claude`, `~/.codex`, `~/Library/Application Support/Claude`).
//!
//! Only metadata: folders are listed and every entry is `lstat`ed; no file is opened, no link is followed and
//! the walk never leaves the root's device. Only each root's first-level names are returned; deeper names (which
//! carry repository paths and session ids) are summed into their first-level part. Freeing a cache is a hint
//! for a reviewed plan, never an action. Weekly growth counts each file in the week it appeared (macOS birth
//! time, else mtime). tests/test_agent_storage.py keeps this equal to Python on a fixture.

use nu9ve_json::{Result, require};
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet};
use std::fs::{self, Metadata};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

const CLASSES: [&str; 5] = ["history", "state", "cache", "logs", "other"];
const WEEKS: i64 = 8;
const DAY: i64 = 86400;

type Rules = &'static [(&'static str, &'static str)];

/// agent_storage.py `ROOTS`: the first matching glob wins; a name that matches none is `other`.
const ROOTS: [(&str, &str, &[&str], Rules); 3] = [
    (
        "claude_code",
        "Claude Code",
        &[".claude"],
        &[
            ("projects", "history"),
            ("file-history", "history"),
            ("history.jsonl", "history"),
            ("todos", "history"),
            ("plans", "history"),
            ("transcripts", "history"),
            ("shell-snapshots", "cache"),
            ("session-env", "cache"),
            ("statsig", "cache"),
            ("cache", "cache"),
            ("paste-cache", "cache"),
            ("image-cache", "cache"),
            ("ide", "cache"),
            ("debug", "logs"),
            ("logs", "logs"),
            ("telemetry", "logs"),
            ("settings*.json", "state"),
            ("*.md", "state"),
            ("agents", "state"),
            ("commands", "state"),
            ("skills", "state"),
            ("plugins", "state"),
            ("hooks", "state"),
            ("keybindings.json", "state"),
            (".credentials.json", "state"),
            ("memory", "state"),
            (".claude.json", "state"),
            ("backups", "state"),
            ("state", "state"),
            (".last-cleanup", "state"),
            ("sessions", "history"),
            ("mcp-needs-auth-cache.json", "cache"),
        ],
    ),
    (
        "codex",
        "Codex",
        &[".codex"],
        &[
            ("sessions", "history"),
            ("archived_sessions", "history"),
            ("history.jsonl", "history"),
            ("thread_history*.sqlite*", "history"),
            ("log", "logs"),
            ("logs", "logs"),
            ("logs_*.sqlite*", "logs"),
            ("cache", "cache"),
            ("tmp", "cache"),
            (".tmp", "cache"),
            ("models_cache.json", "cache"),
            ("config.toml", "state"),
            ("auth.json", "state"),
            ("*.md", "state"),
            ("prompts", "state"),
            ("skills", "state"),
            ("rules", "state"),
            ("memories", "state"),
            ("version.json", "state"),
            ("state*.sqlite*", "state"),
            ("session_index.jsonl*", "history"),
            ("attachments", "history"),
            ("generated_images", "history"),
            ("visualizations", "history"),
            ("dictation-history", "history"),
            ("transcription-history.jsonl", "history"),
            ("*.tmp-*", "cache"),
            ("shell_snapshots", "cache"),
            ("vendor_imports", "cache"),
            ("plugins", "state"),
            ("goals_*.sqlite*", "state"),
            ("memories_*.sqlite*", "state"),
            ("queue_*.sqlite*", "state"),
            (".codex-global-state.json*", "state"),
            ("*.lock", "state"),
        ],
    ),
    (
        "claude_app",
        "Claude (app)",
        &["Library", "Application Support", "Claude"],
        &[
            ("Cache", "cache"),
            ("Code Cache", "cache"),
            ("GPUCache", "cache"),
            ("*Dawn*Cache", "cache"),
            ("GPUPersistentCache", "cache"),
            ("VideoDecodeStats", "cache"),
            ("fcache", "cache"),
            ("claude-code-spare", "cache"),
            ("ShaderCache", "cache"),
            ("GrShaderCache", "cache"),
            ("Service Worker", "cache"),
            ("Shared Dictionary", "cache"),
            ("claude-code", "cache"),
            ("claude-code-vm", "cache"),
            ("logs", "logs"),
            ("Crashpad", "logs"),
            ("sentry", "logs"),
            ("IndexedDB", "state"),
            ("Local Storage", "state"),
            ("Session Storage", "state"),
            ("WebStorage", "state"),
            ("blob_storage", "state"),
            ("Preferences", "state"),
            ("*.json", "state"),
            ("Cookies*", "state"),
            ("Network Persistent State", "state"),
            ("TransportSecurity", "state"),
            ("Trust Tokens*", "state"),
            ("local-agent-mode-sessions", "history"),
            ("claude-code-sessions", "history"),
            ("side-session-notes", "history"),
            ("DIPS*", "state"),
            ("Local State", "state"),
            ("Extension State", "state"),
            ("shared_proto_db", "state"),
        ],
    ),
];

/// `fnmatch.fnmatchcase` for the patterns above, which only use `*`.
pub(crate) fn glob(pattern: &str, name: &str) -> bool {
    let (p, n) = (pattern.as_bytes(), name.as_bytes());
    let (mut i, mut j, mut star, mut mark) = (0, 0, None, 0);
    while j < n.len() {
        if i < p.len() && p[i] == b'*' {
            star = Some(i);
            mark = j;
            i += 1;
        } else if i < p.len() && p[i] == n[j] {
            i += 1;
            j += 1;
        } else if let Some(s) = star {
            i = s + 1;
            mark += 1;
            j = mark;
        } else {
            return false;
        }
    }
    p[i..].iter().all(|c| *c == b'*')
}

/// (part, class): names matched by a glob share one part named by the glob; an unmatched name is its own
/// `other` part.
pub fn classify(rules: Rules, name: &str) -> (String, &'static str) {
    rules
        .iter()
        .find(|(pattern, _)| glob(pattern, name))
        .map_or((name.to_string(), "other"), |(pattern, kind)| {
            let key = if pattern.contains('*') { pattern } else { name };
            (key.to_string(), kind)
        })
}

fn week_start(day: i64) -> i64 {
    day - (day + 3).rem_euclid(7)
}

/// Days since 1970-01-01 to a civil date (Howard Hinnant's `civil_from_days`).
fn civil(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + i64::from(m <= 2), m, d)
}

fn date(day: i64) -> String {
    let (y, m, d) = civil(day);
    format!("{y:04}-{m:02}-{d:02}")
}

fn iso(seconds: i64) -> Value {
    if seconds == 0 {
        return Value::Null;
    }
    let (day, rest) = (seconds.div_euclid(DAY), seconds.rem_euclid(DAY));
    json!(format!(
        "{}T{:02}:{:02}:{:02}Z",
        date(day),
        rest / 3600,
        rest / 60 % 60,
        rest % 60
    ))
}

#[derive(Default, Clone, Copy)]
struct Total {
    files: u64,
    bytes: u64,
    allocated: u64,
}

impl Total {
    fn add(&mut self, other: Self) {
        self.files += other.files;
        self.bytes += other.bytes;
        self.allocated += other.allocated;
    }
    fn view(self) -> Value {
        json!({"files": self.files, "bytes": self.bytes, "allocated": self.allocated})
    }
}

#[cfg(unix)]
fn identity(stat: &Metadata) -> (u64, u64, u64, u64) {
    use std::os::unix::fs::MetadataExt;
    (stat.dev(), stat.ino(), stat.nlink(), stat.blocks() * 512)
}

#[cfg(not(unix))]
fn identity(_: &Metadata) -> (u64, u64, u64, u64) {
    (0, 0, 1, 0)
}

fn seconds(time: std::io::Result<SystemTime>) -> f64 {
    time.ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map_or(0.0, |d| d.as_secs_f64())
}

fn mtime(stat: &Metadata) -> f64 {
    seconds(stat.modified())
}

/// agent_storage.py `_created`: macOS birth time, else mtime (Python has `st_birthtime` only there).
fn created(stat: &Metadata) -> f64 {
    if cfg!(target_os = "macos") {
        seconds(stat.created().or_else(|_| stat.modified()))
    } else {
        mtime(stat)
    }
}

struct Walk {
    seen: HashSet<(u64, u64)>,
    unreadable: u64,
    first_week: i64,
    weeks: HashMap<i64, [u64; 5]>,
}

struct Part {
    total: Total,
    newest: i64,
}

impl Walk {
    fn list(path: &Path) -> std::io::Result<Vec<(PathBuf, Metadata)>> {
        let mut children = Vec::new();
        for entry in fs::read_dir(path)? {
            let entry = entry?;
            children.push((entry.path(), fs::symlink_metadata(entry.path())?));
        }
        children.sort_by(|a, b| a.0.cmp(&b.0));
        Ok(children)
    }

    fn entry(&mut self, path: &Path, stat: &Metadata, device: u64, kind: usize, part: &mut Part) {
        let (dev, ino, nlink, blocks) = identity(stat);
        if stat.is_dir() {
            if dev != device {
                return;
            }
            match Self::list(path) {
                Ok(children) => {
                    for (child, child_stat) in children {
                        self.entry(&child, &child_stat, device, kind, part);
                    }
                }
                Err(_) => self.unreadable += 1,
            }
            return;
        }
        if nlink > 1 && !self.seen.insert((dev, ino)) {
            return;
        }
        let allocated = if blocks > 0 { blocks } else { stat.len() };
        part.total.add(Total {
            files: 1,
            bytes: stat.len(),
            allocated,
        });
        part.newest = part.newest.max(mtime(stat) as i64);
        let start = week_start((created(stat) / DAY as f64).floor() as i64);
        if start >= self.first_week {
            self.weeks.entry(start).or_default()[kind] += allocated;
        }
    }

    fn root(&mut self, home: &Path, spec: &(&str, &str, &[&str], Rules)) -> (Value, [Total; 5]) {
        let (id, name, rel, rules) = *spec;
        let mut classes = [Total::default(); 5];
        let mut view = json!({"id": id, "name": name, "path": format!("~/{}", rel.join("/")), "state": "ok",
                              "files": 0, "bytes": 0, "allocated": 0, "newest": null,
                              "classes": CLASSES.iter().map(|k| (k.to_string(), Total::default().view())).collect::<serde_json::Map<_, _>>(),
                              "parts": [], "unreadable": 0});
        let path = rel.iter().fold(home.to_path_buf(), |p, part| p.join(part));
        let top = match fs::metadata(&path) {
            Ok(top) if top.is_dir() => top,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                view["state"] = json!("missing");
                return (view, classes);
            }
            _ => {
                view["state"] = json!("unreadable");
                return (view, classes);
            }
        };
        let Ok(children) = Self::list(&path) else {
            view["state"] = json!("unreadable");
            return (view, classes);
        };
        let device = identity(&top).0;
        let before = self.unreadable;
        let (mut total, mut newest) = (Total::default(), 0);
        let mut keyed: Vec<(String, &str, Part)> = Vec::new();
        for (child, stat) in children {
            let child_name = child
                .file_name()
                .map(|n| n.to_string_lossy().into_owned())
                .unwrap_or_default();
            let (key, kind) = classify(rules, &child_name);
            let index = CLASSES.iter().position(|k| *k == kind).unwrap_or(4);
            let slot = match keyed.iter().position(|p| p.0 == key) {
                Some(slot) => slot,
                None => {
                    keyed.push((
                        key,
                        kind,
                        Part {
                            total: Total::default(),
                            newest: 0,
                        },
                    ));
                    keyed.len() - 1
                }
            };
            self.entry(&child, &stat, device, index, &mut keyed[slot].2);
        }
        let mut parts = Vec::new();
        for (key, kind, part) in keyed {
            let index = CLASSES.iter().position(|k| *k == kind).unwrap_or(4);
            total.add(part.total);
            classes[index].add(part.total);
            newest = newest.max(part.newest);
            parts.push((part.total.allocated, key, kind, part));
        }
        parts.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
        view["files"] = json!(total.files);
        view["bytes"] = json!(total.bytes);
        view["allocated"] = json!(total.allocated);
        view["newest"] = iso(newest);
        view["unreadable"] = json!(self.unreadable - before);
        for (i, kind) in CLASSES.iter().enumerate() {
            view["classes"][*kind] = classes[i].view();
        }
        view["parts"] = parts
            .into_iter()
            .map(|(_, name, kind, part)| {
                json!({"name": name, "class": kind, "files": part.total.files, "bytes": part.total.bytes,
                       "allocated": part.total.allocated, "newest": iso(part.newest)})
            })
            .collect();
        (view, classes)
    }
}

/// The agents' folders under `home` that exist, as `(id, name, path)`, without measuring them (F7b: the Agentes
/// collection in `data_catalog`).
pub(crate) fn roots(home: &Path) -> Vec<(&'static str, &'static str, PathBuf)> {
    ROOTS
        .iter()
        .map(|(id, name, parts, _)| {
            (
                *id,
                *name,
                parts
                    .iter()
                    .fold(home.to_path_buf(), |p, part| p.join(part)),
            )
        })
        .filter(|(_, _, path)| path.is_dir())
        .collect()
}

/// The `agents` collection under `home`, measured at `now` (seconds since the epoch).
pub fn collections(home: &Path, now: f64) -> Value {
    let this_week = week_start((now / DAY as f64).floor() as i64);
    let first_week = this_week - 7 * WEEKS;
    let mut walk = Walk {
        seen: HashSet::new(),
        unreadable: 0,
        first_week,
        weeks: HashMap::new(),
    };
    let mut classes = [Total::default(); 5];
    let mut roots = Vec::new();
    for spec in &ROOTS {
        let (view, totals) = walk.root(home, spec);
        for (i, total) in totals.iter().enumerate() {
            classes[i].add(*total);
        }
        roots.push(view);
    }
    let mut weeks = Vec::new();
    let mut start = first_week;
    while start <= this_week {
        let row = walk.weeks.get(&start).copied().unwrap_or_default();
        weeks.push((start < this_week, row, json!({
            "start": date(start), "complete": start < this_week, "allocated": row.iter().sum::<u64>(),
            "classes": CLASSES.iter().zip(row).map(|(k, v)| (k.to_string(), json!(v))).collect::<serde_json::Map<_, _>>(),
        })));
        start += 7;
    }
    let full: Vec<_> = weeks.iter().filter(|w| w.0).map(|w| w.1).collect();
    let full = &full[full.len().saturating_sub(4)..];
    let count = full.len().max(1) as u64;
    let mut total = Total::default();
    for class in classes {
        total.add(class);
    }
    let agents = json!({
        "id": "agents", "name": "Agentes", "basis": "metadata", "measured_at": iso(now as i64),
        "files": total.files, "bytes": total.bytes, "allocated": total.allocated,
        "classes": CLASSES.iter().zip(classes).map(|(k, v)| (k.to_string(), v.view())).collect::<serde_json::Map<_, _>>(),
        "roots": roots,
        "growth": {"basis": if cfg!(target_os = "macos") { "created" } else { "mtime" }, "weeks": weeks.into_iter().map(|w| w.2).collect::<Vec<_>>(),
                   "weekly_average": full.iter().map(|r| r.iter().sum::<u64>()).sum::<u64>() / count,
                   "history_weekly_average": full.iter().map(|r| r[0]).sum::<u64>() / count},
        "release": {"automatic": false, "candidates": classes[2].allocated, "needs": "reviewed_plan"},
    });
    json!({"collections": [agents]})
}

/// The `storage_collections` method: the home folder is `HOME` (`USERPROFILE` on Windows), as Python's
/// `os.path.expanduser('~')`.
pub fn call(params: &Value) -> Result<Value> {
    require(
        params.as_object().is_none_or(|p| p.is_empty()),
        "invalid_params",
        "storage_collections accepts an empty params object.",
    )?;
    let home = std::env::var_os("HOME")
        .or_else(|| std::env::var_os("USERPROFILE"))
        .map(PathBuf::from)
        .unwrap_or_default();
    let now = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0.0, |d| d.as_secs_f64());
    Ok(collections(&home, now))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn globs_match_like_fnmatchcase() {
        assert!(glob(
            "thread_history*.sqlite*",
            "thread_history_1.sqlite-wal"
        ));
        assert!(glob("Dawn*Cache", "DawnGraphiteCache"));
        assert!(!glob("*.md", "notes.mdx"));
        assert!(!glob("Cache", "cache"));
        assert_eq!(
            classify(ROOTS[1].3, "logs_2.sqlite"),
            ("logs_*.sqlite*".into(), "logs")
        );
        assert_eq!(
            classify(ROOTS[1].3, "sessions"),
            ("sessions".into(), "history")
        );
        assert_eq!(
            classify(ROOTS[0].3, "unknown-dir"),
            ("unknown-dir".into(), "other")
        );
    }

    #[cfg(unix)]
    const SECRET: &str = "TOKEN=sk-fixture-never-printed";

    #[cfg(unix)]
    /// tests/test_agent_storage.py `write`: `size` bytes starting with `text`, modified `age_days` before `now`.
    fn write(path: &Path, size: usize, age_days: f64, now: f64, text: &str) -> PathBuf {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        let mut bytes = text.as_bytes().to_vec();
        bytes.resize(size, b'x');
        fs::write(path, bytes).unwrap();
        let stamp = UNIX_EPOCH + std::time::Duration::from_secs_f64(now - age_days * DAY as f64);
        fs::File::options()
            .write(true)
            .open(path)
            .unwrap()
            .set_modified(stamp)
            .unwrap();
        path.to_path_buf()
    }

    /// tests/test_agent_storage.py `fixture`: a fixture home, never the real one.
    #[cfg(unix)]
    struct Home {
        _temp: tempfile::TempDir,
        home: PathBuf,
        now: f64,
    }

    #[cfg(unix)]
    fn home() -> Home {
        let temp = tempfile::tempdir().unwrap();
        let home = temp.path().canonicalize().unwrap().join("home");
        let now = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_secs_f64();
        let w = |rel: &str, size, age, text| write(&home.join(rel), size, age, now, text);
        let repo = ".claude/projects/-Users-someone-secret-repo";
        w(&format!("{repo}/session-id-1234.jsonl"), 5000, 0.0, SECRET);
        w(&format!("{repo}/older.jsonl"), 3000, 15.0, "");
        w(".claude/file-history/abc/v1", 700, 15.0, "");
        // Counted once.
        fs::hard_link(
            home.join(".claude/file-history/abc/v1"),
            home.join(".claude/file-history/abc/v1-link"),
        )
        .unwrap();
        // Outside the growth window.
        w(".claude/history.jsonl", 300, 200.0, "");
        w(".claude/shell-snapshots/snapshot-zsh.sh", 400, 1.0, "");
        w(".claude/debug/trace.txt", 200, 1.0, "");
        w(".claude/settings.json", 100, 30.0, "");
        // An unknown name: other, never cache.
        w(".claude/mystery/thing.bin", 50, 1.0, "");
        let outside = w("outside/big.bin", 1_000_000, 1.0, "");
        // The link, never its target.
        std::os::unix::fs::symlink(&outside, home.join(".claude/projects/link-to-big")).unwrap();
        w(
            ".codex/sessions/2026/11/10/rollout-private.jsonl.zst",
            6000,
            8.0,
            "",
        );
        w(
            ".codex/archived_sessions/rollout-old.jsonl.zst",
            900,
            60.0,
            "",
        );
        w(".codex/thread_history_1.sqlite", 4000, 0.0, "");
        w(".codex/thread_history_1.sqlite-wal", 100, 0.0, "");
        w(".codex/logs_2.sqlite", 2000, 0.0, "");
        w(".codex/config.toml", 80, 90.0, "");
        // Temporary files with ids: one part.
        w(".codex/..state.json.tmp-1784-0f1e2d3c-uuid-a", 30, 3.0, "");
        w(".codex/..state.json.tmp-1785-0f1e2d3c-uuid-b", 20, 3.0, "");
        let app = "Library/Application Support/Claude";
        w(&format!("{app}/Cache/Cache_Data/data_0"), 8000, 2.0, "");
        w(&format!("{app}/Code Cache/js/index"), 1500, 2.0, "");
        w(&format!("{app}/DawnGraphiteCache/data_1"), 500, 2.0, "");
        w(&format!("{app}/claude-code/2.1.0/claude"), 9000, 20.0, "");
        w(
            &format!("{app}/IndexedDB/https_claude.ai_0.indexeddb.leveldb/000003.log"),
            1200,
            1.0,
            "",
        );
        w(&format!("{app}/config.json"), 60, 1.0, "");
        Home {
            _temp: temp,
            home,
            now,
        }
    }

    #[cfg(unix)]
    fn agents(answer: &Value) -> &Value {
        &answer["collections"][0]
    }

    #[cfg(unix)]
    fn root<'a>(answer: &'a Value, id: &str) -> &'a Value {
        agents(answer)["roots"]
            .as_array()
            .unwrap()
            .iter()
            .find(|r| r["id"] == id)
            .unwrap()
    }

    #[cfg(unix)]
    fn part<'a>(root: &'a Value, name: &str) -> &'a Value {
        root["parts"]
            .as_array()
            .unwrap()
            .iter()
            .find(|p| p["name"] == name)
            .unwrap()
    }

    /// test_classes_and_bytes_from_metadata: a hard link counts once, a symlink is the link, not its target.
    #[cfg(unix)]
    #[test]
    fn classes_and_bytes_come_from_metadata() {
        let h = home();
        let answer = collections(&h.home, h.now);
        let claude = root(&answer, "claude_code");
        assert_eq!(claude["state"], "ok");
        let history = part(claude, "file-history");
        assert_eq!(
            (&history["bytes"], &history["files"]),
            (&json!(700), &json!(1))
        );
        let projects = part(claude, "projects");
        assert!(projects["bytes"].as_u64().unwrap() < 1_000_000);
        assert_eq!(projects["files"], 3);
        assert_eq!(part(claude, "mystery")["class"], "other");
        let bytes = |root: &Value, class: &str| root["classes"][class]["bytes"].as_u64().unwrap();
        assert_eq!(
            bytes(claude, "history"),
            projects["bytes"].as_u64().unwrap() + 700 + 300
        );
        assert_eq!(bytes(claude, "cache"), 400);
        assert_eq!(bytes(claude, "logs"), 200);
        assert_eq!(bytes(claude, "state"), 100);
        let codex = root(&answer, "codex");
        assert_eq!(bytes(codex, "history"), 6000 + 900 + 4000 + 100);
        assert_eq!(bytes(codex, "logs"), 2000);
        assert_eq!(bytes(codex, "state"), 80);
        let temporary = part(codex, "*.tmp-*");
        assert_eq!(
            (
                &temporary["class"],
                &temporary["files"],
                &temporary["bytes"]
            ),
            (&json!("cache"), &json!(2), &json!(50))
        );
        let app = root(&answer, "claude_app");
        assert_eq!(bytes(app, "cache"), 8000 + 1500 + 500 + 9000);
        assert_eq!(bytes(app, "state"), 1200 + 60);
        let total = agents(&answer);
        let sum: u64 = total["roots"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r["bytes"].as_u64().unwrap())
            .sum();
        assert_eq!(total["bytes"], sum);
        assert_eq!(
            total["release"],
            json!({"automatic": false, "candidates": total["classes"]["cache"]["allocated"],
                   "needs": "reviewed_plan"})
        );
    }

    /// test_never_opens_a_file_nor_returns_deep_names_or_content. Rust has no `open` to forbid; a file nobody may
    /// read is still measured, so the walk uses metadata only, and no deep name, content or home path comes back.
    #[cfg(unix)]
    #[test]
    fn never_opens_a_file_nor_returns_deep_names_or_content() {
        use std::os::unix::fs::PermissionsExt;
        let h = home();
        let settings = h.home.join(".claude/settings.json");
        fs::set_permissions(&settings, fs::Permissions::from_mode(0o000)).unwrap();
        let answer = collections(&h.home, h.now);
        fs::set_permissions(&settings, fs::Permissions::from_mode(0o644)).unwrap();
        let claude = root(&answer, "claude_code");
        assert_eq!(claude["classes"]["state"]["bytes"], 100);
        assert_eq!(claude["unreadable"], 0);
        let text = answer.to_string();
        for private in [
            "session-id-1234",
            "secret-repo",
            "rollout",
            "sk-fixture",
            "Cache_Data",
            "snapshot-zsh",
            "indexeddb.leveldb",
            "uuid-a",
        ] {
            assert!(!text.contains(private), "{private}");
        }
        assert!(!text.contains(&h.home.display().to_string()));
    }

    /// test_weekly_growth_by_mtime: WEEKS complete weeks and this one, old files outside the window, and the
    /// average of the last four complete weeks.
    #[cfg(unix)]
    #[test]
    fn weekly_growth_counts_the_window_only() {
        let h = home();
        let answer = collections(&h.home, h.now);
        let growth = &agents(&answer)["growth"];
        assert_eq!(
            growth["basis"],
            if cfg!(target_os = "macos") {
                "created"
            } else {
                "mtime"
            }
        );
        let weeks = growth["weeks"].as_array().unwrap();
        assert_eq!(weeks.len() as i64, WEEKS + 1);
        assert_eq!(weeks.last().unwrap()["complete"], false);
        assert!(
            weeks[..weeks.len() - 1]
                .iter()
                .all(|w| w["complete"] == true)
        );
        let starts: Vec<&str> = weeks.iter().map(|w| w["start"].as_str().unwrap()).collect();
        let mut sorted = starts.clone();
        sorted.sort();
        assert_eq!(starts, sorted);
        let counted: u64 = weeks.iter().map(|w| w["allocated"].as_u64().unwrap()).sum();
        // history.jsonl (200 days), archived (60 days) and config.toml (90 days) are older than the window.
        assert!(counted > 0);
        assert!(counted < agents(&answer)["allocated"].as_u64().unwrap());
        let two_weeks_ago = date(week_start(
            ((h.now - 15.0 * DAY as f64) / DAY as f64).floor() as i64,
        ));
        let week = weeks.iter().find(|w| w["start"] == two_weeks_ago).unwrap();
        assert!(week["classes"]["history"].as_u64().unwrap() > 0);
        let full: Vec<&Value> = weeks.iter().filter(|w| w["complete"] == true).collect();
        let last = &full[full.len() - 4..];
        assert_eq!(
            growth["weekly_average"],
            json!(
                last.iter()
                    .map(|w| w["allocated"].as_u64().unwrap())
                    .sum::<u64>()
                    / 4
            )
        );
    }

    /// test_missing_and_unreadable: a missing root says so; a folder that cannot be listed is counted, not fatal.
    #[cfg(unix)]
    #[test]
    fn missing_and_unreadable_folders_are_reported() {
        use std::os::unix::fs::PermissionsExt;
        let h = home();
        fs::remove_dir_all(h.home.join(".codex")).unwrap();
        let locked = h.home.join(".claude/projects/-Users-someone-secret-repo");
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o000)).unwrap();
        let answer = collections(&h.home, h.now);
        fs::set_permissions(&locked, fs::Permissions::from_mode(0o755)).unwrap();
        let codex = root(&answer, "codex");
        assert_eq!(
            (&codex["state"], &codex["files"]),
            (&json!("missing"), &json!(0))
        );
        let claude = root(&answer, "claude_code");
        // As Python's (which skips it for root, who may list a folder with mode 000).
        assert_eq!(claude["unreadable"], 1);
        assert_eq!(claude["state"], "ok");
    }

    /// test_service_and_mcp_expose_it_read_only: the method takes no parameters.
    #[test]
    fn the_method_refuses_parameters() {
        assert_eq!(
            call(&json!({"home": "/"})).unwrap_err().code,
            "invalid_params"
        );
    }

    #[test]
    fn dates_are_civil_utc() {
        assert_eq!(date(0), "1970-01-01");
        assert_eq!(date(week_start(0)), "1969-12-29");
        assert_eq!(iso(1_763_510_400), json!("2025-11-19T00:00:00Z"));
    }
}
