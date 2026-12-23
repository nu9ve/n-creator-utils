//! Windows named pipe for nu9ve-engine-v1 frames (engine §1 and §9; registry §3).
//!
//! The twin of a private Unix socket: one frame per connection, the same 1 MiB limit and an
//! I/O deadline per connection. Hardening, all from engine §9:
//!
//! - a new, unpredictable name on every start (`\\.\pipe\<prefix>-<32 hex>`); the app publishes
//!   it only inside its private root and in its registry record;
//! - `FILE_FLAG_FIRST_PIPE_INSTANCE`, so the start fails when someone took the name first;
//! - a protected DACL for the current user only (`O:<user>D:P(A;;GA;;;<user>)`) and
//!   `PIPE_REJECT_REMOTE_CLIENTS`;
//! - after each connect, the client process must run as the current user;
//! - a listening instance always exists, so the name is never free while the server runs.
//!
//! The client ([`call`]) checks that the server is the published pid and runs as the current user,
//! and asks for identification only, so the server cannot act as the client.

use std::ffi::OsStr;
use std::io::{self, Read, Write};
use std::mem;
use std::os::windows::ffi::OsStrExt;
use std::os::windows::fs::OpenOptionsExt;
use std::os::windows::io::IntoRawHandle;
use std::ptr;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, OnceLock};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

use nu9ve_json::Error;
use windows_sys::Win32::Foundation::{
    CloseHandle, ERROR_BROKEN_PIPE, ERROR_IO_PENDING, ERROR_NO_DATA, ERROR_PIPE_BUSY,
    ERROR_PIPE_CONNECTED, ERROR_PIPE_NOT_CONNECTED, GetLastError, HANDLE, HLOCAL,
    INVALID_HANDLE_VALUE, LocalFree, WAIT_OBJECT_0, WAIT_TIMEOUT,
};
use windows_sys::Win32::Security::Authorization::{
    ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
};
use windows_sys::Win32::Security::{
    GetLengthSid, GetTokenInformation, PSECURITY_DESCRIPTOR, PSID, SECURITY_ATTRIBUTES,
    TOKEN_QUERY, TOKEN_USER, TokenUser,
};
use windows_sys::Win32::Storage::FileSystem::{
    FILE_FLAG_FIRST_PIPE_INSTANCE, FILE_FLAG_OVERLAPPED, PIPE_ACCESS_DUPLEX, ReadFile,
    SECURITY_IDENTIFICATION, WriteFile,
};
use windows_sys::Win32::System::IO::{CancelIoEx, GetOverlappedResult, OVERLAPPED};
use windows_sys::Win32::System::Pipes::{
    ConnectNamedPipe, CreateNamedPipeW, GetNamedPipeClientProcessId, GetNamedPipeServerProcessId,
    PIPE_READMODE_BYTE, PIPE_REJECT_REMOTE_CLIENTS, PIPE_TYPE_BYTE, PIPE_UNLIMITED_INSTANCES,
    PIPE_WAIT, WaitNamedPipeW,
};
use windows_sys::Win32::System::Threading::{
    CreateEventW, GetCurrentProcess, OpenProcess, OpenProcessToken,
    PROCESS_QUERY_LIMITED_INFORMATION, WaitForSingleObject,
};

use crate::client::MAX_FRAME_BYTES;

/// Where every pipe name starts.
pub const PIPE_ROOT: &str = r"\\.\pipe\";
/// Connections served at the same time by [`Server::start`]; one more is closed at once.
pub const MAX_CLIENTS: usize = 8;
/// How long one connection may take to send its frame, and to read the reply (engine §9).
pub const IO_DEADLINE: Duration = Duration::from_secs(2);
const BUFFER: u32 = 64 * 1024;
const NAME_HEX: usize = 32;

/// What the server does with one request frame. The reply is one frame; an empty reply closes
/// the connection without answering.
pub type Handler = dyn Fn(&[u8]) -> Vec<u8> + Send + Sync;

/// How a [`Server`] admits and stops, for [`Server::start_with`].
#[derive(Clone, Copy, Debug)]
pub struct Options {
    /// Connections served at the same time; one more is closed at once.
    pub max_clients: usize,
    /// How long stopping waits for the connections in flight; `None` waits for all of them. A server
    /// whose requests can wait for minutes sets it, and its process ends with those threads.
    pub stop_wait: Option<Duration>,
}

