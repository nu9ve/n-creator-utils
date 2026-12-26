//! nu9ve-surface-v1 end to end with fake clients: apps talk to the agent's surface socket with frames, and a
//! fake MIDI system stands for the controller (what it opens, what lights it is sent, and the presses the
//! test plays). Nothing touches CoreMIDI, WinMM or the person's folders.
#![cfg(any(target_os = "macos", windows))]

use nu9ve_mcp::agent::surface::{Config, Do, LookView, Server, Stuck};
use nu9ve_midi::{MidiSystem, PortEvent, Sink};
use serde_json::{Value, json};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

const PORT: &str = "Launchpad Pro Standalone Port";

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

fn hex(m: &[u8]) -> String {
    let hex: Vec<String> = m.iter().map(|b| format!("{b:02X}")).collect();
    hex.join(" ")
}

/// What the fake controller saw, and the sink to play presses with.
#[derive(Default)]
struct Wire {
    sink: Option<Sink>,
    open: Vec<String>,
    /// One message per light, batches unpacked.
    sent: Vec<String>,
    /// The messages as they went.
    raw: Vec<String>,
    /// How many times the agent sent: one per frame while an effect runs.
    calls: usize,
    /// A slow output: each send takes this long.
    delay: Duration,
    /// An open that does not return while this is set, like `MIDIPortConnectSource` in a deadlock.
    hang: bool,
    /// Another program has the port: it does not open.
    taken: bool,
    systems: usize,
    /// Sources that are not devices: a virtual port of another app, the IAC Driver.
    software: Vec<String>,
}

#[derive(Clone, Default)]
struct FakeMidi(Arc<Mutex<Wire>>);

struct FakeSystem(Arc<Mutex<Wire>>);

impl MidiSystem for FakeSystem {
    fn sources(&self) -> Vec<String> {
        vec![PORT.into()]
    }
    fn is_device(&self, name: &str) -> bool {
        !self.0.lock().unwrap().software.iter().any(|n| n == name)
    }
    fn open(&mut self, name: &str) -> io::Result<()> {
        while self.0.lock().unwrap().hang {
            std::thread::sleep(Duration::from_millis(10));
        }
        let mut wire = self.0.lock().unwrap();
        if wire.taken {
            return Err(io::Error::other("the port is taken"));
        }
        wire.open.push(name.into());
        Ok(())
    }
    fn close(&mut self, name: &str) {
        self.0.lock().unwrap().open.retain(|n| n != name);
    }
    fn send(&mut self, _: &str, messages: &[Vec<u8>]) -> io::Result<()> {
        let delay = self.0.lock().unwrap().delay;
        std::thread::sleep(delay);
        let mut wire = self.0.lock().unwrap();
        wire.calls += 1;
        for m in messages {
            wire.raw.push(hex(m));
            // The Launchpad's batches (map §1) are read back as one message per light, so the checks
            // below say what each light shows, packed or not.
            match m.as_slice() {
                [0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x0a, items @ .., 0xf7] => {
                    for pair in items.chunks(2) {
                        let (n, v) = (pair[0], pair[1]);
                        let pad = (1..=8).contains(&(n / 10)) && (1..=8).contains(&(n % 10));
                        wire.sent.push(hex(&[if pad { 0x90 } else { 0xb0 }, n, v]));
                    }
                }
                [0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x0b, items @ .., 0xf7] => {
                    for item in items.chunks(4) {
                        let mut one = vec![0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x0b];
                        one.extend_from_slice(item);
                        one.push(0xf7);
                        wire.sent.push(hex(&one));
                    }
                }
                _ => wire.sent.push(hex(m)),
            }
        }
        Ok(())
    }
}

impl FakeMidi {
    fn factory(&self) -> nu9ve_mcp::agent::surface::MidiFactory {
        let wire = self.0.clone();
        Box::new(move |sink: Sink| {
            let mut w = wire.lock().unwrap();
            w.systems += 1;
            w.sink = Some(sink.clone());
            drop(w);
            sink(PortEvent::Connected { name: PORT.into() });
            Ok(Box::new(FakeSystem(wire.clone())) as Box<dyn MidiSystem>)
        })
    }
    fn play(&self, bytes: [u8; 3], host_ns: u64) {
        self.play_on(PORT, bytes, host_ns);
    }
    fn play_on(&self, port: &str, bytes: [u8; 3], host_ns: u64) {
        let sink = self.0.lock().unwrap().sink.clone().expect("MIDI is open");
        sink(PortEvent::Message {
            name: port.into(),
            bytes,
            host_ns,
        });
    }
    fn event(&self, event: PortEvent) {
        let sink = self.0.lock().unwrap().sink.clone().expect("MIDI is open");
        if let PortEvent::Disconnected { name } = &event {
            self.0.lock().unwrap().open.retain(|n| n != name);
        }
        sink(event);
    }
    fn sysex(&self, bytes: &[u8]) {
        self.event(PortEvent::SysEx {
            name: PORT.into(),
            bytes: bytes.to_vec(),
            host_ns: 1,
        });
    }
    fn take_calls(&self) -> usize {
        std::mem::take(&mut self.0.lock().unwrap().calls)
    }
    fn raw(&self) -> Vec<String> {
        self.0.lock().unwrap().raw.clone()
    }
    fn sent(&self) -> Vec<String> {
        self.0.lock().unwrap().sent.clone()
    }
    fn take_sent(&self) -> Vec<String> {
        std::mem::take(&mut self.0.lock().unwrap().sent)
    }
    fn take_raw(&self) -> Vec<String> {
        std::mem::take(&mut self.0.lock().unwrap().raw)
    }
    fn is_open(&self) -> bool {
        self.0.lock().unwrap().open.iter().any(|n| n == PORT)
    }
    fn systems(&self) -> usize {
        self.0.lock().unwrap().systems
    }
}

#[cfg(windows)]
use nu9ve_ipc::pipe::Stream;
#[cfg(unix)]
use std::os::unix::net::UnixStream as Stream;

/// As an app connects: to the socket or, on Windows, to the pipe the file names (§2).
#[cfg(unix)]
fn connect(socket: &Path) -> Stream {
    Stream::connect(socket).unwrap()
}

#[cfg(windows)]
fn connect(socket: &Path) -> Stream {
    let file: Value = serde_json::from_slice(&std::fs::read(socket).unwrap()).unwrap();
    assert_eq!(file["contract"], "nu9ve-surface/1");
    let pid = file["pid"].as_u64().unwrap() as u32;
    nu9ve_ipc::pipe::connect(file["pipe"].as_str().unwrap(), pid, Duration::from_secs(5)).unwrap()
}

/// Only this user reads and writes it.
fn make_private(path: &Path, mode: u32) {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(mode)).unwrap();
    }
    #[cfg(windows)]
    let _ = (path, mode);
}

struct App {
    stream: Stream,
}

impl App {
    fn connect(socket: &Path) -> Self {
        #[cfg_attr(unix, allow(unused_mut))]
        let mut stream = connect(socket);
        stream
            .set_read_timeout(Some(Duration::from_secs(5)))
            .unwrap();
        Self { stream }
    }
    fn send(&mut self, message: Value) {
        let bytes = serde_json::to_vec(&message).unwrap();
        self.stream
            .write_all(&(bytes.len() as u32).to_be_bytes())
            .unwrap();
        self.stream.write_all(&bytes).unwrap();
    }
    fn read(&mut self) -> Option<Value> {
        let mut header = [0; 4];
        self.stream.read_exact(&mut header).ok()?;
        let mut payload = vec![0; u32::from_be_bytes(header) as usize];
        self.stream.read_exact(&mut payload).ok()?;
        serde_json::from_slice(&payload).ok()
    }
    /// The next message of a type, skipping the others.
    fn next(&mut self, kind: &str) -> Value {
        let mut skipped = Vec::new();
        loop {
            let Some(m) = self.read() else {
                panic!("no {kind} message; skipped {skipped:?}")
            };
            if m["type"] == kind {
                return m;
            }
            skipped.push(m["type"].clone());
        }
    }
    fn hello(&mut self, app: &str, catalog: Value, states: Value) -> Value {
        self.send(
            json!({"type":"hello","contract":"nu9ve-surface/1","app":app,"pid":std::process::id(),
            "process_start_us":1,"profile_id":null,"catalog":catalog,"states":states}),
        );
        self.next("welcome")
    }
}

/// The server is dropped before the folder.
struct Setup {
    server: Option<Server>,
    root: PathBuf,
    midi: FakeMidi,
    stuck: Option<Stuck>,
    /// §12: what the suite page asked the agent to do.
    done: Arc<Mutex<Vec<Do>>>,
    _dir: tempfile::TempDir,
}

