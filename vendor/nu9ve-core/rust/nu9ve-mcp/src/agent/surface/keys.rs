//! nu9ve-surface-v1 §12.2: the keyboard shortcut of a `suite.app.open`, read into a macOS virtual key code
//! (an ANSI keyboard, as `kVK_ANSI_*`) and the flags of its modifiers (`kCGEventFlagMask*`). Pure: the agent
//! checks a shortcut when it reads the page, and sends it with `launch`. On Windows, [`chord`] says which keys
//! press it there.

/// `kCGEventFlagMaskShift`, `…Control`, `…Alternate`, `…Command`.
pub const SHIFT: u64 = 0x0002_0000;
pub const CONTROL: u64 = 0x0004_0000;
pub const OPTION: u64 = 0x0008_0000;
pub const COMMAND: u64 = 0x0010_0000;

/// A shortcut: one key and its modifiers.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Keys {
    pub code: u16,
    pub flags: u64,
}

/// The virtual key code of a key's name, on an ANSI keyboard.
fn code(name: &str) -> Option<u16> {
    let code = match name {
        "a" => 0,
        "s" => 1,
        "d" => 2,
        "f" => 3,
        "h" => 4,
        "g" => 5,
        "z" => 6,
        "x" => 7,
        "c" => 8,
        "v" => 9,
        "b" => 11,
        "q" => 12,
        "w" => 13,
        "e" => 14,
        "r" => 15,
        "y" => 16,
        "t" => 17,
        "1" => 18,
        "2" => 19,
        "3" => 20,
        "4" => 21,
        "6" => 22,
        "5" => 23,
        "=" => 24,
        "9" => 25,
        "7" => 26,
        "-" => 27,
        "8" => 28,
        "0" => 29,
        "]" => 30,
        "o" => 31,
        "u" => 32,
        "[" => 33,
        "i" => 34,
        "p" => 35,
        "return" => 36,
        "l" => 37,
        "j" => 38,
        "'" => 39,
        "k" => 40,
        ";" => 41,
        "\\" => 42,
        "," => 43,
        "/" => 44,
        "n" => 45,
        "m" => 46,
        "." => 47,
        "tab" => 48,
        "space" => 49,
        "`" => 50,
        "delete" => 51,
        "escape" => 53,
        "f17" => 64,
        "f18" => 79,
        "f19" => 80,
        "f20" => 90,
        "f5" => 96,
        "f6" => 97,
        "f7" => 98,
        "f3" => 99,
        "f8" => 100,
        "f9" => 101,
        "f11" => 103,
        "f13" => 105,
        "f16" => 106,
        "f14" => 107,
        "f10" => 109,
        "f12" => 111,
        "f15" => 113,
        "f4" => 118,
        "f2" => 120,
        "f1" => 122,
        "left" => 123,
        "right" => 124,
        "down" => 125,
        "up" => 126,
        _ => return None,
    };
    Some(code)
}

fn modifier(name: &str) -> Option<u64> {
    match name {
        "cmd" | "command" => Some(COMMAND),
        "shift" => Some(SHIFT),
        "alt" | "opt" | "option" => Some(OPTION),
        "ctrl" | "control" => Some(CONTROL),
        _ => None,
    }
}

/// `cmd+shift+9`, `⌘⇧9` or a mix: modifiers and exactly one key, case ignored. `None` for anything else.
pub fn parse(text: &str) -> Option<Keys> {
    if text.is_empty() || text.len() > 64 {
        return None;
    }
    let mut flags = 0;
    let mut rest = String::new();
    for ch in text.chars() {
        let glyph = match ch {
            '⌘' => COMMAND,
            '⇧' => SHIFT,
            '⌥' => OPTION,
            '⌃' => CONTROL,
            _ => {
                rest.push(ch);
                continue;
            }
        };
        flags |= glyph;
        rest.push('+');
    }
    let tokens: Vec<String> = rest
        .split('+')
        .map(|t| t.trim().to_lowercase())
        .filter(|t| !t.is_empty())
        .collect();
    let (key, modifiers) = tokens.split_last()?;
    for m in modifiers {
        flags |= modifier(m)?;
    }
    Some(Keys {
        code: code(key)?,
        flags,
    })
}

/// A shortcut on Windows: virtual keys (`VK_*`).
#[cfg(any(windows, test))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Chord {
    pub ctrl: bool,
    pub shift: bool,
    pub alt: bool,
    pub key: u16,
}

#[cfg(any(windows, test))]
impl Chord {
    /// `VK_CONTROL`, `VK_SHIFT` and `VK_MENU`, those it holds.
    pub fn modifiers(self) -> Vec<u16> {
        [(self.ctrl, 0x11), (self.shift, 0x10), (self.alt, 0x12)]
            .into_iter()
            .filter_map(|(held, vk)| held.then_some(vk))
            .collect()
    }
}

/// The arrows: Windows tells them from those of the number pad.
#[cfg(any(windows, test))]
pub const EXTENDED: [u16; 4] = [0x25, 0x26, 0x27, 0x28];

