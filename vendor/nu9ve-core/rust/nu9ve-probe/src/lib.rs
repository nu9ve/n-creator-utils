//! A media file's metadata with ffprobe.
//!
//! - [`ffprobe_binary`] finds the binary: the app's override, then the paths it prefers, then `PATH`;
//!   [`sibling_ffprobe`] is the ffprobe next to an ffmpeg the app already uses.
//! - [`probe`] runs `ffprobe -v error -show_entries … -of json` on one local file, kills it when the
//!   timeout runs out and answers the raw JSON or a [`ProbeError`].
//! - [`MediaFacts::from_json`] reads that JSON into a typed summary; [`probe_facts`] does both and fails
//!   loudly, [`probe_facts_lenient`] never fails and gives empty facts instead.
//! - The parsing helpers ([`number`], [`fps`], [`ratio`], [`rotation`], [`creation_time_ms`]) are public
//!   so an app reading its own entries reads them the same way.
//!
//! Knows no app: the name of the override variable and the preferred paths come from the caller.

use serde_json::Value;
use std::ffi::{OsStr, OsString};
use std::fmt;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::process::{Command, ExitStatus, Stdio};
use std::thread;
use std::time::{Duration, Instant};

/// Everything [`MediaFacts`] reads, in one `-show_entries` (ffprobe accepts the sections joined by `:`).
pub const DEFAULT_ENTRIES: &str = "format=duration,size,bit_rate\
:stream=index,codec_type,codec_name,channels,sample_rate,duration,width,height,avg_frame_rate,\
sample_aspect_ratio,display_aspect_ratio,rotation\
:stream_tags=rotate,creation_time\
:stream_side_data=rotation\
:stream_disposition=attached_pic\
:format_tags=creation_time";

/// How much of ffprobe's stderr a [`ProbeError::Failed`] keeps, from the end.
pub const STDERR_TAIL_BYTES: usize = 2048;

#[cfg(windows)]
const FFPROBE: &str = "ffprobe.exe";
#[cfg(not(windows))]
const FFPROBE: &str = "ffprobe";

// ---------------------------------------------------------------------------------------------------
// Finding the binary

/// The ffprobe to run, or `None` when there is none.
///
/// 1. `env_override`, the value of the app's own variable (its name is the app's choice): when it is not
///    empty it wins as given, even if it does not exist, so a wrong setting fails loudly instead of
///    silently using another binary. A bare name is looked up on `PATH` when run.
/// 2. The first of `preferred` that is an executable file (a full build the app knows about).
/// 3. `ffprobe` on `PATH`.
pub fn ffprobe_binary(env_override: Option<&OsStr>, preferred: &[PathBuf]) -> Option<PathBuf> {
    if let Some(value) = env_override
        && !value.is_empty()
    {
        return Some(PathBuf::from(value));
    }
    if let Some(found) = preferred.iter().find(|path| is_executable(path)) {
        return Some(found.clone());
    }
    find_in_path(OsStr::new(FFPROBE))
}

/// The ffprobe in the same folder as `ffmpeg`, keeping its extension (`ffmpeg.exe` → `ffprobe.exe`), if it
/// is an executable file. `None` for a bare name without a folder: look that one up with [`ffprobe_binary`].
pub fn sibling_ffprobe(ffmpeg: &Path) -> Option<PathBuf> {
    let parent = ffmpeg
        .parent()
        .filter(|parent| !parent.as_os_str().is_empty())?;
    let mut name = OsString::from("ffprobe");
    if let Some(extension) = ffmpeg.extension() {
        name.push(".");
        name.push(extension);
    }
    let candidate = parent.join(name);
    is_executable(&candidate).then_some(candidate)
}

fn find_in_path(name: &OsStr) -> Option<PathBuf> {
    let path = std::env::var_os("PATH")?;
    std::env::split_paths(&path)
        .filter(|folder| !folder.as_os_str().is_empty())
        .map(|folder| folder.join(name))
        .find(|candidate| is_executable(candidate))
}

#[cfg(unix)]
fn is_executable(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    std::fs::metadata(path)
        .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
}

#[cfg(not(unix))]
fn is_executable(path: &Path) -> bool {
    path.is_file()
}

