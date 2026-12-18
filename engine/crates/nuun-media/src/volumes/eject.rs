//! Safe removal of a card on Windows, as Explorer's «Expulsar» does: the Plug and Play manager asks every driver
//! and program holding the device whether it may go (query-remove), flushes and dismounts the volume, and only
//! then removes it. A program with an open file vetoes and nothing is removed, as `diskutil eject` fails on a
//! busy card on macOS.
//!
//! From the card's `PhysicalDriveN` (the volume's disk extents, in its description) to the disk's device node:
//! the present disk interfaces are asked their device number (`IOCTL_STORAGE_GET_DEVICE_NUMBER`), and the one
//! that matches gives its instance ID. The removal goes to that node, or to the nearest parent the system marks
//! removable (a USB reader is removed whole, as Explorer does), never further than a few levels up.

use std::ffi::c_void;
use windows_sys::Win32::Devices::DeviceAndDriverInstallation::{
    CM_GET_DEVICE_INTERFACE_LIST_PRESENT, CM_Get_DevNode_Status,
    CM_Get_Device_Interface_List_SizeW, CM_Get_Device_Interface_ListW,
    CM_Get_Device_Interface_PropertyW, CM_Get_Parent, CM_LOCATE_DEVNODE_NORMAL, CM_Locate_DevNodeW,
    CM_Request_Device_EjectW, CR_BUFFER_SMALL, CR_REMOVE_VETOED, CR_SUCCESS, DN_REMOVABLE,
    PNP_VETO_TYPE, PNP_VetoTypeUnknown,
};
use windows_sys::Win32::Devices::Properties::{
    DEVPKEY_Device_InstanceId, DEVPROP_TYPE_STRING, DEVPROPTYPE,
};
use windows_sys::Win32::Foundation::{CloseHandle, INVALID_HANDLE_VALUE};
use windows_sys::Win32::Storage::FileSystem::CreateFileW;
use windows_sys::Win32::System::IO::DeviceIoControl;
use windows_sys::core::GUID;

/// `GUID_DEVINTERFACE_DISK` (ntddstor.h).
const DISK_INTERFACE: GUID = GUID::from_u128(0x53f5_6307_b6bf_11d0_94f2_00a0_c91e_fb8b);
const IOCTL_STORAGE_GET_DEVICE_NUMBER: u32 = 0x002D_1080;
const FILE_DEVICE_DISK: u32 = 0x07;
const SHARE_ALL: u32 = 0x1 | 0x2 | 0x4;
const OPEN_EXISTING: u32 = 3;
/// How far up from the disk the removable device may be (disk → USB mass storage → hub port is two).
const LEVELS: usize = 4;

pub(super) enum Failure {
    /// A program or driver kept the device: its name, as Windows reports it.
    Vetoed(String),
    Other(String),
}

fn text(buffer: &[u16]) -> String {
    let end = buffer.iter().position(|c| *c == 0).unwrap_or(buffer.len());
    String::from_utf16_lossy(&buffer[..end])
}

/// The NUL-terminated paths of the present disk interfaces.
fn disk_interfaces() -> Result<Vec<Vec<u16>>, Failure> {
    for _ in 0..3 {
        let mut len = 0u32;
        // SAFETY: `len` receives the size in characters; no device filter.
        let size = unsafe {
            CM_Get_Device_Interface_List_SizeW(
                &mut len,
                &DISK_INTERFACE,
                std::ptr::null(),
                CM_GET_DEVICE_INTERFACE_LIST_PRESENT,
            )
        };
        if size != CR_SUCCESS {
            return Err(Failure::Other(format!(
                "CM_Get_Device_Interface_List_SizeW: {size}"
            )));
        }
        let mut list = vec![0u16; len.max(1) as usize];
        // SAFETY: the buffer holds `list.len()` characters; a disk that arrives in between gives CR_BUFFER_SMALL.
        let read = unsafe {
            CM_Get_Device_Interface_ListW(
                &DISK_INTERFACE,
                std::ptr::null(),
                list.as_mut_ptr(),
                list.len() as u32,
                CM_GET_DEVICE_INTERFACE_LIST_PRESENT,
            )
        };
        if read == CR_BUFFER_SMALL {
            continue;
        }
        if read != CR_SUCCESS {
            return Err(Failure::Other(format!(
                "CM_Get_Device_Interface_ListW: {read}"
            )));
        }
        // A list of NUL-terminated strings, ended by an empty one.
        return Ok(list
            .split(|c| *c == 0)
            .filter(|path| !path.is_empty())
            .map(|path| path.iter().copied().chain(Some(0)).collect())
            .collect());
    }
    Err(Failure::Other("The disk list kept changing".into()))
}

