//! cloud_v1 end to end: a QA agent finds a cloud module (here a fake script that answers as the real one does:
//! `--json <command>`, the URL as a JSON line on stderr) and serves the account methods to an app over the suite
//! engine. A login waits for the "browser" (a file the test writes). No network, no keychain.
#![cfg(any(target_os = "macos", target_os = "linux"))]

use nu9ve_ipc::Record;
use serde_json::{Value, json};
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

const THUMBPRINT: &str = "3XFzUY_0ICYvULks6h-FpKw2Mlmc67CTmi3zcR6ri-8";

/// Answers like `nu9ve-cloud --json`, with its state in `$FAKE_CLOUD`: `in` when logged in, `browser` when the
/// person came back (with `deny` inside if they refused).
const FAKE: &str = r#"#!/bin/sh
s="$FAKE_CLOUD"
[ "$1" = "--json" ] || exit 2
shift
printf '%s\n' "$NU9VE_CLOUD_DIR" > "$s/cloud-dir"
device() { printf '{"name":"%s","platform":"macos","key_thumbprint":"THUMB","created_at":"2026-12-14T11:04:22Z","last_seen_at":"2026-12-14T11:04:22Z","current":true}' "$1"; }
out() { printf '{"ok":false,"error":{"code":"not_logged_in","message":"not logged in on this machine"}}\n'; exit 3; }
case "$1" in
  status) [ -f "$s/in" ] || out
    printf '{"ok":true,"data":{"principal":"0b5c3f9e-6a1d-4c2e-9f3a-7d8e1b2c4a5f","client_id":"nu9ve-agent","scopes":["devices:manage"],"device":%s}}\n' "$(device Mac)" ;;
  login) shift; printf '%s\n' "$*" > "$s/login-args"
    printf '{"login_url":"https://auth.example/auth?client_id=nu9ve-agent"}\n' >&2
    while [ ! -f "$s/browser" ]; do sleep 0.05; done
    if grep -q deny "$s/browser"; then
      printf '{"ok":false,"error":{"code":"auth","message":"authorization server: access_denied"}}\n'; exit 1
    fi
    touch "$s/in"
    printf '{"ok":true,"data":{"me":{},"device":%s,"created":true}}\n' "$(device Mac)" ;;
  devices) [ -f "$s/in" ] || out; printf '{"ok":true,"data":{"devices":[%s]}}\n' "$(device Mac)" ;;
  rename) [ -f "$s/in" ] || out; shift; for last; do :; done; printf '{"ok":true,"data":%s}\n' "$(device "$last")" ;;
  revoke) [ -f "$s/in" ] || out; printf '{"ok":true,"data":{"key_thumbprint":"%s","revoked_at":"2026-12-14T12:00:00Z"}}\n' "$2" ;;
  logout) rm -f "$s/in"; printf '{"ok":true,"data":{}}\n' ;;
  space-state) [ -f "$s/in" ] || out
    printf '{"ok":true,"data":{"space_id":"k7q2m9x4b8c1d5f6g0h3j7n2p4","epoch":1,"here":"ready","rotate":false,"pending":[{"key_thumbprint":"THUMB","name":"iPhone","platform":"ios","created_at":"2026-12-16T18:02:00Z","words":["uno","dos","tres","cuatro","cinco","seis"]}],"holders":[]}}\n' ;;
  device-approve) printf '%s\n' "$*" > "$s/approve-args"; cat > "$s/approve-input"
    if grep -q '"uno","dos","tres","cuatro","cinco","seis"' "$s/approve-input"; then
      printf '{"ok":true,"data":{"epoch":1}}\n'
    else printf '{"ok":false,"error":{"code":"words_mismatch","message":"not the words of that key"}}\n'; exit 1; fi ;;
  device-reject) printf '{"ok":true,"data":{"key_thumbprint":"%s","state":"rejected"}}\n' "$2" ;;
  space-recover) printf '%s\n' "$*" > "$s/recover-args"; cat > "$s/recover-input"; printf '{"ok":true,"data":{"epoch":2}}\n' ;;
  sync-state) printf '{"ok":true,"data":{"enabled":true,"feeds":[]}}\n' ;;
  sync-set) printf '{"ok":true,"data":{"enabled":%s}}\n' "$([ "$2" = on ] && echo true || echo false)" ;;
  sync-now) printf '%s\n' "$*" >> "$s/sync-calls"; printf '{"ok":true,"data":{"changed":0,"feeds":[]}}\n' ;;
  sync-forget) printf '%s\n' "$*" > "$s/forget-args"; printf '{"ok":true,"data":{"removed":true}}\n' ;;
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

