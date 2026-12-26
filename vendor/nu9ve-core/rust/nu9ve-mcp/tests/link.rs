//! nu9ve-link-v1 end to end: three QA agents (the M1, the M4 and a third machine) in temporary folders,
//! each with its own exchange folder, served on 127.0.0.1 with Bonjour off. The M1 and the M4 are paired;
//! the third pairs the M4 one way only. Nothing touches the person's machines, keychain, disks or network.
#![cfg(any(unix, windows))]

use serde_json::{Value, json};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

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

fn read_json(path: &Path) -> Option<Value> {
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

struct Machine {
    root: PathBuf,
    exchange: PathBuf,
    id: String,
    shown: String,
    serving: Option<Child>,
    announced: bool,
}

impl Machine {
    fn new(tmp: &Path, name: &str) -> Self {
        let root = tmp.join(name);
        std::fs::create_dir_all(root.join("engines")).unwrap();
        let mut m = Machine {
            exchange: root.join("exchange"),
            root,
            id: String::new(),
            shown: String::new(),
            serving: None,
            announced: false,
        };
        let init = m.ok(&["init"]);
        m.id = init["device_id"].as_str().unwrap().to_owned();
        m.shown = init["shown"].as_str().unwrap().to_owned();
        m.ok(&["name", name]);
        m.ok(&["exchange", m.exchange.to_str().unwrap()]);
        m.ok(&["publish"]);
        m
    }

    fn agent(&self) -> PathBuf {
        self.root.join("agent")
    }

    fn command(&self, args: &[&str]) -> Command {
        let mut command = Command::new(env!("CARGO_BIN_EXE_nu9ve"));
        command
            .arg("agent")
            .args(args)
            .env("NU9VE_AGENT_DIR", self.agent())
            .env("NU9VE_DEVICE_FILE", self.root.join("device.json"))
            .env("NU9VE_ENGINES_DIR", self.root.join("engines"))
            .env("NU9VE_VOLUMES_DIR", self.root.join("volumes"))
            .env("NU9VE_LINK_BIND", "127.0.0.1:0")
            .env("NU9VE_LINK_BONJOUR", if self.announced { "1" } else { "0" })
            .env("NU9VE_AGENT_EVERY_SECS", "3600");
        command
    }

    fn run(&self, args: &[&str]) -> Result<Value, String> {
        let out = self.command(args).output().unwrap();
        if out.status.success() {
            Ok(serde_json::from_slice(&out.stdout).unwrap())
        } else {
            Err(String::from_utf8_lossy(&out.stderr).into_owned())
        }
    }

    fn ok(&self, args: &[&str]) -> Value {
        self.run(args).unwrap_or_else(|e| panic!("{args:?}: {e}"))
    }

    fn call(&self, method: &str, arguments: Value) -> Result<Value, String> {
        self.run(&["call", method, &arguments.to_string()])
    }

    /// Pairs `other` here, with its device.json carried once into this exchange folder.
    fn pair(&self, other: &Machine) {
        let from = other.exchange.join("devices").join(&other.id);
        let to = self.exchange.join("devices").join(&other.id);
        std::fs::create_dir_all(&to).unwrap();
        std::fs::copy(from.join("device.json"), to.join("device.json")).unwrap();
        self.ok(&["pair", &other.id, &other.shown]);
    }

    fn serve(&mut self) {
        let child = self
            .command(&["serve"])
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        self.serving = Some(child);
        assert!(
            eventually(20, || self.port().is_some() && self.listens()),
            "the link of {} did not start",
            self.root.display()
        );
    }

    fn port(&self) -> Option<u64> {
        read_json(&self.agent().join("link/listen.json"))?["port"].as_u64()
    }

    #[cfg(unix)]
    fn listens(&self) -> bool {
        self.link_socket().exists()
    }

    #[cfg(windows)]
    fn listens(&self) -> bool {
        self.record().is_some()
    }

    /// The record of the agent's engine: its pid, and where its engine and its local link answer.
    #[cfg(windows)]
    fn record(&self) -> Option<nu9ve_ipc::Record> {
        match nu9ve_ipc::read_entry(&self.root.join("engines"), "suite") {
            Ok(Some(nu9ve_ipc::Entry {
                state: nu9ve_ipc::State::Live(record),
                ..
            })) => Some(record),
            _ => None,
        }
    }

    /// A connection to the local link, as an app opens it.
    #[cfg(unix)]
    fn local(&self) -> std::os::unix::net::UnixStream {
        std::os::unix::net::UnixStream::connect(self.link_socket()).unwrap()
    }

    #[cfg(windows)]
    fn local(&self) -> nu9ve_ipc::pipe::Stream {
        let (record, wait) = (self.record().unwrap(), Duration::from_secs(5));
        let info = nu9ve_ipc::request(&record, "engine_info", None, None, wait).unwrap();
        let pipe = info["link"]["socket"].as_str().unwrap();
        nu9ve_ipc::pipe::connect(pipe, record.pid, wait).unwrap()
    }

    /// The local link socket: in the agent folder, or the short private folder when the path is too long.
    #[cfg(unix)]
    fn link_socket(&self) -> PathBuf {
        use std::os::unix::ffi::OsStrExt;
        let own = self.agent().join("link.sock");
        if own.as_os_str().as_bytes().len() < 100 {
            return own;
        }
        let tag = &nu9ve_json::sha256_hex(self.agent().as_os_str().as_bytes())[..12];
        std::env::temp_dir()
            .join(format!("nu9ve-{tag}"))
            .join("link.sock")
    }

    fn fetch(
        &self,
        from: &Machine,
        offer: &str,
        path: &str,
        offset: u64,
        length: Option<u64>,
        sink: &mut Vec<u8>,
    ) -> Result<nu9ve_link::Fetched, nu9ve_link::FetchError> {
        nu9ve_link::fetch_on(
            &mut self.local(),
            &from.id,
            offer,
            path,
            offset,
            length,
            sink,
        )
    }
}

impl Drop for Machine {
    fn drop(&mut self) {
        if let Some(mut child) = self.serving.take() {
            if cfg!(unix) {
                let _ = Command::new("kill")
                    .args(["-TERM", &child.id().to_string()])
                    .status();
            } else {
                #[cfg(windows)]
                if let Some(record) = self.record() {
                    let wait = Duration::from_secs(5);
                    let _ = nu9ve_ipc::request(&record, "engine_shutdown", None, None, wait);
                }
            }
            let deadline = Instant::now() + Duration::from_secs(10);
            while Instant::now() < deadline {
                if let Ok(Some(_)) = child.try_wait() {
                    return;
                }
                std::thread::sleep(Duration::from_millis(50));
            }
            let _ = child.kill();
        }
    }
}

/// A way out of the folder `at` is in: a symbolic link, or on Windows, where a person may not make one, a junction to
/// the folder of `target`.
fn link_out(target: PathBuf, at: PathBuf) -> std::io::Result<()> {
    #[cfg(unix)]
    return std::os::unix::fs::symlink(target, at);
    #[cfg(windows)]
    {
        let made = Command::new("cmd")
            .args(["/C", "mklink", "/J"])
            .args([at.as_path(), target.parent().unwrap()])
            .output()?;
        assert!(made.status.success(), "{made:?}");
        Ok(())
    }
}

/// The offered path that leaves its folder by [`link_out`].
fn way_out(at: &str) -> String {
    if cfg!(windows) {
        format!("{at}/secret.txt")
    } else {
        at.to_owned()
    }
}

fn sha256(bytes: &[u8]) -> String {
    nu9ve_json::sha256_hex(bytes)
}

/// A file of a few MiB whose bytes are not all the same, so a range in the wrong place shows.
fn media(size: usize) -> Vec<u8> {
    let mut state = 0x9e37_79b9_7f4a_7c15u64;
    (0..size)
        .map(|_| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            state as u8
        })
        .collect()
}

