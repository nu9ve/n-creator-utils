//! The Windows adapter of [`MidiSystem`]: WinMM (`midiIn*`, `midiOut*`) through `windows-sys`.
//!
//! WinMM calls an input's callback on a system thread that must not call WinMM back. Here the callback
//! only stamps the clock and hands the message to a channel. One thread of ours, the **dispatcher**,
//! owns every open port: it splits the bytes ([`Splitter`]), gives the SysEx buffers back to the driver,
//! opens, closes and sends. A second thread calls the [`Sink`], so a sink that sends lights never waits
//! for the dispatcher it is running on.
//!
//! Ports come and go through `CM_Register_Notification` (any device interface): the dispatcher reads
//! the list again 250 ms and 1.5 s after a notice, since WinMM sees a new device late. It also reads it
//! every 15 s, for a driver with no interface, and every 2 s when the registration failed.
//!
//! Names are WinMM's (`szPname`, at most 31 characters). A second device with the same name is
//! `"<name> #2"`. The destination of a source is the output with the same name; drivers that name them
//! `MIDIIN2 (X)` and `MIDIOUT2 (X)` are matched too.

use std::collections::BTreeMap;
use std::ffi::c_void;
use std::io;
use std::mem;
use std::ptr;
use std::sync::mpsc::{self, Receiver, RecvTimeoutError, Sender, SyncSender};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use windows_sys::Win32::Devices::DeviceAndDriverInstallation::{
    CM_NOTIFY_ACTION, CM_NOTIFY_EVENT_DATA, CM_NOTIFY_FILTER,
    CM_NOTIFY_FILTER_FLAG_ALL_INTERFACE_CLASSES, CM_NOTIFY_FILTER_TYPE_DEVICEINTERFACE,
    CM_Register_Notification, CM_Unregister_Notification, CR_SUCCESS, HCMNOTIFICATION,
};
use windows_sys::Win32::Media::Audio::{
    CALLBACK_FUNCTION, CALLBACK_NULL, HMIDIIN, HMIDIOUT, MIDIERR_STILLPLAYING, MIDIHDR,
    MIDIINCAPSW, MIDIOUTCAPSW, midiInAddBuffer, midiInClose, midiInGetDevCapsW, midiInGetNumDevs,
    midiInMessage, midiInOpen, midiInPrepareHeader, midiInReset, midiInStart, midiInStop,
    midiInUnprepareHeader, midiOutClose, midiOutGetDevCapsW, midiOutGetNumDevs, midiOutLongMsg,
    midiOutOpen, midiOutPrepareHeader, midiOutReset, midiOutShortMsg, midiOutUnprepareHeader,
};
use windows_sys::Win32::Media::{MM_MIM_DATA, MM_MIM_LONGDATA, MMSYSERR_NOERROR};
use windows_sys::Win32::System::Performance::{QueryPerformanceCounter, QueryPerformanceFrequency};

use crate::port::{MAX_SYSEX, MidiSystem, Piece, PortEvent, Sink, Splitter};

/// SysEx buffers given to the driver per open source, and their size. A longer SysEx arrives in several
/// buffers and [`Splitter`] joins it, up to [`MAX_SYSEX`].
const SYSEX_BUFFERS: usize = 4;
const SYSEX_BUFFER_BYTES: usize = 1024;
/// How often the list is read with no notice, and after a notice.
const RESCAN_EVERY: Duration = Duration::from_secs(15);
const RESCAN_WITHOUT_NOTICES: Duration = Duration::from_secs(2);
const RESCAN_AFTER_NOTICE: [Duration; 2] =
    [Duration::from_millis(250), Duration::from_millis(1500)];
/// A SysEx being sent may take this long before it is cut off.
const SEND_DEADLINE: Duration = Duration::from_secs(2);

fn mm_error(call: &str, code: u32) -> io::Error {
    io::Error::other(format!("{call}: MMRESULT {code}"))
}

