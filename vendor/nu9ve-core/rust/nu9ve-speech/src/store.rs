//! §3: the weights of this machine, one folder for all the apps. An item is `<id>@<revision>` with its files and
//! `installed.json`, which is written last: a folder without it is not installed. What comes from the network is
//! kept apart until its size and hash are those of the catalog.

use crate::catalog::{File, Item};
use crate::{Cancel, Failure, Result, quiet, wait};
use serde_json::{Value, json};
use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU32, Ordering};

pub const CONTRACT: &str = "nu9ve-models-store/1";
const MANIFEST: &str = "installed.json";

pub struct Store {
    root: PathBuf,
}

fn io_failure(e: impl std::fmt::Display) -> Failure {
    Failure::new("store_failed", e.to_string())
}

/// A program that every system of this kind brings, by its full path.
fn system(name: &str) -> PathBuf {
    if cfg!(windows) {
        let root = std::env::var_os("SystemRoot").unwrap_or_else(|| r"C:\Windows".into());
        Path::new(&root)
            .join("System32")
            .join(format!("{name}.exe"))
    } else {
        Path::new("/usr/bin").join(name)
    }
}

/// The folder of the machine: `NU9VE_MODELS_DIR`, or `nu9ve/models` in the data folder of the person.
pub fn default_root() -> Option<PathBuf> {
    if let Some(over) = std::env::var_os("NU9VE_MODELS_DIR") {
        return Some(PathBuf::from(over)).filter(|p| p.is_absolute());
    }
    let suite = if cfg!(windows) {
        PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("nu9ve")
    } else {
        PathBuf::from(std::env::var_os("HOME")?).join("Library/Application Support/nu9ve")
    };
    Some(suite.join("models")).filter(|p| p.is_absolute())
}

