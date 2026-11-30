//! A manual probe against a real bridge (README «A mano»). The key and the pin go to a file of yours, 0600;
//! the agent keeps them in the keychain instead.
//!
//!   cargo run -p nu9ve-hue --example probe -- discover
//!   cargo run -p nu9ve-hue --example probe -- pair <ip> <bridge id> <file>
//!   cargo run -p nu9ve-hue --example probe -- read <ip> <file>
//!   cargo run -p nu9ve-hue --example probe -- watch <ip> <file>
//!   cargo run -p nu9ve-hue --example probe -- set <ip> <file> <light id> <on|off> [brightness]

use nu9ve_hue::{HueBridge, Paired, http, mdns, pair};
use nu9ve_lights::{Change, Protocol, State, Target};
use serde_json::{Value, json};
use std::net::SocketAddr;
use std::time::Duration;

fn addr(ip: &str) -> SocketAddr {
    format!("{ip}:443").parse().expect("an IP address")
}

fn load(file: &str) -> Paired {
    let v: Value = serde_json::from_slice(&std::fs::read(file).expect("the file of pair")).unwrap();
    Paired {
        bridge_id: v["bridge_id"].as_str().unwrap().into(),
        key: v["key"].as_str().unwrap().into(),
        client_key: None,
        pin: http::pin_from_hex(v["pin"].as_str().unwrap()).unwrap(),
    }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let a: Vec<&str> = args.iter().map(String::as_str).collect();
    match a.as_slice() {
        ["discover"] => {
            for f in mdns::discover(&[mdns::MULTICAST], Duration::from_secs(3)).unwrap() {
                println!(
                    "{} {} {:?} {}:{}",
                    f.bridge_id, f.name, f.model, f.address, f.port
                );
            }
        }
        ["pair", ip, id, file] => match pair(addr(ip), id) {
            Ok(p) => {
                let text =
                    json!({"bridge_id": p.bridge_id, "key": p.key, "pin": http::pin_hex(&p.pin)})
                        .to_string();
                std::fs::write(file, text).unwrap();
                #[cfg(unix)]
                {
                    use std::os::unix::fs::PermissionsExt;
                    std::fs::set_permissions(file, std::fs::Permissions::from_mode(0o600)).unwrap();
                }
                println!("paired; pin {}", http::pin_hex(&p.pin));
            }
            Err(e) => println!("{e}"),
        },
        ["read", ip, file] => {
            let mut hue = HueBridge::new(addr(ip), &load(file));
            let s = hue.snapshot().unwrap();
            for b in &s.bridges {
                println!("{}", b.to_json());
            }
            for f in &s.fixtures {
                println!("{}", f.to_json());
            }
            for g in &s.groups {
                println!("{}", g.to_json());
            }
            for x in &s.scenes {
                println!("{}", x.to_json());
            }
        }
        ["watch", ip, file] => {
            let mut hue = HueBridge::new(addr(ip), &load(file));
            hue.snapshot().unwrap();
            loop {
                match hue.updates(Duration::from_secs(10)) {
                    Ok(ups) => ups.iter().for_each(|u| println!("{u:?}")),
                    Err(e) => println!("{e}"),
                }
            }
        }
        ["set", ip, file, light, onoff, rest @ ..] => {
            let mut hue = HueBridge::new(addr(ip), &load(file));
            let state = State {
                on: Some(*onoff == "on"),
                brightness: rest.first().and_then(|b| b.parse().ok()),
                ..State::default()
            };
            let change = Change {
                target: Target::Fixture((*light).into()),
                state,
                transition_ms: 300,
            };
            println!("{:?}", hue.apply(&change));
        }
        _ => eprintln!(
            "discover | pair <ip> <bridge id> <file> | read <ip> <file> | watch <ip> <file> | set <ip> <file> <light> <on|off> [brightness]"
        ),
    }
}
