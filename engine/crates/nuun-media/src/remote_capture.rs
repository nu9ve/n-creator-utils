//! Stalker de otra Mac (docs/features/stalker-other-mac.md, E2): the Mac that records offers its finished Stalker
//! sessions on the channel between agents (nu9ve-link-v1), and the Mac with MEDIA plans and copies them like a
//! local session.
//!
//! - **Offer** (the M4): one `link_offer` per finished session not archived here, rooted at its Stalker library,
//!   with the bundle's files under `<bundle>.stalker/…` exactly as the local scan names them. It expires on its own
//!   and is published again when it gets old or a file changed; an offer for a session that is gone is withdrawn.
//! - **See** (the M1): the offers of each paired Mac, described from their manifest (fetched over the channel and
//!   checked against the sender's SHA-256). Everything that comes from the other Mac is data of that Mac.
//! - **Plan** (the M1): the same planner as a local Stalker session (planner.rs `build_remote`), with the offer
//!   instead of a scan: names and folders come from the manifest, so they are the ones a local session would get.
//!   The plan freezes the offer (paths, bytes, dates) and its `origin` (device, offer, session, `manifest_sha256`,
//!   and the person's choice, `move` or `copy`) in its digest.
//!
//! The copy, its receipt and the signed record in the exchange are transfer.rs. Freeing the original on the other
//! Mac (Mover) is E3: nothing here deletes anything anywhere.

use crate::catalog::Catalog;
use crate::link::{self, APP, Agent};
use crate::rules::relative;
use crate::stalker_manifest::Archived;
use nu9ve_json::{Error, Result, digest, require};
use serde_json::{Map, Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};

/// How long an offer lives: a weekend with the M1 off still finds it. Published again with less than half left.
pub const OFFER_TTL: u64 = 3 * 86_400;
const REFRESH_BELOW: i64 = (OFFER_TTL / 2) as i64;
const MANIFEST_MAX: u64 = 1024 * 1024;
/// The plan's `source` for an offer: never a local path, so nothing local is ever read or cleaned as the source.
pub const SCHEME: &str = "nu9ve-link://";

fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or_default()
}

fn now_secs() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or_default()
}

/// Days since 1970-01-01 of a civil date (proleptic Gregorian).
fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

/// `2026-12-18T10:00:00[.fraction]Z` (the offers' `modified`, `expires_at`) as nanoseconds since the epoch.
pub fn rfc3339_ns(value: &str) -> Option<i64> {
    let b = value.as_bytes();
    if b.len() < 20 || b[4] != b'-' || b[7] != b'-' || b[10] != b'T' || !value.ends_with('Z') {
        return None;
    }
    let num = |r: std::ops::Range<usize>| value.get(r)?.parse::<i64>().ok();
    let (y, mo, d, h, mi, s) = (
        num(0..4)?,
        num(5..7)?,
        num(8..10)?,
        num(11..13)?,
        num(14..16)?,
        num(17..19)?,
    );
    if !(1..=12).contains(&mo) || !(1..=31).contains(&d) || h > 23 || mi > 59 || s > 60 {
        return None;
    }
    let rest = &value[19..value.len() - 1];
    let nanos = match rest.strip_prefix('.') {
        None if rest.is_empty() => 0,
        Some(f) if (1..=9).contains(&f.len()) && f.bytes().all(|c| c.is_ascii_digit()) => {
            format!("{f:0<9}").parse::<i64>().ok()?
        }
        _ => return None,
    };
    let secs = days_from_civil(y, mo, d) * 86_400 + h * 3600 + mi * 60 + s;
    secs.checked_mul(1_000_000_000)?.checked_add(nanos)
}

// ---- the M4: offer --------------------------------------------------------------------------------------------

/// Where a session's offer is rooted and what its bundle is called there.
fn offer_place(session: &Value) -> Option<(PathBuf, String)> {
    let bundle = PathBuf::from(text(session, "path"));
    let name = bundle.file_name()?.to_string_lossy().into_owned();
    let root = PathBuf::from(text(session, "root"));
    if root == bundle {
        // The library chosen is itself a bundle: the offer is rooted at its folder.
        return Some((bundle.parent()?.to_path_buf(), name));
    }
    (bundle.parent() == Some(root.as_path())).then_some((root, name))
}

/// The files of one finished bundle as the offer lists them: what the local scan would ingest, under `<bundle>/`.
fn bundle_files(root: &Path, bundle: &str) -> Result<Vec<String>> {
    let found = crate::scan::scan(&root.join(bundle), true, true, false)?;
    require(
        found.skipped.is_empty() && found.bundles.contains_key("."),
        "active_capture",
        "Stalker session is not completed",
    )?;
    let mut paths: Vec<String> = found
        .files
        .iter()
        .map(|f| format!("{bundle}/{}", text(f, "path")))
        .collect();
    paths.sort();
    Ok(paths)
}

/// Whether a published offer still serves these files as they are now, for long enough.
fn still_good(offer: &Value, root: &Path, paths: &[String], now: i64) -> bool {
    let Some(files) = offer["files"].as_array() else {
        return false;
    };
    let listed: Vec<&str> = files.iter().map(|f| text(f, "path")).collect();
    let mut sorted = listed.clone();
    sorted.sort_unstable();
    if sorted != paths.iter().map(String::as_str).collect::<Vec<_>>() {
        return false;
    }
    let left = rfc3339_ns(text(offer, "expires_at")).map(|ns| ns / 1_000_000_000 - now);
    if left.is_none_or(|left| left < REFRESH_BELOW) {
        return false;
    }
    let Ok(resolved) = nu9ve_link::resolve_root(root) else {
        return false;
    };
    files
        .iter()
        .all(|f| nu9ve_link::check_offered(&resolved, f).is_ok())
}

/// The `capture_offers_publish` method: offer every finished session of this Mac's Stalker libraries that is not
/// archived here, through the local agent; withdraw nüün's offers of sessions that are gone or changed.
pub fn publish(catalog: &Catalog, params: &Value) -> Result<Value> {
    if let Some(unexpected) = params
        .as_object()
        .and_then(|p| p.keys().find(|k| k.as_str() != "override"))
    {
        return Err(Error::new(
            "invalid_params",
            format!("Unexpected parameter: {unexpected}"),
        ));
    }
    let libraries = crate::captures::capture_libraries(catalog, params)?;
    link::agent(|agent| publish_with(agent, &libraries))
}