/// The host clock in nanoseconds (`QueryPerformanceCounter`), the clock of `host_ns`.
pub fn now_ns() -> u64 {
    let mut ticks = 0_i64;
    // SAFETY: an out pointer; QPC cannot fail on Windows XP and later.
    unsafe { QueryPerformanceCounter(&mut ticks) };
    host_ns(ticks)
}

fn host_ns(ticks: i64) -> u64 {
    let mut frequency = 0_i64;
    // SAFETY: an out pointer; the frequency is fixed at boot.
    unsafe { QueryPerformanceFrequency(&mut frequency) };
    if frequency <= 0 || ticks < 0 {
        return 0;
    }
    (ticks as u128 * 1_000_000_000 / frequency as u128) as u64
}

fn wide_name(name: &[u16]) -> String {
    let end = name.iter().position(|&c| c == 0).unwrap_or(name.len());
    String::from_utf16_lossy(&name[..end]).trim().to_owned()
}

/// `"<name> #2"`, `"<name> #3"`… for repeated names, in device order.
fn unique(names: Vec<String>) -> Vec<String> {
    let mut seen: BTreeMap<String, usize> = BTreeMap::new();
    names
        .into_iter()
        .map(|name| {
            let count = seen.entry(name.clone()).or_insert(0);
            *count += 1;
            if *count == 1 {
                name
            } else {
                format!("{name} #{count}")
            }
        })
        .collect()
}

fn input_names() -> Vec<String> {
    // SAFETY: a plain query.
    let count = unsafe { midiInGetNumDevs() };
    let names = (0..count)
        .map(|index| {
            let mut caps = MIDIINCAPSW::default();
            // SAFETY: `caps` is a live MIDIINCAPSW of the size passed.
            let status = unsafe {
                midiInGetDevCapsW(
                    index as usize,
                    &mut caps,
                    mem::size_of::<MIDIINCAPSW>() as u32,
                )
            };
            if status == MMSYSERR_NOERROR {
                let pname = caps.szPname;
                wide_name(&pname)
            } else {
                format!("MIDI input {index}")
            }
        })
        .collect();
    unique(names)
}

fn output_names() -> Vec<String> {
    // SAFETY: a plain query.
    let count = unsafe { midiOutGetNumDevs() };
    let names = (0..count)
        .map(|index| {
            let mut caps = MIDIOUTCAPSW::default();
            // SAFETY: `caps` is a live MIDIOUTCAPSW of the size passed.
            let status = unsafe {
                midiOutGetDevCapsW(
                    index as usize,
                    &mut caps,
                    mem::size_of::<MIDIOUTCAPSW>() as u32,
                )
            };
            if status == MMSYSERR_NOERROR {
                let pname = caps.szPname;
                wide_name(&pname)
            } else {
                format!("MIDI output {index}")
            }
        })
        .collect();
    unique(names)
}

/// The output that goes with the source `name`: the same name, or `MIDIOUT…` for `MIDIIN…`.
fn destination_index(name: &str, outputs: &[String]) -> Option<u32> {
    let swapped = name
        .strip_prefix("MIDIIN")
        .map(|rest| format!("MIDIOUT{rest}"));
    outputs
        .iter()
        .position(|o| o == name)
        .or_else(|| swapped.and_then(|s| outputs.iter().position(|o| *o == s)))
        .and_then(|i| u32::try_from(i).ok())
}

/// The device interface behind the input `index`, as `\\\\?\\usb#vid_…`, if the driver says.
fn interface_path(index: u32) -> Option<String> {
    // mmddk.h: DRV_QUERYDEVICEINTERFACE and DRV_QUERYDEVICEINTERFACESIZE.
    const PATH: u32 = 0x80c;
    const SIZE: u32 = 0x80d;
    let device = index as usize as HMIDIIN;
    let mut size = 0_u32;
    // SAFETY: a query by index, which these two messages take in place of a handle, and an out pointer.
    let status = unsafe { midiInMessage(device, SIZE, &raw mut size as usize, 0) };
    if status != MMSYSERR_NOERROR || size == 0 || size > 4096 {
        return None;
    }
    let mut path = vec![0_u16; (size as usize).div_ceil(2)];
    // SAFETY: as above, with a buffer of `size` bytes.
    let status = unsafe { midiInMessage(device, PATH, path.as_mut_ptr() as usize, size as usize) };
    (status == MMSYSERR_NOERROR).then(|| wide_name(&path))
}

