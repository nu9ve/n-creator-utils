import Foundation

/// A JSON value as a benchmark log holds it: numbers kept as their text (so `1` is an integer and `1.0` is not,
/// as the contract's validator needs) and object keys in their order (so a run is written in the contract's order).
///
/// Its own small parser, not `JSONSerialization` (which loses both) nor `Nu9veEngine` (whose client does not build
/// for iOS): the package stays free of dependencies on every system the bench writes from.
public enum BenchValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case number(BenchNumber)
    case string(String)
    case array([BenchValue])
    case object(BenchObject)

    public subscript(key: String) -> BenchValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    public var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    public var boolValue: Bool? { if case .bool(let value) = self { return value }; return nil }
    public var numberValue: BenchNumber? { if case .number(let value) = self { return value }; return nil }
    public var arrayValue: [BenchValue]? { if case .array(let value) = self { return value }; return nil }
    public var objectValue: BenchObject? { if case .object(let value) = self { return value }; return nil }
    public var isNull: Bool { self == .null }

    /// Compact JSON, keys in their order, non-ASCII kept: the line as the log stores it.
    public var jsonText: String {
        var out = [UInt8]()
        BenchValue.write(self, into: &out)
        return String(decoding: out, as: UTF8.self)
    }

    /// Strict RFC 8259 text: one value, no byte order mark, no `NaN` or `Infinity`, nothing after it.
    public init(parsing text: String) throws(BenchJSONError) {
        self = try BenchJSONParser.parse(Array(text.utf8))
    }

    public init(parsing data: Data) throws(BenchJSONError) {
        self = try BenchJSONParser.parse([UInt8](data))
    }

    public static func int(_ value: Int) -> BenchValue { .number(BenchNumber(value)) }
    public static func int64(_ value: Int64) -> BenchValue { .number(BenchNumber(value)) }
    public static func uint64(_ value: UInt64) -> BenchValue { .number(BenchNumber(value)) }

    /// A finite double, always written as a decimal (`41.0`), never as an integer. Nil for NaN and infinities.
    public static func double(_ value: Double) -> BenchValue? { BenchNumber(value).map(BenchValue.number) }
}

/// A JSON number as written.
public struct BenchNumber: Sendable, Hashable, CustomStringConvertible {
    public let text: String

    public init(_ value: Int) { text = String(value) }
    public init(_ value: Int64) { text = String(value) }
    public init(_ value: UInt64) { text = String(value) }

    /// The shortest text that reads back as the same double, like Python's `repr`. Nil for NaN and infinities.
    public init?(_ value: Double) {
        guard value.isFinite else { return nil }
        text = value.description
    }

    init(unchecked text: String) { self.text = text }

    /// Written without a fraction or an exponent, which JSON readers in Python and Rust take as an integer.
    public var isInteger: Bool { !text.contains(where: { $0 == "." || $0 == "e" || $0 == "E" }) }

    /// The value as a double: exact for every integer up to 2^53, infinite for a decimal beyond the range.
    public var double: Double { Double(text) ?? .nan }

    /// The integer, when it is one and fits in 64 bits.
    public var int64: Int64? { isInteger ? Int64(text) : nil }
    public var uint64: UInt64? { isInteger ? UInt64(text) : nil }

    public var description: String { text }
}

/// A JSON object with its keys in order. A repeated key keeps its first place and its last value, as Python's
/// `json` keeps the last. Equality ignores the order.
public struct BenchObject: Sendable, Hashable, Sequence {
    public private(set) var keys: [String] = []
    private var values: [String: BenchValue] = [:]

    public init() {}

    public init(_ pairs: some Sequence<(String, BenchValue)>) {
        for (key, value) in pairs { self[key] = value }
    }

    public subscript(key: String) -> BenchValue? {
        get { values[key] }
        set {
            if let newValue {
                if values.updateValue(newValue, forKey: key) == nil { keys.append(key) }
            } else if values.removeValue(forKey: key) != nil {
                keys.removeAll { $0 == key }
            }
        }
    }

    public func has(_ key: String) -> Bool { values[key] != nil }
    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }

    public func makeIterator() -> some IteratorProtocol<(key: String, value: BenchValue)> {
        keys.lazy.map { (key: $0, value: values[$0]!) }.makeIterator()
    }

    public static func == (lhs: BenchObject, rhs: BenchObject) -> Bool { lhs.values == rhs.values }
    public func hash(into hasher: inout Hasher) { hasher.combine(values) }
}

public struct BenchJSONError: Error, Sendable, Equatable, CustomStringConvertible {
    public let offset: Int
    public let problem: String
    public var description: String { "JSON: \(problem) at byte \(offset)" }
}

