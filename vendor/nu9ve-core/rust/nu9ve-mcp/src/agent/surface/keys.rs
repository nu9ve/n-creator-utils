//! nu9ve-surface-v1 §12.2: the keyboard shortcut of a `suite.app.open`, read into a macOS virtual key code
//! (an ANSI keyboard, as `kVK_ANSI_*`) and the flags of its modifiers (`kCGEventFlagMask*`). Pure: the agent
//! checks a shortcut when it reads the page, and sends it with `launch`.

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

#[cfg(test)]
mod tests {
    use super::*;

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
