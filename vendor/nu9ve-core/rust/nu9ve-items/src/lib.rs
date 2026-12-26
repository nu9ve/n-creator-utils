//! The suite's captured elements (nu9ve-items-v1): one format for notes, links, sounds and ideas, one writer
//! per app folder, readers that join every folder and apply annotations.
//!
//! The pure rules (§1 names, §2 a version, §3 the next version, §4 a folder, §5 the views; since 1.1 the replicas
//! of §1.1, §3.2 and §5.1 and the feed of §10) follow `scripts/items-examples.py`, the reference, case by case.
//! [`Writer`], [`ReplicaWriter`] and [`read_root`] do the file work.

mod feed;
mod replica;
mod writer;

pub use feed::{
    FEED_CONTRACT, MAX_BASE_PARTS, MAX_HEAD, MAX_PART, MAX_SEGMENTS, MAX_TAIL, Plan, Step,
    base_parts, head_problem, ndjson, plan, spill, take,
};
pub use replica::{
    Applied, REMOTE, REPLICA_CONTRACT, Remote, ReplicaWriter, Source, Winner, forget_space,
    is_replica, is_space_id, join, read_sources, replica_apply,
};
pub use writer::{Writer, WriterError, read_app, read_root};

use serde_json::{Map, Value};
use std::collections::BTreeMap;
use std::path::PathBuf;

/// The contract every version and index carries.
pub const CONTRACT: &str = "nu9ve-items/1";
/// §2: one line, without its newline.
pub const MAX_LINE: usize = 128 * 1024;
/// §2: the text of an element, in UTF-8 bytes.
pub const MAX_TEXT: usize = 64 * 1024;
/// §4: the index is read up to this size.
pub const MAX_INDEX: usize = 64 * 1024 * 1024;
const MAX_SAFE: u64 = (1 << 53) - 1;
const REQUIRED: [&str; 11] = [
    "contract",
    "id",
    "app",
    "kind",
    "rev",
    "seq",
    "created_at",
    "updated_at",
    "deleted",
    "privacy",
    "body",
];
const KINDS: [&str; 5] = ["note", "link", "sound", "idea", "annotation"];
const PRIVACY: [&str; 3] = ["public", "restricted", "personal"];
const TRIGGERS: [&str; 8] = [
    "ui",
    "hotkey",
    "midi",
    "menu",
    "mcp",
    "voice",
    "automation",
    "import",
];
const RELS: [&str; 5] = ["derived_from", "during", "about", "same_as", "annotates"];
const SET_KEYS: [&str; 6] = [
    "title",
    "done",
    "pinned",
    "project",
    "tags_add",
    "tags_remove",
];

// --- §1 folder and names --------------------------------------------------------------------------------

/// §1, for a platform: `NU9VE_ITEMS_DIR` (absolute) or the folder under the user's (or the QA root's)
/// application data. `None` means there is no folder: a relative override disables it.
pub fn directory_for(
    windows: bool,
    env: &dyn Fn(&str) -> Option<String>,
    qa_root: Option<&str>,
) -> Option<PathBuf> {
    if let Some(over) = env("NU9VE_ITEMS_DIR") {
        let absolute = if windows {
            drive_absolute(&over)
        } else {
            over.starts_with('/')
        };
        return absolute.then(|| PathBuf::from(over));
    }
    if windows {
        let base = match qa_root {
            Some(root) => format!("{root}\\AppData\\Local"),
            None => env("LOCALAPPDATA")?,
        };
        Some(PathBuf::from(format!("{base}\\nu9ve\\items")))
    } else {
        let home = qa_root.map(str::to_owned).or_else(|| env("HOME"))?;
        Some(PathBuf::from(format!(
            "{home}/Library/Application Support/nu9ve/items"
        )))
    }
}

/// §1 on this system, from the process environment.
pub fn directory(qa_root: Option<&std::path::Path>) -> Option<PathBuf> {
    let root = qa_root.map(|p| p.to_string_lossy().into_owned());
    directory_for(cfg!(windows), &|k| std::env::var(k).ok(), root.as_deref())
}

fn drive_absolute(value: &str) -> bool {
    let b = value.as_bytes();
    b.len() >= 3 && b[0].is_ascii_alphabetic() && b[1] == b':' && b[2] == b'\\'
}

