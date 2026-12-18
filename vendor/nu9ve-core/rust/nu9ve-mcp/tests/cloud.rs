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
  sync-now) printf '%s\n' "$*" >> "$s/sync-calls"
    printf '{"ok":true,"data":{"changed":0,"feeds":[],"published":[{"app":"example-app","published":true,"seq":3,"compacted":false}]}}\n' ;;
  publish-state) docs=""
    for f in "$s"/doc-on-*; do [ -f "$f" ] || continue; d=$(cat "$f")
      v=$(wc -l < "$s/doc-published" 2>/dev/null || echo 0); v=$((v + 0))
      docs="${docs:+$docs,}{\"doc\":\"$d\",\"version\":$v,\"published_at\":null}"; done
    printf '{"ok":true,"data":{"apps":[],"docs":[%s]}}\n' "$docs" ;;
  publish-set) printf '%s\n' "$*" > "$s/publish-set-args"
    printf '{"ok":true,"data":{"app":"%s","enabled":%s}}\n' "$2" "$([ "$3" = on ] && echo true || echo false)" ;;
  doc-set) n=$(printf '%s' "$2" | tr / _)
    if [ "$3" = on ]; then printf '%s' "$2" > "$s/doc-on-$n"; else rm -f "$s/doc-on-$n"; fi
    printf '{"ok":true,"data":{"doc":"%s","enabled":%s}}\n' "$2" "$([ "$3" = on ] && echo true || echo false)" ;;
  doc-publish) n=$(printf '%s' "$2" | tr / _)
    if [ ! -f "$s/doc-on-$n" ]; then
      printf '{"ok":false,"error":{"code":"not_enabled","message":"this machine does not publish that document"}}\n'; exit 1; fi
    cat >> "$s/doc-published"; printf '\n' >> "$s/doc-published"; v=$(wc -l < "$s/doc-published")
    printf '{"ok":true,"data":{"doc":"%s","published":true,"version":%d}}\n' "$2" "$v" ;;
  doc-read) printf '{"ok":true,"data":{"doc":"%s","docs":[],"refused":0}}\n' "$2" ;;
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
        .env("NU9VE_CLOUD_DOC_EVERY_MS", "1500")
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
    // The module wrote its call before it answered: until the start pass ends, a new one does not start.
    assert!(eventually(10, || {
        ask(&record, "cloud_sync_now", json!({})).unwrap() == json!({"started": true})
    }));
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

fn snapshot(device_id: &str, taken_at: &str) -> Value {
    json!({"contract": "nu9ve-projects-snapshot/1", "device_id": device_id, "device_name": "Mac de prueba",
        "taken_at": taken_at, "code": []})
}

fn lines(s: &Setup, name: &str) -> Vec<String> {
    read(s, name).lines().map(str::to_owned).collect()
}

