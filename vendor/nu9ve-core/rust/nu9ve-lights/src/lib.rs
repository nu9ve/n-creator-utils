//! The lights of the suite, without any protocol (contracts/nu9ve-lights-v1.md).
//!
//! - [`id`]: the suite's ids of fixtures, groups, scenes and bridges (§1). Never an IP.
//! - [`state`]: a wanted or read state, and what to send so that one becomes the other (§3).
//! - [`library`]: looks, transitions and groups in their files, and the layers suite → app → profile (§5).
//! - [`hold`]: temporary looks that restore what was there, unless the person changed it (§6).
//! - [`queue`]: one queue per bridge and kind, the latest value wins, one command per interval (§7).
//! - [`protocol`]: the trait each protocol crate implements (`nu9ve-hue`, `nu9ve-kasa`…) and what it reports.
//! - [`fake`]: a protocol in memory, with latency and failures, for the tests of the agent and the apps.

pub mod fake;
pub mod hold;
pub mod id;
pub mod library;
pub mod protocol;
pub mod queue;
pub mod state;

pub use protocol::{
    Bridge, BridgeState, Capability, Change, Error, Fixture, Group, Notify, Protocol, Scene,
    Snapshot, Target, Update,
};
pub use state::State;

/// `nu9ve-lights/1`, the contract of the library files and of the agent's answers.
pub const CONTRACT: &str = "nu9ve-lights/1";