#[test]
fn two_agents_on_127_0_0_1_serve_only_what_was_offered_to_paired_devices() {
    let tmp = tempfile::tempdir().unwrap();
    let mut m1 = Machine::new(tmp.path(), "M1");
    let mut m4 = Machine::new(tmp.path(), "M4");
    let mut m3 = Machine::new(tmp.path(), "M3");
    m1.pair(&m4);
    m4.pair(&m1);
    m1.pair(&m3);
    m3.pair(&m1);
    // The third machine trusts the M4, but the M4 does not trust it.
    m3.pair(&m4);
    // What the M1 knows of the M4 comes only by the link from here on.
    std::fs::remove_dir_all(m1.exchange.join("devices").join(&m4.id)).unwrap();
    m1.serve();
    m4.serve();
    m3.serve();
    let at4 = format!("127.0.0.1:{}", m4.port().unwrap());
    let at3 = format!("127.0.0.1:{}", m3.port().unwrap());
    for m in [&m1, &m3] {
        m.call("link_address", json!({"device": m4.id, "address": at4}))
            .unwrap();
    }
    let peers = m1.call("link_peers", json!({})).unwrap();
    let to4 = peers["peers"]
        .as_array()
        .unwrap()
        .iter()
        .find(|p| p["device_id"] == m4.id.as_str())
        .unwrap();
    assert_eq!(to4["address"], at4.as_str());
    assert_eq!(to4["source"], "manual");

    // A capture on the M4, with a secret beside it and links in and out of the root.
    let capture = m4.root.join("capture");
    std::fs::create_dir_all(capture.join("sub")).unwrap();
    let movie = media(3 * 1024 * 1024 + 123);
    std::fs::write(capture.join("a.mov"), &movie).unwrap();
    std::fs::write(capture.join("sub/b.wav"), b"wave").unwrap();
    std::fs::write(capture.join("c.txt"), b"notes").unwrap();
    std::fs::write(capture.join("not-offered.txt"), b"here but not offered").unwrap();
    std::fs::write(m4.root.join("secret.txt"), b"outside the root").unwrap();
    link_out(m4.root.join("secret.txt"), capture.join("out-link")).unwrap();

    // §4: an offer with a link that leaves the root is refused whole.
    let refused = m4
        .call(
            "link_offer",
            json!({"app": "media", "root": capture, "files": [{"path": "a.mov"}, {"path": way_out("out-link")}]}),
        )
        .unwrap_err();
    assert!(refused.contains("outside_root"), "{refused}");
    for bad in ["../secret.txt", "/etc/hosts", "a//b"] {
        let e = m4
            .call(
                "link_offer",
                json!({"app": "media", "root": capture, "files": [{"path": bad}]}),
            )
            .unwrap_err();
        assert!(e.contains("invalid_params"), "{bad}: {e}");
    }
    let offer = m4
        .call(
            "link_offer",
            json!({"app": "media", "root": capture, "files": [
                {"path": "a.mov", "sha256": sha256(&movie)}, {"path": "sub/b.wav"}, {"path": "c.txt"}]}),
        )
        .unwrap();
    let offer_id = offer["offer_id"].as_str().unwrap().to_owned();
    assert_eq!(offer["files"][0]["bytes"], movie.len());

    // hello and offers from the M1: the M4's name, and its offer without the root.
    let remote = m1.call("link_remote", json!({"device": m4.id})).unwrap();
    assert_eq!(remote["hello_untrusted"]["name"], "M4");
    assert_eq!(remote["hello_untrusted"]["device_id"], m4.id.as_str());
    assert_eq!(remote["hello_untrusted"]["apps"]["media"], 1);
    let shown = &remote["offers_untrusted"][0];
    assert_eq!(shown["offer_id"], offer_id.as_str());
    assert!(shown.get("root").is_none(), "the root never travels");
    assert!(!remote.to_string().contains(capture.to_str().unwrap()));

    // The whole file, through the M1's local link socket, closes with the sender's SHA-256.
    let mut whole = Vec::new();
    let got = m1
        .fetch(&m4, &offer_id, "a.mov", 0, None, &mut whole)
        .unwrap();
    assert_eq!(whole, movie);
    assert_eq!(got.sha256.as_deref(), Some(sha256(&movie).as_str()));
    assert_eq!(got.file_bytes, movie.len() as u64);

    // Two ranges: the first closes without a hash, the second with the hash of the whole file.
    let half = movie.len() as u64 / 2;
    let mut parts = Vec::new();
    let first = m1
        .fetch(&m4, &offer_id, "a.mov", 0, Some(half), &mut parts)
        .unwrap();
    assert_eq!(first.sha256, None);
    let second = m1
        .fetch(&m4, &offer_id, "a.mov", half, None, &mut parts)
        .unwrap();
    assert_eq!(parts, movie);
    assert_eq!(second.sha256.as_deref(), Some(sha256(&movie).as_str()));

    // Cut in the middle: the app goes away after part of the bytes, and resumes from what it has.
    let mut cut = {
        let mut stream = m1.local();
        nu9ve_link::write_frame(
            &mut stream,
            &nu9ve_link::local_request(&m4.id, &offer_id, "a.mov", 0, None),
        )
        .unwrap();
        let header = nu9ve_link::read_frame(&mut stream, 1 << 20)
            .unwrap()
            .unwrap();
        assert_eq!(header["ok"], true);
        let mut some = vec![0u8; 700_000];
        stream.read_exact(&mut some).unwrap();
        some
    };
    let resumed = m1
        .fetch(&m4, &offer_id, "a.mov", cut.len() as u64, None, &mut cut)
        .unwrap();
    assert_eq!(cut, movie);
    assert_eq!(resumed.sha256.as_deref(), Some(sha256(&movie).as_str()));

    // Only files of a live offer, by their exact path.
    let mut sink = Vec::new();
    let e = m1
        .fetch(&m4, &offer_id, "not-offered.txt", 0, None, &mut sink)
        .unwrap_err();
    assert_eq!(e.code, "not_offered");
    let e = m1
        .fetch(&m4, &"0".repeat(32), "a.mov", 0, None, &mut sink)
        .unwrap_err();
    assert_eq!(e.code, "not_offered");
    let e = m1
        .fetch(&m4, &offer_id, "../secret.txt", 0, None, &mut sink)
        .unwrap_err();
    assert_eq!(e.code, "invalid_params");
    let e = m1
        .fetch(
            &m4,
            &offer_id,
            "a.mov",
            movie.len() as u64 + 1,
            None,
            &mut sink,
        )
        .unwrap_err();
    assert_eq!(e.code, "range");
    assert!(sink.is_empty());

    // A file that changed since the offer, and one replaced by a link out of the root.
    std::fs::write(capture.join("sub/b.wav"), b"wave, longer").unwrap();
    let e = m1
        .fetch(&m4, &offer_id, "sub/b.wav", 0, None, &mut sink)
        .unwrap_err();
    assert_eq!(e.code, "changed");
    let replaced = if cfg!(windows) {
        // A junction is a folder: the one the file is in.
        std::fs::remove_dir_all(capture.join("sub")).unwrap();
        std::fs::create_dir(m4.root.join("elsewhere")).unwrap();
        std::fs::write(m4.root.join("elsewhere").join("b.wav"), b"wave").unwrap();
        link_out(m4.root.join("elsewhere").join("b.wav"), capture.join("sub")).unwrap();
        "sub/b.wav"
    } else {
        std::fs::remove_file(capture.join("c.txt")).unwrap();
        link_out(m4.root.join("secret.txt"), capture.join("c.txt")).unwrap();
        "c.txt"
    };
    let e = m1
        .fetch(&m4, &offer_id, replaced, 0, None, &mut sink)
        .unwrap_err();
    assert_eq!(e.code, "outside_root");
    assert!(sink.is_empty(), "nothing of a refused file arrives");

    // A withdrawn offer serves nothing.
    m4.call("link_withdraw", json!({"offer_id": offer_id}))
        .unwrap();
    let e = m1
        .fetch(&m4, &offer_id, "a.mov", 0, None, &mut sink)
        .unwrap_err();
    assert_eq!(e.code, "not_offered");

    // A machine the M4 did not pair gets nothing, not even hello.
    let e = m3
        .call("link_remote", json!({"device": m4.id}))
        .unwrap_err();
    assert!(e.contains("refused"), "{e}");
    let e = m3
        .fetch(&m4, &offer_id, "a.mov", 0, None, &mut sink)
        .unwrap_err();
    assert_eq!(e.code, "refused");
    // Nor does a device that is not paired here: the M1 does not ask for it.
    let stranger = "0b0c2a4e-9b1d-4c3a-8e5f-0a1b2c3d4e5f";
    let e = m1
        .fetch(
            &Machine {
                root: PathBuf::new(),
                exchange: PathBuf::new(),
                id: stranger.into(),
                shown: String::new(),
                serving: None,
                announced: false,
            },
            &offer_id,
            "a.mov",
            0,
            None,
            &mut sink,
        )
        .unwrap_err();
    assert_eq!(e.code, "not_paired");

    // An address that answers with another key is refused, although that key is paired too.
    m1.call("link_address", json!({"device": m4.id, "address": at3}))
        .unwrap();
    let e = m1
        .call("link_remote", json!({"device": m4.id}))
        .unwrap_err();
    assert!(e.contains("refused"), "{e}");
    m1.call("link_address", json!({"device": m4.id, "address": at4}))
        .unwrap();

    // §3 exchange: the M4's records come into the M1's own exchange folder, and read as usual.
    m4.ok(&["publish"]);
    let synced = m1.call("link_sync", json!({"device": m4.id})).unwrap();
    assert!(synced["pulled"][0]["records"].as_u64().unwrap() >= 2);
    assert!(
        m1.exchange
            .join("devices")
            .join(&m4.id)
            .join("device.json")
            .is_file()
    );
    let read = m1.ok(&["read"]);
    let seen = read["devices"]
        .as_array()
        .unwrap()
        .iter()
        .find(|d| d["device_id"] == m4.id.as_str())
        .unwrap()
        .clone();
    assert_eq!(seen["files"]["device.json"]["state"], "ok");
    assert_eq!(seen["name"], "M4");
    // Pulled again, nothing new comes.
    let again = m1.call("link_sync", json!({"device": m4.id})).unwrap();
    assert_eq!(again["pulled"][0]["records"], 0);

    // Nothing was written on the M4 by the M1: its capture is as it was left.
    assert_eq!(std::fs::read(capture.join("a.mov")).unwrap(), movie);

    // Unpairing cuts new connections from then on.
    m4.ok(&["unpair", &m1.id]);
    let e = m1
        .call("link_remote", json!({"device": m4.id}))
        .unwrap_err();
    assert!(e.contains("refused"), "{e}");
}