/// `\\server\share\…`, a network folder of Windows. Not a device path (`\\?\`, `\\.\`).
fn unc(value: &str) -> bool {
    value.strip_prefix("\\\\").is_some_and(|rest| {
        let mut parts = rest.split('\\');
        let mut name = || {
            parts
                .next()
                .is_some_and(|p| !p.is_empty() && p != "?" && !p.contains('/'))
        };
        name() && name() && parts.next().is_some()
    })
}

fn lower_dash(name: &str, max: usize) -> bool {
    let b = name.as_bytes();
    (1..=max).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

fn lower_underscore(name: &str, max: usize) -> bool {
    let b = name.as_bytes();
    (1..=max).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'_')
}

/// §1: an app folder name, `^[a-z][a-z0-9-]{0,31}$`.
pub fn is_app(name: &str) -> bool {
    lower_dash(name, 32)
}

/// §1: `AAAA-MM`.
pub fn is_month(name: &str) -> bool {
    let b = name.as_bytes();
    b.len() == 7
        && b[..4].iter().all(u8::is_ascii_digit)
        && b[4] == b'-'
        && matches!(&b[5..], [b'0', b'1'..=b'9'] | [b'1', b'0'..=b'2'])
}

/// §1: a month file of the log, `AAAA-MM.ndjson`.
pub fn is_month_file(name: &str) -> bool {
    name.strip_suffix(".ndjson").is_some_and(is_month)
}

// --- §2 one version ---------------------------------------------------------------------------------------

/// Seconds since the epoch and nanoseconds of an RFC 3339 UTC time with `Z` and 0 to 9 decimals.
pub fn instant(value: &str) -> Option<(i64, u32)> {
    let b = value.as_bytes();
    if b.len() < 20 || *b.last()? != b'Z' {
        return None;
    }
    let digits = |r: std::ops::Range<usize>| -> Option<i64> {
        let part = b.get(r)?;
        if !part.iter().all(u8::is_ascii_digit) {
            return None;
        }
        Some(part.iter().fold(0i64, |n, d| n * 10 + i64::from(d - b'0')))
    };
    if b[4] != b'-' || b[7] != b'-' || b[10] != b'T' || b[13] != b':' || b[16] != b':' {
        return None;
    }
    let (y, mo, d) = (digits(0..4)?, digits(5..7)?, digits(8..10)?);
    let (h, mi, s) = (digits(11..13)?, digits(14..16)?, digits(17..19)?);
    let nanos = match &b[19..b.len() - 1] {
        [] => 0,
        [b'.', frac @ ..]
            if (1..=9).contains(&frac.len()) && frac.iter().all(u8::is_ascii_digit) =>
        {
            let n = frac.iter().fold(0u32, |n, c| n * 10 + u32::from(c - b'0'));
            n * 10u32.pow(9 - frac.len() as u32)
        }
        _ => return None,
    };
    let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);
    let days_in = [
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
    if !(1..=12).contains(&mo)
        || d < 1
        || d > days_in[(mo - 1) as usize]
        || h > 23
        || mi > 59
        || s > 59
    {
        return None;
    }
    Some((
        days_from_civil(y, mo, d) * 86400 + h * 3600 + mi * 60 + s,
        nanos,
    ))
}

