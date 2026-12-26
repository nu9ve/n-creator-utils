//! The Windows half of [`crate::installed`] (contracts/nu9ve-registry-v1.md §10.4 and §10.6): who can write an
//! engine, who signed it, and where the package of an app is after an update moved it.
//!
//! A package (MSIX) is one Windows verified when it installed it, in a folder only the system writes: its full name
//! carries who published it. Outside a package, the engine has its own Authenticode signature. Both give the same
//! **publisher id**: the 13 characters Windows makes from the subject of the certificate, the end of a package's
//! family name.

use std::ffi::{OsString, c_void};
use std::io;
use std::os::windows::ffi::{OsStrExt, OsStringExt};
use std::path::{Component, Path, PathBuf, Prefix};
use std::ptr;

use windows_sys::Win32::Foundation::{
    ERROR_INSUFFICIENT_BUFFER, ERROR_SUCCESS, GENERIC_ALL, GENERIC_WRITE, HLOCAL, LocalFree,
    WIN32_ERROR,
};
use windows_sys::Win32::Security::Authorization::{
    ConvertStringSidToSidW, GetNamedSecurityInfoW, SE_FILE_OBJECT,
};
use windows_sys::Win32::Security::Cryptography::{
    CERT_NAME_STR_REVERSE_FLAG, CERT_X500_NAME_STR, CertNameToStrW, X509_ASN_ENCODING,
};
use windows_sys::Win32::Security::WinTrust::{
    WINTRUST_ACTION_GENERIC_VERIFY_V2, WINTRUST_DATA, WINTRUST_FILE_INFO,
    WTD_CACHE_ONLY_URL_RETRIEVAL, WTD_CHOICE_FILE, WTD_REVOKE_NONE, WTD_STATEACTION_CLOSE,
    WTD_STATEACTION_VERIFY, WTD_UI_NONE, WTHelperGetProvCertFromChain,
    WTHelperGetProvSignerFromChain, WTHelperProvDataFromStateData, WinVerifyTrust,
};
use windows_sys::Win32::Security::{
    ACCESS_ALLOWED_ACE, ACE_HEADER, ACL, DACL_SECURITY_INFORMATION, EqualSid, GetAce,
    INHERIT_ONLY_ACE, OWNER_SECURITY_INFORMATION, PSECURITY_DESCRIPTOR, PSID,
};
use windows_sys::Win32::Storage::FileSystem::{
    DELETE, FILE_APPEND_DATA, FILE_WRITE_DATA, WRITE_DAC, WRITE_OWNER,
};
use windows_sys::Win32::Storage::Packaging::Appx::{
    GetPackagePathByFullName, GetPackagesByPackageFamily, GetStagedPackageOrigin, PACKAGE_ID,
    PackageFamilyNameFromFullName, PackageFamilyNameFromId, PackageOrigin_DeveloperUnsigned,
    PackageOrigin_Unknown, PackageOrigin_Unsigned,
};

fn wide(text: impl AsRef<std::ffi::OsStr>) -> Vec<u16> {
    text.as_ref().encode_wide().chain([0]).collect()
}

/// A text of the package functions, which first say how long it is. Without its final NUL.
fn filled(call: impl Fn(*mut u32, *mut u16) -> WIN32_ERROR) -> Option<Vec<u16>> {
    let mut length = 0;
    if call(&mut length, ptr::null_mut()) != ERROR_INSUFFICIENT_BUFFER {
        return None;
    }
    let mut buffer = vec![0u16; length as usize];
    if call(&mut length, buffer.as_mut_ptr()) != ERROR_SUCCESS {
        return None;
    }
    let end = buffer.iter().position(|unit| *unit == 0)?;
    buffer.truncate(end);
    Some(buffer)
}

