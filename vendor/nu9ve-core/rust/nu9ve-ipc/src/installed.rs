//! Installed apps that are not running, and how a client launches their engine
//! (contracts/nu9ve-registry-v1.md §10).
//!
//! The record says where the app is; the command line is fixed by the contract
//! (`<engine> serve [--profile <id>]`). Nothing read from the file is run as given.

use serde_json::{Map, Value, json};
use std::ffi::OsString;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

use crate::registry::{
    self, State, create_private_dir, folder_is_private, read_private, valid_app, valid_profile_id,
    valid_utc,
};

pub const CONTRACT: &str = "nu9ve-installed/1";
pub const ENV_DIR: &str = "NU9VE_INSTALLED_DIR";

/// §10.1: the folder, or `None` when there is none, with the rules of [`crate::registry::default_dir`].
pub fn default_dir() -> Option<PathBuf> {
    crate::registry::suite_dir(ENV_DIR, "installed", &|name| std::env::var_os(name))
}

/// How the engine talks on stdin and stdout when launched with `serve` (engine §1).
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Serve {
    Lines,
    Frames,
}

impl Serve {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Lines => "lines",
            Self::Frames => "frames",
        }
    }
}

/// One installed app (§10.1).
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Installed {
    pub app: String,
    pub app_version: String,
    pub bundle: PathBuf,
    /// Relative to `bundle`, `/`-separated.
    pub engine: String,
    pub serve: Serve,
    pub profile_arg: bool,
    pub team_id: Option<String>,
    pub written_at: String,
}

impl Installed {
    pub fn to_json(&self) -> Value {
        json!({
            "contract": CONTRACT,
            "app": self.app,
            "app_version": self.app_version,
            "bundle": self.bundle.to_string_lossy(),
            "engine": self.engine,
            "serve": self.serve.as_str(),
            "profile_arg": self.profile_arg,
            "team_id": self.team_id,
            "written_at": self.written_at,
        })
    }

    /// §10.3 without touching the disk: the arguments after the executable.
    pub fn arguments(&self, profile_id: Option<&str>) -> Result<Vec<OsString>, &'static str> {
        let mut args = vec![OsString::from("serve")];
        if let Some(profile) = profile_id {
            if !valid_profile_id(profile) {
                return Err("bad_profile_id");
            }
            if !self.profile_arg {
                return Err("profile_unsupported");
            }
            args.push("--profile".into());
            args.push(profile.into());
        }
        Ok(args)
    }
}

fn has_control(text: &str) -> bool {
    text.chars().any(char::is_control)
}

fn valid_bundle(bundle: &str) -> bool {
    let bytes = bundle.as_bytes();
    let posix = bundle.starts_with('/');
    let drive =
        bytes.len() >= 3 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':' && bytes[2] == b'\\';
    let unc = bundle.starts_with("\\\\");
    (posix || drive || unc)
        && bundle.chars().count() <= 1024
        && !has_control(bundle)
        && !bundle
            .split(['/', '\\'])
            .any(|part| part == "." || part == "..")
}

fn valid_engine(engine: &str) -> bool {
    (1..=512).contains(&engine.chars().count())
        && !has_control(engine)
        && !engine.contains('\\')
        && !engine.starts_with('/')
        && !engine
            .split('/')
            .any(|part| part.is_empty() || part == "." || part == "..")
}

/// Apple's team: `^[A-Z0-9]{10}$`.
fn apple_team(team: &str) -> bool {
    team.len() == 10
        && team
            .bytes()
            .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit())
}

/// Windows' publisher id, the end of a package's family name: `^[0-9a-hjkmnp-tv-z]{13}$`.
fn windows_publisher(team: &str) -> bool {
    team.len() == 13
        && team.bytes().all(|b| {
            b.is_ascii_digit()
                || (b.is_ascii_lowercase() && !matches!(b, b'i' | b'l' | b'o' | b'u'))
        })
}

fn valid_team_id(team: &str) -> bool {
    apple_team(team) || windows_publisher(team)
}

/// One of this system: a signature here can never carry one of another.
fn team_of_this_system(team: &str) -> bool {
    if cfg!(windows) {
        windows_publisher(team)
    } else {
        apple_team(team)
    }
}

fn text(map: &Map<String, Value>, key: &str) -> String {
    map[key].as_str().unwrap_or_default().to_owned()
}