pub(crate) fn publish_with(agent: &dyn Agent, libraries: &Value) -> Result<Value> {
    let now = now_secs();
    let mine: Vec<Value> = agent.call("link_offers", json!({"app": APP}))?["offers"]
        .as_array()
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .filter(|o| o["app"] == APP)
        .collect();
    let mut keep: BTreeSet<String> = BTreeSet::new();
    let (mut published, mut kept, mut problems) = (Vec::new(), 0usize, Vec::new());
    for session in libraries["pending"].as_array().into_iter().flatten() {
        let Some((root, bundle)) = offer_place(session) else {
            continue;
        };
        let paths = match bundle_files(&root, &bundle) {
            Ok(paths) if !paths.is_empty() => paths,
            Ok(_) => continue,
            Err(e) => {
                problems.push(json!({"session": bundle, "code": e.code, "message": e.message}));
                continue;
            }
        };
        let root_text = root.display().to_string();
        let resolved = nu9ve_link::resolve_root(&root)
            .map(|r| r.display().to_string())
            .unwrap_or_default();
        let same_place = |o: &Value| {
            (o["root"] == json!(root_text) || o["root"] == json!(resolved))
                && o["files"].as_array().is_some_and(|files| {
                    files
                        .iter()
                        .all(|f| text(f, "path").starts_with(&format!("{bundle}/")))
                })
        };
        if let Some(good) = mine
            .iter()
            .find(|o| same_place(o) && still_good(o, &root, &paths, now))
        {
            keep.insert(text(good, "offer_id").to_owned());
            kept += 1;
            continue;
        }
        let files: Vec<Value> = paths.iter().map(|p| json!({"path": p})).collect();
        match agent.call(
            "link_offer",
            json!({"app": APP, "root": root_text, "files": files, "expires_in": OFFER_TTL}),
        ) {
            Ok(offer) => {
                keep.insert(text(&offer, "offer_id").to_owned());
                published.push(
                    json!({"session_id": session["session_id"], "bundle": bundle,
                    "offer_id": offer["offer_id"], "expires_at": offer["expires_at"]}),
                );
            }
            Err(e) => {
                problems.push(json!({"session": bundle, "code": e.code, "message": e.message}))
            }
        }
    }
    let mut withdrawn = 0usize;
    for offer in &mine {
        let id = text(offer, "offer_id");
        if !keep.contains(id) && agent.call("link_withdraw", json!({"offer_id": id})).is_ok() {
            withdrawn += 1;
        }
    }
    Ok(json!({"published": published, "kept": kept, "withdrawn": withdrawn, "problems": problems}))
}

// ---- the M1: see ----------------------------------------------------------------------------------------------

/// A Stalker session offered by another Mac: its bundle, its manifest and the files of the offer.
#[derive(Clone, Debug)]
pub struct Offered {
    pub device_id: String,
    pub device_name: String,
    pub offer: Value,
    pub bundle: String,
    pub manifest: Value,
    pub manifest_sha256: String,
}

/// The one bundle of an offer: every path is `<name>.stalker/…` with the same name, and its manifest is listed.
fn offer_bundle(offer: &Value) -> Result<String> {
    let invalid = || {
        Error::new(
            "invalid_offer",
            "The other Mac's offer is not one Stalker session",
        )
    };
    let files = offer["files"].as_array().ok_or_else(invalid)?;
    let mut names = BTreeSet::new();
    for file in files {
        let path = text(file, "path");
        let (first, _) = path.split_once('/').ok_or_else(invalid)?;
        names.insert(first.to_owned());
    }
    require(names.len() == 1, "invalid_offer", "One session per offer")?;
    let bundle = names.into_iter().next().ok_or_else(invalid)?;
    require(
        bundle.to_lowercase().ends_with(".stalker") && relative(&bundle).is_ok(),
        "invalid_offer",
        "The offer is not a Stalker bundle",
    )?;
    let manifest = format!("{bundle}/manifest.json");
    require(
        files.iter().any(|f| text(f, "path") == manifest),
        "invalid_offer",
        "The offer has no Stalker manifest",
    )?;
    Ok(bundle)
}

/// The manifest checks of the local scan (scan.rs `visit`) against the offered files instead of the disk.
fn check_manifest(manifest: &Value, bundle: &str, listed: &BTreeSet<String>) -> Result<()> {
    require(
        manifest.is_object(),
        "invalid_bundle",
        "Invalid Stalker manifest",
    )?;
    require(
        manifest["status"] == "completed",
        "active_capture",
        "Stalker session is not completed",
    )?;
    let version_ok = manifest["schemaVersion"]
        .as_i64()
        .is_some_and(|v| (1..=3).contains(&v))
        && !manifest["schemaVersion"].is_f64();
    require(
        manifest["producer"] == "stalker" && version_ok,
        "unsupported_bundle",
        "Unsupported Stalker producer/version",
    )?;
    require(
        manifest["sessionID"]
            .as_str()
            .and_then(crate::captures::python_uuid)
            .is_some(),
        "invalid_bundle",
        "Invalid Stalker session ID",
    )?;
    let tracks = manifest["tracks"].as_array().filter(|t| !t.is_empty());
    require(tracks.is_some(), "invalid_bundle", "Stalker tracks missing")?;
    let member = |rel: &str| -> Result<()> {
        let rel = relative(rel)?;
        require(
            listed.contains(&format!("{bundle}/{rel}")),
            "invalid_offer",
            format!("Stalker bundle member not offered: {rel}"),
        )
    };
    for track in tracks.into_iter().flatten() {
        let rel = track["relativePath"]
            .as_str()
            .ok_or_else(|| Error::new("invalid_bundle", "Invalid track"))?;
        member(rel)?;
    }
    for key in ["voice", "events", "highlights"] {
        let output = &manifest["outputs"][key];
        if crate::volumes::truthy(output) {
            member(
                output
                    .as_str()
                    .ok_or_else(|| Error::new("unsafe_path", "Invalid Stalker output path"))?,
            )?;
        }
    }
    Ok(())
}

/// Reads one offer of `device`: its bundle and its manifest over the channel, checked like a local bundle.
pub fn read_offer(agent: &dyn Agent, device: &str, name: &str, offer: &Value) -> Result<Offered> {
    let bundle = offer_bundle(offer)?;
    let offer_id = text(offer, "offer_id");
    let (bytes, sha) = link::fetch_small(
        agent,
        device,
        offer_id,
        &format!("{bundle}/manifest.json"),
        MANIFEST_MAX,
    )?;
    let manifest: Value = serde_json::from_slice(&bytes)
        .map_err(|_| Error::new("invalid_bundle", "Invalid Stalker manifest"))?;
    let listed: BTreeSet<String> = offer["files"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|f| text(f, "path").to_owned())
        .collect();
    check_manifest(&manifest, &bundle, &listed)?;
    Ok(Offered {
        device_id: device.to_owned(),
        device_name: name.to_owned(),
        offer: offer.clone(),
        bundle,
        manifest,
        manifest_sha256: sha,
    })
}

/// A name another Mac gave itself: one line, at most 64 characters.
fn shown_name(value: &Value) -> String {
    value
        .as_str()
        .unwrap_or_default()
        .chars()
        .filter(|c| !c.is_control())
        .take(64)
        .collect()
}

