//! Money as nu9ve-usage-v1 §3 writes it: a decimal string, held here as a 128-bit integer scaled by a power of
//! ten. Every operation is exact and rounds once, at the end (half away from zero, or ceiling); the products and
//! quotients go through 256 bits, so a wide intermediate never rounds twice.

use std::cmp::Ordering;
use std::fmt;

/// At most this many decimals (§3.1).
pub const MAX_SCALE: u8 = 18;
/// Provider cost and per-token prices.
pub const COST_SCALE: u8 = 12;
/// Balance, charge and cost in the balance currency; usage quantities.
pub const BALANCE_SCALE: u8 = 6;
/// Exchange rates.
pub const RATE_SCALE: u8 = 8;

/// Every value and every result is below 10^18 in absolute value.
const INTEGER_DIGITS: usize = 18;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Round {
    /// Half away from zero: 2.5 → 3, -0.0000005 → -0.000001 at 6.
    HalfAway,
    /// Toward +infinity: what a charge uses, so it never falls below the cost.
    Ceiling,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MoneyError {
    BadDecimal,
    OutOfRange,
    DivisionByZero,
    BadScale,
}

impl MoneyError {
    /// The code of §3.
    pub fn code(self) -> &'static str {
        match self {
            Self::BadDecimal => "bad_decimal",
            Self::OutOfRange => "out_of_range",
            Self::DivisionByZero => "division_by_zero",
            Self::BadScale => "bad_scale",
        }
    }
}

impl fmt::Display for MoneyError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.code())
    }
}

impl std::error::Error for MoneyError {}

pub type Result<T> = std::result::Result<T, MoneyError>;

/// A decimal value with its scale: `raw / 10^scale`. Two values are equal when their value is, whatever their
/// scale; `Display` writes exactly `scale` decimals.
#[derive(Clone, Copy, Debug)]
pub struct Decimal {
    raw: i128,
    scale: u8,
}

fn pow10(n: u32) -> u128 {
    10u128.pow(n)
}

/// `|raw| < 10^(18 + scale)`.
fn in_range(magnitude: u128, scale: u8) -> bool {
    magnitude < pow10(INTEGER_DIGITS as u32 + u32::from(scale))
}

/// The full 256-bit product of two u128, as (high, low).
fn mul_wide(a: u128, b: u128) -> (u128, u128) {
    const M: u128 = u64::MAX as u128;
    let (a1, a0) = (a >> 64, a & M);
    let (b1, b0) = (b >> 64, b & M);
    let p00 = a0 * b0;
    let p01 = a0 * b1;
    let p10 = a1 * b0;
    let p11 = a1 * b1;
    let mid = (p00 >> 64) + (p01 & M) + (p10 & M);
    let lo = (p00 & M) | (mid << 64);
    let hi = p11 + (p01 >> 64) + (p10 >> 64) + (mid >> 64);
    (hi, lo)
}

/// `(x * y) / z` with its remainder, or `None` when the quotient does not fit in 128 bits.
fn mul_div(x: u128, y: u128, z: u128) -> Option<(u128, u128)> {
    let (hi, lo) = mul_wide(x, y);
    if hi >= z {
        return None;
    }
    let (mut q, mut rem) = (0u128, hi);
    for i in (0..128).rev() {
        let carry = rem >> 127;
        rem = (rem << 1) | ((lo >> i) & 1);
        q <<= 1;
        if carry == 1 || rem >= z {
            rem = rem.wrapping_sub(z);
            q |= 1;
        }
    }
    Some((q, rem))
}

/// The magnitude of `q + r/d`, rounded, for a value of the given sign.
fn rounded(negative: bool, q: u128, r: u128, d: u128, round: Round) -> Option<u128> {
    let up = match round {
        Round::HalfAway => r >= d - r,
        Round::Ceiling => !negative && r > 0,
    };
    if up { q.checked_add(1) } else { Some(q) }
}

impl Decimal {
    pub const ZERO: Decimal = Decimal { raw: 0, scale: 0 };

    fn make(negative: bool, magnitude: u128, scale: u8) -> Result<Self> {
        if !in_range(magnitude, scale) {
            return Err(MoneyError::OutOfRange);
        }
        let raw = i128::try_from(magnitude).map_err(|_| MoneyError::OutOfRange)?;
        Ok(Self {
            raw: if negative { -raw } else { raw },
            scale,
        })
    }

    /// `x * y / z` (all magnitudes) at `scale`, rounded once.
    fn scaled(negative: bool, x: u128, y: u128, z: u128, scale: u8, round: Round) -> Result<Self> {
        let (q, r) = mul_div(x, y, z).ok_or(MoneyError::OutOfRange)?;
        let m = rounded(negative, q, r, z, round).ok_or(MoneyError::OutOfRange)?;
        Self::make(negative && m != 0, m, scale)
    }

