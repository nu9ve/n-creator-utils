//! Which project a card's clip probably belongs to: the one of the Stalker session recorded at that hour (asked by
//! Stalker on 2026-10-25, done on 2026-12-26). Only a suggestion: the person picks it. The sessions come from the
//! catalog (backed up, or in a library this machine indexed) and, when the app knows them, from the paired Macs.

use crate::catalog::Catalog;
use nu9ve_json::Result;
use nu9ve_time::DateTime;
use serde_json::{Value, json};
use std::collections::BTreeMap;

/// A clip this far from a session still is of the same outing, even past midnight.
const NEAR_SECONDS: i64 = 6 * 3600;

struct Session {
    id: String,
    start: i64,
    end: i64,
    name: String,
    country: String,
}

/// Seconds since the epoch and the local day. A camera's time without an offset is this machine's, as in the plan.
fn moment(text: &str) -> Option<(i64, String)> {
    let local = DateTime::fromisoformat(&text.replace('Z', "+00:00"))?.astimezone();
    Some((local.timestamp()?, local.isoformat().get(..10)?.to_owned()))
}

fn session(id: &Value, start: &Value, seconds: &Value, project: &Value) -> Option<Session> {
    let name = project["name"].as_str()?.trim();
    if name.is_empty() {
        return None;
    }
    let (start, _) = moment(start.as_str()?)?;
    let seconds = seconds.as_f64().filter(|s| (0.0..=864_000.0).contains(s));
    Some(Session {
        id: id.as_str().unwrap_or_default().to_lowercase(),
        start,
        end: start + seconds.unwrap_or(0.0) as i64,
        name: name.to_owned(),
        country: project["country"].as_str().unwrap_or_default().to_owned(),
    })
}

/// Every session with a project, once each. What the person named here wins over the bundle's own hint, and a
/// library's entry over the backup's, which does not say how long it lasted.
fn sessions(catalog: &Catalog, others: &Value) -> Result<Vec<Session>> {
    let mut found: BTreeMap<String, Session> = BTreeMap::new();
    let mut add = |value: Option<Session>| {
        if let Some(s) = value {
            found.entry(s.id.clone()).or_insert(s);
        }
    };
    for index in catalog.json_rows(
        "SELECT value FROM metadata WHERE key LIKE 'capture-index:%'",
        [],
    )? {
        for entry in index.as_object().into_iter().flat_map(|o| o.values()) {
            let id = entry["session_id"].as_str().unwrap_or_default();
            let tag = catalog.get(&format!("capture-tag:{id}"))?;
            let project = tag
                .filter(|t| t["name"].as_str().is_some_and(|n| !n.trim().is_empty()))
                .unwrap_or_else(|| entry["project_hint"].clone());
            add(session(
                &entry["session_id"],
                &entry["created_at_local"],
                &entry["duration_seconds"],
                &project,
            ));
        }
    }
    for asset in catalog.json_rows(
        "SELECT payload FROM assets WHERE json_extract(payload,'$.kind')='stalker_session'",
        [],
    )? {
        let time = &asset["capture_time"];
        let start = if time["captured_at_absolute"].is_string() {
            &time["captured_at_absolute"]
        } else {
            &time["original"]
        };
        let project = json!({"name": asset["project"], "country": asset["country"]});
        add(session(&asset["session_id"], start, &Value::Null, &project));
    }
    for other in others.as_array().into_iter().flatten().take(500) {
        add(session(
            &other["session_id"],
            &other["created_at_local"],
            &other["duration_seconds"],
            other,
        ));
    }
    Ok(found.into_values().collect())
}

/// Answers for the clips of one source; the sessions are read once.
pub struct DayProjects(Vec<Session>);

impl DayProjects {
    /// `others`: `[{session_id, created_at_local, duration_seconds, name, country}]` of the paired Macs.
    pub fn load(catalog: &Catalog, others: &Value) -> Result<Self> {
        Ok(Self(sessions(catalog, others)?))
    }

    /// The nearest session of that day, or within six hours: `{name, country, session_id, during, minutes}`, with
    /// `minutes` from the session (0 while it recorded). Two projects just as near suggest nothing.
    pub fn suggest(&self, captured: &str) -> Option<Value> {
        let (at, day) = moment(captured)?;
        let near = |s: &Session| {
            let away = (s.start - at).max(at - s.end).max(0);
            let same_day = moment_day(s.start) == Some(day.clone());
            (same_day || away <= NEAR_SECONDS).then_some(away)
        };
        let mut found: Vec<(i64, &Session)> =
            self.0.iter().filter_map(|s| Some((near(s)?, s))).collect();
        found.sort_by_key(|(away, _)| *away);
        let (away, best) = *found.first()?;
        if found
            .iter()
            .any(|(other, s)| *other == away && s.name != best.name)
        {
            return None;
        }
        Some(json!({
            "name": best.name, "country": best.country, "session_id": best.id,
            "during": away == 0, "minutes": away / 60,
        }))
    }
}

