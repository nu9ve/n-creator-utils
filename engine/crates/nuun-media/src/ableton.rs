use crate::tree::Root;
use nu9ve_json::{Error, Result, require};
use regex::bytes::Regex;
use serde_json::{Value, json};
use std::io::Read;
#[cfg(not(windows))]
use std::io::Write;
use std::path::Path;
use std::process::{Command, Stdio};

const LIMIT: u64 = 256 * 1024 * 1024;

fn decode(root: &Root, path: &str) -> Result<Vec<u8>> {
    let mut file = root
        .open_read(path)?
        .ok_or_else(|| Error::new("internal_error", "Set missing"))?;
    let mut header = [0; 2];
    let n = file.read(&mut header).map_err(io)?;
    if n == 0 {
        return Ok(Vec::new());
    }
    require(
        header == [0x1f, 0x8b],
        "internal_error",
        format!(
            "Not a gzipped file ({:?})",
            String::from_utf8_lossy(&header[..n])
        ),
    )?;
    gunzip(header, file)
}

/// The system's gzip, fed from a thread while the output is read up to `LIMIT`.
#[cfg(not(windows))]
fn gunzip(header: [u8; 2], mut file: std::fs::File) -> Result<Vec<u8>> {
    let mut child = Command::new("/usr/bin/gzip")
        .arg("-dc")
        .env_remove("GZIP")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(io)?;
    let mut stdin = child.stdin.take().unwrap();
    let mut stdout = child.stdout.take().unwrap().take(LIMIT + 1);
    std::thread::scope(|scope| {
        let feed = scope.spawn(move || {
            stdin.write_all(&header)?;
            std::io::copy(&mut file, &mut stdin).map(|_| ())
        });
        let mut data = Vec::new();
        let read = stdout.read_to_end(&mut data);
        if read.is_err() || data.len() as u64 > LIMIT {
            let _ = child.kill();
        }
        drop(stdout);
        let status = child.wait().map_err(io)?;
        let fed = feed.join().expect("gzip input thread");
        read.map_err(io)?;
        require(
            data.len() as u64 <= LIMIT,
            "invalid_request",
            "Set too large",
        )?;
        require(
            status.success(),
            "internal_error",
            "Invalid or truncated Ableton gzip",
        )?;
        fed.map_err(io)?;
        Ok(data)
    })
}

/// Windows has no gzip of its own: Windows PowerShell 5.1 (in every Windows 10 and 11) decompresses with .NET's
/// `GZipStream`, and nothing else is installed. That reader can end quietly on a truncated stream, so the result
/// counts only when it matches the gzip trailer (CRC-32 and length of the data, RFC 1952 §2.3.1): a truncated,
/// damaged or multi-member set is reported unreadable, as `gzip -dc` fails on it.
#[cfg(windows)]
fn gunzip(header: [u8; 2], file: std::fs::File) -> Result<Vec<u8>> {
    use std::io::Write;
    let mut compressed = header.to_vec();
    file.take(LIMIT + 1)
        .read_to_end(&mut compressed)
        .map_err(io)?;
    require(
        compressed.len() as u64 <= LIMIT,
        "invalid_request",
        "Set too large",
    )?;
    // 10 bytes of header, at least an empty deflate block, and the 8-byte trailer.
    require(
        compressed.len() >= 20,
        "internal_error",
        "Invalid or truncated Ableton gzip",
    )?;
    let tail = &compressed[compressed.len() - 8..];
    let crc = u32::from_le_bytes([tail[0], tail[1], tail[2], tail[3]]);
    let size = u32::from_le_bytes([tail[4], tail[5], tail[6], tail[7]]);
    let mut child = powershell(GUNZIP)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(io)?;
    let mut stdin = child.stdin.take().unwrap();
    let mut stdout = child.stdout.take().unwrap().take(LIMIT + 1);
    std::thread::scope(|scope| {
        let input = &compressed;
        let feed = scope.spawn(move || stdin.write_all(input));
        let mut data = Vec::new();
        let read = stdout.read_to_end(&mut data);
        if read.is_err() || data.len() as u64 > LIMIT {
            let _ = child.kill();
        }
        drop(stdout);
        let status = child.wait().map_err(io)?;
        let fed = feed.join().expect("gzip input thread");
        read.map_err(io)?;
        require(
            data.len() as u64 <= LIMIT,
            "invalid_request",
            "Set too large",
        )?;
        require(
            status.success() && data.len() as u32 == size && crc32(&data) == crc,
            "internal_error",
            "Invalid or truncated Ableton gzip",
        )?;
        fed.map_err(io)?;
        Ok(data)
    })
}

/// .NET's `GZipStream` from standard input to standard output, decompressing.
#[cfg(windows)]
pub(crate) const GUNZIP: &str = "$ErrorActionPreference='Stop';try{$i=[Console]::OpenStandardInput();\
    $o=[Console]::OpenStandardOutput();\
    $g=New-Object System.IO.Compression.GZipStream($i,[System.IO.Compression.CompressionMode]::Decompress);\
    $g.CopyTo($o);$o.Flush();exit 0}catch{exit 1}";

