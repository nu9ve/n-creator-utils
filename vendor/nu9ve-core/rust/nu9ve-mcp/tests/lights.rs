//! nu9ve-lights-v1 in the agent, with the fake protocol of QA (`NU9VE_QA_LIGHTS`): the suite engine
//! announces `lights_v1`, serves the inventory and its events, the library, and the same through
//! `nu9ve mcp` with each tool's level.
#![cfg(any(target_os = "macos", target_os = "linux"))]

use nu9ve_ipc::Record;
use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::mpsc::{Receiver, channel};
use std::time::{Duration, Instant};

pub struct Qa {
    pub root: PathBuf,
    pub world: PathBuf,
    serve: Option<Child>,
}

impl Qa {
    pub fn engines(&self) -> PathBuf {
        self.root.join("engines")
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut c = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
        c.args(args)
            .env("NU9VE_AGENT_DIR", self.root.join("agent"))
            .env("NU9VE_DEVICE_FILE", self.root.join("device.json"))
            .env("NU9VE_ENGINES_DIR", self.engines())
            .env("NU9VE_VOLUMES_DIR", self.root.join("volumes"))
            .env("NU9VE_QA_LIGHTS", &self.world);
        c
    }

    pub fn start(root: &Path, world: &Value) -> Qa {
        std::fs::create_dir_all(root.join("volumes")).unwrap();
        let path = root.join("lights-world.json");
        std::fs::write(&path, world.to_string()).unwrap();
        let mut qa = Qa {
            root: root.to_path_buf(),
            world: path,
            serve: None,
        };
        assert!(
            qa.command(&["agent", "init"])
                .output()
                .unwrap()
                .status
                .success()
        );
        qa.serve = Some(
            qa.command(&["agent", "serve"])
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
                .unwrap(),
        );
        assert!(eventually(10, || qa
            .record()
            .is_some_and(|r| r.has_capability("lights_v1"))));
        qa
    }

    pub fn record(&self) -> Option<Record> {
        match nu9ve_ipc::read_entry(&self.engines(), "suite").ok()?? {
            nu9ve_ipc::Entry {
                state: nu9ve_ipc::State::Live(r),
                ..
            } => Some(r),
            _ => None,
        }
    }

    pub fn call(&self, method: &str, params: Value) -> Result<Value, nu9ve_json::Error> {
        nu9ve_ipc::request(
            &self.record().unwrap(),
            method,
            Some(params),
            None,
            Duration::from_secs(25),
        )
    }

    pub fn ok(&self, method: &str, params: Value) -> Value {
        self.call(method, params)
            .unwrap_or_else(|e| panic!("{method}: {} {}", e.code, e.message))
    }

    /// A change by hand, as the brand's app would make it.
    pub fn by_hand(&self, fixture: &str, state: Value) {
        let mut hand = self.world.as_os_str().to_owned();
        hand.push(".hand.ndjson");
        let mut f = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(PathBuf::from(hand))
            .unwrap();
        writeln!(f, "{}", json!({"fixture": fixture, "state": state})).unwrap();
    }

    /// What the fake protocol received: one JSON per command.
    pub fn sent(&self) -> Vec<Value> {
        let mut sent = self.world.as_os_str().to_owned();
        sent.push(".sent.ndjson");
        std::fs::read_to_string(PathBuf::from(sent))
            .unwrap_or_default()
            .lines()
            .filter_map(|l| serde_json::from_str(l).ok())
            .collect()
    }

    pub fn mcp(&self, actions: bool) -> Mcp {
        Mcp::start(&self.engines(), actions)
    }
}

