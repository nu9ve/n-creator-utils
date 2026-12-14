//! Contract §8 and §12.3, from the app's side: whether the suite page of `controllers/suite.json` sends actions
//! to an app (`suite.app.action` with its name). Such an app connects to the agent even with its own map off or
//! without one: the agent opens it hidden and hands it the action after `welcome`, and an app that never says
//! `hello` would lose it. With no map for the device the agent gives it no page, so it paints nothing and only
//! receives those actions. The app reads it again when `controllers/` changes, by events.

use serde_json::Value;
use std::path::{Path, PathBuf};

/// `suite.json` is small; a larger one is not read.
pub const MAX_BYTES: u64 = 1 << 20;

/// `<controllers>/suite.json`, next to the folders of the maps (§6).
pub fn suite_file(controllers: &Path) -> PathBuf {
    controllers.join("suite.json")
}

/// Whether an enabled `suitePage` (on unless `"enabled": false`) has a `suite.app.action` for `app`.
pub fn sends_actions(app: &str, suite_json: &[u8]) -> bool {
    if suite_json.len() as u64 > MAX_BYTES {
        return false;
    }
    let Ok(root) = serde_json::from_slice::<Value>(suite_json) else {
        return false;
    };
    let Some(page) = root.get("suitePage").and_then(Value::as_object) else {
        return false;
    };
    if page.get("enabled").and_then(Value::as_bool) == Some(false) {
        return false;
    }
    page.get("devices")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .flat_map(|d| {
            d.get("mappings")
                .and_then(Value::as_array)
                .into_iter()
                .flatten()
        })
        .any(|m| {
            m.get("action").and_then(Value::as_str) == Some("suite.app.action")
                && m.pointer("/argument/app").and_then(Value::as_str) == Some(app)
        })
}

/// The file in `controllers`, or false when it is missing, unreadable or too large.
pub fn sends_actions_in(app: &str, controllers: &Path) -> bool {
    let path = suite_file(controllers);
    match std::fs::metadata(&path) {
        Ok(m) if m.is_file() && m.len() <= MAX_BYTES => {}
        _ => return false,
    }
    std::fs::read(path).is_ok_and(|bytes| sends_actions(app, &bytes))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn page(enabled: &str, app: &str) -> Vec<u8> {
        format!(
            r#"{{"schemaVersion":1,"suitePage":{{{enabled}"devices":[{{"match":"Launchpad Pro","mappings":[
            {{"control":"left-1","action":"suite.app.open","argument":{{"app":"other"}}}},
            {{"control":"pad-1-8","action":"suite.app.action","argument":{{"app":"{app}","action":"recording.toggle"}}}}]}}]}}}}"#
        )
        .into_bytes()
    }

    #[test]
    fn only_an_enabled_page_that_sends_this_app_an_action_links_it() {
        assert!(sends_actions(
            "recorder",
            &page(r#""enabled":true,"#, "recorder")
        ));
        assert!(sends_actions("recorder", &page("", "recorder")));
        assert!(!sends_actions(
            "recorder",
            &page(r#""enabled":false,"#, "recorder")
        ));
        assert!(!sends_actions("other", &page("", "recorder")));
        assert!(!sends_actions("recorder", b"{"));
        assert!(!sends_actions("recorder", br#"{"schemaVersion":1}"#));
    }

    #[test]
    fn the_file_is_read_next_to_the_maps() {
        let dir = std::env::temp_dir().join(format!("nu9ve-link-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        assert!(!sends_actions_in("recorder", &dir));
        std::fs::write(suite_file(&dir), page("", "recorder")).unwrap();
        assert!(sends_actions_in("recorder", &dir));
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
