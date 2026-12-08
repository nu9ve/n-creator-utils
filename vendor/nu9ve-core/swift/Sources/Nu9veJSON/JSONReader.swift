import Foundation

/// Why a text is not a value of nu9ve-json-v1, and at which byte.
public struct JSONParseError: Error, Sendable, Equatable, CustomStringConvertible {
    public let offset: Int
    public let problem: String
    public var description: String { "JSON: \(problem) at byte \(offset)" }
}

extension JSONValue {
    /// Strict RFC 8259 text in UTF-8: one value, nothing after it, no byte order mark. Rejects at reading what
    /// contract §5 rejects: `NaN`, `Infinity`, a decimal beyond a double (`1e400`) and a lone surrogate
    /// (`"\ud800"`). Integers of any size stay exact, like Python's (but not beyond Python's 4300 digits), and
    /// decimals round to the nearest double, ties to even. Nesting deeper than 128 levels is rejected too.
    public init(parsing data: Data) throws(JSONParseError) {
        self = try JSONReader.parse([UInt8](data))
    }

    public init(parsing text: String) throws(JSONParseError) {
        self = try JSONReader.parse(Array(text.utf8))
    }
}

struct JSONReader {
    /// serde_json's default recursion limit, so hostile input cannot exhaust the stack.
    static let maxDepth = 128
    /// CPython's default `sys.get_int_max_str_digits()`: `json.loads` refuses longer integers.
    static let maxIntegerDigits = 4300

    static func parse(_ bytes: [UInt8]) throws(JSONParseError) -> JSONValue {
        var reader = JSONReader(bytes: bytes)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { throw reader.fail("byte order mark") }
        reader.skipSpace()
        let value = try reader.value(depth: 0)
        reader.skipSpace()
        guard reader.index == bytes.count else { throw reader.fail("text after the value") }
        return value
    }

    let bytes: [UInt8]
    var index = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    func fail(_ problem: String) -> JSONParseError { JSONParseError(offset: index, problem: problem) }

    var peek: UInt8? { index < bytes.count ? bytes[index] : nil }

    mutating func skipSpace() {
        while let byte = peek, byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D { index += 1 }
    }

    mutating func literal(_ word: String, _ value: JSONValue) throws(JSONParseError) -> JSONValue {
        let expected = Array(word.utf8)
        guard index + expected.count <= bytes.count, bytes[index..<index + expected.count].elementsEqual(expected) else {
            throw fail("unexpected character")
        }
        index += expected.count
        return value
    }

    mutating func value(depth: Int) throws(JSONParseError) -> JSONValue {
        guard depth <= JSONReader.maxDepth else { throw fail("nesting too deep") }
        guard let byte = peek else { throw fail("unexpected end") }
        switch byte {
        case UInt8(ascii: "{"): return try object(depth: depth)
        case UInt8(ascii: "["): return try array(depth: depth)
        case UInt8(ascii: "\""): return .string(try string())
        case UInt8(ascii: "t"): return try literal("true", .bool(true))
        case UInt8(ascii: "f"): return try literal("false", .bool(false))
        case UInt8(ascii: "n"): return try literal("null", .null)
        case UInt8(ascii: "-"), 0x30...0x39: return .number(try number())
        // NaN, Infinity and -Infinity land here or in number(): not JSON (contract §5).
        default: throw fail("unexpected character")
        }
    }

    mutating func object(depth: Int) throws(JSONParseError) -> JSONValue {
        index += 1
        var object = JSONObject()
        skipSpace()
        if peek == UInt8(ascii: "}") { index += 1; return .object(object) }
        while true {
            skipSpace()
            guard peek == UInt8(ascii: "\"") else { throw fail("expected a key") }
            let key = try string()
            skipSpace()
            guard peek == UInt8(ascii: ":") else { throw fail("expected ':'") }
            index += 1
            skipSpace()
            // The last of two equal keys wins (contract §2).
            object[key] = try value(depth: depth + 1)
            skipSpace()
            switch peek {
            case UInt8(ascii: ","): index += 1
            case UInt8(ascii: "}"): index += 1; return .object(object)
            case nil: throw fail("unexpected end")
            default: throw fail("expected ',' or '}'")
            }
        }
    }