struct Setup {
    _tmp: tempfile::TempDir,
    root: PathBuf,
    state: PathBuf,
    module: PathBuf,
}

fn setup(mode: u32) -> Setup {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path().to_owned();
    std::fs::create_dir_all(root.join("volumes")).unwrap();
    let state = root.join("fake");
    std::fs::create_dir_all(&state).unwrap();
    let bin = root.join("bin");
    std::fs::create_dir_all(&bin).unwrap();
    std::fs::set_permissions(&bin, std::fs::Permissions::from_mode(0o700)).unwrap();
    let module = bin.join("nu9ve-cloud");
    std::fs::write(&module, FAKE.replace("THUMB", THUMBPRINT)).unwrap();
    std::fs::set_permissions(&module, std::fs::Permissions::from_mode(mode)).unwrap();
    Setup {
        _tmp: tmp,
        root,
        state,
        module,
    }
}

fn command(s: &Setup, args: &[&str]) -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
    c.args(args)
        .env("NU9VE_AGENT_DIR", s.root.join("agent"))
        .env("NU9VE_DEVICE_FILE", s.root.join("device.json"))
        .env("NU9VE_ENGINES_DIR", s.root.join("engines"))
        .env("NU9VE_VOLUMES_DIR", s.root.join("volumes"))
        .env("NU9VE_CLOUD_BIN", &s.module)
        .env("FAKE_CLOUD", &s.state)
        .env_remove("NU9VE_CLOUD_DIR");
    c
}

fn serve(s: &Setup) -> (Child, Record) {
    let init = command(s, &["agent", "init"]).output().unwrap();
    assert!(
        init.status.success(),
        "{}",
        String::from_utf8_lossy(&init.stderr)
    );
    let child = command(s, &["agent", "serve"])
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .unwrap();
    let engines = s.root.join("engines");
    let suite = || match nu9ve_ipc::read_entry(&engines, "suite").ok()?? {
        nu9ve_ipc::Entry {
            state: nu9ve_ipc::State::Live(r),
            ..
        } => Some(r),
        _ => None,
    };
    assert!(eventually(10, || suite().is_some()));
    (child, suite().unwrap())
}

fn ask(record: &Record, method: &str, params: Value) -> Result<Value, String> {
    nu9ve_ipc::request(record, method, Some(params), None, Duration::from_secs(30))
        .map_err(|e| e.code.to_string())
}

fn browser(s: &Setup, answer: &str) {
    std::fs::write(s.state.join("browser"), answer).unwrap();
}

