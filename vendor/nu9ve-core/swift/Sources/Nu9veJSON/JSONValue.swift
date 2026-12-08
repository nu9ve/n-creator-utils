import Foundation

/// A JSON value as nu9ve-json-v1 sees it: what its canonical bytes need and nothing else.
///
/// Numbers keep their canonical text (an integer stays an integer, `1.0` is not `1`), strings and object keys
/// are compared by their UTF-8 bytes, never by Swift's canonical equivalence (`"é"` and `"e\u{301}"` are two
/// strings with two digests), and an object's keys are sorted only when written. Two values are equal when
/// their canonical bytes are.
public enum JSONValue: Sendable {
    case null
    case bool(Bool)
    case number(JSONNumber)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

    public subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    public subscript(index: Int) -> JSONValue? {
        if case .array(let items) = self, items.indices.contains(index) { return items[index] }
        return nil
    }

    public var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    public var boolValue: Bool? { if case .bool(let value) = self { return value }; return nil }
    public var numberValue: JSONNumber? { if case .number(let value) = self { return value }; return nil }
    public var arrayValue: [JSONValue]? { if case .array(let value) = self { return value }; return nil }
    public var objectValue: JSONObject? { if case .object(let value) = self { return value }; return nil }
    public var isNull: Bool { if case .null = self { return true }; return false }

    public static func int(_ value: Int) -> JSONValue { .number(JSONNumber(value)) }
    public static func int64(_ value: Int64) -> JSONValue { .number(JSONNumber(value)) }
    public static func uint64(_ value: UInt64) -> JSONValue { .number(JSONNumber(value)) }

    /// A finite double, always written as a decimal (`41.0`). Nil for NaN and the infinities (contract §3.3).
    public static func double(_ value: Double) -> JSONValue? { JSONNumber(value).map(JSONValue.number) }
}

extension JSONValue: Hashable {
    public static func == (lhs: JSONValue, rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): return true
        case (.bool(let a), .bool(let b)): return a == b
        case (.number(let a), .number(let b)): return a == b
        case (.string(let a), .string(let b)): return a.utf8.elementsEqual(b.utf8)
        case (.array(let a), .array(let b)): return a == b
        case (.object(let a), .object(let b)): return a == b
        default: return false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .null: hasher.combine(0)
        case .bool(let flag): hasher.combine(1); hasher.combine(flag)
        case .number(let number): hasher.combine(2); hasher.combine(number)
        // Equal bytes are equal Swift strings, so String's hash agrees with this equality.
        case .string(let text): hasher.combine(3); hasher.combine(text)
        case .array(let items): hasher.combine(4); hasher.combine(items)
        case .object(let object): hasher.combine(5); hasher.combine(object)
        }
    }
}

/// A JSON number by its canonical text (contract §3): an integer in decimal (`-0` is `0`, as in Python), or a
/// finite double as CPython's `repr` writes it. Two numbers are equal when their text is, so `-0.0` is not `0.0`.
public struct JSONNumber: Sendable, Hashable, CustomStringConvertible {
    /// The canonical text, exactly as it goes into the canonical bytes.
    public let text: String
    /// Written without fraction or exponent. Doubles never are: `1.0` stays a double.
    public let isInteger: Bool

    public init(_ value: Int) { text = String(value); isInteger = true }
    public init(_ value: Int64) { text = String(value); isInteger = true }
    public init(_ value: UInt64) { text = String(value); isInteger = true }

    /// Nil for NaN and the infinities, which have no canonical form.
    public init?(_ value: Double) {
        guard value.isFinite else { return nil }
        text = pythonFloatRepr(value)
        isInteger = false
    }

    /// An integer of any size as JSON writes it (`-?(0|[1-9][0-9]*)`), like Python's `int`. Nil for anything else.
    public init?(integerText: String) {
        let bytes = Array(integerText.utf8)
        let digits = bytes.first == UInt8(ascii: "-") ? bytes.dropFirst() : bytes[...]
        guard let first = digits.first, digits.allSatisfy({ (0x30...0x39).contains($0) }),
              first != UInt8(ascii: "0") || digits.count == 1 else { return nil }
        text = integerText == "-0" ? "0" : integerText
        isInteger = true
    }

    public var int64: Int64? { isInteger ? Int64(text) : nil }
    public var uint64: UInt64? { isInteger ? UInt64(text) : nil }
    public var int: Int? { isInteger ? Int(text) : nil }
    /// The double: exact for a decimal, the nearest one for an integer (infinite beyond the range).
    public var double: Double { Double(text) ?? .nan }
    public var description: String { text }
}

/// A JSON object. Keys are unique by their UTF-8 bytes; setting a key again keeps its first place and the
/// last value, like a Python dict, so `{"a":1,"a":2}` reads as `{"a":2}`. Equality ignores the order.
public struct JSONObject: Sendable, Hashable, Sequence, ExpressibleByDictionaryLiteral {
    public private(set) var keys: [String] = []
    private var values: [[UInt8]: JSONValue] = [:]

    public init() {}

    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        for (key, value) in elements { self[key] = value }
    }

    public init(_ pairs: some Sequence<(String, JSONValue)>) {
        for (key, value) in pairs { self[key] = value }
    }

    public subscript(key: String) -> JSONValue? {
        get { values[Array(key.utf8)] }
        set {
            let bytes = Array(key.utf8)
            if let newValue {
                if values.updateValue(newValue, forKey: bytes) == nil { keys.append(key) }
            } else if values.removeValue(forKey: bytes) != nil {
                keys.removeAll { $0.utf8.elementsEqual(bytes) }
            }
        }
    }

    public var count: Int { keys.count }
    public var isEmpty: Bool { keys.isEmpty }

    /// Members in the order their keys first appeared.
    public func makeIterator() -> some IteratorProtocol<(key: String, value: JSONValue)> {
        keys.lazy.map { (key: $0, value: values[Array($0.utf8)]!) }.makeIterator()
    }

    /// Members by key in code point order, which is UTF-8 byte order (contract §2), as they are written.
    public var sortedMembers: [(key: String, value: JSONValue)] {
        keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }.map { (key: $0, value: values[Array($0.utf8)]!) }
    }

    public static func == (lhs: JSONObject, rhs: JSONObject) -> Bool { lhs.values == rhs.values }
    public func hash(into hasher: inout Hasher) { hasher.combine(values) }
}

extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByStringLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(JSONNumber(value)) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(JSONObject(elements.map { ($0.0, $0.1) }))
    }
}
