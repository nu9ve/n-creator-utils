//! nu9ve-projects-v1 (`contracts/nu9ve-projects-v1.md`): the snapshot of a machine's projects,
//! `nu9ve-projects-snapshot/1`. The key of a remote (§3), the first problem of a snapshot (§4.5) and the snapshot
//! read into types. Nothing here reads git, travels or encrypts. The reference is `scripts/projects-examples.py`;
//! the tests pass `data/projects-examples-v1.json`.

use serde_json::{Map, Value};
use std::collections::HashSet;

/// The value of `contract`.
pub const CONTRACT: &str = "nu9ve-projects-snapshot/1";
/// §4.1: the largest snapshot, in bytes.
pub const MAX_BYTES: usize = 1024 * 1024;
/// §4.1: the most repos, and the most media projects.
pub const MAX_ENTRIES: usize = 2000;
/// §4.2: the largest count.
pub const MAX_COUNT: u64 = (1 << 53) - 1;
/// §3: the longest key, in bytes.
pub const MAX_KEY: usize = 256;
/// §4.3, in the order a state is decided.
pub const STATES: [&str; 9] = [
    "error",
    "conflict",
    "no_remote",
    "changes",
    "no_upstream",
    "diverged",
    "behind",
    "ahead",
    "clean",
];
/// §3.
pub const SERVICES: [&str; 5] = ["github", "gitlab", "other", "local", "none"];
/// §2: fields a repo never carries.
pub const FORBIDDEN: [&str; 6] = ["path", "remote", "url", "files", "diff", "worktrees"];

const SCHEMES: [&str; 6] = ["https", "http", "ssh", "git", "git+ssh", "ssh+git"];

/// §3: the key of a remote and its service.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RemoteKey {
    /// `host/path`, lowercase.
    pub key: String,
    /// `github`, `gitlab` or `other`.
    pub service: &'static str,
}

/// §3: the service of a host that has a key.
pub fn host_service(host: &str) -> &'static str {
    if host == "github.com" || host.ends_with(".github.com") {
        "github"
    } else if host == "gitlab.com" || host.starts_with("gitlab.") {
        "gitlab"
    } else {
        "other"
    }
}

fn label_ok(label: &str) -> bool {
    let b = label.as_bytes();
    !b.is_empty()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
        && b[0] != b'-'
        && b[b.len() - 1] != b'-'
}

fn host_ok(host: &str) -> bool {
    host.split('.').count() >= 2 && host.split('.').all(label_ok)
}

fn segment_ok(segment: &str) -> bool {
    segment != "."
        && segment != ".."
        && !segment.is_empty()
        && segment.bytes().all(|c| {
            c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'.' | b'_' | b'~' | b'-')
        })
}

/// §3: the key of a remote URL, or `None` when it has no global key (a path, `file://`, a host without a dot…).
pub fn remote_key(url: &str) -> Option<RemoteKey> {
    let url = url.trim_matches([' ', '\t', '\r', '\n']);
    let rest = if let Some((scheme, rest)) = url.split_once("://") {
        if !SCHEMES.contains(&scheme.to_lowercase().as_str()) {
            return None;
        }
        rest.to_owned()
    } else if let Some((before, after)) = url.split_once(':') {
        // scp-like `user@host:path`; one letter before the colon is a Windows drive, a slash makes it a path.
        if before.chars().count() < 2 || before.contains(['/', '\\']) {
            return None;
        }
        format!("{before}/{after}")
    } else {
        return None;
    };
    let rest = rest.split(['?', '#']).next().unwrap_or_default();
    let (authority, path) = rest.split_once('/')?;
    let host = authority.rsplit('@').next().unwrap_or_default();
    if host.starts_with('[') {
        return None;
    }
    let host = host.split(':').next().unwrap_or_default().to_lowercase();
    let host = match host.as_str() {
        "ssh.github.com" => "github.com".to_owned(),
        "altssh.gitlab.com" => "gitlab.com".to_owned(),
        _ => host,
    };
    if !host_ok(&host) {
        return None;
    }
    let mut path = path.trim_matches('/');
    if let Some(stripped) = path.strip_suffix(".git") {
        path = stripped.trim_end_matches('/');
    }
    let path = path.to_lowercase();
    if path.is_empty() || !path.split('/').all(segment_ok) {
        return None;
    }
    let key = format!("{host}/{path}");
    (key.len() <= MAX_KEY).then(|| RemoteKey {
        key,
        service: host_service(&host),
    })
}

/// The first problem of a snapshot (§4.5): its code and where, `code/<i>` or `media/<i>`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Problem {
    pub code: &'static str,
    pub at: Option<String>,
}

