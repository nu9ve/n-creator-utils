import Foundation

/// The first problem of a catalog (§2), with the codes of the reference (`catalog_problem` in
/// scripts/commands-examples.py). `tooLarge` and `notJSON` come before the contract's list, as there.
public enum CommandProblem: String, Sendable, Hashable, CaseIterable {
    case tooLarge = "too_large"
    case notJSON = "not_json"
    case notObject = "not_object"
    case missingField = "missing_field"
    case wrongType = "wrong_type"
    case unknownContract = "unknown_contract"
    case badRevision = "bad_revision"
    case tooMany = "too_many"
    case badID = "bad_id"
    case duplicateID = "duplicate_id"
    case badTitle = "bad_title"
    case badGroup = "bad_group"
    case badKind = "bad_kind"
    case badLevel = "bad_level"
    case badShort = "bad_short"
    case badSchema = "bad_schema"
    case badArguments = "bad_arguments"
    case badRun = "bad_run"
    case badOrigin = "bad_origin"
    case gestureRuns = "gesture_runs"
    case mcpWithoutRun = "mcp_without_run"
    case irreversibleNotAct = "irreversible_not_act"
    case nameCollision = "name_collision"
}

extension CommandCatalog {
    /// §2: nil when the data of a `commands` reply is valid, otherwise its first problem.
    public static func problem(_ text: String) -> CommandProblem? {
        problem(Data(text.utf8))
    }

    /// §2 on the bytes of the reply's `data`. Bytes that are not UTF-8 are `notJSON`.
    public static func problem(_ data: Data) -> CommandProblem? {
        if data.count > maxBytes { return .tooLarge }
        guard String(data: data, encoding: .utf8) != nil,
              let value = try? JSONDecoder().decode(CommandValue.self, from: data) else { return .notJSON }
        return CommandRules.catalogProblem(value)
    }
}

enum CommandRules {
    static let kinds = Set(CommandKind.allCases.map(\.rawValue))
    static let levels = Set(CommandLevel.allCases.map(\.rawValue))

    enum FieldType { case string, bool, object, array }

    static let required: [(String, FieldType)] = [
        ("id", .string), ("title", .string), ("group", .string), ("kind", .string), ("level", .string)
    ]
    static let optional: [(String, FieldType)] = [
        ("irreversible", .bool), ("short", .string), ("keys", .string), ("input_schema", .object),
        ("output_schema", .object), ("arguments", .array), ("long", .bool), ("run", .object), ("mcp", .bool),
        ("origin", .string)
    ]

    static func has(_ value: CommandValue, _ type: FieldType) -> Bool {
        switch (type, value) {
        case (.string, .string), (.bool, .bool), (.object, .object), (.array, .array): return true
        default: return false
        }
    }

    static func catalogProblem(_ value: CommandValue) -> CommandProblem? {
        guard let catalog = value.objectValue else { return .notObject }
        for (name, type) in [("contract", FieldType.string), ("revision", .string), ("commands", .array)] {
            guard let field = catalog[name] else { return .missingField }
            if !has(field, type) { return .wrongType }
        }
        if catalog["contract"]?.stringValue != CommandCatalog.contract { return .unknownContract }
        if !textOK(catalog["revision"]?.stringValue, longest: 64) { return .badRevision }
        let commands = catalog["commands"]?.arrayValue ?? []
        if commands.count > CommandCatalog.maxCommands { return .tooMany }
        var seen = Set<String>()
        for command in commands {
            if let problem = commandProblem(command, seen: seen) { return problem }
            seen.insert(command["id"]?.stringValue ?? "")
        }
        let names = commands.filter { $0["mcp"]?.boolValue == true }
            .map { ($0["id"]?.stringValue ?? "").replacingOccurrences(of: ".", with: "_") }
        if names.count != Set(names).count { return .nameCollision }
        return nil
    }