/// `done`: what this Mac's catalog has archived (`sessions`: verified and indexed).
fn describe(found: &Offered, done: &Archived) -> Result<Value> {
    let manifest = &found.manifest;
    let session = manifest["sessionID"]
        .as_str()
        .and_then(crate::captures::python_uuid)
        .unwrap_or_default();
    let manifest_digest = digest(manifest);
    let files = found.offer["files"].as_array().cloned().unwrap_or_default();
    let bytes: u64 = files.iter().filter_map(|f| f["bytes"].as_u64()).sum();
    let oldest = files
        .iter()
        .filter_map(|f| rfc3339_ns(text(f, "modified")))
        .min()
        .unwrap_or_default();
    let (created_local, seconds) = crate::captures::stalker_facts(manifest, oldest);
    let tracks = manifest["tracks"].as_array().map_or(0, Vec::len);
    // The video a person looks at to know what this is: the one a local session shows (`preview_path`), as the
    // offer names it, with its size. The app plays it from the other Mac without copying it.
    let video = crate::captures::preview_track_path(manifest);
    let video = files
        .iter()
        .find(|f| !video.is_empty() && text(f, "path") == format!("{}/{video}", found.bundle));
    let imported = done.has(&session, &manifest_digest, || {
        Some(found.manifest_sha256.clone())
    })?;
    Ok(json!({
        "offer_id": found.offer["offer_id"], "bundle": found.bundle, "session_id": session,
        "manifest_digest": manifest_digest, "manifest_sha256": found.manifest_sha256,
        "title_untrusted": manifest["title"].as_str().map(|t| t.chars().take(200).collect::<String>()),
        "project_hint_untrusted": crate::captures::project_hint(manifest),
        "created_at": manifest.get("createdAt").cloned().unwrap_or(Value::Null),
        "created_at_local": created_local, "duration_seconds": seconds, "track_count": tracks,
        "preview_path": video.map_or("", |f| text(f, "path")),
        "preview_bytes": video.and_then(|f| f["bytes"].as_u64()).unwrap_or(0),
        "files": files.len(), "bytes": bytes, "expires_at": found.offer["expires_at"],
        "imported": imported,
    }))
}

/// The `remote_captures` method: what each paired Mac offers to nüün, and whether it is online.
pub fn remote_captures(catalog: &Catalog) -> Result<Value> {
    let done = Archived::load(catalog)?;
    link::agent(|agent| remote_captures_with(agent, &done))
}

fn remote_captures_with(agent: &dyn Agent, done: &Archived) -> Result<Value> {
    let peers = agent.call("link_peers", json!({}))?;
    let mut devices = Vec::new();
    for peer in peers["peers"].as_array().into_iter().flatten() {
        let device = text(peer, "device_id").to_owned();
        if peer["address"].is_null() {
            devices.push(
                json!({"device_id": device, "online": false, "reason": "no_address",
                "sessions": []}),
            );
            continue;
        }
        match link::remote_offers(agent, &device) {
            Err(e) => devices.push(
                json!({"device_id": device, "online": false, "reason": e.code, "sessions": []}),
            ),
            Ok((hello, offers)) => {
                let name = shown_name(&hello["name"]);
                let mut sessions = Vec::new();
                let mut problems = Vec::new();
                for offer in &offers {
                    match read_offer(agent, &device, &name, offer) {
                        Ok(found) => sessions.push(describe(&found, done)?),
                        Err(e) => problems.push(
                            json!({"offer_id": offer["offer_id"], "code": e.code, "message": e.message}),
                        ),
                    }
                }
                sessions.sort_by(|a, b| text(b, "created_at").cmp(text(a, "created_at")));
                let pending = sessions.iter().filter(|s| s["imported"] == false).count();
                let bytes: u64 = sessions
                    .iter()
                    .filter(|s| s["imported"] == false)
                    .filter_map(|s| s["bytes"].as_u64())
                    .sum();
                devices.push(json!({"device_id": device, "name_untrusted": name, "online": true,
                    "pending": pending, "pending_bytes": bytes, "sessions": sessions, "problems": problems}));
            }
        }
    }
    Ok(json!({"devices": devices}))
}

// ---- the M1: plan ---------------------------------------------------------------------------------------------

/// What the planner takes instead of a scan for an offered session (planner.rs `build_remote`).
pub struct RemoteSource {
    pub source: String,
    pub source_name: String,
    pub origin: Value,
    pub files: Vec<Value>,
    pub bundles: Map<String, Value>,
    pub manifests: Map<String, Value>,
    /// SHA-256 of each bundle's `manifest.json` as offered.
    pub manifest_shas: BTreeMap<String, String>,
}

/// The scan of an offered session: the offer's files with their bytes and dates, in one Stalker bundle.
pub fn remote_source(found: &Offered, mode: &str) -> Result<RemoteSource> {
    let offer_id = text(&found.offer, "offer_id");
    let session = found.manifest["sessionID"]
        .as_str()
        .and_then(crate::captures::python_uuid)
        .ok_or_else(|| Error::new("invalid_bundle", "Invalid Stalker session ID"))?;
    let mut files = Vec::new();
    for file in found.offer["files"].as_array().into_iter().flatten() {
        let path = relative(text(file, "path"))?.to_owned();
        let name = path.rsplit('/').next().unwrap_or_default();
        if crate::scan::finder_noise(name) {
            continue;
        }
        let mtime_ns = rfc3339_ns(text(file, "modified"))
            .ok_or_else(|| Error::new("invalid_offer", "Invalid file date in the offer"))?;
        files.push(json!({"path": path,
            "stamp": {"size": file["bytes"], "mtime_ns": mtime_ns, "modified": file["modified"]},
            "bundle": found.bundle, "evidence": []}));
    }
    let mut bundles = Map::new();
    bundles.insert(
        found.bundle.clone(),
        json!({"session_id": found.manifest["sessionID"], "manifest_digest": digest(&found.manifest)}),
    );
    let mut manifests = Map::new();
    manifests.insert(found.bundle.clone(), found.manifest.clone());
    Ok(RemoteSource {
        source: format!("{SCHEME}{}/{offer_id}", found.device_id),
        source_name: found.bundle.clone(),
        origin: json!({"kind": "remote_capture", "device_id": found.device_id,
            "device_name": found.device_name, "offer_id": offer_id, "session_id": session,
            "bundle": found.bundle, "manifest_sha256": found.manifest_sha256, "mode": mode}),
        files,
        bundles,
        manifests,
        manifest_shas: BTreeMap::from([(found.bundle.clone(), found.manifest_sha256.clone())]),
    })
}

/// A plan's `origin`, when it copies an offer of another Mac: its fields are all there and well formed.
pub fn origin_problem(plan: &Value) -> Option<&'static str> {
    let origin = plan.get("origin")?;
    let ok = origin["kind"] == "remote_capture"
        && nu9ve_link::valid_offer_id(text(origin, "offer_id"))
        && !text(origin, "device_id").is_empty()
        && origin["device_name"].is_string()
        && crate::captures::python_uuid(text(origin, "session_id")).is_some()
        && nu9ve_link::valid_sha256(text(origin, "manifest_sha256"))
        && matches!(text(origin, "mode"), "move" | "copy")
        && plan["source"]
            == json!(format!(
                "{SCHEME}{}/{}",
                text(origin, "device_id"),
                text(origin, "offer_id")
            ))
        && plan["source_kind"] == "stalker"
        && plan["cleanup"] == false
        && plan["release_stalker_source"] != true;
    (!ok).then_some("Invalid origin of a capture from another Mac")
}

const PLAN_KEYS: [&str; 13] = [
    "device",
    "offer_id",
    "mode",
    "archive",
    "work",
    "project",
    "profile",
    "country",
    "city",
    "archive_only",
    "confirm_archive_only",
    "work_decision",
    "assignments",
];