/// The same, compressing; closing the stream writes the gzip trailer (CRC-32 and length). Its header carries no
/// name and a zero time, as `gzip -n` writes.
#[cfg(windows)]
pub(crate) const GZIP: &str = "$ErrorActionPreference='Stop';try{$i=[Console]::OpenStandardInput();\
    $o=[Console]::OpenStandardOutput();\
    $g=New-Object System.IO.Compression.GZipStream($o,[System.IO.Compression.CompressionMode]::Compress);\
    $i.CopyTo($g);$g.Close();exit 0}catch{exit 1}";

/// Windows PowerShell 5.1 from the system folder (never one found in the `PATH`), without a profile or a window,
/// running `script`. The Ableton reader and the mission exports (mission_review.rs `gzip`) use it.
#[cfg(windows)]
pub(crate) fn powershell(script: &str) -> Command {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let system = std::env::var_os("SystemRoot")
        .map(std::path::PathBuf::from)
        .filter(|p| p.is_absolute())
        .unwrap_or_else(|| std::path::PathBuf::from(r"C:\Windows"));
    let mut command = Command::new(system.join(r"System32\WindowsPowerShell\v1.0\powershell.exe"));
    command
        .args(["-NoProfile", "-NonInteractive", "-Command", script])
        .creation_flags(CREATE_NO_WINDOW);
    command
}

/// CRC-32 of gzip (IEEE 802.3, reflected, RFC 1952 §8).
#[cfg(any(windows, test))]
fn crc32(data: &[u8]) -> u32 {
    let mut table = [0u32; 256];
    for (n, entry) in table.iter_mut().enumerate() {
        let mut c = n as u32;
        for _ in 0..8 {
            c = if c & 1 == 1 {
                0xEDB8_8320 ^ (c >> 1)
            } else {
                c >> 1
            };
        }
        *entry = c;
    }
    !data.iter().fold(!0u32, |c, &byte| {
        table[((c ^ u32::from(byte)) & 0xff) as usize] ^ (c >> 8)
    })
}

/// A valid gzip of `data` with stored (uncompressed) deflate blocks, for tests on every platform.
#[cfg(test)]
pub(crate) fn gzip_stored(data: &[u8]) -> Vec<u8> {
    let mut out = vec![0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255];
    let chunks: Vec<&[u8]> = if data.is_empty() {
        vec![data]
    } else {
        data.chunks(65_535).collect()
    };
    for (i, chunk) in chunks.iter().enumerate() {
        // BFINAL on the last block, BTYPE 00 (stored); the rest of that byte is padding.
        out.push(u8::from(i + 1 == chunks.len()));
        let len = chunk.len() as u16;
        out.extend(len.to_le_bytes());
        out.extend((!len).to_le_bytes());
        out.extend_from_slice(chunk);
    }
    out.extend(crc32(data).to_le_bytes());
    out.extend((data.len() as u32).to_le_bytes());
    out
}

fn io(error: std::io::Error) -> Error {
    Error::new("internal_error", error.to_string())
}

pub(crate) fn references(
    root: &Path,
    absolute_only: bool,
    mut visit: impl FnMut(&str, &str),
) -> Result<(usize, Vec<Value>)> {
    require(
        root.is_dir(),
        "invalid_request",
        format!("Ableton folder not found: {}", root.display()),
    )?;
    let tree = Root::open(root)?;
    // An absolute path is `/…` on a Mac and `C:/…` or `C:\…` in a set saved on Windows.
    let pattern = if absolute_only && cfg!(windows) {
        r#"(?i-u)Value="((?:/|[a-z]:[\\/])[^"]*\.(?:wav|aif|aiff|mp3|flac|m4a|ogg|alac|mid|midi))""#
    } else if absolute_only {
        r#"(?i-u)Value="(/[^"]*\.(?:wav|aif|aiff|mp3|flac|m4a|ogg|alac|mid|midi))""#
    } else {
        r#"(?i-u)Value="([^"]*\.(?:wav|aif|aiff|mp3|flac|m4a|ogg|alac))""#
    };
    let pattern = Regex::new(pattern).expect("Ableton reference pattern");
    let mut dirs = vec![String::new()];
    let mut sets = 0;
    let mut unreadable = Vec::new();
    while let Some(rel) = dirs.pop() {
        let folder = root.join(&rel);
        let entries = std::fs::read_dir(&folder).map_err(io)?;
        let mut subdirs = Vec::new();
        let mut files = Vec::new();
        for entry in entries {
            let entry = entry.map_err(io)?;
            let name = entry
                .file_name()
                .into_string()
                .map_err(|_| Error::new("unsafe_path", "Invalid UTF-8 filename"))?;
            let path = if rel.is_empty() {
                name.clone()
            } else {
                format!("{rel}/{name}")
            };
            if entry.file_type().map_err(io)?.is_dir() {
                if !name.starts_with('.') {
                    subdirs.push(path);
                }
            } else if name.to_ascii_lowercase().ends_with(".als") && !name.starts_with("._") {
                files.push(path);
            }
        }
        for path in files {
            match decode(&tree, &path) {
                Ok(bytes) => {
                    sets += 1;
                    for found in pattern.captures_iter(&bytes) {
                        visit(&path, &String::from_utf8_lossy(&found[1]));
                    }
                }
                Err(error) => unreadable.push(json!({
                    "path": if absolute_only { json!(path) } else { json!(root.join(path)) },
                    "error":error.message.chars().take(200).collect::<String>(),
                })),
            }
        }
        dirs.extend(subdirs.into_iter().rev());
    }
    Ok((sets, unreadable))
}
