//! §4: one transcription with the command line of whisper.cpp. Asked for a segment per word (`-ml 1 -sow`), it gives
//! words with their time whatever the language; the segments are those of the normal form of the transcript.

use crate::{Cancel, Failure, Result, quiet, wait};
use serde_json::{Value, json};
use std::fs;
use std::io::{BufRead, BufReader};
use std::path::Path;
use std::process::Stdio;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};

pub const PROVIDER: &str = "whisper_cpp";
const INPUT: &str = "audio.wav";
const OUTPUT: &str = "out";

pub struct Request<'a> {
    /// `whisper-cli`.
    pub program: &'a Path,
    pub weights: &'a Path,
    pub model: &'a str,
    pub revision: &'a str,
    /// A private folder of this one transcription, with the audio of [`crate::audio::prepare`] in [`input`].
    pub folder: &'a Path,
    /// Of the audio, in seconds.
    pub duration: f64,
    /// BCP 47, or `None` to detect it.
    pub language: Option<&'a str>,
}

/// Where the audio goes in the folder of a transcription.
pub fn input(folder: &Path) -> std::path::PathBuf {
    folder.join(INPUT)
}

/// `path` as seen from `folder`, when both are in the same disk: the program reads its arguments in the code page of
/// Windows, where the name of a person may not fit.
fn relative(path: &Path, folder: &Path) -> std::path::PathBuf {
    let (path_parts, folder_parts): (Vec<_>, Vec<_>) =
        (path.components().collect(), folder.components().collect());
    let same = path_parts
        .iter()
        .zip(&folder_parts)
        .take_while(|(a, b)| a == b)
        .count();
    if same == 0 {
        return path.to_owned();
    }
    std::iter::repeat_n(std::path::Component::ParentDir, folder_parts.len() - same)
        .chain(path_parts[same..].iter().copied())
        .collect()
}

/// Leaves room for the person: half of the processors, from 1 to 8.
fn threads() -> usize {
    std::thread::available_parallelism()
        .map_or(2, |n| n.get() / 2)
        .clamp(1, 8)
}

/// The transcript, in its normal form. `progress` gets from 0 to 100.
pub fn transcribe(
    request: &Request,
    cancel: &Cancel,
    progress: &mut dyn FnMut(u32),
) -> Result<Value> {
    let failed = |e: String| Failure::new("runner_failed", e);
    // Its own language is the first part: whisper knows no regions.
    let language = request
        .language
        .and_then(|l| l.split('-').next())
        .unwrap_or("auto");
    let mut child = quiet(request.program)
        .current_dir(request.folder)
        .arg("-m")
        .arg(relative(request.weights, request.folder))
        .args([
            "-f", INPUT, "-of", OUTPUT, "-oj", "-ojf", "-ml", "1", "-sow", "-sns", "-pp", "-np",
        ])
        .args(["-l", language, "-t", &threads().to_string()])
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| failed(e.to_string()))?;
    let done = Arc::new(AtomicU32::new(0));
    let last = Arc::new(Mutex::new(String::new()));
    let reader = child.stderr.take().map(|errors| {
        let (done, last) = (done.clone(), last.clone());
        std::thread::spawn(move || {
            for line in BufReader::new(errors)
                .split(b'\n')
                .map_while(std::result::Result::ok)
            {
                let line = String::from_utf8_lossy(&line).trim().to_owned();
                if let Some(percent) = percent(&line) {
                    done.fetch_max(percent, Ordering::Relaxed);
                } else if !line.is_empty()
                    && let Ok(mut last) = last.lock()
                {
                    *last = line.chars().take(300).collect();
                }
            }
        })
    });
    let status = wait(&mut child, cancel, || {
        progress(done.load(Ordering::Relaxed))
    })?;
    if let Some(reader) = reader {
        let _ = reader.join();
    }
    // It leaves with 0 when it could not read the audio: what counts is what it wrote.
    let written = fs::read(request.folder.join(format!("{OUTPUT}.json")));
    let (true, Ok(written)) = (status.success(), written) else {
        let last = last.lock().map(|l| l.clone()).unwrap_or_default();
        return Err(failed(format!("{status}: {last}")));
    };
    progress(100);
    document(&written, request)
}

/// `whisper_print_progress_callback: progress =  25%`
fn percent(line: &str) -> Option<u32> {
    let (_, number) = line.split_once("progress =")?;
    number
        .trim()
        .strip_suffix('%')?
        .trim()
        .parse()
        .ok()
        .filter(|p| *p <= 100)
}

/// What the program wrote, as nu9ve-transcript-v1. A token may be half of a letter, which is not UTF-8 by itself; the
/// words are whole.
fn document(written: &[u8], request: &Request) -> Result<Value> {
    let bad = |what: &str| Failure::new("runner_failed", format!("its answer has no {what}"));
    let answer: Value = serde_json::from_str(&String::from_utf8_lossy(written))
        .map_err(|e| Failure::new("runner_failed", format!("its answer is not JSON: {e}")))?;
    let rows = answer["transcription"]
        .as_array()
        .ok_or_else(|| bad("transcription"))?;
    let mut said = Vec::with_capacity(rows.len());
    for row in rows {
        let time = |end: &str| {
            row["offsets"][end]
                .as_f64()
                .map(|ms| ms / 1000.0)
                .ok_or_else(|| bad("offsets"))
        };
        let piece = row["text"].as_str().ok_or_else(|| bad("text"))?;
        said.push((piece, time("from")?, time("to")?, &row["tokens"]));
    }
    let (mut words, mut events, mut text) = (Vec::new(), Vec::new(), String::new());
    let mut rest = &said[..];
    while let Some((piece, start, end, tokens)) = rest.first() {
        if let Some(count) = sound(rest) {
            let whole: String = rest[..count].iter().map(|r| r.0).collect();
            events.push(json!({"start": start, "end": rest[count - 1].2, "kind": "audio_event", "text": whole.trim()}));
            rest = &rest[count..];
            continue;
        }
        rest = &rest[1..];
        text.push_str(piece);
        let word = piece.trim();
        if word.is_empty() {
            continue;
        }
        let mut entry = json!({"start": start, "end": end, "word": word});
        if let Some(sure) = confidence(tokens) {
            entry["confidence"] = json!(sure);
        }
        words.push(entry);
    }
    let detected = answer["result"]["language"].as_str();
    let language = request.language.or(detected);
    Ok(nu9ve_transcript::normal(&json!({
        "contract": "nu9ve-transcript/1", "language": language, "provider": PROVIDER,
        "model": request.model, "revision": request.revision, "duration": request.duration,
        "text": text.trim(), "words": words, "segments": [], "events": events,
    })))
}

