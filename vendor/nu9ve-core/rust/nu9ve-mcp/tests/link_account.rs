//! nu9ve-link-v1 §2.1 and §3 `changed`, end to end: two QA agents (the M1 and the M4) of one account, whose cloud
//! module is a script over a shared folder. Nobody pairs them by hand. Nothing touches the person's machines,
//! keychain, network or account.
#![cfg(any(target_os = "macos", target_os = "linux"))]

use serde_json::{Value, json};
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

/// The account is `$CLOUD`: `docs/<me>` is what each machine publishes, `name-<me>` its name there, `gone-<me>` a
/// revoked one, `down` no network, `broken` one document that does not open.
const MODULE: &str = r#"#!/bin/sh
[ "$1" = "--json" ] || exit 2
shift
fail() { printf '{"ok":false,"error":{"code":"%s","message":"-"}}\n' "$1"; exit 1; }
[ -f "$CLOUD/down" ] && fail cloud_unreachable
[ -f "$CLOUD/gone-$ME" ] && fail device_revoked
printf '%s\n' "$1" >> "$CLOUD/calls-$ME"
case "$1" in
  status) printf '{"ok":true,"data":{"device":{"name":"%s"}}}\n' "$(cat "$CLOUD/name-$ME")" ;;
  rename) printf '%s' "$2" > "$CLOUD/name-$ME"; printf '{"ok":true,"data":{}}\n' ;;
  sync-now) printf '{"ok":true,"data":{"changed":0,"feeds":[]}}\n' ;;
  logout) printf '{"ok":true,"data":{}}\n' ;;
  doc-set) if [ "$3" = on ]; then touch "$CLOUD/on-$ME"; else rm -f "$CLOUD/on-$ME" "$CLOUD/docs/$ME"; fi
    printf '{"ok":true,"data":{}}\n' ;;
  doc-publish) [ -f "$CLOUD/on-$ME" ] || fail not_enabled
    cat > "$CLOUD/docs/$ME"; printf '{"ok":true,"data":{"published":true}}\n' ;;
  devices) l=""; for f in "$CLOUD"/name-*; do d=${f##*/name-}; [ -f "$CLOUD/gone-$d" ] && continue
      l="${l:+$l,}{\"key_thumbprint\":\"t-$d\"}"; done
    printf '{"ok":true,"data":{"devices":[%s]}}\n' "$l" ;;
  doc-read) l=""; r=0; for f in "$CLOUD"/docs/*; do [ -f "$f" ] || continue; d=${f##*/}
      [ "$d" = "$ME" ] && continue; [ -f "$CLOUD/gone-$d" ] && continue
      if [ -f "$CLOUD/broken" ]; then r=1; continue; fi
      id=$(sed 's/.*"device_id":"\([^"]*\)".*/\1/' "$f")
      l="${l:+$l,}{\"device_id\":\"$id\",\"writer\":{\"key_thumbprint\":\"t-$d\"},\"document_untrusted\":$(cat "$f")}"; done
    printf '{"ok":true,"data":{"docs":[%s],"refused":%s}}\n' "$l" "$r" ;;
  *) exit 2 ;;
esac
"#;