/// The `remote_capture_plan` method: plan an offered session to this Mac's destinations, remembered as reviewed.
pub fn plan(home: &Path, backend: &dyn crate::volumes::Backend, params: &Value) -> Result<Value> {
    let p = params.as_object().cloned().unwrap_or_default();
    if let Some(unexpected) = p.keys().find(|k| !PLAN_KEYS.contains(&k.as_str())) {
        return Err(Error::new(
            "invalid_params",
            format!("Unexpected parameter: {unexpected}"),
        ));
    }
    let device = text(params, "device").to_owned();
    let offer_id = text(params, "offer_id").to_owned();
    require(
        !device.is_empty() && nu9ve_link::valid_offer_id(&offer_id),
        "invalid_params",
        "Expected device and offer_id",
    )?;
    let mode = params["mode"].as_str().unwrap_or("move").to_owned();
    require(
        matches!(mode.as_str(), "move" | "copy"),
        "invalid_params",
        "mode is move or copy",
    )?;
    let remote = link::agent(|agent| {
        let (hello, offers) = link::remote_offers(agent, &device)?;
        let offer = offers
            .iter()
            .find(|o| text(o, "offer_id") == offer_id)
            .ok_or_else(|| {
                Error::new(
                    "source_changed",
                    "La otra Mac ya no ofrece esta sesión: vuelve a mirar sus capturas",
                )
            })?;
        let found = read_offer(agent, &device, &shown_name(&hello["name"]), offer)?;
        remote_source(&found, &mode)
    })?;
    let mut forwarded = Map::new();
    for (k, v) in p {
        if !matches!(k.as_str(), "device" | "offer_id" | "mode") {
            forwarded.insert(k, v);
        }
    }
    forwarded.insert("source".into(), json!(remote.source));
    forwarded.insert("source_kind".into(), json!("stalker"));
    crate::planner::build_remote_plan(home, backend, &Value::Object(forwarded), &remote)
}

/// The record nüün signs into its exchange folder for a verified copy of another Mac's session: the origin and,
/// per file, its bytes and the SHA-256 verified on every destination (what E3 frees the original with).
pub fn exchange_receipt(plan: &Value, job: &Value, copies: &[Value]) -> Value {
    let mut by_path: BTreeMap<String, Vec<Value>> = BTreeMap::new();
    let mut sha: BTreeMap<String, String> = BTreeMap::new();
    let mut bytes: BTreeMap<String, Value> = BTreeMap::new();
    for copy in copies {
        let path = text(copy, "path").to_owned();
        sha.insert(path.clone(), text(copy, "sha256").to_owned());
        bytes.insert(path.clone(), copy["bytes"].clone());
        by_path.entry(path).or_default().push(
            json!({"volume_id": copy["volume_id"], "sha256": copy["sha256"],
                "verified_at": copy["verified_at"]}),
        );
    }
    let required: Vec<Value> = [plan["archive_id"].clone(), plan["work_id"].clone()]
        .into_iter()
        .filter(|v| !v.is_null())
        .collect();
    let files: Vec<Value> = plan["files"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|f| {
            let path = text(f, "path");
            json!({"path": path, "bytes": bytes.get(path).cloned().unwrap_or(f["stamp"]["size"].clone()),
                "sha256": sha.get(path), "verified": by_path.get(path).cloned().unwrap_or_default()})
        })
        .collect();
    json!({"schema": "nuun-link-receipt/1", "origin": plan["origin"], "job_id": plan["id"],
        "plan_digest": plan["digest"], "state": job["state"], "required_volumes": required,
        "work_delivery_status": plan["work_delivery_status"], "files": files})
}

/// After a verified copy of another Mac's session: its receipt kept in the catalog (`link-receipt:<job>`) and
/// signed into this Mac's exchange folder through the agent (`app_publish`), where the other Mac reads it by the
/// channel (`exchange`). Never an error for the ingest: what failed stays `pending` to publish again.
pub fn publish_receipt(home: &Path, plan: &Value) -> Value {
    let job_id = text(plan, "id").to_owned();
    let built = (|| -> Result<Value> {
        let catalog = Catalog::open(home)?;
        let job = crate::reads::job(&catalog, &json!({"job_id": job_id}))?;
        let copies = catalog.json_rows("SELECT payload FROM copies WHERE job_id=?", [&job_id])?;
        Ok(exchange_receipt(plan, &job, &copies))
    })();
    let body = match built {
        Ok(body) => body,
        Err(e) => return json!({"state": "failed", "code": e.code, "message": e.message}),
    };
    let file = exchange_file(&job_id);
    let sent = link::agent(|agent| {
        agent.call(
            "app_publish",
            json!({"app": APP, "file": file, "body": body}),
        )
    });
    let status = match &sent {
        Ok(answer) => json!({"state": "published", "file": file, "seq": answer["seq"]}),
        Err(e) => json!({"state": "pending", "file": file, "code": e.code, "message": e.message}),
    };
    let kept = (|| -> Result<()> {
        let _lock = crate::catalog::writer_lock(home)?;
        let writable = crate::catalog::WritableCatalog::open(home)?;
        writable.set(
            &format!("link-receipt:{job_id}"),
            &json!({"body": body, "status": status}),
        )
    })();
    match kept {
        Ok(()) => status,
        Err(e) => json!({"state": status["state"], "file": file, "catalog_error": e.message}),
    }
}

/// The exchange file of a job's receipt (`apps/nuun/<file>`, nu9ve-exchange-v1 `app`).
pub fn exchange_file(job_id: &str) -> String {
    format!("link-receipt-{job_id}.json")
}

#[cfg(test)]
pub(crate) mod fake {
    //! Two Macs and the channel between them, in one process: the M4's agent serves its offers with the core's
    //! own `serve_fetch`, and the M1's engine reads the reply with the core's `read_fetch`, as through the link
    //! socket. A cut, the M4 going away and a changed file are switches.

    use super::*;
    use std::cell::{Cell, RefCell};
    use std::io::{Read, Write};

    pub struct Channel {
        pub device_id: String,
        pub name: String,
        pub offers: RefCell<Vec<Value>>,
        pub published: RefCell<Vec<Value>>,
        pub online: Cell<bool>,
        /// Cut the next fetch of this path after this many bytes of the reply stream.
        pub cut: RefCell<Option<(String, usize)>>,
        pub fetches: RefCell<Vec<(String, u64)>>,
        next: Cell<u64>,
    }

    impl Channel {
        pub fn new() -> Self {
            Channel {
                device_id: "m4-device".into(),
                name: "M4 de prueba".into(),
                offers: RefCell::new(Vec::new()),
                published: RefCell::new(Vec::new()),
                online: Cell::new(true),
                cut: RefCell::new(None),
                fetches: RefCell::new(Vec::new()),
                next: Cell::new(1),
            }
        }

