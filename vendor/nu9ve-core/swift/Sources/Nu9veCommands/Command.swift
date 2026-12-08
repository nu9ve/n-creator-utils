import Foundation

/// How a command is invoked (§1). A value the contract does not name makes the catalog invalid (`bad_kind`),
/// so decoding one throws instead of guessing.
public enum CommandKind: String, Codable, Sendable, Hashable, CaseIterable {
    /// Fires once.
    case trigger
    /// Takes a value from 0 to 1 or a delta.
    case continuous
    /// Documented, but no other input invokes it (drag, pinch): no `run`, no `mcp`.
    case gesture
}

/// The level of MCP v1 §2 (§1). A value the contract does not name makes the catalog invalid (`bad_level`).
public enum CommandLevel: String, Codable, Sendable, Hashable, CaseIterable {
    case read
    case show
    /// Changes what is the app's own, and the app's undo reverts it.
    case edit
    /// Work outward, or what undo does not revert.
    case act
}

/// A named value of a command with one choosable argument (presets), as in surface §4.
public struct CommandArgument: Codable, Sendable, Hashable {
    public var value: String
    public var title: String

    public init(value: String, title: String) {
        self.value = value
        self.title = title
    }
}

/// The engine method that runs a command, with its arguments as `params`.
public struct CommandRun: Codable, Sendable, Hashable {
    public var method: String

    public init(method: String) { self.method = method }
}

/// One entry of the catalog (§1). Optional fields stay `nil` when absent, so a catalog goes back out as it came;
/// the defaults the contract gives an absent field are in `isIrreversible`, `isLong`, `offersMCP` and `originOrApp`.
/// Fields the contract does not name (an app's own, a later minor version's) are kept in `extra` and written back.
public struct Command: Codable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var group: String
    public var kind: CommandKind
    public var level: CommandLevel
    public var irreversible: Bool?
    public var short: String?
    public var keys: String?
    public var inputSchema: [String: CommandValue]?
    public var outputSchema: [String: CommandValue]?
    public var arguments: [CommandArgument]?
    public var long: Bool?
    public var run: CommandRun?
    public var mcp: Bool?
    public var origin: String?
    /// Every other field of the command, as read.
    public var extra: [String: CommandValue]

    public init(
        id: String, title: String, group: String, kind: CommandKind, level: CommandLevel,
        irreversible: Bool? = nil, short: String? = nil, keys: String? = nil,
        inputSchema: [String: CommandValue]? = nil, outputSchema: [String: CommandValue]? = nil,
        arguments: [CommandArgument]? = nil, long: Bool? = nil, run: CommandRun? = nil, mcp: Bool? = nil,
        origin: String? = nil, extra: [String: CommandValue] = [:]
    ) {
        self.id = id
        self.title = title
        self.group = group
        self.kind = kind
        self.level = level
        self.irreversible = irreversible
        self.short = short
        self.keys = keys
        self.inputSchema = inputSchema
        self.outputSchema = outputSchema
        self.arguments = arguments
        self.long = long
        self.run = run
        self.mcp = mcp
        self.origin = origin
        self.extra = extra.filter { !Command.knownFields.contains($0.key) }
    }

    public var isIrreversible: Bool { irreversible ?? false }
    public var isLong: Bool { long ?? false }
    public var offersMCP: Bool { mcp ?? false }
    public var originOrApp: String { origin ?? "app" }

    /// §4: the MCP tool name, the id with `.` changed to `_`, without the app prefix `nu9ve mcp` adds.
    public var toolName: String { id.replacingOccurrences(of: ".", with: "_") }

    /// §4: the input schema of a command without one.
    public static let emptyInputSchema: [String: CommandValue] = [
        "type": .string("object"), "properties": .object([:]), "additionalProperties": .bool(false)
    ]

    // MARK: Codable

    static let knownFields: Set<String> = [
        "id", "title", "group", "kind", "level", "irreversible", "short", "keys", "input_schema", "output_schema",
        "arguments", "long", "run", "mcp", "origin"
    ]

    struct Key: CodingKey {
        let stringValue: String
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        var intValue: Int? { nil }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(String.self, forKey: Key("id"))
        title = try c.decode(String.self, forKey: Key("title"))
        group = try c.decode(String.self, forKey: Key("group"))
        kind = try c.decode(CommandKind.self, forKey: Key("kind"))
        level = try c.decode(CommandLevel.self, forKey: Key("level"))
        irreversible = try c.decodeIfPresent(Bool.self, forKey: Key("irreversible"))
        short = try c.decodeIfPresent(String.self, forKey: Key("short"))
        keys = try c.decodeIfPresent(String.self, forKey: Key("keys"))
        inputSchema = try c.decodeIfPresent([String: CommandValue].self, forKey: Key("input_schema"))
        outputSchema = try c.decodeIfPresent([String: CommandValue].self, forKey: Key("output_schema"))
        arguments = try c.decodeIfPresent([CommandArgument].self, forKey: Key("arguments"))
        long = try c.decodeIfPresent(Bool.self, forKey: Key("long"))
        run = try c.decodeIfPresent(CommandRun.self, forKey: Key("run"))
        mcp = try c.decodeIfPresent(Bool.self, forKey: Key("mcp"))
        origin = try c.decodeIfPresent(String.self, forKey: Key("origin"))
        var extra: [String: CommandValue] = [:]
        for key in c.allKeys where !Command.knownFields.contains(key.stringValue) {
            extra[key.stringValue] = try c.decode(CommandValue.self, forKey: key)
        }
        self.extra = extra
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        for (name, value) in extra where !Command.knownFields.contains(name) {
            try c.encode(value, forKey: Key(name))
        }
        try c.encode(id, forKey: Key("id"))
        try c.encode(title, forKey: Key("title"))
        try c.encode(group, forKey: Key("group"))
        try c.encode(kind, forKey: Key("kind"))
        try c.encode(level, forKey: Key("level"))
        try c.encodeIfPresent(irreversible, forKey: Key("irreversible"))
        try c.encodeIfPresent(short, forKey: Key("short"))
        try c.encodeIfPresent(keys, forKey: Key("keys"))
        try c.encodeIfPresent(inputSchema, forKey: Key("input_schema"))
        try c.encodeIfPresent(outputSchema, forKey: Key("output_schema"))
        try c.encodeIfPresent(arguments, forKey: Key("arguments"))
        try c.encodeIfPresent(long, forKey: Key("long"))
        try c.encodeIfPresent(run, forKey: Key("run"))
        try c.encodeIfPresent(mcp, forKey: Key("mcp"))
        try c.encodeIfPresent(origin, forKey: Key("origin"))
    }
}
