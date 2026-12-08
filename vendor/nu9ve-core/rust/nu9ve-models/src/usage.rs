//! The usage entry of nu9ve-usage-v1: what a valid one is (§1, §2), the local folder and its writer (§4), and
//! what a reader sums (§5). The same checks, in the same order, as `scripts/usage-examples.py`.

use crate::money::{BALANCE_SCALE, COST_SCALE, Decimal, Round};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, HashSet};
use std::fs;
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

pub const CONTRACT: &str = "nu9ve-usage/1";
/// One entry, without its newline.
pub const MAX_BYTES: usize = 4 * 1024;

pub const PURPOSES: [&str; 6] = [
    "app.task",
    "chat.response",
    "summary",
    "embedding",
    "evaluation",
    "agent.tool",
];
pub const TRIGGERS: [&str; 5] = ["user", "schedule", "agent", "retry", "system"];
pub const ROUTES: [&str; 2] = ["byok", "gateway"];
pub const EFFORTS: [&str; 6] = ["none", "minimal", "low", "medium", "high", "xhigh"];
pub const FINISHES: [&str; 5] = ["stop", "length", "tool_calls", "content_filter", "error"];
pub const COST_STATUS: [&str; 5] = [
    "unpriced",
    "estimated",
    "provider_reported",
    "invoice_reconciled",
    "disputed",
];
pub const OUTCOMES: [&str; 4] = ["ok", "failed", "cancelled", "cache_hit"];
pub const TOKENS: [&str; 5] = ["input", "output", "reasoning", "cache_read", "cache_write"];

// ------------------------------------------------------------------------------------------------- the patterns

fn all(s: &str, ok: impl Fn(u8) -> bool) -> bool {
    s.bytes().all(ok)
}

fn lower_digit(b: u8) -> bool {
    b.is_ascii_lowercase() || b.is_ascii_digit()
}

/// `[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}`.
pub fn is_uuid(s: &str) -> bool {
    let parts: Vec<&str> = s.split('-').collect();
    parts.len() == 5
        && parts.iter().zip([8, 4, 4, 4, 12]).all(|(p, n)| {
            p.len() == n && all(p, |b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        })
}

/// A first byte from `first` and at most `max - 1` more from `rest`.
fn token(s: &str, max: usize, first: impl Fn(u8) -> bool, rest: impl Fn(u8) -> bool) -> bool {
    let b = s.as_bytes();
    !b.is_empty() && b.len() <= max && first(b[0]) && b[1..].iter().all(|c| rest(*c))
}

pub fn is_task_key(s: &str) -> bool {
    token(s, 128, lower_digit, |b| {
        lower_digit(b) || matches!(b, b':' | b'.' | b'_' | b'-')
    })
}

pub fn is_space(s: &str) -> bool {
    token(
        s,
        128,
        |b| b.is_ascii_alphanumeric(),
        |b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-',
    )
}

pub fn is_profile(s: &str) -> bool {
    token(s, 32, lower_digit, |b| lower_digit(b) || b == b'-')
}

/// `^[a-z][a-z0-9-]{0,31}$`: an app, and a provider.
pub fn is_app(s: &str) -> bool {
    token(
        s,
        32,
        |b| b.is_ascii_lowercase(),
        |b| lower_digit(b) || b == b'-',
    )
}

pub fn is_task(s: &str) -> bool {
    token(
        s,
        64,
        |b| b.is_ascii_lowercase(),
        |b| lower_digit(b) || matches!(b, b'_' | b'.' | b'-'),
    )
}

pub fn is_provider_call_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 128 && all(s, |b| (0x21..=0x7e).contains(&b))
}

/// `^[A-Za-z0-9~][A-Za-z0-9._:/~-]{0,127}$`: the shape of a model slug in an entry.
pub fn is_model(s: &str) -> bool {
    token(
        s,
        128,
        |b| b.is_ascii_alphanumeric() || b == b'~',
        |b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b':' | b'/' | b'~' | b'-'),
    )
}

/// `^[a-z][a-z0-9_]{0,63}$`: an error code.
pub fn is_code(s: &str) -> bool {
    token(
        s,
        64,
        |b| b.is_ascii_lowercase(),
        |b| lower_digit(b) || b == b'_',
    )
}