impl Setup {
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().to_path_buf();
        std::fs::create_dir_all(root.join("controllers/_")).unwrap();
        std::fs::create_dir_all(root.join("recording")).unwrap();
        Self {
            _dir: dir,
            root,
            midi: FakeMidi::default(),
            stuck: None,
            server: None,
            done: Arc::default(),
        }
    }
    fn map(&self, app: &str, map: Value) {
        let path = self.root.join(format!("controllers/_/{app}.json"));
        let tmp = path.with_extension("tmp");
        std::fs::write(&tmp, serde_json::to_vec(&map).unwrap()).unwrap();
        std::fs::rename(tmp, path).unwrap();
    }
    fn start(&mut self) -> PathBuf {
        let socket = self.root.join("agent/runtime/surface");
        let server = Server::start(Config {
            socket: socket.clone(),
            controllers: self.root.join("controllers"),
            recording: Some(self.root.join("recording")),
            midi: self.midi.factory(),
            stuck: self.stuck.take(),
            installed: Some(self.root.join("installed")),
            lights: None,
            looks: Some(Box::new(|app: &str| {
                (app == "demo").then(|| LookView {
                    favorites: vec!["warm".into(), "cold".into()],
                    colors: [
                        ("warm".to_owned(), Some("#ff8000".to_owned())),
                        ("cold".to_owned(), Some("blue".to_owned())),
                        ("night".to_owned(), None),
                    ]
                    .into(),
                })
            })),
            suite: Some({
                let done = self.done.clone();
                Box::new(move |what| done.lock().unwrap().push(what))
            }),
        })
        .unwrap();
        self.server = Some(server);
        socket
    }
    /// nu9ve-registry-v1 §10: an installed app with its bundle, a folder.
    fn install(&self, app: &str) {
        let dir = self.root.join("installed");
        std::fs::create_dir_all(&dir).unwrap();
        make_private(&dir, 0o700);
        let bundle = self.root.join(format!("apps/{app}.app"));
        std::fs::create_dir_all(&bundle).unwrap();
        // On Windows the bundle is a package (§12.2).
        #[cfg(windows)]
        std::fs::write(
            bundle.join("AppxManifest.xml"),
            format!("<Identity Name='test.{app}' Publisher='CN=Test'/><Application Id='App'/>"),
        )
        .unwrap();
        let record = json!({"contract":"nu9ve-installed/1","app":app,"app_version":"1.0",
            "bundle":bundle,"engine":"Contents/MacOS/engine","serve":"lines","profile_arg":false,
            "team_id":null,"written_at":"2026-12-13T12:00:00Z"});
        let path = dir.join(format!("{app}.json"));
        std::fs::write(&path, serde_json::to_vec(&record).unwrap()).unwrap();
        make_private(&path, 0o600);
    }
    fn suite_json(&self, v: Value) {
        let path = self.root.join("controllers/suite.json");
        let tmp = path.with_extension("tmp");
        std::fs::write(&tmp, serde_json::to_vec(&v).unwrap()).unwrap();
        std::fs::rename(tmp, path).unwrap();
    }
    fn done(&self) -> Vec<Do> {
        self.done.lock().unwrap().clone()
    }

    /// A live file of nu9ve-recording-v1 for `app`, as this process.
    fn recording(&self, app: &str, state: &str) {
        let me = nu9ve_ipc::process(std::process::id()).unwrap();
        let session = if state == "idle" {
            Value::Null
        } else {
            json!("ded6fcd1-7019-42e1-835e-c25896147a7f")
        };
        let epoch = if state == "recording" {
            json!({"clock":"coremedia-host-clock","value":1,"timescale":1_000_000_000})
        } else {
            Value::Null
        };
        let file = json!({"contract":"nu9ve-recording/1","app":app,"app_version":"1.0","pid":std::process::id(),
            "process_start_us":me.start_us,"seq":1,"state":state,"session_id":session,"epoch":epoch,
            "epoch_wall_clock": if state == "recording" { json!("2026-11-27T18:00:00.123Z") } else { Value::Null },
            "captures": if state == "idle" { json!([]) } else { json!(["screen"]) },
            "ended_at":null,"written_at":"2026-11-27T18:00:00.125Z"});
        let path = self.root.join(format!("recording/{app}.json"));
        let tmp = self.root.join(format!("recording/.{app}.tmp"));
        std::fs::write(&tmp, serde_json::to_vec(&file).unwrap()).unwrap();
        std::fs::rename(tmp, path).unwrap();
    }
}

fn launchpad(mappings: Value) -> Value {
    json!({"schemaVersion":1,"enabled":true,"devices":[{"match":"Launchpad Pro","profile":"novation-launchpad-pro","mappings":mappings}]})
}

fn catalog() -> Value {
    json!([
        {"id":"recording.toggle","title":"Grabar","group":"Grabación","kind":"trigger"},
        {"id":"preset.select","title":"Preset","group":"Presets","kind":"trigger","arguments":[{"value":"a","title":"A"}]},
        {"id":"scene.crossfade","title":"Mezcla","group":"Escena","kind":"continuous","color":"purple"}
    ])
}

#[test]
fn an_app_gets_its_actions_and_its_lights() {
    let mut s = Setup::new();
    s.map(
        "recorder",
        launchpad(json!([
            {"control":"pad-1-1","action":"recording.toggle","color":"red"},
            {"control":"top-1","action":"preset.select","argument":"a","color":"cyan"},
            {"control":"pad-2-1","action":"scene.crossfade"},
            {"control":"pad-3-1","action":"unknown.action"}
        ])),
    );
    let socket = s.start();
    assert_eq!(
        s.midi.systems(),
        0,
        "nothing opens MIDI before an app with a map connects"
    );
    let mut app = App::connect(&socket);
    let welcome = app.hello(
        "recorder",
        catalog(),
        json!([{"action":"recording.toggle","state":"available"},
               {"action":"preset.select","argument":"a","state":"active"}]),
    );
    assert_eq!(welcome["contract"], "nu9ve-surface/1");
    let (mut page, mut devices) = (Value::Null, Value::Null);
    while page.is_null() || devices.is_null() {
        let m = app.read().expect("page and devices");
        match m["type"].as_str() {
            Some("page") => page = m,
            Some("devices") => devices = m,
            _ => {}
        }
    }
    assert_eq!(page["page"], true);
    assert_eq!(devices["devices"][0]["profile"], "novation-launchpad-pro");
    assert_eq!(devices["devices"][0]["port"], PORT);
    let device = devices["devices"][0]["device"].as_str().unwrap().to_owned();

    // Connected: init, every light off, the mode queries (§4.2), then the states: red dim (available),
    // cyan bright (active), the catalog's purple, dim, for an action with no state yet, and Session (the
    // page control) dim.
    assert!(eventually(
        || s.midi.is_open() && s.midi.sent().len() >= 1 + 96 + 2 + 4
    ));
    let sent = s.midi.take_sent();
    assert_eq!(sent[0], "F0 00 20 29 02 10 2C 03 F7");
    assert_eq!(
        sent[97..99],
        ["F0 00 20 29 02 10 2D F7", "F0 00 20 29 02 10 2F F7"]
    );
    assert_eq!(
        sent[99..],
        ["B0 5B 25", "B0 5F 01", "90 51 07", "90 47 33"],
        "{sent:?}"
    );
    assert!(
        !sent[99..].iter().any(|m| m.starts_with("90 3D")),
        "an unknown action stays dark"
    );
    // Map §1: the 96 lights off went as one message, and the four lights as another.
    let raw = s.midi.take_raw();
    assert_eq!(raw.len(), 5, "{raw:?}");
    assert!(
        raw[1].starts_with("F0 00 20 29 02 10 0A ")
            && raw[4].starts_with("F0 00 20 29 02 10 0A 5B 25 5F 01")
    );

    // A press of any velocity is the action, once, with the host clock of the message.
    s.midi.play([0x90, 81, 1], 123_000_000);
    s.midi.play([0x90, 81, 0], 124_000_000);
    let action = app.next("action");
    assert_eq!(
        (
            &action["action"],
            &action["via"],
            &action["control"],
            &action["host_ns"]
        ),
        (
            &json!("recording.toggle"),
            &json!("page"),
            &json!("pad-1-1"),
            &json!(123_000_000)
        )
    );
    assert_eq!(action["device"], device);
    s.midi.play([0xb0, 91, 127], 125_000_000);
    let action = app.next("action");
    assert_eq!(
        (&action["action"], &action["argument"]),
        (&json!("preset.select"), &json!("a"))
    );

    // A button on a continuous action toggles it between 1 and 0.
    s.midi.play([0x90, 71, 127], 126_000_000);
    assert_eq!(app.next("action")["value"], 1.0);
    s.midi.play([0x90, 71, 0], 127_000_000);
    s.midi.play([0x90, 71, 127], 128_000_000);
    assert_eq!(app.next("action")["value"], 0.0);

    // A state with its own light: only what changed is sent.
    app.send(json!({"type":"states","states":[{"action":"recording.toggle","state":"active","light":{"color":"red","motion":"pulse"}}]}));
    assert!(eventually(|| s.midi.sent().len() >= 2));
    assert_eq!(
        s.midi.take_sent(),
        ["90 51 05", "F0 00 20 29 02 10 28 51 05 F7"]
    );

    // An exact color (§4 `rgb`) draws with the profile's RGB message; a mapping's color still wins.
    app.send(json!({"type":"states","states":[
        {"action":"scene.crossfade","state":"active","light":{"color":"purple","rgb":"#8000ff"}},
        {"action":"recording.toggle","state":"active","light":{"color":"red","rgb":"#00ff00"}}]}));
    assert!(eventually(|| s.midi.sent().len() >= 2));
    let sent = s.midi.take_sent();
    assert!(
        sent.contains(&"F0 00 20 29 02 10 0B 47 20 00 3F F7".to_owned()),
        "{sent:?}"
    );
    assert!(
        sent.contains(&"90 51 05".to_owned()),
        "the mapping's red, still: {sent:?}"
    );
    assert!(!sent.iter().any(|m| m.contains(" 0B 51 ")), "{sent:?}");

    // The map changes on disk: the agent reads it again by itself.
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-2","action":"recording.toggle","color":"green"}])),
    );
    assert!(
        eventually(|| s.midi.sent().len() >= 3),
        "{:?}",
        s.midi.sent()
    );
    let sent = s.midi.take_sent();
    assert!(sent.contains(&"90 51 00".to_owned()) && sent.contains(&"B0 5B 00".to_owned()));
    assert!(sent.iter().any(|m| m.starts_with("90 52 15")), "{sent:?}");

    // Bye: the lights go off and, with no app left, MIDI closes.
    app.send(json!({"type":"bye"}));
    assert!(eventually(|| !s.midi.is_open()));
    assert!(s.midi.sent().contains(&"90 52 00".to_owned()));
}