    static func commandProblem(_ value: CommandValue, seen: Set<String>) -> CommandProblem? {
        guard let command = value.objectValue else { return .wrongType }
        for (name, type) in required {
            guard let field = command[name] else { return .missingField }
            if !has(field, type) { return .wrongType }
        }
        for (name, type) in optional {
            if let field = command[name], !has(field, type) { return .wrongType }
        }
        let id = command["id"]?.stringValue ?? ""
        if id.unicodeScalars.count > 64 || !idOK(id) { return .badID }
        if seen.contains(id) { return .duplicateID }
        if !textOK(command["title"]?.stringValue, longest: 120) { return .badTitle }
        if !textOK(command["group"]?.stringValue, longest: 64) { return .badGroup }
        if !kinds.contains(command["kind"]?.stringValue ?? "") { return .badKind }
        if !levels.contains(command["level"]?.stringValue ?? "") { return .badLevel }
        if let short = command["short"], !textOK(short.stringValue, longest: 24) { return .badShort }
        for name in ["input_schema", "output_schema"] {
            if let schema = command[name], schema["type"] != .string("object") { return .badSchema }
        }
        if let arguments = command["arguments"]?.arrayValue, !argumentsOK(arguments) { return .badArguments }
        if let run = command["run"] {
            guard let method = run["method"]?.stringValue, methodOK(method) else { return .badRun }
        }
        if let origin = command["origin"]?.stringValue, origin != "app", !extensionOriginOK(origin) {
            return .badOrigin
        }
        let runs = command["run"] != nil
        let mcp = command["mcp"]?.boolValue == true
        if command["kind"]?.stringValue == CommandKind.gesture.rawValue, runs || mcp { return .gestureRuns }
        if mcp, !runs { return .mcpWithoutRun }
        if command["irreversible"]?.boolValue == true, command["level"]?.stringValue != CommandLevel.act.rawValue {
            return .irreversibleNotAct
        }
        return nil
    }

    /// 1 to `longest` code points, none of them a C0 or C1 control or DEL.
    static func textOK(_ value: String?, longest: Int) -> Bool {
        guard let value else { return false }
        let scalars = value.unicodeScalars
        return (1...longest).contains(scalars.count)
            && !scalars.contains { $0.value < 0x20 || (0x7F..<0xA0).contains($0.value) }
    }

    static func argumentsOK(_ arguments: [CommandValue]) -> Bool {
        arguments.count <= 128 && arguments.allSatisfy { argument in
            guard let value = argument["value"]?.stringValue, !value.isEmpty else { return false }
            return textOK(argument["title"]?.stringValue, longest: 120)
        }
    }

    static func lower(_ scalar: Unicode.Scalar) -> Bool { ("a"..."z").contains(scalar) }
    static func digit(_ scalar: Unicode.Scalar) -> Bool { ("0"..."9").contains(scalar) }

    /// `[a-z][a-z0-9_]*`
    static func wordOK(_ word: Substring) -> Bool {
        let scalars = Array(word.unicodeScalars)
        guard let first = scalars.first, lower(first) else { return false }
        return scalars.dropFirst().allSatisfy { lower($0) || digit($0) || $0 == "_" }
    }

    /// `[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+`
    static func idOK(_ id: String) -> Bool {
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy(wordOK)
    }

    /// `[a-z][a-z0-9_]{0,63}`
    static func methodOK(_ method: String) -> Bool {
        method.unicodeScalars.count <= 64 && wordOK(Substring(method))
    }

    /// `extension:[a-z0-9][a-z0-9.-]{0,63}`
    static func extensionOriginOK(_ origin: String) -> Bool {
        let prefix = "extension:"
        guard origin.hasPrefix(prefix) else { return false }
        let rest = Array(origin.unicodeScalars.dropFirst(prefix.unicodeScalars.count))
        guard let first = rest.first, lower(first) || digit(first), rest.count <= 64 else { return false }
        return rest.dropFirst().allSatisfy { lower($0) || digit($0) || $0 == "." || $0 == "-" }
    }
}
