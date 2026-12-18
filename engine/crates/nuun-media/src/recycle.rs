//! The Recycle Bin on Windows, for the reviewed releases (dng.rs, collection_release.rs): one file at a time, after
//! the same verification as the volume Trash on macOS, through the shell's copy engine (`IFileOperation`), which
//! says where the file landed so the receipt and an interrupted run can check it there.
//!
//! Nothing is ever deleted for good. A drive that is not fixed (removable, network) has no Recycle Bin and is refused
//! before anything is touched. On a fixed drive the engine may still decide to delete permanently (the Recycle Bin
//! turned off for that drive, or a file larger than its maximum): it says so in `PreDeleteItem` by leaving out
//! `TSF_DELETE_RECYCLE_IF_POSSIBLE`, and the sink aborts there, before the item is touched. `SHFileOperationW` has no
//! such signal without a dialog, which an engine without a window cannot show.
//!
//! `windows-sys` has the functions, constants and `IUnknown`, not the shell's interfaces: the three vtables below
//! follow `shobjidl_core.h` slot by slot.

use nu9ve_json::{Error, Result, require};
use nu9ve_volumes::fs;
use serde_json::{Value, json};
use std::cell::{Cell, RefCell};
use std::ffi::{OsString, c_void};
use std::os::windows::ffi::{OsStrExt, OsStringExt};
use std::path::{Path, PathBuf};
use std::ptr::null_mut;
use std::sync::atomic::{AtomicU32, Ordering};
use windows_sys::Win32::Foundation::{E_ABORT, E_NOINTERFACE, S_OK};
use windows_sys::Win32::Storage::FileSystem::GetVolumePathNameW;
use windows_sys::Win32::System::Com::{
    CLSCTX_ALL, COINIT_APARTMENTTHREADED, COINIT_DISABLE_OLE1DDE, CoCreateInstance, CoInitializeEx,
    CoTaskMemFree, CoUninitialize,
};
use windows_sys::Win32::UI::Shell::{
    FOF_ALLOWUNDO, FOF_NOCONFIRMATION, FOF_NOERRORUI, FOF_SILENT, FOFX_EARLYFAILURE,
    FOFX_RECYCLEONDELETE, FileOperation, SHCreateItemFromParsingName, SIGDN, SIGDN_FILESYSPATH,
    TSF_DELETE_RECYCLE_IF_POSSIBLE,
};
use windows_sys::core::{BOOL, GUID, HRESULT, IID_IUnknown, IUnknown_Vtbl, PWSTR};

/// The drive has no Recycle Bin, or Windows would delete permanently: nothing was moved.
pub(crate) const UNAVAILABLE: &str = "recycle_bin_unavailable";
/// The shell's copy engine did not report the file in the Recycle Bin; it may already have left its folder.
pub(crate) const FAILED: &str = "recycle_failed";

const IID_FILE_OPERATION: GUID = GUID::from_u128(0x947aab5f_0a5c_4c13_b4d6_4bf7836fc9f8);
const IID_SHELL_ITEM: GUID = GUID::from_u128(0x43826d1e_e718_42ee_bc55_a1e261c37bfe);
const IID_PROGRESS_SINK: GUID = GUID::from_u128(0x04b0f1a7_9490_44bc_96e1_4296a31252e2);

/// Recycle when possible, never ask, never show a dialog or progress, stop at the first failure.
const FLAGS: u32 = FOF_ALLOWUNDO
    | FOF_NOCONFIRMATION
    | FOF_NOERRORUI
    | FOF_SILENT
    | FOFX_EARLYFAILURE
    | FOFX_RECYCLEONDELETE;

fn wide(path: &Path) -> Vec<u16> {
    path.as_os_str().encode_wide().chain(Some(0)).collect()
}

