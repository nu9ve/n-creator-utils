//! Folder changes on Windows, by the change notifications of the system: a watcher sleeps in the kernel until
//! something is written in its folders. What a record, a signal or a map needs, where there is no notification of
//! its own (nu9ve-recording-v1 §3).

use std::io;
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use windows_sys::Win32::Foundation::{HANDLE, INVALID_HANDLE_VALUE};
use windows_sys::Win32::Storage::FileSystem::{
    FILE_NOTIFY_CHANGE_DIR_NAME, FILE_NOTIFY_CHANGE_FILE_NAME, FILE_NOTIFY_CHANGE_LAST_WRITE,
    FILE_NOTIFY_CHANGE_SIZE, FindCloseChangeNotification, FindFirstChangeNotificationW,
};

use crate::win::{self, Handle};

/// The kernel waits on 64 handles at a time, and two are the stop and the nudge.
const MAX_FOLDERS: usize = 62;

/// What [`Watcher::wait_for`] saw.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wait {
    Changed,
    Timeout,
    Stopped,
    /// Another thread woke it with a [`Nudger`].
    Nudged,
}

/// One notification, closed on drop. `whole` is a folder with everything below it; without it, only its
/// direct subfolders coming and going.
struct Notice {
    folder: PathBuf,
    whole: bool,
    handle: HANDLE,
}

// SAFETY: a notification handle may be waited on and closed from any thread.
unsafe impl Send for Notice {}

impl Notice {
    fn new(folder: &Path, whole: bool) -> Option<Self> {
        let name: Vec<u16> = folder.as_os_str().encode_wide().chain(Some(0)).collect();
        let what = if whole {
            FILE_NOTIFY_CHANGE_FILE_NAME
                | FILE_NOTIFY_CHANGE_DIR_NAME
                | FILE_NOTIFY_CHANGE_SIZE
                | FILE_NOTIFY_CHANGE_LAST_WRITE
        } else {
            FILE_NOTIFY_CHANGE_DIR_NAME
        };
        // SAFETY: a NUL-terminated name.
        let handle = unsafe { FindFirstChangeNotificationW(name.as_ptr(), whole.into(), what) };
        (handle != INVALID_HANDLE_VALUE && !handle.is_null()).then(|| Self {
            folder: folder.to_path_buf(),
            whole,
            handle,
        })
    }
}

impl Drop for Notice {
    fn drop(&mut self) {
        // SAFETY: ours, closed once.
        unsafe { FindCloseChangeNotification(self.handle) };
    }
}

/// Waits for changes in some folders and everything below them. One that does not exist yet is waited for by the
/// nearest folder above it that does, so it is watched as soon as it appears.
pub struct Watcher {
    stop: Arc<Handle>,
    nudge: Arc<Handle>,
    roots: Vec<PathBuf>,
    open: Vec<Notice>,
}

/// Wakes a waiting [`Watcher`] from another thread, for good.
#[derive(Clone)]
pub struct Stopper(Arc<Handle>);

impl Stopper {
    pub fn stop(self) {
        win::set(&self.0);
    }
}

/// Wakes a waiting [`Watcher`] once, for something its folders do not tell.
#[derive(Clone)]
pub struct Nudger(Arc<Handle>);

impl Nudger {
    pub fn nudge(&self) {
        win::set(&self.0);
    }
}

impl Watcher {
    /// A change after this returns is seen by the next wait, even if it comes before it.
    pub fn new(roots: Vec<PathBuf>) -> io::Result<Self> {
        let mut watcher = Self {
            stop: Arc::new(win::event()?),
            nudge: Arc::new(win::event()?),
            roots,
            open: Vec::new(),
        };
        watcher.rearm();
        Ok(watcher)
    }

    pub fn stopper(&self) -> Stopper {
        Stopper(self.stop.clone())
    }

    pub fn nudger(&self) -> Nudger {
        Nudger(self.nudge.clone())
    }

    /// Which folders to watch now, each once.
    fn wanted(&self) -> Vec<(PathBuf, bool)> {
        let mut wanted: Vec<(PathBuf, bool)> = Vec::new();
        for root in &self.roots {
            let whole = root.is_dir();
            let folder = if whole {
                Some(root.as_path())
            } else {
                root.ancestors().skip(1).find(|p| p.is_dir())
            };
            let Some(folder) = folder else { continue };
            if !wanted.iter().any(|(p, w)| p == folder && *w == whole) {
                wanted.push((folder.to_path_buf(), whole));
            }
        }
        wanted.truncate(MAX_FOLDERS);
        wanted
    }

