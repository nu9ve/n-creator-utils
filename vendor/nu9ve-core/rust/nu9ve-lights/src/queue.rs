//! §7: one queue per bridge and kind of target. The latest value of a target wins (fields merge), targets
//! go out in the order they first came in, and at most one command per interval. Time is in milliseconds
//! from any origin, given by the caller, so the same rules run in the agent and in the examples.

use crate::state::State;

#[derive(Debug)]
pub struct Queue<T> {
    interval_ms: u64,
    pending: Vec<(T, State, u32)>,
    last: Option<u64>,
}

impl<T: PartialEq + Clone> Queue<T> {
    pub fn new(interval_ms: u64) -> Self {
        Self {
            interval_ms,
            pending: Vec::new(),
            last: None,
        }
    }

    /// Adds a change. Over a pending one of the same target, it merges, and its transition wins.
    pub fn push(&mut self, target: T, state: State, transition_ms: u32) {
        if let Some(p) = self.pending.iter_mut().find(|p| p.0 == target) {
            p.1 = p.1.merge(&state);
            p.2 = transition_ms;
        } else {
            self.pending.push((target, state, transition_ms));
        }
    }

    pub fn contains(&self, target: &T) -> bool {
        self.pending.iter().any(|p| &p.0 == target)
    }

    pub fn is_empty(&self) -> bool {
        self.pending.is_empty()
    }

    /// When the next command may go out, if there is one.
    pub fn due(&self) -> Option<u64> {
        if self.pending.is_empty() {
            return None;
        }
        Some(self.last.map_or(0, |l| l + self.interval_ms))
    }

    /// The next command, if one may go out at `now`.
    pub fn pop(&mut self, now: u64) -> Option<(T, State, u32)> {
        if self.pending.is_empty() || self.last.is_some_and(|l| now < l + self.interval_ms) {
            return None;
        }
        self.last = Some(now);
        Some(self.pending.remove(0))
    }

    /// Forgets what is pending for `target` (it was sent another way, or it went away).
    pub fn drop_target(&mut self, target: &T) {
        self.pending.retain(|p| &p.0 != target);
    }
}

/// The examples' simulation: events `(t, target, state)` in, what goes out and when.
pub fn simulate(interval_ms: u64, events: &[(u64, String, State)]) -> Vec<(u64, String, State)> {
    let mut events = events.to_vec();
    events.sort_by_key(|e| e.0);
    let mut queue = Queue::new(interval_ms);
    let (mut sent, mut now, mut i) = (Vec::new(), 0, 0);
    loop {
        while i < events.len() && events[i].0 <= now {
            queue.push(events[i].1.clone(), events[i].2.clone(), 0);
            i += 1;
        }
        if let Some((target, state, _)) = queue.pop(now) {
            sent.push((now, target, state));
            continue;
        }
        let next = [events.get(i).map(|e| e.0), queue.due()]
            .into_iter()
            .flatten()
            .min();
        match next {
            None => return sent,
            Some(t) => now = now.max(t),
        }
    }
}
