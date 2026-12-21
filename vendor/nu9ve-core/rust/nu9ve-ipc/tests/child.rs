//! The child client against this same executable, which serves lines as a fake engine when
//! `NU9VE_IPC_FAKE_ENGINE` is set. Without a test harness: libtest would write to stdout.
// `App` and the extra cases are Unix only (registry with a live check).
#![cfg_attr(not(unix), allow(unused_imports, unused_mut))]

use nu9ve_ipc::child::{
    App, Checks, Child, ChildError, Options, RouteKind, Session, Spawn, Target,
};
use serde_json::{Value, json};
use std::io::{BufRead, Write};
use std::time::{Duration, Instant};

const MODE: &str = "NU9VE_IPC_FAKE_ENGINE";
const PROTOCOL: &str = "NU9VE_IPC_FAKE_PROTOCOL";
const GRANDCHILD: &str = "NU9VE_IPC_FAKE_GRANDCHILD";

fn main() {
    if let Ok(mode) = std::env::var(MODE) {
        fake_engine(&mode);
        return;
    }
    let mut tests: Vec<(&str, fn())> = vec![
        (
            "a_session_opens_once_and_reuses_its_child",
            a_session_opens_once_and_reuses_its_child,
        ),
        ("arguments_go_before_serve", arguments_go_before_serve),
        (
            "an_engine_error_keeps_the_child",
            an_engine_error_keeps_the_child,
        ),
        (
            "another_id_breaks_the_child_and_the_session_reopens",
            another_id_breaks_the_child_and_the_session_reopens,
        ),
        (
            "a_reply_over_the_limit_kills_the_child",
            a_reply_over_the_limit_kills_the_child,
        ),
        (
            "engine_info_must_pass_the_checks",
            engine_info_must_pass_the_checks,
        ),
        (
            "close_waits_the_grace_then_kills",
            close_waits_the_grace_then_kills,
        ),
        (
            "a_missing_program_is_engine_missing",
            a_missing_program_is_engine_missing,
        ),
        (
            "a_request_over_1_mib_is_not_sent",
            a_request_over_1_mib_is_not_sent,
        ),
    ];
    #[cfg(unix)]
    tests.extend([
        (
            "a_timeout_kills_the_process_group",
            unix::a_timeout_kills_the_process_group as fn(),
        ),
        (
            "a_live_engine_is_preferred_and_busy_is_retried",
            unix::a_live_engine_is_preferred_and_busy_is_retried,
        ),
        (
            "a_live_engine_that_fails_the_checks_is_skipped",
            unix::a_live_engine_that_fails_the_checks_is_skipped,
        ),
        (
            "the_installed_engine_is_the_fallback",
            unix::the_installed_engine_is_the_fallback,
        ),
        (
            "a_rejected_engine_does_not_show_its_path",
            unix::a_rejected_engine_does_not_show_its_path,
        ),
    ]);
    let filter: Vec<String> = std::env::args()
        .skip(1)
        .filter(|arg| !arg.starts_with('-'))
        .collect();
    let mut ran = 0;
    for (name, test) in tests {
        if filter.is_empty() || filter.iter().any(|f| name.contains(f.as_str())) {
            eprintln!("test {name} ...");
            test();
            ran += 1;
        }
    }
    eprintln!("child: {ran} tests passed");
}

// The fake engine.

fn info(protocol: &str) -> Value {
    json!({
        "contract": "nu9ve-engine/1",
        "protocol": protocol,
        "engine": "rust",
        "version": "0.0.0",
        "capabilities": [],
        "ported": ["engine_info", "echo"],
        "native": ["args", "pid", "fail", "big", "wrong_id", "hang"],
    })
}