/// By hand, because it announces two test devices on the person's network for some seconds:
/// `cargo test -p nu9ve-mcp --test link bonjour -- --ignored`
#[test]
#[ignore = "announces on the real network"]
fn paired_agents_find_each_other_by_bonjour() {
    let tmp = tempfile::tempdir().unwrap();
    let mut m1 = Machine::new(tmp.path(), "M1");
    let mut m4 = Machine::new(tmp.path(), "M4");
    m1.announced = true;
    m4.announced = true;
    m1.serve();
    m4.serve();
    let seen = |m: &Machine, of: &Machine| {
        read_json(&m.agent().join("link/seen.json"))
            .and_then(|v| v[&of.id]["address"].as_str().map(str::to_owned))
    };
    // Announced before they are paired: nobody is written down.
    std::thread::sleep(Duration::from_secs(3));
    assert_eq!((seen(&m1, &m4), seen(&m4, &m1)), (None, None));
    m1.pair(&m4);
    m4.pair(&m1);
    let start = Instant::now();
    assert!(eventually(20, || seen(&m1, &m4).is_some() && seen(&m4, &m1).is_some()));
    eprintln!("found in {:?}", start.elapsed());
    let address = seen(&m1, &m4).unwrap();
    assert!(
        address.ends_with(&format!(".local:{}", m4.port().unwrap())),
        "{address}"
    );
    // A goodbye: the M1 tells its apps.
    let notices = || read_json(&m1.agent().join("link/notices.qa.json")).and_then(|v| v.as_u64());
    let before = notices();
    drop(m4);
    assert!(eventually(20, || notices() > before), "no goodbye");
}
