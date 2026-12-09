import Foundation
import Nu9veJSON

// nu9ve-workspace-v1 §2–§4: the layout record this module reads and writes, for an app whose panels need no more
// than a kind, a title and options. Read field by field, keys it does not know kept and written back as they came,
// written as canonical JSON (nu9ve-json-v1). An app with richer panels conforms its own types to `MosaicLayout`.

/// One panel: which renderer draws it (`kind`, a key of the app's registry), its title and its options.
public struct WorkspacePanel: MosaicPanel, Sendable, Hashable, Identifiable {
    public var id: String
    /// The renderer's key in the app's registry (`viewer`, `timeline`…).
    public var kind: String
    /// What the header says. Empty: the renderer's own title.
    public var title: String
    /// The renderer's options, each renderer documents its keys. Kept whole, never read by the module.
    public var options: JSONObject
    /// What the panel had that this version does not read.
    public var unknown: JSONObject

    public init(id: String, kind: String, title: String = "", options: JSONObject = [:], unknown: JSONObject = [:]) {
        self.id = id
        self.kind = kind
        self.title = title
        self.options = options
        self.unknown = unknown
    }

    static let knownKeys: Set<String> = ["id", "kind", "title", "options"]

    /// `id` and `kind` as §2 asks: 1 to 64 characters of `[A-Za-z0-9_.:-]`.
    public static func isValidName(_ name: String) -> Bool {
        guard (1...64).contains(name.utf8.count) else { return false }
        return name.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x5F || byte == 0x2E || byte == 0x3A || byte == 0x2D
        }
    }

    public var json: JSONValue {
        var fields = unknown
        fields["id"] = .string(id)
        fields["kind"] = .string(kind)
        if !title.isEmpty { fields["title"] = .string(title) }
        if !options.isEmpty { fields["options"] = .object(options) }
        return .object(fields)
    }
}

/// Why a saved layout cannot be read (§4), the first problem found in this order.
public struct PanelLayoutProblem: Error, Sendable, Hashable, CustomStringConvertible {
    public let code: String
    public let message: String

    public var description: String { "\(code): \(message)" }

    /// The codes, in the order they are checked.
    public static let codes = [
        "not_json", "not_object", "bad_version", "bad_root", "bad_panels", "bad_panel", "duplicate_id",
        "bad_pinned", "bad_hidden", "bad_focused"
    ]
}

/// A saved layout (§2): version 1, the tree, its panels, the pinned ones, the hidden ones and the focused one.
public struct PanelLayout: MosaicLayout, Sendable, Hashable {
    public var version: Int
    public var root: MosaicNode?
    public var panels: [WorkspacePanel]
    public var pinned: [String]
    /// Panels kept in the tree with their place and share but not drawn (§3 «Ocultos»).
    public var hidden: [String]
    public var focused: String?
    /// What the layout had that this version does not read.
    public var unknown: JSONObject

    public init(
        root: MosaicNode? = nil, panels: [WorkspacePanel] = [], pinned: [String] = [], hidden: [String] = [],
        focused: String? = nil, unknown: JSONObject = [:]
    ) {
        version = Self.currentVersion
        self.root = root
        self.panels = panels
        self.pinned = pinned
        self.hidden = hidden
        self.focused = focused
        self.unknown = unknown
    }

    /// One panel filling the space.
    public static func single(_ panel: WorkspacePanel) -> PanelLayout {
        PanelLayout(root: .panel(panel.id), panels: [panel], focused: panel.id)
    }

    static let knownKeys: Set<String> = ["version", "root", "panels", "pinned", "hidden", "focused"]

    // MARK: Reading

    /// Reads saved bytes (§4). A shape it cannot read throws; limits it can repair (a tree out of step with the
    /// panels, too many panels, too deep, fractions that do not fit) are repaired with `normalized()`.
    public init(data: Data) throws(PanelLayoutProblem) {
        let value: JSONValue
        do {
            value = try JSONValue(parsing: data)
        } catch {
            throw PanelLayoutProblem(code: "not_json", message: error.description)
        }
        try self.init(json: value)
    }