        fn offer(&self, args: &Value) -> Result<Value> {
            let root = nu9ve_link::resolve_root(Path::new(text(args, "root")))
                .map_err(|r| Error::new(r.code, r.message))?;
            let mut files = Vec::new();
            for f in args["files"].as_array().into_iter().flatten() {
                let found = nu9ve_link::locate(&root, text(f, "path"))
                    .map_err(|r| Error::new(r.code, r.message))?;
                files.push(
                    json!({"path": f["path"], "bytes": found.bytes, "modified": found.modified}),
                );
            }
            let n = self.next.get();
            self.next.set(n + 1);
            let ttl = args["expires_in"].as_i64().unwrap_or(86_400);
            let offer = json!({"app": args["app"], "offer_id": format!("{n:032x}"),
                "root": root.display().to_string(), "files": files,
                "created_at": nu9ve_link::utc_text(now_secs()),
                "expires_at": nu9ve_link::utc_text(now_secs() + ttl)});
            self.offers.borrow_mut().push(offer.clone());
            Ok(offer)
        }

        pub fn age_offers(&self, secs: i64) {
            for o in self.offers.borrow_mut().iter_mut() {
                let at = rfc3339_ns(text(o, "expires_at")).unwrap() / 1_000_000_000 - secs;
                o["expires_at"] = json!(nu9ve_link::utc_text(at));
            }
        }
    }

    struct CutReader<R: Read> {
        inner: R,
        left: Option<usize>,
    }

