//! What the agent keeps of each paired bridge (nu9ve-lights-v1 §9): `lights-bridges.json` in the agent
//! folder (id, last address, the certificate's fingerprint; nothing secret) and the bridge's keys in the
//! keychain (in QA, `lights-secrets.json`, `0600`).

use serde_json::{Map, Value, json};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

const SERVICE: &str = "xyz.nu9ve.agent.lights";

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Saved {
    /// `hue:bridge:<native>`.
    pub id: String,
    pub address: String,
    pub port: u16,
    /// The certificate's SHA-256, hex.
    pub pin: String,
    pub name: Option<String>,
    pub model: Option<String>,
}

fn bridges_file(dir: &Path) -> PathBuf {
    dir.join("lights-bridges.json")
}

pub fn bridges(dir: &Path) -> Vec<Saved> {
    let Ok(bytes) = fs::read(bridges_file(dir)) else {
        return Vec::new();
    };
    let Ok(v) = serde_json::from_slice::<Value>(&bytes) else {
        return Vec::new();
    };
    v["bridges"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|b| {
            Some(Saved {
                id: b["id"].as_str()?.to_owned(),
                address: b["address"].as_str()?.to_owned(),
                port: u16::try_from(b["port"].as_u64()?).ok()?,
                pin: b["pin"].as_str()?.to_owned(),
                name: b["name"].as_str().map(str::to_owned),
                model: b["model"].as_str().map(str::to_owned),
            })
        })
        .collect()
}

/// Adds or replaces one bridge, by id.
pub fn save(dir: &Path, bridge: &Saved) -> io::Result<()> {
    let mut all = bridges(dir);
    all.retain(|b| b.id != bridge.id);
    all.push(bridge.clone());
    let list: Vec<Value> = all
        .iter()
        .map(|b| {
            json!({"id": b.id, "address": b.address, "port": b.port, "pin": b.pin,
                "name": b.name, "model": b.model})
        })
        .collect();
    let text = json!({"contract": "nu9ve-lights/1", "bridges": list}).to_string();
    fs::create_dir_all(dir)?;
    nu9ve_fs::atomic_write(&bridges_file(dir), text.as_bytes()).map_err(io::Error::other)
}

fn secrets_file(dir: &Path) -> PathBuf {
    dir.join("lights-secrets.json")
}

fn qa_secrets(dir: &Path) -> Map<String, Value> {
    fs::read(secrets_file(dir))
        .ok()
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok())
        .and_then(|v| v.as_object().cloned())
        .unwrap_or_default()
}

/// The bridge's keys: `{"key", "client_key"}`.
pub fn secret(dir: &Path, bridge: &str) -> io::Result<Option<Value>> {
    if super::super::qa() {
        return Ok(qa_secrets(dir).get(bridge).cloned());
    }
    #[cfg(target_os = "macos")]
    {
        match security_framework::passwords::get_generic_password(SERVICE, bridge) {
            Ok(bytes) => Ok(serde_json::from_slice(&bytes).ok()),
            Err(e) if e.code() == -25300 => Ok(None), // errSecItemNotFound
            Err(e) => Err(io::Error::other(format!("keychain: {e}"))),
        }
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (dir, bridge, SERVICE);
        Ok(None)
    }
}

pub fn store_secret(dir: &Path, bridge: &str, value: &Value) -> io::Result<()> {
    if super::super::qa() {
        let mut all = qa_secrets(dir);
        all.insert(bridge.to_owned(), value.clone());
        let path = secrets_file(dir);
        nu9ve_fs::atomic_write(&path, Value::Object(all).to_string().as_bytes())
            .map_err(io::Error::other)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
        }
        return Ok(());
    }
    #[cfg(target_os = "macos")]
    {
        security_framework::passwords::set_generic_password(
            SERVICE,
            bridge,
            value.to_string().as_bytes(),
        )
        .map_err(|e| io::Error::other(format!("keychain: {e}")))
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = (dir, bridge, value);
        Err(io::Error::new(
            io::ErrorKind::Unsupported,
            "the keychain of this system is not supported yet",
        ))
    }
}