/// Whether an interface is of something plugged in: not of the `ROOT` enumerator, where Windows puts the
/// devices that are only a driver, as a virtual MIDI cable.
fn is_hardware(path: &str) -> bool {
    !path.to_lowercase().starts_with(r"\\?\root#")
}

/// How many bytes a short message from WinMM has, by its status.
fn short_length(status: u8) -> usize {
    match status {
        0x80..=0xbf | 0xe0..=0xef | 0xf2 => 3,
        0xc0..=0xdf | 0xf1 | 0xf3 => 2,
        _ => 1,
    }
}

/// The bytes of a short message for `midiOutShortMsg`: status in the low byte.
fn pack_short(message: &[u8]) -> Option<u32> {
    match message {
        [status, rest @ ..] if *status & 0x80 != 0 && rest.len() <= 2 => Some(
            message
                .iter()
                .enumerate()
                .fold(0_u32, |packed, (i, b)| packed | (u32::from(*b) << (8 * i))),
        ),
        _ => None,
    }
}

/// What reaches the dispatcher.
enum Work {
    /// `MIM_DATA` from the input `id`.
    Short {
        id: u64,
        message: u32,
        at: u64,
    },
    /// `MIM_LONGDATA`: the header, one of the input's own buffers, now filled or given back.
    Long {
        id: u64,
        header: usize,
        at: u64,
    },
    /// A device interface came or went.
    Devices,
    Open {
        name: String,
        reply: SyncSender<io::Result<()>>,
    },
    Close {
        name: String,
        reply: SyncSender<()>,
    },
    Send {
        name: String,
        messages: Vec<Vec<u8>>,
        reply: SyncSender<io::Result<()>>,
    },
    Quit,
}

/// What a callback reads through its instance pointer. Freed only after the handle that calls it is
/// closed, or the registration is gone.
struct Context {
    id: u64,
    work: Sender<Work>,
}

unsafe extern "system" fn on_input(_: HMIDIIN, message: u32, instance: usize, p1: usize, _: usize) {
    if message != MM_MIM_DATA && message != MM_MIM_LONGDATA {
        return;
    }
    let at = now_ns();
    // SAFETY: `instance` is the Context of this input, alive until after midiInClose returns.
    let context = unsafe { &*(instance as *const Context) };
    let work = if message == MM_MIM_DATA {
        Work::Short {
            id: context.id,
            message: p1 as u32,
            at,
        }
    } else {
        Work::Long {
            id: context.id,
            header: p1,
            at,
        }
    };
    // Only a channel send here: WinMM forbids calling it back from its callback.
    let _ = context.work.send(work);
}

unsafe extern "system" fn on_devices(
    _: HCMNOTIFICATION,
    context: *const c_void,
    _: CM_NOTIFY_ACTION,
    _: *const CM_NOTIFY_EVENT_DATA,
    _: u32,
) -> u32 {
    // SAFETY: the Context of the registration, freed only after CM_Unregister_Notification returns.
    let context = unsafe { &*(context as *const Context) };
    let _ = context.work.send(Work::Devices);
    0
}

/// One SysEx buffer: the header and its bytes, boxed so neither moves while the driver holds them.
struct Buffer {
    header: MIDIHDR,
    data: [u8; SYSEX_BUFFER_BYTES],
}

struct Input {
    id: u64,
    handle: HMIDIIN,
    context: *mut Context,
    // WinMM keeps a pointer to each buffer: the box keeps its address when the Vec grows.
    #[allow(clippy::vec_box)]
    buffers: Vec<Box<Buffer>>,
    splitter: Splitter,
}

