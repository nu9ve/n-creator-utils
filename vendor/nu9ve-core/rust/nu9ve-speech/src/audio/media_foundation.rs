//! What Windows decodes, through the source reader of Media Foundation. `windows-sys` does not have it: the few calls
//! and tables used are declared here, each in the order of its header.

use super::{Source, bad};
use crate::Result;
use std::ffi::c_void;
use std::os::windows::ffi::OsStrExt;
use std::path::Path;
use std::ptr;
use windows_sys::Win32::System::Com::{COINIT_MULTITHREADED, CoInitializeEx, CoUninitialize};
use windows_sys::core::{GUID, HRESULT, PCWSTR};

#[link(name = "mfplat", kind = "raw-dylib")]
unsafe extern "system" {
    fn MFStartup(version: u32, flags: u32) -> HRESULT;
    fn MFShutdown() -> HRESULT;
    fn MFCreateMediaType(made: *mut *mut c_void) -> HRESULT;
}

#[link(name = "mfreadwrite", kind = "raw-dylib")]
unsafe extern "system" {
    fn MFCreateSourceReaderFromURL(
        url: PCWSTR,
        attributes: *mut c_void,
        made: *mut *mut c_void,
    ) -> HRESULT;
}

const MF_VERSION: u32 = 0x0002_0070;
const MFSTARTUP_LITE: u32 = 1;
const FIRST_AUDIO: u32 = 0xFFFF_FFFD;
const ALL: u32 = 0xFFFF_FFFE;
const FLAG_ERROR: u32 = 1;
const FLAG_END: u32 = 2;
const FLAG_TYPE_CHANGED: u32 = 0x20;

const MAJOR_TYPE: GUID = GUID::from_u128(0x48eba18e_f8c9_4687_bf11_0a74c9f96a8f);
const SUBTYPE: GUID = GUID::from_u128(0xf7e34c9a_42e8_4714_b74b_cb29d72c35e5);
const CHANNELS: GUID = GUID::from_u128(0x37e48bf5_645e_4c5b_89de_ada9e29b696a);
const RATE: GUID = GUID::from_u128(0x5faeeae7_0290_4c31_9e8a_c534f68d9dba);
const AUDIO: GUID = GUID::from_u128(0x73647561_0000_0010_8000_00aa00389b71);
const FLOAT: GUID = GUID::from_u128(0x00000003_0000_0010_8000_00aa00389b71);

type Slot = usize;
type This = *mut c_void;

#[repr(C)]
struct Unknown {
    query: Slot,
    add_ref: Slot,
    release: unsafe extern "system" fn(This) -> u32,
}

/// `IMFAttributes`, which a media type and a sample begin with.
#[repr(C)]
struct Attributes {
    base: Unknown,
    before_get_u32: [Slot; 4],
    get_u32: unsafe extern "system" fn(This, *const GUID, *mut u32) -> HRESULT,
    before_set_guid: [Slot; 16],
    set_guid: unsafe extern "system" fn(This, *const GUID, *const GUID) -> HRESULT,
    rest: [Slot; 8],
}

#[repr(C)]
struct Sample {
    base: Attributes,
    before: [Slot; 8],
    contiguous: unsafe extern "system" fn(This, *mut This) -> HRESULT,
}

#[repr(C)]
struct Buffer {
    base: Unknown,
    lock: unsafe extern "system" fn(This, *mut *mut u8, *mut u32, *mut u32) -> HRESULT,
    unlock: unsafe extern "system" fn(This) -> HRESULT,
}

#[repr(C)]
struct SourceReader {
    base: Unknown,
    get_selection: Slot,
    select: unsafe extern "system" fn(This, u32, i32) -> HRESULT,
    native_type: Slot,
    current_type: unsafe extern "system" fn(This, u32, *mut This) -> HRESULT,
    set_type: unsafe extern "system" fn(This, u32, *mut u32, This) -> HRESULT,
    position: Slot,
    read: unsafe extern "system" fn(
        This,
        u32,
        u32,
        *mut u32,
        *mut u32,
        *mut i64,
        *mut This,
    ) -> HRESULT,
}