    /// Watches what is wanted and nothing else. Looks again after it: a folder that appeared before the one
    /// above it was watched gave no event.
    fn rearm(&mut self) {
        for _ in 0..8 {
            let wanted = self.wanted();
            self.open
                .retain(|n| wanted.iter().any(|(p, w)| *p == n.folder && *w == n.whole));
            let missing: Vec<_> = wanted
                .into_iter()
                .filter(|(p, w)| !self.open.iter().any(|n| n.folder == *p && n.whole == *w))
                .collect();
            if missing.is_empty() {
                return;
            }
            self.open
                .extend(missing.iter().filter_map(|(p, w)| Notice::new(p, *w)));
        }
    }

    /// Waits for a change or a nudge; false once stopped.
    pub fn wait(&mut self) -> bool {
        self.wait_for(None) != Wait::Stopped
    }

    /// Waits for a change, at most `limit` (`None`: until something happens).
    pub fn wait_for(&mut self, limit: Option<Duration>) -> Wait {
        let handles: Vec<HANDLE> = [self.stop.0, self.nudge.0]
            .into_iter()
            .chain(self.open.iter().map(|n| n.handle))
            .collect();
        match win::wait_any(&handles, limit) {
            Ok(Some(0)) | Err(_) => Wait::Stopped,
            Ok(Some(1)) => {
                win::reset(&self.nudge);
                Wait::Nudged
            }
            Ok(Some(i)) => {
                // Watched anew rather than again: a folder deleted and created with the same name is
                // another one. What changes in between, the caller reads after this returns.
                self.open.remove(i - 2);
                self.rearm();
                Wait::Changed
            }
            Ok(None) => Wait::Timeout,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    const SOON: Option<Duration> = Some(Duration::from_secs(5));
    const QUIET: Option<Duration> = Some(Duration::from_millis(150));

    /// One write is several events: waits until there are no more.
    fn settle(w: &mut Watcher) {
        while w.wait_for(QUIET) == Wait::Changed {}
    }

    #[test]
    fn sees_files_below_its_folder_and_nothing_at_rest() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("maps");
        fs::create_dir_all(root.join("profile")).unwrap();
        let mut w = Watcher::new(vec![root.clone()]).unwrap();
        assert_eq!(w.wait_for(QUIET), Wait::Timeout);
        // Between the watcher and the wait: still seen.
        fs::write(root.join("profile").join("a.tmp"), b"1").unwrap();
        assert_eq!(w.wait_for(SOON), Wait::Changed);
        settle(&mut w);
        fs::rename(root.join("profile").join("a.tmp"), root.join("a.json")).unwrap();
        assert_eq!(w.wait_for(SOON), Wait::Changed);
        settle(&mut w);
        fs::write(tmp.path().join("beside"), b"1").unwrap();
        assert_eq!(w.wait_for(QUIET), Wait::Timeout);
    }

    #[test]
    fn waits_for_a_folder_that_is_not_there_and_for_one_that_comes_back() {
        let tmp = tempfile::tempdir().unwrap();
        let root = tmp.path().join("agent").join("runtime");
        let mut w = Watcher::new(vec![root.clone()]).unwrap();
        for _ in 0..2 {
            fs::create_dir(tmp.path().join("agent")).unwrap();
            assert_eq!(w.wait_for(SOON), Wait::Changed);
            fs::create_dir(&root).unwrap();
            assert_eq!(w.wait_for(SOON), Wait::Changed);
            settle(&mut w);
            fs::write(root.join("surface"), b"1").unwrap();
            assert_eq!(w.wait_for(SOON), Wait::Changed);
            settle(&mut w);
            // The watcher does not keep the folders from being deleted.
            fs::remove_dir_all(tmp.path().join("agent")).unwrap();
            assert_eq!(w.wait_for(SOON), Wait::Changed);
            settle(&mut w);
        }
    }

    #[test]
    fn a_nudge_wakes_it_once() {
        let tmp = tempfile::tempdir().unwrap();
        let mut w = Watcher::new(vec![tmp.path().to_path_buf()]).unwrap();
        let nudger = w.nudger();
        nudger.nudge();
        assert_eq!(w.wait_for(SOON), Wait::Nudged);
        assert_eq!(w.wait_for(QUIET), Wait::Timeout);
        fs::write(tmp.path().join("a"), b"1").unwrap();
        assert_eq!(w.wait_for(SOON), Wait::Changed);
        settle(&mut w);
        nudger.nudge();
        assert!(w.wait());
    }

    #[test]
    fn a_stop_wakes_it_for_good() {
        let tmp = tempfile::tempdir().unwrap();
        let mut w = Watcher::new(vec![tmp.path().to_path_buf()]).unwrap();
        let stopper = w.stopper();
        let waiting = std::thread::spawn(move || {
            let stopped = !w.wait();
            (stopped, w.wait())
        });
        std::thread::sleep(Duration::from_millis(50));
        stopper.stop();
        assert_eq!(waiting.join().unwrap(), (true, false));
    }
}
