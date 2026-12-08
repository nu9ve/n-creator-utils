//! A fake Hue bridge on 127.0.0.1, with TLS and its own certificate: discovery, pairing with the button,
//! the pinned certificate, CLIP v2 reads and writes, scenes and the event stream.

use nu9ve_hue::{HueBridge, http, mdns, pair};
use nu9ve_lights::{Capability, Change, Protocol, State, Target, Update};
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use rustls::{ServerConfig, ServerConnection, StreamOwned};
use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;

const ID: &str = "001788fffe123456";
const KEY: &str = "k3y-de-prueba";

fn fixture(name: &str) -> Vec<u8> {
    std::fs::read(format!(
        "{}/tests/fixtures/{name}",
        env!("CARGO_MANIFEST_DIR")
    ))
    .unwrap()
}

#[derive(Default)]
struct Bridge {
    button: bool,
    puts: Vec<(String, Value)>,
    events: Vec<Sender<String>>,
}

struct Fake {
    addr: SocketAddr,
    state: Arc<Mutex<Bridge>>,
}

fn resources(kind: &str) -> Value {
    let data = match kind {
        "bridge" => {
            json!([{"id": "b1", "bridge_id": ID, "owner": {"rid": "dev-bridge", "rtype": "device"}, "type": "bridge"}])
        }
        "device" => json!([
            {"id": "dev-bridge", "metadata": {"name": "Puente"}, "product_data": {"model_id": "BSB002", "software_version": "1.66.1966060010"}},
            {"id": "dev-1", "metadata": {"name": "Techo"}, "product_data": {"model_id": "LCA001", "software_version": "1.104.2"}},
            {"id": "dev-2", "metadata": {"name": "Lámpara"}, "product_data": {"model_id": "LWA001", "software_version": "1.90.1"}}]),
        "light" => json!([
            {"id": "l1", "owner": {"rid": "dev-1", "rtype": "device"}, "metadata": {"name": "x"}, "on": {"on": true},
             "dimming": {"brightness": 80.0}, "color_temperature": {"mirek": 366, "mirek_valid": true},
             "color": {"xy": {"x": 0.45, "y": 0.41}}, "type": "light"},
            {"id": "l2", "owner": {"rid": "dev-2", "rtype": "device"}, "metadata": {"name": "y"}, "on": {"on": false},
             "dimming": {"brightness": 20.0}, "type": "light"}]),
        "room" => json!([{"id": "r1", "metadata": {"name": "Sala"},
            "children": [{"rid": "dev-1", "rtype": "device"}, {"rid": "dev-2", "rtype": "device"}],
            "services": [{"rid": "gl1", "rtype": "grouped_light"}]}]),
        "zone" => json!([]),
        "scene" => {
            json!([{"id": "s1", "metadata": {"name": "Leer"}, "group": {"rid": "r1", "rtype": "room"}, "status": {"active": "inactive"}}])
        }
        "zigbee_connectivity" => json!([
            {"id": "z1", "owner": {"rid": "dev-1", "rtype": "device"}, "status": "connected"},
            {"id": "z2", "owner": {"rid": "dev-2", "rtype": "device"}, "status": "connectivity_issue"}]),
        _ => return json!({"errors": [{"description": "not found"}], "data": []}),
    };
    json!({"errors": [], "data": data})
}

fn respond(stream: &mut impl Write, status: u16, body: &Value) {
    let b = body.to_string();
    let _ = write!(
        stream,
        "HTTP/1.1 {status} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n{b}",
        b.len()
    );
    let _ = stream.flush();
}