impl Default for Options {
    fn default() -> Self {
        Self {
            max_clients: MAX_CLIENTS,
            stop_wait: None,
        }
    }
}

fn wide(text: &str) -> Vec<u16> {
    OsStr::new(text).encode_wide().chain(Some(0)).collect()
}

fn os_error(code: u32) -> io::Error {
    io::Error::from_raw_os_error(code as i32)
}

/// Owned kernel handle, closed on drop.
struct Handle(HANDLE);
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

/// The user SID of a process token, as its bytes.
fn token_sid(token: HANDLE) -> io::Result<Vec<u8>> {
    let mut length = 0_u32;
    // SAFETY: the size query with a null buffer is the documented pattern.
    unsafe { GetTokenInformation(token, TokenUser, ptr::null_mut(), 0, &mut length) };
    if length == 0 {
        return Err(io::Error::last_os_error());
    }
    // u64 storage keeps TOKEN_USER pointer-aligned.
    let mut buffer = vec![0_u64; (length as usize).div_ceil(8)];
    // SAFETY: the buffer holds `length` bytes and outlives the call.
    let read = unsafe {
        GetTokenInformation(
            token,
            TokenUser,
            buffer.as_mut_ptr().cast(),
            length,
            &mut length,
        )
    };
    if read == 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: GetTokenInformation(TokenUser) filled a TOKEN_USER whose SID points inside `buffer`.
    unsafe {
        let user = &*(buffer.as_ptr() as *const TOKEN_USER);
        let sid = user.User.Sid;
        let size = GetLengthSid(sid) as usize;
        Ok(std::slice::from_raw_parts(sid as *const u8, size).to_vec())
    }
}

fn process_sid(process: HANDLE) -> io::Result<Vec<u8>> {
    let mut token: HANDLE = ptr::null_mut();
    // SAFETY: a valid process handle; `token` is an out pointer.
    if unsafe { OpenProcessToken(process, TOKEN_QUERY, &mut token) } == 0 {
        return Err(io::Error::last_os_error());
    }
    let token = Handle(token);
    token_sid(token.0)
}

struct UserSid {
    bytes: Vec<u8>,
    /// SDDL form, `S-1-5-21-…`.
    sddl: String,
}

/// The SID of the user running this process, read once.
fn current_user() -> io::Result<&'static UserSid> {
    static USER: OnceLock<Option<UserSid>> = OnceLock::new();
    USER.get_or_init(|| {
        // SAFETY: the pseudo-handle of the current process needs no close.
        let bytes = process_sid(unsafe { GetCurrentProcess() }).ok()?;
        let mut text: *mut u16 = ptr::null_mut();
        // SAFETY: `bytes` is a valid SID; `text` is freed with LocalFree below.
        if unsafe { ConvertSidToStringSidW(bytes.as_ptr() as PSID, &mut text) } == 0 {
            return None;
        }
        // SAFETY: a NUL-terminated wide string allocated by the system, freed once.
        let sddl = unsafe {
            let len = (0..).take_while(|&i| *text.add(i) != 0).count();
            let sddl = String::from_utf16_lossy(std::slice::from_raw_parts(text, len));
            LocalFree(text as HLOCAL);
            sddl
        };
        Some(UserSid { bytes, sddl })
    })
    .as_ref()
    .ok_or_else(|| io::Error::other("The current user's SID cannot be read."))
}

/// True when `pid` runs as the current user. Fails closed when the process cannot be opened
/// (it exited, or it is protected or of another session).
pub fn process_is_current_user(pid: u32) -> bool {
    let Ok(user) = current_user() else {
        return false;
    };
    if pid == 0 {
        return false;
    }
    // SAFETY: a plain open by pid; the result is checked below.
    let process = Handle(unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) });
    if process.0.is_null() {
        return false;
    }
    process_sid(process.0).is_ok_and(|sid| sid == user.bytes)
}

/// The SID of the current user as text, `S-1-5-21-…`.
pub fn current_user_sid() -> io::Result<String> {
    Ok(current_user()?.sddl.clone())
}