impl Input {
    fn open(index: u32, id: u64, work: Sender<Work>) -> io::Result<Self> {
        let context = Box::into_raw(Box::new(Context { id, work }));
        let mut handle: HMIDIIN = ptr::null_mut();
        // SAFETY: the callback reads `context`, which lives until after midiInClose (Drop).
        let status = unsafe {
            midiInOpen(
                &mut handle,
                index,
                on_input as *const () as usize,
                context as usize,
                CALLBACK_FUNCTION,
            )
        };
        if status != MMSYSERR_NOERROR {
            // SAFETY: never handed to a live handle.
            drop(unsafe { Box::from_raw(context) });
            return Err(mm_error("midiInOpen", status));
        }
        let mut input = Self {
            id,
            handle,
            context,
            buffers: Vec::new(),
            splitter: Splitter::default(),
        };
        for _ in 0..SYSEX_BUFFERS {
            let mut buffer = Box::new(Buffer {
                header: MIDIHDR::default(),
                data: [0; SYSEX_BUFFER_BYTES],
            });
            buffer.header.lpData = buffer.data.as_mut_ptr();
            buffer.header.dwBufferLength = SYSEX_BUFFER_BYTES as u32;
            let header: *mut MIDIHDR = &raw mut buffer.header;
            let size = mem::size_of::<MIDIHDR>() as u32;
            // SAFETY: an open handle and a boxed header that outlives it (unprepared in Drop).
            let status = unsafe { midiInPrepareHeader(handle, header, size) };
            if status != MMSYSERR_NOERROR {
                return Err(mm_error("midiInPrepareHeader", status));
            }
            input.buffers.push(buffer);
            // SAFETY: a prepared header of this handle.
            let status = unsafe { midiInAddBuffer(handle, header, size) };
            if status != MMSYSERR_NOERROR {
                return Err(mm_error("midiInAddBuffer", status));
            }
        }
        // SAFETY: an open handle.
        let status = unsafe { midiInStart(handle) };
        if status != MMSYSERR_NOERROR {
            return Err(mm_error("midiInStart", status));
        }
        Ok(input)
    }

    /// The bytes of a filled buffer; the buffer goes back to the driver.
    fn take(&mut self, header: usize) -> Option<Vec<u8>> {
        let buffer = self
            .buffers
            .iter_mut()
            .find(|b| ptr::addr_eq(&raw const b.header, header as *const MIDIHDR))?;
        let recorded = (buffer.header.dwBytesRecorded as usize).min(SYSEX_BUFFER_BYTES);
        let bytes = buffer.data[..recorded].to_vec();
        buffer.header.dwBytesRecorded = 0;
        let header: *mut MIDIHDR = &raw mut buffer.header;
        // SAFETY: a prepared header of this open handle, given back after its data was copied.
        unsafe { midiInAddBuffer(self.handle, header, mem::size_of::<MIDIHDR>() as u32) };
        Some(bytes)
    }
}

impl Drop for Input {
    fn drop(&mut self) {
        let size = mem::size_of::<MIDIHDR>() as u32;
        // SAFETY: our open handle. Reset gives every buffer back (their MIM_LONGDATA are queued and
        // ignored, since this input leaves the map first); the headers are unprepared before they are
        // freed, and the Context after the handle is closed, when no callback can run.
        unsafe {
            midiInStop(self.handle);
            midiInReset(self.handle);
            for buffer in &mut self.buffers {
                midiInUnprepareHeader(self.handle, &raw mut buffer.header, size);
            }
            midiInClose(self.handle);
            drop(Box::from_raw(self.context));
        }
    }
}

// SAFETY: WinMM handles may be used from any thread; each Input is used by the dispatcher only, and its
// Context is freed once, in Drop, after the handle is closed.
unsafe impl Send for Input {}

struct Output(HMIDIOUT);

// SAFETY: a WinMM output handle may be used and closed from any thread.
unsafe impl Send for Output {}

impl Output {
    fn open(index: u32) -> io::Result<Self> {
        let mut handle: HMIDIOUT = ptr::null_mut();
        // SAFETY: an out pointer; no callback.
        let status = unsafe { midiOutOpen(&mut handle, index, 0, 0, CALLBACK_NULL) };
        if status != MMSYSERR_NOERROR {
            return Err(mm_error("midiOutOpen", status));
        }
        Ok(Self(handle))
    }

