//! The client against a fake agent on a socket (or a named pipe) in a temporary folder: modes, the wait of §7, direct
//! mode until the agent comes back, and leaving. Nothing touches MIDI or the person's folders.
#![cfg(any(unix, windows))]

use nu9ve_surface::{
    ActionState, Client, Config, Effect, EffectKind, Event, Item, Mode, Notice, Session, State,
    frame,
};
use serde_json::{Value, json};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

fn eventually(mut check: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + Duration::from_secs(5);
    while Instant::now() < deadline {
        if check() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    false
}

#[cfg(unix)]
use unix::{Listener, Stream};
#[cfg(windows)]
use windows::{Listener, Stream};

#[cfg(unix)]
mod unix {
    use std::os::unix::fs::PermissionsExt;
    pub use std::os::unix::net::UnixStream as Stream;
    use std::path::Path;
    use std::time::Duration;

    pub struct Listener(std::os::unix::net::UnixListener);

    impl Listener {
        /// Bound under another name and renamed once private, as the agent does (§2).
        pub fn new(socket: &Path) -> Self {
            Self::with_mode(socket, 0o600)
        }
        pub fn with_mode(socket: &Path, mode: u32) -> Self {
            let runtime = socket.parent().unwrap();
            std::fs::create_dir_all(runtime).unwrap();
            std::fs::set_permissions(runtime, std::fs::Permissions::from_mode(0o700)).unwrap();
            let staging = runtime.join(".surface.test");
            let _ = std::fs::remove_file(&staging);
            let listener = std::os::unix::net::UnixListener::bind(&staging).unwrap();
            std::fs::set_permissions(&staging, std::fs::Permissions::from_mode(mode)).unwrap();
            std::fs::rename(&staging, socket).unwrap();
            Self(listener)
        }
        pub fn accept(&self) -> Stream {
            self.0.accept().unwrap().0
        }
        /// Whether nobody connects within `wait`.
        pub fn quiet(&self, wait: Duration) -> bool {
            self.0.set_nonblocking(true).unwrap();
            std::thread::sleep(wait);
            self.0.accept().is_err()
        }
    }
}

#[cfg(windows)]
mod windows {
    pub use nu9ve_ipc::pipe::Stream;
    use nu9ve_ipc::pipe::StreamServer;
    use serde_json::json;
    use std::path::Path;
    use std::sync::mpsc::Receiver;
    use std::time::Duration;

    pub struct Listener {
        pub server: StreamServer,
        accepted: Receiver<Stream>,
    }

    /// The file by which the apps find a pipe of this process (§2), written beside and renamed.
    pub fn announce(socket: &Path, pipe: &str, pid: u32, start_us: u64) {
        std::fs::create_dir_all(socket.parent().unwrap()).unwrap();
        let staging = socket.with_extension("tmp");
        let text =
            json!({"contract":"nu9ve-surface/1","pipe":pipe,"pid":pid,"process_start_us":start_us});
        std::fs::write(&staging, text.to_string()).unwrap();
        std::fs::rename(staging, socket).unwrap();
    }

    pub fn start_us() -> u64 {
        nu9ve_ipc::process(std::process::id()).unwrap().start_us
    }

    impl Listener {
        pub fn new(socket: &Path) -> Self {
            let (tx, accepted) = std::sync::mpsc::channel();
            let server = StreamServer::start("nu9ve-surface", move |s| {
                let _ = tx.send(s);
            })
            .unwrap();
            announce(socket, server.name(), std::process::id(), start_us());
            Self { server, accepted }
        }
        pub fn accept(&self) -> Stream {
            self.accepted.recv_timeout(Duration::from_secs(5)).unwrap()
        }
        pub fn quiet(&self, wait: Duration) -> bool {
            self.accepted.recv_timeout(wait).is_err()
        }
    }
}

/// An agent that answers `hello` with `welcome` and records everything.
struct FakeAgent {
    listener: Listener,
}

/// One connection seen by the fake agent.
struct Peer {
    stream: Stream,
}

impl Peer {
    fn read(&mut self) -> Option<Value> {
        let mut header = [0; 4];
        self.stream.read_exact(&mut header).ok()?;
        let mut payload = vec![0; u32::from_be_bytes(header) as usize];
        self.stream.read_exact(&mut payload).ok()?;
        serde_json::from_slice(&payload).ok()
    }
    fn send(&mut self, message: Value) {
        self.stream
            .write_all(&frame::encode(&message).unwrap())
            .unwrap();
    }
}

impl FakeAgent {
    fn serve(socket: &Path) -> Self {
        Self {
            listener: Listener::new(socket),
        }
    }

    fn accept(&self) -> Peer {
        #[cfg_attr(unix, allow(unused_mut))]
        let mut stream = self.listener.accept();
        stream
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        Peer { stream }
    }

    /// Accepts, reads `hello` and answers `welcome`.
    fn greet(&self, features: Value) -> (Peer, Value) {
        let mut peer = self.accept();
        let hello = peer.read().expect("hello");
        peer.send(
            json!({"type":"welcome","contract":"nu9ve-surface/1","agent":"0.6.1",
            "devices":[{"device":"lp-1","profile":"novation-launchpad-pro","port":"Launchpad Pro"}],
            "effects":["glow"],"fps":30,"features":features}),
        );
        (peer, hello)
    }
}

type Heard = Arc<Mutex<Vec<Notice>>>;

fn start(socket: &Path, grace: Duration) -> (Client, Heard) {
    let heard: Heard = Arc::default();
    let h = heard.clone();
    let session = Session::new(
        "grid",
        None,
        vec![Item::trigger("deck.play_pause", "Play", "Deck")],
    );
    let client = Client::start(
        Config {
            socket: socket.to_path_buf(),
            grace,
        },
        session,
        move |n| h.lock().unwrap().push(n),
    );
    (client, heard)
}

fn modes(heard: &Heard) -> Vec<Mode> {
    heard
        .lock()
        .unwrap()
        .iter()
        .filter_map(|n| match n {
            Notice::Mode(m) => Some(*m),
            _ => None,
        })
        .collect()
}

fn socket_in(dir: &tempfile::TempDir) -> PathBuf {
    dir.path().join("agent/runtime/surface")
}

#[test]
fn with_an_agent_the_app_lets_go_before_connecting_and_hears_its_actions() {
    let dir = tempfile::tempdir().unwrap();
    let socket = socket_in(&dir);
    let agent = FakeAgent::serve(&socket);
    let greeter = std::thread::spawn(move || {
        let (mut peer, hello) = agent.greet(json!(["object_arguments"]));
        peer.send(
            json!({"type":"action","action":"deck.hot_cue","argument":{"deck":"a","slot":1},
            "device":"lp-1","control":"pad-1-1","via":"page","host_ns":42}),
        );
        (agent, peer, hello)
    });
    let (client, heard) = start(&socket, Duration::from_millis(300));
    assert_eq!(
        modes(&heard),
        [Mode::Agent],
        "Agent is told before start returns"
    );
    let (_agent, mut peer, hello) = greeter.join().unwrap();
    assert_eq!(hello["app"], "grid");
    assert!(eventually(|| {
        heard.lock().unwrap().iter().any(|n| {
            matches!(n,
        Notice::Event(Event::Action(a)) if a.action == "deck.hot_cue" && a.host_ns == 42)
        })
    }));
    assert!(client.session(|s| s.object_arguments()));

    client.update([State::new("deck.play_pause", ActionState::Active)]);
    assert_eq!(peer.read().unwrap()["states"][0]["state"], "active");
    client.focus();
    assert_eq!(peer.read().unwrap(), json!({"type":"focus","active":true}));
}

#[test]
fn leaving_sends_offs_and_stops_then_waits_then_says_bye() {
    let dir = tempfile::tempdir().unwrap();
    let socket = socket_in(&dir);
    let agent = FakeAgent::serve(&socket);
    let greeter = std::thread::spawn(move || {
        let (peer, _) = agent.greet(json!([]));
        (agent, peer)
    });
    let (client, _) = start(&socket, Duration::from_millis(300));
    let (_agent, mut peer) = greeter.join().unwrap();
    client.effect(Effect::new("glow", EffectKind::Glow));
    assert_eq!(peer.read().unwrap()["type"], "effect");
    let started = Instant::now();
    let leave = std::thread::spawn(move || {
        client.leave(Duration::from_millis(200));
        client
    });
    let states = peer.read().unwrap();
    assert_eq!(
        states["states"][0],
        json!({"action":"deck.play_pause","state":"off"})
    );
    assert_eq!(
        peer.read().unwrap(),
        json!({"type":"effect_stop","id":"glow"})
    );
    assert_eq!(peer.read().unwrap(), json!({"type":"bye"}));
    assert!(
        started.elapsed() >= Duration::from_millis(200),
        "bye waits for the agent to draw"
    );
    assert!(peer.read().is_none(), "then the connection ends");
    leave.join().unwrap();
}

#[test]
fn without_an_agent_the_app_is_direct_until_one_appears() {
    let dir = tempfile::tempdir().unwrap();
    let socket = socket_in(&dir);
    let (client, heard) = start(&socket, Duration::from_millis(300));
    assert_eq!(modes(&heard), [Mode::Direct]);
    assert_eq!(client.mode(), Mode::Direct);
    // The runtime folder does not exist yet: the client watches its parent, then the folder.
    std::fs::create_dir_all(dir.path().join("agent")).unwrap();
    std::thread::sleep(Duration::from_millis(50));
    let agent = FakeAgent::serve(&socket);
    let (_peer, hello) = agent.greet(json!([]));
    assert_eq!(hello["type"], "hello");
    assert!(eventually(|| modes(&heard) == [Mode::Direct, Mode::Agent]));
}

#[test]
fn an_agent_that_goes_away_is_waited_for_then_the_app_goes_direct() {
    let dir = tempfile::tempdir().unwrap();
    let socket = socket_in(&dir);
    let agent = FakeAgent::serve(&socket);
    let greeter = std::thread::spawn(move || {
        let (peer, _) = agent.greet(json!([]));
        (agent, peer)
    });
    let (client, heard) = start(&socket, Duration::from_millis(400));
    let (agent, mut peer) = greeter.join().unwrap();

    // `released`, then the agent closes and comes back within the grace: the client reconnects.
    peer.send(json!({"type":"released"}));
    assert!(eventually(|| heard
        .lock()
        .unwrap()
        .contains(&Notice::Event(Event::Released))));
    drop(peer);
    let (peer, _) = agent.greet(json!([]));
    assert!(eventually(
        || modes(&heard) == [Mode::Agent, Mode::Waiting, Mode::Agent]
    ));

    // Gone for good: past the grace the app opens the controller itself.
    drop(peer);
    drop(agent);
    std::fs::remove_file(&socket).unwrap();
    assert!(eventually(|| modes(&heard).last() == Some(&Mode::Direct)));
    assert_eq!(
        modes(&heard),
        [
            Mode::Agent,
            Mode::Waiting,
            Mode::Agent,
            Mode::Waiting,
            Mode::Direct
        ]
    );
    assert!(client.session(|s| !s.is_connected()));
}

#[cfg(windows)]
#[test]
fn a_file_that_names_no_running_agent_is_never_used() {
    let dir = tempfile::tempdir().unwrap();
    let socket = socket_in(&dir);
    let agent = FakeAgent::serve(&socket);
    let pipe = agent.listener.server.name().to_owned();
    let (me, since) = (std::process::id(), windows::start_us());
    assert!(nu9ve_surface::trusted(&socket));
    // Another life of this pid, no process at all, and pipes that are not a surface.
    let foreign = pipe.replace("nu9ve-surface-", "other-");
    for (pipe, pid, since) in [
        (pipe.as_str(), me, since + 1),
        (&pipe, 0, since),
        (&foreign, me, since),
        (
            r"\\server\pipe\nu9ve-surface-00000000000000000000000000000000",
            me,
            since,
        ),
        (r"\\.\pipe\nu9ve-surface-..", me, since),
    ] {
        windows::announce(&socket, pipe, pid, since);
        assert!(!nu9ve_surface::trusted(&socket), "{pipe} {pid} {since}");
    }
    let (client, heard) = start(&socket, Duration::from_millis(300));
    assert_eq!(modes(&heard), [Mode::Direct]);
    // The agent writes its file: the waiting client reads it and connects.
    windows::announce(&socket, &pipe, me, since);
    let _peer = agent.greet(json!([]));
    assert!(eventually(|| client.mode() == Mode::Agent));
}

#[cfg(unix)]
#[test]
fn a_socket_others_can_reach_is_never_used() {
    let dir = tempfile::tempdir().unwrap();
    let socket = socket_in(&dir);
    let _agent = Listener::with_mode(&socket, 0o666);
    assert!(!nu9ve_surface::trusted(&socket));
    let (client, heard) = start(&socket, Duration::from_millis(300));
    assert_eq!(modes(&heard), [Mode::Direct]);
    client.stop();
}

#[test]
fn stop_ends_the_direct_watch_and_nothing_more_is_heard() {
    let dir = tempfile::tempdir().unwrap();
    let socket = socket_in(&dir);
    let (client, heard) = start(&socket, Duration::from_millis(300));
    client.stop();
    std::thread::sleep(Duration::from_millis(50));
    let agent = FakeAgent::serve(&socket);
    assert!(
        agent.listener.quiet(Duration::from_millis(400)),
        "a stopped client never connects"
    );
    assert_eq!(modes(&heard), [Mode::Direct]);
}
