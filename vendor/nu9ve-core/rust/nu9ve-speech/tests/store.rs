//! The store against a server on this machine, and the audio of any recording. No network.

use nu9ve_speech::catalog::{File, Item};
use nu9ve_speech::store::Store;
use nu9ve_speech::{Cancel, audio};
use std::io::{Read, Write};
use std::net::TcpListener;
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// Serves `body` on every path, with ranges, and keeps the heads of the requests. `slow` stops halfway.
fn serve(body: Vec<u8>, slow: bool) -> (String, Arc<Mutex<Vec<String>>>) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let base = format!("http://{}", listener.local_addr().unwrap());
    let heads = Arc::new(Mutex::new(Vec::new()));
    let kept = heads.clone();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let mut stream = stream.unwrap();
            let mut head = Vec::new();
            let mut byte = [0];
            while !head.ends_with(b"\r\n\r\n") && stream.read(&mut byte).unwrap_or(0) == 1 {
                head.push(byte[0]);
            }
            let head = String::from_utf8_lossy(&head).to_ascii_lowercase();
            let from: usize = head
                .split_once("range: bytes=")
                .and_then(|(_, r)| r.split_once('-')?.0.parse().ok())
                .unwrap_or(0);
            kept.lock().unwrap().push(head);
            let status = if from > 0 {
                "206 Partial Content"
            } else {
                "200 OK"
            };
            let _ = write!(
                stream,
                "HTTP/1.1 {status}\r\nContent-Length: {}\r\nContent-Range: bytes {from}-{}/{}\r\nConnection: close\r\n\r\n",
                body.len() - from,
                body.len() - 1,
                body.len()
            );
            if slow {
                let _ = stream.write_all(&body[from..body.len() / 2]);
                std::thread::sleep(Duration::from_secs(20));
            } else {
                let _ = stream.write_all(&body[from..]);
            }
        }
    });
    (base, heads)
}

fn item(base: &str, body: &[u8]) -> Item {
    Item {
        id: "test-model".into(),
        revision: "r1".into(),
        files: vec![File {
            path: "weights.bin".into(),
            url: format!("{base}/weights.bin"),
            bytes: body.len() as u64,
            sha256: nu9ve_json::sha256_hex(body),
        }],
        archive: false,
    }
}

fn body() -> Vec<u8> {
    (0..300_000_u32).map(|i| (i % 251) as u8).collect()
}

#[test]
fn a_model_comes_in_once_and_goes() {
    let folder = tempfile::tempdir().unwrap();
    let store = Store::new(folder.path().join("modelos ñ"));
    let (base, heads) = serve(body(), false);
    let item = item(&base, &body());
    assert_eq!(store.installed(&item), None);
    let mut last = 0;
    let at = store
        .install(&item, &Cancel::default(), &mut |n| {
            assert!(n >= last);
            last = n;
        })
        .unwrap();
    assert_eq!(last, item.bytes());
    assert_eq!(std::fs::read(at.join("weights.bin")).unwrap(), body());
    assert_eq!(store.installed(&item).as_deref(), Some(&*at));
    store
        .install(&item, &Cancel::default(), &mut |_| ())
        .unwrap();
    assert_eq!(heads.lock().unwrap().len(), 1);
    // One that lost its weights is not installed.
    std::fs::write(at.join("weights.bin"), b"short").unwrap();
    assert_eq!(store.installed(&item), None);
    assert!(store.remove(&item).unwrap());
    assert!(!store.remove(&item).unwrap());
    assert_eq!(std::fs::read_dir(store.root()).unwrap().count(), 0);
}

/// An antivirus or a cleaner takes programs away and leaves the rest: it is not installed, and it comes in again.
#[test]
fn a_program_that_went_missing_comes_in_again() {
    let folder = tempfile::tempdir().unwrap();
    let packed = folder.path().join("packed");
    std::fs::create_dir_all(packed.join("bin")).unwrap();
    let name = format!("tool{}", std::env::consts::EXE_SUFFIX);
    std::fs::write(packed.join("bin").join(&name), b"program").unwrap();
    std::fs::write(packed.join("bin/library"), b"library").unwrap();
    // The one of the system: another `tar` in the path takes `C:` for a machine.
    let tar = if cfg!(windows) {
        std::path::PathBuf::from(std::env::var_os("SystemRoot").unwrap()).join("System32/tar.exe")
    } else {
        "tar".into()
    };
    let done = std::process::Command::new(tar)
        .args(["-czf", "tool.tar.gz", "bin"])
        .current_dir(&packed)
        .status()
        .unwrap();
    assert!(done.success());
    let body = std::fs::read(packed.join("tool.tar.gz")).unwrap();
    let (base, heads) = serve(body.clone(), false);
    let mut item = item(&base, &body);
    item.files[0].path = "tool.tar.gz".into();
    item.archive = true;
    let store = Store::new(folder.path().join("models"));
    let install = || {
        store
            .install(&item, &Cancel::default(), &mut |_| ())
            .unwrap()
    };
    let inside = install().join("bin");
    install();
    assert_eq!(heads.lock().unwrap().len(), 1);
    for (times, gone) in [(2, name.as_str()), (3, "library")] {
        std::fs::remove_file(inside.join(gone)).unwrap();
        assert!(store.installed(&item).is_none());
        assert!(store.program(&item, "tool").is_none());
        install();
        assert_eq!(heads.lock().unwrap().len(), times);
        assert!(store.program(&item, "tool").is_some());
    }
}

