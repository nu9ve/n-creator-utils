//! nu9ve-surface-v1 §12 on Windows: the agent opens an installed app for the suite page, in front or hidden, with a
//! URL of its own and a keyboard shortcut once it is in front. An app in an MSIX package, whose folder is the bundle
//! of its installed record (registry §10), says in its manifest which application to activate, and the system
//! activates that one and no other. One outside a package says in its record the program that opens it. Always off the surface loop: each open runs on its own thread.

use super::front::{Opened, bring_to_front};
use super::surface::keys::{self, Chord};
use std::ffi::c_void;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::ptr;
use std::time::{Duration, Instant};
use windows_sys::Win32::Foundation::{CloseHandle, HWND, LPARAM};
use windows_sys::Win32::Storage::Packaging::Appx::{PACKAGE_ID, PackageFamilyNameFromId};
use windows_sys::Win32::System::Com::{
    CLSCTX_LOCAL_SERVER, COINIT_APARTMENTTHREADED, CoCreateInstance, CoInitializeEx, CoUninitialize,
};
use windows_sys::Win32::System::Threading::{
    OpenProcess, PROCESS_QUERY_LIMITED_INFORMATION, QueryFullProcessImageNameW,
};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    INPUT, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP,
    SendInput,
};
use windows_sys::Win32::UI::Shell::{
    AO_NONE, ApplicationActivationManager, SHCreateItemFromParsingName,
    SHCreateShellItemArrayFromShellItem,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    ASFW_ANY, AllowSetForegroundWindow, EnumWindows, GW_OWNER, GetForegroundWindow, GetWindow,
    GetWindowThreadProcessId, IsIconic, IsWindowVisible, SW_RESTORE, SetForegroundWindow,
    ShowWindow,
};
use windows_sys::core::{BOOL, GUID, HRESULT, PCWSTR};

/// How a hidden open says so to the app: only its icon, no window (§12.3).
pub const HIDDEN: &str = "--background";
/// After the app is in front, before its shortcut goes: a window that just opened needs a moment.
const SETTLE_NEW: Duration = Duration::from_millis(1500);
const SETTLE_RUNNING: Duration = Duration::from_millis(300);
/// How long an app has to come to the front: one with a window only has to be raised.
const FRONT_RUNNING: Duration = Duration::from_millis(1500);
const FRONT_NEW: Duration = Duration::from_secs(6);
const FRONT_POLL: Duration = Duration::from_millis(150);
const MANIFEST: &str = "AppxManifest.xml";
const MAX_MANIFEST: u64 = 1024 * 1024;

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

/// What of a package's manifest names its first application.
#[derive(Debug, PartialEq, Eq)]
struct Application {
    name: String,
    publisher: String,
    id: String,
}

/// The attribute of the first `<tag …>` of an XML text with no comments.
fn attribute(xml: &str, tag: &str, name: &str) -> Option<String> {
    let start = xml.match_indices(tag).map(|(i, _)| i).find(|i| {
        xml[..*i].ends_with('<') && xml[i + tag.len()..].starts_with(|c: char| c.is_whitespace())
    })?;
    let mut rest = &xml[start + tag.len()..];
    // name = "value", one after another, until the tag ends.
    loop {
        rest = rest.trim_start();
        let (key, after) = rest.split_once('=')?;
        if key.contains(['<', '>', '/']) {
            return None;
        }
        let after = after.trim_start();
        let quote = after.chars().next().filter(|c| matches!(c, '"' | '\''))?;
        let (value, left) = after[1..].split_once(quote)?;
        if key.trim_end() == name {
            let value = value
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&quot;", "\"")
                .replace("&apos;", "'")
                .replace("&amp;", "&");
            return Some(value);
        }
        rest = left;
    }
}

fn read_manifest(xml: &str) -> Option<Application> {
    let mut text = String::with_capacity(xml.len());
    let mut rest = xml;
    while let Some((before, after)) = rest.split_once("<!--") {
        text.push_str(before);
        rest = after.split_once("-->")?.1;
    }
    text.push_str(rest);
    Some(Application {
        name: attribute(&text, "Identity", "Name")?,
        publisher: attribute(&text, "Identity", "Publisher")?,
        id: attribute(&text, "Application", "Id")?,
    })
}

