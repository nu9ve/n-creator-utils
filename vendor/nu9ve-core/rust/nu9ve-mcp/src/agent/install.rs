//! Installing, updating and removing the agent (nu9ve-agent-v1 §1 to §4), and what an app sees (§5).
//!
//! An app asks with `nu9ve agent state` (its own bundled binary, which knows its version) or, in Rust,
//! with [`state_of`]. Both use the same rules as `install`, so no app repeats them.

use super::serve;
use super::{agent_dir, other, qa};
use serde_json::{Value, json};
use std::fs;
use std::io;
use std::path::Path;
use std::time::{Duration, Instant};

pub const CONTRACT: &str = "nu9ve-agent/1";
/// §2: `public` (no cloud) for every build of this repository. The cloud build adds a private module (F2).
pub const BUILD: &str = "public";
pub const VERSION: &str = env!("CARGO_PKG_VERSION");
/// §1: the LaunchAgent label, and its file in `~/Library/LaunchAgents/`.
pub const LABEL: &str = "xyz.nu9ve.agent";
/// §1: the scheduled task on Windows.
pub const TASK: &str = "nu9ve agent";
/// §2: `agent.json` is at most 4 KiB.
pub const MAX_AGENT_JSON: usize = 4096;

const STOP_WAIT: Duration = Duration::from_secs(10);

/// The executable's name in the agent folder (§2 `binary`).
pub fn binary_name() -> &'static str {
    if cfg!(windows) { "nu9ve.exe" } else { "nu9ve" }
}

/// §2: `MAYOR.MENOR.PARCHE`, integers without leading zeroes.
pub fn version_key(version: &str) -> Option<(u64, u64, u64)> {
    let mut parts = version.split('.');
    let mut next = || {
        let part = parts.next()?;
        let ok = !part.is_empty()
            && part.bytes().all(|b| b.is_ascii_digit())
            && (part == "0" || !part.starts_with('0'));
        ok.then(|| part.parse().ok()).flatten()
    };
    let key = (next()?, next()?, next()?);
    parts.next().is_none().then_some(key)
}

fn utc_time(text: &str) -> bool {
    let b = text.as_bytes();
    let digit = |i: usize| b.get(i).is_some_and(u8::is_ascii_digit);
    let fixed = b.len() >= 20
        && (0..4).all(digit)
        && b[4] == b'-'
        && (5..7).all(digit)
        && b[7] == b'-'
        && (8..10).all(digit)
        && b[10] == b'T'
        && (11..13).all(digit)
        && b[13] == b':'
        && (14..16).all(digit)
        && b[16] == b':'
        && (17..19).all(digit);
    fixed
        && match &b[19..] {
            [b'Z'] => true,
            [b'.', rest @ .., b'Z'] => {
                (1..=9).contains(&rest.len()) && rest.iter().all(u8::is_ascii_digit)
            }
            _ => false,
        }
}

fn app_name(name: &str) -> bool {
    let b = name.as_bytes();
    (1..=32).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

/// §2: `None` when `agent.json` is valid, otherwise why not (the tokens of the examples).
pub fn agent_problem(bytes: &[u8]) -> Option<&'static str> {
    if bytes.len() > MAX_AGENT_JSON {
        return Some("too_large");
    }
    let Ok(value) = serde_json::from_slice::<Value>(bytes) else {
        return Some("not_json");
    };
    let Some(map) = value.as_object() else {
        return Some("not_object");
    };
    for field in [
        "contract",
        "version",
        "build",
        "installed_at",
        "installed_by",
        "binary",
    ] {
        match map.get(field) {
            None => return Some("missing_field"),
            Some(v) if !v.is_string() => return Some("wrong_type"),
            _ => {}
        }
    }
    let text = |f: &str| map[f].as_str().unwrap_or_default();
    if text("contract") != CONTRACT {
        return Some("unknown_contract");
    }
    if version_key(text("version")).is_none() {
        return Some("bad_version");
    }
    if !matches!(text("build"), "public" | "cloud") {
        return Some("bad_build");
    }
    if !utc_time(text("installed_at")) {
        return Some("bad_time");
    }
    if text("installed_by") != "installer" && !app_name(text("installed_by")) {
        return Some("bad_installed_by");
    }
    if !matches!(text("binary"), "nu9ve" | "nu9ve.exe") {
        return Some("bad_binary");
    }
    None
}

/// §3: what an installer does.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    Install,
    OfferUpdate,
    Keep,
}

impl Action {
    pub fn id(self) -> &'static str {
        match self {
            Action::Install => "install",
            Action::OfferUpdate => "offer_update",
            Action::Keep => "keep",
        }
    }
}

/// §3: carrying `bundled` (version, build) over `installed`. Versions must be valid (§2).
pub fn action(bundled: (&str, &str), installed: Option<(&str, &str)>) -> Action {
    let Some((i, build_i)) = installed else {
        return Action::Install;
    };
    let (v, build) = bundled;
    if build == "public" && build_i == "cloud" {
        return Action::Keep;
    }
    match (version_key(v), version_key(i)) {
        (Some(v), Some(i)) if v > i => Action::OfferUpdate,
        (Some(v), Some(i)) if v == i && build == "cloud" && build_i == "public" => {
            Action::OfferUpdate
        }
        _ => Action::Keep,
    }
}