#[test]
fn momentary_trigger_sends_press_and_release() {
    let mut s = Setup::new();
    s.map(
        "app",
        launchpad(json!([{"control":"pad-1-1","action":"scroll"}])),
    );
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello(
        "app",
        json!([{"id":"scroll","title":"Scroll","kind":"trigger","momentary":true}]),
        json!([]),
    );
    assert_eq!(app.next("page")["page"], true);
    assert!(eventually(|| s.midi.is_open()));

    s.midi.play([0x90, 81, 127], 1_000_000);
    s.midi.play([0x90, 81, 0], 2_000_000);
    for (value, timestamp) in [(1.0, 1_000_000), (0.0, 2_000_000)] {
        let event = app.next("action");
        assert_eq!(event["action"], "scroll");
        assert_eq!(event["control"], "pad-1-1");
        assert_eq!(event["value"], value);
        assert_eq!(event["host_ns"], timestamp);
    }
}

#[test]
fn the_page_follows_focus_and_a_recording_zone_stays() {
    let mut s = Setup::new();
    let mut recorder_map = launchpad(json!([
        {"control":"pad-1-1","action":"preset.select","argument":"a"},
        {"control":"left-8","action":"recording.toggle","color":"red"}
    ]));
    recorder_map["devices"][0]["zones"] = json!([{"when":"recording","controls":["left-8"]}]);
    s.map("recorder", recorder_map);
    s.map(
        "player",
        launchpad(json!([{"control":"pad-1-1","action":"scene.crossfade"}])),
    );
    let socket = s.start();
    let mut recorder = App::connect(&socket);
    recorder.hello("recorder", catalog(), json!([]));
    assert_eq!(recorder.next("page")["page"], true);
    let mut player = App::connect(&socket);
    player.hello("player", catalog(), json!([]));

    // The player comes to the front: the page is its.
    player.send(json!({"type":"focus","active":true}));
    assert_eq!(player.next("page")["page"], true);
    assert_eq!(recorder.next("page")["page"], false);
    s.midi.play([0x90, 81, 127], 1_000_000);
    let action = player.next("action");
    assert_eq!(
        (&action["action"], &action["via"]),
        (&json!("scene.crossfade"), &json!("page"))
    );

    // Record is the recorder's only while it records.
    s.midi.play([0xb0, 10, 127], 2_000_000);
    s.midi.play([0xb0, 10, 0], 2_100_000);
    // Only what is sent from now on: left-8 was already red while the recorder had the page.
    s.midi.take_sent();
    s.recording("recorder", "recording");
    // The agent sees the signal by itself and lights the zone (red, available: dim).
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "B0 0A 07")),
        "{:?}",
        s.midi.sent()
    );
    s.midi.play([0xb0, 10, 127], 3_000_000);
    let action = recorder.next("action");
    assert_eq!(
        (&action["action"], &action["via"], &action["host_ns"]),
        (
            &json!("recording.toggle"),
            &json!("zone"),
            &json!(3_000_000)
        )
    );

    // The recorder comes to the front.
    recorder.send(json!({"type":"focus","active":true}));
    assert_eq!(recorder.next("page")["page"], true);
    assert_eq!(player.next("page")["page"], false);

    // The agent stops: lights off, `released` to every app.
    s.server.take().unwrap().stop();
    assert_eq!(recorder.next("released")["type"], "released");
    assert_eq!(player.next("released")["type"], "released");
    assert!(!s.midi.is_open());
    assert!(s.midi.sent().iter().any(|m| m == "B0 0A 00"));
}

#[test]
fn a_bad_hello_is_closed_and_an_app_without_a_map_opens_nothing() {
    let mut s = Setup::new();
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.send(json!({"type":"hello","contract":"nu9ve-surface/2","app":"recorder","pid":1,"process_start_us":1,"profile_id":null,"catalog":[],"states":[]}));
    assert!(app.read().is_none(), "another major version is closed");
    let mut app = App::connect(&socket);
    app.send(json!({"type":"states","states":[]}));
    assert!(app.read().is_none(), "hello comes first");
    let mut app = App::connect(&socket);
    let welcome = app.hello("plain", catalog(), json!([]));
    assert_eq!(welcome["devices"], json!([]));
    std::thread::sleep(Duration::from_millis(100));
    assert_eq!(s.midi.systems(), 0, "no map: MIDI stays closed");
}

#[test]
fn the_page_control_pins_each_app_then_follows_the_front_again() {
    let mut s = Setup::new();
    std::fs::write(
        s.root.join("controllers/suite.json"),
        r#"{"schemaVersion":1,"devices":[{"match":"Launchpad Pro","pageControl":"bottom-8"}]}"#,
    )
    .unwrap();
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    s.map(
        "player",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    let socket = s.start();
    let mut recorder = App::connect(&socket);
    recorder.hello("recorder", catalog(), json!([]));
    assert_eq!(recorder.next("page")["page"], true);
    let mut player = App::connect(&socket);
    player.hello("player", catalog(), json!([]));
    // The page control is lit, dim while the page follows the front (bottom-8 is CC 8).
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "B0 08 01")),
        "{:?}",
        s.midi.sent()
    );

    let press = |m: &FakeMidi, t: u64| {
        m.play([0xb0, 8, 127], t);
        m.play([0xb0, 8, 0], t + 1);
    };
    press(&s.midi, 1_000_000);
    let page = player.next("page");
    assert_eq!(page["page"], true, "pinned to the next app");
    assert_eq!(page["pinned"], true, "the app can say the page is pinned");
    assert_eq!(recorder.next("page")["page"], false);
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "B0 08 03")),
        "pinned: bright"
    );
    // Coming to the front does not take a pinned page.
    recorder.send(json!({"type":"focus","active":true}));
    s.midi.play([0x90, 81, 127], 2_000_000);
    assert_eq!(player.next("action")["action"], "recording.toggle");
    // Past the last app the page follows the front again: the recorder.
    press(&s.midi, 3_000_000);
    assert_eq!(recorder.next("page")["page"], true);
    assert_eq!(player.next("page")["page"], false);
}

#[test]
fn session_changes_page_by_default_and_suite_json_can_turn_it_off() {
    let mut s = Setup::new();
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    s.map(
        "player",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"},
                                     {"control":"top-5","action":"scene.crossfade"}])),
    );
    let socket = s.start();
    let mut recorder = App::connect(&socket);
    recorder.hello("recorder", catalog(), json!([]));
    assert_eq!(recorder.next("page")["page"], true);
    let mut player = App::connect(&socket);
    player.hello("player", catalog(), json!([]));

    // Session (top-5, CC 0x5F) is the profile's page control: reserved, even if a map uses it.
    s.midi.play([0xb0, 0x5f, 127], 1_000_000);
    s.midi.play([0xb0, 0x5f, 0], 1_100_000);
    assert_eq!(player.next("page")["page"], true);
    assert_eq!(recorder.next("page")["page"], false);

    // suite.json says no page control for this model: Session is the player's again.
    std::fs::write(
        s.root.join("controllers/suite.json"),
        r#"{"schemaVersion":1,"devices":[{"match":"Launchpad Pro","pageControl":null}]}"#,
    )
    .unwrap();
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "B0 5F 33")),
        "the player's purple, dim"
    );
    s.midi.play([0xb0, 0x5f, 127], 2_000_000);
    assert_eq!(player.next("action")["action"], "scene.crossfade");
}

