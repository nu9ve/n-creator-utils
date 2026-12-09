//! Writing Kasa devices of the old protocol, and finding them on two networks, against doubles on
//! 127.0.0.1: a strip (KP303) whose outlets are written with `context.child_ids`, a color bulb (KL125)
//! with `transition_light_state`, and a Deco node that answers on 20002 and is not a fixture. Never the
//! person's devices.

use nu9ve_kasa::{
    Asking, KasaDevices, NEW_QUERY, SYSINFO, command, decrypt, discover_from, encrypt, fixtures,
    hs_to_xy, parse_answer, xy_to_hs,
};
use nu9ve_lights::{Change, Protocol, State, Target, Update};
use serde_json::{Value, json};
use std::io::{Read, Write};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, TcpListener, UdpSocket};
use std::sync::{Arc, Mutex};
use std::time::Duration;

const STRIP: &str = "8006A1B2C3D4E5F60718293A4B5C6D7E8F9012AB";
const BULB: &str = "8012C0FFEE00000000000000000000000000CAFE";

fn kp303() -> Value {
    json!({"sw_ver": "1.0.21 Build 221125 Rel.092759", "model": "KP303(US)", "deviceId": STRIP,
        "alias": "Regleta", "mic_type": "IOT.SMARTPLUGSWITCH", "mac": "50:C7:BF:00:00:10",
        "children": [{"id": "00", "state": 1, "alias": "izq"}, {"id": "01", "state": 1, "alias": "centro"},
                     {"id": "02", "state": 0, "alias": "der"}]})
}

fn kl125() -> Value {
    json!({"sw_ver": "1.0.5 Build 230613 Rel.151643", "model": "KL125(US)", "deviceId": BULB,
        "alias": "cafe", "mic_type": "IOT.SMARTBULB", "mic_mac": "5C628B000011",
        "is_dimmable": 1, "is_color": 1, "is_variable_color_temp": 1,
        "light_state": {"on_off": 1, "mode": "normal", "hue": 0, "saturation": 0, "color_temp": 2700, "brightness": 40}})
}

fn deco_answer() -> Vec<u8> {
    let mut out = vec![2, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    out.extend(json!({"error_code": 0, "result": {"device_id": "d3c0d3c0d3c0d3c0d3c0d3c0d3c0d3c0", "device_type": "HOMEWIFISYSTEM",
        "device_model": "M4R", "ip": "127.0.0.1", "mac": "AA-BB-CC-00-00-99",
        "mgt_encrypt_schm": {"is_support_https": true, "encrypt_type": "AES", "http_port": 80, "lv": 2}}}).to_string().into_bytes());
    out
}

fn answer_with(sysinfo: Value) -> impl Fn(&[u8]) -> Vec<Vec<u8>> + Send + 'static {
    move |q| {
        if decrypt(q) == SYSINFO.as_bytes() {
            vec![encrypt(
                json!({"system": {"get_sysinfo": sysinfo}})
                    .to_string()
                    .as_bytes(),
            )]
        } else if q == NEW_QUERY {
            vec![deco_answer()]
        } else {
            vec![]
        }
    }
}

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

/// A device of the old protocol on TCP: answers `get_sysinfo` with what it holds, applies
/// `set_relay_state` (to its outlets with `context.child_ids`) and `transition_light_state`, and keeps
/// every request it got.
struct Device {
    sysinfo: Arc<Mutex<Value>>,
    got: Arc<Mutex<Vec<Value>>>,
    port: u16,
}