fn serve(conn: TcpStream, config: Arc<ServerConfig>, state: Arc<Mutex<Bridge>>) {
    let tls = ServerConnection::new(config).unwrap();
    let mut s = BufReader::new(StreamOwned::new(tls, conn));
    loop {
        let mut line = String::new();
        if s.read_line(&mut line).unwrap_or(0) == 0 {
            return;
        }
        let mut parts = line.split_whitespace();
        let (method, path) = (
            parts.next().unwrap_or("").to_owned(),
            parts.next().unwrap_or("").to_owned(),
        );
        let (mut length, mut key) = (0usize, None);
        loop {
            let mut h = String::new();
            if s.read_line(&mut h).unwrap_or(0) == 0 {
                return;
            }
            let h = h.trim_end();
            if h.is_empty() {
                break;
            }
            let (k, v) = h.split_once(':').unwrap();
            match k.to_ascii_lowercase().as_str() {
                "content-length" => length = v.trim().parse().unwrap(),
                "hue-application-key" => key = Some(v.trim().to_owned()),
                _ => {}
            }
        }
        let mut body = vec![0; length];
        s.read_exact(&mut body).unwrap();
        let body: Value = serde_json::from_slice(&body).unwrap_or(Value::Null);
        let w = s.get_mut();
        if path == "/api/0/config" {
            respond(
                w,
                200,
                &json!({"bridgeid": ID.to_uppercase(), "modelid": "BSB002", "name": "Puente", "swversion": "1966060010"}),
            );
            continue;
        }
        if method == "POST" && path == "/api" {
            let pressed = state.lock().unwrap().button;
            let r = if pressed {
                json!([{"success": {"username": KEY, "clientkey": "00112233445566778899AABBCCDDEEFF"}}])
            } else {
                json!([{"error": {"type": 101, "address": "", "description": "link button not pressed"}}])
            };
            respond(w, 200, &r);
            continue;
        }
        if key.as_deref() != Some(KEY) {
            respond(
                w,
                403,
                &json!({"errors": [{"description": "unauthorized user"}]}),
            );
            continue;
        }
        if path == "/eventstream/clip/v2" {
            let (send, recv): (Sender<String>, Receiver<String>) = channel();
            state.lock().unwrap().events.push(send);
            let _ = write!(
                w,
                "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
            );
            let chunk = |w: &mut StreamOwned<ServerConnection, TcpStream>, text: &str| {
                let _ = write!(w, "{:x}\r\n{text}\r\n", text.len());
                w.flush()
            };
            if chunk(w, ": hi\n\n").is_err() {
                return;
            }
            for event in recv {
                // Split in two chunks, to cross a chunk boundary in the middle of an event.
                let text = format!("id: 1:0\ndata: {event}\n\n");
                let (a, b) = text.split_at(text.len() / 2);
                if chunk(w, a).is_err() || chunk(w, b).is_err() {
                    return;
                }
            }
            return;
        }
        if let Some(kind) = path.strip_prefix("/clip/v2/resource/") {
            if method == "GET" {
                respond(w, 200, &resources(kind));
            } else {
                state.lock().unwrap().puts.push((path.clone(), body));
                respond(w, 200, &json!({"errors": [], "data": [{"rid": "x"}]}));
            }
            continue;
        }
        respond(w, 404, &json!({}));
    }
}

fn start(cert: &str) -> Fake {
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let key = PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(fixture(&format!(
        "{cert}.key.der"
    ))));
    let config = Arc::new(
        ServerConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(
                vec![CertificateDer::from(fixture(&format!("{cert}.cert.der")))],
                key,
            )
            .unwrap(),
    );
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let addr = listener.local_addr().unwrap();
    let state = Arc::new(Mutex::new(Bridge::default()));
    let shared = state.clone();
    std::thread::spawn(move || {
        for conn in listener.incoming().flatten() {
            let (config, state) = (config.clone(), shared.clone());
            std::thread::spawn(move || serve(conn, config, state));
        }
    });
    Fake { addr, state }
}

impl Fake {
    fn event(&self, data: &Value) {
        let text = data.to_string();
        self.state
            .lock()
            .unwrap()
            .events
            .retain(|s| s.send(text.clone()).is_ok());
    }

    fn listening(&self) -> bool {
        !self.state.lock().unwrap().events.is_empty()
    }
}

fn eventually(mut check: impl FnMut() -> bool) -> bool {
    for _ in 0..100 {
        if check() {
            return true;
        }
        std::thread::sleep(Duration::from_millis(30));
    }
    false
}

#[test]
fn discovery_by_mdns() {
    let responder = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let at = responder.local_addr().unwrap();
    std::thread::spawn(move || {
        let mut buf = [0u8; 1500];
        let (n, from) = responder.recv_from(&mut buf).unwrap();
        assert_eq!(&buf[..n], mdns::query().as_slice());
        let r = mdns::response(
            "Hue Bridge - 123456",
            &ID.to_uppercase(),
            "BSB002",
            Ipv4Addr::new(10, 0, 0, 9),
            443,
        );
        responder.send_to(&r, from).unwrap();
        // A second copy, as several interfaces answer: it is the same bridge.
        responder.send_to(&r, from).unwrap();
    });
    let found = mdns::discover(&[at], Duration::from_millis(300)).unwrap();
    assert_eq!(found.len(), 1, "{found:?}");
    assert_eq!(found[0].bridge_id, ID);
    assert_eq!(found[0].model.as_deref(), Some("BSB002"));
    assert_eq!(found[0].name, "Hue Bridge - 123456");
    assert_eq!(
        found[0].address,
        "10.0.0.9".parse::<std::net::IpAddr>().unwrap()
    );
}

