//! Engine registry (nu9ve-registry-v1) and a local client for engines that serve
//! nu9ve-engine-v1 frames on a socket or, on Windows, a named pipe; `pipe` also serves them.
//!
//! An engine announces itself with [`Registration::register`]; a client lists the
//! folder with [`scan`] and talks to a live engine with [`request`]. [`child`] launches an
//! engine as a child that speaks lines, and routes to a live engine first when it can.

pub mod child;
mod client;
pub mod installed;
#[cfg(windows)]
pub mod pipe;
mod process;
mod registry;
mod time;
#[cfg(windows)]
pub mod watch;
#[cfg(windows)]
mod win;

pub use client::{
    BUSY_RETRY_DELAYS, DEFAULT_TIMEOUT, MAX_FRAME_BYTES, call, request, request_retrying_busy,
};
pub use process::{ProcessInfo, current_uid, process, runs_as_current_user};
pub use registry::{
    CONTRACT, ENV_DIR, EngineRef, Entry, MAX_RECORD_BYTES, Record, Registration, State, Transport,
    default_dir, is_live, parse, read_entry, scan, valid_file_name, valid_profile_id,
};