    /// An integer number of units at scale 0.
    pub fn from_int(n: i64) -> Self {
        Self {
            raw: i128::from(n),
            scale: 0,
        }
    }

    /// §3.1: the text, exact. `bad_decimal` for anything the grammar does not allow, `out_of_range` from 10^18.
    pub fn parse(text: &str) -> Result<Self> {
        let (negative, digits) = match text.strip_prefix('-') {
            Some(rest) => (true, rest),
            None => (false, text),
        };
        let (whole, fraction) = match digits.split_once('.') {
            Some((w, f)) => (w, Some(f)),
            None => (digits, None),
        };
        let numeric = |s: &str| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit());
        if !numeric(whole) || (whole.len() > 1 && whole.starts_with('0')) {
            return Err(MoneyError::BadDecimal);
        }
        let fraction = fraction.unwrap_or("");
        if digits.contains('.') && !numeric(fraction) {
            return Err(MoneyError::BadDecimal);
        }
        if fraction.len() > usize::from(MAX_SCALE) {
            return Err(MoneyError::BadDecimal);
        }
        let zero = whole == "0" && fraction.bytes().all(|b| b == b'0');
        if negative && zero {
            return Err(MoneyError::BadDecimal);
        }
        if whole.len() > INTEGER_DIGITS {
            return Err(MoneyError::OutOfRange);
        }
        let mut magnitude: u128 = 0;
        for b in whole.bytes().chain(fraction.bytes()) {
            magnitude = magnitude * 10 + u128::from(b - b'0');
        }
        Self::make(negative, magnitude, fraction.len() as u8)
    }

    /// The decimals this value is written with.
    pub fn scale(&self) -> u8 {
        self.scale
    }

    pub fn is_zero(&self) -> bool {
        self.raw == 0
    }

    pub fn is_negative(&self) -> bool {
        self.raw < 0
    }

    /// This value at `scale` decimals, rounded once.
    pub fn rescale(&self, scale: u8, round: Round) -> Result<Self> {
        if scale > MAX_SCALE {
            return Err(MoneyError::BadScale);
        }
        let magnitude = self.raw.unsigned_abs();
        if scale >= self.scale {
            let m = magnitude
                .checked_mul(pow10(u32::from(scale - self.scale)))
                .ok_or(MoneyError::OutOfRange)?;
            return Self::make(self.is_negative(), m, scale);
        }
        Self::scaled(
            self.is_negative(),
            magnitude,
            1,
            pow10(u32::from(self.scale - scale)),
            scale,
            round,
        )
    }

    /// Both at the larger scale, exact (each fits: below 10^36).
    fn aligned(a: &Self, b: &Self) -> (i128, i128, u8) {
        let scale = a.scale.max(b.scale);
        let up = |d: &Self| d.raw * pow10(u32::from(scale - d.scale)) as i128;
        (up(a), up(b), scale)
    }

    fn from_exact(raw: i128, from: u8, scale: u8, round: Round) -> Result<Self> {
        if scale > MAX_SCALE {
            return Err(MoneyError::BadScale);
        }
        let negative = raw < 0;
        let magnitude = raw.unsigned_abs();
        if scale >= from {
            let m = magnitude
                .checked_mul(pow10(u32::from(scale - from)))
                .ok_or(MoneyError::OutOfRange)?;
            return Self::make(negative, m, scale);
        }
        Self::scaled(
            negative,
            magnitude,
            1,
            pow10(u32::from(from - scale)),
            scale,
            round,
        )
    }

    pub fn add(&self, other: &Self, scale: u8, round: Round) -> Result<Self> {
        let (a, b, s) = Self::aligned(self, other);
        Self::from_exact(a + b, s, scale, round)
    }

    pub fn sub(&self, other: &Self, scale: u8, round: Round) -> Result<Self> {
        let (a, b, s) = Self::aligned(self, other);
        Self::from_exact(a - b, s, scale, round)
    }

    pub fn mul(&self, other: &Self, scale: u8, round: Round) -> Result<Self> {
        if scale > MAX_SCALE {
            return Err(MoneyError::BadScale);
        }
        let negative = self.is_negative() != other.is_negative();
        let (a, b) = (self.raw.unsigned_abs(), other.raw.unsigned_abs());
        let exact_scale = self.scale + other.scale;
        if scale >= exact_scale {
            // The result is at least the product: if the product does not fit, neither does the result.
            let m = a
                .checked_mul(b)
                .and_then(|p| p.checked_mul(pow10(u32::from(scale - exact_scale))))
                .ok_or(MoneyError::OutOfRange)?;
            return Self::make(negative && m != 0, m, scale);
        }
        Self::scaled(
            negative,
            a,
            b,
            pow10(u32::from(exact_scale - scale)),
            scale,
            round,
        )
    }

    pub fn div(&self, other: &Self, scale: u8, round: Round) -> Result<Self> {
        if scale > MAX_SCALE {
            return Err(MoneyError::BadScale);
        }
        if other.is_zero() {
            return Err(MoneyError::DivisionByZero);
        }
        let negative = self.is_negative() != other.is_negative();
        let (a, b) = (self.raw.unsigned_abs(), other.raw.unsigned_abs());
        // a/10^sa ÷ b/10^sb × 10^scale = a × 10^(scale + sb − sa) / b.
        let e = i32::from(scale) + i32::from(other.scale) - i32::from(self.scale);
        if e >= 0 {
            return Self::scaled(negative, a, pow10(e as u32), b, scale, round);
        }
        match b.checked_mul(pow10((-e) as u32)) {
            Some(d) => Self::scaled(negative, a, 1, d, scale, round),
            // The divisor is past 2^128 and a is below 10^36: the quotient is 0 and less than half.
            None => {
                let m = u128::from(round == Round::Ceiling && !negative && a != 0);
                Self::make(negative && m != 0, m, scale)
            }
        }
    }

    /// §3.4: a cost the provider sends as a JSON number, by its shortest decimal form, at `scale` decimals with
    /// half away from zero. Negative, NaN or infinite is `bad_decimal`.
    pub fn from_provider_number(x: f64, scale: u8) -> Result<Self> {
        if !x.is_finite() || x < 0.0 {
            return Err(MoneyError::BadDecimal);
        }
        if x == 0.0 {
            return Self::ZERO.rescale(scale, Round::HalfAway);
        }
        // Rust writes the shortest form that reads back as the same double, never with an exponent.
        let text = format!("{x}");
        let (whole, fraction) = text.split_once('.').unwrap_or((text.as_str(), ""));
        if whole.trim_start_matches('0').len() > INTEGER_DIGITS {
            return Err(MoneyError::OutOfRange);
        }
        // Kept to 18 decimals; what is past them only matters at 18 decimals (its first digit) or on a tie.
        let kept = &fraction[..fraction.len().min(usize::from(MAX_SCALE))];
        let rest = &fraction[kept.len()..];
        let exact = Self::parse(&if kept.is_empty() {
            whole.to_owned()
        } else {
            format!("{whole}.{kept}")
        })?;
        if rest.is_empty() || scale > MAX_SCALE {
            return exact.rescale(scale, Round::HalfAway);
        }
        if scale == MAX_SCALE {
            let up = u128::from(rest.as_bytes()[0] >= b'5');
            return Self::make(false, exact.raw.unsigned_abs() + up, MAX_SCALE);
        }
        // The value is a little above `exact`. They round alike, except when `exact` is exactly a tie at
        // `scale`: then the value is past it, and goes up.
        let unit = pow10(u32::from(MAX_SCALE - scale));
        let tie = exact.raw.unsigned_abs() % unit == unit / 2;
        let past = rest.bytes().any(|b| b != b'0');
        exact.rescale(
            scale,
            if tie && past {
                Round::Ceiling
            } else {
                Round::HalfAway
            },
        )
    }
}