// ---------------------------------------------------------------------------------------------------
// Running it

/// Why [`probe`] gave no JSON.
#[derive(Debug)]
pub enum ProbeError {
    /// There is no binary at that path (or on `PATH`, for a bare name).
    NotFound(PathBuf),
    /// The binary exists but could not be started or read.
    Io(io::Error),
    /// It ran past the timeout and was killed.
    Timeout(Duration),
    /// It exited with an error; `code` is `None` when a signal ended it.
    Failed {
        code: Option<i32>,
        stderr_tail: String,
    },
    /// It exited well but its stdout is not a JSON object.
    BadJson(String),
}

impl ProbeError {
    /// A stable short code for logs and envelopes.
    pub fn code(&self) -> &'static str {
        match self {
            Self::NotFound(_) => "ffprobe_not_found",
            Self::Io(_) => "ffprobe_io",
            Self::Timeout(_) => "ffprobe_timeout",
            Self::Failed { .. } => "ffprobe_failed",
            Self::BadJson(_) => "ffprobe_bad_json",
        }
    }
}

impl fmt::Display for ProbeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NotFound(path) => write!(f, "ffprobe not found at {}", path.display()),
            Self::Io(error) => write!(f, "could not run ffprobe: {error}"),
            Self::Timeout(limit) => write!(
                f,
                "ffprobe ran past {:.1} s and was killed",
                limit.as_secs_f64()
            ),
            Self::Failed {
                code: Some(code),
                stderr_tail,
            } => write!(f, "ffprobe exited with {code}: {stderr_tail}"),
            Self::Failed {
                code: None,
                stderr_tail,
            } => write!(f, "ffprobe was ended by a signal: {stderr_tail}"),
            Self::BadJson(why) => write!(f, "ffprobe gave no JSON object: {why}"),
        }
    }
}

impl std::error::Error for ProbeError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            Self::Io(error) => Some(error),
            _ => None,
        }
    }
}

/// Runs `ffprobe -v error -show_entries <entries> -of json -i file:<path>` and answers its JSON object.
///
/// The `file:` prefix makes ffprobe read `path` as a local file even when its name looks like an option
/// (`-x.mp4`) or a protocol (`concat:…`). Stdout and stderr are drained while it runs; past `timeout` the
/// process is killed and waited for. `entries` is usually [`DEFAULT_ENTRIES`].
pub fn probe(
    ffprobe: &Path,
    path: &Path,
    entries: &str,
    timeout: Duration,
) -> Result<Value, ProbeError> {
    let mut input = OsString::from("file:");
    input.push(path.as_os_str());
    let mut child = Command::new(ffprobe)
        .args(["-v", "error", "-show_entries", entries, "-of", "json", "-i"])
        .arg(input)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|error| match error.kind() {
            io::ErrorKind::NotFound => ProbeError::NotFound(ffprobe.to_path_buf()),
            _ => ProbeError::Io(error),
        })?;
    let stdout = drain(child.stdout.take());
    let stderr = drain(child.stderr.take());

    let started = Instant::now();
    let mut pause = Duration::from_millis(2);
    let status: ExitStatus = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status,
            Ok(None) => {}
            Err(error) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(ProbeError::Io(error));
            }
        }
        let elapsed = started.elapsed();
        if elapsed >= timeout {
            let _ = child.kill();
            let _ = child.wait();
            let _ = stdout.join();
            let _ = stderr.join();
            return Err(ProbeError::Timeout(timeout));
        }
        thread::sleep(pause.min(timeout - elapsed));
        pause = (pause * 2).min(Duration::from_millis(50));
    };
    let stdout = stdout.join().unwrap_or_default();
    let stderr = stderr.join().unwrap_or_default();

    if !status.success() {
        return Err(ProbeError::Failed {
            code: status.code(),
            stderr_tail: tail(&stderr, STDERR_TAIL_BYTES),
        });
    }
    match serde_json::from_slice::<Value>(&stdout) {
        Ok(value @ Value::Object(_)) => Ok(value),
        Ok(_) => Err(ProbeError::BadJson("not an object".to_owned())),
        Err(error) => Err(ProbeError::BadJson(error.to_string())),
    }
}