#[test]
fn a_controllers_folder_created_after_the_agent_started_is_seen() {
    let mut s = Setup::new();
    std::fs::remove_dir_all(s.root.join("controllers")).unwrap();
    let socket = s.start();
    #[cfg(unix)]
    assert!(
        std::fs::symlink_metadata(&socket).is_ok_and(|m| {
            use std::os::unix::fs::PermissionsExt;
            m.permissions().mode() & 0o077 == 0
        }),
        "the socket appears already private"
    );
    let mut app = App::connect(&socket);
    app.hello("recorder", catalog(), json!([]));
    std::thread::sleep(Duration::from_millis(100));
    assert_eq!(s.midi.systems(), 0, "no map yet");
    // The app creates the folder and writes its first map, as a migration does.
    std::fs::create_dir_all(s.root.join("controllers/_")).unwrap();
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    assert!(
        eventually(|| s.midi.is_open()),
        "the agent opens the controller without a restart"
    );
    assert_eq!(app.next("page")["pinned"], false);
}

/// A message of the agent, if one comes within `ms`.
fn within(app: &mut App, kind: &str, ms: u64) -> Option<Value> {
    app.stream
        .set_read_timeout(Some(Duration::from_millis(ms)))
        .unwrap();
    let found = loop {
        match app.read() {
            Some(m) if m["type"] == kind => break Some(m),
            Some(_) => continue,
            None => break None,
        }
    };
    app.stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    found
}

/// The next `devices` whose first device says `mode_ok` is `ok` (or that has none, for `None`).
fn devices_until(app: &mut App, ok: Option<bool>) -> Value {
    loop {
        let d = app.next("devices");
        if d["devices"][0]["mode_ok"].as_bool() == ok {
            return d;
        }
    }
}

/// The RGB lights of a pad (Programmer number `n`) among the messages, unpacked: (r, g, b) 0–63.
fn rgb_of(sent: &[String], n: u8) -> Vec<[u8; 3]> {
    let prefix = format!("F0 00 20 29 02 10 0B {n:02X} ");
    sent.iter()
        .filter_map(|m| m.strip_prefix(&prefix))
        .map(|rest| {
            let b: Vec<u8> = rest
                .split(' ')
                .take(3)
                .map(|x| u8::from_str_radix(x, 16).unwrap())
                .collect();
            [b[0], b[1], b[2]]
        })
        .collect()
}

fn effects_catalog() -> Value {
    json!([{"id":"catchup.start","title":"Poner al día","group":"Inicio","kind":"trigger","color":"cyan"}])
}

fn effects_map() -> Value {
    launchpad(json!([{"control":"pad-1-8","action":"catchup.start"}]))
}

#[test]
fn an_effect_runs_is_replaced_and_stops() {
    let mut s = Setup::new();
    s.map("player", effects_map());
    let socket = s.start();
    let mut app = App::connect(&socket);
    let welcome = app.hello(
        "player",
        effects_catalog(),
        json!([{"action":"catchup.start","state":"available","light":{"color":"cyan","motion":"pulse"}}]),
    );
    assert_eq!(
        welcome["effects"],
        json!([
            "breathe",
            "particles",
            "converge",
            "glow",
            "burst",
            "finish",
            "sweep"
        ])
    );
    assert_eq!(welcome["fps"], 30);
    assert_eq!(app.next("page")["page"], true);
    assert!(eventually(|| s.midi.sent().iter().any(|m| m == "90 58 25")));
    std::thread::sleep(Duration::from_millis(100));
    assert!(
        rgb_of(&s.midi.take_sent(), 0x57).is_empty(),
        "no frames before an effect"
    );

    // Particles in the top right quadrant: frames come, never on the action's own pad.
    app.send(
        json!({"type":"effect","id":"catchup","kind":"particles","anchor":"pad-1-8",
        "region":"quadrant","color":"cyan","rgb":"#3fa9f5","energy":0.9}),
    );
    s.midi.take_raw();
    s.midi.take_calls();
    std::thread::sleep(Duration::from_millis(1000));
    let raw = s.midi.take_raw();
    let frames = s.midi.take_calls();
    let sent = s.midi.take_sent();
    assert!(
        (10..=31).contains(&frames),
        "about 30 frames a second, never more: {frames}"
    );
    assert!(
        raw.len() <= 2 * frames,
        "a frame is one or two messages (exact colors, lights off): {} in {frames}",
        raw.len()
    );
    assert!(
        raw.iter()
            .all(|m| m.starts_with("F0 00 20 29 02 10 0") || m.len() <= 8),
        "{raw:?}"
    );
    assert!(rgb_of(&sent, 0x58).is_empty(), "the action's light wins");
    let quadrant: Vec<u8> = vec![0x55, 0x56, 0x57, 0x4b, 0x4c, 0x4d, 0x4e, 0x41, 0x42, 0x43];
    assert!(
        quadrant.iter().any(|n| !rgb_of(&sent, *n).is_empty()),
        "{sent:?}"
    );
    assert!(
        sent.iter()
            .all(|m| !m.starts_with("F0 00 20 29 02 10 0B 51")),
        "nothing outside the quadrant"
    );

    // Replaced: no cut, still frames, and the action's light untouched.
    app.send(
        json!({"type":"effect","id":"catchup","kind":"converge","anchor":"pad-1-8",
        "region":"quadrant","color":"cyan","rgb":"#3fa9f5"}),
    );
    std::thread::sleep(Duration::from_millis(400));
    assert!(s.midi.take_raw().len() >= 4);

    // Unknown kinds are answered; invalid ones are not.
    app.send(json!({"type":"effect","id":"beat","kind":"strobe"}));
    assert_eq!(app.next("effect_unknown")["id"], "beat");
    app.send(json!({"type":"effect","id":"bad","kind":"glow","region":"ring"}));

    // A `once` effect ends by itself and says so.
    app.send(json!({"type":"effect","id":"done","kind":"burst","anchor":"pad-1-8","region":"all","once":true}));
    let started = Instant::now();
    assert_eq!(app.next("effect_done")["id"], "done");
    assert!(started.elapsed() >= Duration::from_millis(600));

    // Stopped: the quadrant goes dark and the timer stops.
    app.send(json!({"type":"effect_stop","id":"catchup"}));
    std::thread::sleep(Duration::from_millis(200));
    s.midi.take_raw();
    std::thread::sleep(Duration::from_millis(400));
    assert!(
        s.midi.take_raw().is_empty(),
        "no effect: nothing runs by time"
    );
    let lit = s.midi.sent();
    assert!(
        lit.iter().any(|m| m == "90 57 00" || m == "90 4E 00"),
        "{lit:?}"
    );

    // The app goes away: its effects go with it, and MIDI closes.
    app.send(json!({"type":"effect","id":"glow","kind":"glow","region":"all"}));
    std::thread::sleep(Duration::from_millis(100));
    app.send(json!({"type":"bye"}));
    assert!(eventually(|| !s.midi.is_open()));
    s.midi.take_raw();
    std::thread::sleep(Duration::from_millis(200));
    assert!(s.midi.take_raw().is_empty());
}

#[test]
fn effects_stay_under_a_recording_zone_and_dim_while_it_captures() {
    let mut s = Setup::new();
    let mut recorder_map =
        launchpad(json!([{"control":"left-8","action":"recording.toggle","color":"red"}]));
    recorder_map["devices"][0]["zones"] = json!([{"when":"recording","controls":["left-8"]}]);
    s.map("recorder", recorder_map);
    s.map("player", effects_map());
    let socket = s.start();
    let mut recorder = App::connect(&socket);
    recorder.hello("recorder", catalog(), json!([]));
    let mut player = App::connect(&socket);
    player.hello("player", effects_catalog(), json!([]));
    player.send(json!({"type":"focus","active":true}));
    assert_eq!(player.next("page")["page"], true);

    // A glow on everything, at full level: left-8 (CC 0x0A) is the player's page, so it glows too.
    player.send(
        json!({"type":"effect","id":"glow","kind":"glow","region":"all","color":"cyan","level":1}),
    );
    assert!(eventually(|| !rgb_of(&s.midi.sent(), 0x0a).is_empty()));
    std::thread::sleep(Duration::from_millis(300));
    let before = rgb_of(&s.midi.take_sent(), 0x33);
    assert!(
        before.iter().all(|c| c[1] >= 37),
        "full glow, before: {before:?}"
    );

    // The recorder records: its zone is its own, red and dim, and no effect paints it.
    s.recording("recorder", "recording");
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "B0 0A 07")),
        "{:?}",
        s.midi.sent()
    );
    s.midi.take_sent();
    std::thread::sleep(Duration::from_millis(500));
    let sent = s.midi.take_sent();
    assert!(rgb_of(&sent, 0x0a).is_empty(), "the zone wins: {sent:?}");
    // While it captures, the other effects are at half brightness.
    let during = rgb_of(&sent, 0x33);
    assert!(
        !during.is_empty() && during.iter().all(|c| c[1] <= 32),
        "dimmed: {during:?}"
    );

    // Its zone stays dark for effects even when its light is off (the action left the catalog).
    recorder.send(json!({"type":"catalog","catalog":[]}));
    assert!(eventually(|| s.midi.sent().iter().any(|m| m == "B0 0A 00")));
    std::thread::sleep(Duration::from_millis(300));
    assert!(rgb_of(&s.midi.take_sent(), 0x0a).is_empty());
}