/// §5: what an app sees.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AppState {
    Absent,
    Installed,
    Running,
    Outdated,
}

impl AppState {
    pub fn id(self) -> &'static str {
        match self {
            AppState::Absent => "absent",
            AppState::Installed => "installed",
            AppState::Running => "running",
            AppState::Outdated => "outdated",
        }
    }
}

/// §5 from its inputs: the bytes of `agent.json` (or none), whether the `suite` record is live, and
/// what the app carries (or nothing).
pub fn app_state(
    agent_json: Option<&[u8]>,
    registry_live: bool,
    bundled: Option<(&str, &str)>,
) -> AppState {
    let Some(bytes) = agent_json.filter(|b| agent_problem(b).is_none()) else {
        return AppState::Absent;
    };
    let value: Value = serde_json::from_slice(bytes).unwrap_or_default();
    let installed = (
        value["version"].as_str().unwrap_or_default(),
        value["build"].as_str().unwrap_or_default(),
    );
    if bundled.is_some_and(|b| action(b, Some(installed)) == Action::OfferUpdate) {
        return AppState::Outdated;
    }
    if registry_live {
        AppState::Running
    } else {
        AppState::Installed
    }
}

/// `agent.json` of the agent folder, if it can be read (bounded); validity is [`agent_problem`]'s.
fn read_agent_json(dir: &Path) -> Option<Vec<u8>> {
    let file = fs::File::open(dir.join("agent.json")).ok()?;
    let mut bytes = Vec::new();
    io::Read::read_to_end(
        &mut io::Read::take(file, MAX_AGENT_JSON as u64 + 1),
        &mut bytes,
    )
    .ok()?;
    Some(bytes)
}

fn installed(dir: &Path) -> Option<Value> {
    let bytes = read_agent_json(dir)?;
    agent_problem(&bytes)
        .is_none()
        .then(|| serde_json::from_slice(&bytes).ok())?
}

/// The `suite` record of this agent is live in the engine registry (registry §6). In QA without its own
/// `NU9VE_ENGINES_DIR` there is no registry (registry §1).
fn registry_live() -> bool {
    nu9ve_ipc::default_dir()
        .and_then(|d| nu9ve_ipc::read_entry(&d, "suite").ok().flatten())
        .is_some_and(|e| matches!(e.state, nu9ve_ipc::State::Live(_)))
}

/// §5 for this machine, seen by an app that carries `bundled` (or nothing): the function an app in Rust
/// calls. `nu9ve agent state` prints it, with this binary as what the app carries.
pub fn state_of(bundled: Option<(&str, &str)>) -> io::Result<Value> {
    let dir = agent_dir().ok_or_else(|| other("no agent folder"))?;
    let bytes = read_agent_json(&dir);
    let live = registry_live();
    let state = app_state(bytes.as_deref(), live, bundled);
    let found = installed(&dir);
    let action = bundled.map(|b| {
        action(
            b,
            found.as_ref().map(|v| {
                (
                    v["version"].as_str().unwrap_or_default(),
                    v["build"].as_str().unwrap_or_default(),
                )
            }),
        )
        .id()
    });
    Ok(
        json!({"state": state.id(), "installed": found.map(|v| json!({
        "version": v["version"], "build": v["build"], "installed_by": v["installed_by"], "installed_at": v["installed_at"]})),
        "bundled": bundled.map(|(v, b)| json!({"version": v, "build": b})), "action": action}),
    )
}

#[cfg(unix)]
fn set_mode(path: &Path, mode: u32) -> io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    fs::set_permissions(path, fs::Permissions::from_mode(mode))
}

#[cfg(not(unix))]
fn set_mode(_: &Path, _: u32) -> io::Result<()> {
    Ok(())
}

/// §4: asks the running agent to stop, and waits. In QA (and when it was started by hand) by a signal
/// to the pid holding the serve lock; outside QA the system startup is stopped first (see `startup`).
fn stop_running(dir: &Path) -> io::Result<bool> {
    let Some(pid) = serve::running_pid(dir) else {
        return Ok(false);
    };
    // The suite engine's `engine_shutdown` first, if it answers; a signal otherwise.
    if !super::suite::ask_to_stop(dir) {
        signal_stop(dir, pid)?;
    }
    let deadline = Instant::now() + STOP_WAIT;
    while serve::running_pid(dir).is_some() {
        if Instant::now() > deadline {
            return Err(other(format!(
                "the running agent (pid {pid}) did not stop; nothing was changed"
            )));
        }
        std::thread::sleep(Duration::from_millis(50));
    }
    Ok(true)
}

