//! Any recording as the audio a model listens to: WAV of 16 bits, mono, 16 kHz (§4.1). A WAV is read here; the rest
//! (AAC in `.m4a`, MP3…) by what the system decodes, Media Foundation on Windows and `afconvert` on macOS.

#[cfg(windows)]
mod media_foundation;
mod resample;
mod wav;

use crate::{Cancel, Failure, Result};
use std::fs::File;
use std::io::{BufReader, BufWriter, Read, Seek, SeekFrom, Write};
use std::path::Path;

/// What a model hears.
pub const RATE: u32 = 16_000;

/// Samples of any recording, in order: mono, whatever the rate.
trait Source {
    fn rate(&self) -> u32;
    /// The next ones, appended; false when there are no more.
    fn read(&mut self, into: &mut Vec<f32>) -> Result<bool>;
}

fn bad(e: impl std::fmt::Display) -> Failure {
    Failure::new("bad_audio", e.to_string())
}

/// Writes `to` from the recording `from`, and says how long it is in seconds.
pub fn prepare(from: &Path, to: &Path, cancel: &Cancel) -> Result<f64> {
    let mut file = File::open(from).map_err(|e| Failure::new("no_audio", e.to_string()))?;
    let mut mark = [0; 12];
    let is_wav =
        file.read_exact(&mut mark).is_ok() && &mark[..4] == b"RIFF" && &mark[8..] == b"WAVE";
    if is_wav {
        file.seek(SeekFrom::Start(0)).map_err(bad)?;
        return write(&mut wav::Reader::new(BufReader::new(file))?, to, cancel);
    }
    drop(file);
    decoded(from, to, cancel)
}

#[cfg(windows)]
fn decoded(from: &Path, to: &Path, cancel: &Cancel) -> Result<f64> {
    write(&mut media_foundation::Reader::open(from)?, to, cancel)
}

#[cfg(target_os = "macos")]
fn decoded(from: &Path, to: &Path, cancel: &Cancel) -> Result<f64> {
    // To a WAV as it is, which is then read like any other: one resampler for every system.
    let whole = to.with_extension("decoded.wav");
    let mut child = crate::quiet(Path::new("/usr/bin/afconvert"))
        .args(["-f", "WAVE", "-d", "LEF32"])
        .arg(from)
        .arg(&whole)
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .map_err(bad)?;
    let done = crate::wait(&mut child, cancel, || ()).and_then(|status| {
        if !status.success() {
            return Err(bad("the system does not read this audio"));
        }
        let file = File::open(&whole).map_err(bad)?;
        write(&mut wav::Reader::new(BufReader::new(file))?, to, cancel)
    });
    let _ = std::fs::remove_file(&whole);
    done
}

#[cfg(not(any(windows, target_os = "macos")))]
fn decoded(_: &Path, _: &Path, _: &Cancel) -> Result<f64> {
    Err(bad("only WAV on this system"))
}

fn write(source: &mut dyn Source, to: &Path, cancel: &Cancel) -> Result<f64> {
    let kept = |e: std::io::Error| Failure::new("store_failed", e.to_string());
    let mut out = BufWriter::new(File::create(to).map_err(kept)?);
    // The sizes are written at the end.
    out.write_all(&wav::header(0)).map_err(kept)?;
    let mut resampler = resample::Resampler::new(source.rate())?;
    let (mut block, mut ready) = (Vec::new(), Vec::new());
    let mut count: u64 = 0;
    loop {
        cancel.check()?;
        block.clear();
        let more = source.read(&mut block)?;
        ready.clear();
        resampler.push(&block, !more, &mut ready);
        for sample in &ready {
            let value = (sample.clamp(-1.0, 1.0) * 32767.0).round() as i16;
            out.write_all(&value.to_le_bytes()).map_err(kept)?;
        }
        count += ready.len() as u64;
        if !more {
            break;
        }
    }
    let bytes = u32::try_from(count * 2).map_err(|_| bad("too long"))?;
    out.seek(SeekFrom::Start(0)).map_err(kept)?;
    out.write_all(&wav::header(bytes)).map_err(kept)?;
    out.flush().map_err(kept)?;
    Ok(count as f64 / f64::from(RATE))
}