fn drain<R: Read + Send + 'static>(pipe: Option<R>) -> thread::JoinHandle<Vec<u8>> {
    thread::spawn(move || {
        let mut bytes = Vec::new();
        if let Some(mut pipe) = pipe {
            let _ = pipe.read_to_end(&mut bytes);
        }
        bytes
    })
}

/// The last `max` bytes of `bytes` as trimmed text, cut at a character boundary.
fn tail(bytes: &[u8], max: usize) -> String {
    let text = String::from_utf8_lossy(bytes);
    let text = text.trim();
    let mut start = text.len().saturating_sub(max);
    while !text.is_char_boundary(start) {
        start += 1;
    }
    text[start..].to_owned()
}

/// [`probe`] with [`DEFAULT_ENTRIES`], read into [`MediaFacts`]. Fails loudly.
pub fn probe_facts(
    ffprobe: &Path,
    path: &Path,
    timeout: Duration,
) -> Result<MediaFacts, ProbeError> {
    probe(ffprobe, path, DEFAULT_ENTRIES, timeout).map(|json| MediaFacts::from_json(&json))
}

/// [`probe_facts`] that never fails: no binary, a timeout, an error or bad JSON all give empty facts
/// ([`MediaFacts::is_empty`]). For an app that would rather show nothing than stop.
pub fn probe_facts_lenient(ffprobe: Option<&Path>, path: &Path, timeout: Duration) -> MediaFacts {
    ffprobe
        .and_then(|ffprobe| probe_facts(ffprobe, path, timeout).ok())
        .unwrap_or_default()
}

// ---------------------------------------------------------------------------------------------------
// The typed summary