/// The name by which the system activates the package in `bundle`, `<family>!<application>`. `None` for a folder
/// that is not a package: its app cannot be opened from here.
pub fn application(bundle: &Path) -> Option<String> {
    let path = bundle.join(MANIFEST);
    if std::fs::metadata(&path).ok()?.len() > MAX_MANIFEST {
        return None;
    }
    let app = read_manifest(&std::fs::read_to_string(path).ok()?)?;
    let (mut name, mut publisher) = (wide(&app.name), wide(&app.publisher));
    let id = PACKAGE_ID {
        name: name.as_mut_ptr(),
        publisher: publisher.as_mut_ptr(),
        ..PACKAGE_ID::default()
    };
    // A family name has at most 64 characters.
    let mut family = [0_u16; 128];
    let mut len = family.len() as u32;
    // SAFETY: two NUL-terminated names that outlive the call and a buffer of `len` units.
    if unsafe { PackageFamilyNameFromId(&id, &mut len, family.as_mut_ptr()) } != 0 {
        return None;
    }
    let family = String::from_utf16_lossy(&family[..(len as usize).saturating_sub(1)]);
    Some(format!("{family}!{}", app.id))
}

/// How an app is opened.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum Target {
    /// The name of [`application`].
    Package(String),
    /// The program its record says, checked (registry §10.1, `open`).
    Program(PathBuf),
}

/// `None` for a folder that is not a package, of an app whose record in `installed` says no program or one that does
/// not pass: it cannot be opened from here.
pub fn target(installed: Option<&Path>, app: &str, bundle: &Path) -> Option<Target> {
    application(bundle)
        .map(Target::Package)
        .or_else(|| nu9ve_ipc::installed::opener(installed?, app).map(Target::Program))
}

impl Target {
    /// With a URL, or with `arguments`. The URL goes to a program as its only argument, which is how the system gives
    /// it one of its own scheme.
    fn start(&self, url: Option<&str>, arguments: &str) -> Result<(), String> {
        match self {
            Self::Package(application) => activate(application, url, arguments),
            Self::Program(program) => {
                let argument = url.unwrap_or(arguments);
                Command::new(program)
                    .args((!argument.is_empty()).then_some(argument))
                    .current_dir(program.parent().unwrap_or(program))
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .spawn()
                    .map(drop)
                    .map_err(|e| format!("its program: {e}"))
            }
        }
    }
}

/// The start of every COM table.
#[repr(C)]
struct Unknown {
    query: usize,
    add_ref: usize,
    release: unsafe extern "system" fn(*mut c_void) -> u32,
}

/// `IApplicationActivationManager`.
#[repr(C)]
struct Activation {
    base: Unknown,
    application: unsafe extern "system" fn(*mut c_void, PCWSTR, PCWSTR, i32, *mut u32) -> HRESULT,
    file: usize,
    protocol: unsafe extern "system" fn(*mut c_void, PCWSTR, *mut c_void, *mut u32) -> HRESULT,
}

const IID_ACTIVATION: GUID = GUID::from_u128(0x2e941141_7f97_4756_ba1d_9decde894a3d);
const IID_SHELL_ITEM: GUID = GUID::from_u128(0x43826d1e_e718_42ee_bc55_a1e261c37bfe);
const IID_SHELL_ITEM_ARRAY: GUID = GUID::from_u128(0xb63ea76d_1f85_456f_a19c_48159efa858b);

/// A COM object of ours, released on drop.
struct Object(*mut c_void);

impl Object {
    /// The object a call wrote in `made`, or the call that failed.
    fn from(call: &str, status: HRESULT, made: *mut c_void) -> Result<Self, String> {
        if status < 0 || made.is_null() {
            return Err(format!("{call}: {status:#010x}"));
        }
        Ok(Self(made))
    }
}

impl Drop for Object {
    fn drop(&mut self) {
        // SAFETY: a live COM object, whose table starts with IUnknown's; our one reference.
        unsafe { ((**self.0.cast::<*const Unknown>()).release)(self.0) };
    }
}