impl Store {
    pub fn new(root: PathBuf) -> Self {
        Self { root }
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    pub fn folder(&self, item: &Item) -> PathBuf {
        self.root.join(format!("{}@{}", item.id, item.revision))
    }

    fn partial(&self, item: &Item) -> PathBuf {
        self.root
            .join(format!(".{}@{}.partial", item.id, item.revision))
    }

    /// Its folder, if it is whole: what was written is there with its size. Hashes are checked when it comes in.
    pub fn installed(&self, item: &Item) -> Option<PathBuf> {
        let folder = self.folder(item);
        let manifest: Value =
            serde_json::from_slice(&fs::read(folder.join(MANIFEST)).ok()?).ok()?;
        if manifest["contract"] != CONTRACT || manifest["revision"] != item.revision.as_str() {
            return None;
        }
        let there = |path: &str, bytes: u64| {
            fs::metadata(folder.join(path)).is_ok_and(|m| m.is_file() && m.len() == bytes)
        };
        let whole = if item.archive {
            let unpacked = manifest["unpacked"].as_array()?;
            !unpacked.is_empty()
                && unpacked
                    .iter()
                    .all(|f| match (f["path"].as_str(), f["bytes"].as_u64()) {
                        (Some(path), Some(bytes)) => there(path, bytes),
                        _ => false,
                    })
        } else {
            item.files.iter().all(|f| there(&f.path, f.bytes))
        };
        whole.then_some(folder)
    }

    /// The program of a runner inside its installed folder, wherever its archive put it.
    pub fn program(&self, item: &Item, name: &str) -> Option<PathBuf> {
        find(
            &self.installed(item)?,
            &format!("{name}{}", std::env::consts::EXE_SUFFIX),
            3,
        )
    }

    /// Downloads what is missing, checks it and leaves it installed. `progress` gets the bytes there are. One that
    /// was cut goes on where it was.
    pub fn install(
        &self,
        item: &Item,
        cancel: &Cancel,
        progress: &mut dyn FnMut(u64),
    ) -> Result<PathBuf> {
        if let Some(folder) = self.installed(item) {
            return Ok(folder);
        }
        let partial = self.partial(item);
        fs::create_dir_all(&partial).map_err(io_failure)?;
        let mut before = 0;
        for file in &item.files {
            download(file, &partial.join(&file.path), cancel, &mut |now| {
                progress(before + now);
            })?;
            before += file.bytes;
            progress(before);
        }
        if item.archive {
            for file in &item.files {
                unpack(&partial.join(&file.path), &partial, cancel)?;
            }
        }
        let files: Vec<Value> = item
            .files
            .iter()
            .map(|f| json!({"path": f.path, "bytes": f.bytes, "sha256": f.sha256}))
            .collect();
        let mut manifest =
            json!({"contract": CONTRACT, "id": item.id, "revision": item.revision, "files": files});
        if item.archive {
            let mut unpacked = Vec::new();
            list(&partial, "", &mut unpacked).map_err(io_failure)?;
            manifest["unpacked"] = unpacked.into();
        }
        fs::write(partial.join(MANIFEST), manifest.to_string()).map_err(io_failure)?;
        let folder = self.folder(item);
        // One that is not whole, from another time.
        self.remove(item)?;
        settled(|| fs::rename(&partial, &folder)).map_err(io_failure)?;
        Ok(folder)
    }

    /// Whether there was something to remove. It stops counting as installed at once.
    pub fn remove(&self, item: &Item) -> Result<bool> {
        static NEXT: AtomicU32 = AtomicU32::new(0);
        let folder = self.folder(item);
        if !folder.exists() {
            return Ok(false);
        }
        let aside = self.root.join(format!(
            ".{}.{}-{}.gone",
            item.id,
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        settled(|| fs::rename(&folder, &aside)).map_err(io_failure)?;
        settled(|| fs::remove_dir_all(&aside)).map_err(io_failure)?;
        Ok(true)
    }

    /// Forgets a download that was left halfway.
    pub fn forget_partial(&self, item: &Item) -> Result<()> {
        match settled(|| fs::remove_dir_all(self.partial(item))) {
            Err(e) if e.kind() != io::ErrorKind::NotFound => Err(io_failure(e)),
            _ => Ok(()),
        }
    }
}

/// On Windows an antivirus reads what was just written, and meanwhile it cannot be renamed.
fn settled(mut act: impl FnMut() -> io::Result<()>) -> io::Result<()> {
    let mut tries = 0;
    loop {
        match act() {
            Err(e)
                if cfg!(windows) && e.kind() == io::ErrorKind::PermissionDenied && tries < 40 =>
            {
                tries += 1;
                std::thread::sleep(std::time::Duration::from_millis(250));
            }
            other => return other,
        }
    }
}

fn find(folder: &Path, name: &str, depth: u32) -> Option<PathBuf> {
    let here = folder.join(name);
    if here.is_file() {
        return Some(here);
    }
    if depth == 0 {
        return None;
    }
    let mut below: Vec<PathBuf> = fs::read_dir(folder)
        .ok()?
        .flatten()
        .filter(|e| e.file_type().is_ok_and(|t| t.is_dir()))
        .map(|e| e.path())
        .collect();
    below.sort();
    below.iter().find_map(|f| find(f, name, depth - 1))
}

/// Every file below `folder`, with its size.
fn list(folder: &Path, prefix: &str, into: &mut Vec<Value>) -> io::Result<()> {
    for entry in fs::read_dir(folder)? {
        let entry = entry?;
        let path = format!("{prefix}{}", entry.file_name().to_string_lossy());
        if entry.file_type()?.is_dir() {
            list(&entry.path(), &format!("{path}/"), into)?;
        } else if path != MANIFEST {
            into.push(json!({"path": path, "bytes": fs::metadata(entry.path())?.len()}));
        }
    }
    Ok(())
}

fn matches(file: &File, path: &Path) -> io::Result<bool> {
    if fs::metadata(path)?.len() != file.bytes {
        return Ok(false);
    }
    Ok(nu9ve_json::sha256_hex_of(fs::File::open(path)?)? == file.sha256)
}

/// With the `curl` of the system, which every Windows 10 and macOS brings: its TLS, its proxy and going on with a
/// download that was cut.
fn download(file: &File, to: &Path, cancel: &Cancel, progress: &mut dyn FnMut(u64)) -> Result<()> {
    let size = || fs::metadata(to).map_or(0, |m| m.len());
    if size() > file.bytes {
        fs::remove_file(to).map_err(io_failure)?;
    }
    if size() < file.bytes {
        let protocol = if file.url.starts_with("https://") {
            "=https"
        } else {
            "=http"
        };
        let mut child = quiet(&system("curl"))
            // `-q` first: nothing of the person's own curl configuration.
            .args(["-q", "--fail", "--location", "--silent", "--show-error"])
            .args(["--proto", protocol, "--proto-redir", protocol])
            .args([
                "--connect-timeout",
                "20",
                "--speed-limit",
                "1000",
                "--speed-time",
                "60",
            ])
            .args(["--retry", "3", "--continue-at", "-", "--output"])
            .arg(to)
            .arg(&file.url)
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| Failure::new("download_failed", format!("curl: {e}")))?;
        let errors = child.stderr.take();
        let status = wait(&mut child, cancel, || progress(size().min(file.bytes)))?;
        if !status.success() {
            let mut text = String::new();
            if let Some(errors) = errors {
                let _ = errors.take(2000).read_to_string(&mut text);
            }
            let line = text.lines().next().unwrap_or("curl failed").to_owned();
            return Err(Failure::new("download_failed", line));
        }
    }
    cancel.check()?;
    if !matches(file, to).map_err(io_failure)? {
        // Another file: going on with it would never end well.
        let _ = fs::remove_file(to);
        return Err(Failure::new(
            "download_mismatch",
            format!("{} is not the one of the catalog", file.path),
        ));
    }
    Ok(())
}

/// A `.zip` or a `.tar.gz` already checked, with the `tar` of the system, which reads both. The archive goes after.
fn unpack(archive: &Path, into: &Path, cancel: &Cancel) -> Result<()> {
    let failed = |e: String| Failure::new("store_failed", format!("unpacking: {e}"));
    let mut child = quiet(&system("tar"))
        .arg("-xf")
        .arg(archive)
        .arg("-C")
        .arg(into)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| failed(e.to_string()))?;
    let status = wait(&mut child, cancel, || ())?;
    if !status.success() {
        return Err(failed(status.to_string()));
    }
    settled(|| fs::remove_file(archive)).map_err(io_failure)
}