/// What [`DEFAULT_ENTRIES`] says about a file. Every field is optional: ffprobe leaves out what it does not
/// know, and a value it cannot give (`N/A`, `0/0`) reads as `None`.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct MediaFacts {
    /// Seconds: the container's, else the longest stream's.
    pub duration: Option<f64>,
    /// Bytes.
    pub size: Option<u64>,
    /// Bits per second, of the whole container.
    pub bit_rate: Option<u64>,
    pub audio: Vec<AudioStream>,
    /// Real video only: cover art (`attached_pic`) is in [`Self::pictures`].
    pub video: Vec<VideoStream>,
    /// Still pictures attached to the file (album art).
    pub pictures: Vec<VideoStream>,
    /// `creation_time` as ffprobe wrote it: the container's, else the first stream's that has one.
    pub capture_time: Option<String>,
    /// [`Self::capture_time`] in Unix milliseconds ([`creation_time_ms`]).
    pub capture_unix_ms: Option<i64>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct AudioStream {
    pub index: Option<u64>,
    pub codec: Option<String>,
    pub channels: Option<u64>,
    /// Hz.
    pub sample_rate: Option<u64>,
    pub duration: Option<f64>,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct VideoStream {
    pub index: Option<u64>,
    pub codec: Option<String>,
    pub width: Option<u64>,
    pub height: Option<u64>,
    /// Frames per second from `avg_frame_rate` ([`fps`]).
    pub fps: Option<f64>,
    /// Degrees clockwise to show it upright, 0, 90, 180 or 270 ([`rotation`]).
    pub rotation: Option<u32>,
    /// `sample_aspect_ratio`, e.g. `(1, 1)`.
    pub sample_aspect_ratio: Option<(u64, u64)>,
    /// `display_aspect_ratio`, e.g. `(16, 9)`.
    pub display_aspect_ratio: Option<(u64, u64)>,
    pub duration: Option<f64>,
}

impl MediaFacts {
    /// Reads ffprobe's JSON. Anything missing or malformed is left out, never an error.
    pub fn from_json(json: &Value) -> Self {
        let format = json.get("format");
        let streams: &[Value] = json
            .get("streams")
            .and_then(Value::as_array)
            .map_or(&[], Vec::as_slice);
        let mut facts = Self {
            duration: format
                .and_then(|f| f.get("duration"))
                .and_then(number)
                .filter(|d| *d >= 0.0),
            size: format.and_then(|f| f.get("size")).and_then(unsigned),
            bit_rate: format.and_then(|f| f.get("bit_rate")).and_then(unsigned),
            ..Self::default()
        };
        for stream in streams {
            match stream.get("codec_type").and_then(Value::as_str) {
                Some("audio") => facts.audio.push(AudioStream {
                    index: stream.get("index").and_then(unsigned),
                    codec: text(stream.get("codec_name")),
                    channels: stream.get("channels").and_then(unsigned),
                    sample_rate: stream.get("sample_rate").and_then(unsigned),
                    duration: stream_duration(stream),
                }),
                Some("video") => {
                    let video = VideoStream {
                        index: stream.get("index").and_then(unsigned),
                        codec: text(stream.get("codec_name")),
                        width: stream.get("width").and_then(unsigned),
                        height: stream.get("height").and_then(unsigned),
                        fps: stream
                            .get("avg_frame_rate")
                            .and_then(Value::as_str)
                            .and_then(fps),
                        rotation: rotation(stream),
                        sample_aspect_ratio: stream
                            .get("sample_aspect_ratio")
                            .and_then(Value::as_str)
                            .and_then(ratio),
                        display_aspect_ratio: stream
                            .get("display_aspect_ratio")
                            .and_then(Value::as_str)
                            .and_then(ratio),
                        duration: stream_duration(stream),
                    };
                    let attached = stream
                        .pointer("/disposition/attached_pic")
                        .and_then(unsigned)
                        == Some(1);
                    if attached {
                        facts.pictures.push(video)
                    } else {
                        facts.video.push(video)
                    }
                }
                _ => {}
            }
        }
        if facts.duration.is_none() {
            facts.duration = facts
                .audio
                .iter()
                .filter_map(|a| a.duration)
                .chain(facts.video.iter().filter_map(|v| v.duration))
                .reduce(f64::max);
        }
        let creation = std::iter::once(format)
            .chain(streams.iter().map(Some))
            .flatten()
            .filter_map(|section| {
                section
                    .pointer("/tags/creation_time")
                    .and_then(Value::as_str)
            })
            .map(str::trim)
            .find(|time| !time.is_empty());
        if let Some(time) = creation {
            facts.capture_time = Some(time.to_owned());
            facts.capture_unix_ms = creation_time_ms(time);
        }
        facts
    }

    /// Nothing known: what [`probe_facts_lenient`] gives when it fails.
    pub fn is_empty(&self) -> bool {
        *self == Self::default()
    }
}

fn stream_duration(stream: &Value) -> Option<f64> {
    stream
        .get("duration")
        .and_then(number)
        .filter(|d| *d >= 0.0)
}

fn text(value: Option<&Value>) -> Option<String> {
    value
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|s| !s.is_empty() && *s != "N/A")
        .map(str::to_owned)
}

// ---------------------------------------------------------------------------------------------------
// Parsing helpers

/// A number as ffprobe gives it: a JSON number or a string (`"44100"`, `"1.000000"`). `"N/A"`, an empty
/// string, `NaN` or infinity give `None`.
pub fn number(value: &Value) -> Option<f64> {
    let parsed = match value {
        Value::Number(n) => n.as_f64(),
        Value::String(s) => s.trim().parse::<f64>().ok(),
        _ => None,
    };
    parsed.filter(|n| n.is_finite())
}

/// A whole number that is not negative, as [`number`] reads it (`"13922"`, `2`). A fraction gives `None`.
pub fn unsigned(value: &Value) -> Option<u64> {
    if let Some(n) = value.as_u64() {
        return Some(n);
    }
    if let Some(s) = value.as_str()
        && let Ok(n) = s.trim().parse::<u64>()
    {
        return Some(n);
    }
    number(value)
        .filter(|n| *n >= 0.0 && n.fract() == 0.0 && *n <= u64::MAX as f64)
        .map(|n| n as u64)
}

/// Frames per second from `avg_frame_rate`: `"30000/1001"` → 29.97…, `"25/1"` or `"25"` → 25.
/// `"0/0"`, `"N/A"` and anything at or below zero give `None`.
pub fn fps(rate: &str) -> Option<f64> {
    let rate = rate.trim();
    let value = match rate.split_once('/') {
        Some((num, den)) => {
            let num: f64 = num.trim().parse().ok()?;
            let den: f64 = den.trim().parse().ok()?;
            if den == 0.0 {
                return None;
            }
            num / den
        }
        None => rate.parse().ok()?,
    };
    (value.is_finite() && value > 0.0).then_some(value)
}