#[cfg(unix)]
fn signal_stop(_: &Path, pid: u32) -> io::Result<()> {
    let pid = i32::try_from(pid).map_err(|_| other("pid out of range"))?;
    // SAFETY: kill with a pid read from the lock its holder wrote; no memory is involved.
    if unsafe { libc::kill(pid, libc::SIGTERM) } != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

/// Windows has no SIGTERM: an agent that does not answer its engine is ended. Ending its task is not enough,
/// because that closes only the console host. The pid comes from the holder of the serve lock, and it is
/// ended only if it runs the binary installed in `dir`: one started from elsewhere is left alone, and the
/// install says it did not stop.
#[cfg(windows)]
fn signal_stop(dir: &Path, pid: u32) -> io::Result<()> {
    use windows_sys::Win32::Foundation::CloseHandle;
    use windows_sys::Win32::System::Threading::{
        OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_TERMINATE,
        QueryFullProcessImageNameW, TerminateProcess,
    };
    // SAFETY: a plain open by pid; the result is checked below.
    let process = unsafe {
        OpenProcess(
            PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE,
            0,
            pid,
        )
    };
    if process.is_null() {
        // It may have ended meanwhile: the caller waits for the lock and says if it did not.
        return Ok(());
    }
    let mut name = vec![0_u16; 32 * 1024];
    let mut size = name.len() as u32;
    // SAFETY: an open process and a buffer of `size` UTF-16 units.
    let named =
        unsafe { QueryFullProcessImageNameW(process, 0, name.as_mut_ptr(), &mut size) } != 0;
    let image = String::from_utf16_lossy(&name[..if named { size as usize } else { 0 }]);
    let same = named
        && matches!(
            (fs::canonicalize(&image), fs::canonicalize(dir.join(binary_name()))),
            (Ok(a), Ok(b)) if a == b
        );
    // SAFETY: the same open process.
    let ended = !same || unsafe { TerminateProcess(process, 1) } != 0;
    let failed = io::Error::last_os_error();
    // SAFETY: opened above, closed once.
    unsafe { CloseHandle(process) };
    if ended { Ok(()) } else { Err(failed) }
}

#[cfg(not(any(unix, windows)))]
fn signal_stop(_: &Path, _: u32) -> io::Result<()> {
    Ok(())
}

/// Windows keeps the binary of a process that is ending for a moment after it lets the serve lock go: a
/// change to that file is tried again for a while.
fn when_free<T>(mut change: impl FnMut() -> io::Result<T>) -> io::Result<T> {
    let deadline = Instant::now() + STOP_WAIT;
    loop {
        match change() {
            Err(e)
                if cfg!(windows)
                    && (e.kind() == io::ErrorKind::PermissionDenied
                        || e.raw_os_error() == Some(32)) // ERROR_SHARING_VIOLATION
                    && Instant::now() < deadline =>
            {
                std::thread::sleep(Duration::from_millis(100));
            }
            done => return done,
        }
    }
}

/// §1: the system startup of the agent. Never touched in QA.
mod startup {
    use super::*;

    /// The LaunchAgent: at login, kept alive if it crashes, not after an orderly stop. `Interactive`, not
    /// `Background`: the agent answers live input (MIDI pads) and opens apps in front, and launchd's
    /// background policy (throttled CPU and I/O, coalesced timers, inherited by the `open` it runs) made the
    /// first press after a while arrive late or the app not come to the front. Not `Adaptive`: that one
    /// is raised only while it serves XPC requests, and the agent has none.
    pub fn plist(binary: &Path, dir: &Path) -> String {
        let escape = |p: &Path| {
            p.to_string_lossy()
                .replace('&', "&amp;")
                .replace('<', "&lt;")
                .replace('>', "&gt;")
        };
        format!(
            r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>{LABEL}</string>
	<key>ProgramArguments</key>
	<array>
		<string>{}</string>
		<string>agent</string>
		<string>serve</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<dict>
		<key>SuccessfulExit</key>
		<false/>
	</dict>
	<key>ProcessType</key>
	<string>Interactive</string>
	<key>StandardErrorPath</key>
	<string>{}</string>
</dict>
</plist>
"#,
            escape(binary),
            escape(&dir.join("agent.log")),
        )
    }

    /// The scheduled task: at this user's login, with no administrator, no time limit and also on battery
    /// (`schtasks /Create /SC ONLOGON` stops it after 72 hours and does not start it on battery). A console
    /// program would open a window at login, so it runs under a console host without one; its log goes to
    /// `agent.log` (`--log`). Priority 5, as an app: the default 7 is background CPU and I/O.
    pub fn task_xml(console_host: &str, binary: &Path, user_sid: &str) -> String {
        let escape = |text: &str| {
            text.replace('&', "&amp;")
                .replace('<', "&lt;")
                .replace('>', "&gt;")
        };
        format!(
            r#"<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>nu9ve agent</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <UserId>{user}</UserId>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>{user}</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <ExecutionTimeLimit>PT0S</ExecutionTimeLimit>
    <Priority>5</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>{host}</Command>
      <Arguments>--headless "{binary}" agent serve --log</Arguments>
    </Exec>
  </Actions>
</Task>
"#,
            user = escape(user_sid),
            host = escape(console_host),
            binary = escape(&binary.to_string_lossy()),
        )
    }

    /// Runs `schtasks` in silence: `nu9ve agent` prints only its JSON. Whether it succeeded.
    #[cfg(windows)]
    fn schtasks(args: &[&str]) -> io::Result<bool> {
        Ok(std::process::Command::new(system32("schtasks.exe"))
            .args(args)
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()?
            .success())
    }

    /// A program of the system by its full path, never one found first elsewhere.
    #[cfg(windows)]
    fn system32(name: &str) -> std::path::PathBuf {
        let root = std::env::var_os("SystemRoot").unwrap_or_else(|| r"C:\Windows".into());
        Path::new(&root).join("System32").join(name)
    }

    #[cfg(target_os = "macos")]
    fn plist_path() -> io::Result<std::path::PathBuf> {
        let home = std::env::var("HOME").map_err(|_| other("no HOME"))?;
        Ok(std::path::PathBuf::from(home).join(format!("Library/LaunchAgents/{LABEL}.plist")))
    }

    #[cfg(target_os = "macos")]
    fn domain() -> String {
        // SAFETY: getuid has no preconditions.
        format!("gui/{}", unsafe { libc::getuid() })
    }

    #[cfg(target_os = "macos")]
    fn launchctl(args: &[&str]) -> io::Result<bool> {
        Ok(std::process::Command::new("/bin/launchctl")
            .args(args)
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .status()?
            .success())
    }

    /// Whether launchd has the agent's service loaded in this user's GUI domain.
    #[cfg(target_os = "macos")]
    fn loaded() -> io::Result<bool> {
        launchctl(&["print", &format!("{}/{LABEL}", domain())])
    }

    /// Stops and unloads the agent's startup, if it is loaded. `bootout` returns before launchd has
    /// finished with the service, and a `bootstrap` right after fails: it waits until it is gone.
    pub fn remove(unregister: bool) -> io::Result<()> {
        #[cfg(target_os = "macos")]
        {
            launchctl(&["bootout", &format!("{}/{LABEL}", domain())])?;
            let deadline = Instant::now() + STOP_WAIT;
            while loaded()? && Instant::now() < deadline {
                std::thread::sleep(Duration::from_millis(100));
            }
            if unregister {
                match fs::remove_file(plist_path()?) {
                    Err(e) if e.kind() != io::ErrorKind::NotFound => return Err(e),
                    _ => {}
                }
            }
        }
        // The task starts the agent only at login, so an update leaves it: `stop_running` asks the agent.
        #[cfg(windows)]
        if unregister
            && !schtasks(&["/Delete", "/TN", TASK, "/F"])?
            && schtasks(&["/Query", "/TN", TASK])?
        {
            return Err(other("schtasks could not delete the task"));
        }
        #[cfg(not(any(target_os = "macos", windows)))]
        let _ = unregister;
        Ok(())
    }

    /// Writes and loads the startup, which starts the agent in the user's GUI domain (`gui/<uid>`), with
    /// launchd's environment and not the app's that ran the install. `bootstrap` is tried again for a few
    /// seconds (launchd may still be unloading the old one); if the service stays loaded it is restarted
    /// with `kickstart -k`; if neither works it is an error, never an agent left stopped in silence.
    pub fn add(binary: &Path, dir: &Path) -> io::Result<&'static str> {
        #[cfg(target_os = "macos")]
        {
            let path = plist_path()?;
            if let Some(parent) = path.parent() {
                fs::create_dir_all(parent)?;
            }
            nu9ve_fs::atomic_write_with(
                &path,
                plist(binary, dir).as_bytes(),
                nu9ve_fs::SyncMode::Plain,
            )?;
            set_mode(&path, 0o644)?;
            let plist = path.to_string_lossy().into_owned();
            let deadline = Instant::now() + STOP_WAIT;
            loop {
                if launchctl(&["bootstrap", &domain(), &plist])? {
                    return Ok("launchd");
                }
                if Instant::now() >= deadline {
                    break;
                }
                std::thread::sleep(Duration::from_millis(250));
            }
            if loaded()? && launchctl(&["kickstart", "-k", &format!("{}/{LABEL}", domain())])? {
                return Ok("launchd");
            }
            Err(other(format!(
                "launchd did not load {LABEL} in {}; the agent is installed but not running",
                domain()
            )))
        }
        #[cfg(windows)]
        {
            let sid = nu9ve_ipc::pipe::current_user_sid()?;
            let host = system32("conhost.exe");
            let xml = task_xml(&host.to_string_lossy(), binary, &sid);
            // schtasks reads UTF-16 with its mark.
            let bytes: Vec<u8> = std::iter::once(0xFEFF)
                .chain(xml.encode_utf16())
                .flat_map(u16::to_le_bytes)
                .collect();
            let file = dir.join("task.xml");
            fs::write(&file, bytes)?;
            let created = schtasks(&[
                "/Create",
                "/TN",
                TASK,
                "/XML",
                &file.to_string_lossy(),
                "/F",
            ]);
            let _ = fs::remove_file(&file);
            if !created? {
                return Err(other(
                    "schtasks could not create the task; the agent is installed but not running",
                ));
            }
            if !schtasks(&["/Run", "/TN", TASK])? {
                return Err(other(
                    "schtasks could not run the task; the agent is installed and starts at the next login",
                ));
            }
            Ok("task")
        }
        #[cfg(not(any(target_os = "macos", windows)))]
        {
            let _ = (binary, dir);
            Err(other("this system has no agent startup in v1"))
        }
    }
}