// MARK: - Equality as the reference sees it

extension BenchValue {
    /// Python's `==` on parsed JSON, which §8 uses on `params` and the machine key: `1` equals `1.0`, objects
    /// ignore their order. `==` on `BenchValue` compares the written text of numbers instead.
    func sameValue(as other: BenchValue) -> Bool {
        switch (self, other) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.string(let a), .string(let b)): return a == b
        case (.number(let a), .number(let b)):
            guard a.isInteger, b.isInteger else { return a.double == b.double }
            if let x = a.int64, let y = b.int64 { return x == y }
            if let x = a.uint64, let y = b.uint64 { return x == y }
            return a.text == b.text
        case (.array(let a), .array(let b)):
            return a.count == b.count && zip(a, b).allSatisfy { $0.sameValue(as: $1) }
        case (.object(let a), .object(let b)):
            return a.count == b.count && a.allSatisfy { member in b[member.key].map { member.value.sameValue(as: $0) } ?? false }
        default: return false
        }
    }
}

// MARK: - Reading

struct BenchJSONParser {
    /// Nesting deeper than this is rejected, so a hostile line cannot exhaust the stack.
    static let maxDepth = 512

    static func parse(_ bytes: [UInt8]) throws(BenchJSONError) -> BenchValue {
        var parser = BenchJSONParser(bytes: bytes)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { throw parser.fail("byte order mark") }
        parser.skipSpace()
        let value = try parser.value(depth: 0)
        parser.skipSpace()
        guard parser.index == bytes.count else { throw parser.fail("text after the value") }
        return value
    }

    let bytes: [UInt8]
    var index = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    func fail(_ problem: String) -> BenchJSONError { BenchJSONError(offset: index, problem: problem) }

    mutating func skipSpace() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    mutating func literal(_ word: String, _ value: BenchValue) throws(BenchJSONError) -> BenchValue {
        let expected = Array(word.utf8)
        guard index + expected.count <= bytes.count, bytes[index..<index + expected.count].elementsEqual(expected) else {
            throw fail("unexpected character")
        }
        index += expected.count
        return value
    }

    mutating func value(depth: Int) throws(BenchJSONError) -> BenchValue {
        guard depth <= BenchJSONParser.maxDepth else { throw fail("nesting too deep") }
        guard index < bytes.count else { throw fail("unexpected end") }
        switch bytes[index] {
        case 0x7B: return try object(depth: depth)
        case 0x5B: return try array(depth: depth)
        case 0x22: return .string(try string())
        case 0x74: return try literal("true", .bool(true))
        case 0x66: return try literal("false", .bool(false))
        case 0x6E: return try literal("null", .null)
        case 0x2D, 0x30...0x39: return .number(try number())
        default: throw fail("unexpected character")
        }
    }

    mutating func object(depth: Int) throws(BenchJSONError) -> BenchValue {
        index += 1
        var object = BenchObject()
        skipSpace()
        if index < bytes.count, bytes[index] == 0x7D { index += 1; return .object(object) }
        while true {
            skipSpace()
            guard index < bytes.count, bytes[index] == 0x22 else { throw fail("expected a key") }
            let key = try string()
            skipSpace()
            guard index < bytes.count, bytes[index] == 0x3A else { throw fail("expected ':'") }
            index += 1
            skipSpace()
            object[key] = try value(depth: depth + 1)
            skipSpace()
            guard index < bytes.count else { throw fail("unexpected end") }
            if bytes[index] == 0x2C { index += 1; continue }
            if bytes[index] == 0x7D { index += 1; return .object(object) }
            throw fail("expected ',' or '}'")
        }
    }

    mutating func array(depth: Int) throws(BenchJSONError) -> BenchValue {
        index += 1
        var items: [BenchValue] = []
        skipSpace()
        if index < bytes.count, bytes[index] == 0x5D { index += 1; return .array(items) }
        while true {
            skipSpace()
            items.append(try value(depth: depth + 1))
            skipSpace()
            guard index < bytes.count else { throw fail("unexpected end") }
            if bytes[index] == 0x2C { index += 1; continue }
            if bytes[index] == 0x5D { index += 1; return .array(items) }
            throw fail("expected ',' or ']'")
        }
    }

