//! Observed text on its way to a model (nu9ve-mcp-v1 §4): the cleaning of `nu9ve-mcp-server`,
//! which every app's own server shares.

pub use nu9ve_mcp_server::text::{MAX_TEXT, clean, clean_untrusted};

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn removes_hidden_characters_and_bounds() {
        let long = format!("a\u{202e}b\n{}", "x".repeat(400));
        let cleaned = clean(&json!(long));
        assert!(cleaned.as_str().unwrap().starts_with("abx"));
        assert_eq!(cleaned.as_str().unwrap().chars().count(), MAX_TEXT);
    }

    #[test]
    fn only_untrusted_fields_are_touched() {
        let reply = json!({"name": "a\nb", "items": [{"page_text_untrusted": "c\u{200f}d"}]});
        assert_eq!(
            clean_untrusted(&reply),
            json!({"name": "a\nb", "items": [{"page_text_untrusted": "cd"}]})
        );
    }
}
