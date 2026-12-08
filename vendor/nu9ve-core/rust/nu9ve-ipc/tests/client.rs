//! The socket client refuses an endpoint that is not private before sending anything.
#![cfg(any(target_os = "macos", target_os = "linux"))]

use nu9ve_ipc::{EngineRef, Record, Transport, request, request_retrying_busy};
use serde_json::{Value, json};
use std::io::{Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::UnixListener;
use std::thread;
use std::time::Duration;

fn record(path: std::path::PathBuf) -> Record {
    Record::for_current_process(
        "alpha",
        "1.0.0",
        Transport::Unix { path },
        EngineRef {
            contract: "nu9ve-engine/1".into(),
            protocol: "test/1".into(),
            engine: "rust".into(),
            version: "0.1.0".into(),
        },
        Vec::new(),
    )
    .unwrap()
}

#[test]
fn a_group_readable_socket_is_unsafe() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("engine.sock");
    let _listener = UnixListener::bind(&path).unwrap();
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o660)).unwrap();
    let error = request(
        &record(path),
        "engine_info",
        None,
        None,
        Duration::from_secs(1),
    )
    .unwrap_err();
    assert_eq!(error.code, "unsafe_endpoint");
}

#[test]
fn no_socket_is_an_unavailable_engine() {
    let dir = tempfile::tempdir().unwrap();
    let error = request(
        &record(dir.path().join("none.sock")),
        "engine_info",
        None,
        None,
        Duration::from_secs(1),
    )
    .unwrap_err();
    assert_eq!(error.code, "engine_unavailable");
}

/// A private socket that answers each connection with `reply(n, request)`, or not at all for `None`.
fn serve(
    dir: &tempfile::TempDir,
    connections: usize,
    reply: impl Fn(usize, &Value) -> Option<Value> + Send + 'static,
) -> (std::path::PathBuf, thread::JoinHandle<()>) {
    let path = dir.path().join("engine.sock");
    let listener = UnixListener::bind(&path).unwrap();
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600)).unwrap();
    let handle = thread::spawn(move || {
        for n in 0..connections {
            let (mut stream, _) = listener.accept().unwrap();
            let mut header = [0; 4];
            stream.read_exact(&mut header).unwrap();
            let mut body = vec![0; u32::from_be_bytes(header) as usize];
            stream.read_exact(&mut body).unwrap();
            let request: Value = serde_json::from_slice(&body).unwrap();
            match reply(n, &request) {
                Some(mut envelope) => {
                    envelope["id"] = request["id"].clone();
                    let bytes = serde_json::to_vec(&envelope).unwrap();
                    stream
                        .write_all(&(bytes.len() as u32).to_be_bytes())
                        .unwrap();
                    stream.write_all(&bytes).unwrap();
                }
                None => thread::sleep(Duration::from_millis(400)),
            }
        }
    });
    (path, handle)
}

fn busy() -> Value {
    json!({"ok": false, "error": {"code": "engine_busy", "message": "Queue full.", "retryable": true}})
}

#[test]
fn a_client_deadline_is_timeout_not_response_timeout() {
    let dir = tempfile::tempdir().unwrap();
    let (path, server) = serve(&dir, 1, |_, _| None);
    let error = request(
        &record(path),
        "slow",
        None,
        None,
        Duration::from_millis(100),
    )
    .unwrap_err();
    assert_eq!(error.code, "timeout");
    server.join().unwrap();
}

#[test]
fn engine_busy_is_sent_again_with_the_same_key() {
    let dir = tempfile::tempdir().unwrap();
    let (path, server) = serve(&dir, 3, |n, request| {
        assert_eq!(request["idempotency_key"], "k-1");
        (n < 2)
            .then(busy)
            .or_else(|| Some(json!({"ok": true, "data": {"n": n}})))
    });
    let delays = [Duration::from_millis(10); 3];
    let data = request_retrying_busy(
        &record(path),
        "write",
        None,
        Some("k-1"),
        Duration::from_secs(2),
        &delays,
    )
    .unwrap();
    assert_eq!(data, json!({"n": 2}));
    server.join().unwrap();
}

#[test]
fn the_last_engine_busy_comes_back() {
    let dir = tempfile::tempdir().unwrap();
    let (path, server) = serve(&dir, 2, |_, _| Some(busy()));
    let delays = [Duration::from_millis(10)];
    let error = request_retrying_busy(
        &record(path),
        "write",
        None,
        None,
        Duration::from_secs(2),
        &delays,
    )
    .unwrap_err();
    assert_eq!(error.code, "engine_busy");
    server.join().unwrap();
}

#[test]
fn other_errors_are_not_sent_again() {
    let dir = tempfile::tempdir().unwrap();
    let (path, server) = serve(&dir, 1, |_, _| {
        Some(json!({"ok": false, "error": {"code": "invalid_params", "message": "No."}}))
    });
    let error = request_retrying_busy(
        &record(path),
        "write",
        None,
        None,
        Duration::from_secs(2),
        &[Duration::from_millis(10); 3],
    )
    .unwrap_err();
    assert_eq!(error.code, "invalid_params");
    server.join().unwrap();
}
