//! Project quick picks: the names offered wherever a project is typed (Ingreso, the Stalker tray, Discos, and other
//! apps through `serve`). One ranking for every field, so Swift, Windows and Stalker suggest the same.
//!
//! - `pin_project {key, pinned}` (catalog write): a project the person keeps open for a long time stays first, however
//!   long ago it was last touched. Declared by the person, never inferred; a finished project is never offered first.
//! - `project_picks {query?, prefer?, profile?, limit?}` (read): pinned first, then the names the caller is working
//!   with (`prefer`), then recent ones; while typing, matches by title and alias, finished projects last.
//!
//! Light by design: a handful of catalog queries, no volume reads, so it can answer every keystroke.

use crate::catalog::{Catalog, WritableCatalog};
use nu9ve_json::{Error, Result, require};
use rusqlite::OptionalExtension;
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::path::Path;

const DEFAULT_LIMIT: usize = 12;
const MAX_LIMIT: usize = 50;
const MAX_QUERY: usize = 200;
const MAX_PREFER: usize = 50;
/// A project with this many backups spread over this many days is worth pinning (offered, never applied).
const LONG_LIVED_JOBS: usize = 3;
const LONG_LIVED_DAYS: i64 = 21;

fn sql(error: rusqlite::Error) -> Error {
    Error::new("catalog_unavailable", error.to_string())
}

/// The catalog key of a project's pin. `key` is the project index key: the project id, or `draft:<title>`.
pub fn pin_key(key: &str) -> String {
    format!("project-pin:{key}")
}

fn valid_key(key: &str) -> bool {
    !key.is_empty()
        && key.len() <= 256
        && !key.chars().any(char::is_control)
        && key
            .strip_prefix("draft:")
            .is_none_or(|title| !title.trim().is_empty())
}

/// The `pin_project` method: `{key, pinned}`. Pinning an unknown project id is refused; a draft (a name typed but
/// not backed up yet) can be pinned. Unpinning anything is accepted, so a stale pin can always be removed.
pub fn pin_project(home: &Path, params: &Value) -> Result<Value> {
    let key = params["key"].as_str().unwrap_or_default();
    require(valid_key(key), "invalid_request", "Project key required")?;
    let pinned = params["pinned"]
        .as_bool()
        .ok_or_else(|| Error::new("invalid_request", "pinned must be true or false"))?;
    let catalog = WritableCatalog::open(home)?;
    if pinned {
        if !key.starts_with("draft:") {
            let found: Option<i64> = catalog
                .db()
                .query_row("SELECT 1 FROM projects WHERE id=?", [key], |r| r.get(0))
                .optional()
                .map_err(sql)?;
            require(found.is_some(), "unknown_project", "Project not found")?;
        }
        catalog.set(&pin_key(key), &json!(nu9ve_time::now_utc()))?;
    } else {
        catalog
            .db()
            .execute("DELETE FROM metadata WHERE key=?", [pin_key(key)])
            .map_err(sql)?;
    }
    Ok(json!({"key": key, "pinned": pinned}))
}

/// A draft renamed to another title keeps its pin.
pub(crate) fn move_pin(catalog: &WritableCatalog, from: &str, to: &str) -> Result<()> {
    if from == to {
        return Ok(());
    }
    if let Some(value) = catalog.get(&pin_key(from))? {
        catalog.set(&pin_key(to), &value)?;
        catalog
            .db()
            .execute("DELETE FROM metadata WHERE key=?", [pin_key(from)])
            .map_err(sql)?;
    }
    Ok(())
}

