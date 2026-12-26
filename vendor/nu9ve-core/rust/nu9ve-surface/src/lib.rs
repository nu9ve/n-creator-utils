//! The app side of `nu9ve-surface/1` (contracts/nu9ve-surface-v1.md): an app that drives a controller
//! through the agent `nu9ve` instead of opening it itself.
//!
//! - [`Session`] is the protocol without sockets or threads: what `hello` says, which states changed,
//!   which effects go to this agent, and what each message from the agent means ([`Event`]).
//! - [`Client`] is the connection: it checks and connects to `<agent folder>/runtime/surface` (a socket, or
//!   on Windows the file that names the pipe), reads frames on its own thread, waits up to 2 s for an agent
//!   that went away and then tells the app to open the controller itself ([`Mode::Direct`]), and connects
//!   again when the agent comes back.
//! - [`pages`] are pages inside an app (`surface.page.next`, `surface.page.previous`,
//!   `surface.page.<id>`) with capability conditions (`when` and `unless`). The app resolves them: the
//!   agent does not know them yet (contract §11, a proposal).
//! - [`suite_link`] says whether the suite page sends actions to the app (§12.3): then it connects even
//!   without a map, to receive them.
//! - [`frame`] is the framing: 4 bytes big-endian plus JSON, at most 64 KiB.
//!
//! The lifecycle every app follows, with or without the agent, is §7.1 of the contract.

pub mod frame;
pub mod pages;
mod session;
pub mod suite_link;

#[cfg(any(unix, windows))]
mod client;

pub use nu9ve_midi::effect::EffectKind;
pub use nu9ve_midi::{ActionState, Argument, Color, Light, Motion, Rgb};
pub use session::{
    Action, Choice, Device, Effect, Event, Item, Kind, Region, Session, State, argument_key,
};

#[cfg(any(unix, windows))]
pub use client::{Client, Config, Mode, Notice, agent_folder, trusted};

use std::time::Duration;

pub const CONTRACT: &str = "nu9ve-surface/1";
/// §2: the largest frame either side sends.
pub const MAX_FRAME: usize = 64 * 1024;
/// §7: how long the app waits for an agent that went away before opening the controller itself.
pub const GRACE: Duration = Duration::from_secs(2);
/// §7.1: between switching everything off and `bye`, so the agent draws that before it may close the
/// device (practices §7).
pub const LEAVE_DELAY: Duration = Duration::from_millis(350);
/// §4: the feature an app and an agent name when an action's argument may be an object (map §3).
pub const OBJECT_ARGUMENTS: &str = "object_arguments";
