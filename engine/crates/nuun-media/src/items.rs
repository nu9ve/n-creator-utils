//! The suite's elements (nu9ve-items-v1) in nüün: its saved links are `link` elements in `items/nuun/`, what it
//! says of anyone's element (done, tags, project) is an `annotation` of its own, and the Bandeja joins the folders
//! of every app with the annotations applied (§5). nüün never writes another app's folder.
//!
//! `bookmarks/v1`, the catalog key the links lived in until 2026-12-13, is migrated once (`migrate`) and then only
//! read: it stays as a read-only backup until the person decides to remove it.
use crate::catalog::{Catalog, WritableCatalog, writer_lock};
use crate::download_batches::text;
use nu9ve_items::{Folder, Writer, WriterError, join, read_root, read_sources, resolve};
use nu9ve_json::{Error, Result, require};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};

/// nüün's folder under the items root (§1).
pub const APP: &str = "nuun";
/// The record of the one-time migration of the old links.
pub const MIGRATION_KEY: &str = "items_migration/v1";
/// Where the links lived before: read only since the migration.
pub const LEGACY_KEY: &str = "bookmarks/v1";
const KINDS: [&str; 4] = ["note", "link", "idea", "sound"];

/// §1: the items root of this process. Under QA (`--state-dir`, the sandbox) it hangs from nüün's state folder,
/// so a QA run never touches the person's folder; `NU9VE_ITEMS_DIR` (absolute) wins over both.
pub fn root(home: &Path, isolated: bool) -> Result<PathBuf> {
    nu9ve_items::directory(isolated.then_some(home)).ok_or_else(|| {
        Error::new(
            "items_unavailable",
            "No items folder: NU9VE_ITEMS_DIR must be an absolute path",
        )
    })
}

fn writer_error(error: WriterError) -> Error {
    match error {
        WriterError::Invalid(code) => {
            Error::new("invalid_params", format!("Invalid element: {code}"))
        }
        WriterError::Refused(code) => Error::new(
            "item_conflict",
            format!("The items folder refused it: {code}"),
        ),
        WriterError::Unknown(id) => Error::new("not_found", format!("No element {id}")),
        WriterError::Io(error) => Error::new("io", error.to_string()),
    }
}

fn open(root: &Path) -> Result<Writer> {
    Writer::open(root, APP).map_err(|e| Error::new("io", e.to_string()))
}

/// The URL rule of the old `bookmark_save`, which `nu9ve_items::is_url` also holds (§2 `links`).
fn check_url(url: &str) -> Result<()> {
    require(
        url.len() <= 8192
            && url.split_once("://").is_some_and(|(scheme, _)| {
                scheme.eq_ignore_ascii_case("https") || scheme.eq_ignore_ascii_case("http")
            })
            && !url.chars().any(char::is_whitespace)
            && nu9ve_items::is_url(url),
        "invalid_params",
        "Use an HTTP or HTTPS URL",
    )
}

fn clean(value: &str) -> String {
    value
        .chars()
        .filter(|c| !c.is_control() || *c == '\n' || *c == '\t')
        .collect::<String>()
        .trim()
        .to_owned()
}

fn single_line(value: &str, max: usize) -> String {
    clean(value)
        .chars()
        .filter(|c| !c.is_control())
        .take(max)
        .collect()
}

/// Tags as §2 wants them: a list without repeats, 1 to 64 characters each, at most 64. The old links kept them as
/// one comma-separated string; both forms are accepted. `strict` refuses what does not fit (a save from the
/// window); the migration trims instead, so one odd entry never stops it.
fn tag_list(value: Option<&Value>, strict: bool) -> Result<Vec<String>> {
    let raw: Vec<String> = match value {
        None | Some(Value::Null) => Vec::new(),
        Some(Value::String(s)) => s.split(',').map(str::to_owned).collect(),
        Some(Value::Array(a)) => a
            .iter()
            .map(|v| {
                v.as_str()
                    .map(str::to_owned)
                    .ok_or_else(|| Error::new("invalid_params", "Tags are text"))
            })
            .collect::<Result<_>>()?,
        Some(_) => return Err(Error::new("invalid_params", "Invalid tags")),
    };
    let mut tags = Vec::new();
    for tag in raw {
        let tag = single_line(&tag, usize::MAX);
        if tag.is_empty() || tags.contains(&tag) {
            continue;
        }
        if tag.chars().count() > 64 {
            require(!strict, "invalid_params", "A tag has at most 64 characters")?;
            tags.push(tag.chars().take(64).collect());
        } else {
            tags.push(tag);
        }
    }
    if tags.len() > 64 {
        require(!strict, "invalid_params", "At most 64 tags")?;
        tags.truncate(64);
    }
    Ok(tags)
}

fn optional_text(params: &Value, key: &str, max: usize) -> Result<Option<Option<String>>> {
    match params.get(key) {
        None => Ok(None),
        Some(Value::Null) => Ok(Some(None)),
        Some(Value::String(s)) => {
            let s = clean(s);
            require(
                s.len() <= max,
                "invalid_params",
                format!("{key} is too long"),
            )?;
            Ok(Some((!s.is_empty()).then_some(s)))
        }
        Some(_) => Err(Error::new("invalid_params", format!("Invalid {key}"))),
    }
}

