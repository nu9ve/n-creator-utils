//! Transcripts of the suite (nu9ve-transcript-v1): the check of a document (§2.4), its normal form (§3) and the
//! lines of live captions (§4, [`captions`]).
//!
//! A reader calls [`parse`]. A writer builds the document, calls [`normal`] and saves it if [`problem`] of its bytes
//! is `None`. Fields the contract does not name are kept, at the top and in each row.
//!
//! `data/transcript-examples-v1.json` holds the cases this crate and `scripts/transcript-examples.py` agree on.
//!
//! Limits of `serde_json`, where the reference reads the text and this crate says `not_json`: a number beyond a double
//! (`1e400`), half a surrogate pair (`"\ud800"`), and more than 127 nested levels. The integer `-0` reads as a
//! decimal, so it is not an `epoch_us` nor a `u`; an integer beyond 64 bits reads as its nearest double.

pub mod captions;

use serde_json::{Map, Number, Value, json};
use std::cmp::Ordering;

pub const CONTRACT: &str = "nu9ve-transcript/1";
/// §1: bytes of a document, at most.
pub const MAX_DOCUMENT: usize = 64 * 1024 * 1024;

/// 2⁵³−1, the largest `epoch_us` and `u`.
const MAX_SAFE: u64 = (1 << 53) - 1;
/// §3 step 2: the shortest a row lasts, in seconds.
const MIN_S: f64 = 0.001;
/// §3 step 5: a longer gap, or a longer segment, starts a new segment.
const GAP_S: f64 = 0.9;
const SPAN_S: f64 = 8.0;

/// §2.4 on a document's bytes: the first code that applies, or `None` for a transcript in normal form.
pub fn problem(bytes: &[u8]) -> Option<&'static str> {
    let doc = match read(bytes) {
        Ok(doc) => doc,
        Err(code) => return Some(code),
    };
    let parts = Parts::of(&doc);
    let is = |key: &str, rows: &[Value]| match doc.get(key) {
        Some(Value::Array(given)) => same_list(given, rows),
        // Only an absent `events` is `[]` here: a null one is valid but not in normal form.
        Some(_) => false,
        None => rows.is_empty(),
    };
    let canonical = doc["text"].as_str() == Some(&parts.text)
        && is("words", &parts.words)
        && is("segments", &parts.segments)
        && is("events", &parts.events);
    (!canonical).then_some("not_canonical")
}

/// What a reader does with a document (§2.4): its normal form, also when it was `not_canonical`, or the code that
/// rejects it.
pub fn parse(bytes: &[u8]) -> Result<Value, &'static str> {
    read(bytes).map(|doc| normal_of(&doc))
}

/// §2.4 on a value, without the size, the text and the normal form: the first code from `not_object` to `bad_events`.
pub fn shape_problem(value: &Value) -> Option<&'static str> {
    match value {
        Value::Object(doc) => object_problem(doc),
        _ => Some("not_object"),
    }
}

/// §3: the normal form of a document. One that has a [`shape_problem`] has none, and comes back as it is.
pub fn normal(doc: &Value) -> Value {
    match doc {
        Value::Object(map) if object_problem(map).is_none() => normal_of(map),
        _ => doc.clone(),
    }
}

/// §3: whether two documents are equal, with numbers by their value (`1` is `1.0`) and an absent `events` as `[]`.
pub fn same(a: &Value, b: &Value) -> bool {
    static NO_EVENTS: Value = Value::Array(Vec::new());
    let (Value::Object(x), Value::Object(y)) = (a, b) else {
        return same_value(a, b);
    };
    let events = |doc: &Map<String, Value>| doc.contains_key("events");
    x.len() - usize::from(events(x)) == y.len() - usize::from(events(y))
        && x.iter().all(|(key, value)| {
            key == "events" || y.get(key).is_some_and(|other| same_value(value, other))
        })
        && same_value(
            x.get("events").unwrap_or(&NO_EVENTS),
            y.get("events").unwrap_or(&NO_EVENTS),
        )
}

/// §2.4 up to `bad_events`.
fn read(bytes: &[u8]) -> Result<Map<String, Value>, &'static str> {
    if bytes.len() > MAX_DOCUMENT {
        return Err("too_large");
    }
    if bytes.starts_with(b"\xef\xbb\xbf") {
        return Err("bom");
    }
    match serde_json::from_slice(bytes) {
        Ok(Value::Object(doc)) => object_problem(&doc).map_or(Ok(doc), Err),
        Ok(_) => Err("not_object"),
        Err(_) => Err("not_json"),
    }
}