fn text_ok(value: &str, low: usize, high: usize, slashes: bool) -> bool {
    (low..=high).contains(&value.chars().count())
        && !value.chars().any(char::is_control)
        && (slashes || !value.contains(['/', '\\']))
}

fn uuid4(text: &str) -> bool {
    let b = text.as_bytes();
    b.len() == 36
        && b.iter().enumerate().all(|(i, c)| match i {
            8 | 13 | 18 | 23 => *c == b'-',
            14 => *c == b'4',
            19 => matches!(c, b'8' | b'9' | b'a' | b'b'),
            _ => c.is_ascii_digit() || (b'a'..=b'f').contains(c),
        })
}

/// RFC 3339 in UTC with `Z`, up to nine decimals.
pub fn utc_time(text: &str) -> bool {
    let b = text.as_bytes();
    let digits = |r: std::ops::Range<usize>| {
        r.into_iter()
            .all(|i| b.get(i).is_some_and(u8::is_ascii_digit))
    };
    if b.len() < 20
        || !digits(0..4)
        || b[4] != b'-'
        || !digits(5..7)
        || b[7] != b'-'
        || !digits(8..10)
        || b[10] != b'T'
        || !digits(11..13)
        || b[13] != b':'
        || !digits(14..16)
        || b[16] != b':'
        || !digits(17..19)
    {
        return false;
    }
    match &b[19..] {
        [b'Z'] => true,
        [b'.', rest @ .., b'Z'] => {
            (1..=9).contains(&rest.len()) && rest.iter().all(u8::is_ascii_digit)
        }
        _ => false,
    }
}

fn pattern(text: &str, low: usize, high: usize, ok: impl Fn(u8) -> bool) -> bool {
    (low..=high).contains(&text.len()) && text.bytes().all(ok)
}

fn id_ok(text: &str) -> bool {
    pattern(text, 1, 64, |c| {
        c.is_ascii_alphanumeric() || c == b'_' || c == b'-'
    })
}

fn media_key_ok(text: &str) -> bool {
    pattern(text, 1, 64, |c| {
        c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'-'
    })
}

fn stage_ok(text: &str) -> bool {
    text.as_bytes().first().is_some_and(u8::is_ascii_lowercase)
        && pattern(text, 1, 32, |c| {
            c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'_'
        })
}

#[derive(Clone, Copy, PartialEq)]
enum Kind {
    Text,
    Int,
}

fn kind_ok(value: &Value, kind: Kind) -> bool {
    match kind {
        Kind::Text => value.is_string(),
        Kind::Int => value.is_i64() || value.is_u64(),
    }
}

/// A count as §4.2 reads it: an integer from 0 to 2^53−1; `None` otherwise.
fn count(value: &Value) -> Option<u64> {
    value.as_u64().filter(|n| *n <= MAX_COUNT)
}

fn absent<'a>(entry: &'a Map<String, Value>, field: &str) -> Option<&'a Value> {
    entry.get(field).filter(|v| !v.is_null())
}

fn text<'a>(entry: &'a Map<String, Value>, field: &str) -> &'a str {
    entry[field].as_str().unwrap_or_default()
}

/// §4.3: the state a repo has from its numbers, for every state but `error` and `no_upstream`.
pub fn derived_state(
    service: &str,
    ahead: u64,
    behind: u64,
    changes: u64,
    conflicts: u64,
) -> &'static str {
    if conflicts > 0 {
        "conflict"
    } else if service == "none" {
        if changes > 0 { "changes" } else { "no_remote" }
    } else if ahead > 0 && behind > 0 {
        "diverged"
    } else if behind > 0 {
        "behind"
    } else if ahead > 0 {
        "ahead"
    } else if changes > 0 {
        "changes"
    } else {
        "clean"
    }
}