    fn send(&self, messages: &[Vec<u8>]) -> io::Result<()> {
        for message in messages {
            if message.first() == Some(&0xf0) {
                self.send_long(message)?;
            } else if let Some(packed) = pack_short(message) {
                // SAFETY: our open handle.
                let status = unsafe { midiOutShortMsg(self.0, packed) };
                if status != MMSYSERR_NOERROR {
                    return Err(mm_error("midiOutShortMsg", status));
                }
            }
        }
        Ok(())
    }

    fn send_long(&self, message: &[u8]) -> io::Result<()> {
        if message.len() > MAX_SYSEX {
            return Ok(());
        }
        let mut data = message.to_vec();
        let mut header = MIDIHDR {
            lpData: data.as_mut_ptr(),
            dwBufferLength: data.len() as u32,
            ..MIDIHDR::default()
        };
        let size = mem::size_of::<MIDIHDR>() as u32;
        let header: *mut MIDIHDR = &raw mut header;
        // SAFETY: our open handle; `header` and `data` live until it is unprepared below.
        let status = unsafe { midiOutPrepareHeader(self.0, header, size) };
        if status != MMSYSERR_NOERROR {
            return Err(mm_error("midiOutPrepareHeader", status));
        }
        // SAFETY: a prepared header.
        let sent = unsafe { midiOutLongMsg(self.0, header, size) };
        let until = Instant::now() + SEND_DEADLINE;
        loop {
            // SAFETY: a prepared header; refused with STILLPLAYING while the driver holds it.
            let status = unsafe { midiOutUnprepareHeader(self.0, header, size) };
            if status != MIDIERR_STILLPLAYING {
                break;
            }
            if Instant::now() >= until {
                // SAFETY: our open handle; the reset hands the buffer back so it can be unprepared.
                unsafe { midiOutReset(self.0) };
            }
            thread::sleep(Duration::from_millis(1));
        }
        drop(data);
        if sent != MMSYSERR_NOERROR {
            return Err(mm_error("midiOutLongMsg", sent));
        }
        Ok(())
    }
}

impl Drop for Output {
    fn drop(&mut self) {
        // SAFETY: our open handle, closed once.
        unsafe {
            midiOutReset(self.0);
            midiOutClose(self.0);
        }
    }
}

struct Port {
    input: Input,
    output: Option<Output>,
}

/// The dispatcher's state; lives on its thread only.
struct Dispatcher {
    work: Sender<Work>,
    events: Sender<Vec<PortEvent>>,
    known: Vec<String>,
    open: BTreeMap<String, Port>,
    next_id: u64,
    rescan_every: Duration,
}

impl Dispatcher {
    fn run(mut self, receiver: Receiver<Work>) {
        self.rescan();
        let mut next_scan = Instant::now() + self.rescan_every;
        let mut soon: Vec<Instant> = Vec::new();
        loop {
            let wake = soon
                .iter()
                .copied()
                .min()
                .unwrap_or(next_scan)
                .min(next_scan);
            let work = match receiver.recv_timeout(wake.saturating_duration_since(Instant::now())) {
                Ok(work) => Some(work),
                Err(RecvTimeoutError::Timeout) => None,
                Err(RecvTimeoutError::Disconnected) => break,
            };
            let now = Instant::now();
            match work {
                Some(Work::Quit) => break,
                Some(Work::Devices) => soon.extend(RESCAN_AFTER_NOTICE.iter().map(|d| now + *d)),
                Some(work) => self.handle(work),
                None => {}
            }
            let due = soon.iter().any(|t| *t <= now) || next_scan <= now;
            if due {
                soon.retain(|t| *t > now);
                next_scan = now + self.rescan_every;
                self.rescan();
            }
        }
        // Closing the ports here, on the thread that opened them.
        self.open.clear();
    }

