import CryptoKit
import Foundation
import Nu9veJSON

/// nu9ve-sealed-v1: bytes encrypted and authenticated with a keyring's 32-byte key, by chunks of AES-256-GCM, with
/// CryptoKit. The reference is `scripts/sealed-examples.py`; the crate `nu9ve-sealed` passes the same examples,
/// `data/sealed-examples-v1.json`. This side holds the object whole in memory: it is for small objects.
public enum Nu9veSealed {
    static let magic: [UInt8] = Array("N9S1".utf8)
    static let maxHeader = 4096
    static let info: [UInt8] = Array("nu9ve-sealed/1".utf8)
    static let fields: Set<String> = ["alg", "chunk", "epoch", "keyring", "salt", "v"]
    static let maxSafe: Int64 = (1 << 53) - 1

    /// §5: what a reader says, in this order.
    public enum Problem: String, Error, Sendable, Equatable {
        case badMagic = "bad_magic"
        case badHeader = "bad_header"
        case unknownKey = "unknown_key"
        case truncated
        case cannotOpen = "cannot_open"

        public var code: String { rawValue }
    }

    /// §1: the header of an object.
    public struct Header: Sendable, Equatable {
        public let keyring: String
        public let epoch: Int64
        public let chunk: Int
        public let salt: [UInt8]
    }

    /// §4: the SHA-256 of all the bytes, in lowercase hexadecimal.
    public static func objectID(_ sealed: some Sequence<UInt8>) -> String {
        SHA256.hash(data: Array(sealed)).map { String(format: "%02x", $0) }.joined()
    }

    static func base64url(_ bytes: [UInt8]) -> String {
        Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func unbase64url(_ text: String) -> [UInt8]? {
        var t = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        t += String(repeating: "=", count: (4 - t.count % 4) % 4)
        return Data(base64Encoded: t).map(Array.init)
    }

    static func keyringOK(_ value: String) -> Bool {
        let b = Array(value.utf8)
        return (1...64).contains(b.count) && b.allSatisfy {
            (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0)
                || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "-")
        }
    }

    static func headerBytes(keyring: String, epoch: Int64, chunk: Int, salt: [UInt8]) -> [UInt8] {
        let value: JSONValue = .object([
            "alg": .string("AES-256-GCM"), "chunk": .int(chunk), "epoch": .int64(epoch),
            "keyring": .string(keyring), "salt": .string(base64url(salt)), "v": .int(1),
        ])
        return Array(value.canonicalData)
    }

    /// §2: the object's own key, from the keyring's key, the salt and the header's bytes.
    public static func objectKey(key: some ContiguousBytes, header: [UInt8], salt: [UInt8]) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), salt: salt,
                               info: info + Array(SHA256.hash(data: header)), outputByteCount: 32)
    }

    static func nonce(_ index: Int, last: Bool) -> AES.GCM.Nonce {
        var bytes = [UInt8](repeating: 0, count: 12)
        var i = UInt64(index)
        for position in stride(from: 10, through: 3, by: -1) {
            bytes[position] = UInt8(i & 0xff)
            i >>= 8
        }
        bytes[11] = last ? 1 : 0
        return try! AES.GCM.Nonce(data: bytes)
    }

    /// §1 to §3: `plaintext` sealed with `key` (32 bytes) of `keyring` at `epoch`. `salt` is 32 bytes; leave it nil
    /// for a new random one, as a writer must. `chunk` is a power of two from 1024 to 1048576.
    public static func seal(_ plaintext: some Collection<UInt8>, key: some ContiguousBytes, keyring: String,
                            epoch: Int64, chunk: Int = 65536, salt: [UInt8]? = nil) -> [UInt8] {
        precondition(keyringOK(keyring) && (1...maxSafe).contains(epoch), "keyring or epoch out of §1")
        precondition(chunk >= 1024 && chunk <= 1 << 20 && chunk & (chunk - 1) == 0, "chunk out of §1")
        let salt = salt ?? (0..<32).map { _ in UInt8.random(in: .min ... .max) }
        precondition(salt.count == 32, "a salt is 32 bytes")
        let header = headerBytes(keyring: keyring, epoch: epoch, chunk: chunk, salt: salt)
        let k = objectKey(key: key, header: header, salt: salt)
        let content = Array(plaintext)
        let starts = content.isEmpty ? [0] : Array(stride(from: 0, to: content.count, by: chunk))
        var out = magic
        withUnsafeBytes(of: UInt32(header.count).bigEndian) { out += $0 }
        out += header
        for (i, start) in starts.enumerated() {
            let piece = content[start..<min(start + chunk, content.count)]
            let box = try! AES.GCM.seal(piece, using: k, nonce: nonce(i, last: i == starts.count - 1))
            out += box.ciphertext + box.tag
        }
        return out
    }

    /// §1 and §5: the header of a sealed object, with its bytes and where the chunks start.
    public static func header(of sealed: [UInt8]) throws(Problem) -> (header: Header, bytes: [UInt8], start: Int) {
        guard sealed.count >= 4, Array(sealed[0..<4]) == magic else { throw .badMagic }
        guard sealed.count >= 8 else { throw .badHeader }
        let size = sealed[4..<8].reduce(0) { $0 << 8 | Int($1) }
        guard (1...maxHeader).contains(size), sealed.count >= 8 + size else { throw .badHeader }
        let raw = Array(sealed[8..<8 + size])
        guard let value = try? JSONValue(parsing: Data(raw)), let object = value.objectValue,
              Set(object.map(\.key)) == fields, Array(value.canonicalData) == raw,
              object["v"]?.numberValue?.int64 == 1, object["alg"]?.stringValue == "AES-256-GCM",
              let chunk = object["chunk"]?.numberValue?.int64, (10...20).contains(where: { 1 << $0 == chunk }),
              let epoch = object["epoch"]?.numberValue?.int64, (1...maxSafe).contains(epoch),
              let keyring = object["keyring"]?.stringValue, keyringOK(keyring),
              let saltText = object["salt"]?.stringValue, saltText.utf8.count == 43,
              let salt = unbase64url(saltText), salt.count == 32, base64url(salt) == saltText
        else { throw .badHeader }
        return (Header(keyring: keyring, epoch: epoch, chunk: Int(chunk), salt: salt), raw, 8 + size)
    }

    /// §3 and §5: opens a sealed object with the key `keys` gives for its keyring and epoch (nil when there is none).
    /// Throws the first problem of §5.
    public static func open(_ sealed: [UInt8], keys: (String, Int64) -> [UInt8]?) throws(Problem) -> (header: Header, plaintext: [UInt8]) {
        let (header, raw, start) = try header(of: sealed)
        guard let key = keys(header.keyring, header.epoch) else { throw .unknownKey }
        let k = objectKey(key: key, header: raw, salt: header.salt)
        let block = header.chunk + 16
        guard start < sealed.count else { throw .truncated }
        var out: [UInt8] = []
        var at = start, index = 0
        while at < sealed.count {
            let rest = sealed.count - at
            guard rest >= 16 else { throw .truncated }
            let last = rest <= block
            let piece = sealed[at..<(last ? sealed.count : at + block)]
            guard let box = try? AES.GCM.SealedBox(nonce: nonce(index, last: last), ciphertext: piece.dropLast(16),
                                                   tag: piece.suffix(16)),
                  let plain = try? AES.GCM.open(box, using: k) else { throw .cannotOpen }
            if last && index > 0 && plain.isEmpty { throw .cannotOpen }
            out += plain
            at += piece.count
            index += 1
        }
        return (header, out)
    }
}
