//! A pipe connection that stays open and is read and written at the same time, as a Unix stream: any framing on
//! top, no deadline unless one is set. A wait sleeps in the kernel until there are bytes, the peer goes away or
//! [`Stream::shutdown`] says to stop; nothing wakes by time.

use super::{
    Arc, BUFFER, Channel, Descriptor, Duration, ERROR_IO_PENDING, Error, GetLastError,
    GetOverlappedResult, Handle, Instant, JoinHandle, OVERLAPPED, Read, ReadFile, Write, WriteFile,
    closed, fresh_name, io, mem, open, os_error, pipe_sddl, process_is_current_user, ptr, thread,
    wide, win,
};
use windows_sys::Win32::Foundation::ERROR_PIPE_CONNECTED;
use windows_sys::Win32::System::IO::CancelIoEx;
use windows_sys::Win32::System::Pipes::ConnectNamedPipe;

struct Shared {
    handle: Handle,
    /// Set by [`Stream::shutdown`]: every read and write of every clone ends.
    closed: Handle,
}

/// One end of a connection. Each clone waits on its own event, so one thread may read a clone while another
/// writes another. The pipe closes when the last clone is dropped; what was written stays for the peer to read.
pub struct Stream {
    shared: Arc<Shared>,
    event: Handle,
    read_timeout: Option<Duration>,
    write_timeout: Option<Duration>,
}

impl Stream {
    fn new(channel: Channel) -> io::Result<Self> {
        Ok(Self {
            shared: Arc::new(Shared {
                handle: channel.handle,
                closed: win::event()?,
            }),
            event: channel.event,
            read_timeout: None,
            write_timeout: None,
        })
    }

    /// Another handle on the same connection, for another thread.
    pub fn try_clone(&self) -> io::Result<Self> {
        Ok(Self {
            shared: self.shared.clone(),
            event: win::event()?,
            read_timeout: self.read_timeout,
            write_timeout: self.write_timeout,
        })
    }

    /// How long a read of this clone waits for bytes; `None`, the default, waits for ever.
    pub fn set_read_timeout(&mut self, limit: Option<Duration>) -> io::Result<()> {
        self.read_timeout = limit;
        Ok(())
    }

    /// How long a write of this clone waits for a peer that does not read; `None`, the default, for ever.
    pub fn set_write_timeout(&mut self, limit: Option<Duration>) -> io::Result<()> {
        self.write_timeout = limit;
        Ok(())
    }

    /// Ends the reads and writes of every clone, in any thread; the peer sees the end once they are dropped.
    pub fn shutdown(&self) {
        win::set(&self.shared.closed);
    }

    fn overlapped(&self) -> OVERLAPPED {
        // SAFETY: OVERLAPPED is plain data; zero is its documented initial state.
        let mut overlapped: OVERLAPPED = unsafe { mem::zeroed() };
        overlapped.hEvent = self.event.0;
        overlapped
    }

    /// Waits for an operation just started (`started` is what its call returned) and gives its bytes. The
    /// kernel no longer holds `overlapped` nor its buffer when this returns.
    fn finish(
        &self,
        overlapped: &OVERLAPPED,
        started: i32,
        limit: Option<Duration>,
    ) -> io::Result<usize> {
        let handle = self.shared.handle.0;
        let mut bytes = 0;
        if started == 0 {
            // SAFETY: reads this thread's last error, right after the call.
            match unsafe { GetLastError() } {
                ERROR_IO_PENDING => {}
                code => return Err(os_error(code)),
            }
            let why = match win::wait_any(&[self.event.0, self.shared.closed.0], limit) {
                Ok(Some(0)) => None,
                Ok(Some(_)) => Some(io::ErrorKind::BrokenPipe.into()),
                Ok(None) => Some(io::ErrorKind::TimedOut.into()),
                Err(e) => Some(e),
            };
            if let Some(why) = why {
                // SAFETY: cancel, then wait for the kernel to release `overlapped`. The operation may have
                // ended just before: then its bytes count.
                let done = unsafe {
                    CancelIoEx(handle, overlapped);
                    GetOverlappedResult(handle, overlapped, &mut bytes, 1)
                };
                return if done != 0 && bytes > 0 {
                    Ok(bytes as usize)
                } else {
                    Err(why)
                };
            }
        }
        // SAFETY: a completed operation on this handle.
        if unsafe { GetOverlappedResult(handle, overlapped, &mut bytes, 0) } == 0 {
            return Err(io::Error::last_os_error());
        }
        Ok(bytes as usize)
    }
}

impl Read for Stream {
    /// `Ok(0)` when the peer closed or the connection was shut down.
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        if buffer.is_empty() || win::is_set(&self.shared.closed) {
            return Ok(0);
        }
        let mut overlapped = self.overlapped();
        // SAFETY: the buffer and `overlapped` outlive the operation (`finish` waits for it).
        let started = unsafe {
            ReadFile(
                self.shared.handle.0,
                buffer.as_mut_ptr(),
                buffer.len().min(BUFFER as usize) as u32,
                ptr::null_mut(),
                &mut overlapped,
            )
        };
        match self.finish(&overlapped, started, self.read_timeout) {
            Err(e) if closed(&e) || e.kind() == io::ErrorKind::BrokenPipe => Ok(0),
            result => result,
        }
    }
}