/// COM on this thread while it lives.
struct Com;

impl Com {
    fn start() -> Self {
        // SAFETY: a thread of ours; undone in Drop. Its failure shows in the calls after it.
        unsafe { CoInitializeEx(ptr::null(), COINIT_APARTMENTTHREADED as u32) };
        Self
    }
}

impl Drop for Com {
    fn drop(&mut self) {
        // SAFETY: the pair of `start`, on the same thread.
        unsafe { CoUninitialize() };
    }
}

/// The one-item list with a URL that `ActivateForProtocol` takes.
fn url_items(url: &str) -> Result<Object, String> {
    let url = wide(url);
    let mut item = ptr::null_mut();
    // SAFETY: a NUL-terminated text and an out pointer.
    let status = unsafe {
        SHCreateItemFromParsingName(url.as_ptr(), ptr::null_mut(), &IID_SHELL_ITEM, &mut item)
    };
    let item = Object::from("SHCreateItemFromParsingName", status, item)?;
    let mut items = ptr::null_mut();
    // SAFETY: a live shell item and an out pointer; the list keeps its own reference.
    let status =
        unsafe { SHCreateShellItemArrayFromShellItem(item.0, &IID_SHELL_ITEM_ARRAY, &mut items) };
    Object::from("SHCreateShellItemArrayFromShellItem", status, items)
}

/// Activates that application and no other, with a URL or with `arguments`.
fn activate(application: &str, url: Option<&str>, arguments: &str) -> Result<(), String> {
    let _com = Com::start();
    let mut manager = ptr::null_mut();
    // SAFETY: a class and an interface of the system, and an out pointer.
    let status = unsafe {
        CoCreateInstance(
            &ApplicationActivationManager,
            ptr::null_mut(),
            CLSCTX_LOCAL_SERVER,
            &IID_ACTIVATION,
            &mut manager,
        )
    };
    let manager = Object::from("ApplicationActivationManager", status, manager)?;
    // SAFETY: an IApplicationActivationManager, whose table is `Activation`.
    let table = unsafe { &**manager.0.cast::<*const Activation>() };
    let application = wide(application);
    let mut pid = 0;
    let (call, status) = if let Some(url) = url {
        let items = url_items(url)?;
        // SAFETY: the object of `table`, a NUL-terminated name, a live list and an out pointer.
        let status =
            unsafe { (table.protocol)(manager.0, application.as_ptr(), items.0, &mut pid) };
        ("ActivateForProtocol", status)
    } else {
        let arguments = wide(arguments);
        // SAFETY: the object of `table`, two NUL-terminated texts and an out pointer.
        let status = unsafe {
            (table.application)(
                manager.0,
                application.as_ptr(),
                arguments.as_ptr(),
                AO_NONE,
                &mut pid,
            )
        };
        ("ActivateApplication", status)
    };
    if status < 0 {
        return Err(format!("{call}: {status:#010x}"));
    }
    Ok(())
}

/// The executable of a process this user can ask about.
fn image(pid: u32) -> Option<PathBuf> {
    // SAFETY: a plain open by pid; the result is checked.
    let process = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) };
    if process.is_null() {
        return None;
    }
    let mut name = vec![0_u16; 32 * 1024];
    let mut size = name.len() as u32;
    // SAFETY: an open process and a buffer of `size` units; the handle is closed once.
    let named = unsafe {
        let named = QueryFullProcessImageNameW(process, 0, name.as_mut_ptr(), &mut size);
        CloseHandle(process);
        named
    };
    (named != 0).then(|| PathBuf::from(String::from_utf16_lossy(&name[..size as usize])))
}