/// §10.1: a record read from `<file_name>`, or the code of its first problem.
pub fn parse(file_name: &str, bytes: &[u8]) -> Result<Installed, &'static str> {
    if bytes.len() > registry::MAX_RECORD_BYTES {
        return Err("too_large");
    }
    let value: Value = serde_json::from_slice(bytes).map_err(|_| "not_json")?;
    let Value::Object(map) = value else {
        return Err("not_object");
    };
    for (key, kind) in [
        ("contract", "string"),
        ("app", "string"),
        ("app_version", "string"),
        ("bundle", "string"),
        ("engine", "string"),
        ("serve", "string"),
        ("profile_arg", "bool"),
        ("team_id", "string_or_null"),
        ("written_at", "string"),
    ] {
        let Some(field) = map.get(key) else {
            return Err("missing_field");
        };
        let fits = match kind {
            "string" => field.is_string(),
            "bool" => field.is_boolean(),
            _ => field.is_string() || field.is_null(),
        };
        if !fits {
            return Err("wrong_type");
        }
    }
    if map["contract"] != CONTRACT {
        return Err("unknown_contract");
    }
    let app = text(&map, "app");
    if !valid_app(&app) {
        return Err("bad_app");
    }
    if file_name.strip_suffix(".json") != Some(app.as_str()) {
        return Err("app_mismatch");
    }
    let app_version = text(&map, "app_version");
    if !(1..=64).contains(&app_version.chars().count()) || has_control(&app_version) {
        return Err("bad_version");
    }
    let bundle = text(&map, "bundle");
    if !valid_bundle(&bundle) {
        return Err("bad_bundle");
    }
    let engine = text(&map, "engine");
    if !valid_engine(&engine) {
        return Err("bad_engine");
    }
    let serve = match map["serve"].as_str() {
        Some("lines") => Serve::Lines,
        Some("frames") => Serve::Frames,
        _ => return Err("bad_serve"),
    };
    let team_id = map["team_id"].as_str().map(str::to_owned);
    if team_id.as_deref().is_some_and(|team| !valid_team_id(team)) {
        return Err("bad_team_id");
    }
    let written_at = text(&map, "written_at");
    if !valid_utc(&written_at) {
        return Err("bad_time");
    }
    Ok(Installed {
        app,
        app_version,
        bundle: PathBuf::from(bundle),
        engine,
        serve,
        profile_arg: map["profile_arg"].as_bool().unwrap_or_default(),
        team_id,
        written_at,
    })
}

/// One app's record, `Ok(None)` when it has no file, `Err(code)` when the file is invalid.
pub fn read(dir: &Path, app: &str) -> io::Result<Option<Result<Installed, &'static str>>> {
    if !valid_app(app) {
        return Ok(None);
    }
    let path = dir.join(format!("{app}.json"));
    match fs::symlink_metadata(&path) {
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(None),
        Err(e) => return Err(e),
        Ok(_) => {}
    }
    folder_is_private(dir)?;
    Ok(Some(
        read_private(&path).and_then(|bytes| parse(&format!("{app}.json"), &bytes)),
    ))
}

/// §10.1: the colors an app may declare as its own, the nine of controller-map §2.
pub const COLORS: [&str; 9] = [
    "red", "orange", "yellow", "green", "cyan", "blue", "purple", "pink", "white",
];

/// §10.1: the app's own color (`color`), for what shows the app among others (the suite page of surface
/// §12). `None` when the record is missing or invalid, or has no color or one that is not of [`COLORS`]: an
/// unknown color is ignored, not the record.
pub fn color(dir: &Path, app: &str) -> Option<&'static str> {
    let Ok(Some(Ok(_))) = read(dir, app) else {
        return None;
    };
    let bytes = read_private(&dir.join(format!("{app}.json"))).ok()?;
    color_of(&bytes)
}

/// The `color` of a record's bytes, if it is one of [`COLORS`].
pub fn color_of(bytes: &[u8]) -> Option<&'static str> {
    let value: Value = serde_json::from_slice(bytes).ok()?;
    let color = value.get("color")?.as_str()?;
    COLORS.into_iter().find(|c| *c == color)
}

/// §10.2: the app writes its own record. Rewrites only when something but `written_at` changed.
pub fn publish(dir: &Path, record: &Installed) -> io::Result<bool> {
    publish_with_color(dir, record, None)
}

/// [`publish`] with the app's own `color` (§10.1), one of [`COLORS`]; another is not written.
pub fn publish_with_color(dir: &Path, record: &Installed, color: Option<&str>) -> io::Result<bool> {
    publish_with(dir, record, color, None)
}

