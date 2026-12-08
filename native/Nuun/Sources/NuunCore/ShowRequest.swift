import Foundation

/// nu9ve-mcp-v1 §2, level «Mostrar» (2026-12-07): `nuun://show?view=…` takes the app to a place so the person sees it,
/// and saves nothing. The MCP tool `show_in_app` opens these URLs; any process on the Mac can, so the list of places
/// is closed, every value is bounded and checked, and nothing here starts work. Docs: docs/mcp.md.
public struct ShowRequest: Equatable, Sendable {
    public enum View: String, CaseIterable, Sendable {
        case home, ingest, flows, projects, files, disks, controllers, activity, settings
    }
    public let view: View
    /// Projects and Files: the text of their search field.
    public let query: String?
    /// Disks: the indexed target's id and a folder inside it, relative to its root.
    public let target: String?
    public let path: String?
    /// Any view (§2.1): one sentence from the agent saying why the app moved. Shown as plain text, never acted on.
    public let note: String?

    public init(view: View, query: String? = nil, target: String? = nil, path: String? = nil, note: String? = nil) {
        self.view = view; self.query = query; self.target = target; self.path = path; self.note = note
    }

    public static let scheme = "nuun"
    static let maxQuery = 300
    static let maxTarget = 200
    static let maxPath = 1024
    static let maxNote = 300

    /// The request in a URL, or nil when it is not one: another scheme or host, an unknown view, a value that does
    /// not belong to the view, a repeated or unknown parameter, or text out of bounds.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, url.host?.lowercased() == "show",
              url.path.isEmpty || url.path == "/",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        var values: [String: String] = [:]
        for item in items {
            guard ["view", "query", "target", "path", "note"].contains(item.name), values[item.name] == nil,
                  let value = item.value else { return nil }
            values[item.name] = value
        }
        guard let view = values["view"].flatMap(View.init(rawValue:)) else { return nil }
        let query = values["query"], target = values["target"], path = values["path"], note = values["note"]
        if query != nil, ![.projects, .files].contains(view) { return nil }
        if target != nil || path != nil, view != .disks { return nil }
        if path != nil, target == nil { return nil }
        guard Self.text(query, Self.maxQuery), Self.text(target, Self.maxTarget), Self.text(path, Self.maxPath),
              Self.text(note, Self.maxNote), path.map(Self.relative) ?? true else { return nil }
        self.init(view: view, query: query, target: target, path: path, note: note)
    }

    /// Visible text within its bound: no control or bidirectional characters (as the MCP's `_untrusted` fields).
    static func text(_ value: String?, _ bound: Int) -> Bool {
        guard let value else { return true }
        return value.count <= bound && !value.unicodeScalars.contains { scalar in
            CharacterSet.controlCharacters.contains(scalar)
                || (0x200B...0x200F).contains(scalar.value) || (0x202A...0x202E).contains(scalar.value)
                || (0x2066...0x2069).contains(scalar.value) || scalar.value == 0xFEFF
        }
    }

    /// The engine's rule for an index path (`storage.rs` `relative`): empty, or parts without `.`, `..` or `/` at
    /// the start.
    static func relative(_ path: String) -> Bool {
        path.isEmpty || (!path.hasPrefix("/") && path.split(separator: "/", omittingEmptySubsequences: false)
            .allSatisfy { !["", ".", ".."].contains($0) })
    }
}