fn is_project_key(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64 && all(s, |b| lower_digit(b) || b == b'-')
}

fn is_currency(s: &str) -> bool {
    s.len() == 3 && all(s, |b| b.is_ascii_uppercase())
}

/// `AAAA-MM-DDTHH:MM:SS[.1 to 9 digits]Z`, a day that exists, from 1970.
pub fn is_time(s: &str) -> bool {
    let b = s.as_bytes();
    if b.len() < 20 || *b.last().unwrap_or(&0) != b'Z' {
        return false;
    }
    let digits = |r: std::ops::Range<usize>| b[r].iter().all(u8::is_ascii_digit);
    let shape = digits(0..4)
        && b[4] == b'-'
        && digits(5..7)
        && b[7] == b'-'
        && digits(8..10)
        && b[10] == b'T'
        && digits(11..13)
        && b[13] == b':'
        && digits(14..16)
        && b[16] == b':'
        && digits(17..19);
    if !shape {
        return false;
    }
    let tail = &b[19..b.len() - 1];
    if !tail.is_empty()
        && !(tail[0] == b'.'
            && (2..=10).contains(&tail.len())
            && tail[1..].iter().all(u8::is_ascii_digit))
    {
        return false;
    }
    let n = |r: std::ops::Range<usize>| s[r].parse::<u32>().unwrap_or(u32::MAX);
    let (y, mo, d, h, mi, sec) = (n(0..4), n(5..7), n(8..10), n(11..13), n(14..16), n(17..19));
    if !(y >= 1970 && (1..=12).contains(&mo) && h < 24 && mi < 60 && sec < 60) {
        return false;
    }
    let leap = y % 4 == 0 && (y % 100 != 0 || y % 400 == 0);
    let days = [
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
    ][mo as usize - 1];
    (1..=days).contains(&d)
}

fn int_in(v: &Value, low: u64, high: u64) -> bool {
    v.as_u64().is_some_and(|n| (low..=high).contains(&n))
}

fn text(v: &Value, check: fn(&str) -> bool) -> bool {
    v.as_str().is_some_and(check)
}

fn one_of(v: &Value, options: &[&str]) -> bool {
    v.as_str().is_some_and(|s| options.contains(&s))
}

fn amount(v: &Value, scale: u8) -> bool {
    let Some(s) = v.as_str() else { return false };
    let decimals = s.split_once('.').map_or(0, |(_, f)| f.len());
    decimals == usize::from(scale) && Decimal::parse(s).is_ok_and(|d| !d.is_negative())
}

fn keys_are(o: &Map<String, Value>, keys: &[&str]) -> bool {
    o.len() == keys.len() && keys.iter().all(|k| o.contains_key(*k))
}

fn tokens_ok(v: &Value) -> bool {
    v.as_object().is_some_and(|o| {
        keys_are(o, &TOKENS) && TOKENS.iter().all(|k| int_in(&o[*k], 0, 1_000_000_000_000))
    })
}

fn cost_ok(v: &Value) -> bool {
    let Some(o) = v.as_object() else { return false };
    if !keys_are(o, &["status", "amount", "currency"]) || !one_of(&o["status"], &COST_STATUS) {
        return false;
    }
    if o["status"] == "unpriced" {
        return o["amount"].is_null() && o["currency"].is_null();
    }
    amount(&o["amount"], COST_SCALE) && text(&o["currency"], is_currency)
}

fn charge_ok(v: &Value) -> bool {
    v.as_object().is_some_and(|o| {
        keys_are(o, &["amount", "currency"])
            && amount(&o["amount"], BALANCE_SCALE)
            && text(&o["currency"], is_currency)
    })
}

type Check = fn(&Value) -> bool;

