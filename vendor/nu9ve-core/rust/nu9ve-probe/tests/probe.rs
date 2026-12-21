//! Running ffprobe. The real one only when it is installed (the test says it skipped otherwise); the
//! errors with small shell scripts standing in for it, on macOS and Linux.

use nu9ve_probe::{
    DEFAULT_ENTRIES, ProbeError, ffprobe_binary, probe, probe_facts, probe_facts_lenient,
};
use std::path::{Path, PathBuf};
#[cfg_attr(not(unix), allow(unused_imports))]
// `Instant`: sólo las pruebas con scripts de Unix.
use std::time::{Duration, Instant};

fn scratch(name: &str) -> PathBuf {
    let dir = std::env::temp_dir().join(format!("nu9ve-probe-{}-{name}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// Half a second of 16-bit mono silence at 8 kHz.
fn write_wav(path: &Path) {
    let rate: u32 = 8_000;
    let data_len: u32 = rate; // 4000 samples × 2 bytes
    let mut bytes = Vec::new();
    bytes.extend_from_slice(b"RIFF");
    bytes.extend_from_slice(&(36 + data_len).to_le_bytes());
    bytes.extend_from_slice(b"WAVEfmt ");
    bytes.extend_from_slice(&16u32.to_le_bytes());
    bytes.extend_from_slice(&1u16.to_le_bytes()); // PCM
    bytes.extend_from_slice(&1u16.to_le_bytes()); // mono
    bytes.extend_from_slice(&rate.to_le_bytes());
    bytes.extend_from_slice(&(rate * 2).to_le_bytes());
    bytes.extend_from_slice(&2u16.to_le_bytes());
    bytes.extend_from_slice(&16u16.to_le_bytes());
    bytes.extend_from_slice(b"data");
    bytes.extend_from_slice(&data_len.to_le_bytes());
    bytes.resize(bytes.len() + data_len as usize, 0);
    std::fs::write(path, bytes).unwrap();
}

#[test]
fn probes_a_wav_with_the_real_ffprobe() {
    let Some(ffprobe) = ffprobe_binary(None, &[]) else {
        eprintln!("skipped: no ffprobe on PATH");
        return;
    };
    let dir = scratch("wav");
    // A name that looks like an option still reads as a file.
    let wav = dir.join("-tone.wav");
    write_wav(&wav);

    let json = probe(&ffprobe, &wav, DEFAULT_ENTRIES, Duration::from_secs(30)).unwrap();
    assert!(json.get("format").is_some(), "{json}");
    let facts = probe_facts(&ffprobe, &wav, Duration::from_secs(30)).unwrap();
    assert!((facts.duration.unwrap() - 0.5).abs() < 1e-3, "{facts:?}");
    assert_eq!(facts.size, Some(8_044));
    assert_eq!(facts.audio.len(), 1);
    let audio = &facts.audio[0];
    assert_eq!(audio.codec.as_deref(), Some("pcm_s16le"));
    assert_eq!((audio.channels, audio.sample_rate), (Some(1), Some(8_000)));
    assert!(facts.video.is_empty());

    // Not media: a loud error with ffprobe's own words, empty facts when lenient.
    let text = dir.join("notes.txt");
    std::fs::write(&text, "not media").unwrap();
    match probe_facts(&ffprobe, &text, Duration::from_secs(30)) {
        Err(ProbeError::Failed {
            code: Some(code),
            stderr_tail,
        }) => {
            assert_ne!(code, 0);
            assert!(!stderr_tail.is_empty());
        }
        other => panic!("expected Failed, got {other:?}"),
    }
    assert!(probe_facts_lenient(Some(&ffprobe), &text, Duration::from_secs(30)).is_empty());
    let _ = std::fs::remove_dir_all(dir);
}

#[test]
fn a_missing_binary_is_not_found() {
    let missing = Path::new("/no/such/ffprobe");
    match probe(
        missing,
        Path::new("a.wav"),
        DEFAULT_ENTRIES,
        Duration::from_secs(1),
    ) {
        Err(error @ ProbeError::NotFound(_)) => assert_eq!(error.code(), "ffprobe_not_found"),
        other => panic!("expected NotFound, got {other:?}"),
    }
    assert!(
        probe_facts_lenient(Some(missing), Path::new("a.wav"), Duration::from_secs(1)).is_empty()
    );
    assert!(probe_facts_lenient(None, Path::new("a.wav"), Duration::from_secs(1)).is_empty());
}

#[cfg(unix)]
mod fake {
    use super::*;
    use nu9ve_probe::sibling_ffprobe;
    use std::os::unix::fs::PermissionsExt;

    fn script(dir: &Path, name: &str, body: &str) -> PathBuf {
        let path = dir.join(name);
        std::fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
        path
    }

    #[test]
    fn errors_are_typed() {
        let dir = scratch("fake");
        let file = Path::new("x.wav");
        let limit = Duration::from_secs(10);

        let failing = script(
            &dir,
            "failing",
            "echo 'x.wav: Invalid data found' >&2; exit 3",
        );
        match probe(&failing, file, DEFAULT_ENTRIES, limit) {
            Err(ProbeError::Failed {
                code: Some(3),
                stderr_tail,
            }) => {
                assert_eq!(stderr_tail, "x.wav: Invalid data found");
            }
            other => panic!("expected Failed, got {other:?}"),
        }

        let garbage = script(&dir, "garbage", "echo 'not json'");
        assert!(matches!(
            probe(&garbage, file, DEFAULT_ENTRIES, limit),
            Err(ProbeError::BadJson(_))
        ));
        let array = script(&dir, "array", "echo '[]'");
        assert!(matches!(
            probe(&array, file, DEFAULT_ENTRIES, limit),
            Err(ProbeError::BadJson(_))
        ));

        // The arguments ffprobe gets, in order.
        let echo = script(
            &dir,
            "echo",
            r#"printf '{"args":['; sep=; for a in "$@"; do printf '%s"%s"' "$sep" "$a"; sep=,; done; printf ']}'"#,
        );
        let json = probe(&echo, file, "format=duration", limit).unwrap();
        assert_eq!(
            json["args"],
            serde_json::json!([
                "-v",
                "error",
                "-show_entries",
                "format=duration",
                "-of",
                "json",
                "-i",
                "file:x.wav"
            ])
        );
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn a_slow_ffprobe_is_killed_at_the_timeout() {
        let dir = scratch("slow");
        let slow = script(&dir, "slow", "exec sleep 30");
        let started = Instant::now();
        let result = probe(
            &slow,
            Path::new("x.wav"),
            DEFAULT_ENTRIES,
            Duration::from_millis(200),
        );
        assert!(matches!(result, Err(ProbeError::Timeout(_))), "{result:?}");
        assert!(started.elapsed() < Duration::from_secs(5));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn preferred_paths_and_siblings() {
        let dir = scratch("paths");
        let ffmpeg = script(&dir, "ffmpeg", "exit 0");
        assert_eq!(sibling_ffprobe(&ffmpeg), None);
        let ffprobe = script(&dir, "ffprobe", "exit 0");
        assert_eq!(sibling_ffprobe(&ffmpeg), Some(ffprobe.clone()));

        // Not executable: skipped.
        let plain = dir.join("plain");
        std::fs::write(&plain, "").unwrap();
        let preferred = [dir.join("missing"), plain, ffprobe.clone()];
        assert_eq!(ffprobe_binary(None, &preferred), Some(ffprobe.clone()));
        assert_eq!(
            ffprobe_binary(Some("/elsewhere/ffprobe".as_ref()), &preferred),
            Some("/elsewhere/ffprobe".into())
        );
        let _ = std::fs::remove_dir_all(dir);
    }
}
