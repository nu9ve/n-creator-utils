//! CoreMIDI end to end with a virtual controller: it appears and goes away by notifications (nothing
//! polls), its messages arrive with running status expanded, and the lights reach its destination.
#![cfg(target_os = "macos")]

use nu9ve_midi::coremidi::{CoreMidi, VirtualPort, now_ns};
use nu9ve_midi::{MidiSystem, PortEvent};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, mpsc};
use std::time::{Duration, Instant};

/// The tests change the machine's MIDI setup (virtual ports that come and go), and CoreMIDI's listing may
/// miss a source for a moment while another changes: one at a time.
static SERIAL: Mutex<()> = Mutex::new(());

fn serial() -> MutexGuard<'static, ()> {
    SERIAL.lock().unwrap_or_else(|e| e.into_inner())
}

fn next(rx: &mpsc::Receiver<PortEvent>, want: impl Fn(&PortEvent) -> bool) -> PortEvent {
    let deadline = Instant::now() + Duration::from_secs(5);
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        match rx.recv_timeout(left) {
            Ok(event) if want(&event) => return event,
            Ok(_) => continue,
            Err(_) => panic!("no such event within 5 s"),
        }
    }
}

#[test]
fn a_virtual_controller_comes_plays_lights_and_goes() {
    let _serial = serial();
    let (tx, rx) = mpsc::channel();
    let sink = Arc::new(move |e: PortEvent| {
        let _ = tx.send(e);
    });
    let mut midi = CoreMidi::new("nu9ve-midi tests", sink).expect("CoreMIDI client");
    let name = format!("nu9ve-midi test {}", std::process::id());
    let mut pad = VirtualPort::new(&name).expect("virtual controller");

    let came = |e: &PortEvent| matches!(e, PortEvent::Connected { name: n } if *n == name);
    next(&rx, came);
    assert!(midi.sources().contains(&name));
    assert!(
        !midi.is_device(&name),
        "a virtual port another app made is not a device (controller-map §7.5)"
    );

    midi.open(&name).unwrap();
    let before = now_ns();
    // Two notes in one packet, the second with running status; a clock byte is dropped.
    pad.play(&[0x90, 0x0b, 0x7f, 0xf8, 0x0c, 0x01]);
    let message = |e: &PortEvent| matches!(e, PortEvent::Message { .. });
    let PortEvent::Message {
        name: from,
        bytes,
        host_ns,
    } = next(&rx, message)
    else {
        unreachable!()
    };
    assert_eq!((from.as_str(), bytes), (name.as_str(), [0x90, 0x0b, 0x7f]));
    assert!(host_ns >= before && host_ns <= now_ns(), "host clock in ns");
    let PortEvent::Message { bytes, .. } = next(&rx, message) else {
        unreachable!()
    };
    assert_eq!(bytes, [0x90, 0x0c, 0x01]);

    // A SysEx reply comes whole, as its own event, even split over two packets.
    pad.play(&[0xf0, 0x00, 0x20, 0x29]);
    pad.play(&[0x02, 0x10, 0x2f, 0x03, 0xf7]);
    let sysex = |e: &PortEvent| matches!(e, PortEvent::SysEx { .. });
    let PortEvent::SysEx { bytes, .. } = next(&rx, sysex) else {
        unreachable!()
    };
    assert_eq!(
        bytes,
        [0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x2f, 0x03, 0xf7]
    );

    // Lights go to the destination of the same name; a SysEx stays whole.
    let lights = vec![
        vec![0x90, 0x51, 0x15],
        vec![0xf0, 0x00, 0x20, 0x29, 0x02, 0x10, 0x28, 0x51, 0x15, 0xf7],
    ];
    midi.send(&name, &lights).unwrap();
    let deadline = Instant::now() + Duration::from_secs(5);
    while pad.received().len() < 2 && Instant::now() < deadline {
        std::thread::sleep(Duration::from_millis(10));
    }
    assert_eq!(pad.received(), lights);

    pad.unplug();
    let gone = |e: &PortEvent| matches!(e, PortEvent::Disconnected { name: n } if *n == name);
    next(&rx, gone);
    assert!(
        midi.send(&name, &lights).is_err(),
        "a port that went away is closed"
    );
    assert!(midi.open(&name).is_err());
    drop(midi);
}