/// The folder a volume is mounted at (`C:\`, `D:\`, a mounted folder), as Windows names it for `path`.
pub(crate) fn volume_root(path: &Path) -> Result<PathBuf> {
    let name = wide(path);
    let mut root = [0u16; 1024];
    // SAFETY: `name` is NUL-terminated and `root` holds the number of characters given.
    let ok = unsafe { GetVolumePathNameW(name.as_ptr(), root.as_mut_ptr(), root.len() as u32) };
    require(
        ok != 0,
        "volume_offline",
        format!("No volume for {}", path.display()),
    )?;
    let len = root.iter().position(|c| *c == 0).unwrap_or(root.len());
    Ok(PathBuf::from(OsString::from_wide(&root[..len])))
}

/// Only a fixed drive has a Recycle Bin; anything else, or a drive Windows does not answer for, is refused.
pub(crate) fn check(path: &Path) -> Result<()> {
    let fixed = volume_root(path).is_ok_and(|root| {
        matches!(
            nu9ve_volumes::drive_kind(&root),
            nu9ve_volumes::DriveKind::Fixed
        )
    });
    require(
        fixed,
        UNAVAILABLE,
        format!(
            "This drive has no Recycle Bin (removable or network); nothing was moved: {}",
            path.display()
        ),
    )
}

/// What a reviewed plan says before applying: whether its files can go to the Recycle Bin, and if not, why.
pub(crate) fn note(path: &Path) -> Value {
    match check(path) {
        Ok(()) => json!({"available":true}),
        Err(error) => {
            json!({"available":false,"code":error.code,"path":path,"message":error.message})
        }
    }
}

/// The SHA-256 and stamp of a regular file in the Recycle Bin, or `None` when it is not there.
pub(crate) fn hashed(path: &Path) -> Result<Option<(String, Value)>> {
    let Some(before) = fs::stamp_opt(path)? else {
        return Ok(None);
    };
    let Some(file) = fs::open_read(path)? else {
        return Ok(None);
    };
    let sha = crate::transfer::hash_file(&mut fs::verify_read(file), |_| {})?;
    require(
        fs::stamp_opt(path)?.as_ref() == Some(&before),
        "source_changed",
        format!("File changed while hashing: {}", path.display()),
    )?;
    Ok(Some((sha, crate::tree::stamp_json(&before))))
}

/// Move one file to its drive's Recycle Bin and answer where it is now. The caller verified it and keeps the
/// original path in its receipt.
pub(crate) fn recycle(path: &Path) -> Result<PathBuf> {
    check(path)?;
    // The shell's copy engine wants a single-threaded apartment of its own.
    std::thread::scope(|scope| scope.spawn(|| in_apartment(path)).join())
        .unwrap_or_else(|_| Err(Error::new(FAILED, "The Recycle Bin thread stopped")))
}

fn in_apartment(path: &Path) -> Result<PathBuf> {
    let flags = (COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE) as u32;
    // SAFETY: a thread of its own, uninitialized below when this succeeded.
    let init = unsafe { CoInitializeEx(std::ptr::null(), flags) };
    require(
        init >= 0,
        FAILED,
        format!("COM is unavailable ({init:#010x}); nothing was moved"),
    )?;
    let result = operate(path);
    // SAFETY: balances the successful CoInitializeEx on this thread; every interface was released in `operate`.
    unsafe { CoUninitialize() };
    result
}

/// A COM interface pointer, released when dropped.
struct Com(*mut c_void);

impl Com {
    /// # Safety
    /// `T` must be the vtable layout of the interface this pointer was asked for.
    unsafe fn vtbl<T>(&self) -> &T {
        // SAFETY: a live interface pointer starts with its vtable pointer (the caller names the right layout).
        unsafe { &**self.0.cast::<*const T>() }
    }
}

impl Drop for Com {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: every interface starts with IUnknown's three slots.
            unsafe { (self.vtbl::<IUnknown_Vtbl>().Release)(self.0) };
        }
    }
}