fn is_profile_id(value: &str) -> bool {
    let b = value.as_bytes();
    (1..=32).contains(&b.len())
        && (b[0].is_ascii_lowercase() || b[0].is_ascii_digit())
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

fn live(folder: &Folder) -> impl Iterator<Item = &Value> {
    folder.items.values().filter(|doc| doc["deleted"] != true)
}

/// nüün's live links by URL (the first by id if, against the rules, one URL had two).
fn links_by_url(folder: &Folder) -> BTreeMap<String, Value> {
    let mut links = BTreeMap::new();
    for doc in live(folder).filter(|doc| doc["kind"] == "link") {
        if let Some(url) = doc["body"]["url"].as_str() {
            links.entry(url.to_owned()).or_insert_with(|| doc.clone());
        }
    }
    links
}

/// A `link` element from one entry of the old key (`url`, `title`, `tags`, `notes`, `profile`, `favorite`).
/// `profile` there is the Brave profile directory a link opens with, not a suite profile: it is kept as
/// `body.browser_profile`, and `profile_id` stays empty.
fn legacy_fields(url: &str, entry: &Value) -> Result<Map<String, Value>> {
    let title = entry["title"]
        .as_str()
        .map(|t| single_line(t, 512))
        .filter(|t| !t.is_empty());
    let notes = entry["notes"].as_str().map(clean).filter(|t| !t.is_empty());
    let mut body = json!({"url": url, "favorite": entry["favorite"].as_bool().unwrap_or(false)});
    if let Some(profile) = entry["profile"]
        .as_str()
        .map(clean)
        .filter(|p| !p.is_empty())
    {
        body["browser_profile"] = json!(profile);
    }
    let mut fields = Map::new();
    fields.insert("privacy".into(), json!("personal"));
    fields.insert("title".into(), json!(title));
    fields.insert("text".into(), json!(notes));
    fields.insert("tags".into(), json!(tag_list(entry.get("tags"), false)?));
    fields.insert("links".into(), json!([url]));
    fields.insert("source".into(), json!({"trigger": "import"}));
    fields.insert("body".into(), body);
    Ok(fields)
}

/// Where the migration stands, without writing: `done`, `pending` (the old key has links) or `none`.
pub fn migration_state(catalog: &Catalog) -> Result<Value> {
    if let Some(record) = catalog.get(MIGRATION_KEY)?
        && record["bookmarks"]["state"] == "done"
    {
        return Ok(record["bookmarks"].clone());
    }
    let legacy = catalog.get(LEGACY_KEY)?;
    let pending = legacy
        .as_ref()
        .and_then(Value::as_object)
        .is_some_and(|m| !m.is_empty());
    Ok(json!({"state": if pending { "pending" } else { "none" }}))
}

/// `items_migrate`: once and locally, every link of `bookmarks/v1` becomes a `link` element of nüün. A link that
/// is already an element (by URL) is not written again, so running it twice, or after an interrupted run, never
/// duplicates anything. The result is recorded in the catalog under `items_migration/v1`; the old key is left as
/// it is.
pub fn migrate(home: &Path, root: &Path) -> Result<Value> {
    let _lock = writer_lock(home)?;
    let catalog = WritableCatalog::open(home)?;
    migrate_locked(&catalog, root)
}

fn migrate_locked(catalog: &WritableCatalog, root: &Path) -> Result<Value> {
    if let Some(record) = catalog.get(MIGRATION_KEY)?
        && record["bookmarks"]["state"] == "done"
    {
        let mut answer = record["bookmarks"].clone();
        answer["created"] = json!(0);
        answer["already"] = json!(true);
        return Ok(answer);
    }
    let legacy = catalog.get(LEGACY_KEY)?.unwrap_or_else(|| json!({}));
    let entries: BTreeMap<&String, &Value> = legacy
        .as_object()
        .map(|m| m.iter().collect())
        .unwrap_or_default();
    let writer = open(root)?;
    let mut existing = links_by_url(&writer.read());
    let (mut ids, mut created, mut kept, mut skipped) = (Map::new(), 0, 0, Vec::new());
    for (key, entry) in &entries {
        let url = entry["url"].as_str().unwrap_or(key.as_str());
        if check_url(url).is_err() {
            skipped.push(json!(url));
            continue;
        }
        if let Some(doc) = existing.get(url) {
            ids.insert(url.to_owned(), doc["id"].clone());
            kept += 1;
            continue;
        }
        let doc = writer
            .create("link", legacy_fields(url, entry)?)
            .map_err(writer_error)?;
        ids.insert(url.to_owned(), doc["id"].clone());
        existing.insert(url.to_owned(), doc);
        created += 1;
    }
    let record = json!({
        "state": "done",
        "at": nu9ve_progress::now_utc(),
        "from": LEGACY_KEY,
        "app": APP,
        "count": entries.len(),
        "created": created,
        "existing": kept,
        "skipped": skipped,
        "items": ids,
    });
    catalog.set(MIGRATION_KEY, &json!({"bookmarks": record}))?;
    Ok(record)
}

/// `bookmarks`: the old shape (URL → entry), now read from nüün's `link` elements, for clients that still ask it.
pub fn bookmarks(root: &Path) -> Result<Value> {
    let folder = nu9ve_items::read_app(root, APP);
    let mut entries = Map::new();
    for (url, doc) in links_by_url(&folder) {
        let tags: Vec<&str> = doc["tags"]
            .as_array()
            .map(|a| a.iter().filter_map(Value::as_str).collect())
            .unwrap_or_default();
        entries.insert(
            url.clone(),
            json!({
                "id": doc["id"],
                "url": url,
                "title": doc["title"].as_str().unwrap_or_default(),
                "tags": tags.join(", "),
                "notes": doc["text"].as_str().unwrap_or_default(),
                "profile": doc["body"]["browser_profile"].as_str().unwrap_or_default(),
                "favorite": doc["body"]["favorite"].as_bool().unwrap_or(false),
            }),
        );
    }
    Ok(Value::Object(entries))
}

/// `bookmark_save`: create, update or remove (`remove: true`) one of nüün's `link` elements. The link is found by
/// `id` or else by `url`; saving a URL that is already there updates it, so a recapture keeps its classification.
/// Only the keys given change. `from: {app, kind, id}` relates a link saved from a note to it (`derived_from`).
/// Before the first write the old links are migrated, so none is left behind.
pub fn save_bookmark(home: &Path, root: &Path, params: &Value) -> Result<Value> {
    let url = text(params, "url")?;
    check_url(url)?;
    let _lock = writer_lock(home)?;
    let catalog = WritableCatalog::open(home)?;
    migrate_locked(&catalog, root)?;
    let writer = open(root)?;
    let folder = writer.read();
    let existing = match params.get("id").and_then(Value::as_str) {
        Some(id) => Some(
            live(&folder)
                .find(|doc| doc["id"] == id && doc["kind"] == "link")
                .cloned()
                .ok_or_else(|| Error::new("not_found", format!("No link {id}")))?,
        ),
        None => links_by_url(&folder).remove(url),
    };
    if params["remove"] == true {
        let Some(doc) = existing else {
            return Ok(json!({"removed": null, "url": url}));
        };
        let id = doc["id"].as_str().unwrap_or_default();
        writer.delete(id).map_err(writer_error)?;
        drop_annotations(&writer, APP, id)?;
        return Ok(json!({"removed": id, "url": url}));
    }
    let mut changes = Map::new();
    if let Some(title) = optional_text(params, "title", 2048)? {
        let title = title.map(|t| single_line(&t, 512));
        changes.insert("title".into(), json!(title));
    }
    if let Some(notes) = optional_text(params, "notes", nu9ve_items::MAX_TEXT)? {
        changes.insert("text".into(), json!(notes));
    }
    if params.get("tags").is_some() {
        changes.insert("tags".into(), json!(tag_list(params.get("tags"), true)?));
    }
    if let Some(profile_id) = profile_change(params)? {
        changes.insert("profile_id".into(), profile_id);
    }
    let mut body = existing
        .as_ref()
        .and_then(|doc| doc["body"].as_object().cloned())
        .unwrap_or_default();
    body.insert("url".into(), json!(url));
    body.entry("favorite").or_insert(json!(false));
    if let Some(favorite) = params.get("favorite") {
        let favorite = favorite
            .as_bool()
            .ok_or_else(|| Error::new("invalid_params", "Invalid favorite"))?;
        body.insert("favorite".into(), json!(favorite));
    }
    if let Some(profile) = optional_text(params, "profile", 256)? {
        match profile {
            Some(p) => body.insert("browser_profile".into(), json!(p)),
            None => body.remove("browser_profile"),
        };
    }
    changes.insert("body".into(), Value::Object(body));
    // A link saved from a note points to it (§2.4 `derived_from`) instead of copying it.
    let from = match params.get("from").filter(|f| !f.is_null()) {
        Some(from) => Some(json!({"rel": "derived_from", "target": {
            "app": text(from, "app")?, "kind": text(from, "kind")?, "id": text(from, "id")?}})),
        None => None,
    };
    let doc = match existing {
        Some(doc) => {
            let mut links: Vec<Value> = doc["links"].as_array().cloned().unwrap_or_default();
            if !links.contains(&json!(url)) {
                links.retain(|l| l != &doc["body"]["url"]);
                links.insert(0, json!(url));
                links.truncate(64);
                changes.insert("links".into(), json!(links));
            }
            if let Some(from) = &from {
                let mut refs: Vec<Value> = doc["refs"].as_array().cloned().unwrap_or_default();
                if !refs.contains(from) && refs.len() < 64 {
                    refs.push(from.clone());
                    changes.insert("refs".into(), json!(refs));
                }
            }
            writer
                .update(doc["id"].as_str().unwrap_or_default(), changes)
                .map_err(writer_error)?
        }
        None => {
            changes.insert("privacy".into(), json!("personal"));
            changes.insert("links".into(), json!([url]));
            changes.insert("source".into(), json!({"trigger": "ui"}));
            if let Some(from) = from {
                changes.insert("refs".into(), json!([from]));
            }
            writer.create("link", changes).map_err(writer_error)?
        }
    };
    Ok(json!({"item": doc}))
}

/// A `profile_id` given in `params`: `null` or `""` clear it, a valid id sets it, absent leaves it alone.
fn profile_change(params: &Value) -> Result<Option<Value>> {
    match params.get("profile_id") {
        None => Ok(None),
        Some(Value::Null) => Ok(Some(Value::Null)),
        Some(Value::String(p)) if p.is_empty() => Ok(Some(Value::Null)),
        Some(Value::String(p)) if is_profile_id(p) => Ok(Some(json!(p))),
        Some(_) => Err(Error::new("invalid_params", "Invalid profile_id")),
    }
}

/// The only URL of a quick entry, if the text is nothing but one HTTP or HTTPS URL.
fn lone_url(text: &str) -> Option<&str> {
    let text = text.trim();
    (!text.chars().any(char::is_whitespace) && check_url(text).is_ok()).then_some(text)
}

/// `items_save`: nüün's own notes and ideas, typed from its quick entry. Without `id`, a text that is only one
/// URL is saved as a `link` (through `bookmark_save`, so it migrates first and never repeats a URL); any other text
/// is a `note` (`input: typed`) or, with `kind: "idea"`, an `idea`, whose `links` are the URLs in the text. With
/// `id` it edits one of nüün's notes or ideas (`text`, `title`, `tags`, `profile_id`), or with `remove` deletes it
/// and its annotations. Never another app's element: what nüün says of those is an annotation.
pub fn save_item(home: &Path, root: &Path, params: &Value) -> Result<Value> {
    let kind = params["kind"].as_str().unwrap_or("note");
    require(
        matches!(kind, "note" | "idea"),
        "invalid_params",
        "kind is note or idea; links are saved with bookmark_save",
    )?;
    let id = params.get("id").and_then(Value::as_str);
    let entry = optional_text(params, "text", nu9ve_items::MAX_TEXT)?;
    if id.is_none()
        && let Some(Some(entry)) = &entry
        && let Some(url) = lone_url(entry)
    {
        let mut link = json!({"url": url});
        for key in ["title", "tags", "profile_id"] {
            if let Some(v) = params.get(key) {
                link[key] = v.clone();
            }
        }
        let mut saved = save_bookmark(home, root, &link)?;
        saved["saved_as"] = json!("link");
        return Ok(saved);
    }
    let writer = open(root)?;
    let folder = writer.read();
    let existing = match id {
        Some(id) => Some(
            live(&folder)
                .find(|doc| {
                    doc["id"] == id && matches!(doc["kind"].as_str(), Some("note" | "idea"))
                })
                .cloned()
                .ok_or_else(|| Error::new("not_found", format!("No note {id}")))?,
        ),
        None => None,
    };
    if params["remove"] == true {
        let doc = existing.ok_or_else(|| Error::new("invalid_params", "remove needs an id"))?;
        let id = doc["id"].as_str().unwrap_or_default();
        writer.delete(id).map_err(writer_error)?;
        drop_annotations(&writer, APP, id)?;
        return Ok(json!({"removed": id, "kind": doc["kind"]}));
    }
    let mut changes = Map::new();
    if let Some(entry) = &entry {
        require(
            entry.is_some() || existing.is_some(),
            "invalid_params",
            "Write something to save",
        )?;
        let urls: Vec<String> = entry.as_deref().map(urls_in_text).unwrap_or_default();
        changes.insert("text".into(), json!(entry));
        changes.insert(
            "links".into(),
            json!(urls.into_iter().take(64).collect::<Vec<_>>()),
        );
    } else {
        require(
            existing.is_some(),
            "invalid_params",
            "Write something to save",
        )?;
    }
    if let Some(title) = optional_text(params, "title", 2048)? {
        changes.insert("title".into(), json!(title.map(|t| single_line(&t, 512))));
    }
    if params.get("tags").is_some() {
        changes.insert("tags".into(), json!(tag_list(params.get("tags"), true)?));
    }
    if let Some(profile_id) = profile_change(params)? {
        changes.insert("profile_id".into(), profile_id);
    }
    let doc = match existing {
        Some(doc) => {
            require(
                params.get("kind").is_none() || doc["kind"] == kind,
                "invalid_params",
                "An element never changes its kind",
            )?;
            writer
                .update(doc["id"].as_str().unwrap_or_default(), changes)
                .map_err(writer_error)?
        }
        None => {
            changes.insert("privacy".into(), json!("personal"));
            changes.insert("source".into(), json!({"trigger": "ui"}));
            let body = if kind == "note" {
                json!({"input": "typed"})
            } else {
                json!({})
            };
            changes.insert("body".into(), body);
            writer.create(kind, changes).map_err(writer_error)?
        }
    };
    Ok(json!({"item": doc, "saved_as": kind}))
}

/// nüün's live annotation of `(app, id)`, if it has one.
fn own_annotation(folder: &Folder, app: &str, id: &str) -> Option<Value> {
    live(folder)
        .find(|doc| {
            doc["kind"] == "annotation"
                && doc["refs"].as_array().is_some_and(|refs| {
                    refs.iter().any(|r| {
                        r["rel"] == "annotates"
                            && r["target"]["app"] == app
                            && r["target"]["id"] == id
                    })
                })
        })
        .cloned()
}

fn drop_annotations(writer: &Writer, app: &str, id: &str) -> Result<()> {
    while let Some(note) = own_annotation(&writer.read(), app, id) {
        writer
            .delete(note["id"].as_str().unwrap_or_default())
            .map_err(writer_error)?;
    }
    Ok(())
}

fn add_unique(list: &mut Vec<String>, value: &str) {
    if !list.iter().any(|v| v == value) {
        list.push(value.to_owned());
    }
}

/// `items_annotate`: what nüün says of an element, its own or another app's (§5): `done`, `pinned`, `project`,
/// `title`, `tags_add`, `tags_remove`. It is always an `annotation` in nüün's folder with one `annotates`, never
/// an edit of the element. nüün keeps one annotation per element and merges each change into it: a key given
/// replaces the one before, and a tag added cancels its earlier removal (and the other way around).
pub fn annotate(root: &Path, params: &Value) -> Result<Value> {
    let target = &params["target"];
    let app = text(target, "app")?;
    let id = text(target, "id")?;
    let changes = params["set"]
        .as_object()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| Error::new("invalid_params", "Give what to set"))?;
    let folders = read_root(root);
    let doc = folders
        .get(app)
        .and_then(|f| f.items.get(id))
        .filter(|doc| doc["deleted"] != true && doc["kind"] != "annotation")
        .ok_or_else(|| Error::new("not_found", format!("No element {app}/{id}")))?
        .clone();
    let writer = open(root)?;
    let mine = own_annotation(&writer.read(), app, id);
    let mut set = mine
        .as_ref()
        .and_then(|n| n["body"]["set"].as_object().cloned())
        .unwrap_or_default();
    let list = |set: &Map<String, Value>, key: &str| -> Vec<String> {
        set.get(key)
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|v| v.as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default()
    };
    let (mut added, mut removed) = (list(&set, "tags_add"), list(&set, "tags_remove"));
    for (key, value) in changes {
        match key.as_str() {
            "done" | "pinned" => {
                require(
                    value.is_boolean(),
                    "invalid_params",
                    format!("Invalid {key}"),
                )?;
                set.insert(key.clone(), value.clone());
            }
            "title" | "project" => {
                let value = match value {
                    Value::Null => Value::Null,
                    Value::String(s) => {
                        let s = single_line(s, usize::MAX);
                        let max = if key == "title" { 512 } else { 128 };
                        require(
                            s.chars().count() <= max,
                            "invalid_params",
                            format!("{key} is too long"),
                        )?;
                        if s.is_empty() { Value::Null } else { json!(s) }
                    }
                    _ => return Err(Error::new("invalid_params", format!("Invalid {key}"))),
                };
                set.insert(key.clone(), value);
            }
            "tags_add" => {
                for tag in tag_list(Some(value), true)? {
                    removed.retain(|t| *t != tag);
                    add_unique(&mut added, &tag);
                }
            }
            "tags_remove" => {
                for tag in tag_list(Some(value), true)? {
                    added.retain(|t| *t != tag);
                    add_unique(&mut removed, &tag);
                }
            }
            other => {
                return Err(Error::new("invalid_params", format!("Cannot set {other}")));
            }
        }
    }
    for (key, tags) in [("tags_add", added), ("tags_remove", removed)] {
        if tags.is_empty() {
            set.remove(key);
        } else {
            set.insert(key.into(), json!(tags));
        }
    }
    if set.is_empty() {
        // Every change cancelled out: there is nothing left to say of it.
        if let Some(note) = &mine {
            writer
                .delete(note["id"].as_str().unwrap_or_default())
                .map_err(writer_error)?;
        }
    } else {
        let body = json!({"set": set});
        match &mine {
            Some(note) => {
                let mut update = Map::new();
                update.insert("body".into(), body);
                writer
                    .update(note["id"].as_str().unwrap_or_default(), update)
                    .map_err(writer_error)?;
            }
            None => {
                let mut fields = Map::new();
                fields.insert("privacy".into(), doc["privacy"].clone());
                fields.insert(
                    "refs".into(),
                    json!([{"rel": "annotates", "target": {"app": app, "kind": doc["kind"], "id": id}}]),
                );
                fields.insert("source".into(), json!({"trigger": "ui"}));
                fields.insert("body".into(), body);
                writer.create("annotation", fields).map_err(writer_error)?;
            }
        }
    }
    let item = inbox(None, root, &json!({}))?["items"]
        .as_array()
        .and_then(|items| {
            items
                .iter()
                .find(|i| i["app"] == app && i["id"] == id)
                .cloned()
        })
        .unwrap_or(Value::Null);
    Ok(json!({"item": item}))
}

