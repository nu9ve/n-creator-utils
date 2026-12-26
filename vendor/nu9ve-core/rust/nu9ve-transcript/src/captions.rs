//! Live captions (§4): the lines of `captions.ndjson`, and what a viewer shows after reading them in order.

use crate::{finite, safe_integer};
use serde_json::Value;
use std::collections::BTreeMap;

/// Bytes of a line without its newline, at most.
pub const MAX_LINE: usize = 16 * 1024;

/// The first reason a line, without its newline, is not a caption, or `None`.
pub fn problem(line: &[u8]) -> Option<&'static str> {
    read(line).err()
}

struct Caption {
    u: u64,
    last: bool,
    text: String,
}

fn read(line: &[u8]) -> Result<Caption, &'static str> {
    if line.len() > MAX_LINE {
        return Err("too_large");
    }
    let value: Value = serde_json::from_slice(line).map_err(|_| "not_json")?;
    let line = value.as_object().ok_or("not_object")?;
    let t = line.get("t").ok_or("missing_t")?;
    let u = line.get("u").ok_or("missing_u")?;
    let kind = line.get("kind").ok_or("missing_kind")?;
    let text = line.get("text").ok_or("missing_text")?;
    finite(Some(t)).filter(|t| *t >= 0.0).ok_or("bad_t")?;
    let u = safe_integer(u).ok_or("bad_u")?;
    let last = match kind.as_str() {
        Some("final") => true,
        Some("partial") => false,
        _ => return Err("bad_kind"),
    };
    let text = text
        .as_str()
        .filter(|text| !text.contains(char::is_control))
        .ok_or("bad_text")?;
    Ok(Caption {
        u,
        last,
        text: text.to_owned(),
    })
}

/// What a viewer knows after the lines it was fed.
#[derive(Debug, Clone, Default)]
pub struct View {
    finals: BTreeMap<u64, String>,
    partial: Option<(u64, String)>,
}

/// What a viewer shows: the finals in the order of their `u` and, after them, the open partial.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Shown<'a> {
    pub finals: Vec<&'a str>,
    /// An open partial may be `""`.
    pub partial: Option<&'a str>,
}

impl View {
    pub fn new() -> Self {
        Self::default()
    }

    /// Reads the next line, without its newline. An invalid one, or one of a closed `u`, changes nothing.
    pub fn feed(&mut self, line: &[u8]) {
        let Ok(Caption { u, last, text }) = read(line) else {
            return;
        };
        if self.finals.contains_key(&u) {
            return;
        }
        let open = self.partial.as_ref().map(|(open, _)| *open);
        if last {
            self.finals.insert(u, text);
            if open == Some(u) {
                self.partial = None;
            }
        } else if open.is_none_or(|open| u >= open) {
            self.partial = Some((u, text));
        }
    }

    pub fn shown(&self) -> Shown<'_> {
        Shown {
            finals: self.finals.values().map(String::as_str).collect(),
            partial: self.partial.as_ref().map(|(_, text)| text.as_str()),
        }
    }
}