fn fake_engine(mode: &str) {
    if mode == "sleep" {
        std::thread::sleep(Duration::from_secs(60));
        return;
    }
    let args: Vec<String> = std::env::args().skip(1).collect();
    if !args.iter().any(|arg| arg == "serve") {
        std::process::exit(2);
    }
    let protocol = std::env::var(PROTOCOL).unwrap_or_else(|_| "fake/1".into());
    let stdin = std::io::stdin();
    let mut out = std::io::stdout().lock();
    for line in stdin.lock().lines() {
        let Ok(line) = line else { break };
        let request: Value = serde_json::from_str(&line).unwrap();
        let id = request["id"].clone();
        let params = request.get("params").cloned().unwrap_or(json!({}));
        let reply = match request["method"].as_str().unwrap_or_default() {
            "engine_info" => json!({"id": id, "ok": true, "data": info(&protocol)}),
            "echo" => json!({"id": id, "ok": true, "data": params}),
            "args" => json!({"id": id, "ok": true, "data": args}),
            "pid" => json!({"id": id, "ok": true, "data": std::process::id()}),
            "fail" => json!({"id": id, "ok": false, "error": {
                "code": "project_not_found", "message": "No project.", "reason": "fake_reason"}}),
            "big" => {
                let size = params["bytes"].as_u64().unwrap_or(0) as usize;
                json!({"id": id, "ok": true, "data": "x".repeat(size)})
            }
            "wrong_id" => json!({"id": id.as_u64().unwrap_or(0) + 1000, "ok": true, "data": null}),
            "hang" => {
                if let Ok(file) = std::env::var(GRANDCHILD) {
                    #[expect(clippy::zombie_processes, reason = "the test kills it with the group")]
                    let grandchild = std::process::Command::new(std::env::current_exe().unwrap())
                        .env(MODE, "sleep")
                        .stdout(std::process::Stdio::null())
                        .spawn()
                        .unwrap();
                    std::fs::write(file, grandchild.id().to_string()).unwrap();
                }
                std::thread::sleep(Duration::from_secs(60));
                continue;
            }
            _ => {
                json!({"id": id, "ok": false, "error": {"code": "unknown_method", "message": "?"}})
            }
        };
        serde_json::to_writer(&mut out, &reply).unwrap();
        out.write_all(b"\n").unwrap();
        out.flush().unwrap();
    }
    if mode == "stubborn" {
        std::thread::sleep(Duration::from_secs(60));
    }
}

// The client.

fn fake(mode: &str) -> Spawn {
    Spawn::serve(std::env::current_exe().unwrap(), std::iter::empty::<&str>()).env(MODE, mode)
}

fn checks() -> Checks {
    Checks {
        contract: true,
        protocol: Some("fake/1".into()),
        methods: vec!["echo".into()],
    }
}

fn quick() -> Options {
    Options {
        timeout: Duration::from_secs(10),
        close_grace: Duration::from_millis(500),
        ..Options::default()
    }
}

fn a_session_opens_once_and_reuses_its_child() {
    let mut session = Session::new(Target::Command(fake("normal")), quick(), checks());
    assert_eq!(session.route(), None);
    let data = session.request("echo", Some(json!({"a": 1}))).unwrap();
    assert_eq!(data, json!({"a": 1}));
    assert_eq!(session.route(), Some(RouteKind::Child));
    assert_eq!(session.engine_info().unwrap()["protocol"], "fake/1");
    let pid = session.request("pid", None).unwrap();
    assert_eq!(session.request("pid", None).unwrap(), pid);
    assert_eq!(session.request("args", None).unwrap(), json!(["serve"]));
    session.close();
    assert_eq!(session.route(), None);
}

fn arguments_go_before_serve() {
    let spawn =
        Spawn::serve(std::env::current_exe().unwrap(), ["--state-dir", "s"]).env(MODE, "normal");
    let mut child = Child::open(&spawn, quick(), &checks()).unwrap();
    assert_eq!(
        child.request("args", None).unwrap(),
        json!(["--state-dir", "s", "serve"])
    );
    child.close();
}

fn an_engine_error_keeps_the_child() {
    let mut child = Child::open(&fake("normal"), quick(), &checks()).unwrap();
    let error = child.request("fail", None).unwrap_err();
    assert_eq!(error.code(), "project_not_found");
    let ChildError::Engine { message, error, .. } = error else {
        panic!("not an engine error");
    };
    assert_eq!(message, "No project.");
    assert_eq!(error["reason"], "fake_reason");
    assert!(child.is_usable());
    assert_eq!(child.request("echo", None).unwrap(), json!({}));
    child.close();
}