/// `items_delete`: deletes one of nüün's own elements (§3.1, purged from its log) and nüün's annotation of it.
/// Another app's element is never deleted here: nüün can only annotate it.
pub fn delete(root: &Path, params: &Value) -> Result<Value> {
    let app = params["app"].as_str().unwrap_or(APP);
    require(
        app == APP,
        "not_owner",
        "Only nüün's own elements can be deleted here",
    )?;
    let id = text(params, "id")?;
    let writer = open(root)?;
    let folder = writer.read();
    let doc = live(&folder)
        .find(|doc| doc["id"] == id && doc["kind"] != "annotation")
        .ok_or_else(|| Error::new("not_found", format!("No element {id}")))?;
    let kind = doc["kind"].clone();
    writer.delete(id).map_err(writer_error)?;
    drop_annotations(&writer, APP, id)?;
    Ok(json!({"deleted": id, "kind": kind}))
}

/// `bookmark_download` with an element: the URL comes from the element (`item: {app, id}`), its `body.url` or one
/// of its `links`.
pub fn download_params(root: &Path, params: &Value) -> Result<Value> {
    let Some(item) = params.get("item").filter(|v| !v.is_null()) else {
        return Ok(params.clone());
    };
    let app = text(item, "app")?;
    let id = text(item, "id")?;
    let folders = read_root(root);
    let doc = folders
        .get(app)
        .and_then(|f| f.items.get(id))
        .filter(|doc| doc["deleted"] != true)
        .ok_or_else(|| Error::new("not_found", format!("No element {app}/{id}")))?;
    let urls = element_urls(doc);
    let url = match params.get("url").and_then(Value::as_str) {
        Some(url) => {
            require(
                urls.iter().any(|u| u == url),
                "invalid_params",
                "That URL is not in the element",
            )?;
            url.to_owned()
        }
        None => urls
            .first()
            .cloned()
            .ok_or_else(|| Error::new("invalid_params", "The element has no URL"))?,
    };
    let mut params = params.clone();
    params["url"] = json!(url);
    Ok(params)
}

/// URLs in free text: `http://` or `https://` up to the next space, without closing punctuation.
pub fn urls_in_text(text: &str) -> Vec<String> {
    let mut urls = Vec::new();
    let lower = text.to_ascii_lowercase();
    let mut start = 0;
    while let Some(offset) = ["https://", "http://"]
        .iter()
        .filter_map(|p| lower[start..].find(p))
        .min()
    {
        let at = start + offset;
        let end = text[at..]
            .find(|c: char| c.is_whitespace() || matches!(c, '<' | '>' | '"' | '«' | '»'))
            .map_or(text.len(), |e| at + e);
        let url =
            text[at..end].trim_end_matches(['.', ',', ';', ':', '!', '?', ')', ']', '}', '\'']);
        if nu9ve_items::is_url(url) && !urls.iter().any(|u| u == url) {
            urls.push(url.to_owned());
        }
        start = end.max(at + 1);
    }
    urls
}