    impl<R: Read> Read for CutReader<R> {
        fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
            let want = match self.left {
                Some(0) => return Ok(0),
                Some(left) => buf.len().min(left),
                None => buf.len(),
            };
            let n = self.inner.read(&mut buf[..want])?;
            if let Some(left) = self.left.as_mut() {
                *left -= n;
            }
            Ok(n)
        }
    }

    impl Agent for Channel {
        fn call(&self, method: &str, params: Value) -> Result<Value> {
            match method {
                "link_offer" => self.offer(&params),
                "link_offers" => Ok(json!({"offers": *self.offers.borrow()})),
                "link_withdraw" => {
                    self.offers
                        .borrow_mut()
                        .retain(|o| o["offer_id"] != params["offer_id"]);
                    Ok(json!({"withdrawn": true}))
                }
                "link_peers" => Ok(
                    json!({"peers": [{"device_id": self.device_id, "address": "127.0.0.1:47100", "source": "manual"}]}),
                ),
                "link_remote" => {
                    require(self.online.get(), "unreachable", "127.0.0.1:47100: refused")?;
                    let offers: Vec<Value> = self
                        .offers
                        .borrow()
                        .iter()
                        .filter(|o| params.get("app").is_none_or(|a| &o["app"] == a))
                        .map(|o| {
                            let mut o = o.clone();
                            o.as_object_mut().unwrap().remove("root");
                            o
                        })
                        .collect();
                    Ok(
                        json!({"device_id": self.device_id, "hello_untrusted": {"name": self.name},
                        "offers_untrusted": offers}),
                    )
                }
                "app_publish" => {
                    self.published.borrow_mut().push(params.clone());
                    Ok(json!({"written": true, "seq": self.published.borrow().len()}))
                }
                other => Err(Error::new("unknown_method", other)),
            }
        }

        fn fetch(
            &self,
            device: &str,
            offer_id: &str,
            path: &str,
            offset: u64,
            sink: &mut dyn Write,
        ) -> std::result::Result<nu9ve_link::Fetched, nu9ve_link::FetchError> {
            self.fetches.borrow_mut().push((path.to_owned(), offset));
            let refuse = |code: &str| nu9ve_link::FetchError {
                code: code.into(),
                message: code.into(),
                written: 0,
            };
            if device != self.device_id {
                return Err(refuse("not_paired"));
            }
            if !self.online.get() {
                return Err(refuse("unreachable"));
            }
            let offers = self.offers.borrow();
            let mut reply = Vec::new();
            match offers.iter().find(|o| o["offer_id"] == offer_id) {
                None => nu9ve_link::write_frame(
                    &mut reply,
                    &nu9ve_link::error("not_offered", "no offer"),
                )
                .unwrap(),
                Some(offer) => match offer["files"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .find(|f| f["path"] == path)
                {
                    None => nu9ve_link::write_frame(
                        &mut reply,
                        &nu9ve_link::error("not_offered", "no file"),
                    )
                    .unwrap(),
                    Some(file) => nu9ve_link::serve_fetch(
                        Path::new(text(offer, "root")),
                        file,
                        offset,
                        None,
                        &mut reply,
                    )
                    .unwrap(),
                },
            }
            let left = {
                let mut cut = self.cut.borrow_mut();
                match cut.as_ref() {
                    Some((at, n)) if at == path => {
                        let n = *n;
                        *cut = None;
                        Some(n)
                    }
                    _ => None,
                }
            };
            let mut stream = CutReader {
                inner: std::io::Cursor::new(reply),
                left,
            };
            nu9ve_link::read_fetch(&mut stream, &mut &mut *sink)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::fake::Channel;
    use super::*;
    use crate::catalog::WritableCatalog;
    use crate::volumes::test_backend::{Setup, setup};
    use std::rc::Rc;

    const SESSION: &str = "A2C64750-8DE8-4A62-8658-0637980AE443";

    /// A finished Stalker session in `library`, with a screen track of `size` patterned bytes.
    fn session(library: &Path, size: usize) -> PathBuf {
        let bundle = library.join("fixture.stalker");
        std::fs::create_dir_all(&bundle).unwrap();
        let manifest = json!({"producer": "stalker", "schemaVersion": 3, "status": "completed",
            "sessionID": SESSION, "createdAt": "2026-10-28T17:00:00Z", "title": "Clase de prueba",
            "tracks": [{"id": "screen", "relativePath": "screen.mov"}],
            "outputs": {"events": "events.json"}, "project": {"version": 1, "name": "intro", "country": "mx"}});
        std::fs::write(bundle.join("manifest.json"), manifest.to_string()).unwrap();
        let bytes: Vec<u8> = (0..size).map(|i| (i * 7 % 251) as u8).collect();
        std::fs::write(bundle.join("screen.mov"), bytes).unwrap();
        std::fs::write(bundle.join("events.json"), b"[]").unwrap();
        std::fs::write(bundle.join(".DS_Store"), b"finder").unwrap();
        bundle
    }

    /// The M4: its own catalog, a Stalker library (its `card`) with one session, offered through `channel`.
    fn m4(size: usize) -> (Setup, PathBuf) {
        let m4 = setup();
        let bundle = session(&m4.card, size);
        (m4, bundle)
    }

    fn offer(m4: &Setup, channel: &Channel) -> Value {
        let catalog = Catalog::open(&m4.home).unwrap();
        let libraries = crate::captures::libraries(
            &catalog,
            &m4.card.display().to_string(),
            &crate::captures::Places::under(&m4.home),
        )
        .unwrap();
        publish_with(channel, &libraries).unwrap()
    }

    fn offer_id(channel: &Channel) -> String {
        let offers = channel.offers.borrow();
        assert_eq!(offers.len(), 1, "{offers:?}");
        text(&offers[0], "offer_id").to_owned()
    }

    fn plan_remote(m1: &Setup, channel: &Rc<Channel>, extra: Value) -> Result<Value> {
        let mut params = json!({"device": channel.device_id, "offer_id": offer_id(channel),
            "archive": "MEDIA", "work": "EDICION", "project": "intro"});
        for (k, v) in extra.as_object().unwrap() {
            params[k] = v.clone();
        }
        link::with_agent(channel.clone(), || plan(&m1.home, &m1.backend, &params))
    }

    fn apply(m1: &Setup, channel: &Rc<Channel>, plan: &Value) -> Result<Value> {
        link::with_agent(channel.clone(), || {
            crate::transfer::apply(
                &m1.home,
                &m1.backend,
                plan,
                text(plan, "digest"),
                &|_, _| Ok(()),
            )
        })
    }

    fn files_under(root: &Path) -> Vec<String> {
        fn walk(dir: &Path, root: &Path, out: &mut Vec<String>) {
            for entry in std::fs::read_dir(dir).unwrap().flatten() {
                let path = entry.path();
                if path.is_dir() {
                    walk(&path, root, out);
                } else {
                    out.push(path.strip_prefix(root).unwrap().display().to_string());
                }
            }
        }
        let mut out = Vec::new();
        walk(root, root, &mut out);
        out.sort();
        out
    }

    #[test]
    fn dates_of_offers_read_as_nanoseconds() {
        assert_eq!(rfc3339_ns("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(
            rfc3339_ns("2026-12-18T10:00:00.123456789Z"),
            Some(1_797_588_000_123_456_789)
        );
        assert_eq!(
            rfc3339_ns("2026-12-18T10:00:00.5Z"),
            Some(1_797_588_000_500_000_000)
        );
        for bad in [
            "2026-12-18 10:00:00Z",
            "2026-12-18T10:00:00",
            "2026-13-01T00:00:00Z",
            "2026-12-18T10:00:00.Z",
        ] {
            assert_eq!(rfc3339_ns(bad), None, "{bad}");
        }
        let now = now_secs();
        assert_eq!(
            rfc3339_ns(&nu9ve_link::utc_text(now)),
            Some(now * 1_000_000_000)
        );
    }

    #[test]
    fn the_m4_offers_each_finished_session_once_and_again_only_when_it_ages_or_changes() {
        let (m4, bundle) = m4(4096);
        let channel = Channel::new();
        let first = offer(&m4, &channel);
        assert_eq!(first["published"].as_array().unwrap().len(), 1, "{first}");
        let id = offer_id(&channel);
        let paths: Vec<String> = channel.offers.borrow()[0]["files"]
            .as_array()
            .unwrap()
            .iter()
            .map(|f| text(f, "path").to_owned())
            .collect();
        // The local scan's names: the bundle's own files, without Finder's.
        assert_eq!(
            paths,
            [
                "fixture.stalker/events.json",
                "fixture.stalker/manifest.json",
                "fixture.stalker/screen.mov"
            ]
        );
        assert_eq!(
            channel.offers.borrow()[0]["root"],
            json!(m4.card.display().to_string())
        );
        let again = offer(&m4, &channel);
        assert_eq!(
            (again["kept"].as_u64(), offer_id(&channel)),
            (Some(1), id.clone())
        );
        // Less than half its life left: a new offer, and the old one is withdrawn.
        channel.age_offers(2 * 86_400);
        let aged = offer(&m4, &channel);
        assert_eq!(aged["withdrawn"], 1, "{aged}");
        let renewed = offer_id(&channel);
        assert_ne!(renewed, id);
        // A file that changed: offered again as it is now.
        std::fs::write(bundle.join("events.json"), b"[1]").unwrap();
        offer(&m4, &channel);
        assert_ne!(offer_id(&channel), renewed);
        // A session still recording is not offered, and a session that is gone leaves no offer.
        let recording = m4.card.join("live.stalker");
        std::fs::create_dir(&recording).unwrap();
        std::fs::write(
            recording.join("manifest.json"),
            json!({"producer": "stalker", "schemaVersion": 3, "status": "recording",
                "sessionID": "123e4567-e89b-12d3-a456-426614174000", "tracks": [{"relativePath": "a.mov"}]})
            .to_string(),
        )
        .unwrap();
        std::fs::remove_dir_all(&bundle).unwrap();
        let gone = offer(&m4, &channel);
        assert!(channel.offers.borrow().is_empty(), "{gone}");
    }

    #[test]
    fn the_m1_sees_plans_and_copies_an_offered_session_like_a_local_one() {
        let (m4, bundle) = m4(300_000);
        let channel = Rc::new(Channel::new());
        offer(&m4, &channel);
        let m1 = setup();
        let seen = remote_captures_with(
            channel.as_ref(),
            &Archived::load(&Catalog::open(&m1.home).unwrap()).unwrap(),
        )
        .unwrap();
        let device = &seen["devices"][0];
        assert_eq!(
            (
                &device["online"],
                &device["name_untrusted"],
                &device["pending"]
            ),
            (&json!(true), &json!("M4 de prueba"), &json!(1)),
            "{seen}"
        );
        let shown = &device["sessions"][0];
        assert_eq!(shown["session_id"], SESSION.to_lowercase());
        assert_eq!(shown["title_untrusted"], "Clase de prueba");
        assert_eq!(shown["project_hint_untrusted"]["name"], "intro");
        assert_eq!(shown["imported"], false);
        assert_eq!(shown["preview_path"], "fixture.stalker/screen.mov");
        assert_eq!(shown["preview_bytes"], 300_000);
        assert_eq!(
            shown["bytes"],
            json!(
                300_000
                    + 2
                    + std::fs::metadata(bundle.join("manifest.json"))
                        .unwrap()
                        .len()
            )
        );

        let plan = plan_remote(&m1, &channel, json!({})).unwrap();
        assert_eq!(plan["origin"]["mode"], "move");
        assert_eq!(plan["origin"]["device_id"], channel.device_id);
        assert_eq!(plan["release_stalker_source"], false);
        assert!(text(&plan, "source").starts_with(SCHEME));
        assert_eq!(plan["source_name"], "fixture.stalker");
        // Named and placed exactly as the same session recorded on this Mac.
        let local_copy = m1.card.join("fixture.stalker");
        std::fs::create_dir(&local_copy).unwrap();
        for name in ["manifest.json", "screen.mov", "events.json"] {
            std::fs::copy(bundle.join(name), local_copy.join(name)).unwrap();
        }
        let m1_reader = Catalog::open(&m1.home).unwrap();
        WritableCatalog::open(&m1.home)
            .unwrap()
            .set("retain-stalker-source", &json!(true))
            .unwrap();
        let local = crate::planner::build(
            &m1_reader,
            &m1.backend,
            &json!({"source": m1.card, "source_kind": "stalker", "archive": "MEDIA",
                "work": "EDICION", "project": "intro"}),
        )
        .unwrap();
        assert_eq!(plan["layout"], local["layout"]);
        std::fs::remove_dir_all(&local_copy).unwrap();

        let job = apply(&m1, &channel, &plan).unwrap();
        assert_eq!(job["state"], "source_retained", "{job}");
        assert_eq!(job["exchange_receipt"]["state"], "published", "{job}");
        for (root, layout) in [(&m1.archive, "archive"), (&m1.work, "work")] {
            let found = files_under(root);
            assert!(found.iter().all(|f| !f.contains("ncpartial")), "{found:?}");
            let screen = text(&plan["layout"]["fixture.stalker/screen.mov"], layout);
            let copied = found
                .iter()
                .find(|f| f.ends_with(screen))
                .unwrap_or_else(|| panic!("{screen} not in {found:?}"));
            assert_eq!(
                std::fs::read(root.join(copied)).unwrap(),
                std::fs::read(bundle.join("screen.mov")).unwrap()
            );
        }
        // The receipt on each disk names where it was recorded.
        let receipt: Value = serde_json::from_slice(
            &std::fs::read(
                m1.archive
                    .join(format!(".ncreator/receipts/{}.json", text(&plan, "id"))),
            )
            .unwrap(),
        )
        .unwrap();
        assert_eq!(receipt["origin"], plan["origin"]);
        // Signed into the exchange for the M4: every file verified on both destinations.
        let published = channel.published.borrow();
        assert_eq!(published.len(), 1);
        assert_eq!(published[0]["app"], "nuun");
        assert_eq!(
            published[0]["file"],
            json!(exchange_file(text(&plan, "id")))
        );
        let body = &published[0]["body"];
        assert_eq!(
            body["origin"]["manifest_sha256"],
            plan["origin"]["manifest_sha256"]
        );
        assert_eq!(body["required_volumes"].as_array().unwrap().len(), 2);
        assert_eq!(body["files"].as_array().unwrap().len(), 3);
        for file in body["files"].as_array().unwrap() {
            assert_eq!(file["verified"].as_array().unwrap().len(), 2, "{file}");
            assert!(nu9ve_link::valid_sha256(text(file, "sha256")));
        }
        drop(published);
        let kept = Catalog::open(&m1.home)
            .unwrap()
            .get(&format!("link-receipt:{}", text(&plan, "id")))
            .unwrap()
            .unwrap();
        assert_eq!(kept["status"]["state"], "published");
        // Seen again: already here. The M4 keeps its original (freeing it is E3).
        let again = remote_captures_with(
            channel.as_ref(),
            &Archived::load(&Catalog::open(&m1.home).unwrap()).unwrap(),
        )
        .unwrap();
        assert_eq!(again["devices"][0]["sessions"][0]["imported"], true);
        assert_eq!(again["devices"][0]["pending"], 0);
        assert_eq!(
            std::fs::read(bundle.join("screen.mov")).unwrap().len(),
            300_000
        );
        // Applying the same plan again returns its receipt and copies nothing.
        let fetched = channel.fetches.borrow().len();
        assert_eq!(
            apply(&m1, &channel, &plan).unwrap()["state"],
            "source_retained"
        );
        assert_eq!(channel.fetches.borrow().len(), fetched);
    }

    /// Archived by an engine that gave the same manifest another digest (stalker_manifest.rs `Archived`): the
    /// receipt's bytes say it is already here, and another manifest of the session is not.
    #[test]
    fn an_offered_session_archived_under_an_earlier_digest_is_already_here() {
        let (m4, _) = m4(1_000);
        let channel = Rc::new(Channel::new());
        offer(&m4, &channel);
        let m1 = setup();
        let plan = plan_remote(&m1, &channel, json!({})).unwrap();
        apply(&m1, &channel, &plan).unwrap();
        WritableCatalog::open(&m1.home)
            .unwrap()
            .db()
            .execute("UPDATE sessions SET manifest_digest='earlier'", [])
            .unwrap();
        let catalog = Catalog::open(&m1.home).unwrap();
        let done = Archived::load(&catalog).unwrap();
        let seen = remote_captures_with(channel.as_ref(), &done).unwrap();
        assert_eq!(seen["devices"][0]["sessions"][0]["imported"], true);
        assert_eq!(seen["devices"][0]["pending"], 0);
        let session = SESSION.to_lowercase();
        assert!(
            !done
                .has(&session, "other", || Some("0".repeat(64)))
                .unwrap()
        );
    }

    /// «Mover 2»: one plan per offered session, reviewed together and applied with one confirmation.
    #[test]
    fn several_offered_sessions_are_reviewed_and_copied_in_one_batch() {
        let (m4, bundle) = m4(200_000);
        // Another recording a minute later, with the same title and project.
        let second = m4.card.join("second.stalker");
        std::fs::create_dir(&second).unwrap();
        for name in ["manifest.json", "screen.mov", "events.json"] {
            std::fs::copy(bundle.join(name), second.join(name)).unwrap();
        }
        let manifest = std::fs::read_to_string(second.join("manifest.json"))
            .unwrap()
            .replace(SESSION, "123E4567-E89B-12D3-A456-426614174000")
            .replace("17:00:00Z", "17:01:00Z");
        std::fs::write(second.join("manifest.json"), manifest).unwrap();
        let channel = Rc::new(Channel::new());
        offer(&m4, &channel);
        let offers: Vec<String> = channel
            .offers
            .borrow()
            .iter()
            .map(|o| text(o, "offer_id").to_owned())
            .collect();
        assert_eq!(offers.len(), 2);

        let m1 = setup();
        let documents: Vec<String> = offers
            .iter()
            .map(|id| {
                let params = json!({"device": channel.device_id, "offer_id": id,
                    "archive": "MEDIA", "work": "EDICION", "project": "intro"});
                let plan =
                    link::with_agent(channel.clone(), || plan(&m1.home, &m1.backend, &params));
                String::from_utf8(nu9ve_json::canonical(&plan.unwrap())).unwrap()
            })
            .collect();
        let mut request = json!({"plans": documents});
        let reviewed = crate::save_all::review(&m1.home, &m1.backend, &request).unwrap();
        assert_eq!(reviewed["plans"].as_array().unwrap().len(), 2);
        assert!(
            files_under(&m1.archive)
                .iter()
                .all(|f| !f.ends_with(".mov"))
        );
        // The same session twice is still refused.
        let twice = json!({"plans": [documents[0], documents[0]]});
        assert_eq!(
            crate::save_all::review(&m1.home, &m1.backend, &twice)
                .unwrap_err()
                .code,
            "overlapping_sources"
        );

        request["digest"] = reviewed["digest"].clone();
        let done = link::with_agent(channel.clone(), || {
            crate::save_all::apply(&m1.home, &m1.backend, &request)
        })
        .unwrap();
        let states: Vec<&str> = done["results"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| text(r, "state"))
            .collect();
        assert_eq!(states, ["source_retained", "source_retained"], "{done}");
        let videos = |root: &Path| {
            files_under(root)
                .iter()
                .filter(|f| f.ends_with(".mov"))
                .count()
        };
        assert_eq!((videos(&m1.archive), videos(&m1.work)), (2, 2));
        // That Mac keeps both originals.
        assert!(bundle.join("screen.mov").exists() && second.join("screen.mov").exists());
    }

    #[test]
    fn a_cut_resumes_by_range_in_the_run_and_after_the_m4_comes_back() {
        let size = 5 * 1024 * 1024 + 17;
        let (m4, bundle) = m4(size);
        let channel = Rc::new(Channel::new());
        offer(&m4, &channel);
        let m1 = setup();
        let plan = plan_remote(&m1, &channel, json!({"mode": "copy"})).unwrap();
        assert_eq!(plan["origin"]["mode"], "copy");
        // A cut in the middle, then the next request picks up where the bytes end.
        *channel.cut.borrow_mut() = Some(("fixture.stalker/screen.mov".into(), 1_500_000));
        let job = apply(&m1, &channel, &plan).unwrap();
        assert_eq!(job["state"], "source_retained", "{job}");
        let screen: Vec<u64> = channel
            .fetches
            .borrow()
            .iter()
            .filter(|(p, _)| p.ends_with("screen.mov"))
            .map(|(_, o)| *o)
            .collect();
        assert_eq!(screen.len(), 2, "{screen:?}");
        assert_eq!(screen[0], 0);
        assert!(screen[1] > 1_000_000 && screen[1] < 1_500_000, "{screen:?}");

        // Now the M4 goes away after a cut: the job stops with the partials kept, and resumes from them.
        let m1 = setup();
        let plan = plan_remote(&m1, &channel, json!({})).unwrap();
        channel.fetches.borrow_mut().clear();
        *channel.cut.borrow_mut() = Some(("fixture.stalker/screen.mov".into(), 2_000_000));
        struct Away(Rc<Channel>);
        impl Agent for Away {
            fn call(&self, method: &str, params: Value) -> Result<Value> {
                self.0.call(method, params)
            }
            fn fetch(
                &self,
                device: &str,
                offer_id: &str,
                path: &str,
                offset: u64,
                sink: &mut dyn std::io::Write,
            ) -> std::result::Result<nu9ve_link::Fetched, nu9ve_link::FetchError> {
                let answer = self.0.fetch(device, offer_id, path, offset, sink);
                if answer.as_ref().is_err_and(|e| e.code == "interrupted") {
                    self.0.online.set(false);
                }
                answer
            }
        }
        let failed = link::with_agent(Rc::new(Away(channel.clone())), || {
            crate::transfer::apply(
                &m1.home,
                &m1.backend,
                &plan,
                text(&plan, "digest"),
                &|_, _| Ok(()),
            )
        });
        let error = failed.unwrap_err();
        assert_eq!(error.code, "peer_unreachable", "{error:?}");
        let partials: Vec<String> = files_under(&m1.archive)
            .into_iter()
            .chain(files_under(&m1.work))
            .filter(|f| f.ends_with(".ncpartial"))
            .collect();
        assert_eq!(partials.len(), 2, "{partials:?}");
        // Nothing is listed as copied while the M4 is away.
        assert!(
            Catalog::open(&m1.home)
                .unwrap()
                .json_rows(
                    "SELECT payload FROM copies WHERE relative_path=?",
                    ["fixture.stalker/screen.mov"]
                )
                .unwrap()
                .is_empty()
        );
        channel.online.set(true);
        channel.fetches.borrow_mut().clear();
        let resumed = link::with_agent(channel.clone(), || {
            crate::transfer::resume(&m1.home, &m1.backend, text(&plan, "id"), None)
        })
        .unwrap();
        assert_eq!(resumed["state"], "source_retained", "{resumed}");
        let offsets: Vec<u64> = channel
            .fetches
            .borrow()
            .iter()
            .filter(|(p, _)| p.ends_with("screen.mov"))
            .map(|(_, o)| *o)
            .collect();
        assert_eq!(offsets.len(), 1, "{offsets:?}");
        assert!(offsets[0] > 1_000_000, "{offsets:?}");
        let found: Vec<String> = files_under(&m1.archive)
            .into_iter()
            .filter(|f| f.ends_with("screen.mov"))
            .collect();
        assert_eq!(
            std::fs::read(m1.archive.join(&found[0])).unwrap(),
            std::fs::read(bundle.join("screen.mov")).unwrap()
        );
    }

    #[test]
    fn a_changed_original_or_manifest_never_lands_and_asks_for_a_new_review() {
        let (m4, bundle) = m4(200_000);
        let channel = Rc::new(Channel::new());
        offer(&m4, &channel);
        let m1 = setup();
        let plan = plan_remote(&m1, &channel, json!({})).unwrap();
        // The track changes on the M4 after the offer (same size, other bytes and date).
        std::thread::sleep(std::time::Duration::from_millis(20));
        std::fs::write(bundle.join("screen.mov"), vec![1u8; 200_000]).unwrap();
        let error = apply(&m1, &channel, &plan).unwrap_err();
        assert_eq!(error.code, "source_changed", "{error:?}");
        for root in [&m1.archive, &m1.work] {
            let found = files_under(root);
            assert!(
                !found
                    .iter()
                    .any(|f| f.ends_with("screen.mov") || f.ends_with(".ncpartial")),
                "{found:?}"
            );
        }
        // The offer is withdrawn on the M4: the plan cannot run, and planning again says it is gone.
        channel.offers.borrow_mut().clear();
        let m1 = setup();
        let error = plan_remote_missing(&m1, &channel);
        assert_eq!(error.code, "source_changed");
        // The M4 is off: seen as offline, and nothing is planned.
        channel.online.set(false);
        let seen = remote_captures_with(
            channel.as_ref(),
            &Archived::load(&Catalog::empty()).unwrap(),
        )
        .unwrap();
        assert_eq!(seen["devices"][0]["online"], false);
        assert_eq!(seen["devices"][0]["reason"], "unreachable");
    }

    fn plan_remote_missing(m1: &Setup, channel: &Rc<Channel>) -> Error {
        let params = json!({"device": channel.device_id, "offer_id": "f".repeat(32),
            "archive": "MEDIA", "work": "EDICION", "project": "intro"});
        link::with_agent(channel.clone(), || plan(&m1.home, &m1.backend, &params)).unwrap_err()
    }

    #[test]
    fn an_origin_must_be_whole_and_never_cleans() {
        let (m4, _) = m4(1000);
        let channel = Rc::new(Channel::new());
        offer(&m4, &channel);
        let m1 = setup();
        let plan = plan_remote(&m1, &channel, json!({})).unwrap();
        assert!(origin_problem(&plan).is_none());
        let resign = |mut changed: Value| {
            changed.as_object_mut().unwrap().remove("digest");
            changed["digest"] = json!(digest(&changed));
            crate::planner::validate_plan(&changed)
        };
        for (key, value) in [
            ("mode", json!("delete")),
            ("offer_id", json!("not-an-offer")),
            ("manifest_sha256", json!("00")),
        ] {
            let mut changed = plan.clone();
            changed["origin"][key] = value;
            assert_eq!(resign(changed).unwrap_err().code, "invalid_plan", "{key}");
        }
        let mut cleaning = plan.clone();
        cleaning["release_stalker_source"] = json!(true);
        assert_eq!(resign(cleaning).unwrap_err().code, "invalid_plan");
        let mut local = plan.clone();
        local["source"] = json!(m1.card.display().to_string());
        assert_eq!(resign(local).unwrap_err().code, "invalid_plan");
        assert!(resign(plan).is_ok());
    }
}
