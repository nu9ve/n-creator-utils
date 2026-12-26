//! cloud_v1 end to end: a QA agent finds a cloud module (here a fake one that answers as the real one does:
//! `--json <command>`, the URL as a JSON line on stderr) and serves the account methods to an app over the suite
//! engine. A login waits for the "browser" (a file the test writes). No network, no keychain.

use nu9ve_ipc::Record;
use serde_json::{Value, json};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::OnceLock;
use std::time::{Duration, Instant};

const THUMBPRINT: &str = "3XFzUY_0ICYvULks6h-FpKw2Mlmc67CTmi3zcR6ri-8";

/// The fake module (`common/fake_cloud.rs`), compiled once for this run.
fn fake_module() -> &'static PathBuf {
    static BUILT: OnceLock<PathBuf> = OnceLock::new();
    BUILT.get_or_init(|| {
        let out = PathBuf::from(env!("CARGO_TARGET_TMPDIR")).join(format!(
            "fake-cloud-{}{}",
            std::process::id(),
            std::env::consts::EXE_SUFFIX
        ));
        let built = Command::new(std::env::var_os("RUSTC").unwrap_or("rustc".into()))
            .current_dir(env!("CARGO_MANIFEST_DIR"))
            .args(["--edition", "2024", "tests/common/fake_cloud.rs", "-o"])
            .arg(&out)
            .output()
            .unwrap();
        assert!(
            built.status.success(),
            "{}",
            String::from_utf8_lossy(&built.stderr)
        );
        out
    })
}

/// Only this user can change the module, or anyone.
#[derive(Clone, Copy, PartialEq)]
enum Access {
    Ours,
    Everyone,
}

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

fn setup(access: Access) -> Setup {
    let tmp = tempfile::tempdir().unwrap();
    let root = tmp.path().to_owned();
    std::fs::create_dir_all(root.join("volumes")).unwrap();
    let state = root.join("fake");
    std::fs::create_dir_all(&state).unwrap();
    let bin = root.join("bin");
    std::fs::create_dir_all(&bin).unwrap();
    let module = bin.join(format!("nu9ve-cloud{}", std::env::consts::EXE_SUFFIX));
    std::fs::copy(fake_module(), &module).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = |p: &PathBuf, m| {
            std::fs::set_permissions(p, std::fs::Permissions::from_mode(m)).unwrap()
        };
        mode(&bin, 0o700);
        mode(&module, if access == Access::Ours { 0o755 } else { 0o777 });
    }
    #[cfg(windows)]
    if access == Access::Everyone {
        let out = Command::new("icacls")
            .arg(&module)
            .args(["/grant", "*S-1-1-0:(M)"])
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
    }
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
    let s = setup(Access::Ours);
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
    // The licenses of the account, for one app or all of them; a product that is not one never reaches the module.
    let licenses = ask(&record, "cloud_licenses", json!({"product": "studio"})).unwrap();
    assert_eq!(licenses["licenses"][0]["state"], "active");
    let asked = || std::fs::read_to_string(s.state.join("licenses-args")).unwrap();
    assert_eq!(asked(), "studio");
    ask(&record, "cloud_licenses", json!({})).unwrap();
    assert_eq!(asked(), "");
    for bad in [json!("--all"), json!("Studio"), json!(3)] {
        assert_eq!(
            ask(&record, "cloud_licenses", json!({"product": bad})).unwrap_err(),
            "invalid_params"
        );
    }
    // A license to keep in the account goes on stdin, as it is, and its refusals keep their code.
    let file = "{\"license\":{\"licensee\":\"Eva Ñ\"}}\n";
    let claimed = ask(&record, "cloud_license_claim", json!({ "file": file })).unwrap();
    assert_eq!(claimed["license"]["source"], "claim");
    let left = |name: &str| std::fs::read_to_string(s.state.join(name)).unwrap();
    assert_eq!(left("claim-args"), "license-claim");
    assert_eq!(left("claim-input"), file);
    for code in [
        "missing_scope",
        "bad_license",
        "already_claimed",
        "license_revoked",
    ] {
        std::fs::write(s.state.join("claim-refusal"), code).unwrap();
        assert_eq!(
            ask(&record, "cloud_license_claim", json!({ "file": file })).unwrap_err(),
            code
        );
    }
    std::fs::remove_file(s.state.join("claim-input")).unwrap();
    for bad in [
        json!(null),
        json!(" \n"),
        json!(3),
        json!("a".repeat(16 * 1024 + 1)),
    ] {
        assert_eq!(
            ask(&record, "cloud_license_claim", json!({ "file": bad })).unwrap_err(),
            "invalid_params"
        );
    }
    assert!(!s.state.join("claim-input").exists());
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
    assert_eq!(left("login-args").trim(), "--no-open");
    // One to claim asks for that permission too, instead of the one that waits.
    ask(
        &record,
        "cloud_login",
        json!({"open_browser": false, "claim": true, "restart": true}),
    )
    .unwrap();
    assert_eq!(left("login-args").trim(), "--no-open --claim");
    assert_eq!(
        ask(&record, "cloud_login", json!({"claim": "yes"})).unwrap_err(),
        "invalid_params"
    );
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
    let s = setup(Access::Everyone);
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
    let s = setup(Access::Ours);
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
    let s = setup(Access::Ours);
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
    let s = setup(Access::Ours);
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
