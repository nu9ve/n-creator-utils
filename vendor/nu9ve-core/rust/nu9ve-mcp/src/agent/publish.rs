//! `cloud_v1` 0.13 (nu9ve-agent-v1 §5.4): what this machine publishes. The cloud module does the work; here, what
//! the agent checks before running it and when it lets a document go out.
//!
//! - A document (`nu9ve-doc-feed/1`, one per machine and name) goes out at most once a minute per name. One that
//!   arrives sooner waits, replaced by any newer one, and goes out when the minute ends; the module does not
//!   publish one equal to the last.
//! - `nu9ve-projects-snapshot/1` is checked with `nu9ve-projects` and must name this machine.

use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::time::{Duration, Instant, SystemTime};

/// The least time between two publications of one document.
pub const DOC_EVERY: Duration = Duration::from_secs(60);
/// The largest document the module carries: 64 parts of 1000 KiB (`nu9ve-items` `MAX_BASE_PARTS` × `MAX_PART`).
pub const MAX_DOC: usize = 64 * 1000 * 1024;

/// Whether `doc` names a document: `<name>/<version>`, as `^[a-z][a-z0-9.-]{0,63}/[0-9]{1,6}$`.
pub fn is_doc(doc: &str) -> bool {
    let Some((name, version)) = doc.split_once('/') else {
        return false;
    };
    let b = name.as_bytes();
    (1..=64).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'-' | b'.'))
        && (1..=6).contains(&version.len())
        && version.bytes().all(|c| c.is_ascii_digit())
}

/// Why a document cannot be published, before the module sees it: `None` when it can.
pub fn doc_problem(doc: &str, bytes: &[u8], device_id: &str) -> Option<String> {
    if bytes.len() > MAX_DOC {
        return Some("El documento pasa de 64 partes de 1000 KiB.".into());
    }
    if doc == nu9ve_projects::CONTRACT {
        let snapshot = match nu9ve_projects::validate(bytes) {
            Ok(v) => v,
            Err(p) => {
                return Some(match p.at {
                    Some(at) => format!("La foto no es válida: {} en {at}.", p.code),
                    None => format!("La foto no es válida: {}.", p.code),
                });
            }
        };
        if snapshot["device_id"] != device_id {
            return Some("La foto no es de esta máquina (device_id).".into());
        }
    }
    None
}

/// What to do with a document now.
#[derive(Debug, PartialEq, Eq)]
pub enum Decision {
    /// Publish it now.
    Now,
    /// Keep it; it goes out at this instant.
    Wait(Instant),
}

/// When a document may go out: now, if the last went out at least `every` ago (or never).
pub fn decide(last_sent: Option<Instant>, now: Instant, every: Duration) -> Decision {
    match last_sent {
        Some(at) if now < at + every => Decision::Wait(at + every),
        _ => Decision::Now,
    }
}

/// One document's turn.
#[derive(Default)]
struct Slot {
    /// When it last went out.
    last_sent: Option<Instant>,
    /// The newest one waiting, with when it goes out.
    pending: Option<(Vec<u8>, Instant)>,
}

/// The documents of this machine, between the apps' calls and the loop that publishes the waiting ones.
pub struct Docs {
    every: Duration,
    slots: BTreeMap<String, Slot>,
}

impl Default for Docs {
    fn default() -> Self {
        Self::new(DOC_EVERY)
    }
}

impl Docs {
    /// `every` is [`DOC_EVERY`]; shorter only in QA.
    pub fn new(every: Duration) -> Self {
        Self {
            every,
            slots: BTreeMap::new(),
        }
    }

    /// The least time between two publications of one document.
    pub fn every(&self) -> Duration {
        self.every
    }

    /// Whether `doc` may go out now; if not, it waits (replacing any older one) and this says until when.
    pub fn offer(&mut self, doc: &str, bytes: &[u8], now: Instant) -> Decision {
        let every = self.every;
        let slot = self.slots.entry(doc.to_owned()).or_default();
        let decision = decide(slot.last_sent, now, every);
        match decision {
            Decision::Now => slot.pending = None,
            Decision::Wait(at) => slot.pending = Some((bytes.to_vec(), at)),
        }
        decision
    }

    /// Keeps `bytes` to go out at `at` (the module was busy, or the network failed), unless a newer one waits.
    pub fn keep(&mut self, doc: &str, bytes: &[u8], at: Instant) {
        let slot = self.slots.entry(doc.to_owned()).or_default();
        if slot.pending.is_none() {
            slot.pending = Some((bytes.to_vec(), at));
        }
    }

    /// The document went out (or the module found it equal to the last).
    pub fn sent(&mut self, doc: &str, now: Instant) {
        self.slots.entry(doc.to_owned()).or_default().last_sent = Some(now);
    }

    /// The person turned the document off: nothing of it waits.
    pub fn drop_pending(&mut self, doc: &str) {
        if let Some(slot) = self.slots.get_mut(doc) {
            slot.pending = None;
        }
    }