/// `C:\…` for `\\?\C:\…`: what `canonicalize` gives, as a person and every program read it.
pub(crate) fn plain(path: PathBuf) -> PathBuf {
    let mut parts = path.components();
    let Some(Component::Prefix(prefix)) = parts.next() else {
        return path;
    };
    let start = match prefix.kind() {
        Prefix::VerbatimDisk(letter) => format!("{}:", letter as char).into(),
        Prefix::VerbatimUNC(server, share) => {
            let mut start = OsString::from(r"\\");
            start.push(server);
            start.push(r"\");
            start.push(share);
            start
        }
        _ => return path,
    };
    let mut out = PathBuf::from(start);
    parts.for_each(|part| out.push(part));
    out
}

// ---------- Packages ----------

/// The full name of the package whose own folder is `folder`, if its name is one: `Name_1.2.3.4_x64__publisherid`.
fn full_name(folder: &Path) -> Option<Vec<u16>> {
    let name = folder.file_name()?;
    // A name of another shape is refused by the call.
    let name = wide(name);
    filled(|length, buffer| {
        // SAFETY: the name ends in NUL; `buffer` has room for `length` units, or is null with 0.
        unsafe { PackageFamilyNameFromFullName(name.as_ptr(), length, buffer) }
    })?;
    Some(name)
}

/// The folder of an installed package.
fn folder_of(full_name: &[u16]) -> Option<PathBuf> {
    let path = filled(|length, buffer| {
        // SAFETY: as in `full_name`.
        unsafe { GetPackagePathByFullName(full_name.as_ptr(), length, buffer) }
    })?;
    Some(OsString::from_wide(&path).into())
}

/// Where the package that was at `folder` is now: an update moves it to a folder with the new version. `None` when it
/// was not a package's folder, or the package is not installed.
pub(crate) fn moved(folder: &Path) -> Option<PathBuf> {
    let name = full_name(folder)?;
    let mut family = filled(|length, buffer| {
        // SAFETY: as in `full_name`.
        unsafe { PackageFamilyNameFromFullName(name.as_ptr(), length, buffer) }
    })?;
    family.push(0);
    let (mut count, mut length) = (0u32, 0u32);
    // SAFETY: the family ends in NUL. Without buffers it only says what they need.
    let status = unsafe {
        GetPackagesByPackageFamily(
            family.as_ptr(),
            &mut count,
            ptr::null_mut(),
            &mut length,
            ptr::null_mut(),
        )
    };
    if status != ERROR_INSUFFICIENT_BUFFER || count == 0 {
        return None;
    }
    let mut names = vec![ptr::null_mut::<u16>(); count as usize];
    let mut texts = vec![0u16; length as usize];
    // SAFETY: both buffers have the sizes the first call gave.
    let status = unsafe {
        GetPackagesByPackageFamily(
            family.as_ptr(),
            &mut count,
            names.as_mut_ptr(),
            &mut length,
            texts.as_mut_ptr(),
        )
    };
    if status != ERROR_SUCCESS {
        return None;
    }
    // The texts are one after another, each with its NUL. One package for each version and architecture installed.
    texts
        .split(|unit| *unit == 0)
        .filter(|text| !text.is_empty())
        .filter_map(|text| {
            let mut text = text.to_vec();
            text.push(0);
            folder_of(&text)
        })
        .find(|folder| folder.is_dir())
}

/// The publisher id of the package whose folder is `folder` (canonical), if Windows has it there and it is signed.
/// `None` when `folder` is not the folder of an installed package.
fn package_publisher(folder: &Path) -> Option<Result<String, &'static str>> {
    let name = full_name(folder)?;
    let real = std::fs::canonicalize(folder_of(&name)?).ok()?;
    if real != std::fs::canonicalize(folder).ok()? {
        return None;
    }
    let mut origin = PackageOrigin_Unknown;
    // SAFETY: the name ends in NUL and `origin` is ours.
    let status = unsafe { GetStagedPackageOrigin(name.as_ptr(), &mut origin) };
    // A folder registered by a developer has nothing that says who made it.
    if status != ERROR_SUCCESS
        || [
            PackageOrigin_Unknown,
            PackageOrigin_Unsigned,
            PackageOrigin_DeveloperUnsigned,
        ]
        .contains(&origin)
    {
        return Some(Err("signature_invalid"));
    }
    let text = String::from_utf16_lossy(&name[..name.len() - 1]);
    Some(
        text.rsplit_once('_')
            .map(|(_, publisher)| publisher.to_ascii_lowercase())
            .ok_or("signature_invalid"),
    )
}

/// The publisher id Windows gives to a certificate's subject (`CN=…, O=…`).
pub fn publisher_id(subject: &str) -> Option<String> {
    let (mut name, mut publisher) = (wide("nu9ve"), wide(subject));
    let id = PACKAGE_ID {
        name: name.as_mut_ptr(),
        publisher: publisher.as_mut_ptr(),
        ..Default::default()
    };
    let family = filled(|length, buffer| {
        // SAFETY: `id` and its texts outlive the call; `buffer` as in `full_name`.
        unsafe { PackageFamilyNameFromId(&id, length, buffer) }
    })?;
    String::from_utf16(&family)
        .ok()?
        .rsplit_once('_')
        .map(|(_, publisher)| publisher.to_owned())
}