impl Write for Stream {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        if bytes.is_empty() {
            return Ok(0);
        }
        if win::is_set(&self.shared.closed) {
            return Err(io::ErrorKind::BrokenPipe.into());
        }
        let mut overlapped = self.overlapped();
        // SAFETY: the bytes and `overlapped` outlive the operation (`finish` waits for it).
        let started = unsafe {
            WriteFile(
                self.shared.handle.0,
                bytes.as_ptr(),
                bytes.len().min(BUFFER as usize) as u32,
                ptr::null_mut(),
                &mut overlapped,
            )
        };
        self.finish(&overlapped, started, self.write_timeout)
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

/// A pipe server of [`Stream`]s, with the hardening of [`super::Server`]: a fresh name, this user only, and a
/// listening instance at all times. Dropping it stops accepting; the streams it handed over go on, are for
/// their owner to shut down, and keep the name until the last one closes.
pub struct StreamServer {
    name: String,
    stop: Arc<Handle>,
    acceptor: Option<JoinHandle<()>>,
}

impl StreamServer {
    /// Serves `\\.\pipe\<prefix>-<random>`. `accepted` gets each connection of this user, on the accepting
    /// thread: it must hand it over and return.
    pub fn start<F>(prefix: &str, mut accepted: F) -> Result<Self, Error>
    where
        F: FnMut(Stream) + Send + 'static,
    {
        let name = fresh_name(prefix)?;
        let system = |e: io::Error| Error::new("engine_unavailable", e.to_string());
        let descriptor = Descriptor::from_sddl(&pipe_sddl().map_err(system)?).map_err(system)?;
        let wide_name = wide(&name);
        let mut listening = Channel::create(&wide_name, true, &descriptor).map_err(|_| {
            Error::new(
                "pipe_squatted",
                "The pipe name is taken; another process may own it.",
            )
        })?;
        let stop = Arc::new(win::event().map_err(system)?);
        let stopping = stop.clone();
        let acceptor = thread::Builder::new()
            .name("nu9ve-ipc-pipe-streams".into())
            .spawn(move || {
                loop {
                    let connected = match wait_for_client(&listening, &stopping) {
                        Ok(true) => true,
                        Ok(false) => return,
                        // A client that came and went already: that instance is spent.
                        Err(_) => false,
                    };
                    // The next instance exists before this one is handed over, so the name is never free.
                    let next = loop {
                        match Channel::create(&wide_name, false, &descriptor) {
                            Ok(next) => break next,
                            // Out of memory or handles: try again soon, or stop.
                            Err(_) => {
                                let pause = Some(Duration::from_millis(100));
                                if !matches!(win::wait_any(&[stopping.0], pause), Ok(None)) {
                                    return;
                                }
                            }
                        }
                    };
                    let client = mem::replace(&mut listening, next);
                    if connected
                        && client.client_pid().is_ok_and(process_is_current_user)
                        && let Ok(stream) = Stream::new(client)
                    {
                        accepted(stream);
                    }
                }
            })
            .map_err(system)?;
        Ok(Self {
            name,
            stop,
            acceptor: Some(acceptor),
        })
    }

    /// The full name, `\\.\pipe\…`.
    pub fn name(&self) -> &str {
        &self.name
    }
}

impl Drop for StreamServer {
    fn drop(&mut self) {
        win::set(&self.stop);
        if let Some(acceptor) = self.acceptor.take() {
            let _ = acceptor.join();
        }
    }
}

/// Sleeps until a client connects to `listening`; false when `stop` came first.
fn wait_for_client(listening: &Channel, stop: &Handle) -> io::Result<bool> {
    let overlapped = &mut listening.overlapped();
    // SAFETY: `overlapped` outlives the operation: it is waited for, or cancelled and waited for, below.
    if unsafe { ConnectNamedPipe(listening.handle.0, overlapped) } == 0 {
        // SAFETY: reads this thread's last error, right after the call.
        match unsafe { GetLastError() } {
            ERROR_PIPE_CONNECTED => return Ok(true),
            ERROR_IO_PENDING => {}
            code => return Err(os_error(code)),
        }
        let woken = win::wait_any(&[stop.0, listening.event.0], None);
        if !matches!(woken, Ok(Some(1))) {
            let mut ignored = 0;
            // SAFETY: cancel, then wait for the kernel to release `overlapped`.
            unsafe {
                CancelIoEx(listening.handle.0, overlapped);
                GetOverlappedResult(listening.handle.0, overlapped, &mut ignored, 1);
            }
            return woken.map(|_| false);
        }
        listening.result(overlapped)?;
    }
    Ok(true)
}

/// Connects to the pipe `name` served by process `pid`, waiting up to `timeout` for a free instance, with the
/// checks of [`super::call`]: the server is `pid` and runs as the current user, and may only identify the client.
pub fn connect(name: &str, pid: u32, timeout: Duration) -> Result<Stream, Error> {
    let channel = open(name, pid, Instant::now() + timeout)?;
    Stream::new(channel).map_err(|e| Error::new("engine_unavailable", e.to_string()))
}