/// Days since 1970-01-01 of a proleptic Gregorian date (Howard Hinnant's algorithm).
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = if y >= 0 { y } else { y - 399 } / 400;
    let yoe = y - era * 400;
    let doy = (153 * (m + if m > 2 { -3 } else { 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146097 + doe - 719468
}

fn control(c: char, allow_lines: bool) -> bool {
    if allow_lines && matches!(c, '\n' | '\r' | '\t') {
        return false;
    }
    let code = c as u32;
    code < 0x20 || (0x7f..=0x9f).contains(&code)
}

/// 1 to `max` code points, no control characters.
pub(crate) fn short_text(value: Option<&Value>, max: usize) -> bool {
    value.and_then(Value::as_str).is_some_and(|s| {
        let n = s.chars().count();
        (1..=max).contains(&n) && !s.chars().any(|c| control(c, false))
    })
}

pub(crate) fn is_uuid4(value: &str) -> bool {
    let b = value.as_bytes();
    b.len() == 36
        && b.iter().enumerate().all(|(i, c)| match i {
            8 | 13 | 18 | 23 => *c == b'-',
            _ => c.is_ascii_digit() || (b'a'..=b'f').contains(c),
        })
        && b[14] == b'4'
        && matches!(b[19], b'8' | b'9' | b'a' | b'b')
}

pub(crate) fn safe_int(value: &Value, min: u64) -> Option<u64> {
    value.as_u64().filter(|n| (min..=MAX_SAFE).contains(n))
}

fn is_number(value: Option<&Value>) -> bool {
    value.is_some_and(Value::is_number)
}

fn number(value: Option<&Value>) -> Option<f64> {
    value.filter(|v| v.is_number()).and_then(Value::as_f64)
}

fn language(value: &str) -> bool {
    let mut parts = value.split('-');
    let first = parts.next().unwrap_or("");
    (2..=3).contains(&first.len())
        && first.bytes().all(|c| c.is_ascii_lowercase())
        && parts.all(|p| (2..=8).contains(&p.len()) && p.bytes().all(|c| c.is_ascii_alphanumeric()))
}

fn tag_list(value: &Value) -> bool {
    let Some(tags) = value.as_array() else {
        return false;
    };
    if tags.len() > 64 || !tags.iter().all(|t| short_text(Some(t), 64)) {
        return false;
    }
    let mut seen = std::collections::BTreeSet::new();
    tags.iter().all(|t| seen.insert(t.as_str().unwrap_or("")))
}

/// §2: an `http` or `https` URL of up to 8192 bytes without spaces or control characters.
pub fn is_url(value: &str) -> bool {
    if value.len() > 8192
        || value
            .chars()
            .any(|c| (c as u32) <= 0x20 || c as u32 == 0x7f)
    {
        return false;
    }
    match value.split_once("://") {
        Some((scheme, rest)) => {
            (scheme.eq_ignore_ascii_case("http") || scheme.eq_ignore_ascii_case("https"))
                && !rest.is_empty()
        }
        None => false,
    }
}

fn absolute_path(value: &str) -> bool {
    if value.is_empty() || value.len() > 4096 || value.chars().any(|c| control(c, false)) {
        return false;
    }
    if !(value.starts_with('/') || drive_absolute(value) || unc(value)) {
        return false;
    }
    !value.split(['/', '\\']).any(|p| p == "." || p == "..")
}

fn file_ok(value: &Value) -> bool {
    let Some(f) = value.as_object() else {
        return false;
    };
    let (Some(role), Some(path), Some(sha), Some(bytes)) = (
        f.get("role"),
        f.get("path"),
        f.get("sha256"),
        f.get("bytes"),
    ) else {
        return false;
    };
    role.as_str().is_some_and(|r| lower_underscore(r, 32))
        && path.as_str().is_some_and(absolute_path)
        && (sha.is_null()
            || sha.as_str().is_some_and(|s| {
                s.len() == 64
                    && s.bytes()
                        .all(|c| c.is_ascii_digit() || (b'a'..=b'f').contains(&c))
            }))
        && (bytes.is_null() || safe_int(bytes, 0).is_some())
}

fn kind_ok(kind: &str) -> bool {
    KINDS.contains(&kind) || app_kind(kind)
}

fn app_kind(kind: &str) -> bool {
    kind.strip_prefix("x-")
        .and_then(|rest| rest.split_once('.'))
        .is_some_and(|(app, name)| lower_dash(app, 32) && lower_underscore(name, 32))
}

pub(crate) fn target_id(id: &str) -> bool {
    (1..=128).contains(&id.len())
        && id
            .bytes()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'.' | b'_' | b':' | b'-'))
}

fn ref_ok(value: &Value) -> bool {
    let Some(r) = value.as_object() else {
        return false;
    };
    let Some(rel) = r.get("rel").and_then(Value::as_str) else {
        return false;
    };
    if !RELS.contains(&rel) {
        return false;
    }
    let Some(t) = r.get("target").and_then(Value::as_object) else {
        return false;
    };
    let ok = t.get("app").and_then(Value::as_str).is_some_and(is_app)
        && t.get("kind")
            .and_then(Value::as_str)
            .is_some_and(|k| lower_dash_underscore(k) || app_kind(k))
        && t.get("id").and_then(Value::as_str).is_some_and(target_id);
    if !ok {
        return false;
    }
    match r.get("t_us") {
        None | Some(Value::Null) => true,
        Some(t_us) => rel == "during" && safe_int(t_us, 0).is_some(),
    }
}