    fn handle(&mut self, work: Work) {
        match work {
            Work::Short { id, message, at } => {
                let bytes = message.to_le_bytes();
                let length = short_length(bytes[0]);
                self.receive(id, &bytes[..length], at);
            }
            Work::Long { id, header, at } => {
                let Some((_, port)) = self.open.iter_mut().find(|(_, p)| p.input.id == id) else {
                    return; // A closed input: its header is gone, never read it.
                };
                if let Some(bytes) = port.input.take(header) {
                    self.receive(id, &bytes, at);
                }
            }
            Work::Open { name, reply } => {
                let _ = reply.send(self.open_port(&name));
            }
            Work::Close { name, reply } => {
                self.open.remove(&name);
                let _ = reply.send(());
            }
            Work::Send {
                name,
                messages,
                reply,
            } => {
                let _ = reply.send(self.send(&name, &messages));
            }
            Work::Devices | Work::Quit => {}
        }
    }

    fn receive(&mut self, id: u64, bytes: &[u8], at: u64) {
        let Some((name, port)) = self.open.iter_mut().find(|(_, p)| p.input.id == id) else {
            return;
        };
        let events: Vec<PortEvent> = port
            .input
            .splitter
            .split(bytes)
            .into_iter()
            .map(|piece| match piece {
                Piece::Channel(bytes) => PortEvent::Message {
                    name: name.clone(),
                    bytes,
                    host_ns: at,
                },
                Piece::SysEx(bytes) => PortEvent::SysEx {
                    name: name.clone(),
                    bytes,
                    host_ns: at,
                },
            })
            .collect();
        if !events.is_empty() {
            let _ = self.events.send(events);
        }
    }

    fn open_port(&mut self, name: &str) -> io::Result<()> {
        if self.open.contains_key(name) {
            return Ok(());
        }
        let index = input_names()
            .iter()
            .position(|n| n == name)
            .and_then(|i| u32::try_from(i).ok())
            .ok_or_else(|| {
                io::Error::new(io::ErrorKind::NotFound, format!("no MIDI source {name}"))
            })?;
        self.next_id += 1;
        let input = Input::open(index, self.next_id, self.work.clone())?;
        // Lights are optional: a source with no output still opens.
        let output = destination_index(name, &output_names()).and_then(|i| Output::open(i).ok());
        self.open.insert(name.to_owned(), Port { input, output });
        Ok(())
    }

    fn send(&mut self, name: &str, messages: &[Vec<u8>]) -> io::Result<()> {
        let Some(port) = self.open.get_mut(name) else {
            return Err(io::Error::new(
                io::ErrorKind::NotFound,
                format!("{name} is not open"),
            ));
        };
        // An output may appear after its source.
        if port.output.is_none() {
            port.output =
                destination_index(name, &output_names()).and_then(|i| Output::open(i).ok());
        }
        match &port.output {
            Some(output) => output.send(messages),
            None => Err(io::Error::new(
                io::ErrorKind::NotFound,
                format!("{name} has no destination for its lights"),
            )),
        }
    }

    /// Which sources came and went. An open one that went away is closed.
    fn rescan(&mut self) {
        let now = input_names();
        let mut events = Vec::new();
        for gone in self.known.iter().filter(|n| !now.contains(n)) {
            self.open.remove(gone);
            events.push(PortEvent::Disconnected { name: gone.clone() });
        }
        for came in now.iter().filter(|n| !self.known.contains(n)) {
            events.push(PortEvent::Connected { name: came.clone() });
        }
        self.known = now;
        if !events.is_empty() {
            let _ = self.events.send(events);
        }
    }
}

/// The registration for device notices, undone on drop.
struct Notices {
    handle: HCMNOTIFICATION,
    context: *mut Context,
}

