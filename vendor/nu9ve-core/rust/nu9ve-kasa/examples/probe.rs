//! A manual probe of the network's Kasa devices (README «A mano»): what each one is and whether it needs KLAP.
//!
//!   cargo run -p nu9ve-kasa --example probe

use nu9ve_kasa::{KasaDevices, PORT, broadcast, discover};
use nu9ve_lights::Protocol;
use std::time::Duration;

fn main() {
    let (old, new) = broadcast();
    let found = discover(&old, &new, Duration::from_secs(3)).unwrap();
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
