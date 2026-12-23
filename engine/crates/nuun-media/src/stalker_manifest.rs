//! Reading a completed Stalker session's manifest, on every platform: relayout renames verified bundles with it,
//! and retitle and revisions (Unix, with Stalker's producer) build on the same helpers.

use crate::catalog::{Catalog, sql};
use nu9ve_json::{Error, Result, hex, require};
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::BTreeSet;
use std::path::Path;

pub(crate) fn text<'a>(value: &'a Value, key: &str) -> &'a str {
    value[key].as_str().unwrap_or_default()
}

pub(crate) fn uuid(value: &Value) -> Result<String> {
    value
        .as_str()
        .and_then(crate::captures::python_uuid)
        .ok_or_else(|| Error::new("internal_error", "badly formed hexadecimal UUID string"))
}

pub(crate) fn manifest_at(path: &Path) -> Result<(Value, String)> {
    let raw = crate::tree::read_bytes(path, "manifest.json", 1024 * 1024)?.ok_or_else(|| {
        Error::new(
            "invalid_bundle",
            "Requires a completed supported Stalker session",
        )
    })?;
    let value: Value = serde_json::from_slice(&raw)
        .map_err(|error| Error::new("internal_error", error.to_string()))?;
    require(
        value["producer"] == "stalker"
            && matches!(value["schemaVersion"].as_u64(), Some(1..=3))
            && value["status"] == "completed",
        "invalid_bundle",
        "Requires a completed supported Stalker session",
    )?;
    Ok((value, hex(&Sha256::digest(&raw))))
}

/// Which Stalker sessions the catalog has archived.
///
/// `sessions` keeps the digest each engine gave to the manifest it read. Until core `c7e4f92` this engine read
/// about one in ten decimals of 16 or 17 digits with another last digit, so a session it archived then can have a
/// digest that is not today's (nu9ve-json-v1 §3.2). Receipts on the disks keep it too, and recovery brings it back,
/// so the catalog is not rewritten: when the digest differs, the receipt's SHA-256 of the manifest's own bytes
/// decides. The same bytes are the same revision; any other byte is not.
pub(crate) struct Archived<'a> {
    catalog: &'a Catalog,
    digests: BTreeSet<(String, String)>,
}

impl<'a> Archived<'a> {
    pub(crate) fn load(catalog: &'a Catalog) -> Result<Self> {
        let mut digests = BTreeSet::new();
        if let Some(db) = catalog.db() {
            let mut statement = db
                .prepare("SELECT session_id,manifest_digest FROM sessions")
                .map_err(sql)?;
            let rows = statement
                .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))
                .map_err(sql)?;
            for row in rows.flatten() {
                // Plans keep the manifest's spelling of sessionID (Stalker writes uppercase); compare as UUIDs.
                digests.insert((row.0.to_lowercase(), row.1));
            }
        }
        Ok(Self { catalog, digests })
    }

    /// Whether this revision of `session` (a lowercase UUID) is archived. `manifest_sha256` is asked for only when
    /// the session is archived under other digests.
    pub(crate) fn has(
        &self,
        session: &str,
        digest: &str,
        manifest_sha256: impl FnOnce() -> Option<String>,
    ) -> Result<bool> {
        if self
            .digests
            .contains(&(session.to_owned(), digest.to_owned()))
        {
            return Ok(true);
        }
        let known = self
            .digests
            .range((session.to_owned(), String::new())..)
            .next()
            .is_some_and(|(id, _)| id == session);
        match known.then(manifest_sha256).flatten() {
            Some(sha) => Ok(!archived_with_bytes(self.catalog, session, &sha)?.is_empty()),
            None => Ok(false),
        }
    }
}

/// The assets of `session` (a lowercase UUID) with a verified copy of a manifest of exactly these bytes, in the
/// asset's own job or in one of its earlier revisions.
pub(crate) fn archived_with_bytes(
    catalog: &Catalog,
    session: &str,
    manifest_sha256: &str,
) -> Result<Vec<Value>> {
    catalog.json_rows(
        "SELECT assets.payload FROM assets
         WHERE assets.id IN (SELECT asset_id FROM sessions WHERE lower(session_id)=?1)
         AND EXISTS(SELECT 1 FROM copies WHERE copies.sha256=?2 AND copies.job_id IN
           (SELECT assets.job_id UNION SELECT job_id FROM asset_jobs WHERE asset_id=assets.id))",
        [session, manifest_sha256],
    )
}

