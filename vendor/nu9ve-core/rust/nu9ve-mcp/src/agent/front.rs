//! nu9ve-surface-v1 §12.2: an app opened by the suite page has to end up in front, on every system the same way:
//! open, look, and once more if it is not.

use std::time::{Duration, Instant};

/// What an open in front came to.
#[derive(Debug, PartialEq, Eq)]
pub enum Opened {
    /// In front after this many runs of `open` (1 or 2).
    Front(u8),
    /// `open` ran, twice, and the app never came to the front; what was in front instead, if known.
    NotFront(Option<String>),
    /// `open` failed both times; the last error.
    Failed(String),
}

/// Runs `open` and waits up to `wait` for `front` to say the app is in front; if it is not, or `open`
/// failed, once more. `open` gets the try (1 or 2). `front` returns `Ok(())` when it is, `Err(what)` with what
/// is in front instead. The system may refuse a background process the focus once (macOS's cooperative
/// activation, Windows's foreground lock) or the first `open` after a long idle may come too late: a second
/// one is enough.
pub fn bring_to_front(
    mut open: impl FnMut(u8) -> Result<(), String>,
    mut front: impl FnMut() -> Result<(), Option<String>>,
    wait: Duration,
    poll: Duration,
) -> Opened {
    let mut last = Opened::Failed(String::new());
    for tries in 1..=2u8 {
        if let Err(e) = open(tries) {
            last = Opened::Failed(e);
            continue;
        }
        let deadline = Instant::now() + wait;
        loop {
            match front() {
                Ok(()) => return Opened::Front(tries),
                Err(other) if Instant::now() >= deadline => {
                    last = Opened::NotFront(other);
                    break;
                }
                Err(_) => std::thread::sleep(poll),
            }
        }
    }
    last
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOW: Duration = Duration::ZERO;
    const POLL: Duration = Duration::from_millis(1);

    #[test]
    fn an_app_in_front_at_once_is_opened_once() {
        let mut opens = Vec::new();
        let got = bring_to_front(
            |t| {
                opens.push(t);
                Ok(())
            },
            || Ok(()),
            NOW,
            POLL,
        );
        assert_eq!(got, Opened::Front(1));
        assert_eq!(opens, [1]);
    }

    #[test]
    fn an_app_that_comes_late_is_waited_for() {
        let mut asked = 0;
        let got = bring_to_front(
            |_| Ok(()),
            || {
                asked += 1;
                if asked < 3 { Err(None) } else { Ok(()) }
            },
            Duration::from_secs(5),
            POLL,
        );
        assert_eq!(got, Opened::Front(1));
    }

    #[test]
    fn an_app_not_in_front_is_opened_once_more() {
        let mut opens = Vec::new();
        let front = std::cell::Cell::new(false);
        let got = bring_to_front(
            |t| {
                opens.push(t);
                front.set(t == 2);
                Ok(())
            },
            || {
                if front.get() {
                    Ok(())
                } else {
                    Err(Some("/Other.app".into()))
                }
            },
            NOW,
            POLL,
        );
        assert_eq!(got, Opened::Front(2));
        assert_eq!(opens, [1, 2]);
    }

    #[test]
    fn never_in_front_says_what_was_and_stops_at_two() {
        let mut opens = 0;
        let got = bring_to_front(
            |_| {
                opens += 1;
                Ok(())
            },
            || Err(Some("/Other.app".into())),
            NOW,
            POLL,
        );
        assert_eq!(got, Opened::NotFront(Some("/Other.app".into())));
        assert_eq!(opens, 2);
    }

    #[test]
    fn a_failed_open_is_tried_once_more() {
        let got = bring_to_front(
            |t| if t == 1 { Err("exit 1".into()) } else { Ok(()) },
            || Ok(()),
            NOW,
            POLL,
        );
        assert_eq!(got, Opened::Front(2));
        let got = bring_to_front(|t| Err(format!("exit {t}")), || Ok(()), NOW, POLL);
        assert_eq!(got, Opened::Failed("exit 2".into()));
    }
}