/// Lowercase, without accents, and every run of separators (space, `-`, `_`, `.`, `/`) as one `-`: «Soundshop
/// Tests», `soundshop_tests` and `soundshop-tests` are the same name to type.
pub fn fold(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut separator = false;
    for c in text.chars().flat_map(char::to_lowercase) {
        let c = match c {
            'á' | 'à' | 'ä' | 'â' | 'ã' | 'å' => 'a',
            'é' | 'è' | 'ë' | 'ê' => 'e',
            'í' | 'ì' | 'ï' | 'î' => 'i',
            'ó' | 'ò' | 'ö' | 'ô' | 'õ' => 'o',
            'ú' | 'ù' | 'ü' | 'û' => 'u',
            'ñ' => 'n',
            'ç' => 'c',
            c => c,
        };
        if c.is_whitespace() || matches!(c, '-' | '_' | '.' | '/') {
            separator = !out.is_empty();
        } else {
            if separator {
                out.push('-');
                separator = false;
            }
            out.push(c);
        }
    }
    out
}

/// How well a typed name matches one title, best first. `None`: no match.
fn match_rank(name: &str, query: &str) -> Option<u8> {
    if name == query {
        return Some(0);
    }
    if name.starts_with(query) {
        return Some(1);
    }
    if name
        .match_indices('-')
        .any(|(i, _)| name[i + 1..].starts_with(query))
    {
        return Some(2);
    }
    if name.contains(query) {
        return Some(3);
    }
    // Letters in order («sst» → soundshop-tests), only once there is enough to mean something.
    let letters: Vec<char> = query.chars().filter(|c| *c != '-').collect();
    if letters.len() >= 3 {
        let mut wanted = letters.iter().peekable();
        for c in name.chars() {
            if wanted.peek() == Some(&&c) {
                wanted.next();
            }
        }
        if wanted.peek().is_none() {
            return Some(4);
        }
    }
    None
}

/// (group, match rank, context order, another profile, the pick, its match): see `picks`.
type Ranked<'a> = (u8, u8, usize, bool, &'a Pick, Option<(u8, bool)>);

const MATCH_NAMES: [&str; 5] = ["exact", "prefix", "word", "contains", "letters"];

#[derive(Default)]
struct Pick {
    key: String,
    project_id: String,
    project: String,
    profile: String,
    aliases: BTreeSet<String>,
    state: String,
    pinned: bool,
    touched: String,
    last_job: String,
    first_job: String,
    jobs: usize,
    editable: usize,
    deliveries: usize,
    known: bool,
}

impl Pick {
    fn updated_at(&self) -> &str {
        self.touched.as_str().max(self.last_job.as_str())
    }

    fn long_lived(&self) -> bool {
        let days = |a: &str, b: &str| -> Option<i64> {
            // The catalog writes `…Z` (`now_utc`); `fromisoformat` wants the offset spelled out.
            let seconds = |t: &str| {
                let spelled = t.strip_suffix('Z').map(|t| format!("{t}+00:00"));
                nu9ve_time::DateTime::fromisoformat(spelled.as_deref().unwrap_or(t))?.timestamp()
            };
            Some((seconds(b)? - seconds(a)?) / 86_400)
        };
        self.jobs >= LONG_LIVED_JOBS
            && days(&self.first_job, &self.last_job).is_some_and(|d| d >= LONG_LIVED_DAYS)
    }

    /// Best match over the title and its aliases: (rank, matched an alias).
    fn matched(&self, query: &str) -> Option<(u8, bool)> {
        let title = match_rank(&fold(&self.project), query).map(|r| (r, false));
        let alias = self
            .aliases
            .iter()
            .filter_map(|a| match_rank(&fold(a), query))
            .min()
            .map(|r| (r, true));
        match (title, alias) {
            (Some(t), Some(a)) => Some(if a.0 < t.0 { a } else { t }),
            (t, a) => t.or(a),
        }
    }
}

fn text_param<'a>(params: &'a Value, name: &str) -> Result<&'a str> {
    match params.get(name) {
        None | Some(Value::Null) => Ok(""),
        Some(Value::String(s)) => Ok(s),
        Some(_) => Err(Error::new(
            "invalid_request",
            format!("{name} must be text"),
        )),
    }
}