fn object_problem(doc: &Map<String, Value>) -> Option<&'static str> {
    for (key, code) in [
        ("contract", "missing_contract"),
        ("duration", "missing_duration"),
        ("text", "missing_text"),
        ("words", "missing_words"),
        ("segments", "missing_segments"),
    ] {
        if !doc.contains_key(key) {
            return Some(code);
        }
    }
    if doc["contract"] != CONTRACT {
        return Some("unknown_contract");
    }
    if finite(doc.get("duration")).is_none_or(|duration| duration < 0.0) {
        return Some("bad_duration");
    }
    if !optional(doc, "language", |v| v.as_str().is_some_and(is_language)) {
        return Some("bad_language");
    }
    if !optional(doc, "provider", |v| v.as_str().is_some_and(is_provider)) {
        return Some("bad_provider");
    }
    if !optional(doc, "model", |v| is_short_text(v, 1, 256)) {
        return Some("bad_model");
    }
    if !optional(doc, "revision", |v| is_short_text(v, 1, 128)) {
        return Some("bad_revision");
    }
    if !optional(doc, "epoch_us", |v| safe_integer(v).is_some()) {
        return Some("bad_epoch");
    }
    if !doc["text"].is_string() {
        return Some("bad_text");
    }
    if !are_rows(&doc["words"], "word", |_| true) {
        return Some("bad_words");
    }
    if !are_rows(&doc["segments"], "text", |_| true) {
        return Some("bad_segments");
    }
    let kind = |row: &Map<String, Value>| row.get("kind").is_some_and(|v| is_short_text(v, 0, 64));
    if !optional(doc, "events", |v| are_rows(v, "text", kind)) {
        return Some("bad_events");
    }
    None
}

/// §2.2: a list whose rows have their times, their text and, if any, a valid confidence and speaker.
fn are_rows(value: &Value, text: &str, more: impl Fn(&Map<String, Value>) -> bool) -> bool {
    let is_row = |row: &Value| {
        row.as_object().is_some_and(|row| {
            finite(row.get("start")).is_some()
                && finite(row.get("end")).is_some()
                && row.get(text).is_some_and(Value::is_string)
                && optional(row, "confidence", |v| {
                    finite(Some(v)).is_some_and(|c| (0.0..=1.0).contains(&c))
                })
                && optional(row, "speaker_id", |v| is_short_text(v, 1, 64))
                && more(row)
        })
    };
    value.as_array().is_some_and(|rows| rows.iter().all(is_row))
}

/// Absent and null are the same; anything else has to pass `check`.
fn optional(doc: &Map<String, Value>, key: &str, check: impl Fn(&Value) -> bool) -> bool {
    doc.get(key).is_none_or(|v| v.is_null() || check(v))
}

/// A finite JSON number; a boolean is not one.
fn finite(value: Option<&Value>) -> Option<f64> {
    value?.as_f64().filter(|x| x.is_finite())
}

/// An integer from 0 to 2⁵³−1, written without a point or an exponent.
fn safe_integer(value: &Value) -> Option<u64> {
    value.as_u64().filter(|n| *n <= MAX_SAFE)
}

/// `min` to `max` code points, no control characters.
fn is_short_text(value: &Value, min: usize, max: usize) -> bool {
    value.as_str().is_some_and(|text| {
        (min..=max).contains(&text.chars().take(max + 1).count())
            && !text.contains(char::is_control)
    })
}

/// `^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$`
fn is_language(text: &str) -> bool {
    let mut parts = text.split('-').map(str::as_bytes);
    parts
        .next()
        .is_some_and(|p| (2..=3).contains(&p.len()) && p.iter().all(u8::is_ascii_lowercase))
        && parts.all(|p| (2..=8).contains(&p.len()) && p.iter().all(u8::is_ascii_alphanumeric))
}

/// `^[a-z][a-z0-9_]{0,63}$`
fn is_provider(text: &str) -> bool {
    text.len() <= 64
        && text.starts_with(|c: char| c.is_ascii_lowercase())
        && text
            .bytes()
            .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'_')
}

/// What §3 changes of a document.
struct Parts {
    text: String,
    words: Vec<Value>,
    segments: Vec<Value>,
    events: Vec<Value>,
}

impl Parts {
    /// The steps of §3. `doc` has no `object_problem`.
    fn of(doc: &Map<String, Value>) -> Self {
        let duration = number(&doc["duration"]);
        let words = spoken_rows(&doc["words"], "word", duration);
        let mut segments = spoken_rows(&doc["segments"], "text", duration);
        if segments.is_empty() {
            segments = segments_of(&words);
        }
        let mut events = doc
            .get("events")
            .map_or_else(Vec::new, |rows| timed_rows(rows, duration, true));
        events.retain(|row| !clean(string(&row["text"]), false).is_empty());
        let mut text = clean(string(&doc["text"]), true);
        if text.is_empty() {
            text = clean(&joined(&segments, "text"), false);
        }
        Self {
            text,
            words,
            segments,
            events,
        }
    }
}

fn normal_of(doc: &Map<String, Value>) -> Value {
    let parts = Parts::of(doc);
    // Copied without the lists that change, each key in its place.
    let mut out: Map<String, Value> = doc
        .iter()
        .map(|(key, value)| {
            let changes = matches!(key.as_str(), "text" | "words" | "segments" | "events");
            (
                key.clone(),
                if changes { Value::Null } else { value.clone() },
            )
        })
        .collect();
    out.insert("text".into(), parts.text.into());
    out.insert("words".into(), parts.words.into());
    out.insert("segments".into(), parts.segments.into());
    out.insert("events".into(), parts.events.into());
    Value::Object(out)
}