fn handle(sysinfo: &mut Value, req: &Value) -> Value {
    if req["system"]["get_sysinfo"].is_object() {
        return json!({"system": {"get_sysinfo": sysinfo.clone()}});
    }
    if let Some(set) = req["system"]["set_relay_state"].as_object() {
        let on = set["state"].clone();
        let Some(ids) = req["context"]["child_ids"].as_array() else {
            sysinfo["relay_state"] = on;
            return json!({"system": {"set_relay_state": {"err_code": 0}}});
        };
        let device = sysinfo["deviceId"].as_str().unwrap_or("").to_owned();
        for id in ids {
            let Some(c) = sysinfo["children"].as_array_mut().and_then(|cs| {
                cs.iter_mut().find(|c| {
                    format!("{device}{}", c["id"].as_str().unwrap()) == id.as_str().unwrap()
                })
            }) else {
                return json!({"system": {"set_relay_state": {"err_code": -14, "err_msg": "entry not exist"}}});
            };
            c["state"] = on.clone();
        }
        return json!({"system": {"set_relay_state": {"err_code": 0}}});
    }
    let service = "smartlife.iot.smartbulb.lightingservice";
    if let Some(t) = req[service]["transition_light_state"].as_object() {
        let ls = &mut sysinfo["light_state"];
        for k in ["on_off", "brightness", "hue", "saturation", "color_temp"] {
            if let Some(v) = t.get(k) {
                ls[k] = v.clone();
            }
        }
        let mut out = ls.clone();
        out["err_code"] = json!(0);
        return json!({service: {"transition_light_state": out}});
    }
    json!({"system": {"err_code": -1, "err_msg": "module not support"}})
}

fn device(sysinfo: Value) -> Device {
    let l = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let port = l.local_addr().unwrap().port();
    let state = Arc::new(Mutex::new(sysinfo));
    let got = Arc::new(Mutex::new(Vec::new()));
    let (s, g) = (state.clone(), got.clone());
    std::thread::spawn(move || {
        for mut c in l.incoming().flatten() {
            let mut len = [0u8; 4];
            c.read_exact(&mut len).unwrap();
            let mut body = vec![0; u32::from_be_bytes(len) as usize];
            c.read_exact(&mut body).unwrap();
            let req: Value = serde_json::from_slice(&decrypt(&body)).unwrap();
            g.lock().unwrap().push(req.clone());
            let reply = handle(&mut s.lock().unwrap(), &req);
            let reply = encrypt(reply.to_string().as_bytes());
            let mut frame = (reply.len() as u32).to_be_bytes().to_vec();
            frame.extend(reply);
            c.write_all(&frame).unwrap();
        }
    });
    Device {
        sysinfo: state,
        got,
        port,
    }
}

fn found(sysinfo: &Value) -> nu9ve_kasa::Found {
    let bytes = encrypt(
        json!({"system": {"get_sysinfo": sysinfo}})
            .to_string()
            .as_bytes(),
    );
    parse_answer(&bytes, IpAddr::V4(Ipv4Addr::LOCALHOST)).unwrap()
}

#[test]
fn an_interface_asks_its_own_broadcast_and_the_limited_one() {
    let a = Asking::interface(
        Ipv4Addr::new(192, 168, 68, 57),
        Ipv4Addr::new(192, 168, 68, 255),
    );
    assert_eq!(a.local, Ipv4Addr::new(192, 168, 68, 57));
    assert_eq!(
        a.old,
        [
            "192.168.68.255:9999".parse::<SocketAddr>().unwrap(),
            "255.255.255.255:9999".parse().unwrap()
        ]
    );
    assert_eq!(
        a.new,
        [
            "192.168.68.255:20002".parse::<SocketAddr>().unwrap(),
            "255.255.255.255:20002".parse().unwrap(),
            "192.168.68.255:20004".parse().unwrap(),
            "255.255.255.255:20004".parse().unwrap()
        ]
    );
}

#[test]
fn discovery_on_two_networks_finds_both_and_not_the_deco() {
    // One responder per «network»: the strip on one, the bulb and a Deco node on the other.
    let first = responder(answer_with(kp303()));
    let second = responder(answer_with(kl125()));
    let askings = [
        Asking {
            local: Ipv4Addr::LOCALHOST,
            old: vec![first],
            new: vec![],
        },
        Asking {
            local: Ipv4Addr::LOCALHOST,
            old: vec![second],
            new: vec![second],
        },
        // An interface that cannot send does not hide the others.
        Asking {
            local: Ipv4Addr::LOCALHOST,
            old: vec!["0.0.0.0:0".parse().unwrap()],
            new: vec![],
        },
    ];
    let found = discover_from(&askings, Duration::from_millis(300)).unwrap();
    let mut ids: Vec<&str> = found.iter().map(|f| f.device_id.as_str()).collect();
    ids.sort();
    assert_eq!(ids, [STRIP, BULB], "{found:?}");
    assert!(found.iter().all(|f| f.legacy()));
    // The Deco alone is not a device either.
    let from = IpAddr::V4(Ipv4Addr::LOCALHOST);
    assert!(parse_answer(&deco_answer(), from).is_none());
}