/// Rows of `metadata` whose key starts with `prefix`, through the primary key index.
fn metadata_with(db: &rusqlite::Connection, prefix: &str) -> Result<Vec<(String, String)>> {
    let mut end = prefix.to_owned();
    end.pop();
    end.push(char::from(prefix.as_bytes()[prefix.len() - 1] + 1));
    let mut statement = db
        .prepare("SELECT key,value FROM metadata WHERE key>=? AND key<?")
        .map_err(sql)?;
    let rows = statement
        .query_map([prefix, end.as_str()], |r| Ok((r.get(0)?, r.get(1)?)))
        .map_err(sql)?;
    let rows: Vec<(String, String)> = rows.collect::<rusqlite::Result<_>>().map_err(sql)?;
    Ok(rows
        .into_iter()
        .map(|(k, v)| (k[prefix.len()..].to_owned(), v))
        .collect())
}

fn json_text(raw: &str) -> String {
    serde_json::from_str::<Value>(raw)
        .ok()
        .and_then(|v| v.as_str().map(str::to_owned))
        .unwrap_or_default()
}

/// Every project the catalog knows, with what the ranking needs. Projects whose only media are finals (`delivery`)
/// are left out, as in the quick picks before: nobody types a finals-only project into an ingest.
fn known(db: &rusqlite::Connection) -> Result<BTreeMap<String, Pick>> {
    let mut picks: BTreeMap<String, Pick> = BTreeMap::new();
    {
        let mut statement = db
            .prepare("SELECT id,title,profile FROM projects")
            .map_err(sql)?;
        let rows = statement
            .query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                ))
            })
            .map_err(sql)?;
        for row in rows {
            let (id, title, profile) = row.map_err(sql)?;
            picks.insert(
                id.clone(),
                Pick {
                    key: id.clone(),
                    project_id: id,
                    project: title,
                    profile,
                    state: "active".into(),
                    known: true,
                    ..Default::default()
                },
            );
        }
    }
    {
        let mut statement = db
            .prepare("SELECT alias,project_id FROM project_aliases")
            .map_err(sql)?;
        let rows = statement
            .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
            .map_err(sql)?;
        for row in rows {
            let (alias, id) = row.map_err(sql)?;
            if let Some(pick) = picks.get_mut(&id)
                && alias != pick.project
            {
                pick.aliases.insert(alias);
            }
        }
    }
    {
        // One pass over the project's assets: its backups (jobs), first and last, and what kind of media it holds.
        let mut statement = db
            .prepare(
                "SELECT ap.project_id, COUNT(DISTINCT a.job_id), MIN(j.created_at), MAX(j.updated_at), \
                 SUM(CASE WHEN json_extract(a.payload,'$.kind')='delivery' THEN 1 ELSE 0 END), COUNT(*) \
                 FROM asset_projects ap JOIN assets a ON a.id=ap.asset_id \
                 LEFT JOIN jobs j ON j.id=a.job_id GROUP BY ap.project_id",
            )
            .map_err(sql)?;
        let rows = statement
            .query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, i64>(1)?,
                    r.get::<_, Option<String>>(2)?,
                    r.get::<_, Option<String>>(3)?,
                    r.get::<_, i64>(4)?,
                    r.get::<_, i64>(5)?,
                ))
            })
            .map_err(sql)?;
        for row in rows {
            let (id, jobs, first, last, deliveries, assets) = row.map_err(sql)?;
            if let Some(pick) = picks.get_mut(&id) {
                pick.jobs = usize::try_from(jobs).unwrap_or(0);
                pick.first_job = first.unwrap_or_default();
                pick.last_job = last.unwrap_or_default();
                pick.deliveries = usize::try_from(deliveries).unwrap_or(0);
                pick.editable = usize::try_from(assets - deliveries).unwrap_or(0);
            }
        }
    }
    picks.retain(|_, p| !(p.deliveries > 0 && p.editable == 0));
    for (id, raw) in metadata_with(db, "project-state:")? {
        if let Some(pick) = picks.get_mut(&id)
            && let Some(state) = serde_json::from_str::<Value>(&raw)
                .ok()
                .and_then(|v| v["state"].as_str().map(str::to_owned))
        {
            pick.state = state;
        }
    }
    Ok(picks)
}

