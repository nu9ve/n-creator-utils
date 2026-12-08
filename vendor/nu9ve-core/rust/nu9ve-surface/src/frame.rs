//! Frames of §2: 4 bytes of length, big-endian, then that many bytes of UTF-8 JSON, at most
//! [`MAX_FRAME`](crate::MAX_FRAME).

use crate::MAX_FRAME;
use serde_json::Value;

/// The bytes of one frame, or `None` if the message is larger than a frame may be.
pub fn encode(message: &Value) -> Option<Vec<u8>> {
    let payload = serde_json::to_vec(message).ok()?;
    if payload.len() > MAX_FRAME {
        return None;
    }
    let mut out = Vec::with_capacity(4 + payload.len());
    out.extend_from_slice(&(payload.len() as u32).to_be_bytes());
    out.extend_from_slice(&payload);
    Some(out)
}

/// A frame the other side should never have sent: the connection is closed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FrameError {
    /// A length of zero or above [`MAX_FRAME`](crate::MAX_FRAME).
    Size(usize),
}

/// Reads frames from bytes as they arrive, in pieces of any size.
#[derive(Debug, Default)]
pub struct Decoder {
    buffer: Vec<u8>,
}

impl Decoder {
    pub fn push(&mut self, bytes: &[u8]) {
        self.buffer.extend_from_slice(bytes);
    }

    /// The next whole frame, `Ok(None)` while one is incomplete. A frame that is not a JSON object is
    /// skipped, as the Swift client does: the connection goes on.
    pub fn next_frame(&mut self) -> Result<Option<Value>, FrameError> {
        loop {
            if self.buffer.len() < 4 {
                return Ok(None);
            }
            let size = u32::from_be_bytes([
                self.buffer[0],
                self.buffer[1],
                self.buffer[2],
                self.buffer[3],
            ]) as usize;
            if size == 0 || size > MAX_FRAME {
                return Err(FrameError::Size(size));
            }
            if self.buffer.len() < 4 + size {
                return Ok(None);
            }
            let value = serde_json::from_slice::<Value>(&self.buffer[4..4 + size]).ok();
            self.buffer.drain(..4 + size);
            if let Some(value) = value.filter(Value::is_object) {
                return Ok(Some(value));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn frames_come_back_whole_from_any_split() {
        let a = encode(&json!({"type":"focus","active":true})).unwrap();
        let b = encode(&json!({"type":"bye"})).unwrap();
        let all: Vec<u8> = [a, b].concat();
        for cut in 0..all.len() {
            let mut d = Decoder::default();
            let mut got = Vec::new();
            d.push(&all[..cut]);
            while let Some(v) = d.next_frame().unwrap() {
                got.push(v);
            }
            d.push(&all[cut..]);
            while let Some(v) = d.next_frame().unwrap() {
                got.push(v);
            }
            assert_eq!(got.len(), 2, "cut at {cut}");
            assert_eq!(got[1]["type"], "bye");
        }
    }

    #[test]
    fn a_frame_too_large_is_refused_both_ways() {
        let big = json!({"type":"x","pad":"a".repeat(MAX_FRAME)});
        assert!(encode(&big).is_none());
        let mut d = Decoder::default();
        d.push(&((MAX_FRAME + 1) as u32).to_be_bytes());
        assert_eq!(d.next_frame(), Err(FrameError::Size(MAX_FRAME + 1)));
        let mut d = Decoder::default();
        d.push(&[0, 0, 0, 0]);
        assert_eq!(d.next_frame(), Err(FrameError::Size(0)));
    }

    #[test]
    fn a_frame_that_is_not_an_object_is_skipped() {
        let mut d = Decoder::default();
        let not = b"[1]";
        d.push(&(not.len() as u32).to_be_bytes());
        d.push(not);
        d.push(&encode(&json!({"type":"released"})).unwrap());
        assert_eq!(d.next_frame().unwrap().unwrap()["type"], "released");
        assert_eq!(d.next_frame().unwrap(), None);
    }
}
