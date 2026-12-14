import Foundation
import Nu9veJSON
#if canImport(Darwin)
import Darwin
#endif

/// Settings in cascade (nu9ve-settings-v1): the same rules as the crate `nu9ve-settings` and the reference,
/// `scripts/settings-examples.py`, with the reading and the writing of the layer files.
public enum Settings {
    public static let contract = "nu9ve-settings/1"
    /// §2.1: a layer file is read up to this size.
    public static let maxFile = 256 * 1024
    /// §2.1: entries in one layer.
    public static let maxValues = 1024
    /// §3: a key with its qualifier, in bytes.
    public static let maxKey = 128

    /// §2: the layers, most specific first.
    public enum Layer: String, Sendable, CaseIterable {
        case clip, project
        case profileApp = "profile_app"
        case profile, app, machine
        case `default`
    }

    /// §4: the type of a catalog key.
    public enum Kind: Sendable, Equatable {
        /// A BCP 47 tag or `auto`.
        case language
        /// 1 to `max` code points without control characters.
        case text(max: Int)
    }

    /// §4: one key of the catalog.
    public struct CatalogKey: Sendable, Equatable {
        public let key: String
        public let kind: Kind
        public let defaultValue: String?
    }

    /// §4, in key order.
    public static let catalog: [CatalogKey] = [
        CatalogKey(key: "models.asr", kind: .text(max: 256), defaultValue: nil),
        CatalogKey(key: "models.llm", kind: .text(max: 256), defaultValue: nil),
        CatalogKey(key: "speech.language", kind: .language, defaultValue: "es"),
    ]

    public static func catalogKey(_ key: String) -> CatalogKey? { catalog.first { $0.key == key } }

    // MARK: §1 the folder

    /// §1, for a platform: `NU9VE_SETTINGS_DIR` (absolute) or the folder under the user's (or the QA root's)
    /// application data. Nil means there is no folder: a relative override disables it.
    public static func directory(windows: Bool, environment: [String: String], qaRoot: String?) -> String? {
        if let override = environment["NU9VE_SETTINGS_DIR"] {
            let b = Array(override.utf8)
            let absolute = windows
                ? b.count >= 3 && isAlpha(b[0]) && b[1] == UInt8(ascii: ":") && b[2] == UInt8(ascii: "\\")
                : override.hasPrefix("/")
            return absolute ? override : nil
        }
        if windows {
            guard let base = qaRoot.map({ $0 + "\\AppData\\Local" }) ?? environment["LOCALAPPDATA"] else { return nil }
            return base + "\\nu9ve\\settings"
        }
        guard let home = qaRoot ?? environment["HOME"] else { return nil }
        return home + "/Library/Application Support/nu9ve/settings"
    }

    /// §1 on this Mac: the folder under the home folder, or under the QA root when the app runs in QA.
    public static func directory(qaRoot: URL? = nil) -> URL? {
        var env = ProcessInfo.processInfo.environment
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        return directory(windows: false, environment: env, qaRoot: qaRoot?.path)
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static func isAlpha(_ c: UInt8) -> Bool { (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) }
    static func isDigit(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) }
    static func isLower(_ c: UInt8) -> Bool { (0x61...0x7A).contains(c) }

    static func nameOK(_ name: String, firstDigit: Bool) -> Bool {
        let b = Array(name.utf8)
        guard (1...32).contains(b.count), isLower(b[0]) || (firstDigit && isDigit(b[0])) else { return false }
        return b.allSatisfy { isLower($0) || isDigit($0) || $0 == UInt8(ascii: "-") }
    }

    /// §1: an app name, `^[a-z][a-z0-9-]{0,31}$`.
    public static func isApp(_ name: String) -> Bool { nameOK(name, firstDigit: false) }

    /// §1: a profile id, `^[a-z0-9][a-z0-9-]{0,31}$`.
    public static func isProfileID(_ id: String) -> Bool { nameOK(id, firstDigit: true) }

    /// §1: the file of a layer of the folder, relative to it; nil for `clip`, `project`, `default`, and for a
    /// profile layer without a profile.
    public static func layerFile(_ layer: Layer, app: String, profileID: String?) -> String? {
        switch (layer, profileID) {
        case (.profileApp, let p?): return "profiles/\(p)/\(app).json"
        case (.profile, let p?): return "profiles/\(p).json"
        case (.app, _): return "apps/\(app).json"
        case (.machine, _): return "machine.json"
        default: return nil
        }
    }

    /// §1: the layer files of an app (and a profile), most specific first.
    public static func layerFiles(app: String, profileID: String?) -> [(layer: Layer, path: String)] {
        Layer.allCases.compactMap { layer in layerFile(layer, app: app, profileID: profileID).map { (layer, $0) } }
    }

    // MARK: §3 keys and values

    static func segmentOK(_ s: Substring) -> Bool {
        let b = Array(s.utf8)
        guard let first = b.first, isLower(first) else { return false }
        return b.allSatisfy { isLower($0) || isDigit($0) || $0 == UInt8(ascii: "_") }
    }

    /// §3: `^[A-Za-z0-9]{1,8}(-[A-Za-z0-9]{1,8})*$`.
    public static func isQualifier(_ q: Substring) -> Bool {
        q.split(separator: "-", omittingEmptySubsequences: false)
            .allSatisfy { (1...8).contains($0.utf8.count) && $0.utf8.allSatisfy { isAlpha($0) || isDigit($0) } }
    }

