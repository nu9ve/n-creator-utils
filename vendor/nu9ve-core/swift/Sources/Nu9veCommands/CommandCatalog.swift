import CryptoKit
import Foundation

/// The data of a `commands` reply (§2): `{"contract": "nu9ve-commands/1", "revision", "commands"}`.
///
/// Decoding ignores the catalog's unknown fields and rejects another contract. It does not check the rest of §1
/// and §2: `init(validating:)` and `problem(_:)` do, with the same codes and order as the reference.
public struct CommandCatalog: Codable, Sendable, Hashable {
    public static let contract = "nu9ve-commands/1"
    /// §2: at most this many commands.
    public static let maxCommands = 1000
    /// §2: the whole catalog, as UTF-8 text, at most this many bytes.
    public static let maxBytes = 512 * 1024
    /// Hex characters of the SHA-256 that `revision(of:)` keeps.
    public static let revisionLength = 16

    public var revision: String
    public var commands: [Command]

    public init(revision: String, commands: [Command]) {
        self.revision = revision
        self.commands = commands
    }

    /// A catalog whose revision is `revision(of: commands)`: it changes whenever a command changes.
    public init(commands: [Command]) {
        self.init(revision: CommandCatalog.revision(of: commands), commands: commands)
    }

    /// Reads the data of a `commands` reply, after checking it as `problem(_:)` does.
    public init(validating data: Data) throws(CommandCatalogError) {
        if let problem = CommandCatalog.problem(data) { throw CommandCatalogError(problem: problem) }
        do {
            self = try JSONDecoder().decode(CommandCatalog.self, from: data)
        } catch {
            throw CommandCatalogError(problem: .wrongType)
        }
    }

    /// The first problem of this catalog once written, or nil: for a producer, before it serves the catalog.
    public var problem: CommandProblem? {
        guard let data = try? encoded() else { return .notJSON }
        return CommandCatalog.problem(data)
    }

    // MARK: Writing

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Compact JSON with sorted keys and unescaped slashes: the same catalog always gives the same bytes.
    public func encoded() throws -> Data { try CommandCatalog.encoder().encode(self) }

    /// A revision for these commands: the first `revisionLength` hex characters of the SHA-256 of the commands
    /// written as `encoded()` writes them. Any change to a command, its order included, changes it.
    public static func revision(of commands: [Command]) -> String {
        let data = (try? encoder().encode(commands)) ?? Data()
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(revisionLength))
    }

    // MARK: Codable

    enum CodingKeys: String, CodingKey { case contract, revision, commands }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let contract = try c.decode(String.self, forKey: .contract)
        guard contract == CommandCatalog.contract else {
            throw DecodingError.dataCorruptedError(
                forKey: .contract, in: c, debugDescription: "not \(CommandCatalog.contract): \(contract)")
        }
        revision = try c.decode(String.self, forKey: .revision)
        commands = try c.decode([Command].self, forKey: .commands)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(CommandCatalog.contract, forKey: .contract)
        try c.encode(revision, forKey: .revision)
        try c.encode(commands, forKey: .commands)
    }
}

/// Why a catalog is not valid: `problem` is its first problem (§2).
public struct CommandCatalogError: Error, Sendable, Hashable, CustomStringConvertible {
    public let problem: CommandProblem
    public var description: String { "invalid command catalog: \(problem.rawValue)" }
}

// MARK: - Faces (§4)

/// A command offered as an MCP tool (§4). `name` has no app prefix; `confirmInApp` is true for an irreversible
/// command, which the app confirms in its window even with `grant: "act"`.
public struct CommandTool: Codable, Sendable, Hashable {
    public var name: String
    public var title: String
    public var level: CommandLevel
    public var inputSchema: [String: CommandValue]
    public var method: String
    public var confirmInApp: Bool

    enum CodingKeys: String, CodingKey {
        case name, title, level, method
        case inputSchema = "input_schema"
        case confirmInApp = "confirm_in_app"
    }
}

/// An entry of surface's `catalog` message (§4): the projection `{id, title, group, kind, arguments}`.
public struct CommandSurfaceEntry: Codable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var group: String
    public var kind: CommandKind
    public var arguments: [CommandArgument]?
}

extension CommandCatalog {
    /// §4: one tool per command with `mcp: true`, in catalog order.
    public var mcpTools: [CommandTool] {
        commands.compactMap { command in
            guard command.offersMCP, let run = command.run else { return nil }
            return CommandTool(
                name: command.toolName, title: command.title, level: command.level,
                inputSchema: command.inputSchema ?? Command.emptyInputSchema, method: run.method,
                confirmInApp: command.isIrreversible)
        }
    }

    /// §4: what the controller sees, every `trigger` and `continuous`.
    public var surfaceCatalog: [CommandSurfaceEntry] {
        commands.filter { $0.kind != .gesture }.map {
            CommandSurfaceEntry(id: $0.id, title: $0.title, group: $0.group, kind: $0.kind, arguments: $0.arguments)
        }
    }

    /// §4: the ids that can be a flow node, those with `run` that are not a `gesture`.
    public var flowNodes: [String] {
        commands.filter { $0.run != nil && $0.kind != .gesture }.map(\.id)
    }
}