/// The pipe's security: owner and only allowed user is the current user, nothing inherited.
pub fn pipe_sddl() -> io::Result<String> {
    let user = &current_user()?.sddl;
    Ok(format!("O:{user}D:P(A;;GA;;;{user})"))
}

/// Self-relative security descriptor parsed from SDDL, freed on drop.
struct Descriptor(PSECURITY_DESCRIPTOR);
// SAFETY: immutable after creation; only the kernel reads it.
unsafe impl Send for Descriptor {}
// SAFETY: as above.
unsafe impl Sync for Descriptor {}
impl Descriptor {
    fn from_sddl(sddl: &str) -> io::Result<Self> {
        let text = wide(sddl);
        let mut descriptor: PSECURITY_DESCRIPTOR = ptr::null_mut();
        // SAFETY: NUL-terminated input; the descriptor is freed by Drop.
        let made = unsafe {
            ConvertStringSecurityDescriptorToSecurityDescriptorW(
                text.as_ptr(),
                SDDL_REVISION_1,
                &mut descriptor,
                ptr::null_mut(),
            )
        };
        if made == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(Self(descriptor))
    }

    /// Attributes that borrow this descriptor; the handles are not inheritable.
    fn attributes(&self) -> SECURITY_ATTRIBUTES {
        SECURITY_ATTRIBUTES {
            nLength: mem::size_of::<SECURITY_ATTRIBUTES>() as u32,
            lpSecurityDescriptor: self.0,
            bInheritHandle: 0,
        }
    }
}
impl Drop for Descriptor {
    fn drop(&mut self) {
        // SAFETY: allocated by ConvertStringSecurityDescriptorToSecurityDescriptorW.
        unsafe { LocalFree(self.0 as HLOCAL) };
    }
}

/// A pipe handle opened for overlapped I/O, with its own event.
struct Channel {
    handle: Handle,
    event: Handle,
}

impl Channel {
    fn new(handle: Handle) -> io::Result<Self> {
        // SAFETY: a manual-reset event with default security, owned by `Handle`.
        let event = Handle(unsafe { CreateEventW(ptr::null(), 1, 0, ptr::null()) });
        if event.0.is_null() {
            return Err(io::Error::last_os_error());
        }
        Ok(Self { handle, event })
    }

    /// A new server instance of `name`.
    fn create(name: &[u16], first: bool, descriptor: &Descriptor) -> io::Result<Self> {
        let mut open_mode = PIPE_ACCESS_DUPLEX | FILE_FLAG_OVERLAPPED;
        if first {
            open_mode |= FILE_FLAG_FIRST_PIPE_INSTANCE;
        }
        let security = descriptor.attributes();
        // SAFETY: NUL-terminated name; the attributes borrow a live descriptor.
        let handle = Handle(unsafe {
            CreateNamedPipeW(
                name.as_ptr(),
                open_mode,
                PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
                PIPE_UNLIMITED_INSTANCES,
                BUFFER,
                BUFFER,
                0,
                &security,
            )
        });
        if handle.0 == INVALID_HANDLE_VALUE {
            return Err(io::Error::last_os_error());
        }
        Self::new(handle)
    }

    fn overlapped(&self) -> OVERLAPPED {
        // SAFETY: OVERLAPPED is plain data; zero is its documented initial state.
        let mut overlapped: OVERLAPPED = unsafe { mem::zeroed() };
        overlapped.hEvent = self.event.0;
        overlapped
    }

