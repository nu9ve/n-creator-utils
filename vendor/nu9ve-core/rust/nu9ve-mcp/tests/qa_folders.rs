//! nu9ve-registry-v1 §1: with `NU9VE_AGENT_DIR` and no `NU9VE_ENGINES_DIR`, no command reads or writes the
//! person's folders. The person is a temporary home with a live agent and a live app in its registry; the
//! real one is never used.
// The default folder of the other systems is not under one of these, so a test there could reach the real one.
#![cfg(any(target_os = "macos", windows))]

mod common;

use common::{Exports, fake_engine, ready};
use nu9ve_ipc::Registration;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

/// The suite's folder of the person, in their home.
const SUITE: &str = if cfg!(windows) {
    "nu9ve"
} else {
    "Library/Application Support/nu9ve"
};
/// What says where that home is.
const HOME: &str = if cfg!(windows) {
    "LOCALAPPDATA"
} else {
    "HOME"
};
const APP: &str = "una-app";
/// A small public dataset of the export examples, whose app is `APP`.
const DATASET: &str = "baches-2026-11";

/// Every path under a folder with its bytes and its times, which a rewrite of the same bytes changes too.
type Snapshot = BTreeMap<PathBuf, (Vec<u8>, std::time::SystemTime)>;

fn snapshot(root: &Path, into: &mut Snapshot) {
    let meta = std::fs::symlink_metadata(root).unwrap();
    let bytes = if meta.is_file() {
        std::fs::read(root).unwrap()
    } else {
        Vec::new()
    };
    into.insert(root.to_owned(), (bytes, meta.modified().unwrap()));
    if meta.is_dir() {
        for entry in std::fs::read_dir(root).unwrap() {
            snapshot(&entry.unwrap().path(), into);
        }
    }
}

/// The person's HOME and a QA agent on the same machine.
struct World {
    tmp: tempfile::TempDir,
    home: PathBuf,
    exports: Exports,
    before: Snapshot,
    _live: [Registration; 2],
}

impl World {
    fn new() -> Self {
        let tmp = tempfile::tempdir().unwrap();
        let home = tmp.path().join("home");
        let suite = home.join(SUITE);
        let (engines, sockets) = (suite.join("engines"), tmp.path().join("sockets"));
        for folder in ["engines", "installed"] {
            std::fs::create_dir_all(suite.join(folder)).unwrap();
        }
        std::fs::write(suite.join("installed/una-app.json"), "{}").unwrap();
        nu9ve_device::load_or_create(
            &suite.join("device.json"),
            nu9ve_device::platform_id().as_deref(),
        )
        .unwrap();

        let table = tmp.path().join("tabla.csv");
        std::fs::write(&table, b"a,b\n1,2\n").unwrap();
        let exports = Exports::default();
        exports.set(DATASET, ready(DATASET, &table, "text/csv"));
        let examples =
            Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/export-examples-v1.json");
        let examples: Value = serde_json::from_slice(&std::fs::read(examples).unwrap()).unwrap();
        let catalog: Value = serde_json::from_str(examples["catalog"].as_str().unwrap()).unwrap();
        assert_eq!(catalog["app"], APP);
        let live = [
            fake_engine(&engines, &sockets, "suite", catalog.clone(), None),
            fake_engine(&engines, &sockets, APP, catalog, Some(exports.clone())),
        ];
        let mut before = Snapshot::new();
        snapshot(&home, &mut before);
        World {
            tmp,
            home,
            exports,
            before,
            _live: live,
        }
    }

    fn engines(&self) -> PathBuf {
        self.home.join(SUITE).join("engines")
    }

    /// `nu9ve` in QA, with this HOME and without `NU9VE_ENGINES_DIR` nor `NU9VE_INSTALLED_DIR`.
    fn command(&self, machine: &str, args: &[&str]) -> Command {
        let root = self.tmp.path().join(machine);
        std::fs::create_dir_all(root.join("volumes")).unwrap();
        let mut command = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
        command
            .args(args)
            .env(HOME, &self.home)
            .env("NU9VE_AGENT_DIR", root.join("agent"))
            .env("NU9VE_DEVICE_FILE", root.join("device.json"))
            .env("NU9VE_VOLUMES_DIR", root.join("volumes"))
            .env_remove("NU9VE_ENGINES_DIR")
            .env_remove("NU9VE_INSTALLED_DIR");
        command
    }