    mutating func array(depth: Int) throws(JSONParseError) -> JSONValue {
        index += 1
        var items: [JSONValue] = []
        skipSpace()
        if peek == UInt8(ascii: "]") { index += 1; return .array(items) }
        while true {
            skipSpace()
            items.append(try value(depth: depth + 1))
            skipSpace()
            switch peek {
            case UInt8(ascii: ","): index += 1
            case UInt8(ascii: "]"): index += 1; return .array(items)
            case nil: throw fail("unexpected end")
            default: throw fail("expected ',' or ']'")
            }
        }
    }

    mutating func number() throws(JSONParseError) -> JSONNumber {
        let start = index
        func digit(_ byte: UInt8?) -> Bool { byte.map { (0x30...0x39).contains($0) } ?? false }
        if peek == UInt8(ascii: "-") { index += 1 }
        guard digit(peek) else { throw fail("invalid number") }
        if peek == UInt8(ascii: "0") {
            index += 1
        } else {
            while digit(peek) { index += 1 }
        }
        var integer = true
        if peek == UInt8(ascii: ".") {
            integer = false
            index += 1
            guard digit(peek) else { throw fail("invalid number") }
            while digit(peek) { index += 1 }
        }
        if peek == UInt8(ascii: "e") || peek == UInt8(ascii: "E") {
            integer = false
            index += 1
            if peek == UInt8(ascii: "+") || peek == UInt8(ascii: "-") { index += 1 }
            guard digit(peek) else { throw fail("invalid number") }
            while digit(peek) { index += 1 }
        }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        if integer {
            let digits = text.utf8.count - (text.hasPrefix("-") ? 1 : 0)
            guard digits <= JSONReader.maxIntegerDigits else { index = start; throw fail("integer too long") }
            guard let number = JSONNumber(integerText: text) else { index = start; throw fail("invalid number") }
            return number
        }
        // Swift's parser rounds correctly to the nearest double, ties to even, as CPython's does.
        guard let value = Double(text), let number = JSONNumber(value) else {
            index = start
            throw fail("number beyond a double")
        }
        return number
    }

    mutating func hex4() throws(JSONParseError) -> UInt32 {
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

    mutating func string() throws(JSONParseError) -> String {
        index += 1
        var out = [UInt8]()
        var runStart = index
        while true {
            guard let byte = peek else { throw fail("unterminated string") }
            if byte == UInt8(ascii: "\"") {
                out.append(contentsOf: bytes[runStart..<index])
                index += 1
                break
            }
            if byte < 0x20 { throw fail("raw control character in string") }
            if byte != UInt8(ascii: "\\") { index += 1; continue }
            out.append(contentsOf: bytes[runStart..<index])
            index += 1
            guard let escape = peek else { throw fail("unterminated escape") }
            index += 1
            switch escape {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(escape)
            case UInt8(ascii: "b"): out.append(0x08)
            case UInt8(ascii: "f"): out.append(0x0C)
            case UInt8(ascii: "n"): out.append(0x0A)
            case UInt8(ascii: "r"): out.append(0x0D)
            case UInt8(ascii: "t"): out.append(0x09)
            case UInt8(ascii: "u"):
                let escapeStart = index - 2
                var code = try hex4()
                if (0xD800...0xDBFF).contains(code) {
                    guard index + 6 <= bytes.count, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u")
                    else { index = escapeStart; throw fail("lone surrogate") }
                    index += 2
                    let low = try hex4()
                    guard (0xDC00...0xDFFF).contains(low) else { index = escapeStart; throw fail("lone surrogate") }
                    code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                }
                // A lone low surrogate is no scalar: it has no UTF-8 (contract §5).
                guard let scalar = Unicode.Scalar(code) else { index = escapeStart; throw fail("lone surrogate") }
                out.append(contentsOf: String(Character(scalar)).utf8)
            default:
                throw fail("invalid escape")
            }
            runStart = index
        }
        guard let text = String(validating: out, as: UTF8.self) else { throw fail("invalid UTF-8") }
        return text
    }
}