// ---------- Authenticode ----------

/// The publisher id of the certificate that signed `file`, once Windows trusts the signature. It asks nobody on the
/// network, so a revoked certificate is only known if the system already knew.
fn authenticode_publisher(file: &Path) -> Result<String, &'static str> {
    const BAD: &str = "signature_invalid";
    let path = wide(file);
    let mut subject = WINTRUST_FILE_INFO {
        cbStruct: size_of::<WINTRUST_FILE_INFO>() as u32,
        pcwszFilePath: path.as_ptr(),
        ..Default::default()
    };
    let mut data = WINTRUST_DATA {
        cbStruct: size_of::<WINTRUST_DATA>() as u32,
        dwUIChoice: WTD_UI_NONE,
        fdwRevocationChecks: WTD_REVOKE_NONE,
        dwUnionChoice: WTD_CHOICE_FILE,
        dwStateAction: WTD_STATEACTION_VERIFY,
        dwProvFlags: WTD_CACHE_ONLY_URL_RETRIEVAL,
        ..Default::default()
    };
    data.Anonymous.pFile = &mut subject;
    let mut action = WINTRUST_ACTION_GENERIC_VERIFY_V2;
    // SAFETY: every structure says its size and outlives both calls; the state that the first one opens, which owns the
    // signer read here, is closed by the second.
    unsafe {
        let data = &raw mut data;
        let status = WinVerifyTrust(ptr::null_mut(), &mut action, data.cast());
        let publisher = if status == 0 {
            signer_subject((*data).hWVTStateData).and_then(|subject| publisher_id(&subject))
        } else {
            None
        };
        (*data).dwStateAction = WTD_STATEACTION_CLOSE;
        WinVerifyTrust(ptr::null_mut(), &mut action, data.cast());
        publisher.ok_or(BAD)
    }
}

/// The subject of the signer's certificate, written as a package's manifest writes its publisher.
///
/// # Safety
/// `state` is the open state of a [`WinVerifyTrust`] that succeeded.
unsafe fn signer_subject(state: *mut c_void) -> Option<String> {
    // SAFETY: the state is open, and each step is checked before the next one reads it.
    unsafe {
        let provider = WTHelperProvDataFromStateData(state);
        if provider.is_null() {
            return None;
        }
        let signer = WTHelperGetProvSignerFromChain(provider, 0, 0, 0);
        if signer.is_null() {
            return None;
        }
        let certificate = WTHelperGetProvCertFromChain(signer, 0);
        if certificate.is_null() || (*certificate).pCert.is_null() {
            return None;
        }
        let name = &raw const (*(*(*certificate).pCert).pCertInfo).Subject;
        let kind = CERT_X500_NAME_STR | CERT_NAME_STR_REVERSE_FLAG;
        let length = CertNameToStrW(X509_ASN_ENCODING, name, kind, ptr::null_mut(), 0);
        let mut text = vec![0u16; length as usize];
        CertNameToStrW(X509_ASN_ENCODING, name, kind, text.as_mut_ptr(), length);
        text.pop();
        String::from_utf16(&text).ok().filter(|t| !t.is_empty())
    }
}

/// Registry §10.4: what is at `path` (an app's folder or an executable) is signed by `publisher`. For a folder that is
/// not a package, `engine` is what has to be signed: Windows has no signature of a whole folder.
pub(crate) fn check_signature(
    path: &Path,
    engine: Option<&Path>,
    publisher: &str,
) -> Result<(), &'static str> {
    let of_package = path.ancestors().find_map(package_publisher);
    let found = match of_package {
        Some(found) => found?,
        None => authenticode_publisher(engine.unwrap_or(path))?,
    };
    if found == publisher {
        Ok(())
    } else {
        Err("team_mismatch")
    }
}

// ---------- Who can write it ----------

/// Memory of the system, given back on drop.
struct Local(*mut c_void);

impl Drop for Local {
    fn drop(&mut self) {
        // SAFETY: allocated by the system with LocalAlloc and freed once.
        unsafe { LocalFree(self.0 as HLOCAL) };
    }
}

/// Administrators, the system, the installer of Windows (which owns the packages), and «the owner» of an entry.
const TRUSTED: [&str; 4] = [
    "S-1-5-32-544",
    "S-1-5-18",
    "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464",
    "S-1-3-4",
];

