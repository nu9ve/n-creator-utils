//! A manual probe of the network's Kasa devices (README «A mano»): what each one is and whether it needs KLAP.
//!
//!   cargo run -p nu9ve-kasa --example probe [<ip local>/<broadcast> …]
//!
//! Without arguments it asks the limited broadcast from the default interface. On a machine on two
//! networks, give each interface: `192.168.68.57/192.168.68.255 192.168.1.20/192.168.1.255`. It only
//! reads: it never writes a device.

use nu9ve_kasa::{Asking, KasaDevices, PORT, broadcast, discover_from};
use nu9ve_lights::Protocol;
use std::net::Ipv4Addr;
use std::time::Duration;

fn main() {
    let mut askings: Vec<Asking> = std::env::args()
        .skip(1)
        .map(|a| {
            let (ip, b) = a.split_once('/').expect("<ip local>/<broadcast>");
            Asking::interface(ip.parse().expect("ip"), b.parse().expect("broadcast"))
        })
        .collect();
    if askings.is_empty() {
        let (old, new) = broadcast();
        askings.push(Asking {
            local: Ipv4Addr::UNSPECIFIED,
            old,
            new,
        });
    }
    let found = discover_from(&askings, Duration::from_secs(3)).unwrap();
    for f in &found {
        println!(
            "{} model={:?} firmware={:?} kind={:?} encryption={:?} needs_klap={} at {}",
            f.device_id,
            f.model,
            f.firmware,
            f.kind,
            f.encryption,
            f.needs_klap(),
            f.address
        );
    }
    let mut kasa = KasaDevices::new(found, PORT);
    for f in kasa.snapshot().unwrap().fixtures {
        println!("{}", f.to_json());
    }
}
