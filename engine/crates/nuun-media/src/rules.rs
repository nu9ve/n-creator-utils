//! Validation rules from `media/common.py` that writes depend on.

use nu9ve_fs::SlugError;
use nu9ve_json::{Error, Result, require};

/// Python `slug(value)`, now the suite's `nu9ve_fs::slug_checked` (core `45a7345`, the same rule): at most 160
/// characters counted before cleaning, NFC first (an HFS+ name in NFD is `Ñandú`, not `N-andu`), runs of non-word
/// characters become `-`, `-`/`_` stripped at both ends, and something must remain. nüün's errors keep their code.
pub fn slug(value: &str) -> Result<String> {
    nu9ve_fs::slug_checked(value).map_err(|error| match error {
        SlugError::TooLong => Error::new("invalid_tag", "Invalid project/profile tag"),
        SlugError::Empty => Error::new("invalid_tag", "Project/profile cannot be empty"),
    })
}

/// Python `relative(value)`: a path below a root, with `/`, no `\`, `:`, NUL, absolute start or `.`/`..` parts.
/// A path read on this machine. On Unix `:` and `\\` are ordinary characters (Finder shows `:` as `/`), so a source
/// folder may hold them; `portable` gives the name written to a disk that cannot (2026-12-01, `SSD1/mix/lucho`).
pub fn relative_local(value: &str) -> Result<&str> {
    if !cfg!(unix) {
        return relative(value);
    }
    require(
        !value.is_empty() && !value.contains('\0'),
        "unsafe_path",
        format!("Invalid relative path: {value}"),
    )?;
    require(
        !value.starts_with('/')
            && value
                .split('/')
                .all(|p| !p.is_empty() && p != "." && p != ".."),
        "unsafe_path",
        format!("Path must remain within its root: {value}"),
    )?;
    Ok(value)
}

/// The name a local path gets on a portable disk: `:` and `\\` become `_`. The source keeps its name.
pub fn portable(path: &str) -> String {
    path.replace([':', '\\'], "_")
}

pub fn relative(value: &str) -> Result<&str> {
    require(
        !value.is_empty() && !value.contains('\\') && !value.contains(':') && !value.contains('\0'),
        "unsafe_path",
        format!("Invalid relative path: {value}"),
    )?;
    require(
        !value.starts_with('/')
            && value
                .split('/')
                .all(|p| !p.is_empty() && p != "." && p != ".."),
        "unsafe_path",
        format!("Path must remain within its root: {value}"),
    )?;
    Ok(value)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn slug_cleans_like_python() {
        assert_eq!(slug("  Viaje a Sonora!  ").unwrap(), "Viaje-a-Sonora");
        assert_eq!(slug("_a_").unwrap(), "a");
        assert_eq!(slug("MEDIA9").unwrap(), "MEDIA9");
        assert_eq!(slug("ñandú").unwrap(), "ñandú");
        for bad in ["", "-_-", "...", "  "] {
            assert_eq!(slug(bad).unwrap_err().code, "invalid_tag", "{bad:?}");
        }
        assert_eq!(slug("N\u{303}andu\u{301}").unwrap(), "Ñandú");
        assert_eq!(slug(&"a".repeat(160)).unwrap().len(), 160);
        assert!(slug(&"a".repeat(161)).is_err());
    }

    #[test]
    fn relative_paths_stay_inside_their_root() {
        assert!(relative("001_raw").is_ok() && relative("001_proyectos/canal-a_raw").is_ok());
        for bad in ["", "/abs", "a/../b", "a//b", "./a", "a\\b", "C:x", "a\0"] {
            assert_eq!(relative(bad).unwrap_err().code, "unsafe_path", "{bad:?}");
        }
    }
}