fn another_id_breaks_the_child_and_the_session_reopens() {
    let mut session = Session::new(Target::Command(fake("normal")), quick(), checks());
    let first = session.request("pid", None).unwrap();
    let error = session.request("wrong_id", None).unwrap_err();
    assert_eq!(error, ChildError::InvalidResponse);
    assert_eq!(error.code(), "invalid_response");
    assert_eq!(session.route(), None);
    let second = session.request("pid", None).unwrap();
    assert_ne!(first, second);
}

fn a_reply_over_the_limit_kills_the_child() {
    let options = Options {
        reply_limit: 1024,
        ..quick()
    };
    let mut child = Child::open(&fake("normal"), options, &checks()).unwrap();
    assert_eq!(
        child.request("big", Some(json!({"bytes": 100}))).unwrap(),
        json!("x".repeat(100))
    );
    let error = child
        .request("big", Some(json!({"bytes": 4096})))
        .unwrap_err();
    assert_eq!(error, ChildError::ResponseTooLarge);
    assert!(!child.is_usable());
    assert_eq!(
        child.request("echo", None).unwrap_err(),
        ChildError::ConnectionLost
    );
}

fn engine_info_must_pass_the_checks() {
    let other = fake("normal").env(PROTOCOL, "fake/2");
    let error = Child::open(&other, quick(), &checks()).err().unwrap();
    assert_eq!(error, ChildError::Incompatible("protocol_mismatch"));
    assert_eq!(error.code(), "incompatible_engine");
    assert_eq!(error.reason(), Some("protocol_mismatch"));
    let missing = Checks {
        methods: vec!["echo".into(), "nope".into()],
        ..checks()
    };
    let error = Child::open(&fake("normal"), quick(), &missing)
        .err()
        .unwrap();
    assert_eq!(error, ChildError::Incompatible("method_missing"));
    // No checks at all: any engine_info object is enough.
    Child::open(&other, quick(), &Checks::default())
        .unwrap()
        .close();
}

fn close_waits_the_grace_then_kills() {
    let options = Options {
        close_grace: Duration::from_secs(5),
        ..quick()
    };
    let child = Child::open(&fake("normal"), options, &checks()).unwrap();
    let started = Instant::now();
    child.close();
    assert!(started.elapsed() < Duration::from_secs(4), "it left on EOF");
    let options = Options {
        close_grace: Duration::from_millis(300),
        ..quick()
    };
    let child = Child::open(&fake("stubborn"), options, &checks()).unwrap();
    let started = Instant::now();
    child.close();
    let took = started.elapsed();
    assert!(took >= Duration::from_millis(300), "{took:?}");
    assert!(took < Duration::from_secs(5), "{took:?}");
}

fn a_missing_program_is_engine_missing() {
    let spawn = Spawn::serve("/nonexistent/nu9ve-fake-engine", std::iter::empty::<&str>());
    let error = Child::open(&spawn, quick(), &checks()).err().unwrap();
    assert_eq!(error, ChildError::EngineMissing);
    assert!(!error.to_string().contains("nonexistent"));
}

fn a_request_over_1_mib_is_not_sent() {
    let mut child = Child::open(&fake("normal"), quick(), &checks()).unwrap();
    let huge = json!({"text": "x".repeat(1024 * 1024)});
    assert_eq!(
        child.request("echo", Some(huge)).unwrap_err(),
        ChildError::RequestTooLarge
    );
    assert!(child.is_usable());
    assert_eq!(child.request("echo", None).unwrap(), json!({}));
    child.close();
}

#[cfg(unix)]
mod unix {
    use super::*;
    use nu9ve_ipc::installed::{self, Installed, Serve};
    use nu9ve_ipc::{EngineRef, Record, Registration, Transport};
    use std::io::Read;
    use std::os::unix::fs::PermissionsExt;
    use std::os::unix::net::UnixListener;
    use std::path::{Path, PathBuf};