/// `^[a-z][a-z0-9_-]{0,31}$`, the kind of a target that is not an element.
fn lower_dash_underscore(name: &str) -> bool {
    let b = name.as_bytes();
    (1..=32).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'_' || *c == b'-')
}

fn command_id(id: &str) -> bool {
    id.len() <= 64 && {
        let parts: Vec<&str> = id.split('.').collect();
        parts.len() >= 2 && parts.iter().all(|p| lower_underscore(p, 64))
    }
}

/// The list under `key`: empty when absent or null, `None` when it is not a list.
fn optional_list<'a>(doc: &'a Map<String, Value>, key: &str) -> Option<&'a [Value]> {
    match doc.get(key) {
        None | Some(Value::Null) => Some(&[]),
        Some(Value::Array(items)) => Some(items),
        Some(_) => None,
    }
}

fn body_ok(kind: &str, body: &Map<String, Value>, files: &[Value], refs: &[Value]) -> bool {
    match kind {
        "note" => {
            if !matches!(
                body.get("input").and_then(Value::as_str),
                Some("voice" | "typed")
            ) {
                return false;
            }
            if body.contains_key("duration_s")
                && !number(body.get("duration_s")).is_some_and(|d| d >= 0.0)
            {
                return false;
            }
            if let Some(t) = body.get("transcript") {
                let Some(t) = t.as_object() else {
                    return false;
                };
                if !short_text(t.get("model"), 128)
                    || !t.get("final").is_some_and(Value::is_boolean)
                {
                    return false;
                }
                if t.get("revision").is_some_and(|r| !r.is_null())
                    && !short_text(t.get("revision"), 128)
                {
                    return false;
                }
            }
            true
        }
        "link" => {
            body.get("url").and_then(Value::as_str).is_some_and(is_url)
                && body.get("favorite").is_none_or(Value::is_boolean)
        }
        "sound" => {
            number(body.get("duration_s")).is_some_and(|d| d > 0.0)
                && body
                    .get("channels")
                    .and_then(Value::as_u64)
                    .is_some_and(|c| (1..=32).contains(&c))
                && body
                    .get("sample_rate")
                    .and_then(|r| safe_int(r, 1))
                    .is_some()
                && (!body.contains_key("gain") || is_number(body.get("gain")))
                && body
                    .get("mode")
                    .is_none_or(|m| matches!(m.as_str(), Some("once" | "loop" | "hold")))
                && files
                    .iter()
                    .any(|f| f["role"] == "audio" && !f["sha256"].is_null())
        }
        "annotation" => {
            let Some(set) = body.get("set").and_then(Value::as_object) else {
                return false;
            };
            if !SET_KEYS.iter().any(|k| set.contains_key(*k)) {
                return false;
            }
            if set.get("title").is_some_and(|t| !t.is_null()) && !short_text(set.get("title"), 512)
            {
                return false;
            }
            if ["done", "pinned"]
                .iter()
                .any(|k| set.get(*k).is_some_and(|v| !v.is_boolean()))
            {
                return false;
            }
            if set.get("project").is_some_and(|p| !p.is_null())
                && !short_text(set.get("project"), 128)
            {
                return false;
            }
            if ["tags_add", "tags_remove"]
                .iter()
                .any(|k| set.get(*k).is_some_and(|v| !tag_list(v)))
            {
                return false;
            }
            refs.iter().filter(|r| r["rel"] == "annotates").count() == 1
        }
        _ => true,
    }
}