/// `IFileOperation`: the slots this module calls, the others kept as placeholders of the same size.
#[repr(C)]
struct FileOperationVtbl {
    _unknown: IUnknown_Vtbl,
    _advise_unadvise: [usize; 2],
    set_operation_flags: unsafe extern "system" fn(*mut c_void, u32) -> HRESULT,
    // SetProgressMessage .. CopyItems: twelve slots.
    _not_used: [usize; 12],
    delete_item: unsafe extern "system" fn(*mut c_void, *mut c_void, *mut c_void) -> HRESULT,
    _delete_items_new_item: [usize; 2],
    perform_operations: unsafe extern "system" fn(*mut c_void) -> HRESULT,
    get_any_operations_aborted: unsafe extern "system" fn(*mut c_void, *mut BOOL) -> HRESULT,
}

/// `IShellItem` up to `GetDisplayName`.
#[repr(C)]
struct ShellItemVtbl {
    _unknown: IUnknown_Vtbl,
    _bind_to_handler_get_parent: [usize; 2],
    get_display_name: unsafe extern "system" fn(*mut c_void, SIGDN, *mut PWSTR) -> HRESULT,
}

type Item = *mut c_void;

/// `IFileOperationProgressSink`, in order; only the delete callbacks do anything. Read by the shell, never by Rust.
#[repr(C)]
#[allow(dead_code)]
struct SinkVtbl {
    query_interface: unsafe extern "system" fn(*mut Sink, *const GUID, *mut *mut c_void) -> HRESULT,
    add_ref: unsafe extern "system" fn(*mut Sink) -> u32,
    release: unsafe extern "system" fn(*mut Sink) -> u32,
    start_operations: unsafe extern "system" fn(*mut Sink) -> HRESULT,
    finish_operations: unsafe extern "system" fn(*mut Sink, HRESULT) -> HRESULT,
    pre_rename_item: unsafe extern "system" fn(*mut Sink, u32, Item, *const u16) -> HRESULT,
    post_rename_item:
        unsafe extern "system" fn(*mut Sink, u32, Item, *const u16, HRESULT, Item) -> HRESULT,
    pre_move_item: unsafe extern "system" fn(*mut Sink, u32, Item, Item, *const u16) -> HRESULT,
    post_move_item:
        unsafe extern "system" fn(*mut Sink, u32, Item, Item, *const u16, HRESULT, Item) -> HRESULT,
    pre_copy_item: unsafe extern "system" fn(*mut Sink, u32, Item, Item, *const u16) -> HRESULT,
    post_copy_item:
        unsafe extern "system" fn(*mut Sink, u32, Item, Item, *const u16, HRESULT, Item) -> HRESULT,
    pre_delete_item: unsafe extern "system" fn(*mut Sink, u32, Item) -> HRESULT,
    post_delete_item: unsafe extern "system" fn(*mut Sink, u32, Item, HRESULT, Item) -> HRESULT,
    pre_new_item: unsafe extern "system" fn(*mut Sink, u32, Item, *const u16) -> HRESULT,
    post_new_item: unsafe extern "system" fn(
        *mut Sink,
        u32,
        Item,
        *const u16,
        *const u16,
        u32,
        HRESULT,
        Item,
    ) -> HRESULT,
    update_progress: unsafe extern "system" fn(*mut Sink, u32, u32) -> HRESULT,
    reset_timer: unsafe extern "system" fn(*mut Sink) -> HRESULT,
    pause_timer: unsafe extern "system" fn(*mut Sink) -> HRESULT,
    resume_timer: unsafe extern "system" fn(*mut Sink) -> HRESULT,
}

/// The sink lives on `operate`'s stack and outlives the operation that holds it: its count is kept for COM's
/// rules, and nothing is freed when it reaches zero.
#[repr(C)]
struct Sink {
    _vtbl: *const SinkVtbl,
    refs: AtomicU32,
    /// Windows was going to delete permanently; the sink stopped it.
    permanent: Cell<bool>,
    deleted: Cell<HRESULT>,
    recycled: RefCell<Option<PathBuf>>,
}

static SINK_VTBL: SinkVtbl = SinkVtbl {
    query_interface,
    add_ref,
    release,
    start_operations: no_op,
    finish_operations,
    pre_rename_item,
    post_rename_item,
    pre_move_item: pre_two,
    post_move_item: post_two,
    pre_copy_item: pre_two,
    post_copy_item: post_two,
    pre_delete_item,
    post_delete_item,
    pre_new_item: pre_rename_item,
    post_new_item,
    update_progress,
    reset_timer: no_op,
    pause_timer: no_op,
    resume_timer: no_op,
};

