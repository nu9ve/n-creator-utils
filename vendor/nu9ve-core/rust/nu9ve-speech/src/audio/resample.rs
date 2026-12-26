//! To 16 kHz with a windowed sinc, in blocks: what is above the band is taken out before, so it does not come back
//! as noise in the voice.

use super::{RATE, bad};
use crate::Result;
use std::f64::consts::PI;

/// Zero crossings on each side, at the lower of the two rates.
const REACH: f64 = 16.0;
/// Of the band of the output that is kept.
const BAND: f64 = 0.94;

pub struct Resampler {
    /// One filter per position between two samples of the input, `taps` each.
    filters: Vec<f32>,
    taps: usize,
    /// Input and output rates without their common divisor.
    step: (u64, u64),
    /// The input from `start` on: what the next outputs need.
    held: Vec<f32>,
    start: i64,
    next: u64,
    seen: u64,
}

fn common(a: u64, b: u64) -> u64 {
    if b == 0 { a } else { common(b, a % b) }
}

impl Resampler {
    pub fn new(rate: u32) -> Result<Self> {
        if !(4_000..=768_000).contains(&rate) {
            return Err(bad(format!("{rate} Hz")));
        }
        let (from, to) = (u64::from(rate), u64::from(RATE));
        let divisor = common(from, to);
        let step = (from / divisor, to / divisor);
        // In samples of the input, how wide a crossing is.
        let wide = (from as f64 / to as f64).max(1.0) / BAND;
        let half = (REACH * wide).ceil() as usize;
        let taps = half * 2;
        let mut filters = Vec::with_capacity(taps * step.1 as usize);
        for phase in 0..step.1 {
            let offset = phase as f64 / step.1 as f64;
            let row: Vec<f64> = (0..taps)
                .map(|i| {
                    let x = (i as f64 - (half as f64 - 1.0) - offset) / wide;
                    let window = (0.5 + 0.5 * (PI * x / REACH).cos()) * f64::from(x.abs() < REACH);
                    let sinc = if x == 0.0 {
                        1.0
                    } else {
                        (PI * x).sin() / (PI * x)
                    };
                    sinc * window
                })
                .collect();
            // Every position lets a constant through as it is.
            let sum: f64 = row.iter().sum();
            filters.extend(row.iter().map(|v| (v / sum) as f32));
        }
        Ok(Self {
            filters,
            taps,
            step,
            held: Vec::new(),
            start: 0,
            next: 0,
            seen: 0,
        })
    }

    /// Adds samples and appends what they give; `last` when there are no more.
    pub fn push(&mut self, samples: &[f32], last: bool, out: &mut Vec<f32>) {
        self.held.extend_from_slice(samples);
        self.seen += samples.len() as u64;
        let before = self.taps as i64 / 2 - 1;
        loop {
            // The output `next` falls between two samples of the input: `at` and a fraction.
            let place = self.next * self.step.0;
            let (at, phase) = (place / self.step.1, (place % self.step.1) as usize);
            let first = at as i64 - before;
            if at >= self.seen || (!last && first + self.taps as i64 > self.seen as i64) {
                let used = (first - self.start).clamp(0, self.held.len() as i64);
                self.held.drain(..used as usize);
                self.start += used;
                return;
            }
            let filter = &self.filters[phase * self.taps..][..self.taps];
            let sum: f32 = filter
                .iter()
                .zip(first - self.start..)
                .filter_map(|(f, i)| Some(f * self.held.get(usize::try_from(i).ok()?)?))
                .sum();
            out.push(sum);
            self.next += 1;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(rate: u32, hz: f64, block: usize) -> Vec<f32> {
        let tone: Vec<f32> = (0..rate)
            .map(|i| (2.0 * PI * hz * f64::from(i) / f64::from(rate)).sin() as f32)
            .collect();
        let mut r = Resampler::new(rate).unwrap();
        let mut out = Vec::new();
        for part in tone.chunks(block) {
            r.push(part, false, &mut out);
        }
        r.push(&[], true, &mut out);
        out
    }

    #[test]
    fn a_voice_passes_and_what_is_above_it_does_not() {
        for rate in [8_000, 16_000, 22_050, 44_100, 48_000, 96_000] {
            let out = run(rate, 1_000.0, 4_096);
            assert_eq!(out.len(), 16_000, "{rate}");
            for (i, sample) in out.iter().enumerate().take(15_000).skip(1_000) {
                let want = (2.0 * PI * 1_000.0 * i as f64 / 16_000.0).sin();
                assert!(
                    (f64::from(*sample) - want).abs() < 0.002,
                    "{rate} at {i}: {sample} {want}"
                );
            }
        }
        let high = run(48_000, 11_000.0, 4_096);
        let loudest = high[1_000..15_000]
            .iter()
            .fold(0.0_f32, |m, s| m.max(s.abs()));
        assert!(loudest < 0.001, "{loudest}");
    }

    #[test]
    fn blocks_do_not_change_it() {
        assert_eq!(run(44_100, 440.0, 44_100), run(44_100, 440.0, 37));
        assert!(Resampler::new(100).is_err());
    }
}