    fn done(command: &mut Command) -> Value {
        let out = command.output().unwrap();
        assert!(
            out.status.success(),
            "{command:?}: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        serde_json::from_slice(&out.stdout).unwrap()
    }

    fn agent(&self, args: &[&str]) -> Value {
        self.agent_of("qa", args)
    }

    fn agent_of(&self, machine: &str, args: &[&str]) -> Value {
        let mut all = vec!["agent"];
        all.extend_from_slice(args);
        Self::done(&mut self.command(machine, &all))
    }

    /// The same command with the person's folder given by hand: what the test would see without the rule.
    fn agent_told(&self, args: &[&str]) -> Value {
        let mut all = vec!["agent"];
        all.extend_from_slice(args);
        Self::done(
            self.command("qa", &all)
                .env("NU9VE_ENGINES_DIR", self.engines()),
        )
    }

    fn ready_with_exchange(&self, machine: &str) -> Value {
        let id = self.agent_of(machine, &["init"]);
        let exchange = self.tmp.path().join("exchange");
        self.agent_of(machine, &["exchange", exchange.to_str().unwrap()]);
        id
    }

    fn serve(&self) -> Child {
        let child = self
            .command("qa", &["agent", "serve"])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let deadline = Instant::now() + Duration::from_secs(10);
        while self.agent(&["status"])["serving_pid"] != child.id() {
            assert!(Instant::now() < deadline, "the agent does not serve");
            std::thread::sleep(Duration::from_millis(50));
        }
        child
    }

    fn untouched(&self) {
        let mut after = Snapshot::new();
        snapshot(&self.home, &mut after);
        let differ: Vec<_> = self
            .before
            .iter()
            .filter(|(p, v)| after.get(*p) != Some(v))
            .map(|(p, _)| p)
            .chain(after.keys().filter(|p| !self.before.contains_key(*p)))
            .collect();
        assert!(differ.is_empty(), "the person's folders: {differ:?}");
        assert!(self.exports.asked().is_empty(), "their app was asked");
    }
}

/// Windows asks an agent to stop through the registry, and this one has none: the test ends it.
fn end_unregistered(child: &mut Child) {
    if cfg!(windows) {
        child.kill().unwrap();
        child.wait().unwrap();
    }
}

fn ended(mut child: Child) -> bool {
    let deadline = Instant::now() + Duration::from_secs(10);
    while Instant::now() < deadline {
        if child.try_wait().unwrap().is_some() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    let _ = child.kill();
    let _ = child.wait();
    false
}

#[test]
fn state() {
    let w = World::new();
    w.agent(&["install", "--by", APP]);
    assert_eq!(w.agent(&["state"])["state"], "installed");
    assert_eq!(w.agent_told(&["state"])["state"], "running");
    w.untouched();
}

#[test]
fn publish() {
    let w = World::new();
    let id = w.ready_with_exchange("qa");
    let catalog = w
        .tmp
        .path()
        .join("exchange/devices")
        .join(id["device_id"].as_str().unwrap())
        .join(format!("catalog/{APP}.json"));
    w.agent(&["publish"]);
    assert!(!catalog.exists(), "the catalog of the person's app");
    w.agent_told(&["publish"]);
    assert!(catalog.exists());
    w.untouched();
}

#[test]
fn devices() {
    let w = World::new();
    w.ready_with_exchange("qa");
    let live = |out: Value| out["this"]["live_apps"].clone();
    assert_eq!(live(w.agent(&["call", "devices"])), json!([]));
    assert_eq!(live(w.agent_told(&["call", "devices"])), json!([APP]));
    w.untouched();
}

#[test]
fn name() {
    let w = World::new();
    // Without its own device file it says so, and the person's machine keeps its name.
    let out = w
        .command("qa", &["agent", "name", "otra"])
        .env_remove("NU9VE_DEVICE_FILE")
        .output()
        .unwrap();
    assert!(!out.status.success());
    assert!(String::from_utf8_lossy(&out.stderr).contains("NU9VE_DEVICE_FILE"));
    w.agent(&["init"]);
    assert_eq!(w.agent(&["name", "otra"])["name"], "otra");
    w.untouched();
}

#[test]
fn serve_and_uninstall() {
    let w = World::new();
    w.ready_with_exchange("qa");
    let mut serve = w.serve();
    w.untouched();
    assert!(serve.try_wait().unwrap().is_none());
    // It stops the QA agent, and only that one.
    end_unregistered(&mut serve);
    let out = w.agent(&["uninstall"]);
    assert_eq!(out["stopped_running"], !cfg!(windows));
    assert!(ended(serve));
    w.untouched();
}

#[test]
fn install_over_a_running_agent() {
    let w = World::new();
    w.ready_with_exchange("qa");
    let mut serve = w.serve();
    end_unregistered(&mut serve);
    w.agent(&["install", "--by", APP]);
    assert!(ended(serve), "the QA agent stops to be replaced");
    w.untouched();
}

#[test]
fn serve_creates_no_registry() {
    // A person without a registry: nothing appears in their home.
    let mut w = World::new();
    let suite = w.home.join(SUITE);
    std::fs::remove_dir_all(&suite).unwrap();
    w.before.clear();
    snapshot(&w.home, &mut w.before);
    w.ready_with_exchange("qa");
    let mut serve = w.serve();
    // Its first pass is over once it has published.
    let devices = w.tmp.path().join("exchange/devices");
    let deadline = Instant::now() + Duration::from_secs(10);
    while !std::fs::read_dir(&devices)
        .unwrap()
        .flatten()
        .any(|d| d.path().join("device.json").exists())
    {
        assert!(Instant::now() < deadline, "it never published");
        std::thread::sleep(Duration::from_millis(50));
    }
    w.untouched();
    end_unregistered(&mut serve);
    w.agent(&["uninstall"]);
    assert!(ended(serve));
    w.untouched();
}

#[test]
fn sync() {
    let w = World::new();
    // Another QA machine asks this one for a dataset of an app: the answer needs the app's engine.
    let (a, b) = (w.ready_with_exchange("qa"), w.ready_with_exchange("other"));
    let pair = |machine: &str, to: &Value| {
        let text = |key: &str| to[key].as_str().unwrap().to_owned();
        w.agent_of(machine, &["pair", &text("device_id"), &text("shown")]);
    };
    for machine in ["qa", "other"] {
        w.agent_of(machine, &["publish"]);
    }
    pair("qa", &b);
    pair("other", &a);
    let id = format!("{APP}:{DATASET}");
    let ask = json!({"from": a["device_id"], "dataset": id}).to_string();
    w.agent_of("other", &["call", "pull", &ask]);
    w.agent(&["sync"]);
    w.untouched();
    // Told where the person's registry is, the app is asked: the request was there to answer.
    w.agent_of(
        "other",
        &[
            "call",
            "pull",
            &json!({"from": a["device_id"], "dataset": id, "drop": true}).to_string(),
        ],
    );
    w.agent_of("other", &["call", "pull", &ask]);
    w.agent_told(&["sync"]);
    assert_eq!(w.exports.asked(), [DATASET]);
}

#[test]
fn mcp() {
    let w = World::new();
    let tools = |told: bool| -> Value {
        let mut command = w.command("qa", &["mcp"]);
        if told {
            command.env("NU9VE_ENGINES_DIR", w.engines());
        }
        let mut child = command
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let mut stdin = child.stdin.take().unwrap();
        for request in [
            json!({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
                "protocolVersion": "2025-06-18", "capabilities": {},
                "clientInfo": {"name": "test", "version": "1"}}}),
            json!({"jsonrpc": "2.0", "method": "notifications/initialized"}),
            json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call",
                "params": {"name": "suite_engines", "arguments": {}}}),
        ] {
            writeln!(stdin, "{request}").unwrap();
        }
        drop(stdin);
        let out = child.wait_with_output().unwrap();
        let text = String::from_utf8(out.stdout).unwrap();
        text.lines()
            .map(|l| serde_json::from_str::<Value>(l).unwrap())
            .find(|m| m["id"] == 2)
            .unwrap()
    };
    assert!(!tools(false).to_string().contains(APP));
    assert!(tools(true).to_string().contains(APP));
    w.untouched();
}
