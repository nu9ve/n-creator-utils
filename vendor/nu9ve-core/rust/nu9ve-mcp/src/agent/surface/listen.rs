//! §2: where the apps connect. On Unix, the private socket `runtime/surface`; on Windows, a named pipe with a
//! new name on every start, and `runtime\surface` is the private file that says which. Either way the file
//! appears ready in one rename, which is the event an app in direct mode waits for, and only this user's
//! processes get through.

#[cfg(unix)]
pub use unix::{Listener, Stream, close};
#[cfg(windows)]
pub use windows::{Listener, Stream, close};

#[cfg(unix)]
mod unix {
    use std::fs;
    use std::io;
    use std::os::unix::fs::PermissionsExt;
    use std::os::unix::io::AsRawFd;
    use std::os::unix::net::UnixListener;
    pub use std::os::unix::net::UnixStream as Stream;
    use std::path::{Path, PathBuf};
    use std::thread::JoinHandle;

    /// Ends the reads and writes of every clone.
    pub fn close(stream: &Stream) {
        let _ = stream.shutdown(std::net::Shutdown::Both);
    }

    /// §2: only this user may connect.
    fn same_user(stream: &Stream) -> bool {
        let (mut uid, mut gid) = (0, 0);
        // SAFETY: a connected socket of ours and two out pointers.
        let rc = unsafe { libc::getpeereid(stream.as_raw_fd(), &mut uid, &mut gid) };
        // SAFETY: no arguments.
        rc == 0 && uid == unsafe { libc::geteuid() }
    }

    pub struct Listener {
        socket: PathBuf,
        /// The write end of the pipe that wakes the accepting thread.
        wake: i32,
        thread: Option<JoinHandle<()>>,
    }

    impl Listener {
        /// Serves `socket`; `accepted` gets each connection of this user, on the accepting thread.
        pub fn start(
            socket: &Path,
            accepted: impl FnMut(Stream) + Send + 'static,
        ) -> io::Result<Self> {
            let runtime = socket
                .parent()
                .ok_or_else(|| io::Error::other("no folder for the socket"))?;
            fs::create_dir_all(runtime)?;
            fs::set_permissions(runtime, fs::Permissions::from_mode(0o700))?;
            if fs::symlink_metadata(socket).is_ok() {
                // The serve lock is held: a socket left here is from an agent that did not stop in order.
                fs::remove_file(socket)?;
            }
            // Bound under a temporary name and renamed once it is 0600: an app that sees the socket appear
            // always finds it private, and the rename is the one event its folder watch needs (§2).
            let staging = runtime.join(format!(".surface.{}", std::process::id()));
            let _ = fs::remove_file(&staging);
            let listener = UnixListener::bind(&staging)?;
            fs::set_permissions(&staging, fs::Permissions::from_mode(0o600))?;
            fs::rename(&staging, socket)?;

            let mut pipe = [0; 2];
            // SAFETY: room for the two ends.
            if unsafe { libc::pipe(pipe.as_mut_ptr()) } != 0 {
                return Err(io::Error::last_os_error());
            }
            let stop = pipe[0];
            let thread = std::thread::spawn(move || {
                accept(listener, stop, accepted);
                // SAFETY: the read end, ours, closed once.
                unsafe { libc::close(stop) };
            });
            Ok(Self {
                socket: socket.to_path_buf(),
                wake: pipe[1],
                thread: Some(thread),
            })
        }

        /// What `engine_info` says: the path of the socket.
        pub fn address(&self) -> String {
            self.socket.to_string_lossy().into_owned()
        }

        /// Accepts nothing more, even if the socket file is gone.
        pub fn stop(&mut self) {
            let Some(thread) = self.thread.take() else {
                return;
            };
            // SAFETY: one byte to our own pipe.
            unsafe { libc::write(self.wake, [1u8].as_ptr().cast(), 1) };
            let _ = thread.join();
            // SAFETY: the write end, ours, closed once.
            unsafe { libc::close(self.wake) };
        }
    }

    impl Drop for Listener {
        fn drop(&mut self) {
            self.stop();
            let _ = fs::remove_file(&self.socket);
        }
    }