/// An object of ours, released on drop.
struct Object(This);

impl Object {
    fn from(call: &str, status: HRESULT, made: This) -> Result<Self> {
        checked(call, status)?;
        if made.is_null() {
            return Err(bad(format!("{call}: nothing")));
        }
        Ok(Self(made))
    }

    /// # Safety
    /// The object is of the interface whose table is `T`.
    unsafe fn table<T>(&self) -> &T {
        // SAFETY: as the caller promises; an object begins with the pointer to its table.
        unsafe { &**self.0.cast::<*const T>() }
    }
}

impl Drop for Object {
    fn drop(&mut self) {
        // SAFETY: a live object and our one reference to it.
        unsafe { (self.table::<Unknown>().release)(self.0) };
    }
}

fn checked(call: &str, status: HRESULT) -> Result<()> {
    if status < 0 {
        return Err(bad(format!("{call}: {status:#010x}")));
    }
    Ok(())
}

/// COM and Media Foundation on this thread.
struct System;

impl System {
    fn start() -> Result<Self> {
        // SAFETY: this thread, undone in drop; the calls after it say if it did not work.
        unsafe {
            CoInitializeEx(ptr::null(), COINIT_MULTITHREADED as u32);
            if let Err(e) = checked("MFStartup", MFStartup(MF_VERSION, MFSTARTUP_LITE)) {
                CoUninitialize();
                return Err(e);
            }
        }
        Ok(Self)
    }
}

impl Drop for System {
    fn drop(&mut self) {
        // SAFETY: the pair of `start`, on the same thread: nothing here is Send.
        unsafe {
            MFShutdown();
            CoUninitialize();
        }
    }
}

pub struct Reader {
    // Dropped in this order: the reader before the system.
    reader: Object,
    rate: u32,
    channels: usize,
    _system: System,
}

impl Reader {
    pub fn open(path: &Path) -> Result<Self> {
        let system = System::start()?;
        let url: Vec<u16> = path.as_os_str().encode_wide().chain(Some(0)).collect();
        let mut made = ptr::null_mut();
        // SAFETY: a NUL-terminated name and an out pointer.
        let status =
            unsafe { MFCreateSourceReaderFromURL(url.as_ptr(), ptr::null_mut(), &mut made) };
        let reader = Object::from("MFCreateSourceReaderFromURL", status, made)?;
        let mut made = ptr::null_mut();
        // SAFETY: an out pointer.
        let status = unsafe { MFCreateMediaType(&mut made) };
        let wanted = Object::from("MFCreateMediaType", status, made)?;
        // SAFETY: live objects of these interfaces, and GUIDs that outlive the calls.
        unsafe {
            let t = wanted.table::<Attributes>();
            checked("SetGUID", (t.set_guid)(wanted.0, &MAJOR_TYPE, &AUDIO))?;
            checked("SetGUID", (t.set_guid)(wanted.0, &SUBTYPE, &FLOAT))?;
            let r = reader.table::<SourceReader>();
            // Only the sound of a video.
            checked("SetStreamSelection", (r.select)(reader.0, ALL, 0))?;
            checked("SetStreamSelection", (r.select)(reader.0, FIRST_AUDIO, 1))?;
            let set = (r.set_type)(reader.0, FIRST_AUDIO, ptr::null_mut(), wanted.0);
            checked("SetCurrentMediaType", set)?;
        }
        let mut this = Self {
            reader,
            rate: 0,
            channels: 0,
            _system: system,
        };
        (this.rate, this.channels) = this.format()?;
        Ok(this)
    }