/// §2.5 on a parsed value: `None` when it is a valid version, otherwise the first reason it is not.
pub fn value_problem(value: &Value) -> Option<String> {
    let Some(doc) = value.as_object() else {
        return Some("not_object".into());
    };
    for key in REQUIRED {
        if !doc.contains_key(key) {
            return Some(format!("missing_{key}"));
        }
    }
    let code = |c: &str| Some(c.to_owned());
    if doc["contract"] != CONTRACT {
        return code("unknown_contract");
    }
    if !doc["id"].as_str().is_some_and(is_uuid4) {
        return code("bad_id");
    }
    if !doc["app"].as_str().is_some_and(is_app) {
        return code("bad_app");
    }
    let Some(kind) = doc["kind"].as_str().filter(|k| kind_ok(k)) else {
        return code("bad_kind");
    };
    if safe_int(&doc["rev"], 1).is_none() {
        return code("bad_rev");
    }
    if safe_int(&doc["seq"], 1).is_none() {
        return code("bad_seq");
    }
    let created = doc["created_at"].as_str().and_then(instant);
    let updated = doc["updated_at"].as_str().and_then(instant);
    let (Some(created), Some(updated)) = (created, updated) else {
        return code("bad_time");
    };
    if updated < created {
        return code("bad_time_order");
    }
    if doc
        .get("device_id")
        .is_some_and(|d| !d.is_null() && !d.as_str().is_some_and(is_uuid4))
    {
        return code("bad_device_id");
    }
    if doc
        .get("profile_id")
        .is_some_and(|p| !p.is_null() && !p.as_str().is_some_and(profile_id))
    {
        return code("bad_profile_id");
    }
    let Some(deleted) = doc["deleted"].as_bool() else {
        return code("bad_deleted");
    };
    if !doc["privacy"]
        .as_str()
        .is_some_and(|p| PRIVACY.contains(&p))
    {
        return code("bad_privacy");
    }
    if doc.get("title").is_some_and(|t| !t.is_null()) && !short_text(doc.get("title"), 512) {
        return code("bad_title");
    }
    let text = doc.get("text").filter(|t| !t.is_null());
    if text.is_some_and(|t| {
        !t.as_str()
            .is_some_and(|s| s.len() <= MAX_TEXT && !s.chars().any(|c| control(c, true)))
    }) {
        return code("bad_text");
    }
    if doc
        .get("language")
        .is_some_and(|l| !l.is_null() && !l.as_str().is_some_and(language))
    {
        return code("bad_language");
    }
    let Some(tags) = optional_list(doc, "tags").filter(|t| tag_list(&Value::Array(t.to_vec())))
    else {
        return code("bad_tags");
    };
    let Some(links) = optional_list(doc, "links")
        .filter(|l| l.len() <= 64 && l.iter().all(|u| u.as_str().is_some_and(is_url)))
    else {
        return code("bad_links");
    };
    let Some(files) =
        optional_list(doc, "files").filter(|f| f.len() <= 32 && f.iter().all(file_ok))
    else {
        return code("bad_files");
    };
    let Some(refs) = optional_list(doc, "refs").filter(|r| r.len() <= 64 && r.iter().all(ref_ok))
    else {
        return code("bad_refs");
    };
    if let Some(source) = doc.get("source").filter(|s| !s.is_null()) {
        let ok = source.as_object().is_some_and(|s| {
            s.get("trigger")
                .and_then(Value::as_str)
                .is_some_and(|t| TRIGGERS.contains(&t))
                && s.get("command")
                    .is_none_or(|c| c.is_null() || c.as_str().is_some_and(command_id))
        });
        if !ok {
            return code("bad_source");
        }
    }
    let Some(body) = doc["body"].as_object() else {
        return code("bad_body");
    };
    if deleted {
        let empty = doc.get("title").is_none_or(Value::is_null)
            && text.is_none()
            && tags.is_empty()
            && links.is_empty()
            && files.is_empty()
            && refs.is_empty()
            && body.is_empty();
        return if empty {
            None
        } else {
            code("deleted_with_content")
        };
    }
    if !body_ok(kind, body, files, refs) {
        return code("bad_body");
    }
    None
}

