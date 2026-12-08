//! Calls to language models for the suite, without balance or billing:
//!
//! - [`money`]: the decimal of nu9ve-usage-v1 §3, a 128-bit integer with its scale, rounded once.
//! - [`usage`]: the usage entry (§1, §2), the local folder and its writer (§4), and the sums (§5).
//! - [`openrouter`]: the OpenRouter client, its request rules and its normalized errors.
//! - [`http`]: the small HTTP/1.1 client under it, over rustls with the system's trust roots.

pub mod http;
pub mod money;
pub mod openrouter;
pub mod usage;

pub use money::{Decimal, MoneyError, Round};
