//! WAV: PCM of 8 to 32 bits and floating point of 32 and 64, any rate and number of channels.

use super::{RATE, Source, bad};
use crate::Result;
use std::io::{Read, Seek, SeekFrom};

const BLOCK_FRAMES: usize = 8192;

/// 44 bytes: 16 bits, mono, [`RATE`].
pub fn header(data: u32) -> [u8; 44] {
    let mut h = [0; 44];
    h[..4].copy_from_slice(b"RIFF");
    h[4..8].copy_from_slice(&data.saturating_add(36).to_le_bytes());
    h[8..16].copy_from_slice(b"WAVEfmt ");
    h[16..20].copy_from_slice(&16_u32.to_le_bytes());
    h[20..22].copy_from_slice(&1_u16.to_le_bytes());
    h[22..24].copy_from_slice(&1_u16.to_le_bytes());
    h[24..28].copy_from_slice(&RATE.to_le_bytes());
    h[28..32].copy_from_slice(&(RATE * 2).to_le_bytes());
    h[32..34].copy_from_slice(&2_u16.to_le_bytes());
    h[34..36].copy_from_slice(&16_u16.to_le_bytes());
    h[36..40].copy_from_slice(b"data");
    h[40..].copy_from_slice(&data.to_le_bytes());
    h
}

pub struct Reader<R> {
    from: R,
    rate: u32,
    channels: usize,
    bits: u16,
    float: bool,
    /// Bytes of samples not read yet.
    left: u64,
}

impl<R: Read + Seek> Reader<R> {
    /// At the start of a file that begins as a WAV.
    pub fn new(mut from: R) -> Result<Self> {
        from.seek(SeekFrom::Start(12)).map_err(bad)?;
        let mut format: Option<(u16, usize, u32, u16)> = None;
        loop {
            let mut head = [0; 8];
            from.read_exact(&mut head)
                .map_err(|_| bad("a WAV with no samples"))?;
            let size = u32::from_le_bytes([head[4], head[5], head[6], head[7]]);
            if &head[..4] == b"data" {
                let (tag, channels, rate, bits) =
                    format.ok_or_else(|| bad("a WAV with no format"))?;
                let known = matches!((tag, bits), (1, 8 | 16 | 24 | 32) | (3, 32 | 64));
                if !known || channels == 0 || rate == 0 {
                    return Err(bad(format!(
                        "a WAV of format {tag}, {bits} bits, {rate} Hz"
                    )));
                }
                // One that was never closed says 0 or the most there can be: it goes to the end of the file.
                let left = if size == 0 || size == u32::MAX {
                    u64::MAX
                } else {
                    size.into()
                };
                return Ok(Self {
                    from,
                    rate,
                    channels,
                    bits,
                    float: tag == 3,
                    left,
                });
            }
            let mut skip = i64::from(size) + i64::from(size & 1);
            if &head[..4] == b"fmt " && size >= 16 {
                let mut f = [0; 40];
                let read = (size as usize).min(40);
                from.read_exact(&mut f[..read]).map_err(bad)?;
                skip -= read as i64;
                let u16_at = |i: usize| u16::from_le_bytes([f[i], f[i + 1]]);
                // WAVE_FORMAT_EXTENSIBLE says the real one at the start of its GUID.
                let tag = if u16_at(0) == 0xFFFE && read == 40 {
                    u16_at(24)
                } else {
                    u16_at(0)
                };
                let rate = u32::from_le_bytes([f[4], f[5], f[6], f[7]]);
                format = Some((tag, u16_at(2).into(), rate, u16_at(14)));
            }
            from.seek(SeekFrom::Current(skip)).map_err(bad)?;
        }
    }

    fn sample(&self, b: &[u8]) -> f32 {
        match (self.float, self.bits) {
            (true, 64) => f64::from_le_bytes(b.try_into().unwrap_or_default()) as f32,
            (true, _) => f32::from_le_bytes(b.try_into().unwrap_or_default()),
            (_, 8) => (f32::from(b[0]) - 128.0) / 128.0,
            (_, 16) => f32::from(i16::from_le_bytes([b[0], b[1]])) / 32768.0,
            (_, 24) => (i32::from_le_bytes([0, b[0], b[1], b[2]]) >> 8) as f32 / 8_388_608.0,
            _ => i32::from_le_bytes(b.try_into().unwrap_or_default()) as f32 / 2_147_483_648.0,
        }
    }
}

impl<R: Read + Seek> Source for Reader<R> {
    fn rate(&self) -> u32 {
        self.rate
    }

    fn read(&mut self, into: &mut Vec<f32>) -> Result<bool> {
        let width = usize::from(self.bits / 8);
        let frame = width * self.channels;
        let want = ((BLOCK_FRAMES * frame) as u64).min(self.left);
        let mut bytes = Vec::with_capacity(want as usize);
        (&mut self.from)
            .take(want)
            .read_to_end(&mut bytes)
            .map_err(bad)?;
        self.left -= bytes.len() as u64;
        for f in bytes.chunks_exact(frame) {
            let sum: f32 = f.chunks_exact(width).map(|s| self.sample(s)).sum();
            let mean = sum / self.channels as f32;
            into.push(if mean.is_finite() { mean } else { 0.0 });
        }
        Ok(bytes.len() as u64 == want && self.left > 0)
    }
}
