//! Kernel handles and events shared by the Windows parts of this crate.

use std::io;
use std::ptr;
use std::time::Duration;

use windows_sys::Win32::Foundation::{CloseHandle, HANDLE, INVALID_HANDLE_VALUE, WAIT_OBJECT_0};
use windows_sys::Win32::System::Threading::{
    CreateEventW, INFINITE, ResetEvent, SetEvent, WaitForMultipleObjects, WaitForSingleObject,
};

/// Owned kernel handle, closed on drop.
pub(crate) struct Handle(pub(crate) HANDLE);
// SAFETY: kernel handles may be used and closed from any thread.
unsafe impl Send for Handle {}
// SAFETY: as above; the handle value is never changed after creation.
unsafe impl Sync for Handle {}
impl Drop for Handle {
    fn drop(&mut self) {
        if !self.0.is_null() && self.0 != INVALID_HANDLE_VALUE {
            // SAFETY: owned handle, closed exactly once.
            unsafe { CloseHandle(self.0) };
        }
    }
}

/// A manual-reset event with default security: once set, it stays set.
pub(crate) fn event() -> io::Result<Handle> {
    // SAFETY: default security and no name; the handle is owned.
    let event = Handle(unsafe { CreateEventW(ptr::null(), 1, 0, ptr::null()) });
    if event.0.is_null() {
        return Err(io::Error::last_os_error());
    }
    Ok(event)
}

/// Sets an event of [`event`], which wakes everyone waiting on it.
pub(crate) fn set(event: &Handle) {
    // SAFETY: a live event handle.
    unsafe { SetEvent(event.0) };
}

pub(crate) fn reset(event: &Handle) {
    // SAFETY: a live event handle.
    unsafe { ResetEvent(event.0) };
}

pub(crate) fn is_set(event: &Handle) -> bool {
    // SAFETY: a live event handle; no wait.
    unsafe { WaitForSingleObject(event.0, 0) == WAIT_OBJECT_0 }
}

/// Sleeps in the kernel until one of `handles` (at most 64, all alive) is signaled, and says which: the first
/// in order when there are several. `None` when `limit` passed.
pub(crate) fn wait_any(handles: &[HANDLE], limit: Option<Duration>) -> io::Result<Option<usize>> {
    // A limit shorter than a millisecond still waits; one that does not fit waits as long as it can.
    let millis = limit.map_or(INFINITE, |d| {
        u32::try_from(d.as_nanos().div_ceil(1_000_000))
            .map_or(INFINITE - 1, |m| m.min(INFINITE - 1))
    });
    let count = handles.len() as u32;
    // SAFETY: an array of `count` live handles.
    let status = unsafe { WaitForMultipleObjects(count, handles.as_ptr(), 0, millis) };
    match status.checked_sub(WAIT_OBJECT_0) {
        Some(index) if index < count => Ok(Some(index as usize)),
        _ if status == windows_sys::Win32::Foundation::WAIT_TIMEOUT => Ok(None),
        _ => Err(io::Error::last_os_error()),
    }
}