impl PartialEq for Decimal {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other) == Ordering::Equal
    }
}

impl Eq for Decimal {}

impl PartialOrd for Decimal {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for Decimal {
    fn cmp(&self, other: &Self) -> Ordering {
        let (a, b, _) = Self::aligned(self, other);
        a.cmp(&b)
    }
}

impl fmt::Display for Decimal {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let digits = format!(
            "{:0width$}",
            self.raw.unsigned_abs(),
            width = usize::from(self.scale) + 1
        );
        if self.raw < 0 {
            f.write_str("-")?;
        }
        if self.scale == 0 {
            return f.write_str(&digits);
        }
        let cut = digits.len() - usize::from(self.scale);
        write!(f, "{}.{}", &digits[..cut], &digits[cut..])
    }
}

impl std::str::FromStr for Decimal {
    type Err = MoneyError;

    fn from_str(s: &str) -> Result<Self> {
        Self::parse(s)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wide_products_divide_exactly() {
        let (q, r) = mul_div(u128::MAX, u128::MAX, u128::MAX).unwrap();
        assert_eq!((q, r), (u128::MAX, 0));
        assert!(mul_div(u128::MAX, 2, 1).is_none());
        let (q, r) = mul_div(10u128.pow(36), 10u128.pow(30), 10u128.pow(38)).unwrap();
        assert_eq!((q, r), (10u128.pow(28), 0));
    }

    #[test]
    fn the_provider_number_with_more_than_eighteen_decimals() {
        // 5e-19 is below half a unit at 18 decimals, but at 12 it is nothing.
        let d = Decimal::from_provider_number(5e-19, 12).unwrap();
        assert_eq!(d.to_string(), "0.000000000000");
        // 0.0000000000005000001: a tie at 12 decimals pushed up by digits past the 18th.
        let d = Decimal::from_provider_number(0.000_000_000_000_500_000_000_1, 12).unwrap();
        assert_eq!(d.to_string(), "0.000000000001");
    }
}
