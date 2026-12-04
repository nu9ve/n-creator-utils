// Temporal: pone el color (tono 0-359, saturación 100) de focos KL125 por nombre con KasaDevices y relee.
//   cargo run -p nu9ve-kasa --example bulb_once <alias>=<tono> …
use nu9ve_kasa::{Asking, KasaDevices, PORT, discover_from, hs_to_xy};
use nu9ve_lights::{Change, Protocol, State, Target};
use std::time::Duration;
fn main() {
    let a = Asking::interface("192.168.68.108".parse().unwrap(), "192.168.68.255".parse().unwrap());
    let found = discover_from(&[a], Duration::from_secs(3)).unwrap();
    let mut kasa = KasaDevices::new(found, PORT);
    let snap = kasa.snapshot().unwrap();
    for f in &snap.fixtures { println!("visto: {} {}", f.name, f.state.to_json()); }
    for arg in std::env::args().skip(1) {
        let (name, hue) = arg.split_once('=').unwrap();
        let Some(f) = snap.fixtures.iter().find(|f| f.name == name) else { println!("{name}: no está"); continue };
        let t = Target::Fixture(f.id.clone());
        let xy = hs_to_xy(hue.parse().unwrap(), 100.0);
        let r = kasa.apply(&Change { target: t.clone(), state: State { xy: Some(xy), ..State::default() }, transition_ms: 500 });
        println!("{name}: apply {r:?}");
        for u in kasa.confirm(&t).unwrap() { println!("{name}: relectura {u:?}"); }
    }
}