/// SHA-256 of a bundle's `manifest.json` as it is on disk; `None` when it cannot be read.
pub(crate) fn manifest_sha256(bundle: &Path) -> Option<String> {
    let raw = crate::tree::read_bytes(bundle, "manifest.json", 1024 * 1024).ok()??;
    Some(nu9ve_json::sha256_hex(&raw))
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::catalog::WritableCatalog;
    use crate::volumes::test_backend::{Setup, setup};
    use nu9ve_json::digest;
    use serde_json::json;
    use std::path::PathBuf;

    const SESSION: &str = "123e4567-e89b-12d3-a456-426614174000";
    /// Its gain is one of the decimals the engine read with another last digit before core c7e4f92.
    const MANIFEST: &str = r#"{"producer":"stalker","schemaVersion":3,"status":"completed","sessionID":"123E4567-E89B-12D3-A456-426614174000","createdAt":"2026-11-04T23:32:12Z","title":"Clase","measuredSpeechDB":-23.5,"appliedGainDB":10.478027277614267,"tracks":[{"relativePath":"screen.mov"}]}"#;
    /// What CPython's `json` gives, and this engine since core c7e4f92.
    const TODAY: &str = "9fff1ee5a744057979cccdfd64c69ea730452b1d80d0ea7074837a19fdece627";
    /// What `captures` of the engine built with core 87bacda answered for these same bytes.
    const EARLIER: &str = "13b2a7cba98610c5fc6ae2d6629e7b90cdf1d8a0096251243b434b9bba0fbfb3";

    fn session(s: &Setup) -> PathBuf {
        let bundle = s.card.join("S.stalker");
        std::fs::create_dir(&bundle).unwrap();
        std::fs::write(bundle.join("manifest.json"), MANIFEST).unwrap();
        std::fs::write(bundle.join("screen.mov"), b"capture").unwrap();
        WritableCatalog::open(&s.home)
            .unwrap()
            .set("retain-stalker-source", &json!(true))
            .unwrap();
        bundle
    }

    fn plan(s: &Setup) -> Result<Value> {
        crate::planner::build_plan(
            &s.home,
            &s.backend,
            &json!({"source": s.card, "source_kind": "stalker", "archive": "MEDIA", "work": "EDICION",
                "project": "intro"}),
        )
    }

    /// The same reviewed plan as an engine that gave the manifest `manifest_digest` left it.
    fn reviewed_with(s: &Setup, mut plan: Value, manifest_digest: &str) -> Value {
        plan.as_object_mut().unwrap().remove("digest");
        plan["bundles"]["S.stalker"]["manifest_digest"] = json!(manifest_digest);
        plan["units"][0]["capture_manifest_digest"] = json!(manifest_digest);
        plan["digest"] = json!(digest(&plan));
        let writer = WritableCatalog::open(&s.home).unwrap();
        let key = format!("reviewed-plan:{}", text(&plan, "id"));
        let mut reviewed = writer.get(&key).unwrap().unwrap();
        reviewed["digest"] = plan["digest"].clone();
        writer.set(&key, &reviewed).unwrap();
        plan
    }

    fn apply(s: &Setup, plan: &Value) -> Result<Value> {
        crate::transfer::apply(&s.home, &s.backend, plan, text(plan, "digest"), &|_, _| {
            Ok(())
        })
    }

    fn catalogued(s: &Setup, manifest_digest: &str) -> Value {
        let plan = reviewed_with(s, plan(s).unwrap(), manifest_digest);
        apply(s, &plan).unwrap();
        let stored: String = WritableCatalog::open(&s.home)
            .unwrap()
            .db()
            .query_row("SELECT manifest_digest FROM sessions", [], |r| r.get(0))
            .unwrap();
        assert_eq!(stored, manifest_digest);
        plan
    }

    fn captures(s: &Setup) -> Value {
        crate::captures::captures_method(&Catalog::open(&s.home).unwrap(), &json!({"root": s.card}))
            .unwrap()
    }

    fn release(s: &Setup, bundle: &Path, ingest: &Value) -> Result<Value> {
        crate::release::raw_closeout_plan(
            &s.home,
            &s.backend,
            &json!({"archive": "MEDIA", "source": bundle, "project": "intro", "auto_ingest_job_id": ingest["id"]}),
        )
    }

    fn table(s: &Setup, columns: &str, table: &str) -> Vec<String> {
        let writer = WritableCatalog::open(&s.home).unwrap();
        let mut rows = writer
            .db()
            .prepare(&format!("SELECT {columns} FROM {table} ORDER BY 1"))
            .unwrap();
        rows.query_map([], |r| r.get(0))
            .unwrap()
            .map(|row| row.unwrap())
            .collect()
    }

    #[test]
    fn sessions_catalogued_with_either_digest_stay_archived() {
        for stored in [EARLIER, TODAY] {
            let s = setup();
            let bundle = session(&s);
            let ingest = catalogued(&s, stored);
            let before = (
                table(&s, "manifest_digest", "sessions"),
                table(&s, "payload", "copies"),
            );

            let seen = captures(&s);
            assert_eq!(seen["sessions"][0]["manifest_digest"], TODAY);
            assert_eq!(seen["sessions"][0]["archived"], true, "{stored}");
            assert_eq!(seen["pending"], json!([]), "{stored}");
            // Planned again, there is nothing left to back up.
            assert_eq!(plan(&s).unwrap_err().code, "empty_source", "{stored}");
            // Its local release finds the receipt, and the ingest that asked for it finds the release.
            let release = release(&s, &bundle, &ingest).unwrap();
            assert_eq!(release["capture_session_id"], SESSION);
            assert_eq!(release["capture_manifest_digest"], stored);

            let after = (
                table(&s, "manifest_digest", "sessions"),
                table(&s, "payload", "copies"),
            );
            assert_eq!(before, after, "nothing is rewritten");
        }
    }

    #[test]
    fn another_manifest_of_the_same_session_is_not_archived() {
        for stored in [EARLIER, TODAY] {
            let s = setup();
            let bundle = session(&s);
            let ingest = catalogued(&s, stored);
            for changed in [
                MANIFEST.replace("Clase", "Otra"),
                MANIFEST.replace("10.478027277614267", "10.478027277614265"),
            ] {
                assert_ne!(changed, MANIFEST);
                std::fs::write(bundle.join("manifest.json"), changed).unwrap();
                let seen = captures(&s);
                assert_eq!(seen["sessions"][0]["archived"], false, "{stored}");
                assert_eq!(seen["pending"].as_array().unwrap().len(), 1);
                assert_eq!(
                    release(&s, &bundle, &ingest).unwrap_err().code,
                    "missing_receipt"
                );
                // It is something to back up, not `empty_source`; another size already collides with the archived one.
                match plan(&s) {
                    Ok(plan) => assert_eq!(plan["units"].as_array().unwrap().len(), 1),
                    Err(error) => assert_eq!(error.code, "destination_conflict"),
                }
            }
        }
    }

    #[test]
    fn a_plan_reviewed_by_an_earlier_engine_still_applies_only_to_its_manifest() {
        let s = setup();
        let bundle = session(&s);
        let reviewed = reviewed_with(&s, plan(&s).unwrap(), EARLIER);
        let path = bundle.join("manifest.json");
        std::fs::write(&path, MANIFEST.replace("Clase", "Otra1")).unwrap();
        assert_eq!(apply(&s, &reviewed).unwrap_err().code, "source_changed");
    }

    #[test]
    fn a_retitle_recorded_by_an_earlier_engine_does_not_stop_its_own_manifest() {
        let s = setup();
        let bundle = session(&s);
        let raw = manifest_sha256(&bundle).unwrap();
        let key = format!("retitle-result:{SESSION}");
        let result = |sha: &str| json!({"manifest_digest": EARLIER, "manifest_sha256": sha});
        let writer = WritableCatalog::open(&s.home).unwrap();
        writer.set(&key, &result(&"0".repeat(64))).unwrap();
        assert_eq!(plan(&s).unwrap_err().code, "plan_changed");
        writer.set(&key, &result(&raw)).unwrap();
        let ingest = plan(&s).unwrap();
        assert_eq!(ingest["units"][0]["capture_manifest_digest"], TODAY);
        apply(&s, &ingest).unwrap();
        // Resumed once its original is gone: the job's own receipt of the manifest answers.
        std::fs::remove_dir_all(&bundle).unwrap();
        let catalog = Catalog::open(&s.home).unwrap();
        assert_eq!(
            crate::planner::check_retitle(&catalog, &ingest).unwrap(),
            [SESSION]
        );
    }

    #[test]
    fn catalogs_recovered_from_receipts_keep_recognizing_the_session() {
        let s = setup();
        session(&s);
        catalogued(&s, EARLIER);
        // Recovery indexes the receipt's plan again, with the digest it was written with.
        let writer = WritableCatalog::open(&s.home).unwrap();
        writer.db().execute("DELETE FROM sessions", []).unwrap();
        assert_eq!(captures(&s)["sessions"][0]["archived"], false);
        drop(writer);
        crate::recovery::recover(&s.home, &s.backend, &json!({"volume": "MEDIA"})).unwrap();
        assert_eq!(table(&s, "manifest_digest", "sessions"), [EARLIER]);
        assert_eq!(captures(&s)["sessions"][0]["archived"], true);
    }
}