/// How many of the first words are a sound in brackets, `[Música de fondo]` or `(risas)`: what is heard and nobody
/// says. A bracket that does not close soon is somebody talking.
fn sound(words: &[(&str, f64, f64, &Value)]) -> Option<usize> {
    let close = match words.first()?.0.trim().chars().next()? {
        '[' => ']',
        '(' => ')',
        _ => return None,
    };
    let last = words
        .iter()
        .take(8)
        .position(|w| w.0.trim_end().ends_with(close))?;
    Some(last + 1)
}

/// The mean of its tokens, to three decimals; without the marks of time, which are not said.
fn confidence(tokens: &Value) -> Option<f64> {
    let sure: Vec<f64> = tokens
        .as_array()?
        .iter()
        .filter(|t| !t["text"].as_str().is_some_and(|t| t.starts_with("[_")))
        .filter_map(|t| t["p"].as_f64())
        .collect();
    let mean = sure.iter().sum::<f64>() / sure.len() as f64;
    mean.is_finite()
        .then(|| (mean.clamp(0.0, 1.0) * 1000.0).round() / 1000.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(answer: &str) -> Result<Value> {
        document(
            answer.as_bytes(),
            &Request {
                program: Path::new("x"),
                weights: Path::new("x"),
                model: "test",
                revision: "r1",
                folder: Path::new("x"),
                duration: 4.0,
                language: None,
            },
        )
    }

    #[test]
    fn words_sounds_and_language_come_from_its_answer() {
        let v = read(
            r#"{"result":{"language":"es"},"transcription":[
            {"offsets":{"from":0,"to":0},"text":"","tokens":[{"text":"[_BEG_]","p":0.9}]},
            {"offsets":{"from":100,"to":500},"text":" Hola,","tokens":[{"text":" Hola","p":0.9},{"text":",","p":0.7}]},
            {"offsets":{"from":600,"to":900},"text":" amigo.","tokens":[{"text":"[_TT_45]","p":0.1},{"text":" amigo","p":0.5}]},
            {"offsets":{"from":1000,"to":1400},"text":" [Música","tokens":[]},
            {"offsets":{"from":1400,"to":2000},"text":" suave]","tokens":[]},
            {"offsets":{"from":3000,"to":3500},"text":" Adiós.","tokens":[]}]}"#,
        )
        .unwrap();
        assert_eq!(v["language"], "es");
        assert_eq!(v["text"], "Hola, amigo. Adiós.");
        assert_eq!(v["words"].as_array().unwrap().len(), 3);
        assert_eq!(
            v["words"][0],
            json!({"start": 0.1, "end": 0.5, "word": "Hola,", "confidence": 0.8})
        );
        assert_eq!(v["words"][1]["confidence"], 0.5);
        assert!(v["words"][2].get("confidence").is_none());
        assert_eq!(v["events"][0]["text"], "[Música suave]");
        // A pause of two seconds ends a segment.
        assert_eq!(v["segments"].as_array().unwrap().len(), 2);
        assert_eq!(nu9ve_transcript::problem(v.to_string().as_bytes()), None);
    }

    #[test]
    fn a_bracket_that_never_closes_is_said() {
        let row = |t: &str| json!({"offsets": {"from": 0, "to": 100}, "text": t, "tokens": []});
        let rows: Vec<Value> = [" (o", " sea,", " que", " no"].map(row).into();
        let v = read(&json!({"transcription": rows}).to_string()).unwrap();
        assert_eq!(v["text"], "(o sea, que no");
        assert_eq!(v["words"].as_array().unwrap().len(), 4);
    }

    #[test]
    fn silence_is_an_empty_transcript_and_another_answer_an_error() {
        let v = read(r#"{"result":{"language":"es"},"transcription":[]}"#).unwrap();
        assert_eq!(
            (v["text"].as_str(), v["words"].as_array().unwrap().len()),
            (Some(""), 0)
        );
        assert_eq!(read("{}").unwrap_err().code, "runner_failed");
        assert_eq!(read("not json").unwrap_err().code, "runner_failed");
    }

    #[test]
    fn progress_and_paths() {
        assert_eq!(
            percent("whisper_print_progress_callback: progress =  25%"),
            Some(25)
        );
        assert_eq!(percent("progress = 101%"), None);
        assert_eq!(percent("loading"), None);
        let root = std::env::temp_dir();
        assert_eq!(
            relative(&root.join("m").join("a.bin"), &root.join("jobs").join("1")),
            Path::new("..").join("..").join("m").join("a.bin")
        );
    }
}
