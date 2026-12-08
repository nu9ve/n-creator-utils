import Foundation

/// A JSON value inside a command: its schemas and the fields the contract does not name (`extra`).
///
/// Integers and decimals stay apart (`1` is `.int`, `1.5` is `.double`), so a schema goes back out as it came.
/// Read and written through `Codable`, which also tells `true` from `1`, as the validator needs.
public enum CommandValue: Sendable, Hashable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([CommandValue])
    case object([String: CommandValue])

    public subscript(key: String) -> CommandValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    public var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    public var boolValue: Bool? { if case .bool(let value) = self { return value }; return nil }
    public var arrayValue: [CommandValue]? { if case .array(let value) = self { return value }; return nil }
    public var objectValue: [String: CommandValue]? { if case .object(let value) = self { return value }; return nil }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([CommandValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: CommandValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