pub use startup::{plist, task_xml};

/// The first line `<binary> --version` prints.
fn reported_version(binary: &Path) -> Option<String> {
    let out = std::process::Command::new(binary)
        .arg("--version")
        .output()
        .ok()?;
    out.status
        .success()
        .then(|| {
            String::from_utf8_lossy(&out.stdout)
                .lines()
                .next()
                .map(str::to_owned)
        })
        .flatten()
}

/// §3.1: the Team IDs of the suite. A new one comes only with a minor version of the contract.
pub const SUITE_TEAMS: [&str; 1] = ["CL6T53DD56"];

/// §3.1: where the outermost `.app` that carries this binary is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Location {
    /// `/Applications`.
    Applications,
    /// `~/Applications`.
    UserApplications,
    /// Anywhere else: a checkout, a QA folder, a mounted disk image.
    Elsewhere,
}

impl Location {
    pub fn id(self) -> &'static str {
        match self {
            Location::Applications => "applications",
            Location::UserApplications => "user_applications",
            Location::Elsewhere => "elsewhere",
        }
    }
}

/// §3.1 from its inputs: `update`, `ask_install`, or the first reason for neither. With no agent, conditions
/// 4 to 7 come before 2 (§3.2), so only an official, installed app gets `ask_install`. `location` is `None`
/// outside an app; `app_team` and `agent_team` are the Team ID of a valid signature, or `None` (ad hoc,
/// unsigned or broken).
pub fn auto(
    qa: bool,
    installed: Option<(&str, &str)>,
    bundled: (&str, &str),
    location: Option<Location>,
    app_team: Option<&str>,
    agent_team: Option<&str>,
) -> &'static str {
    if qa {
        return "qa";
    }
    if installed.is_some() && action(bundled, installed) != Action::OfferUpdate {
        return "keep";
    }
    let Some(location) = location else {
        return "not_in_app";
    };
    if location == Location::Elsewhere {
        return "app_elsewhere";
    }
    let Some(app_team) = app_team else {
        return "unsigned";
    };
    if !SUITE_TEAMS.contains(&app_team) {
        return "team_not_suite";
    }
    if agent_team != Some(app_team) {
        return "team_mismatch";
    }
    if installed.is_none() {
        return "ask_install";
    }
    "update"
}