    /// Wait for a pending operation until `until` or `stop`; cancel it on expiry.
    fn wait(
        &self,
        overlapped: &mut OVERLAPPED,
        until: Instant,
        stop: Option<&AtomicBool>,
    ) -> io::Result<u32> {
        loop {
            // Accepting wakes 4 times a second to see `stop`; I/O keeps 100 ms precision.
            let step = Duration::from_millis(if stop.is_some() { 250 } else { 100 });
            let slice = until
                .saturating_duration_since(Instant::now())
                .min(step)
                .as_millis() as u32;
            // SAFETY: a live event handle.
            let status = unsafe { WaitForSingleObject(self.event.0, slice) };
            if status == WAIT_OBJECT_0 {
                break;
            }
            let stopped = stop.is_some_and(|flag| flag.load(Ordering::SeqCst));
            if status != WAIT_TIMEOUT || stopped || Instant::now() >= until {
                let mut ignored = 0;
                // SAFETY: cancel, then wait for the kernel to release `overlapped` before it
                // goes out of scope.
                unsafe {
                    CancelIoEx(self.handle.0, overlapped);
                    GetOverlappedResult(self.handle.0, overlapped, &mut ignored, 1);
                }
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    "pipe deadline passed",
                ));
            }
        }
        self.result(overlapped)
    }

    fn result(&self, overlapped: &OVERLAPPED) -> io::Result<u32> {
        let mut bytes = 0;
        // SAFETY: a completed operation on this handle.
        if unsafe { GetOverlappedResult(self.handle.0, overlapped, &mut bytes, 0) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(bytes)
    }

    /// False when `stop` came before a client connected.
    fn accept(&self, stop: &AtomicBool) -> io::Result<bool> {
        let mut overlapped = self.overlapped();
        // SAFETY: `overlapped` outlives the operation (waited for or cancelled below).
        if unsafe { ConnectNamedPipe(self.handle.0, &mut overlapped) } != 0 {
            return Ok(true);
        }
        // SAFETY: reads this thread's last error, right after the call.
        match unsafe { GetLastError() } {
            ERROR_PIPE_CONNECTED => Ok(true),
            ERROR_IO_PENDING => {
                let forever = Instant::now() + Duration::from_secs(60 * 60 * 24 * 365);
                match self.wait(&mut overlapped, forever, Some(stop)) {
                    Ok(_) => Ok(true),
                    Err(_) if stop.load(Ordering::SeqCst) => Ok(false),
                    Err(error) => Err(error),
                }
            }
            code => Err(os_error(code)),
        }
    }

    fn client_pid(&self) -> io::Result<u32> {
        let mut pid = 0;
        // SAFETY: a connected server handle; `pid` is an out pointer.
        if unsafe { GetNamedPipeClientProcessId(self.handle.0, &mut pid) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(pid)
    }

    fn server_pid(&self) -> io::Result<u32> {
        let mut pid = 0;
        // SAFETY: a connected client handle; `pid` is an out pointer.
        if unsafe { GetNamedPipeServerProcessId(self.handle.0, &mut pid) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(pid)
    }
}

/// Read and Write over a connected channel, bounded by one deadline.
struct Connection<'a> {
    channel: &'a Channel,
    until: Instant,
}

fn closed(error: &io::Error) -> bool {
    matches!(
        error.raw_os_error().map(|code| code as u32),
        Some(ERROR_BROKEN_PIPE | ERROR_PIPE_NOT_CONNECTED | ERROR_NO_DATA)
    )
}

impl Read for Connection<'_> {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        let mut overlapped = self.channel.overlapped();
        let len = buffer.len().min(BUFFER as usize) as u32;
        // SAFETY: the buffer and `overlapped` outlive the operation (waited for below).
        let started = unsafe {
            ReadFile(
                self.channel.handle.0,
                buffer.as_mut_ptr(),
                len,
                ptr::null_mut(),
                &mut overlapped,
            )
        };
        let result = if started != 0 {
            self.channel.result(&overlapped)
        } else {
            // SAFETY: reads this thread's last error, right after the call.
            match unsafe { GetLastError() } {
                ERROR_IO_PENDING => self.channel.wait(&mut overlapped, self.until, None),
                code => Err(os_error(code)),
            }
        };
        match result {
            Ok(bytes) => Ok(bytes as usize),
            Err(error) if closed(&error) => Ok(0),
            Err(error) => Err(error),
        }
    }
}

impl Write for Connection<'_> {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        let mut overlapped = self.channel.overlapped();
        let len = bytes.len().min(BUFFER as usize) as u32;
        // SAFETY: the bytes and `overlapped` outlive the operation (waited for below).
        let started = unsafe {
            WriteFile(
                self.channel.handle.0,
                bytes.as_ptr(),
                len,
                ptr::null_mut(),
                &mut overlapped,
            )
        };
        let written = if started != 0 {
            self.channel.result(&overlapped)?
        } else {
            // SAFETY: reads this thread's last error, right after the call.
            match unsafe { GetLastError() } {
                ERROR_IO_PENDING => self.channel.wait(&mut overlapped, self.until, None)?,
                code => return Err(os_error(code)),
            }
        };
        Ok(written as usize)
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