#[test]
fn an_app_logs_in_and_manages_devices_through_the_agent() {
    let s = setup(0o755);
    let (mut agent, record) = serve(&s);
    assert!(record.has_capability("cloud_v1"));

    assert_eq!(
        ask(&record, "cloud_state", json!({})).unwrap(),
        json!({"logged_in": false, "login": null})
    );
    assert_eq!(
        ask(&record, "cloud_devices", json!({})).unwrap_err(),
        "not_logged_in"
    );

    // The login answers at once with its URL and waits for the browser.
    let started = ask(
        &record,
        "cloud_login",
        json!({"device_name": "Mac de prueba", "open_browser": false}),
    )
    .unwrap();
    assert_eq!(started["state"], "waiting");
    assert_eq!(
        started["url"],
        "https://auth.example/auth?client_id=nu9ve-agent"
    );
    assert_eq!(
        std::fs::read_to_string(s.state.join("login-args"))
            .unwrap()
            .trim(),
        "--no-open --name Mac de prueba"
    );
    // A second app asking meanwhile gets the same login.
    let again = ask(&record, "cloud_login", json!({})).unwrap();
    assert_eq!(
        (&again["url"], &again["since"]),
        (&started["url"], &started["since"])
    );
    assert_eq!(
        ask(&record, "cloud_state", json!({})).unwrap()["login"]["state"],
        "waiting"
    );

    browser(&s, "ok");
    assert!(eventually(10, || {
        ask(&record, "cloud_state", json!({}))
            .is_ok_and(|v| v["logged_in"] == true && v["login"].is_null())
    }));
    let state = ask(&record, "cloud_state", json!({})).unwrap();
    assert_eq!(state["principal"], "0b5c3f9e-6a1d-4c2e-9f3a-7d8e1b2c4a5f");
    assert_eq!(state["device"]["key_thumbprint"], THUMBPRINT);
    // In QA the module keeps its secrets in the agent folder, never in the keychain.
    assert_eq!(
        std::fs::read_to_string(s.state.join("cloud-dir"))
            .unwrap()
            .trim(),
        s.root.join("agent").join("cloud").to_string_lossy()
    );

    assert_eq!(
        ask(&record, "cloud_devices", json!({})).unwrap()["devices"][0]["current"],
        true
    );
    // A name that looks like an option is still a name.
    assert_eq!(
        ask(&record, "cloud_device_rename", json!({"name": "--json"})).unwrap()["name"],
        "--json"
    );
    assert_eq!(
        ask(
            &record,
            "cloud_device_rename",
            json!({"key_thumbprint": "../x", "name": "a"})
        )
        .unwrap_err(),
        "invalid_params"
    );
    assert_eq!(
        ask(&record, "cloud_device_revoke", json!({})).unwrap_err(),
        "invalid_params"
    );
    assert_eq!(
        ask(
            &record,
            "cloud_device_revoke",
            json!({"key_thumbprint": THUMBPRINT})
        )
        .unwrap()["key_thumbprint"],
        THUMBPRINT
    );

    // A login the person refuses shows as failed, until the next one.
    std::fs::remove_file(s.state.join("browser")).unwrap();
    ask(&record, "cloud_login", json!({"open_browser": false})).unwrap();
    browser(&s, "deny");
    assert!(eventually(10, || {
        ask(&record, "cloud_state", json!({})).is_ok_and(|v| v["login"]["state"] == "failed")
    }));
    assert_eq!(
        ask(&record, "cloud_state", json!({})).unwrap()["login"]["code"],
        "auth_error"
    );

    // One that is cancelled leaves nothing behind.
    std::fs::remove_file(s.state.join("browser")).unwrap();
    ask(&record, "cloud_login", json!({"open_browser": false})).unwrap();
    assert_eq!(
        ask(&record, "cloud_login_cancel", json!({})).unwrap(),
        json!({"cancelled": true})
    );
    assert_eq!(
        ask(&record, "cloud_login_cancel", json!({})).unwrap(),
        json!({"cancelled": false})
    );
    assert!(ask(&record, "cloud_state", json!({})).unwrap()["login"].is_null());

    assert_eq!(
        ask(&record, "cloud_logout", json!({})).unwrap(),
        json!({"logged_in": false})
    );
    assert_eq!(
        ask(&record, "cloud_state", json!({})).unwrap()["logged_in"],
        false
    );

    browser(&s, "ok");
    let _ = agent.kill();
    let _ = agent.wait();
}

#[test]
fn a_module_others_can_change_is_not_used() {
    let s = setup(0o777);
    let (mut agent, record) = serve(&s);
    assert!(!record.has_capability("cloud_v1"));
    assert_eq!(
        ask(&record, "cloud_state", json!({})).unwrap_err(),
        "unknown_method"
    );
    let _ = agent.kill();
    let _ = agent.wait();
}