/// §1, in this order: (field, required, nullable, check).
const FIELDS: [(&str, bool, bool, Check); 30] = [
    ("contract", true, false, |v| v == CONTRACT),
    ("id", true, false, |v| text(v, is_uuid)),
    ("call_id", true, false, |v| text(v, is_uuid)),
    ("task_key", true, false, |v| text(v, is_task_key)),
    ("attempt", true, false, |v| int_in(v, 1, 1000)),
    ("occurred_at", true, false, |v| text(v, is_time)),
    ("device_id", true, false, |v| text(v, is_uuid)),
    ("space", true, false, |v| text(v, is_space)),
    ("profile_id", true, true, |v| text(v, is_profile)),
    ("app", true, false, |v| text(v, is_app)),
    ("task", true, false, |v| text(v, is_task)),
    ("purpose", true, false, |v| one_of(v, &PURPOSES)),
    ("trigger", true, false, |v| one_of(v, &TRIGGERS)),
    ("parent_call_id", true, true, |v| text(v, is_uuid)),
    ("route", true, false, |v| one_of(v, &ROUTES)),
    ("provider", true, false, |v| text(v, is_app)),
    ("provider_call_id", true, true, |v| {
        text(v, is_provider_call_id)
    }),
    ("model_requested", true, false, |v| text(v, is_model)),
    ("model_actual", true, true, |v| text(v, is_model)),
    ("reasoning_effort", true, true, |v| one_of(v, &EFFORTS)),
    ("generations", true, false, |v| int_in(v, 0, 1000)),
    ("finish", true, true, |v| one_of(v, &FINISHES)),
    ("latency_ms", true, false, |v| int_in(v, 0, 86_400_000)),
    ("tokens", true, false, tokens_ok),
    ("cost", true, false, cost_ok),
    ("charge", true, true, charge_ok),
    ("outcome", true, false, |v| one_of(v, &OUTCOMES)),
    ("error", false, true, |v| text(v, is_code)),
    ("corrects", false, true, |v| text(v, is_uuid)),
    ("project_key", false, false, |v| text(v, is_project_key)),
];

/// §2: `None` for a valid entry (one line, without its newline), else its first problem.
pub fn problem(raw: &str) -> Option<String> {
    if raw.len() > MAX_BYTES {
        return Some("too_large".into());
    }
    let Ok(value) = serde_json::from_str::<Value>(raw) else {
        return Some("not_json".into());
    };
    let Some(entry) = value.as_object() else {
        return Some("not_object".into());
    };
    problem_of(entry)
}

/// §2 for an entry already read.
pub fn problem_of(entry: &Map<String, Value>) -> Option<String> {
    let mut keys: Vec<&String> = entry.keys().collect();
    keys.sort();
    if let Some(k) = keys
        .into_iter()
        .find(|k| !FIELDS.iter().any(|f| f.0 == k.as_str()))
    {
        return Some(format!("unknown_field:{k}"));
    }
    for (field, required, nullable, check) in FIELDS {
        match entry.get(field) {
            None if required => return Some(format!("missing_field:{field}")),
            None => {}
            Some(Value::Null) if nullable => {}
            Some(v) if check(v) => {}
            Some(_) => return Some(format!("bad_field:{field}")),
        }
    }
    if entry["route"] == "byok" && !entry["charge"].is_null() {
        return Some("charge_on_byok".into());
    }
    if entry["outcome"] == "cache_hit" {
        let zero = entry["cost"]["amount"]
            .as_str()
            .and_then(|a| Decimal::parse(a).ok())
            .is_some_and(|d| d.is_zero());
        if entry["generations"] != 0 || !zero {
            return Some("cache_hit_cost".into());
        }
    }
    let failed = entry["outcome"] == "failed";
    let error = entry.get("error").is_some_and(|e| !e.is_null());
    if failed && !error {
        return Some("failed_without_error".into());
    }
    if !failed && error {
        return Some("error_without_failure".into());
    }
    if entry.get("corrects").is_some_and(|c| *c == entry["id"]) {
        return Some("corrects_itself".into());
    }
    None
}

// ------------------------------------------------------------------------------------------------ the folder (§4)

/// `<device_id>` or `<device_id>-<app>`.
pub fn is_folder(name: &str) -> bool {
    match (name.get(..36), name.get(36..)) {
        (Some(id), Some("")) => is_uuid(id),
        (Some(id), Some(rest)) => is_uuid(id) && rest.strip_prefix('-').is_some_and(is_app),
        _ => false,
    }
}