fn eventually(secs: u64, mut check: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + Duration::from_secs(secs);
    while Instant::now() < deadline {
        if check() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    false
}

fn read_json(path: &Path) -> Option<Value> {
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

struct Machine {
    root: PathBuf,
    cloud: PathBuf,
    module: PathBuf,
    name: String,
    id: String,
    serving: Option<Child>,
}

impl Machine {
    fn new(tmp: &Path, cloud: &Path, module: &Path, name: &str) -> Self {
        let root = tmp.join(name);
        std::fs::create_dir_all(root.join("engines")).unwrap();
        std::fs::write(
            cloud.join(format!("name-{name}")),
            format!("{name} account"),
        )
        .unwrap();
        let mut m = Machine {
            root,
            cloud: cloud.into(),
            module: module.into(),
            name: name.into(),
            id: String::new(),
            serving: None,
        };
        m.id = m.ok(&["init"])["device_id"].as_str().unwrap().to_owned();
        m
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut command = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
        command
            .arg("agent")
            .args(args)
            .env("NU9VE_AGENT_DIR", self.root.join("agent"))
            .env("NU9VE_DEVICE_FILE", self.root.join("device.json"))
            .env("NU9VE_ENGINES_DIR", self.root.join("engines"))
            .env("NU9VE_VOLUMES_DIR", self.root.join("volumes"))
            .env("NU9VE_CLOUD_BIN", &self.module)
            .env("CLOUD", &self.cloud)
            .env("ME", &self.name)
            .env("NU9VE_LINK_BIND", "127.0.0.1:0")
            .env("NU9VE_LINK_BONJOUR", "0")
            .env("NU9VE_AGENT_EVERY_SECS", "3600");
        command
    }

    fn ok(&self, args: &[&str]) -> Value {
        let out = self.command(args).output().unwrap();
        assert!(
            out.status.success(),
            "{args:?}: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        serde_json::from_slice(&out.stdout).unwrap()
    }

    fn call(&self, method: &str, arguments: Value) -> Value {
        self.ok(&["call", method, &arguments.to_string()])
    }

    /// One pass of the cloud, waited for.
    fn pass(&self) {
        self.call("cloud_sync_now", json!({}));
    }

    fn peers(&self) -> Vec<String> {
        self.call("link_peers", json!({}))["peers"]
            .as_array()
            .unwrap()
            .iter()
            .map(|p| p["device_id"].as_str().unwrap().to_owned())
            .collect()
    }

    fn serve(&mut self) {
        let listen = self.root.join("agent/link/listen.json");
        let child = self
            .command(&["serve"])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        self.serving = Some(child);
        assert!(eventually(20, || listen.is_file() && self.suite().is_some()));
    }

    fn address(&self) -> String {
        let listen = read_json(&self.root.join("agent/link/listen.json")).unwrap();
        format!("127.0.0.1:{}", listen["port"])
    }

    fn suite(&self) -> Option<nu9ve_ipc::Record> {
        match nu9ve_ipc::read_entry(&self.root.join("engines"), "suite").ok()?? {
            nu9ve_ipc::Entry {
                state: nu9ve_ipc::State::Live(r),
                ..
            } => Some(r),
            _ => None,
        }
    }

    /// To the serving agent, as an app asks.
    fn ask(&self, method: &str, params: Value) -> Value {
        nu9ve_ipc::request(
            &self.suite().unwrap(),
            method,
            Some(params),
            None,
            Duration::from_secs(30),
        )
        .unwrap()
    }

    fn notices(&self) -> u64 {
        read_json(&self.root.join("agent/link/notices.qa.json"))
            .and_then(|v| v.as_u64())
            .unwrap_or(0)
    }
}

impl Drop for Machine {
    fn drop(&mut self) {
        if let Some(mut child) = self.serving.take() {
            let _ = Command::new("kill")
                .args(["-TERM", &child.id().to_string()])
                .status();
            if !eventually(10, || matches!(child.try_wait(), Ok(Some(_)))) {
                let _ = child.kill();
            }
        }
    }
}

fn account(tmp: &Path) -> (PathBuf, PathBuf) {
    let cloud = tmp.join("cloud");
    std::fs::create_dir_all(cloud.join("docs")).unwrap();
    let bin = tmp.join("bin");
    std::fs::create_dir_all(&bin).unwrap();
    std::fs::set_permissions(&bin, std::fs::Permissions::from_mode(0o700)).unwrap();
    let module = bin.join("nu9ve-cloud");
    std::fs::write(&module, MODULE).unwrap();
    std::fs::set_permissions(&module, std::fs::Permissions::from_mode(0o755)).unwrap();
    (cloud, module)
}

#[test]
fn two_machines_of_the_account_are_peers_without_pairing_them() {
    let tmp = tempfile::tempdir().unwrap();
    let (cloud, module) = account(tmp.path());
    let m1 = Machine::new(tmp.path(), &cloud, &module, "M1");
    let m4 = Machine::new(tmp.path(), &cloud, &module, "M4");
    let none: Vec<String> = Vec::new();
    m1.pass();
    assert_eq!(m1.peers(), none, "the M4 has not published yet");
    m4.pass();
    m1.pass();
    assert_eq!(m1.peers(), [m4.id.as_str()]);
    assert_eq!(m4.peers(), [m1.id.as_str()]);
    let shown = m1.call("link_peers", json!({}))["peers"][0].clone();
    assert_eq!(shown["paired_by"], "account");
    assert_eq!(shown["key_thumbprint"], "t-M4");
    assert_eq!(shown["name_untrusted"], "M4 account");

    // No network, or a document that does not open: nothing changes.
    for state in ["down", "broken"] {
        std::fs::write(cloud.join(state), "").unwrap();
        m1.pass();
        assert_eq!(m1.peers(), [m4.id.as_str()], "{state}");
        std::fs::remove_file(cloud.join(state)).unwrap();
    }

    // Disconnected on the M1: it stays so on every pass, until the person connects it again.
    let off = m1.call("link_account", json!({"device": m4.id, "enabled": false}));
    assert_eq!(off["off"][0]["device_id"], m4.id.as_str());
    m1.pass();
    assert_eq!(m1.peers(), none);
    m1.call("link_account", json!({"device": m4.id, "enabled": true}));
    m1.pass();
    assert_eq!(m1.peers(), [m4.id.as_str()]);
    // Unpaired from the command line is the same.
    m1.ok(&["unpair", &m4.id]);
    m1.pass();
    assert_eq!(m1.peers(), none);
    m1.call("link_account", json!({"device": m4.id, "enabled": true}));
    m1.pass();

    // Off on the M4 for all: its key leaves the account, and the M1 stops having it.
    m4.call("link_account", json!({"enabled": false}));
    assert_eq!(m4.peers(), none);
    m4.pass();
    m1.pass();
    assert_eq!(m1.peers(), none);
    m4.call("link_account", json!({"enabled": true}));
    m4.pass();
    m1.pass();
    assert_eq!(m1.peers(), [m4.id.as_str()]);

    // Revoked in the account: neither has the other, even while a document of another machine does not open.
    std::fs::write(cloud.join("gone-M4"), "").unwrap();
    std::fs::write(cloud.join("broken"), "").unwrap();
    m1.pass();
    m4.pass();
    assert_eq!(m1.peers(), none);
    assert_eq!(m4.peers(), none);
}

#[test]
fn one_name_in_the_account_and_here() {
    let tmp = tempfile::tempdir().unwrap();
    let (cloud, module) = account(tmp.path());
    let m4 = Machine::new(tmp.path(), &cloud, &module, "M4");
    let here = || m4.ok(&["status"])["name"].as_str().unwrap().to_owned();
    let there = || std::fs::read_to_string(cloud.join("name-M4")).unwrap();
    // A machine with the name it got by itself takes the account's.
    m4.pass();
    assert_eq!(
        (here(), there()),
        ("M4 account".into(), "M4 account".into())
    );
    // Renamed here, and then in the account from another machine.
    m4.ok(&["name", "M4"]);
    m4.pass();
    assert_eq!((here(), there()), ("M4".into(), "M4".into()));
    std::fs::write(cloud.join("name-M4"), "Estudio").unwrap();
    m4.pass();
    assert_eq!((here(), there()), ("Estudio".into(), "Estudio".into()));
}

#[test]
fn a_change_of_offers_reaches_the_other_machine_once() {
    let tmp = tempfile::tempdir().unwrap();
    let (cloud, module) = account(tmp.path());
    let mut m1 = Machine::new(tmp.path(), &cloud, &module, "M1");
    let mut m4 = Machine::new(tmp.path(), &cloud, &module, "M4");
    m1.pass();
    m4.pass();
    m1.pass();
    m1.serve();
    m4.serve();
    m4.ask(
        "link_address",
        json!({"device": m1.id, "address": m1.address()}),
    );
    m1.ask(
        "link_address",
        json!({"device": m4.id, "address": m4.address()}),
    );
    let capture = m4.root.join("capture");
    std::fs::create_dir_all(&capture).unwrap();
    std::fs::write(capture.join("a.mov"), b"movie").unwrap();
    std::fs::write(capture.join("b.mov"), b"movie").unwrap();
    std::thread::sleep(Duration::from_secs(1));
    let before = m1.notices();
    // Two offers together are one notice, and it says what to read: nothing travels in it.
    for file in ["a.mov", "b.mov"] {
        m4.ask(
            "link_offer",
            json!({"app": "media", "root": capture, "files": [{"path": file}]}),
        );
    }
    assert!(eventually(10, || m1.notices() > before));
    std::thread::sleep(Duration::from_secs(2));
    assert_eq!(m1.notices(), before + 1);
    let remote = m1.ask("link_remote", json!({"device": m4.id}));
    assert_eq!(remote["offers_untrusted"].as_array().unwrap().len(), 2);
    // Reading is not a change.
    assert_eq!(m1.notices(), before + 1);
}
