//! Fake Kasa devices on 127.0.0.1: one plug and one bulb of the old protocol (UDP and TCP 9999), a power
//! strip with outlets, and a newer plug that only answers on 20002 and says it needs KLAP.

use nu9ve_kasa::{
    KasaDevices, NEW_QUERY, SYSINFO, decrypt, discover, encrypt, fixtures, hs_to_xy, parse_answer,
};
use nu9ve_lights::{Capability, Change, Protocol, State, Target, Update};
use serde_json::{Value, json};
use std::io::{Read, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpListener, UdpSocket};
use std::sync::{Arc, Mutex};
use std::time::Duration;

fn plug(on: bool) -> Value {
    json!({"system": {"get_sysinfo": {"sw_ver": "1.5.6 Build 191125 Rel.135831", "hw_ver": "2.0", "model": "HS100(US)",
        "deviceId": "8006A1B2C3D4E5F60718293A4B5C6D7E8F901234", "alias": "Letrero", "mic_type": "IOT.SMARTPLUGSWITCH",
        "relay_state": u8::from(on), "mac": "50:C7:BF:00:00:01"}}})
}

fn bulb() -> Value {
    json!({"system": {"get_sysinfo": {"sw_ver": "1.8.11 Build 191113 Rel.105336", "model": "KL130(US)",
        "deviceId": "80121C1E3D4E5F60718293A4B5C6D7E8F9000001", "alias": "Puerta", "mic_type": "IOT.SMARTBULB",
        "mic_mac": "1C3BF3000002", "is_dimmable": 1, "is_color": 1, "is_variable_color_temp": 1,
        "light_state": {"on_off": 1, "mode": "normal", "hue": 0, "saturation": 100, "color_temp": 0, "brightness": 70}}}})
}

fn strip() -> Value {
    json!({"system": {"get_sysinfo": {"sw_ver": "1.0.12", "model": "HS300(US)", "deviceId": "8006000000000000000000000000000000000003",
        "alias": "Regleta", "mic_type": "IOT.SMARTPLUGSWITCH", "mac": "50:C7:BF:00:00:03",
        "children": [{"id": "00", "state": 1, "alias": "Monitor"}, {"id": "01", "state": 0, "alias": "Lámpara"}]}}})
}