#[test]
fn no_module_no_cloud() {
    let s = setup(0o755);
    std::fs::remove_file(&s.module).unwrap();
    let (mut agent, record) = serve(&s);
    assert!(!record.has_capability("cloud_v1"));
    let _ = agent.kill();
    let _ = agent.wait();
}

fn read(s: &Setup, name: &str) -> String {
    std::fs::read_to_string(s.state.join(name)).unwrap_or_default()
}

#[test]
fn the_agent_asks_for_passes_and_serves_the_space_and_the_sources() {
    let s = setup(0o755);
    let (mut agent, record) = serve(&s);
    // A pass when the agent starts (it starts at login).
    assert!(eventually(10, || read(&s, "sync-calls").contains("--reason start")));
    assert_eq!(
        ask(&record, "cloud_sync_now", json!({})).unwrap(),
        json!({"started": true})
    );
    assert!(eventually(10, || read(&s, "sync-calls").contains("--reason asked")));
    let state = ask(&record, "cloud_sync_state", json!({})).unwrap();
    assert_eq!(state["enabled"], true);
    assert!(state["last_poll_at"].is_string(), "{state}");
    assert!(state["next_poll_at"].is_string(), "{state}");

    browser(&s, "ok");
    std::fs::write(s.state.join("in"), "").unwrap();
    let space = ask(&record, "cloud_space_state", json!({})).unwrap();
    assert_eq!(space["here"], "ready");
    assert_eq!(space["pending"][0]["words"][5], "seis");

    // The six words go on the module's standard input, never in its arguments.
    let words = json!(["uno", "dos", "tres", "cuatro", "cinco", "seis"]);
    assert_eq!(
        ask(
            &record,
            "cloud_device_approve",
            json!({"key_thumbprint": THUMBPRINT, "words": words})
        )
        .unwrap(),
        json!({"epoch": 1})
    );
    assert_eq!(
        read(&s, "approve-args").trim(),
        format!("device-approve {THUMBPRINT}")
    );
    assert!(read(&s, "approve-input").contains("cuatro"));
    let other = json!(["uno", "dos", "tres", "cuatro", "cinco", "siete"]);
    assert_eq!(
        ask(
            &record,
            "cloud_device_approve",
            json!({"key_thumbprint": THUMBPRINT, "words": other})
        )
        .unwrap_err(),
        "words_mismatch"
    );
    assert_eq!(
        ask(
            &record,
            "cloud_device_approve",
            json!({"key_thumbprint": THUMBPRINT, "words": ["uno"]})
        )
        .unwrap_err(),
        "invalid_params"
    );
    assert_eq!(
        ask(
            &record,
            "cloud_device_reject",
            json!({"key_thumbprint": THUMBPRINT})
        )
        .unwrap()["state"],
        "rejected"
    );

    // The 24 words too.
    assert_eq!(
        ask(
            &record,
            "cloud_space_recover",
            json!({"words": "semana obra demora"})
        )
        .unwrap(),
        json!({"epoch": 2})
    );
    assert_eq!(read(&s, "recover-args").trim(), "space-recover");
    assert!(read(&s, "recover-input").contains("semana obra demora"));

    assert_eq!(
        ask(&record, "cloud_sync_set", json!({"enabled": false})).unwrap(),
        json!({"enabled": false})
    );
    assert_eq!(
        ask(
            &record,
            "cloud_sync_forget",
            json!({"device_id": "8a1f2b3c-4d5e-4f60-8a71-b2c3d4e5f607", "app": "example-app"})
        )
        .unwrap(),
        json!({"removed": true})
    );
    assert_eq!(
        read(&s, "forget-args").trim(),
        "sync-forget 8a1f2b3c-4d5e-4f60-8a71-b2c3d4e5f607 example-app"
    );
    assert_eq!(
        ask(
            &record,
            "cloud_sync_forget",
            json!({"device_id": "M1", "app": "example-app"})
        )
        .unwrap_err(),
        "invalid_params"
    );

    agent.kill().unwrap();
    let _ = agent.wait();
}