/// The project a typed title already names: by alias, as the catalog resolves it (`settings::key_for`).
fn resolve(aliases: &HashMap<String, String>, title: &str) -> String {
    aliases
        .get(title)
        .cloned()
        .unwrap_or_else(|| format!("draft:{title}"))
}

/// The `project_picks` method.
pub fn picks(catalog: &Catalog, params: &Value) -> Result<Value> {
    let query = text_param(params, "query")?;
    require(
        query.chars().count() <= MAX_QUERY,
        "invalid_request",
        "query is too long",
    )?;
    let folded = fold(query);
    let profile = text_param(params, "profile")?;
    let limit = match params.get("limit") {
        None | Some(Value::Null) => DEFAULT_LIMIT,
        Some(v) => v
            .as_u64()
            .filter(|n| (1..=MAX_LIMIT as u64).contains(n))
            .map(|n| n as usize)
            .ok_or_else(|| {
                Error::new(
                    "invalid_request",
                    format!("limit must be between 1 and {MAX_LIMIT}"),
                )
            })?,
    };
    let prefer: Vec<String> = match params.get("prefer") {
        None | Some(Value::Null) => Vec::new(),
        Some(Value::Array(items)) => items
            .iter()
            .map(|i| {
                i.as_str()
                    .map(|s| s.trim().to_owned())
                    .ok_or_else(|| Error::new("invalid_request", "prefer must list names"))
            })
            .collect::<Result<Vec<_>>>()?
            .into_iter()
            .filter(|s| !s.is_empty())
            .take(MAX_PREFER)
            .collect(),
        Some(_) => return Err(Error::new("invalid_request", "prefer must list names")),
    };
    let Some(db) = catalog.db() else {
        return Ok(json!({"query": query, "projects": [], "exact": false, "total": 0}));
    };
    let mut picks = known(db)?;
    let mut aliases: HashMap<String, String> = HashMap::new();
    for (id, pick) in &picks {
        for alias in pick.aliases.iter().chain(std::iter::once(&pick.project)) {
            aliases.entry(alias.clone()).or_insert_with(|| id.clone());
        }
    }
    // Names typed but not backed up yet: Stalker sessions tagged with a project, touched or pinned drafts, and the
    // names the caller is working with.
    let draft = |picks: &mut BTreeMap<String, Pick>, title: &str| -> Option<String> {
        let title = title.trim();
        if title.is_empty() {
            return None;
        }
        let key = resolve(&aliases, title);
        if !key.starts_with("draft:") {
            return picks.contains_key(&key).then_some(key);
        }
        picks.entry(key.clone()).or_insert_with(|| Pick {
            key: key.clone(),
            project: title.to_owned(),
            state: "active".into(),
            ..Default::default()
        });
        Some(key)
    };
    for (_, raw) in metadata_with(db, "capture-tag:")? {
        if let Some(name) = serde_json::from_str::<Value>(&raw)
            .ok()
            .and_then(|v| v["name"].as_str().map(str::to_owned))
        {
            draft(&mut picks, &name);
        }
    }
    let touches = metadata_with(db, "project-touch:")?;
    let pins = metadata_with(db, "project-pin:")?;
    for (key, _) in touches.iter().chain(&pins) {
        if let Some(title) = key.strip_prefix("draft:") {
            draft(&mut picks, title);
        }
    }
    for (key, raw) in &touches {
        if let Some(pick) = picks.get_mut(key) {
            pick.touched = json_text(raw);
        }
    }
    for (key, _) in &pins {
        if let Some(pick) = picks.get_mut(key) {
            pick.pinned = true;
        }
    }
    let mut preferred: Vec<String> = Vec::new();
    for name in &prefer {
        if let Some(key) = draft(&mut picks, name)
            && !preferred.contains(&key)
        {
            preferred.push(key);
        }
    }

    // (group, match, context order, recency): smaller first. Groups: 0 pinned, 1 preferred, 2 the rest, 3 finished.
    let mut ranked: Vec<Ranked> = Vec::new();
    for pick in picks.values() {
        let finished = pick.state == "finished";
        let matched = if folded.is_empty() {
            None
        } else {
            match pick.matched(&folded) {
                Some(m) => Some(m),
                None => continue,
            }
        };
        if finished && folded.is_empty() {
            continue;
        }
        let context = preferred.iter().position(|k| *k == pick.key);
        let group = if finished {
            3
        } else if pick.pinned {
            0
        } else if context.is_some() {
            1
        } else {
            2
        };
        let other_profile =
            !profile.is_empty() && !pick.profile.is_empty() && pick.profile != profile;
        ranked.push((
            group,
            matched.map_or(0, |m| m.0),
            context.unwrap_or(usize::MAX),
            other_profile,
            pick,
            matched,
        ));
    }
    // Typing: the quality of the match comes first (an exact name beats a pinned near-miss), then the groups.
    ranked.sort_by(|a, b| {
        let by_match = if folded.is_empty() {
            std::cmp::Ordering::Equal
        } else {
            a.1.cmp(&b.1)
        };
        (a.0 == 3)
            .cmp(&(b.0 == 3))
            .then(by_match)
            .then(a.0.cmp(&b.0))
            .then(a.2.cmp(&b.2))
            .then(a.3.cmp(&b.3))
            .then_with(|| b.4.updated_at().cmp(a.4.updated_at()))
            .then_with(|| a.4.project.cmp(&b.4.project))
    });
    let total = ranked.len();
    // Whether the typed name is already an open project (by title or alias): then there is nothing to create.
    let exact = ranked
        .iter()
        .any(|r| r.0 != 3 && r.5.is_some_and(|m| m.0 == 0));
    let projects: Vec<Value> = ranked
        .into_iter()
        .take(limit)
        .map(|(group, _, _, _, pick, matched)| {
            let reason = match group {
                0 => "pinned",
                1 => "context",
                3 => "finished",
                _ if matched.is_some() => "match",
                _ => "recent",
            };
            json!({
                "key": pick.key,
                "project_id": pick.project_id,
                "project": pick.project,
                "profile": pick.profile,
                "aliases": pick.aliases,
                "state": pick.state,
                "pinned": pick.pinned,
                "draft": !pick.known,
                "jobs": pick.jobs,
                "updated_at": pick.updated_at(),
                "suggest_pin": pick.known && !pick.pinned && pick.state != "finished" && pick.long_lived(),
                "reason": reason,
                "match": matched.map(|m| MATCH_NAMES[usize::from(m.0)]),
                "matched_alias": matched.is_some_and(|m| m.1),
            })
        })
        .collect();
    Ok(json!({"query": query, "projects": projects, "exact": exact, "total": total}))
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Library {
        _temp: tempfile::TempDir,
        home: std::path::PathBuf,
    }

    impl Library {
        fn new() -> Self {
            let temp = tempfile::tempdir().unwrap();
            let home = temp.path().to_path_buf();
            WritableCatalog::open(&home).unwrap();
            Library { _temp: temp, home }
        }
        fn db(&self) -> rusqlite::Connection {
            rusqlite::Connection::open(self.home.join("catalog.sqlite3")).unwrap()
        }
        fn project(&self, id: &str, title: &str, profile: &str) {
            self.db()
                .execute("INSERT INTO projects VALUES(?,?,?)", [id, profile, title])
                .unwrap();
            self.db()
                .execute(
                    "INSERT INTO project_aliases VALUES(?,?,?)",
                    [profile, title, id],
                )
                .unwrap();
        }
        fn alias(&self, id: &str, alias: &str) {
            self.db()
                .execute(
                    "INSERT INTO project_aliases VALUES('canal-a',?,?)",
                    [alias, id],
                )
                .unwrap();
        }
        /// One backup of `kind` media for the project, created and updated at `at`.
        fn backup(&self, id: &str, job: &str, kind: &str, at: &str) {
            let db = self.db();
            db.execute(
                "INSERT OR IGNORE INTO jobs(id,digest,plan,state,created_at,updated_at) VALUES(?,'d','{}','completed',?,?)",
                [job, at, at],
            )
            .unwrap();
            let asset = format!("{job}-{id}-{kind}");
            db.execute(
                "INSERT INTO assets VALUES(?,?,?)",
                [&asset, job, &json!({"kind": kind}).to_string()],
            )
            .unwrap();
            db.execute("INSERT INTO asset_projects VALUES(?,?)", [&asset, id])
                .unwrap();
        }
        fn set(&self, key: &str, value: Value) {
            WritableCatalog::open(&self.home)
                .unwrap()
                .set(key, &value)
                .unwrap();
        }
        fn picks(&self, params: Value) -> Value {
            picks(&Catalog::open(&self.home).unwrap(), &params).unwrap()
        }
        fn titles(&self, params: Value) -> Vec<String> {
            self.picks(params)["projects"]
                .as_array()
                .unwrap()
                .iter()
                .map(|p| p["project"].as_str().unwrap().to_owned())
                .collect()
        }
    }

    fn sample() -> Library {
        let l = Library::new();
        l.project("p1", "soundshop-tests", "sonido");
        l.project("p2", "mercado-norte", "canal-a");
        l.project("p3", "taller-luz", "canal-a");
        l.project("p4", "terra", "canal-a");
        l.project("p5", "finales", "canal-a");
        l.backup("p1", "j1", "audio", "2026-09-01T10:00:00Z");
        l.backup("p1", "j2", "audio", "2026-10-01T10:00:00Z");
        l.backup("p1", "j3", "audio", "2026-10-20T10:00:00Z");
        l.backup("p2", "j4", "camera_clip", "2026-12-05T10:00:00Z");
        l.backup("p3", "j5", "camera_clip", "2026-12-01T10:00:00Z");
        l.backup("p4", "j6", "camera_clip", "2026-12-06T10:00:00Z");
        l.backup("p5", "j7", "delivery", "2026-12-07T10:00:00Z");
        l.set(
            "project-state:p4",
            json!({"state": "finished", "updated_at": "x"}),
        );
        l
    }

    #[test]
    fn empty_query_offers_open_projects_newest_first_without_finished_or_finals_only() {
        let l = sample();
        assert_eq!(
            l.titles(json!({})),
            ["mercado-norte", "taller-luz", "soundshop-tests"]
        );
        let first = &l.picks(json!({}))["projects"][0];
        assert_eq!(first["reason"], "recent");
        assert_eq!(first["match"], Value::Null);
    }

    #[test]
    fn a_pinned_project_comes_first_however_old_and_unpinning_restores_the_order() {
        let l = sample();
        pin_project(&l.home, &json!({"key": "p1", "pinned": true})).unwrap();
        let found = l.picks(json!({"limit": 1}));
        assert_eq!(found["projects"][0]["project"], "soundshop-tests");
        assert_eq!(found["projects"][0]["pinned"], true);
        assert_eq!(found["projects"][0]["reason"], "pinned");
        assert_eq!(found["total"], 3);
        pin_project(&l.home, &json!({"key": "p1", "pinned": false})).unwrap();
        assert_eq!(l.titles(json!({}))[0], "mercado-norte");
        // Unpinning twice, or something never pinned, is not an error.
        pin_project(&l.home, &json!({"key": "p1", "pinned": false})).unwrap();
    }

    #[test]
    fn pinning_refuses_unknown_projects_and_bad_requests_but_accepts_drafts() {
        let l = sample();
        let code = |p: Value| pin_project(&l.home, &p).unwrap_err().code;
        assert_eq!(
            code(json!({"key": "nope", "pinned": true})),
            "unknown_project"
        );
        assert_eq!(code(json!({"key": "", "pinned": true})), "invalid_request");
        assert_eq!(
            code(json!({"key": "draft: ", "pinned": true})),
            "invalid_request"
        );
        assert_eq!(code(json!({"key": "p1"})), "invalid_request");
        assert_eq!(
            code(json!({"key": "p1", "pinned": "yes"})),
            "invalid_request"
        );
        pin_project(&l.home, &json!({"key": "draft:ideas-2027", "pinned": true})).unwrap();
        let first = &l.picks(json!({}))["projects"][0];
        assert_eq!(
            (&first["project"], &first["draft"], &first["key"]),
            (
                &json!("ideas-2027"),
                &json!(true),
                &json!("draft:ideas-2027")
            )
        );
    }

    #[test]
    fn a_pinned_finished_project_is_not_offered_first() {
        let l = sample();
        pin_project(&l.home, &json!({"key": "p4", "pinned": true})).unwrap();
        assert!(!l.titles(json!({})).contains(&"terra".to_owned()));
        // Typed, it is found, after every open match (taller-luz has t·e·r in order) and marked finished.
        let typed = l.picks(json!({"query": "ter"}));
        let last = typed["projects"]
            .as_array()
            .unwrap()
            .last()
            .unwrap()
            .clone();
        assert_eq!(
            (&last["project"], &last["reason"], &last["pinned"]),
            (&json!("terra"), &json!("finished"), &json!(true))
        );
        assert_eq!(typed["projects"][0]["project"], "taller-luz");
    }

    #[test]
    fn typing_matches_titles_and_aliases_ignoring_case_accents_and_separators() {
        let l = sample();
        l.alias("p3", "Taller de Luz Ñandú");
        assert_eq!(l.titles(json!({"query": "SOUND"})), ["soundshop-tests"]);
        assert_eq!(
            l.titles(json!({"query": "soundshop tests"})),
            ["soundshop-tests"]
        );
        assert_eq!(
            l.titles(json!({"query": "soundshop_tests"})),
            ["soundshop-tests"]
        );
        // A word inside the name, and letters in order.
        assert_eq!(l.titles(json!({"query": "tests"})), ["soundshop-tests"]);
        assert_eq!(l.titles(json!({"query": "sst"}))[0], "soundshop-tests");
        let by_alias = l.picks(json!({"query": "nandu"}));
        assert_eq!(by_alias["projects"][0]["project"], "taller-luz");
        assert_eq!(by_alias["projects"][0]["matched_alias"], true);
        assert!(l.titles(json!({"query": "zzz"})).is_empty());
    }

    #[test]
    fn the_best_match_wins_then_pinned_then_recent_and_finished_go_last() {
        let l = sample();
        l.project("p6", "terraza", "canal-a");
        l.project("p7", "luz-de-terra", "canal-a");
        l.backup("p6", "j8", "camera_clip", "2026-11-01T10:00:00Z");
        l.backup("p7", "j9", "camera_clip", "2026-12-07T10:00:00Z");
        pin_project(&l.home, &json!({"key": "p7", "pinned": true})).unwrap();
        // «terra» is finished: it matches exactly but goes last. A prefix beats a word inside, even a pinned one.
        assert_eq!(
            l.titles(json!({"query": "terra"})),
            ["terraza", "luz-de-terra", "terra"]
        );
        let found = l.picks(json!({"query": "terra"}));
        assert_eq!(
            found["exact"], false,
            "a finished project does not count as already there"
        );
        assert_eq!(l.picks(json!({"query": "terraza"}))["exact"], true);
    }

    #[test]
    fn preferred_names_follow_the_pinned_ones_and_unknown_ones_are_drafts() {
        let l = sample();
        pin_project(&l.home, &json!({"key": "p1", "pinned": true})).unwrap();
        let found = l.picks(json!({"prefer": ["nuevo-viaje", "taller-luz", "", "taller-luz"]}));
        let titles: Vec<&str> = found["projects"]
            .as_array()
            .unwrap()
            .iter()
            .map(|p| p["project"].as_str().unwrap())
            .collect();
        assert_eq!(
            titles,
            [
                "soundshop-tests",
                "nuevo-viaje",
                "taller-luz",
                "mercado-norte"
            ]
        );
        assert_eq!(found["projects"][1]["reason"], "context");
        assert_eq!(found["projects"][1]["draft"], true);
        // A preferred alias resolves to its project, never a duplicate draft.
        l.alias("p2", "mercado");
        let titles = l.titles(json!({"prefer": ["mercado"]}));
        assert_eq!(
            titles.iter().filter(|t| t.starts_with("mercado")).count(),
            1
        );
    }

    #[test]
    fn tagged_stalker_sessions_and_touched_drafts_are_offered() {
        let l = sample();
        l.set(
            "capture-tag:s1",
            json!({"name": "podcast-07", "country": "mx"}),
        );
        l.set(
            "capture-tag:s2",
            json!({"name": "mercado-norte", "country": "mx"}),
        );
        l.set(
            "project-touch:draft:podcast-07",
            json!("2026-12-07T12:00:00Z"),
        );
        let titles = l.titles(json!({}));
        assert_eq!(titles[0], "podcast-07");
        assert_eq!(titles.iter().filter(|t| *t == "mercado-norte").count(), 1);
    }

    #[test]
    fn a_long_lived_project_is_suggested_for_pinning_only_while_unpinned() {
        let l = sample();
        let found = l.picks(json!({"query": "soundshop"}));
        assert_eq!(found["projects"][0]["suggest_pin"], true);
        assert_eq!(found["projects"][0]["jobs"], 3);
        assert_eq!(
            l.picks(json!({"query": "mercado"}))["projects"][0]["suggest_pin"],
            false
        );
        pin_project(&l.home, &json!({"key": "p1", "pinned": true})).unwrap();
        assert_eq!(
            l.picks(json!({"query": "soundshop"}))["projects"][0]["suggest_pin"],
            false
        );
    }

    #[test]
    fn invalid_params_are_refused_and_an_empty_library_answers_nothing() {
        let l = sample();
        let catalog = Catalog::open(&l.home).unwrap();
        for params in [
            json!({"limit": 0}),
            json!({"limit": 51}),
            json!({"limit": "3"}),
            json!({"query": 3}),
            json!({"prefer": "x"}),
            json!({"prefer": [1]}),
            json!({"query": "x".repeat(201)}),
        ] {
            assert_eq!(
                picks(&catalog, &params).unwrap_err().code,
                "invalid_request",
                "{params}"
            );
        }
        let empty = tempfile::tempdir().unwrap();
        let none = picks(&Catalog::open(empty.path()).unwrap(), &json!({})).unwrap();
        assert_eq!(none["projects"], json!([]));
    }

    #[test]
    fn a_renamed_draft_keeps_its_pin_and_the_index_shows_it() {
        let l = sample();
        l.set("capture-tag:s1", json!({"name": "ideas", "country": "mx"}));
        pin_project(&l.home, &json!({"key": "draft:ideas", "pinned": true})).unwrap();
        crate::settings::rename_project(
            &l.home,
            &json!({"key": "draft:ideas", "title": "ideas-2027"}),
        )
        .unwrap();
        let first = &l.picks(json!({}))["projects"][0];
        assert_eq!(
            (&first["project"], &first["pinned"]),
            (&json!("ideas-2027"), &json!(true))
        );
        assert!(!l.titles(json!({})).contains(&"ideas".to_owned()));
        // The project index (Biblioteca, Proyectos) carries the same flag.
        let session = |name: &str| json!({"tag": {"name": name}, "status": "completed", "created_at": "2026-12-07T10:00:00Z"});
        let index = crate::projects::overview(
            &Catalog::open(&l.home).unwrap(),
            &[session("ideas-2027"), session("otra-idea")],
            None,
        )
        .unwrap();
        let flag = |key: &str| index.iter().find(|p| p["key"] == key).unwrap()["pinned"].clone();
        assert_eq!(
            (flag("draft:ideas-2027"), flag("draft:otra-idea")),
            (json!(true), json!(false))
        );
    }

    #[test]
    fn fold_unifies_case_accents_and_separators() {
        assert_eq!(fold("  Soundshop  Tests "), "soundshop-tests");
        assert_eq!(fold("Año__Ñandú/2026"), "ano-nandu-2026");
        assert_eq!(fold("--"), "");
    }
}