/// The `VK_*` of a key of [`code`], on a US keyboard.
#[cfg(any(windows, test))]
fn virtual_key(code: u16) -> Option<u16> {
    const LETTERS: [u16; 26] = [
        0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16,
        6,
    ];
    const DIGITS: [u16; 10] = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25];
    const FUNCTION: [u16; 20] = [
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ];
    let place = |keys: &[u16], first: u16| {
        let i = keys.iter().position(|k| *k == code)?;
        Some(first + i as u16)
    };
    place(&LETTERS, 0x41)
        .or_else(|| place(&DIGITS, 0x30))
        .or_else(|| place(&FUNCTION, 0x70))
        .or(match code {
            24 => Some(0xbb),  // =
            27 => Some(0xbd),  // -
            30 => Some(0xdd),  // ]
            33 => Some(0xdb),  // [
            39 => Some(0xde),  // '
            41 => Some(0xba),  // ;
            42 => Some(0xdc),  // \
            43 => Some(0xbc),  // ,
            44 => Some(0xbf),  // /
            47 => Some(0xbe),  // .
            50 => Some(0xc0),  // `
            36 => Some(0x0d),  // return
            48 => Some(0x09),  // tab
            49 => Some(0x20),  // space
            51 => Some(0x08),  // delete, which is Backspace
            53 => Some(0x1b),  // escape
            123 => Some(0x25), // left
            126 => Some(0x26), // up
            124 => Some(0x27), // right
            125 => Some(0x28), // down
            _ => None,
        })
}

/// windows-app-v1 §4: what presses a shortcut on Windows. ⌘ and ⌃ are Ctrl and ⌥ is Alt, with the cases of its
/// table: ⌃⌘F is F11 and ⇧⌘Z is Ctrl+Y. `None` when it has no keys there: ⌘Q, or one with both ⌃ and ⌘.
#[cfg(any(windows, test))]
pub fn chord(keys: Keys) -> Option<Chord> {
    let plain = |ctrl, key| Chord {
        ctrl,
        shift: false,
        alt: false,
        key,
    };
    match (keys.code, keys.flags) {
        (3, f) if f == CONTROL | COMMAND => return Some(plain(false, 0x7a)),
        (6, f) if f == SHIFT | COMMAND => return Some(plain(true, 0x59)),
        (12, COMMAND) => return None,
        (_, f) if f & (CONTROL | COMMAND) == CONTROL | COMMAND => return None,
        _ => {}
    }
    Some(Chord {
        ctrl: keys.flags & (CONTROL | COMMAND) != 0,
        shift: keys.flags & SHIFT != 0,
        alt: keys.flags & OPTION != 0,
        key: virtual_key(keys.code)?,
    })
}

/// Whether this system can press what `text` says; a control whose shortcut it cannot stays dark (§12.2).
pub fn can_press(text: &str) -> bool {
    let Some(keys) = parse(text) else {
        return false;
    };
    #[cfg(windows)]
    let can = chord(keys).is_some();
    #[cfg(not(windows))]
    let can = {
        let _ = keys;
        true
    };
    can
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_shortcut_has_its_keys_on_windows() {
        let of = |text: &str| chord(parse(text).unwrap()).map(|c| (c.modifiers(), c.key));
        assert_eq!(of("cmd+shift+9"), Some((vec![0x11, 0x10], 0x39)));
        assert_eq!(of("ctrl+opt+space"), Some((vec![0x11, 0x12], 0x20)));
        assert_eq!(of("⌘,"), Some((vec![0x11], 0xbc)));
        assert_eq!(of("f12"), Some((vec![], 0x7b)));
        assert_eq!(of("alt+left"), Some((vec![0x12], 0x25)));
        // The cases of the table.
        assert_eq!(of("ctrl+cmd+f"), Some((vec![], 0x7a)));
        assert_eq!(of("cmd+shift+z"), Some((vec![0x11], 0x59)));
        assert_eq!(of("cmd+q"), None);
        assert_eq!(of("ctrl+cmd+k"), None);
    }

    #[test]
    fn every_key_has_one_on_windows() {
        for (i, letter) in ('a'..='z').enumerate() {
            let key = chord(parse(&letter.to_string()).unwrap()).unwrap().key;
            assert_eq!(key, 0x41 + i as u16, "{letter}");
        }
        for digit in 0..10_u16 {
            assert_eq!(
                chord(parse(&digit.to_string()).unwrap()).unwrap().key,
                0x30 + digit
            );
        }
        for f in 1..=20_u16 {
            assert_eq!(
                chord(parse(&format!("f{f}")).unwrap()).unwrap().key,
                0x6f + f
            );
        }
        let mut seen = std::collections::BTreeSet::new();
        for name in [
            "=", "-", "]", "[", "'", ";", "\\", ",", "/", ".", "`", "return", "tab", "space",
            "delete", "escape", "left", "right", "down", "up",
        ] {
            assert!(
                seen.insert(chord(parse(name).unwrap()).unwrap().key),
                "{name}"
            );
        }
    }

    #[test]
    fn words_glyphs_and_mixes() {
        let nine = Keys {
            code: 25,
            flags: COMMAND | SHIFT,
        };
        assert_eq!(parse("cmd+shift+9"), Some(nine));
        assert_eq!(parse("⌘⇧9"), Some(nine));
        assert_eq!(parse("Shift + Command + 9"), Some(nine));
        assert_eq!(parse("⌘+shift+9"), Some(nine));
        assert_eq!(
            parse("ctrl+opt+space"),
            Some(Keys {
                code: 49,
                flags: CONTROL | OPTION
            })
        );
        assert_eq!(
            parse("f12"),
            Some(Keys {
                code: 111,
                flags: 0
            })
        );
        assert_eq!(
            parse("⌘,"),
            Some(Keys {
                code: 43,
                flags: COMMAND
            })
        );
    }

    #[test]
    fn anything_else_is_refused() {
        for bad in [
            "",
            "cmd",
            "cmd+",
            "cmd+shift",
            "hyper+k",
            "cmd+kk",
            "cmd+é",
            "9+cmd",
            "⌘",
        ] {
            assert_eq!(parse(bad), None, "{bad}");
        }
    }
}
