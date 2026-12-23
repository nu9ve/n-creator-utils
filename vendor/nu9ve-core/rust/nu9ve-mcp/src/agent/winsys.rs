//! What the agent asks Windows about this session: who can change a file, how long the machine has been awake, and
//! whether the person is using it.

use std::io;
use std::os::windows::fs::OpenOptionsExt;
use std::os::windows::io::AsRawHandle;
use std::path::Path;
use std::ptr;
use std::time::Duration;
use windows_sys::Win32::Foundation::LocalFree;
use windows_sys::Win32::Security::Authorization::{
    ConvertSidToStringSidW, GetSecurityInfo, SE_FILE_OBJECT,
};
use windows_sys::Win32::Security::{
    ACCESS_ALLOWED_ACE, ACE_HEADER, ACL, DACL_SECURITY_INFORMATION, GetAce, INHERIT_ONLY_ACE,
    OWNER_SECURITY_INFORMATION, PSECURITY_DESCRIPTOR, PSID,
};
use windows_sys::Win32::Storage::FileSystem::{
    DELETE, FILE_APPEND_DATA, FILE_DELETE_CHILD, FILE_FLAG_BACKUP_SEMANTICS, FILE_WRITE_DATA,
    READ_CONTROL, WRITE_DAC, WRITE_OWNER,
};
use windows_sys::Win32::System::Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS};
use windows_sys::Win32::System::SystemInformation::GetTickCount;
use windows_sys::Win32::System::WindowsProgramming::QueryUnbiasedInterruptTime;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{GetLastInputInfo, LASTINPUTINFO};

/// SYSTEM, the administrators and TrustedInstaller: they can change any file of this machine anyway.
const SYSTEM_SIDS: [&str; 3] = [
    "S-1-5-18",
    "S-1-5-32-544",
    "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464",
];
/// The owner's own rights: the owner is checked apart.
const OWNER_RIGHTS: &str = "S-1-3-4";
const GENERIC_ALL: u32 = 0x1000_0000;
const GENERIC_WRITE: u32 = 0x4000_0000;
/// Any of these changes a file, or puts another in its place in a folder.
const CHANGES: u32 = FILE_WRITE_DATA
    | FILE_APPEND_DATA
    | FILE_DELETE_CHILD
    | DELETE
    | WRITE_DAC
    | WRITE_OWNER
    | GENERIC_ALL
    | GENERIC_WRITE;
const ACCESS_ALLOWED: u8 = 0;
/// The kinds of entry that only take rights away: deny, and deny for an object or with a condition.
const DENIED: [u8; 4] = [1, 6, 10, 12];

/// # Safety
/// `sid` is a valid SID.
unsafe fn sid_text(sid: PSID) -> io::Result<String> {
    let mut text: *mut u16 = ptr::null_mut();
    // SAFETY: a valid SID by contract, and an out pointer freed below.
    if unsafe { ConvertSidToStringSidW(sid, &mut text) } == 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: the system gave a NUL-terminated string, freed once.
    unsafe {
        let len = (0..).take_while(|i| *text.add(*i) != 0).count();
        let out = String::from_utf16_lossy(std::slice::from_raw_parts(text, len));
        LocalFree(text.cast());
        Ok(out)
    }
}

struct Descriptor(PSECURITY_DESCRIPTOR);
impl Drop for Descriptor {
    fn drop(&mut self) {
        // SAFETY: from GetSecurityInfo, freed once.
        unsafe { LocalFree(self.0) };
    }
}