/// The outermost `.app` among the ancestors of `binary` (both already canonical).
fn outer_app(binary: &Path) -> Option<&Path> {
    binary
        .ancestors()
        .skip(1)
        .filter(|p| p.extension().is_some_and(|e| e == "app"))
        .last()
}

fn location_of(bundle: &Path) -> Location {
    let parent = bundle.parent();
    let home = std::env::var_os("HOME")
        .map(std::path::PathBuf::from)
        .and_then(|h| fs::canonicalize(h.join("Applications")).ok());
    if parent == Some(Path::new("/Applications")) {
        Location::Applications
    } else if home.is_some() && parent == home.as_deref() {
        Location::UserApplications
    } else {
        Location::Elsewhere
    }
}

/// The suite team whose valid signature `path` carries: `Ok(Some(team))`, `Ok(None)` when it has no
/// team signature (ad hoc or broken), or `Err(team_not_suite)` when another team signed it.
fn suite_team_of(path: &Path) -> Result<Option<&'static str>, &'static str> {
    let mut other_team = false;
    for team in SUITE_TEAMS {
        match nu9ve_ipc::installed::verify_signature(path, team) {
            Ok(()) => return Ok(Some(team)),
            Err("team_mismatch") => other_team = true,
            Err(_) => {}
        }
    }
    if other_team {
        Err("team_not_suite")
    } else {
        Ok(None)
    }
}

/// [`auto`] for the agent at `binary` (canonical), reading its app and both signatures from the system.
/// Changes nothing.
fn auto_verdict(qa: bool, installed: Option<(&str, &str)>, binary: &Path) -> &'static str {
    let bundled = (VERSION, BUILD);
    // What needs no signature first, so a QA run or an up-to-date agent costs nothing.
    let team = Some(SUITE_TEAMS[0]);
    let early = auto(
        qa,
        installed,
        bundled,
        Some(Location::Applications),
        team,
        team,
    );
    if !matches!(early, "update" | "ask_install") {
        return early;
    }
    if !cfg!(target_os = "macos") {
        return "unsupported";
    }
    let bundle = outer_app(binary);
    let location = bundle.map(location_of);
    // Where the app is comes before its signature, which reads the whole bundle.
    let early = auto(false, installed, bundled, location, team, team);
    if !matches!(early, "update" | "ask_install") {
        return early;
    }
    let app_team = match bundle.map(suite_team_of) {
        None | Some(Ok(None)) => None,
        Some(Ok(Some(team))) => Some(team),
        Some(Err(reason)) => return reason,
    };
    let agent_team =
        app_team.filter(|team| nu9ve_ipc::installed::verify_signature(binary, team).is_ok());
    auto(false, installed, bundled, location, app_team, agent_team)
}