fn code_problem(entry: &Value, ids: &HashSet<String>) -> Option<&'static str> {
    let Some(entry) = entry.as_object() else {
        return Some("bad_entry");
    };
    if FORBIDDEN.iter().any(|f| entry.contains_key(*f)) {
        return Some("forbidden_field");
    }
    for (field, kind) in [
        ("id", Kind::Text),
        ("name", Kind::Text),
        ("service", Kind::Text),
        ("state", Kind::Text),
        ("ahead", Kind::Int),
        ("behind", Kind::Int),
        ("changes", Kind::Int),
        ("conflicts", Kind::Int),
    ] {
        match entry.get(field) {
            None => return Some("missing_field"),
            Some(value) if !kind_ok(value, kind) => return Some("wrong_type"),
            Some(_) => {}
        }
    }
    for field in ["key", "group", "branch", "last_fetch"] {
        if absent(entry, field).is_some_and(|v| !v.is_string()) {
            return Some("wrong_type");
        }
    }
    if absent(entry, "last_commit").is_some_and(|v| !v.is_object()) {
        return Some("wrong_type");
    }
    let id = text(entry, "id");
    if !id_ok(id) {
        return Some("bad_id");
    }
    if ids.contains(id) {
        return Some("duplicate_id");
    }
    if !text_ok(text(entry, "name"), 1, 128, false) {
        return Some("bad_name");
    }
    let service = text(entry, "service");
    if !SERVICES.contains(&service) {
        return Some("bad_service");
    }
    match absent(entry, "key").and_then(Value::as_str) {
        None if service != "local" && service != "none" => return Some("bad_key"),
        None => {}
        Some(key) => match remote_key(&format!("https://{key}")) {
            Some(normal) if normal.key == key => {
                if normal.service != service {
                    return Some("bad_service");
                }
            }
            _ => return Some("bad_key"),
        },
    }
    if absent(entry, "group")
        .and_then(Value::as_str)
        .is_some_and(|g| !text_ok(g, 1, 64, true))
    {
        return Some("bad_group");
    }
    if absent(entry, "branch")
        .and_then(Value::as_str)
        .is_some_and(|b| !text_ok(b, 1, 255, true))
    {
        return Some("bad_branch");
    }
    let state = text(entry, "state");
    if !STATES.contains(&state) {
        return Some("bad_state");
    }
    let counts: Option<Vec<u64>> = ["ahead", "behind", "changes", "conflicts"]
        .iter()
        .map(|f| count(&entry[*f]))
        .collect();
    let Some([ahead, behind, changes, conflicts]) = counts.as_deref() else {
        return Some("bad_count");
    };
    let mismatch = match state {
        "error" => false,
        "no_upstream" => service == "none" || *conflicts > 0 || *ahead > 0 || *behind > 0,
        _ => state != derived_state(service, *ahead, *behind, *changes, *conflicts),
    };
    if mismatch {
        return Some("state_mismatch");
    }
    if let Some(commit) = absent(entry, "last_commit").and_then(Value::as_object) {
        let at_ok = commit
            .get("at")
            .and_then(Value::as_str)
            .is_some_and(utc_time);
        let subject_ok = commit
            .get("subject")
            .and_then(Value::as_str)
            .is_some_and(|s| text_ok(s, 0, 200, true));
        if !at_ok || !subject_ok {
            return Some("bad_last_commit");
        }
    }
    if absent(entry, "last_fetch")
        .and_then(Value::as_str)
        .is_some_and(|t| !utc_time(t))
    {
        return Some("bad_last_fetch");
    }
    None
}

fn media_problem(entry: &Value, keys: &HashSet<String>) -> Option<&'static str> {
    let Some(entry) = entry.as_object() else {
        return Some("bad_entry");
    };
    for (field, kind) in [
        ("key", Kind::Text),
        ("name", Kind::Text),
        ("stage", Kind::Text),
        ("pending", Kind::Int),
    ] {
        match entry.get(field) {
            None => return Some("missing_field"),
            Some(value) if !kind_ok(value, kind) => return Some("wrong_type"),
            Some(_) => {}
        }
    }
    let key = text(entry, "key");
    if !media_key_ok(key) {
        return Some("bad_key");
    }
    if keys.contains(key) {
        return Some("duplicate_key");
    }
    if !text_ok(text(entry, "name"), 1, 128, true) {
        return Some("bad_name");
    }
    if !stage_ok(text(entry, "stage")) {
        return Some("bad_stage");
    }
    if count(&entry["pending"]).is_none() {
        return Some("bad_count");
    }
    None
}

fn found(code: &'static str) -> Problem {
    Problem { code, at: None }
}