#[test]
fn the_agent_publishes_what_the_person_turned_on() {
    let s = setup(0o755);
    let (mut agent, record) = serve(&s);
    std::fs::write(s.state.join("in"), "").unwrap();
    let device: Value =
        serde_json::from_str(&std::fs::read_to_string(s.root.join("device.json")).unwrap())
            .unwrap();
    let me = device["device_id"].as_str().unwrap();
    let doc = "nu9ve-projects-snapshot/1";

    // An app's folder, with what it already had.
    assert_eq!(
        ask(
            &record,
            "cloud_publish_set",
            json!({"app": "example-app", "enabled": true, "history": true})
        )
        .unwrap(),
        json!({"app": "example-app", "enabled": true})
    );
    assert_eq!(
        read(&s, "publish-set-args").trim(),
        "publish-set example-app on --with-history"
    );
    ask(
        &record,
        "cloud_publish_set",
        json!({"app": "example-app", "enabled": false}),
    )
    .unwrap();
    assert_eq!(
        read(&s, "publish-set-args").trim(),
        "publish-set example-app off"
    );
    for bad in [
        json!({"app": "Example", "enabled": true}),
        json!({"app": "example-app"}),
        json!({"app": "example-app", "enabled": false, "history": true}),
    ] {
        assert_eq!(
            ask(&record, "cloud_publish_set", bad.clone()).unwrap_err(),
            "invalid_params",
            "{bad}"
        );
    }
    // What the last pass published shows in the sync state.
    assert!(eventually(10, || {
        ask(&record, "cloud_sync_state", json!({})).is_ok_and(|v| {
            v["published"][0]["app"] == "example-app" && v["publish_error"].is_null()
        })
    }));

    // A document the person did not turn on does not go out.
    let first = snapshot(me, "2026-12-18T10:00:00Z");
    assert_eq!(
        ask(
            &record,
            "cloud_doc_publish",
            json!({"doc": doc, "document": first})
        )
        .unwrap_err(),
        "not_enabled"
    );
    assert_eq!(
        ask(
            &record,
            "cloud_doc_set",
            json!({"doc": doc, "enabled": true})
        )
        .unwrap(),
        json!({"doc": doc, "enabled": true})
    );
    // The agent checks a snapshot before the module sees it: valid, and of this machine.
    let bad_time = snapshot(me, "ayer");
    let other = snapshot(
        "8a1f2b3c-4d5e-4f60-8a71-b2c3d4e5f607",
        "2026-12-18T10:00:00Z",
    );
    for (name, params) in [
        ("not a time", json!({"doc": doc, "document": bad_time})),
        ("another machine", json!({"doc": doc, "document": other})),
        ("no document", json!({"doc": doc})),
        ("a bad name", json!({"doc": "Projects", "document": {}})),
    ] {
        assert_eq!(
            ask(&record, "cloud_doc_publish", params).unwrap_err(),
            "invalid_params",
            "{name}"
        );
    }
    assert!(read(&s, "doc-published").is_empty());

    // The first goes out at once; the next ones in the same minute wait, and the newest goes out when it ends.
    let sent = ask(
        &record,
        "cloud_doc_publish",
        json!({"doc": doc, "document": first}),
    )
    .unwrap();
    assert_eq!(
        (&sent["published"], &sent["version"], &sent["waiting"]),
        (&json!(true), &json!(1), &json!(false))
    );
    let second = snapshot(me, "2026-12-18T10:00:01Z");
    let third = snapshot(me, "2026-12-18T10:00:02Z");
    let waiting = ask(
        &record,
        "cloud_doc_publish",
        json!({"doc": doc, "document": second}),
    )
    .unwrap();
    assert_eq!(
        (&waiting["published"], &waiting["waiting"]),
        (&json!(false), &json!(true))
    );
    assert!(waiting["due_at"].is_string(), "{waiting}");
    ask(
        &record,
        "cloud_doc_publish",
        json!({"doc": doc, "document": third}),
    )
    .unwrap();
    let state = ask(&record, "cloud_publish_state", json!({})).unwrap();
    assert_eq!(state["docs"][0]["doc"], doc);
    assert_eq!(state["docs"][0]["waiting"], true, "{state}");
    assert_eq!(lines(&s, "doc-published").len(), 1);
    assert!(eventually(10, || lines(&s, "doc-published").len() == 2));
    let published: Vec<Value> = lines(&s, "doc-published")
        .iter()
        .map(|l| serde_json::from_str(l).unwrap())
        .collect();
    assert_eq!(published, [first, third]);
    assert_eq!(
        ask(&record, "cloud_publish_state", json!({})).unwrap()["docs"][0]["waiting"],
        false
    );

    // Turned off, nothing of it waits.
    let fourth = snapshot(me, "2026-12-18T10:00:03Z");
    assert_eq!(
        ask(
            &record,
            "cloud_doc_publish",
            json!({"doc": doc, "document": fourth})
        )
        .unwrap()["waiting"],
        true
    );
    ask(
        &record,
        "cloud_doc_set",
        json!({"doc": doc, "enabled": false}),
    )
    .unwrap();
    std::thread::sleep(Duration::from_millis(2500));
    assert_eq!(lines(&s, "doc-published").len(), 2);

    assert_eq!(
        ask(&record, "cloud_doc_read", json!({"doc": doc})).unwrap(),
        json!({"doc": doc, "docs": [], "refused": 0})
    );
    assert_eq!(
        ask(&record, "cloud_doc_read", json!({"doc": "x"})).unwrap_err(),
        "invalid_params"
    );

    agent.kill().unwrap();
    let _ = agent.wait();
}
