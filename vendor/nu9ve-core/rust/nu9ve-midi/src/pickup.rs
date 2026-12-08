//! Soft takeover of absolute controls: a fader or knob whose position differs from the value it drives does
//! nothing until it reaches that value, so moving it never makes the value jump.
//!
//! Positions and targets are 0–1, as [`crate::Gesture::Value`] gives them. The application maps its own value
//! to that scale (its `range`) before asking, and maps what comes back to its own scale.

use std::collections::HashMap;
use std::collections::hash_map::Entry;
use std::hash::Hash;

/// How close a position counts as reaching the target when it does not cross it: one step of a 7-bit control is
/// 1/127 ≈ 0.0079, so 0.008 for 7 bits and 0.004 for 14 bits.
pub fn default_tolerance(bits: u8) -> f64 {
    if bits >= 14 { 0.004 } else { 0.008 }
}

/// A target this close outside 0–1 (an `f32` value at the end of its range) counts as the end.
const EDGE: f64 = 0.000_001;

/// The takeover state of one control over one value.
///
/// Reset it ([`Pickup::reset`] or a new one) when what the control drives changes: another value, another range,
/// or the value moved by something other than this control.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Pickup {
    previous: Option<f64>,
    captured: bool,
}

impl Pickup {
    pub fn new() -> Self {
        Self::default()
    }

    /// Reads one position of the control against the value it drives (`target`).
    ///
    /// Before capture it returns `None`, until the control crosses the target between two positions or comes
    /// within `tolerance` of it; then it returns `Some(target)` (the value does not move). After capture it
    /// returns `Some(position)` for every position, without looking at the target. A target outside 0–1 can
    /// never be reached and gives `None`. A position that is not finite is ignored and gives `None`.
    pub fn apply(&mut self, position: f64, target: f64, tolerance: f64) -> Option<f64> {
        if !position.is_finite() {
            return None;
        }
        let previous = self.previous.replace(position);
        if self.captured {
            return Some(position);
        }
        let target = if (-EDGE..=1. + EDGE).contains(&target) {
            target.clamp(0., 1.)
        } else {
            return None;
        };
        let crossed = previous.is_some_and(|previous| {
            (previous <= target && position >= target) || (previous >= target && position <= target)
        });
        if crossed || (position - target).abs() <= tolerance {
            self.captured = true;
            return Some(target);
        }
        None
    }

    /// Whether the control already drives the value. While it does not, an application may show that the
    /// control is waiting to be picked up.
    pub fn captured(&self) -> bool {
        self.captured
    }

    /// The last position read, captured or not.
    pub fn position(&self) -> Option<f64> {
        self.previous
    }

    /// Forgets the capture and the last position.
    pub fn reset(&mut self) {
        *self = Self::default();
    }
}

/// One [`Pickup`] per control, each with the context it was captured in (for example which value, which range
/// and the revision of that value). A different context starts that control over.
#[derive(Clone, Debug)]
pub struct Pickups<K, C> {
    controls: HashMap<K, (C, Pickup)>,
}

impl<K, C> Default for Pickups<K, C> {
    fn default() -> Self {
        Self {
            controls: HashMap::new(),
        }
    }
}

impl<K: Eq + Hash, C: PartialEq> Pickups<K, C> {
    pub fn new() -> Self {
        Self::default()
    }

    /// [`Pickup::apply`] for `control`, after starting it over if `context` is not the one it had.
    pub fn apply(
        &mut self,
        control: K,
        context: C,
        position: f64,
        target: f64,
        tolerance: f64,
    ) -> Option<f64> {
        let entry = match self.controls.entry(control) {
            Entry::Occupied(occupied) => {
                let entry = occupied.into_mut();
                if entry.0 != context {
                    *entry = (context, Pickup::default());
                }
                entry
            }
            Entry::Vacant(vacant) => vacant.insert((context, Pickup::default())),
        };
        entry.1.apply(position, target, tolerance)
    }

    /// Whether `control` drives its value now. A control never read is not captured.
    pub fn captured(&self, control: &K) -> bool {
        self.controls
            .get(control)
            .is_some_and(|(_, p)| p.captured())
    }

    /// Forgets one control.
    pub fn release(&mut self, control: &K) {
        self.controls.remove(control);
    }

    /// Forgets every control: a new map, a new device, or every value moved at once.
    pub fn clear(&mut self) {
        self.controls.clear();
    }