/// The `open` of a record's bytes, if it reads as an engine does.
fn open_of(bytes: &[u8]) -> Option<String> {
    let value: Value = serde_json::from_slice(bytes).ok()?;
    let open = value.get("open")?.as_str()?;
    valid_engine(open).then(|| open.to_owned())
}

/// §10.1: the program that opens an app of Windows that is not in a package, checked like an engine (§10.4), or
/// `None` when its record does not say one or it does not pass.
#[cfg(windows)]
pub fn opener(dir: &Path, app: &str) -> Option<PathBuf> {
    let Ok(Some(Ok(record))) = read(dir, app) else {
        return None;
    };
    let engine = open_of(&read_private(&dir.join(format!("{app}.json"))).ok()?)?;
    check(&Installed { engine, ..record }).ok()
}

/// Where the app of `record` is now, canonical: on Windows an update moves a package, and its record says the folder
/// of before until the app starts. `None` when it is not there.
pub fn folder(record: &Installed) -> Option<PathBuf> {
    let real = |path: &Path| fs::canonicalize(path).ok().filter(|path| path.is_dir());
    let found = real(&record.bundle);
    #[cfg(windows)]
    let found = found.or_else(|| real(&windows::moved(&record.bundle)?));
    found
}

/// [`publish_with_color`] and, for an app of Windows that is not in a package, `open`: the program that opens it,
/// relative to its folder like `engine`. One that is not such a path is not written.
pub fn publish_with(
    dir: &Path,
    record: &Installed,
    color: Option<&str>,
    open: Option<&str>,
) -> io::Result<bool> {
    let color = color.and_then(|c| COLORS.into_iter().find(|k| *k == c));
    let open = open.filter(|path| valid_engine(path));
    let written = |file: &str| read_private(&dir.join(file)).ok().and_then(|b| open_of(&b));
    if let Ok(Some(Ok(current))) = read(dir, &record.app)
        && (Installed {
            written_at: record.written_at.clone(),
            ..current
        }) == *record
        && self::color(dir, &record.app) == color
        && written(&format!("{}.json", record.app)).as_deref() == open
    {
        return Ok(false);
    }
    create_private_dir(dir)?;
    let mut value = record.to_json();
    if let Some(color) = color {
        value["color"] = json!(color);
    }
    if let Some(open) = open {
        value["open"] = json!(open);
    }
    let bytes = serde_json::to_vec(&value).map_err(io::Error::other)?;
    let path = dir.join(format!("{}.json", record.app));
    nu9ve_fs::atomic_write_with(&path, &bytes, nu9ve_fs::SyncMode::Plain)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&path, fs::Permissions::from_mode(0o600))?;
    }
    Ok(true)
}

/// What §10.3 gives a client: the executable, already resolved, and its arguments.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct Launch {
    pub program: PathBuf,
    pub args: Vec<OsString>,
    pub serve: Serve,
    /// `false` for an ad hoc app (`team_id: null`): launched, and the interface can say so.
    pub signed: bool,
    pub app_version: String,
}

impl Launch {
    /// A command for the child: stdin, stdout and stderr are the caller's to set.
    pub fn command(&self) -> std::process::Command {
        let mut command = std::process::Command::new(&self.program);
        command.args(&self.args);
        command
    }
}

/// §10.5, the client's view of an app it needs.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum Found {
    /// Its engine is open: talk to it through the registry (§6).
    Live(Box<registry::Record>),
    /// Installed and checked: launch [`Launch`] as a child.
    Installed(Launch),
}

/// Why there is no engine to talk to (§10.5). `NotInstalled` is also an app that was removed.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum Missing {
    NotInstalled,
    /// The record is fine but §10.4 failed, or the request cannot be met (`profile_unsupported`).
    Rejected(&'static str),
    /// The record does not meet §10.1.
    Invalid(&'static str),
}

impl Missing {
    /// The client error code of §10.5.
    pub fn code(&self) -> &'static str {
        match self {
            Self::NotInstalled => "not_installed",
            Self::Rejected(_) | Self::Invalid(_) => "engine_rejected",
        }
    }

    /// `details.reason` of `engine_rejected`.
    pub fn reason(&self) -> Option<&'static str> {
        match self {
            Self::NotInstalled => None,
            Self::Rejected(reason) | Self::Invalid(reason) => Some(reason),
        }
    }
}