/// One frame: 4 bytes of big-endian length, then 1 byte to 1 MiB. `None` when the peer
/// closed before sending anything.
fn read_frame(reader: &mut impl Read) -> io::Result<Option<Vec<u8>>> {
    let mut header = [0; 4];
    let mut filled = 0;
    while filled < header.len() {
        match reader.read(&mut header[filled..])? {
            0 if filled == 0 => return Ok(None),
            0 => return Err(io::ErrorKind::UnexpectedEof.into()),
            n => filled += n,
        }
    }
    let size = u32::from_be_bytes(header) as usize;
    if size == 0 || size > MAX_FRAME_BYTES {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "frame of the wrong size",
        ));
    }
    let mut frame = vec![0; size];
    reader.read_exact(&mut frame)?;
    Ok(Some(frame))
}

fn write_frame(writer: &mut impl Write, frame: &[u8]) -> io::Result<()> {
    let size = u32::try_from(frame.len())
        .ok()
        .filter(|size| (1..=MAX_FRAME_BYTES as u32).contains(size))
        .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "frame of the wrong size"))?;
    writer.write_all(&size.to_be_bytes())?;
    writer.write_all(frame)
}

/// A new pipe name: `\\.\pipe\<prefix>-<32 random hex>`. The prefix is the app's short name,
/// ASCII letters, digits, `-` and `_`, up to 64 characters.
pub fn fresh_name(prefix: &str) -> Result<String, Error> {
    let valid = !prefix.is_empty()
        && prefix.len() <= 64
        && prefix
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
    if !valid {
        return Err(Error::new(
            "invalid_name",
            "The pipe prefix must be 1 to 64 ASCII letters, digits, '-' or '_'.",
        ));
    }
    let random = nu9ve_json::random_bytes::<{ NAME_HEX / 2 }>()?;
    let hex: String = random.iter().map(|b| format!("{b:02x}")).collect();
    Ok(format!("{PIPE_ROOT}{prefix}-{hex}"))
}

struct Admission(Arc<AtomicUsize>);
impl Drop for Admission {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

fn respond(channel: Channel, handler: &Handler) {
    let mut connection = Connection {
        channel: &channel,
        until: Instant::now() + IO_DEADLINE,
    };
    let Ok(Some(request)) = read_frame(&mut connection) else {
        return;
    };
    let reply = handler(&request);
    if reply.is_empty() {
        return;
    }
    connection.until = Instant::now() + IO_DEADLINE;
    if write_frame(&mut connection, &reply).is_ok() {
        // Closing the server end can drop bytes the client has not read yet: wait, bounded by
        // the deadline, for the one-frame client to read and close its end first.
        let mut drain = [0_u8; 256];
        while matches!(connection.read(&mut drain), Ok(n) if n > 0) {}
    }
}

/// A running pipe server. Dropping it, or [`Server::stop`], stops accepting, waits for the
/// connections in flight and releases the name.
pub struct Server {
    name: String,
    stop: Arc<AtomicBool>,
    acceptor: Option<JoinHandle<()>>,
}

impl Server {
    /// Serve frames on a fresh `\\.\pipe\<prefix>-<random>`. `handler` runs on one thread per
    /// connection, up to [`MAX_CLIENTS`] at a time; an engine that runs one request at a time
    /// queues inside it and answers `engine_busy` when the queue is full (engine §6.5).
    ///
    /// Fails with `pipe_squatted` when another process already holds the name.
    pub fn start<H>(prefix: &str, handler: H) -> Result<Self, Error>
    where
        H: Fn(&[u8]) -> Vec<u8> + Send + Sync + 'static,
    {
        Self::start_with(prefix, Options::default(), handler)
    }