#[test]
fn the_commands_of_plugs_outlets_and_bulbs() {
    let strip = found(&kp303());
    let on = |on| State {
        on: Some(on),
        ..State::default()
    };
    let outlet = format!("{STRIP}00");
    assert_eq!(
        command(&strip, &outlet, &on(false), 0).unwrap(),
        json!({"context": {"child_ids": [outlet]}, "system": {"set_relay_state": {"state": 0}}})
    );
    assert_eq!(
        command(&strip, &format!("{STRIP}09"), &on(false), 0)
            .unwrap_err()
            .code,
        "not_found"
    );
    let bulb = found(&kl125());
    let svc = "smartlife.iot.smartbulb.lightingservice";
    assert_eq!(
        command(&bulb, BULB, &on(false), 300).unwrap(),
        json!({svc: {"transition_light_state": {"on_off": 0, "transition_period": 300, "ignore_default": 1}}})
    );
    // Temperature in mirek → kelvin within what a KL125 shows (2500–6500).
    let warm = State {
        on: Some(true),
        brightness: Some(80.0),
        mirek: Some(500),
        ..State::default()
    };
    assert_eq!(
        command(&bulb, BULB, &warm, 3000).unwrap(),
        json!({svc: {"transition_light_state": {"on_off": 1, "brightness": 80, "color_temp": 2500,
            "transition_period": 3000, "ignore_default": 1}}})
    );
    // Color in xy → hue and saturation, with color_temp 0.
    let red = State {
        xy: Some(hs_to_xy(0.0, 100.0)),
        ..State::default()
    };
    assert_eq!(
        command(&bulb, BULB, &red, 0).unwrap()[svc]["transition_light_state"],
        json!({"on_off": 1, "brightness": 40, "color_temp": 0, "hue": 0, "saturation": 100, "transition_period": 0, "ignore_default": 1})
    );
    // A KLAP device is never written.
    let mut klap = found(&kp303());
    klap.encryption = Some("KLAP".into());
    assert_eq!(
        command(&klap, &outlet, &on(true), 0).unwrap_err().code,
        "needs_klap"
    );
    assert_eq!(fixtures(&klap)[0].to_json()["writable"], false);
}

#[test]
fn bulb_color_and_temperature_use_the_saved_level_when_turning_on() {
    let svc = "smartlife.iot.smartbulb.lightingservice";
    let mut off = kl125();
    off["light_state"] = json!({"on_off": 0, "brightness": 1, "dft_on_state": {"brightness": 65}});
    let color = State {
        on: Some(true),
        xy: Some(hs_to_xy(120.0, 100.0)),
        ..State::default()
    };
    let temperature = State {
        on: Some(true),
        mirek: Some(300),
        ..State::default()
    };
    for state in [color.clone(), temperature] {
        let request = command(&found(&off), BULB, &state, 300).unwrap();
        let light = &request[svc]["transition_light_state"];
        assert_eq!(light["on_off"], 1);
        assert_eq!(light["brightness"], 65);
        assert_eq!(light["ignore_default"], 1);
    }
    let explicit = State {
        brightness: Some(25.0),
        ..color.clone()
    };
    let request = command(&found(&off), BULB, &explicit, 300).unwrap();
    assert_eq!(request[svc]["transition_light_state"]["brightness"], 25);

    off["light_state"]["dft_on_state"] = Value::Null;
    let request = command(&found(&off), BULB, &color, 300).unwrap();
    assert_eq!(request[svc]["transition_light_state"]["brightness"], 50);

    let power = State {
        on: Some(true),
        ..State::default()
    };
    let request = command(&found(&off), BULB, &power, 300).unwrap();
    let light = &request[svc]["transition_light_state"];
    assert_eq!(light["ignore_default"], 0);
    assert!(light.get("brightness").is_none());
}

