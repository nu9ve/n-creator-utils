//! Explicitly reviewed provider downloads. The saved links themselves are `link` elements since 2026-12-13
//! (items.rs, nu9ve-items-v1).
use crate::catalog::{WritableCatalog, writer_lock};
use crate::download_batches::{component, fingerprint, io, text, tracks};
use crate::tree::Root;
use nu9ve_json::{Error, Result, require, uid};
use serde_json::{Value, json};
use std::path::{Path, PathBuf};

/// Where the downloader's own helpers (ffmpeg for `-x`) are usually installed, after the tool's own folder and
/// before the `PATH` the engine inherited: Homebrew on macOS; WinGet's links and Scoop's shims on Windows, whose
/// installers put `yt-dlp.exe` and `ffmpeg.exe` there without always reaching an already running app's `PATH`.
fn tool_folders() -> Vec<PathBuf> {
    if cfg!(windows) {
        let local = std::env::var_os("LOCALAPPDATA")
            .map(|local| PathBuf::from(local).join(r"Microsoft\WinGet\Links"));
        let scoop = crate::catalog::user_home().map(|home| home.join(r"scoop\shims"));
        return local
            .into_iter()
            .chain(scoop)
            .filter(|folder| folder.is_absolute())
            .collect();
    }
    vec![
        PathBuf::from("/opt/homebrew/bin"),
        PathBuf::from("/usr/local/bin"),
    ]
}

/// Download one reviewed URL in a private staging directory, then publish its outputs without replacing files.
pub fn download(home: &Path, user_home: &Path, params: &Value) -> Result<Value> {
    let url = text(params, "url")?;
    let scheme = url
        .split_once("://")
        .filter(|(scheme, _)| {
            scheme.eq_ignore_ascii_case("https") || scheme.eq_ignore_ascii_case("http")
        })
        .map(|(_, rest)| rest)
        .ok_or_else(|| Error::new("invalid_params", "Choose an HTTP or HTTPS URL"))?;
    let host = scheme
        .split(['/', '?', '#'])
        .next()
        .unwrap_or_default()
        .to_ascii_lowercase();
    let is = |domain: &str| host == domain || host.ends_with(&format!(".{domain}"));
    let kind = text(params, "kind")?;
    let (tool, mut args) = if is("youtube.com") || is("youtu.be") {
        let mut args = vec![
            "--no-playlist",
            "--no-overwrites",
            "--ignore-config",
            "--quiet",
        ];
        match kind {
            "audio" => args.extend(["-x", "--audio-format", "mp3"]),
            "video" => {}
            _ => return Err(Error::new("invalid_params", "Choose audio or video")),
        }
        args.extend(["--", url]);
        ("yt-dlp", args)
    } else if is("soundcloud.com") && kind == "audio" {
        ("scdl", vec!["-l", url, "--no-playlist"])
    } else {
        return Err(Error::new(
            "invalid_params",
            "No downloader for this URL and format",
        ));
    };
    require(
        url.len() <= 8192 && !url.chars().any(char::is_whitespace),
        "invalid_params",
        "Use one URL per item",
    )?;
    let executable = Path::new(text(params, "executable")?);
    require(
        executable.is_absolute() && executable.is_file(),
        "runtime_missing",
        format!("Choose the installed {tool} executable"),
    )?;
    let name = component(text(params, "batch")?)?.to_owned();
    let name = if kind == "video" {
        format!("{name}-videos")
    } else {
        name
    };
    let key = format!("downloaded/v1:{name}");
    let root = Root::open(user_home)?;
    let (staging, _) = root.parent(
        &format!("Downloads/.nuun-downloads/{}/output", uid()?),
        true,
    )?;
    let result = (|| {
        if tool == "scdl" {
            args.extend([
                "--path",
                staging
                    .to_str()
                    .ok_or_else(|| Error::new("unsafe_path", "Invalid stage name"))?,
            ]);
        }
        let paths = std::env::var_os("PATH").unwrap_or_default();
        let path = std::env::join_paths(
            executable
                .parent()
                .into_iter()
                .map(Path::to_path_buf)
                .chain(tool_folders())
                .chain(std::env::split_paths(&paths)),
        )
        .map_err(|err| Error::new("runtime_missing", err.to_string()))?;
        let mut command = std::process::Command::new(executable);
        // A console tool started by the windowless engine would open its own console window.
        #[cfg(windows)]
        {
            use std::os::windows::process::CommandExt;
            const CREATE_NO_WINDOW: u32 = 0x0800_0000;
            command.creation_flags(CREATE_NO_WINDOW);
        }
        let status = command
            .env("PATH", path)
            .args(args)
            .current_dir(&staging)
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()
            .map_err(io)?;
        require(
            status.success(),
            "download_failed",
            format!("{tool} exited with {status}"),
        )?;
        let names: Vec<String> = if kind == "audio" {
            tracks(&staging)?
        } else {
            std::fs::read_dir(&staging)
                .map_err(io)?
                .map(|entry| {
                    let entry = entry.map_err(io)?;
                    require(
                        entry.file_type().map_err(io)?.is_file()
                            && matches!(
                                entry.path().extension().and_then(|s| s.to_str()),
                                Some("mp4" | "mkv" | "webm" | "mov")
                            ),
                        "mixed_batch",
                        "Downloader did not produce a finished video",
                    )?;
                    entry
                        .file_name()
                        .into_string()
                        .map_err(|_| Error::new("unsafe_path", "Invalid output name"))
                })
                .collect::<Result<_>>()?
        };
        require(
            !names.is_empty(),
            "empty_batch",
            "Downloader returned no files",
        )?;
        let stage_rel = staging
            .strip_prefix(&root.path)
            .map_err(|_| Error::new("unsafe_path", "Invalid stage"))?
            .to_str()
            .ok_or_else(|| Error::new("unsafe_path", "Invalid stage name"))?;
        let _lock = writer_lock(home)?;
        let catalog = WritableCatalog::open(home)?;
        let mut results = catalog.get(&key)?.unwrap_or_else(|| json!({}));
        let mut pending = Vec::new();
        for filename in &names {
            component(filename)?;
            let from = format!("{stage_rel}/{filename}");
            let to = format!("Downloads/{name}/{filename}");
            let (sha, _) =
                fingerprint(&root, &from)?.ok_or_else(|| Error::new("source_changed", &from))?;
            let exists = fingerprint(&root, &to)?;
            require(
                exists.as_ref().is_none_or(|(hash, _)| *hash == sha),
                "destination_conflict",
                to.clone(),
            )?;
            pending.push((from, to, exists.is_none()));
        }
        for (from, to, publish) in pending {
            if publish {
                root.parent(&to, true)?;
                root.rename_new(&from, &to)?;
                root.sync_parent(&to)?;
            }
        }
        results[url] = json!({"kind":kind,"files":names});
        catalog.set(&key, &results)?;
        Ok(json!({"batch":name,"files":names}))
    })();
    // Only this operation owns the staging directory. Published files are elsewhere.
    let _ = std::fs::remove_dir_all(staging);
    result
}