#[test]
fn a_download_goes_on_and_another_file_never_comes_in() {
    let folder = tempfile::tempdir().unwrap();
    let store = Store::new(folder.path().into());
    let (base, heads) = serve(body(), false);
    let good = item(&base, &body());
    let partial = folder.path().join(".test-model@r1.partial");
    std::fs::create_dir_all(&partial).unwrap();
    std::fs::write(partial.join("weights.bin"), &body()[..100_000]).unwrap();
    store
        .install(&good, &Cancel::default(), &mut |_| ())
        .unwrap();
    assert!(heads.lock().unwrap()[0].contains("range: bytes=100000-"));
    store.remove(&good).unwrap();

    let mut other = good.clone();
    other.files[0].sha256 = "0".repeat(64);
    let failed = store
        .install(&other, &Cancel::default(), &mut |_| ())
        .unwrap_err();
    assert_eq!(failed.code, "download_mismatch");
    assert!(!partial.join("weights.bin").exists());
    assert_eq!(store.installed(&other), None);
}

#[test]
fn a_download_is_cancelled_and_a_server_that_is_not_there_fails() {
    let folder = tempfile::tempdir().unwrap();
    let store = Store::new(folder.path().into());
    let (base, _) = serve(body(), true);
    let cancel = Cancel::default();
    let from_outside = cancel.clone();
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_millis(500));
        from_outside.cancel();
    });
    let started = std::time::Instant::now();
    let failed = store
        .install(&item(&base, &body()), &cancel, &mut |_| ())
        .unwrap_err();
    assert_eq!(failed.code, "cancelled");
    assert!(started.elapsed() < Duration::from_secs(10));
    store.forget_partial(&item(&base, &body())).unwrap();
    assert_eq!(std::fs::read_dir(folder.path()).unwrap().count(), 0);
}

#[test]
fn a_recording_of_any_rate_is_what_a_model_hears() {
    let folder = tempfile::tempdir().unwrap();
    let (from, to) = (folder.path().join("a.wav"), folder.path().join("b.wav"));
    // Two channels of 24 bits at 48 kHz, half a second, after a chunk nobody asked for.
    let mut data = Vec::new();
    for i in 0..24_000 {
        let value = (f64::from(i) * 440.0 * std::f64::consts::TAU / 48_000.0).sin() * 0.5;
        let bytes = ((value * 8_388_607.0) as i32).to_le_bytes();
        data.extend_from_slice(&bytes[..3]);
        data.extend_from_slice(&bytes[..3]);
    }
    let mut wav = b"RIFF\0\0\0\0WAVELIST\x03\0\0\0abc\0fmt \x10\0\0\0\x01\0\x02\0".to_vec();
    wav.extend(48_000_u32.to_le_bytes());
    wav.extend(288_000_u32.to_le_bytes());
    wav.extend([6, 0, 24, 0]);
    wav.extend(b"data");
    wav.extend((data.len() as u32).to_le_bytes());
    wav.extend(data);
    std::fs::write(&from, wav).unwrap();
    assert_eq!(audio::prepare(&from, &to, &Cancel::default()).unwrap(), 0.5);
    let made = std::fs::read(&to).unwrap();
    assert_eq!(made.len(), 44 + 16_000);
    let peak = made[44..]
        .as_chunks::<2>()
        .0
        .iter()
        .map(|b| i16::from_le_bytes(*b).unsigned_abs())
        .max();
    assert!((16_300..16_450).contains(&peak.unwrap()), "{peak:?}");

    std::fs::write(&from, b"nothing that sounds").unwrap();
    let failed = audio::prepare(&from, &to, &Cancel::default()).unwrap_err();
    assert_eq!(failed.code, "bad_audio");
    let failed = audio::prepare(&folder.path().join("gone"), &to, &Cancel::default()).unwrap_err();
    assert_eq!(failed.code, "no_audio");
}

/// By hand: `NU9VE_TEST_AUDIO` is a recording that is not a WAV, and beside it the same one as `.wav`.
#[test]
#[ignore = "needs a recording"]
fn a_compressed_recording_is_the_same_one() {
    let from = std::path::PathBuf::from(std::env::var_os("NU9VE_TEST_AUDIO").unwrap());
    let folder = tempfile::tempdir().unwrap();
    let (a, b) = (folder.path().join("a.wav"), folder.path().join("b.wav"));
    let compressed = audio::prepare(&from, &a, &Cancel::default()).unwrap();
    let whole = audio::prepare(&from.with_extension("wav"), &b, &Cancel::default()).unwrap();
    assert!((compressed - whole).abs() < 0.2, "{compressed} {whole}");
    let samples = |path| -> Vec<f64> {
        std::fs::read(path).unwrap()[44..]
            .as_chunks::<2>()
            .0
            .iter()
            .map(|s| f64::from(i16::from_le_bytes(*s)))
            .collect()
    };
    let (a, b) = (samples(&a), samples(&b));
    // An encoder may add silence at the start: the best place says how alike they are.
    let like = |shift: usize| {
        let pairs = || a[shift..].iter().zip(&b);
        let power = |v: f64| v * v;
        let (x, y): (f64, f64) =
            pairs().fold((0.0, 0.0), |s, (x, y)| (s.0 + power(*x), s.1 + power(*y)));
        pairs().map(|(x, y)| x * y).sum::<f64>() / (x * y).sqrt()
    };
    let (best, shift) = (0..2_400)
        .map(|s| (like(s), s))
        .max_by(|a, b| a.0.total_cmp(&b.0))
        .unwrap();
    println!("{compressed:.3} s and {whole:.3} s, {best:.4} alike at {shift}");
    assert!(best > 0.95, "{best} at {shift}");
}