/// §3.1: `nu9ve agent install --by <app> --auto`, run by an app at launch without asking. Updates only
/// as §3.1 says; any other answer is not an error, and the agent is left as it was. `ask_install` means the
/// app may offer it (§3.2).
pub fn install_auto(installed_by: &str) -> io::Result<Value> {
    if !app_name(installed_by) {
        return Err(other(
            "--auto is run by an app: --by <APP> (^[a-z][a-z0-9-]{0,31}$)",
        ));
    }
    let found = agent_dir().and_then(|dir| installed(&dir));
    let installed_pair = found.as_ref().map(|v| {
        (
            v["version"].as_str().unwrap_or_default(),
            v["build"].as_str().unwrap_or_default(),
        )
    });
    let binary = fs::canonicalize(std::env::current_exe()?)?;
    let verdict = auto_verdict(qa(), installed_pair, &binary);
    if verdict != "update" {
        return Ok(json!({"auto": verdict, "action": "keep",
            "installed": installed_pair.map(|(version, build)| json!({"version": version, "build": build})),
            "bundled": {"version": VERSION, "build": BUILD}}));
    }
    let mut done = install(installed_by)?;
    // With the lock held, another app may have installed this version or a newer one first.
    done["auto"] = json!(if done["action"] == "keep" {
        "keep"
    } else {
        "update"
    });
    Ok(done)
}

/// §4: how long an installer waits for another one to finish: a copy, `--version`, a stop and a start.
pub const INSTALL_WAIT: Duration = Duration::from_secs(60);

/// §4: the installation lock, `<agent folder>/install.lock`, held until the value is dropped. Not the
/// agent's `serve.lock`: the running agent holds that one while it is being replaced.
fn install_lock(dir: &Path, wait: Duration) -> io::Result<fs::File> {
    let path = dir.join("install.lock");
    let file = fs::OpenOptions::new()
        .read(true)
        .write(true)
        .create(true)
        .truncate(false)
        .open(&path)?;
    set_mode(&path, 0o600)?;
    nu9ve_fs::lock(&file, nu9ve_fs::LockMode::Exclusive, wait).map_err(|e| {
        if e.kind() == io::ErrorKind::WouldBlock {
            other("another installer is still installing the agent; try again")
        } else {
            e
        }
    })?;
    Ok(file)
}

/// §3 and §4: installs or updates the agent from this binary, if §3 says so. Run by the agent's own
/// installer, or by an app after the person chose «Instalar el agente» or «Actualizar» in its settings.
pub fn install(installed_by: &str) -> io::Result<Value> {
    if installed_by != "installer" && !app_name(installed_by) {
        return Err(other(
            "installed_by is «installer» or an app name (^[a-z][a-z0-9-]{0,31}$)",
        ));
    }
    let dir = agent_dir().ok_or_else(|| other("no agent folder"))?;
    fs::create_dir_all(&dir)?;
    set_mode(&dir, 0o700)?;
    // §4: one installer at a time. Two apps that run `--auto` in the same second with different versions
    // would otherwise both pass §3 and the last rename would win, maybe the older one. What is installed is
    // read again with the lock held, so the second one sees the first one's version.
    let _lock = install_lock(&dir, INSTALL_WAIT)?;
    let found = installed(&dir);
    let todo = action(
        (VERSION, BUILD),
        found.as_ref().map(|v| {
            (
                v["version"].as_str().unwrap_or_default(),
                v["build"].as_str().unwrap_or_default(),
            )
        }),
    );
    if todo == Action::Keep {
        return Ok(
            json!({"action": "keep", "installed": found.map(|v| json!({"version": v["version"], "build": v["build"]})),
            "bundled": {"version": VERSION, "build": BUILD}}),
        );
    }

    // A temporary copy inside the folder, checked before anything else changes.
    let source = std::env::current_exe()?;
    let target = dir.join(binary_name());
    let temp = dir.join(format!(".{}.new-{}", binary_name(), std::process::id()));
    let _ = fs::remove_file(&temp);
    fs::copy(&source, &temp)?;
    set_mode(&temp, 0o700)?;
    let expected = format!("nu9ve {VERSION}");
    if reported_version(&temp).as_deref() != Some(expected.as_str()) {
        let _ = fs::remove_file(&temp);
        return Err(other(format!(
            "the copy does not report «{expected}»; the installed agent is left as it was"
        )));
    }

    // No two agents at once: the startup goes first (it would start it again), then the running one.
    if !qa()
        && let Err(e) = startup::remove(false)
    {
        let _ = fs::remove_file(&temp);
        return Err(e);
    }
    let stopped = match stop_running(&dir) {
        Ok(stopped) => stopped,
        Err(e) => {
            let _ = fs::remove_file(&temp);
            return Err(e);
        }
    };
    if let Err(e) = when_free(|| fs::rename(&temp, &target)) {
        let _ = fs::remove_file(&temp);
        return Err(e);
    }
    let record = json!({"contract": CONTRACT, "version": VERSION, "build": BUILD,
        "installed_at": nu9ve_device::now_utc(), "installed_by": installed_by, "binary": binary_name()});
    let path = dir.join("agent.json");
    nu9ve_fs::atomic_write_with(
        &path,
        &serde_json::to_vec(&record).map_err(io::Error::other)?,
        nu9ve_fs::SyncMode::Plain,
    )?;
    set_mode(&path, 0o600)?;
    // QA never registers the startup in the system (§1).
    let startup = if qa() {
        "none"
    } else {
        startup::add(&target, &dir)?
    };
    Ok(
        json!({"action": if found.is_some() { "update" } else { "install" },
        "version": VERSION, "build": BUILD, "installed_by": installed_by, "binary": target,
        "startup": startup, "stopped_running": stopped}),
    )
}