/// Whether only this user (and the system) owns and can change a file or folder. `Ok(false)` when anyone else can.
pub fn only_this_user(path: &Path) -> io::Result<bool> {
    let user = nu9ve_ipc::pipe::current_user_sid()?;
    let trusted = |sid: &str| sid == user || SYSTEM_SIDS.contains(&sid);
    let file = std::fs::OpenOptions::new()
        .access_mode(READ_CONTROL)
        // Without it, a folder does not open.
        .custom_flags(FILE_FLAG_BACKUP_SEMANTICS)
        .open(path)?;
    let mut owner: PSID = ptr::null_mut();
    let mut dacl: *mut ACL = ptr::null_mut();
    let mut descriptor: PSECURITY_DESCRIPTOR = ptr::null_mut();
    // SAFETY: an open handle with READ_CONTROL and out pointers; owner and dacl point into the descriptor.
    let code = unsafe {
        GetSecurityInfo(
            file.as_raw_handle(),
            SE_FILE_OBJECT,
            OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
            &mut owner,
            ptr::null_mut(),
            &mut dacl,
            ptr::null_mut(),
            &mut descriptor,
        )
    };
    if code != 0 {
        return Err(io::Error::from_raw_os_error(code as i32));
    }
    let _descriptor = Descriptor(descriptor);
    // No list at all lets everyone in.
    if owner.is_null() || dacl.is_null() {
        return Ok(false);
    }
    // SAFETY: the owner lives in the descriptor.
    if !trusted(&unsafe { sid_text(owner) }?) {
        return Ok(false);
    }
    // SAFETY: the list lives in the descriptor.
    for i in 0..u32::from(unsafe { (*dacl).AceCount }) {
        let mut ace: *mut core::ffi::c_void = ptr::null_mut();
        // SAFETY: `i` is within the list.
        if unsafe { GetAce(dacl, i, &mut ace) } == 0 {
            return Err(io::Error::last_os_error());
        }
        // SAFETY: every entry starts with its header.
        let header = unsafe { ptr::read_unaligned(ace.cast::<ACE_HEADER>()) };
        // An inherit-only entry is for what is created inside, not for this folder.
        if DENIED.contains(&header.AceType) || u32::from(header.AceFlags) & INHERIT_ONLY_ACE != 0 {
            continue;
        }
        // Rights with a condition or for an object: not worth reading, nobody puts them here.
        if header.AceType != ACCESS_ALLOWED {
            return Ok(false);
        }
        let entry = ace.cast::<ACCESS_ALLOWED_ACE>();
        // SAFETY: the type says it is an ACCESS_ALLOWED_ACE, whose SID starts at SidStart.
        let (mask, sid) = unsafe {
            (
                ptr::read_unaligned(&raw const (*entry).Mask),
                sid_text((&raw mut (*entry).SidStart).cast())?,
            )
        };
        if mask & CHANGES != 0 && !trusted(&sid) && sid != OWNER_RIGHTS {
            return Ok(false);
        }
    }
    Ok(true)
}

/// How long the machine has been awake since it started: it stops while it sleeps, unlike `Instant` on Windows.
pub fn awake() -> Duration {
    let mut ticks = 0u64;
    // SAFETY: an out integer, in units of 100 ns.
    unsafe { QueryUnbiasedInterruptTime(&mut ticks) };
    Duration::from_nanos(ticks.saturating_mul(100))
}

/// Since the last input of this session, if the system says.
pub fn idle() -> Option<Duration> {
    let mut info = LASTINPUTINFO {
        cbSize: size_of::<LASTINPUTINFO>() as u32,
        dwTime: 0,
    };
    // SAFETY: a struct with its size; both clocks are the same 32-bit counter, which wraps.
    unsafe {
        (GetLastInputInfo(&mut info) != 0)
            .then(|| Duration::from_millis(GetTickCount().wrapping_sub(info.dwTime).into()))
    }
}

/// Whether Battery Saver is on.
pub fn battery_saver() -> bool {
    // SAFETY: a plain struct the system fills.
    unsafe {
        let mut status: SYSTEM_POWER_STATUS = std::mem::zeroed();
        GetSystemPowerStatus(&mut status) != 0 && status.SystemStatusFlag == 1
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn icacls(path: &Path, args: &[&str]) {
        let out = std::process::Command::new("icacls")
            .arg(path)
            .args(args)
            .output()
            .unwrap();
        assert!(out.status.success(), "{out:?}");
    }

    #[test]
    fn a_file_or_folder_others_can_change_is_not_only_ours() {
        let tmp = tempfile::tempdir().unwrap();
        let dir = tmp.path().join("agent");
        std::fs::create_dir(&dir).unwrap();
        let file = dir.join("module.exe");
        std::fs::write(&file, b"x").unwrap();
        // The agent's path is canonical (`\\?\C:\…`).
        for path in [&dir, &file, &file.canonicalize().unwrap()] {
            assert!(only_this_user(path).unwrap(), "{}", path.display());
        }
        // Everyone may read and run it.
        icacls(&file, &["/grant", "*S-1-1-0:(RX)"]);
        assert!(only_this_user(&file).unwrap());
        icacls(&file, &["/grant", "*S-1-1-0:(M)"]);
        assert!(!only_this_user(&file).unwrap());
        // The users of the machine may add files to the folder.
        icacls(&dir, &["/grant", "*S-1-5-32-545:(WD)"]);
        assert!(!only_this_user(&dir).unwrap());
        assert!(only_this_user(&dir.join("none")).is_err());
    }

    #[test]
    fn the_awake_clock_advances() {
        let before = awake();
        std::thread::sleep(Duration::from_millis(100));
        let gap = awake() - before;
        assert!(gap >= Duration::from_millis(50) && gap < Duration::from_secs(30));
    }
}