/// `(device type, device number)` of an interface, opened without access rights (no administrator needed).
fn device_number(interface: &[u16]) -> Option<(u32, u32)> {
    // SAFETY: a NUL-terminated interface path; no access requested, only the device number is read.
    let handle = unsafe {
        CreateFileW(
            interface.as_ptr(),
            0,
            SHARE_ALL,
            std::ptr::null(),
            OPEN_EXISTING,
            0,
            std::ptr::null_mut(),
        )
    };
    if handle == INVALID_HANDLE_VALUE {
        return None;
    }
    // STORAGE_DEVICE_NUMBER: DeviceType, DeviceNumber, PartitionNumber.
    let mut out = [0u32; 3];
    let mut returned = 0u32;
    // SAFETY: the output buffer is 12 bytes, as the call is told; synchronous (no OVERLAPPED).
    let ok = unsafe {
        DeviceIoControl(
            handle,
            IOCTL_STORAGE_GET_DEVICE_NUMBER,
            std::ptr::null(),
            0,
            out.as_mut_ptr() as *mut c_void,
            std::mem::size_of_val(&out) as u32,
            &mut returned,
            std::ptr::null_mut(),
        )
    };
    // SAFETY: the handle came from CreateFileW and is closed once.
    unsafe { CloseHandle(handle) };
    (ok != 0 && returned as usize >= std::mem::size_of_val(&out)).then_some((out[0], out[1]))
}

/// The instance ID (NUL-terminated) of the device behind an interface.
fn instance_id(interface: &[u16]) -> Option<Vec<u16>> {
    let mut kind: DEVPROPTYPE = 0;
    let mut buffer = vec![0u16; 512];
    let mut size = (buffer.len() * 2) as u32;
    // SAFETY: the buffer holds `size` bytes; the property is a NUL-terminated UTF-16 string.
    let result = unsafe {
        CM_Get_Device_Interface_PropertyW(
            interface.as_ptr(),
            &DEVPKEY_Device_InstanceId,
            &mut kind,
            buffer.as_mut_ptr() as *mut u8,
            &mut size,
            0,
        )
    };
    (result == CR_SUCCESS && kind == DEVPROP_TYPE_STRING && buffer.contains(&0)).then_some(buffer)
}

fn removable(node: u32) -> bool {
    let (mut status, mut problem) = (0u32, 0u32);
    // SAFETY: both outputs are plain integers; `node` came from the configuration manager.
    let result = unsafe { CM_Get_DevNode_Status(&mut status, &mut problem, node, 0) };
    result == CR_SUCCESS && status & DN_REMOVABLE != 0
}

fn parent(node: u32) -> Option<u32> {
    let mut parent = 0u32;
    // SAFETY: `parent` receives the parent's node.
    (unsafe { CM_Get_Parent(&mut parent, node, 0) } == CR_SUCCESS).then_some(parent)
}

/// Ejects the disk `\\.\PhysicalDrive<number>`.
pub(super) fn disk(number: u32) -> Result<(), Failure> {
    let instance = disk_interfaces()?
        .iter()
        .filter(|interface| device_number(interface) == Some((FILE_DEVICE_DISK, number)))
        .find_map(|interface| instance_id(interface))
        .ok_or_else(|| Failure::Other(format!("PhysicalDrive{number} has no device node")))?;
    let mut node = 0u32;
    // SAFETY: a NUL-terminated instance ID; `node` receives its device node.
    let located =
        unsafe { CM_Locate_DevNodeW(&mut node, instance.as_ptr(), CM_LOCATE_DEVNODE_NORMAL) };
    if located != CR_SUCCESS {
        return Err(Failure::Other(format!("CM_Locate_DevNodeW: {located}")));
    }
    let mut target = node;
    let mut current = node;
    for _ in 0..LEVELS {
        if removable(current) {
            target = current;
            break;
        }
        match parent(current) {
            Some(up) => current = up,
            None => break,
        }
    }
    let mut veto: PNP_VETO_TYPE = PNP_VetoTypeUnknown;
    let mut name = [0u16; 512];
    // SAFETY: with a name buffer the call shows no dialog and reports a veto there; the buffer holds `len` chars.
    let result = unsafe {
        CM_Request_Device_EjectW(target, &mut veto, name.as_mut_ptr(), name.len() as u32, 0)
    };
    if result == CR_REMOVE_VETOED || (result == CR_SUCCESS && veto != PNP_VetoTypeUnknown) {
        return Err(Failure::Vetoed(text(&name)));
    }
    if result != CR_SUCCESS {
        return Err(Failure::Other(format!(
            "CM_Request_Device_EjectW: {result}"
        )));
    }
    Ok(())
}
