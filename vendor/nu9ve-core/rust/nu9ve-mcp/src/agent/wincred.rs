//! The agent's secrets on Windows: generic credentials of this user in the Credential Manager, the pair of
//! the macOS keychain. The target is `<service>/<account>`; they stay on this machine and do not roam.

use std::io;
use std::ptr;
use windows_sys::Win32::Foundation::{ERROR_NOT_FOUND, FILETIME};
use windows_sys::Win32::Security::Credentials::{
    CRED_MAX_CREDENTIAL_BLOB_SIZE, CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC, CREDENTIALW,
    CredDeleteW, CredFree, CredReadW, CredWriteW,
};

fn wide(text: &str) -> io::Result<Vec<u16>> {
    if text.contains('\0') {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    Ok(text.encode_utf16().chain(Some(0)).collect())
}

fn target(service: &str, account: &str) -> io::Result<Vec<u16>> {
    wide(&format!("{service}/{account}"))
}

/// The system's last error; `None` when it says there is no such credential.
fn missing_or_error() -> Option<io::Error> {
    let e = io::Error::last_os_error();
    (e.raw_os_error() != Some(ERROR_NOT_FOUND as i32))
        .then(|| io::Error::new(e.kind(), format!("credential manager: {e}")))
}

pub fn get(service: &str, account: &str) -> io::Result<Option<Vec<u8>>> {
    let target = target(service, account)?;
    let mut found: *mut CREDENTIALW = ptr::null_mut();
    // SAFETY: a NUL-terminated target and an out pointer, freed below.
    if unsafe { CredReadW(target.as_ptr(), CRED_TYPE_GENERIC, 0, &mut found) } == 0 {
        return missing_or_error().map_or(Ok(None), Err);
    }
    // SAFETY: CredReadW gave a CREDENTIALW whose blob is `CredentialBlobSize` bytes, valid until CredFree;
    // an empty blob may be null and is not read.
    let bytes = unsafe {
        let c = &*found;
        let bytes = if c.CredentialBlobSize == 0 || c.CredentialBlob.is_null() {
            Vec::new()
        } else {
            std::slice::from_raw_parts(c.CredentialBlob, c.CredentialBlobSize as usize).to_vec()
        };
        CredFree(found.cast());
        bytes
    };
    Ok(Some(bytes))
}

pub fn set(service: &str, account: &str, secret: &[u8]) -> io::Result<()> {
    if secret.len() > CRED_MAX_CREDENTIAL_BLOB_SIZE as usize {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "the secret does not fit in the credential manager",
        ));
    }
    let mut target = target(service, account)?;
    let mut user = wide(account)?;
    let mut blob = secret.to_vec();
    let credential = CREDENTIALW {
        Flags: 0,
        Type: CRED_TYPE_GENERIC,
        TargetName: target.as_mut_ptr(),
        Comment: ptr::null_mut(),
        LastWritten: FILETIME::default(),
        CredentialBlobSize: blob.len() as u32,
        CredentialBlob: blob.as_mut_ptr(),
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        AttributeCount: 0,
        Attributes: ptr::null_mut(),
        TargetAlias: ptr::null_mut(),
        UserName: user.as_mut_ptr(),
    };
    // SAFETY: every pointer is null or a buffer that outlives the call.
    if unsafe { CredWriteW(&credential, 0) } == 0 {
        let e = io::Error::last_os_error();
        return Err(io::Error::new(e.kind(), format!("credential manager: {e}")));
    }
    Ok(())
}

/// Deletes it; one that is not there is already deleted.
pub fn delete(service: &str, account: &str) -> io::Result<()> {
    let target = target(service, account)?;
    // SAFETY: a NUL-terminated target.
    if unsafe { CredDeleteW(target.as_ptr(), CRED_TYPE_GENERIC, 0) } == 0 {
        return missing_or_error().map_or(Ok(()), Err);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Against the real Credential Manager, under a service of its own that it deletes even if it fails.
    #[test]
    fn a_secret_is_written_read_replaced_and_deleted() {
        struct Clean(String);
        impl Drop for Clean {
            fn drop(&mut self) {
                let _ = delete(&self.0, "test");
            }
        }
        let random = nu9ve_json::random_bytes::<8>().unwrap();
        let service = format!("xyz.nu9ve.test-{:016x}", u64::from_be_bytes(random));
        let clean = Clean(service.clone());
        assert_eq!(get(&service, "test").unwrap(), None);
        delete(&service, "test").unwrap();
        set(&service, "test", b"one").unwrap();
        assert_eq!(get(&service, "test").unwrap().unwrap(), b"one");
        set(&service, "test", b"two\0three").unwrap();
        assert_eq!(get(&service, "test").unwrap().unwrap(), b"two\0three");
        assert!(set(&service, "test", &[0; 4096]).is_err());
        drop(clean);
        assert_eq!(get(&service, "test").unwrap(), None);
    }
}