    /// Forgets the controls whose context matches, for example every control on a value that just changed.
    pub fn release_where(&mut self, mut stale: impl FnMut(&C) -> bool) {
        self.controls.retain(|_, (context, _)| !stale(context));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn crossing_captures_at_the_target_before_following() {
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.8, 0.5, 0.004), None);
        assert_eq!(pickup.apply(0.65, 0.5, 0.004), None);
        assert!(!pickup.captured());
        assert_eq!(pickup.apply(0.48, 0.5, 0.004), Some(0.5));
        assert!(pickup.captured());
        assert_eq!(pickup.apply(0.44, 0.5, 0.004), Some(0.44));
        // Captured, it follows the control and no longer looks at the target.
        assert_eq!(pickup.apply(0.9, 0.1, 0.004), Some(0.9));
        assert_eq!(pickup.position(), Some(0.9));
    }

    #[test]
    fn crossing_from_below_and_landing_exactly() {
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.1, 0.5, 0.004), None);
        assert_eq!(pickup.apply(0.7, 0.5, 0.004), Some(0.5));
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.2, 0.5, 0.004), None);
        assert_eq!(pickup.apply(0.5, 0.5, 0.004), Some(0.5));
    }

    #[test]
    fn the_first_position_captures_only_within_tolerance() {
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.503, 0.5, 0.004), Some(0.5));
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.505, 0.5, 0.004), None);
        assert_eq!(pickup.apply(0.506, 0.5, 0.004), None);
        assert_eq!(pickup.apply(0.507, 0.5, default_tolerance(7)), Some(0.5));
    }

    #[test]
    fn outside_the_range_stays_uncaptured() {
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.6, 1.1, 0.004), None);
        assert_eq!(pickup.apply(1., 1.1, 0.004), None);
        assert_eq!(pickup.apply(0.5, -0.2, 0.004), None);
        assert!(!pickup.captured());
        assert_eq!(pickup.apply(0.5, 0.5, 0.004), Some(0.5));
    }

    #[test]
    fn a_target_a_hair_outside_counts_as_the_end() {
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.9, 1.000_000_5, 0.004), None);
        assert_eq!(pickup.apply(1., 1.000_000_5, 0.004), Some(1.));
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0., -0.000_000_5, 0.004), Some(0.));
    }

    #[test]
    fn positions_that_are_not_finite_are_ignored() {
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.8, 0.5, 0.004), None);
        assert_eq!(pickup.apply(f64::NAN, 0.5, 0.004), None);
        assert_eq!(pickup.position(), Some(0.8));
        assert_eq!(pickup.apply(0.4, 0.5, 0.004), Some(0.5));
        assert_eq!(pickup.apply(f64::INFINITY, 0.5, 0.004), None);
    }

    #[test]
    fn reset_waits_again() {
        let mut pickup = Pickup::new();
        assert_eq!(pickup.apply(0.5, 0.5, 0.004), Some(0.5));
        pickup.reset();
        assert_eq!(pickup.position(), None);
        assert_eq!(pickup.apply(0.9, 0.5, 0.004), None);
    }

    #[test]
    fn tolerance_follows_the_resolution() {
        assert_eq!(default_tolerance(7), 0.008);
        assert_eq!(default_tolerance(14), 0.004);
    }

    #[test]
    fn each_control_keeps_its_own_capture_and_context() {
        let mut pickups: Pickups<u8, (u32, u32)> = Pickups::new();
        // Control 1 on value revision (0, 1) picks up; control 2 is still waiting.
        assert_eq!(pickups.apply(1, (0, 1), 0.5, 0.5, 0.004), Some(0.5));
        assert_eq!(pickups.apply(2, (1, 1), 0.9, 0.2, 0.004), None);
        assert!(pickups.captured(&1) && !pickups.captured(&2) && !pickups.captured(&3));
        assert_eq!(pickups.apply(1, (0, 1), 0.7, 0.5, 0.004), Some(0.7));
        // The value moved elsewhere: a new revision starts control 1 over, and the old position is forgotten.
        assert_eq!(pickups.apply(1, (0, 2), 0.6, 0.3, 0.004), None);
        assert!(!pickups.captured(&1));
        assert_eq!(pickups.apply(1, (0, 2), 0.2, 0.3, 0.004), Some(0.3));
        // Control 2 crosses its own target.
        assert_eq!(pickups.apply(2, (1, 1), 0.1, 0.2, 0.004), Some(0.2));
        pickups.release_where(|&(value, _)| value == 1);
        assert!(pickups.captured(&1) && !pickups.captured(&2));
        pickups.release(&1);
        assert!(!pickups.captured(&1));
        assert_eq!(pickups.apply(1, (0, 2), 0.25, 0.3, 0.004), None);
        pickups.clear();
        assert!(!pickups.captured(&1));
    }
}