/// §4: `<folder>/<YYYY-MM>.jsonl`, by `occurred_at` in UTC. `None` when there is none.
pub fn path_in(folder: &str, occurred_at: &str) -> Option<PathBuf> {
    (is_folder(folder) && is_time(occurred_at))
        .then(|| Path::new(folder).join(format!("{}.jsonl", &occurred_at[..7])))
}

/// Where the suite keeps usage on this machine: `NU9VE_USAGE_DIR` (absolute) or `<suite data>/usage`, the
/// folder next to the agent's (`~/Library/Application Support/nu9ve`, `%LOCALAPPDATA%\nu9ve`).
pub fn default_root() -> Option<PathBuf> {
    if let Some(over) = std::env::var_os("NU9VE_USAGE_DIR") {
        let p = PathBuf::from(over);
        return p.is_absolute().then_some(p);
    }
    let base = if cfg!(windows) {
        PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("nu9ve")
    } else {
        PathBuf::from(std::env::var_os("HOME")?).join("Library/Application Support/nu9ve")
    };
    Some(base.join("usage"))
}

fn private_dir(dir: &Path) -> io::Result<()> {
    let mut builder = fs::DirBuilder::new();
    builder.recursive(true);
    #[cfg(unix)]
    std::os::unix::fs::DirBuilderExt::mode(&mut builder, 0o700);
    builder.create(dir)
}

/// What was read from a folder: its valid entries in the order written, and how many lines were not.
#[derive(Debug, Default, Clone)]
pub struct Lines {
    pub entries: Vec<Value>,
    pub invalid_lines: usize,
}

/// The usage folder of this machine. Each subfolder has one writer (§4).
#[derive(Debug, Clone)]
pub struct Ledger {
    root: PathBuf,
}

impl Ledger {
    pub fn new(root: impl Into<PathBuf>) -> Self {
        Self { root: root.into() }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// §4: appends one entry to `folder` under an exclusive lock, with `fsync`, in a `0600` file. A last line
    /// without its newline (a writer that died) is closed first, so it stays one invalid line.
    pub fn append(&self, folder: &str, entry: &Value) -> io::Result<PathBuf> {
        let line = entry.to_string();
        if let Some(p) = problem(&line) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                format!("not a valid usage entry: {p}"),
            ));
        }
        let occurred = entry["occurred_at"].as_str().unwrap_or_default();
        let relative = path_in(folder, occurred)
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "not a usage folder"))?;
        let path = self.root.join(relative);
        private_dir(path.parent().unwrap_or(&self.root))?;
        let mut options = fs::OpenOptions::new();
        options.create(true).read(true).append(true);
        #[cfg(unix)]
        std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
        let mut file = options.open(&path)?;
        file.lock()?;
        let written = (|| {
            let len = file.metadata()?.len();
            let mut bytes = Vec::with_capacity(line.len() + 2);
            if len > 0 {
                let mut last = [0u8; 1];
                file.seek(SeekFrom::Start(len - 1))?;
                file.read_exact(&mut last)?;
                if last[0] != b'\n' {
                    bytes.push(b'\n');
                }
            }
            bytes.extend_from_slice(line.as_bytes());
            bytes.push(b'\n');
            file.write_all(&bytes)?;
            file.sync_data()
        })();
        let _ = file.unlock();
        written.map(|()| path)
    }

    /// The folders here: `<device_id>` and `<device_id>-<app>`, sorted.
    pub fn folders(&self) -> io::Result<Vec<String>> {
        let mut out = Vec::new();
        let list = match fs::read_dir(&self.root) {
            Ok(list) => list,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(out),
            Err(e) => return Err(e),
        };
        for item in list {
            let item = item?;
            if let Some(name) = item.file_name().to_str()
                && is_folder(name)
                && item.file_type()?.is_dir()
            {
                out.push(name.to_owned());
            }
        }
        out.sort();
        Ok(out)
    }

    /// The months a folder has, `YYYY-MM`, sorted.
    pub fn months(&self, folder: &str) -> io::Result<Vec<String>> {
        let mut out = Vec::new();
        let list = match fs::read_dir(self.root.join(folder)) {
            Ok(list) => list,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(out),
            Err(e) => return Err(e),
        };
        for item in list {
            let name = item?.file_name();
            if let Some(month) = name.to_str().and_then(|n| n.strip_suffix(".jsonl"))
                && is_month(month)
            {
                out.push(month.to_owned());
            }
        }
        out.sort();
        Ok(out)
    }

    /// The entries of one month of a folder, in the order written. A missing month is empty.
    pub fn read_month(&self, folder: &str, month: &str) -> io::Result<Lines> {
        if !is_folder(folder) || !is_month(month) {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "not a usage month",
            ));
        }
        let bytes = match fs::read(self.root.join(folder).join(format!("{month}.jsonl"))) {
            Ok(b) => b,
            Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(Lines::default()),
            Err(e) => return Err(e),
        };
        Ok(parse_lines(&bytes))
    }
}