    /// [`Server::start`] with its own limits.
    pub fn start_with<H>(prefix: &str, options: Options, handler: H) -> Result<Self, Error>
    where
        H: Fn(&[u8]) -> Vec<u8> + Send + Sync + 'static,
    {
        let name = fresh_name(prefix)?;
        let system = |e: io::Error| Error::new("engine_unavailable", e.to_string());
        let descriptor = Descriptor::from_sddl(&pipe_sddl().map_err(system)?).map_err(system)?;
        let wide_name = wide(&name);
        let first = Channel::create(&wide_name, true, &descriptor).map_err(|_| {
            Error::new(
                "pipe_squatted",
                "The pipe name is taken; another process may own it.",
            )
        })?;
        let stop = Arc::new(AtomicBool::new(false));
        let handler: Arc<Handler> = Arc::new(handler);
        let accepting = stop.clone();
        let acceptor = thread::Builder::new()
            .name("nu9ve-ipc-pipe".into())
            .spawn(move || {
                accept(
                    first,
                    &wide_name,
                    &descriptor,
                    &accepting,
                    &handler,
                    options,
                )
            })
            .map_err(system)?;
        Ok(Self {
            name,
            stop,
            acceptor: Some(acceptor),
        })
    }

    /// The full name, `\\.\pipe\…`, for the private endpoint file and the registry record.
    pub fn name(&self) -> &str {
        &self.name
    }

    /// Stop accepting and wait for the connections in flight (at most one I/O deadline each,
    /// plus whatever the handler takes), or only [`Options::stop_wait`] when it is set.
    pub fn stop(mut self) {
        self.shut();
    }