    /// Waits on the socket and the stop pipe at once: it sleeps in the kernel until one is ready.
    fn accept(listener: UnixListener, stop: i32, mut accepted: impl FnMut(Stream)) {
        loop {
            let mut fds = [
                libc::pollfd {
                    fd: listener.as_raw_fd(),
                    events: libc::POLLIN,
                    revents: 0,
                },
                libc::pollfd {
                    fd: stop,
                    events: libc::POLLIN,
                    revents: 0,
                },
            ];
            // SAFETY: two valid pollfds; no timeout.
            let n = unsafe { libc::poll(fds.as_mut_ptr(), 2, -1) };
            if n < 0 {
                if io::Error::last_os_error().kind() == io::ErrorKind::Interrupted {
                    continue;
                }
                break;
            }
            if fds[1].revents != 0 {
                break;
            }
            if fds[0].revents == 0 {
                continue;
            }
            let Ok((stream, _)) = listener.accept() else {
                continue;
            };
            if same_user(&stream) {
                accepted(stream);
            }
        }
    }
}

#[cfg(windows)]
mod windows {
    pub use nu9ve_ipc::pipe::Stream;
    use nu9ve_ipc::pipe::StreamServer;
    use serde_json::json;
    use std::fs;
    use std::io;
    use std::path::{Path, PathBuf};

    /// Ends the reads and writes of every clone.
    pub fn close(stream: &Stream) {
        stream.shutdown();
    }

    pub struct Listener {
        file: PathBuf,
        name: String,
        server: Option<StreamServer>,
    }

    impl Listener {
        /// Serves a pipe and names it in `file`; `accepted` gets each connection of this user, on the
        /// accepting thread.
        pub fn start(
            file: &Path,
            accepted: impl FnMut(Stream) + Send + 'static,
        ) -> io::Result<Self> {
            let me = nu9ve_ipc::process(std::process::id())
                .ok_or_else(|| io::Error::other("this process has no start time"))?;
            let server = StreamServer::start("nu9ve-surface", accepted)
                .map_err(|e| io::Error::other(e.to_string()))?;
            let name = server.name().to_owned();
            // Written once the pipe answers. The serve lock is held: a file left here is from an agent that
            // did not stop in order.
            let text = json!({
                "contract": super::super::CONTRACT,
                "pipe": name,
                "pid": std::process::id(),
                "process_start_us": me.start_us,
            });
            nu9ve_fs::atomic_write_with(
                file,
                text.to_string().as_bytes(),
                nu9ve_fs::SyncMode::Plain,
            )
            .map_err(io::Error::from)?;
            Ok(Self {
                file: file.to_path_buf(),
                name,
                server: Some(server),
            })
        }

        /// What `engine_info` says: the name of the pipe.
        pub fn address(&self) -> String {
            self.name.clone()
        }

        /// Accepts nothing more.
        pub fn stop(&mut self) {
            self.server.take();
        }
    }

    impl Drop for Listener {
        fn drop(&mut self) {
            self.stop();
            let _ = fs::remove_file(&self.file);
        }
    }

    #[cfg(test)]
    mod tests {
        use super::*;
        use std::os::windows::fs::OpenOptionsExt;
        use std::time::Duration;

        #[test]
        fn a_file_left_behind_is_replaced_once_its_reader_is_done() {
            let tmp = tempfile::tempdir().unwrap();
            let file = tmp.path().join("surface");
            fs::write(&file, "{}").unwrap();
            // Open for reading, and shared only for reading.
            let reader = fs::OpenOptions::new()
                .read(true)
                .share_mode(1)
                .open(&file)
                .unwrap();
            let done = std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(200));
                drop(reader);
            });
            let listener = Listener::start(&file, |_| {}).unwrap();
            done.join().unwrap();
            let said: serde_json::Value =
                serde_json::from_slice(&fs::read(&file).unwrap()).unwrap();
            assert_eq!(said["pipe"], listener.address());
            drop(listener);
            assert!(!file.exists());
        }
    }
}
