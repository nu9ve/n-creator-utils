//! The Windows named pipe: one frame per connection, the server pid checked by the client.
#![cfg(windows)]

use nu9ve_ipc::pipe::{self, Options, Server};
use std::time::{Duration, Instant};

const TIMEOUT: Duration = Duration::from_secs(5);

fn echo() -> Server {
    Server::start("nu9ve-ipc-test", |request: &[u8]| {
        let mut reply = b"echo:".to_vec();
        reply.extend_from_slice(request);
        reply
    })
    .expect("server")
}

#[test]
fn answers_one_frame_per_connection() {
    let server = echo();
    assert!(server.name().starts_with(r"\\.\pipe\nu9ve-ipc-test-"));
    let me = std::process::id();
    for round in 0..3 {
        let request = format!("{{\"round\":{round}}}");
        let reply = pipe::call(server.name(), me, request.as_bytes(), TIMEOUT).expect("reply");
        assert_eq!(reply, [b"echo:".as_slice(), request.as_bytes()].concat());
    }
}

#[test]
fn serves_several_clients_at_once() {
    let server = echo();
    let name = server.name().to_owned();
    let me = std::process::id();
    let clients: Vec<_> = (0..6)
        .map(|i| {
            let name = name.clone();
            std::thread::spawn(move || {
                pipe::call(&name, me, format!("{i}").as_bytes(), TIMEOUT).expect("reply")
            })
        })
        .collect();
    for (i, client) in clients.into_iter().enumerate() {
        assert_eq!(
            client.join().expect("client"),
            format!("echo:{i}").into_bytes()
        );
    }
}

#[test]
fn large_frames_cross_whole() {
    let server =
        Server::start("nu9ve-ipc-test", |request: &[u8]| request.to_vec()).expect("server");
    let request = vec![b'x'; nu9ve_ipc::MAX_FRAME_BYTES];
    let reply = pipe::call(server.name(), std::process::id(), &request, TIMEOUT).expect("reply");
    assert_eq!(reply.len(), request.len());
}

#[test]
fn the_client_refuses_a_server_that_is_not_the_recorded_pid() {
    let server = echo();
    let error = pipe::call(server.name(), std::process::id() + 1, b"{}", TIMEOUT).unwrap_err();
    assert_eq!(error.code, "peer_user");
}

#[test]
fn an_empty_reply_closes_without_answering() {
    let server = Server::start("nu9ve-ipc-test", |_: &[u8]| Vec::new()).expect("server");
    let error = pipe::call(server.name(), std::process::id(), b"{}", TIMEOUT).unwrap_err();
    assert_eq!(error.code, "connection_lost");
}

#[test]
fn a_stopped_server_releases_the_name() {
    let server = echo();
    let name = server.name().to_owned();
    server.stop();
    let error = pipe::call(&name, std::process::id(), b"{}", TIMEOUT).unwrap_err();
    assert_eq!(error.code, "engine_unavailable");
}

#[test]
fn bad_names_and_requests_are_refused_before_connecting() {
    let me = std::process::id();
    let error = pipe::call(r"C:\temp\file", me, b"{}", TIMEOUT).unwrap_err();
    assert_eq!(error.code, "unsafe_endpoint");
    let error = pipe::call(r"\\.\pipe\nothing-here", me, b"", TIMEOUT).unwrap_err();
    assert_eq!(error.code, "request_too_large");
    let error = pipe::call(r"\\.\pipe\nu9ve-ipc-test-missing", me, b"{}", TIMEOUT).unwrap_err();
    assert_eq!(error.code, "engine_unavailable");
    assert!(Server::start("bad name", |_: &[u8]| Vec::new()).is_err());
}

#[test]
fn a_bounded_stop_does_not_wait_for_a_long_request() {
    let options = Options {
        max_clients: 1,
        stop_wait: Some(Duration::from_millis(200)),
    };
    let (started, running) = std::sync::mpsc::channel();
    let server = Server::start_with("nu9ve-ipc-test", options, move |request: &[u8]| {
        let _ = started.send(());
        std::thread::sleep(Duration::from_secs(4));
        request.to_vec()
    })
    .expect("server");
    let name = server.name().to_owned();
    let me = std::process::id();
    let slow = {
        let name = name.clone();
        std::thread::spawn(move || pipe::call(&name, me, b"{}", Duration::from_secs(10)))
    };
    running.recv_timeout(TIMEOUT).expect("the first request");
    // One client at a time: the second is closed at once.
    let error = pipe::call(&name, me, b"{}", TIMEOUT).unwrap_err();
    assert_eq!(error.code, "connection_lost");
    let asked = Instant::now();
    server.stop();
    assert!(asked.elapsed() < Duration::from_secs(2));
    // The request in flight still answers while the process lives.
    assert_eq!(slow.join().expect("client").expect("reply"), b"{}");
}
