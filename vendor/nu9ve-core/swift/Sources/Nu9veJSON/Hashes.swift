import Foundation

// SHA-256 for digests and SHA-1 for name-based UUIDs (contract §6 and §7), written here so the target needs
// Foundation only. The tests compare both with CryptoKit and with known vectors.

/// SHA-256 of any bytes in lowercase hex, like Python's `hashlib.sha256(data).hexdigest()`. For bytes that are
/// not a canonical value (a schema file, a text already written); that is not a digest of the suite.
public func sha256Hex(_ bytes: some Sequence<UInt8>) -> String { hexString(PlainSHA256.hash(Array(bytes))) }

/// Lowercase hex of bytes.
public func hexString(_ bytes: some Sequence<UInt8>) -> String {
    let digits = Array("0123456789abcdef".utf8)
    var out = [UInt8]()
    for byte in bytes {
        out.append(digits[Int(byte >> 4)])
        out.append(digits[Int(byte & 0xF)])
    }
    return String(decoding: out, as: UTF8.self)
}

extension UUID {
    /// Python's `uuid.NAMESPACE_URL`, the suite's namespace (contract §7).
    public static let namespaceURL = UUID(uuid: (0x6b, 0xa7, 0xb8, 0x11, 0x9d, 0xad, 0x11, 0xd1,
                                                 0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8))
}

/// Python's `str(uuid.uuid5(namespace, name))`: SHA-1 of the namespace and the name in UTF-8, lowercase.
public func uuid5(namespace: UUID, name: String) -> String {
    let ns = namespace.uuid
    var data: [UInt8] = [ns.0, ns.1, ns.2, ns.3, ns.4, ns.5, ns.6, ns.7,
                         ns.8, ns.9, ns.10, ns.11, ns.12, ns.13, ns.14, ns.15]
    data.append(contentsOf: name.utf8)
    var bytes = Array(PlainSHA1.hash(data).prefix(16))
    bytes[6] = (bytes[6] & 0x0F) | 0x50
    bytes[8] = (bytes[8] & 0x3F) | 0x80
    return uuidText(bytes)
}

/// The content id of a value: its UUID 5 in `NAMESPACE_URL` of its digest (contract §7).
public func contentID(_ value: JSONValue) -> String { uuid5(namespace: .namespaceURL, name: value.digest) }

/// A random UUID version 4, RFC 4122 variant, in Python's `str(uuid.uuid4())` form (contract §7).
public func uid() -> String {
    var generator = SystemRandomNumberGenerator()
    var bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
    bytes[6] = (bytes[6] & 0x0F) | 0x40
    bytes[8] = (bytes[8] & 0x3F) | 0x80
    return uuidText(bytes)
}

private func uuidText(_ bytes: [UInt8]) -> String {
    let h = Array(hexString(bytes))
    return [h[0..<8], h[8..<12], h[12..<16], h[16..<20], h[20..<32]].map { String($0) }.joined(separator: "-")
}

/// FIPS 180-4 SHA-256.
enum PlainSHA256 {
    static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    static func hash(_ data: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
        var w = [UInt32](repeating: 0, count: 64)
        for block in padded(data) {
            for i in 0..<16 { w[i] = block[i] }
            for i in 16..<64 {
                let s0 = w[i - 15].rotatedRight(7) ^ w[i - 15].rotatedRight(18) ^ (w[i - 15] >> 3)
                let s1 = w[i - 2].rotatedRight(17) ^ w[i - 2].rotatedRight(19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var (a, b, c, d, e, f, g, hh) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7])
            for i in 0..<64 {
                let s1 = e.rotatedRight(6) ^ e.rotatedRight(11) ^ e.rotatedRight(25)
                let choice = (e & f) ^ (~e & g)
                let t1 = hh &+ s1 &+ choice &+ k[i] &+ w[i]
                let s0 = a.rotatedRight(2) ^ a.rotatedRight(13) ^ a.rotatedRight(22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ majority
                (hh, g, f, e, d, c, b, a) = (g, f, e, d &+ t1, c, b, a, t1 &+ t2)
            }
            for (i, v) in [a, b, c, d, e, f, g, hh].enumerated() { h[i] = h[i] &+ v }
        }
        return h.flatMap(\.bigEndianBytes)
    }
}

/// FIPS 180-4 SHA-1, only for name-based UUIDs: Python's `uuid.uuid5` hashes with it. Never for integrity.
enum PlainSHA1 {
    static func hash(_ data: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0]
        var w = [UInt32](repeating: 0, count: 80)
        for block in padded(data) {
            for i in 0..<16 { w[i] = block[i] }
            for i in 16..<80 { w[i] = (w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]).rotatedLeft(1) }
            var (a, b, c, d, e) = (h[0], h[1], h[2], h[3], h[4])
            for i in 0..<80 {
                let (f, k): (UInt32, UInt32)
                switch i {
                case 0..<20: (f, k) = ((b & c) | (~b & d), 0x5A827999)
                case 20..<40: (f, k) = (b ^ c ^ d, 0x6ED9EBA1)
                case 40..<60: (f, k) = ((b & c) | (b & d) | (c & d), 0x8F1BBCDC)
                default: (f, k) = (b ^ c ^ d, 0xCA62C1D6)
                }
                let t = a.rotatedLeft(5) &+ f &+ e &+ k &+ w[i]
                (e, d, c, b, a) = (d, c, b.rotatedLeft(30), a, t)
            }
            for (i, v) in [a, b, c, d, e].enumerated() { h[i] = h[i] &+ v }
        }
        return h.flatMap(\.bigEndianBytes)
    }
}

/// The message padded to 64-byte blocks (a 0x80 byte, zeros, the length in bits), as 16 big-endian words each.
private func padded(_ data: [UInt8]) -> [[UInt32]] {
    var message = data
    message.append(0x80)
    while message.count % 64 != 56 { message.append(0) }
    message.append(contentsOf: (UInt64(data.count) &* 8).bigEndianBytes)
    return stride(from: 0, to: message.count, by: 64).map { start in
        (0..<16).map { i in
            let at = start + 4 * i
            return UInt32(message[at]) << 24 | UInt32(message[at + 1]) << 16 | UInt32(message[at + 2]) << 8 | UInt32(message[at + 3])
        }
    }
}

private extension UInt32 {
    func rotatedRight(_ n: UInt32) -> UInt32 { self >> n | self << (32 - n) }
    func rotatedLeft(_ n: UInt32) -> UInt32 { self << n | self >> (32 - n) }
    var bigEndianBytes: [UInt8] { [UInt8(self >> 24), UInt8(self >> 16 & 0xFF), UInt8(self >> 8 & 0xFF), UInt8(self & 0xFF)] }
}

private extension UInt64 {
    var bigEndianBytes: [UInt8] { (0..<8).reversed().map { UInt8(self >> (8 * UInt64($0)) & 0xFF) } }
}
