//! Reading a completed Stalker session's manifest, on every platform: relayout renames verified bundles with it,
//! and retitle and revisions (Unix, with Stalker's producer) build on the same helpers.

use nu9ve_json::{Error, Result, hex, require};
use serde_json::Value;
use sha2::{Digest, Sha256};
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