#[test]
fn the_device_goes_away_and_comes_back_with_the_frame_of_now() {
    let mut s = Setup::new();
    s.map("player", effects_map());
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello("player", effects_catalog(), json!([]));
    assert_eq!(app.next("page")["page"], true);
    app.send(json!({"type":"effect","id":"glow","kind":"glow","region":"all","color":"cyan","level":0.5}));
    assert!(eventually(|| !rgb_of(&s.midi.sent(), 0x33).is_empty()));

    // Unplugged: nothing is drawn, and nothing runs by time.
    s.midi.event(PortEvent::Disconnected { name: PORT.into() });
    devices_until(&mut app, None);
    s.midi.take_raw();
    std::thread::sleep(Duration::from_millis(300));
    assert!(s.midi.take_raw().is_empty(), "no device, no frames");

    // Back: init, every light off, the queries and the glow where it is now, without the app doing anything.
    s.midi.take_sent();
    s.midi.event(PortEvent::Connected { name: PORT.into() });
    assert!(eventually(
        || s.midi.is_open() && !rgb_of(&s.midi.sent(), 0x33).is_empty()
    ));
    let sent = s.midi.sent();
    assert_eq!(sent[0], "F0 00 20 29 02 10 2C 03 F7");
    assert_eq!(
        sent[1..97].iter().filter(|m| m.ends_with(" 00")).count(),
        96
    );
    assert_eq!(sent[97], "F0 00 20 29 02 10 2D F7");
    devices_until(&mut app, Some(true));

    // The agent restarts: the app connects again and sends its effect again; it is drawn again.
    s.server.take().unwrap().stop();
    assert_eq!(app.next("released")["type"], "released");
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello("player", effects_catalog(), json!([]));
    app.send(json!({"type":"effect","id":"glow","kind":"glow","region":"all","color":"cyan","level":0.5}));
    s.midi.take_sent();
    assert!(eventually(|| !rgb_of(&s.midi.sent(), 0x33).is_empty()));
}

#[test]
fn leaving_programmer_redraws_at_most_every_two_seconds() {
    let mut s = Setup::new();
    s.map("player", effects_map());
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello("player", effects_catalog(), json!([]));
    assert_eq!(app.next("page")["page"], true);
    assert!(eventually(|| s.midi.sent().iter().any(|m| m == "90 58 27")));
    std::thread::sleep(Duration::from_millis(100));
    let inits = |m: &FakeMidi| {
        m.raw()
            .iter()
            .filter(|r| *r == "F0 00 20 29 02 10 2C 03 F7")
            .count()
    };
    assert_eq!(inits(&s.midi), 1);

    // Someone picks Note layout on the unit: a note of no control (20 is not a Programmer pad). The agent
    // was just connected, so it waits for its 2 s, says the device is out and sends no action.
    s.midi.play([0x90, 20, 100], 1_000_000);
    devices_until(&mut app, Some(false));
    s.midi.play([0x90, 0x58, 100], 2_000_000);
    assert!(
        within(&mut app, "action", 300).is_none(),
        "no action while out of mode"
    );
    assert_eq!(inits(&s.midi), 1, "at most one redraw every 2 s");

    // The 2 s pass: init, everything again, and the mode counts as back.
    devices_until(&mut app, Some(true));
    assert_eq!(inits(&s.midi), 2);
    assert!(
        s.midi.sent().iter().rev().take(20).any(|m| m == "90 58 27"),
        "the action light again"
    );
    s.midi.play([0x90, 0x58, 100], 3_000_000);
    assert_eq!(app.next("action")["action"], "catchup.start");

    // The unit says by SysEx it is in Note layout (2Fh 00h): out, and a redraw once 2 s have passed.
    s.midi
        .sysex(&[0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x2f, 0x00, 0xf7]);
    devices_until(&mut app, Some(false));
    // It says Programmer (03h) before then: back, redrawn when the 2 s are up.
    s.midi
        .sysex(&[0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x2f, 0x03, 0xf7]);
    devices_until(&mut app, Some(true));
    assert_eq!(inits(&s.midi), 3);
    // A status that agrees with what the agent knows changes nothing.
    s.midi
        .sysex(&[0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x2d, 0x01, 0xf7]);
    std::thread::sleep(Duration::from_millis(100));
    assert_eq!(inits(&s.midi), 3);
}

#[test]
fn the_frame_timer_runs_only_while_an_effect_is_seen() {
    let mut s = Setup::new();
    s.map("player", effects_map());
    s.map(
        "other",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    let socket = s.start();
    let mut player = App::connect(&socket);
    player.hello("player", effects_catalog(), json!([]));
    let mut other = App::connect(&socket);
    other.hello("other", catalog(), json!([]));
    other.send(json!({"type":"focus","active":true}));
    assert_eq!(other.next("page")["page"], true);

    // The player's effect is not seen without the page: no frames.
    player.send(
        json!({"type":"effect","id":"catchup","kind":"particles","anchor":"pad-1-8",
        "region":"quadrant","color":"cyan","energy":1}),
    );
    std::thread::sleep(Duration::from_millis(150));
    s.midi.take_raw();
    std::thread::sleep(Duration::from_millis(400));
    assert!(
        s.midi.take_raw().is_empty(),
        "an effect without the page runs nothing"
    );

    // The player comes to the front: its effect shows in the phase it is in.
    player.send(json!({"type":"focus","active":true}));
    assert!(eventually(|| s.midi.raw().len() >= 5));
    // Back to the other app: the effect is hidden and the timer stops.
    other.send(json!({"type":"focus","active":true}));
    std::thread::sleep(Duration::from_millis(150));
    s.midi.take_raw();
    std::thread::sleep(Duration::from_millis(400));
    assert!(s.midi.take_raw().is_empty());
}

#[test]
fn a_slow_output_skips_frames_and_an_action_never_waits_for_them() {
    let mut s = Setup::new();
    s.map("player", effects_map());
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello("player", effects_catalog(), json!([]));
    assert_eq!(app.next("page")["page"], true);
    app.send(json!({"type":"effect","id":"glow","kind":"glow","region":"all","color":"cyan"}));
    assert!(eventually(|| !rgb_of(&s.midi.sent(), 0x33).is_empty()));

    // A press while frames run comes at once, with the clock of its message.
    let pressed = Instant::now();
    s.midi.play([0x90, 0x58, 100], 9_000_000);
    let action = app.next("action");
    assert_eq!(action["host_ns"], 9_000_000);
    assert!(pressed.elapsed() < Duration::from_millis(100));

    // Each send takes 100 ms: frames skip, they do not pile up behind the output.
    s.midi.0.lock().unwrap().delay = Duration::from_millis(100);
    std::thread::sleep(Duration::from_millis(200));
    s.midi.take_calls();
    std::thread::sleep(Duration::from_millis(1000));
    let frames = s.midi.take_calls();
    assert!(frames <= 11, "one frame per send at most: {frames}");
    app.send(json!({"type":"effect_stop","id":"glow"}));
    std::thread::sleep(Duration::from_millis(400));
    s.midi.take_calls();
    std::thread::sleep(Duration::from_millis(400));
    assert_eq!(s.midi.take_calls(), 0, "nothing was queued");
    s.midi.0.lock().unwrap().delay = Duration::ZERO;
}

#[test]
fn a_loop_stuck_on_one_event_calls_the_watchdog() {
    let mut s = Setup::new();
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    let (tx, rx) = std::sync::mpsc::channel();
    let tx = Mutex::new(tx);
    s.stuck = Some(Stuck {
        after: Duration::from_millis(300),
        then: Box::new(move |why| {
            let _ = tx.lock().unwrap().send(why.to_owned());
        }),
    });
    let socket = s.start();
    // An ordinary session never wakes it: every event ends well within its time.
    let mut first = App::connect(&socket);
    first.hello("recorder", catalog(), json!([]));
    assert!(eventually(|| s.midi.is_open()));
    first.send(json!({"type":"bye"}));
    assert!(eventually(|| !s.midi.is_open()));
    assert!(rx.recv_timeout(Duration::from_millis(600)).is_err());

    // Opening the controller never returns: the watchdog says so once.
    s.midi.0.lock().unwrap().hang = true;
    let mut app = App::connect(&socket);
    app.send(
        json!({"type":"hello","contract":"nu9ve-surface/1","app":"recorder","pid":std::process::id(),
        "process_start_us":1,"profile_id":null,"catalog":catalog(),"states":[]}),
    );
    let why = rx
        .recv_timeout(Duration::from_secs(5))
        .expect("the watchdog");
    assert!(why.contains("surface loop"), "{why}");
    s.midi.0.lock().unwrap().hang = false;
    assert!(eventually(|| s.midi.is_open()));
}

#[test]
fn a_port_another_program_has_is_opened_once_it_is_free() {
    let mut s = Setup::new();
    s.midi.0.lock().unwrap().taken = true;
    for app in ["recorder", "player"] {
        s.map(
            app,
            launchpad(json!([{"control":"pad-1-1","action":"recording.toggle","color":"red"}])),
        );
    }
    let socket = s.start();
    let mut recorder = App::connect(&socket);
    recorder.hello("recorder", catalog(), json!([]));
    // It does not open: to the app it is not there, and nothing is drawn.
    assert!(eventually(|| s.midi.systems() == 1));
    while recorder.next("devices")["devices"] != json!([]) {}
    assert!(s.midi.raw().is_empty(), "{:?}", s.midi.raw());

    // The program that had it lets go and connects, as §1 asks: the port opens with its whole frame.
    s.midi.0.lock().unwrap().taken = false;
    let mut player = App::connect(&socket);
    player.hello("player", catalog(), json!([]));
    assert!(eventually(|| s.midi.is_open()));
    assert_eq!(recorder.next("devices")["devices"][0]["port"], PORT);
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "90 51 07")),
        "{:?}",
        s.midi.sent()
    );
    s.midi.play([0x90, 81, 127], 1_000);
    assert_eq!(recorder.next("action")["action"], "recording.toggle");
}

