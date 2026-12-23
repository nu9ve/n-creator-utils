//! Every decimal this crate writes reads back as the same double (nu9ve-json-v1 §8), over doubles from a fixed
//! generator: write with `canonical`, read with `serde_json::from_slice`, compare the bits. Without serde_json's
//! `float_roundtrip`, about one in ten changes.

use serde_json::Value;

/// SplitMix64 with a fixed seed: the same doubles on every machine.
struct Generator(u64);

impl Generator {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    /// Uniform in [0, 1), 53 bits.
    fn unit(&mut self) -> f64 {
        (self.next() >> 11) as f64 / (1u64 << 53) as f64
    }
}

fn read_back(x: f64) -> (String, f64) {
    let bytes = nu9ve_json::canonical(&Value::from(x));
    let value: Value = serde_json::from_slice(&bytes).unwrap();
    (String::from_utf8(bytes).unwrap(), value.as_f64().unwrap())
}

#[test]
fn canonical_decimals_read_back() {
    let mut g = Generator(9);
    let mut check = |range: &str, make: fn(&mut Generator) -> f64| {
        for _ in 0..20_000 {
            let x = make(&mut g);
            let (text, back) = read_back(x);
            assert_eq!(x.to_bits(), back.to_bits(), "{range}: {text} as {back}");
        }
    };
    check("[0, 1)", |g| g.unit());
    check("[-50, 50)", |g| g.unit() * 100.0 - 50.0);
    check("Unix seconds", |g| 1.7e9 + g.unit() * 1e8);
    check("dBFS", |g| 20.0 * (0.01 + g.unit()).log10());
    check("widened f32", |g| f64::from(g.unit() as f32));
    check("any finite double", |g| {
        loop {
            let x = f64::from_bits(g.next());
            if x.is_finite() {
                return x;
            }
        }
    });
}

#[test]
fn a_decimal_that_used_to_change_reads_back() {
    let (text, back) = read_back(10.478027277614267);
    assert_eq!(text, "10.478027277614267");
    assert_eq!(back.to_bits(), 10.478027277614267_f64.to_bits());
}
