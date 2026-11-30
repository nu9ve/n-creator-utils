//! §6: a temporary look (a hold) keeps what each fixture showed before it, and gives it back when it is
//! released, unless the person changed that fixture by hand meanwhile. Holds stack per fixture: releasing
//! one under another hands its "before" to the one on top, which restores it later.

use crate::state::State;
use std::collections::BTreeMap;

#[derive(Clone, Debug, PartialEq)]
struct Entry {
    hold: String,
    previous: State,
    /// What this hold asked for (only what the fixture can show), or `None` when it cannot be known
    /// (a scene of the bridge): then the release always restores.
    applied: Option<State>,
}

#[derive(Clone, Debug, Default)]
pub struct Holds {
    stacks: BTreeMap<String, Vec<Entry>>,
}

impl Holds {
    /// `hold` takes `fixture`, which showed `read`, asking for `asked`. A second take by the same hold
    /// keeps the first "before" and adds to what it asked for.
    pub fn take(&mut self, hold: &str, fixture: &str, read: &State, asked: Option<&State>) {
        let stack = self.stacks.entry(fixture.to_owned()).or_default();
        if let Some(e) = stack.iter_mut().find(|e| e.hold == hold) {
            e.applied = match (&e.applied, asked) {
                (Some(a), Some(b)) => Some(a.merge(b)),
                _ => None,
            };
        } else {
            stack.push(Entry {
                hold: hold.to_owned(),
                previous: read.clone(),
                applied: asked.cloned(),
            });
        }
    }

    /// Releases `hold`. Returns, per fixture, the state to give back. A fixture changed by hand (its read
    /// state no longer shows what the hold applied) is left as the person put it.
    pub fn release(
        &mut self,
        hold: &str,
        read: impl Fn(&str) -> Option<State>,
    ) -> Vec<(String, State)> {
        let mut out = Vec::new();
        for (fixture, stack) in &mut self.stacks {
            let Some(i) = stack.iter().position(|e| e.hold == hold) else {
                continue;
            };
            let entry = stack.remove(i);
            if i < stack.len() {
                stack[i].previous = entry.previous;
                continue;
            }
            let now = read(fixture).unwrap_or_default();
            if entry.applied.as_ref().is_some_and(|a| !a.shown_in(&now)) {
                continue;
            }
            out.push((fixture.clone(), entry.previous));
        }
        self.stacks.retain(|_, s| !s.is_empty());
        out
    }

    /// The holds that are active now, by name, with the fixtures each one has.
    pub fn active(&self) -> BTreeMap<String, Vec<String>> {
        let mut out: BTreeMap<String, Vec<String>> = BTreeMap::new();
        for (fixture, stack) in &self.stacks {
            for e in stack {
                out.entry(e.hold.clone()).or_default().push(fixture.clone());
            }
        }
        out
    }

    pub fn holds(&self, hold: &str) -> bool {
        self.stacks.values().flatten().any(|e| e.hold == hold)
    }
}