/// Steps 1 to 4 for words and segments.
fn spoken_rows(rows: &Value, text: &str, duration: f64) -> Vec<Value> {
    let mut rows = timed_rows(rows, duration, false);
    rows.retain_mut(|row| {
        let cleaned = clean(string(&row[text]), false);
        let keep = !cleaned.is_empty() && number(&row["end"]) > number(&row["start"]);
        row[text] = cleaned.into();
        keep
    });
    rows
}

/// Steps 2 and 3: each row inside the audio, then a stable sort by the clamped times.
fn timed_rows(rows: &Value, duration: f64, event: bool) -> Vec<Value> {
    let mut timed: Vec<(f64, f64, Value)> = rows
        .as_array()
        .into_iter()
        .flatten()
        .map(|row| {
            let (start, end) = clamp(number(&row["start"]), number(&row["end"]), duration, event);
            let mut row = row.clone();
            row["start"] = start.into();
            row["end"] = end.into();
            (start, end, row)
        })
        .collect();
    timed.sort_by(|a, b| {
        (a.0, a.1)
            .partial_cmp(&(b.0, b.1))
            .unwrap_or(Ordering::Equal)
    });
    timed.into_iter().map(|(_, _, row)| row).collect()
}

/// Step 2, in the contract's order of operations. Times beyond 2⁵³ round to a double before the comparisons and not
/// after them, which gives the same result.
fn clamp(start: f64, end: f64, duration: f64, event: bool) -> (f64, f64) {
    let mut start = larger(0.0, start);
    let mut end = larger(start + MIN_S, end);
    if duration > 0.0 {
        let last = if event {
            larger(0.0, duration - MIN_S)
        } else {
            duration
        };
        start = smaller(start, last);
        end = smaller(larger(start + MIN_S, end), duration);
    }
    (start, end)
}

/// The first unless the second is strictly beyond it, so `larger(0.0, -0.0)` is `0.0`; `f64::max` may give either.
fn larger(a: f64, b: f64) -> f64 {
    if b > a { b } else { a }
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

/// Step 5: words grouped while the gap is at most `GAP_S` and the segment at most `SPAN_S`.
fn segments_of(words: &[Value]) -> Vec<Value> {
    let (start, end) = (
        |w: &Value| number(&w["start"]),
        |w: &Value| number(&w["end"]),
    );
    let mut segments = Vec::new();
    let mut first = 0;
    for next in 1..=words.len() {
        let cut = words.get(next).is_none_or(|word| {
            start(word) - end(&words[next - 1]) > GAP_S || end(word) - start(&words[first]) > SPAN_S
        });
        if cut {
            let group = &words[first..next];
            segments.push(json!({
                "start": group[0]["start"],
                "end": group[group.len() - 1]["end"],
                "text": clean(&joined(group, "word"), false),
            }));
            first = next;
        }
    }
    segments
}

fn joined(rows: &[Value], text: &str) -> String {
    let texts: Vec<&str> = rows.iter().map(|row| string(&row[text])).collect();
    texts.join(" ")
}

/// Step 1: every control character becomes a space, then both ends are trimmed. `lines` keeps `\n`, `\r` and `\t`
/// (step 6). `char::is_control` is U+0000–U+001F and U+007F–U+009F, and `str::trim` takes `White_Space`.
fn clean(text: &str, lines: bool) -> String {
    let spaced: String = text
        .chars()
        .map(|c| match c {
            '\n' | '\r' | '\t' if lines => c,
            c if c.is_control() => ' ',
            c => c,
        })
        .collect();
    spaced.trim().to_owned()
}

/// A number or a text that `object_problem` already checked.
fn number(value: &Value) -> f64 {
    value.as_f64().unwrap_or_default()
}

fn string(value: &Value) -> &str {
    value.as_str().unwrap_or_default()
}

fn same_value(a: &Value, b: &Value) -> bool {
    match (a, b) {
        (Value::Number(x), Value::Number(y)) => same_number(x, y),
        (Value::Array(x), Value::Array(y)) => same_list(x, y),
        (Value::Object(x), Value::Object(y)) => {
            x.len() == y.len()
                && x.iter()
                    .all(|(key, value)| y.get(key).is_some_and(|other| same_value(value, other)))
        }
        _ => a == b,
    }
}

fn same_list(a: &[Value], b: &[Value]) -> bool {
    a.len() == b.len() && a.iter().zip(b).all(|(x, y)| same_value(x, y))
}

/// By exact value: 2⁵³+1 is not the double 2⁵³.
fn same_number(a: &Number, b: &Number) -> bool {
    match (a.as_i128(), b.as_i128()) {
        (Some(x), Some(y)) => x == y,
        (Some(integer), None) => is_integer(b, integer),
        (None, Some(integer)) => is_integer(a, integer),
        (None, None) => match (a.as_f64(), b.as_f64()) {
            (Some(x), Some(y)) => x == y,
            _ => a == b,
        },
    }
}

fn is_integer(number: &Number, integer: i128) -> bool {
    number
        .as_f64()
        .is_some_and(|x| x == integer as f64 && x as i128 == integer)
}
