//! Observed text on its way to a model (nu9ve-mcp-v1 §4): no control characters (C0 and C1),
//! no bidirectional or zero-width marks, and a bound on the length.

use serde_json::Value;

/// Characters kept in one cleaned string (§4).
pub const MAX_TEXT: usize = 300;

/// A character that never reaches a model: controls, zero-width and bidirectional marks, BOM.
pub fn hidden(c: char) -> bool {
    c.is_control()
        || matches!(c, '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}' | '\u{feff}')
}

/// `text` without hidden characters, at most `bound` characters.
pub fn clean_text(text: &str, bound: usize) -> String {
    text.chars().filter(|c| !hidden(*c)).take(bound).collect()
}

/// Strings lose hidden characters and keep at most `bound` characters; arrays and objects are
/// cleaned inside. Keys are left as they are.
pub fn clean_bounded(value: &Value, bound: usize) -> Value {
    match value {
        Value::String(s) => Value::String(clean_text(s, bound)),
        Value::Array(a) => Value::Array(a.iter().map(|v| clean_bounded(v, bound)).collect()),
        Value::Object(o) => Value::Object(
            o.iter()
                .map(|(k, v)| (k.clone(), clean_bounded(v, bound)))
                .collect(),
        ),
        other => other.clone(),
    }
}

/// [`clean_bounded`] with [`MAX_TEXT`].
pub fn clean(value: &Value) -> Value {
    clean_bounded(value, MAX_TEXT)
}

/// Clean, with `bound`, every value under a key ending in `_untrusted`, anywhere in a reply.
/// Everything else is left as it is.
pub fn clean_untrusted_bounded(value: &Value, bound: usize) -> Value {
    match value {
        Value::Array(a) => Value::Array(
            a.iter()
                .map(|v| clean_untrusted_bounded(v, bound))
                .collect(),
        ),
        Value::Object(o) => Value::Object(
            o.iter()
                .map(|(k, v)| {
                    let v = if k.ends_with("_untrusted") {
                        clean_bounded(v, bound)
                    } else {
                        clean_untrusted_bounded(v, bound)
                    };
                    (k.clone(), v)
                })
                .collect(),
        ),
        other => other.clone(),
    }
}

/// [`clean_untrusted_bounded`] with [`MAX_TEXT`].
pub fn clean_untrusted(value: &Value) -> Value {
    clean_untrusted_bounded(value, MAX_TEXT)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn removes_hidden_characters_and_bounds() {
        let long = format!("a\u{202e}b\n\u{0085}\u{200b}\u{feff}{}", "x".repeat(400));
        let cleaned = clean(&json!(long));
        assert!(cleaned.as_str().unwrap().starts_with("abx"));
        assert_eq!(cleaned.as_str().unwrap().chars().count(), MAX_TEXT);
    }

    #[test]
    fn only_untrusted_fields_are_touched() {
        let reply = json!({"name": "a\nb", "items": [{"page_text_untrusted": "c\u{200f}d"}],
            "list_untrusted": ["e\u{2066}f", {"deep": "g\u{7}h"}], "n": 3});
        assert_eq!(
            clean_untrusted(&reply),
            json!({"name": "a\nb", "items": [{"page_text_untrusted": "cd"}],
                "list_untrusted": ["ef", {"deep": "gh"}], "n": 3})
        );
    }

    #[test]
    fn the_bound_is_a_parameter() {
        let path = "p/".repeat(400);
        let value = json!({"path_untrusted": path});
        let kept = clean_untrusted_bounded(&value, 1024);
        assert_eq!(kept["path_untrusted"].as_str().unwrap().len(), 800);
        assert_eq!(clean_text("abcdef", 3), "abc");
    }
}