impl Drop for Qa {
    fn drop(&mut self) {
        if let Some(mut c) = self.serve.take() {
            let _ = self.call("engine_shutdown", json!({}));
            let deadline = Instant::now() + Duration::from_secs(5);
            while Instant::now() < deadline {
                if c.try_wait().ok().flatten().is_some() {
                    return;
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            let _ = c.kill();
            let _ = c.wait();
        }
    }
}

pub fn eventually(secs: u64, mut check: impl FnMut() -> bool) -> bool {
    let deadline = Instant::now() + Duration::from_secs(secs);
    while Instant::now() < deadline {
        if check() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    false
}

pub struct Mcp {
    child: Child,
    stdin: ChildStdin,
    lines: Receiver<Value>,
    next: u64,
}

impl Mcp {
    fn start(engines: &Path, actions: bool) -> Self {
        let mut command = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
        command.arg("mcp");
        if actions {
            command.arg("--allow-actions");
        }
        let mut child = command
            .env("NU9VE_ENGINES_DIR", engines)
            .env("NU9VE_QA_MCP_CONFIRM", "yes")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let stdin = child.stdin.take().unwrap();
        let stdout = child.stdout.take().unwrap();
        let (send, lines) = channel();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines() {
                let Ok(line) = line else { return };
                if send.send(serde_json::from_str(&line).unwrap()).is_err() {
                    return;
                }
            }
        });
        let mut m = Mcp {
            child,
            stdin,
            lines,
            next: 1,
        };
        m.rpc(
            "initialize",
            json!({"protocolVersion": "2025-06-18", "clientInfo": {"name": "Prueba"}}),
        );
        m
    }

    fn rpc(&mut self, method: &str, params: Value) -> Value {
        let id = self.next;
        self.next += 1;
        writeln!(
            self.stdin,
            "{}",
            json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params})
        )
        .unwrap();
        loop {
            let message = self
                .lines
                .recv_timeout(Duration::from_secs(20))
                .expect("reply");
            if message.get("id") == Some(&json!(id)) {
                return message;
            }
        }
    }

    pub fn names(&mut self) -> Vec<String> {
        self.rpc("tools/list", json!({}))["result"]["tools"]
            .as_array()
            .unwrap()
            .iter()
            .map(|t| t["name"].as_str().unwrap().to_owned())
            .collect()
    }

    pub fn call(&mut self, name: &str, arguments: Value) -> Result<Value, String> {
        let reply = self.rpc("tools/call", json!({"name": name, "arguments": arguments}));
        let result = &reply["result"];
        if result["isError"] == true {
            Err(result["content"][0]["text"]
                .as_str()
                .unwrap_or_default()
                .to_owned())
        } else {
            Ok(result["structuredContent"].clone())
        }
    }
}