/// An aspect ratio as ffprobe writes it: `"16:9"` → `(16, 9)`. `"0:1"`, `"N/A"` or a zero side give `None`.
pub fn ratio(text: &str) -> Option<(u64, u64)> {
    let (num, den) = text.trim().split_once(':')?;
    let num: u64 = num.trim().parse().ok()?;
    let den: u64 = den.trim().parse().ok()?;
    (num > 0 && den > 0).then_some((num, den))
}

/// Degrees clockwise to show a video stream upright, normalized to 0, 90, 180 or 270.
///
/// Read from the stream's `rotation`, then its `tags.rotate`, then the first `side_data_list` entry with a
/// `rotation`. The `rotate` tag counts clockwise; `rotation` (the display matrix, in a stream or its side
/// data) counts counter-clockwise, so a portrait phone video is `rotate=90` or `rotation=-90` and both give
/// 90. Values that are not a multiple of 90 are rounded to the nearest one.
pub fn rotation(stream: &Value) -> Option<u32> {
    let counter_clockwise = |v: &Value| number(v).map(|degrees| -degrees);
    stream
        .get("rotation")
        .and_then(counter_clockwise)
        .or_else(|| stream.pointer("/tags/rotate").and_then(number))
        .or_else(|| {
            stream
                .get("side_data_list")
                .and_then(Value::as_array)?
                .iter()
                .find_map(|entry| entry.get("rotation").and_then(counter_clockwise))
        })
        .map(|clockwise| ((clockwise / 90.0).round() as i64).rem_euclid(4) as u32 * 90)
}

/// Unix milliseconds of a `creation_time`: `2024-05-01T10:20:30.000000Z`, with `T` or a space, an optional
/// fraction and an optional `Z`, `±HH:MM`, `±HHMM` or `±HH`. Without a zone it is read as UTC, as ffprobe
/// writes it. The placeholders of an unset clock (1970-01-01 and 1904-01-01 at midnight UTC) give `None`.
pub fn creation_time_ms(text: &str) -> Option<i64> {
    let text = text.trim();
    let bytes = text.as_bytes();
    if bytes.len() < 19 || !matches!(bytes[10], b'T' | b't' | b' ') {
        return None;
    }
    let field = |range: std::ops::Range<usize>| -> Option<i64> {
        let part = text.get(range)?;
        part.bytes()
            .all(|b| b.is_ascii_digit())
            .then(|| part.parse().ok())?
    };
    if bytes[4] != b'-' || bytes[7] != b'-' || bytes[13] != b':' || bytes[16] != b':' {
        return None;
    }
    let (year, month, day) = (field(0..4)?, field(5..7)?, field(8..10)?);
    let (hour, minute, second) = (field(11..13)?, field(14..16)?, field(17..19)?);
    if !(1..=12).contains(&month)
        || day < 1
        || day > days_in_month(year, month)
        || hour > 23
        || minute > 59
        || second > 60
    {
        return None;
    }
    let mut rest = &text[19..];
    let mut millis = 0;
    if let Some(fraction) = rest.strip_prefix('.') {
        let digits = fraction.bytes().take_while(u8::is_ascii_digit).count();
        if digits == 0 {
            return None;
        }
        let padded = format!("{:0<3}", &fraction[..digits.min(3)]);
        millis = padded.parse::<i64>().ok()?;
        rest = &fraction[digits..];
    }
    let offset_minutes = match rest {
        "" | "Z" | "z" => 0,
        _ => {
            let sign = match rest.as_bytes()[0] {
                b'+' => 1,
                b'-' => -1,
                _ => return None,
            };
            let zone = rest[1..].replace(':', "");
            if !zone.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let (hours, minutes) = match zone.len() {
                2 => (zone.parse::<i64>().ok()?, 0),
                4 => (
                    zone[..2].parse::<i64>().ok()?,
                    zone[2..].parse::<i64>().ok()?,
                ),
                _ => return None,
            };
            if hours > 23 || minutes > 59 {
                return None;
            }
            sign * (hours * 60 + minutes)
        }
    };
    let seconds = days_from_civil(year, month, day) * 86_400 + hour * 3_600 + minute * 60 + second
        - offset_minutes * 60;
    let unix_ms = seconds * 1_000 + millis;
    const UNSET_1904: i64 = -2_082_844_800_000;
    (unix_ms != 0 && unix_ms != UNSET_1904).then_some(unix_ms)
}

