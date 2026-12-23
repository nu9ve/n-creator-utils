//! What the agent keeps of each paired bridge (nu9ve-lights-v1 §9): `lights-bridges.json` in the agent
//! folder (id, last address, the certificate's fingerprint; nothing secret) and the bridge's keys in the
//! keychain (in QA, `lights-secrets.json`, `0600`). And the Kasa devices it has found (§10):
//! `lights-kasa.json`, so they are listed after a restart even if the local network is refused.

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

fn kasa_file(dir: &Path) -> PathBuf {
    dir.join("lights-kasa.json")
}

/// A Kasa device not seen for this long is forgotten (seconds).
pub const KASA_FORGET_AFTER: u64 = 30 * 24 * 3600;

/// The Kasa devices found before, with when each was last seen (Unix seconds), as the file has them.
pub fn kasa(dir: &Path) -> Vec<(nu9ve_kasa::Found, u64)> {
    let Ok(bytes) = fs::read(kasa_file(dir)) else {
        return Vec::new();
    };
    let Ok(v) = serde_json::from_slice::<Value>(&bytes) else {
        return Vec::new();
    };
    v["devices"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|d| Some((nu9ve_kasa::from_saved(d)?, d["seen_at"].as_u64()?)))
        .collect()
}

/// Writes the known devices, leaving out those not seen since `now - KASA_FORGET_AFTER`; returns what stays.
pub fn save_kasa(
    dir: &Path,
    devices: Vec<(nu9ve_kasa::Found, u64)>,
    now: u64,
) -> io::Result<Vec<(nu9ve_kasa::Found, u64)>> {
    let kept: Vec<_> = devices
        .into_iter()
        .filter(|(_, seen)| now.saturating_sub(*seen) <= KASA_FORGET_AFTER)
        .collect();
    let list: Vec<Value> = kept
        .iter()
        .map(|(f, seen)| {
            let mut v = nu9ve_kasa::to_saved(f);
            v["seen_at"] = json!(seen);
            v
        })
        .collect();
    let text = json!({"contract": "nu9ve-lights/1", "devices": list}).to_string();
    fs::create_dir_all(dir)?;
    nu9ve_fs::atomic_write(&kasa_file(dir), text.as_bytes()).map_err(io::Error::other)?;
    Ok(kept)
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
    #[cfg(windows)]
    {
        let found = super::super::wincred::get(SERVICE, bridge)?;
        Ok(found.and_then(|bytes| serde_json::from_slice(&bytes).ok()))
    }
    #[cfg(not(any(target_os = "macos", windows)))]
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
    #[cfg(windows)]
    {
        super::super::wincred::set(SERVICE, bridge, value.to_string().as_bytes())
    }
    #[cfg(not(any(target_os = "macos", windows)))]
    {
        let _ = (dir, bridge, value);
        Err(io::Error::new(
            io::ErrorKind::Unsupported,
            "the keychain of this system is not supported yet",
        ))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(id: &str, kind: &str) -> nu9ve_kasa::Found {
        nu9ve_kasa::Found {
            device_id: id.into(),
            address: "192.168.1.40".parse().unwrap(),
            mac: Some("5C-E9-31-00-00-01".into()),
            model: Some("KL125(US)".into()),
            firmware: Some("1.0.9".into()),
            alias: Some("Lámpara".into()),
            kind: Some(kind.into()),
            encryption: None,
            sysinfo: Some(json!({"deviceId": id, "light_state": {"on_off": 1}})),
        }
    }

    #[test]
    fn known_kasa_devices_survive_a_restart_and_are_forgotten_after_a_month() {
        let dir = tempfile::tempdir().unwrap();
        assert!(kasa(dir.path()).is_empty());
        let lamp = found("8006A1B2", "IOT.SMARTBULB");
        let old = found("8006C3D4", "IOT.SMARTPLUGSWITCH");
        let now = 2_000_000_000;
        let kept = save_kasa(
            dir.path(),
            vec![(lamp.clone(), now), (old, now - KASA_FORGET_AFTER - 1)],
            now,
        )
        .unwrap();
        assert_eq!(kept, vec![(lamp.clone(), now)]);
        assert_eq!(kasa(dir.path()), vec![(lamp, now)]);
    }

    #[test]
    fn a_camera_saved_before_the_filter_is_forgotten() {
        let dir = tempfile::tempdir().unwrap();
        let camera = nu9ve_kasa::to_saved(&found("c0a1b2c3", "SMART.IPCAMERA"));
        let mut lamp = nu9ve_kasa::to_saved(&found("8006A1B2", "IOT.SMARTBULB"));
        lamp["seen_at"] = json!(1);
        let mut cam = camera;
        cam["seen_at"] = json!(1);
        std::fs::write(
            kasa_file(dir.path()),
            json!({"devices": [cam, lamp]}).to_string(),
        )
        .unwrap();
        let ids: Vec<String> = kasa(dir.path())
            .into_iter()
            .map(|(f, _)| f.device_id)
            .collect();
        assert_eq!(ids, ["8006A1B2"]);
    }
}