fn klap_answer() -> Vec<u8> {
    let mut out = vec![2, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    out.extend(json!({"error_code": 0, "result": {"device_id": "a1b2c3d4e5f60718293a4b5c6d7e8f90", "device_type": "IOT.SMARTPLUGSWITCH",
        "device_model": "KP125M(US)", "ip": "127.0.0.1", "mac": "AA-BB-CC-00-00-04",
        "mgt_encrypt_schm": {"is_support_https": false, "encrypt_type": "KLAP", "http_port": 80, "lv": 2}}}).to_string().into_bytes());
    out
}

/// A UDP responder: answers each question with `answer(question)`, if any.
fn responder(answer: impl Fn(&[u8]) -> Vec<Vec<u8>> + Send + 'static) -> SocketAddr {
    let s = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let at = s.local_addr().unwrap();
    std::thread::spawn(move || {
        let mut buf = [0u8; 2048];
        while let Ok((n, from)) = s.recv_from(&mut buf) {
            for a in answer(&buf[..n]) {
                s.send_to(&a, from).unwrap();
            }
        }
    });
    at
}

/// A TCP 9999 server answering get_sysinfo with what `state` holds now.
fn tcp(state: Arc<Mutex<Value>>) -> u16 {
    let l = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let port = l.local_addr().unwrap().port();
    std::thread::spawn(move || {
        for mut c in l.incoming().flatten() {
            let mut len = [0u8; 4];
            c.read_exact(&mut len).unwrap();
            let mut body = vec![0; u32::from_be_bytes(len) as usize];
            c.read_exact(&mut body).unwrap();
            assert_eq!(decrypt(&body), SYSINFO.as_bytes());
            let reply = encrypt(state.lock().unwrap().to_string().as_bytes());
            let mut frame = (reply.len() as u32).to_be_bytes().to_vec();
            frame.extend(reply);
            c.write_all(&frame).unwrap();
        }
    });
    port
}

#[test]
fn xor_round_trip() {
    let c = encrypt(SYSINFO.as_bytes());
    assert_eq!(c[0], 171 ^ b'{');
    assert_eq!(decrypt(&c), SYSINFO.as_bytes());
}

#[test]
fn discovery_on_both_ports() {
    let old = responder(|q| {
        if decrypt(q) == SYSINFO.as_bytes() {
            vec![
                encrypt(plug(true).to_string().as_bytes()),
                encrypt(bulb().to_string().as_bytes()),
            ]
        } else {
            vec![]
        }
    });
    let new = responder(|q| {
        if q == NEW_QUERY {
            vec![klap_answer(), b"basura".to_vec()]
        } else {
            vec![]
        }
    });
    let found = discover(&[old], &[new], Duration::from_millis(300)).unwrap();
    assert_eq!(found.len(), 3, "{found:?}");
    let p = found
        .iter()
        .find(|f| f.model.as_deref() == Some("HS100(US)"))
        .unwrap();
    assert_eq!(p.firmware.as_deref(), Some("1.5.6 Build 191125 Rel.135831"));
    assert!(p.legacy() && !p.needs_klap());
    let k = found
        .iter()
        .find(|f| f.model.as_deref() == Some("KP125M(US)"))
        .unwrap();
    assert!(k.needs_klap() && !k.legacy());
    let f = &fixtures(k)[0];
    assert_eq!(f.id, "kasa:a1b2c3d4e5f60718293a4b5c6d7e8f90");
    assert!(!f.reachable);
    assert_eq!(f.to_json()["needs_klap"], true);
}

#[test]
fn one_device_on_both_ports_is_one() {
    let from = "127.0.0.1".parse().unwrap();
    let mut a = parse_answer(&encrypt(plug(true).to_string().as_bytes()), from).unwrap();
    let mut b = parse_answer(&klap_answer(), from).unwrap();
    b.mac = a.mac.clone();
    a.firmware = Some("1.0".into());
    let merged = nu9ve_kasa::merge(vec![b, a]);
    assert_eq!(merged.len(), 1);
    assert_eq!(
        merged[0].device_id,
        "8006A1B2C3D4E5F60718293A4B5C6D7E8F901234"
    );
    assert!(merged[0].needs_klap());
}

#[test]
fn reading_plugs_bulbs_and_strips() {
    let from = "127.0.0.1".parse().unwrap();
    let b = parse_answer(&encrypt(bulb().to_string().as_bytes()), from).unwrap();
    let f = &fixtures(&b)[0];
    assert_eq!(
        f.capabilities,
        [
            Capability::On,
            Capability::Brightness,
            Capability::Color,
            Capability::Temperature
        ]
    );
    assert_eq!(f.state.on, Some(true));
    assert_eq!(f.state.brightness, Some(70.0));
    let [x, y] = f.state.xy.unwrap();
    assert!(
        (x - 0.64).abs() < 0.01 && (y - 0.33).abs() < 0.01,
        "red: {x} {y}"
    );
    let s = parse_answer(&encrypt(strip().to_string().as_bytes()), from).unwrap();
    let outlets = fixtures(&s);
    assert_eq!(outlets.len(), 2);
    assert_eq!(
        outlets[0].id,
        "kasa:800600000000000000000000000000000000000300"
    );
    assert_eq!(
        (outlets[0].name.as_str(), outlets[0].state.on),
        ("Monitor", Some(true))
    );
    assert_eq!(outlets[1].state.on, Some(false));
    assert_eq!(hs_to_xy(0.0, 0.0), [0.3127, 0.329]);
}

#[test]
fn the_protocol_reads_and_polls() {
    let state = Arc::new(Mutex::new(plug(false)));
    let port = tcp(state.clone());
    let from = "127.0.0.1".parse().unwrap();
    let found = parse_answer(&encrypt(plug(false).to_string().as_bytes()), from).unwrap();
    let klap = parse_answer(&klap_answer(), from).unwrap();
    let mut kasa = KasaDevices::new(vec![found, klap], port);
    kasa.poll = Duration::from_millis(100);
    let snap = kasa.snapshot().unwrap();
    assert_eq!(snap.fixtures.len(), 2);
    assert_eq!(snap.fixtures[0].state.on, Some(false));
    assert!(snap.fixtures[0].reachable);
    assert_eq!(snap.fixtures[0].capabilities, [Capability::Switch]);
    // Someone turns it on with the Kasa app; the next read sees it.
    *state.lock().unwrap() = plug(true);
    let ups = kasa.updates(Duration::from_millis(500)).unwrap();
    assert_eq!(
        ups,
        [Update::State {
            fixture: "kasa:8006A1B2C3D4E5F60718293A4B5C6D7E8F901234".into(),
            state: State {
                on: Some(true),
                ..State::default()
            },
            reachable: None
        }]
    );
    let change = Change {
        target: Target::Fixture(snap.fixtures[0].id.clone()),
        state: State::default(),
        transition_ms: 0,
    };
    assert_eq!(kasa.apply(&change).unwrap_err().code, "unsupported");
}