/// The URLs an element carries: `body.url` (a link), then its `links`, then those in its text.
fn element_urls(doc: &Value) -> Vec<String> {
    let mut urls = Vec::new();
    if let Some(url) = doc["body"]["url"].as_str() {
        urls.push(url.to_owned());
    }
    for url in doc["links"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
    {
        if !urls.iter().any(|u| u == url) {
            urls.push(url.to_owned());
        }
    }
    for url in urls_in_text(doc["text"].as_str().unwrap_or_default()) {
        if !urls.contains(&url) {
            urls.push(url);
        }
    }
    urls
}

fn strings(value: &Value) -> Vec<String> {
    value
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(str::to_owned))
                .collect()
        })
        .unwrap_or_default()
}

fn kinds_filter(value: Option<&Value>) -> Result<Option<BTreeSet<String>>> {
    match value {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) if s.is_empty() => Ok(None),
        Some(Value::String(s)) => Ok(Some(BTreeSet::from([s.clone()]))),
        Some(Value::Array(_)) => Ok(Some(
            strings(value.unwrap_or(&Value::Null)).into_iter().collect(),
        )),
        Some(_) => Err(Error::new("invalid_params", "Invalid kind")),
    }
}

/// A filter on an optional field: absent means any; `""` means the ones without it.
fn field_filter(params: &Value, key: &str) -> Result<Option<Option<String>>> {
    match params.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) if s.is_empty() => Ok(Some(None)),
        Some(Value::String(s)) => Ok(Some(Some(s.clone()))),
        Some(_) => Err(Error::new("invalid_params", format!("Invalid {key}"))),
    }
}

fn matches_query(query: &str, haystack: &[&str]) -> bool {
    query.is_empty() || haystack.iter().any(|h| h.to_lowercase().contains(query))
}

/// The root as the Bandeja reads it (§1.1, §5.1): every app's folder joined with its replicas from other devices
/// under `_remote/`, as `read_root` gives it; nüün's own local folder alone (its links and its annotations); and,
/// for every `(app, id)` whose winning version came from a replica, where it came from. One read of the disk.
struct Joined {
    folders: BTreeMap<String, Folder>,
    own: Option<Folder>,
    remote: BTreeMap<(String, String), Value>,
}

fn read_joined(root: &Path) -> Joined {
    let sources = read_sources(root);
    let own = sources
        .iter()
        .find(|s| s.remote.is_none() && s.app == APP)
        .map(|s| s.folder.clone());
    let mut by_app: BTreeMap<&str, Vec<&nu9ve_items::Source>> = BTreeMap::new();
    for source in &sources {
        by_app.entry(source.app.as_str()).or_default().push(source);
    }
    let mut folders = BTreeMap::new();
    let mut remote = BTreeMap::new();
    for (app, group) in by_app {
        let mut folder = Folder::default();
        if let Some(local) = group.iter().find(|s| s.remote.is_none()) {
            folder.seq = local.folder.seq;
            folder.month = local.folder.month.clone();
        }
        folder.invalid = group.iter().map(|s| s.folder.invalid).sum();
        folder.conflicts = group.iter().map(|s| s.folder.conflicts).sum();
        let inputs: Vec<(&str, Vec<&Value>)> = group
            .iter()
            .map(|s| (s.path.as_str(), s.folder.items.values().collect()))
            .collect();
        let (winners, conflicts) = join(&inputs);
        folder.conflicts += conflicts;
        for (key, winner) in winners {
            if let Some(source) = group.iter().find(|s| s.path == winner.from)
                && let Some(r) = &source.remote
            {
                let writer = r.state.as_ref().map(|s| &s["writer"]);
                remote.insert(
                    (key.app.clone(), key.id.clone()),
                    json!({
                        "space_id": r.space_id,
                        "device_id": r.device_id,
                        "name": writer.and_then(|w| w["name"].as_str()),
                        "platform": writer.and_then(|w| w["platform"].as_str()),
                    }),
                );
            }
            folder.items.insert(key.id, winner.version);
        }
        folders.insert(app.to_owned(), folder);
    }
    Joined {
        folders,
        own,
        remote,
    }
}