fn days_in_month(year: i64, month: i64) -> i64 {
    match month {
        2 if (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 => 29,
        2 => 28,
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

/// Days since 1970-01-01 of a proleptic Gregorian date (Howard Hinnant's `days_from_civil`).
fn days_from_civil(year: i64, month: i64, day: i64) -> i64 {
    let year = if month <= 2 { year - 1 } else { year };
    let era = year.div_euclid(400);
    let year_of_era = year - era * 400;
    let day_of_year = (153 * (month + if month > 2 { -3 } else { 9 }) + 2) / 5 + day - 1;
    let day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year;
    era * 146_097 + day_of_era - 719_468
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// ffprobe 9 on a phone clip with cover art left out: strings for most numbers, side data rotation.
    const PHONE: &str = r#"{
        "programs": [], "stream_groups": [],
        "streams": [
            {"index": 0, "codec_name": "hevc", "codec_type": "video", "width": 1920, "height": 1080,
             "sample_aspect_ratio": "1:1", "display_aspect_ratio": "16:9", "avg_frame_rate": "30000/1001",
             "duration": "12.345000", "disposition": {"attached_pic": 0},
             "tags": {"creation_time": "2024-05-01T10:20:30.000000Z"},
             "side_data_list": [{"rotation": -90}]},
            {"index": 1, "codec_name": "aac", "codec_type": "audio", "sample_rate": "48000", "channels": 2,
             "avg_frame_rate": "0/0", "duration": "12.330000", "disposition": {"attached_pic": 0},
             "tags": {"creation_time": "2024-05-01T10:20:30.000000Z"}},
            {"index": 2, "codec_type": "data", "duration": "12.345000"}
        ],
        "format": {"duration": "12.345000", "size": "23456789", "bit_rate": "15201234",
                   "tags": {"creation_time": "2024-05-01T10:20:31.250000Z"}}
    }"#;

    #[test]
    fn reads_a_phone_clip() {
        let facts = MediaFacts::from_json(&serde_json::from_str(PHONE).unwrap());
        assert_eq!(facts.duration, Some(12.345));
        assert_eq!(facts.size, Some(23_456_789));
        assert_eq!(facts.bit_rate, Some(15_201_234));
        assert_eq!(
            facts.audio,
            vec![AudioStream {
                index: Some(1),
                codec: Some("aac".into()),
                channels: Some(2),
                sample_rate: Some(48_000),
                duration: Some(12.33)
            }]
        );
        assert_eq!(facts.video.len(), 1);
        let video = &facts.video[0];
        assert_eq!(
            (video.codec.as_deref(), video.width, video.height),
            (Some("hevc"), Some(1920), Some(1080))
        );
        assert!((video.fps.unwrap() - 29.970_029_97).abs() < 1e-6);
        assert_eq!(video.rotation, Some(90));
        assert_eq!(video.sample_aspect_ratio, Some((1, 1)));
        assert_eq!(video.display_aspect_ratio, Some((16, 9)));
        assert!(facts.pictures.is_empty());
        // The container's time wins over the streams'.
        assert_eq!(
            facts.capture_time.as_deref(),
            Some("2024-05-01T10:20:31.250000Z")
        );
        assert_eq!(facts.capture_unix_ms, Some(1_714_558_831_250));
    }

    #[test]
    fn cover_art_is_not_video_and_duration_falls_back_to_streams() {
        let json = json!({
            "streams": [
                {"index": 0, "codec_type": "audio", "codec_name": "mp3", "sample_rate": "44100", "channels": 2,
                 "duration": "N/A"},
                {"index": 1, "codec_type": "video", "codec_name": "mjpeg", "width": 600, "height": 600,
                 "avg_frame_rate": "0/0", "disposition": {"attached_pic": 1}},
                {"index": 2, "codec_type": "audio", "codec_name": "aac", "duration": "3.5"}
            ],
            "format": {"duration": "N/A", "size": "1000"}
        });
        let facts = MediaFacts::from_json(&json);
        assert!(facts.video.is_empty());
        assert_eq!(facts.pictures.len(), 1);
        assert_eq!(facts.pictures[0].fps, None);
        assert_eq!(facts.audio.len(), 2);
        assert_eq!(facts.audio[0].duration, None);
        assert_eq!(facts.duration, Some(3.5));
        assert_eq!(facts.capture_time, None);
        assert_eq!(facts.bit_rate, None);
    }

    #[test]
    fn creation_time_falls_back_to_a_stream() {
        let json = json!({
            "streams": [{"codec_type": "audio"}, {"codec_type": "video", "tags": {"creation_time": "2023-01-02 03:04:05"}}],
            "format": {"tags": {}}
        });
        let facts = MediaFacts::from_json(&json);
        assert_eq!(facts.capture_time.as_deref(), Some("2023-01-02 03:04:05"));
        assert_eq!(facts.capture_unix_ms, Some(1_672_628_645_000));
    }

    #[test]
    fn junk_gives_empty_facts() {
        for junk in [
            json!(null),
            json!([]),
            json!({}),
            json!({"streams": "no", "format": 3}),
        ] {
            assert!(MediaFacts::from_json(&junk).is_empty(), "{junk}");
        }
    }

    #[test]
    fn numbers_ffprobe_style() {
        assert_eq!(number(&json!("44100")), Some(44_100.0));
        assert_eq!(number(&json!(" 1.000000 ")), Some(1.0));
        assert_eq!(number(&json!(2)), Some(2.0));
        assert_eq!(number(&json!("N/A")), None);
        assert_eq!(number(&json!("")), None);
        assert_eq!(number(&json!("nan")), None);
        assert_eq!(number(&json!("inf")), None);
        assert_eq!(number(&json!(null)), None);
        assert_eq!(unsigned(&json!("13922")), Some(13_922));
        assert_eq!(unsigned(&json!(2)), Some(2));
        assert_eq!(unsigned(&json!("18446744073709551615")), Some(u64::MAX));
        assert_eq!(unsigned(&json!("1.5")), None);
        assert_eq!(unsigned(&json!("-1")), None);
        assert_eq!(unsigned(&json!("N/A")), None);
    }

    #[test]
    fn frame_rates() {
        assert!((fps("30000/1001").unwrap() - 29.970_029_97).abs() < 1e-6);
        assert_eq!(fps("25/1"), Some(25.0));
        assert_eq!(fps("25"), Some(25.0));
        assert_eq!(fps("0/0"), None);
        assert_eq!(fps("0/1"), None);
        assert_eq!(fps("1/0"), None);
        assert_eq!(fps("N/A"), None);
        assert_eq!(fps(""), None);
        assert_eq!(fps("-25/1"), None);
    }

    #[test]
    fn aspect_ratios() {
        assert_eq!(ratio("16:9"), Some((16, 9)));
        assert_eq!(ratio("1:1"), Some((1, 1)));
        assert_eq!(ratio("0:1"), None);
        assert_eq!(ratio("N/A"), None);
        assert_eq!(ratio("16/9"), None);
    }

    #[test]
    fn rotations_in_order() {
        // `rotation` (counter-clockwise) wins over the tag and the side data.
        let all = json!({"rotation": -90, "tags": {"rotate": "180"}, "side_data_list": [{"rotation": 90}]});
        assert_eq!(rotation(&all), Some(90));
        // The `rotate` tag counts clockwise and wins over side data.
        let tag = json!({"tags": {"rotate": "90"}, "side_data_list": [{"rotation": 180}]});
        assert_eq!(rotation(&tag), Some(90));
        let side =
            json!({"side_data_list": [{"side_data_type": "DisplayMatrix"}, {"rotation": 90}]});
        assert_eq!(rotation(&side), Some(270));
        assert_eq!(
            rotation(&json!({"side_data_list": [{"rotation": -180}]})),
            Some(180)
        );
        assert_eq!(rotation(&json!({"tags": {"rotate": "-90"}})), Some(270));
        assert_eq!(rotation(&json!({"tags": {"rotate": "360"}})), Some(0));
        assert_eq!(rotation(&json!({"rotation": "-89.9"})), Some(90));
        assert_eq!(rotation(&json!({"tags": {"rotate": "N/A"}})), None);
        assert_eq!(rotation(&json!({})), None);
    }

    #[test]
    fn creation_times() {
        assert_eq!(
            creation_time_ms("2024-05-01T10:20:30.000000Z"),
            Some(1_714_558_830_000)
        );
        assert_eq!(
            creation_time_ms("2024-05-01T10:20:30.5Z"),
            Some(1_714_558_830_500)
        );
        assert_eq!(
            creation_time_ms("2024-05-01T10:20:30.123456Z"),
            Some(1_714_558_830_123)
        );
        assert_eq!(
            creation_time_ms("2024-05-01 10:20:30"),
            Some(1_714_558_830_000)
        );
        assert_eq!(
            creation_time_ms("2024-05-01T12:20:30+02:00"),
            Some(1_714_558_830_000)
        );
        assert_eq!(
            creation_time_ms("2024-05-01T05:20:30-0500"),
            Some(1_714_558_830_000)
        );
        assert_eq!(
            creation_time_ms("2024-05-01T11:20:30+01"),
            Some(1_714_558_830_000)
        );
        assert_eq!(
            creation_time_ms("2000-02-29T00:00:00Z"),
            Some(951_782_400_000)
        );
        assert_eq!(creation_time_ms("1969-12-31T23:59:59Z"), Some(-1_000));
        // The placeholders of an unset clock.
        assert_eq!(creation_time_ms("1970-01-01T00:00:00.000000Z"), None);
        assert_eq!(creation_time_ms("1904-01-01T00:00:00.000000Z"), None);
        for bad in [
            "",
            "N/A",
            "2024-05-01",
            "2024-13-01T00:00:00Z",
            "2023-02-29T00:00:00Z",
            "2024-05-01T24:00:00Z",
            "2024-05-01T10:20:30.Z",
            "2024-05-01T10:20:30 UTC",
            "2024-05-01T10:20:30+2",
            "２024-05-01T10:20:30Z",
        ] {
            assert_eq!(creation_time_ms(bad), None, "{bad}");
        }
    }

    #[test]
    fn stderr_tail_keeps_the_end_on_a_char_boundary() {
        assert_eq!(tail(b"  hello \n", 100), "hello");
        assert_eq!(tail("abcñ".as_bytes(), 2), "ñ");
        assert_eq!(tail("abcñ".as_bytes(), 1), "");
    }

    #[test]
    fn override_wins_even_when_missing() {
        let missing = PathBuf::from("/no/such/ffprobe");
        assert_eq!(
            ffprobe_binary(Some(OsStr::new("/no/such/ffprobe")), &[]),
            Some(missing)
        );
        // An empty override is no override.
        let empty = ffprobe_binary(Some(OsStr::new("")), &[]);
        assert_eq!(empty, ffprobe_binary(None, &[]));
    }

    #[test]
    fn missing_preferred_paths_are_skipped() {
        let preferred = [PathBuf::from("/no/such/ffprobe")];
        assert_eq!(ffprobe_binary(None, &preferred), ffprobe_binary(None, &[]));
    }

    #[test]
    fn no_sibling_for_a_bare_name_or_a_missing_one() {
        assert_eq!(sibling_ffprobe(Path::new("ffmpeg")), None);
        assert_eq!(sibling_ffprobe(Path::new("/no/such/ffmpeg")), None);
    }

    #[test]
    fn default_entries_have_the_expected_sections() {
        let sections: Vec<&str> = DEFAULT_ENTRIES
            .split(':')
            .map(|s| s.split('=').next().unwrap())
            .collect();
        assert_eq!(
            sections,
            [
                "format",
                "stream",
                "stream_tags",
                "stream_side_data",
                "stream_disposition",
                "format_tags"
            ]
        );
    }
}