fn moment_day(seconds: i64) -> Option<String> {
    DateTime::fromtimestamp(seconds as f64)
        .astimezone()
        .isoformat()
        .get(..10)
        .map(str::to_owned)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn of(list: Value) -> DayProjects {
        DayProjects::load(&Catalog::empty(), &list).unwrap()
    }

    fn at(id: &str, start: &str, seconds: u64, name: &str) -> Value {
        json!({"session_id": id, "created_at_local": start, "duration_seconds": seconds, "name": name, "country": "MX"})
    }

    #[test]
    fn a_clip_takes_the_project_of_the_nearest_session_of_its_day() {
        let day = of(json!([
            at("A", "2026-12-20T10:00", 3600, "taller"),
            at("b", "2026-12-20T18:00", 600, "concierto"),
            at("c", "2026-12-20T12:00", 60, " "),
        ]));
        let during = day.suggest("2026-12-20T10:30:00").unwrap();
        assert_eq!(
            during,
            json!({"name": "taller", "country": "MX", "session_id": "a", "during": true, "minutes": 0})
        );
        let after = day.suggest("2026-12-20T17:15:00").unwrap();
        assert_eq!(
            (&after["name"], &after["during"], &after["minutes"]),
            (&json!("concierto"), &json!(false), &json!(45))
        );
        // Past midnight, but the same outing; the next evening is not.
        assert_eq!(
            day.suggest("2026-12-21T00:10:00").unwrap()["name"],
            "concierto"
        );
        assert!(day.suggest("2026-12-21T19:00:00").is_none());
        assert!(day.suggest("not a date").is_none());
    }

    #[test]
    fn two_projects_just_as_near_suggest_nothing() {
        let day = of(json!([
            at("a", "2026-12-20T10:00", 3600, "uno"),
            at("b", "2026-12-20T10:00", 3600, "dos"),
        ]));
        assert!(day.suggest("2026-12-20T10:30:00").is_none());
        // The same project in two sessions is no doubt.
        let same = of(json!([
            at("a", "2026-12-20T10:00", 3600, "uno"),
            at("b", "2026-12-20T10:00", 3600, "uno"),
        ]));
        assert_eq!(same.suggest("2026-12-20T10:30:00").unwrap()["name"], "uno");
    }

    #[test]
    fn the_catalog_gives_the_sessions_and_the_name_given_here_wins() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().canonicalize().unwrap();
        let db = crate::catalog::WritableCatalog::open(&home).unwrap();
        db.set(
            "capture-index:/library",
            &json!({"/library/x.stalker": {
                "session_id": "s1", "created_at_local": "2026-12-20T10:00-07:00", "duration_seconds": 60.0,
                "project_hint": {"name": "del bundle"}}}),
        )
        .unwrap();
        db.set(
            "capture-tag:s1",
            &json!({"name": "el mío", "country": "JP"}),
        )
        .unwrap();
        drop(db);
        let sql = rusqlite::Connection::open(home.join("catalog.sqlite3")).unwrap();
        for (id, kind, project) in [
            ("a", "stalker_session", "respaldado"),
            ("b", "camera_bundle", "otro"),
        ] {
            let payload = json!({"id": id, "kind": kind, "project": project, "country": "MX", "session_id": id,
                "capture_time": {"captured_at_absolute": "2026-12-22T17:00:00Z"}});
            sql.execute(
                "INSERT INTO assets(id,job_id,payload) VALUES(?,?,?)",
                (id, "j", payload.to_string()),
            )
            .unwrap();
        }
        let day = DayProjects::load(&Catalog::open(&home).unwrap(), &Value::Null).unwrap();
        let named = day.suggest("2026-12-20T17:00:30Z").unwrap();
        assert_eq!(
            (&named["name"], &named["country"]),
            (&json!("el mío"), &json!("JP"))
        );
        assert_eq!(
            day.suggest("2026-12-22T18:00:00Z").unwrap()["name"],
            "respaldado"
        );
    }
}