fn profile_id(value: &str) -> bool {
    let b = value.as_bytes();
    (1..=32).contains(&b.len())
        && (b[0].is_ascii_lowercase() || b[0].is_ascii_digit())
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

/// §2.5 on a line's bytes, without its newline.
pub fn problem(bytes: &[u8]) -> Option<String> {
    if bytes.len() > MAX_LINE {
        return Some("too_large".into());
    }
    if bytes.starts_with(&[0xef, 0xbb, 0xbf]) {
        return Some("bom".into());
    }
    match serde_json::from_slice::<Value>(bytes) {
        Ok(value) => value_problem(&value),
        Err(_) => Some("not_json".into()),
    }
}

/// A valid version, read from a line; `None` when §2 says it is not one.
pub fn parse(bytes: &[u8]) -> Option<Value> {
    if problem(bytes).is_some() {
        return None;
    }
    serde_json::from_slice(bytes).ok()
}

// --- §3 the writer's next version ---------------------------------------------------------------------------

/// §3: `None` when the writer may append `new` (a valid version) after `last` (the latest version of the same
/// id, if any) in a folder whose last line has `last_seq`; otherwise the code it refuses with.
pub fn next_problem(last: Option<&Value>, last_seq: u64, new: &Value) -> Option<&'static str> {
    if last.is_some_and(|l| l["deleted"] == true) {
        return Some("deleted_item");
    }
    let want = last.and_then(|l| l["rev"].as_u64()).map_or(1, |r| r + 1);
    if new["rev"].as_u64() != Some(want) {
        return Some("bad_rev");
    }
    if let Some(last) = last {
        if new["kind"] != last["kind"] {
            return Some("kind_changed");
        }
        if new["created_at"] != last["created_at"] {
            return Some("created_at_changed");
        }
    }
    if new["seq"].as_u64() != Some(last_seq + 1) {
        return Some("bad_seq");
    }
    None
}

// --- §4 reading a folder -----------------------------------------------------------------------------------

/// What reading one folder gives: the latest version of each id (deleted ones too) by id, the last `seq`
/// seen, the last month written, and how many lines were skipped or were same-rev conflicts.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Folder {
    pub items: BTreeMap<String, Value>,
    pub seq: u64,
    pub month: Option<String>,
    pub invalid: usize,
    pub conflicts: usize,
}

impl Folder {
    /// The versions in id order.
    pub fn versions(&self) -> impl Iterator<Item = &Value> {
        self.items.values()
    }
}

/// §4.1: the parsed index of `app`, or `None` when it is discarded.
pub fn parse_index(app: &str, bytes: &[u8]) -> Option<(u64, Option<String>, Vec<Value>)> {
    if bytes.len() > MAX_INDEX {
        return None;
    }
    let index: Value = serde_json::from_slice(bytes).ok()?;
    if index.get("contract")? != CONTRACT || index.get("app")? != app {
        return None;
    }
    let seq = index.get("seq")?.as_u64().filter(|s| *s <= MAX_SAFE)?;
    let items = index.get("items")?.as_array()?.clone();
    let month = match index.get("log_month") {
        Some(Value::String(m)) if seq > 0 && is_month(m) => Some(m.clone()),
        Some(Value::Null) | None if seq == 0 && items.is_empty() => None,
        _ => return None,
    };
    for item in &items {
        if value_problem(item).is_some() || item["app"] != app || item["seq"].as_u64()? > seq {
            return None;
        }
    }
    Some((seq, month, items))
}

/// §4: one folder of `app` from its index bytes (if any) and its month files (name → bytes).
pub fn read_folder(app: &str, index: Option<&[u8]>, logs: &BTreeMap<String, Vec<u8>>) -> Folder {
    let mut folder = Folder::default();
    let mut from_seq = 0;
    if let Some((seq, month, items)) = index.and_then(|i| parse_index(app, i)) {
        for item in items {
            let id = item["id"].as_str().unwrap_or_default().to_owned();
            folder.items.insert(id, item);
        }
        from_seq = seq;
        folder.seq = seq;
        folder.month = month;
    }
    let from_month = folder.month.clone();
    for (name, bytes) in logs {
        if !is_month_file(name) || from_month.as_deref().is_some_and(|m| &name[..7] < m) {
            continue;
        }
        let mut any = false;
        for line in bytes.split(|b| *b == b'\n') {
            if line.is_empty() {
                continue;
            }
            let Some(doc) = parse(line) else {
                folder.invalid += 1;
                continue;
            };
            if doc["app"] != app {
                folder.invalid += 1;
                continue;
            }
            any = true;
            let seq = doc["seq"].as_u64().unwrap_or(0);
            folder.seq = folder.seq.max(seq);
            if seq <= from_seq {
                continue;
            }
            let id = doc["id"].as_str().unwrap_or_default().to_owned();
            match folder.items.get(&id) {
                Some(seen) if doc["rev"].as_u64() < seen["rev"].as_u64() => {}
                Some(seen) if doc["rev"] == seen["rev"] => {
                    if doc != *seen {
                        folder.conflicts += 1;
                    }
                    if doc["seq"].as_u64() > seen["seq"].as_u64() {
                        folder.items.insert(id, doc);
                    }
                }
                _ => {
                    folder.items.insert(id, doc);
                }
            }
        }
        if any {
            folder.month = Some(name[..7].to_owned());
        }
    }
    folder
}