#[cfg(test)]
mod tests {
    #[cfg(unix)]
    use super::*;
    #[cfg(unix)]
    use crate::catalog::Catalog;
    #[cfg(unix)]
    use crate::download_batches::discover;
    #[cfg(unix)]
    use crate::volumes::test_backend::setup;

    #[cfg(unix)]
    #[test]
    fn reviewed_download_publishes_audio_and_keeps_provenance_with_a_fake_tool() {
        use std::os::unix::fs::PermissionsExt;
        let s = setup();
        let tool = s.card.join("downloader");
        std::fs::write(&tool, "#!/bin/sh\nprintf track > sample.mp3\n").unwrap();
        std::fs::set_permissions(&tool, std::fs::Permissions::from_mode(0o700)).unwrap();
        let url = "https://soundcloud.com/example/track";
        let saved = download(
            &s.home,
            &s.card,
            &json!({"url":url,"executable":tool,"kind":"audio","batch":"set"}),
        )
        .unwrap();
        assert_eq!(saved["files"], json!(["sample.mp3"]));
        assert_eq!(
            discover(&s.card).unwrap(),
            json!([{"name":"set","tracks":1}])
        );
        let receipt = Catalog::open(&s.home)
            .unwrap()
            .get("downloaded/v1:set")
            .unwrap()
            .unwrap();
        assert_eq!(receipt[url]["files"], json!(["sample.mp3"]));
    }
}