impl Drop for Mcp {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

pub fn world() -> Value {
    json!({
        "name": "hue", "latency_ms": 5,
        "bridges": [{"id": "hue:bridge:001788fffe123456", "model": "BSB002", "name": "Puente", "state": "paired"}],
        "fixtures": [
            {"id": "hue:techo", "name": "Techo", "model": "LCA001", "bridge": "hue:bridge:001788fffe123456",
             "capabilities": ["on", "brightness", "color", "temperature"], "room": "hue:room:sala",
             "state": {"on": false, "brightness": 50, "mirek": 366}},
            {"id": "hue:lampara", "name": "Lámpara", "model": "LWA001", "bridge": "hue:bridge:001788fffe123456",
             "capabilities": ["on", "brightness"], "room": "hue:room:sala", "state": {"on": true, "brightness": 20}}],
        "groups": [{"id": "hue:room:sala", "name": "Sala", "members": ["hue:techo", "hue:lampara"], "native": true}],
        "scenes": [{"id": "hue:scene:leer", "name": "Leer", "group": "hue:room:sala",
                    "states": {"hue:techo": {"on": true, "brightness": 90, "mirek": 233}}}]
    })
}

fn examples() -> Value {
    let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/lights-examples-v1.json");
    serde_json::from_slice(&std::fs::read(path).unwrap()).unwrap()
}

#[test]
fn the_agent_serves_lights_to_read() {
    let tmp = tempfile::tempdir().unwrap();
    let qa = Qa::start(tmp.path(), &world());

    let all = qa.ok("lights", json!({}));
    assert_eq!(all["contract"], "nu9ve-lights/1");
    assert!(eventually(5, || qa.ok("lights", json!({}))["fixtures"]
        .as_array()
        .unwrap()
        .len()
        == 2));
    let all = qa.ok("lights", json!({}));
    let techo = &all["fixtures"][0];
    assert_eq!(
        (techo["id"].as_str(), techo["name"].as_str()),
        (Some("hue:techo"), Some("Techo"))
    );
    assert_eq!(
        techo["state"],
        json!({"on": false, "brightness": 50, "mirek": 366})
    );
    assert_eq!(techo["preview"], Value::Null, "off");
    assert_eq!(all["bridges"][0]["state"], "paired");
    assert_eq!(
        all["groups"][0]["members"],
        json!(["hue:techo", "hue:lampara"])
    );
    assert_eq!(all["scenes"][0]["id"], "hue:scene:leer");
    assert_eq!(all["protocols"], json!([{"name": "hue", "state": "ok"}]));
    let text = all.to_string();
    assert!(
        !text.contains("127.0.0.1") && !text.contains("key"),
        "no addresses or keys: {text}"
    );

    // Someone turns the lamp off in the brand's app: the event comes, and `lights` shows it.
    let revision = all["revision"].as_u64().unwrap();
    let waiting = {
        let record = qa.record().unwrap();
        std::thread::spawn(move || {
            nu9ve_ipc::request(
                &record,
                "lights_events",
                Some(json!({"after": revision, "wait_ms": 5000})),
                None,
                Duration::from_secs(10),
            )
        })
    };
    std::thread::sleep(Duration::from_millis(200));
    // While one connection waits, the others are served.
    assert_eq!(qa.ok("lights", json!({}))["revision"], revision);
    qa.by_hand("hue:lampara", json!({"on": false}));
    let events = waiting.join().unwrap().unwrap();
    assert_eq!(events["reset"], false);
    assert_eq!(events["events"][0]["type"], "state");
    assert_eq!(events["events"][0]["fixture"], "hue:lampara");
    assert_eq!(events["events"][0]["state"], json!({"on": false}));
    assert_eq!(
        qa.ok("lights", json!({}))["fixtures"][1]["state"]["on"],
        false
    );
    // Nothing new: an empty answer when the wait ends; an `after` from another agent: reset.
    let now = qa.ok("lights", json!({}))["revision"].as_u64().unwrap();
    let quiet = qa.ok("lights_events", json!({"after": now, "wait_ms": 100}));
    assert_eq!(quiet["events"], json!([]));
    assert_eq!(
        qa.ok("lights_events", json!({"after": now + 50}))["reset"],
        true
    );
    assert_eq!(
        qa.call("lights_events", json!({"wait_ms": 60000}))
            .unwrap_err()
            .code,
        "invalid_params"
    );

    // The library: the examples' suite layer, read by its layers.
    let lib = tmp.path().join("lights");
    std::fs::create_dir_all(lib.join("estudio")).unwrap();
    let ex = examples();
    let layer = |name: &str| {
        ex["files"]
            .as_array()
            .unwrap()
            .iter()
            .find(|f| f["name"] == name)
            .unwrap()["text"]
            .as_str()
            .unwrap()
            .to_owned()
    };
    std::fs::write(lib.join("suite.json"), layer("the suite layer")).unwrap();
    std::fs::write(lib.join("demo.json"), layer("an app layer")).unwrap();
    std::fs::write(lib.join("estudio/demo.json"), layer("a profile layer")).unwrap();
    let view = qa.ok(
        "lights_looks",
        json!({"app": "demo", "profile_id": "estudio"}),
    );
    assert_eq!(view["favorites"], ex["layers"][2]["view"]["favorites"]);
    assert_eq!(view["suite"], ex["layers"][2]["view"]["suite"]);
    let lib_doc = qa.ok("lights_library", json!({"layer": "suite"}));
    assert_eq!(lib_doc["problem"], Value::Null);
    assert_eq!(lib_doc["document"]["layer"], "suite");
    // The suite's own groups mix brands, and show with the others.
    assert!(
        qa.ok("lights", json!({}))["groups"]
            .as_array()
            .unwrap()
            .iter()
            .any(|g| g["id"] == "suite:group:desk")
    );
    std::fs::write(lib.join("demo.json"), "{").unwrap();
    assert_eq!(
        qa.ok("lights_library", json!({"layer": "app", "app": "demo"}))["problem"],
        "not_json"
    );
    assert_eq!(
        qa.call("lights_library", json!({"layer": "app"}))
            .unwrap_err()
            .code,
        "invalid_params"
    );
    assert_eq!(
        qa.call(
            "lights_pair",
            json!({"bridge": "hue:bridge:001788fffe000000"})
        )
        .unwrap_err()
        .code,
        "not_found"
    );

    // Through nu9ve mcp: the read tools by default; acting needs --allow-actions.
    let mut mcp = qa.mcp(false);
    let names = mcp.names();
    for tool in ["suite_lights", "suite_lights_looks", "suite_lights_library"] {
        assert!(names.iter().any(|n| n == tool), "{tool} in {names:?}");
    }
    assert!(
        !names
            .iter()
            .any(|n| n == "suite_lights_events" || n == "suite_lights_pair")
    );
    let through = mcp.call("suite_lights", json!({})).unwrap();
    assert_eq!(through["fixtures"].as_array().unwrap().len(), 2);
    let mut acting = qa.mcp(true);
    assert!(acting.names().iter().any(|n| n == "suite_lights_pair"));
    // A direct mcp_call without the act grant is refused.
    let refused = qa.call(
        "mcp_call",
        json!({"tool": "lights_pair", "arguments": {"bridge": "hue:bridge:001788fffe123456"}}),
    );
    assert_eq!(refused.unwrap_err().code, "permission_denied");

    let info = qa.ok("engine_info", json!({}));
    assert!(
        info["capabilities"]
            .as_array()
            .unwrap()
            .iter()
            .any(|c| c == "lights_v1")
    );
    assert!(
        info["native"]
            .as_array()
            .unwrap()
            .iter()
            .any(|c| c == "lights_events")
    );
}

#[test]
fn without_the_fake_protocol_qa_serves_no_lights() {
    let tmp = tempfile::tempdir().unwrap();
    std::fs::create_dir_all(tmp.path().join("volumes")).unwrap();
    let env = |c: &mut Command| {
        c.env("NU9VE_AGENT_DIR", tmp.path().join("agent"))
            .env("NU9VE_DEVICE_FILE", tmp.path().join("device.json"))
            .env("NU9VE_ENGINES_DIR", tmp.path().join("engines"))
            .env("NU9VE_VOLUMES_DIR", tmp.path().join("volumes"))
            .env_remove("NU9VE_QA_LIGHTS");
    };
    let mut init = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
    env(init.args(["agent", "init"]));
    assert!(init.output().unwrap().status.success());
    let mut serve = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
    env(serve
        .args(["agent", "serve"])
        .stdout(Stdio::null())
        .stderr(Stdio::null()));
    let mut child = serve.spawn().unwrap();
    let record = || match nu9ve_ipc::read_entry(&tmp.path().join("engines"), "suite")
        .ok()
        .flatten()
    {
        Some(nu9ve_ipc::Entry {
            state: nu9ve_ipc::State::Live(r),
            ..
        }) => Some(r),
        _ => None,
    };
    assert!(eventually(10, || record().is_some()));
    let r = record().unwrap();
    assert!(!r.has_capability("lights_v1"));
    let e = nu9ve_ipc::request(&r, "lights", None, None, Duration::from_secs(5)).unwrap_err();
    assert_ne!(e.code, "ok");
    let _ = nu9ve_ipc::request(&r, "engine_shutdown", None, None, Duration::from_secs(5));
    let _ = child.wait();
}

fn last_sent_to(qa: &Qa, target: &str) -> Option<Value> {
    qa.sent().into_iter().rev().find(|s| s["target"] == target)
}

#[test]
fn the_agent_writes_states_looks_holds_and_scenes() {
    let tmp = tempfile::tempdir().unwrap();
    let qa = Qa::start(tmp.path(), &world());
    assert!(eventually(5, || qa.ok("lights", json!({}))["fixtures"]
        .as_array()
        .unwrap()
        .len()
        == 2));
    let fixture = |id: &str| {
        qa.ok("lights", json!({}))["fixtures"]
            .as_array()
            .unwrap()
            .iter()
            .find(|f| f["id"] == id)
            .unwrap()
            .clone()
    };

    // The whole room in one command to the bridge's group, slowly.
    let r = qa.ok("lights_set", json!({"target": "hue:room:sala", "state": {"on": true, "brightness": 70}, "transition": "slow"}));
    assert_eq!(r["queued"], json!(["hue:room:sala"]));
    assert_eq!(r["transition_ms"], 3000);
    assert!(eventually(5, || last_sent_to(&qa, "hue:room:sala").is_some()));
    assert_eq!(
        last_sent_to(&qa, "hue:room:sala").unwrap()["state"],
        json!({"on": true, "brightness": 70})
    );
    // What is on its way shows at once as expected (a pad's LED does not wait for the bridge); the
    // state is what the bridge read back.
    assert!(eventually(5, || fixture("hue:techo")["state"]
        == json!({"on": true, "brightness": 70, "mirek": 366})));
    assert!(eventually(5, || fixture("hue:techo")["expected"].is_null()));
    // The same again sends nothing.
    assert_eq!(
        qa.ok(
            "lights_set",
            json!({"target": "hue:room:sala", "state": {"on": true, "brightness": 70}})
        )["queued"],
        json!([])
    );
    // A lamp without color keeps only what it can; a color it cannot show is unsupported.
    let r = qa.ok(
        "lights_set",
        json!({"target": "hue:lampara", "state": {"xy": [0.6, 0.3]}}),
    );
    assert_eq!(
        r["skipped"],
        json!([{"target": "hue:lampara", "reason": "unsupported"}])
    );
    assert_eq!(
        qa.call(
            "lights_set",
            json!({"target": "hue:nada", "state": {"on": true}})
        )
        .unwrap_err()
        .code,
        "not_found"
    );
    assert_eq!(
        qa.call(
            "lights_set",
            json!({"target": "hue:techo", "state": {"xy": [0.3, 0.3], "mirek": 300}})
        )
        .unwrap_err()
        .code,
        "invalid_params"
    );
    assert_eq!(
        qa.call(
            "lights_set",
            json!({"target": "hue:techo", "state": {"on": true}, "transition": "nope"})
        )
        .unwrap_err()
        .code,
        "not_found"
    );
    assert_eq!(
        qa.ok(
            "lights_set",
            json!({"target": "hue:techo", "state": {"brightness": 60}, "transition": 1234})
        )["transition_ms"],
        1234
    );
    assert!(eventually(5, || last_sent_to(&qa, "hue:techo")
        .is_some_and(|s| s["transition_ms"] == 1234)));

    // The library, written by the agent: a suite layer and an app's.
    let suite = json!({"contract": "nu9ve-lights/1", "layer": "suite",
        "looks": [{"id": "recording", "title": "Grabación", "color": "#ff2020", "transition": "fast",
                   "states": [{"target": "hue:techo", "state": {"on": true, "brightness": 100, "mirek": 233}}]},
                  {"id": "reading", "title": "Lectura", "scene": "hue:scene:leer"}],
        "transitions": [{"id": "dawn", "title": "Amanecer", "ms": 60000}],
        "groups": [{"id": "suite:group:todo", "title": "Todo", "members": ["hue:techo", "hue:lampara"]}]});
    let w = qa.ok(
        "lights_library_write",
        json!({"layer": "suite", "document": suite}),
    );
    assert_eq!(w["written"], true);
    assert_eq!(
        std::fs::read(tmp.path().join("lights/suite.json"))
            .map(|b| serde_json::from_slice::<Value>(&b).unwrap())
            .unwrap(),
        suite
    );
    let app = json!({"contract": "nu9ve-lights/1", "layer": "app", "app": "demo",
        "looks": [{"id": "dim", "title": "Tenue", "states": [{"target": "suite:group:todo", "state": {"on": true, "brightness": 10}}]}],
        "selection": {"favorites": ["recording", "dim"]}});
    qa.ok(
        "lights_library_write",
        json!({"layer": "app", "app": "demo", "document": app}),
    );
    let bad = json!({"contract": "nu9ve-lights/1", "layer": "suite", "looks": [{"id": "x", "title": "X", "scene": "hue:techo"}]});
    let e = qa
        .call(
            "lights_library_write",
            json!({"layer": "suite", "document": bad}),
        )
        .unwrap_err();
    assert_eq!(e.code, "invalid_params");
    assert!(e.message.contains("bad_scene"), "{}", e.message);
    assert_eq!(
        qa.ok("lights_looks", json!({"app": "demo"}))["favorites"],
        json!(["recording", "dim"])
    );

    // A temporary look, and back: everything as it was, slowly.
    let before = fixture("hue:techo")["state"].clone();
    let r = qa.ok(
        "lights_look_set",
        json!({"app": "demo", "look": "recording", "hold": "rec"}),
    );
    assert_eq!(
        (r["look"].as_str(), r["transition_ms"].as_u64()),
        (Some("recording"), Some(300))
    );
    assert_eq!(r["queued"], json!(["hue:techo"]));
    assert_eq!(
        qa.ok("lights", json!({}))["holds"],
        json!({"rec": ["hue:techo"]})
    );
    assert!(eventually(5, || last_sent_to(&qa, "hue:techo")
        .is_some_and(|s| s["state"]["mirek"] == 233)));
    let r = qa.ok("lights_look_release", json!({"hold": "rec"}));
    assert_eq!(
        (r["restored"].clone(), r["kept"].clone()),
        (json!(["hue:techo"]), json!([]))
    );
    assert_eq!(r["transition_ms"], 3000);
    assert!(eventually(5, || fixture("hue:techo")["state"] == before));
    assert!(eventually(5, || last_sent_to(&qa, "hue:techo")
        .is_some_and(|s| s["state"]
            == json!({"brightness": 60, "mirek": 366})
            && s["transition_ms"] == 3000)));
    assert_eq!(qa.ok("lights", json!({}))["holds"], json!({}));
    assert_eq!(
        qa.call("lights_look_release", json!({"hold": "rec"}))
            .unwrap_err()
            .code,
        "not_found"
    );

    // While held, the person dims it by hand: on release the person wins.
    qa.ok(
        "lights_look_set",
        json!({"app": "demo", "look": "recording", "hold": "rec", "transition": "cut"}),
    );
    assert!(eventually(5, || last_sent_to(&qa, "hue:techo")
        .is_some_and(|s| s["transition_ms"] == 0)));
    let sent_before = qa.sent().len();
    qa.by_hand("hue:techo", json!({"brightness": 15}));
    assert!(eventually(
        5,
        || fixture("hue:techo")["state"]["brightness"] == 15
    ));
    let r = qa.ok("lights_look_release", json!({"hold": "rec"}));
    assert_eq!(
        (r["restored"].clone(), r["kept"].clone()),
        (json!([]), json!(["hue:techo"]))
    );
    std::thread::sleep(Duration::from_millis(300));
    assert_eq!(qa.sent().len(), sent_before, "nothing sent back");

    // A suite group that mixes, and the app's own look over it.
    let r = qa.ok("lights_look_set", json!({"app": "demo", "look": "dim"}));
    assert_eq!(r["queued"], json!(["hue:techo", "hue:lampara"]));
    assert!(eventually(
        5,
        || fixture("hue:lampara")["state"]["brightness"] == 10
    ));

    // A scene of the bridge, by its look and by its id.
    let r = qa.ok(
        "lights_look_set",
        json!({"app": "demo", "look": "reading", "transition": "dawn"}),
    );
    assert_eq!(
        (r["scene"].as_str(), r["transition_ms"].as_u64()),
        (Some("hue:scene:leer"), Some(60000))
    );
    assert!(eventually(5, || last_sent_to(&qa, "scene:hue:scene:leer").is_some()));
    assert!(eventually(
        5,
        || fixture("hue:techo")["state"]["brightness"] == 90
    ));
    qa.ok(
        "lights_look_set",
        json!({"scene": "hue:scene:leer", "hold": "lectura"}),
    );
    assert_eq!(
        qa.ok("lights", json!({}))["holds"]["lectura"],
        json!(["hue:lampara", "hue:techo"])
    );
    qa.ok("lights_look_release", json!({"hold": "lectura"}));
    assert_eq!(
        qa.call("lights_look_set", json!({"scene": "hue:scene:nada"}))
            .unwrap_err()
            .code,
        "not_found"
    );
    assert_eq!(
        qa.call("lights_look_set", json!({"app": "demo", "look": "nada"}))
            .unwrap_err()
            .code,
        "not_found"
    );

    // Events: what an app hears, in order.
    let events = qa.ok("lights_events", json!({"after": 0}));
    let kinds: Vec<&str> = events["events"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|e| e["type"].as_str())
        .collect();
    for kind in ["inventory", "state", "look", "released", "library"] {
        assert!(kinds.contains(&kind), "{kind} in {kinds:?}");
    }

    // Through nu9ve mcp: acting asks each time; writing the library asks for the edit grant and is logged.
    let mut mcp = qa.mcp(true);
    let names = mcp.names();
    for tool in [
        "suite_lights_look_set",
        "suite_lights_look_release",
        "suite_lights_set",
        "suite_lights_library_write",
    ] {
        assert!(names.iter().any(|n| n == tool), "{tool} in {names:?}");
    }
    let r = mcp
        .call(
            "suite_lights_set",
            json!({"target": "hue:techo", "state": {"on": false}}),
        )
        .unwrap();
    assert_eq!(r["queued"], json!(["hue:techo"]));
    mcp.call(
        "suite_lights_library_write",
        json!({"layer": "suite", "document": suite}),
    )
    .unwrap();
    let log = std::fs::read_to_string(tmp.path().join("agent/changes.ndjson")).unwrap();
    assert!(
        log.contains("lights_set") && log.contains("lights_library_write"),
        "{log}"
    );
    let mut reading = qa.mcp(false);
    assert!(!reading.names().iter().any(|n| n == "suite_lights_set"));
}

/// A Kasa that needs KLAP, beside a plug the agent writes slowly (the fake protocol's latency).
fn kasa_world() -> Value {
    json!({
        "name": "kasa", "latency_ms": 600,
        "fixtures": [
            {"id": "kasa:8006A1B2C3D4E5F60718293A4B5C6D7E8F90123400", "name": "izq", "model": "KP303(US)",
             "capabilities": ["switch"], "state": {"on": true}},
            {"id": "kasa:a1b2c3d4e5f60718293a4b5c6d7e8f90", "name": "Nuevo", "model": "KP125M(US)",
             "capabilities": ["switch"], "reachable": false, "state": {},
             "read_only": {"code": "needs_klap", "message": "Este Kasa usa KLAP: el agente todavía no sabe escribirlo."}}]
    })
}

#[test]
fn what_the_agent_cannot_write_is_skipped_and_nothing_unconfirmed_is_published() {
    let tmp = tempfile::tempdir().unwrap();
    let qa = Qa::start(tmp.path(), &kasa_world());
    let fixture = |id: &str| {
        qa.ok("lights", json!({}))["fixtures"]
            .as_array()
            .unwrap()
            .iter()
            .find(|f| f["id"] == id)
            .cloned()
            .unwrap_or(Value::Null)
    };
    let klap = "kasa:a1b2c3d4e5f60718293a4b5c6d7e8f90";
    let izq = "kasa:8006A1B2C3D4E5F60718293A4B5C6D7E8F90123400";
    assert!(eventually(5, || !fixture(klap).is_null()));
    assert_eq!(fixture(klap)["writable"], false);
    assert_eq!(fixture(klap)["read_only"]["code"], "needs_klap");
    assert_eq!(fixture(izq)["writable"], true);

    // Skipped with its reason; nothing queued, expected or sent; its state stays as read.
    let r = qa.ok("lights_set", json!({"target": klap, "state": {"on": true}}));
    assert_eq!(r["queued"], json!([]));
    assert_eq!(
        r["skipped"],
        json!([{"target": klap, "reason": "unsupported", "code": "needs_klap",
                "message": "Este Kasa usa KLAP: el agente todavía no sabe escribirlo."}])
    );
    let f = fixture(klap);
    assert_eq!(
        (f["state"].clone(), f["expected"].clone()),
        (json!({}), Value::Null)
    );
    std::thread::sleep(Duration::from_millis(200));
    assert!(last_sent_to(&qa, klap).is_none());

    // A suite group with both: the plug goes, the KLAP one is skipped.
    let suite = json!({"contract": "nu9ve-lights/1", "layer": "suite",
        "groups": [{"id": "suite:group:kasas", "title": "Kasas", "members": [izq, klap]}]});
    qa.ok(
        "lights_library_write",
        json!({"layer": "suite", "document": suite}),
    );
    let r = qa.ok(
        "lights_set",
        json!({"target": "suite:group:kasas", "state": {"on": false}}),
    );
    assert_eq!(r["queued"], json!([izq]));
    assert_eq!(r["skipped"][0]["target"], klap);

    // While the plug has not answered, its state is still the one read: only `expected` says off.
    let f = fixture(izq);
    assert_eq!(f["state"], json!({"on": true}));
    assert_eq!(f["expected"], json!({"on": false}));
    // Read back after the write, the state is what the device says, and nothing is expected any more.
    assert!(eventually(5, || fixture(izq)["state"] == json!({"on": false})));
    assert!(eventually(5, || fixture(izq)["expected"].is_null()));
    assert_eq!(
        last_sent_to(&qa, izq).unwrap()["state"],
        json!({"on": false})
    );
}

#[test]
fn a_qa_agent_whose_folder_is_gone_stops() {
    let tmp = tempfile::tempdir().unwrap();
    let mut qa = Qa::start(tmp.path(), &world());
    std::fs::remove_dir_all(qa.root.join("agent")).unwrap();
    let mut child = qa.serve.take().unwrap();
    let stopped = eventually(10, || child.try_wait().ok().flatten().is_some());
    if !stopped {
        let _ = child.kill();
    }
    let _ = child.wait();
    assert!(stopped, "the orphan agent kept running");
}
