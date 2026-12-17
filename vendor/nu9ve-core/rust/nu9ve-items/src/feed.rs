//! §10 (1.1): `nu9ve-items-feed/1`, a folder carried to another machine in clear: the head and what it names,
//! what a replica does with a head, and how the writer keeps its tail and cuts a base. No transport, no cipher.

use crate::{instant, is_app, is_space_id, is_uuid4, safe_int, short_text, target_id};
use serde_json::Value;
use std::collections::BTreeMap;

/// §10.1: the contract every head carries.
pub const FEED_CONTRACT: &str = "nu9ve-items-feed/1";
/// §10: a head, in clear.
pub const MAX_HEAD: usize = 60 * 1024;
/// §10.2: the tail, its lines each with its newline.
pub const MAX_TAIL: usize = 16 * 1024;
/// §10: a segment or a part of the base, in clear.
pub const MAX_PART: usize = 1000 * 1024;
/// §10.1: segments a head may name; with more, the writer compacts.
pub const MAX_SEGMENTS: usize = 32;
/// §10.1: parts of a base.
pub const MAX_BASE_PARTS: usize = 64;
const REQUIRED: [&str; 10] = [
    "contract",
    "space_id",
    "device_id",
    "app",
    "writer",
    "seq",
    "base",
    "segments",
    "tail",
    "written_at",
];

fn integer(value: &Value) -> Option<i128> {
    value
        .as_i64()
        .map(i128::from)
        .or_else(|| value.as_u64().map(i128::from))
}

fn writer_ok(value: &Value) -> bool {
    let thumbprint = value["key_thumbprint"].as_str().is_some_and(|t| {
        t.len() == 43
            && t.bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    });
    value.is_object()
        && thumbprint
        && short_text(value.get("name"), 128)
        && value["platform"].as_str().is_some_and(is_app)
}

fn base_ok(base: &Value, seq: u64) -> bool {
    let parts = base["objects"].as_array().is_some_and(|parts| {
        parts.len() <= MAX_BASE_PARTS && parts.iter().all(|p| p.as_str().is_some_and(target_id))
    });
    base.is_object() && parts && safe_int(&base["seq_through"], 0).is_some_and(|t| t <= seq)
}

fn segment_ok(segment: &Value) -> bool {
    let from = safe_int(&segment["seq_from"], 1);
    let to = safe_int(&segment["seq_to"], 1);
    segment["object_id"].as_str().is_some_and(target_id) && from.is_some() && from <= to
}

/// §10.1 on the clear bytes of a head: `None` when it is valid, otherwise its first problem.
pub fn head_problem(bytes: &[u8]) -> Option<String> {
    let code = |c: &str| Some(c.to_owned());
    if bytes.len() > MAX_HEAD {
        return code("too_large");
    }
    let Ok(head) = serde_json::from_slice::<Value>(bytes) else {
        return code("not_json");
    };
    let Some(fields) = head.as_object() else {
        return code("not_object");
    };
    if let Some(missing) = REQUIRED.iter().find(|k| !fields.contains_key(**k)) {
        return Some(format!("missing_{missing}"));
    }
    if head["contract"] != FEED_CONTRACT {
        return code("unknown_contract");
    }
    if !head["space_id"].as_str().is_some_and(is_space_id) {
        return code("bad_space_id");
    }
    if !head["device_id"].as_str().is_some_and(is_uuid4) {
        return code("bad_device_id");
    }
    if !head["app"].as_str().is_some_and(is_app) {
        return code("bad_app");
    }
    if !writer_ok(&head["writer"]) {
        return code("bad_writer");
    }
    let Some(seq) = safe_int(&head["seq"], 0) else {
        return code("bad_seq");
    };
    let base = &head["base"];
    if !base.is_null() && !base_ok(base, seq) {
        return code("bad_base");
    }
    let segments = head["segments"].as_array();
    if !segments.is_some_and(|s| s.len() <= MAX_SEGMENTS && s.iter().all(segment_ok)) {
        return code("bad_segments");
    }
    let tail = head["tail"].as_array();
    if !tail.is_some_and(|t| {
        t.iter()
            .all(|v| v.is_object() && integer(&v["seq"]).is_some())
    }) {
        return code("bad_tail");
    }
    if !head["written_at"]
        .as_str()
        .is_some_and(|t| instant(t).is_some())
    {
        return code("bad_written_at");
    }
    let mut covered = i128::from(base["seq_through"].as_u64().unwrap_or(0));
    for s in segments.into_iter().flatten() {
        if integer(&s["seq_from"]) != Some(covered + 1) {
            return code("gap");
        }
        covered = integer(&s["seq_to"]).unwrap_or(covered);
    }
    for t in tail.into_iter().flatten() {
        if integer(&t["seq"]) != Some(covered + 1) {
            return code("gap");
        }
        covered += 1;
    }
    if covered != i128::from(seq) {
        return code("gap");
    }
    None
}

/// §10.3: what a replica does with a head.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Step {
    UpToDate,
    Apply,
    Rebuild,
    Conflict,
}

impl Step {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::UpToDate => "up_to_date",
            Self::Apply => "apply",
            Self::Rebuild => "rebuild",
            Self::Conflict => "conflict",
        }
    }
}

/// §10.3: the step and the objects to fetch for it (the base's parts and the segments, in order).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Plan {
    pub step: Step,
    pub base: Vec<String>,
    pub segments: Vec<String>,
}

