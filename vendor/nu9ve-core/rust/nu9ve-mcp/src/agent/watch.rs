//! Folder changes by kqueue: the given folders and their subfolders (one per profile). The surface
//! watches the controllers and recording folders with it, and the lights the recording folder (§6.1).

use std::io;
use std::os::unix::ffi::OsStrExt;
use std::path::PathBuf;
use std::time::Duration;

const USER: usize = 1;

fn event(ident: usize, filter: i16, flags: u16, fflags: u32) -> libc::kevent {
    libc::kevent {
        ident,
        filter,
        flags,
        fflags,
        data: 0,
        udata: std::ptr::null_mut(),
    }
}

/// What [`Watcher::wait_for`] saw.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wait {
    Changed,
    Timeout,
    Stopped,
}

pub struct Watcher {
    kq: i32,
    roots: Vec<PathBuf>,
    open: Vec<(PathBuf, i32)>,
}

#[derive(Clone, Copy)]
pub struct Stopper(i32);

impl Stopper {
    pub fn stop(self) {
        let trigger = event(USER, libc::EVFILT_USER, 0, libc::NOTE_TRIGGER);
        // SAFETY: one kevent in, none out, on our kqueue.
        unsafe {
            libc::kevent(
                self.0,
                &trigger,
                1,
                std::ptr::null_mut(),
                0,
                std::ptr::null(),
            )
        };
    }
}

impl Watcher {
    pub fn new(roots: Vec<PathBuf>) -> io::Result<Self> {
        // SAFETY: no arguments; negative is an error.
        let kq = unsafe { libc::kqueue() };
        if kq < 0 {
            return Err(io::Error::last_os_error());
        }
        let user = event(USER, libc::EVFILT_USER, libc::EV_ADD | libc::EV_CLEAR, 0);
        // SAFETY: one valid kevent in.
        unsafe { libc::kevent(kq, &user, 1, std::ptr::null_mut(), 0, std::ptr::null()) };
        let mut w = Self {
            kq,
            roots,
            open: Vec::new(),
        };
        w.rearm();
        Ok(w)
    }

    pub fn stopper(&self) -> Stopper {
        Stopper(self.kq)
    }

    /// Watches every root and its subfolders that exist and are not watched yet.
    fn rearm(&mut self) {
        let mut folders = Vec::new();
        for root in &self.roots {
            // A folder that does not exist yet (the first app creates `controllers/`): watch the
            // nearest one that does, and the folder itself once it appears.
            if !root.is_dir() {
                if let Some(parent) = root.ancestors().skip(1).find(|p| p.is_dir()) {
                    folders.push(parent.to_path_buf());
                }
                continue;
            }
            folders.push(root.clone());
            for e in std::fs::read_dir(root).into_iter().flatten().flatten() {
                if e.file_type().is_ok_and(|t| t.is_dir()) {
                    folders.push(e.path());
                }
            }
        }
        for folder in folders {
            if self.open.iter().any(|(p, _)| *p == folder) {
                continue;
            }
            let Ok(c) = std::ffi::CString::new(folder.as_os_str().as_bytes()) else {
                continue;
            };
            // SAFETY: a NUL-terminated path, opened only for events.
            let fd = unsafe { libc::open(c.as_ptr(), libc::O_EVTONLY) };
            if fd < 0 {
                continue;
            }
            let watch = event(
                fd as usize,
                libc::EVFILT_VNODE,
                libc::EV_ADD | libc::EV_CLEAR,
                libc::NOTE_WRITE | libc::NOTE_DELETE | libc::NOTE_RENAME | libc::NOTE_EXTEND,
            );
            // SAFETY: one valid kevent in.
            let rc = unsafe {
                libc::kevent(
                    self.kq,
                    &watch,
                    1,
                    std::ptr::null_mut(),
                    0,
                    std::ptr::null(),
                )
            };
            if rc < 0 {
                // SAFETY: just opened.
                unsafe { libc::close(fd) };
            } else {
                self.open.push((folder, fd));
            }
        }
    }

    /// Waits for a change; false once stopped.
    pub fn wait(&mut self) -> bool {
        self.wait_for(None) == Wait::Changed
    }

    /// Waits for a change, at most `limit` (`None`: until something happens).
    pub fn wait_for(&mut self, limit: Option<Duration>) -> Wait {
        let mut out = [event(0, 0, 0, 0); 8];
        let timeout = limit.map(|d| libc::timespec {
            tv_sec: d.as_secs().try_into().unwrap_or(libc::time_t::MAX),
            tv_nsec: d.subsec_nanos().into(),
        });
        let timeout_ptr = timeout
            .as_ref()
            .map_or(std::ptr::null(), |t| t as *const libc::timespec);
        loop {
            // SAFETY: room for 8 events; the timeout, if any, lives until the call returns.
            let n = unsafe {
                libc::kevent(
                    self.kq,
                    std::ptr::null(),
                    0,
                    out.as_mut_ptr(),
                    out.len() as i32,
                    timeout_ptr,
                )
            };
            if n < 0 {
                if io::Error::last_os_error().kind() == io::ErrorKind::Interrupted {
                    continue;
                }
                return Wait::Stopped;
            }
            if n == 0 {
                return Wait::Timeout;
            }
            let mut changed = false;
            for ev in &out[..n as usize] {
                if ev.filter == libc::EVFILT_USER {
                    return Wait::Stopped;
                }
                if ev.fflags & (libc::NOTE_DELETE | libc::NOTE_RENAME) != 0 {
                    let fd = ev.ident as i32;
                    self.open.retain(|(_, f)| *f != fd);
                    // SAFETY: ours, forgotten above.
                    unsafe { libc::close(fd) };
                }
                changed = true;
            }
            self.rearm();
            if changed {
                return Wait::Changed;
            }
        }
    }
}

impl Drop for Watcher {
    fn drop(&mut self) {
        for (_, fd) in &self.open {
            // SAFETY: our descriptors, closed once.
            unsafe { libc::close(*fd) };
        }
        // SAFETY: our kqueue.
        unsafe { libc::close(self.kq) };
    }
}