    fn shut(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(acceptor) = self.acceptor.take() {
            let _ = acceptor.join();
        }
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        self.shut();
    }
}

fn accept(
    first: Channel,
    name: &[u16],
    descriptor: &Descriptor,
    stop: &AtomicBool,
    handler: &Arc<Handler>,
    options: Options,
) {
    let clients = Arc::new(AtomicUsize::new(0));
    let mut listening = first;
    let mut workers: Vec<JoinHandle<()>> = Vec::new();
    while !stop.load(Ordering::SeqCst) {
        match listening.accept(stop) {
            Ok(true) => {}
            Ok(false) => break,
            Err(_) => {
                // Replace a broken instance; the name stays held by the old one meanwhile.
                match Channel::create(name, false, descriptor) {
                    Ok(next) => listening = next,
                    Err(_) => thread::sleep(Duration::from_millis(100)),
                }
                continue;
            }
        }
        // The next instance exists before this one is handed over, so the name is never free.
        let next = match Channel::create(name, false, descriptor) {
            Ok(next) => next,
            Err(_) => {
                thread::sleep(Duration::from_millis(100));
                continue;
            }
        };
        let connected = mem::replace(&mut listening, next);
        let peer_ok = connected.client_pid().is_ok_and(process_is_current_user);
        if !peer_ok || clients.load(Ordering::SeqCst) >= options.max_clients {
            continue; // Dropping closes the rejected instance.
        }
        clients.fetch_add(1, Ordering::SeqCst);
        let permit = Admission(clients.clone());
        let handler = handler.clone();
        let spawned = thread::Builder::new()
            .name("nu9ve-ipc-pipe-client".into())
            .spawn(move || {
                let _permit = permit;
                respond(connected, handler.as_ref());
            });
        if let Ok(worker) = spawned {
            workers.push(worker);
        }
        workers.retain(|worker| !worker.is_finished());
    }
    let until = options.stop_wait.map(|wait| Instant::now() + wait);
    for worker in workers {
        while until.is_some_and(|until| Instant::now() < until) && !worker.is_finished() {
            thread::sleep(Duration::from_millis(10));
        }
        if until.is_none() || worker.is_finished() {
            let _ = worker.join();
        }
    }
}

/// Send one frame to the pipe `name` served by process `pid`, and return the reply frame.
///
/// Before sending it checks that the server is `pid` and runs as the current user
/// (`peer_user` when not). Errors use the client codes of engine §7: `engine_unavailable`,
/// `timeout`, `connection_lost`, `unsafe_endpoint`.
pub fn call(name: &str, pid: u32, request: &[u8], timeout: Duration) -> Result<Vec<u8>, Error> {
    if !name.starts_with(PIPE_ROOT) || name.len() <= PIPE_ROOT.len() || name.contains('\0') {
        return Err(Error::new(
            "unsafe_endpoint",
            "The pipe name is not a local pipe.",
        ));
    }
    if request.is_empty() || request.len() > MAX_FRAME_BYTES {
        return Err(Error::new(
            "request_too_large",
            "The request does not fit in one frame.",
        ));
    }
    let until = Instant::now() + timeout;
    let wide_name = wide(name);
    let file = loop {
        let opened = std::fs::OpenOptions::new()
            .read(true)
            .write(true)
            .custom_flags(FILE_FLAG_OVERLAPPED)
            // Identification only: the server may read who the client is, never act as it.
            .security_qos_flags(SECURITY_IDENTIFICATION)
            .open(name);
        match opened {
            Ok(file) => break file,
            Err(error)
                if error.raw_os_error() == Some(ERROR_PIPE_BUSY as i32)
                    && Instant::now() < until =>
            {
                let wait = until
                    .saturating_duration_since(Instant::now())
                    .min(Duration::from_millis(250))
                    .as_millis()
                    .max(1) as u32;
                // SAFETY: a NUL-terminated name.
                unsafe { WaitNamedPipeW(wide_name.as_ptr(), wait) };
            }
            Err(error) if error.raw_os_error() == Some(ERROR_PIPE_BUSY as i32) => {
                return Err(Error::new("timeout", "The engine did not answer in time."));
            }
            Err(_) => {
                return Err(Error::new(
                    "engine_unavailable",
                    "The engine pipe is not there.",
                ));
            }
        }
    };
    let unavailable = |e: io::Error| Error::new("engine_unavailable", e.to_string());
    let channel = Channel::new(Handle(file.into_raw_handle() as HANDLE)).map_err(unavailable)?;
    let server = channel.server_pid().map_err(unavailable)?;
    if server != pid || !process_is_current_user(server) {
        return Err(Error::new(
            "peer_user",
            "The pipe server is not the recorded engine of this user.",
        ));
    }
    let io_error = |e: io::Error| {
        if e.kind() == io::ErrorKind::TimedOut {
            Error::new("timeout", "The engine did not answer in time.")
        } else {
            Error::new("connection_lost", "The connection to the engine closed.")
        }
    };
    let mut connection = Connection {
        channel: &channel,
        until,
    };
    write_frame(&mut connection, request).map_err(io_error)?;
    match read_frame(&mut connection) {
        Ok(Some(reply)) => Ok(reply),
        Ok(None) => Err(Error::new(
            "connection_lost",
            "The engine closed the pipe without answering.",
        )),
        Err(e) if e.kind() == io::ErrorKind::InvalidData => Err(Error::new(
            "connection_lost",
            "The engine sent a frame of the wrong size.",
        )),
        Err(e) => Err(io_error(e)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_fresh_and_prefixed() {
        let a = fresh_name("engine").expect("name");
        let b = fresh_name("engine").expect("name");
        assert_ne!(a, b);
        assert!(a.starts_with(r"\\.\pipe\engine-"));
        assert_eq!(a.len(), PIPE_ROOT.len() + "engine-".len() + NAME_HEX);
        for bad in ["", "a b", "a\\b", "ñ", &"x".repeat(65)] {
            assert!(fresh_name(bad).is_err(), "{bad:?}");
        }
    }

    #[test]
    fn this_process_is_the_current_user() {
        assert!(process_is_current_user(std::process::id()));
        assert!(!process_is_current_user(0));
        // The System process (pid 4) never runs as a normal user.
        assert!(!process_is_current_user(4));
        let sddl = pipe_sddl().expect("sddl");
        assert!(sddl.starts_with("O:S-1-") && sddl.contains("D:P(A;;GA;;;S-1-"));
    }

    #[test]
    fn frames_round_trip_and_refuse_bad_sizes() {
        let mut bytes = Vec::new();
        write_frame(&mut bytes, b"{}").expect("write");
        assert_eq!(bytes, [0, 0, 0, 2, b'{', b'}']);
        assert_eq!(
            read_frame(&mut bytes.as_slice()).expect("read"),
            Some(b"{}".to_vec())
        );
        assert_eq!(read_frame(&mut &[0_u8; 0][..]).expect("empty"), None);
        assert!(read_frame(&mut &[0_u8, 0, 0, 0][..]).is_err());
        assert!(read_frame(&mut &[0_u8, 0x10, 0, 1][..]).is_err());
        assert!(write_frame(&mut Vec::new(), b"").is_err());
    }
}