fn ids(values: &Value, key: Option<&str>) -> Vec<String> {
    values
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|v| match key {
            Some(k) => v[k].as_str(),
            None => v.as_str(),
        })
        .map(str::to_owned)
        .collect()
}

/// §10.3: what a replica at `seq_applied` does with a valid head ([`head_problem`] is `None`).
pub fn plan(head: &Value, seq_applied: u64) -> Plan {
    let seq = head["seq"].as_u64().unwrap_or(0);
    let through = head["base"]["seq_through"].as_u64().unwrap_or(0);
    let none = |step| Plan {
        step,
        base: Vec::new(),
        segments: Vec::new(),
    };
    if seq < seq_applied {
        return none(Step::Conflict);
    }
    if seq == seq_applied {
        return none(Step::UpToDate);
    }
    if seq_applied < through {
        return Plan {
            step: Step::Rebuild,
            base: ids(&head["base"]["objects"], None),
            segments: ids(&head["segments"], Some("object_id")),
        };
    }
    let segments = head["segments"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|s| s["seq_to"].as_u64().is_some_and(|to| to > seq_applied))
        .filter_map(|s| s["object_id"].as_str().map(str::to_owned))
        .collect();
    Plan {
        step: Step::Apply,
        base: Vec::new(),
        segments,
    }
}

/// The lines of an NDJSON part as values; a line that is not JSON is `Null`.
fn values(bytes: &[u8]) -> Vec<Value> {
    bytes
        .split(|b| *b == b'\n')
        .filter(|l| !l.is_empty())
        .map(|l| serde_json::from_slice(l).unwrap_or(Value::Null))
        .collect()
}

/// §10.3: the versions to apply after `seq_applied`, in order: for a rebuild, the base's (by id) and then the lines
/// after it; otherwise the lines after `seq_applied`. `parts` maps an object id to its clear bytes. `Err(())` is a
/// gap: a part that is missing, a segment whose lines do not number exactly its range, a base line past the base.
#[allow(clippy::result_unit_err)]
pub fn take(
    head: &Value,
    seq_applied: u64,
    parts: &BTreeMap<String, Vec<u8>>,
) -> Result<Vec<Value>, ()> {
    let step = plan(head, seq_applied);
    let mut versions = Vec::new();
    let mut start = seq_applied;
    match step.step {
        Step::Conflict | Step::UpToDate => return Ok(versions),
        Step::Rebuild => {
            start = head["base"]["seq_through"].as_u64().unwrap_or(0);
            for id in &step.base {
                for value in values(parts.get(id).ok_or(())?) {
                    if !value.is_object() || value["seq"].as_u64().is_none_or(|s| s > start) {
                        return Err(());
                    }
                    versions.push(value);
                }
            }
            versions.sort_by(|a, b| {
                a["id"]
                    .as_str()
                    .unwrap_or_default()
                    .cmp(b["id"].as_str().unwrap_or_default())
            });
        }
        Step::Apply => {}
    }
    for segment in head["segments"].as_array().into_iter().flatten() {
        let (from, to) = (
            segment["seq_from"].as_u64().unwrap_or(0),
            segment["seq_to"].as_u64().unwrap_or(0),
        );
        if to <= start {
            continue;
        }
        let id = segment["object_id"].as_str().unwrap_or_default();
        let lines = values(parts.get(id).ok_or(())?);
        let numbered = lines.len() as u64 == to - from + 1
            && lines
                .iter()
                .zip(from..)
                .all(|(v, n)| v.is_object() && v["seq"].as_u64() == Some(n));
        if !numbered {
            return Err(());
        }
        versions.extend(
            lines
                .into_iter()
                .filter(|v| v["seq"].as_u64().is_some_and(|s| s > start)),
        );
    }
    versions.extend(
        head["tail"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|t| integer(&t["seq"]).is_some_and(|s| s > i128::from(start)))
            .cloned(),
    );
    Ok(versions)
}

/// §10.2, the writer: its tail and the new lines, as its folder has them (without newline). Returns the new tail,
/// the newest lines that fit in [`MAX_TAIL`] bytes with their newlines, and the older ones, in order, for a segment.
pub fn spill(tail: Vec<String>, new: Vec<String>) -> (Vec<String>, Vec<String>) {
    let mut lines: std::collections::VecDeque<String> = tail.into_iter().chain(new).collect();
    let mut size: usize = lines.iter().map(|l| l.len() + 1).sum();
    let mut out = Vec::new();
    while size > MAX_TAIL {
        let Some(line) = lines.pop_front() else { break };
        size -= line.len() + 1;
        out.push(line);
    }
    (lines.into_iter().collect(), out)
}

/// §10.2, the writer: how many lines of a base (in id order, without newline) go in each part of up to
/// [`MAX_PART`] bytes, newlines included.
pub fn base_parts<S: AsRef<str>>(lines: &[S]) -> Vec<usize> {
    let mut counts: Vec<usize> = Vec::new();
    let mut size = 0;
    for line in lines {
        let n = line.as_ref().len() + 1;
        if counts.is_empty() || size + n > MAX_PART {
            counts.push(0);
            size = 0;
        }
        if let Some(last) = counts.last_mut() {
            *last += 1;
        }
        size += n;
    }
    counts
}

/// NDJSON of `lines`, each with its newline: a segment or a part of the base.
pub fn ndjson<'a>(lines: impl IntoIterator<Item = &'a Value>) -> Vec<u8> {
    let mut out = Vec::new();
    for line in lines {
        if let Ok(text) = serde_json::to_vec(line) {
            out.extend_from_slice(&text);
            out.push(b'\n');
        }
    }
    out
}