/// `items_inbox`, the Bandeja: every app's folder under the items root (§4), joined by `(app, id)` with the
/// annotations applied (§5). Filters: `kind` (one or a list), `profile` (a `profile_id`; `""` for none), `project`
/// (the annotated project; `""` for none), `done` (true or false) and `q` (text, case ignored, over title, text,
/// tags, URLs, app and project). `note_links` are the URLs inside notes and ideas, with the note they come from.
/// `facets` count what there is before the filters, for the window's pickers. Read only.
pub fn inbox(catalog: Option<&Catalog>, root: &Path, params: &Value) -> Result<Value> {
    let kinds = kinds_filter(params.get("kind"))?;
    let profile = field_filter(params, "profile")?;
    let project = field_filter(params, "project")?;
    let done = match params.get("done") {
        None | Some(Value::Null) => None,
        Some(Value::Bool(b)) => Some(*b),
        Some(_) => return Err(Error::new("invalid_params", "Invalid done")),
    };
    let query = match params.get("q") {
        None | Some(Value::Null) => String::new(),
        Some(Value::String(s)) => s.trim().to_lowercase(),
        Some(_) => return Err(Error::new("invalid_params", "Invalid q")),
    };
    let Joined {
        folders,
        own,
        remote,
    } = read_joined(root);
    let own = own.as_ref();
    let views = resolve(folders.values().flat_map(|f| f.items.values()));
    let mut saved_urls: BTreeMap<String, String> = BTreeMap::new();
    if let Some(folder) = own {
        for (url, doc) in links_by_url(folder) {
            saved_urls.insert(url, doc["id"].as_str().unwrap_or_default().to_owned());
        }
    }
    let (mut kind_counts, mut profiles, mut projects, mut apps) = (
        BTreeMap::<String, usize>::new(),
        BTreeSet::new(),
        BTreeSet::new(),
        BTreeSet::new(),
    );
    let mut items = Vec::new();
    let mut note_links = Vec::new();
    for (view, doc) in &views {
        *kind_counts.entry(view.kind.clone()).or_default() += 1;
        if let Some(p) = doc["profile_id"].as_str() {
            profiles.insert(p.to_owned());
        }
        if let Some(p) = &view.project {
            projects.insert(p.clone());
        }
        apps.insert(view.app.clone());
        let profile_id = doc["profile_id"].as_str().map(str::to_owned);
        if profile.as_ref().is_some_and(|p| *p != profile_id)
            || project.as_ref().is_some_and(|p| *p != view.project)
            || done.is_some_and(|d| d != view.done)
        {
            continue;
        }
        let urls = element_urls(doc);
        let text = doc["text"].as_str().unwrap_or_default();
        let title = view.title.as_deref().unwrap_or_default();
        let mut haystack: Vec<&str> = vec![title, text, &view.app, &view.kind];
        haystack.extend(view.tags.iter().map(String::as_str));
        haystack.extend(urls.iter().map(String::as_str));
        if let Some(p) = &view.project {
            haystack.push(p);
        }
        let found = matches_query(&query, &haystack);
        if view.kind != "link" && kinds.as_ref().is_none_or(|k| k.contains("link")) {
            for url in urls
                .iter()
                .filter(|u| found || u.to_lowercase().contains(&query))
            {
                let excerpt: String = text.chars().take(280).collect();
                note_links.push(json!({
                    "url": url,
                    "saved": saved_urls.get(url),
                    "from": {
                        "app": view.app, "id": view.id, "kind": view.kind, "title": view.title,
                        "excerpt": excerpt, "created_at": doc["created_at"], "source": doc["source"],
                        "done": view.done, "project": view.project,
                    },
                }));
            }
        }
        if !found || kinds.as_ref().is_some_and(|k| !k.contains(&view.kind)) {
            continue;
        }
        let annotation = own
            .and_then(|f| own_annotation(f, &view.app, &view.id))
            .map(|n| n["id"].clone());
        let audio = doc["files"]
            .as_array()
            .into_iter()
            .flatten()
            .find(|f| f["role"] == "audio")
            .cloned();
        let transcript_file = doc["files"]
            .as_array()
            .into_iter()
            .flatten()
            .find(|f| f["role"] == "transcript")
            .cloned();
        let origin = remote.get(&(view.app.clone(), view.id.clone()));
        items.push(json!({
            "app": view.app,
            "id": view.id,
            "kind": view.kind,
            // A nüün element from another Mac is read only here: only its writer edits it (§3.2).
            "own": view.app == APP && origin.is_none(),
            "remote": origin,
            "title": view.title,
            "text": doc["text"],
            "language": doc["language"],
            "tags": view.tags,
            "done": view.done,
            "pinned": view.pinned,
            "project": view.project,
            "annotated_by": view.annotated_by.iter().map(|k| json!({"app": k.app, "id": k.id})).collect::<Vec<_>>(),
            "annotation": annotation,
            "profile_id": doc["profile_id"],
            "privacy": doc["privacy"],
            "device_id": doc["device_id"],
            "created_at": doc["created_at"],
            "updated_at": doc["updated_at"],
            "rev": doc["rev"],
            "source": doc["source"],
            "urls": urls,
            "url": doc["body"]["url"],
            "favorite": doc["body"]["favorite"].as_bool().unwrap_or(false),
            "browser_profile": doc["body"]["browser_profile"],
            "voice": doc["body"]["input"] == "voice",
            "duration_s": doc["body"]["duration_s"],
            "audio": audio,
            "transcript": {"model": doc["body"]["transcript"]["model"], "final": doc["body"]["transcript"]["final"],
                           "file": transcript_file},
            "files": doc["files"],
            "refs": doc["refs"],
            "body": doc["body"],
        }));
    }
    let instant = |v: &Value| v.as_str().and_then(nu9ve_items::instant);
    items.sort_by(|a, b| {
        b["pinned"]
            .as_bool()
            .cmp(&a["pinned"].as_bool())
            .then_with(|| instant(&b["updated_at"]).cmp(&instant(&a["updated_at"])))
            .then_with(|| a["app"].as_str().cmp(&b["app"].as_str()))
            .then_with(|| a["id"].as_str().cmp(&b["id"].as_str()))
    });
    note_links
        .sort_by(|a, b| instant(&b["from"]["created_at"]).cmp(&instant(&a["from"]["created_at"])));
    let folders_info: Map<String, Value> = folders
        .iter()
        .map(|(app, f)| {
            (
                app.clone(),
                json!({"seq": f.seq, "count": live(f).count(), "invalid": f.invalid, "conflicts": f.conflicts}),
            )
        })
        .collect();
    let migration = match catalog {
        Some(catalog) => migration_state(catalog)?,
        None => Value::Null,
    };
    Ok(json!({
        "root": root.display().to_string(),
        "items": items,
        "note_links": note_links,
        "facets": {
            "kinds": KINDS.iter().map(|k| (k.to_string(), json!(kind_counts.get(*k).copied().unwrap_or(0))))
                .chain(kind_counts.iter().filter(|(k, _)| !KINDS.contains(&k.as_str())).map(|(k, n)| (k.clone(), json!(n))))
                .collect::<Map<_, _>>(),
            "profiles": profiles,
            "projects": projects,
            "apps": apps,
        },
        "folders": folders_info,
        "migration": migration,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::volumes::test_backend::setup;

    fn items_root(home: &Path) -> PathBuf {
        home.join("items")
    }

    fn seed_legacy(home: &Path, value: Value) {
        let _lock = writer_lock(home).unwrap();
        WritableCatalog::open(home)
            .unwrap()
            .set(LEGACY_KEY, &value)
            .unwrap();
    }

    fn legacy() -> Value {
        json!({
            "https://www.youtube.com/watch?v=reference": {"url": "https://www.youtube.com/watch?v=reference",
                "title": "Referencia", "tags": "reference, music,  reference", "notes": "para el set",
                "profile": "Profile 2", "favorite": true},
            "https://example.com/plain": {"url": "https://example.com/plain"},
            "not a url": {"url": "not a url", "title": "roto"},
        })
    }

    /// A note of another app, written with its own writer: what Stalker would leave in `items/stalker/`.
    fn foreign_note(root: &Path, text: &str) -> Value {
        let writer = Writer::open(root, "stalker").unwrap();
        let mut fields = Map::new();
        fields.insert("privacy".into(), json!("personal"));
        fields.insert("profile_id".into(), json!("e64"));
        fields.insert("text".into(), json!(text));
        fields.insert("language".into(), json!("es"));
        fields.insert(
            "source".into(),
            json!({"trigger": "midi", "command": "notes.capture"}),
        );
        fields.insert(
            "files".into(),
            json!([{"role": "audio", "path": "/tmp/stalker/Notes/a/audio.m4a", "sha256": null, "bytes": 48213}]),
        );
        fields.insert(
            "body".into(),
            json!({"input": "voice", "duration_s": 6.4, "transcript": {"model": "apple-speech", "final": true}}),
        );
        writer.create("note", fields).unwrap()
    }

    #[test]
    fn migration_keeps_every_field_and_is_recorded() {
        let s = setup();
        let root = items_root(&s.home);
        seed_legacy(&s.home, legacy());
        let catalog = Catalog::open(&s.home).unwrap();
        assert_eq!(migration_state(&catalog).unwrap()["state"], "pending");
        let record = migrate(&s.home, &root).unwrap();
        assert_eq!(record["created"], 2, "{record}");
        assert_eq!(record["skipped"], json!(["not a url"]));
        let folder = nu9ve_items::read_app(&root, APP);
        assert_eq!(folder.items.len(), 2);
        assert_eq!(folder.invalid, 0);
        let links = links_by_url(&folder);
        let doc = &links["https://www.youtube.com/watch?v=reference"];
        assert_eq!(doc["kind"], "link");
        assert_eq!(doc["title"], "Referencia");
        assert_eq!(doc["tags"], json!(["reference", "music"]));
        assert_eq!(doc["text"], "para el set");
        assert_eq!(doc["body"]["browser_profile"], "Profile 2");
        assert_eq!(doc["body"]["favorite"], true);
        assert_eq!(doc["profile_id"], Value::Null);
        assert_eq!(doc["source"]["trigger"], "import");
        assert_eq!(doc["privacy"], "personal");
        let plain = &links["https://example.com/plain"];
        assert_eq!(plain["title"], Value::Null);
        assert_eq!(plain["body"]["favorite"], false);
        // Recorded, and the old key left untouched as a read-only backup.
        let catalog = Catalog::open(&s.home).unwrap();
        let stored = catalog.get(MIGRATION_KEY).unwrap().unwrap();
        assert_eq!(stored["bookmarks"]["state"], "done");
        assert_eq!(
            stored["bookmarks"]["items"]["https://example.com/plain"],
            plain["id"]
        );
        assert_eq!(catalog.get(LEGACY_KEY).unwrap().unwrap(), legacy());
        assert_eq!(migration_state(&catalog).unwrap()["state"], "done");
    }

    #[test]
    fn migration_is_idempotent_even_without_its_record() {
        let s = setup();
        let root = items_root(&s.home);
        seed_legacy(&s.home, legacy());
        migrate(&s.home, &root).unwrap();
        let again = migrate(&s.home, &root).unwrap();
        assert_eq!(again["created"], 0);
        assert_eq!(again["already"], true);
        // An interrupted run (elements written, record lost): the URLs already there are not written twice.
        {
            let _lock = writer_lock(&s.home).unwrap();
            WritableCatalog::open(&s.home)
                .unwrap()
                .set(MIGRATION_KEY, &json!({}))
                .unwrap();
        }
        let rerun = migrate(&s.home, &root).unwrap();
        assert_eq!(
            (rerun["created"].clone(), rerun["existing"].clone()),
            (json!(0), json!(2))
        );
        let folder = nu9ve_items::read_app(&root, APP);
        assert_eq!(folder.items.len(), 2);
        assert_eq!(folder.seq, 2, "nothing more was written");
    }

    #[test]
    fn saving_migrates_first_and_never_writes_the_old_key() {
        let s = setup();
        let root = items_root(&s.home);
        seed_legacy(&s.home, legacy());
        let url = "https://www.youtube.com/watch?v=reference";
        let saved = save_bookmark(&s.home, &root, &json!({"url": url})).unwrap();
        // The recapture found the migrated element and kept its classification.
        assert_eq!(saved["item"]["rev"], 2);
        assert_eq!(saved["item"]["tags"], json!(["reference", "music"]));
        assert_eq!(saved["item"]["body"]["favorite"], true);
        save_bookmark(
            &s.home,
            &root,
            &json!({"url": "https://new.example/x", "tags": "a,b", "favorite": true}),
        )
        .unwrap();
        let catalog = Catalog::open(&s.home).unwrap();
        assert_eq!(catalog.get(LEGACY_KEY).unwrap().unwrap(), legacy());
        let old = bookmarks(&root).unwrap();
        assert_eq!(old["https://new.example/x"]["tags"], "a, b");
        assert_eq!(old[url]["profile"], "Profile 2");
        assert_eq!(old.as_object().unwrap().len(), 3);
    }

    #[test]
    fn quick_entry_saves_notes_and_a_lone_url_as_a_link() {
        let s = setup();
        let root = items_root(&s.home);
        let note = save_item(
            &s.home,
            &root,
            &json!({"text": "revisar la mezcla https://example.com/mix. y luego", "tags": ["set"],
                "profile_id": "e64"}),
        )
        .unwrap();
        assert_eq!(note["saved_as"], "note");
        let doc = &note["item"];
        assert_eq!(doc["kind"], "note");
        assert_eq!(doc["body"], json!({"input": "typed"}));
        assert_eq!(doc["links"], json!(["https://example.com/mix"]));
        assert_eq!(doc["privacy"], "personal");
        assert_eq!(doc["source"]["trigger"], "ui");
        assert_eq!(doc["profile_id"], "e64");
        // Only a URL: a link, through bookmark_save (it migrates first and never repeats the URL).
        let link = save_item(
            &s.home,
            &root,
            &json!({"text": "  https://example.com/solo  "}),
        )
        .unwrap();
        assert_eq!(link["saved_as"], "link");
        assert_eq!(link["item"]["kind"], "link");
        assert_eq!(link["item"]["body"]["url"], "https://example.com/solo");
        let again =
            save_item(&s.home, &root, &json!({"text": "https://example.com/solo"})).unwrap();
        assert_eq!(again["item"]["id"], link["item"]["id"]);
        assert!(
            Catalog::open(&s.home)
                .unwrap()
                .get(MIGRATION_KEY)
                .unwrap()
                .is_some()
        );
        // A URL that is not HTTP stays a note; an idea is an idea.
        let ftp = save_item(&s.home, &root, &json!({"text": "ftp://example.com/x"})).unwrap();
        assert_eq!(ftp["item"]["kind"], "note");
        let idea = save_item(
            &s.home,
            &root,
            &json!({"text": "una escena con humo", "kind": "idea"}),
        )
        .unwrap();
        assert_eq!(idea["item"]["body"], json!({}));
        let page = inbox(None, &root, &json!({})).unwrap();
        assert_eq!(page["items"].as_array().unwrap().len(), 4);
        assert_eq!(page["note_links"][0]["url"], "https://example.com/mix");
        for bad in [
            json!({"text": "  "}),
            json!({}),
            json!({"text": "x", "kind": "link"}),
            json!({"text": "x", "profile_id": "No Válido"}),
        ] {
            assert_eq!(
                save_item(&s.home, &root, &bad).unwrap_err().code,
                "invalid_params"
            );
        }
    }

    #[test]
    fn quick_notes_are_edited_and_deleted_only_when_they_are_nuuns() {
        let s = setup();
        let root = items_root(&s.home);
        let id = save_item(&s.home, &root, &json!({"text": "primera"})).unwrap()["item"]["id"]
            .as_str()
            .unwrap()
            .to_owned();
        let edited = save_item(
            &s.home,
            &root,
            &json!({"id": id, "text": "segunda https://a.example/b", "title": "Título"}),
        )
        .unwrap();
        assert_eq!(edited["item"]["rev"], 2);
        assert_eq!(edited["item"]["text"], "segunda https://a.example/b");
        assert_eq!(edited["item"]["links"], json!(["https://a.example/b"]));
        assert_eq!(edited["item"]["title"], "Título");
        // An id alone, with a text that is a URL, edits the note: it never turns into a link.
        let url_text = save_item(
            &s.home,
            &root,
            &json!({"id": id, "text": "https://a.example/c"}),
        )
        .unwrap();
        assert_eq!(url_text["item"]["kind"], "note");
        let error = save_item(
            &s.home,
            &root,
            &json!({"id": id, "kind": "idea", "text": "x"}),
        )
        .unwrap_err();
        assert_eq!(error.code, "invalid_params");
        // Another app's note is never edited here, even with the same id.
        let foreign = foreign_note(&root, "de Stalker");
        let foreign_id = foreign["id"].as_str().unwrap();
        let error = save_item(&s.home, &root, &json!({"id": foreign_id, "text": "x"})).unwrap_err();
        assert_eq!(error.code, "not_found");
        annotate(
            &root,
            &json!({"target": {"app": APP, "id": id}, "set": {"done": true}}),
        )
        .unwrap();
        let removed = save_item(&s.home, &root, &json!({"id": id, "remove": true})).unwrap();
        assert_eq!(removed["removed"], json!(id));
        let page = inbox(None, &root, &json!({})).unwrap();
        let apps: Vec<&str> = page["items"]
            .as_array()
            .unwrap()
            .iter()
            .map(|i| i["app"].as_str().unwrap())
            .collect();
        assert_eq!(apps, ["stalker"]);
        let own = Writer::open(&root, APP).unwrap().read();
        assert_eq!(live(&own).count(), 0);
    }

    #[test]
    fn bookmark_save_updates_and_removes_link_elements() {
        let s = setup();
        let root = items_root(&s.home);
        let url = "https://www.youtube.com/watch?v=reference";
        assert_eq!(
            save_bookmark(&s.home, &root, &json!({"url": "ftp://x"}))
                .unwrap_err()
                .code,
            "invalid_params"
        );
        assert_eq!(
            save_bookmark(&s.home, &root, &json!({"url": "https://a b"}))
                .unwrap_err()
                .code,
            "invalid_params"
        );
        let first = save_bookmark(
            &s.home,
            &root,
            &json!({"url": url, "tags": "reference", "favorite": true, "profile": "Default", "profile_id": "e64"}),
        )
        .unwrap();
        let id = first["item"]["id"].as_str().unwrap().to_owned();
        save_bookmark(&s.home, &root, &json!({"url": url})).unwrap();
        let edited = save_bookmark(
            &s.home,
            &root,
            &json!({"id": id, "url": "https://youtu.be/reference", "title": "Ref", "notes": "", "profile": ""}),
        )
        .unwrap();
        assert_eq!(edited["item"]["id"], id.as_str());
        assert_eq!(edited["item"]["body"]["url"], "https://youtu.be/reference");
        assert_eq!(
            edited["item"]["links"],
            json!(["https://youtu.be/reference"])
        );
        assert_eq!(edited["item"]["tags"], json!(["reference"]));
        assert_eq!(edited["item"]["profile_id"], "e64");
        assert_eq!(edited["item"]["body"].get("browser_profile"), None);
        assert_eq!(edited["item"]["text"], Value::Null);
        let removed = save_bookmark(
            &s.home,
            &root,
            &json!({"url": "https://youtu.be/reference", "remove": true}),
        )
        .unwrap();
        assert_eq!(removed["removed"], id.as_str());
        let folder = nu9ve_items::read_app(&root, APP);
        assert_eq!(folder.items[&id]["deleted"], true);
        // §3.1: the earlier versions were purged from the log.
        let log: String = std::fs::read_dir(root.join(APP).join("log"))
            .unwrap()
            .map(|e| std::fs::read_to_string(e.unwrap().path()).unwrap())
            .collect();
        assert!(!log.contains("reference\""), "{log}");
    }

    /// Navi's receiver on this Mac (inner-core «Notas móviles», 2026-12-16): the audio first, then the same element
    /// with its text. The Bandeja shows one mobile row through both, beside a note of nüün's with the same id, never
    /// changes Navi's folder, and drops the note once Navi deletes it.
    #[test]
    fn inbox_follows_a_mobile_navi_note_without_touching_it() {
        let s = setup();
        let root = items_root(&s.home);
        let navi = Writer::open(&root, "navi").unwrap();
        let mut fields = Map::new();
        fields.insert("privacy".into(), json!("personal"));
        fields.insert("tags".into(), json!(["source:mobile"]));
        fields.insert(
            "source".into(),
            json!({"trigger": "ui", "command": "notes.capture"}),
        );
        fields.insert(
            "files".into(),
            json!([{"role": "audio", "path": "/tmp/navi/Notes/m7/audio.m4a", "sha256": null, "bytes": 2048}]),
        );
        fields.insert(
            "body".into(),
            json!({"input": "voice", "mobile_id": "6F0E", "captured_at": "2026-12-16T17:58:00Z"}),
        );
        let first = navi.create("note", fields).unwrap();
        let id = first["id"].as_str().unwrap().to_owned();
        let mobile = |answer: &Value| -> Vec<Value> {
            answer["items"]
                .as_array()
                .unwrap()
                .iter()
                .filter(|i| i["app"] == "navi")
                .cloned()
                .collect()
        };
        let before = inbox(None, &root, &json!({})).unwrap();
        let rows = mobile(&before);
        assert_eq!(rows.len(), 1, "{before}");
        assert_eq!(rows[0]["text"], Value::Null);
        assert_eq!(rows[0]["voice"], true);
        assert_eq!(rows[0]["own"], false);
        assert_eq!(rows[0]["tags"], json!(["source:mobile"]));
        assert_eq!(rows[0]["body"]["captured_at"], "2026-12-16T17:58:00Z");
        assert_eq!(rows[0]["audio"]["path"], "/tmp/navi/Notes/m7/audio.m4a");

        let mut text = Map::new();
        text.insert("text".into(), json!("Comprar cinta"));
        text.insert("language".into(), json!("es"));
        text.insert(
            "body".into(),
            json!({"input": "voice", "mobile_id": "6F0E", "captured_at": "2026-12-16T17:58:00Z",
                   "transcript": {"model": "whisper-base", "final": true}}),
        );
        navi.update(&id, text).unwrap();
        // nüün's own note with the very same id: another element, since the key is (app, id) (§5).
        let mut own = first.as_object().unwrap().clone();
        own.insert("app".into(), json!(APP));
        own.insert("seq".into(), json!(1));
        own.insert("tags".into(), json!([]));
        own.insert("text".into(), json!("Propia"));
        own.insert("files".into(), json!([]));
        own.insert("source".into(), json!({"trigger": "ui"}));
        own.insert("body".into(), json!({"input": "typed"}));
        assert_eq!(
            nu9ve_items::value_problem(&Value::Object(own.clone())),
            None
        );
        let own_log = root.join(APP).join("log");
        std::fs::create_dir_all(&own_log).unwrap();
        let month = &first["updated_at"].as_str().unwrap()[..7];
        std::fs::write(
            own_log.join(format!("{month}.ndjson")),
            serde_json::to_string(&Value::Object(own)).unwrap() + "\n",
        )
        .unwrap();
        let on_disk = |dir: &Path| -> BTreeMap<String, Vec<u8>> {
            walkdir(dir)
                .into_iter()
                .map(|p| (p.display().to_string(), std::fs::read(&p).unwrap()))
                .collect()
        };
        let navi_before = on_disk(&root.join("navi"));

        let after = inbox(None, &root, &json!({})).unwrap();
        let rows = mobile(&after);
        assert_eq!(rows.len(), 1, "one row through both versions: {after}");
        assert_eq!(rows[0]["text"], "Comprar cinta");
        assert_eq!(rows[0]["rev"], 2);
        assert_eq!(rows[0]["transcript"]["final"], true);
        let same_id: Vec<&Value> = after["items"]
            .as_array()
            .unwrap()
            .iter()
            .filter(|i| i["id"] == id.as_str())
            .collect();
        assert_eq!(same_id.len(), 2, "{after}");
        assert!(same_id.iter().any(|i| i["app"] == APP && i["own"] == true));
        // Reading again, with no notice in between, gives the same answer and leaves Navi's files as they were.
        assert_eq!(
            inbox(None, &root, &json!({})).unwrap()["items"],
            after["items"]
        );
        assert_eq!(on_disk(&root.join("navi")), navi_before);
        // Searching finds it by its words; filtering by kind keeps it.
        assert_eq!(
            mobile(&inbox(None, &root, &json!({"q": "cinta"})).unwrap()).len(),
            1
        );
        assert_eq!(
            mobile(&inbox(None, &root, &json!({"kind": "note"})).unwrap()).len(),
            1
        );

        navi.delete(&id).unwrap();
        let gone = inbox(None, &root, &json!({})).unwrap();
        assert!(mobile(&gone).is_empty(), "{gone}");
        assert_eq!(gone["items"].as_array().unwrap().len(), 1);
    }

    fn walkdir(dir: &Path) -> Vec<PathBuf> {
        let mut out = Vec::new();
        for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
            let path = entry.path();
            if path.is_dir() {
                out.extend(walkdir(&path));
            } else if path.file_name().is_some_and(|n| n != "writer.lock") {
                out.push(path);
            }
        }
        out.sort();
        out
    }

    #[test]
    fn inbox_joins_folders_by_app_and_id_and_shows_note_links() {
        let s = setup();
        let root = items_root(&s.home);
        let note = foreign_note(
            &root,
            "Mira https://example.com/clip, y también https://youtu.be/abc).",
        );
        save_bookmark(
            &s.home,
            &root,
            &json!({"url": "https://youtu.be/abc", "title": "Saved"}),
        )
        .unwrap();
        let idea = Writer::open(&root, "nove").unwrap();
        let mut fields = Map::new();
        fields.insert("privacy".into(), json!("personal"));
        fields.insert("title".into(), json!("Escena nueva"));
        fields.insert("body".into(), json!({}));
        idea.create("idea", fields).unwrap();
        // Something in the root that is not an app folder is skipped.
        std::fs::create_dir_all(root.join("Not An App")).unwrap();
        let all = inbox(None, &root, &json!({})).unwrap();
        assert_eq!(all["items"].as_array().unwrap().len(), 3, "{all}");
        assert_eq!(all["facets"]["kinds"]["note"], 1);
        assert_eq!(all["facets"]["apps"], json!(["nove", "nuun", "stalker"]));
        assert_eq!(all["facets"]["profiles"], json!(["e64"]));
        let voice = all["items"]
            .as_array()
            .unwrap()
            .iter()
            .find(|i| i["kind"] == "note")
            .unwrap();
        assert_eq!(voice["own"], false);
        assert_eq!(voice["voice"], true);
        assert_eq!(voice["source"]["trigger"], "midi");
        assert_eq!(voice["audio"]["path"], "/tmp/stalker/Notes/a/audio.m4a");
        assert_eq!(voice["transcript"]["model"], "apple-speech");
        let links = inbox(None, &root, &json!({"kind": "link"})).unwrap();
        assert_eq!(links["items"].as_array().unwrap().len(), 1);
        let from_notes = links["note_links"].as_array().unwrap();
        assert_eq!(
            from_notes
                .iter()
                .map(|l| l["url"].as_str().unwrap())
                .collect::<Vec<_>>(),
            ["https://example.com/clip", "https://youtu.be/abc"]
        );
        assert_eq!(from_notes[0]["from"]["id"], note["id"]);
        assert_eq!(from_notes[0]["from"]["app"], "stalker");
        assert_eq!(from_notes[0]["saved"], Value::Null);
        assert!(
            from_notes[1]["saved"].is_string(),
            "the second is already one of nüün's links"
        );
        let profile = inbox(None, &root, &json!({"profile": "e64"})).unwrap();
        assert_eq!(profile["items"].as_array().unwrap().len(), 1);
        let none = inbox(None, &root, &json!({"profile": ""})).unwrap();
        assert_eq!(none["items"].as_array().unwrap().len(), 2);
        let search = inbox(None, &root, &json!({"q": "ESCENA"})).unwrap();
        assert_eq!(search["items"][0]["kind"], "idea");
        assert_eq!(search["items"].as_array().unwrap().len(), 1);
        let kinds = inbox(None, &root, &json!({"kind": ["idea", "note"]})).unwrap();
        assert_eq!(kinds["items"].as_array().unwrap().len(), 2);
        // Another app reusing the id of one of nüün's links stays a separate element (§5: the key is `(app, id)`).
        let mut copy = links["items"][0]["body"].clone();
        copy["url"] = json!("https://other.example/same-id");
        let line = json!({"contract": "nu9ve-items/1", "id": links["items"][0]["id"], "app": "other", "kind": "link",
            "rev": 1, "seq": 1, "created_at": "2026-12-13T10:00:00Z", "updated_at": "2026-12-13T10:00:00Z",
            "deleted": false, "privacy": "personal", "body": copy});
        std::fs::create_dir_all(root.join("other/log")).unwrap();
        std::fs::write(root.join("other/log/2026-12.ndjson"), format!("{line}\n")).unwrap();
        let both = inbox(None, &root, &json!({"kind": "link"})).unwrap();
        let both = both["items"].as_array().unwrap();
        assert_eq!(both.len(), 2);
        assert_eq!(both[0]["id"], both[1]["id"]);
        assert_ne!(both[0]["app"], both[1]["app"]);
    }

    #[test]
    fn annotations_are_nuuns_own_and_never_edit_the_other_app() {
        let s = setup();
        let root = items_root(&s.home);
        let note = foreign_note(&root, "una nota");
        let id = note["id"].as_str().unwrap();
        let before = std::fs::read(root.join("stalker").join("index.json")).unwrap();
        let target = json!({"app": "stalker", "id": id});
        let done = annotate(
            &root,
            &json!({"target": target, "set": {"done": true, "tags_add": ["revisar"]}}),
        )
        .unwrap();
        assert_eq!(done["item"]["done"], true);
        assert_eq!(done["item"]["tags"], json!(["revisar"]));
        let moved = annotate(
            &root,
            &json!({"target": target, "set": {"project": "Terra", "tags_add": "voz"}}),
        )
        .unwrap();
        assert_eq!(moved["item"]["project"], "Terra");
        assert_eq!(moved["item"]["done"], true, "an earlier key stays");
        assert_eq!(moved["item"]["tags"], json!(["revisar", "voz"]));
        let untagged = annotate(
            &root,
            &json!({"target": target, "set": {"tags_remove": ["revisar"]}}),
        )
        .unwrap();
        assert_eq!(untagged["item"]["tags"], json!(["voz"]));
        // One annotation of nüün's, updated each time, with exactly one `annotates`.
        let own = nu9ve_items::read_app(&root, APP);
        let notes: Vec<&Value> = live(&own).filter(|d| d["kind"] == "annotation").collect();
        assert_eq!(notes.len(), 1);
        assert_eq!(notes[0]["rev"], 3);
        assert_eq!(
            notes[0]["refs"],
            json!([{"rel": "annotates", "target": {"app": "stalker", "kind": "note", "id": id}}])
        );
        assert_eq!(notes[0]["body"]["set"]["tags_remove"], json!(["revisar"]));
        assert_eq!(untagged["item"]["annotation"], notes[0]["id"]);
        // The other app's folder is byte for byte what it wrote.
        assert_eq!(
            std::fs::read(root.join("stalker").join("index.json")).unwrap(),
            before
        );
        // Filters see the view.
        assert_eq!(
            inbox(None, &root, &json!({"project": "Terra"})).unwrap()["items"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
        assert_eq!(
            inbox(None, &root, &json!({"done": false})).unwrap()["items"]
                .as_array()
                .unwrap()
                .len(),
            0
        );
        // Only nüün's own elements can be deleted; an unknown element cannot be annotated.
        assert_eq!(
            delete(&root, &json!({"app": "stalker", "id": id}))
                .unwrap_err()
                .code,
            "not_owner"
        );
        assert_eq!(
            annotate(
                &root,
                &json!({"target": {"app": "stalker", "id": "nope"}, "set": {"done": true}})
            )
            .unwrap_err()
            .code,
            "not_found"
        );
        assert_eq!(
            annotate(&root, &json!({"target": target, "set": {"color": "red"}}))
                .unwrap_err()
                .code,
            "invalid_params"
        );
    }

    #[test]
    fn deleting_an_own_link_drops_its_annotation_and_downloads_take_an_element() {
        let s = setup();
        let root = items_root(&s.home);
        let saved = save_bookmark(
            &s.home,
            &root,
            &json!({"url": "https://soundcloud.com/a/b"}),
        )
        .unwrap();
        let id = saved["item"]["id"].as_str().unwrap().to_owned();
        annotate(
            &root,
            &json!({"target": {"app": APP, "id": id}, "set": {"done": true}}),
        )
        .unwrap();
        let params = download_params(
            &root,
            &json!({"item": {"app": APP, "id": id}, "kind": "audio"}),
        )
        .unwrap();
        assert_eq!(params["url"], "https://soundcloud.com/a/b");
        assert_eq!(
            download_params(
                &root,
                &json!({"item": {"app": APP, "id": id}, "url": "https://other.example"})
            )
            .unwrap_err()
            .code,
            "invalid_params"
        );
        let note = foreign_note(&root, "escucha https://soundcloud.com/c/d");
        let kept = save_bookmark(
            &s.home,
            &root,
            &json!({"url": "https://soundcloud.com/c/d", "from": {"app": "stalker", "kind": "note", "id": note["id"]}}),
        )
        .unwrap();
        assert_eq!(
            kept["item"]["refs"],
            json!([{"rel": "derived_from", "target": {"app": "stalker", "kind": "note", "id": note["id"]}}])
        );
        let from_note = download_params(
            &root,
            &json!({"item": {"app": "stalker", "id": note["id"]}}),
        )
        .unwrap();
        assert_eq!(from_note["url"], "https://soundcloud.com/c/d");
        delete(&root, &json!({"id": id})).unwrap();
        let own = nu9ve_items::read_app(&root, APP);
        let left: Vec<&Value> = live(&own).collect();
        assert_eq!(left.len(), 1, "the link and its annotation are gone");
        assert_eq!(left[0]["id"], kept["item"]["id"]);
        let links = inbox(None, &root, &json!({"kind": "link"})).unwrap();
        assert_eq!(links["items"].as_array().unwrap().len(), 1);
        assert_eq!(links["note_links"][0]["saved"], kept["item"]["id"]);
    }

    #[test]
    fn urls_are_found_in_text_without_trailing_punctuation() {
        assert_eq!(
            urls_in_text("Ver HTTPS://a.example/x. y (https://b.example/y) «http://c.example»"),
            [
                "HTTPS://a.example/x",
                "https://b.example/y",
                "http://c.example"
            ]
        );
        assert!(urls_in_text("sin enlaces: https:// nada").is_empty());
    }

    #[test]
    fn qa_roots_never_reach_the_persons_folder() {
        let home = Path::new("/tmp/nuun-state");
        if std::env::var_os("NU9VE_ITEMS_DIR").is_none() {
            assert_eq!(
                root(home, true).unwrap(),
                home.join("Library/Application Support/nu9ve/items")
            );
        }
    }

    /// A space id and two devices, as the agent writes their replicas (§1.1).
    const SPACE: &str = "k7q2m9x4b8c1d5f6g0h3j7n2p4";
    const PHONE: &str = "8a1f2b3c-4d5e-4f60-8a71-b2c3d4e5f607";
    const OTHER_MAC: &str = "1b2c3d4e-5f60-4a71-8b82-c3d4e5f60718";

    fn remote_note(
        app: &str,
        device: &str,
        id: &str,
        rev: u64,
        seq: u64,
        text: &str,
        deleted: bool,
    ) -> Value {
        if deleted {
            // §2.1: a deleted version keeps no content.
            return json!({"contract": "nu9ve-items/1", "id": id, "app": app, "kind": "note", "rev": rev,
                          "seq": seq, "created_at": "2026-12-16T18:02:11Z",
                          "updated_at": format!("2026-12-16T18:1{rev}:11Z"), "device_id": device, "deleted": true,
                          "privacy": "personal", "title": null, "text": null, "tags": [], "links": [], "files": [],
                          "refs": [], "body": {}});
        }
        json!({"contract": "nu9ve-items/1", "id": id, "app": app, "kind": "note", "rev": rev, "seq": seq,
               "created_at": "2026-12-16T18:02:11Z", "updated_at": format!("2026-12-16T18:1{rev}:11Z"),
               "device_id": device, "deleted": deleted, "privacy": "personal", "text": text,
               "tags": ["source:mobile"], "body": {"input": "typed", "captured_at": "2026-12-16T18:02:00Z"}})
    }

    fn snapshot(dir: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
        let mut out = BTreeMap::new();
        let mut stack = vec![dir.to_path_buf()];
        while let Some(d) = stack.pop() {
            for entry in std::fs::read_dir(&d).unwrap().flatten() {
                let path = entry.path();
                if path.is_dir() {
                    stack.push(path);
                } else {
                    out.insert(path.clone(), std::fs::read(&path).unwrap());
                }
            }
        }
        out
    }

    #[test]
    fn inbox_joins_notes_from_other_devices_read_only() {
        let s = setup();
        let root = items_root(&s.home);
        let phone_info = json!({"key_thumbprint": "Xv3c0aW9e6mJ2bq8T5rUoYzN1hK4pLs7dFgQwE0iMnA",
                                "name": "iPhone", "platform": "ios"});
        let mac_info = json!({"key_thumbprint": "Yw4d1bX0f7nK3cr9U6sVpZaO2iL5qMt8eGhRxF1jNoB",
                              "name": "M1", "platform": "macos"});
        let cursor = Map::new();
        let a = "3f1c9a2e-7b4d-4e8f-9a1b-2c3d4e5f6a7b";
        let b = "7e6d5c4b-3a29-4180-9f7e-6d5c4b3a2918";
        let phone = nu9ve_items::ReplicaWriter::open(&root, SPACE, PHONE, "navi").unwrap();
        phone
            .apply(
                &[remote_note(
                    "navi",
                    PHONE,
                    a,
                    1,
                    1,
                    "Comprar cuerdas",
                    false,
                )],
                &phone_info,
                &cursor,
            )
            .unwrap();
        let mac = nu9ve_items::ReplicaWriter::open(&root, SPACE, OTHER_MAC, APP).unwrap();
        mac.apply(
            &[remote_note(APP, OTHER_MAC, b, 1, 1, "Desde la M1", false)],
            &mac_info,
            &cursor,
        )
        .unwrap();
        // nüün's own note on this Mac, beside the replicas.
        let mine = save_item(&s.home, &root, &json!({"text": "Propia"})).unwrap();
        let mine_id = mine["item"]["id"].as_str().unwrap().to_owned();

        let rows = |answer: &Value| -> Vec<Value> { answer["items"].as_array().unwrap().clone() };
        let find = |answer: &Value, app: &str, id: &str| -> Option<Value> {
            rows(answer)
                .into_iter()
                .find(|i| i["app"] == app && i["id"] == id)
        };
        let first = inbox(None, &root, &json!({})).unwrap();
        let note = find(&first, "navi", a).expect("the phone's note");
        assert_eq!(note["text"], "Comprar cuerdas");
        assert_eq!(note["own"], false);
        assert_eq!(note["tags"], json!(["source:mobile"]));
        assert_eq!(
            note["remote"],
            json!({"space_id": SPACE, "device_id": PHONE, "name": "iPhone", "platform": "ios"})
        );
        // A nüün note from another Mac is nüün's kind but read only here.
        let other = find(&first, APP, b).expect("the other Mac's note");
        assert_eq!(other["own"], false);
        assert_eq!(other["remote"]["name"], "M1");
        let own = find(&first, APP, &mine_id).expect("this Mac's note");
        assert_eq!(
            (own["own"].clone(), own["remote"].clone()),
            (json!(true), Value::Null)
        );
        assert_eq!(first["facets"]["apps"], json!(["navi", APP]));

        // Neither the edit nor the delete of nüün reaches another device's element.
        let replicas = root.join("_remote");
        let before = snapshot(&replicas);
        assert!(save_item(&s.home, &root, &json!({"id": b, "text": "otra"})).is_err());
        assert!(delete(&root, &json!({"id": b})).is_err());
        // An annotation is nüün's and lives in nüün's folder.
        annotate(
            &root,
            &json!({"target": {"app": "navi", "id": a}, "set": {"done": true}}),
        )
        .unwrap();
        assert_eq!(snapshot(&replicas), before);
        let annotated = inbox(None, &root, &json!({})).unwrap();
        assert_eq!(find(&annotated, "navi", a).unwrap()["done"], true);

        // The phone edits the note, then deletes it: one row with the new text, then none.
        phone
            .apply(
                &[remote_note(
                    "navi",
                    PHONE,
                    a,
                    2,
                    2,
                    "Comprar cuerdas y cejilla",
                    false,
                )],
                &phone_info,
                &cursor,
            )
            .unwrap();
        let edited = inbox(None, &root, &json!({})).unwrap();
        let navi_rows: Vec<Value> = rows(&edited)
            .into_iter()
            .filter(|i| i["app"] == "navi")
            .collect();
        assert_eq!(navi_rows.len(), 1, "{edited}");
        assert_eq!(navi_rows[0]["text"], "Comprar cuerdas y cejilla");
        phone
            .apply(
                &[remote_note("navi", PHONE, a, 3, 3, "", true)],
                &phone_info,
                &cursor,
            )
            .unwrap();
        let gone = inbox(None, &root, &json!({})).unwrap();
        assert!(find(&gone, "navi", a).is_none(), "{gone}");
        assert!(find(&gone, APP, &mine_id).is_some());
    }
}