#[test]
fn xy_and_hue_saturation_go_both_ways() {
    for (h, s) in [
        (0.0, 100.0),
        (120.0, 100.0),
        (240.0, 100.0),
        (30.0, 60.0),
        (300.0, 40.0),
    ] {
        let (h2, s2) = xy_to_hs(hs_to_xy(h, s));
        let dh = (f64::from(h2) - h)
            .abs()
            .min(360.0 - (f64::from(h2) - h).abs());
        assert!(
            dh <= 2.0 && (f64::from(s2) - s).abs() <= 2.0,
            "{h} {s} → {h2} {s2}"
        );
    }
}

#[test]
fn writing_an_outlet_then_reading_it_back() {
    let d = device(kp303());
    let mut kasa = KasaDevices::new(vec![found(&kp303())], d.port);
    let snap = kasa.snapshot().unwrap();
    assert_eq!(snap.fixtures.len(), 3);
    let izq = format!("kasa:{STRIP}00");
    let target = Target::Fixture(izq.clone());
    kasa.apply(&Change {
        target: target.clone(),
        state: State {
            on: Some(false),
            ..State::default()
        },
        transition_ms: 300,
    })
    .unwrap();
    let sent = d.got.lock().unwrap().last().cloned().unwrap();
    assert_eq!(
        sent,
        json!({"context": {"child_ids": [format!("{STRIP}00")]}, "system": {"set_relay_state": {"state": 0}}})
    );
    assert_eq!(d.sysinfo.lock().unwrap()["children"][0]["state"], 0);
    // The read back reports every outlet of the strip as the device says.
    let ups = kasa.confirm(&target).unwrap();
    assert_eq!(ups.len(), 3);
    assert_eq!(
        ups[0],
        Update::State {
            fixture: izq,
            state: State {
                on: Some(false),
                ..State::default()
            },
            reachable: Some(true)
        }
    );
}

#[test]
fn writing_a_bulb_then_reading_it_back() {
    let d = device(kl125());
    let mut kasa = KasaDevices::new(vec![found(&kl125())], d.port);
    kasa.snapshot().unwrap();
    let target = Target::Fixture(format!("kasa:{BULB}"));
    kasa.apply(&Change {
        target: target.clone(),
        state: State {
            brightness: Some(75.0),
            mirek: Some(250),
            ..State::default()
        },
        transition_ms: 1000,
    })
    .unwrap();
    let ls = d.sysinfo.lock().unwrap()["light_state"].clone();
    assert_eq!(
        (ls["brightness"].clone(), ls["color_temp"].clone()),
        (json!(75), json!(4000))
    );
    let ups = kasa.confirm(&target).unwrap();
    assert_eq!(
        ups,
        [Update::State {
            fixture: format!("kasa:{BULB}"),
            state: State {
                on: Some(true),
                brightness: Some(75.0),
                mirek: Some(250),
                xy: None
            },
            reachable: Some(true)
        }]
    );
}

#[test]
fn a_refusal_is_rejected_and_a_silent_device_unreachable() {
    let d = device(kp303());
    // The strip says it has no outlet 05: the device's own refusal, not a network failure.
    let mut info = kp303();
    info["children"][2]["id"] = json!("05");
    let mut kasa = KasaDevices::new(vec![found(&info)], d.port);
    let e = kasa
        .apply(&Change {
            target: Target::Fixture(format!("kasa:{STRIP}05")),
            state: State {
                on: Some(true),
                ..State::default()
            },
            transition_ms: 0,
        })
        .unwrap_err();
    assert_eq!(e.code, "rejected", "{e}");
    // Nobody listens on that port: unreachable, which the agent retries.
    let closed = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let port = closed.local_addr().unwrap().port();
    drop(closed);
    let mut gone = KasaDevices::new(vec![found(&kp303())], port);
    let e = gone
        .apply(&Change {
            target: Target::Fixture(format!("kasa:{STRIP}00")),
            state: State {
                on: Some(true),
                ..State::default()
            },
            transition_ms: 0,
        })
        .unwrap_err();
    assert_eq!(e.code, "unreachable");
}
