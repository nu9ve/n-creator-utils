//! Answers like `whisper-cli -oj -ojf -ml 1 -sow -pp`, from what the test left beside the model: `tests/speech.rs`
//! compiles it alone with `rustc`, so it uses only `std`. The weights say what it does: `slow` takes a minute, `broken`
//! fails, and anything else writes three words.

use std::fs::{read, write};
use std::process::exit;
use std::time::Duration;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let of = |flag: &str| args.iter().position(|a| a == flag).map(|i| args[i + 1].clone());
    let weights = read(of("-m").unwrap()).unwrap();
    let audio = read(of("-f").unwrap()).unwrap();
    // 16 kHz, mono, 16 bits.
    assert_eq!(&audio[20..36], [1, 0, 1, 0, 0x80, 0x3e, 0, 0, 0, 0x7d, 0, 0, 2, 0, 16, 0]);
    assert!(args.iter().any(|a| a == "-ojf") && args.iter().any(|a| a == "-sow"));
    if weights.starts_with(b"broken") {
        eprintln!("error: failed to initialize whisper context");
        exit(3);
    }
    eprintln!("whisper_print_progress_callback: progress =  40%");
    if weights.starts_with(b"slow") {
        std::thread::sleep(Duration::from_secs(60));
    }
    let language = of("-l").unwrap();
    let row = |from: u32, to: u32, text: &str| {
        format!(
            r#"{{"timestamps":{{}},"offsets":{{"from":{from},"to":{to}}},"text":"{text}","tokens":[{{"text":"{text}","p":0.5}}]}}"#
        )
    };
    let rows = [row(100, 400, " Hola,"), row(500, 700, " ¿qué"), row(700, 900, " tal?")].join(",");
    write(
        format!("{}.json", of("-of").unwrap()),
        format!(r#"{{"result":{{"language":"{language}"}},"transcription":[{rows}]}}"#),
    )
    .unwrap();
}