// --- §5 joining folders and annotations -----------------------------------------------------------------

/// The `(app, id)` of an element.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Key {
    pub app: String,
    pub id: String,
}

/// §5: what a reader shows of an element after its annotations.
#[derive(Clone, Debug, PartialEq)]
pub struct View {
    pub app: String,
    pub id: String,
    pub kind: String,
    pub title: Option<String>,
    pub tags: Vec<String>,
    pub done: bool,
    pub pinned: bool,
    pub project: Option<String>,
    pub annotated_by: Vec<Key>,
}

fn strings(value: Option<&Value>) -> Vec<String> {
    value
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default()
}

/// §5: the views of every visible element that is not an annotation, by `(app, id)`, from the latest
/// versions of several folders.
pub fn resolve<'a>(versions: impl IntoIterator<Item = &'a Value>) -> Vec<(View, &'a Value)> {
    let mut items: BTreeMap<Key, &Value> = BTreeMap::new();
    for doc in versions {
        let key = Key {
            app: doc["app"].as_str().unwrap_or_default().into(),
            id: doc["id"].as_str().unwrap_or_default().into(),
        };
        items.insert(key, doc);
    }
    let mut notes: BTreeMap<Key, Vec<&Value>> = BTreeMap::new();
    for doc in items.values() {
        if doc["kind"] != "annotation" || doc["deleted"] == true {
            continue;
        }
        let Some(target) = doc["refs"]
            .as_array()
            .and_then(|r| r.iter().find(|r| r["rel"] == "annotates"))
        else {
            continue;
        };
        let key = Key {
            app: target["target"]["app"].as_str().unwrap_or_default().into(),
            id: target["target"]["id"].as_str().unwrap_or_default().into(),
        };
        notes.entry(key).or_default().push(doc);
    }
    let mut views = Vec::new();
    for (key, doc) in &items {
        if doc["deleted"] == true || doc["kind"] == "annotation" {
            continue;
        }
        let mut view = View {
            app: key.app.clone(),
            id: key.id.clone(),
            kind: doc["kind"].as_str().unwrap_or_default().into(),
            title: doc["title"].as_str().map(str::to_owned),
            tags: strings(doc.get("tags")),
            done: false,
            pinned: false,
            project: None,
            annotated_by: Vec::new(),
        };
        let mut applied = notes.get(key).cloned().unwrap_or_default();
        applied.sort_by_key(|n| {
            (
                n["updated_at"].as_str().and_then(instant),
                n["app"].as_str().unwrap_or_default().to_owned(),
                n["id"].as_str().unwrap_or_default().to_owned(),
            )
        });
        for note in applied {
            let set = &note["body"]["set"];
            if let Some(title) = set.get("title") {
                view.title = title.as_str().map(str::to_owned);
            }
            if let Some(done) = set.get("done").and_then(Value::as_bool) {
                view.done = done;
            }
            if let Some(pinned) = set.get("pinned").and_then(Value::as_bool) {
                view.pinned = pinned;
            }
            if let Some(project) = set.get("project") {
                view.project = project.as_str().map(str::to_owned);
            }
            let removed = strings(set.get("tags_remove"));
            view.tags.retain(|t| !removed.contains(t));
            for tag in strings(set.get("tags_add")) {
                if !view.tags.contains(&tag) {
                    view.tags.push(tag);
                }
            }
            view.annotated_by.push(Key {
                app: note["app"].as_str().unwrap_or_default().into(),
                id: note["id"].as_str().unwrap_or_default().into(),
            });
        }
        views.push((view, *doc));
    }
    views
}