    mutating func number() throws(BenchJSONError) -> BenchNumber {
        let start = index
        func digit() -> Bool { index < bytes.count && (0x30...0x39).contains(bytes[index]) }
        if bytes[index] == 0x2D { index += 1 }
        guard digit() else { throw fail("invalid number") }
        if bytes[index] == 0x30 { index += 1 } else { while digit() { index += 1 } }
        if index < bytes.count, bytes[index] == 0x2E {
            index += 1
            guard digit() else { throw fail("invalid number") }
            while digit() { index += 1 }
        }
        if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
            index += 1
            if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
            guard digit() else { throw fail("invalid number") }
            while digit() { index += 1 }
        }
        return BenchNumber(unchecked: String(decoding: bytes[start..<index], as: UTF8.self))
    }

    mutating func hex4() throws(BenchJSONError) -> UInt32 {
        guard index + 4 <= bytes.count else { throw fail("short \\u escape") }
        var value: UInt32 = 0
        for byte in bytes[index..<index + 4] {
            let nibble: UInt8
            switch byte {
            case 0x30...0x39: nibble = byte - 0x30
            case 0x41...0x46: nibble = byte - 0x37
            case 0x61...0x66: nibble = byte - 0x57
            default: throw fail("invalid \\u escape")
            }
            value = value << 4 | UInt32(nibble)
        }
        index += 4
        return value
    }

    mutating func string() throws(BenchJSONError) -> String {
        index += 1
        var out = [UInt8]()
        var runStart = index
        while true {
            guard index < bytes.count else { throw fail("unterminated string") }
            let byte = bytes[index]
            if byte == 0x22 {
                out.append(contentsOf: bytes[runStart..<index])
                index += 1
                break
            }
            if byte < 0x20 { throw fail("raw control character in string") }
            if byte != 0x5C { index += 1; continue }
            out.append(contentsOf: bytes[runStart..<index])
            index += 1
            guard index < bytes.count else { throw fail("unterminated escape") }
            let escape = bytes[index]
            index += 1
            switch escape {
            case 0x22, 0x5C, 0x2F: out.append(escape)
            case 0x62: out.append(0x08)
            case 0x66: out.append(0x0C)
            case 0x6E: out.append(0x0A)
            case 0x72: out.append(0x0D)
            case 0x74: out.append(0x09)
            case 0x75:
                var scalar = try hex4()
                if (0xD800...0xDBFF).contains(scalar), index + 6 <= bytes.count, bytes[index] == 0x5C, bytes[index + 1] == 0x75 {
                    let save = index
                    index += 2
                    let low = try hex4()
                    if (0xDC00...0xDFFF).contains(low) {
                        scalar = 0x10000 + (scalar - 0xD800) << 10 + (low - 0xDC00)
                    } else {
                        index = save
                    }
                }
                // A lone surrogate has no Swift string form; it reads as U+FFFD.
                out.append(contentsOf: String(Character(Unicode.Scalar(scalar) ?? "\u{FFFD}")).utf8)
            default:
                throw fail("invalid escape")
            }
            runStart = index
        }
        guard let text = String(validating: out, as: UTF8.self) else { throw fail("invalid UTF-8") }
        return text
    }
}

// MARK: - Writing

extension BenchValue {
    static func write(_ value: BenchValue, into out: inout [UInt8]) {
        switch value {
        case .null: out.append(contentsOf: "null".utf8)
        case .bool(let flag): out.append(contentsOf: (flag ? "true" : "false").utf8)
        case .number(let number): out.append(contentsOf: number.text.utf8)
        case .string(let text): writeString(text, into: &out)
        case .array(let items):
            out.append(0x5B)
            for (offset, item) in items.enumerated() {
                if offset > 0 { out.append(0x2C) }
                write(item, into: &out)
            }
            out.append(0x5D)
        case .object(let object):
            out.append(0x7B)
            for (offset, member) in object.enumerated() {
                if offset > 0 { out.append(0x2C) }
                writeString(member.key, into: &out)
                out.append(0x3A)
                write(member.value, into: &out)
            }
            out.append(0x7D)
        }
    }

    static func writeString(_ text: String, into out: inout [UInt8]) {
        let hex = Array("0123456789abcdef".utf8)
        out.append(0x22)
        for byte in text.utf8 {
            switch byte {
            case 0x22: out.append(contentsOf: [0x5C, 0x22])
            case 0x5C: out.append(contentsOf: [0x5C, 0x5C])
            case 0x0A: out.append(contentsOf: [0x5C, 0x6E])
            case 0x0D: out.append(contentsOf: [0x5C, 0x72])
            case 0x09: out.append(contentsOf: [0x5C, 0x74])
            case 0..<0x20: out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, hex[Int(byte >> 4)], hex[Int(byte & 0xF)]])
            default: out.append(byte)
            }
        }
        out.append(0x22)
    }
}