    fn format(&self) -> Result<(u32, usize)> {
        let mut made = ptr::null_mut();
        // SAFETY: a live reader and an out pointer.
        let status = unsafe {
            (self.reader.table::<SourceReader>().current_type)(
                self.reader.0,
                FIRST_AUDIO,
                &mut made,
            )
        };
        let current = Object::from("GetCurrentMediaType", status, made)?;
        let (mut rate, mut channels) = (0, 0);
        // SAFETY: a live media type, GUIDs and out pointers.
        unsafe {
            let t = current.table::<Attributes>();
            checked("rate", (t.get_u32)(current.0, &RATE, &mut rate))?;
            checked("channels", (t.get_u32)(current.0, &CHANNELS, &mut channels))?;
        }
        if channels == 0 {
            return Err(bad("no channels"));
        }
        Ok((rate, channels as usize))
    }
}

impl Source for Reader {
    fn rate(&self) -> u32 {
        self.rate
    }

    fn read(&mut self, into: &mut Vec<f32>) -> Result<bool> {
        let (mut flags, mut sample) = (0, ptr::null_mut());
        // SAFETY: a live reader; the pointers not wanted may be null in the synchronous mode, except the flags.
        let status = unsafe {
            (self.reader.table::<SourceReader>().read)(
                self.reader.0,
                FIRST_AUDIO,
                0,
                ptr::null_mut(),
                &mut flags,
                ptr::null_mut(),
                &mut sample,
            )
        };
        let sample = (!sample.is_null()).then(|| Object(sample));
        checked("ReadSample", status)?;
        if flags & FLAG_ERROR != 0 {
            return Err(bad("the recording is cut"));
        }
        if flags & FLAG_TYPE_CHANGED != 0 {
            let (rate, channels) = self.format()?;
            if rate != self.rate {
                return Err(bad("the rate changes along the recording"));
            }
            self.channels = channels;
        }
        if let Some(sample) = sample {
            let mut made = ptr::null_mut();
            // SAFETY: a live sample and an out pointer.
            let status = unsafe { (sample.table::<Sample>().contiguous)(sample.0, &mut made) };
            let buffer = Object::from("ConvertToContiguousBuffer", status, made)?;
            let (mut data, mut size) = (ptr::null_mut(), 0);
            // SAFETY: a live buffer; its bytes are read only between the lock and the unlock.
            unsafe {
                let b = buffer.table::<Buffer>();
                checked(
                    "Lock",
                    (b.lock)(buffer.0, &mut data, ptr::null_mut(), &mut size),
                )?;
                let bytes = std::slice::from_raw_parts(data, size as usize);
                for frame in bytes.chunks_exact(4 * self.channels) {
                    let sum: f32 = frame
                        .as_chunks::<4>()
                        .0
                        .iter()
                        .map(|s| f32::from_le_bytes(*s))
                        .sum();
                    let mean = sum / self.channels as f32;
                    into.push(if mean.is_finite() { mean } else { 0.0 });
                }
                (b.unlock)(buffer.0);
            }
        }
        Ok(flags & FLAG_END == 0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A WAV is also one of the formats it reads, and what it should give is known.
    #[test]
    fn the_system_gives_the_samples_of_a_recording() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("grabación.wav");
        let samples: Vec<i16> = (0..16_000)
            .map(|i| ((i * 37) % 20_000 - 10_000) as i16)
            .collect();
        let mut bytes = super::super::wav::header(32_000).to_vec();
        bytes.extend(samples.iter().flat_map(|s| s.to_le_bytes()));
        std::fs::write(&path, bytes).unwrap();
        let mut reader = Reader::open(&path).unwrap();
        assert_eq!((reader.rate, reader.channels), (16_000, 1));
        let mut got = Vec::new();
        while reader.read(&mut got).unwrap() {}
        assert_eq!(got.len(), samples.len());
        for (a, b) in got.iter().zip(&samples) {
            assert!((a - f32::from(*b) / 32_768.0).abs() < 0.0001);
        }
        // It holds the file open.
        drop(reader);
        std::fs::write(&path, b"not a recording at all").unwrap();
        assert_eq!(Reader::open(&path).err().unwrap().code, "bad_audio");
    }
}