    public init(json: JSONValue) throws(PanelLayoutProblem) {
        guard case .object(let fields) = json else {
            throw PanelLayoutProblem(code: "not_object", message: "a layout is a JSON object")
        }
        guard let version = fields["version"]?.numberValue?.int, version == Self.currentVersion else {
            throw PanelLayoutProblem(code: "bad_version", message: "this reader knows version 1")
        }
        var root: MosaicNode?
        if let value = fields["root"], !value.isNull {
            root = try Self.node(value, depth: 0)
        }
        var panels: [WorkspacePanel] = []
        if let value = fields["panels"] {
            guard case .array(let items) = value else {
                throw PanelLayoutProblem(code: "bad_panels", message: "panels is an array")
            }
            var seen = Set<String>()
            for item in items {
                let panel = try Self.panel(item)
                guard seen.insert(panel.id).inserted else {
                    throw PanelLayoutProblem(code: "duplicate_id", message: "two panels are \(panel.id)")
                }
                panels.append(panel)
            }
        }
        var pinned: [String] = []
        if let value = fields["pinned"] {
            guard case .array(let items) = value else {
                throw PanelLayoutProblem(code: "bad_pinned", message: "pinned is an array of ids")
            }
            for item in items {
                guard let id = item.stringValue else {
                    throw PanelLayoutProblem(code: "bad_pinned", message: "pinned is an array of ids")
                }
                pinned.append(id)
            }
        }
        var hidden: [String] = []
        if let value = fields["hidden"] {
            guard case .array(let items) = value else {
                throw PanelLayoutProblem(code: "bad_hidden", message: "hidden is an array of ids")
            }
            for item in items {
                guard let id = item.stringValue else {
                    throw PanelLayoutProblem(code: "bad_hidden", message: "hidden is an array of ids")
                }
                hidden.append(id)
            }
        }
        var focused: String?
        if let value = fields["focused"], !value.isNull {
            guard let id = value.stringValue else {
                throw PanelLayoutProblem(code: "bad_focused", message: "focused is a panel id or null")
            }
            focused = id
        }
        var unknown = JSONObject()
        for (key, value) in fields where !Self.knownKeys.contains(key) { unknown[key] = value }
        self.init(
            root: root, panels: panels, pinned: pinned, hidden: hidden, focused: focused, unknown: unknown)
        self = normalized()
    }

    /// Reads bytes, or gives `preset` when they are missing or unreadable (§4: a layout that cannot be read is never
    /// shown half, and the app's preset takes its place).
    public static func read(_ data: Data?, preset: PanelLayout) -> PanelLayout {
        guard let data, let layout = try? PanelLayout(data: data) else { return preset.normalized() }
        return layout
    }

    private static func node(_ value: JSONValue, depth: Int) throws(PanelLayoutProblem) -> MosaicNode {
        guard case .object(let fields) = value else {
            throw PanelLayoutProblem(code: "bad_root", message: "a node is an object")
        }
        // Deeper than the limit is repaired; much deeper is not a layout (and would not end).
        guard depth <= 32 else { throw PanelLayoutProblem(code: "bad_root", message: "the tree is too deep") }
        if let id = fields["panel"] {
            guard let id = id.stringValue, WorkspacePanel.isValidName(id) else {
                throw PanelLayoutProblem(code: "bad_root", message: "a panel node names a panel id")
            }
            return .panel(id)
        }
        guard let axis = fields["split"]?.stringValue, axis == "h" || axis == "v",
              case .array(let items)? = fields["children"], !items.isEmpty,
              case .array(let shares)? = fields["fractions"]
        else {
            throw PanelLayoutProblem(code: "bad_root", message: "a split has split h or v, fractions and children")
        }
        var fractions: [Double] = []
        for share in shares {
            guard let number = share.numberValue else {
                throw PanelLayoutProblem(code: "bad_root", message: "fractions are numbers")
            }
            fractions.append(number.double)
        }
        var children: [MosaicNode] = []
        for item in items { children.append(try node(item, depth: depth + 1)) }
        return .split(horizontal: axis == "h", fractions: fractions, children: children)
    }

    private static func panel(_ value: JSONValue) throws(PanelLayoutProblem) -> WorkspacePanel {
        guard case .object(let fields) = value, let id = fields["id"]?.stringValue,
              let kind = fields["kind"]?.stringValue,
              WorkspacePanel.isValidName(id), WorkspacePanel.isValidName(kind)
        else {
            throw PanelLayoutProblem(code: "bad_panel", message: "a panel has an id and a kind")
        }
        var title = ""
        if let value = fields["title"] {
            guard let text = value.stringValue, text.count <= 120 else {
                throw PanelLayoutProblem(code: "bad_panel", message: "a title is text, up to 120 characters")
            }
            title = text
        }
        var options = JSONObject()
        if let value = fields["options"] {
            guard case .object(let object) = value else {
                throw PanelLayoutProblem(code: "bad_panel", message: "options is an object")
            }
            options = object
        }
        var unknown = JSONObject()
        for (key, value) in fields where !WorkspacePanel.knownKeys.contains(key) { unknown[key] = value }
        return WorkspacePanel(id: id, kind: kind, title: title, options: options, unknown: unknown)
    }

    // MARK: Writing

    public var json: JSONValue {
        var fields = unknown
        fields["version"] = .int(version)
        fields["root"] = root.map(Self.json) ?? .null
        fields["panels"] = .array(panels.map(\.json))
        fields["pinned"] = .array(pinned.map(JSONValue.string))
        // Written only when some panel is hidden, so a layout without any keeps its bytes.
        if !hidden.isEmpty { fields["hidden"] = .array(hidden.map(JSONValue.string)) }
        fields["focused"] = focused.map(JSONValue.string) ?? .null
        return .object(fields)
    }

    /// The bytes to save: canonical JSON, keys sorted (nu9ve-json-v1).
    public var data: Data { json.canonicalData }

    static func json(_ node: MosaicNode) -> JSONValue {
        switch node {
        case .panel(let id): return .object(["panel": .string(id)])
        case .split(let horizontal, let fractions, let children):
            return .object([
                "split": .string(horizontal ? "h" : "v"),
                "fractions": .array(fractions.map { JSONValue.double($0) ?? .int(0) }),
                "children": .array(children.map(json))
            ])
        }
    }
}