    /// §3: the base key and its qualifier, or nil when `key` is not a key.
    public static func splitKey(_ key: String) -> (base: String, qualifier: String?)? {
        guard !key.isEmpty, key.utf8.count <= maxKey else { return nil }
        let base: Substring
        var qualifier: Substring?
        if let at = key.firstIndex(of: "@") {
            base = key[..<at]
            qualifier = key[key.index(after: at)...]
        } else {
            base = key[...]
        }
        let segments = base.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2, segments.allSatisfy(segmentOK) else { return nil }
        if let qualifier, !isQualifier(qualifier) { return nil }
        return (String(base), qualifier.map(String.init))
    }

    static func isLanguage(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false).map { Array($0.utf8) }
        guard let first = parts.first, (2...3).contains(first.count), first.allSatisfy(isLower) else { return false }
        return parts.dropFirst().allSatisfy { (2...8).contains($0.count) && $0.allSatisfy { isAlpha($0) || isDigit($0) } }
    }

    /// §4: `value` fits the type of a catalog key.
    public static func valueOK(_ kind: Kind, _ value: JSONValue) -> Bool {
        guard let s = value.stringValue else { return false }
        switch kind {
        case .language:
            return s == "auto" || isLanguage(s)
        case .text(let max):
            return (1...max).contains(s.unicodeScalars.count)
                && !s.unicodeScalars.contains { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }
        }
    }

    /// §2.2: why one entry does not count (`bad_key`, `bad_value`), or nil. A null value is absent, not a problem.
    public static func entryProblem(key: String, value: JSONValue) -> String? {
        guard let (base, _) = splitKey(key) else { return "bad_key" }
        if let spec = catalogKey(base), !value.isNull, !valueOK(spec.kind, value) { return "bad_value" }
        return nil
    }

    // MARK: §2 one layer

    /// An entry that does not count, with its problem.
    public struct EntryProblem: Sendable, Equatable {
        public let key: String
        public let problem: String
    }

    /// A layer as read: the entries that count, the problems of the others, and the problem of the whole file
    /// (with which it counts as absent).
    public struct LayerRead: Sendable, Equatable {
        public var entries: [String: JSONValue] = [:]
        public var problems: [EntryProblem] = []
        public var problem: String?
        public init() {}
    }

    static func codePointOrder(_ a: String, _ b: String) -> Bool { a.utf8.lexicographicallyPrecedes(b.utf8) }

    /// §2.2: the entries of a values object that count, and the problems of the others, in key order.
    public static func layer(_ values: JSONObject) -> LayerRead {
        var read = LayerRead()
        for key in values.keys.sorted(by: codePointOrder) {
            let value = values[key]!
            if let problem = entryProblem(key: key, value: value) {
                read.problems.append(EntryProblem(key: key, problem: problem))
            } else if !value.isNull {
                read.entries[key] = value
            }
        }
        return read
    }

    /// §2.1: the problem of a parsed file, or nil.
    public static func documentProblem(_ doc: JSONValue) -> String? {
        guard let doc = doc.objectValue else { return "not_object" }
        guard let contract = doc["contract"] else { return "missing_contract" }
        guard contract.stringValue == Self.contract else { return "unknown_contract" }
        guard let values = doc["values"] else { return "missing_values" }
        guard let values = values.objectValue else { return "bad_values" }
        return values.count > maxValues ? "too_many_values" : nil
    }

    /// §2.1 and §2.2 on a file's bytes.
    public static func readLayer(_ data: Data) -> LayerRead {
        func fail(_ problem: String) -> LayerRead { var read = LayerRead(); read.problem = problem; return read }
        if data.count > maxFile { return fail("too_large") }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return fail("bom") }
        guard let doc = try? JSONValue(parsing: data) else { return fail("not_json") }
        if let problem = documentProblem(doc) { return fail(problem) }
        return layer(doc["values"]!.objectValue!)
    }

    // MARK: §2.3 resolving

    /// §2.3: the value of a key, the layer it came from and the key that won (with its qualifier).
    public struct Resolved: Sendable, Equatable {
        public let layer: Layer
        public let key: String
        public let value: JSONValue
    }

    /// §2.3: `key` (without qualifier) through `layers` (most specific first) and the catalog default. In each
    /// layer, `key@q` for each qualifier in order, then `key`.
    public static func resolve(_ layers: [(layer: Layer, entries: [String: JSONValue])], key: String,
                               qualifiers: [String] = []) -> Resolved? {
        let names = qualifiers.map { "\(key)@\($0)" } + [key]
        for (layer, entries) in layers {
            for name in names {
                if let value = entries[name] { return Resolved(layer: layer, key: name, value: value) }
            }
        }
        guard let value = catalogKey(key)?.defaultValue else { return nil }
        return Resolved(layer: .default, key: key, value: .string(value))
    }

    /// §2.3: the plain keys under `prefix` in any layer or with a default, in code point order.
    public static func keys(under prefix: String, in layers: [(layer: Layer, entries: [String: JSONValue])]) -> [String] {
        let start = prefix + "."
        var found = Set<String>()
        for (_, entries) in layers {
            for key in entries.keys {
                if let (base, _) = splitKey(key), base.hasPrefix(start) { found.insert(base) }
            }
        }
        for spec in catalog where spec.defaultValue != nil && spec.key.hasPrefix(start) { found.insert(spec.key) }
        return found.sorted(by: codePointOrder)
    }
}