/// A controller keeps talking (a Launchpad sends pressure all the time) while another port is closed and
/// opened again: the input thread that delivers its packets and the thread that connects a source never
/// wait for each other. Before nu9ve-midi 0.2.1 `open` connected the source holding the lock the input
/// thread needs, and both waited for ever.
#[test]
fn reopening_while_packets_arrive_never_blocks() {
    let _serial = serial();
    let (tx, rx) = mpsc::channel();
    let sink = Arc::new(move |e: PortEvent| {
        let _ = tx.send(e);
    });
    let mut midi = CoreMidi::new("nu9ve-midi tests reopen", sink).expect("CoreMIDI client");
    let pid = std::process::id();
    let (talker, other) = (
        format!("nu9ve-midi talker {pid}"),
        format!("nu9ve-midi other {pid}"),
    );
    let pad = Arc::new(VirtualPort::new(&talker).expect("virtual controller"));
    let _second = VirtualPort::new(&other).expect("second virtual controller");
    for name in [&talker, &other] {
        next(
            &rx,
            |e| matches!(e, PortEvent::Connected { name: n } if n == name),
        );
    }
    midi.open(&talker).unwrap();

    let talking = Arc::new(AtomicBool::new(true));
    let player = {
        let (pad, talking) = (pad.clone(), talking.clone());
        std::thread::spawn(move || {
            while talking.load(Ordering::SeqCst) {
                // Polyphonic pressure, as the Launchpad Pro sends it under a held pad.
                pad.play(&[0xa0, 0x51, 0x40, 0xa0, 0x52, 0x41]);
            }
        })
    };
    let (done_tx, done_rx) = mpsc::channel();
    let opener = std::thread::spawn(move || {
        for _ in 0..300 {
            midi.open(&other).unwrap();
            midi.close(&other);
        }
        let _ = done_tx.send(());
        midi
    });
    let finished = done_rx.recv_timeout(Duration::from_secs(30)).is_ok();
    talking.store(false, Ordering::SeqCst);
    assert!(finished, "open and close blocked while packets arrived");
    player.join().unwrap();
    let midi = opener.join().unwrap();
    // Still alive: a note after all the reopening arrives.
    while rx.try_recv().is_ok() {}
    pad.play(&[0x90, 0x0b, 0x7f]);
    next(
        &rx,
        |e| matches!(e, PortEvent::Message { bytes, .. } if bytes[0] == 0x90),
    );
    drop(midi);
}

/// The agent drops its system when the last app with a map goes and opens another when one comes back.
/// Both are on the process's one client: the second gets its sources and messages like the first.
#[test]
fn a_new_system_after_dropping_one_works_in_the_same_process() {
    let _serial = serial();
    let name = format!("nu9ve-midi again {}", std::process::id());
    let pad = VirtualPort::new(&name).expect("virtual controller");
    for round in 0..3 {
        let (tx, rx) = mpsc::channel();
        let sink = Arc::new(move |e: PortEvent| {
            let _ = tx.send(e);
        });
        let mut midi = CoreMidi::new("nu9ve-midi tests again", sink)
            .unwrap_or_else(|e| panic!("round {round}: {e}"));
        next(
            &rx,
            |e| matches!(e, PortEvent::Connected { name: n } if *n == name),
        );
        midi.open(&name).unwrap();
        pad.play(&[0x90, 0x0b, 0x7f]);
        next(&rx, |e| matches!(e, PortEvent::Message { .. }));
        drop(midi);
    }
}
