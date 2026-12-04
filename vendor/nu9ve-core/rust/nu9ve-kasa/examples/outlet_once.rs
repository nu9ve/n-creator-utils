// Temporal: pone una salida de la KP303 en on/off con KasaDevices (el código del agente) y la relee.
//   cargo run -p nu9ve-kasa --example outlet_once <alias> <on|off>
use nu9ve_kasa::{Asking, KasaDevices, PORT, discover_from};
use nu9ve_lights::{Change, Protocol, State, Target};
use std::time::Duration;
fn main() {
    let args: Vec<String> = std::env::args().collect();
    let (name, on) = (args[1].clone(), args[2] == "on");
    let a = Asking::interface("192.168.1.213".parse().unwrap(), "192.168.1.255".parse().unwrap());
    let found: Vec<_> = discover_from(&[a], Duration::from_secs(3)).unwrap()
        .into_iter().filter(|f| f.model.as_deref() == Some("KP303(US)")).collect();
    let mut kasa = KasaDevices::new(found, PORT);
    let snap = kasa.snapshot().unwrap();
    let f = snap.fixtures.iter().find(|f| f.name == name).expect("salida");
    println!("antes: {} {} {}", f.name, f.id, f.state.to_json());
    let t = Target::Fixture(f.id.clone());
    let r = kasa.apply(&Change { target: t.clone(), state: State { on: Some(on), ..State::default() }, transition_ms: 0 });
    println!("apply: {r:?}");
    for u in kasa.confirm(&t).unwrap() { println!("relectura: {u:?}"); }
}