#[test]
fn a_port_the_profile_does_not_list_is_never_opened() {
    let mut s = Setup::new();
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello("recorder", catalog(), json!([]));
    assert!(eventually(|| s.midi.is_open()));
    // The Launchpad Pro also shows a Live Port: `match` is in its name, the profile lists only the
    // Standalone Port.
    s.midi.event(PortEvent::Connected {
        name: "Launchpad Pro Live Port".into(),
    });
    app.send(json!({"type":"focus"}));
    std::thread::sleep(Duration::from_millis(200));
    assert_eq!(s.midi.0.lock().unwrap().open, [PORT]);
    let devices = app.next("devices");
    assert_eq!(devices["devices"].as_array().unwrap().len(), 1, "{devices}");
}

/// What each pad shows after `sent`: its last message, a note value or an exact color.
fn pads_after(sent: &[String]) -> std::collections::BTreeMap<u8, bool> {
    let mut lit = std::collections::BTreeMap::new();
    for m in sent {
        let b: Vec<u8> = m
            .split(' ')
            .map(|x| u8::from_str_radix(x, 16).unwrap())
            .collect();
        match b.as_slice() {
            [0x90, n, v] => {
                lit.insert(*n, *v != 0);
            }
            [0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x0b, n, r, g, bl, 0xf7] => {
                lit.insert(*n, (*r, *g, *bl) != (0, 0, 0));
            }
            _ => {}
        }
    }
    lit
}

#[test]
fn the_last_app_leaving_darkens_every_pad_effects_included() {
    let mut s = Setup::new();
    s.map("player", effects_map());
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello("player", effects_catalog(), json!([]));
    assert_eq!(app.next("page")["page"], true);
    app.send(json!({"type":"effect","id":"glow","kind":"glow","region":"all","color":"cyan","level":1.0}));
    assert!(eventually(|| pads_after(&s.midi.sent())
        .values()
        .filter(|l| **l)
        .count()
        > 30));
    app.send(json!({"type":"bye"}));
    assert!(eventually(|| !s.midi.is_open()));
    let after = pads_after(&s.midi.sent());
    let pads: Vec<u8> = (1..=8)
        .flat_map(|r| (1..=8).map(move |c| r * 10 + c))
        .collect();
    for pad in pads {
        assert_eq!(after.get(&pad), Some(&false), "pad {pad} is still lit");
    }
}

fn hot_cue_map() -> Value {
    launchpad(json!([
        {"control":"pad-1-1","action":"deck.hot_cue","argument":{"deck":"a","slot":1},"color":"green"},
        {"control":"pad-1-2","action":"deck.hot_cue","argument":{"deck":"b","slot":1},"color":"green"}
    ]))
}

fn hot_cue_catalog() -> Value {
    json!([{"id":"deck.hot_cue","title":"Hot cue","group":"Deck","kind":"trigger"}])
}

#[test]
fn object_arguments_reach_only_an_app_that_names_them() {
    let mut s = Setup::new();
    s.map("old", hot_cue_map());
    s.map("grid", hot_cue_map());
    let socket = s.start();

    // An app that did not name `object_arguments`: its object mappings stay dark and send nothing, and
    // an object in its states is not read as the state without argument.
    let mut old = App::connect(&socket);
    let welcome = old.hello(
        "old",
        hot_cue_catalog(),
        json!([{"action":"deck.hot_cue","argument":{"deck":"a","slot":1},"state":"active"}]),
    );
    assert_eq!(welcome["features"], json!(["object_arguments", "hidden"]));
    assert_eq!(old.next("page")["page"], true);
    assert!(eventually(|| s.midi.is_open()));
    std::thread::sleep(Duration::from_millis(100));
    let lit = pads_after(&s.midi.sent());
    assert_ne!(lit.get(&81), Some(&true));
    assert_ne!(lit.get(&82), Some(&true));
    s.midi.play([0x90, 81, 127], 1_000_000);
    assert!(within(&mut old, "action", 300).is_none());
    old.send(json!({"type":"bye"}));
    assert!(eventually(|| !s.midi.is_open()));
    s.midi.take_sent();

    // One that named it: the light of each object by its canonical form, whatever the order of keys,
    // and the object itself in the action.
    let mut grid = App::connect(&socket);
    grid.send(json!({"type":"hello","contract":"nu9ve-surface/1","app":"grid","pid":std::process::id(),
        "process_start_us":1,"profile_id":null,"features":["object_arguments"],"catalog":hot_cue_catalog(),
        "states":[{"action":"deck.hot_cue","argument":{"slot":1,"deck":"a"},"state":"active"}]}));
    grid.next("welcome");
    assert_eq!(grid.next("page")["page"], true);
    assert!(eventually(|| {
        let lit = pads_after(&s.midi.sent());
        lit.get(&81) == Some(&true) && lit.get(&82) == Some(&true)
    }));
    s.midi.play([0x90, 81, 127], 2_000_000);
    let action = grid.next("action");
    assert_eq!(action["argument"], json!({"deck":"a","slot":1}));
    assert_eq!(action["control"], "pad-1-1");
    grid.send(json!({"type":"states","states":[{"action":"deck.hot_cue","argument":{"deck":"b","slot":1},"state":"off"}]}));
    assert!(eventually(
        || pads_after(&s.midi.sent()).get(&82) == Some(&false)
    ));
    assert_eq!(pads_after(&s.midi.sent()).get(&81), Some(&true));
}

/// The Rust client of `nu9ve-surface` through the lifecycle of contract §7.1, against this agent:
/// connect, page, lights by object argument, an action, and leaving with every pad dark.
#[test]
fn the_rust_client_connects_acts_and_leaves_dark() {
    use nu9ve_surface::{ActionState, Client, Config, Event, Item, Mode, Notice, Session, State};
    let mut s = Setup::new();
    s.map("grid", hot_cue_map());
    let socket = s.start();
    let heard: Arc<Mutex<Vec<Notice>>> = Arc::default();
    let h = heard.clone();
    let client = Client::start(
        Config {
            socket,
            grace: Duration::from_millis(300),
        },
        Session::new(
            "grid",
            None,
            vec![Item::trigger("deck.hot_cue", "Hot cue", "Deck")],
        ),
        move |n| h.lock().unwrap().push(n),
    );
    assert_eq!(client.mode(), Mode::Agent);
    assert!(eventually(
        || client.session(|x| x.object_arguments() && !x.pages().is_empty())
    ));
    let Value::Object(a) = json!({"deck":"a","slot":1}) else {
        unreachable!()
    };
    client.update([State::new("deck.hot_cue", ActionState::Active)
        .argument(nu9ve_surface::Argument::Object(a.clone()))]);
    assert!(eventually(
        || pads_after(&s.midi.sent()).get(&81) == Some(&true)
    ));
    s.midi.play([0x90, 81, 127], 3_000_000);
    assert!(eventually(|| {
        heard.lock().unwrap().iter().any(|n| matches!(n,
        Notice::Event(Event::Action(x)) if x.argument == Some(nu9ve_surface::Argument::Object(a.clone())) && x.host_ns == 3_000_000))
    }));

    client.leave(nu9ve_surface::LEAVE_DELAY);
    assert!(eventually(|| !s.midi.is_open()));
    let after = pads_after(&s.midi.sent());
    for pad in (1..=8).flat_map(|r| (1..=8).map(move |c| r * 10 + c)) {
        assert_eq!(after.get(&pad), Some(&false), "pad {pad} is still lit");
    }
}