/// §10.3 in order: the live engine first, then the installed one, checked (§10.4).
/// `engines` and `installed` are the folders (`registry::default_dir`, [`default_dir`]).
pub fn find(
    engines: Option<&Path>,
    installed: Option<&Path>,
    app: &str,
    profile_id: Option<&str>,
) -> Result<Found, Missing> {
    if let Some(dir) = engines
        && let Ok(Some(registry::Entry {
            state: State::Live(record),
            ..
        })) = registry::read_entry(dir, app)
        && (profile_id.is_none() || record.profile_id.as_deref() == profile_id)
    {
        return Ok(Found::Live(Box::new(record)));
    }
    let Some(dir) = installed else {
        return Err(Missing::NotInstalled);
    };
    let record = match read(dir, app) {
        Ok(None) | Err(_) => return Err(Missing::NotInstalled),
        Ok(Some(Err(problem))) => return Err(Missing::Invalid(problem)),
        Ok(Some(Ok(record))) => record,
    };
    let args = record.arguments(profile_id).map_err(Missing::Rejected)?;
    let program = check(&record).map_err(|reason| match reason {
        "bundle_missing" => Missing::NotInstalled,
        other => Missing::Rejected(other),
    })?;
    Ok(Found::Installed(Launch {
        program,
        args,
        serve: record.serve,
        signed: record.team_id.is_some(),
        app_version: record.app_version,
    }))
}

/// The code at `path` (a bundle or an executable) has a valid signature, strict and with its resources,
/// from `team` (on Windows, a publisher id: the package `path` is in, or the Authenticode signature of the file):
/// `Ok`, or `team_mismatch` (signed by another team), `signature_invalid` (no team signature, ad hoc included, or a
/// broken one) or `unsupported`, on Linux or for a team of another system. Registry §10.4 and agent §3.1.
pub fn verify_signature(path: &Path, team: &str) -> Result<(), &'static str> {
    if !valid_team_id(team) {
        return Err("bad_team_id");
    }
    if !team_of_this_system(team) {
        return Err("unsupported");
    }
    #[cfg(target_os = "macos")]
    {
        signature::check(path, team)
    }
    #[cfg(windows)]
    {
        windows::check_signature(path, None, team)
    }
    #[cfg(not(any(target_os = "macos", windows)))]
    {
        let _ = path;
        Err("unsupported")
    }
}

/// §10.4: the real path of the engine, or the first reason not to run it.
pub fn check(record: &Installed) -> Result<PathBuf, &'static str> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::{MetadataExt, PermissionsExt};
        let bundle = folder(record).ok_or("bundle_missing")?;
        let joined = record.bundle.join(&record.engine);
        if fs::symlink_metadata(&joined).is_err() {
            return Err("engine_missing");
        }
        let engine = fs::canonicalize(&joined).map_err(|_| "engine_missing")?;
        if !engine.starts_with(&bundle) || engine == bundle {
            return Err("engine_outside_bundle");
        }
        let meta = fs::metadata(&engine).map_err(|_| "engine_missing")?;
        let owner_ok = meta.uid() == 0 || Some(meta.uid()) == crate::process::current_uid();
        let mode = meta.permissions().mode();
        if !meta.is_file() || mode & 0o111 == 0 || mode & 0o022 != 0 || !owner_ok {
            return Err("engine_unsafe");
        }
        if let Some(team) = &record.team_id {
            if !team_of_this_system(team) {
                return Err("unsupported");
            }
            signature::check(&bundle, team)?;
        }
        Ok(engine)
    }
    #[cfg(windows)]
    {
        let bundle = folder(record).ok_or("bundle_missing")?;
        let engine = fs::canonicalize(bundle.join(record.engine.replace('/', "\\")))
            .map_err(|_| "engine_missing")?;
        if !engine.starts_with(&bundle) || engine == bundle {
            return Err("engine_outside_bundle");
        }
        let program = engine
            .extension()
            .is_some_and(|extension| extension.eq_ignore_ascii_case("exe"));
        if !program || !engine.is_file() || !windows::only_ours(&engine).unwrap_or(false) {
            return Err("engine_unsafe");
        }
        if let Some(team) = &record.team_id {
            if !team_of_this_system(team) {
                return Err("unsupported");
            }
            windows::check_signature(&bundle, Some(&engine), team)?;
        }
        Ok(windows::plain(engine))
    }
    #[cfg(not(any(unix, windows)))]
    {
        let _ = record;
        Err("unsupported")
    }
}