fn same(a: &GUID, b: &GUID) -> bool {
    (a.data1, a.data2, a.data3, a.data4) == (b.data1, b.data2, b.data3, b.data4)
}

unsafe extern "system" fn query_interface(
    this: *mut Sink,
    iid: *const GUID,
    out: *mut *mut c_void,
) -> HRESULT {
    // SAFETY: COM hands a valid IID and out pointer, and `this` is the live sink.
    unsafe {
        if same(&*iid, &IID_IUnknown) || same(&*iid, &IID_PROGRESS_SINK) {
            *out = this.cast();
            add_ref(this);
            S_OK
        } else {
            *out = null_mut();
            E_NOINTERFACE
        }
    }
}

unsafe extern "system" fn add_ref(this: *mut Sink) -> u32 {
    // SAFETY: `this` is the live sink.
    unsafe { (*this).refs.fetch_add(1, Ordering::Relaxed) + 1 }
}

unsafe extern "system" fn release(this: *mut Sink) -> u32 {
    // SAFETY: `this` is the live sink; its owner frees it, not COM.
    unsafe {
        (*this)
            .refs
            .fetch_sub(1, Ordering::Relaxed)
            .saturating_sub(1)
    }
}

unsafe extern "system" fn no_op(_: *mut Sink) -> HRESULT {
    S_OK
}

unsafe extern "system" fn finish_operations(_: *mut Sink, _: HRESULT) -> HRESULT {
    S_OK
}

unsafe extern "system" fn pre_rename_item(_: *mut Sink, _: u32, _: Item, _: *const u16) -> HRESULT {
    S_OK
}

unsafe extern "system" fn post_rename_item(
    _: *mut Sink,
    _: u32,
    _: Item,
    _: *const u16,
    _: HRESULT,
    _: Item,
) -> HRESULT {
    S_OK
}

unsafe extern "system" fn pre_two(
    _: *mut Sink,
    _: u32,
    _: Item,
    _: Item,
    _: *const u16,
) -> HRESULT {
    S_OK
}

unsafe extern "system" fn post_two(
    _: *mut Sink,
    _: u32,
    _: Item,
    _: Item,
    _: *const u16,
    _: HRESULT,
    _: Item,
) -> HRESULT {
    S_OK
}

#[allow(clippy::too_many_arguments)]
unsafe extern "system" fn post_new_item(
    _: *mut Sink,
    _: u32,
    _: Item,
    _: *const u16,
    _: *const u16,
    _: u32,
    _: HRESULT,
    _: Item,
) -> HRESULT {
    S_OK
}

unsafe extern "system" fn update_progress(_: *mut Sink, _: u32, _: u32) -> HRESULT {
    S_OK
}

/// Without `TSF_DELETE_RECYCLE_IF_POSSIBLE` the engine would delete permanently: abort before the item is touched.
unsafe extern "system" fn pre_delete_item(this: *mut Sink, flags: u32, _: Item) -> HRESULT {
    if flags & TSF_DELETE_RECYCLE_IF_POSSIBLE as u32 == 0 {
        // SAFETY: `this` is the live sink, used only on this thread.
        unsafe { (*this).permanent.set(true) };
        return E_ABORT;
    }
    S_OK
}

/// The item the engine created in the Recycle Bin, and its file-system path.
unsafe extern "system" fn post_delete_item(
    this: *mut Sink,
    _: u32,
    _: Item,
    result: HRESULT,
    created: Item,
) -> HRESULT {
    // SAFETY: `this` is the live sink and `created`, when present, a live IShellItem for this call.
    unsafe {
        (*this).deleted.set(result);
        if !created.is_null() {
            *(*this).recycled.borrow_mut() = display_name(created);
        }
    }
    S_OK
}