    /// The documents whose turn came, taken out of the queue.
    pub fn due(&mut self, now: Instant) -> Vec<(String, Vec<u8>)> {
        let mut out = Vec::new();
        for (doc, slot) in &mut self.slots {
            if slot.pending.as_ref().is_some_and(|(_, at)| *at <= now)
                && let Some((bytes, _)) = slot.pending.take()
            {
                out.push((doc.clone(), bytes));
            }
        }
        out
    }

    /// When the next waiting document goes out.
    pub fn next(&self) -> Option<Instant> {
        self.slots
            .values()
            .filter_map(|s| s.pending.as_ref().map(|(_, at)| *at))
            .min()
    }

    /// When `doc` goes out, if it waits, as UTC.
    pub fn due_at(&self, doc: &str, now: Instant) -> Option<String> {
        let (_, at) = self.slots.get(doc)?.pending.as_ref()?;
        let wall = SystemTime::now() + at.saturating_duration_since(now);
        let secs = wall
            .duration_since(SystemTime::UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs();
        Some(nu9ve_device::utc_at(secs as i64))
    }

    /// What `cloud_publish_state` adds to each document: whether one waits and until when.
    pub fn annotate(&self, state: &mut Value, now: Instant) {
        if let Some(docs) = state.get_mut("docs").and_then(Value::as_array_mut) {
            for d in docs {
                let doc = d["doc"].as_str().unwrap_or_default().to_owned();
                let due = self.due_at(&doc, now);
                if let Some(d) = d.as_object_mut() {
                    d.insert("waiting".into(), json!(due.is_some()));
                    d.insert("due_at".into(), json!(due));
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn examples() -> Value {
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
            .join("../../data/agent-examples-v1.json");
        serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
    }

    #[test]
    fn document_names_of_the_examples() {
        for case in examples()["cloud_publish"]["docs"].as_array().unwrap() {
            let doc = case["doc"].as_str().unwrap();
            assert_eq!(is_doc(doc), case["valid"] == true, "{doc}");
        }
    }

    #[test]
    fn turns_of_the_examples() {
        let t0 = Instant::now();
        for case in examples()["cloud_publish"]["turns"].as_array().unwrap() {
            let last = case["last_sent"]
                .as_u64()
                .map(|s| t0 + Duration::from_secs(s));
            let now = t0 + Duration::from_secs(case["now"].as_u64().unwrap());
            let want = match case["wait_until"].as_u64() {
                Some(s) => Decision::Wait(t0 + Duration::from_secs(s)),
                None => Decision::Now,
            };
            assert_eq!(decide(last, now, DOC_EVERY), want, "{}", case["name"]);
        }
    }

    #[test]
    fn the_newest_waiting_document_goes_out_when_its_minute_ends() {
        let t0 = Instant::now();
        let s = Duration::from_secs;
        let mut docs = Docs::default();
        assert_eq!(docs.offer("a/1", b"1", t0), Decision::Now);
        docs.sent("a/1", t0);
        assert_eq!(
            docs.offer("a/1", b"2", t0 + s(10)),
            Decision::Wait(t0 + s(60))
        );
        assert_eq!(
            docs.offer("a/1", b"3", t0 + s(20)),
            Decision::Wait(t0 + s(60))
        );
        // A failed one does not replace a newer one waiting.
        docs.keep("a/1", b"old", t0 + s(30));
        assert_eq!(docs.next(), Some(t0 + s(60)));
        assert!(docs.due(t0 + s(59)).is_empty());
        assert_eq!(docs.due(t0 + s(60)), [("a/1".to_owned(), b"3".to_vec())]);
        assert_eq!(docs.next(), None);
        docs.offer("a/1", b"4", t0 + s(61));
        docs.drop_pending("a/1");
        assert_eq!(docs.next(), None);
    }

    #[test]
    fn a_snapshot_must_be_valid_and_of_this_machine() {
        let me = "5577236d-8f1e-4c2b-9a3d-0e1f2a3b4c5d";
        let snapshot = json!({"contract": nu9ve_projects::CONTRACT, "device_id": me, "device_name": "M1",
            "taken_at": "2026-12-17T20:00:00Z", "code": []});
        let bytes = serde_json::to_vec(&snapshot).unwrap();
        assert_eq!(doc_problem(nu9ve_projects::CONTRACT, &bytes, me), None);
        let other = "8a1f2b3c-4d5e-4f60-8a71-b2c3d4e5f607";
        assert!(doc_problem(nu9ve_projects::CONTRACT, &bytes, other).is_some());
        let mut bad_time = snapshot.clone();
        bad_time["taken_at"] = json!("ayer");
        let bytes = serde_json::to_vec(&bad_time).unwrap();
        assert!(doc_problem(nu9ve_projects::CONTRACT, &bytes, me).is_some());
        // Another document is the module's to judge.
        assert_eq!(doc_problem("example-doc/1", b"{}", me), None);
    }
}