#[test]
fn a_map_by_class_maps_a_known_device_without_an_entry() {
    let mut s = Setup::new();
    // Controller-map §7: no entry for the Launchpad, only one for its class; the rest by default.
    s.map(
        "recorder",
        json!({"schemaVersion":1,"enabled":true,
               "classes":[{"class":"grid","mappings":[{"role":"pad-1-1","action":"recording.toggle"}]}]}),
    );
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello("recorder", catalog(), json!([]));
    let devices = app.next("devices");
    assert_eq!(devices["devices"][0]["profile"], "novation-launchpad-pro");
    assert!(eventually(|| s.midi.is_open()));
    // A port no known profile lists, with no device entry, is not opened.
    s.midi.event(PortEvent::Connected {
        name: "Launchpad Pro Live Port".into(),
    });
    // Pad 1·1 by role; pad 1·2 by default: the next trigger of the catalog, one per argument.
    s.midi.play([0x90, 0x51, 0x7f], 1);
    let action = app.next("action");
    assert_eq!(action["action"], "recording.toggle");
    assert_eq!(action["control"], "pad-1-1");
    s.midi.play([0x90, 0x52, 0x7f], 2);
    let action = app.next("action");
    assert_eq!(
        (action["action"].as_str(), action["argument"].as_str()),
        (Some("preset.select"), Some("a"))
    );
    std::thread::sleep(Duration::from_millis(100));
    assert_eq!(s.midi.0.lock().unwrap().open, [PORT]);
}

#[test]
fn generic_opens_an_unknown_device_and_learns_it_as_it_is_touched() {
    let mut s = Setup::new();
    s.midi.0.lock().unwrap().software = vec!["IAC Driver Bus 1".into(), "Some DAW Out".into()];
    s.map(
        "recorder",
        json!({"schemaVersion":1,"enabled":true,"classes":[{"class":"generic"}]}),
    );
    let socket = s.start();
    let mut app = App::connect(&socket);
    app.hello("recorder", catalog(), json!([]));
    assert!(eventually(|| s.midi.is_open()));
    for name in ["Some Synth", "IAC Driver Bus 1", "Some DAW Out"] {
        s.midi.event(PortEvent::Connected { name: name.into() });
    }
    let open = |s: &Setup| {
        let mut o = s.midi.0.lock().unwrap().open.clone();
        o.sort();
        o
    };
    assert!(eventually(|| open(&s).len() == 2), "{:?}", open(&s));
    assert_eq!(
        open(&s),
        [PORT, "Some Synth"],
        "never the IAC nor another app's virtual port"
    );
    // A CC that sends 0 is a button so far; a third value makes it a fader: the first continuous action.
    s.midi.play_on("Some Synth", [0xb0, 0x07, 0x00], 1);
    s.midi.play_on("Some Synth", [0xb0, 0x07, 0x0c], 2);
    let action = app.next("action");
    assert_eq!(action["action"], "scene.crossfade");
    assert_eq!(action["control"], "cc-1-7");
    assert!(action["value"].as_f64().unwrap() > 0.0, "{action}");
    // A note: the first trigger of the catalog.
    s.midi.play_on("Some Synth", [0x90, 0x3c, 0x64], 3);
    let action = app.next("action");
    assert_eq!(action["action"], "recording.toggle");
    assert_eq!(action["control"], "note-1-60");
    // The app leaves: the unknown device closes with it.
    drop(app);
    assert!(eventually(|| open(&s).is_empty()));
}

fn installed_app(bundle: &str) -> nu9ve_mcp::agent::surface::suite_page::InstalledApp {
    nu9ve_mcp::agent::surface::suite_page::InstalledApp {
        bundle: PathBuf::from(bundle),
        color: None,
    }
}

/// §12: a suite page with an app to open, two actions of another app, apps and looks filled in.
fn suite_page() -> Value {
    json!({"schemaVersion":1,"suitePage":{"devices":[{"match":"Launchpad Pro","profile":"novation-launchpad-pro",
        "mappings":[
            {"control":"left-1","action":"suite.app.open","argument":{"app":"demo"}},
            {"control":"pad-8-8","action":"suite.app.action","argument":{"app":"recorder","action":"recording.toggle"},"color":"red"},
            {"control":"pad-8-7","action":"suite.app.action","argument":{"app":"recorder","action":"notes.capture","argument":"toggle"},"color":"orange"}],
        "fill":[{"with":"apps","controls":["left-2","left-3","left-4"]},
                {"with":"looks","from":["demo"],"controls":["pad-1-1","pad-1-2"]}]}]}})
}

fn recorder_catalog() -> Value {
    json!([{"id":"recording.toggle","title":"Grabar","kind":"trigger"},
           {"id":"notes.capture","title":"Nota","kind":"trigger","momentary":true}])
}

fn press(m: &FakeMidi, bytes: [u8; 3], t: u64) {
    m.play(bytes, t);
    m.play([bytes[0], bytes[1], 0], t + 1);
}

#[test]
fn with_every_app_closed_the_suite_page_shows_and_acts_by_the_agent() {
    let mut s = Setup::new();
    for app in ["demo", "recorder", "extra"] {
        s.install(app);
    }
    s.suite_json(suite_page());
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    let socket = s.start();

    // No app is connected, yet the page opens the device (§8, §12.1): the app to open white and dim
    // (left-1, CC 0x50), the installed apps that fill in alphabetical order (left-2 extra, left-3
    // recorder), the recording pad red and dim (pad-8-8, note 0x12), the note orange and dim (pad-8-7), the
    // favorite looks with their color, dim (pad-1-1 its exact orange by RGB, pad-1-2 blue) and Session dim.
    assert!(
        eventually(|| s.midi.is_open()),
        "MIDI opens for the suite page"
    );
    assert!(
        eventually(|| {
            let sent = s.midi.sent();
            [
                "B0 50 01", "B0 46 01", "B0 3C 01", "90 12 07", "90 11 0B", "90 52 2F", "B0 5F 01",
            ]
            .iter()
            .all(|m| sent.iter().any(|x| x == m))
                && sent
                    .iter()
                    .any(|x| x == "F0 00 20 29 02 10 0B 51 10 08 00 F7")
        }),
        "{:?}",
        s.midi.sent()
    );
    assert!(
        !s.midi
            .sent()
            .iter()
            .any(|m| m.starts_with("B0 32 ") && !m.ends_with(" 00")),
        "left-4 has no app left to fill it"
    );

    // An app to open, in front; a look, by the agent.
    press(&s.midi, [0xb0, 0x50, 127], 1_000);
    press(&s.midi, [0x90, 0x51, 127], 2_000);
    assert!(eventually(|| s.done().len() == 2), "{:?}", s.done());
    let done = s.done();
    assert!(
        matches!(&done[0], Do::Open { app, url: None, keys: None, hidden: false, bundle }
            if app == "demo" && bundle.ends_with("apps/demo.app")),
        "{done:?}"
    );
    assert_eq!(
        done[1],
        Do::Look {
            app: "demo".into(),
            look: "warm".into(),
            transition: None
        }
    );

    // The recorder is closed: the agent opens it hidden and keeps the action; the pad flashes, and a
    // second press while it waits does nothing.
    s.midi.take_sent();
    press(&s.midi, [0x90, 0x12, 127], 3_000);
    assert!(eventually(|| s.done().len() == 3));
    assert!(matches!(&s.done()[2], Do::Open { app, hidden: true, .. } if app == "recorder"));
    assert!(
        eventually(|| s
            .midi
            .sent()
            .iter()
            .any(|m| m.contains("12") && m != "90 12 07")),
        "the pad flashes while it waits: {:?}",
        s.midi.sent()
    );
    press(&s.midi, [0x90, 0x12, 127], 4_000);
    std::thread::sleep(Duration::from_millis(100));
    assert_eq!(s.done().len(), 3, "no on and off again");

    // It connects: the page is its own, and after the welcome it gets the action the suite page kept.
    let mut recorder = App::connect(&socket);
    recorder.hello("recorder", recorder_catalog(), json!([]));
    let action = recorder.next("action");
    assert_eq!(
        (
            &action["action"],
            &action["via"],
            &action["control"],
            &action["host_ns"]
        ),
        (
            &json!("recording.toggle"),
            &json!("suite"),
            &json!("pad-8-8"),
            &json!(3_000)
        )
    );
    assert!(action.get("value").is_none());
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "B0 50 00")),
        "the app's page: the suite page's lights go"
    );

    // Session: the suite page is the last stop. Pinned there, a press reaches the connected app at once,
    // as a press without value even for a momentary action, and the pad shows the app's state.
    s.midi.take_sent();
    press(&s.midi, [0xb0, 0x5f, 127], 5_000);
    let page = recorder.next("page");
    assert_eq!(page["page"], false);
    // The fill's first app is back, white and dim.
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "B0 46 01")),
        "{:?}",
        s.midi.sent()
    );
    press(&s.midi, [0x90, 0x11, 127], 6_000);
    let action = recorder.next("action");
    assert_eq!(
        (&action["action"], &action["argument"], &action["via"]),
        (&json!("notes.capture"), &json!("toggle"), &json!("suite"))
    );
    assert!(action.get("value").is_none());
    recorder
        .send(json!({"type":"states","states":[{"action":"recording.toggle","state":"active"}]}));
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "90 12 05")),
        "red and bright while it records"
    );
    // The app to open shows it runs: the recorder's fill pad (left-3) is bright.
    assert!(s.midi.sent().iter().any(|m| m == "B0 3C 03"));

    // Past the suite page the page follows the front again.
    press(&s.midi, [0xb0, 0x5f, 127], 7_000);
    assert_eq!(recorder.next("page")["page"], true);

    // The app leaves: the suite page comes back, and MIDI stays open for it.
    s.midi.take_sent();
    recorder.send(json!({"type":"bye"}));
    assert!(eventually(|| s.midi.sent().iter().any(|m| m == "B0 46 01")));
    assert!(s.midi.is_open());
    assert_eq!(s.midi.systems(), 1);

    // Without `suitePage`, nothing is left to show: everything off and MIDI closes, as before.
    s.suite_json(json!({"schemaVersion":1}));
    assert!(eventually(|| !s.midi.is_open()));
}