impl Notices {
    fn register(work: Sender<Work>) -> Option<Self> {
        let context = Box::into_raw(Box::new(Context { id: 0, work }));
        let filter = CM_NOTIFY_FILTER {
            cbSize: mem::size_of::<CM_NOTIFY_FILTER>() as u32,
            Flags: CM_NOTIFY_FILTER_FLAG_ALL_INTERFACE_CLASSES,
            FilterType: CM_NOTIFY_FILTER_TYPE_DEVICEINTERFACE,
            ..CM_NOTIFY_FILTER::default()
        };
        let mut handle: HCMNOTIFICATION = ptr::null_mut();
        // SAFETY: a filled filter and a context that lives until CM_Unregister_Notification returns.
        let status = unsafe {
            CM_Register_Notification(
                &filter,
                context as *const c_void,
                Some(on_devices),
                &mut handle,
            )
        };
        if status != CR_SUCCESS {
            // SAFETY: never handed to a live registration.
            drop(unsafe { Box::from_raw(context) });
            return None;
        }
        Some(Self { handle, context })
    }
}

// SAFETY: the registration and its context are only undone in Drop, from whichever thread drops it.
unsafe impl Send for Notices {}

impl Drop for Notices {
    fn drop(&mut self) {
        // SAFETY: our registration; unregistering waits for callbacks in flight, then the context goes.
        unsafe {
            CM_Unregister_Notification(self.handle);
            drop(Box::from_raw(self.context));
        }
    }
}

/// A MIDI system on WinMM. Dropping it closes its ports and stops its threads.
pub struct WinMidi {
    work: Sender<Work>,
    notices: Option<Notices>,
    dispatcher: Option<JoinHandle<()>>,
    emitter: Option<JoinHandle<()>>,
}

impl WinMidi {
    /// A system that reports every source present as `Connected` right away, then each change. `name`
    /// names its threads.
    pub fn new(name: &str, sink: Sink) -> io::Result<Self> {
        let (work, receiver) = mpsc::channel::<Work>();
        let (events, events_rx) = mpsc::channel::<Vec<PortEvent>>();
        let emitter = thread::Builder::new()
            .name(format!("{name} midi events"))
            .spawn(move || {
                for batch in events_rx {
                    for event in batch {
                        sink(event);
                    }
                }
            })?;
        let notices = Notices::register(work.clone());
        let dispatcher = Dispatcher {
            work: work.clone(),
            events,
            known: Vec::new(),
            open: BTreeMap::new(),
            next_id: 0,
            rescan_every: match notices {
                Some(_) => RESCAN_EVERY,
                None => RESCAN_WITHOUT_NOTICES,
            },
        };
        let dispatcher = thread::Builder::new()
            .name(format!("{name} midi"))
            .spawn(move || dispatcher.run(receiver))?;
        Ok(Self {
            work,
            notices,
            dispatcher: Some(dispatcher),
            emitter: Some(emitter),
        })
    }

    fn ask<T>(&self, make: impl FnOnce(SyncSender<T>) -> Work) -> Option<T> {
        let (reply, answer) = mpsc::sync_channel(1);
        self.work.send(make(reply)).ok()?;
        answer.recv().ok()
    }
}

impl MidiSystem for WinMidi {
    fn sources(&self) -> Vec<String> {
        input_names()
    }

    /// A source whose driver does not say what it is counts as a device.
    fn is_device(&self, name: &str) -> bool {
        input_names()
            .iter()
            .position(|n| n == name)
            .and_then(|i| interface_path(i as u32))
            .is_none_or(|path| is_hardware(&path))
    }

    fn open(&mut self, name: &str) -> io::Result<()> {
        let name = name.to_owned();
        self.ask(|reply| Work::Open { name, reply })
            .unwrap_or_else(|| Err(io::Error::other("the MIDI thread ended")))
    }

    fn close(&mut self, name: &str) {
        let name = name.to_owned();
        let _ = self.ask(|reply| Work::Close { name, reply });
    }

    fn send(&mut self, name: &str, messages: &[Vec<u8>]) -> io::Result<()> {
        let name = name.to_owned();
        let messages = messages.to_vec();
        self.ask(|reply| Work::Send {
            name,
            messages,
            reply,
        })
        .unwrap_or_else(|| Err(io::Error::other("the MIDI thread ended")))
    }
}

