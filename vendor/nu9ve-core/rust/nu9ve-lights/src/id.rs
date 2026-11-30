//! §1: `<protocol>:<native>` for a fixture, `<protocol>:<kind>:<native>` for the rest. Mixed groups are the
//! suite's own: `suite:group:<native>`. The native part is the device's own id, never an address.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Fixture,
    Room,
    Zone,
    Group,
    Scene,
    Bridge,
}

impl Kind {
    pub fn as_str(self) -> &'static str {
        match self {
            Kind::Fixture => "fixture",
            Kind::Room => "room",
            Kind::Zone => "zone",
            Kind::Group => "group",
            Kind::Scene => "scene",
            Kind::Bridge => "bridge",
        }
    }

    /// What a look may aim at (§5).
    pub fn is_target(self) -> bool {
        matches!(self, Kind::Fixture | Kind::Room | Kind::Zone | Kind::Group)
    }
}

fn protocol_ok(p: &str) -> bool {
    let b = p.as_bytes();
    (2..=16).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit())
}

fn native_ok(n: &str) -> bool {
    let b = n.as_bytes();
    (1..=64).contains(&b.len())
        && b.iter()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, b'.' | b'_' | b'-'))
        && !looks_like_ipv4(n)
}

fn looks_like_ipv4(n: &str) -> bool {
    let parts: Vec<&str> = n.split('.').collect();
    parts.len() == 4
        && parts
            .iter()
            .all(|p| (1..=3).contains(&p.len()) && p.bytes().all(|c| c.is_ascii_digit()))
}

/// The kind of an id, or `None` when it is not one.
pub fn kind(text: &str) -> Option<Kind> {
    let mut parts = text.splitn(3, ':');
    let protocol = parts.next()?;
    let second = parts.next()?;
    let third = parts.next();
    if !protocol_ok(protocol) {
        return None;
    }
    let (kind, native) = match third {
        None => (Kind::Fixture, second),
        Some(native) => {
            let kind = match second {
                "room" => Kind::Room,
                "zone" => Kind::Zone,
                "group" => Kind::Group,
                "scene" => Kind::Scene,
                "bridge" => Kind::Bridge,
                _ => return None,
            };
            (kind, native)
        }
    };
    if !native_ok(native) {
        return None;
    }
    // Mixed groups are the suite's; the suite has nothing else.
    if (kind == Kind::Group) != (protocol == "suite") {
        return None;
    }
    Some(kind)
}

/// The protocol of an id (`hue`, `kasa`, `suite`…).
pub fn protocol(text: &str) -> &str {
    text.split(':').next().unwrap_or_default()
}

/// §5: the id of a look or a transition, `^[a-z0-9][a-z0-9-]{0,47}$`.
pub fn name_ok(text: &str) -> bool {
    let b = text.as_bytes();
    (1..=48).contains(&b.len())
        && (b[0].is_ascii_lowercase() || b[0].is_ascii_digit())
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

/// An app's name, as in the engine registry: `^[a-z][a-z0-9-]{0,31}$`.
pub fn app_ok(text: &str) -> bool {
    let b = text.as_bytes();
    (1..=32).contains(&b.len())
        && b[0].is_ascii_lowercase()
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}

/// A profile id (nu9ve-profile-v1): `^[a-z0-9][a-z0-9-]{0,31}$`.
pub fn profile_ok(text: &str) -> bool {
    let b = text.as_bytes();
    (1..=32).contains(&b.len())
        && (b[0].is_ascii_lowercase() || b[0].is_ascii_digit())
        && b.iter()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || *c == b'-')
}