/// Any of these lets one change the file or put another in its place.
const WRITES: u32 = FILE_WRITE_DATA
    | FILE_APPEND_DATA
    | DELETE
    | WRITE_DAC
    | WRITE_OWNER
    | GENERIC_WRITE
    | GENERIC_ALL;

/// The file belongs to the person or to the system, and nobody else can write it.
pub(crate) fn only_ours(file: &Path) -> io::Result<bool> {
    const ALLOWED: u8 = 0;
    const ALLOWED_CALLBACK: u8 = 9;
    let user = crate::pipe::user_sid_bytes()?;
    let mut sids = Vec::new();
    for text in TRUSTED {
        let mut sid: PSID = ptr::null_mut();
        // SAFETY: a NUL-terminated text; the SID it allocates is freed by `Local`.
        if unsafe { ConvertStringSidToSidW(wide(text).as_ptr(), &mut sid) } == 0 {
            return Err(io::Error::last_os_error());
        }
        sids.push(Local(sid));
    }
    // SAFETY: both are valid SIDs, `other` from the descriptor below.
    let ours = |other: PSID| unsafe {
        EqualSid(user.as_ptr() as PSID, other) != 0
            || sids.iter().any(|sid| EqualSid(sid.0, other) != 0)
    };
    let (mut owner, mut list): (PSID, *mut ACL) = (ptr::null_mut(), ptr::null_mut());
    let mut descriptor: PSECURITY_DESCRIPTOR = ptr::null_mut();
    // SAFETY: a NUL-terminated path and out pointers; `owner` and `list` point inside the descriptor.
    let status = unsafe {
        GetNamedSecurityInfoW(
            wide(file).as_ptr(),
            SE_FILE_OBJECT,
            OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
            &mut owner,
            ptr::null_mut(),
            &mut list,
            ptr::null_mut(),
            &mut descriptor,
        )
    };
    if status != ERROR_SUCCESS {
        return Err(io::Error::from_raw_os_error(status as i32));
    }
    let _descriptor = Local(descriptor);
    // Without a list anybody can do anything.
    if list.is_null() || owner.is_null() || !ours(owner) {
        return Ok(false);
    }
    // SAFETY: the list and its entries live in the descriptor; an allowed entry, with or without a condition, starts
    // like ACCESS_ALLOWED_ACE.
    unsafe {
        for index in 0..u32::from((*list).AceCount) {
            let mut entry: *mut c_void = ptr::null_mut();
            if GetAce(list, index, &mut entry) == 0 {
                return Err(io::Error::last_os_error());
            }
            let header = &*(entry as *const ACE_HEADER);
            if !matches!(header.AceType, ALLOWED | ALLOWED_CALLBACK)
                || u32::from(header.AceFlags) & INHERIT_ONLY_ACE != 0
            {
                continue;
            }
            let entry = entry as *const ACCESS_ALLOWED_ACE;
            let sid = &raw const (*entry).SidStart as PSID;
            if (*entry).Mask & WRITES != 0 && !ours(sid) {
                return Ok(false);
            }
        }
    }
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_publisher_id_is_the_one_windows_gives() {
        // Get-AppxPackage of packages signed with these.
        assert_eq!(
            publisher_id("CN=nu9ve dev (local)").as_deref(),
            Some("g49r0g1yd47fa")
        );
        assert_eq!(
            publisher_id(
                "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US"
            )
            .as_deref(),
            Some("8wekyb3d8bbwe")
        );
    }

    #[test]
    fn paths_read_as_a_person_writes_them() {
        for (from, to) in [
            (r"\\?\C:\Apps\a.exe", r"C:\Apps\a.exe"),
            (r"\\?\UNC\nas\media\a.exe", r"\\nas\media\a.exe"),
            (r"C:\Apps\a.exe", r"C:\Apps\a.exe"),
        ] {
            assert_eq!(plain(from.into()), Path::new(to));
        }
    }

    #[test]
    fn a_folder_that_is_not_a_package_has_no_name_nor_place() {
        assert_eq!(full_name(Path::new(r"C:\Windows")), None);
        assert_eq!(moved(Path::new(r"C:\Windows")), None);
        assert_eq!(
            moved(Path::new(
                r"C:\Program Files\WindowsApps\app.nu9ve.nobody_1.0.0.0_x64__g49r0g1yd47fa"
            )),
            None
        );
    }

    #[test]
    fn the_signature_of_a_program_of_windows() {
        // This very test has none.
        let me = std::env::current_exe().unwrap();
        assert_eq!(
            check_signature(&me, None, "8wekyb3d8bbwe"),
            Err("signature_invalid")
        );
    }
}
