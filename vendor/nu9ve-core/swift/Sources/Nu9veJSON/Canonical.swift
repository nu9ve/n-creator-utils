import Foundation

// Canonical JSON (contracts/nu9ve-json-v1.md): the same bytes as CPython's
// `json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(',', ':'), allow_nan=False)`.
// Keys sorted by code point, no spaces, non-ASCII kept as UTF-8, Python's escapes and Python's float `repr`.
// data/json-vectors-v1.json checks it (Tests/Nu9veJSONTests).

extension JSONValue {
    /// The canonical bytes (contract §1). Total: a `JSONValue` cannot hold NaN, an infinity or a lone surrogate.
    public var canonicalData: Data { Data(canonicalBytes) }

    public var canonicalText: String { String(decoding: canonicalBytes, as: UTF8.self) }

    public var canonicalBytes: [UInt8] {
        var out = [UInt8]()
        JSONValue.write(self, into: &out)
        return out
    }

    /// SHA-256 of the canonical bytes in lowercase hex (contract §6).
    public var digest: String { sha256Hex(canonicalBytes) }

    static func write(_ value: JSONValue, into out: inout [UInt8]) {
        switch value {
        case .null: out.append(contentsOf: "null".utf8)
        case .bool(let flag): out.append(contentsOf: (flag ? "true" : "false").utf8)
        case .number(let number): out.append(contentsOf: number.text.utf8)
        case .string(let text): writeString(text, into: &out)
        case .array(let items):
            out.append(UInt8(ascii: "["))
            for (offset, item) in items.enumerated() {
                if offset > 0 { out.append(UInt8(ascii: ",")) }
                write(item, into: &out)
            }
            out.append(UInt8(ascii: "]"))
        case .object(let object):
            out.append(UInt8(ascii: "{"))
            for (offset, member) in object.sortedMembers.enumerated() {
                if offset > 0 { out.append(UInt8(ascii: ",")) }
                writeString(member.key, into: &out)
                out.append(UInt8(ascii: ":"))
                write(member.value, into: &out)
            }
            out.append(UInt8(ascii: "}"))
        }
    }

    /// Python json's escapes with ensure_ascii=False (contract §4): `"`, `\`, `\n`, `\r`, `\t`, `\b`, `\f`, and
    /// `\u00xx` in lowercase for the other bytes below 0x20. Every other byte, multi-byte UTF-8 too, as is.
    static func writeString(_ text: String, into out: inout [UInt8]) {
        let hex = Array("0123456789abcdef".utf8)
        out.append(UInt8(ascii: "\""))
        for byte in text.utf8 {
            switch byte {
            case 0x22: out.append(contentsOf: [0x5C, 0x22])
            case 0x5C: out.append(contentsOf: [0x5C, 0x5C])
            case 0x0A: out.append(contentsOf: [0x5C, UInt8(ascii: "n")])
            case 0x0D: out.append(contentsOf: [0x5C, UInt8(ascii: "r")])
            case 0x09: out.append(contentsOf: [0x5C, UInt8(ascii: "t")])
            case 0x08: out.append(contentsOf: [0x5C, UInt8(ascii: "b")])
            case 0x0C: out.append(contentsOf: [0x5C, UInt8(ascii: "f")])
            case 0..<0x20: out.append(contentsOf: [0x5C, UInt8(ascii: "u"), 0x30, 0x30, hex[Int(byte >> 4)], hex[Int(byte & 0xF)]])
            default: out.append(byte)
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}

/// The canonical bytes of a value, like the crate's `canonical`.
public func canonical(_ value: JSONValue) -> Data { value.canonicalData }

/// The canonical bytes as text.
public func canonicalText(_ value: JSONValue) -> String { value.canonicalText }

/// SHA-256 hex of the canonical bytes, like Python's `digest` (contract §6).
public func digest(_ value: JSONValue) -> String { value.digest }

/// CPython's `float.__repr__` (`float_repr_style == 'short'`, contract §3.2): the shortest digits that read back
/// as the same double, in fixed notation unless the decimal point position is ≤ -4 or > 16, then with a signed
/// exponent of at least two digits (`1e-07`, `1.5e+300`), and `.0` on integral values in fixed notation.
/// `NaN`, `Infinity` and `-Infinity` for the non-finite, which have no canonical form.
public func pythonFloatRepr(_ value: Double) -> String {
    if value.isNaN { return "NaN" }
    if value.isInfinite { return value > 0 ? "Infinity" : "-Infinity" }
    // Swift's description has the shortest round-trip digits, in fixed ("0.0001", "100.0") or
    // scientific ("1e-07", "1.2345678901234568e+16") notation: only the digits and the point are kept.
    var text = Substring(value.description)
    let sign = text.hasPrefix("-") ? "-" : ""
    if !sign.isEmpty { text = text.dropFirst() }
    var exponent = 0
    if let e = text.firstIndex(where: { $0 == "e" || $0 == "E" }) {
        exponent = Int(text[text.index(after: e)...]) ?? 0
        text = text[..<e]
    }
    let integerPart = text.prefix { $0 != "." }
    let fraction = text.dropFirst(integerPart.count + (integerPart.count < text.count ? 1 : 0))
    var digits = Array(integerPart + fraction)
    var decpt = integerPart.count + exponent
    while digits.first == "0" { digits.removeFirst(); decpt -= 1 }
    while digits.last == "0" { digits.removeLast() }
    if digits.isEmpty { digits = ["0"]; decpt = 1 }
    let all = String(digits)
    let n = digits.count
    if decpt <= -4 || decpt > 16 {
        let mantissa = n == 1 ? all : "\(digits[0]).\(String(digits[1...]))"
        let exp = decpt - 1
        let magnitude = abs(exp)
        return "\(sign)\(mantissa)e\(exp < 0 ? "-" : "+")\(magnitude < 10 ? "0" : "")\(magnitude)"
    }
    if decpt <= 0 { return "\(sign)0.\(String(repeating: "0", count: -decpt))\(all)" }
    if decpt >= n { return "\(sign)\(all)\(String(repeating: "0", count: decpt - n)).0" }
    return "\(sign)\(String(digits[..<decpt])).\(String(digits[decpt...]))"
}

// MARK: - Errors and the response envelope (contract §9)

/// An error with a stable `snake_case` code the program compares and a message for people.
public struct CodedError: Error, Sendable, Hashable, CustomStringConvertible {
    public let code: String
    public let message: String

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { "\(code): \(message)" }
}

/// Python's `require(condition, code, message)`.
public func require(_ condition: Bool, _ code: String, _ message: @autoclosure () -> String) throws(CodedError) {
    if !condition { throw CodedError(code, message()) }
}

/// The one-line response envelope: `{id, ok: true, data}`.
public func okEnvelope(id: JSONValue, data: JSONValue) -> JSONValue {
    ["id": id, "ok": true, "data": data]
}

/// `{id, ok: false, error: {code, message}}`.
public func errorEnvelope(id: JSONValue, error: CodedError) -> JSONValue {
    ["id": id, "ok": false, "error": ["code": .string(error.code), "message": .string(error.message)]]
}