/// `YYYY-MM`.
pub fn is_month(s: &str) -> bool {
    s.len() == 7 && s.as_bytes()[4] == b'-' && is_time(&format!("{s}-01T00:00:00Z"))
}

/// The lines of a file (§5): a last line without its newline is invalid.
pub fn parse_lines(bytes: &[u8]) -> Lines {
    let mut out = Lines::default();
    let mut rest = bytes;
    while !rest.is_empty() {
        let (line, complete) = match rest.iter().position(|b| *b == b'\n') {
            Some(i) => {
                let line = &rest[..i];
                rest = &rest[i + 1..];
                (line, true)
            }
            None => {
                let line = rest;
                rest = &[];
                (line, false)
            }
        };
        let valid = complete
            .then(|| std::str::from_utf8(line).ok())
            .flatten()
            .filter(|t| problem(t).is_none())
            .and_then(|t| serde_json::from_str::<Value>(t).ok());
        match valid {
            Some(entry) => out.entries.push(entry),
            _ => out.invalid_lines += 1,
        }
    }
    out
}

/// §5: the entries that count: those no later entry corrects.
pub fn current(entries: &[Value]) -> Vec<&Value> {
    let corrected: HashSet<&str> = entries
        .iter()
        .filter_map(|e| e.get("corrects").and_then(Value::as_str))
        .collect();
    entries
        .iter()
        .filter(|e| !corrected.contains(e["id"].as_str().unwrap_or_default()))
        .collect()
}

/// §5: calls, tokens, unpriced and cost by currency (exact, 12 decimals) of entries that already count.
pub fn totals<'a>(entries: impl IntoIterator<Item = &'a Value>) -> Value {
    let mut calls = 0u64;
    let mut unpriced = 0u64;
    let mut tokens = [0u64; 5];
    let mut cost: BTreeMap<String, Decimal> = BTreeMap::new();
    for e in entries {
        calls += 1;
        for (i, k) in TOKENS.iter().enumerate() {
            tokens[i] = tokens[i].saturating_add(e["tokens"][*k].as_u64().unwrap_or(0));
        }
        if e["cost"]["status"] == "unpriced" {
            unpriced += 1;
            continue;
        }
        let (Some(c), Some(a)) = (
            e["cost"]["currency"].as_str(),
            e["cost"]["amount"]
                .as_str()
                .and_then(|a| Decimal::parse(a).ok()),
        ) else {
            continue;
        };
        let sum = cost.entry(c.to_owned()).or_insert(Decimal::ZERO);
        if let Ok(next) = sum.add(&a, COST_SCALE, Round::HalfAway) {
            *sum = next;
        }
    }
    let token_map: Map<String, Value> = TOKENS
        .iter()
        .zip(tokens)
        .map(|(k, n)| ((*k).to_owned(), json!(n)))
        .collect();
    let cost_map: Map<String, Value> = cost
        .into_iter()
        .map(|(c, d)| {
            let d = d.rescale(COST_SCALE, Round::HalfAway).unwrap_or(d);
            (c, json!(d.to_string()))
        })
        .collect();
    json!({"calls": calls, "unpriced": unpriced, "tokens": token_map, "cost": cost_map})
}