/// §4.5: the snapshot as JSON, or its first problem.
pub fn validate(bytes: &[u8]) -> Result<Value, Problem> {
    if bytes.len() > MAX_BYTES {
        return Err(found("too_large"));
    }
    if bytes.starts_with(&[0xEF, 0xBB, 0xBF]) {
        return Err(found("bom"));
    }
    let value: Value = serde_json::from_slice(bytes).map_err(|_| found("not_json"))?;
    let Some(object) = value.as_object() else {
        return Err(found("not_object"));
    };
    for field in ["contract", "device_id", "device_name", "taken_at", "code"] {
        let ok = match object.get(field) {
            None => return Err(found("missing_field")),
            Some(v) if field == "code" => v.is_array(),
            Some(v) => v.is_string(),
        };
        if !ok {
            return Err(found("wrong_type"));
        }
    }
    if absent(object, "media").is_some_and(|m| !m.is_array()) {
        return Err(found("wrong_type"));
    }
    if text(object, "contract") != CONTRACT {
        return Err(found("unknown_contract"));
    }
    if !uuid4(text(object, "device_id")) {
        return Err(found("bad_device_id"));
    }
    if !text_ok(text(object, "device_name"), 1, 64, true) {
        return Err(found("bad_device_name"));
    }
    if !utc_time(text(object, "taken_at")) {
        return Err(found("bad_taken_at"));
    }
    let code = object["code"]
        .as_array()
        .map(Vec::as_slice)
        .unwrap_or_default();
    let media = absent(object, "media")
        .and_then(Value::as_array)
        .map(Vec::as_slice)
        .unwrap_or_default();
    if code.len() > MAX_ENTRIES || media.len() > MAX_ENTRIES {
        return Err(found("too_many"));
    }
    let mut ids = HashSet::new();
    for (i, entry) in code.iter().enumerate() {
        if let Some(code) = code_problem(entry, &ids) {
            return Err(Problem {
                code,
                at: Some(format!("code/{i}")),
            });
        }
        ids.insert(entry["id"].as_str().unwrap_or_default().to_owned());
    }
    let mut keys = HashSet::new();
    for (i, entry) in media.iter().enumerate() {
        if let Some(code) = media_problem(entry, &keys) {
            return Err(Problem {
                code,
                at: Some(format!("media/{i}")),
            });
        }
        keys.insert(entry["key"].as_str().unwrap_or_default().to_owned());
    }
    Ok(value)
}

/// §4.5: `None` when the snapshot is valid, otherwise its first problem.
pub fn snapshot_problem(bytes: &[u8]) -> Option<Problem> {
    validate(bytes).err()
}

/// §4.2: the last commit of a repo.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LastCommit {
    pub at: String,
    pub subject: String,
}

/// §4.2: one repo.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CodeRepo {
    pub id: String,
    pub key: Option<String>,
    pub name: String,
    pub group: Option<String>,
    pub service: String,
    pub branch: Option<String>,
    pub state: String,
    pub ahead: u64,
    pub behind: u64,
    pub changes: u64,
    pub conflicts: u64,
    pub last_commit: Option<LastCommit>,
    pub last_fetch: Option<String>,
}

/// §4.4: one media project.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MediaProject {
    pub key: String,
    pub name: String,
    pub stage: String,
    pub pending: u64,
}

/// §4.1: a valid snapshot.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Snapshot {
    pub device_id: String,
    pub device_name: String,
    pub taken_at: String,
    pub code: Vec<CodeRepo>,
    pub media: Vec<MediaProject>,
}

fn optional(entry: &Value, field: &str) -> Option<String> {
    entry.get(field).and_then(Value::as_str).map(str::to_owned)
}

fn owned(entry: &Value, field: &str) -> String {
    optional(entry, field).unwrap_or_default()
}

fn number(entry: &Value, field: &str) -> u64 {
    entry[field].as_u64().unwrap_or_default()
}

/// §4.5: a snapshot read into types, after it passes; the fields this version does not know are left out.
pub fn parse(bytes: &[u8]) -> Result<Snapshot, Problem> {
    let value = validate(bytes)?;
    let list = |field: &str| {
        value
            .get(field)
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default()
    };
    Ok(Snapshot {
        device_id: owned(&value, "device_id"),
        device_name: owned(&value, "device_name"),
        taken_at: owned(&value, "taken_at"),
        code: list("code")
            .iter()
            .map(|e| CodeRepo {
                id: owned(e, "id"),
                key: optional(e, "key"),
                name: owned(e, "name"),
                group: optional(e, "group"),
                service: owned(e, "service"),
                branch: optional(e, "branch"),
                state: owned(e, "state"),
                ahead: number(e, "ahead"),
                behind: number(e, "behind"),
                changes: number(e, "changes"),
                conflicts: number(e, "conflicts"),
                last_commit: e
                    .get("last_commit")
                    .filter(|c| c.is_object())
                    .map(|c| LastCommit {
                        at: owned(c, "at"),
                        subject: owned(c, "subject"),
                    }),
                last_fetch: optional(e, "last_fetch"),
            })
            .collect(),
        media: list("media")
            .iter()
            .map(|e| MediaProject {
                key: owned(e, "key"),
                name: owned(e, "name"),
                stage: owned(e, "stage"),
                pending: number(e, "pending"),
            })
            .collect(),
    })
}