/// §5: «Arrancar», for an agent that is installed but does not run. Starts the installed binary with the
/// system startup (writing it again if it is missing), never a copy from the app. Not in QA, where there is
/// no startup (§1).
pub fn start() -> io::Result<Value> {
    let dir = agent_dir().ok_or_else(|| other("no agent folder"))?;
    let Some(found) = installed(&dir) else {
        return Ok(json!({"started": false, "reason": "absent"}));
    };
    if serve::running_pid(&dir).is_some() {
        return Ok(json!({"started": false, "reason": "running"}));
    }
    if qa() {
        return Ok(json!({"started": false, "reason": "qa"}));
    }
    let _lock = install_lock(&dir, INSTALL_WAIT)?;
    let binary = dir.join(found["binary"].as_str().unwrap_or(binary_name()));
    let startup = startup::add(&binary, &dir)?;
    Ok(json!({"started": true, "startup": startup, "version": found["version"]}))
}

/// §4: removes the startup, the binary and `agent.json`. Never `device.json`, the device key or the
/// exchange folder, nor the agent's own state (`seq`, pairings): another agent installed later uses them.
pub fn uninstall() -> io::Result<Value> {
    let dir = agent_dir().ok_or_else(|| other("no agent folder"))?;
    if !qa() {
        startup::remove(true)?;
    }
    let stopped = stop_running(&dir)?;
    let mut removed = Vec::new();
    for name in [binary_name(), "agent.json"] {
        match when_free(|| fs::remove_file(dir.join(name))) {
            Ok(()) => removed.push(name),
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(e) => return Err(e),
        }
    }
    Ok(json!({"removed": removed, "stopped_running": stopped, "startup_removed": !qa()}))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn examples() -> Value {
        let path = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../data/agent-examples-v1.json");
        serde_json::from_str(&fs::read_to_string(path).unwrap()).unwrap()
    }

    fn pair(v: &Value) -> Option<(&str, &str)> {
        v.as_array()
            .map(|a| (a[0].as_str().unwrap(), a[1].as_str().unwrap()))
    }

    #[test]
    fn one_installer_at_a_time() {
        let dir = std::env::temp_dir().join(format!("nu9ve-install-lock-{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let first = install_lock(&dir, Duration::ZERO).unwrap();
        let second = install_lock(&dir, Duration::from_millis(50)).unwrap_err();
        assert!(second.to_string().contains("another installer"), "{second}");
        drop(first);
        install_lock(&dir, Duration::ZERO).unwrap();
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn agent_json_files_of_the_examples() {
        for case in examples()["files"].as_array().unwrap() {
            let got = agent_problem(case["text"].as_str().unwrap().as_bytes());
            assert_eq!(got, case["problem"].as_str(), "{}", case["name"]);
        }
    }

    #[test]
    fn version_order_of_the_examples() {
        let order: Vec<(u64, u64, u64)> = examples()["version_order"]
            .as_array()
            .unwrap()
            .iter()
            .map(|v| version_key(v.as_str().unwrap()).unwrap())
            .collect();
        assert!(order.windows(2).all(|w| w[0] < w[1]));
        for bad in ["0.03.0", "0.3", "1.2.3.4", "a.b.c", "", "1..2"] {
            assert!(version_key(bad).is_none(), "{bad}");
        }
    }

    #[test]
    fn actions_and_states_of_the_examples() {
        let examples = examples();
        for case in examples["actions"].as_array().unwrap() {
            let got = action(pair(&case["bundled"]).unwrap(), pair(&case["installed"]));
            assert_eq!(got.id(), case["action"], "{}", case["name"]);
        }
        for case in examples["states"].as_array().unwrap() {
            let got = app_state(
                case["agent_json"].as_str().map(str::as_bytes),
                case["registry_live"].as_bool().unwrap(),
                pair(&case["bundled"]),
            );
            assert_eq!(got.id(), case["state"], "{}", case["name"]);
        }
    }

    #[test]
    fn the_task_starts_for_this_user_only_with_no_window_and_no_limit() {
        let xml = task_xml(
            r"C:\Windows\System32\conhost.exe",
            Path::new(r"C:\Users\A & B\AppData\Local\nu9ve\agent\nu9ve.exe"),
            "S-1-5-21-1-2-3-1001",
        );
        assert_eq!(
            xml.matches("<UserId>S-1-5-21-1-2-3-1001</UserId>").count(),
            2
        );
        assert!(xml.contains(
            r#"<Arguments>--headless "C:\Users\A &amp; B\AppData\Local\nu9ve\agent\nu9ve.exe" agent serve --log</Arguments>"#
        ));
        for set in [
            "<RunLevel>LeastPrivilege</RunLevel>",
            "<ExecutionTimeLimit>PT0S</ExecutionTimeLimit>",
            "<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>",
            "<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>",
        ] {
            assert!(xml.contains(set), "{set}");
        }
    }

    #[test]
    fn auto_of_the_examples() {
        let examples = examples();
        let teams: Vec<&str> = examples["suite_teams"]
            .as_array()
            .unwrap()
            .iter()
            .map(|t| t.as_str().unwrap())
            .collect();
        assert_eq!(teams, SUITE_TEAMS);
        for case in examples["auto"].as_array().unwrap() {
            let location = case["location"].as_str().map(|l| match l {
                "applications" => Location::Applications,
                "user_applications" => Location::UserApplications,
                _ => Location::Elsewhere,
            });
            if let Some(l) = location {
                assert_eq!(case["location"], l.id());
            }
            let got = auto(
                case["qa"].as_bool().unwrap(),
                pair(&case["installed"]),
                pair(&case["bundled"]).unwrap(),
                location,
                case["app_team"].as_str(),
                case["agent_team"].as_str(),
            );
            assert_eq!(got, case["auto"], "{}", case["name"]);
        }
    }

    /// The checks against the system, with no agent and with an older one. Nothing here is installed.
    #[test]
    fn verdicts_of_this_machine() {
        let tmp = tempfile::tempdir().unwrap();
        let root = fs::canonicalize(tmp.path()).unwrap();
        let macos = root.join("A.app/Contents/MacOS");
        fs::create_dir_all(&macos).unwrap();
        let (inside, outside) = (macos.join("nu9ve"), root.join("nu9ve"));
        for binary in [&inside, &outside] {
            fs::write(binary, "not signed").unwrap();
        }
        let system = |reason| {
            if cfg!(target_os = "macos") {
                reason
            } else {
                "unsupported"
            }
        };
        for installed in [None, Some(("0.0.1", "public"))] {
            assert_eq!(auto_verdict(true, installed, &inside), "qa");
            assert_eq!(
                auto_verdict(false, installed, &inside),
                system("app_elsewhere")
            );
            assert_eq!(
                auto_verdict(false, installed, &outside),
                system("not_in_app")
            );
        }
        assert_eq!(
            auto_verdict(false, Some((VERSION, BUILD)), &outside),
            "keep"
        );
    }

    #[test]
    fn the_outermost_app_carries_the_binary() {
        let binary = Path::new("/Applications/Media.app/Contents/Resources/backend/nu9ve");
        assert_eq!(
            outer_app(binary),
            Some(Path::new("/Applications/Media.app"))
        );
        let nested = Path::new("/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/nu9ve");
        assert_eq!(outer_app(nested), Some(Path::new("/Applications/A.app")));
        assert_eq!(outer_app(Path::new("/usr/local/bin/nu9ve")), None);
        assert_eq!(
            location_of(Path::new("/Applications/A.app")),
            Location::Applications
        );
        assert_eq!(
            location_of(Path::new("/Users/x/code/A.app")),
            Location::Elsewhere
        );
    }

    /// With a real app of the suite installed: `NU9VE_SIGNED_APP=<bundle> NU9VE_SIGNED_BINARY=<inside it>
    /// cargo test -p nu9ve-mcp -- --ignored signatures_of_an_installed_app`.
    #[test]
    #[ignore]
    fn signatures_of_an_installed_app() {
        let app = std::path::PathBuf::from(std::env::var_os("NU9VE_SIGNED_APP").unwrap());
        let binary = std::path::PathBuf::from(std::env::var_os("NU9VE_SIGNED_BINARY").unwrap());
        let binary = fs::canonicalize(binary).unwrap();
        assert_eq!(
            outer_app(&binary),
            Some(fs::canonicalize(&app).unwrap().as_path())
        );
        assert_ne!(location_of(&app), Location::Elsewhere);
        let team = suite_team_of(&app)
            .unwrap()
            .expect("signed by a suite team");
        assert_eq!(
            nu9ve_ipc::installed::verify_signature(&binary, team),
            Ok(())
        );
        // An unsigned file of this checkout has no team.
        assert_eq!(
            suite_team_of(
                Path::new(env!("CARGO_MANIFEST_DIR"))
                    .join("Cargo.toml")
                    .as_path()
            ),
            Ok(None)
        );
    }

    #[test]
    fn the_launch_agent_runs_serve_and_escapes_paths() {
        let text = plist(Path::new("/A & B/nu9ve"), Path::new("/A & B"));
        assert!(text.contains("<string>xyz.nu9ve.agent</string>"));
        assert!(text.contains("<string>/A &amp; B/nu9ve</string>"));
        assert!(text.contains("<string>serve</string>"));
        // The log is joined to the folder as the system joins paths (`\` on Windows).
        let log = Path::new("/A & B").join("agent.log");
        let log = log.to_string_lossy().replace('&', "&amp;");
        assert!(text.contains(&format!("<string>{log}</string>")));
        assert!(text.contains("<key>ProcessType</key>\n\t<string>Interactive</string>"));
    }
}