    fn alive(pid: i32) -> bool {
        // SAFETY: signal 0 only checks that the process exists.
        unsafe { libc::kill(pid, 0) == 0 }
    }

    fn private_dir() -> tempfile::TempDir {
        let dir = tempfile::tempdir().unwrap();
        std::fs::set_permissions(dir.path(), std::fs::Permissions::from_mode(0o700)).unwrap();
        dir
    }

    pub fn a_timeout_kills_the_process_group() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("grandchild");
        let options = Options {
            timeout: Duration::from_millis(500),
            ..quick()
        };
        let spawn = fake("normal").env(GRANDCHILD, &file);
        let mut child = Child::open(
            &spawn,
            Options {
                timeout: Duration::from_secs(10),
                ..options
            },
            &checks(),
        )
        .unwrap();
        let pid = child.id() as i32;
        let started = Instant::now();
        let error = child
            .request_with("hang", None, None, options.timeout)
            .unwrap_err();
        assert_eq!(error, ChildError::Timeout);
        assert!(started.elapsed() < Duration::from_secs(5));
        assert!(!child.is_usable());
        assert!(!alive(pid), "the child was killed and reaped");
        let grandchild: i32 = std::fs::read_to_string(&file).unwrap().parse().unwrap();
        // The grandchild is not ours to reap: wait for its new parent to do it.
        let deadline = Instant::now() + Duration::from_secs(5);
        while alive(grandchild) && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(20));
        }
        assert!(!alive(grandchild), "the whole group was killed");
    }

    fn busy() -> Value {
        json!({"ok": false, "error": {"code": "engine_busy", "message": "Queue full.", "retryable": true}})
    }

    /// A registered live engine on a private socket that answers each connection with `reply(n, request)`.
    fn live(
        engines: &Path,
        sockets: &Path,
        connections: usize,
        reply: impl Fn(usize, &Value) -> Value + Send + 'static,
    ) -> (Registration, std::thread::JoinHandle<()>) {
        let path = sockets.join("engine.sock");
        let listener = UnixListener::bind(&path).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
        let record = Record::for_current_process(
            "fake",
            "1.0.0",
            Transport::Unix { path },
            EngineRef {
                contract: "nu9ve-engine/1".into(),
                protocol: "fake/1".into(),
                engine: "rust".into(),
                version: "0.0.0".into(),
            },
            Vec::new(),
        )
        .unwrap();
        let registration = Registration::register(engines, &record).unwrap();
        let server = std::thread::spawn(move || {
            for n in 0..connections {
                let (mut stream, _) = listener.accept().unwrap();
                let mut header = [0; 4];
                stream.read_exact(&mut header).unwrap();
                let mut body = vec![0; u32::from_be_bytes(header) as usize];
                stream.read_exact(&mut body).unwrap();
                let request: Value = serde_json::from_slice(&body).unwrap();
                let mut envelope = reply(n, &request);
                envelope["id"] = request["id"].clone();
                let bytes = serde_json::to_vec(&envelope).unwrap();
                stream
                    .write_all(&(bytes.len() as u32).to_be_bytes())
                    .unwrap();
                stream.write_all(&bytes).unwrap();
            }
        });
        (registration, server)
    }

    fn app(engines: &Path, installed: &Path) -> App {
        App {
            engines: Some(engines.to_owned()),
            installed: Some(installed.to_owned()),
            ..App::new("fake")
        }
    }

    pub fn a_live_engine_is_preferred_and_busy_is_retried() {
        let (engines, sockets, apps) = (private_dir(), private_dir(), private_dir());
        let (_registration, server) =
            live(engines.path(), sockets.path(), 4, |n, request| {
                match (n, request["method"].as_str().unwrap()) {
                    (0, "engine_info") => json!({"ok": true, "data": info("fake/1")}),
                    (1 | 2, "write") => busy(),
                    (3, "write") => {
                        assert_eq!(request["idempotency_key"], "k-1");
                        json!({"ok": true, "data": {"n": n}})
                    }
                    other => panic!("unexpected {other:?}"),
                }
            });
        let mut session = Session::new(
            Target::App(app(engines.path(), apps.path())),
            quick(),
            checks(),
        )
        .with_busy_delays(&[Duration::from_millis(10); 3]);
        let data = session
            .request_with("write", None, Some("k-1"), Duration::from_secs(5))
            .unwrap();
        assert_eq!(data, json!({"n": 3}));
        assert_eq!(session.route(), Some(RouteKind::Live));
        server.join().unwrap();

        // Live routing off: only the installed engine, and there is none.
        let mut session = Session::new(
            Target::App(app(engines.path(), apps.path()).without_live()),
            quick(),
            checks(),
        );
        assert_eq!(
            session.request("echo", None).unwrap_err(),
            ChildError::NotInstalled
        );
    }

    pub fn a_live_engine_that_fails_the_checks_is_skipped() {
        let (engines, sockets, apps) = (private_dir(), private_dir(), private_dir());
        let (_registration, server) = live(
            engines.path(),
            sockets.path(),
            1,
            |_, _| json!({"ok": true, "data": info("fake/2")}),
        );
        let mut session = Session::new(
            Target::App(app(engines.path(), apps.path())),
            quick(),
            checks(),
        );
        let error = session.request("echo", None).unwrap_err();
        assert_eq!(error.code(), "not_installed");
        server.join().unwrap();
    }

    /// A bundle with a copy of this executable as its engine, published in `apps`.
    fn install(root: &Path, apps: &Path) -> (Installed, PathBuf) {
        let bundle = std::fs::canonicalize(root).unwrap().join("Fake.app");
        let engine = bundle.join("Contents/MacOS/fake-engine");
        std::fs::create_dir_all(engine.parent().unwrap()).unwrap();
        std::fs::copy(std::env::current_exe().unwrap(), &engine).unwrap();
        std::fs::set_permissions(&engine, std::fs::Permissions::from_mode(0o755)).unwrap();
        let record = Installed {
            app: "fake".into(),
            app_version: "1.0.0".into(),
            bundle,
            engine: "Contents/MacOS/fake-engine".into(),
            serve: Serve::Lines,
            profile_arg: true,
            team_id: None,
            written_at: "2026-12-07T12:00:00Z".into(),
        };
        installed::publish(apps, &record).unwrap();
        (record, engine)
    }

    pub fn the_installed_engine_is_the_fallback() {
        let (engines, apps, root) = (private_dir(), private_dir(), tempfile::tempdir().unwrap());
        install(root.path(), apps.path());
        let mut target = app(engines.path(), apps.path());
        target.profile_id = Some("p1".into());
        target.args = vec!["--state-dir".into(), "s".into()];
        target.env = vec![(MODE.into(), "normal".into())];
        let mut session = Session::new(Target::App(target), quick(), checks());
        assert_eq!(
            session.request("args", None).unwrap(),
            json!(["--state-dir", "s", "serve", "--profile", "p1"])
        );
        assert_eq!(session.route(), Some(RouteKind::Child));
    }

    pub fn a_rejected_engine_does_not_show_its_path() {
        let (apps, root) = (private_dir(), tempfile::tempdir().unwrap());
        let (record, engine) = install(root.path(), apps.path());
        std::fs::set_permissions(&engine, std::fs::Permissions::from_mode(0o777)).unwrap();
        let mut session = Session::new(
            Target::App(App {
                engines: None,
                installed: Some(apps.path().to_owned()),
                ..App::new("fake")
            }),
            quick(),
            checks(),
        );
        let error = session.request("echo", None).unwrap_err();
        assert_eq!(error, ChildError::Rejected("engine_unsafe"));
        assert_eq!(error.code(), "engine_rejected");
        let text = format!("{error} {error:?} {}", error.to_error().message);
        assert!(!text.contains(&*record.bundle.to_string_lossy()), "{text}");
    }
}