/// # Safety
/// `item` is a live `IShellItem`.
unsafe fn display_name(item: Item) -> Option<PathBuf> {
    // SAFETY: an IShellItem starts with its vtable pointer.
    let vtbl = unsafe { &**item.cast::<*const ShellItemVtbl>() };
    let mut name: PWSTR = null_mut();
    // SAFETY: a valid item and out pointer; the name is ours to free.
    let hr = unsafe { (vtbl.get_display_name)(item, SIGDN_FILESYSPATH, &mut name) };
    if hr < 0 || name.is_null() {
        return None;
    }
    let mut len = 0;
    // SAFETY: GetDisplayName answers a NUL-terminated string, freed once read.
    unsafe {
        while *name.add(len) != 0 {
            len += 1;
        }
        let path = PathBuf::from(OsString::from_wide(std::slice::from_raw_parts(name, len)));
        CoTaskMemFree(name.cast_const().cast());
        Some(path)
    }
}

fn operate(path: &Path) -> Result<PathBuf> {
    let failed = |what: &str, hr: HRESULT| {
        Error::new(
            FAILED,
            format!(
                "{what} failed ({hr:#010x}); check the Recycle Bin and the original folder: {}",
                path.display()
            ),
        )
    };
    // Declared first so it is dropped last, after the operation that holds it.
    let sink = Sink {
        _vtbl: &SINK_VTBL,
        refs: AtomicU32::new(1),
        permanent: Cell::new(false),
        deleted: Cell::new(S_OK),
        recycled: RefCell::new(None),
    };
    let (performed, aborted) = {
        let mut raw = null_mut();
        // SAFETY: valid CLSID, IID and out pointer.
        let hr = unsafe {
            CoCreateInstance(
                &FileOperation,
                null_mut(),
                CLSCTX_ALL,
                &IID_FILE_OPERATION,
                &mut raw,
            )
        };
        if hr < 0 {
            return Err(failed("Creating the file operation", hr));
        }
        let operation = Com(raw);
        let name = wide(path);
        let mut raw = null_mut();
        // SAFETY: a NUL-terminated path, valid IID and out pointer.
        let hr = unsafe {
            SHCreateItemFromParsingName(name.as_ptr(), null_mut(), &IID_SHELL_ITEM, &mut raw)
        };
        if hr < 0 {
            return Err(failed("Opening the file", hr));
        }
        let item = Com(raw);
        // SAFETY: `operation` was created as an IFileOperation.
        let vtbl = unsafe { operation.vtbl::<FileOperationVtbl>() };
        // SAFETY: live interfaces; the sink outlives `operation`, released at the end of this block.
        unsafe {
            let hr = (vtbl.set_operation_flags)(operation.0, FLAGS);
            if hr < 0 {
                return Err(failed("Setting the Recycle Bin flags", hr));
            }
            let sink_ptr: *const Sink = &sink;
            let hr = (vtbl.delete_item)(operation.0, item.0, sink_ptr.cast_mut().cast());
            if hr < 0 {
                return Err(failed("Queuing the file", hr));
            }
            let performed = (vtbl.perform_operations)(operation.0);
            let mut aborted: BOOL = 0;
            if (vtbl.get_any_operations_aborted)(operation.0, &mut aborted) < 0 {
                aborted = 1;
            }
            (performed, aborted)
        }
    };
    if sink.permanent.get() {
        return Err(Error::new(
            UNAVAILABLE,
            format!(
                "Windows would delete this file permanently (Recycle Bin off for the drive, or the file is larger than it allows); nothing was moved: {}",
                path.display()
            ),
        ));
    }
    if performed < 0 {
        return Err(failed("Moving to the Recycle Bin", performed));
    }
    if sink.deleted.get() < 0 {
        return Err(failed("Moving to the Recycle Bin", sink.deleted.get()));
    }
    require(
        aborted == 0,
        FAILED,
        format!(
            "Moving to the Recycle Bin was cancelled; check the original folder: {}",
            path.display()
        ),
    )?;
    sink.recycled.take().ok_or_else(|| {
        Error::new(
            FAILED,
            format!(
                "Windows did not say where the file went; look for it in the Recycle Bin: {}",
                path.display()
            ),
        )
    })
}