#[test]
fn discovery_by_mdns_out_of_each_interface() {
    // The bridge answers only the question that left from the interface it is on: here, the socket
    // bound to 127.0.0.1 (with IP_MULTICAST_IF set to it). Several interfaces ask at once.
    let responder = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let at = responder.local_addr().unwrap();
    std::thread::spawn(move || {
        let mut buf = [0u8; 1500];
        while let Ok((n, from)) = responder.recv_from(&mut buf) {
            assert_eq!(&buf[..n], mdns::query().as_slice());
            let r = mdns::response(
                "Hue Bridge - 609DE0",
                ID,
                "BSB002",
                Ipv4Addr::new(192, 168, 68, 64),
                443,
            );
            responder.send_to(&r, from).unwrap();
        }
    });
    let found = mdns::discover_on(
        &[Ipv4Addr::LOCALHOST, Ipv4Addr::UNSPECIFIED],
        &[at],
        Duration::from_millis(300),
    )
    .unwrap();
    assert_eq!(found.len(), 1, "{found:?}");
    assert_eq!(found[0].name, "Hue Bridge - 609DE0");
    // An interface that cannot be bound does not hide the others; all failing is the error.
    let bogus = Ipv4Addr::new(192, 0, 2, 1);
    assert_eq!(
        mdns::discover_on(
            &[bogus, Ipv4Addr::LOCALHOST],
            &[at],
            Duration::from_millis(300)
        )
        .unwrap()
        .len(),
        1
    );
    assert!(mdns::discover_on(&[bogus], &[at], Duration::from_millis(100)).is_err());
}

#[test]
fn mdns_names_with_compression() {
    // A response whose SRV target and TXT owner point back to earlier names.
    let mut r = mdns::response("Hue", ID, "BSB002", Ipv4Addr::new(10, 0, 0, 9), 443);
    // Not a response (QR bit off): ignored.
    let mut question = r.clone();
    question[2] = 0;
    assert!(mdns::parse(&[(question, "10.0.0.1".parse().unwrap())]).is_empty());
    // Truncated: ignored, no panic.
    r.truncate(r.len() - 3);
    assert!(mdns::parse(&[(r, "10.0.0.1".parse().unwrap())]).is_empty());
    // Hand-made with pointers: question "_hue._tcp.local", PTR answer pointing to it.
    let mut b = vec![0, 0, 0x84, 0, 0, 1, 0, 3, 0, 0, 0, 0];
    for l in ["_hue", "_tcp", "local"] {
        b.push(l.len() as u8);
        b.extend_from_slice(l.as_bytes());
    }
    b.extend_from_slice(&[0, 0, 12, 0, 1]);
    // PTR: owner = pointer to 12, rdata = "Hue" + pointer to 12.
    b.extend_from_slice(&[
        0xc0, 12, 0, 12, 0, 1, 0, 0, 0, 120, 0, 6, 3, b'H', b'u', b'e', 0xc0, 12,
    ]);
    let instance_at = b.len() - 6;
    // TXT for the instance (pointer to it).
    let entry = format!("bridgeid={ID}");
    b.extend_from_slice(&[
        0xc0,
        instance_at as u8,
        0,
        16,
        0,
        1,
        0,
        0,
        0,
        120,
        0,
        (entry.len() + 1) as u8,
        entry.len() as u8,
    ]);
    b.extend_from_slice(entry.as_bytes());
    // SRV for the instance, port 8443, target = pointer to "local" (no A record: the source address).
    b.extend_from_slice(&[
        0xc0,
        instance_at as u8,
        0,
        33,
        0,
        1,
        0,
        0,
        0,
        120,
        0,
        8,
        0,
        0,
        0,
        0,
        0x20,
        0xfb,
        0xc0,
        22,
    ]);
    let found = mdns::parse(&[(b, "10.0.0.7".parse().unwrap())]);
    assert_eq!(found.len(), 1, "{found:?}");
    assert_eq!(
        (found[0].port, found[0].address.to_string().as_str()),
        (8443, "10.0.0.7")
    );
}

#[test]
fn pairing_pins_the_certificate() {
    let fake = start("bridge");
    let err = pair(fake.addr, ID).unwrap_err();
    assert_eq!(err.code, "link_button");
    assert_eq!(
        pair(fake.addr, "001788fffe000000").unwrap_err().code,
        "not_found"
    );
    fake.state.lock().unwrap().button = true;
    let paired = pair(fake.addr, ID).unwrap();
    assert_eq!(paired.key, KEY);
    assert_eq!(paired.pin, http::fingerprint(&fixture("bridge.cert.der")));
    assert_eq!(
        http::pin_from_hex(&http::pin_hex(&paired.pin)),
        Some(paired.pin)
    );

    // Another bridge (another certificate) at an address the pin is for: refused, never trusted.
    let other = start("other");
    let mut hue = HueBridge::new(other.addr, &paired);
    assert_eq!(hue.snapshot().unwrap_err().code, "pin_mismatch");
}