#[test]
fn a_kept_action_is_dropped_after_twenty_seconds_and_the_pad_stops_flashing() {
    use nu9ve_mcp::agent::surface::{Out, SuiteFile, Surface};
    let mut surface = Surface::new(nu9ve_midi::bundled_profiles());
    surface.set_now(0.0);
    let suite = SuiteFile::from_json(&suite_page().to_string()).unwrap();
    let _ = surface.set_maps(Default::default(), suite);
    assert!(surface.wants_midi());
    let _ = surface.set_suite_inputs(
        [(
            "recorder".to_owned(),
            installed_app("/Applications/Recorder.app"),
        )]
        .into(),
        Default::default(),
    );
    let opened = surface.port_connected(PORT);
    assert!(opened.contains(&Out::Open(PORT.into())));
    assert_eq!(surface.next_wake(), None, "nothing runs by time");

    let out = surface.midi(PORT, [0x90, 0x12, 127], 9);
    assert!(
        out.iter()
            .any(|o| matches!(o, Out::Suite(Do::Open { hidden: true, .. })))
    );
    assert_eq!(surface.next_wake(), Some(20.0));

    surface.set_now(20.0);
    let out = surface.frame();
    assert!(
        out.iter()
            .any(|o| matches!(o, Out::Log(l) if l.contains("recording.toggle"))),
        "{out:?}"
    );
    assert!(
        out.iter().any(
            |o| matches!(o, Out::Midi(_, m) if m.iter().any(|b| b.as_slice() == [0x90, 0x12, 0x07]))
        ),
        "red and dim again: {out:?}"
    );
    assert_eq!(surface.next_wake(), None);

    // A `suite.app.open` flashes only 3 s: an app without a map never connects.
    let suite = SuiteFile::from_json(
        &json!({"schemaVersion":1,"suitePage":{"devices":[{"match":"Launchpad Pro","mappings":[
            {"control":"left-1","action":"suite.app.open","argument":{"app":"recorder"}}]}]}})
        .to_string(),
    )
    .unwrap();
    let _ = surface.set_maps(Default::default(), suite);
    let out = surface.midi(PORT, [0xb0, 0x50, 127], 11);
    assert!(
        out.iter()
            .any(|o| matches!(o, Out::Suite(Do::Open { hidden: false, .. })))
    );
    assert_eq!(surface.next_wake(), Some(23.0));
    surface.set_now(23.0);
    let out = surface.frame();
    assert!(
        out.iter().any(
            |o| matches!(o, Out::Midi(_, m) if m.iter().any(|b| b.as_slice() == [0xb0, 0x50, 0x01]))
        ),
        "white and dim again: {out:?}"
    );
    assert!(
        !out.iter().any(|o| matches!(o, Out::Log(_))),
        "an open has nothing to drop"
    );

    // It connects later: nothing kept for it.
    let out = surface.hello(
        7,
        &json!({"type":"hello","contract":"nu9ve-surface/1","app":"recorder","pid":1,"process_start_us":1,
                "catalog":recorder_catalog()}),
    );
    assert!(
        !out.iter()
            .any(|o| matches!(o, Out::Send { message, .. } if message["type"] == "action"))
    );
}

#[test]
fn a_page_mapping_that_does_not_read_stays_dark_and_an_uninstalled_app_too() {
    use nu9ve_mcp::agent::surface::{Out, SuiteFile, Surface};
    let mut surface = Surface::new(nu9ve_midi::bundled_profiles());
    let suite = SuiteFile::from_json(
        &json!({"schemaVersion":1,"suitePage":{"devices":[{"match":"Launchpad Pro","mappings":[
            {"control":"left-1","action":"suite.app.open","argument":{"app":"gone"}},
            {"control":"left-2","action":"suite.app.open","argument":{"app":"demo","url":"https://example.com"}},
            {"control":"left-3","action":"recording.toggle"}]}]}})
        .to_string(),
    )
    .unwrap();
    let _ = surface.set_maps(Default::default(), suite);
    let _ = surface.set_suite_inputs(
        [("demo".to_owned(), installed_app("/Applications/Demo.app"))].into(),
        Default::default(),
    );
    let out = surface.port_connected(PORT);
    let lit: Vec<&Vec<u8>> = out
        .iter()
        .filter_map(|o| match o {
            Out::Midi(_, m) => Some(m),
            _ => None,
        })
        .flatten()
        .collect();
    // Without a profile in the page, the port's own gives the lights: only Session is lit.
    assert!(!lit.is_empty());
    for cc in [0x50u8, 0x46, 0x3c] {
        assert!(
            !lit.iter().any(|m| m.len() == 3 && m[1] == cc && m[2] != 0),
            "left control {cc:#x} stays dark: {lit:?}"
        );
    }
    for press in [0x50u8, 0x46, 0x3c] {
        assert!(
            surface
                .midi(PORT, [0xb0, press, 127], 1)
                .iter()
                .all(|o| matches!(o, Out::Log(_))),
            "a press there does nothing but leave its line in the log"
        );
    }
}

#[test]
fn a_hidden_app_lets_the_suite_page_back_and_still_gets_its_actions() {
    let mut s = Setup::new();
    for app in ["demo", "recorder", "extra"] {
        s.install(app);
    }
    s.suite_json(suite_page());
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    let socket = s.start();
    assert!(eventually(|| s.midi.is_open()));

    // The recorder connects: the page is its own and the suite page's lights go.
    let mut recorder = App::connect(&socket);
    let welcome = recorder.hello("recorder", recorder_catalog(), json!([]));
    assert!(
        welcome["features"]
            .as_array()
            .unwrap()
            .contains(&json!("hidden")),
        "{welcome}"
    );
    assert_eq!(recorder.next("page")["page"], true);
    assert!(eventually(|| s.midi.sent().iter().any(|m| m == "B0 50 00")));

    // It closes its last window (§7.1): it lets go of the page, and the suite page comes back.
    s.midi.take_sent();
    recorder.send(json!({"type":"hidden","hidden":true}));
    assert_eq!(recorder.next("page")["page"], false);
    assert!(
        eventually(|| s.midi.sent().iter().any(|m| m == "B0 50 01")),
        "{:?}",
        s.midi.sent()
    );

    // Still connected: the suite page's action reaches it at once, by `suite`.
    press(&s.midi, [0x90, 0x12, 127], 5_000);
    let action = recorder.next("action");
    assert_eq!(
        (&action["action"], &action["via"]),
        (&json!("recording.toggle"), &json!("suite"))
    );

    // In front again: the page is its own.
    recorder.send(json!({"type":"focus","active":true}));
    assert_eq!(recorder.next("page")["page"], true);
}

#[test]
fn an_app_that_starts_hidden_never_takes_the_page() {
    let mut s = Setup::new();
    s.install("recorder");
    s.suite_json(suite_page());
    s.map(
        "recorder",
        launchpad(json!([{"control":"pad-1-1","action":"recording.toggle"}])),
    );
    let socket = s.start();
    assert!(eventually(|| s.midi.is_open()));
    let mut recorder = App::connect(&socket);
    recorder.send(
        json!({"type":"hello","contract":"nu9ve-surface/1","app":"recorder","pid":std::process::id(),
        "process_start_us":1,"profile_id":null,"catalog":recorder_catalog(),"states":[],"hidden":true}),
    );
    recorder.next("welcome");
    press(&s.midi, [0x90, 0x12, 127], 1_000);
    let action = recorder.next("action");
    assert_eq!(action["via"], "suite", "the suite page kept the device");
}

#[test]
fn an_installed_app_color_is_read_for_the_suite_page() {
    let s = Setup::new();
    s.install("demo");
    s.install("extra");
    let path = s.root.join("installed/demo.json");
    let mut record: Value = serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
    record["color"] = json!("cyan");
    std::fs::write(&path, serde_json::to_vec(&record).unwrap()).unwrap();
    make_private(&path, 0o600);
    let apps = nu9ve_mcp::agent::surface::read_installed(Some(&s.root.join("installed")));
    assert_eq!(apps["demo"].color, Some(nu9ve_midi::Color::Cyan));
    assert_eq!(apps["extra"].color, None);
}
