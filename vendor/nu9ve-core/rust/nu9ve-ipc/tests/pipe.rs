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

/// A stream server that hands its connections to the test.
fn streams() -> (
    nu9ve_ipc::pipe::StreamServer,
    std::sync::mpsc::Receiver<nu9ve_ipc::pipe::Stream>,
) {
    let (tx, rx) = std::sync::mpsc::channel();
    let server = pipe::StreamServer::start("nu9ve-ipc-stream", move |s| {
        let _ = tx.send(s);
    })
    .expect("server");
    (server, rx)
}

fn meet(
    server: &pipe::StreamServer,
    accepted: &std::sync::mpsc::Receiver<pipe::Stream>,
) -> (pipe::Stream, pipe::Stream) {
    let client = pipe::connect(server.name(), std::process::id(), TIMEOUT).expect("connect");
    (client, accepted.recv_timeout(TIMEOUT).expect("accepted"))
}

#[test]
fn a_stream_is_read_and_written_at_the_same_time() {
    use std::io::{Read, Write};
    let (server, accepted) = streams();
    let (client, mut peer) = meet(&server, &accepted);
    let mut reader = client.try_clone().unwrap();
    // The reader waits with nothing to read while the writer of the same connection sends.
    let reading = std::thread::spawn(move || {
        let mut got = [0; 5];
        reader.read_exact(&mut got).unwrap();
        got
    });
    std::thread::sleep(Duration::from_millis(50));
    let mut writer = client;
    // More than the pipe holds, both ways, over one connection.
    let sent = vec![7_u8; 300_000];
    let bytes = sent.clone();
    let writing = std::thread::spawn(move || {
        writer.write_all(&bytes).unwrap();
        writer
    });
    let mut got = vec![0; sent.len()];
    peer.read_exact(&mut got).unwrap();
    assert_eq!(got, sent);
    peer.write_all(b"hello").unwrap();
    assert_eq!(&reading.join().unwrap(), b"hello");
    // Two connections at once are two conversations.
    let (mut other, mut other_peer) = meet(&server, &accepted);
    other.write_all(b"two").unwrap();
    let mut got = [0; 3];
    other_peer.read_exact(&mut got).unwrap();
    assert_eq!(&got, b"two");
    drop(writing.join().unwrap());
    assert_eq!(peer.read(&mut got).unwrap(), 0, "the client closed");
}

#[test]
fn what_was_written_before_closing_still_arrives() {
    use std::io::{Read, Write};
    let (server, accepted) = streams();
    for client_closes in [true, false] {
        let (a, b) = meet(&server, &accepted);
        let (mut from, mut to) = if client_closes { (a, b) } else { (b, a) };
        from.write_all(b"last words").unwrap();
        from.shutdown();
        drop(from);
        std::thread::sleep(Duration::from_millis(50));
        let mut got = String::new();
        to.read_to_string(&mut got).unwrap();
        assert_eq!(got, "last words");
        assert!(to.write_all(b"x").is_err());
    }
}

#[test]
fn a_stream_waits_only_as_long_as_it_is_told() {
    use std::io::{ErrorKind, Read, Write};
    let (server, accepted) = streams();
    let (mut client, peer) = meet(&server, &accepted);
    let limit = Some(Duration::from_millis(100));
    client.set_read_timeout(limit).unwrap();
    client.set_write_timeout(limit).unwrap();
    let mut byte = [0];
    assert_eq!(
        client.read(&mut byte).unwrap_err().kind(),
        ErrorKind::TimedOut
    );
    // A peer that never reads: the pipe fills and the write gives up.
    let error = client.write_all(&vec![0; 4 << 20]).unwrap_err();
    assert_eq!(error.kind(), ErrorKind::TimedOut);
    // Shutting down one clone ends a read of another that waits for ever.
    let mut waiting = peer.try_clone().unwrap();
    let reading = std::thread::spawn(move || {
        let mut all = Vec::new();
        waiting.read_to_end(&mut all).unwrap();
    });
    std::thread::sleep(Duration::from_millis(100));
    peer.shutdown();
    reading.join().unwrap();
}

#[test]
fn a_stopped_stream_server_frees_its_name_and_a_stranger_is_not_trusted() {
    let (server, accepted) = streams();
    let name = server.name().to_owned();
    let error = pipe::connect(&name, 4, TIMEOUT).err().expect("another pid");
    assert_eq!(error.code, "peer_user");
    let (mut client, peer) = meet(&server, &accepted);
    let started = Instant::now();
    drop(server);
    assert!(started.elapsed() < Duration::from_secs(1));
    // The conversation goes on without the server; the name is free when it ends.
    std::io::Write::write_all(&mut client, b"x").unwrap();
    drop((client, peer));
    let error = pipe::connect(&name, std::process::id(), Duration::from_millis(200))
        .err()
        .expect("gone");
    assert_eq!(error.code, "engine_unavailable");
}
