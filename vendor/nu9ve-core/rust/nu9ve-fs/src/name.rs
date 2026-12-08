//! The suite's slug: the name a title gets as a folder, a file stem or a key.

use unicode_normalization::UnicodeNormalization;

/// Most characters `slug_checked` accepts, counted on the value as given (before NFC and trimming).
pub const SLUG_MAX_CHARS: usize = 160;

/// Why `slug_checked` rejected a value.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SlugError {
    /// More than `SLUG_MAX_CHARS` characters.
    TooLong,
    /// Nothing remains after cleaning.
    Empty,
}

impl SlugError {
    /// Stable code for logs and envelopes: `too_long` or `empty`.
    pub fn code(self) -> &'static str {
        match self {
            Self::TooLong => "too_long",
            Self::Empty => "empty",
        }
    }
}

impl std::fmt::Display for SlugError {
    fn fmt(&self, fmt: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::TooLong => write!(fmt, "slug source longer than {SLUG_MAX_CHARS} characters"),
            Self::Empty => write!(fmt, "slug is empty"),
        }
    }
}

impl std::error::Error for SlugError {}

/// NFC, trim whitespace, every run of characters that are not alphanumeric, `_` or `-` becomes one `-`,
/// then `-` and `_` are trimmed at both ends. Case and diacritics stay (`Ñandú` stays `Ñandú`); a name in NFD
/// (`N` + combining tilde, as HFS+ gives it) is composed first. May return an empty string.
pub fn slug(value: &str) -> String {
    let mut out = String::new();
    let mut gap = false;
    for c in value.nfc().collect::<String>().trim().chars() {
        if c.is_alphanumeric() || c == '_' || c == '-' {
            if gap {
                out.push('-');
                gap = false;
            }
            out.push(c);
        } else {
            gap = true;
        }
    }
    out.trim_matches(['-', '_']).to_owned()
}

/// `slug` for a value that must name something: at most `SLUG_MAX_CHARS` characters before cleaning, and
/// something must remain after it.
pub fn slug_checked(value: &str) -> Result<String, SlugError> {
    if value.chars().count() > SLUG_MAX_CHARS {
        return Err(SlugError::TooLong);
    }
    let cleaned = slug(value);
    if cleaned.is_empty() {
        return Err(SlugError::Empty);
    }
    Ok(cleaned)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleans_runs_and_ends() {
        for (input, expected) in [
            ("  Viaje a Sonora!  ", "Viaje-a-Sonora"),
            ("_a_", "a"),
            ("MEDIA9", "MEDIA9"),
            ("ñandú", "ñandú"),
            ("  mi_proyecto  ", "mi_proyecto"),
            ("Debloateando mi tele!", "Debloateando-mi-tele"),
            ("año—nuevo", "año-nuevo"),
            ("Boda Ana & Luis", "Boda-Ana-Luis"),
            ("Blanco y negro", "Blanco-y-negro"),
            ("Web 2048", "Web-2048"),
            ("ILCE-6400", "ILCE-6400"),
            ("../a/b:c", "a-b-c"),
            ("a - b", "a---b"),
            ("a-!b", "a--b"),
            ("a!-b", "a--b"),
            ("a_ _b", "a_-_b"),
            ("-_x_-", "x"),
            ("东京 2026", "东京-2026"),
            ("x²", "x²"),
            ("café ☕ bar", "café-bar"),
            ("tab\there\nline", "tab-here-line"),
        ] {
            assert_eq!(slug(input), expected, "{input:?}");
        }
    }

    #[test]
    fn composes_nfd_first() {
        assert_eq!(slug("N\u{303}andu\u{301}"), "Ñandú");
        assert_eq!(slug("e\u{301}"), "\u{e9}");
    }

    #[test]
    fn empty_is_empty_or_an_error() {
        for bad in ["", "-_-", "...", "  ", "!!", "..", "."] {
            assert_eq!(slug(bad), "", "{bad:?}");
            assert_eq!(slug_checked(bad), Err(SlugError::Empty), "{bad:?}");
        }
    }

    #[test]
    fn length_is_counted_before_cleaning() {
        assert_eq!(slug_checked(&"a".repeat(160)).unwrap().len(), 160);
        assert_eq!(slug_checked(&"a".repeat(161)), Err(SlugError::TooLong));
        assert_eq!(slug_checked(&" ".repeat(161)), Err(SlugError::TooLong));
        assert_eq!(slug_checked(&"ñ".repeat(160)).unwrap().chars().count(), 160);
        // 160 characters in NFD compose to 80; 161 are too many even though 81 would remain.
        assert!(slug_checked(&"n\u{303}".repeat(80)).is_ok());
        assert_eq!(
            slug_checked(&format!("{}a", "n\u{303}".repeat(80))),
            Err(SlugError::TooLong)
        );
        assert_eq!(SlugError::TooLong.code(), "too_long");
        assert_eq!(SlugError::Empty.code(), "empty");
    }
}