/// Whether `path` is in the folder `bundle`, whatever the case and the `\\?\` of a canonical path.
fn inside(path: &Path, bundle: &Path) -> bool {
    let plain = |p: &Path| {
        let text = p.to_string_lossy().to_lowercase();
        PathBuf::from(text.strip_prefix(r"\\?\").unwrap_or(&text))
    };
    plain(path).starts_with(plain(bundle))
}

fn window_image(window: HWND) -> Option<PathBuf> {
    let mut pid = 0;
    // SAFETY: a window handle, which may be gone (then the pid stays 0), and an out pointer.
    unsafe { GetWindowThreadProcessId(window, &mut pid) };
    (pid != 0).then(|| image(pid)).flatten()
}

/// `Ok` when the window in front is the app's; otherwise what is.
fn in_front(bundle: &Path) -> Result<(), Option<String>> {
    // SAFETY: no arguments; null when there is none.
    let front = unsafe { GetForegroundWindow() };
    match window_image(front) {
        Some(p) if inside(&p, bundle) => Ok(()),
        other => Err(other.map(|p| p.to_string_lossy().into_owned())),
    }
}

/// The app's main window the person sees, minimized too: the one closest to the front.
fn main_window(bundle: &Path) -> Option<HWND> {
    unsafe extern "system" fn collect(window: HWND, list: LPARAM) -> BOOL {
        // SAFETY: a window of the enumeration, and the list of the caller below.
        unsafe {
            if IsWindowVisible(window) != 0 && GetWindow(window, GW_OWNER).is_null() {
                (*(list as *mut Vec<HWND>)).push(window);
            }
        }
        1
    }
    let mut windows: Vec<HWND> = Vec::new();
    // SAFETY: the callback runs before this returns, with a pointer to `windows`.
    unsafe { EnumWindows(Some(collect), &raw mut windows as LPARAM) };
    windows
        .into_iter()
        .find(|w| window_image(*w).is_some_and(|p| inside(&p, bundle)))
}

fn send(inputs: &[INPUT]) -> bool {
    // SAFETY: a list of initialized inputs and their size.
    let sent = unsafe {
        SendInput(
            inputs.len() as u32,
            inputs.as_ptr(),
            size_of::<INPUT>() as i32,
        )
    };
    sent as usize == inputs.len()
}

/// Windows lets only the process of the last input change what is in front. The last input was a pad, which it
/// does not know, so the agent makes one that moves nothing, and hands the right over to the app it opens.
fn may_take_the_front() {
    // A mouse event with no movement and no button.
    let nothing = INPUT {
        r#type: INPUT_MOUSE,
        ..INPUT::default()
    };
    send(&[nothing]);
    // SAFETY: no pointers.
    unsafe { AllowSetForegroundWindow(ASFW_ANY) };
}

fn raise(window: HWND) {
    // SAFETY: a window handle; one that is gone makes these fail.
    unsafe {
        if IsIconic(window) != 0 {
            ShowWindow(window, SW_RESTORE);
        }
        SetForegroundWindow(window);
    }
}

/// Opens the app and, with `keys`, sends them once it is in front. Blocks: call it on a thread. Every open
/// leaves a line in the agent's log with what it came to.
pub fn open(app: &str, bundle: &Path, url: Option<&str>, keys: Option<&str>, hidden: bool) {
    let log = |m: String| super::serve::log(&format!("suite page: open {app}: {m}"));
    let installed = nu9ve_ipc::installed::default_dir();
    let Some(target) = target(installed.as_deref(), app, bundle) else {
        log("its folder is not a package, and its record says no program to open".into());
        return;
    };
    if hidden {
        match target.start(url, HIDDEN) {
            Ok(()) => log("opened hidden".into()),
            Err(e) => log(e),
        }
        return;
    }
    let had_window = main_window(bundle).is_some();
    let start = Instant::now();
    let opened = bring_to_front(
        |tries| {
            may_take_the_front();
            // The second try only activates it: the URL went with the first one.
            match (url.filter(|_| tries == 1), main_window(bundle)) {
                (None, Some(window)) => {
                    raise(window);
                    Ok(())
                }
                (url, _) => target.start(url, ""),
            }
        },
        || in_front(bundle),
        if had_window { FRONT_RUNNING } else { FRONT_NEW },
        FRONT_POLL,
    );
    let took = start.elapsed().as_millis();
    let was = if had_window {
        "with a window"
    } else {
        "with no window"
    };
    match &opened {
        Opened::Front(1) => log(format!("in front in {took} ms ({was})")),
        Opened::Front(n) => log(format!("in front after {n} opens, {took} ms ({was})")),
        Opened::NotFront(other) => log(format!(
            "opened twice but not in front after {took} ms ({was}); in front: {}",
            other.as_deref().unwrap_or("unknown")
        )),
        Opened::Failed(e) => log(format!("failed twice ({was}): {e}")),
    }
    let Some(chord) = keys.and_then(keys::parse).and_then(keys::chord) else {
        return;
    };
    std::thread::sleep(if had_window {
        SETTLE_RUNNING
    } else {
        SETTLE_NEW
    });
    // Keys go to whatever is in front: only if that is still the app.
    if in_front(bundle).is_err() {
        log("not in front: no shortcut sent".into());
    } else if !send(&presses(chord)) {
        log("Windows did not take its shortcut".into());
    }
}

/// A chord down and up: the modifiers around the key.
fn presses(chord: Chord) -> Vec<INPUT> {
    let key = |vk: u16, up: bool| {
        let mut input = INPUT {
            r#type: INPUT_KEYBOARD,
            ..INPUT::default()
        };
        let mut flags = if up { KEYEVENTF_KEYUP } else { 0 };
        if keys::EXTENDED.contains(&vk) {
            flags |= KEYEVENTF_EXTENDEDKEY;
        }
        input.Anonymous.ki = KEYBDINPUT {
            wVk: vk,
            dwFlags: flags,
            ..KEYBDINPUT::default()
        };
        input
    };
    let held = chord.modifiers();
    let mut out: Vec<INPUT> = held.iter().map(|m| key(*m, false)).collect();
    out.push(key(chord.key, false));
    out.push(key(chord.key, true));
    out.extend(held.iter().rev().map(|m| key(*m, true)));
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    const XML: &str = r#"<?xml version="1.0"?>
<!-- <Identity Name="no" Publisher="CN=no"/> -->
<Package xmlns:uap="x">
  <Identity Version="1.0.0.0"
     Name='app.example.demo' Publisher="CN=Demo &amp; Co (local)" />
  <Applications><!-- one --><Application Id="Demo" Executable="Demo.exe"/>
  <Application Id="Other" Executable="Other.exe"/></Applications>
</Package>"#;

    #[test]
    fn the_manifest_names_the_first_application() {
        assert_eq!(
            read_manifest(XML),
            Some(Application {
                name: "app.example.demo".into(),
                publisher: "CN=Demo & Co (local)".into(),
                id: "Demo".into()
            })
        );
        for broken in [
            "",
            "<Package/>",
            "<Identity Name='a'/><Application Id='b'/>",
            "<Identity Name='a' Publisher='b'/><Applications/>",
            "<Identity Name='a",
            "<!-- <Identity",
        ] {
            assert_eq!(read_manifest(broken), None, "{broken}");
        }
    }

    #[test]
    fn a_package_has_the_name_windows_gives_it() {
        let tmp = tempfile::tempdir().unwrap();
        assert_eq!(application(tmp.path()), None, "no manifest");
        // The publisher of Windows's own apps, whose hash is the one in every `…_8wekyb3d8bbwe`.
        let publisher =
            "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US";
        std::fs::write(
            tmp.path().join(MANIFEST),
            format!("<Identity Name='Demo.App' Publisher='{publisher}'/><Application Id='App'/>"),
        )
        .unwrap();
        assert_eq!(
            application(tmp.path()).as_deref(),
            Some("Demo.App_8wekyb3d8bbwe!App")
        );
    }

    #[test]
    fn an_app_outside_a_package_opens_with_the_program_of_its_record() {
        use nu9ve_ipc::installed::{Installed, Serve, publish_with};
        let (apps, root) = (tempfile::tempdir().unwrap(), tempfile::tempdir().unwrap());
        let bundle = root.path().join("Demo");
        std::fs::create_dir(&bundle).unwrap();
        let system = std::env::var_os("SystemRoot").unwrap();
        let command = Path::new(&system).join("System32").join("where.exe");
        std::fs::copy(command, bundle.join("demo.exe")).unwrap();
        let record = Installed {
            app: "demo".into(),
            app_version: "1.0.0".into(),
            bundle: bundle.clone(),
            engine: "demo.exe".into(),
            serve: Serve::Lines,
            profile_arg: false,
            team_id: None,
            written_at: "2026-12-24T18:00:00Z".into(),
        };
        publish_with(apps.path(), &record, None, None).unwrap();
        assert_eq!(target(Some(apps.path()), "demo", &bundle), None);
        publish_with(apps.path(), &record, None, Some("demo.exe")).unwrap();
        let found = target(Some(apps.path()), "demo", &bundle).unwrap();
        assert!(matches!(&found, Target::Program(p) if p.ends_with(r"Demo\demo.exe")));
        found.start(None, "").unwrap();
        found.start(Some("demo://open"), "").unwrap();
        let gone = Target::Program(bundle.join("gone.exe"));
        assert!(gone.start(None, HIDDEN).is_err());
    }

    #[test]
    fn a_process_is_inside_its_folder_and_not_beside_it() {
        let me = std::env::current_exe().unwrap();
        let mine = image(std::process::id()).unwrap();
        let folder = std::fs::canonicalize(me.parent().unwrap()).unwrap();
        assert!(inside(&mine, &folder));
        assert!(!inside(&mine, &folder.join("other")));
        assert!(!inside(
            Path::new(r"C:\Apps\demo2\a.exe"),
            Path::new(r"C:\Apps\demo")
        ));
        assert!(main_window(Path::new(r"C:\nonexistent\app")).is_none());
        assert!(in_front(Path::new(r"C:\nonexistent\app")).is_err());
        assert_eq!(image(0), None);
    }

    #[test]
    fn a_shortcut_holds_its_modifiers_around_the_key() {
        let chord = keys::chord(keys::parse("cmd+shift+k").unwrap()).unwrap();
        let codes: Vec<(u16, bool)> = presses(chord)
            .iter()
            .map(|i| {
                // SAFETY: every input is a keyboard one.
                let k = unsafe { i.Anonymous.ki };
                (k.wVk, k.dwFlags & KEYEVENTF_KEYUP != 0)
            })
            .collect();
        assert_eq!(
            codes,
            [
                (0x11, false),
                (0x10, false),
                (0x4b, false),
                (0x4b, true),
                (0x10, true),
                (0x11, true)
            ]
        );
    }

    #[test]
    fn an_application_that_is_not_there_fails_and_a_url_makes_a_list() {
        let missing = activate("Demo.App_8wekyb3d8bbwe!App", None, "");
        assert!(missing.is_err());
        let _com = Com::start();
        url_items("ms-settings:display").map(drop).unwrap();
    }

    /// By hand, with a package that is closed and full trust: it takes the screen for some seconds.
    /// `NU9VE_TEST_BUNDLE=<its folder> cargo test -p nu9ve-mcp --lib brings_a_real -- --ignored --nocapture`
    #[test]
    #[ignore = "opens a real app on the person's screen"]
    fn brings_a_real_package_to_the_front() {
        let bundle = PathBuf::from(std::env::var("NU9VE_TEST_BUNDLE").unwrap());
        assert!(main_window(&bundle).is_none(), "close it first");
        // SAFETY: no arguments.
        let before = unsafe { GetForegroundWindow() };
        open("test", &bundle, None, None, false);
        let fresh = in_front(&bundle);
        // Behind what was in front, and then minimized.
        raise(before);
        std::thread::sleep(Duration::from_millis(500));
        let behind = in_front(&bundle).is_err();
        open("test", &bundle, None, None, false);
        let raised = in_front(&bundle);
        if let Some(w) = main_window(&bundle) {
            // SAFETY: a window handle.
            unsafe { ShowWindow(w, 6) };
        }
        std::thread::sleep(Duration::from_millis(500));
        let minimized = in_front(&bundle).is_err();
        open("test", &bundle, None, None, false);
        let restored = in_front(&bundle);
        raise(before);
        eprintln!(
            "fresh {fresh:?}, raised {raised:?} from behind {behind}, restored {restored:?} from minimized {minimized}"
        );
        assert!(fresh.is_ok() && raised.is_ok() && restored.is_ok());
    }
}
