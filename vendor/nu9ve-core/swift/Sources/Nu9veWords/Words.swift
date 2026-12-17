import CryptoKit
import Foundation

/// nu9ve-words-v1: bytes as Spanish words a person reads, compares or types: a key in 12 to 24 words (§2) and the
/// fingerprint of a public key in six (§3). The reference is `scripts/words-examples.py`; the crate `nu9ve-words`
/// passes the same examples, `data/words-examples-v1.json`.
public enum Nu9veWords {
    /// §2: the first problem reading what a person typed.
    public enum Problem: Error, Sendable, Equatable {
        case wrongCount
        /// A word not in the list, counting from 1.
        case unknownWord(position: Int)
        case badChecksum

        public var code: String {
            switch self {
            case .wrongCount: "wrong_count"
            case .unknownWord: "unknown_word"
            case .badChecksum: "bad_checksum"
            }
        }
    }

    static let counts: Set<Int> = [12, 15, 18, 21, 24]

    /// §2: lowercase, without accents or diaeresis, also when they come as combining marks; `ñ` becomes `n`.
    public static func plain(_ text: String) -> String {
        let decomposed = text.lowercased().decomposedStringWithCanonicalMapping
        return String(String.UnicodeScalarView(decomposed.unicodeScalars.filter {
            $0.properties.canonicalCombiningClass == .notReordered
        }))
    }

    static let stripped: [String] = list.map(plain)
    static let index: [String: Int] = Dictionary(uniqueKeysWithValues: stripped.enumerated().map { ($1, $0) })

    static func sha256(_ bytes: [UInt8]) -> [UInt8] { Array(SHA256.hash(data: bytes)) }

    /// §2: a key of 16, 20, 24, 28 or 32 bytes as its words, with accents. Nil for another length.
    public static func words(for key: some Collection<UInt8>) -> [String]? {
        let data = Array(key)
        guard [16, 20, 24, 28, 32].contains(data.count) else { return nil }
        let checkBits = data.count * 8 / 32
        var bits = data.flatMap { byte in (0..<8).map { (byte >> (7 - $0)) & 1 } }
        let first = sha256(data)[0]
        bits += (0..<checkBits).map { (first >> (7 - $0)) & 1 }
        return stride(from: 0, to: bits.count, by: 11).map { start in
            list[bits[start..<start + 11].reduce(0) { $0 << 1 | Int($1) }]
        }
    }

    static func find(_ token: String) -> Int? {
        let t = plain(token)
        if let i = index[t] { return i }
        guard t.count >= 4 else { return nil }
        let matches = stripped.indices.filter { stripped[$0].hasPrefix(t) }
        return matches.count == 1 ? matches[0] : nil
    }

    /// §2: the bytes of what a person typed, separated by spaces, tabs, newlines or commas; with or without accents
    /// and capitals; each word whole or by its first four letters or more.
    public static func key(from text: String) throws(Problem) -> [UInt8] {
        let tokens = text.split { $0.isWhitespace || $0 == "," }.map(String.init)
        guard counts.contains(tokens.count) else { throw .wrongCount }
        var indexes: [Int] = []
        for (position, token) in tokens.enumerated() {
            guard let i = find(token) else { throw .unknownWord(position: position + 1) }
            indexes.append(i)
        }
        let bits = indexes.flatMap { i in (0..<11).map { UInt8((i >> (10 - $0)) & 1) } }
        let checkBits = bits.count / 33
        let size = (bits.count - checkBits) / 8
        let data = (0..<size).map { byte in bits[byte * 8..<byte * 8 + 8].reduce(UInt8(0)) { $0 << 1 | $1 } }
        let check = bits[(size * 8)...].reduce(UInt8(0)) { $0 << 1 | $1 }
        guard check == sha256(data)[0] >> (8 - checkBits) else { throw .badChecksum }
        return data
    }

    /// §3: the six words of a public key's fingerprint, the first 66 bits of the SHA-256 of the bytes that identify
    /// it. Show them with their accents, numbered, and say they are not a key.
    public static func fingerprint(of bytes: some Collection<UInt8>) -> [String] {
        let digest = sha256(Array(bytes))
        let bits = digest.prefix(9).flatMap { byte in (0..<8).map { Int((byte >> (7 - $0)) & 1) } }
        return (0..<6).map { n in list[bits[n * 11..<n * 11 + 11].reduce(0) { $0 << 1 | $1 }] }
    }
}