impl Drop for WinMidi {
    fn drop(&mut self) {
        // No more notices first, then the dispatcher closes every port on its own thread, and the
        // emitter ends when the dispatcher drops its sender.
        self.notices.take();
        let _ = self.work.send(Work::Quit);
        if let Some(dispatcher) = self.dispatcher.take() {
            let _ = dispatcher.join();
        }
        if let Some(emitter) = self.emitter.take() {
            let _ = emitter.join();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn repeated_names_get_a_number() {
        let names = ["DDJ-SB", "Launchpad", "DDJ-SB", "DDJ-SB"]
            .map(String::from)
            .to_vec();
        assert_eq!(
            unique(names),
            ["DDJ-SB", "Launchpad", "DDJ-SB #2", "DDJ-SB #3"]
                .map(String::from)
                .to_vec()
        );
    }

    #[test]
    fn a_source_finds_its_output() {
        let outputs = ["Microsoft GS Wavetable Synth", "MIDIOUT2 (LPX)", "LPX"].map(String::from);
        assert_eq!(destination_index("LPX", &outputs), Some(2));
        assert_eq!(destination_index("MIDIIN2 (LPX)", &outputs), Some(1));
        assert_eq!(destination_index("Other", &outputs), None);
    }

    #[test]
    fn a_virtual_cable_is_not_hardware() {
        assert!(is_hardware(
            r"\\?\usb#vid_1235&pid_0051&mi_00#7&1#{6994ad04}\global"
        ));
        assert!(!is_hardware(r"\\?\ROOT#MEDIA#0000#{6994ad04}\port"));
        assert_eq!(interface_path(u32::MAX - 1), None);
    }

    #[test]
    fn short_messages_keep_only_their_bytes() {
        assert_eq!(short_length(0x90), 3);
        assert_eq!(short_length(0xc3), 2);
        assert_eq!(short_length(0xf8), 1);
        // A clock between two notes leaves running status alone; no zero bytes leak in.
        let mut splitter = Splitter::default();
        let mut pieces = Vec::new();
        for message in [0x7f0b90_u32, 0x0000f8, 0x010c90] {
            let bytes = message.to_le_bytes();
            pieces.extend(splitter.split(&bytes[..short_length(bytes[0])]));
        }
        assert_eq!(
            pieces,
            vec![
                Piece::Channel([0x90, 0x0b, 0x7f]),
                Piece::Channel([0x90, 0x0c, 0x01])
            ]
        );
    }

    #[test]
    fn short_messages_pack_status_first() {
        assert_eq!(pack_short(&[0x90, 0x0b, 0x7f]), Some(0x7f0b90));
        assert_eq!(pack_short(&[0xc0, 0x05]), Some(0x05c0));
        assert_eq!(pack_short(&[0x0b, 0x7f]), None);
        assert_eq!(pack_short(&[]), None);
        assert_eq!(pack_short(&[0x90, 1, 2, 3]), None);
    }

    #[test]
    fn the_clock_moves_forward() {
        let a = now_ns();
        let b = now_ns();
        assert!(a > 0 && b >= a);
    }

    /// Opens every source present and reads the list; passes with no MIDI at all.
    #[test]
    fn opens_and_closes_what_is_there() {
        let (tx, rx) = mpsc::channel();
        let sink: Sink = std::sync::Arc::new(move |event| {
            let _ = tx.send(event);
        });
        let mut midi = WinMidi::new("nu9ve-midi-test", sink).expect("system");
        let sources = midi.sources();
        for name in &sources {
            let connected = rx.recv_timeout(Duration::from_secs(2)).expect("connected");
            assert!(matches!(connected, PortEvent::Connected { .. }), "{name}");
        }
        for name in &sources {
            // A device another app holds can refuse to open; it must never hang.
            if midi.open(name).is_ok() {
                midi.close(name);
            }
        }
        assert!(midi.open("no such source").is_err());
        assert!(midi.send("no such source", &[vec![0x90, 1, 1]]).is_err());
        drop(midi);
    }
}