#[cfg(windows)]
#[path = "installed_windows.rs"]
mod windows;
#[cfg(windows)]
pub use windows::publisher_id;

#[cfg(target_os = "macos")]
mod signature {
    //! `SecStaticCodeCheckValidity` on the bundle, strict and with its resources, against
    //! `anchor apple generic and certificate leaf[subject.OU] = "<team>"`.

    use std::ffi::c_void;
    use std::os::unix::ffi::OsStrExt;
    use std::path::Path;

    type CFTypeRef = *const c_void;
    type OSStatus = i32;

    const UTF8: u32 = 0x0800_0100;
    const CHECK_ALL_ARCHITECTURES: u32 = 1 << 0;
    const STRICT_VALIDATE: u32 = 1 << 4;
    const REQUIREMENT_FAILED: OSStatus = -67050;

    #[link(name = "CoreFoundation", kind = "framework")]
    unsafe extern "C" {
        fn CFURLCreateFromFileSystemRepresentation(
            allocator: CFTypeRef,
            buffer: *const u8,
            length: isize,
            is_directory: u8,
        ) -> CFTypeRef;
        fn CFStringCreateWithBytes(
            allocator: CFTypeRef,
            bytes: *const u8,
            length: isize,
            encoding: u32,
            external: u8,
        ) -> CFTypeRef;
        fn CFRelease(object: CFTypeRef);
    }

    #[link(name = "Security", kind = "framework")]
    unsafe extern "C" {
        fn SecStaticCodeCreateWithPath(
            path: CFTypeRef,
            flags: u32,
            code: *mut CFTypeRef,
        ) -> OSStatus;
        fn SecRequirementCreateWithString(
            text: CFTypeRef,
            flags: u32,
            requirement: *mut CFTypeRef,
        ) -> OSStatus;
        fn SecStaticCodeCheckValidity(
            code: CFTypeRef,
            flags: u32,
            requirement: CFTypeRef,
        ) -> OSStatus;
    }

    /// Releases a Core Foundation object when it goes out of scope.
    struct Owned(CFTypeRef);

    impl Drop for Owned {
        fn drop(&mut self) {
            if !self.0.is_null() {
                // SAFETY: the object came from a Create call and is released once.
                unsafe { CFRelease(self.0) };
            }
        }
    }

    pub fn check(bundle: &Path, team: &str) -> Result<(), &'static str> {
        let path = bundle.as_os_str().as_bytes();
        let requirement =
            format!("anchor apple generic and certificate leaf[subject.OU] = \"{team}\"");
        // SAFETY: the buffers outlive the calls, lengths are theirs, and every object is owned once.
        unsafe {
            let url = Owned(CFURLCreateFromFileSystemRepresentation(
                std::ptr::null(),
                path.as_ptr(),
                path.len() as isize,
                1,
            ));
            let text = Owned(CFStringCreateWithBytes(
                std::ptr::null(),
                requirement.as_ptr(),
                requirement.len() as isize,
                UTF8,
                0,
            ));
            if url.0.is_null() || text.0.is_null() {
                return Err("signature_invalid");
            }
            let mut code = std::ptr::null();
            if SecStaticCodeCreateWithPath(url.0, 0, &mut code) != 0 {
                return Err("signature_invalid");
            }
            let code = Owned(code);
            let mut required = std::ptr::null();
            if SecRequirementCreateWithString(text.0, 0, &mut required) != 0 {
                return Err("signature_invalid");
            }
            let required = Owned(required);
            match SecStaticCodeCheckValidity(
                code.0,
                CHECK_ALL_ARCHITECTURES | STRICT_VALIDATE,
                std::ptr::null(),
            ) {
                0 => {}
                _ => return Err("signature_invalid"),
            }
            match SecStaticCodeCheckValidity(code.0, CHECK_ALL_ARCHITECTURES, required.0) {
                0 => Ok(()),
                REQUIREMENT_FAILED => Err("team_mismatch"),
                _ => Err("signature_invalid"),
            }
        }
    }
}

#[cfg(all(unix, not(target_os = "macos")))]
mod signature {
    //! No code signatures here (Linux runs only the tests): a record with a team is refused.
    pub fn check(_: &std::path::Path, _: &str) -> Result<(), &'static str> {
        Err("signature_invalid")
    }
}