#[test]
fn reads_writes_scenes_and_events() {
    let fake = start("bridge");
    fake.state.lock().unwrap().button = true;
    let paired = pair(fake.addr, ID).unwrap();
    let mut hue = HueBridge::new(fake.addr, &paired);
    let snap = hue.snapshot().unwrap();
    assert_eq!(snap.bridges[0].id, format!("hue:bridge:{ID}"));
    assert_eq!(snap.bridges[0].model.as_deref(), Some("BSB002"));
    let techo = &snap.fixtures[0];
    assert_eq!(
        (techo.id.as_str(), techo.name.as_str()),
        ("hue:l1", "Techo")
    );
    assert_eq!(techo.model.as_deref(), Some("LCA001"));
    assert_eq!(techo.room.as_deref(), Some("hue:room:r1"));
    assert_eq!(
        techo.state,
        State {
            on: Some(true),
            brightness: Some(80.0),
            mirek: Some(366),
            xy: None
        }
    );
    assert!(techo.capabilities.contains(&Capability::Color));
    let lampara = &snap.fixtures[1];
    assert_eq!(
        lampara.capabilities,
        [Capability::On, Capability::Brightness]
    );
    assert!(!lampara.reachable, "its zigbee connectivity has an issue");
    assert_eq!(snap.groups[0].members, ["hue:l1", "hue:l2"]);
    assert!(snap.groups[0].native);
    assert_eq!(snap.scenes[0].id, "hue:scene:s1");
    assert_eq!(snap.scenes[0].group.as_deref(), Some("hue:room:r1"));

    let on = State {
        on: Some(true),
        brightness: Some(50.0),
        xy: Some([0.3, 0.3]),
        mirek: None,
    };
    let color_only = State {
        brightness: None,
        ..on.clone()
    };
    let standby = State {
        on: Some(false),
        brightness: Some(1.19),
        ..State::default()
    };
    hue.apply(&Change {
        target: Target::Fixture("hue:l1".into()),
        state: color_only.diff(&standby, &techo.capabilities),
        transition_ms: 300,
    })
    .unwrap();
    hue.apply(&Change {
        target: Target::Group("hue:room:r1".into()),
        state: on,
        transition_ms: 3000,
    })
    .unwrap();
    hue.recall("hue:scene:s1", 0).unwrap();
    // The three on one kept-alive connection, but each is its own request.
    let puts = fake.state.lock().unwrap().puts.clone();
    assert_eq!(puts[0].0, "/clip/v2/resource/light/l1");
    assert_eq!(
        puts[0].1,
        json!({"on": {"on": true}, "dimming": {"brightness": 50.0},
        "color": {"xy": {"x": 0.3, "y": 0.3}}, "dynamics": {"duration": 300}})
    );
    assert_eq!(puts[1].0, "/clip/v2/resource/grouped_light/gl1");
    assert_eq!(
        puts[2],
        (
            "/clip/v2/resource/scene/s1".into(),
            json!({"recall": {"action": "active", "duration": 0}})
        )
    );
    assert_eq!(
        hue.apply(&Change {
            target: Target::Group("hue:zone:nada".into()),
            state: State::default(),
            transition_ms: 0
        })
        .unwrap_err()
        .code,
        "not_found"
    );

    // The Hue app changes a light: it comes by the event stream.
    assert!(eventually(|| fake.listening()));
    fake.event(&json!([{"creationtime": "2026-11-29T20:00:00Z", "id": "e1", "type": "update",
        "data": [{"id": "l1", "type": "light", "on": {"on": false}, "owner": {"rid": "dev-1", "rtype": "device"}},
                 {"id": "z2", "type": "zigbee_connectivity", "status": "connected"}]}]));
    let ups = hue.updates(Duration::from_secs(3)).unwrap();
    assert_eq!(
        ups[0],
        Update::State {
            fixture: "hue:l1".into(),
            state: State {
                on: Some(false),
                ..State::default()
            },
            reachable: None
        }
    );
    assert_eq!(
        ups[1],
        Update::State {
            fixture: "hue:l2".into(),
            state: State::default(),
            reachable: Some(true)
        }
    );
    fake.event(&json!([{"type": "add", "data": [{"id": "s2", "type": "scene"}]}]));
    let ups = hue.updates(Duration::from_secs(3)).unwrap();
    assert_eq!(ups, [Update::Inventory]);
    assert!(hue.updates(Duration::from_millis(50)).unwrap().is_empty());
}

#[test]
fn a_key_the_bridge_forgot() {
    let fake = start("bridge");
    fake.state.lock().unwrap().button = true;
    let mut paired = pair(fake.addr, ID).unwrap();
    paired.key = "otra".into();
    let mut hue = HueBridge::new(fake.addr, &paired);
    assert_eq!(hue.snapshot().unwrap_err().code, "needs_pairing");
}
